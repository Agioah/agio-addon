-- Offline tests for the consumers of Agio.Inventory (phase 2 of docs/spec/01-CORE-API.md, "Inventory contract"): the account
-- stock of the item tooltip (values only, the stale and missing sources are not in the tooltip), the Dashboard inventory per character and in total
-- (the logged-in character live, no sub-lines), and the bought and sold per item of the accounting window (account-wide),
-- and the inventorySources preference changing every reader. Synthetic data from
-- tests/fixtures/inventory_fixtures.lua. Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/inventory_consumers.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Inv = Agio.Inventory
	local Chars = Agio.Characters
	local PE = Agio.PriceEngine
	local Status = Agio.InventoryStatus
	local Dashboard = Agio.UI.DashboardFrame
	local Accounting = Agio.Accounting
	local F = assert(loadfile("../tests/fixtures/inventory_fixtures.lua"))()

	local DAY = 86400
	local NOW = 1795300000 -- inside the accounting periods: the cutoffs are computed from the real clock
	local ME, ALT = F.ME.key, F.ALT.key
	local ITEM = "i:" .. F.ITEM_A   -- linen cloth (priced in the scenarios)
	local SILK = "i:" .. F.ITEM_B   -- silk cloth (never priced here)

	-- Client globals and adapters the scenarios replace; every one is restored afterwards.
	local GLOBALS = { "time", "C_Item", "UnitName", "GetRealmName", "UnitFactionGroup", "UnitGUID" }

	-- The logged-in character's live counts: the bags and bank the scenarios wrote for it (WriteAt), as the client
	-- would report them through C_Item.GetItemCount.
	local live = {}

	local function LiveCount(id, includeBank)
		local n = (live.bags and live.bags[id]) or 0
		if includeBank then
			n = n + ((live.bank and live.bank[id]) or 0)
		end
		return n
	end

	-- Runs fn as the logged-in character with the alt in the registry, a fresh store and the clock at NOW. The price
	-- reference is replaced by Priced (a function of the item key).
	local function Scenario(fn, opts)
		local o = opts or {}
		local savedDB, savedTWDB = _G.AgioDB, Agio.db
		local saved = {}
		for _, name in ipairs(GLOBALS) do
			saved[name] = _G[name]
		end
		local savedRef = PE.GetReference

		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.ClearLog()
		live = {}
		_G.C_Item = { GetItemCount = function(id, includeBank) return LiveCount(id, includeBank) end }
		Agio.Characters.ResetSessionForTests()
		_G.time = function() return NOW end
		_G.UnitName = function() return "Ana", "Ruiz" end
		_G.GetRealmName = function() return "Realm 3 Normal" end
		_G.UnitFactionGroup = function() return "Horde" end
		_G.UnitGUID = function() return "Player-1-0A1" end
		PE.GetReference = o.Priced or function() return nil end
		Chars.RegisterCurrent()
		Agio.db.accountCharacters[ALT] = {
			name = F.ALT.name, realm = F.ALT.realm, realmKey = F.ALT.realmKey, guid = F.ALT.guid,
			faction = F.ALT.faction, seen = 1,
		}

		local ok, err = pcall(fn)

		for _, name in ipairs(GLOBALS) do
			_G[name] = saved[name]
		end
		PE.GetReference = savedRef
		_G.AgioDB, Agio.db = savedDB, savedTWDB
		Agio.Characters.ResetSessionForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- Writes one captured source at a given instant (the clock is put back to NOW afterwards).
	local function WriteAt(ts, charKey, source, items, complete)
		_G.time = function() return ts end
		Inv.WriteSource(charKey, source, items, complete ~= false)
		if charKey == ME and (source == "bags" or source == "bank") then
			live[source] = items
		end
		_G.time = function() return NOW end
	end

	local function StockLine(lines)
		local label = Agio.Strings.T("tooltip", "tip_stock")
		for _, l in ipairs(lines) do
			if l.left == label then
				return l
			end
		end
		return nil
	end

	-- The stock line value of a count: the number and the unit of the client language (i18n key tip_units).
	local function Units(count)
		return count .. " " .. Agio.Strings.T("tooltip", "tip_units")
	end

	local function HasLine(lines, text)
		for _, l in ipairs(lines) do
			if l.left == text then
				return true
			end
		end
		return false
	end

	local function FindRow(rows, source, charKey)
		for _, row in ipairs(rows) do
			if row.source == source and row.charKey == charKey then
				return row
			end
		end
		return nil
	end

	local function FindItemRow(rows, itemKey)
		for _, row in ipairs(rows) do
			if row.itemKey == itemKey then
				return row
			end
		end
		return nil
	end

	-- Test C1: tooltip account total with a stale source and a missing one; the tooltip shows the value only.
	Test("Consumers 1: the tooltip account stock sums the characters and states no source notes", function()
		Scenario(function()
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40 })
			WriteAt(NOW - 4 * DAY, ALT, "bags", { [F.ITEM_A] = 5 }) -- bags are stale after 3 days

			local count, status = Inv.GetCount(ITEM, { scope = "account" })
			AssertEq(count, 45, "the account stock is the sum of the characters' bags")
			AssertTrue(status.stale, "the stale bags are reported by the contract")
			AssertTrue(#status.missing > 0, "the sources never captured are reported by the contract")

			local lines = Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)
			local stock = StockLine(lines)
			AssertTrue(stock ~= nil, "the tooltip has the stock line")
			AssertEq(stock.right, Units(45), "the tooltip shows the account total with its unit")

			local staleText = Status.SourceName("bags") .. ": " .. Status.AgeText(4 * DAY)
			AssertTrue(not HasLine(lines, staleText), "the tooltip does not name the stale bags")
			AssertTrue(not HasLine(lines, Agio.Strings.T("inventory_status", "missing_line", table.concat({
				Status.SourceName("bank"), Status.SourceName("mail"), Status.SourceName("auction"),
			}, ", "))), "the tooltip does not name the sources never captured")
		end)
	end)

	-- Test C2: the inventory table has a row per character (the logged-in one live) and the account total. No sub-lines,
	-- no unpriced group: a value with no price counts 0 and the table shows "—".
	Test("Consumers 2: the inventory table has a row per character and the account total, with no notes or unpriced group", function()
		local priced = { [ITEM] = { 1000, "typical" } }
		Scenario(function()
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40, [F.ITEM_B] = 3 })
			WriteAt(NOW - 4 * DAY, ALT, "bags", { [F.ITEM_A] = 5 })

			local data = Agio.InventoryValue.Read()
			AssertEq(#data.characters, 2, "one row per character with a snapshot")
			AssertEq(data.characters[1].charKey, ME, "the character with more value comes first")
			AssertEq(data.characters[1].units, 43, "Ana holds 40 linen and 3 silk")
			AssertEq(data.characters[1].copper, 40000, "Ana's linen valued at the reference")
			AssertEq(data.characters[2].units, 5, "Bruno holds 5 linen, stale or not")
			AssertEq(data.characters[2].copper, 5000, "Bruno's linen valued at the reference")
			AssertEq(data.characters[2].notes, nil, "a row has no sub-line about its sources")

			AssertEq(data.total.units, 48, "the account total counts every unit")
			AssertEq(data.total.copper, 45000, "the account total values the priced units only")
			AssertEq(data.total.notes, nil, "the total has no sub-line either")
			AssertEq(data.unpricedItems, nil, "there is no unpriced group")

			local sources = Inv.GetBreakdown(ITEM, { scope = "character", charKey = ALT })
			AssertEq(#sources, 4, "every captured source of a character is listed")
			local bank = FindRow(sources, "bank", ALT)
			AssertEq(bank.ts, nil, "a source never captured has no timestamp")
			AssertEq(bank.enabled, true, "and is enabled by default")
		end, { Priced = function(key) local p = priced[key]; return p and p[1] or nil end })
	end)

	-- Test C3: the account total is the logged-in character (live) plus the alts' snapshots, each unit counted once.
	Test("Consumers 3: the account total is the live character plus the alt snapshots, each unit once", function()
		local priced = { [ITEM] = { 1000, "typical" } }
		Scenario(function()
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40, [F.ITEM_B] = 3 })
			WriteAt(NOW, ALT, "bags", { [F.ITEM_A] = 5 })

			local data = Agio.InventoryValue.Read()
			AssertEq(data.total.units, 48, "40 + 3 of the logged-in character and 5 of the alt, once each")
			AssertEq(data.total.copper, 45000, "the linen of both characters is valued at the reference")
			AssertEq(data.remainder, nil, "the account has no remainder row")
		end, { Priced = function(key) local p = priced[key]; return p and p[1] or nil end })
	end)

	-- Test C5: the preference of a source changes every reader at once and announces it.
	Test("Consumers 5: turning a source off changes the tooltip, the account count and the event", function()
		Scenario(function()
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40 })
			WriteAt(NOW, ME, "bank", { [F.ITEM_A] = 10 })
			WriteAt(NOW, ALT, "bags", { [F.ITEM_A] = 5 })

			local events = {}
			Inv.Subscribe(function(payload) events[#events + 1] = payload end)
			AssertEq(Inv.GetCount(ITEM, { scope = "account" }), 55, "all sources on: 40 + 10 + 5")
			AssertEq(StockLine(Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)).right, Units(55), "the tooltip shows 55")

			Agio.Config.Set("inventorySources", { bags = false, bank = true, mail = true, auction = true })
			AssertEq(#events, 1, "the preference change is announced once")
			AssertEq(events[1].source, "config", "as a config change")
			AssertEq(Inv.GetCount(ITEM, { scope = "account" }), 10, "bags off: only the bank counts")
			AssertEq(StockLine(Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)).right, Units(10), "the tooltip follows at once")
		end)
	end)

	-- Test C7: the stock line value is the units with the unit of the client language, and a dash without units.
	Test("Consumers 7: the stock line shows the units in the client language and a dash when the account has none", function()
		Scenario(function()
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40 })
			local prevLocale = _G.GetLocale
			_G.GetLocale = function() return "enUS" end
			local ok, err = pcall(function()
				AssertEq(StockLine(Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)).right, "40 pcs.", "English shows pcs.")
			end)
			_G.GetLocale = prevLocale
			if not ok then
				error(err, 0)
			end

			WriteAt(NOW, ME, "bags", {})
			AssertEq(StockLine(Agio.MODULES.ItemTooltip.BuildLines(F.ITEM_A)).right, "—", "no units: the dash, the line stays")
		end)
	end)

	-- Test C6: the status text states the age in the units of the age; the helpers are the same everywhere.
	Test("Consumers 6: the age text uses minutes, hours and days, and the notes keep the stale and the missing apart", function()
		AssertEq(Status.AgeText(5 * 60), Agio.Strings.T("inventory_status", "age_minutes", 5), "minutes")
		AssertEq(Status.AgeText(3 * 3600), Agio.Strings.T("inventory_status", "age_hours", 3), "hours")
		AssertEq(Status.AgeText(DAY), Agio.Strings.T("inventory_status", "age_day"), "one day")
		AssertEq(Status.AgeText(5 * DAY), Agio.Strings.T("inventory_status", "age_days", 5), "days")
		local notes = Status.Notes({
			{ source = "bags", enabled = true, ts = 1, ageSec = 5 * DAY, stale = true, complete = true },
			{ source = "bank", enabled = true, ts = nil },
			{ source = "mail", enabled = false, ts = nil },
		})
		AssertEq(#notes, 2, "one stale line and one missing line; the disabled source is not reported")
		AssertEq(notes[1], Status.SourceName("bags") .. ": " .. Status.AgeText(5 * DAY), "the stale line")
		AssertEq(notes[2], Agio.Strings.T("inventory_status", "missing_line", Status.SourceName("bank")), "the missing line")
	end)

	-- Runs fn as another character of the account: the client name, realm and GUID the registry reads.
	local function AsCharacter(first, last, guid, fn)
		local prevName, prevRealm, prevGuid = _G.UnitName, _G.GetRealmName, _G.UnitGUID
		_G.UnitName = function() return first, last end
		_G.GetRealmName = function() return "Realm 3 Normal" end
		_G.UnitGUID = function() return guid end
		local ok, err = pcall(fn)
		_G.UnitName, _G.GetRealmName, _G.UnitGUID = prevName, prevRealm, prevGuid
		if not ok then
			error(err, 0)
		end
	end

	-- Test W1: the accounting window's bought and sold per item are the account's (all characters), whatever the inventory
	-- counts: the window reads no inventory, so neither the counts nor a missing count change them.
	Test("Accounting window 1: the item rows are bought and sold for the account, whatever the inventory counts", function()
		Scenario(function()
			Accounting.ResetForTests()
			Accounting.RecordBuy(ITEM, "Linen Cloth", 10, 5000, NOW - 100)
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 4 })
			AsCharacter("Bruno", "Soto", F.ALT.guid, function()
				Accounting.RecordBuy(ITEM, "Linen Cloth", 6, 3000, NOW - 100)
			end)
			WriteAt(NOW, ALT, "bags", { [F.ITEM_A] = 9 })
			for _, key in ipairs({ ME, ALT }) do
				for _, source in ipairs({ "bank", "mail", "auction" }) do
					WriteAt(NOW, key, source, {})
				end
			end

			local f = Agio.AccountingWindow.Build(Accounting.Store(), { period = "30D", char = "all", nowSec = NOW })
			local row = FindItemRow(f.items, ITEM)
			AssertTrue(row ~= nil, "the linen cloth has a row")
			AssertEq(row.bought, 16, "bought 10 + 6 on both characters")
			AssertEq(row.sold, 0, "nothing sold")
			AssertEq(row.gain, -8000, "the gain is the money spent: 5000 + 3000")
			AssertEq(f.totals.purchases, 8000, "the purchases of the account")
		end)
	end)

	-- Test W2: the accounting window lists the items of the period only (the silk cloth is in the bags, but was neither
	-- bought nor sold in the period, so it is left out).
	Test("Accounting window 2: only the items of the period are listed", function()
		Scenario(function()
			Accounting.ResetForTests()
			Accounting.RecordBuy(ITEM, "Linen Cloth", 10, 5000, NOW - 100)
			WriteAt(NOW, ME, "bags", { [F.ITEM_A] = 40, [F.ITEM_B] = 3 })
			WriteAt(NOW - 4 * DAY, ALT, "bags", { [F.ITEM_A] = 5 })

			local f = Agio.AccountingWindow.Build(Accounting.Store(), { period = "30D", char = "all", nowSec = NOW })
			AssertEq(#f.items, 1, "the linen cloth is the only item of the period")
			AssertEq(f.items[1].itemKey, ITEM, "and it is the linen cloth")
		end)
	end)

	-- Test D1: GetAge and GetSources are no longer part of the contract (the ages come from GetBreakdown rows).
	Test("Inventory contract: GetAge and GetSources are removed", function()
		AssertEq(Inv.GetAge, nil, "Agio.Inventory.GetAge does not exist")
		AssertEq(Inv.GetSources, nil, "Agio.Inventory.GetSources does not exist")
	end)
end
