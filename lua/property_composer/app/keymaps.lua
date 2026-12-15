local nvim_editor = require("property_composer.support.nvim_editor")
local utils = require("property_composer.support.utils")

local defaults = {
    activate_collection_hint = "<C-g>",
    help = "<F1>",
    request_contextual_assistance = "<C-Space>",
    property_composer = { confirm_composition = "<C-s>", cancel_composition = "<Esc>" },
    composition_buffer = { advance_to_next_line = "<CR>" },
    contextual_selector = {
        focus_next_item = "<Tab>",
        focus_previous_item = "<S-Tab>",
        toggle_current_item = "<Space>",
        confirm_selection = "<CR>",
        cancel_selection = "<Esc>",
    },
    value_editor = { confirm_value = "<CR>", cancel_editing = "<Esc>" },
    slider = {
        increase_value = "l", decrease_value = "h",
        increase_value_coarsely = "L", decrease_value_coarsely = "H",
    },
    list_editor = {
        add_item = "a", edit_item = "e", remove_item = "d",
        move_item_up = "K", move_item_down = "J",
    },
}

local HELP_CLOSE_KEYS = { "q", "<Esc>" }
local COARSE_STEP_COUNT = 10
local DISPLAY_MODIFIERS = { C = "Ctrl", S = "Shift", M = "Alt", A = "Alt", D = "Super" }
local DISPLAY_KEYS = { CR = "Enter", BS = "Backspace", Del = "Delete", Bslash = "\\", lt = "<" }

---@class PropertyComposerHelpShortcut
---@field keys string[]
---@field description string

local active_keymaps = defaults

local M, P

