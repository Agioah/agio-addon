-- Fast loot: takes the whole corpse at once, with no loot window, also while Shift is held. Preference
-- `fastLootEnabled`, edited only in the configuration window. While it is on, the game's own auto loot CVar is set to
-- "1" (at login, and at once when the player turns it on). While it is off the handler does nothing and the CVar is
-- left as the player has it.
--
-- A loot session starts at the first LOOT_READY or LOOT_OPENED when none is open. It ends at LOOT_CLOSED, when the
-- addon closes an empty window, when the preference is turned off, or SESSION_MAX seconds after its start (the window
-- is then left alone; only the session state is released). While a session is open every other loot event is only
-- logged and ignored, so a second press never takes twice.
--
-- Takes: one slot per PACE seconds, back to front (taking a slot shifts only the slots above it). A slot is a candidate
-- when it is an item, money or currency slot, not locked, has fewer than MAX_ATTEMPTS takes, fits the bags and has no
-- bind confirm pending. Only one take is in flight: the next one waits for LOOT_SLOT_CLEARED, or for RETRY_AFTER seconds
-- after which the slot is tried again. The result of a take is the client's LOOT_SLOT_CLEARED, never the item count.
--
-- Verification (every VERIFY_EVERY ticks): an empty window with nothing in flight is closed by the addon (outcome
-- looted). With items still there DEADLINE seconds after the start, the native loot window is handed over to the player:
-- it is restored to UIParent, shown if it is not, and the takes stop. The same hand over happens at once on a client
-- blocker: a full bag, an item at its maximum count or a group roll (UI_ERROR_MESSAGE), or a bind-on-pickup confirm
-- (LOOT_BIND_CONFIRM). The addon never confirms a bind-on-pickup item and never closes or hides a window that still has
-- items.
--
-- While the session takes, the native loot window is parked under a hidden frame, so the player does not see it flash.
-- It is restored when the session hands over, ends, or the preference is turned off.
--
-- Logs (module `fastloot`, one op id per session): `fastloot.start` (info), `fastloot.take` (debug), `fastloot.take.timeout`
-- (debug), `fastloot.slot.cleared` (debug, with latency), `fastloot.blocker` (info), `fastloot.handover` (info),
-- `fastloot.slot.left` (debug, one per slot still there with its reason), `fastloot.end` (info, with the outcome looted,
-- handed_over, closed, empty, disabled or expired, the takes, the items and the duration). Any failed client call is logged
-- at warn. No item names are logged.
local Agio = _G.Agio or {}
_G.Agio = Agio

-- Part of Agio_Farm: without that addon there is no fast loot, and the core registers no loot event.
local FastLoot = {}
Agio.FastLoot = FastLoot

local MODULE = "fastloot"
local PREFERENCE = "fastLootEnabled"
local CVAR = "autoLootDefault"
local PACE = 0.05 -- seconds between two ticks; a tick takes at most one slot
local VERIFY_EVERY = 5 -- ticks between two verifications: 0.25 s
local RETRY_AFTER = 0.5 -- seconds a take waits for LOOT_SLOT_CLEARED before the slot is tried again
local MAX_ATTEMPTS = 2 -- takes per slot in one session
local DEADLINE = 3 -- seconds after the start, with items left, before the window is handed over
local SESSION_MAX = 10 -- seconds after the start after which the session is released, even without LOOT_CLOSED
local EPSILON = 0.000001

local EVENT_CONFIG = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"

-- The loot session in progress, or nil. `id` is never reused: a timer scheduled by an earlier session finds another id
-- (or none) and does nothing.
local session = nil
local sessionCounter = 0
-- The hidden frame the native loot window is parked under while a session takes. Created once, on the first park.
local parkFrame = nil
local warnedNoBagApi = false

local function Now()
	if type(_G.GetTime) == "function" then
		return tonumber(_G.GetTime()) or 0
	end
	return 0
end

local function Ms(seconds)
	return math.floor(seconds * 1000 + 0.5)
end

local function Enabled()
	return Agio.Config ~= nil and Agio.Config.Get(PREFERENCE) == true
end

local function ItemCount()
	local n = type(_G.GetNumLootItems) == "function" and _G.GetNumLootItems() or 0
	return tonumber(n) or 0
end

-- Schedules `fn` after `seconds` on the client's timer. Without a timer the chain stops and is logged.
local function Later(seconds, fn)
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(seconds, fn)
		return
	end
	Agio.Log("warn", MODULE, "fastloot.timer.missing", "C_Timer.After is not available")
