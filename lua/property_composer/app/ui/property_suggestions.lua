local application_help = require("property_composer.app.ui.application_help")
local input_buffer_formatter = require("property_composer.app.input_buffer_formatter")
local input_buffer_parser = require("property_composer.app.input_buffer_parser")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local property_catalog_resolver = require("property_composer.app.property_catalog_resolver")
local utils = require("property_composer.support.utils")

local COLUMN_SEPARATOR = "    "
local COLUMN_HIGHLIGHTS = { "Identifier", "Constant", "Comment" }
local DESCRIPTION_PADDING = " "
local candidate_marks = nvim_editor.create_namespace_ctx()

---@alias PropertySuggestionsAnchor PropertyComposerEditorPosition
---@alias PropertySuggestionOrigin "automatic"|"explicit"

---@class PropertySuggestionsOpenRequest
---@field anchor PropertySuggestionsAnchor
---@field collection_id PropertyComposer.CollectionId
---@field origin PropertySuggestionOrigin
---@field environment PropertyComposer.Environment
---@field on_select fun(property_id: PropertyComposer.ElementId)
---@field on_dismiss fun(position: PropertySuggestionsAnchor)
---@field on_select_collection? fun(): PropertyComposer.CollectionId? Select a collection by hint, or return nil.
---@field show_message fun(message: string) Present a temporary message in the document.
---@field clear_message fun() Remove the temporary message, if present.

---@class PropertySuggestionsSearch: PropertySuggestionsOpenRequest
---@field filter_text string
---@field context PropertyComposer.Context
---@field declared_properties DeclaredDocumentProperties

---@class PropertySuggestionsPopup
---@field anchor PropertySuggestionsAnchor
---@field buffer integer
---@field window? integer
---@field candidates PropertyCatalogEntry[]
---@field request PropertySuggestionsSearch

---@type PropertySuggestionsPopup?
local active_popup
---@type PropertySuggestionsSearch?
local unmatched_search
local M, P

---@class PropertySuggestions
M = {
    ---Open suggestions anchored to the position where editing began.
    ---@param request PropertySuggestionsOpenRequest
    open = function(request)
        M.close()
        local prefix = nvim_editor.get_cursor_line_prefix(request.anchor.window)
        local filter_text = input_buffer_parser.parse_line(prefix) or ""
        P.present_search(P.read_search(request, filter_text))
    end,

    ---Discard the suggestions interaction.
    close = function()
        unmatched_search = nil
        local popup = active_popup
        if popup then
            P.close_popup(popup)
        end
    end,

    ---Continue an unmatched search when the document filter changes.
    ---@param buffer integer
    observe_document = function(buffer)
        local refresh = utils.coalesce_scheduled(function()
            if vim.api.nvim_get_current_buf() == buffer then
                P.refresh_unmatched_search()
            end
        end)
        vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "CursorMoved", "CursorMovedI" }, {
            buffer = buffer,
            callback = function()
                if unmatched_search then
                    refresh()
                end
            end,
        })
        vim.api.nvim_create_autocmd("BufLeave", {
            buffer = buffer,
            callback = function()
                unmatched_search = nil
            end,
        })
        vim.api.nvim_create_autocmd("ModeChanged", {
            buffer = buffer,
            callback = function()
                local event = vim.v.event
                ---@cast event {old_mode: string, new_mode: string}
                if nvim_editor.is_in_insert_mode(event.old_mode)
                    and not nvim_editor.is_in_insert_mode(event.new_mode)
                then
                    unmatched_search = nil
                end
            end,
        })
    end,

    ---Use the newly selected collection if the user is refining an unmatched search.
    ---@param collection_id PropertyComposer.CollectionId
    update_search_collection = function(collection_id)
        P.refresh_unmatched_search(collection_id)
    end,

    ---@return boolean
    is_open = function()
        local popup = active_popup
        return popup ~= nil and popup.window ~= nil and vim.api.nvim_win_is_valid(popup.window)
    end,
}

