local Agio = _G.Agio or {}
_G.Agio = Agio

-- Farm session (Agio.FarmSession, module Agio_Farm): records the player's own loot while a session runs and values it
-- on Agio prices only: Agio.PriceEngine (auction reference, NPC sell price) and Agio.Disenchant (disenchant value).
--
-- The loot itself is read only by this addon (Core/LootFeed.lua): every loot event arrives here as one record (LOOT_RECORDED),
-- items and money alike, and this module records the ones of the running session. No loot line is parsed here. Nothing of
-- the loot goes to the core accounting: farmed loot is shown by this module only.
--
-- The session survives /reload only. A session that ends (Reset) is archived once in the farm history (Agio.FarmHistory,
-- AgioFarmDB). A logout (PLAYER_LOGOUT, which also fires on /reload) saves a running or paused session as a snapshot in
-- AgioFarmDB.farmSession (state, running time, start, id, money, items, recent, character). It is not archived there.
-- The first PLAYER_ENTERING_WORLD of the next client run reads the snapshot and removes it: for the same character it is
-- restored (after a /reload, or after logging out and back in), its clock counting the running time up to the save only;
-- a snapshot of another character is archived once in the farm history and the session starts idle, or runs by itself when
-- the preference farmAutoStart is on. Death and zone changes never reset the live session.
-- A malformed snapshot is dropped with a warning. Its clock counts the running time only: Pause and Resume stop and start it.
--
-- Name, icon and quality come from the core (Agio.ItemInfo). A part the client has not cached yet is requested once and
-- the snapshot fills it in when the core announces ITEM_INFO_LOADED. Money stays in copper here; Agio.Money formats it
-- at display time.

local Enums = Agio.Enums
local State = Enums.FarmState
local ValueMode = Enums.FarmValueMode
local Source = Enums.FarmSource
local EVENTS = Agio.Contracts.EVENTS

local FarmSession = {}
Agio.FarmSession = FarmSession

local LOG = "farm"
-- The shape of the logout snapshot (AgioFarmDB.farmSession). A snapshot of another shape is dropped.
local SNAPSHOT_SCHEMA = 1
local EVENT_CHANGED = EVENTS.FARM_SESSION_CHANGED
local EVENT_CONFIG = EVENTS.CONFIG_CHANGED
local EVENT_ITEM_INFO = EVENTS.ITEM_INFO_LOADED
-- At most four change events per second while loot arrives in bursts.
local THROTTLE_SEC = 0.25
-- The per-hour figure needs a minute of running time.
local MIN_RATE_SEC = 60
-- The widget lists the last looted entries only (newest first); the full per-item totals stay in the session.
local RECENT_MAX = 10

Agio.Strings.Register("farm", {
	usage = { es = "Uso: /agio farm [start|pause|reset]", en = "Usage: /agio farm [start|pause|reset]" },
	-- The title of the farming page in the configuration window and of the widget.
	title = { es = "Farm", en = "Farming" },
	started = { es = "Sesión de Farm iniciada.", en = "Farm session started." },
	resumed = { es = "Sesión de Farm reanudada.", en = "Farm session resumed." },
	already_running = { es = "La sesión de Farm ya está en marcha.", en = "The farm session is already running." },
	already_paused = { es = "La sesión de Farm ya está en pausa.", en = "The farm session is already paused." },
	not_running = { es = "No hay una sesión de Farm en marcha.", en = "No farm session is running." },
	paused = { es = "Sesión de Farm en pausa.", en = "Farm session paused." },
	reset = { es = "Sesión de Farm reiniciada.", en = "Farm session reset." },
})

-- ---------------------------------------------------------------------------
-- Clock
-- ---------------------------------------------------------------------------

---@return number epoch seconds (the clock of the session and of its loot lines)
local function Epoch()
	return _G.time and _G.time() or 0
end

---@return number monotonic seconds of this client session (throttle and timing logs only)
local function Mono()
	return _G.GetTime and _G.GetTime() or 0
end

-- ---------------------------------------------------------------------------
-- The session of this client run (in memory; a logout keeps a snapshot of it in AgioFarmDB, see Snapshot below)
-- ---------------------------------------------------------------------------

---@return table a fresh idle session
local function NewModel()
	return { state = State.IDLE, accumulated = 0, money = 0, items = {}, recent = {} }
end

-- The session of this client run. A new client run starts from idle, unless the snapshot of a /reload restores it.
local session = NewModel()
-- True once the first PLAYER_ENTERING_WORLD of this client run has been handled (see OnEnteringWorld).
local entered = false

-- A new session id: the start time, with a counter for two sessions started in the same second.
local idCounter = 0
local function NewSessionId(now)
	idCounter = idCounter + 1
	return "farm-" .. tostring(math.floor(now or 0)) .. "-" .. tostring(idCounter)
end

---@return table the session of this client run
local function Model()
	return session
end

---@return { mode: string, greyAtVendor: boolean } the current preferences, repaired when unknown
local function Prefs()
	local mode = Agio.Config.Get("farmValueMode")
	if mode ~= ValueMode.BEST and mode ~= ValueMode.AUCTION and mode ~= ValueMode.VENDOR then
		mode = ValueMode.BEST
	end
	return {
		mode = mode,
		-- On by default: only an explicit false turns it off.
		greyAtVendor = Agio.Config.Get("farmGreyAtVendor") ~= false,
	}
