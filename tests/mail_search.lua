-- Offline tests for the Mail search rules (Agio.ItemMatch in Agio_Mail): the search is plain words matched as
-- substrings (case and accents folded, ";" separates alternatives), an attachment matches by its client name, its link
-- name or the core catalog, and the Buzón search is a view filter: Open All and the reader's take always take the
-- whole eligible mail (gold and every attachment), never only the matching attachments.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_search.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	assert(FSM and Agio.ItemMatch and Agio.Strings, "mail_search: MailFSM, ItemMatch and Agio.Strings must be loaded first")

	local function Fresh()
		FSM.OnWoWEvent("MAIL_CLOSED")
		FSM.Stop("test_reset")
		FSM.SetCallback(nil)
		FSM.SetOpenAllNoticeCallback(nil)
		FSM.SetBagsFullCallback(nil)
		FSM.SetDatabaseErrorCallback(nil)
		if Agio.MODULES.MailHistory then
			Agio.MODULES.MailHistory.ResetForTests()
		end
	end

	local function Item(name, itemID, count)
		return { name = name, itemID = itemID or 1, count = count or 1 }
	end

	local function Mail(sender, subject, money, items, cod)
		return { sender = sender, subject = subject, money = money or 0, cod = cod or 0, daysLeft = 20, items = items or {} }
	end

	local function Record(c, kind, index, slot)
		local call = { kind = kind, index = index, slot = slot }
		c.calls[#c.calls + 1] = call
		c.pending = call
	end

	local function NewClient(mails)
		local c = { mails = mails, calls = {}, timers = {}, pending = nil, now = 0, checks = 0, removeWhenEmpty = true, numItems = nil }
		FSM._api = {
			GetInboxNumItems = function()
				return #c.mails, c.numItems or #c.mails
			end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money, m.cod, m.daysLeft, #m.items
			end,
			GetInboxInvoiceInfo = function() return nil end,
			GetInboxText = function() return nil end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				local it = m and m.items[slot]
				if not it then
					return nil
				end
				return it.name, it.itemID, "icon", it.count
			end,
			GetInboxItemLink = function(i, slot)
				local m = c.mails[i]
				local it = m and m.items[slot]
				return it and it.link or nil
			end,
			TakeInboxMoney = function(i) Record(c, "money", i) end,
			AutoLootMailItem = function(i) Record(c, "auto", i) end,
			TakeInboxItem = function(i, slot) Record(c, "item", i, slot) end,
			DeleteInboxItem = function() end,
			CheckInbox = function()
				c.checks = c.checks + 1
				c.timers[#c.timers + 1] = { delay = 0, fn = function() FSM.OnWoWEvent("MAIL_INBOX_UPDATE") end }
			end,
			GetContainerNumFreeSlots = function(bag) return (bag == 0) and 5 or 0, 0 end,
			GetContainerNumSlots = function() return 0 end,
			GetContainerItemInfo = function() return nil end,
			GetItemInfo = function() return nil end,
			After = function(delay, fn) c.timers[#c.timers + 1] = { delay = delay, fn = fn } end,
			GetTime = function() return c.now end,
		}
		return c
	end

	local function Deliver(c)
		local p = c.pending
		c.pending = nil
		local m = p and c.mails[p.index]
		if m then
			if p.kind == "money" then
				m.money = 0
			elseif p.kind == "item" then
				table.remove(m.items, p.slot)
			elseif p.kind == "auto" then
				m.items = {}
				m.money = 0
			end
			if c.removeWhenEmpty and m.money == 0 and #m.items == 0 then
				table.remove(c.mails, p.index)
			end
		end
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	end

	local function Drive(c)
		for _ = 1, 500 do
			if c.pending then
				Deliver(c)
			elseif #c.timers > 0 then
				local t = table.remove(c.timers, 1)
				c.now = c.now + (t.delay or 0)
				t.fn()
			else
				return
			end
		end
		error("mail_search: the pass does not settle")
	end

	Test("inbox search: plain words match anywhere; an attachment matches by client name, link name or catalog; unnamed never", function()
		Fresh()
		NewClient({
			Mail("Bank", "A", 0, { Item("Frostweave Cloth"), Item("Silk Thread") }),
			Mail("Bank", "B", 0, { Item("Silk Thread") }),
			Mail("Bank", "C", 0, { { name = "", itemID = 2, count = 1, link = "|cffffffff|Hitem:2|h[Linen Cloth]|h|r" } }),
			Mail("Bank", "D", 0, { { name = "", itemID = nil, count = 1 } }),
		})
		local s = FSM.GetSummary("cloth")
		AssertEq(s.items[1].searchMatch, true, "a word inside the name matches anywhere")
		AssertEq(s.items[2].searchMatch, false, "a mail without the word does not match")
		AssertEq(s.items[3].searchMatch, true, "the name comes from the link when the client gives none")
		AssertEq(s.items[4].searchMatch, false, "an attachment with no name never matches")
		AssertEq(FSM.GetSummary("%").items[4].searchMatch, false, "% is an ordinary character, never a wildcard")
		AssertEq(FSM.GetSummary("CLOTH").items[1].searchMatch, true, "the case folds")
		AssertEq(FSM.GetSummary(nil).items[1].searchMatch, nil, "no search: no search mark")
		AssertEq(FSM.GetSummary("   ").items[1].searchMatch, nil, "a blank box is no search")
		AssertEq(FSM.GetSummary("silk; cloth").items[1].searchMatch, true, "';' separates alternatives")
		FSM.ResetAPI()
	end)

	Test("inbox search: accents fold both ways and a COD mail is never a match for a take", function()
		Fresh()
		NewClient({
			Mail("Bank", "A", 0, { Item("Piedra de Luz") }),
			Mail("Bank", "B", 0, { Item("Hierba Ñame") }),
			Mail("Bank", "COD", 0, { Item("Piedra de Luz") }, 50),
		})
		AssertEq(FSM.GetSummary("piedra").items[1].searchMatch, true, "a part of the name matches with no wildcard")
		AssertEq(FSM.GetSummary("piedra de luz").items[1].searchMatch, true, "a phrase matches as a substring")
		AssertEq(FSM.GetSummary("name").items[2].searchMatch, true, "ñ matches n")
		AssertTrue(FSM.GetSummary("piedra").items[3].searchMatch ~= true, "the COD mail is not marked")
		AssertEq(FSM.MailMatchesSearch(3, "piedra"), false, "a COD mail is never a match for a take")
		FSM.ResetAPI()
	end)

	Test("inbox search: Todo with a search still takes the whole mail (gold and every item), never only matches", function()
		Fresh()
		local c = NewClient({
			Mail("Bank", "Gold and silk", 100, { Item("Silk Thread"), Item("Frostweave Cloth") }),
			Mail("Bank", "Other", 50, { Item("Silk Thread") }),
		})
		FSM.StartOpenAll("all", "cloth")
		Drive(c)
		AssertEq(#c.calls, 2, "one call for each mail (highest index first)")
		AssertEq(c.calls[1].kind, "auto", "AutoLootMailItem takes the whole mail")
		AssertEq(c.calls[1].index, 2, "the highest mail goes first")
		AssertEq(c.calls[2].kind, "auto", "the other mail is taken too, even without a match")
		AssertEq(#c.mails, 0, "every eligible mail was emptied")
		AssertEq(FSM.GetState().goldCollected, 150, "all gold was collected")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		FSM.ResetAPI()
	end)

	Test("inbox search: Oro ignores the search and takes the gold", function()
		Fresh()
		local c = NewClient({
			Mail("Bank", "Gold and cloth", 100, { Item("Frostweave Cloth") }),
			Mail("Bank", "Other", 0, { Item("Silk Thread") }),
		})
		FSM.StartOpenAll("gold", "cloth")
		Drive(c)
		AssertEq(c.calls[1].kind, "money", "the gold mode takes the gold of the mail")
		AssertEq(FSM.GetState().goldCollected, 100, "the gold is counted")
		FSM.ResetAPI()
	end)

	Test("inbox search: a reader take all with a search argument still takes the gold and every attachment", function()
		Fresh()
		local c = NewClient({
			Mail("Bank", "Gold and silk", 100, { Item("Silk Thread"), Item("Frostweave Cloth") }),
		})
		local key = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(1, key, "cloth")
		AssertEq(ok, true, "the take is accepted")
		AssertEq(why, "started", "it starts at once")
		AssertEq(#c.calls, 1, "one call")
		AssertEq(c.calls[1].kind, "auto", "AutoLootMailItem takes the whole mail")
		Deliver(c)
		AssertEq(#c.mails, 0, "the whole mail was taken")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		FSM.ResetAPI()
	end)

	Test("Open All: mails left on the server end the pass with one more_left notice and no automatic refresh", function()
		Fresh()
		local c = NewClient({
			Mail("Bank", "Empty", 0, {}),
			Mail("Bank", "Empty 2", 0, {}),
		})
		c.numItems = 76
		local notes = {}
		FSM.SetOpenAllNoticeCallback(function(info) notes[#notes + 1] = info end)
		FSM.StartOpenAll("all")
		Drive(c)
		AssertEq(c.checks, 0, "the pass never refreshes the inbox: the player presses Refrescar")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().reason, "done", "the pass ends normally")
		AssertEq(#notes, 1, "one notice")
		AssertEq(notes[1].reason, "more_left", "the notice says mails are left")
		FSM.SetOpenAllNoticeCallback(nil)
		FSM.ResetAPI()
	end)

	Test("inbox search: the new texts exist in Spanish and English, and the Spanish is neutral (no voseo)", function()
		local keys = { "mail_search_count", "mail_search_count_one", "mail_search_empty",
			"mail_toast_more_left_one", "mail_toast_more_left_many",
			"mail_refresh_tip", "mail_refresh_more_one", "mail_refresh_more_many", "mail_refresh_cooldown", "mail_refresh_wait",
			"mail_history_tab", "mail_history_note", "mail_history_empty", "mail_history_search_empty" }
		local shared = { "search_placeholder", "search_tip" }
		local savedGetLocale = _G.GetLocale
		for _, locale in ipairs({ "esES", "enUS" }) do
			_G.GetLocale = function() return locale end
			for _, key in ipairs(keys) do
				local text = Agio.Strings.T("mail", key, 2)
				AssertTrue(text ~= key, key .. " has text in " .. locale)
			end
			for _, key in ipairs(shared) do
				local text = Agio.Strings.T("theme", key)
				AssertTrue(text ~= key, "theme " .. key .. " has text in " .. locale)
			end
		end
		_G.GetLocale = function() return "esES" end
		AssertEq(Agio.Strings.T("mail", "mail_search_count", 2), "2 correos con coincidencias", "the Spanish counter")
		AssertEq(Agio.Strings.T("theme", "search_placeholder"), "Buscar (separa con ;)", "the Spanish search placeholder")
		AssertEq(Agio.Strings.T("theme", "search_tip"), "Busca por parte del nombre. Separa varias búsquedas con ;", "the Spanish search tooltip")
		_G.GetLocale = savedGetLocale
	end)

	Test("inbox search: ReadAttachments and MatchingSlot cut off early using numeric hasItem and first match", function()
		Fresh()
		local c = NewClient({
			Mail("Bank", "One", 0, { Item("Frostweave Cloth") }),
			Mail("Bank", "Four", 0, { Item("Frostweave Cloth"), Item("Silk Thread"), Item("Linen Cloth"), Item("Wool Cloth") }),
		})
		local getItemCalls, getLinkCalls = 0, 0
		local baseItem, baseLink = FSM._api.GetInboxItem, FSM._api.GetInboxItemLink
		FSM._api.GetInboxItem = function(i, slot)
			getItemCalls = getItemCalls + 1
			return baseItem(i, slot)
		end
		FSM._api.GetInboxItemLink = function(i, slot)
			getLinkCalls = getLinkCalls + 1
			return baseLink(i, slot)
		end
		local m1 = FSM.ReadMail(1)
		AssertEq(#m1.attachments, 1, "one attachment read")
		AssertEq(getItemCalls, 1, "ReadAttachments stops after 1 slot when hasItem == 1")
		getItemCalls, getLinkCalls = 0, 0
		AssertEq(FSM.MailMatchesSearch(2, "cloth"), true, "slot 1 matches in a 4-item mail")
		AssertEq(getItemCalls, 1, "MatchingSlot stops at the first match")
		AssertEq(getLinkCalls, 0, "MatchingSlot skips the link when the item name is present")
		getItemCalls = 0
		AssertEq(FSM.MailMatchesSearch(1, "missing"), false, "non-matching mail with hasItem == 1")
		AssertEq(getItemCalls, 1, "MatchingSlot stops once hasItem attachments are checked")
		FSM._api.GetInboxHeaderInfo = function(i)
			local m = c.mails[i]
			if not m then return nil end
			return nil, nil, m.sender, m.subject, m.money, m.cod, m.daysLeft, true
		end
		getItemCalls = 0
		FSM.ReadMail(2)
		AssertEq(getItemCalls, 16, "boolean hasItem checks all 16 slots")
		FSM.ResetAPI()
	end)

end
