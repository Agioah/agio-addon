-- Offline tests for the owned-stock capture (Data/InventoryCapture.lua) with asynchronous timers, the way the client
-- runs it: C_Timer callbacks are queued and fired later, and the client events reach the listeners the modules
-- registered. Covers the login without a known character, errors inside a step and inside Start, a write to
-- AgioDB.inventory.chars and the stock line of the item tooltip before any capture. Synthetic data from
-- tests/fixtures/inventory_fixtures.lua. Loaded by tests/run.lua:
--   assert(loadfile("../tests/inventory_capture.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Inv = Agio.Inventory
local Cap = Agio.InventoryCapture
local Listeners = _G.__inventoryWoWListeners
assert(Inv and Cap and Listeners, "inventory_capture: the inventory modules must load first")

local F = assert(loadfile("../tests/fixtures/inventory_fixtures.lua"))()
local ITEM_A = "i:" .. F.ITEM_A
local ME = F.ME.key

-- Client globals the scenarios replace; every one is restored afterwards.
local GLOBALS = { "C_Timer", "C_Container", "C_Item", "ItemLocation", "Enum", "NUM_BANKBAGSLOTS", "BANK_CONTAINER",
	"UnitName", "GetRealmName", "GetNormalizedRealmName", "UnitFactionGroup", "UnitGUID", "InCombatLockdown",
	"GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxItem" }

local client = nil   -- { name, combat, bags }
local queue = {}     -- queued C_Timer callbacks, fired by Pump

-- Fires every queued callback in order; a callback may queue more (retries, the next chunk of a read).
local function Pump()
	local guard = 0
	while #queue > 0 do
		guard = guard + 1
		if guard > 200 then
			error("the timer queue does not drain")
		end
		local fn = table.remove(queue, 1)
		fn()
	end
end

local function Fire(event)
	for _, fn in ipairs(Listeners[event] or {}) do
		fn()
	end
end

-- A bag event followed by the timers it starts.
local function BagEvent()
	Fire("BAG_UPDATE_DELAYED")
	Pump()
end

local function StoredAt(key)
	local db = _G.AgioDB
	local inv = db and db.inventory
	return inv and inv.chars and inv.chars[key] or nil
end

local function Stored()
	return StoredAt(ME)
end

local function CountLog(event, level, reason)
	local n = 0
	for _, e in ipairs(Agio.GetLogs()) do
		if e.module == "inventory" and e.event == event and (level == nil or e.level == level)
			and (reason == nil or (e.data and e.data.reason == reason)) then
			n = n + 1
		end
	end
	return n
end

local function InstallClient()
	client = { name = "Ana", combat = false, bags = F.BAGS }
	queue = {}
	_G.C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
	_G.C_Container = {
		GetContainerNumSlots = function(bag)
			local c = client.bags[bag]
			return c and #c or 0
		end,
		GetContainerItemInfo = function(bag, slot)
			local c = client.bags[bag]
			return c and c[slot] or nil
		end,
	}
	-- The client's count of the backpack and bags (this fixture has no bank contents).
	_G.C_Item = {
		GetItemCount = function(id, includeBank)
			local n = 0
			for bag = 0, 4 do
				for _, v in pairs(client.bags[bag] or {}) do
					if type(v) == "table" and v.itemID == id then
						n = n + (v.stackCount or 1)
					end
				end
			end
			return n
		end,
	}
	_G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
	_G.Enum = { BagIndex = { BankBag_1 = 6 } }
	_G.NUM_BANKBAGSLOTS = 1
	_G.BANK_CONTAINER = -1
	_G.InCombatLockdown = function() return client.combat end
	_G.UnitName = function()
		if client.name then
			return client.name, "Ruiz"
		end
		return nil
	end
	_G.GetRealmName = function() return "Realm 3 Normal" end
	_G.UnitFactionGroup = function() return "Horde" end
	_G.UnitGUID = function() return "Player-1-0A1" end
end

-- Runs fn with a fresh store, the client installed (the logged-in character is Ana) and no session identity yet.
-- Restores everything it replaced.
local function Scenario(fn)
	local savedDB, savedTWDB = _G.AgioDB, Agio.db
	local saved = {}
	for _, name in ipairs(GLOBALS) do
		saved[name] = _G[name]
	end

	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.ClearLog()
	Agio.Config.Set("logLevel", "debug")
	Cap.ResetForTests()
	Agio.Characters.ResetSessionForTests()
	InstallClient()

	local ok, err = pcall(fn)

	for _, name in ipairs(GLOBALS) do
		_G[name] = saved[name]
	end
	_G.AgioDB, Agio.db = savedDB, savedTWDB
	Agio.Characters.ResetSessionForTests()
	Cap.ResetForTests()
	queue = {}
	if not ok then
		error(err, 0)
	end
end

Test("Capture 1: while the character is unknown the read is postponed with its reason, given up after the retries, and a later trigger captures", function()
	Scenario(function()
		client.name = nil
		BagEvent()
		AssertEq(Stored(), nil, "nothing is stored while the character is unknown")
		AssertEq(CountLog("start_skipped", "debug", "character_unknown"), 5, "each postponed read logs its reason")
		AssertEq(CountLog("source_skipped", "warn", "character_unknown"), 1, "the read is given up with one warning")

		client.name = "Ana"
		BagEvent()
		AssertTrue(Stored() ~= nil and Stored().sources.bags ~= nil, "a trigger after the character is known captures the bags")
	end)
end)

Test("Capture 2: an error inside a bag step is logged, writes nothing, and the next trigger captures", function()
	Scenario(function()
		local realSlots = _G.C_Container.GetContainerNumSlots
		_G.C_Container.GetContainerNumSlots = function(bag)
			if bag == 0 then
				error("injected step failure")
			end
			return realSlots(bag)
		end
		BagEvent()
		AssertEq(Stored(), nil, "a failed read writes nothing")
		AssertTrue(CountLog("capture.step.bags", "error") >= 1, "the step error is logged with its source")

		_G.C_Container.GetContainerNumSlots = realSlots
		BagEvent()
		AssertTrue(Stored() ~= nil and Stored().sources.bags ~= nil, "the source is not stuck: the next trigger captures")
	end)
end)

Test("Capture 3: an error inside Start itself releases the source, so the next trigger captures", function()
	Scenario(function()
		_G.InCombatLockdown = function() error("injected start failure") end
		BagEvent()
		AssertEq(Stored(), nil, "a failed start writes nothing")
		AssertTrue(CountLog("capture.start.bags", "error") == 1, "the start error is logged with its source")
		AssertTrue(CountLog("released", "warn") == 1, "the source is released and says so")

		_G.InCombatLockdown = function() return false end
		BagEvent()
		AssertTrue(Stored() ~= nil and Stored().sources.bags ~= nil, "the source is not stuck: the next trigger captures")
	end)
end)

Test("Capture 4: a capture writes the bags of the current character to AgioDB.inventory.chars", function()
	Scenario(function()
		BagEvent()
		local rec = Stored()
		AssertTrue(rec ~= nil, "the current character has a snapshot")
		AssertEq(rec.sources.bags.items[F.ITEM_A], 40, "the first stack of linen cloth is stored")
		AssertEq(rec.sources.bags.items[F.ITEM_B], 3, "the silk cloth of bag 1 is stored")
		AssertEq(rec.sources.bags.complete, true, "a clean read is complete")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "account" }), 40, "the account count reads the stored bags")
	end)
