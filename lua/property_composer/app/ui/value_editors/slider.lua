local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local formatter = require("property_composer.app.input_buffer_formatter")
local utils = require("property_composer.support.utils")

local WINDOW_WIDTH = 46
local MIN_WINDOW_HEIGHT = 1
local DEFAULT_DECIMAL_PRECISION = 6
local SLIDER_STOPS = 20

---@class PropertySliderRequest
---@field title string
---@field current_value? number
---@field min? number
---@field max? number
---@field step number
---@field integer? boolean
---@field precision? integer
---@field on_finish fun(value: number?)

---@type PropertyValueWindow?
local active_window
local M, P

---@class PropertySlider
M = {
    ---@param request PropertySliderRequest
    open = function(request)
        assert(request.step > 0 and request.step < math.huge, "Slider step must be positive and finite")
        if request.integer then
            assert(request.step % 1 == 0, "An integer slider requires an integer step")
            request.min = request.min and math.ceil(request.min)
            request.max = request.max and math.floor(request.max)
        elseif request.precision ~= nil then
            assert(request.precision >= 0, "Slider precision must be nonnegative")
        end
        assert(not (request.min and request.max and request.min > request.max), "Slider minimum exceeds maximum")
        local surface = editor_window.open(request.title, WINDOW_WIDTH, MIN_WINDOW_HEIGHT, request.on_finish)
        active_window = surface
        local initial = request.current_value
        local draft = {
            value = utils.clamp(initial or request.min or 0, request.min, request.max),
            has_current_value = initial ~= nil and utils.clamp(initial, request.min, request.max) == initial,
        }
        P.render(surface, draft, request)
        keymaps.attach_value_control(surface.buffer, "n", {
            adjust = function(steps) P.step(surface, request, draft, steps) end,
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

---@class PropertySliderPrivate
P = {
    step = function(surface, request, draft, steps)
        local next_value = draft.value + steps * request.step
        if math.abs(next_value) < math.huge then
            draft.value = utils.clamp(next_value, request.min, request.max)
            draft.has_current_value = true
            P.render(surface, draft, request)
        end
    end,

    render = function(surface, draft, request)
        local value_text
        if request.integer then
            value_text = formatter.format_value(draft.value)
        else
            local decimal_format = "%." .. (request.precision or DEFAULT_DECIMAL_PRECISION) .. "f"
            value_text = vim.fn.printf(decimal_format, draft.value)
        end
        local lines = { P.format_value_line(value_text, request.step) }
        local range = P.format_range(draft.value, request)
        if range then
            table.insert(lines, 1, range)
        end
        if not draft.has_current_value then
            lines[#lines + 1] = "No valid current value"
        end
        if surface.height ~= #lines then
            editor_window.resize(surface, #lines)
        end
        nvim_editor.replace_buffer_lines(surface.buffer, lines)
    end,

    format_value_line = function(value_text, step)
        local decrease_keys, increase_keys = keymaps.get_slider_step_display_keys()
        local step_text = formatter.format_value(step)
        local decrease_hint = #decrease_keys > 0 and (table.concat(decrease_keys, "/") .. " ◀ -" .. step_text .. " ") or ""
        local value_column = math.floor((WINDOW_WIDTH - vim.fn.strdisplaywidth(value_text)) / 2)
        local line = utils.pad_right(decrease_hint, value_column) .. value_text
        if #increase_keys == 0 then
            return line
        end
        local increase_hint = "+" .. step_text .. " ▶ " .. table.concat(increase_keys, "/")
        local increase_column = WINDOW_WIDTH - vim.fn.strdisplaywidth(increase_hint)
        return utils.pad_right(line .. " ", increase_column) .. increase_hint
    end,

    format_range = function(value, request)
        if request.min and request.max and request.min < request.max then
            local span = request.max - request.min
            local marker = math.floor((value - request.min) / span * SLIDER_STOPS + 0.5)
            if marker == marker then
                return ("%s %s●%s %s"):format(formatter.format_value(request.min),
                    string.rep("─", marker), string.rep("─", SLIDER_STOPS - marker), formatter.format_value(request.max))
            end
        end
    end,
}

return M
