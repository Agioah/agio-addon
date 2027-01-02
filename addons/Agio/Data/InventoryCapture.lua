local Agio = _G.Agio or {}
_G.Agio = Agio

-- Capture of the logged-in character's owned stock (bags, reagent bag, bank, reagent bank, mailbox attachments, owned
-- auctions) into Agio.Inventory. Reads client data only, never a price. Each source has one job at a
-- time: a trigger while the job waits is ignored; a trigger while it reads sets one follow-up read. Reads are rate
-- limited (one per 2 s), debounced (0.5 s), chunked per bag (C_Timer.After(0) steps; inline when C_Timer is absent, as
-- in the offline tests), and the bank, mail and auction reads wait out combat (the bag read does not).
-- While the logged-in character is unknown the read is postponed
-- (RETRY_SEC, at most MAX_RETRIES times). Every timer callback runs through Agio.SafeCall, and an error releases the
-- source (Release), so a source never stays waiting or running. Spec: docs/spec/01-CORE-API.md, section 3.

local Capture = {}
Agio.InventoryCapture = Capture

local LOG = "inventory"
local DEBOUNCE_SEC = 0.5
local REREAD_SEC = 2
local RETRY_SEC = 2
local MAX_RETRIES = 5
local DEFAULT_ATTACHMENTS = 16
local MAIL_BATCH_SIZE = 10

local states = {}          -- source -> { waiting, waitToken, running, dirty, lastAt, retries }
local deferred = {}        -- source -> true, requested in combat
local bankOpen = false
local mailOpen = false
local mailSession = 0
local jobCounter = 0

local function NowClock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function Secret(value)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(value) == true
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function After(delay, fn)
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(delay, fn)
	else
		fn()
	end
end

local function StateOf(source)
	local st = states[source]
	if not st then
		st = { waiting = false, waitToken = 0, running = false, dirty = false, lastAt = nil, retries = 0, givenUp = false,
			bankRetries = 0 }
		states[source] = st
	end
	return st
end

--- Registry key and guid of the logged-in character, or nil while the client has not reported it (or the read fails:
--- SafeCall logs that error).
---@return string|nil key, string|nil guid
local function CurrentCharacter()
	local chars = Agio.Characters
	if not chars or type(chars.GetCurrentKey) ~= "function" or type(chars.GetCurrent) ~= "function" then
		return nil, nil
	end
	local ok, key, guid = Agio.SafeCall(LOG, "capture.character", function()
		local me = chars.GetCurrent()
		return chars.GetCurrentKey(), me.guid
	end)
	if not ok then
		return nil, nil
	end
	return key, guid
end

-- ---------------------------------------------------------------------------
-- Job: the items collected by one read
-- ---------------------------------------------------------------------------

local function MarkIncomplete(job, reason)
	if job.complete then
		job.complete = false
		Agio.Log("warn", LOG, "source_skipped", "Inventory source is partial", { source = job.source, reason = reason }, nil, job.op)
	end
end

local function Abort(job, reason)
	job.aborted = true
	Agio.Log("warn", LOG, "source_skipped", "Inventory source not read", { source = job.source, reason = reason }, nil, job.op)
end

-- Adds one stack. Secret values are dropped and make the source partial. The item budget keeps the first
-- Inventory.BUDGET distinct items and makes the rest partial.
local function AddItem(job, itemID, stackCount)
	if Secret(itemID) or Secret(stackCount) then
		MarkIncomplete(job, "secret_value")
		return
	end
	if itemID == nil then
		return
	end
	local id = tonumber(itemID)
	local n = tonumber(stackCount) or 1
	if not id or id <= 0 or n <= 0 then
		return
	end
	id = math.floor(id)
	if job.items[id] == nil then
		if job.distinct >= Agio.Inventory.BUDGET then
			MarkIncomplete(job, "over_budget")
			return
		end
		job.distinct = job.distinct + 1
		job.items[id] = 0
	end
	job.items[id] = job.items[id] + math.floor(n)
end

-- ---------------------------------------------------------------------------
-- Readers (one step per container)
-- ---------------------------------------------------------------------------

local function ReadContainer(job, bag)
	local api = Agio.AH and Agio.AH.Api
	if not api then
		Abort(job, "not_readable")
		return 0
	end
	local slots = tonumber(api.GetContainerNumSlots(bag)) or 0
	for slot = 1, slots do
		local info = api.GetContainerItemInfo(bag, slot)
		if info then
			AddItem(job, info.itemID, info.stackCount)
		end
	end
	return slots
