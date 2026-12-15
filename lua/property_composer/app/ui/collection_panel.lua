local application_help = require("property_composer.app.ui.application_help")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local property_catalog_resolver = require("property_composer.app.property_catalog_resolver")
local utils = require("property_composer.support.utils")

local active_collection_marks = nvim_editor.create_namespace_ctx()
local COLLECTION_SEPARATOR = "   "
local PROPERTY_SEPARATOR = " • "

---@class PropertyComposerCollectionPanelRequest
---@field title string
---@field initial_collection_id? PropertyComposer.CollectionId
---@field window_config vim.api.keyset.win_config

---@class PropertyComposerCollectionPanelSurface
---@field buffer integer
---@field window? integer
---@field active_collection_id PropertyComposer.CollectionId

---@type PropertyComposerCollectionPanelSurface?
local active_panel
local M, P

---@class PropertyComposerCollectionPanel
M = {
    ---Open the collection panel without taking focus from the document.
    ---@param request PropertyComposerCollectionPanelRequest
    open = function(request)
        assert(not active_panel, "The collection panel is already open")
        local collections = property_catalog_resolver.get_collections()
        local initial_collection_id = request.initial_collection_id or collections[1].id
        assert(P.is_visible_collection(collections, initial_collection_id),
            "Unknown displayed collection: " .. initial_collection_id)

        local panel = {
            buffer = nvim_editor.create_display_buffer(),
            active_collection_id = initial_collection_id,
        }
        local opened, failure = pcall(P.open_panel_window, panel, request)
        if not opened then
            nvim_editor.close_window_and_discard_buffer(panel.window, panel.buffer)
            error(failure, 0)
        end
        active_panel = panel
    end,

    ---Apply the layout to the currently open collection window.
    ---@param geometry PropertyComposerPanelGeometry
    set_window_geometry = function(geometry)
        local window = active_panel and active_panel.window
        if window and vim.api.nvim_win_is_valid(window) then
            vim.api.nvim_win_set_config(window, geometry)
        end
    end,

    ---Close the panel and discard its presentation buffer.
    close = function()
        local panel = active_panel
        if panel then
            active_panel = nil
            nvim_editor.close_window_and_discard_buffer(panel.window, panel.buffer)
        end
    end,

    ---@return integer?
    get_window = function()
        local window = active_panel and active_panel.window
        return window and vim.api.nvim_win_is_valid(window) and window or nil
    end,

    ---@return PropertyComposer.CollectionId?
    get_active_collection_id = function()
        return active_panel and active_panel.active_collection_id
    end,

    ---Read one hint key, activate its displayed collection and return the selected ID.
    ---An unmatched key or Esc leaves the active collection unchanged.
    ---@return PropertyComposer.CollectionId?
    select_collection_by_hint = function()
        local panel = active_panel
        if not panel then
            return nil
        end

        local hint = vim.fn.getcharstr():lower()
        if active_panel ~= panel then
            return nil
        end
        for _, collection in ipairs(property_catalog_resolver.get_collections()) do
            if collection.hint == hint then
                P.render_collection(panel.buffer, panel.window, collection.id)
                panel.active_collection_id = collection.id
                nvim_editor.move_cursor_to_line_start(panel.window, 1)
                return collection.id
            end
        end
        return nil
    end,
}

---@class PropertyComposerCollectionPanelPrivate
P = {
    ---@param panel PropertyComposerCollectionPanelSurface
    ---@param request PropertyComposerCollectionPanelRequest
    open_panel_window = function(panel, request)
        local window = nvim_editor.open_window(panel.buffer, false, request.window_config, {
            title = P.format_panel_title(request.title),
            wrap = false,
        })
        panel.window = window
        keymaps.attach_collection_panel(panel.buffer, function()
            application_help.open_from(window, "normal")
        end)
        P.render_collection(panel.buffer, window, panel.active_collection_id)

        vim.api.nvim_create_autocmd("WinEnter", {
            buffer = panel.buffer,
            callback = function() nvim_editor.enter_normal_mode(window) end,
        })
        nvim_editor.on_resize_while_buffer_exists(panel.buffer, { scope = "window", window_id = window }, function()
            if active_panel == panel then
                P.render_collection(panel.buffer, window, panel.active_collection_id)
            end
        end)
        nvim_editor.on_buffer_wipeout(panel.buffer, function()
            if active_panel == panel then
                active_panel = nil
            end
        end)
    end,

    ---@param buffer_id integer
    ---@param window_id integer
    ---@param collection_id PropertyComposer.CollectionId
    render_collection = function(buffer_id, window_id, collection_id)
        local labels, active_index = P.format_collection_labels(
            property_catalog_resolver.get_collections(),
            collection_id
        )
        local text_width = nvim_editor.get_window_text_width(window_id)
        local lines, header_layout = utils.wrap_items(labels, text_width, COLLECTION_SEPARATOR)
        local active_row, active_label = utils.find_text_layout_item(header_layout, active_index)

        local properties = property_catalog_resolver.get_properties_by_collection(collection_id)
        local ids = vim.tbl_map(function(property) return property.id end, properties)
        local property_lines = utils.wrap_items(ids, text_width, PROPERTY_SEPARATOR)
        vim.list_extend(lines, property_lines)
        nvim_editor.replace_buffer_lines(buffer_id, lines)
        active_collection_marks:highlight(buffer_id, {
            row = active_row,
            start_column = active_label.start_column,
            end_column = active_label.end_column,
            hl_group = "Title",
            clear_buffer = true,
        })
    end,

    ---@param title string
    ---@return string
    format_panel_title = function(title)
        local help_key = keymaps.get_help_key()
        if not help_key then
            return "   " .. utils.to_single_line(title)
        end
        local display_key = keymaps.format_key_for_display(help_key)
        return "   " .. utils.to_single_line(title) .. " · " .. display_key .. " Help"
    end,

    ---@param collections PropertyComposer.Collection[]
    ---@param active_collection_id PropertyComposer.CollectionId
    ---@return string[] labels, integer active_index
    format_collection_labels = function(collections, active_collection_id)
        local labels = {}
        local active_index
        for index, collection in ipairs(collections) do
            local label = utils.to_single_line(collection.label)
            if collection.hint then
                label = ("[%s] %s"):format(collection.hint, label)
            end
            labels[index] = label
            if collection.id == active_collection_id then
                active_index = index
            end
        end
        return labels, assert(active_index, "The active collection must be displayed")
    end,

    ---@param collections PropertyComposer.Collection[]
    ---@param collection_id PropertyComposer.CollectionId
    ---@return boolean
    is_visible_collection = function(collections, collection_id)
        for _, collection in ipairs(collections) do
            if collection.id == collection_id then
                return true
            end
        end
        return false
    end,
}

return M
