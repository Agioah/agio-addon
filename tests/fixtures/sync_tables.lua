-- Synthetic Agio Sync tables for the offline tests, in the shapes of the files: the pricebook of the own house, the houses and realm
-- books, and the history. Invented data. Tests only: never listed in a TOC and never loaded by the game.
local SyncTables = {}

SyncTables.COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }

--- Raw rows for `count` items from id `from`, each with one variant. `base` tells the prices of two tables apart.
function SyncTables.Rows(base, hour, from, count)
	local rows = {}
	for i = 0, (count or 3) - 1 do
		local price = base + i
		rows[from + i] = ("%d,%d,%d,%s,%d,%d,%d,%s"):format(price, price + 10, price + 5, "1.5", 3, 20000, price + 1, hour or "")
		rows[(from + i) .. ":77"] = ("%d,,,,1,,,"):format(price + 500)
	end
	return rows
end

--- opts: base, date ("YYYY-MM-DD"), hour (nil: rows without an hour), from, count, faction, region, ruleset
function SyncTables.Active(opts)
	return {
		schema = "agio_vault.pricebook", schema_version = 2, as_of_date = opts.date, no_value = 0,
		series = { region = opts.region or "us", ruleset = opts.ruleset or "normal", faction = opts.faction or "horde" },
		items = { packed = true, columns = SyncTables.COLUMNS, data = SyncTables.Rows(opts.base, opts.hour, opts.from or 990100, opts.count) },
	}
end

--- opts: region, ruleset, houses = { [key] = the same options as Active }
function SyncTables.Houses(opts)
	local houses = {}
	for key, house in pairs(opts.houses) do
		houses[key] = {
			as_of_date = house.date, columns = SyncTables.COLUMNS,
			data = SyncTables.Rows(house.base, house.hour, house.from or 990100, house.count),
		}
	end
	return {
		schema = "agio_vault.pricebook_houses", schema_version = 1, no_value = 0,
		region = opts.region or "us", ruleset = opts.ruleset or "normal", houses = houses,
	}
end

--- opts: base, date, from, count, faction, region, ruleset
function SyncTables.History(opts)
	local items = {}
	for i = 0, (opts.count or 3) - 1 do
		local price = opts.base + i
		items[(opts.from or 990100) + i] = ("499640,%d,%d,3|20816,%d,%d,2;20817,%d,%d,4"):format(price, price + 5, price, price + 5, price + 1, price + 6)
	end
	return {
		schema = "agio_vault.history", schema_version = 1, as_of_date = opts.date, all_items = true,
		series = { region = opts.region or "us", ruleset = opts.ruleset or "normal", faction = opts.faction or "horde" },
		items = items,
	}
end

--- One house of the website download. opts: base, hour, from, count, faction, region, ruleset, history (true for one)
function SyncTables.Web(opts)
	local items = SyncTables.Rows(opts.base, opts.hour, opts.from or 990100, opts.count)
	return {
		schema = "agio.web_prices", schema_version = 1, no_value = 0,
		region = opts.region or "us", ruleset = opts.ruleset or "normal", faction = opts.faction or "horde",
		as_of_hour = opts.hour, columns = SyncTables.COLUMNS, items = items,
		history = opts.history and SyncTables.History(opts).items or nil,
	}
end

return SyncTables
