-- Offline tests for Agio.Inventory (Core/Inventory.lua), its capture (Data/InventoryCapture.lua), the inventorySources
-- preference and Agio.PriceEngine.ValueUnits. The logged-in character's bags and bank are live (C_Item.GetItemCount);
-- the other sources are snapshots. Synthetic data: tests/fixtures/inventory_fixtures.lua. Spec: docs/spec/01-CORE-API.md,
-- "Inventory contract (Agio.Inventory)", section 7.
-- Loaded by tests/run.lua before the sandbox seals os and io (the source guard lists files with git):
--   assert(loadfile("../tests/inventory_contract.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Inv = Agio.Inventory
local Cap = Agio.InventoryCapture
local Chars = Agio.Characters
local PE = Agio.PriceEngine
assert(Inv and Cap and Chars and PE, "inventory_contract: Core/Inventory.lua and Data/InventoryCapture.lua must load first")

local F = assert(loadfile("../tests/fixtures/inventory_fixtures.lua"))()
local Listeners = _G.__inventoryWoWListeners
local ioPopen = io.popen -- kept here: the sandbox removes io after the files load

local ITEM_A = "i:" .. F.ITEM_A
local ITEM_B = "i:" .. F.ITEM_B
local ME, ALT = F.ME.key, F.ALT.key
local DAY = 86400

-- Client globals the scenarios replace; every one is restored afterwards.
local GLOBALS = { "C_Container", "C_Item", "C_Timer", "ItemLocation", "Enum", "NUM_BANKBAGSLOTS", "BANK_CONTAINER",
	"NUM_TOTAL_EQUIPPED_BAG_SLOTS", "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxItem", "ATTACHMENTS_MAX_RECEIVED",
	"InCombatLockdown", "issecretvalue", "time", "GetTime", "UnitName", "GetRealmName", "UnitFactionGroup", "UnitGUID" }

-- Container indexes of the fake client (Enum.BagIndex of the installed client). The reagent bag is a held bag (5), the
-- reagent bank is its own container (-3), the bank bags start at 6.
local REAGENT_BAG, REAGENT_BANK = 5, -3

local Client = {}

local function CopyList(list)
	local out = {}
	for i, v in pairs(list) do
		out[i] = v
	end
	return out
end

local function ResetClient()
	Client.containers = {}
	for bag, list in pairs(F.BAGS) do
		Client.containers[bag] = CopyList(list)
	end
	for bag, list in pairs(F.BANK) do
		Client.containers[bag] = CopyList(list)
	end
	Client.reads = {}
	Client.mail = CopyList(F.MAIL)
	Client.mailNum = #F.MAIL
	Client.mailTotal = #F.MAIL
	Client.auctions = CopyList(F.AUCTIONS)
	Client.combat = false
	Client.now = 1000000
	Client.clock = 0
	Client.itemCount = nil
end

local function InstallClient()
	ResetClient()
	_G.C_Timer = nil -- inline steps: every read completes before the call returns
	_G.C_Container = {
		GetContainerNumSlots = function(bag)
			Client.reads[bag] = (Client.reads[bag] or 0) + 1
			local c = Client.containers[bag]
			return c and #c or 0
		end,
		GetContainerItemInfo = function(bag, slot)
			local c = Client.containers[bag]
			local v = c and c[slot]
			if v then
				return v
			end
			return nil
		end,
	}
	-- The client's count. A test sets Client.itemCount ([itemID] = { bags, all }) to fix it; otherwise it counts the
	-- stacks of the fixture containers (bags 0..4; bank -1 and 5 and up with includeBank), like the client does.
	-- GetItemCount(id, includeBank, includeUses, includeReagentBank), as the client counts it: the held bags (0..4 and the
	-- reagent bag) always; the bank (-1 and the bank bags) with includeBank; the reagent bank with includeReagentBank.
	_G.C_Item = {
		GetItemCount = function(id, includeBank, _, includeReagentBank)
			if Client.itemCount then
				local c = Client.itemCount[id]
				if not c then
					return 0
				end
				return includeBank and c.all or c.bags
			end
			local n = 0
			for bag, list in pairs(Client.containers) do
				local inBags = (bag >= 0 and bag <= 4) or bag == REAGENT_BAG
				local inBank = bag == -1 or bag >= 6
				local inReagentBank = bag == REAGENT_BANK
				if inBags or (includeBank and inBank) or (includeReagentBank and inReagentBank) then
					for _, v in pairs(list) do
						if type(v) == "table" and v.itemID == id then
							n = n + (v.stackCount or 1)
						end
					end
				end
			end
			return n
		end,
	}
	_G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
	_G.Enum = { BagIndex = { BankBag_1 = 6, ReagentBag = REAGENT_BAG, Reagentbank = REAGENT_BANK } }
	_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil -- the bag range is 0..4 unless a test sets it
	_G.NUM_BANKBAGSLOTS = 1
	_G.BANK_CONTAINER = -1
	_G.GetInboxNumItems = function() return Client.mailNum, Client.mailTotal end
	_G.GetInboxHeaderInfo = function(i)
		local m = Client.mail[i]
		if not m then
			return nil
		end
		-- packageIcon, stationeryIcon, sender, subject, money, CODAmount, daysLeft, hasItem
		return nil, nil, nil, nil, nil, nil, nil, m.hasItem
	end
	_G.GetInboxItem = function(i, k)
		local m = Client.mail[i]
		local a = m and m.attachments and m.attachments[k]
		if not a then
			return nil
		end
		return "Item", a.itemID, nil, a.count
	end
	_G.ATTACHMENTS_MAX_RECEIVED = 12
	_G.InCombatLockdown = function() return Client.combat end
	_G.issecretvalue = function(v) return v == F.SECRET end
	_G.time = function() return Client.now end
	_G.GetTime = function()
		Client.clock = Client.clock + 1
		return Client.clock
	end
	_G.UnitName = function() return "Ana", "Ruiz" end
	_G.GetRealmName = function() return "Realm 3 Normal" end
	_G.UnitFactionGroup = function() return "Horde" end
	_G.UnitGUID = function() return "Player-1-0A1" end
	Agio.AH.Query.GetOwnedList = function() return Client.auctions end
	Agio.AH.Api.CanReadOwnedAuctions = function() return true end
end

-- Runs fn with a fresh core store, the logged-in character registered and an alt in the registry, then restores
-- everything it replaced (the saved variables, the client globals and the auction adapter).
local function Scenario(fn)
	local savedDB, savedTWDB = _G.AgioDB, Agio.db
	local saved = {}
	for _, name in ipairs(GLOBALS) do
		saved[name] = _G[name]
	end
	local savedOwned, savedCanRead = Agio.AH.Query.GetOwnedList, Agio.AH.Api.CanReadOwnedAuctions

	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.ClearLog()
	Agio.Config.Set("logLevel", "info")
	Cap.ResetForTests()
	Chars.ResetSessionForTests()
	InstallClient()
	Chars.RegisterCurrent()
	Agio.db.accountCharacters[ALT] = {
		name = F.ALT.name, realm = F.ALT.realm, realmKey = F.ALT.realmKey, guid = F.ALT.guid,
		faction = F.ALT.faction, seen = 1,
	}

	local ok, err = pcall(fn)

	for _, name in ipairs(GLOBALS) do
		_G[name] = saved[name]
	end
	Agio.AH.Query.GetOwnedList, Agio.AH.Api.CanReadOwnedAuctions = savedOwned, savedCanRead
	_G.AgioDB, Agio.db = savedDB, savedTWDB
	Chars.ResetSessionForTests()
	Cap.ResetForTests()
	if not ok then
		error(err, 0)
	end
end

-- Delivers a client event to every listener the inventory modules registered for it.
local function Fire(event)
	for _, fn in ipairs(Listeners[event] or {}) do
		fn()
	end
end

local function CountLogs(event, reason)
	local n = 0
	for _, e in ipairs(Agio.GetLogs()) do
		if e.module == "inventory" and e.event == event and (reason == nil or (e.data and e.data.reason == reason)) then
			n = n + 1
		end
	end
	return n
end

local function FindRow(rows, source, charKey)
	for _, row in ipairs(rows) do
		if row.source == source and row.charKey == charKey then
			return row
		end
	end
	return nil
end

-- Test 1: account count = the exact sum of the characters, two characters, three sources.
Test("Inventory 1: account count is the sum of two characters over bags, bank and mail", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		Fire("BANKFRAME_OPENED")
		Fire("MAIL_SHOW")
		Fire("MAIL_INBOX_UPDATE")
		Inv.WriteSource(ALT, "bags", { [F.ITEM_A] = 5 }, true)
		local sources = { "bags", "bank", "mail" }
		local mine = Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = sources })
		local theirs = Inv.GetCount(ITEM_A, { scope = "character", charKey = ALT, sources = sources })
		local account = Inv.GetCount(ITEM_A, { scope = "account", sources = sources })
		AssertEq(mine, 40 + 10 + 4, "logged-in character: bags 40, bank 10, mail 4")
		AssertEq(theirs, 5, "alt: bags 5")
		AssertEq(account, mine + theirs, "account is the exact sum of the characters")
	end)
