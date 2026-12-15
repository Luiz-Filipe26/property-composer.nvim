local utils = require("property_composer.support.utils")

local ROUNDED_BORDER_SIZE = 2

---@class PropertyComposerEditorPosition
---@field window integer Explicit window ID.
---@field row integer One-based buffer line.
---@field column integer Zero-based byte column.

---@alias PropertyComposerFloatPlacement "above"|"below"

---@class PropertyComposerAnchoredWindowOptions
---@field width integer Desired content width in screen cells.
---@field height integer Desired content height in screen rows.
---@field placement_order? PropertyComposerFloatPlacement[] Allowed sides in order of preference. Defaults to above, then below.

---@class PropertyComposerCenteredWindowOptions
---@field width integer Desired content width in screen cells.
---@field height integer Desired content height in screen rows.

---@class NvimEditorBufferObserver
---@field on_change? fun() Invoked after text changes or reload, possibly under textlock.
---@field on_end fun() Invoked once on detach or wipeout. Defer editor changes from this callback.

---@class NvimEditorWindowOptions
---@field title? string Overrides the title in the native window config.
---@field wrap? boolean Applied to the new window after it opens.

---@class NvimEditorHighlightConfig
---@field row integer One-based buffer line.
---@field start_column integer Zero-based byte column.
---@field end_column integer Exclusive zero-based byte column on the same line.
---@field hl_group string
---@field clear_buffer? boolean Clear this namespace in the buffer before highlighting. Defaults to false.

---@class NvimEditorVirtualLinesConfig
---@field row integer One-based buffer line.
---@field lines [string, string][][]
---@field above? boolean Render above the anchor line. Defaults to false.

---@class NvimEditorNamespaceContext
---@field id integer Native Neovim namespace ID.
---@field clear_buffer fun(self: NvimEditorNamespaceContext, buffer_id: integer)
---@field highlight fun(self: NvimEditorNamespaceContext, buffer_id: integer, config: NvimEditorHighlightConfig)
---@field set_virtual_lines fun(self: NvimEditorNamespaceContext, buffer_id: integer, config: NvimEditorVirtualLinesConfig): integer Returns the extmark ID.

---@alias ResizeScope "editor"|"window"|"window_and_editor"

---@class ResizeOptions
---@field scope ResizeScope
---@field window_id? integer Required for scopes that observe WinResized.

local DEFAULT_PLACEMENT_ORDER = { "above", "below" }
local RESIZE_EVENTS_BY_SCOPE = {
    editor = { "VimResized" },
    window = { "WinResized" },
    window_and_editor = { "WinResized", "VimResized" },
}
local running_insert_leave_callback = false
local M, P

