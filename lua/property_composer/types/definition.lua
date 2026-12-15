---@meta

---@class PropertyComposer.ComposerDefinition
---@field title string
---@field elements PropertyComposer.Elements
---@field collections PropertyComposer.Collection[]
---@field selector PropertyComposer.ComposerSelectorConfig

---Determines which declared collections are exposed by the
---composer's contextual property selector.
---@class PropertyComposer.ComposerSelectorConfig
---@field collections PropertyComposer.CollectionId[] Declared collections to expose; All is added automatically.
---@field initial_collection? PropertyComposer.CollectionId

---Groups existing elements by ID and preserves their declared order.
---An element may belong to multiple collections.
---@class PropertyComposer.Collection
---@field id PropertyComposer.CollectionId
---@field label string
---@field description? string
---@field hint? PropertyComposer.Hint Stable shortcut for this collection.
---@field auto_suggestion? boolean Open suggestions on blank lines while this collection is active. Defaults to false.
---@field items PropertyComposer.ElementId[]

---A snapshot of a document in progress. Entries can be absent or semantically invalid.
---Callbacks must handle these intermediate states and treat all arguments as read-only.
---They run synchronously and must return promptly to keep the editor responsive.
---@class PropertyComposer.Context
---@field document_property_values PropertyComposer.Values Syntactically valid values, before domain validation.
---@field environment PropertyComposer.Environment

