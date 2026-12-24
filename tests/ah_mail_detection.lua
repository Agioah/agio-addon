-- Offline tests for the Auction House mail recognition with the client's own texts only. WoW Forever (build
-- 1.60.1.71139) has no AUCTION_HOUSE global, so the five auction subjects decide every mail, the sender is an optional
-- extra signal, and the invoice type of the client is the structured signal for sold, won and pending-sale mails.
-- Loaded by tests/run.lua after the mail module.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Accounting = Agio.Accounting
	local FSM = Agio.MODULES.MailFSM
	local Strings = Agio.Strings

	local DAY = 86400
	local T0 = 1795400000

	-- The client of WoW Forever has no AUCTION_HOUSE global: every test below runs in that condition.
	AssertEq(_G.AUCTION_HOUSE, nil, "the client has no AUCTION_HOUSE global")

	-- Runs fn with the mailbox stubbed: mails[i] is the inbox mail i (sender, subject, money, hasItem, invoice).
	-- The client functions read by the mail module and by accounting are restored when fn returns or fails.
	local function WithMailbox(mails, fn)
		local prevFsm = FSM._api
		local prev = {
			num = _G.GetInboxNumItems,
			header = _G.GetInboxHeaderInfo,
			invoice = _G.GetInboxInvoiceInfo,
			link = _G.GetInboxItemLink,
			item = _G.GetInboxItem,
		}
		_G.GetInboxNumItems = function() return #mails, #mails end
		_G.GetInboxHeaderInfo = function(i)
			local m = mails[i]
			if not m then return nil end
			return nil, nil, m.sender, m.subject, m.money or 0, 0, m.daysLeft or 29.5, m.hasItem or 0, nil, nil, m.textCreated
		end
		_G.GetInboxInvoiceInfo = function(i)
			local m = mails[i]
			if not m or not m.invoice then return nil end
			return m.invoice, m.itemName, "Comprador", m.bid or 0, 0, m.deposit or 0, m.consignment or 0, nil, nil, nil, 1
		end
		_G.GetInboxItemLink = function(i)
			local m = mails[i]
			return m and m.link or nil
		end
		_G.GetInboxItem = function(i)
			local m = mails[i]
			if not m or not m.link then return nil end
			return m.itemName or "Item", 1, nil, m.count or 1
		end
		FSM._api = {
			GetInboxNumItems = function() return #mails, #mails end,
			GetInboxHeaderInfo = function(i)
				local m = mails[i]
				if not m then return nil end
				return nil, nil, m.sender, m.subject, m.money or 0, 0, m.daysLeft or 29.5, m.hasItem or 0
			end,
			GetInboxInvoiceInfo = _G.GetInboxInvoiceInfo,
			GetInboxText = function() return nil end,
			GetInboxItem = function() return nil end,
			GetInboxItemLink = function() return nil end,
		}
		local ok, err = pcall(fn)
		_G.GetInboxNumItems = prev.num
		_G.GetInboxHeaderInfo = prev.header
		_G.GetInboxInvoiceInfo = prev.invoice
		_G.GetInboxItemLink = prev.link
		_G.GetInboxItem = prev.item
		FSM._api = prevFsm
		if not ok then
			error(err, 0)
		end
	end

	-- The mail module's view of the mail in slot 1 (isAh, isSale).
	local function ReadFirst(mail)
		local read
		WithMailbox({ mail }, function()
			read = FSM.ReadMail(1)
		end)
		AssertTrue(read ~= nil, "the mail is readable")
		return read
	end

	-- Auction subjects, one per mail kind, built from the client's own texts.
	local SUBJECT_GLOBALS = {
		"AUCTION_EXPIRED_MAIL_SUBJECT",
		"AUCTION_SOLD_MAIL_SUBJECT",
		"AUCTION_OUTBID_MAIL_SUBJECT",
		"AUCTION_REMOVED_MAIL_SUBJECT",
		"AUCTION_WON_MAIL_SUBJECT",
	}

	Test("AH mail (no AUCTION_HOUSE): each of the five subject lines is an auction mail, whatever the sender", function()
		for _, globalName in ipairs(SUBJECT_GLOBALS) do
			local subject = string.format(_G[globalName], "Lino")
			AssertTrue(Agio.AuctionMail.IsSubject(subject), globalName .. " is recognised by its subject")
			AssertTrue(ReadFirst({ sender = "Jugador", subject = subject, money = 0 }).isAh, globalName .. ": isAh with a player sender")
			AssertTrue(ReadFirst({ sender = "Casa de Subastas", subject = subject, money = 0 }).isAh, globalName .. ": isAh with an AH-like sender")
		end
	end)

	Test("AH mail (no AUCTION_HOUSE): the sender name alone does not make a mail an auction mail", function()
		AssertEq(Agio.AuctionMail.IsSender("Casa de Subastas"), false, "no sender global, so no sender match")
		AssertEq(ReadFirst({ sender = "Casa de Subastas", subject = "Hola", money = 0 }).isAh, false, "AH-like sender, unrelated subject")
	end)

	Test("AH mail (no AUCTION_HOUSE): an unrelated player mail is not an auction mail and its gold is plain mail gold", function()
		AssertEq(Agio.AuctionMail.IsSubject("Hola, ¿qué tal?"), false, "unrelated subject")
		local mail = { sender = "Jugador", subject = "Hola, ¿qué tal?", money = 25000, textCreated = T0 - 10 }
		AssertEq(ReadFirst(mail).isAh, false, "mail module: not an auction mail")
		local cap
		WithMailbox({ mail }, function()
			cap = Accounting.CaptureInboxTake(1, T0)
		end)
		AssertTrue(cap ~= nil and cap.kind == "mail_gold", "accounting: plain gold stays mail_gold")
	end)

	Test("AH mail (no AUCTION_HOUSE): accounting records each subject kind as before (sender optional)", function()
		local cases = {
			{ subject = "AUCTION_SOLD_MAIL_SUBJECT", money = 95000, kind = "sale" },
			{ subject = "AUCTION_OUTBID_MAIL_SUBJECT", money = 40000, kind = "ah_refund" },
			{ subject = "AUCTION_REMOVED_MAIL_SUBJECT", money = 30000, kind = "ah_refund" },
			{ subject = "AUCTION_WON_MAIL_SUBJECT", money = 20000, kind = "ah_refund" },
		}
		for i, case in ipairs(cases) do
			local mail = {
				sender = "Jugador",
				subject = string.format(_G[case.subject], "Lino"),
				money = case.money,
				textCreated = T0 + i,
			}
			-- Each case is the only mail of its own mailbox (slot 1), captured well apart in time.
			local cap
			WithMailbox({ mail }, function()
				cap = Accounting.CaptureInboxTake(1, T0 + 100 * i)
			end)
			AssertTrue(cap ~= nil, case.subject .. " is captured")
			AssertEq(cap.kind, case.kind, case.subject .. " kind")
		end
	end)

	Test("AH mail (no AUCTION_HOUSE): an expired auction mail is recorded from its subject", function()
		local mail = {
			sender = "Jugador",
			subject = string.format(_G.AUCTION_EXPIRED_MAIL_SUBJECT, "Black Lotus"),
			money = 0,
			daysLeft = 29.5,
			link = "item:13468",
			count = 1,
			itemName = "Black Lotus",
			textCreated = T0 - 30 * DAY,
		}
		local rec
		WithMailbox({ mail }, function()
			rec = Accounting.CaptureInboxTake(1, T0)
		end)
		AssertTrue(rec ~= nil and rec.kind == "expired", "an expired mail from a player sender is recorded as expired")
	end)

	Test("AH mail: an invoice-typed mail is an auction mail even with an unrelated subject", function()
		local buyer = { sender = "Jugador", subject = "Hola", money = 20000, invoice = "buyer", itemName = "Ore", textCreated = T0 + 50 }
		AssertEq(ReadFirst(buyer).isAh, true, "buyer invoice: isAh")
		AssertEq(ReadFirst(buyer).isSale, false, "buyer invoice: not a sale")

		local sold = { sender = "Jugador", subject = "Hola", money = 0, invoice = "seller", itemName = "Ore", bid = 100, textCreated = T0 + 51 }
		local readSold = ReadFirst(sold)
		AssertEq(readSold.isAh, true, "seller invoice: isAh")
		AssertEq(readSold.isSale, true, "seller invoice: a sale")

		local pending = { sender = "Jugador", subject = "Hola", money = 0, invoice = "seller_temp_invoice", itemName = "Ore", textCreated = T0 + 52 }
		local readPending = ReadFirst(pending)
		AssertEq(readPending.isAh, true, "pending-sale invoice: isAh")
		AssertEq(readPending.isSale, false, "pending-sale invoice: not a sale yet")

		local plain = { sender = "Jugador", subject = "Hola", money = 0, textCreated = T0 + 53 }
		AssertEq(ReadFirst(plain).isAh, false, "no invoice and an unrelated subject: not an auction mail")
	end)

	Test("AH mail (no AUCTION_HOUSE): the missing global is not an error and its sender check is simply false", function()
		AssertEq(Strings.ClientText("AUCTION_HOUSE"), nil, "the client text is missing")
		AssertEq(Agio.AuctionMail.IsSender(nil), false, "a nil sender")
		AssertEq(Agio.AuctionMail.IsSender(""), false, "an empty sender")
	end)
end
