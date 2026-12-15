local application_help = require("property_composer.app.ui.application_help")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local utils = require("property_composer.support.utils")

local MIN_ZINDEX = 60

---@class PropertyValueWindow
---@field buffer integer
---@field window integer
---@field anchor PropertyComposerEditorPosition
---@field width integer
---@field height integer
---@field on_finish? fun(value: PropertyComposer.Value?)

local M, P

---@class PropertyValueEditorWindow
M = {
    ---Open a value surface. Focus restoration belongs to the caller.
    ---@param title string
    ---@param width integer
    ---@param height integer
    ---@param on_finish fun(value: PropertyComposer.Value?)
    ---@return PropertyValueWindow
    open = function(title, width, height, on_finish)
        local anchor = nvim_editor.get_cursor_position(vim.api.nvim_get_current_win())
        local config = assert(P.fit_window(anchor, width, height), "The editor is too small to show the value editor")
        local parent_zindex = vim.api.nvim_win_get_config(anchor.window).zindex or 0
        config.zindex = math.max(MIN_ZINDEX, parent_zindex + 1)
        local buffer = nvim_editor.create_display_buffer()
        local ok, window = pcall(nvim_editor.open_window, buffer, true, config, {
            title = " " .. utils.to_single_line(title) .. " ",
            wrap = false,
        })
        if not ok then
            nvim_editor.close_window_and_discard_buffer(nil, buffer)
            error(window, 0)
        end
        local surface = { buffer = buffer, window = window, anchor = anchor, width = width, height = height,
            on_finish = on_finish }
        nvim_editor.enter_normal_mode(window)
        nvim_editor.on_resize_while_buffer_exists(buffer, { scope = "editor" }, function()
            M.resize(surface, surface.height)
        end)
        nvim_editor.observe_buffer(buffer, {
            on_end = function()
                vim.schedule(function() M.finish(surface, nil) end)
            end,
        })
        return surface
    end,

    ---Attach the value control's actions in the modes it uses.
    ---@param surface PropertyValueWindow
    ---@param mode "insert"|"normal" Mode used for primary interaction and return from help.
    attach_controls = function(surface, mode, actions)
        local modes = mode == "insert" and { "n", "i" } or "n"
        keymaps.attach_value_control(surface.buffer, modes, actions, function()
            application_help.open_from(surface.window, mode)
        end)
    end,

    ---Start editing at the end of the buffer, after any previous Insert session ends.
    ---@param surface PropertyValueWindow
    start_typing_at_end = function(surface)
        nvim_editor.enter_normal_mode(surface.window, function()
            if surface.on_finish and vim.api.nvim_get_current_win() == surface.window then
                nvim_editor.start_insert_at_end(surface.window)
            end
        end)
    end,

    ---@param surface PropertyValueWindow
    ---@param height integer
    ---@return integer actual_height
    resize = function(surface, height)
        surface.height = height
        if not vim.api.nvim_win_is_valid(surface.window) then
            return 0
        end
        local config = P.fit_window(surface.anchor, surface.width, height)
        if config then
            vim.api.nvim_win_set_config(surface.window, config)
        end
        return vim.api.nvim_win_get_height(surface.window)
    end,

    ---@param surface PropertyValueWindow?
    ---@param value PropertyComposer.Value?
    finish = function(surface, value)
        if not surface then return end
        local on_finish = surface.on_finish
        if not on_finish then return end
        surface.on_finish = nil
        local function close()
            nvim_editor.close_window_and_discard_buffer(surface.window, surface.buffer)
            on_finish(value)
        end
        if vim.api.nvim_get_current_win() == surface.window then
            nvim_editor.enter_normal_mode(surface.window, close)
        else
            close()
        end
    end,

    ---Render a list and leave its focused row visible.
    render_selection = function(surface, lines, row)
        nvim_editor.replace_buffer_lines(surface.buffer, lines)
        vim.wo[surface.window].cursorline = row ~= nil
        nvim_editor.move_cursor_to_line_start(surface.window, row or 1)
    end,
}

---@class PropertyValueEditorWindowPrivate
P = {
    fit_window = function(anchor, width, height)
        local size = { width = width, height = height }
        local anchored = nvim_editor.fit_anchored_window(anchor, size)
        if anchored and anchored.height == height then
            return anchored
        end
        return nvim_editor.fit_centered_window(size)
    end,
}

return M
