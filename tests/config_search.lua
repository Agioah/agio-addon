-- Offline tests for the settings search (issue #19): the matching of a question (ConfigWindow.MatchQuery), the index of the
-- options (every row of every listed page, built again after a change), the dropdown under the search box, the full results
-- page ("See all") and the pick of a result (its page is shown, the row is scrolled to and flashed).
-- Loaded by tests/run.lua after tests/config_window.lua, which exports the client stub and the window helpers:
--   assert(loadfile("../tests/config_search.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local kit = _G.__configWindowKit
assert(kit and Agio and Agio.UI, "config_search: tests/config_window.lua must run first")
local WithClient, LoadConfigWindow = kit.WithClient, kit.LoadConfigWindow
local TextsUnder, RunTimers = kit.TextsUnder, kit.RunTimers
-- The window's own text function: it formats its arguments (the kit's CT takes only the key).
local CT = Agio.UI.ConfigText

-- The window module is read at call time: LoadConfigWindow loads a fresh copy of it.
local function CWin()
	return Agio.UI.ConfigWindow
end

local function Open()
	LoadConfigWindow()
	Agio.UI.OpenConfig("test")
	local content = CWin().GetFrame().content
	AssertTrue(content and content._searchBox, "the configuration window has no search box")
	return content
end

local function Close()
	Agio.UI.ToggleConfig("test")
end

-- Types `text` into the search box: the text is set and its OnTextChanged script runs, as the client does on each change.
local function Type(content, text)
	content._searchBox:SetText(text)
	content._searchBox:GetScript("OnTextChanged")(content._searchBox)
end

-- The tracked entry of a row of a page (the row the page rendered with that search key), or nil.
local function RowOf(content, pageKey, key)
	for _, entry in ipairs(content._pageRows[pageKey] or {}) do
		if entry.searchKey == key and entry.frame then return entry end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Matching (pure): the words of a question, the scores and the texts of the search
-- ---------------------------------------------------------------------------
Test("search: a question keeps its content words; the filler words and the punctuation are dropped", function()
	local lex = CWin().SearchLexicon()
	local words = CWin().SearchWords("¿Cómo hago para OCULTAR el botón del minimapa?", lex)
	AssertEq(table.concat(words, " "), "ocultar boton minimapa", "the folded content words of the question")
	AssertEq(#CWin().SearchWords("¿cómo hago para?", lex), 0, "a filler-only question has no words to search")
	AssertEq(#CWin().SearchWords("   ", lex), 0, "a blank question has no words")
end)

Test("search: a label match scores above a match in the other fields; the order of the entries breaks a tie", function()
	local P = CWin().PrepareSearchEntry
	local entries = {
		P({ key = "a", label = "Tooltip lines", pageLabel = "Tooltips", section = "Lines", kw = "minimap" }),
		P({ key = "b", label = "Minimap button", pageLabel = "Appearance", section = "Style", kw = "" }),
		P({ key = "c", label = "Other", pageLabel = "Minimap page", section = "Style", kw = "" }),
		P({ key = "d", label = "Minimap icon", pageLabel = "Appearance", section = "Style", kw = "" }),
	}
	local results = CWin().MatchQuery(entries, "minimap", CWin().SearchLexicon())
	AssertEq(#results, 4, "every entry has the word somewhere")
	AssertEq(results[1].entry.key, "b", "the first label match, in entry order, ranks first")
	AssertEq(results[2].entry.key, "d", "the second label match ranks second")
	AssertEq(results[3].entry.key, "a", "a keyword match ranks below the label matches")
	AssertEq(results[1].score, 3, "a word found in the label scores 3")
	AssertEq(results[3].score, 1, "a word found only in the other fields scores 1")
end)

Test("search: an English question finds a Spanish-labelled row through the keywords of both languages", function()
	local P = CWin().PrepareSearchEntry
	local entries = {
		P({ key = "minimap", label = "Botón en el minimapa", pageLabel = "Apariencia", section = "Estilo",
			kw = "minimapa botón icono minimap mostrar ocultar minimap button icon show hide" }),
		P({ key = "toasts", label = "Mostrar avisos en pantalla", pageLabel = "Avisos", section = "Avisos",
			kw = "aviso avisos notificación alert alerts" }),
	}
	local results = CWin().MatchQuery(entries, "how do I hide the minimap button", CWin().SearchLexicon())
	AssertEq(#results, 1, "only the minimap row has every word")
	AssertEq(results[1].entry.key, "minimap", "the English question finds the minimap row")
end)

Test("search: accents and case are ignored, and a word no row has gives no result", function()
	local P = CWin().PrepareSearchEntry
	local entries = { P({ key = "minimap", label = "Botón en el minimapa", pageLabel = "Apariencia", section = "Estilo", kw = "" }) }
	local lex = CWin().SearchLexicon()
	AssertEq(#CWin().MatchQuery(entries, "MÍNIMAPA BOTÓN", lex), 1, "upper case and accents match the folded row")
	AssertEq(#CWin().MatchQuery(entries, "minimapa boton", lex), 1, "the unaccented words match too")
	AssertEq(#CWin().MatchQuery(entries, "zzqx", lex), 0, "a word no row has gives no result")
	AssertEq(#CWin().MatchQuery(entries, "¿cómo hago para?", lex), 0, "a filler-only question gives no result")
end)

Test("search: the search texts and keywords are in es and en, with no voseo in Spanish", function()
	local VOSEO = { "podés", "tenés", "querés", "sabés", "elegí", "hacé", "poné", "mirá", "ingresá", "seleccioná", "vos " }
	local keys = {}
	for _, key in ipairs(Agio.Strings.Keys("cfg")) do
		if key:find("^cfg_kw_") or key:find("^cfg_search_") then keys[#keys + 1] = key end
	end
	AssertTrue(#keys >= 20, "the search keys are not registered")
	for _, key in ipairs(keys) do
		local entry = Agio.Strings.Entry("cfg", key)
		AssertTrue(entry and entry.es and entry.es ~= "" and entry.en and entry.en ~= "", key .. " has no es and en text")
		for _, word in ipairs(VOSEO) do
			AssertTrue(not entry.es:lower():find(word, 1, true), key .. " has voseo in es: " .. word)
		end
	end
end)

-- ---------------------------------------------------------------------------
-- The window: the index, the dropdown, the full results page and the pick
-- ---------------------------------------------------------------------------
Test("search: a Spanish question opens the dropdown with the minimap button first, and the page stays", function()
	WithClient(function()
		local content = Open()
		local before = content:GetPageKey()
		Type(content, "¿cómo oculto el botón del minimapa?")
		local results = content:GetSearchResults()
		AssertTrue(#results > 0, "the question finds nothing")
		AssertEq(results[1].entry.label, CT("cfg_ui_minimap"), "the minimap button is not the first result")
		AssertEq(results[1].entry.pageKey, "ui", "the minimap button lives on the appearance page")
		AssertTrue(content._searchDropdown:IsShown(), "the dropdown is not open")
		AssertEq(content:GetPageKey(), before, "typing replaced the page on screen")
		Close()
	end)
end)

Test("search: an English question finds the minimap button too", function()
	WithClient(function()
		local content = Open()
		Type(content, "how do I hide the minimap button")
		local results = content:GetSearchResults()
		AssertTrue(#results > 0, "the English question finds nothing")
		AssertEq(results[1].entry.label, CT("cfg_ui_minimap"), "the English question does not find the minimap button first")
		Close()
	end)
end)

Test("search: the index holds the rows of the listed pages, and a module that is off has no rows", function()
	WithClient(function()
		local content = Open()
		local onCount = 0
		for _, e in ipairs(content:GetSearchIndex().entries) do
			if e.pageKey == "farm" then onCount = onCount + 1 end
		end
		AssertTrue(#content:GetSearchIndex().entries > 20, "the index holds too few rows")
		Close()

		-- The same window with the Farming addon off: its rows leave the index.
		_G.C_AddOns = _G.__addonApi(_G.__addonScan, { Agio_Farm = 0 }, {})
		local offContent = Open()
		local offCount = 0
		for _, e in ipairs(offContent:GetSearchIndex().entries) do
			if e.pageKey == "farm" then offCount = offCount + 1 end
		end
		AssertEq(offCount, 0, "a module that is off still has rows in the index (" .. onCount .. " rows with it on)")
		Close()
	end)
end)

Test("search: a language change builds the index again, and the placeholder is the question example", function()
	WithClient(function()
		local content = Open()
		AssertEq(content._searchBox._twPlaceholder, CT("cfg_search_placeholder"), "the placeholder is not the question example")
		local before = content:GetSearchIndex()
		local previous = Agio.Config.Get("uiLanguage")
		Agio.Config.Set("uiLanguage", "en")
		local after = content:GetSearchIndex()
		Agio.Config.Set("uiLanguage", previous)
		AssertTrue(after ~= before, "the index was not built again after the language changed")
		Close()
	end)
end)

Test("search: typing keeps the page on screen; an empty text closes the dropdown", function()
	WithClient(function()
		local content = Open()
		AssertTrue(CWin().SelectPage("toasts"), "the notifications page is refused")
		Type(content, "minimapa")
		AssertTrue(content._searchDropdown:IsShown(), "the dropdown is not open")
		AssertEq(content:GetPageKey(), "toasts", "typing replaced the page on screen")
		Type(content, "")
		AssertTrue(not content._searchDropdown:IsShown(), "an empty search left the dropdown open")
		AssertEq(content:GetPageKey(), "toasts", "clearing the search left the page")
		Close()
	end)
end)

Test("search: a question with no match says so, with the suggestions", function()
	WithClient(function()
		local content = Open()
		Type(content, "zzqx")
		AssertEq(#content:GetSearchResults(), 0, "a nonsense word found a result")
		local texts = TextsUnder(content._searchDropdown)
		AssertTrue(texts[CT("cfg_search_none", "zzqx")], "the no-result line is missing")
		AssertTrue(texts[CT("cfg_search_none_hint")], "the suggestions line is missing")
		AssertTrue(content._searchDropdown:IsShown(), "the no-result dropdown is not open")
		Close()
	end)
end)

Test("search: the dropdown lists at most six results, and its line counts all of them", function()
	WithClient(function()
		local content = Open()
		Type(content, "avisos")
		local results = content:GetSearchResults()
		AssertTrue(#results >= 3, "the notifications page has fewer than three rows to match")
		local shown = 0
		for i = 1, #content._searchRows do
			if content._searchRows[i]:IsShown() then shown = shown + 1 end
		end
		AssertEq(shown, math.min(#results, 6), "the dropdown shows the wrong number of results")
		local expected = (#results == 1) and CT("cfg_search_one") or CT("cfg_search_all", #results)
		AssertEq(content._seeAll._lbl:GetText(), expected, "the line under the results counts them wrongly")
		Close()
	end)
end)

Test("search: Enter picks the highlighted result, and Down moves the highlight to the second one", function()
	WithClient(function()
		local content = Open()
		Type(content, "avisos")
		local results = content:GetSearchResults()
		AssertTrue(#results >= 2, "the query needs two results for the arrow")
		content._searchBox:GetScript("OnArrowPressed")(content._searchBox, "DOWN")
		Agio.Theme.Fields.SubmitSearch(content._searchBox)
		AssertEq(content:GetPageKey(), results[2].entry.pageKey, "Enter did not pick the second result")
		AssertTrue(not content._searchDropdown:IsShown(), "the dropdown stayed open after the pick")
		Close()
	end)
end)

Test("search: Up from the first result wraps to the last one", function()
	WithClient(function()
		local content = Open()
		Type(content, "avisos")
		local results = content:GetSearchResults()
		-- The highlight cycles through the rows shown: at most six.
		local n = math.min(#results, 6)
		AssertTrue(n >= 2, "the query needs two results for the arrow")
		content._searchBox:GetScript("OnArrowPressed")(content._searchBox, "UP")
		Agio.Theme.Fields.SubmitSearch(content._searchBox)
		local last = results[n].entry
		AssertEq(content:GetPageKey(), last.pageKey, "Up did not wrap to the last result")
		local row = RowOf(content, last.pageKey, last.key)
		AssertTrue(row ~= nil and row.flash and row.flash:IsShown(), "the last result is not the one flashed")
		Close()
	end)
end)

Test("search: picking a result shows its page, clears the search, scrolls to the row and flashes it", function()
	WithClient(function()
		local content = Open()
		Type(content, "minimapa")
		local first = content:GetSearchResults()[1]
		AssertTrue(first, "the question finds nothing")
		local key = CWin().SearchKey("ui", CT("cfg_sec_style"), CT("cfg_ui_minimap"))
		AssertEq(first.entry.key, key, "the result key is not the row key of the minimap button")

		content._searchRows[1]:Click()
		AssertEq(content:GetPageKey(), "ui", "the page of the result is not on screen")
		AssertEq(content._searchBox:GetText(), "", "the search was not cleared")
		AssertTrue(not content._searchDropdown:IsShown(), "the dropdown stayed open after the pick")

		local row = RowOf(content, "ui", key)
		AssertTrue(row ~= nil, "the picked row is not on its page")
		AssertTrue(row.flash and row.flash:IsShown(), "the picked row is not flashed")
		local want = math.min(content._scrollBar:GetMaxOffset(), math.max(0, -(row.y or 0) - 12))
		AssertEq(content._scrollBar:GetOffset(), want, "the page is not scrolled to the row")

		local logged = false
		for _, e in ipairs(Agio.GetLogs()) do
			if e.event == "config.search.pick" and e.data and e.data.page == "ui" and e.data.rank == 1 then logged = true end
		end
		AssertTrue(logged, "the pick is not logged (config.search.pick)")

		RunTimers()
		AssertTrue(not row.flash:IsShown(), "the flash did not end after its hold")
		Close()
	end)
end)

Test("search: See all opens the full results page with the matched rows", function()
	WithClient(function()
		local content = Open()
		Type(content, "avisos")
		local results = content:GetSearchResults()
		AssertTrue(#results > 0, "the query finds nothing")
		content._seeAll:Click()
		AssertEq(content:GetPageKey(), "__search", "the full results page is not on screen")
		AssertTrue(not content._searchDropdown:IsShown(), "the dropdown stayed open on the full results page")
		local found = false
		for _, entry in ipairs(content._pageRows["__search"] or {}) do
			if entry.searchKey == results[1].entry.key then found = true end
		end
		AssertTrue(found, "the full results page does not show the first result")
		Close()
	end)
end)

Test("search: a Columns block is found by its keywords", function()
	WithClient(function()
		local content = Open()
		Type(content, "columnas")
		local hits = 0
		-- Each grid's block has its own row label (the offer list, the by-item table, the advisor, the arbitrage list).
		local blockLabels = { CT("cfg_cols_label_offers"), CT("cfg_cols_label_acc"), CT("cfg_cols_label_prof"), CT("cfg_cols_label_deals") }
		for _, hit in ipairs(content:GetSearchResults()) do
			for _, label in ipairs(blockLabels) do
				if hit.entry.label == label then hits = hits + 1 end
			end
		end
		AssertTrue(hits >= 1, "no Columns block is found by the word columnas")
		Close()
	end)
end)

-- Issue #19: the placeholder (the box's instructions line) follows the text. Fields.CreateSearchBox hooks OnTextChanged for it, so
-- the window's own handler must hook too: a SetScript would replace it and leave the placeholder on screen while typing.
Test("search: the placeholder hides while the box has text and shows again once it is cleared", function()
	WithClient(function()
		local content = Open()
		local hint = content._searchBox.Instructions
		AssertTrue(hint ~= nil, "the search box has no placeholder line")
		AssertEq(hint:IsShown(), true, "the placeholder is not shown on an empty box")
		Type(content, "minimapa")
		AssertEq(hint:IsShown(), false, "the placeholder stays visible while the box has text")
		Type(content, "")
		AssertEq(hint:IsShown(), true, "the placeholder does not come back once the box is cleared")
		Close()
	end)
end)
end
