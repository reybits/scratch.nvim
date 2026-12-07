-------------------------------------------------------------------------------
-- scratch.nvim - Floating scratch notes and lightweight issue tracking.
--
-- Author: Andrey Ugolnik
-- License: MIT
-- GitHub: https://github.com/reybits/scratch.nvim
--
-- The issue store: one markdown file per issue, named after its creation
-- time in UTC, so the store needs no counter. Names from before UTC carry no
-- `Z` and are local time; they are read as such rather than renamed, because
-- other notes refer to issues by name, and with two clocks among the names
-- the order is the moment the store reports, not the text of the name. Only
-- the frontmatter and the first heading are read; the rest of the file is
-- none of its business, and a file written by hand without frontmatter still
-- shows up.
--
-- Knows nothing about buffers or windows.
-------------------------------------------------------------------------------

local paths = require("scratch.paths")

local M = {}

--- Only the head of a file is read: frontmatter plus the title line
local head_lines = 20

--- Fields every issue carries, with the values used when a file omits them
local defaults = {
    type = "task",
    priority = "normal",
    status = "open",
}

--- When an issue was closed is written in UTC, and the `Z` says so: a time
--- without one is local
local closed_format = "!%Y-%m-%dT%H:%M:%SZ"

---@class scratch.Issue
---@field path string
---@field id string: file name without extension, also the creation time
---@field created integer|nil: when it was made, read from the id; nil for a name of no time
---@field type string: bug|feature|refactor|task
---@field priority string: low|normal|high|critical
---@field status string: open|done
---@field tags string[]: what the issue belongs to, empty when it says nothing
---@field closed integer|nil: when it was closed, nil while open or when unknown
---@field title string|nil: nil until the issue is given a heading
---@field updated number: file mtime, not a stored field

--- Split a frontmatter list: "age, gui" gives { "age", "gui" }. The one field
--- that is not a single value, kept flat so the file stays plain key: value.
---@param value string
---@return string[]
local function split_tags(value)
    local tags = {}
    for tag in value:gmatch("[^,]+") do
        tag = vim.trim(tag)
        if tag ~= "" then
            table.insert(tags, tag)
        end
    end
    return tags
end

--- Days from 1970-01-01 to a date of the calendar. A UTC time becomes a
--- moment by arithmetic alone: os.time reads its argument as local time, and
--- undoing the offset afterwards goes wrong around a change of the clocks.
---@param year integer
---@param month integer
---@param day integer
---@return integer
local function days_since_epoch(year, month, day)
    -- the year is counted from March, so the leap day falls at its end
    if month <= 2 then
        year = year - 1
    end
    local era = math.floor(year / 400)
    local year_of_era = year - era * 400
    local month_from_march = (month + 9) % 12
    local day_of_year = math.floor((153 * month_from_march + 2) / 5) + day - 1
    local day_of_era = year_of_era * 365
        + math.floor(year_of_era / 4)
        - math.floor(year_of_era / 100)
        + day_of_year
    return era * 146097 + day_of_era - 719468
end

--- A moment from a written time: `2026-12-07` alone, or followed by a `T` or a
--- space and `15:51` or `15:51:56`, with a `Z` at the end making that UTC;
--- without one it is local. Anything else is not a time, and neither is a
--- date or a time of day that does not exist.
---@param text string
---@return integer|nil
local function to_time(text)
    local year, month, day, rest = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
    if year == nil then
        return nil
    end

    local hour, minute, second, zone = "0", "0", "0", ""
    if rest ~= "" then
        hour, minute, second, zone = rest:match("^[T ](%d%d):(%d%d):(%d%d)(Z?)$")
        if hour == nil then
            hour, minute, zone = rest:match("^[T ](%d%d):(%d%d)(Z?)$")
            second = "0"
        end
        if hour == nil then
            return nil
        end
    end

    local fields = {
        year = tonumber(year),
        month = tonumber(month),
        day = tonumber(day),
        hour = tonumber(hour),
        min = tonumber(minute),
        sec = tonumber(second),
    }
    local moment
    if zone == "Z" then
        moment = days_since_epoch(fields.year, fields.month, fields.day) * 86400
            + fields.hour * 3600
            + fields.min * 60
            + fields.sec
    else
        moment = os.time(fields)
    end

    -- A time is one that reads back as written: os.time quietly turns
    -- 2026-02-30 into March, and the arithmetic is no stricter
    local back = moment and os.date(zone == "Z" and "!*t" or "*t", moment) --[[@as osdate]]
    for _, key in ipairs({ "year", "month", "day", "hour", "min", "sec" }) do
        if back == nil or back[key] ~= fields[key] then
            return nil
        end
    end
    return moment
