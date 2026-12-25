-- Offline tests for the guided tour of the configuration window (addons/Agio/UI/Tours/Config.lua): one tour per page, its steps,
-- its texts (es and en, the rules of the owner's brief), and the zones each step lights in the window built by the harness
-- (ConfigWindow.GetZone, ConfigWindow.RevealZone, ConfigWindow.GetActionBar). Nothing is clicked or written.
-- Loaded by tests/run.lua after tests/config_window.lua, which exports the client stub and the window helpers:
--   assert(loadfile("../tests/tour_config.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue, loadFile)
local Agio = _G.Agio
local kit = _G.__configWindowKit
assert(kit and Agio and Agio.UI, "tour_config: tests/config_window.lua must run first")
local WithClient, LoadConfigWindow = kit.WithClient, kit.LoadConfigWindow
-- These tests load the page files again. The pages of before come back at the end, for the tests that run after this file.
local pagesBefore = {}
for name, page in pairs(Agio.UI.ConfigPages) do pagesBefore[name] = page end

local PAGES = { "ui", "toasts", "game", "ah", "mail", "prof", "deals", "accounting", "farm", "data", "about", "tooltips" }
-- The pages with a Save and Cancel bar as their last step (the About page holds no preference).
local WITH_BAR = { ui = true, toasts = true, game = true, ah = true, mail = true, prof = true, deals = true, accounting = true,
	farm = true, data = true, tooltips = true }
local FORBIDDEN_STARTS = { "Aquí", "Este botón", "En esta", "Here you", "This button", "In this zone" }
local VOSEO = { "podés", "elegí", "tenés", "querés", "sabés", "hacé", "decí", "vos " }

-- Loads the tours once (the module registers them while its file runs); a run that already has them keeps them.
local function LoadTours()
	if not Agio.Tour then
		local engine, engineErr = loadFile("Agio/UI/Tour.lua")
		assert(engine, "no carga el motor del recorrido: " .. tostring(engineErr))
		engine()
	end
	if not Agio.Tour.Get("config", "ui") then
		local chunk, err = loadFile("Agio/UI/Tours/Config.lua")
		assert(chunk, "no carga el recorrido de configuracion: " .. tostring(err))
		chunk()
	end
end

-- Characters, not bytes: the accented letters of Spanish count once.
local function Chars(s)
	local _, n = s:gsub("[^\128-\191]", "")
	return #s - n
end

local function Words(s)
	local n = 0
	for _ in s:gmatch("%S+") do n = n + 1 end
	return n
end

local function FirstWord(s)
	local word = s:match("^(%S+)") or ""
	return (word:gsub("[,;:]$", ""))
end

-- The window's configuration of the page: the window is shown on the page, with the steps of its tour.
local function TourOf(page)
	local tour = Agio.Tour.Get("config", page)
	AssertTrue(tour, "the page " .. page .. " has no tour")
	return tour
end

-- Every zone of a step is a frame, or a list of frames (the step's zone in the window).
local function Frames(zone)
	if zone == nil then return {} end
	if type(zone) == "table" and zone.__type ~= nil then return { zone } end
	return zone
end

Test("tour config: each page has one tour of 3 to 4 steps, and the Save and Cancel bar is its last step where it has settings", function()
	LoadTours()
	for _, page in ipairs(PAGES) do
		local tour = TourOf(page)
		AssertEq(tour.window, "config", "the tour of " .. page .. " is not the configuration window's")
		AssertEq(tour.section, page, "the tour of " .. page .. " is not keyed by its page")
		AssertEq(tour.strings, "tour_config", "the tour of " .. page .. " has other strings")
		local n = #tour.steps
		AssertTrue(n >= 3 and n <= 4, page .. " has " .. n .. " steps, expected 3 to 4")
		for i, step in ipairs(tour.steps) do
			AssertTrue(type(step.at) == "function", page .. " step " .. i .. " has no zone")
			AssertTrue(type(step.title) == "string" and type(step.text) == "string", page .. " step " .. i .. " has no texts")
		end
		local last = tour.steps[n]
		if WITH_BAR[page] then
			AssertEq(last.title, "config_bar_title", page .. " does not end with the Save and Cancel bar")
		else
			AssertTrue(last.title ~= "config_bar_title", page .. " has a bar but holds no preference")
		end
	end
end)

Test("tour config: every step has its title and text in es and en, within the length, the title and the voice of the brief", function()
	LoadTours()
	for _, page in ipairs(PAGES) do
		local previousFirst = nil
		for i, step in ipairs(TourOf(page).steps) do
			for _, lang in ipairs({ "es", "en" }) do
				local t = Agio.Strings.Entry("tour_config", step.title)
				local x = Agio.Strings.Entry("tour_config", step.text)
				AssertTrue(t and t[lang] and t[lang] ~= "", page .. " step " .. i .. ": title " .. step.title .. " lacks " .. lang)
				AssertTrue(x and x[lang] and x[lang] ~= "", page .. " step " .. i .. ": text " .. step.text .. " lacks " .. lang)
				local title, text = t[lang], x[lang]
				AssertTrue(Words(title) <= 3, page .. " step " .. i .. " (" .. lang .. "): the title has more than 3 words: " .. title)
				AssertTrue(Chars(text) <= 110, page .. " step " .. i .. " (" .. lang .. "): the text has " .. Chars(text) .. " characters")
				AssertTrue(not text:find("!", 1, true) and not text:find("¡", 1, true), page .. " step " .. i .. ": an exclamation mark")
				local _, inside = text:gsub("%.%s", "")
				AssertEq(inside, 0, page .. " step " .. i .. " (" .. lang .. "): more than one sentence")
				for _, bad in ipairs(FORBIDDEN_STARTS) do
					AssertTrue(text:sub(1, #bad) ~= bad, page .. " step " .. i .. " (" .. lang .. "): starts with a filler phrase")
				end
				if lang == "es" then
					for _, v in ipairs(VOSEO) do
						AssertTrue(not text:lower():find(v, 1, true), page .. " step " .. i .. ": voseo in the Spanish text: " .. v)
					end
				end
			end
			-- The word that starts a step is not the one that starts the step before it.
			local first = FirstWord(Agio.Strings.Entry("tour_config", step.text).en)
			AssertTrue(first ~= previousFirst, page .. " steps " .. (i - 1) .. " and " .. i .. " start with the same word")
			previousFirst = first
			AssertTrue(step.mouse == nil or step.mouse == "drag" or step.mouse == "left" or step.mouse == "middle" or step.mouse == "right",
				page .. " step " .. i .. " has an unknown mouse hint")
		end
	end
end)

Test("tour config: the steps light their zones in the built window, and a zone that is not on the page resolves to nil", function()
	LoadTours()
	WithClient(function()
		LoadConfigWindow()
		Agio.UI.OpenConfig("test")
		local cw = Agio.UI.ConfigWindow
		AssertTrue(cw.GetFrame(), "the configuration window is not built")
		local lit = {}
		for _, page in ipairs(PAGES) do
			local opened = cw.SelectPage(page, "test")
			local tour = TourOf(page)
			for i, step in ipairs(tour.steps) do
				local zone = step.at(cw.GetFrame())
				if opened then
					local frames = Frames(zone)
					if zone ~= nil then
						AssertTrue(#frames > 0, page .. " step " .. i .. " resolved to an empty list")
						for _, f in ipairs(frames) do
							AssertTrue(f.IsShown and f:IsShown(), page .. " step " .. i .. " lights a frame that is not shown")
						end
						lit[page] = (lit[page] or 0) + 1
					end
				else
					AssertEq(zone, nil, page .. " is not on screen, but step " .. i .. " resolves")
				end
				if step.reveal then
					local ok, err = pcall(step.reveal, cw.GetFrame())
					AssertTrue(ok, page .. " step " .. i .. " reveal failed: " .. tostring(err))
				end
			end
			-- The same steps of a page that is not shown now resolve to nil.
			if opened then
				for _, other in ipairs(PAGES) do
					if other ~= page then
						local foreign = TourOf(other).steps[1].at(cw.GetFrame())
						if foreign ~= nil then
							AssertTrue(false, "the zone of " .. other .. " lights while " .. page .. " is on screen")
						end
					end
				end
			end
		end
		AssertTrue((lit.ui or 0) >= 2, "the Appearance page lights fewer than two zones")
		AssertTrue((lit.toasts or 0) >= 1, "the Alerts page lights no zone")
		AssertTrue((lit.about or 0) >= 2, "the About page lights fewer than two zones")
		AssertTrue(lit.ui and lit.toasts and lit.about, "the tour of a shown page does not resolve")
	end)
end)

Test("tour config: with no configuration window built, every step resolves to nil and the tour does not fail", function()
	LoadTours()
	WithClient(function()
		LoadConfigWindow()
		for _, page in ipairs(PAGES) do
			for i, step in ipairs(TourOf(page).steps) do
				local ok, zone = pcall(step.at, nil)
				AssertTrue(ok, page .. " step " .. i .. " fails without a window: " .. tostring(zone))
				AssertEq(zone, nil, page .. " step " .. i .. " lights a zone without a window")
			end
		end
	end)
end)

for name, page in pairs(pagesBefore) do Agio.UI.ConfigPages[name] = page end
end
