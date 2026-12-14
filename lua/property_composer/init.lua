local composition_view = require("property_composer.app.ui.composition_view")
local formatter = require("property_composer.app.input_buffer_formatter")
local keymaps = require("property_composer.app.keymaps")
local property_catalog = require("property_composer.app.property_catalog_resolver")

---@class PropertyComposerSession
---@field request PropertyComposer.ComposerRequest

---@type PropertyComposerSession?
local active_session
local M, P

---@class PropertyComposer
M = {
    ---@param config PropertyComposer.Config
    setup = function(config)
        assert(not active_session, "Cannot configure the Property Composer while it is open")
        keymaps.setup_keymaps(config.keymaps)
    end,

    ---@param request PropertyComposer.ComposerRequest
    open_property_composer = function(request)
        assert(not active_session, "The Property Composer is already open")
        local session = {
            request = request,
        }
        active_session = session
        local opened, failure = pcall(P.open_session, session)
        if not opened then
            P.close_session(session)
            error(failure, 0)
        end
    end,

    close_property_composer = function()
        local session = active_session
        if session then
            P.cancel_session(session)
        end
    end,
}

---@class PropertyComposerPrivate
P = {
    ---@param session PropertyComposerSession
    open_session = function(session)
        local request = session.request
        local text = P.format_initial_document(request.initial_values or {})
        property_catalog.setup_definitions(request.definition)
        composition_view.open({
            title = request.definition.title,
            initial_collection_id = request.definition.selector.initial_collection,
            initial_text = text,
            environment = request.environment or { cwd = vim.fn.getcwd() },
            auto_suggestion = request.definition.auto_suggestion,
            on_confirm = function(values)
                if P.close_session(session) then
                    request.on_confirm(values)
                end
            end,
            cancel_composition = function()
                P.cancel_session(session)
            end,
        })
    end,

    ---@param session PropertyComposerSession
    cancel_session = function(session)
        if P.close_session(session) and session.request.on_cancel then
            session.request.on_cancel()
        end
    end,

    ---Release the session before closing its surfaces so callbacks can open another one.
    ---@param session PropertyComposerSession
    ---@return boolean closed
    close_session = function(session)
        if active_session ~= session then
            return false
        end

        active_session = nil
        composition_view.close()
        return true
    end,

    ---Format values in a stable order and retain all explicitly supplied values.
    ---@param values PropertyComposer.Values
    ---@return string
    format_initial_document = function(values)
        local property_ids = vim.tbl_keys(values)
        table.sort(property_ids)
        local lines = {}
        for index, property_id in ipairs(property_ids) do
            local value = values[property_id]
            if type(value) == "table" then
                assert(vim.islist(value), "Initial list must be dense: " .. property_id)
            end
            lines[index] = formatter.format_declaration(property_id, value)
        end
        return table.concat(lines, "\n")
    end,
}

return M
