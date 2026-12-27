-- Offline tests for the translated languages (locale files, Strings.DefineLocale, Strings.Localized, Strings.Pick and the
-- choices of uiLanguage), with a small fake language in place of a real translation. A language is shown only when its
-- file is complete; its table is built on first use; a text without a translation shows its English; a change of the
-- language takes effect at once (no reload). Loaded by tests/run.lua:
--   assert(loadfile("../tests/i18n_locales.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local S = Agio.Strings
	assert(S, "i18n_locales: Agio.Strings must be loaded first")
	-- Read now: the harness seals loadfile before the tests run.
	local readLocaleFile = loadfile

	-- Runs fn with GetLocale returning the given locale, then restores the previous client function.
	local function WithLocale(locale, fn)
		local prev = _G.GetLocale
		_G.GetLocale = function()
			return locale
		end
		local ok, err = pcall(fn)
		_G.GetLocale = prev
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the uiLanguage preference set to `value`, then puts "auto" back.
	local function WithPreference(value, fn)
		local prev = Agio.Config.Get("uiLanguage")
		Agio.Config.Set("uiLanguage", value)
		local ok, err = pcall(fn)
		Agio.Config.Set("uiLanguage", prev or "auto")
		if not ok then
			error(err, 0)
		end
	end

	-- A registered key with an Spanish, an English and (for the fake language) a French text.
	S.Register("i18n_test", {
		hello = { es = "Hola", en = "Hello" },
		count = { es = "%d objetos", en = "%d items" },
		only_english = { es = "Solo español", en = "English only" },
	})

	-- The fake French: a complete table of two texts. It is built once; `builds` counts the calls.
	local builds = 0
	local FAKE_FRENCH = {
		["Hello"] = "Bonjour",
		["%d items"] = "%d objets",
	}
	local function DefineFrench()
		builds = 0
		S.DefineLocale("fr", true, function()
			builds = builds + 1
			return FAKE_FRENCH
		end)
	end
	local function Undefine()
		S.DefineLocale("fr", false)
	end

	Test("i18n: a language whose file is not complete is not a choice and its locale shows English", function()
		Undefine()
		AssertEq(table.concat(S.LanguageChoices(), ","), "es,en", "only Spanish and English are choices")
		WithLocale("frFR", function()
			AssertEq(S.Lang(), "en", "frFR reads as en without a complete file")
			AssertEq(S.T("i18n_test", "hello"), "Hello", "the English text")
		end)
	end)

	Test("i18n: a complete translated language is a choice, shown for its client, with its texts translated", function()
		DefineFrench()
		local ok, err = pcall(function()
			AssertEq(table.concat(S.LanguageChoices(), ","), "es,en,fr", "the choices follow the complete files")
			WithLocale("frFR", function()
				AssertEq(S.Lang(), "fr", "frFR reads as fr")
				AssertEq(S.T("i18n_test", "hello"), "Bonjour", "the translated text")
				AssertEq(S.T("i18n_test", "count", 3), "3 objets", "the arguments are applied to the translation")
				AssertEq(S.T("i18n_test", "only_english"), "English only", "a text with no translation shows its English")
				AssertEq(S.Localized("Hello"), "Bonjour", "Localized gives the translation of an English text")
				AssertEq(S.Localized("Not a text"), nil, "Localized gives nil for a text with no translation")
			end)
		end)
		Undefine()
		if not ok then
			error(err, 0)
		end
	end)

	Test("i18n: the table of a language is built once, on first use", function()
		DefineFrench()
		local ok, err = pcall(function()
			WithLocale("frFR", function()
				S.T("i18n_test", "hello")
				S.T("i18n_test", "count", 2)
				S.Localized("Hello")
			end)
			AssertEq(builds, 1, "built once for many texts")
		end)
		Undefine()
		if not ok then
			error(err, 0)
		end
	end)

	Test("i18n: a language that is defined as not complete again is removed from the choices and shows English", function()
		DefineFrench()
		Undefine()
		AssertEq(table.concat(S.LanguageChoices(), ","), "es,en", "not complete again: not a choice")
		WithLocale("frFR", function()
			AssertEq(S.T("i18n_test", "hello"), "Hello", "shows English")
		end)
	end)

	Test("i18n: a change of the language takes effect at once, with no reload", function()
		DefineFrench()
		local ok, err = pcall(function()
			WithLocale("enUS", function()
				WithPreference("fr", function()
					AssertEq(S.Lang(), "fr", "the saved language wins over the client")
					AssertEq(S.T("i18n_test", "hello"), "Bonjour", "the saved language is shown")
				end)
				WithPreference("auto", function()
					AssertEq(S.T("i18n_test", "hello"), "Hello", "auto follows the client again (English)")
				end)
			end)
		end)
		Undefine()
		if not ok then
			error(err, 0)
		end
	end)

	Test("i18n: a saved language that is not complete reads as auto", function()
		Undefine()
		WithLocale("frFR", function()
			WithPreference("fr", function()
				AssertEq(S.Lang(), "en", "fr without a complete file follows the client (English here)")
			end)
		end)
	end)

	Test("i18n: Pick reads an inline { es, en } table in the language shown", function()
		DefineFrench()
		local ok, err = pcall(function()
			local tbl = { es = "Lista", en = "List" }
			WithLocale("frFR", function()
				AssertEq(S.Pick(tbl), "List", "no French translation of List: English")
				local withFrench = { es = "Lista", en = "Hello" }
				AssertEq(S.Pick(withFrench), "Bonjour", "a translated English text in French")
				AssertEq(S.Pick({ es = "Solo" }), "Solo", "without English, Spanish")
				AssertEq(S.Pick("text"), nil, "a non-table gives nil")
			end)
			WithLocale("esES", function()
				AssertEq(S.Pick({ es = "Lista", en = "List" }), "Lista", "Spanish reads its own entry")
			end)
		end)
		Undefine()
		if not ok then
			error(err, 0)
		end
	end)

	Test("i18n: a translation that cannot be built shows English and does not raise", function()
		S.DefineLocale("fr", true, function()
			error("broken translation file")
		end)
		local ok, err = pcall(function()
			WithLocale("frFR", function()
				AssertEq(S.T("i18n_test", "hello"), "Hello", "English when the table cannot be built")
			end)
		end)
		Undefine()
		if not ok then
			error(err, 0)
		end
	end)

	Test("i18n: an unknown language code is ignored and a locale of the game without a file keeps English", function()
		S.DefineLocale("xx", true, function()
			return {}
		end)
		AssertEq(table.concat(S.LanguageChoices(), ","), "es,en", "xx is not a translated language")
		WithLocale("xxXX", function()
			AssertEq(S.Lang(), "en", "an unknown locale reads as en")
		end)
	end)

	Test("i18n: the generated locale files register German, Italian, Portuguese, Russian and Korean as complete (offered) and the others as not complete", function()
		local loaded = {}
		for _, code in ipairs({ "de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW" }) do
			local chunk = assert(readLocaleFile("Agio/Locales/" .. code .. ".lua"))
			chunk()
			loaded[#loaded + 1] = code
		end
		AssertEq(#loaded, 8, "eight locale files")
		AssertEq(table.concat(S.LanguageChoices(), ","), "es,en,de,it,pt,ru,ko", "de, it, pt, ru and ko are complete at 95 % or more, the others are not a choice")
		WithLocale("deDE", function()
			AssertEq(S.Lang(), "de", "deDE reads as de, which is complete")
		end)
		WithLocale("frFR", function()
			AssertEq(S.Lang(), "en", "frFR reads as en, which is not complete yet")
		end)
	end)

	Test("i18n: a text with several Spanish texts takes the translation of its own Spanish text, else the first one", function()
		S.Register("i18n_several", {
			greet = { es = "Buenas", en = "Hello" },
			other = { es = "Qué tal", en = "Hello" },
			unknown = { es = "Sin traducir", en = "Hello" },
		})
		-- The shape luaFileOf writes: the first translation at [1], each one by its Spanish text.
		S.DefineLocale("fr", true, function()
			return { Hello = { "Bonjour", Buenas = "Salut", ["Qué tal"] = "Ça va" } }
		end)
		local ok, err = pcall(function()
			WithLocale("frFR", function()
				WithPreference("auto", function()
					AssertEq(S.T("i18n_several", "greet"), "Salut", "the Spanish text of the entry picks its translation")
					AssertEq(S.T("i18n_several", "other"), "Ça va", "each Spanish text has its own")
					AssertEq(S.T("i18n_several", "unknown"), "Bonjour", "a Spanish text with none falls back to the first")
					AssertEq(S.Localized("Hello"), "Bonjour", "Localized has no Spanish text to choose by: the first")
					AssertEq(S.Pick({ es = "Buenas", en = "Hello" }), "Salut", "Pick chooses by the Spanish text too")
				end)
			end)
		end)
		Undefine()
		if not ok then error(err, 0) end
	end)

	Test("i18n: the settings search finds a keyword by the words of the language shown too", function()
		S.DefineLocale("fr", true, function()
			return { ["accent colour color buttons selected"] = "accent couleur" }
		end)
		local ok, err = pcall(function()
			WithLocale("frFR", function()
				WithPreference("auto", function()
					local words = Agio.UI.ConfigWindow.KeywordsOf("cfg_kw_accent")
					AssertTrue(words:find("acento color", 1, true) ~= nil, "the Spanish words are still searched")
					AssertTrue(words:find("accent colour", 1, true) ~= nil, "and the English ones")
					AssertTrue(words:find("accent couleur", 1, true) ~= nil, "and the words of the language shown")
				end)
			end)
		end)
		Undefine()
		if not ok then error(err, 0) end
	end)
end
