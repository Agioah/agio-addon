-- Offline tests: no feature is closed without Agio Sync (Agio.Sync.IsPresent, Core/Sync.lua):
--   a) the per-house price row of the Auction House side chart;
--   b) the BiS Leveling category of the Sniper: it works without Agio Sync (the shipped list), and Agio Sync adds to it;
--   c) the Deals module: its /agio deals command, its window and its configuration page.
-- A live SYNC_STATE_CHANGED only draws them again.
-- Loaded by tests/run.lua after the arbitrage and configuration files. Every global and Agio field the tests replace is
-- restored, also when a test fails.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Sync = Agio.Sync
local EVENT = "SYNC_STATE_CHANGED"

-- Every SYNC_STATE_CHANGED of the running test, in order (the listener stays for the whole run; each test resets it).
local events = {}
Agio.Events.On(EVENT, function(payload)
	events[#events + 1] = payload
end)

-- ---------------------------------------------------------------------------
-- Presence: the status of a running app, synced now, or no status (the decision is Sync.IsPresent, read live).
-- run.lua clears the status before each test; Sync.ResetForTests forgets the baseline of the presence.
-- ---------------------------------------------------------------------------
local function SetPresent()
	_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
end

local function SetAbsent()
	_G.TestAddonNs.PricebookClientStatus = nil
end

-- Starts a test with the presence given: the baseline is taken (no event), and the events of the test start empty.
local function StartWith(present)
	if present then
		SetPresent()
	else
		SetAbsent()
	end
	events = {}
	Sync.ResetForTests()
	Sync.Evaluate()
end

-- The presence changes now: the status is set and the presence evaluated, which fires SYNC_STATE_CHANGED on a change.
local function ChangeTo(present)
	if present then
		SetPresent()
	else
		SetAbsent()
	end
	Sync.Evaluate()
end

-- Replaces a field for fn and restores it afterwards, also when fn fails.
local function WithField(owner, key, value, fn)
	local saved = rawget(owner, key)
	owner[key] = value
	local ok, err = pcall(fn)
	owner[key] = saved
	if not ok then
		error(err, 0)
	end
end

-- Replaces globals for fn and restores them afterwards, also when fn fails.
local function WithGlobals(globals, fn)
	local saved = {}
	for name, value in pairs(globals) do
		saved[name] = rawget(_G, name)
		_G[name] = value
	end
	local ok, err = pcall(fn)
	for name in pairs(globals) do
		_G[name] = saved[name]
	end
	if not ok then
		error(err, 0)
	end
end

-- ---------------------------------------------------------------------------
-- Frame stub: the WoW widgets the side chart, the Sniper and the configuration window build. Capitalised methods that the
-- stub does not implement are no-ops (as in tests/config_window.lua, which keeps its own copy).
-- ---------------------------------------------------------------------------
local function Noop() end
local created = {}     -- every frame, texture and font string, in creation order
local nextId = 0
local M = {}
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then
		return v
	end
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
		return Noop
	end
	return nil
end

local function Attach(obj, parent)
	obj.__parent = parent
	obj.__children = {}
	if parent and parent.__children then
		parent.__children[#parent.__children + 1] = obj
	end
	created[#created + 1] = obj
	return obj
end

local function NewPiece(kind, parent)
	return Attach(setmetatable({
		__type = kind, __scripts = {}, __shown = true, __text = "", __w = 0, __h = 0,
		__points = {}, __alpha = 1, __events = {},
	}, Meta), parent)
end

local function NewFrame(frameType, name, parent)
	nextId = nextId + 1
	local f = NewPiece(frameType or "Frame", parent)
	f.__name, f.__id = name, nextId
	f.__h, f.__w = 100, 100
	return f
end

function M:SetScript(event, fn) self.__scripts[event] = fn end
function M:GetScript(event) return self.__scripts[event] end
function M:RegisterEvent(event) self.__events[event] = true end
function M:Show() self.__shown = true end
function M:Hide() self.__shown = false end
function M:IsShown() return self.__shown == true end
function M:IsVisible() return self.__shown == true end
function M:SetShown(v) self.__shown = v and true or false end
function M:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetParent() return self.__parent end
function M:GetChildren() return unpack(self.__children) end
function M:GetFrameLevel() return 1 end
function M:GetAlpha() return self.__alpha or 1 end
function M:SetAlpha(a) self.__alpha = a end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateMaskTexture() return NewPiece("Texture", self) end
function M:ClearAllPoints() self.__points = {} end
function M:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then
		rel, relPoint, x, y = self.__parent, point, rel, relPoint
	end
	if rel == nil then rel = self.__parent end
	local entry = { point, rel, relPoint or point, x or 0, y or 0 }
	local replaced = false
	for i, p in ipairs(self.__points) do
		if p[1] == point then
			self.__points[i] = entry
			replaced = true
		end
	end
	if not replaced then self.__points[#self.__points + 1] = entry end
end
function M:GetBottom() return 0 end
function M:GetTop() return self.__h end
function M:EnableMouse() end
function M:SetClipsChildren() end
function M:SetFrameStrata() end
function M:RegisterForDrag() end
function M:RegisterForClicks() end
function M:EnableMouseWheel() end

-- Every frame of the subtree rooted at `root`, the root included.
local function Each(root, fn)
	fn(root)
	for _, child in ipairs(root.__children or {}) do
		Each(child, fn)
	end
end

-- True when the frame and all its parents are shown (what the player sees).
local function Effective(frame)
	local f = frame
	while f do
		if not f:IsShown() then
			return false
		end
		f = f.__parent
	end
	return true
end

-- How many anchors under `root`, outside the subtree of `target`, are relative to `target`: the frames laid out against it
-- (the cells that hang on the row itself are not counted).
local function AnchoredTo(root, target)
	local n = 0
	local function Walk(w)
		if w == target then
			return
		end
		for _, p in ipairs(w.__points or {}) do
			if p[2] == target then
				n = n + 1
			end
		end
		for _, child in ipairs(w.__children or {}) do
			Walk(child)
		end
	end
	Walk(root)
	return n
end

-- The client globals the frames need, installed for fn and restored afterwards.
local function WithClient(fn)
	local globals = {
		CreateFrame = NewFrame,
		UIParent = NewFrame("Frame", "UIParent"),
		UISpecialFrames = {},
		SlashCmdList = {},
		InCombatLockdown = function() return false end,
		C_Timer = { After = function() end, NewTicker = function() return { Cancel = Noop } end },
		GameTooltip = NewFrame("GameTooltip", "GameTooltip"),
		GetItemIcon = function() return 111 end,
	}
	WithGlobals(globals, fn)
end

-- ---------------------------------------------------------------------------
-- a) The per-house price row of the Auction House side chart
-- ---------------------------------------------------------------------------
local ITEM = { key = "i:990101", id = 990101, name = "Sync gate test item", quality = 1, icon = "" }

-- The house row's frame and the value texts of its three cells.
local function HouseRowOf(panel)
	local cells = panel:GetHouseRow()
	local row = cells.horde.frame:GetParent()
	local values = {}
	for _, house in ipairs({ "horde", "alliance", "neutral" }) do
		values[#values + 1] = cells[house].value
	end
	return row, values
end

Test("Sync gate a) house row: with Agio Sync the row is shown under the legend, with its three cells", function()
	StartWith(true)
	WithClient(function()
		local panel = Agio.UI.SideChartPanel.Create(NewFrame("Frame"))
		panel:SetItem(ITEM)
		local row, values = HouseRowOf(panel)
		AssertEq(Effective(row), true, "the house row is shown while Agio Sync is present")
		AssertEq(#values, 3, "three house cells")
		AssertTrue(AnchoredTo(panel, row) > 0, "the legend is laid out above the house row")
	end)
end)

Test("Sync gate a) house row: without Agio Sync the row stays, with the player's own readings", function()
	StartWith(false)
	WithClient(function()
		local get = Agio.HouseLatest.Get
		Agio.HouseLatest.Get = function(house, key)
			if house == "neutral" and key == ITEM.key then
				return 12345, _G.time() - 7200
			end
			return nil
		end
		local ok, err = pcall(function()
			local panel = Agio.UI.SideChartPanel.Create(NewFrame("Frame"))
			panel:SetItem(ITEM)
			local row = HouseRowOf(panel)
			AssertEq(Effective(row), true, "the house row is shown without Agio Sync")
			local cells = panel:GetHouseRow()
			AssertEq(cells.neutral.hasPrice, true, "the neutral house shows the player's reading")
			AssertTrue(cells.neutral.ageText ~= "", "with its age")
			AssertEq(cells.alliance.hasPrice, false, "a house nobody read has no price")
			local figures = Agio.UI.SideChartPanel.FiguresOf(ITEM.key, "neutral")
			AssertEq(figures.stats and figures.stats.lowest, 12345, "the figures use the reading")
			AssertEq(figures.stats and figures.stats.typical, nil, "a reading is never a market price")
			AssertTrue(figures.net ~= nil and figures.net < 12345, "the net after the neutral cut")
		end)
		Agio.HouseLatest.Get = get
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Sync gate a) house row: a live change of Agio Sync keeps the row", function()
	StartWith(true)
	WithClient(function()
		local panel = Agio.UI.SideChartPanel.Create(NewFrame("Frame"))
		panel:SetItem(ITEM)
		local row = HouseRowOf(panel)
		AssertEq(Effective(row), true, "shown while Agio Sync is present")
		ChangeTo(false)
		AssertEq(#events, 1, "the change fires one SYNC_STATE_CHANGED")
		AssertEq(events[1].present, false, "the event says Agio Sync is absent")
		AssertEq(Effective(row), true, "the row stays")
		ChangeTo(true)
		AssertEq(Effective(row), true, "and it stays when Agio Sync comes back")
	end)
end)

-- ---------------------------------------------------------------------------
-- b) The BiS Leveling category of the Sniper
-- ---------------------------------------------------------------------------
local BIS_IDS = { 111, 222 }

-- The item list of the BiS category as Agio Sync leaves it on disk.
local function WithBisDataset(fn)
	_G.TestAddonNs.PricebookExtras = {
		schema = "agio_vault.extras", schema_version = 1, updated_at = _G.time(),
		datasets = { bis_leveling = { item_ids = BIS_IDS } },
	}
	Agio.MarketProvider.ResetForTests()
	local ok, err = pcall(fn)
	Agio.MarketProvider.ResetForTests()
	if not ok then
		error(err, 0)
	end
end

local function HasBisCategory(engine)
	local cats = engine.GetCategories()
	for i = 1, #cats do
		if cats[i].id == "bis_leveling" then
			return true
		end
	end
	return false
end

local function FreshSniperConfig()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.Config.Set("sniperCategories", {})
end

Test("Sync gate b) BiS: with Agio Sync the Sniper lists the BiS category, and its classes and selection work", function()
	StartWith(true)
	WithBisDataset(function()
		FreshSniperConfig()
		local engine = Agio.MODULES.SniperEngine
		AssertEq(HasBisCategory(engine), true, "the BiS category is listed while Agio Sync is present")
		Agio.Config.ChangeSniperSelection(function(sel)
			return Agio.SniperSelection.SetCategory(sel, engine.GetCategories(), "bis_leveling", true, engine.GetBisClasses())
		end)
		AssertEq(engine.GetSelection().categories.bis_leveling, true, "the category can be selected with Sync present")
	end)
end)

Test("Sync gate b) BiS: without Agio Sync the shipped list is scanned; the Sync list adds to it, each id once", function()
	StartWith(false)
	local engine = Agio.MODULES.SniperEngine
	FreshSniperConfig()
	Agio.Config.Set("sniperCategories", { bis_leveling = true })
	AssertEq(HasBisCategory(engine), true, "the category is listed without Agio Sync")
	local shipped = Agio.PriceEngine.GetBisLevelingItemIds()
	AssertTrue(shipped ~= nil and #shipped > 0, "the shipped list is read with the app closed")
	AssertEq(#engine.ResolveBisItemIdsForTests(), #shipped, "and the scan takes it")
	WithBisDataset(function()
		local joined = Agio.PriceEngine.GetBisLevelingItemIds()
		local present = {}
		for i = 1, #joined do
			present[joined[i]] = (present[joined[i]] or 0) + 1
		end
		AssertEq(present[111], 1, "the Sync id is in the joined list, once")
		AssertEq(present[222], 1, "the second Sync id is in the joined list, once")
		AssertEq(#joined, #shipped + #BIS_IDS, "the shipped ids and the Sync ids, no repeats")
	end)
end)

Test("Sync gate b) BiS: a live change to absent redraws the Sniper and keeps the category visible", function()
	StartWith(true)
	WithBisDataset(function()
		FreshSniperConfig()
		local engine = Agio.MODULES.SniperEngine
		Agio.Config.ChangeSniperSelection(function(sel)
			return Agio.SniperSelection.SetCategory(sel, engine.GetCategories(), "bis_leveling", true, engine.GetBisClasses())
		end)
		AssertEq(HasBisCategory(engine), true, "listed before the change")

		local redraws = 0
		local listener = function() redraws = redraws + 1 end
		engine.OnUpdate(listener)
		ChangeTo(false)
		AssertTrue(redraws > 0, "the Sniper is told to redraw when Agio Sync goes")
		AssertEq(HasBisCategory(engine), true, "the BiS category stays visible")

		ChangeTo(true)
		AssertEq(HasBisCategory(engine), true, "the BiS category is back when Agio Sync is present again")
	end)
end)

-- ---------------------------------------------------------------------------
-- c) Arbitrage: the /agio deals command, the window and the configuration page
-- ---------------------------------------------------------------------------

-- The chat lines the slash command prints (the core prints through DEFAULT_CHAT_FRAME), for fn.
local function WithChat(fn)
	local lines = {}
	WithGlobals({ DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) lines[#lines + 1] = tostring(msg) end } }, function()
		fn(lines)
	end)
end

Test("Sync gate c) arbitrage command: with Agio Sync /agio deals is in the help and toggles the window", function()
	StartWith(true)
	local toggles = 0
	WithField(Agio.UI.DealsWindow, "Toggle", function() toggles = toggles + 1 end, function()
		WithChat(function(lines)
			Agio.HandleSlashCommand("")
			AssertTrue(lines[#lines]:find("/agio deals", 1, true) ~= nil, "the help lists /agio deals while Agio Sync is present")
			Agio.HandleSlashCommand("deals")
			AssertEq(toggles, 1, "/agio deals toggles the window with Agio Sync present")
		end)
	end)
end)

Test("Sync gate c) arbitrage command: without Agio Sync /agio deals works the same", function()
	StartWith(false)
	local toggles = 0
	WithField(Agio.UI.DealsWindow, "Toggle", function() toggles = toggles + 1 end, function()
		WithChat(function(lines)
			Agio.HandleSlashCommand("")
			AssertTrue(lines[#lines]:find("/agio deals", 1, true) ~= nil, "the help still lists /agio deals without Agio Sync")
			AssertTrue(lines[#lines]:find("/agio farm", 1, true) ~= nil, "the base help is still printed")
			Agio.HandleSlashCommand("deals")
			AssertEq(toggles, 1, "/agio deals toggles the window")
		end)
	end)
end)

Test("Sync gate c) arbitrage window: Agio Sync going away builds the open window again and closes nothing", function()
	StartWith(true)
	local hides, builds = 0, 0
	WithField(Agio.UI.DealsWindow, "IsShown", function() return true end, function()
		WithField(Agio.UI.DealsWindow, "Hide", function() hides = hides + 1 end, function()
			WithField(Agio.UI.DealsWindow, "OnHousePricesUpdated", function() builds = builds + 1 end, function()
				ChangeTo(false)
				AssertEq(hides, 0, "the window stays open")
				AssertEq(builds, 1, "its rows and notices are built again")
			end)
		end)
	end)
end)

Test("Sync gate c) arbitrage rows: without Agio Sync they come from the player's readings", function()
	StartWith(false)
	local HL, now = Agio.HouseLatest, _G.time()
	local readings = { neutral = { ["i:9001"] = 10000 }, horde = { ["i:9001"] = 50000, ["i:9002"] = 70 } }
	WithField(HL, "Get", function(house, key)
		local copper = readings[house] and readings[house][key]
		return copper, copper and now - 60 or nil
	end, function()
		WithField(HL, "Keys", function(house)
			local out = {}
			for key in pairs(readings[house] or {}) do
				out[#out + 1] = key
			end
			table.sort(out)
			return out
		end, function()
			local avail = Agio.PriceEngine.GetHousesAvailability()
			AssertEq(avail.houses.neutral, true, "the neutral house has readings")
			AssertEq(avail.houses.alliance, false, "a house nobody read has none")
			AssertEq(Agio.Deals.Model.DirectionReady({ from = "neutral", to = "horde" }), true, "the direction can list rows")
			AssertEq(#Agio.PriceEngine.GetHouseItemKeys("horde"), 2, "the items of a house are the ones read there")
			local row = Agio.Deals.Model.BuildRow("i:9001", "neutral", "horde")
			AssertTrue(row ~= nil and row.profit > 0, "a trade between the two readings")
			AssertEq(row.buy, 10000, "bought at the reading")
			AssertEq(Agio.Deals.Model.IsCurrent(row), true, "a fresh reading is current")
		end)
	end)
end)

Test("Sync gate c) arbitrage page: the page is listed and selectable with and without Agio Sync", function()
	StartWith(true)
	WithClient(function()
		local function Load(path)
			local chunk = assert(loadfile(path), "could not load " .. path)
			return chunk()
		end
		Load("Agio/UI/Config/ConfigStrings.lua")
		Load("Agio/UI/Config/ConfigTooltips.lua")
		Load("Agio/UI/Config/ConfigColumns.lua")
		Load("Agio/UI/Config/ConfigAH.lua")
		Load("Agio/UI/Config/ConfigMail.lua")
		Load("Agio_Professions/UI/ConfigProfessionsPage.lua")
		Load("Agio_Accounting/UI/ConfigAccounting.lua")
		Load("Agio_Deals/UI/ConfigDealsPage.lua")
		Load("Agio_Farm/UI/ConfigFarmPage.lua")
		Load("Agio/UI/Config/ConfigUI.lua")
		Load("Agio/UI/Config/ConfigGame.lua")
		Load("Agio/UI/Config/ConfigData.lua")
		Load("Agio/UI/Config/ConfigAbout.lua")
		Load("Agio/UI/ConfigWindow.lua")
		local CW = Agio.UI.ConfigWindow
		AssertEq(CW.SelectPage("deals"), true, "the Arbitrage page is shown with Agio Sync present")
		AssertEq(CW.GetPageKey(), "deals", "the Arbitrage page is on screen")

		-- Live: the page stays on screen.
		ChangeTo(false)
		AssertEq(CW.GetPageKey(), "deals", "the page stays")
		AssertEq(CW.SelectPage("deals"), true, "the Arbitrage page is selectable without Agio Sync")

		-- Its sidebar entry stays too.
		local label = Agio.UI.ConfigText("cfg_mod_deals")
		local entry = nil
		for i = 1, #created do
			if created[i].__type == "FontString" and created[i].__text == label then
				entry = created[i]
			end
		end
		AssertTrue(entry ~= nil, "the Arbitrage sidebar entry is built")
		-- The entry is its button (the label's parent): LayoutSidebar shows or hides the button itself.
		local button = entry.__parent
		AssertEq(button:IsShown(), true, "the Arbitrage sidebar button stays visible without Agio Sync")
		ChangeTo(true)
		AssertEq(button:IsShown(), true, "the Arbitrage sidebar button is back with Agio Sync")
		AssertEq(CW.SelectPage("deals"), true, "the Arbitrage page is selectable again")
	end)
end)

-- ---------------------------------------------------------------------------
-- The event itself: one change, one event, with the reason of the presence.
-- ---------------------------------------------------------------------------
Test("Sync gate: a change of the presence fires SYNC_STATE_CHANGED once, with present and the reason", function()
	StartWith(true)
	ChangeTo(false)
	AssertEq(#events, 1, "one event for the change")
	AssertEq(events[1].present, false, "present is false")
	AssertEq(events[1].reason, "no_status", "the reason is no_status (the status is gone)")
	ChangeTo(false)
	AssertEq(#events, 1, "no event while the presence stays absent")
	ChangeTo(true)
	AssertEq(#events, 2, "a second event for the return")
	AssertEq(events[2].present, true, "present is true again")
	AssertEq(events[2].reason, "fresh", "the reason is fresh")
end)

SetAbsent()
Sync.ResetForTests()
end
