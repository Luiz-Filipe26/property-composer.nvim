local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local filesystem = require("property_composer.support.filesystem")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local utils = require("property_composer.support.utils")

local WINDOW_WIDTH = 64
local INPUT_HEIGHT = 1
local MAX_ROWS = 2
local INDENT = "  "
local SEPARATOR = "    "
local preview_marks = nvim_editor.create_namespace_ctx()

---@class PropertyPathEditorRequest
---@field title string
---@field current_value? string
---@field cwd string
---@field kind PropertyComposer.PathKind
---@field allow_new? boolean
---@field on_finish fun(value: string?)

---@class PropertyPathPrefix
---@field row integer
---@field column integer Zero-based byte column at the end of the prefix.
---@field text string

---@class PropertyPathEditorState
---@field surface PropertyValueWindow
---@field request PropertyPathEditorRequest
---@field prefix? PropertyPathPrefix
---@field dismissed_prefix? PropertyPathPrefix
---@field candidates FilesystemPathCandidate[]
---@field focused integer
---@field visible_rows integer

---@type PropertyPathEditorState?
local active_editor
local M, P

---@class PropertyPathEditor
M = {
    ---@param request PropertyPathEditorRequest
    open = function(request)
        local surface = editor_window.open(request.title, WINDOW_WIDTH, INPUT_HEIGHT, function(value)
            active_editor = nil
            ---@cast value string?
            request.on_finish(value)
        end)
        local editor = { surface = surface, request = request, candidates = {}, focused = 1, visible_rows = 0 }
        active_editor = editor
        nvim_editor.initialize_editable_buffer(surface.buffer, request.current_value or "")
        P.attach_actions(editor)
        P.observe_preview(editor)
        editor_window.start_typing_at_end(surface)
    end,

    close = function()
        local editor = active_editor
        if editor then editor_window.finish(editor.surface, nil) end
    end,
}

