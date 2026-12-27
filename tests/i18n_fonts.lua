-- Offline tests for the fonts of the translated languages (Agio/UI/Theme/Fonts.lua, issue #147): Russian takes the full
-- Bold files instead of the spaced subsets that lack Cyrillic; Korean and Chinese take the client's own font for the script,
-- with the sizes of the other languages. Loaded by tests/run.lua:
--   assert(loadfile("../tests/i18n_fonts.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme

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
end
