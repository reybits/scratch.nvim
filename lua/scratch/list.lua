-------------------------------------------------------------------------------
-- scratch.nvim - Floating scratch notes and lightweight issue tracking.
--
-- Author: Andrey Ugolnik
-- License: MIT
-- GitHub: https://github.com/reybits/scratch.nvim
--
-- The issue list. render() is pure: sorting, filtering and columns are data
-- in the view, so the presentation changes without touching a single file.
-- Every sort order falls back to the creation date, because table.sort is not
-- stable and tied rows would otherwise swap places on each repaint.
--
-- Knows nothing about files: entries come from the store.
-------------------------------------------------------------------------------

local buffers = require("scratch.buffers")
local issue = require("scratch.issue")
local window = require("scratch.window")

local M = {}

--- A closed issue is marked like a markdown checkbox rather than spelled out
local function cell_status(entry)
    return entry.status == "done" and "x" or " "
end

local function cell_type(entry)
    return entry.type:upper()
end

local function cell_priority(entry)
    return entry.priority:upper()
end

--- The date column shows whichever date the list is ordered by, as a local
--- day: the creation time the file is named after, mtime for the last change,
--- and `closed` for the day the issue was closed - blank while it is open or
--- nobody knows.
---@param entry scratch.Issue
---@param sort string
---@return string
local function cell_date(entry, sort)
    if sort == "closed" then
        if entry.closed == nil then
            return ""
        end
        return os.date("%Y-%m-%d", entry.closed) --[[@as string]]
    end
    if sort == "updated" and entry.updated and entry.updated > 0 then
        -- os.date returns a table only when the format starts with "*t"
        return os.date("%Y-%m-%d", entry.updated) --[[@as string]]
    end
    if entry.created then
        return os.date("%Y-%m-%d", entry.created) --[[@as string]]
    end
    return entry.id:sub(1, 10)
end

--- The number a twin made in the same second carries after its time: 2 for
--- `...Z-2`, and 1 for the first of the second or for a name of no time
---@param entry scratch.Issue
---@return integer
local function twin_of(entry)
    local twin = entry.id:match("^%d%d%d%d%-%d%d%-%d%dT%d%d%-%d%d%-%d%dZ?%-(%d+)$")
    return tonumber(twin) or 1
end

--- What an issue is called: its heading, or - while it has none - the local
--- time it was made, so that two unnamed ones are told apart. The time only:
--- the date column beside it already carries the day.
---@param entry scratch.Issue
---@return string
local function name_of(entry)
    if entry.title then
        return entry.title
    end
    if entry.created == nil then
        return "(untitled) " .. entry.id
    end

    -- a twin made in the same second is told apart by its number
    local twin = twin_of(entry)
    local suffix = twin > 1 and ("-" .. twin) or ""
    return "(untitled) " .. os.date("%H:%M:%S", entry.created) .. suffix
end

--- Tags as they stand in front of the description, empty when there are none
---@param entry scratch.Issue
---@return string
local function tag_prefix(entry)
    if entry.tags == nil or #entry.tags == 0 then
        return ""
    end
    return "[" .. table.concat(entry.tags, ", ") .. "] "
end

---@param entry scratch.Issue
---@return string
local function cell_title(entry)
    return tag_prefix(entry) .. name_of(entry)
end

--- One colour axis, and it is priority: type is already legible as a word,
--- while HIGH and LOW read the same until they differ in colour. Everything
--- unimportant is dimmed instead of coloured, so the eye has one thing to
--- follow rather than two competing ones.
local priority_group = {
    critical = "ScratchIssueCritical",
    high = "ScratchIssueHigh",
    low = "ScratchIssueLow",
}

--- Groups the list defines, linked to whatever the colourscheme provides.
--- Marked default, so a user definition wins, and redefined on every repaint
--- because :colorscheme clears them.
local highlight_links = {
    ScratchIssueCritical = "DiagnosticError",
    ScratchIssueHigh = "DiagnosticWarn",
    ScratchIssueLow = "Comment",
    ScratchIssueDate = "Comment",
    ScratchIssueDone = "Comment",
    ScratchIssueTags = "Comment",
}

