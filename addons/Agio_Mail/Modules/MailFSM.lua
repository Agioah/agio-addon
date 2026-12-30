local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local MailFSM = {}
Agio.MODULES.MailFSM = MailFSM

local DEFAULT_THROTTLE_SEC = 0.25 -- the pause between send batches (mailThrottleSec); Open All and the take queue have none
local SEND_ACK_TIMEOUT_SEC = 5.0
local ATTACHMENTS_MAX_SEND = 12
-- Every take (an Open All flight or a queued take) is judged by its own mail. A call with no judgement for one period
-- (TAKE_WATCHDOG_SEC) is judged again by its stable key; after TAKE_SILENCE_MAX silent periods it is skipped. The happy path
-- has no timer: the next call goes out as soon as the previous one is confirmed.
local TAKE_WATCHDOG_SEC = 1.0
local TAKE_SILENCE_MAX = 2
-- A call waits while C_Mail.IsCommandPending() is true: polled every COMMAND_POLL_SEC, for at most COMMAND_WAIT_MAX_SEC.
local COMMAND_POLL_SEC = 0.05
local COMMAND_WAIT_MAX_SEC = 5.0
local DB_ERROR_BACKOFF_SEC = 1.5 -- wait before the retry of a take after a client database error
local DB_ERROR_RETRY_MAX = 3 -- retries of one mail after client database errors; the next error skips it
-- The mailbox shows one page of mails at a time: a full page of this size cannot load more by a refresh (the inbox is not
-- refreshed for it, see MailFSM.GetRefreshState).
local INBOX_PAGE_SIZE = 50

MailFSM._api = Agio.MODULES.MailApi.MakeDefault()
local HistoryModule

function MailFSM.ResetAPI()
	MailFSM._api = Agio.MODULES.MailApi.MakeDefault()
end

-- FSM runtime state
local state = "IDLE"
local opKind = "idle" -- "idle" | "open" | "send"
local openMode = "all" -- "all" | "gold"
local runToken = 0
local opSeq = 0
local currentOpId = nil
local callbackFn = nil

-- Open-all counters & guards
-- Mails the run gave up on, counted per exact identity (ExactSigAt). Identical mails are separate mails: a block takes one
-- copy of an identity, never its identical twins (see BlockIdentity and BlockedSlots).
local blockedCount = {}
local activeTarget = nil -- the Open All flight: its call stays outstanding until judged (see StartFlight)
local openedCount = 0 -- mails Open All finished with (a mail with gold and items counts once, when its items are taken or it is empty)
local goldCollected = 0
local skippedCount = 0
local noRoomSkips = 0 -- mails skipped in this run because their items do not fit; one bags-full notice when the run ends
local mailboxOpen = false -- the mailbox is open (MAIL_SHOW to MAIL_CLOSED): the inbox refresh is a player action of that session
local refreshCheck = nil -- the refresh the player asked for, until the inbox update that answers it (its result is logged there)
local lastReason = nil
-- Take items queue: FIFO entries, see the take queue block below. Memory only: it lives while the mailbox is open.
local takeQueue = {}
local lastIds = nil -- exact identity of each inbox slot at the last re-anchor of the queue (see ReanchorQueue); nil: none
local bagsFullFn = nil -- the panel's warning for the bags-full notice (MailFSM.SetBagsFullCallback)
local dbErrorFn = nil -- the panel's notice for a mail skipped after client database errors (MailFSM.SetDatabaseErrorCallback)
local lastSendAt = nil -- client time of the last take call (the spacing of the calls is logged)
local openPattern = nil -- kept nil: the Buzón search is a view filter and never restricts a take
local openAllNoticeFn = nil -- the panel's notices of the pass (MailFSM.SetOpenAllNoticeCallback)
local passList = nil -- the eligible mails of the running pass, highest index first (nil: the next pass is not scanned yet)
local passPos = 0 -- entries of passList already started
local runStartedAt = 0 -- client time the Open All run started (the run summary)
local runCalls = 0 -- take calls the run sent
local itemsTaken = 0 -- attachments the run took (approximate: see TakenSinceSend)

-- Bulk-send state
local sendDest = nil
local sendSubject = nil
local sendBatches = nil
local sendBatchDests = nil -- per-batch destination for a multi-alt plan (nil: all use sendDest)
local sendBatchMoney = nil -- per-batch copper for a multi-alt plan (nil: sendMoneyCopper on sendMoneyBatch)
local sendBatchIndex = 0
local sentBatches = 0
local sendMoneyCopper = 0 -- gold attached to one batch (0 = none)
local sendMoneyBatch = 0 -- the batch index that carries sendMoneyCopper
local sendAckStartedAt = 0
local sendDoneFn = nil
local runDoneFn = nil -- the panel's record of a finished Open All run (MailFSM.SetRunDoneCallback)
local readerTake = nil -- the reader's last single item take: its snapshot before the call, recorded by the next inbox update

local POSTAGE_FALLBACK_COPPER = 30
local READER_MAX_ATTACHMENTS = 16

local function Now()
	return tonumber(MailFSM._api.GetTime()) or 0
end

local function GetThrottleSec()
	local v = Agio.db and tonumber(Agio.db.mailThrottleSec) or DEFAULT_THROTTLE_SEC
	if v < 0.05 then
		v = DEFAULT_THROTTLE_SEC
	end
	return v
end

local function NextOpId(prefix)
	opSeq = opSeq + 1
	return prefix .. "-" .. tostring(opSeq)
end

-- Whole days left: the client recomputes daysLeft as a fraction on every inbox update, so a raw value would change the
-- signature of every mail between a take and its judgement (and nothing would ever be confirmed).
local function DayOf(daysLeft)
	local d = tonumber(daysLeft)
	if not d then
		return ""
	end
	return tostring(math.floor(d))
end

local function BuildMailSig(sender, subject, money, hasItem, daysLeft)
	return table.concat({
		tostring(sender or ""),
		tostring(subject or ""),
		tostring(math.floor(tonumber(money) or 0)),
		tostring(math.floor(tonumber(hasItem) or 0)),
		DayOf(daysLeft),
	}, "|")
end

-- Identity of a mail that does not change when its gold or attachments are taken: the reader follows it with this.
local function BuildStableKey(sender, subject, daysLeft)
	return table.concat({
		tostring(sender or ""),
		tostring(subject or ""),
		DayOf(daysLeft),
	}, "|")
end

-- An auction mail. The client's invoice comes first: "seller" (sold), "buyer" (won) and "seller_temp_invoice" (sale
-- pending). Expired, outbid and cancelled mails carry no invoice, so their subject decides (the client's auction texts,
-- owned by the core, Core/AuctionMail.lua). The sender is an optional extra signal and is never required.
local function IsAuctionMailHeader(sender, subject, invoiceType)
	if invoiceType == "seller" or invoiceType == "buyer" or invoiceType == "seller_temp_invoice" then
		return true
	end
	return Agio.AuctionMail.IsSubject(subject) or Agio.AuctionMail.IsSender(sender)
end

-- The search text of a leftover FSM search entry, or nil when it is blank (the shared Agio.ItemMatch parser).
---@param pattern any
---@return string|nil
local function ActivePattern(pattern)
	if type(pattern) ~= "string" then
		return nil
	end
	local ItemMatch = Agio.ItemMatch
	local parts = ItemMatch and ItemMatch.Parse(pattern) or {}
	if #parts == 0 then
		return nil
	end
	return pattern
end

---@param link any
---@return string|nil
local function ExtractNameFromLink(link)
	if type(link) ~= "string" then
		return nil
	end
	return link:match("%[(.-)%]")
end

local function LastBagIndex()
	local fn = MailFSM._api and MailFSM._api.LastBagIndex
	local last = (type(fn) == "function" and fn()) or _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
	return Agio.Client.LastBagIndex(last)
end

local function HasFreeBagSlot()
	local totalFree = 0
	for bag = 0, LastBagIndex() do
		local freeSlots, bagType = MailFSM._api.GetContainerNumFreeSlots(bag)
		local f = tonumber(freeSlots) or 0
		if f > 0 and (bagType == nil or bagType == 0) then
			totalFree = totalFree + f
		end
	end
	return totalFree > 0, totalFree
end

-- Room for the items of one mail. Forward-declared here, defined after ReadAttachments (see MailHasRoom below).
local MailHasRoom
local HeaderAt
local MatchingSlot -- the first attachment whose name matches a search pattern (defined with the attachment helpers)
-- Exact identity of a mail and the queue's slot resolution (defined after HeaderAt, see the identity block there).
local ExactSigAt
local InboxIds
local ShiftedHints
local ResolveQueueSlots

-- True when an existing partial stack of this item has room for count more. An unknown stack limit (or an item that
-- does not stack) counts as no room: the client's own refusal then pauses the pass through UI_ERROR_MESSAGE.
local function StackRoomFor(itemID, count)
	if type(itemID) ~= "number" then
		return false
	end
	local _, _, _, _, _, _, _, stackLimit = MailFSM._api.GetItemInfo(itemID)
	local maxStack = tonumber(stackLimit)
	if not maxStack or maxStack <= 1 then
		return false
	end
	local room = 0
	for bag = 0, LastBagIndex() do
		local numSlots = tonumber(MailFSM._api.GetContainerNumSlots(bag)) or 0
		for slot = 1, numSlots do
			local info = MailFSM._api.GetContainerItemInfo(bag, slot)
			if type(info) == "table" and info.itemID == itemID and not info.isLocked then
				room = room + math.max(0, maxStack - (tonumber(info.stackCount) or 0))
			end
		end
	end
	return room >= count
end

local function Notify()
	if type(callbackFn) ~= "function" then
		return
	end
	Agio.SafeCall("mail", "fsm.callback", callbackFn, MailFSM.GetState())
end

local function SetState(newState, reason)
	local prev = state
	state = newState
	if reason ~= nil then
		lastReason = reason
	end
	if prev ~= newState then
		Agio.Log("debug", "mail", "fsm.transition", prev .. " -> " .. newState, {
			kind = opKind,
			mode = openMode,
			reason = reason,
		}, nil, currentOpId)
	end
	Notify()
end

local function Schedule(delay, fn)
	local token = runToken
	MailFSM._api.After(delay, function()
		if token ~= runToken then
			return
		end
		Agio.SafeCall("mail", "fsm.timer", fn)
	end)
end

-- The client's command gate and refresh gate. A build without the API reads as "no command pending" and "refresh allowed".
local function CommandPending()
	local api = MailFSM._api.IsCommandPending
	return type(api) == "function" and api() == true
end

---@return boolean canCheck, number secondsUntilAllowed
local function CanCheckInbox()
	local api = MailFSM._api.CanCheckInbox
	if type(api) ~= "function" then
		return true, 0
	end
	local canCheck, secondsUntilAllowed = api()
	return canCheck == true, tonumber(secondsUntilAllowed) or 0
end

local function SetOpeningAll(on)
	local api = MailFSM._api.SetOpeningAll
	if type(api) == "function" then
		api(on == true)
	end
end

-- Runs a client call that takes mail (fn(...)) between the two bracket events, which mute the client's take hooks of the
-- accounting: the caller has captured the take before (CaptureTake), so the mail is recorded once.
local function CallWithoutHooks(fn, ...)
	local EV = Agio.Contracts.EVENTS
	Agio.Events.Emit(EV.MAIL_CLIENT_CALL_BEGIN)
	local ok, err = pcall(fn, ...)
	Agio.Events.Emit(EV.MAIL_CLIENT_CALL_END)
	if not ok then
		error(err, 0)
	end
end

-- The accounting capture of a take, read before its call (the mail is still at its index).
local function CaptureTake(index)
	Agio.Events.Emit(Agio.Contracts.EVENTS.MAIL_TAKE_CAPTURE, index)
end

-- Whether an Open All pass in this mode takes a mail with this gold and item count (no COD is checked by the caller).
-- "all" takes any mail with gold or items; "gold" takes only the gold of a mail that has gold, and never its items.
---@param mode string "all" | "gold"
---@param money number
---@param hasItem number
---@return boolean
local function MailMatchesMode(mode, money, hasItem)
	if mode == "gold" then
		return money > 0
	end
	return money > 0 or hasItem > 0
end

-- Open All's view of visible mail i: its exact identity (ExactSigAt), gold and items when the pass takes it (no COD), else nil.
-- The gold and item modes take a mail with gold or items. A search pass takes a mail only for an attachment its pattern matches,
-- never gold: the slot of that attachment is returned too. The scan, the count at the start of a pass and the pending marks use it.
---@param i number
---@return string|nil sig, number|nil money, number|nil items, number|nil slot
local function OpenAllSigAt(i)
	local _, _, sender, subject, money, cod, daysLeft, hasItem = MailFSM._api.GetInboxHeaderInfo(i)
	local m = math.max(0, math.floor(tonumber(money) or 0))
	local c = math.max(0, math.floor(tonumber(cod) or 0))
	local hi = math.max(0, math.floor(tonumber(hasItem) or 0))
	if c > 0 then
		return nil
	end
	if not MailMatchesMode(openMode, m, hi) then
		return nil
	end
	return ExactSigAt(i), m, hi
end

-- Records that the run gave up on one mail of this identity (a stall, a refusal, a skip). Only one copy is blocked: its identical
-- twins stay eligible, and a twin is never skipped for a mail that was not the one refused.
---@param sig string|nil exact identity of the mail (ExactSigAt); nil does nothing
local function BlockIdentity(sig)
	if type(sig) == "string" and sig ~= "" then
		blockedCount[sig] = (blockedCount[sig] or 0) + 1
	end
end

-- The slots the run has given up on, among the eligible slots (sigs[i] is the identity of slot i, false when not eligible). Per
-- identity, the highest blockedCount occurrences are blocked: a pass visits the highest slot first, so the refused copy is the
-- highest one of its identity still in the inbox, and identical copies below it are taken.
---@param sigs table identity per slot, false when not eligible
---@param count number slots in the inbox
---@return table blocked slot -> true
local function BlockedSlots(sigs, count)
	local blocked = {}
	local seen = {}
	for i = count, 1, -1 do
		local sig = sigs[i]
		if sig then
			local k = (seen[sig] or 0) + 1
			seen[sig] = k
			if k <= (blockedCount[sig] or 0) then
				blocked[i] = true
			end
		end
	end
	return blocked
end

-- The visible mails the running Open All still has to process: eligible and not skipped. Read live, so a mail that a
-- reload adds during the pass counts at once. Zero when no pass runs.
---@return number
local function OpenAllPending()
	if opKind ~= "open" then
		return 0
	end
	local count = tonumber((MailFSM._api.GetInboxNumItems())) or 0
	local sigs = {}
	for i = 1, count do
		sigs[i] = OpenAllSigAt(i) or false
	end
	local blocked = BlockedSlots(sigs, count)
	local n = 0
	for i = 1, count do
		if sigs[i] and not blocked[i] then
			n = n + 1
		end
	end
	-- The flight in progress is still pending until its take is judged, even when the client has already emptied its mail.
	if activeTarget then
		local idx = MailFSM.FindMailByStableKey(activeTarget.key, activeTarget.index)
		if not idx or OpenAllSigAt(idx) == nil then
			n = n + 1
		end
	end
	return n
end

-- Whether the FSM is busy: a send run, an Open All pass, a take in flight or a take waiting in the queue. Every door that
-- starts a send (Send, SendPlan) and the panel's Enviar lock use this one test.
---@return boolean
function MailFSM.IsBusy()
	return (opKind == "send" and state ~= "IDLE") or opKind == "open" or activeTarget ~= nil or #takeQueue > 0
end

---@param fn function|nil
function MailFSM.SetCallback(fn)
	callbackFn = (type(fn) == "function") and fn or nil
end

---@return table
function MailFSM.GetState()
	local numItems, totalItems = MailFSM._api.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	local pending = OpenAllPending()
	return {
		kind = opKind,
		state = state,
		mode = openMode,
		opened = openedCount,
		goldCollected = goldCollected,
		skipped = skippedCount,
		-- The pass total: the mails it finished (opened or skipped) plus the ones still pending now.
		eligible = openedCount + skippedCount + pending,
		remaining = pending,
		visible = numItems,
		total = totalItems,
		queued = #takeQueue,
		batchIndex = sendBatchIndex,
		batchTotal = (type(sendBatches) == "table") and #sendBatches or 0,
		sentBatches = sentBatches,
		dest = sendDest,
		reason = lastReason,
	}
end

