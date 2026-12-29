-- Core string registry: every visible text of a module is registered once under a namespace with its es and en
-- entries, and resolved with Agio.Strings.T. The language is the preference uiLanguage ("es", "en" or one of the translated
-- languages below); "auto" (the default) and any other saved value follow the client (GetLocale). Every text T returns
-- remembers its source, so a text already on screen is re-resolved when the language changes (SourceOf and Resolve, used by
-- Agio.Theme.Text.RefreshLanguage).
--
-- The translations: one file per language (addons/Agio/Locales/<lang>.lua, generated from locales/<lang>.json), loaded right
-- after this file. It calls DefineLocale(lang, true, build) once, when the translation is complete; build returns the table
-- English text -> translation, and that table is built only the first time the language is shown. A language whose file is
-- not complete calls DefineLocale(lang, false), so it is not a choice. A text with no translation shows its English.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Strings = {}
Agio.Strings = Strings

-- namespace -> key -> { en = "...", es = "...", ... }
local registry = {}

-- The translated languages (the codes of the locale files), in the order of the choices of uiLanguage.
local TRANSLATED_LANGS = { "de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW" }
local TRANSLATED = {}
for _, lang in ipairs(TRANSLATED_LANGS) do
	TRANSLATED[lang] = true
end

local LOCALE_TO_LANG = {
	enUS = "en",
	enGB = "en",
	esES = "es",
	esMX = "es",
	deDE = "de",
	frFR = "fr",
	itIT = "it",
	ptBR = "pt",
	ptPT = "pt",
	ruRU = "ru",
	koKR = "ko",
	zhCN = "zhCN",
	zhTW = "zhTW",
}

local SUPPORTED_LANGS = {
	en = true,
	es = true,
	de = true,
	fr = true,
	it = true,
	pt = true,
	ru = true,
	ko = true,
	zhCN = true,
	zhTW = true,
}

-- The language the texts are shown in, as last synced (SyncLanguage); nil before the first sync.
local applied = nil

-- The translations of the complete languages: lang -> build function (DefineLocale), and lang -> the built table (on first use).
local builders = {}
local tables = {}

---@param lang string
---@return boolean whether the language can be shown: English, Spanish, or a translated language that is complete
local function Available(lang)
	return lang == "en" or lang == "es" or builders[lang] ~= nil
end

--- Registers the translation of a language (called by the locale file, see the header). A language is complete only when
--- `complete` is true and `build` is a function that returns its table (English text -> translation).
---@param lang string one of the translated languages ("de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW")
---@param complete boolean
---@param build fun(): table<string, string>|nil
function Strings.DefineLocale(lang, complete, build)
	if not TRANSLATED[lang] then
		return
	end
	tables[lang] = nil
	if complete == true and type(build) == "function" then
		builders[lang] = build
	else
		builders[lang] = nil
	end
end

--- The table of a translated language, built on first use. A table that cannot be built is logged and shows English.
---@return table<string, string>|nil
local function TableOf(lang)
	local built = tables[lang]
	if built ~= nil then
		return built
	end
	local build = builders[lang]
	if not build then
		return nil
	end
	local ok, result = pcall(build)
	if not ok or type(result) ~= "table" then
		Agio.Log("error", "core", "strings.locale.failed", "The translation could not be built; its texts show in English", {
			language = lang,
			reason = ok and "not a table" or tostring(result),
		})
		result = {}
	end
	tables[lang] = result
	return result
end

--- The text of one value of a translation table: a string, or an object { Spanish text = translation } when the same English
--- text has several Spanish texts that take different translations. The object gives the one of the Spanish text `es` when
--- it has it, else its first translation at [1] (the fallback of the others).
---@param value any
---@param es string|nil
---@return string|nil
local function ValueOf(value, es)
	if type(value) == "string" then
		return value ~= "" and value or nil
	end
	if type(value) ~= "table" then
		return nil
	end
	local own = type(es) == "string" and value[es] or nil
	if type(own) == "string" and own ~= "" then
		return own
	end
	local first = value[1]
	if type(first) == "string" and first ~= "" then
		return first
	end
	return nil
end

--- The translation of an English text in a language, or nil when there is none. `es` is the Spanish text of the same entry,
--- which tells apart the English texts that have several translations (see ValueOf).
---@param lang string
---@param en any
---@param es any
---@return string|nil
local function TranslationIn(lang, en, es)
	if type(en) ~= "string" or lang == "en" or lang == "es" then
		return nil
	end
	local table_ = TableOf(lang)
	return ValueOf(table_ and table_[en] or nil, type(es) == "string" and es or nil)
end