end)

-- Test 2: a character count never exceeds the account count.
Test("Inventory 2: a character count never exceeds the account count", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		Fire("BANKFRAME_OPENED")
		Inv.WriteSource(ALT, "bags", { [F.ITEM_A] = 5, [F.ITEM_B] = 7 }, true)
		for _, item in ipairs({ ITEM_A, ITEM_B }) do
			local account = Inv.GetCount(item, { scope = "account", sources = { "bags", "bank" } })
			local mine = Inv.GetCount(item, { scope = "character", charKey = ME, sources = { "bags", "bank" } })
			local theirs = Inv.GetCount(item, { scope = "character", charKey = ALT, sources = { "bags", "bank" } })
			AssertTrue(mine <= account, item .. ": the logged-in character is within the account")
			AssertTrue(theirs <= account, item .. ": the alt is within the account")
		end
	end)
end)

-- Test 3: a never-captured snapshot source is nil in the breakdown and reported as missing, never 0.
Test("Inventory 3: a never-captured source is nil and reported missing, never 0", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		local rows = Inv.GetBreakdown(ITEM_A, { scope = "character", charKey = ME })
		local mail = FindRow(rows, "mail", ME)
		AssertTrue(mail ~= nil, "the mail row exists")
		AssertEq(mail.count, nil, "a never-captured mail has no count")
		AssertEq(mail.enabled, true, "the mail row is enabled by default")
		local count, status = Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "mail" } })
		AssertEq(count, nil, "no selected source contributes: nil")
		AssertEq(status.missing[1], "mail", "mail is reported as missing")
		local altBank = Inv.GetCount(ITEM_A, { scope = "character", charKey = ALT, sources = { "bank" } })
		AssertEq(altBank, nil, "the alt has no bank snapshot: nil, not 0")
	end)