---@param entry scratch.Issue
---@return string|nil
local function hl_priority(entry)
    return priority_group[entry.priority]
end

---@return string
local function hl_date()
    return "ScratchIssueDate"
end

--- A narrowed column says so in place of its own name
---@param value string
---@return string
local function narrowed_header(value)
    return "(" .. value:upper() .. ")"
end

---@class scratch.Column
---@field header string
---@field width number: 0 means "take whatever is left"
---@field format fun(entry: scratch.Issue, sort: string): string
---@field hl (fun(entry: scratch.Issue): string|nil)|nil
---@field sorts table<string, string>|nil
---@field filter string|nil: view field this column stands for
---@field narrowed (fun(value: string, header: string): string)|nil

--- Columns are data, so changing what a cell looks like stays a one-liner.
--- `sorts` maps the orders a column stands for onto the name it takes while
--- that order is in effect. The active header is wrapped in angle brackets,
--- which name the keys that move the order; widths leave room for them.
---
--- `filter` names the view field the column shows, and `narrowed` says what
--- its header becomes while that field asks for something - so the filters in
--- effect are read off the list itself rather than off the window title.
---@type scratch.Column[]
local columns = {
    {
        header = " ",
        width = 2,
        format = cell_status,
        filter = "status",
        -- the mark a closed issue carries, and `*` when both are shown
        narrowed = function(value)
            if value == "done" then
                return "x"
            end
            return value == "any" and "*" or " "
        end,
    },
    {
        header = "Type",
        width = 9,
        format = cell_type,
        sorts = { type = "Type" },
        filter = "type",
        narrowed = narrowed_header,
    },
    {
        header = "Priority",
        width = 11,
        format = cell_priority,
        hl = hl_priority,
        sorts = { priority = "Priority" },
        filter = "priority",
        narrowed = narrowed_header,
    },
    {
        header = "Created",
        width = 12,
        format = cell_date,
        hl = hl_date,
        sorts = { created = "Created", updated = "Updated", closed = "Closed" },
    },
    {
        header = "Description",
        width = 0,
        format = cell_title,
        sorts = { title = "Description" },
        filter = "tag",
        -- where the tags stand in the rows below it
        narrowed = function(value, header)
            return "[" .. value .. "] " .. header
        end,
    },
}

--- Values a field cycles through, in order
local cycles = {
    type = { "bug", "feature", "refactor", "task" },
    priority = { "low", "normal", "high", "critical" },
    status = { "open", "done" },
}

local priority_rank = { critical = 1, high = 2, normal = 3, low = 4 }

--- task ranks last: being the default, it holds whatever was never classified
local type_rank = { bug = 1, feature = 2, refactor = 3, task = 4 }

--- Whether `a` was made after `b`: the order by creation, and what every
--- other order falls back to among equals, because table.sort is not stable
--- and tied rows would otherwise swap places on each repaint.
---
--- By the moment, the newest first, with a name of no time after the rest;
--- then by the number of a twin made in the same second; then by the id. Not
--- by the text of the name: it runs on two clocks, local before UTC, and it
--- would put `-10` before `-9`.
---@param a scratch.Issue
---@param b scratch.Issue
---@return boolean
local function newer(a, b)
    if a.created ~= b.created then
        if a.created == nil or b.created == nil then
            return a.created ~= nil
        end
        return a.created > b.created
    end
    local twin_a, twin_b = twin_of(a), twin_of(b)
    if twin_a ~= twin_b then
        return twin_a > twin_b
    end
    return a.id > b.id
end

--- Order by a ranked field, newest first among equals
---@param field string
---@param ranks table<string, number>
---@return function
local function by_rank(field, ranks)
    return function(a, b)
        local left = ranks[a[field]] or math.huge
        local right = ranks[b[field]] or math.huge
        if left ~= right then
            return left < right
        end
        return newer(a, b)
    end
end

