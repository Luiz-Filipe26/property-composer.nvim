local property_catalog_resolver = require("property_composer.app.property_catalog_resolver")

---@class PropertyValidationIssue
---@field property_id PropertyComposer.ElementId
---@field line? integer One-based declaration line. Absent for a missing required property.
---@field message string

local M, P

---@class PropertyComposerValidator
M = {
    ---Validate parsed declarations against the catalog using one document snapshot.
    ---Syntax errors belong to the parser. A recognizable incomplete declaration is present.
    ---@param declarations PropertyInputDocumentLine[]
    ---@param elements PropertyComposer.Elements
    ---@param context PropertyComposer.Context
    ---@param check_required_properties boolean
    ---@return PropertyValidationIssue[]
    validate = function(declarations, elements, context, check_required_properties)
        local issues = {}
        local declared = {}
        for _, declaration in ipairs(declarations) do
            local property_id = declaration.property_id
            if property_id then
                declared[property_id] = true
                if not declaration.error then
                    local message = P.validate_declaration(elements[property_id], declaration.value, context)
                    if message then
                        issues[#issues + 1] = { property_id = property_id, line = declaration.line, message = message }
                    end
                end
            end
        end

        if check_required_properties then
            P.append_missing_required(issues, elements, declared, context)
        end
        return issues
    end,
}

---@class PropertyComposerValidatorPrivate
P = {
    ---@param property PropertyComposer.Element?
    ---@param value PropertyComposer.Value?
    ---@param context PropertyComposer.Context
    ---@return string?
    validate_declaration = function(property, value, context)
        if not property then
            return "Unknown property"
        end
        if not P.is_available(property, context) then
            return "Property is unavailable in this context"
        end

        assert(value ~= nil, "A parsed declaration without a syntax error must have a value")
        local problem = P.validate_value(property, value, context)
        if problem then
            return problem
        end
        if property.validate then
            local ok, accepted, message = pcall(property.validate, value, context)
            if not ok then
                return "Custom validator failed: " .. tostring(accepted)
            end
            if not accepted then
                return message or "Invalid value"
            end
        end
    end,

    ---@param issues PropertyValidationIssue[]
    ---@param elements PropertyComposer.Elements
    ---@param declared DeclaredDocumentProperties
    ---@param context PropertyComposer.Context
    append_missing_required = function(issues, elements, declared, context)
        local missing = {}
        for property_id, property in pairs(elements) do
            if not declared[property_id] and property.required and P.is_available(property, context) then
                local required = property.required
                if type(required) == "function" then
                    local ok, result = pcall(required, context)
                    required = ok and result
                end
                if required then
                    missing[#missing + 1] = property_id
                end
            end
        end
        table.sort(missing)
        for _, property_id in ipairs(missing) do
            issues[#issues + 1] = { property_id = property_id, message = "Required property is missing" }
        end
    end,

    ---@param property PropertyComposer.Element
    ---@param context PropertyComposer.Context
    ---@return boolean
    is_available = function(property, context)
        if not property.available then
            return true
        end
        local ok, available = pcall(property.available, context)
        return ok and available
    end,

    ---@param property PropertyComposer.Element
    ---@param value PropertyComposer.Value
    ---@param context PropertyComposer.Context
    ---@return string?
    validate_value = function(property, value, context)
        if property.type == "enum" then
            if type(value) == "table" then
                return "Expected an option value"
            end
            local _, options_by_value, issue = property_catalog_resolver.resolve_options(property.options, context)
            return issue or P.validate_option(value, options_by_value)
        elseif property.type == "set" or property.type == "list" then
            ---@cast property PropertyComposer.SetElement|PropertyComposer.ListElement
            return P.validate_collection(property, value, context)
        elseif property.type == "color" then
            return P.validate_color(value, property.format, property.alpha)
        end

        local kind = property.type
        ---@cast kind PropertyComposer.BasicScalarType
        local issue = P.validate_basic_scalar_type(kind, value)
        if issue then
            return issue
        end
        if property.type == "string" and type(value) == "string" then
            local constraints = property.constraints or {}
            local length = vim.str_utfindex(value, "utf-32")
            return P.validate_range(length, constraints.min_length, constraints.max_length, "Length")
                or P.validate_pattern(value, constraints.pattern)
        elseif (property.type == "number" or property.type == "integer") and type(value) == "number" then
            local constraints = property.constraints or {}
            return P.validate_range(value, constraints.min, constraints.max, "Value")
        end
    end,

    ---@param property PropertyComposer.SetElement|PropertyComposer.ListElement
    ---@param value PropertyComposer.Value
    ---@param context PropertyComposer.Context
    ---@return string?
    validate_collection = function(property, value, context)
        if type(value) ~= "table" or not vim.islist(value) then
            return "Expected a bracketed list"
        end
        local constraints = property.constraints or {}
        local issue = P.validate_range(#value, constraints.min_items, constraints.max_items, "Item count")
        if issue then
            return issue
        end
        if property.type == "set" then
            local _, options_by_value, option_issue = property_catalog_resolver.resolve_options(property.options, context)
            if option_issue then
                return option_issue
            end
            local seen = {}
            for index, item in ipairs(value) do
                if seen[item] then
                    return ("Item %d: Duplicate set value"):format(index)
                end
                seen[item] = true
                local item_issue = P.validate_option(item, options_by_value)
                if item_issue then
                    return ("Item %d: %s"):format(index, item_issue)
                end
            end
            return
        end

        for index, item in ipairs(value) do
            local item_issue
            if property.item_type == "color" then
                ---@cast property PropertyComposer.ColorListElement
                item_issue = P.validate_color(item, property.format, property.alpha)
            else
                local item_type = property.item_type
                ---@cast item_type PropertyComposer.BasicScalarType
                item_issue = P.validate_basic_scalar_type(item_type, item)
            end
            if item_issue then
                return ("Item %d: %s"):format(index, item_issue)
            end
        end
    end,

    ---@param value PropertyComposer.Scalar
    ---@param options table<PropertyComposer.Scalar, PropertyComposer.Option>
    ---@return string?
    validate_option = function(value, options)
        local option = options[value]
        if not option then
            return "Value is not an available option"
        end
        if option.enabled == false then
            return option.disabled_reason or "Option is unavailable"
        end
    end,

    ---@param kind PropertyComposer.BasicScalarType
    ---@param value PropertyComposer.Value
    ---@return string?
    validate_basic_scalar_type = function(kind, value)
        if kind == "integer" then
            if type(value) ~= "number" or value % 1 ~= 0 then
                return "Expected integer"
            end
        elseif type(value) ~= kind then
            return "Expected " .. kind
        end
    end,

    ---@param quantity number
    ---@param minimum number?
    ---@param maximum number?
    ---@param subject string
    ---@return string?
    validate_range = function(quantity, minimum, maximum, subject)
        if minimum and maximum and minimum > maximum then
            return subject .. " has an invalid range: minimum exceeds maximum"
        end
        if minimum and quantity < minimum then
            return subject .. " must be at least " .. minimum
        end
        if maximum and quantity > maximum then
            return subject .. " must be at most " .. maximum
        end
    end,

    ---@param value string
    ---@param pattern? string
    ---@return string?
    validate_pattern = function(value, pattern)
        if pattern and not value:find(pattern) then
            return "Value does not match the required pattern"
        end
    end,

    ---@param value PropertyComposer.Value
    ---@param format PropertyComposer.ColorFormat
    ---@param alpha? boolean
    ---@return string?
    validate_color = function(value, format, alpha)
        local digits = alpha and 8 or 6
        if type(value) ~= "string" or #value ~= digits + 1 or not value:match("^#%x+$") then
            return ("Expected a %s color with %d digits"):format(format, digits)
        end
    end,
}

return M
