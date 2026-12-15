local composition_view = require("property_composer.app.ui.composition_view")
local formatter = require("property_composer.app.input_buffer_formatter")
local keymaps = require("property_composer.app.keymaps")
local property_catalog = require("property_composer.app.property_catalog_resolver")
local nvim_editor = require("property_composer.support.nvim_editor")

---@class PropertyComposerSession
---@field request PropertyComposer.ComposerRequest
---@field client_window integer
---@field closing? boolean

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
            client_window = vim.api.nvim_get_current_win(),
        }
        active_session = session
        local opened, failure = pcall(P.open_session, session)
        if not opened then
            active_session = nil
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
            on_confirm = function(values)
                P.close_session(session, function()
                    request.on_confirm(values)
                end)
            end,
            cancel_composition = function()
                P.cancel_session(session)
            end,
        })
    end,

    ---@param session PropertyComposerSession
    cancel_session = function(session)
        P.close_session(session, session.request.on_cancel)
    end,

    ---End editing in the composer before closing its surfaces and handing focus back.
    ---@param session PropertyComposerSession
    ---@param on_closed? fun()
    close_session = function(session, on_closed)
        if active_session ~= session or session.closing then
            return
        end

        session.closing = true
        local function finish()
            composition_view.close()
            if vim.api.nvim_win_is_valid(session.client_window) then
                vim.api.nvim_set_current_win(session.client_window)
            end
            active_session = nil
            if on_closed then on_closed() end
        end
        local window = composition_view.get_window_for_close()
        if window then
            nvim_editor.enter_normal_mode(window, finish)
        else
            finish()
        end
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
