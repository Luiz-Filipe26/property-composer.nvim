---@meta

-- Keymaps declare keys, not callbacks or Neovim modes.
-- The library installs them only in the relevant interaction context,
-- handles precedence and returns focus in the mode used by the destination.
-- Omitted keys use library defaults. No public action functions are required.

---@alias PropertyComposer.Keymap string|string[]

---@class PropertyComposer.ComposerKeymaps
---@field confirm_composition? PropertyComposer.Keymap
---@field cancel_composition? PropertyComposer.Keymap

---@class PropertyComposer.CompositionBufferKeymaps
---@field advance_to_next_line? PropertyComposer.Keymap

---@class PropertyComposer.ContextualSelectorKeymaps
---@field focus_next_item? PropertyComposer.Keymap
---@field focus_previous_item? PropertyComposer.Keymap
---@field toggle_current_item? PropertyComposer.Keymap
---@field confirm_selection? PropertyComposer.Keymap
---@field cancel_selection? PropertyComposer.Keymap

---@class PropertyComposer.SliderKeymaps
---@field increase_value? PropertyComposer.Keymap
---@field decrease_value? PropertyComposer.Keymap
---@field increase_value_coarsely? PropertyComposer.Keymap
---@field decrease_value_coarsely? PropertyComposer.Keymap

---@class PropertyComposer.ValueEditorKeymaps
---@field confirm_value? PropertyComposer.Keymap
---@field cancel_editing? PropertyComposer.Keymap

---@class PropertyComposer.ListEditorKeymaps
---@field add_item? PropertyComposer.Keymap
---@field edit_item? PropertyComposer.Keymap
---@field remove_item? PropertyComposer.Keymap
---@field move_item_up? PropertyComposer.Keymap
---@field move_item_down? PropertyComposer.Keymap

---@class PropertyComposer.Keymaps
---@field property_composer? PropertyComposer.ComposerKeymaps
---@field composition_buffer? PropertyComposer.CompositionBufferKeymaps
---@field contextual_selector? PropertyComposer.ContextualSelectorKeymaps
---@field slider? PropertyComposer.SliderKeymaps
---@field value_editor? PropertyComposer.ValueEditorKeymaps
---@field list_editor? PropertyComposer.ListEditorKeymaps
---@field activate_collection_hint? PropertyComposer.Keymap
---@field request_contextual_assistance? PropertyComposer.Keymap Show properties or edit a value in the document, or suggest list items when available. Defaults to "<C-Space>".
---@field help? PropertyComposer.Keymap Open the Property Composer help from the document, collection panel, property selector, or value editor.
