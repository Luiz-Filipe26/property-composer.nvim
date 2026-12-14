local choice_list = require("property_composer.app.ui.value_editors.support.choice_list")
local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")

local WINDOW_WIDTH = 62

---@class PropertyMultiSelectRequest
---@field title string
---@field options PropertyComposer.Option[]
---@field current_values? PropertyComposer.Scalar[]
---@field on_finish fun(value: PropertyComposer.Scalar[]?)

---@type PropertyValueWindow?
local active_window
local M, P

---@class PropertyMultiSelect
M = {
    ---@param request PropertyMultiSelectRequest
    open = function(request)
        local choices = P.build_choices(request.options, request.current_values or {})
        local title = request.current_values == nil and request.title .. " · No valid current value" or request.title
        local surface = editor_window.open(title, WINDOW_WIDTH, math.max(1, #choices), request.on_finish)
        active_window = surface
        P.render(surface, choices, #choices > 0 and 1 or nil)
        keymaps.attach_value_control(surface.buffer, "n", {
            next_item = function() choice_list.move(surface, #choices, 1) end,
            previous_item = function() choice_list.move(surface, #choices, -1) end,
            toggle = function()
                local row = nvim_editor.get_cursor_row(surface.window)
                local choice = choices[row]
                if choice and (choice.marked or choice.option.enabled ~= false) then
                    choice.marked = not choice.marked
                    P.render(surface, choices, row)
                end
            end,
            confirm = function()
                local selected = P.confirmable_values(choices)
                if selected then
                    editor_window.finish(surface, selected)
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

---@class PropertyMultiSelectPrivate
P = {
    build_choices = function(options, current_values)
        local choices, by_value = {}, {}
        for index, option in ipairs(options) do
            local choice = { option = option, marked = false }
            choices[index] = choice
            by_value[option.value] = choice
        end
        for _, value in ipairs(current_values) do
            local choice = by_value[value]
            if choice and not choice.marked then
                choice.marked = true
            else
                choices[#choices + 1] = {
                    option = choice_list.unavailable(value, choice and "Duplicate value" or "Current value is unavailable"),
                    marked = true,
                }
            end
        end
        return choices
    end,

    render = function(surface, choices, row)
        choice_list.render(surface, choices, row, function(choice)
            return choice.marked and "[x] " or "[ ] "
        end)
    end,

    confirmable_values = function(choices)
        local selected = {}
        for _, choice in ipairs(choices) do
            if choice.marked then
                if choice.option.enabled == false then
                    return nil
                end
                selected[#selected + 1] = choice.option.value
            end
        end
        return selected
    end,
}

return M
