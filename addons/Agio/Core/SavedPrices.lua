local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.SavedPrices: the saved copy of the Agio Sync tables. An addon update replaces the package folders and empties the files
-- that Agio Sync wrote; the saved variables survive. The publish file of each folder offers its tables here. When the
-- saved data of the folder is loaded, the file and the copy are compared and the best one is published. Raw rows are then packed
-- in the background (Agio.PriceRows), and at the end the saved global points to the published table itself.
-- The rules are in docs/spec/02, "Saved copy of the Agio Sync tables" and "Compact form of the prices".
--
-- The copy is never in the saved file of an addon that holds the player's data: a saved file is one Lua chunk, and the
-- client drops all of it when it does not load.

local SavedPrices = {}
Agio.SavedPrices = SavedPrices

local PriceRows = Agio.PriceRows

-- The history copy. With false, Agio_HistoryCopy is never loaded and the history works without a copy.
SavedPrices.KEEP_HISTORY = true
-- The realms not in use. With true they stay in the copy, and in memory until the logout.
SavedPrices.KEEP_OTHER_REALMS = false
-- The constants the tables of one saved file may use together: Lua 5.1 allows 2^18 in one function.
SavedPrices.MAX_CONSTANTS = 250000

local FORMAT = 1
local MAX_DEPTH = 20
local MODULE = "pricebook"
-- The time of a frame that the packing may use.
local PACK_BUDGET_MS = 3
-- Rows between two looks at the clock.
local PACE_EVERY = 8

local jobs = Agio.FrameJobs.New({ log = MODULE, budgetMs = PACK_BUDGET_MS, pauseInCombat = true })

-- The folders that offer tables: the addon whose saved file holds the copy, its saved global and the kinds, the most
-- valuable first (the first ones take the room of the file).
local STORES = {
	Agio_Prices = { host = "Agio_Prices", global = "AgioPricesCopy", kinds = { "active", "status", "extras" } },
	Agio_Houses = { host = "Agio_Houses", global = "AgioHousesCopy", kinds = { "houses" } },
	Agio_Realms = { host = "Agio_Realms", global = "AgioRealmsCopy", kinds = { "realms" } },
	Agio_History = { host = "Agio_HistoryCopy", global = "AgioHistoryCopy", kinds = { "history" } },
}

-- folder -> { kind -> table } not settled yet.
local offered = {}

---@return number  milliseconds of the client's profiler clock (0 when the client has none)
local function ProfileMs()
	return type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or 0
end

---@param level string
---@param event string
---@param message string
---@param fields table
---@param ms number|nil
local function Log(level, event, message, fields, ms)
	Agio.Log(level, MODULE, event, message, fields, ms)
end

-- ---------------------------------------------------------------------------
-- What a table holds: its rows, its series and its date
-- ---------------------------------------------------------------------------

---@param tbl any
---@return integer  how many columns the table names
local function Columns(tbl)
	return type(tbl) == "table" and type(tbl.columns) == "table" and #tbl.columns or 0
end

---@param house any
---@return boolean
local function HouseHasRows(house)
	return type(house) == "table" and Columns(house) > 0 and PriceRows.HasAny(house.data)
end

-- Every table of rows of a kind: visit(holder, field, columns, house) for each one, columns nil for the history.
---@param kind string
---@param tbl any
---@param visit fun(holder: table, field: string, columns: integer|nil, house: string|nil)
local function EachRows(kind, tbl, visit)
	if type(tbl) ~= "table" then
		return
	end
	if kind == "active" then
		if type(tbl.items) == "table" and type(tbl.items.data) == "table" then
			visit(tbl.items, "data", Columns(tbl.items))
		end
	elseif kind == "history" then
		if type(tbl.items) == "table" then
			visit(tbl, "items", nil)
		end
	elseif kind == "houses" and type(tbl.houses) == "table" then
		for key, house in pairs(tbl.houses) do
			if type(house) == "table" and type(house.data) == "table" then
				visit(house, "data", Columns(house), key)
			end
		end
	end
end

-- Empties the compact rows that cannot be read, in a table that has just been loaded: no reader may meet them.
---@param kind string
---@param tbl any
---@param source string  "file" | "copy"
local function DropBroken(kind, tbl, source)
	EachRows(kind, tbl, function(holder, field, columns, house)
		local ok, reason = PriceRows.Check(holder[field], columns)
		if not ok then
			holder[field] = {}
			Log("warn", "rows.refused", "Compact rows that cannot be read were dropped", {
				kind = kind, house = house, source = source, reason = reason,
			})
		end
	end)
