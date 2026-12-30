-- Offline tests of the item catalog (Core/ItemCatalog.lua): pack/unpack, the rules (auctionable, stackable), the on-demand
-- requests (Get and Prioritize send at once, the answers store, timeouts, name retries, failed answers), the throttled seeds
-- (inventory captures, accounting movements, the login), the name index over the stored items (FindByName, SearchNames,
-- IsIndexReady, and a failed build that does not leave the search waiting), and the stored-first rule of ItemInfo.IsStackable
-- and PriceEngine's vendor read. The client (C_Item, C_Timer, clock, frame profiler) is a stand-in, restored afterwards.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/item_catalog.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Catalog = Agio.ItemCatalog
	local unpackValues = unpack or table.unpack

	-- Counts the ITEM_INFO_LOADED announcements of this file (the listener stays registered for the whole run).
	local events = { info = 0 }
	Agio.Events.On("ITEM_INFO_LOADED", function() events.info = events.info + 1 end)

	-- The client's GetItemInfo answer of one record (positional values, as Forever returns them).
	local function Returns(rec)
		local v = {}
		v[1] = rec.name
		v[3] = rec.quality
		v[4] = rec.itemLevel
		v[5] = rec.requiredLevel
		v[8] = rec.maxStack
		v[9] = rec.equipLoc
		v[10] = rec.icon
		v[11] = rec.sellPrice
		v[12] = rec.classID
		v[13] = rec.subclassID
		v[14] = rec.bindType
		v[15] = rec.expansion
		return v
	end

	-- A full record with plain defaults: a grey, unbound, non-stackable, unsellable item.
	local function Item(id, fields)
		local rec = {
			name = "Item " .. tostring(id), quality = 1, itemLevel = 1, requiredLevel = 0, classID = 15,
			subclassID = 0, equipLoc = "", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0,
		}
		for k, v in pairs(fields or {}) do
			rec[k] = v
		end
		return rec
	end

	-- Runs fn with a stand-in client. C_Timer: a callback with delay 0 runs at once (the jobs), any other callback waits in
	-- client.queue for the test to run it (Tick / TickUntil). client.requests lists the ids sent to the client, client.info
	-- answers GetItemInfo, client.now is the clock (GetTime).
	local function WithClient(fn)
		local realTimer, realItem, realClock = _G.C_Timer, _G.C_Item, _G.GetTime
		local realProfile, realLocale = _G.debugprofilestop, _G.GetLocale
		local client = { queue = {}, requests = {}, info = {}, now = 100 }
		_G.C_Timer = { After = function(sec, cb)
			if sec <= 0 then
				cb()
				return
			end
			client.queue[#client.queue + 1] = cb
		end }
		_G.GetTime = function() return client.now end
		_G.debugprofilestop = function() return client.now * 1000 end
		_G.GetLocale = function() return "esMX" end
		_G.C_Item = {
			RequestLoadItemDataByID = function(id) client.requests[#client.requests + 1] = id end,
			GetItemInfo = function(id)
				local rec = client.info[id]
				if not rec then
					return nil
				end
				return unpackValues(Returns(rec), 1, 15)
			end,
		}
		local ok, err = pcall(fn, client)
		_G.C_Timer, _G.C_Item, _G.GetTime = realTimer, realItem, realClock
		_G.debugprofilestop, _G.GetLocale = realProfile, realLocale
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the next queued callback. Returns false when nothing is queued.
	local function Tick(client)
		local cb = table.remove(client.queue, 1)
		if cb then
			cb()
		end
		return cb ~= nil
	end

	-- Runs queued callbacks until done() holds (at most `limit` of them). Returns whether done() holds at the end.
	local function TickUntil(client, done, limit)
		for _ = 1, (limit or 60) do
			if done() then
				return true
			end
			if not Tick(client) then
				break
			end
		end
		return done()
	end

	-- Delivers a client event to the listeners the catalog registered (name first, as the event hub calls them).
	local function Deliver(name, ...)
		for _, fn in ipairs(_G.__catalogWoWListeners[name] or {}) do
			fn(name, ...)
		end
	end

	-- The highest log sequence so far; entries after a mark are the ones a step logged.
	local function LogMark()
		local last = 0
		for _, e in ipairs(Agio.GetLogs()) do
			if type(e.seq) == "number" and e.seq > last then
				last = e.seq
			end
		end
		return last
	end

	-- The catalog log entries written after `mark` with the event name.
	local function LogSince(mark, evt)
		local out = {}
		for _, e in ipairs(Agio.GetLogs()) do
			if e.module == "catalog" and e.event == evt and (e.seq or 0) > mark then
				out[#out + 1] = e
			end
		end
		return out
	end

	local function Join(list)
		local parts = {}
		for i, v in ipairs(list) do
			parts[i] = tostring(v)
		end
		return table.concat(parts, ",")
	end

	-- Whether the list holds exactly the ids of `expected` (order free).
	local function SameSet(list, expected)
		local want = {}
		for _, id in ipairs(expected) do
			want[id] = (want[id] or 0) + 1
		end
		if #list ~= #expected then
			return false
		end
		for _, id in ipairs(list) do
			if not want[id] or want[id] == 0 then
				return false
			end
			want[id] = want[id] - 1
		end
		return true
	end

	-- Sets up a clean catalog: the owned item keys of the inventory (opts.owned), a fresh saved config, no history and an
	-- empty AgioItemDB. fn(client) runs against the stand-in client. Everything is restored afterwards.
	local function Scenario(opts, fn)
		opts = opts or {}
		local inv = Agio.Inventory
		local savedTotals = inv and inv.GetTotals
		if inv then
			inv.GetTotals = function()
				local totals = {}
				for _, key in ipairs(opts.owned or {}) do
					totals[key] = 1
				end
				return totals
			end
		end
		local ok, err = pcall(WithClient, function(client)
			local innerOk, innerErr = pcall(function()
				Catalog.ResetForTests()
				_G.AgioDB = nil
				Agio.db = nil
				Agio.Config.Init()
				_G.AgioItemDB = { schema = 1, items = {} }
				fn(client)
			end)
			_G.AgioItemDB = nil
			Catalog.ResetForTests()
			if not innerOk then
				error(innerErr, 0)
			end
		end)
		if inv then
			inv.GetTotals = savedTotals
		end
		if not ok then
			error(err, 0)
		end
	end

	-- Stores records as the saved table holds them (packed), as an earlier session left them.
	local function Store(records)
		for id, rec in pairs(records) do
			_G.AgioItemDB.items[id] = Catalog.Pack(rec)
		end
	end

	local function Range(first, last)
		local out = {}
		for i = first, last do
			out[#out + 1] = i
		end
		return out
	end

	-- ---------------------------------------------------------------- pack / unpack
	Test("ItemCatalog: a packed record unpacks to the same fields (numbers, text, string icon, empty slot)", function()
		local rec = {
			name = "Linen Cloth", quality = 1, itemLevel = 5, requiredLevel = 0, classID = 7, subclassID = 5,
			equipLoc = "", bindType = 0, maxStack = 1000, sellPrice = 5, icon = 132908, expansion = 0,
		}
		local back = Catalog.Unpack(Catalog.Pack(rec))
		for _, field in ipairs(Catalog.FIELDS) do
			AssertEq(back[field], rec[field], "field " .. field .. " survives the round trip")
		end
		local withStringIcon = Catalog.Unpack(Catalog.Pack({ name = "X", icon = "Interface\\Icons\\INV_Misc_Gem" }))
		AssertEq(withStringIcon.icon, "Interface\\Icons\\INV_Misc_Gem", "a texture path icon is kept as text")
	end)

	Test("ItemCatalog: the packed record has one separator per gap and unknown fields are empty, not zero", function()
		local packed = Catalog.Pack({ name = "Bare" })
		local _, seps = string.gsub(packed, Catalog.SEP, "")
		AssertEq(seps, #Catalog.FIELDS - 1, "one separator between each pair of fields")
		local back = Catalog.Unpack(packed)
		AssertEq(back.name, "Bare", "the name is read")
		AssertEq(back.quality, nil, "an unknown number stays nil")
		AssertEq(back.equipLoc, "", "an unknown slot is the empty string")
	end)

	Test("ItemCatalog: the separator never reaches a stored name", function()
		local back = Catalog.Unpack(Catalog.Pack({ name = "A" .. Catalog.SEP .. "B", quality = 3 }))
		AssertEq(back.name, "AB", "the separator is removed from the name")
		AssertEq(back.quality, 3, "the fields after it are still in place")
	end)

	Test("ItemCatalog: the name fold (Agio.Strings.Fold) is case, accent and space insensitive, and nil for a non-string", function()
		AssertEq(Agio.Strings.Fold("  Hilo Éter  "), "hilo eter", "accent and surrounding spaces")
		AssertEq(Agio.Strings.Fold("ÁRBOL ñandú Ç"), "arbol nandu c", "upper case with accents")
		AssertEq(Agio.Strings.Fold("Pequeña   Bestia"), "pequena bestia", "inner spaces collapse")
		AssertEq(Agio.Strings.Fold(nil), nil, "no text, no fold")
	end)

	-- ---------------------------------------------------------------- rules
	Test("ItemCatalog rules: Linen Cloth is stackable and auctionable", function()
		Scenario({}, function()
			Store({ [2589] = Item(2589, { name = "Linen Cloth", classID = 7, subclassID = 5, maxStack = 1000,
				sellPrice = 5, quality = 1 }) })
			AssertEq(Catalog.IsStackable("i:2589"), true, "stackable")
			local auctionable, reason = Catalog.IsAuctionable(2589)
			AssertEq(auctionable, true, "auctionable")
			AssertEq(reason, nil, "no reason when auctionable")
		end)
	end)

	Test("ItemCatalog rules: a bind-on-equip green sword stays auctionable and does not stack", function()
		Scenario({}, function()
			Store({ [9001] = Item(9001, { name = "Test Blade", quality = 2, classID = 2, subclassID = 7,
				equipLoc = "INVTYPE_WEAPON", bindType = 2, maxStack = 1, sellPrice = 40 }) })
			AssertEq(Catalog.IsAuctionable(9001), true, "bind on equip stays auctionable")
			AssertEq(Catalog.IsStackable(9001), false, "a weapon does not stack")
		end)
	end)

	Test("ItemCatalog rules: only the quest bind type (bind 4) is not auctionable, not the quest class (12)", function()
		Scenario({}, function()
			Store({
				[9004] = Item(9004, { name = "Quest Token", classID = 12, quality = 1 }),
				[9008] = Item(9008, { name = "Quest Bound", classID = 15, bindType = 4 }),
			})
			local auctionable, reason = Catalog.IsAuctionable(9004)
			AssertEq(auctionable, true, "a quest class item with no bind type is auctionable")
			AssertEq(reason, nil, "no reason for an auctionable item")
			local bindAuctionable, reasonBind = Catalog.IsAuctionable(9008)
			AssertEq(bindAuctionable, false, "bind 4 is not auctionable")
			AssertEq(reasonBind, "quest", "reason quest for bind 4")
		end)
	end)

	Test("ItemCatalog rules: bind on pickup is not auctionable", function()
		Scenario({}, function()
			Store({ [9005] = Item(9005, { name = "Bound Chest", classID = 4, quality = 3, equipLoc = "INVTYPE_CHEST",
				bindType = 1 }) })
			local auctionable, reason = Catalog.IsAuctionable(9005)
			AssertEq(auctionable, false, "bop is not auctionable")
			AssertEq(reason, "bind_on_pickup", "reason bind_on_pickup")
		end)
	end)

	Test("ItemCatalog rules: the account bind types 7, 8 and 9 make an item not auctionable", function()
		Scenario({}, function()
			Store({
				[9006] = Item(9006, { name = "Warbound Trinket", classID = 4, quality = 3, bindType = 7 }),
				[9007] = Item(9007, { name = "Warbound Ring", classID = 4, quality = 3, bindType = 8 }),
				[9009] = Item(9009, { name = "Warbound Charm", classID = 15, quality = 3, bindType = 9 }),
			})
			for _, id in ipairs({ 9006, 9007, 9009 }) do
				local auctionable, reason = Catalog.IsAuctionable(id)
				AssertEq(auctionable, false, "account bind is not auctionable: " .. id)
				AssertEq(reason, "account_bound", "reason account_bound: " .. id)
			end
		end)
	end)

	Test("ItemCatalog: ItemInfo.IsStackable reads the stored record first (one rule); the client answers only for ids not stored", function()
		Scenario({}, function(client)
			Store({ [9500] = Item(9500, { name = "Single", maxStack = 1 }) })
			client.info[9500] = Item(9500, { maxStack = 20 })
			AssertEq(Agio.ItemInfo.IsStackable(9500), false, "the stored record decides")
			client.info[9501] = Item(9501, { maxStack = 20 })
			AssertEq(Agio.ItemInfo.IsStackable(9501), true, "an id not stored falls back to the client's maxStack")
		end)
	end)

	Test("ItemCatalog: the vendor sell price comes from the stored record (PriceEngine), 0 means the NPC does not buy it", function()
		Scenario({}, function()
			Store({ [9600] = Item(9600, { name = "Sells", sellPrice = 40 }), [9601] = Item(9601, { name = "Nope" }) })
			local info = Agio.PriceEngine.GetVendorInfo("i:9600")
			AssertEq(info and info.sell, 40, "the stored sell price is the vendor price")
			local none = Agio.PriceEngine.GetVendorInfo("i:9601")
			AssertEq(none == nil or none.sell == nil or none.sell == 0, true, "a stored item without a sell price has no vendor price")
		end)
	end)

	-- ---------------------------------------------------------------- on demand: Get and Prioritize
	Test("ItemCatalog on demand: Get of an unknown id answers nil and requests it at once; the answer stores the record", function()
		Scenario({}, function(client)
			client.info[12345] = Item(12345, { name = "Requested Thing" })
			local base = events.info
			AssertEq(Catalog.Get(12345), nil, "nil while the item is not stored")
			AssertEq(Join(client.requests), "12345", "the id is requested at once, without any fill")
			Deliver("ITEM_DATA_LOAD_RESULT", 12345, true)
			local rec = Catalog.Get(12345)
			AssertEq(rec and rec.name, "Requested Thing", "the answer is stored and read back")
			AssertEq(Join(client.requests), "12345", "a stored item is not asked again")
			AssertEq(events.info, base + 1, "ITEM_INFO_LOADED announces the stored record")
		end)
	end)

	Test("ItemCatalog on demand: an id is asked once per session; Prioritize sends a new id at once and ignores an asked one", function()
		Scenario({}, function(client)
			Catalog.Get(12346)
			Catalog.Get(12346)
			AssertEq(Catalog.Prioritize(12346), false, "Prioritize ignores an id already asked")
			AssertEq(Catalog.Prioritize("i:12347"), true, "Prioritize sends a new id")
			AssertEq(Join(client.requests), "12346,12347", "one request per id, in order")
		end)
	end)

	Test("ItemCatalog on demand: a stored record is read without any request", function()
		Scenario({}, function(client)
			Store({ [100] = Item(100, { name = "Stored" }) })
			AssertEq(Catalog.Get(100).name, "Stored", "read from the store")
			AssertEq(Catalog.IsAuctionable(100), true, "the rules read the stored record")
			AssertEq(#client.requests, 0, "nothing requested")
		end)
	end)

	Test("ItemCatalog kind: Trade Goods (class 7) are components even when not stackable, weapons (2) and armor (4) are equipment, every other class is others", function()
		Scenario({}, function(client)
			Store({
				[9700] = Item(9700, { name = "Herb", classID = 7, maxStack = 1 }),
				[9701] = Item(9701, { name = "Sword", classID = 2, maxStack = 1 }),
				[9702] = Item(9702, { name = "Helm", classID = 4, maxStack = 1 }),
				[9703] = Item(9703, { name = "Ore", classID = 7, maxStack = 20 }),
				[9704] = Item(9704, { name = "Potion", classID = 0, maxStack = 20 }),
				[9705] = Item(9705, { name = "Bag", classID = 1, maxStack = 1 }),
			})
			AssertEq(Catalog.Kind(9700), "components", "a non-stackable Trade Good is components")
			AssertEq(Catalog.Kind(9701), "equipment", "a weapon is equipment")
			AssertEq(Catalog.Kind(9702), "equipment", "armor is equipment")
			AssertEq(Catalog.Kind(9703), "components", "a stackable Trade Good is components")
			AssertEq(Catalog.Kind(9704), "others", "a stackable item of another class is others")
			AssertEq(Catalog.Kind(9705), "others", "a container (class 1) is others")
			AssertEq(#client.requests, 0, "stored records are not requested")
		end)
	end)

	Test("ItemCatalog kind: an item whose record is not known has no kind until its answer is stored; it is requested once", function()
		Scenario({}, function(client)
			client.info[9706] = Item(9706, { name = "Gem", classID = 7 })
			AssertEq(Catalog.Kind(9706), nil, "no kind while the record is not stored")
			AssertEq(Join(client.requests), "9706", "the item is requested at once")
			Deliver("ITEM_DATA_LOAD_RESULT", 9706, true)
			AssertEq(Catalog.Kind(9706), "components", "the kind once the answer is stored")
			AssertEq(Join(client.requests), "9706", "a stored item is not asked again")
		end)
	end)

	Test("ItemCatalog requests: a request without answer is asked once more after the timeout, then given up for the session", function()
		Scenario({}, function(client)
			Catalog.Get(777)
			client.now = 111
			AssertTrue(TickUntil(client, function() return #client.requests >= 2 end), "asked again after REQUEST_TIMEOUT_SEC")
			AssertEq(Join(client.requests), "777,777", "the second request")
			client.now = 122
			for _ = 1, 3 do
				Tick(client)
			end
			AssertEq(Catalog.Get(777), nil, "still nil")
			AssertEq(#client.requests, 2, "no third request: given up for the session")
		end)
	end)

	Test("ItemCatalog requests: a success without a name is asked again 3 times, then given up", function()
		Scenario({}, function(client)
			Catalog.Get(888)
			for n = 2, 4 do
				Deliver("ITEM_DATA_LOAD_RESULT", 888, true)
				AssertTrue(TickUntil(client, function() return #client.requests >= n end), "name retry " .. (n - 1) .. " asked")
			end
			Deliver("ITEM_DATA_LOAD_RESULT", 888, true)
			AssertEq(#client.requests, 4, "the first request and 3 name retries")
			AssertEq(Catalog.Get(888), nil, "no record: the name never came")
			AssertEq(#client.requests, 4, "not asked again")
		end)
	end)

	Test("ItemCatalog requests: a name that arrives on a retry is stored and announced once", function()
		Scenario({}, function(client)
			local base = events.info
			Catalog.Get(889)
			Deliver("ITEM_DATA_LOAD_RESULT", 889, true)
			client.info[889] = Item(889, { name = "Late Name" })
			AssertTrue(TickUntil(client, function() return #client.requests >= 2 end), "asked again")
			Deliver("ITEM_DATA_LOAD_RESULT", 889, true)
			AssertEq(Catalog.Get(889).name, "Late Name", "the name of the retry is stored")
			AssertEq(events.info, base + 1, "announced once")
		end)
	end)

	Test("ItemCatalog requests: an answer that the item does not exist is given up without storing it", function()
		Scenario({}, function(client)
			Catalog.Get(5151)
			Deliver("ITEM_DATA_LOAD_RESULT", 5151, false)
			AssertEq(Catalog.Get(5151), nil, "nil")
			AssertEq(_G.AgioItemDB.items[5151], nil, "nothing stored")
			AssertEq(#client.requests, 1, "not asked again")
		end)
	end)

	Test("ItemCatalog requests: an answer for an id not asked in this session is ignored", function()
		Scenario({}, function(client)
			client.info[4242] = Item(4242)
			Deliver("ITEM_DATA_LOAD_RESULT", 4242, true)
			AssertEq(_G.AgioItemDB.items[4242], nil, "not stored")
			AssertEq(#client.requests, 0, "nothing requested")
		end)
	end)

	-- ---------------------------------------------------------------- seeds: the throttled queue
	Test("ItemCatalog seeds: queued ids are sent at 50 per second, each id once; a stored or asked id is not queued", function()
		Scenario({}, function(client)
			Store({ [10000] = Item(10000) })
			Catalog.Get(10001)
			local queued = 0
			for _, id in ipairs(Range(10000, 10100)) do
				if Catalog.Seed(id) then
					queued = queued + 1
				end
			end
			AssertEq(queued, 99, "101 ids, minus the stored one and the asked one")
			AssertEq(Catalog.Seed(10050), false, "a queued id is not queued again")
			for _ = 1, 10 do
				Tick(client)
			end
			AssertEq(#client.requests, 51, "one request for Get, then 50 seeds in one second of ticks")
			AssertEq(Catalog.Seed(10099), false, "a sent id is not queued again")
		end)
	end)

	Test("ItemCatalog seeds: an inventory capture queues the items it holds; only the new items of a later capture", function()
		Scenario({}, function(client)
			Agio.Inventory.WriteSource("Tester-Realm", "bags", { [20001] = 1, [20002] = 3 }, true)
			AssertTrue(TickUntil(client, function() return #client.requests >= 2 end), "both items of the capture are asked")
			AssertTrue(SameSet(client.requests, { 20001, 20002 }), "the items of the bags")
			Agio.Inventory.WriteSource("Tester-Realm", "bags", { [20001] = 1, [20002] = 3, [20003] = 1 }, true)
			AssertTrue(TickUntil(client, function() return #client.requests >= 3 end), "the new item is asked")
			AssertTrue(SameSet(client.requests, { 20001, 20002, 20003 }), "the ids asked before are not asked again")
		end)
	end)

	Test("ItemCatalog seeds: an accounting movement queues its item", function()
		Scenario({}, function(client)
			Agio.Accounting.RecordBuy("i:30001", "Accounted Item", 2, 1000, 1700000000)
			AssertTrue(TickUntil(client, function() return #client.requests >= 1 end), "the item of the movement is asked")
			AssertEq(client.requests[1], 30001, "the id of the movement")
		end)
	end)

	Test("ItemCatalog seeds: at login the items the player holds are queued and the name index is built", function()
		Scenario({ owned = { "i:40001" } }, function(client)
			Agio.db.accounting = { items = { ["i:40002"] = {} } }
			local mark = LogMark()
			Catalog.AutoStart()
			AssertTrue(TickUntil(client, function() return #client.requests >= 1 end), "the held item is asked")
			AssertTrue(SameSet(client.requests, { 40001 }), "login asks the inventory items only: the accounting seeds its own")
			AssertEq(Agio.Accounting.SeedItemNames(), 1, "the accounting queues its stored item at its login")
			AssertTrue(TickUntil(client, function() return #client.requests >= 2 end), "the accounting item is asked")
			AssertTrue(SameSet(client.requests, { 40001, 40002 }), "the stored inventory item and the accounting item")
			AssertEq(#LogSince(mark, "index.built"), 1, "the index is built at login")
			AssertEq(Catalog.IsIndexReady(), true, "ready once the saved cache is loaded")
		end)
	end)

	-- ---------------------------------------------------------------- lookup by name over the stored items
	Test("ItemCatalog index: built at login from the stored records, duration logged; a record stored later is found too", function()
		Scenario({}, function(client)
			Store({
				[100001] = Item(100001, { name = "Linen Cloth" }),
				[100002] = Item(100002, { name = "Linen Cloth" }),
				[100003] = Item(100003, { name = "Hilo éter" }),
			})
			local mark = LogMark()
			Catalog.AutoStart()
			AssertEq(#LogSince(mark, "index.built"), 1, "the index is built once at login")
			AssertTrue(type(LogSince(mark, "index.built")[1].duration) == "number", "the build duration is logged")
			AssertEq(Catalog.IsIndexReady(), true, "ready once the saved cache is loaded")
			AssertEq(Catalog.FindByName("LINEN cloth"), 100001, "case folded, lowest id")
			AssertEq(Catalog.FindByName("hilo eter"), 100003, "accents folded")
			AssertEq(Catalog.FindByName("Nope"), nil, "unknown name")
			AssertEq(Catalog.FindByName(nil), nil, "no name")
			client.info[100004] = Item(100004, { name = "Late Name" })
			Catalog.Get(100004)
			Deliver("ITEM_DATA_LOAD_RESULT", 100004, true)
			AssertEq(Catalog.FindByName("late name"), 100004, "a record stored after the build is indexed on the store")
		end)
	end)

	Test("ItemCatalog index: only stored items are found by name: a requested item is found once its answer is stored", function()
		Scenario({}, function(client)
			client.info[100011] = Item(100011, { name = "Pending Blade" })
			Catalog.Get(100011)
			AssertEq(Catalog.FindByName("pending blade"), nil, "asked but not stored: not found")
			Deliver("ITEM_DATA_LOAD_RESULT", 100011, true)
			AssertEq(Catalog.FindByName("pending blade"), 100011, "found once stored")
		end)
	end)

	Test("ItemCatalog index: a failed build logs and leaves the index ready, so the search does not wait for it", function()
		Scenario({}, function()
			Store({ [100021] = Item(100021, { name = "Broken Build" }) })
			local realFold = Agio.Strings.Fold
			local mark = LogMark()
			Agio.Strings.Fold = function() error("fold failed", 0) end
			local ok, ready = pcall(Catalog.IsIndexReady)
			Agio.Strings.Fold = realFold
			AssertEq(ok, true, "the lookup does not raise")
			AssertEq(ready, true, "the index is ready although the build failed")
			AssertEq(#LogSince(mark, "job.failed"), 1, "the failed job is logged")
			AssertEq(#LogSince(mark, "index.incomplete"), 1, "the incomplete index is logged")
		end)
	end)

	Test("ItemCatalog FindByName: lowest id on a shared name, nil when unknown", function()
		Scenario({}, function()
			Store({
				[100021] = Item(100021, { name = "Linen Cloth" }),
				[100022] = Item(100022, { name = "Linen Cloth" }),
			})
			AssertEq(Catalog.FindByName("linen cloth"), 100021, "lowest id")
			AssertEq(Catalog.FindByName("Nope"), nil, "unknown name")
		end)
	end)

	Test("ItemCatalog SearchNames: the stored names that contain the text, folded, sorted by name, at most the limit", function()
		Scenario({}, function()
			Store({
				[100031] = Item(100031, { name = "Linen Cloth" }),
				[100032] = Item(100032, { name = "Lino Hilado" }),
				[100033] = Item(100033, { name = "Wool Cloth" }),
			})
			local hits = Catalog.SearchNames("LIN", 10)
			AssertEq(#hits, 2, "two names contain the text, folded")
			AssertEq(hits[1].name, "Linen Cloth", "sorted by name")
			AssertEq(hits[1].id, 100031, "the id of the name")
			AssertEq(#Catalog.SearchNames("cloth", 1), 1, "the limit")
			AssertEq(#Catalog.SearchNames("", 10), 0, "an empty text finds nothing")
			AssertEq(#Catalog.SearchNames("zzz", 10), 0, "no match")
			local parts = Catalog.SearchNames("lino; wool", 10)
			AssertEq(#parts, 2, "the shared matcher accepts several searches separated by ;")
			AssertEq(parts[1].name, "Lino Hilado", "first matching name in order")
			AssertEq(parts[2].name, "Wool Cloth", "second matching name in order")
		end)
	end)
	-- ---------------------------------------------------------------- sellable search (the buy lists)
	-- The stored names of the sellable search: a copper group, a shared name (two ids), and a soulbound item.
	local SELL_ITEMS = {
		[100041] = { name = "Barra de cobre", bindType = 0, quality = 1 },
		[100042] = { name = "Mena de cobre", bindType = 0, quality = 1 },
		[100043] = { name = "Cobre puro", bindType = 0, quality = 2 },
		[100044] = { name = "Hilo de cobre", bindType = 1, quality = 1 },
		[100045] = { name = "Ajorcas de guardia amenazante", bindType = 0, quality = 3 },
		[100046] = { name = "Mena de cobre", bindType = 0, quality = 1 },
	}

	local function SellScenario(fn)
		Scenario({}, function()
			local records = {}
			for id, f in pairs(SELL_ITEMS) do
				records[id] = Item(id, f)
			end
			Store(records)
			Catalog.BuildIndex()
			fn()
		end)
	end

	local function Ids(hits)
		local out = {}
		for i = 1, #hits do
			out[i] = hits[i].id
		end
		return table.concat(out, ",")
	end

	Test("ItemCatalog SearchSellable: lingote de cobre finds Barra de cobre through the synonym", function()
		SellScenario(function()
			local hits, total = Catalog.SearchSellable("lingote de cobre", { limit = 10 })
			AssertEq(total, 1, "one sellable item matches")
			AssertEq(hits[1].id, 100041, "the bar")
			AssertEq(hits[1].name, "Barra de cobre", "the client's name")
			AssertEq(hits[1].quality, 1, "the quality of the record")
		end)
	end)

	Test("ItemCatalog SearchSellable: ranking is known first, then name start, word start, name, id; shared names all offered", function()
		SellScenario(function()
			local hits, total = Catalog.SearchSellable("cobre", { limit = 10 })
			AssertEq(Ids(hits), "100043,100041,100042,100046", "starts, then word starts by name, then id; soulbound left out")
			AssertEq(total, 4, "the true count after the exclusions")
			local known = { [100046] = true }
			hits = Catalog.SearchSellable("cobre", { limit = 10, isKnown = function(id) return known[id] == true end })
			AssertEq(Ids(hits), "100046,100043,100041,100042", "a known item comes first")
		end)
	end)

	Test("ItemCatalog SearchSellable: bind check drops a soulbound match unless it is known; exclude and limit keep the true total", function()
		SellScenario(function()
			-- Wide search ignores connecting word "de", so "de cobre" matches all 4 sellable "cobre" items (soulbound 100044 excluded).
			local _, total = Catalog.SearchSellable("de cobre", { limit = 10 })
			AssertEq(total, 4, "the soulbound Hilo de cobre is not offered")
			local _, withKnown = Catalog.SearchSellable("de cobre", {
				limit = 10, isKnown = function(id) return id == 100044 end,
			})
			AssertEq(withKnown, 5, "a known item is sellable by definition (no bind check)")
			local _, excluded = Catalog.SearchSellable("cobre", { limit = 10, exclude = function(id) return id == 100041 end })
			AssertEq(excluded, 3, "an excluded id leaves the total")
			local short, all = Catalog.SearchSellable("cobre", { limit = 2 })
			AssertEq(#short, 2, "the limit bounds the hits")
			AssertEq(all, 4, "the total is still the true count")
		end)
	end)

	Test("ItemCatalog SearchSellable: extra entries are candidates; a stored one is left to the stored pass; no record is read for a name not stored", function()
		SellScenario(function()
			local extra = {
				{ id = 100071, name = "Lingote de cobre fino", folded = "lingote de cobre fino" },
				{ id = 100043, name = "Cobre puro", folded = "cobre puro" },
				{ id = 100072, name = nil, folded = nil },
			}
			local hits, total = Catalog.SearchSellable("cobre", {
				limit = 10, extra = extra, isKnown = function(id) return id == 100071 end,
			})
			AssertEq(total, 5, "the stored Cobre puro is counted once, the unnamed entry is skipped")
			AssertEq(hits[1].id, 100071, "a known extra ranks first")
			AssertEq(hits[1].name, "Lingote de cobre fino", "an extra shows its own name")
			AssertEq(hits[1].quality, nil, "an extra that is not stored has no quality")
			local _, withSynonym = Catalog.SearchSellable("lingote de cobre", { limit = 10, extra = extra })
			AssertEq(withSynonym, 1, "an extra with no market price and no record is not proven sellable")
			local _, priced = Catalog.SearchSellable("lingote de cobre", {
				limit = 10, extra = extra, isKnown = function(id) return id == 100071 end,
			})
			AssertEq(priced, 2, "with a price the extra matches the text; the stored bar matches through the synonym")
		end)
	end)

	Test("ItemCatalog SearchSellable: only what the auction house takes: no bound, unknown bind or internal item", function()
		Scenario({}, function()
			local unknown = Item(100066, { name = "Espada sin datos" })
			unknown.bindType = nil
			local records = {
				[100061] = Item(100061, { name = "Espada larga", bindType = 0 }),
				[100062] = Item(100062, { name = "Espada equipable", bindType = 2 }),
				[100063] = Item(100063, { name = "Espada ligada", bindType = 1 }),
				[100064] = Item(100064, { name = "Espada de misión", bindType = 4 }),
				[100065] = Item(100065, { name = "Espada de cuenta", bindType = 7 }),
				[100066] = unknown,
			}
			local internal = { "Monster - Espada", "Monstruo - Espada", "[PH] Espada", "[UNUSED] Espada", "Espada (DNT)", "[DNT] Espada",
				"[TMP] Espada", "UNUSED - Espada", "DEPRECATED Espada", "PLACEHOLDER_Espada" }
			for i = 1, #internal do
				records[100070 + i] = Item(100070 + i, { name = internal[i], bindType = 0 })
			end
			Store(records)
			Catalog.BuildIndex()
			local hits, total = Catalog.SearchSellable("espada", { limit = 50 })
			AssertEq(Ids(hits), "100062,100061", "the two that can be sold")
			AssertEq(total, 2, "and the count says the same")
		end)
	end)

	Test("ItemCatalog SearchSellable: a text with no part, or a name with no match, finds nothing", function()
		SellScenario(function()
			local hits, total = Catalog.SearchSellable("  ; ", {})
			AssertEq(#hits, 0, "no part, no hit")
			AssertEq(total, 0, "no part, no count")
			hits, total = Catalog.SearchSellable("zzz", {})
			AssertEq(#hits, 0, "no match")
			AssertEq(total, 0, "no match counted")
		end)
	end)

	Test("ItemCatalog index: when the lowest id of a shared name is replaced, the next lowest takes the name", function()
		Scenario({}, function()
			Store({
				[100051] = Item(100051, { name = "Dup Name" }),
				[100052] = Item(100052, { name = "Dup Name" }),
				[100053] = Item(100053, { name = "Dup Name" }),
			})
			AssertEq(Catalog.FindByName("dup name"), 100051, "the lowest id first")
			Catalog.StoreForTests(100051, Item(100051, { name = "Other Name" }))
			AssertEq(Catalog.FindByName("dup name"), 100052, "the next lowest id takes the name")
			AssertEq(Catalog.FindByName("other name"), 100051, "the replaced id has its new name")
			local _, total = Catalog.SearchSellable("dup name", { limit = 10 })
			AssertEq(total, 2, "the two ids still sharing the name are found")
			Catalog.StoreForTests(100052, Item(100052, { name = "Other Name" }))
			AssertEq(Catalog.FindByName("dup name"), 100053, "and then the last one")
			Catalog.StoreForTests(100053, Item(100053, { name = "Third Name" }))
			AssertEq(Catalog.FindByName("dup name"), nil, "no id left with the name")
			AssertEq(Catalog.FindByName("other name"), 100051, "the lowest of the new name stays the lowest")
		end)
	end)
end