--- Order by a moment, the newest first, with what has none after the rest:
--- an open issue under `closed`
---@param field string: updated or closed
---@return function
local function by_moment(field)
    return function(a, b)
        if a[field] ~= b[field] then
            if a[field] == nil or b[field] == nil then
                return a[field] ~= nil
            end
            return a[field] > b[field]
        end
        return newer(a, b)
    end
end

--- By what the issue is called, not by what its row starts with: the tags in
--- front of the description would otherwise quietly order the column by them
local function by_title(a, b)
    local left, right = name_of(a), name_of(b)
    if left ~= right then
        return left < right
    end
    return newer(a, b)
end

--- In the order the columns appear, so < and > walk the header left to right
local sorters = {
    { name = "type", compare = by_rank("type", type_rank) },
    { name = "priority", compare = by_rank("priority", priority_rank) },
    { name = "created", compare = newer },
    { name = "updated", compare = by_moment("updated") },
    { name = "closed", compare = by_moment("closed") },
    { name = "title", compare = by_title },
}

--- Look a sorter up by name, falling back to the first one
---@param name string
---@return table
local function sorter(name)
    for _, entry in ipairs(sorters) do
        if entry.name == name then
            return entry
        end
    end
    return sorters[1]
end

--- How the store is presented. Sorting and filtering live here and never
--- touch the files.
---
--- Each field narrows on its own and they add up: tag "gui" with type "bug"
--- asks for the bugs of that subsystem. nil means that axis asks nothing.
--- `status` always holds one of open, done or any, because all three are
--- worth showing in the header; the rest are nil until they are asked for.
---@class scratch.View
---@field sort string: name of a sorter
---@field status string: open|done|any
---@field type string|nil
---@field priority string|nil
---@field tag string|nil
local view = {
    sort = "created",
    status = "open",
}

--- Whether an issue survives the view's filters
---@param entry scratch.Issue
---@param opts scratch.View
---@return boolean
local function kept(entry, opts)
    if opts.status and opts.status ~= "any" and entry.status ~= opts.status then
        return false
    end
    if opts.type and entry.type ~= opts.type then
        return false
    end
    if opts.priority and entry.priority ~= opts.priority then
        return false
    end
    if opts.tag and not vim.tbl_contains(entry.tags or {}, opts.tag) then
        return false
    end
    return true
end

local state = {
    --- Which list to open with. A memory of the last one seen, the way init
    --- keeps the last note type - never the answer to "which list is this".
    scope = "local",

    --- One record per issue directory, because that is what a list shows: the
    --- local list of another project is another list, with rows and a cursor
    --- of its own, and a single buffer could not hold two of them. `fresh` is
    --- true until the list has been entered once.
    ---@type table<string, { bufnr: integer, line_map: table, fresh: boolean }>
    lists = {},
}

--- The record behind a buffer, or nil when the buffer is not a list of ours
---@param bufnr number
---@return table|nil
local function record(bufnr)
    local info = buffers.get(bufnr)
    if info == nil or info.kind ~= "list" then
        return nil
    end
    return state.lists[info.dir]
end

local namespace = vim.api.nvim_create_namespace("scratch.nvim/list")

--- Cleared once, when the module loads: clearing it per buffer would take the
--- autocommands of every list created before this one with it.
local augroup = vim.api.nvim_create_augroup("scratch.nvim-list", { clear = true })

--- Highlight group of the column header, so it does not read as another row.
--- Defined on every repaint because :colorscheme clears it, and marked default
--- so a user definition wins.
local header_group = "ScratchIssuesHeader"

local indent = "  "

--- Cut a line down to the window width.
--- strcharpart counts characters, which equals cells for the latin and
--- cyrillic titles this deals with.
---@param line string
---@param width number
---@return string
local function truncate(line, width)
    if width <= 0 or vim.fn.strdisplaywidth(line) <= width then
        return line
    end
    return vim.fn.strcharpart(line, 0, width)
end