end

-- Why a table cannot be used: "missing", "broken" (not the shape of its kind) or "empty". nil for a table with data.
---@param kind string
---@param tbl any
---@return string|nil
local function Refusal(kind, tbl)
	if tbl == nil then
		return "missing"
	end
	if type(tbl) ~= "table" then
		return "broken"
	end
	if kind == "active" then
		if type(tbl.items) ~= "table" or type(tbl.items.data) ~= "table" or Columns(tbl.items) == 0 then
			return "broken"
		end
		return not PriceRows.HasAny(tbl.items.data) and "empty" or nil
	elseif kind == "status" then
		return next(tbl) == nil and "empty" or nil
	elseif kind == "extras" then
		if type(tbl.datasets) ~= "table" then
			return "broken"
		end
		return next(tbl.datasets) == nil and "empty" or nil
	elseif kind == "history" then
		if type(tbl.items) ~= "table" then
			return "broken"
		end
		return not PriceRows.HasAny(tbl.items) and "empty" or nil
	end
	-- "houses", and one realm book: the same shape.
	if type(tbl.houses) ~= "table" then
		return "broken"
	end
	for _, house in pairs(tbl.houses) do
		if HouseHasRows(house) then
			return nil
		end
	end
	return "empty"
end

---@param value any
---@return string
local function Lower(value)
	return type(value) == "string" and value:lower() or "?"
end

-- The region and ruleset of a houses or realm book ("us.normal").
---@param book table
---@return string
local function ScopeOf(book)
	return Lower(book.region) .. "." .. Lower(book.ruleset)
end

-- The series a table is about. Tables of two series are not two versions of the same data.
---@param kind string
---@param tbl table
---@return string
local function SeriesOf(kind, tbl)
	if kind == "active" or kind == "history" then
		local series = type(tbl.series) == "table" and tbl.series or {}
		return ScopeOf(series) .. "." .. Lower(series.faction)
	end
	return ""
end

---@param tbl table
---@return AgioPriceDate
local function BookDate(tbl)
	return { hour = tonumber(tbl.as_of_hour), day = Agio.PriceDates.DayOfIso(tbl.as_of_date) }
end

-- Whether `copy` is newer than `file`, by the date that the tables of the kind carry.
---@param kind string
---@param copy table
---@param file table
---@return boolean
local function IsNewer(kind, copy, file)
	if kind == "status" then
		local fileAt = Agio.Sync.StatusTime(file)
		return fileAt > 0 and Agio.Sync.StatusTime(copy) > fileAt
	end
	if kind == "extras" then
		-- UTC texts of one form ("2026-12-03T19:00:00Z"): their order as texts is their order in time.
		local a, b = copy.updated_at, file.updated_at
		return type(a) == "string" and type(b) == "string" and #a == #b and a > b
	end
	return Agio.PriceDates.IsNewer(BookDate(copy), BookDate(file))
end

-- A date more than one day ahead of the clock is a wrong one: such a copy would beat every file to come.
---@param kind string
---@param tbl table
---@return boolean
local function FromFuture(kind, tbl)
	local now = type(_G.time) == "function" and _G.time() or 0
	if now <= 0 then
		return false
	end
	if kind == "status" then
		return Agio.Sync.StatusTime(tbl) > now + 86400
	end
	if kind == "extras" then
		local day = Agio.PriceDates.DayOfIso(type(tbl.updated_at) == "string" and tbl.updated_at:sub(1, 10) or nil)
		return Agio.PriceDates.IsNewer({ day = day }, { day = math.floor(now / 86400) + 1 })
	end
	return Agio.PriceDates.IsNewer(BookDate(tbl), { day = math.floor(now / 86400) + 1 })
end

-- The date of a table for the log.
---@param kind string
---@param tbl table
---@return string|number|nil
local function DateLabel(kind, tbl)
	if kind == "status" then
		return Agio.Sync.StatusTime(tbl)
	elseif kind == "extras" then
		return tbl.updated_at
	elseif type(tbl.houses) == "table" then
		local newest = nil
		for _, house in pairs(tbl.houses) do
			local date = type(house) == "table" and type(house.as_of_date) == "string" and house.as_of_date or nil
			if date and (newest == nil or date > newest) then
				newest = date
			end
		end
		return newest
	end
	return tbl.as_of_date
end

