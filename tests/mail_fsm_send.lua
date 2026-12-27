-- Offline tests for MailFSM: the mail reader (ReadMail, the take / delete actions and the fingerprint lookup),
-- the selection rules of the bulk send, the money send (the gold-only route and the gold of the items route), the funds check, the
-- self-recipient guard on every route and the send-done callback. A fake client records every API call.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_fsm_send.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	local MailAlts = Agio.MODULES.MailAlts
	local ItemMatch = Agio.ItemMatch
	assert(FSM and MailAlts and ItemMatch, "mail_fsm_send: MailFSM, MailAlts and ItemMatch must be loaded first")

	-- The tests replace the saved variables with a fresh database; the database the other tests use is put back
	-- at the end, so the accounting and character registry of later tests are not changed by these tests.
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	-- Client calls that change the game (reads such as GetMoney or GetInboxHeaderInfo are not in this list).
	local MUTATING = {
		ClearSendMail = true, PickupContainerItem = true, ClickSendMailItemButton = true, SendMail = true,
		SetSendMailMoney = true, TakeInboxMoney = true, TakeInboxItem = true, DeleteInboxItem = true,
		AutoLootMailItem = true, CheckInbox = true,
	}

	local PLAYER_GLOBALS = { "UnitName", "GetRealmName", "UnitFactionGroup", "UnitClass", "UnitLevel", "IsInGuild" }

	-- The connected character is Lumen Ventisca on WoW Forever (PvE), Alliance.
	local function WithPlayer(fn)
		local saved = {}
		for i = 1, #PLAYER_GLOBALS do
			saved[PLAYER_GLOBALS[i]] = _G[PLAYER_GLOBALS[i]]
		end
		_G.UnitName = function() return "Lumen", "Ventisca" end
		_G.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
		_G.UnitFactionGroup = function() return "Alliance", "Alianza" end
		_G.UnitClass = function() return "Mage", "MAGE" end
		_G.UnitLevel = function() return 60 end
		_G.IsInGuild = function() return false end
		local ok, err = pcall(fn)
		-- Walk the name list, not the saved table: a global that was nil before must be set back to nil.
		for i = 1, #PLAYER_GLOBALS do
			_G[PLAYER_GLOBALS[i]] = saved[PLAYER_GLOBALS[i]]
		end
		if not ok then
			error(err, 0)
		end
	end

	local function Fresh()
		FSM.StopByUser()
		FSM.SetSendDoneCallback(nil)
		FSM.SetCallback(nil)
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		Agio.db.mailAltMemory = nil
		Agio.db.mailAlts = nil
	end

	-- The one door of the send, MailFSM.Send, built the way MailPanel builds its request: Enviar (items, the gold on
	-- batch 1), Enviar todo (the whole inbox) and the gold-only send all go through it. These helpers keep the call shapes
	-- the tests were written with.
	local function BulkSend(dest, pattern, subject, opts)
		opts = opts or {}
		return FSM.Send({ dest = dest, pattern = pattern, subject = subject, selection = opts.selection, money = opts.money })
	end

	local function MoneySend(dest, copper, subject)
		return FSM.Send({ dest = dest, money = copper, subject = subject })
	end

	-- Bag 0 with the given slots (bag slot i = entries[i]).
	local BAG = {
		{ itemID = 1001, name = "Hilo de Lino", stackCount = 5 },
		{ itemID = 1002, name = "Piedra de Luz", stackCount = 3 },
		{ itemID = 1003, name = "Hilo de Seda", stackCount = 2 },
	}

	local function ManyBag(n)
		local out = {}
		for i = 1, n do
			out[i] = { itemID = 2000 + i, name = "Mineral " .. i, stackCount = 1 }
		end
		return out
	end

	-- Fake client. Every API call is recorded in c.calls; the scheduler keeps the timers in c.timers.
	local function NewClient(setup)
		local c = {
			calls = {},
			timers = {},
			picked = {},
			sent = {},
			moneySet = {},
			taken = {},
			now = 0,
			money = setup.money or 10000000,
			price = setup.price or 30,
			freeSlots = setup.freeSlots or 10,
			mails = setup.mails or {},
			bag = setup.bag or {},
		}
		local raw = {
			GetInboxNumItems = function()
				return #c.mails, #c.mails
			end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, m.daysLeft or 20, m.hasItem or 0
			end,
			GetInboxInvoiceInfo = function(i)
				local m = c.mails[i]
				return m and m.invoiceType or nil
			end,
			GetInboxText = function(i)
				local m = c.mails[i]
				return m and m.body or nil
			end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items and m.items[slot]
				if a then
					return a.name, a.itemID, a.icon, a.count, 1, true
				end
				return nil
			end,
			GetInboxItemLink = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items and m.items[slot]
				return a and a.link or nil
			end,
			TakeInboxMoney = function(i)
				c.mails[i].money = 0
			end,
			TakeInboxItem = function(i, slot)
				c.taken[#c.taken + 1] = { index = i, slot = slot }
				local m = c.mails[i]
				if m and m.items then
					m.items[slot] = nil
				end
			end,
			DeleteInboxItem = function(i)
				table.remove(c.mails, i)
			end,
			-- One call takes the gold and the items of the mail together (AutoLootMailItem), as the client does.
			AutoLootMailItem = function(i)
				local m = c.mails[i]
				if m then
					m.money = 0
					m.items = nil
					m.hasItem = 0
				end
			end,
			CheckInbox = function() end,
			GetContainerNumSlots = function(bag)
				return (bag == 0) and #c.bag or 0
			end,
			GetContainerItemInfo = function(bag, slot)
				if bag == 0 and c.bag[slot] then
					local e = c.bag[slot]
					return {
						itemID = e.itemID,
						stackCount = e.stackCount,
						isLocked = e.isLocked == true,
						isBound = false,
						quality = 1,
						name = e.name,
					}
				end
				return nil
			end,
			GetContainerNumFreeSlots = function(bag)
				if bag == 0 then
					return c.freeSlots, 0
				end
				return 0, 0
			end,
			PickupContainerItem = function(bag, slot)
				c.picked[#c.picked + 1] = slot
			end,
			GetItemInfo = function()
				return nil
			end,
			ClearSendMail = function() end,
			ClickSendMailItemButton = function() end,
			SendMail = function(dest, subject)
				c.sent[#c.sent + 1] = { dest = dest, subject = subject }
			end,
			SetSendMailMoney = function(copper)
				c.moneySet[#c.moneySet + 1] = copper
			end,
			GetMoney = function()
				return c.money
			end,
			GetSendMailPrice = function()
				return c.price
			end,
			After = function(delay, fn)
				c.timers[#c.timers + 1] = { delay = delay, fn = fn }
			end,
			GetTime = function()
				return c.now
			end,
		}
		FSM._api = {}
		for name, fn in pairs(raw) do
			FSM._api[name] = function(...)
				c.calls[#c.calls + 1] = name
				return fn(...)
			end
		end
		return c
	end

	-- Runs the short timers (the throttle between batches). The 5 s ACK timeout stays pending.
	local function FlushThrottle(c)
		local guard = 0
		while true do
			local idx = nil
			for i = 1, #c.timers do
				if c.timers[i].delay < 1 then
					idx = i
					break
				end
			end
			if not idx then
				return
			end
			local t = table.remove(c.timers, idx)
			t.fn()
			guard = guard + 1
			AssertTrue(guard < 100, "the throttle timers must settle")
		end
	end

	local function CountCalls(c, name)
		local n = 0
		for i = 1, #c.calls do
			if c.calls[i] == name then
				n = n + 1
			end
		end
		return n
	end

	local function FirstIndex(c, name)
		for i = 1, #c.calls do
			if c.calls[i] == name then
				return i
			end
		end
		return nil
	end

	local function MutatingCalls(c)
		local out = {}
		for i = 1, #c.calls do
			if MUTATING[c.calls[i]] then
				out[#out + 1] = c.calls[i]
			end
		end
		return out
	end

	local function ItemIds(batches)
		local ids = {}
		for _, b in ipairs(batches) do
			for _, it in ipairs(b) do
				ids[#ids + 1] = tostring(it.itemID)
			end
		end
		table.sort(ids)
		return table.concat(ids, ",")
	end

	local function Picked(c)
		return table.concat(c.picked, ",")
	end

	-- ---------------------------------------------------------------------------
	-- Reader
	-- ---------------------------------------------------------------------------
	local function SampleMails()
		return {
			{
				sender = "Casa de subastas", subject = "Venta: Hilo", money = 1500, cod = 0, daysLeft = 29,
				hasItem = 2, invoiceType = "seller", body = "Gracias",
				items = {
					[1] = { name = "Hilo de Lino", itemID = 1001, icon = 5, count = 4, link = "|Hitem:1001|" },
					[3] = { name = "Piedra de Luz", itemID = 1002, icon = 6, count = 1 },
				},
			},
			{ sender = "Bram", subject = "Sin texto", money = 0, cod = 0, daysLeft = 10, hasItem = 0 },
		}
	end

	Test("MailFSM reader: ReadMail returns the mail shape with the occupied attachment slots", function()
		Fresh()
		local c = NewClient({ mails = SampleMails() })
		local m, reason = FSM.ReadMail(1)
		AssertEq(reason, nil, "a valid index has no reason")
		AssertEq(m.index, 1, "index")
		AssertEq(m.sender, "Casa de subastas", "sender")
		AssertEq(m.subject, "Venta: Hilo", "subject")
		AssertEq(m.body, "Gracias", "body text")
		AssertEq(m.money, 1500, "money")
		AssertEq(m.cod, 0, "cod")
		AssertEq(m.daysLeft, 29, "days left")
		AssertEq(m.isAh, true, "an auction house mail is flagged")
		AssertEq(m.isSale, true, "a seller invoice is a sale")
		AssertEq(m.invoiceType, "seller", "invoice type")
		AssertEq(m.fingerprint, "Casa de subastas|Venta: Hilo|1500|2|29", "fingerprint is BuildMailSig of the header")
		AssertEq(#m.attachments, 2, "only the occupied slots 1 and 3")
		AssertEq(m.attachments[1].slot, 1, "first attachment slot")
		AssertEq(m.attachments[1].name, "Hilo de Lino", "first attachment name")
		AssertEq(m.attachments[1].count, 4, "first attachment count")
		AssertEq(m.attachments[1].link, "|Hitem:1001|", "first attachment link")
		AssertEq(m.attachments[2].slot, 3, "second attachment slot")
		AssertEq(CountCalls(c, "GetInboxText"), 1, "the body is read once")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: no body is nil, an invalid index is no_mail", function()
		Fresh()
		NewClient({ mails = SampleMails() })
		local m = FSM.ReadMail(2)
		AssertEq(m.body, nil, "a mail without text has no body")
		AssertEq(#m.attachments, 0, "and no attachments")
		local none, why = FSM.ReadMail(3)
		AssertEq(none, nil, "index past the inbox")
		AssertEq(why, "no_mail", "explicit reason")
		none, why = FSM.ReadMail(0)
		AssertEq(why, "no_mail", "index 0 is invalid")
		none, why = FSM.ReadMail(1.5)
		AssertEq(why, "no_mail", "a fractional index is invalid")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: every action is refused while the FSM is not idle", function()
		Fresh()
		local c = NewClient({
			mails = {
				{ sender = "Bram", subject = "Oro", money = 100, cod = 0, daysLeft = 20, hasItem = 0 },
				{ sender = "Lumen", subject = "Objeto", money = 0, cod = 0, daysLeft = 20, hasItem = 1,
					items = { [1] = { name = "Hilo de Lino", itemID = 1001, count = 1 } } },
			},
			bag = BAG,
		})
		local started, startWhy = BulkSend("Amigo Uno", "i", "T")
		AssertEq(started, true, "a bulk send is running (the FSM is busy)")
		AssertEq(startWhy, nil, "no reason on start")

		local ok, why = FSM.ReadTakeItem(2, 1)
		AssertEq(why, "busy", "take item refused while busy")
		ok, why = FSM.ReadDelete(2)
		AssertEq(why, "busy", "delete refused while busy")
		AssertEq(CountCalls(c, "TakeInboxItem"), 0, "no item taken")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "nothing deleted")

		FSM.Stop("test_done")
		ok, why = FSM.ReadTakeItem(2, 1)
		AssertEq(ok, true, "the same action works once idle")
		AssertEq(why, nil, "no reason")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: COD mails refuse every take and delete", function()
		Fresh()
		local c = NewClient({
			mails = {
				{ sender = "Cobro", subject = "COD con oro", money = 300, cod = 500, daysLeft = 20, hasItem = 0 },
				{ sender = "Cobro", subject = "COD con objeto", money = 0, cod = 500, daysLeft = 20, hasItem = 1,
					items = { [1] = { name = "Hilo de Lino", itemID = 1001, count = 1 } } },
			},
		})
		local _, why = FSM.ReadTakeItem(2, 1)
		AssertEq(why, "cod", "COD item refused")
		ok, why = FSM.ReadDelete(2)
		AssertEq(why, "cod", "COD delete refused")
		AssertEq(CountCalls(c, "TakeInboxMoney"), 0, "no client take")
		AssertEq(CountCalls(c, "TakeInboxItem"), 0, "no client item take")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "no client delete")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: Borrar only on an empty mail (no money, no attachments, no COD)", function()
		Fresh()
		local c = NewClient({
			mails = {
				{ sender = "S", subject = "Vacia", money = 0, cod = 0, daysLeft = 20, hasItem = 0 },
				{ sender = "S", subject = "Con oro", money = 50, cod = 0, daysLeft = 20, hasItem = 0 },
				{ sender = "S", subject = "Con objeto", money = 0, cod = 0, daysLeft = 20, hasItem = 1,
					items = { [1] = { name = "Hilo de Lino", itemID = 1001, count = 1 } } },
				{ sender = "S", subject = "Objeto sin contador", money = 0, cod = 0, daysLeft = 20, hasItem = 0,
					items = { [2] = { name = "Piedra de Luz", itemID = 1002, count = 1 } } },
			},
		})
		local ok, why = FSM.ReadDelete(2)
		AssertEq(why, "not_empty", "money blocks the delete")
		AssertEq(ok, false, "refused")
		ok, why = FSM.ReadDelete(3)
		AssertEq(why, "not_empty", "an attachment blocks the delete")
		ok, why = FSM.ReadDelete(4)
		AssertEq(why, "not_empty", "an occupied slot blocks the delete even when the counter is 0")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "nothing deleted so far")
		ok, why = FSM.ReadDelete(1)
		AssertEq(ok, true, "an empty mail is deleted")
		AssertEq(why, nil, "no reason")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 1, "DeleteInboxItem called once")
		ok, why = FSM.ReadDelete(99)
		AssertEq(why, "no_mail", "an index past the inbox is no_mail")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: ReadTakeItem refuses an empty slot and a full bag, and takes the given slot", function()
		Fresh()
		local c = NewClient({
			mails = { { sender = "S", subject = "Dos", money = 0, cod = 0, daysLeft = 20, hasItem = 1,
				items = { [1] = { name = "Hilo de Lino", itemID = 1001, count = 4 } } } },
			freeSlots = 0,
		})
		local ok, why = FSM.ReadTakeItem(1, 1)
		AssertEq(ok, false, "a full bag refuses the item")
		AssertEq(why, "bags_full", "bags_full reason")
		AssertEq(CountCalls(c, "TakeInboxItem"), 0, "nothing taken into a full bag")

		c.freeSlots = 5
		ok, why = FSM.ReadTakeItem(1, 2)
		AssertEq(why, "no_item", "slot 2 is empty")
		ok, why = FSM.ReadTakeItem(1, 1)
		AssertEq(ok, true, "slot 1 is taken")
		AssertEq(c.taken[1].index, 1, "the mail index")
		AssertEq(c.taken[1].slot, 1, "the attachment slot")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: FindMailByFingerprint follows the mail after an index shift", function()
		Fresh()
		local c = NewClient({
			mails = {
				{ sender = "A", subject = "Uno", money = 10, cod = 0, daysLeft = 20, hasItem = 0 },
				{ sender = "B", subject = "Dos", money = 20, cod = 0, daysLeft = 20, hasItem = 0 },
				{ sender = "C", subject = "Tres", money = 30, cod = 0, daysLeft = 20, hasItem = 0 },
			},
		})
		local sig = FSM.ReadMail(3).fingerprint
		AssertEq(FSM.FindMailByFingerprint(sig), 3, "found at its index")
		table.remove(c.mails, 1)
		AssertEq(FSM.FindMailByFingerprint(sig), 2, "the mail moved down one slot after the first mail left")
		AssertEq(FSM.FindMailByFingerprint("no such mail"), nil, "an unknown fingerprint is nil")
		AssertEq(FSM.FindMailByFingerprint(nil), nil, "a missing fingerprint is nil")
		FSM.ResetAPI()
	end)

	-- ---------------------------------------------------------------------------
	-- Selection
	-- ---------------------------------------------------------------------------
	Test("MailFSM selection: a non-empty selection replaces the pattern, an empty one falls back to it", function()
		Fresh()
		NewClient({ bag = BAG })
		local batches = FSM.BuildSendBatches("Hilo", nil)
		AssertEq(ItemIds(batches), "1001,1003", "nil selection: the pattern decides")
		batches = FSM.BuildSendBatches("Hilo", {})
		AssertEq(ItemIds(batches), "1001,1003", "empty selection: the pattern decides")
		batches = FSM.BuildSendBatches("Hilo", { [1002] = false })
		AssertEq(ItemIds(batches), "1001,1003", "a selection with nothing on is empty: the pattern decides")
		batches = FSM.BuildSendBatches("Hilo", { [1002] = true })
		AssertEq(ItemIds(batches), "1002", "a selection overrides the pattern")
		batches = FSM.BuildSendBatches("", { [1001] = true, [1003] = true })
		AssertEq(ItemIds(batches), "1001,1003", "a selection also works with a blank pattern")
		FSM.ResetAPI()
	end)

	Test("MailFSM selection: a blank pattern without a selection sends nothing and makes no client call", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		for _, pattern in ipairs({ "", "   ", "\t ", false }) do
			local ok, reason = BulkSend("Amigo Uno", pattern, "T")
			AssertEq(ok, false, "refused for pattern " .. tostring(pattern))
			AssertEq(reason, "no_filter", "the reason is no_filter")
		end
		local ok, reason = BulkSend("Amigo Uno", nil, "T", { selection = {} })
		AssertEq(reason, "no_filter", "an empty selection is no selection")
		AssertEq(#c.calls, 0, "no client function was called")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		AssertEq(#c.sent, 0, "nothing was mailed")
		FSM.ResetAPI()
	end)

	Test("MailFSM selection: separators alone are a blank pattern (no_filter, no client call), money included", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		for _, pattern in ipairs({ ";", " ; ", " ;; ; " }) do
			local ok, reason = BulkSend("Amigo Uno", pattern, "T")
			AssertEq(ok, false, "refused for pattern " .. pattern)
			AssertEq(reason, "no_filter", "separators only is blank for " .. pattern)
		end
		AssertEq(#c.calls, 0, "no client function was called")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		FSM.ResetAPI()
	end)

	Test("MailFSM selection: several patterns separated by ';' send the items that match any of them", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		local batches = FSM.BuildSendBatches("lino; seda", nil)
		AssertEq(ItemIds(batches), "1001,1003", "Hilo de Lino and Hilo de Seda match, Piedra de Luz does not")
		local ok = BulkSend("Amigo Uno", "lino;seda", "T")
		AssertEq(ok, true, "a multi-pattern box sends")
		AssertEq(Picked(c), "1,3", "the two stacks that match a part are picked up")
		AssertEq(next(Agio.db.mailAltMemory or {}), nil, "no per-recipient SQL memory entry is written")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM selection: a selection with a blank pattern sends the selection only", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		local ok, reason = BulkSend("Amigo Uno", "  ", "T", { selection = { [1002] = true } })
		AssertEq(ok, true, "the selection is sent")
		AssertEq(reason, nil, "no reason")
		AssertEq(Picked(c), "2", "only the stack of item 1002 was picked up")
		AssertEq(#c.sent, 1, "one mail")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM selection: a typed search sends the matching items with no saved per-recipient chip", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		local ok = BulkSend("Amigo Uno", "Hilo", "T")
		AssertEq(ok, true, "a non-blank search sends")
		AssertEq(Picked(c), "1,3", "the search matches the two Hilo stacks")
		AssertEq(next(Agio.db.mailAltMemory or {}), nil, "no SQL memory entry is written")
		FSM.Stop("test_done")

		c = NewClient({ bag = BAG })
		ok = BulkSend("Otro Alt", "Hilo", "T", { selection = { [1002] = true } })
		AssertEq(ok, true, "the manual selection sends")
		AssertEq(Picked(c), "2", "the selection wins over the search")
		AssertEq(next(Agio.db.mailAltMemory or {}), nil, "a manual selection saves no chip either")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	-- ---------------------------------------------------------------------------
	-- Money
	-- ---------------------------------------------------------------------------
	Test("MailFSM money: the gold of the items route is set once, before the first SendMail, and never on batch 2", function()
		Fresh()
		local c = NewClient({ bag = ManyBag(13), money = 1000000 })
		local ok, reason = BulkSend("Amigo Uno", "i", "T", { money = 5000 })
		AssertEq(ok, true, "started: " .. tostring(reason))
		AssertEq(#c.sent, 1, "batch 1 is mailed")
		AssertEq(#c.moneySet, 1, "the gold is set once")
		AssertEq(c.moneySet[1], 5000, "the amount is the copper given")
		AssertTrue(FirstIndex(c, "SetSendMailMoney") < FirstIndex(c, "SendMail"), "SetSendMailMoney comes before SendMail")

		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(#c.sent, 2, "batch 2 is mailed")
		AssertEq(#c.moneySet, 1, "batch 2 never carries the gold")

		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "the operation ends after the last batch")
		AssertEq(#c.moneySet, 1, "still set once")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: a bulk send without opts keeps today's behaviour (no gold call)", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		local ok = BulkSend("Amigo Uno", "Hilo", "T")
		AssertEq(ok, true, "started")
		AssertEq(#c.moneySet, 0, "no SetSendMailMoney call")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: the gold-only route sends gold with no items, then reports the carried money on ACK", function()
		Fresh()
		local infos = {}
		FSM.SetSendDoneCallback(function(info) infos[#infos + 1] = info end)
		local c = NewClient({ bag = BAG, money = 1000000 })
		local ok, reason = MoneySend("Amigo Uno", 12345, "Dinero")
		AssertEq(ok, true, "started: " .. tostring(reason))
		AssertEq(c.moneySet[1], 12345, "the gold is set")
		AssertEq(#c.moneySet, 1, "set once")
		AssertEq(#c.sent, 1, "one mail")
		AssertEq(c.sent[1].dest, "Amigo Uno", "to the recipient")
		AssertEq(c.sent[1].subject, "Dinero", "with the subject")
		AssertEq(CountCalls(c, "PickupContainerItem"), 0, "no item is picked up")
		AssertEq(CountCalls(c, "ClickSendMailItemButton"), 0, "no item is attached")
		AssertTrue(FirstIndex(c, "ClearSendMail") < FirstIndex(c, "SetSendMailMoney"), "the mail is cleared before the gold")
		AssertTrue(FirstIndex(c, "SetSendMailMoney") < FirstIndex(c, "SendMail"), "the gold is set before SendMail")

		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(#infos, 1, "the send-done callback fired on the ACK")
		AssertEq(infos[1].success, true, "success")
		AssertEq(infos[1].carriedMoney, true, "this mail carried the gold")
		AssertEq(infos[1].copper, 12345, "the copper carried")
		AssertEq(infos[1].lastBatch, true, "it is the only batch")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "the money send ends")
		AssertEq(Agio.db.mailRecents[1], "Amigo Uno", "the recipient becomes a recent after the ACK")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: MAIL_FAILED and an ACK timeout report failure and never re-send the gold", function()
		Fresh()
		local infos = {}
		FSM.SetSendDoneCallback(function(info) infos[#infos + 1] = info end)
		local c = NewClient({ bag = BAG, money = 1000000 })
		MoneySend("Amigo Uno", 700, "Dinero")
		FSM.OnWoWEvent("MAIL_FAILED")
		AssertEq(infos[#infos].success, false, "a failed mail reports failure")
		AssertEq(infos[#infos].reason, "mail_failed", "with the reason")
		AssertEq(infos[#infos].carriedMoney, true, "and says the gold was in that mail")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stops")
		FlushThrottle(c)
		AssertEq(#c.sent, 1, "nothing is sent again")
		AssertEq(#c.moneySet, 1, "the gold is not re-attached")

		MoneySend("Amigo Uno", 700, "Dinero")
		local timeout = nil
		for i = 1, #c.timers do
			if c.timers[i].delay >= 1 then
				timeout = c.timers[i]
			end
		end
		AssertTrue(timeout ~= nil, "an ACK timeout is scheduled")
		timeout.fn()
		AssertEq(infos[#infos].success, false, "the timeout reports failure")
		AssertEq(infos[#infos].reason, "send_timeout", "with the timeout reason")
		AssertEq(FSM.GetState().state, "IDLE", "the timeout stops the FSM")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: the send-done callback marks the money batch and the last batch", function()
		Fresh()
		local infos = {}
		FSM.SetSendDoneCallback(function(info) infos[#infos + 1] = info end)
		local c = NewClient({ bag = ManyBag(13), money = 1000000 })
		BulkSend("Amigo Uno", "i", "T", { money = 900 })
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(infos[1].batch, 1, "batch 1 reported")
		AssertEq(infos[1].carriedMoney, true, "batch 1 carried the gold")
		AssertEq(infos[1].lastBatch, false, "batch 1 is not the last")
		FlushThrottle(c)
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(infos[2].batch, 2, "batch 2 reported")
		AssertEq(infos[2].carriedMoney, false, "batch 2 carried no gold")
		AssertEq(infos[2].lastBatch, true, "batch 2 is the last")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: insufficient funds blocks before any changing client call", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000 })
		local ok, reason = MoneySend("Amigo Uno", 5000, "Dinero")
		AssertEq(ok, false, "the gold-only send is refused")
		AssertEq(reason, "insufficient_funds", "the reason")
		ok, reason = BulkSend("Amigo Uno", "i", "T", { money = 5000 })
		AssertEq(ok, false, "the items send with gold is refused")
		AssertEq(reason, "insufficient_funds", "the reason")
		AssertEq(#MutatingCalls(c), 0, "no mail call was made")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		AssertEq(#c.sent, 0, "nothing mailed")

		c.money = 5000 + 30 -- the amount plus one postage is exactly enough
		ok = MoneySend("Amigo Uno", 5000, "Dinero")
		AssertEq(ok, true, "the exact amount with postage is allowed")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: a missing or zero total with no filter is nothing to send", function()
		Fresh()
		local c = NewClient({ bag = BAG })
		-- No filter and no total is nothing to send: the same refusal as an empty filter (no_money is not returned any more).
		local ok, reason = FSM.Send({ dest = "Amigo Uno", money = 0, subject = "Dinero" })
		AssertEq(ok, false, "zero is refused")
		AssertEq(reason, "no_filter", "zero with no filter is nothing to send")
		ok, reason = FSM.Send({ dest = "Amigo Uno", money = nil, subject = "Dinero" })
		AssertEq(reason, "no_filter", "nil with no filter is nothing to send")
		AssertEq(#MutatingCalls(c), 0, "no mail call was made")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: the recipient is checked first on every route (no_dest and self_recipient)", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		WithPlayer(function()
			local ok, reason = BulkSend("", "i", "T", { money = 100 })
			AssertEq(reason, "no_dest", "an empty recipient")
			ok, reason = MoneySend("   ", 100, "T")
			AssertEq(reason, "no_dest", "a blank money recipient")

			local selfRoutes = {
				function() return BulkSend("Lumen Ventisca", "i", "T") end,
				function() return BulkSend("Lumen Ventisca", "", "T", { selection = { [1001] = true } }) end,
				function() return BulkSend("lumen ventisca - pve", "i", "T", { money = 100 }) end,
				function() return MoneySend("lumen ventisca - pve", 100, "T") end,
				function() return FSM.Send({ dest = "Lumen Ventisca" }) end,
				function() return FSM.Send({ dest = "Lumen Ventisca", pattern = "", money = 100 }) end,
			}
			for i = 1, #selfRoutes do
				local okSelf, reasonSelf = selfRoutes[i]()
				AssertEq(okSelf, false, "route " .. i .. " is refused")
				AssertEq(reasonSelf, "self_recipient", "route " .. i .. " reports self_recipient")
			end
		end)
		AssertEq(#MutatingCalls(c), 0, "no route called the client")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		AssertEq(#c.sent, 0, "nothing mailed to self")
		FSM.ResetAPI()
	end)

	Test("MailFSM reader: the stable key ignores gold and items, and FindMailByStableKey picks the closest identical mail", function()
		Fresh()
		local c = NewClient({ mails = {
			{ sender = "Amigo", subject = "Oro", money = 100, daysLeft = 20 },
			{ sender = "Otro", subject = "Hola", money = 0, daysLeft = 20 },
			{ sender = "Amigo", subject = "Oro", money = 100, daysLeft = 20 },
			{ sender = "Amigo", subject = "Oro", money = 100, daysLeft = 20 },
		} })
		local m = FSM.ReadMail(3)
		AssertTrue(type(m.stableKey) == "string" and m.stableKey ~= "", "ReadMail carries a stable key")
		AssertEq(FSM.FindMailByStableKey(m.stableKey, 3), 3, "the identical mail nearest to 3 is 3")
		AssertEq(FSM.FindMailByStableKey(m.stableKey, 4), 4, "the identical mail nearest to 4 is 4")
		AssertEq(FSM.FindMailByStableKey(m.stableKey, 1), 1, "the identical mail nearest to 1 is 1")
		AssertEq(FSM.FindMailByStableKey("nobody|none|0", 1), nil, "an unknown key finds nothing")
		AssertEq(FSM.FindMailByStableKey(nil, 1), nil, "no key finds nothing")

		local before = m.fingerprint
		local ok = FSM.QueueTakeItems(3, m.stableKey)
		AssertEq(ok, true, "the gold of mail 3 is taken (take all starts at once)")
		local after = FSM.ReadMail(3)
		AssertTrue(after.fingerprint ~= before, "the fingerprint changes after taking gold")
		AssertEq(after.stableKey, m.stableKey, "the stable key does not change")
		AssertEq(FSM.FindMailByStableKey(m.stableKey, 3), 3, "the reader finds its mail after taking gold")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: an amount above the copper limit is refused before any client call, even with more money held", function()
		Fresh()
		local limit = Agio.Money.MAX_COPPER
		local c = NewClient({ bag = BAG, money = limit * 4 })
		local ok, reason = MoneySend("Amigo Uno", limit + 1, "Dinero")
		AssertEq(ok, false, "the gold-only send above the limit is refused")
		AssertEq(reason, "insufficient_funds", "the reason")
		ok, reason = BulkSend("Amigo Uno", "i", "T", { money = limit + 1 })
		AssertEq(ok, false, "the items send above the limit is refused")
		AssertEq(reason, "insufficient_funds", "the reason")
		ok, reason = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true }, money = limit + 1 } } })
		AssertEq(ok, false, "the plan with an amount above the limit is refused")
		AssertEq(reason, "insufficient_funds", "the plan's reason")
		AssertEq(#MutatingCalls(c), 0, "no mail call was made for any of them")
		AssertEq(#c.sent, 0, "nothing mailed")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		ok = MoneySend("Amigo Uno", limit, "Dinero")
		AssertEq(ok, true, "the limit itself is a valid amount when the client holds it")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM money: the funds check reserves one postage per batch (copper + postage * batches <= GetMoney)", function()
		Fresh()
		-- 13 stacks make two batches: the amount plus two postages is one copper more than the client holds.
		local c = NewClient({ bag = ManyBag(13), money = 5000 + 2 * 30 - 1 })
		local ok, reason = BulkSend("Amigo Uno", "i", "T", { money = 5000 })
		AssertEq(ok, false, "the bulk send with gold is refused")
		AssertEq(reason, "insufficient_funds", "the reason")
		AssertEq(#MutatingCalls(c), 0, "no mail call was made")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")

		c.money = 5000 + 2 * 30 -- exactly enough for two postages
		ok = BulkSend("Amigo Uno", "i", "T", { money = 5000 })
		AssertEq(ok, true, "the send starts with exactly enough money")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM send: no filter with a total is the gold-only route: one mail per send, no item picked, the gold on it", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local patterns = { "", "   ", " ; ", false }
		for i = 1, #patterns do
			local ok, reason, kind = FSM.Send({ dest = "Amigo Uno", pattern = patterns[i], money = 100, subject = "T" })
			AssertEq(ok, true, "sent for pattern " .. tostring(patterns[i]) .. ": " .. tostring(reason))
			AssertEq(kind, "money", "the route is money")
			AssertEq(FSM.GetState().state, "WAIT_ACK", "waiting for the ACK of the gold mail")
			FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
			FlushThrottle(c)
			AssertEq(FSM.GetState().state, "IDLE", "the one mail ends the run")
		end
		AssertEq(CountCalls(c, "PickupContainerItem"), 0, "no item is picked up")
		AssertEq(CountCalls(c, "ClickSendMailItemButton"), 0, "no item is attached")
		AssertEq(#c.sent, 4, "one mail per send")
		AssertEq(#c.moneySet, 4, "the gold is set once per mail")
		AssertEq(c.moneySet[1], 100, "100 copper")
		FSM.ResetAPI()
	end)

	Test("MailFSM send: a selection with a total is the items route (kind bulk), the gold on batch 1 before SendMail", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local ok, reason, kind = FSM.Send({ dest = "Amigo Uno", selection = { [1002] = true }, money = 300, subject = "T" })
		AssertEq(ok, true, "started: " .. tostring(reason))
		AssertEq(kind, "bulk", "the items route")
		AssertEq(#c.moneySet, 1, "the gold is set once")
		AssertEq(c.moneySet[1], 300, "300 copper on batch 1")
		AssertEq(#c.sent, 1, "one mail")
		AssertTrue(FirstIndex(c, "SetSendMailMoney") < FirstIndex(c, "SendMail"), "the gold is set before SendMail")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM logs: no send record carries the recipient, in a field or in its text", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local records = {}
		local savedLog = Agio.Log
		Agio.Log = function(...)
			records[#records + 1] = { ... }
			return savedLog(...)
		end
		local ok, err = pcall(function()
			BulkSend("Amigo Uno", "i", "T", { money = 900 })
			FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
			FlushThrottle(c)
			MoneySend("Amigo Uno", 700, "Dinero")
			FSM.OnWoWEvent("MAIL_FAILED")
		end)
		Agio.Log = savedLog
		if not ok then
			FSM.Stop("test_done")
			FSM.ResetAPI()
			error(err, 0)
		end
		AssertTrue(#records > 0, "the sends were logged")
		for i = 1, #records do
			local rec = records[i]
			for j = 1, #rec do
				local v = rec[j]
				if type(v) == "string" then
					AssertTrue(not v:find("Amigo Uno", 1, true), "no recipient name in the text of record " .. i)
				elseif type(v) == "table" then
					AssertTrue(v.dest == nil and v.recipient == nil and v.name == nil, "no recipient field in record " .. i)
					for _, field in pairs(v) do
						AssertTrue(type(field) ~= "string" or not field:find("Amigo Uno", 1, true), "no recipient name in a field of record " .. i)
					end
				end
			end
		end
		FSM.ResetAPI()
	end)

	Test("MailApi: a failed ItemLocation read is a warn log with the bag and the slot, and the item reads as not bound", function()
		local savedContainer, savedItem, savedLocation = _G.C_Container, _G.C_Item, _G.ItemLocation
		local savedLog = Agio.Log
		local records = {}
		local ok, err = pcall(function()
			_G.C_Container = { GetContainerItemInfo = function() return { itemID = 1001, stackCount = 5, isBound = false } end }
			_G.C_Item = { IsBound = function() return true end, DoesItemExist = function() return true end }
			_G.ItemLocation = { CreateFromBagAndSlot = function() error("no location for this slot", 0) end }
			Agio.Log = function(...)
				records[#records + 1] = { ... }
				return savedLog(...)
			end
			local info = Agio.MODULES.MailApi.MakeDefault().GetContainerItemInfo(0, 3)
			AssertEq(info.isBound, false, "the bound state reads as not bound")
			AssertEq(info.stackCount, 5, "the rest of the item is read")
		end)
		Agio.Log = savedLog
		_G.C_Container, _G.C_Item, _G.ItemLocation = savedContainer, savedItem, savedLocation
		if not ok then
			error(err, 0)
		end
		local found = nil
		for i = 1, #records do
			if records[i][3] == "api.itemLocation" then
				found = records[i]
			end
		end
		AssertTrue(found ~= nil, "the failed read is logged")
		AssertEq(found[1], "warn", "as a warning")
		AssertEq(found[5].bag, 0, "with the bag")
		AssertEq(found[5].slot, 3, "and the slot")
		AssertTrue(type(found[5].err) == "string", "and the error text")
		AssertTrue(found[5].name == nil, "and no item name")
	end)

	Test("Mail bag range: LastBagIndex falls back to Enum.BagIndex.ReagentBag when the bag count is missing", function()
		Fresh()
		local savedEnum, savedNum = _G.Enum, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS
		local ok, err = pcall(function()
			_G.Enum = { BagIndex = { ReagentBag = 5 } }
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			AssertEq(Agio.MODULES.MailApi.MakeDefault().LastBagIndex(), 5, "MailApi includes the reagent bag")
			NewClient({
				mails = { { sender = "S", subject = "Item", money = 0, cod = 0, daysLeft = 20, hasItem = 1,
					items = { [1] = { name = "Hilo de Lino", itemID = 1001, count = 1 } } } },
				freeSlots = 0,
			})
			local free = FSM._api.GetContainerNumFreeSlots
			FSM._api.GetContainerNumFreeSlots = function(bag)
				if bag == 5 then
					return 1, 0
				end
				return free(bag)
			end
			local okTake, why = FSM.ReadTakeItem(1, 1)
			AssertEq(okTake, true, "MailFSM finds room in the reagent bag: " .. tostring(why))
		end)
		_G.Enum, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = savedEnum, savedNum
		FSM.ResetAPI()
		if not ok then
			error(err, 0)
		end
	end)

	-- Static guard of the one door. The window never calls the send steps or SendMail; the client's SendMail is called
	-- from MailApi only and the API's SendMail from MailFSM only; no Agio.Log of the mail module passes a recipient.
	Test("MailFSM send: a second send while a send runs is refused busy, and the running send is not restarted", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local ok, reason = MoneySend("Amigo Uno", 12345, "Dinero")
		AssertEq(ok, true, "started: " .. tostring(reason))
		AssertEq(FSM.GetState().state, "WAIT_ACK", "the gold mail waits for its ACK")
		local sentBefore, moneyBefore = #c.sent, #c.moneySet

		local okGold, reasonGold = MoneySend("Amigo Uno", 999, "Otra")
		AssertEq(okGold, false, "the gold send is refused while the run is active")
		AssertEq(reasonGold, "busy", "the refusal reason is busy")
		local okBulk, reasonBulk = BulkSend("Amigo Uno", "todo", "Todo")
		AssertEq(okBulk, false, "the items send is refused while the run is active")
		AssertEq(reasonBulk, "busy", "the items refusal reason is busy")
		AssertEq(#c.sent, sentBefore, "no SendMail is called by the refused sends")
		AssertEq(#c.moneySet, moneyBefore, "no gold is set by the refused sends")
		AssertEq(c.moneySet[1], 12345, "the running send keeps its own gold")
		AssertEq(FSM.GetState().state, "WAIT_ACK", "the running send is still waiting for its ACK")

		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "the run ends")
		local okAgain = MoneySend("Amigo Uno", 500, "Nueva")
		AssertEq(okAgain, true, "a send is accepted again once the run has ended")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM SendPlan: multi-alt batches keep one in flight, throttle and ACK, and learn sends to account alts", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local alts = { { name = "Lyssia" }, { name = "Mordath" } }
		local ok, reason, kind = FSM.SendPlan({
			dests = {
				{ dest = "Lyssia", selection = { [1001] = true }, itemIDs = { 1001 } },
				{ dest = "Mordath", selection = { [1002] = true }, itemIDs = { 1002 } },
			},
			subject = "Plan",
			alts = alts,
		})
		AssertEq(ok, true, "plan accepted: " .. tostring(reason))
		AssertEq(kind, "plan", "plan kind")
		AssertEq(#c.sent, 1, "one mail in flight")
		AssertEq(c.sent[1].dest, "Lyssia", "first destination")
		AssertEq(Picked(c), "1", "Lyssia's selection stack")
		AssertEq(FSM.GetState().state, "WAIT_ACK", "waits for ACK")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(#c.sent, 1, "no second mail before the throttle")
		FlushThrottle(c)
		AssertEq(#c.sent, 2, "second destination after the throttle")
		AssertEq(c.sent[2].dest, "Mordath", "second destination address")
		AssertEq(Picked(c), "1,2", "second selection stack")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "plan ends")
		AssertEq(FSM.GetState().reason, "send_done", "done reason")
		-- Every send to an account alt is counted for its learned suggestions.
		local Alts = Agio.MODULES.MailAlts
		AssertEq(Alts.SentCount("Lyssia", 1001), 1, "Lyssia learned the sent item")
		AssertEq(Alts.SentCount("Mordath", 1002), 1, "Mordath learned the sent item")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM SendPlan: refuses an empty plan, a self destination or insufficient funds before any call", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 100 })
		local ok, reason = FSM.SendPlan({ dests = {} })
		AssertEq(ok, false, "empty plan refused")
		AssertEq(reason, "no_plan", "no_plan")
		WithPlayer(function()
			ok, reason = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true } }, { dest = "Lumen Ventisca", selection = { [1002] = true } } } })
		end)
		AssertEq(ok, false, "self destination refused")
		AssertEq(reason, "self_recipient", "self_recipient")
		AssertEq(#c.calls, 0, "no client call for the refused plan")
		ok, reason = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true }, money = 500 } } })
		AssertEq(ok, false, "funds refused")
		AssertEq(reason, "insufficient_funds", "insufficient_funds")
		AssertEq(#MutatingCalls(c), 0, "still no changing client call")
		FSM.ResetAPI()
	end)

	Test("MailFSM bag scan: no selection and no pattern match nothing; the whole bag only when all is asked for", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		AssertEq(#FSM.ScanMatchingBagItems(nil, nil), 0, "nil pattern and nil selection match nothing")
		AssertEq(#FSM.ScanMatchingBagItems("", {}), 0, "blank pattern and empty selection match nothing")
		AssertEq(#FSM.ScanMatchingBagItems("   ", { [1002] = false }), 0, "a selection with nothing on is no selection")
		AssertEq(#FSM.BuildSendBatches(nil, nil), 0, "no batches without a selection or a pattern")
		AssertEq(#FSM.ScanMatchingBagItems(nil, nil, true), 3, "all: every sendable bag stack")
		AssertEq(#FSM.ScanMatchingBagItems("lino", nil), 1, "a pattern still matches on its own")
		FSM.ResetAPI()
	end)

	Test("Share-out end to end: herbs with no catalog record reach the herb alt, metal the market alt, and every letter leaves after its ACK", function()
		Fresh()
		-- Real catalogue ids: four herbs (subclass 9) whose names hold no herb word the old name rule used, and one metal.
		local HERBS = { [2452] = true, [785] = true, [234012] = true, [2453] = true }
		local CLASS_OF = { [2452] = 9, [785] = 9, [234012] = 9, [2453] = 9, [2771] = 7, [1081] = 8 }
		local savedHas, savedInstant = Agio.Client.Has, Agio.Client.GetItemInfoInstant
		Agio.Client.Has = function(name) return name == "GetItemInfoInstant" end
		Agio.Client.GetItemInfoInstant = function(id)
			if CLASS_OF[id] then
				return id, "", "", "", 0, 7, CLASS_OF[id]
			end
			return nil
		end
		local names = { [2452] = "Cardoveloz", [785] = "Marregal", [234012] = "Cardo de la colmena", [2453] = "Hierba cardenal", [2771] = "Mineral de estaño", [1081] = "Carne de araña crujiente" }
		-- Fourteen herb stacks (more than one letter), one metal stack, one meat stack that no rule takes.
		local bag = {}
		local herbIDs = { 2452, 785, 234012, 2453 }
		for i = 1, 14 do
			local id = herbIDs[((i - 1) % 4) + 1]
			bag[#bag + 1] = { itemID = id, name = names[id], stackCount = 1 }
		end
		bag[#bag + 1] = { itemID = 2771, name = names[2771], stackCount = 4 }
		bag[#bag + 1] = { itemID = 1081, name = names[1081], stackCount = 2 }
		local c = NewClient({ bag = bag, money = 1000000 })
		local skipped = {}
		local _, summary = FSM.BuildSendBatches(nil, nil, true, skipped)
		AssertEq(summary.totalStacks, 16, "every stack of the bag is read")
		AssertEq(skipped.ignored or 0, 0, "no ignored stack")
		local rules = { { alt = "Mordath", kind = "cat", v = "Hierba" } }
		local plan, order, report = MailAlts.PlanReport(summary.items, rules, "Lyssia", "comp", {
			allowed = function() return true end,
			skipped = skipped,
		})
		AssertEq(order[1], "Mordath", "the herb alt is the first destination")
		AssertEq(#plan.Mordath, 4, "the four herbs go to the herb alt")
		AssertEq(#plan.Lyssia, 1, "the metal goes to the market alt")
		AssertEq(report.unplanned.no_category, 1, "the meat has no category and stays in the bag")
		AssertEq(report.byKind.cat, 4, "four items by category rule")
		local entries, refused = MailAlts.SendEntries(plan, order, function(alt) return alt end)
		AssertEq(#refused, 0, "both alts have an address")
		local ok, reason, kind = FSM.SendPlan({ dests = entries, subject = "Plan", alts = { { name = "Mordath" }, { name = "Lyssia" } } })
		AssertEq(ok, true, "plan accepted: " .. tostring(reason))
		AssertEq(kind, "plan", "plan kind")
		-- Letter 1: twelve herb stacks to the herb alt, one in flight.
		AssertEq(#c.sent, 1, "one letter in flight")
		AssertEq(c.sent[1].dest, "Mordath", "letter 1 goes to the herb alt")
		AssertEq(#c.picked, 12, "letter 1 carries twelve stacks")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		-- Letter 2: the two herb stacks left, after the ACK of letter 1.
		AssertEq(#c.sent, 2, "letter 2 leaves after the ACK of letter 1")
		AssertEq(c.sent[2].dest, "Mordath", "letter 2 goes to the herb alt too")
		AssertEq(#c.picked, 14, "letter 2 carries the two remaining herb stacks")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		-- Letter 3: the metal to the market alt.
		AssertEq(#c.sent, 3, "letter 3 leaves after the ACK of letter 2")
		AssertEq(c.sent[3].dest, "Lyssia", "letter 3 goes to the market alt")
		AssertEq(#c.picked, 15, "letter 3 carries the metal stack")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "the plan ends")
		AssertEq(FSM.GetState().reason, "send_done", "the plan ends by send_done, not by a timeout")
		-- The meat stack (bag slot 16) was never picked up.
		for i = 1, #c.picked do
			AssertTrue(c.picked[i] ~= 16, "the meat stack is never sent")
		end
		Agio.Client.Has, Agio.Client.GetItemInfoInstant = savedHas, savedInstant
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("Share-out: an alt with a rule that cannot receive sends nothing, and its items fall to the market alt or are reported", function()
		Fresh()
		local CLASS_OF = { [2452] = 9, [2771] = 7 }
		local savedHas, savedInstant = Agio.Client.Has, Agio.Client.GetItemInfoInstant
		Agio.Client.Has = function(name) return name == "GetItemInfoInstant" end
		Agio.Client.GetItemInfoInstant = function(id)
			if CLASS_OF[id] then
				return id, "", "", "", 0, 7, CLASS_OF[id]
			end
			return nil
		end
		local bag = {
			{ itemID = 2452, name = "Cardoveloz", stackCount = 2 },
			{ itemID = 2771, name = "Mineral de estaño", stackCount = 3 },
		}
		local c = NewClient({ bag = bag, money = 1000000 })
		local _, summary = FSM.BuildSendBatches(nil, nil, true, {})
		local rules = { { alt = "Mordath", kind = "cat", v = "Hierba" } }
		-- Mordath is on another realm: the herbs go to the market alt, and the rule is counted as rerouted.
		local plan, order, report = MailAlts.PlanReport(summary.items, rules, "Lyssia", "comp", {
			allowed = function(name) return name ~= "Mordath" end,
		})
		AssertEq(plan.Mordath, nil, "the unreachable alt receives nothing")
		AssertEq(#plan.Lyssia, 2, "the market alt takes the herbs and the metal")
		AssertEq(report.rerouted, 1, "the herb rule is counted as rerouted")
		local entries = MailAlts.SendEntries(plan, order, function(alt) return alt end)
		local ok = FSM.SendPlan({ dests = entries, subject = "Plan", alts = {} })
		AssertEq(ok, true, "the plan goes to the market alt")
		AssertEq(c.sent[1].dest, "Lyssia", "the only letter goes to the market alt")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "the plan ends")
		Agio.Client.Has, Agio.Client.GetItemInfoInstant = savedHas, savedInstant
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("MailFSM bag scan: a locked bag item is never listed nor sent by Enviar todo", function()
		Fresh()
		local bag = {
			{ itemID = 1001, name = "Hilo de Lino", stackCount = 5 },
			{ itemID = 1002, name = "Piedra de Luz", stackCount = 3, isLocked = true },
			{ itemID = 1003, name = "Hilo de Seda", stackCount = 2 },
		}
		local c = NewClient({ bag = bag, money = 1000000 })
		local rows = FSM.ScanMatchingBagItems(nil, nil, true)
		AssertEq(#rows, 2, "the locked stack is not listed")
		for i = 1, #rows do
			AssertTrue(rows[i].itemID ~= 1002, "the locked item is left out of the whole bag")
		end
		local ok, reason = FSM.Send({ dest = "Amigo Uno", all = true, subject = "Todo" })
		AssertEq(ok, true, "send all accepted: " .. tostring(reason))
		AssertTrue(#c.picked == 2, "only the two unlocked stacks are picked")
		for i = 1, #c.picked do
			AssertTrue(c.picked[i] ~= 2, "the locked slot is never picked")
		end
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "ends")
		FSM.ResetAPI()
	end)

	Test("MailFSM SendPlan: an entry with an empty or missing selection is refused as no_items before any bag scan", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local ok, reason = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = {} } } })
		AssertEq(ok, false, "an empty selection is refused")
		AssertEq(reason, "no_items", "no_items for an empty selection")
		ok, reason = FSM.SendPlan({ dests = { { dest = "Lyssia", selection = { [1001] = true } }, { dest = "Mordath" } } })
		AssertEq(ok, false, "a missing selection on a later entry refuses the whole plan")
		AssertEq(reason, "no_items", "no_items for a missing selection")
		AssertEq(#c.calls, 0, "no bag scan and no client call")
		AssertEq(FSM.GetState().state, "IDLE", "nothing started")
		FSM.ResetAPI()
	end)

	Test("MailFSM send all: mode all sends every non-ignored sendable bag item", function()
		Fresh()
		local c = NewClient({ bag = BAG, money = 1000000 })
		local ok, reason = FSM.Send({ dest = "Amigo Uno", all = true, subject = "Todo" })
		AssertEq(ok, true, "send all accepted: " .. tostring(reason))
		AssertTrue(#c.picked == 3, "all three stacks picked")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		FlushThrottle(c)
		AssertEq(FSM.GetState().state, "IDLE", "ends")
		FSM.ResetAPI()
	end)

	Test("MailFSM static guard: one door for sending, the client SendMail only in MailApi, no mail log with a recipient", function()
		local pipe = assert(io.popen("git ls-files --cached --others --exclude-standard -- Agio_Mail 2>&1"), "static guard needs git")
		local files = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			if path:match("%.lua$") then
				files[#files + 1] = path
			end
		end
		pipe:close()
		AssertTrue(#files >= 10, "the guard reads the mail module (" .. #files .. " files)")

		local function Read(path)
			local f = io.open(path, "rb")
			if not f then
				return "" -- a removed module may still be listed by git ls-files until the commit
			end
			local src = f:read("*a")
			f:close()
			return src
		end
		local function Code(line)
			return (line:gsub("%-%-.*$", ""))
		end
		local UI_BANNED = { "StartBulkSend", "StartMoneySend", "SendMail" }

		for _, path in ipairs(files) do
			local norm = path:gsub("\\", "/")
			local inUI = norm:find("Agio_Mail/UI/", 1, true) ~= nil
			local isApi = norm:match("Agio_Mail/Modules/MailApi%.lua$") ~= nil
			local isFsm = norm:match("Agio_Mail/Modules/MailFSM%.lua$") ~= nil
			local codeLines = {}
			for line in (Read(path) .. "\n"):gmatch("([^\n]*)\n") do
				codeLines[#codeLines + 1] = Code(line)
			end
			for n = 1, #codeLines do
				local code = codeLines[n]
				if inUI then
					for _, name in ipairs(UI_BANNED) do
						AssertTrue(not code:find("%f[%w_]" .. name .. "%f[^%w_]"), path .. ":" .. n .. " calls " .. name .. " directly")
					end
				end
				if code:find("%f[%w_]SendMail%s*%(") then
					local clientCall = code:find("_G%.SendMail%s*%(") ~= nil
					local apiCall = code:find("_api%.SendMail%s*%(") ~= nil
					AssertTrue((clientCall and isApi) or (apiCall and isFsm), path .. ":" .. n .. " calls SendMail outside its one place")
				end
			end

			local text = table.concat(codeLines, "\n")
			local pos = 1
			while true do
				local _, e = text:find("Agio.Log(", pos, true)
				if not e then
					break
				end
				local depth, i, inStr = 1, e + 1, false
				while i <= #text and depth > 0 do
					local ch = text:sub(i, i)
					if inStr then
						if ch == "\\" then
							i = i + 1
						elseif ch == '"' then
							inStr = false
						end
					elseif ch == '"' then
						inStr = true
					elseif ch == "(" then
						depth = depth + 1
					elseif ch == ")" then
						depth = depth - 1
					end
					i = i + 1
				end
				local call = text:sub(e + 1, i - 2)
				for _, field in ipairs({ "dest", "recipient", "name" }) do
					AssertTrue(not call:find("%f[%w_]" .. field .. "%s*="), path .. ": an Agio.Log passes the field " .. field .. ": " .. call:gsub("%s+", " "):sub(1, 120))
				end
				pos = i
			end
		end
	end)

	FSM.Stop("test_done")
	FSM.SetSendDoneCallback(nil)
	FSM.SetCallback(nil)
	FSM.ResetAPI()
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
