-- Synthetic Agio Sync pricebook (schema 2, with the additive per-suffix rows) for the offline tests. It writes
-- ns.PricebookData the way the app's pricebook_active.lua does: the item columns in order, a row per item (or per
-- "<id>:<suffix>"), and no_value (0) for a column without a value. Tests only: never listed in a TOC and never loaded by
-- the game.
local Pricebook = {}

Pricebook.COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }

-- ns: the addon namespace shared with the adapter (the harness passes it to MarketProviderAdapter.lua).
-- rows: { [itemId] = { lowest = 100, typical = 120, longTerm = 110, salesPerDay = 3.5, listings = 4, recent = 118, asOfHour = 472000 } }
-- asOfDay: the day the pricebook was made (a text date, as the app writes it); nil writes no date.
function Pricebook.Set(ns, rows, asOfDay)
	local data = {}
	for id, row in pairs(rows) do
		local packed = {}
		for i, column in ipairs(Pricebook.COLUMNS) do
			packed[i] = row[column] or 0
		end
		data[id] = packed
	end
	ns.PricebookData = {
		schema = "agio_vault.pricebook",
		schema_version = 2,
		as_of_date = asOfDay,
		no_value = 0,
		series = { region = "us", ruleset = "normal", faction = "horde", external_key = "blizzard:1:1" },
		items = { columns = Pricebook.COLUMNS, data = data },
	}
end

-- Removes the pricebook from the namespace (no file loaded).
function Pricebook.Clear(ns)
	ns.PricebookData = nil
end

return Pricebook
