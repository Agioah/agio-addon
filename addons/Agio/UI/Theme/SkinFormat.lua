-- The agio-skin text (#244): the format the prototype and the website read and write, and the tokens a skin takes from its
-- three colours. Pure: no frames, no preferences, no saved data. The text is the JSON of format, version, name, shape, back,
-- text and accent, in that order and without spaces (the prototype's skinText). The tokens are the formulas of defineSkin in
-- design/prototype/app.js, with the same results (the expected tokens in design/skins/expected-tokens.json prove it).
-- Reading is strict: known fields only, valid colours, the size and name limits, and a readable pair (contrast 4.5 or more).
-- Nothing here evaluates code: the JSON is read by Agio.Json.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local SkinFormat = {}
Theme.SkinFormat = SkinFormat

SkinFormat.FORMAT = "agio-skin"
SkinFormat.VERSION = 1
-- The longest text the reader takes, in bytes (the prototype's maxlength).
SkinFormat.MAX_BYTES = 400
-- The longest name, in characters (UTF-8 aware, as the names of the buy lists).
SkinFormat.NAME_MAX = 30
-- The lowest contrast of the text over the back (WCAG AA for text).
SkinFormat.MIN_CONTRAST = 4.5
-- The three shapes (the skins of the prototype), in their order.
SkinFormat.SHAPES = { "sobria", "recta", "redondeada" }

local FIELDS = { format = true, version = true, name = true, shape = true, back = true, text = true, accent = true }

local SHAPE_SET = {}
for _, shape in ipairs(SkinFormat.SHAPES) do
	SHAPE_SET[shape] = true
end

--- The characters of a UTF-8 string (a byte that starts no continuation is a character).
---@param s string
---@return number
function SkinFormat.Utf8Length(s)
	local n = 0
	for i = 1, #s do
		local b = s:byte(i)
		if b < 0x80 or b >= 0xC0 then
			n = n + 1
		end
	end
	return n
end

--- A colour of the text as lower-case #rrggbb, or nil when it is not one.
---@param value any
---@return string|nil
function SkinFormat.NormalizeHex(value)
	if type(value) ~= "string" or not value:match("^#%x%x%x%x%x%x$") then
		return nil
	end
	return value:lower()
end

--- A name as the reader takes it: trimmed, 1 to NAME_MAX characters, no control characters. Returns the name or nil.
---@param value any
---@return string|nil
function SkinFormat.CleanName(value)
	if type(value) ~= "string" or value:find("%c") then
		return nil
	end
	local name = value:match("^%s*(.-)%s*$")
	if name == "" or SkinFormat.Utf8Length(name) > SkinFormat.NAME_MAX then
		return nil
	end
	return name
end

-- The colour as 0..1 channels, and the other way round.
local function Rgb(hex)
	return tonumber(hex:sub(2, 3), 16) / 255, tonumber(hex:sub(4, 5), 16) / 255, tonumber(hex:sub(6, 7), 16) / 255
end

--- The WCAG luminance of a colour (defineSkin's luma).
---@param hex string
---@return number
local function Luma(hex)
	local function lin(c)
		if c <= 0.04045 then
			return c / 12.92
		end
		return ((c + 0.055) / 1.055) ^ 2.4
	end
	local r, g, b = Rgb(hex)
	return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
end

--- The contrast of two colours (defineSkin's contrast).
---@param a string
---@param b string
---@return number
function SkinFormat.Contrast(a, b)
	local x, y = Luma(a), Luma(b)
	if y > x then
		x, y = y, x
	end
	return (x + 0.05) / (y + 0.05)
end

-- color-mix(in srgb, a pct%, b): the channels mix in sRGB, as the prototype's mix() writes it.
local function Mix(a, b, pct)
	local p = pct / 100
	local ar, ag, ab = Rgb(a)
	local br, bg, bb = Rgb(b)
	return { r = ar * p + br * (1 - p), g = ag * p + bg * (1 - p), b = ab * p + bb * (1 - p), a = 1 }
end

-- A colour at an alpha, as color-mix(... transparent) gives it: the colour's own channels.
local function Alpha(hex, a)
	local r, g, b = Rgb(hex)
	return { r = r, g = g, b = b, a = a }
end

local function Solid(hex)
	local r, g, b = Rgb(hex)
	return { r = r, g = g, b = b, a = 1 }
end

--- The colours of a skin from its three colours (back, text, accent): the formulas of defineSkin in the prototype.
--- Returns a table of colours { r, g, b, a } under the token names of the generated data (shell, side, panel, ...).
---@param skin { back: string, text: string, accent: string }
---@return table<string, { r: number, g: number, b: number, a: number }>
function SkinFormat.Tokens(skin)
	local k, t, c = skin.back, skin.text, skin.accent
	local light = Luma(k) > 0.3
	local onDark = SkinFormat.Contrast(c, "#101010") > SkinFormat.Contrast(c, "#ffffff")
	return {
		shell = Solid(k),
		side = Mix(k, "#000000", 80),
		panel = Mix(k, t, 95),
		panel2 = Mix(k, t, 88),
		field = Mix(k, "#000000", 85),
		line = Alpha(t, 0.12),
		rule = Alpha(t, 0.07),
		stripe = Alpha(t, 0.04),
		hover = Alpha(t, 0.06),
		text = Solid(t),
		dim = Mix(t, k, 78),
		muted = Mix(t, k, 60),
		acc = Solid(c),
		acct = Alpha(c, 0.15),
		on = Solid(onDark and "#101010" or "#ffffff"),
		good = Solid(light and "#176b3a" or "#6cd49a"),
		bad = Solid(light and "#a92727" or "#f07a7a"),
		warn = Solid(light and "#7a5200" or "#f2c063"),
		info = Solid(light and "#1d5a9c" or "#7fb2f0"),
		tbline = Alpha(t, 0.07),
		pbd = Alpha(t, 0.09),
		-- The aliases of defineSkin: the window is the back, the primary button is the accent, the history line is the text.
		win = Solid(k),
		btp = Solid(c),
		btpl = Solid(c),
		btpt = Solid(onDark and "#101010" or "#ffffff"),
		hist = Solid(t),
	}
end

--- The skin a set of fields makes, when they are valid: the name, the shape, and the three colours in lower case. Returns
--- nil and the reason otherwise: "name", "shape", "colour" or "unreadable" (the text would not be read on the back).
---@param fields table { name, shape, back, text, accent }
---@return table|nil skin
---@return string|nil reason
function SkinFormat.Validate(fields)
	local name = SkinFormat.CleanName(fields.name)
	if not name then
		return nil, "name"
	end
	if not SHAPE_SET[fields.shape] then
		return nil, "shape"
	end
	local back = SkinFormat.NormalizeHex(fields.back)
	local text = SkinFormat.NormalizeHex(fields.text)
	local accent = SkinFormat.NormalizeHex(fields.accent)
	if not (back and text and accent) then
		return nil, "colour"
	end
	if SkinFormat.Contrast(text, back) < SkinFormat.MIN_CONTRAST then
		return nil, "unreadable"
	end
	return { name = name, shape = fields.shape, back = back, text = text, accent = accent }, nil
end

--- The text of a skin, byte for byte what the prototype writes (skinText). The name is escaped as JSON.stringify does (a
--- name has no control characters: CleanName refuses them).
---@param skin { name: string, shape: string, back: string, text: string, accent: string }
---@return string
function SkinFormat.Serialize(skin)
	local name = skin.name:gsub('[\\"]', "\\%0")
	return '{"format":"agio-skin","version":1,"name":"' .. name .. '","shape":"' .. skin.shape .. '","back":"' .. skin.back
		.. '","text":"' .. skin.text .. '","accent":"' .. skin.accent .. '"}'
end

--- Reads the text of a skin, strictly. Returns the skin, or nil and the reason: "size" (longer than MAX_BYTES), "format"
--- (not JSON, not the format or version, or a field missing or unknown), "name", "shape", "colour" or "unreadable".
---@param text any
---@return table|nil skin
---@return string|nil reason
function SkinFormat.Parse(text)
	if type(text) ~= "string" then
		return nil, "format"
	end
	if #text > SkinFormat.MAX_BYTES then
		return nil, "size"
	end
	local trimmed = text:match("^%s*(.-)%s*$")
	local doc = Agio.Json.Decode(trimmed)
	if type(doc) ~= "table" or doc == Agio.Json.Null then
		return nil, "format"
	end
	for key in pairs(doc) do
		if type(key) ~= "string" or not FIELDS[key] then
			return nil, "format"
		end
	end
	for key in pairs(FIELDS) do
		if doc[key] == nil then
			return nil, "format"
		end
	end
	if doc.format ~= SkinFormat.FORMAT or doc.version ~= SkinFormat.VERSION then
		return nil, "format"
	end
	return SkinFormat.Validate(doc)
end

--- Whether a shape is one of the three.
---@param shape any
---@return boolean
function SkinFormat.IsShape(shape)
	return SHAPE_SET[shape] == true
end

return SkinFormat