end

-- Moves the clock of a running session up to `upTo` (never backwards) and stops the run there.
local function Accumulate(m, upTo)
	if m.runStart then
		m.accumulated = m.accumulated + math.max(0, upTo - m.runStart)
	end
	m.runStart = nil
end

---@param m table a session
---@param now number epoch seconds the running time is counted up to
---@return number seconds of running time up to `now` (the accumulated time, plus the open run when it runs)
local function ElapsedAt(m, now)
	local elapsed = m.accumulated
	if m.state == State.RUNNING and m.runStart then
		elapsed = elapsed + math.max(0, now - m.runStart)
	end
	return elapsed
end

-- ---------------------------------------------------------------------------
-- Valuation: prices only through the core (Agio.PriceEngine, Agio.Disenchant)
-- ---------------------------------------------------------------------------

---@param v any
---@return number|nil copper whole and positive
local function Copper(v)
	local n = tonumber(v)
	if n and n > 0 then
		return math.floor(n)
	end
	return nil
end

local function AuctionValue(itemKey)
	local PE = Agio.PriceEngine
	if not (PE and PE.GetReference) then
		return nil
	end
	return Copper((PE.GetReference(itemKey)))
end

local function VendorValue(itemKey)
	local PE = Agio.PriceEngine
	if not (PE and PE.GetVendorInfo) then
		return nil
	end
	return Copper(PE.GetVendorInfo(itemKey).sell)
end

local function DisenchantValue(itemKey)
	local D = Agio.Disenchant
	local id = Agio.ItemKey.ToID(itemKey)
	if not (D and D.Describe and id) then
		return nil
	end
	local result = D.Describe(id)
	return Copper(result and result.value)
end

--- The unit value of an item in the given mode. `best` takes the highest of auction, disenchant and vendor; a tie keeps
--- the earlier one in that order. Returns 0 and nil source when the item has no price in that mode.
---@param itemKey string
---@param mode string
---@return number copper
---@return string|nil source
local function ValueOf(itemKey, mode)
	if mode == ValueMode.AUCTION then
		local v = AuctionValue(itemKey)
		return v or 0, v and Source.AUCTION or nil
	end
	if mode == ValueMode.VENDOR then
		local v = VendorValue(itemKey)
		return v or 0, v and Source.VENDOR or nil
	end
	local best, source = 0, nil
	local candidates = {
		{ AuctionValue(itemKey), Source.AUCTION },
		{ DisenchantValue(itemKey), Source.DISENCHANT },
		{ VendorValue(itemKey), Source.VENDOR },
	}
	for i = 1, #candidates do
		local v = candidates[i][1]
		if v and v > best then
			best, source = v, candidates[i][2]
		end
	end
	return best, source
end

-- The quality of a grey (poor) item, as the core reports it (Agio.ItemInfo.Quality).
local QUALITY_POOR = 0

---@param itemKey string
---@return boolean true when the core reports the item as grey (poor quality); false while its quality is not cached yet
local function IsGrey(itemKey)
	local info = Agio.ItemInfo
	return info ~= nil and info.Quality ~= nil and info.Quality(itemKey) == QUALITY_POOR
end

--- The mode an item is valued in: a grey item is valued at the NPC vendor price whatever the value mode, when the
--- preference farmGreyAtVendor is on (grey items do not sell at the auction); every other item follows the value mode.
---@param itemKey string
---@param prefs table the current preferences (see Prefs)
---@return string mode
local function ModeFor(itemKey, prefs)
	if prefs.greyAtVendor and IsGrey(itemKey) then
		return ValueMode.VENDOR
	end
	return prefs.mode
end

--- The unit value of an item in the farm's valuation (farmValueMode, and farmGreyAtVendor for grey items): the value this
--- session records for it. The loot alert (Core/LootAlert.lua) reads it too, so the farm has one valuation for its items and
--- for its alerts.
---@param itemKey string
---@return number copper 0 when the item has no price in that mode
function FarmSession.UnitValue(itemKey)
	local value = ValueOf(itemKey, ModeFor(itemKey, Prefs()))
	return value
end

---@param entry table stored item
---@param itemKey string
---@param prefs table
---@return number unitValue
local function Price(entry, itemKey, prefs)
	local value, source = ValueOf(itemKey, ModeFor(itemKey, prefs))
	entry.unitValue = value
	entry.source = source
	return value
end

-- ---------------------------------------------------------------------------
-- Item data: name, icon and quality through the core (Agio.ItemInfo) only
-- ---------------------------------------------------------------------------

--- Fills the missing name, icon and quality of a stored item from the core. A part the client has not cached yet is
--- requested (the core asks once per item) and arrives later as ITEM_INFO_LOADED.
---@return boolean complete true when name, icon and quality are all known
local function Describe(entry, itemKey)
	local info = Agio.ItemInfo
	if not info then
		return false
	end
	if not entry.name then
		entry.name = info.Name(itemKey)
	end
	if not entry.icon then
		entry.icon = info.InstantIcon(itemKey)
	end
	if entry.quality == nil then
		entry.quality = info.Quality(itemKey)
	end
	if entry.name and entry.icon and entry.quality ~= nil then
		return true
	end
	local id = Agio.ItemKey.ToID(itemKey)
	if id then
		info.Request(id)
	end
	return false