--- Join pre-formatted cells into one padded line, and report where each cell
--- landed so it can be highlighted without measuring the line again.
---@param cells string[]
---@param width number
---@return string line, table[] spans: byte range of each cell
local function format_row(cells, width)
    local parts = {}
    local spans = {}
    local at = #indent

    for i, column in ipairs(columns) do
        local cell = cells[i] or ""
        spans[i] = { from = at, to = at + #cell }

        if column.width > 0 then
            parts[i] = cell .. string.rep(" ", math.max(1, column.width - #cell))
        else
            parts[i] = cell
        end
        at = at + #parts[i]
    end

    return truncate(indent .. table.concat(parts), width), spans
end

--- Highlights of one row. A closed issue is dimmed as a whole instead of
--- carrying per-column colour: it is done, and nothing in it is urgent.
---@param entry scratch.Issue
---@param spans table[]
---@param line string
---@param row number: zero-based
---@return table[]
local function row_marks(entry, spans, line, row)
    if entry.status == "done" then
        return { { row = row, from = 0, to = #line, group = "ScratchIssueDone" } }
    end

    local marks = {}
    for i, column in ipairs(columns) do
        local group = column.hl and column.hl(entry)
        -- a narrow window can cut a cell off entirely
        if group and spans[i].from < #line then
            table.insert(marks, {
                row = row,
                from = spans[i].from,
                to = math.min(spans[i].to, #line),
                group = group,
            })
        end
    end

    -- The tags open the description rather than hold a column of their own,
    -- and they are dimmed so the eye runs along the descriptions and takes
    -- them in beside it.
    local tags = #tag_prefix(entry)
    local from = spans[#columns].from
    if tags > 0 and from < #line then
        table.insert(marks, {
            row = row,
            from = from,
            to = math.min(from + tags, #line),
            group = "ScratchIssueTags",
        })
    end

    return marks
end

--- Paint a set of marks into the buffer
---@param bufnr number
---@param marks table[]
local function apply_marks(bufnr, marks)
    for _, mark in ipairs(marks) do
        vim.api.nvim_buf_set_extmark(bufnr, namespace, mark.row, mark.from, {
            end_col = mark.to,
            hl_group = mark.group,
        })
    end
end

--- Pre-format one entry into cells, one per column
---@param entry scratch.Issue
---@param sort string
---@return string[]
local function row_cells(entry, sort)
    local cells = {}
    for i, column in ipairs(columns) do
        cells[i] = column.format(entry, sort)
    end
    return cells
end

--- Window showing a list buffer, or -1 while it has none
---@param bufnr number
---@return number
local function list_win(bufnr)
    return vim.fn.bufwinid(bufnr)
end

--- Width available to a list, or a sane default while it has no window
---@param bufnr number
---@return number
local function window_width(bufnr)
    local winnr = list_win(bufnr)
    if winnr == -1 then
        return 80
    end
    return vim.api.nvim_win_get_width(winnr)
end

--- Lay entries out as text. Pure: the same entries and view give the same lines.
---@param entries scratch.Issue[]
---@param opts scratch.View
---@param width number
---@return string[] lines, table<number, scratch.Issue> line_map, table[] marks
function M.render(entries, opts, width)
    local shown = {}
    for _, entry in ipairs(entries) do
        if kept(entry, opts) then
            table.insert(shown, entry)
        end
    end
    table.sort(shown, sorter(opts.sort).compare)

    local narrowed = false
    local headers = {}
    for i, column in ipairs(columns) do
        local asked = column.filter and opts[column.filter]
        local active = column.sorts and column.sorts[opts.sort]

        headers[i] = column.header
        if active then
            headers[i] = "<" .. active .. ">"
        end
        if asked and column.narrowed then
            headers[i] = column.narrowed(asked, headers[i])
            narrowed = narrowed or column.filter ~= "status"
        end
    end

    -- one value on purpose: format_row also returns spans, and a table
    -- constructor would swallow them as a second line
    local header_line = format_row(headers, width)
    local lines = { header_line }
    local line_map = {}
    local marks = {}

    for _, entry in ipairs(shown) do
        local line, spans = format_row(row_cells(entry, opts.sort), width)
        table.insert(lines, line)
        line_map[#lines] = entry
        vim.list_extend(marks, row_marks(entry, spans, line, #lines - 1))
    end

    if #shown == 0 then
        -- The status is worth naming - "no open issues" is a different state
        -- of affairs from "none at all". What else was asked for stands in
        -- the header right above, so the notice does not repeat it.
        local notice = "No issues"
        if narrowed then
            notice = "No matching issues"
        elseif opts.status and opts.status ~= "any" then
            notice = "No " .. opts.status .. " issues"
        end
        table.insert(lines, indent .. notice)
    end

    return lines, line_map, marks
end

--- Put lines into the buffer, touching only the range that differs.
---
--- Replacing every line would be simpler and is wrong: a mark cannot survive
--- the deletion of the line it sits on, and the jumplist is made of marks. A
--- list repainted on every entry would drop the entry that C-o goes back to,
--- so the second jump into it would land on the first row.
---@param bufnr number
---@param lines string[]
local function set_lines(bufnr, lines)
    local shown = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

    local first = 1
    while first <= #shown and first <= #lines and shown[first] == lines[first] do
        first = first + 1
    end

    local last_shown, last_new = #shown, #lines
    while last_shown >= first and last_new >= first and shown[last_shown] == lines[last_new] do
        last_shown = last_shown - 1
        last_new = last_new - 1
    end

    if first > last_shown and first > last_new then
        return
    end

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(
        bufnr,
        first - 1,
        last_shown,
        false,
        vim.list_slice(lines, first, last_new)
    )
    vim.bo[bufnr].modifiable = false
end

--- Re-read the store and repaint the buffer, leaving the cursor on the issue
--- it stood on. A repaint may reorder the rows or drop one, so the row number
--- the cursor held says nothing: what it belongs to is the issue.
---@param bufnr number
function M.refresh(bufnr)
    local shown = record(bufnr)
    if shown == nil or not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end

    -- Rows are cut to the width of the window they are shown in, so off
    -- screen there is nothing to render against. Guessing a width produces
    -- rows that differ from the real ones, and replacing them would take the
    -- position of the buffer with them. Entering it repaints it anyway.
    local winnr = list_win(bufnr)
    if winnr == -1 then
        return
    end

    local pos = vim.api.nvim_win_get_cursor(winnr)
    local standing = shown.line_map[pos[1]]

    local scope = buffers.get(bufnr).scope
    local lines, line_map, marks = M.render(issue.list(scope), view, window_width(bufnr))
    shown.line_map = line_map

    set_lines(bufnr, lines)

    -- :colorscheme clears them, so they are declared on every repaint
    vim.api.nvim_set_hl(0, header_group, { bold = true, default = true })
    for group, link in pairs(highlight_links) do
        vim.api.nvim_set_hl(0, group, { link = link, default = true })
    end

    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    vim.api.nvim_buf_set_extmark(bufnr, namespace, 0, 0, {
        end_col = #lines[1],
        hl_group = header_group,
    })
    apply_marks(bufnr, marks)

    local row = pos[1]
    if standing then
        for at, entry in pairs(line_map) do
            if entry.path == standing.path then
                row = at
                break
            end
        end
    end
    pcall(vim.api.nvim_win_set_cursor, winnr, { math.min(row, #lines), pos[2] })
end

--- Show an issue as an ordinary file buffer, so writing, undo and C-o back
--- to the list work as they do anywhere else.
---
--- Deliberately not :edit. That command reuses the current buffer when it is
--- empty and unmodified - exactly what a note looks like once its entries
--- have been moved out - and the note buffer would silently turn into the
--- file while still being registered as a note.
---@param path string
function M.open(path)
    if not window.is_open() then
        -- open on the list, so C-o from the issue lands there
        window.open(M.buffer())
    end

    local bufnr = vim.fn.bufadd(path)
    buffers.set(bufnr, { kind = "issue", path = path })
    window.swap_to(bufnr)
end

--- Create an issue and show it, with the cursor left where the work is: on
--- the heading while the issue has none, at the end of the body once it has.
--- The name is typed into the card itself rather than asked for beforehand,
--- so there is one way to write an issue however it was started.
---@param scope string
---@param fields table|nil: type, priority, title, body
---@return string path
function M.new(scope, fields)
    fields = fields or {}
    local path = issue.create(scope, fields)
    M.open(path)

    local bufnr = vim.api.nvim_get_current_buf()
    if fields.title and fields.title ~= "" then
        -- Not `normal! G`: that is a jump, and its jumplist entry would make
        -- the first C-o land in this very buffer instead of going back.
        pcall(vim.api.nvim_win_set_cursor, 0, { vim.api.nvim_buf_line_count(bufnr), 0 })
        return path
    end

    for row, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
        if line:match("^#%s") then
            pcall(vim.api.nvim_win_set_cursor, 0, { row, math.max(#line - 1, 0) })
            break
        end
    end

    return path
end

--- The issue the cursor stands on and the list holding it, or nil on the header
---@return scratch.Issue|nil, table|nil
local function entry_under_cursor()
    local shown = record(vim.api.nvim_get_current_buf())
    return shown and shown.line_map[vim.api.nvim_win_get_cursor(0)[1]], shown
end

--- The issue under the cursor, while its file is still there. A file deleted
--- outside Neovim leaves its row behind until the list is rebuilt; a key that
--- needs the file rebuilds the list instead, so the row goes and the key acts
--- on nothing, rather than failing on the file or opening a card for it.
---@return scratch.Issue|nil, table|nil
local function entry_on_disk()
    local entry, shown = entry_under_cursor()
    if entry and vim.fn.filereadable(entry.path) == 0 then
        M.refresh(vim.api.nvim_get_current_buf())
        return nil, nil
    end
    return entry, shown
end

--- Open the issue under the cursor
local function open_entry()
    local entry = entry_on_disk()
    if entry then
        M.open(entry.path)
    end
end

--- Delete the issue under the cursor, file and all. Asked about first: this
--- is the one key here that destroys something, and the file is the issue.
local function delete_entry()
    local bufnr = vim.api.nvim_get_current_buf()
    local entry = entry_on_disk()
    if entry == nil then
        return
    end

    if vim.fn.confirm("Delete " .. cell_title(entry) .. "?", "&Yes\n&No", 2) ~= 1 then
        return
    end

    -- Force, because the answer above was about the issue, not about the
    -- buffer: a copy left open and edited elsewhere must not keep the file
    -- alive after the user said to remove it.
    local shown_in = vim.fn.bufnr(entry.path)
    if shown_in ~= -1 then
        buffers.forget(shown_in)
        pcall(vim.api.nvim_buf_delete, shown_in, { force = true })
    end

    vim.fn.delete(entry.path)
    M.refresh(bufnr)
end

--- Re-read the file's buffer after the store changed it on disk.
---
--- An issue shown in the scratch window is written the moment it stops being
--- visible, so by the time the list is reachable its buffer is clean. A copy
--- open elsewhere is not covered by that rule and may still hold changes;
--- re-reading it would fail, so it is left alone.
---@param path string
local function reload_buffer(path)
    local bufnr = vim.fn.bufnr(path)
    if bufnr == -1 or not vim.api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].modified then
        return
    end
    vim.api.nvim_buf_call(bufnr, function()
        vim.cmd("silent edit")
    end)
end

--- Repaint a single row in place
---@param bufnr number
---@param row number
---@param entry scratch.Issue
local function repaint_row(bufnr, row, entry)
    local line, spans = format_row(row_cells(entry, view.sort), window_width(bufnr))

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, { line })
    vim.bo[bufnr].modifiable = false

    -- the row may have just become a closed one, so its old marks go too
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, row - 1, row)
    apply_marks(bufnr, row_marks(entry, spans, line, row - 1))
end

--- Move the field of the issue under the cursor to its next value
---@param field string
local function cycle_field(field)
    local bufnr = vim.api.nvim_get_current_buf()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local entry, shown = entry_on_disk()
    if entry == nil then
        return
    end
    -- an entry always comes with the list holding it
    ---@cast shown -nil

    -- Reopening takes the closing date away, and the next S would stamp a new
    -- one, so a stray S on a closed issue would lose the date for good
    if field == "status" and entry.status == "done" then
        local question = "Reopen " .. cell_title(entry)
        if entry.closed then
            question = question .. ", closed " .. os.date("%Y-%m-%d %H:%M:%S", entry.closed)
        end
        if vim.fn.confirm(question .. "?", "&Yes\n&No", 2) ~= 1 then
            return
        end
    end

    local values = cycles[field]
    local next_index = 1
    for i, value in ipairs(values) do
        if entry[field] == value then
            next_index = i % #values + 1
            break
        end
    end

    issue.set(entry.path, field, values[next_index])
    reload_buffer(entry.path)

    -- Repaint this row only. A full rebuild would drop a closed issue from
    -- under the cursor, and the next keypress would land on whatever slid
    -- into its place. The filter applies when the list is next built.
    -- Read back rather than patched: the write moved the mtime as well.
    local fresh = issue.parse(entry.path)
    shown.line_map[row] = fresh
    repaint_row(bufnr, row, fresh)
end

--- Narrow the list to the value the issue under the cursor carries, or widen
--- it again when that is what it already shows. Asking of the row under the
--- cursor rather than of a menu: the value you want is almost always in front
--- of you, and a list narrowed to something absent would show nothing.
---
--- With no row to ask - an empty list, the header - the key widens instead.
--- Otherwise a filter that leaves nothing on screen, or one carried into a
--- scope where nothing matches, could not be taken off again.
---@param field string: type or priority
local function filter_by(field)
    local entry = entry_under_cursor()
    local value = entry and entry[field]

    view[field] = (value ~= nil and view[field] ~= value) and value or nil
    M.refresh(vim.api.nvim_get_current_buf())
end

--- Walk the tags of the issue under the cursor, then back to no filter, so
--- an issue in several groups reaches each of them from the same key. An
--- issue without tags, or no issue at all, widens - see filter_by.
local function filter_by_tag()
    local entry = entry_under_cursor()
    local tags = entry and entry.tags or {}

    local at = 0
    for i, tag in ipairs(tags) do
        if view.tag == tag then
            at = i
            break
        end
    end

    view.tag = tags[at + 1]
    M.refresh(vim.api.nvim_get_current_buf())
end

--- open, then done, then both. Closed issues are otherwise unreachable: the
--- default view drops them, and nothing else brings them back.
local function cycle_status_filter()
    local order = { open = "done", done = "any", any = "open" }
    view.status = order[view.status] or "open"
    M.refresh(vim.api.nvim_get_current_buf())
end

--- Move to the next or previous sort order. The repaint carries the cursor
--- through the reshuffling on its own.
---@param offset number: 1 for next, -1 for previous
local function cycle_sort(offset)
    local index = 1
    for i, candidate in ipairs(sorters) do
        if candidate.name == view.sort then
            index = i
            break
        end
    end
    view.sort = sorters[(index - 1 + offset) % #sorters + 1].name

    M.refresh(vim.api.nvim_get_current_buf())
    window.update()
end

--- Switch between the local and the global list. Each is a buffer of its own,
--- so showing one is an ordinary swap and the window does the rest.
local function toggle_scope()
    state.scope = state.scope == "local" and "global" or "local"
    window.swap_to(M.buffer())
end

--- What the list answers to. One table, so the keymaps, the footer and the
--- help are the same three columns read three ways and cannot drift apart -
--- which is how the footer once came to promise something that was no longer
--- true. `brief` marks what the footer has room for.
---@param scope string: the scope of the buffer being set up
---@return scratch.Key[]
local function keymaps(scope)
    return {
        { key = "q", desc = "close the window", brief = "close", run = window.close },
        {
            key = "<CR>",
            desc = "open the issue under the cursor",
            brief = "open",
            run = open_entry,
        },
        {
            key = "A",
            desc = "new issue, opened on its heading",
            brief = "new",
            run = function()
                M.new(scope)
            end,
        },
        { key = "D", desc = "delete the issue, after confirming", run = delete_entry },
        -- Tab is the same keycode as C-i: mapping it would eat the jump forward
        { key = "<S-Tab>", desc = "switch between local and global", run = toggle_scope },

        -- Upper case changes the field of an issue, lower case narrows the
        -- list by it: S closes an issue, s asks to see closed ones.
        {
            key = "T",
            desc = "cycle the type of the issue",
            run = function()
                cycle_field("type")
            end,
        },
        {
            key = "P",
            desc = "cycle its priority",
            run = function()
                cycle_field("priority")
            end,
        },
        {
            key = "S",
            desc = "open it or close it",
            run = function()
                cycle_field("status")
            end,
        },

        {
            key = "t",
            desc = "narrow to that type",
            run = function()
                filter_by("type")
            end,
        },
        {
            key = "p",
            desc = "narrow to that priority",
            run = function()
                filter_by("priority")
            end,
        },
        { key = "s", desc = "show open, closed, then both", run = cycle_status_filter },
        -- `#` rather than `g`: g is the door to gg, gj and the rest, and
        -- taking it would cost the list its way back to the first row
        { key = "#", desc = "narrow to each of its tags in turn", run = filter_by_tag },

        {
            key = ">",
            desc = "next sort order",
            run = function()
                cycle_sort(1)
            end,
        },
        {
            key = "<",
            desc = "previous sort order",
            run = function()
                cycle_sort(-1)
            end,
        },
    }
end

--- The keys of the list, without the handlers: what the window puts in the
--- footer and in the help
---@return scratch.Key[]
function M.keys()
    return keymaps(state.scope)
end

--- The buffer of the list to show, created on first use, always ready to go
---@return number bufnr
function M.buffer()
    local scope = state.scope
    local dir = issue.dir(scope)
    local shown = state.lists[dir]

    if shown == nil or not vim.api.nvim_buf_is_valid(shown.bufnr) then
        -- Named after the directory it lists, so that every project gets a
        -- buffer of its own, and so that :edit and plugins that open in the
        -- current window create their own instead of taking this one over
        local bufnr = vim.fn.bufadd("scratch://issues" .. dir)
        vim.fn.bufload(bufnr)
        buffers.set(bufnr, { kind = "list", scope = scope, dir = dir })

        vim.bo[bufnr].buftype = "nofile"
        vim.bo[bufnr].filetype = "scratchissues"
        vim.bo[bufnr].buflisted = false
        vim.bo[bufnr].swapfile = false
        vim.bo[bufnr].bufhidden = "hide"
        vim.bo[bufnr].modifiable = false

        window.bind(bufnr, keymaps(scope))

        -- Coming back from an issue must show what was just edited. The list
        -- entered is also the one to open with next time, the same way the
        -- note last seen decides which note :ScratchToggle shows.
        vim.api.nvim_create_autocmd("BufEnter", {
            group = augroup,
            buffer = bufnr,
            callback = function()
                state.scope = scope
                M.refresh(bufnr)

                -- The header answers to no key, so a list is entered on its
                -- first issue. Only the first time: after that the position
                -- is the one the buffer was left on.
                if shown and shown.fresh then
                    shown.fresh = false
                    pcall(vim.api.nvim_win_set_cursor, 0, { 2, 0 })
                end
            end,
        })

        shown = { bufnr = bufnr, line_map = {}, fresh = true }
        state.lists[dir] = shown
    end

    -- Not repainted here: that happens on entering the buffer, which is the
    -- first moment there is a window to size the rows against.
    return shown.bufnr
end

--- Scope of the list to open with: a memory of the last one seen
---@return string
function M.scope()
    return state.scope
end

--- Name of the sort order in effect
---@return string
function M.sort()
    return view.sort
end

return M
