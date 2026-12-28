local Agio = _G.Agio or {}
_G.Agio = Agio

-- Owned stock per character: the single core owner of "how many units of an item does each character owns, and
-- where". The store is AgioDB.inventory (state, see ConfigSchema). The logged-in character's bags and bank are
-- read live from the client's own count (C_Item.GetItemCount); every other source is a snapshot captured by
-- Data/InventoryCapture.lua. No other addon is read for stock. Spec: docs/spec/01-CORE-API.md, section "Inventory contract".

local Inventory = {}
Agio.Inventory = Inventory

local LOG = "inventory"
local SCHEMA = 1
local BUDGET = 1000                 -- distinct items per source per character
local PRUNE_SEC = 90 * 86400        -- a source older than this is dropped at login
local DAY_SEC = 86400

-- Sources in breakdown order. The bags and bank of the logged-in character are live (LiveBagsBank), never snapshots.
-- The reagent bag counts with the bags and the reagent bank with the bank.
local CAPTURED = { "bags", "bank", "mail", "auction" }
local SOURCE_ORDER = { bags = 1, bank = 2, mail = 3, auction = 4 }
local ALL_SOURCES = { "bags", "bank", "mail", "auction" }
local LIVE_SOURCES = { bags = true, bank = true }
local STALE_DAYS = { bags = 3, bank = 14, mail = 3, auction = 1 }

local EVENT_INVENTORY = Agio.Contracts.EVENTS.INVENTORY_CHANGED
local EVENT_CONFIG = Agio.Contracts.EVENTS.CONFIG_CHANGED

Inventory.BUDGET = BUDGET

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

local function Clock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function Emit(payload)
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(EVENT_INVENTORY, payload)
	end
end

---@return table the store (AgioDB.inventory), created on first use
local function Store()
	if type(Agio.db) ~= "table" then
		Agio.Config.Init()
	end
	if type(Agio.db.inventory) ~= "table" then
		Agio.db.inventory = { schema = SCHEMA, chars = {} }
	end
	if type(Agio.db.inventory.chars) ~= "table" then
		Agio.db.inventory.chars = {}
	end
	return Agio.db.inventory
end

--- Registry key of the logged-in character, or nil while the client has not reported it yet.
---@return string|nil
local function CurrentKey()
	local chars = Agio.Characters
	if not chars or type(chars.GetCurrentKey) ~= "function" then
		return nil
	end
	return chars.GetCurrentKey()
end

--- The item id of an item key ("i:<id>", a number, a link). Caged pets, names and anything else give nil.
---@param itemKey any
---@return number|nil
local function ItemId(itemKey)
	local id = Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
	if id and id > 0 then
		return id
	end
	return nil
end

--- The sources selected for one call: opts.sources when given (taken as they are), else the true entries of
--- inventorySources.
---@param opts table|nil
---@return table<string, boolean>
local function Selected(opts)
	local set = {}
	if type(opts) == "table" and type(opts.sources) == "table" then
		for _, name in ipairs(opts.sources) do
			if SOURCE_ORDER[name] then
				set[name] = true
			end
		end
		return set
	end
	local pref = Agio.Config.Get("inventorySources")
	for _, name in ipairs(ALL_SOURCES) do
		if type(pref) == "table" and pref[name] == true then
			set[name] = true
		end
	end
	return set
end

--- The scope of one call: "account", or "character" with its registry key. nil for an unknown scope or when the
--- character key is unknown.
---@param opts table
---@return string|nil scope, string|nil charKey
local function ResolveScope(opts)
	local scope = opts.scope or "character"
	if scope == "account" then
		return "account", nil
	end
	if scope ~= "character" then
		return nil, nil
	end
	local key = opts.charKey or CurrentKey()
	if type(key) ~= "string" then
		return nil, nil
	end
	return "character", key
end

