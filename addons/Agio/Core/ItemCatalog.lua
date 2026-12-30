local Agio = _G.Agio or {}
_G.Agio = Agio

-- Item catalog (AgioItemDB): one packed record per item id with the characteristics the game gives for it (name in
-- the client language, quality, levels, class, bind type, max stack, equip slot, sell price, icon, expansion). Records are
-- requested on demand: when a consumer needs an item that is not stored, the item is requested from the client
-- (C_Item.RequestLoadItemDataByID) and its record is stored when ITEM_DATA_LOAD_RESULT arrives. The whole market is never
-- downloaded. The items the player has (inventory captures, accounting records, the stored inventory at login) are queued
-- for a throttled request, so the name lookups keep working for them. Every module reads item characteristics through this
-- contract. The disenchant eligibility rule (IsDisenchantable) is part of it too: quality, class, slot, the no-disenchant
-- flag and the excluded ids.
-- Spec: docs/spec/01-CORE-API.md.
--
-- Storage: AgioItemDB = { schema, locale, items = { [id] = packed } }. locale is the client language of the first
-- stored name; names stored earlier keep their language. Packed record: the fields of FIELDS joined by SEP, the ASCII unit
-- separator "\31" (it cannot appear in an item name, Pack removes it from names). Numbers are decimal integers, an empty
-- field is unknown. equipLoc is "" when the item has no slot. Durations in the logs are seconds (GetTime).
--
-- Requests: an id is asked once per session (a login or a /reload). Get and Prioritize send the request at once; the
-- seeds (Seed) are sent at SEED_RATE per second by a client timer. A request without answer after REQUEST_TIMEOUT_SEC is
-- asked once more, then the id is given up for the session (catalog.miss). A success without a name is asked again
-- NAME_RETRIES times. An answer for an id that is not waiting is ignored (catalog.answer.unsolicited, debug). A stored
-- record is announced as ITEM_INFO_LOADED, so a window that showed a placeholder reads it again.
-- Frame cost: the name index is built by a job that yields after JOB_BUDGET_MS of each frame.

local ItemCatalog = {}
Agio.ItemCatalog = ItemCatalog

local LOG = "catalog"
local SCHEMA = 1
local SEP = "\31"
local FIELDS = {
	"name", "quality", "itemLevel", "requiredLevel", "classID", "subclassID", "equipLoc", "bindType",
	"maxStack", "sellPrice", "icon", "expansion",
}
local FIELD_COUNT = #FIELDS
local TEXT_FIELD = { name = true, equipLoc = true }

-- The seeds are sent on a fixed tick. Each tick adds SEED_RATE / TICKS_PER_SEC requests to a budget, capped at one second
-- of requests, so the average rate is exact and an idle queue does not come back as a burst.
local TICKS_PER_SEC = 10
local TICK_SEC = 1 / TICKS_PER_SEC
local SEED_RATE = 50
local REQUEST_TIMEOUT_SEC = 10
local NAME_RETRIES = 3
local NAME_RETRY_SEC = 0.5
local JOB_BUDGET_MS = 4
local CHUNK = 128
local COMPACT_AT = 256

local EVENTS = (Agio.Contracts and Agio.Contracts.EVENTS) or {}
local EVENT_INFO_LOADED = EVENTS.ITEM_INFO_LOADED or "ITEM_INFO_LOADED"

-- bindType of C_Item.GetItemInfo: LE_ITEM_BIND_ON_ACQUIRE, LE_ITEM_BIND_QUEST and the account bindings.
local BIND_ON_ACQUIRE = 1
local BIND_QUEST = 4
local BIND_ACCOUNT = { [7] = true, [8] = true, [9] = true }

-- ---------------------------------------------------------------------------
-- Session state (not saved). ResetRequests and ResetIndex forget it.
-- ---------------------------------------------------------------------------

local tickScheduled = false
local tickGen = 0                   -- a tick of an older generation does nothing
local budget = 0
local asked = {}                    -- id -> true: requested in this session (answered or not)
local open = {}                     -- id -> request { sends, nameRetries, at, waiting }: awaiting an answer
local openCount = 0
local timeouts, timeoutHead = {}, 1 -- request entries in send order, checked against REQUEST_TIMEOUT_SEC
local seedQueue, seedHead = {}, 1   -- seeded ids, first in first out (the throttled requests)
local seedSet = {}                  -- id -> true: waiting in seedQueue
---@type table<string, integer>|nil
local nameIndex = nil              -- folded name -> lowest id
---@type table<string, integer[]>|nil
local nameMore = nil               -- folded name -> the other ids sharing it, ascending; only for the names really shared
local indexState = nil              -- nil, "building" or "ready"
local indexEpoch = 0                -- every reset of the index increments it; an index job of an old epoch stops

local jobs = {}                     -- frame jobs (coroutines), first in first out
local jobScheduled = false
local sliceStart = 0

-- ---------------------------------------------------------------------------
-- Clock and client helpers
-- ---------------------------------------------------------------------------

--- The client clock in seconds (GetTime); 0 when the client has none.
---@return number
local function Clock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

--- The client's frame profiler in milliseconds (debugprofilestop), or the clock in milliseconds without it.
---@return number
local function Millis()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return Clock() * 1000
end

--- Seconds since startClock, rounded to the millisecond (0 without a start).
---@param startClock number|nil
---@return number
local function Elapsed(startClock)
	if not startClock then
		return 0
	end
	return math.floor((Clock() - startClock) * 1000 + 0.5) / 1000
end