end

-- The container index of a name in Enum.BagIndex, or nil when this client has no such index (guarded, never an error).
---@param name string
---@return number|nil
local function BagIndexOf(name)
	local enumIndex = type(_G.Enum) == "table" and _G.Enum.BagIndex or nil
	local value = enumIndex and enumIndex[name] or nil
	if type(value) == "number" then
		return value
	end
	return nil
end

-- One debug decision line per container name and session (the bags are read on every BAG_UPDATE, so a line per read
-- would flood the log): the client has no index for this container, so the read does without it.
local noted = {}

local function NoteUnavailable(name)
	if noted[name] then
		return
	end
	noted[name] = true
	Agio.Log("debug", LOG, "container_unavailable", "Inventory container index not on this client", {
		container = name, reason = "no_index",
	})
end

-- Backpack and bag slots 0..LastBagIndex, and the reagent bag (Enum.BagIndex.ReagentBag). The reagent bag is read as
-- its own step only when the range does not already reach it, so no container is read twice.
local function BagSteps(job)
	local api = Agio.AH and Agio.AH.Api
	if not api or not api.CanReadBags() then
		Abort(job, "not_readable")
		return {}
	end
	local steps = {}
	local last = api.LastBagIndex()
	for bag = 0, last do
		steps[#steps + 1] = function(j) ReadContainer(j, bag) end
	end
	local reagentBag = BagIndexOf("ReagentBag")
	if reagentBag == nil then
		NoteUnavailable("ReagentBag")
	elseif reagentBag > last then
		steps[#steps + 1] = function(j) ReadContainer(j, reagentBag) end
	end
	return steps
end

-- The bank. A client with Enum.BagIndex.CharacterBankTab_1 has character bank tabs instead of the old containers:
-- every existing CharacterBankTab_n index is read as its own step, and never an AccountBankTab_n. A tab that is not
-- purchased has 0 slots and is simply empty; when every tab reports 0 slots the data is not ready yet (the read writes no
-- snapshot and retries). A client without those names keeps the old path: the bank container (BANK_CONTAINER, -1), the
-- purchased bank bags (Enum.BagIndex.BankBag_1 onward) and the reagent bank (Enum.BagIndex.Reagentbank).
local function BankSteps(job)
	local api = Agio.AH and Agio.AH.Api
	if not api or not api.CanReadBags() then
		Abort(job, "not_readable")
		return {}
	end
	local steps = {}
	if BagIndexOf("CharacterBankTab_1") ~= nil then
		job.characterBankTabs = true
		job.bankHasSlots = false
		for i = 1, 9 do
			local bag = BagIndexOf("CharacterBankTab_" .. i)
			if bag ~= nil then
				steps[#steps + 1] = function(j)
					local slots = ReadContainer(j, bag)
					if slots > 0 then
						j.bankHasSlots = true
					end
				end
			end
		end
		return steps
	end
	steps[#steps + 1] = function(j) ReadContainer(j, _G.BANK_CONTAINER or -1) end
	local enumIndex = type(_G.Enum) == "table" and _G.Enum.BagIndex or nil
	local first = enumIndex and enumIndex.BankBag_1
	local reagentBank = BagIndexOf("Reagentbank")
	if reagentBank == nil then
		NoteUnavailable("Reagentbank")
	else
		steps[#steps + 1] = function(j) ReadContainer(j, reagentBank) end
	end
	local count = _G.NUM_BANKBAGSLOTS
	if type(first) == "number" and type(count) == "number" then
		for i = 0, count - 1 do
			local bag = first + i
			steps[#steps + 1] = function(j) ReadContainer(j, bag) end
		end
	else
		steps[#steps + 1] = function(j) MarkIncomplete(j, "not_readable") end
	end
	return steps
end

-- Reads one batch of inbox mails (up to MAIL_BATCH_SIZE per tick) so a full 50-mail scan does not stall one frame.
local function ReadMailBatch(j, firstIndex, lastIndex, maxAttachments)
	if not mailOpen or j.mailSession ~= mailSession then
		Abort(j, "mail_closed")
		return
	end
	local curNum = tonumber((_G.GetInboxNumItems())) or 0
	local limit = math.min(lastIndex, curNum)
	for i = firstIndex, limit do
		local hasItem = select(8, _G.GetInboxHeaderInfo(i))
		if hasItem then
			local expected = (type(hasItem) == "number" and hasItem > 0) and math.floor(hasItem) or nil
			local found = 0
			for k = 1, maxAttachments do
				local _, itemID, _, count = _G.GetInboxItem(i, k)
				if itemID ~= nil then
					found = found + 1
					AddItem(j, itemID, count)
					if expected and found >= expected then
						break
					end
				elseif not expected then
					break
				end
			end
		end
	end
end

-- The inbox read is chunked in batches of MAIL_BATCH_SIZE mails per frame. Attachments only: gold and text are not items.
local function MailSteps(job)
	if type(_G.GetInboxNumItems) ~= "function" or type(_G.GetInboxHeaderInfo) ~= "function"
		or type(_G.GetInboxItem) ~= "function" then
		Abort(job, "not_readable")
		return {}
	end
	local numItems, totalItems = _G.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	if totalItems > numItems then
		MarkIncomplete(job, "mail_over_page")
	end
	local maxAttachments = tonumber(_G.ATTACHMENTS_MAX_RECEIVED) or DEFAULT_ATTACHMENTS
	local steps = {}
	for firstIndex = 1, numItems, MAIL_BATCH_SIZE do
		local lastIndex = math.min(numItems, firstIndex + MAIL_BATCH_SIZE - 1)
		steps[#steps + 1] = function(j)
			ReadMailBatch(j, firstIndex, lastIndex, maxAttachments)
		end
	end
	return steps
end

-- Active auctions of the owned list (sold rows are gold waiting in the mailbox, not items).
local function AuctionSteps(job)
	local query = Agio.AH and Agio.AH.Query
	local api = Agio.AH and Agio.AH.Api
	if not query or not api or not api.CanReadOwnedAuctions() then
		Abort(job, "not_readable")
		return {}
	end
	return {
		function(j)
			for _, row in ipairs(query.GetOwnedList()) do
				if row.saleStatus == 0 then
					AddItem(j, row.itemId, row.qty)
				end
			end
		end,
	}
end

local STEP_BUILDERS = {
	bags = BagSteps, bank = BankSteps, mail = MailSteps, auction = AuctionSteps,
}

-- The reads that run in combat: they call no protected function (the bag read). The others wait for
-- PLAYER_REGEN_ENABLED.
local COMBAT_READS = { bags = true }

-- ---------------------------------------------------------------------------
-- Job lifecycle
-- ---------------------------------------------------------------------------

local RunSteps, Schedule

-- Frees a source after an error (SafeCall has logged it): the flags are cleared, so the next trigger starts a read,
-- and a trigger that arrived during the failed read is honoured.
local function Release(source)
	local st = StateOf(source)
	local redo = st.dirty
	st.waiting = false
	st.running = false
	st.dirty = false
	Agio.Log("warn", LOG, "released", "Inventory source released after an error", { source = source, redo = redo })
	if redo then
		Capture.Trigger(source)
	end
end

-- Validation of the captured bags and bank against the client's count (count_mismatch). The check runs once per bags
-- or bank capture of the logged-in character while the bank is open, and only after the bank was captured in this
-- opening: then both snapshots are current. It compares a sample of items and logs the number that differ.
local CHECK_SAMPLE = 25
local CHECK_EXAMPLES = 5
local bankCapturedThisOpen = false

local function CheckAgainstClient(job)
	local chars = Agio.Characters
	if not bankOpen or not bankCapturedThisOpen or not chars or type(chars.GetCurrentKey) ~= "function" then
		return
	end
	if job.charKey ~= chars.GetCurrentKey() then
		return
	end
	local checked, mismatches, examples = Agio.Inventory.CompareBagsBank(job.charKey, CHECK_SAMPLE, CHECK_EXAMPLES)
	if mismatches > 0 then
		Agio.Log("warn", LOG, "count_mismatch", "Captured bags and bank differ from the client count", {
			checked = checked, mismatches = mismatches, examples = examples,
		}, nil, job.op)
	else
		Agio.Log("debug", LOG, "count_match", "Captured bags and bank match the client count", { checked = checked }, nil, job.op)
	end
end

-- A character bank tab read where every tab reports 0 slots: the data can arrive after BANKFRAME_OPENED, so no snapshot
-- is written (a good one stays) and the read is tried again after RETRY_SEC, at most MAX_RETRIES times.
local function RetryBankNotReady(job)
	local st = StateOf(job.source)
	st.bankRetries = (st.bankRetries or 0) + 1
	if st.bankRetries > MAX_RETRIES then
		local attempts = st.bankRetries - 1
		st.bankRetries = 0
		Agio.Log("warn", LOG, "source_skipped", "Inventory read given up", {
			source = job.source, reason = "bank_not_ready", attempts = attempts,
		}, nil, job.op)
		return
	end
	Agio.Log("debug", LOG, "start_skipped", "Inventory read postponed", {
		source = job.source, reason = "bank_not_ready", retry = st.bankRetries,
	}, nil, job.op)
	Schedule(job.source, RETRY_SEC)
end

local function Finish(job)
	local st = StateOf(job.source)
	local duration = NowClock() - job.started
	st.running = false
	st.lastAt = NowClock()
	if job.source == "mail" and not job.aborted and (not mailOpen or job.mailSession ~= mailSession) then
		Abort(job, "mail_closed")
	end
	local bankNotReady = job.source == "bank" and job.characterBankTabs and not job.bankHasSlots and not job.aborted
	if bankNotReady then
		RetryBankNotReady(job)
	elseif not job.aborted then
		if job.source == "bank" then
			st.bankRetries = 0
		end
		local written = Agio.SafeCall(LOG, "capture.write." .. job.source, Agio.Inventory.WriteSource,
			job.charKey, job.source, job.items, job.complete, job.guid)
		if written then
			Agio.Log("debug", LOG, "capture", "Inventory source captured", {
				source = job.source, items = job.distinct, complete = job.complete, duration = duration,
			}, duration, job.op)
			if job.source == "bank" then
				bankCapturedThisOpen = true
			end
			if job.source == "bank" or job.source == "bags" then
				Agio.SafeCall(LOG, "capture.check", CheckAgainstClient, job)
			end
		end
	end
	if st.dirty then
		st.dirty = false
		Capture.Trigger(job.source)
	end
end

RunSteps = function(job, index)
	local step = job.steps[index]
	if not step then
		Finish(job)
		return
	end
	local ok = Agio.SafeCall(LOG, "capture.step." .. job.source, step, job)
	if not ok or job.aborted then
		job.aborted = true
		Finish(job)
		return
	end
	After(0, function()
		if not Agio.SafeCall(LOG, "capture.next." .. job.source, RunSteps, job, index + 1) then
			Release(job.source)
		end
	end)
end

-- The character is not known yet: the read waits RETRY_SEC and is tried again, at most MAX_RETRIES times, then given
-- up with a warning. A later trigger always starts a new read, and the character becoming known (CHARACTER_RESOLVED)
-- starts the reads that were given up.
local function Postpone(source, reason, identity)
	local st = StateOf(source)
	st.retries = st.retries + 1
	if st.retries > MAX_RETRIES then
		local attempts = st.retries - 1
		st.retries = 0
		st.givenUp = true
		Agio.Log("warn", LOG, "source_skipped", "Inventory read given up", {
			source = source, reason = reason, attempts = attempts,
			nameRead = identity.name, realmRead = identity.realm, guidRead = identity.guid,
		})
		return
	end
	-- Each retry is debug: a character that is not resolved yet retries every few seconds, and at info level these lines
	-- filled the log and pushed the sales out of it. Giving up stays a warning.
	Agio.Log("debug", LOG, "start_skipped", "Inventory read postponed", {
		source = source, reason = reason, retry = st.retries,
		nameRead = identity.name, realmRead = identity.realm, guidRead = identity.guid,
	})
	Schedule(source, RETRY_SEC)
end

local function Start(source)
	local st = StateOf(source)
	st.waiting = false
	if InCombat() and not COMBAT_READS[source] then
		deferred[source] = true
		Agio.Log("debug", LOG, "start_skipped", "Inventory read deferred until combat ends", {
			source = source, reason = "combat",
		})
		return
	end
	if source == "bank" and not bankOpen then
		Agio.Log("debug", LOG, "start_skipped", "Bank read skipped, the bank is closed", {
			source = source, reason = "bank_closed",
		})
		return
	end
	if source == "mail" and not mailOpen then
		Agio.Log("debug", LOG, "start_skipped", "Mail read skipped, the mailbox is closed", {
			source = source, reason = "mail_closed",
		})
		return
	end
	local builder = STEP_BUILDERS[source]
	if not builder then
		Agio.Log("warn", LOG, "start_skipped", "Unknown inventory source", { source = source, reason = "unknown_source" })
		return
	end
	local charKey, guid = CurrentCharacter()
	if not charKey then
		Postpone(source, "character_unknown", Agio.Characters.IdentityProbe())
		return
	end
	st.retries = 0
	st.givenUp = false
	jobCounter = jobCounter + 1
	local job = {
		source = source,
		charKey = charKey,
		guid = guid,
		items = {},
		distinct = 0,
		complete = true,
		aborted = false,
		mailSession = (source == "mail") and mailSession or nil,
		started = NowClock(),
		op = "inventory." .. source .. "." .. tostring(jobCounter),
	}
	st.running = true
	local ok, steps = Agio.SafeCall(LOG, "capture.build." .. source, builder, job)
	if not ok then
		job.aborted = true
		Finish(job)
		return
	end
	job.steps = steps or {}
	if job.aborted then
		Finish(job)
		return
	end
	RunSteps(job, 1)
end

-- Runs Start after delay seconds. A newer Schedule supersedes an earlier waiting timer via waitToken. A failing
-- Start releases the source.
Schedule = function(source, delay)
	local st = StateOf(source)
	st.waiting = true
	st.waitToken = (st.waitToken or 0) + 1
	local token = st.waitToken
	After(delay, function()
		if st.waitToken ~= token then
			return
		end
		if not Agio.SafeCall(LOG, "capture.start." .. source, Start, source) then
			Release(source)
		end
	end)
end

--- Requests a read of one source. For mail, a burst of triggers resets the debounce so active mailbox looting finishes
--- before scanning; other sources ignore triggers while waiting. A request during a read gives one follow-up read; the
--- delay keeps two reads at least REREAD_SEC apart.
---@param source string
function Capture.Trigger(source)
	local st = StateOf(source)
	if st.waiting then
		if source == "mail" and (st.retries or 0) == 0 then
			local delay = DEBOUNCE_SEC
			if st.lastAt then
				local wait = st.lastAt + REREAD_SEC - NowClock()
				if wait > delay then
					delay = wait
				end
			end
			Schedule(source, delay)
		end
		return
	end
	if st.running then
		st.dirty = true
		return
	end
	local delay = DEBOUNCE_SEC
	if st.lastAt then
		local wait = st.lastAt + REREAD_SEC - NowClock()
		if wait > delay then
			delay = wait
		end
	end
	Schedule(source, delay)
end

-- ---------------------------------------------------------------------------
-- Client events
-- ---------------------------------------------------------------------------

local function On(event, fn)
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		Agio.Events.RegisterWoWEvent(event, function()
			Agio.SafeCall(LOG, "event." .. event, fn)
		end)
	end
end

On("PLAYER_LOGIN", function()
	Capture.Trigger("bags")
end)
On("PLAYER_ENTERING_WORLD", function()
	Capture.Trigger("bags")
end)
-- BAG_UPDATE is listened to together with BAG_UPDATE_DELAYED, so a container update is never missed when the delayed
-- event does not follow it. The debounce of Trigger merges the two into one read.
local function OnBagUpdate()
	Capture.Trigger("bags")
	if bankOpen then
		Capture.Trigger("bank")
	end
end
On("BAG_UPDATE", OnBagUpdate)
On("BAG_UPDATE_DELAYED", OnBagUpdate)
On("BANKFRAME_OPENED", function()
	bankOpen = true
	bankCapturedThisOpen = false
	StateOf("bank").bankRetries = 0
	Capture.Trigger("bank")
end)
On("PLAYERBANKSLOTS_CHANGED", function()
	if bankOpen then
		Capture.Trigger("bank")
	end
end)
On("BANKFRAME_CLOSED", function()
	bankOpen = false
	bankCapturedThisOpen = false
	local st = states["bank"]
	if st then
		st.bankRetries = 0
	end
end)
On("MAIL_SHOW", function()
	mailOpen = true
end)
On("MAIL_INBOX_UPDATE", function()
	if mailOpen then
		Capture.Trigger("mail")
	end
end)
On("MAIL_CLOSED", function()
	mailOpen = false
	mailSession = mailSession + 1
	deferred["mail"] = nil
	local st = states["mail"]
	if st then
		st.dirty = false
		if st.waiting then
			st.waiting = false
			st.waitToken = (st.waitToken or 0) + 1
		end
	end
end)
On("OWNED_AUCTIONS_UPDATED", function()
	Capture.Trigger("auction")
end)
On("AUCTION_CANCELED", function()
	Capture.Trigger("auction")
end)
On("PLAYER_REGEN_ENABLED", function()
	local pending = {}
	for source in pairs(deferred) do
		pending[#pending + 1] = source
	end
	deferred = {}
	table.sort(pending)
	for _, source in ipairs(pending) do
		Capture.Trigger(source)
	end
end)

-- The logged-in character became known: the reads given up while it was unknown start again.
local function OnCharacterResolved()
	local given = {}
	for source, st in pairs(states) do
		if st.givenUp then
			given[#given + 1] = source
		end
	end
	table.sort(given)
	for _, source in ipairs(given) do
		StateOf(source).givenUp = false
		Capture.Trigger(source)
	end
end
if Agio.Events and Agio.Events.On and Agio.Characters and Agio.Characters.RESOLVED_EVENT then
	Agio.Events.On(Agio.Characters.RESOLVED_EVENT, function()
		Agio.SafeCall(LOG, "event.characterResolved", OnCharacterResolved)
	end)
end

local function ScanContainerIDs(out, bag)
	local api = Agio.AH and Agio.AH.Api
	if not api then
		return
	end
	local slots = tonumber(api.GetContainerNumSlots(bag)) or 0
	for slot = 1, slots do
		local info = api.GetContainerItemInfo(bag, slot)
		if info and not Secret(info.itemID) then
			local id = tonumber(info.itemID)
			if id and id > 0 then
				out[math.floor(id)] = true
			end
		end
	end
end

--- Adds item IDs currently held in live bags (and open bank) into `out[itemID] = true` so Inventory.GetTotals sees
--- newly looted items before the next debounced snapshot runs.
---@param out table<number, boolean>
---@param includeBags boolean
---@param includeBank boolean
function Capture.AddLiveItemIDs(out, includeBags, includeBank)
	local api = Agio.AH and Agio.AH.Api
	if type(out) ~= "table" or not api or not api.CanReadBags() then
		return
	end
	if includeBags then
		local last = api.LastBagIndex()
		for bag = 0, last do
			ScanContainerIDs(out, bag)
		end
		local reagentBag = BagIndexOf("ReagentBag")
		if reagentBag ~= nil and reagentBag > last then
			ScanContainerIDs(out, reagentBag)
		end
	end
	if includeBank and bankOpen then
		if BagIndexOf("CharacterBankTab_1") ~= nil then
			for i = 1, 9 do
				local bag = BagIndexOf("CharacterBankTab_" .. i)
				if bag ~= nil then
					ScanContainerIDs(out, bag)
				end
			end
			return
		end
		ScanContainerIDs(out, _G.BANK_CONTAINER or -1)
		local reagentBank = BagIndexOf("Reagentbank")
		if reagentBank ~= nil then
			ScanContainerIDs(out, reagentBank)
		end
		local enumIndex = type(_G.Enum) == "table" and _G.Enum.BagIndex or nil
		local first = enumIndex and enumIndex.BankBag_1
		local count = _G.NUM_BANKBAGSLOTS
		if type(first) == "number" and type(count) == "number" then
			for i = 0, count - 1 do
				ScanContainerIDs(out, first + i)
			end
		end
	end
end

--- Reads one live bag slot's container info (shared core reader for modules that verify an exact slot).
---@param bag number
---@param slot number
---@return ContainerItemInfo|nil
function Capture.ReadBagSlot(bag, slot)
	local cont = _G.C_Container
	if not (cont and type(cont.GetContainerItemInfo) == "function") then
		return nil
	end
	local ok, slotInfo = Agio.SafeCall(LOG, "slot.read", cont.GetContainerItemInfo, bag, slot)
	if not (ok and type(slotInfo) == "table" and type(slotInfo.itemID) == "number") then
		return nil
	end
	return slotInfo
end

--- Forgets the scheduling state (tests).
function Capture.ResetForTests()
	states = {}
	deferred = {}
	noted = {}
	bankOpen = false
	bankCapturedThisOpen = false
	mailOpen = false
	mailSession = 0
end

return Capture
