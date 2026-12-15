local property_catalog_resolver = require("property_composer.app.property_catalog_resolver")
local color_picker = require("property_composer.app.ui.value_editors.color_picker")
local list = require("property_composer.app.ui.value_editors.list")
local multi_select = require("property_composer.app.ui.value_editors.multi_select")
local path = require("property_composer.app.ui.value_editors.path")
local single_select = require("property_composer.app.ui.value_editors.single_select")
local slider = require("property_composer.app.ui.value_editors.slider")
local text = require("property_composer.app.ui.value_editors.text")
local toggle = require("property_composer.app.ui.value_editors.toggle")

local BOOLEAN_OPTIONS = {
    { value = false, label = "False" },
    { value = true, label = "True" },
}

---@class PropertyValueEditorRequest
---@field property PropertyComposer.Element
---@field current_value? PropertyComposer.Value
---@field context PropertyComposer.Context
---@field on_finish fun(value: PropertyComposer.Value?) Called once after closing. Nil means cancellation.

---@class PropertyValueEditorInteraction
---@field close fun()

---@type PropertyValueEditorInteraction?
local active_editor
local M, P

---@class PropertyValueEditor
M = {
    ---Open the appropriate control and return immediately.
    ---@param request PropertyValueEditorRequest
    ---@return boolean opened
    open = function(request)
        M.close()
        local property = request.property
        local control, control_request = P.prepare_control(request)
        if not control then
            return false
        end
        local interaction = { close = control.close }
        active_editor = interaction
        control_request.title = property.label
        control_request.on_finish = function(value)
            if active_editor == interaction then
                active_editor = nil
                request.on_finish(value)
            end
        end
        local opened, failure = pcall(control.open, control_request)
        if not opened then
            M.close()
            error(failure, 0)
        end
        return true
    end,

    ---Cancel the active value editor, if any.
    close = function()
        local interaction = active_editor
        if interaction then
            interaction.close()
            if active_editor == interaction then
                active_editor = nil
            end
        end
    end,
}

---@class PropertyValueEditorPrivate
P = {
    prepare_control = function(request)
        local property = request.property
        local editor = property.editor
        local value = request.current_value
        if editor and editor.type == "path" then
            return path, {
                current_value = type(value) == "string" and value or nil,
                cwd = request.context.environment.cwd,
                kind = editor.kind,
                allow_new = editor.allow_new,
            }
        elseif editor and editor.type == "text"
            or (not editor and property.type == "string")
        then
            local kind = property.type
            local expected_type = kind == "integer" and "number" or kind == "color" and "string" or kind
            return text, {
                scalar_type = kind,
                current_value = type(value) == expected_type and value or nil,
                placeholder = editor and editor.type == "text" and editor.placeholder or nil,
                suggestions = P.resolve_suggestions(property.suggestions, request.context),
            }
        end
        if not editor then return end

        if property.type == "enum" and editor.type == "single_select" then
            return single_select, {
                options = property_catalog_resolver.resolve_options(property.options, request.context),
                current_value = value,
            }
        elseif property.type == "set" and editor.type == "multi_select" then
            return multi_select, {
                options = property_catalog_resolver.resolve_options(property.options, request.context),
                current_values = type(value) == "table" and value or nil,
            }
        elseif property.type == "boolean" then
            if editor.type == "single_select" then
                return single_select, { options = BOOLEAN_OPTIONS, current_value = value }
            elseif editor.type == "toggle" then
                local control_request = {}
                if type(value) == "boolean" then
                    control_request.current_value = value
                end
                return toggle, control_request
            end
        elseif (property.type == "number" or property.type == "integer") and editor.type == "slider" then
            if type(value) ~= "number" or (property.type == "integer" and value % 1 ~= 0) then
                value = nil
            end
            local bounds = property.constraints or {}
            return slider, {
                step = editor.step, min = bounds.min, max = bounds.max, current_value = value,
                integer = property.type == "integer", precision = editor.precision,
            }
        elseif property.type == "color" and editor.type == "color_picker" then
            return color_picker, {
                format = property.format, alpha = property.alpha,
                current_value = type(value) == "string" and value or nil,
            }
        elseif property.type == "list" and editor.type == "list" then
            return list, {
                item_type = property.item_type, item_editor = editor.item_editor, environment = request.context.environment,
                item_color = property.item_type == "color" and { format = property.format, alpha = property.alpha } or nil,
                current_values = type(value) == "table" and value or nil,
                suggestions = P.resolve_suggestions(property.suggestions, request.context),
            }
        end
    end,

    ---@param suggestions PropertyComposer.Suggestions?
    ---@param context PropertyComposer.Context
    ---@return PropertyComposer.Scalar[]?
    resolve_suggestions = function(suggestions, context)
        if type(suggestions) == "function" then
            local ok, values = pcall(suggestions, context)
            return ok and values or {}
        end
        return suggestions
    end,
}

return M
