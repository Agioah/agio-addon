-- Skins (#244, Theme/SkinFormat.lua and Theme/Skins.lua): the agio-skin text (strict reading, the prototype's text written
-- byte for byte), the tokens of a skin against the prototype (design/skins/expected-tokens.json, from the prototype's own
-- formulas), the nine installed colours, the import of a text (the prototype's order of checks, the limit, the name in use),
-- the removal (the installed colour that replaces it), the fallback of a colour that is no longer registered, the saved
-- list (damaged records dropped), and the two groups the picker shows.
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local SkinFormat = Agio.Theme.SkinFormat
local Skins = Agio.Theme.Skins

-- What ConfigUI does with the results of Skins.Add and Skins.Remove: the new list is saved (the module does not write it).
local function Add(text)
	local result = Skins.Add(text)
	if result.list then
		Agio.Config.Set("uiSkins", result.list)
	end
	return result
end

local function Remove(id)
	local result = Skins.Remove(id)
	if not result then
		return nil
	end
	Agio.Config.Set("uiSkins", result.list)
	return result.replacement
end

local function ReadFile(path)
	local fh = assert(io.open(path, "rb"), "readable: " .. path)
	local text = fh:read("*a")
	fh:close()
	return text
end

local EXPECTED = Agio.Json.Decode(ReadFile("../tests/fixtures/design/skins/expected-tokens.json"))

-- The keys of the generated texts (<shape>-<id>), in a fixed order.
local function SortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	return keys
end

-- Runs `fn` with an empty list of imported skins, then puts back the saved list and the configured colour, pass or fail.
local function Restoring(fn)
	local savedSkins = Agio.Config.Get("uiSkins")
	local savedVariation = Agio.Config.Get("uiVariation")
	Agio.Config.Set("uiSkins", {})
	local ok, err = pcall(fn)
	Agio.Config.Set("uiSkins", savedSkins)
	Agio.Config.Set("uiVariation", savedVariation)
	if not ok then
		error(err, 0)
	end
end

local VALID = '{"format":"agio-skin","version":1,"name":"Prueba","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}'

-- A frame stub for the picker's build: a texture keeps the colour it was given (SetVertexColor), the measures are zero, and
-- any other method is a no-op that returns the frame.
local NUMERIC = { GetStringHeight = true, GetStringWidth = true, GetWidth = true, GetHeight = true, GetFrameLevel = true,
	GetEffectiveScale = true, GetScale = true, GetAlpha = true }
local function NewFrame(kind)
	local frame = { __type = kind, __scripts = {}, __shown = true }
	function frame.SetVertexColor(self, r, g, b, a)
		self.__vc = { r = r, g = g, b = b, a = a or 1 }
	end
	function frame.CreateTexture() return NewFrame("Texture") end
	function frame.CreateFontString() return NewFrame("FontString") end
	function frame.CreateMaskTexture() return NewFrame("MaskTexture") end
	function frame.CreateAnimationGroup() return NewFrame("AnimationGroup") end
	function frame.CreateAnimation() return NewFrame("Animation") end
	function frame.GetFontString() return nil end
	return setmetatable(frame, {
		__index = function(_, k)
			if type(k) ~= "string" then return nil end
			if NUMERIC[k] then return function() return 0 end end
			if k:match("^Is") then return function() return false end end
			if k:match("^%u") then return function(self) return self end end
			return nil
		end,
	})
end

-- Builds a picker with the global CreateFrame stubbed (restored also when the body fails).
local function WithPicker(body)
	local saved = _G.CreateFrame
	_G.CreateFrame = function(kind) return NewFrame(kind) end
	local ok, err = pcall(function()
		body(Agio.Theme.LookPicker.Create(NewFrame("Frame"), { width = 620, column = true, imported = true, onSelect = function() end }))
	end)
	_G.CreateFrame = saved
	if not ok then
		error(err, 0)
	end
end

-- ---------------------------------------------------------------------------------------------- the text, byte for byte
Test("skins: every generated text reads and writes back to the same bytes", function()
	local keys = SortedKeys(EXPECTED)
	AssertEq(#keys, 24, "the 24 colours the addon does not install")
	for _, key in ipairs(keys) do
		local text = ReadFile("../tests/fixtures/design/skins/" .. key .. ".agio-skin")
		local skin, reason = SkinFormat.Parse(text)
		AssertTrue(skin ~= nil, key .. " reads: " .. tostring(reason))
		AssertEq(SkinFormat.Serialize(skin), text, key .. " is written as the prototype writes it")
	end
end)

Test("skins: the tokens of every generated skin are the prototype's (defineSkin)", function()
	local TOKENS = { "shell", "side", "panel", "panel2", "field", "line", "rule", "stripe", "hover", "text", "dim", "muted",
		"acc", "acct", "on", "good", "bad", "warn", "info", "tbline", "pbd" }
	for _, key in ipairs(SortedKeys(EXPECTED)) do
		local skin = SkinFormat.Parse(ReadFile("../tests/fixtures/design/skins/" .. key .. ".agio-skin"))
		local tokens = SkinFormat.Tokens(skin)
		for _, name in ipairs(TOKENS) do
			local want = EXPECTED[key][name]
			AssertTrue(want ~= nil, key .. " has the expected " .. name)
			local got = tokens[name]
			local diff = math.max(math.abs(got.r - want[1]), math.abs(got.g - want[2]), math.abs(got.b - want[3]), math.abs(got.a - want[4]))
			AssertTrue(diff < 1e-6, string.format("%s %s differs by %g", key, name, diff))
		end
	end
end)

Test("skins: an imported skin has every colour of a generated one, so no surface falls back to white", function()
	local skin = SkinFormat.Validate({ name = "Mi skin", shape = "redondeada", back = "#6ea5bc", text = "#1f1b22", accent = "#4d530d" })
	local tokens = SkinFormat.Tokens(skin)
	local missing = {}
	for id, variation in pairs(Agio.ThemeData.variations) do
		if not id:match("^own%-") then
			for name in pairs(variation.colors) do
				if tokens[name] == nil then
					missing[name] = true
				end
			end
		end
	end
	AssertEq(table.concat(SortedKeys(missing), " "), "", "the colours an imported skin lacks")
	-- The aliases of the prototype's defineSkin.
	for alias, name in pairs({ win = "shell", btp = "acc", btpl = "acc", btpt = "on", hist = "text" }) do
		for _, channel in ipairs({ "r", "g", "b", "a" }) do
			AssertEq(tokens[alias][channel], tokens[name][channel], alias .. " is " .. name .. " (" .. channel .. ")")
		end
	end
end)

Test("skins: a refresh of the picker repaints the navigation sketches with the colours on screen", function()
	WithPicker(function(picker)
		for nav, thumb in pairs(picker.navs) do
			AssertTrue(#thumb.parts > 0, nav .. " has parts")
			for _, part in ipairs(thumb.parts) do
				part.tex:SetVertexColor(1, 0, 1, 1) -- the colour of another skin
			end
		end
		picker:Refresh()
		for nav, thumb in pairs(picker.navs) do
			for i, part in ipairs(thumb.parts) do
				local r, g, b = Agio.Theme.Get(part.token)
				local got = part.tex.__vc
				AssertTrue(got.r == r and got.g == g and got.b == b, nav .. " part " .. i .. " takes " .. part.token)
			end
		end
	end)
end)

Test("skins: a tinted icon takes the skin's colour, keeps its alpha and keeps the tint when its glyph changes", function()
	local tex = NewFrame("Texture")
	function tex.GetAlpha() return 0.75 end
	local r, g, b = Agio.Theme.Get("text")
	local function AssertTint(what)
		local got = tex.__vc
		AssertTrue(got ~= nil and got.r == r and got.g == g and got.b == b, what .. ": the text colour")
		AssertEq(got.a, 0.75, what .. ": the alpha")
	end
	Agio.Theme.Icons.Bind(tex, "farm_play", { tint = "text" })
	AssertTint("first glyph")
	tex.__vc = nil
	Agio.Theme.Icons.Bind(tex, "farm_pause")
	AssertTint("second glyph")
end)

Test("skins: a name with quotes and a backslash is written escaped and read back", function()
	local skin = SkinFormat.Validate({ name = 'Ola "tu" \\ fin', shape = "sobria", back = "#101820", text = "#e0e8f0", accent = "#40a0ff" })
	AssertTrue(skin ~= nil, "the name is valid")
	local text = SkinFormat.Serialize(skin)
	local back = SkinFormat.Parse(text)
	AssertEq(back.name, 'Ola "tu" \\ fin', "the name survives the round trip")
	AssertEq(SkinFormat.Serialize(back), text, "the text is the same after the round trip")
end)

-- ------------------------------------------------------------------------------------------------- strict reading
Test("skins: a valid text is read, with its colours in lower case", function()
	local skin, reason = SkinFormat.Parse(VALID)
	AssertEq(reason, nil, "no reason")
	AssertEq(skin.name, "Prueba", "name")
	AssertEq(skin.shape, "recta", "shape")
	AssertEq(skin.back, "#101820", "back")
	local upper = SkinFormat.Parse((VALID:gsub("#101820", "#10182A")))
	AssertEq(upper and upper.back, "#10182a", "upper-case colours are read in lower case")
end)

Test("skins: a wrong text is refused with its reason", function()
	local cases = {
		{ text = string.rep("x", 401), reason = "size" },
		{ text = "not json", reason = "format" },
		{ text = (VALID:gsub('"version":1', '"version":2')), reason = "format" },
		{ text = (VALID:gsub('"format":"agio%-skin"', '"format":"other"')), reason = "format" },
		{ text = (VALID:gsub(',"accent":"#40a0ff"', ',"accent":"#40a0ff","extra":1')), reason = "format" },
		{ text = (VALID:gsub(',"accent":"#40a0ff"', "")), reason = "format" },
		{ text = (VALID:gsub('"name":"Prueba"', '"name":"   "')), reason = "name" },
		{ text = (VALID:gsub('"name":"Prueba"', '"name":"' .. string.rep("a", 31) .. '"')), reason = "name" },
		{ text = (VALID:gsub('"name":"Prueba"', '"name":"Tab\\tno"')), reason = "name" },
		{ text = (VALID:gsub('"shape":"recta"', '"shape":"cuadrada"')), reason = "shape" },
		{ text = (VALID:gsub('"back":"#101820"', '"back":"#1018"')), reason = "colour" },
		{ text = (VALID:gsub('"text":"#e0e8f0"', '"text":"blanco"')), reason = "colour" },
		{ text = (VALID:gsub('"text":"#e0e8f0"', '"text":"#101820"')), reason = "unreadable" },
	}
	for i, case in ipairs(cases) do
		local skin, reason = SkinFormat.Parse(case.text)
		AssertEq(skin, nil, "case " .. i .. " is refused")
		AssertEq(reason, case.reason, "case " .. i .. " reason")
	end
end)

Test("skins: a name of 30 characters is kept, and an accented letter counts as one", function()
	AssertTrue(SkinFormat.CleanName(string.rep("é", 30)) ~= nil, "30 accented letters are valid")
	AssertEq(SkinFormat.CleanName(string.rep("é", 31)), nil, "31 letters are refused")
end)

-- ------------------------------------------------------------------------------------------- installed and fallback
Test("skins: the nine installed colours are three per shape, the prototype's BUILT_IN", function()
	AssertEq(table.concat(Skins.Installed("sobria"), ","), "noche,oceano,burdeos", "sobria")
	AssertEq(table.concat(Skins.Installed("recta"), ","), "obsidiana,neon,ambar", "recta")
	AssertEq(table.concat(Skins.Installed("redondeada"), ","), "aurora,medianoche,jade", "redondeada")
	AssertTrue(Skins.IsInstalled("neon"), "neon is installed")
	AssertEq(Skins.IsInstalled("arena"), false, "arena is kept, not installed")
end)

Test("skins: a colour that is no longer registered falls back to the first installed of its shape", function()
	AssertEq(Skins.Fallback("own-recta-7"), "obsidiana", "an own id of recta")
	AssertEq(Skins.Fallback("own-redondeada-2"), "aurora", "an own id of redondeada")
	AssertEq(Skins.Fallback("basura"), "noche", "an unknown value reads as noche")
	AssertEq(Skins.Fallback(nil), "noche", "nil reads as noche")
end)

Test("skins: the picker shows the installed colours, the colour in use when it is a kept one, and the imported skins", function()
	local first, imported = Skins.Shown("sobria", false, "arena")
	AssertEq(table.concat(first, ","), "noche,oceano,burdeos", "without imports: installed only")
	AssertEq(#imported, 0, "without imports: no second group")
	first, imported = Skins.Shown("sobria", true, "arena")
	AssertEq(table.concat(first, ","), "noche,oceano,burdeos,arena", "the kept colour in use follows the installed ones")
	AssertEq(#imported, 0, "no imported skin of sobria")
	first = Skins.Shown("sobria", true, "bosque")
	AssertEq(table.concat(first, ","), "noche,oceano,burdeos,bosque", "the same for another kept colour")
	first = Skins.Shown("recta", true, "arena")
	AssertEq(table.concat(first, ","), "obsidiana,neon,ambar", "a colour of another shape is not added")
end)

-- ----------------------------------------------------------------------------------------- import, remove, the list
Test("skins: a kept colour's text imports it under its own id; a repeat or an installed colour's text is refused", function()
	Restoring(function()
		local kept = ReadFile("../tests/fixtures/design/skins/sobria-bosque.agio-skin")
		AssertEq(Add(kept).id, "bosque", "the kept colour keeps its id")
		AssertTrue(Skins.IsImported("bosque"), "it is now imported")
		AssertEq(Add(kept).error, "exists", "the same text again is refused")
		AssertEq(Add(Skins.Text("noche")).error, "exists", "the text of an installed colour is refused")
		AssertEq(Remove("bosque"), "noche", "removing it gives the first installed colour of its shape")
		AssertEq(Skins.IsImported("bosque"), false, "it is no longer imported")
		AssertEq(Remove("bosque"), nil, "removing it twice changes nothing")
	end)
end)

Test("skins: a new skin gets an own id, is registered with its tokens, and is removed for its installed colour", function()
	Restoring(function()
		local result = Add(VALID)
		AssertEq(result.id, "own-recta-1", "the first own skin of recta")
		local v = Agio.ThemeData.variations["own-recta-1"]
		AssertTrue(v ~= nil, "the skin is registered in the data")
		AssertEq(v.skin, "recta", "its shape")
		AssertEq(Agio.Theme.SkinOf("own-recta-1"), "recta", "the theme reads its shape")
		AssertEq(math.floor(v.colors.shell.r * 255 + 0.5), 0x10, "the back is its shell")
		AssertTrue(v.numbers ~= nil and v.enums ~= nil and v.fonts ~= nil, "the shape's data is copied from the reference")
		local list = Agio.Config.Get("uiSkins")
		AssertEq(#list, 1, "one saved record")
		AssertEq(list[1].id, "own-recta-1", "the record has the id")
		AssertEq(Skins.DisplayName("own-recta-1"), "Prueba", "the name it was imported with")
		AssertEq(Remove("own-recta-1"), "obsidiana", "the first installed colour of recta replaces it")
		AssertEq(Agio.ThemeData.variations["own-recta-1"], nil, "its colours are gone from the registry")
	end)
end)

Test("skins: a name in use is refused, whatever the colours; the limit of imported skins is kept", function()
	Restoring(function()
		AssertEq(Add('{"format":"agio-skin","version":1,"name":"Bosque","shape":"sobria","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}').error,
			"used", "the name of a kept colour is in use")
		AssertEq(Add('{"format":"agio-skin","version":1,"name":"bosque","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}').error,
			"used", "the same name in another shape, in lower case")
		for i = 1, Skins.MAX_IMPORTED do
			local text = '{"format":"agio-skin","version":1,"name":"Tema ' .. i .. '","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}'
			AssertTrue(Add(text).id ~= nil, "skin " .. i .. " is imported")
		end
		AssertEq(Add('{"format":"agio-skin","version":1,"name":"Mas","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}').error,
			"limit", "the one past the limit is refused")
		AssertEq(#Agio.Config.Get("uiSkins"), Skins.MAX_IMPORTED, "the list holds the limit")
	end)
end)

Test("skins: a saved list keeps its valid records, once each, and an own id must match its shape", function()
	local list = Skins.SanitizeList({
		{ id = "own-recta-1", name = "Uno", shape = "recta", back = "#101820", text = "#e0e8f0", accent = "#40a0ff" },
		{ id = "own-recta-1", name = "Dos", shape = "recta", back = "#101820", text = "#e0e8f0", accent = "#40a0ff" },
		{ id = "own-sobria-2", name = "Tres", shape = "recta", back = "#101820", text = "#e0e8f0", accent = "#40a0ff" },
		{ id = "own-recta-3", name = "Cuatro", shape = "recta", back = "#101820", text = "#101820", accent = "#40a0ff" },
		"basura",
		{ id = "arena", name = "Arena", shape = "sobria", back = "#f4efe6", text = "#2a2622", accent = "#b8743a" },
	})
	AssertEq(#list, 2, "two records are kept")
	AssertEq(list[1].id, "own-recta-1", "the first one of the repeated id")
	AssertEq(list[2].id, "arena", "a known colour keeps its id")
	AssertEq(#Skins.SanitizeList(nil), 0, "no list is an empty list")
end)

Test("skins: a bar in the name is doubled on screen, the client reads a single one as a colour code", function()
	Restoring(function()
		local result = Add('{"format":"agio-skin","version":1,"name":"Ro|sa","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}')
		AssertTrue(result.id ~= nil, "the name with a bar is valid")
		AssertEq(Skins.DisplayName(result.id), "Ro||sa", "the bar is doubled on screen")
		AssertEq(Agio.Theme.LookPicker.VariationLabel(result.id), "Ro||sa", "the picker shows the doubled bar")
		AssertEq(Skins.Text(result.id):find('"name":"Ro|sa"', 1, true) ~= nil, true, "the text keeps one bar")
	end)
end)

Test("skins: a colour that is no longer registered reads as the first installed colour of its shape in the theme", function()
	Restoring(function()
		Agio.Config.Set("uiVariation", "own-redondeada-9")
		AssertEq(Agio.Theme.Variation(), "aurora", "the theme falls back to aurora")
	end)
end)

Test("skins: an imported skin's dot takes the colours of the skin that has its id now", function()
	Restoring(function()
		WithPicker(function(f)
			-- What ConfigUI does on import: the imported colour is the one in use, so the picker shows its shape.
			Agio.Config.Set("uiVariation", Add('{"format":"agio-skin","version":1,"name":"Antes","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}').id)
			f:Refresh()
			local dot = f.variations["own-recta-1"]
			AssertTrue(dot ~= nil and dot.shell.__vc ~= nil, "the dot of the first skin is shown")
			AssertTrue(math.abs(dot.shell.__vc.r - 0x10 / 255) < 1e-6, "the first skin's shell is painted")
			Agio.Config.Set("uiVariation", Remove("own-recta-1"))
			local result = Add('{"format":"agio-skin","version":1,"name":"Despues","shape":"recta","back":"#2a1a0a","text":"#f0f0f0","accent":"#ff8800"}')
			AssertEq(result.id, "own-recta-1", "the second skin takes the same id")
			Agio.Config.Set("uiVariation", result.id)
			f:Refresh()
			AssertTrue(f.variations["own-recta-1"] == dot, "the same dot is reused")
			AssertTrue(math.abs(dot.shell.__vc.r - 0x2a / 255) < 1e-6, "the dot shows the second skin's shell, not the first's")
			AssertTrue(math.abs(dot.accent.__vc.g - 0x88 / 255) < 1e-6, "the dot shows the second skin's accent")
		end)
	end)
end)

end
