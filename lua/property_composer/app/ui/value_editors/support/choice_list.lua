local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local formatter = require("property_composer.app.input_buffer_formatter")
local nvim_editor = require("property_composer.support.nvim_editor")
local utils = require("property_composer.support.utils")

---@class PropertyValueChoice
---@field option PropertyComposer.Option
---@field marked boolean

---@class PropertyValueChoices
local M = {
    ---Build choices for advisory suggestions in their declared order.
    ---@param suggestions? PropertyComposer.Scalar[]
    ---@param kind PropertyComposer.ScalarType
    ---@return PropertyComposer.Option[]
    suggestion_options = function(suggestions, kind)
        local options = {}
        for _, value in ipairs(suggestions or {}) do
            if utils.matches_scalar_type(value, kind) then
                options[#options + 1] = { value = value, label = formatter.format_value(value) }
            end
        end
        return options
    end,

    ---Represent an old choice that is missing from the available options.
    unavailable = function(value, reason)
        return { value = value, label = formatter.format_value(value), enabled = false, disabled_reason = reason }
    end,

    ---Render option labels, descriptions and a marker supplied by the control.
    render = function(surface, choices, row, marker)
        local lines = {}
        local width = nvim_editor.get_window_text_width(surface.window)
        for index, choice in ipairs(choices) do
            local option = choice.option
            local description = option.enabled == false and (option.disabled_reason or "Unavailable") or option.description
            local line = marker(choice) .. utils.to_single_line(option.label)
            if description then
                local described = line .. " — " .. utils.to_single_line(description)
                if vim.fn.strdisplaywidth(described) <= width then
                    line = described
                end
            end
            lines[index] = utils.abbreviate_text(line, width) or ""
        end
        editor_window.render_selection(surface, #lines > 0 and lines or { "No available options" }, row)
    end,

    move = function(surface, count, amount)
        if count > 0 then
            local row = nvim_editor.get_cursor_row(surface.window)
            local next_row = (row - 1 + amount) % count + 1
            nvim_editor.move_cursor_to_line_start(surface.window, next_row)
        end
    end,
}

return M
