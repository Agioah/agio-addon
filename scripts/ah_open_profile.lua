-- Offline profile of one opening of the Auction House (issue #71): what an opening costs, step by step, what it creates and
-- garbage it leaves, and what runs in the frames after it. Two routes: the auctioneer (AUCTION_HOUSE_SHOW) and Ver subasta
-- (AHFrame.OpenBrowse).
--
-- It reuses the client stub and the addon bootstrap of scripts/ui_smoke.lua: that file is read up to its final checks (the
-- marker below), so the stub and the load order stay the same as the smoke run. Then it publishes deterministic synthetic
-- data through the real paths (Agio.Pricebook, Agio.PriceLatest, Agio.Accounting, the buy lists, the item catalog),
-- opens the Auction House once to warm up, and measures ten openings per route, each followed by a simulated 10 s of frames.
--
-- Usage, from addons/:  mise exec -- luajit ../scripts/ah_open_profile.lua [scale]     (scale 1 by default, or 3)
--
-- What the numbers are: offline, relative cost. They are not the game's milliseconds: the client's drawing, fonts, its own
-- windows and its frame rate are not measured. The frames are simulated (1/60 s steps, the callbacks run back to back), and
-- a "frame" here is the sum of the addon's callbacks in that step.
--
-- The selections and the answer after a click: the server's answer is simulated (200 offers in four result events, a few frames
-- after the click), the calls and repaints one selection makes are counted through the closures that hold them, and the memory
-- of one click and of its answer is read per call with the collector stopped.
--
-- Output: one table per route (median and maximum over the ten openings), the frames and textures created on a repeated
-- opening, the garbage of an opening with the collector stopped, the longest callbacks, and the functions that the sampling
-- hook saw most.

-- JIT off: the client runs the Lua interpreter, so the numbers should be those of the interpreter.
if _G.jit and _G.jit.off then
	_G.jit.off()
end

local SCALE = tonumber(arg and arg[1]) or 1
if SCALE ~= 1 and SCALE ~= 3 then
	error("scale must be 1 or 3")
end
local ROUNDS = 10
local SETTLE_SEC = 10
local WATCH_SEC = 3
local FRAME = 1 / 60

-- Kept before the sandbox seals io, loadfile and os.
local loadFile, loadText = loadfile, loadstring
local ioOpen = io.open
local realTime = os.time
local function clockMs()
	return _G.debugprofilestop()
end

-- ---------------------------------------------------------------------------
-- Bootstrap: the stub and the load order of ui_smoke, up to its final checks
-- ---------------------------------------------------------------------------
local SMOKE = "../scripts/ui_smoke.lua"
local MARK = "-- The smoke checks the final state of every window"
local handle = assert(ioOpen(SMOKE, "rb"))
local source = handle:read("*a")
handle:close()
local cut = assert(source:find(MARK, 1, true), "ui_smoke.lua changed: the marker of its final checks is gone")
local EXPORTS = "\nreturn { FireEvent = FireEvent, RunTimers = RunTimers, widgets = widgets, textures = textures, "
	.. "fontStrings = fontStrings, Sandbox = Sandbox }\n"
-- ui_smoke reads its look from the arguments: the profile passes none to it.
arg = { [0] = arg and arg[0] }
local smoke = assert(loadText(source:sub(1, cut - 1) .. EXPORTS, "@" .. SMOKE))()

local FireEvent, widgets, textures, fontStrings, Sandbox =
	smoke.FireEvent, smoke.widgets, smoke.textures, smoke.fontStrings, smoke.Sandbox
local Agio = _G.Agio
local Pricebook = assert(loadFile("../tests/fixtures/pricebook.lua"))()
local History = assert(loadFile("../tests/fixtures/pricebook_history.lua"))()
local DAY_KEY = math.floor(realTime() / 86400)
-- The scanner is in the core's TOC and the client loads it: ui_smoke does not list it, so the profile loads it here.
assert(loadFile("./Agio/Data/FullScanReady.lua"))()
assert(loadFile("./Agio/Data/AuctionScanner.lua"))()

Agio.Motion.SetSuppressed(true)
Agio.Theme.SetOpaque(true)
Sandbox.Seal()
FireEvent("AgioBoot", "PLAYER_LOGIN")
-- Login work (the prewarm steps) runs on the stub's timer queue: it is drained before anything is measured.
for _ = 1, 200 do
	if smoke.RunTimers() == 0 then
		break
	end
end

-- The auctioneer: the house is the player's faction house (ui_smoke answers the same way).
_G.UnitExists = function(unit)
	return unit == "npc"
end
_G.UnitFactionGroup = function(unit)
	if unit == "player" or unit == "npc" then
		return "Horde"
	end
	return nil
end

local hub = nil
for i = 1, #widgets do
	if widgets[i].__name == "AgioEventHub" then
		hub = widgets[i]
		break
	end
end
assert(hub and hub.__scripts.OnEvent, "the event hub of the addon is missing")

-- ---------------------------------------------------------------------------
-- Synthetic data: deterministic (Park-Miller), invented ids and names
-- ---------------------------------------------------------------------------
local seed = 16807
local function Rand(n)
	seed = (seed * 16807) % 2147483647
	return seed % n
end

local ITEM_COUNT = 12000 * SCALE   -- pricebook rows
local LATEST_COUNT = 7000 * SCALE  -- latest prices of the realm series
local CATALOG_COUNT = 30000 * SCALE -- item catalogue records
local LIST_COUNT = 30                 -- buy lists (fixed at 30 at every scale: the lists the player keeps)
local LIST_ITEMS = 50                 -- items per buy list (one group of 50, at every scale)
local SALE_COUNT = 3000 * SCALE    -- accounting sales
local BUY_COUNT = 2000 * SCALE     -- accounting purchases
local LOG_COUNT = 3000 * SCALE     -- log rows

local setupStart = clockMs()
local ids = {}
local rows = {}
for i = 1, ITEM_COUNT do
	local id = 100000 + i * 3
	ids[i] = id
	local typical = 50 + Rand(20000)
	rows[id] = {
		lowest = typical - Rand(30), typical = typical, longTerm = typical + Rand(40) - 20,
		salesPerDay = Rand(900) / 10, listings = 1 + Rand(60), recent = typical + Rand(20) - 10,
		asOfDay = DAY_KEY, asOfHour = DAY_KEY * 24,
	}
end
local pbNs = {}
Pricebook.Set(pbNs, rows, "2026-12-24")
Agio.Pricebook.Set("active", pbNs.PricebookData)

-- The price history: seven daily points for each item (the packed strings of Agio_History).
local histItems = {}
for i = 1, ITEM_COUNT do
	local row = rows[ids[i]]
	local daily = {}
	for d = 1, 7 do
		daily[d] = { key = DAY_KEY - d, lowest = row.lowest + d, typical = row.typical, listings = 5 }
	end
	histItems[ids[i]] = { daily = daily }
end
local histNs = {}
History.Set(histNs, histItems)
Agio.Pricebook.Set("history", histNs.PricebookHistory)
histItems = nil

-- The active series is fixed to the one the offline tests use (tests/run.lua): the US Normal Horde house.
local SERIES = "us.normal.horde"
Agio.MarketProvider.GetActiveSeriesId = function()
	return SERIES
end
local series = SERIES
for i = 1, LATEST_COUNT do
	local row = rows[ids[i]]
	Agio.PriceLatest.Put(series, "i:" .. ids[i], {
		day = DAY_KEY, lowest = row.lowest, typical = row.typical, longTerm = row.longTerm,
		totalQty = row.listings * 4, listings = row.listings,
	})
