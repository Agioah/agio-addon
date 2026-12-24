-- Offline tests for the history request list: every relevance source of Agio.HistoryStore (stock, ledger, the Auction House
-- favorites, lists and sniper, and the history addon's viewed mark) contributes its items, and an excluded source none;
-- the writer (Agio.HistoryWanted.Write) keeps i:<id> keys only, the strongest class per item (requested > relevant > viewed),
-- counts the view days of the last 14 days (at least 3 distinct days), prunes the older view days at save and logs its
-- counts and duration; the request mark is permanent. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local HS = Agio.HistoryStore
local HW = Agio.HistoryWanted
local H = Agio.History365

local function Fresh()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
end

-- Runs setup, then fn, then undo (also when fn fails): a source's test state never leaks into the next test.
local function WithSource(setup, undo, fn)
	setup()
	local ok, err = pcall(fn)
	undo()
	if not ok then
		error(err, 0)
	end
end

Test("Relevance sources: each source adds its items, and an excluded source adds none", function()
	local cases = {}

	-- stock: the owned stock of the account (Agio.Inventory.GetTotals)
	cases[#cases + 1] = { name = "stock", key = "i:770001", setup = function()
		cases.prevTotals = Agio.Inventory.GetTotals
		Agio.Inventory.GetTotals = function() return { ["i:770001"] = 2 } end
	end, undo = function()
		Agio.Inventory.GetTotals = cases.prevTotals
	end }

	-- ledger: a movement in the last 90 days (the ledger timestamps are epoch seconds)
	cases[#cases + 1] = { name = "ledger", key = "i:770002", setup = function()
		cases.prevAcc = Agio.db.accounting
		-- The store as the ledger writes it: day strings in ledgerDays, written through the ledger's own Append.
		local store = { ledgerDays = {} }
		Agio.AccountingLedger.Append(store, { itemKey = "i:770002", ts = _G.time(), char = "A-r", kind = "sale", name = "x", qty = 1, unitPrice = 1, total = 1, deposit = 0 })
		Agio.db.accounting = store
	end, undo = function()
		Agio.db.accounting = cases.prevAcc
	end }

	-- ah.lists: the items of the shopping lists, the fixed Favorites list's root included
	cases[#cases + 1] = { name = "ah.lists", key = "i:770004", setup = function()
		Agio.db.shoppingLists = {}
		local BL = Agio.MODULES.BuyLists
		BL.AddItem(BL.FavoriteList(), 770004)
	end, undo = function()
		Agio.db.shoppingLists = nil
	end }

	-- ah.lists: the items of the fixed Favorites list's groups too
	cases[#cases + 1] = { name = "ah.lists", key = "i:770008", setup = function()
		Agio.db.shoppingLists = {}
		local BL = Agio.MODULES.BuyLists
		local group = BL.CreateGroup(BL.FavoriteList(), "Group")
		BL.AddItem(group, 770008)
	end, undo = function()
		Agio.db.shoppingLists = nil
	end }

	-- ah.sniper: the sniper's candidates
	cases[#cases + 1] = { name = "ah.sniper", key = "i:770005", setup = function()
		Agio.MODULES.SniperEngine.SetCandidatesForTests({ { item = { itemKey = "i:770005" } } })
	end, undo = function()
		Agio.MODULES.SniperEngine.SetCandidatesForTests({})
	end }

	-- viewed: the history addon's 14-day mark of the Auction House view
	cases[#cases + 1] = { name = "viewed", key = "i:770006", setup = function()
		H.MarkViewed("i:770006")
	end, undo = function()
		H.ResetLRU()
		_G.AgioHistoryStore = nil
		Agio.historyDB = nil
	end }

	for _, c in ipairs(cases) do
		Fresh()
		WithSource(c.setup, c.undo, function()
			local all = HS.BuildRelevance()
			AssertEq(all[c.key], true, c.name .. ": the source's item is relevant")
			AssertEq(HS.IsRelevant(c.key), true, c.name .. ": IsRelevant reads the source")
			local without = HS.BuildRelevance({ [c.name] = true })
			AssertEq(without[c.key], nil, c.name .. ": an excluded source contributes nothing")
		end)
	end
end)

Test("Request history: the mark is permanent and is kept by the writer", function()
	Fresh()
	AssertEq(HW.IsRequested("i:880200"), false, "not requested at first")
	AssertEq(HW.MarkRequested("i:880200"), true, "the mark is set")
	AssertEq(HW.IsRequested("i:880200"), true, "requested")
	AssertEq(HW.Write().items[880200], "requested", "the writer keeps the request")
	AssertEq(HW.IsRequested("i:880200"), true, "still requested after the write")
end)

Test("History writer: version 1, i:<id> keys only, and the strongest class per item", function()
	Fresh()
	local today = HS.TodayKey()
	HW.MarkRequested("i:880101")
	Agio.db.shoppingLists = {}
	local BL = Agio.MODULES.BuyLists
	BL.AddItem(BL.FavoriteList(), 880101)
	BL.AddItem(BL.FavoriteList(), 880102)
	for _, d in ipairs({ today, today - 1, today - 2 }) do
		HW.MarkViewed("i:880103", d)
	end
	for _, d in ipairs({ today, today - 1 }) do
		HW.MarkViewed("i:880104", d)
	end
	HW.MarkRequested("p:12")

	local wanted = HW.Write()
	AssertEq(wanted.version, 1, "version 1")
	AssertEq(type(wanted.writtenAt), "number", "writtenAt is a time")
	for id in pairs(wanted.items) do
		AssertTrue(type(id) == "number" and id == math.floor(id) and id > 0, "an integer item id is the key: " .. tostring(id))
	end
	AssertEq(wanted.items[880101], "requested", "requested beats relevant")
	AssertEq(wanted.items[880102], "relevant", "a favorite is relevant")
	AssertEq(wanted.items[880103], "viewed", "three view days make it viewed")
	AssertEq(wanted.items[880104], nil, "two view days are not enough")
	AssertEq(wanted.items[12], nil, "only i:<id> keys are written, as integer ids")
	AssertEq(Agio.db.historyWanted, wanted, "the list is stored in AgioDB.historyWanted")
end)

Test("History writer: the 14-day AH view mark of the history addon does not make an item wanted", function()
	Fresh()
	H.MarkViewed("i:880105")
	AssertTrue(HS.IsRelevant("i:880105"), "the AH mark keeps the history of the item (the 14-day rule)")
	AssertEq(HW.Write().items[880105], nil, "but the writer does not request it")
end)

Test("History writer: a view day counts once, view days older than 14 days are pruned at save", function()
	Fresh()
	local today = HS.TodayKey()
	HW.MarkViewed("i:880106", today - 15)
	HW.MarkViewed("i:880106", today - 14)
	HW.MarkViewed("i:880106", today - 13)
	HW.MarkViewed("i:880106", today - 13)
	AssertEq(HW.CountViewDays(Agio.db.viewedDays["i:880106"], today), 1, "the same day counts once, the 14th day back does not count")

	HW.Write()
	local days = HW.ViewDaySet(Agio.db.viewedDays["i:880106"])
	AssertEq(days[today - 15], nil, "a day 15 days back is pruned at save")
	AssertEq(days[today - 14], nil, "a day 14 days back is pruned at save")
	AssertEq(days[today - 13], true, "a day 13 days back is kept")
end)

Test("History writer: the write logs the counts per class and the duration", function()
	Fresh()
	local today = HS.TodayKey()
	HW.MarkRequested("i:880107")
	for _, d in ipairs({ today, today - 1, today - 2 }) do
		HW.MarkViewed("i:880108", d)
	end
	local logged = nil
	local prevLog = Agio.Log
	Agio.Log = function(level, mod, evt, msg, data, duration, op)
		if evt == "wanted.written" then
			logged = { data = data, duration = duration }
		end
		return prevLog(level, mod, evt, msg, data, duration, op)
	end
	local ok, err = pcall(HW.Write)
	Agio.Log = prevLog
	AssertTrue(ok, "the write runs: " .. tostring(err))
	AssertTrue(logged ~= nil, "wanted.written is logged")
	AssertEq(logged.data.requested, 1, "one requested item")
	AssertEq(logged.data.viewed, 1, "one viewed item")
	AssertEq(logged.data.items, logged.data.requested + logged.data.relevant + logged.data.viewed, "items is the sum of the classes")
	AssertTrue(logged.duration ~= nil and logged.duration >= 0, "the duration is logged")
end)

Test("History writer: with nothing to request the list is still written, empty", function()
	Fresh()
	local wanted = HW.Write()
	AssertEq(wanted.version, 1, "version 1")
	AssertEq(type(wanted.items), "table", "an items table is written")
end)

Test("History writer: nothing is written without saved data", function()
	_G.AgioDB = nil
	Agio.db = nil
	AssertEq(HW.Write(), nil, "no saved data: no list")
	AssertEq(HW.MarkViewed("i:880109"), false, "no saved data: a view is not recorded")
	AssertEq(HW.MarkRequested("i:880109"), false, "no saved data: a request is not recorded")
	Agio.Config.Init()
end)
end
