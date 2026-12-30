-- Minimal JSON encoder/decoder in pure Lua.
-- Written with Lua 5.1 / LuaJIT-compatible syntax (no //, bitwise operators or goto).

local json = {}

json.null = setmetatable({}, { __tostring = function() return "null" end })

local escape_map = {
    ['"'] = '\\"',
    ['\\'] = '\\\\',
    ['\b'] = '\\b',
    ['\f'] = '\\f',
    ['\n'] = '\\n',
    ['\r'] = '\\r',
    ['\t'] = '\\t',
}

local function escape_string(value)
    local escaped = value:gsub('[%z\1-\31\\"]', function(ch)
        return escape_map[ch] or string.format('\\u%04x', string.byte(ch))
    end)
    return '"' .. escaped .. '"'
end

local function is_array(tbl)
    local count = 0
    local max_index = 0
    for key, _ in pairs(tbl) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
            return false
        end
        count = count + 1
        if key > max_index then
            max_index = key
        end
    end
    return count == max_index
end

local function encode_number(value)
    if value ~= value or value == math.huge or value == -math.huge then
        error("json.encode: cannot encode NaN or infinity", 0)
    end
    if value == math.floor(value) and math.abs(value) < 9007199254740992 then
        return string.format("%d", value)
    end
    return string.format("%.14g", value)
end

local function encode_value(value, depth)
    if depth > 64 then
        error("json.encode: nesting too deep", 0)
    end
    local kind = type(value)
    if value == nil or value == json.null then
        return "null"
    elseif kind == "boolean" then
        return value and "true" or "false"
    elseif kind == "number" then
        return encode_number(value)
    elseif kind == "string" then
        return escape_string(value)
    elseif kind == "table" then
        if is_array(value) then
            local parts = {}
            for index = 1, #value do
                parts[index] = encode_value(value[index], depth + 1)
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for key, _ in pairs(value) do
            if type(key) ~= "string" then
                error("json.encode: object keys must be strings", 0)
            end
            keys[#keys + 1] = key
        end
        table.sort(keys)
        local parts = {}
        for index = 1, #keys do
            local key = keys[index]
            parts[index] = escape_string(key) .. ":" .. encode_value(value[key], depth + 1)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("json.encode: unsupported type " .. kind, 0)
end

function json.encode(value)
    return encode_value(value, 0)
end

local function utf8_char(code)
    if code < 0x80 then
        return string.char(code)
    elseif code < 0x800 then
        return string.char(0xC0 + math.floor(code / 64), 0x80 + (code % 64))
    elseif code < 0x10000 then
        return string.char(0xE0 + math.floor(code / 4096), 0x80 + (math.floor(code / 64) % 64),
                           0x80 + (code % 64))
    end
    return string.char(0xF0 + math.floor(code / 262144), 0x80 + (math.floor(code / 4096) % 64),
                       0x80 + (math.floor(code / 64) % 64), 0x80 + (code % 64))
end

local function decode_error(message)
    error("json.decode: " .. message, 0)
end

function json.decode(text)
    if type(text) ~= "string" then
        decode_error("input must be a string")
    end
    local pos = 1
    local length = #text

    local function skip_space()
        while pos <= length do
            local byte = string.byte(text, pos)
            if byte == 32 or byte == 9 or byte == 10 or byte == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parse_value

    local function parse_string()
        pos = pos + 1
        local parts = {}
        while true do
            if pos > length then
                decode_error("unterminated string")
            end
            local ch = string.sub(text, pos, pos)
            if ch == '"' then
                pos = pos + 1
                break
            elseif ch == '\\' then
                local esc = string.sub(text, pos + 1, pos + 1)
                pos = pos + 2
                if esc == '"' or esc == '\\' or esc == '/' then
                    parts[#parts + 1] = esc
                elseif esc == 'b' then
                    parts[#parts + 1] = '\b'
                elseif esc == 'f' then
                    parts[#parts + 1] = '\f'
                elseif esc == 'n' then
                    parts[#parts + 1] = '\n'
                elseif esc == 'r' then
                    parts[#parts + 1] = '\r'
                elseif esc == 't' then
                    parts[#parts + 1] = '\t'
                elseif esc == 'u' then
                    local hex = string.sub(text, pos, pos + 3)
                    if not hex:match('^%x%x%x%x$') then
                        decode_error("invalid unicode escape")
                    end
                    local code = tonumber(hex, 16)
                    pos = pos + 4
                    if code >= 0xD800 and code <= 0xDBFF and string.sub(text, pos, pos + 1) == '\\u' then
                        local low_hex = string.sub(text, pos + 2, pos + 5)
                        local low = tonumber(low_hex, 16)
                        if low and low >= 0xDC00 and low <= 0xDFFF then
                            code = 0x10000 + (code - 0xD800) * 1024 + (low - 0xDC00)
                            pos = pos + 6
                        end
                    end
                    parts[#parts + 1] = utf8_char(code)
                else
                    decode_error("invalid escape sequence")
                end
            else
                local byte = string.byte(ch)
                if byte < 32 then
                    decode_error("control character in string")
                end
                parts[#parts + 1] = ch
                pos = pos + 1
            end
        end
        return table.concat(parts)
    end

    local function parse_number()
        local start = pos
        if string.sub(text, pos, pos) == '-' then
            pos = pos + 1
        end
        local digits_start = pos
        while pos <= length and string.sub(text, pos, pos):match('%d') do
            pos = pos + 1
        end
        if pos == digits_start then
            decode_error("invalid number")
        end
        if string.sub(text, pos, pos) == '.' then
            pos = pos + 1
            local fraction_start = pos
            while pos <= length and string.sub(text, pos, pos):match('%d') do
                pos = pos + 1
            end
            if pos == fraction_start then
                decode_error("invalid number fraction")
            end
        end
        local exp = string.sub(text, pos, pos)
        if exp == 'e' or exp == 'E' then
            pos = pos + 1
            local sign = string.sub(text, pos, pos)
            if sign == '+' or sign == '-' then
                pos = pos + 1
            end
            local exponent_start = pos
            while pos <= length and string.sub(text, pos, pos):match('%d') do
                pos = pos + 1
            end
            if pos == exponent_start then
                decode_error("invalid number exponent")
            end
        end
        local value = tonumber(string.sub(text, start, pos - 1))
        if value == nil then
            decode_error("invalid number")
        end
        return value
    end

    local function parse_array(depth)
        pos = pos + 1
        skip_space()
        local result = {}
        if string.sub(text, pos, pos) == ']' then
            pos = pos + 1
            return result
        end
        while true do
            skip_space()
            result[#result + 1] = parse_value(depth + 1)
            skip_space()
            local ch = string.sub(text, pos, pos)
            if ch == ',' then
                pos = pos + 1
            elseif ch == ']' then
                pos = pos + 1
                return result
            else
                decode_error("expected ',' or ']'")
            end
        end
    end

    local function parse_object(depth)
        pos = pos + 1
        skip_space()
        local result = {}
        if string.sub(text, pos, pos) == '}' then
            pos = pos + 1
            return result
        end
        while true do
            skip_space()
            if string.sub(text, pos, pos) ~= '"' then
                decode_error("expected object key string")
            end
            local key = parse_string()
            skip_space()
            if string.sub(text, pos, pos) ~= ':' then
                decode_error("expected ':' after object key")
            end
            pos = pos + 1
            skip_space()
            result[key] = parse_value(depth + 1)
            skip_space()
            local ch = string.sub(text, pos, pos)
            if ch == ',' then
                pos = pos + 1
            elseif ch == '}' then
                pos = pos + 1
                return result
            else
                decode_error("expected ',' or '}'")
            end
        end
    end

    parse_value = function(depth)
        if depth > 64 then
            decode_error("nesting too deep")
        end
        skip_space()
        local ch = string.sub(text, pos, pos)
        if ch == '"' then
            return parse_string()
        elseif ch == '{' then
            return parse_object(depth)
        elseif ch == '[' then
            return parse_array(depth)
        elseif string.sub(text, pos, pos + 3) == 'true' then
            pos = pos + 4
            return true
        elseif string.sub(text, pos, pos + 4) == 'false' then
            pos = pos + 5
            return false
        elseif string.sub(text, pos, pos + 3) == 'null' then
            pos = pos + 4
            return json.null
        elseif ch == '-' or ch:match('%d') then
            return parse_number()
        end
        decode_error("unexpected token at byte " .. tostring(pos))
    end

    local value = parse_value(0)
    skip_space()
    if pos <= length then
        decode_error("unexpected trailing data at byte " .. tostring(pos))
    end
    return value
end

return json