end)

-- Test 4: a stale snapshot keeps its value and reports stale; the logged-in character's bags are live, never stale.
Test("Inventory 4: a stale snapshot keeps its value and reports stale = true", function()
	Scenario(function()
		Inv.WriteSource(ALT, "bags", { [F.ITEM_A] = 5 }, true)
		Client.now = Client.now + 4 * DAY
		local count, status = Inv.GetCount(ITEM_A, { scope = "character", charKey = ALT, sources = { "bags" } })
		AssertEq(count, 5, "the stale value is kept")
		AssertEq(status.stale, true, "bags older than 3 days is stale")
		local bags = FindRow(Inv.GetBreakdown(ITEM_A, { scope = "character", charKey = ALT }), "bags", ALT)
		AssertEq(bags.ageSec, 4 * DAY, "the age is reported by GetBreakdown")
		Fire("PLAYER_LOGIN")
		local _, mine = Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bags" } })
		AssertEq(mine.stale, false, "the live bags of the logged-in character are never stale")
	end)
end)

-- Test 5: the bank is read only while the bank is open; closing keeps the last snapshot.
Test("Inventory 5: bank capture only while BANKFRAME_OPENED is active; close keeps the values", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		Fire("BAG_UPDATE_DELAYED")
		AssertEq(Client.reads[-1], nil, "the bank is not read while it is closed")
		Fire("BANKFRAME_OPENED")
		AssertTrue((Client.reads[-1] or 0) >= 1, "the bank is read on open")
		local stored = Agio.db.inventory.chars[ME].sources.bank
		AssertEq(stored.items[F.ITEM_A], 10, "bank captured")
		local tsOpen = stored.ts
		Fire("BANKFRAME_CLOSED")
		Client.containers[-1] = {}
		Client.now = Client.now + 60
		local readsBefore = Client.reads[-1]
		Fire("PLAYERBANKSLOTS_CHANGED")
		Fire("BAG_UPDATE_DELAYED")
		AssertEq(Client.reads[-1], readsBefore, "no bank read after the close")
		AssertEq(Agio.db.inventory.chars[ME].sources.bank.items[F.ITEM_A], 10, "the last snapshot stays after the close")
		AssertEq(Agio.db.inventory.chars[ME].sources.bank.ts, tsOpen, "the timestamp of the closed bank is not touched")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bank" } }), 0,
			"the logged-in bank is the client's count: the emptied bank counts nothing")
	end)