--- The inbox refresh of the mailbox (the button beside the search box). `missing` is the mails the server holds that the inbox
--- does not show (total - visible). `needed` says a refresh can bring them: some are missing and the inbox is not a full page
--- of INBOX_PAGE_SIZE mails, which would not load more. `allowed` is what the client says about a refresh now, and
--- `secondsLeft` the seconds until it allows one (0 when it does).
---@return { needed: boolean, allowed: boolean, secondsLeft: integer, missing: integer }
function MailFSM.GetRefreshState()
	local numItems, totalItems = MailFSM._api.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	local missing = math.max(0, totalItems - numItems)
	local allowed, secondsUntil = CanCheckInbox()
	return {
		needed = missing > 0 and numItems < INBOX_PAGE_SIZE,
		allowed = allowed,
		secondsLeft = allowed and 0 or math.ceil(secondsUntil),
		missing = missing,
	}
end

--- Refreshes the inbox once, on the player's click of the refresh button: one CheckInbox, and nothing else calls it. Returns
--- true, or false and the reason: closed (the mailbox is not open), busy (an Open All pass, a queued take or a send runs) or
--- cooldown (the client does not allow a refresh yet). The result is logged with the next inbox update.
---@return boolean ok
---@return string|nil reason
function MailFSM.RefreshInbox()
	if not mailboxOpen then
		return false, "closed"
	end
	if MailFSM.IsBusy() then
		return false, "busy"
	end
	local allowed = CanCheckInbox()
	if not allowed then
		return false, "cooldown"
	end
	local numItems, totalItems = MailFSM._api.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	refreshCheck = { visible = numItems, total = totalItems, at = Now() }
	Agio.Log("info", "mail", "fsm.refresh.start", "Inbox refresh started", { visible = numItems, total = totalItems }, nil, currentOpId)
	MailFSM._api.CheckInbox()
	return true, nil
end

---@return string|true|nil
-- The identity GetSummary uses for Open All's pending marks: the exact identity only while the run has blocked a mail (it reads
-- the attachments); otherwise any eligible mail is pending, and a plain marker saves the reads.
local function OpenSigOf(i)
	if next(blockedCount) == nil then
		return true
	end
	return ExactSigAt(i)
end

---@param pattern string|nil the inbox search: each visible mail gets searchMatch (a matching attachment, no COD)
---@return table
function MailFSM.GetSummary(pattern)
	local search = ActivePattern(pattern)
	local numItems, totalItems = MailFSM._api.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	local totalGold = 0
	local ahSalesCount = 0
	local ahSalesGold = 0
	local eligibleAll = 0
	local eligibleGold = 0
	local items = {}
	local keyOf = {} -- stable key of each inbox slot, for the queued marks below
	local openSigs = {} -- Open All's identity of each slot (false when the pass does not take it), for the pending marks
	local takeable = {} -- slot holds gold or items and no COD: the mails a queued entry can take
	-- Open All's pending mails: while a pass runs, every mail it still has to process (eligible and not skipped).
	local openRunning = opKind == "open" and state ~= "IDLE"
	for i = 1, numItems do
		local _, _, sender, subject, money, cod, daysLeft, hasItem = MailFSM._api.GetInboxHeaderInfo(i)
		local m = math.max(0, math.floor(tonumber(money) or 0))
		local c = math.max(0, math.floor(tonumber(cod) or 0))
		local hi = math.max(0, math.floor(tonumber(hasItem) or 0))
		local invType = MailFSM._api.GetInboxInvoiceInfo(i)
		local isAh = IsAuctionMailHeader(sender, subject, invType)
		local isSale = (invType == "seller")
		keyOf[i] = BuildStableKey(sender, subject, daysLeft)
		takeable[i] = (c == 0 and (m > 0 or hi > 0))
		if c == 0 then
			totalGold = totalGold + m
			if isSale then
				ahSalesCount = ahSalesCount + 1
				ahSalesGold = ahSalesGold + m
			end
			if m > 0 or hi > 0 then
				eligibleAll = eligibleAll + 1
				if m > 0 then
					eligibleGold = eligibleGold + 1
				end
			end
		end

		local openSig = nil
		local searchMatch = nil
		local openSlot = nil
		if openRunning and c == 0 then
			if openPattern then
				if hi > 0 then
					openSlot = MatchingSlot(i, openPattern, hi)
					if openSlot then
						openSig = OpenSigOf(i)
					end
				end
			elseif MailMatchesMode(openMode, m, hi) then
				openSig = OpenSigOf(i)
			end
		end
		openSigs[i] = openSig or false
		if search and c == 0 and hi > 0 then
			if openRunning and openPattern == search then
				searchMatch = (openSlot ~= nil)
			else
				searchMatch = MatchingSlot(i, search, hi) ~= nil
			end
		end
		if HistoryModule() then
			HistoryModule().Observe(keyOf[i], sender or "", subject or "")
		end
		items[#items + 1] = {
			index = i,
			stableKey = keyOf[i],
			sender = sender or "",
			subject = subject or "",
			money = m,
			cod = c,
			daysLeft = tonumber(daysLeft) or 0,
			hasItem = hi,
			invoiceType = invType,
			isAh = isAh,
			isSale = isSale,
			queued = false,
			pending = false, -- set below, once the identity of every slot is known (see BlockedSlots)
			searchMatch = searchMatch,
		}
	end
	local blockedSlots = BlockedSlots(openSigs, numItems)
	for i = 1, #items do
		items[i].pending = openSigs[i] ~= false and not blockedSlots[i]
	end

	-- The mail of the flight in progress stays pending until its take is judged, even when the client has already emptied it.
	if openRunning and activeTarget and activeTarget.awaiting then
		for i = 1, #items do
			if keyOf[i] == activeTarget.key and not items[i].pending then
				items[i].pending = true
				break
			end
		end
	end

	-- What an entry takes in slot i: its key, and gold or items (or a matching attachment for a search entry).
	local function EntryHolds(i, entry)
		if not takeable[i] or keyOf[i] ~= entry.key then
			return false
		end
		if entry.pattern then
			return MatchingSlot(i, entry.pattern, items[i] and items[i].hasItem or nil) ~= nil
		end
		return true
	end

	-- A queued entry marks the slot its exact identity resolves to (ResolveQueueSlots, in queue order), with the hints moved by
	-- the inbox shift since the last re-anchor. Identical mails each get their own mark. The head of a take in flight whose mail
	-- has not been judged yet keeps its mark on the slot its shifted hint gives, while that slot still holds its key.
	if #takeQueue > 0 then
		local ids = InboxIds(numItems)
		local hints = {}
		for e = 1, #takeQueue do
			hints[e] = takeQueue[e].hint or 1
		end
		local shifted = ShiftedHints(lastIds, ids, hints)
		local slots = ResolveQueueSlots(takeQueue, shifted, numItems, function(i)
			return ids[i]
		end, EntryHolds)
		for e = 1, #takeQueue do
			if slots[e] then
				items[slots[e]].queued = true
			end
		end
		local head = takeQueue[1]
		local at = shifted[1]
		if head.inFlight and not slots[1] and items[at] and EntryHolds(at, head) and not items[at].queued then
			items[at].queued = true
		end
	end

	return {
		numItems = numItems,
		totalItems = totalItems,
		totalGold = totalGold,
		ahSalesCount = ahSalesCount,
		ahSalesGold = ahSalesGold,
		eligibleAll = eligibleAll,
		eligibleGold = eligibleGold,
		items = items,
	}
end

-- Forward declarations of the take queue and of the Open All run (defined below).
local TryAdvanceQueue
local ContentCount
local ContentIndexOf
local FingerprintTag
local QueueRetry
local ConfirmFlight, StallFlight, Advance, FlightSend, FlightWatchdog, FlightSilence
local GOLD_PATH, LOOT_PATH, PATTERN_PATH

---@param reason string|nil
function MailFSM.Stop(reason)
	local wasActive = (state ~= "IDLE")
	local prevKind = opKind
	runToken = runToken + 1
	-- A take still unconfirmed when the operation stops is dropped with it (logged: its answer is no longer waited for).
	if activeTarget and not activeTarget.dbPending then
		Agio.Log("warn", "mail", "mail.take.unconfirmed", "Operation stopped with a take still unconfirmed", {
			fingerprint = activeTarget.tag,
			attempt = activeTarget.attempt,
		}, nil, currentOpId)
	end
	activeTarget = nil
	passList = nil
	passPos = 0
	sendBatches = nil
	sendBatchDests = nil
	sendBatchMoney = nil
	sendBatchIndex = 0
	sendMoneyCopper = 0
	sendMoneyBatch = 0
	sendAckStartedAt = 0
	opKind = "idle"
	SetState("IDLE", reason or "stopped")
	if wasActive then
		Agio.Log("info", "mail", "fsm.stop", "Mail FSM stopped", {
			kind = prevKind,
			reason = reason or "stopped",
			opened = openedCount,
			goldCollected = goldCollected,
			skipped = skippedCount,
			sentBatches = sentBatches,
		}, nil, currentOpId)
	end
	if prevKind == "open" then
		local durationMs = math.floor((Now() - runStartedAt) * 1000 + 0.5)
		local processed = openedCount + skippedCount
		Agio.Log("info", "mail", "mail.run.summary", "Open All run summary", {
			reason = reason or "stopped",
			mails = openedCount,
			gold = goldCollected,
			items = itemsTaken,
			skipped = skippedCount,
			calls = runCalls,
			durationMs = durationMs,
			avgMsPerMail = (processed > 0) and math.floor(durationMs / processed + 0.5) or 0,
		}, nil, currentOpId)
		if type(runDoneFn) == "function" then
			Agio.SafeCall("mail", "fsm.runDone", runDoneFn, {
				mode = openMode,
				mails = openedCount,
				gold = goldCollected,
				reason = reason or "stopped",
			})
		end
		SetOpeningAll(false)
	end
	-- A queued take starts as soon as the FSM is idle. The queue is not a timer: this is a state change.
	TryAdvanceQueue()
end

-- A mail whose items do not fit in the bags is skipped for the rest of the run: it is blocked, counted as skipped and its
-- gold (when it had any) was taken before. The run goes on with the next mail; the bags-full notice waits for the end.
---@param sig string|nil exact identity of the mail (ExactSigAt)
---@param index number inbox slot of the mail
---@param source string open_all | client
local function SkipNoRoom(sig, index, source)
	BlockIdentity(sig)
	skippedCount = skippedCount + 1
	noRoomSkips = noRoomSkips + 1
	Agio.Log("warn", "mail", "fsm.skipNoRoom", "Skipped mail: its items do not fit in the bags", {
		source = source,
		index = index,
		fingerprint = FingerprintTag(sig),
		skipped = skippedCount,
	}, nil, currentOpId)
end

-- The one bags-full notice of a run: raised once when the run ends and at least one mail was skipped for lack of room. It
-- logs the outcome of the run. Returns true when it raised the notice.
---@param source string open_all | queue
---@return boolean
local function ReportNoRoom(source)
	if noRoomSkips == 0 then
		return false
	end
	local _, freeSlots = HasFreeBagSlot()
	noRoomSkips = 0
	Agio.Log("warn", "mail", "fsm.bagsFull", "Bags full: mails with items that do not fit were skipped", {
		source = source,
		opened = openedCount,
		skipped = skippedCount,
		goldCollected = goldCollected,
		freeSlots = freeSlots,
	}, nil, currentOpId)
	lastReason = "bags_full"
	if type(bagsFullFn) == "function" then
		Agio.SafeCall("mail", "fsm.bagsFullNotice", bagsFullFn, { source = source })
	end
	Notify()
	return true
end

-- The pass has nothing left to take. It ends with the bags-full stop when a mail was skipped for lack of room, else as done.
local function FinishOpenAll()
	if ReportNoRoom("open_all") then
		MailFSM.Stop("bags_full")
		return
	end
	MailFSM.Stop("done")
end

-- A notice of the running pass for the panel (MailFSM.SetOpenAllNoticeCallback): reason more_left (the server holds mails
-- the loaded ones do not cover).
---@param reason string
---@param info table
local function NotifyOpenAll(reason, info)
	if type(openAllNoticeFn) ~= "function" then
		return
	end
	info.reason = reason
	Agio.SafeCall("mail", "fsm.openAllNotice", openAllNoticeFn, info)
end

-- Forward declarations for the Open All run (defined with the run below).
local StepPass
local StepSendBatch

-- =========================================================================
-- Mail reader: the panel shows one mail and acts on it through these functions only.
-- Actions run only while the FSM is IDLE and the take queue is empty (the FSM owns the inbox during Open All and sends).
-- Each action returns true, or false and a reason: busy | no_mail | stale | cod | no_item | bags_full | not_empty |
-- duplicate. Take all is the exception: it queues while an operation runs (QueueTakeItems).
-- =========================================================================

-- Short stable tag of a fingerprint for logs. The fingerprint holds the sender and subject, which never go to logs.
---@param sig string|nil
---@return string
FingerprintTag = function(sig)
	local h = 5381
	local s = tostring(sig or "")
	for i = 1, #s do
		h = (h * 33 + s:byte(i)) % 4294967296
	end
	return string.format("%08x", h)
end

local function InboxCount()
	return tonumber((MailFSM._api.GetInboxNumItems())) or 0
end

---@param index any
---@return boolean
local function ValidIndex(index)
	return type(index) == "number" and index >= 1 and index == math.floor(index) and index <= InboxCount()
end

-- Header of one mail (no body, no attachments). Nil when the index holds no mail.
---@param index number
---@return table|nil
HeaderAt = function(index)
	local _, _, sender, subject, money, cod, daysLeft, hasItem = MailFSM._api.GetInboxHeaderInfo(index)
	if sender == nil and subject == nil and money == nil then
		return nil
	end
	local m = math.max(0, math.floor(tonumber(money) or 0))
	local c = math.max(0, math.floor(tonumber(cod) or 0))
	local hi = math.max(0, math.floor(tonumber(hasItem) or 0))
	return {
		index = index,
		sender = sender or "",
		subject = subject or "",
		money = m,
		cod = c,
		daysLeft = tonumber(daysLeft) or 0,
		hasItem = hi,
		fingerprint = BuildMailSig(sender, subject, m, hi, daysLeft),
		stableKey = BuildStableKey(sender, subject, daysLeft),
	}
end

-- ===== Exact identity of a mail (the take queue follows a mail by it, never by its key alone) =====
-- The identity holds everything a take depends on: the header fingerprint (sender, subject, gold, COD, item count, whole days
-- left) and each attachment (itemID and count, in slot order). Mails with the same identity are interchangeable; a mail with
-- another identity is never taken for a queued entry.

