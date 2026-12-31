local Agio = _G.Agio or {}
_G.Agio = Agio

-- Disenchant learning (Agio.DisenchantLearning): records the yields of the player's own disenchants into
-- AgioDisenchantDB (account-wide, its own SavedVariables file). Spec: docs/spec/08-PROFESSIONS-HUB.md.
--
-- Detection uses numbers only: spell id 13262 (never a localized name), the item id from the locked bag slot's link, and
-- the material ids and quantities of the loot window or of the bag count deltas. A cast is one pending record:
--   SENT/START (spell 13262) -> SUCCEEDED -> ITEM_LOCK_CHANGED (the item locked; the item is bound here, it must be
--   eligible) -> LOOT_READY (within 10 s of the start: every slot a material, quantities 1-10000), or the bag fallback
--   (3 s after SUCCEEDED, count deltas) -> recorded. The in-game probe (2026-11-27) gives this order in one frame:
--   SUCCEEDED, the lock, then LOOT_READY; a second LOOT_READY and LOOT_CLOSED follow, and they find no pending cast.
--   A cast that is interrupted, fails or does not succeed within 10 s is closed.
-- Every read of the client is in the Client table below: a probe result changes that table only.
-- Samples are keyed by "<build>:<classID>:<quality>:<band>" (Core/Disenchant.lua Key). A game update starts new groups.
-- Timings follow the public technique of ShardHappens and Disenchantry (docs/research/item-data/addons-disenchant.md
-- section 6); they are checked in game (task 0 of the change).

local DisenchantLearning = {}
Agio.DisenchantLearning = DisenchantLearning

local LOG = "disenchant"
local SCHEMA = 1
local SPELL_DISENCHANT = 13262 -- Disenchant, by id (the same on every locale)
local LOOT_WINDOW_SEC = 10     -- a loot window is accepted only this long after the cast started
local BAG_FALLBACK_SEC = 3     -- the bag count deltas are read this long after the cast succeeded
local CAST_EXPIRE_SEC = 10     -- a cast that has not succeeded this long after its start is closed
local QTY_MIN, QTY_MAX = 1, 10000
local RECENT_GUIDS = 64        -- the cast GUIDs of recorded casts, so a repeated GUID is refused
local MEASURED_AT = 20

local EVENTS = (Agio.Contracts and Agio.Contracts.EVENTS) or {}
local EVENT_RECORDED = EVENTS.DISENCHANT_RECORDED or "DISENCHANT_RECORDED"
local EVENT_CLEARED = EVENTS.DISENCHANT_CLEARED or "DISENCHANT_CLEARED"

-- The pending cast: { guid, startAt, snapshot, succeeded, recorded, itemId, key, classID, quality, band }.
local pending = nil
local recentGuids = {}
local materialSet = nil

local function Log(level, evt, msg, data, duration)
	Agio.Log(level, LOG, evt, msg, data, duration)
end

local function Now()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function UnixNow()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

local function After(seconds, fn)
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(seconds, fn)
	end
end

local function ClientBuild()
	return Agio.ItemCatalog and Agio.ItemCatalog.ClientBuild and Agio.ItemCatalog.ClientBuild() or nil
end

-- Client adapter: every read of the client made by this module is here. Assumptions marked "probe" were checked in game
-- on 2026-11-27 (two real disenchants); "assumed" ones are not verified yet (task 0 of the change).
local Client = {}

-- ITEM_LOCK_CHANGED(bag, slot): the item id of a locked slot, nil when the slot is not locked or holds no item.
-- probe: the event fires with the item locked (isLocked true, hyperlink, itemID) around SUCCEEDED; unlock at LOOT_CLOSED.
function Client.LockedItemId(bag, slot)
	local api = _G.C_Container
	local info = api and type(api.GetContainerItemInfo) == "function" and api.GetContainerItemInfo(bag, slot)
	if type(info) ~= "table" or not info.isLocked or type(info.hyperlink) ~= "string" then
		return nil
	end
	return tonumber(info.hyperlink:match("item:(%d+)"))
end

