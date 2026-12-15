local ELLIPSIS = "…"

---@class PositionedText
---@field text string
---@field start_column integer Zero-based byte offset in the output line.
---@field end_column integer Exclusive zero-based byte offset in the output line.

---@alias TextLayout PositionedText[][]

---@class PropertyComposerAlignedColumnsOptions
---@field column_separator string Text inserted between cells.
---@field indent string Text prefixed to each row.

local M

---@class PropertyComposerUtils
M = {
    ---Return distinct strings in the order of their first occurrence.
    ---@param strings string[]
    ---@return string[]
    unique_strings = function(strings)
        local unique, seen = {}, {}
        for _, value in ipairs(strings) do
            if not seen[value] then
                unique[#unique + 1] = value
                seen[value] = true
            end
        end
        return unique
    end,

    ---Check the Lua representation of a scalar property or list item.
    ---@param value PropertyComposer.Value?
    ---@param kind PropertyComposer.ScalarType
    ---@return boolean
    matches_scalar_type = function(value, kind)
        local lua_type = kind == "integer" and "number" or kind == "color" and "string" or kind
        return type(value) == lua_type and (kind ~= "integer" or value % 1 == 0)
    end,

    ---Limit a number to the supplied bounds. An omitted bound has no effect.
    ---@param value number
    ---@param min? number
    ---@param max? number
    ---@return number
    clamp = function(value, min, max)
        if min then value = math.max(min, value) end
        if max then value = math.min(max, value) end
        return value
    end,

    ---Generate a random 128-bit identifier as 32 hexadecimal digits.
    ---@return string
    generate_random_id = function()
        local bytes, err = vim.uv.random(16)
        assert(bytes, err)
        return (bytes:gsub(".", function(byte)
            return ("%02x"):format(byte:byte())
        end))
    end,

    ---Schedule a callback at most once while it is pending.
    ---@param callback fun()
    ---@return fun()
    coalesce_scheduled = function(callback)
        local pending = false
        return function()
            if pending then
                return
            end
            pending = true
            vim.schedule(function()
                pending = false
                callback()
            end)
        end
    end,

    ---Copy a sequence into a dense table, preserving numeric index order.
    ---@generic T
    ---@param sequence table<integer, T>
    ---@return T[]
    normalize_sequence = function(sequence)
        local indexed_values = {}

        for index, value in pairs(sequence) do
            indexed_values[#indexed_values + 1] = { index = index, value = value }
        end

        table.sort(indexed_values, function(left, right)
            return left.index < right.index
        end)

        local normalized = {}
        for _, entry in ipairs(indexed_values) do
            normalized[#normalized + 1] = entry.value
        end

        return normalized
    end,

    ---Replace all control characters with spaces.
    ---@param text string
    ---@return string
    to_single_line = function(text)
        local line = text:gsub("%c", " ")
        return line
    end,

    ---Report whether a line is empty or contains only whitespace.
    ---@param text string
    ---@return boolean
    is_blank_line = function(text)
        return not text:find("%S")
    end,

    ---Fit text and an optional preserved prefix in a single line.
    ---Return the full line if it fits, or nil if the prefix and ellipsis do not fit.
    ---@param text string
    ---@param max_width integer Width in screen cells, including the prefix.
    ---@param prefix? string
    ---@return string?
    abbreviate_text = function(text, max_width, prefix)
        prefix = prefix or ""
        local full_line = prefix .. text
        if vim.fn.strdisplaywidth(full_line) <= max_width then
            return full_line
        end
        if vim.fn.strdisplaywidth(prefix .. ELLIPSIS) > max_width then
            return nil
        end

        local low = 0
        local high = math.min(vim.fn.strchars(text, true), max_width)
        while low < high do
            local middle = math.floor((low + high + 1) / 2)
            local preview = vim.fn.strcharpart(text, 0, middle, true)
            if vim.fn.strdisplaywidth(prefix .. preview .. ELLIPSIS) <= max_width then
                low = middle
            else
                high = middle - 1
            end
        end
        return prefix .. vim.fn.strcharpart(text, 0, low, true) .. ELLIPSIS
    end,

    ---Pad on the right with a single character occupying one screen cell.
    ---@param text string
    ---@param width integer Target width in screen cells.
    ---@param fill? string Padding character. Defaults to a space.
    ---@return string
    pad_right = function(text, width, fill)
        fill = fill or " "
        assert(
            vim.str_utfindex(fill, "utf-32") == 1
                and not fill:find("%c")
                and vim.fn.strdisplaywidth(fill) == 1
                and vim.fn.strdisplaywidth(" " .. fill) == 2,
            "Padding character must occupy exactly one screen cell"
        )

        local padding_width = width - vim.fn.strdisplaywidth(text)
        if padding_width <= 0 then
            return text
        end
        return text .. string.rep(fill, padding_width)
    end,

    ---Format single-line cells using the maximum display width of each column.
    ---Leave the final cell of each row unpadded.
    ---@param rows string[][]
    ---@param options PropertyComposerAlignedColumnsOptions
    ---@return string[]
    ---@return TextLayout layout Byte ranges of the cell contents, excluding padding.
    format_aligned_columns = function(rows, options)
        local column_widths = {}
        for _, row in ipairs(rows) do
            for column, cell in ipairs(row) do
                column_widths[column] = math.max(column_widths[column] or 0, vim.fn.strdisplaywidth(cell))
            end
        end

        local lines, layout = {}, {}
        for row_index, row in ipairs(rows) do
            local cells, positions = {}, {}
            local start_column = #options.indent
            for column, cell in ipairs(row) do
                positions[column] = {
                    text = cell,
                    start_column = start_column,
                    end_column = start_column + #cell,
                }
                cells[column] = column < #row and M.pad_right(cell, column_widths[column]) or cell
                start_column = start_column + #cells[column] + #options.column_separator
            end
            lines[row_index] = options.indent .. table.concat(cells, options.column_separator)
            layout[row_index] = positions
        end
        return lines, layout
    end,

    ---Distribute single-line items across rows by display width, keeping each item intact.
    ---@param items string[]
    ---@param max_width integer Width in screen cells.
    ---@param separator string Placed between items on the same row.
    ---@return string[] lines
    ---@return TextLayout layout
    wrap_items = function(items, max_width, separator)
        local lines = {}
        local layout = {}
        local row = {}
        local row_texts = {}
        local row_width = 0
        local row_bytes = 0
        for _, item in ipairs(items) do
            local has_previous_item = #row > 0
            local start_cell = row_width + (has_previous_item and vim.fn.strdisplaywidth(separator, row_width) or 0)
            local end_cell = start_cell + vim.fn.strdisplaywidth(item, start_cell)
            if has_previous_item and end_cell > max_width then
                lines[#lines + 1] = table.concat(row_texts, separator)
                layout[#layout + 1] = row
                row, row_texts, row_bytes = {}, {}, 0
                has_previous_item = false
                end_cell = vim.fn.strdisplaywidth(item)
            end
            local start_column = row_bytes + (has_previous_item and #separator or 0)
            row_bytes = start_column + #item
            row_width = end_cell
            row[#row + 1] = { text = item, start_column = start_column, end_column = row_bytes }
            row_texts[#row_texts + 1] = item
        end
        if #row > 0 then
            lines[#lines + 1] = table.concat(row_texts, separator)
            layout[#layout + 1] = row
        end
        return lines, layout
    end,

    ---Find an item by its one-based index in the original sequence.
    ---@param layout TextLayout
    ---@param item_index integer
    ---@return integer row
    ---@return PositionedText item
    find_text_layout_item = function(layout, item_index)
        local index_in_row = item_index
        for row, items in ipairs(layout) do
            local item = items[index_in_row]
            if item then
                return row, item
            end
            index_in_row = index_in_row - #items
        end
        error("No text layout item at index " .. item_index)
    end,
}

return M
