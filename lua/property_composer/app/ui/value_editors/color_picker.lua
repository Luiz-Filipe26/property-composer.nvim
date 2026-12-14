local editor_window = require("property_composer.app.ui.value_editors.support.editor_window")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")

local WINDOW_WIDTH = 36
local CHANNELS = { "R", "G", "B", "A" }
local PREVIEW_INDENT = "  "
local samples = nvim_editor.create_namespace_ctx()
local SAMPLE_HIGHLIGHT = "PropertyComposerColorSample"
local CHANNEL_HIGHLIGHTS = { "PropertyComposerRed", "PropertyComposerGreen", "PropertyComposerBlue" }
local COLOR_SQUARE = "■"

---@class PropertyColorPickerRequest
---@field title string
---@field current_value? string
---@field format PropertyComposer.ColorFormat
---@field alpha? boolean
---@field on_finish fun(value: string?)

---@type PropertyValueWindow?
local active_window
local M, P

---@class PropertyColorPicker
M = {
    ---@param request PropertyColorPickerRequest
    open = function(request)
        local count = request.alpha and 4 or 3
        local channels, has_current_value = P.read_channels(request.current_value, count)
        local surface = editor_window.open(request.title, WINDOW_WIDTH, count + 1, request.on_finish)
        active_window = surface
        local draft = { channels = channels, has_current_value = has_current_value }
        P.render(surface, draft, 1)
        keymaps.attach_value_control(surface.buffer, "n", {
            next_item = function() P.move_channel(surface, draft, 1) end,
            previous_item = function() P.move_channel(surface, draft, -1) end,
            adjust = function(steps) P.adjust(surface, draft, steps) end,
            confirm = function() editor_window.finish(surface, P.to_hex(channels)) end,
            cancel = M.close,
        })
    end,

    close = function()
        local surface = active_window
        active_window = nil
        editor_window.finish(surface, nil)
    end,
}

---@class PropertyColorPickerPrivate
P = {
    read_channels = function(value, count)
        local valid = value and #value == 1 + count * 2 and value:match("^#%x+$") ~= nil
        local channels = {}
        for i = 1, count do
            channels[i] = valid and tonumber(value:sub(i * 2, i * 2 + 1), 16) or (i == 4 and 255 or 0)
        end
        return channels, valid
    end,

    to_hex = function(channels)
        local digits = {}
        for i, value in ipairs(channels) do
            digits[i] = ("%02X"):format(value)
        end
        return "#" .. table.concat(digits)
    end,

    move_channel = function(surface, draft, direction)
        local count = #draft.channels
        local row = nvim_editor.get_cursor_row(surface.window)
        local next_row
        if row > count then
            next_row = direction > 0 and 1 or count
        else
            next_row = (row - 1 + direction) % count + 1
        end
        nvim_editor.move_cursor_to_line_start(surface.window, next_row)
    end,

    adjust = function(surface, draft, steps)
        local channel = nvim_editor.get_cursor_row(surface.window)
        if channel <= #draft.channels then
            draft.channels[channel] = math.max(0, math.min(255, draft.channels[channel] + steps))
            draft.has_current_value = true
            P.render(surface, draft, channel)
        end
    end,

    render = function(surface, draft, focused_row)
        local lines = {}
        for index, value in ipairs(draft.channels) do
            lines[index] = ("  %s  %3d"):format(CHANNELS[index], value)
            if CHANNEL_HIGHLIGHTS[index] then
                lines[index] = lines[index] .. "  " .. COLOR_SQUARE
            end
        end
        local color = P.to_hex(draft.channels)
        lines[#lines + 1] = PREVIEW_INDENT .. COLOR_SQUARE .. "  " .. color
            .. (draft.has_current_value and "" or " · No valid current value")
        editor_window.render_selection(surface, lines, focused_row)
        samples:clear_buffer(surface.buffer)
        for index, highlight in ipairs(CHANNEL_HIGHLIGHTS) do
            local isolated_channel = { 0, 0, 0 }
            isolated_channel[index] = draft.channels[index]
            P.highlight_sample(surface.buffer, index, #lines[index] - #COLOR_SQUARE, highlight, P.to_hex(isolated_channel))
        end
        P.highlight_sample(surface.buffer, #lines, #PREVIEW_INDENT, SAMPLE_HIGHLIGHT, P.preview_color(draft.channels))
    end,

    highlight_sample = function(buffer, row, column, highlight, color)
        vim.api.nvim_set_hl(0, highlight, { fg = color })
        samples:highlight(buffer, {
            row = row, start_column = column, end_column = column + #COLOR_SQUARE, hl_group = highlight,
        })
    end,

    ---Composite the sample against the floating window background when alpha is present.
    preview_color = function(channels)
        local alpha = (channels[4] or 255) / 255
        if alpha == 1 then
            return ("#%02X%02X%02X"):format(channels[1], channels[2], channels[3])
        end
        local background = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false }).bg
            or vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
            or (vim.o.background == "light" and 0xffffff or 0)
        local rgb = {}
        for i = 1, 3 do
            local base = math.floor(background / (256 ^ (3 - i))) % 256
            rgb[i] = math.floor(channels[i] * alpha + base * (1 - alpha) + 0.5)
        end
        return P.to_hex(rgb)
    end,
}

return M
