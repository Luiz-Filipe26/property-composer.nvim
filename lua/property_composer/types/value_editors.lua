---@meta

-- Editors describe temporary instruments of manipulation.
-- They do not own the underlying property or its value.
--
-- Confirmation, cancellation and initialization from the
-- current value are intrinsic behaviors of the implementation.


-- ------------------------------------------------------------
-- Text editor
-- ------------------------------------------------------------

---@class PropertyComposer.TextEditor
---@field type "text"
---@field placeholder? string


-- ------------------------------------------------------------
-- Path editor
-- ------------------------------------------------------------

---@alias PropertyComposer.PathKind FilesystemPathKind

---Path completion in text, without a separate file browser.
---@class PropertyComposer.PathEditor
---@field type "path"
---@field kind PropertyComposer.PathKind
---@field allow_new? boolean Defaults to true. Allows nonexistent paths in the editor. Existing paths must match kind. Direct document edits are subject to the property validator.


-- ------------------------------------------------------------
-- Single selection
-- ------------------------------------------------------------

---@class PropertyComposer.SingleSelectEditor
---@field type "single_select"


-- ------------------------------------------------------------
-- Multiple selection
-- ------------------------------------------------------------

---The existing values are initially selected.
---Toggling candidates does not alter the document until
---the entire selection is confirmed.
---@class PropertyComposer.MultiSelectEditor
---@field type "multi_select"


-- ------------------------------------------------------------
-- Boolean editor
-- ------------------------------------------------------------

---@class PropertyComposer.ToggleEditor
---@field type "toggle"


-- ------------------------------------------------------------
-- Slider
-- ------------------------------------------------------------

---The valid range is obtained from the element's constraints.
---The step controls navigation, not semantic validity.
---@class PropertyComposer.SliderEditor
---@field type "slider"
---@field step number
---@field precision? integer Nonnegative decimal places for the displayed value. Defaults to 6 and applies only to decimal sliders.


-- ------------------------------------------------------------
-- Color picker
-- ------------------------------------------------------------

---The color definition supplies the format and alpha channel for the property or list item.
---@class PropertyComposer.ColorPickerEditor
---@field type "color_picker"


-- ------------------------------------------------------------
-- List editor
-- ------------------------------------------------------------

---@alias PropertyComposer.ListItemEditor
---| PropertyComposer.TextEditor
---| PropertyComposer.PathEditor
---| PropertyComposer.ToggleEditor
---| PropertyComposer.SliderEditor
---| PropertyComposer.ColorPickerEditor

---Edits an ordered sequence of freely supplied values.
---@class PropertyComposer.ListEditor
---@field type "list"
---@field item_editor PropertyComposer.ListItemEditor

---@class PropertyComposer.StringListEditor: PropertyComposer.ListEditor
---@field item_editor PropertyComposer.TextEditor|PropertyComposer.PathEditor

---@class PropertyComposer.ColorListEditor: PropertyComposer.ListEditor
---@field item_editor PropertyComposer.TextEditor|PropertyComposer.ColorPickerEditor

---@class PropertyComposer.NumericListEditor: PropertyComposer.ListEditor
---@field item_editor PropertyComposer.TextEditor|PropertyComposer.SliderEditor

---@class PropertyComposer.BooleanListEditor: PropertyComposer.ListEditor
---@field item_editor PropertyComposer.TextEditor|PropertyComposer.ToggleEditor


-- ------------------------------------------------------------
-- Editor union
-- ------------------------------------------------------------

---@alias PropertyComposer.Editor
---| PropertyComposer.TextEditor
---| PropertyComposer.PathEditor
---| PropertyComposer.SingleSelectEditor
---| PropertyComposer.MultiSelectEditor
---| PropertyComposer.ToggleEditor
---| PropertyComposer.SliderEditor
---| PropertyComposer.ColorPickerEditor
---| PropertyComposer.ListEditor
