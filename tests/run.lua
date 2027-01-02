-- Offline unit tests for Agio core & domain modules (LuaJIT 2.1 / Lua 5.1).
-- Usage: luajit tests/run.lua

local passed = 0
local failed = 0
-- Per-test timing: the slowest tests are listed after the summary (the harness keeps os.clock; game code never sees os).
local osClock = os.clock
local runStart = osClock()
local timings = {}

local function AssertEq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s (expected %s, got %s)", tostring(msg), tostring(expected), tostring(actual)), 2)
	end
end

local function AssertTrue(cond, msg)
	if not cond then
		error(tostring(msg or "expected true"), 2)
	end
end

-- Undo functions a test registers (OnCleanup); they run in reverse order when the test ends, pass or fail.
local cleanups = {}
local function OnCleanup(fn)
	cleanups[#cleanups + 1] = fn
end

-- AGIO_TEST_FILTER (plain substring of a test name) runs only the matching tests: a quick loop while fixing one area.
-- A filtered run can fail a test that relies on state an earlier test left; the full suite (no filter) is the gate
-- before a merge.
local TEST_FILTER = os.getenv("AGIO_TEST_FILTER")
if TEST_FILTER == "" then
	TEST_FILTER = nil
end

-- AGIO_TEST_FILES (comma-separated basenames/paths under tests/) runs only tests defined in those files.
local TEST_FILES_RAW = os.getenv("AGIO_TEST_FILES")
local TEST_FILES = nil
if TEST_FILES_RAW and TEST_FILES_RAW ~= "" then
	TEST_FILES = {}
	for entry in TEST_FILES_RAW:gmatch("[^,]+") do
		local trimmed = entry:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\\", "/")
		if trimmed ~= "" then
			TEST_FILES[trimmed] = true
			local base = trimmed:match("([^/]+)$")
			if base then
				TEST_FILES[base] = true
			end
		end
	end
end
local debugGetInfo = debug and debug.getinfo

-- AGIO_TEST_EXTRA (comma-separated full paths) also loads test files kept outside the repository.
-- AGIO_TEST_PART=<i>/<n> runs one part of the suite (tests/shards.lua); AGIO_TEST_SLOW_LIST=<file> writes the list of slow
-- tests that shares them out. AGIO_ORDER_SEEDS=<first>-<last> plays other orders in tests/search_integration.lua. Read here: the sandbox seals os and io later.
local Parts = { shards = assert(loadfile("../tests/shards.lua"))(), liveFrames = assert(loadfile("../tests/live_frames.lua"))(), listFile = os.getenv("AGIO_TEST_SLOW_LIST"), extra = os.getenv("AGIO_TEST_EXTRA") or "", orderSeeds = os.getenv("AGIO_ORDER_SEEDS"), skipped = 0 }
do
	local part, count = (os.getenv("AGIO_TEST_PART") or ""):match("^(%d+)/(%d+)$")
	if part then
		local list = assert(io.open("../tests/slow_tests.txt", "rb"))
		Parts.part, Parts.partOf = tonumber(part), Parts.shards.Assign(list:read("*a"), tonumber(count))
		list:close()
	end
end

local function Test(name, fn)
	if TEST_FILES and debugGetInfo then
		local info = debugGetInfo(2, "S")
		local src = info and info.source and info.source:gsub("^@", ""):gsub("\\", "/") or ""
		local base = src:match("([^/]+)$") or src
		if not TEST_FILES[src] and not TEST_FILES[base] then
			return
		end
	end
	if TEST_FILTER and not tostring(name):find(TEST_FILTER, 1, true) then
		return
	end
	if Parts.partOf and (Parts.partOf[name] or Parts.part) ~= Parts.part then
		Parts.skipped = Parts.skipped + 1
		return
	end
	if _G.Agio and debugGetInfo then
		Parts.liveFrames.Enter(_G.Agio.Theme, debugGetInfo(2, "S").source)
	end
	-- Each test starts without a pricebook (a test that set one would leak it into the next).
	if _G.TestAddonNs then
		_G.TestAddonNs.PricebookData = nil
		_G.TestAddonNs.PricebookClientStatus = nil
		_G.TestAddonNs.PricebookHistory = nil
		_G.TestAddonNs.PricebookHouses = nil
		_G.TestAddonNs.PricebookRealms = nil
		_G.TestAddonNs.PricebookExtras = { schema = "agio_vault.extras", schema_version = 1, updated_at = nil, datasets = {} }
	end
	-- The registry starts empty too: a table published by a test (tests/pricebook_registry.lua) never leaks into the next.
	if _G.Agio.Pricebook then
		_G.Agio.Pricebook.ResetForTests()
	end
	if _G.Agio.WebPrices then
		_G.Agio.WebPrices.ResetForTests()
	end
	if _G.Agio.Imports then
		_G.Agio.Imports.ResetForTests()
	end
	-- Each test starts with the auction house closed (the open house is set by the tests that open it).
	if _G.Agio.AH and _G.Agio.AH.ResetForTests then
		_G.Agio.AH.ResetForTests()
	end
	-- Each test starts with no answer of the Auction House remembered (the offers an item paints on select).
	if _G.Agio.AH and _G.Agio.AH.Query and _G.Agio.AH.Query.ForgetAnswers then
		_G.Agio.AH.Query.ForgetAnswers()
	end
	local started = osClock()
	local ok, err = pcall(fn)
	for i = #cleanups, 1, -1 do
		local undone, undoErr = pcall(cleanups[i])
		if not undone then
			ok, err = false, "cleanup failed: " .. tostring(undoErr)
		end
		cleanups[i] = nil
	end
	Parts.liveFrames.Leave(_G.Agio and _G.Agio.Theme)
	timings[#timings + 1] = { name = name, seconds = osClock() - started }
	if ok then
		passed = passed + 1
		print("PASS  " .. name)
	else
		failed = failed + 1
		print("FAIL  " .. name .. " -> " .. tostring(err))
	end
end

-- Stands in for the client's item data (the NPC sell price: the 11th result of GetItemInfo) and for the NPC buy price
-- (Agio.VendorItems.GetBuyPrice) of the given items: prices = { [itemId] = { sell = copper, buy = copper } }. A field left
-- out reads the real source. Undone when the running test ends (OnCleanup).
local function StubVendorPrices(prices)
	local item = _G.C_Item or {}
	_G.C_Item = item
	local prevInfo = item.GetItemInfo
	local vendor = _G.Agio.VendorItems
	local prevBuy = vendor.GetBuyPrice
	item.GetItemInfo = function(id, ...)
		local p = prices[tonumber(id)]
		if p and p.sell then
			return "Vendor Test", nil, nil, nil, nil, nil, nil, nil, nil, nil, p.sell
		end
		if prevInfo then
			return prevInfo(id, ...)
		end
		return nil
	end
	vendor.GetBuyPrice = function(itemKey)
		local id = tonumber(itemKey) or tonumber(tostring(itemKey):match("^i:(%d+)$"))
		local p = id and prices[id]
		if p and p.buy then
			return p.buy
		end
		return prevBuy(itemKey)
	end
	OnCleanup(function()
		item.GetItemInfo = prevInfo
		vendor.GetBuyPrice = prevBuy
	end)
end

-- The harness runs the addon under the WoW client sandbox (scripts/wow_sandbox.lua): the clock stubs
-- exist while the files load, and os, io, require, package, dofile and loadfile are sealed after.
local Sandbox = assert(loadfile("../scripts/wow_sandbox.lua"))()
local ioOpen, ioPopen, osExit, loadFile = io.open, io.popen, os.exit, loadfile -- kept for the harness itself; game code never sees them
Sandbox.InstallClock()
-- The profiler clock of the machine as it runs, before AGIO_TEST_JUMP changes it: a test that limits real time reads this one.
_G.__realDebugprofilestop = _G.debugprofilestop
-- AGIO_TEST_JUMP=1 stands in for a busy PC (issue #265): each read of the profiler clock jumps 50 ms, so every slice limited by
-- time is cut at its first check, and GetTime starts far ahead and jumps too. The suite must pass with it as without it
-- (mise run test:jump, a job of CI).
if os.getenv("AGIO_TEST_JUMP") == "1" then
	local profilerMs, seconds = 0, 5000
	_G.debugprofilestop = function()
		profilerMs = profilerMs + 50
		return profilerMs
	end
	_G.GetTime = function()
		seconds = seconds + 0.05
		return seconds
	end
end
-- The addon folders of the suite, read from their own TOC files: the client's addon list is built from them, so the tests see
-- the same catalog (X-Agio-Module, X-Agio-DevTool...) as the game. Every folder is installed and on; a test that needs
-- another list installs its own with _G.__addonApi(scan, states, record) over a subset of _G.__addonScan.
_G.__addonScan = Sandbox.ScanAddons()
_G.__addonApi = Sandbox.AddonApi
_G.C_AddOns = Sandbox.AddonApi(_G.__addonScan, {})

_G.AgioDB = nil
_G.AgioHistoryStore = nil
_G.AgioLogDB = nil

assert(loadfile("Agio/Core/Strings.lua"))()
-- The client's own texts (GlobalStrings) the modules match by name: loaded before them, as the client has them.
assert(loadfile("../tests/fixtures/client_globals.lua"))()
-- Item names of the offline tests: the history store keeps no names (the item catalog and the client resolve them), so a
-- test that needs one gives it to the client here. C_Item.GetItemInfo answers the names of _G.__testItemNames; it is wrapped
-- at each call, because other tests replace C_Item.
_G.__testItemNames = {}
local function NameItemForTests(id, name)
	_G.__testItemNames[id] = name
	local item = _G.C_Item or {}
	_G.C_Item = item
	local prevGetItemInfo = item.GetItemInfo
	item.GetItemInfo = function(q, ...)
		local n = _G.__testItemNames[tonumber(q) or -1]
		if n then
			return n
		end
		if prevGetItemInfo then
			return prevGetItemInfo(q, ...)
		end
		return nil
	end
end

assert(loadfile("Agio/Core/Init.lua"))()
assert(loadfile("Agio/Core/Enums.lua"))()
assert(loadfile("Agio/Core/Log.lua"))()
assert(loadfile("Agio/Core/Json.lua"))()
assert(loadfile("Agio/Core/Events.lua"))()
assert(loadfile("Agio/Core/FrameJobs.lua"))()
assert(loadfile("Agio/Core/Modules.lua"))()
assert(loadfile("Agio/Core/ErrorReport.lua"))()
assert(loadfile("Agio/Core/OpenTiming.lua"))()
assert(loadfile("Agio/Adapters/AddonsAdapter.lua"))()
assert(loadfile("Agio/Adapters/BagLockAdapter.lua"))()
-- Every client event the addon registers is recorded from here on: tests/farm_optional_core.lua checks that the core,
-- loaded without Agio_Farm, registers no loot event. The wrapper only records; the registration is the real one.
_G.__woWRegistered = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		_G.__woWRegistered[name] = true
		return realRegister(name, fn)
	end
end
assert(loadfile("Agio/Core/Money.lua"))()
-- The open auction house (AHHouse.lua registers the window events): the test captures those listeners as they register.
_G.__houseListeners = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		_G.__houseListeners[name] = fn
		return realRegister(name, fn)
	end
	assert(loadfile("Agio/Core/AHHouse.lua"))()
	_G.Agio.Events.RegisterWoWEvent = realRegister
end
assert(loadfile("Agio/Core/LocalTime.lua"))()
assert(loadfile("Agio/Core/Client.lua"))()
assert(loadfile("Agio/Core/ItemKey.lua"))()
assert(loadfile("Agio/Core/ItemInfo.lua"))()
assert(loadfile("Agio/Core/Contracts.lua"))()
assert(loadfile("Agio/Core/AuctionMail.lua"))()
assert(loadfile("Agio/Core/GridColumns.lua"))()
assert(loadfile("Agio/Core/PriceDownload.lua"))()
assert(loadfile("Agio/Core/DataRetention.lua"))()
assert(loadfile("Agio/Core/SniperSelection.lua"))()
assert(loadfile("Agio/Core/ConfigSchema.lua"))()
assert(loadfile("Agio/Data/DisenchantYields.lua"))()
assert(loadfile("Agio/Data/PrebuiltLists.lua"))()
assert(loadfile("Agio/Core/Config.lua"))()
assert(loadfile("Agio/Core/HistoryStore.lua"))()
assert(loadfile("Agio/Core/HistoryWanted.lua"))()
assert(loadfile("Agio/Core/PriceLatest.lua"))()
assert(loadfile("Agio/Core/HouseLatest.lua"))()
assert(loadfile("Agio/Core/PriceNotice.lua"))()
assert(loadfile("Agio/Core/PriceFeed.lua"))()
assert(loadfile("Agio/Core/Characters.lua"))()
assert(loadfile("Agio/Core/PlayerSkills.lua"))()
-- The item catalog listens to the client's item-data and combat events: the wrapper keeps them, so the item catalog
-- tests can deliver ITEM_DATA_LOAD_RESULT and the combat events the way the client does.
_G.__catalogWoWListeners = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		local list = _G.__catalogWoWListeners[name] or {}
		list[#list + 1] = fn
		_G.__catalogWoWListeners[name] = list
		return realRegister(name, fn)
	end
	assert(loadfile("Agio/Core/ItemCatalog.lua"))()
	_G.Agio.Events.RegisterWoWEvent = realRegister
end
-- The inventory core and its capture subscribe to client events at load: the wrapper keeps every listener so the
-- inventory tests can deliver the client events (bank, mail, owned auctions, login) the way the client does.
_G.__inventoryWoWListeners = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		local list = _G.__inventoryWoWListeners[name] or {}
		list[#list + 1] = fn
		_G.__inventoryWoWListeners[name] = list
		return realRegister(name, fn)
	end
	assert(loadfile("Agio/Core/Inventory.lua"))()
	assert(loadfile("Agio/Data/InventoryCapture.lua"))()
assert(loadfile("Agio/Core/InventoryValue.lua"))()
	_G.Agio.Events.RegisterWoWEvent = realRegister
end
assert(loadfile("../tests/fixtures/mock_data.lua"))()
-- The addon namespace the client shares between the TOC files (`local _, ns = ...`): the pricebook files and the price
-- reader write and read ns.PricebookData through it. The tests set the pricebook with tests/fixtures/pricebook.lua.
_G.TestAddonNs = {}
_G.TestPricebook = assert(loadfile("../tests/fixtures/pricebook.lua"))()
-- The pricebook history on request (ns.PricebookHistory): the tests set it with tests/fixtures/pricebook_history.lua.
_G.TestPricebookHistory = assert(loadfile("../tests/fixtures/pricebook_history.lua"))()
-- The Agio Sync files of their own addons (Agio_Prices, Agio_History, Agio_Houses) fill the same namespace here, as the
-- offline tests have one. Their Publish files are not run: the tests read the namespace field (the adapter's fallback),
-- and tests/pricebook_registry.lua publishes to the registry itself.
assert(loadfile("Agio/Core/PackedRow.lua"))()
assert(loadfile("Agio/Core/PriceRows.lua"))()
assert(loadfile("Agio/Core/PriceDates.lua"))()
assert(loadfile("Agio/Core/Pricebook.lua"))()
assert(loadfile("Agio/Core/SavedPrices.lua"))()
assert(loadfile("Agio/Core/WebPrices.lua"))()
assert(loadfile("Agio_Prices/pricebook_active.lua"))("Agio_Prices", _G.TestAddonNs)
assert(loadfile("Agio_Prices/pricebook_status.lua"))("Agio_Prices", _G.TestAddonNs)
assert(loadfile("Agio_History/pricebook_history.lua"))("Agio_History", _G.TestAddonNs)
assert(loadfile("Agio_Prices/pricebook_extras.lua"))("Agio_Prices", _G.TestAddonNs)
assert(loadfile("Agio_Houses/pricebook_houses.lua"))("Agio_Houses", _G.TestAddonNs)
assert(loadfile("Agio/Adapters/MarketProviderAdapter.lua"))("Agio", _G.TestAddonNs)
-- The one decision of Agio Sync presence (Core/Sync.lua, after the adapter as in Agio.toc).
assert(loadfile("Agio/Core/Sync.lua"))()
-- The offline history tests record and read one price series unless they say otherwise: the owner's assumed
-- US Normal Horde. Setting Agio.TestSeriesId = nil leaves the series unresolved (tests/history_series.lua does).
_G.Agio.TestSeriesId = "us.normal.horde"
_G.Agio.MarketProvider.GetActiveSeriesId = function() return _G.Agio.TestSeriesId end
-- The price history is the load-on-demand addon Agio_History: the tests load it up front, as the client does when the
-- Auction House opens (the core's Ensure finds it loaded). Its files in the TOC order.
assert(loadfile("Agio_History/HistoryCodec.lua"))()
assert(loadfile("Agio_History/History365.lua"))()
assert(loadfile("Agio_History/UsualPrice.lua"))()
-- The client fires ADDON_LOADED of the addon after its files and its saved data: that binds the store (History365.lua).
_G.Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_History")
-- Relevance: the offline tests treat every item as relevant unless they say otherwise (tests/history_relevance.lua removes it).
_G.Agio.HistoryStore.RegisterRelevanceRule("tests", function() return true end)
-- The scanner registers its client event at load: the wrapper keeps the listeners it registers, so the Full Scan
-- tests can deliver REPLICATE_ITEM_LIST_UPDATE the way the client does.
_G.__scannerWoWListeners = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		_G.__scannerWoWListeners[name] = fn
		return realRegister(name, fn)
	end
	assert(loadfile("Agio/Data/FullScanReady.lua"))()
	assert(loadfile("Agio/Data/AuctionScanner.lua"))()
	_G.Agio.Events.RegisterWoWEvent = realRegister
end
assert(loadfile("Agio/Data/VendorItems.lua"))()
assert(loadfile("Agio/Data/BisShort.lua"))()
assert(loadfile("Agio/Core/Imports.lua"))()
assert(loadfile("Agio/Core/PriceEngine.lua"))()
assert(loadfile("Agio/Core/AuctionApi.lua"))()
assert(loadfile("Agio/Core/AuctionatorBridge.lua"))()
assert(loadfile("Agio/Core/DisenchantLearning.lua"))()
assert(loadfile("Agio/Core/Disenchant.lua"))()
assert(loadfile("Agio/Core/FastLoot.lua"))()
-- The core is loaded now and Agio_Farm is not: the core registers no farm loot event and has no farm code.
assert(loadfile("../tests/farm_optional_core.lua"))()(Test, AssertEq, AssertTrue)
-- The optional farm addon (its TOC order): the history, the session, the loot feed and fast loot.
assert(loadfile("Agio_Farm/Core/FarmHistory.lua"))()
assert(loadfile("Agio_Farm/Core/FarmSession.lua"))()
assert(loadfile("Agio_Farm/Core/LootFeed.lua"))()
-- The harness fires no PLAYER_LOGIN, so the feed's ready hook never runs: the client listeners are registered here, as at ready.
_G.Agio.LootFeed.Attach()
assert(loadfile("Agio_Farm/Core/Sounds.lua"))()
assert(loadfile("Agio_Farm/Core/LootAlert.lua"))()
assert(loadfile("Agio/Core/Prewarm.lua"))()
assert(loadfile("Agio/Adapters/AH/AuctionApi.lua"))()
assert(loadfile("Agio/Adapters/AH/AuctionGate.lua"))()
assert(loadfile("Agio/Adapters/AH/AuctionQueryService.lua"))()
assert(loadfile("Agio/Adapters/AH/AuctionRefreshService.lua"))()
assert(loadfile("Agio/Adapters/NativePanels.lua"))()
assert(loadfile("Agio/Core/ItemMatch.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/TokensData.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Store.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/SkinFormat.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Skins.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Fonts.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Frames.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Text.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Shape.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Paint.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/IconsData.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Icons.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Nav.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Shell.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/LookPicker.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Button.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Choice.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Cards.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Panels.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Fields.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Table.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Toast.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Tooltip.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Menu.lua"))("Agio", {})
assert(loadfile("Agio/UI/Theme/Components/Dialog.lua"))("Agio", {})
assert(loadfile("Agio_Farm/UI/PriciestAnim.lua"))()
assert(loadfile("Agio_Farm/UI/FarmWidget.lua"))()
-- Before any test shows the widget: StateForTests on an unbuilt widget (tests/farm_widget_unbuilt.lua).
assert(loadfile("../tests/farm_widget_unbuilt.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("Agio/UI/Motion.lua"))(); assert(loadfile("Agio/UI/SaleMotion.lua"))(); assert(loadfile("Agio/UI/SaleNotice.lua"))()
-- The guided tour engine (UI/Tour.lua) and the tours of every module: each registers its steps when it loads, before any window
-- is built (Theme.Window.Create attaches the tour to every window it makes).
assert(loadfile("Agio/UI/Tour.lua"))()
for _, path in ipairs({
	"Agio/UI/Tours/Config.lua",
	"Agio/UI/Tours/Finder.lua",
	"Agio_AH/UI/Tours/Auctions.lua",
	"Agio_AH/UI/Tours/Lists.lua",
	"Agio_AH/UI/Tours/Buy.lua",
	"Agio_AH/UI/Tours/Sell.lua",
	"Agio_AH/UI/Tours/Sniper.lua",
	"Agio_Accounting/UI/Tours/Accounting.lua",
	"Agio_Deals/UI/Tours/Deals.lua",
	"Agio_Farm/UI/Tours/Farm.lua",
	"Agio_Mail/UI/Tours/Mail.lua",
	"Agio_Professions/UI/Tours/Professions.lua",
}) do
	assert(loadfile(path))()
end
assert(loadfile("Agio/UI/Kit.lua"))()
assert(loadfile("Agio/UI/NativeReturn.lua"))()
-- The core drag service, loaded with the UI as in Agio.toc: the Auction House views bind their rows to it.
assert(loadfile("Agio/UI/ItemDrag.lua"))()
assert(loadfile("Agio/UI/GridHScroll.lua"))()
assert(loadfile("Agio/UI/WelcomeStrings.lua"))()
assert(loadfile("Agio/UI/ListCards.lua"))()
assert(loadfile("Agio/UI/Welcome.lua"))()
assert(loadfile("Agio_AH/Modules/Services/AuctionBuyService.lua"))()
assert(loadfile("Agio_AH/Modules/Services/AuctionPostLedger.lua"))()
assert(loadfile("Agio_AH/Modules/Services/AuctionPostService.lua"))()
assert(loadfile("Agio_AH/Modules/FlipRadar.lua"))()
assert(loadfile("Agio_AH/Modules/SniperEngine.lua"))()
assert(loadfile("Agio_AH/Modules/ShoppingLists.lua"))()
assert(loadfile("Agio_AH/Modules/BuyLists.lua"))()
assert(loadfile("Agio_AH/Modules/BuyAlerts.lua"))()
assert(loadfile("Agio_AH/Modules/HistoryRelevance.lua"))()
assert(loadfile("Agio_AH/Modules/BuyListsTransfer.lua"))()
assert(loadfile("Agio_AH/Modules/OfferColumns.lua"))()
assert(loadfile("Agio_AH/Modules/RowSelection.lua"))()
assert(loadfile("Agio_AH/Modules/OwnedAuctions.lua"))()
assert(loadfile("Agio_AH/Modules/UndercutScan.lua"))()
assert(loadfile("Agio_AH/Modules/ItemListSort.lua"))()
assert(loadfile("Agio_AH/Modules/ListPrices.lua"))()
assert(loadfile("Agio_AH/Modules/PriceRefresh.lua"))()
assert(loadfile("Agio_AH/Modules/SearchTiming.lua"))()
assert(loadfile("Agio_AH/Modules/TopSellers.lua"))()
assert(loadfile("Agio_AH/Modules/BrowseIndex.lua"))()
assert(loadfile("Agio_AH/Modules/KnownBrowse.lua"))()
assert(loadfile("Agio_AH/Modules/SearchBatches.lua"))()
assert(loadfile("Agio_Professions/Data/RecipeItems.lua"))()
assert(loadfile("Agio_Professions/Data/EnchantTargets.lua"))()
assert(loadfile("Agio_Professions/Modules/CraftProfit.lua"))()
assert(loadfile("Agio_Professions/Core/AdvisorModel.lua"))()
assert(loadfile("Agio_Professions/Core/ProfessionCooldowns.lua"))()
assert(loadfile("Agio_Professions/Core/ProfessionCache.lua"))()
assert(loadfile("Agio_Professions/Core/CraftQueue.lua"))()
assert(loadfile("Agio_Professions/Core/DisenchantGate.lua"))()
assert(loadfile("Agio_Professions/Core/DisenchantPlanner.lua"))()
assert(loadfile("Agio_Professions/Core/CraftMath.lua"))()
assert(loadfile("Agio_Professions/Core/HubNames.lua"))()
assert(loadfile("Agio_Professions/Core/HubPrices.lua"))()
assert(loadfile("Agio_Professions/Core/ProfessionsStrings.lua"))()
assert(loadfile("Agio_Professions/Core/HubSettings.lua"))()
-- The item tooltip registers the client events it listens to: the wrapper keeps them, so tests/tooltip_disenchant.lua can
-- deliver MODIFIER_STATE_CHANGED and ITEM_DATA_LOAD_RESULT the way the client does and check that no redraw follows.
_G.__tooltipWoWListeners = {}
do
	local realRegister = _G.Agio.Events.RegisterWoWEvent
	_G.Agio.Events.RegisterWoWEvent = function(name, fn)
		local list = _G.__tooltipWoWListeners[name] or {}
		list[#list + 1] = fn
		_G.__tooltipWoWListeners[name] = list
		return realRegister(name, fn)
	end
	assert(loadfile("Agio_Tooltips/Tooltips/ItemTooltip.lua"))()
	_G.Agio.Events.RegisterWoWEvent = realRegister
end
assert(loadfile("Agio_Mail/Modules/MailHistory.lua"))()
assert(loadfile("Agio_Mail/Modules/MailAltBoxes.lua"))()
assert(loadfile("Agio_Mail/Modules/MailAlts.lua"))()
assert(loadfile("Agio_Mail/Modules/MailApi.lua"))()
assert(loadfile("Agio_Mail/Modules/MailFSM.lua"))()
-- The accounting module (Agio_Accounting). Its absence is tested first, with the Dashboard host (now in the core) and the
-- AH services and the mail FSM loaded (tests/accounting_module.lua); then its files load in their TOC order, and its
-- presence is tested.
assert(loadfile("Agio/UI/DashboardFrame.lua"))()
local AccountingModule = assert(loadfile("../tests/accounting_module.lua"))()
AccountingModule.Absent(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_Accounting/Core/AccountingLabels.lua"))()
assert(loadfile("Agio_Accounting/Core/AccountingLedger.lua"))()
assert(loadfile("Agio_Accounting/Core/AccountingItems.lua"))()
assert(loadfile("Agio_Accounting/Core/AccountingWindow.lua"))()
assert(loadfile("Agio_Accounting/Core/Accounting.lua"))()
assert(loadfile("Agio_Accounting/UI/AccountingTable.lua"))()
assert(loadfile("Agio_Accounting/UI/ItemDetail.lua"))()
assert(loadfile("Agio_Accounting/UI/SummaryTab.lua"))()
assert(loadfile("Agio_Accounting/UI/MovesTab.lua"))()
assert(loadfile("Agio_Accounting/UI/ItemsTab.lua"))()
assert(loadfile("Agio_Accounting/UI/ConfigAccounting.lua"))()
assert(loadfile("Agio_Accounting/Agio_Accounting.lua"))()
AccountingModule.Present(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_AH/Modules/FlipRadar.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyValidation.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyLot.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyPolicy.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyModeSniper.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyCoordinator.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/Purchase.lua"))(); assert(loadfile("Agio_AH/Modules/Buy/BuyQueries.lua"))(); assert(loadfile("Agio_AH/Modules/SellPlanner.lua"))(); assert(loadfile("Agio_AH/UI/AHModals.lua"))(); assert(loadfile("Agio_AH/UI/OfferGrid.lua"))(); assert(loadfile("Agio_AH/UI/ItemSortToggles.lua"))(); assert(loadfile("Agio_AH/UI/BuyNavPanel.lua"))(); assert(loadfile("Agio_AH/UI/BuyHeader.lua"))(); assert(loadfile("Agio_AH/UI/BuyFlipBar.lua"))();assert(loadfile("Agio_AH/Modules/OfferCheck.lua"))(); assert(loadfile("Agio_AH/UI/BuyView.lua"))(); assert(loadfile("Agio_AH/UI/SellBagsPanel.lua"))(); assert(loadfile("Agio_AH/UI/SellPriceHint.lua"))(); assert(loadfile("Agio_AH/UI/FavoriteRibbon.lua"))(); assert(loadfile("Agio_AH/UI/SellView.lua"))(); assert(loadfile("Agio_AH/UI/AuctionsView.lua"))(); assert(loadfile("Agio/UI/ChartWidget.lua"))(); assert(loadfile("Agio_AH/UI/FullScanStatus.lua"))(); assert(loadfile("Agio_AH/UI/AHFrame.lua"))(); assert(loadfile("Agio_AH/UI/SideChartPanel.lua"))(); assert(loadfile("../tests/ah_buy_rules.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_select.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_instant_offers.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_sniper_texts.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_npc_mark.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_offer_hscroll.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_browse_retry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_gate_busy.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_known_browse.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/category_pages.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/order_fade.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/memory_budget.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_request_priority.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_price_refresh.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/price_refresh_dispatch.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/offer_check.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_answer_keys.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sniper_audit.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sniper_settings.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sniper_limit_selects.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sell_lowest_price.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_subtitle.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sell_price_hint.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/favorite_ribbon.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sale_motion.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_confirm_priority.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_services.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_post_confirm.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/post_cancel_entry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_post_pending.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_post_row.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_resize.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_view_resize.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_view_limits.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_sell_price_refresh.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_refresh_stop_all.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/full_scan_window.lua"))()(Test, AssertEq, AssertTrue)
-- Loaded before Sandbox.Seal(): the layer tests read the addon sources with io.
assert(loadfile("../tests/skin_icons.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/minimap_icon.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/theme_neutral.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/theme_tokens.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/theme_components.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/window_size_badge.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/window_resize_cost.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/look_picker.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_match.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/skin_text_fallback.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/skin_text_fit_codes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/fullscan_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/fast_loot.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/json.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_alerts.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists_transfer.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists_edit_snapshot.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists_edit_ops.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists_favorites.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/buy_lists_names.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_drag.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_item_drag_sources.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_AH/UI/QuickBuyDock.lua"))()
assert(loadfile("Agio_AH/UI/QuickBuyList.lua"))()
-- These three test the lists window alone: the Auction House window it opens beside it is tested in tests/ah_browse.lua.
local realOpenBrowse = Agio.UI.AHFrame.OpenBrowse
Agio.UI.AHFrame.OpenBrowse = function() return false end
assert(loadfile("../tests/quick_buy_list.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/quick_buy_list_layout.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/quick_buy_list_load.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/quick_buy_list_dock.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/quick_buy_suggest_resize.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/font_glyphs.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/quick_buy_list_fixes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/page_reading.lua"))()(Test, AssertEq, AssertTrue)
Agio.UI.AHFrame.OpenBrowse = realOpenBrowse
-- Loaded before Sandbox.Seal(): the guards read the addon sources with io.
assert(loadfile("../tests/ah_buy_modes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_mode_parity.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/purchase_entry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_stacks.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_max.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_nonstackable.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_buy_end_to_end.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_commodity_confirm_quote.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_ask_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_throttle_qa2.lua"))()(Test, AssertEq, AssertTrue)
for path in Parts.extra:gmatch("[^,]+") do
	assert(loadfile(path))()(Test, AssertEq, AssertTrue)
end
assert(loadfile("../tests/buy_gold_check.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/purchase_reload.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/owned_auctions.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/auctions_view_item_info.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sniper_empty_notice.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/client_strings.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_tooltips.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_values_only.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_auctionable.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_yields.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_eligibility.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_value.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_learning.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_disenchant.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_shift_totals.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_disenchant_requirement.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/tooltip_config_page.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_config.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_data_block.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_skill.lua"))()(Test, AssertEq, AssertTrue)
-- The Professions advisor and the arbitrage module load before the configuration window tests: a module page is built only
-- while its module is registered (configPage.build, Core/Modules.lua), and the window tests read the registered pages.
assert(loadfile("Agio_Professions/UI/ProfessionsOverlay.lua"))()
assert(loadfile("Agio_Professions/UI/MaterialList.lua"))()
assert(loadfile("Agio_Professions/UI/QueueAside.lua"))()
assert(loadfile("Agio_Professions/UI/MaterialsTab.lua"))()
assert(loadfile("Agio_Professions/UI/AltsTab.lua"))()
assert(loadfile("Agio_Professions/UI/UnknownTab.lua"))()
assert(loadfile("Agio_Professions/UI/RecipesTable.lua"))()
assert(loadfile("Agio_Professions/UI/ProfessionMenu.lua"))()
assert(loadfile("Agio_Professions/UI/DisenchantButton.lua"))()
assert(loadfile("Agio_Professions/UI/DisenchantWindow.lua"))()
assert(loadfile("../tests/disenchant_window.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/disenchant_click.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_Professions/UI/Advisor.lua"))()
assert(loadfile("Agio_Professions/UI/ConfigProfessionsPage.lua"))()
-- The arbitrage module (Agio_Deals, in its TOC order): the texts, the rules, the window placeholder and the entry.
assert(loadfile("Agio_Deals/Core/DealsStrings.lua"))()
assert(loadfile("Agio_Deals/Core/DealsHidden.lua"))()
assert(loadfile("Agio_Deals/Core/DealsModel.lua"))()
assert(loadfile("Agio_Deals/UI/DealsWindow.lua"))()
assert(loadfile("Agio_Deals/UI/ConfigDealsPage.lua"))()
assert(loadfile("Agio_Deals/Deals.lua"))()

assert(loadfile("../tests/config_schema.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/side_chart_icon.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_chart_empty_state.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_chart_host_visibility.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_list_sort.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_catalog.lua"))()(Test, AssertEq, AssertTrue)
-- Loaded before Sandbox.Seal(): the wiring test reads the module sources with io.
assert(loadfile("../tests/hourly_history.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/addon_surface_guard.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_relevance.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_size.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_store.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_window.lua"))()(Test, AssertEq, AssertTrue, loadFile)
assert(loadfile("../tests/config_window_writes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/dialog_text_area.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_search.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/error_report.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/welcome.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/reload_request.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prebuilt_lists.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_market_status.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_column_list.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/shared_grid_cells.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_key_request_retry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_grid_hover.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_reorder.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ui_language.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/open_timing.lua"))()(Test, AssertEq, AssertTrue, ioOpen)
assert(loadfile("../tests/config_toasts_page.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_Mail/Modules/MailRecipients.lua"))(); assert(loadfile("Agio_Mail/Modules/MailContacts.lua"))(); assert(loadfile("../tests/mail_recipients.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_fsm_send.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_fsm_takes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_queue_identity.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/chat_feedback.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sql_bag_filter.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/strings.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/i18n_locales.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/i18n_fonts.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_names_client.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/money_format.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/money_colour_rule.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/money_one_formatter.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/inline_number.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("Agio_Mail/Modules/MailText.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailAsidePanel.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailInboxPanel.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailReaderPanel.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailHistoryReader.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailSendPanel.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailContactPopover.lua"))(); assert(loadfile("Agio_Mail/UI/Mail/MailAltsPanel.lua"))(); assert(loadfile("Agio_Mail/UI/MailPanel.lua"))(); assert(loadfile("../tests/mail_panel.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/bag_lock.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/skin_search_box.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_count_summary.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_search.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_refresh.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_history.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_alt_boxes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_alts_rules.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/mail_contacts.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/price_local.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/provider_scopes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/source_guard.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/demand_format.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ignore_buttons.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/text_upper.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/price_widgets.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/inventory_contract.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/inventory_consumers.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/inventory_capture.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/core_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/user_strings.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_series.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/accounting_window.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/grid_columns.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_column_align.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_pages_fixes.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_mail_page.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/config_ready_lists.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/grid_hscroll.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/dashboard_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/accounting_top_list.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/accounting_flows.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/accounting_retention.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/accounting_lazy_ledger.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/advisor_toggle.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/advisor_shell.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/native_return.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_unknown.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/advisor_features.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/advisor_ganancia.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_cut_auto.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_overlay.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_qa2.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_cache.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_queue.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_enchant_target.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_queue_columns.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_craft_all.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/materials_cost_action.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/enchant_recipe_icon.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/advisor_title_bar.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_characters.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_tabs.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prof_price_feed.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/top_sellers.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prewarm.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/prewarm_cache.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_mail_detection.lua"))()(Test, AssertEq, AssertTrue)
-- The auction house prices: the open house (detection), the cut per house, and the prices of every house.
assert(loadfile("../tests/ah_house_detection.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_cut_by_house.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_cut_modules.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/house_prices.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/house_quote.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/packed_rows.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/house_latest_prune.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/usual_price.lua"))()(Test, AssertEq, AssertTrue)
-- Agio Sync presence: the one decision (Core/Sync.lua), the 4-day limit, the change event and the status details.
assert(loadfile("../tests/sync_presence.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/house_live.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/price_feed.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/deals_model.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/deals_window.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/deals_config_page.lua"))()(Test, AssertEq, AssertTrue)
-- The features gated by Agio Sync (house row, BiS, Arbitrage): after the arbitrage and configuration files they gate.
assert(loadfile("../tests/sync_gated_features.lua"))()(Test, AssertEq, AssertTrue)
-- The module registry and the hosts that render from it (navigation, minimap, /agio help): after every module file.
assert(loadfile("../tests/module_registry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/module_catalog.lua"))()(Test, AssertEq, AssertTrue)
-- The minimap menu (the core entries first, then the modules' entries) and the item finder it opens (UI/ItemFinder.lua).
assert(loadfile("Agio/UI/MinimapMenu.lua"))()
assert(loadfile("Agio/UI/ItemFinder.lua"))()
assert(loadfile("../tests/item_finder.lua"))()(Test, AssertEq, AssertTrue)
-- The row tooltips of the item finder (the shared item tooltip, hidden on leave, scroll, search and close).
assert(loadfile("../tests/item_finder_tooltip.lua"))()(Test, AssertEq, AssertTrue)
-- The minimap menu entries the modules register (the left click of the minimap button): after every module file.
assert(loadfile("../tests/minimap_menu.lua"))()(Test, AssertEq, AssertTrue)
-- The module-owned configuration (keys and defaults registered with the module): after every module file.
assert(loadfile("../tests/module_owned_config.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_house_row.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_ids.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_retention.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/pricebook_history_reader.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/pricebook_registry.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/realm_files.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/latest_price.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/latest_prices_after_close.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_wanted.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_view_days_packed.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_request_button.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/chart_history_1d_7d.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/price_download.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/data_retention.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/chart_series_ranges.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/history_contract.lua"))()(Test, AssertEq, AssertTrue)
-- The Farming tab registers itself with the Dashboard when it loads: the Dashboard (loaded by tests/dashboard_qa2.lua) is
-- the one it joins here.
assert(loadfile("Agio_Farm/UI/FarmTab.lua"))()
-- The farm config pages load after the tab, as in Agio_Farm.toc.
assert(loadfile("Agio_Farm/UI/ConfigFarmPage.lua"))()
assert(loadfile("Agio/UI/Config/ConfigGame.lua"))()
assert(loadfile("../tests/farm_session.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_history.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_dashboard_tabs.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_tab_markers.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_loot_log.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_loot_not_accounted.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_auto_start.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/loot_alert.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/loot_parsing.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/farm_ui.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/log_persistence.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/dev_build_flags.lua"))()(Test, AssertEq, AssertTrue)
-- The deploy keeps the files the Agio Sync app writes into the installed module (static guard of scripts/deploy.ps1).
assert(loadfile("../tests/deploy_keep_static.lua"))()(Test, AssertEq, AssertTrue)
-- The QA tester (Agio_QA, development only): its guards and its catalog, run on the real stores of this harness.
assert(loadfile("../tests/qa_tester.lua"))()(Test, AssertEq, AssertTrue)
-- The live test runner (Agio_LiveTests, development only, #263).
assert(loadfile("../tests/live_tests.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/live_flows_real_code.lua"))()(Test, AssertEq, AssertTrue)
-- Motion of Agio (issue #237): the gate and the suppression, the windows, the sections, the chart reveal, the Configuration section
-- and the QA tester without any animation. Loaded after the QA tester, which loads the QA module.
assert(loadfile("../tests/motion_windows.lua"))()(Test, AssertEq, AssertTrue)
-- The attention blink (Motion.SetAttention, issue #199): the whole control and the text part, the restart on show, the steady look.
assert(loadfile("../tests/motion_attention.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/window_transparency.lua"))()(Test, AssertEq, AssertTrue)
-- The look of the windows with the transparency on and off: the Welcome's style step, region by region (issue #238).
assert(loadfile("../tests/window_transparency_look.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/bold_text_resilience.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/skins.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/qa_capture_frame.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/qa_matrix.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/qa_flat_colours.lua"))()(Test, AssertEq, AssertTrue)
-- The QA item data (Core/ClientItems.lua): the sample items answer their names in es and en, Teardown restores the client.
assert(loadfile("../tests/qa_item_names.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/qa_prototype_samples.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/qa_professions.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/item_client.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/dev_tools.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/sniper_bis_leveling.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/auctionator_bridge.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/external_provider_fallback.lua"))()({ Test = Test, AssertEq = AssertEq, AssertTrue = AssertTrue })
assert(loadfile("../tests/import_prices.lua"))()({ Test = Test, AssertEq = AssertEq, AssertTrue = AssertTrue })
assert(loadfile("../tests/fullscan_giveway.lua"))()({ Test = Test, AssertEq = AssertEq, AssertTrue = AssertTrue })
-- The Auction House browse mode (Ver subasta): the flag, the gate, the offline index and the window. Loaded last: it builds
-- the window with a fake client, so no test loaded after it may find that window built.
assert(loadfile("../tests/ah_buy_all_items.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/ah_browse.lua"))()(Test, AssertEq, AssertTrue, OnCleanup)
-- The language change on the shell windows (Auction House, Accounting): their texts follow es, en and back to es (issue #135).
-- After the browse mode: it builds a second Auction House window, and the browse tests go on with the first one.
assert(loadfile("../tests/window_language.lua"))()(Test, AssertEq, AssertTrue)
assert(loadfile("../tests/column_header_tips.lua"))()(Test, AssertEq, AssertTrue)
-- The client's load order for saved data (SavedVariables): three luajit sessions per scenario, each with the real files.
assert(loadfile("../tests/client_order.lua"))()(Test, AssertEq, AssertTrue)
-- The compact form of the prices.
assert(loadfile("../tests/price_rows.lua"))()(Test, AssertEq, AssertTrue)
-- The source of each house: the Agio Sync file, its saved copy and the website download.
assert(loadfile("../tests/house_source.lua"))()(Test, AssertEq, AssertTrue)
-- The saved copy of the Agio Sync tables.
assert(loadfile("../tests/saved_prices.lua"))()(Test, AssertEq, AssertTrue)

-- Guard: the deployable modules never load or reference Phase 1 mock data.
Test("Runtime: no MockData, MOCK_MODE or test fixtures in deployable modules", function()
	local tcos = {
		"Agio/Agio.toc",
		"Agio_AH/Agio_AH.toc",
		"Agio_Accounting/Agio_Accounting.toc",
		"Agio_Mail/Agio_Mail.toc",
		"Agio_Tooltips/Agio_Tooltips.toc",
		"Agio_Professions/Agio_Professions.toc",
		"Agio_Farm/Agio_Farm.toc",
		"Agio_Deals/Agio_Deals.toc",
		"Agio_History/Agio_History.toc",
		"Agio_HistoryCopy/Agio_HistoryCopy.toc",
		"Agio_Prices/Agio_Prices.toc",
		"Agio_Houses/Agio_Houses.toc",
		"Agio_Realms/Agio_Realms.toc",
		"Agio_Import/Agio_Import.toc",
	}
	local scanned = 0
	for t = 1, #tcos do
		local tocPath = tcos[t]
		local fh = assert(io.open(tocPath, "r"), "cannot open " .. tocPath)
		local toc = fh:read("*a")
		fh:close()
		AssertTrue(toc:find("MockData", 1, true) == nil, tocPath .. " loads MockData")
		AssertTrue(toc:find("fixtures", 1, true) == nil, tocPath .. " loads a test fixture")
		local dir = tocPath:match("^(.-)/[^/]+$")
		for entry in toc:gmatch("[^\r\n]+") do
			entry = entry:gsub("^%s+", ""):gsub("%s+$", "")
			if entry:match("%.lua$") then
				local path = dir .. "/" .. entry:gsub("\\", "/")
				local srcFile = assert(io.open(path, "r"), "cannot open " .. path)
				local src = srcFile:read("*a")
				srcFile:close()
				scanned = scanned + 1
				AssertTrue(src:find("MOCK_MODE", 1, true) == nil, path .. " references MOCK_MODE")
				AssertTrue(src:find("MockData", 1, true) == nil, path .. " references MockData")
			end
		end
	end
	AssertTrue(scanned > 0, "the runtime TOCs list Lua files")
	-- The one exception to "no sample data in deployable modules" is Agio_QA (owner, 2026-12-01): the development
	-- tester may load its own fixtures, it is never a deployable TOC above and it is copied by deploy.ps1 -Dev only.
	local QA_EXCEPTION = "Agio_QA/Agio_QA.toc"
	for t = 1, #tcos do
		AssertTrue(tcos[t] ~= QA_EXCEPTION, "the QA tester is not a deployable TOC")
	end
	local qaToc = io.open(QA_EXCEPTION, "r")
	AssertTrue(qaToc ~= nil, "the QA exception is the Agio_QA TOC")
	if qaToc then
		qaToc:close()
	end
	local fixture = io.open("../tests/fixtures/mock_data.lua", "r")
	AssertTrue(fixture ~= nil, "the test fixture stays under tests/")
	if fixture then
		fixture:close()
	end
end)

Sandbox.Seal()
local Agio = _G.Agio

-- =========================================================================
-- 1. Log tests (tests/log_persistence.lua is loaded before the sandbox seals loadfile)
-- =========================================================================
Test("Log: SafeCall captures errors with stack and never swallows silently", function()
	Agio.ClearLog()
	local ok, err = Agio.SafeCall("test", "boom", function()
		error("kaboom-test")
	end)
	AssertEq(ok, false, "SafeCall must return false on error")
	AssertTrue(tostring(err):find("kaboom-test", 1, true) ~= nil, "error message preserved")
	local logs = Agio.GetLogs()
	AssertEq(#logs, 1, "error must be logged")
	AssertEq(logs[1].level, "error", "logged at error level")
	AssertTrue(type(logs[1].data) == "table" and type(logs[1].data.stack) == "string", "stack stored in data")
end)

-- =========================================================================
-- 2. Money tests (1-copper precision & -5% cut)
-- =========================================================================
Test("Money: ToParts, FromParts and 1-copper -5% cut math", function()
	local g, s, c = Agio.Money.ToParts(14823560)
	AssertEq(g, 1482, "gold")
	AssertEq(s, 35, "silver")
	AssertEq(c, 60, "copper")
	AssertEq(Agio.Money.FromParts(1482, 35, 60), 14823560, "roundtrip copper")

	AssertEq(Agio.Money.NetAfterCut(10000), 9500, "1g net after 5% cut")
	AssertEq(Agio.Money.CutAmount(10000), 500, "1g cut amount")
	AssertEq(Agio.Money.CutAmount(99), 4, "floor(99 * 5 / 100) == 4")
	AssertEq(Agio.Money.NetAfterCut(99), 95, "99 - floor(99 * 5 / 100) == 95")
	for c = 1, 19 do
		AssertEq(Agio.Money.CutAmount(c, 5), 0, c .. "c cut at 5% is 0")
		AssertEq(Agio.Money.NetAfterCut(c, 5), c, c .. "c net at 5% is 100%")
	end
	AssertEq(Agio.Money.CutAmount(20, 5), 1, "20c cut at 5% is 1")
	AssertEq(Agio.Money.NetAfterCut(20, 5), 19, "20c net at 5% is 19")
	AssertEq(Agio.CalcAHFee(100, true), 15, "100c neutral AH (15%) fee is 15")
	AssertEq(Agio.CalcAHNet(100, true), 85, "100c neutral AH (15%) net is 85")
	AssertEq(Agio.Money.NetAfterCut(0), 0, "zero net")
end)

-- =========================================================================
-- 3. FlipRadar + 2-layer SafeBuy guard tests
-- =========================================================================
Test("FlipRadar: evaluates profitable offers, ROI and persists across refresh/buys", function()
	local FlipRadar = Agio.MODULES.FlipRadar
	local radar = FlipRadar.New()
	local offers = {
		{ id = 1, qty = 2, price = 1400000 },
		{ id = 2, qty = 3, price = 1500000 },
		{ id = 3, qty = 5, price = 1600000 }, -- target: net = 1,520,000
		{ id = 4, qty = 4, price = 1700000 },
	}
	FlipRadar.Toggle(radar, 13468, 1600000)
	local eval = FlipRadar.Evaluate(radar, offers)
	AssertTrue(eval ~= nil, "eval present")
	AssertEq(eval.netTarget, 1520000, "floor(1600000 * 0.95)")
	AssertEq(eval.units, 5, "2 + 3 profitable units")
	AssertEq(eval.investment, 2 * 1400000 + 3 * 1500000, "total investment")
	AssertEq(eval.profit, 2 * 120000 + 3 * 20000, "total net profit")
	AssertEq(eval.byOfferId[1].role, "profit", "offer 1 profitable")
	AssertEq(eval.byOfferId[3].role, "target", "offer 3 target")
	AssertEq(eval.byOfferId[4], nil, "offer 4 untouched")

	-- Persists on same item after refresh/purchase, clears on item switch
	FlipRadar.SyncItem(radar, 13468)
	AssertEq(radar.targetPrice, 1600000, "target persists on same item")
	FlipRadar.SyncItem(radar, 12360)
	AssertEq(radar.targetPrice, nil, "target clears on item change")
end)

Test("FlipRadar: 2-layer SafeBuy guard prioritizes Flip ceiling over market %", function()
	local FlipRadar = Agio.MODULES.FlipRadar
	local radar = FlipRadar.New()
	local market = 1000000

	-- No radar active: Layer 2 (120% market) triggers at > 1,200,000
	local need1 = FlipRadar.CheckSafeBuy(radar, 1150000, market, 120)
	AssertEq(need1, false, "115% <= 120% safe")
	local need2, reason2 = FlipRadar.CheckSafeBuy(radar, 1250000, market, 120)
	AssertEq(need2, true, "125% > 120% triggers guard")
	AssertEq(reason2, "market_ceiling", "reason is market_ceiling")

	-- Radar active at 1,000,000 (net = 950,000): Layer 1 overrides Layer 2
	FlipRadar.Toggle(radar, 13468, 1000000)
	local need3 = FlipRadar.CheckSafeBuy(radar, 940000, market, 120)
	AssertEq(need3, false, "below flip net target is safe")
	local need4, reason4 = FlipRadar.CheckSafeBuy(radar, 960000, market, 120)
	AssertEq(need4, true, "above flip net target requires confirm even though < 120% market")
	AssertEq(reason4, "flip_ceiling", "reason is flip_ceiling")
end)

-- =========================================================================
-- 5. Mail item search: shared Agio.ItemMatch, no SQL filter module
-- =========================================================================
Test("Mail search: shared ItemMatch matcher, no SqlBagFilter and no SQL memory", function()
	local M = Agio.ItemMatch
	AssertEq(Agio.MODULES.SqlBagFilter, nil, "SqlBagFilter is gone")
	AssertEq(Agio.MODULES.MailAlts ~= nil, true, "MailAlts is loaded")
	AssertEq(Agio.MODULES.MailHistory ~= nil, true, "MailHistory is loaded")
	AssertEq(M.Matches("Mena de Cobre", "cobre"), true, "a word matches as a substring, case folded")
	AssertEq(M.Matches("Poción de Maná Mayor", "pocion; mana"), true, "accents fold and ';' separates alternatives")
	AssertEq(M.Matches("Arcanite Bar", "%bar%"), false, "no SQL wildcards: % is a literal")
	AssertEq(M.Matches("Black Lotus", "lotus"), true, "a part of the name matches")
end)

-- =========================================================================
-- 6. MarketProviderAdapter tests (the Agio Sync pricebook reader)
-- =========================================================================
Test("MarketProviderAdapter: reads the pricebook columns by name, a missing column stays nil and zero demand is no estimate", function()
	local Bridge = Agio.MarketProvider
	Bridge.ResetForTests()
	TestPricebook.Set(TestAddonNs, {
		[13468] = { lowest = 10020, typical = 20664, longTerm = 32768, salesPerDay = 3.5, listings = 5, recent = 21000 },
		[2589] = { lowest = 500, recent = 700, salesPerDay = 0 },
	}, "2026-12-02")

	local p = Bridge.GetItemPrices("i:13468")
	AssertTrue(p ~= nil, "prices resolved")
	AssertEq(p.lowest, 10020, "lowest read by its column name")
	AssertEq(p.typical, 20664, "typical read by its column name")
	AssertEq(p.recent, 21000, "recent read by its column name")
	AssertEq(p.longTerm, 32768, "longTerm read by its column name")
	AssertEq(p.listings, 5, "listings read by its column name")
	AssertEq(p.salesPerDay, 3.5, "salesPerDay is a plain decimal, not scaled")
	AssertEq(p.source, "provider", "source tagged as provider")

	local q = Bridge.GetItemPrices("i:2589")
	AssertEq(q.typical, 700, "typical falls back to recent when the pricebook has no typical")
	AssertEq(q.longTerm, nil, "a column without a value is nil")
	AssertEq(q.salesPerDay, nil, "salesPerDay 0 means no estimate")
	AssertEq(Bridge.GetItemPrices("i:99999"), nil, "an item the pricebook does not hold has no prices")

	local stats = Bridge.GetStats()
	AssertEq(stats.rows, 2, "2 rows in the pricebook")
	AssertEq(#Bridge.GetAllItemKeys(), 2, "the item keys are the pricebook rows")
	TestPricebook.Clear(TestAddonNs)
	Bridge.ResetForTests()
	AssertEq(Bridge.GetItemPrices("i:13468"), nil, "without a pricebook there are no prices")
end)

-- =========================================================================
-- 7. History365 tests (pack/unpack, LRU eviction, >365d purge)
-- =========================================================================
Test("History365: pack/unpack, latest-reading minimum of the day, LRU capacity and 90-day purge", function()
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()

	local packed = H.Pack(14500, 16000, 15200)
	AssertEq(packed, "b6s;ccg;bq8", "packed record: base-36 fields")
	local a, b, c = H.Unpack(packed)
	AssertEq(a, 14500, "unpacked min")
	AssertEq(b, 16000, "unpacked mkt")
	AssertEq(c, 15200, "unpacked hist")

	local today = 20000
	H.RecordSnapshot("i:13468", 15000, 16000, 15500, today)
	H.RecordSnapshot("i:13468", 14200, 16100, nil, today)
	H.RecordSnapshot("i:13468", 14900, nil, nil, today)
	local latest = Agio.PriceLatest.Get("i:13468")
	AssertTrue(latest ~= nil, "today snapshot exists")
	AssertEq(latest.lowest, 14900, "the latest reading is the day lowest, not the lowest of the day (14200)")
	AssertEq(latest.typical, 16100, "latest market preserved")
	AssertEq(latest.longTerm, 15500, "longTerm kept when nil")

	-- LRU stress (> 128 items)
	for i = 1, 140 do
		local k = "i:" .. tostring(50000 + i)
		H.RecordSnapshot(k, 1000 + i, 2000 + i, 1500 + i, today)
		local l = Agio.PriceLatest.Get(k)
		AssertEq(l.lowest, 1000 + i, "LRU item readable")
	end

	-- Purge > 90 days (the daily retention)
	H.RecordSnapshot("i:99999", 500, 600, 700, today - 400)
	H.RecordSnapshot("i:99998", 800, 900, 1000, today - 60)
	local removed = H.PurgeOld(today)
	AssertEq(removed, 1, "expired >90d entry purged")
	AssertEq(Agio.PriceLatest.Get("i:99999").lowest, 500, "the latest price survives the history purge: the core keeps the most recent seen")
	AssertTrue(Agio.PriceLatest.Get("i:99998") ~= nil, "recent item kept")
end)

-- =========================================================================
-- 8. PriceEngine cascade tests
-- =========================================================================
Test("PriceEngine: cascade history_today -> provider -> history_14d -> vendor", function()
	local PE = Agio.PriceEngine
	local H = Agio.History365
	local Bridge = Agio.MarketProvider
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Bridge.ResetForTests()

	local today = 20500
	-- 1. history_today wins
	H.RecordSnapshot("i:1001", 5000, 6000, 5500, today)
	local p1 = PE.GetPrice("i:1001", today)
	AssertEq(p1.source, "history_today", "tier 1: history_today")
	AssertEq(p1.lowest, 5000, "tier 1 lowest")

	-- 2. provider wins when no today entry
	TestPricebook.Set(TestAddonNs, { [1002] = { typical = 1024 } })
	local p2 = PE.GetPrice("i:1002", today)
	AssertEq(p2.source, "provider", "tier 2: provider")
	AssertEq(p2.typical, 1024, "typical from the pricebook")

	-- 3. history_14d wins when no today & no provider
	H.RecordSnapshot("i:1003", 7777, 8888, 9999, today - 5)
	local p3 = PE.GetPrice("i:1003", today)
	AssertEq(p3.source, "history_14d", "tier 3: history_14d")
	AssertEq(p3.lowest, 7777, "tier 3 lowest")

	-- 4. vendor fallback when nothing else exists
	_G.C_Item = {
		GetItemInfo = function(id)
			if id == 1004 then
				return "Test", nil, 1, 1, 1, "", "", 1, "", 0, 250
			end
		end,
	}
	local p4 = PE.GetPrice("i:1004", today)
	AssertEq(p4.source, "vendor", "tier 4: vendor")
	AssertEq(p4.vendor, 250, "tier 4 vendor price")
	_G.C_Item = nil
end)

-- =========================================================================
-- 9. Agio.AH tests (Forever 2/8/24 durations + category filters)
-- =========================================================================
Test("AH adapters: Forever durations (2/8/24) and category filter tree", function()

	AssertEq(Agio.AH.Api.DurationToIndex(2), 1, "2h -> index 1")
	AssertEq(Agio.AH.Api.DurationToIndex(8), 2, "8h -> index 2")
	AssertEq(Agio.AH.Api.DurationToIndex(24), 3, "24h -> index 3")
	AssertEq(Agio.AH.Api.IndexToHours(1), 2, "index 1 -> 2h")
	AssertEq(Agio.AH.Api.IndexToHours(2), 8, "index 2 -> 8h")
	AssertEq(Agio.AH.Api.IndexToHours(3), 24, "index 3 -> 24h")

	local rawCats = {
		{
			name = "Objetos comerciables",
			filters = { { classID = 7 } },
			subCategories = {
				{ name = "Hierbas", filters = { { classID = 7, subClassID = 9 } } },
				{ name = "Metal y piedra", filters = { { classID = 7, subClassID = 7 } } },
			},
		},
		{
			name = "Consumibles",
			filters = { { classID = 0 } },
			subCategories = {},
		},
	}
	local tree = Agio.AH.Query.BuildCategories(rawCats)
	AssertEq(#tree, 2, "2 root categories")
	AssertEq(tree[1].name, "Objetos comerciables", "root cat name")
	AssertEq(tree[1].filters[1].classID, 7, "root classID")
	AssertEq(#tree[1].subCategories, 2, "2 subcategories")
	AssertEq(tree[1].subCategories[1].filters[1].subClassID, 9, "subCategory subClassID")

	-- Verify Browse forwards itemClassFilters cleanly to C_AuctionHouse.SendBrowseQuery
	local sentQuery = nil
	_G.C_AuctionHouse = {
		SendBrowseQuery = function(q) sentQuery = q end,
	}
	Agio.AH.Gate.SetAHOpen(true)
	local okBrowse = Agio.AH.Query.Browse("lotus", tree[1].subCategories[1].filters)
	Agio.AH.Gate.SetAHOpen(false)
	AssertEq(okBrowse, true, "Browse succeeded")
	AssertTrue(sentQuery ~= nil, "SendBrowseQuery called")
	AssertEq(sentQuery.searchString, "lotus", "searchString passed")
	AssertEq(#sentQuery.itemClassFilters, 1, "itemClassFilters forwarded")
	AssertEq(sentQuery.itemClassFilters[1].classID, 7, "classID forwarded")
	AssertEq(sentQuery.itemClassFilters[1].subClassID, 9, "subClassID forwarded")
	_G.C_AuctionHouse = nil
end)

-- 10. MarketProviderAdapter salesPerDay + GetAllItemKeys tests
-- =========================================================================
Test("MarketProviderAdapter: salesPerDay is a plain decimal and GetAllItemKeys lists the pricebook rows once", function()
	local Bridge = Agio.MarketProvider
	Bridge.ResetForTests()
	TestPricebook.Set(TestAddonNs, {
		[878] = { lowest = 100, salesPerDay = 4.55 },
		[13468] = { lowest = 200, salesPerDay = 396.32 },
		[2589] = { lowest = 300 },
	})

	local p1 = Bridge.GetItemPrices("i:878")
	AssertTrue(p1 ~= nil, "item 878 resolved")
	AssertEq(p1.salesPerDay, 4.55, "salesPerDay is read as it is written")

	local p2 = Bridge.GetItemPrices(13468)
	AssertTrue(p2 ~= nil, "item 13468 resolved")
	AssertEq(p2.salesPerDay, 396.32, "a larger decimal is read as it is written")

	local keys = Bridge.GetAllItemKeys()
	AssertEq(#keys, 3, "3 keys: one per pricebook row")
	local found = {}
	for i = 1, #keys do found[keys[i]] = true end
	AssertTrue(found["i:878"] and found["i:13468"] and found["i:2589"], "all unique keys present")
end)

-- =========================================================================
-- 12. AuctionScanner tests (Full Scan cooldown/busy + Daily Passive Scanner)
-- =========================================================================
Test("AuctionScanner: Full Scan guards (AH open, busy, 15m cooldown) and replicate accumulation", function()
	local S = Agio.AuctionScanner
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	S.ResetForTests()

	local t0 = 1795300000
	-- Blocked when AH closed
	Agio.AH.Gate.SetStateForTests(false, false)
	local okClosed, rClosed = S.CanFullScan(t0)
	AssertEq(okClosed, false, "full scan blocked when AH closed")
	AssertEq(rClosed, "ah_closed", "reason is ah_closed")

	-- Blocked when busy
	Agio.AH.Gate.SetStateForTests(true, true)
	local okBusy, rBusy = S.CanFullScan(t0)
	AssertEq(okBusy, false, "full scan blocked when busy")
	AssertEq(rBusy, "busy", "reason is busy")

	-- Succeeds when AH open and not busy
	Agio.AH.Gate.SetStateForTests(true, false)
	local res = S.ProcessReplicateItemsForTests({
		{ itemID = 13468, count = 1, buyoutPrice = 50000 },
		{ itemID = 13468, count = 2, buyoutPrice = 80000 }, -- 40000/u -> lowest
		{ itemID = 2589,  count = 20, buyoutPrice = 4000 }, -- 200/u
		{ itemID = 2589,  count = 10, buyoutPrice = 0 },    -- bid-only ignored
	}, t0)
	AssertEq(res.ok, true, "full scan succeeded")
	AssertEq(res.itemsUpdated, 2, "2 distinct items updated")

	local today = H.TodayKey(t0)
	local pLotus = Agio.PriceLatest.Get("i:13468")
	local pLinen = Agio.PriceLatest.Get("i:2589")
	AssertEq(pLotus.lowest, 40000, "lowest unitPrice captured for 13468")
	AssertEq(pLinen.lowest, 200, "unitPrice = buyout/count captured for 2589")

	-- Cooldown enforced for 15 min (900s)
	local okCool, remCool = S.CanFullScan(t0 + 300)
	AssertEq(okCool, false, "blocked during 15m cooldown")
	AssertEq(remCool, 600, "600s remaining")

	local okAfter, _ = S.CanFullScan(t0 + 901)
	AssertEq(okAfter, true, "allowed after 900s cooldown")
	Agio.AH.Gate.SetStateForTests(false, false)
end)

Test("AuctionScanner: Daily passive scanner pauses on open AH and runs 1x per UTC day", function()
	local S = Agio.AuctionScanner
	local Bridge = Agio.MarketProvider
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Bridge.ResetForTests()
	S.ResetForTests()

	TestPricebook.Set(TestAddonNs, {
		[13468] = { lowest = 10020, listings = 5, recent = 20664 },
		[2589] = { lowest = 32, listings = 10, recent = 64 },
	})

	local day1 = 20750
	-- Pauses while AH is open
	Agio.AH.Gate.SetStateForTests(true, false)
	local rPaused = S.RunPassiveScanForTests(day1)
	AssertEq(rPaused.paused, true, "passive scan pauses when AH is open")
	AssertEq(rPaused.reason, "ah_open", "pause reason is ah_open")

	-- Runs when AH is closed
	Agio.AH.Gate.SetStateForTests(false, false)
	local rRun = S.RunPassiveScanForTests(day1)
	AssertEq(rRun.skipped, false, "passive scan executed")
	AssertEq(rRun.recorded, 2, "2 items recorded into History365")
	-- The latest price is the newest day seen: an older passive snapshot is stored for its day but never replaces it.
	AssertTrue(Agio.PriceLatest.Get("i:13468").day >= day1, "13468 latest is never older than the snapshot")
	AssertTrue(Agio.History365.ReadRecords("prices", Agio.TestSeriesId, "i:13468")[day1] ~= nil, "13468 snapshot stored for its day")
	AssertTrue(Agio.PriceLatest.Get("i:2589").day >= day1, "2589 latest is never older than the snapshot")
	AssertTrue(Agio.History365.ReadRecords("prices", Agio.TestSeriesId, "i:2589")[day1] ~= nil, "2589 snapshot stored for its day")

	-- Skips second run on same UTC day
	local rDup = S.RunPassiveScanForTests(day1)
	AssertEq(rDup.skipped, true, "skipped second run same UTC day")
	AssertEq(rDup.reason, "already_ran", "reason is already_ran")

	-- Runs again on next UTC day
	local rNext = S.RunPassiveScanForTests(day1 + 1)
	AssertEq(rNext.skipped, false, "runs again on next UTC day")
	AssertEq(rNext.recorded, 2, "2 items recorded on day+1")
end)

-- =========================================================================
-- 13. Agio.AH: BuyQty, FormatOfferLevel & Category itemClassFilters
-- =========================================================================
Test("BuyValidation: ComputeBuyQty (default Max vs cap N vs non-commodity)", function()
	local commOffer = { isCommodity = true, qty = 25, price = 1000 }
	local itemOffer = { isCommodity = false, qty = 5, price = 5000 }

	AssertEq(Agio.MODULES.BuyValidation.ComputeBuyQty(commOffer, nil), 25, "nil cap buys full commodity qty")
	AssertEq(Agio.MODULES.BuyValidation.ComputeBuyQty(commOffer, 0), 25, "0 cap buys full commodity qty")
	AssertEq(Agio.MODULES.BuyValidation.ComputeBuyQty(commOffer, 10), 10, "cap 10 < 25 buys 10")
	AssertEq(Agio.MODULES.BuyValidation.ComputeBuyQty(commOffer, 100), 25, "cap 100 > 25 clamped to 25")
	AssertEq(Agio.MODULES.BuyValidation.ComputeBuyQty(itemOffer, 2), 5, "non-commodity ignores cap and buys full auction")
end)

Test("AH adapters: FormatOfferLevel (% vs Market, ownerCount, isMine)", function()
	local mkt = 10000

	local cheap = Agio.AH.Query.FormatOfferLevel({ price = 8800, ownerCount = 3, isMine = false }, mkt)
	AssertTrue(cheap:find("|cff0CD29D88% mkt|r", 1, true) ~= nil, "<95% colored green")
	AssertTrue(cheap:find("3 v.", 1, true) ~= nil, "shows distinct seller count")
	AssertTrue(cheap:find("Tuya", 1, true) == nil, "not marked Tuya")

	local mine = Agio.AH.Query.FormatOfferLevel({ price = 10000, ownerCount = 1, isMine = true }, mkt)
	AssertTrue(mine:find("|cffFFFFFF100% mkt|r", 1, true) ~= nil, "95..105% colored white")
	AssertTrue(mine:find("1 v.", 1, true) ~= nil, "shows 1 v.")
	AssertTrue(mine:find("|cff0CD29DTuya|r", 1, true) ~= nil, "marked Tuya")

	local warn = Agio.AH.Query.FormatOfferLevel({ price = 11500 }, mkt)
	AssertTrue(warn:find("|cffDCA77F115% mkt|r", 1, true) ~= nil, "106..120% colored amber")

	local high = Agio.AH.Query.FormatOfferLevel({ price = 13500 }, mkt)
	AssertTrue(high:find("|cffFF4D4D135% mkt|r", 1, true) ~= nil, ">120% colored red")

	local noMkt = Agio.AH.Query.FormatOfferLevel({ price = 5000, ownerCount = 2, isMine = false }, 0)
	AssertTrue(noMkt:find("—", 1, true) ~= nil and noMkt:find("2 v.", 1, true) ~= nil, "missing market shows em-dash + sellers")
end)

Test("AH adapters: BuildCategories aggregates subfilters, implicitFilter, inventoryType and skips WoW Token", function()
	local rawCats = {
		{
			name = "Armadura",
			filters = nil, -- root has no direct filters; must aggregate from subCategories
			subCategories = {
				{ name = "Tela", filters = { { classID = 4, subClassID = 1 } } },
				{ name = "Cabeza", filters = { { inventoryType = 1 } } }, -- inventoryType-only filter
			},
		},
		{
			name = "Ficha de WoW",
			HasFlag = function(_, flag) return flag == "WOW_TOKEN_FLAG" end,
			filters = { { classID = 15 } },
		},
		{
			name = "Consumibles",
			implicitFilter = 5,
			filters = { { classID = 0 } },
			subCategories = {},
		},
	}

	local tree = Agio.AH.Query.BuildCategories(rawCats)
	AssertEq(#tree, 2, "WoW Token category filtered out")
	AssertEq(#tree[1].filters, 2, "root Armor aggregated 2 filters from subcategories")
	AssertEq(tree[1].subCategories[2].filters[1].inventoryType, 1, "inventoryType-only filter preserved")
	AssertEq(tree[2].implicitFilter, 5, "implicitFilter preserved")

	local sentQuery = nil
	_G.C_AuctionHouse = {
		SendBrowseQuery = function(q) sentQuery = q end,
	}
	Agio.AH.Gate.SetAHOpen(true)
	Agio.AH.Query.Browse("", tree[2].filters, tree[2].implicitFilter)
	Agio.AH.Gate.SetAHOpen(false)
	AssertEq(sentQuery.filters[1], 5, "implicitFilter forwarded in query.filters")
	AssertEq(sentQuery.itemClassFilters[1].classID, 0, "classID forwarded in query.itemClassFilters")

	Agio.AH.Gate.SetAHOpen(true)
	Agio.AH.Query.Browse("lotus", nil, nil)
	Agio.AH.Gate.SetAHOpen(false)
	AssertEq(sentQuery.itemClassFilters, nil, "nil itemClassFilters when no category selected")
	_G.C_AuctionHouse = nil
end)

-- =========================================================================
-- 15. FlipRadar.BuildSweepOffer (commodity multi-level sweep vs single item)
-- =========================================================================
Test("FlipRadar: BuildSweepOffer sweeps all profitable commodity units and returns cheapest item auction", function()
	local FlipRadar = Agio.MODULES.FlipRadar
	local radar = FlipRadar.New()
	FlipRadar.Toggle(radar, 2589, 1000) -- netTarget = 950

	-- Multi-level commodity offers: 2 levels profitable (qty 10 @ 800 + qty 15 @ 900 = 25 units, cost 21500)
	local commOffers = {
		{ id = 1, itemID = 2589, isCommodity = true, qty = 10, price = 800 },
		{ id = 2, itemID = 2589, isCommodity = true, qty = 15, price = 900 },
		{ id = 3, itemID = 2589, isCommodity = true, qty = 50, price = 1000 }, -- target
	}
	local evalC = FlipRadar.Evaluate(radar, commOffers)
	local sweepC = FlipRadar.BuildSweepOffer(evalC, { id = 2589 })
	AssertTrue(sweepC ~= nil, "commodity sweep offer created")
	AssertEq(sweepC.isCommodity, true, "isCommodity true")
	AssertEq(sweepC.isFlipSweep, true, "isFlipSweep true")
	AssertEq(sweepC.qty, 25, "sweeps all 25 profitable units across both levels")
	AssertEq(sweepC.price, 900, "maxUnitPrice is highest profitable level (900)")
	AssertEq(sweepC.maxTotalCost, 21500, "maxTotalCost equals exact sum (10*800 + 15*900)")
	AssertEq(FlipRadar.CheckSafeBuy(radar, sweepC.price, 500, 120), false, "sweep passes SafeBuy Layer 1 (< 950)")

	-- Partial commodity sweep with maxUnits = 15 (10 @ 800 + 5 @ 900 = 12500)
	local sweepPartial = FlipRadar.BuildSweepOffer(evalC, { id = 2589 }, 15)
	AssertTrue(sweepPartial ~= nil, "partial sweep offer created")
	AssertEq(sweepPartial.qty, 15, "partial sweep caps at 15 units")
	AssertEq(sweepPartial.price, 900, "partial sweep maxUnitPrice is second level (900)")
	AssertEq(sweepPartial.maxTotalCost, 12500, "partial sweep exact cost (10*800 + 5*900 = 12500)")
	AssertEq(sweepPartial.id, "flip:2589:15", "partial sweep id encodes taken qty")

	-- Non-commodity offers: returns cheapest auction
	local itemOffers = {
		{ id = 101, auctionID = 9001, itemID = 2589, isCommodity = false, qty = 1, price = 810 },
		{ id = 102, auctionID = 9002, itemID = 2589, isCommodity = false, qty = 1, price = 890 },
		{ id = 103, auctionID = 9003, itemID = 2589, isCommodity = false, qty = 1, price = 1000 },
	}
	local evalI = FlipRadar.Evaluate(radar, itemOffers)
	local sweepI = FlipRadar.BuildSweepOffer(evalI, { id = 2589 })
	AssertTrue(sweepI ~= nil, "item sweep offer created")
	AssertEq(sweepI.auctionID, 9001, "non-commodity returns cheapest profitable auction")
	AssertEq(sweepI.isFlipSweep, nil, "non-commodity is not a multi-level sweep")
end)

-- =========================================================================
-- 16. OfferColumns (10 configurable columns + guard >=1 + FormatCell)
-- =========================================================================
Test("OfferColumns: a Buy cell with no value is empty, the Sell cell keeps its dash, and the price cell is compact", function()
	local OC = Agio.MODULES.OfferColumns
	local function VisibleText(text)
		return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end
	local none = {}
	AssertEq(OC.FormatCell("flip", none, ""), "", "a Buy flip cell with no mark is empty")
	AssertEq(OC.FormatCell("total", none, ""), "", "a Buy total cell with no offer is empty")
	AssertEq(OC.FormatCell("vendorDiff", none, ""), "", "a Buy vendor cell with no value is empty")
	AssertEq(OC.FormatCell("roiPct", none, ""), "", "a Buy return cell with no value is empty")
	AssertEq(OC.FormatCell("mktPct", { offer = { price = 8000 } }, ""), "", "a % cell with no market value is empty")
	AssertEq(OC.FormatCell("flip", none), "—", "without an empty text the cell keeps the dash (Sell and the config preview)")
	AssertEq(OC.FormatCell("price", { offer = { price = 15025 } }), Agio.Money.FormatCompact(15025), "the price cell uses FormatCompact")
	AssertEq(VisibleText(OC.FormatCell("price", { offer = { price = 15025 } })), "1g 50s", "15025c reads 1g 50s")
	AssertEq(VisibleText(OC.FormatCell("price", { offer = { price = 4005 } })), "40s 5c", "4005c reads 40s 5c")
	AssertEq(VisibleText(OC.FormatCell("price", { offer = { price = 5 } })), "5c", "5c reads 5c")
end)

Test("OfferColumns: 10-column catalog, defaults (5 on / 5 off), >=1 guard and FormatCell", function()
	local OC = Agio.MODULES.OfferColumns
	OC.ResetForTests()

	local cat = OC.GetCatalog()
	AssertEq(#cat, 10, "catalog has 10 columns")
	AssertEq(Agio.Kit.GetGridTextAlign(), "RIGHT", "grid text alignment is hard-coded to the right")
	AssertEq(Agio.Kit.GetGridHeaderAlign(), "CENTER", "grid header alignment is hard-coded to the centre")
	local alignedLayout = OC.ComputeLayout(500, 100)
	AssertTrue(#alignedLayout > 0, "layout has visible columns")
	for i = 1, #alignedLayout do
		AssertEq(alignedLayout[i].align, Agio.Kit.GetGridTextAlign(), "column " .. alignedLayout[i].key .. " uses the core grid alignment")
	end
	local vis = OC.GetVisible()
	AssertEq(#vis, 5, "5 columns enabled by default")
	AssertEq(OC.IsEnabled("mktPct"), true, "mktPct enabled by default")
	AssertEq(OC.IsEnabled("total"), false, "total disabled by default")

	-- Enable optional columns and test guard against disabling the last remaining column
	AssertEq(OC.Toggle("total"), true, "toggle total on")
	AssertEq(OC.IsEnabled("total"), true, "total is now enabled")
	for i = 1, #cat do
		if cat[i].key ~= "price" then
			OC.SetEnabled(cat[i].key, false)
		end
	end
	AssertEq(#OC.GetVisible(), 1, "down to 1 active column")
	AssertEq(OC.SetEnabled("price", false), false, "cannot disable last remaining column")
	AssertEq(OC.IsEnabled("price"), true, "price remains enabled")
	OC.ResetForTests()

	-- FormatCell across all 10 columns
	local ctx = {
		offer = { id = 1, price = 8000, qty = 5, ownerCount = 3, isMine = true },
		marketPrice = 10000,
		histPrice = 9000,
		vendorSell = 9500,
		cumQty = 15,
		flipMark = { role = "profit", unitProfit = 1500 },
		targetPrice = 10000,
	}
	AssertTrue(OC.FormatCell("mktPct", ctx):find("80%", 1, true) ~= nil, "mktPct 80%")
	AssertTrue(OC.FormatCell("owners", ctx):find("3 v.", 1, true) ~= nil and OC.FormatCell("owners", ctx):find("Tuya", 1, true) ~= nil, "owners + Tuya")
	AssertEq(OC.FormatCell("qty", ctx), "5", "qty")
	AssertTrue(OC.FormatCell("price", ctx):find("80", 1, true) ~= nil, "price formatted")
	AssertTrue(OC.FormatCell("flip", ctx):find("+", 1, true) ~= nil, "flip profit formatted")
	AssertTrue((OC.FormatCell("total", ctx):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")):find("4g", 1, true) ~= nil, "total 8000*5 = 4g")
	AssertEq(OC.FormatCell("cumQty", ctx), "15", "cumQty")
	AssertTrue(OC.FormatCell("vendorDiff", ctx):find("|cff0CD29D+", 1, true) ~= nil, "vendorDiff positive green (9500-8000)")
	AssertTrue(OC.FormatCell("roiPct", ctx):find("+19%", 1, true) ~= nil, "roiPct (9500-8000)/8000 = +19%")
	AssertTrue(OC.FormatCell("histPct", ctx):find("89%", 1, true) ~= nil, "histPct 8000/9000 = 89%")

	-- Negative vendorDiff
	local ctxNeg = { offer = { price = 12000, qty = 1 }, vendorSell = 5000 }
	AssertTrue(OC.FormatCell("vendorDiff", ctxNeg):find("|cff888888-", 1, true) ~= nil, "vendorDiff negative grey")

	-- ResetDefaults restores 5 default columns and buyNavSplitRatio = 0.40
	OC.SetEnabled("total", true)
	OC.SetEnabled("mktPct", false)
	OC.SetBuySplitRatio(0.65)
	local layoutResetFired = false
	Agio.Events.On("AH_LAYOUT_RESET", function() layoutResetFired = true end)
	OC.ResetDefaults()
	AssertEq(#OC.GetVisible(), 5, "ResetDefaults restores 5 default columns")
	AssertEq(OC.IsEnabled("mktPct"), true, "mktPct restored to true")
	AssertEq(OC.IsEnabled("total"), false, "total restored to false")
	AssertEq(OC.GetBuySplitRatio(), 0.40, "buy split ratio restored to 0.40")
	AssertEq(layoutResetFired, true, "AH_LAYOUT_RESET emitted")
end)

-- =========================================================================
-- 17. Vendor prices (client item data, merchant records, PriceEngine)
-- =========================================================================
Test("Vendor prices: the NPC sell price is the client's item data, the NPC buy price is what a merchant showed", function()
	local PE = Agio.PriceEngine
	_G.AgioHistoryStore = nil
	Agio.History365.ResetLRU()
	local today = 20750
	Agio.History365.RecordSnapshot("i:7777", 5000, 6000, 5500, today)

	StubVendorPrices({ [7777] = { sell = 3769 } })
	local vp = PE.GetVendorInfo("i:7777")
	AssertEq(vp.sell, 3769, "sell from the client's item data")
	AssertEq(vp.buy, 0, "no merchant showed it: no NPC buy price")
	AssertEq(PE.GetPrice("i:7777", today).vendorBuy, nil, "PriceEngine exposes no vendorBuy for it")

	-- Once a merchant window shows an NPC selling it, the buy price counts.
	Agio.VendorItems.Record(7777, 18800, 1, false)
	AssertEq(PE.GetVendorInfo("i:7777").buy, 18800, "buy comes from what the NPC really sells")
	local pe = PE.GetPrice("i:7777", today)
	AssertEq(pe.vendorSell, 3769, "PriceEngine exposes vendorSell")
	AssertEq(pe.vendorBuy, 18800, "PriceEngine exposes vendorBuy")
end)

-- =========================================================================
-- 18. Agio_Professions CraftProfit (NPC vs AH reagent cost, -5% cut)
-- =========================================================================
Test("CraftProfit: evaluates recipe with NPC vendor cost < AH, -5% cut and FormatProfit", function()
	local CP = Agio.MODULES.CraftProfit
	local H = Agio.History365
	local Bridge = Agio.MarketProvider
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Bridge.ResetForTests()

	local today = H.TodayKey()
	-- Output item i:9001 sells for 10000c (net after -5% = 9500c)
	H.RecordSnapshot("i:9001", 10000, 10000, 10000, today)
	-- Reagent 1 (i:9010): AH = 3000c, NPC vendorBuy = 500c -> must choose NPC (500c * 2 = 1000c)
	H.RecordSnapshot("i:9010", 3000, 3000, 3000, today)
	Agio.VendorItems.Record(9010, 500, 1, false) -- an NPC really sells this reagent
	-- Reagent 2 (i:9011): AH = 2000c, no vendor -> uses AH (2000c * 2 = 4000c)
	H.RecordSnapshot("i:9011", 2000, 2000, 2000, today)

	local sch = {
		recipeID = 5001,
		name = "Elixir de Prueba",
		outputItemID = 9001,
		outputQty = 1,
		reagents = {
			{ itemID = 9010, itemKey = "i:9010", qty = 2, name = "Vial NPC" },
			{ itemID = 9011, itemKey = "i:9011", qty = 2, name = "Hierba AH" },
		},
	}

	local eval = CP.EvaluateRecipe(5001, sch)
	AssertTrue(eval ~= nil, "eval created")
	AssertEq(eval.complete, true, "all reagents and output priced")
	AssertEq(eval.hasVendorReagent, true, "flags vendor reagent")
	AssertEq(eval.reagents[1].costSource, "vendor", "reagent 1 chose cheaper NPC vendorBuy")
	AssertEq(eval.reagents[1].unitCost, 500, "reagent 1 unitCost == 500")
	AssertEq(eval.reagents[2].costSource, "ah", "reagent 2 uses AH price")
	AssertEq(eval.craftCost, 5000, "craftCost == 2*500 + 2*2000 = 5000")
	AssertEq(eval.netRevenue, 9500, "netRevenue == floor(10000 * 0.95) = 9500")
	AssertEq(eval.profit, 4500, "profit == 9500 - 5000 = 4500")
	AssertTrue(CP.FormatProfit(eval):find("|cff0CD29D+", 1, true) ~= nil, "positive profit green")

	-- Negative profit formatting
	H.RecordSnapshot("i:9002", 4000, 4000, 4000, today) -- net 3800 - 5000 = -1200
	local schLoss = {
		recipeID = 5002,
		name = "Receta Pérdida",
		outputItemID = 9002,
		outputQty = 1,
		reagents = sch.reagents,
	}
	local evalLoss = CP.EvaluateRecipe(5002, schLoss)
	AssertEq(evalLoss.profit, -1200, "loss profit == -1200")
	AssertTrue(CP.FormatProfit(evalLoss):find("|cffFF4D4D-", 1, true) ~= nil, "negative profit red")

	-- Incomplete recipe (missing reagent price) returns empty string
	local schInc = {
		recipeID = 5003,
		name = "Receta Incompleta",
		outputItemID = 9001,
		outputQty = 1,
		reagents = { { itemID = 99999, itemKey = "i:99999", qty = 1, name = "Sin Precio" } },
	}
	local evalInc = CP.EvaluateRecipe(5003, schInc)
	AssertEq(evalInc.complete, false, "incomplete when reagent unpriced")
	AssertEq(CP.FormatProfit(evalInc), "", "incomplete formats as empty string")
end)

Test("CraftProfit: BuildCraftTree recursive sub-recipe optimization and cycle guard", function()
	local CP = Agio.MODULES.CraftProfit
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.Config.Init()

	local today = H.TodayKey()
	-- Output A (9100): AH 1000c (net 950c)
	-- Material B (9101): AH 500c, craftable via Recipe 6002 from Material C (9102) x2 @ 100c = 200c
	H.RecordSnapshot("i:9100", 1000, 1000, 1000, today)
	H.RecordSnapshot("i:9101", 500, 500, 500, today)
	H.RecordSnapshot("i:9102", 100, 100, 100, today)

	local schematics = {
		[6001] = {
			recipeID = 6001,
			name = "Receta A",
			outputItemID = 9100,
			outputQty = 1,
			reagents = { { itemID = 9101, itemKey = "i:9101", qty = 1, name = "Material B" } },
		},
		[6002] = {
			recipeID = 6002,
			name = "Receta B",
			outputItemID = 9101,
			outputQty = 1,
			reagents = { { itemID = 9102, itemKey = "i:9102", qty = 2, name = "Material C" } },
		},
	}
	local byOutput = { [9100] = 6001, [9101] = 6002 }

	local tree = CP.BuildCraftTree(6001, {
		getSchematic = function(id) return schematics[id] end,
		findRecipeByOutput = function(itemID) return byOutput[itemID] end,
	})
	AssertTrue(tree ~= nil, "craft tree built")
	AssertEq(tree.complete, true, "craft tree complete")
	AssertEq(tree.hasCraftableChild, true, "detects craftable child")
	AssertEq(tree.reagents[1].bestSource, "craft", "chooses craft (200c) over AH (500c)")
	AssertEq(tree.reagents[1].unitCost, 200, "material B optimal unitCost == 200")
	AssertTrue(type(tree.reagents[1].children) == "table" and #tree.reagents[1].children == 1, "material B has child C")
	AssertEq(tree.reagents[1].children[1].itemID, 9102, "child reagent is Material C")
	AssertEq(tree.craftCost, 200, "total craftCost == 200")
	AssertEq(tree.netRevenue, 950, "netRevenue == 950")
	AssertEq(tree.profit, 750, "profit == 950 - 200 = 750")

	local lines = CP.FormatTreeLines(tree, 6)
	AssertEq(#lines, 2, "FormatTreeLines produces 2 indented lines")
	AssertTrue(lines[1]:find("Material B", 1, true) ~= nil, "line 1 shows Material B")
	AssertTrue(lines[2]:find("   |- Material C", 1, true) ~= nil, "line 2 indented for Material C")

	-- Cycle guard: A -> B -> A must terminate cleanly without infinite recursion
	local cycSchematics = {
		[7001] = {
			recipeID = 7001,
			name = "Ciclo A",
			outputItemID = 9100,
			outputQty = 1,
			reagents = { { itemID = 9101, itemKey = "i:9101", qty = 1, name = "Mat B" } },
		},
		[7002] = {
			recipeID = 7002,
			name = "Ciclo B",
			outputItemID = 9101,
			outputQty = 1,
			reagents = { { itemID = 9100, itemKey = "i:9100", qty = 1, name = "Mat A" } },
		},
	}
	local cycByOutput = { [9100] = 7001, [9101] = 7002 }
	local cycTree = CP.BuildCraftTree(7001, {
		getSchematic = function(id) return cycSchematics[id] end,
		findRecipeByOutput = function(itemID) return cycByOutput[itemID] end,
	})
	AssertTrue(cycTree ~= nil, "cyclic craft tree terminates safely")
	AssertEq(cycTree.craftCost, 500, "cyclic node falls back to AH price 500c")
end)

-- =========================================================================
-- 19. Accounting (RecordBuy/Sale/Post/Cancel, GetSummary, GetFeed, GoldSeries)
-- =========================================================================
Test("Accounting: weighted avgCost, summary, filtered feed and gold series", function()
	local A = Agio.Accounting
	A.ResetForTests()

	local t0 = 1795300000
	local d0 = math.floor(t0 / 86400)

	-- Weighted avgCost: 2 @ 1000c + 3 @ 2000c = 8000 / 5 = 1600c
	A.RecordBuy("i:13468", "Black Lotus", 2, 2000, t0 - 3600)
	A.RecordBuy("i:13468", "Black Lotus", 3, 6000, t0 - 1800)
	A.RecordSale("i:13468", "Black Lotus", 4, 12000, t0 - 600) -- 3000c/u
	A.RecordPost("i:13468", "Black Lotus", 1, 3200, 150, t0 - 300)
	A.RecordCancel("i:13468", "Black Lotus", 1, 3200, t0 - 100)

	local stats = A.GetItemStats("i:13468")
	AssertTrue(stats ~= nil, "item stats recorded")
	AssertEq(stats.boughtQty, 5, "boughtQty == 5")
	AssertEq(stats.boughtTotal, 8000, "boughtTotal == 8000")
	AssertEq(stats.avgCost, 1600, "weighted avgCost == 1600")
	AssertEq(stats.soldQty, 4, "soldQty == 4")

	-- Gold snapshots across 2 chars & 2 days
	A.RecordGoldSnapshot("Main-Realm", 500000, (d0 - 1) * 86400 + 100)
	A.RecordGoldSnapshot("Alt-Realm",  200000, (d0 - 1) * 86400 + 200)
	A.RecordGoldSnapshot("Main-Realm", 550000, t0)

	local win = Agio.AccountingWindow.Build(A.Store(), { period = "7D", char = "all", nowSec = t0 })
	local function Pick(field, value)
		local out = {}
		for i = 1, #win.rows do
			if win.rows[i][field] == value then
				out[#out + 1] = win.rows[i]
			end
		end
		return out
	end
	AssertEq(win.totals.sales, 12000, "salesTotal == 12000")
	AssertEq(win.totals.purchases, 8000, "buysTotal == 8000")
	AssertEq(win.totals.nSales, 1, "salesCount == 1")
	AssertEq(win.totals.nPurchases, 2, "buysCount == 2")
	-- The account gold (the old summary's accountGold, 550000 + 200000) is the last point of the gold series, asserted below.

	local salesFeed = Pick("cat", "sale")
	AssertEq(#salesFeed, 1, "filtered sales feed has 1 entry")
	AssertEq(salesFeed[1].kind, "sale", "sale kind")
	local canFeed = Pick("kind", "cancel")
	AssertEq(#canFeed, 1, "filtered cancel feed has 1 entry")
	AssertEq(canFeed[1].kind, "cancel", "cancel kind")
	AssertEq(#win.rows, 5, "all feed has 5 entries newest first")
	AssertEq(win.rows[1].kind, "cancel", "newest entry first")

	local series = A.GetGoldSeries("7D", d0)
	AssertEq(#series, 7, "the seven days of the window")
	-- The curve is current gold (750k) minus the ledger cash movements after the day: today's buys/sale/deposits net +3700.
	AssertEq(series[6].account, 746300, "day-1 account gold from current gold minus today's movements")
	AssertEq(series[7].account, 750000, "today account gold")
end)

Test("Accounting: ClassifyAndRecordMoneyDelta (repair, NPC buy/sell, taxi, quest, anti-dupe, income/expense)", function()
	local A = Agio.Accounting
	A.ResetForTests()

	local t0 = 1795300000
	-- AH buy followed by same PLAYER_MONEY delta within 1.5s -> must NOT duplicate
	A.RecordBuy("i:3371", "Crystal Vial", 10, 5000, t0)
	local dupeKind, dupeReason = A.ClassifyAndRecordMoneyDelta(-5000, { inMerchant = false }, t0 + 0.8)
	AssertEq(dupeKind, nil, "duplicate AH buy delta ignored")
	AssertEq(dupeReason, "duplicate", "duplicate reason returned")

	-- Repair at merchant
	local kRepair = A.ClassifyAndRecordMoneyDelta(-1200, { inMerchant = true, pendingRepairAt = t0 + 2 }, t0 + 3)
	AssertEq(kRepair, "repair", "classified as repair")

	-- NPC vendor buy updates item avgCost (already had 10 @ 500c = 5000c, now +10 @ 300c = 3000c -> 8000/20 = 400c)
	local kVBuy = A.ClassifyAndRecordMoneyDelta(-3000, {
		inMerchant = true,
		pendingVendorBuy = { itemKey = "i:3371", name = "Crystal Vial", qty = 10, at = t0 + 5 },
	}, t0 + 6)
	AssertEq(kVBuy, "vendor_buy", "classified as vendor_buy")
	local st = A.GetItemStats("i:3371")
	AssertEq(st.boughtQty, 20, "vendor_buy merged boughtQty == 20")
	AssertEq(st.avgCost, 400, "vendor_buy updated weighted avgCost == 400")

	-- NPC vendor sale
	local kVSale = A.ClassifyAndRecordMoneyDelta(2500, { inMerchant = true }, t0 + 10)
	AssertEq(kVSale, "vendor_sale", "classified as vendor_sale")

	-- Taxi flight
	local kTaxi = A.ClassifyAndRecordMoneyDelta(-450, { inTaxi = true }, t0 + 15)
	AssertEq(kTaxi, "taxi", "classified as taxi")

	-- Quest reward
	local kQuest = A.ClassifyAndRecordMoneyDelta(18000, { pendingQuestAt = t0 + 19 }, t0 + 20)
	AssertEq(kQuest, "quest", "classified as quest")

	-- Reconciliation in the window (Agio.AccountingWindow): sales are the income, the quest reward is other and stays out
	-- of the net. Income: 2500 (vendor_sale). Purchases: 5000 (buy) + 3000 (vendor_buy) = 8000. Expenses: 1200 (repair)
	-- + 450 (taxi) = 1650. Net: 2500 - 8000 - 1650 = -7150.
	local win = Agio.AccountingWindow.Build(A.Store(), { period = "7D", char = "all", nowSec = t0 + 30 })
	local function Pick(field, value)
		local out = {}
		for i = 1, #win.rows do
			if win.rows[i][field] == value then
				out[#out + 1] = win.rows[i]
			end
		end
		return out
	end
	local function Sum(kind)
		local s = 0
		for i = 1, #win.rows do
			if win.rows[i].kind == kind then
				s = s + win.rows[i].amount
			end
		end
		return s
	end
	AssertEq(win.totals.sales, 2500, "totalIncome == 2500 (the sales; the 18000 quest reward is other)")
	AssertEq(win.totals.purchases, 8000, "purchases == 8000 (buy 5000 + vendor_buy 3000)")
	AssertEq(win.totals.expenses, 1650, "totalExpense == 1650 (repair 1200 + taxi 450)")
	AssertEq(win.totals.net, -7150, "netCashflow == sales - purchases - expenses")
	AssertEq(Sum("repair"), 1200, "repairTotal == 1200")
	AssertEq(Sum("vendor_buy"), 3000, "vendorBuyTotal == 3000")
	AssertEq(Sum("vendor_sale"), 2500, "vendorSaleTotal == 2500")

	-- Feed filters "income" and "expense"
	local incFeed = Pick("cat", "sale")
	AssertEq(#incFeed, 1, "income filter returns 1 entry (the vendor sale; the quest reward is other)")
	local expFeed = Pick("cat", "fee")
	AssertEq(#expFeed, 2, "expense filter returns 2 entries (repair, taxi; purchases are their own category)")
end)

Test("Accounting: WoW Forever ruleset realm normalization prevents duplicate gold entries", function()
	local A = Agio.Accounting
	A.ResetForTests()

	local prevUnitName = _G.UnitName
	local prevGetRealm = _G.GetRealmName
	local prevGetMoney = _G.GetMoney

	local currentRealm = "TESTREALM EU5 Realm 7 PvE"
	local currentMoney = 150000
	_G.UnitName = function() return "Alice" end
	_G.GetRealmName = function() return currentRealm end
	_G.GetMoney = function() return currentMoney end

	local ok, err = pcall(function()
		local t0 = 1795300000
		local key1 = A.GetCharKey()
		AssertEq(key1, "Alice-pve", "Realm 7 PvE normalizes to Alice-pve")
		A.RecordGoldSnapshot(nil, 150000, t0)

		currentRealm = "TESTREALM EU5 Realm 8 PvE"
		currentMoney = 170000
		local key2 = A.GetCharKey()
		AssertEq(key2, "Alice-pve", "Realm 8 PvE normalizes to the same Alice-pve key")
		A.RecordGoldSnapshot(nil, 170000, t0 + 60)

		local charCount = 0
		for _ in pairs(Agio.db.accounting.goldByChar) do
			charCount = charCount + 1
		end
		AssertEq(charCount, 1, "only 1 entry in goldByChar for same character across shards")
		local series = A.GetGoldSeries("7D", Agio.LocalTime.DayOf(t0 + 120), t0 + 120)
		AssertEq(series[#series].account, 170000, "account gold of today is not doubled (170000, not 320000)")
	end)

	_G.UnitName = prevUnitName
	_G.GetRealmName = prevGetRealm
	_G.GetMoney = prevGetMoney
	if not ok then
		error(err)
	end
end)

Test("Accounting: the account gold uses live GetMoney for current char and filters by realm/ruleset", function()
	local A = Agio.Accounting
	A.ResetForTests()

	local prevUnitName = _G.UnitName
	local prevGetRealm = _G.GetRealmName
	local prevGetMoney = _G.GetMoney

	_G.UnitName = function() return "Alice" end
	_G.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
	_G.GetMoney = function() return 120000 end

	local ok, err = pcall(function()
		local t0 = 1795300000
		-- Stale non-zero cached value for current char (250000 vs live 120000)
		A.RecordGoldSnapshot("Alice-TESTREALM EU5 Realm 7 PvE", 250000, t0 - 300)
		-- Same ruleset alt (included)
		A.RecordGoldSnapshot("BankAlt-TESTREALM EU5 Realm 2 PvE", 80000, t0 - 200)
		-- Different ruleset / realm char (excluded)
		A.RecordGoldSnapshot("PvpChar-TESTREALM EU5 Realm 1 PvP", 500000, t0 - 100)
		A.RecordGoldSnapshot("OtherChar-Dreamscythe", 900000, t0 - 100)

		-- The login and money hooks store the live GetMoney of the current character; the same call stores 120000 here.
		A.RecordGoldSnapshot(nil, _G.GetMoney(), t0)
		local series = A.GetGoldSeries("7D", Agio.LocalTime.DayOf(t0), t0)
		AssertEq(series[#series].account, 200000, "account gold of today == 120000 live + 80000 same-ruleset alt, excluding PvP/other realms")
		-- OPEN QUESTION: the old summary replaced the stale cached current-character value (250000 stored) with the live
		-- GetMoney at read time. The window and the gold series read the stored snapshots only; the live value reaches
		-- them when the hooks store it. Does the owner still want a read-time override?

	end)

	_G.UnitName = prevUnitName
	_G.GetRealmName = prevGetRealm
	_G.GetMoney = prevGetMoney
	if not ok then
		error(err)
	end
end)

-- =========================================================================
-- 20. ItemTooltip.BuildLinesForTests (PriceEngine + Accounting + History365)
-- =========================================================================
Test("ItemTooltip: BuildLinesForTests builds lines from PriceEngine, Accounting and History365", function()
	local TT = Agio.MODULES.ItemTooltip
	local H = Agio.History365
	local A = Agio.Accounting
	local Bridge = Agio.MarketProvider
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Bridge.ResetForTests()
	A.ResetForTests()
	Agio.Config.Init()

	local today = H.TodayKey()
	H.RecordSnapshot("i:8888", 9000, 10000, 9500, today)
	TestPricebook.Set(TestAddonNs, { [8888] = { salesPerDay = 48 } })
	A.RecordBuy("i:8888", "Test Item", 2, 16000) -- avgCost = 8000
	A.RecordSale("i:8888", "Test Item", 1, 11000) -- lastSold = 11000

	local lines = TT.BuildLinesForTests(8888)
	local byLeft = {}
	for i = 1, #lines do
		byLeft[lines[i].left] = lines[i].right
	end
	AssertTrue(byLeft["Precio de mercado"] ~= nil, "Precio de mercado line present")
	AssertTrue(byLeft["Mínimo hoy en subasta"] ~= nil, "Mínimo hoy en subasta line present")
	AssertTrue(byLeft["Demanda"] ~= nil and byLeft["Demanda"]:find("48/d", 1, true) ~= nil, "Demanda line present")
	AssertTrue(byLeft["Costo de compra"] == nil, "the purchase cost line is not in the tooltip")
	AssertTrue(byLeft["Vendido por NPC"] == nil, "Vendido por NPC line removed")
	AssertTrue(byLeft["Último vendido"] == nil, "Último vendido line removed")
	AssertTrue(byLeft["Umbral reventa (-5%)"] == nil, "Umbral reventa (-5%) line removed")

	local dailyStr = Agio.PriceEngine.FormatDemandDaily(Agio.PriceEngine.GetDemand("i:8888"))
	AssertEq(dailyStr, "48/d", "FormatDemandDaily returns daily-only string")
	AssertTrue(dailyStr:find("/h", 1, true) == nil, "FormatDemandDaily omits /h")
end)

Test("ItemTooltip: the demand line is always shown: the dash without a demand and the daily rate with one", function()
	local TT = Agio.MODULES.ItemTooltip
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	H.RecordSnapshot("i:8889", 9000, 10000, 9500, H.TodayKey())
	local function demandLine(id)
		for _, line in ipairs(TT.BuildLinesForTests(id)) do
			if line.left == "Demanda" then
				return line.right
			end
		end
		return "<no line>"
	end
	AssertEq(demandLine(8889), "—", "no provider demand: the demand line is shown with the dash (prototype: no data, no hidden line)")
	TestPricebook.Set(TestAddonNs, { [8889] = { salesPerDay = 0 } })
	AssertEq(demandLine(8889), "—", "a zero demand shows the dash too")
	TestPricebook.Set(TestAddonNs, { [8889] = { salesPerDay = 48 } })
	AssertEq(demandLine(8889), "48/d", "a demand shows the daily rate")
	TestPricebook.Clear(TestAddonNs)
end)

-- =========================================================================
-- 21. History365.GetSeries & PriceEngine.GetPrice accept WoW ItemKey tables
-- =========================================================================
Test("History365 & PriceEngine accept WoW itemKey table { itemID = 2589 }", function()
	local H = Agio.History365
	local PE = Agio.PriceEngine
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.Config.Init()

	local today = H.TodayKey()
	H.RecordSnapshot("i:2589", 1200, 1500, 1400, today - 1)
	H.RecordSnapshot("i:2589", 1100, 1450, 1400, today)

	local wowItemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
	local series = H.GetSeries(wowItemKey, "30D", today)
	AssertEq(#series, 2, "GetSeries resolves WoW itemKey table to 2 points")
	AssertEq(series[2].lowest, 1100, "GetSeries latest lowest matches")

	local price = PE.GetPrice(wowItemKey, today)
	AssertTrue(price ~= nil, "PriceEngine.GetPrice returns table for itemKey table")
	AssertEq(price.lowest, 1100, "PriceEngine.GetPrice lowest == 1100")
	AssertEq(price.typical, 1450, "PriceEngine.GetPrice market == 1450")
end)

-- =========================================================================
-- 22. ItemKey (ToID, Normalize, IsRawKey, GetName)
-- =========================================================================
Test("ItemKey.Same compares item keys by content, so a rebuilt key table is still the same item", function()
	local K = Agio.ItemKey
	AssertEq(K.Same({ itemID = 3857 }, { itemID = 3857 }), true, "two tables with the same id are the same item")
	AssertEq(K.Same({ itemID = 3857 }, { itemID = 3858 }), false, "a different id is another item")
	AssertEq(K.Same({ itemID = 3857, itemLevel = 10 }, { itemID = 3857, itemLevel = 20 }), false, "a different level is another item")
	AssertEq(K.Same({ itemID = 3857, itemSuffix = 0 }, { itemID = 3857 }), true, "a missing suffix counts as 0")
	AssertEq(K.Same(nil, { itemID = 1 }), false, "nil is never the same")
	AssertEq(K.Same({}, {}), false, "keys without an id are never the same")
end)

Test("ItemKey: ToID, Normalize (table/number/link/item string suffix) and GetName fallback", function()
	local IK = Agio.ItemKey
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	IK.ResetForTests()
	Agio.Config.Init()

	AssertEq(IK.ToID({ itemID = 2589 }), 2589, "ToID from WoW itemKey table")
	AssertEq(IK.ToID(765), 765, "ToID from number")
	AssertEq(IK.ToID("765"), 765, "ToID from numeric string")
	AssertEq(IK.ToID("i:765"), 765, "ToID from i:765")
	AssertEq(IK.ToID("i:9783::1:12726"), 9783, "ToID from item string suffixed key")
	AssertEq(IK.ToID("|cffffffff|Hitem:765::::::::60:::::|h[Silverleaf]|h|r"), 765, "ToID from WoW hyperlink")

	AssertEq(IK.Normalize({ itemID = 2589 }), "i:2589", "Normalize table")
	AssertEq(IK.Normalize("i:9783::1:12726"), "i:9783", "Normalize item string suffix")
	AssertEq(IK.Normalize("p:1234"), "p:1234", "Normalize preserves pet key")
	AssertEq(IK.Normalize("name:Custom"), nil, "Normalize returns nil for name:")
	AssertEq(IK.NormalizeAccounting("name:Custom"), "name:Custom", "NormalizeAccounting preserves name:")

	AssertEq(IK.IsRawKey("i:765"), true, "IsRawKey detects i:765")
	AssertEq(IK.IsRawKey("Paño de lino"), false, "IsRawKey allows real name")

	NameItemForTests(765, "Hojaplata")
	AssertEq(IK.GetName("i:765", "i:765"), "Hojaplata", "GetName resolves the client name when the hint is a raw key")
	AssertEq(IK.GetName("i:99999", "i:99999"), "Objeto #99999", "GetName never returns raw i:99999")
	AssertEq(IK.GetName("name:Subasta"), "Subasta", "GetName strips name: prefix")
end)

-- =========================================================================
-- 23. Contracts (EVENTS, MakeItem, MakeOffer, MakePricePoint, MakeLedgerEntry)
-- =========================================================================
Test("Contracts: MakeItem, MakeOffer, MakePricePoint, MakeLedgerEntry and EVENTS", function()
	local C = Agio.Contracts
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.ItemKey.ResetForTests()
	Agio.Config.Init()

	-- Canonical events table
	AssertEq(C.EVENTS.ACCOUNTING_UPDATED, "ACCOUNTING_UPDATED", "EVENTS.ACCOUNTING_UPDATED")
	AssertEq(C.EVENTS.FULL_SCAN_STATE, "FULL_SCAN_STATE", "EVENTS.FULL_SCAN_STATE")
	AssertEq(C.EVENTS.OFFER_COLUMNS_CHANGED, "OFFER_COLUMNS_CHANGED", "EVENTS.OFFER_COLUMNS_CHANGED")
	AssertEq(C.EVENTS.AH_LAYOUT_RESET, "AH_LAYOUT_RESET", "EVENTS.AH_LAYOUT_RESET")
	AssertEq(C.EVENTS.ITEM_INFO_UPDATED, "ITEM_INFO_UPDATED", "EVENTS.ITEM_INFO_UPDATED")
	AssertEq(C.EVENTS.PROFESSION_REAGENTS_SEARCH, "PROFESSION_REAGENTS_SEARCH", "EVENTS.PROFESSION_REAGENTS_SEARCH")
	AssertEq(C.EVENTS.CONFIG_CHANGED, "CONFIG_CHANGED", "EVENTS.CONFIG_CHANGED")
	AssertEq(C.EVENTS.LOG_ADDED, "LOG_ADDED", "EVENTS.LOG_ADDED")

	-- MakeItem: normalizes itemKey, icon == 0 -> 134400, never exposes raw "i:..."
	NameItemForTests(765, "Hojaplata")
	local it1 = C.MakeItem({ itemKey = { itemID = 765 }, name = "i:765", icon = 0, quality = "2", minPrice = 1500, totalQuantity = 40, isCommodity = true })
	AssertEq(it1.id, 765, "MakeItem id from itemKey table")
	AssertEq(it1.key, "i:765", "MakeItem canonical key")
	AssertEq(it1.name, "Hojaplata", "MakeItem resolves name instead of raw i:765")
	AssertEq(it1.icon, 134400, "MakeItem replaces icon == 0 with 134400")
	AssertEq(it1.quality, 2, "MakeItem coerces quality to number")
	AssertEq(it1.isCommodity, true, "MakeItem isCommodity")
	AssertEq(it1.minPrice, 1500, "MakeItem minPrice")
	AssertEq(it1.totalQuantity, 40, "MakeItem totalQuantity")

	local it2 = C.MakeItem({ key = "i:98765::1:12", name = "i:98765", icon = "" })
	AssertEq(it2.id, 98765, "MakeItem strips item string suffix")
	AssertEq(it2.key, "i:98765", "MakeItem canonical key from item string suffix")
	AssertEq(it2.name, "Objeto #98765", "MakeItem never returns raw i:98765")
	AssertEq(it2.icon, 134400, "MakeItem replaces empty icon with 134400")
	AssertEq(it2.itemKey.itemID, 98765, "MakeItem synthesizes itemKey table")

	local it3 = C.MakeItem({ itemKey = { itemID = 990300, itemSuffix = 7 }, key = "i:990300:7", name = "Anillo de cuarzo", icon = 1 })
	AssertEq(it3.key, "i:990300:7", "MakeItem keeps the random-enchant suffix")
	AssertEq(it3.id, 990300, "MakeItem still exposes the base item id")
	AssertTrue(it3.key ~= C.MakeItem({ itemKey = { itemID = 990300, itemSuffix = 8 }, key = "i:990300:8" }).key,
		"two suffix variants are different item keys")

	-- MakeOffer: clamps price >= 0, qty >= 1, normalizes key/itemID and flags
	local off = C.MakeOffer({
		id = 10,
		auctionID = 555,
		itemKey = { itemID = 2589 },
		price = 1234.9,
		qty = 0,
		ownerCount = 3,
		isMine = true,
		mineQty = 2,
		isCommodity = true,
		isFlipSweep = true,
		maxTotalCost = 9000,
	})
	AssertEq(off.itemID, 2589, "MakeOffer itemID")
	AssertEq(off.key, "i:2589", "MakeOffer key")
	AssertEq(off.price, 1234, "MakeOffer floors price")
	AssertEq(off.qty, 1, "MakeOffer clamps qty >= 1")
	AssertEq(off.ownerCount, 3, "MakeOffer ownerCount")
	AssertEq(off.isMine, true, "MakeOffer isMine")
	AssertEq(off.mineQty, 2, "MakeOffer mineQty")
	AssertEq(off.isCommodity, true, "MakeOffer isCommodity")
	AssertEq(off.auctionID, 555, "MakeOffer auctionID")
	AssertEq(off.isFlipSweep, true, "MakeOffer isFlipSweep")
	AssertEq(off.maxTotalCost, 9000, "MakeOffer maxTotalCost")

	local offNeg = C.MakeOffer({ itemID = 2589, price = -50, qty = -3 })
	AssertEq(offNeg.price, 0, "MakeOffer clamps negative price to 0")
	AssertEq(offNeg.qty, 1, "MakeOffer clamps negative qty to 1")
	AssertEq(offNeg.isMine, false, "MakeOffer defaults isMine false")

	-- MakePricePoint: price mode
	local pp = C.MakePricePoint({ day = 20750, label = "Hoy", lowest = "1500", typical = 1800, longTerm = "invalid" })
	AssertEq(pp.day, 20750, "MakePricePoint day")
	AssertEq(pp.label, "Hoy", "MakePricePoint label")
	AssertEq(pp.lowest, 1500, "MakePricePoint lowest coerced")
	AssertEq(pp.typical, 1800, "MakePricePoint market")
	AssertEq(pp.longTerm, nil, "MakePricePoint invalid number -> nil")

	-- MakeLedgerEntry: normalizes itemKey, resolves name, computes day/total
	local ts = 1795300000
	local le1 = C.MakeLedgerEntry({
		itemKey = "i:765::1:12",
		name = "i:765",
		qty = 3,
		unitPrice = 400,
		deposit = 50,
		kind = "post",
		ts = ts,
		char = "Main-Realm",
	})
	AssertEq(le1.itemKey, "i:765", "MakeLedgerEntry normalizes itemKey")
	AssertEq(le1.name, "Hojaplata", "MakeLedgerEntry resolves name via ItemKey.GetName")
	AssertEq(le1.qty, 3, "MakeLedgerEntry qty")
	AssertEq(le1.unitPrice, 400, "MakeLedgerEntry unitPrice")
	AssertEq(le1.total, 1200, "MakeLedgerEntry computes total = unitPrice * qty")
	AssertEq(le1.deposit, 50, "MakeLedgerEntry deposit")
	AssertEq(le1.day, math.floor(ts / 86400), "MakeLedgerEntry derives day from ts")
	AssertEq(le1.kind, "post", "MakeLedgerEntry kind")
	AssertEq(le1.char, "Main-Realm", "MakeLedgerEntry char")

	local le2 = C.MakeLedgerEntry({ itemKey = "name:Subasta Especial", kind = "sale", qty = 1, total = 5000, ts = ts })
	AssertEq(le2.itemKey, "name:Subasta Especial", "MakeLedgerEntry preserves name: key")
	AssertEq(le2.name, "Subasta Especial", "MakeLedgerEntry strips name: for display name")
end)

-- =========================================================================
-- 24. Accounting: AH mail sale (with deposit), outbid refund, SendMail & itemKey resolution
-- =========================================================================
Test("Accounting: AH mail deposit reconciliation, outbid ah_refund, itemKey reverse lookup & mail_sent", function()
	local A = Agio.Accounting
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.Config.Init()
	A.ResetForTests()

	-- Item names resolve through the core item catalog (the history stores no names).
	local prevFindByName = Agio.ItemCatalog.FindByName
	Agio.ItemCatalog.FindByName = function(name)
		if name == "Black Lotus" then
			return 13468
		end
		return prevFindByName and prevFindByName(name) or nil
	end

	-- Stub WoW mail globals for CaptureInboxTake & CaptureSendMail
	local prevHeader = _G.GetInboxHeaderInfo
	local prevInvoice = _G.GetInboxInvoiceInfo
	local prevLink = _G.GetInboxItemLink
	local prevSendMoney = _G.GetSendMailMoney

	local mockMails = {
		-- Sale: bid 100000, deposit 500, consignment 5000 -> mailMoney = 95500, netSale = 95000
		[1] = {
			header = { nil, nil, "Casa de Subastas", string.format(_G.AUCTION_SOLD_MAIL_SUBJECT, "Black Lotus"), 95500, 0, 29.5, 0 },
			invoice = { "seller", "Black Lotus", "Comprador", 100000, 100000, 500, 5000, 0, 0, 0, 1 },
		},
		-- Outbid refund: invoiceType nil, detected by subject/sender
		[2] = {
			header = { nil, nil, "Casa de Subastas", string.format(_G.AUCTION_OUTBID_MAIL_SUBJECT, "Arcanite Bar"), 40000, 0, 29.5, 0 },
			invoice = { nil },
		},
		-- Plain gold mail from alt
		[3] = {
			header = { nil, nil, "MiAlt", "Oro de banco", 25000, 0, 29.0, 0 },
			invoice = { nil },
		},
	}

	_G.GetInboxHeaderInfo = function(i)
		local m = mockMails[i]
		if not m then return nil end
		return unpack(m.header)
	end
	_G.GetInboxInvoiceInfo = function(i)
		local m = mockMails[i]
		if not m then return nil end
		return unpack(m.invoice)
	end
	_G.GetInboxItemLink = function() return nil end
	_G.GetSendMailMoney = function() return 50000 end

	local t0 = 1795400000
	-- 1. Sale with deposit: PLAYER_MONEY receives mailMoney (95500) -> classified as "sale" (NOT mail_gold)
	local cap1 = A.CaptureInboxTake(1, t0)
	AssertTrue(cap1 ~= nil, "sale captured")
	AssertEq(cap1.kind, "sale", "captured kind is sale")
	AssertEq(cap1.itemKey, "i:13468", "resolved itemKey from the item name")
	-- Duplicate immediate capture on same mailIndex & sig must be ignored
	AssertEq(A.CaptureInboxTake(1, t0 + 0.05), nil, "duplicate same-frame capture ignored")

	local k1 = A.ClassifyAndRecordMoneyDelta(95500, { inMail = true }, t0 + 0.2)
	AssertEq(k1, "sale", "PLAYER_MONEY delta == mailMoney (bid+deposit-consignment) classified as sale")
	local function Pick(field, value)
		local rows = Agio.AccountingWindow.Build(A.Store(), { period = "7D", char = "all", nowSec = t0 + 10 }).rows
		local out = {}
		for i = 1, #rows do
			if rows[i][field] == value then
				out[#out + 1] = rows[i]
			end
		end
		return out
	end
	local salesFeed = Pick("cat", "sale")
	AssertEq(#salesFeed, 1, "exactly 1 sale recorded")
	AssertEq(salesFeed[1].total, 100000, "sale total is gross (net bid minus consignment plus the added cut)")
	-- The deposit and the source are not window fields: the ledger entry keeps them.
	local saleEntry = Agio.AccountingLedger.EntriesOfKind(A.Store(), "sale")[1]
	AssertEq(saleEntry.deposit, 500, "sale deposit preserved")
	AssertEq(saleEntry.source, "ah_mail", "sale source tagged ah_mail")
	AssertEq(salesFeed[1].itemKey, "i:13468", "sale itemKey resolved")
	AssertEq(#Pick("kind", "mail_gold"), 0, "no spurious mail_gold recorded for AH sale")

	-- 2. Outbid refund -> ah_refund (not sale, not mail_gold)
	local cap2 = A.CaptureInboxTake(2, t0 + 1)
	AssertTrue(cap2 ~= nil and cap2.kind == "ah_refund", "outbid captured as ah_refund")
	local k2 = A.ClassifyAndRecordMoneyDelta(40000, { inMail = true }, t0 + 1.2)
	AssertEq(k2, "ah_refund", "outbid PLAYER_MONEY classified as ah_refund")
	AssertEq(#Pick("cat", "sale"), 1, "outbid does not inflate sales")
	AssertEq(#Pick("kind", "mail_gold"), 0, "outbid does not record as mail_gold")

	-- 3. Regular mail gold -> mail_gold
	local cap3 = A.CaptureInboxTake(3, t0 + 2)
	AssertTrue(cap3 ~= nil and cap3.kind == "mail_gold", "plain gold captured as mail_gold")
	local k3 = A.ClassifyAndRecordMoneyDelta(25000, { inMail = true }, t0 + 2.2)
	AssertEq(k3, "mail_gold", "plain gold classified as mail_gold")

	-- 4. SendMail with 50000c + 30c postage -> 50000 mail_sent + 30 mail_postage
	A.CaptureSendMail("BancoAlt", "Oro", t0 + 3)
	local k4 = A.ClassifyAndRecordMoneyDelta(-50030, { inMail = true }, t0 + 3.2)
	AssertEq(k4, "mail_sent", "outgoing mail gold classified as mail_sent")
	local sentFeed = Pick("kind", "mail_sent")
	local postFeed = Pick("kind", "mail_postage")
	AssertEq(#sentFeed, 1, "1 mail_sent entry")
	AssertEq(sentFeed[1].amount, 50000, "mail_sent amount == 50000")
	AssertEq(sentFeed[1].total, -50000, "mail_sent is an expense: its total shows minus")
	AssertEq(#postFeed, 1, "1 mail_postage entry")
	AssertEq(postFeed[1].amount, 30, "mail_postage remainder == 30")
	AssertEq(postFeed[1].total, -30, "mail_postage is an expense: its total shows minus")

	Agio.ItemCatalog.FindByName = prevFindByName
	_G.GetInboxHeaderInfo = prevHeader
	_G.GetInboxInvoiceInfo = prevInvoice
	_G.GetInboxItemLink = prevLink
	_G.GetSendMailMoney = prevSendMoney
end)

-- =========================================================================
-- 25. MailFSM: Open All (descending, COD skip, bags-full stop, unique block, end-of-pass notice), take queue & Bulk Send
-- =========================================================================
Test("MailFSM: Open All FSM + Bulk Send batches (<=12, bound/locked exclusion)", function()
	local FSM = Agio.MODULES.MailFSM
	Agio.Config.Init()
	Agio.db.mailAltMemory = nil
	Agio.db.mailAlts = nil

	-- Mock inbox: 3 visible, 55 total (more on the server than the inbox shows: the end of the pass says so, and never refreshes)
	-- #1: COD (must skip), #2: AH sale gold, #3: item mail
	local inbox = {
		{ sender = "Vendedor", subject = "COD", money = 0, cod = 5000, daysLeft = 29, hasItem = 1, inv = nil },
		{ sender = "Casa de Subastas", subject = string.format(_G.AUCTION_SOLD_MAIL_SUBJECT, "Cobre"), money = 12000, cod = 0, daysLeft = 29, hasItem = 0, inv = "seller" },
		{ sender = "Alt", subject = "Materiales", money = 0, cod = 0, daysLeft = 29, hasItem = 1, inv = nil },
	}
	local totalItems = 55
	local freeBagSlots = 0 -- start full: the bags-full stop on mail #3
	local takenOrder = {}
	local checkInboxCalls = 0
	local toasts = {}
	local sentCalls = {}
	local pendingTimers = {}
	local fakeTime = 1000

	FSM._api = {
		GetInboxNumItems = function() return #inbox, totalItems end,
		GetInboxHeaderInfo = function(i)
			local m = inbox[i]
			if not m then return nil end
			return nil, nil, m.sender, m.subject, m.money, m.cod, m.daysLeft, m.hasItem
		end,
		GetInboxInvoiceInfo = function(i)
			local m = inbox[i]
			return m and m.inv or nil
		end,
		TakeInboxMoney = function(i)
			takenOrder[#takenOrder + 1] = "money:" .. tostring(i)
			table.remove(inbox, i)
			totalItems = totalItems - 1
		end,
		AutoLootMailItem = function(i)
			takenOrder[#takenOrder + 1] = "item:" .. tostring(i)
			table.remove(inbox, i)
			totalItems = totalItems - 1
		end,
		CheckInbox = function()
			checkInboxCalls = checkInboxCalls + 1
		end,
		ClearSendMail = function() end,
		PickupContainerItem = function() end,
		ClickSendMailItemButton = function() end,
		SendMail = function(dest, subject)
			sentCalls[#sentCalls + 1] = { dest = dest, subject = subject }
		end,
		GetContainerNumSlots = function(bag) return (bag == 0) and 16 or 0 end,
		GetContainerNumFreeSlots = function(bag) return (bag == 0) and freeBagSlots or 0, 0 end,
		GetContainerItemInfo = function(bag, slot)
			if bag ~= 0 then return nil end
			if slot <= 14 then
				return { itemID = 2770, stackCount = 20, isLocked = false, isBound = false, quality = 1, name = "Mena de Cobre" }
			elseif slot == 15 then
				return { itemID = 2770, stackCount = 5, isLocked = false, isBound = true, quality = 1, name = "Mena de Cobre" } -- bound: exclude
			elseif slot == 16 then
				return { itemID = 2770, stackCount = 5, isLocked = true, isBound = false, quality = 1, name = "Mena de Cobre" } -- locked: exclude
			end
			return nil
		end,
		GetItemInfo = function() return nil end,
		GetInboxItem = function() return nil end,
		GetInboxItemLink = function() return nil end,
		After = function(delay, fn)
			pendingTimers[#pendingTimers + 1] = { delay = delay, fn = fn }
		end,
		GetTime = function() return fakeTime end,
	}

	-- Start Open All with bags full: the scan reaches #3 (an item mail with no bag room) first. It is skipped with no client
	-- call, and the gold of #2 is taken. The bags-full stop ends the pass right after the gold: one toast, no inbox refresh.
	local states = {}
	FSM.SetCallback(function(st) states[#states + 1] = st.state end)
	FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
	FSM.StartOpenAll("all")
	AssertEq(takenOrder[1], "item:2", "the item mail without room is skipped with no call; the sale mail #2 is taken (AutoLootMailItem takes its gold)")
	AssertEq(FSM.GetState().skipped, 1, "the item mail is skipped")
	AssertEq(#toasts, 0, "no toast while the gold is in flight")
	FSM.OnWoWEvent("MAIL_INBOX_UPDATE") -- the sale mail left the inbox: the pass ends, no timer is needed
	FSM.SetCallback(nil)
	AssertEq(FSM.GetState().state, "IDLE", "Open All ends with the bags-full stop")
	AssertEq(FSM.GetState().reason, "bags_full", "the stop reason is bags_full")
	AssertEq(#takenOrder, 1, "no further client call for the mail that does not fit")
	AssertEq(checkInboxCalls, 0, "no inbox refresh after the stop")
	AssertEq(#toasts, 1, "one toast for the stop")
	AssertEq(toasts[1].source, "open_all", "the stop came from the scan")
	for _, s in ipairs(states) do
		AssertTrue(s ~= "PAUSED_FULL", "the pass never pauses")
	end
	-- The stop is final: a later inbox update does not resume the pass.
	FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	AssertEq(FSM.GetState().state, "IDLE", "a later update does not continue the pass")
	AssertEq(#takenOrder, 1, "still no client call")

	-- The client refills the inbox for the next run: the three mails are back.
	inbox = {
		{ sender = "Vendedor", subject = "COD", money = 0, cod = 5000, daysLeft = 29, hasItem = 1, inv = nil },
		{ sender = "Casa de Subastas", subject = string.format(_G.AUCTION_SOLD_MAIL_SUBJECT, "Cobre"), money = 12000, cod = 0, daysLeft = 29, hasItem = 0, inv = "seller" },
		{ sender = "Alt", subject = "Materiales", money = 0, cod = 0, daysLeft = 29, hasItem = 1, inv = nil },
	}
	totalItems = 55
	takenOrder = {}

	-- Start again with room: the item mail (the last one in the inbox) is looted first, then the gold of #2, then the
	-- pass ends with only the COD mail left, while totalItems > #inbox. The pass does not refresh: it ends IDLE and the
	-- player is told how many mails are left (more_left), and CheckInbox is not called.
	local notices = {}
	FSM.SetOpenAllNoticeCallback(function(info) notices[#notices + 1] = info end)
	freeBagSlots = 4
	FSM.StartOpenAll("all")
	AssertEq(takenOrder[1], "item:3", "with room the item mail is looted first")
	FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	AssertEq(takenOrder[2], "item:2", "then the sale mail, at once, by AutoLootMailItem")
	FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	FSM.SetOpenAllNoticeCallback(nil)
	AssertEq(FSM.GetState().state, "IDLE", "the pass ends when only COD remains: no automatic refresh")
	AssertEq(checkInboxCalls, 0, "the end of the pass never calls CheckInbox")
	AssertEq(#notices, 1, "one end-of-pass notice")
	AssertEq(notices[1].reason, "more_left", "the notice says mails are left on the server")
	AssertEq(notices[1].visible, 1, "the inbox shows the one COD mail left")
	AssertEq(notices[1].total, 53, "the server held 55 mails and two were taken: 53 remain")

	-- Abort on MAIL_CLOSED
	FSM.OnWoWEvent("MAIL_CLOSED")
	AssertEq(FSM.GetState().state, "IDLE", "MAIL_CLOSED stops active FSM")

	-- Bulk Send: 14 valid stacks (slots 1..14), excluding slot 15 (bound) and slot 16 (locked) -> 2 batches (12 + 2)
	local batches, sum = FSM.BuildSendBatches("Cobre")
	AssertEq(#batches, 2, "14 valid stacks split into 2 batches (12 + 2)")
	AssertEq(#batches[1], 12, "batch 1 has 12 stacks")
	AssertEq(#batches[2], 2, "batch 2 has 2 stacks")
	AssertEq(sum.totalCount, 280, "totalCount == 14 * 20")

	pendingTimers = {}
	local okSend = FSM.Send({ dest = "BancoAlt", pattern = "Cobre", subject = "Lote Cobre" })
	AssertEq(okSend, true, "MailFSM.Send started")
	AssertEq(FSM.GetState().state, "WAIT_ACK", "waiting MAIL_SEND_SUCCESS for batch 1")
	AssertEq(#sentCalls, 1, "SendMail called for batch 1")
	FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
	local ts1 = table.remove(pendingTimers)
	ts1.fn()
	AssertEq(#sentCalls, 2, "SendMail called for batch 2")
	FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
	local ts2 = table.remove(pendingTimers)
	ts2.fn()
	AssertEq(FSM.GetState().state, "IDLE", "Bulk Send finishes in IDLE")
	AssertEq(FSM.GetState().reason, "send_done", "Bulk Send reason is send_done")

	FSM.SetBagsFullCallback(nil)
	FSM.ResetAPI()
end)

-- Take items queue and the bags-full stop (MailFSM, validation O1 to O3). A fake client applies the takes it is given,
-- records every call and keeps the timers the FSM arms; the queue itself must never add one.
do
	local FSM = Agio.MODULES.MailFSM
	assert(FSM, "the take queue tests need MailFSM")

	local function QueueMails()
		return {
			{ sender = "Amigo", subject = "Oro y hilo", money = 500, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
			{ sender = "Banco", subject = "Piedras", money = 0, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Piedra", itemID = 1002, count = 3 } } },
			{ sender = "Tienda", subject = "Oro", money = 900, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Vendedor", subject = "Contra", money = 0, cod = 300, daysLeft = 10, hasItem = 0 },
		}
	end

	-- Inbox of plain tables. A take applies at once unless c.silent is set (then the client sends it and never applies it).
	-- A mail that has no gold and no attachments left leaves the inbox.
	local function NewQueueClient(mails, freeSlots)
		local c = { mails = mails, calls = {}, timers = {}, freeSlots = freeSlots or 10, silent = false, now = 1000 }
		local function Leave(i)
			local m = c.mails[i]
			if m and (m.money or 0) == 0 and (m.hasItem or 0) == 0 then
				table.remove(c.mails, i)
			end
		end
		FSM._api = {
			GetInboxNumItems = function() return #c.mails, #c.mails end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, m.daysLeft or 20, m.hasItem or 0
			end,
			GetInboxInvoiceInfo = function(i)
				local m = c.mails[i]
				return m and m.inv or nil
			end,
			GetInboxText = function() return nil end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items and m.items[slot]
				if a then
					return a.name, a.itemID, nil, a.count
				end
				return nil
			end,
			GetInboxItemLink = function() return nil end,
			TakeInboxMoney = function(i)
				c.calls[#c.calls + 1] = "money:" .. i
				if not c.silent then
					c.mails[i].money = 0
					Leave(i)
				end
			end,
			AutoLootMailItem = function(i)
				c.calls[#c.calls + 1] = "item:" .. i
				if not c.silent then
					local m = c.mails[i]
					-- One call takes the gold and the items of the mail together (AutoLootMailItem).
					if m then
						m.money = 0
					end
					if c.oneAtATime and m and m.items then
						-- One attachment per call: the client takes the first slot that still holds an item.
						for slot = 1, 16 do
							if m.items[slot] then
								m.items[slot] = nil
								m.hasItem = m.hasItem - 1
								break
							end
						end
						if m.hasItem <= 0 then
							m.items = nil
						end
					else
						c.mails[i].items = nil
						c.mails[i].hasItem = 0
					end
					Leave(i)
				end
			end,
			CheckInbox = function()
				c.calls[#c.calls + 1] = "check"
			end,
			GetContainerNumSlots = function(bag) return (bag == 0) and 16 or 0 end,
			GetContainerNumFreeSlots = function(bag)
				if bag == 0 then
					return c.freeSlots, 0
				end
				return 0, 0
			end,
			GetContainerItemInfo = function() return nil end,
			GetItemInfo = function() return nil end,
			After = function(delay, fn)
				c.timers[#c.timers + 1] = { delay = delay, fn = fn }
			end,
			GetTime = function() return c.now end,
		}
		return c
	end

	local function Calls(c)
		return table.concat(c.calls, ",")
	end

	local function Key(index)
		return FSM.ReadMail(index).stableKey
	end

	-- Runs every pending timer, the way the client fires them.
	local function RunTimers(c)
		local runs = 0
		while #c.timers > 0 do
			runs = runs + 1
			assert(runs <= 50, "the timers do not settle")
			table.remove(c.timers, 1).fn()
		end
	end

	-- Captures the structured entries of the given events (Agio.Log) while fn runs.
	local function CaptureLogs(events, fn)
		local out = {}
		local savedLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, duration, op)
			if events[evt] then
				out[#out + 1] = { event = evt, level = level, data = data }
			end
			return savedLog(level, mod, evt, msg, data, duration, op)
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then
			error(err, 0)
		end
		return out
	end

	local function Reset()
		FSM.StopByUser()
		FSM.SetCallback(nil)
		FSM.SetBagsFullCallback(nil)
	end

	Test("Take queue: a click starts at once when idle, queues behind a take in flight, refuses duplicates, and advances on the inbox update in FIFO order; only the watchdog is armed", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		local k1, k2 = Key(1), Key(2)
		local ok, why = FSM.QueueTakeItems(1, k1)
		AssertEq(ok, true, "the first click is accepted")
		AssertEq(why, "started", "nothing runs: the take starts at once")
		AssertEq(Calls(c), "item:1", "one AutoLootMailItem takes the gold and the item together")
		AssertEq(#c.timers, 1, "the watchdog of the take is the only timer")
		ok, why = FSM.QueueTakeItems(2, k2)
		AssertEq(why, "queued", "a take in flight queues the next mail")
		AssertEq(Calls(c), "item:1", "the queued mail makes no call")
		AssertEq(FSM.GetState().queued, 2, "two entries: the one in flight and the queued one")
		ok, why = FSM.QueueTakeItems(2, k2)
		AssertEq(why, "duplicate", "a mail already queued is refused")
		ok, why = FSM.QueueTakeItems(1, k1)
		AssertEq(why, "duplicate", "the mail in flight is refused too")
		AssertEq(FSM.GetState().queued, 2, "the queue did not grow")
		-- Partly taken: the gold is gone, the item stays. The head still holds an item, so its take goes out once more.
		c.mails[1].money = 0
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 2, "a partly taken mail stays in flight")
		AssertEq(Calls(c), "item:1,item:1", "the head's take goes out once more, and the next mail still waits")
		-- The client applies the takes from now on. The head's mail leaves the inbox: the next mail starts in the same update.
		c.silent = false
		c.mails[1].items = nil
		c.mails[1].hasItem = 0
		table.remove(c.mails, 1)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), "item:1,item:1,item:1", "the queued mail starts in the same update, on its new index")
		AssertEq(FSM.GetState().queued, 1, "the finished head left the queue")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 0, "the second mail left the inbox: the queue is empty")
		RunTimers(c)
		AssertEq(Calls(c), "item:1,item:1,item:1", "the watchdogs left behind make no call")
		Reset()
	end)

	Test("Take queue: a head with two attachments needs two calls: an update that leaves an item sends the next call, and the update that finds the mail gone finishes it", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Amigo", subject = "Dos", money = 0, cod = 0, daysLeft = 20, hasItem = 2, items = {
				{ name = "Hilo", itemID = 1001, count = 5 }, { name = "Piedra", itemID = 1002, count = 3 } } },
		})
		c.oneAtATime = true
		local ok, why = FSM.QueueTakeItems(1, Key(1))
		AssertEq(why, "started", "the take starts at once")
		AssertEq(Calls(c), "item:1", "one call for the first attachment")
		AssertEq(#c.mails, 1, "the mail still holds one attachment")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), "item:1,item:1", "the update that leaves an attachment sends the second call")
		AssertEq(#c.mails, 0, "the second call empties the mail")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 0, "the update that finds the mail gone finishes the head")
		Reset()
	end)

	Test("Take queue: a take the client applies without any update is judged by the watchdog: the partly taken mail gets its next call, then it is found gone", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Amigo", subject = "Dos", money = 0, cod = 0, daysLeft = 20, hasItem = 2, items = {
				{ name = "Hilo", itemID = 1001, count = 5 }, { name = "Piedra", itemID = 1002, count = 3 } } },
		})
		c.oneAtATime = true
		FSM.QueueTakeItems(1, Key(1))
		AssertEq(Calls(c), "item:1", "the first call goes out, no update follows")
		local logs = CaptureLogs({ ["mail.queue.retry"] = true, ["mail.queue.done"] = true }, function()
			RunTimers(c)
		end)
		AssertEq(Calls(c), "item:1,item:1", "the watchdog finds the mail partly taken and sends the second call")
		AssertEq(#logs, 1, "no retry is needed: one finish is logged")
		AssertEq(logs[1].event, "mail.queue.done", "the finish is logged")
		AssertEq(logs[1].data.reason, "left", "the mail is gone: left")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		Reset()
	end)

	Test("Take queue: a silent head gets no call from the updates that change nothing, one watchdog retry, then it stalls and the next entry starts", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(3, Key(3))
		AssertEq(Calls(c), "item:2", "the head starts with its one attachment")
		local logs = CaptureLogs({ ["mail.queue.stalled"] = true, ["mail.queue.retry"] = true }, function()
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
			AssertEq(Calls(c), "item:2", "updates that change nothing send nothing")
			AssertEq(FSM.GetState().queued, 2, "the silent head waits for its watchdog")
			RunTimers(c)
		end)
		AssertEq(Calls(c), "item:2,item:2,item:3,item:3", "the watchdog retries each silent take once, then the next entry starts")
		AssertEq(FSM.GetState().queued, 0, "both silent takes stalled")
		local stalled = 0
		local retries = 0
		for _, entry in ipairs(logs) do
			if entry.event == "mail.queue.stalled" then
				stalled = stalled + 1
				AssertEq(entry.level, "warn", "a stall is a warning")
				AssertEq(entry.data.reason, "no_update", "the reason is that no update came after the retry")
			else
				retries = retries + 1
			end
		end
		AssertEq(stalled, 2, "two stalls are logged")
		AssertEq(retries, 2, "two retries are logged")
		Reset()
	end)

	Test("Take queue: a silent head is sent again once by the watchdog, then stalled; the queue goes on with the next entry", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(3, Key(3))
		local logs = CaptureLogs({ ["mail.queue.retry"] = true, ["mail.queue.stalled"] = true, ["mail.queue.start"] = true }, function()
			RunTimers(c)
		end)
		AssertEq(Calls(c), "item:2,item:2,item:3,item:3", "the watchdog sends each silent take once more, then the next entry starts")
		AssertEq(FSM.GetState().queued, 0, "both stalled: the queue is empty")
		local stalls, retries, starts = {}, 0, 0
		for _, entry in ipairs(logs) do
			if entry.event == "mail.queue.stalled" then
				stalls[#stalls + 1] = entry
			elseif entry.event == "mail.queue.retry" then
				retries = retries + 1
			elseif entry.event == "mail.queue.start" then
				starts = starts + 1
			end
		end
		AssertEq(#stalls, 2, "two stalls are logged")
		AssertEq(retries, 2, "two retries are logged")
		AssertEq(starts, 1, "the queued mail is logged as started")
		AssertEq(stalls[1].data.reason, "no_update", "the stall after a retry says no update came")
		Reset()
	end)

	Test("Take queue: the inbox summary marks each queued mail; identical mails are marked one entry at a time, starting at the clicked one", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Banco", subject = "Oro", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Banco", subject = "Otro", money = 50, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Banco", subject = "Oro", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
		})
		c.silent = true
		FSM.QueueTakeItems(3, Key(3))
		local sum = FSM.GetSummary()
		AssertEq(sum.items[3].queued, true, "the clicked mail is marked queued")
		AssertEq(sum.items[1].queued, false, "its identical mail above is not marked")
		AssertEq(sum.items[2].queued, false, "a different mail is not marked")
		local ok, why = FSM.QueueTakeItems(1, Key(1))
		AssertEq(why, "queued", "the other identical mail queues too")
		sum = FSM.GetSummary()
		AssertEq(sum.items[1].queued, true, "the second identical mail is marked")
		AssertEq(sum.items[3].queued, true, "the first one stays marked")
		ok, why = FSM.QueueTakeItems(1, Key(1))
		AssertEq(why, "duplicate", "both identical mails are queued: a third click is a duplicate")
		Reset()
	end)

	Test("Take queue: a queued mail that is gone, became COD, changed its days left or changed its gold is skipped with a log and no call", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Amigo", subject = "Hilo", money = 500, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
			{ sender = "Tienda", subject = "Oro B", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Tienda", subject = "Oro C", money = 900, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Tienda", subject = "Oro D", money = 700, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Tienda", subject = "Oro E", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
		})
		c.silent = true
		FSM.QueueTakeItems(1, Key(1))
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(3, Key(3))
		FSM.QueueTakeItems(4, Key(4))
		FSM.QueueTakeItems(5, Key(5))
		-- Before their turn: B leaves the inbox, C becomes COD, D changes its days left, E gets more gold. None of them is the queued
		-- mail any more: an entry follows its mail by its whole identity, so the changed E is skipped too, never taken.
		table.remove(c.mails, 2)
		c.mails[2].cod = 300
		c.mails[3].daysLeft = 19
		c.mails[4].money = 1200
		c.silent = false
		-- The head (A) is finished by the client: its mail leaves the inbox.
		c.mails[1].items = nil
		c.mails[1].hasItem = 0
		c.mails[1].money = 0
		table.remove(c.mails, 1)
		local logs = CaptureLogs({ ["mail.queue.skip"] = true, ["mail.queue.start"] = true }, function()
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		end)
		AssertEq(Calls(c), "item:1", "the four skipped mails cost no call: only the head's own take was sent")
		AssertEq(#logs, 4, "four skips are logged and no start")
		AssertEq(logs[1].event, "mail.queue.skip", "B is skipped first")
		AssertEq(logs[1].data.reason, "gone", "B left the inbox")
		AssertEq(logs[1].level, "warn", "a skip is a warning")
		AssertEq(logs[2].data.reason, "cod", "C became COD")
		AssertEq(logs[3].data.reason, "gone", "D changed its days left, so its key is gone")
		AssertEq(logs[4].event, "mail.queue.skip", "E is skipped")
		AssertEq(logs[4].data.reason, "changed", "E keeps its key, but its gold changed: it is not the queued mail")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(#c.mails, 3, "C, D and E stay in the inbox untouched")
		Reset()
	end)

	Test("Take queue: two mails with the same key: the clicked one is taken and the other stays in the inbox", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Banco", subject = "Oro", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Banco", subject = "Otro", money = 50, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Banco", subject = "Oro", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
		})
		AssertEq(Key(1), Key(3), "the two mails share a stable key")
		local ok, why = FSM.QueueTakeItems(3, Key(3))
		AssertEq(ok, true, "the click is accepted")
		AssertEq(why, "started", "the clicked mail starts")
		AssertEq(Calls(c), "item:3", "the take is on the clicked index, not on the first mail with the same key")
		AssertEq(#c.mails, 2, "one mail left: the other one stays")
		AssertEq(c.mails[1].money, 100, "the other mail keeps its gold")
		Reset()
	end)

	Test("Take queue: when Open All ends, a queued take starts on the FSM's transition to idle, in the update that ends the pass", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0, inv = "seller" },
			{ sender = "Amigo", subject = "Hilo", money = 0, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		})
		local keyItems = Key(2)
		FSM.StartOpenAll("gold")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "Open All takes the gold of #1")
		-- The gold mail left the inbox, so the items mail is now at index 1.
		local ok, why = FSM.QueueTakeItems(1, keyItems)
		AssertEq(why, "queued", "the items mail queues while Open All runs")
		AssertEq(Calls(c), "money:1", "no call for the queued mail")
		-- The gold left the inbox. The gold mode has nothing else to take, so the pass ends in this update, and the queue starts.
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().state, "IDLE", "Open All ends at once")
		AssertEq(Calls(c), "money:1,item:1", "the queued take starts on the transition to idle, in the same update")
		AssertEq(FSM.GetState().queued, 1, "in flight until its inbox update")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 0, "the update finishes it")
		Reset()
	end)

	Test("Take queue: Open All, delete and the right click are refused busy while the queue holds entries, with no client call", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(1, Key(1))
		AssertEq(FSM.GetState().queued, 2, "two entries")
		local before = Calls(c)
		local ok, why = FSM.StartOpenAll("all")
		AssertEq(ok, false, "Open All is refused")
		AssertEq(why, "busy", "the reason is busy")
		ok, why = FSM.ReadDelete(4, Key(4))
		AssertEq(why, "busy", "reader delete is busy")
		ok, why = FSM.ReadTakeItem(2, 1, Key(2))
		AssertEq(why, "busy", "the right click on an attachment is busy")
		AssertEq(Calls(c), before, "no client call")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM did not start")
		Reset()
	end)

	Test("Take queue: every mail.queue log carries a fingerprint tag and no sender, subject or item name", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		local logs = CaptureLogs({
			["mail.queue.add"] = true, ["mail.queue.start"] = true, ["mail.queue.done"] = true,
			["mail.queue.skip"] = true, ["mail.queue.cleared"] = true,
		}, function()
			FSM.QueueTakeItems(2, Key(2))
			FSM.QueueTakeItems(3, Key(3))
			-- The head's mail leaves the inbox: done, then the queued gold mail (now at index 2) starts; then Stop.
			c.silent = false
			table.remove(c.mails, 2)
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
			FSM.StopByUser()
		end)
		local events = {}
		for _, entry in ipairs(logs) do
			events[entry.event] = (events[entry.event] or 0) + 1
		end
		AssertEq(events["mail.queue.add"], 1, "the queued click is logged")
		AssertEq(events["mail.queue.done"], 1, "the finished head is logged")
		AssertEq(events["mail.queue.start"], 1, "the next entry start is logged")
		AssertEq(events["mail.queue.cleared"], 1, "the Stop clear is logged")
		AssertTrue(#logs >= 3, "the queue logged its steps")
		local names = { "Amigo", "Banco", "Tienda", "Vendedor", "Hilo", "Piedra", "Oro", "Contra" }
		local tagged = 0
		for _, entry in ipairs(logs) do
			local data = entry.data or {}
			if data.fingerprint ~= nil then
				tagged = tagged + 1
				AssertTrue(type(data.fingerprint) == "string" and data.fingerprint:match("^%x%x%x%x%x%x%x%x$") ~= nil, "a fingerprint tag in " .. entry.event)
			end
			for k, v in pairs(data) do
				if type(v) == "string" then
					for _, word in ipairs(names) do
						AssertTrue(not v:find(word, 1, true), "no name in " .. entry.event .. "." .. k)
					end
				end
			end
		end
		AssertTrue(tagged >= 3, "the entries carry the tag")
		Reset()
	end)

	Test("Take queue: Stop and the mailbox close empty the queue first; another Stop reason keeps it; nothing starts afterwards", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(3, Key(3))
		local cleared = CaptureLogs({ ["mail.queue.cleared"] = true }, function()
			FSM.StopByUser()
		end)
		AssertEq(#cleared, 1, "one cleared entry")
		AssertEq(cleared[1].data.reason, "user_stop", "the reason is user_stop")
		AssertEq(cleared[1].data.count, 2, "two entries were removed")
		AssertEq(cleared[1].data.inFlight, true, "the head was in flight")
		local before = Calls(c)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), before, "a later update starts nothing")
		-- Other stop reasons keep the queue (the head stays in flight).
		FSM.QueueTakeItems(2, Key(2))
		FSM.QueueTakeItems(3, Key(3))
		FSM.Stop("done")
		FSM.Stop("mail_failed")
		FSM.Stop("send_done")
		AssertEq(FSM.GetState().queued, 2, "Stop for done, mail_failed and send_done keep the queue")
		before = Calls(c)
		local closed = CaptureLogs({ ["mail.queue.cleared"] = true }, function()
			FSM.OnWoWEvent("MAIL_CLOSED")
		end)
		AssertEq(closed[1].data.reason, "mail_closed", "the mailbox close clears with mail_closed")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), before, "nothing starts when the mailbox opens again")
		Reset()
	end)

	Test("Bags-full stop: Open All skips the item mail without room, takes the gold below it, and stops once at the end", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Amigo", subject = "Hilo", money = 0, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		}, 0)
		local states, toasts = {}, {}
		FSM.SetCallback(function(st) states[#states + 1] = st.state end)
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		local logs = CaptureLogs({ ["fsm.bagsFull"] = true }, function()
			FSM.StartOpenAll("all")
			AssertEq(Calls(c), "item:1", "no call for the item mail without room; the mail below is taken")
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
			RunTimers(c)
		end)
		FSM.SetCallback(nil)
		AssertEq(Calls(c), "item:1", "no other call")
		AssertEq(FSM.GetState().state, "IDLE", "Open All is over")
		AssertEq(FSM.GetState().reason, "bags_full", "the stop reason is bags_full")
		AssertEq(#logs, 1, "one fsm.bagsFull entry")
		AssertEq(logs[1].level, "warn", "the stop is a warning")
		AssertEq(logs[1].data.source, "open_all", "the stop came from the scan")
		AssertEq(logs[1].data.opened, 1, "the gold mail is opened")
		AssertEq(logs[1].data.skipped, 1, "the item mail is skipped")
		AssertEq(logs[1].data.goldCollected, 300, "the gold is collected")
		AssertEq(#toasts, 1, "one toast")
		for _, s in ipairs(states) do
			AssertTrue(s ~= "PAUSED_FULL", "the pass never pauses")
		end
		AssertEq(FSM.Resume, nil, "there is no Resume")
		Reset()
	end)

	Test("Bags-full stop: an inventory-full error skips the item mail of a running Open All; the gold below is taken; one stop at the end; with nothing running it does nothing", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Amigo", subject = "Hilo", money = 0, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		}, 10)
		local toasts = {}
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		local quiet = CaptureLogs({ ["fsm.bagsFull"] = true }, function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		end)
		AssertEq(#quiet, 0, "nothing running: no log")
		AssertEq(#toasts, 0, "nothing running: no toast")
		AssertEq(FSM.GetState().state, "IDLE", "nothing running: the FSM stays idle")
		FSM.StartOpenAll("all")
		AssertEq(Calls(c), "item:2", "the item mail is taken while there is room")
		local logs = CaptureLogs({ ["fsm.bagsFull"] = true }, function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
			AssertEq(Calls(c), "item:2,item:1", "the pass goes on with the mail below at once")
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		end)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends with its one stop")
		AssertEq(FSM.GetState().reason, "bags_full", "the reason is bags_full")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(#logs, 1, "one log")
		AssertEq(logs[1].data.source, "open_all", "the stop came from Open All")
		AssertEq(logs[1].data.skipped, 1, "the item mail is skipped")
		RunTimers(c)
		AssertEq(Calls(c), "item:2,item:1", "the timers of the finished pass do nothing")
		AssertEq(FSM.GetState().state, "IDLE", "still idle")
		FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		AssertEq(#toasts, 1, "a repeated error with nothing running does nothing")
		Reset()
	end)

	Test("Bags-full stop: an item-only mail with no bag room is refused when queued, so it never empties the queue", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Amigo", subject = "Hilo", money = 0, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		}, 0)
		local toasts = {}
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		c.silent = true
		local queuedOk = FSM.QueueTakeItems(1, Key(1))
		AssertEq(queuedOk, true, "the gold mail is taken")
		local ok, why = FSM.QueueTakeItems(2, Key(2))
		AssertEq(ok, false, "the item-only mail is not queued")
		AssertEq(why, "bags_full", "refused for the bags")
		c.silent = false
		AssertEq(Calls(c), "item:1", "only the call for the gold mail; no call for the item mail without room")
		AssertEq(FSM.GetState().queued, 1, "the queue holds the gold mail only")
		AssertEq(#toasts, 0, "a refused queue entry does not stop an operation")
		Reset()
	end)

	Test("Bags-full stop: a queued mail with gold and items without room takes only its gold, then stops once", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Mixto", subject = "Oro y hilo", money = 200, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		}, 0)
		local toasts = {}
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		c.silent = true
		FSM.QueueTakeItems(1, Key(1))
		FSM.QueueTakeItems(2, Key(2))
		c.silent = false
		c.mails[1].money = 0
		table.remove(c.mails, 1)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), "item:1,money:1", "the head is taken whole, then only the gold of the mixed mail")
		AssertEq(#toasts, 0, "no toast while the gold of the mixed mail waits for its update")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Calls(c), "item:1,money:1", "its items do not fit: no further call")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(FSM.GetState().queued, 0, "the queue is emptied")
		Reset()
	end)

	Test("Bags-full stop: a reader take with gold and no bag room takes the gold, stops once and reports started", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Mixto", subject = "Oro y hilo", money = 200, cod = 0, daysLeft = 20, hasItem = 1, items = { { name = "Hilo", itemID = 1001, count = 5 } } },
		}, 0)
		local toasts = {}
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		local ok, why = FSM.QueueTakeItems(1, Key(1))
		AssertEq(ok, true, "the take is accepted")
		AssertEq(why, "started", "the reader take started")
		AssertEq(Calls(c), "money:1", "the gold is taken, the items are not requested")
		AssertEq(#toasts, 0, "no toast while the gold take is in flight")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(#toasts, 1, "one toast once the update finds the items left behind")
		AssertEq(FSM.GetState().queued, 0, "nothing is left in the queue")
		AssertEq(FSM.GetState().reason, "bags_full", "the stop reason is bags_full")
		Reset()
	end)

	Test("Bags-full stop: an inventory-full error on a queued take skips that mail; the empty queue raises one toast and one log", function()
		Reset()
		local c = NewQueueClient(QueueMails())
		c.silent = true
		FSM.QueueTakeItems(2, Key(2))
		local toasts = {}
		FSM.SetBagsFullCallback(function(info) toasts[#toasts + 1] = info end)
		local logs = CaptureLogs({ ["fsm.bagsFull"] = true }, function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		end)
		c.silent = false
		AssertEq(FSM.GetState().queued, 0, "the queue is emptied: the mail is skipped")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(#logs, 1, "one log")
		AssertEq(logs[1].data.source, "queue", "the error came from the queued take")
		Reset()
	end)

	Test("Take queue: a finished head whose mail is still in the inbox with no gold and no attachments is emptied, and the next one starts", function()
		Reset()
		local c = NewQueueClient({
			{ sender = "Tienda", subject = "Oro", money = 300, cod = 0, daysLeft = 20, hasItem = 0 },
			{ sender = "Tienda", subject = "Oro B", money = 200, cod = 0, daysLeft = 20, hasItem = 0 },
		})
		c.silent = true
		FSM.QueueTakeItems(1, Key(1))
		FSM.QueueTakeItems(2, Key(2))
		c.mails[1].money = 0
		c.silent = false
		local logs = CaptureLogs({ ["mail.queue.done"] = true }, function()
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		end)
		AssertEq(#logs, 1, "the head is finished once")
		AssertEq(logs[1].data.reason, "emptied", "the mail is still there, empty: emptied")
		AssertEq(Calls(c), "item:1,item:2", "the next mail starts in the same update")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 0, "the second take left the inbox: the queue is empty")
		Reset()
	end)

	Reset()
	FSM.ResetAPI()
end

-- =========================================================================
-- 26. OfferColumns: persisted order, MoveColumn, sanitization & ResetDefaults
-- =========================================================================
Test("OfferColumns: persisted offerColumnOrder, MoveColumn, sanitize invalid/dup keys and ResetDefaults", function()
	local OC = Agio.MODULES.OfferColumns
	Agio.Config.Init()
	OC.ResetForTests()

	local initial = OC.GetOrder()
	AssertEq(#initial, 10, "initial order has 10 columns")
	AssertEq(initial[1], "mktPct", "default #1 is mktPct")
	AssertEq(initial[4], "price", "default #4 is price")

	-- MoveColumn(4, 1): price moves to index 1
	AssertEq(OC.MoveColumn(4, 1), true, "MoveColumn(4, 1) succeeds")
	AssertEq(Agio.db.windowLayout.ah_offers.order[1], "price", "persisted windowLayout.ah_offers.order[1] == price")
	AssertEq(Agio.db.windowLayout.ah_offers.order[2], "mktPct", "mktPct shifted to index 2")
	local vis = OC.GetVisible()
	AssertEq(vis[1].key, "price", "GetVisible respects persisted order")

	-- Out-of-bounds / no-op MoveColumn rejected
	AssertEq(OC.MoveColumn(1, 1), false, "same index MoveColumn returns false")
	AssertEq(OC.MoveColumn(0, 2), false, "index 0 MoveColumn returns false")
	AssertEq(OC.MoveColumn(1, 99), false, "index 99 MoveColumn returns false")

	-- Sanitization of invalid, non-string and duplicate keys
	Agio.db.windowLayout.ah_offers.order = { "qty", "noExiste", 123, "qty", "flip", "badKey" }
	local clean = OC.GetOrder()
	AssertEq(#clean, 10, "sanitized order always contains all 10 valid keys")
	AssertEq(clean[1], "qty", "first valid key preserved")
	AssertEq(clean[2], "flip", "second unique valid key preserved")
	local seen = {}
	for i = 1, #clean do
		AssertTrue(not seen[clean[i]], "no duplicate keys after sanitization")
		seen[clean[i]] = true
	end

	-- ResetDefaults restores order, visibility and split ratio
	OC.SetBuySplitRatio(0.62)
	OC.Toggle("total")
	OC.ResetDefaults()
	local resetOrder = OC.GetOrder()
	AssertEq(resetOrder[1], "mktPct", "ResetDefaults restores mktPct at #1")
	AssertEq(resetOrder[4], "price", "ResetDefaults restores price at #4")
	AssertEq(OC.IsEnabled("total"), false, "ResetDefaults disables optional column total")
	AssertEq(OC.GetBuySplitRatio(), 0.40, "ResetDefaults restores the buy split ratio to 0.40")
end)

-- =========================================================================
-- 28. Motion: FadeIn/FadeOut respecting uiAnimationsEnabled & offline fallback
-- =========================================================================
Test("Motion: FadeIn/FadeOut respect uiAnimationsEnabled=false and offline fallback", function()
	local M = Agio.Motion
	Agio.Config.Init()

	-- 1. Offline fallback (no CreateAnimationGroup)
	local offlineFrame = {
		alpha = 0,
		shown = false,
		SetAlpha = function(self, a) self.alpha = a end,
		GetAlpha = function(self) return self.alpha end,
		Show = function(self) self.shown = true end,
		Hide = function(self) self.shown = false end,
	}
	Agio.Config.Set("uiAnimationsEnabled", true)
	M.FadeIn(offlineFrame, 0.2)
	AssertEq(offlineFrame.shown, true, "offline FadeIn shows frame")
	AssertEq(offlineFrame.alpha, 1, "offline FadeIn sets alpha=1 immediately")

	M.FadeOut(offlineFrame, 0.2, true)
	AssertEq(offlineFrame.alpha, 0, "offline FadeOut sets alpha=0 immediately")
	AssertEq(offlineFrame.shown, false, "offline FadeOut hides frame when hideOnFinish=true")

	-- 2. Frame WITH CreateAnimationGroup when uiAnimationsEnabled == false
	local playCount = 0
	local stopCount = 0
	local animFrame = {
		alpha = 0,
		shown = false,
		SetAlpha = function(self, a) self.alpha = a end,
		GetAlpha = function(self) return self.alpha end,
		Show = function(self) self.shown = true end,
		Hide = function(self) self.shown = false end,
		CreateAnimationGroup = function()
			return {
				CreateAnimation = function()
					return {
						SetFromAlpha = function() end,
						SetToAlpha = function() end,
						SetDuration = function() end,
						SetSmoothing = function() end,
					}
				end,
				SetScript = function() end,
				Play = function() playCount = playCount + 1 end,
				Stop = function() stopCount = stopCount + 1 end,
			}
		end,
	}

	Agio.Config.Set("uiAnimationsEnabled", false)
	M.FadeIn(animFrame, 0.2)
	AssertEq(playCount, 0, "FadeIn does not play AnimationGroup when uiAnimationsEnabled=false")
	AssertEq(animFrame.shown, true, "FadeIn still shows frame when disabled")
	AssertEq(animFrame.alpha, 1, "FadeIn sets final alpha=1 when disabled")

	M.FadeOut(animFrame, 0.2, false)
	AssertEq(playCount, 0, "FadeOut does not play AnimationGroup when uiAnimationsEnabled=false")
	AssertEq(animFrame.alpha, 0, "FadeOut sets final alpha=0 when disabled")
	AssertEq(animFrame.shown, true, "FadeOut keeps frame shown when hideOnFinish=false")

	-- 3. With uiAnimationsEnabled == true, AnimationGroup plays and Stop works
	Agio.Config.Set("uiAnimationsEnabled", true)
	M.FadeIn(animFrame, 0.2)
	AssertEq(playCount, 1, "FadeIn plays AnimationGroup when enabled")
	M.Stop(animFrame)
	AssertTrue(stopCount >= 1, "Motion.Stop stops active animation group")
end)

Test("Motion.SetPulse: ADD breathing overlay, idempotent group, static fallbacks and clean stop", function()
	local M = Agio.Motion
	local origCreateFrame, origGet, origTint, origOnChange = _G.CreateFrame, Agio.Theme.Get, Agio.Theme.Color, Agio.Theme.OnChange
	Agio.Config.Init()
	Agio.Config.Set("uiAnimationsEnabled", true)

	local groupCount, playCount, stopCount = 0, 0, 0
	local lastColor = {}
	local skinCallback = nil
	local texture = {
		_blend = nil,
		SetAllPoints = function() end,
		SetBlendMode = function(self, mode) self._blend = mode end,
		SetColorTexture = function(self, r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end,
	}
	local overlay = {
		_shown = false,
		_alpha = 1,
		SetAllPoints = function() end,
		CreateTexture = function() return texture end,
		Show = function(self) self._shown = true end,
		Hide = function(self) self._shown = false end,
		SetAlpha = function(self, a) self._alpha = a end,
		GetAlpha = function(self) return self._alpha end,
		CreateAnimationGroup = function(self)
			groupCount = groupCount + 1
			local group = { _animations = {} }
			group.SetLooping = function(_, mode) group._loop = mode end
			group.CreateAnimation = function(_, kind)
				local anim = { _kind = kind }
				anim.SetOrder = function(_, order) anim._order = order end
				anim.SetFromAlpha = function(_, value) anim._from = value end
				anim.SetToAlpha = function(_, value) anim._to = value end
				anim.SetDuration = function(_, value) anim._dur = value end
				anim.SetSmoothing = function(_, value) anim._smooth = value end
				group._animations[#group._animations + 1] = anim
				return anim
			end
			group.Play = function() playCount = playCount + 1 end
			group.Stop = function() stopCount = stopCount + 1 end
			return group
		end,
	}
	_G.CreateFrame = function() return overlay end
	Agio.Theme.Get = function(token)
		if token == "acc" then return 0.9, 0.6, 0.3, 1 end
		if token == "acct" then return 0.9, 0.6, 0.3, 0.14 end
		return origGet(token)
	end
	Agio.Theme.Color = function(_, key, r, g, b, a)
		lastColor.key, lastColor.r, lastColor.g, lastColor.b, lastColor.a = key, r, g, b, a
	end
	Agio.Theme.OnChange = function(fn) skinCallback = fn end
	local button = { GetFrameLevel = function() return 1 end, SetAlpha = function() end }

	M.SetPulse(button, true)
	AssertEq(overlay._shown, true, "the overlay is shown")
	AssertEq(texture._blend, "ADD", "the glow uses ADD blending")
	AssertEq(lastColor.r, 0.9, "the accent red is used")
	AssertEq(lastColor.g, 0.6, "the accent green is used")
	AssertEq(lastColor.b, 0.3, "the accent blue is used")
	AssertEq(groupCount, 1, "one animation group is created")
	AssertEq(playCount, 1, "the group plays once")
	AssertEq(overlay._group._loop, "REPEAT", "the cycle loops")
	local anims = overlay._group._animations
	AssertEq(#anims, 2, "a down and an up animation")
	AssertEq(anims[1]._from, 0.45, "the breathing starts high")
	AssertEq(anims[1]._to, 0.10, "and falls low")
	AssertEq(anims[1]._dur, 0.9, "half of the 1.8 s cycle")
	AssertEq(anims[1]._smooth, "IN_OUT", "smooth in and out")
	AssertEq(anims[2]._from, 0.10, "the second half starts low")
	AssertEq(anims[2]._to, 0.45, "and returns high")
	AssertEq(M.IsPulsing(button), true, "the pulse is reported active")

	M.SetPulse(button, true)
	AssertEq(groupCount, 1, "a second active call never creates another group")
	AssertEq(playCount, 1, "a second active call does not restart the cycle")

	M.RefreshPulseColorsForTests()
	AssertEq(lastColor.r, 0.9, "a skin change repaints the active glow with the accent")

	M.SetPulse(button, false)
	AssertTrue(stopCount >= 1, "stopping stops the animation group")
	AssertEq(overlay._shown, false, "stopping hides the overlay")
	AssertEq(M.IsPulsing(button), false, "the pulse is off")

	-- Animations off: visible static glow, never a played group.
	Agio.Config.Set("uiAnimationsEnabled", false)
	M.SetPulse(button, true)
	AssertEq(overlay._shown, true, "the glow is shown with animations off")
	AssertEq(overlay._alpha, 0.25, "a static breathing glow")
	AssertEq(M.IsPulsing(button), true, "the static glow counts as active")
	M.SetPulse(button, false)

	-- Offline frame without CreateAnimationGroup: no error, static glow.
	local offlineTexture = { SetAllPoints = function() end, SetBlendMode = function() end }
	local offline = {
		_shown = false,
		_alpha = 1,
		SetAllPoints = function() end,
		CreateTexture = function() return offlineTexture end,
		Show = function(self) self._shown = true end,
		Hide = function(self) self._shown = false end,
		SetAlpha = function(self, a) self._alpha = a end,
	}
	_G.CreateFrame = function() return offline end
	Agio.Config.Set("uiAnimationsEnabled", true)
	M.SetPulse({}, true)
	AssertEq(offline._shown, true, "offline SetPulse shows the static glow")
	AssertEq(offline._alpha, 0.25, "offline SetPulse uses a static alpha")
	M.SetPulse({}, false)

	_G.CreateFrame, Agio.Theme.Get, Agio.Theme.Color, Agio.Theme.OnChange = origCreateFrame, origGet, origTint, origOnChange
end)

-- =========================================================================
-- Tooltip line order & visibility (Config + ItemTooltip)
-- =========================================================================
Test("Config tooltipLineOrder: GetTooltipLineOrder, sanitize, MoveTooltipLine, ResetTooltipLines and ItemTooltip ordering", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()

	local cat = Agio.Config.GetTooltipLineCatalog()
	AssertEq(#cat, 7, "tooltip line catalog has 7 canonical lines (the disenchant line is the last)")

	-- Sanitize corrupt/duplicate/legacy-removed/missing keys
	Agio.db.tooltipLineOrder = { "stock", "flipMargin", "vendorBuy", "lastSold", "avgCost", "bogusKey", "stock", "typical" }
	local clean = Agio.Config.GetTooltipLineOrder()
	AssertEq(#clean, 7, "GetTooltipLineOrder backfills all 7 canonical keys and strips removed ones (avgCost included)")
	AssertEq(clean[1], "stock", "sanitized order preserves first valid key")
	AssertEq(clean[2], "typical", "sanitized order deduplicates and skips removed/invalid keys")

	-- MoveTooltipLine emits CONFIG_CHANGED
	local changedCount = 0
	local lastKey = nil
	Agio.Events.On("CONFIG_CHANGED", function(k)
		if k == "tooltipLineOrder" then
			changedCount = changedCount + 1
			lastKey = k
		end
	end)

	AssertEq(Agio.Config.MoveTooltipLine(2, 1), true, "MoveTooltipLine(2, 1) returns true")
	local moved = Agio.Config.GetTooltipLineOrder()
	AssertEq(moved[1], "typical", "market moved to index 1")
	AssertEq(moved[2], "stock", "stock shifted to index 2")
	AssertEq(changedCount, 1, "MoveTooltipLine emits CONFIG_CHANGED once")
	AssertEq(lastKey, "tooltipLineOrder", "CONFIG_CHANGED key is tooltipLineOrder")
	AssertEq(Agio.Config.MoveTooltipLine(1, 1), false, "MoveTooltipLine no-op returns false")
	AssertEq(Agio.Config.MoveTooltipLine(0, 2), false, "MoveTooltipLine out-of-bounds returns false")

	-- ItemTooltip.BuildLines respects order & individual toggle
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.Config.Init()
	H.RecordSnapshot("i:2589", 2000, 3500, 3400, H.TodayKey())
	Agio.Config.SetTooltipLineOrder({ "lowest", "typical" })
	Agio.Config.Set("tooltipShowLowest", true)

	local lines = Agio.MODULES.ItemTooltip.BuildLinesForTests(2589)
	AssertEq(lines[1].left, "Mínimo hoy en subasta", "ItemTooltip renders lowest first per tooltipLineOrder")
	AssertEq(lines[2].left, "Precio de mercado", "ItemTooltip renders market second per tooltipLineOrder")

	Agio.Config.Set("tooltipShowLowest", false)
	local linesHidden = Agio.MODULES.ItemTooltip.BuildLinesForTests(2589)
	AssertEq(linesHidden[1].left, "Precio de mercado", "ItemTooltip skips hidden lowest and renders market first")

	-- ResetTooltipLines restores defaults and emits CONFIG_CHANGED
	Agio.Config.ResetTooltipLines()
	local resetOrder = Agio.Config.GetTooltipLineOrder()
	AssertEq(resetOrder[1], "typical", "ResetTooltipLines restores default first line")
	AssertEq(resetOrder[2], "lowest", "ResetTooltipLines restores default second line")
	AssertEq(Agio.Config.Get("tooltipShowLowest"), true, "ResetTooltipLines re-enables hidden lines")
end)

-- =========================================================================
-- 31. Item catalog name resolution + strict i:<id> resolution (zero "name:..." fallback)
-- =========================================================================
-- Stores records in the item catalog's table (client-language names), starting from a reset catalog.
local function SeedItemCatalog(records)
	_G.AgioItemDB = nil
	Agio.ItemCatalog.ResetForTests()
	_G.AgioItemDB = { schema = 1, items = {} } -- the saved table, created empty
	for id, rec in pairs(records) do
		_G.AgioItemDB.items[id] = Agio.ItemCatalog.Pack(rec)
	end
end
local function StoredItem(name)
	return { name = name, quality = 1, itemLevel = 5, requiredLevel = 0, classID = 7, subclassID = 5, equipLoc = "",
		bindType = 0, maxStack = 200, sellPrice = 5, icon = 132900, expansion = 0 }
end

Test("Item catalog & Accounting: resolves Linen Cloth -> i:2589 through FindByName and never creates name:... keys", function()
	local Cat = Agio.ItemCatalog
	local A = Agio.Accounting
	AssertTrue(Cat ~= nil and type(Cat.FindByName) == "function", "Agio.ItemCatalog.FindByName available")
	SeedItemCatalog({ [2589] = StoredItem("Linen Cloth") })
	AssertEq(Cat.FindByName("Linen Cloth"), 2589, "FindByName('Linen Cloth') == 2589")
	AssertEq(Cat.FindByName("LINEN CLOTH"), 2589, "FindByName is case folded")
	AssertEq(Cat.FindByName("Objeto Inventado XYZ 9999"), nil, "unknown name returns nil")

	-- Clean accounting & history metadata so resolution must rely on the item catalog
	_G.AgioHistoryStore = nil
	A.ResetForTests()
	Agio.ClearLog()

	local prevHeader = _G.GetInboxHeaderInfo
	local prevInvoice = _G.GetInboxInvoiceInfo
	local prevLink = _G.GetInboxItemLink
	local prevGetItemInfo = _G.GetItemInfo

	local mockMails = {
		[1] = {
			header = { nil, nil, "Auction House", "Auction successful: Linen Cloth", 1900, 0, 29.5, 0 },
			invoice = { "seller", "Linen Cloth", "Buyer1", 2000, 2000, 0, 100, 0, 0, 0, 10 },
		},
		[2] = {
			header = { nil, nil, "Auction House", "Auction successful: Objeto Inventado XYZ 9999", 4750, 0, 29.5, 0 },
			invoice = { "seller", "Objeto Inventado XYZ 9999", "Buyer2", 5000, 5000, 0, 250, 0, 0, 0, 1 },
		},
	}

	_G.GetInboxHeaderInfo = function(i)
		local m = mockMails[i]
		if not m then return nil end
		return unpack(m.header)
	end
	_G.GetInboxInvoiceInfo = function(i)
		local m = mockMails[i]
		if not m then return nil end
		return unpack(m.invoice)
	end
	_G.GetInboxItemLink = function() return nil end
	_G.GetItemInfo = nil

	local t0 = 1795500000
	-- 1. AH sale without itemLink resolves to i:2589 via FindByName
	local capKnown = A.CaptureInboxTake(1, t0)
	AssertTrue(capKnown ~= nil, "known AH sale captured")
	AssertEq(capKnown.itemKey, "i:2589", "AH sale without itemLink resolved via the item catalog")
	local kKnown = A.ClassifyAndRecordMoneyDelta(1900, { inMail = true }, t0 + 0.2)
	AssertEq(kKnown, "sale", "known sale recorded")
	AssertTrue(Agio.AccountingItems.Get(Agio.db.accounting, "i:2589") ~= nil, "acc.items indexed by canonical i:2589")

	-- 2. Completely unknown item name never generates "name:..." and logs warn
	local capUnknown = A.CaptureInboxTake(2, t0 + 5)
	AssertTrue(capUnknown ~= nil, "unknown AH sale captured")
	AssertEq(capUnknown.itemKey, nil, "unknown item name resolves to nil (never name:...)")
	local kUnknown = A.ClassifyAndRecordMoneyDelta(4750, { inMail = true }, t0 + 5.2)
	AssertEq(kUnknown, "sale", "unknown sale still recorded in ledger with amount")

	local feed = {}
	local rows = Agio.AccountingWindow.Build(A.Store(), { period = "7D", char = "all", nowSec = t0 + 10 }).rows
	for i = 1, #rows do
		if rows[i].cat == "sale" then
			feed[#feed + 1] = rows[i]
		end
	end
	AssertEq(feed[1].name, "Objeto Inventado XYZ 9999", "ledger preserves itemName")
	AssertEq(feed[1].total, 5000, "the window shows the sale gross")
	AssertTrue(feed[1].itemKey == nil or feed[1].itemKey == "", "ledger entry has empty/nil itemKey (never name:...)")

	for _, k in ipairs(Agio.AccountingItems.Keys(Agio.db.accounting)) do
		AssertTrue(tostring(k):sub(1, 5) ~= "name:", "acc.items must never contain name:... keys")
	end

	local logs = Agio.GetLogs()
	local sawWarn = false
	for i = 1, #logs do
		if logs[i].level == "warn" and logs[i].event == "unresolved_item_name" then
			sawWarn = true
			break
		end
	end
	AssertEq(sawWarn, true, "unresolved_item_name logged at warn level")

	_G.GetInboxHeaderInfo = prevHeader
	_G.GetInboxInvoiceInfo = prevInvoice
	_G.GetInboxItemLink = prevLink
	_G.GetItemInfo = prevGetItemInfo
	Agio.ItemCatalog.ResetForTests()
end)

Test("Accounting: the item catalog is the first step of the name chain (no itemMeta index), and each step is logged", function()
	local A = Agio.Accounting
	local prev = { _G.GetInboxHeaderInfo, _G.GetInboxInvoiceInfo, _G.GetInboxItemLink, _G.GetItemInfo, Agio.Log, rawget(_G, "AgioHistoryStore") }
	local logged = {}
	_G.GetInboxHeaderInfo = function(i)
		if i == 1 then
			return nil, nil, "Auction House", "Auction successful: Linen Cloth", 1900, 0, 29.5, 0
		end
	end
	_G.GetInboxInvoiceInfo = function(i)
		if i == 1 then
			return "seller", "Linen Cloth", "Buyer1", 2000, 2000, 0, 100, 0, 0, 0, 10
		end
	end
	_G.GetInboxItemLink = function() return nil end
	_G.GetItemInfo = nil
	Agio.Log = function(level, mod, evt, msg, data)
		if evt == "item_key.resolved" then
			logged[#logged + 1] = data
		end
	end
	local ok, err = pcall(function()
		-- The catalog stores Linen Cloth; a legacy itemMeta naming another id is never read.
		_G.AgioHistoryStore = { itemMeta = { ["i:9999"] = "Linen Cloth|1|132900" } }
		SeedItemCatalog({ [2589] = StoredItem("Linen Cloth") })
		A.ResetForTests()
		local cap = A.CaptureInboxTake(1, 1795600000)
		AssertEq(cap.itemKey, "i:2589", "the catalog answers")
		AssertEq(logged[#logged].step, "catalog", "the catalog step is logged at debug")
		AssertEq(logged[#logged].itemKey, "i:2589", "the logged key is the resolved one")

		-- The catalog does not store the item yet: the legacy itemMeta is not a source of names.
		SeedItemCatalog({})
		A.ResetForTests()
		local before = #logged
		cap = A.CaptureInboxTake(1, 1795600100)
		AssertTrue(cap == nil or cap.itemKey ~= "i:9999", "the legacy itemMeta never answers")
		for i = before + 1, #logged do
			AssertTrue(logged[i].step ~= "itemMeta", "no itemMeta step is logged")
		end
	end)
	_G.GetInboxHeaderInfo, _G.GetInboxInvoiceInfo, _G.GetInboxItemLink, _G.GetItemInfo, Agio.Log, _G.AgioHistoryStore =
		prev[1], prev[2], prev[3], prev[4], prev[5], prev[6]
	Agio.ItemCatalog.ResetForTests()
	assert(ok, err)
end)

-- =========================================================================
-- 40. Professions advisor pure module (CraftMath)
-- =========================================================================
Test("CraftMath: AH cut, deposit, sale evaluation and guide modes", function()
	local M = Agio.MODULES.CraftMath
	AssertEq(M.NetAfterCut(10000), 9500, "NetAfterCut keeps the 5% cut convention")
	AssertEq(M.NormalizeDepositHours(5), 8, "deposit hours snap to 8h")
	AssertEq(M.NormalizeDepositHours(48), 24, "deposit hours cap at 24h")
	AssertEq(M.Deposit(0, 8), 0, "no items means no deposit")
	AssertEq(M.Deposit(1, 2), 500, "deposit minimum is 5 silver")

	local ev = M.EvaluateSale({ materialsCost = 5000, outputQty = 2, unitSalePrice = 10000, hours = 8 })
	AssertEq(ev.gross, 20000, "gross sale")
	AssertEq(ev.net, 19000, "net after 5% cut")
	AssertEq(ev.deposit, 500, "2 items for 8h hits the 5 silver minimum")
	AssertEq(ev.profit, 13500, "profit = net - deposit - materials")
	AssertTrue(ev.profitPct > 260 and ev.profitPct < 275, "profit percent")
	AssertEq(ev.complete, true, "complete when sale price is known")

	local partial = M.EvaluateSale({ materialsCost = 0, outputQty = 1, unitSalePrice = 0 })
	AssertEq(partial.complete, false, "incomplete when there is no sale price")
	AssertEq(partial.profitPct, 0, "no percent without materials cost")

	AssertEq(M.NormalizeMode("weird"), "cheapest", "unknown modes fall back to cheapest")
	AssertTrue(M.RankScore({ cost = 10000, crafts = 10, reagents = 3 }, "cheapest") < M.RankScore({ cost = 10000, crafts = 10, reagents = 3 }, "fastest"), "fastest weights crafts more than cost")

	local summary = M.SummarizePlan({
		{ kind = "trainer", skill = 75 },
		{ kind = "craft", crafts = 12, cost = 4800 },
		{ kind = "craft", crafts = 8, cost = 3200 },
	}, 40, 75)
	AssertEq(summary.craftSteps, 2, "craft step count")
	AssertEq(summary.trainerVisits, 1, "trainer visits")
	AssertEq(summary.totalCrafts, 20, "total crafts")
	AssertEq(summary.totalCost, 8000, "total cost")
	AssertEq(summary.reached, false, "target not reached at 40/75")
end)

Test("CraftMath: plan reagent aggregation and recipe normalization", function()
	local M = Agio.MODULES.CraftMath
	local list = M.AggregatePlanReagents({
		{ kind = "trainer", skill = 75 },
		{ kind = "craft", crafts = 3, reagents = { { itemID = 2589, qty = 2, unitCost = 100, name = "Lino" }, { itemID = 2320, qty = 1, unitCost = 10 } } },
		{ kind = "craft", crafts = 1, reagents = { { itemID = 2589, qty = 2, unitCost = 100, name = "Lino" } } },
	})
	AssertEq(#list, 2, "two distinct reagents")
	AssertEq(list[1].itemID, 2589, "sorted by gold spent desc")
	AssertEq(list[1].qty, 8, "aggregated quantity 3*2 + 1*2")
	AssertEq(list[1].totalCost, 800, "aggregated cost")
	AssertEq(list[1].itemKey, "i:2589", "canonical item key")
	AssertEq(list[2].qty, 3, "thread quantity")

	local row = M.NormalizeRecipe(1234, { skillLine = 171, reagents = { { itemID = 2447, quantity = 2 } }, output = { itemID = 118, quantity = 1 } })
	AssertEq(row.professionID, 171, "profession from skillLine")
	AssertTrue(row.reagents[1].quantity == nil, "normalized reagent drops raw quantity")
	AssertEq(row.reagents[1].qty, 2, "normalized reagent qty")
	AssertEq(row.outputItemID, 118, "output item")
	AssertEq(M.NormalizeRecipe(nil, { skillLine = 171 }), nil, "invalid spell id rejected")
	AssertTrue(M.NormalizeRecipe(5, { skillLine = 171 }) ~= nil, "row without output is kept with a null output id")
	AssertEq(M.NormalizeRecipe(5, { skillLine = 171 }).outputItemID, nil, "null output id")
end)

-- =========================================================================
-- 45a. Professions texts: the interface language (uiLanguage) decides; the Professions page has no language setting
-- =========================================================================
Test("Professions texts: follow uiLanguage (auto reads the client locale, an override wins), with no own language setting", function()
	local savedLocale = _G.GetLocale
	local savedLang = Agio.Config.Get("uiLanguage")
	local function Shown(lang, locale)
		_G.GetLocale = function() return locale end
		Agio.Config.Set("uiLanguage", lang)
		return Agio.Strings.T("prof", "tab_guide")
	end
	local ok, err = pcall(function()
		AssertEq(Shown("auto", "esES"), "Guías", "auto follows a Spanish client")
		AssertEq(Shown("auto", "esMX"), "Guías", "auto follows esMX")
		AssertEq(Shown("auto", "enUS"), "Guides", "auto follows an English client")
		AssertEq(Shown("auto", "deDE"), "Guides", "other clients read as English")
		AssertEq(Shown("es", "enUS"), "Guías", "an override wins over the client")
		AssertEq(Shown("en", "esES"), "Guides", "and the other way round")
	end)
	_G.GetLocale = savedLocale
	Agio.Config.Set("uiLanguage", savedLang or "auto")
	if not ok then error(err, 0) end
	AssertEq(Agio.Config.Get("profHubLocale"), nil, "no Professions language is saved")
	for _, sec in ipairs(Agio.UI.HubSettings.SECTIONS) do
		for _, row in ipairs(sec.rows) do
			AssertEq(row.key ~= "profHubLocale", true, "no language row in the Professions page")
		end
	end
end)

-- =========================================================================
-- 45. Professions texts: Spanish + English catalog completeness (namespace "prof")
-- =========================================================================
Test("Professions texts: every key has neutral Spanish and English, and the formats apply in both", function()
	local savedLang = Agio.Config.Get("uiLanguage")
	local ok, err = pcall(function()
		Agio.Config.Set("uiLanguage", "es")
		AssertEq(Agio.Strings.T("prof", "tab_guide"), "Guías", "Spanish guide tab")
		Agio.Config.Set("uiLanguage", "en")
		AssertEq(Agio.Strings.T("prof", "tab_guide"), "Guides", "English guide tab")
		AssertEq(Agio.Strings.T("prof", "guide_summary", "Plan", 3, "5g"), "Plan - 3 steps - Estimated cost: 5g", "English format applied")
		Agio.Config.Set("uiLanguage", "es")
		AssertEq(Agio.Strings.T("prof", "guide_summary", "Plan dinámico", 3, "5o"), "Plan dinámico - 3 pasos - Coste estimado: 5o",
			"Spanish format applied")
		AssertEq(Agio.Strings.T("prof", "missing_key_xyz"), "missing_key_xyz", "unknown key returns itself")
		AssertEq(Agio.Strings.Entry("prof", "missing_key_xyz"), nil, "unknown key has no entry")

		local nonNeutral = { ["podés"] = true, ["elegí"] = true, ["tenés"] = true, ["querés"] = true, ["acá"] = true, ["mirá"] = true }
		local keys = Agio.Strings.Keys("prof")
		AssertTrue(#keys >= 100, "the Professions namespace is registered (" .. #keys .. " keys)")
		for _, key in ipairs(keys) do
			local entry = Agio.Strings.Entry("prof", key)
			AssertTrue(type(entry.es) == "string" and #entry.es > 0, "missing es for key " .. key)
			AssertTrue(type(entry.en) == "string" and #entry.en > 0, "missing en for key " .. key)
			for word in pairs(nonNeutral) do
				AssertTrue(entry.es:lower():find(word, 1, true) == nil, "voseo found in " .. key .. ": " .. word)
			end
		end
	end)
	Agio.Config.Set("uiLanguage", savedLang or "auto")
	if not ok then error(err, 0) end
end)

-- =========================================================================
-- 46. RowSelection: click-paint ranges and required buy quantity
-- =========================================================================
Test("RowSelection: paints up to the clicked row, validates typed quantities", function()
	local RS = Agio.MODULES.RowSelection
	local offers = {
		{ id = 1, price = 100, qty = 2 },
		{ id = 2, price = 120, qty = 3 },
		{ id = 3, price = 150, qty = 5 },
	}

	local up, first, last = RS.Range(offers, offers[2], "up")
	AssertEq(first, 1, "up starts at the first row")
	AssertEq(last, 2, "up ends at the clicked row")
	AssertEq(up[1], true, "row 1 painted")
	AssertEq(up[2], true, "row 2 painted")
	AssertEq(up[3], nil, "row 3 untouched")
	AssertEq(RS.UnitsBetween(offers, first, last), 5, "units of the painted range")
	AssertEq(RS.CostBetween(offers, first, last), 2 * 100 + 3 * 120, "cost of the painted range")

	local single, s1, s2 = RS.Range(offers, offers[3], "single")
	AssertEq(#(function() local t = {} for k in pairs(single) do t[#t + 1] = k end return t end)(), 1, "single paints one row")
	AssertEq(s1, 3, "single first")
	AssertEq(s2, 3, "single last")

	local down, d1, d2 = RS.Range(offers, offers[2], "down")
	AssertEq(d1, 2, "down starts at the clicked row")
	AssertEq(d2, 3, "down ends at the last row")

	local none, n1 = RS.Range(offers, { id = 99, price = 1 }, "up")
	AssertEq(n1, 0, "unknown offer paints nothing")
	AssertEq(next(none), nil, "empty paint for unknown offer")

	AssertEq(RS.IndexOf(offers, { id = 3 }), 3, "index by id")
	AssertEq(RS.IndexOf(offers, { price = 120 }), 2, "index by price when id is missing")
	AssertEq(RS.IndexOf(offers, nil), 0, "nil offer")

	-- Profit column range: from the top down to the middle-click target row. A primary click never shows a profit.
	AssertEq(RS.ProfitLimit(offers, nil, nil), 0, "no middle click: no row shows profit")
	AssertEq(RS.ProfitLimit(offers, 2, nil), 2, "the middle-click target row: rows 1..2")
	AssertEq(RS.ProfitLimit(offers, 0, 120), 2, "a target price finds its row")
	AssertEq(RS.ProfitLimit(offers, nil, 999), 0, "an unknown target price shows nothing")
	AssertEq(RS.ProfitLimit(offers, 99, nil), 3, "a target index past the end stops at the last row")
	AssertEq(RS.ProfitLimit(nil, 1, nil), 0, "no offers: no row shows profit")
	local itemRows = {
		{ id = 1, price = 1000, unitPrice = 1000 },
		{ id = 2, price = 50000, unitPrice = 2500 },
	}
	AssertEq(RS.ProfitLimit(itemRows, nil, 2500), 2, "the target price matches a non-commodity row's UNIT price")

	local qty, reason = RS.ValidateQuantity(nil, 10)
	AssertEq(reason, "empty", "no quantity typed")
	AssertEq(qty, 0, "empty quantity is zero")
	AssertEq(select(2, RS.ValidateQuantity(5, 10)), "ok", "quantity within stock")
	AssertEq(select(2, RS.ValidateQuantity(11, 10)), "over", "quantity above stock")
	AssertEq(select(2, RS.ValidateQuantity(3, 0)), "unavailable", "no stock available")
	AssertEq(select(1, RS.ValidateQuantity(3, 10)), 3, "valid quantity returned")
end)

-- =========================================================================
-- 47. UndercutScan: one-click scan queue and undercut status
-- =========================================================================
Test("UndercutScan: builds one queue entry per item and reports undercuts", function()
	local US = Agio.MODULES.UndercutScan
	local scan = US.New()
	local owned = {
		{ itemKey = { itemID = 2589 }, unitPrice = 100 },
		{ itemKey = { itemID = 2589 }, unitPrice = 120 },
		{ itemKey = { itemID = 2592 }, unitPrice = 500 },
	}
	AssertEq(US.Build(scan, owned), 2, "two distinct items queued")
	AssertEq(US.Total(scan), 2, "queue total")
	AssertEq(US.IsActive(scan), false, "not scanning yet")

	local first, idx, pass = US.Next(scan)
	AssertEq(idx, 1, "first index")
	AssertEq(pass, 1, "first pass")
	AssertEq(first.itemKey.itemID, 2589, "first item")
	AssertEq(US.IsActive(scan), true, "scanning after Next")
	AssertEq(US.Record(scan, first.itemKey, { { price = 150 }, { price = 110 } }), true, "priced read recorded")
	AssertEq(US.Lowest(scan, { itemID = 2589 }), 110, "cheapest rival price recorded")

	AssertEq(US.Status(scan, owned[1]), "cheapest", "my 100 beats the 110 rival")
	AssertEq(US.Status(scan, owned[2]), "undercut", "my 120 is undercut by 110")
	AssertEq(US.Status(scan, { itemKey = { itemID = 2592 }, unitPrice = 1 }), "unknown", "unscanned item")

	local undercut, cheapest, unknown, nodata = US.Summary(scan, owned)
	AssertEq(undercut, 1, "one undercut")
	AssertEq(cheapest, 1, "one cheapest")
	AssertEq(unknown, 1, "one not scanned")
	AssertEq(nodata, 0, "no item given up on")

	-- The second item is never read: the first pass ends, the second pass queries it once.
	local second, idx2, pass2 = US.Next(scan)
	AssertEq(second.itemKey.itemID, 2592, "second item")
	AssertEq(idx2, 2, "second index")
	AssertEq(pass2, 1, "still the first pass")
	US.MarkNoData(scan, second.itemKey)
	AssertEq(US.Status(scan, owned[3]), "nodata", "given up on in the first pass")
	local again, idx3, pass3 = US.Next(scan)
	AssertEq(again.itemKey.itemID, 2592, "the unread item is queried again")
	AssertEq(idx3, 1, "second pass starts at the first unread item")
	AssertEq(pass3, 2, "second pass")
	AssertEq(US.Pass(scan), 2, "Pass reports the second pass")
	AssertEq(US.Next(scan), nil, "nothing left after the second pass")
	AssertEq(US.IsActive(scan), false, "finished")
	local scanned, unread = US.Counts(scan)
	AssertEq(scanned, 1, "one item read")
	AssertEq(unread, 1, "one item could not be read")

	local queued = US.Build(scan, { { itemKey = nil } })
	AssertEq(queued, 0, "auctions without item key are skipped")
	AssertEq(US.Progress(scan), 0, "progress reset after rebuild")
	AssertEq(US.HasOutcome(scan), false, "a rebuilt scan has no stale results")
	local fresh = US.New()
	AssertEq(US.HasOutcome(fresh), false, "no results on a fresh scan")
	AssertEq(US.Record(fresh, { itemID = 1 }, { { price = 5 } }), true, "a priced read is recorded")
	AssertEq(US.HasOutcome(fresh), true, "a result is detected")
	AssertEq(US.HasOutcome(nil), false, "nil scan has no results")
end)

Test("UndercutScan: one item per full key (itemID, itemLevel, itemSuffix), never the id alone", function()
	local US = Agio.MODULES.UndercutScan
	local scan = US.New()
	local owned = {
		{ itemKey = { itemID = 500, itemLevel = 0, itemSuffix = 0 }, unitPrice = 10 },
		{ itemKey = { itemID = 500, itemLevel = 35, itemSuffix = 0 }, unitPrice = 10 },
		{ itemKey = { itemID = 500, itemLevel = 35, itemSuffix = 7 }, unitPrice = 10 },
		{ itemKey = { itemID = 500, itemLevel = 35, itemSuffix = 0 }, unitPrice = 12 },
	}
	AssertEq(US.Build(scan, owned), 3, "three distinct keys of one item id are three items")
	US.Next(scan)
	US.Record(scan, owned[1].itemKey, { { price = 9 } })
	AssertEq(US.Lowest(scan, owned[2].itemKey), nil, "a level-35 key is not priced by a level-0 read")
	AssertEq(US.Status(scan, owned[2]), "unknown", "its status stays unknown until it is read")
end)

Test("UndercutScan: an empty or unpriced read is a failed read, not a scanned item", function()
	local US = Agio.MODULES.UndercutScan
	local scan = US.New()
	US.Build(scan, { { itemKey = { itemID = 77 }, unitPrice = 15 } })
	US.Next(scan)
	AssertEq(US.Record(scan, { itemID = 77 }, {}), false, "an empty read records nothing")
	AssertEq(US.Record(scan, { itemID = 77 }, { { price = 0 } }), false, "an unpriced offer records nothing")
	AssertEq(US.Record(scan, { itemID = 77 }, nil), false, "a read that is not a table records nothing")
	AssertEq(US.HasOutcome(scan), false, "no outcome after failed reads")
	AssertEq(US.Status(scan, { itemKey = { itemID = 77 }, unitPrice = 15 }), "unknown", "not scanned yet")
	US.MarkNoData(scan, { itemID = 77 })
	AssertEq(US.Status(scan, { itemKey = { itemID = 77 }, unitPrice = 15 }), "nodata", "given up on is its own state")
	AssertEq(US.HasOutcome(scan), true, "a given-up item is an outcome")
	local _, _, unknown, nodata = US.Summary(scan, { { itemKey = { itemID = 77 }, unitPrice = 15 } })
	AssertEq(unknown, 0, "not counted as not scanned")
	AssertEq(nodata, 1, "counted as no data")
	US.Record(scan, { itemID = 77 }, { { price = 20 } })
	AssertEq(US.Status(scan, { itemKey = { itemID = 77 }, unitPrice = 15 }), "cheapest", "a later priced read replaces no data")
end)

Test("UndercutScan: an answer belongs to its entry by item key (or item id for commodity events)", function()
	local US = Agio.MODULES.UndercutScan
	local scan = US.New()
	US.Build(scan, { { itemKey = { itemID = 300, itemLevel = 0, itemSuffix = 0 } } })
	local entry = US.Next(scan)
	AssertEq(US.Answers(entry, nil), true, "an event without argument is accepted (the watchdog bounds it)")
	AssertEq(US.Answers(entry, { itemID = 300, itemLevel = 0, itemSuffix = 0 }), true, "the same key")
	AssertEq(US.Answers(entry, { itemID = 300, itemLevel = 35, itemSuffix = 0 }), false, "another level is another item")
	AssertEq(US.Answers(entry, { itemID = 301, itemLevel = 0, itemSuffix = 0 }), false, "another item")
	AssertEq(US.Answers(entry, 300), true, "a commodity event carries the item id")
	AssertEq(US.Answers(entry, 301), false, "a commodity event of another item")
end)

Test("UndercutScan: the summary and the notice counts follow the states", function()
	local US = Agio.MODULES.UndercutScan
	local scan = US.New()
	local rows = {
		{ itemKey = { itemID = 1 }, unitPrice = 50 },
		{ itemKey = { itemID = 2 }, unitPrice = 50 },
		{ itemKey = { itemID = 3 }, unitPrice = 50 },
	}
	US.Build(scan, rows)
	US.Next(scan)
	US.Record(scan, { itemID = 1 }, { { price = 40 } })
	US.Next(scan)
	US.MarkNoData(scan, { itemID = 2 })
	local scanned, unread = US.Counts(scan)
	AssertEq(scanned, 1, "one item with a price")
	AssertEq(unread, 2, "two items without a price (one not reached yet)")
	local undercut, cheapest, unknown, nodata = US.Summary(scan, rows)
	AssertEq(undercut, 1, "item 1 is undercut")
	AssertEq(cheapest, 0, "no cheapest")
	AssertEq(unknown, 1, "item 3 is not reached")
	AssertEq(nodata, 1, "item 2 has no data")
end)


Test("HubSettings: preferences are the page keys; navigation keys never re-render the Hub", function()
	local HS = Agio.UI.HubSettings
	AssertTrue(HS.IsPreference("profHubAHFeePct"), "the AH cut is a preference")
	AssertTrue(HS.IsPreference("profHubMinDataAgeDays"), "the max data age is a preference")
	AssertTrue(HS.IsPreference("profHubPriceMode"), "the advisor price mode is a preference")
	AssertTrue(not HS.IsPreference("profHubTab"), "the saved tab is navigation, not a preference")
	AssertTrue(not HS.IsPreference("profHubView"), "the saved view is navigation, not a preference")
	AssertTrue(not HS.IsPreference("profHubProfession"), "the selected profession is not a preference")
	AssertTrue(not HS.IsPreference("profHubSortKey"), "the sort is not a preference")
end)

Test("HubSettings: segmented values are coerced to the row's own type", function()
	local HS = Agio.UI.HubSettings
	local cut = nil
	for _, sec in ipairs(HS.SECTIONS) do
		for _, row in ipairs(sec.rows) do
			if row.key == "profHubAHFeePct" then cut = row end
		end
	end
	AssertEq(HS.Coerce(cut, "10"), 10, "a dropdown string becomes the number")
	AssertEq(HS.Coerce(cut, 7), cut.default, "an unknown value falls back to the default")
	AssertEq(HS.Label(cut, 10), "10 %", "the suffix is part of the label, as the prototype writes it")
	AssertEq(cut.kind, "seg", "the cut is a segmented control")
end)

-- =========================================================================
-- 49. Professions preferences change the computed result (AH cut, max data age, hide at max).
--     Item ids 7301-7460 are fixtures of this section.
-- =========================================================================
local function ResetPriceFixtures()
	local H = Agio.History365
	_G.AgioHistoryStore = nil
	H.ResetLRU()
	Agio.MarketProvider.ResetForTests()
	return H
end

local function Schematic(outputItemID, reagents)
	return {
		recipeID = 7000 + outputItemID,
		name = "Receta " .. tostring(outputItemID),
		outputItemID = outputItemID,
		outputQty = 1,
		reagents = reagents,
	}
end

Test("Money.NetAfterCut: the cut percent is a parameter and 5 % stays the default", function()
	AssertEq(Agio.Money.NetAfterCut(10000), 9500, "default is 5 %")
	AssertEq(Agio.Money.NetAfterCut(10000, 10), 9000, "10 % cut")
	AssertEq(Agio.Money.NetAfterCut(99, 10), 90, "99 - floor(99 * 10 / 100) == 90")
	AssertEq(Agio.Money.NetAfterCut(100, 15), 85, "15 % neutral cut on 100c == 85")
	AssertEq(Agio.Money.NetAfterCut(10000, 0), 10000, "0 % cut keeps everything")
	AssertEq(Agio.Money.NetAfterCut(10000, 150), 0, "the cut is capped at 100 %")
end)

Test("CraftMath.PlanHidden: at max skill the guide plan collapses only when 'hide at max' is on", function()
	local M = Agio.MODULES.CraftMath
	AssertEq(M.PlanHidden(300, 300, true), true, "at max with the preference on")
	AssertEq(M.PlanHidden(300, 300, false), false, "at max with the preference off keeps the plan")
	AssertEq(M.PlanHidden(299, 300, true), false, "one point below max keeps the plan")
	AssertEq(M.PlanHidden(300, 0, true), false, "unknown max never hides the plan")
end)

Test("Profit rules: sale at the market value, reagents at the cheaper of the NPC price and the market", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7301", 2000, 2000, 2000, today) -- reagent an NPC sells: AH 2000c
	H.RecordSnapshot("i:7303", 100, 100, 100, today) -- reagent an NPC sells for MORE than the AH
	H.RecordSnapshot("i:7302", 8000, 10000, 10000, today) -- output: lowest 8000c, market 10000c
	Agio.VendorItems.Record(7301, 500, 1, false)
	Agio.VendorItems.Record(7303, 900, 1, false)
	local sch = Schematic(7302, {
		{ itemID = 7301, itemKey = "i:7301", qty = 2, name = "Reactivo" },
		{ itemID = 7303, itemKey = "i:7303", qty = 1, name = "Reactivo caro" },
	})
	local CP = Agio.MODULES.CraftProfit

	local r = CP.EvaluateRecipe(7302, sch, {})
	AssertEq(r.reagents[1].unitCost, 500, "an NPC reagent cheaper than the market is costed at the NPC price")
	AssertEq(r.reagents[2].unitCost, 100, "when the market is cheaper than the NPC price the market value is the cost")
	AssertEq(r.reagents[2].costSource, "ah", "and it is tagged as an auction cost")
	AssertEq(r.outputValue, 10000, "the product is valued at the market value (the default mode)")
	AssertEq(r.saleChannel, "auction", "a market sale uses the auction channel")
	AssertEq(r.profit, 9500 - (2 * 500 + 100), "profit = market net of the cut - cheapest reagent costs")

	-- No AH data at all: the NPC sell price is the last resort and carries no AH cut.
	StubVendorPrices({ [7304] = { sell = 3000 } })
	local sch2 = Schematic(7304, { { itemID = 7301, itemKey = "i:7301", qty = 2, name = "Reactivo" } })
	local npcSale = CP.EvaluateRecipe(7304, sch2, {})
	AssertEq(npcSale.outputValue, 3000, "with no market value the output falls back to the NPC sell price")
	AssertEq(npcSale.saleChannel, "npc", "the NPC channel is reported")
	AssertEq(npcSale.profit, 3000 - 2 * 500, "an NPC sale has no AH cut")
	AssertEq(CP.EvaluateRecipe(7302, sch, { source = "vendor" }).outputValue, 10000, "a legacy source option is ignored")
end)

-- Hub names: the client first, then the item catalog, then the placeholder. Placeholders are never cached.
Test("HubNames: an uncached item takes its name from the item catalog, in the client language", function()
	local HN = Agio.MODULES.HubNames
	HN.ResetForTests()
	local savedCItem = _G.C_Item
	local requests = 0
	_G.C_Item = {
		GetItemInfo = function() return nil end,
		RequestLoadItemDataByID = function() requests = requests + 1 end,
	}
	SeedItemCatalog({ [987654] = StoredItem("Hubnames Test Catalog Ore") })
	local ok, err = pcall(function()
		AssertEq(HN.Name(987654), "Hubnames Test Catalog Ore", "catalog name as the client language stores it")
		AssertEq(HN.IsPlaceholder(HN.Name(987654)), false, "a catalog name is not a placeholder")
		AssertEq(requests, 0, "a catalog hit needs no client request")
	end)
	Agio.ItemCatalog.ResetForTests()
	_G.C_Item = savedCItem
	HN.ResetForTests()
	assert(ok, err)
end)

Test("HubNames: with no data at all the placeholder is used, the client is asked once, and a later name replaces it", function()
	local HN = Agio.MODULES.HubNames
	HN.ResetForTests()
	local savedCItem = _G.C_Item
	local requests = 0
	local name = nil
	_G.C_Item = {
		GetItemInfo = function() return name end,
		RequestLoadItemDataByID = function() requests = requests + 1 end,
	}
	local ok, err = pcall(function()
		AssertEq(HN.Name(987655), "?", "nothing knows the item: placeholder")
		AssertEq(HN.Name(987655), "?", "still a placeholder on the next render")
		AssertEq(requests, 2, "the client is asked once by the catalog (Get) and once by the item name read, not again on the next render")
		name = "Objeto Real Tardio"
		AssertEq(HN.Name(987655), "Objeto Real Tardio", "the late client name is used, the placeholder was not cached")
		name = nil
		AssertEq(HN.Name(987655), "Objeto Real Tardio", "a resolved name is kept")
		AssertEq(HN.Icon(987655), nil, "no instant data, no icon")
	end)
	_G.C_Item = savedCItem
	HN.ResetForTests()
	assert(ok, err)
end)

-- Hub grids: Coste | Ganancia | Venta. The data layer reports the sale channel and the signed gain.
Test("Money columns: NPC channel pays the vendor price with no AH cut", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7321", 2000, 2000, 2000, today)
	StubVendorPrices({ [7322] = { sell = 3000 } })
	local sch = Schematic(7322, { { itemID = 7321, itemKey = "i:7321", qty = 1, name = "Reactivo" } })
	local ev = Agio.MODULES.CraftProfit.EvaluateRecipe(7322, sch, { source = "vendor" })
	AssertEq(ev.saleChannel, "npc", "channel npc")
	AssertEq(ev.netRevenue, 3000, "no cut on an NPC sale")
	AssertEq(ev.profit, 3000 - ev.craftCost, "Ganancia = net sale - Coste")
end)

Test("Money columns: no sale price gives channel nil, Ganancia = -Coste", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7331", 2000, 2000, 2000, today)
	local sch = Schematic(7330, { { itemID = 7331, itemKey = "i:7331", qty = 1, name = "Reactivo sin salida" } })
	local ev = Agio.MODULES.CraftProfit.EvaluateRecipe(7330, sch, { source = "agio" })
	AssertEq(ev.saleChannel, nil, "no sale price, no channel (the grid shows -)")
	AssertEq(ev.netRevenue, 0, "no sale, no revenue")
	AssertEq(ev.craftCost, 2000, "Coste is the reagent price")
	AssertEq(ev.profit, -2000, "Ganancia is -Coste when nothing sells")
end)

Test("Money columns: a loss keeps its negative sign and the AH cut applies to auction sales", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7341", 2000, 2000, 2000, today)
	H.RecordSnapshot("i:7340", 1000, 1000, 1000, today)
	local sch = Schematic(7340, { { itemID = 7341, itemKey = "i:7341", qty = 1, name = "Reactivo caro" } })
	local ev = Agio.MODULES.CraftProfit.EvaluateRecipe(7340, sch, { source = "agio" })
	AssertEq(ev.saleChannel, "auction", "channel auction")
	AssertEq(ev.netRevenue, 950, "5 % AH cut on 1000")
	AssertEq(ev.profit, -1050, "a loss is the negative amount")
end)

Test("Money columns: sorting by Ganancia uses the signed number", function()
	local M = Agio.MODULES.CraftMath
	local rows = {
		{ name = "b", gain = 500 }, { name = "a", gain = -1050 }, { name = "c", gain = 8500 }, { name = "d", gain = -2000 },
	}
	local desc = M.SortRowsByGain(rows, true)
	AssertEq(desc[1].gain, 8500, "largest gain first")
	AssertEq(desc[2].gain, 500, "then the small gain")
	AssertEq(desc[3].gain, -1050, "then the loss")
	AssertEq(desc[4].gain, -2000, "the largest loss last")
	local asc = M.SortRowsByGain(rows, false)
	AssertEq(asc[1].gain, -2000, "ascending starts at the largest loss")
	AssertEq(#rows, 4, "the input is not reordered")
	AssertEq(rows[1].name, "b", "input order kept")
end)

Test("Max data age: older prices are excluded from the craft profit; changing N changes the result", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7311", 2000, 2000, 2000, today - 10) -- 10 days old
	H.RecordSnapshot("i:7312", 10000, 10000, 10000, today)
	local sch = Schematic(7312, { { itemID = 7311, itemKey = "i:7311", qty = 1, name = "Hierba vieja" } })
	local CP = Agio.MODULES.CraftProfit

	local strict = CP.EvaluateRecipe(7312, sch, { maxAgeDays = 7 })
	AssertEq(strict.stale, true, "a 10-day-old price is flagged stale at 7 days")
	AssertEq(strict.complete, false, "the stale reagent is excluded, so the craft is not complete")

	local loose = CP.EvaluateRecipe(7312, sch, { maxAgeDays = 30 })
	AssertEq(loose.stale, false, "the same price is fresh at 30 days")
	AssertEq(loose.complete, true, "complete when the price is allowed")
	AssertEq(loose.profit, 7500, "profit 9500 - 2000")

	local unlimited = CP.EvaluateRecipe(7312, sch)
	AssertEq(unlimited.profit, 7500, "without a limit the price is used")
end)

Test("AH cut percent: 10 % lowers the net and the profit of a craft; 5 % is the default", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7321", 2000, 2000, 2000, today)
	H.RecordSnapshot("i:7322", 10000, 10000, 10000, today)
	local sch = Schematic(7322, { { itemID = 7321, itemKey = "i:7321", qty = 1, name = "Hierba" } })
	local CP = Agio.MODULES.CraftProfit

	local default = CP.EvaluateRecipe(7322, sch)
	AssertEq(default.netRevenue, 9500, "default net 9500")
	AssertEq(default.profit, 7500, "default profit 7500")

	local ten = CP.EvaluateRecipe(7322, sch, { cutPct = 10 })
	AssertEq(ten.netRevenue, 9000, "10 % net 9000")
	AssertEq(ten.profit, 7000, "10 % profit 7000")

	local M = Agio.MODULES.CraftMath
	AssertEq(M.EvaluateSale({ materialsCost = 2000, outputQty = 1, unitSalePrice = 10000, hours = 8 }).net, 9500, "sale default cut 5 %")
	AssertEq(M.EvaluateSale({ materialsCost = 2000, outputQty = 1, unitSalePrice = 10000, hours = 8, cutRate = 0.10 }).net, 9000, "sale 10 % cut")
end)

Test("CraftProfit: owned reagents are costed at the market price", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	H.RecordSnapshot("i:7331", 2000, 2000, 2000, today)
	H.RecordSnapshot("i:7332", 10000, 10000, 10000, today)
	local sch = Schematic(7332, { { itemID = 7331, itemKey = "i:7331", qty = 2, name = "Reactivo propio" } })
	local CP = Agio.MODULES.CraftProfit

	local market = CP.EvaluateRecipe(7332, sch, { owned = { [7331] = 2 } })
	AssertEq(market.craftCost, 4000, "market: owned reagents at market price (2 * 2000)")
	AssertEq(market.profit, 5500, "market profit 9500 - 4000")
end)

Test("HubPrices.Auction: market by default, the latest lowest in min mode, old samples excluded", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	local HP = Agio.MODULES.HubPrices
	H.RecordSnapshot("i:7451", 8000, 10000, 10000, today)
	AssertEq(HP.Auction("i:7451").copper, 10000, "the default mode reads the market value")
	AssertEq(HP.Auction("i:7451", { priceMode = "min" }).copper, 8000, "min mode reads the latest lowest")
	H.RecordSnapshot("i:7452", nil, 9000, 0, today)
	AssertEq(HP.Auction("i:7452").copper, 9000, "the market is the value when the minimum is missing")
	H.RecordSnapshot("i:7453", 5000, 5000, 5000, today - 10)
	local old = HP.Auction("i:7453", { maxAgeDays = 7, nowDay = today })
	AssertEq(old.copper, 0, "a sample older than the limit is excluded")
	AssertEq(old.stale, true, "and flagged stale")
	H.ResetLRU()
end)

Test("DB-only evaluation (no open profession window): the AH cut changes the profit", function()
	local H = ResetPriceFixtures()
	local today = H.TodayKey()
	local CM = Agio.MODULES.CraftMath
	local CP = Agio.MODULES.CraftProfit
	-- A one-recipe generated DB (the shape of the bundled data): the evaluation runs without the client.
	local savedDB = Agio.PROF_DB
	Agio.PROF_DB = { RecipeData = { [9301] = { skillLine = 171, reagents = { { itemID = 7331, quantity = 2 } }, output = { itemID = 7332, quantity = 1 } } } }
	local chosen = nil
	for spellID, rec in pairs(Agio.PROF_DB.RecipeData) do
		local row = CM.NormalizeRecipe(spellID, rec)
		if row and row.outputItemID and row.outputItemID > 0 and #row.reagents > 0 then
			chosen = { spellID = spellID, row = row }
			break
		end
	end
	AssertTrue(chosen ~= nil, "the generated DB has a recipe with reagents")
	H.RecordSnapshot("i:" .. tostring(chosen.row.outputItemID), 10000, 10000, 10000, today)
	for _, r in ipairs(chosen.row.reagents) do
		H.RecordSnapshot("i:" .. tostring(r.itemID), 100, 100, 100, today)
	end
	local five = CP.EvaluateProfessionRecipe(chosen.row.professionID, chosen.spellID, { cutPct = 5 })
	local ten = CP.EvaluateProfessionRecipe(chosen.row.professionID, chosen.spellID, { cutPct = 10 })
	Agio.PROF_DB = savedDB
	AssertTrue(five ~= nil and ten ~= nil, "DB evaluation exists")
	AssertEq(five.outputValue, 10000 * chosen.row.outputQty, "the output is valued at the AH price")
	AssertEq(five.netRevenue - ten.netRevenue, 500, "10 % instead of 5 % keeps 500c less per 10000c")
	AssertEq(five.profit - ten.profit, 500, "so the profit is 500c lower")
end)

Test("Advisor price rules: the Professions page fee and data age reach the price options and the price rules", function()
	local Cfg = Agio.Config
	Cfg.Set("profHubAHFeePct", 10)
	Cfg.Set("profHubMinDataAgeDays", 3)
	local opts = Agio.MODULES.AdvisorModel.PriceOptions()
	AssertEq(opts.cutPct, 10, "fee percent reaches the price options")
	AssertEq(opts.maxAgeDays, 3, "max data age reaches the price options")
	local prefs = Agio.MODULES.HubPrices.Prefs(opts)
	AssertEq(prefs.cutPct, 10, "fee percent reaches the price rules")
	AssertEq(prefs.maxAgeDays, 3, "max data age reaches the price rules")
	Cfg.Set("profHubAHFeePct", 0)
	Cfg.Set("profHubMinDataAgeDays", 7)
end)

-- =========================================================================
-- Account Characters Registry (Agio.Characters)
-- =========================================================================
Test("Characters: RegisterCurrent, GetAll, GetAlts and Remove", function()
	local savedName, savedRealm, savedFaction, savedClass, savedLevel =
		_G.UnitName, _G.GetRealmName, _G.UnitFactionGroup, _G.UnitClass, _G.UnitLevel

	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()

	_G.UnitName = function() return "Arthas" end
	_G.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
	_G.UnitFactionGroup = function() return "Alliance" end
	_G.UnitClass = function() return "Paladin", "PALADIN" end
	_G.UnitLevel = function() return 60 end

	local ok, err = pcall(function()
		local me = Agio.Characters.RegisterCurrent()
		AssertTrue(me ~= nil, "RegisterCurrent creates current character")
		AssertEq(me.name, "Arthas", "current name")
		AssertEq(me.realmKey, "pve", "ruleset realm normalized to pve")
		AssertEq(me.faction, "Alliance", "current faction")
		AssertEq(me.class, "PALADIN", "current class")
		AssertEq(me.level, 60, "current level")

		-- Other characters already in the current account registry.
		Agio.db.accountCharacters["Jaina@pve"] = { name = "Jaina", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", faction = "Alliance", class = "MAGE", level = 58, seen = 500 }
		Agio.db.accountCharacters["Thrall@pve"] = { name = "Thrall", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", faction = "Horde", class = "SHAMAN", level = 60, seen = 400 }
		Agio.db.accountCharacters["Uther@pve"] = { name = "Uther", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", seen = 100 }
		Agio.db.accountCharacters["Malfurion@pve"] = { name = "Malfurion", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", class = "DRUID", level = 60, seen = 300 }

		local all = Agio.Characters.GetAll()
		AssertEq(#all, 5, "GetAll returns 5 account characters")

		local alts = Agio.Characters.GetAlts({ sameRealm = true, sameFaction = true })
		AssertEq(#alts, 1, "GetAlts(sameRealm, sameFaction) excludes self, Horde and the character without a faction")
		AssertEq(alts[1].name, "Jaina", "Jaina is the matching Alliance alt")

		local found = Agio.Characters.GetAll({ search = "malf" })
		AssertEq(#found, 1, "search filter finds Malfurion")
		AssertEq(found[1].name, "Malfurion", "matched name is Malfurion")

		AssertEq(Agio.Characters.Remove("Jaina@pve"), true, "Remove deletes Jaina@pve")
		AssertEq(Agio.db.accountCharacters["Jaina@pve"], nil, "the record is gone from the registry")
		AssertEq(#Agio.Characters.GetAll(), 4, "count decreases to 4 after Remove")
		AssertEq(Agio.Characters.Remove("NoSuchChar@pve"), false, "Remove returns false for unknown key")
	end)

	_G.UnitName, _G.GetRealmName, _G.UnitFactionGroup, _G.UnitClass, _G.UnitLevel =
		savedName, savedRealm, savedFaction, savedClass, savedLevel
	assert(ok, err)
end)

-- =========================================================================
-- Hidden Sell Items (Config.HideSellItem / UnhideSellItem)
-- =========================================================================
Test("Config hidden Sell items: HideSellItem, IsSellItemHidden, GetHiddenSellItems and UnhideSellItem", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()

	AssertEq(Agio.Config.IsSellItemHidden(2589), false, "not hidden initially")
	AssertEq(#Agio.Config.GetHiddenSellItems(), 0, "empty hidden list initially")

	AssertEq(Agio.Config.HideSellItem(2589, "Paño de lino"), true, "HideSellItem succeeds")
	AssertEq(Agio.Config.HideSellItem(4306, "Paño de seda"), true, "HideSellItem second item succeeds")
	AssertEq(Agio.Config.IsSellItemHidden(2589), true, "2589 is hidden")
	AssertEq(Agio.Config.IsSellItemHidden(4306), true, "4306 is hidden")
	AssertEq(#Agio.Config.GetHiddenSellItems(), 2, "2 hidden items listed")

	AssertEq(Agio.Config.UnhideSellItem(2589), true, "UnhideSellItem removes 2589")
	AssertEq(Agio.Config.IsSellItemHidden(2589), false, "2589 no longer hidden")
	AssertEq(Agio.Config.UnhideSellItem(2589), false, "UnhideSellItem returns false when already visible")
	AssertEq(#Agio.Config.GetHiddenSellItems(), 1, "1 hidden item remains")

	AssertEq(Agio.Config.UnhideSellItem(4306), true, "UnhideSellItem removes 4306")
	AssertEq(Agio.Config.IsSellItemHidden(4306), false, "4306 restored")
	AssertEq(#Agio.Config.GetHiddenSellItems(), 0, "hidden list empty after the last restore")
end)

-- =========================================================================
-- Sniper engine over C_AuctionHouse (browse -> candidates -> offers) and its Full Scan exclusion
-- =========================================================================
Test("Sniper engine scans through the AH bridge, lists only offers under the threshold and blocks Full Scan", function()
	local Engine = Agio.MODULES.SniperEngine
	local origQuery, origGate, origApi = {}, {}, {}
	local patched = {
		{ Agio.AH.Api, origApi, { "IsAvailable" } },
		{ Agio.AH.Gate, origGate, { "IsAHOpen", "IsBusy", "IsReadyToSend" } },
		{ Agio.AH.Query, origQuery, { "GetCategories", "Browse", "GetBrowseItems", "SearchItem", "SearchOwner", "GetSearchOffers" } },
	}
	local origPrice, origEvents, origCreate = Agio.PriceEngine, Agio.Events, _G.CreateFrame
	local origOpenHouse = Agio.AH.GetOpenHouseKey
	OnCleanup(function()
		Agio.PriceEngine, Agio.AH.GetOpenHouseKey = origPrice, origOpenHouse
	end)
	Agio.AH.GetOpenHouseKey = function() return "neutral" end
	local handlers, tick = {}, nil
	Agio.Events = {
		RegisterWoWEvent = function(name, fn) handlers[name] = fn end,
		On = origEvents.On,
		Emit = origEvents.Emit,
	}
	_G.CreateFrame = function()
		return { SetScript = function(_, _, fn) tick = fn end }
	end
	local itemKey = { itemID = 777 }
	local sent = {}
	for _, p in ipairs(patched) do
		for _, name in ipairs(p[3]) do p[2][name] = p[1][name] end
	end
	local fake = {
		IsAvailable = function() return true end,
		IsAHOpen = function() return true end,
		IsBusy = function() return false end,
		IsReadyToSend = function() return true end,
		GetCategories = function() return { { id = "1", name = "Hierbas", filters = {} } } end,
		Browse = function(q, flt) sent[#sent + 1] = "browse" return true end,
		GetBrowseItems = function()
			return {
				{ id = 777, key = "i:777", itemKey = itemKey, name = "Barato", quality = 1, icon = 1, isCommodity = true, minPrice = 50 },
				{ id = 888, key = "i:888", itemKey = { itemID = 888 }, name = "Caro", quality = 1, icon = 1, isCommodity = true, minPrice = 95 },
			}
		end,
		SearchItem = function(k) sent[#sent + 1] = "search:" .. tostring(k.itemID) return true end,
		SearchOwner = function() return "sniper" end,
		GetSearchOffers = function()
			return {
				{ id = 1, auctionID = 11, price = 50, qty = 20, isMine = false, isMarket = true },
				{ id = 2, auctionID = 12, price = 90, qty = 5, isMine = false, isMarket = true },
				{ id = 3, auctionID = 13, price = 40, qty = 5, isMine = true, seller = "Tú" },
			}, true
		end,
	}
	for _, p in ipairs(patched) do
		for _, name in ipairs(p[3]) do p[1][name] = fake[name] end
	end
	Agio.PriceEngine = {
		GetPrice = function() return { typical = 100 } end,
		GetReference = function() return 100, 0, "typical" end,
		GetMarketValue = function() return 100, 0 end,
		GetUsualPrice = function() return nil, 0 end,
	}
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.Config.Set("sniperCategories", { ["1"] = true })
	local clock = 0
	local origGetTime = _G.GetTime
	_G.GetTime = function() return clock end

	local ok = Engine.Start()
	AssertEq(ok, true, "Start succeeds with the bridge available")
	AssertEq(Engine.IsActive(), true, "engine is active after Start")
	tick(nil, 1)
	AssertEq(sent[1], "browse", "first step sends the browse query")
	handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]()
	tick(nil, 1)
	AssertEq(sent[2], "search:777", "only the item under 80% of market is searched")
	handlers["COMMODITY_SEARCH_RESULTS_UPDATED"]()
	local groups = Engine.GetGroups()
	AssertEq(#groups, 1, "one group listed")
	AssertEq(#groups[1].auctions, 1, "only the 50c offer is under the threshold (90c is above 80%, own auction ignored)")
	AssertEq(groups[1].auctions[1].unitPrice, 50, "listed offer price")
	AssertEq(groups[1].auctions[1].count, 20, "listed offer quantity")

	-- Full Scan is refused while the Sniper runs.
	local canScan, reason = Agio.AuctionScanner.CanFullScan()
	AssertEq(canScan, false, "Full Scan blocked while the Sniper is active")
	AssertEq(reason, "sniper", "block reason is sniper")

	Engine.Stop("test")
	AssertEq(Engine.IsActive(), false, "engine inactive after Stop")
	local offer = Engine.ToOffer(groups[1].auctions[1])
	AssertEq(offer.isCommodity, true, "offer keeps the commodity flag for the shared buy flow")
	AssertEq(offer.price, 50, "offer unit price")
	Engine.ClearResults()

	for _, p in ipairs(patched) do
		for _, name in ipairs(p[3]) do p[1][name] = p[2][name] end
	end
	Agio.PriceEngine, Agio.Events, _G.CreateFrame, _G.GetTime = origPrice, origEvents, origCreate, origGetTime
end)

Test("Sniper offer limit: lots crowded near the best price hide an item of any kind when more than N; exactly N shows; 0 never hides", function()
	local Engine = Agio.MODULES.SniperEngine
	local origDB = _G.AgioDB
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.Config.Set("sniperCategories", {})
	Agio.Config.Set("sniperMaxCrowdLots", 10)
	local function Result(itemID, auctionID, pct, commodity)
		return {
			key = "i:" .. itemID .. ":a:" .. auctionID, itemKeyStr = "i:" .. itemID, itemKey = { itemID = itemID },
			itemID = itemID, id = itemID, isCommodity = commodity == true, auctionID = auctionID,
			name = "Objeto " .. itemID, quality = 2, icon = 1, count = 1, unitPrice = pct, buyout = pct,
			typical = 100, pctMarket = pct, estProfit = 100 - pct, owner = "", category = "Armas", stale = false,
		}
	end
	local function Lots(itemID, n, commodity)
		local list = {}
		for i = 1, n do
			list[i] = Result(itemID, i, 30 + (i - 1) * 0.5, commodity) -- 30 to 34.5: all inside the 5-point band
		end
		return list
	end
	local ok, err = pcall(function()
		Engine.SetResultsForTests(Lots(900, 10, false))
		Agio.Config.Set("sniperMaxCrowdLots", 10)
		AssertEq(#Engine.GetGroups(), 1, "exactly 10 lots within 5 points show the item at N = 10")
		Agio.Config.Set("sniperMaxCrowdLots", 9)
		AssertEq(#Engine.GetGroups(), 0, "10 lots are more than 9: hidden")
		Agio.Config.Set("sniperMaxCrowdLots", 11)
		AssertEq(#Engine.GetGroups(), 1, "11 as the limit keeps the 10-lot item")
		Agio.Config.Set("sniperMaxCrowdLots", 0)
		AssertEq(#Engine.GetGroups(), 1, "0 turns the filter off")

		Engine.SetResultsForTests(Lots(901, 4, false))
		Agio.Config.Set("sniperMaxCrowdLots", 5)
		AssertEq(#Engine.GetGroups(), 1, "4 lots with a limit of 5 are shown")
		Agio.Config.Set("sniperMaxCrowdLots", 4)
		AssertEq(#Engine.GetGroups(), 1, "4 lots at a limit of 4 show: exactly N shows")
		Agio.Config.Set("sniperMaxCrowdLots", 3)
		AssertEq(#Engine.GetGroups(), 0, "4 lots are more than 3: hidden")

		Engine.SetResultsForTests(Lots(902, 20, true))
		Agio.Config.Set("sniperMaxCrowdLots", 3)
		AssertEq(#Engine.GetGroups(), 0, "a commodity counts too: 20 lots hide it at N = 3")
	end)
	Engine.ResetForTests()
	Engine.ClearResults()
	Agio.Config.Set("sniperMaxCrowdLots", 10)
	_G.AgioDB = origDB
	if not ok then error(err, 0) end
end)

Test("Sniper purchase: a buy never pauses the scan; it waits its turn and goes on; only Stop ends it", function()
	local Engine = Agio.MODULES.SniperEngine
	local origAvailable, origOpen, origCreate = Agio.AH.Api.IsAvailable, Agio.AH.Gate.IsAHOpen, _G.CreateFrame
	Agio.AH.Api.IsAvailable = function() return true end
	Agio.AH.Gate.IsAHOpen = function() return true end
	_G.CreateFrame = function() return { SetScript = function() end } end
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local ok, err = pcall(function()
		AssertEq(Engine.Start(), true, "the Sniper starts")
		AssertEq(Engine.IsActive(), true, "the scan runs")
		local auction = { key = "a:91", auctionID = 91, itemID = 1, count = 1 }
		Engine.BeginBuy()
		AssertEq(Engine.IsActive(), true, "the first attempt does not pause the scan")
		Engine.BeginBuy()
		AssertEq(Engine.IsActive(), true, "a second attempt does not pause it either")
		Engine.EndBuy(auction, false)
		AssertEq(Engine.IsActive(), true, "the first attempt ends: the scan is still active")
		Engine.EndBuy(auction, false)
		AssertEq(Engine.IsActive(), true, "the last attempt ends without a purchase: the scan is still active")
		local st = Engine.GetState()
		AssertEq(st, "WAIT_READY", "the scan is ready for its next step, never paused")
		Engine.BeginBuy()
		Engine.Stop("test")
		AssertEq(Engine.IsActive(), false, "a Stop ends the scan")
		Engine.EndBuy(auction, false)
		AssertEq(Engine.IsActive(), false, "a purchase end after Stop does not revive it")
	end)
	Engine.Stop("test")
	Agio.AH.Api.IsAvailable, Agio.AH.Gate.IsAHOpen, _G.CreateFrame = origAvailable, origOpen, origCreate
	if not ok then error(err, 0) end
end)

-- =========================================================================
-- Profit advisor model: known vs all recipes, rows from the craft tree, sort order
-- =========================================================================
Test("Advisor model: known/all recipe ids, rows with flattened sub-recipes, profit sort", function()
	local Model = Agio.MODULES.AdvisorModel
	local CP = Agio.MODULES.CraftProfit
	local origApi, origTree = _G.C_TradeSkillUI, CP.BuildCraftTree
	_G.C_TradeSkillUI = {
		GetAllRecipeIDs = function() return { 11, 12, 13 } end,
		GetRecipeInfo = function(id) return { learned = id ~= 13 } end,
	}
	AssertEq(#Model.RecipeIDs(false), 2, "known recipes skip the unlearned one")
	AssertEq(#Model.RecipeIDs(true), 3, "all recipes list every id")

	local trees = {
		[11] = { name = "Barra", outputItemID = 1, outputQty = 1, craftCost = 100, outputValue = 300, profit = 185, complete = true,
			reagents = { { name = "Mena", itemID = 5, qty = 2, totalCost = 60, bestSource = "craft",
				children = { { name = "Carbon", itemID = 6, qty = 1, totalCost = 20, bestSource = "ah" } } } } },
		[12] = { name = "Yelmo", outputItemID = 2, outputQty = 1, craftCost = 500, outputValue = 400, profit = -120, complete = true, reagents = {} },
		[13] = { name = "Sin precio", outputItemID = 3, outputQty = 1, craftCost = 50, outputValue = 0, profit = -50, complete = false, reagents = {} },
	}
	CP.BuildCraftTree = function(id) return trees[id] end
	local rows = {}
	for _, id in ipairs({ 13, 12, 11 }) do
		rows[#rows + 1] = Model.BuildRow(id)
	end
	Model.SortRows(rows)
	AssertEq(rows[1].name, "Barra", "most profitable first")
	AssertEq(rows[2].name, "Yelmo", "a loss comes after the profit")
	AssertEq(rows[3].name, "Sin precio", "a recipe without a sale price goes last")
	AssertEq(#rows[1].lines, 2, "the sub-recipe materials are flattened under their parent")
	AssertEq(rows[1].lines[2].depth, 1, "the sub-material is one level deeper")
	AssertEq(rows[1].lines[1].source, "craft", "the source tag comes from the tree")
	local opts = Model.PriceOptions()
	AssertEq(opts.source, nil, "there is no price source preference")

	CP.BuildCraftTree = origTree
	_G.C_TradeSkillUI = origApi
end)

Test("Professions page (live): only the preferences the advisor reads", function()
	local HS = Agio.UI.HubSettings
	local keys = {}
	for _, sec in ipairs(HS.SECTIONS) do
		for _, row in ipairs(sec.rows) do
			if row.key then keys[#keys + 1] = row.key end
		end
	end
	table.sort(keys)
	AssertEq(table.concat(keys, ","), "profHubAHFeePct,profHubMinDataAgeDays,profHubOpenWithProfession,profHubPriceMode", "AH cut, open with the profession, data age and advisor price mode (no price source)")
	for _, key in ipairs(keys) do
		AssertEq(Agio.Config.Get(key) ~= nil, true, key .. " has a default in Config")
	end
	AssertEq(Agio.Config.Get("profHubAutoOpen"), nil, "the Hub's auto-open default is gone")
end)

-- =========================================================================
-- Vendor items: only what an NPC really sells has a buy price
-- =========================================================================
Test("VendorItems: static list and learned merchant items", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local V = Agio.VendorItems
	AssertEq(V.GetBuyPrice(2880), 100, "Weak Flux is sold by NPCs (static list)")
	AssertEq(V.GetBuyPrice("i:3371"), 4, "Empty Vial by item key")
	AssertEq(V.GetBuyPrice(2841), nil, "Copper Bar is crafted, no NPC sells it")
	AssertEq(V.IsSold(2589), false, "Linen Cloth is not sold by NPCs")

	AssertEq(V.Record(99001, 1200, 4, false), true, "a stack of 4 for 12s")
	AssertEq(V.GetBuyPrice(99001), 300, "the unit price is the stack price divided by the quantity")
	AssertEq(V.IsLearned(99001), true, "learned from a merchant")
	AssertEq(V.Record(99002, 5000, 1, true), false, "token-priced items are ignored")
	AssertEq(V.Record(99003, 0, 1, false), false, "free items are ignored")

	-- A merchant window read: legacy API stubs.
	local saved = { _G.GetMerchantNumItems, _G.GetMerchantItemInfo, _G.GetMerchantItemLink, _G.C_MerchantFrame }
	_G.C_MerchantFrame = nil
	_G.GetMerchantNumItems = function() return 2 end
	_G.GetMerchantItemInfo = function(i)
		if i == 1 then return "Hilo", 1, 100, 1, -1, true, false end
		return "Item de honor", 1, 9999, 1, -1, true, true
	end
	_G.GetMerchantItemLink = function(i) return "|cffffffff|Hitem:" .. (i == 1 and "99010" or "99011") .. ":0|h[x]|h|r" end
	AssertEq(V.ScanMerchant(), 1, "only the plain-gold entry is stored")
	AssertEq(V.GetBuyPrice(99010), 100, "the scanned vendor item has its price")
	AssertEq(V.GetBuyPrice(99011), nil, "the extended-cost item is not stored")
	_G.GetMerchantNumItems, _G.GetMerchantItemInfo, _G.GetMerchantItemLink, _G.C_MerchantFrame = saved[1], saved[2], saved[3], saved[4]
end)

Test("VendorItems: a merchant entry the client refuses is logged as a warning and skipped, and the scan goes on", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local V = Agio.VendorItems
	Agio.ClearLog()
	local saved = { _G.GetMerchantNumItems, _G.GetMerchantItemInfo, _G.GetMerchantItemLink, _G.C_MerchantFrame }
	_G.C_MerchantFrame = nil
	_G.GetMerchantNumItems = function() return 2 end
	_G.GetMerchantItemInfo = function(i)
		if i == 1 then error("merchant entry is gone") end
		return "Hilo", 1, 100, 1, -1, true, false
	end
	_G.GetMerchantItemLink = function() return "|cffffffff|Hitem:99020:0|h[x]|h|r" end
	local ok, stored = pcall(V.ScanMerchant)
	_G.GetMerchantNumItems, _G.GetMerchantItemInfo, _G.GetMerchantItemLink, _G.C_MerchantFrame = saved[1], saved[2], saved[3], saved[4]
	AssertEq(ok, true, "the scan does not raise on a refused entry")
	AssertEq(stored, 1, "the entry after the refused one is still stored")
	local found = nil
	for _, entry in ipairs(Agio.GetLogs()) do
		if entry.event == "merchant.info.failed" then found = entry end
	end
	AssertTrue(found ~= nil, "the refused entry leaves a record")
	AssertEq(found.level, "warn", "the record is a warning")
	AssertEq(found.data and found.data.index, 1, "the record names the merchant slot, not a player")
end)

-- =========================================================================
-- Core characters: one registry for mailing and accounting
-- =========================================================================
Test("Characters core: guid and placeholder realms merge into one record; accounting key and mail target", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	-- The same character was first seen under a placeholder realm, later under the real one.
	Agio.db.accountCharacters = {
		["Faro@default"] = { name = "Faro", realm = "Default", realmKey = "default", seen = 0 },
	}
	local saved = { _G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.UnitGUID }
	_G.UnitName = function() return "Faro" end
	_G.GetRealmName = function() return "TESTREALM EU5 Realm 1 Normal" end
	_G.GetNormalizedRealmName = function() return "TESTREALMEU5Realm1Normal" end
	_G.UnitFactionGroup = function() return "Horde" end
	_G.UnitClass = function() return "Paladin", "PALADIN" end
	_G.UnitRace = function() return "Undead", "Scourge" end
	_G.UnitSex = function() return 2 end
	_G.UnitLevel = function() return 26 end
	_G.UnitGUID = function() return "Player-1234-0ABCDEF" end

	local rec = C.RegisterCurrent()
	AssertTrue(rec ~= nil, "the current character registers")
	AssertEq(rec.realmKey, "normal", "the real ruleset key replaces the placeholder")
	AssertEq(rec.guid, "Player-1234-0ABCDEF", "the GUID is stored")
	AssertEq(rec.race, "Scourge", "the race file is stored")
	AssertEq(rec.normalizedRealm, "TESTREALMEU5Realm1Normal", "the normalized realm (mail address) is stored")
	local count = 0
	for _ in pairs(Agio.db.accountCharacters) do count = count + 1 end
	AssertEq(count, 1, "one record per character, the placeholder entry was merged")
	AssertEq(C.AccountingKey(), "Faro-normal", "accounting uses the registry's name and realm key")
	AssertEq(#C.GetAlts(), 0, "the current character is not its own alt")

	-- A later read that only gives a placeholder realm keeps the real key.
	_G.GetRealmName = function() return "realm" end
	_G.GetNormalizedRealmName = nil
	local again = C.RegisterCurrent()
	AssertEq(again.realmKey, "normal", "a placeholder read never downgrades the realm key")
	AssertEq(C.GetCurrent().realmKey, "normal", "GetCurrent falls back to the registry's real realm")

	-- Mail target: bare name on the same realm, Name-Realm on another one.
	AssertEq(C.MailTarget({ name = "Bram", realmKey = "normal" }), "Bram", "same realm: the bare name")
	AssertEq(C.MailTarget({ name = "Zed", realmKey = "pvp", normalizedRealm = "TESTREALMEU5Realm2PvP" }), "Zed-TESTREALMEU5Realm2PvP",
		"another realm: name and normalized realm")

	_G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.UnitGUID =
		saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7], saved[8], saved[9]
end)

Test("Characters core: a forgotten (deleted) character leaves the registry and its accounting gold is dropped", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	Agio.db.accountCharacters = {
		["Borrado@normal"] = { name = "Borrado", realm = "normal", realmKey = "normal", seen = 5 },
		["Vivo@normal"] = { name = "Vivo", realm = "normal", realmKey = "normal", seen = 6 },
	}
	Agio.db.accounting = {
		goldByChar = { ["Borrado-normal"] = { copper = 500, updatedAt = 1 }, ["Vivo-normal"] = { copper = 700, updatedAt = 1 } },
		goldDaily = { [20800] = { total = 1200 } },
	}

	AssertEq(C.Forget("Borrado@normal"), true, "the deleted character is forgotten")
	AssertEq(C.IsForgotten("borrado"), true, "remembered by lowercase name")
	for _, rec in ipairs(C.GetAll()) do
		AssertEq(rec.name ~= "Borrado", true, "the forgotten character is not in the registry")
	end
	AssertEq(#C.GetAll(), 1, "only the living character remains")
	AssertEq(Agio.db.accounting.goldByChar["Borrado-normal"], nil, "its accounting gold is dropped")
	AssertEq(Agio.db.accounting.goldDaily[20800].total, 1200, "the recorded daily total is history and is kept")
	AssertEq(C.Forget("Inexistente@normal"), false, "forgetting an unknown key does nothing")
end)

Test("Characters core: the current character is excluded strictly (GUID or exact name), similar names are real alts", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	Agio.db.accountCharacters = {
		["Alice@pve"] = { name = "Alice", realm = "pve", realmKey = "pve", guid = "Player-1-AAA", seen = 9 },
		["Alice Dos@pve"] = { name = "Alice Dos", realm = "pve", realmKey = "pve", guid = "Player-1-BBB", seen = 8 },
		["Bruno@pve"] = { name = "Bruno", realm = "pve", realmKey = "pve", seen = 7 },
		["Renombrado@pve"] = { name = "Renombrado", realm = "pve", realmKey = "pve", guid = "Player-1-AAA2", seen = 6 },
	}
	local saved = { _G.UnitName, _G.GetRealmName, _G.UnitGUID, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.GetNormalizedRealmName }
	_G.UnitName = function() return "Alice" end
	_G.GetRealmName = function() return "pve" end
	_G.UnitGUID = function() return "Player-1-AAA" end
	_G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.GetNormalizedRealmName = nil, nil, nil, nil, nil, nil
	local names = {}
	for _, rec in ipairs(C.GetAlts()) do names[#names + 1] = rec.name end
	table.sort(names)
	AssertEq(table.concat(names, ","), "Alice Dos,Bruno,Renombrado", "only the current character is left out; similar names stay")
	-- Same GUID under another name (renamed): still the current character.
	_G.UnitName = function() return "Otronombre" end
	names = {}
	for _, rec in ipairs(C.GetAlts()) do names[#names + 1] = rec.name end
	table.sort(names)
	AssertEq(table.concat(names, ","), "Alice Dos,Bruno,Renombrado", "the GUID identifies the current character even under a new name")
	_G.UnitName, _G.GetRealmName, _G.UnitGUID, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.GetNormalizedRealmName =
		saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7], saved[8], saved[9]
end)

Test("Characters core: without a GUID the current character needs name, class, race, faction, realm and level to agree", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	Agio.db.accountCharacters = {
		["Gur@pve"] = { name = "Gur", realm = "pve", realmKey = "pve", class = "PALADIN", race = "Scourge", faction = "Horde", level = 20, seen = 5 },
		["Gur@pvp"] = { name = "Gur", realm = "pvp", realmKey = "pvp", class = "PALADIN", race = "Scourge", faction = "Horde", level = 20, seen = 4 },
		["Gur@pve2"] = { name = "Gur", realm = "pve", realmKey = "pve", class = "MAGE", race = "Scourge", faction = "Horde", level = 20, seen = 3 },
		["Gur@pve3"] = { name = "Gur", realm = "pve", realmKey = "pve", class = "PALADIN", race = "Scourge", faction = "Horde", level = 40, seen = 2 },
	}
	local saved = { _G.UnitName, _G.GetRealmName, _G.UnitGUID, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.GetNormalizedRealmName }
	_G.UnitName = function() return "Gur" end
	_G.GetRealmName = function() return "pve" end
	_G.UnitGUID = nil
	_G.UnitFactionGroup = function() return "Horde" end
	_G.UnitClass = function() return "Paladin", "PALADIN" end
	_G.UnitRace = function() return "Undead", "Scourge" end
	_G.UnitSex = nil
	_G.UnitLevel = function() return 26 end
	_G.GetNormalizedRealmName = nil
	local keys = {}
	for _, rec in ipairs(C.GetAlts()) do keys[#keys + 1] = rec.key end
	table.sort(keys)
	AssertEq(table.concat(keys, ","), "Gur@pve2,Gur@pve3,Gur@pvp", "same name but another class, a higher level or another realm is another character")
	_G.UnitName, _G.GetRealmName, _G.UnitGUID, _G.UnitFactionGroup, _G.UnitClass, _G.UnitRace, _G.UnitSex, _G.UnitLevel, _G.GetNormalizedRealmName =
		saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7], saved[8], saved[9]
end)

Test("Characters core: a name with no realm (WoW: Forever) resolves the stored key by name, and by GUID among several", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	C.ResetSessionForTests()
	Agio.db.accountCharacters = {
		["Guruguru Congetugague@realm"] = { name = "Guruguru Congetugague", baseName = "Guruguru", surname = "Congetugague",
			fullName = "Guruguru Congetugague", realm = "realm", realmKey = "realm", seen = 5 },
		["Otro Char@pve"] = { name = "Otro Char", realm = "pve", realmKey = "pve", guid = "Player-1-OTHER", seen = 4 },
	}
	local saved = { _G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID }
	_G.UnitName = function() return "Guruguru", "Congetugague" end
	_G.GetRealmName = function() return nil end
	_G.GetNormalizedRealmName = function() return "" end
	_G.UnitGUID = function() return "Player-1-GURU" end

	AssertEq(C.GetCurrent().realmKey, nil, "the live read still gives no realm")
	AssertEq(C.RegistryKey(), "Guruguru Congetugague@realm", "the registry key is found without a realm")
	AssertEq(C.GetCurrentKey(), "Guruguru Congetugague@realm", "GetCurrentKey returns the stored key")
	AssertEq(C.IsSelf("Guruguru Congetugague"), true, "IsSelf: the bare compound name is the connected character")
	AssertEq(C.IsSelf("Otro Char"), false, "IsSelf: another character is not self")
	local ok, reason = C.CanMailTo("Guruguru Congetugague")
	AssertEq(ok, false, "CanMailTo still rejects the connected character")
	AssertEq(reason, "self", "and says why")

	local rec = C.RegisterCurrent()
	AssertEq(rec and rec.realmKey, "realm", "RegisterCurrent keeps the stored record under its realm key")
	AssertEq(rec and rec.guid, "Player-1-GURU", "the GUID is stored on that record")
	local count = 0
	for _ in pairs(Agio.db.accountCharacters) do count = count + 1 end
	AssertEq(count, 2, "no duplicate record is created")

	-- Two records share the name: the GUID tells them apart.
	Agio.db.accountCharacters = {
		["Pat Lee@pve"] = { name = "Pat Lee", realm = "pve", realmKey = "pve", guid = "Player-1-PVE", seen = 3 },
		["Pat Lee@pvp"] = { name = "Pat Lee", realm = "pvp", realmKey = "pvp", guid = "Player-1-PVP", seen = 2 },
	}
	C.ResetSessionForTests()
	_G.UnitName = function() return "Pat", "Lee" end
	_G.UnitGUID = function() return "Player-1-PVP" end
	AssertEq(C.GetCurrentKey(), "Pat Lee@pvp", "a GUID picks the right one of two same-name records")

	_G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID = saved[1], saved[2], saved[3], saved[4]
	C.ResetSessionForTests()
end)

Test("Characters core: a name-only read registers under the placeholder realm, keeps the session key and follows the real realm", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	C.ResetSessionForTests()
	Agio.db.accountCharacters = {}
	local saved = { _G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID }
	_G.UnitName = function() return "Ana", "Ruiz" end
	_G.GetRealmName = function() return nil end
	_G.GetNormalizedRealmName = function() return nil end
	_G.UnitGUID = function() return "Player-1-ANA" end

	local rec = C.RegisterCurrent()
	AssertEq(rec and rec.realmKey, "realm", "an unknown realm registers under the placeholder realm")
	AssertEq(C.GetCurrentKey(), "Ana Ruiz@realm", "the key of the registered character")

	_G.UnitName = function() return nil end
	AssertEq(C.GetCurrentKey(), "Ana Ruiz@realm", "a degraded read keeps the key of this session")

	_G.UnitName = function() return "Ana", "Ruiz" end
	_G.GetRealmName = function() return "Realm 3 Normal" end
	local real = C.RegisterCurrent()
	AssertEq(real and real.realmKey, "normal", "a real realm replaces the placeholder")
	AssertEq(C.GetCurrentKey(), "Ana Ruiz@normal", "the key follows the real realm")
	local count = 0
	for _ in pairs(Agio.db.accountCharacters) do count = count + 1 end
	AssertEq(count, 1, "one record for the character")

	_G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID = saved[1], saved[2], saved[3], saved[4]
	C.ResetSessionForTests()
end)

Test("Characters core: a surname taken for the realm is no realm", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C, A = Agio.Characters, Agio.Accounting
	C.ResetSessionForTests()
	local saved = { _G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID, _G.UnitFullName }
	-- Forever: no realm, and UnitName / UnitFullName give the surname as their second value.
	_G.UnitName = function() return "Ana", "Ruiz" end
	_G.UnitFullName = function() return "Ana", "Ruiz" end
	_G.GetRealmName = function() return nil end
	_G.GetNormalizedRealmName = function() return nil end
	_G.UnitGUID = function() return "Player-9-ANA" end

	local rec = C.RegisterCurrent()
	AssertEq(rec and rec.realmKey, "realm", "the surname read by UnitFullName is not taken for the realm")
	AssertEq(C.GetCurrentKey(), "Ana Ruiz@realm", "the character lives under the placeholder realm")
	local store = Agio.db.accountCharacters
	AssertEq(store["Ana Ruiz@ruiz"], nil, "no record is stored under the surname realm")
	AssertEq(store["Ana Ruiz@realm"] ~= nil, true, "the character lives under the placeholder realm")
	AssertEq(store["Ana Ruiz@realm"].guid, "Player-9-ANA", "its GUID is stored")
	AssertEq(A.GetCharKey(), "Ana Ruiz-realm", "one accounting key for the character")

	_G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID, _G.UnitFullName = saved[1], saved[2], saved[3], saved[4], saved[5]
	C.ResetSessionForTests()
end)

Test("Characters core: a name-only read that matches several realms registers nothing and guesses no key", function()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	local C = Agio.Characters
	C.ResetSessionForTests()
	Agio.db.accountCharacters = {
		["Pat Lee@pve"] = { name = "Pat Lee", realm = "pve", realmKey = "pve", seen = 3 },
		["Pat Lee@pvp"] = { name = "Pat Lee", realm = "pvp", realmKey = "pvp", seen = 2 },
	}
	local saved = { _G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID }
	_G.UnitName = function() return "Pat", "Lee" end
	_G.GetRealmName = function() return nil end
	_G.GetNormalizedRealmName = function() return nil end
	_G.UnitGUID = function() return nil end

	AssertEq(C.RegisterCurrent(), nil, "nothing is registered")
	AssertEq(C.GetCurrentKey(), nil, "no key is guessed")
	local count = 0
	for _ in pairs(Agio.db.accountCharacters) do count = count + 1 end
	AssertEq(count, 2, "the registry is untouched")

	_G.UnitName, _G.GetRealmName, _G.GetNormalizedRealmName, _G.UnitGUID = saved[1], saved[2], saved[3], saved[4]
	C.ResetSessionForTests()
end)

Test("PriceEngine.VendorVsAuction: the NPC sale wins when it beats the auction price after the cut; tooltip shows the NPC price", function()
	local H = ResetPriceFixtures()
	StubVendorPrices({ [8801] = { sell = 1000 } })
	local PE = Agio.PriceEngine
	local win = PE.VendorVsAuction("i:8801", 1000, 5)
	AssertEq(win.vendorTotal, 5000, "5 units to the NPC")
	AssertEq(win.netAuction, 4750, "5000 on the auction minus the 5% cut")
	AssertEq(win.vendorWins, true, "the NPC pays more than the auction after the cut")
	AssertEq(win.gain, 250, "the difference")
	local lose = PE.VendorVsAuction("i:8801", 1200, 5)
	AssertEq(lose.vendorWins, false, "a higher auction price beats the NPC even after the cut")
	AssertEq(PE.VendorVsAuction("i:99999", 1000, 1), nil, "no NPC price, no comparison")
	-- The deposit (#259): 6000 minus the 300 fee beats the NPC's 5000 until the deposit takes 701.
	AssertEq(PE.VendorVsAuction("i:8801", 1200, 5, 700).vendorWins, false, "5000 left: a tie is not a win for the NPC")
	local deposit = PE.VendorVsAuction("i:8801", 1200, 5, 701)
	AssertEq(deposit.vendorWins, true, "the deposit makes the NPC pay more")
	AssertEq(deposit.gain, 1, "by the difference after the deposit")
	-- The fee of cheap units (#259): it needs 1 copper per unit.
	local net, cut = Agio.Money.PostingNet(19, 20)
	AssertEq(net, 380, "20 units at 19c keep it all")
	AssertEq(cut, 0, "no fee under 20c")
	net, cut = Agio.Money.PostingNet(20, 20)
	AssertEq(net, 380, "20 units at 20c pay the fee")
	AssertEq(cut, 20, "5 % of 4 silver")
	AssertEq(select(2, Agio.Money.PostingNet(6, 100, 15)), 0, "15 % of 6c does not reach 1 copper")
	AssertEq(select(2, Agio.Money.PostingNet(7, 100, 15)), 105, "15 % of 7c does")	-- Tooltip line
	Agio.Config.Set("tooltipShowVendorSell", true)
	local lines = Agio.MODULES.ItemTooltip.BuildLines(8801)
	local found = false
	for _, l in ipairs(lines) do if l.left == "Venta a NPC" then found = true end end
	AssertEq(found, true, "the tooltip lists the NPC sell price")
	Agio.Config.Set("tooltipShowVendorSell", false)
	lines = Agio.MODULES.ItemTooltip.BuildLines(8801)
	found = false
	for _, l in ipairs(lines) do if l.left == "Venta a NPC" then found = true end end
	AssertEq(found, false, "and the line can be turned off")
	Agio.Config.Set("tooltipShowVendorSell", true)
end)

Test("NativePanels: native windows take the left slot only while a parked Blizzard window holds it", function()
	local NP = Agio.NativePanels
	local function Frame(shown, alpha)
		local f = { shown = shown, alpha = alpha, points = {} }
		function f:IsShown() return self.shown end
		function f:GetAlpha() return self.alpha end
		function f:SetAlpha(a) self.alpha = a end
		function f:ClearAllPoints() self.points = {} end
		function f:SetPoint(...) self.points[#self.points + 1] = { ... } end
		function f:GetPoint() local p = self.points[1] if p then return p[1], p[2], p[3], p[4], p[5] end end
		return f
	end
	local saved = { _G.AuctionHouseFrame, _G.MailFrame, _G.ProfessionsFrame, _G.ProfessionsBookFrame, _G.InCombatLockdown, _G.UIParent }
	_G.UIParent = {}
	_G.MailFrame = nil
	_G.ProfessionsBookFrame = nil
	_G.InCombatLockdown = function() return false end
	_G.ProfessionsFrame = Frame(true, 1)

	_G.AuctionHouseFrame = Frame(true, 1)
	AssertEq(NP.Apply(), 0, "a visible Blizzard auction house keeps its slot: nothing moves")

	local ah = _G.AuctionHouseFrame
	ah:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 16, -116)
	AssertEq(NP.Park(ah), true, "the auction house is parked")
	AssertEq(ah.points[1][4], -5000, "off screen, not hidden")
	AssertEq(ah:GetAlpha(), 1, "the alpha is not touched")
	AssertEq(NP.LeftSlotHeld(), true, "a parked window holds the left slot")
	AssertEq(NP.Apply(), 1, "the profession window moves")
	AssertEq(_G.ProfessionsFrame.points[1][1], "TOPLEFT", "into the left slot")
	AssertEq(_G.ProfessionsFrame.points[1][4], 16, "at the left offset")

	AssertEq(NP.Unpark(ah), true, "the auction house comes back")
	AssertEq(ah.points[1][4], 16, "to the spot the game gave it")
	AssertEq(NP.IsParked(ah), false, "and is no longer parked")
	AssertEq(NP.Unpark(ah), false, "a second unpark does nothing")

	local legacy = Frame(true, 0)
	NP.Park(legacy)
	NP.Unpark(legacy)
	AssertEq(legacy:GetAlpha(), 1, "a window left at alpha 0 by an earlier build is made visible")

	_G.ProfessionsFrame = Frame(true, 1)
	NP.Park(ah)
	_G.InCombatLockdown = function() return true end
	AssertEq(NP.Apply(), 0, "never in combat")
	AssertEq(#_G.ProfessionsFrame.points, 0, "the window was not touched")
	NP.Unpark(ah)

	_G.AuctionHouseFrame, _G.MailFrame, _G.ProfessionsFrame, _G.ProfessionsBookFrame, _G.InCombatLockdown, _G.UIParent =
		saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
end)

Test("NativePanels: parking disables SetClampedToScreen (even if re-enabled by a skin) and Unpark restores it", function()
	local NP = Agio.NativePanels
	local savedHook = _G.hooksecurefunc
	local savedUI = _G.UIParent
	_G.UIParent = {}
	_G.hooksecurefunc = function(tbl, method, fn)
		local orig = tbl[method]
		tbl[method] = function(...)
			local r1, r2 = orig(...)
			fn(...)
			return r1, r2
		end
	end

	local mail = { shown = true, alpha = 1, clamped = true, points = {} }
	function mail:IsShown() return self.shown end
	function mail:GetAlpha() return self.alpha end
	function mail:SetAlpha(a) self.alpha = a end
	function mail:IsClampedToScreen() return self.clamped end
	function mail:SetClampedToScreen(v) self.clamped = v == true end
	function mail:ClearAllPoints() self.points = {} end
	function mail:SetPoint(...) self.points[#self.points + 1] = { ... } end
	function mail:GetPoint() local p = self.points[1] if p then return p[1], p[2], p[3], p[4], p[5] end end
	mail:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 16, -116)

	AssertEq(NP.Park(mail), true, "mail is parked")
	AssertEq(mail:IsClampedToScreen(), false, "clamping is disabled while parked so -5000 stays off screen")
	AssertEq(mail.points[1][4], -5000, "moved off screen")

	-- Simulate a Blizzard skin re-enabling SetClampedToScreen(true) after Park
	mail:SetClampedToScreen(true)
	AssertEq(mail:IsClampedToScreen(), false, "hook immediately disables clamping again while parked")
	AssertEq(mail.points[1][4], -5000, "still off screen")

	AssertEq(NP.Unpark(mail), true, "mail is unparked")
	AssertEq(mail:IsClampedToScreen(), true, "original clamped state is restored on Unpark")
	AssertEq(mail.points[1][4], 16, "restored to its game position")

	_G.hooksecurefunc = savedHook
	_G.UIParent = savedUI
end)

Test("Disenchant materials: every material ships its es and en name, and the name never waits for the client", function()
	local data = Agio.DisenchantYields
	for _, id in ipairs(data.materials) do
		local n = data.materialNames[id]
		AssertTrue(type(n) == "table" and type(n.es) == "string" and n.es ~= "" and type(n.en) == "string" and n.en ~= "",
			"names for " .. id)
	end
	local savedItem, savedLocale = _G.C_Item, _G.GetLocale
	_G.C_Item = { GetItemNameByID = function() return nil end, GetItemInfo = function() return nil end }
	_G.GetLocale = function() return "esMX" end
	AssertEq(Agio.ItemInfo.Name(10940), data.materialNames[10940].es, "Spanish client: the shipped Spanish name")
	_G.GetLocale = function() return "enUS" end
	AssertEq(Agio.ItemInfo.Name(10940), data.materialNames[10940].en, "English client: the shipped English name")
	_G.C_Item, _G.GetLocale = savedItem, savedLocale
end)

-- The guided tour tests: the engine, then each module's tour, after the tests that build their windows.
assert(loadFile("../tests/tour_engine.lua"))()(Test, AssertEq, AssertTrue)
assert(loadFile("../tests/tour_first_open.lua"))()(Test, AssertEq, AssertTrue)
for _, name in ipairs({ "accounting", "auctions", "buy", "config", "deals", "farm", "finder", "lists", "mail", "professions", "sell", "sniper" }) do
	assert(loadFile("../tests/tour_" .. name .. ".lua"))()(Test, AssertEq, AssertTrue, loadFile)
end

-- Last: every module is loaded, so each Agio.* reference in  can be resolved against the loaded core (tests/core_api_refs.lua).
assert(loadFile("../tests/web_prices.lua"))()(Test, AssertEq, AssertTrue, loadFile)
assert(loadFile("../tests/market_marks.lua"))()(Test, AssertEq, AssertTrue)
assert(loadFile("../tests/ah_quick_search.lua"))()(Test, AssertEq, AssertTrue, loadFile)
assert(loadFile("../tests/search_integration.lua"))()(Test, AssertEq, AssertTrue, Parts.orderSeeds)
assert(loadFile("../tests/buy_alerts_visit.lua"))()(Test, AssertEq, AssertTrue)
-- The references are resolved against the core as it loads: no history store left by a test.
_G.AgioHistoryStore = nil
assert(loadFile("../tests/core_api_refs.lua"))()(Test, AssertEq, AssertTrue, ioOpen, ioPopen)
assert(loadFile("../tests/regressions_meta.lua"))()(Test, AssertEq, AssertTrue, ioOpen)

table.sort(timings, function(a, b) return a.seconds > b.seconds end)
if Parts.listFile then
	local out = assert(ioOpen(Parts.listFile, "wb"))
	out:write(Parts.shards.ListText(timings, 0.3))
	out:close()
end
local inTests = 0
for i = 1, #timings do
	inTests = inTests + timings[i].seconds
end
print("\nslowest tests:")
for i = 1, math.min(20, #timings) do
	print(string.format("%7.2fs  %s", timings[i].seconds, timings[i].name))
end
print(string.format("time: %.1fs in tests, %.1fs total", inTests, osClock() - runStart))
if Parts.part then
	print(string.format("part %d: %d slow tests run in the other parts", Parts.part, Parts.skipped))
end
if (TEST_FILTER or TEST_FILES) and passed == 0 and failed == 0 then
	print(string.format("ERROR: no test matched (AGIO_TEST_FILTER=%q, AGIO_TEST_FILES=%q)", TEST_FILTER or "", TEST_FILES_RAW or ""))
	osExit(1)
end
print(string.format("\ntests: %d passed, %d failed", passed, failed))
osExit(failed == 0 and 0 or 1)
