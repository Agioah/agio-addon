-- Offline tests of the owner decision that farmed loot never enters the accounting: looting during a farm session writes
-- nothing to the accounting ledger, the item stats or the feed. The session keeps counting in its own tracker
-- (Agio_Farm), and the core keeps no farmed-loot entry point or figure.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/farm_loot_not_accounted.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and configuration value it changes is restored afterwards.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local A = Agio.Accounting
	local Events = Agio.Events
	local EVENTS = Agio.Contracts.EVENTS
	local NOW = 1795300000 + 3600
	local DAY = 86400

	-- One self loot line of the connected character, through the core loot feed (the client's own text, as CHAT_MSG_LOOT).
	local function Looted(key, qty)
		local id = key:match("i:(%d+)")
		local link = "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[Objeto " .. id .. "]|h|r"
		local text = qty > 1 and string.format(_G.LOOT_ITEM_SELF_MULTIPLE, link, qty) or string.format(_G.LOOT_ITEM_SELF, link)
		Events.FireWoWEventForTests("CHAT_MSG_LOOT", text, "Tester", "", "", "Tester")
	end

	-- Runs fn with a fresh store, the farming module on and a fixed clock; restores everything afterwards.
	local function World(fn)
		local savedDb, savedTwDb = _G.AgioDB, Agio.db
		local savedTime, savedUnit = _G.time, _G.UnitName
		_G.time = function() return NOW end
		_G.UnitName = function() return "Tester" end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.FarmSession.ResetForTests()
		A.ResetForTests()
		local ok, err = pcall(fn)
		Agio.FarmSession.ResetForTests()
		_G.AgioDB, Agio.db = savedDb, savedTwDb
		_G.time, _G.UnitName = savedTime, savedUnit
		if not ok then
			error(err, 0)
		end
	end

	-- The movements of the accounting store, read through the ledger (the store is created by the first read).
	local function Movements()
		return Agio.AccountingLedger.Entries(A.Store())
	end

	-- The rows of the accounting window (all characters, the 90-day period): what the Accounting window lists.
	local function FeedRows()
		return Agio.AccountingWindow.Build(A.Store(), { period = "90D", char = "all", nowSec = NOW }).rows
	end

	Test("Farm session: looted items and money are counted by the session only, never by the accounting", function()
		World(function()
			AssertEq(Agio.FarmSession.Start(), true, "the session starts")
			local ledgerBefore = #Movements()
			local feedBefore = #FeedRows()
			Looted("i:2001", 3)
			Looted("i:2002", 1)
			Events.Emit(EVENTS.LOOT_RECORDED, { kind = "money", copper = 1000, source = "wallet" })
			local snap = Agio.FarmSession.GetSnapshot()
			AssertEq(snap.itemCount, 4, "the session counts the looted units")
			AssertEq(snap.money, 1000, "the session counts the looted money")
			AssertEq(#Movements(), ledgerBefore, "no movement of the ledger for the loot")
			AssertEq(#FeedRows(), feedBefore, "the accounting window lists no loot")
			AssertEq(A.GetItemStats("i:2001"), nil, "no item stats for the looted item")
			AssertEq(A.GetItemStats("i:2002"), nil, "no item stats for the other looted item")
			AssertEq(A.RecordFarmedLoot, nil, "the core has no farmed-loot entry point")
		end)
	end)

	Test("Farm session: a loot record with the session stopped is not counted and writes nothing to the accounting", function()
		World(function()
			local ledgerBefore = #Movements()
			Looted("i:2003", 2)
			AssertEq(Agio.FarmSession.GetSnapshot().itemCount, 0, "idle: the session counts nothing")
			AssertEq(#Movements(), ledgerBefore, "no movement of the ledger for the loot")
			AssertEq(A.GetItemStats("i:2003"), nil, "no item stats for the looted item")
		end)
	end)

	Test("Farm session: the accounting item rows have no farmed figure, and the purchases are the only bought units", function()
		World(function()
			A.RecordBuy("i:2004", "Hierba", 4, 4000, NOW - DAY)
			AssertEq(Agio.FarmSession.Start(), true, "the session starts")
			Looted("i:2004", 6)
			local row = nil
			for _, r in ipairs(Agio.AccountingWindow.Build(A.Store(), { period = "90D", char = "all", nowSec = NOW }).items) do
				if r.itemKey == "i:2004" then
					row = r
				end
			end
			AssertTrue(row ~= nil, "the purchased item has a row")
			AssertEq(row.bought, 4, "the purchases are the only bought units")
			AssertEq(row.farmed, nil, "the row has no farmed figure")
			AssertEq(A.GetItemStats("i:2004").boughtQty, 4, "the item stats keep the purchases only")
			AssertEq(A.GetItemStats("i:2004").lootedQty, nil, "the item stats have no looted units")
			AssertEq(Agio.FarmSession.GetSnapshot().itemCount, 6, "the session still counts its six units")
		end)
	end)
end
