-- Offline tests of the disenchant learning (Core/DisenchantLearning.lua), driven through DispatchEvent with the client's own
-- argument shapes (probe of 2026-11-27): spell 13262 by id, the locked bag slot, the loot window (one or several slots,
-- duplicate LOOT_READY), the bag fallback, the refusals, expiry, interruption, the build gate, min and max, the saved table,
-- Summary and Clear. The client (timers, clock, build, bags, loot, locks) is a stand-in, restored afterwards.
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Catalog = Agio.ItemCatalog
	local Learning = Agio.DisenchantLearning
	local Disenchant = Agio.Disenchant

	local SPELL = 13262
	local BUILD = "1.60.1.71139"
	local ITEM = 93310   -- uncommon armor, item level 18: band 16-20
	local SHIRT = 93311  -- a shirt: not disenchantable

	local function Rec(fields)
		local rec = { name = "Item", quality = 2, itemLevel = 18, requiredLevel = 0, classID = 4, subclassID = 0,
			equipLoc = "INVTYPE_CHEST", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }
		for k, v in pairs(fields or {}) do rec[k] = v end
		return rec
	end

	-- Runs fn(C) with the stand-in client. C drives the events the way the client does.
	local function WithLearning(fn)
		local saved = {
			timer = _G.C_Timer, getTime = _G.GetTime, buildInfo = _G.GetBuildInfo, container = _G.C_Container,
			item = _G.C_Item, numLoot = _G.GetNumLootItems, lootLink = _G.GetLootSlotLink,
			lootInfo = _G.GetLootSlotInfo, db = _G.AgioDisenchantDB, itemDb = _G.AgioItemDB,
		}
		local savedLevel = Agio.Config.Get("logLevel")
		local now, build = 100, "1.60.1"
		local timers, slots, loot, bags = {}, {}, {}, {}
		local C = {}

		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		_G.GetTime = function() return now end
		_G.GetBuildInfo = function() return build, 71139 end
		_G.C_Container = { GetContainerItemInfo = function(bag, slot)
			local id = slots[bag * 100 + slot]
			if not id then return nil end
			return { isLocked = true, hyperlink = "|Hitem:" .. id .. "::::::::|h[Item]|h|r", itemID = id }
		end }
		_G.C_Item = { GetItemInfo = function() return nil end }
		-- The bag counts come from the inventory core (Agio.Inventory.GetCount), stood in here for the character's bags.
		local prevGetCount = Agio.Inventory.GetCount
		Agio.Inventory.GetCount = function(itemKey)
			return bags[tonumber(itemKey:match("^i:(%d+)$"))] or 0
		end
		_G.GetNumLootItems = function() return #loot end
		_G.GetLootSlotLink = function(slot) return "|Hitem:" .. loot[slot].id .. ":0:0|h[M]|h" end
		_G.GetLootSlotInfo = function(slot) return nil, nil, loot[slot].qty end
		_G.AgioDisenchantDB = nil
		Catalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} }
		_G.AgioItemDB.items[ITEM] = Catalog.Pack(Rec({}))
		_G.AgioItemDB.items[SHIRT] = Catalog.Pack(Rec({ equipLoc = "INVTYPE_BODY" }))
		Learning.ResetForTests()
		Agio.Config.Set("logLevel", "debug")
		Agio.ClearLog()

		function C.Time(t) now = t end
		function C.SetBuild(v) build = v end
		function C.Bag(id, n) bags[id] = n end
		function C.Dispatch(name, ...) Learning.DispatchEvent(name, ...) end
		function C.Cast(guid, spellID) -- SENT as the probe shows it: (unit, target nil, castGUID, spellID)
			Learning.DispatchEvent("UNIT_SPELLCAST_SENT", "player", nil, guid, spellID)
		end
		function C.Start(guid, spellID) -- START: (unit, castGUID, spellID, castBarID)
			Learning.DispatchEvent("UNIT_SPELLCAST_START", "player", guid, spellID, "bar")
		end
		function C.Lock(itemId, bag, slot) -- a locked slot holding the item
			bag, slot = bag or 1, slot or 1
			slots[bag * 100 + slot] = itemId
			Learning.DispatchEvent("ITEM_LOCK_CHANGED", bag, slot)
		end
		function C.Succeed(guid) Learning.DispatchEvent("UNIT_SPELLCAST_SUCCEEDED", "player", guid, SPELL, "bar") end
		function C.Interrupt(guid) Learning.DispatchEvent("UNIT_SPELLCAST_INTERRUPTED", "player", guid, SPELL) end
		function C.Loot(slots2) -- slots2: { { id, qty }, ... } and the window opens
			loot = {}
			for i = 1, #slots2 do loot[i] = { id = slots2[i][1], qty = slots2[i][2] } end
			Learning.DispatchEvent("LOOT_READY", true)
		end
		function C.Timers() -- runs every queued callback (bag fallback and expiry), then clears the queue
			local list = timers
			timers = {}
			for i = 1, #list do list[i]() end
		end
		function C.Count(key)
			local db = _G.AgioDisenchantDB
			local g = db and db.samples and db.samples[key]
			return g and g.count or 0
		end

		local ok, err = pcall(fn, C)

		_G.C_Timer, _G.GetTime, _G.GetBuildInfo, _G.C_Container = saved.timer, saved.getTime, saved.buildInfo, saved.container
		_G.C_Item, _G.GetNumLootItems, _G.GetLootSlotLink, _G.GetLootSlotInfo = saved.item, saved.numLoot, saved.lootLink, saved.lootInfo
		Agio.Inventory.GetCount = prevGetCount
		_G.AgioDisenchantDB, _G.AgioItemDB = saved.db, saved.itemDb
		Agio.Config.Set("logLevel", savedLevel)
		Learning.ResetForTests()
		Catalog.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local KEY = Disenchant.Key(BUILD, 4, 2, "16-20")

	-- Reads the log entries of the test by event name (the log was cleared when the test started).
	local function LogCount(evt, reason)
		local n = 0
		local entries = Agio.GetLogs()
		for i = 1, #entries do
			local e = entries[i]
			if e.event == evt and (reason == nil or (e.data and e.data.reason == reason)) then
				n = n + 1
			end
		end
		return n
	end

	-- A full disenchant of ITEM: cast, lock, success, then a loot window of the given slots.
	local function Disenchant1(C, guid, slots)
		C.Cast(guid, SPELL)
		C.Lock(ITEM)
		C.Succeed(guid)
		C.Loot(slots)
	end

	Test("Learning: spell 13262 by id opens a cast (SENT and START); another spell id does not, whatever its name", function()
		WithLearning(function(C)
			C.Cast("Cast-1", SPELL)
			C.Lock(ITEM)
			C.Succeed("Cast-1")
			C.Loot({ { 10938, 2 } })
			AssertEq(C.Count(KEY), 1, "a SENT with 13262 records a sample")

			C.Start("Cast-2", SPELL)
			C.Lock(ITEM)
			C.Succeed("Cast-2")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 2, "a START with 13262 records a sample too")

			C.Cast("Cast-3", 12345)
			C.Lock(ITEM)
			C.Succeed("Cast-3")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 2, "another spell id records nothing")
		end)
	end)

	Test("Learning: the spell is detected by its id, never by a localized name passed as an argument", function()
		WithLearning(function(C)
			Learning.DispatchEvent("UNIT_SPELLCAST_START", "player", "Cast-N", 12345, "Desencantar")
			C.Lock(ITEM)
			C.Succeed("Cast-N")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 0, "a cast named Desencantar with another id opens nothing")
		end)
	end)

	Test("Learning: an ineligible item (a shirt) is refused at the lock and nothing is recorded", function()
		WithLearning(function(C)
			C.Cast("Cast-S", SPELL)
			C.Lock(SHIRT)
			C.Succeed("Cast-S")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 0, "no sample for a shirt")
			AssertEq(LogCount("disenchant.sample.refused", "ineligible"), 1, "the refusal is logged at debug")
		end)
	end)

	Test("Learning: a loot window with material slots only is accepted: one sample, min, max and seen per material", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-L", { { 10938, 2 }, { 10940, 1 } })
			local g = _G.AgioDisenchantDB.samples[KEY]
			AssertEq(g.count, 1, "one disenchant")
			AssertEq(g.total[10938], 2, "two Lesser Magic Essence")
			AssertEq(g.seen[10938], 1, "seen in one disenchant")
			AssertEq(g.min[10938], 2, "min of the material")
			AssertEq(g.max[10938], 2, "max of the material")
			AssertEq(g.total[10940], 1, "one Strange Dust")
		end)
	end)

	Test("Learning: a loot window of three slots with a duplicate LOOT_READY records once", function()
		WithLearning(function(C)
			C.Cast("Cast-M", SPELL)
			C.Lock(ITEM)
			C.Succeed("Cast-M")
			C.Loot({ { 11083, 1 }, { 11082, 1 }, { 11084, 1 } })
			-- The probe: a second LOOT_READY follows about 0.25 s later with the same window: it must not record again.
			C.Loot({ { 11083, 1 }, { 11082, 1 }, { 11084, 1 } })
			local key = Disenchant.Key(BUILD, 4, 2, "16-20")
			AssertEq(C.Count(key), 1, "one sample for the cast, the duplicate is refused")
			local g = _G.AgioDisenchantDB.samples[key]
			AssertEq(g.seen[11083], 1, "each material seen once")
			AssertEq(g.seen[11082], 1, "each material seen once")
			AssertEq(g.seen[11084], 1, "each material seen once")
		end)
	end)

	Test("Learning: the same material in two slots of one window is summed into one quantity", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-D", { { 10938, 2 }, { 10938, 1 }, { 10940, 1 } })
			local g = _G.AgioDisenchantDB.samples[KEY]
			AssertEq(g.total[10938], 3, "2 + 1 of the same material")
			AssertEq(g.min[10938], 3, "min is the sum of that disenchant")
			AssertEq(g.seen[10938], 1, "the material counts once in the disenchant")
		end)
	end)

	Test("Learning: a loot window with a non-material slot is rejected (warn, with the offending id) and records nothing", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-X", { { 10938, 1 }, { 2589, 1 } })
			AssertEq(C.Count(KEY), 0, "the window is rejected as a whole")
			AssertEq(LogCount("disenchant.loot.rejected", "non_material_slot"), 1, "rejected with reason non_material_slot")
			local entries = Agio.GetLogs()
			local found = false
			for i = 1, #entries do
				if entries[i].event == "disenchant.loot.rejected" and entries[i].data.itemID == 2589 then
					found = entries[i].level == "warn"
				end
			end
			AssertTrue(found, "the warn entry names item 2589")
		end)
	end)

	Test("Learning: a quantity of 0 or 10001 rejects the loot window (bad_quantity)", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-Q0", { { 10938, 0 } })
			Disenchant1(C, "Cast-Q1", { { 10938, 10001 } })
			AssertEq(C.Count(KEY), 0, "neither window records")
			AssertEq(LogCount("disenchant.loot.rejected", "bad_quantity"), 2, "both rejected as bad_quantity")
		end)
	end)

	Test("Learning: the bag fallback records the count deltas 3 s after the success, when no loot window came", function()
		WithLearning(function(C)
			C.Bag(10940, 5)
			C.Cast("Cast-B", SPELL)
			C.Lock(ITEM)
			C.Bag(10940, 7)
			C.Succeed("Cast-B")
			C.Timers()
			local g = _G.AgioDisenchantDB.samples[KEY]
			AssertEq(g.count, 1, "one sample from the bags")
			AssertEq(g.total[10940], 2, "the delta of Strange Dust")
		end)
	end)

	Test("Learning: a negative bag delta is refused (negative_delta) and nothing is recorded", function()
		WithLearning(function(C)
			C.Bag(10940, 5)
			C.Cast("Cast-N2", SPELL)
			C.Lock(ITEM)
			C.Bag(10940, 4)
			C.Succeed("Cast-N2")
			C.Timers()
			AssertEq(C.Count(KEY), 0, "no sample")
			AssertEq(LogCount("disenchant.sample.refused", "negative_delta"), 1, "refused as negative_delta")
		end)
	end)

	Test("Learning: a repeated cast GUID is refused after its record", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-R", { { 10938, 1 } })
			C.Cast("Cast-R", SPELL)
			C.Lock(ITEM)
			C.Succeed("Cast-R")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 1, "the same GUID records once")
			AssertEq(LogCount("disenchant.sample.refused", "duplicate"), 1, "the repeat is refused")
		end)
	end)

	Test("Learning: no success 10 s after the start closes the cast (expired); a late success records nothing", function()
		WithLearning(function(C)
			C.Time(100)
			C.Cast("Cast-E", SPELL)
			C.Timers()
			AssertEq(LogCount("disenchant.cast.closed", "expired"), 1, "closed as expired")
			C.Lock(ITEM)
			C.Succeed("Cast-E")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 0, "nothing is recorded for the closed cast")
		end)
	end)

	Test("Learning: an interrupted cast is closed and leaves no sample", function()
		WithLearning(function(C)
			C.Cast("Cast-I", SPELL)
			C.Interrupt("Cast-I")
			AssertEq(LogCount("disenchant.cast.closed", "interrupted"), 1, "closed as interrupted")
			C.Lock(ITEM)
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 0, "no sample")
		end)
	end)

	Test("Learning: the build gate: on build 1.59.x no cast opens and nothing is recorded", function()
		WithLearning(function(C)
			C.SetBuild("1.59.9")
			Disenchant1(C, "Cast-G", { { 10938, 1 } })
			AssertEq(C.Count(KEY), 0, "nothing recorded on another build")
			AssertEq(LogCount("disenchant.sample.refused", "build"), 1, "the refusal is logged as build")
		end)
	end)

	Test("Learning: min and max per material are kept across samples", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-MM1", { { 10940, 1 } })
			Disenchant1(C, "Cast-MM2", { { 10940, 3 } })
			Disenchant1(C, "Cast-MM3", { { 10940, 2 } })
			local g = _G.AgioDisenchantDB.samples[KEY]
			AssertEq(g.count, 3, "three disenchants")
			AssertEq(g.total[10940], 6, "the total")
			AssertEq(g.min[10940], 1, "the smallest quantity")
			AssertEq(g.max[10940], 3, "the largest quantity")
		end)
	end)

	Test("Learning: the record survives a reload of the saved table (the module drops its references)", function()
		WithLearning(function(C)
			Disenchant1(C, "Cast-P", { { 10938, 2 } })
			local db = _G.AgioDisenchantDB
			Learning.ResetForTests()
			AssertEq(_G.AgioDisenchantDB, db, "the saved table is the same object")
			local g = Learning.GetGroup(KEY)
			AssertEq(g.count, 1, "the count is kept")
			AssertEq(g.total[10938], 2, "the total is kept")
		end)
	end)

	Test("Learning: DISENCHANT_RECORDED is emitted after each recorded sample", function()
		WithLearning(function(C)
			local emitted = 0
			Agio.Events.On("DISENCHANT_RECORDED", function() emitted = emitted + 1 end)
			Disenchant1(C, "Cast-EV", { { 10938, 1 } })
			AssertEq(emitted, 1, "one event for one sample")
		end)
	end)

	Test("Learning: Summary counts the current build's measured groups, and every stored group and disenchant", function()
		WithLearning(function(C)
			C.SetBuild("1.60.1")
			_G.AgioDisenchantDB = { schema = 1, samples = {
				[BUILD .. ":4:2:16-20"] = { count = 20, total = {}, seen = {}, min = {}, max = {} },
				[BUILD .. ":2:3:5-15"] = { count = 3, total = {}, seen = {}, min = {}, max = {} },
				["1.60.1.80000:4:2:16-20"] = { count = 25, total = {}, seen = {}, min = {}, max = {} },
			} }
			local s = Learning.Summary()
			AssertEq(s.measuredGroups, 1, "one measured group of the current build")
			AssertEq(s.groups, 3, "three groups over every build")
			AssertEq(s.disenchants, 48, "every disenchant of every build")
		end)
	end)

	Test("Learning: Clear empties every build, returns the removed counts, emits DISENCHANT_CLEARED and keeps AgioItemDB", function()
		WithLearning(function(C)
			_G.AgioDisenchantDB = { schema = 1, samples = {
				[BUILD .. ":4:2:16-20"] = { count = 20, total = {}, seen = {}, min = {}, max = {} },
				["1.60.1.80000:4:2:16-20"] = { count = 5, total = {}, seen = {}, min = {}, max = {} },
			} }
			local cleared = 0
			Agio.Events.On("DISENCHANT_CLEARED", function() cleared = cleared + 1 end)
			local items = _G.AgioItemDB.items
			local removed = Learning.Clear()
			AssertEq(removed.groups, 2, "two groups removed")
			AssertEq(removed.disenchants, 25, "25 disenchants removed")
			AssertEq(next(_G.AgioDisenchantDB.samples), nil, "no samples left, of any build")
			AssertEq(cleared, 1, "DISENCHANT_CLEARED emitted once")
			AssertEq(_G.AgioItemDB.items, items, "the item catalog is untouched")
			AssertEq(LogCount("disenchant.clear"), 1, "the clear is logged")
		end)
	end)

	Test("Learning: a cast pending during Clear still records afterwards", function()
		WithLearning(function(C)
			C.Cast("Cast-CC", SPELL)
			Learning.Clear()
			C.Lock(ITEM)
			C.Succeed("Cast-CC")
			C.Loot({ { 10938, 1 } })
			AssertEq(C.Count(KEY), 1, "the cast that completes after the clear records normally")
		end)
	end)
end