end

--- The store's reading of a written time, for what shows one beside the
--- store: the card draws the local time over a `closed` value in UTC
M.time = to_time

--- When an issue was made, from its name: `2026-12-07T15-51-56Z` is UTC, a
--- name without the `Z` is local, and what follows (`-2`) only tells apart
--- issues made in the same second. A name of anything else gives nothing.
---@param id string
---@return integer|nil
local function created_from(id)
    local date, hour, minute, second, zone, rest =
        id:match("^(%d%d%d%d%-%d%d%-%d%d)T(%d%d)%-(%d%d)%-(%d%d)(Z?)(.*)$")
    if date == nil or (rest ~= "" and rest:match("^%-%d+$") == nil) then
        return nil
    end
    return to_time(date .. "T" .. hour .. ":" .. minute .. ":" .. second .. zone)
end

--- todo-comments keywords mapped onto issue types, so a comment in the code
--- can seed an issue. Keys follow that plugin's default keyword set.
local keyword_types = {
    FIX = "bug",
    FIXME = "bug",
    BUG = "bug",
    FIXIT = "bug",
    ISSUE = "bug",
    TODO = "task",
    HACK = "refactor",
    PERF = "task",
    OPTIM = "task",
    WARN = "task",
    XXX = "task",
    NOTE = "task",
    TEST = "task",
}

--- Read a todo comment: "// BUG: text" gives a type and a title.
--- The scoped form "// BUG(ref): text" is accepted too.
---@param line string
---@return table|nil
function M.from_comment(line)
    local keyword, text = line:match("(%u[%u%d_]*)%s*%b()%s*:%s*(.*)$")
    if keyword == nil then
        keyword, text = line:match("(%u[%u%d_]*)%s*:%s*(.*)$")
    end
    if keyword == nil or keyword_types[keyword] == nil then
        return nil
    end
    return { type = keyword_types[keyword], title = vim.trim(text) }
end

--- Directory holding the issues of a scope
---@param scope string: "local" or "global"
---@return string
function M.dir(scope)
    return paths.scope_dir(scope) .. "/issues"
end

--- Read an issue file. Everything below the title stays opaque to the store.
---@param path string
---@return scratch.Issue
function M.parse(path)
    local issue = vim.tbl_extend("force", {}, defaults)
    issue.path = path
    issue.id = vim.fn.fnamemodify(path, ":t:r")
    issue.created = created_from(issue.id)
    issue.tags = {}
    -- Left nil when the file carries no heading: an issue waiting to be named
    -- is a fact about the store, and how to show it is the list's business
    issue.title = nil
    -- Kept out of the frontmatter: the filesystem already tracks it
    issue.updated = vim.fn.getftime(path)

    local lines = vim.fn.readfile(path, "", head_lines)
    local body_start = 1

    if lines[1] == "---" then
        for i = 2, #lines do
            if lines[i] == "---" then
                body_start = i + 1
                break
            end
            local key, value = lines[i]:match("^(%w+):%s*(.-)%s*$")
            if key == "tags" then
                issue.tags = split_tags(value)
            elseif key == "closed" then
                issue.closed = to_time(value)
            elseif key and defaults[key] then
                issue[key] = value
            end
        end
    end

    -- Whether an issue is closed is the status's to say; the date only says
    -- when. One left behind on an issue reopened by hand does not count.
    if issue.status ~= "done" then
        issue.closed = nil
    end

    for i = body_start, #lines do
        local title = lines[i]:match("^#%s+(.+)$")
        if title then
            issue.title = title
            break
        end
    end

    return issue
