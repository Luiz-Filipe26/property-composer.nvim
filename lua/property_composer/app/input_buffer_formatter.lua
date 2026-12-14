local ASSIGNMENT = " = "
local STRING_ESCAPE_PATTERN = '[\\"\n\r\t]'
local SCIENTIFIC_NUMBER_PATTERN = "^(-?)(%d+)%.?(%d*)e([+-]?%d+)$"

local STRING_ESCAPES = {
    ["\\"] = "\\\\",
    ['"'] = '\\"',
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local M, P

---@class PropertyInputBufferFormatter
M = {
    ---Format a property value as a document literal.
    ---@param value PropertyComposer.Value
    ---@return string
    format_value = function(value)
        return P.format_property_value(value)
    end,

    ---Format a declaration. A nil value leaves the assignment incomplete.
    ---@param property_id PropertyComposer.ElementId
    ---@param value PropertyComposer.Value?
    ---@return string line
    ---@return integer value_start_column Zero-based byte column after the assignment.
    format_declaration = function(property_id, value)
        local assignment = property_id .. ASSIGNMENT
        if value == nil then
            return assignment, #assignment
        end

        return assignment .. P.format_property_value(value), #assignment
    end,
}

---@class PropertyInputBufferFormatterPrivate
P = {
    ---@param value PropertyComposer.Value
    ---@return string
    format_property_value = function(value)
        if type(value) ~= "table" then
            return P.format_scalar_literal(value)
        end

        local literals = {}
        for index, item in ipairs(value) do
            literals[index] = P.format_scalar_literal(item)
        end
        return "[" .. table.concat(literals, ", ") .. "]"
    end,

    ---@param value PropertyComposer.Scalar
    ---@return string
    format_scalar_literal = function(value)
        if type(value) == "string" then
            return '"' .. value:gsub(STRING_ESCAPE_PATTERN, STRING_ESCAPES) .. '"'
        end
        if type(value) == "boolean" then
            return tostring(value)
        end
        return P.format_decimal_literal(value)
    end,

    ---@param value number
    ---@return string
    format_decimal_literal = function(value)
        assert(value > -math.huge and value < math.huge, "A decimal literal requires a finite number")

        local literal = tostring(value)
        if tonumber(literal) ~= value then
            literal = string.format("%.17g", value)
        end

        -- The parser accepts plain decimal notation, including for very small or large numbers.
        local sign, integer_digits, fractional_digits, exponent = literal:match(SCIENTIFIC_NUMBER_PATTERN)
        if not sign then
            return literal
        end

        local digits = integer_digits .. fractional_digits
        local decimal_position = #integer_digits + tonumber(exponent)
        if decimal_position <= 0 then
            return sign .. "0." .. string.rep("0", -decimal_position) .. digits
        end
        if decimal_position >= #digits then
            return sign .. digits .. string.rep("0", decimal_position - #digits)
        end
        return sign .. digits:sub(1, decimal_position) .. "." .. digits:sub(decimal_position + 1)
    end,
}

return M