end

-- ---------------------------------------------------------------------------
-- Change events (throttled)
-- ---------------------------------------------------------------------------

local lastEmitAt = nil
local flushPending = false

local function EmitNow()
	lastEmitAt = Mono()
	Agio.Events.Emit(EVENT_CHANGED, FarmSession.GetSnapshot())
end

-- Announces the change: at once when the last emission is old enough, otherwise once at the end of the throttle window,
-- carrying the latest snapshot.
local function MarkChanged()
	local now = Mono()
	if lastEmitAt == nil or now - lastEmitAt >= THROTTLE_SEC then
		EmitNow()
		return
	end
	if flushPending then
		return
	end
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		flushPending = true
		timer.After(THROTTLE_SEC - (now - lastEmitAt), function()
			flushPending = false
			EmitNow()
		end)
	end
end

-- ---------------------------------------------------------------------------
-- Recording
-- ---------------------------------------------------------------------------

-- Why the session does not record loot now, or nil when it records: the session is paused ("paused") or not started ("idle").
-- The one gate of the recording, read by Active and by the loot alert. (The farming module is the Agio_Farm addon itself:
-- when it is not loaded no code of this module runs.)
---@return string|nil reason "paused" | "idle", or nil when the loot is recorded
local function RecordingReason()
	local state = Model().state
	if state == State.RUNNING then
		return nil
	end
	return state == State.PAUSED and "paused" or "idle"
end

local function Active()
	return RecordingReason() == nil
end

--- True while the loot the core announces is recorded into the session: the session runs.
---@return boolean recording
---@return string|nil reason "paused" | "idle" when it does not record
function FarmSession.RecordingState()
	local reason = RecordingReason()
	return reason == nil, reason
end

local function RecordMoney(copper, source)
	local m = Model()
	m.money = m.money + copper
	Agio.Log("debug", LOG, "farm.money.added", "Looted money added to the session", {
		copper = copper,
		source = source,
		total = m.money,
	})
	MarkChanged()
end