end

-- Calls a client function under pcall. A failure is logged at warn and returns nothing; success returns every value.
local function Guard(run, name, ok, ...)
	if ok then
		return ...
	end
	Agio.Log("warn", MODULE, "fastloot.client.failed", "A client call failed", {
		call = name,
		error = tostring((...)),
	}, nil, run and run.op)
	return nil
end

local function CallClient(run, name, fn, ...)
	if type(fn) ~= "function" then
		Agio.Log("warn", MODULE, "fastloot.client.missing", "A client function is not available", { call = name }, nil, run and run.op)
		return nil
	end
	return Guard(run, name, pcall(fn, ...))
end

-- Loot slot types: Enum.LootSlotType when the client has it, the older LOOT_SLOT_* globals, then the known values 1, 2, 3.
local function LootTypes()
	local e = _G.Enum and _G.Enum.LootSlotType
	if type(e) == "table" and e.Item ~= nil then
		return { item = e.Item, money = e.Money, currency = e.Currency }
	end
	return {
		item = _G.LOOT_SLOT_ITEM or 1,
		money = _G.LOOT_SLOT_MONEY or 2,
		currency = _G.LOOT_SLOT_CURRENCY or 3,
	}
end

local function SlotType(run, slot)
	local kind = CallClient(run, "GetLootSlotType", _G.GetLootSlotType, slot)
	return tonumber(kind)
end

-- The locked flag of a slot: the 6th return of GetLootSlotInfo (icon, name, quantity, currencyID, quality, locked, ...).
local function SlotLocked(run, slot)
	local _, _, _, _, _, locked = CallClient(run, "GetLootSlotInfo", _G.GetLootSlotInfo, slot)
	return locked == true
end

local function ItemIdOfSlot(run, slot)
	local link = CallClient(run, "GetLootSlotLink", _G.GetLootSlotLink, slot)
	if type(link) ~= "string" then
		return nil
	end
	return tonumber(link:match("item:(%d+)"))
end

-- Bag fit (own implementation). The backpack and the bags: LastBagIndex is the highest bag index read.
local function LastBagIndex()
	local last = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or _G.NUM_BAG_SLOTS or 4
	if Agio.Client and type(Agio.Client.LastBagIndex) == "function" then
		return Agio.Client.LastBagIndex(last)
	end
	return last
end

local function ReagentBagIndex()
	if Agio.Client and type(Agio.Client.ReagentBagIndex) == "function" then
		return Agio.Client.ReagentBagIndex()
	end
	return nil
end

-- True/false when the client marks the item as a crafting reagent, nil when it gives no answer.
local function CraftingReagentFlag(itemId)
	local client = Agio.Client
	if not client or type(client.GetItemInfo) ~= "function" then
		return nil
	end
	local ok, packed = Agio.SafeCall(MODULE, "fastloot.bags.reagent", function()
		return { client.GetItemInfo(itemId) }
	end)
	if not ok or type(packed) ~= "table" then
		return nil
	end
	local first = packed[1]
	if type(first) == "table" then
		first = first.isCraftingReagent
	else
		first = packed[17]
	end
	-- A plain false is an answer ("not a reagent") and must not become nil.
	if type(first) == "boolean" then
		return first
	end
	return nil
end

-- True when the two bag family masks share a bit. Plain arithmetic: Lua 5.1 has no bit operators.
local function SharesBit(a, b)
	local p = 1
	while p <= a and p <= b do
		if math.floor(a / p) % 2 == 1 and math.floor(b / p) % 2 == 1 then
			return true
		end
		p = p * 2
	end
	return false
end

local function BagApiReady()
	local c = _G.C_Container
	local hasFree = (c and type(c.GetContainerNumFreeSlots) == "function") or type(_G.GetContainerNumFreeSlots) == "function"
	local hasItemId = (c and type(c.GetContainerItemID) == "function") or type(_G.GetContainerItemID) == "function"
	return hasFree and hasItemId
end

local function BagSlotCount(bag)
	local c = _G.C_Container
	if c and type(c.GetContainerNumSlots) == "function" then
		return c.GetContainerNumSlots(bag) or 0
	end
	if type(_G.GetContainerNumSlots) == "function" then
		return _G.GetContainerNumSlots(bag) or 0
	end
	return 0
end