end)

-- Test 6: a mailbox over its page gives complete = false.
Test("Inventory 6: mail with totalItems > numItems gives complete = false and a warning", function()
	Scenario(function()
		Client.mailNum = 50
		Client.mailTotal = 51
		Client.mail = { { hasItem = true, attachments = { { itemID = F.ITEM_A, count = 4 } } } }
		for i = 2, 50 do
			Client.mail[i] = { hasItem = false }
		end
		Fire("MAIL_SHOW")
		Fire("MAIL_INBOX_UPDATE")
		local count, status = Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "mail" } })
		AssertEq(count, 4, "the readable attachments are counted")
		AssertEq(status.complete, false, "the capture is incomplete")
		AssertEq(CountLogs("source_skipped", "mail_over_page"), 1, "one mail_over_page warning")
	end)
end)

-- Test 7: a secret value is dropped, the source becomes incomplete, one warning is logged.
Test("Inventory 7: a secret value is dropped, the snapshot is incomplete and one warning is logged", function()
	Scenario(function()
		Client.containers[0][2] = { itemID = F.SECRET, stackCount = 1 }
		Fire("PLAYER_LOGIN")
		local stored = Agio.db.inventory.chars[ME].sources.bags
		AssertEq(stored.items[F.ITEM_A], 40, "the readable stack is kept")
		AssertEq(stored.items[F.ITEM_B], 3, "the other readable item is kept")
		AssertEq(stored.complete, false, "the snapshot is incomplete")
		AssertEq(CountLogs("source_skipped", "secret_value"), 1, "one secret_value warning")
		local n = 0
		for _ in pairs(stored.items) do
			n = n + 1
		end
		AssertEq(n, 2, "only the two readable items are stored: the secret value is dropped")
	end)
end)

-- Test 9: INVENTORY_CHANGED only on a content change; the preference toggle emits and changes the result.
Test("Inventory 9: INVENTORY_CHANGED only when content changes; a preference toggle changes the result", function()
	Scenario(function()
		local events = {}
		Inv.Subscribe(function(payload) events[#events + 1] = payload end)
		Fire("PLAYER_LOGIN")
		AssertEq(#events, 1, "the first bags capture is a change")
		AssertEq(events[1].source, "bags", "the bags change names its source")
		Client.now = Client.now + 60
		Fire("PLAYER_ENTERING_WORLD")
		AssertEq(#events, 1, "the same content only refreshes the timestamp")
		Fire("BANKFRAME_OPENED")
		AssertEq(#events, 2, "the first bank capture is a change")
		AssertEq(events[2].source, "bank", "the bank change names its source")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME }), 50, "bags 40 + bank 10")

		Agio.Config.Set("inventorySources", { bags = true, bank = false, mail = true, auction = true })
		AssertEq(#events, 3, "the preference change emits once")
		AssertEq(events[3].source, "config", "the preference change names config")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME }), 40, "bank no longer counts")
	end)
end)

-- Test 10: ForgetCharacter removes the snapshot and keeps the character forgotten.
Test("Inventory 10: ForgetCharacter removes the snapshot and keeps the character forgotten", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		Inv.WriteSource(ALT, "bags", { [F.ITEM_A] = 5 }, true)
		local altBags = function() return FindRow(Inv.GetBreakdown(ITEM_A, { scope = "character", charKey = ALT }), "bags", ALT) end
		AssertEq(altBags().ts ~= nil, true, "the alt has a snapshot")
		AssertEq(Chars.Forget(ALT), true, "the alt is forgotten")
		AssertEq(altBags().ts, nil, "its snapshot is gone")
		AssertEq(Chars.IsForgotten(F.ALT.name), true, "the character is remembered as forgotten")
		for _, c in ipairs(Inv.GetCharacters()) do
			AssertTrue(c.charKey ~= ALT, "the forgotten character is not listed")
		end
		for _, rec in ipairs(Chars.GetAll()) do
			AssertTrue(rec.key ~= ALT, "the forgotten character is not in the registry")
		end
	end)
end)