-- Keys of the characters a call considers, sorted. A character scope considers its one key even without a snapshot,
-- and the account scope considers the logged-in character too, so its missing sources are reported before the first
-- capture (never 0 and never silent).
---@return string[]
local function ConsideredKeys(scope, charKey)
	if scope == "character" then
		return { charKey }
	end
	local keys, seen = {}, {}
	for key in pairs(Store().chars) do
		keys[#keys + 1] = key
		seen[key] = true
	end
	local me = CurrentKey()
	if me and not seen[me] then
		keys[#keys + 1] = me
	end
	table.sort(keys)
	return keys
end

-- ---------------------------------------------------------------------------
-- Live client counts of the logged-in character (bags and bank)
-- ---------------------------------------------------------------------------
-- The client's own count is the truth for the logged-in character's bags and bank, so they are read live and are
-- never taken from a snapshot. C_Item.GetItemCount(itemInfo, includeBank, includeUses, includeReagentBank,
-- includeAccountBank) (Context7, warcraft-wiki: the reagent bank flag since patch 7.2.0; the account bank flag is not
-- used here). The bags are GetItemCount(id, false): the backpack and the bag slots. The total is
-- GetItemCount(id, true, false, true): the bank and the reagent bank added. The bank is the difference, so the two
-- never double count. Assumption (not verified in game): the reagent bag is one of the held bags of the first call.
-- If a client counts it only in the total, it still lands once, in the bank, and never twice.

--- A count from the client as a plain number; nil for a missing or secret value.
---@param value any
---@return number|nil
local function PlainCount(value)
	if type(value) ~= "number" or (type(_G.issecretvalue) == "function" and _G.issecretvalue(value) == true) then
		return nil
	end
	return value
end

--- The logged-in character's bags and bank of one item. nil for both when the client gives no count.
---@param id number
---@return number|nil bags, number|nil bank
local function LiveBagsBank(id)
	if not Agio.Client.Has("GetItemCount") then
		return nil, nil
	end
	local okBags, bagsRaw = Agio.SafeCall(LOG, "live.bags", Agio.Client.GetItemCount, id, false)
	local okAll, allRaw = Agio.SafeCall(LOG, "live.all", Agio.Client.GetItemCount, id, true, false, true)
	local bags, all = PlainCount(bagsRaw), PlainCount(allRaw)
	if not (okBags and okAll and bags and all) then
		return nil, nil
	end
	return bags, math.max(0, all - bags)
end

--- The client's count of an item in the bags, the bank and the reagent bank together. nil when the client gives no count.
---@param id number
---@return number|nil
local function ClientTotal(id)
	if not Agio.Client.Has("GetItemCount") then
		return nil
	end
	local ok, raw = Agio.SafeCall(LOG, "live.total", Agio.Client.GetItemCount, id, true, false, true)
	if not ok then
		return nil
	end
	return PlainCount(raw)
end

-- ---------------------------------------------------------------------------
-- Rows, sums and status
-- ---------------------------------------------------------------------------

--- The status fields of one captured source of one character (no count). ts is nil when the source was never captured.
---@return table row
local function SourceRow(charKey, name, entry, enabled, now)
	local row = { charKey = charKey, source = name, enabled = enabled }
	if entry then
		local age = math.max(0, now - (tonumber(entry.ts) or 0))
		row.ts = entry.ts
		row.ageSec = age
		row.complete = entry.complete == true
		row.stale = age > STALE_DAYS[name] * DAY_SEC
	end
	return row
end

--- The row of a live source of the logged-in character. ts is nil when the client gave no count (the source is missing).
---@return table row
local function LiveRow(charKey, name, enabled, count, now)
	local row = { charKey = charKey, source = name, enabled = enabled, live = true }
	if count ~= nil then
		row.ts = now
		row.ageSec = 0
		row.complete = true
		row.stale = false
		if enabled then
			row.count = count
		end
	end
	return row
end

--- One row per considered character and source. The logged-in character's bags and bank are live rows; every other
--- source is read from its snapshot.
---@return table[] rows
local function BuildRows(id, scope, charKey, selected)
	local now = NowSec()
	local chars = Store().chars
	local me = CurrentKey()
	local rows = {}
	for _, key in ipairs(ConsideredKeys(scope, charKey)) do
		local rec = chars[key]
		local liveBags, liveBank = nil, nil
		if key == me and (selected.bags or selected.bank) then
			liveBags, liveBank = LiveBagsBank(id)
		end
		for _, name in ipairs(CAPTURED) do
			if key == me and LIVE_SOURCES[name] then
				local count = liveBank
				if name == "bags" then
					count = liveBags
				end
				rows[#rows + 1] = LiveRow(key, name, selected[name] == true, count, now)
			else
				local entry = rec and type(rec.sources) == "table" and rec.sources[name] or nil
				local row = SourceRow(key, name, entry, selected[name] == true, now)
				if entry and row.enabled then
					row.count = (entry.items and entry.items[id]) or 0
				end
				rows[#rows + 1] = row
			end
		end
	end
	return rows
end

--- Sums the enabled rows. Missing (enabled, never captured or unavailable) rows add nothing and are reported.
---@return boolean contributed, number total, table status
local function Summarize(rows)
	local total, contributed = 0, false
	local stale, complete = false, true
	local missing, missingSet = {}, {}
	for _, row in ipairs(rows) do
		if row.enabled then
			if row.count ~= nil then
				total = total + row.count
				contributed = true
				if row.stale then
					stale = true
				end
				if row.complete == false then
					complete = false
				end
			elseif not missingSet[row.source] then
				missingSet[row.source] = true
				missing[#missing + 1] = row.source
			end
		end
	end
	table.sort(missing, function(a, b)
		return SOURCE_ORDER[a] < SOURCE_ORDER[b]
	end)
	return contributed, total, { missing = missing, stale = stale, complete = complete and #missing == 0 }
end

-- ---------------------------------------------------------------------------
-- Public reads
-- ---------------------------------------------------------------------------

--- Units of one item for a scope and the selected sources.
---@param itemKey string
---@param opts table|nil  scope ("character"|"account"), charKey, sources
---@return number|nil count, table|nil status  { missing, stale, complete }; nil when no selected source contributes
function Inventory.GetCount(itemKey, opts)
	local id = ItemId(itemKey)
	local o = type(opts) == "table" and opts or {}
	local scope, charKey = ResolveScope(o)
	if not id or not scope then
		return nil
	end
	local rows = BuildRows(id, scope, charKey, Selected(o))
	local contributed, total, status = Summarize(rows)
	if not contributed then
		return nil, status
	end
	return total, status
end

--- Units per item for a scope and the selected sources. Units only. The logged-in character's bags and bank are live:
--- their items are the ones named in opts.itemKeys, or else the items of its bags and bank snapshots merged with live
--- container item IDs so newly looted items are never missing while waiting for capture.
---@param opts table|nil  scope, charKey, sources, itemKeys
---@return table<string, number> totals  itemKey -> units (items with no units are absent)
function Inventory.GetTotals(opts)
	local o = type(opts) == "table" and opts or {}
	local scope, charKey = ResolveScope(o)
	local totals = {}
	if not scope then
		return totals
	end
	local selected = Selected(o)
	local filter = nil
	if type(o.itemKeys) == "table" then
		filter = {}
		for _, itemKey in ipairs(o.itemKeys) do
			local id = ItemId(itemKey)
			if id then
				filter[id] = true
			end
		end
	end
	local sums = {}
	local chars = Store().chars
	local me = CurrentKey()
	local liveMe = false
	local liveCandidates = {}
	for _, key in ipairs(ConsideredKeys(scope, charKey)) do
		local rec = chars[key]
		local isMe = key == me
		liveMe = liveMe or isMe
		for _, name in ipairs(CAPTURED) do
			local entry = rec and type(rec.sources) == "table" and rec.sources[name] or nil
			if entry and type(entry.items) == "table" then
				if isMe and LIVE_SOURCES[name] then
					for id in pairs(entry.items) do
						liveCandidates[id] = true
					end
				elseif selected[name] then
					for id, n in pairs(entry.items) do
						if not filter or filter[id] then
							sums[id] = (sums[id] or 0) + n
						end
					end
				end
			end
		end
	end
	if liveMe and (selected.bags or selected.bank) then
		local ids = liveCandidates
		if filter then
			ids = filter
		elseif Agio.InventoryCapture and type(Agio.InventoryCapture.AddLiveItemIDs) == "function" then
			Agio.InventoryCapture.AddLiveItemIDs(ids, selected.bags == true, selected.bank == true)
		end
		for id in pairs(ids) do
			local bags, bank = LiveBagsBank(id)
			local n = 0
			if selected.bags and bags then
				n = n + bags
			end
			if selected.bank and bank then
				n = n + bank
			end
			if n > 0 then
				sums[id] = (sums[id] or 0) + n
			end
		end
	end
	for id, n in pairs(sums) do
		if n > 0 then
			totals["i:" .. tostring(id)] = n
		end
	end
	return totals
end

--- One row per character and source for one item: { charKey, source, count, ts, ageSec, complete, stale, enabled }.
---@param itemKey string
---@param opts table|nil  scope, charKey, sources
---@return table[] rows
function Inventory.GetBreakdown(itemKey, opts)
	local id = ItemId(itemKey)
	local o = type(opts) == "table" and opts or {}
	local scope, charKey = ResolveScope(o)
	if not id or not scope then
		return {}
	end
	return BuildRows(id, scope, charKey, Selected(o))
end

--- Validation of the captured bags and bank against the client (the count_mismatch log of the capture). Compares the
--- snapshot bags + bank of one character with the client's count of each item in a sample: the lowest item IDs held by
--- either snapshot, at most sampleSize of them. Reads the client only for the sample.
---@param charKey string
---@param sampleSize integer
---@param maxExamples integer  how many mismatching item IDs to return
---@return integer checked, integer mismatches, number[] examples  (checked excludes items the client gave no count for)
function Inventory.CompareBagsBank(charKey, sampleSize, maxExamples)
	local rec = Store().chars[charKey]
	if type(rec) ~= "table" or type(rec.sources) ~= "table" then
		return 0, 0, {}
	end
	local held = {}
	for _, name in ipairs({ "bags", "bank" }) do
		local entry = rec.sources[name]
		if entry and type(entry.items) == "table" then
			for id in pairs(entry.items) do
				held[id] = true
			end
		end
	end
	local ids = {}
	for id in pairs(held) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	local checked, mismatches, examples = 0, 0, {}
	for i = 1, math.min(#ids, sampleSize) do
		local id = ids[i]
		local client = ClientTotal(id)
		if client ~= nil then
			checked = checked + 1
			local stored = 0
			for _, name in ipairs({ "bags", "bank" }) do
				local entry = rec.sources[name]
				stored = stored + ((entry and entry.items and entry.items[id]) or 0)
			end
			if stored ~= client then
				mismatches = mismatches + 1
				if #examples < maxExamples then
					examples[#examples + 1] = id
				end
			end
		end
	end
	return checked, mismatches, examples
end

--- Registry characters that have an inventory snapshot, with the captured source names.
---@return table[] { charKey, name, realm, ts, sources }
function Inventory.GetCharacters()
	local registry = {}
	if Agio.Characters and type(Agio.Characters.GetAll) == "function" then
		for _, rec in ipairs(Agio.Characters.GetAll()) do
			registry[rec.key] = rec
		end
	end
	local out = {}
	for key, rec in pairs(Store().chars) do
		local sources = {}
		for _, name in ipairs(CAPTURED) do
			if type(rec.sources) == "table" and rec.sources[name] then
				sources[#sources + 1] = name
			end
		end
		local reg = registry[key]
		out[#out + 1] = {
			charKey = key,
			name = reg and reg.name or nil,
			realm = reg and reg.realm or nil,
			ts = tonumber(rec.ts) or 0,
			sources = sources,
		}
	end
	table.sort(out, function(a, b)
		return a.charKey < b.charKey
	end)
	return out
end

--- Calls fn({ charKey, source }) whenever a stored value changes (INVENTORY_CHANGED).
---@param fn fun(payload: table)
function Inventory.Subscribe(fn)
	if Agio.Events and Agio.Events.On then
		Agio.Events.On(EVENT_INVENTORY, fn)
	end
end

-- ---------------------------------------------------------------------------
-- Writes (the capture module, the forget hook and the maintenance at login)
-- ---------------------------------------------------------------------------

local function SameItems(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	local na, nb = 0, 0
	for id, n in pairs(a) do
		na = na + 1
		if b[id] ~= n then
			return false
		end
	end
	for _ in pairs(b) do
		nb = nb + 1
	end
	return na == nb
end

local function CountKeys(t)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
	end
	return n
end

--- Stores one captured source of a character. Emits INVENTORY_CHANGED only when the items or the complete flag change;
--- a refresh with the same content only moves the timestamps. Called by the capture module.
---@param charKey string
---@param source string  bags | bank | mail | auction
---@param items table<number, number>  itemID -> units (never zero)
---@param complete boolean
---@param guid string|nil
---@return boolean changed
function Inventory.WriteSource(charKey, source, items, complete, guid)
	if type(charKey) ~= "string" or not SOURCE_ORDER[source] then
		return false
	end
	local store = Store()
	local rec = store.chars[charKey]
	if type(rec) ~= "table" then
		rec = { sources = {} }
		store.chars[charKey] = rec
	end
	if type(rec.sources) ~= "table" then
		rec.sources = {}
	end
	if guid then
		rec.guid = guid
	end
	local now = NowSec()
	local prev = rec.sources[source]
	local isComplete = complete == true
	local changed = prev == nil or prev.complete ~= isComplete or not SameItems(prev.items, items)
	rec.sources[source] = { ts = now, complete = isComplete, items = items }
	rec.ts = now
	if changed then
		Agio.Log("debug", "inventory", "changed", "Inventory source changed", { source = source, items = CountKeys(items) })
		-- The item data of what the player holds is asked for (throttled, once per id): name lookups keep working for it.
		if Agio.ItemCatalog and type(Agio.ItemCatalog.Seed) == "function" then
			for itemID in pairs(items) do
				Agio.ItemCatalog.Seed(itemID)
			end
		end
		Emit({ charKey = charKey, source = source })
	end
	return changed
end

--- Removes the snapshot of a character (the Characters.Forget hook).
---@param charKey string
---@return boolean removed
function Inventory.ForgetCharacter(charKey)
	local store = Store()
	if type(charKey) ~= "string" or type(store.chars[charKey]) ~= "table" then
		return false
	end
	store.chars[charKey] = nil
	Agio.Log("info", "inventory", "forget", "Inventory snapshot removed", { removed = 1 })
	Emit({ charKey = charKey, source = "forget" })
	return true
end

--- Drops sources older than PRUNE_SEC and the characters left without any source.
---@return integer sources, integer chars
function Inventory.Prune()
	local store = Store()
	local now = NowSec()
	local sources, chars = 0, 0
	for key, rec in pairs(store.chars) do
		if type(rec.sources) ~= "table" then
			rec.sources = {}
		end
		for name, entry in pairs(rec.sources) do
			if not SOURCE_ORDER[name] then
				-- A source name this version does not support (a retired one) is dropped, as it is never read.
				Agio.Log("debug", LOG, "pruned", "Inventory source no longer supported, dropped", { source = name })
				rec.sources[name] = nil
				sources = sources + 1
			elseif type(entry) ~= "table" or now - (tonumber(entry.ts) or 0) > PRUNE_SEC then
				rec.sources[name] = nil
				sources = sources + 1
			end
		end
		if next(rec.sources) == nil then
			store.chars[key] = nil
			chars = chars + 1
		end
	end
	return sources, chars
end

--- Moves a snapshot to the registry key of its character when the registry moved the record (same guid). When the
--- target key already has a snapshot, each source keeps the newer one.
---@return integer moved
function Inventory.Rekey()
	if not Agio.Characters or type(Agio.Characters.GetAll) ~= "function" then
		return 0
	end
	local store = Store()
	local keyByGuid = {}
	for _, rec in ipairs(Agio.Characters.GetAll()) do
		if rec.guid then
			keyByGuid[rec.guid] = rec.key
		end
	end
	local keys = {}
	for key in pairs(store.chars) do
		keys[#keys + 1] = key
	end
	local moved = 0
	for _, key in ipairs(keys) do
		local rec = store.chars[key]
		local target = rec.guid and keyByGuid[rec.guid] or nil
		if target and target ~= key then
			local dest = store.chars[target]
			if type(dest) ~= "table" then
				store.chars[target] = rec
			else
				dest.sources = type(dest.sources) == "table" and dest.sources or {}
				for name, entry in pairs(type(rec.sources) == "table" and rec.sources or {}) do
					local mine = dest.sources[name]
					if not mine or (tonumber(entry.ts) or 0) > (tonumber(mine.ts) or 0) then
						dest.sources[name] = entry
					end
				end
				dest.guid = rec.guid
				dest.ts = math.max(tonumber(dest.ts) or 0, tonumber(rec.ts) or 0)
			end
			store.chars[key] = nil
			moved = moved + 1
		end
	end
	return moved
end

-- Maintenance at login: prune first, then follow the registry keys. The registry registers the current character on
-- PLAYER_LOGIN before this listener runs (Characters.lua loads first).
local function Maintain()
	local sources, chars = Inventory.Prune()
	local rekeyed = Inventory.Rekey()
	Agio.Log("info", "inventory", "pruned", "Inventory maintenance at login", {
		sources = sources, chars = chars, rekeyed = rekeyed,
	})
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", function()
		Agio.SafeCall("inventory", "login.maintain", Maintain)
	end)
end

-- The preference changed: the consumers refresh from this event (the count itself is read live).
if Agio.Events and Agio.Events.On then
	Agio.Events.On(EVENT_CONFIG, function(key)
		if key == "inventorySources" then
			Agio.Log("debug", "inventory", "changed", "Inventory sources preference changed", { source = "config" })
			Emit({ source = "config" })
		end
	end)
end

return Inventory