local function RecordItem(link, qty)
	local itemKey = Agio.ItemKey.Normalize(link)
	if not itemKey then
		Agio.Log("warn", LOG, "farm.unparsed", "Loot line has no readable item", { kind = "item" })
		return false
	end
	local m = Model()
	local prefs = Prefs()
	local entry = m.items[itemKey]
	if not entry then
		entry = {}
		m.items[itemKey] = entry
	end
	entry.link = link
	entry.qty = (tonumber(entry.qty) or 0) + qty
	local value = Price(entry, itemKey, prefs)
	Describe(entry, itemKey)
	m.recent[#m.recent + 1] = { itemKey = itemKey, qty = qty, at = Epoch() }
	while #m.recent > RECENT_MAX do
		table.remove(m.recent, 1)
	end
	if value == 0 then
		Agio.Log("warn", LOG, "farm.price.missing", "Looted item has no price in Agio", { itemKey = itemKey })
	end
	Agio.Log("debug", LOG, "farm.item.added", "Looted item added to the session", {
		itemKey = itemKey,
		qty = qty,
		sessionQty = entry.qty,
		unitValue = value,
		source = entry.source or "none",
	})
	MarkChanged()
	return true
end

-- The loot record of the core (LOOT_RECORDED): an item or money of the player, recorded while the session runs. A record
-- that arrives while the session is not running is logged with its reason, never recorded.
local function OnLootRecorded(record)
	if type(record) ~= "table" then
		return
	end
	if not Active() then
		Agio.Log("debug", LOG, "farm.loot.skipped", "Loot record not counted", {
			reason = "session_inactive",
			kind = record.kind,
			source = record.source,
		})
		return
	end
	if record.kind == "item" then
		RecordItem(record.link, record.qty)
	elseif record.kind == "money" then
		RecordMoney(record.copper, record.source)
	end
end

-- ---------------------------------------------------------------------------
-- Snapshot
-- ---------------------------------------------------------------------------

---@class TWLootSnapshot
---@field state string idle | running | paused
---@field elapsedSeconds integer running time only
---@field money integer copper looted as money
---@field itemsValue integer copper of the counted items
---@field total integer money + itemsValue (copper)
---@field goldPerHour integer copper per running hour (0 under a minute)
---@field itemCount integer units looted
---@field priciest table|nil { itemKey, value } the item with the highest unit value
---@field recent table[] the last looted entries, newest first (at most 10): { itemKey, icon, name, quality, qty, value, at }
---@field items table[] { itemKey, link, qty, unitValue, source, name, icon, quality }, by line value

--- The session as plain data: copper numbers, no formatted text (Agio.Money formats at display time). Pure read: it fills
--- the core-provided name, icon and quality of stored items when the core now has them.
---@param m table a session (the live one, or a saved snapshot of one)
---@param now number epoch seconds the running time is counted up to
---@return TWLootSnapshot
local function Summarize(m, now)
	local elapsed = ElapsedAt(m, now)
	local itemsValue, itemCount, priciest = 0, 0, nil
	local rows = {}
	for itemKey, entry in pairs(m.items) do
		Describe(entry, itemKey)
		local qty = tonumber(entry.qty) or 0
		local unit = tonumber(entry.unitValue) or 0
		itemCount = itemCount + qty
		itemsValue = itemsValue + unit * qty
		if unit > 0 and (not priciest or unit > priciest.value or (unit == priciest.value and itemKey < priciest.itemKey)) then
			priciest = { itemKey = itemKey, value = unit }
		end
		rows[#rows + 1] = {
			itemKey = itemKey,
			link = entry.link,
			qty = qty,
			unitValue = unit,
			source = entry.source,
			name = entry.name,
			icon = entry.icon,
			quality = entry.quality,
			lineValue = unit * qty,
		}
	end
	table.sort(rows, function(a, b)
		if a.lineValue ~= b.lineValue then
			return a.lineValue > b.lineValue
		end
		return a.itemKey < b.itemKey
	end)
	local items = {}
	for i = 1, #rows do
		local r = rows[i]
		items[i] = {
			itemKey = r.itemKey,
			link = r.link,
			qty = r.qty,
			unitValue = r.unitValue,
			source = r.source,
			name = r.name,
			icon = r.icon,
			quality = r.quality,
		}
	end
	-- The last looted entries, newest first: an entry whose item was removed since is left out.
	local recent = {}
	for i = #m.recent, 1, -1 do
		local r = m.recent[i]
		local entry = m.items[r.itemKey]
		if entry then
			recent[#recent + 1] = {
				itemKey = r.itemKey,
				icon = entry.icon,
				name = entry.name,
				quality = entry.quality,
				qty = r.qty,
				value = (tonumber(entry.unitValue) or 0) * r.qty,
				at = r.at,
			}
		end
	end
	local total = m.money + itemsValue
	local goldPerHour = 0
	if elapsed >= MIN_RATE_SEC then
		goldPerHour = math.floor(total * 3600 / elapsed)
	end
	return {
		state = m.state,
		elapsedSeconds = elapsed,
		money = m.money,
		itemsValue = itemsValue,
		total = total,
		goldPerHour = goldPerHour,
		itemCount = itemCount,
		priciest = priciest,
		recent = recent,
		items = items,
	}
end

---@return TWLootSnapshot the session of this client run
function FarmSession.GetSnapshot()
	return Summarize(Model(), Epoch())
end

local function Totals(snap)
	return {
		elapsedSeconds = snap.elapsedSeconds,
		money = snap.money,
		itemsValue = snap.itemsValue,
		total = snap.total,
		goldPerHour = snap.goldPerHour,
		itemCount = snap.itemCount,
	}
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

---@return string state idle | running | paused
function FarmSession.GetState()
	return Model().state
end

--- True when the client loot listeners are registered (the loot feed, from ready on).
---@return boolean
function FarmSession.IsListening()
	return Agio.LootFeed.IsAttached()
end

--- Starts a new session from idle. Refused when a session already exists.
---@param reason string|nil why it starts: "user" (the default, /agio farm start) or "auto" (the farmAutoStart preference)
---@return boolean ok
---@return string|nil reason "not_idle"
function FarmSession.Start(reason)
	local state = Model().state
	if state ~= State.IDLE then
		Agio.Log("info", LOG, "farm.start.refused", "Farm session not started: one already exists", {
			reason = "not_idle",
			state = state,
		})
		return false, "not_idle"
	end
	local now = Epoch()
	local m = NewModel()
	m.state = State.RUNNING
	m.id = NewSessionId(now)
	m.startedAt = now
	m.runStart = now
	session = m
	Agio.Log("info", LOG, "farm.started", "Farm session started", { reason = reason == "auto" and "auto" or "user" })
	MarkChanged()
	return true
end

-- The registry key of the logged-in character, for the archive (Agio.Characters: the core identity, never a local read).
local function CharacterKey()
	local C = Agio.Characters
	local key = C and C.GetCurrentKey and C.GetCurrentKey() or nil
	return type(key) == "string" and key or ""
end

-- Archives a running or paused session in the farm history: its totals, its duration and every item with its quantity and
-- copper value (the history groups them per item key). Only a session with value above 0 copper is archived (money plus the
-- value of its items): a session that only counted time or zero-value items is not saved. The session may be the live one or
-- a saved snapshot: its clock is counted up to `endedAt`, and it is filed under `character`.
---@param m table the session to archive
---@param reason string why the session ends: "reset" or "logout"
---@param endedAt number epoch seconds the session ended
---@param character string registry key of the character the session belongs to ("" when unknown)
---@return boolean archived
local function Archive(m, reason, endedAt, character)
	if m.state == State.IDLE then
		return false
	end
	local snap = Summarize(m, endedAt)
	if (tonumber(snap.total) or 0) <= 0 then
		return false
	end
	local all = {}
	for i = 1, #snap.items do
		local it = snap.items[i]
		all[#all + 1] = { itemKey = it.itemKey, qty = it.qty, value = it.unitValue * it.qty }
	end
	local record = Agio.FarmHistory.Append({
		startedAt = m.startedAt or (endedAt - snap.elapsedSeconds),
		endedAt = endedAt,
		durationSeconds = snap.elapsedSeconds,
		money = snap.money,
		itemsValue = snap.itemsValue,
		total = snap.total,
		itemCount = snap.itemCount,
		character = character,
		items = all,
	})
	Agio.Log("info", LOG, "farm.archived", "Farm session archived", { reason = reason, id = record and record.id or nil })
	return record ~= nil
end

--- Stops the clock and the recording. Totals are kept until Reset.
---@return boolean ok
---@return string|nil reason "not_running"
function FarmSession.Pause()
	local m = Model()
	if m.state ~= State.RUNNING then
		return false, "not_running"
	end
	Accumulate(m, Epoch())
	m.state = State.PAUSED
	local data = Totals(FarmSession.GetSnapshot())
	data.reason = "user"
	Agio.Log("info", LOG, "farm.paused", "Farm session paused", data)
	MarkChanged()
	return true
end

--- Continues a paused session. Refused when the session is not paused.
---@return boolean ok
---@return string|nil reason "not_paused"
function FarmSession.Resume()
	local m = Model()
	if m.state ~= State.PAUSED then
		return false, "not_paused"
	end
	m.state = State.RUNNING
	m.runStart = Epoch()
	local data = Totals(FarmSession.GetSnapshot())
	data.reason = "user"
	Agio.Log("info", LOG, "farm.resumed", "Farm session resumed", data)
	MarkChanged()
	return true
end

--- Ends the session: a session that ever counted anything is archived in the farm history (Agio.FarmHistory) first; then its
--- totals, items and clock are cleared. Allowed in any state.
---@return boolean ok
function FarmSession.Reset()
	local before = Totals(FarmSession.GetSnapshot())
	before.previousState = Model().state
	before.archived = Archive(Model(), "reset", Epoch(), CharacterKey())
	session = NewModel()
	Agio.Log("info", LOG, "farm.reset", "Farm session reset", before)
	MarkChanged()
	return true
end

--- Drops one item from the session totals (its units leave the item count and the value).
---@param itemKey string|number|table item key, id or link
---@return boolean removed
function FarmSession.Remove(itemKey)
	local key = Agio.ItemKey.Normalize(itemKey)
	local m = Model()
	if not key or not m.items[key] then
		return false
	end
	m.items[key] = nil
	Agio.Log("debug", LOG, "farm.item.removed", "Loot item removed from the session", { itemKey = key })
	MarkChanged()
	return true
end

---@param prefs table the current preferences (see Prefs)
---@return integer count of stored items valued
local function ValueAll(prefs)
	local m = Model()
	local count = 0
	for itemKey, entry in pairs(m.items) do
		Price(entry, itemKey, prefs)
		Describe(entry, itemKey)
		count = count + 1
	end
	return count
end

--- Values every stored item again with the current value mode (after a preference change).
---@return integer items
function FarmSession.Revalue()
	local t0 = Mono()
	local prefs = Prefs()
	local count = ValueAll(prefs)
	Agio.Log("info", LOG, "farm.revalued", "Loot items valued again", {
		items = count,
		mode = prefs.mode,
	}, Mono() - t0)
	MarkChanged()
	return count
end

--- Values again the stored items whose price moved (Agio.PriceFeed), and announces the session only when a value changed.
---@param keys string[]|nil  the changed items; nil values every item again
---@return integer changed
function FarmSession.RevalueItems(keys)
	if keys == nil then
		return FarmSession.Revalue()
	end
	local items, prefs = Model().items, Prefs()
	local changed = 0
	for i = 1, #keys do
		local entry = items[keys[i]]
		if entry then
			local before = entry.unitValue
			if Price(entry, keys[i], prefs) ~= before then
				changed = changed + 1
			end
		end
	end
	if changed > 0 then
		Agio.Log("debug", LOG, "farm.revalued.live", "Loot items valued again with a live price", { items = changed })
		MarkChanged()
	end
	return changed
end

-- ---------------------------------------------------------------------------
-- Events from the core
-- ---------------------------------------------------------------------------

-- The start by the preference farmAutoStart: a session starts from idle, exactly as the player's own start does (the same
-- Start, with the reason "auto" in its log). Nothing is started while the preference is off or while a session exists: a
-- session restored after a /reload is left as it is.
---@param trigger string "login" (the first entry into the world of this client run) or "config" (the preference was turned on)
---@return boolean started
local function AutoStart(trigger)
	if Agio.Config.Get("farmAutoStart") ~= true then
		Agio.Log("debug", LOG, "farm.autostart.skipped", "Farm session not started by the preference: it is off", { trigger = trigger })
		return false
	end
	local state = Model().state
	if state ~= State.IDLE then
		Agio.Log("debug", LOG, "farm.autostart.skipped", "Farm session not started by the preference: one exists", {
			trigger = trigger,
			state = state,
		})
		return false
	end
	local ok, reason = FarmSession.Start("auto")
	Agio.Log("info", LOG, "farm.autostart", "Farm session start by the preference", {
		trigger = trigger,
		started = ok,
		reason = reason,
	})
	return ok
end

local function OnConfigChanged(key)
	if key == "farmValueMode" or key == "farmGreyAtVendor" then
		FarmSession.Revalue()
	elseif key == "farmAutoStart" then
		-- Turning the preference off stops nothing: a running session goes on until the player pauses or resets it.
		if Agio.Config.Get("farmAutoStart") == true then
			AutoStart("config")
		end
	end
end

-- The core announces an item it loaded: the stored item fills its name, icon and quality, and the value is read again
-- (the disenchant value needs the item data too).
local function OnItemInfoLoaded(itemID)
	local itemKey = Agio.ItemKey.Normalize(itemID)
	local entry = itemKey and Model().items[itemKey] or nil
	if not entry or (entry.name and entry.icon and entry.quality ~= nil) then
		return
	end
	local complete = Describe(entry, itemKey)
	Price(entry, itemKey, Prefs())
	if complete then
		Agio.Log("debug", LOG, "farm.info.filled", "Loot item name, icon and quality filled from the core", { itemKey = itemKey })
	end
	MarkChanged()
end

-- ---------------------------------------------------------------------------
-- Slash: /agio farm (shows or hides the widget), /agio farm start|pause|reset (the text is printed by the core's /agio handler)
-- ---------------------------------------------------------------------------

local function SlashLoot(arg)
	local state = FarmSession.GetState()
	-- No argument: the widget is shown or hidden. It prints nothing.
	if arg == "" then
		if Agio.FarmWidget then
			Agio.FarmWidget.Toggle()
		end
		return nil
	end
	if arg == "start" then
		if state == State.RUNNING then
			return Agio.Strings.T("farm", "already_running")
		end
		local ok
		if state == State.PAUSED then
			ok = FarmSession.Resume()
		else
			ok = FarmSession.Start()
		end
		if ok then
			return Agio.Strings.T("farm", state == State.PAUSED and "resumed" or "started")
		end
		return nil
	end
	if arg == "pause" then
		if state == State.RUNNING then
			FarmSession.Pause()
			return Agio.Strings.T("farm", "paused")
		end
		if state == State.PAUSED then
			return Agio.Strings.T("farm", "already_paused")
		end
		return Agio.Strings.T("farm", "not_running")
	end
	if arg == "reset" then
		FarmSession.Reset()
		return Agio.Strings.T("farm", "reset")
	end
	return Agio.Strings.T("farm", "usage")
end

-- ---------------------------------------------------------------------------
-- Wiring
-- ---------------------------------------------------------------------------

--- Offline tests: forgets the throttle and the session of the run, as a new client run would (idle, and the first entering
--- world still to come). The client listeners stay registered (they are inert).
---@return nil
function FarmSession.ResetForTests()
	lastEmitAt = nil
	flushPending = false
	session = NewModel()
	entered = false
end

-- ---------------------------------------------------------------------------
-- Snapshot across a /reload (AgioFarmDB.farmSession): saved at logout, read and removed at the next client run
-- ---------------------------------------------------------------------------

---@return table the farm store (AgioFarmDB), created on first use
local function SavedStore()
	local db = _G.AgioFarmDB
	if type(db) ~= "table" then
		db = {}
		_G.AgioFarmDB = db
	end
	return db
end

---@param v any
---@return number|nil the value when it is a number of zero or more, else nil
local function Count(v)
	local n = tonumber(v)
	if n and n >= 0 then
		return n
	end
	return nil
end

---@param v any
---@return string|nil the value when it is a string, else nil
local function Text(v)
	return type(v) == "string" and v or nil
end

---@param m table the live session
---@param savedAt number epoch seconds of the save
---@param character string registry key of the character the session belongs to
---@return table the snapshot as it is saved: plain data, with copies of the item and recent entries
local function WriteSnapshot(m, savedAt, character)
	local items = {}
	for itemKey, e in pairs(m.items) do
		items[itemKey] = {
			link = e.link,
			qty = e.qty,
			unitValue = e.unitValue,
			source = e.source,
			name = e.name,
			icon = e.icon,
			quality = e.quality,
		}
	end
	local recent = {}
	for i = 1, #m.recent do
		local r = m.recent[i]
		recent[i] = { itemKey = r.itemKey, qty = r.qty, at = r.at }
	end
	return {
		schema = SNAPSHOT_SCHEMA,
		state = m.state,
		accumulated = m.accumulated,
		runStart = m.state == State.RUNNING and m.runStart or nil,
		startedAt = m.startedAt or savedAt,
		id = m.id,
		savedAt = savedAt,
		character = character,
		money = m.money,
		items = items,
		recent = recent,
	}
end

--- Checks a saved snapshot and returns it as a session model. Any field of the wrong shape makes the whole snapshot malformed.
---@param raw any the value of AgioFarmDB.farmSession
---@return table|nil session the session model, nil when malformed
---@return string|nil reason why it is malformed
local function ReadSnapshot(raw)
	if type(raw) ~= "table" then
		return nil, "not_a_table"
	end
	if raw.schema ~= SNAPSHOT_SCHEMA then
		return nil, "schema"
	end
	local state = raw.state
	if state ~= State.RUNNING and state ~= State.PAUSED then
		return nil, "state"
	end
	local savedAt, startedAt = Count(raw.savedAt), Count(raw.startedAt)
	local accumulated, money = Count(raw.accumulated), Count(raw.money)
	if not (savedAt and savedAt > 0 and startedAt and startedAt > 0 and accumulated and money) then
		return nil, "clock_or_money"
	end
	local runStart = nil
	if state == State.RUNNING then
		runStart = Count(raw.runStart)
		if not (runStart and runStart > 0) then
			return nil, "run_start"
		end
	end
	if raw.id ~= nil and Text(raw.id) == nil then
		return nil, "id"
	end
	if raw.character ~= nil and Text(raw.character) == nil then
		return nil, "character"
	end
	if type(raw.items) ~= "table" or type(raw.recent) ~= "table" then
		return nil, "lists"
	end
	local items = {}
	for itemKey, e in pairs(raw.items) do
		local qty = type(e) == "table" and Count(e.qty) or nil
		if type(itemKey) ~= "string" or not qty then
			return nil, "item"
		end
		items[itemKey] = {
			link = Text(e.link),
			qty = qty,
			unitValue = Count(e.unitValue) or 0,
			source = Text(e.source),
			name = Text(e.name),
			icon = Count(e.icon),
			quality = Count(e.quality),
		}
	end
	local recent = {}
	for _, r in ipairs(raw.recent) do
		if type(r) ~= "table" or type(r.itemKey) ~= "string" or not Count(r.qty) or not Count(r.at) then
			return nil, "recent"
		end
		recent[#recent + 1] = { itemKey = r.itemKey, qty = Count(r.qty), at = Count(r.at) }
	end
	while #recent > RECENT_MAX do
		table.remove(recent, 1)
	end
	return {
		state = state,
		accumulated = accumulated,
		money = money,
		items = items,
		recent = recent,
		id = Text(raw.id),
		startedAt = startedAt,
		runStart = runStart,
		savedAt = savedAt,
		character = Text(raw.character) or "",
	}, nil
end

-- Restores a saved session of the same character (a /reload, or logging out and back in). A running session counts its
-- running time up to the save only, so the gap away is not farm time. It keeps running; a paused session stays paused.
---@param saved table the checked snapshot (see ReadSnapshot)
---@param now number epoch seconds of this client run
---@param reloading boolean|nil true when the client reports a UI reload
local function Restore(saved, now, reloading)
	local m = saved
	local reason = reloading == true and "reload" or "login"
	if m.state == State.RUNNING then
		Accumulate(m, m.savedAt)
		m.state = State.RUNNING
		m.runStart = now
		m.id = m.id or NewSessionId(now)
		Agio.Log("info", LOG, "farm.resumed", "Running farm session restored", {
			reason = reason,
			elapsedSeconds = m.accumulated,
		})
	else
		Agio.Log("info", LOG, "farm.restored", "Paused farm session restored", {
			reason = reason,
			elapsedSeconds = m.accumulated,
		})
	end
	session = m
	-- Announces the restored session.
	MarkChanged()
end

-- A snapshot saved by another character: it is archived once, filed under the character it was saved with and ended at the
-- save. The session then starts idle.
---@param saved table the checked snapshot (see ReadSnapshot)
local function ArchiveSaved(saved)
	local archived = Archive(saved, "logout", saved.savedAt, saved.character)
	if not archived then
		Agio.Log("debug", LOG, "farm.snapshot.empty", "Saved farm session had nothing to archive", { state = saved.state })
	end
end

-- PLAYER_LOGOUT (which also fires on /reload): a running or paused session is saved as the snapshot. Nothing is archived
-- here, since a /reload would archive it too; the next client run decides (OnEnteringWorld). An idle session leaves nothing.
local function OnLogout()
	local m = Model()
	local db = SavedStore()
	if m.state == State.IDLE then
		db.farmSession = nil
		Agio.Log("debug", LOG, "farm.snapshot.none", "No farm session to keep at logout", { reason = "idle" })
		return
	end
	local savedAt = Epoch()
	local items = 0
	for _ in pairs(m.items) do
		items = items + 1
	end
	db.farmSession = WriteSnapshot(m, savedAt, CharacterKey())
	Agio.Log("info", LOG, "farm.saved", "Farm session saved at logout", {
		state = m.state,
		elapsedSeconds = ElapsedAt(m, savedAt),
		money = m.money,
		items = items,
	})
end

-- The saved snapshot of the previous client run, if any: a snapshot of this character is restored (so reloading, dying or
-- logging back in never resets the farm), while one saved by another character is archived. The snapshot is removed in
-- every case, and a malformed one is dropped with a warning.
---@param isReloadingUi boolean|nil
local function RestoreOrArchiveSaved(isReloadingUi)
	local db = SavedStore()
	local raw = db.farmSession
	if raw == nil then
		Agio.Log("debug", LOG, "farm.snapshot.none", "No saved farm session at the start", { reload = isReloadingUi == true })
		return
	end
	db.farmSession = nil
	local saved, why = ReadSnapshot(raw)
	if not saved then
		Agio.Log("warn", LOG, "farm.snapshot.dropped", "Saved farm session dropped: it is malformed", { reason = why })
		return
	end
	local current = CharacterKey()
	local savedChar = saved.character or ""
	if savedChar ~= "" and current ~= "" and savedChar ~= current then
		ArchiveSaved(saved)
	else
		Restore(saved, Epoch(), isReloadingUi)
	end
end

-- PLAYER_ENTERING_WORLD: only the first one of the client run is handled. Zone changes fire it too, and a logout that was
-- cancelled leaves a copy behind that the running session must not archive. The saved session is restored (after a /reload)
-- or archived (after a real login) first; then the preference farmAutoStart may start a session from idle.
local function OnEnteringWorld(_, _, isReloadingUi)
	if entered then
		return
	end
	entered = true
	RestoreOrArchiveSaved(isReloadingUi)
	AutoStart("login")
end

Agio.Events.On(EVENT_CONFIG, OnConfigChanged)
Agio.Events.On(EVENT_ITEM_INFO, OnItemInfoLoaded)
Agio.Events.On(EVENTS.LOOT_RECORDED, OnLootRecorded)
Agio.Events.RegisterWoWEvent("PLAYER_LOGOUT", OnLogout)
Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", OnEnteringWorld)
-- The module's registration (Agio.Modules, see Core/Modules.lua): its configuration pages (the farming page and the
-- quality-of-life page with fast loot), the middle click of the minimap button (the farm widget) and /agio farm.
Agio.Strings.Register("farm", {
	menu_farm = { es = "Farm", en = "Farm" },
	menu_tag_active = { es = "ACTIVA", en = "ACTIVE" },
	menu_tag_paused = { es = "PAUSA", en = "PAUSED" },
	help_line = { es = " · /agio farm", en = " · /agio farm" },
})
-- The configuration page is built by UI/ConfigFarmPage.lua with the window's ctx.
local function BuildFarmPage(ctx)
	return Agio.UI.ConfigPages.Farm.Create(ctx)
end

Agio.Modules.Register({
	key = "farm",
	addon = "Agio_Farm",
	ns = "farm",
	configPage = {
		{ key = "farm", labelKey = "cfg_mod_farm", descKey = "cfg_desc_farm", order = 70, build = BuildFarmPage },
	},
	-- The farm's preferences: the loot session pages (Farm).
	schema = {
		Agio.ConfigSchema.Field("farmValueMode", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.FARM, Agio.Enums.FarmValueMode.BEST, {
			choices = { Agio.Enums.FarmValueMode.BEST, Agio.Enums.FarmValueMode.AUCTION, Agio.Enums.FarmValueMode.VENDOR },
		}),
		-- Grey (poor quality) items count their NPC vendor price whatever the value mode (ModeFor above). Off: greys follow the mode.
		Agio.ConfigSchema.Field("farmGreyAtVendor", Agio.Enums.ConfigKind.BOOLEAN, Agio.Enums.ConfigPage.FARM, true),
		-- Opacity of the farm widget: 30% to fully opaque, in steps of 5%.
		Agio.ConfigSchema.Field("farmWindowAlpha", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.FARM, 1.0,
			{ min = 0.3, max = 1.0, step = 0.05, fallback = 1.0 }),
		-- Starts a loot session by itself at login or reload, when none runs (Agio_Farm/Core/FarmSession.lua).
		Agio.ConfigSchema.Field("farmAutoStart", Agio.Enums.ConfigKind.BOOLEAN, Agio.Enums.ConfigPage.FARM, false),
		-- Valuable loot alert (Agio_Farm/Core/LootAlert.lua): plays the sound when a looted stack is worth more than the threshold
		-- (copper, the whole stack: unit value times quantity). The sound is a curated catalog id (Core/Sounds.lua: a SOUNDKIT
		-- name, a raw SoundKit id or a FileDataID); an id that is not in the catalog reads as the default, "LOOT_WINDOW_COIN_SOUND".
		Agio.ConfigSchema.Field("farmLootAlertEnabled", Agio.Enums.ConfigKind.BOOLEAN, Agio.Enums.ConfigPage.FARM, true),
		-- 50 gold by default (500000 copper).
		Agio.ConfigSchema.Field("farmLootAlertThreshold", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.FARM, 500000,
			{ min = 0, max = 1000000000, integer = true, fallback = 500000 }),
		Agio.ConfigSchema.Field("farmLootAlertSound", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.FARM, "LOOT_WINDOW_COIN_SOUND"),
		-- The animation of the valuable loot alert, on the most valuable line of the widget (Agio_Farm/UI/PriciestAnim.lua): pulse
		-- (the first animation), flash, rise or none (no animation, only the sound). A value that is not in the list reads
		-- as pulse (PriciestAnim.StyleOf).
		Agio.ConfigSchema.Field("farmLootAlertAnim", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.FARM, "pulse", {
			choices = { "pulse", "flash", "rise", "none" },
		}),
	},
	minimap = {
		{ button = "middle", onClick = function() Agio.FarmWidget.Toggle() end },
	},
	slash = {
		{ name = "farm", helpKey = "help_line", handler = SlashLoot },
	},
})

-- The minimap menu entry "Farm" opens the farm widget. Its tag shows the session: ACTIVA (green) while it runs, PAUSA
-- (the warning colour) while it is paused, and nothing otherwise.
Agio.Modules.RegisterMinimapMenuEntry({
	key = "farm",
	ns = "farm",
	labelKey = "menu_farm",
	tag = function()
		local state = Agio.FarmSession.GetState()
		if state == "running" then
			return { key = "menu_tag_active", tone = "green" }
		end
		if state == "paused" then
			return { key = "menu_tag_paused", tone = "warn" }
		end
		return nil
	end,
	icon = "menu_farm",
	order = 40,
	onClick = function() Agio.FarmWidget.Show() end,
})

return FarmSession
