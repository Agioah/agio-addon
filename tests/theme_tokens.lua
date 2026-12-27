-- The tokens generated from the prototype (UI/Theme/TokensData.lua, `mise run design:tokens`): three skins of 12, 11 and 10 colours
-- (thirty-three colours in all), the three references (one per skin) checked for the prototype's colour list and for contrast,
-- and the store, which follows the configured colour and falls back to noche for an unknown id. The contrast rule is the
-- prototype's checkSkin (design/prototype/windows/icons.js), ported here: the same pairs, the same thresholds, the same maths.
return function(Test, AssertEq, AssertTrue)

local data = Agio.ThemeData

local function Near(a, b)
	return math.abs(a - b) < 1e-6
end

local function Fmt(x)
	return string.format("%.2f", x):gsub("%.", ",")
end

-- The three review colours: the reference of each skin, in the skin order (sobria noche, recta obsidiana, redondeada jade).
local REFERENCES = { "noche", "obsidiana", "jade" }

-- ----------------------------------------------------------------------------------------------- the prototype's maths
-- Ported from checkSkin (design/prototype/windows/icons.js). A colour is the browser's rounded 0..255 value, as the probe reads it.
local function Rounded(c)
	return { math.floor(c.r * 255 + 0.5) / 255, math.floor(c.g * 255 + 0.5) / 255, math.floor(c.b * 255 + 0.5) / 255 }
end

local function Lin(c)
	if c <= 0.04045 then
		return c / 12.92
	end
	return ((c + 0.055) / 1.055) ^ 2.4
end

local function Lum(c)
	return 0.2126 * Lin(c[1]) + 0.7152 * Lin(c[2]) + 0.0722 * Lin(c[3])
end

local function Ratio(a, b)
	local x, y = Lum(a), Lum(b)
	if y > x then
		x, y = y, x
	end
	return (x + 0.05) / (y + 0.05)
end

local function Cbrt(x)
	if x < 0 then
		return -((-x) ^ (1 / 3))
	end
	return x ^ (1 / 3)
end

local function Lab(c)
	local R, G, B = Lin(c[1]), Lin(c[2]), Lin(c[3])
	local l = Cbrt(0.4122 * R + 0.5363 * G + 0.0515 * B)
	local m = Cbrt(0.2119 * R + 0.6807 * G + 0.1074 * B)
	local s = Cbrt(0.0883 * R + 0.2817 * G + 0.63 * B)
	return {
		0.2105 * l + 0.7936 * m - 0.0041 * s,
		1.978 * l - 2.4286 * m + 0.4506 * s,
		0.0259 * l + 0.7828 * m - 0.8087 * s,
	}
end

local function Apart(a, b)
	local x, y = Lab(a), Lab(b)
	return math.sqrt((x[1] - y[1]) ^ 2 + (x[2] - y[2]) ^ 2 + (x[3] - y[3]) ^ 2)
end

