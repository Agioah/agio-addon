-- Offline tests of the guided tour of the Sniper section (addons/Agio_AH/UI/Tours/Sniper.lua): one tour of 4 to 6 steps from the
-- top of the window down, every title and text is in es and en within the limits (titles 1 to 3 words, texts of one sentence up
-- to 110 characters), the Spanish is neutral (no voseo), and every zone resolves to the frames of the built view: a shown frame,
-- or nil when the zone is not there, without an error. The tour clicks, selects, scans, buys and writes nothing.
-- The real SniperView runs against fake widgets. Loaded by tests/run.lua:
--   assert(loadfile("../tests/tour_sniper.lua"))()(Test, AssertEq, AssertTrue)

return function(SuiteTest, AssertEq, AssertTrue, loadFile)
	local Agio = _G.Agio

	local STRINGS_NS = "tour_sniper"
	local FEW_TEXT = "Los datos son imprecisos sin varios días de historial."
	local STEP_ORDER = { "start", "limits", "categories", "results", "summary", "reference" }
	local MOUSE = { left = true, middle = true, right = true, drag = true }

	-- Fake client frames: text, size and points are kept; every other method does nothing (as in sniper_limit_selects.lua).
	local Methods = {}
	function Methods.SetText(self, value) self._text = tostring(value or "") end
	function Methods.GetText(self) return self._text end
	function Methods.GetStringWidth(self) return 6 * #tostring(self._text or "") end
	function Methods.GetStringHeight() return 12 end
	function Methods.SetWidth(self, value) self._w = value end
	function Methods.GetFrameLevel() return 1 end
	function Methods.GetWidth(self) return self._w or 0 end
	function Methods.SetHeight(self, value) self._h = value end
	function Methods.GetHeight(self) return self._h or 0 end
	function Methods.SetSize(self, w, h) self._w, self._h = w, h end
	function Methods.SetPoint(self, point, rel, relPoint, x, y)
		self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
	end
	function Methods.ClearAllPoints(self) self._points = {} end
	function Methods.SetScript(self, event, fn) self._scripts[event] = fn end
	function Methods.Show(self) self._shown = true end
	function Methods.Hide(self) self._shown = false end
	function Methods.SetShown(self, on) self._shown = on and true or false end
	function Methods.IsShown(self) return self._shown == true end
	function Methods.SetTextColor(self, r, g, b, a) self._colour = { r, g, b, a or 1 } end
	function Methods.CreateFontString(self) return _G.CreateFrame("FontString", nil, self) end
	function Methods.CreateTexture(self) return _G.CreateFrame("Texture", nil, self) end
	function Methods.CreateMaskTexture(self) return _G.CreateFrame("Texture", nil, self) end
	local function NOOP() end

	local function NewWidget(kind, parent)
		-- A frame is as tall as a window, so the result list shows several rows (its visible rows follow its height).
		local w = { _kind = kind, _parent = parent, _text = "", _scripts = {}, _points = {}, _shown = true, _w = 800, _h = 400 }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				return Methods[k] or NOOP
			end,
		})
	end

	-- A lot group of the Sniper (the shape SniperEngine.GetGroups returns) with one auction.
	local function Group(key, itemID, name)
		local auction = {
			auctionID = itemID * 10, itemID = itemID, itemKey = { itemID = itemID }, count = 1, stale = false,
			buyout = 100, unitPrice = 100, pctMarket = 70, estProfit = 20, isCommodity = false, icon = 134400, quality = 1,
		}
		return {
			key = key, itemID = itemID, name = name, quality = 1, icon = 134400, bestPctMarket = 70, bestUnitPrice = 100,
			bestProfit = 20, auctions = { auction },
		}
	end

	-- Builds the real Sniper view on the fake client. opts: groups (lots), notice ("few", "first" or nil), aside (false: none).
	-- The engine's reads are replaced for the run and restored afterwards; the writes the tour could make are counted.
	local function WithWindow(opts, fn)
		local engine = Agio.MODULES.SniperEngine
		local saved = {
			createFrame = _G.CreateFrame,
			uiparent = _G.UIParent,
			getLocale = _G.GetLocale,
			categories = Agio.AH.Query.GetCategories,
			db = _G.AgioDB,
			agioDb = Agio.db,
			getGroups = engine.GetGroups,
			getNotice = engine.GetDataNotice,
			start = engine.Start,
			stop = engine.Stop,
			configSet = Agio.Config.Set,
			changeSelection = Agio.Config.ChangeSniperSelection,
			tour = Agio.Tour,
		}
		local writes = 0
		local ok, err = pcall(function()
			_G.CreateFrame = function(kind, _, parent) return NewWidget(kind or "Frame", parent) end
			_G.UIParent = NewWidget("Frame")
			_G.GetLocale = function() return "esMX" end
			Agio.AH.Query.GetCategories = function() return {} end
			_G.AgioDB = {}
			Agio.db = nil
			Agio.Config.Init()
			Agio.Config.Set = function() writes = writes + 1 end
			Agio.Config.ChangeSniperSelection = function() writes = writes + 1 end
			engine.Start = function() writes = writes + 1 return true end
			engine.Stop = function() writes = writes + 1 end
			engine.GetGroups = function() return opts.groups or {} end
			engine.GetDataNotice = function() return opts.notice end
			if not (Agio.UI and Agio.UI.SniperView and Agio.UI.SniperView.Create) then
				assert(loadFile("Agio_AH/UI/SniperView.lua"))()
			end
			if not Agio.Tour then
				assert(loadFile("Agio/UI/Tour.lua"))()
			end
			assert(loadFile("Agio_AH/UI/Tours/Sniper.lua"))()
			local aside = NewWidget("Frame")
			local root = Agio.UI.SniperView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end, opts.aside ~= false and aside or nil)
			root:QuickRefresh()
			fn({ root = root, aside = aside, def = Agio.Tour.Get("ah", "sniper"), writes = function() return writes end })
		end)
		_G.CreateFrame, _G.UIParent, _G.GetLocale = saved.createFrame, saved.uiparent, saved.getLocale
		Agio.AH.Query.GetCategories = saved.categories
		_G.AgioDB, Agio.db = saved.db, saved.agioDb
		engine.GetGroups, engine.GetDataNotice = saved.getGroups, saved.getNotice
		engine.Start, engine.Stop = saved.start, saved.stop
		Agio.Config.Set, Agio.Config.ChangeSniperSelection = saved.configSet, saved.changeSelection
		Agio.Tour = saved.tour
		if not ok then
			error(err, 0)
		end
	end

	-- The zone of a step, by its name in STEP_ORDER, read the way the engine reads it (the step's at, with no window).
	local function ZoneOf(def, name)
		for i, step in ipairs(def.steps) do
			if STEP_ORDER[i] == name then
				return step.at(nil)
			end
		end
		error("no step " .. name)
	end

	local function Chars(text)
		local _, n = text:gsub("[^\128-\191]", "")
		return n
	end

	local function Words(text)
		local n = 0
		for _ in text:gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	-- Every frame of a zone (one frame or a list of shown frames) is shown.
	local function AllShown(zone)
		if zone.IsShown then
			return zone:IsShown()
		end
		for i = 1, #zone do
			if not zone[i]:IsShown() then
				return false
			end
		end
		return #zone > 0
	end

	SuiteTest("Sniper tour: registered for the Sniper section of the Auction House, one tour in reading order", function()
		WithWindow({}, function(env)
			AssertTrue(env.def ~= nil, "the tour is registered for window ah, section sniper")
			AssertEq(env.def.window, "ah", "the window key")
			AssertEq(env.def.section, "sniper", "the section id")
			AssertEq(env.def.strings, STRINGS_NS, "the strings module")
			AssertEq(#env.def.steps, #STEP_ORDER, "six steps")
			for i, name in ipairs(STEP_ORDER) do
				local step = env.def.steps[i]
				AssertEq(step.title, name .. "_title", "step " .. i .. " is " .. name)
				AssertEq(step.text, name .. "_text", "step " .. i .. " text is " .. name)
				AssertTrue(type(step.at) == "function", "step " .. i .. " has its zone function")
				AssertTrue(step.key == nil, "step " .. i .. " is not a quick step: there is one tour")
			end
			AssertTrue(env.def.steps[6].reveal ~= nil, "the reference zone is in the scroll and has a reveal")
			for i, step in ipairs(env.def.steps) do
				if i ~= 6 then
					AssertTrue(step.reveal == nil, "step " .. i .. " has no reveal")
				end
			end
		end)
	end)

	SuiteTest("Sniper tour: mouse hints only on the steps whose zone is a real click, and only known buttons", function()
		WithWindow({}, function(env)
			for i, step in ipairs(env.def.steps) do
				if step.mouse ~= nil then
					AssertTrue(MOUSE[step.mouse] == true, "step " .. i .. " mouse hint is a known button")
				end
			end
			AssertEq(env.def.steps[1].mouse, "left", "start: a left click")
			AssertEq(env.def.steps[5].mouse, nil, "summary: no click")
			AssertEq(env.def.steps[6].mouse, nil, "reference: no click")
		end)
	end)

	SuiteTest("Sniper tour: every title and text is in es and en within the limits", function()
		WithWindow({}, function(env)
			for i, step in ipairs(env.def.steps) do
				local title = Agio.Strings.Entry(STRINGS_NS, step.title)
				local text = Agio.Strings.Entry(STRINGS_NS, step.text)
				for _, lang in ipairs({ "es", "en" }) do
					AssertTrue(type(title[lang]) == "string" and title[lang] ~= "", "step " .. i .. " title has " .. lang)
					AssertTrue(Words(title[lang]) >= 1 and Words(title[lang]) <= 3, "step " .. i .. " title " .. lang .. " is 1 to 3 words")
					AssertTrue(type(text[lang]) == "string" and text[lang] ~= "", "step " .. i .. " text has " .. lang)
					AssertTrue(Chars(text[lang]) <= 110, "step " .. i .. " text " .. lang .. " is at most 110 characters")
					AssertTrue(not text[lang]:find("!", 1, true), "step " .. i .. " text " .. lang .. " has no exclamation mark")
				end
			end
		end)
	end)

	SuiteTest("Sniper tour: no two steps in a row open with the same word, in either language", function()
		WithWindow({}, function(env)
			for _, lang in ipairs({ "es", "en" }) do
				local previous = nil
				for i, step in ipairs(env.def.steps) do
					local first = Agio.Strings.Entry(STRINGS_NS, step.text)[lang]:match("^(%S+)"):lower()
					AssertTrue(first ~= previous, "step " .. i .. " opens differently from the step before in " .. lang)
					previous = first
				end
			end
		end)
	end)

	SuiteTest("Sniper tour: the Spanish texts are neutral (no voseo) and never say ganga", function()
		WithWindow({}, function(env)
			local banned = { "podés", "querés", "tenés", "elegí", "sabés", "fijate", "pulsá", "tocá", "ganga", " vos " }
			for _, step in ipairs(env.def.steps) do
				for _, key in ipairs({ step.title, step.text }) do
					local es = Agio.Strings.Entry(STRINGS_NS, key).es:lower()
					for _, word in ipairs(banned) do
						AssertTrue(not es:find(word, 1, true), key .. " has no \"" .. word .. "\"")
					end
				end
			end
		end)
	end)

	SuiteTest("Sniper tour: with no lots and a first day, the zones resolve to shown frames and nothing is written", function()
		WithWindow({ notice = "first" }, function(env)
			local def = env.def
			AssertTrue(AllShown(ZoneOf(def, "start")), "start: the buttons and the status are shown")
			AssertTrue(AllShown(ZoneOf(def, "limits")), "limits: both thresholds are shown")
			AssertTrue(AllShown(ZoneOf(def, "categories")), "categories: the category card is shown")
			AssertTrue(AllShown(ZoneOf(def, "results")), "results: the header and the list are shown")
			AssertTrue(AllShown(ZoneOf(def, "summary")), "summary: the aside is shown")
			local reference = ZoneOf(def, "reference")
			AssertEq(#reference, 2, "reference: the % header and the empty list of a house with no scan day")
			AssertTrue(AllShown(reference), "reference: both frames are shown")
			def.steps[6].reveal(nil)
			AssertEq(env.writes(), 0, "the tour wrote no preference and started nothing")
		end)
	end)

	SuiteTest("Sniper tour: with lots and no notice, the reference zone is the % header alone", function()
		WithWindow({ groups = { Group("i:901", 901, "Test item") }, notice = nil }, function(env)
			local reference = ZoneOf(env.def, "reference")
			AssertEq(#reference, 1, "only the % header: no notice and no empty list while lots are shown")
			AssertTrue(AllShown(ZoneOf(env.def, "results")), "the results zone is shown with lots")
			env.root:SetGroupExpandedForTests("i:901", true)
			AssertTrue(AllShown(ZoneOf(env.def, "results")), "the results zone stays shown once a lot group is opened")
			env.def.steps[6].reveal(nil)
			AssertEq(env.writes(), 0, "opening and revealing a lot buys nothing")
		end)
	end)

	SuiteTest("Sniper tour: the few-days notice is part of the reference zone, with its text", function()
		WithWindow({ groups = { Group("i:902", 902, "Other item") }, notice = "few" }, function(env)
			local zone = ZoneOf(env.def, "reference")
			AssertTrue(zone ~= nil and #zone >= 2, "the notice is shown with the % header")
			local found = false
			for i = 1, #zone do
				if zone[i]:GetText() == FEW_TEXT then
					found = true
				end
			end
			AssertTrue(found, "the reference zone holds the few-days line")
		end)
	end)

	SuiteTest("Sniper tour: a zone that is not there is nil, without an error", function()
		WithWindow({ aside = false, groups = { Group("i:903", 903, "Third item") }, notice = nil }, function(env)
			AssertEq(ZoneOf(env.def, "summary"), nil, "no aside, no summary zone")
			AssertEq(Agio.UI.SniperView.TourZone("unknown"), nil, "an unknown zone is nil")
			Agio.UI.SniperView.TourReveal("unknown")
			AssertTrue(ZoneOf(env.def, "start") ~= nil, "the other zones stay")
		end)
	end)
end