-- ---------------------------------------------------------------------------
-- The choice between the file and the copy
-- ---------------------------------------------------------------------------

-- Whether the copy wins a comparison of two tables with data, and why it does not.
---@param kind string
---@param file table
---@param copy table
---@return boolean wins
---@return string|nil reason
local function CopyWins(kind, file, copy)
	if FromFuture(kind, copy) then
		return false, "future_date"
	end
	if not IsNewer(kind, copy, file) then
		return false, "not_newer"
	end
	return true, nil
end

-- The player's price download preference, nil while it cannot be read (nothing is left out then).
---@return table|nil
local function DownloadChoice()
	local config = Agio.Config
	local value = config and type(config.Get) == "function" and config.Get("priceDownload") or nil
	return type(value) == "table" and value or nil
end

-- Whether the player still downloads a house: a house turned off must not live on in the copy.
---@param houseKey string
---@return boolean
local function HouseWanted(houseKey)
	local choice = DownloadChoice()
	local houses = choice and choice.houses
	if type(houses) ~= "table" then
		return true
	end
	if houseKey == "neutral" then
		return houses.neutral ~= false
	end
	local characters = Agio.Characters
	local me = characters and type(characters.GetCurrent) == "function" and characters.GetCurrent() or nil
	local own = type(me) == "table" and type(me.faction) == "string" and me.faction:lower() or nil
	return own == nil or own == houseKey or houses.other ~= false
end

-- A book with the houses of `houses` and every other field of `book`.
---@param book table
---@param houses table
---@return table
local function WithHouses(book, houses)
	local out = {}
	for k, v in pairs(book) do
		out[k] = v
	end
	out.houses = houses
	return out
end

-- One book from the file and the copy, house by house.
---@param file any
---@param copy any
---@return any book
---@return string origin  "file" | "copy" | "mixed"
---@return string|nil refused  why the copy was not used
local function PickHouses(file, copy)
	local copyWhy = Refusal("houses", copy)
	if copyWhy then
		return file, "file", copyWhy
	end
	local fileOk = Refusal("houses", file) == nil
	if fileOk and ScopeOf(file) ~= ScopeOf(copy) then
		return file, "file", "other_series"
	end
	if fileOk and (tonumber(file.no_value) or 0) ~= (tonumber(copy.no_value) or 0) then
		return file, "file", "no_value"
	end
	local houses, fromFile, fromCopy, reason = {}, 0, 0, nil
	if fileOk then
		for key, house in pairs(file.houses) do
			houses[key] = house
			fromFile = fromFile + (HouseHasRows(house) and 1 or 0)
		end
	end
	for key, house in pairs(copy.houses) do
		if HouseHasRows(house) then
			local current = houses[key]
			local wins, why = true, nil
			if not HouseWanted(key) then
				wins, why = false, "not_downloaded"
			elseif HouseHasRows(current) then
				wins, why = CopyWins("houses", current, house)
			end
			if wins then
				fromFile = fromFile - (HouseHasRows(current) and 1 or 0)
				fromCopy = fromCopy + 1
				houses[key] = house
			else
				reason = why
			end
		end
	end
	if fromCopy == 0 then
		return file, "file", reason
	end
	return WithHouses(fileOk and file or copy, houses), fromFile > 0 and "mixed" or "copy", reason
end

-- The best table of a kind from the file and the copy (see PickHouses for the results).
---@param kind string
---@param file any
---@param copy any
---@return any tbl
---@return string origin
---@return string|nil refused
local function Pick(kind, file, copy)
	if kind == "houses" then
		return PickHouses(file, copy)
	end
	local copyWhy = Refusal(kind, copy)
	if copyWhy then
		return file, "file", copyWhy
	end
	if kind == "history" then
		local choice = DownloadChoice()
		if choice and choice.historyRange == "none" then
			return file, "file", "not_downloaded"
		end
	end
	if Refusal(kind, file) then
		return copy, "copy", nil
	end
	if SeriesOf(kind, file) ~= SeriesOf(kind, copy) then
		return file, "file", "other_series"
	end
	local wins, why = CopyWins(kind, file, copy)
	if wins then
		return copy, "copy", nil
	end
	return file, "file", why
end

-- ---------------------------------------------------------------------------
-- What fits in a saved file
-- ---------------------------------------------------------------------------