---A nonempty document property name without whitespace (Lua's %s) or '='.
---@alias PropertyComposer.ElementId string
---@alias PropertyComposer.CollectionId string

---A single Unicode character used to select a collection.
---@alias PropertyComposer.Hint string

---@alias PropertyComposer.Scalar string|number|boolean

---Scalar kinds whose base validation needs only the Lua type or an integer check.
---@alias PropertyComposer.BasicScalarType
---| "string"
---| "number"
---| "integer"
---| "boolean"

---@alias PropertyComposer.ScalarType PropertyComposer.BasicScalarType|"color"

---@alias PropertyComposer.Value
---| PropertyComposer.Scalar
---| PropertyComposer.Scalar[]

---@alias PropertyComposer.ElementType
---| "string"
---| "color"
---| "number"
---| "integer"
---| "boolean"
---| "enum"
---| "set"
---| "list"

---An individual option for an enumeration or a set.
---@class PropertyComposer.Option
---@field value PropertyComposer.Scalar
---@field label string
---@field description? string
---@field enabled? boolean Defaults to true.
---@field disabled_reason? string

---Options can be declared statically or computed dynamically.
---@alias PropertyComposer.Options
---| PropertyComposer.Option[]
---| fun(context: PropertyComposer.Context): PropertyComposer.Option[]

---Suggestions are advisory and do not restrict valid values.
---@alias PropertyComposer.Suggestions
---| PropertyComposer.Scalar[]
---| fun(context: PropertyComposer.Context): PropertyComposer.Scalar[]

---Semantic restrictions on a numeric value.
---@class PropertyComposer.NumericConstraints
---@field min? number
---@field max? number

---Semantic restrictions on a string value.
---@class PropertyComposer.StringConstraints
---@field min_length? integer
---@field max_length? integer
---@field pattern? string Lua pattern.

---Restrictions on the number of items in a collection value.
---@class PropertyComposer.CollectionConstraints
---@field min_items? integer
---@field max_items? integer

-- Elements are independent entities.
--
-- An element does not know:
--   - Which collections reference it.
--   - Which composer uses it.
--   - Its position in a guided composition.
--   - How its resulting value will be consumed.
--
-- Its identity is the key in the element registry.


-- ------------------------------------------------------------
-- Common element definition
-- ------------------------------------------------------------

---@class PropertyComposer.ElementBase<T>
---@field label string
---@field description? string
---@field required? boolean|fun(context: PropertyComposer.Context): boolean
---@field default? T|fun(context: PropertyComposer.Context): T|nil Initial value on insertion; never fills an absent property in the result.
---@field available? fun(context: PropertyComposer.Context): boolean
---@field validate? fun(value: T, context: PropertyComposer.Context): boolean, string|nil
---Callback errors use conservative fallbacks: false for availability and
---required status, nil for defaults, and empty lists for options and suggestions.
---A custom validation error rejects the value and is displayed as a diagnostic.


-- ------------------------------------------------------------
-- String element
-- ------------------------------------------------------------

---@class PropertyComposer.StringElement: PropertyComposer.ElementBase<string>
---@field type "string"
---@field constraints? PropertyComposer.StringConstraints
---@field suggestions? PropertyComposer.Suggestions
---@field editor? PropertyComposer.TextEditor|PropertyComposer.PathEditor


---@alias PropertyComposer.ColorFormat "hex"

---A color is represented by a string in Lua and by a quoted string in the document.
---@class PropertyComposer.ColorElement: PropertyComposer.ElementBase<string>
---@field type "color"
---@field format PropertyComposer.ColorFormat
---@field alpha? boolean True requires eight hex digits. Otherwise six are required.
---@field editor? PropertyComposer.TextEditor|PropertyComposer.ColorPickerEditor


-- ------------------------------------------------------------
-- Numeric element
-- ------------------------------------------------------------

---@class PropertyComposer.NumberElement: PropertyComposer.ElementBase<number>
---@field type "number"
---@field constraints? PropertyComposer.NumericConstraints
---@field suggestions? PropertyComposer.Suggestions
---@field editor? PropertyComposer.TextEditor|PropertyComposer.SliderEditor


-- ------------------------------------------------------------
-- Integer element
-- ------------------------------------------------------------

---@class PropertyComposer.IntegerElement: PropertyComposer.ElementBase<integer>
---@field type "integer"
---@field constraints? PropertyComposer.NumericConstraints
---@field suggestions? PropertyComposer.Suggestions
---@field editor? PropertyComposer.TextEditor|PropertyComposer.SliderEditor


-- ------------------------------------------------------------
-- Boolean element
-- ------------------------------------------------------------

---@class PropertyComposer.BooleanElement: PropertyComposer.ElementBase<boolean>
---@field type "boolean"
---@field editor? PropertyComposer.ToggleEditor|PropertyComposer.SingleSelectEditor


-- ------------------------------------------------------------
-- Enumeration element
-- ------------------------------------------------------------

---Represents a single value chosen from a closed set of options.
---@class PropertyComposer.EnumElement: PropertyComposer.ElementBase<PropertyComposer.Scalar>
---@field type "enum"
---@field options PropertyComposer.Options
---@field editor? PropertyComposer.SingleSelectEditor


-- ------------------------------------------------------------
-- Set element
-- ------------------------------------------------------------

---Represents a selection of unique values from available options.
---Unlike a list, ordering is not semantically significant.
---@class PropertyComposer.SetElement: PropertyComposer.ElementBase<PropertyComposer.Scalar[]>
---@field type "set"
---@field options PropertyComposer.Options
---@field constraints? PropertyComposer.CollectionConstraints
---@field editor? PropertyComposer.MultiSelectEditor


-- ------------------------------------------------------------
-- List element
-- ------------------------------------------------------------

---Represents an ordered sequence of independently supplied values.
---Repeated values may be permitted.
---@class PropertyComposer.ListElementBase<T>: PropertyComposer.ElementBase<T[]>
---@field type "list"
---@field suggestions? T[]|fun(context: PropertyComposer.Context): T[] Advisory item values for the List Editor, resolved when the editor opens.
---@field constraints? PropertyComposer.CollectionConstraints

---@class PropertyComposer.StringListElement: PropertyComposer.ListElementBase<string>
---@field item_type "string"
---@field editor? PropertyComposer.StringListEditor

---@class PropertyComposer.ColorListElement: PropertyComposer.ListElementBase<string>
---@field item_type "color"
---@field format PropertyComposer.ColorFormat Applies to every item.
---@field alpha? boolean True requires eight hex digits per item. Otherwise six are required.
---@field editor? PropertyComposer.ColorListEditor

---@class PropertyComposer.NumberListElement: PropertyComposer.ListElementBase<number>
---@field item_type "number"
---@field editor? PropertyComposer.NumericListEditor

---@class PropertyComposer.IntegerListElement: PropertyComposer.ListElementBase<integer>
---@field item_type "integer"
---@field editor? PropertyComposer.NumericListEditor

---@class PropertyComposer.BooleanListElement: PropertyComposer.ListElementBase<boolean>
---@field item_type "boolean"
---@field editor? PropertyComposer.BooleanListEditor

---@alias PropertyComposer.ListElement
---| PropertyComposer.StringListElement
---| PropertyComposer.ColorListElement
---| PropertyComposer.NumberListElement
---| PropertyComposer.IntegerListElement
---| PropertyComposer.BooleanListElement


-- ------------------------------------------------------------
-- Element union and registry
-- ------------------------------------------------------------

---@alias PropertyComposer.Element
---| PropertyComposer.StringElement
---| PropertyComposer.ColorElement
---| PropertyComposer.NumberElement
---| PropertyComposer.IntegerElement
---| PropertyComposer.BooleanElement
---| PropertyComposer.EnumElement
---| PropertyComposer.SetElement
---| PropertyComposer.ListElement

---@alias PropertyComposer.Elements table<PropertyComposer.ElementId, PropertyComposer.Element>
