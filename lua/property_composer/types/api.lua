---@meta

-- Single public entry point: require("property_composer").
-- All other modules, actions and UI lifecycle operations are internal.

---@class PropertyComposer.API
---@field setup fun(config: PropertyComposer.Config) Requires no active composition.
---@field open_property_composer fun(request: PropertyComposer.ComposerRequest)
---@field close_property_composer fun() Cancel the active composition, if any.

---@class PropertyComposer.Config
---@field keymaps? PropertyComposer.Keymaps

---The consumer supplies existing values when editing a previously
---created configuration.
---
---The consumer remains responsible for loading, persistence,
---preview, execution and any other external effects.
---@class PropertyComposer.ComposerRequest
---@field definition PropertyComposer.ComposerDefinition
---@field initial_values? PropertyComposer.Values
---@field environment? PropertyComposer.Environment
---@field on_confirm fun(values: PropertyComposer.Values) Valid, explicitly declared values.
---@field on_cancel? fun()

---Environmental information supplied by the consumer.
---@class PropertyComposer.Environment
---@field cwd string
---@field [string] any

---@alias PropertyComposer.Values table<PropertyComposer.ElementId, PropertyComposer.Value>
