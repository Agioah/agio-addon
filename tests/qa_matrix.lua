-- Offline tests for the QA capture matrix and plan (Agio_QA/Core/Capture.lua, D25): the three navigations, the three looks of the
-- capture run (one look per skin, every catalog test, Spanish unless English is asked for), the plan for the current test,
-- the capture code and the viewer request, and the settings restore that keeps going when one setting fails.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	local Capture = QA and QA.Capture
	AssertTrue(Capture ~= nil and Capture.ForTests ~= nil, "the QA Capture module must be loaded first")
	local ForTests = Capture.ForTests

	Test("QA capture matrix: visits the three navigations in one language, Spanish by default, in order", function()
		local seen = {}
		local ok = Capture.RedesignMatrix(function(nav, lang)
			seen[#seen + 1] = nav .. ":" .. lang
		end)
		AssertTrue(ok, "the matrix walk succeeds")
		AssertEq(table.concat(seen, " "), "tabs:es side:es rail:es", "the three navigations in Spanish, in order")
		seen = {}
		AssertTrue(Capture.RedesignMatrix(function(nav, lang)
			seen[#seen + 1] = nav .. ":" .. lang
		end, "en"), "the English walk succeeds")
		AssertEq(table.concat(seen, " "), "tabs:en side:en rail:en", "the same navigations in English when asked for")
	end)

	Test("QA capture matrix: a failing visitor stops the walk and is reported", function()
		local count = 0
		local logs, realLog = {}, Agio.Log
		Agio.Log = function(level, area, event, msg, data, duration)
			logs[#logs + 1] = { level = level, area = area, event = event, data = data }
			return realLog(level, area, event, msg, data, duration)
		end
		local ok, err = pcall(function()
			AssertEq(Capture.RedesignMatrix(function()
				count = count + 1
				if count == 2 then
					error("synthetic matrix failure")
				end
			end), false, "the failed walk returns false")
		end)
		Agio.Log = realLog
		AssertTrue(ok, "the matrix reports the failure without raising: " .. tostring(err))
		AssertEq(count, 2, "the walk stops at the failing step")
		AssertEq(logs[#logs].level, "error", "the failure is logged as an error")
		AssertEq(logs[#logs].event, "matrix.failed", "the log names the failed matrix")
	end)

	Test("QA capture matrix: the plan is the current test in the 3 navigations, in one language", function()
		local savedCatalog, savedIndex = QA.Catalog, QA.active.index
		local ok, err = pcall(function()
			QA.Catalog = { { id = "synthetic_matrix", name = "t_ah_buy_rows" } }
			QA.active.index = 1
			local plan = ForTests.PlanMatrix()
			AssertTrue(plan ~= nil, "a plan is built")
			AssertEq(#plan, 3, "three navigations, one language")
			local navs = {}
			for i = 1, #plan do
				AssertEq(plan[i].seq, i, "the entries are numbered in order")
				AssertEq(plan[i].testId, "synthetic_matrix", "the test id")
				AssertTrue(plan[i].index == 1, "the current test is captured")
				AssertEq(plan[i].lang, "es", "Spanish by default")
				navs[plan[i].nav] = true
			end
			AssertTrue(navs.tabs and navs.side and navs.rail, "all three navigations")
			local english = ForTests.PlanMatrix("en")
			AssertEq(english[1].lang, "en", "English when asked for")
			AssertEq(#english, 3, "the English matrix has the same three navigations")
		end)
		QA.Catalog, QA.active.index = savedCatalog, savedIndex
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA capture matrix: restoring the settings keeps going when one setting fails", function()
		local Config = Agio.Config
		local savedGet, savedSet = Config.Get, Config.Set
		local store = { uiLanguage = "en", uiNavigation = "rail" }
		local setCalls = {}
		local logs, realLog = {}, Agio.Log
		local ok, err = pcall(function()
			Config.Get = function(key)
				return store[key]
			end
			Config.Set = function(key, value)
				setCalls[#setCalls + 1] = key .. "=" .. tostring(value)
				if key == "uiLanguage" then
					error("synthetic language failure")
				end
				store[key] = value
			end
			Agio.Log = function(level, area, event, msg, data, duration)
				logs[#logs + 1] = { level = level, area = area, event = event, data = data }
				return realLog(level, area, event, msg, data, duration)
			end
			ForTests.Restore({ lang = "es", nav = "tabs" })
		end)
		Agio.Log = realLog
		Config.Get, Config.Set = savedGet, savedSet
		if not ok then
			error(err, 0)
		end
		AssertEq(setCalls[1], "uiLanguage=es", "the language restore is attempted first")
		AssertEq(setCalls[2], "uiNavigation=tabs", "the navigation restore runs after the language failure")
		AssertEq(store.uiNavigation, "tabs", "the navigation is restored")
		local sawError = false
		for i = 1, #logs do
			if logs[i].level == "error" and logs[i].event == "capture.restore_failed" then
				sawError = true
			end
		end
		AssertTrue(sawError, "the failed restore is logged as an error")
	end)

	Test("QA capture plan: the three looks, every catalog test in each, in Spanish by default", function()
		local data = Agio.ThemeData
		local plan, looks = ForTests.Plan(), ForTests.Looks()
		local tabs = { "tabs", "side", "rail" }
		AssertEq(#looks, 3, "three looks, one per skin")
		for i, look in ipairs(looks) do
			AssertEq(look.variation, data.skins[data.skinOrder[i]].reference, "look " .. i .. " is the reference colour of its skin")
			AssertEq(look.nav, tabs[i], "look " .. i .. " has its own navigation")
		end
		local count = #QA.Catalog
		AssertEq(#plan, 3 * count, "every catalog test in each of the three looks, no navigation multiplied")
		for i = 1, #plan do
			local entry = plan[i]
			local look = looks[math.floor((i - 1) / count) + 1]
			AssertEq(entry.seq, i, "seq counts the captures of the run")
			AssertEq(entry.variation, look.variation, "capture " .. i .. " is in its look")
			AssertEq(entry.nav, look.nav, "capture " .. i .. " is in its navigation")
			AssertEq(entry.lang, "es", "capture " .. i .. " is in Spanish")
			AssertEq(entry.testId, QA.Catalog[(i - 1) % count + 1].id, "capture " .. i .. " is the catalog test in order")
		end
	end)

	Test("QA capture plan: English on request, every capture in English, the same looks", function()
		local plan = ForTests.Plan("en")
		AssertEq(#plan, 3 * #QA.Catalog, "the same captures as in Spanish")
		for i = 1, #plan do
			AssertEq(plan[i].lang, "en", "capture " .. i .. " is in English")
		end
		AssertEq(ForTests.Plan("fr")[1].lang, "es", "any other language is Spanish")
	end)

	Test("QA capture code: only the captures it names, one block per variation, numbered in order", function()
		-- The same text is in the tests of the private QA viewer, code.rs.
		local plan = ForTests.PlanCode(" AGQA1;jade/tabs/es=minimap_menu;forja/tabs+side/es=welcome_2,\n welcome_4#5 ")
		AssertTrue(plan ~= nil, "the code is read, with the spaces of the paste")
		local keys = {}
		for i = 1, #plan do
			AssertEq(plan[i].seq, i, "seq counts the captures")
			AssertEq(QA.Catalog[plan[i].index].id, plan[i].testId, "the index names the test of the catalog")
			keys[i] = table.concat({ plan[i].variation, plan[i].nav, plan[i].lang, plan[i].testId }, "/")
		end
		AssertEq(table.concat(keys, " "), "forja/tabs/es/welcome_2 forja/tabs/es/welcome_4 forja/side/es/welcome_2 "
			.. "forja/side/es/welcome_4 jade/tabs/es/minimap_menu", "the captures in the order of the themes")
	end)

	Test("QA capture code: a wrong code starts nothing and says what is wrong", function()
		for text, expected in pairs({
			[""] = "code_invalid",
			["hello"] = "code_invalid",
			["AGQA1;forja/tabs/es=welcome_2"] = "code_invalid",
			["AGQA1;forja/tabs=welcome_2#1"] = "code_invalid",
			["AGQA1;forja/tabs/es=welcome_2#2"] = "code_incomplete",
			["AGQA1;forja/tabs/es=no_such_test#1"] = "code_unknown",
			["AGQA1;gold/tabs/es=welcome_2#1"] = "code_unknown",
			["AGQA1;forja/top/es=welcome_2#1"] = "code_unknown",
		}) do
			local plan, errorKey = ForTests.PlanCode(text)
			AssertEq(plan, nil, "no plan for: " .. text)
			AssertEq(errorKey, expected, "the reason for: " .. text)
			AssertEq(Capture.StartCode(text), false, "no run for: " .. text)
		end
		AssertEq(Capture.Running(), false, "nothing is running")
	end)

	Test("QA capture request: the captures the viewer asks for start by themselves, once, in the language asked", function()
		local Request = QA.CaptureRequest
		local savedDev, savedRequest, savedDb, savedTimer = Agio.DEV_MODE, Agio.DEV_REQUEST, _G.AgioQADB, _G.C_Timer
		local savedOpen, savedCode, savedStart, savedEnd = QA.Open, Capture.StartCode, Capture.Start, Capture.OnEnd
		local started, flats, atEnd, timers = {}, {}, nil, {}
		local ok, err = pcall(function()
			_G.C_Timer = setmetatable({ After = function(_, fn) timers[#timers + 1] = fn end }, { __index = savedTimer })
			_G.AgioQADB = {}
			QA.Open = function() end
			Capture.StartCode = function(code, flat) started[#started + 1] = code flats[#flats + 1] = flat return true end
			Capture.Start = function(lang, flat) started[#started + 1] = "start:" .. tostring(lang) flats[#flats + 1] = flat return true end
			Capture.OnEnd = function(fn) atEnd = fn end
			Agio.DEV_MODE = true
			Agio.DEV_REQUEST = nil
			AssertEq(Request.Take(), false, "no request, nothing starts")
			Agio.DEV_REQUEST = { tool = "qa", id = 10, code = "AGQA1;x" }
			AssertEq(Request.Take(), true, "a new request is taken")
			timers[#timers]()
			AssertEq(started[1], "AGQA1;x", "the code of the request is captured")
			AssertEq(flats[1], true, "a request without the flat field is a flat run")
			AssertEq(atEnd, Request.AskReload, "the end of the run asks for the press that saves")
			AssertEq(Request.Take(), false, "the same request is not taken again after the reload")
			Agio.DEV_REQUEST = { tool = "qa", id = 11 }
			AssertEq(Request.Take(), true, "the next request is taken")
			timers[#timers]()
			AssertEq(started[2], "start:nil", "a request without a lang passes none, and the run is Spanish by default")
			AssertEq(flats[2], true, "and it is flat too")
			Agio.DEV_REQUEST = { tool = "qa", id = 12, lang = "en" }
			AssertEq(Request.Take(), true, "a request for English is taken")
			timers[#timers]()
			AssertEq(started[3], "start:en", "a request with lang en captures in English")
			Agio.DEV_REQUEST = { tool = "qa", id = 14, lang = "es", flat = false }
			AssertEq(Request.Take(), true, "a request for the real colours is taken")
			timers[#timers]()
			AssertEq(flats[4], false, "flat = false asks for the look's own colours")
			Agio.DEV_MODE = nil
			Agio.DEV_REQUEST = { tool = "qa", id = 13 }
			AssertEq(Request.Take(), false, "a player build takes none")
		end)
		Agio.DEV_MODE, Agio.DEV_REQUEST, _G.AgioQADB, _G.C_Timer = savedDev, savedRequest, savedDb, savedTimer
		QA.Open, Capture.StartCode, Capture.Start, Capture.OnEnd = savedOpen, savedCode, savedStart, savedEnd
		if not ok then
			error(err, 0)
		end
		AssertEq(Request.ActionOf("SPACE"), "save", "any key saves")
		AssertEq(Request.ActionOf("ESCAPE"), "close", "Escape closes without saving")
		AssertEq(Request.ActionOf("LALT"), nil, "a modifier alone does nothing")
	end)

	Test("QA capture: the variation of the player is restored", function()
		local Config = Agio.Config
		local savedGet, savedSet = Config.Get, Config.Set
		local store = { uiLanguage = "es", uiNavigation = "tabs", uiVariation = "jade" }
		local ok, err = pcall(function()
			Config.Get = function(key) return store[key] end
			Config.Set = function(key, value) store[key] = value end
			ForTests.Restore({ lang = "es", nav = "tabs", variation = "noche" })
		end)
		Config.Get, Config.Set = savedGet, savedSet
		if not ok then
			error(err, 0)
		end
		AssertEq(store.uiVariation, "noche", "the variation is the one the player had")
	end)

end