-- The constants of a table: every key, string and number of it. Without `seen` a value that repeats counts each time (quick,
-- and never less than the real number); with it only the distinct ones count, and the walk stops over the limit.
---@param tbl table
---@param seen table|nil
---@param n integer
---@param depth integer
---@return integer|nil count  nil when the client cannot write the table back
local function CountConstants(tbl, seen, n, depth)
	if depth > MAX_DEPTH then
		return nil
	end
	local limit = SavedPrices.MAX_CONSTANTS
	for k, v in pairs(tbl) do
		local keyType, valueType = type(k), type(v)
		if keyType ~= "string" and keyType ~= "number" and keyType ~= "boolean" then
			return nil
		end
		if not seen then
			n = n + 1
		elseif not seen[k] then
			seen[k] = true
			n = n + 1
		end
		if valueType == "table" then
			local inner = CountConstants(v, seen, n, depth + 1)
			if not inner then
				return nil
			end
			n = inner
		elseif valueType == "string" or valueType == "number" then
			if valueType == "number" and (v ~= v or v == math.huge or v == -math.huge) then
				return nil
			end
			if not seen then
				n = n + 1
			elseif not seen[v] then
				seen[v] = true
				n = n + 1
			end
		elseif valueType ~= "boolean" then
			return nil
		end
		if seen and n > limit then
			return n
		end
	end
	return n
end

-- Whether a table fits in the room left in its saved file. A table that does not is logged and never saved in part.
---@param kind string
---@param tbl table
---@param used integer  the constants that the file already has
---@return integer|nil constants  the constants of the table, nil when it is not saved
local function Fits(kind, tbl, used)
	local limit = SavedPrices.MAX_CONSTANTS
	local n = CountConstants(tbl, nil, 0, 1)
	if n and used + n > limit then
		n = CountConstants(tbl, {}, 0, 1)
	end
	if n and used + n <= limit then
		return n
	end
	Log("warn", "copy.not_saved", "The table is not saved: an addon update will leave it without prices until the next sync", {
		kind = kind,
		reason = n and "constants" or "value",
		constants = n,
		used = used,
		limit = limit,
	})
	return nil
end

-- ---------------------------------------------------------------------------
-- Packing in the background
-- ---------------------------------------------------------------------------

