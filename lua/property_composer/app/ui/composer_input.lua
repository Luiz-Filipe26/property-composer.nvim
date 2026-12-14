local application_help = require("property_composer.app.ui.application_help")
local collection_panel = require("property_composer.app.ui.collection_panel")
local composition_diagnostics = require("property_composer.app.ui.composition_diagnostics")
local input_buffer_formatter = require("property_composer.app.input_buffer_formatter")
local input_buffer_parser = require("property_composer.app.input_buffer_parser")
local keymaps = require("property_composer.app.keymaps")
local nvim_editor = require("property_composer.support.nvim_editor")
local property_catalog = require("property_composer.app.property_catalog_resolver")
local property_suggestions = require("property_composer.app.ui.property_suggestions")
local property_value_editor = require("property_composer.app.ui.property_value_editor")
local utils = require("property_composer.support.utils")

local TOAST_DURATION_MS = 2000
local toast_marks = nvim_editor.create_namespace_ctx()

---@class PropertyComposerInputOpenRequest
---@field initial_text string Already formatted by the caller.
---@field window_config vim.api.keyset.win_config
---@field environment PropertyComposer.Environment
---@field on_confirm fun(values: PropertyComposer.Values) Receives only explicitly declared, validated values.
---@field cancel_composition fun() Cancel the session immediately.
---@field on_unexpected_close? fun() Called after the input and its auxiliary windows have closed.

---@class PropertyComposerInputActions
---@field request_contextual_assistance fun()
---@field advance_to_next_property fun()
---@field select_collection fun()
---@field confirm_composition fun()
---@field request_cancel_composition fun()
---@field open_application_help fun()

---@class PropertyComposerInputSurface
---@field buffer integer
---@field window integer
---@field request PropertyComposerInputOpenRequest
---@field diagnostics CompositionDiagnosticSession
---@field toast_mark_id? integer
---@field auto_suggestion_row? integer Row where automatic suggestions have already been considered.

---@type PropertyComposerInputSurface?
local active_surface
local M, P

---@class PropertyComposerInput
M = {
    ---@return boolean
    is_editor_active = function()
        return active_surface ~= nil and vim.api.nvim_buf_is_loaded(active_surface.buffer)
    end,

    ---Open the document window with caller-prepared text and geometry.
    ---@param request PropertyComposerInputOpenRequest
    open = function(request)
        assert(not active_surface, "The Property Composer input is already open")
        local surface = P.open_input_surface(request)
        active_surface = surface
        if not nvim_editor.is_in_insert_mode() then
            vim.cmd.startinsert()
        else
            P.request_automatic_suggestions(surface)
        end
    end,

    ---Apply the layout to the currently open document window.
    ---@param geometry PropertyComposerPanelGeometry
    set_window_geometry = function(geometry)
        local surface = active_surface
        if surface and vim.api.nvim_win_is_valid(surface.window) then
            vim.api.nvim_win_set_config(surface.window, geometry)
        end
    end,

    ---Dismiss temporary interactions and discard the document window and buffer.
    close = function()
        local surface = active_surface
        if not surface then
            return
        end

        active_surface = nil
        application_help.close()
        property_suggestions.close()
        property_value_editor.close()
        nvim_editor.close_window_and_discard_buffer(surface.window, surface.buffer)
    end,
}

