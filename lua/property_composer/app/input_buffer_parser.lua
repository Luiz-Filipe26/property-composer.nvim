local ASSIGNMENT_OPERATOR = "="
local NON_WHITESPACE_PATTERN = "%S"
local PROPERTY_NAME_PATTERN = "^%s*([^%s]+)%s*$"
local DOCUMENT_LINE_PATTERN = "([^\n]*)\n"
local UNQUOTED_SCALAR_PATTERN = "^[^%s,%[%]]+"
local DECIMAL_NUMBER_PATTERN = "^[+-]?[0-9]+%.?[0-9]*$"

local ESCAPED_CHARACTERS = {
    ["\\"] = "\\",
    ['"'] = '"',
    ["'"] = "'",
    n = "\n",
    r = "\r",
    t = "\t",
}

---@class PropertyInputLineError
---@field message string
---@field value_text? string Text after the assignment operator, including unfinished values.

---Identifiable properties present in the document, even if their values are invalid.
---@alias DeclaredDocumentProperties table<PropertyComposer.ElementId, true>

---@class PropertyInputDocumentLine
---@field line integer One-based line number.
---@field property_id? PropertyComposer.ElementId
---@field value? PropertyComposer.Value Present for a valid declaration.
---@field error? PropertyInputLineError Present for an invalid declaration.

local M, P

