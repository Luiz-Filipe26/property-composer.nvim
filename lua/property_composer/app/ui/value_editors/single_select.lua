local choice_list = require("property_composer.app.ui.value_editors.support.choice_list")
local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")

local WINDOW_WIDTH = 62

---@class PropertySingleSelectRequest
---@field title string
---@field options PropertyComposer.Option[]
---@field current_value? PropertyComposer.Value
---@field show_current_value_status? boolean Defaults to true.
---@field on_finish fun(value: PropertyComposer.Scalar?)

---@type PropertyValueWindow?
local active_window
local M, P

---@class PropertySingleSelect
M = {
    ---@param request PropertySingleSelectRequest
    open = function(request)
        local show_status = request.show_current_value_status ~= false
        local choices, focused_row = P.build_choices(request.options, request.current_value, show_status)
        local title = show_status and request.current_value == nil and request.title .. " · No valid current value"
            or request.title
        local surface = editor_window.open(title, WINDOW_WIDTH, math.max(1, #choices), request.on_finish)
        active_window = surface
        choice_list.render(surface, choices, focused_row, function(choice)
            return choice.marked and "● " or "  "
        end)
        keymaps.attach_value_control(surface.buffer, "n", {
            next_item = function() choice_list.move(surface, #choices, 1) end,
            previous_item = function() choice_list.move(surface, #choices, -1) end,
            confirm = function()
                local choice = choices[nvim_editor.get_cursor_row(surface.window)]
                if choice and choice.option.enabled ~= false then
                    editor_window.finish(surface, choice.option.value)
                end
            end,
            cancel = M.close,
        })
    end,

    close = function()
        local surface = active_window
        active_window = nil
        editor_window.finish(surface, nil)
    end,
}

---@class PropertySingleSelectPrivate
P = {
    build_choices = function(options, current_value, show_status)
        local choices = {}
        local current_row, first_enabled
        for index, option in ipairs(options) do
            local marked = option.value == current_value
            choices[index] = { option = option, marked = marked }
            if marked then
                current_row = index
            end
            if option.enabled ~= false and not first_enabled then
                first_enabled = index
            end
        end
        if show_status and current_value ~= nil and not current_row then
            choices[#choices + 1] = {
                option = choice_list.unavailable(current_value, "Current value is unavailable"),
                marked = true,
            }
        end
        return choices, current_row or first_enabled or (#choices > 0 and 1 or nil)
    end,
}

return M
