-- Offline tests of the page reading behind Continue (#231): the real scanner, request gate, query service, Sniper and Buy tab run
-- against an invented server. It answers in order after a delay, in pages of 100, throttles the client after a request, and can
-- lose or delay an answer. The house sells 1000 items (ids 800001 and up); the lists of the player have items of their own (ids
-- 700001 and up), so a row of the reading in a list of the player is seen at once. How the real server orders its answers is an
-- assumption (docs/spec/02, "Page-by-page fallback"). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Scanner, Gate, Query, Api = Agio.AuctionScanner, Agio.AH.Gate, Agio.AH.Query, Agio.AH.Api
	local FullScanStatus, Sniper = Agio.UI.FullScanStatus, Agio.MODULES.SniperEngine
	local BrowseIndex = Agio.MODULES.BrowseIndex
	local HOUSE_ITEMS, PAGE = 1000, 100
	local READING_FROM = 800000

	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, { __index = function(_, k)
			if type(k) ~= "string" or not k:match("^%u") then
				return nil
			end
			if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
				return function(self) return NewWidget("Texture", self) end
			end
			if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
			if k == "Show" then return function(self) self._shown = true end end
			if k == "Hide" then return function(self) self._shown = false end end
			if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
			if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
			if k == "GetText" then return function(self) return self._text end end
			if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
			if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
			if k == "GetWidth" or k == "GetHeight" or k == "GetStringWidth" then return function() return 200 end end
			if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 100 end end
			if k == "GetFrameLevel" or k == "GetID" or k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then
				return function() return 1 end
			end
			if k == "IsEnabled" or k == "HasFocus" or k == "IsMouseOver" then return function() return false end end
			return function() end
		end })
	end

	local function Stock(first, count, basePrice)
		local out = {}
		for i = 1, count do
			out[i] = { itemKey = { itemID = first + i, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
				minPrice = basePrice + i, totalQuantity = 1 }
		end
		return out
	end

	local function Upvalue(fn, wanted)
		for i = 1, 20 do
			local name, value = debug.getupvalue(fn, i)
			if name == wanted then return value end
		end
		error("the event hub has no " .. wanted)
	end

	-- The event hub still has the Buy tabs that the test files before this one built, and each of them would convert every answer of
	-- every house here. They do nothing while a test of this file runs: takes them out, and returns what puts them back.
	local function QuietOldBuyTabs()
		local changed = {}
		for _, lists in ipairs({ Upvalue(Agio.Events.On, "listeners"), Upvalue(Upvalue(Agio.Events.FireWoWEventForTests, "Dispatch"), "wowListeners") }) do
			for _, list in pairs(lists) do
				for i = 1, #list do
					if debug.getinfo(list[i], "S").source:find("Agio_AH/UI/BuyView.lua", 1, true) then
						changed[#changed + 1] = { list = list, at = i, fn = list[i] }
						list[i] = function() end
					end
				end
			end
		end
		return function()
			for _, c in ipairs(changed) do
				c.list[c.at] = c.fn
			end
		end
	end

	-- Runs body(s) in a house with the invented server. s: the server's settings and records, and the player's actions.
	-- opts: stock (what the house sells), delay, throttle (seconds the client is not ready after a request), names (true: the
	-- player's index knows 60 linens and 60 coppers, and the house sells the ones with an even id).
	local function InHouse(opts, body)
		local globals = { "C_AuctionHouse", "C_Timer", "CreateFrame", "GetTime", "GetLocale", "hooksecurefunc", "time" }
		local saved = {}
		for _, name in ipairs(globals) do
			saved[name] = rawget(_G, name)
		end
		local H, L = Agio.History365, Agio.HouseLatest
		local real = {
			notify = Agio.Kit.Notify, house = Agio.AH.GetOpenHouseKey, categories = Query.GetCategories, keep = Agio.db.ahCategoryCopy,
			browse = Query.Browse, more = Query.RequestMoreBrowse, recordFor = L.RecordFor, recordScan = H.RecordScan, viewed = H.MarkViewed, wasOpen = Gate.IsAHOpen(),
			lastFullScanAt = H.EnsureDB().meta.lastFullScanAt,
			knownKeys = Agio.PriceEngine.GetKnownItemKeys, readKnown = BrowseIndex.ReadKnown,
		}
		local s = {
			now = 5000, delay = opts.delay or 0.3, throttle = opts.throttle or 0, stock = opts.stock or Stock(READING_FROM, HOUSE_ITEMS, 100),
			lose = 0, sent = {}, saved = {}, writes = 0, viewed = {}, toasts = {}, ended = {}, timers = {}, lastAnswerAt = 0, readyAt = 0, order = 0,
			open = "horde", visit = 1, ticks = {}, reads = 0, told = 0,
		}
		local client = { results = {}, list = nil }

		local function After(sec, fn)
			s.order = s.order + 1
			s.timers[#s.timers + 1] = { at = s.now + (sec or 0), order = s.order, fn = fn }
		end
		-- One answer of the server, after every answer already on its way.
		local function Answer(fn)
			if s.lose > 0 then
				s.lose = s.lose - 1
				return
			end
			s.lastAnswerAt = math.max(s.lastAnswerAt, s.now + s.delay)
			-- A request made before the Auction House closed is never answered (the ledger of the query service relies on it).
			local visit = s.visit
			After(s.lastAnswerAt - s.now, function()
				if s.open and visit == s.visit then
					fn()
				end
			end)
		end
		local function Took(kind)
			s.sent[#s.sent + 1] = { kind = kind, reading = s.sender == "pagescan" }
			s.readyAt = s.now + s.throttle
			After(s.throttle, function() Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_THROTTLED_SYSTEM_READY") end)
		end
		local function Extend()
			local from = #client.results
			for i = from + 1, math.min(from + PAGE, #client.list) do
				client.results[i] = client.list[i]
			end
		end
		-- What the server sells for a query: the reading asks for everything.
		local function ListOf(query)
			if query.searchString == "other" then
				return Stock(730000, 3, 50)
			end
			if query.searchString ~= "" then
				return Stock(700000, 3, 50)
			end
			if query.itemClassFilters then
				return Stock(710000, 250, 50)
			end
			if s.sender ~= "pagescan" and not s.sameHouse then
				return Stock(720000, 250, 50) -- the Sniper asks for everything too: its rows are told apart
			end
			return s.stock
		end
		local function Ready()
			return s.now >= s.readyAt
		end
		local ah = {
			IsThrottledMessageSystemReady = Ready,
			SendBrowseQuery = function(query)
				if not Ready() then return end
				local list = ListOf(query)
				Took("browse")
				Answer(function()
					client.list, client.results = list, {}
					Extend()
					s.lastEvent = "new"
					Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				end)
			end,
			SearchForItemKeys = function(keys)
				if not Ready() then return end
				local list = {}
				for _, key in ipairs(keys) do
					list[#list + 1] = (not opts.names or key.itemID % 2 == 0) and { itemKey = key, minPrice = 70, totalQuantity = 1 } or nil
				end
				Took("keys")
				Answer(function()
					client.list, client.results = list, {}
					Extend()
					Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				end)
			end,
			RequestMoreBrowseResults = function()
				if not Ready() then return end
				Took("more")
				Answer(function()
					if client.list then
						Extend()
						s.lastEvent = "more"
						Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
					end
				end)
			end,
			SendSearchQuery = function(itemKey)
				if not Ready() then return end
				Took("item")
				Answer(function() Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", itemKey) end)
			end,
			GetBrowseResults = function()
				s.reads = s.reads + 1
				local out = {}
				for i = 1, #client.results do out[i] = client.results[i] end
				return out
			end,
			HasFullBrowseResults = function() return client.list ~= nil and #client.results >= #client.list end,
			GetItemKeyInfo = function(key) return { itemName = "Item " .. key.itemID, quality = 1, iconFileID = 1, isCommodity = false } end,
			GetNumItemSearchResults = function() return 0 end,
			GetNumReplicateItems = function() return s.replicate or 0 end,
			GetReplicateItemInfo = function() return nil end,
			ReplicateItems = function() end,
		}
		s.client = ah

		function s.IsReading()
			return Scanner.GetFullScanStatus().pageScan ~= "idle"
		end
		function s.Label()
			return FullScanStatus.ButtonLabel(Scanner.GetFullScanStatus())
		end
		-- No list of the player ever holds a row of the reading, and no such item counts as viewed (rule 3).
		function s.CheckLists(when)
			for _, row in ipairs(s.root:GetBrowseItems() or {}) do
				AssertTrue(tonumber(row.id) < READING_FROM, when .. ": item " .. tostring(row.id) .. " of the reading is in the player's list")
			end
			AssertEq(next(s.viewed), nil, when .. ": an item of the reading counts as viewed")
			if opts.names then
				for _, row in ipairs(s.root:GetBrowseItems() or {}) do
					local id = tonumber(row.id)
					AssertTrue(row.listPage ~= "known" or id > 700120 or id % 2 == 1, when .. ": item " .. id .. " is for sale and listed as unsold")
				end
			end
		end
		-- A search with several texts: its items are asked for in batches of 50, so the one with 120 items needs three. The small
		-- one has 19 items.
		function s.SearchSeveral()
			s.root:SearchText("linen; copper")
		end
		function s.SearchOneBatch()
			s.root:SearchText("linen 70000; linen 70001")
		end
		function s.Scroll(sec)
			for _ = 1, sec do
				s.Wait(1)
				s.root:BrowseLoadStateForTests().wheel(nil, -1000)
			end
		end
		function s.AssertSeveral(when, forSale, notForSale)
			local live, unsold = 0, 0
			for _, row in ipairs(s.root:GetBrowseItems() or {}) do
				if row.listPage == "known" then unsold = unsold + 1 else live = live + 1 end
			end
			AssertEq(live, forSale or 60, when .. ": every item for sale is listed")
			AssertEq(unsold, notForSale or 60, when .. ": and every unsold one")
		end
		-- Another addon asks for a list of its own.
		function s.OtherAddon(text)
			s.client.SendBrowseQuery({ searchString = text or "other" })
		end
		-- The client sends the event of the answer it holds once more.
		function s.Repeat()
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		end
		-- Lets `sec` seconds pass: the timers and the answers run in their order.
		function s.Wait(sec)
			local stop = s.now + sec
			while true do
				local best = nil
				for i = 1, #s.timers do
					local t = s.timers[i]
					if t.at <= stop and (best == nil or t.at < s.timers[best].at
						or (t.at == s.timers[best].at and t.order < s.timers[best].order)) then
						best = i
					end
				end
				if not best then
					break
				end
				local t = table.remove(s.timers, best)
				s.now = math.max(s.now, t.at)
				t.fn()
				for _, frame in ipairs(s.ticks) do
					local tick = frame._scripts.OnUpdate
					if tick then tick(frame, 1) end
				end
				s.CheckLists("while time passes")
			end
			s.now = stop
		end
		function s.Continue()
			return Scanner.StartPageScan()
		end
		function s.ReadToTheEnd()
			local limit = s.now + 900
			while s.IsReading() and s.now < limit do
				s.Wait(1)
			end
			AssertTrue(not s.IsReading(), "the reading ends")
		end
		function s.Search(text)
			local box = s.root:SearchBoxForTests()
			box:SetText(text)
			Agio.Theme.Fields.SubmitSearch(box)
		end
		function s.Category()
			s.root:SearchBoxForTests():SetText("")
			s.root:PickCategoryForTests("b:7")
		end
		function s.ClickItem(id)
			Query.SearchItem(Api.MakeItemKey(id or 700001, 0, 0), "buy")
		end
		function s.Refresh()
			return Query.SearchItemKeys({ Api.MakeItemKey(700001, 0, 0) })
		end
		-- The real Sniper scans the weapons: its tick frame runs with the clock.
		function s.StartSniper()
			Sniper.ResetForTests()
			s.collectTicks = true
			AssertEq(Sniper.Start(), true, "the Sniper starts")
			s.collectTicks = false
		end
		-- The requests of the reading, and the browse queries of anybody else after the first `from` requests.
		function s.ReadingRequests()
			local n = 0
			for _, r in ipairs(s.sent) do n = n + (r.reading and 1 or 0) end
			return n
		end
		function s.OthersSince(from)
			local n = 0
			for i = from + 1, #s.sent do
				n = n + ((s.sent[i].kind ~= "item" and not s.sent[i].reading) and 1 or 0)
			end
			return n
		end
		function s.Purchase(sec)
			Gate.BeginPurchaseHold("commodity")
			Gate.SetBusy(true, "commodity")
			After(sec, function()
				Gate.SetBusy(false)
				Gate.EndPurchaseHold("result")
			end)
		end
		function s.Close()
			s.open, s.visit = nil, s.visit + 1
			Gate.SetAHOpen(false)
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		end
		function s.Open()
			s.open = "horde"
			Gate.SetAHOpen(true)
		end
		function s.SpendTurn()
			H.EnsureDB().meta.lastFullScanAt = _G.time()
		end
		function s.FreeTurn()
			H.EnsureDB().meta.lastFullScanAt = nil
		end
		function s.Savings()
			local n = 0
			for _ in pairs(s.saved) do n = n + 1 end
			return n
		end

		local wakeOldBuyTabs = QuietOldBuyTabs()
		local listening = true
		local ok, err = pcall(function()
			Agio.Events.Emit("AH_CLOSED")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			_G.C_AuctionHouse = ah
			_G.hooksecurefunc = function(tbl, name, fn)
				local orig = tbl[name]
				tbl[name] = function(...)
					local r = orig(...)
					fn(...)
					return r
				end
			end
			_G.C_Timer = { After = After, NewTimer = function(sec, fn)
				local t = { Cancel = function(self) self.off = true end }
				After(sec, function() if not t.off then fn() end end)
				return t
			end }
			_G.GetTime = function() return s.now end
			_G.time = function() return 1700000000 + math.floor(s.now) end
			_G.GetLocale = function() return "enUS" end
			_G.CreateFrame = function(kind)
				local f = NewWidget(kind)
				if s.collectTicks then s.ticks[#s.ticks + 1] = f end
				return f
			end
			Agio.Kit.Notify = function(message, kind)
				-- The notice of a search whose items got no answer is counted apart: it is not one of the reading.
				if message:find("did not answer for", 1, true) then
					s.told = s.told + 1
					return
				end
				s.toasts[#s.toasts + 1] = { message = message, kind = kind }
			end
			Agio.AH.GetOpenHouseKey = function() return s.open end
			Query.GetCategories = function()
				return { { id = "b:7", name = "Weapons", filters = { { classID = 7 } }, subCategories = {} } }
			end
			L.RecordFor = function(house, key, copper)
				if tonumber(key:match("^i:(%d+)")) > READING_FROM then
					AssertEq(house, "horde", "the house of the reading")
					s.saved[key], s.writes = copper, s.writes + 1
				end
				return true
			end
			H.RecordScan = function() end
			H.MarkViewed = function(key)
				if (tonumber(tostring(key):match("(%d+)")) or 0) > READING_FROM then s.viewed[key] = true end
			end
			-- The server's record says who sent each request: the sender the caller names to the query service.
			Query.Browse = function(text, filters, implicit, owner, byName)
				s.sender = owner
				local sent, why = real.browse(text, filters, implicit, owner, byName)
				s.sender = nil
				return sent, why
			end
			Query.RequestMoreBrowse = function(owner)
				s.sender = owner
				local sent, why = real.more(owner)
				s.sender = nil
				return sent, why
			end
			-- The query service watches the queries of other addons from here. At second 0: the windows keep the time of the opening
			-- (the bags that open with it do not cover Agio), and a later one would be in the future for the tests after this file.
			local clock = _G.GetTime
			_G.GetTime = function() return 0 end
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW")
			_G.GetTime = clock
			Scanner.ResetForTests()
			s.SpendTurn() -- Continue is offered only while a Full Scan has to wait
			Gate.SetStateForTests(true, false)
			Gate.ResetForTests()
			Agio.Events.On("FULL_SCAN_FINISHED", function(payload)
				if listening then s.ended[#s.ended + 1] = payload end
			end)
			-- The event hub keeps every listener: the ones of this view do nothing once the test ends, or each view would also pay for
			-- all the views before it.
			local Events = Agio.Events
			local realOn, realRegister = Events.On, Events.RegisterWoWEvent
			local function WhileOpen(register)
				return function(name, fn)
					return register(name, function(...)
						if listening then return fn(...) end
					end)
				end
			end
			Events.On, Events.RegisterWoWEvent = WhileOpen(realOn), WhileOpen(realRegister)
			local built, view = pcall(Agio.UI.BuyView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
			Events.On, Events.RegisterWoWEvent = realOn, realRegister
			s.root = assert(built and view, view)
			s.root:SelectModeForTests("categories")
			Scanner.SetOfferPageScanForTests("closed", "horde")
			if opts.names then
				Agio.PriceEngine.GetKnownItemKeys = function()
					local keys = {}
					for i = 1, 120 do keys[i] = "i:" .. (700000 + i) end
					return keys
				end
				BrowseIndex.ReadKnown = function(id)
					return (id <= 700060 and "Linen " or "Copper ") .. id, 7, 5
				end
				BrowseIndex.Invalidate("test_231")
				BrowseIndex.Get()
				s.Wait(1)
				assert(BrowseIndex.Peek(), "the index is ready")
			end
			body(s)
		end)
		pcall(Sniper.Stop, "test")
		Sniper.ResetForTests()
		if s.root then
			s.root:SelectItemForTests(nil)
			s.root:Hide()
		end
		Agio.Events.Emit("AH_CLOSED")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		listening = false
		client.list, client.results = {}, {}
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- the results are of no reading any more
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		wakeOldBuyTabs()
		Scanner.ResetForTests()
		for _, name in ipairs(globals) do
			_G[name] = saved[name]
		end
		Agio.PriceEngine.GetKnownItemKeys, BrowseIndex.ReadKnown = real.knownKeys, real.readKnown
		if opts.names then
			BrowseIndex.Invalidate("test_231_done")
		end
		Agio.Kit.Notify, Agio.AH.GetOpenHouseKey, Query.GetCategories = real.notify, real.house, real.categories
		Query.Browse, Query.RequestMoreBrowse = real.browse, real.more
		Agio.db.ahCategoryCopy = real.keep
		H.EnsureDB().meta.lastFullScanAt = real.lastFullScanAt
		L.RecordFor, H.RecordScan, H.MarkViewed = real.recordFor, real.recordScan, real.viewed
		Gate.ResetForTests()
		Gate.SetStateForTests(real.wasOpen, false)
		if not ok then
			error(err, 0)
		end
	end

	-- The one end of a reading: its event, its notice and the button say the same (rules 1, 4 and 5).
	local function AssertEnd(s, outcome, items, label)
		AssertEq(#s.ended, 1, "one end")
		AssertEq(s.ended[1].outcome, outcome, "how it ended")
		AssertEq(s.ended[1].pageScan, true, "marked as a page reading")
		AssertEq(s.ended[1].items, items, "the items it saved")
		AssertEq(s.Savings(), items, "are the ones in the house")
		AssertEq(#s.toasts, 1, "one notice: " .. tostring(s.toasts[1] and s.toasts[1].message) .. " | " .. tostring(s.toasts[2] and s.toasts[2].message))
		AssertEq(s.toasts[1].message, (FullScanStatus.FinishNotice(s.ended[1])), "the notice of that end")
		AssertTrue(s.toasts[1].message:find(tostring(items), 1, true) ~= nil, "with its number: " .. s.toasts[1].message)
		AssertEq(s.Label(), label, "the button")
	end

	Test("Page reading (#231): alone it reads the 1000 items, once each, and says how long it took", function()
		InHouse({ delay = 0.4 }, function(s)
			AssertEq(s.Continue(), true, "Continue starts it")
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			AssertEq(s.writes, HOUSE_ITEMS, "each item is saved once")
			AssertEq(#s.sent, 10, "ten requests for ten pages")
			AssertEq(s.reads, 12, "and the results are read once per page, and twice more to know whose the first one is: no list converts them")
			AssertTrue(math.abs(s.ended[1].durationSec - 4) < 0.001, "10 pages of 0.4 s: " .. s.ended[1].durationSec)
			AssertEq(s.toasts[1].message, "Page scan finished: 1000 items updated in 4s", "the notice")
			AssertEq(s.ended[1].house, "horde", "the house of the reading")
		end)
	end)

	-- The player's actions that send a browse query, each through the real caller.
	local BROWSE_ACTIONS = {
		{ name = "a text search", run = function(s) s.Search("cloth") end },
		{ name = "a category", run = function(s) s.Category() end },
		{ name = "a page of the list", run = function() Api.RequestMoreBrowseResults() end },
		{ name = "the Sniper", later = true, run = function(s) s.StartSniper() end },
		{ name = "a list refresh", run = function(s) s.Refresh() end },
		{ name = "another addon", run = function(s) s.client.SendBrowseQuery({ searchString = "cloth" }) end },
	}

	Test("Page reading (#231): any other browse query ends it at once; it saves, says so once and never starts again by itself", function()
		for _, action in ipairs(BROWSE_ACTIONS) do
			InHouse({ delay = 0.4 }, function(s)
				s.Continue()
				s.Wait(1.3)
				AssertEq(s.Savings(), 300, action.name .. ": three pages read")
				action.run(s)
				s.Wait(2)
				AssertEq(s.IsReading(), false, action.name .. ": the reading is over")
				-- The Sniper sends its first query a moment after it starts: the page on its way comes before.
				local saved = action.later and s.Savings() or 300
				AssertTrue(saved >= 300, action.name .. ": what it read is kept")
				AssertEnd(s, "cancelled", saved, "Continue")
				local requests = s.ReadingRequests()
				AssertTrue(requests <= saved / PAGE + 1, action.name .. ": no request after the one on its way")
				Sniper.Stop("test")
				s.Wait(60)
				AssertEq(s.ReadingRequests(), requests, action.name .. ": it does not start again by itself")
				AssertEnd(s, "cancelled", saved, "Continue")
				s.ended, s.toasts, s.saved = {}, {}, {}
				s.Continue()
				s.ReadToTheEnd()
				AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			end)
		end
	end)

	Test("Page reading (#231): its answers never enter the player's search, on time or late", function()
		for _, case in ipairs({ { name = "the first answer on its way", at = 0.1 }, { name = "a page on its way", at = 1.3 } }) do
			for _, delay in ipairs({ 0.4, 1.2, 6 }) do
				InHouse({ delay = delay }, function(s)
					s.Continue()
					s.Wait(case.at * delay / 0.4)
					s.Search("cloth")
					s.Wait(30) -- CheckLists runs after every event
					local name = case.name .. ", " .. delay .. " s"
					AssertEq(#s.root:GetBrowseItems(), 3, name .. ": the search has its own three items")
					AssertEq(#s.ended, 1, name .. ": one end")
					AssertEq(s.Label(), "Continue", name .. ": Continue stays")
				end)
			end
		end
	end)

	Test("Page reading (#231): the Sniper and the quick list leave its answers alone", function()
		InHouse({ delay = 4 }, function(s)
			s.Continue()
			s.Wait(0.5)
			s.StartSniper()
			for i = 1, 6 do
				_G.C_Timer.After(i * 0.1, function() end) -- the Sniper works on its frames, which run with the clock
			end
			s.Wait(1)
			AssertEq((Sniper.GetState()), "QUERYING", "the Sniper waits for its own answer")
			local asked = #s.sent
			s.Wait(2.7)
			AssertEq((Sniper.GetState()), "QUERYING", "the late first page of the reading is not that answer")
			AssertEq(#s.sent, asked, "so it asks for nothing more")
			s.Wait(1)
			AssertTrue(Sniper.GetState() ~= "QUERYING" or #s.sent > asked, "its own answer is")
		end)
		InHouse({}, function(s)
			-- A list window of its own, whose client events are kept here instead of in the hub.
			local UI, Events, handlers = Agio.UI, Agio.Events, {}
			local list, register, on = UI.QuickBuyList, Events.RegisterWoWEvent, Events.On
			Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
			Events.On = function() end
			local ok, err = pcall(function()
				assert(loadfile("Agio_AH/UI/QuickBuyList.lua"))()
				UI.QuickBuyList.Show()
			end)
			UI.QuickBuyList, Events.RegisterWoWEvent, Events.On = list, register, on
			assert(ok, err)
			local OnBrowse = handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED
			s.Continue()
			s.Wait(0.4)
			local reads = s.reads
			OnBrowse()
			AssertEq(s.reads, reads, "a page of the reading is not read by the list")
			s.Refresh()
			s.Wait(1)
			reads = s.reads
			OnBrowse()
			AssertEq(s.reads, reads + 1, "the answer of a price refresh is")
		end)
	end)

	Test("Page reading (#231): an answer of an earlier search is not taken for its first page", function()
		for _, delay in ipairs({ 0.4, 4 }) do
			InHouse({ delay = delay }, function(s)
				s.Search("cloth")
				s.Wait(0.2)
				s.Continue()
				s.ReadToTheEnd()
				AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
				AssertEq(#s.root:GetBrowseItems(), 3, "and the search has its own items")
			end)
		end
		-- The answer of that search is lost: the reading waits for it 15 s, not for ever.
		InHouse({}, function(s)
			s.lose = 1
			s.Search("cloth")
			s.Wait(0.2)
			s.Continue()
			s.Wait(14)
			AssertEq(s.ReadingRequests(), 0, "it waits while the answer can still come")
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
	end)

	Test("Page reading (#231): item clicks, a purchase and the throttle only pause it", function()
		InHouse({ delay = 0.4, throttle = 0.6 }, function(s)
			s.Continue()
			for i = 1, 10 do
				s.Wait(1.1)
				s.ClickItem(700000 + i)
			end
			s.Purchase(4)
			s.Wait(2)
			AssertEq(Scanner.GetFullScanStatus().pageScan, "paused", "it gives way to the purchase")
			AssertEq(#s.ended, 0, "ten clicks and a purchase do not end it")
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			AssertEq(s.ReadingRequests(), 10, "it went on with the same pages: none is read twice")
		end)
		-- A player's search that waits for the client goes first, then ends the reading.
		InHouse({ delay = 0.4, throttle = 0.6 }, function(s)
			s.Continue()
			s.Wait(0.5)
			s.Search("cloth")
			s.Wait(10)
			AssertEnd(s, "cancelled", 100, "Continue")
			AssertEq(#s.root:GetBrowseItems(), 3, "the search went out and has its items")
		end)
		-- A client that never gets ready again: the wait has an end.
		InHouse({}, function(s)
			s.Continue()
			s.Wait(0.4)
			local saved = s.Savings()
			s.readyAt = math.huge
			s.Wait(119)
			AssertEq(s.IsReading(), true, "it waits")
			s.Wait(20)
			AssertEnd(s, "cancelled", saved + 100, "Continue")
		end)
	end)

	Test("Page reading (#231): closing or stopping while a page waits gives one notice, with the right number", function()
		for _, case in ipairs({ { name = "close", label = "Continue" }, { name = "stop", label = "Full Scan" } }) do
			InHouse({ delay = 0.4 }, function(s)
				s.Continue()
				s.Wait(0.5)
				s.Purchase(5)
				s.Wait(1)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "paused", case.name .. ": the page waits")
				if case.name == "close" then
					s.Close()
					s.Wait(1)
					s.Open()
				else
					Scanner.StopPageScan()
				end
				s.Wait(30)
				AssertEnd(s, "cancelled", 200, case.label)
			end)
		end
	end)

	Test("Page reading (#231): Continue stays after a lost answer while the turn is spent, and says why", function()
		InHouse({}, function(s)
			s.Continue()
			s.Wait(0.7)
			s.lose = 99
			s.ReadToTheEnd()
			AssertEnd(s, "failed", s.Savings(), "Continue")
			AssertEq(s.ReadingRequests(), 3 + 3, "the lost page was asked for three times")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):match("^[^\n]+"),
				"The page scan did not reach the end. Continue will start from the first page.", "the tooltip in English")
			_G.GetLocale = function() return "esES" end
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):match("^[^\n]+"),
				"La lectura por páginas no llegó al final. Continuar empezará desde la primera página.", "and in Spanish")
			_G.GetLocale = function() return "enUS" end
			s.lose, s.ended, s.toasts, s.saved = 0, {}, {}, {}
			s.Continue()
			s.Wait(0.4)
			s.lose = 1
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
	end)

	Test("Page reading (#231): with a free turn the button is Full Scan after every unfinished end, and Stop while it reads", function()
		local ends = {
			{ name = "another search", outcome = "cancelled", run = function(s) s.Search("cloth") s.Wait(2) end },
			{ name = "the close", outcome = "cancelled", run = function(s) s.Close() s.Wait(1) s.Open() end },
			{ name = "no answer", outcome = "failed", run = function(s) s.lose = 99 s.ReadToTheEnd() end },
		}
		for _, case in ipairs(ends) do
			InHouse({}, function(s)
				s.Continue()
				s.Wait(0.7)
				s.FreeTurn()
				AssertEq(s.Label(), "Stop", case.name .. ": the reading goes on when the turn becomes free")
				local before = s.Savings()
				s.Wait(0.6)
				AssertTrue(s.Savings() > before, case.name .. ": and reads more pages")
				case.run(s)
				AssertEnd(s, case.outcome, s.Savings(), "Full Scan")
				local status = Scanner.GetFullScanStatus()
				AssertEq(FullScanStatus.ButtonLocked(status), false, case.name .. ": it takes the click")
				AssertEq(FullScanStatus.TooltipText(status):find("Continue", 1, true), nil, case.name .. ": the tooltip offers no Continue")
				AssertEq(s.toasts[1].message:find("Continue", 1, true), nil, case.name .. ": nor does the notice")
				s.SpendTurn()
				AssertEq(s.Label(), "Continue", case.name .. ": it is back only while a Full Scan has to wait again")
			end)
		end
		InHouse({}, function(s)
			s.Continue()
			s.Wait(0.7)
			s.FreeTurn()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
	end)

	Test("Page reading (#231): after a Full Scan with no answer an unfinished end keeps Continue until 15 min after that request", function()
		local ends = {
			{ name = "another search", outcome = "cancelled", run = function(s) s.Search("cloth") s.Wait(2) end, label = "Continue" },
			{ name = "the close", outcome = "cancelled", run = function(s) s.Close() s.Wait(1) s.Open() end, label = "Continue" },
			{ name = "no answer", outcome = "failed", run = function(s) s.lose = 99 s.ReadToTheEnd() end, label = "Continue" },
			{ name = "Stop", outcome = "cancelled", run = function() Scanner.StopPageScan() end, label = "Full Scan" },
			{ name = "the last page", outcome = "done", run = function(s) s.ReadToTheEnd() end, label = "Full Scan" },
			{ name = "the close, when the time is over", outcome = "cancelled", late = true, run = function(s) s.Close() s.Wait(1) s.Open() end, label = "Full Scan" },
		}
		for _, case in ipairs(ends) do
			InHouse({}, function(s)
				Scanner.ResetForTests()
				s.FreeTurn()
				local asked = s.now
				AssertEq(Scanner.StartFullScan(), true, case.name .. ": a Full Scan starts")
				s.Wait(121)
				AssertEq(s.Label(), "Continue", case.name .. ": no answer")
				if case.late then
					s.Wait(asked + 899 - s.now)
				end
				s.ended, s.toasts = {}, {}
				s.Continue()
				s.Wait(case.late and 1.5 or 0.7)
				AssertEq(s.Label(), "Stop", case.name .. ": it reads")
				case.run(s)
				AssertEnd(s, case.outcome, s.Savings(), case.label)
				s.Wait(math.max(0, asked + 901 - s.now))
				AssertEq(s.Label(), "Full Scan", case.name .. ": 15 min after the request")
			end)
		end
	end)

	Test("Page reading (#231): the lowest price of an item with several levels is the one saved, and bids are no price", function()
		local stock = Stock(READING_FROM, 600, 1000)
		for i, copper in ipairs({ 500, 90000 }) do
			stock[#stock + 1] = { itemKey = { itemID = 899999, itemLevel = i * 10, itemSuffix = 0 }, minPrice = copper, totalQuantity = 1 }
		end
		for i = 1, 398 do
			stock[#stock + 1] = { itemKey = { itemID = 890000 + i, itemLevel = 0, itemSuffix = 0 }, minPrice = 0, totalQuantity = 1 }
		end
		InHouse({ stock = stock }, function(s)
			s.Continue()
			s.ReadToTheEnd()
			AssertEnd(s, "done", 601, "Full Scan")
			AssertEq(s.saved["i:899999"], 500, "500, not 90000")
		end)
	end)

	Test("Page reading (#231): an empty house finishes, and other addons hear of no Full Scan", function()
		local Bridge = Agio.AuctionApi
		local notify, told = Bridge.NotifyUpdate, 0
		Bridge.NotifyUpdate = function() told = told + 1 end
		local ok, err = pcall(function()
			InHouse({ stock = {} }, function(s)
				s.Continue()
				s.ReadToTheEnd()
				AssertEnd(s, "empty", 0, "Full Scan")
				AssertEq(s.toasts[1].message, "Page scan finished: 0 items updated in 0s", "it does not speak of a Full Scan")
			end)
			InHouse({}, function(s)
				s.Continue()
				s.ReadToTheEnd()
			end)
			AssertEq(told, 0, "a page reading is not announced")
			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 0, durationSec = 0 })
			AssertEq(told, 1, "a Full Scan is")
		end)
		Bridge.NotifyUpdate = notify
		if not ok then
			error(err, 0)
		end
	end)

	Test("Page reading (#231): a late list ends it only when that list is really read", function()
		for _, case in ipairs({ "purchase", "close" }) do
			InHouse({}, function(s)
				s.Continue()
				s.Wait(0.4)
				s.lose = 99
				s.ReadToTheEnd()
				s.replicate = 2
				Agio.Events.FireWoWEventForTests("REPLICATE_ITEM_LIST_UPDATE")
				AssertEq(s.Label(), "Continue", case .. ": the first event of the list changes nothing")
				s.Wait(0.2)
				if case == "close" then
					s.Close()
				else
					s.Purchase(3)
				end
				s.Wait(5)
				s.Open()
				AssertEq(s.Label(), "Continue", case .. ": the list was not read, Continue stays")
			end)
		end
		InHouse({ delay = 0.4 }, function(s)
			s.Continue()
			s.Wait(0.6)
			s.replicate = 2
			Agio.Events.FireWoWEventForTests("REPLICATE_ITEM_LIST_UPDATE")
			AssertEq(s.IsReading(), true, "the reading goes on while the list settles")
			s.Wait(5)
			AssertEq(s.IsReading(), false, "the list is read: the pages end")
			AssertEq(#s.ended, 2, "one end each")
			AssertEq(s.ended[1].pageScan, true, "the page reading")
			AssertEq(s.ended[2].outcome, "done", "and the full list")
			AssertEq(s.Label(), "Full Scan", "a finished Full Scan removes Continue")
		end)
	end)

	Test("Page reading (#231): with an unknown house there is no Continue and the notice offers none", function()
		InHouse({}, function(s)
			Scanner.ResetForTests()
			Agio.History365.EnsureDB().meta.lastFullScanAt = nil
			s.open = nil
			AssertEq(Scanner.StartFullScan(), true, "a Full Scan starts")
			s.Wait(121)
			AssertEq(s.ended[1] and s.ended[1].outcome, "timeout", "no answer")
			AssertEq(s.toasts[1].message, "Full Scan: no answer in 120 s. Try again later.", "the notice")
			AssertEq(s.Label(), "Full Scan", "the button")
		end)
	end)

	Test("Page reading (#231, #258): a search with several texts and the reading leave each other their answers", function()
		for _, delay in ipairs({ 0.3, 1.5 }) do
			InHouse({ names = true, delay = delay }, function(s)
				s.Continue()
				s.Wait(delay * 2.5)
				s.SearchSeveral()
				s.Scroll(20)
				AssertEnd(s, "cancelled", 200, "Continue")
				s.AssertSeveral("the search ends the reading, " .. delay .. " s")
			end)
			InHouse({ names = true, delay = delay }, function(s)
				s.SearchOneBatch()
				s.Wait(0.1)
				s.Continue()
				AssertEq(s.ReadingRequests(), 0, "a batch waits for its answer: the reading asks nothing yet")
				s.ReadToTheEnd()
				AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
				s.AssertSeveral("the batch before the reading, " .. delay .. " s", 9, 10)
				AssertEq(s.told, 0, "no item without an answer is told")
			end)
			InHouse({ names = true, delay = delay }, function(s)
				s.SearchSeveral()
				s.Wait(0.1)
				s.Continue()
				s.Scroll(20)
				AssertEnd(s, "cancelled", 0, "Continue")
				s.AssertSeveral("the next batch ends the reading, " .. delay .. " s")
			end)
		end
	end)

	Test("Search batches (#258): a search with several texts that waits for the client is sent when it is ready, also during a reading", function()
		for _, reading in ipairs({ false, true }) do
			InHouse({ names = true, throttle = 1 }, function(s)
				if reading then s.Continue() else s.ClickItem() end
				s.Wait(0.2)
				s.SearchSeveral()
				AssertEq(Gate.HasWaitingUser(), true, "the client is not ready: the search waits")
				s.Wait(1)
				AssertEq(Gate.HasWaitingUser(), false, "and goes out as soon as it is")
				s.Scroll(20)
				s.AssertSeveral(reading and "during a reading" or "alone")
				if reading then AssertEnd(s, "cancelled", 100, "Continue") end
			end)
		end
	end)

	Test("Page reading (#231, #258): a query of another addon in the middle takes no answer and gives none", function()
		for _, gap in ipairs({ 0, 0.2, 0.6, 2 }) do
			InHouse({ names = true, delay = 1 }, function(s)
				s.OtherAddon()
				s.Wait(gap)
				s.Continue()
				s.ReadToTheEnd()
				AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			end)
			InHouse({ names = true, delay = 1 }, function(s)
				s.SearchOneBatch()
				s.Wait(gap)
				s.OtherAddon()
				s.Scroll(40)
				s.AssertSeveral("another addon after a batch, " .. gap .. " s", 9, 10)
				s.OtherAddon()
				s.Wait(gap)
				s.Continue()
				s.ReadToTheEnd()
				AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			end)
			InHouse({ names = true, delay = 1 }, function(s)
				s.Continue()
				s.Wait(1.5)
				s.SearchSeveral()
				s.Wait(gap)
				s.OtherAddon("")
				s.Scroll(40)
				AssertEnd(s, "cancelled", 100, "Continue")
				s.AssertSeveral("another addon in the middle of both, " .. gap .. " s")
			end)
		end
		-- An empty answer of another addon is no answer of the batch that waits.
		InHouse({ names = true, delay = 1 }, function(s)
			s.sameHouse, s.stock = true, {}
			s.OtherAddon("")
			s.Wait(0.1)
			s.SearchSeveral()
			s.Scroll(40)
			s.AssertSeveral("after an empty answer")
		end)
	end)

	Test("Page reading (#231, #255): the answer of a stopped Sniper, alone or with another addon, is no page", function()
		for _, other in ipairs({ false, true }) do
			for _, gap in ipairs({ 0.1, 1, 5 }) do
				InHouse({ delay = 4 }, function(s)
					s.StartSniper()
					for i = 1, 6 do _G.C_Timer.After(i * 0.1, function() end) end
					s.Wait(1)
					AssertEq((Sniper.GetState()), "QUERYING", "the Sniper asked")
					AssertEq(s.Continue(), false, "no reading starts while it scans")
					if other then s.OtherAddon() end
					Sniper.Stop("test")
					s.Wait(gap)
					s.Continue()
					s.ReadToTheEnd()
					AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
				end)
			end
		end
	end)

	Test("Page reading (#231, #258): an answer the client sends twice is no page, and an equal first page is read", function()
		InHouse({ delay = 1 }, function(s)
			s.Search("cloth")
			s.Wait(2)
			s.Continue()
			s.Wait(0.5)
			s.Repeat()
			AssertEq(s.IsReading(), true, "the search came twice: the reading still waits")
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
		InHouse({ delay = 1 }, function(s)
			s.Continue()
			s.Wait(1.2)
			s.Repeat()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			AssertEq(#s.sent, 10, "its own page that came twice is asked for once")
		end)
		InHouse({ delay = 1 }, function(s)
			s.Continue()
			s.Wait(1.2)
			s.Search("cloth")
			s.Repeat()
			s.CheckLists("its page came again after the search went out")
			s.Wait(3)
			AssertEq(#s.root:GetBrowseItems(), 3, "the search has its own items")
		end)
		-- Two queries of another addon, and the first answer comes again after more results of it: the second one is still to come.
		InHouse({ delay = 1 }, function(s)
			s.OtherAddon("")
			s.Wait(0.9)
			s.OtherAddon()
			s.Wait(0.3)
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
			s.Repeat()
			s.Continue()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
		InHouse({ delay = 1 }, function(s)
			s.sameHouse = true
			s.OtherAddon("")
			s.Wait(2)
			s.Continue()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
		end)
	end)

	Test("Page reading (#231, #258): closing the house with both on their way leaves nothing of either behind", function()
		for _, other in ipairs({ false, true }) do
			for _, order in ipairs({ "reading first", "search first" }) do
				InHouse({ names = true, delay = 2 }, function(s)
					local first, second = s.Continue, s.SearchSeveral
					if order == "search first" then first, second = second, first end
					first()
					s.Wait(0.5)
					second()
					if other then s.OtherAddon() end
					s.Wait(0.5)
					s.Close()
					AssertEq(#Query.OpenBrowses(), 0, order .. ": no question stays open")
					AssertEq(Query.IsBrowseSettled(), true, order .. ": and no answer is waited for")
					s.Wait(1)
					s.Open()
					AssertEnd(s, "cancelled", 0, "Continue")
					s.Wait(30)
					AssertEq(#s.ended, 1, order .. ": one end")
					s.SearchSeveral()
					s.Scroll(20)
					s.AssertSeveral(order .. ": a new search")
					s.ended, s.toasts, s.saved = {}, {}, {}
					s.Continue()
					s.ReadToTheEnd()
					AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
				end)
			end
		end
	end)

	-- Many orders of player actions during readings, with fixed seeds: whatever the player does, rules 1 to 5 hold. The server
	-- changes its delay, throttles and loses answers. CheckLists (rule 3) runs after every event.
	-- `others`: the orders also have searches with several texts, the Sniper, queries of other addons and answers that come twice.
	local function PlayOrders(runs, others)
		local seed
		local function Random(n)
			seed = (seed * 16807) % 2147483647
			return seed % n + 1
		end
		local outcomes = {}
		for run = 1, runs do
			seed = run * 7919
			local trace = {}
			local ok, err = pcall(InHouse, { names = others, delay = ({ 0.1, 0.4, 1.5, 4 })[Random(4)], throttle = ({ 0, 0, 0.3, 1 })[Random(4)] }, function(s)
				local readings = 0
				local stopped, free = false, false
				-- Checks the end of a reading, or that it is still the only owner of the browse results.
				local function Check()
					if s.IsReading() then
						AssertEq(#s.ended, 0, "no notice while it reads")
						AssertEq(s.Label(), "Stop", "the button while it reads")
						AssertEq(s.OthersSince(s.startIndex), 0, "it reads only while nobody else browses (rule 1)")
						return
					end
					if readings == 0 then
						return
					end
					local outcome = s.ended[1] and s.ended[1].outcome or "none"
					local finished = outcome == "done"
					outcomes[outcome] = (outcomes[outcome] or 0) + 1
					AssertEnd(s, outcome, s.Savings(), (finished or stopped or free) and "Full Scan" or "Continue")
					if finished then
						AssertEq(s.Savings(), HOUSE_ITEMS, "finished means every item (rule 4)")
						AssertEq(s.OthersSince(s.startIndex), 0, "and nobody else browsed")
					end
					local requests = s.ReadingRequests()
					s.Wait(20)
					AssertEq(s.ReadingRequests(), requests, "it never starts again by itself (rule 1)")
					AssertEq(#s.ended, 1, "nor says it twice (rule 5)")
					readings = 0
				end
				local actions = {
					{ "search", function() s.Search("cloth") end },
					{ "category", function() s.Category() end },
					{ "refresh", function() s.Refresh() end },
					{ "more", function() Query.RequestMoreBrowse() end },
					{ "item", function() s.ClickItem(700000 + Random(9)) end },
					{ "item", function() s.ClickItem(700000 + Random(9)) end },
					{ "item", function() s.ClickItem(700000 + Random(9)) end },
					{ "buy", function() s.Purchase(Random(4)) end },
					{ "buy", function() s.Purchase(Random(4)) end },
					{ "lose", function() s.lose = 1 end },
					{ "outage", function() s.lose = 4 end },
					{ "close", function() s.Close() s.Wait(1) s.Open() end },
					{ "turn", function()
						free = not free
						if free then s.FreeTurn() else s.SpendTurn() end
					end },
					{ "stop", function() if s.IsReading() then stopped = true Scanner.StopPageScan() end end },
				}
				local sniping = false
				if others then
					for _, action in ipairs({
						{ "several", function() s.SearchSeveral() end },
						{ "scroll", function() s.root:BrowseLoadStateForTests().wheel(nil, -1000) end },
						{ "addon", function() s.OtherAddon() end },
						{ "addon", function() s.OtherAddon("") end },
						{ "twice", function() if s.open and s.lastEvent == "new" then s.Repeat() end end },
						{ "sniper", function()
							sniping = not sniping
							if sniping then s.StartSniper() else Sniper.Stop("test") end
						end },
					}) do
						actions[#actions + 1] = action
					end
				end
				for _ = 1, 14 do
					if not s.IsReading() and readings == 0 and not sniping and Random(2) == 1 then
						s.SpendTurn()
						free = false
						if s.Label() ~= "Continue" then
							Scanner.SetOfferPageScanForTests("closed", "horde")
						end
						s.ended, s.toasts, s.saved, stopped, s.startIndex = {}, {}, {}, false, #s.sent
						AssertEq(s.Continue(), true, "Continue starts")
						trace[#trace + 1] = "Continue"
						readings = 1
					end
					local wait = Random(30) / 10
					trace[#trace + 1] = wait .. "s"
					s.Wait(wait)
					Check()
					if Random(3) > 1 then
						local action = actions[Random(#actions)]
						trace[#trace + 1] = action[1]
						action[2]()
						Check()
					end
				end
				s.ReadToTheEnd()
				Check()
			end)
			if not ok then
				error("run " .. run .. " (" .. table.concat(trace, " ") .. "): " .. tostring(err), 0)
			end
		end
		AssertTrue((outcomes.done or 0) >= 10 and (outcomes.cancelled or 0) >= 10 and (outcomes.failed or 0) >= 1,
			"the orders reach every kind of end: " .. tostring(outcomes.done) .. " finished, " .. tostring(outcomes.cancelled)
			.. " ended before, " .. tostring(outcomes.failed) .. " with no answer")
	end

	Test("Page reading (#231): 150 orders of player actions keep the five rules", function()
		PlayOrders(150, false)
	end)

	Test("Page reading (#231, #258): 80 orders with the Sniper, several texts, other addons and repeated answers keep them too", function()
		PlayOrders(80, true)
	end)

	Test("Page reading (#231): after a finished reading, a repeated category answer and a late search keep all their rows", function()
		-- Case 1: category with >100 rows (250) and a repeated answer event after a finished reading.
		InHouse({ delay = 0.4 }, function(s)
			s.Continue()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			AssertEq(rawget(_G, "pageScanLast"), nil, "no global pageScanLast after a reading")
			s.Category()
			s.Wait(0.5)
			AssertEq(#s.root:GetBrowseItems(), 100, "first page of the category")
			s.Repeat()
			s.Scroll(10)
			AssertEq(#s.root:GetBrowseItems(), 250, "the category gets all 250 rows after a repeated event")
		end)
		-- Case 2: a search whose answer arrives after 15 s (BROWSE_LOST_SEC) after a finished reading.
		InHouse({ delay = 16 }, function(s)
			s.Continue()
			s.ReadToTheEnd()
			AssertEnd(s, "done", HOUSE_ITEMS, "Full Scan")
			AssertEq(rawget(_G, "pageScanLast"), nil, "no global pageScanLast after a reading")
			s.Search("cloth")
			s.Wait(20)
			AssertEq(#s.root:GetBrowseItems(), 3, "the late search keeps its 3 rows")
		end)
	end)

	Test("Page reading (#231): an empty Full Scan after a cut scan clears the unfinished closed state", function()
		InHouse({ delay = 0.4 }, function(s)
			Scanner.ResetForTests()
			s.FreeTurn()
			s.replicate = 0
			local realCanRead, realReplicate = Api.CanReadReplicated, Api.ReplicateItems
			Api.CanReadReplicated = function() return true end
			Api.ReplicateItems = function() return true end
			local ok, err = pcall(function()
				-- First scan is cut when the Auction House closes before the list arrives.
				AssertEq(Scanner.StartFullScan(), true, "first Full Scan starts")
				s.Wait(1)
				s.Close()
				s.Open()
				local stCut = Scanner.GetFullScanStatus()
				AssertEq(stCut.unfinished, "closed", "first scan leaves unfinished=closed")
				AssertEq(stCut.offerPageScan, true, "Continue is offered while the turn is spent")
				AssertEq(s.Label(), "Continue", "button says Continue")

				-- Turn becomes free; a new Full Scan is sent and answered with an empty readable list (0 rows).
				s.FreeTurn()
				s.ended, s.toasts = {}, {}
				AssertEq(Scanner.StartFullScan(), true, "second Full Scan starts")
				Agio.Events.FireWoWEventForTests("REPLICATE_ITEM_LIST_UPDATE")
				s.Wait(121)

				AssertEq(s.ended[1] and s.ended[1].outcome, "empty", "second scan finishes as empty")
				local stEmpty = Scanner.GetFullScanStatus()
				AssertEq(stEmpty.unfinished, nil, "empty Full Scan clears the earlier closed state")
				AssertEq(stEmpty.offerPageScan, false, "Continue is not offered after an empty scan")
				AssertEq(s.Label(), "Full Scan", "button shows Full Scan, not Continue")
				AssertEq(FullScanStatus.TooltipText(stEmpty):find("closed", 1, true), nil, "tooltip does not blame closing the house")
			end)
			Api.CanReadReplicated, Api.ReplicateItems = realCanRead, realReplicate
			if not ok then
				error(err, 0)
			end
		end)
	end)
end
