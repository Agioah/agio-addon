-- Offline tests for the take engine of MailFSM (Open All flights, the take queue): one client call per mail for "take
-- everything" (AutoLootMailItem takes its gold and its items), the next call sent as soon as the previous take is confirmed
-- (by MAIL_SUCCESS, CLOSE_INBOX_ITEM or the inbox update that shows the mail left or emptied), a call waits while the client
-- has a command pending, MAIL_FAILED skips the mail, a silent take is judged again by its stable key and then skipped, the
-- pass runs from the highest index down and rescans only at its end, the pass never refreshes the inbox (only the player's click does), Open
-- All sets the client's opening-all flag, and every mail is recorded once by the accounting.
-- A fake client holds the mails and a clock. A call is applied only when the test delivers the client's answer (Deliver), so
-- the tests see exactly when the FSM may call again. Timers are run with Advance(c, seconds), in due order.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_fsm_takes.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	assert(FSM, "mail_fsm_takes: MailFSM must be loaded first")

	-- The tests replace the saved variables with a fresh database; the database the other tests use is put back at the end.
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local DB_ERROR_TEXT = _G.ERR_MAIL_DATABASE_ERROR

	local function Fresh()
		-- The mailbox closes: the take queue is emptied, as the client does, so no entry of an earlier test is left queued.
		FSM.OnWoWEvent("MAIL_CLOSED")
		FSM.Stop("test_reset")
		FSM.SetCallback(nil)
		FSM.SetBagsFullCallback(nil)
		FSM.SetDatabaseErrorCallback(nil)
		FSM.SetOpenAllNoticeCallback(nil)
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		if Agio.MODULES.MailHistory then
			Agio.MODULES.MailHistory.ResetForTests()
		end
	end

	local function Gold(sender, subject, money, daysLeft)
		return { sender = sender, subject = subject, money = money, cod = 0, daysLeft = daysLeft, hasItem = 0 }
	end

	local function ItemMail(sender, subject, daysLeft, count)
		return { sender = sender, subject = subject, money = 0, cod = 0, daysLeft = daysLeft, hasItem = count or 1 }
	end

	-- Fake client. c.calls records every take call; c.events keeps the order of calls and updates; c.timers holds the timers the
	-- FSM arms (each with the time it is due). removeWhenEmpty: the client removes a mail once it holds no gold and no items.
	-- takesAll: an AutoLootMailItem call takes every attachment of the mail (default: one attachment per call).
	-- busyUntil: the client is busy (IsCommandPending) until that time; a take call sent while it is busy is ignored, as the real
	-- client ignores it (c.ignored counts them). c.openingAllSets keeps the client's opening-all flag, one text per change.
	local function NewClient(mails)
		local c = {
			mails = mails, calls = {}, events = {}, timers = {}, pending = nil, now = 0,
			removeWhenEmpty = false, takesAll = false, total = nil,
			commandPending = false, busyUntil = 0, ignored = 0, canCheck = true, secondsUntilAllowed = 0,
			checkInboxCalls = 0, openingAllSets = {},
		}
		local function Busy()
			return c.commandPending or c.now < c.busyUntil
		end
		local function Record(kind, index)
			c.calls[#c.calls + 1] = { kind = kind, index = index, subject = c.mails[index] and c.mails[index].subject or nil }
			c.events[#c.events + 1] = "call:" .. kind .. ":" .. tostring(index)
			if Busy() then
				c.ignored = c.ignored + 1
				return
			end
			-- The call is applied to the mail it names: a mail that arrives later moves the indexes, not the call.
			c.pending = { kind = kind, index = index, mail = c.mails[index] }
		end
		FSM._api = {
			GetInboxNumItems = function()
				return #c.mails, c.total or #c.mails
			end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, m.daysLeft or 20, m.hasItem or 0
			end,
			GetInboxInvoiceInfo = function()
				return nil
			end,
			GetInboxText = function()
				return nil
			end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				if m and slot <= (m.hasItem or 0) then
					return "Item " .. slot, 1000 + slot, nil, 1
				end
				return nil
			end,
			GetInboxItemLink = function()
				return nil
			end,
			TakeInboxMoney = function(i)
				Record("money", i)
			end,
			AutoLootMailItem = function(i)
				Record("items", i)
			end,
			TakeInboxItem = function(i)
				Record("slot", i)
			end,
			DeleteInboxItem = function() end,
			CheckInbox = function()
				c.checkInboxCalls = c.checkInboxCalls + 1
			end,
			IsCommandPending = function()
				return Busy()
			end,
			CanCheckInbox = function()
				return c.canCheck, c.secondsUntilAllowed
			end,
			SetOpeningAll = function(on)
				c.openingAllSets[#c.openingAllSets + 1] = on and "true" or "false"
			end,
			GetContainerNumFreeSlots = function(bag)
				return (bag == 0) and 5 or 0, 0
			end,
			GetContainerNumSlots = function()
				return 0
			end,
			GetContainerItemInfo = function()
				return nil
			end,
			GetItemInfo = function()
				return nil
			end,
			After = function(delay, fn)
				c.timers[#c.timers + 1] = { due = c.now + delay, fn = fn }
			end,
			GetTime = function()
				return c.now
			end,
		}
		return c
	end

	-- The client applies the pending call to its mail, then sends the given events (default: the inbox update). The state is
	-- applied first, so an event that is read at once already sees the new inbox.
	local function Deliver(c, events)
		local p = c.pending
		c.pending = nil
		local m = p and p.mail
		if m then
			if p.kind == "money" then
				m.money = 0
			elseif p.kind == "items" then
				m.money = 0
				m.hasItem = c.takesAll and 0 or math.max(0, (m.hasItem or 0) - 1)
			else
				m.hasItem = math.max(0, (m.hasItem or 0) - 1)
			end
			if c.removeWhenEmpty and (m.money or 0) == 0 and (m.hasItem or 0) == 0 then
				for k = #c.mails, 1, -1 do
					if c.mails[k] == m then
						table.remove(c.mails, k)
						break
					end
				end
			end
		end
		for _, ev in ipairs(events or { "MAIL_INBOX_UPDATE" }) do
			if ev == "MAIL_INBOX_UPDATE" then
				c.events[#c.events + 1] = "update"
				FSM.OnWoWEvent(ev)
			elseif ev == "CLOSE_INBOX_ITEM" then
				c.events[#c.events + 1] = ev
				FSM.OnWoWEvent(ev, p and p.index or nil)
			else
				c.events[#c.events + 1] = ev
				FSM.OnWoWEvent(ev, 1234)
			end
		end
	end

	-- Runs every timer due within `seconds` from now, in due order, moving the clock to each due time.
	local function Advance(c, seconds)
		local target = c.now + seconds
		local runs = 0
		while true do
			local best = nil
			for i = 1, #c.timers do
				if c.timers[i].due <= target and (best == nil or c.timers[i].due < c.timers[best].due) then
					best = i
				end
			end
			if not best then
				break
			end
			runs = runs + 1
			assert(runs <= 500, "the timers do not settle")
			local t = table.remove(c.timers, best)
			if t.due > c.now then
				c.now = t.due
			end
			t.fn()
		end
		c.now = target
	end

	-- The client answers the pending call with its database error. The retry is the timer armed last; the stale timer of the
	-- refused call is dropped, so the caller runs the retry alone and sees its call.
	local function FailPending(c)
		c.pending = nil
		FSM.OnWoWEvent("UI_ERROR_MESSAGE", 0, DB_ERROR_TEXT)
		local retry = c.timers[#c.timers]
		c.timers = {}
		return retry
	end

	-- Captures the structured entries of the named events (Agio.Log) while fn runs.
	local function CaptureEvents(names, fn)
		local out = {}
		local savedLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, duration, op)
			if names[evt] then
				out[#out + 1] = { event = evt, level = level, data = data }
			end
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then
			error(err, 0)
		end
		return out
	end

	local function Restore()
		FSM.Stop("test_done")
		FSM.SetDatabaseErrorCallback(nil)
		FSM.ResetAPI()
		Agio.db = savedDB
		_G.AgioDB = savedGlobalDB
	end

	local function CountKind(c, kind)
		local n = 0
		for i = 1, #c.calls do
			if c.calls[i].kind == kind then
				n = n + 1
			end
		end
		return n
	end

	Test("Open All takes: one AutoLootMailItem per mail takes its gold and its item together, no TakeInboxMoney", function()
		Fresh()
		local c = NewClient({ { sender = "Bank", subject = "Gold and item", money = 100, cod = 0, daysLeft = 20, hasItem = 1 } })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "one call for the mail")
		AssertEq(c.calls[1].kind, "items", "the call is AutoLootMailItem")
		Deliver(c)
		AssertEq(CountKind(c, "money"), 0, "no separate gold call")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends after the confirmation")
		AssertEq(FSM.GetState().opened, 1, "the mail is opened once")
		AssertEq(FSM.GetState().goldCollected, 100, "its gold is counted")
		Restore()
	end)

	Test("Open All takes: the next call goes out at once on MAIL_SUCCESS, with no timer", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20), ItemMail("Bank", "Item B", 19) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].subject, "Item B", "the highest index goes first")
		Deliver(c, { "MAIL_SUCCESS" })
		AssertEq(#c.calls, 2, "the next call is already sent: MAIL_SUCCESS confirmed the take")
		AssertEq(c.calls[2].subject, "Item A", "the next mail")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 2, "two mails opened")
		Restore()
	end)

	Test("Open All takes: a MAIL_SUCCESS before the inbox shows the take waits for the update that shows it", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20), ItemMail("Bank", "Item B", 19) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		FSM.OnWoWEvent("MAIL_SUCCESS", 1234)
		AssertEq(#c.calls, 1, "no state change yet: the call is answered, the next one waits for the update")
		AssertEq(FSM.GetState().opened, 0, "nothing is confirmed by the event alone")
		Deliver(c)
		AssertEq(#c.calls, 2, "the update that shows B gone sends the next call")
		AssertEq(c.calls[2].subject, "Item A", "the next mail")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 2, "both mails opened")
		Restore()
	end)

	Test("Open All takes: IsCommandPending delays the call until the client is free", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20) })
		c.commandPending = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 0, "no call while the client has a command pending")
		Advance(c, 0.2)
		AssertEq(#c.calls, 0, "still pending: no call")
		c.commandPending = false
		Advance(c, 0.1)
		AssertEq(#c.calls, 1, "the call goes out once the client is free")
		Restore()
	end)

	Test("Open All takes: a mail that arrives during a take does not stall it, and it is taken in the next pass", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "the call of A is out")
		table.insert(c.mails, 1, Gold("Bank", "New mail", 50, 29))
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(#c.calls, 1, "the update of another mail confirms nothing and sends nothing")
		AssertEq(FSM.GetState().opened, 0, "A is not opened by it")
		Deliver(c)
		AssertEq(FSM.GetState().opened, 1, "A is opened by its own update")
		AssertEq(#c.calls, 2, "the next call goes to the mail that arrived")
		AssertEq(c.calls[2].subject, "New mail", "the new mail is taken")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		Restore()
	end)

	Test("Open All takes: MAIL_FAILED skips the refused mail for the pass, logs a warning and the pass goes on", function()
		Fresh()
		-- The top mail ("Refused") is in flight when the client refuses it; the lower mail ("Taken") is the next one.
		local c = NewClient({ ItemMail("Bank", "Taken", 19), ItemMail("Bank", "Refused", 20) })
		c.removeWhenEmpty = true
		local logs = CaptureEvents({ ["mail.take.failed"] = true }, function()
			FSM.StartOpenAll("all")
			AssertEq(c.calls[1].subject, "Refused", "the top mail is in flight")
			FSM.OnWoWEvent("MAIL_FAILED", 1234)
			AssertEq(#c.calls, 2, "the next mail is sent at once")
			AssertEq(c.calls[2].subject, "Taken", "the lower mail")
			AssertEq(FSM.GetState().skipped, 1, "the refused mail counts as skipped")
		end)
		AssertEq(#logs, 1, "one warning for the refused take")
		AssertEq(logs[1].level, "warn", "the refusal is a warning")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 1, "only the lower mail is opened")
		AssertEq(#c.mails, 1, "the refused mail stays in the inbox")
		AssertEq(c.mails[1].subject, "Refused", "and it is the one the client refused")
		Restore()
	end)

	Test("Open All takes: the watchdog judges a silent take by its stable key and recovers the missing confirmation", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "the call is out")
		-- The client applied the take but its update never came.
		c.pending = nil
		c.mails[1].hasItem = 0
		table.remove(c.mails, 1)
		Advance(c, 1.0)
		AssertEq(FSM.GetState().opened, 1, "the watchdog finds the mail gone and confirms the take")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(#c.calls, 1, "no second call")
		Restore()
	end)

	Test("Open All takes: a take that changes nothing is judged again after one period and skipped after two", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Gold X", 100, 20) })
		local logs = CaptureEvents({ ["fsm.skipStuck"] = true }, function()
			FSM.StartOpenAll("all")
			AssertEq(#c.calls, 1, "the first call goes out")
			Advance(c, 1.0)
			AssertEq(FSM.GetState().skipped, 0, "one silent period: judged again, not skipped yet")
			Advance(c, 1.0)
		end)
		AssertEq(#c.calls, 1, "the silent mail is never sent a second time")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends: nothing else is left")
		AssertEq(FSM.GetState().skipped, 1, "the mail counts as skipped")
		AssertEq(FSM.GetState().opened, 0, "the mail is not opened")
		AssertEq(#logs, 1, "one warning for the skipped mail")
		AssertEq(logs[1].level, "warn", "the skip is logged as a warning")
		Restore()
	end)

	Test("Open All takes: the pass goes from the highest index to the lowest, one call per mail", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Low", 20), ItemMail("Bank", "Mid", 19), ItemMail("Bank", "High", 18) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		local order = {}
		while FSM.GetState().state ~= "IDLE" do
			assert(c.pending, "a call is outstanding while the pass runs")
			order[#order + 1] = c.calls[#c.calls].index
			Deliver(c)
		end
		AssertEq(table.concat(order, ","), "3,2,1", "highest index first")
		AssertEq(#c.calls, 3, "one call per mail")
		AssertEq(FSM.GetState().opened, 3, "three mails opened")
		Restore()
	end)

	Test("Open All takes: more mails on the server never make the pass refresh the inbox, even when the client allows it", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Only one", 20) })
		c.removeWhenEmpty = true
		c.total = 60
		c.canCheck = true
		c.secondsUntilAllowed = 0
		FSM.StartOpenAll("all")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends once the loaded mails are done")
		Advance(c, 5.0)
		AssertEq(c.checkInboxCalls, 0, "the pass never calls CheckInbox: the refresh is the player's click")
		AssertEq(FSM.GetState().state, "IDLE", "nothing restarts the pass on a timer")
		Restore()
	end)

	Test("Open All takes: the client's opening-all flag is on for the run and off at its end", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(table.concat(c.openingAllSets, ","), "true,false", "on at the start, off at the end")
		Restore()
	end)

	Test("Open All takes: MAIL_OPEN_ALL_CANCELED stops the run and turns the opening-all flag off", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20), ItemMail("Bank", "Item B", 19) })
		FSM.StartOpenAll("all")
		FSM.OnWoWEvent("MAIL_OPEN_ALL_CANCELED")
		AssertEq(FSM.GetState().state, "IDLE", "the run stops")
		AssertEq(FSM.GetState().reason, "open_all_canceled", "the reason is the cancel")
		AssertEq(table.concat(c.openingAllSets, ","), "true,false", "the flag is off again")
		Advance(c, 5.0)
		AssertEq(#c.calls, 1, "no call after the cancel")
		Restore()
	end)

	Test("Open All takes: the run summary logs the mails, gold, items, skips and the time per mail", function()
		Fresh()
		local c = NewClient({
			{ sender = "Bank", subject = "Gold and item", money = 100, cod = 0, daysLeft = 20, hasItem = 1 },
			ItemMail("Bank", "Item", 19, 2),
		})
		c.removeWhenEmpty = true
		local logs = CaptureEvents({ ["mail.run.summary"] = true }, function()
			FSM.StartOpenAll("all")
			Deliver(c) -- the two-attachment mail, first attachment
			Deliver(c) -- its second attachment: empty
			Deliver(c) -- the gold and item mail
			Advance(c, 0.5)
		end)
		AssertEq(#logs, 1, "one summary per run")
		local d = logs[1].data
		AssertEq(d.mails, 2, "two mails opened")
		AssertEq(d.gold, 100, "the gold of the run")
		AssertEq(d.items, 3, "the attachments taken")
		AssertEq(d.skipped, 0, "nothing skipped")
		AssertEq(d.calls, 3, "three client calls")
		AssertTrue(type(d.durationMs) == "number" and d.durationMs >= 0, "the run duration")
		AssertTrue(type(d.avgMsPerMail) == "number", "the average time per mail")
		Restore()
	end)

	Test("Open All takes: each mail is recorded by the accounting once, before its call", function()
		Fresh()
		local c = NewClient({
			{ sender = "Bank", subject = "Gold and item", money = 100, cod = 0, daysLeft = 20, hasItem = 1 },
			ItemMail("Bank", "Item", 19),
		})
		c.removeWhenEmpty = true
		local captured = {}
		local acct = Agio.Accounting
		local savedCapture = acct.CaptureInboxTake
		acct.CaptureInboxTake = function(index)
			captured[#captured + 1] = { index = index, callsSoFar = #c.calls }
			return nil
		end
		local ok, err = pcall(function()
			FSM.StartOpenAll("all")
			Deliver(c)
			Deliver(c)
		end)
		acct.CaptureInboxTake = savedCapture
		if not ok then
			error(err, 0)
		end
		AssertEq(#captured, 2, "each mail is captured once")
		AssertEq(captured[1].index, 2, "the top mail first")
		AssertEq(captured[1].callsSoFar, 0, "captured before its call")
		AssertEq(captured[2].index, 1, "then the next mail")
		AssertEq(captured[2].callsSoFar, 1, "captured before its call, after the first one")
		Restore()
	end)

	Test("Open Gold: the gold path takes the gold with TakeInboxMoney and never an item", function()
		Fresh()
		local c = NewClient({
			{ sender = "Bank", subject = "Gold and item", money = 100, cod = 0, daysLeft = 20, hasItem = 1 },
			ItemMail("Bank", "Item only", 19),
			Gold("Bank", "Gold only", 200, 18),
		})
		c.removeWhenEmpty = true
		FSM.StartOpenAll("gold")
		AssertEq(c.calls[1].kind, "money", "the gold path calls TakeInboxMoney")
		AssertEq(c.calls[1].subject, "Gold only", "the top mail with gold")
		Deliver(c)
		AssertEq(c.calls[2].kind, "money", "the gold-and-item mail: its gold only")
		AssertEq(c.calls[2].subject, "Gold and item", "the mail below")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends: the item-only mail is not eligible")
		AssertEq(CountKind(c, "items"), 0, "no item is ever taken in the gold mode")
		AssertEq(FSM.GetState().goldCollected, 300, "the gold of both mails")
		Restore()
	end)

	Test("Open All: an item mail without bag room is skipped, the gold below it is still taken, and one bags-full stop ends the run", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Gold below", 100, 20), ItemMail("Bank", "Item above", 19) })
		c.removeWhenEmpty = true
		local bagsFull = 0
		FSM.SetBagsFullCallback(function()
			bagsFull = bagsFull + 1
		end)
		FSM._api.GetContainerNumFreeSlots = function() return 0, 0 end
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "one call: the item mail is not called")
		AssertEq(c.calls[1].subject, "Gold below", "the gold mail below is taken")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the run ends")
		AssertEq(FSM.GetState().reason, "bags_full", "with the bags-full stop")
		AssertEq(bagsFull, 1, "one notice")
		AssertEq(FSM.GetState().skipped, 1, "the item mail counts as skipped")
		Restore()
	end)

	Test("Open All: a gold and item mail whose items do not fit gives up its gold alone, then is skipped", function()
		Fresh()
		local c = NewClient({ { sender = "Bank", subject = "Mixed", money = 100, cod = 0, daysLeft = 20, hasItem = 1 } })
		FSM._api.GetContainerNumFreeSlots = function() return 0, 0 end
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].kind, "money", "the gold goes out alone when the items do not fit")
		Deliver(c)
		AssertEq(FSM.GetState().goldCollected, 100, "the gold is taken")
		AssertEq(FSM.GetState().opened, 0, "the mail is not finished: its item stays")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().reason, "bags_full", "with the bags-full stop")
		AssertEq(#c.calls, 1, "one call in the whole pass")
		Restore()
	end)

	Test("Open All takes: a mail with two attachments takes them in one call each, and the pass ends once it is empty", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Two items", 20, 2) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "the first attachment is taken by the first call")
		Deliver(c)
		AssertEq(#c.calls, 2, "the partly taken mail gets its next call at once")
		AssertEq(c.calls[2].subject, "Two items", "the same mail")
		Deliver(c)
		AssertEq(FSM.GetState().opened, 1, "the mail is opened once, when it is empty")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		Restore()
	end)

	Test("Open All takes: the client's fractional days left drift on every read, and takes are still confirmed by their update", function()
		Fresh()
		local a = ItemMail("AH", "Expired A", 20.5)
		local b = ItemMail("AH", "Expired B", 19.5)
		local c = NewClient({ a, b })
		c.removeWhenEmpty = true
		local header = FSM._api.GetInboxHeaderInfo
		local tick = 0
		FSM._api.GetInboxHeaderInfo = function(i)
			local r1, r2, sender, subject, money, cod, daysLeft, hasItem = header(i)
			tick = tick + 1
			return r1, r2, sender, subject, money, cod, daysLeft and (daysLeft - tick * 0.00001) or nil, hasItem
		end
		local silent = CaptureEvents({ ["mail.take.silent"] = true }, function()
			FSM.StartOpenAll("all")
			Deliver(c)
			Deliver(c)
		end)
		AssertEq(#silent, 0, "no take goes silent")
		AssertEq(#c.calls, 2, "one call per mail")
		AssertEq(FSM.GetState().opened, 2, "both mails confirmed")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		Restore()
	end)

	Test("Open All: a mail that a reload adds during the pass joins the total, so the pass is not done while it is pending", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(FSM.GetState().eligible, 1, "one mail at the start")
		-- The reload lands while A's take is still in flight: the pass is not done, so B is part of it.
		table.insert(c.mails, Gold("Bank", "Gold B", 200, 19))
		AssertEq(FSM.GetState().eligible, 2, "the new mail joins the total")
		AssertEq(FSM.GetState().remaining, 2, "A is pending until its take is confirmed, and B is pending too")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(#c.calls, 1, "the update of the reload confirms nothing")
		Deliver(c)
		AssertEq(FSM.GetState().opened, 1, "A is opened")
		AssertEq(c.calls[2].subject, "Gold B", "the pass takes the new mail next")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "B's take is in flight, so the pass is not done")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 2, "both mails are opened")
		Restore()
	end)

	Test("Open All closed by the window: the take queue is emptied, and no queued take starts", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20), ItemMail("Bank", "Item B", 19) })
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].subject, "Item B", "the top mail is in flight")
		local ok = FSM.QueueTakeItems(1)
		AssertEq(ok, true, "Item A is queued behind the running pass")
		AssertEq(FSM.GetState().queued, 1, "one take waits in the queue")
		local calls = #c.calls
		FSM.StopOpenAllOnClose()
		AssertEq(FSM.GetState().queued, 0, "the queue is emptied as the window closes")
		AssertEq(FSM.GetState().state, "IDLE", "the pass stops")
		AssertEq(FSM.GetState().reason, "mail_closed", "the reason is mail_closed")
		Advance(c, 5.0)
		AssertEq(#c.calls, calls, "no queued take starts after the close")
		Restore()
	end)

	Test("Open All takes: a client database error does not abort; the same mail is retried after 1.5 s and skipped after three retries", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Gold Q", 100, 20), Gold("Bank", "Gold R", 200, 19) })
		c.removeWhenEmpty = true
		local toasts = {}
		FSM.SetDatabaseErrorCallback(function(info)
			toasts[#toasts + 1] = info
		end)
		local logs = CaptureEvents({ ["mail.error.database"] = true, ["mail.error.database.skip"] = true }, function()
			FSM.StartOpenAll("all")
			AssertEq(c.calls[1].subject, "Gold R", "the first call is for R")
			for attempt = 1, 3 do
				local retry = FailPending(c)
				AssertEq(FSM.GetState().state, "WAIT_UPDATE", "the error does not abort the pass (attempt " .. attempt .. ")")
				AssertEq(retry.due - c.now, 1.5, "the retry waits 1.5 s")
				retry.fn()
				AssertEq(c.calls[#c.calls].subject, "Gold R", "the same mail is retried (retry " .. attempt .. ")")
			end
			AssertEq(#c.calls, 4, "one call and three retries for R")
			-- The fourth error skips R: the pass goes on with Q.
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", 0, DB_ERROR_TEXT)
			AssertEq(#toasts, 1, "one toast for the skipped mail")
			AssertEq(c.calls[#c.calls].subject, "Gold Q", "the pass goes on with Q at once")
			Deliver(c)
		end)
		AssertEq(#c.calls, 5, "R four times, then Q once: R is never sent again")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().goldCollected, 100, "only the gold of Q was taken")
		local errors, skips = 0, 0
		for i = 1, #logs do
			if logs[i].event == "mail.error.database" then
				errors = errors + 1
				AssertEq(logs[i].data.attempt, errors, "every error is logged with its attempt")
				AssertTrue(type(logs[i].data.fingerprint) == "string" and logs[i].data.fingerprint ~= "Gold R", "the mail is logged by its fingerprint tag")
			else
				skips = skips + 1
			end
		end
		AssertEq(errors, 4, "all four database errors are logged")
		AssertEq(skips, 1, "the skip is logged once")
		Restore()
	end)

	Test("Open All takes: the pass ends at once after the last confirmation, even when the emptied mail stays in the inbox", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Gold Last", 100, 20) })
		FSM.StartOpenAll("all")
		Deliver(c)
		AssertEq(FSM.GetState().goldCollected, 100, "the gold is confirmed by the update")
		AssertEq(FSM.GetState().state, "IDLE", "the pass is done at once: no quiet period is waited for")
		AssertEq(#c.calls, 1, "one call in the whole pass: the emptied mail is not taken again")
		AssertEq(#c.mails, 1, "the emptied mail is still in the inbox")
		-- The client removes the empty mail later: the update changes nothing, and the pass takes nothing.
		table.remove(c.mails, 1)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().state, "IDLE", "the removal update does not restart the pass")
		AssertEq(#c.calls, 1, "still one call in the whole pass")
		Restore()
	end)

	Test("Open All takes: Open All is refused while a queued take is in flight, and runs once that take is confirmed", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Queued", 20), ItemMail("Bank", "Other", 19) })
		c.removeWhenEmpty = true
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(1, key)
		AssertEq(ok, true, "the reader's take starts")
		AssertEq(why, "started", "at once, the queue was empty")
		AssertEq(#c.calls, 1, "one call is outstanding")
		local started, reason = FSM.StartOpenAll("all")
		AssertEq(started, false, "Open All does not start")
		AssertEq(reason, "busy", "with the busy reason")
		AssertEq(#c.calls, 1, "and calls nothing")
		Deliver(c)
		AssertEq(#c.calls, 1, "the queued take is confirmed by the update")
		AssertEq(FSM.StartOpenAll("all"), true, "Open All starts once the queue is empty")
		AssertEq(c.calls[#c.calls].subject, "Other", "and takes the other mail")
		Restore()
	end)

	Test("Take-all queue: one AutoLootMailItem takes the gold and items of the mail, and its update finishes the take", function()
		Fresh()
		local c = NewClient({ { sender = "Bank", subject = "Gold and item", money = 100, cod = 0, daysLeft = 20, hasItem = 1 } })
		c.removeWhenEmpty = true
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(1, key)
		AssertEq(ok, true, "the take starts")
		AssertEq(why, "started", "at once")
		AssertEq(c.calls[1].kind, "items", "one AutoLootMailItem")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(CountKind(c, "money"), 0, "no gold call")
		Restore()
	end)

	Test("Take-all queue: a partly taken mail gets its next call on the update, while the budget lasts", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Two", 20, 2) })
		c.removeWhenEmpty = true
		local key = FSM.ReadMail(1).stableKey
		FSM.QueueTakeItems(1, key)
		AssertEq(#c.calls, 1, "the first call")
		Deliver(c)
		AssertEq(#c.calls, 2, "the next call for the same mail")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty once the mail is empty")
		Restore()
	end)

	Test("Take-all queue: an update that does not change the queued mail sends nothing and confirms nothing", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Queued", 20) })
		local key = FSM.ReadMail(1).stableKey
		FSM.QueueTakeItems(1, key)
		table.insert(c.mails, Gold("Bank", "Arrived", 50, 29))
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(#c.calls, 1, "no second take")
		AssertEq(FSM.GetState().queued, 1, "the take still waits for its update")
		Restore()
	end)

	Test("Take-all queue: MAIL_FAILED stalls the queued take with a warning and the next queued take starts", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Refused", 20), ItemMail("Bank", "Next", 19) })
		local logs = CaptureEvents({ ["mail.queue.stalled"] = true }, function()
			FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
			FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey)
			AssertEq(FSM.GetState().queued, 2, "two takes queued")
			FSM.OnWoWEvent("MAIL_FAILED", 1234)
		end)
		AssertEq(#logs, 1, "one warning")
		AssertEq(logs[1].level, "warn", "the refusal is logged as a warning")
		AssertEq(#c.calls, 2, "the next take starts at once")
		AssertEq(c.calls[2].subject, "Next", "the second entry")
		Restore()
	end)

	Test("Take-all queue: a call waits while the client has a command pending", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Queued", 20) })
		c.commandPending = true
		FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		AssertEq(#c.calls, 0, "no call while pending")
		c.commandPending = false
		Advance(c, 0.1)
		AssertEq(#c.calls, 1, "the call goes out once the client is free")
		Restore()
	end)

	Test("Take-all queue: a mail with only items that do not fit in the bags is refused and never queued", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Items Full", 20), Gold("Bank", "Gold Next", 100, 19) })
		FSM._api.GetContainerNumFreeSlots = function() return 0, 0 end
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(1, key)
		AssertEq(ok, false, "the take is refused")
		AssertEq(why, "bags_full", "for the bags")
		AssertEq(#c.calls, 0, "no client call")
		Restore()
	end)

	Test("Take-all queue: a mail with gold and items that do not fit takes its gold alone, then stops once", function()
		Fresh()
		local c = NewClient({ { sender = "Bank", subject = "Mixed", money = 100, cod = 0, daysLeft = 20, hasItem = 1 } })
		FSM._api.GetContainerNumFreeSlots = function() return 0, 0 end
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(1, key)
		AssertEq(ok, true, "the gold is queued")
		AssertEq(why, "started", "at once")
		AssertEq(c.calls[1].kind, "money", "its gold alone")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty: the item stays, no call is made for it")
		AssertEq(#c.calls, 1, "one call")
		Restore()
	end)

	Test("Take queue: a take gets no second call when the client applied it and the mail is already gone", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Gone", 20) })
		c.removeWhenEmpty = true
		FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		c.pending = nil
		c.mails[1].hasItem = 0
		table.remove(c.mails, 1)
		Advance(c, 1.0)
		AssertEq(FSM.GetState().queued, 0, "the watchdog finds the mail gone and finishes the take")
		AssertEq(#c.calls, 1, "one call")
		Restore()
	end)

	Test("Open All takes: a search argument is a view filter only: the pass still takes gold and every item", function()
		Fresh()
		local c = NewClient({ { sender = "Bank", subject = "Search", money = 100, cod = 0, daysLeft = 20, hasItem = 2 } })
		c.removeWhenEmpty = true
		c.takesAll = true
		FSM.StartOpenAll("all", "Item")
		AssertEq(#c.calls, 1, "one AutoLootMailItem call for the mail")
		AssertEq(c.calls[1].kind, "items", "the whole mail is taken, not a single matching attachment")
		Deliver(c)
		AssertEq(FSM.GetState().goldCollected, 100, "the gold is taken too")
		AssertEq(FSM.GetState().opened, 1, "the mail is opened once taken")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		Restore()
	end)

	Test("Open All takes: CLOSE_INBOX_ITEM confirms the take of its mail, by the mail's index", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Closed", 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(#c.calls, 1, "one call")
		Deliver(c, { "CLOSE_INBOX_ITEM" })
		AssertEq(FSM.GetState().state, "IDLE", "the close of the mail confirms the take and the pass ends")
		AssertEq(FSM.GetState().opened, 1, "opened")
		Restore()
	end)


		-- Regression (the take queue stalled after the first mail): three mails wait behind a take in flight, and the client reports a
		-- command pending right after each MAIL_INBOX_UPDATE. A call sent while the client is busy is ignored by the client, so each
		-- queued take must wait for the client to be free. All three are taken in FIFO order: none is stalled, dropped or skipped.
		Test("Take queue: three mails queued behind a take are all taken in FIFO order when the client is busy after each update", function()
			Fresh()
			local c = NewClient({
				ItemMail("Bank", "Queued A", 19),
				ItemMail("Bank", "Queued B", 18),
				ItemMail("Bank", "Queued C", 17),
				ItemMail("Bank", "Busy", 20),
			})
			c.removeWhenEmpty = true
			local keyA, keyB, keyC, keyBusy = FSM.ReadMail(1).stableKey, FSM.ReadMail(2).stableKey, FSM.ReadMail(3).stableKey, FSM.ReadMail(4).stableKey
			local logs = CaptureEvents({ ["mail.queue.stalled"] = true, ["mail.queue.skip"] = true, ["mail.queue.retry"] = true }, function()
				local ok, why = FSM.QueueTakeItems(4, keyBusy)
				AssertEq(why, "started", "the take in flight starts at once")
				AssertEq(FSM.QueueTakeItems(3, keyC), true, "C queues behind it")
				AssertEq(FSM.QueueTakeItems(2, keyB), true, "B queues behind C")
				AssertEq(FSM.QueueTakeItems(1, keyA), true, "A queues behind B")
				AssertEq(FSM.GetState().queued, 4, "four entries: the take in flight and three queued mails")
				-- Each round: the client applies the call that is pending and sends its update, and it is busy for 0.2 s after it.
				-- Otherwise the client is free and the next queued call goes out.
				local rounds = 0
				while FSM.GetState().queued > 0 or c.pending do
					rounds = rounds + 1
					assert(rounds <= 200, "the take queue does not settle")
					if c.pending then
						c.busyUntil = c.now + 0.2
						Deliver(c)
					else
						Advance(c, 0.05)
					end
				end
			end)
			local order = {}
			for i = 1, #c.calls do
				order[#order + 1] = c.calls[i].subject
			end
			AssertEq(table.concat(order, ","), "Busy,Queued C,Queued B,Queued A", "all four takes, in FIFO order")
			AssertEq(c.ignored, 0, "no call was sent while the client was busy: the client never ignored one")
			AssertEq(#c.mails, 0, "every mail is empty and left the inbox")
			AssertEq(FSM.GetState().queued, 0, "the queue is empty")
			AssertEq(#logs, 0, "no entry was stalled, skipped or retried")
			Restore()
		end)

	-- Regression (identical mails): a take the client refused blocked every identical twin of that mail, because Open All blocked
	-- by fingerprint (sender, subject, gold, items, days). The twin below it, the same mail, was then skipped and never taken.
	-- Now the block takes one copy of the exact identity: the refused copy stays, and its identical twins are taken.
	Test("Open All takes: two identical mails with the same gold: a refused copy does not block its identical twin, which is taken", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Twin gold", 100, 20), Gold("Bank", "Twin gold", 100, 20) })
		c.removeWhenEmpty = true
		local logs = CaptureEvents({ ["fsm.identical"] = true }, function()
			FSM.StartOpenAll("all")
			AssertEq(c.calls[1].index, 2, "the top copy is in flight")
			FSM.OnWoWEvent("MAIL_FAILED", 1234)
			AssertEq(#c.calls, 2, "the identical copy below is sent at once")
			AssertEq(c.calls[2].index, 1, "the lower copy is the one sent")
			AssertEq(FSM.GetState().skipped, 1, "only the refused copy is skipped")
			Deliver(c)
		end)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 1, "the identical copy is opened")
		AssertEq(FSM.GetState().goldCollected, 100, "its gold is collected")
		AssertEq(#c.mails, 1, "the refused copy stays in the inbox")
		AssertEq(c.mails[1].money, 100, "and it still holds its gold")
		AssertTrue(#logs >= 2, "the duplicate decisions are logged")
		AssertEq(logs[#logs].data.decision, "take", "the decision for the twin is to take it")
		AssertEq(logs[#logs].data.copies, 2, "two identical copies were found")
		AssertEq(logs[#logs].data.blocked, 1, "one copy was given up on")
		Restore()
	end)

	Test("Open All takes: two identical mails with the same item and count: a refused copy does not block its identical twin, which is taken", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Twin item", 20, 1), ItemMail("Bank", "Twin item", 20, 1) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].index, 2, "the top copy is in flight")
		FSM.OnWoWEvent("MAIL_FAILED", 1234)
		AssertEq(#c.calls, 2, "the identical copy below is sent at once")
		AssertEq(c.calls[2].index, 1, "the lower copy is the one sent")
		Deliver(c)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().opened, 1, "the identical copy is opened")
		AssertEq(FSM.GetState().skipped, 1, "only the refused copy is skipped")
		AssertEq(#c.mails, 1, "the refused copy stays in the inbox")
		AssertEq(c.mails[1].hasItem, 1, "and it still holds its item")
		Restore()
	end)

	Test("Open All takes: three identical mails with the same gold: a refused copy blocks one copy only, and the other two are taken", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Triplet", 50, 20), Gold("Bank", "Triplet", 50, 20), Gold("Bank", "Triplet", 50, 20) })
		c.removeWhenEmpty = true
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].index, 3, "the top copy is in flight")
		FSM.OnWoWEvent("MAIL_FAILED", 1234)
		local order = {}
		while FSM.GetState().state ~= "IDLE" do
			assert(c.pending, "a call is outstanding while the pass runs")
			order[#order + 1] = c.calls[#c.calls].index
			Deliver(c)
		end
		AssertEq(table.concat(order, ","), "2,1", "the two identical copies below the refused one are taken, in order")
		AssertEq(FSM.GetState().opened, 2, "two copies opened")
		AssertEq(FSM.GetState().goldCollected, 100, "the gold of the two copies is collected")
		AssertEq(#c.mails, 1, "only the refused copy stays")
		AssertEq(c.mails[1].money, 50, "and it still holds its gold")
		Restore()
	end)

	Test("Take-all queue: two identical mails with the same gold are both taken, the second queued behind the first", function()
		Fresh()
		local c = NewClient({ Gold("Bank", "Queued twin", 100, 20), Gold("Bank", "Queued twin", 100, 20) })
		c.removeWhenEmpty = true
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(2, key)
		AssertEq(ok, true, "the take of the lower-index copy starts")
		AssertEq(why, "started", "at once")
		ok, why = FSM.QueueTakeItems(1, key)
		AssertEq(ok, true, "the identical copy is queued, not refused as a duplicate")
		AssertEq(why, "queued", "behind the take in flight")
		AssertEq(FSM.GetState().queued, 2, "two entries")
		Deliver(c)
		AssertEq(#c.calls, 2, "the queued copy is sent once the first is confirmed")
		AssertEq(c.calls[2].index, 1, "the copy at slot 1")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(#c.mails, 0, "both identical mails are taken and left the inbox")
		Restore()
	end)

	Test("Take-all queue: a refused copy stalls alone, and its identical twin queued behind it is taken", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Queued item", 20, 1), ItemMail("Bank", "Queued item", 20, 1) })
		c.removeWhenEmpty = true
		local logs = CaptureEvents({ ["mail.queue.stalled"] = true }, function()
			FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey)
			AssertEq(FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey), true, "the identical copy queues")
			FSM.OnWoWEvent("MAIL_FAILED", 1234)
			AssertEq(#c.calls, 2, "the identical copy is sent at once")
			AssertEq(c.calls[2].index, 1, "the copy at slot 1")
			Deliver(c)
		end)
		AssertEq(#logs, 1, "one warning for the refused copy")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(#c.mails, 1, "the refused copy stays in the inbox")
		AssertEq(c.mails[1].hasItem, 1, "and it still holds its item")
		Restore()
	end)

	Test("Send and SendPlan are refused as busy while a take is in flight, and are free once it is confirmed", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Queued", 20), ItemMail("Bank", "Other", 19) })
		c.removeWhenEmpty = true
		AssertEq(FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey), true, "the take starts")
		AssertEq(FSM.IsBusy(), true, "a take in flight makes the FSM busy")
		local logs = CaptureEvents({ ["fsm.sendBusy"] = true }, function()
			local ok, why = FSM.Send({ dest = "Lyssia", money = 100, subject = "Busy" })
			AssertEq(ok, false, "Send refused")
			AssertEq(why, "busy", "Send says busy")
			ok, why = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true } } } })
			AssertEq(ok, false, "SendPlan refused")
			AssertEq(why, "busy", "SendPlan says busy")
		end)
		AssertEq(#logs, 2, "each refused send is logged as a warning")
		AssertEq(#c.calls, 1, "the refused sends make no client call")
		Deliver(c)
		AssertEq(FSM.IsBusy(), false, "the FSM is free once the take is confirmed")
		Restore()
	end)

	Test("Send and SendPlan are refused as busy while a take waits in the queue behind another", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "First", 20), ItemMail("Bank", "Second", 19) })
		c.removeWhenEmpty = true
		FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		AssertEq(FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey), true, "the second take waits in the queue")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 1, "the second take is still queued")
		AssertEq(FSM.IsBusy(), true, "a queued take makes the FSM busy")
		local ok, why = FSM.Send({ dest = "Lyssia", money = 100, subject = "Busy" })
		AssertEq(ok, false, "Send refused with a queued take")
		AssertEq(why, "busy", "busy")
		Restore()
	end)

	Test("Send and SendPlan are refused as busy while an Open All pass runs", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20), ItemMail("Bank", "Item B", 19) })
		FSM.StartOpenAll("all")
		AssertEq(FSM.GetState().kind, "open", "Open All runs")
		AssertEq(FSM.IsBusy(), true, "an Open All pass makes the FSM busy")
		local ok, why = FSM.Send({ dest = "Lyssia", money = 100, subject = "Busy" })
		AssertEq(ok, false, "Send refused during Open All")
		AssertEq(why, "busy", "busy")
		ok, why = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true } } } })
		AssertEq(ok, false, "SendPlan refused during Open All")
		AssertEq(why, "busy", "busy")
		AssertEq(#c.calls, 1, "the refused sends make no client call beyond the take of Open All")
		Restore()
	end)

	Test("Reader take: a single item taken from the reader is recorded in the 7-day history by the next inbox update", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Two items", 20, 2) })
		local History = Agio.MODULES.MailHistory
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.ReadTakeItem(1, 2, key)
		AssertEq(ok, true, "the reader's take starts: " .. tostring(why))
		AssertEq(#(History.Entries(nil, false) or {}), 0, "nothing is recorded before the update that shows the take")
		Deliver(c)
		local list = History.Entries(nil, false) or {}
		AssertEq(#list, 1, "one letter recorded")
		AssertEq(#list[1].items, 1, "one item kind taken")
		AssertEq(list[1].items[1].id, 1002, "the item the reader took")
		AssertEq(list[1].items[1].qty, 1, "one unit")
		Restore()
	end)

	Test("Queued take stalled by MAIL_FAILED records what its call already took in the 7-day history", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Two items", 20, 2) })
		local History = Agio.MODULES.MailHistory
		AssertEq(FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey), true, "the take starts")
		-- The client applies the call (one item leaves the mail) and then refuses it: the stalled head is recorded as it is now.
		Deliver(c, { "MAIL_FAILED" })
		AssertEq(FSM.GetState().queued, 0, "the head is stalled and the queue is empty")
		local list = History.Entries(nil, false) or {}
		AssertEq(#list, 1, "one letter recorded")
		AssertEq(list[1].items[1].id, 1002, "the item the call took")
		AssertEq(list[1].items[1].qty, 1, "one unit")
		Restore()
	end)

	Test("Mailbox closed with an Open All take unconfirmed: the take is logged as unconfirmed and recorded in the history", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Item A", 20, 1), ItemMail("Bank", "Item B", 19, 2) })
		local History = Agio.MODULES.MailHistory
		FSM.StartOpenAll("all")
		AssertEq(c.calls[1].subject, "Item B", "the top mail is in flight")
		-- The client applies the take (one item leaves Item B), but its update does not arrive before the mailbox closes.
		Deliver(c, {})
		local logs = CaptureEvents({ ["mail.take.unconfirmed"] = true }, function()
			FSM.OnWoWEvent("MAIL_CLOSED")
		end)
		AssertEq(#logs, 1, "the unconfirmed take is logged once")
		AssertEq(FSM.GetState().state, "IDLE", "the pass stops")
		AssertEq(FSM.IsBusy(), false, "nothing is left in flight")
		local list = History.Entries(nil, false) or {}
		AssertEq(#list, 1, "the take is recorded")
		AssertEq(list[1].items[1].qty, 1, "one unit")
		Restore()
	end)

	Test("Queued take refused with the unique / max count error is stalled at once, and the next queued take starts", function()
		Fresh()
		local c = NewClient({ ItemMail("Bank", "Unique", 20, 1), ItemMail("Bank", "Next", 19, 1) })
		c.removeWhenEmpty = true
		local logs = CaptureEvents({ ["mail.queue.stalled"] = true }, function()
			AssertEq(FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey), true, "the unique mail starts")
			AssertEq(FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey), true, "the next mail waits")
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", 0, _G.ERR_ITEM_MAX_COUNT)
		end)
		AssertEq(#logs, 1, "one stall warning")
		AssertEq(logs[1].data.reason, "max_count", "the stall reason is max_count")
		AssertEq(#c.calls, 2, "the next queued take is sent at once, with no watchdog")
		AssertEq(c.calls[2].subject, "Next", "the next mail")
		AssertEq(FSM.GetState().queued, 1, "only the next take is left in the queue")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty once the next take is confirmed")
		AssertEq(#c.mails, 1, "the refused mail stays in the inbox")
		Restore()
	end)

	Test("Reader take item: announces MAIL_TAKE_CAPTURE before TakeInboxItem and brackets the call without hooks", function()
		Fresh()
		local c = NewClient({ ItemMail("Casa de Subastas", "Subasta expirada", 20, 1) })
		local trace = {}
		local EV = Agio.Contracts.EVENTS
		local acct = Agio.Accounting
		local savedCapture = acct and acct.CaptureInboxTake
		local beginCount, endCount = 0, 0
		if acct then
			acct.CaptureInboxTake = function(index)
				trace[#trace + 1] = "capture:" .. tostring(index) .. ":calls=" .. tostring(#c.calls)
				return nil
			end
		end
		Agio.Events.On(EV.MAIL_CLIENT_CALL_BEGIN, function() beginCount = beginCount + 1 end)
		Agio.Events.On(EV.MAIL_CLIENT_CALL_END, function() endCount = endCount + 1 end)
		local ok, err = pcall(function()
			local key = FSM.ReadMail(1).stableKey
			local took, why = FSM.ReadTakeItem(1, 1, key)
			AssertEq(took, true, "ReadTakeItem succeeds: " .. tostring(why))
		end)
		if acct then
			acct.CaptureInboxTake = savedCapture
		end
		if not ok then
			error(err, 0)
		end
		AssertEq(#trace, 1, "CaptureTake announced once")
		AssertEq(trace[1], "capture:1:calls=0", "captured before TakeInboxItem ran")
		AssertEq(beginCount, 1, "MAIL_CLIENT_CALL_BEGIN emitted once")
		AssertEq(endCount, 1, "MAIL_CLIENT_CALL_END emitted once")
		AssertEq(#c.calls, 1, "TakeInboxItem called once")
		AssertEq(c.calls[1].kind, "slot", "slot take call")
		Restore()
	end)

	Test("MailFSM WoW events: Agio.Events delivers event name once without shifting arguments", function()
		local seen = {}
		local saved = FSM.OnWoWEvent
		FSM.OnWoWEvent = function(event, arg1, arg2, arg3)
			seen[#seen + 1] = { event = event, arg1 = arg1, arg2 = arg2, arg3 = arg3 }
		end
		local ok, err = pcall(function()
			Agio.Events.FireWoWEventForTests("UI_ERROR_MESSAGE", 42, "Inventory is full.")
			Agio.Events.FireWoWEventForTests("CLOSE_INBOX_ITEM", 3)
			Agio.Events.FireWoWEventForTests("MAIL_FAILED", 7)
		end)
		FSM.OnWoWEvent = saved
		if not ok then
			error(err, 0)
		end
		AssertTrue(#seen >= 3, "registered listeners received all three events through Agio.Events")
		AssertEq(seen[1].event, "UI_ERROR_MESSAGE", "event name is not duplicated")
		AssertEq(seen[1].arg1, 42, "UI_ERROR_MESSAGE errorType arrives as arg1")
		AssertEq(seen[1].arg2, "Inventory is full.", "UI_ERROR_MESSAGE text arrives as arg2")
		AssertEq(seen[2].event, "CLOSE_INBOX_ITEM", "CLOSE_INBOX_ITEM event name")
		AssertEq(seen[2].arg1, 3, "CLOSE_INBOX_ITEM index arrives as arg1")
		AssertEq(seen[3].event, "MAIL_FAILED", "MAIL_FAILED event name")
		AssertEq(seen[3].arg1, 7, "MAIL_FAILED index arrives as arg1")
	end)

	Restore()
end
