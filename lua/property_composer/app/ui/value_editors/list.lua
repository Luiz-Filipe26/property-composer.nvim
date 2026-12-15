local application_help = require("property_composer.app.ui.application_help")
local choice_list = require("property_composer.app.ui.value_editors.support.choice_list")
local color_picker = require("property_composer.app.ui.value_editors.color_picker")
local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local formatter = require("property_composer.app.input_buffer_formatter")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local path = require("property_composer.app.ui.value_editors.path")
local single_select = require("property_composer.app.ui.value_editors.single_select")
local slider = require("property_composer.app.ui.value_editors.slider")
local text = require("property_composer.app.ui.value_editors.text")
local toggle = require("property_composer.app.ui.value_editors.toggle")
local utils = require("property_composer.support.utils")

local WINDOW_WIDTH = 66
local MIN_WINDOW_HEIGHT = 4
local MAX_WINDOW_HEIGHT = 10
local LEGEND_ACTIONS = {
    { "add_item", "Add" },
    { "request_contextual_assistance", "Suggestions" },
    { "edit_item", "Edit" },
    { "remove_item", "Remove" },
    { "move_item_up", "Move up" },
    { "move_item_down", "Move down" },
}

---@class PropertyListEditorRequest
---@field title string
---@field current_values? PropertyComposer.Scalar[]
---@field item_type PropertyComposer.ScalarType
---@field item_editor PropertyComposer.ListItemEditor
---@field suggestions? PropertyComposer.Scalar[]
---@field environment PropertyComposer.Environment
---@field item_color? {format: PropertyComposer.ColorFormat, alpha: boolean?}
---@field on_finish fun(value: PropertyComposer.Scalar[]?)

---@class PropertyListEditorState
---@field surface PropertyValueWindow
---@field request PropertyListEditorRequest
---@field items PropertyComposer.Scalar[]
---@field suggestion_options PropertyComposer.Option[]
---@field close_item? fun()

---@type PropertyListEditorState?
local active_list
local M, P

---@class PropertyListEditor
M = {
    ---@param request PropertyListEditorRequest
    open = function(request)
        local items = vim.list_slice(request.current_values or {})
        local title = request.current_values == nil and request.title .. " · No valid current value" or request.title
        local height = math.min(MAX_WINDOW_HEIGHT, math.max(MIN_WINDOW_HEIGHT, #items))
        local options = choice_list.suggestion_options(request.suggestions, request.item_type)
        local has_suggestions = #options > 0
        local legend = P.format_legend(has_suggestions)
        local width = math.max(WINDOW_WIDTH, vim.fn.strdisplaywidth(legend))
        local surface = editor_window.open(title, width, height, function(value)
            P.finish_list(request, value)
        end)
        if legend ~= "" then
            vim.api.nvim_win_set_config(surface.window, { footer = { { legend, "Comment" } } })
        end
        local list = { surface = surface, request = request, items = items, suggestion_options = options }
        active_list = list
        P.render(list, 1)
        keymaps.attach_list_editor(surface.buffer, {
            open_application_help = function() application_help.open_from(surface.window, "normal") end,
            next_item = function() choice_list.move(surface, #items, 1) end,
            previous_item = function() choice_list.move(surface, #items, -1) end,
            add_item = function() P.open_item(list, "add") end,
            request_contextual_assistance = has_suggestions and function() P.open_item(list, "add_suggested") end or nil,
            edit_item = function() P.open_item(list, "edit") end,
            remove_item = function() P.remove_item(list) end,
            move_item_up = function() P.move_item(list, -1) end,
            move_item_down = function() P.move_item(list, 1) end,
            confirm = function() editor_window.finish(surface, items) end,
            cancel = M.close,
        })
    end,

    close = function()
        local list = active_list
        if list then
            editor_window.finish(list.surface, nil)
        end
    end,
}

---@class PropertyListEditorPrivate
P = {
    ---@param has_suggestions boolean
    ---@return string
    format_legend = function(has_suggestions)
        local keys_by_action = keymaps.get_list_editor_display_keys()
        local shortcuts = {}
        for _, action in ipairs(LEGEND_ACTIONS) do
            local keys = keys_by_action[action[1]]
            if #keys > 0 and (action[1] ~= "request_contextual_assistance" or has_suggestions) then
                shortcuts[#shortcuts + 1] = table.concat(keys, "/") .. " " .. action[2]
            end
        end
        return #shortcuts > 0 and (" " .. table.concat(shortcuts, "   ") .. " ") or ""
    end,

    finish_list = function(request, value)
        local list = active_list
        active_list = nil
        if list and list.close_item then
            list.close_item()
        end
        request.on_finish(value)
    end,

    render = function(list, row)
        local lines = {}
        local width = nvim_editor.get_window_text_width(list.surface.window)
        for index, item in ipairs(list.items) do
            lines[index] = utils.abbreviate_text(("%d  %s"):format(index, formatter.format_value(item)), width) or ""
        end
        editor_window.render_selection(list.surface, #lines > 0 and lines or { "No items" },
            #lines > 0 and math.min(row, #lines) or nil)
    end,

    ---@param list PropertyListEditorState
    ---@param action "add"|"add_suggested"|"edit"
    open_item = function(list, action)
        local adding = action ~= "edit"
        local surface = list.surface
        local row = nvim_editor.get_cursor_row(surface.window)
        if not adding and #list.items == 0 then return end
        local position = adding and math.min(row + 1, #list.items + 1) or row
        local spec = list.request
        local request = {
            title = adding and "Add item" or "Edit item",
            on_finish = function(value)
                if active_list ~= list then return end
                list.close_item = nil
                vim.api.nvim_set_current_win(surface.window)
                if value ~= nil then
                    if adding then
                        table.insert(list.items, position, value)
                    else
                        list.items[position] = value
                    end
                    P.render(list, position)
                end
            end,
        }
        if action == "add_suggested" then
            list.close_item = single_select.close
            single_select.open({
                title = "Suggested list items",
                options = list.suggestion_options,
                show_current_value_status = false,
                on_finish = request.on_finish,
            })
            return
        end
        if not adding then
            local item = list.items[row]
            if utils.matches_scalar_type(item, spec.item_type) then
                request.current_value = item
            end
        end
        local item_editor = spec.item_editor
        if item_editor.type == "slider" then
            list.close_item = slider.close
            request.step = item_editor.step
            request.precision = item_editor.precision
            request.integer = spec.item_type == "integer"
            slider.open(request)
        elseif item_editor.type == "toggle" then
            list.close_item = toggle.close
            toggle.open(request)
        elseif item_editor.type == "color_picker" then
            list.close_item = color_picker.close
            request.format = spec.item_color.format
            request.alpha = spec.item_color.alpha
            color_picker.open(request)
        elseif item_editor.type == "path" then
            list.close_item = path.close
            request.cwd = spec.environment.cwd
            request.kind = item_editor.kind
            request.allow_new = item_editor.allow_new
            path.open(request)
        else
            list.close_item = text.close
            request.scalar_type = spec.item_type
            request.placeholder = item_editor.placeholder
            text.open(request)
        end
    end,

    remove_item = function(list)
        local row = nvim_editor.get_cursor_row(list.surface.window)
        if list.items[row] ~= nil then
            table.remove(list.items, row)
            P.render(list, row)
        end
    end,

    move_item = function(list, amount)
        local row = nvim_editor.get_cursor_row(list.surface.window)
        local target = row + amount
        if target >= 1 and target <= #list.items and list.items[row] ~= nil then
            list.items[row], list.items[target] = list.items[target], list.items[row]
            P.render(list, target)
        end
    end,
}

return M