---@class PropertySuggestionsPrivate
P = {
    ---@param request PropertySuggestionsOpenRequest
    ---@param filter_text string
    ---@return PropertySuggestionsSearch
    read_search = function(request, filter_text)
        local buffer = vim.api.nvim_win_get_buf(request.anchor.window)
        local _, values, declared_properties = input_buffer_parser.parse_document(nvim_editor.get_buffer_text(buffer))
        return vim.tbl_extend("force", request, {
            filter_text = filter_text,
            context = { document_property_values = values, environment = request.environment },
            declared_properties = declared_properties,
        })
    end,

    ---@param search PropertySuggestionsSearch
    ---@param popup? PropertySuggestionsPopup
    present_search = function(search, popup)
        local was_unmatched = unmatched_search ~= nil
        local candidates = P.resolve_candidates(search)
        if #candidates > 0 then
            unmatched_search = nil
            search.clear_message()
            if popup then
                P.update_popup_candidates(popup, search, candidates)
            else
                P.open_candidates(search, candidates)
            end
            return
        end

        if not popup and not was_unmatched and search.origin == "automatic" then
            return
        end
        if popup then
            P.dismiss_popup(popup)
        end
        unmatched_search = search
        if not was_unmatched then
            search.show_message("No matching properties")
        end
    end,

    ---@param collection_id? PropertyComposer.CollectionId
    refresh_unmatched_search = function(collection_id)
        local search = unmatched_search
        if not search then
            return
        end

        local window = search.anchor.window
        local anchor = nvim_editor.get_cursor_position(window)
        local value_column = input_buffer_parser.get_value_assignment_column(nvim_editor.get_cursor_line(window))
        if anchor.row ~= search.anchor.row or (value_column and anchor.column >= value_column) then
            unmatched_search = nil
            return
        end

        local filter_text = input_buffer_parser.parse_line(nvim_editor.get_cursor_line_prefix(window)) or ""
        collection_id = collection_id or search.collection_id
        if filter_text ~= search.filter_text or collection_id ~= search.collection_id then
            local request = vim.tbl_extend("force", search, { anchor = anchor, collection_id = collection_id })
            P.present_search(P.read_search(request, filter_text))
        end
    end,

    ---@param request PropertySuggestionsSearch
    ---@return PropertyCatalogEntry[]
    resolve_candidates = function(request)
        return property_catalog_resolver.get_property_suggestions(
            request.collection_id,
            request.filter_text,
            request.context,
            request.origin == "automatic" and request.declared_properties or nil
        )
    end,

    ---@param request PropertySuggestionsSearch
    ---@param candidates PropertyCatalogEntry[]
    open_candidates = function(request, candidates)
        local lines, layout = P.format_candidate_lines(candidates, request)
        local config = P.fit_popup_window(request.anchor, lines, candidates)
        if not config then
            return
        end

        local popup = {
            anchor = vim.deepcopy(request.anchor),
            buffer = nvim_editor.create_display_buffer(),
            candidates = candidates,
            request = request,
        }
        active_popup = popup

        local opened, failure = pcall(P.open_popup_window, popup, config, lines, layout)
        if not opened then
            M.close()
            error(failure, 0)
        end
    end,

    ---@param popup PropertySuggestionsPopup
    close_popup = function(popup)
        active_popup = nil
        nvim_editor.close_window_and_discard_buffer(popup.window, popup.buffer)
    end,

    ---@param popup PropertySuggestionsPopup
    dismiss_popup = function(popup)
        P.close_popup(popup)
        popup.request.on_dismiss(popup.anchor)
    end,

    ---@param popup PropertySuggestionsPopup
    ---@param config vim.api.keyset.win_config
    ---@param lines string[]
    ---@param layout TextLayout
    open_popup_window = function(popup, config, lines, layout)
        P.render_candidate_lines(popup.buffer, lines, layout)
        P.attach_popup_keymaps(popup)

        nvim_editor.enter_normal_mode(popup.anchor.window)
        local window = nvim_editor.open_window(popup.buffer, true, config, { wrap = false })
        popup.window = window
        vim.wo[window].cursorline = true
        local selected_row = P.find_selection_row(popup.candidates, popup.request)
        nvim_editor.move_cursor_to_line_start(window, selected_row)
        P.update_description(popup)
        vim.api.nvim_create_autocmd("CursorMoved", {
            buffer = popup.buffer,
            callback = function() P.update_description(popup) end,
        })

        nvim_editor.on_resize_while_buffer_exists(popup.buffer, { scope = "editor" }, function()
            P.resize_popup(popup)
        end)
        nvim_editor.on_buffer_wipeout(popup.buffer, function()
            if active_popup == popup then
                vim.schedule(function()
                    if active_popup == popup then
                        P.dismiss_popup(popup)
                    end
                end)
            end
        end)
    end,

    ---@param popup PropertySuggestionsPopup
    attach_popup_keymaps = function(popup)
        keymaps.attach_property_suggestions(popup.buffer, {
            open_application_help = function()
                application_help.open_from(assert(popup.window), "normal")
            end,
            next_item = function()
                P.move_selection(popup, 1)
            end,
            previous_item = function()
                P.move_selection(popup, -1)
            end,
            confirm = function()
                P.confirm_selection(popup)
            end,
            cancel = function() P.dismiss_popup(popup) end,
            select_collection = function()
                P.select_collection(popup)
            end,
        })
    end,

    ---@param popup PropertySuggestionsPopup
    select_collection = function(popup)
        local select_by_hint = popup.request.on_select_collection
        if not select_by_hint then
            return
        end

        local collection_id = select_by_hint()
        if collection_id and active_popup == popup and M.is_open() then
            local request = vim.tbl_extend("force", popup.request, { collection_id = collection_id })
            P.present_search(request, popup)
        end
    end,

    ---Refresh suggestions in place, keeping the original anchor.
    ---@param popup PropertySuggestionsPopup
    ---@param request PropertySuggestionsSearch
    ---@param candidates PropertyCatalogEntry[]
    update_popup_candidates = function(popup, request, candidates)
        local row = nvim_editor.get_cursor_row(popup.window)
        local selected_candidate = popup.candidates[row]
        local lines, layout = P.format_candidate_lines(candidates, request)
        local config = P.fit_popup_window(popup.anchor, lines, candidates)
        if not config then
            P.dismiss_popup(popup)
            return
        end

        popup.request = request
        popup.candidates = candidates
        vim.api.nvim_win_set_config(popup.window, config)
        P.render_candidate_lines(popup.buffer, lines, layout)
        local selected_row = P.find_selection_row(candidates, request, selected_candidate)
        nvim_editor.move_cursor_to_line_start(popup.window, selected_row)
        P.update_description(popup)
    end,

    ---@param popup PropertySuggestionsPopup
    confirm_selection = function(popup)
        local row = nvim_editor.get_cursor_row(popup.window)
        local candidate = popup.candidates[row]
        if candidate then
            local on_select = popup.request.on_select
            P.close_popup(popup)
            vim.api.nvim_set_current_win(popup.anchor.window)
            on_select(candidate.id)
        end
    end,

    ---@param popup PropertySuggestionsPopup
    ---@param offset integer
    move_selection = function(popup, offset)
        if #popup.candidates > 0 then
            local row = nvim_editor.get_cursor_row(popup.window)
            local next_row = (row - 1 + offset) % #popup.candidates + 1
            nvim_editor.move_cursor_to_line_start(popup.window, next_row)
        end
    end,

    ---@param candidates PropertyCatalogEntry[]
    ---@param request PropertySuggestionsSearch
    ---@param previous_candidate? PropertyCatalogEntry
    ---@return integer
    find_selection_row = function(candidates, request, previous_candidate)
        local first_unconfigured
        for row, candidate in ipairs(candidates) do
            if previous_candidate and candidate.id == previous_candidate.id then
                return row
            end
            if not request.declared_properties[candidate.id] then
                first_unconfigured = first_unconfigured or row
            end
        end
        return first_unconfigured or 1
    end,

    ---@param candidates PropertyCatalogEntry[]
    ---@param request PropertySuggestionsSearch
    ---@return string[] lines
    ---@return TextLayout layout
    format_candidate_lines = function(candidates, request)
        local rows = {}
        local identifier_width, label_width = 0, 0
        for row, candidate in ipairs(candidates) do
            local value = request.context.document_property_values[candidate.id]
            local preview = request.declared_properties[candidate.id] and "[no value]" or "—"
            if value ~= nil then
                preview = utils.to_single_line(input_buffer_formatter.format_value(value))
            end
            local label = utils.to_single_line(candidate.element.label)
            rows[row] = { candidate.id, preview, label }
            identifier_width = math.max(identifier_width, vim.fn.strdisplaywidth(candidate.id))
            label_width = math.max(label_width, vim.fn.strdisplaywidth(label))
        end

        local max_value_width = math.max(1,
            nvim_editor.get_max_rounded_float_width() - identifier_width - label_width - 2 * #COLUMN_SEPARATOR)
        for _, row in ipairs(rows) do
            row[2] = utils.abbreviate_text(row[2], max_value_width) or "…"
        end
        return utils.format_aligned_columns(rows, { column_separator = COLUMN_SEPARATOR, indent = "" })
    end,

    ---@param buffer integer
    ---@param lines string[]
    ---@param layout TextLayout
    render_candidate_lines = function(buffer, lines, layout)
        nvim_editor.replace_buffer_lines(buffer, lines)
        candidate_marks:clear_buffer(buffer)
        for row, cells in ipairs(layout) do
            for column, cell in ipairs(cells) do
                if cell.start_column < cell.end_column then
                    candidate_marks:highlight(buffer, {
                        row = row,
                        start_column = cell.start_column,
                        end_column = cell.end_column,
                        hl_group = COLUMN_HIGHLIGHTS[column],
                    })
                end
            end
        end
    end,

    ---@param popup PropertySuggestionsPopup
    update_description = function(popup)
        local window = assert(popup.window)
        local candidate = popup.candidates[nvim_editor.get_cursor_row(window)]
        local description = candidate and candidate.element.description
        ---@type string|[string, string][]
        local footer = ""
        if description and description ~= "" then
            local width = nvim_editor.get_window_text_width(window) - 2 * #DESCRIPTION_PADDING
            local text = utils.abbreviate_text(utils.to_single_line(description), width)
            if text then
                footer = { { DESCRIPTION_PADDING .. text .. DESCRIPTION_PADDING, "Comment" } }
            end
        end
        vim.api.nvim_win_set_config(window, { footer = footer })
    end,

    ---@param anchor PropertySuggestionsAnchor
    ---@param lines string[]
    ---@param candidates PropertyCatalogEntry[]
    ---@return vim.api.keyset.win_config?
    fit_popup_window = function(anchor, lines, candidates)
        local width = nvim_editor.get_max_display_width(lines)
        for _, candidate in ipairs(candidates) do
            local description = candidate.element.description
            if description and description ~= "" then
                local description_width = vim.fn.strdisplaywidth(utils.to_single_line(description))
                width = math.max(width, description_width + 2 * #DESCRIPTION_PADDING)
            end
        end
        return nvim_editor.fit_anchored_window(anchor, { width = math.max(1, width), height = #lines })
    end,

    ---@param popup PropertySuggestionsPopup
    resize_popup = function(popup)
        local lines, layout = P.format_candidate_lines(popup.candidates, popup.request)
        local config = P.fit_popup_window(popup.anchor, lines, popup.candidates)
        if not config then
            -- Close after VimResized so BufWipeout can release the resize listener.
            vim.schedule(function()
                if active_popup == popup then
                    P.dismiss_popup(popup)
                end
            end)
            return
        end

        local row = nvim_editor.get_cursor_row(popup.window)
        vim.api.nvim_win_set_config(popup.window, config)
        P.render_candidate_lines(popup.buffer, lines, layout)
        nvim_editor.move_cursor_to_line_start(popup.window, row)
        P.update_description(popup)
    end,
}

return M