---@class PropertyComposerNvimEditor
M = {
    ---Read all buffer lines joined by newlines, without appending a final newline.
    ---@param buffer_id integer
    ---@return string
    get_buffer_text = function(buffer_id)
        return table.concat(vim.api.nvim_buf_get_lines(buffer_id, 0, -1, true), "\n")
    end,

    ---Read from the start of the buffer up to, but excluding, the given byte column.
    ---@param buffer_id integer
    ---@param row integer One-based buffer line.
    ---@param column integer Zero-based byte column.
    ---@return string
    get_buffer_prefix = function(buffer_id, row, column)
        local lines = vim.api.nvim_buf_get_lines(buffer_id, 0, row, true)
        lines[row] = lines[row]:sub(1, column)
        return table.concat(lines, "\n")
    end,

    ---Read an existing buffer line by its one-based line number.
    ---@param buffer_id integer
    ---@param row integer
    ---@return string
    get_buffer_line = function(buffer_id, row)
        return vim.api.nvim_buf_get_lines(buffer_id, row - 1, row, true)[1]
    end,

    ---Read the cursor position in buffer coordinates.
    ---@param window_id integer Explicit window ID.
    ---@return PropertyComposerEditorPosition
    get_cursor_position = function(window_id)
        local position = vim.api.nvim_win_get_cursor(window_id)
        return { window = window_id, row = position[1], column = position[2] }
    end,

    ---Read the cursor's one-based buffer line.
    ---@param window_id integer
    ---@return integer
    get_cursor_row = function(window_id)
        return vim.api.nvim_win_get_cursor(window_id)[1]
    end,

    ---Read the full line under the cursor of the given window.
    ---@param window_id integer
    ---@return string
    get_cursor_line = function(window_id)
        return M.get_buffer_line(vim.api.nvim_win_get_buf(window_id), M.get_cursor_row(window_id))
    end,

    ---Read the bytes before the cursor on its current line.
    ---@param window_id integer
    ---@return string
    get_cursor_line_prefix = function(window_id)
        local position = M.get_cursor_position(window_id)
        local line = M.get_buffer_line(vim.api.nvim_win_get_buf(window_id), position.row)
        return line:sub(1, position.column)
    end,

    ---Move the cursor to byte column zero of a one-based buffer line.
    ---@param window_id integer
    ---@param row integer
    move_cursor_to_line_start = function(window_id, row)
        vim.api.nvim_win_set_cursor(window_id, { row, 0 })
    end,

    ---Focus a writing surface and begin inserting at its current cursor.
    ---@param window integer
    start_insert = function(window)
        vim.api.nvim_set_current_win(window)
        P.request_insert(window, false)
    end,

    ---Focus a writing surface and begin inserting at the given byte column.
    ---At the end of the line, append after its last character.
    ---@param position PropertyComposerEditorPosition
    start_insert_at = function(position)
        vim.api.nvim_set_current_win(position.window)
        vim.api.nvim_win_set_cursor(position.window, { position.row, position.column })
        P.request_insert(position.window, position.column >= #M.get_cursor_line(position.window))
    end,

    ---Focus the window and begin inserting at the end of its buffer.
    ---@param window integer
    start_insert_at_end = function(window)
        local buffer = vim.api.nvim_win_get_buf(window)
        local row = vim.api.nvim_buf_line_count(buffer)
        local line = M.get_buffer_line(buffer, row)
        M.start_insert_at({ window = window, row = row, column = #line })
    end,

    ---Measure the widest line in screen cells, starting each line at column zero.
    ---@param lines string[]
    ---@return integer
    get_max_display_width = function(lines)
        local width = 0
        for _, line in ipairs(lines) do
            width = math.max(width, vim.fn.strdisplaywidth(line))
        end
        return width
    end,

    ---Return the maximum content width of a rounded float in screen cells.
    ---@return integer
    get_max_rounded_float_width = function()
        return math.max(0, vim.o.columns - ROUNDED_BORDER_SIZE)
    end,

    ---Return the window's text width in screen cells, excluding its left margin.
    ---@param window_id integer
    ---@return integer
    get_window_text_width = function(window_id)
        local info = vim.fn.getwininfo(window_id)[1]
        return info.width - info.textoff
    end,

    ---Fit a rounded float around a visible buffer position.
    ---Prefer the first side that fits the full height. Otherwise use the side with
    ---the most room, breaking ties by preference. Return nil if no content fits.
    ---@param anchor PropertyComposerEditorPosition
    ---@param options PropertyComposerAnchoredWindowOptions
    ---@return vim.api.keyset.win_config?
    fit_anchored_window = function(anchor, options)
        if not vim.api.nvim_win_is_valid(anchor.window) then
            return nil
        end
        if anchor.row > vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(anchor.window)) then
            return nil
        end

        local position = vim.fn.screenpos(anchor.window, anchor.row, anchor.column + 1)
        local max_width = M.get_max_rounded_float_width()
        local width = math.min(options.width, max_width)
        if position.row == 0 or position.col == 0 or width < 1 then
            return nil
        end

        local last_screen_row = vim.o.lines - math.max(1, vim.o.cmdheight)
        local available_height = {
            above = position.row - 1 - ROUNDED_BORDER_SIZE,
            below = last_screen_row - position.row - ROUNDED_BORDER_SIZE,
        }
        local side, height = P.choose_float_placement(
            options.height,
            available_height,
            options.placement_order or DEFAULT_PLACEMENT_ORDER
        )
        if not side then
            return nil
        end

        return {
            relative = "editor",
            row = side == "above" and (position.row - 1 - height - ROUNDED_BORDER_SIZE) or position.row,
            col = math.min(position.col - 1, max_width - width),
            width = width,
            height = height,
            border = "rounded",
            style = "minimal",
        }
    end,

    ---Center a rounded float in the editor above the command area.
    ---Clamp its content dimensions and return nil if no content fits.
    ---@param options PropertyComposerCenteredWindowOptions
    ---@return vim.api.keyset.win_config?
    fit_centered_window = function(options)
        local available_rows = vim.o.lines - math.max(1, vim.o.cmdheight)
        local width = math.min(options.width, M.get_max_rounded_float_width())
        local height = math.min(options.height, available_rows - ROUNDED_BORDER_SIZE)
        if width < 1 or height < 1 then
            return nil
        end

        return {
            relative = "editor",
            row = math.floor((available_rows - height - ROUNDED_BORDER_SIZE) / 2),
            col = math.floor((vim.o.columns - width - ROUNDED_BORDER_SIZE) / 2),
            width = width,
            height = height,
            border = "rounded",
            style = "minimal",
        }
    end,

    ---Open a window with optional title and local wrap overrides, preserving both input tables.
    ---Opening events run before wrap is applied. If applying wrap fails, close the window
    ---and raise the error. The caller remains responsible for the buffer.
    ---@param buffer_id integer
    ---@param enter boolean
    ---@param config vim.api.keyset.win_config
    ---@param options? NvimEditorWindowOptions
    ---@return integer window_id
    open_window = function(buffer_id, enter, config, options)
        if options and options.title ~= nil then
            config = vim.tbl_extend("force", config, { title = options.title })
        end
        local window_id = vim.api.nvim_open_win(buffer_id, enter, config)
        if options and options.wrap ~= nil then
            local applied, failure = pcall(vim.api.nvim_set_option_value, "wrap", options.wrap, {
                win = window_id,
                scope = "local",
            })
            if not applied then
                if vim.api.nvim_win_is_valid(window_id) then
                    local closed, close_failure = pcall(vim.api.nvim_win_close, window_id, true)
                    if not closed then
                        error(("%s\nCould not close window %d: %s"):format(failure, window_id, close_failure), 0)
                    end
                end
                error(failure, 0)
            end
        end
        vim.w[window_id].property_composer_surface = true
        return window_id
    end,

    ---@param window integer
    ---@return boolean
    owns_window = function(window)
        return vim.w[window].property_composer_surface == true
    end,

    ---Create an unlisted scratch buffer that is wiped when no window displays it.
    ---@return integer buffer_id
    create_display_buffer = function()
        local buffer_id = vim.api.nvim_create_buf(false, true)
        vim.bo[buffer_id].bufhidden = "wipe"
        vim.bo[buffer_id].modifiable = false
        return buffer_id
    end,

    ---Replace all lines and restore the original modifiable option before returning or raising.
    ---@param buffer_id integer
    ---@param lines string[]
    replace_buffer_lines = function(buffer_id, lines)
        local was_modifiable = vim.bo[buffer_id].modifiable
        if was_modifiable then
            vim.api.nvim_buf_set_lines(buffer_id, 0, -1, true, lines)
            return
        end

        vim.bo[buffer_id].modifiable = true
        local written, failure = pcall(vim.api.nvim_buf_set_lines, buffer_id, 0, -1, true, lines)
        if vim.api.nvim_buf_is_valid(buffer_id) then
            vim.bo[buffer_id].modifiable = false
        end
        if not written then
            error(failure, 0)
        end
    end,

    ---Replace one existing line in an editable buffer.
    ---@param buffer_id integer
    ---@param row integer One-based buffer line.
    ---@param text string
    replace_buffer_line = function(buffer_id, row, text)
        vim.api.nvim_buf_set_lines(buffer_id, row - 1, row, true, { text })
    end,

    ---Replace the prefix of the window's editable buffer and move the cursor to the end of the replacement.
    ---@param window_id integer
    ---@param row integer One-based buffer line.
    ---@param column integer Exclusive zero-based byte column.
    ---@param text string
    replace_buffer_prefix = function(window_id, row, column, text)
        local buffer_id = vim.api.nvim_win_get_buf(window_id)
        local lines = vim.split(text, "\n", { plain = true })
        vim.api.nvim_buf_set_text(buffer_id, 0, 0, row - 1, column, lines)
        vim.api.nvim_win_set_cursor(window_id, { #lines, #lines[#lines] })
    end,

    ---Load initial text into an editable buffer as the baseline for undo.
    ---@param buffer_id integer
    ---@param text string
    initialize_editable_buffer = function(buffer_id, text)
        vim.bo[buffer_id].modifiable = true
        local previous_undolevels = vim.bo[buffer_id].undolevels
        vim.bo[buffer_id].undolevels = -1
        local written, failure = pcall(M.replace_buffer_lines, buffer_id, vim.split(text, "\n", { plain = true }))
        if vim.api.nvim_buf_is_valid(buffer_id) then
            vim.bo[buffer_id].undolevels = previous_undolevels
        end
        if not written then
            error(failure, 0)
        end
        vim.bo[buffer_id].modified = false
    end,

    ---End the current undo block without changing the buffer's undo limit.
    ---@param buffer_id integer
    close_undo_block = function(buffer_id)
        -- Assigning even the same value makes Neovim close the current undo block.
        vim.bo[buffer_id].undolevels = vim.bo[buffer_id].undolevels
    end,

    ---Reuse a blank line below the given row, or insert one there.
    ---@param buffer_id integer
    ---@param row integer One-based buffer line.
    ---@return integer blank_row
    ensure_blank_line_below = function(buffer_id, row)
        local next_row = row + 1
        if row == vim.api.nvim_buf_line_count(buffer_id)
            or not utils.is_blank_line(M.get_buffer_line(buffer_id, next_row))
        then
            vim.api.nvim_buf_set_lines(buffer_id, row, row, true, { "" })
        end
        return next_row
    end,

    ---Discard an owned temporary window and buffer, even if either is already gone.
    ---Pass nil for the window if opening it failed. Use explicit, positive IDs.
    ---@param window_id integer?
    ---@param buffer_id integer
    close_window_and_discard_buffer = function(window_id, buffer_id)
        if window_id and vim.api.nvim_win_is_valid(window_id) then
            vim.api.nvim_win_close(window_id, true)
        end
        if vim.api.nvim_buf_is_valid(buffer_id) then
            vim.api.nvim_buf_delete(buffer_id, { force = true })
        end
    end,

    ---Call on_wipeout once on BufWipeout for this buffer, which also fires before a rename.
    ---@param buffer_id integer
    ---@param on_wipeout fun()
    on_buffer_wipeout = function(buffer_id, on_wipeout)
        vim.api.nvim_create_autocmd("BufWipeout", {
            buffer = buffer_id,
            once = true,
            callback = function()
                on_wipeout()
            end,
        })
    end,

    ---Observe a loaded buffer until its first detach or wipeout.
    ---@param buffer_id integer
    ---@param observer NvimEditorBufferObserver
    observe_buffer = function(buffer_id, observer)
        local ended = false
        local wipeout = vim.api.nvim_create_autocmd("BufWipeout", {
            buffer = buffer_id,
            once = true,
            callback = function()
                ended = true
                observer.on_end()
            end,
        })
        local attached = vim.api.nvim_buf_attach(buffer_id, false, {
            on_lines = function()
                if ended then
                    return true
                end
                if observer.on_change then
                    observer.on_change()
                end
            end,
            on_reload = function()
                if not ended and observer.on_change then
                    observer.on_change()
                end
            end,
            on_detach = function()
                if not ended then
                    ended = true
                    vim.api.nvim_del_autocmd(wipeout)
                    observer.on_end()
                end
            end,
        })
        if not attached then
            vim.api.nvim_del_autocmd(wipeout)
            error("Cannot observe unloaded buffer " .. buffer_id)
        end
    end,

    ---Observe the selected resize events until the buffer's first observed BufWipeout.
    ---For WinResized, only react when the specified window is in the affected batch.
    ---Each matching event invokes the callback independently.
    ---@param buffer_id integer
    ---@param options ResizeOptions
    ---@param callback fun()
    on_resize_while_buffer_exists = function(buffer_id, options, callback)
        local window_id = options.window_id
        if options.scope ~= "editor" then
            assert(window_id and window_id > 0, "Window resize observation requires a window ID")
        end

        local resize_autocmd
        M.on_buffer_wipeout(buffer_id, function()
            vim.api.nvim_del_autocmd(resize_autocmd)
        end)
        resize_autocmd = vim.api.nvim_create_autocmd(RESIZE_EVENTS_BY_SCOPE[options.scope], {
            callback = function(event)
                if event.event == "VimResized" or vim.tbl_contains(vim.v.event.windows or {}, window_id) then
                    callback()
                end
            end,
        })
    end,

    ---Create a uniquely named namespace and the operations for its marks.
    ---When clear_buffer is requested, existing marks are cleared before adding the highlight.
    ---@return NvimEditorNamespaceContext
    create_namespace_ctx = function()
        return {
            id = vim.api.nvim_create_namespace(utils.generate_random_id()),
            clear_buffer = function(self, buffer_id)
                vim.api.nvim_buf_clear_namespace(buffer_id, self.id, 0, -1)
            end,
            highlight = function(self, buffer_id, config)
                if config.clear_buffer then
                    self:clear_buffer(buffer_id)
                end
                vim.api.nvim_buf_set_extmark(buffer_id, self.id, config.row - 1, config.start_column, {
                    end_col = config.end_column,
                    hl_group = config.hl_group,
                })
            end,
            set_virtual_lines = function(self, buffer_id, config)
                return vim.api.nvim_buf_set_extmark(buffer_id, self.id, config.row - 1, 0, {
                    virt_lines = config.lines,
                    virt_lines_above = config.above,
                })
            end,
        }
    end,

    ---Report whether the given mode, or the current mode if omitted, is Insert.
    ---@param mode? string
    ---@return boolean
    is_in_insert_mode = function(mode)
        return (mode or vim.api.nvim_get_mode().mode):sub(1, 1) == "i"
    end,

    ---Check whether the focused window is editing the given line in Insert mode.
    ---@param window_id integer
    ---@param row integer One-based buffer line.
    ---@return boolean
    is_editing_line = function(window_id, row)
        return vim.api.nvim_get_current_win() == window_id
            and M.is_in_insert_mode()
            and M.get_cursor_row(window_id) == row
    end,

    ---Focus the target window, enter Normal, and optionally continue after the mode changes.
    ---@param window integer
    ---@param on_enter? fun()
    enter_normal_mode = function(window, on_enter)
        vim.api.nvim_set_current_win(window)
        local mode = vim.api.nvim_get_mode().mode
        local leaving_insert = M.is_in_insert_mode(mode) or mode:sub(1, 1) == "R"
        if on_enter and leaving_insert then
            -- ModeChanged fires before InsertLeave. Keep the editing window focused for both.
            vim.api.nvim_create_autocmd("InsertLeave", {
                once = true,
                nested = true,
                callback = function()
                    running_insert_leave_callback = true
                    local ok, failure = pcall(on_enter)
                    running_insert_leave_callback = false
                    if not ok then error(failure, 0) end
                end,
            })
        elseif on_enter and mode ~= "n" then
            vim.api.nvim_create_autocmd("ModeChanged", {
                pattern = "*:n",
                once = true,
                nested = true,
                callback = on_enter,
            })
        end
        if mode == "n" or leaving_insert then
            -- This also cancels a startinsert request that has yet to take effect.
            vim.cmd.stopinsert()
        else
            M.queue_keys_without_remapping("<Esc>")
        end
        if on_enter and mode == "n" then on_enter() end
    end,

    ---Put a sequence in Neovim key notation at the front of the typeahead queue.
    ---The queued keys are processed without remapping.
    ---@param keys string
    queue_keys_without_remapping = function(keys)
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "in", false)
    end,
}

---@class PropertyComposerNvimEditorPrivate
P = {
    ---@param window integer
    ---@param append boolean
    request_insert = function(window, append)
        local event = vim.v.event
        ---@cast event { new_mode?: string }
        if running_insert_leave_callback or event.new_mode == "n" then
            -- Run after the mode event unwinds, ahead of pending input for this window.
            local command = append and "startinsert!" or "startinsert"
            M.queue_keys_without_remapping(("<Cmd>if win_getid() == %d | %s | endif<CR>"):format(window, command))
        else
            vim.cmd.startinsert({ bang = append })
        end
    end,

    ---@param desired_height integer
    ---@param available_height table<PropertyComposerFloatPlacement, integer>
    ---@param placement_order PropertyComposerFloatPlacement[]
    ---@return PropertyComposerFloatPlacement?, integer
    choose_float_placement = function(desired_height, available_height, placement_order)
        local best_side, best_height = nil, 0
        for _, side in ipairs(placement_order) do
            local height = math.min(desired_height, available_height[side])
            if height > 0 and height == desired_height then
                return side, height
            end
            if height > best_height then
                best_side, best_height = side, height
            end
        end
        return best_side, best_height
    end,
}

return M
