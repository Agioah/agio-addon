-- Offline tests of the farming windows: the farm widget (Agio_Farm/UI/FarmWidget.lua) in both modes and the Farming
-- page of the configuration window (Agio_Farm/UI/ConfigFarmPage.lua). The frames are a small stub of the widget API (CreateFrame, the
-- FontStrings, the textures); the global CreateFrame and UIParent are restored afterwards. Loaded by tests/run.lua:
--   assert(loadfile("../tests/farm_ui.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	-- The Dashboard UI files these tests read, loaded here when no earlier test file has loaded them.
	local DASH = "Agio/UI/"
	if not Agio.UI.ConfigText then
		assert(loadfile(DASH .. "Config/ConfigStrings.lua"))()
	end
	if not (Agio.UI.ConfigPages and Agio.UI.ConfigPages.Farm) then
		assert(loadfile("Agio_Farm/UI/ConfigFarmPage.lua"))()
	end
	local Widget = Agio.FarmWidget

	-- ---------------------------------------------------------------------------
	-- Frame stub
	-- ---------------------------------------------------------------------------
	local function Noop() end
	local M = {}
	local Meta = {}
	Meta.__index = function(t, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		-- Capitalised widget methods are no-ops, except the children a template may not have (WindowShell tests them).
		if type(k) == "string" and k:match("^%u") and k ~= "CloseButton" and k ~= "NineSlice" and k ~= "ScrollBar" then
			return Noop
		end
		return nil
	end

	local function NewPiece(kind, parent)
		local p = setmetatable({ __type = kind, __parent = parent, __shown = true, __text = "", __w = 100, __h = 100,
			__alpha = 1, __enabled = true, __scripts = {}, __points = {} }, Meta)
		return p
	end

	function M:SetText(t) self.__text = tostring(t or "") end
	function M:GetText() return self.__text or "" end
	function M:SetShown(v) self.__shown = v and true or false end
	function M:Show() self.__shown = true end
	function M:Hide() self.__shown = false end
	function M:IsShown() return self.__shown == true end
	function M:IsVisible() return self.__shown == true end
	function M:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
	function M:SetWidth(w) self.__w = w or 0 end
	function M:SetHeight(h) self.__h = h or 0 end
	function M:GetWidth() return self.__w end
	function M:GetHeight() return self.__h end
	-- The resize limits the shell and the widget give the frame: {minW, minH, maxW, maxH}.
	function M:SetResizeBounds(minW, minH, maxW, maxH) self.__bounds = { minW, minH, maxW, maxH } end
	function M:SetAlpha(a) self.__alpha = a end
	function M:GetAlpha() return self.__alpha or 1 end
	function M:SetVertexColor(r, g, b, a) self.__vcolor = { r, g, b, a } end
	function M:SetEnabled(v) self.__enabled = v ~= false end
	function M:IsEnabled() return self.__enabled ~= false end
	function M:SetScript(event, fn) self.__scripts[event] = fn end
	function M:GetScript(event) return self.__scripts[event] end
	function M:HookScript(event, fn)
		local prev = self.__scripts[event]
		self.__scripts[event] = function(...)
			if prev then
				prev(...)
			end
			return fn(...)
		end
	end
	function M:GetParent() return self.__parent end
	function M:ClearAllPoints() self.__points = {} end
	function M:SetPoint(point, rel, relPoint, x, y)
		self.__points[#self.__points + 1] = { point, rel, relPoint, x, y }
	end
	function M:SetAllPoints() end
	function M:CreateTexture() return NewPiece("Texture", self) end
	function M:CreateMaskTexture() return NewPiece("Texture", self) end
	function M:CreateFontString() return NewPiece("FontString", self) end
	-- The width of the drawn text: the client's colour codes take no room (as in the game).
	function M:GetStringWidth()
		local shown = (self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		return #shown * 6
	end
	function M:GetStringHeight() return 12 end
	function M:GetLeft() return 0 end
	function M:GetTop() return 0 end
	function M:GetBottom() return 0 end
	function M:GetRight() return 0 end
	function M:GetEffectiveScale() return 1 end
	function M:GetScale() return 1 end
	function M:GetFrameLevel() return 1 end
	function M:GetNumChildren() return 0 end

	local saved = {}
	local function Save(name)
		saved[#saved + 1] = { name, rawget(_G, name) }
	end

	-- Runs fn with the stub installed; every replaced global and the configuration it touches are restored afterwards.
	local function WithStub(fn)
		Widget.ResetForTests()
		Save("CreateFrame")
		Save("UIParent")
		Save("UnitName")
		Save("UISpecialFrames")
		Save("NineSliceUtil")
		_G.UISpecialFrames = {}
		-- The Blizzard base applies its NineSlice layouts through NineSliceUtil: a no-op here, so the base parts still exist.
		_G.NineSliceUtil = { ApplyLayoutByName = function() end }
		_G.UIParent = NewPiece("Frame", nil)
		_G.CreateFrame = function(frameType, name, parent, template)
			local f = NewPiece(frameType or "Frame", parent)
			f.__name, f.__template = name, template
			if name then
				Save(name)
				_G[name] = f
			end
			return f
		end
		_G.UnitName = function() return "Tester" end
		local savedAlpha, savedLayout = Agio.Config.Get("farmWindowAlpha"), nil
		savedLayout = Agio.db and Agio.db.windowLayout and Agio.db.windowLayout.farmWidget
		local ok, err = pcall(fn)
		Agio.Config.Set("farmWindowAlpha", savedAlpha)
		if Agio.db and Agio.db.windowLayout then
			Agio.db.windowLayout.farmWidget = savedLayout
		end
		if Widget.IsShown() then
			Widget.Hide()
		end
		for i = #saved, 1, -1 do
			_G[saved[i][1]] = saved[i][2]
		end
		saved = {}
		if not ok then
			error(err, 0)
		end
	end

	local function FreshDb()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
	end

	-- Runs fn with the interface language set to `lang`, then restores the saved one.
	local function InLang(lang, fn)
		local saved = Agio.Config.Get("uiLanguage")
		Agio.Config.Set("uiLanguage", lang)
		local ok, err = pcall(fn)
		Agio.Config.Set("uiLanguage", saved)
		if not ok then
			error(err, 0)
		end
	end

	local function Snap(state, items, recent, extra)
		local s = {
			state = state or "idle", elapsedSeconds = 3725, money = 12000, itemsValue = 5000, total = 17000,
			goldPerHour = 16400, itemCount = 3, priciest = nil, recent = recent or {}, items = items or {},
		}
		for k, v in pairs(extra or {}) do
			s[k] = v
		end
		return s
	end

	local function Entry(id, name, qty, value, quality)
		return { itemKey = "i:" .. id, icon = 134400, name = name, quality = quality or 2, qty = qty, value = value, at = 1 }
	end

	-- ---------------------------------------------------------------------------
	-- Widget: pure helpers
	-- ---------------------------------------------------------------------------
	Test("Farm widget: the running time reads hh:mm:ss, hours are not capped at 24", function()
		AssertEq(Agio.LocalTime.DurationText(0), "00:00:00", "zero")
		AssertEq(Agio.LocalTime.DurationText(3725), "01:02:05", "one hour, two minutes, five seconds")
		AssertEq(Agio.LocalTime.DurationText(90000), "25:00:00", "hours above 24 are kept")
		AssertEq(Agio.LocalTime.DurationText(-5), "00:00:00", "negative time counts as zero")
	end)

	Test("Farm widget: the item list keeps the valued entries only, newest first, at most ten", function()
		local recent = {}
		for i = 1, 12 do
			recent[i] = Entry(i, "Objeto " .. i, 1, (i % 3 == 0) and 0 or i * 100)
		end
		local list = Widget.VisibleRecent(Snap("running", {}, recent))
		AssertEq(#list, 8, "twelve entries, four of them zero value: eight are listed")
		AssertEq(list[1].itemKey, "i:1", "the order of the snapshot is kept (newest first)")
		for _, e in ipairs(list) do
			AssertTrue((e.value or 0) > 0, "no zero-value entry is listed")
		end
		local many = {}
		for i = 1, 14 do
			many[i] = Entry(100 + i, "Lote " .. i, 1, 50)
		end
		AssertEq(#Widget.VisibleRecent(Snap("running", {}, many)), 10, "the list shows at most ten entries")
	end)

	Test("Farm widget: the primary button label follows the session state", function()
		AssertEq(Widget.PrimaryKey("idle"), "btn_start", "idle starts")
		AssertEq(Widget.PrimaryKey("running"), "btn_pause", "running pauses")
		AssertEq(Widget.PrimaryKey("paused"), "btn_resume", "paused continues")
		AssertEq(Widget.ModeOf(nil), "full", "the default mode is full")
		AssertEq(Widget.ModeOf("compact"), "compact", "compact is kept")
		AssertEq(Widget.ModeOf("garbage"), "full", "an unknown mode falls back to full")
	end)

	-- ---------------------------------------------------------------------------
	-- Widget: the window
	-- ---------------------------------------------------------------------------
	Test("Farm widget: /agio farm shows and hides the window", function()
		FreshDb()
		WithStub(function()
			AssertEq(Widget.Toggle(), true, "the toggle opens the window")
			AssertEq(Widget.IsShown(), true, "the window is shown")
			local st = Widget.StateForTests()
			AssertEq(st.mode, "full", "the first open is the full mode")
			AssertEq(st.leftShown, true, "the full mode shows the left panel")
			AssertEq(st.footerShown, false, "and not the compact footer strip")
			AssertEq(Widget.Toggle(), false, "a second toggle hides it")
			AssertEq(Widget.IsShown(), false, "hidden again")
			AssertEq(Agio.db.windowLayout.farmWidget.open, false, "the closed state is remembered")
		end)
	end)

	Test("Farm widget: with farmAutoStart on it stays hidden until the first loot, then opens once", function()
		FreshDb()
		Widget.ResetForTests()
		local realGet = Agio.Config.Get
		Agio.Config.Get = function(key)
			if key == "farmAutoStart" then
				return true
			end
			return realGet(key)
		end
		local ok, err = pcall(function()
			WithStub(function()
				local event = Agio.Contracts.EVENTS.FARM_SESSION_CHANGED
				Agio.Events.Emit(event, Snap("running", nil, nil, { itemCount = 0, money = 0 }))
				AssertEq(Widget.IsShown(), false, "a session that looted nothing leaves the widget hidden")
				Agio.Events.Emit(event, Snap("running", nil, nil, { itemCount = 1, money = 0 }))
				AssertEq(Widget.IsShown(), true, "the first loot shows the widget")
				Widget.Hide()
				Agio.Events.Emit(event, Snap("running", nil, nil, { itemCount = 2, money = 0 }))
				AssertEq(Widget.IsShown(), false, "a later loot does not open it again")
				Agio.Events.Emit(event, Snap("idle", nil, nil, { itemCount = 0, money = 0 }))
				Widget.ResetForTests()
				Agio.Events.Emit(event, Snap("running", nil, nil, { itemCount = 1, money = 0 }))
				AssertEq(Widget.IsShown(), true, "a new session opens it on its first loot again")
			end)
		end)
		Agio.Config.Get = realGet
		Widget.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Farm widget: the mode switch changes the parts shown, and the mode is remembered", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			local st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the mode is compact")
			AssertEq(st.leftShown, false, "compact hides the left panel")
			AssertEq(st.footerShown, true, "compact shows the footer strip")
			AssertEq(Agio.db.windowLayout.farmWidget.mode, "compact", "the mode is stored under windowLayout.farmWidget")
			-- A move or a resize keeps the mode: the shell saves the position fields and the store merges them.
			Agio.Config.SaveLayout("farmWidget", { point = "CENTER", relPoint = "CENTER", x = 40, y = -20, w = 320, h = 200 })
			AssertEq(Agio.db.windowLayout.farmWidget.mode, "compact", "saving the position keeps the mode")
			Widget.Hide()
			Widget.Show()
			AssertEq(Widget.StateForTests().mode, "compact", "after a reopen the compact mode comes back")
			Widget.ToggleMode()
			AssertEq(Agio.db.windowLayout.farmWidget.mode, "full", "back to full is remembered too")
		end)
	end)

	-- The visible text of a figure: its colour codes removed.
	local function VisibleText(text)
		return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	-- The records of one event the widget logs while fn runs (the logger is replaced for the test and restored afterwards).
	local function WithLogSpy(event, fn)
		local records = {}
		local realLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			if evt == event then
				records[#records + 1] = { level = level, data = data }
			end
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn, records)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
	end

	-- A running session of `count` recent items (item i is worth i thousand copper, so the last one is the most valuable).
	local function RecentSession(count)
		local recent = {}
		for i = 1, count do
			recent[i] = Entry(i, "Item " .. i, 1, 1000 * i)
		end
		return Snap("running", { Entry(count, "Item " .. count, 1, 1000 * count) }, recent,
			{ priciest = { itemKey = "i:" .. count, value = 1000 * count } })
	end

	Test("Farm widget compact: the most valuable item is the pinned first row of the list, with its value and its selection", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.Refresh(RecentSession(6))
			local st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the compact view")
			AssertEq(st.pinnedShown, true, "the pinned row shows in the compact view")
			AssertEq(st.pinnedKey, "i:6", "the pinned row is the most valuable item")
			AssertEq(st.priciestName._full, "Item 6", "the pinned row shows the item's name")
			AssertEq(VisibleText(st.pinnedValue), VisibleText(Agio.Money.FormatCompact(6000)), "the pinned row shows its value in the list's money format")
			AssertEq(st.priciestValue:GetParent(), st.priciestLine, "the value is part of the pinned row")
			AssertEq(st.priciestLine:GetHeight(), st.geometry.rowHeight, "the pinned row is one list row high")
			AssertEq(st.priciestLine:GetWidth(), st.right:GetWidth() - st.geometry.listInset, "and as wide as the list's inner width")
			AssertEq(st.priciestLine.__points[1][2], st.right, "the pinned row sits at the top of the list box")
			AssertEq(st.priciestLine.__points[1][3], "TOPLEFT", "by its top left corner")
			AssertEq(st.pinnedSelShown, true, "the selection shows behind the pinned row")
			AssertEq(st.pinnedSel.__points[1][2], st.priciestLine, "the selection follows the pinned row")
			AssertEq(st.recentSlots[1], 1, "the recent rows start under the pinned row")
		end)
	end)

	Test("Farm widget: the most valuable item shows its stack quantity in both modes, and Objetos is the unit count", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleList()
			local item = {
				itemKey = "i:2449", icon = 134400, name = "Raíz de tierra", quality = 1, qty = 6, unitValue = 100,
				source = "npc",
			}
			local snap = Snap("running", { item }, { Entry(2449, "Raíz de tierra", 6, 600, 1) },
				{ priciest = { itemKey = "i:2449", value = 600 }, itemCount = 6, itemsValue = 600 })
			Widget.Refresh(snap)
			local st = Widget.StateForTests()
			AssertEq(VisibleText(st.priciestQty:GetText()), "x6", "full: the most valuable line shows x6")
			AssertEq(VisibleText(st.priciestValue:GetText()), VisibleText(Agio.Money.FormatCompact(600)),
				"full: the most valuable line shows its value")
			AssertEq(st.itemsCountValue, "6", "full: Objetos shows the looted unit count, not a money figure")
			Widget.ToggleMode()
			Widget.Refresh(snap)
			st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the compact view")
			AssertEq(VisibleText(st.priciestQty:GetText()), "x6", "compact: the pinned row shows x6")
			AssertEq(VisibleText(st.pinnedValue), VisibleText(Agio.Money.FormatCompact(600)),
				"compact: the pinned row still shows its value")
		end)
	end)

	Test("Farm widget compact: the recent rows skip the pinned item, and the compact list is the item list without it", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.Refresh(RecentSession(6))
			local st = Widget.StateForTests()
			AssertEq(#st.recentKeys, 5, "five recent rows under the pinned row")
			for _, key in ipairs(st.recentKeys) do
				AssertTrue(key ~= "i:6", "the pinned item is not listed twice")
			end
		end)
		local recent = { Entry(1, "A", 1, 300), Entry(2, "B", 1, 0), Entry(3, "C", 1, 900), Entry(4, "D", 1, 50) }
		local list = Widget.CompactRecent(Snap("running", {}, recent, { priciest = { itemKey = "i:3", value = 900 } }))
		AssertEq(#list, 2, "the pinned item and the zero-value entry are out of the compact list")
		AssertEq(list[1].itemKey, "i:1", "the order of the other items is kept")
		AssertEq(list[2].itemKey, "i:4", "the last one is the fourth item")
		AssertEq(#Widget.CompactRecent(Snap("running", {}, recent)), 3, "with no most valuable item only the zero-value entry is out")
	end)

	Test("Farm widget compact: with no most valuable item the pinned row and its selection are hidden, and the rows start at the top", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			local recent = {}
			for i = 1, 6 do
				recent[i] = Entry(i, "Item " .. i, 1, 1000 * i)
			end
			Widget.Refresh(Snap("running", {}, recent))
			local st = Widget.StateForTests()
			AssertEq(st.pinnedShown, false, "no item, no pinned row")
			AssertEq(st.pinnedKey, nil, "and no pinned key")
			AssertEq(st.priciestShown, false, "the line is hidden")
			AssertEq(st.pinnedSelShown, false, "its selection is hidden too")
			AssertEq(st.rows, 6, "the rows fill the list from the top")
			AssertEq(st.recentSlots[1], 0, "the first row is at the top of the list")
			Widget.Refresh(Snap("idle", {}, {}))
			st = Widget.StateForTests()
			AssertEq(st.pinnedShown, false, "an empty session shows no pinned row")
			AssertEq(st.rows, 0, "and no rows")
			AssertEq(st.footerShown, true, "the footer strip still shows")
		end)
	end)

	Test("Farm widget compact: the first loot is pinned and the empty state is hidden while it shows", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			local recent = { Entry(1, "Item 1", 1, 1000) }
			Widget.Refresh(Snap("running", { Entry(1, "Item 1", 1, 1000) }, recent,
				{ priciest = { itemKey = "i:1", value = 1000 }, itemCount = 1, itemsValue = 1000 }))
			local st = Widget.StateForTests()
			AssertEq(st.pinnedShown, true, "the first loot is the pinned row")
			AssertEq(st.rows, 0, "the recent rows skip the pinned item")
			AssertEq(st.listEmptyShown, false, "the pinned loot hides the empty caption")
			AssertEq(st.listEmptyIconShown, false, "and its bag icon")
			Widget.Refresh(Snap("idle", {}, {}))
			st = Widget.StateForTests()
			AssertEq(st.pinnedShown, false, "an empty session has no pinned row")
			AssertEq(st.listEmptyShown, true, "and shows the empty caption")
			AssertEq(st.listEmptyIconShown, true, "and the bag icon")
		end)
	end)

	Test("Farm widget compact: the footer strip shows the gold per hour, the coins, the time and the items, and cuts its left text to fit", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.Refresh(RecentSession(6))
			local st = Widget.StateForTests()
			AssertEq(st.footerShown, true, "the footer strip is shown in the compact view")
			AssertEq(st.footerRate:GetParent(), st.footer, "the footer holds its texts")
			AssertEq(VisibleText(st.footerRateText), VisibleText(Agio.Strings.T("farm_widget", "per_hour", Agio.Money.FormatCompact(16400))),
				"the gold per hour leads the footer")
			AssertEq(VisibleText(st.footerRestText), VisibleText(Agio.Strings.T("farm_widget", "footer_rest", VisibleText(st.footerCoins),
				Agio.LocalTime.DurationText(3725))), "then the coins and the time")
			AssertEq(st.footerItemsText, Agio.Strings.T("farm_widget", "compact_items", 3), "the item count is at the right")
			-- A narrow window: the left text is cut with an ellipsis, and the three texts still fit the strip.
			st.frame:SetWidth(180)
			Widget.Layout()
			st = Widget.StateForTests()
			AssertEq(VisibleText(st.footerRest:GetText()):sub(-3), "…", "the coins and the time are cut with an ellipsis")
			AssertTrue(not st.footerRest:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):find("|c", 1, true),
				"the cut never stops inside a colour code")
			AssertTrue(#st.footerRest:GetText() < #st.footerRestText, "the shown text is shorter than the full one")
			AssertEq(st.footerItems:GetText(), Agio.Strings.T("farm_widget", "compact_items", 3), "the item count is never cut")
			local inner = st.frame:GetWidth() - 2 * st.geometry.footerInset - 16
			AssertTrue(st.footerRate:GetStringWidth() + 4 + st.footerRest:GetStringWidth() + 4 + st.footerItems:GetStringWidth() <= inner,
				"the three texts fit the strip")
		end)
	end)

	Test("Farm widget compact: the default height is 240 and holds the pinned row and five recent rows (the prototype's 25 px rows under a 32 px bar and a 38 px footer); the minimum 200 holds four", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.Refresh(RecentSession(12))
			local st = Widget.StateForTests()
			local g = st.geometry
			AssertEq(st.height, 240, "switching to compact takes the default height of 240")
			AssertEq(g.compactDefaultH, 240, "the compact default is 240 high")
			AssertEq(st.rows, 5, "the default holds five recent rows under the pinned row")
			AssertEq(st.recentSlots[#st.recentSlots], 5, "the fifth row sits at slot 5, under the pinned row")
			-- A resize fills the rows the new size holds at once (the size hook refreshes the widget).
			st.frame:SetHeight(g.resizeMinH)
			Widget.Refresh(RecentSession(12))
			st = Widget.StateForTests()
			AssertEq(st.rows, 4, "the minimum height 200 holds four recent rows")
			AssertEq(st.pinnedShown, true, "and the pinned row")
			AssertEq(st.recentSlots[#st.recentSlots], 4, "the fourth row sits at slot 4, under the pinned row")
		end)
	end)

	Test("Farm widget sizes: full opens 460 x 300 and caps at 640 x 300; compact 260 x 240, min 200, max 320", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local st = Widget.StateForTests()
			local g = st.geometry
			AssertEq(st.width, 460, "a new window opens 460 wide")
			AssertEq(st.height, 300, "and 300 high, the default of the prototype")
			AssertEq(g.fullDefaultW .. "x" .. g.fullDefaultH, "460x300", "the full default constant is 460 x 300")
			AssertEq(g.compactDefaultW .. "x" .. g.compactDefaultH, "260x240", "the compact default is 260 x 240")
			AssertEq(g.fullMinW .. "x" .. g.fullMinH, "380x200", "the full view resizes from 380 x 200")
			AssertEq(g.compactMinW .. "x" .. g.compactMinH, "260x200", "the compact view resizes from 260 x 200")
			AssertEq(g.resizeMaxW, 640, "both views go up to 640 wide")
			AssertEq(g.resizeMaxH, 300, "the full view maximum height is its default while the content is shorter")
			AssertEq(st.frame.__bounds[1] .. "x" .. st.frame.__bounds[2], "380x200", "the frame takes the full minimum when it opens full")
			AssertEq(st.frame.__bounds[3] .. "x" .. st.frame.__bounds[4], "640x300", "and its full bounds end at the default height")
			AssertEq(st.priciestLine.__points[1][5], -6, "the item line sits at the box padding, with no heading above it")
			Widget.Hide()
		end)
	end)

	Test("Farm widget resize limits follow the mode: a switch applies the limits and the size of the view entered", function()
		FreshDb()
		WithStub(function()
			Agio.Config.SaveLayout("farmWidget", { sizes = { compact = { w = 200, h = 240 } } })
			Widget.Show()
			Widget.ToggleMode()
			local st = Widget.StateForTests()
			AssertEq(st.frame.__bounds[1] .. "x" .. st.frame.__bounds[2], "260x200", "compact: the frame takes the compact minimum")
			AssertEq(st.frame.__bounds[3] .. "x" .. st.frame.__bounds[4], "640x321", "and the compact maximum holds the ten rows above the footer")
			AssertEq(st.width .. "x" .. st.height, "260x240", "a stored compact width of 200 is brought up to the 260 minimum")
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.frame.__bounds[1] .. "x" .. st.frame.__bounds[2], "380x200", "full again: the full minimum")
			Widget.Hide()
		end)
	end)

	Test("Farm widget reopen: a compact window saved at 260 wide opens at 260, not at the full minimum", function()
		FreshDb()
		WithStub(function()
			Agio.Config.SaveLayout("farmWidget", { mode = "compact", w = 260, h = 240 })
			Widget.Show()
			local st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the compact view")
			AssertEq(st.width .. "x" .. st.height, "260x240", "it opens at its saved size, within the compact limits")
			Widget.Hide()
		end)
	end)

	Test("Farm widget reopen: a full window saved narrower than 380 opens at the full minimum", function()
		FreshDb()
		WithStub(function()
			Agio.Config.SaveLayout("farmWidget", { mode = "full", w = 300, h = 300 })
			Widget.Show()
			local st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "380x300", "the shell cuts the width to the full minimum")
			Widget.Hide()
		end)
	end)
	Test("Farm widget toasts: a valuable loot shows its item and value while the widget is open, else asks to open it for 5 s", function()
		FreshDb()
		WithStub(function()
			local toasts = {}
			local realNotify = Agio.Kit.Notify
			Agio.Kit.Notify = function(text, kind, duration)
				toasts[#toasts + 1] = { text = text, kind = kind, duration = duration }
			end
			local ok, err = pcall(function()
				InLang("es", function()
					Widget.AlertToast("Hierba", 300)
					AssertEq(#toasts, 1, "closed: one toast")
					AssertEq(
						toasts[1].text,
						"Botín valioso: Hierba · " .. Agio.Money.FormatCompact(300) .. ". Abre el widget de Farm para ver la animación.",
						"closed: the open-the-widget text includes item and value"
					)
					AssertEq(toasts[1].kind, "info", "closed: an info toast")
					AssertEq(toasts[1].duration, 5, "closed: it stays 5 seconds")
					Widget.Show()
					Widget.AlertToast("Hierba", 300)
					AssertEq(#toasts, 2, "open: a second toast")
					AssertEq(toasts[2].text, "Botín valioso: Hierba · " .. Agio.Money.FormatCompact(300), "open: the prototype's item and value text")
					AssertEq(toasts[2].kind, "success", "open: a success toast")
				end)
			end)
			Agio.Kit.Notify = realNotify
			if not ok then
				error(err, 0)
			end
			Widget.Hide()
		end)
	end)

	Test("Farming tab: the four KPI cards carry the prototype's labels and hints, in Spanish and English", function()
		InLang("es", function()
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_sessions"), "Sesiones", "sessions label")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_sessions_hint"), "en este periodo", "sessions hint")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_time"), "Tiempo farmeando", "time label")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_time_hint"), "horas acumuladas", "time hint")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_total"), "Total", "total label")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_total_hint"), "oro más objetos", "total hint")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_rate"), "Oro por hora", "rate label")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_rate_hint"), "promedio del periodo", "rate hint")
		end)
		InLang("en", function()
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_rate"), "Gold per hour", "English rate label")
			AssertEq(Agio.Strings.T("dashboard_farm", "kpi_rate_hint"), "average for the period", "English rate hint")
		end)
	end)

	Test("Farm widget compact: the pinned row's selection is painted by the active skin, and painted again on a live style change", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.Refresh(RecentSession(6))
			local st = Widget.StateForTests()
			local realSelection = Agio.Theme.Selection
			local painted = {}
			Agio.Theme.Selection = function(tex, strength)
				painted[#painted + 1] = tex
				return realSelection(tex, strength)
			end
			local ok, err = pcall(Agio.Theme.NotifyChange, "farm_widget_test")
			Agio.Theme.Selection = realSelection
			if not ok then
				error(err, 0)
			end
			local repainted = false
			for _, tex in ipairs(painted) do
				if tex == st.pinnedSelTex then
					repainted = true
				end
			end
			AssertEq(repainted, true, "the live style change paints the pinned row's selection again")
		end)
	end)

	Test("Farm widget modes: compact opens at 260 x 240 and full at 460 x 300, unless a size is stored", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "460x300", "a new window opens in the full view at 460 x 300")
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the compact view")
			AssertEq(st.width .. "x" .. st.height, "260x240", "switching to compact takes its default size 260 x 240")
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "460x300", "and back to full takes 460 x 300")
			Widget.Hide()
		end)
	end)

	Test("Farm widget modes: the size left in a mode is kept for it and comes back with the mode", function()
		FreshDb()
		WithStub(function()
			Agio.Config.SaveLayout("farmWidget", { mode = "full", w = 500, h = 350 })
			Widget.Show()
			local st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "500x300", "the stored full size opens, cut to the default height")
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "260x240", "compact has no stored size: its default")
			st.frame:SetSize(300, 220)
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "500x300", "full comes back at the size it was left at")
			Widget.ToggleMode()
			st = Widget.StateForTests()
			AssertEq(st.width .. "x" .. st.height, "300x220", "compact comes back at the size it was left at")
			local sizes = Agio.Config.GetLayout("farmWidget").sizes
			AssertEq(sizes.full.w .. "x" .. sizes.full.h, "500x300", "the saved sizes hold the full size")
			AssertEq(sizes.compact.w .. "x" .. sizes.compact.h, "300x220", "and the compact size")
			Widget.Hide()
		end)
	end)

	Test("Farm widget compact: CompactRecent keeps the other items in order and leaves the most valuable one out", function()
		local list = Widget.CompactRecent(RecentSession(3))
		AssertEq(#list, 2, "three recent items, the most valuable one pinned: two rows")
		AssertEq(list[1].itemKey, "i:1", "the first of them")
		AssertEq(list[2].itemKey, "i:2", "then the second")
	end)

	Test("Farm widget: a money loot of 1g 2s 3c shows its coins in gold, silver and copper in both modes, never mixed with the item value", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			-- 10203 copper (1g 2s 3c) of corpse coin, and 653 copper of ore: the coin figure is the first only.
			local snap = Snap("running", nil, nil, { money = 10203, itemsValue = 653, total = 10856, itemCount = 2 })
			Widget.Refresh(snap)
			local st = Widget.StateForTests()
			AssertEq(st.mode, "full", "the full view is the first mode")
			AssertEq(VisibleText(st.coinsValue), "1g 02s 03c", "full: the coins in gold, silver and copper")
				AssertTrue(st.coinsValue:find(Agio.Money.COLORS.gold, 1, true) ~= nil, "full: the coins are coloured by coin")
			AssertEq(st.coinsLabel, Agio.Strings.T("farm_widget", "lbl_money"), "full: the money row is labelled as coins")
			Widget.ToggleMode()
			Widget.Refresh(snap)
			st = Widget.StateForTests()
			AssertEq(st.mode, "compact", "the compact view after the switch")
			AssertEq(VisibleText(st.footerCoins), "1g 02s 03c", "compact: the coins in gold, silver and copper, in the footer")
			AssertEq(VisibleText(st.footerRestText), VisibleText(Agio.Strings.T("farm_widget", "footer_rest", VisibleText(st.footerCoins),
				Agio.LocalTime.DurationText(3725))), "compact: the coins and the time follow the gold per hour")
			AssertEq(VisibleText(st.footerRateText), VisibleText(Agio.Strings.T("farm_widget", "per_hour", Agio.Money.FormatCompact(16400))),
				"compact: the gold per hour leads the footer")
			AssertTrue(VisibleText(st.footerRestText):find(VisibleText(Agio.Money.FormatCompact(653)), 1, true) == nil, "compact: the item value is not in the footer")
			-- An item-only change leaves the coins alone.
			Widget.Refresh(Snap("running", nil, nil, { money = 10203, itemsValue = 9999, total = 20202, itemCount = 3 }))
			AssertEq(VisibleText(Widget.StateForTests().footerCoins), "1g 02s 03c", "an item change leaves the coins alone")
		end)
	end)

	Test("Farm widget: the header icon follows the session state and the figures come from the snapshot", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.Refresh(Snap("idle"))
			AssertEq(Widget.StateForTests().headerPrimaryTip, Agio.Strings.T("farm_widget", "btn_start"), "idle: Iniciar")
			Widget.Refresh(Snap("running"))
			AssertEq(Widget.StateForTests().headerPrimaryTip, Agio.Strings.T("farm_widget", "btn_pause"), "running: Pausar")
			Widget.Refresh(Snap("paused"))
			AssertEq(Widget.StateForTests().headerPrimaryTip, Agio.Strings.T("farm_widget", "btn_resume"), "paused: Continuar")
		end)
	end)

	Test("Farm widget: the header icons start, pause and reset the session", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local st = Widget.StateForTests()
			AssertEq(st.headerPrimary:IsShown(), true, "the header start icon is shown")
			AssertEq(st.headerReset:IsShown(), true, "the header reset icon is shown")
			AssertEq(st.headerReset._tooltip, Agio.Strings.T("farm_widget", "btn_reset"), "the reset icon carries its label")
			local extra = Widget.FrameForTests().titleExtra
			AssertEq(extra:GetWidth(), 3 * 28 + 2 * 2, "the title-bar strip is as wide as its three icon buttons and gaps (a zero-width strip hides them in the client)")
			-- The start icon starts the session, a second click pauses it, and the reset icon ends it.
			st.headerPrimary:GetScript("OnClick")()
			AssertEq(Agio.FarmSession.GetState(), "running", "the start icon starts the session")
			st.headerPrimary:GetScript("OnClick")()
			AssertEq(Agio.FarmSession.GetState(), "paused", "the pause icon pauses it")
			st.headerReset:GetScript("OnClick")()
			AssertEq(Agio.FarmSession.GetState(), "idle", "the reset icon ends the session")
		end)
	end)

	Test("Farm widget: the list shows the valued entries that fit, and nothing for zero-value entries", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local recent = { Entry(1, "Hierba", 2, 300), Entry(2, "Basura", 1, 0), Entry(3, "Mineral", 1, 900) }
			Widget.Refresh(Snap("running", {}, recent))
			AssertEq(Widget.StateForTests().rows, 2, "two valued entries are listed; the zero-value one is not")
			Widget.Refresh(Snap("idle", {}, {}))
			AssertEq(Widget.StateForTests().rows, 0, "no loot, no rows")
		end)
	end)

	Test("Farm widget: the list tab hides and shows the list in full mode, and the choice is remembered", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.Refresh(Snap("running", {}, { Entry(1, "Hierba", 1, 300) }))
			AssertEq(Widget.StateForTests().rows, 1, "the list is shown")
			Widget.ToggleList()
			AssertEq(Widget.StateForTests().listHidden, true, "the list is hidden")
			AssertEq(Agio.db.windowLayout.farmWidget.listHidden, true, "the hidden list is remembered")
			Widget.ToggleList()
			AssertEq(Widget.StateForTests().listHidden, false, "the list is shown again")
		end)
	end)

	Test("Farm widget: the opacity preference fades the whole widget and keeps the texts 5 points less transparent", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Agio.Motion.TickForTests(1) -- the opening fade ends
			local frame = Widget.FrameForTests()
			local border = frame._agioBorder
			local bg = frame._agioBg
			local lineAlpha = select(4, Agio.Theme.Get("line"))
			local shellAlpha = select(4, Agio.Theme.Get("shell"))
			AssertEq(Widget.StateForTests().alpha, 1, "at full opacity the frame carries full text opacity")
			AssertTrue(border ~= nil and border.__vcolor ~= nil and math.abs(border.__vcolor[4] - lineAlpha) < 1e-6,
				"at full opacity the border keeps the line token alpha")
			Agio.Config.Set("farmWindowAlpha", 0.5)
			local st = Widget.StateForTests()
			AssertEq(st.backgroundAlpha, 0.5, "the whole widget takes the new transparency at once")
			AssertTrue(math.abs(st.alpha - 0.55) < 1e-6, "the texts are 5 percentage points less transparent (0.55 at 0.5)")
			local f = 0.5 / 0.55
			AssertTrue(border.__vcolor ~= nil and math.abs(border.__vcolor[4] * st.alpha - lineAlpha * 0.5) < 1e-6,
				"the effective border alpha is the token alpha times the widget opacity (no opaque white line)")
			AssertTrue(bg ~= nil and bg.__vcolor ~= nil and math.abs(bg.__vcolor[4] * st.alpha - shellAlpha * 0.5) < 1e-6,
				"the effective background alpha is the token alpha times the widget opacity")
			local icon = st.headerPrimary
			AssertTrue(icon ~= nil and math.abs((icon:GetAlpha() or 1) - f) < 1e-6, "icons follow the widget opacity under the text alpha")
			Agio.Config.Set("farmWindowAlpha", 0.3)
			st = Widget.StateForTests()
			AssertEq(st.backgroundAlpha, 0.3, "the minimum transparency is 30 %")
			AssertTrue(math.abs(st.alpha - 0.35) < 1e-6, "the texts keep 5 points less transparency at the minimum (0.35 at 0.3)")
		end)
	end)

	Test("Farm widget: on a new profile /agio farm opens the widget", function()
		FreshDb()
		WithStub(function()
			AssertEq(Widget.Toggle(), true, "the first /agio farm opens the widget")
			Widget.Hide()
		end)
	end)

	Test("Farm widget: Escape does not close it, the frame is never in UISpecialFrames", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.ToggleMode()
			Widget.ToggleMode()
			for _, name in ipairs(_G.UISpecialFrames) do
				AssertTrue(name ~= "AgioFarmWidget", "the farm widget is registered for Escape")
			end
			AssertEq(#_G.UISpecialFrames, 0, "no frame is registered for Escape by the widget")
			AssertEq(Widget.IsShown(), true, "the widget stays shown")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Configuration: the Farming page holds its preferences; the module switch is in the header
	-- ---------------------------------------------------------------------------
	-- ---------------------------------------------------------------------------
	-- Widget: the most valuable line plays the loot alert animation
	-- ---------------------------------------------------------------------------
	-- The style of each animation the line starts, recorded in place of the animation groups (the stub has none).
	local function WithLinePlays(fn)
		local realPlay = Agio.PriciestAnim.Play
		local plays = {}
		Agio.PriciestAnim.Play = function(style)
			plays[#plays + 1] = Agio.PriciestAnim.StyleOf(style)
			return true
		end
		local ok, err = pcall(fn, plays)
		Agio.PriciestAnim.Play = realPlay
		if not ok then
			error(err, 0)
		end
	end

	-- The session snapshot the widget reads (FarmSession.GetSnapshot) while fn runs: fn gets the setter of that snapshot.
	local function WithSession(fn)
		local realGet = Agio.FarmSession.GetSnapshot
		local current = Snap("idle")
		Agio.FarmSession.GetSnapshot = function()
			return current
		end
		local ok, err = pcall(fn, function(snap)
			current = snap
		end)
		Agio.FarmSession.GetSnapshot = realGet
		if not ok then
			error(err, 0)
		end
	end

	-- A running session whose most valuable item is item `id`, worth `value` copper.
	local function Priciest(id, value)
		return Snap("running", { Entry(id, "Item " .. id, 1, value, 3) }, nil,
			{ priciest = { itemKey = "i:" .. id, value = value } })
	end

	local function AlertOn(threshold, style)
		Agio.Config.Set("farmLootAlertEnabled", true)
		Agio.Config.Set("farmLootAlertThreshold", threshold)
		Agio.Config.Set("farmLootAlertAnim", style)
	end

	Test("Farm widget line: a new most valuable item above the alert threshold plays the chosen animation, once per item", function()
		FreshDb()
		WithStub(function()
			AlertOn(50000, "flash")
			WithSession(function(setSnap)
				WithLinePlays(function(plays)
					Widget.Show()
					setSnap(Priciest(1, 100000))
					Widget.Refresh()
					AssertEq(#plays, 1, "the first valuable item animates the line")
					AssertEq(plays[1], "flash", "with the chosen animation")
					Widget.Refresh()
					AssertEq(#plays, 1, "a refresh with the same item does not animate it again")
					setSnap(Priciest(2, 200000))
					Widget.Refresh()
					AssertEq(#plays, 2, "a new most valuable item replaces the previous one and animates")
				end)
			end)
			Widget.Hide()
		end)
	end)

	Test("Farm widget line: an item at or below the threshold, or with the alert off, shows without an animation", function()
		FreshDb()
		WithStub(function()
			AlertOn(50000, "pulse")
			WithSession(function(setSnap)
				WithLinePlays(function(plays)
					Widget.Show()
					setSnap(Priciest(1, 50000))
					Widget.Refresh()
					AssertEq(#plays, 0, "a value equal to the threshold does not animate")
					Agio.Config.Set("farmLootAlertEnabled", false)
					setSnap(Priciest(2, 900000))
					Widget.Refresh()
					AssertEq(#plays, 0, "with the alert off the line does not animate")
				end)
			end)
			Widget.Hide()
		end)
	end)

	Test("Farm widget line: the none style and the reduced-motion setting play no animation", function()
		FreshDb()
		WithStub(function()
			AlertOn(50000, "none")
			WithSession(function(setSnap)
				WithLinePlays(function(plays)
					Widget.Show()
					setSnap(Priciest(1, 100000))
					Widget.Refresh()
					AssertEq(#plays, 0, "none plays nothing")
					Agio.Config.Set("farmLootAlertAnim", "rise")
					Agio.Config.Set("uiAnimationsEnabled", false)
					setSnap(Priciest(2, 100000))
					Widget.Refresh()
					AssertEq(#plays, 0, "with the animations off a rise shows the item still")
					Agio.Config.Set("uiAnimationsEnabled", true)
					Agio.Config.Set("farmLootAlertAnim", "pulse")
					setSnap(Priciest(3, 100000))
					Widget.Refresh()
					AssertEq(#plays, 1, "with the animations on, the pulse plays")
				end)
			end)
			Widget.Hide()
		end)
	end)

	Test("Farm widget line: closed nothing is queued; the item shows without its animation when the widget opens, in either mode", function()
		FreshDb()
		WithStub(function()
			AlertOn(50000, "pulse")
			WithSession(function(setSnap)
				WithLinePlays(function(plays)
					setSnap(Snap("idle"))
					Widget.Show()
					Widget.Hide()
					setSnap(Priciest(1, 100000))
					Widget.Refresh()
					Widget.Show()
					AssertEq(#plays, 0, "an item that came while the widget was closed does not animate when it opens")
					Widget.Hide()
					setSnap(Priciest(2, 200000))
					Widget.Refresh()
					Widget.Show()
					Widget.ToggleMode()
					AssertEq(#plays, 0, "the compact view opens on the item without its animation too")
					setSnap(Priciest(3, 300000))
					Widget.Refresh()
					AssertEq(#plays, 1, "in the compact view a new item animates the line")
					Widget.ToggleMode()
					AssertEq(#plays, 1, "back in the full view the same item does not animate again")
					setSnap(Priciest(4, 400000))
					Widget.Refresh()
					AssertEq(#plays, 2, "a new item in the full view animates the line")
				end)
			end)
			Widget.Hide()
		end)
	end)

	Test("Farm widget compact: a new most valuable item plays the loot alert animation on the pinned row", function()
		FreshDb()
		WithStub(function()
			AlertOn(50000, "flash")
			WithSession(function(setSnap)
				WithLinePlays(function(plays)
					Widget.Show()
					Widget.ToggleMode()
					setSnap(Priciest(1, 100000))
					Widget.Refresh()
					local st = Widget.StateForTests()
					AssertEq(st.pinnedShown, true, "the new item is pinned in the compact view")
					AssertEq(st.pinnedKey, "i:1", "the pinned row is the new item")
					AssertEq(#plays, 1, "the animation plays on the pinned row")
					AssertEq(plays[1], "flash", "with the chosen style")
				end)
			end)
			Widget.Hide()
		end)
	end)

	Test("Farming page: each control writes its preference, and the page has no enable checkbox", function()
		FreshDb()
		WithStub(function()
			local controls = {}
			local function Row(kind, label)
				local r = NewPiece("Frame", nil)
				controls[#controls + 1] = { kind = kind, label = label, row = r }
				return r, r
			end
			local b = {
				Section = function() end,
				Seg = function(label, keys, options, getFn, setFn, rowOpts)
					Row("seg", label)
					controls[#controls].keys, controls[#controls].options = keys, options
					controls[#controls].get, controls[#controls].set = getFn, setFn
					controls[#controls].rowOpts = rowOpts
				end,
				Slider = function(label, keys, minV, maxV, stepV, getFn, setFn, formatFn, rowOpts)
					Row("slider", label)
					controls[#controls].keys = keys
					controls[#controls].get, controls[#controls].set = getFn, setFn
					controls[#controls].format = formatFn
					controls[#controls].range = { minV, maxV, stepV }
					controls[#controls].rowOpts = rowOpts
				end,
				Toggle = function(label, key, getFn, setFn, rowOpts)
					Row("toggle", label)
					controls[#controls].keys = key
					controls[#controls].get, controls[#controls].set = getFn, setFn
					controls[#controls].rowOpts = rowOpts
				end,
				-- The loot alert's threshold and sound rows are blocks of the window (api.ControlRow, a picker): this fake
				-- builder records them with their keys only. Their controls are checked by the smoke run (ui_smoke.lua).
				Custom = function(build, label, keys)
					controls[#controls + 1] = { kind = "custom", label = label, keys = keys }
				end,
				Note = function() end,
				Track = function() end,
				Gap = function() end,
			}
			local ctx = {
				CT = function(key) return Agio.UI.ConfigText(key) end,
				configControlSyncers = {},
			}
			local page = Agio.UI.ConfigPages.Farm.Create(ctx)
			page.pages["farm"](b, NewPiece("Frame", nil), {})
			local function Find(kind, index)
				local n = 0
				for _, c in ipairs(controls) do
					if c.kind == kind then
						n = n + 1
						if n == index then
							return c
						end
					end
				end
				return nil
			end
			-- The switches are the grey loot valuation (right after the value mode), the start by the preference and the loot
			-- alert switch; the module header switch turns the module on and off, so there is no module enable checkbox here.
			-- The page is built from valuation, grey switch, start, the loot alert (switch, threshold, sound, animation, test)
			-- and transparency.
			AssertEq(#controls, 10, "the page is built from ten controls: valuation, grey switch, start, alert switch, threshold, sound, animation, test, transparency and its preview")
			local greySwitch = Find("toggle", 1)
			local autoStart = Find("toggle", 2)
			local alertSwitch = Find("toggle", 3)
			AssertEq(Find("toggle", 4), nil, "no fourth checkbox: no enable checkbox on this page")
			local value = Find("seg", 1)
			local alpha = Find("slider", 1)
			AssertTrue(greySwitch and autoStart and alertSwitch and value and alpha, "the grey, start, alert, valuation and transparency controls are built")
			AssertEq(Find("seg", 2), nil, "no accounting control: farmed loot never enters the accounting")
			AssertEq(greySwitch.keys, "farmGreyAtVendor", "the grey switch is the grey loot valuation preference")
			AssertEq(greySwitch.get(), true, "grey loot is valued at the vendor price by default")
			greySwitch.set(false)
			AssertEq(Agio.Config.Get("farmGreyAtVendor"), false, "the grey switch writes farmGreyAtVendor")
			greySwitch.set(true)
			AssertEq(Agio.Config.Get("farmGreyAtVendor"), true, "and turns it back on")
			InLang("es", function()
				AssertEq(greySwitch.label, "Valorar los objetos grises a precio de vendedor", "the grey switch label, in Spanish")
				AssertEq(greySwitch.rowOpts.hint, "Los objetos grises no se venden en la subasta: cuentan lo que paga un vendedor de NPC.", "the grey switch hint, as the prototype")
			end)
			AssertEq(greySwitch.rowOpts.kw, "cfg_kw_grey", "the grey switch searches by its keywords")
			AssertEq(autoStart.keys, "farmAutoStart", "the checkbox is the start by the preference")
			AssertEq(autoStart.get(), false, "the start by the preference is off by default")
			autoStart.set(true)
			AssertEq(Agio.Config.Get("farmAutoStart"), true, "the checkbox writes farmAutoStart")
			autoStart.set(false)
			AssertEq(Agio.Config.Get("farmAutoStart"), false, "and unchecks it")

			AssertEq(alertSwitch.keys, "farmLootAlertEnabled", "the alert switch is the loot alert preference")
			AssertEq(alertSwitch.get(), true, "the loot alert is on by default")
			AssertEq(Agio.Config.Get("farmLootAlertThreshold"), 500000, "its threshold is 50 gold by default")
			-- The hints are the prototype's: the valuation and the alert rows have none; the session row has its line.
			AssertEq(controls[1].rowOpts.hint, nil, "the valuation row has no hint")
			InLang("es", function()
				AssertEq(autoStart.rowOpts.hint, "Empieza a contar al recoger el primer botín.", "the session hint, as the prototype")
			end)
			AssertEq(alertSwitch.rowOpts.hint, nil, "the alert switch has no hint")
			AssertEq(alpha.rowOpts.hint, nil, "the transparency row has no hint")
			alertSwitch.set(true)
			AssertEq(Agio.Config.Get("farmLootAlertEnabled"), true, "the alert switch writes farmLootAlertEnabled")
			alertSwitch.set(false)
			AssertEq(Agio.Config.Get("farmLootAlertEnabled"), false, "and turns it off")
			local customKeys = {}
			for _, c in ipairs(controls) do
				if c.kind == "custom" then customKeys[#customKeys + 1] = c.keys end
			end
			AssertEq(customKeys[1], "farmLootAlertThreshold", "the threshold row writes farmLootAlertThreshold")
			AssertEq(customKeys[2], "farmLootAlertSound", "the sound row writes farmLootAlertSound")

			value.set("vendor")
			AssertEq(Agio.Config.Get("farmValueMode"), "vendor", "the valuation control writes farmValueMode")
			alpha.set(60)
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 0.6, "the transparency slider writes farmWindowAlpha as a fraction")
			AssertEq(alpha.range[1] .. "-" .. alpha.range[2], "30-100", "the slider covers 30 % to 100 %")
			AssertEq(alpha.format(60), "60%", "the slider shows a percentage")
			AssertEq(#value.options, 3, "three valuation modes")
		end)
	end)

end