end

--- Every issue of a scope, in whatever order the directory yields
---@param scope string
---@return scratch.Issue[]
function M.list(scope)
    local files = vim.fn.glob(M.dir(scope) .. "/*.md", false, true)
    local issues = {}
    for _, path in ipairs(files) do
        table.insert(issues, M.parse(path))
    end
    return issues
end

--- Put one frontmatter field into `lines`, or take it out when `value` is
--- nil. Lines without frontmatter get one, unless there is nothing to put.
--- A field already there is changed where it stands; a new one goes to the
--- end of the frontmatter, except `closed`, which goes right after the
--- status it dates.
---@param lines string[]
---@param field string
---@param value string|nil
local function put(lines, field, value)
    local entry = value and (field .. ": " .. value)

    if lines[1] ~= "---" then
        if entry then
            table.insert(lines, 1, "---")
            table.insert(lines, 2, entry)
            table.insert(lines, 3, "---")
            table.insert(lines, 4, "")
        end
        return
    end

    local closing = nil
    local status_at = nil
    for i = 2, #lines do
        if lines[i]:match("^" .. field .. ":") then
            if entry then
                lines[i] = entry
            else
                table.remove(lines, i)
            end
            return
        end
        if lines[i]:match("^status:") then
            status_at = i
        end
        if lines[i] == "---" then
            closing = i
            break
        end
    end

    if entry == nil then
        return
    end
    local at = closing or 2
    if field == "closed" and status_at then
        at = status_at + 1
    end
    table.insert(lines, at, entry)
end

--- Change one frontmatter field, leaving the body untouched. A file written
--- by hand without frontmatter gets one.
---
--- Closing an issue stamps the moment in `closed` and reopening takes it
--- away. Only a change of status moves it, so closing an issue that is
--- already closed keeps the date it was closed on.
---@param path string
---@param field string
---@param value string
function M.set(path, field, value)
    local was = M.parse(path).status
    local lines = vim.fn.readfile(path)

    put(lines, field, value)
    if field == "status" and value ~= was then
        local stamp = nil
        if value == "done" then
            -- os.date returns a table only when the format starts with "*t"
            stamp = os.date(closed_format) --[[@as string]]
        end
        put(lines, "closed", stamp)
    end

    vim.fn.writefile(lines, path)
end

--- Write a new issue
---@param scope string
---@param fields table: type, priority, tags, title, body
---@return string path
function M.create(scope, fields)
    local dir = M.dir(scope)
    if vim.fn.isdirectory(dir) == 0 then
        vim.fn.mkdir(dir, "p")
    end

    -- The file name is the creation time in UTC, so the store needs no
    -- counter; the `Z` tells it from the local names written before
    local id = os.date("!%Y-%m-%dT%H-%M-%SZ")
    local path = dir .. "/" .. id .. ".md"
    local suffix = 1
    while vim.fn.filereadable(path) == 1 do
        suffix = suffix + 1
        path = dir .. "/" .. id .. "-" .. suffix .. ".md"
    end

    local lines = {
        "---",
        "type: " .. (fields.type or defaults.type),
        "priority: " .. (fields.priority or defaults.priority),
        "status: " .. defaults.status,
        -- Written even when empty: the card is where fields are edited by
        -- hand, and a field that is never shown is a field nobody knows about
        "tags: " .. table.concat(fields.tags or {}, ","),
        "---",
        "",
        "# " .. (fields.title or ""),
        "",
    }
    vim.list_extend(lines, fields.body or {})

    vim.fn.writefile(lines, path)
    return path
end

return M