-- Test 11: the budget drops the 1001st item and sets complete = false.
Test("Inventory 11: the budget keeps 1000 distinct items per source and marks the rest incomplete", function()
	Scenario(function()
		local bag = {}
		for slot = 1, 1001 do
			bag[slot] = { itemID = 10000 + slot, stackCount = 1 }
		end
		Client.containers[0] = bag
		Client.containers[1] = {}
		Fire("PLAYER_LOGIN")
		local stored = Agio.db.inventory.chars[ME].sources.bags
		local n = 0
		for _ in pairs(stored.items) do
			n = n + 1
		end
		AssertEq(n, Inv.BUDGET, "1000 distinct items are stored")
		AssertEq(stored.items[10000 + 1000], 1, "the 1000th item is kept")
		AssertEq(stored.items[10000 + 1001], nil, "the 1001st item is absent from the captured source")
		AssertEq(stored.complete, false, "the source is incomplete")
		AssertEq(CountLogs("source_skipped", "over_budget"), 1, "one over_budget warning")
	end)
end)

-- Test 12: source guard. Outside the inventory core, no module reads a count from the old sources. The allowlist is
-- per file and per name, and each entry is slot-level (a posting slot, a mail attachment room, a free slot) or the
-- owner of the read itself. Every entry must be used: a stale exception fails the test.
Test("Inventory 12: no module outside the inventory core reads counts from the old sources", function()
	local ALLOWED = {
		["Agio/Core/Client.lua"] = { GetItemCount = true },                 -- the item access layer: the one call of the client's count
		["Agio/Core/Inventory.lua"] = { GetItemCount = true },              -- live bags and bank of the character, through Agio.Client
		["Agio/Adapters/AH/AuctionApi.lua"] = { GetContainerItemInfo = true },   -- defines the bag read
		["Agio_AH/Modules/Services/AuctionPostService.lua"] = {                          -- posting from a bag slot
			ScanSellableBags = true, GetContainerItemInfo = true,
		},
		["Agio/Data/InventoryCapture.lua"] = { GetContainerItemInfo = true },   -- the capture of bags
		["Agio_AH/UI/AHFrame.lua"] = { ScanSellableBags = true },               -- the count of Vender in the side navigation, before its view is built
		["Agio_AH/UI/SellView.lua"] = { ScanSellableBags = true },              -- the sellable slots to post
		["Agio_QA/Core/Catalog.lua"] = { ScanSellableBags = true, GetItemCount = true }, -- the sell test swaps the bag scan and the bag count for its sample stacks (dev only)
		["Agio_QA/Core/Fixtures.lua"] = { GetContainerItemInfo = true },        -- the bulk mail test's client stub of its sample bag (dev only)
		["Agio_Mail/Modules/MailApi.lua"] = { GetContainerItemInfo = true },    -- mail free-slot checks
		["Agio_Mail/Modules/MailFSM.lua"] = { GetContainerItemInfo = true },    -- room for an attachment
		["Agio/Core/DisenchantLearning.lua"] = { GetContainerItemInfo = true }, -- the locked slot being disenchanted (its item id only)
	}
	local FORBIDDEN = { "GetOwnedTotals", "GetItemCount", "ScanSellableBags", "GetContainerItemInfo" }
	local pipe = assert(ioPopen('git ls-files --cached --others --exclude-standard -- "Agio*" 2>&1'), "inventory guard needs git")
	local listing = pipe:read("*a")
	pipe:close()
	local scanned, used = 0, {}
	for path in listing:gmatch("[^\r\n]+") do
		-- A file the index still lists but the working copy no longer has (moved or deleted) is not scanned.
		local fh = path:match("%.lua$") and io.open(path, "r") or nil
		if fh then
			scanned = scanned + 1
			local lineNo = 0
			for line in fh:lines() do
				lineNo = lineNo + 1
				local code = line:gsub("%-%-.*$", "")
				for _, name in ipairs(FORBIDDEN) do
					if code:find(name, 1, true) then
						local p = path:gsub("\\", "/")
						local allowed = ALLOWED[p] and ALLOWED[p][name]
						AssertTrue(allowed == true, p .. ":" .. lineNo .. " reads " .. name .. " outside Agio.Inventory")
						used[p .. " " .. name] = true
					end
				end
			end
			fh:close()
		end
	end
	AssertTrue(scanned > 0, "the guard scanned the addon sources")
	for p, names in pairs(ALLOWED) do
		for name in pairs(names) do
			AssertTrue(used[p .. " " .. name], "stale exception, no read of " .. name .. " in " .. p)
		end
	end
end)