end)

Test("Capture 7: with no capture and no client count the item tooltip stock line shows a dash", function()
	Scenario(function()
		_G.C_Item = nil
		local lines = Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)
		local label = Agio.Strings.T("tooltip", "tip_stock")
		local stock = nil
		for _, l in ipairs(lines) do
			if l.left == label then
				stock = l
			end
		end
		AssertTrue(stock ~= nil, "the stock line is shown")
		AssertEq(stock.right, "—", "a dash, never a made-up count")
	end)
end)

Test("Capture 6: a read that gives no name keeps the character of the session and still captures", function()
	Scenario(function()
		BagEvent()
		AssertTrue(Stored() ~= nil, "the first read resolves the character")
		client.name = nil
		client.bags = { [0] = { { itemID = F.ITEM_B, stackCount = 7 } } }
		BagEvent()
		AssertEq(Stored().sources.bags.items[F.ITEM_B], 7, "the session identity is used when the client gives no name")
		AssertEq(CountLog("start_skipped", "debug", "character_unknown"), 0, "the read is not postponed")
	end)
end)

Test("Capture 5: with an empty store the item tooltip shows the client count and states no source notes", function()
	Scenario(function()
		local lines = Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)
		local label = Agio.Strings.T("tooltip", "tip_stock")
		local stock = nil
		for _, l in ipairs(lines) do
			if l.left == label then
				stock = l
			end
		end
		AssertTrue(stock ~= nil, "the stock line is shown before any capture")
		AssertEq(stock.right, "40 u.", "the stock line shows the client's count of the logged-in bags")
	end)