end

local BuyLists = Agio.MODULES.BuyLists
for _ = 1, LIST_COUNT do
	local list = assert(BuyLists.CreateList("Shopping list " .. _))
	local group = assert(BuyLists.CreateGroup(list, "Group 1"))
	for _ = 1, LIST_ITEMS do
		BuyLists.AddItem(group, ids[1 + Rand(ITEM_COUNT)])
	end
end

local db = _G.AgioItemDB
if type(db) ~= "table" then
	db = { schema = 1, items = {} }
	_G.AgioItemDB = db
end
db.locale = db.locale or "enUS"
local SEP = "\31"
for i = 1, CATALOG_COUNT do
	local id = 400000 + i
	db.items[id] = table.concat({
		"Synthetic item " .. id, tostring(1 + Rand(4)), tostring(Rand(300)), tostring(Rand(60)),
		tostring(Rand(15)), tostring(Rand(10)), "", tostring(Rand(3)), tostring(1 + Rand(200)),
		tostring(Rand(5000)), tostring(1000 + i), tostring(Rand(500)), tostring(Rand(9)),
	}, SEP)
end

local Accounting = Agio.Accounting
for _ = 1, SALE_COUNT do
	local id = ids[1 + Rand(ITEM_COUNT)]
	Accounting.RecordSale("i:" .. id, "Synthetic item " .. id, 1 + Rand(20), 1000 + Rand(90000), realTime() - Rand(86400 * 20))
end
for _ = 1, BUY_COUNT do
	local id = ids[1 + Rand(ITEM_COUNT)]
	Accounting.RecordBuy("i:" .. id, "Synthetic item " .. id, 1 + Rand(20), 1000 + Rand(90000), realTime() - Rand(86400 * 20))
end
for i = 1, LOG_COUNT do
	Agio.Log("info", "profile", "row", "Synthetic log row", { n = i })
end
local setupMs = clockMs() - setupStart

-- ---------------------------------------------------------------------------
-- Measurement: own time per step (exclusive), by a stack of the wrapped functions
-- ---------------------------------------------------------------------------
local P = { on = false, stack = {}, top = 0, cur = nil, kb = false }
-- The children's time and memory of each open call, by depth: numbers in arrays, so the profiler allocates nothing itself.
local childMs, childKB = {}, {}

--- Adds one call's own time (and, with P.kb, its own memory) to the current phase.
local function Record(name, incl, excl, exclKB)
	local cur = P.cur
	if not cur then
		return
	end
	local e = cur.steps[name]
	if not e then
		e = { excl = 0, incl = 0, n = 0, kb = 0 }
		cur.steps[name] = e
	end
	e.excl = e.excl + excl
	e.incl = e.incl + incl
	e.kb = e.kb + exclKB
	e.n = e.n + 1
end

-- The file and line of a function, cached: the simulated frames must not build strings of their own.
local labelOf = setmetatable({}, { __mode = "k" })
local function Label(fn)
	local known = labelOf[fn]
	if known then
		return known
	end
	local info = debug.getinfo(fn, "S")
	local label = "?"
	if info then
		label = ((info.short_src or "?"):match("[^/\\]+$") or "?") .. ":" .. tostring(info.linedefined)
	end
	labelOf[fn] = label
	return label
end

-- A function that measures its own time (the callees' time is taken out) under `name`.
local function Measured(name, fn)
	return function(...)
		if not P.on then
			return fn(...)
		end
		local t0 = clockMs()
		local k0 = P.kb and collectgarbage("count") or 0
		P.top = P.top + 1
		local depth = P.top
		childMs[depth], childKB[depth] = 0, 0
		local a, b, c = fn(...)
		local dt = clockMs() - t0
		local dk = P.kb and (collectgarbage("count") - k0) or 0
		P.top = P.top - 1
		if P.top > 0 then
			childMs[P.top] = childMs[P.top] + dt
			childKB[P.top] = childKB[P.top] + dk
		end
		Record(name, dt, dt - childMs[depth], dk - childKB[depth])
		return a, b, c
	end
end

-- ---------------------------------------------------------------------------
-- Upvalues: the locals of the addon's windows are reached through the closures that hold them (a dispatch of the event hub,
-- a listener), so a repaint can be counted without changing the addon.
-- ---------------------------------------------------------------------------
--- The closure and the upvalue index that hold the upvalue named wanted: in fn, or in a closure fn holds (maxDepth levels).
---@return function|nil owner, integer|nil index
local function UpvalueOwner(fn, wanted, maxDepth, depth)
	depth = depth or 0
	local idx = 1
	while true do
		local name, value = debug.getupvalue(fn, idx)
		if not name then
			break
		end
		if name == wanted then
			return fn, idx
		end
		if depth < maxDepth and type(value) == "function" then
			local owner, at = UpvalueOwner(value, wanted, maxDepth, depth + 1)
			if owner then
				return owner, at
			end
		end
		idx = idx + 1
	end
	return nil, nil
end

--- The value of the upvalue named wanted, through UpvalueOwner (nil when none).
local function UpvalueValue(fn, wanted, maxDepth)
	local owner, at = UpvalueOwner(fn, wanted, maxDepth or 0)
	if not owner then
		return nil
	end
	local _, value = debug.getupvalue(owner, at)
	return value
end

---- Listeners of the client event: each one is measured under its own file and line.
local function WrapListeners(eventName)
	local list = UpvalueValue(hub.__scripts.OnEvent, "wowListeners", 2)[eventName]
	if not list then
		return 0
	end
	for k = 1, #list do
		list[k] = Measured("listener " .. Label(list[k]), list[k])
	end
	return #list
end