-- The raw rows to pack: { kind, house, holder, field, columns, packed = the compact rows of the copy, when it has them }.
---@param work table[]
---@param kind string
---@param tbl table  the table in use
---@param copy any  its copy
local function AddWork(work, kind, tbl, copy)
	EachRows(kind, tbl, function(holder, field, columns, house)
		if PriceRows.IsPacked(holder[field]) or not PriceRows.HasAny(holder[field]) then
			return
		end
		local entry = { kind = kind, house = house, holder = holder, field = field, columns = columns }
		EachRows(kind, copy, function(copyHolder, copyField, _, copyHouse)
			local rows = copyHolder[copyField]
			if copyHouse == house and PriceRows.IsPacked(rows) and PriceRows.HasAny(rows) then
				entry.packed = rows
			end
		end)
		work[#work + 1] = entry
	end)
end

-- Packs one entry, inside a job. The rows of the copy take their place when they hold the same data. The change is one
-- assignment: until then every reader has the raw rows.
---@param entry table
---@param step fun()
local function PackEntry(entry, step)
	local raw = entry.holder[entry.field]
	local rows, reason, result = entry.packed, nil, "same"
	if not rows or not PriceRows.Same(raw, rows, entry.columns, step) then
		result = "packed"
		if entry.columns then
			rows, reason = PriceRows.Pack(raw, entry.columns, step)
		else
			rows, reason = PriceRows.PackHistory(raw, step)
		end
	end
	if not rows then
		Log("warn", "pack.refused", "These rows do not fit in the compact form: they stay as they are", {
			kind = entry.kind, house = entry.house, reason = reason,
		})
		return
	end
	entry.holder[entry.field] = rows
	Log("info", "pack.rows", "Rows in the compact form", {
		kind = entry.kind, house = entry.house, rows = PriceRows.Count(rows), result = result,
	})
end

-- Packs the raw rows in use and then saves. Until the end the saved global keeps the copy of before, whole, so a logout or a
-- reload in the middle loses nothing.
---@param folder string
---@param work table[]
---@param save fun()
local function PackAndSave(folder, work, save)
	if #work == 0 then
		save()
		return
	end
	local calls = 0
	local function Step()
		calls = calls + 1
		if calls >= PACE_EVERY then
			calls = 0
			jobs.Pace()
		end
	end
	jobs.Start("pack." .. folder, function()
		while work[1] do
			-- Out of the list first, so its raw rows are released when they are packed.
			PackEntry(table.remove(work, 1), Step)
		end
	end, function(stats)
		save()
		Log("info", "pack.done", "The prices are packed", {
			addon = folder, frames = stats.frames, longestMs = math.floor(stats.longestMs * 10 + 0.5) / 10,
		}, math.floor(stats.ms + 0.5))
	end)
end

-- ---------------------------------------------------------------------------
-- Settling a folder
-- ---------------------------------------------------------------------------

---@param kind string
---@param tbl any
---@param origin string
---@param refused string|nil
---@param started number
---@param date string|number|nil
local function Publish(kind, tbl, origin, refused, started, date)
	-- "not_newer" is every normal login and "missing" every first one: they are not worth a warning.
	if refused then
		local expected = refused == "not_newer" or refused == "missing"
		Log(expected and "debug" or "info", "copy.refused", "The saved copy was not used", { kind = kind, reason = refused })
	end
	if type(tbl) == "table" then
		Agio.Pricebook.Set(kind, tbl, {
			origin = origin,
			date = date,
			ms = math.floor(ProfileMs() - started + 0.5),
		})
	end
end

-- The saved global of a store, checked: { format, ... }. An empty table when there is none or it is of another format.
---@param store table
---@return table
local function ReadSaved(store)
	local saved = _G[store.global]
	if type(saved) == "table" and saved.format == FORMAT then
		return saved
	end
	if saved ~= nil then
		Log("warn", "copy.refused", "The saved copy has another format: it is dropped", { global = store.global, reason = "format" })
	end
	return {}
end

-- The realms: only the one in use is published. See docs/spec/02, "The copy of the other realms".
---@param store table
---@param slots any  the realm books of the files, by slot
---@param scope string  the region and ruleset in use
local function SettleRealms(store, slots, scope)
	local started = ProfileMs()
	local saved = ReadSaved(store).realms
	saved = type(saved) == "table" and saved or {}
	local others, work = {}, {}
	for realm, book in pairs(saved) do
		DropBroken("houses", book, "copy")
		if realm ~= scope and type(realm) == "string" and Refusal("houses", book) == nil then
			others[realm] = book
		end
	end
	local file, slot, leftOut = nil, "copy", {}
	for key, book in pairs(type(slots) == "table" and slots or {}) do
		DropBroken("houses", book, "file")
		if Refusal("houses", book) == nil then
			local realm = ScopeOf(book)
			if realm == scope then
				file, slot = book, key
			elseif SavedPrices.KEEP_OTHER_REALMS or others[realm] then
				others[realm] = PickHouses(book, others[realm])
			else
				leftOut[#leftOut + 1] = realm
			end
		end
	end
	local book, origin, refused = PickHouses(file, saved[scope])
	local inUse = Refusal("houses", book) == nil
	if inUse and not SavedPrices.KEEP_OTHER_REALMS then
		for realm in pairs(others) do
			leftOut[#leftOut + 1] = realm
		end
		others = {}
	end
	if inUse then
		AddWork(work, "houses", book, saved[scope])
	end
	for realm, other in pairs(others) do
		AddWork(work, "houses", other, saved[realm])
	end
	if #leftOut > 0 then
		table.sort(leftOut)
		Log("info", "copy.left_out", "Realms not in use were left out of the saved copy", { realms = table.concat(leftOut, " "), inUse = scope })
	end
	if inUse then
		-- The registry gets a table of its own: the reader that frees a slot never touches the saved one.
		Publish("realms", { [slot] = book }, origin, refused, started, DateLabel("houses", book))
	end
	PackAndSave("Agio_Realms", work, function()
		local keep, used = {}, 0
		local function Keep(realm, tbl)
			local n = Fits("realms", tbl, used)
			if not n then
				tbl, n = saved[realm], 0
			end
			keep[realm] = tbl
			used = used + n
		end
		if inUse then
			Keep(scope, book)
		end
		for realm, other in pairs(others) do
			Keep(realm, other)
		end
		_G[store.global] = next(keep) ~= nil and { format = FORMAT, realms = keep } or nil
	end)
end

-- Compares, publishes and saves every kind of a store.
---@param folder string
---@param store table
---@param files table  kind -> table
local function SettleKinds(folder, store, files)
	local saved = ReadSaved(store)
	local best, work = {}, {}
	for i = 1, #store.kinds do
		local kind = store.kinds[i]
		local started = ProfileMs()
		DropBroken(kind, files[kind], "file")
		DropBroken(kind, saved[kind], "copy")
		local tbl, origin, refused = Pick(kind, files[kind], saved[kind])
		if Refusal(kind, tbl) == nil then
			best[kind] = tbl
			AddWork(work, kind, tbl, saved[kind])
		end
		Publish(kind, tbl, origin, refused, started, type(tbl) == "table" and DateLabel(kind, tbl) or nil)
	end
	PackAndSave(folder, work, function()
		local keep, used = { format = FORMAT }, 0
		for i = 1, #store.kinds do
			local kind = store.kinds[i]
			local n = best[kind] and Fits(kind, best[kind], used)
			if n then
				keep[kind] = best[kind]
				used = used + n
			elseif best[kind] then
				-- An older copy that is whole is better than none.
				keep[kind] = saved[kind]
			end
		end
		_G[store.global] = next(best) ~= nil and keep or nil
	end)
end

-- Publishes the files as they came: no copy to compare with, or an error while comparing.
---@param folder string
---@param store table
---@param files table
---@param scope string|nil
local function PublishFiles(folder, store, files, scope)
	if folder == "Agio_Realms" then
		local own = {}
		for slot, book in pairs(type(files.realms) == "table" and files.realms or {}) do
			if type(book) == "table" and ScopeOf(book) == scope then
				DropBroken("houses", book, "file")
				own[slot] = book
			end
		end
		if next(own) ~= nil then
			Agio.Pricebook.Set("realms", own, { origin = "file" })
		end
		return
	end
	for i = 1, #store.kinds do
		local kind = store.kinds[i]
		DropBroken(kind, files[kind], "file")
		Agio.Pricebook.Set(kind, files[kind], { origin = "file" })
	end
end

--- The publish file of a folder hands over its tables. They leave the namespace of the folder, so the one that is not
--- published is freed. Nothing is published before the saved data of the folder is loaded (see Settle).
---@param folder string
---@param ns table  the namespace of the folder
---@param fields table<string, string>  kind -> field of ns
function SavedPrices.Offer(folder, ns, fields)
	if not STORES[folder] then
		Log("warn", "offer.unknown", "A folder without a saved copy offered tables", { addon = tostring(folder) })
		return
	end
	local tables = {}
	for kind, field in pairs(fields) do
		tables[kind] = ns[field]
		ns[field] = nil
	end
	offered[folder] = tables
end

--- Compares what a folder offered with its saved copy, and publishes the best. Runs once per offer; without one it does
--- nothing. The realms wait until the region and ruleset of the character are known.
---@param folder string
---@return boolean settled
function SavedPrices.Settle(folder)
	local store, files = STORES[folder], offered[folder]
	if not store or not files then
		return false
	end
	local scope = nil
	if folder == "Agio_Realms" then
		local provider = Agio.MarketProvider
		scope = provider and type(provider.GetActiveRegionRuleset) == "function" and provider.GetActiveRegionRuleset() or nil
		if not scope then
			Log("debug", "copy.waiting", "The realm of the character is not known yet: the realm prices wait", { addon = folder })
			return false
		end
	end
	-- Taken before the host addon loads: its ADDON_LOADED may call this function again.
	offered[folder] = nil
	if store.host ~= folder and not (SavedPrices.KEEP_HISTORY and Agio.AddonsAdapter.Load(store.host)) then
		Log("info", "copy.off", "This table has no saved copy in this session", { addon = store.host, enabled = SavedPrices.KEEP_HISTORY })
		PublishFiles(folder, store, files, scope)
		local work = {}
		for i = 1, #store.kinds do
			AddWork(work, store.kinds[i], files[store.kinds[i]], nil)
		end
		PackAndSave(folder, work, function() end)
		return true
	end
	local ok
	if scope then
		ok = Agio.SafeCall(MODULE, "settle", SettleRealms, store, files.realms, scope)
	else
		ok = Agio.SafeCall(MODULE, "settle", SettleKinds, folder, store, files)
	end
	if not ok then
		PublishFiles(folder, store, files, scope)
	end
	return true
end

--- Offline tests only: forgets what was offered.
function SavedPrices.ResetForTests()
	offered = {}
	jobs.Reset()
end

-- The client loads the files of an addon, then its saved data, then fires its ADDON_LOADED.
if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if offered[addonName] then
			SavedPrices.Settle(addonName)
		end
	end)
end

return SavedPrices