---@class PropertyInputBufferParser
M = {
    ---Return the first byte column after the assignment operator, even without a value.
    ---@param line_text string
    ---@return integer? column Zero-based byte offset, or nil without an assignment.
    get_value_assignment_column = function(line_text)
        local _, operator_end = line_text:find(ASSIGNMENT_OPERATOR, 1, true)
        return operator_end
    end,

    ---Read one line of the property document. Blank lines return no declaration.
    ---An incomplete declaration retains its name and any value text in the error.
    ---@param line_text string
    ---@return PropertyComposer.ElementId? property_id
    ---@return PropertyComposer.Value? value
    ---@return PropertyInputLineError? issue
    parse_line = function(line_text)
        if not line_text:find(NON_WHITESPACE_PATTERN) then
            return nil, nil, nil
        end

        local assignment_position = M.get_value_assignment_column(line_text)
        local property_text = assignment_position and line_text:sub(1, assignment_position - 1) or line_text
        local property_id = property_text:match(PROPERTY_NAME_PATTERN)
        if not property_id then
            return nil, nil, { message = "Expected a property name before '='" }
        end
        if not assignment_position then
            return property_id, nil, { message = "Expected '=' after the property name" }
        end

        local value_text = line_text:sub(assignment_position + 1)
        local value, issue = M.parse_value(value_text)
        if issue then
            return property_id, nil, { message = issue, value_text = value_text }
        end

        return property_id, value, nil
    end,

    ---Parse a complete value literal, allowing surrounding whitespace.
    ---@param value_text string
    ---@return PropertyComposer.Value? value
    ---@return string? issue
    parse_value = function(value_text)
        local value_start = value_text:find(NON_WHITESPACE_PATTERN)
        if not value_start then
            return nil, "Expected a property value"
        end

        local value, next_position, issue = P.read_property_value(value_text, value_start)
        if next_position and value_text:find(NON_WHITESPACE_PATTERN, next_position) then
            return nil, "Unexpected text after the property value"
        end

        return value, issue
    end,

    ---Return one result per nonblank line, preserving line numbers and continuing after errors.
    ---The value map keeps the first valid declaration of each property.
    ---@param document_text string
    ---@return PropertyInputDocumentLine[] results
    ---@return PropertyComposer.Values values
    ---@return DeclaredDocumentProperties declared_properties
    parse_document = function(document_text)
        local results = {}
        local values = {}
        local declared_properties = {}
        local line_number = 0

        for line_text in (document_text .. "\n"):gmatch(DOCUMENT_LINE_PATTERN) do
            line_number = line_number + 1
            local property_id, value, issue = M.parse_line(line_text)
            if property_id or issue then
                if property_id then
                    declared_properties[property_id] = true
                    if not issue then
                        if values[property_id] ~= nil then
                            issue = { message = "Duplicate property: " .. property_id }
                            value = nil
                        else
                            values[property_id] = value
                        end
                    end
                end
                results[#results + 1] = {
                    line = line_number,
                    property_id = property_id,
                    value = value,
                    error = issue,
                }
            end
        end

        return results, values, declared_properties
    end,

    ---Return every recognized property name in document order, including repeats.
    ---@param document_text string
    ---@return PropertyComposer.ElementId[] property_ids
    parse_properties = function(document_text)
        local property_ids = {}
        local results = M.parse_document(document_text)
        for _, result in ipairs(results) do
            if result.property_id then
                property_ids[#property_ids + 1] = result.property_id
            end
        end

        return property_ids
    end,
}

---@class PropertyInputBufferParserPrivate
P = {
    ---@param value_text string
    ---@param position integer
    ---@return PropertyComposer.Value? value
    ---@return integer? next_position
    ---@return string? issue
    read_property_value = function(value_text, position)
        if value_text:sub(position, position) == "[" then
            return P.read_scalar_list(value_text, position)
        end
        return P.read_scalar_literal(value_text, position)
    end,

    ---@param value_text string
    ---@param opening_position integer
    ---@return PropertyComposer.Scalar[]? items
    ---@return integer? next_position
    ---@return string? issue
    read_scalar_list = function(value_text, opening_position)
        local items = {}
        local item_position = value_text:find(NON_WHITESPACE_PATTERN, opening_position + 1)
        if item_position and value_text:sub(item_position, item_position) == "]" then
            return items, item_position + 1, nil
        end

        while item_position do
            local item, next_position, issue = P.read_scalar_literal(value_text, item_position)
            if item == nil or next_position == nil then
                return nil, nil, issue
            end
            items[#items + 1] = item

            local separator_position = value_text:find(NON_WHITESPACE_PATTERN, next_position)
            if not separator_position then
                return nil, nil, "Expected ']' to close the list"
            end
            local separator = value_text:sub(separator_position, separator_position)
            if separator == "]" then
                return items, separator_position + 1, nil
            end
            if separator ~= "," then
                return nil, nil, "Expected ',' or ']' after the list item"
            end
            item_position = value_text:find(NON_WHITESPACE_PATTERN, separator_position + 1)
        end

        return nil, nil, "Expected a list item or closing ']'"
    end,

    ---@param value_text string
    ---@param position integer
    ---@return PropertyComposer.Scalar? value
    ---@return integer? next_position
    ---@return string? issue
    read_scalar_literal = function(value_text, position)
        local first_character = value_text:sub(position, position)
        if first_character == '"' or first_character == "'" then
            return P.read_quoted_string(value_text, position, first_character)
        end

        local literal = value_text:match(UNQUOTED_SCALAR_PATTERN, position)
        if not literal then
            return nil, nil, "Expected a string, number or boolean"
        end
        local boolean_text = literal:lower()
        if boolean_text == "true" or boolean_text == "false" then
            return boolean_text == "true", position + #literal, nil
        end
        if literal:match(DECIMAL_NUMBER_PATTERN) then
            local number = tonumber(literal)
            if number == nil or number == math.huge or number == -math.huge then
                return nil, nil, "Decimal number is out of range"
            end
            return number, position + #literal, nil
        end

        return nil, nil, "Expected a quoted string, decimal number or boolean"
    end,

    ---@param value_text string
    ---@param opening_position integer
    ---@param delimiter string
    ---@return string? value
    ---@return integer? next_position
    ---@return string? issue
    read_quoted_string = function(value_text, opening_position, delimiter)
        local chunks = {}
        local position = opening_position + 1

        while position <= #value_text do
            local character = value_text:sub(position, position)
            if character == delimiter then
                return table.concat(chunks), position + 1, nil
            end
            if character == "\\" then
                local escaped_character = value_text:sub(position + 1, position + 1)
                if escaped_character == "" then
                    return nil, nil, "Unfinished string escape"
                end
                local decoded_character = ESCAPED_CHARACTERS[escaped_character]
                if decoded_character == nil then
                    return nil, nil, "Unknown string escape: \\" .. escaped_character
                end
                character = decoded_character
                position = position + 1
            end
            chunks[#chunks + 1] = character
            position = position + 1
        end

        return nil, nil, "Expected closing " .. delimiter .. " for the string"
    end,
}

return M