---@class PropertyComposerKeymaps
M = {
    ---@param keymaps? PropertyComposer.Keymaps
    setup_keymaps = function(keymaps)
        active_keymaps = vim.deepcopy(vim.tbl_deep_extend("force", defaults, keymaps or {}))
    end,

    ---Return the first active help key for display, or nil if there are no aliases.
    ---@return string?
    get_help_key = function()
        local help_key = active_keymaps.help
        if type(help_key) == "table" then
            return help_key[1]
        end
        return help_key
    end,

    ---Format a key in Neovim notation for display in the Composer.
    ---@param key string
    ---@return string
    format_key_for_display = function(key)
        return (vim.fn.keytrans(vim.keycode(key)):gsub("<([^<>]+)>", P.format_display_key_chord))
    end,

    ---Return the display keys for opening suggestions in a text editor.
    ---@return string[]
    get_text_suggestions_display_keys = function()
        return P.format_keymap_for_display(active_keymaps.contextual_selector.focus_next_item)
    end,

    ---@return string[] decrease
    ---@return string[] increase
    get_slider_step_display_keys = function()
        local slider = active_keymaps.slider
        return P.format_keymap_for_display(slider.decrease_value),
            P.format_keymap_for_display(slider.increase_value)
    end,

    ---@return table<string, string[]>
    get_list_editor_display_keys = function()
        local keys = active_keymaps.list_editor
        return {
            add_item = P.format_keymap_for_display(keys.add_item),
            request_contextual_assistance = P.format_keymap_for_display(active_keymaps.request_contextual_assistance),
            edit_item = P.format_keymap_for_display(keys.edit_item),
            remove_item = P.format_keymap_for_display(keys.remove_item),
            move_item_up = P.format_keymap_for_display(keys.move_item_up),
            move_item_down = P.format_keymap_for_display(keys.move_item_down),
        }
    end,

    ---Return the configured shortcuts in the order shown by application help.
    ---@return PropertyComposerHelpShortcut[]
    get_help_shortcuts = function()
        local composer = active_keymaps.property_composer
        local input = active_keymaps.composition_buffer
        local selector = active_keymaps.contextual_selector
        local editor = active_keymaps.value_editor
        local slider = active_keymaps.slider
        local list = active_keymaps.list_editor
        local shortcuts = {}

        ---@type [PropertyComposer.Keymap, string][]
        local bindings = {
            { P.include_shifted_control_key(composer.confirm_composition, "s"), "Confirm composition" },
            { composer.cancel_composition, "Request cancellation of the composition (Normal mode)" },
            { active_keymaps.request_contextual_assistance, "Show properties, edit a value, or suggest list items" },
            { P.include_shifted_control_key(active_keymaps.activate_collection_hint, "g"), "Choose a collection by hint" },
            { input.advance_to_next_line, "Continue on the next line" },
            { selector.focus_next_item, "Next suggestion, choice, list item, channel, or path candidate" },
            { selector.focus_previous_item, "Previous suggestion, item, channel, or path candidate" },
            { selector.confirm_selection, "Select the focused property suggestion" },
            { selector.cancel_selection, "Dismiss property suggestions" },
            { selector.toggle_current_item, "Toggle a choice or Boolean value" },
            { selector.focus_next_item, "Open suggested values in the text editor" },
            { editor.confirm_value, "Accept path completion or confirm the editor" },
            { editor.cancel_editing, "Dismiss path candidates or cancel value editing" },
            { slider.decrease_value, "Decrease the slider value or color channel" },
            { slider.increase_value, "Increase the slider value or color channel" },
            { slider.decrease_value_coarsely, "Decrease the slider or color channel by ten steps" },
            { slider.increase_value_coarsely, "Increase the slider or color channel by ten steps" },
            { list.add_item, "Add a list item" },
            { list.edit_item, "Edit a list item" },
            { list.remove_item, "Remove a list item" },
            { list.move_item_up, "Move a list item up" },
            { list.move_item_down, "Move a list item down" },
            { active_keymaps.help, "Open help" },
            { HELP_CLOSE_KEYS, "Close help" },
        }
        for _, binding in ipairs(bindings) do
            local keys = P.format_keymap_for_display(binding[1])
            if #keys > 0 then
                shortcuts[#shortcuts + 1] = {
                    keys = keys,
                    description = binding[2],
                }
            end
        end

        return shortcuts
    end,

    ---@param buffer integer
    ---@param close_help fun()
    attach_application_help = function(buffer, close_help)
        P.attach(buffer, "n", { { HELP_CLOSE_KEYS, "Close help", close_help } })
    end,

    ---Attach the semantic actions used by the main document input.
    ---@param buffer integer
    ---@param actions PropertyComposerInputActions
    attach_composition_input = function(buffer, actions)
        local composer = active_keymaps.property_composer
        local input = active_keymaps.composition_buffer
        local bindings = {
            { active_keymaps.help, "Open help", actions.open_application_help },
            { P.include_shifted_control_key(composer.confirm_composition, "s"), "Confirm composition", actions.confirm_composition },
            { active_keymaps.request_contextual_assistance, "Show properties or edit the current value", actions.request_contextual_assistance },
            { input.advance_to_next_line, "Continue on the next line", actions.advance_to_next_property },
            { P.include_shifted_control_key(active_keymaps.activate_collection_hint, "g"), "Select a collection by hint", actions.select_collection },
        }
        P.attach(buffer, "i", bindings)
        bindings[#bindings + 1] = { composer.cancel_composition, "Request cancellation", actions.request_cancel_composition }
        P.attach(buffer, "n", bindings)
    end,

    attach_collection_panel = function(buffer, open_help)
        P.attach(buffer, "n", { { active_keymaps.help, "Open help", open_help } })
    end,

    ---Attach navigation and selection for the property suggestions popup.
    attach_property_suggestions = function(buffer, actions)
        local keys = active_keymaps.contextual_selector
        P.attach(buffer, "n", {
            { active_keymaps.help, "Open help", actions.open_application_help },
            { keys.focus_next_item, "Next property", actions.next_item },
            { keys.focus_previous_item, "Previous property", actions.previous_item },
            { keys.confirm_selection, "Select property", actions.confirm },
            { keys.cancel_selection, "Dismiss property suggestions", actions.cancel },
            { P.include_shifted_control_key(active_keymaps.activate_collection_hint, "g"), "Select a collection by hint", actions.select_collection },
        })
    end,

    ---Attach the actions offered by a value control in its own buffer.
    attach_value_control = function(buffer, modes, actions, open_help)
        local editor = active_keymaps.value_editor
        local selector = active_keymaps.contextual_selector
        local slider = active_keymaps.slider
        local bindings = {
            { active_keymaps.help, "Open help", open_help },
            { editor.confirm_value, "Confirm value", actions.confirm },
            { editor.cancel_editing, "Cancel editing", actions.cancel },
        }
        if actions.open_suggestions then
            bindings[#bindings + 1] = { selector.focus_next_item, "Open suggested values", actions.open_suggestions }
        end
        if actions.next_item then
            bindings[#bindings + 1] = {
                selector.focus_next_item, "Next item", actions.next_item,
                pass_through_when_unhandled = true,
            }
        end
        if actions.previous_item then
            bindings[#bindings + 1] = {
                selector.focus_previous_item, "Previous item", actions.previous_item,
                pass_through_when_unhandled = true,
            }
        end
        if actions.toggle then
            bindings[#bindings + 1] = { selector.toggle_current_item, "Toggle item", actions.toggle }
        end
        if actions.adjust then
            vim.list_extend(bindings, {
                { slider.increase_value, "Increase value", function() actions.adjust(1) end },
                { slider.decrease_value, "Decrease value", function() actions.adjust(-1) end },
                { slider.increase_value_coarsely, "Increase by ten steps", function() actions.adjust(COARSE_STEP_COUNT) end },
                { slider.decrease_value_coarsely, "Decrease by ten steps", function() actions.adjust(-COARSE_STEP_COUNT) end },
            })
        end
        P.attach(buffer, modes, bindings)
    end,

    attach_list_editor = function(buffer, actions)
        local keys = active_keymaps.list_editor
        local editor_keys = active_keymaps.value_editor

        local bindings = {
            { active_keymaps.help, "Open help", actions.open_application_help },
            { keys.add_item,              "Add item",       actions.add_item },
            { keys.edit_item,             "Edit item",      actions.edit_item },
            { keys.remove_item,           "Remove item",    actions.remove_item },
            { keys.move_item_up,          "Move item up",   actions.move_item_up },
            { keys.move_item_down,        "Move item down", actions.move_item_down },
            { active_keymaps.contextual_selector.focus_next_item, "Next item", actions.next_item },
            { active_keymaps.contextual_selector.focus_previous_item, "Previous item", actions.previous_item },
            { editor_keys.confirm_value,  "Confirm",        actions.confirm },
            { editor_keys.cancel_editing, "Cancel",         actions.cancel },
        }
        if actions.request_contextual_assistance then
            bindings[#bindings + 1] = {
                active_keymaps.request_contextual_assistance,
                "Choose a suggested list item",
                actions.request_contextual_assistance,
            }
        end
        P.attach(buffer, "n", bindings)
    end,
}

---@class PropertyComposerKeymapsPrivate
P = {
    ---@param keymap PropertyComposer.Keymap
    ---@return string[]
    format_keymap_for_display = function(keymap)
        local aliases
        if type(keymap) == "string" then
            aliases = { keymap }
        else
            aliases = keymap
        end
        return utils.unique_strings(vim.tbl_map(M.format_key_for_display, aliases))
    end,

    ---Format one special key, preserving literal letter case.
    ---@param chord string Canonical Neovim key notation without angle brackets.
    ---@return string
    format_display_key_chord = function(chord)
        local parts = {}
        local modifier, key = chord:match("^([CMSAD])%-(.+)$")
        while modifier do
            parts[#parts + 1] = DISPLAY_MODIFIERS[modifier]
            chord = key
            modifier, key = chord:match("^([CMSAD])%-(.+)$")
        end
        parts[#parts + 1] = DISPLAY_KEYS[chord] or chord
        return table.concat(parts, "+")
    end,

    ---@param key PropertyComposer.Keymap
    ---@param letter string
    ---@return PropertyComposer.Keymap
    include_shifted_control_key = function(key, letter)
        local aliases = key
        if type(aliases) == "string" then
            aliases = { aliases }
        end
        local plain_key = "<c-" .. letter .. ">"
        local shifted_key = "<c-s-" .. letter .. ">"
        for _, alias in ipairs(aliases) do
            if alias:lower() == plain_key or alias:lower() == shifted_key then
                return vim.list_extend(vim.deepcopy(aliases), { plain_key, shifted_key })
            end
        end
        return key
    end,

    attach = function(buffer, modes, bindings)
        local installed = {}

        for _, binding in ipairs(bindings) do
            local key, description, action = unpack(binding)
            local keys = type(key) == "string" and { key } or key

            for _, alias in ipairs(keys) do
                local termcode = vim.api.nvim_replace_termcodes(
                    alias, true, true, true
                )

                assert(
                    not installed[termcode] or installed[termcode] == action,
                    "Conflicting key: " .. alias
                )

                if not installed[termcode] then
                    installed[termcode] = action

                    local callback = action
                    if binding.pass_through_when_unhandled then
                        callback = function()
                            if action() == false then
                                nvim_editor.queue_keys_without_remapping(alias)
                            end
                        end
                    end
                    vim.keymap.set(modes, alias, callback, {
                        buffer = buffer,
                        desc = description,
                        nowait = true,
                        silent = true,
                    })
                end
            end
        end
    end,
}

return M