--- True when the client marks the value as secret (it cannot be read or compared).
---@param val any
---@return boolean
local function IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val) == true
end

--- The client language ("esMX", "enUS"...), nil when the client does not say.
---@return string|nil
local function CurrentLocale()
	if type(_G.GetLocale) == "function" then
		return _G.GetLocale()
	end
	return nil
end

--- The client version and build, "1.60.1.71139" (nil when the client does not say). The disenchant gate and key read it.
---@return string|nil
local function ClientBuild()
	if type(_G.GetBuildInfo) ~= "function" then
		return nil
	end
	local version, build = _G.GetBuildInfo()
	if type(version) ~= "string" then
		return nil
	end
	if build == nil then
		return version
	end
	return version .. "." .. tostring(build)
end

--- The client item API the catalog needs exists.
---@return boolean
local function HasItemApi()
	return Agio.Client.Has("RequestLoadItemDataByID")
		and Agio.Client.Has("GetItemInfo")
end

--- The client has a timer, so requests can be spread over frames.
---@return boolean
local function HasTimer()
	local timer = _G.C_Timer
	return type(timer) == "table" and type(timer.After) == "function"
end

--- The item id of an itemID, "i:<id>" key or link (Agio.ItemKey.ToID); nil when it is none of them.
---@param source any
---@return integer|nil
local function ToId(source)
	if Agio.ItemKey and type(Agio.ItemKey.ToID) == "function" then
		return Agio.ItemKey.ToID(source)
	end
	return nil
end

--- The name folded for lookups (case, accents and spaces; Agio.Strings.Fold).
---@param text any
---@return string|nil
local function Fold(text)
	return Agio.Strings.Fold(text)
end

-- ---------------------------------------------------------------------------
-- Resets
-- ---------------------------------------------------------------------------

--- The name index is rebuilt on its next use (the stored records changed).
local function ResetIndex()
	nameIndex = nil
	nameMore = nil
	indexState = nil
	indexEpoch = indexEpoch + 1
end

--- Forgets the requests, their timeouts and the seeds (the stored records stay). A tick already scheduled does nothing.
local function ResetRequests()
	tickGen = tickGen + 1
	tickScheduled = false
	budget = 0
	asked, open, openCount = {}, {}, 0
	timeouts, timeoutHead = {}, 1
	seedQueue, seedHead, seedSet = {}, 1, {}
end

-- ---------------------------------------------------------------------------
-- Packed records
-- ---------------------------------------------------------------------------

--- Packs a record (table of the FIELDS) into the stored string. Unknown fields are empty.
---@param rec table
---@return string
local function Pack(rec)
	local parts = {}
	for i = 1, FIELD_COUNT do
		local value = rec[FIELDS[i]]
		if type(value) == "number" then
			parts[i] = string.format("%.0f", math.floor(value))
		elseif type(value) == "string" then
			parts[i] = (string.gsub(value, SEP, ""))
		else
			parts[i] = ""
		end
	end
	return table.concat(parts, SEP)
end

--- Reads a stored string back into a record table. Empty numeric fields come back nil.
---@param packed string
---@return table
local function Unpack(packed)
	local rec = {}
	local pos = 1
	for i = 1, FIELD_COUNT do
		local field = FIELDS[i]
		local sep = string.find(packed, SEP, pos, true)
		local piece
		if sep then
			piece = string.sub(packed, pos, sep - 1)
			pos = sep + 1
		else
			piece = string.sub(packed, pos)
			pos = #packed + 2
		end
		if TEXT_FIELD[field] then
			rec[field] = piece
		elseif field == "icon" then
			rec.icon = tonumber(piece) or (piece ~= "" and piece) or nil
		else
			rec[field] = tonumber(piece)
		end
	end
	return rec
end

