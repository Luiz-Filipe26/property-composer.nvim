local collection_panel = require("property_composer.app.ui.collection_panel")
local composer_input = require("property_composer.app.ui.composer_input")
local nvim_editor = require("property_composer.support.nvim_editor")

local OUTER_MARGIN = 1
local BORDER_SIZE = 2
local COLLECTION_HEIGHT = 4

---@class PropertyComposerPanelGeometry: vim.api.keyset.win_config
---@field relative "editor"
---@field row integer
---@field col integer
---@field width integer
---@field height integer

---@class PropertyComposerViewLayout
---@field collections PropertyComposerPanelGeometry
---@field document PropertyComposerPanelGeometry

---@class PropertyComposerViewRequest
---@field title string
---@field initial_collection_id? PropertyComposer.CollectionId
---@field initial_text string
---@field environment PropertyComposer.Environment
---@field on_confirm fun(values: PropertyComposer.Values)
---@field cancel_composition fun() Cancel the session without a discard prompt.

---@class PropertyComposerView
---@field request PropertyComposerViewRequest
---@field resize_autocmd? integer

---@type PropertyComposerView?
local active_view
local M, P

---@class PropertyComposerCompositionView
M = {
    ---Open the two cooperating panels and observe terminal size changes.
    ---@param request PropertyComposerViewRequest
    open = function(request)
        assert(not active_view, "The Property Composer view is already open")
        local layout = assert(P.get_layout(), "The editor is too small to open the Property Composer")
        local view = { request = request }
        active_view = view
        local opened, failure = pcall(P.open_panels, view, layout)
        if not opened then
            M.close()
            error(failure, 0)
        end
    end,

    ---Stop observing terminal size and close the panels through their owners.
    close = function()
        local view = active_view
        if not view then
            return
        end

        active_view = nil
        if view.resize_autocmd then
            vim.api.nvim_del_autocmd(view.resize_autocmd)
        end
        composer_input.close()
        collection_panel.close()
    end,

    ---Keep the focused composer surface, or use a remaining panel when focus is outside.
    ---@return integer?
    get_window_for_close = function()
        local window = vim.api.nvim_get_current_win()
        if nvim_editor.owns_window(window) then
            return window
        end
        return composer_input.get_window() or collection_panel.get_window()
    end,
}

---@class PropertyComposerCompositionViewPrivate
P = {
    ---@param view PropertyComposerView
    ---@param layout PropertyComposerViewLayout
    open_panels = function(view, layout)
        local request = view.request
        collection_panel.open({
            title = request.title,
            initial_collection_id = request.initial_collection_id,
            window_config = vim.tbl_extend("error", layout.collections, {
                border = "rounded",
                style = "minimal",
            }),
        })
        composer_input.open({
            initial_text = request.initial_text,
            window_config = vim.tbl_extend("error", layout.document, {
                border = "rounded",
                style = "minimal",
                title = "   Document ",
            }),
            environment = request.environment,
            on_confirm = request.on_confirm,
            cancel_composition = request.cancel_composition,
        })
        view.resize_autocmd = vim.api.nvim_create_autocmd("VimResized", {
            desc = "Reflow the Property Composer panels",
            callback = P.resize_panels,
        })
    end,

    resize_panels = function()
        local layout = P.get_layout()
        if layout then
            collection_panel.set_window_geometry(layout.collections)
            composer_input.set_window_geometry(layout.document)
        end
    end,

    ---Lay out two rounded panels above the command area, if both fit.
    ---@return PropertyComposerViewLayout?
    get_layout = function()
        local width = nvim_editor.get_max_rounded_float_width() - 2 * OUTER_MARGIN
        local available_rows = vim.o.lines - math.max(1, vim.o.cmdheight)
        local document_height = available_rows - 2 * OUTER_MARGIN - 2 * BORDER_SIZE - COLLECTION_HEIGHT
        if width < 1 or document_height < 1 then
            return nil
        end

        return {
            collections = {
                relative = "editor",
                row = OUTER_MARGIN,
                col = OUTER_MARGIN,
                width = width,
                height = COLLECTION_HEIGHT,
            },
            document = {
                relative = "editor",
                row = OUTER_MARGIN + COLLECTION_HEIGHT + BORDER_SIZE,
                col = OUTER_MARGIN,
                width = width,
                height = document_height,
            },
        }
    end,
}

return M