-- Test 13: ValueUnits calls only GetReference.
Test("Inventory 13: PriceEngine.ValueUnits multiplies units by GetReference and calls nothing else", function()
	local savedRef, savedPrice, savedVendor = PE.GetReference, PE.GetPrice, PE.GetVendorInfo
	local calls = {}
	PE.GetReference = function(key)
		calls[#calls + 1] = key
		if key == ITEM_A then
			return 1000, 0, "typical"
		end
		return nil
	end
	PE.GetPrice = function() error("ValueUnits read GetPrice") end
	PE.GetVendorInfo = function() error("ValueUnits read GetVendorInfo") end
	local ok, copper = pcall(function()
		return PE.ValueUnits({ [ITEM_A] = 40, [ITEM_B] = 3 })
	end)
	PE.GetReference, PE.GetPrice, PE.GetVendorInfo = savedRef, savedPrice, savedVendor
	AssertTrue(ok, "ValueUnits did not call any price reader but GetReference")
	AssertEq(copper, 40000, "40 units at 1000 copper; the item without a reference counts 0")
	AssertEq(#calls, 2, "one GetReference call per item")
end)

-- Config: the preference is sanitised on set and on load, and its default is complete.
Test("Inventory config: inventorySources defaults to the four sources and sanitises unknown or non-boolean values", function()
	Scenario(function()
		local def = Agio.ConfigSchema.BY_KEY.inventorySources
		AssertEq(def.page, Agio.Enums.ConfigPage.DATA, "the preference is edited on the Data page (core, no module needed)")
		AssertEq(def.default.bags and def.default.bank and def.default.mail and def.default.auction, true,
			"every captured source is on by default")
		AssertEq(def.default.provider, nil, "the price provider is not a stock source")
		Agio.Config.Set("inventorySources", { bags = "no", bank = false, junk = true })
		local set = Agio.Config.Get("inventorySources")
		AssertEq(set.bags, true, "a non-boolean takes the default")
		AssertEq(set.bank, false, "a boolean is kept")
		AssertEq(set.junk, nil, "an unknown name is dropped")
		AssertEq(set.auction, true, "a missing name takes the default")
		Agio.Config.Set("inventorySources", { equipped = true })
		AssertEq(Agio.Config.Get("inventorySources").equipped, nil, "the retired equipped name is dropped")

		_G.AgioDB = { inventorySources = { bank = false, junk = 1 } }
		Agio.db = nil
		Agio.Config.Init()
		AssertEq(Agio.db.inventorySources.bank, false, "a saved value is kept on load")
		AssertEq(Agio.db.inventorySources.junk, nil, "an unknown saved name is dropped on load")
		AssertEq(Agio.db.inventorySources.mail, true, "a missing saved name is filled on load")
	end)
end)

-- Test 14: the logged-in character's bags and bank are the client's count, live, with no capture at all. The bags are
-- GetItemCount(id, false); the bank is GetItemCount(id, true) minus the bags.
Test("Inventory 14: with an empty store the logged-in bags and bank are the client's count, split without double counting", function()
	Scenario(function()
		Client.itemCount = { [F.ITEM_A] = { bags = 40, all = 50 } }
		AssertEq(Inv.GetCount(ITEM_A, { scope = "account" }), 50, "the account count is the client's bags + bank")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME }), 50, "the character count is the same")
		local bags = FindRow(Inv.GetBreakdown(ITEM_A, { scope = "character", charKey = ME }), "bags", ME)
		local bank = FindRow(Inv.GetBreakdown(ITEM_A, { scope = "character", charKey = ME }), "bank", ME)
		AssertEq(bags.count, 40, "bags: GetItemCount without the bank")
		AssertEq(bank.count, 10, "bank: the client's total with the bank minus the bags")
	end)
end)

-- Test 15: the live count beats a stored snapshot of the logged-in character.
Test("Inventory 15: the live count of the logged-in character beats its stored bags", function()
	Scenario(function()
		Inv.WriteSource(ME, "bags", { [F.ITEM_A] = 99 }, true)
		Client.itemCount = { [F.ITEM_A] = { bags = 40, all = 40 } }
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bags" } }), 40,
			"the client's count is used, not the snapshot")
		AssertEq(Inv.GetTotals({ scope = "character", charKey = ME, sources = { "bags" } })[ITEM_A], 40,
			"the totals use the client's count too")
	end)
end)

