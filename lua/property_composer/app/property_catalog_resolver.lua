local parser = require("property_composer.app.input_buffer_parser")
local utils = require("property_composer.support.utils")

local ALL_COLLECTION_ID = "all"
local ALL_COLLECTION_HINT = "a"

---@class PropertyCatalogEntry
---@field id PropertyComposer.ElementId
---@field element PropertyComposer.Element

---@class ResolvedPropertyCatalog
---@field elements PropertyComposer.Elements
---@field collections_by_id table<PropertyComposer.CollectionId, PropertyComposer.Collection>
---@field visible_collections PropertyComposer.Collection[]

---@type ResolvedPropertyCatalog?
local active_catalog

local M, P

---@class PropertyCatalogResolver
M = {
    ---Replace the catalog for the active Property Composer.
    ---@param definition PropertyComposer.ComposerDefinition
    setup_definitions = function(definition)
        active_catalog = P.build_catalog(definition)
    end,

    ---Return the displayed collections in selector order, starting with All.
    ---Treat the returned collections as read-only.
    ---@return PropertyComposer.Collection[]
    get_collections = function()
        return P.get_active_catalog().visible_collections
    end,

    ---@param collection_id PropertyComposer.CollectionId
    ---@return boolean
    is_auto_suggestion_enabled = function(collection_id)
        local catalog = P.get_active_catalog()
        return P.get_collection(catalog.collections_by_id, collection_id).auto_suggestion == true
    end,

    ---Return the active property definitions. Treat the registry as read-only.
    ---@return PropertyComposer.Elements
    get_elements = function()
        return P.get_active_catalog().elements
    end,

    ---@param property_id PropertyComposer.ElementId
    ---@return PropertyComposer.Element?
    get_property = function(property_id)
        return P.get_active_catalog().elements[property_id]
    end,

    ---Return collection members in their declared order, regardless of document state.
    ---@param collection_id PropertyComposer.CollectionId
    ---@return PropertyCatalogEntry[]
    get_properties_by_collection = function(collection_id)
        local catalog = P.get_active_catalog()
        local collection = P.get_collection(catalog.collections_by_id, collection_id)
        local properties = {}

        for _, property_id in ipairs(collection.items) do
            properties[#properties + 1] = { id = property_id, element = catalog.elements[property_id] }
        end

        return properties
    end,

    ---Suggest available properties by name prefix, optionally excluding declarations.
    ---@param collection_id PropertyComposer.CollectionId
    ---@param filter_text string
    ---@param context PropertyComposer.Context
    ---@param excluded_properties? DeclaredDocumentProperties
    ---@return PropertyCatalogEntry[]
    get_property_suggestions = function(collection_id, filter_text, context, excluded_properties)
        local name_prefix = filter_text:lower()
        local suggestions = {}

        for _, property in ipairs(M.get_properties_by_collection(collection_id)) do
            if P.should_suggest_property(property, name_prefix, context, excluded_properties) then
                suggestions[#suggestions + 1] = property
            end
        end

        return suggestions
    end,

    ---Resolve options in declaration order and index them by value. Treat the returned options as read-only.
    ---A failing callback yields an empty option list. An invalid list also reports the reason.
    ---@param options PropertyComposer.Options
    ---@param context PropertyComposer.Context
    ---@return PropertyComposer.Option[] options
    ---@return table<PropertyComposer.Scalar, PropertyComposer.Option> by_value
    ---@return string? issue
    resolve_options = function(options, context)
        if type(options) == "function" then
            local ok, result = pcall(options, context)
            if not ok then
                return {}, {}
            end
            options = result
        end
        if not vim.islist(options) then
            return {}, {}, "Options must be a dense list"
        end
        local by_value = {}
        for _, option in ipairs(options) do
            if by_value[option.value] then
                return {}, {}, "Duplicate option value: " .. tostring(option.value)
            end
            by_value[option.value] = option
        end
        return options, by_value
    end,
}

---@class PropertyCatalogResolverPrivate
P = {
    ---@param definition PropertyComposer.ComposerDefinition
    ---@return ResolvedPropertyCatalog
    build_catalog = function(definition)
        local declared_collections = utils.normalize_sequence(definition.collections)
        local visible_collection_ids = utils.normalize_sequence(definition.selector.collections)

        local all_collection = P.create_all_collection(definition.elements)
        local collections_by_id = { [ALL_COLLECTION_ID] = all_collection }
        local collection_ids_by_hint = { [ALL_COLLECTION_HINT] = ALL_COLLECTION_ID }

        for _, declared_collection in ipairs(declared_collections) do
            assert(not collections_by_id[declared_collection.id], "Duplicate collection ID: " .. declared_collection.id)

            local collection = {
                id = declared_collection.id,
                label = declared_collection.label,
                description = declared_collection.description,
                hint = declared_collection.hint and declared_collection.hint:lower() or nil,
                auto_suggestion = declared_collection.auto_suggestion,
                items = utils.normalize_sequence(declared_collection.items),
            }

            if collection.hint then
                assert(vim.fn.strchars(collection.hint) == 1,
                    ("Hint for collection '%s' must be exactly one Unicode character"):format(collection.id))
                local existing_id = collection_ids_by_hint[collection.hint]
                if existing_id then
                    error(("Collection hint '%s' is shared by '%s' and '%s'")
                        :format(collection.hint, existing_id, collection.id))
                end
                collection_ids_by_hint[collection.hint] = collection.id
            end

            for _, property_id in ipairs(collection.items) do
                assert(definition.elements[property_id],
                    ("Collection '%s' references unknown property '%s'"):format(collection.id, property_id))
            end

            collections_by_id[collection.id] = collection
        end

        local visible_collections = { all_collection }
        for _, collection_id in ipairs(visible_collection_ids) do
            visible_collections[#visible_collections + 1] = P.get_collection(collections_by_id, collection_id)
        end

        return {
            elements = definition.elements,
            collections_by_id = collections_by_id,
            visible_collections = visible_collections,
        }
    end,

    ---@return ResolvedPropertyCatalog
    get_active_catalog = function()
        return assert(active_catalog, "Property catalog has not been initialized")
    end,

    ---@param collections_by_id table<PropertyComposer.CollectionId, PropertyComposer.Collection>
    ---@param collection_id PropertyComposer.CollectionId
    ---@return PropertyComposer.Collection
    get_collection = function(collections_by_id, collection_id)
        return assert(collections_by_id[collection_id], "Unknown collection: " .. collection_id)
    end,

    ---@param elements PropertyComposer.Elements
    ---@return PropertyComposer.Collection
    create_all_collection = function(elements)
        local property_ids = {}
        for property_id in pairs(elements) do
            assert(parser.is_valid_property_id(property_id),
                ("Invalid property ID %q: expected a nonempty name without whitespace or '='"):format(property_id))
            property_ids[#property_ids + 1] = property_id
        end
        table.sort(property_ids)

        return { id = ALL_COLLECTION_ID, label = "All", hint = ALL_COLLECTION_HINT, items = property_ids }
    end,

    ---@param property PropertyCatalogEntry
    ---@param name_prefix string Already lowercased.
    ---@param context PropertyComposer.Context
    ---@param excluded_properties? DeclaredDocumentProperties
    ---@return boolean
    should_suggest_property = function(property, name_prefix, context, excluded_properties)
        if (excluded_properties and excluded_properties[property.id])
            or property.id:lower():sub(1, #name_prefix) ~= name_prefix
        then
            return false
        end

        local is_available = property.element.available
        if not is_available then
            return true
        end
        local ok, available = pcall(is_available, context)
        return ok and available
    end,


}

return M
