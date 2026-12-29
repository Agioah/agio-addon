-- Offline tests for the manual inbox refresh of MailFSM (issue #198): MailFSM.GetRefreshState reads whether a refresh can bring
-- the mails the server holds beyond the inbox, MailFSM.RefreshInbox sends one CheckInbox when the player asks and refuses with
-- a reason otherwise (closed, busy, cooldown), and nothing else calls CheckInbox: the end of an Open All pass never does.
-- A fake client holds the mails, the total the server reports and the client's refresh cooldown.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_refresh.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	assert(FSM and FSM.GetRefreshState and FSM.RefreshInbox, "mail_refresh: MailFSM must be loaded first")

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
		if Agio.MODULES.MailHistory then
			Agio.MODULES.MailHistory.ResetForTests()
		end
	end

	-- Fake client. c.mails are the visible mails, c.total what the server holds (nil: the visible count), c.canCheck and
	-- c.secondsUntilAllowed the client's refresh cooldown, c.checkInboxCalls every CheckInbox the addon sends.
	-- A take removes its mail at once; the FSM then waits for the inbox update, which the test sends itself.
	local function NewClient(mails)
		local c = { mails = mails, total = nil, canCheck = true, secondsUntilAllowed = 0, checkInboxCalls = 0, now = 0, timers = {} }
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
			GetInboxItem = function()
				return nil
			end,
			GetInboxItemLink = function()
				return nil
			end,
			TakeInboxMoney = function(i)
				table.remove(c.mails, i)
			end,
			AutoLootMailItem = function(i)
				table.remove(c.mails, i)
			end,
			TakeInboxItem = function(i)
				table.remove(c.mails, i)
			end,
			DeleteInboxItem = function() end,
			CheckInbox = function()
				c.checkInboxCalls = c.checkInboxCalls + 1
			end,
			CanCheckInbox = function()
				return c.canCheck, c.secondsUntilAllowed
			end,
			IsCommandPending = function()
				return false
			end,
			SetOpeningAll = function() end,
			ClearSendMail = function() end,
			GetContainerNumFreeSlots = function()
				return 5, 0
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

	local function Gold(sender, money)
		return { sender = sender, subject = "Gold " .. money, money = money, cod = 0, daysLeft = 20, hasItem = 0 }
	end

	local function Open()
		FSM.OnWoWEvent("MAIL_SHOW")
	end

	Test("refresh state: 3 visible of 76 with the client ready needs a refresh and counts the 73 missing", function()
		Fresh()
		NewClient({ Gold("Bank", 1), Gold("Bank", 2), Gold("Bank", 3) }).total = 76
		local st = FSM.GetRefreshState()
		AssertEq(st.needed, true, "a refresh can bring the mails the inbox does not show")
		AssertEq(st.allowed, true, "the client allows a refresh now")
		AssertEq(st.secondsLeft, 0, "no wait")
		AssertEq(st.missing, 73, "76 on the server, 3 shown")
		FSM.ResetAPI()
	end)

	Test("refresh state: a full page of 50 never needs a refresh, however many mails the server holds", function()
		Fresh()
		local mails = {}
		for i = 1, 50 do
			mails[i] = Gold("Bank", i)
		end
		NewClient(mails).total = 76
		local st = FSM.GetRefreshState()
		AssertEq(st.needed, false, "a full page of 50 would not load more: no refresh is offered")
		AssertEq(st.missing, 26, "the 26 mails are still counted")
		FSM.ResetAPI()
	end)

	Test("refresh state: nothing missing means no refresh is needed", function()
		Fresh()
		NewClient({ Gold("Bank", 1), Gold("Bank", 2) })
		local st = FSM.GetRefreshState()
		AssertEq(st.needed, false, "the server holds no more mails")
		AssertEq(st.missing, 0, "no mail is missing")
		FSM.ResetAPI()
	end)

	Test("refresh state: the client's cooldown reads as not allowed, with the whole seconds left rounded up", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 1) })
		c.total = 10
		c.canCheck = false
		c.secondsUntilAllowed = 2.2
		local st = FSM.GetRefreshState()
		AssertEq(st.allowed, false, "the client does not allow a refresh yet")
		AssertEq(st.secondsLeft, 3, "2.2 s rounds up to 3 s")
		AssertEq(st.needed, true, "the mails are still missing")
		AssertEq(c.checkInboxCalls, 0, "reading the state never calls CheckInbox")
		FSM.ResetAPI()
	end)

	Test("RefreshInbox: with the mailbox closed it refuses with closed and calls nothing", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 1) })
		c.total = 10
		local ok, reason = FSM.RefreshInbox()
		AssertEq(ok, false, "refused")
		AssertEq(reason, "closed", "the mailbox is not open")
		AssertEq(c.checkInboxCalls, 0, "no CheckInbox")
		FSM.ResetAPI()
	end)

	Test("RefreshInbox: one click with the mailbox open and the client ready sends exactly one CheckInbox", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 1) })
		c.total = 10
		Open()
		local ok, reason = FSM.RefreshInbox()
		AssertEq(ok, true, "accepted")
		AssertEq(reason, nil, "no refusal reason")
		AssertEq(c.checkInboxCalls, 1, "exactly one CheckInbox for the click")
		FSM.ResetAPI()
	end)

	Test("RefreshInbox: during the client's cooldown it refuses with cooldown and sends nothing", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 1) })
		c.total = 10
		c.canCheck = false
		c.secondsUntilAllowed = 5
		Open()
		local ok, reason = FSM.RefreshInbox()
		AssertEq(ok, false, "refused")
		AssertEq(reason, "cooldown", "the client does not allow a refresh yet")
		AssertEq(c.checkInboxCalls, 0, "no CheckInbox during the cooldown")
		FSM.ResetAPI()
	end)

	Test("RefreshInbox: while an Open All pass runs it refuses with busy and sends nothing", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 100) })
		c.total = 10
		Open()
		FSM.StartOpenAll("all")
		AssertEq(FSM.IsBusy(), true, "the pass is taking the gold: the mailbox is busy")
		local ok, reason = FSM.RefreshInbox()
		AssertEq(ok, false, "refused")
		AssertEq(reason, "busy", "the pass is running")
		AssertEq(c.checkInboxCalls, 0, "no CheckInbox while busy")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.IsBusy(), false, "the pass ended once its take was confirmed")
		FSM.ResetAPI()
	end)

	Test("refresh: the end of an Open All pass never calls CheckInbox, even when the client allows it", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 100) })
		c.total = 76
		Open()
		FSM.StartOpenAll("all")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends with the loaded mails done")
		for _ = 1, 3 do
			c.now = c.now + 10
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		end
		AssertEq(c.checkInboxCalls, 0, "only the player's click refreshes the inbox")
		FSM.ResetAPI()
	end)

	Test("RefreshInbox: each click sends one CheckInbox, and closing the mailbox refuses the next click", function()
		Fresh()
		local c = NewClient({ Gold("Bank", 1) })
		c.total = 10
		Open()
		FSM.RefreshInbox()
		FSM.RefreshInbox()
		AssertEq(c.checkInboxCalls, 2, "two clicks, two calls")
		FSM.OnWoWEvent("MAIL_CLOSED")
		local ok, reason = FSM.RefreshInbox()
		AssertEq(ok, false, "refused after the mailbox closed")
		AssertEq(reason, "closed", "the mailbox is closed")
		AssertEq(c.checkInboxCalls, 2, "no further call")
		FSM.ResetAPI()
	end)

	-- The tests above leave the database as they found it for the other suites.
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