-- Test 16: the account is the live character plus the alt snapshots, each unit once; a deselected source never counts.
Test("Inventory 16: no double count between the live character and the alts; a deselected source is excluded", function()
	Scenario(function()
		Client.itemCount = { [F.ITEM_A] = { bags = 40, all = 50 } }
		Inv.WriteSource(ALT, "bags", { [F.ITEM_A] = 5 }, true)
		AssertEq(Inv.GetCount(ITEM_A, { scope = "account" }), 55, "50 mine (bags 40 + bank 10) + 5 of the alt")
		Agio.Config.Set("inventorySources", { bags = false, bank = true, mail = true, auction = true })
		AssertEq(Inv.GetCount(ITEM_A, { scope = "account" }), 10, "bags off: the logged-in bank only, the alt's bags are off too")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME }), 10, "the character counts its bank only")
		Agio.Config.Set("inventorySources", { bags = true, bank = false, mail = true, auction = true })
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME }), 40, "bank off: the bags only")
	end)
end)

-- Test 17: the count_mismatch validation compares the captured bags and bank with the client once per capture, while
-- the bank is open, and warns with the number of items that differ.
Test("Inventory 17: a capture of bags and bank is checked against the client count and a difference is warned", function()
	Scenario(function()
		Client.itemCount = {
			[F.ITEM_A] = { bags = 40, all = 50 },
			[F.ITEM_B] = { bags = 3, all = 3 },
			[F.ITEM_C] = { bags = 0, all = 5 },
		}
		Fire("PLAYER_LOGIN")
		Fire("BANKFRAME_OPENED")
		AssertEq(CountLogs("count_mismatch"), 0, "every captured item matches the client")
		Client.itemCount[F.ITEM_B].all = 9
		Fire("BANKFRAME_OPENED")
		AssertEq(CountLogs("count_mismatch"), 1, "one mismatch warning for the capture")
		local warned = nil
		for _, e in ipairs(Agio.GetLogs()) do
			if e.event == "count_mismatch" then
				warned = e
			end
		end
		AssertEq(warned.level, "warn", "the mismatch is a warning")
		AssertEq(warned.data.mismatches, 1, "one item differs")
		AssertEq(warned.data.checked, 3, "three items were compared")
		AssertEq(warned.data.examples[1], F.ITEM_B, "the item that differs is named by id")
	end)
end)

-- Test 18: the logged-in bags are captured when the client fires BAG_UPDATE, the event the bag capture listens to.
Test("Inventory 18: a BAG_UPDATE stores the new bag contents of the logged-in character", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		Client.containers[0][1] = { itemID = F.ITEM_A, stackCount = 41 }
		Fire("BAG_UPDATE")
		AssertEq(Agio.db.inventory.chars[ME].sources.bags.items[F.ITEM_A], 41, "the stored bags follow BAG_UPDATE")
	end)
end)

-- Test 19: the reagent bag is one of the bags: the live count and the snapshot both hold its stacks.
Test("Inventory 19: the reagent bag counts with the bags, live and in the snapshot", function()
	Scenario(function()
		Client.containers[REAGENT_BAG] = { { itemID = F.ITEM_A, stackCount = 7 } }
		Fire("PLAYER_LOGIN")
		AssertEq(Agio.db.inventory.chars[ME].sources.bags.items[F.ITEM_A], 47,
			"the snapshot holds the backpack 40 and the reagent bag 7")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bags" } }), 47,
			"the live bags count the reagent bag too")
	end)
end)

-- Test 20: the reagent bank is part of the bank: the live count (GetItemCount with the reagent bank) and the snapshot.
Test("Inventory 20: the reagent bank counts with the bank, live and in the snapshot, and never with the bags", function()
	Scenario(function()
		Client.containers[REAGENT_BANK] = { { itemID = F.ITEM_A, stackCount = 3 } }
		Fire("PLAYER_LOGIN")
		Fire("BANKFRAME_OPENED")
		AssertEq(Agio.db.inventory.chars[ME].sources.bank.items[F.ITEM_A], 13,
			"the snapshot holds the bank 10 and the reagent bank 3")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bank" } }), 13,
			"the live bank is the client's total minus the bags: the reagent bank is in it")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bags" } }), 40,
			"the bags do not count the reagent bank")
	end)
end)

-- Test 21: a reagent bag index already inside the bag range is read once, as the other bags, never twice.
Test("Inventory 21: a reagent bag inside the bag range is read once and its stacks are counted once", function()
	Scenario(function()
		_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = REAGENT_BAG
		Client.containers[REAGENT_BAG] = { { itemID = F.ITEM_A, stackCount = 7 } }
		Fire("PLAYER_LOGIN")
		AssertTrue((Client.reads[4] or 0) >= 1, "the bags are read")
		AssertEq(Client.reads[REAGENT_BAG], Client.reads[4], "the reagent bag is read as the other bags, once per read")
		AssertEq(Agio.db.inventory.chars[ME].sources.bags.items[F.ITEM_A], 47, "its stacks are counted once")
	end)
end)

