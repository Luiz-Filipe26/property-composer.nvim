local parser = require("property_composer.app.input_buffer_parser")
local nvim_editor = require("property_composer.support.nvim_editor")
local property_validator = require("property_composer.app.property_validator")

local namespace = nvim_editor.create_namespace_ctx()
local DISPLAY_OPTIONS = {
    virtual_lines = true,
    virtual_text = false,
    signs = false,
    underline = false,
    update_in_insert = true,
}

---@class CompositionDiagnosticSession
---@field buffer integer
---@field elements PropertyComposer.Elements
---@field environment PropertyComposer.Environment
---@field active boolean
---@field diagnostic_tick? integer Changedtick of the last published validation, after activation.
---@field missing_line_count integer

---@class CompositionDiagnosticResult
---@field values PropertyComposer.Values
---@field line_diagnostics vim.Diagnostic.Set[]
---@field missing_messages string[]

local M, P

---@class PropertyComposerDiagnostics
M = {
    ---Track changes to the document once diagnostics have been activated.
    ---@param buffer integer
    ---@param elements PropertyComposer.Elements
    ---@param environment PropertyComposer.Environment
    ---@return CompositionDiagnosticSession
    attach = function(buffer, elements, environment)
        local session = {
            buffer = buffer,
            elements = elements,
            environment = environment,
            active = true,
            missing_line_count = 0,
        }
        P.observe_document(session)
        return session
    end,

    ---Validate the full document immediately and activate diagnostics on failure.
    ---@param session CompositionDiagnosticSession
    ---@return PropertyComposer.Values? values Nil when the document has errors.
    validate_for_confirmation = function(session)
        if not session.active then
            return nil
        end
        local tick = vim.api.nvim_buf_get_changedtick(session.buffer)
        local result = P.validate_document(session)
        if not session.active then
            return nil
        end
        if #result.line_diagnostics == 0 and #result.missing_messages == 0 then
            return result.values
        end
        session.diagnostic_tick = tick
        P.show(session, result)
        return nil
    end,
}

---@class PropertyComposerDiagnosticsPrivate
P = {
    ---@param session CompositionDiagnosticSession
    observe_document = function(session)
        local buffer = session.buffer
        local group = vim.api.nvim_create_augroup("PropertyComposerDiagnostics" .. buffer, { clear = true })
        vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
            group = group,
            buffer = buffer,
            callback = function()
                local tick = vim.api.nvim_buf_get_changedtick(buffer)
                -- Neovim can report the same change in both modes.
                if session.diagnostic_tick and session.diagnostic_tick ~= tick then
                    session.diagnostic_tick = tick
                    P.show(session, P.validate_document(session))
                end
            end,
        })

        vim.api.nvim_create_autocmd("WinResized", {
            group = group,
            callback = function()
                if session.missing_line_count == 0 then
                    return
                end
                for _, window in ipairs(vim.v.event.windows or {}) do
                    if vim.api.nvim_win_get_buf(window) == buffer then
                        P.reveal_above_first_line(window, session.missing_line_count)
                    end
                end
            end,
        })
        nvim_editor.observe_buffer(buffer, {
            on_end = function() P.stop_observing(session, group) end,
        })
    end,

    ---@param session CompositionDiagnosticSession
    ---@param group integer
    stop_observing = function(session, group)
        if not session.active then
            return
        end

        session.active = false
        vim.api.nvim_del_augroup_by_id(group)
        -- Reset emits DiagnosticChanged and must run outside detach or wipeout.
        vim.schedule(function()
            if vim.api.nvim_buf_is_valid(session.buffer) then
                namespace:clear_buffer(session.buffer)
                vim.diagnostic.reset(namespace.id, session.buffer)
            end
        end)
    end,

    ---@param session CompositionDiagnosticSession
    ---@return CompositionDiagnosticResult
    validate_document = function(session)
        local declarations, values = parser.parse_document(nvim_editor.get_buffer_text(session.buffer))
        local context = { document_property_values = values, environment = session.environment }
        local issues = property_validator.validate(declarations, session.elements, context)
        local diagnostics, missing = {}, {}
        for _, declaration in ipairs(declarations) do
            if declaration.error then
                diagnostics[#diagnostics + 1] = P.line_diagnostic(declaration.line, declaration.error.message)
            end
        end
        for _, issue in ipairs(issues) do
            local message = issue.property_id .. ": " .. issue.message
            if issue.line then
                diagnostics[#diagnostics + 1] = P.line_diagnostic(issue.line, message)
            else
                missing[#missing + 1] = message
            end
        end
        return { values = values, line_diagnostics = diagnostics, missing_messages = missing }
    end,

    ---@param line integer
    ---@param message string
    ---@return vim.Diagnostic.Set
    line_diagnostic = function(line, message)
        return {
            lnum = line - 1,
            col = 0,
            severity = vim.diagnostic.severity.ERROR,
            source = "Property Composer",
            message = message,
        }
    end,

    ---@param session CompositionDiagnosticSession
    ---@param result CompositionDiagnosticResult
    show = function(session, result)
        if not session.active then
            return
        end
        local buffer = session.buffer
        vim.diagnostic.set(namespace.id, buffer, result.line_diagnostics, DISPLAY_OPTIONS)
        -- A DiagnosticChanged observer can close the buffer during set().
        if not session.active then
            return
        end
        namespace:clear_buffer(buffer)
        local lines = {}
        for _, message in ipairs(result.missing_messages) do
            for text in message:gmatch("[^\n]+") do
                lines[#lines + 1] = { { text, "DiagnosticVirtualLinesError" } }
            end
        end
        session.missing_line_count = #lines
        if #lines > 0 then
            -- Native diagnostic virtual lines are rendered below their anchor.
            namespace:set_virtual_lines(buffer, { row = 1, lines = lines, above = true })
            for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
                P.reveal_above_first_line(window, #lines)
            end
        end
    end,

    ---Reveal virtual lines above a visible first line without scrolling the view to the top.
    ---@param window integer
    ---@param line_count integer
    reveal_above_first_line = function(window, line_count)
        vim.api.nvim_win_call(window, function()
            local view = vim.fn.winsaveview()
            if view.topline == 1 then
                -- Filler above the first line must be included explicitly in the view.
                view.topfill = math.min(line_count, vim.api.nvim_win_get_height(window) - 1)
                vim.fn.winrestview(view)
            end
        end)
    end,
}

return M