--- The translation of an English text in the language shown, or nil (English and Spanish have none, and a text with no
--- translation yet has none). Used for the texts of the client's own and of the inline `{ en = ... }` tables.
---@param en any
---@return string|nil
function Strings.Localized(en)
	return TranslationIn(Strings.Lang(), en)
end

--- The text of a { es = ..., en = ... } table (a table read directly, not through T) in the language shown: its own entry for
--- that language, else the translation of its English text (the one of its Spanish text when there are several), else the
--- English, else the Spanish. nil for a non-table.
---@param tbl any
---@return string|nil
function Strings.Pick(tbl)
	if type(tbl) ~= "table" then
		return nil
	end
	local lang = Strings.Lang()
	local own = tbl[lang]
	if type(own) == "string" and own ~= "" then
		return own
	end
	local translated = TranslationIn(lang, tbl.en, tbl.es)
	if translated then
		return translated
	end
	if type(tbl.en) == "string" then
		return tbl.en
	end
	return tbl.es
end

--- The languages the player can choose for uiLanguage, after "auto": Spanish and English, then each translated language that
--- is complete (the choices list does not show a language before its translation is complete).
---@return string[]
function Strings.LanguageChoices()
	local out = { "es", "en" }
	for _, lang in ipairs(TRANSLATED_LANGS) do
		if builders[lang] then
			out[#out + 1] = lang
		end
	end
	return out
end

---@return string language code ("en", "es", "de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW")
function Strings.Lang()
	local saved = (Agio.Config and Agio.Config.Get) and Agio.Config.Get("uiLanguage") or nil
	if type(saved) == "string" and SUPPORTED_LANGS[saved] and Available(saved) then
		return saved
	end
	local locale = (type(_G.GetLocale) == "function") and _G.GetLocale() or nil
	if type(locale) == "string" then
		local mapped = LOCALE_TO_LANG[locale]
		if mapped and Available(mapped) then
			return mapped
		end
		if locale:sub(1, 2):lower() == "es" then
			return "es"
		end
	end
	return "en"
end

--- Marks the current language as the one the texts are shown in. Returns the new language when it differs from the one
--- applied last (the caller emits LANGUAGE_CHANGED), or nil when nothing changed.
---@return string|nil
function Strings.SyncLanguage()
	local lang = Strings.Lang()
	if lang == applied then
		return nil
	end
	applied = lang
	return lang
end

-- The source of the latest text T returned for each text: text -> { namespace, key, n, args }. A text on screen is bound to
-- the source of the T call that set it (Agio.Theme.Text), so a change of language re-resolves that key and no other. The
-- latest call wins for a text that two keys share. Bounded: past MAX_SOURCES texts the table restarts (logged once); a
-- text set later from an older call is then not bound and keeps its language.
local lastSource = {}
local sourceCount = 0
local MAX_SOURCES = 20000
local sourceCapWarned = false

local function RememberSource(namespace, key, text, n, args)
	if sourceCount >= MAX_SOURCES and lastSource[text] == nil then
		if not sourceCapWarned then
			sourceCapWarned = true
			Agio.Log("warn", "core", "strings.sources_full", "Too many texts remembered for the language change", {
				limit = MAX_SOURCES,
			})
		end
		lastSource = {}
		sourceCount = 0
	end
	if lastSource[text] == nil then
		sourceCount = sourceCount + 1
	end
	lastSource[text] = { namespace = namespace, key = key, n = n, args = args or {} }
end

--- The source that produced `text`: the latest T call that returned it. nil when no T call returned it.
---@param text string
---@return table|nil source { namespace, key, n, args }
function Strings.SourceOf(text)
	return lastSource[text]
end

--- The text of a source in the current language (resolved with the arguments it was made with).
---@param source table a source from SourceOf
---@return string
function Strings.Resolve(source)
	return Strings.T(source.namespace, source.key, unpack(source.args, 1, source.n))
end

--- A function that gives `text` in the current language, for a caller that keeps a translated text in its state and writes it
--- again later (inside a composed text, see Agio.Theme.Text.SetComposed). A T text is resolved from its source; any other text
--- is returned as it is. Call it right after the T call that produced the text.
---@param text string
---@return fun(): string
function Strings.Live(text)
	local source = lastSource[text]
	if source then
		return function()
			return Strings.Resolve(source)
		end
	end
	return function()
		return text
	end
end

-- Registers (or extends) a namespace. tbl[key] = { es = "...", en = "..." }.
---@param namespace string
---@param tbl table<string, { es: string?, en: string? }>
function Strings.Register(namespace, tbl)
	if type(namespace) ~= "string" or namespace == "" or type(tbl) ~= "table" then
		Agio.Log("warn", "core", "strings.register.invalid", "Strings.Register needs a namespace and a table", {
			namespace = tostring(namespace),
		})
		return
	end
	local ns = registry[namespace]
	if type(ns) ~= "table" then
		ns = {}
		registry[namespace] = ns
	end
	for key, entry in pairs(tbl) do
		if type(key) == "string" and type(entry) == "table" then
			local target = ns[key]
			if type(target) ~= "table" then
				target = {}
				ns[key] = target
			end
			for lang, val in pairs(entry) do
				if type(lang) == "string" and type(val) == "string" then
					target[lang] = val
				end
			end
		end
	end
end

--- Registers community/CurseForge translations for a WoW locale (e.g. "deDE", "frFR", "ptBR", "koKR", "zhCN").
--- Accepts either flat "namespace.key" = "text" or nested [namespace] = { [key] = "text" }.
---@param locale string
---@param translations table
function Strings.RegisterLocale(locale, translations)
	if type(locale) ~= "string" or type(translations) ~= "table" then
		return
	end
	local lang = LOCALE_TO_LANG[locale] or (SUPPORTED_LANGS[locale] and locale) or nil
	if not lang then
		Agio.Log("warn", "core", "strings.locale.invalid", "Unknown locale for RegisterLocale", {
			locale = tostring(locale),
		})
		return
	end
	for k, v in pairs(translations) do
		if type(k) == "string" and type(v) == "string" then
			local namespace, key = k:match("^([^%.]+)%.(.+)$")
			if namespace and key then
				local ns = registry[namespace]
				if type(ns) ~= "table" then
					ns = {}
					registry[namespace] = ns
				end
				local target = ns[key]
				if type(target) ~= "table" then
					target = {}
					ns[key] = target
				end
				target[lang] = v
			end
		elseif type(k) == "string" and type(v) == "table" then
			local ns = registry[k]
			if type(ns) ~= "table" then
				ns = {}
				registry[k] = ns
			end
			for key, text in pairs(v) do
				if type(key) == "string" and type(text) == "string" then
					local target = ns[key]
					if type(target) ~= "table" then
						target = {}
						ns[key] = target
					end
					target[lang] = text
				end
			end
		end
	end
end

--- The keys registered under a namespace, sorted (a fresh list). For the catalog checks of the tests.
---@param namespace string
---@return string[]
function Strings.Keys(namespace)
	local out = {}
	local ns = registry[namespace]
	if type(ns) == "table" then
		for key in pairs(ns) do
			out[#out + 1] = key
		end
	end
	table.sort(out)
	return out
end

--- The namespaces that have registered texts, sorted (a fresh list). For the catalog checks of the tests.
---@return string[]
function Strings.Namespaces()
	local out = {}
	for name in pairs(registry) do
		out[#out + 1] = name
	end
	table.sort(out)
	return out
end

--- The es and en texts registered for a key, as a copy: { es = "...", en = "..." }, or nil when the key is not registered.
---@param namespace string
---@param key string
---@return { es: string?, en: string? }|nil
function Strings.Entry(namespace, key)
	local ns = registry[namespace]
	local entry = type(ns) == "table" and ns[key] or nil
	if type(entry) ~= "table" then
		return nil
	end
	return { es = entry.es, en = entry.en }
end

-- Resolves a text in the client language. Falls back to the other language when one is missing, and to the key
-- itself when the namespace or key is unknown. Extra arguments are applied with string.format; a format error
-- returns the template unchanged and is logged.
---@param namespace string
---@param key string
---@return string
function Strings.T(namespace, key, ...)
	local ns = registry[namespace]
	local entry = type(ns) == "table" and ns[key] or nil
	if type(entry) ~= "table" then
		Agio.Log("debug", "core", "strings.missing", "No text registered for key", {
			namespace = tostring(namespace),
			key = tostring(key),
		})
		return tostring(key)
	end
	local lang = Strings.Lang()
	local text = entry[lang]
	if type(text) ~= "string" then
		text = TranslationIn(lang, entry.en, entry.es) or entry.en or entry.es
	end
	if type(text) ~= "string" then
		return tostring(key)
	end
	local n = select("#", ...)
	if n == 0 then
		RememberSource(namespace, key, text, 0, nil)
		return text
	end
	local ok, formatted = pcall(string.format, text, ...)
	if not ok then
		Agio.Log("warn", "core", "strings.format", "Could not format text; returning the template", {
			namespace = namespace,
			key = key,
			reason = tostring(formatted),
		})
		RememberSource(namespace, key, text, 0, nil)
		return text
	end
	RememberSource(namespace, key, formatted, n, { ... })
	return formatted
end

-- ---------------------------------------------------------------------------
-- Client globals: the client's own localized texts (GlobalStrings), read by name so no text is fixed in the code.
-- A missing global is logged once (warn) and matches nothing. Callers build what they match once, at load.
-- ---------------------------------------------------------------------------

local missingWarned = {}

-- The client's text of a global, or nil when the global is missing or is not a string (logged once per name).
---@param globalName string
---@return string|nil
function Strings.ClientText(globalName)
	local text = _G[globalName]
	if type(text) == "string" and text ~= "" then
		return text
	end
	if not missingWarned[globalName] then
		missingWarned[globalName] = true
		Agio.Log("warn", "core", "strings.client_missing", "Client global is missing; its text cannot be matched", {
			global = tostring(globalName),
		})
	end
	return nil
end

-- Lua pattern characters that a literal text must escape.
local MAGIC = "[%^%$%(%)%%%.%[%]%*%+%-%?]"

-- Converts a client format string into an unanchored Lua pattern: every magic character of the text is escaped,
-- %s becomes a capture (.+), %d a capture of an integer, and a positional %1$s / %2$d the same captures. The captures
-- come back in the order they appear in the text. Any other % sequence is taken literally.
---@param fmt string
---@return string
local function FormatToPattern(fmt)
	local out = {}
	local i, n = 1, #fmt
	while i <= n do
		local c = fmt:sub(i, i)
		if c == "%" then
			local placeholder = fmt:match("^%d+%$[sd]", i + 1) or fmt:match("^[sd]", i + 1)
			if placeholder then
				local spec = placeholder:sub(-1)
				out[#out + 1] = (spec == "d") and "(%-?%d+)" or "(.+)"
				i = i + 1 + #placeholder
			elseif fmt:sub(i + 1, i + 1) == "%" then
				out[#out + 1] = "%%"
				i = i + 2
			else
				out[#out + 1] = "%%"
				i = i + 1
			end
		else
			out[#out + 1] = c:find(MAGIC) and ("%" .. c) or c
			i = i + 1
		end
	end
	return table.concat(out)
end

-- The Lua pattern that matches a client format global (for example ERR_AUCTION_WON_S = "You won an auction for %s.").
-- Its single capture is the value of the placeholder. nil when the global is missing (see ClientText).
-- Anchor it with "^" and "$" when the whole text must match.
---@param globalName string
---@return string|nil
function Strings.ClientPattern(globalName)
	local fmt = Strings.ClientText(globalName)
	if not fmt then
		return nil
	end
	return FormatToPattern(fmt)
end

-- Case and accent fold of a text, for lookups by name (never for identity: Core/Characters owns that). ASCII case is
-- string.lower; the Latin-1 letters with accents (UTF-8 C3 xx) are one table lookup on the second byte, so the fold is
-- one lower and two gsubs. Trims and collapses spaces. Used by the item name index (Agio.ItemCatalog.FindByName).
local ACCENT_FOLD = {}
do
	-- second byte of each UTF-8 C3 xx letter: the capital block (0x80-0x9F) and the small block (0xA0-0xBF) alike
	local letters = {
		[0x80] = "a", [0x81] = "a", [0x82] = "a", [0x83] = "a", [0x84] = "a", [0x85] = "a",
		[0x87] = "c", [0x88] = "e", [0x89] = "e", [0x8A] = "e", [0x8B] = "e",
		[0x8C] = "i", [0x8D] = "i", [0x8E] = "i", [0x8F] = "i", [0x91] = "n",
		[0x92] = "o", [0x93] = "o", [0x94] = "o", [0x95] = "o", [0x96] = "o",
		[0x99] = "u", [0x9A] = "u", [0x9B] = "u", [0x9C] = "u", [0x9D] = "y",
	}
	for byte, letter in pairs(letters) do
		ACCENT_FOLD[string.char(byte)] = letter
		ACCENT_FOLD[string.char(byte + 0x20)] = letter
	end
	ACCENT_FOLD[string.char(0xBF)] = "y" -- small y with diaeresis (U+00FF)
end

---@param text any
---@return string|nil folded lower case, accents removed, single spaces, trimmed; nil for a non-string
function Strings.Fold(text)
	if type(text) ~= "string" then
		return nil
	end
	local folded = string.gsub(string.lower(text), "\195([\128-\191])", ACCENT_FOLD)
	folded = string.gsub(folded, "%s+", " ")
	return (string.match(folded, "^ ?(.-) ?$"))
end
