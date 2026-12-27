-- Offline tests of the buy lists window's guided-tour steps (addons/Agio_AH/UI/Tours/Lists.lua), shared by the Auction
-- House Buy and Ver subasta tours: the lists window has no tour of its own, its six steps are shared without copies and
-- close on the minimise button or strip, each has its title and text in es and en within the limits, the Spanish is
-- neutral with no voseo, every zone resolves to a shown frame of the window built on a small frame stub (nil when the zone
-- is missing, hidden, or the window is a strip; the refresh step is skipped in browse mode), and no step clicks, writes or
-- changes a list. Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Quick = Agio.UI.QuickBuyList
	local Tour = Agio.Tour

	local STRINGS = "tour_buy"
	local MAX_TEXT_CHARS = 110
	local MAX_TITLE_WORDS = 3
	local MOUSE_HINTS = { left = true, middle = true, right = true, drag = true }
	local BANNED_STARTS = { "aquí", "este", "esta", "en esta", "here", "this", "in this" }
	local BuyDef = Tour.Get("ah", "buy")
	local BrowseDef = Tour.Get("ah", "buy_browse")
	local ListSteps = Agio.UI and Agio.UI.AHTourListSteps or {}

	-- ---------------------------------------------------------------------------
	-- Frame stub (the one of quick_buy_list_load.lua): anchors, sizes, texts, scripts, hooks and visibility.
	-- ---------------------------------------------------------------------------
	local CHAR_W = 7
	local M = {}
	local Meta = {}
	local function Noop() end
	local FIELDS = { CloseButton = true, ScrollBar = true, Instructions = true }
	Meta.__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") and not FIELDS[k] then
			return Noop
		end
		return nil
	end

	local function NewObj(kind, parent)
		return setmetatable({
			_kind = kind, _parent = parent, _points = {}, _scripts = {}, _hooks = {},
			_shown = true, _enabled = true, _text = "",
		}, Meta)
	end

	local function Scale()
		return 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
	end

	M.SetPoint = function(self, point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, rel, relPoint, x
		end
		local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		for i = #self._points, 1, -1 do
			if self._points[i].point == point then
				table.remove(self._points, i)
			end
		end
		self._points[#self._points + 1] = entry
	end
	M.ClearAllPoints = function(self)
		self._points = {}
	end
	M.SetAllPoints = function(self, rel)
		M.SetPoint(self, "TOPLEFT", rel)
		M.SetPoint(self, "BOTTOMRIGHT", rel)
	end
	M.SetSize = function(self, w, h)
		self._w, self._h = w, h
	end
	M.SetWidth = function(self, w)
		self._w = w
	end
	M.SetHeight = function(self, h)
		self._h = h
	end
	M.GetWidth = function(self)
		if self._w then
			return self._w
		end
		local left, right
		for i = 1, #self._points do
			local p = self._points[i]
			if p.point:find("LEFT", 1, true) then
				left = p
			elseif p.point:find("RIGHT", 1, true) then
				right = p
			end
		end
		if left and right and left.rel and left.rel.GetWidth then
			return (left.rel:GetWidth() + right.x) - left.x
		end
		return 0
	end
	M.GetHeight = function(self)
		return self._h or 0
	end
	M.GetFrameLevel = function()
		return 1
	end
	M.GetEffectiveScale = function()
		return 1
	end
	M.Show = function(self)
		self._shown = true
	end
	M.Hide = function(self)
		self._shown = false
	end
	M.SetShown = function(self, on)
		self._shown = on and true or false
	end
	M.IsShown = function(self)
		return self._shown == true
	end
	M.IsVisible = function(self)
		return self._shown == true
	end
	M.IsMouseOver = function()
		return false
	end
	M.Enable = function(self)
		self._enabled = true
	end
	M.Disable = function(self)
		self._enabled = false
	end
	M.SetScript = function(self, name, fn)
		self._scripts[name] = fn
	end
	M.HookScript = function(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	M.GetScript = function(self, name)
		return self._scripts[name]
	end
	M.SetText = function(self, text)
		self._text = tostring(text or "")
	end
	M.GetText = function(self)
		return self._text
	end
	M.GetStringWidth = function(self)
		return #self._text * CHAR_W * Scale()
	end
	M.CreateFontString = function(self)
		return NewObj("FontString", self)
	end
	M.CreateTexture = function(self)
		return NewObj("Texture", self)
	end
	M.CreateMaskTexture = M.CreateTexture
	M.SetFocus = function() end
	M.ClearFocus = function() end

	local function Fire(obj, name, ...)
		local script = obj._scripts[name]
		if script then
			script(obj, ...)
		end
		for _, fn in ipairs(obj._hooks[name] or {}) do
			fn(obj, ...)
		end
	end

	-- ---------------------------------------------------------------------------
	-- Helpers
	-- ---------------------------------------------------------------------------
	local function WithStub(fn)
		local savedCreate, savedParent = _G.CreateFrame, _G.UIParent
		local savedEntries = PriceRefresh.Entries
		local savedLang = Agio.db.uiLanguage
		local AHFrame = Agio.UI.AHFrame
		local savedOpenBrowse = AHFrame.OpenBrowse
		_G.CreateFrame = function(kind, _, parent)
			return NewObj(kind, parent)
		end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil)
		PriceRefresh.Entries = function()
			return {}
		end
		-- The lists window alone: the Auction House window it opens beside it is tested elsewhere.
		AHFrame.OpenBrowse = function()
			return false
		end
		Agio.db.uiLanguage = "es"
		local ok, err = pcall(fn)
		if Quick.IsShown() then
			local w = Quick.WindowForTests()
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
		_G.CreateFrame, _G.UIParent = savedCreate, savedParent
		PriceRefresh.Entries = savedEntries
		AHFrame.OpenBrowse = savedOpenBrowse
		Agio.db.uiLanguage = savedLang
		if not ok then
			error(err, 0)
		end
	end

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
		local telas = Model.CreateList("Telas")
		Model.AddItem(telas, 2592)
		Model.AddItem(Model.CreateGroup(telas, "Seda"), 14047)
		Agio.db.windowLayout.quickList = { activeList = telas.id }
		return telas
	end

	local function Close()
		local w = Quick.WindowForTests()
		if w.frame:IsShown() then
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
	end

	--- The six content steps of the buy lists window shared by the Auction House Buy and browse tours.
	local function Steps()
		AssertEq(#ListSteps, 6, "six shared buy lists steps")
		return ListSteps
	end

	--- The last step of a tour: the lists window's minimise button, or its strip when minimised.
	local function MinimiseStep(def)
		AssertTrue(def ~= nil, "the Auction House tour exists")
		return def.steps[#def.steps]
	end

	--- A fake Auction House window whose lists zone is the real buy lists zone.
	local function HouseWithListsZone()
		return { tourParts = { lists = function() return Quick.TourListsZone() end } }
	end

	--- Runs the title or text of a step in one language, by switching the interface language of the test stub.
	local function TextOf(key, lang)
		local savedLang = Agio.db.uiLanguage
		Agio.db.uiLanguage = lang
		local text = Agio.Strings.T(STRINGS, key)
		Agio.db.uiLanguage = savedLang
		return text
	end

	local function CharCount(s)
		local _, n = tostring(s):gsub("[^\128-\191]", "")
		return n
	end

	local function WordCount(s)
		local n = 0
		for _ in tostring(s):gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	--- Every frame a zone returns is a shown frame of the window.
	local function AssertShown(zone, msg)
		AssertTrue(zone ~= nil, msg .. ": the zone is there")
		if zone.IsVisible then
			AssertTrue(zone:IsVisible(), msg .. ": the frame is shown")
			return
		end
		for i = 1, #zone do
			AssertTrue(zone[i]:IsVisible(), msg .. ": every frame of the zone is shown")
		end
	end

	--- What the buy lists store holds, for the check that no step changes a list.
	local function Snapshot()
		local out = {}
		local lists = Model.GetLists()
		for i = 1, #lists do
			local l = lists[i]
			out[#out + 1] = tostring(l.id) .. ":" .. #l.items .. ":" .. #l.groups
			for j = 1, #l.groups do
				out[#out + 1] = tostring(l.groups[j].name) .. "/" .. #l.groups[j].items
			end
		end
		return table.concat(out, "|")
	end

	-- ---------------------------------------------------------------------------
	-- Tests
	-- ---------------------------------------------------------------------------

	Test("Buy lists tour: shared by the Auction House Buy and browse tours; the lists window has no tour of its own", function()
		AssertEq(Tour.Get("quicklist", nil), nil, "the lists window has no tour")
		AssertEq(Tour.Get("quicklist", "_"), nil, "neither under the no-section id")
		AssertTrue(BuyDef ~= nil and BrowseDef ~= nil, "the Auction House Buy and browse tours exist")
		local function Tail(def)
			local out = {}
			for i = #def.steps - 6, #def.steps do
				out[#out + 1] = def.steps[i]
			end
			return out
		end
		local buyTail, browseTail = Tail(BuyDef), Tail(BrowseDef)
		AssertEq(#buyTail, 7, "six lists steps plus the minimise step")
		AssertEq(#browseTail, 7, "the same seven steps in browse mode")
		for i = 1, 6 do
			AssertEq(buyTail[i].title, ListSteps[i].title, "shared step " .. i .. " is the list step " .. buyTail[i].title)
			AssertTrue(buyTail[i] == ListSteps[i], "the Buy tour shares step " .. i .. " without a copy")
			AssertTrue(browseTail[i] == buyTail[i], "the browse tour shares step " .. i .. " without a copy")
			AssertEq(buyTail[i].key, nil, "step " .. i .. " has no key: there is one tour")
		end
		AssertEq(buyTail[7].title, "buy_lists_title", "the last step is the lists minimize button or strip")
		AssertTrue(buyTail[7] == browseTail[7], "both tours share the last lists step")
		AssertEq(buyTail[7].mouse, "left", "the last lists step asks for a left click")
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local w = Quick.WindowForTests()
			AssertEq(Tour.HasTour(w.frame), false, "the lists window shows no guide of its own")
			AssertEq(w.frame.helpButton:IsShown(), false, "and no \"?\"")
			Tour.TryAuto(w.frame)
			AssertEq(Tour.ForTests.run(), nil, "and starts no automatic tour")
		end)
	end)

	Test("Buy lists tour: every step has a title and a text in es and en: 1 to 3 words, one sentence of at most 110 characters", function()
		local steps = Steps()
		for i = 1, #steps do
			local step = steps[i]
			AssertTrue(type(step.at) == "function", "step " .. i .. " has its zone")
			AssertTrue(type(step.title) == "string" and type(step.text) == "string", "step " .. i .. " has its keys")
			for _, lang in ipairs({ "es", "en" }) do
				local title = TextOf(step.title, lang)
				local text = TextOf(step.text, lang)
				AssertTrue(title ~= step.title and title ~= "", "step " .. i .. " has a " .. lang .. " title")
				AssertTrue(text ~= step.text and text ~= "", "step " .. i .. " has a " .. lang .. " text")
				AssertTrue(WordCount(title) >= 1 and WordCount(title) <= MAX_TITLE_WORDS,
					"step " .. i .. " " .. lang .. " title has 1 to 3 words: " .. title)
				AssertTrue(CharCount(text) <= MAX_TEXT_CHARS,
					"step " .. i .. " " .. lang .. " text is at most 110 characters: " .. text)
				local _, stops = text:gsub("[%.!%?]", "")
				AssertEq(stops, 1, "step " .. i .. " " .. lang .. " text is one sentence: " .. text)
				AssertTrue(not text:find("!", 1, true) and not text:find("¡", 1, true), "no exclamation in step " .. i .. " " .. lang)
				local start = text:lower():gsub("^%s+", "")
				for _, banned in ipairs(BANNED_STARTS) do
					AssertTrue(start:sub(1, #banned + 1) ~= banned .. " " and start ~= banned,
						"step " .. i .. " " .. lang .. " does not start with '" .. banned .. "'")
				end
			end
			if step.mouse ~= nil then
				AssertTrue(MOUSE_HINTS[step.mouse] == true, "step " .. i .. " has a known mouse hint")
			end
		end
	end)

	Test("Buy lists tour: the steps walk the window from top to bottom (lists, adding, prices, order, items, groups), no two neighbours start alike", function()
		local steps = Steps()
		local order = { "picker_title", "add_title", "refresh_title", "order_title", "row_title", "group_title" }
		AssertEq(#steps, #order, "one step per main zone")
		for i = 1, #order do
			AssertEq(steps[i].title, order[i], "step " .. i .. " is " .. order[i])
		end
		local function FirstWord(key)
			return (TextOf(key, "es"):lower():match("^(%S+)") or "")
		end
		for i = 2, #steps do
			AssertTrue(FirstWord(steps[i - 1].text) ~= FirstWord(steps[i].text), "steps " .. (i - 1) .. " and " .. i .. " do not start alike")
		end
	end)

	Test("Buy lists tour: the Spanish texts are neutral with tú, never voseo", function()
		local steps = Steps()
		local VOSEO = { "podés", "elegí", "tenés", "querés", "hacé", "mirá", "pulsá", "sabés", "arrastrá", "vos", "sos" }
		for i = 1, #steps do
			for _, key in ipairs({ steps[i].title, steps[i].text }) do
				local plain = TextOf(key, "es"):lower():gsub("\194[\161\191]", " "):gsub("[%.,;:!%?]", " ")
				local es = " " .. plain .. " "
				for _, word in ipairs(VOSEO) do
					AssertTrue(not es:find(" " .. word .. " ", 1, true), "no voseo form '" .. word .. "' in " .. key)
				end
			end
		end
	end)

	Test("Buy lists tour: with the window open on a list of items and a group, every zone is a shown frame", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local w = Quick.WindowForTests()
			local steps = Steps()
			AssertEq(#steps, 6, "the six zones of the window")
			for i = 1, #steps do
				local zone = steps[i].at(w.frame)
				if zone ~= nil then
					if zone.IsVisible then
						AssertTrue(zone:IsVisible(), "step " .. i .. " is a shown frame")
					else
						for j = 1, #zone do
							AssertTrue(zone[j]:IsVisible(), "step " .. i .. " joins only shown frames")
						end
					end
				end
			end
			AssertShown(steps[1].at(w.frame), "picker: the list name and the Listas button")
			AssertShown(steps[2].at(w.frame), "search and add: the search box")
			AssertShown(steps[3].at(w.frame), "prices: the refresh button and the status")
			AssertShown(steps[4].at(w.frame), "order: the count and the order bar")
			AssertShown(steps[5].at(w.frame), "items: the first item row is drawn")
			AssertShown(steps[6].at(w.frame), "groups: the group of the list is drawn")
		end)
	end)

	Test("Buy lists tour: an empty list has no item row and no group step, and the add step still shows", function()
		WithStub(function()
			Agio.db.shoppingLists = {}
			Agio.db.windowLayout = {}
			Transfer.ClearUndo()
			local solo = Model.CreateList("Solo")
			Agio.db.windowLayout.quickList = { activeList = solo.id }
			Close()
			Quick.Show()
			local w = Quick.WindowForTests()
			local steps = Steps()
			AssertShown(steps[2].at(w.frame), "the add step shows on an empty list")
			AssertEq(steps[5].at(w.frame), nil, "no item row in an empty list")
			AssertEq(steps[6].at(w.frame), nil, "no group, so no group step")
		end)
	end)

	Test("Buy lists tour: the group step reveals its group with the window's own scroll and changes nothing", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local steps = Steps()
			local before = Snapshot()
			local active = Quick.ActiveListId()
			local group = steps[6].at(Quick.WindowForTests().frame)
			AssertTrue(group ~= nil, "the group is drawn")
			AssertEq(group._kind, "group", "it is a group, not the unresolved section")
			AssertTrue(type(steps[6].reveal) == "function", "a zone inside the scroll has its reveal")
			steps[6].reveal(Quick.WindowForTests().frame)
			AssertShown(steps[6].at(Quick.WindowForTests().frame), "the group is still shown after the reveal")
			AssertEq(Snapshot(), before, "the reveal changes no list")
			AssertEq(Quick.ActiveListId(), active, "the active list stays")
		end)
	end)

	Test("Buy lists tour: in browse mode the refresh step is skipped, and the working list controls still light their zones", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local frame = Quick.WindowForTests().frame
			local savedBrowse = Agio.AH.IsBrowse
			Agio.AH.IsBrowse = function() return true end
			local ok, err = pcall(function()
				local steps = Steps()
				AssertShown(steps[1].at(frame), "picker works in browse mode")
				AssertShown(steps[2].at(frame), "add works in browse mode")
				AssertEq(steps[3].at(frame), nil, "refresh is skipped in browse mode: its button only refuses the action")
				AssertShown(steps[4].at(frame), "order works in browse mode")
				AssertShown(steps[5].at(frame), "row works in browse mode: a click selects the item in the Buy/Prices view")
				AssertShown(steps[6].at(frame), "group works in browse mode")
			end)
			Agio.AH.IsBrowse = savedBrowse
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Buy lists tour: a minimised window is a strip: the six content steps are skipped and only the strip step is shown", function()
		WithStub(function()
			Reset()
			Agio.db.windowLayout.quickList.minimized = true
			Close()
			Quick.Show()
			AssertEq(Quick.IsMinimised(), true, "the window is a strip")
			local w = Quick.WindowForTests()
			local frame = w.frame
			local steps = Steps()
			for i = 1, #steps do
				AssertEq(steps[i].at(frame), nil, "step " .. i .. " is nil on the strip")
			end
			AssertTrue(MinimiseStep(BuyDef).at(HouseWithListsZone()) == w.strip, "the Buy tour's last step lights the strip")
			AssertTrue(MinimiseStep(BrowseDef).at(HouseWithListsZone()) == w.strip, "the browse tour's last step lights the strip")
		end)
	end)

	Test("Buy lists tour: the Auction House lists zone is the minimise button, or the strip when minimised, in browse mode too", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local w = Quick.WindowForTests()
			AssertEq(Quick.TourListsZone(), w.minimiseBtn, "open lists: the zone is the minimise button")
			AssertTrue(MinimiseStep(BuyDef).at(HouseWithListsZone()) == w.minimiseBtn, "the last step lights the minimise button")
			local savedBrowse = Agio.AH.IsBrowse
			Agio.AH.IsBrowse = function() return true end
			AssertEq(Quick.TourListsZone(), w.minimiseBtn, "browse mode: the zone is still the minimise button")
			AssertTrue(MinimiseStep(BrowseDef).at(HouseWithListsZone()) == w.minimiseBtn, "the browse tour's last step lights it too")
			Agio.AH.IsBrowse = savedBrowse
			Close()
			Agio.db.windowLayout.quickList.minimized = true
			Quick.Show()
			local wm = Quick.WindowForTests()
			AssertEq(Quick.TourListsZone(), wm.strip, "minimised lists: the zone is the strip")
			AssertEq(wm.strip:IsVisible(), true, "the strip is shown")
		end)
	end)

	Test("Buy lists tour: a closed window gives nil for every zone, without error, and a nil window too", function()
		WithStub(function()
			Reset()
			Close()
			local frame = Quick.WindowForTests().frame
			local steps = Steps()
			for i = 1, #steps do
				AssertEq(steps[i].at(frame), nil, "step " .. i .. " is nil while the window is hidden")
				AssertEq(steps[i].at(nil), nil, "step " .. i .. " is nil without a window")
			end
			AssertEq(MinimiseStep(BuyDef).at(HouseWithListsZone()), nil, "the minimise step is nil while the lists window is hidden")
			AssertEq(MinimiseStep(BrowseDef).at(HouseWithListsZone()), nil, "and in browse mode too")
		end)
	end)

	Test("Buy lists tour: no step clicks, adds, moves, removes or renames: the lists are the same after every zone and reveal", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local frame = Quick.WindowForTests().frame
			local before = Snapshot()
			local active = Quick.ActiveListId()
			local steps = Steps()
			for i = 1, #steps do
				steps[i].at(frame)
				if steps[i].reveal then
					steps[i].reveal(frame)
				end
			end
			AssertEq(Snapshot(), before, "no list, group or item changed")
			AssertEq(Quick.ActiveListId(), active, "the active list did not change")
		end)
	end)
end
