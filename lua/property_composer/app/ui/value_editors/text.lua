local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local formatter = require("property_composer.app.input_buffer_formatter")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local parser = require("property_composer.app.input_buffer_parser")
local single_select = require("property_composer.app.ui.value_editors.single_select")

local WINDOW_WIDTH = 64
local FIELD_HEIGHT = 1

---@class PropertyTextEditorRequest
---@field title string
---@field scalar_type PropertyComposer.ScalarType
---@field current_value? PropertyComposer.Scalar
---@field placeholder? string
---@field suggestions? PropertyComposer.Scalar[]
---@field on_finish fun(value: PropertyComposer.Scalar?)

---@class PropertyTextEditorState
---@field surface PropertyValueWindow
---@field request PropertyTextEditorRequest
---@field suggestion_options PropertyComposer.Option[]
---@field selecting_suggestion? boolean

---@type PropertyTextEditorState?
local active_editor
local M, P
local placeholder_marks = nvim_editor.create_namespace_ctx()
local suggestion_marks = nvim_editor.create_namespace_ctx()

---@class PropertyTextEditor
M = {
    ---@param request PropertyTextEditorRequest
    open = function(request)
        local options = P.build_suggestion_options(request)
        local suggestion_keys = keymaps.get_text_suggestions_display_keys()
        local can_open_suggestions = #options > 0 and #suggestion_keys > 0
        local height = FIELD_HEIGHT + (can_open_suggestions and 1 or 0)
        ---@type PropertyTextEditorState
        local editor
        local surface = editor_window.open(request.title, WINDOW_WIDTH, height, function(value)
            ---@cast value PropertyComposer.Scalar?
            P.finish_editing(editor, value)
        end)
        editor = { surface = surface, request = request, suggestion_options = options }
        active_editor = editor
        nvim_editor.initialize_editable_buffer(surface.buffer, P.initial_text(request.current_value))
        keymaps.attach_value_control(surface.buffer, { "n", "i" }, {
            confirm = function() P.confirm(surface, request) end,
            cancel = M.close,
            open_suggestions = can_open_suggestions and function() P.open_suggestions(editor) end or nil,
        })
        P.show_placeholder(surface, request.placeholder)
        if can_open_suggestions then
            local hint = table.concat(suggestion_keys, " / ") .. " to see suggestions"
            P.show_suggestions_hint(surface.buffer, hint)
        end
        editor_window.start_typing_at_end(surface)
    end,

    close = function()
        local editor = active_editor
        if editor then editor_window.finish(editor.surface, nil) end
    end,
}

---@class PropertyTextEditorPrivate
P = {
    ---@param editor PropertyTextEditorState
    ---@param value PropertyComposer.Scalar?
    finish_editing = function(editor, value)
        active_editor = nil
        if editor.selecting_suggestion then single_select.close() end
        editor.request.on_finish(value)
    end,

    ---@param request PropertyTextEditorRequest
    ---@return PropertyComposer.Option[]
    build_suggestion_options = function(request)
        local options = {}
        for _, value in ipairs(request.suggestions or {}) do
            if P.matches_scalar_type(value, request.scalar_type) then
                options[#options + 1] = { value = value, label = formatter.format_value(value) }
            end
        end
        return options
    end,

    ---@param buffer integer
    ---@param hint string
    show_suggestions_hint = function(buffer, hint)
        local function update_hint()
            suggestion_marks:clear_buffer(buffer)
            suggestion_marks:set_virtual_lines(buffer, {
                row = vim.api.nvim_buf_line_count(buffer),
                lines = { { { hint, "Comment" } } },
            })
        end
        vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, { buffer = buffer, callback = update_hint })
        update_hint()
    end,

    ---@param editor PropertyTextEditorState
    open_suggestions = function(editor)
        local surface = editor.surface
        local context = nvim_editor.capture_editing_context(surface.window)
        local draft = P.read_value(nvim_editor.get_buffer_text(surface.buffer), editor.request.scalar_type)
        editor.selecting_suggestion = true
        single_select.open({
            title = "Suggested values",
            options = editor.suggestion_options,
            current_value = draft,
            show_current_value_status = false,
            on_finish = function(value)
                editor.selecting_suggestion = false
                if not surface.on_finish then return end
                if value == nil then
                    nvim_editor.restore_editing_context(context)
                else
                    P.replace_draft(surface, context, P.initial_text(value))
                end
            end,
        })
    end,

    ---@param surface PropertyValueWindow
    ---@param context NvimEditorEditingContext
    ---@param text string
    replace_draft = function(surface, context, text)
        vim.api.nvim_set_current_win(surface.window)
        nvim_editor.close_undo_block(surface.buffer)
        local lines = vim.split(text, "\n", { plain = true })
        nvim_editor.replace_buffer_lines(surface.buffer, lines)
        nvim_editor.close_undo_block(surface.buffer)
        vim.api.nvim_win_set_cursor(surface.window, { #lines, #lines[#lines] })
        if context.resume_insert then editor_window.start_typing_at_end(surface) end
    end,

    initial_text = function(value)
        if value == nil then return "" end
        if type(value) == "string" then return value end
        return formatter.format_value(value)
    end,

    show_placeholder = function(surface, placeholder)
        if not placeholder then return end
        local function update()
            placeholder_marks:clear_buffer(surface.buffer)
            if nvim_editor.get_buffer_text(surface.buffer) == "" then
                vim.api.nvim_buf_set_extmark(surface.buffer, placeholder_marks.id, 0, 0, {
                    virt_text = { { placeholder, "Comment" } },
                    virt_text_pos = "overlay",
                })
            end
        end
        vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, { buffer = surface.buffer, callback = update })
        update()
    end,

    confirm = function(surface, request)
        local text = nvim_editor.get_buffer_text(surface.buffer)
        local value, error_message = P.read_value(text, request.scalar_type)
        if error_message then
            vim.api.nvim_win_set_config(surface.window, { title = " " .. error_message .. " " })
            return
        end
        editor_window.finish(surface, value)
    end,

    read_value = function(text, kind)
        if kind == "string" or kind == "color" then
            return text
        end
        if text:find("\n", 1, true) then
            return nil, "Expected a single value"
        end
        local value, issue = parser.parse_value(text)
        if issue or not P.matches_scalar_type(value, kind) then
            return nil, "Expected " .. kind
        end
        return value
    end,

    matches_scalar_type = function(value, kind)
        local lua_type = kind == "integer" and "number" or kind == "color" and "string" or kind
        return type(value) == lua_type and (kind ~= "integer" or value % 1 == 0)
    end,
}

return M
