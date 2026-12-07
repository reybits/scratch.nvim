-------------------------------------------------------------------------------
-- scratch.nvim - Floating scratch notes and lightweight issue tracking.
--
-- Author: Andrey Ugolnik
-- License: MIT
-- GitHub: https://github.com/reybits/scratch.nvim
--
-- What an issue card shows beyond its text: the time it was closed is stored
-- in UTC and drawn over in local time. Off the cursor line only, the way an
-- inline markdown preview does it, so the value that is written - and edited -
-- is always one move away.
--
-- Knows nothing about windows or the list: a card is a buffer the registry
-- knows as an issue.
-------------------------------------------------------------------------------

local buffers = require("scratch.buffers")
local issue = require("scratch.issue")

local M = {}

local namespace = vim.api.nvim_create_namespace("scratch.nvim/card")

--- The store reads no further than this for its fields
local head_lines = 20

--- Draw the local time over a `closed` value in UTC, unless the cursor
--- stands on its line. An overlay rather than conceal: conceal depends on
--- 'conceallevel', which markdown renderers switch back and forth.
---@param bufnr integer
local function render(bufnr)
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, head_lines, false)
    if lines[1] ~= "---" then
        return
    end

    local cursor_row = nil
    if vim.api.nvim_get_current_buf() == bufnr then
        cursor_row = vim.api.nvim_win_get_cursor(0)[1]
    end

    for row = 2, #lines do
        if lines[row] == "---" then
            return
        end
        local column, value = lines[row]:match("^closed:%s*()(.-)%s*$")
        local moment = value and value:sub(-1) == "Z" and issue.time(value)
        if moment and row ~= cursor_row then
            -- as precise as what is written, and as wide, so it covers it
            local format = value:match(":%d%d:%d%dZ$") and "%Y-%m-%d %H:%M:%S" or "%Y-%m-%d %H:%M"
            local shown = os.date(format, moment) --[[@as string]]
            vim.api.nvim_buf_set_extmark(bufnr, namespace, row - 1, column - 1, {
                virt_text = { { shown .. string.rep(" ", #value - #shown) } },
                virt_text_pos = "overlay",
                -- no group of its own: the time takes the colour of the value
                hl_mode = "combine",
            })
        end
    end
end

--- Keep every card drawn. Each event is one way what is drawn can go stale:
--- the card shown, or read again (a reload takes the marks with the text);
--- changed in normal mode; the cursor moving onto the line or off it, which
--- also draws a value edited in insert mode once the cursor leaves it.
function M.setup()
    local augroup = vim.api.nvim_create_augroup("scratch.nvim-card", { clear = true })
    vim.api.nvim_create_autocmd(
        { "BufWinEnter", "BufReadPost", "TextChanged", "CursorMoved", "CursorMovedI" },
        {
            group = augroup,
            callback = function(args)
                local info = buffers.get(args.buf)
                if info and info.kind == "issue" then
                    render(args.buf)
                end
            end,
        }
    )
end

return M