end)

Test("Capture 8: on a client that gives the name and the GUID but no realm, the bags are stored under the stored key", function()
	Scenario(function()
		Agio.db.accountCharacters = {
			["Ana Ruiz@realm"] = { name = "Ana Ruiz", baseName = "Ana", surname = "Ruiz", fullName = "Ana Ruiz",
				realm = "realm", realmKey = "realm", seen = 5 },
		}
		_G.GetRealmName = function() return nil end
		_G.GetNormalizedRealmName = function() return nil end
		BagEvent()
		AssertEq(CountLog("start_skipped", nil, "character_unknown"), 0, "the read is not postponed")
		local rec = StoredAt("Ana Ruiz@realm")
		AssertTrue(rec ~= nil and rec.sources.bags ~= nil, "the bags are written under the stored key")
		AssertEq(rec.sources.bags.items[F.ITEM_A], 40, "the first stack of linen cloth is stored")
		AssertEq(rec.sources.bags.complete, true, "a clean read is complete")
	end)
end)

Test("Capture 9: mail capture chunks inbox reads into batches of 10 mails per tick and resets debounce on MAIL_INBOX_UPDATE bursts", function()
	Scenario(function()
		local mails = {}
		for i = 1, 25 do
			mails[i] = { hasItem = 1, items = { { itemID = F.ITEM_A, count = 2 } } }
		end
		local headerReads = 0
		_G.GetInboxNumItems = function()
			return #mails, #mails
		end
		_G.GetInboxHeaderInfo = function(i)
			headerReads = headerReads + 1
			local m = mails[i]
			return nil, nil, nil, nil, nil, nil, nil, m and m.hasItem or 0
		end
		_G.GetInboxItem = function(i, slot)
			local m = mails[i]
			local it = m and m.items and m.items[slot]
			if not it then
				return nil
			end
			return "Item", it.itemID, "icon", it.count
		end

		-- First resolve the character so Start("mail") runs directly.
		BagEvent()
		headerReads = 0

		Fire("MAIL_SHOW")
		-- Burst of 3 MAIL_INBOX_UPDATE events while waiting: each resets the debounce token.
		Fire("MAIL_INBOX_UPDATE")
		Fire("MAIL_INBOX_UPDATE")
		Fire("MAIL_INBOX_UPDATE")
		AssertEq(#queue, 3, "three debounced timers were queued, only the latest token is active")

		-- Fire the two superseded timers: neither starts scanning.
		table.remove(queue, 1)()
		table.remove(queue, 1)()
		AssertEq(headerReads, 0, "superseded debounce timers do not read the inbox")

		-- Fire the active debounce timer: starts MailSteps and executes batch 1 (mails 1..10).
		table.remove(queue, 1)()
		AssertEq(headerReads, 10, "first tick reads only batch 1 (10 mails)")
		AssertEq(#queue, 1, "next batch tick is queued")

		-- Tick 2: mails 11..20.
		table.remove(queue, 1)()
		AssertEq(headerReads, 20, "second tick reads batch 2 (mails 11..20)")
		AssertEq(#queue, 1, "third batch tick is queued")

		-- Tick 3: mails 21..25, then Finish on the final RunSteps tick.
		Pump()
		AssertEq(headerReads, 25, "final batch reads remaining 5 mails")
		local rec = Stored()
		AssertTrue(rec ~= nil and rec.sources.mail ~= nil, "mail source is captured")
		AssertEq(rec.sources.mail.items[F.ITEM_A], 50, "25 mails x 2 items = 50 items captured across chunks")
		AssertEq(CountLog("capture", "debug"), 2, "only one mail capture ran after the 3-event burst (plus initial bags)")
	end)
end)

-- Capture 10: the bag read calls no protected function, so it runs in combat; the bank read waits for the end of combat.
Test("Capture 10: the bag read runs in combat; a bank read waits for the end of combat", function()
	Scenario(function()
		client.combat = true
		Fire("BAG_UPDATE")
		Pump()
		local rec = Stored()
		AssertTrue(rec ~= nil and rec.sources.bags ~= nil, "the bags are captured in combat")
		AssertEq(rec.sources.bags.items[F.ITEM_A], 40, "the bag stacks are stored")

		Fire("BANKFRAME_OPENED")
		Pump()
		AssertEq(Stored().sources.bank, nil, "the bank read waits while in combat")
		client.combat = false
		Fire("PLAYER_REGEN_ENABLED")
		Pump()
		AssertTrue(Stored().sources.bank ~= nil, "the deferred bank read runs when combat ends")
	end)
end)

Test("Capture 11: character bank tabs are read as bank steps, unpurchased tabs are empty and the snapshot is complete", function()
	Scenario(function()
		_G.Enum = { BagIndex = {
			CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, CharacterBankTab_3 = 8,
			AccountBankTab_1 = 15, BankBag_1 = 16, Reagentbank = 17,
		} }
		_G.NUM_BANKBAGSLOTS = 2
		_G.BANK_CONTAINER = -1
		client.bags[6] = { { itemID = F.ITEM_A, stackCount = 10 } }
		client.bags[7] = { { itemID = F.ITEM_C, stackCount = 5 } }
		client.bags[-1] = { { itemID = F.ITEM_B, stackCount = 99 } }
		client.bags[16] = { { itemID = F.ITEM_B, stackCount = 77 } }
		client.bags[17] = { { itemID = F.ITEM_B, stackCount = 66 } }

		Fire("BANKFRAME_OPENED")
		Pump()
		local bank = Stored().sources.bank
		AssertTrue(bank ~= nil, "the character bank tabs write the bank snapshot")
		AssertEq(bank.items[F.ITEM_A], 10, "the first tab is read")
		AssertEq(bank.items[F.ITEM_C], 5, "the second tab is read")
		AssertEq(bank.items[F.ITEM_B], nil, "the old bank container, bank bag and reagent bank are not read")
		AssertEq(bank.complete, true, "an unpurchased tab is simply empty and the snapshot is complete")
		AssertEq(CountLog("source_skipped", "warn", "not_readable"), 0, "there is no not_readable mark")
		AssertEq(CountLog("container_unavailable", "debug"), 0, "the old reagent bank index is not consulted")
	end)
end)

Test("Capture 12: account bank tabs are not read", function()
	Scenario(function()
		_G.Enum = { BagIndex = { CharacterBankTab_1 = 6, AccountBankTab_1 = 15, AccountBankTab_2 = 16 } }
		client.bags[6] = { { itemID = F.ITEM_A, stackCount = 2 } }
		client.bags[15] = { { itemID = F.ITEM_B, stackCount = 88 } }
		client.bags[16] = { { itemID = F.ITEM_C, stackCount = 77 } }
		local read = {}
		local realSlots = _G.C_Container.GetContainerNumSlots
		_G.C_Container.GetContainerNumSlots = function(bag)
			read[bag] = (read[bag] or 0) + 1
			return realSlots(bag)
		end

		Fire("BANKFRAME_OPENED")
		Pump()
		local bank = Stored().sources.bank
		AssertEq(bank.items[F.ITEM_A], 2, "the character tab is read")
		AssertEq(bank.items[F.ITEM_B], nil, "the first account tab is not read")
		AssertEq(bank.items[F.ITEM_C], nil, "the second account tab is not read")
		AssertEq(read[15], nil, "the first account tab index is never opened")
		AssertEq(read[16], nil, "the second account tab index is never opened")
	end)
end)

Test("Capture 13: a zero-slots bank read keeps the old snapshot and a later read writes", function()
	Scenario(function()
		_G.Enum = { BagIndex = { CharacterBankTab_1 = 6, CharacterBankTab_2 = 7 } }
		client.bags[6] = { { itemID = F.ITEM_A, stackCount = 10 } }
		Fire("BANKFRAME_OPENED")
		Pump()
		local first = Stored().sources.bank
		AssertTrue(first ~= nil and first.items[F.ITEM_A] == 10, "a good bank snapshot is stored")
		local firstTs = first.ts

		client.bags[6] = nil
		client.bags[7] = nil
		Fire("PLAYERBANKSLOTS_CHANGED")
		Pump()
		local kept = Stored().sources.bank
		AssertEq(kept.items[F.ITEM_A], 10, "the zero-slots read does not replace the old snapshot")
		AssertEq(kept.ts, firstTs, "the old snapshot's timestamp is not touched")
		AssertEq(CountLog("start_skipped", "debug", "bank_not_ready"), 5, "the read retries a bounded number of times")
		AssertEq(CountLog("source_skipped", "warn", "bank_not_ready"), 1, "and then gives up with a warning")

		client.bags[7] = { { itemID = F.ITEM_C, stackCount = 4 } }
		Fire("BAG_UPDATE")
		Pump()
		local later = Stored().sources.bank
		AssertEq(later.items[F.ITEM_C], 4, "a later read writes the new bank contents")
		AssertEq(later.items[F.ITEM_A], nil, "the old item is gone from the new snapshot")
		AssertEq(later.complete, true, "the later read is complete")
	end)
end)

Test("Capture 14: closing the mailbox mid-chunked mail scan aborts and never overwrites the stored mail snapshot", function()
	Scenario(function()
		local mails = {}
		for i = 1, 25 do
			mails[i] = { hasItem = 1, items = { { itemID = F.ITEM_A, count = 2 } } }
		end
		local mailClosed = false
		_G.GetInboxNumItems = function()
			if mailClosed then
				return 0, 0
			end
			return #mails, #mails
		end
		_G.GetInboxHeaderInfo = function(i)
			if mailClosed then
				return nil
			end
			local m = mails[i]
			return nil, nil, nil, nil, nil, nil, nil, m and m.hasItem or 0
		end
		_G.GetInboxItem = function(i, slot)
			if mailClosed then
				return nil
			end
			local m = mails[i]
			local it = m and m.items and m.items[slot]
			if not it then
				return nil
			end
			return "Item", it.itemID, "icon", it.count
		end

		BagEvent()
		-- First complete mail capture establishes the prior mail snapshot (50 units).
		Fire("MAIL_SHOW")
		Fire("MAIL_INBOX_UPDATE")
		Pump()
		local initial = Stored().sources.mail
		AssertTrue(initial ~= nil and initial.complete == true and initial.items[F.ITEM_A] == 50, "initial mail capture is complete")

		-- Start a new chunked read (add a mail so content would change), then close the mailbox after batch 1.
		mails[26] = { hasItem = 1, items = { { itemID = F.ITEM_B, count = 3 } } }
		Cap.ResetForTests() -- clear 2s rate-limit clock only? No, keep snapshot, just advance by triggering after re-open:
		-- Re-open and trigger scan cleanly via a fresh batch:
		Fire("MAIL_SHOW")
		Fire("MAIL_INBOX_UPDATE")
		-- Drain debounce timer -> starts MailSteps and runs batch 1 (mails 1..10).
		AssertTrue(#queue >= 1, "debounce timer queued")
		table.remove(queue, 1)()
		AssertEq(#queue, 1, "batch 2 timer queued")

		-- Player closes the mailbox before batch 2 runs.
		mailClosed = true
		Fire("MAIL_CLOSED")
		Pump()

		local afterClose = Stored().sources.mail
		AssertEq(afterClose.items[F.ITEM_A], 50, "prior complete mail stock is preserved")
		AssertEq(afterClose.items[F.ITEM_B], nil, "partial batch data was not written")
		AssertEq(afterClose.complete, true, "prior complete flag is preserved")
		AssertTrue(CountLog("source_skipped", "warn", "mail_closed") >= 1, "mail_closed abort logged")
	end)
end)
end