-- Test 22: a client without the reagent indexes keeps its counts, logs no warning or error, and states the missing
-- indexes once each as a debug decision.
Test("Inventory 22: a client without the reagent indexes keeps its counts and logs one debug decision per index", function()
	Scenario(function()
		Agio.Config.Set("logLevel", "debug")
		_G.Enum = { BagIndex = { BankBag_1 = 6 } }
		Client.containers[REAGENT_BAG] = nil
		Client.containers[REAGENT_BANK] = nil
		Fire("PLAYER_LOGIN")
		Fire("BANKFRAME_OPENED")
		Fire("BAG_UPDATE")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bags" } }), 40,
			"the bags are the backpack and the bag slots")
		AssertEq(Inv.GetCount(ITEM_A, { scope = "character", charKey = ME, sources = { "bank" } }), 10,
			"the bank is the bank container")
		local decisions, problems = 0, 0
		for _, e in ipairs(Agio.GetLogs()) do
			if e.module == "inventory" and e.event == "container_unavailable" then
				decisions = decisions + 1
				AssertEq(e.level, "debug", "a missing index is a debug decision, not an error")
			end
			if e.module == "inventory" and (e.level == "warn" or e.level == "error") then
				problems = problems + 1
			end
		end
		AssertEq(decisions, 2, "one decision line for the reagent bag and one for the reagent bank, not one per read")
		AssertEq(problems, 0, "no inventory warning or error on a client without the indexes")
	end)
end)

-- Test 23: a source this version retired (the equipped gear of earlier versions) never counts, and login drops it from
-- the saved data, with a debug line; the known sources are kept.
Test("Inventory 23: a retired source saved by an earlier version never counts and is dropped at login", function()
	Scenario(function()
		Agio.Config.Set("logLevel", "debug")
		Fire("PLAYER_LOGIN")
		local before = Inv.GetCount(ITEM_B, { scope = "account" })
		Agio.db.inventory.chars[ME].sources.equipped = { ts = Client.now, complete = true, items = { [F.ITEM_B] = 1 } }
		AssertEq(Inv.GetCount(ITEM_B, { scope = "account" }), before, "a retired source does not count before the drop")
		Fire("PLAYER_LOGIN")
		AssertEq(Agio.db.inventory.chars[ME].sources.equipped, nil, "login drops the retired source")
		AssertTrue(Agio.db.inventory.chars[ME].sources.bags ~= nil, "the known sources are kept")
		local dropped = false
		for _, e in ipairs(Agio.GetLogs()) do
			if e.module == "inventory" and e.event == "pruned" and e.data and e.data.source == "equipped" then
				dropped = true
			end
		end
		AssertTrue(dropped, "the drop is logged at debug level")
		AssertEq(Inv.GetCount(ITEM_B, { scope = "account" }), before, "the count is unchanged after the drop")
	end)
end)

-- Test 24: a character without some captures is reported missing, its missing sources in breakdown order.
Test("Inventory 24: a character without some captures is reported missing, the sources in breakdown order", function()
	Scenario(function()
		Inv.WriteSource(ALT, "bags", { [F.ITEM_B] = 1 }, true)
		local missing = {}
		for _, row in ipairs(Inv.GetBreakdown(ITEM_B, { scope = "character", charKey = ALT })) do
			if row.enabled and row.ts == nil then
				missing[#missing + 1] = row.source
			end
		end
		AssertEq(table.concat(missing, ", "), "bank, mail, auction", "the sources never captured are listed in breakdown order")
	end)
end)

-- Test 25: a newly looted item in bags is included in GetTotals even before the next debounced snapshot runs.
Test("Inventory 25: GetTotals includes newly looted bag items before the next capture", function()
	Scenario(function()
		Fire("PLAYER_LOGIN")
		-- Loot a brand-new item into bag 0 without firing BAG_UPDATE / capture yet.
		local LOOT_ID = 98765
		Client.containers[0][3] = { itemID = LOOT_ID, stackCount = 6 }
		local charTotals = Inv.GetTotals({ scope = "character", charKey = ME })
		local acctTotals = Inv.GetTotals({ scope = "account" })
		AssertEq(charTotals["i:" .. LOOT_ID], 6, "character GetTotals finds the newly looted item before capture")
		AssertEq(acctTotals["i:" .. LOOT_ID], 6, "account GetTotals finds the newly looted item before capture")
	end)
end)

end
