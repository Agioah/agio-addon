-- Offline tests of the check of a silent search (Agio_AH OfferCheck): a search that is really sent and gets no answer for 1 s is
-- checked with one price query of the item; the check's browse answer decides (found: the item is searched once more;
-- empty and complete: nobody sells it; none in 4 s: nothing is recorded). A refused query is tried again while it may, a
-- selection change, a hidden view or a closed Auction House cancels it, and every wait ends in an outcome (#234). The clock, the
-- timers and the client are faked. Also the view's wiring (source checks, like the other guards). Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local OfferCheck = Agio.MODULES.OfferCheck
	local Refusal = Agio.Enums.PurchaseRefusal

	local realLog = Agio.Log

	-- A fake check: the deps of OfferCheck.New over a clock and a timer list. h.sends lists the keys of every price query,
	-- h.nobody / h.found / h.silent the outcomes. h.sendResult(itemKey) -> ok, refusal (nil: every query is sent).
	local function Harness()
		local h = { clock = 100, timers = {}, sends = {}, nobody = {}, found = {}, silent = {}, active = true }
		h.ledger = { sent = 0, answered = 0, clean = true }
		h.deps = {
			now = function() return h.clock end,
			after = function(sec, fn) h.timers[#h.timers + 1] = { at = h.clock + sec, fn = fn } end,
			keyOf = function(itemKey) return itemKey.key end,
			send = function(itemKey)
				h.sends[#h.sends + 1] = itemKey.key
				local ok, refusal = true, nil
				if h.sendResult then
					ok, refusal = h.sendResult(itemKey)
				end
				if ok ~= false then
					h.Sent()
				end
				return ok, refusal
			end,
			browse = function()
				return { sent = h.ledger.sent, answered = h.ledger.answered, clean = h.ledger.clean }
			end,
			active = function() return h.active end,
			onNobody = function(itemKey) h.nobody[#h.nobody + 1] = itemKey.key end,
			onFound = function(itemKey) h.found[#h.found + 1] = itemKey.key end,
			onSilent = function(itemKey) h.silent[#h.silent + 1] = itemKey.key end,
		}
		h.check = OfferCheck.New(h.deps)
		-- A browse query went out (the check's, or a player's search): counted as Query.SearchItemKeys and Query.Browse count it.
		function h.Sent()
			h.ledger.clean = h.ledger.answered >= h.ledger.sent
			h.ledger.sent = h.ledger.sent + 1
		end
		-- A browse answer arrives: counted once, as the query service's listener counts it, then offered to the check.
		function h.Reply(items, complete)
			h.ledger.answered = h.ledger.answered + 1
			return h.check.Answer(items, complete)
		end
		-- Moves the clock by sec. Each timer that is due runs at its own time, in order (a retry scheduled inside the span runs
		-- at its time too), and the clock ends at the target.
		function h.Advance(sec)
			local target = h.clock + sec
			while true do
				local idx, nextAt = nil, nil
				for i, t in ipairs(h.timers) do
					if t.at <= target and (nextAt == nil or t.at < nextAt) then
						idx, nextAt = i, t.at
					end
				end
				if not idx then break end
				local t = table.remove(h.timers, idx)
				h.clock = math.max(h.clock, t.at)
				t.fn()
			end
			h.clock = target
		end
		return h
	end

	local function Item(n)
		return { key = "i:" .. n, itemID = n }
	end

	-- The browse items of an answer that names the given item numbers.
	local function Named(...)
		local out = {}
		for _, n in ipairs({ ... }) do
			out[#out + 1] = { key = "i:" .. n, minPrice = 100 }
		end
		return out
	end

	local function WithLogs(fn)
		Agio.Log = function() end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		AssertTrue(ok, tostring(err))
	end

	Test("OfferCheck: a silent search is checked after 1 s, with one price query of that item; an empty complete answer means nobody sells it", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC - 0.1)
			AssertEq(#h.sends, 0, "nothing is asked before 1 s")
			h.Advance(0.1)
			AssertEq(#h.sends, 1, "the check goes out at 1 s")
			AssertEq(h.sends[1], "i:1", "one price query, of the searched item")
			AssertEq(h.check.IsChecking(), true, "the check is in flight")
			AssertEq(h.Reply({}, true), true, "an empty complete answer is the check's answer")
			AssertEq(#h.nobody, 1, "the view is told nobody sells it, once")
			AssertEq(h.nobody[1], "i:1", "for the item of the check")
			AssertEq(#h.found + #h.silent, 0, "no other outcome")
			AssertEq(h.check.IsChecking(), false, "the check is over")
		end)
	end)

	Test("OfferCheck: an answer that names the item means it has offers: the item is searched once more, and that search is not checked again", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(h.Reply(Named(1), true), true, "the answer naming the item is taken")
			AssertEq(h.found[1], "i:1", "the item is searched once more (the view's search)")
			AssertEq(#h.nobody + #h.silent, 0, "no other outcome")
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.TIMEOUT_SEC - 0.1)
			AssertEq(#h.silent, 0, "the last search still waits")
			h.Advance(20)
			AssertEq(#h.sends, 1, "the last search sends no price query")
			AssertEq(#h.silent, 1, "and its wait ends as silent, once (#234)")
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 2, "a later search of the player (R) is checked again")
		end)
	end)

	Test("OfferCheck: no answer within 4 s of the check: nothing is recorded, the view is told the house did not answer", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			h.Advance(OfferCheck.TIMEOUT_SEC - 0.1)
			AssertEq(#h.silent, 0, "still waiting just before 4 s of the check")
			h.Advance(0.1)
			AssertEq(#h.silent, 1, "silent at 4 s of the check")
			AssertEq(#h.nobody, 0, "nothing is recorded as nobody sells it")
			AssertEq(#h.found, 0, "and nothing as found")
			AssertEq(h.Reply({}, true), false, "a late answer after the timeout is not taken")
		end)
	end)

	Test("OfferCheck: an answer that is not the check's is not taken: a non-empty answer without the item, an incomplete empty one, an answer before the check", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			AssertEq(h.Reply({}, true), false, "before the check is sent: not taken")
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(h.Reply({}, false), false, "an empty answer that is not complete does not mean nobody sells it")
			AssertEq(h.Reply(Named(9), true), false, "a complete answer for another item does not count")
			AssertEq(h.check.IsChecking(), true, "the check keeps waiting")
			AssertEq(#h.nobody + #h.found, 0, "no outcome")
		end)
	end)

	Test("OfferCheck: an empty complete answer of a player's search sent while the check waits is not the check's: nobody is not said", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 1, "the check's query is sent")
			h.Sent() -- the player's search goes out after the check's query
			AssertEq(h.Reply({}, true), false, "the player's empty answer is not taken by the check")
			AssertEq(#h.nobody, 0, "nobody sells it is not said")
			AssertEq(h.check.IsChecking(), true, "the check still waits for its own answer")
			h.Advance(OfferCheck.TIMEOUT_SEC)
			AssertEq(#h.silent, 1, "the check ends silent at its 4 s")
			AssertEq(#h.nobody, 0, "and nothing is recorded")
		end)
	end)

	Test("OfferCheck: a check sent while an earlier browse query still waits is not attributed: its empty answer says nothing", function()
		WithLogs(function()
			local h = Harness()
			h.Sent() -- a browse query of the player, not answered yet
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 1, "the check's query is sent")
			AssertEq(h.Reply({}, true), false, "the empty answer may be the earlier query's: not taken")
			AssertEq(#h.nobody, 0, "nobody sells it is not said")
			h.Advance(OfferCheck.TIMEOUT_SEC)
			AssertEq(#h.silent, 1, "the check ends silent at its 4 s")
		end)
	end)

	Test("OfferCheck: the view is told a search waits after 0.5 s; an answer before it says nothing, and a hidden view is not told", function()
		WithLogs(function()
			local h = Harness()
			local waiting = 0
			h.deps.onWaiting = function() waiting = waiting + 1 end
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(0.3)
			h.check.SearchAnswered(Item(1))
			h.Advance(1)
			AssertEq(waiting, 0, "a normal answer (0.3 s) never shows the note")
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.NOTICE_SEC)
			AssertEq(waiting, 1, "the note shows at 0.5 s")
			h.check.Cancel("view_hidden")
			h.check.Sent(Item(1))
			h.active = false
			h.Advance(1)
			AssertEq(waiting, 1, "a view that is not active is not told")
		end)
	end)

	Test("OfferCheck: whatever the house does, every search of an active view ends in an answer or one outcome within 10 s (#234)", function()
		WithLogs(function()
			for _, first in ipairs({ "none", "named", "empty", "refused" }) do
				for _, again in ipairs({ "none", "answer" }) do
					local h = Harness()
					local answered = 0
					h.deps.onFound = function(itemKey)
						h.found[#h.found + 1] = itemKey.key
						h.check.Sent(itemKey)
						if again == "answer" then
							h.check.SearchAnswered(itemKey)
							answered = answered + 1
						end
					end
					if first == "refused" then h.sendResult = function() return false, Refusal.THROTTLED end end
					h.check.Begin()
					h.check.Sent(Item(1))
					h.Advance(OfferCheck.WAIT_SEC)
					if first == "named" then h.Reply(Named(1), true) elseif first == "empty" then h.Reply({}, true) end
					h.Advance(9)
					AssertEq(#h.nobody + #h.silent + answered, 1, first .. "/" .. again .. ": exactly one end")
					AssertEq(h.check.IsChecking(), false, first .. "/" .. again .. ": nothing is left waiting")
				end
			end
		end)
	end)

	Test("OfferCheck: a search answer of the item ends its watch: no check goes out", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.check.SearchAnswered(Item(1))
			h.Advance(10)
			AssertEq(#h.sends, 0, "the search was answered: nothing is checked")
		end)
	end)

	Test("OfferCheck: a new selection cancels the watch and the check in flight; the timers of the old selection do nothing", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(h.check.IsChecking(), true, "the check is in flight")
			h.check.Begin()
			AssertEq(h.check.IsChecking(), false, "the new selection ended it")
			h.Advance(10)
			AssertEq(#h.sends, 1, "only the first query went out")
			AssertEq(#h.nobody + #h.silent + #h.found, 0, "no outcome reaches the view for the old selection")
		end)
	end)

	Test("OfferCheck: a watch cancelled by a new selection before its 1 s does nothing; Cancel ends the check for a hidden view or a closed house", function()
		WithLogs(function()
			local h = Harness()
			h.check.Begin()
			h.check.Sent(Item(1))
			h.check.Begin()
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 0, "the cancelled watch sends nothing")
			h.check.Begin()
			h.check.Sent(Item(2))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 1, "the new selection checks its own search")
			h.check.Cancel("view_hidden")
			h.Advance(10)
			AssertEq(#h.silent + #h.nobody + #h.found, 0, "a hidden view ends the check with no outcome")
			h.check.Begin()
			h.check.Sent(Item(3))
			h.Advance(OfferCheck.WAIT_SEC)
			h.check.Cancel("ah_closed")
			AssertEq(h.check.IsChecking(), false, "the Auction House closing ends the check")
		end)
	end)

	Test("OfferCheck: the check does not go out while the view is not active, and every search is checked", function()
		WithLogs(function()
			local h = Harness()
			h.active = false
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 0, "an inactive view sends nothing")
			h.active = true
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 1, "a search sent while active is checked")
			h.Reply({}, true)
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 2, "a second search of the same selection is checked too")
		end)
	end)

	Test("OfferCheck: a throttled or busy query is tried again until it is sent, and gives no answer once the 4 s are over", function()
		WithLogs(function()
			local h = Harness()
			local refusals = { Refusal.THROTTLED, Refusal.BUSY }
			h.sendResult = function()
				local r = table.remove(refusals, 1)
				if r then return false, r end
				return true
			end
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.sends, 1, "the first try is refused by the throttle")
			h.Advance(OfferCheck.RETRY_SEC)
			AssertEq(#h.sends, 2, "tried again after RETRY_SEC: refused busy")
			h.Advance(OfferCheck.RETRY_SEC)
			AssertEq(#h.sends, 3, "tried again: sent")
			AssertEq(h.check.IsChecking(), true, "a sent check waits for its answer")
			AssertEq(h.check.Answer(Named(1), true), true, "its answer is taken")
			AssertEq(h.found[1], "i:1", "and the item is searched once more")
		end)
		WithLogs(function()
			local h = Harness()
			h.sendResult = function() return false, Refusal.THROTTLED end
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			h.Advance(OfferCheck.TIMEOUT_SEC)
			AssertEq(#h.silent, 1, "a client that never takes the query gives no answer at the 4 s")
			AssertTrue(#h.sends > 2, "it was tried again in the meantime")
			AssertEq(#h.nobody, 0, "nothing is recorded")
		end)
	end)

	Test("OfferCheck: a refusal that is not a wait ends the check at once with no answer; a closed house ends it with nothing", function()
		WithLogs(function()
			local h = Harness()
			h.sendResult = function() return false, Refusal.CALL_FAILED end
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.silent, 1, "the failed query is answered as silent at once")
			AssertEq(#h.sends, 1, "and nothing is retried")
		end)
		WithLogs(function()
			local h = Harness()
			h.sendResult = function() return false, Refusal.AH_CLOSED end
			h.check.Begin()
			h.check.Sent(Item(1))
			h.Advance(OfferCheck.WAIT_SEC)
			AssertEq(#h.silent + #h.nobody + #h.found, 0, "a closed house drops the check with no outcome")
			AssertEq(h.check.IsChecking(), false, "the check is over")
		end)
	end)

	Test("OfferCheck: the view's wiring: the check starts at a sent search, is offered every browse answer first, and is cancelled by the view's stops (source)", function()
		local f = io.open("Agio_AH/UI/BuyView.lua", "rb")
		local src = f:read("*a")
		f:close()
		AssertTrue(src:find("if sentHook then sentHook() end", 1, true) ~= nil, "a parked search counts from its send")
		AssertTrue(src:find("if opts.onSent then opts.onSent() end", 1, true) ~= nil, "a search sent at once counts from its send")
		AssertTrue(src:find("N.offerCheck.Sent(itemKey)", 1, true) ~= nil, "the search of the item starts its watch")
		AssertTrue(src:find("N.offerCheck.Answer(fresh, Agio.AH.Api.HasFullBrowseResults() == true)", 1, true) ~= nil,
			"the browse answer is offered to the check first, with its completeness")
		AssertTrue(src:find("browse = function() return Agio.AH.Query.BrowseLedger() end", 1, true) ~= nil,
			"the check reads the browse ledger, so an empty answer is attributed to its own query")
		AssertTrue(src:find("N.offerCheck.SearchAnswered(selectedItem.itemKey)", 1, true) ~= nil, "a search answer ends the watch")
		AssertTrue(src:find("N.offerCheck.Begin()", 1, true) ~= nil, "a new selection starts over")
		AssertTrue(src:find('N.offerCheck.Cancel("view_hidden")', 1, true) ~= nil, "a hidden view cancels the check")
		AssertTrue(src:find('N.offerCheck.Cancel("ah_closed")', 1, true) ~= nil, "closing the Auction House cancels the check")
		AssertTrue(src:find('N.offerCheck.Cancel(reason)', 1, true) ~= nil, "a tab change cancels the check")
		AssertTrue(src:find('Text("offer_nobody")', 1, true) ~= nil and src:find('Text("offer_silent")', 1, true) ~= nil,
			"the grid says nobody sells it, or that the house did not answer, through the view's texts")
		local at = src:find("N.offerCheck.Answer(fresh", 1, true)
		local categories = src:find('if N.known.job and navMode == "categories" and not N.PriceRefreshRunning()', 1, true)
		AssertTrue(at ~= nil and categories ~= nil and at < categories, "the check is read before the categories path")
	end)
end
