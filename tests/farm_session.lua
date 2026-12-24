-- Offline tests of the loot session (Agio_Farm/Core/FarmSession.lua): the self loot lines (single, multiple, pushed),
-- the money of looting, pause and clock, the value modes, the grey items at the vendor price, the minimum, Remove, the gold
-- per hour math, the snapshot kept across a /reload only (saved at logout, restored at a reload, archived once at a real login, a malformed one dropped),
-- the loot feed listening from ready on (idle included), the event throttle, the item data that arrives later from the core,
-- the slash output and the window alpha preference. Prices, item data and the clock are stand-ins, restored afterwards.
-- The archive of a finished session (Reset) is tests/farm_history.lua.
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local L = Agio.FarmSession
	local PE = Agio.PriceEngine
	local Info = Agio.ItemInfo
	local Events = Agio.Events
	local EVENTS = Agio.Contracts.EVENTS

	-- Emissions of FARM_SESSION_CHANGED, counted for the whole run (the listener cannot be removed).
	local emitted = { count = 0, last = nil }
	Events.On(EVENTS.FARM_SESSION_CHANGED, function(snap)
		emitted.count = emitted.count + 1
		emitted.last = snap
	end)

	local function Link(id, name)
		return "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[" .. name .. "]|h|r"
	end

	-- Coin text as the client writes it into money chat lines: each amount followed by its coin texture.
	local function Coins(gold, silver, copper)
		local parts = {}
		if gold then parts[#parts + 1] = gold .. "|TInterface\\MoneyFrame\\UI-GoldIcon:0|t" end
		if silver then parts[#parts + 1] = silver .. "|TInterface\\MoneyFrame\\UI-SilverIcon:0|t" end
		if copper then parts[#parts + 1] = copper .. "|TInterface\\MoneyFrame\\UI-CopperIcon:0|t" end
		return table.concat(parts, " ")
	end

	local function Fire(eventName, ...)
		Events.FireWoWEventForTests(eventName, ...)
	end
	-- A self loot line: the owner (the player the line belongs to) is the connected character by default.
	local function Loot(text, owner)
		Fire("CHAT_MSG_LOOT", text, owner or "Tester", "", "", owner or "Tester")
	end
	local function MoneyLine(text, sender)
		Fire("CHAT_MSG_MONEY", text, sender or "Tester")
	end

	local function IdOf(key)
		return Agio.ItemKey.ToID(key)
	end

	-- The clock of the snapshot tests: an epoch time in 2027, so the farm history cutoffs read as they do in the game.
	local T0 = 1800000000

	-- The client's logout (PLAYER_LOGOUT, which also fires on /reload) and entering world of a client run: a /reload
	-- (isReloadingUi) or a real login (isInitialLogin).
	local function Logout()
		Fire("PLAYER_LOGOUT")
	end
	local function EnterWorld(reloading)
		if reloading then
			Fire("PLAYER_ENTERING_WORLD", false, true)
		else
			Fire("PLAYER_ENTERING_WORLD", true, false)
		end
	end

	-- The archived sessions of the farm history (AgioFarmDB), read without the history module.
	local function Archived()
		local db = _G.AgioFarmDB
		return db and #(db.sessions or {}) or 0
	end

	-- The log lines of fn: { level, evt, data } in order.
	local function CaptureLog(fn)
		local lines = {}
		local saved = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			lines[#lines + 1] = { level = level, evt = evt, data = data }
			return saved(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = saved
		if not ok then
			error(err, 0)
		end
		return lines
	end

	local function FindLog(lines, evt)
		for i = 1, #lines do
			if lines[i].evt == evt then
				return lines[i]
			end
		end
		return nil
	end

	-- Runs fn with a fresh database, a clock (clock.now = epoch, clock.mono = GetTime), prices
	-- (prices.ref, prices.vendor, prices.dis by item id) and item data (info.names, info.icons, info.qualities).
	local function World(fn)
		local saved = {
			time = _G.time, getTime = _G.GetTime, unitName = _G.UnitName, timer = _G.C_Timer,
			db = _G.AgioDB, twdb = Agio.db, farmdb = _G.AgioFarmDB,
			ref = PE.GetReference, vendor = PE.GetVendorInfo, describe = Agio.Disenchant.Describe,
			name = Info.Name, icon = Info.InstantIcon, quality = Info.Quality,
		}
		local clock = { now = 1000, mono = 0 }
		local prices = { ref = {}, vendor = {}, dis = {} }
		local info = { names = {}, icons = {}, qualities = {} }
		_G.time = function() return clock.now end
		_G.GetTime = function() return clock.mono end
		_G.UnitName = function() return "Tester" end
		_G.C_Timer = nil
		_G.AgioDB = nil
		_G.AgioFarmDB = nil
		Agio.db = nil
		Agio.Config.Init()
		PE.GetReference = function(key) return prices.ref[IdOf(key)] end
		PE.GetVendorInfo = function(key) return { sell = prices.vendor[IdOf(key)] or 0, buy = 0 } end
		Agio.Disenchant.Describe = function(id) return { value = prices.dis[id] } end
		Info.Name = function(key) return info.names[IdOf(key)] end
		Info.InstantIcon = function(key) return info.icons[IdOf(key)] end
		Info.Quality = function(key) return info.qualities[IdOf(key)] end
		L.ResetForTests()
		local ok, err = pcall(fn, clock, prices, info)
		_G.time, _G.GetTime, _G.UnitName, _G.C_Timer = saved.time, saved.getTime, saved.unitName, saved.timer
		_G.AgioDB, Agio.db, _G.AgioFarmDB = saved.db, saved.twdb, saved.farmdb
		PE.GetReference, PE.GetVendorInfo = saved.ref, saved.vendor
		Agio.Disenchant.Describe = saved.describe
		Info.Name, Info.InstantIcon, Info.Quality = saved.name, saved.icon, saved.quality
		L.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function Item(snap, itemKey)
		for i = 1, #snap.items do
			if snap.items[i].itemKey == itemKey then
				return snap.items[i]
			end
		end
		return nil
	end

	Test("FarmSession lines: a single, a multiple and a pushed self line are counted; another player's line is ignored", function()
		World(function(clock, prices)
			prices.ref[100] = 500
			AssertEq(L.Start(), true, "the session starts")
			Loot("Recibes botín: " .. Link(100, "Hoja") .. ".")
			Loot("Recibes botín: " .. Link(100, "Hoja") .. "x3.")
			Loot("Recibes objeto: " .. Link(100, "Hoja") .. ".")
			Loot("Bob recibe botín: " .. Link(100, "Hoja") .. ".", "Bob")
			local snap = L.GetSnapshot()
			AssertEq(snap.itemCount, 5, "1 + 3 + 1 units; the other player's line adds nothing")
			AssertEq(#snap.items, 1, "one stored item")
			AssertEq(snap.items[1].itemKey, "i:100", "the item key comes from the link")
			AssertEq(snap.items[1].qty, 5, "the quantity adds up")
			AssertEq(snap.itemsValue, 2500, "5 units at 500 copper")
		end)
	end)

	Test("FarmSession money: the coin texts of the player's own money lines are counted; a loot line carries no money", function()
		World(function()
			L.Start()
			MoneyLine("Saqueas " .. Coins(1, 2, 5))
			MoneyLine("Tu parte del botín es " .. Coins(nil, 50, nil))
			Loot("Saqueas " .. Coins(9, nil, nil))
			local snap = L.GetSnapshot()
			AssertEq(snap.money, 15205, "1 gold 2 silver 5 copper plus 50 silver")
			AssertEq(snap.total, 15205, "money is the whole total when nothing was looted")
		end)
	end)

	Test("FarmSession pause: a paused session records nothing and its clock stops; resume continues the clock", function()
		World(function(clock)
			L.Start()
			clock.now = 1200
			AssertEq(L.Pause(), true, "running pauses")
			MoneyLine("Saqueas " .. Coins(nil, nil, 10))
			clock.now = 1500
			local paused = L.GetSnapshot()
			AssertEq(paused.state, "paused", "the state is paused")
			AssertEq(paused.elapsedSeconds, 200, "the clock stopped at the pause")
			AssertEq(paused.money, 0, "loot during the pause is not counted")
			AssertEq(L.Resume(), true, "paused resumes")
			clock.now = 1600
			MoneyLine("Saqueas " .. Coins(nil, nil, 10))
			local after = L.GetSnapshot()
			AssertEq(after.elapsedSeconds, 300, "the clock counts the running time only")
			AssertEq(after.money, 10, "loot after the resume is counted")
		end)
	end)

	Test("FarmSession listening: the loot feed listens while the addon is loaded, idle included; loot is recorded only while the session runs", function()
		World(function()
			AssertEq(L.IsListening(), true, "the feed listens with no session")
			Loot("Recibes botín: " .. Link(500, "Nada") .. ".")
			AssertEq(L.GetSnapshot().itemCount, 0, "nothing is recorded while idle")
			L.Start()
			Loot("Recibes botín: " .. Link(500, "Nada") .. ".")
			AssertEq(L.GetSnapshot().itemCount, 1, "the loot is recorded once the session runs")
		end)
	end)

	Test("FarmSession value modes: best takes the highest of auction, disenchant and vendor; auction and vendor take only their own", function()
		World(function(clock, prices)
			prices.ref[200] = 500
			prices.dis[200] = 900
			prices.vendor[200] = 300
			prices.vendor[201] = 50
			L.Start()
			Loot("Recibes botín: " .. Link(200, "Anillo") .. ".")
			local best = Item(L.GetSnapshot(), "i:200")
			AssertEq(best.unitValue, 900, "best takes the disenchant value when it is the highest")
			AssertEq(best.source, "disenchant", "the winning source is recorded")
			Agio.Config.Set("farmValueMode", "auction")
			AssertEq(Item(L.GetSnapshot(), "i:200").unitValue, 500, "auction uses the auction reference")
			AssertEq(Item(L.GetSnapshot(), "i:200").source, "auction", "auction source")
			Agio.Config.Set("farmValueMode", "vendor")
			AssertEq(Item(L.GetSnapshot(), "i:200").unitValue, 300, "vendor uses the NPC sell price")
			AssertEq(Item(L.GetSnapshot(), "i:200").source, "vendor", "vendor source")
			Agio.Config.Set("farmValueMode", "best")
			Loot("Recibes botín: " .. Link(201, "Piedra") .. ".")
			local only = Item(L.GetSnapshot(), "i:201")
			AssertEq(only.unitValue, 50, "best falls back to the vendor price when that is the only one")
			AssertEq(only.source, "vendor", "vendor is the source")
			Agio.Config.Set("farmValueMode", "auction")
			AssertEq(Item(L.GetSnapshot(), "i:201").unitValue, 0, "auction has no price for an item with only a vendor price")
			AssertEq(Item(L.GetSnapshot(), "i:201").source, nil, "and no source")
		end)
	end)

	Test("FarmSession live prices: only the items whose price moved are valued again, and a value that stays announces nothing", function()
		World(function(clock, prices)
			prices.ref[200], prices.ref[201] = 500, 70
			L.Start()
			Loot("Recibes botín: " .. Link(200, "Anillo") .. ".")
			Loot("Recibes botín: " .. Link(201, "Piedra") .. ".")
			prices.ref[200], prices.ref[201] = 650, 90
			AssertEq(L.RevalueItems({ "i:200", "i:999" }), 1, "one stored item moved")
			AssertEq(Item(L.GetSnapshot(), "i:200").unitValue, 650, "it takes the new price")
			AssertEq(Item(L.GetSnapshot(), "i:201").unitValue, 70, "the other one is not read again")
			AssertEq(L.RevalueItems({ "i:200" }), 0, "the same value changes nothing")
			L.RevalueItems(nil)
			AssertEq(Item(L.GetSnapshot(), "i:201").unitValue, 90, "nil values every item")
		end)
	end)

	Test("FarmSession grey items: on by default, a grey item is valued at its vendor price in any mode; off, it follows the mode", function()
		World(function(clock, prices, info)
			AssertEq(Agio.Config.Get("farmGreyAtVendor"), true, "the grey vendor valuation is on by default")
			prices.ref[400] = 800
			prices.dis[400] = 900
			prices.vendor[400] = 40
			info.qualities[400] = 0
			prices.ref[401] = 500
			prices.dis[401] = 900
			prices.vendor[401] = 30
			info.qualities[401] = 3
			L.Start()
			Loot("Recibes botín: " .. Link(400, "Cuero basto") .. ".")
			Loot("Recibes botín: " .. Link(401, "Anillo azul") .. ".")
			local grey = Item(L.GetSnapshot(), "i:400")
			AssertEq(grey.unitValue, 40, "best: a grey item is valued at its vendor price, not at the auction or the disenchant value")
			AssertEq(grey.source, "vendor", "best: the grey item's source is the vendor")
			AssertEq(Item(L.GetSnapshot(), "i:401").unitValue, 900, "best: a non-grey item keeps the best value (disenchant)")
			Agio.Config.Set("farmValueMode", "auction")
			AssertEq(Item(L.GetSnapshot(), "i:400").unitValue, 40, "auction: a grey item still counts its vendor price")
			AssertEq(Item(L.GetSnapshot(), "i:400").source, "vendor", "auction: the grey source is the vendor")
			AssertEq(Item(L.GetSnapshot(), "i:401").unitValue, 500, "auction: a non-grey item is valued at the auction")
			AssertEq(Item(L.GetSnapshot(), "i:401").source, "auction", "auction: the non-grey source is the auction")
			AssertEq(L.UnitValue("i:400"), 40, "the loot alert reads the same grey valuation")
			AssertEq(L.UnitValue("i:401"), 500, "the loot alert reads the mode for a non-grey item")
			Agio.Config.Set("farmGreyAtVendor", false)
			AssertEq(Item(L.GetSnapshot(), "i:400").unitValue, 800, "off: a grey item follows the mode again (auction)")
			AssertEq(Item(L.GetSnapshot(), "i:400").source, "auction", "off: the grey source is the auction")
			AssertEq(L.UnitValue("i:400"), 800, "off: the loot alert follows the mode too")
			Agio.Config.Set("farmValueMode", "vendor")
			AssertEq(Item(L.GetSnapshot(), "i:400").unitValue, 40, "off in vendor mode: the vendor price is the mode's own")
			Agio.Config.Set("farmGreyAtVendor", true)
			Agio.Config.Set("farmValueMode", "auction")
			AssertEq(Item(L.GetSnapshot(), "i:400").unitValue, 40, "on again: the grey item is valued at its vendor price")
		end)
	end)

	Test("FarmSession grey items: a grey item whose quality is not cached yet follows the mode until the core reports it", function()
		World(function(clock, prices, info)
			prices.ref[402] = 700
			prices.vendor[402] = 60
			L.Start()
			Loot("Recibes botín: " .. Link(402, "Pieza gris") .. ".")
			AssertEq(Item(L.GetSnapshot(), "i:402").unitValue, 700, "no quality yet: the item follows the mode (best takes the auction)")
			info.qualities[402] = 0
			Fire("ITEM_DATA_LOAD_RESULT", 402, true)
			AssertEq(Item(L.GetSnapshot(), "i:402").unitValue, 60, "the core reports grey: the item is valued at its vendor price")
			AssertEq(Item(L.GetSnapshot(), "i:402").source, "vendor", "and its source is the vendor")
		end)
	end)

	Test("FarmSession totals: every looted item counts and adds to the value, however cheap it is", function()
		World(function(clock, prices)
			prices.ref[300] = 300
			prices.ref[301] = 500
			L.Start()
			Loot("Recibes botín: " .. Link(300, "Cuero") .. ".")
			Loot("Recibes botín: " .. Link(301, "Mena") .. ".")
			local snap = L.GetSnapshot()
			AssertEq(snap.itemCount, 2, "both items count as units")
			AssertEq(snap.itemsValue, 800, "both items add to the value")
			AssertEq(snap.items[1].itemKey, "i:301", "rows sort by line value, the valuable one first")
			AssertEq(snap.items[2].belowMin, nil, "there is no below-minimum flag")
		end)
	end)

	Test("FarmSession Remove: a removed item leaves the totals; a second removal finds nothing", function()
		World(function(clock, prices)
			prices.ref[400] = 100
			L.Start()
			Loot("Recibes botín: " .. Link(400, "Hierba") .. "x2.")
			AssertEq(L.GetSnapshot().itemCount, 2, "two units before the removal")
			AssertEq(L.Remove("i:400"), true, "the item is removed")
			local snap = L.GetSnapshot()
			AssertEq(snap.itemCount, 0, "no units left")
			AssertEq(snap.itemsValue, 0, "no value left")
			AssertEq(L.Remove(Link(400, "Hierba")), false, "a second removal finds nothing")
		end)
	end)

	Test("FarmSession gold per hour: total over the running hours; zero under a minute of running", function()
		World(function(clock)
			L.Start()
			MoneyLine("Saqueas " .. Coins(20, nil, nil))
			clock.now = 1000 + 1800
			local half = L.GetSnapshot()
			AssertEq(half.total, 200000, "20 gold")
			AssertEq(half.goldPerHour, 400000, "20 gold in half an hour is 40 gold an hour")
			L.Reset()
			L.Start()
			MoneyLine("Saqueas " .. Coins(nil, nil, 100))
			clock.now = clock.now + 30
			local short = L.GetSnapshot()
			AssertEq(short.elapsedSeconds, 30, "thirty seconds of running time")
			AssertEq(short.goldPerHour, 0, "no rate under a minute")
		end)
	end)

	Test("FarmSession reload: a running session survives a /reload with its totals and items; its clock counts up to the logout only", function()
		World(function(clock, prices)
			prices.ref[100] = 300
			clock.now = T0
			L.Start()
			MoneyLine("Saqueas " .. Coins(nil, nil, 500))
			Loot("Recibes botín: " .. Link(100, "Hoja") .. "x2.")
			clock.now = T0 + 300
			Logout()
			AssertTrue(_G.AgioFarmDB.farmSession ~= nil, "the logout keeps a snapshot")
			AssertEq(Archived(), 0, "the logout archives nothing")
			-- The /reload: a new client run after 600 s; the gap of the reload is not farm time.
			clock.now = T0 + 900
			L.ResetForTests()
			AssertEq(L.GetState(), "idle", "the new client run starts idle, until its first entering world")
			local before = emitted.count
			EnterWorld(true)
			AssertEq(L.GetState(), "running", "the running session is restored and keeps running")
			AssertTrue(emitted.count > before, "the restored session is announced")
			local snap = L.GetSnapshot()
			AssertEq(snap.money, 500, "the money is restored")
			AssertEq(snap.itemCount, 2, "the item count is restored")
			AssertEq(Item(snap, "i:100").qty, 2, "the item and its quantity are restored")
			AssertEq(snap.elapsedSeconds, 300, "the clock counts up to the logout, not up to the reload")
			clock.now = T0 + 950
			AssertEq(L.GetSnapshot().elapsedSeconds, 350, "and then runs on from the reload")
			AssertEq(_G.AgioFarmDB.farmSession, nil, "the snapshot is removed once restored")
			AssertEq(Archived(), 0, "a reload archives nothing")
		end)
	end)

	Test("FarmSession reload: a paused session survives a /reload paused; its clock stays stopped until it resumes", function()
		World(function(clock)
			clock.now = T0
			L.Start()
			MoneyLine("Saqueas " .. Coins(nil, nil, 100))
			clock.now = T0 + 200
			AssertEq(L.Pause(), true, "the session pauses")
			clock.now = T0 + 300
			Logout()
			clock.now = T0 + 1000
			L.ResetForTests()
			EnterWorld(true)
			AssertEq(L.GetState(), "paused", "the paused session is restored paused")
			AssertEq(L.GetSnapshot().elapsedSeconds, 200, "its clock is the time it ran")
			AssertEq(L.GetSnapshot().money, 100, "its money is restored")
			clock.now = T0 + 1100
			AssertEq(L.GetSnapshot().elapsedSeconds, 200, "the clock is still stopped")
			AssertEq(L.Resume(), true, "the session resumes")
			clock.now = T0 + 1150
			AssertEq(L.GetSnapshot().elapsedSeconds, 250, "the clock runs again from the resume")
			AssertEq(_G.AgioFarmDB.farmSession, nil, "the snapshot is removed once restored")
		end)
	end)

	Test("FarmSession persistence: a death or zone load never resets the session; a same-character reload without event flags restores it", function()
		World(function(clock, prices)
			prices.ref[100] = 300
			clock.now = T0
			L.ResetForTests()
			EnterWorld(false)
			L.Start()
			MoneyLine("Saqueas " .. Coins(nil, nil, 500))
			Loot("Recibes botín: " .. Link(100, "Hoja") .. "x2.")
			clock.now = T0 + 120
			-- Death and the zone load of the ghost do not reset or archive the live session.
			Fire("PLAYER_DEAD")
			Fire("PLAYER_ENTERING_WORLD", false, false)
			AssertEq(L.GetState(), "running", "the session runs after dying")
			AssertEq(L.GetSnapshot().money, 500, "the money stays after dying")
			AssertEq(L.GetSnapshot().itemCount, 2, "the loot stays after dying")
			AssertEq(Archived(), 0, "dying archives nothing")
			clock.now = T0 + 300
			Logout()
			clock.now = T0 + 900
			L.ResetForTests()
			-- A client that does not pass PLAYER_ENTERING_WORLD flags must still restore the same character's session.
			Fire("PLAYER_ENTERING_WORLD")
			AssertEq(L.GetState(), "running", "the same-character session is restored without the reload flag")
			local snap = L.GetSnapshot()
			AssertEq(snap.money, 500, "the money is restored")
			AssertEq(snap.itemCount, 2, "the item is restored")
			AssertEq(snap.elapsedSeconds, 300, "the clock counts up to the save, not the reload gap")
			AssertEq(Archived(), 0, "restoring the same character archives nothing")
			-- Logging out and back in as the same character restores it too.
			clock.now = T0 + 1200
			Logout()
			clock.now = T0 + 1500
			L.ResetForTests()
			EnterWorld(false)
			AssertEq(L.GetState(), "running", "the same character's session survives a real login")
			AssertEq(L.GetSnapshot().money, 500, "and keeps its money")
			AssertEq(Archived(), 0, "a same-character login archives nothing")
		end)
	end)

	Test("FarmSession login: a session saved at logout is archived once at the next real login, under its character, and the session starts idle", function()
		World(function(clock, prices)
			prices.ref[100] = 300
			local C = Agio.Characters
			local realKey = C.GetCurrentKey
			local key = "Tester-Realm"
			local ok, err = pcall(function()
				C.GetCurrentKey = function() return key end
				clock.now = T0
				L.Start()
				MoneyLine("Saqueas " .. Coins(nil, nil, 500))
				Loot("Recibes botín: " .. Link(100, "Hoja") .. "x2.")
				clock.now = T0 + 300
				Logout()
				-- A real login later, as another character: the saved session is filed under the one it was saved with.
				key = "Other-Realm"
				clock.now = T0 + 5000
				L.ResetForTests()
				local lines = CaptureLog(function()
					EnterWorld(false)
				end)
				AssertEq(L.GetState(), "idle", "a real login starts the session idle")
				AssertEq(L.GetSnapshot().money, 0, "nothing carries over")
				AssertEq(_G.AgioFarmDB.farmSession, nil, "the snapshot is removed")
				AssertEq(Archived(), 1, "the session is archived once")
				local rows = Agio.FarmHistory.GetSessions("90D", T0 + 5000)
				AssertEq(#rows, 1, "one archived session in the history")
				AssertEq(rows[1].durationSeconds, 300, "its clock ends at the logout")
				AssertEq(rows[1].endedAt, T0 + 300, "it ended at the logout, not at the login")
				AssertEq(rows[1].money, 500, "its money")
				AssertEq(rows[1].character, "Tester-Realm", "it is filed under the character it was saved with")
				AssertEq(Agio.FarmHistory.GetSessionItems(rows[1].id)[1].qty, 2, "its items")
				AssertTrue(FindLog(lines, "farm.archived") ~= nil, "the archive is logged")
				-- The rest of this client run: the snapshot is gone, so nothing is archived again.
				EnterWorld(false)
				AssertEq(Archived(), 1, "a later entering world archives nothing more")
			end)
			C.GetCurrentKey = realKey
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("FarmSession snapshot: a malformed snapshot is dropped with a warning; the session starts idle and nothing is archived", function()
		World(function(clock)
			clock.now = T0
			local function Good(extra)
				local s = {
					schema = 1,
					state = "running",
					accumulated = 200,
					runStart = T0 + 100,
					startedAt = T0,
					id = "farm-1-1",
					savedAt = T0 + 300,
					money = 5,
					items = {},
					recent = {},
				}
				for k, v in pairs(extra) do
					s[k] = v
				end
				return s
			end
			local cases = {
				{ "not a table", "garbage" },
				{ "another schema", Good({ schema = 2 }) },
				{ "a money that is no number", Good({ money = "lots" }) },
				{ "a running session without its run start", Good({ runStart = false }) },
				{ "an item without a quantity", Good({ items = { ["i:100"] = { link = "[Hoja]" } } }) },
				{ "an unknown state", Good({ state = "idle" }) },
			}
			for _, case in ipairs(cases) do
				L.ResetForTests()
				_G.AgioFarmDB = { farmSession = case[2] }
				local lines = CaptureLog(function()
					EnterWorld(true)
				end)
				AssertEq(L.GetState(), "idle", case[1] .. ": the session starts idle")
				AssertEq(L.GetSnapshot().money, 0, case[1] .. ": nothing is restored")
				AssertEq(_G.AgioFarmDB.farmSession, nil, case[1] .. ": the malformed snapshot is removed")
				AssertEq(Archived(), 0, case[1] .. ": nothing is archived")
				local dropped = FindLog(lines, "farm.snapshot.dropped")
				AssertTrue(dropped ~= nil, case[1] .. ": the drop is logged")
				AssertEq(dropped.level, "warn", case[1] .. ": at warn")
			end
		end)
	end)

	Test("FarmSession logout: only the first entering world of a client run reads the snapshot; an idle logout keeps nothing", function()
		World(function(clock)
			clock.now = T0
			L.ResetForTests()
			EnterWorld(false)
			L.Start()
			clock.now = T0 + 100
			-- A logout that the player cancels: the session still runs in this client run and keeps its snapshot.
			Logout()
			AssertTrue(_G.AgioFarmDB.farmSession ~= nil, "the snapshot is saved")
			-- A zone change of the same client run must not archive the running session.
			Fire("PLAYER_ENTERING_WORLD", false, false)
			AssertEq(L.GetState(), "running", "the running session is not touched by a zone change")
			AssertEq(Archived(), 0, "nothing is archived by the zone change")
			AssertTrue(_G.AgioFarmDB.farmSession ~= nil, "the snapshot stays until the next logout")
			-- A session with no value is not archived; an idle session leaves no snapshot behind.
			L.Reset()
			AssertEq(Archived(), 0, "a session with no value is not archived")
			Logout()
			AssertEq(_G.AgioFarmDB.farmSession, nil, "an idle logout keeps nothing")
			AssertEq(Archived(), 0, "and archives nothing")
		end)
	end)

	Test("FarmSession events: a burst of loot emits at once and once more at the end of the throttle window, with the latest snapshot", function()
		World(function(clock, prices)
			prices.ref[600] = 10
			local pending = {}
			_G.C_Timer = { After = function(sec, fn) pending[#pending + 1] = { sec = sec, fn = fn } end }
			local before = emitted.count
			L.Start()
			AssertEq(emitted.count, before + 1, "the start is announced at once")
			for _ = 1, 10 do
				Loot("Recibes botín: " .. Link(600, "Polvo") .. ".")
			end
			AssertEq(emitted.count, before + 1, "the burst inside the window is not announced at once")
			AssertEq(#pending, 1, "one trailing announcement is scheduled")
			AssertEq(pending[1].sec, 0.25, "at the end of the throttle window")
			clock.mono = 0.3
			pending[1].fn()
			AssertEq(emitted.count, before + 2, "the trailing announcement fires")
			AssertEq(emitted.last.itemCount, 10, "and carries the latest snapshot")
		end)
	end)

	Test("FarmSession item data: name, icon and quality come from the core and fill in when the core reports the item loaded", function()
		World(function(clock, prices, info)
			prices.ref[700] = 100
			L.Start()
			Loot("Recibes botín: " .. Link(700, "Hoja") .. ".")
			local pending = Item(L.GetSnapshot(), "i:700")
			AssertEq(pending.name, nil, "no name while the client has not cached the item")
			AssertEq(pending.icon, nil, "no icon while the client has not cached the item")
			AssertEq(pending.quality, nil, "no quality while the client has not cached the item")
			info.names[700] = "Hoja de prueba"
			info.icons[700] = 133
			info.qualities[700] = 3
			clock.mono = 1
			local before = emitted.count
			Fire("ITEM_DATA_LOAD_RESULT", 700, true)
			AssertEq(emitted.count, before + 1, "the core's load report re-announces the session")
			local filled = Item(L.GetSnapshot(), "i:700")
			AssertEq(filled.name, "Hoja de prueba", "the name comes from the core")
			AssertEq(filled.icon, 133, "the icon comes from the core")
			AssertEq(filled.quality, 3, "the quality comes from the core")
		end)
	end)

	Test("FarmSession memory: a run keeps the session out of AgioDB; the archive and the logout snapshot live in AgioFarmDB", function()
		World(function(clock, prices)
			prices.ref[800] = 200
			L.Start()
			MoneyLine("Saqueas " .. Coins(1, nil, nil))
			Loot("Recibes botín: " .. Link(800, "Gema") .. "x1.")
			clock.now = 1600
			AssertEq(L.Pause(), true, "the pause succeeds")
			AssertEq(L.Resume(), true, "the resume succeeds")
			clock.now = 1700
			AssertEq(L.Reset(), true, "the reset succeeds")
			AssertEq(L.GetState(), "idle", "the session is idle again")
			AssertEq(L.GetSnapshot().money, 0, "the money is cleared")
			AssertEq(_G.AgioDB.farmSession, nil, "the session is not saved in AgioDB")
			AssertEq(_G.AgioDB.farmHistory, nil, "no session history is saved in AgioDB")
			AssertEq(#_G.AgioFarmDB.sessions, 1, "the finished session is archived once, in the addon's own saved file")
		end)
	end)

	Test("FarmSession window alpha: 0.3 to 1.0 in steps of 0.05, default 1.0", function()
		World(function()
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 1, "the default is fully opaque")
			Agio.Config.Set("farmWindowAlpha", 0.82)
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 0.8, "0.82 snaps to 0.80")
			Agio.Config.Set("farmWindowAlpha", 0.5)
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 0.5, "0.5 stays")
			Agio.Config.Set("farmWindowAlpha", 0.1)
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 0.3, "below the minimum is clamped to 0.3")
			Agio.Config.Set("farmWindowAlpha", 2)
			AssertEq(Agio.Config.Get("farmWindowAlpha"), 1, "above the maximum is clamped to 1")
		end)
	end)

	Test("FarmSession slash: /agio loot start, pause and the usage text are printed by the core's /agio handler", function()
		World(function()
			local printed = {}
			local realPrint, realFrame = _G.print, _G.DEFAULT_CHAT_FRAME
			_G.print = function(text)
				printed[#printed + 1] = tostring(text)
			end
			-- Other tests leave a chat frame stub behind: the core prints to it when it exists, so capture it here.
			_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, text)
				printed[#printed + 1] = tostring(text)
			end }
			local ok, err = pcall(function()
				Agio.HandleSlashCommand("farm start")
				Agio.HandleSlashCommand("farm pause")
				Agio.HandleSlashCommand("farm unknown")
			end)
			_G.print, _G.DEFAULT_CHAT_FRAME = realPrint, realFrame
			if not ok then
				error(err, 0)
			end
			local joined = table.concat(printed, "\n")
			local started = Agio.Strings.T("farm", "started")
			local usage = Agio.Strings.T("farm", "usage")
			AssertTrue(joined:find(started, 1, true) ~= nil, "start prints that the session started, in the client language; printed: [" .. joined .. "] expected [" .. started .. "]")
			AssertTrue(joined:find(Agio.Strings.T("farm", "paused"), 1, true) ~= nil, "pause prints the pause text alone, as the prototype's toast")
			AssertTrue(joined:find(usage, 1, true) ~= nil, "no subcommand prints the usage")
		end)
	end)

	Test("FarmSession recent: the last ten looted entries, newest first, with their value; the full totals stay in the session", function()
		World(function(clock, prices)
			L.Start()
			for i = 1, 12 do
				prices.ref[900 + i] = 10 * i
				Loot("Recibes botín: " .. Link(900 + i, "Objeto " .. i) .. ".")
			end
			local snap = L.GetSnapshot()
			AssertEq(#snap.recent, 10, "ten entries")
			AssertEq(snap.recent[1].itemKey, "i:912", "the newest entry comes first")
			AssertEq(snap.recent[10].itemKey, "i:903", "the tenth from the end is the oldest kept")
			AssertEq(snap.recent[1].value, 120, "the value of an entry is its quantity times the unit value")
			AssertEq(snap.itemCount, 12, "the full totals keep all twelve units")
			AssertEq(#snap.items, 12, "the full item list is kept for the archive")
		end)
	end)

	Test("FarmSession gathering: two consecutive Recibes botín lines of one ore are two ore in the session, with fast loot on or off", function()
		World(function(clock, prices)
			prices.ref[2775] = 653
			L.Start()
			-- Fast loot off: the client sends one line per ore, no loot window events.
			Loot("Recibes botín: " .. Link(2775, "Mena de plata") .. ".")
			Loot("Recibes botín: " .. Link(2775, "Mena de plata") .. ".")
			AssertEq(L.GetSnapshot().itemCount, 2, "fast loot off: two lines are two ore")
			-- Fast loot on: the same lines inside a loot start and a loot close.
			Fire("LOOT_READY")
			Loot("Recibes botín: " .. Link(2775, "Mena de plata") .. ".")
			Loot("Recibes botín: " .. Link(2775, "Mena de plata") .. ".")
			Fire("LOOT_CLOSED")
			local snap = L.GetSnapshot()
			AssertEq(snap.itemCount, 4, "fast loot on: two more lines are two more ore")
			AssertEq(Item(snap, "i:2775").qty, 4, "the ore is one item with four units")
		end)
	end)

	Test("FarmSession money: a loot money line of 1g 2s 3c is the wallet change, and it is not mixed with the item value", function()
		local savedMoney = _G.GetMoney
		World(function(clock, prices)
			prices.ref[2775] = 653
			L.Start()
			local wallet = 1000
			_G.GetMoney = function() return wallet end
			-- A money line that is not loot moves the checkpoint to the wallet as it is now.
			MoneyLine("Recibes 1 Oro de correo")
			wallet = wallet + 10203
			MoneyLine("Saqueas " .. Coins(1, 2, 3))
			Loot("Recibes botín: " .. Link(2775, "Mena de plata") .. ".")
			local snap = L.GetSnapshot()
			AssertEq(snap.money, 10203, "the money is the corpse coin: 1g 2s 3c")
			AssertEq(snap.itemsValue, 653, "the item value is only the ore")
			AssertEq(snap.total, 10203 + 653, "the total is the money plus the item value")
		end)
		_G.GetMoney = savedMoney
	end)
end