-- The itemID of a bag slot, nil when the slot is empty.
local function BagSlotItemId(bag, slot)
	local c = _G.C_Container
	if c and type(c.GetContainerItemID) == "function" then
		return c.GetContainerItemID(bag, slot)
	end
	return _G.GetContainerItemID(bag, slot)
end

-- numFreeSlots and bag family of a bag.
local function FreeSlots(bag)
	local c = _G.C_Container
	if c and type(c.GetContainerNumFreeSlots) == "function" then
		return c.GetContainerNumFreeSlots(bag)
	end
	return _G.GetContainerNumFreeSlots(bag)
end

-- An item fits when a bag already holds a stack of it, or a bag with free slots takes its family. Money and currency
-- always fit. The stack is not read for its count (the inventory core owns the counts): a full stack is not told apart
-- from one with room, so a take into a full stack is refused by the client (ERR_INV_FULL or ERR_ITEM_MAX_COUNT), and that
-- blocker stops the takes and hands the window over. When the bag API is missing the item is assumed to fit, for the same
-- reason.
local function BagFits(run, itemId)
	if itemId == nil then
		return true
	end
	if not BagApiReady() then
		if not warnedNoBagApi then
			warnedNoBagApi = true
			Agio.Log("debug", MODULE, "fastloot.bags.unknown", "Bag API not available: items are taken without the bag check", nil, nil, run and run.op)
		end
		return true
	end
	local last = LastBagIndex()
	for bag = 0, last do
		for slot = 1, BagSlotCount(bag) do
			if BagSlotItemId(bag, slot) == itemId then
				return true
			end
		end
	end
	local itemFamily = 0
	if type(_G.GetItemFamily) == "function" then
		local family = _G.GetItemFamily(itemId)
		itemFamily = tonumber(family) or 0
	end
	local reagentBag = ReagentBagIndex()
	local isReagent = nil
	local function ReagentItem()
		if isReagent == nil then
			local flag = CraftingReagentFlag(itemId)
			if flag ~= nil then
				isReagent = flag
			else
				isReagent = itemFamily ~= 0
			end
		end
		return isReagent
	end
	for bag = 0, last do
		local free, family = FreeSlots(bag)
		free = tonumber(free) or 0
		family = tonumber(family) or 0
		if free > 0 then
			if bag == reagentBag then
				if ReagentItem() then
					return true
				end
			elseif family == 0 or SharesBit(family, itemFamily) then
				return true
			end
		end
	end
	return false
end

-- The kind of a candidate slot, or nil when the slot is not a take now. Returns the kind and the locked flag.
local function Candidate(run, slot)
	if run.pending[slot] or run.bindPending[slot] then
		return nil
	end
	if (run.attempts[slot] or 0) >= MAX_ATTEMPTS then
		return nil
	end
	local kind = SlotType(run, slot)
	local types = LootTypes()
	if kind ~= types.item and kind ~= types.money and kind ~= types.currency then
		return nil
	end
	if SlotLocked(run, slot) then
		return nil
	end
	if kind == types.item and not BagFits(run, ItemIdOfSlot(run, slot)) then
		return nil
	end
	return kind
end

-- The highest candidate slot, back to front, with its kind.
local function PickCandidate(run)
	for slot = ItemCount(), 1, -1 do
		local kind = Candidate(run, slot)
		if kind ~= nil then
			return slot, kind
		end
	end
	return nil
end

-- The reason one slot is left to the player: a bind confirm, a locked slot, no room in the bags, or the reason of the
-- hand over.
local function SlotLeftReason(run, slot, handoverReason)
	if run.bindPending[slot] then
		return "bind"
	end
	if SlotLocked(run, slot) then
		return "locked"
	end
	if SlotType(run, slot) == LootTypes().item and not BagFits(run, ItemIdOfSlot(run, slot)) then
		return "no_room"
	end
	return handoverReason
end

-- Parking: the native loot window is moved under a hidden frame while the session takes. It is never hidden itself, so
-- its OnHide (which closes the loot) never runs.
local function SetFrameParent(run, frame, parent)
	local ok, err = pcall(frame.SetParent, frame, parent)
	if not ok then
		Agio.Log("warn", MODULE, "fastloot.park.failed", "SetParent on the loot window failed", { error = tostring(err) }, nil, run and run.op)
	end
	return ok
end