---@class PropertyPathEditorPrivate
P = {
    ---@param editor PropertyPathEditorState
    attach_actions = function(editor)
        keymaps.attach_value_control(editor.surface.buffer, { "n", "i" }, {
            next_item = function() return P.move_candidate(editor, 1) end,
            previous_item = function() return P.move_candidate(editor, -1) end,
            confirm = function()
                if not P.accept_candidate(editor) then P.confirm_path(editor) end
            end,
            cancel = function()
                if not P.dismiss_preview(editor) then M.close() end
            end,
        })
    end,

    ---@param editor PropertyPathEditorState
    observe_preview = function(editor)
        local surface = editor.surface
        vim.api.nvim_create_autocmd({ "TextChangedI", "CursorMovedI" }, {
            buffer = surface.buffer,
            callback = function() P.refresh_candidates(editor, false) end,
        })
        vim.api.nvim_create_autocmd("ModeChanged", {
            buffer = surface.buffer,
            callback = function()
                local event = vim.v.event
                ---@cast event {new_mode: string}
                if not nvim_editor.is_in_insert_mode(event.new_mode) then P.dismiss_preview(editor) end
            end,
        })
        vim.api.nvim_create_autocmd("BufLeave", {
            buffer = surface.buffer,
            callback = function() P.dismiss_preview(editor) end,
        })
        nvim_editor.on_resize_while_buffer_exists(surface.buffer, {
            scope = "window", window_id = surface.window,
        }, function()
            if editor.prefix then P.render(editor) end
        end)
    end,

    ---@param editor PropertyPathEditorState
    move_candidate = function(editor, direction)
        local was_visible = editor.visible_rows > 0
        P.refresh_candidates(editor, not was_visible)
        if editor.visible_rows == 0 then return false end
        if was_visible then
            editor.focused = (editor.focused - 1 + direction) % #editor.candidates + 1
            P.render(editor)
        end
        return true
    end,

    ---@param editor PropertyPathEditorState
    accept_candidate = function(editor)
        if editor.visible_rows == 0 then return false end
        P.refresh_candidates(editor, false)
        local prefix = editor.prefix
        local candidate = editor.candidates[editor.focused]
        if editor.visible_rows == 0 or not prefix or not candidate then return false end

        local surface = editor.surface
        P.dismiss_preview(editor)
        nvim_editor.close_undo_block(surface.buffer)
        nvim_editor.replace_buffer_prefix(surface.window, prefix.row, prefix.column, candidate.path)
        nvim_editor.close_undo_block(surface.buffer)
        editor.dismissed_prefix = P.read_prefix(surface)
        return true
    end,

    ---@param editor PropertyPathEditorState
    dismiss_preview = function(editor)
        local was_visible = editor.visible_rows > 0
        editor.dismissed_prefix = editor.prefix or editor.dismissed_prefix
        editor.prefix = nil
        editor.candidates = {}
        P.clear_preview(editor)
        return was_visible
    end,

    ---@param editor PropertyPathEditorState
    confirm_path = function(editor)
        local request = editor.request
        local path = nvim_editor.get_buffer_text(editor.surface.buffer)
        if not filesystem.accepts_path(path, request.cwd, request.kind, request.allow_new) then
            local message = request.allow_new == false and ("Expected an existing " .. request.kind)
                or ("Expected a " .. request.kind .. " or a new path")
            vim.api.nvim_win_set_config(editor.surface.window, { title = " " .. message .. " " })
            return
        end
        editor_window.finish(editor.surface, path)
    end,

    ---@param editor PropertyPathEditorState
    refresh_candidates = function(editor, explicit)
        local surface = editor.surface
        if vim.api.nvim_get_current_win() ~= surface.window or not nvim_editor.is_in_insert_mode() then return end
        local prefix = P.read_prefix(surface)
        if not prefix then
            P.dismiss_preview(editor)
            editor.dismissed_prefix = nil
            return
        end
        if P.same_prefix(editor.prefix, prefix) then
            if explicit and editor.visible_rows == 0 then P.render(editor) end
            return
        end
        if not explicit and P.same_prefix(editor.dismissed_prefix, prefix) then return end

        editor.dismissed_prefix = nil
        editor.prefix = prefix
        editor.candidates = filesystem.find_path_candidates(prefix.text, editor.request.cwd, editor.request.kind)
        editor.focused = 1
        P.render(editor)
    end,

    ---@param surface PropertyValueWindow
    ---@return PropertyPathPrefix?
    read_prefix = function(surface)
        local position = nvim_editor.get_cursor_position(surface.window)
        local text = nvim_editor.get_buffer_prefix(surface.buffer, position.row, position.column)
        if filesystem.has_path_separator(text) then
            return { row = position.row, column = position.column, text = text }
        end
    end,

    ---@param first PropertyPathPrefix?
    ---@param second PropertyPathPrefix
    same_prefix = function(first, second)
        return first ~= nil and first.row == second.row and first.column == second.column and first.text == second.text
    end,

    ---@param editor PropertyPathEditorState
    clear_preview = function(editor)
        if editor.visible_rows == 0 then return end
        editor.visible_rows = 0
        preview_marks:clear_buffer(editor.surface.buffer)
        P.set_preview_height(editor.surface, 0)
    end,

    ---@param surface PropertyValueWindow
    set_preview_height = function(surface, rows)
        local height = INPUT_HEIGHT + rows
        if surface.height ~= height then
            return editor_window.resize(surface, height) - INPUT_HEIGHT
        end
        return vim.api.nvim_win_get_height(surface.window) - INPUT_HEIGHT
    end,

    ---@param editor PropertyPathEditorState
    render = function(editor)
        local prefix = editor.prefix
        if not prefix or #editor.candidates == 0 then
            P.clear_preview(editor)
            return
        end
        local window = editor.surface.window
        local width = nvim_editor.get_window_text_width(window) - #INDENT
        if width <= 0 then
            P.clear_preview(editor)
            return
        end
        local labels = {}
        for index, candidate in ipairs(editor.candidates) do
            labels[index] = utils.abbreviate_text(utils.to_single_line(candidate.suffix), width) or ""
        end
        local lines, layout = utils.wrap_items(labels, width, SEPARATOR)
        local selected_row, selected = utils.find_text_layout_item(layout, editor.focused)
        local visible_rows = math.min(#lines, MAX_ROWS)
        visible_rows = math.min(visible_rows, P.set_preview_height(editor.surface, visible_rows))
        if visible_rows < 1 then
            P.clear_preview(editor)
            return
        end
        local first_row = math.floor((selected_row - 1) / visible_rows) * visible_rows + 1
        local virtual_lines = {}
        for row = first_row, math.min(#lines, first_row + visible_rows - 1) do
            local line = lines[row]
            if row == selected_row then
                virtual_lines[#virtual_lines + 1] = {
                    { INDENT .. line:sub(1, selected.start_column), "Pmenu" },
                    { line:sub(selected.start_column + 1, selected.end_column), "PmenuSel" },
                    { line:sub(selected.end_column + 1), "Pmenu" },
                }
            else
                virtual_lines[#virtual_lines + 1] = { { INDENT .. line, "Pmenu" } }
            end
        end
        editor.visible_rows = visible_rows
        preview_marks:clear_buffer(editor.surface.buffer)
        preview_marks:set_virtual_lines(editor.surface.buffer, { row = prefix.row, lines = virtual_lines })
    end,
}

return M