-- The text pairs that need 4.5:1 (the prototype's TEXT_PAIRS): token, on token, label.
local TEXT_PAIRS = {
	{ "text", "panel", "Texto" },
	{ "dim", "panel", "Texto secundario" },
	{ "muted", "panel2", "Texto atenuado en cabecera" },
	{ "acc", "panel", "Acento" },
	{ "on", "acc", "Texto sobre acento" },
	{ "good", "panel", "Ganancia" },
	{ "bad", "panel", "Pérdida" },
	{ "warn", "panel", "Aviso" },
	{ "info", "panel", "Información" },
}
-- The item quality colours of the game, on the panel: 3:1 is enough (QUALITY in the prototype).
local QUALITY = {
	{ { 0x00 / 255, 0x70 / 255, 0xdd / 255 }, "Raro (azul)" },
	{ { 0xa3 / 255, 0x35 / 255, 0xee / 255 }, "Épico (morado)" },
	{ { 0xff / 255, 0x80 / 255, 0x00 / 255 }, "Legendario" },
}
-- Colours that sit side by side and must not be taken for one another (APART in the prototype): token, token, label.
local APART = {
	{ "good", "bad", "Ganancia y pérdida" },
	{ "warn", "bad", "Aviso y pérdida" },
	{ "acc", "hist", "Mercado e Histórico" },
	{ "acc", "good", "Mercado y Mínimo" },
	{ "acc", "warn", "Acento y aviso" },
	{ "acc", "text", "Acento y texto" },
}

-- The colour names the prototype requires: every "--name" of its COLOR_GROUPS (REQUIRED in icons.js, the colours only; the
-- measures of METRIC_TOKENS are not required of a skin).
local function PrototypeColours()
	local fh = assert(io.open("../tests/fixtures/design/color-groups.js", "rb"), "the prototype's icons.js is readable")
	local text = fh:read("*a")
	fh:close()
	local block = text:match("const COLOR_GROUPS = %[(.-)\n  %];")
	assert(block ~= nil, "icons.js has the COLOR_GROUPS list")
	local names = {}
	for name in block:gmatch('%["%-%-(%w+)"') do
		names[#names + 1] = name
	end
	return names
end

local function Rgb(variation, token)
	local c = variation.colors[token]
	assert(c ~= nil, "the colour " .. token .. " exists")
	return Rounded(c)
end

-- ------------------------------------------------------------------------------------------------------------ structure
Test("Theme tokens: three skins with their colours, every colour id once, the reference first", function()
	AssertEq(#data.skinOrder, 3, "three skins")
	AssertEq(data.skinOrder[1], "sobria", "the first skin is Sobria")
	AssertEq(data.skinOrder[2], "recta", "the second skin is Recta")
	AssertEq(data.skinOrder[3], "redondeada", "the third skin is Redondeada")
	AssertEq(#data.order, 33, "thirty-three colours")
	local seen, total = {}, 0
	for _, skin in ipairs(data.skinOrder) do
		local group = data.skins[skin]
		AssertTrue(group ~= nil, "the skin " .. skin .. " exists")
		AssertEq(#group.order, ({ 12, 11, 10 })[total == 0 and 1 or (total == 12 and 2 or 3)], skin .. " has its colours")
		AssertEq(group.reference, group.order[1], skin .. ": the reference is its first colour")
		for _, key in ipairs(group.order) do
			AssertEq(seen[key], nil, key .. " belongs to one skin only")
			seen[key] = skin
			total = total + 1
			AssertEq(data.variations[key].skin, skin, key .. " is a colour of " .. skin)
		end
	end
	AssertEq(total, 33, "the skins hold the thirty-three colours")
	for _, key in ipairs(data.order) do
		AssertTrue(seen[key] ~= nil, key .. " is in one skin")
	end
	AssertEq(data.skins.sobria.reference, "noche", "Sobria is referenced by Noche")
	AssertEq(data.skins.recta.reference, "obsidiana", "Recta is referenced by Obsidiana")
	AssertEq(data.skins.redondeada.reference, "jade", "Redondeada is referenced by Jade")
	AssertEq(#data.accentOrder, 13, "thirteen accents")
end)

-- ------------------------------------------------------------------------------------- the three references: tokens
Test("Theme tokens: each reference has every colour of the prototype's list, each a valid RGBA", function()
	local required = PrototypeColours()
	AssertTrue(#required >= 20, "the prototype lists its colours (" .. #required .. " found)")
	for _, ref in ipairs(REFERENCES) do
		local variation = data.variations[ref]
		AssertTrue(variation ~= nil, ref .. " exists")
		for _, name in ipairs(required) do
			AssertTrue(variation.colors[name] ~= nil, ref .. " has the prototype colour " .. name)
		end
		for name, c in pairs(variation.colors) do
			for _, field in ipairs({ "r", "g", "b", "a" }) do
				local v = c[field]
				AssertTrue(type(v) == "number" and v >= 0 and v <= 1, ref .. " colour " .. name .. "." .. field .. " is in 0..1")
			end
		end
	end
end)

Test("Theme tokens: each reference keeps the prototype's text contrast (4.5:1), quality colours (3:1), apart colours and the button text", function()
	for _, ref in ipairs(REFERENCES) do
		local variation = data.variations[ref]
		local panel = Rgb(variation, "panel")
		for _, pair in ipairs(TEXT_PAIRS) do
			local ratio = Ratio(Rgb(variation, pair[1]), Rgb(variation, pair[2]))
			AssertTrue(ratio >= 4.5, ref .. ": " .. pair[3] .. " (" .. pair[1] .. " on " .. pair[2] .. ") is "
				.. Fmt(ratio) .. ":1, not 4,5:1")
		end
		local primary = Ratio(Rgb(variation, "btpt"), Rgb(variation, "btp"))
		AssertTrue(primary >= 4.5, ref .. ": the primary button text (btpt on btp) is " .. Fmt(primary) .. ":1, not 4,5:1")
		for _, q in ipairs(QUALITY) do
			local ratio = Ratio(q[1], panel)
			AssertTrue(ratio >= 3, ref .. ": " .. q[2] .. " on the panel is " .. Fmt(ratio) .. ":1, not 3:1")
		end
		for _, pair in ipairs(APART) do
			local d = Apart(Rgb(variation, pair[1]), Rgb(variation, pair[2]))
			AssertTrue(d >= 0.08, ref .. ": " .. pair[3] .. " (" .. pair[1] .. " and " .. pair[2] .. ") are too alike: "
				.. string.format("%.3f", d) .. ", not 0,08")
		end
	end
end)

-- ------------------------------------------------------------------------------------------------------ the store
Test("Theme tokens: the store goes through the three references, reads each shell, accent and title bar, and an unknown colour reads as noche", function()
	local savedVar, savedAcc = Agio.Config.Get("uiVariation"), Agio.Config.Get("uiAccent")
	for _, skin in ipairs(data.skinOrder) do
		local key = data.skins[skin].reference
		Agio.Config.Set("uiAccent", "default")
		Agio.Config.Set("uiVariation", key)
		AssertEq(Agio.Theme.Variation(), key, "the store reads the colour " .. key)
		AssertEq(Agio.Theme.Skin(), skin, key .. ": the store reads its skin")
		local v = data.variations[key]
		local r, g, b = Agio.Theme.Get("shell")
		AssertTrue(Near(r, v.colors.shell.r) and Near(g, v.colors.shell.g) and Near(b, v.colors.shell.b),
			key .. ": the shell token is the generated one")
		r, g, b = Agio.Theme.Get("acc")
		AssertTrue(Near(r, v.colors.acc.r) and Near(g, v.colors.acc.g) and Near(b, v.colors.acc.b),
			key .. ": the default accent is the colour's own accent")
		AssertEq(Agio.Theme.Num("tbh"), v.numbers.tbh, key .. ": the title bar height is the generated one")
	end
	Agio.Config.Set("uiVariation", "no-such-colour")
	AssertEq(Agio.Theme.Variation(), "noche", "an unknown colour id reads as noche")
	AssertEq(Agio.Theme.Num("tbh"), data.variations.noche.numbers.tbh, "and takes the title bar height of noche")
	Agio.Config.Set("uiVariation", savedVar)
	Agio.Config.Set("uiAccent", savedAcc)
end)

Test("Theme tokens: the class accent changes acc, btp, btpl and btpt (on) for each reference, and the default accent restores them", function()
	local savedVar, savedAcc = Agio.Config.Get("uiVariation"), Agio.Config.Get("uiAccent")
	local savedUnitClass, savedPalette = _G.UnitClass, _G.RAID_CLASS_COLORS
	local classColour = { r = 0.78, g = 0.61, b = 0.43 }
	local ok, err = pcall(function()
		_G.UnitClass = function() return "Warrior", "WARRIOR" end
		_G.RAID_CLASS_COLORS = { WARRIOR = classColour }
		for _, key in ipairs(REFERENCES) do
			local v = data.variations[key]
			Agio.Config.Set("uiVariation", key)
			Agio.Config.Set("uiAccent", "default")
			local acc, btp, btpl, btpt = Agio.Theme.Get("acc"), Agio.Theme.Get("btp"), Agio.Theme.Get("btpl"), Agio.Theme.Get("btpt")
			AssertTrue(Near(acc, v.colors.acc.r) and Near(btp, v.colors.btp.r) and Near(btpl, v.colors.btpl.r),
				key .. ": the default accent is the colour's own")
			AssertTrue(Near(btpt, v.colors.btpt.r), key .. ": the default button text is the colour's own")

			Agio.Config.Set("uiAccent", "class")
			AssertEq(Agio.Theme.AccentKey(), "class", "the class accent is offered")
			local r, g, b = Agio.Theme.Get("acc")
			AssertTrue(Near(r, classColour.r) and Near(g, classColour.g) and Near(b, classColour.b), key .. ": acc takes the class colour")
			r, g, b = Agio.Theme.Get("btp")
			AssertTrue(Near(r, classColour.r) and Near(g, classColour.g) and Near(b, classColour.b), key .. ": btp takes the class colour")
			r, g, b = Agio.Theme.Get("btpl")
			AssertTrue(Near(r, classColour.r) and Near(g, classColour.g) and Near(b, classColour.b), key .. ": btpl takes the class colour")
			r, g, b = Agio.Theme.Get("btpt")
			AssertTrue(Near(r, v.colors.on.r) and Near(g, v.colors.on.g) and Near(b, v.colors.on.b),
				key .. ": btpt takes the on token with the class accent")

			Agio.Config.Set("uiAccent", "default")
			AssertTrue(Near(Agio.Theme.Get("acc"), v.colors.acc.r) and Near(Agio.Theme.Get("btp"), v.colors.btp.r),
				key .. ": the default accent restores acc and btp")
		end
		Agio.Config.Set("uiAccent", "unknown-accent")
		AssertEq(Agio.Theme.AccentKey(), "default", "an unknown accent falls back to the default")
	end)
	_G.UnitClass, _G.RAID_CLASS_COLORS = savedUnitClass, savedPalette
	Agio.Config.Set("uiVariation", savedVar)
	Agio.Config.Set("uiAccent", savedAcc)
	if not ok then
		error(err, 0)
	end
end)

-- ------------------------------------------------------------------------------------------- generated data on disk
Test("Theme tokens: TokensData.lua matches design/tokens/tokens.json exactly", function()
	local fh = assert(io.open("../tests/fixtures/design/tokens/tokens.json", "rb"), "tokens.json is readable")
	local text = fh:read("*a")
	fh:close()
	local decoded = Agio.Json.Decode(text)
	AssertTrue(type(decoded) == "table", "tokens.json decodes")
	local function Normalize(v)
		if v == Agio.Json.Null then
			return nil
		end
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, item in pairs(v) do
			out[k] = Normalize(item)
		end
		return out
	end
	local function Same(a, b, path)
		if type(a) ~= type(b) then
			return false, path .. ": type " .. type(a) .. " vs " .. type(b)
		end
		if type(a) ~= "table" then
			if a == b then
				return true
			end
			return false, path .. ": " .. tostring(a) .. " vs " .. tostring(b)
		end
		for k, v in pairs(a) do
			local ok, why = Same(v, b[k], path .. "." .. tostring(k))
			if not ok then
				return false, why
			end
		end
		for k in pairs(b) do
			if a[k] == nil then
				return false, path .. "." .. tostring(k) .. ": missing in TokensData.lua"
			end
		end
		return true
	end
	local ok, why = Same(Normalize(decoded), Agio.ThemeData, "ThemeData")
	AssertTrue(ok, "TokensData.lua equals tokens.json (" .. tostring(why) .. ")")
end)

Test("Theme tokens: every generated icon path exists on disk", function()
	local count = 0
	for name, path in pairs(Agio.ThemeIcons or {}) do
		count = count + 1
		local rel = path:gsub("^Interface\\AddOns\\", ""):gsub("\\", "/")
		local fh = io.open(rel, "rb")
		AssertTrue(fh ~= nil, "icon " .. name .. " file exists: " .. rel)
		if fh then
			fh:close()
		end
	end
	-- Seventy-seven prototype icons, four chevrons and the guided tour's help glyph (design/icons/help.svg).
	AssertEq(count, 82, "prototype icons, chevrons and the help glyph")
end)

end