-- Exact identity of the mail at this index, or nil when the index holds no mail or it is a COD mail (never taken).
---@param index number
---@param h table|nil header from HeaderAt (read here when nil)
---@return string|nil
ExactSigAt = function(index, h)
	h = h or HeaderAt(index)
	if not h or h.cod > 0 then
		return nil
	end
	local parts = { h.fingerprint }
	local seen = 0
	for slot = 1, READER_MAX_ATTACHMENTS do
		local name, itemID, _, count = MailFSM._api.GetInboxItem(index, slot)
		if name ~= nil or itemID ~= nil then
			seen = seen + 1
			parts[#parts + 1] = tostring(itemID or name) .. "x" .. tostring(math.max(1, math.floor(tonumber(count) or 1)))
			if h.hasItem > 0 and seen >= h.hasItem then
				break
			end
		end
	end
	return table.concat(parts, "|")
end

-- The exact identity of every slot 1..count: false for a slot with none (COD or no mail).
---@param count number
---@return table
InboxIds = function(count)
	local ids = {}
	for i = 1, count do
		ids[i] = ExactSigAt(i) or false
	end
	return ids
end

-- How many mails of the inbox have this exact identity (ExactSigAt), whatever they hold.
---@param sig string
---@return number
local function InboxIdentityCount(sig)
	local n = 0
	for i = 1, InboxCount() do
		if ExactSigAt(i) == sig then
			n = n + 1
		end
	end
	return n
end

-- Maps the slots of an old inbox listing to the slots of the same mails in a new one: a longest common subsequence of the
-- identities, so the mails that stay keep their order and identical mails pair in order. A slot whose mail changed or left
-- has no pair and is absent from the map.
---@param old table|nil identities of the old listing (nil: no listing)
---@param new table identities of the new listing
---@return table map old slot -> new slot
local function ShiftMap(old, new)
	local map = {}
	if type(old) ~= "table" or #old == 0 or #new == 0 then
		return map
	end
	local n, m = #old, #new
	-- dp[i][j]: the common length of old[i..n] and new[j..m]
	local dp = {}
	for i = 0, n + 1 do
		dp[i] = {}
		for j = 0, m + 1 do
			dp[i][j] = 0
		end
	end
	for i = n, 1, -1 do
		for j = m, 1, -1 do
			local best = dp[i + 1][j]
			if dp[i][j + 1] > best then
				best = dp[i][j + 1]
			end
			if old[i] and old[i] == new[j] and dp[i + 1][j + 1] + 1 > best then
				best = dp[i + 1][j + 1] + 1
			end
			dp[i][j] = best
		end
	end
	local i, j = 1, 1
	while i <= n and j <= m do
		if old[i] and old[i] == new[j] and dp[i][j] == dp[i + 1][j + 1] + 1 then
			map[i] = j
			i = i + 1
			j = j + 1
		elseif dp[i + 1][j] >= dp[i][j + 1] then
			i = i + 1
		else
			j = j + 1
		end
	end
	return map
end

-- The hints moved to the new listing: a hint whose mail is found in the new listing follows it, the others keep their slot.
---@param oldIds table|nil
---@param newIds table
---@param hints table number[] one per entry
---@return table number[]
ShiftedHints = function(oldIds, newIds, hints)
	local map = ShiftMap(oldIds, newIds)
	local out = {}
	for e = 1, #hints do
		local old = hints[e]
		out[e] = (old and map[old]) or old
	end
	return out
end

-- Resolves the queued entries (in queue order) to inbox slots. An entry takes the unclaimed slot whose identity equals its
-- ident, that holds what it takes (holds), and that is nearest to its hint; a slot is never claimed twice, so identical queued
-- mails each take a distinct slot. An entry with no such slot resolves to false: its mail is not in the inbox any more.
-- An entry whose call is awaiting its judgement claims nothing: the call may have changed or removed its mail, and its ident
-- would then match an identical look-alike that is not the queued mail. Its hint is the slot its mail moved to (the shift).
---@param entries table[] each with ident (its exact identity), inFlight, awaiting and pattern
---@param hints table number[] the slot to search from, per entry
---@param count number slots in the inbox
---@param sigOf fun(slot: number): string|false
---@param holds fun(slot: number, entry: table): boolean
---@return table slots slot or false, per entry
ResolveQueueSlots = function(entries, hints, count, sigOf, holds)
	local claimed = {}
	local slots = {}
	for e = 1, #entries do
		local entry = entries[e]
		local near = hints[e] or 1
		---@type integer|false
		local best = false
		---@type integer|nil
		local bestDist = nil
		local claims = not (entry.inFlight and entry.awaiting)
		for i = 1, claims and count or 0 do
			local ident = sigOf(i)
			if ident and ident == entry.ident and not claimed[i] and holds(i, entry) then
				local dist = math.abs(i - near)
				if bestDist == nil or dist < bestDist then
					best, bestDist = i, dist
				end
			end
		end
		if best then
			claimed[best] = true
		end
		slots[e] = best
	end
	return slots
end

---@param index number
---@param slot number
---@return boolean
local function SlotOccupied(index, slot)
	local name, itemID = MailFSM._api.GetInboxItem(index, slot)
	return name ~= nil or itemID ~= nil
end

---@param index number
---@param expectedCount number|nil known numeric attachment count from GetInboxHeaderInfo
---@return number|nil
local function AttachmentTarget(index, expectedCount)
	if expectedCount ~= nil then
		if type(expectedCount) == "number" and expectedCount > 0 then
			return math.floor(expectedCount)
		end
		return nil
	end
	local rawHas = select(8, MailFSM._api.GetInboxHeaderInfo(index))
	if type(rawHas) == "number" and rawHas > 0 then
		return math.floor(rawHas)
	end
	return nil
end

---@param index number
---@param expectedCount number|nil
---@return table[] attachments of the occupied slots 1..READER_MAX_ATTACHMENTS
local function ReadAttachments(index, expectedCount)
	local target = AttachmentTarget(index, expectedCount)
	local out = {}
	for slot = 1, READER_MAX_ATTACHMENTS do
		local name, itemID, icon, count = MailFSM._api.GetInboxItem(index, slot)
		if name ~= nil or itemID ~= nil then
			out[#out + 1] = {
				slot = slot,
				itemID = itemID,
				name = (type(name) == "string") and name or "",
				count = math.max(1, math.floor(tonumber(count) or 1)),
				icon = icon,
				link = MailFSM._api.GetInboxItemLink(index, slot),
			}
			if target and #out >= target then
				break
			end
		end
	end
	return out
end

-- ===== Buzón history snapshots (Modules/MailHistory.lua) =====
-- A snapshot records the sender, subject, gold and attachments of one letter before a take call. After its confirmation
-- the difference with the letter's state gives what was actually taken, which the history merges per stable letter key.
HistoryModule = function()
	return Agio.MODULES and Agio.MODULES.MailHistory or nil
end

local function HistorySnapshot(index, h)
	local H = HistoryModule()
	if not H or not h then
		return nil
	end
	local inv = nil
	if type(MailFSM._api.GetInboxInvoiceInfo) == "function" then
		inv = MailFSM._api.GetInboxInvoiceInfo(index)
	end
	local isAh = IsAuctionMailHeader(h.sender, h.subject, inv)
	local system = H.IsSystemMail(h.sender, h.subject, isAh, inv)
	local items = {}
	for _, a in ipairs(ReadAttachments(index, h.hasItem)) do
		items[#items + 1] = { itemID = a.itemID, name = a.name, count = a.count }
	end
	local text = nil
	if not system and type(MailFSM._api.GetInboxText) == "function" then
		local ok, body = pcall(MailFSM._api.GetInboxText, index)
		if ok and type(body) == "string" and body ~= "" then
			text = body
		end
	end
	return {
		key = h.stableKey,
		meta = { from = h.sender, subj = h.subject, text = text, system = system },
		money = h.money,
		items = items,
	}
end

local function HistoryCurrent(key, hint)
	local idx = MailFSM.FindMailByStableKey(key, hint)
	if not idx then
		return nil
	end
	local h = HeaderAt(idx)
	if not h then
		return nil
	end
	return HistorySnapshot(idx, h)
end

local function HistoryItemCounts(items)
	local map = {}
	for i = 1, #(items or {}) do
		local it = items[i]
		local key = it.itemID ~= nil and ("i:" .. tostring(it.itemID)) or ("n:" .. tostring(it.name or ""))
		local row = map[key]
		if not row then
			row = { itemID = it.itemID, name = it.name, count = 0 }
			map[key] = row
		end
		row.count = row.count + (tonumber(it.count) or 0)
	end
	return map
end

local function RecordHistorySnapshot(before, current, skip)
	if not before or skip then
		return
	end
	local H = HistoryModule()
	if not H then
		return
	end
	local goldBefore = tonumber(before.money) or 0
	local goldAfter = current and (tonumber(current.money) or 0) or 0
	local takenGold = math.max(0, goldBefore - goldAfter)
	local takenItems = {}
	local startCounts = HistoryItemCounts(before.items)
	local endCounts = HistoryItemCounts(current and current.items or {})
	for key, row in pairs(startCounts) do
		local after = endCounts[key]
		local left = after and (tonumber(after.count) or 0) or 0
		local delta = row.count - left
		if delta > 0 then
			takenItems[#takenItems + 1] = { itemID = row.itemID, name = row.name, count = delta }
		end
	end
	if takenGold > 0 or #takenItems > 0 then
		Agio.SafeCall("mail", "history.record", function()
			H.RecordTake(before.key, before.meta, takenGold, takenItems)
		end)
	end
end

-- A take dropped without a judgement (stalled, its window closed, the mailbox closed) is recorded from the inbox as it is now.
-- A mail that can no longer be read gives no reading of what was taken, so nothing is recorded for it.
---@param before table|nil the snapshot taken before the call
---@param key string the stable key of the mail
---@param hint number|nil the mail's last known index
local function RecordDroppedSnapshot(before, key, hint)
	if not before then
		return
	end
	local current = HistoryCurrent(key, hint)
	RecordHistorySnapshot(before, current, current == nil)
end

-- The name of an item for a search: the name the client gives (an attachment or a bag item), else the name in its link,
-- else the core item catalog, else the client's item cache. Nil when none gives a name, so an unnamed item never matches.
---@param name any
---@param link any
---@param itemID any
---@return string|nil
local function ItemNameOf(name, link, itemID)
	if type(name) == "string" and name ~= "" then
		return name
	end
	local fromLink = ExtractNameFromLink(link)
	if type(fromLink) == "string" and fromLink ~= "" then
		return fromLink
	end
	if itemID then
		local rec = Agio.ItemCatalog and Agio.ItemCatalog.Get(itemID)
		if rec and type(rec.name) == "string" and rec.name ~= "" then
			return rec.name
		end
		local giName = MailFSM._api.GetItemInfo(itemID)
		if type(giName) == "string" and giName ~= "" then
			return giName
		end
	end
	return nil
end

-- The attachments of the mail whose item name matches the shared item search (Agio.ItemMatch), in slot order.
---@param index number
---@param pattern string
---@param expectedCount number|nil
---@return table[]
local function MatchingAttachments(index, pattern, expectedCount)
	local ItemMatch = Agio.ItemMatch
	local parts = ItemMatch and ItemMatch.Parse(pattern) or {}
	local target = AttachmentTarget(index, expectedCount)
	local out = {}
	local seen = 0
	for slot = 1, READER_MAX_ATTACHMENTS do
		local name, itemID, icon, count = MailFSM._api.GetInboxItem(index, slot)
		if name ~= nil or itemID ~= nil then
			seen = seen + 1
			local link = (type(name) ~= "string" or name == "") and MailFSM._api.GetInboxItemLink(index, slot) or nil
			local resolved = ItemNameOf(name, link, itemID)
			if resolved and ItemMatch and ItemMatch.Matches(resolved, parts) then
				out[#out + 1] = {
					slot = slot,
					itemID = itemID,
					name = (type(name) == "string") and name or "",
					count = math.max(1, math.floor(tonumber(count) or 1)),
					icon = icon,
					link = link,
				}
			end
			if target and seen >= target then
				break
			end
		end
	end
	return out
end

MatchingSlot = function(index, pattern, expectedCount)
	local ItemMatch = Agio.ItemMatch
	local parts = ItemMatch and ItemMatch.Parse(pattern) or {}
	local target = AttachmentTarget(index, expectedCount)
	local seen = 0
	for slot = 1, READER_MAX_ATTACHMENTS do
		local name, itemID = MailFSM._api.GetInboxItem(index, slot)
		if name ~= nil or itemID ~= nil then
			seen = seen + 1
			local link = (type(name) ~= "string" or name == "") and MailFSM._api.GetInboxItemLink(index, slot) or nil
			local resolved = ItemNameOf(name, link, itemID)
			if resolved and ItemMatch and ItemMatch.Matches(resolved, parts) then
				return slot
			end
			if target and seen >= target then
				return nil
			end
		end
	end
	return nil
end

-- True when the items of the mail have room: a free bag slot, or every attachment stacks into a partial stack. For a search
-- (pattern), only the matching attachments count.
MailHasRoom = function(index, pattern, expectedCount)
	local hasFree = HasFreeBagSlot()
	if hasFree then
		return true
	end
	local atts = pattern and MatchingAttachments(index, pattern, expectedCount) or ReadAttachments(index, expectedCount)
	if #atts == 0 then
		return false
	end
	for _, a in ipairs(atts) do
		if not StackRoomFor(a.itemID, a.count) then
			return false
		end
	end
	return true
end

---@param index number
---@return table|nil mail, string|nil reason
function MailFSM.ReadMail(index)
	if not ValidIndex(index) then
		return nil, "no_mail"
	end
	local h = HeaderAt(index)
	if not h then
		return nil, "no_mail"
	end
	local body = MailFSM._api.GetInboxText(index)
	if type(body) ~= "string" or body == "" then
		body = nil
	end
	local invType = MailFSM._api.GetInboxInvoiceInfo(index)
	if HistoryModule() then
		HistoryModule().Observe(h.stableKey, h.sender, h.subject, body)
	end
	return {
		index = index,
		sender = h.sender,
		subject = h.subject,
		body = body,
		money = h.money,
		cod = h.cod,
		daysLeft = h.daysLeft,
		hasItem = h.hasItem,
		isAh = IsAuctionMailHeader(h.sender, h.subject, invType),
		isSale = (invType == "seller"),
		invoiceType = invType,
		fingerprint = h.fingerprint,
		stableKey = h.stableKey,
		attachments = ReadAttachments(index, h.hasItem),
	}, nil
end

-- Index of the mail with this stable key (sender, subject, days left): the one closest to nearIndex when several
-- identical mails exist. Taking gold or items does not change the key, so the reader keeps following its mail.
---@param key string stableKey of ReadMail
---@param nearIndex number|nil
---@return number|nil
function MailFSM.FindMailByStableKey(key, nearIndex)
	if type(key) ~= "string" or key == "" then
		return nil
	end
	local near = tonumber(nearIndex) or 1
	local best, bestDist = nil, nil
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and h.stableKey == key then
			local dist = math.abs(i - near)
			if bestDist == nil or dist < bestDist then
				best, bestDist = i, dist
			end
		end
	end
	return best
end

---@param sig string
---@return number|nil index of the first mail with this fingerprint
function MailFSM.FindMailByFingerprint(sig)
	if type(sig) ~= "string" or sig == "" then
		return nil
	end
	local count = InboxCount()
	for i = 1, count do
		local h = HeaderAt(i)
		if h and h.fingerprint == sig then
			return i
		end
	end
	return nil
end

-- Whether the mail at this index has an attachment that a search pattern matches (never a COD mail: it is not taken).
---@param index number
---@param pattern string|nil
---@return boolean
function MailFSM.MailMatchesSearch(index, pattern)
	pattern = ActivePattern(pattern)
	if not pattern or not ValidIndex(index) then
		return false
	end
	local h = HeaderAt(index)
	if not h or h.cod > 0 then
		return false
	end
	return MatchingSlot(index, pattern, h.hasItem) ~= nil
end

-- The item names of the attachments of the mail at this index, for the Buzón search (read only: nothing is taken). A name
-- the client does not give is read from the item's link or the catalog (ItemNameOf); an unnamed item is left out.
---@param index number
---@return string[]
function MailFSM.AttachmentNames(index)
	local out = {}
	local h = ValidIndex(index) and HeaderAt(index) or nil
	if not h then
		return out
	end
	for _, a in ipairs(ReadAttachments(index, h.hasItem)) do
		local resolved = ItemNameOf(a.name, a.link, a.itemID)
		if resolved then
			out[#out + 1] = resolved
		end
	end
	return out
end

-- Checks the FSM is idle, the take queue is empty and the index holds a mail. Returns the header, or nil and the reason.
---@param index number
---@return table|nil, string|nil
local function ReaderGate(index, key)
	if state ~= "IDLE" or #takeQueue > 0 or activeTarget ~= nil then
		return nil, "busy"
	end
	if not ValidIndex(index) then
		return nil, "no_mail"
	end
	local h = HeaderAt(index)
	if not h then
		return nil, "no_mail"
	end
	-- The index may hold another mail after an inbox shift: the reader's mail must still be the one at this index.
	if key ~= nil and h.stableKey ~= key then
		return nil, "stale"
	end
	return h, nil
end

---@param evt string
---@param msg string
---@param h table header from ReaderGate
---@param extra table
---@param started number Now() when the client call started
local function LogReaderAction(evt, msg, h, extra, started)
	local data = {
		index = h.index,
		fingerprint = FingerprintTag(h.fingerprint),
		money = h.money,
	}
	for k, v in pairs(extra) do
		data[k] = v
	end
	Agio.Log("info", "mail", evt, msg, data, (Now() - started) * 1000, nil)
end

---@param index number
---@param slot number attachment slot 1..12
---@return boolean, string|nil
function MailFSM.ReadTakeItem(index, slot, key)
	local h, reason = ReaderGate(index, key)
	if not h then
		return false, reason
	end
	if h.cod > 0 then
		return false, "cod"
	end
	if type(slot) ~= "number" or slot < 1 or slot > READER_MAX_ATTACHMENTS or slot ~= math.floor(slot) or not SlotOccupied(index, slot) then
		return false, "no_item"
	end
	if not HasFreeBagSlot() then
		return false, "bags_full"
	end
	local started = Now()
	local attachments = #ReadAttachments(index, h.hasItem)
	-- The 7-day history records what this take gave: the mail as it is now is the baseline, the next inbox update the reading.
	readerTake = { before = HistorySnapshot(index, h), key = h.stableKey, hint = index }
	CaptureTake(index)
	CallWithoutHooks(MailFSM._api.TakeInboxItem, index, slot)
	LogReaderAction("read.take", "Took an item from mail", h, { kind = "item", slot = slot, attachments = attachments }, started)
	return true, nil
end

---@param index number
---@return boolean, string|nil
function MailFSM.ReadDelete(index, key)
	-- Refused unless the mail at this index is the reader's mail and is empty right now (live reads, no stale copy).
	local function Refuse(reason, h)
		Agio.Log("warn", "mail", "mail.read.delete.refused", "Delete refused: the mail is not the reader's empty mail", {
			index = index,
			reason = reason,
			money = h and h.money or nil,
			hasItem = h and h.hasItem or nil,
		}, nil, currentOpId)
		return false, reason
	end
	local h, reason = ReaderGate(index, key)
	if not h then
		return Refuse(reason, nil)
	end
	if h.cod > 0 then
		return Refuse("cod", h)
	end
	local attachments = #ReadAttachments(index, h.hasItem)
	if h.money > 0 or h.hasItem > 0 or attachments > 0 then
		return Refuse("not_empty", h)
	end
	local started = Now()
	MailFSM._api.DeleteInboxItem(index)
	LogReaderAction("read.delete", "Deleted empty mail", h, { attachments = 0 }, started)
	return true, nil
end

-- =========================================================================
-- Take items queue, the watchdog and the bags-full skips.
-- An entry is one mail. It is identified by its exact identity (ExactSigAt: sender, subject, gold, item count, days left and
-- each attachment), taken when it is queued, so a look-alike mail with another identity is never taken for it. Identical
-- mails are interchangeable: each queued mail is its own entry and claims its own slot (ResolveQueueSlots). The position
-- hint of an entry is re-anchored after every inbox change (ReanchorQueue), so an index shift (a mail left, a new mail
-- arrived) never sends a take to another mail.
-- The head is the entry in flight when inFlight is set. A take sent from the reader is the head too. Memory only: it lives
-- while the mailbox is open (see ClearQueue). Only client events (MAIL_SUCCESS, CLOSE_INBOX_ITEM, MAIL_INBOX_UPDATE), the
-- watchdog, the FSM going IDLE, a click and the user's Stop move it on. Each call waits while the client has a command
-- pending (C_Mail.IsCommandPending), and an entry is judged only while its call is awaited.
-- =========================================================================

-- The watchdog of the head (TAKE_WATCHDOG_SEC, the same as an Open All take): a take with no judgement for one period is
-- judged again by its key; a take that is still silent is sent again once, then it stalls. Each entry also has a call budget.
local QUEUE_RETRY_MAX = 1
local OnWatchdog
local StartTake
local PollHead
local QueueAdvance

-- Whether the mail at this index holds what an entry takes: gold or items (never COD), or for a search entry an attachment
-- whose name matches its pattern. A search takes no gold.
---@param h table header of the mail
---@param index number
---@param pattern string|nil
---@return boolean
local function HoldsTake(h, index, pattern)
	if h.cod > 0 then
		return false
	end
	if pattern then
		return MatchingSlot(index, pattern, h.hasItem) ~= nil
	end
	return h.money > 0 or h.hasItem > 0
end

-- Mails with this exact identity that still hold what an entry with this pattern takes (see HoldsTake).
---@param sig string
---@param pattern string|nil
---@return number
local function IdentityCount(sig, pattern)
	local n = 0
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and HoldsTake(h, i, pattern) and ExactSigAt(i, h) == sig then
			n = n + 1
		end
	end
	return n
end

-- The holds test of a queued entry for a slot: the mail there holds what the entry takes (see HoldsTake).
---@param i number
---@param entry table
---@return boolean
local function EntryHoldsAt(i, entry)
	local h = HeaderAt(i)
	return h ~= nil and HoldsTake(h, i, entry.pattern)
end

-- Mails with this stable key that still hold what an entry takes (see HoldsTake).
ContentCount = function(key, pattern)
	local n = 0
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and h.stableKey == key and HoldsTake(h, i, pattern) then
			n = n + 1
		end
	end
	return n
end

-- Mails with this stable key, whatever they hold: a mail that leaves the inbox is no longer counted.
local function KeyCount(key)
	local n = 0
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and h.stableKey == key then
			n = n + 1
		end
	end
	return n
end

-- The mail with this stable key that still holds what an entry takes, and its header: the entry's position hint when that
-- inbox slot still holds such a mail (the mail the player clicked), else the topmost one. Nil when there is none.
ContentIndexOf = function(key, hint, pattern)
	local near = tonumber(hint)
	if near and near >= 1 and near <= InboxCount() then
		local h = HeaderAt(near)
		if h and h.stableKey == key and HoldsTake(h, near, pattern) then
			return near, h
		end
	end
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and h.stableKey == key and HoldsTake(h, i, pattern) then
			return i, h
		end
	end
	return nil, nil
end

-- The judgement of an awaited call by its mail's stable key, never by the rest of the inbox (Open All flights and queued takes):
--   "left"     no mail with the key is left in the inbox;
--   "emptied"  the mails with the key hold less gold and items than before the call;
--   "partial"  the mail is still there and its fingerprint changed, or its call was answered by its event (rec.answered);
--   nil        nothing has changed for this mail yet.
-- rec holds key, pattern, keyBefore, contentBefore, sig and answered; index is the last known slot of the mail (a hint).
-- Returns the judgement and the slot of the mail.
---@param rec table
---@param index number
---@return string|nil, number
local function JudgeContent(rec, index)
	if KeyCount(rec.key) < rec.keyBefore then
		return "left", index
	end
	if ContentCount(rec.key, rec.pattern) < rec.contentBefore then
		return "emptied", index
	end
	local at = MailFSM.FindMailByStableKey(rec.key, index)
	local h = at and HeaderAt(at) or nil
	if at and h and h.fingerprint ~= rec.sig then
		return "partial", at
	end
	if rec.answered then
		return "partial", at or index
	end
	return nil, index
end

local function HeadInFlight()
	local head = takeQueue[1]
	return head ~= nil and head.inFlight == true
end

-- Re-anchors the hints of every queued entry to the inbox as it is now: the hints move with the shift of the inbox since the
-- last re-anchor (ShiftedHints), then each entry resolves to its mail by exact identity, in queue order (ResolveQueueSlots).
-- An entry whose mail is not there keeps its shifted hint and is skipped as gone when it reaches the head. Runs on every
-- MAIL_INBOX_UPDATE, after each removal from the queue and before an entry is added, so the hints and the "En cola" marks
-- follow the mails and never a look-alike. Returns the slot each entry resolved to (false: none), in queue order.
---@return table
local function ReanchorQueue()
	local count = InboxCount()
	local ids = InboxIds(count)
	local resolved = {}
	if #takeQueue > 0 then
		local hints = {}
		for e = 1, #takeQueue do
			hints[e] = takeQueue[e].hint or 1
		end
		local shifted = ShiftedHints(lastIds, ids, hints)
		resolved = ResolveQueueSlots(takeQueue, shifted, count, function(i)
			return ids[i]
		end, EntryHoldsAt)
		for e = 1, #takeQueue do
			takeQueue[e].hint = resolved[e] or shifted[e]
		end
	end
	lastIds = ids
	return resolved
end

-- Whether the mail at this slot is already queued for this take: an entry resolves to it (the rule the inbox marks use), or the
-- head in flight still waits for its judgement on that mail (its key and its hint). Re-anchors the queue first.
---@param index number
---@param key string
---@param pattern string|nil
---@return boolean
local function SlotQueued(index, key, pattern)
	local resolved = ReanchorQueue()
	for e = 1, #takeQueue do
		if resolved[e] == index and takeQueue[e].pattern == pattern then
			return true
		end
	end
	local head = takeQueue[1]
	return head ~= nil and head.inFlight and not resolved[1] and head.key == key and head.hint == index and head.pattern == pattern
end

-- The inbox slot of a queued entry now, by its exact identity, and its header. Nil when no mail of the inbox has that identity
-- and holds what the entry takes (it was changed or taken by someone else): the entry is then never sent to another mail.
---@param entry table
---@return number|nil slot, table|nil header
local function FindEntrySlot(entry)
	local slots = ResolveQueueSlots({ entry }, { entry.hint or 1 }, InboxCount(), function(i)
		return ExactSigAt(i) or false
	end, EntryHoldsAt)
	local slot = slots[1]
	if not slot then
		return nil, nil
	end
	return slot, HeaderAt(slot)
end

local function RemoveEntry(entry)
	for i = 1, #takeQueue do
		if takeQueue[i] == entry then
			table.remove(takeQueue, i)
			ReanchorQueue()
			return
		end
	end
end

---@param h table header from HeaderAt
---@param index number inbox slot of the mail when it was queued (a hint, see FindEntrySlot)
---@return table
local function NewEntry(h, index, pattern)
	local sig = ExactSigAt(index, h) -- the exact identity of the mail: the entry follows this mail and no other
	return {
		key = h.stableKey,
		hint = index,
		pattern = pattern, -- a search entry takes only its matching attachments; nil takes gold and items
		ident = sig, -- the exact identity of the mail (ExactSigAt); sig is the fingerprint of its judged call (MarkSent)
		tag = FingerprintTag(sig),
		inFlight = false,
		awaiting = false, -- a call of the entry is sent and its answer is not judged yet
		answered = false, -- its call was answered by MAIL_SUCCESS or CLOSE_INBOX_ITEM (judged by the next inbox update)
		sig = nil, -- fingerprint of the mail when its call was sent
		keyBefore = 0, -- mails with the key when the call was sent
		contentBefore = 0, -- content mails with the key when the call was sent
		calls = 0, -- client take calls sent for this entry
		budget = 0, -- call budget: one call per attachment, plus two for the gold and a retry
		retries = 0, -- watchdog retries since the last inbox update
		watchSeq = 0, -- identifies the armed watchdog; an older timer does nothing
		dbErrors = 0, -- client database errors seen for the head
		dbPending = false, -- a client database error: the head waits for its retry, no call is outstanding
		sentAt = 0, -- client time of the last call
		kind = nil, -- money | items: the kind of the last call
	}
end

-- Empties the queue. A call already sent is not cancelled: its inbox update finds the queue empty and does nothing.
-- Returns the number of entries removed.
---@param reason string user_stop | mail_closed
---@return number
local function ClearQueue(reason)
	local count = #takeQueue
	lastIds = nil
	if count == 0 then
		return 0
	end
	local inFlight = HeadInFlight()
	takeQueue = {}
	Agio.Log("info", "mail", "mail.queue.cleared", "Take queue emptied", {
		count = count,
		reason = reason,
		inFlight = inFlight,
	}, nil, currentOpId)
	Notify()
	return count
end

-- A queued mail whose items do not fit, with no gold to take, is dropped from the queue and counted for the bags-full
-- notice. Nothing is called for it. The caller starts the next entry.
---@param entry table
---@param source string queue | take
local function DropNoRoom(entry, source)
	RemoveEntry(entry)
	noRoomSkips = noRoomSkips + 1
	Agio.Log("warn", "mail", "mail.queue.skip", "Queued mail skipped: its items do not fit in the bags", {
		fingerprint = entry.tag,
		reason = "bags_full",
		source = source,
	}, nil, currentOpId)
	Notify()
end

-- The same skip for the head of the queue, once it has been sent: the queue goes on with the next entry.
---@param entry table
local function SkipHeadNoRoom(entry)
	DropNoRoom(entry, "queue")
	TryAdvanceQueue()
end

-- Marks a call of an entry as sent: the inbox state before the call is the baseline of its judgement.
---@param entry table
---@param h table header of the mail the call is sent for
local function MarkSent(entry, h)
	entry.sig = h.fingerprint
	entry.keyBefore = KeyCount(entry.key)
	entry.contentBefore = ContentCount(entry.key, entry.pattern)
	entry.answered = false
	entry.awaiting = true
	entry.sentAt = Now()
	entry.calls = entry.calls + 1
end

-- One round of a search entry: one TakeInboxItem for the first attachment whose name matches. A search never takes gold. The
-- caller sends rounds only for a mail that holds a matching attachment; a mail with no room is "no_room", a busy client "wait".
---@return string outcome "sent" | "wait" | "no_room"
local function SendMatchRound(entry, index, h)
	local expected = h and h.hasItem or nil
	local slot = MatchingSlot(index, entry.pattern, expected)
	if not slot or not MailHasRoom(index, entry.pattern, expected) then
		return "no_room"
	end
	if CommandPending() then
		return "wait"
	end
	MarkSent(entry, h)
	entry.kind = "items"
	entry.histBefore = HistorySnapshot(index, h)
	CallWithoutHooks(MailFSM._api.TakeInboxItem, index, slot)
	return "sent"
end

-- One call for the mail an entry holds. A mail with gold or items that fit takes everything in one AutoLootMailItem call
-- (the gold and the items together). A mail whose items do not fit gives up its gold alone (TakeInboxMoney) and its items
-- stay in the mail, so the next call finds no room and the entry is skipped. Nothing is called when neither gold nor room
-- is left ("no_room"), and nothing is sent while the client has a command pending ("wait").
---@return string outcome "sent" | "wait" | "no_room"
local function SendRound(entry, index, h)
	if entry.pattern then
		return SendMatchRound(entry, index, h)
	end
	local itemsFit = h.hasItem <= 0 or MailHasRoom(index, nil, h.hasItem)
	if h.money <= 0 and not itemsFit then
		return "no_room"
	end
	if CommandPending() then
		return "wait"
	end
	MarkSent(entry, h)
	entry.histBefore = HistorySnapshot(index, h)
	if itemsFit then
		entry.kind = "items"
		CallWithoutHooks(MailFSM._api.AutoLootMailItem, index)
	else
		entry.kind = "money"
		CallWithoutHooks(MailFSM._api.TakeInboxMoney, index)
	end
	return "sent"
end

-- Arms the watchdog of the head. A new arm replaces the previous one, whose sequence no longer matches.
---@param entry table
local function ArmWatchdog(entry)
	entry.watchSeq = entry.watchSeq + 1
	local seq = entry.watchSeq
	MailFSM._api.After(TAKE_WATCHDOG_SEC, function()
		Agio.SafeCall("mail", "queue.watchdog", OnWatchdog, entry, seq)
	end)
end

-- The head is done: the mail left the inbox or lost its gold and items. The next entry starts at once when it can.
---@param entry table
---@param reason string left | emptied | silent
local function FinishHead(entry, reason)
	RemoveEntry(entry)
	Agio.Log("info", "mail", "mail.queue.done", "Queued take finished", {
		fingerprint = entry.tag,
		reason = reason,
		calls = entry.calls,
		sinceSendMs = entry.sentAt > 0 and math.floor((Now() - entry.sentAt) * 1000 + 0.5) or nil,
	}, nil, currentOpId)
	Notify()
	TryAdvanceQueue()
end

-- The head is skipped: the mail still holds gold or items after its call budget or its retry, or the client refused it or
-- stayed busy, or it hit the client's unique / max count error. The queue goes on with the next entry. A skip after client
-- database errors is a mailbox error the player must check: it raises the database-error notice. The other skips are logged only.
---@param entry table
---@param reason string budget | no_update | database | failed | command_pending | max_count
local function StallHead(entry, reason)
	RecordDroppedSnapshot(entry.histBefore, entry.key, entry.hint)
	entry.histBefore = nil
	RemoveEntry(entry)
	Agio.Log("warn", "mail", "mail.queue.stalled", "Queued take stalled: the mail still holds gold or items", {
		fingerprint = entry.tag,
		reason = reason,
		calls = entry.calls,
		budget = entry.budget,
		retries = entry.retries,
	}, nil, currentOpId)
	if reason == "database" and type(dbErrorFn) == "function" then
		Agio.SafeCall("mail", "fsm.dbErrorNotice", dbErrorFn, { fingerprint = entry.tag, errors = entry.dbErrors })
	end
	Notify()
	TryAdvanceQueue()
end

-- Sends the head's next call, the mail resolved by its key right now. A client that stays busy is polled every
-- COMMAND_POLL_SEC for at most COMMAND_WAIT_MAX_SEC, then the entry stalls.
---@param entry table
---@param waited number seconds the call has waited for the client so far
PollHead = function(entry, waited)
	if takeQueue[1] ~= entry or not entry.inFlight or entry.dbPending or entry.awaiting then
		return
	end
	local index, h = FindEntrySlot(entry)
	if not index or not h then
		FinishHead(entry, "silent")
		return
	end
	entry.hint = index
	local outcome = SendRound(entry, index, h)
	if outcome == "no_room" then
		SkipHeadNoRoom(entry)
		return
	end
	if outcome == "wait" then
		if waited >= COMMAND_WAIT_MAX_SEC then
			StallHead(entry, "command_pending")
			return
		end
		Schedule(COMMAND_POLL_SEC, function()
			PollHead(entry, waited + COMMAND_POLL_SEC)
		end)
		return
	end
	ArmWatchdog(entry)
end

-- The watchdog fired with no judgement: the take is judged again by its key. Still silent: it is sent again once (while the
-- retry and the call budget last), then the entry stalls.
OnWatchdog = function(entry, seq)
	if takeQueue[1] ~= entry or not entry.inFlight or entry.watchSeq ~= seq or entry.dbPending or not entry.awaiting then
		return
	end
	local how, at = JudgeContent(entry, entry.hint)
	entry.hint = at
	if how then
		QueueAdvance(entry, how)
		return
	end
	if entry.retries >= QUEUE_RETRY_MAX or entry.calls >= entry.budget then
		StallHead(entry, "no_update")
		return
	end
	entry.retries = entry.retries + 1
	Agio.Log("warn", "mail", "mail.queue.retry", "Queued take sent again: no inbox update", {
		fingerprint = entry.tag,
		retries = entry.retries,
		calls = entry.calls,
	}, nil, currentOpId)
	entry.awaiting = false
	PollHead(entry, 0)
end

-- Live start of one entry: the topmost mail with its key is read now, never from an older copy. Returns "started" (the
-- entry is in flight) or "skipped" (the entry is dropped and nothing is called: its items do not fit and it has no gold).
-- A started entry leaves the queue only when its judgement finishes it, or the watchdog stalls it.
StartTake = function(entry, source)
	local began = Now()
	local index, h = FindEntrySlot(entry)
	if not index or not h then
		-- The reason names what the inbox holds now under the key: a COD mail, an empty mail, a mail whose content changed, or no
		-- such mail at all (gone).
		local anyIdx = MailFSM.FindMailByStableKey(entry.key, entry.hint)
		local anyH = anyIdx and HeaderAt(anyIdx) or nil
		local reason = "gone"
		if anyH and anyH.cod > 0 then
			reason = "cod"
		elseif anyH and anyH.money <= 0 and anyH.hasItem <= 0 then
			reason = "no_item"
		elseif anyH then
			reason = "changed"
		end
		RemoveEntry(entry)
		if source == "queue" then
			Agio.Log("warn", "mail", "mail.queue.skip", "Queued mail skipped", {
				fingerprint = entry.tag,
				reason = reason,
			}, nil, currentOpId)
		end
		Notify()
		return "skipped"
	end
	entry.hint = index
	local attachments, itemsFit
	if entry.pattern then
		attachments = #MatchingAttachments(index, entry.pattern, h.hasItem)
		itemsFit = MailHasRoom(index, entry.pattern, h.hasItem)
	else
		attachments = #ReadAttachments(index, h.hasItem)
		itemsFit = h.hasItem <= 0 or MailHasRoom(index, nil, h.hasItem)
	end
	-- A search never takes gold, so a search entry whose items do not fit is dropped too.
	if not itemsFit and (h.money <= 0 or entry.pattern) then
		-- Only items, and they no longer fit (the bags filled up): nothing is called, the mail is dropped and the queue goes on.
		DropNoRoom(entry, source)
		return "skipped"
	end
	lastReason = nil
	entry.calls = 0
	entry.retries = 0
	entry.budget = attachments + 2
	if source == "queue" then
		Agio.Log("info", "mail", "mail.queue.start", "Queued take started", {
			index = index,
			fingerprint = entry.tag,
			money = h.money,
			attachments = attachments,
			depth = #takeQueue,
		}, nil, currentOpId)
	end
	-- The accounting records the mail once, before its first call (see CaptureTake); the calls that follow do not capture it.
	CaptureTake(index)
	entry.inFlight = true
	local outcome = SendRound(entry, index, h)
	if source ~= "queue" then
		Agio.Log("info", "mail", "mail.read.takeall", "Take items sent for the open mail", {
			index = index,
			money = h.money,
			attachments = attachments,
			itemsLeft = not itemsFit,
		}, (Now() - began) * 1000, currentOpId)
	end
	if outcome == "no_room" then
		DropNoRoom(entry, source)
		return "skipped"
	end
	if outcome == "wait" then
		Schedule(COMMAND_POLL_SEC, function()
			PollHead(entry, COMMAND_POLL_SEC)
		end)
	else
		ArmWatchdog(entry)
	end
	Notify()
	return "started"
end

-- Starts the next entry while the FSM is idle and nothing is in flight. A dropped entry is skipped and the next one is
-- tried at once. When the queue has run dry, the bags-full notice goes once if a mail was skipped for lack of room.
-- Runs on a click, on MAIL_INBOX_UPDATE, on the watchdog and on the FSM's IDLE.
TryAdvanceQueue = function()
	while state == "IDLE" and #takeQueue > 0 and not HeadInFlight() and activeTarget == nil do
		if StartTake(takeQueue[1], "queue") ~= "skipped" then
			return
		end
	end
	if state == "IDLE" and #takeQueue == 0 and opKind ~= "open" then
		ReportNoRoom("queue")
	end
end

-- The judged effect of a queued take's call. Left or emptied: the head is finished. Partly taken: the next call goes out at
-- once while the call budget lasts (the inbox state is the one the judgement read, so no timer is needed).
---@param entry table
---@param how string left | emptied | partial
QueueAdvance = function(entry, how)
	entry.awaiting = false
	if entry.histBefore then
		RecordHistorySnapshot(entry.histBefore, HistoryCurrent(entry.key, entry.hint), how == "gone")
		entry.histBefore = nil
	end
	if how == "left" or how == "emptied" then
		FinishHead(entry, how)
		return
	end
	-- The head's own take changed its mail (gold or an item gone): the entry now follows the mail as it is, by its new identity,
	-- so its next call resolves to that mail and to no other. The judgement found it at the hint, with the same key.
	if how == "partial" then
		local h = type(entry.hint) == "number" and HeaderAt(entry.hint) or nil
		if h and h.stableKey == entry.key then
			entry.ident = ExactSigAt(entry.hint, h) or entry.ident
		end
	end
	entry.retries = 0
	if entry.calls >= entry.budget then
		StallHead(entry, "budget")
		return
	end
	PollHead(entry, 0)
end

-- MAIL_INBOX_UPDATE for the head in flight, judged by its key (JudgeContent). An update that does not change the mail confirms
-- nothing: another mail arriving mid-run never sends a second take.
local function OnTakeInboxUpdate()
	local head = takeQueue[1]
	if not HeadInFlight() or head.dbPending or not head.awaiting then
		return
	end
	local how, at = JudgeContent(head, head.hint)
	head.hint = at
	if how then
		QueueAdvance(head, how)
	end
end

-- MAIL_SUCCESS or CLOSE_INBOX_ITEM for the head's call: judged at once when the inbox already shows the effect. Otherwise the
-- call is marked answered and the next inbox update judges it (the client sends one after every take).
---@param head table
local function OnQueueAnswered(head)
	if not head.awaiting or head.dbPending then
		return
	end
	local how, at = JudgeContent(head, head.hint)
	head.hint = at
	if how then
		QueueAdvance(head, how)
		return
	end
	head.answered = true
end

-- A client database error on the head's retry: the same mail is resolved again by its key after the backoff (see
-- FlightDatabaseError).
---@param entry table
QueueRetry = function(entry)
	if takeQueue[1] ~= entry or not entry.dbPending then
		return
	end
	entry.dbPending = false
	entry.awaiting = false
	PollHead(entry, 0)
end

-- Take items of the open reader. Returns true, "started" when the take went out at once (nothing was running); true,
-- "queued" when an operation runs and the mail waits its turn; or false and the reason, with no client call:
-- no_mail | stale | cod | no_item | duplicate | bags_full (no gold and no bag room: nothing is started, the mail is not queued).
-- A mail is a duplicate only when every mail with its exact identity is already queued: identical mails queue one by one.
---@param index number
---@param key string stableKey of the mail the reader holds
---@param pattern string|nil the inbox search: take only the matching attachments (no gold); nil takes gold and items
---@return boolean, string|nil
function MailFSM.QueueTakeItems(index, key, pattern)
	-- The Buzón search is a view filter: it never restricts what a take does.
	pattern = nil
	local function Refuse(reason, h)
		Agio.Log("warn", "mail", "mail.read.takeall.refused", "Take items refused", {
			index = index,
			reason = reason,
			money = h and h.money or nil,
			hasItem = h and h.hasItem or nil,
		}, nil, currentOpId)
		return false, reason
	end
	if not ValidIndex(index) then
		return Refuse("no_mail")
	end
	local h = HeaderAt(index)
	if not h then
		return Refuse("no_mail")
	end
	if key ~= nil and h.stableKey ~= key then
		return Refuse("stale", h)
	end
	if h.cod > 0 then
		return Refuse("cod", h)
	end
	if pattern then
		if not MatchingSlot(index, pattern, h.hasItem) then
			return Refuse("no_item", h)
		end
	elseif h.money <= 0 and h.hasItem <= 0 then
		return Refuse("no_item", h)
	end
	local sig = ExactSigAt(index, h)
	if not sig then
		return Refuse("cod", h)
	end
	if SlotQueued(index, h.stableKey, pattern) then
		return Refuse("duplicate", h)
	end
	-- A mail that holds only items (for a search: no matching item) and no bag room for them is not queued at all.
	if pattern then
		if not MailHasRoom(index, pattern, h.hasItem) then
			return Refuse("bags_full", h)
		end
	elseif h.money <= 0 and h.hasItem > 0 and not MailHasRoom(index, nil, h.hasItem) then
		return Refuse("bags_full", h)
	end
	local entry = NewEntry(h, index, pattern)
	if #takeQueue == 0 and state == "IDLE" and activeTarget == nil then
		takeQueue[1] = entry
		if StartTake(entry, "take") == "skipped" then
			-- Dropped without a call (its items no longer fit): the queue is empty, so this flushes the bags-full notice.
			TryAdvanceQueue()
			return Refuse("bags_full", h)
		end
		return true, "started"
	end
	takeQueue[#takeQueue + 1] = entry
	Agio.Log("info", "mail", "mail.queue.add", "Take items queued", {
		position = #takeQueue,
		depth = #takeQueue,
		fingerprint = entry.tag,
		inFlight = HeadInFlight(),
		identical = IdentityCount(sig, pattern),
	}, nil, currentOpId)
	Notify()
	TryAdvanceQueue()
	return true, "queued"
end

-- The user's Stop: the queue is emptied first, then the FSM stops, so no later update starts a queued take.
function MailFSM.StopByUser()
	ClearQueue("user_stop")
	noRoomSkips = 0 -- a stop by the player raises no bags-full notice
	MailFSM.Stop("user_stop")
end

-- The window closed during Open All: the take queue is emptied first (as MAIL_CLOSED does), then the pass stops, so no
-- queued take starts while the window is closed. Nothing happens when no Open All runs.
function MailFSM.StopOpenAllOnClose()
	if opKind ~= "open" then
		return
	end
	ClearQueue("mail_closed")
	noRoomSkips = 0
	MailFSM.Stop("mail_closed")
end

---@param fn function|nil fn(info) runs once per run that skipped mails for lack of bag room (the panel raises the toast)
function MailFSM.SetBagsFullCallback(fn)
	bagsFullFn = (type(fn) == "function") and fn or nil
end

---@param fn function|nil fn(info) runs when an Open All pass ends early or does not cover the whole inbox: info.reason is
---more_left (the pass ended with mails still on the server that the inbox does not show; the player refreshes for them),
---and info.visible and info.total are the mails shown and the mails the inbox holds
function MailFSM.SetOpenAllNoticeCallback(fn)
	openAllNoticeFn = (type(fn) == "function") and fn or nil
end

---@param fn function|nil fn(info) runs once per mail skipped after repeated client database errors (the panel raises the toast)
function MailFSM.SetDatabaseErrorCallback(fn)
	dbErrorFn = (type(fn) == "function") and fn or nil
end

-- =========================================================================
-- Bulk Send FSM (IDLE -> BATCH -> WAIT_ACK)
-- =========================================================================

-- A manual selection is a set keyed by itemID; it counts only when at least one entry is on.
---@param selection table|nil
---@return boolean
local function HasSelection(selection)
	if type(selection) ~= "table" then
		return false
	end
	for _, on in pairs(selection) do
		if on then
			return true
		end
	end
	return false
end

-- A blank pattern is the same notion the shared item search uses: nil, spaces, or separators with nothing between them.
---@param pattern string|nil
---@return boolean
local function IsBlankPattern(pattern)
	if type(pattern) ~= "string" then
		return true
	end
	local ItemMatch = Agio.ItemMatch
	return not ItemMatch or #ItemMatch.Parse(pattern) == 0
end

-- Funds for a send: the amount plus one postage (GetSendMailPrice, 30 copper when the client does not say) for
-- every mail the send makes, so copper + postage * mails <= GetMoney().
---@param copper number
---@param mails number mails the send makes (batches)
---@return boolean
local function CanAffordCopper(copper, mails)
	local postage = tonumber(MailFSM._api.GetSendMailPrice()) or 0
	if postage <= 0 then
		postage = POSTAGE_FALLBACK_COPPER
	end
	local count = math.max(1, math.floor(tonumber(mails) or 1))
	local have = tonumber(MailFSM._api.GetMoney()) or 0
	return copper + postage * count <= have
end

-- Trims the recipient and refuses an empty one or the connected character.
---@param dest string|nil
---@return string|nil, string|nil clean destination, reason
local function CheckRecipient(dest)
	local cleanDest = tostring(dest or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if cleanDest == "" then
		return nil, "no_dest"
	end
	local MR = Agio.MODULES and Agio.MODULES.MailRecipients
	if MR and type(MR.IsSelfRecipient) == "function" and MR.IsSelfRecipient(cleanDest) then
		Agio.Log("warn", "mail", "fsm.selfRecipient", "Send blocked: the recipient is the connected character")
		return nil, "self_recipient"
	end
	return cleanDest, nil
end

-- Copper attached to one batch of the running send (0 on the others).
---@param index number
---@return number
local function BatchMoney(index)
	if type(sendBatchMoney) == "table" then
		return math.max(0, math.floor(tonumber(sendBatchMoney[index]) or 0))
	end
	if sendMoneyCopper > 0 and index == sendMoneyBatch then
		return sendMoneyCopper
	end
	return 0
end

-- Send-done notifications for the panel (see MailFSM.SetSendDoneCallback). Called before the batch index moves on.
---@param success boolean
---@param reason string
---@param lastBatch boolean
local function NotifySendDone(success, reason, lastBatch)
	if type(sendDoneFn) ~= "function" then
		return
	end
	local copper = BatchMoney(sendBatchIndex)
	Agio.SafeCall("mail", "fsm.sendDone", sendDoneFn, {
		success = success == true,
		reason = reason,
		dest = sendDest,
		batch = sendBatchIndex,
		batchTotal = (type(sendBatches) == "table") and #sendBatches or 0,
		carriedMoney = copper > 0,
		copper = copper,
		lastBatch = lastBatch == true,
	})
end

---@return table
function MailFSM.GetHiddenItems()
	return (Agio.Config and Agio.Config.GetHiddenMailItems and Agio.Config.GetHiddenMailItems()) or {}
end

---@param itemID number
---@return boolean
function MailFSM.IsItemHidden(itemID)
	return Agio.Config and Agio.Config.IsMailItemHidden and Agio.Config.IsMailItemHidden(itemID) or false
end

---@param itemID number
---@param name string|nil
---@return boolean
function MailFSM.HideItem(itemID, name)
	return Agio.Config and Agio.Config.HideMailItem and Agio.Config.HideMailItem(itemID, name) or false
end

---@param itemID number
---@return boolean
function MailFSM.UnhideItem(itemID)
	return Agio.Config and Agio.Config.UnhideMailItem and Agio.Config.UnhideMailItem(itemID) or false
end

---@return table[]
function MailFSM.GetBagLockedItems()
	if not (Agio.BagLock and type(Agio.BagLock.IsLocked) == "function") then
		return {}
	end
	local out = {}
	local byId = {}
	for bag = 0, LastBagIndex() do
		local numSlots = tonumber(MailFSM._api.GetContainerNumSlots(bag)) or 0
		for slot = 1, numSlots do
			local info = MailFSM._api.GetContainerItemInfo(bag, slot)
			local id = type(info) == "table" and info.itemID or nil
			if info and id and (info.stackCount or 0) > 0 and Agio.BagLock.IsLocked(id) then
				local existing = byId[id]
				if existing then
					existing.count = existing.count + (tonumber(info.stackCount) or 0)
					existing.stacks = existing.stacks + 1
				else
					local name = ItemNameOf(info.name, info.link, id)
					local entry = {
						id = id,
						itemID = id,
						name = (type(name) == "string" and name ~= "") and name or tostring(id),
						count = tonumber(info.stackCount) or 0,
						stacks = 1,
						quality = tonumber(info.quality) or 1,
						icon = info.icon,
						bagLocked = true,
					}
					byId[id] = entry
					out[#out + 1] = entry
				end
			end
		end
	end
	return out
end

---@param pattern string|nil
---@param selection table|nil manual selection, a set keyed by itemID; when non-empty it replaces the pattern
---@param all boolean|nil true: every sendable bag item (Enviar todo, the whole-bag previews); without it a blank pattern and an
---empty selection match nothing
---@param skipped table|nil filled with the counts of the stacks left out: ignored, bound, locked, unnamed (the report of a send)
---@return table[]
function MailFSM.ScanMatchingBagItems(pattern, selection, all, skipped)
	local ItemMatch = Agio.ItemMatch
	local parts = ItemMatch and ItemMatch.Parse(pattern or "") or {}
	local useSelection = HasSelection(selection)
	local matches = {}
	-- Nothing to match: no selection, no pattern and not the whole bag. Returns before any bag is read.
	if not useSelection and all ~= true and IsBlankPattern(pattern) then
		return matches
	end

	for bag = 0, LastBagIndex() do
		local numSlots = tonumber(MailFSM._api.GetContainerNumSlots(bag)) or 0
		for slot = 1, numSlots do
			local info = MailFSM._api.GetContainerItemInfo(bag, slot)
			local isHidden = Agio.Config and Agio.Config.IsMailItemHidden and Agio.Config.IsMailItemHidden(info and info.itemID)
			local isBagLocked = Agio.BagLock and Agio.BagLock.IsLocked and Agio.BagLock.IsLocked(info and info.itemID)
			if type(skipped) == "table" and type(info) == "table" and info.itemID and (info.stackCount or 0) > 0 then
				if info.isBound then
					skipped.bound = (skipped.bound or 0) + 1
				elseif info.isLocked or isBagLocked then
					skipped.locked = (skipped.locked or 0) + 1
				elseif isHidden then
					skipped.ignored = (skipped.ignored or 0) + 1
				end
			end
			if type(info) == "table" and info.itemID and (info.stackCount or 0) > 0 and not info.isLocked and not info.isBound and not isHidden and not isBagLocked then
				local name = ItemNameOf(info.name, info.link, info.itemID)
				if type(skipped) == "table" and (type(name) ~= "string" or name == "") then
					skipped.unnamed = (skipped.unnamed or 0) + 1
				end
				if type(name) == "string" and name ~= "" then
					local okMatch
					if useSelection then
						okMatch = (selection and selection[info.itemID]) and true or false
					else
						okMatch = (not ItemMatch) or ItemMatch.Matches(name, parts)
					end
					if okMatch then
						matches[#matches + 1] = {
							bag = bag,
							slot = slot,
							itemID = info.itemID,
							name = name,
							count = info.stackCount,
							quality = tonumber(info.quality) or 1,
							icon = info.icon,
							link = info.link,
						}
					end
				end
			end
		end
	end

	return matches
end

---@param pattern string|nil
---@param selection table|nil manual selection, a set keyed by itemID
---@param all boolean|nil true: every sendable bag item (see ScanMatchingBagItems)
---@param skipped table|nil filled with the counts of the bag items left out (see ScanMatchingBagItems)
---@return table[], table
function MailFSM.BuildSendBatches(pattern, selection, all, skipped)
	local matched = MailFSM.ScanMatchingBagItems(pattern, selection, all, skipped)
	local batches = {}
	local byItem = {}
	local aggList = {}
	local totalCount = 0

	for i = 1, #matched do
		local it = matched[i]
		totalCount = totalCount + (it.count or 0)
		local bIdx = math.floor((i - 1) / ATTACHMENTS_MAX_SEND) + 1
		if not batches[bIdx] then
			batches[bIdx] = {}
		end
		batches[bIdx][#batches[bIdx] + 1] = it

		local agg = byItem[it.itemID]
		if not agg then
			agg = { itemID = it.itemID, name = it.name, quality = it.quality, icon = it.icon, count = 0, stacks = 0 }
			byItem[it.itemID] = agg
			-- The list keeps the bag order of the first stack of each item (the prototype's bulk list has no sort).
			aggList[#aggList + 1] = agg
		end
		agg.count = agg.count + (it.count or 0)
		agg.stacks = agg.stacks + 1
	end

	return batches, {
		totalStacks = #matched,
		totalCount = totalCount,
		batchCount = #batches,
		items = aggList,
	}
end

StepSendBatch = function()
	if opKind ~= "send" or type(sendBatches) ~= "table" then
		return
	end
	if sendBatchIndex > #sendBatches then
		MailFSM.Stop("send_done")
		return
	end
	SetState("BATCH")
	local batch = sendBatches[sendBatchIndex]
	MailFSM._api.ClearSendMail()
	for k = 1, #batch do
		local it = batch[k]
		MailFSM._api.PickupContainerItem(it.bag, it.slot)
		MailFSM._api.ClickSendMailItemButton(k)
	end

	local subj = (type(sendSubject) == "string" and sendSubject ~= "") and sendSubject or "Agio"
	if type(sendBatchDests) == "table" and sendBatchDests[sendBatchIndex] then
		sendDest = sendBatchDests[sendBatchIndex]
	end
	-- Gold travels only on the batch picked at start (sendMoneyBatch / the plan's per-batch table), never on the later ones.
	local copper = BatchMoney(sendBatchIndex)
	local carriesMoney = copper > 0
	Agio.Log("info", "mail", "fsm.sendBatch", "Sending mail batch", {
		batch = sendBatchIndex,
		totalBatches = #sendBatches,
		stacks = #batch,
		carriesMoney = carriesMoney,
	}, nil, currentOpId)

	SetState("WAIT_ACK")
	if carriesMoney then
		MailFSM._api.SetSendMailMoney(copper)
	end
	sendAckStartedAt = Now()
	MailFSM._api.SendMail(sendDest, subj, "")

	Schedule(SEND_ACK_TIMEOUT_SEC, function()
		if state == "WAIT_ACK" and opKind == "send" then
			Agio.Log("error", "mail", "fsm.sendTimeout", "Mail send ACK timed out", {
				batch = sendBatchIndex,
				carriesMoney = carriesMoney,
			}, nil, currentOpId)
			NotifySendDone(false, "send_timeout", false)
			MailFSM.Stop("send_timeout")
		end
	end)
end

-- Sets the callback of a finished Open All run (done or stopped): fn(info) with
--   info.mode ("all" | "gold"), info.mails (mails opened), info.gold (copper collected), info.reason.
---@param fn fun(info: table)|nil
function MailFSM.SetRunDoneCallback(fn)
	runDoneFn = (type(fn) == "function") and fn or nil
end

-- Sets the send-done callback used by the panel: fn(info) with
--   info.success (boolean), info.reason (string), info.dest, info.batch, info.batchTotal,
--   info.carriedMoney (boolean: this mail carried the gold), info.copper (copper it carried),
--   info.lastBatch (boolean: this was the last batch of the operation; false on failure).
-- It fires on MAIL_SEND_SUCCESS (success), MAIL_FAILED and an ACK timeout (failure, reason "mail_failed" /
-- "send_timeout"). The panel clears the g/s/c boxes only when carriedMoney and success are both true, and clears
-- the manual selection when lastBatch and success are both true.
---@param fn function|nil
function MailFSM.SetSendDoneCallback(fn)
	sendDoneFn = (type(fn) == "function") and fn or nil
end

-- =========================================================================
-- The one send door. MailPanel calls MailFSM.Send and nothing else. It runs every guard once, in this order: a send run
-- already in progress (busy: the running send is never restarted), the recipient (no_dest, self_recipient), the filter
-- (no_filter: no selection, no search/all and no gold), the items (no_items) and the funds for the amount plus one
-- postage per mail (insufficient_funds). Then it picks the route:
--   items ("bulk"): a selection, the all flag or a non-blank shared item search; the gold rides on batch 1;
--   gold only ("money"): no filter and a total > 0; one mail with no items.
-- =========================================================================

---@class MailSendRequest
---@field dest string|nil recipient as typed
---@field pattern string|nil shared item search (Agio.ItemMatch); a blank pattern sends nothing unless a selection or all is given
---@field selection table|nil manual selection, a set keyed by itemID; when non-empty it replaces the pattern
---@field all boolean|nil sends every non-ignored sendable bag item
---@field subject string|nil
---@field money number|nil copper: on batch 1 of the items route, or the whole mail of the gold-only route
---@field alts table[]|nil account alts, for the learning of sends to an account alt
---@field learnItems table[]|nil item ids to count as sent to an account alt

-- Opens a send run: a running operation stops first, then the recipient, the batches and the gold are set. Internal:
-- only MailFSM.Send calls it, after its guards have passed.
---@param cleanDest string
---@param subject string|nil
---@param batches table[] one list of stacks per mail
---@param money integer copper attached to batch 1 (0 for none)
local function OpenSendRun(cleanDest, subject, batches, money, batchDests, batchMoney)
	if state ~= "IDLE" then
		MailFSM.Stop("restarted")
	end
	runToken = runToken + 1
	currentOpId = NextOpId("send")
	opKind = "send"
	sendDest = cleanDest
	sendSubject = (type(subject) == "string" and subject ~= "") and subject or "Agio"
	sendBatches = batches
	sendBatchDests = batchDests
	sendBatchMoney = batchMoney
	sendBatchIndex = 1
	sentBatches = 0
	lastReason = nil
	sendMoneyCopper = money
	sendMoneyBatch = (money > 0) and 1 or 0
end

-- Internal step of the items route. Runs its first SendMail synchronously, so it is called from the button's OnClick.
---@param cleanDest string
---@param pattern string|nil
---@param subject string|nil
---@param manual boolean a manual selection is in use
---@param batches table[]
---@param money integer
local function StartBulkSend(cleanDest, pattern, subject, manual, batches, money)
	OpenSendRun(cleanDest, subject, batches, money)
	-- The recipient joins the recents only after a send succeeds (MAIL_SEND_SUCCESS), never here.
	Agio.Log("info", "mail", "fsm.startSend", "Started Bulk Send FSM", {
		batches = #batches,
		manual = manual,
		copper = money,
	}, nil, currentOpId)
	StepSendBatch()
end

-- Internal step of the gold-only route: one mail with no items, carrying `amount`. Shares the batch machinery (ACK
-- timeout, MAIL_SEND_SUCCESS, MAIL_FAILED, recents, send-done callback). Runs its SendMail synchronously.
---@param cleanDest string
---@param subject string|nil
---@param amount integer copper
local function StartMoneySend(cleanDest, subject, amount)
	OpenSendRun(cleanDest, subject, { {} }, amount) -- one mail, no items: StepSendBatch picks nothing up
	Agio.Log("info", "mail", "fsm.startMoney", "Started money send", {
		copper = amount,
	}, nil, currentOpId)
	StepSendBatch()
end

-- Counts an accepted send to an account alt (Modules/MailAlts.lua) for its learned rule suggestions.
---@param dest string
---@param itemIDs table[]|nil
---@param alts table[]|nil
local function LearnSent(dest, itemIDs, alts)
	local Alts = Agio.MODULES and Agio.MODULES.MailAlts
	if not Alts or type(Alts.Learn) ~= "function" then
		return
	end
	local ok, isAlt, alt = pcall(Alts.IsAccountAlt, dest, { alts = alts })
	if not ok then
		Agio.Log("warn", "mail", "fsm.learn.failed", "Learning a send from the account alt check failed", {
			error = tostring(isAlt),
		}, nil, currentOpId)
		return
	end
	if not isAlt then
		return
	end
	local items = {}
	local ids = type(itemIDs) == "table" and itemIDs or {}
	for i = 1, #ids do
		local id = ids[i]
		if id ~= nil then
			items[#items + 1] = { itemID = id }
		end
	end
	if #items > 0 then
		local altName = dest
		if type(alt) == "table" and type(alt.name) == "string" and alt.name ~= "" then
			altName = alt.name
		end
		Alts.Learn(altName, items)
	end
end

local function BatchItemIDs(batches)
	local seen, ids = {}, {}
	for b = 1, #(batches or {}) do
		for k = 1, #batches[b] do
			local id = batches[b][k].itemID
			if id ~= nil and not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
	end
	return ids
end

---@param request MailSendRequest
---@return boolean ok
---@return string|nil reason: busy | no_dest | self_recipient | no_filter | no_items | insufficient_funds (when not ok)
---@return string|nil kind: "bulk" (items route) or "money" (gold-only route) when ok
function MailFSM.Send(request)
	request = (type(request) == "table") and request or {}
	-- A send run in progress is never restarted (OpenSendRun would stop it and send its batches again), and nothing is sent
	-- over a take queue or an Open All pass.
	if MailFSM.IsBusy() then
		Agio.Log("warn", "mail", "fsm.sendBusy", "Send refused: the mail FSM is busy", {
			state = state,
			kind = opKind,
			queued = #takeQueue,
			inFlight = activeTarget ~= nil,
		})
		return false, "busy"
	end
	local cleanDest, reason = CheckRecipient(request.dest)
	if not cleanDest then
		return false, reason
	end
	local manual = HasSelection(request.selection)
	local all = request.all == true
	local filtered = manual or all or not IsBlankPattern(request.pattern)
	local money = math.max(0, math.floor(tonumber(request.money) or 0))
	if money > Agio.Money.MAX_COPPER then
		Agio.Log("warn", "mail", "fsm.amountOverLimit", "Send blocked: the gold is above the copper limit", {
			copper = money, limit = Agio.Money.MAX_COPPER,
		})
		return false, "insufficient_funds"
	end

	local batches
	if filtered then
		if all then
			batches = MailFSM.BuildSendBatches(nil, nil, true)
		else
			batches = MailFSM.BuildSendBatches(request.pattern, request.selection)
		end
		if #batches == 0 then
			return false, "no_items"
		end
	elseif money > 0 then
		batches = { {} } -- gold only: one mail, no items
	else
		Agio.Log("warn", "mail", "fsm.noFilter", "Send blocked: no selection, no search and no gold")
		return false, "no_filter"
	end
	if money > 0 and not CanAffordCopper(money, #batches) then
		Agio.Log("warn", "mail", "fsm.insufficientFunds", "Send blocked: not enough gold for the amount and postage", {
			copper = money,
			batches = #batches,
		})
		return false, "insufficient_funds"
	end

	if filtered then
		local itemIDs = request.learnItems
		if type(itemIDs) ~= "table" then
			itemIDs = BatchItemIDs(batches)
		end
		LearnSent(cleanDest, itemIDs, request.alts)
		StartBulkSend(cleanDest, all and nil or request.pattern, request.subject, manual, batches, money)
		return true, nil, "bulk"
	end
	StartMoneySend(cleanDest, request.subject, money)
	return true, nil, "money"
end

---@class MailSendPlanEntry
---@field dest string|nil recipient
---@field selection table|nil set of itemIDs sent to this alt
---@field money number|nil copper attached to this alt's first batch
---@field itemIDs table[]|nil item ids to learn when the recipient is an account alt

---@class MailSendPlanRequest
---@field dests MailSendPlanEntry[]
---@field subject string|nil
---@field alts table[]|nil account alts, for learning

--- Sends several destinations in one FSM run (Repartir a mis alts): one batch in flight at a time, the throttle, ACK
--- timeout, MAIL_FAILED and recents rules are the same as a single send. Every guard is checked before any call.
---@param request MailSendPlanRequest
---@return boolean ok
---@return string|nil reason: busy | no_plan | no_dest | self_recipient | no_items | insufficient_funds
---@return string|nil kind: "plan" when ok
function MailFSM.SendPlan(request)
	request = (type(request) == "table") and request or {}
	if MailFSM.IsBusy() then
		Agio.Log("warn", "mail", "fsm.sendBusy", "Send plan refused: the mail FSM is busy", {
			state = state,
			kind = opKind,
			queued = #takeQueue,
			inFlight = activeTarget ~= nil,
		})
		return false, "busy"
	end
	local entries = type(request.dests) == "table" and request.dests or {}
	if #entries == 0 then
		return false, "no_plan"
	end
	local allBatches, batchDests, batchMoney = {}, {}, {}
	local totalMoney = 0
	local learned = {}
	-- Validate every destination and selection first: a refused recipient or an entry with nothing selected stops the plan
	-- before any bag scan or client call. An empty selection is never a request for every bag item.
	local cleanDests = {}
	for i = 1, #entries do
		local e = entries[i]
		local cleanDest, reason = CheckRecipient(type(e) == "table" and e.dest or nil)
		if not cleanDest then
			return false, reason
		end
		if not HasSelection(e.selection) then
			Agio.Log("warn", "mail", "fsm.planNoItems", "Send plan refused: a destination has no item selected", {
				destinations = #entries,
				position = i,
			})
			return false, "no_items"
		end
		cleanDests[i] = cleanDest
	end
	for i = 1, #entries do
		local e = entries[i]
		local cleanDest = cleanDests[i]
		local batches = MailFSM.BuildSendBatches(nil, e.selection)
		if #batches == 0 then
			return false, "no_items"
		end
		local money = math.max(0, math.floor(tonumber(e.money) or 0))
		if money > Agio.Money.MAX_COPPER then
			Agio.Log("warn", "mail", "fsm.amountOverLimit", "Send plan blocked: the gold is above the copper limit", {
				copper = money, limit = Agio.Money.MAX_COPPER,
			})
			return false, "insufficient_funds"
		end
		local firstIndex = #allBatches + 1
		for b = 1, #batches do
			allBatches[#allBatches + 1] = batches[b]
			batchDests[#batchDests + 1] = cleanDest
			batchMoney[#batchMoney + 1] = 0
		end
		if money > 0 then
			batchMoney[firstIndex] = money
		end
		totalMoney = totalMoney + money
		local ids = e.itemIDs
		if type(ids) ~= "table" then
			local seen = {}
			ids = {}
			for b = 1, #batches do
				for k = 1, #batches[b] do
					local id = batches[b][k].itemID
					if id ~= nil and not seen[id] then
						seen[id] = true
						ids[#ids + 1] = id
					end
				end
			end
		end
		learned[#learned + 1] = { dest = cleanDest, itemIDs = ids }
	end
	if #allBatches == 0 then
		return false, "no_items"
	end
	if totalMoney > 0 and not CanAffordCopper(totalMoney, #allBatches) then
		Agio.Log("warn", "mail", "fsm.insufficientFunds", "Send plan blocked: not enough gold for the amount and postage", {
			copper = totalMoney,
			batches = #allBatches,
		})
		return false, "insufficient_funds"
	end
	for i = 1, #learned do
		LearnSent(learned[i].dest, learned[i].itemIDs, request.alts)
	end
	OpenSendRun(batchDests[1], request.subject, allBatches, 0, batchDests, batchMoney)
	Agio.Log("info", "mail", "fsm.startSendPlan", "Started multi-alt send plan", {
		destinations = #entries,
		batches = #allBatches,
	}, nil, currentOpId)
	StepSendBatch()
	return true, nil, "plan"
end

-- =========================================================================
-- Open All run. A pass is the list of eligible mails of one scan, highest index first. Each entry is resolved by its stable
-- key right before its call, and the next entry starts the moment the previous take is confirmed: the happy path has no
-- timer. A scan runs at the start of the run and at the end of each pass. The run never refreshes the inbox: when mails remain
-- beyond the visible page, the end toast asks the player to press Refresh (MailFSM.RefreshInbox).
-- =========================================================================

-- Gold of every mail with this stable key (the gold path judges its own mail only, never the whole inbox).
local function GoldOfKey(key)
	local sum = 0
	for i = 1, InboxCount() do
		local h = HeaderAt(i)
		if h and h.stableKey == key then
			sum = sum + h.money
		end
	end
	return sum
end

-- GOLD_PATH: TakeInboxMoney, one call for the gold of the mail (no bag check, the items stay). Judged by the gold of its key.
GOLD_PATH = {
	kind = "money",
	repeatable = false,
	call = function(index)
		MailFSM._api.TakeInboxMoney(index)
	end,
	judge = function(t)
		if GoldOfKey(t.key) >= t.goldBefore then
			return nil
		end
		local idx = MailFSM.FindMailByStableKey(t.key, t.index)
		local h = idx and HeaderAt(idx) or nil
		if not h then
			return "left"
		end
		t.index = idx
		if h.hasItem <= 0 then
			return "emptied"
		end
		return "gold"
	end,
}

-- The judgement of a call of a flight by its mail (JudgeContent). The flight keeps the mail's slot as it moves.
local function JudgeByKey(t)
	local how, idx = JudgeContent(t, t.index)
	t.index = idx
	return how
end

-- LOOT_PATH: AutoLootMailItem, one call that takes the gold and the items of the mail together. The bag room is checked
-- before the call (StartEntry). A mail left partly taken gets its next call, while the call budget lasts.
LOOT_PATH = {
	kind = "items",
	repeatable = true,
	call = function(index)
		MailFSM._api.AutoLootMailItem(index)
	end,
	judge = JudgeByKey,
}

-- PATTERN_PATH: TakeInboxItem for one attachment whose name matches the search pattern. No gold is taken.
PATTERN_PATH = {
	kind = "items",
	search = true,
	repeatable = true,
	call = function(index, slot)
		MailFSM._api.TakeInboxItem(index, slot)
	end,
	judge = JudgeByKey,
}

-- The judgement of the awaited call of a flight. A flight whose call is not sent yet (it waits for the client) is judged by nothing.
---@param t table
---@return string|nil
local function JudgeFlight(t)
	if not t.awaiting then
		return nil
	end
	return t.path.judge(t)
end

-- Whether a confirmed flight counts its mail as opened. A gold take does not (its items count when they are taken).
---@param how string
---@return boolean
local function CountsAsOpened(how)
	return how ~= "gold"
end

-- Attachments a flight's mail lost since its last call was sent (the run summary's item count, approximate when the client is
-- late). A search take removes one matching attachment per call; a gold take removes none.
---@param t table
---@return number
local function TakenSinceSend(t)
	if t.path == GOLD_PATH then
		return 0
	end
	if t.path == PATTERN_PATH then
		return 1
	end
	local idx = MailFSM.FindMailByStableKey(t.key, t.index)
	local h = idx and HeaderAt(idx) or nil
	local left = h and h.hasItem or 0
	local taken = math.max(0, t.itemsAtSend - left)
	t.itemsAtSend = left
	return taken
end

-- The flight is over: its call has its effect in the inbox ("left", "emptied", "gold", or "gone" when no call was needed).
-- The gold of the flight counts now, and the next entry starts at once.
ConfirmFlight = function(t, how)
	if activeTarget == t then
		activeTarget = nil
	end
	t.awaiting = false
	if CountsAsOpened(how) then
		openedCount = openedCount + 1
	end
	if t.path ~= PATTERN_PATH and how ~= "gone" then
		goldCollected = goldCollected + t.money
	end
	if how ~= "gone" then
		itemsTaken = itemsTaken + TakenSinceSend(t)
	end
	Agio.Log("info", "mail", "mail.take.confirm", "Take confirmed", {
		kind = t.kind,
		fingerprint = t.tag,
		how = how,
		attempt = t.attempt,
		sinceSendMs = math.floor((Now() - t.sentAt) * 1000 + 0.5),
	}, nil, currentOpId)
	Notify()
	StepPass()
end

-- Blocks the flight's mail for the rest of the run: one copy of its exact identity, the mail the flight holds now (the nearest mail
-- with its key, which is the mail itself unless it moved). A mail that has left the inbox blocks nothing, and its identical twins
-- are never blocked for it.
---@param t table
local function BlockFlightMail(t)
	local idx = MailFSM.FindMailByStableKey(t.key, t.index)
	local h = idx and HeaderAt(idx) or nil
	if idx and h then
		BlockIdentity(ExactSigAt(idx, h))
	end
end

-- The flight's mail is skipped for the rest of the run: its take is not confirmed in time, the client refused it, or the
-- call budget ran out. Only that mail is blocked (see BlockFlightMail), never its identical twins.
---@param t table
---@param reason string silent | budget | command_pending | mail_failed | max_count
StallFlight = function(t, reason)
	RecordDroppedSnapshot(t.histBefore, t.key, t.index)
	t.histBefore = nil
	if activeTarget == t then
		activeTarget = nil
	end
	t.awaiting = false
	BlockFlightMail(t)
	skippedCount = skippedCount + 1
	Agio.Log("warn", "mail", "fsm.skipStuck", "Skipped mail: its take was not confirmed", {
		kind = t.kind,
		fingerprint = t.tag,
		attempt = t.attempt,
		reason = reason,
	}, nil, currentOpId)
	StepPass()
end

-- The judged effect of an awaited call (see JudgeFlight). A mail left or emptied, or a gold call that is done, confirms the
-- flight. A partly taken mail gets its next call at once while the call budget lasts.
Advance = function(t, how)
	t.awaiting = false
	if t.histBefore then
		RecordHistorySnapshot(t.histBefore, HistoryCurrent(t.key, t.index), how == "gone")
		t.histBefore = nil
	end
	if not t.path.repeatable or how == "left" or how == "emptied" then
		ConfirmFlight(t, how)
		return
	end
	itemsTaken = itemsTaken + TakenSinceSend(t)
	if t.attempt >= t.budget then
		StallFlight(t, "budget")
		return
	end
	t.silences = 0
	FlightSend(t, 0)
end

-- One client call of the flight, sent for the mail at index (the header h was read right before it). The inbox state before
-- the call is the baseline of its judgement.
local function FlightCall(t, index, h)
	t.index = index
	t.key = h.stableKey
	t.sig = h.fingerprint
	t.tag = FingerprintTag(h.fingerprint)
	t.slot = t.pattern and MatchingSlot(index, t.pattern, h.hasItem) or nil
	if t.path == GOLD_PATH then
		t.goldBefore = GoldOfKey(t.key)
	else
		t.keyBefore = KeyCount(t.key)
		t.contentBefore = ContentCount(t.key, t.pattern)
		t.itemsAtSend = h.hasItem
	end
	t.answered = false
	t.awaiting = true
	t.attempt = t.attempt + 1
	t.silences = 0
	t.seq = t.seq + 1
	t.sentAt = Now()
	t.histBefore = HistorySnapshot(index, h)
	local gapMs = lastSendAt and math.floor((t.sentAt - lastSendAt) * 1000 + 0.5) or nil
	lastSendAt = t.sentAt
	runCalls = runCalls + 1
	CallWithoutHooks(t.path.call, index, t.slot)
	Agio.Log("info", "mail", "mail.take.send", "Take sent", {
		kind = t.kind,
		index = index,
		fingerprint = t.tag,
		attempt = t.attempt,
		gapMs = gapMs,
	}, nil, currentOpId)
	SetState("WAIT_UPDATE")
	FlightWatchdog(t)
end

-- Makes the next call of a flight, the mail resolved by its key right now. While the client has a command pending the call
-- waits (polled every COMMAND_POLL_SEC, for at most COMMAND_WAIT_MAX_SEC). A mail that is gone, or a gold call with no gold
-- left, needs no call and is confirmed.
FlightSend = function(t, waited)
	if activeTarget ~= t or t.dbPending then
		return
	end
	if CommandPending() then
		if waited >= COMMAND_WAIT_MAX_SEC then
			StallFlight(t, "command_pending")
			return
		end
		Schedule(COMMAND_POLL_SEC, function()
			FlightSend(t, waited + COMMAND_POLL_SEC)
		end)
		return
	end
	local index, h = ContentIndexOf(t.key, t.index, t.pattern)
	if not index or not h or (t.path == GOLD_PATH and h.money <= 0) then
		ConfirmFlight(t, "gone")
		return
	end
	FlightCall(t, index, h)
end

-- The watchdog of an awaited call: it fires once per period and judges the call again by its key (the confirmation may
-- have been missed). A call still silent after TAKE_SILENCE_MAX periods skips its mail (no second call: it may have applied).
FlightWatchdog = function(t)
	local seq = t.seq
	MailFSM._api.After(TAKE_WATCHDOG_SEC, function()
		Agio.SafeCall("mail", "fsm.flightWatchdog", FlightSilence, t, seq)
	end)
end

FlightSilence = function(t, seq)
	if activeTarget ~= t or t.seq ~= seq or t.dbPending or not t.awaiting then
		return
	end
	local how = JudgeFlight(t)
	if how then
		Advance(t, how)
		return
	end
	t.silences = t.silences + 1
	if t.silences < TAKE_SILENCE_MAX then
		FlightWatchdog(t)
		return
	end
	Agio.Log("warn", "mail", "mail.take.silent", "Take got no inbox update", {
		kind = t.kind,
		fingerprint = t.tag,
		attempt = t.attempt,
	}, nil, currentOpId)
	StallFlight(t, "silent")
end

-- A call the client refused (MAIL_FAILED): the mail is skipped for the rest of the run, with a warning.
---@param t table
---@param itemID any the item the client names in MAIL_FAILED (logged only)
local function FailFlight(t, itemID)
	Agio.Log("warn", "mail", "mail.take.failed", "Take refused by the client (MAIL_FAILED)", {
		kind = t.kind,
		fingerprint = t.tag,
		attempt = t.attempt,
		itemID = itemID,
	}, nil, currentOpId)
	StallFlight(t, "mail_failed")
end

-- The retry after a client database error: the same mail, resolved again by its key. Gone means nothing is left to take.
local function FlightRetry(t)
	if activeTarget ~= t or not t.dbPending then
		return
	end
	t.dbPending = false
	FlightSend(t, 0)
end

-- A client database error while a take is outstanding: the take is not applied. The same mail is resolved again by its key
-- after DB_ERROR_BACKOFF_SEC, up to DB_ERROR_RETRY_MAX times; the next error skips the mail (one toast) and the pass goes
-- on with the next mail. Every occurrence is logged.
local function FlightDatabaseError()
	local t = activeTarget
	if t then
		if t.dbPending then
			Agio.Log("warn", "mail", "mail.error.database", "Client database error while a retry waits", {
				source = "open_all",
				kind = t.kind,
				attempt = t.dbErrors,
				fingerprint = t.tag,
			}, nil, currentOpId)
			return
		end
		t.dbErrors = t.dbErrors + 1
		t.dbPending = true
		t.seq = t.seq + 1 -- disarms the watchdog of the refused call
		Agio.Log("warn", "mail", "mail.error.database", "Client database error on a take: the take is not applied", {
			source = "open_all",
			kind = t.kind,
			attempt = t.dbErrors,
			fingerprint = t.tag,
		}, nil, currentOpId)
		if t.dbErrors > DB_ERROR_RETRY_MAX then
			activeTarget = nil
			t.awaiting = false
			BlockFlightMail(t)
			skippedCount = skippedCount + 1
			Agio.Log("warn", "mail", "mail.error.database.skip", "Mail skipped after repeated client database errors", {
				kind = t.kind,
				fingerprint = t.tag,
				errors = t.dbErrors,
			}, nil, currentOpId)
			if type(dbErrorFn) == "function" then
				Agio.SafeCall("mail", "fsm.dbErrorNotice", dbErrorFn, { fingerprint = t.tag, errors = t.dbErrors })
			end
			StepPass()
			return
		end
		Schedule(DB_ERROR_BACKOFF_SEC, function()
			FlightRetry(t)
		end)
		return
	end
	local head = takeQueue[1]
	if head and head.inFlight then
		if head.dbPending then
			return
		end
		head.dbErrors = head.dbErrors + 1
		head.dbPending = true
		head.watchSeq = head.watchSeq + 1 -- disarms the watchdog of the refused call
		Agio.Log("warn", "mail", "mail.error.database", "Client database error on a queued take: the take is not applied", {
			source = "queue",
			kind = head.kind,
			attempt = head.dbErrors,
			fingerprint = head.tag,
		}, nil, currentOpId)
		if head.dbErrors > DB_ERROR_RETRY_MAX then
			StallHead(head, "database")
			return
		end
		Schedule(DB_ERROR_BACKOFF_SEC, function()
			QueueRetry(head)
		end)
		return
	end
	Agio.Log("warn", "mail", "mail.error.database", "Client database error with no take outstanding", {
		source = "idle",
	}, nil, currentOpId)
end

-- MAIL_SUCCESS or CLOSE_INBOX_ITEM for the awaited call: judged at once when the inbox already shows the effect. Otherwise the
-- call is marked answered and the next inbox update judges it. A gold call has no such event and is judged by its gold.
---@param t table
local function OnFlightAnswered(t)
	if not t.awaiting or t.dbPending or not t.path.repeatable then
		return
	end
	local how = JudgeFlight(t)
	if how then
		Advance(t, how)
		return
	end
	t.answered = true
end

-- Entries of the pass for one scan: the eligible mails, highest index first (the mails a reload adds later join the next scan).
---@return table[]
local function BuildPass()
	SetState("SCAN")
	local out = {}
	local count = InboxCount()
	local sigs = {}
	for i = 1, count do
		sigs[i] = OpenAllSigAt(i) or false
	end
	local blocked = BlockedSlots(sigs, count)
	local copies = {}
	for i = 1, count do
		if sigs[i] then
			copies[sigs[i]] = (copies[sigs[i]] or 0) + 1
		end
	end
	for i = count, 1, -1 do
		if sigs[i] then
			if blocked[i] then
				if copies[sigs[i]] > 1 then
					Agio.Log("info", "mail", "fsm.identical", "Identical mails in the pass: the copy that was given up on is left out", {
						decision = "exclude",
						fingerprint = FingerprintTag(sigs[i]),
						copies = copies[sigs[i]],
						index = i,
					}, nil, currentOpId)
				end
			else
				local h = HeaderAt(i)
				if h then
					out[#out + 1] = { key = h.stableKey, pattern = openPattern, hint = i }
				end
			end
		end
	end
	return out
end

-- Starts one entry of the pass: the mail is resolved by its key now, its path is chosen from what it holds, and its first call
-- goes out (or waits for the client). Returns "started", or "skipped" when nothing is called for it: the mail is gone, no
-- longer eligible, or its items do not fit and it holds no gold to take.
local function StartEntry(e)
	local index, h = ContentIndexOf(e.key, e.hint, e.pattern)
	if not index or not h then
		return "skipped"
	end
	if not e.pattern and not MailMatchesMode(openMode, h.money, h.hasItem) then
		return "skipped"
	end
	local ident = ExactSigAt(index, h)
	if not ident then
		return "skipped"
	end
	-- Identical mails are separate mails: this copy is taken unless every copy of its identity has been given up on.
	local copies = InboxIdentityCount(ident)
	local blocked = blockedCount[ident] or 0
	local take = blocked < copies
	if copies > 1 then
		Agio.Log("info", "mail", "fsm.identical", "Identical mails in the pass: this copy is taken or left out", {
			decision = take and "take" or "skip",
			fingerprint = FingerprintTag(ident),
			copies = copies,
			blocked = blocked,
			index = index,
		}, nil, currentOpId)
	end
	if not take then
		return "skipped"
	end
	local path, attachments
	if e.pattern then
		if not MailHasRoom(index, e.pattern, h.hasItem) then
			SkipNoRoom(ident, index, "open_all")
			return "skipped"
		end
		path = PATTERN_PATH
		attachments = #MatchingAttachments(index, e.pattern, h.hasItem)
	else
		attachments = #ReadAttachments(index, h.hasItem)
		local itemsFit = h.hasItem <= 0 or MailHasRoom(index, nil, h.hasItem)
		if openMode == "gold" or not itemsFit then
			-- Gold only: the items stay in the mail (the gold path has no bag check, so the gold still goes out).
			if h.money <= 0 then
				SkipNoRoom(ident, index, "open_all")
				return "skipped"
			end
			path = GOLD_PATH
		else
			path = LOOT_PATH
		end
	end
	-- The accounting records the mail once, before its first call.
	CaptureTake(index)
	activeTarget = {
		path = path,
		index = index,
		key = h.stableKey,
		sig = h.fingerprint,
		tag = FingerprintTag(h.fingerprint),
		kind = path.kind,
		pattern = path.search and e.pattern or nil,
		money = h.money, -- the gold the mail held when its first call went out (a search takes no gold)
		attempt = 0, -- calls sent for this mail
		budget = attachments + 2, -- one call per attachment, plus two
		dbErrors = 0,
		dbPending = false,
		awaiting = false,
		answered = false,
		silences = 0,
		seq = 0,
		sentAt = 0,
		keyBefore = 0,
		contentBefore = 0,
		goldBefore = 0,
		itemsAtSend = 0,
	}
	SetState("LOOT")
	FlightSend(activeTarget, 0)
	return "started"
end

-- The pass has no eligible mail left: the scan is over, in every mode (a search covers the visible mails only). The loaded
-- mails are done. When the server still holds more than the inbox shows, the player is told how many are left and presses
-- Refrescar for them (MailFSM.RefreshInbox): nothing is refreshed by the pass itself.
local function EndOfScan()
	local numItems, totalItems = MailFSM._api.GetInboxNumItems()
	numItems = tonumber(numItems) or 0
	totalItems = tonumber(totalItems) or numItems
	if totalItems > numItems then
		NotifyOpenAll("more_left", { visible = numItems, total = totalItems })
	end
	FinishOpenAll()
end

-- Starts the next entry of the pass. When the pass has no entry left it scans again (the only scan of a pass) and, when that
-- finds nothing, ends the run or refreshes the inbox. Runs at once after each confirmed take: no timer.
StepPass = function()
	while opKind == "open" and activeTarget == nil do
		if passList == nil or passPos >= #passList then
			passList = BuildPass()
			passPos = 0
			if #passList == 0 then
				passList = nil
				EndOfScan()
				return
			end
		end
		passPos = passPos + 1
		if StartEntry(passList[passPos]) == "started" then
			return
		end
	end
end

---@param mode string|nil "all" (gold and items) | "gold" (the gold only); any other value is "all"
---@param pattern string|nil the inbox search: "all" then takes only the matching attachments of the visible mails (no gold);
---the gold mode ignores it
---@return boolean, string|nil reason: busy while the take queue holds entries
function MailFSM.StartOpenAll(mode, pattern)
	if #takeQueue > 0 or activeTarget ~= nil then
		return false, "busy"
	end
	if state ~= "IDLE" then
		MailFSM.Stop("restarted")
	end
	local m = (mode == "gold") and "gold" or "all"
	runToken = runToken + 1
	currentOpId = NextOpId("open")
	opKind = "open"
	openMode = m
	-- The Buzón search is a view filter: Open All takes every eligible mail whatever the search shows.
	openPattern = nil
	blockedCount = {}
	activeTarget = nil
	passList = nil
	passPos = 0
	openedCount = 0
	goldCollected = 0
	skippedCount = 0
	noRoomSkips = 0
	lastReason = nil
	runStartedAt = Now()
	runCalls = 0
	itemsTaken = 0
	SetOpeningAll(true)
	Agio.Log("info", "mail", "fsm.startOpen", "Started Open All FSM", {
		mode = m,
		search = openPattern ~= nil,
		eligible = OpenAllPending(),
	}, nil, currentOpId)
	StepPass()
	return true
end

-- =========================================================================
-- WoW Event Dispatch (also directly callable in offline tests)
-- =========================================================================

-- The client's own error texts of the mailbox, read once at load (nil when a global is missing: nothing matches).
local INV_FULL_TEXT = Agio.Strings.ClientText("ERR_INV_FULL")
local MAX_COUNT_TEXT = Agio.Strings.ClientText("ERR_ITEM_MAX_COUNT")
local MAIL_DATABASE_ERROR_TEXT = Agio.Strings.ClientText("ERR_MAIL_DATABASE_ERROR")

local function IsInvFullError(msg)
	return INV_FULL_TEXT ~= nil and type(msg) == "string" and msg == INV_FULL_TEXT
end

local function IsMaxCountError(msg)
	return MAX_COUNT_TEXT ~= nil and type(msg) == "string" and msg == MAX_COUNT_TEXT
end

-- The client's "Internal mail database error" on a take.
local function IsMailDatabaseError(msg)
	return MAIL_DATABASE_ERROR_TEXT ~= nil and type(msg) == "string" and msg == MAIL_DATABASE_ERROR_TEXT
end

-- A successful send makes the recipient a recent one (Modules/MailContacts.lua).
local function RememberRecipient(dest)
	local contacts = Agio.MODULES.MailContacts
	if contacts and contacts.RememberRecent then
		contacts.RememberRecent(dest)
	end
end

-- Whether a take event's mail index is the mail of the entry: no index (MAIL_SUCCESS carries an item, not a slot), the
-- entry's slot, or a slot that still holds the entry's stable key.
---@param idx any
---@param key string
---@param hint number|nil
---@return boolean
local function EventIndexTargets(idx, key, hint)
	if idx == nil or idx == hint then
		return true
	end
	local h = type(idx) == "number" and HeaderAt(idx) or nil
	return h ~= nil and h.stableKey == key
end

---@param event string
function MailFSM.OnWoWEvent(event, arg1, arg2)
	if event == "MAIL_SHOW" then
		mailboxOpen = true
		return
	end
	if event == "MAIL_CLOSED" then
		mailboxOpen = false
		refreshCheck = nil
		-- Snapshots of the calls still outstanding are recorded while the inbox can still be read.
		if activeTarget then
			RecordDroppedSnapshot(activeTarget.histBefore, activeTarget.key, activeTarget.index)
			activeTarget.histBefore = nil
		end
		if takeQueue[1] then
			RecordDroppedSnapshot(takeQueue[1].histBefore, takeQueue[1].key, takeQueue[1].hint)
			takeQueue[1].histBefore = nil
		end
		if readerTake then
			RecordDroppedSnapshot(readerTake.before, readerTake.key, readerTake.hint)
			readerTake = nil
		end
		-- Stop runs before the flight is cleared, so an unconfirmed take is logged as such. The queue is emptied first: nothing
		-- starts when the mailbox opens again. A call still outstanding is moot once it closes.
		ClearQueue("mail_closed")
		noRoomSkips = 0
		if state ~= "IDLE" or activeTarget ~= nil then
			MailFSM.Stop("mail_closed")
		end
		activeTarget = nil
		lastSendAt = nil
		return
	end

	if event == "MAIL_OPEN_ALL_CANCELED" then
		-- The client stopped the Open All: the pass stops with it, as Stop does.
		if opKind == "open" then
			MailFSM.Stop("open_all_canceled")
		end
		return
	end

	if event == "MAIL_INBOX_UPDATE" then
		-- The queued entries follow their mails through the shift of this update before anything is judged.
		ReanchorQueue()
		-- The reader's single take is recorded by the first update after it (its snapshot was read before the call).
		if readerTake then
			local rt = readerTake
			readerTake = nil
			RecordHistorySnapshot(rt.before, HistoryCurrent(rt.key, rt.hint))
		end
		local t = activeTarget
		if t then
			if not t.dbPending then
				local how = JudgeFlight(t)
				if how then
					Advance(t, how)
				end
			end
		else
			OnTakeInboxUpdate()
		end
		-- The answer of the player's refresh (MailFSM.RefreshInbox): the inbox counts after it, logged once.
		if refreshCheck then
			local before = refreshCheck
			refreshCheck = nil
			local numItems, totalItems = MailFSM._api.GetInboxNumItems()
			numItems = tonumber(numItems) or 0
			totalItems = tonumber(totalItems) or numItems
			Agio.Log("info", "mail", "fsm.refresh.result", "Inbox refresh answered", {
				visible = numItems,
				total = totalItems,
				gained = numItems - before.visible,
			}, (Now() - before.at) * 1000, currentOpId)
		end
		return
	end

	if event == "MAIL_SEND_SUCCESS" then
		if opKind == "send" and state == "WAIT_ACK" then
			local copper = BatchMoney(sendBatchIndex)
			local carried = copper > 0
			local lastBatch = sendBatchIndex >= #sendBatches
			if carried then
				Agio.Log("info", "mail", "send.money", "Gold sent with the mail", {
					batch = sendBatchIndex,
					copper = copper,
				}, (Now() - sendAckStartedAt) * 1000, currentOpId)
			end
			Agio.SafeCall("mail", "fsm.recent", RememberRecipient, sendDest)
			sentBatches = sentBatches + 1
			NotifySendDone(true, "sent", lastBatch)
			sendBatchIndex = sendBatchIndex + 1
			runToken = runToken + 1
			Notify()
			Schedule(GetThrottleSec(), StepSendBatch)
		end
		return
	end

	if event == "MAIL_SUCCESS" then
		if activeTarget then
			OnFlightAnswered(activeTarget)
		else
			local head = takeQueue[1]
			if HeadInFlight() and not head.dbPending then
				OnQueueAnswered(head)
			end
		end
		return
	end

	if event == "CLOSE_INBOX_ITEM" then
		local t = activeTarget
		if t then
			if EventIndexTargets(arg1, t.key, t.index) then
				OnFlightAnswered(t)
			end
			return
		end
		local head = takeQueue[1]
		if HeadInFlight() and not head.dbPending and EventIndexTargets(arg1, head.key, head.hint) then
			OnQueueAnswered(head)
		end
		return
	end

	if event == "MAIL_FAILED" then
		if opKind == "send" and state == "WAIT_ACK" then
			Agio.Log("error", "mail", "fsm.sendFailed", "MAIL_FAILED received during bulk send", {
				batch = sendBatchIndex,
				carriesMoney = BatchMoney(sendBatchIndex) > 0,
			}, nil, currentOpId)
			NotifySendDone(false, "mail_failed", false)
			MailFSM.Stop("mail_failed")
			return
		end
		local t = activeTarget
		if t then
			if not t.dbPending then
				FailFlight(t, arg1)
			end
			return
		end
		local head = takeQueue[1]
		if HeadInFlight() and not head.dbPending then
			StallHead(head, "failed")
		end
		return
	end

	if event == "UI_ERROR_MESSAGE" then
		local msg = (type(arg2) == "string") and arg2 or arg1
		if IsMailDatabaseError(msg) then
			FlightDatabaseError()
			return
		end
		-- A full-bag error skips the mail whose take it refused (the same skip as a mail that does not fit); the run goes on.
		if IsInvFullError(msg) then
			local t = activeTarget
			if opKind == "open" and t and not t.dbPending then
				activeTarget = nil
				t.awaiting = false
				local idx = MailFSM.FindMailByStableKey(t.key, t.index)
				local ident = idx and ExactSigAt(idx) or nil
				SkipNoRoom(ident, idx or t.index, "client")
				StepPass()
			elseif HeadInFlight() and not takeQueue[1].dbPending then
				SkipHeadNoRoom(takeQueue[1])
			end
			return
		end
		-- The client's unique / max count refusal: the mail whose take it refused is skipped at once, as an Open All flight is,
		-- and a queued take is stalled (with reason max_count) instead of waiting for the watchdog.
		if IsMaxCountError(msg) then
			local t = activeTarget
			if t then
				RecordDroppedSnapshot(t.histBefore, t.key, t.index)
				t.histBefore = nil
				t.awaiting = false
				BlockFlightMail(t)
				skippedCount = skippedCount + 1
				Agio.Log("warn", "mail", "fsm.uiErrUnique", "Blocked unique/max-count mail and continuing", {
					fingerprint = t.tag,
					msg = msg,
				}, nil, currentOpId)
				activeTarget = nil
				StepPass()
			elseif HeadInFlight() and not takeQueue[1].dbPending then
				Agio.Log("warn", "mail", "mail.queue.uiErrUnique", "Queued take refused: unique or max count", {
					fingerprint = takeQueue[1].tag,
					msg = msg,
				}, nil, currentOpId)
				StallHead(takeQueue[1], "max_count")
			end
		end
		return
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	local WOW_EVENTS = {
		"MAIL_SHOW",
		"MAIL_INBOX_UPDATE",
		"MAIL_CLOSED",
		"MAIL_OPEN_ALL_CANCELED",
		"UI_ERROR_MESSAGE",
		"MAIL_SEND_SUCCESS",
		"MAIL_SUCCESS",
		"CLOSE_INBOX_ITEM",
		"MAIL_FAILED",
	}
	for i = 1, #WOW_EVENTS do
		local ev = WOW_EVENTS[i]
		Agio.Events.RegisterWoWEvent(ev, function(_, ...)
			MailFSM.OnWoWEvent(ev, ...)
		end)
	end
end
-- Sets the send-done callback used by the panel: fn(info) with
