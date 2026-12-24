-- Synthetic owned-stock data for tests/inventory_contract.lua. Test-only: it is never listed in a TOC, never loaded by
-- the game and never copied by the deploy script (tests/run.lua guards the TOCs).
return {
	-- Sentinel that the test's issecretvalue stub reports as a secret value.
	SECRET = -999,

	-- The logged-in character of the tests (the client reports it through the UnitName/GetRealmName stubs).
	ME = { key = "Ana Ruiz@normal", name = "Ana Ruiz", realm = "Realm 3 Normal", guid = "Player-1-0A1" },
	-- A second character of the registry (an alt).
	ALT = { key = "Bruno Soto@normal", name = "Bruno Soto", realm = "Realm 3 Normal", realmKey = "normal",
		guid = "Player-1-0B2", faction = "Horde" },

	ITEM_A = 2589, -- linen cloth
	ITEM_B = 4306, -- silk cloth
	ITEM_C = 2592, -- wool cloth

	-- Bags 0..4: slot -> stack, false for an empty slot.
	BAGS = {
		[0] = { { itemID = 2589, stackCount = 40 }, false },
		[1] = { { itemID = 4306, stackCount = 3 } },
		[2] = {},
		[3] = {},
		[4] = {},
	},

	-- Bank container (-1) and the first purchased bank bag (index 6).
	BANK = {
		[-1] = { { itemID = 2589, stackCount = 10 } },
		[6] = { { itemID = 2592, stackCount = 5 } },
	},

	-- Mailbox headers: hasItem and the attachments (itemID, count).
	MAIL = {
		{ hasItem = true, attachments = { { itemID = 2589, count = 4 } } },
		{ hasItem = false },
	},

	-- Owned auctions as GetOwnedList returns them: saleStatus 0 active, 1 sold (gold in the mailbox).
	AUCTIONS = {
		{ itemId = 2589, qty = 20, saleStatus = 0 },
		{ itemId = 4306, qty = 1, saleStatus = 1 },
	},
}
