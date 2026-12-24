-- Json: a small JSON encoder and decoder for the whole suite (WoW Lua has no JSON library). Pure Lua 5.1: no load,
-- loadstring, os or io. Objects are Lua tables with string keys. Arrays are sequences: an empty table encodes as an
-- empty array. `null` decodes to the sentinel Json.Null, which also encodes back to null.
--   Json.Encode(value, { pretty = boolean }) -> string | nil, reason
--   Json.Decode(text) -> value | nil, reason (reason names the byte position of the error)
local Agio = _G.Agio or {}
_G.Agio = Agio

local Json = {}
Agio.Json = Json

--- The JSON null. A table so that it can be told apart from a missing value.
Json.Null = setmetatable({}, { __tostring = function() return "null" end })

-- Nesting limit, both ways: a document deeper than this is refused (it is not a list of lists of the player's data).
local MAX_DEPTH = 64

local ESCAPES = {
	['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function EncodeString(s)
	local body = s:gsub("[%c\"\\]", function(c)
		return ESCAPES[c] or string.format("\\u%04x", c:byte())
	end)
	return '"' .. body .. '"'
end

--- True when the table is a sequence 1..n with no other key (an empty table is an array).
local function IsArray(t)
	local n, count = 0, 0
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
			return false
		end
		if k > n then
			n = k
		end
		count = count + 1
	end
	return count == n
end

local function EncodeValue(v, pretty, depth)
	if depth > MAX_DEPTH then
		error("nesting deeper than " .. MAX_DEPTH)
	end
	if v == nil or v == Json.Null then
		return "null"
	end
	local kind = type(v)
	if kind == "boolean" then
		return v and "true" or "false"
	end
	if kind == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			error("a number must be finite")
		end
		if v == math.floor(v) and math.abs(v) < 2 ^ 53 then
			return string.format("%.0f", v)
		end
		return string.format("%.14g", v)
	end
	if kind == "string" then
		return EncodeString(v)
	end
	if kind ~= "table" then
		error("a " .. kind .. " cannot be encoded")
	end

	local nl = pretty and "\n" or ""
	local pad = pretty and string.rep("  ", depth + 1) or ""
	local padEnd = pretty and string.rep("  ", depth) or ""
	if IsArray(v) then
		if #v == 0 then
			return "[]"
		end
		local parts = {}
		for i = 1, #v do
			parts[i] = pad .. EncodeValue(v[i], pretty, depth + 1)
		end
		return "[" .. nl .. table.concat(parts, "," .. nl) .. nl .. padEnd .. "]"
	end

	local keys = {}
	for k in pairs(v) do
		if type(k) ~= "string" then
			error("an object key must be a string")
		end
		keys[#keys + 1] = k
	end
	table.sort(keys)
	local parts = {}
	for i = 1, #keys do
		local sep = pretty and ": " or ":"
		parts[i] = pad .. EncodeString(keys[i]) .. sep .. EncodeValue(v[keys[i]], pretty, depth + 1)
	end
	return "{" .. nl .. table.concat(parts, "," .. nl) .. nl .. padEnd .. "}"
end

--- Encodes a value as JSON text. Object keys are written in sorted order, so the same data always gives the same text.
---@param value any
---@param opts table|nil { pretty = boolean } two-space indentation when true
---@return string|nil text
---@return string|nil reason
function Json.Encode(value, opts)
	local ok, result = pcall(EncodeValue, value, opts and opts.pretty == true, 0)
	if not ok then
		return nil, tostring(result)
	end
	return result, nil
end

-- ---------------------------------------------------------------------------
-- Decoding: a recursive descent over the text. Errors are raised as tables and turned into a reason by Decode.
-- ---------------------------------------------------------------------------

local function Fail(pos, msg)
	error({ jsonError = true, pos = pos, msg = msg }, 0)
end

local function SkipSpace(s, i)
	return s:find("[^ \t\r\n]", i) or (#s + 1)
end

--- The UTF-8 bytes of a code point (no utf8 library in the client).
local function Utf8(cp)
	if cp < 0x80 then
		return string.char(cp)
	elseif cp < 0x800 then
		return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
	elseif cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
	end
	return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
		0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local SIMPLE_ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function ReadHex4(s, i)
	local hex = s:sub(i, i + 3)
	if not hex:match("^%x%x%x%x$") then
		Fail(i, "invalid \\u escape")
	end
	return tonumber(hex, 16)
end

-- Reads the string whose opening quote is at i. Returns the decoded text and the index after the closing quote.
local function ReadString(s, i)
	local parts = {}
	local j = i + 1
	while true do
		local stop = s:find('["\\%c]', j)
		if not stop then
			Fail(i, "unterminated string")
		end
		local c = s:sub(stop, stop)
		parts[#parts + 1] = s:sub(j, stop - 1)
		if c == '"' then
			return table.concat(parts), stop + 1
		elseif c == "\\" then
			local e = s:sub(stop + 1, stop + 1)
			if e == "u" then
				local cp = ReadHex4(s, stop + 2)
				local nextIdx = stop + 6
				if cp >= 0xD800 and cp <= 0xDBFF and s:sub(nextIdx, nextIdx + 1) == "\\u" then
					local low = ReadHex4(s, nextIdx + 2)
					if low >= 0xDC00 and low <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 1024 + (low - 0xDC00)
						nextIdx = nextIdx + 6
					end
				end
				parts[#parts + 1] = Utf8(cp)
				j = nextIdx
			elseif SIMPLE_ESCAPES[e] then
				parts[#parts + 1] = SIMPLE_ESCAPES[e]
				j = stop + 2
			else
				Fail(stop, "invalid escape")
			end
		else
			Fail(stop, "control character in string")
		end
	end
end

local ParseValue

local function ParseArray(s, i, depth)
	local out = {}
	local j = SkipSpace(s, i + 1)
	if s:sub(j, j) == "]" then
		return out, j + 1
	end
	while true do
		local value
		value, j = ParseValue(s, j, depth + 1)
		out[#out + 1] = value
		j = SkipSpace(s, j)
		local c = s:sub(j, j)
		if c == "]" then
			return out, j + 1
		elseif c ~= "," then
			Fail(j, "expected ',' or ']'")
		end
		j = SkipSpace(s, j + 1)
	end
end

local function ParseObject(s, i, depth)
	local out = {}
	local j = SkipSpace(s, i + 1)
	if s:sub(j, j) == "}" then
		return out, j + 1
	end
	while true do
		if s:sub(j, j) ~= '"' then
			Fail(j, "expected a string key")
		end
		local key
		key, j = ReadString(s, j)
		j = SkipSpace(s, j)
		if s:sub(j, j) ~= ":" then
			Fail(j, "expected ':'")
		end
		local value
		value, j = ParseValue(s, SkipSpace(s, j + 1), depth + 1)
		out[key] = value
		j = SkipSpace(s, j)
		local c = s:sub(j, j)
		if c == "}" then
			return out, j + 1
		elseif c ~= "," then
			Fail(j, "expected ',' or '}'")
		end
		j = SkipSpace(s, j + 1)
	end
end

ParseValue = function(s, i, depth)
	if depth > MAX_DEPTH then
		Fail(i, "nesting too deep")
	end
	local c = s:sub(i, i)
	if c == "{" then
		return ParseObject(s, i, depth)
	elseif c == "[" then
		return ParseArray(s, i, depth)
	elseif c == '"' then
		return ReadString(s, i)
	elseif s:sub(i, i + 3) == "true" then
		return true, i + 4
	elseif s:sub(i, i + 4) == "false" then
		return false, i + 5
	elseif s:sub(i, i + 3) == "null" then
		return Json.Null, i + 4
	end
	local num = s:match("^-?%d+%.?%d*[eE][+-]?%d+", i) or s:match("^-?%d+%.?%d*", i)
	if num then
		local n = tonumber(num)
		if not n then
			Fail(i, "invalid number")
		end
		return n, i + #num
	end
	if c == "" then
		Fail(i, "unexpected end of text")
	end
	Fail(i, "unexpected character '" .. c .. "'")
end

--- Decodes JSON text. Returns the value, or nil and the reason (with the byte position) when the text is not valid JSON.
---@param text string
---@return any value
---@return string|nil reason
function Json.Decode(text)
	if type(text) ~= "string" then
		return nil, "the text is not a string"
	end
	local ok, value = pcall(function()
		local v, j = ParseValue(text, SkipSpace(text, 1), 1)
		if SkipSpace(text, j) <= #text then
			Fail(SkipSpace(text, j), "text after the document")
		end
		return v
	end)
	if not ok then
		if type(value) == "table" and value.jsonError then
			return nil, string.format("%s at byte %d", value.msg, value.pos)
		end
		return nil, tostring(value)
	end
	return value, nil
end

return Json