local wrapped = 0
local notWrapped = {}
local function WrapField(owner, field, name)
	if type(owner) == "table" and type(owner[field]) == "function" then
		owner[field] = Measured(name, owner[field])
		wrapped = wrapped + 1
	else
		notWrapped[#notWrapped + 1] = name
	end
end

-- Replaces the function held by the upvalue named wanted of fn with its measured wrapper. The cell is shared by every closure
--- of the same scope, so every call of the local goes through the wrapper.
local function WrapUpvalue(fn, wanted, name)
	local owner, at = UpvalueOwner(fn, wanted, 0)
	if not owner then
		notWrapped[#notWrapped + 1] = name
		return
	end
	local _, value = debug.getupvalue(owner, at)
	if type(value) ~= "function" then
		notWrapped[#notWrapped + 1] = name
		return
	end
	debug.setupvalue(owner, at, Measured(name, value))
	wrapped = wrapped + 1
end

-- The window is built before its methods are wrapped (the client builds it at the prewarm or on the first opening).
local browseFrame = Agio.UI.AHFrame.BuildForTests()
-- The client makes a named frame a global (the window is "AgioAHFrame"); the stub does not, so it is set here as well.
if _G.AgioAHFrame == nil then
	_G.AgioAHFrame = browseFrame
end
WrapField(Agio.AH.Api, "HideBlizzardFrame", "native.hide")
WrapField(Agio.UI.QuickBuyList, "Show", "lists.show")
WrapField(Agio.HistoryStore, "Ensure", "history.ensure")
WrapField(Agio.AuctionScanner, "StartPassiveScan", "scan.passive")
WrapField(Agio.PriceEngine, "WarmTopSellers", "ranking.warm")
WrapField(Agio.MarketProvider, "GetAllItemKeys", "keys.all")
WrapField(Agio.MarketProvider, "GetDataVersion", "keys.version")
WrapField(Agio.PriceEngine, "GetKnownItemKeys", "keys.known")
WrapField(Agio.PriceEngine, "GetTopSellers", "ranking.get")
WrapField(Agio.MODULES.BrowseIndex, "StartJoin", "index.join")
WrapField(Agio.MODULES.BrowseIndex, "StartPrewarm", "index.prewarm")
WrapField(Agio.MODULES.BrowseIndex, "EnsureRealm", "index.realm")
WrapField(Agio.MODULES.BrowseIndex, "Build", "index.build")
WrapField(Agio.MODULES.BrowseIndex, "BuildCategories", "categories.build")
WrapField(Agio.MODULES.BrowseIndex, "Filter", "index.filter")
WrapField(Agio.UI.AHFrame, "ApplyMode", "mode.apply")
WrapField(Agio.UI.BuyView, "ApplyBrowseMode", "buyview.browse")
WrapField(Agio.UI.QuickBuyList, "ApplyBrowseMode", "lists.browse")
WrapField(Agio.Characters, "GetCurrentKey", "characters.currentKey")
WrapField(Agio.AH, "PlayerHouseKey", "house.playerKey")
WrapField(Agio.Characters, "RegistryKey", "characters.registryKey")
WrapField(Agio.Characters, "GetCurrent", "characters.current")
WrapField(Agio.Characters, "GetAll", "characters.all")
WrapField(Agio.Config, "IsSellItemHidden", "config.sellHidden")
WrapField(Agio.Config, "Get", "config.get")
WrapField(Agio.PriceEngine, "GetPrice", "price.get")
WrapField(Agio.PriceEngine, "GetHouseQuote", "price.houseQuote")
WrapField(Agio.PriceEngine, "GetReference", "price.reference")
WrapField(Agio.UI.AHFrame, "RefreshTab", "tab.refresh")
WrapField(Agio.ItemCatalog, "BuildIndex", "catalog.index")
if _G.C_Item and type(_G.C_Item.RequestLoadItemDataByID) == "function" then
	WrapField(_G.C_Item, "RequestLoadItemDataByID", "item.request")
end
-- Every event the window emits (its own listeners run inside the emit).
do
	local realEmit = Agio.Events.Emit
	Agio.Events.Emit = function(name, ...)
		if not P.on then
			return realEmit(name, ...)
		end
		return Measured("emit " .. tostring(name), realEmit)(name, ...)
	end
end
local listenerCount = WrapListeners("AUCTION_HOUSE_SHOW")

-- The window and its OnShow, measured as one step with its own OnShow inside.
browseFrame.Show = Measured("window.show", browseFrame.Show)
browseFrame.__scripts.OnShow = Measured("window.OnShow", browseFrame.__scripts.OnShow)
-- Ver subasta is the one route that opens the window itself: its own step covers the whole call.
WrapField(Agio.UI.AHFrame, "OpenBrowse", "browse.open")

-- ---------------------------------------------------------------------------
-- Simulated frames: a virtual clock, timers from C_Timer.After and the OnUpdate scripts of the frames
-- ---------------------------------------------------------------------------
local vnow = 0
local timers = {}
_G.C_Timer.After = function(sec, fn)
	if type(fn) == "function" then
		timers[#timers + 1] = { due = vnow + (tonumber(sec) or 0), fn = fn, name = "timer " .. Label(fn) }
	end
end

-- The OnUpdate scripts of the frames now (a frame created by the opening has its own).
local updateNames = {}
local function CollectUpdates()
	local out = {}
	for i = 1, #widgets do
		local w = widgets[i]
		local fn = w.__scripts and w.__scripts.OnUpdate
		if fn then
			local name = updateNames[fn]
			if not name then
				name = "OnUpdate " .. Label(fn)
				updateNames[fn] = name
			end
			out[#out + 1] = { frame = w, fn = fn, name = name }
		end
	end
	return out
end

-- The timers due in a frame, and the ones still waiting: two arrays reused by every frame.
local due, keep = {}, {}
local function ClearArray(a)
	for i = #a, 1, -1 do
		a[i] = nil
	end
end

local function NewWatch()
	return { callbacks = 0, longest = { name = "none", ms = 0, atSec = 0 }, over50 = 0, watchFrames = 0,
		watchOver50 = 0, slowestFrameMs = 0, allOver50 = 0, byName = {}, garbage = false }
end

-- Runs one callback of a frame and keeps its facts: the runs and the time of each name (into.byName), the longest one
-- (into.longest) and, with the collector stopped (into.garbage), the garbage it made. Returns its milliseconds.
local function RunCallback(into, name, fn, a, b, atSec)
	local kb0 = into.garbage and collectgarbage("count") or 0
	local t0 = clockMs()
	fn(a, b)
	local dt = clockMs() - t0
	local kb = into.garbage and (collectgarbage("count") - kb0) or 0
	into.callbacks = into.callbacks + 1
	local e = into.byName[name]
	if not e then
		e = { n = 0, maxMs = 0, sumMs = 0, kb = 0 }
		into.byName[name] = e
	end
	e.n = e.n + 1
	e.sumMs = e.sumMs + dt
	e.kb = e.kb + kb
	if dt > e.maxMs then
		e.maxMs = dt
	end
	if dt > into.longest.ms then
		into.longest = { name = name, ms = dt, atSec = atSec }
	end
	if dt > 50 then
		into.over50 = into.over50 + 1
	end
	return dt
end

-- Runs `seconds` of virtual frames; `into` collects the facts. A callback that raises stops the profile (the addon's own
-- SafeCall logs it at error level first, so the error is visible in the log).
local function Simulate(seconds, into)
	local updates = CollectUpdates()
	local start = vnow
	local frames = math.floor(seconds / FRAME + 0.5)
	for _ = 1, frames do
		vnow = vnow + FRAME
		local frameMs = 0
		if #timers > 0 then
			ClearArray(due)
			ClearArray(keep)
			for _, t in ipairs(timers) do
				if t.due <= vnow then
					due[#due + 1] = t
				else
					keep[#keep + 1] = t
				end
			end
			timers, keep = keep, timers
		end
		for _, t in ipairs(due) do
			frameMs = frameMs + RunCallback(into, t.name, t.fn, nil, nil, vnow - start)
		end
		ClearArray(due)
		for _, u in ipairs(updates) do
			-- A frame that cleared its OnUpdate (the watch of OpenTiming does, once it is over) is not called again.
			if u.frame.__scripts.OnUpdate == u.fn then
				frameMs = frameMs + RunCallback(into, u.name, u.fn, u.frame, FRAME, vnow - start)
			end
		end
		if frameMs > 50 then
			into.allOver50 = into.allOver50 + 1
		end
		if vnow - start <= WATCH_SEC + FRAME / 2 then
			into.watchFrames = into.watchFrames + 1
			if frameMs > 50 then
				into.watchOver50 = into.watchOver50 + 1
			end
			if frameMs > into.slowestFrameMs then
				into.slowestFrameMs = frameMs
			end
		end
	end
	return into
end

-- ---------------------------------------------------------------------------
-- The two routes
-- ---------------------------------------------------------------------------
local function OpenAuctioneer()
	hub.__scripts.OnEvent(hub, "AUCTION_HOUSE_SHOW")
end
local function CloseAuctioneer()
	hub.__scripts.OnEvent(hub, "AUCTION_HOUSE_CLOSED")
end
local function OpenBrowse()
	if Agio.UI.AHFrame.OpenBrowse() ~= true then
		error("Ver subasta did not open")
	end
end
local function CloseBrowse()
	browseFrame:Hide()
end

local ROUTES = {
	{ key = "auctioneer", open = OpenAuctioneer, close = CloseAuctioneer },
	{ key = "browse", open = OpenBrowse, close = CloseBrowse },
}

-- Sampling hook: every 1000 VM instructions, the function on top of the stack (self) and every function on the stack once
-- (inclusive). It is set only around the timed openings, so the garbage pass is not disturbed.
local samplesSelf, samplesIncl, sampleTotal = {}, {}, 0
local function Hook()
	sampleTotal = sampleTotal + 1
	local info = debug.getinfo(2, "S")
	if info then
		local key = (info.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(info.linedefined)
		samplesSelf[key] = (samplesSelf[key] or 0) + 1
	end
	local seen = {}
	for level = 2, 60 do
		local i2 = debug.getinfo(level, "S")
		if not i2 then
			break
		end
		local key = (i2.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(i2.linedefined)
		if not seen[key] then
			seen[key] = true
			samplesIncl[key] = (samplesIncl[key] or 0) + 1
		end
	end
end

local function Median(list)
	local copy = {}
	for i, v in ipairs(list) do
		copy[i] = v
	end
	table.sort(copy)
	local n = #copy
	if n == 0 then
		return 0
	end
	if n % 2 == 1 then
		return copy[(n + 1) / 2]
	end
	return (copy[n / 2] + copy[n / 2 + 1]) / 2
end

local function Max(list)
	local m = 0
	for _, v in ipairs(list) do
		if v > m then
			m = v
		end
	end
	return m
end

local function Fmt(v)
	return string.format("%.2f", v)
end

-- The addon's log entries of one opening and its frames: the highest sequence number seen, and the count per event
-- (module/event) of the entries after it. The ring keeps the newest 500 entries.
local function LogMark()
	local mark = 0
	for _, e in ipairs(Agio.GetLogs()) do
		if (e.seq or 0) > mark then
			mark = e.seq
		end
	end
	return mark
end
local function CountLogsSince(mark)
	local counts = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if (e.seq or 0) > mark then
			local key = tostring(e.module) .. "/" .. tostring(e.event)
			counts[key] = (counts[key] or 0) + 1
		end
	end
	return counts
end

-- Cold openings (once each, not in the medians). The first opening after the load comes before any warm-up. The publish
-- opening comes after a pricebook publish (Pricebook.Set emits PRICEBOOK_PUBLISHED): the item keys and the Top sellers ranking
-- are rebuilt, as they are after a data change in the game; the opening after it is the next one.
local auctioneerRoute = ROUTES[1]
local COLD = {}
local function MeasureOpening(route)
	P.cur = { steps = {} }
	local mark = LogMark()
	P.on = true
	local t0 = clockMs()
	route.open()
	local ms = clockMs() - t0
	P.on = false
	local steps = {}
	for name, e in pairs(P.cur.steps) do
		steps[#steps + 1] = { name = name, ms = e.excl }
	end
	P.cur = nil
	table.sort(steps, function(a, b) return a.ms > b.ms end)
	return { ms = ms, steps = steps, logs = CountLogsSince(mark) }
end
local function CloseAndSettle(route)
	smoke.RunTimers()
	Simulate(SETTLE_SEC, NewWatch())
	route.close()
	Simulate(1, NewWatch())
end
COLD.first = MeasureOpening(auctioneerRoute)
CloseAndSettle(auctioneerRoute)

-- Warm-up: one opening per route, not measured.
for _, route in ipairs(ROUTES) do
	route.open()
	smoke.RunTimers()
	Simulate(SETTLE_SEC, NewWatch())
	route.close()
	Simulate(1, NewWatch())
end

Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "active" })
COLD.publish = MeasureOpening(auctioneerRoute)
CloseAndSettle(auctioneerRoute)
COLD.second = MeasureOpening(auctioneerRoute)
CloseAndSettle(auctioneerRoute)

-- Timed rounds. Each round: the opening, then the simulated frames.
for _, route in ipairs(ROUTES) do
	local r = { openMs = {}, steps = {}, watches = {}, names = {}, logs = {} }
	-- The sampling of this route only.
	samplesSelf, samplesIncl, sampleTotal = {}, {}, 0
	local nameSeen = {}
	for round = 1, ROUNDS do
		-- The steps are the opening only: the callbacks of the simulated frames are measured by Simulate (byName).
		P.cur = { steps = {} }
		local mark = LogMark()
		P.on = true
		debug.sethook(Hook, "", 1000)
		local t0 = clockMs()
		route.open()
		local openMs = clockMs() - t0
		P.on = false
		debug.sethook()
		local watch = Simulate(SETTLE_SEC, NewWatch())
		table.insert(r.logs, CountLogsSince(mark))
		table.insert(r.openMs, openMs)
		table.insert(r.watches, watch)
		for name, e in pairs(P.cur.steps) do
			if not nameSeen[name] then
				nameSeen[name] = true
				table.insert(r.names, name)
				r.steps[name] = {}
			end
			r.steps[name][round] = e.excl
			r.calls = r.calls or {}
			r.calls[name] = r.calls[name] or {}
			r.calls[name][round] = e.n
		end
		P.cur = nil
		route.close()
		collectgarbage("collect")
	end
	-- A step that did not run in a round counts as zero there.
	for _, name in ipairs(r.names) do
		for round = 1, ROUNDS do
			r.steps[name][round] = r.steps[name][round] or 0
		end
	end
	r.calls = r.calls or {}
	for _, name in ipairs(r.names) do
		r.calls[name] = r.calls[name] or {}
		for round = 1, ROUNDS do
			r.calls[name][round] = r.calls[name][round] or 0
		end
	end
	r.sampling = { self = samplesSelf, incl = samplesIncl, total = sampleTotal }
	route.result = r
end

-- Selections: a click on an item row, in the Buy tab, in browse (Ver subasta), and in the buy lists window (which loads the item
-- into the Buy tab with the same call). Cold: an item not selected before (a new id each round). Warm: the same item again.
-- Each click is timed with the collector running; the frames inside it are sampled; the memory it leaves is read in a
-- separate pass with the collector stopped.
local function BuyViewOf()
	return browseFrame._viewOf and browseFrame._viewOf("buy") or nil
end
local SEL_ROUTES = {
	{ key = "buy", open = OpenAuctioneer, close = CloseAuctioneer, select = function(id) return BuyViewOf():SelectItemById(id) end },
	{ key = "browse", open = OpenBrowse, close = CloseBrowse, select = function(id) return BuyViewOf():SelectItemById(id) end },
	{ key = "lists", open = OpenAuctioneer, close = CloseAuctioneer, select = function(id) return Agio.UI.AHFrame.ShowBuyItem(id) end },
}
local SELECTION = {}
local function SelectionSample(fn)
	samplesSelf, samplesIncl, sampleTotal = {}, {}, 0
	debug.sethook(Hook, "", 1000)
	fn()
	debug.sethook()
	return { self = samplesSelf, incl = samplesIncl, total = sampleTotal }
end
for routeIndex, sel in ipairs(SEL_ROUTES) do
	sel.open()
	smoke.RunTimers()
	Simulate(SETTLE_SEC, NewWatch())
	local warmId = 100000 + 3 * (1000 + routeIndex)
	sel.select(warmId)
	smoke.RunTimers()
	local out = { cold = { ms = {} }, warm = { ms = {} } }
	for round = 1, ROUNDS do
		local coldId = 100000 + 3 * (3000 + 100 * routeIndex + round)
		local t0 = clockMs()
		out.cold.sampling = SelectionSample(function() sel.select(coldId) end)
		table.insert(out.cold.ms, clockMs() - t0)
		Simulate(1, NewWatch())
		t0 = clockMs()
		out.warm.sampling = SelectionSample(function() sel.select(warmId) end)
		table.insert(out.warm.ms, clockMs() - t0)
		Simulate(1, NewWatch())
	end
	-- Memory of the clicks: the collector stopped, one click at a time (cold, then warm).
	out.cold.kb, out.warm.kb = {}, {}
	for round = 1, ROUNDS do
		collectgarbage("collect")
		collectgarbage("stop")
		local coldId = 100000 + 3 * (6000 + 100 * routeIndex + round)
		local k0 = collectgarbage("count")
		sel.select(coldId)
		table.insert(out.cold.kb, collectgarbage("count") - k0)
		k0 = collectgarbage("count")
		sel.select(warmId)
		table.insert(out.warm.kb, collectgarbage("count") - k0)
		collectgarbage("restart")
		Simulate(1, NewWatch())
	end
	sel.close()
	Simulate(1, NewWatch())
	SELECTION[sel.key] = out
end

-- ---------------------------------------------------------------------------
-- The server's answer after a click (#71): a stub of the search results the client keeps, and the result events the client
-- sends in a row (UPDATED for the first page, ADDED for each next one, one event a few frames apart). Every event is timed as a
-- whole (the event hub and its listeners), and the frames after the click are watched for 2 s.
-- ---------------------------------------------------------------------------
local ANSWER_ROWS = 200   -- offers of one answer, at every scale (the server's answer, not the data set)
local ANSWER_PAGE = 50    -- offers of one event
local ANSWER_WATCH_SEC = 2
local answer = { itemID = nil, rows = {}, shown = 0, queries = 0 }

if type(_G.C_AuctionHouse) ~= "table" then
	_G.C_AuctionHouse = {}
end
local CAH = _G.C_AuctionHouse
CAH.IsThrottledMessageSystemReady = function() return true end
CAH.SendSearchQuery = function()
	answer.queries = answer.queries + 1
	return true
end
CAH.SearchForItemKeys = function() return true end
CAH.HasSearchResults = function() return true end
CAH.HasFullCommoditySearchResults = function() return true end
CAH.HasFullItemSearchResults = function() return true end
CAH.GetNumCommoditySearchResults = function(itemID)
	return tonumber(itemID) == answer.itemID and answer.shown or 0
end
CAH.GetCommoditySearchResultInfo = function(itemID, index)
	if tonumber(itemID) == answer.itemID and index <= answer.shown then
		return answer.rows[index]
	end
	return nil
end
CAH.GetNumItemSearchResults = function(itemKey)
	local id = type(itemKey) == "table" and tonumber(itemKey.itemID) or tonumber(itemKey)
	return id == answer.itemID and answer.shown or 0
end
CAH.GetItemSearchResultInfo = function(itemKey, index)
	local id = type(itemKey) == "table" and tonumber(itemKey.itemID) or tonumber(itemKey)
	if id == answer.itemID and index <= answer.shown then
		return answer.rows[index]
	end
	return nil
end

-- The offers of one answer: commodity rows (a unit price) or item auction rows (a buyout), invented and deterministic.
local function AnswerRows(id, commodity)
	local rows = {}
	local base = 800 + Rand(20000)
	for i = 1, ANSWER_ROWS do
		local unit = base + Rand(3000)
		local qty = 1 + Rand(20)
		if commodity then
			rows[i] = { unitPrice = unit, quantity = qty, numOwnerItems = 0, containsOwnerItem = false, totalNumberOfOwners = 1, timeLeftSeconds = 2 }
		else
			rows[i] = {
				auctionID = 9000000 + i, itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
				buyoutAmount = unit * qty, bidAmount = 0, minBid = unit * qty, quantity = qty,
				containsOwnerItem = false, numOwnerItems = 0, timeLeftSeconds = 2, totalNumberOfOwners = 1,
			}
		end
	end
	return rows
end

-- The repaints and work an answer can trigger, counted through the closures that hold them. The listeners of the answer
-- events are measured as the openings' listeners are (each one under its file and line).
local answerWraps = false
local function WrapAnswerPath()
	if answerWraps then
		return
	end
	answerWraps = true
	local QueryApi = Agio.AH.Query
	WrapField(QueryApi, "RecordSearchAbsent", "query.absent")
	WrapField(QueryApi, "GetSearchOffers", "query.offers")
	WrapField(Agio.PriceFeed, "Publish", "feed.publish")
	WrapField(Agio.PriceLatest, "Put", "latest.put")
	WrapField(Agio.PriceLatest, "Publish", "latest.publish")
	-- The windows that take the live prices: each subscriber's onChange, under its name (PriceFeed reads it at each delivery).
	local subscriptions = UpvalueValue(Agio.PriceFeed.Publish, "subscriptions", 2) or {}
	for _, sub in ipairs(subscriptions) do
		if type(sub.opts) == "table" and type(sub.opts.onChange) == "function" then
			sub.opts.onChange = Measured("subscriber " .. tostring(sub.name), sub.opts.onChange)
		end
	end
	-- The client's search-result calls: how many of them one answer makes (each one is a call into the client).
	for _, name in ipairs({ "GetNumCommoditySearchResults", "GetCommoditySearchResultInfo", "GetNumItemSearchResults", "GetItemSearchResultInfo" }) do
		WrapField(_G.C_AuctionHouse, name, "client." .. name)
	end
	-- The Buy tab's own answer handler: the listener of the search events that holds it (its "handler" upvalue).
	local handle = nil
	for _, name in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED" }) do
		local list = UpvalueValue(hub.__scripts.OnEvent, "wowListeners", 2)[name] or {}
		for k = 1, #list do
			local candidate = UpvalueValue(list[k], "handler", 0)
			if type(candidate) == "function" and UpvalueOwner(candidate, "RenderOffers", 0) then
				handle = candidate
			end
		end
	end
	assert(handle, "the Buy tab's search answer handler is not found")
	WrapUpvalue(handle, "RenderItems", "render.items")
	WrapUpvalue(handle, "RenderOffers", "render.offers")
	-- The helpers of the offers paint, reached through the original RenderOffers (the wrapper keeps it as "fn").
	local renderOffers = UpvalueValue(UpvalueValue(handle, "RenderOffers", 0), "fn", 0)
	for _, inner in ipairs({ "LayoutOfferArea", "IsFavoriteEntry", "CurrentBatch" }) do
		WrapUpvalue(renderOffers, inner, "offers." .. inner)
	end
	-- The parts of the view in their own files (BuyFlipBar, BuyHeader, BuyLot).
	local flip, header = UpvalueValue(renderOffers, "flip", 0), UpvalueValue(renderOffers, "header", 0)
	WrapField(flip, "LotSummary", "offers.LotSummary")
	WrapField(flip, "SelectionSummary", "offers.SelectionSummary")
	WrapField(header, "Layout", "offers.header.Layout")
	WrapField(header, "SetTitle", "offers.header.SetTitle")
	WrapField(Agio.MODULES.BuyLot, "ProfitLastRow", "offers.ProfitLastRow")
	local blocksOfView = UpvalueValue(renderOffers, "blocks", 0)
	if type(blocksOfView) == "table" then
		WrapField(blocksOfView, "SyncQtyMax", "offers.blocks.syncQtyMax")
		WrapField(blocksOfView, "ShowEmpty", "offers.blocks.showEmpty")
	end
	WrapField(Agio.AH, "GetOpenHouseKey", "house.openKey")
	local columns = UpvalueValue(renderOffers, "OfferColumns", 0)
	if type(columns) == "table" then
		WrapField(columns, "GetVisible", "offers.columns")
	end
	local chart = UpvalueValue(handle, "sideChart", 0)
	if type(chart) == "table" then
		WrapField(chart, "Refresh", "chart.refresh")
	end
	-- The answers of the other windows are measured too: each listener of the four answer events.
	for _, name in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED" }) do
		WrapListeners(name)
	end
end

-- One click's answer: the events are scheduled as timers, a few frames apart, so the frames of the watch run between them.
-- Each event adds its milliseconds (the whole dispatch) to `into.ms`.
local function ScheduleAnswer(id, commodity, rows, into)
	answer.itemID = id
	answer.rows = rows
	answer.shown = 0
	local prefix = commodity and "COMMODITY_SEARCH_RESULTS_" or "ITEM_SEARCH_RESULTS_"
	local names = { prefix .. "UPDATED", prefix .. "ADDED", prefix .. "ADDED", prefix .. "ADDED" }
	for page = 1, #names do
		local eventName = names[page]
		_G.C_Timer.After(0.25 + (page - 1) * 3 * FRAME, function()
			answer.shown = math.min(ANSWER_ROWS, page * ANSWER_PAGE)
			local t0 = clockMs()
			hub.__scripts.OnEvent(hub, eventName, id)
			into.ms = into.ms + (clockMs() - t0)
			into.events = into.events + 1
		end)
	end
end

-- Merges the steps of one phase into a total: name -> { excl, n }.
local function MergeSteps(total, steps)
	for name, e in pairs(steps) do
		local t = total[name]
		if not t then
			t = { excl = 0, n = 0, kb = 0 }
			total[name] = t
		end
		t.excl = t.excl + e.excl
		t.n = t.n + e.n
		t.kb = t.kb + e.kb
	end
end

local ANSWER_ROUTES = {
	{ key = "buy", open = OpenAuctioneer, close = CloseAuctioneer, select = function(id) return BuyViewOf():SelectItemById(id) end, answers = true },
	{ key = "browse", open = OpenBrowse, close = CloseBrowse, select = function(id) return BuyViewOf():SelectItemById(id) end, answers = false },
	{ key = "lists", open = OpenAuctioneer, close = CloseAuctioneer, select = function(id) return Agio.UI.AHFrame.ShowBuyItem(id) end, answers = true },
}
local ANSWER = {}
WrapAnswerPath()
for routeIndex, route in ipairs(ANSWER_ROUTES) do
	route.open()
	smoke.RunTimers()
	Simulate(SETTLE_SEC, NewWatch())
	local out = { click = {}, answer = {}, slowest = {}, over50 = {}, queries = {}, offers = {}, steps = {}, events = {} }
	for round = 1, ROUNDS do
		-- Commodity and item auction alternate; the ids are new in each round (cold), as a player's first click of an item.
		local commodity = round % 2 == 1
		local id = 100000 + 3 * (9000 + 100 * routeIndex + round)
		if (id % 2 == 0) ~= commodity then
			id = id + 3
		end
		local into = { ms = 0, events = 0 }
		local queries0 = answer.queries
		local rows = AnswerRows(id, commodity)
		P.cur = { steps = {} }
		P.on = true
		local t0 = clockMs()
		route.select(id)
		local clickMs = clockMs() - t0
		local clickSteps = P.cur.steps
		P.cur = { steps = {} }
		if route.answers then
			ScheduleAnswer(id, commodity, rows, into)
		end
		local watch = Simulate(ANSWER_WATCH_SEC, NewWatch())
		local answerSteps = P.cur.steps
		P.on = false
		P.cur = nil
		MergeSteps(out.steps, clickSteps)
		MergeSteps(out.steps, answerSteps)
		table.insert(out.click, clickMs)
		table.insert(out.answer, into.ms)
		table.insert(out.events, into.events)
		table.insert(out.slowest, watch.slowestFrameMs)
		table.insert(out.over50, watch.watchOver50)
		table.insert(out.queries, answer.queries - queries0)
		table.insert(out.offers, route.answers and answer.shown or 0)
	end
	route.close()
	Simulate(1, NewWatch())
	ANSWER[route.key] = out
	-- A round's steps are summed over the rounds: the report divides them by ROUNDS.
	out.rounds = ROUNDS
end

-- The memory of one selection and its answer (the collector stopped), per call: where the garbage of a click comes from.
local ANSWER_GARBAGE_ROUNDS = 3
local ANSWER_KB = {}
for routeIndex, route in ipairs(ANSWER_ROUTES) do
	route.open()
	smoke.RunTimers()
	Simulate(1, NewWatch())
	local g = { total = {}, steps = {}, offers = 0, click = {}, clickTotal = {} }
	for round = 1, ANSWER_GARBAGE_ROUNDS do
		local commodity = round % 2 == 1
		local id = 100000 + 3 * (15000 + 100 * routeIndex + round)
		if (id % 2 == 0) ~= commodity then
			id = id + 3
		end
		local rows = AnswerRows(id, commodity)
		local into = { ms = 0, events = 0 }
		collectgarbage("collect")
		collectgarbage("stop")
		local k0 = collectgarbage("count")
		P.cur = { steps = {} }
		P.on, P.kb = true, true
		route.select(id)
		local clickSteps = P.cur.steps
		P.cur = { steps = {} }
		if route.answers then
			ScheduleAnswer(id, commodity, rows, into)
		end
		Simulate(ANSWER_WATCH_SEC, NewWatch())
		local answerSteps = P.cur.steps
		P.on, P.kb = false, false
		P.cur = nil
		local kb = collectgarbage("count") - k0
		collectgarbage("restart")
		g.total[#g.total + 1] = kb
		MergeSteps(g.steps, clickSteps)
		MergeSteps(g.steps, answerSteps)
		MergeSteps(g.click, clickSteps)
		g.clickTotal[#g.clickTotal + 1] = kb
		route.close()
		Simulate(1, NewWatch())
		route.open()
		smoke.RunTimers()
		Simulate(1, NewWatch())
	end
	route.close()
	Simulate(1, NewWatch())
	ANSWER_KB[route.key] = g
end

-- Garbage and created objects: collector stopped, no hook, no timing. One opening per round, then the watch.
local garbage = {}
for _, route in ipairs(ROUTES) do
	local g = { openKB = {}, watchKB = {}, widgets = {}, textures = {}, fontStrings = {}, byName = {} }
	for _ = 1, ROUNDS do
		collectgarbage("collect")
		collectgarbage("stop")
		local w0, t0n, f0 = #widgets, #textures, #fontStrings
		local c0 = collectgarbage("count")
		route.open()
		local c1 = collectgarbage("count")
		table.insert(g.openKB, c1 - c0)
		table.insert(g.widgets, #widgets - w0)
		table.insert(g.textures, #textures - t0n)
		table.insert(g.fontStrings, #fontStrings - f0)
		local watch = NewWatch()
		watch.garbage = true
		Simulate(WATCH_SEC, watch)
		for name, e in pairs(watch.byName) do
			g.byName[name] = (g.byName[name] or 0) + e.kb
		end
		local c2 = collectgarbage("count")
		table.insert(g.watchKB, c2 - c1)
		route.close()
		collectgarbage("restart")
	end
	garbage[route.key] = g
end
collectgarbage("collect")

-- ---------------------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------------------
local report = {}
local function Out(line)
	report[#report + 1] = line
end

Out(string.format("# Auction House opening profile, scale %dx (offline, relative cost, not the client's milliseconds)", SCALE))
Out(string.format("Setup: %d pricebook rows, %d latest prices, %d catalogue records, %d lists x 2 groups x %d items, "
	.. "%d sales, %d purchases, %d log rows. Setup took %s ms. Listeners of AUCTION_HOUSE_SHOW wrapped: %d.",
	ITEM_COUNT, LATEST_COUNT, CATALOG_COUNT, LIST_COUNT, LIST_ITEMS, SALE_COUNT, BUY_COUNT, LOG_COUNT, Fmt(setupMs), listenerCount))
Out(string.format("Wrapped functions: %d (not found: %s). Frames are simulated: %d s of frames after each opening (the product's watch is %d s).",
	wrapped, #notWrapped > 0 and table.concat(notWrapped, ", ") or "none", SETTLE_SEC, WATCH_SEC))

for _, route in ipairs(ROUTES) do
	local r = route.result
	local g = garbage[route.key]
	Out("")
	Out(string.format("## Route: %s", route.key))
	if route == auctioneerRoute then
		Out("Cold openings of the auctioneer route (once each, not in the medians):")
		local function ColdLine(label, c)
			local top = {}
			for i = 1, math.min(5, #c.steps) do
				top[#top + 1] = string.format("%s %s", c.steps[i].name, Fmt(c.steps[i].ms))
			end
			Out(string.format("  %s: %s ms; steps: %s", label, Fmt(c.ms), table.concat(top, ", ")))
		end
		ColdLine("first opening after the load", COLD.first)
		ColdLine("first opening after a pricebook publish", COLD.publish)
		ColdLine("the next opening", COLD.second)
	end
	Out(string.format("Opening (the synchronous work of the call): median %s ms, max %s ms", Fmt(Median(r.openMs)), Fmt(Max(r.openMs))))
	Out("")
	Out("| Step (own time, ms) | median | max | calls per opening (median) |")
	Out("|---|---:|---:|---:|")
	local names = {}
	for _, name in ipairs(r.names) do
		names[#names + 1] = name
	end
	table.sort(names, function(a, b)
		return Max(r.steps[a]) > Max(r.steps[b])
	end)
	for i = 1, math.min(#names, 30) do
		local name = names[i]
		Out(string.format("| %s | %s | %s | %d |", name, Fmt(Median(r.steps[name])), Fmt(Max(r.steps[name])), Median(r.calls[name])))
	end
	Out("")
	local longest, slow, cbs, wOver, allOver = {}, {}, {}, {}, {}
	for i, w in ipairs(r.watches) do
		longest[i] = w.longest.ms
		slow[i] = w.slowestFrameMs
		cbs[i] = w.callbacks
		wOver[i] = w.watchOver50
		allOver[i] = w.allOver50
	end
	local last = r.watches[#r.watches]
	Out(string.format("Longest single callback in the %d s of frames: median %s ms, max %s ms (last round: %s, at %s s)",
		SETTLE_SEC, Fmt(Median(longest)), Fmt(Max(longest)), last.longest.name, Fmt(last.longest.atSec)))
	Out(string.format("Frames over 50 ms in the first %d s: median %d, max %d. Slowest simulated frame in those %d s: median %s ms, max %s ms.",
		WATCH_SEC, Median(wOver), Max(wOver), WATCH_SEC, Fmt(Median(slow)), Fmt(Max(slow))))
	Out(string.format("Frames over 50 ms in all %d s: median %d, max %d. Callbacks run after the opening: median %d, max %d.",
		SETTLE_SEC, Median(allOver), Max(allOver), Median(cbs), Max(cbs)))
	Out("")
	Out("| Repeated opening | median | max |")
	Out("|---|---:|---:|")
	Out(string.format("| Widgets created | %d | %d |", Median(g.widgets), Max(g.widgets)))
	Out(string.format("| Textures created | %d | %d |", Median(g.textures), Max(g.textures)))
	Out(string.format("| FontStrings created | %d | %d |", Median(g.fontStrings), Max(g.fontStrings)))
	Out(string.format("| Garbage of the opening, KB | %s | %s |", Fmt(Median(g.openKB)), Fmt(Max(g.openKB))))
	Out(string.format("| Garbage of the next %d s, KB | %s | %s |", WATCH_SEC, Fmt(Median(g.watchKB)), Fmt(Max(g.watchKB))))

	-- The callbacks of the frames, by name over the rounds: runs per round, the slowest run and the time per round.
	local byName, order = {}, {}
	for _, w in ipairs(r.watches) do
		for name, e in pairs(w.byName) do
			local a = byName[name]
			if not a then
				a = { runs = {}, maxMs = 0, sumMs = {} }
				byName[name] = a
				order[#order + 1] = name
			end
			a.runs[#a.runs + 1] = e.n
			a.sumMs[#a.sumMs + 1] = e.sumMs
			if e.maxMs > a.maxMs then
				a.maxMs = e.maxMs
			end
		end
	end
	table.sort(order, function(x, y)
		return byName[x].maxMs > byName[y].maxMs
	end)
	Out("")
	Out(string.format("Callbacks of the %d s of frames, slowest first (per round):", SETTLE_SEC))
	Out("| Callback | runs per round | time per round, median ms | slowest run, ms |")
	Out("|---|---:|---:|---:|")
	for i = 1, math.min(#order, 12) do
		local a = byName[order[i]]
		Out(string.format("| %s | %d | %s | %s |", order[i], Median(a.runs), Fmt(Median(a.sumMs)), Fmt(a.maxMs)))
	end

	-- The log events of one opening and its frames (every level), median count per opening.
	local logEvents, logOrder = {}, {}
	for _, counts in ipairs(r.logs) do
		for key in pairs(counts) do
			if not logEvents[key] then
				logEvents[key] = {}
				logOrder[#logOrder + 1] = key
			end
		end
	end
	for _, key in ipairs(logOrder) do
		for i, counts in ipairs(r.logs) do
			logEvents[key][i] = counts[key] or 0
		end
	end
	table.sort(logOrder, function(x, y)
		return Median(logEvents[x]) > Median(logEvents[y])
	end)
	Out("")
	Out("Log events of one opening and its frames (per opening):")
	for i = 1, math.min(#logOrder, 14) do
		Out(string.format("  %s: median %d, max %d", logOrder[i], Median(logEvents[logOrder[i]]), Max(logEvents[logOrder[i]])))
	end

	local garbageOrder = {}
	for name in pairs(g.byName) do
		garbageOrder[#garbageOrder + 1] = name
	end
	table.sort(garbageOrder, function(x, y)
		return g.byName[x] > g.byName[y]
	end)
	Out("")
	Out(string.format("Garbage of the next %d s by callback, KB per round (collector stopped):", WATCH_SEC))
	Out("| Callback | KB per round |")
	Out("|---|---:|")
	for i = 1, math.min(#garbageOrder, 8) do
		Out(string.format("| %s | %s |", garbageOrder[i], Fmt(g.byName[garbageOrder[i]] / ROUNDS)))
	end
end

-- The functions the sampling hook saw most, per route (the timed openings only).
local function TopOf(map, n)
	local list = {}
	for k, v in pairs(map) do
		list[#list + 1] = { k = k, v = v }
	end
	table.sort(list, function(a, b)
		return a.v > b.v
	end)
	local out = {}
	for i = 1, math.min(n, #list) do
		out[i] = list[i]
	end
	return out
end
for _, route in ipairs(ROUTES) do
	local s = route.result.sampling
	Out("")
	Out(string.format("## Sampling hook, route %s (%d samples, one every 1000 VM instructions, the openings only)", route.key, s.total))
	Out("| Function (file:line) | self % | inclusive % |")
	Out("|---|---:|---:|")
	for _, e in ipairs(TopOf(s.self, 15)) do
		Out(string.format("| %s | %s | %s |", e.k, Fmt(100 * e.v / s.total), Fmt(100 * (s.incl[e.k] or 0) / s.total)))
	end
end

-- Errors the addon logged while it ran (SafeCall logs what it catches): a profile that hides one is not a measure.
local errors = {}
for _, e in ipairs(Agio.GetLogs()) do
	if e.level == "error" then
		errors[#errors + 1] = tostring(e.module) .. "/" .. tostring(e.event) .. ": " .. tostring(e.message)
	end
end
Out("")
Out(string.format("Errors logged during the run: %d", #errors))
for i = 1, math.min(#errors, 10) do
	Out("  " .. errors[i])
end

Out("")
Out("## Selections of an item (a click on its row; cold = not selected before, warm = the same item again)")
Out("| Route | Kind | median ms | max ms | garbage KB median | top self (sampled) | top inclusive (sampled) |")
Out("|---|---|---:|---:|---:|---|---|")
for _, sel in ipairs(SEL_ROUTES) do
	for _, kind in ipairs({ "cold", "warm" }) do
		local k = SELECTION[sel.key][kind]
		local function Top(map, n)
			local list = {}
			for name, count in pairs(map or {}) do
				list[#list + 1] = { name = name, count = count }
			end
			table.sort(list, function(a, b) return a.count > b.count end)
			local parts = {}
			for i = 1, math.min(n, #list) do
				parts[#parts + 1] = string.format("%s %d%%", list[i].name, math.floor(100 * list[i].count / math.max(1, k.sampling.total) + 0.5))
			end
			return table.concat(parts, "; ")
		end
		Out(string.format("| %s | %s | %s | %s | %s | %s | %s |", sel.key, kind, Fmt(Median(k.ms)), Fmt(Max(k.ms)), Fmt(Median(k.kb)),
			Top(k.sampling.self, 4), Top(k.sampling.incl, 6)))
	end
end


-- The memory of the selections and answers, per route (KB, the collector stopped), the largest steps first.
Out("")
Out("## Garbage of one selection and its answer (KB, the collector stopped; the largest steps first)")
for _, route in ipairs(ANSWER_ROUTES) do
	local g = ANSWER_KB[route.key]
	Out(string.format("Route %s: %s KB in total per selection (median of %d).", route.key, Fmt(Median(g.total)), ANSWER_GARBAGE_ROUNDS))
	local order = {}
	for name in pairs(g.steps) do
		order[#order + 1] = name
	end
	table.sort(order, function(x, y) return g.steps[x].kb > g.steps[y].kb end)
	for i = 1, math.min(#order, 10) do
		local e = g.steps[order[i]]
		Out(string.format("  %s: %s KB, %.1f calls per selection", order[i], Fmt(e.kb / ANSWER_GARBAGE_ROUNDS), e.n / ANSWER_GARBAGE_ROUNDS))
	end
	Out(string.format("  the click alone (no answer): %s KB in total per click (median of %d); largest steps:", Fmt(Median(g.clickTotal)), ANSWER_GARBAGE_ROUNDS))
	local clickOrder = {}
	for name in pairs(g.click) do
		clickOrder[#clickOrder + 1] = name
	end
	table.sort(clickOrder, function(x, y) return g.click[x].kb > g.click[y].kb end)
	for i = 1, math.min(#clickOrder, 6) do
		local e = g.click[clickOrder[i]]
		Out(string.format("    %s: %s KB, %.1f calls per click", clickOrder[i], Fmt(e.kb / ANSWER_GARBAGE_ROUNDS), e.n / ANSWER_GARBAGE_ROUNDS))
	end
end

-- The answer, per route: the click, the answer's events, the slowest frame of the watch, and the calls per selection.
local ANSWER_REPAINTS = {
	"render.items", "render.offers", "chart.refresh", "query.absent", "query.offers", "feed.publish", "latest.put",
	"latest.publish", "index.join", "emit HOUSE_PRICES_UPDATED", "emit BROWSE_INDEX_CHANGED", "emit ITEM_INFO_UPDATED",
	"emit AH_BUY_SELECTION_CHANGED",
}
local ANSWER_PREFIXES = { "subscriber ", "client.", "index.", "emit HOUSE_", "emit BROWSE_", "emit ITEM_", "emit AH_" }
--- The steps of a route that the repaint table names: the fixed ones and the ones under a prefix (any route ran them).
local function RepaintNames()
	local names, seen = {}, {}
	local function add(name)
		if not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	for _, name in ipairs(ANSWER_REPAINTS) do
		add(name)
	end
	for _, route in ipairs(ANSWER_ROUTES) do
		for name in pairs(ANSWER[route.key].steps) do
			for _, prefix in ipairs(ANSWER_PREFIXES) do
				if name:sub(1, #prefix) == prefix then
					add(name)
				end
			end
		end
	end
	table.sort(names)
	return names
end
Out("")
Out(string.format("## After one click: the server's answer (%d offers in 4 events, the first 0.25 s after the click), %d s of frames",
	ANSWER_ROWS, ANSWER_WATCH_SEC))
Out("| Route | Click ms, median / max | Answer ms (Agio's events), median / max | Slowest frame in 2 s, ms, median / max | Frames over 50 ms, median | Queries sent per click | Rows delivered |")
Out("|---|---:|---:|---:|---:|---:|---:|")
for _, route in ipairs(ANSWER_ROUTES) do
	local a = ANSWER[route.key]
	Out(string.format("| %s | %s / %s | %s / %s | %s / %s | %d | %s | %d |", route.key, Fmt(Median(a.click)), Fmt(Max(a.click)),
		Fmt(Median(a.answer)), Fmt(Max(a.answer)), Fmt(Median(a.slowest)), Fmt(Max(a.slowest)), Median(a.over50),
		Fmt(Median(a.queries)), Median(a.offers)))
end
Out("")
Out("Calls per selection (average over the rounds; the click and its answer together):")
local repaintHeader = { "| Call | " }
for _, route in ipairs(ANSWER_ROUTES) do
	repaintHeader[#repaintHeader + 1] = route.key .. " | "
end
Out(table.concat(repaintHeader))
Out("|---|" .. string.rep("---:|", #ANSWER_ROUTES))
for _, name in ipairs(RepaintNames()) do
	local cells = { "| " .. name .. " | " }
	for _, route in ipairs(ANSWER_ROUTES) do
		local e = ANSWER[route.key].steps[name]
		cells[#cells + 1] = string.format("%.1f | ", e and e.n / ROUNDS or 0)
	end
	Out(table.concat(cells))
end
Out("")
for _, route in ipairs(ANSWER_ROUTES) do
	local steps, order = ANSWER[route.key].steps, {}
	for name in pairs(steps) do
		order[#order + 1] = name
	end
	table.sort(order, function(x, y) return steps[x].excl > steps[y].excl end)
	Out(string.format("Own time per selection, route %s, the most expensive first (ms, calls):", route.key))
	for i = 1, math.min(#order, 12) do
		local e = steps[order[i]]
		Out(string.format("  %s: %s ms, %.1f calls", order[i], Fmt(e.excl / ROUNDS), e.n / ROUNDS))
	end
end

for _, line in ipairs(report) do
	print(line)
end
