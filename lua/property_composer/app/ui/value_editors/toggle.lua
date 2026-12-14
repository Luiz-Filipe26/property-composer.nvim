local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")

local WINDOW_WIDTH = 34
local WINDOW_HEIGHT = 1

---@class PropertyToggleRequest
---@field title string
---@field current_value? boolean
---@field on_finish fun(value: boolean?)

---@type PropertyValueWindow?
local active_window
local M, P

---@class PropertyToggleEditor
M = {
    ---@param request PropertyToggleRequest
    open = function(request)
        local surface = editor_window.open(request.title, WINDOW_WIDTH, WINDOW_HEIGHT, request.on_finish)
        active_window = surface
        local draft = { value = request.current_value == true, has_current_value = request.current_value ~= nil }
        P.render(surface, draft)
        keymaps.attach_value_control(surface.buffer, "n", {
            toggle = function()
                draft.value = not draft.value
                draft.has_current_value = true
                P.render(surface, draft)
            end,
            confirm = function() editor_window.finish(surface, draft.value) end,
            cancel = M.close,
        })
    end,

    close = function()
        local surface = active_window
        active_window = nil
        editor_window.finish(surface, nil)
    end,
}

---@class PropertyToggleEditorPrivate
P = {
    render = function(surface, draft)
        local line = (draft.value and "[x]" or "[ ]") .. " Enabled"
        if not draft.has_current_value then
            line = line .. " · No valid current value"
        end
        nvim_editor.replace_buffer_lines(surface.buffer, { line })
    end,
}

return M
