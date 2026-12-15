local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local utils = require("property_composer.support.utils")

local TITLE = " Property Composer · Help "
local ZINDEX = 150
local EXTRA_WIDTH = 2

---@class PropertyComposerHelpPopup
---@field buffer integer
---@field window? integer
---@field resume fun()

---@type PropertyComposerHelpPopup?
local active_popup
local M, P

---@class PropertyComposerApplicationHelp
M = {
    ---Open help and resume interaction in the surface that opened it on dismissal.
    ---@param window integer
    ---@param mode "insert"|"normal" Mode used by the originating surface.
    open_from = function(window, mode)
        if active_popup then
            return
        end

        local lines = P.format_help_lines(keymaps.get_help_shortcuts())
        local config = P.centered_window_config(lines)
        if not config then
            return
        end

        local position = mode == "insert" and nvim_editor.get_cursor_position(window) or nil
        local popup = {
            buffer = nvim_editor.create_display_buffer(),
            resume = function()
                if not vim.api.nvim_win_is_valid(window) then return end
                if position then
                    nvim_editor.start_insert_at(position)
                else
                    nvim_editor.enter_normal_mode(window)
                end
            end,
        }
        local opened, failure = pcall(P.open_popup, popup, config, lines)
        if not opened then
            nvim_editor.close_window_and_discard_buffer(popup.window, popup.buffer)
            error(failure, 0)
        end
        active_popup = popup
    end,

    ---Release the popup during composition teardown.
    close = function()
        local popup = active_popup
        if not popup then
            return
        end

        active_popup = nil
        nvim_editor.close_window_and_discard_buffer(popup.window, popup.buffer)
    end,
}

---@class PropertyComposerApplicationHelpPrivate
P = {
    dismiss = function()
        local popup = active_popup
        if not popup then return end
        M.close()
        popup.resume()
    end,

    ---@param popup PropertyComposerHelpPopup
    ---@param config vim.api.keyset.win_config
    ---@param lines string[]
    open_popup = function(popup, config, lines)
        nvim_editor.replace_buffer_lines(popup.buffer, lines)
        keymaps.attach_application_help(popup.buffer, P.dismiss)
        popup.window = nvim_editor.open_window(popup.buffer, true, config, { wrap = true })
        vim.wo[popup.window].winblend = 0
        nvim_editor.enter_normal_mode(popup.window)

        nvim_editor.on_buffer_wipeout(popup.buffer, function()
            -- An external close can wipe the buffer before Neovim finishes closing the window.
            if active_popup == popup then
                vim.schedule(function()
                    if active_popup == popup then
                        P.dismiss()
                    end
                end)
            end
        end)
        nvim_editor.on_resize_while_buffer_exists(popup.buffer, { scope = "editor" }, function()
            local resized = P.centered_window_config(lines)
            if resized then
                vim.api.nvim_win_set_config(popup.window, resized)
            end
        end)
    end,

    ---@param shortcuts PropertyComposerHelpShortcut[]
    ---@return string[]
    format_help_lines = function(shortcuts)
        local rows = {}
        for index, shortcut in ipairs(shortcuts) do
            rows[index] = { table.concat(shortcut.keys, " / "), shortcut.description }
        end

        local lines = { "", "  Keyboard shortcuts", "" }
        local shortcut_lines = utils.format_aligned_columns(rows, {
            column_separator = "  ",
            indent = "  ",
        })
        vim.list_extend(lines, shortcut_lines)

        vim.list_extend(lines, {
            "",
            "  How it works",
            "",
            "  Edit the document directly, with one property per line.",
            "  Browse collections to see which properties are available.",
            "  Choose a suggestion to insert or revisit a property and edit its value.",
            "  Confirm a value on the last declaration to continue on the next line.",
            "  In the document, :w, :write and :wq confirm the composition after validation.",
            "  In the document, :q and :quit ask before discarding changes.",
            "  Use :q! to cancel the composition immediately.",
            "",
        })
        return lines
    end,

    ---@param lines string[]
    ---@return vim.api.keyset.win_config?
    centered_window_config = function(lines)
        local config = nvim_editor.fit_centered_window({
            width = nvim_editor.get_max_display_width(lines) + EXTRA_WIDTH,
            height = #lines,
        })
        if config then
            config.title = TITLE
            config.zindex = ZINDEX
        end
        return config
    end,
}

return M