local function Park(run)
	local frame = _G.LootFrame
	if frame == nil then
		Agio.Log("debug", MODULE, "fastloot.park.skipped", "No loot window frame: the takes run without parking", nil, nil, run.op)
		return
	end
	if parkFrame == nil then
		if type(_G.CreateFrame) ~= "function" then
			Agio.Log("debug", MODULE, "fastloot.park.skipped", "CreateFrame is not available: the takes run without parking", nil, nil, run.op)
			return
		end
		parkFrame = CallClient(run, "CreateFrame", _G.CreateFrame, "Frame", nil, _G.UIParent)
		if parkFrame == nil then
			return
		end
		CallClient(run, "parkFrame:Hide", parkFrame.Hide, parkFrame)
	end
	run.parked = SetFrameParent(run, frame, parkFrame)
	Agio.Log("debug", MODULE, "fastloot.park", "Loot window parked", { parked = run.parked }, nil, run.op)
end

local function RestoreWindow(run)
	if not run.parked then
		return
	end
	run.parked = false
	local frame = _G.LootFrame
	local parent = _G.UIParent
	if frame == nil or parent == nil then
		Agio.Log("warn", MODULE, "fastloot.park.failed", "Loot window cannot be restored: frame or UIParent is missing", nil, nil, run.op)
		return
	end
	SetFrameParent(run, frame, parent)
	Agio.Log("debug", MODULE, "fastloot.unpark", "Loot window restored to the screen", nil, nil, run.op)
end

-- Shows the loot window for the player when it is not shown and something is left in it.
local function ShowWindow(run)
	local frame = _G.LootFrame
	if frame == nil then
		return
	end
	if CallClient(run, "LootFrame:IsShown", frame.IsShown, frame) then
		return
	end
	if type(_G.ShowUIPanel) == "function" then
		CallClient(run, "ShowUIPanel", _G.ShowUIPanel, frame)
	else
		CallClient(run, "LootFrame:Show", frame.Show, frame)
	end
end

local function CloseWindow(run)
	if type(_G.CloseLoot) ~= "function" then
		Agio.Log("warn", MODULE, "fastloot.close.failed", "CloseLoot is not available", nil, nil, run.op)
		return
	end
	local ok, err = pcall(_G.CloseLoot)
	if not ok then
		Agio.Log("warn", MODULE, "fastloot.close.failed", "CloseLoot failed", { error = tostring(err) }, nil, run.op)
	end
end

-- Ends the session with its outcome. The window is restored first. A session that already ended is left alone.
local function Finish(run, outcome)
	if session ~= run then
		return
	end
	session = nil
	RestoreWindow(run)
	Agio.Log("info", MODULE, "fastloot.end", "Fast loot session ended", {
		outcome = outcome,
		takes = run.takes,
		items = run.items,
		itemsLeft = ItemCount(),
		reason = run.handoverReason,
	}, Ms(Now() - run.startSec), run.op)
end

-- Gives the loot window to the player: the takes stop, the window is restored and shown, and every slot left is logged
-- with its reason. The session stays open until the window closes or SESSION_MAX passes.
local function HandOver(run, reason)
	if run.handedOver then
		return
	end
	run.handedOver = true
	run.handoverReason = reason
	RestoreWindow(run)
	local left = ItemCount()
	if left > 0 then
		ShowWindow(run)
	end
	Agio.Log("info", MODULE, "fastloot.handover", "Fast loot hands the loot window to the player", {
		itemsLeft = left,
		reason = reason,
	}, nil, run.op)
	for slot = 1, left do
		Agio.Log("debug", MODULE, "fastloot.slot.left", "Fast loot left a slot to the player", {
			slot = slot,
			reason = SlotLeftReason(run, slot, reason),
		}, nil, run.op)
	end
end

local function Blocker(run, reason, slot)
	if run.handedOver then
		Agio.Log("debug", MODULE, "fastloot.skip", "Blocker ignored: the window is already with the player", { reason = reason }, nil, run.op)
		return
	end
	Agio.Log("info", MODULE, "fastloot.blocker", "Fast loot stopped by the client", { reason = reason, slot = slot }, nil, run.op)
	HandOver(run, reason)
end

-- The blocker a client error message stands for, or nil.
local function BlockerReasonOf(message)
	if type(message) ~= "string" then
		return nil
	end
	if message == _G.ERR_INV_FULL then
		return "bags_full"
	end
	if message == _G.ERR_ITEM_MAX_COUNT then
		return "max_count"
	end
	if message == _G.ERR_LOOT_ROLL_PENDING then
		return "roll"
	end
	return nil