--- One field of a packed record (1 is the name), read without unpacking the others.
---@param packed string
---@param n integer the field's position in FIELDS
---@return string
local function PackedField(packed, n)
	local pos = 1
	for _ = 1, n - 1 do
		local sep = string.find(packed, SEP, pos, true)
		if not sep then
			return ""
		end
		pos = sep + 1
	end
	local sep = string.find(packed, SEP, pos, true)
	return string.sub(packed, pos, (sep or (#packed + 1)) - 1)
end

--- The name field of a packed record (the first field), without unpacking the rest.
---@param packed string
---@return string
local function PackedName(packed)
	return PackedField(packed, 1)
end

local BIND_FIELD = 8 -- position of bindType in FIELDS

ItemCatalog.FIELDS = FIELDS
ItemCatalog.SEP = SEP
ItemCatalog.Pack = Pack
ItemCatalog.Unpack = Unpack
ItemCatalog.ClientBuild = ClientBuild

-- ---------------------------------------------------------------------------
-- Storage
-- ---------------------------------------------------------------------------

---@return table the saved table, created on first use; a schema other than SCHEMA drops the stored data. The bookkeeping
---  of the removed background fill (missing, build, updatedAt) is dropped on every load; the stored items are kept.
local function Db()
	if type(_G.AgioItemDB) ~= "table" then
		_G.AgioItemDB = {}
	end
	local db = _G.AgioItemDB
	if db.schema ~= SCHEMA then
		if db.schema ~= nil or next(db) ~= nil then
			Agio.Log("warn", LOG, "schema.reset", "Item catalog schema changed: stored data dropped",
				{ from = db.schema, to = SCHEMA })
		end
		db.schema = SCHEMA
		db.items = {}
		db.locale = nil
		ResetIndex()
	end
	if type(db.items) ~= "table" then
		db.items = {}
	end
	db.missing, db.build, db.updatedAt = nil, nil, nil
	return db
end

-- ---------------------------------------------------------------------------
-- Name index (folded name -> lowest id). Maintained on every store; built by a job at login.
-- ---------------------------------------------------------------------------

--- Adds an id to the other ids of a shared name, kept ascending and without repeats.
---@param key string folded name
---@param id integer
local function AddMore(key, id)
	---@cast nameMore table<string, integer[]> -- only called while the index exists (see IndexName)
	local list = nameMore[key]
	if not list then
		nameMore[key] = { id }
		return
	end
	local pos = #list + 1
	for i = 1, #list do
		if list[i] == id then
			return
		end
		if id < list[i] then
			pos = i
			break
		end
	end
	table.insert(list, pos, id)
end

---@param id integer
---@param name string
local function IndexName(id, name)
	---@cast nameIndex table<string, integer> -- only called while the index exists: StoreRecord checks it, the build creates it
	local key = Fold(name)
	if not key or key == "" then
		return
	end
	local prev = nameIndex[key]
	if prev == nil then
		nameIndex[key] = id
	elseif id < prev then
		nameIndex[key] = id
		AddMore(key, prev)
	elseif id ~= prev then
		AddMore(key, id)
	end
end

-- Removes an id from the name index. When it was the lowest id of a shared name, the next lowest of the others takes its
-- place, so FindByName keeps answering with a stored id of that name.
---@param id integer
---@param name string
local function UnindexName(id, name)
	---@cast nameIndex table<string, integer> -- only called while the index exists (see IndexName)
	local key = Fold(name)
	if not key or key == "" then
		return
	end
	---@cast nameMore table<string, integer[]> -- only called while the index exists (see IndexName)
	local list = nameMore[key]
	if nameIndex[key] == id then
		if list and #list > 0 then
			nameIndex[key] = table.remove(list, 1)
		else
			nameIndex[key] = nil
		end
	elseif list then
		for i = 1, #list do
			if list[i] == id then
				table.remove(list, i)
				break
			end
		end
	end
	if list and #list == 0 then
		nameMore[key] = nil
	end
end

--- Stores the record of an id (the name index follows when it exists).
---@param id integer
---@param rec table
local function StoreRecord(id, rec)
	local db = Db()
	local old = db.items[id]
	db.items[id] = Pack(rec)
	if db.locale == nil then
		db.locale = CurrentLocale()
	end
	if nameIndex then
		if old ~= nil then
			UnindexName(id, PackedName(old))
		end
		IndexName(id, rec.name)
	end
end

--- Gives an id up for this session: it is not asked again until the next login. Nothing is stored.
---@param id integer
---@param reason string
local function GiveUp(id, reason)
	Agio.Log("debug", LOG, "miss", "Item id not known to the client: not asked again this session", { itemID = id, reason = reason })
end

-- ---------------------------------------------------------------------------
-- Reading the client
-- ---------------------------------------------------------------------------

--- The record of one item from the client, nil with a reason when the client does not give a usable name.
---@param id integer
---@return table|nil rec
---@return string|nil reason
local function ReadClient(id)
	if not Agio.Client.Has("GetItemInfo") then
		return nil, "no_api"
	end
	local ok, v = Agio.SafeCall(LOG, "read.getItemInfo", function()
		return { Agio.Client.GetItemInfo(id) }
	end)
	if not ok or type(v) ~= "table" then
		return nil, "read_failed"
	end
	local function Num(x)
		if IsSecret(x) or type(x) ~= "number" then
			return nil
		end
		return math.floor(x)
	end
	local function Txt(x)
		if IsSecret(x) or type(x) ~= "string" then
			return nil
		end
		return x
	end
	local name = Txt(v[1])
	if not name or name == "" then
		return nil, "no_name"
	end
	local icon = v[10]
	if IsSecret(icon) or (type(icon) ~= "number" and type(icon) ~= "string") then
		icon = nil
	end
	return {
		name = name,
		quality = Num(v[3]),
		itemLevel = Num(v[4]),
		requiredLevel = Num(v[5]),
		classID = Num(v[12]),
		subclassID = Num(v[13]),
		equipLoc = Txt(v[9]) or "",
		bindType = Num(v[14]),
		maxStack = Num(v[8]),
		sellPrice = Num(v[11]),
		icon = icon,
		expansion = Num(v[15]),
	}, nil
end

--- The stored names are in another language than the client's (they keep it; logged at login).
---@return boolean
local function LocaleStale()
	local now = CurrentLocale()
	local db = Db()
	return now ~= nil and db.locale ~= nil and db.locale ~= now
end

-- ---------------------------------------------------------------------------
-- Frame jobs: a job is a coroutine that yields when its frame's time slice is used up.
-- ---------------------------------------------------------------------------

--- Inside a job: yields the frame when this frame's time slice is used up. Jobs call it every CHUNK steps.
local function Pace()
	if Millis() - sliceStart >= JOB_BUDGET_MS then
		coroutine.yield()
	end
end

local ScheduleJobs

--- Runs the first job for one slice. A job whose valid() is false is dropped (its onAbort runs); a failing job is
--- logged and dropped; a finished job runs its onDone.
local function RunSlice()
	local job = jobs[1]
	if not job then
		return
	end
	if not job.valid() then
		table.remove(jobs, 1)
		Agio.Log("debug", LOG, "job.aborted", "Catalog job dropped: its index is over", { job = job.name })
		if job.onAbort then
			job.onAbort()
		end
		return
	end
	sliceStart = Millis()
	local ok, err = coroutine.resume(job.co)
	if not ok then
		table.remove(jobs, 1)
		Agio.Log("error", LOG, "job.failed", "Catalog job failed", { job = job.name, error = tostring(err) })
		if job.onAbort then
			job.onAbort()
		end
		return
	end
	if coroutine.status(job.co) == "dead" then
		table.remove(jobs, 1)
		Agio.SafeCall(LOG, "job.done." .. job.name, job.onDone)
	end
end

--- Runs the jobs on the next frames. Without the client's timer (offline tools) they run to the end at once.
ScheduleJobs = function()
	if #jobs == 0 or jobScheduled then
		return
	end
	if HasTimer() then
		jobScheduled = true
		_G.C_Timer.After(0, function()
			jobScheduled = false
			RunSlice()
			ScheduleJobs()
		end)
	else
		while #jobs > 0 do
			RunSlice()
		end
	end
end

---@param name string
---@param body fun() the work; calls Pace() between chunks
---@param onDone fun()|nil
---@param valid fun(): boolean|nil false when the job no longer applies (default: always valid)
---@param onAbort fun()|nil
local function StartJob(name, body, onDone, valid, onAbort)
	jobs[#jobs + 1] = {
		name = name,
		co = coroutine.create(body),
		onDone = onDone,
		valid = valid or function() return true end,
		onAbort = onAbort,
	}
	ScheduleJobs()
end

-- ---------------------------------------------------------------------------
-- Requests
-- ---------------------------------------------------------------------------

local ScheduleTick
local OnTick

--- Sends one request for an id: sends (1 or 2, timeouts), nameRetries (the ITEM_DATA_LOAD_RESULT retries so far).
---@param id integer
---@param sends integer
---@param nameRetries integer
local function Send(id, sends, nameRetries)
	local entry = { sends = sends, nameRetries = nameRetries, at = Clock() }
	if not open[id] then
		openCount = openCount + 1
	end
	open[id] = entry
	asked[id] = true
	timeouts[#timeouts + 1] = { id = id, entry = entry }
	Agio.Log("debug", LOG, "request", "Item requested from the client", { itemID = id, sends = sends })
	local ok = Agio.SafeCall(LOG, "request", Agio.Client.RequestLoadItemDataByID, id)
	if not ok then
		open[id] = nil
		openCount = openCount - 1
		GiveUp(id, "request_failed")
	end
	ScheduleTick()
end

--- Asks again the requests that got no answer in REQUEST_TIMEOUT_SEC. The second silence gives the id up.
local function ProcessTimeouts()
	local now = Clock()
	while timeoutHead <= #timeouts do
		local t = timeouts[timeoutHead]
		if now - t.entry.at < REQUEST_TIMEOUT_SEC then
			break
		end
		timeoutHead = timeoutHead + 1
		if open[t.id] == t.entry then
			if t.entry.sends < 2 then
				Agio.Log("debug", LOG, "request.retry", "No answer in time: asking the item again", { itemID = t.id })
				Send(t.id, t.entry.sends + 1, t.entry.nameRetries)
			else
				open[t.id] = nil
				openCount = openCount - 1
				GiveUp(t.id, "timeout")
			end
		end
	end
	if timeoutHead > COMPACT_AT then
		local kept = {}
		for i = timeoutHead, #timeouts do
			kept[#kept + 1] = timeouts[i]
		end
		timeouts, timeoutHead = kept, 1
	end
end

--- Sends the queued seeds, up to `limit` of them. Ids stored or asked meanwhile are dropped. The queue is emptied when
--- nothing is left.
---@param limit number the most requests to send now
---@return integer sent
local function DrainSeeds(limit)
	local db = Db()
	local sent = 0
	while seedHead <= #seedQueue and sent < limit do
		local id = seedQueue[seedHead]
		seedHead = seedHead + 1
		seedSet[id] = nil
		if not asked[id] and db.items[id] == nil then
			Send(id, 1, 0)
			sent = sent + 1
		end
	end
	if seedHead > #seedQueue then
		seedQueue, seedHead = {}, 1
	end
	return sent
end

--- A tick is needed while a seed waits or a request is open (its timeout is checked on the tick).
---@return boolean
local function Pending()
	return seedHead <= #seedQueue or openCount > 0
end

--- Schedules the next tick (TICK_SEC later) while a seed waits or a request is open. Nothing is scheduled without a timer.
ScheduleTick = function()
	if tickScheduled or not Pending() or not HasTimer() then
		return
	end
	tickScheduled = true
	local gen = tickGen
	_G.C_Timer.After(TICK_SEC, function()
		OnTick(gen)
	end)
end

--- One tick: times out the open requests, adds the budget and sends the seeds the budget allows, then schedules the next
--- tick. A tick of an older generation (before a reset) does nothing.
---@param gen integer the tick generation it was scheduled in
OnTick = function(gen)
	if gen ~= tickGen then
		return
	end
	tickScheduled = false
	ProcessTimeouts()
	budget = math.min(budget + SEED_RATE / TICKS_PER_SEC, SEED_RATE)
	local sent = DrainSeeds(math.floor(budget))
	budget = budget - sent
	if seedHead > #seedQueue then
		budget = 0
	end
	ScheduleTick()
end

--- Requests an item now (a consumer needs it): the request is sent at once, not queued. Stored items and items already
--- asked in this session are ignored.
---@param source any itemID, "i:<id>" key or link
---@return boolean requested
function ItemCatalog.Prioritize(source)
	local id = ToId(source)
	if not id or not HasItemApi() then
		return false
	end
	if Db().items[id] ~= nil or asked[id] then
		return false
	end
	Send(id, 1, 0)
	return true
end

--- Queues an item for a throttled request (SEED_RATE per second): the items the player has (inventory captures, accounting
--- records, the stored inventory at login). A stored id, or one already asked or queued, is not queued again.
---@param source any itemID, "i:<id>" key or link
---@return boolean queued
function ItemCatalog.Seed(source)
	local id = ToId(source)
	if not id or not HasItemApi() then
		return false
	end
	if Db().items[id] ~= nil or asked[id] or seedSet[id] then
		return false
	end
	seedSet[id] = true
	seedQueue[#seedQueue + 1] = id
	if HasTimer() then
		ScheduleTick()
	else
		DrainSeeds(math.huge)
	end
	return true
end

--- Answer of the client to a request (ITEM_DATA_LOAD_RESULT). Only an answer for an id waiting in the current session
--- is taken; anything else is logged at debug and ignored. A stored record is announced as ITEM_INFO_LOADED.
---@param itemID any
---@param success any
function ItemCatalog.OnItemDataLoadResult(itemID, success)
	local id = tonumber(itemID)
	local entry = id and open[id] or nil
	if not id or not entry or entry.waiting then
		Agio.Log("debug", LOG, "answer.unsolicited", "Answer for an item not asked in this session: ignored",
			{ itemID = itemID, success = success == true })
		return
	end
	if success == true then
		local rec, reason = ReadClient(id)
		if rec then
			open[id] = nil
			openCount = openCount - 1
			StoreRecord(id, rec)
			if Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit(EVENT_INFO_LOADED, id)
			end
		elseif reason == "no_name" and entry.nameRetries < NAME_RETRIES then
			-- The client has the item but not its name yet: asked again after a short wait, the request stays open.
			local nameRetries = entry.nameRetries + 1
			local wait = { waiting = true, sends = entry.sends, nameRetries = nameRetries, at = Clock() }
			open[id] = wait
			Agio.Log("debug", LOG, "name.retry", "Item has no name yet: asking again", { itemID = id, retry = nameRetries })
			local gen = tickGen
			local function Again()
				if open[id] == wait and gen == tickGen then
					Send(id, wait.sends, nameRetries)
				end
			end
			if HasTimer() then
				_G.C_Timer.After(NAME_RETRY_SEC, Again)
			else
				Again()
			end
		else
			open[id] = nil
			openCount = openCount - 1
			GiveUp(id, reason or "empty")
		end
	else
		open[id] = nil
		openCount = openCount - 1
		GiveUp(id, "not_found")
	end
end

-- ---------------------------------------------------------------------------
-- Lookup
-- ---------------------------------------------------------------------------

--- The stored record of an id, or nil. An id that is not stored is requested at once (Prioritize); the record comes
--- later through OnItemDataLoadResult.
---@return table|nil rec
---@return integer|nil id
local function Resolve(source)
	local id = ToId(source)
	if not id then
		return nil, nil
	end
	local packed = Db().items[id]
	if packed then
		return Unpack(packed), id
	end
	ItemCatalog.Prioritize(id)
	return nil, id
end

--- The stored record of an item. An item that is not stored is requested at once (Prioritize) and nil is answered until
--- the client's answer is stored.
---@param source any itemID, "i:<id>" key or link
---@return table|nil record { name, quality, itemLevel, requiredLevel, classID, subclassID, equipLoc, bindType, maxStack, sellPrice, icon, expansion }
function ItemCatalog.Get(source)
	local rec = Resolve(source)
	return rec
end

--- The stored record of an item, or nil when it is not stored. Unlike Get, it never requests the item: for the lists that
--- read many items at once (the browse mode's index), the requests are sent by their owner.
---@param source any itemID, "i:<id>" key or link
---@return table|nil record (the fields of ItemCatalog.Get)
function ItemCatalog.Peek(source)
	local id = ToId(source)
	if not id then
		return nil
	end
	local packed = Db().items[id]
	if not packed then
		return nil
	end
	return Unpack(packed)
end

--- The auction rule of a bind type: true, or false with the reason. The one rule of IsAuctionable and SearchSellable.
---@param bindType integer|nil
---@return boolean auctionable
---@return string|nil reason
local function AuctionableBind(bindType)
	if bindType == BIND_ON_ACQUIRE then
		return false, "bind_on_pickup"
	end
	if bindType == BIND_QUEST then
		return false, "quest"
	end
	if BIND_ACCOUNT[bindType] then
		return false, "account_bound"
	end
	return true, nil
end

-- Marks the game's developers leave in the names of items no player can get ("Monster - Sword2H", "[PH] Potion", "Hidden Belt
-- (DNT)"). They have no binding, so the bind rule alone would take them as auctionable. Plain finds over the folded name.
local INTERNAL_PREFIX = { "monster - ", "monstruo - ", "monster weapon", "deprecated", "unused", "placeholder" }
local INTERNAL_MARK = { "[unused]", "[ph]", "[dep]", "[dnt]", "(dnt)", "[tmp]" }

--- True when a folded name is one of the game's internal items (see INTERNAL_PREFIX).
---@param key string folded name
---@return boolean
local function IsInternalName(key)
	for i = 1, #INTERNAL_PREFIX do
		if string.find(key, INTERNAL_PREFIX[i], 1, true) == 1 then
			return true
		end
	end
	if not string.find(key, "[%[%(]") then
		return false
	end
	for i = 1, #INTERNAL_MARK do
		if string.find(key, INTERNAL_MARK[i], 1, true) then
			return true
		end
	end
	return false
end

---@param source any
---@return boolean|nil auctionable true, or false with the reason "bind_on_pickup", "quest" or "account_bound"; nil when unknown
---@return string|nil reason the reason of a false
function ItemCatalog.IsAuctionable(source)
	local rec = Resolve(source)
	if not rec then
		return nil, nil
	end
	return AuctionableBind(rec.bindType)
end

-- Disenchant eligibility (proposal decisions 4 and 9): quality 2-4, weapon (classID 2) or armor (classID 4), not a shirt or
-- tabard, not the catalog's no-disenchant flag and not an excluded id. No bind-type rule: bind-on-pickup and
-- account-bound equipment is disenchantable. The stored record is read first; when the item is not stored, one client
-- read (ReadClient) answers and nothing is stored.
local DISENCHANT_CLASSES = { [2] = true, [4] = true }
local DISENCHANT_SLOTS_OUT = { INVTYPE_BODY = true, INVTYPE_TABARD = true }

---@param source any
---@return boolean|nil disenchantable true, or false with the reason below; nil when the item cannot be read
---@return string|nil reason "quality", "class", "slot", "no_disenchant" or "excluded" for a false
---@return table|nil rec the record the decision used (stored, or the client read when not stored); nil when unreadable
function ItemCatalog.IsDisenchantable(source)
	local rec, id = Resolve(source)
	if not rec then
		if not id then
			return nil, nil, nil
		end
		rec = ReadClient(id)
		if not rec then
			return nil, nil, nil
		end
	end
	if not rec.quality or rec.quality < 2 or rec.quality > 4 then
		return false, "quality", rec
	end
	if not DISENCHANT_CLASSES[rec.classID] then
		return false, "class", rec
	end
	if DISENCHANT_SLOTS_OUT[rec.equipLoc] then
		return false, "slot", rec
	end
	local noDisenchant = Agio.ItemIds and Agio.ItemIds.noDisenchant
	if noDisenchant and noDisenchant[id] == true then
		return false, "no_disenchant", rec
	end
	local excluded = Agio.DisenchantYields and Agio.DisenchantYields.excluded
	if excluded and excluded[id] == true then
		return false, "excluded", rec
	end
	return true, nil, rec
end

---@param source any
---@return boolean|nil stackable max stack above 1; nil when unknown
function ItemCatalog.IsStackable(source)
	local rec = Resolve(source)
	if not rec then
		return nil
	end
	return (rec.maxStack or 0) > 1
end

-- The kind of an item by its class (classID of the client): Trade Goods (7) are the components, weapons (2) and armor (4)
-- the equipment, and every other class is "others", stackable or not.
local KIND_BY_CLASS = { [7] = "components", [2] = "equipment", [4] = "equipment" }

--- The kind of an item for the arbitrage tabs: "components" (Trade Goods, classID 7), "equipment" (weapon 2 or armor 4) or
--- "others" (every other item). nil while the record is not stored: the item is requested at once (Get) and the answer
--- comes as ITEM_INFO_LOADED, when the kind is known.
---@param source any itemID, "i:<id>" key or link
---@return string|nil kind "components" | "equipment" | "others"; nil when the record is not known yet
function ItemCatalog.Kind(source)
	local rec = ItemCatalog.Get(source)
	if not rec then
		return nil
	end
	return KIND_BY_CLASS[rec.classID] or "others"
end

--- Builds the name index from the stored records, in slices of CHUNK (a job). Records stored meanwhile are indexed on the
--- store itself, so a lookup during the build finds them too. A build that fails leaves the index ready with the names it
--- had (logged), so the search never waits for it.
function ItemCatalog.BuildIndex()
	if indexState ~= nil then
		return
	end
	indexState = "building"
	nameIndex = nameIndex or {}
	nameMore = nameMore or {}
	local epoch = indexEpoch
	local result = {}
	StartJob("index", function()
		local t0 = Clock()
		local db = Db()
		local ids = {}
		for id in pairs(db.items) do
			ids[#ids + 1] = id
		end
		for i = 1, #ids do
			local packed = db.items[ids[i]]
			if packed then
				IndexName(ids[i], PackedName(packed))
			end
			if i % CHUNK == 0 then Pace() end
		end
		result.count = #ids
		result.duration = Elapsed(t0)
	end, function()
		if epoch ~= indexEpoch then
			return
		end
		indexState = "ready"
		Agio.Log("info", LOG, "index.built", "Item name index built", { names = result.count }, result.duration)
	end, function()
		return epoch == indexEpoch
	end, function()
		if epoch == indexEpoch then
			indexState = "ready"
			Agio.Log("warn", LOG, "index.incomplete", "Item name index build failed: lookups use the names indexed so far", {})
		end
	end)
end

--- The stored id whose name equals `name` (case and accents folded, in the client language), the lowest id when
--- several share it. nil when none, or while the name index is still being built at login.
---@param name string
---@return integer|nil id
function ItemCatalog.FindByName(name)
	if type(name) ~= "string" then
		return nil
	end
	local key = Fold(name)
	if not key or key == "" then
		return nil
	end
	ItemCatalog.BuildIndex()
	return nameIndex and nameIndex[key] or nil
end

--- True once the name index is built from the stored records (it is started here when it has not been yet).
---@return boolean
function ItemCatalog.IsIndexReady()
	ItemCatalog.BuildIndex()
	return indexState == "ready"
end

--- The stored items whose name contains `text` (case and accents folded), sorted by name, at most `limit` of them. Only
--- the stored items are searched: the items the player has, and the ones asked for before. Empty while the name index
--- is not ready or the text is empty.
---@param text string
---@param limit integer|nil default 20
---@return { id: integer, name: string, quality: integer|nil, icon: integer|nil }[]
function ItemCatalog.SearchNames(text, limit)
	local key = Fold(text)
	if not key or key == "" then
		return {}
	end
	local matcher = Agio.ItemMatch
	local useWide = matcher ~= nil and matcher.ParseWide ~= nil and matcher.MatchesWideFolded ~= nil
	local wideParts = useWide and matcher.ParseWide(text) or nil
	local parts = (not useWide and matcher) and matcher.Parse(text) or nil
	if (wideParts and #wideParts == 0) or (parts and #parts == 0) then
		return {}
	end
	ItemCatalog.BuildIndex()
	if indexState ~= "ready" or not nameIndex then
		return {}
	end
	local hits = {}
	local function ScanPass(allowFuzzy)
		for folded, id in pairs(nameIndex) do
			local ok
			if useWide and wideParts then
				ok = matcher.MatchesWideFolded(matcher.NormalizeWide(folded), wideParts, allowFuzzy)
			elseif parts then
				ok = matcher.Matches(folded, parts)
			else
				ok = folded:find(key, 1, true) ~= nil
			end
			if ok then
				hits[#hits + 1] = { key = folded, id = id }
			end
		end
	end
	ScanPass(false)
	if #hits == 0 and useWide and wideParts and wideParts.hasFuzzy then
		ScanPass(true)
	end
	table.sort(hits, function(a, b)
		if a.key ~= b.key then
			return a.key < b.key
		end
		return a.id < b.id
	end)
	local out = {}
	for i = 1, math.min(#hits, math.max(1, math.floor(tonumber(limit) or 20))) do
		local rec = Resolve(hits[i].id)
		out[#out + 1] = {
			id = hits[i].id,
			name = rec and rec.name or hits[i].key,
			quality = rec and rec.quality or nil,
			icon = rec and rec.icon or nil,
		}
	end
	return out
end

-- How well a folded name matches the parts: 1 when the name starts with a part, 2 when a word of it starts with one, 3 when
-- a part is inside a word, nil when no part is in the name. One pass of plain finds, no pattern and no allocation.
---@param key string folded name
---@param parts string[]
---@return integer|nil class
local function Classify(key, parts)
	local found, class = false, 3
	for i = 1, #parts do
		local part = parts[i]
		local at = string.find(key, part, 1, true)
		while at do
			found = true
			if at == 1 then
				return 1
			end
			if class > 2 and string.byte(key, at - 1) == 32 then
				class = 2
				break
			end
			at = string.find(key, part, at + 1, true)
		end
	end
	if not found then
		return nil
	end
	return class
end

--- True when a candidate (rank, key, id) comes before the entry `other` of the shortlist.
---@return boolean
local function Precedes(rank, key, id, other)
	if rank ~= other.rank then
		return rank < other.rank
	end
	if key ~= other.key then
		return key < other.key
	end
	return id < other.id
end

---@class AgioSellableOpts
---@field limit integer|nil the most hits kept (default 20)
---@field isKnown fun(id: integer): boolean|nil an item with a market price (sellable by definition)
---@field exclude fun(id: integer): boolean|nil an id left out (already in the list)
---@field extra table[]|nil browse index entries ({ id, name, folded|searchKey }) of names not stored yet

--- The items to offer for a search of the Buy lists: the stored items whose name contains the text (ItemMatch parts, folded
--- names), and the extra entries the caller has (a browse index: names known before they are stored). Every item that
--- shares a name is offered. Ranked: isKnown first (an item with a market price), then a name that starts with a part, then a
--- word of the name that starts with one, then the name (folded), then the id. Left out: an item excluded (opts.exclude),
--- and an item that is not proven sellable. The proof is a market price (isKnown), or a stored record whose bind type is
--- known and which the auction house takes (as IsAuctionable), with a name that is not one of the game's internal items. An
--- extra entry that is stored is left to the stored pass (when the name index is ready); an extra that is not stored needs the
--- market price. Nothing is requested.
--- Only the best `limit` hits are read (name, quality, icon); `total` counts every match after the exclusions.
---@param text string
---@param opts? { limit: integer|nil, isKnown: fun(id: integer): boolean|nil, exclude: fun(id: integer): boolean|nil, extra: table[]|nil }
---@return { id: integer, name: string, quality: integer|nil, icon: integer|nil }[] hits at most limit, best first
---@return integer total every match after the exclusions
function ItemCatalog.SearchSellable(text, opts)
	---@cast opts AgioSellableOpts|nil
	opts = opts or {}
	local limit = math.max(1, math.floor(tonumber(opts.limit) or 20))
	local isKnown, exclude, extra = opts.isKnown, opts.exclude, opts.extra
	local matcher = Agio.ItemMatch
	local useWide = matcher ~= nil and matcher.ParseWide ~= nil and matcher.ClassifyWideFolded ~= nil
	local parts = useWide and matcher.ParseWide(text) or (matcher and matcher.Parse(text) or {})
	if #parts == 0 then
		return {}, 0
	end
	ItemCatalog.BuildIndex()
	local index = indexState == "ready" and nameIndex or nil
	local items = Db().items
	local top, total = {}, 0

	-- Offers one matching id to the shortlist of the best `limit`. `src` is the extra entry of a name not stored (nil when
	-- stored). The shortlist is kept sorted; a candidate that does not beat its last entry is dropped without a table.
	local function Consider(id, class, key, src)
		if exclude and exclude(id) then
			return
		end
		local known = isKnown ~= nil and isKnown(id) == true
		local packed = items[id]
		if packed == nil and src == nil then
			return
		end
		if not known then
			local bindType = packed ~= nil and tonumber(PackedField(packed, BIND_FIELD)) or nil
			if bindType == nil or not AuctionableBind(bindType) or IsInternalName(key) then
				return
			end
		end
		total = total + 1
		local rank = (known and 0 or 4) + class
		local n = #top
		if n >= limit and not Precedes(rank, key, id, top[n]) then
			return
		end
		local lo, hi = 1, n + 1
		while lo < hi do
			local mid = math.floor((lo + hi) / 2)
			if Precedes(rank, key, id, top[mid]) then
				hi = mid
			else
				lo = mid + 1
			end
		end
		table.insert(top, lo, { rank = rank, key = key, id = id, src = src })
		if #top > limit then
			top[#top] = nil
		end
	end

	local function ScanPass(allowFuzzy)
		if index then
			for key, lowest in pairs(index) do
				local class
				if useWide then
					class = matcher.ClassifyWideFolded(matcher.NormalizeWide(key), parts, allowFuzzy)
				else
					class = Classify(key, parts)
				end
				if class then
					Consider(lowest, class, key, nil)
					local more = nameMore and nameMore[key]
					if more then
						for i = 1, #more do
							Consider(more[i], class, key, nil)
						end
					end
				end
			end
		end
		if extra then
			for i = 1, #extra do
				local entry = extra[i]
				local id = entry.id
				if id and entry.name then
					local key = entry.folded or entry.searchKey or Fold(entry.name)
					local class = nil
					if key and key ~= "" then
						if useWide then
							class = matcher.ClassifyWideFolded(matcher.NormalizeWide(key), parts, allowFuzzy)
						else
							class = Classify(key, parts)
						end
					end
					if class and not (index and items[id] ~= nil) then
						Consider(id, class, key, entry)
					end
				end
			end
		end
	end
	ScanPass(false)
	if total == 0 and useWide and parts.hasFuzzy then
		ScanPass(true)
	end

	local out = {}
	for i = 1, #top do
		local e = top[i]
		local packed = items[e.id]
		if packed ~= nil then
			local rec = Unpack(packed)
			out[i] = { id = e.id, name = rec.name or e.key, quality = rec.quality, icon = rec.icon }
		else
			out[i] = { id = e.id, name = e.src.name, quality = nil, icon = nil }
		end
	end
	return out, total
end

-- ---------------------------------------------------------------------------
-- Stored-name lookup for the item finder (Agio.UI.ItemFinder). Reads only stored records: nothing is requested here.
-- ---------------------------------------------------------------------------

--- True when the item's record is stored (its name is known). Never requests the item.
---@param source any itemID, "i:<id>" key or link
---@return boolean
function ItemCatalog.IsStored(source)
	local id = ToId(source)
	return id ~= nil and Db().items[id] ~= nil
end

-- ---------------------------------------------------------------------------
-- Login and client events
-- ---------------------------------------------------------------------------

--- Raw keys of the items the player has: every character's stored inventory (Agio.Inventory) and the accounting items.
---@return any[]
local function OwnedRaws()
	local raws = {}
	if Agio.Inventory and type(Agio.Inventory.GetTotals) == "function" then
		for key in pairs(Agio.Inventory.GetTotals({ scope = "account" })) do
			raws[#raws + 1] = key
		end
	end
	return raws
end

--- Login: the name index is built from the stored records, the items the player has are queued for a throttled request,
--- and a stored name in another client language is logged. Nothing else is requested at login.
function ItemCatalog.AutoStart()
	ItemCatalog.BuildIndex()
	if LocaleStale() then
		Agio.Log("info", LOG, "locale.stale", "Stored item names are in another language: they keep it",
			{ from = Db().locale, to = CurrentLocale() })
	end
	local raws = OwnedRaws()
	local queued = 0
	for i = 1, #raws do
		if ItemCatalog.Seed(raws[i]) then
			queued = queued + 1
		end
	end
	Agio.Log("info", LOG, "seed.login", "Items the player has queued for the catalog", { candidates = #raws, queued = queued })
end

--- Test hook: stores a record as StoreRecord does (the name index follows). Records are stored by the client's answer only.
---@param id integer
---@param rec table the fields of ItemCatalog.Get
function ItemCatalog.StoreForTests(id, rec)
	StoreRecord(id, rec)
end

--- Test hook: forgets the session state of this module (requests, seeds, index). It does not touch the saved table.
function ItemCatalog.ResetForTests()
	jobs, jobScheduled = {}, false
	ResetIndex()
	ResetRequests()
end

if Agio.Events then
	if Agio.Events.RegisterWoWEvent then
		Agio.Events.RegisterWoWEvent("ITEM_DATA_LOAD_RESULT", function(_, itemID, success)
			ItemCatalog.OnItemDataLoadResult(itemID, success)
		end)
	end
end

if Agio.OnReady then
	Agio.OnReady(function()
		ItemCatalog.AutoStart()
	end)
end

return ItemCatalog
