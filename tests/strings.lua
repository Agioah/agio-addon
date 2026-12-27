-- Offline tests for the core string registry (Agio/Core/Strings.lua): es and en resolution from GetLocale,
-- string.format arguments, the fallback to the other language, unknown keys and namespaces, and a failing format.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/strings.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local S = Agio.Strings
	assert(S, "strings: Agio.Strings must be loaded first")

	-- Runs fn with GetLocale returning the given locale, then restores the previous client function.
	local function WithLocale(locale, fn)
		local previous = _G.GetLocale
		_G.GetLocale = function()
			return locale
		end
		local ok, err = pcall(fn)
		_G.GetLocale = previous
		if not ok then
			error(err, 0)
		end
	end

	S.Register("strings_test", {
		plain = { es = "Sí", en = "Yes" },
		greet = { es = "Hola %s, tienes %d oros", en = "Hello %s, you have %d gold" },
		only_en = { en = "English only" },
		only_es = { es = "Solo español" },
	})

	Test("Strings: resolves supported WoW locales and falls back to en for missing translations or unknown locales", function()
		WithLocale("esMX", function()
			AssertEq(S.Lang(), "es", "esMX is Spanish")
			AssertEq(S.T("strings_test", "plain"), "Sí", "es entry")
		end)
		WithLocale("enUS", function()
			AssertEq(S.Lang(), "en", "enUS is English")
			AssertEq(S.T("strings_test", "plain"), "Yes", "en entry")
		end)
		-- de is a translated language, but its file is not complete yet: it is not shown, so the texts stay English.
		WithLocale("deDE", function()
			AssertEq(S.Lang(), "en", "deDE reads as en until de has a complete translation")
			AssertEq(S.T("strings_test", "plain"), "Yes", "a language without a translation shows the English")
		end)
		WithLocale("xxXX", function()
			AssertEq(S.Lang(), "en", "unknown locale falls back to en")
			AssertEq(S.T("strings_test", "plain"), "Yes", "en entry for unknown locale")
		end)
	end)

	Test("Strings: Lang defaults to en when GetLocale is not available", function()
		local previous = _G.GetLocale
		_G.GetLocale = nil
		local ok, err = pcall(function()
			AssertEq(S.Lang(), "en", "no GetLocale means English")
			AssertEq(S.T("strings_test", "plain"), "Yes", "en entry without GetLocale")
		end)
		_G.GetLocale = previous
		if not ok then
			error(err, 0)
		end
	end)

	Test("Strings: string.format arguments are applied in the client language", function()
		WithLocale("esES", function()
			AssertEq(S.T("strings_test", "greet", "Ana", 12), "Hola Ana, tienes 12 oros", "es with args")
		end)
		WithLocale("enGB", function()
			AssertEq(S.T("strings_test", "greet", "Ana", 12), "Hello Ana, you have 12 gold", "en with args")
		end)
	end)

	Test("Strings: a missing language falls back to the other one", function()
		WithLocale("esMX", function()
			AssertEq(S.T("strings_test", "only_en"), "English only", "es missing, en used")
		end)
		WithLocale("enUS", function()
			AssertEq(S.T("strings_test", "only_es"), "Solo español", "en missing, es used")
		end)
	end)

	Test("Strings: an unknown key returns the key", function()
		WithLocale("esMX", function()
			AssertEq(S.T("strings_test", "no.such.key"), "no.such.key", "unknown key returns the key")
		end)
	end)

	Test("Strings: a missing namespace returns the key", function()
		WithLocale("esMX", function()
			AssertEq(S.T("namespace_never_registered", "plain"), "plain", "missing namespace returns the key")
		end)
	end)

	Test("Strings: a format error returns the template instead of raising", function()
		S.Register("strings_test", {
			bad = { es = "Cuenta %d", en = "Count %d" },
		})
		local result
		WithLocale("enUS", function()
			local ok, value = pcall(S.T, "strings_test", "bad", "not-a-number")
			AssertEq(ok, true, "T must not raise on a bad format argument")
			result = value
		end)
		AssertEq(result, "Count %d", "the template is returned unchanged")
	end)

	Test("Strings: Register extends a namespace and replaces a key", function()
		S.Register("strings_test_extend", { a = { es = "uno", en = "one" } })
		S.Register("strings_test_extend", { b = { es = "dos", en = "two" } })
		S.Register("strings_test_extend", { a = { es = "primero", en = "first" } })
		WithLocale("esMX", function()
			AssertEq(S.T("strings_test_extend", "a"), "primero", "a key is replaced")
			AssertEq(S.T("strings_test_extend", "b"), "dos", "earlier keys are kept")
		end)
	end)

	Test("Strings: Register ignores an invalid namespace or table", function()
		local ok = pcall(S.Register, "", { x = { es = "x", en = "x" } })
		AssertEq(ok, true, "an empty namespace does not raise")
		ok = pcall(S.Register, "strings_test_invalid", "not a table")
		AssertEq(ok, true, "a non-table does not raise")
		WithLocale("enUS", function()
			AssertEq(S.T("strings_test_invalid", "x"), "x", "nothing was registered")
		end)
	end)
end