end

-- One take. The attempt is counted before the call; a failing call releases the slot for the next tick.
local function TakeSlot(run, slot, kind)
	local attempt = (run.attempts[slot] or 0) + 1
	run.attempts[slot] = attempt
	run.takes = run.takes + 1
	run.pending[slot] = Now()
	Agio.Log("debug", MODULE, "fastloot.take", "Fast loot takes a slot", {
		slot = slot,
		type = kind,
		locked = false,
		attempt = attempt,
	}, nil, run.op)
	if type(_G.LootSlot) ~= "function" then
		run.pending[slot] = nil
		Agio.Log("warn", MODULE, "fastloot.slot.failed", "LootSlot is not available", { slot = slot }, nil, run.op)
		return
	end
	local ok, err = pcall(_G.LootSlot, slot)
	if not ok then
		run.pending[slot] = nil
		Agio.Log("warn", MODULE, "fastloot.slot.failed", "LootSlot failed", {
			slot = slot,
			attempt = attempt,
			error = tostring(err),
		}, nil, run.op)
	end
end

-- Verification: releases the takes that waited too long, closes an empty window, or hands over at the deadline.
local function Verify(run)
	local now = Now()
	local stale = {}
	for slot, at in pairs(run.pending) do
		if now - at > RETRY_AFTER + EPSILON then
			stale[#stale + 1] = slot
		end
	end
	for _, slot in ipairs(stale) do
		run.pending[slot] = nil
		Agio.Log("debug", MODULE, "fastloot.take.timeout", "Take not confirmed in time: the slot may be tried again", {
			slot = slot,
			attempt = run.attempts[slot] or 0,
		}, nil, run.op)
	end
	local left = ItemCount()
	if left == 0 and next(run.pending) == nil and next(run.bindPending) == nil then
		Finish(run, "looted")
		CloseWindow(run)
		return
	end
	if left > 0 and now - run.startSec >= DEADLINE - EPSILON then
		HandOver(run, "deadline")
	end
end

-- One step of the session: at most one take, then a verification every VERIFY_EVERY ticks.
local function Step(run)
	run.tickCount = run.tickCount + 1
	if next(run.pending) == nil and next(run.bindPending) == nil then
		local slot, kind = PickCandidate(run)
		if slot ~= nil then
			TakeSlot(run, slot, kind)
		end
	end
	if run.tickCount % VERIFY_EVERY == 0 and session == run then
		Verify(run)
	end
	return true
end

local Tick

-- The tick chain of one session. A step that fails hands the window over (the player is never left without it).
Tick = function(id)
	local run = session
	if run == nil or run.id ~= id or run.handedOver then
		return
	end
	local ok, err = pcall(Step, run)
	if not ok then
		Agio.Log("warn", MODULE, "fastloot.step.failed", "Fast loot step failed", { error = tostring(err) }, nil, run.op)
		HandOver(run, "error")
		return
	end
	if session == run and not run.handedOver then
		Later(PACE, function()
			Tick(id)
		end)
	end
end

-- Session expiry: the state is released, the window is not touched.
local function Expire(id)
	local run = session
	if run == nil or run.id ~= id then
		return
	end
	Finish(run, "expired")
end

-- A loot event opens a session. While one is open the event is the same window again and is only logged.
local function OnLootEvent(eventName)
	if not Enabled() then
		Agio.Log("debug", MODULE, "fastloot.skip", "Loot event ignored: fast loot is off", { event = eventName })
		return
	end
	if session ~= nil then
		Agio.Log("debug", MODULE, "fastloot.skip", "Loot event ignored: this loot session is already open", {
			event = eventName,
			handedOver = session.handedOver,
		})
		return
	end
	sessionCounter = sessionCounter + 1
	local run = {
		id = sessionCounter,
		op = Agio.NewOp(MODULE),
		startSec = Now(),
		items = ItemCount(),
		listCount = ItemCount(),
		takes = 0,
		attempts = {},
		pending = {},
		bindPending = {},
		handedOver = false,
		handoverReason = nil,
		parked = false,
		tickCount = 0,
	}
	session = run
	Agio.Log("info", MODULE, "fastloot.start", "Fast loot session started", {
		event = eventName,
		items = run.items,
	}, nil, run.op)
	if run.items <= 0 then
		Finish(run, "empty")
		CloseWindow(run)
		return
	end
	Park(run)
	local id = run.id
	Later(SESSION_MAX, function()
		Expire(id)
	end)
	Later(PACE, function()
		Tick(id)
	end)
end

-- The client closed the window. A session that handed the window over ends as handed_over, any other as closed.
local function OnClosed()
	local run = session
	if run == nil then
		Agio.Log("debug", MODULE, "fastloot.closed", "Loot window closed with no fast loot session")
		return
	end
	Finish(run, run.handedOver and "handed_over" or "closed")
end

-- Sets the game's auto loot CVar to "1". A failing call is logged at warn and reported as false.
---@param reason string "login" or "toggle"
---@return boolean
local function EnableClientAutoLoot(reason)
	if type(_G.SetCVar) ~= "function" then
		Agio.Log("warn", MODULE, "fastloot.cvar.failed", "SetCVar is not available", { cvar = CVAR, reason = reason })
		return false
	end
	local ok, err = pcall(_G.SetCVar, CVAR, "1")
	if not ok then
		Agio.Log("warn", MODULE, "fastloot.cvar.failed", "SetCVar failed", {
			cvar = CVAR,
			reason = reason,
			error = tostring(err),
		})
		return false
	end
	Agio.Log("info", MODULE, "fastloot.cvar", "Game auto loot CVar set", { cvar = CVAR, value = "1", reason = reason })
	return true
end

-- Turning the preference off ends the session at once; its scheduled ticks and expiry then do nothing.
local function OnPreferenceOff()
	local run = session
	if run == nil then
		return
	end
	Finish(run, "disabled")
end

-- When a cleared slot leaves the list, the items above it move down one slot: the per-slot take counts move with them,
-- so an item that failed twice is not tried again as a new slot. Called only when the item count dropped: a client that
-- keeps the cleared slot in place (an empty slot, same count) keeps every index, and nothing moves.
local function ShiftAfterClear(run, slot)
	local top = 0
	for k in pairs(run.attempts) do
		if k > top then
			top = k
		end
	end
	for k = slot, top do
		run.attempts[k] = run.attempts[k + 1]
	end
end

---@return boolean
function FastLoot.IsEnabled()
	return Enabled()
end

-- True while a session takes items (the window is not yet with the player).
---@return boolean
function FastLoot.IsBusy()
	return session ~= nil and not session.handedOver
end

-- Registration at load: the loot events, the client errors and bind confirms of an open session, the login CVar and the
-- live preference. The handlers do nothing while no session is open.
if Agio.Events and Agio.Events.RegisterWoWEvent and Agio.Events.On then
	Agio.Events.RegisterWoWEvent("LOOT_READY", function()
		OnLootEvent("LOOT_READY")
	end)
	Agio.Events.RegisterWoWEvent("LOOT_OPENED", function()
		OnLootEvent("LOOT_OPENED")
	end)
	Agio.Events.RegisterWoWEvent("LOOT_CLOSED", OnClosed)
	Agio.Events.RegisterWoWEvent("LOOT_SLOT_CLEARED", function(_, slot)
		local run = session
		if run == nil then
			return
		end
		local count = ItemCount()
		if count < run.listCount then
			ShiftAfterClear(run, slot)
		end
		run.listCount = count
		local at = run.pending[slot]
		if at == nil then
			return
		end
		run.pending[slot] = nil
		Agio.Log("debug", MODULE, "fastloot.slot.cleared", "Client confirmed the take", {
			slot = slot,
			latencyMs = Ms(Now() - at),
		}, nil, run.op)
	end)
	Agio.Events.RegisterWoWEvent("UI_ERROR_MESSAGE", function(_, _, message)
		local run = session
		if run == nil or run.handedOver then
			return
		end
		local reason = BlockerReasonOf(message)
		if reason then
			Blocker(run, reason)
		end
	end)
	Agio.Events.RegisterWoWEvent("LOOT_BIND_CONFIRM", function(_, slot)
		local run = session
		if run == nil or run.handedOver then
			return
		end
		run.bindPending[slot] = true
		Blocker(run, "bind", slot)
	end)
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", function()
		if Enabled() then
			EnableClientAutoLoot("login")
		end
	end)
	Agio.Events.On(EVENT_CONFIG, function(key, value)
		if key ~= PREFERENCE then
			return
		end
		Agio.Log("info", MODULE, "fastloot.toggled", "Fast loot preference changed", { enabled = value == true })
		if value == true then
			EnableClientAutoLoot("toggle")
		else
			OnPreferenceOff()
		end
	end)
end
