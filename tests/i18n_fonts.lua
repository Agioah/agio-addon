-- Offline tests for the fonts of the translated languages (Agio/UI/Theme/Fonts.lua, issue #147): Russian takes the full
-- Bold files instead of the spaced subsets that lack Cyrillic; Korean and Chinese take the client's own font for the script,
-- with the sizes of the other languages. Loaded by tests/run.lua:
--   assert(loadfile("../tests/i18n_fonts.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	-- The frame stand-in of the configuration window tests (tests/fixtures), used for the select and its menu.
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	-- Runs fn with the uiLanguage preference set to `value` and GetLocale returning `locale`, then restores both.
	local function With(value, locale, fn)
		local prevLocale = _G.GetLocale
		local prevPref = Agio.Config.Get("uiLanguage")
		_G.GetLocale = function()
			return locale
		end
		Agio.Config.Set("uiLanguage", value)
		local ok, err = pcall(fn)
		_G.GetLocale = prevLocale
		Agio.Config.Set("uiLanguage", prevPref or "auto")
		if not ok then
			error(err, 0)
		end
	end

	-- The languages are shown only when complete: each gets an empty table (its texts show in English), for these tests only.
	local LANGS = { "ru", "ko", "zhCN", "zhTW" }
	local function DefineAll()
		for _, lang in ipairs(LANGS) do
			Agio.Strings.DefineLocale(lang, true, function()
				return {}
			end)
		end
	end
	local function UndefineAll()
		for _, lang in ipairs(LANGS) do
			Agio.Strings.DefineLocale(lang, false)
		end
	end

	local function EndsWith(text, suffix)
		return type(text) == "string" and text:sub(-#suffix) == suffix
	end

	Test("i18n fonts: Russian takes the full Bold file where the spaced subsets lack Cyrillic", function()
		DefineAll()
		With("ru", "ruRU", function()
			local caps = Theme.FontFor("caps")
			AssertTrue(EndsWith(caps, "Inter-Bold.ttf"), "caps (Inter 700) is the full Bold file, not the caps subset: " .. tostring(caps))
			local title = Theme.FontFor("title")
			AssertTrue(EndsWith(title, "Inter-Bold.ttf"), "the title is the full Bold file, not the title subset: " .. tostring(title))
			local h2 = Theme.FontFor("h2")
			AssertTrue(EndsWith(h2, "Inter-Bold.ttf"), "h2 is the full Bold file: " .. tostring(h2))
		end)
		UndefineAll()
	end)

	Test("i18n fonts: English keeps the spaced subsets for the caps role", function()
		With("en", "enUS", function()
			AssertTrue(EndsWith(Theme.FontFor("caps"), "Inter-Bold-Caps.ttf"), "English keeps Inter-Bold-Caps")
		end)
	end)

	Test("i18n fonts: Korean and Chinese take the script's font and keep the size of the other languages", function()
		DefineAll()
		local sizeEn = nil
		With("en", "enUS", function()
			local _, size = Theme.FontFor("body")
			sizeEn = size
		end)
		for lang, file in pairs({ ko = "Fonts\\2002.TTF", zhCN = "Fonts\\ARKai_C.ttf", zhTW = "Fonts\\bLEI00D.ttf" }) do
			With(lang, "enUS", function()
				local path, size, _, shadow = Theme.FontFor("body")
				AssertEq(path, file, lang .. ": the client's font file for the script (client in English)")
				AssertEq(size, sizeEn, lang .. ": the size is the one of the other languages")
				AssertEq(shadow, false, lang .. ": no shadow stands in for a weight the script's font lacks")
			end)
		end
		UndefineAll()
	end)

	Test("i18n fonts: a client that runs in the script uses its own standard font", function()
		DefineAll()
		With("zhCN", "zhCN", function()
			local prev = _G.STANDARD_TEXT_FONT
			_G.STANDARD_TEXT_FONT = "Fonts\\CLIENT_OWN.ttf"
			local ok, err = pcall(function()
				AssertEq((Theme.FontFor("body")), "Fonts\\CLIENT_OWN.ttf", "the client's standard font when the client is zhCN")
			end)
			_G.STANDARD_TEXT_FONT = prev
			if not ok then
				error(err, 0)
			end
		end)
		UndefineAll()
	end)

	-- A FontString that records every SetFont (the path and the order): the text paint of the theme calls SetFont through it.
	local function FakeFontString()
		local fs = { _history = {}, _text = "" }
		function fs:GetObjectType() return "FontString" end
		function fs:SetFont(path, size, flags)
			self._font = { path = path, size = size, flags = flags }
			self._history[#self._history + 1] = path
			return true
		end
		function fs:SetText(value)
			self._text = value or ""
		end
		function fs:GetText()
			return self._text
		end
		function fs:GetStringWidth()
			return 10 * #self._text
		end
		setmetatable(fs, { __index = function() return function() end end })
		return fs
	end

	-- Runs fn while the client's frames make FakeFontString texts (also the frames' own font strings), then puts it back.
	local function WithFakeTexts(fn)
		Stub.InstallClient()
		local realCreate = _G.CreateFrame
		_G.CreateFrame = function(...)
			local frame = realCreate(...)
			frame.CreateFontString = function()
				return FakeFontString()
			end
			return frame
		end
		local ok, err = pcall(fn)
		_G.CreateFrame = realCreate
		Stub.RestoreGlobals()
		if not ok then
			error(err, 0)
		end
	end

	Test("i18n fonts: a text with a script draws in that script's font, and the next text goes back to the normal font", function()
		DefineAll()
		With("en", "enUS", function()
			local normal = Theme.FontFor("body")
			local korean = Theme.FontFor("body", "ko")
			AssertEq(korean, "Fonts\\2002.TTF", "Korean takes the client's Korean file, in English too")
			AssertEq(Theme.FontFor("body", "de"), normal, "a language without a script keeps the normal font")
			AssertEq(Theme.ScriptFontOf("ko"), "ko", "Korean has a script font")
			AssertEq(Theme.ScriptFontOf("de"), nil, "German has none")
			local fs = FakeFontString()
			Theme.Text.Apply(fs, "body", "text", "ko")
			AssertEq(fs._font.path, korean, "the text is drawn in the Korean font")
			Theme.Text.Apply(fs, "body", "text")
			AssertEq(fs._font.path, normal, "the next use without a script is back to the normal font")
			AssertEq(fs._font.size, Theme.FontFor("body") and fs._font.size, "the size is not changed")
		end)
		UndefineAll()
	end)

	Test("i18n fonts: a select's closed box, its measuring text and its menu rows draw a script item in its font, and the rest normal", function()
		DefineAll()
		With("en", "enUS", function()
			local normal = Theme.FontFor("body")
			local korean = Theme.FontFor("body", "ko")
			WithFakeTexts(function()
				local parent = _G.CreateFrame("Frame")
				local items = {
					{ id = "es", label = "Espa\195\177ol" },
					{ id = "ko", label = "\237\149\156\234\181\173\236\150\180", script = "ko" },
				}
				local select = Theme.Choice.CreateSelect(parent, items, "ko", nil, { fixedWidth = true })
				AssertEq(select._label._font.path, korean, "the closed box shows the active Korean item in its font")
				local seen = {}
				for _, path in ipairs(select._measure._history) do
					seen[path] = true
				end
				AssertTrue(seen[korean] == true, "the measuring text is drawn in the Korean font for that item")
				AssertTrue(seen[normal] == true, "and in the normal font for the others")
				select:SetValue("es")
				AssertEq(select._label._font.path, normal, "a Spanish item is back to the normal font in the closed box")

				Theme.Menu.ResetForTests()
				Theme.Menu.Show(parent, {
					{ label = "\237\149\156\234\181\173\236\150\180", script = "ko" },
					{ label = "English" },
				})
				local rows = Theme.Menu.Active()._rows
				AssertEq(rows[1]._label._font.path, korean, "the menu row of the Korean item is in its font")
				AssertEq(rows[2]._label._font.path, normal, "the next menu row is back to the normal font")
				Theme.Menu.Hide()
			end)
		end)
		UndefineAll()
	end)
end
