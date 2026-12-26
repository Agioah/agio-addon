-- Offline tests for the fast loot core (Agio/Core/FastLoot.lua): the loot events, the loot session, its takes,
-- the hand over to the player, the loot window parking, the game's auto loot CVar, the live preference and the structured
-- log. C_Timer.After is a virtual queue that the test flushes in time order, and GetTime is the same clock; the client loot
-- API is stubbed and restored after every test. Every test ends with LOOT_CLOSED, so the next test starts with no session.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/fast_loot.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Schema = Agio.ConfigSchema
	local Enums = Agio.Enums

	local CLIENT_NAMES = {
		"C_Timer", "GetTime", "GetNumLootItems", "GetLootSlotType", "GetLootSlotInfo", "GetLootSlotLink", "LootSlot",
		"CloseLoot", "SetCVar", "ConfirmLootSlot", "ShowUIPanel", "UIParent", "LootFrame", "CreateFrame", "C_Container",
		"GetItemFamily", "ERR_LOOT_ROLL_PENDING", "Enum", "NUM_TOTAL_EQUIPPED_BAG_SLOTS", "NUM_BAG_SLOTS", "C_Item",
		"GetItemInfo",
	}

	-- The earliest queued timer due by `limit`, as an index into `queue` (ties keep their order), or nil.
	local function NextDue(queue, limit)
		local best = nil
		for i = 1, #queue do
			local a = queue[i]
			if a.at <= limit then
				local b = best and queue[best]
				if b == nil or a.at < b.at or (a.at == b.at and a.seq < b.seq) then
					best = i
				end
			end
		end
		return best
	end

	-- A frame stand-in: a parent, a shown flag, and counters of the Show and Hide calls.
	local function NewFrame(name, shown)
		local f = { name = name, shown = shown, parent = nil, hides = 0, shows = 0 }
		function f:SetParent(parent)
			self.parent = parent
		end
		function f:GetParent()
			return self.parent
		end
		function f:IsShown()
			return self.shown
		end
		function f:Show()
			self.shown = true
			self.shows = self.shows + 1
		end
		function f:Hide()
			self.shown = false
			self.hides = self.hides + 1
		end
		return f
	end

	-- A fake client with `items` loot slots. A take (LootSlot) removes the slot (the list shifts up, as the client does)
	-- and LOOT_SLOT_CLEARED follows `clearDelay` seconds later. Switches: `removeOnTake` and `clearOnTake` false make a take
	-- a silent no-op; `failItem` (an item name) makes LootSlot raise for that item; `bagFull` makes a take report ERR_INV_FULL;
	-- `bindSlot[slot]` makes a take ask for a bind confirm (LOOT_BIND_CONFIRM); `locked[slot]` marks a slot locked.
	-- `taken` lists every slot LootSlot was called for, `confirms` counts ConfirmLootSlot calls.
	local function InstallClient(items)
		local client = {
			now = 0,
			seq = 0,
			queue = {},
			items = {},
			taken = {},
			closed = 0,
			cvars = { autoLootDefault = "0" },
			cvarWrites = 0,
			confirms = 0,
			showPanels = 0,
			failItem = nil,
			removeOnTake = true,
			clearOnTake = true,
			clearDelay = 0.02,
			bagFull = false,
			bindSlot = {},
			locked = {},
			uiParent = NewFrame("UIParent", true),
			lootFrame = NewFrame("LootFrame", true),
		}
		for i = 1, items do
			client.items[i] = "item" .. i
		end
		local saved = {}
		for _, name in ipairs(CLIENT_NAMES) do
			saved[name] = _G[name]
		end

		local function Schedule(delay, fn)
			client.seq = client.seq + 1
			client.queue[#client.queue + 1] = { at = client.now + delay, seq = client.seq, fn = fn }
		end

		_G.C_Timer = {
			After = function(delay, fn)
				Schedule(delay, fn)
			end,
		}
		_G.GetTime = function()
			return client.now
		end
		_G.GetNumLootItems = function()
			return #client.items
		end
		_G.GetLootSlotType = function(slot)
			if client.items[slot] == nil then
				return nil
			end
			return 1
		end
		-- Returns: icon, name, quantity, currencyID, quality, locked, isQuestItem, questID, isActive (the client's order).
		-- The lock belongs to the item (`locked` is keyed by item name), so it moves with the item when the list shifts.
		_G.GetLootSlotInfo = function(slot)
			local name = client.items[slot] or ""
			return nil, name, 1, nil, 1, client.locked[name] == true, false, nil, false
		end
		_G.GetLootSlotLink = function(slot)
			return "|cffffffff|Hitem:" .. (1000 + slot) .. "::|h[item]|h|r"
		end
		_G.LootSlot = function(slot)
			client.taken[#client.taken + 1] = slot
			if client.failItem ~= nil and client.failItem == client.items[slot] then
				error("item " .. client.failItem .. " failed")
			end
			if client.items[slot] == nil then
				error("no item in slot " .. slot)
			end
			if client.bagFull then
				Agio.Events.FireWoWEventForTests("UI_ERROR_MESSAGE", 1, _G.ERR_INV_FULL)
				return
			end
			if client.bindSlot[slot] then
				Schedule(client.clearDelay, function()
					Agio.Events.FireWoWEventForTests("LOOT_BIND_CONFIRM", slot)
				end)
				return
			end
			if client.removeOnTake then
				table.remove(client.items, slot)
			end
			if client.clearOnTake then
				Schedule(client.clearDelay, function()
					Agio.Events.FireWoWEventForTests("LOOT_SLOT_CLEARED", slot)
				end)
			end
		end
		_G.CloseLoot = function()
			client.closed = client.closed + 1
		end
		_G.SetCVar = function(name, value)
			client.cvarWrites = client.cvarWrites + 1
			client.cvars[name] = tostring(value)
		end
		_G.ConfirmLootSlot = function()
			client.confirms = client.confirms + 1
		end
		_G.ShowUIPanel = function(frame)
			client.showPanels = client.showPanels + 1
			frame:Show()
		end
		_G.UIParent = client.uiParent
		_G.LootFrame = client.lootFrame
		_G.CreateFrame = function()
			return NewFrame("parking", true)
		end
		_G.ERR_LOOT_ROLL_PENDING = "Roll pending (test)"

		-- Runs every queued timer in time order until none is left.
		function client.Flush()
			local i = NextDue(client.queue, math.huge)
			while i do
				local timer = table.remove(client.queue, i)
				client.now = timer.at
				timer.fn()
				i = NextDue(client.queue, math.huge)
			end
		end

		-- Runs the queued timers due by `t`, then moves the clock to `t`: the events fired next happen at that time.
		function client.FlushTo(t)
			local i = NextDue(client.queue, t)
			while i do
				local timer = table.remove(client.queue, i)
				client.now = timer.at
				timer.fn()
				i = NextDue(client.queue, t)
			end
			if t > client.now then
				client.now = t
			end
		end

		function client.Restore()
			for _, name in ipairs(CLIENT_NAMES) do
				_G[name] = saved[name]
			end
		end

		return client
	end

	local function Fire(eventName, ...)
		Agio.Events.FireWoWEventForTests(eventName, ...)
	end

	-- Runs `body` with a fresh client and a debug-level log (the per-slot lines are debug). The loot window is closed afterwards,
	-- whatever happened, so no session outlives its test; the real globals are restored last.
	local function WithClient(items, body)
		Agio.ClearLog()
		Agio.Config.Set("logLevel", "debug")
		local client = InstallClient(items)
		local ok, err = pcall(body, client)
		pcall(Fire, "LOOT_CLOSED")
		client.Restore()
		if not ok then
			error(err, 0)
		end
	end

	local function LogEntries(evt)
		local out = {}
		for _, e in ipairs(Agio.GetLogs()) do
			if e.event == evt then
				out[#out + 1] = e
			end
		end
		return out
	end

	Test("FastLoot: the preference is a boolean, off by default, in the Quality of life page", function()
		local field = Schema.BY_KEY.fastLootEnabled
		AssertTrue(field ~= nil, "fastLootEnabled is declared in the schema")
		AssertEq(field.kind, Enums.ConfigKind.BOOLEAN, "a boolean preference")
		AssertEq(field.default, false, "off by default")
		AssertEq(field.page, Enums.ConfigPage.GAME, "edited on the Game improvements page")
	end)

	Test("FastLoot: with the preference on, LOOT_READY loots every slot back to front and a second event does not start a run", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			AssertEq(c.cvars.autoLootDefault, "1", "turning it on sets the game's auto loot CVar")
			c.taken = {}
			c.cvarWrites = 0

			Fire("LOOT_READY")
			Fire("LOOT_OPENED")
			c.Flush()

			AssertEq(table.concat(c.taken, ","), "3,2,1", "every slot is taken back to front")
			AssertEq(#c.items, 0, "the corpse is empty")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the pass is over")
			AssertEq(c.closed, 1, "the emptied window is closed by the addon")
			AssertEq(#LogEntries("fastloot.start"), 1, "the second event was ignored: one session")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "one end entry")
			AssertEq(ended[1].data.outcome, "looted", "the pass ended looted")
			AssertEq(ended[1].data.takes, 3, "three takes")
			AssertEq(ended[1].data.itemsLeft, 0, "no item left")
			AssertTrue(type(ended[1].duration) == "number", "the end entry carries the duration in ms")
		end)
	end)

	Test("FastLoot: at login the CVar is set to 1 only when the preference is on", function()
		WithClient(0, function(c)
			Agio.Config.Set("fastLootEnabled", false)
			c.cvars.autoLootDefault = "0"
			c.cvarWrites = 0
			Fire("PLAYER_LOGIN")
			AssertEq(c.cvarWrites, 0, "off: the login does not touch the CVar")
			AssertEq(c.cvars.autoLootDefault, "0", "off: the player's own setting stays")

			Agio.Config.Set("fastLootEnabled", true)
			c.cvars.autoLootDefault = "0"
			c.cvarWrites = 0
			Fire("PLAYER_LOGIN")
			AssertEq(c.cvars.autoLootDefault, "1", "on: the login sets the CVar")
			AssertEq(c.cvarWrites, 1, "one write at login")
		end)
	end)

	Test("FastLoot: with the preference off, LOOT_READY and LOOT_OPENED loot nothing and leave the CVar alone", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", false)
			c.cvars.autoLootDefault = "0"
			c.cvarWrites = 0

			Fire("LOOT_READY")
			Fire("LOOT_OPENED")
			c.Flush()

			AssertEq(#c.taken, 0, "nothing is taken")
			AssertEq(#c.items, 3, "the corpse is left as it is")
			AssertEq(c.closed, 0, "the loot window is not closed by the addon")
			AssertEq(c.cvars.autoLootDefault, "0", "the CVar is untouched")
			AssertEq(c.cvarWrites, 0, "no SetCVar call at all")
			AssertEq(Agio.FastLoot.IsBusy(), false, "no run started")
			AssertEq(#LogEntries("fastloot.start"), 0, "no run is logged")
		end)
	end)

	Test("FastLoot: turning the preference on or off at run time changes the result at once", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", false)
			c.cvars.autoLootDefault = "0"

			Fire("LOOT_READY")
			c.Flush()
			AssertEq(#c.taken, 0, "off: the corpse is not looted")

			Agio.Config.Set("fastLootEnabled", true)
			AssertEq(c.cvars.autoLootDefault, "1", "on: the CVar is set immediately")
			Fire("LOOT_READY")
			c.Flush()
			AssertEq(table.concat(c.taken, ","), "2,1", "on: the corpse is looted")
			AssertEq(#c.items, 0, "on: empty after the run")

			c.items = { "a", "b" }
			c.cvarWrites = 0
			Agio.Config.Set("fastLootEnabled", false)
			AssertEq(c.cvarWrites, 0, "off: the CVar is not touched by turning it off")
			Fire("LOOT_READY")
			c.Flush()
			AssertEq(#c.taken, 2, "off again: no new slot is taken")
			AssertEq(#c.items, 2, "off again: the new corpse is left")
			AssertEq(c.cvars.autoLootDefault, "1", "the CVar keeps the value it had")
		end)
	end)

	Test("FastLoot: turning the preference off during a pass stops it at once", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			Fire("LOOT_READY")
			AssertEq(Agio.FastLoot.IsBusy(), true, "the pass is in progress")
			Agio.Config.Set("fastLootEnabled", false)
			AssertEq(Agio.FastLoot.IsBusy(), false, "the pass is over at the switch")
			c.Flush()

			AssertEq(#c.taken, 0, "no slot is taken after the switch")
			AssertEq(#c.items, 3, "the corpse is left")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the pass is over")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "one end entry")
			AssertEq(ended[1].data.outcome, "disabled", "the pass ends as disabled")
		end)
	end)

	Test("FastLoot: a second LOOT_READY and LOOT_OPENED during the pass do not start a second pass or lose a take", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.taken = {}

			Fire("LOOT_READY")
			c.FlushTo(0.06) -- the first take (slot 3) has happened; the session is still taking
			AssertEq(table.concat(c.taken, ","), "3", "one take so far")
			AssertEq(Agio.FastLoot.IsBusy(), true, "the session is taking")

			Fire("LOOT_READY")
			Fire("LOOT_OPENED")
			Fire("LOOT_READY")
			c.Flush()

			AssertEq(table.concat(c.taken, ","), "3,2,1", "each slot is taken once: no duplicate or missing take")
			AssertEq(#c.items, 0, "the corpse is empty")
			AssertEq(c.closed, 1, "the addon closes the emptied window once")
			AssertEq(#LogEntries("fastloot.start"), 1, "the repeated events joined the open session")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "one end entry")
			AssertEq(ended[1].data.outcome, "looted", "the pass ended looted")
			AssertEq(ended[1].data.takes, 3, "three takes in total")
		end)
	end)

	Test("FastLoot: a second press that closes and re-opens the window mid-pass loses no items", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.taken = {}

			Fire("LOOT_READY")
			c.FlushTo(0.06) -- slot 3 taken, slots 2 and 1 still scheduled
			Fire("LOOT_CLOSED") -- the second press closes the window with two items left
			AssertEq(Agio.FastLoot.IsBusy(), false, "the closed window ends the session at once")
			c.FlushTo(0.3) -- the takes and the count of the first session fire: they must do nothing
			AssertEq(table.concat(c.taken, ","), "3", "after the close nothing else is taken by the first session")

			Fire("LOOT_READY") -- the window opens again on the same corpse
			Fire("LOOT_OPENED")
			c.Flush()

			AssertEq(table.concat(c.taken, ","), "3,2,1", "the second session takes the two items left")
			AssertEq(#c.items, 0, "the corpse is empty")
			AssertEq(#LogEntries("fastloot.start"), 2, "two sessions: the close ended the first")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 2, "one end entry per session")
			AssertEq(ended[1].data.outcome, "closed", "the first session ends closed, with the items left logged")
			AssertEq(ended[1].data.itemsLeft, 2, "two items were left when the window closed")
			AssertEq(ended[2].data.outcome, "looted", "the second session ends looted")
			AssertEq(c.closed, 1, "the addon closes the window only once it is empty")
		end)
	end)

	Test("FastLoot: a new loot session after LOOT_CLOSED starts a new pass", function()
		WithClient(1, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			Fire("LOOT_READY")
			c.Flush()
			Fire("LOOT_CLOSED")

			c.items = { "a" }
			Fire("LOOT_READY")
			c.Flush()

			AssertEq(table.concat(c.taken, ","), "1,1", "each corpse is looted once")
			AssertEq(#LogEntries("fastloot.start"), 2, "two sessions")
		end)
	end)

	Test("FastLoot: a full bag hands the window over at once: the takes stop, the window is shown and each slot left is logged", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.bagFull = true
			c.lootFrame.shown = false

			Fire("LOOT_READY")
			c.FlushTo(5) -- before the 10 s expiry: the window is still open with the player
			AssertEq(table.concat(c.taken, ","), "2", "the first take hit the full bag and the other slot is not taken")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the window is with the player")
			AssertEq(#c.items, 2, "both items stay in the window")
			AssertEq(c.closed, 0, "the window is not closed while items remain")
			AssertEq(c.lootFrame.shown, true, "the window is shown to the player")
			AssertEq(c.showPanels, 1, "shown through the normal open path")
			AssertEq(c.lootFrame:GetParent(), c.uiParent, "the window is back on the screen")
			AssertEq(c.lootFrame.hides, 0, "the window is never hidden by the addon")

			local blockers = LogEntries("fastloot.blocker")
			AssertEq(#blockers, 1, "one blocker")
			AssertEq(blockers[1].data.reason, "bags_full", "the bag full error is the reason")
			local handover = LogEntries("fastloot.handover")
			AssertEq(#handover, 1, "one hand over")
			AssertEq(handover[1].data.reason, "bags_full", "the hand over carries the reason")
			AssertEq(handover[1].data.itemsLeft, 2, "two items left")
			local left = LogEntries("fastloot.slot.left")
			AssertEq(#left, 2, "each slot left is logged")
			AssertEq(left[1].level, "debug", "a slot left is a debug entry")
			AssertEq(left[2].data.slot, 2, "the second slot is named by number")
			AssertEq(#LogEntries("fastloot.end"), 0, "the session stays open until the window closes")

			Fire("LOOT_CLOSED")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "one end entry")
			AssertEq(ended[1].data.outcome, "handed_over", "the session ends handed over")
			AssertEq(ended[1].data.itemsLeft, 2, "the items left are still reported at the close")
		end)
	end)

	Test("FastLoot: a LootSlot that raises is logged at warn and retried once; the other slots are taken and the slot left is handed over", function()
		WithClient(3, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.failItem = "item2"

			Fire("LOOT_READY")
			c.FlushTo(4)

			AssertEq(table.concat(c.taken, ","), "3,2,2,1", "the failing slot is tried twice, then the one below it is taken")
			local failed = LogEntries("fastloot.slot.failed")
			AssertEq(#failed, 2, "each failing take is logged")
			AssertEq(failed[1].level, "warn", "logged at warn, never swallowed")
			AssertEq(failed[1].data.slot, 2, "the failing slot is named")
			AssertEq(#c.items, 1, "the failing slot stays in the window")
			AssertEq(c.closed, 0, "the window is not closed while a slot remains")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the window is handed over at the deadline")
			AssertEq(LogEntries("fastloot.handover")[1].data.reason, "deadline", "the hand over is at the deadline")
			local left = LogEntries("fastloot.slot.left")
			AssertEq(#left, 1, "the slot left is logged at debug")
			AssertEq(left[1].data.reason, "deadline", "the slot left carries the reason")
			Fire("LOOT_CLOSED")
			AssertEq(LogEntries("fastloot.end")[1].data.outcome, "handed_over", "the session ends handed over")
		end)
	end)

	Test("FastLoot: an empty corpse closes its window at once and logs an empty end", function()
		WithClient(0, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			Fire("LOOT_READY")

			AssertEq(c.closed, 1, "the empty window is closed")
			AssertEq(Agio.FastLoot.IsBusy(), false, "no pass runs")
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "one end entry")
			AssertEq(ended[1].data.outcome, "empty", "the session ends empty")
		end)
	end)

	Test("FastLoot: a locked slot is never taken; the window is handed over at the deadline with the locked reason", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.locked["item2"] = true

			Fire("LOOT_READY")
			c.FlushTo(2.9)
			AssertEq(table.concat(c.taken, ","), "1", "the locked slot is skipped, the other one is taken")
			AssertEq(Agio.FastLoot.IsBusy(), true, "still taking before the deadline")
			c.FlushTo(3.01)
			AssertEq(Agio.FastLoot.IsBusy(), false, "handed over at 3 s")
			AssertEq(#c.items, 1, "the locked item stays in the window")
			AssertEq(c.closed, 0, "the window is not closed")
			AssertEq(LogEntries("fastloot.handover")[1].data.reason, "deadline", "the hand over is at the deadline")
			local left = LogEntries("fastloot.slot.left")
			AssertEq(#left, 1, "one slot left")
			AssertEq(left[1].data.reason, "locked", "the slot left is reported as locked")
		end)
	end)

	Test("FastLoot: a take the client never confirms is released and tried once more, then the window is handed over at 3 s", function()
		WithClient(1, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			Agio.Config.Set("logLevel", "debug")
			c.removeOnTake = false
			c.clearOnTake = false

			Fire("LOOT_READY")
			c.FlushTo(2.9)
			AssertEq(table.concat(c.taken, ","), "1,1", "two takes of the slot: the second follows the release of the first")
			AssertEq(#LogEntries("fastloot.take.timeout"), 2, "each take was released once without a confirm")
			AssertEq(Agio.FastLoot.IsBusy(), true, "still taking before the deadline")
			c.FlushTo(3.01)
			AssertEq(table.concat(c.taken, ","), "1,1", "no third take")
			AssertEq(Agio.FastLoot.IsBusy(), false, "handed over at 3 s")
			AssertEq(LogEntries("fastloot.handover")[1].data.reason, "deadline", "the reason is the deadline")
			AssertEq(LogEntries("fastloot.slot.left")[1].data.reason, "deadline", "the slot left is reported")
			AssertEq(c.closed, 0, "the window is not closed")
		end)
	end)

	Test("FastLoot: without LOOT_CLOSED the session expires at 10 s, and the next corpse loots", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.locked["item2"] = true

			Fire("LOOT_READY")
			c.FlushTo(5)
			AssertEq(Agio.FastLoot.IsBusy(), false, "handed over at the deadline")
			AssertEq(#LogEntries("fastloot.end"), 0, "no LOOT_CLOSED came: the session is still open")

			Fire("LOOT_READY")
			AssertEq(#LogEntries("fastloot.start"), 1, "a loot event while the session is open is ignored")

			c.FlushTo(9.99)
			AssertEq(#LogEntries("fastloot.end"), 0, "not expired before 10 s")
			c.FlushTo(10.01)
			local ended = LogEntries("fastloot.end")
			AssertEq(#ended, 1, "expired at 10 s")
			AssertEq(ended[1].data.outcome, "expired", "the session is released as expired")
			AssertEq(c.closed, 0, "the window is not closed by the expiry")

			c.locked = {}
			c.items = { "new1" }
			c.taken = {}
			Fire("LOOT_READY")
			c.Flush()
			AssertEq(table.concat(c.taken, ","), "1", "the next corpse is looted")
			AssertEq(#LogEntries("fastloot.start"), 2, "a second session started")
		end)
	end)

	Test("FastLoot: a bind-on-pickup confirm hands the window over at once and is never confirmed by the addon", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.bindSlot[2] = true

			Fire("LOOT_READY")
			c.Flush()
			AssertEq(c.confirms, 0, "ConfirmLootSlot is never called")
			AssertEq(table.concat(c.taken, ","), "2", "the bind item is the only take: the other slot is not taken")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the window is with the player")
			AssertEq(#c.items, 2, "both items stay in the window for the player to confirm")
			AssertEq(c.closed, 0, "the window is not closed")
			AssertEq(c.lootFrame:GetParent(), c.uiParent, "the window is back on the screen")
			local blockers = LogEntries("fastloot.blocker")
			AssertEq(#blockers, 1, "one blocker")
			AssertEq(blockers[1].data.reason, "bind", "the reason is the bind confirm")
			AssertEq(blockers[1].data.slot, 2, "the slot is named")
			local left = LogEntries("fastloot.slot.left")
			AssertEq(left[2].data.slot, 2, "the slot with the bind confirm is left for the player")
			AssertEq(left[2].data.reason, "bind", "its reason is the bind confirm")
		end)
	end)

	Test("FastLoot: no bag with room leaves the items to the player without a take, handed over at the deadline", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			_G.C_Container = {
				GetContainerNumSlots = function()
					return 0
				end,
				GetContainerNumFreeSlots = function()
					return 0, 0
				end,
				GetContainerItemID = function()
					return nil
				end,
			}
			_G.GetItemFamily = function()
				return 0
			end

			Fire("LOOT_READY")
			c.FlushTo(3.01)
			AssertEq(#c.taken, 0, "no item is taken: the bags have no room")
			AssertEq(Agio.FastLoot.IsBusy(), false, "handed over at 3 s")
			AssertEq(LogEntries("fastloot.handover")[1].data.reason, "deadline", "the reason is the deadline")
			local left = LogEntries("fastloot.slot.left")
			AssertEq(#left, 2, "both slots are left")
			AssertEq(left[1].data.reason, "no_room", "each slot is reported as no room")
		end)
	end)

	Test("FastLoot: a free reagent bag does not take an item that is not a reagent", function()
		WithClient(1, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			_G.Enum = { BagIndex = { ReagentBag = 5 } }
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			_G.NUM_BAG_SLOTS = nil
			_G.C_Item = nil
			_G.GetItemInfo = nil
			_G.C_Container = {
				GetContainerNumSlots = function(bag) return bag == 5 and 4 or 0 end,
				GetContainerNumFreeSlots = function(bag) return (bag == 5 and 4 or 0), 0 end,
				GetContainerItemID = function() return nil end,
			}
			_G.GetItemFamily = function() return 0 end
			Fire("LOOT_READY")
			c.FlushTo(3.01)
			AssertEq(#c.taken, 0, "a non-reagent item is not taken into the free reagent bag")
			AssertEq(Agio.FastLoot.IsBusy(), false, "handed over at 3 s")
			AssertEq(LogEntries("fastloot.slot.left")[1].data.reason, "no_room", "the reason is no room")
		end)
	end)

	Test("FastLoot: an item the client marks as not a reagent stays out of the reagent bag, whatever its family", function()
		WithClient(1, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			_G.Enum = { BagIndex = { ReagentBag = 5 } }
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			_G.NUM_BAG_SLOTS = nil
			local info = { "Item" }
			for i = 2, 16 do info[i] = 0 end
			info[17] = false
			_G.C_Item = { GetItemInfo = function() return unpack(info, 1, 17) end }
			_G.C_Container = {
				GetContainerNumSlots = function(bag) return bag == 5 and 4 or 0 end,
				GetContainerNumFreeSlots = function(bag) return (bag == 5 and 4 or 0), 0 end,
				GetContainerItemID = function() return nil end,
			}
			_G.GetItemFamily = function() return 64 end
			Fire("LOOT_READY")
			c.FlushTo(3.01)
			AssertEq(#c.taken, 0, "the reagent bag gives no room")
		end)
	end)

	Test("FastLoot: the reagent bag fits a reagent item without NUM_TOTAL_EQUIPPED_BAG_SLOTS", function()
		WithClient(1, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			_G.Enum = { BagIndex = { ReagentBag = 5 } }
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			_G.NUM_BAG_SLOTS = nil
			_G.C_Item = nil
			_G.GetItemInfo = nil
			_G.C_Container = {
				GetContainerNumSlots = function(bag) return bag == 5 and 4 or 0 end,
				GetContainerNumFreeSlots = function(bag) return (bag == 5 and 4 or 0), 0 end,
				GetContainerItemID = function() return nil end,
			}
			_G.GetItemFamily = function() return 64 end
			AssertEq(Agio.Client.LastBagIndex(4), 5, "the bag range reaches the reagent bag")
			Fire("LOOT_READY")
			c.Flush()
			AssertEq(table.concat(c.taken, ","), "1", "the reagent item is taken")
			AssertEq(#c.items, 0, "the corpse is empty")
		end)
	end)

	Test("FastLoot: turning the preference off while the window is parked restores it at once", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			c.removeOnTake = false
			c.clearOnTake = false

			Fire("LOOT_READY")
			c.FlushTo(0.01)
			AssertEq(c.lootFrame:GetParent() ~= c.uiParent, true, "parked while the session takes")

			Agio.Config.Set("fastLootEnabled", false)
			AssertEq(c.lootFrame:GetParent(), c.uiParent, "restored at once when the preference is turned off")
			AssertEq(Agio.FastLoot.IsBusy(), false, "the session is over")
			AssertEq(LogEntries("fastloot.end")[1].data.outcome, "disabled", "the session ends disabled")
			c.FlushTo(5)
			AssertEq(#c.taken, 0, "no take after the switch")
			AssertEq(c.lootFrame.hides, 0, "the window is never hidden")
		end)
	end)

	Test("FastLoot: the loot window is parked while the session takes, never hidden, and restored when the corpse is empty", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)

			Fire("LOOT_READY")
			c.FlushTo(0.01)
			local parent = c.lootFrame:GetParent()
			AssertTrue(parent ~= nil and parent ~= c.uiParent, "parked under another frame")
			AssertEq(parent:IsShown(), false, "the parking frame is hidden")
			AssertEq(c.lootFrame.shown, true, "the window itself is kept shown")

			c.Flush()
			AssertEq(c.lootFrame:GetParent(), c.uiParent, "restored when the corpse is empty")
			AssertEq(c.lootFrame.hides, 0, "never hidden by the addon")
			AssertEq(c.closed, 1, "the emptied window is closed by the addon")
		end)
	end)

	Test("FastLoot: without a loot window frame the takes still run and the session ends looted", function()
		WithClient(2, function(c)
			Agio.Config.Set("fastLootEnabled", true)
			_G.LootFrame = nil

			Fire("LOOT_READY")
			c.Flush()
			AssertEq(table.concat(c.taken, ","), "2,1", "the corpse is looted")
			AssertEq(LogEntries("fastloot.end")[1].data.outcome, "looted", "the session ends looted")
		end)
	end)
end
