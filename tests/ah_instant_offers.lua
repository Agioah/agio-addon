-- Offline tests for the instant offers of a selected item (issue #29): on select, the offers the house already knows paint at
-- once (the client's cached results, else this visit's last answer of the item), the search still runs and its answer replaces
-- them, a select over known offers shows the non-blocking "updating" mark instead of the blocking loading state, and the
-- Agio answers end with the visit. The gate also lets a waiting player search go first: the Sniper's pages and the price
-- refresh's batches yield to it. The real Query, Gate, BuyView and SellView code runs against a fake C_AuctionHouse.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_instant_offers.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	local Query = Agio.AH.Query
	local Refusal = Agio.Enums.PurchaseRefusal

	-- Every fake widget made, in order (a test reads the texts on screen from it).
	local made = {}

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		made[#made + 1] = w
		return setmetatable(w, {
			__index = function(_, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
		}
	end

	-- Two offers a fake answer carries, the cheapest first (GetSearchOffers sorts them).
	local function Offers(id)
		return {
			{ id = 1, itemID = id, itemKey = { itemID = id }, price = 100, unitPrice = 100, qty = 1, hasBuyout = true },
			{ id = 2, itemID = id, itemKey = { itemID = id }, price = 150, unitPrice = 150, qty = 1, hasBuyout = true },
		}
	end

	local function Logs(list, evt)
		local out = {}
		for i = 1, #list do
			if list[i].evt == evt then
				out[#out + 1] = list[i]
			end
		end
		return out
	end

	local function LastOf(list)
		return list[#list]
	end

	-- Runs fn(env) with the fake client, the status bar, the log and the events captured; everything is restored afterwards.
	-- `clientHas` is what the client answers for HasSearchResults (nil: the client has no such call).
	local function WithFakeClient(clientHas, fn)
		local saved = {
			ahApi = _G.C_AuctionHouse, getTime = _G.GetTime, createFrame = _G.CreateFrame, log = Agio.Log,
			register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify, frame = Agio.UI.AHFrame and Agio.UI.AHFrame.SetLoading,
			getOffers = Query.GetSearchOffers, answer = Query.RecordSearchAbsent, vendor = Agio.PriceEngine.VendorVsAuction,
			scan = Agio.AH.Post.ScanSellableBags, on = Agio.Events.On,
		}
		local env = { wire = {}, handlers = {}, logs = {}, bar = {}, bags = {}, clock = 100 }
		_G.C_AuctionHouse = {
			SendSearchQuery = function(key)
				env.wire[#env.wire + 1] = key
				return true
			end,
			IsThrottledMessageSystemReady = function() return true end,
			PostItem = function() return false end,
		}
		if clientHas ~= nil then
			_G.C_AuctionHouse.HasSearchResults = function() return clientHas end
		end
		_G.GetTime = function() return env.clock end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		-- The views subscribe to addon events too: those subscriptions are not kept past the test (a view left
		-- subscribed would react to the events of the tests that follow).
		Agio.Events.On = function() end
		-- The offer rows and the bar are frames: the fake client makes every frame the views ask for.
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Agio.Kit.Notify = function() end
		if Agio.UI.AHFrame then
			Agio.UI.AHFrame.SetLoading = function(active, text)
				env.bar[#env.bar + 1] = { active = active == true, text = text }
			end
		end
		-- The answer the fake client gives for any item: the offers of the item it is asked about.
		Query.GetSearchOffers = function(itemKey)
			local id = tonumber(itemKey and itemKey.itemID) or 0
			return Offers(id), false
		end
		Query.RecordSearchAbsent = function() end
		Agio.PriceEngine.VendorVsAuction = function() return nil end
		Agio.AH.Post.ScanSellableBags = function() return env.bags end
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Query.ForgetAnswers()

		local ok, err = pcall(fn, env)

		Query.ForgetAnswers()
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		_G.C_AuctionHouse, _G.GetTime, _G.CreateFrame = saved.ahApi, saved.getTime, saved.createFrame
		Agio.Log, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.log, saved.register, saved.notify
		Agio.Events.On = saved.on
		if Agio.UI.AHFrame then
			Agio.UI.AHFrame.SetLoading = saved.frame
		end
		Query.GetSearchOffers, Query.RecordSearchAbsent = saved.getOffers, saved.answer
		Agio.PriceEngine.VendorVsAuction, Agio.AH.Post.ScanSellableBags = saved.vendor, saved.scan
		AssertTrue(ok, tostring(err))
	end

	-- ---------------------------------------------------------------------------
	-- The query service: KnownOffers and its sources
	-- ---------------------------------------------------------------------------

	Test("instant offers: KnownOffers reads the client's cached results first (source client)", function()
		WithFakeClient(true, function()
			local offers, _, source = Query.KnownOffers({ itemID = 202 }, false)
			AssertEq(source, "client", "the client holds the results: they are the source")
			AssertEq(#offers, 2, "the client's two cached offers are returned")
		end)
	end)

	Test("instant offers: KnownOffers falls back to Agio's last answer of the item (source agio)", function()
		WithFakeClient(false, function()
			local none, _, sourceNone = Query.KnownOffers({ itemID = 202 }, false)
			AssertEq(sourceNone, nil, "nothing is known before any answer")
			AssertEq(#none, 0, "nothing known: no offers")
			Query.RememberOffers({ itemID = 202 }, Offers(202), false)
			local offers, _, source = Query.KnownOffers({ itemID = 202 }, false)
			AssertEq(source, "agio", "the client holds none: Agio's last answer is the source")
			AssertEq(#offers, 2, "Agio's answer of the item is returned")
			local _, _, other = Query.KnownOffers({ itemID = 203 }, false)
			AssertEq(other, nil, "an answer of one item is never the answer of another")
		end)
	end)

	Test("instant offers: the list KnownOffers returns is a copy the caller may keep", function()
		WithFakeClient(false, function()
			Query.RememberOffers({ itemID = 202 }, Offers(202), false)
			local offers = Query.KnownOffers({ itemID = 202 }, false)
			offers[1] = nil
			local again = Query.KnownOffers({ itemID = 202 }, false)
			AssertEq(#again, 2, "removing from the returned list leaves Agio's answer whole")
		end)
	end)

	Test("instant offers: the Agio answers end with the visit (AUCTION_HOUSE_CLOSED clears them)", function()
		WithFakeClient(false, function()
			Query.RememberOffers({ itemID = 202 }, Offers(202), false)
			AssertEq(select(3, Query.KnownOffers({ itemID = 202 }, false)), "agio", "known before the house closes")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			AssertEq(select(3, Query.KnownOffers({ itemID = 202 }, false)), nil, "nothing is known in the next visit")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The Buy tab: select paints the known offers, the search answers over them
	-- ---------------------------------------------------------------------------

	-- The Buy view as the Auction House builds it. The answer handlers are the ones the view registers on the fake client.
	local function BuildBuy(env)
		local ok, root = pcall(Agio.UI.BuyView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
		AssertTrue(ok, "the Buy view builds on the fake client: " .. tostring(root))
		env.buy = root
		return root
	end

	local function SelectBuy(env, id)
		local ok = env.buy:SelectItemById(id)
		AssertTrue(ok, "the item is selected: " .. tostring(id))
	end

	-- The answer of the client to the last search: the view's own answer handler, as the client delivers it.
	local function AnswerBuy(env, id)
		env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, { itemID = id })
	end

	Test("instant offers Buy: client cache paints the offers at once with the updating mark, not the loading state", function()
		WithFakeClient(true, function(env)
			BuildBuy(env)
			SelectBuy(env, 202)
			AssertEq(#env.buy:GetSelectedItem().offers, 2, "the known offers are painted before the answer")
			AssertEq(#env.wire, 1, "the select search is still sent")
			local last = LastOf(env.bar)
			AssertEq(last.active, true, "the status bar shows a mark")
			AssertEq(last.text, Agio.Strings.T("ah", "updating_offers"), "the mark is the updating label, not Loading offers")
			local known = LastOf(Logs(env.logs, "offers.known"))
			AssertEq(known.data.source, "client", "the decision is logged: the client cache")
			AssertEq(known.data.offers, 2, "the count of the known offers is logged")
		end)
	end)

	Test("instant offers Buy: Agio's last answer paints at once on the next select of the item", function()
		WithFakeClient(false, function(env)
			BuildBuy(env)
			SelectBuy(env, 202)
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "none", "the first select knows nothing")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "loading_offers"), "nothing known: the blocking loading state")
			AnswerBuy(env, 202)
			SelectBuy(env, 203)
			SelectBuy(env, 202)
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "agio", "the second select finds Agio's answer")
			AssertEq(#env.buy:GetSelectedItem().offers, 2, "Agio's offers are painted before the answer")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "updating_offers"), "over known offers: the updating mark")
			AssertEq(env.wire[#env.wire].itemID, 202, "the search of the selected item is still sent")
		end)
	end)

	Test("instant offers Buy: no known offers keeps the loading state and paints nothing", function()
		WithFakeClient(false, function(env)
			BuildBuy(env)
			SelectBuy(env, 202)
			AssertEq(LastOf(env.bar).active, true, "the loading state is shown")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "loading_offers"), "the blocking Loading offers label")
			AssertEq(#env.buy:GetSelectedItem().offers, 0, "no offers are invented")
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "none", "the decision is logged: none")
		end)
	end)

	Test("instant offers Buy: the Agio cache ends with the visit (a closed house paints nothing)", function()
		WithFakeClient(false, function(env)
			BuildBuy(env)
			SelectBuy(env, 202)
			AnswerBuy(env, 202)
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			-- The next visit opens the house again (AUCTION_HOUSE_SHOW): the gate sends its searches once more.
			Gate.SetStateForTests(true, false)
			SelectBuy(env, 202)
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "none", "the next visit knows nothing of the last one")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "loading_offers"), "back to the blocking loading state")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- A house that does not answer (#234)
	-- ---------------------------------------------------------------------------

	local NOTES = { "offer_waiting", "offer_nobody", "offer_silent" }

	-- The key of the note the offers grid shows, nil when it shows none.
	local function NoteShown()
		for i = 1, #made do
			for _, key in ipairs(NOTES) do
				if made[i]._shown and made[i]._text == Agio.Strings.T("ah", key) then
					return key
				end
			end
		end
		return nil
	end

	-- Runs fn(env, advance) in a Buy view whose client never answers by itself; advance(sec) moves the clock and the timers.
	-- env.browses counts the price queries of single items.
	local function WithSilentHouse(fn)
		WithFakeClient(false, function(env)
			local realTimer, realSearch, realItems = _G.C_Timer, Query.SearchItemKeys, Query.GetBrowseItems
			local timers = {}
			made = {}
			env.browses = 0
			_G.C_Timer = { After = function(sec, cb) timers[#timers + 1] = { at = env.clock + sec, cb = cb } end }
			Query.SearchItemKeys = function()
				env.browses = env.browses + 1
				return true
			end
			local function Advance(sec)
				local target = env.clock + sec
				while true do
					local at, idx = nil, nil
					for i = 1, #timers do
						if timers[i].at <= target and (at == nil or timers[i].at < at) then
							at, idx = timers[i].at, i
						end
					end
					if not idx then break end
					local t = table.remove(timers, idx)
					env.clock = math.max(env.clock, t.at)
					t.cb()
				end
				env.clock = target
			end
			local ok, err = pcall(function()
				BuildBuy(env)
				fn(env, Advance)
			end)
			_G.C_Timer, Query.SearchItemKeys, Query.GetBrowseItems = realTimer, realSearch, realItems
			if not ok then error(err, 0) end
		end)
	end

	Test("silent house #234: after 0.5 s the grid says there is no quote and the loading ends; a late answer replaces the note", function()
		WithSilentHouse(function(env, Advance)
			SelectBuy(env, 202)
			Advance(0.4)
			AssertEq(NoteShown(), nil, "a normal answer still fits: no note yet")
			AssertEq(LastOf(env.bar).active, true, "the loading state shows")
			Advance(0.1)
			AssertEq(NoteShown(), "offer_waiting", "the grid says there is no quote and it waits")
			AssertEq(LastOf(env.bar).active, false, "the loading state ended")
			AnswerBuy(env, 202)
			AssertEq(NoteShown(), nil, "the answer clears the note")
			AssertEq(#env.buy:GetSelectedItem().offers, 2, "and its offers are shown")
		end)
	end)

	Test("silent house #234: an item the house names but never answers for ends in a clear message, even when its search was held back", function()
		WithSilentHouse(function(env, Advance)
			Query.GetBrowseItems = function() return { { key = "i:202", minPrice = 34 } } end
			SelectBuy(env, 202)
			Advance(1)
			AssertEq(env.browses, 1, "the price query goes out after 1 s")
			-- As in the player's log: the repeated search is refused by the throttle and sent when the house is ready.
			local ready = false
			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return ready end
			env.handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
			local wires = #env.wire
			ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, wires + 1, "the held search is sent once the house is ready")
			Advance(10)
			AssertEq(NoteShown(), "offer_silent", "the wait ended with its message")
			AssertEq(LastOf(env.bar).active, false, "nothing keeps loading")
			AssertEq(env.browses, 1, "no loop of queries")
		end)
	end)

	Test("silent house #234: asking again with R over a silent item also ends in a clear message", function()
		WithSilentHouse(function(env, Advance)
			SelectBuy(env, 202)
			Advance(10)
			AssertEq(NoteShown(), "offer_silent", "the first wait ended")
			SelectBuy(env, 203)
			SelectBuy(env, 202)
			Advance(0.5)
			AssertEq(NoteShown(), "offer_waiting", "the second wait shows its note")
			Advance(10)
			AssertEq(NoteShown(), "offer_silent", "and it ends too")
			AssertEq(LastOf(env.bar).active, false, "nothing keeps loading")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The Sell tab: the same, on the competition listing
	-- ---------------------------------------------------------------------------

	-- The Sell view as the Auction House builds it: at the opening, before its tab is shown.
	local function BuildSell(env)
		local root = Agio.UI.SellView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		env.sell = root
		return root
	end

	-- A player's click on the row of a bag item (the row's mouse-up handler, as the client delivers it).
	local function ClickSell(env, id)
		for i = 1, #env.frames do
			local row = env.frames[i]
			if row._bagItem and row._bagItem.id == id and row._tipHit then
				row._tipHit:GetScript("OnMouseUp")(row._tipHit, "LeftButton")
				return true
			end
		end
		return false
	end

	local function WithSell(clientHas, fn)
		WithFakeClient(clientHas, function(env)
			env.bags = { Ore(201, 5), Ore(202, 7) }
			env.frames = {}
			local prevCreate = _G.CreateFrame
			_G.CreateFrame = function(kind)
				local w = NewWidget(kind)
				env.frames[#env.frames + 1] = w
				return w
			end
			local ok, err = pcall(function()
				BuildSell(env)
				env.sell:Refresh()
				env.sell:SetShown(true)
				env.sell:Refresh()
				fn(env)
			end)
			_G.CreateFrame = prevCreate
			AssertTrue(ok, tostring(err))
		end)
	end

	Test("instant offers Sell: client cache paints the competition at once with the updating mark", function()
		WithSell(true, function(env)
			env.sell:SelectItemForTests(Ore(202, 7))
			ClickSell(env, 202)
			AssertEq(#env.sell:GetSelectedItem().offers, 2, "the known competition is painted before the answer")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "updating_offers"), "the updating mark, not a blocking state")
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "client", "the decision is logged: the client cache")
		end)
	end)

	Test("instant offers Sell: Agio's last answer paints on the next select, and the answer clears the mark", function()
		WithSell(false, function(env)
			env.sell:SelectItemForTests(Ore(201, 5))
			ClickSell(env, 201)
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "none", "the first select knows nothing")
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, { itemID = 201 })
			ClickSell(env, 202)
			ClickSell(env, 201)
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "agio", "the next select finds Agio's answer")
			AssertEq(#env.sell:GetSelectedItem().offers, 2, "Agio's competition is painted before the answer")
			AssertEq(LastOf(env.bar).active, true, "over known offers the mark is on")
			AssertEq(LastOf(env.bar).text, Agio.Strings.T("ah", "updating_offers"), "over known offers: the updating mark")
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, { itemID = 201 })
			AssertEq(LastOf(env.bar).active, false, "the answer clears the mark")
		end)
	end)

	Test("instant offers Sell: no known offers shows no mark and paints nothing", function()
		WithSell(false, function(env)
			env.sell:SelectItemForTests(Ore(201, 5))
			ClickSell(env, 202)
			AssertEq(#env.sell:GetSelectedItem().offers, 0, "no offers are invented")
			AssertEq(LastOf(Logs(env.logs, "offers.known")).data.source, "none", "the decision is logged: none")
			for i = 1, #env.bar do
				AssertEq(env.bar[i].active, false, "no updating mark is shown without known offers")
			end
		end)
	end)

	Test("instant offers Sell: closing the Auction House clears the updating mark", function()
		WithSell(true, function(env)
			env.sell:SelectItemForTests(Ore(202, 7))
			ClickSell(env, 202)
			AssertEq(LastOf(env.bar).active, true, "the mark is shown over known offers")
			env.handlers["AUCTION_HOUSE_CLOSED"]()
			AssertEq(LastOf(env.bar).active, false, "the closed house leaves no mark on the status bar")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The gate: a waiting player search goes before the background queries
	-- ---------------------------------------------------------------------------

	local function ItemKey(id)
		return { itemID = id }
	end

	Test("instant offers gate: a waiting player search holds the Sniper's pages and the refresh batches", function()
		WithFakeClient(false, function(env)
			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return env.ready ~= false end
			env.ready = false
			local refused, reason = Query.SearchItem(ItemKey(202))
			AssertEq(refused, false, "the throttled client refuses the player search")
			AssertEq(reason, Refusal.THROTTLED, "for the throttle")
			Gate.ParkUser("search", reason, function()
				return Query.SearchItem(ItemKey(202))
			end, {})
			env.ready = true
			local okSniper, reasonSniper = Gate.CanSend("sniper")
			AssertEq(okSniper, false, "a Sniper page waits behind the player's search")
			AssertEq(reasonSniper, Refusal.BUSY, "refused busy, not as a throttle problem")
			local okRefresh = Gate.CanSend("refresh")
			AssertEq(okRefresh, false, "a refresh batch waits behind the player's search")
			local okOwned = Query.SearchItem(ItemKey(203), "sniper")
			AssertEq(okOwned, false, "a Sniper candidate search waits behind the player's search")
		end)
	end)

	Test("instant offers gate: the held Sniper page goes after the player's search, which goes first", function()
		WithFakeClient(false, function(env)
			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return env.ready ~= false end
			env.ready = false
			local order = {}
			local _, reason = Query.SearchItem(ItemKey(202))
			Gate.ParkUser("search", reason, function()
				order[#order + 1] = "player"
				return Query.SearchItem(ItemKey(202))
			end, {})
			env.ready = true
			Gate.ParkUser("sniper", Refusal.BUSY, function()
				order[#order + 1] = "sniper"
				return true
			end, { automatic = true })
			AssertEq(#order, 0, "the Sniper page is held, not sent, while the player's search waits")
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(order[1], "player", "the player's search is sent first")
			AssertEq(order[2], "sniper", "the Sniper page follows it")
		end)
	end)

	Test("instant offers gate: background queries go freely when no player request waits", function()
		WithFakeClient(false, function(env)
			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end
			AssertEq((Gate.CanSend("sniper")), true, "a Sniper page goes when nothing waits")
			AssertEq((Gate.CanSend("refresh")), true, "a refresh batch goes when nothing waits")
			AssertEq((Query.SearchItem(ItemKey(202), "sniper")), true, "a Sniper search goes when nothing waits")
		end)
	end)
end
