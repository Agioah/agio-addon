-- Offline tests for the identity of the take queue (MailFSM): a queued mail is followed by its exact identity (sender, subject,
-- gold, COD, attachments, whole days left), never by its key alone, so a look-alike mail is never taken in its place. Identical
-- queued mails each claim their own slot, the queue's hints move with every shift of the inbox (an arrival at the top, a mail
-- that leaves), the "En cola" marks follow the same resolution, and the head of a take keeps its identity through its own partial
-- takes. A fake client holds the mails: a call is applied when the test delivers the client's answer (Deliver).
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_queue_identity.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	assert(FSM, "mail_queue_identity: MailFSM must be loaded first")

	-- The tests replace the saved variables with a fresh database; the database the other tests use is put back at the end.
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local function Fresh()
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
		Agio.db.mailAltMemory = nil
		Agio.db.mailAlts = nil
	end

	local function Restore()
		FSM.OnWoWEvent("MAIL_CLOSED")
		FSM.Stop("test_done")
		FSM.SetDatabaseErrorCallback(nil)
		FSM.ResetAPI()
		Agio.db = savedDB
		_G.AgioDB = savedGlobalDB
	end

	-- A mail with gold and attachments. Items are { name, itemID, count }; COD is never set (a COD mail is not taken).
	local function Mail(sender, subject, money, daysLeft, items)
		return { sender = sender, subject = subject, money = money or 0, cod = 0, daysLeft = daysLeft or 20, items = items or {} }
	end

	local function Item(itemID, count)
		return { name = "Item " .. itemID, itemID = itemID, count = count or 1 }
	end

	local function RemoveFirstItem(m)
		if #m.items > 0 then
			table.remove(m.items, 1)
		end
	end

	-- Fake client. c.calls records every take call with the mail it names and that mail's gold at the call. A call is applied to
	-- its mail only when Deliver runs (then the inbox update follows). A mail with no gold and no attachment leaves the inbox.
	-- c.oneAtATime: an AutoLootMailItem call takes one attachment (the client's partial take); by default it takes all of them.
	local function NewClient(mails)
		local c = { mails = mails, calls = {}, pending = nil, oneAtATime = false }
		local function Record(kind, i)
			local m = c.mails[i]
			c.calls[#c.calls + 1] = { kind = kind, index = i, mail = m, money = m and m.money or nil }
			c.pending = { kind = kind, mail = m }
		end
		FSM._api = {
			GetInboxNumItems = function()
				return #c.mails, #c.mails
			end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money, m.cod, m.daysLeft, #m.items
			end,
			GetInboxInvoiceInfo = function()
				return nil
			end,
			GetInboxText = function()
				return nil
			end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items[slot]
				if a then
					return a.name, a.itemID, nil, a.count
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
			CheckInbox = function() end,
			IsCommandPending = function()
				return false
			end,
			CanCheckInbox = function()
				return true, 0
			end,
			SetOpeningAll = function() end,
			GetContainerNumFreeSlots = function(bag)
				return (bag == 0) and 10 or 0, 0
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
			After = function() end,
			GetTime = function()
				return 0
			end,
		}
		return c
	end

	-- The client applies the pending call to its mail, then sends the inbox update.
	local function Deliver(c)
		local p = c.pending
		c.pending = nil
		local m = p and p.mail
		if m then
			if p.kind == "money" then
				m.money = 0
			elseif p.kind == "items" and not c.oneAtATime then
				m.money = 0
				m.items = {}
			else
				RemoveFirstItem(m)
			end
			if m.money == 0 and #m.items == 0 then
				for k = #c.mails, 1, -1 do
					if c.mails[k] == m then
						table.remove(c.mails, k)
						break
					end
				end
			end
		end
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	end

	-- The slots the "En cola" marks show, as text.
	local function Marks()
		local out = {}
		for _, it in ipairs(FSM.GetSummary().items) do
			if it.queued then
				out[#out + 1] = tostring(it.index)
			end
		end
		return table.concat(out, ",")
	end

	local function Money(c)
		local out = {}
		for i = 1, #c.mails do
			out[#out + 1] = tostring(c.mails[i].money)
		end
		return table.concat(out, ",")
	end

	local function Other(n)
		return Mail("Post", "Letter " .. n, 0, 20, { Item(9000 + n) })
	end

	Test("Take queue identity: mails with the same sender, subject and day but gold 50/80/90: queuing 80 and 90 takes them and leaves 50", function()
		Fresh()
		local g50 = Mail("Bank", "Gold", 50)
		local g80 = Mail("Bank", "Gold", 80)
		local g90 = Mail("Bank", "Gold", 90)
		local c = NewClient({ Other(1), Other(2), Other(3), g50, g80, g90 })
		AssertEq(FSM.QueueTakeItems(5, FSM.ReadMail(5).stableKey), true, "the 80 starts at once")
		AssertEq(FSM.QueueTakeItems(6, FSM.ReadMail(6).stableKey), true, "the 90 queues behind it")
		AssertEq(Marks(), "5,6", "the marks are on the 80 and the 90, never on the 50")
		Deliver(c)
		AssertEq(c.calls[1].money, 80, "the first take is the 80")
		AssertEq(c.calls[2].money, 90, "the second take is the 90, which moved to slot 5")
		AssertEq(c.calls[2].mail, g90, "the second call names the 90 itself")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(Money(c), "0,0,0,50", "the 50 stays in the inbox, the others are taken")
		AssertEq(c.mails[#c.mails], g50, "the 50 is the mail left")
		Restore()
	end)

	Test("Take queue identity: two identical queued mails each take a slot, the identical unqueued mail above is never taken or marked", function()
		Fresh()
		local u = Mail("Bank", "Same", 50)
		local q1 = Mail("Bank", "Same", 50)
		local q2 = Mail("Bank", "Same", 50)
		local c = NewClient({ Other(1), Other(2), Other(3), u, q1, q2 })
		AssertEq(FSM.QueueTakeItems(5, FSM.ReadMail(5).stableKey), true, "the first queued mail starts")
		AssertEq(FSM.QueueTakeItems(6, FSM.ReadMail(6).stableKey), true, "the identical second one queues")
		AssertEq(Marks(), "5,6", "two marks: the two queued mails, not the unqueued one above")
		Deliver(c)
		AssertEq(c.calls[2].mail, q2, "the second take names the second queued mail, now at slot 5")
		AssertEq(Marks(), "5", "after the shift the one queued mail left is marked at slot 5, never the unqueued one")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "both queued mails are taken")
		AssertEq(#c.mails, 4, "the three others and the unqueued look-alike stay")
		AssertEq(c.mails[4], u, "the unqueued look-alike is the mail left above the others")
		AssertEq(u.money, 50, "and it was never taken")
		Restore()
	end)

	Test("Take queue identity: a new mail arriving at the top mid-queue does not change which mails are taken", function()
		Fresh()
		local g50 = Mail("Bank", "Gold", 50)
		local g80 = Mail("Bank", "Gold", 80)
		local g90 = Mail("Bank", "Gold", 90)
		local c = NewClient({ Other(1), g50, g80, g90 })
		FSM.QueueTakeItems(3, FSM.ReadMail(3).stableKey)
		FSM.QueueTakeItems(4, FSM.ReadMail(4).stableKey)
		AssertEq(Marks(), "3,4", "the 80 and the 90 are marked")
		local arrived = Mail("Guild", "Welcome", 0, 25, { Item(9100) })
		table.insert(c.mails, 1, arrived)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Marks(), "4,5", "the marks follow the 80 and the 90 down one slot each")
		Deliver(c)
		AssertEq(c.calls[1].mail, g80, "the 80 is the first take, even though it moved")
		AssertEq(c.calls[2].mail, g90, "the 90 is the second take, never the 50 above it")
		AssertEq(c.calls[2].index, 4, "the 90 is at slot 4 now")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		AssertEq(c.mails[1], arrived, "the arrived mail is untouched at the top")
		AssertEq(c.mails[3], g50, "the 50 is untouched")
		Restore()
	end)

	Test("Take queue identity: a queued mail whose gold changed, or that left, is skipped and no look-alike is taken for it", function()
		Fresh()
		local g50 = Mail("Bank", "Gold", 50)
		local g80 = Mail("Bank", "Gold", 80)
		local c = NewClient({ g50, g80 })
		FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey)
		FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		AssertEq(FSM.GetState().queued, 2, "the 80 is in flight and the 50 waits")
		g50.money = 55
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(Marks(), "2", "the changed 50 is no longer queued: only the 80 is marked")
		Deliver(c)
		AssertEq(#c.calls, 1, "no call for the changed 50")
		AssertEq(FSM.GetState().queued, 0, "the changed 50 is skipped, the queue is empty")
		AssertEq(g50.money, 55, "the changed mail is left untouched")
		Restore()
	end)

	Test("Take queue identity: the head of a take keeps its identity through its own partial takes, the identical mail above is never called", function()
		Fresh()
		local u = Mail("Bank", "Two", 0, 20, { Item(1001), Item(1002) })
		local q = Mail("Bank", "Two", 0, 20, { Item(1001), Item(1002) })
		local c = NewClient({ u, q })
		c.oneAtATime = true
		AssertEq(FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey), true, "the take of the second mail starts")
		Deliver(c)
		AssertEq(#c.calls, 2, "the partial take sends its next call at once")
		AssertEq(c.calls[2].index, 2, "to the same mail: its identity follows its own change")
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "the mail is empty: the take is finished")
		AssertEq(#c.mails, 1, "one mail is left")
		AssertEq(c.mails[1], u, "the identical mail above is untouched")
		AssertEq(#u.items, 2, "and keeps both of its attachments")
		for _, call in ipairs(c.calls) do
			AssertEq(call.mail, q, "every call names the queued mail")
		end
		Restore()
	end)

	Test("Take queue identity: a queued mail is refused again in its own slot, and its identical look-alike is queued", function()
		Fresh()
		local q = Mail("Bank", "Same", 50)
		local u = Mail("Bank", "Same", 50)
		local c = NewClient({ u, q })
		AssertEq(FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey), true, "the mail in slot 2 starts")
		local ok, why = FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey)
		AssertEq(why, "duplicate", "the mail in flight is refused again in its slot")
		ok, why = FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		AssertEq(ok, true, "the identical mail in slot 1 is another mail")
		AssertEq(why, "queued", "it queues behind the one in flight")
		AssertEq(Marks(), "1,2", "both identical mails are marked")
		Deliver(c)
		Deliver(c)
		AssertEq(FSM.GetState().queued, 0, "both are taken")
		AssertEq(#c.mails, 0, "the inbox is empty")
		Restore()
	end)

	Test("Take queue identity: a mail that is gone when its entry starts is skipped with a log and no call is made", function()
		Fresh()
		local a = Mail("Bank", "Gone A", 80)
		local b = Mail("Bank", "Gone B", 60)
		local c = NewClient({ a, b })
		FSM.QueueTakeItems(1, FSM.ReadMail(1).stableKey)
		FSM.QueueTakeItems(2, FSM.ReadMail(2).stableKey)
		table.remove(c.mails, 2)
		Deliver(c)
		AssertEq(#c.calls, 1, "only the first take was called")
		AssertEq(FSM.GetState().queued, 0, "the vanished mail is not left in the queue")
		Restore()
	end)
end