-- LOOT_READY: the slots of the open loot window as { { itemId, quantity }, ... }. itemId is nil for a slot without an
-- item link. probe: GetNumLootItems() = 1 for a disenchant, GetLootSlotLink(slot) is the item link, and the third return
-- of GetLootSlotInfo(slot) is the quantity (2 for Lesser Magic Essence).
function Client.LootSlots()
	local n = type(_G.GetNumLootItems) == "function" and _G.GetNumLootItems() or 0
	local slots = {}
	if type(n) ~= "number" then
		return slots
	end
	for slot = 1, n do
		local link = _G.GetLootSlotLink(slot)
		local _, _, quantity = _G.GetLootSlotInfo(slot)
		slots[#slots + 1] = {
			itemId = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil,
			quantity = quantity,
		}
	end
	return slots
end

-- The number of an item in the character's bags, read through the inventory core (Agio.Inventory, live bags only).
function Client.ItemCount(itemId)
	local inventory = Agio.Inventory
	if not inventory or type(inventory.GetCount) ~= "function" then
		return 0
	end
	return inventory.GetCount("i:" .. tostring(itemId), { scope = "character", sources = { "bags" } }) or 0
end

-- The learning runs only on the reference build line (proposal decision 3): other builds open no cast.
local function Gated()
	local build = ClientBuild()
	local gate = Agio.DisenchantYields and Agio.DisenchantYields.build or ""
	return type(build) == "string" and build:sub(1, #gate) == gate
end

local function IsMaterial(id)
	if not materialSet then
		materialSet = {}
		local list = Agio.DisenchantYields and Agio.DisenchantYields.materials or {}
		for i = 1, #list do
			materialSet[list[i]] = true
		end
	end
	return materialSet[id] == true
end

---@return table the saved table, created on first use
local function Db()
	if type(_G.AgioDisenchantDB) ~= "table" then
		_G.AgioDisenchantDB = {}
	end
	local db = _G.AgioDisenchantDB
	db.schema = db.schema or SCHEMA
	if type(db.samples) ~= "table" then
		db.samples = {}
	end
	return db
end

local function RememberGuid(guid)
	recentGuids[#recentGuids + 1] = guid
	if #recentGuids > RECENT_GUIDS then
		table.remove(recentGuids, 1)
	end
end

local function KnownGuid(guid)
	for i = 1, #recentGuids do
		if recentGuids[i] == guid then
			return true
		end
	end
	return false
end

local function CloseCast(reason)
	local p = pending
	if not p then
		return
	end
	pending = nil
	Log("debug", "disenchant.cast.closed", "Disenchant cast closed", { reason = reason, itemID = p.itemId },
		Now() - p.startAt)
end

local function Refuse(reason, itemId)
	Log("debug", "disenchant.sample.refused", "Disenchant sample refused", { reason = reason, itemID = itemId })
end

-- Records one disenchant of the pending cast: quantities = { [materialId] = quantity of this disenchant }.
local function Record(p, quantities, source)
	local db = Db()
	local group = db.samples[p.key]
	if not group then
		group = { count = 0, total = {}, seen = {}, min = {}, max = {} }
		db.samples[p.key] = group
	end
	group.count = group.count + 1
	local materials = 0
	for materialId, qty in pairs(quantities) do
		group.total[materialId] = (group.total[materialId] or 0) + qty
		group.seen[materialId] = (group.seen[materialId] or 0) + 1
		group.min[materialId] = group.min[materialId] and math.min(group.min[materialId], qty) or qty
		group.max[materialId] = group.max[materialId] and math.max(group.max[materialId], qty) or qty
		materials = materials + 1
	end
	db.updatedAt = UnixNow()
	p.recorded = true
	RememberGuid(p.guid)
	Log("info", "disenchant.recorded", "Disenchant sample recorded",
		{ key = p.key, source = source, materials = materials }, Now() - p.startAt)
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(EVENT_RECORDED, p.key, quantities, p.itemId)
	end
end

-- Reads the loot window: every slot must be a material with a quantity 1-10000. Returns quantities, or nil, reason, itemId.
local function ReadLoot()
	local slots = Client.LootSlots()
	if #slots < 1 then
		return nil, "empty", nil
	end
	local quantities = {}
	for i = 1, #slots do
		local id, qty = slots[i].itemId, slots[i].quantity
		if not id or not IsMaterial(id) then
			return nil, "non_material_slot", id
		end
		if type(qty) ~= "number" or qty ~= math.floor(qty) or qty < QTY_MIN or qty > QTY_MAX then
			return nil, "bad_quantity", id
		end
		quantities[id] = (quantities[id] or 0) + qty
	end
	return quantities
end

local function OnLootReady()
	local p = pending
	if not p or not p.succeeded or not p.key then
		return
	end
	if p.recorded then
		Refuse("duplicate")
		return
	end
	if Now() - p.startAt > LOOT_WINDOW_SEC then
		return
	end
	local quantities, reason, itemId = ReadLoot()
	if not quantities then
		Log("warn", "disenchant.loot.rejected", "Disenchant loot window rejected",
			{ reason = reason, itemID = itemId })
		return
	end
	Record(p, quantities, "loot")
	CloseCast("done")
end

-- The bag fallback: the count of each material now minus its count at the cast start.
local function RecordFromBags(p)
	local quantities = {}
	local any = false
	for materialId, before in pairs(p.snapshot) do
		local delta = Client.ItemCount(materialId) - before
		if delta < 0 then
			Refuse("negative_delta", materialId)
			return
		end
		if delta > QTY_MAX then
			Refuse("bad_quantity", materialId)
			return
		end
		if delta > 0 then
			quantities[materialId] = delta
			any = true
		end
	end
	if not any then
		Refuse("no_delta")
		return
	end
	Record(p, quantities, "bags")
end

-- The cast is over: the bag fallback runs when no loot window was accepted, then the cast closes.
local function FinishCast()
	local p = pending
	if not p then
		return
	end
	if p.succeeded and not p.recorded and p.key then
		RecordFromBags(p)
	end
	CloseCast("done")
end

local function OpenCast(guid, startAt)
	if pending and pending.guid == guid then
		return
	end
	if not Gated() then
		Refuse("build")
		return
	end
	if KnownGuid(guid) then
		Refuse("duplicate")
		return
	end
	if pending then
		if pending.succeeded then
			FinishCast()
		else
			CloseCast("replaced")
		end
	end
	local snapshot = {}
	local materials = Agio.DisenchantYields and Agio.DisenchantYields.materials or {}
	for i = 1, #materials do
		snapshot[materials[i]] = Client.ItemCount(materials[i])
	end
	local p = { guid = guid, startAt = startAt, snapshot = snapshot, succeeded = false, recorded = false }
	pending = p
	Log("debug", "disenchant.cast.start", "Disenchant cast started", nil)
	After(CAST_EXPIRE_SEC, function()
		if pending == p and not p.succeeded then
			CloseCast("expired")
		end
	end)
end

-- The item being disenchanted is the locked bag slot. It is bound once: its class, quality and item level fix the group.
local function OnItemLocked(bag, slot)
	local p = pending
	if not p or p.itemId or type(bag) ~= "number" or type(slot) ~= "number" then
		return
	end
	local itemId = Client.LockedItemId(bag, slot)
	if not itemId then
		return
	end
	local ok, _, rec = Agio.ItemCatalog.IsDisenchantable(itemId)
	if not ok then
		Refuse("ineligible", itemId)
		return
	end
	local band = Agio.Disenchant.Band(rec.itemLevel, rec.quality)
	if not band then
		Refuse("no_band", itemId)
		return
	end
	p.itemId = itemId
	p.classID, p.quality, p.band = rec.classID, rec.quality, band
	p.key = Agio.Disenchant.Key(ClientBuild(), rec.classID, rec.quality, band)
	Log("debug", "disenchant.item.bound", "Disenchant item bound",
		{ itemID = itemId, classID = rec.classID, quality = rec.quality, band = band })
end

local function OnSucceeded(castGUID)
	local p = pending
	if not p or p.guid ~= castGUID or p.succeeded then
		return
	end
	p.succeeded = true
	After(BAG_FALLBACK_SEC, function()
		if pending == p then
			FinishCast()
		end
	end)
end

local function OnCastEnded(castGUID, reason)
	local p = pending
	if not p or p.guid ~= castGUID or p.succeeded then
		return
	end
	CloseCast(reason)
end

-- The event handlers by client event name. Each takes the client's own arguments (after the event name).
local handlers = {
	UNIT_SPELLCAST_SENT = function(unit, _, castGUID, spellID)
		if unit == "player" and spellID == SPELL_DISENCHANT then
			OpenCast(castGUID, Now())
		end
	end,
	UNIT_SPELLCAST_START = function(unit, castGUID, spellID)
		if unit == "player" and spellID == SPELL_DISENCHANT then
			OpenCast(castGUID, Now())
		end
	end,
	ITEM_LOCK_CHANGED = function(bag, slot)
		OnItemLocked(bag, slot)
	end,
	UNIT_SPELLCAST_SUCCEEDED = function(unit, castGUID)
		if unit == "player" then
			OnSucceeded(castGUID)
		end
	end,
	UNIT_SPELLCAST_INTERRUPTED = function(unit, castGUID)
		if unit == "player" then
			OnCastEnded(castGUID, "interrupted")
		end
	end,
	UNIT_SPELLCAST_FAILED = function(unit, castGUID)
		if unit == "player" then
			OnCastEnded(castGUID, "failed")
		end
	end,
	LOOT_READY = function()
		OnLootReady()
	end,
}

--- Runs the handler of one client event. The client listeners call it, and so do the tests (with the client's arguments).
---@param eventName string
function DisenchantLearning.DispatchEvent(eventName, ...)
	local fn = handlers[eventName]
	if fn then
		Agio.SafeCall(LOG, "event." .. eventName, fn, ...)
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	for eventName in pairs(handlers) do
		Agio.Events.RegisterWoWEvent(eventName, function(_, ...)
			DisenchantLearning.DispatchEvent(eventName, ...)
		end)
	end
end

--- The stored group of a key ("<build>:<classID>:<quality>:<band>"), or nil.
---@param key string
---@return table|nil group { count, total = {}, seen = {}, min = {}, max = {} } keyed by material id
function DisenchantLearning.GetGroup(key)
	return Db().samples[key]
end

--- Counts for the Datos block. measuredGroups: groups of the current build with 20 or more disenchants. groups and
--- disenchants: every stored group and disenchant, of every build.
---@return table { measuredGroups, groups, disenchants }
function DisenchantLearning.Summary()
	local samples = Db().samples
	local prefix = (ClientBuild() or "") .. ":"
	local out = { measuredGroups = 0, groups = 0, disenchants = 0 }
	for key, group in pairs(samples) do
		local count = group.count or 0
		out.groups = out.groups + 1
		out.disenchants = out.disenchants + count
		if key:sub(1, #prefix) == prefix and count >= MEASURED_AT then
			out.measuredGroups = out.measuredGroups + 1
		end
	end
	return out
end

--- The Borrar action (proposal decision 14): empties the samples of every build. It does not touch the reference table,
--- AgioItemDB or a cast in progress (a cast that completes afterwards records normally).
---@return table removed { groups, disenchants }
function DisenchantLearning.Clear()
	local summary = DisenchantLearning.Summary()
	local removed = { groups = summary.groups, disenchants = summary.disenchants }
	local db = Db()
	db.samples = {}
	db.updatedAt = UnixNow()
	Log("info", "disenchant.clear", "Disenchant data cleared", { groups = removed.groups, disenchants = removed.disenchants })
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(EVENT_CLEARED, removed)
	end
	return removed
end

--- Test hook: forgets the pending cast and the recent GUIDs. It does not touch the saved table (the tests set it).
function DisenchantLearning.ResetForTests()
	pending = nil
	recentGuids = {}
end

return DisenchantLearning