---@class PropertyComposerInputPrivate
P = {
    ---@param request PropertyComposerInputOpenRequest
    ---@return PropertyComposerInputSurface
    open_input_surface = function(request)
        local buffer = nvim_editor.create_display_buffer()
        local window
        local opened, surface = pcall(function()
            nvim_editor.initialize_editable_buffer(buffer, request.initial_text)
            window = nvim_editor.open_window(buffer, true, request.window_config)
            ---@type PropertyComposerInputSurface
            local input = {
                buffer = buffer,
                window = window,
                request = request,
                diagnostics = composition_diagnostics.attach(buffer, property_catalog.get_elements(), request.environment),
            }
            P.attach_input_actions(input)
            P.attach_document_commands(input)
            P.observe_document(input)
            property_suggestions.observe_document(buffer)
            P.observe_automatic_suggestions(input)
            return input
        end)

        if not opened then
            nvim_editor.close_window_and_discard_buffer(window, buffer)
            error(surface, 0)
        end
        return surface
    end,

    ---@param surface PropertyComposerInputSurface
    observe_document = function(surface)
        nvim_editor.observe_buffer(surface.buffer, {
            on_end = function()
                vim.schedule(function()
                    if active_surface == surface then
                        M.close()
                        if surface.request.on_unexpected_close then
                            surface.request.on_unexpected_close()
                        end
                    end
                end)
            end,
        })
    end,

    ---@param surface PropertyComposerInputSurface
    attach_input_actions = function(surface)
        keymaps.attach_composition_input(surface.buffer, {
            request_contextual_assistance = function() P.request_contextual_assistance(surface) end,
            advance_to_next_property = function()
                nvim_editor.close_undo_block(surface.buffer)
                P.advance_to_next_property(surface, nvim_editor.get_cursor_row(surface.window))
            end,
            select_collection = function()
                local collection_id = collection_panel.select_collection_by_hint()
                if collection_id then
                    property_suggestions.update_search_collection(collection_id)
                end
            end,
            confirm_composition = function()
                P.confirm_document(surface)
            end,
            request_cancel_composition = function() P.request_cancel_composition(surface) end,
            open_application_help = function()
                local interaction = nvim_editor.capture_editing_context(surface.window)
                application_help.open(function()
                    if active_surface == surface then
                        nvim_editor.restore_editing_context(interaction)
                    end
                end)
            end,
        })
    end,

    ---Route supported interactive Ex commands before they write or close the document.
    ---@param surface PropertyComposerInputSurface
    attach_document_commands = function(surface)
        local actions = {
            w = P.confirm_document,
            write = P.confirm_document,
            wq = P.confirm_document,
            q = P.request_cancel_composition,
            quit = P.request_cancel_composition,
            ["q!"] = function() surface.request.cancel_composition() end,
        }
        vim.api.nvim_create_autocmd("CmdlineLeave", {
            buffer = surface.buffer,
            callback = function()
                local event = vim.v.event
                ---@cast event { cmdtype: string, abort: boolean }
                if event.cmdtype ~= ":" or event.abort then
                    return
                end

                local action = actions[vim.trim(vim.fn.getcmdline())]
                if not action then
                    return
                end

                -- Update the live event and leave the typed command in history.
                vim.cmd("let v:event.abort = v:true")
                vim.schedule(function()
                    if active_surface == surface then action(surface) end
                end)
            end,
        })
    end,

    ---@param surface PropertyComposerInputSurface
    confirm_document = function(surface)
        local values = composition_diagnostics.validate_for_confirmation(surface.diagnostics)
        if values then
            surface.request.on_confirm(values)
        elseif nvim_editor.is_in_insert_mode() then
            vim.cmd.stopinsert()
        end
    end,

    ---@param surface PropertyComposerInputSurface
    request_cancel_composition = function(surface)
        local text = nvim_editor.get_buffer_text(surface.buffer)
        if text == surface.request.initial_text
            or vim.fn.confirm("Discard unsaved changes?", "&Yes\n&No", 2) == 1
        then
            surface.request.cancel_composition()
        end
    end,

    ---@param surface PropertyComposerInputSurface
    observe_automatic_suggestions = function(surface)
        vim.api.nvim_create_autocmd({ "InsertEnter", "CursorMovedI", "CursorMoved" }, {
            buffer = surface.buffer,
            callback = function(event)
                if event.event == "CursorMoved" then
                    if nvim_editor.get_cursor_row(surface.window) ~= surface.auto_suggestion_row then
                        surface.auto_suggestion_row = nil
                    end
                else
                    P.request_automatic_suggestions(surface)
                end
            end,
        })
    end,

    ---@param surface PropertyComposerInputSurface
    request_automatic_suggestions = function(surface)
        local row = nvim_editor.get_cursor_row(surface.window)
        if row == surface.auto_suggestion_row then
            return
        end
        surface.auto_suggestion_row = nil
        if not utils.is_blank_line(nvim_editor.get_buffer_line(surface.buffer, row)) then
            surface.auto_suggestion_row = row
            return
        end

        -- Let the entry into Insert or the document finish before opening the popup.
        vim.schedule(function()
            if active_surface == surface
                and row ~= surface.auto_suggestion_row
                and nvim_editor.is_editing_line(surface.window, row)
                and utils.is_blank_line(nvim_editor.get_buffer_line(surface.buffer, row))
            then
                local collection_id = assert(collection_panel.get_active_collection_id(), "The collection panel must be open")
                if property_catalog.is_auto_suggestion_enabled(collection_id) then
                    surface.auto_suggestion_row = row
                    P.open_property_suggestions(surface, collection_id, "automatic")
                end
            end
        end)
    end,

    ---@param surface PropertyComposerInputSurface
    request_contextual_assistance = function(surface)
        local position = nvim_editor.get_cursor_position(surface.window)
        local line = nvim_editor.get_buffer_line(surface.buffer, position.row)
        local value_column = input_buffer_parser.get_value_assignment_column(line)
        if value_column and position.column >= value_column then
            property_suggestions.close()
            P.open_property_value_editor(surface, position.row)
        else
            local collection_id = assert(collection_panel.get_active_collection_id(), "The collection panel must be open")
            P.open_property_suggestions(surface, collection_id, "explicit")
        end
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param collection_id PropertyComposer.CollectionId
    ---@param origin PropertySuggestionOrigin
    open_property_suggestions = function(surface, collection_id, origin)
        local anchor = nvim_editor.get_cursor_position(surface.window)
        property_suggestions.open({
            anchor = anchor,
            collection_id = collection_id,
            origin = origin,
            environment = surface.request.environment,
            on_select = function(property_id)
                P.select_suggested_property(surface, anchor.row, property_id)
            end,
            on_select_collection = collection_panel.select_collection_by_hint,
            show_message = function(message)
                P.show_temporary_message(surface, anchor.row, message)
            end,
            clear_message = function()
                P.clear_temporary_message(surface)
            end,
        })
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param row integer
    ---@param message string
    show_temporary_message = function(surface, row, message)
        P.clear_temporary_message(surface)
        local mark_id = toast_marks:set_virtual_lines(surface.buffer, {
            row = row,
            above = vim.fn.winline() >= vim.api.nvim_win_get_height(surface.window),
            lines = { { { "  " .. message, "Comment" } } },
        })
        surface.toast_mark_id = mark_id
        vim.defer_fn(function()
            if surface.toast_mark_id == mark_id then
                P.clear_temporary_message(surface)
            end
        end, TOAST_DURATION_MS)
    end,

    ---@param surface PropertyComposerInputSurface
    clear_temporary_message = function(surface)
        local mark_id = surface.toast_mark_id
        surface.toast_mark_id = nil
        if mark_id and vim.api.nvim_buf_is_valid(surface.buffer) then
            vim.api.nvim_buf_del_extmark(surface.buffer, toast_marks.id, mark_id)
        end
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param editing_row integer
    ---@param property_id PropertyComposer.ElementId
    select_suggested_property = function(surface, editing_row, property_id)
        local lines = vim.api.nvim_buf_get_lines(surface.buffer, 0, -1, true)
        lines[editing_row] = ""
        local document, values = input_buffer_parser.parse_document(table.concat(lines, "\n"))
        local existing = vim.iter(document):find(function(declaration)
            return declaration.property_id == property_id
        end)

        local target_row = existing and existing.line or editing_row
        local property = assert(property_catalog.get_property(property_id))
        local value, insert_empty_string = P.resolve_initial_value(property, existing, {
            document_property_values = values,
            environment = surface.request.environment,
        })

        local line, value_column = input_buffer_formatter.format_declaration(property_id, value)
        nvim_editor.close_undo_block(surface.buffer)
        if target_row ~= editing_row then
            nvim_editor.replace_buffer_line(surface.buffer, editing_row, "")
        end
        nvim_editor.replace_buffer_line(surface.buffer, target_row, line)
        nvim_editor.close_undo_block(surface.buffer)
        local edit_position = {
            window = surface.window,
            row = target_row,
            column = insert_empty_string and value_column + 1 or value_column,
        }
        if not P.open_property_value_editor(surface, target_row, edit_position) then
            nvim_editor.start_insert_at(edit_position)
        end
    end,

    ---@param property PropertyComposer.Element
    ---@param existing PropertyInputDocumentLine?
    ---@param context PropertyComposer.Context
    ---@return PropertyComposer.Value? value
    ---@return boolean insert_empty_string
    resolve_initial_value = function(property, existing, context)
        local value
        if existing then
            value = existing.value
        else
            value = property.default
            if type(value) == "function" then
                local ok, default_value = pcall(value, context)
                if ok then
                    value = default_value
                else
                    value = nil
                end
            end
        end

        if value == nil and (property.type == "string" or property.type == "color") then
            return "", true
        end
        return value, false
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param row integer
    ---@param edit_position? PropertyComposerEditorPosition Position to resume at after accepting a suggestion.
    ---@return boolean opened
    open_property_value_editor = function(surface, row, edit_position)
        local line = nvim_editor.get_buffer_line(surface.buffer, row)
        local property_id, current_value = input_buffer_parser.parse_line(line)
        local property = property_id and property_catalog.get_property(property_id)
        if not property_id or not property then
            return false
        end

        if edit_position then
            vim.api.nvim_win_set_cursor(surface.window, { row, edit_position.column })
        end
        local editing_context = nvim_editor.capture_editing_context(surface.window)
        if edit_position then
            editing_context.position = edit_position
            editing_context.view.col = edit_position.column
            editing_context.resume_insert = true
        end

        local _, values = input_buffer_parser.parse_document(nvim_editor.get_buffer_text(surface.buffer))
        local opened = property_value_editor.open({
            property = property,
            current_value = current_value,
            context = { document_property_values = values, environment = surface.request.environment },
            on_finish = function(value)
                local function resume_document()
                    if active_surface == surface then
                        P.finish_editing_value(surface, editing_context, property_id, value)
                        composition_diagnostics.set_presentation_suspended(surface.diagnostics, false)
                    end
                end
                -- A text editor's stopinsert takes effect after its keymap returns.
                if nvim_editor.is_in_insert_mode() then
                    vim.schedule(resume_document)
                else
                    resume_document()
                end
            end,
        })
        if opened then
            composition_diagnostics.set_presentation_suspended(surface.diagnostics, true)
        end
        return opened
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param editing_context NvimEditorEditingContext
    ---@param property_id PropertyComposer.ElementId
    ---@param value PropertyComposer.Value?
    finish_editing_value = function(surface, editing_context, property_id, value)
        if value == nil then
            nvim_editor.restore_editing_context(editing_context)
            return
        end

        local row = editing_context.position.row
        local formatted_declaration = input_buffer_formatter.format_declaration(property_id, value)
        nvim_editor.close_undo_block(surface.buffer)
        nvim_editor.replace_buffer_line(surface.buffer, row, formatted_declaration)
        if P.is_last_nonblank_line(surface.buffer, row) then
            vim.api.nvim_set_current_win(surface.window)
            P.advance_to_next_property(surface, row)
        else
            nvim_editor.close_undo_block(surface.buffer)
            nvim_editor.restore_editing_context(editing_context)
        end
    end,

    ---@param buffer integer
    ---@param row integer
    ---@return boolean
    is_last_nonblank_line = function(buffer, row)
        local following_lines = vim.api.nvim_buf_get_lines(buffer, row, -1, true)
        for _, line in ipairs(following_lines) do
            if not utils.is_blank_line(line) then
                return false
            end
        end
        return true
    end,

    ---@param surface PropertyComposerInputSurface
    ---@param row integer
    advance_to_next_property = function(surface, row)
        local next_row = nvim_editor.ensure_blank_line_below(surface.buffer, row)
        nvim_editor.close_undo_block(surface.buffer)
        nvim_editor.start_insert_at({ window = surface.window, row = next_row, column = 0 })
    end,
}

return M
