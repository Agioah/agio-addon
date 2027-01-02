-- Offline tests for the Auction House browsing retry and the undercut scan resume (ah-browse-retry-and-chart-days).
-- The Buy view and the Auctions view run against a fake client: C_AuctionHouse (the send functions and the readiness
-- flag), the Kit toasts and modals and Agio.Log are captured, and C_Timer.After is counted, never run. Loaded by
-- tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		return src
	end

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	-- ---------------------------------------------------------------------------
	-- Fake client and captures (reset by every test through Begin)
	-- ---------------------------------------------------------------------------
	local client = nil
	local offersReader = nil
	local captured = nil
	local loading = nil
	local realTimer, realLocale, realCreateFrame = _G.C_Timer, _G.GetLocale, _G.CreateFrame
	local beginCreateFrame = nil -- the CreateFrame of the test before Begin, put back by End
	-- The auctions rows are created when the list renders (after the view is built), so the frame factory stays on.
	_G.CreateFrame = function(kind) return NewWidget(kind) end
	local realNotify, realModal = Agio.Kit.Notify, Agio.Kit.ShowModal
	local realLog = Agio.Log
	-- The provider's answer to "has sales data" (Agio.PriceEngine.HasSalesData): yes unless a test says otherwise.
	local salesStub = { answer = true, byHouse = nil, real = nil }
	-- The gate's safety deadline reads GetTime: the tests move this clock by hand (Advance), never the real time.
	local realGetTime = _G.GetTime
	local clock = 1000
	local function Advance(sec)
		clock = clock + sec
	end

	-- Runs every zero-second C_Timer.After queued by the Buy list while stepping a browse answer.
	local function RunZeroTimers()
		local runs = 0
		local ran = true
		while ran and runs < 400 do
			ran = false
			for i = 1, #client.afters do
				local t = client.afters[i]
				if t.sec == 0 and not t.ran then
					t.ran = true
					t.fn()
					runs = runs + 1
					ran = true
					break
				end
			end
		end
	end

	-- Fakes one full browse answer (GetBrowseItems and the stepped Begin/Step/End session). BuyView captures StepBrowseAnswer
	-- and EndBrowseAnswer when the query is sent, so callers that send a query should call this before OnEnterPressed.
	local function StubBrowseAnswer(entries)
		local Q = Agio.AH.Query
		local current = entries
		local prevGet, prevBegin, prevStep, prevEnd = Q.GetBrowseItems, Q.BeginBrowseAnswer, Q.StepBrowseAnswer, Q.EndBrowseAnswer
		Q.GetBrowseItems = function() return current end
		Q.BeginBrowseAnswer = function() return { raw = {}, items = current, full = true } end
		Q.StepBrowseAnswer = function() return true end
		Q.EndBrowseAnswer = function(s) return s.items end
		return function()
			Q.GetBrowseItems, Q.BeginBrowseAnswer, Q.StepBrowseAnswer, Q.EndBrowseAnswer = prevGet, prevBegin, prevStep, prevEnd
		end, function(nextEntries)
			current = nextEntries
		end
	end

	local function FireBrowseAnswer(handler, entries)
		local restore = StubBrowseAnswer(entries)
		local ok, err = pcall(function()
			handler()
			RunZeroTimers()
		end)
		restore()
		if not ok then error(err, 0) end
	end

	_G.C_Timer = {
		After = function(sec, fn)
			-- The gate's safety poll is the one timer a parked request arms; every other timer counts as a timer.
			if sec ~= Agio.AH.Gate.PARK_POLL_SECONDS then
				client.timers = client.timers + 1
			end
			client.afters[#client.afters + 1] = { sec = sec, fn = fn }
		end,
		NewTimer = function(sec, fn)
			client.timers = client.timers + 1
			local handle = { sec = sec, fn = fn }
			handle.Cancel = function(self) self.cancelled = true end
			client.watchdogs[#client.watchdogs + 1] = handle
			return handle
		end,
	}
	_G.GetLocale = function() return "enUS" end

	Agio.Events.On("AH_LOADING_STATE", function(active, text)
		if loading then
			loading[#loading + 1] = { active = active, text = text }
		end
	end)

	-- Debug mode (debugLogEnabled, the switch of the search timing's drawn line) is on between Begin and End and restored by
	-- End. Written to the saved table: Config.Set would write its own log line into the captured events.
	local savedDebugMode = nil

	local function Begin(ready)
		if not Agio.db then
			Agio.Config.Init()
		end
		savedDebugMode = Agio.db.debugLogEnabled
		Agio.db.debugLogEnabled = true
		-- Views left over from earlier tests drop their parked queries before this test starts.
		Agio.Events.Emit("AH_CLOSED")
		-- The window is open for the test (AUCTION_HOUSE_SHOW in the game): queries are sent only while it is.
		Agio.AH.Gate.SetAHOpen(true)
		client = { ready = ready ~= false, sent = {}, timers = 0, watchdogs = {}, afters = {}, owned = 0 }
		offersReader = nil
		captured = { toasts = {}, modals = 0, events = {} }
		loading = {}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return client.ready end,
			SendSearchQuery = function(itemKey) client.sent[#client.sent + 1] = { kind = "search", itemKey = itemKey } end,
			SendBrowseQuery = function(query) client.sent[#client.sent + 1] = { kind = "browse", query = query } end,
			QueryOwnedAuctions = function() client.owned = client.owned + 1 return true end,
		}
		Agio.Kit.Notify = function(message, kind) captured.toasts[#captured.toasts + 1] = { message = message, kind = kind } end
		Agio.Kit.ShowModal = function() captured.modals = captured.modals + 1 end
		Agio.Log = function(level, _, evt, msg, data)
			captured.events[#captured.events + 1] = { level = level, evt = evt, msg = tostring(msg or ""), data = data or {} }
		end
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Gate.ResetForTests()
		_G.GetTime = function() return clock end
		-- The Buy tree's first row is always drawn, so the frame factory stays on for the whole test (the file restores the
		-- client's own CreateFrame at load time, when no test runs).
		beginCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		salesStub.answer = true
		salesStub.byHouse = nil
		salesStub.real = Agio.PriceEngine.HasSalesData
		Agio.PriceEngine.HasSalesData = function(_, houseKey)
			if salesStub.byHouse then
				return salesStub.byHouse[houseKey or "own"] == true
			end
			return salesStub.answer
		end
	end

	local function End()
		Agio.Events.Emit("AH_CLOSED")
		Agio.db.debugLogEnabled = savedDebugMode
		_G.GetTime = realGetTime
		_G.CreateFrame = beginCreateFrame
		Agio.PriceEngine.HasSalesData = salesStub.real
		Agio.Kit.Notify, Agio.Kit.ShowModal, Agio.Log = realNotify, realModal, realLog
	end

	local function Events(evt)
		local out = {}
		for i = 1, #captured.events do
			if captured.events[i].evt == evt then out[#out + 1] = captured.events[i] end
		end
		return out
	end

	local function Count(evt)
		return #Events(evt)
	end

	local function Last(evt)
		local list = Events(evt)
		return list[#list]
	end

	-- Runs fn; the Buy view and the Auctions view are built with stubbed Theme buttons so they can be driven.
	local function Build(factory)
		local prevCreateFrame, prevButton, prevEdit = _G.CreateFrame, Agio.Theme.Button.Create, Agio.Theme.Fields.CreateEditBox
		local prevSearch = Agio.Theme.Fields.CreateSearchBox
		local buttons, edits = {}, {}
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = prevButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				buttons[#buttons + 1] = b
			end
			return b
		end
		Agio.Theme.Fields.CreateEditBox = function(...)
			local e = prevEdit(...)
			if type(e) == "table" then edits[#edits + 1] = e end
			return e
		end
		Agio.Theme.Fields.CreateSearchBox = function(...)
			local e = prevSearch(...)
			if type(e) == "table" then edits[#edits + 1] = e end
			return e
		end
		local ok, result = pcall(factory)
		_G.CreateFrame, Agio.Theme.Button.Create, Agio.Theme.Fields.CreateEditBox = prevCreateFrame, prevButton, prevEdit
		Agio.Theme.Fields.CreateSearchBox = prevSearch
		if not ok then error(result, 0) end
		return result, buttons, edits
	end

	-- The Buy view in Categories: the mode whose browsing queries these tests drive. Favorites sends only its own price
	-- refresh (the key search tested at the end of this file), so Categories is the mode that parks browse queries.
	local function BuildBuy()
		local root, buttons, edits = Build(function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		end)
		for i = 1, #buttons do
			if buttons[i]._testLabel == "Categories" or buttons[i]._testLabel == "Categorías" then
				buttons[i]:GetScript("OnClick")()
				break
			end
		end
		return root, buttons, edits
	end

	-- Enter in the search box runs TriggerLiveSearch (the player's query), a browse query in Categories.
	local function PressEnter(edits, text)
		local search = edits[1]
		search:SetText(text or "lino")
		search:GetScript("OnEnterPressed")(search)
	end

	-- ---------------------------------------------------------------------------
	-- Buy tab: browsing queries (T1 to T11, T13 to T17, T20)
	-- ---------------------------------------------------------------------------
	Test("T1 Throttled browse: refused by the gate, parked silently with the waiting label and no timer", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		local afterBefore = #client.afters
		local watchdogsBefore = #client.watchdogs
		PressEnter(edits)
		AssertEq(#client.sent, 0, "nothing is sent while throttled")
		AssertEq(#captured.toasts, 0, "no toast")
		AssertEq(captured.modals, 0, "no modal")
		AssertEq(Count("request.refused"), 1, "the gate logs its refusal once")
		AssertEq(Count("browse.parked"), 1, "one browse.parked")
		AssertEq(Last("browse.parked").data.reason, "throttled", "parked with reason throttled")
		local label = loading[#loading]
		AssertEq(label.active, true, "the waiting label is on")
		AssertEq(label.text, "Waiting for the auction house to be ready...", "the en waiting label")
		-- Parking arms no delay/retry timer (only the gate's 0.25 s poll; a 0 s frame yield from KnownBrowse may run when alone).
		local delayTimers = 0
		for i = afterBefore + 1, #client.afters do
			local sec = client.afters[i].sec
			if sec ~= 0 and sec ~= Agio.AH.Gate.PARK_POLL_SECONDS then
				delayTimers = delayTimers + 1
			end
		end
		AssertEq(delayTimers, 0, "parking arms no timer")
		AssertEq(#client.watchdogs, watchdogsBefore, "parking arms no watchdog")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T2 Busy browse: a purchase in flight parks the query with reason busy, no toast", function()
		Begin(true)
		local root, _, edits = BuildBuy()
		Agio.AH.Gate.SetStateForTests(nil, true)
		PressEnter(edits)
		AssertEq(#client.sent, 0, "nothing is sent while busy")
		AssertEq(Last("browse.parked").data.reason, "busy", "parked with reason busy")
		AssertEq(#captured.toasts, 0, "no toast for a parked browse")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T3 Retry on readiness: the same query is sent once, logged as sent, and the slot is empty", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "one send on readiness")
		AssertEq(client.sent[1].kind, "browse", "the same request kind")
		local retry = Last("browse.retry")
		AssertEq(retry.data.outcome, "sent", "outcome sent")
		AssertEq(retry.data.attempts, 1, "one refusal before the retry")
		AssertTrue(retry.data.waitedSec >= 0, "waitedSec is measured")
		AssertEq(loading[#loading].text, "Searching...", "the query's own loading label after the retry")
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "T7: a second readiness event sends nothing, the slot is empty")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T4 Still throttled at readiness: nothing is sent, attempts is 2, no timer is armed", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		local before = client.timers
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "still nothing sent")
		local retry = Last("browse.retry")
		AssertEq(retry.data.outcome, "refused", "outcome refused")
		AssertEq(retry.data.attempts, 2, "attempts is 2")
		AssertEq(retry.data.reason, "throttled", "reason kept")
		AssertEq(client.timers, before, "no timer while parked")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T5 No timer across the whole path: park, refused readiness, accepted readiness", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		local before = client.timers
		PressEnter(edits)
		AssertEq(client.timers, before, "parking arms no C_Timer")
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(client.timers, before, "a refused retry arms no C_Timer")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "the accepted retry sent the query")
		AssertEq(client.timers, before + 1, "the accepted retry arms one C_Timer: the wait for the answer")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T6 Latest only: a new query replaces the parked one, and only the newest is sent", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits, "first")
		PressEnter(edits, "lino")
		AssertEq(Last("browse.retry.cancelled").data.reason, "query_changed", "the first query is dropped with query_changed")
		AssertEq(Count("browse.parked"), 2, "the second query is parked on its own")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "exactly one send on readiness")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T8 Tab change: CancelParkedQuery drops the parked query and a later readiness sends nothing", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		root:CancelParkedQuery("tab_changed")
		AssertEq(Last("browse.retry.cancelled").data.reason, "tab_changed", "logged with tab_changed")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is sent after the tab change")
		End()
	end)

	Test("T9 AH closed: AH_CLOSED drops the parked query, and a later readiness sends nothing", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		Agio.Events.Emit("AH_CLOSED")
		AssertEq(Last("browse.retry.cancelled").data.reason, "ah_closed", "logged with ah_closed")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is sent when the Auction House opens again")
		End()
	end)

	Test("T11 Logging counts: one park, two refused readiness events and one accepted retry", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		Agio.Events.Emit("AH_THROTTLE_READY")
		Agio.Events.Emit("AH_THROTTLE_READY")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(Count("browse.parked"), 1, "one browse.parked")
		local refused = 0
		for _, e in ipairs(Events("browse.retry")) do
			if e.data.outcome == "refused" then
				refused = refused + 1
				AssertTrue(e.data.reason ~= nil, "a refused retry carries its reason")
			end
			AssertEq(e.data.kind, "browse", "each retry carries its kind")
			AssertTrue(e.data.itemKey == nil and e.data.name == nil, "no item name or key is logged")
		end
		AssertEq(refused, 2, "two refused retries")
		AssertEq(Count("browse.retry"), 3, "three retry lines in all")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T13 The first search of an empty list is the player's request: throttled it is parked, sent once on readiness, no toast", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		edits[1]:SetText("lino")
		-- With the index not built yet the view puts the first search off by one frame: here the index is ready.
		local index = Agio.MODULES.BrowseIndex
		local isBuilt = index.IsBuilt
		index.IsBuilt = function() return true end
		local ok, err = pcall(root.Refresh, root)
		index.IsBuilt = isBuilt
		AssertTrue(ok, tostring(err))
		AssertEq(#captured.toasts, 0, "no toast while the client is throttled")
		AssertEq(captured.modals, 0, "no modal")
		AssertEq(Last("browse.parked").data.kind, "browse", "held as the player's browse query")
		AssertEq(Last("browse.parked").data.reason, "throttled", "by the throttle")
		AssertEq(#client.sent, 0, "nothing sent while throttled")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "sent once on readiness")
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "nothing is sent again")
		End()
	end)

	Test("T15 Other refusals are not parked: a failed request shows the call_failed toast and parks nothing", function()
		Begin(true)
		local root, _, edits = BuildBuy()
		_G.C_AuctionHouse.SendBrowseQuery = function() error("request failed") end
		PressEnter(edits)
		AssertEq(Count("browse.parked"), 0, "nothing parked")
		AssertEq(#captured.toasts, 1, "one toast")
		AssertEq(captured.toasts[1].kind, "error", "call_failed is an error toast")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is retried")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("T16 Waiting label follows the client language and is cleared by the cancellation", function()
		_G.GetLocale = function() return "esES" end
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		AssertEq(loading[#loading].text, "Esperando a que la casa de subastas esté lista...", "the es waiting label")
		root:CancelParkedQuery("tab_changed")
		AssertEq(loading[#loading].active, false, "the label is cleared by the cancellation")
		End()
		_G.GetLocale = function() return "enUS" end
	end)

	Test("T17 i18n: the browsing and undercut labels have es and en, no voseo, and materials keeps one %d", function()
		local keys = { "browse_waiting", "loading_search", "loading_list", "loading_offers", "loading_reagent", "loading_materials" }
		for _, locale in ipairs({ "esES", "enUS" }) do
			_G.GetLocale = function() return locale end
			for _, key in ipairs(keys) do
				local text = Agio.Strings.T("ah", key, 3)
				AssertTrue(type(text) == "string" and text ~= "" and text ~= key, key .. " has text in " .. locale)
				if locale == "esES" then
					AssertTrue(not text:find("podés", 1, true) and not text:find("elegí", 1, true)
						and not text:find("tenés", 1, true) and not text:find("%f[%a]vos%f[%A]") and not text:find("%f[%a]sos%f[%A]"),
						key .. " has no voseo")
				end
			end
			AssertTrue(Agio.Strings.T("ah", "loading_materials", 3):find("3", 1, true) ~= nil, "loading_materials takes its count")
		end
		_G.GetLocale = function() return "enUS" end
	end)

	Test("T18 Event ownership: the Buy view does not register the client event; the core registers it and emits AH_THROTTLE_READY", function()
		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		local core = ReadSource("Agio_AH/Modules/Services/AuctionBuyService.lua")
		AssertEq(buy:find("RegisterWoWEvent(\"AUCTION_HOUSE_THROTTLED_SYSTEM_READY\"", 1, true), nil, "the Buy view registers nothing for it")
		AssertTrue(core:find("RegisterWoWEvent(\"AUCTION_HOUSE_THROTTLED_SYSTEM_READY\"", 1, true) ~= nil, "the core registers the client event")
		AssertTrue(core:find("Agio.Events.Emit(\"AH_THROTTLE_READY\")", 1, true) ~= nil, "the core emits AH_THROTTLE_READY")
		AssertTrue(core:find("Agio.Events.Emit(\"AH_CLOSED\")", 1, true) ~= nil, "OnAHClosed emits AH_CLOSED")
	end)

	Test("T19 Kit comment: the refusal texts are shown as toasts, the old modal wording is gone", function()
		local kit = ReadSource("Agio/UI/Kit.lua")
		AssertEq(kit:find("never as a toast", 1, true), nil, "the stale comment is corrected")
	end)

	Test("T20 Retry uses the gate: while busy the retry is refused and the slot is kept", function()
		Begin(false)
		local root, _, edits = BuildBuy()
		PressEnter(edits)
		client.ready = true
		Agio.AH.Gate.SetStateForTests(nil, true)
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "no bypass of the gate while busy")
		AssertEq(Last("browse.retry").data.reason, "busy", "refused with busy")
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "sent once the purchase is over and the client is ready")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	-- ---------------------------------------------------------------------------
	-- No retry for anything else (P-group, source level: the other paths never park)
	-- ---------------------------------------------------------------------------
	Test("P5 Sniper and the other AH modules never subscribe to the throttle readiness", function()
		local sniper = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local owned = ReadSource("Agio_AH/Modules/OwnedAuctions.lua")
		AssertEq(sniper:find("AH_THROTTLE_READY", 1, true), nil, "the Sniper does not retry")
		-- The Sell tab parks its navigation search in the gate's one slot (owner decision 2026-11-24): the gate sends it on
		-- readiness, the view never resends on its own, and a posting is never resent.
		AssertEq(sell:find('Agio.Events.On("AH_THROTTLE_READY"', 1, true), nil, "the Sell tab does not resend: the gate does")
		AssertTrue(sell:find('Agio.AH.Gate.ParkUser("search"', 1, true) ~= nil, "the Sell search is parked in the gate's slot")
		local sendParked = sell:match("local function ParkSearch%(itemKey, trigger, reason%)(.-)\n\tend\n")
		AssertTrue(sendParked ~= nil and sendParked:find("Agio.AH.Query.SearchItem", 1, true) ~= nil, "the parked send is a search")
		AssertEq(sendParked:find("PostFromBag", 1, true), nil, "postings are never retried")
		AssertEq(owned:find("AH_THROTTLE_READY", 1, true), nil, "cancellations are never retried")
	end)

	Test("Lists load from the cache: a Sell row picks itself without an Auction House query, and the row shows its price", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local body = sell:match("local function SelectBagItem%(it, cause%)(.-)\n\tend\n")
		AssertTrue(body ~= nil, "SelectBagItem is read")
		AssertTrue(body:find("RequestListing(picked, cause)", 1, true) ~= nil, "every pick goes through the listing rule")
		AssertTrue(sell:find("local function RequestListing(item, cause)", 1, true) ~= nil, "the listing rule is one function")
		AssertTrue(sell:find('if cause == "show" then', 1, true) ~= nil, "a shown selection is searched only when it was never listed")
		AssertTrue(sell:find("row._price:SetText(", 1, true) ~= nil, "each bag row writes its reference price")
		AssertTrue(sell:find('row._name:SetPoint("RIGHT", row._price, "LEFT", -8, 0)', 1, true) ~= nil,
			"the name stops before the price")
	end)

	Test("NPC-pays-more publish: the second click posts synchronously through PostNow; a busy or throttled bridge refuses at once", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local post = sell:match("local function PostNow%(item, duration, unit, qty, clickAt%)(.-)\n\tend\n")
		AssertTrue(post ~= nil, "PostNow is read")
		AssertTrue(post:find("if PostInFlight() then", 1, true) ~= nil, "a busy bridge or a pending posting refuses at once")
		-- The posting goes through the one door (Post.Submit); the door reaches the client through PostFromBag, whose gate decides.
		AssertTrue(post:find("Agio.AH.Post.Submit({", 1, true) ~= nil,
			"the posting goes through the door, and the bridge's own gate decides throttled or busy")
		AssertEq(post:find("C_Timer", 1, true), nil, "nothing waits and retries")
		AssertEq(sell:find("askConfirm", 1, true), nil, "no modal: the NPC-pays-more warning arms Publicar, its second click posts")
	end)

	-- ---------------------------------------------------------------------------
	-- Undercut scan (U-group): AuctionsView with the real UndercutScan module and a fake client
	-- ---------------------------------------------------------------------------
	local handlers = nil

	-- The owned auctions and the offers of the scan are read from these stubs during the whole test.
	local ownedRows = {}
	local realOwned, realOffers = Agio.AH.Query.GetOwnedList, Agio.AH.Query.GetSearchOffers
	Agio.AH.Query.GetOwnedList = function() return ownedRows end
	Agio.AH.Query.GetSearchOffers = function(key, isCommodity)
		if offersReader then
			return offersReader(key, isCommodity)
		end
		return { { price = 90 } }, false
	end

	local function BuildAuctions(rows)
		handlers = {}
		ownedRows = rows
		local prevRegister = Agio.Events.RegisterWoWEvent
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		local ok, root, buttons = pcall(Build, function()
			return Agio.UI.AuctionsView.Create(NewWidget("Frame"))
		end)
		Agio.Events.RegisterWoWEvent = prevRegister
		if not ok then error(root, 0) end
		root:Show()
		local scanBtn
		for i = 1, #buttons do
			if buttons[i]._testLabel == "Undercuts" then scanBtn = buttons[i] end
		end
		return root, scanBtn
	end

	local function Rows()
		local out = {}
		for i = 1, 3 do
			out[i] = { id = i, itemKey = { itemID = 1000 + i, itemLevel = 0, itemSuffix = 0 }, name = "Item " .. i, quantity = 1, unitPrice = 100, status = "active" }
		end
		return out
	end

	local function SentItemIds()
		local ids = {}
		for i = 1, #client.sent do
			ids[#ids + 1] = client.sent[i].itemKey and client.sent[i].itemKey.itemID or 0
		end
		return ids
	end

	Test("U1 Throttled step: parked silently, no toast, the scan stays active, nothing is sent", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		AssertEq(#client.sent, 0, "nothing sent while throttled")
		AssertEq(#captured.toasts, 0, "no toast")
		AssertEq(captured.modals, 0, "no modal")
		AssertEq(Last("undercut.parked").data.idx, 1, "the first item is parked")
		AssertEq(Last("undercut.parked").data.reason, "throttled", "reason throttled")
		AssertEq(scanBtn._label:GetText(), "Stop", "the scan button still shows the scan as running")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U2 Busy step: the same as U1 with reason busy", function()
		Begin(true)
		Agio.AH.Gate.SetStateForTests(nil, true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		AssertEq(Last("undercut.parked").data.reason, "busy", "parked with reason busy")
		AssertEq(#captured.toasts, 0, "no toast")
		AssertEq(scanBtn._label:GetText(), "Stop", "the scan stays active")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U7 View hidden or AH closed while parked: the step is dropped silently with its reason", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		root:GetScript("OnHide")()
		AssertEq(Last("undercut.retry.cancelled").data.reason, "view_hidden", "a hidden view drops the step")
		AssertEq(#captured.toasts, 0, "no toast")
		local root2, scanBtn2 = BuildAuctions(Rows())
		scanBtn2:GetScript("OnClick")()
		Agio.Events.Emit("AH_CLOSED")
		AssertEq(Last("undercut.retry.cancelled").data.reason, "ah_closed", "an AH close drops the step")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is sent afterwards")
		root2:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U3 Resume: the parked item is sent once, Scan.Next is not called again, and the scan continues from its result", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		local scan = root:GetScan()
		scanBtn:GetScript("OnClick")()
		local idxParked = scan.idx
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 1, "the parked item is sent once")
		AssertEq(client.sent[1].itemKey.itemID, 1001, "the same item")
		AssertEq(scan.idx, idxParked, "no item is skipped or repeated by Scan.Next")
		AssertEq(Count("undercut.retry"), 1, "one undercut.retry line")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(#client.sent, 2, "the result sends the next item at once")
		AssertEq(client.sent[2].itemKey.itemID, 1002, "the item after the parked one")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U4 Still refused at readiness: nothing is sent, attempts is 2, no timer is created", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		local before = client.timers
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing sent")
		AssertEq(Last("undercut.retry").data.attempts, 2, "attempts is 2")
		AssertEq(Last("undercut.retry").data.outcome, "refused", "outcome refused")
		AssertEq(client.timers, before, "no timer while parked")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U5 Scan button while parked: the scan stops silently and a later readiness sends nothing", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		scanBtn:GetScript("OnClick")()
		AssertEq(scanBtn._label:GetText(), "Undercuts", "the button returns to Undercuts")
		AssertEq(Last("undercut.retry.cancelled").data.reason, "scan_stopped", "cancelled by the stop button")
		AssertEq(#captured.toasts, 0, "no toast")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is sent on readiness")
		End()
	end)

	Test("U6 Leaving the tab while parked drops the step silently; coming back does not resume it", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		root:CancelParkedQuery("tab_changed")
		AssertEq(Last("undercut.retry.cancelled").data.reason, "tab_changed", "logged with tab_changed")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "a later readiness sends nothing")
		End()
	end)

	Test("U8 call_failed: the scan stops with one error toast and nothing is parked", function()
		Begin(true)
		_G.C_AuctionHouse.SendSearchQuery = function() error("request failed") end
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		AssertEq(#captured.toasts, 1, "one toast")
		AssertEq(captured.toasts[1].kind, "error", "an error toast")
		AssertEq(scanBtn._label:GetText(), "Undercuts", "the scan stopped")
		AssertEq(Count("undercut.parked"), 0, "nothing parked")
		client.ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#client.sent, 0, "nothing is retried")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("U9 Nothing is bought or posted by the scan (CancelAuction stays on the row button only)", function()
		local auctions = ReadSource("Agio_AH/UI/AuctionsView.lua")
		for _, name in ipairs({ "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PostItem", "PostCommodity" }) do
			AssertEq(auctions:find(name, 1, true), nil, "the undercut scan does not call " .. name)
		end
		local _, cancels = auctions:gsub("Agio%.AH%.Post%.Cancel%(", "")
		AssertEq(cancels, 1, "Post.Cancel is called only by the row cancel button")
	end)

	Test("U10 Keys removed: undercut_stopped_* are gone from Kit and from every file", function()
		local kit = ReadSource("Agio/UI/Kit.lua")
		local auctions = ReadSource("Agio_AH/UI/AuctionsView.lua")
		AssertEq(kit:find("undercut_stopped", 1, true), nil, "no key in Kit")
		AssertEq(auctions:find("undercut_stopped", 1, true), nil, "no reference in AuctionsView")
	end)

	Test("U11 No pre-check: the gate of SearchItem is the only check, IsReadyToSend is not read by the scan", function()
		local auctions = ReadSource("Agio_AH/UI/AuctionsView.lua")
		AssertEq(auctions:find("IsReadyToSend", 1, true), nil, "the scan has no pre-check")
	end)

	Test("U12 Timers: one watchdog per step in flight and no pacing timer; a sent step is answered and its watchdog cancelled", function()
		Begin(true)
		-- The answer's price goes to the stores and the open windows, which queue their own work: only the scan's timers count.
		local savedRecord, recorded = Agio.AH.Query.RecordSearchAbsent, 0
		Agio.AH.Query.RecordSearchAbsent = function() recorded = recorded + 1 end
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		AssertEq(#client.watchdogs, 1, "a sent step arms exactly one watchdog")
		AssertEq(client.timers, 1, "and no other timer")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(client.watchdogs[1].cancelled, true, "the answer cancels the watchdog")
		AssertEq(client.timers, 2, "the next step arms its watchdog, no pacing timer")
		AssertEq(recorded, 0, "a priced answer is no absence: its price is the central recorder's, written once from the event")
		root:CancelParkedQuery("ah_closed")
		Agio.AH.Query.RecordSearchAbsent = savedRecord
		End()
	end)

	Test("W1 Watchdog: one timer per step, armed at 8 s; the answer cancels it and a cancelled timer does nothing", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		AssertEq(#client.watchdogs, 1, "the first step arms one watchdog")
		AssertEq(client.watchdogs[1].sec, 8, "the watchdog waits 8 s")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(client.watchdogs[1].cancelled, true, "the answer cancels the watchdog of its step")
		AssertEq(#client.watchdogs, 2, "the next step arms its own watchdog")
		client.watchdogs[1].fn()
		AssertEq(#client.sent, 2, "a cancelled watchdog sends nothing")
		AssertEq(Count("undercut.watchdog"), 0, "and logs nothing")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("W2 Watchdog fires: the same item is searched once more and the timeout is logged as a warning", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		client.watchdogs[1].fn()
		AssertEq(#client.sent, 2, "the same item is sent again")
		AssertEq(client.sent[2].itemKey.itemID, 1001, "the item is the one that got no answer")
		AssertEq(Last("undercut.watchdog").level, "warn", "the timeout is a warning")
		AssertEq(Last("undercut.watchdog").data.key, "i:1001", "the log names the key")
		AssertEq(Last("undercut.step.retry").data.attempt, 2, "the retry is the second attempt")
		AssertEq(Count("undercut.step.nodata"), 0, "not given up after one retry")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("W3 Retry then no data: two silent steps give the item up and the scan moves on to the next", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		client.watchdogs[1].fn()
		client.watchdogs[2].fn()
		AssertEq(Last("undercut.step.nodata").data.key, "i:1001", "the first item is given up on")
		AssertEq(Last("undercut.step.nodata").data.attempts, 2, "after two attempts")
		AssertEq(client.sent[3].itemKey.itemID, 1002, "the next item is sent")
		local scan = root:GetScan()
		AssertEq(Agio.MODULES.UndercutScan.Status(scan, { itemKey = Rows()[1].itemKey, unitPrice = 100 }), "nodata", "the row is no data")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("W4 Empty read of an owned item is a failed read: retried once, then no data, never scanned", function()
		Begin(true)
		offersReader = function(key) if key.itemID == 1001 then return {}, false end return { { price = 90 } }, false end
		local root, scanBtn = BuildAuctions(Rows())
		local scan = root:GetScan()
		scanBtn:GetScript("OnClick")()
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(Last("undercut.step.read").data.outcome, "empty", "the empty read is logged as empty")
		AssertEq(Last("undercut.step.read").data.offers, 0, "zero offers")
		AssertEq(client.sent[2].itemKey.itemID, 1001, "the same item is searched again")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(Last("undercut.step.nodata").data.attempts, 2, "given up after the second empty read")
		AssertEq(client.sent[3].itemKey.itemID, 1002, "the scan moves on")
		AssertEq(Agio.MODULES.UndercutScan.Status(scan, { itemKey = Rows()[1].itemKey, unitPrice = 100 }), "nodata", "not counted as scanned")
		offersReader = nil
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("W5 Second pass: the unread item is queried once more; a failure again leaves it without data and the notice counts it", function()
		Begin(true)
		offersReader = function(key) if key.itemID == 1001 then return {}, false end return { { price = 90 } }, false end
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		handlers.ITEM_SEARCH_RESULTS_UPDATED() -- 1001 empty, retry
		handlers.ITEM_SEARCH_RESULTS_UPDATED() -- 1001 empty, no data
		handlers.ITEM_SEARCH_RESULTS_UPDATED() -- 1002 read
		handlers.ITEM_SEARCH_RESULTS_UPDATED() -- 1003 read, the first pass ends
		AssertEq(Count("undercut.pass"), 1, "the second pass starts once")
		AssertEq(Last("undercut.pass").data.items, 1, "with the one unread item")
		AssertEq(client.sent[#client.sent].itemKey.itemID, 1001, "the unread item is sent again")
		AssertEq(#client.sent, 5, "1001, 1001, 1002, 1003, 1001: no retry in the second pass")
		handlers.ITEM_SEARCH_RESULTS_UPDATED() -- empty again: given up for good
		AssertEq(scanBtn._label:GetText(), "Undercuts", "the scan is finished")
		AssertEq(#client.sent, 5, "nothing else is sent")
		AssertEq(captured.toasts[#captured.toasts].message, "Scan finished: 2 scanned, 1 without data.", "the notice counts the items")
		AssertEq(captured.toasts[#captured.toasts].kind, "warn", "a warning when an item is unread")
		AssertEq(Last("undercut.done").data.unread, 1, "the log counts the unread item")
		offersReader = nil
		End()
	end)

	Test("W6 Second pass reads the item: no data is replaced, the notice reports all items read", function()
		Begin(true)
		local calls = 0
		offersReader = function(key)
			if key.itemID == 1001 then
				calls = calls + 1
				if calls <= 2 then return {}, false end
			end
			return { { price = 90 } }, false
		end
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		for _ = 1, 5 do handlers.ITEM_SEARCH_RESULTS_UPDATED() end
		AssertEq(Last("undercut.step.read").data.outcome, "priced", "the second pass read is priced")
		AssertEq(captured.toasts[#captured.toasts].message, "Scan finished: 3 scanned, 0 without data.", "all three read")
		AssertEq(captured.toasts[#captured.toasts].kind, "success", "a success notice")
		local scan = root:GetScan()
		AssertEq(Agio.MODULES.UndercutScan.Status(scan, { itemKey = Rows()[1].itemKey, unitPrice = 100 }), "undercut", "90 rival is below my 100: the item has its status now")
		offersReader = nil
		End()
	end)

	Test("W7 A result of another item does not advance the scan; a commodity result of the same item id does", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		handlers.ITEM_SEARCH_RESULTS_UPDATED(nil, { itemID = 9999, itemLevel = 0, itemSuffix = 0 })
		AssertEq(#client.sent, 1, "a foreign result sends nothing")
		AssertEq(Last("undercut.result.other").data.other, "i:9999", "the foreign key is logged")
		AssertEq(root:GetScan().idx, 1, "the scan stays on its item")
		handlers.COMMODITY_SEARCH_RESULTS_UPDATED(nil, 1001)
		AssertEq(#client.sent, 2, "the answer of the awaited item advances the scan")
		AssertEq(client.sent[2].itemKey.itemID, 1002, "to the next item")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	Test("W8 Every cancel path cancels the watchdog: the Stop button and a hidden view", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		scanBtn:GetScript("OnClick")()
		AssertEq(client.watchdogs[1].cancelled, true, "the Stop button cancels the watchdog")
		AssertEq(Last("undercut.step.cancelled").data.reason, "scan_stopped", "logged with the reason")
		client.watchdogs[1].fn()
		AssertEq(#client.sent, 1, "a stopped scan never retries")
		local root2, scanBtn2 = BuildAuctions(Rows())
		scanBtn2:GetScript("OnClick")()
		root2:GetScript("OnHide")()
		AssertEq(client.watchdogs[2].cancelled, true, "a hidden view cancels the watchdog")
		End()
	end)

	Test("W9 The owned-list refresh after a sale never interrupts the scan; it waits for the scan to end", function()
		Begin(true)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		local before = client.owned
		handlers.CHAT_MSG_SYSTEM(nil, string.format(_G.ERR_AUCTION_SOLD_S, "Malaquita"))
		client.afters[#client.afters].fn()
		AssertEq(client.owned, before, "no owned request while the scan runs")
		AssertEq(root:GetScan().active, true, "the scan is still active")
		AssertEq(#client.sent, 1, "nothing new is sent by the refresh")
		AssertEq(client.watchdogs[1].cancelled, nil, "the watchdog of the step in flight is untouched")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(#client.sent, 2, "the scan goes on with its next item")
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		handlers.ITEM_SEARCH_RESULTS_UPDATED()
		AssertEq(scanBtn._label:GetText(), "Undercuts", "the scan ended")
		AssertEq(client.owned, before + 1, "the deferred refresh runs once the scan has ended")
		End()
	end)

	Test("W10 Text: a row that could not be read says No data, a row not reached yet says Not scanned, the summary counts both", function()
		Begin(true)
		local created = {}
		local realCreate = Agio.Theme.CreateText
		Agio.Theme.CreateText = function(...)
			local t = realCreate(...)
			created[#created + 1] = t
			return t
		end
		local ok, err = pcall(function()
			offersReader = function(key) if key.itemID == 1001 then return {}, false end return { { price = 90 } }, false end
			local root, scanBtn = BuildAuctions(Rows())
			scanBtn:GetScript("OnClick")()
			handlers.ITEM_SEARCH_RESULTS_UPDATED()
			handlers.ITEM_SEARCH_RESULTS_UPDATED()
			local function Has(fragment)
				for i = 1, #created do
					local text = created[i].GetText and created[i]:GetText() or ""
					if type(text) == "string" and text:find(fragment, 1, true) then return true end
				end
				return false
			end
			AssertTrue(Has("No data"), "the given-up row shows No data")
			AssertTrue(Has("Not scanned"), "the rows not reached yet show Not scanned")
			AssertTrue(Has("1 no data"), "the summary counts the no data row")
			AssertEq(Has("No data") and Has("Not scanned"), true, "both states are distinct texts")
			offersReader = nil
		end)
		Agio.Theme.CreateText = realCreate
		if not ok then error(err, 0) end
		End()
	end)

	Test("W11 Texts exist in Spanish and English for every state and the notice", function()
		local function WithLocale(locale, fn)
			local previous = _G.GetLocale
			_G.GetLocale = function() return locale end
			local ok, err = pcall(fn)
			_G.GetLocale = previous
			if not ok then error(err, 0) end
		end
		WithLocale("esES", function()
			AssertEq(Agio.Strings.T("ah", "status_nodata"), "Sin datos", "es no data")
			AssertEq(Agio.Strings.T("ah", "status_unknown"), "Sin escanear", "es not scanned")
			AssertEq(Agio.Strings.T("ah", "scan_done", 2, 1), "Escaneo terminado: 2 escaneados, 1 sin datos.", "es notice")
			AssertEq(Agio.Strings.T("ah", "summary_nodata", 1), "1 sin datos", "es summary")
		end)
		WithLocale("enUS", function()
			AssertEq(Agio.Strings.T("ah", "status_nodata"), "No data", "en no data")
			AssertEq(Agio.Strings.T("ah", "status_unknown"), "Not scanned", "en not scanned")
		end)
	end)

	Test("U13 Log wording: a parked step is not logged as a stop", function()
		Begin(false)
		local root, scanBtn = BuildAuctions(Rows())
		scanBtn:GetScript("OnClick")()
		local refused = Last("undercut.refused")
		AssertEq(refused.level, "warn", "warn level kept")
		AssertEq(refused.data.reason, "throttled", "the reason is the gate's")
		AssertTrue(refused.msg:find("parked", 1, true) ~= nil, "the message says the step is parked")
		AssertTrue(refused.msg:find("stops", 1, true) == nil, "the message does not say the scan stops")
		root:CancelParkedQuery("ah_closed")
		End()
	end)

	-- ---------------------------------------------------------------------------
	-- Post-purchase refresh (requirement 13, exception (e)). The Buy view shows two favourites. The Comprar button of the
	-- first offer is a direct auction (isCommodity false), so its click calls onBuy with AfterPurchaseDone as the onDone
	-- argument. A test calls that onDone to model a confirmed purchase; a test that never calls it models a failed one.
	-- ---------------------------------------------------------------------------
	local function PurchaseFixture()
		local prevLists, prevOffers = Agio.db.shoppingLists, Agio.AH.Query.GetSearchOffers
		local prevBrowse = Agio.AH.Query.GetBrowseItems
		local prevLayout = Agio.db.windowLayout and Agio.db.windowLayout.ah
		local savedTab = prevLayout and prevLayout.buyListTab or nil
		if prevLayout then
			prevLayout.buyListTab = nil
		end
		-- The two items live in the fixed Favorites list, so the Favorites list shows them.
		local prevFrame, prevButton = _G.CreateFrame, Agio.Theme.Button.Create
		local prevRegister = Agio.Events.RegisterWoWEvent
		local created, buyRows, handlers, buys = {}, {}, {}, {}
		local offer = {
			id = 1, auctionID = 7001, itemID = 2589, itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 },
			qty = 1, price = 500, unitPrice = 500, searchIndex = 1, hasBuyout = true, isCommodity = false,
		}
		Agio.AH.Query.GetSearchOffers = function() return { offer }, false end
		Agio.db.shoppingLists = {}
		local BL = Agio.MODULES.BuyLists
		local fav = BL.FavoriteList()
		BL.AddItem(fav, 2589)
		BL.AddItem(fav, 2590)
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			created[#created + 1] = w
			return w
		end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = prevButton(parent, opts, ...)
			if type(opts) == "table" and opts.text == Agio.UI.OfferGrid.BuyButtonText(Agio.Enums.BuyButtonState.IDLE) then buyRows[#buyRows + 1] = b end
			return b
		end
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		local function Restore()
			_G.CreateFrame, Agio.Theme.Button.Create = prevFrame, prevButton
			Agio.Events.RegisterWoWEvent = prevRegister
			Agio.db.shoppingLists, Agio.AH.Query.GetSearchOffers = prevLists, prevOffers
			Agio.AH.Query.GetBrowseItems = prevBrowse
			if prevLayout then
				prevLayout.buyListTab = savedTab
			end
		end
		local ok, root, _, edits = pcall(Build, function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function(request)
				-- The view hands each purchase to Agio.AH.Purchase.Execute as one request table.
				buys[#buys + 1] = { item = request.item, offer = request.offer, onDone = request.onDone }
			end)
		end)
		Agio.Events.RegisterWoWEvent = prevRegister
		if not ok then
			Restore()
			error(root, 0)
		end
		root:Show()
		root:Refresh()
		-- Seed the Categories list with a browse answer for the two items (D16: the Buy tab opens on Categorías).
		local browseRows = {}
		for _, id in ipairs({ 2589, 2590 }) do
			browseRows[#browseRows + 1] = {
				id = id, key = "i:" .. tostring(id), name = "Item " .. tostring(id), minPrice = 0,
				itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
				totalQuantity = 1, offers = {}, units = 1, isCommodity = true,
			}
		end
		local search = edits and edits[1]
		if search then
			local restoreBrowse = StubBrowseAnswer(browseRows)
			local okSearch, errSearch = pcall(function()
				search:SetText("linen")
				search:GetScript("OnEnterPressed")(search)
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				RunZeroTimers()
			end)
			restoreBrowse()
			if not okSearch then
				Restore()
				error(errSearch, 0)
			end
		end
		client.sent = {}
		captured.events, captured.toasts, captured.modals = {}, {}, 0
		local function Select(id)
			for _, w in ipairs(created) do
				if w._item and w._item.id == id and w._scripts.OnClick then
					w:GetScript("OnClick")()
					return
				end
			end
			root:SelectItemById(id)
		end
		local function ShowOffers()
			handlers.ITEM_SEARCH_RESULTS_UPDATED()
		end
		local function ClickBuy()
			buyRows[1]:GetScript("OnClick")()
			return buys[#buys]
		end
		-- The price text the list draws for an item's row (the last row drawn for it).
		local function RowPrice(id)
			local text = nil
			for _, w in ipairs(created) do
				if w._item and w._item.id == id and w._price then
					text = w._price:GetText()
				end
			end
			return text
		end
		return { root = root, Handlers = handlers, Select = Select, ShowOffers = ShowOffers, ClickBuy = ClickBuy, Restore = Restore, RowPrice = RowPrice }
	end

	-- Runs fn with a fresh client and a Buy view; the global hooks are restored even when an assertion fails.
	local function WithPurchase(fn)
		Begin(true)
		local fx = PurchaseFixture()
		local ok, err = pcall(fn, fx)
		fx.root:Hide()
		fx.Restore()
		End()
		if not ok then error(err, 0) end
	end

	-- Shows the selected item's offers and clicks its Comprar: returns the captured purchase (its onDone is AfterPurchaseDone).
	local function ConfirmedPurchase(fx)
		fx.Select(2589)
		fx.ShowOffers()
		local buy = fx.ClickBuy()
		return buy
	end

	local function ResetCaptures()
		captured.events, captured.toasts, captured.modals = {}, {}, 0
		client.sent = {}
	end

	Test("PP1 Confirmed purchase: nothing is sent after it (the list is not reloaded), nothing parked, no toast, no timer", function()
		WithPurchase(function(fx)
			local buy = ConfirmedPurchase(fx)
			ResetCaptures()
			local before = client.timers
			buy.onDone()
			AssertEq(#client.sent, 0, "no query after a confirmed purchase")
			AssertEq(client.timers, before, "no timer is armed")
			AssertEq(Count("browse.parked"), 0, "nothing parked")
			AssertEq(#captured.toasts, 0, "no toast")
		end)
	end)

	Test("PP2 Confirmed purchase, client throttled: nothing is parked, and readiness sends nothing", function()
		WithPurchase(function(fx)
			local buy = ConfirmedPurchase(fx)
			client.ready = false
			ResetCaptures()
			buy.onDone()
			AssertEq(Count("browse.parked"), 0, "no refresh is parked")
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 0, "readiness sends nothing: the purchase asked for no refresh")
			AssertEq(#captured.toasts, 0, "no toast")
		end)
	end)

	Test("PP3 The post-purchase callback never queries, buys, re-quotes, posts or shows a toast itself", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		local body = view:match("local function AfterPurchaseDone%(%)(.-)\n\tend")
		AssertTrue(body ~= nil, "AfterPurchaseDone is found")
		for _, name in ipairs({ "RunQuery", "SearchItem", "Browse", "PlaceBid", "StartCommoditiesPurchase",
			"ConfirmCommoditiesPurchase", "PostItem", "PostCommodity", "CancelAuction", "ShowRefusal", "Notify" }) do
			AssertEq(body:find(name, 1, true), nil, "the post-purchase callback does not call " .. name)
		end
		AssertEq(view:find("AH_AUTO_REFRESH", 1, true), nil, "the Buy tab emits no automatic refresh")
	end)

	Test("PP4 A purchase that did not complete never refreshes: onDone is passed on confirmed success only", function()
		local frame = ReadSource("Agio_AH/Modules/Buy/BuyCoordinator.lua")
		AssertTrue(frame:find("if done then%s+if onDone then onDone%(%) end", 1) ~= nil, "a PlaceBid purchase calls onDone only when done")
		AssertTrue(frame:find("if ok and onDone then onDone() end", 1, true) ~= nil, "a commodity purchase calls onDone only when ok")
		WithPurchase(function(fx)
			ConfirmedPurchase(fx) -- the purchase starts, but its onDone is never called (refused, cancelled or unanswered)
			ResetCaptures()
			AssertEq(#client.sent, 0, "no refresh request without a confirmed purchase")
			AssertEq(Count("browse.parked"), 0, "nothing parked")
		end)
	end)

	Test("R1 R has no cooldown: each press sends the open item's search at once", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			ResetCaptures()
			fx.root:QuickRefresh()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 2, "both presses are sent")
			AssertEq(client.sent[1].kind, "search", "a search of the open item")
			AssertEq(client.sent[2].itemKey.itemID, 2589, "the same item")
			AssertEq(Count("browse.parked"), 0, "nothing parked")
		end)
	end)

	Test("R2 R while throttled: one search is parked, a newer press replaces it, and readiness sends it once", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			client.ready = false
			ResetCaptures()
			fx.root:QuickRefresh()
			fx.root:QuickRefresh()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 0, "nothing sent while throttled")
			AssertEq(Count("user.park.cancelled"), 2, "each newer press replaces the parked one")
			AssertEq(Last("user.park.cancelled").data.reason, "replaced", "as replaced, never as a second request")
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 1, "one search sent on readiness: no duplicate")
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 1, "readiness again sends nothing")
		end)
	end)

	Test("R3 Later result pages update the grid in place, cheapest first, and send no query", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			local cheap = { id = 2, auctionID = 7002, itemID = 2589, qty = 1, price = 300, unitPrice = 300, searchIndex = 2, hasBuyout = true, isCommodity = false }
			local dear = { id = 3, auctionID = 7003, itemID = 2589, qty = 1, price = 900, unitPrice = 900, searchIndex = 3, hasBuyout = true, isCommodity = false }
			Agio.AH.Query.GetSearchOffers = function() return { cheap, dear }, false end
			ResetCaptures()
			fx.Handlers.COMMODITY_SEARCH_RESULTS_ADDED()
			fx.Handlers.ITEM_SEARCH_RESULTS_ADDED()
			AssertEq(#client.sent, 0, "no query for a later page")
			local shown = fx.root:GetSelectedItem().offers
			AssertEq(#shown, 2, "the page is in the grid")
			AssertEq(shown[1].price, 300, "the cheapest offer first")
			AssertEq(shown[2].price, 900, "then the dearer one")
		end)
	end)

	Test("R6 Sniper tab: R calls the Sniper's own QuickRefresh, which sends no query; My Auctions is never refreshed", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		local sniper = ReadSource("Agio_AH/UI/SniperView.lua")
		local routed = frame:match('elseif activeTab == "sniper" then(.-)else')
		AssertTrue(routed ~= nil and routed:find("sniperView:QuickRefresh()", 1, true) ~= nil,
			"R on the Sniper tab calls the Sniper's QuickRefresh")
		local body = sniper:match("function root:QuickRefresh%(%)(.-)\n\tend")
		AssertTrue(body ~= nil, "the Sniper's QuickRefresh is found")
		AssertEq(body:find("Query", 1, true), nil, "it reads no query")
		AssertEq(body:find("Send", 1, true), nil, "it sends nothing")
	end)

	Test("S1 A purchase reason marks the list out of date; the selected item's results clear it and announce it", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			Agio.AH.Buy.ClearListStale("test")
			ResetCaptures()
			local stale, fresh = 0, 0
			Agio.Events.On("AH_LIST_STALE", function() stale = stale + 1 end)
			Agio.Events.On("AH_LIST_FRESH", function() fresh = fresh + 1 end)
			Agio.AH.Buy.NotifyReloadHint("price_changed")
			AssertEq(Agio.AH.Buy.IsListStale(), true, "marked")
			AssertEq(#client.sent, 0, "a price change sends no query: the list is only marked")
			AssertEq(stale, 1, "announced")
			fx.ShowOffers()
			AssertEq(Agio.AH.Buy.IsListStale(), false, "the selected item's results clear the mark")
			AssertEq(fresh, 1, "AH_LIST_FRESH announced once")
		end)
	end)

	Test("S2 Game error and unconfirmed answer mark the list too; closing the Auction House clears the mark", function()
		Begin(true)
		_G.C_AuctionHouse.StartCommoditiesPurchase = function() return true end
		Agio.AH.Buy.ClearListStale("test")
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function() end, nil, "Lino")
			Agio.AH.Buy.OnGameError("boom")
			AssertEq(Agio.AH.Buy.IsListStale(), true, "a game error during a purchase marks the list")
			Agio.AH.Buy.ClearListStale("test")
			Agio.AH.Gate.SetBusy(false)
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function() end, nil, "Lino")
			Agio.AH.Buy.OnBusyTimeout("commodity")
			AssertEq(Agio.AH.Buy.IsListStale(), true, "an unconfirmed purchase marks the list")
			Agio.AH.Buy.OnAHClosed()
			AssertEq(Agio.AH.Buy.IsListStale(), false, "closing the Auction House clears the mark")
		end)
		Agio.AH.Gate.SetBusy(false)
		End()
		AssertTrue(ok, tostring(err))
	end)

	Test("S3 The R blink is the skin's red, honours the animation setting, and stops cleanly", function()
		local made = {}
		local prevCreate = _G.CreateFrame
		_G.CreateFrame = function(kind)
			local w = { kind = kind, alpha = 1, shown = false, plays = 0 }
			local tex = {}
			function tex:SetAllPoints() end
			function tex:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
			function w:CreateTexture() return tex end
			function w:SetAllPoints() end
			function w:Show() self.shown = true end
			function w:Hide() self.shown = false end
			function w:SetAlpha(a) self.alpha = a end
			function w:GetAlpha() return self.alpha end
			function w:CreateAnimationGroup()
				local group = {}
				function group:CreateAnimation() return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end, SetOrder = function() end } end
				function group:SetLooping() end
				function group:SetScript() end
				function group:Play() w.plays = w.plays + 1 end
				function group:Stop() end
				return group
			end
			made[#made + 1] = w
			return w
		end
		local prevDb = Agio.db and Agio.db.uiAnimationsEnabled
		local ok, err = pcall(function()
			local frame = _G.CreateFrame("Button")
			local red = Agio.Theme.Token("bad")
			Agio.Config.Set("uiAnimationsEnabled", false)
			Agio.db.uiAnimationsEnabled = false
			Agio.Motion.Blink(frame, red)
			local overlay = made[#made]
			AssertEq(overlay.shown, true, "the tint is shown")
			AssertEq(overlay.tex.color[1], red[1], "in the skin's red")
			AssertEq(overlay.alpha, 0.45, "animations off: a static tint at its high alpha")
			AssertEq(overlay.plays, 0, "no animation runs")
			Agio.Motion.StopBlink(frame)
			AssertEq(overlay.shown, false, "stopped: the normal look is restored")
			Agio.db.uiAnimationsEnabled = true
			Agio.Motion.Blink(frame, red)
			AssertTrue(overlay.plays >= 1, "animations on: the tint pulses")
			Agio.Motion.StopBlink(frame)
		end)
		Agio.db.uiAnimationsEnabled = prevDb
		_G.CreateFrame = prevCreate
		AssertTrue(ok, tostring(err))
	end)

	Test("H1 The live minimum of an item whose name is still pending is recorded without a name", function()
		Begin(true)
		local recorded = {}
		local realRecord = Agio.History365.RecordLiveMin
		Agio.History365.RecordLiveMin = function(key, price, name) recorded[#recorded + 1] = { key = key, name = name } end
		local info = nil
		_G.C_AuctionHouse.GetBrowseResults = function() return { { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 250 } } end
		_G.C_AuctionHouse.GetItemKeyInfo = function() return info end
		local ok, err = pcall(function()
			Agio.AH.Query.GetBrowseItems()
			AssertEq(#recorded, 1, "recorded once")
			AssertEq(recorded[1].name, nil, "pending: no name is written")
			info = { itemName = "Lino", quality = 1, iconFileID = 1, isCommodity = true }
			Agio.AH.Query.GetBrowseItems()
			AssertEq(recorded[2].name, nil, "resolved: the history keeps no name (the client resolves names)")
		end)
		Agio.History365.RecordLiveMin = realRecord
		End()
		AssertTrue(ok, tostring(err))
	end)

	-- ---------------------------------------------------------------------------
	-- Favoritos: the list reads the stored store only and never queries the client. An item search answer stores the
	-- cheapest unit price of the item, so the price engine returns it.
	-- ---------------------------------------------------------------------------
	local realBrowseItems = Agio.AH.Query.GetBrowseItems
	local realTopSellers = Agio.PriceEngine.GetTopSellers

	-- Empties the buy lists for a test; the returned function restores the previous store.
	local function SaveFavorites()
		local prev = Agio.db.shoppingLists
		Agio.db.shoppingLists = {}
		return function()
			Agio.db.shoppingLists = prev
		end
	end

	-- Runs fn as the connected character `name`.
	local function AsCharacter(name, fn)
		local prevUnit, prevRealm = _G.UnitName, _G.GetRealmName
		_G.UnitName = function() return name end
		_G.GetRealmName = function() return "Favorites Test Realm" end
		local ok, err = pcall(fn)
		_G.UnitName, _G.GetRealmName = prevUnit, prevRealm
		if not ok then error(err, 0) end
	end

	-- The Favoritos list of the Buy view. Its live event handlers are captured; the test calls Refresh itself.
	local function BuildFavorites()
		local handlers = {}
		local prevRegister, prevOn = Agio.Events.RegisterWoWEvent, Agio.Events.On
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		Agio.Events.On = function(name, fn)
			handlers[name] = fn
			return prevOn(name, fn)
		end
		local ok, root, buttons, edits = pcall(Build, function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		end)
		Agio.Events.RegisterWoWEvent, Agio.Events.On = prevRegister, prevOn
		if not ok then error(root, 0) end
		return root, handlers, buttons, edits
	end

	-- The item ids of the rows on screen, sorted and joined.
	local function RowIdsOf(root)
		local ids = {}
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do ids[#ids + 1] = tostring(rows[i].id) end
		table.sort(ids)
		return table.concat(ids, ",")
	end

	local function RowOf(root, id)
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do
			if rows[i].id == id then return rows[i] end
		end
		return nil
	end

	-- One browse result as the client lists it for an item key.
	local function Live(id, minPrice)
		return {
			id = id, key = "i:" .. tostring(id), name = "Live " .. tostring(id), minPrice = minPrice,
			itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
			totalQuantity = 1, offers = {}, units = 1, isCommodity = true,
		}
	end

	-- The client answers: the browse results it holds are `entries`, and its browse-results event fires.
	local function Answer(handlers, entries)
		FireBrowseAnswer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, entries)
	end

	local function OpenCategoryRows(root, handlers, buttons, edits, entries, captureInto)
		for i = 1, #(buttons or {}) do
			local label = buttons[i]._testLabel
			if label == "Categories" or label == "Categorías" then
				buttons[i]:GetScript("OnClick")()
				break
			end
		end
		local restoreBrowse = StubBrowseAnswer(entries)
		local search = edits and edits[1]
		if search then
			search:SetText("abc")
			search:GetScript("OnEnterPressed")(search)
		end
		client.sent = {}
		local ok, err
		if captureInto then
			local prevCreateFrame = _G.CreateFrame
			_G.CreateFrame = function(kind)
				local w = NewWidget(kind)
				captureInto[#captureInto + 1] = w
				return w
			end
			ok, err = pcall(function()
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				RunZeroTimers()
			end)
			_G.CreateFrame = prevCreateFrame
		else
			ok, err = pcall(function()
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				RunZeroTimers()
			end)
		end
		restoreBrowse()
		if not ok then error(err, 0) end
	end

	Test("Categories: a Favorites list change sends nothing and keeps the rows", function()
		Begin(true)
		local restore = SaveFavorites()
		local Lists = Agio.MODULES.ShoppingLists
		Lists.SetFavorite(2589, true)
		Lists.SetFavorite(2590, true)
		local root, handlers, buttons, edits = BuildFavorites()
		OpenCategoryRows(root, handlers, buttons, edits, { Live(2589, 100), Live(4001, 200) })
		AssertEq(#client.sent, 0, "the answer sends nothing")
		Lists.SetFavorite(4001, true)
		Lists.SetFavorite(2589, false)
		if handlers.AH_LISTS_CHANGED then
			handlers.AH_LISTS_CHANGED()
		end
		AssertEq(#client.sent, 0, "a list change sends nothing")
		AssertEq(RowIdsOf(root), "2589,4001", "the category rows stay")
		AssertEq(Lists.IsFavorite(4001), true, "the fixed Favorites list has the new item")
		AssertEq(Lists.IsFavorite(2589), false, "and no longer the removed one")
		restore()
		End()
	end)

	Test("Categories: a later browse answer not asked by the view leaves the rows", function()
		Begin(true)
		local restore = SaveFavorites()
		local root, handlers, buttons, edits = BuildFavorites()
		OpenCategoryRows(root, handlers, buttons, edits, { Live(2589, 4242) })
		AssertEq(RowIdsOf(root), "2589", "the answer of its own query fills the list")
		AssertEq(RowOf(root, 2589).minPrice, 4242, "the row carries the live price")
		Answer(handlers, { Live(4001, 5) })
		AssertEq(RowIdsOf(root), "2589", "a later browse event does not replace the rows")
		AssertEq(#client.sent, 0, "nothing is sent")
		restore()
		End()
	end)

	Test("Favorites star: a click in a category row writes only the Agio store and never calls a client favorite API", function()
		Begin(true)
		local restore = SaveFavorites()
		local clientFavoriteCalls = 0
		_G.C_AuctionHouse.SetFavoriteItem = function() clientFavoriteCalls = clientFavoriteCalls + 1 end
		_G.C_AuctionHouse.SearchForFavorites = function() clientFavoriteCalls = clientFavoriteCalls + 1 end
		local root, handlers, buttons, edits = BuildFavorites()
		local made = {}
		OpenCategoryRows(root, handlers, buttons, edits, { Live(2589, 100), Live(2590, 200) }, made)
		local row = nil
		for _, w in ipairs(made) do
			if w._favBtn and w._item and w._item.id == 2589 then row = w end
		end
		AssertTrue(row ~= nil, "the category row of 2589 shows its star")
		row._favBtn:GetScript("OnClick")()
		AssertEq(clientFavoriteCalls, 0, "the star never calls the client's favorites")
		AssertEq(Agio.MODULES.ShoppingLists.IsFavorite(2589), true, "the star added 2589 to the Agio list")
		AssertEq(RowIdsOf(root), "2589,2590", "a star click keeps the category rows")
		_G.C_AuctionHouse.SetFavoriteItem, _G.C_AuctionHouse.SearchForFavorites = nil, nil
		restore()
		End()
	end)

	Test("Categories shown while throttled: no refresh is attempted, nothing parked, no toast", function()
		Begin(false)
		local restore = SaveFavorites()
		local root = BuildFavorites()
		root:Refresh()
		AssertEq(#client.sent, 0, "nothing is sent")
		AssertEq(Count("browse.parked"), 0, "nothing is parked")
		AssertEq(Count("refresh.refused"), 0, "no refresh is attempted when the list is shown")
		AssertEq(#captured.toasts, 0, "no toast")
		restore()
		End()
	end)

	-- ---------------------------------------------------------------------------
	-- Search timing of the Buy tab (ah-search-timing): one record per selected-item search, one line when drawn or lost
	-- ---------------------------------------------------------------------------
	-- Builds the Buy view with its item list, stubs the client's completeness flags, and runs fn with the fixture.
	local function WithSearchFixture(ready, fn)
		Begin(ready)
		_G.C_AuctionHouse.HasFullItemSearchResults = function() return true end
		_G.C_AuctionHouse.HasFullCommoditySearchResults = function() return false end
		local fx = PurchaseFixture()
		ResetCaptures()
		local ok, err = pcall(fn, fx)
		fx.root:Hide()
		fx.Restore()
		End()
		if not ok then error(err, 0) end
	end

	-- Runs the first timer of `sec` seconds that has not run yet. The tests run the timers; the clock never fires them.
	local function RunTimer(sec)
		for i = 1, #client.afters do
			local t = client.afters[i]
			if t.sec == sec and not t.ran then
				t.ran = true
				t.fn()
				return true
			end
		end
		return false
	end

	Test("ST1 Select, client ready: one search.timing with trigger select, no wait, server and draw times, the flags read", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			AssertEq(#client.sent, 1, "the selection sends its search once")
			Advance(0.25)
			fx.ShowOffers()
			local rows = Events("search.timing")
			AssertEq(#rows, 1, "one record for the search")
			local d = rows[1].data
			AssertEq(rows[1].level, "info", "info level")
			AssertEq(d.trigger, "select", "trigger select")
			AssertEq(d.waitMs, 0, "sent at once: no wait")
			AssertEq(d.parked, false, "not parked")
			AssertEq(d.serverMs, 250, "server time from the send to the first results")
			AssertEq(d.drawMs, 0, "the draw takes no time on the fake clock")
			AssertEq(d.offers, 1, "one offer on the grid")
			AssertEq(d.commodity, false, "an item search, not a commodity")
			AssertEq(d.full, true, "the client's item completeness flag")
			AssertEq(#d.othersSent, 0, "no other request while it waited")
			AssertEq(#client.sent, 1, "no extra query")
		end)
	end)

	Test("ST2 Select while throttled: parked with reason throttled, sent on readiness, waitMs from the fake clock", function()
		WithSearchFixture(false, function(fx)
			fx.Select(2589)
			AssertEq(#client.sent, 0, "parked: nothing sent yet")
			Advance(0.4)
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 1, "sent once on readiness")
			Advance(0.2)
			fx.ShowOffers()
			AssertEq(Count("search.timing"), 1, "one record")
			local d = Events("search.timing")[1].data
			AssertEq(d.trigger, "select", "trigger select")
			AssertEq(d.parked, true, "parked")
			AssertEq(d.reason, "throttled", "the park reason")
			AssertEq(d.attempts, 1, "one try before the send")
			AssertEq(d.waitMs, 400, "waited 400 ms from the action to the send")
			AssertTrue(d.waitMs > 0, "waitMs is positive when parked")
			AssertEq(d.serverMs, 200, "server time from the send to the results")
			AssertEq(#d.othersSent, 0, "no other request while it waited")
			AssertEq(#client.sent, 1, "no extra query")
		end)
	end)

	Test("ST3 A request Agio sends while the search waits is listed in othersSent, each kind once", function()
		WithSearchFixture(false, function(fx)
			fx.Select(2589)
			client.ready = true
			AssertEq(Agio.AH.Query.Browse("lino", nil, nil), true, "a browse goes out while the search waits")
			AssertEq(Agio.AH.Query.Browse("lino", nil, nil), true, "a second browse goes out too")
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 3, "two browses and the parked search")
			Advance(0.1)
			fx.ShowOffers()
			local d = Events("search.timing")[1].data
			AssertEq(#d.othersSent, 1, "the kind is listed once")
			AssertEq(d.othersSent[1], "browse", "the kind of the request that went out")
			AssertEq(d.trigger, "select", "the search itself is not listed")
		end)
	end)

	Test("ST4 Later pages (ADDED) and repeated UPDATED events write nothing more", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			fx.Handlers.ITEM_SEARCH_RESULTS_ADDED()
			fx.Handlers.ITEM_SEARCH_RESULTS_UPDATED()
			AssertEq(Count("search.timing"), 1, "only the first results event writes")
			AssertEq(Count("search.timing.lost"), 0, "nothing is lost")
			AssertEq(#client.sent, 1, "no page request")
		end)
	end)

	Test("ST5 No results within 15 s: one search.timing.lost (warn) with reason no_results; late results write nothing", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			Advance(14.9)
			AssertEq(Count("search.timing.lost"), 0, "nothing lost before the 15 s timer runs")
			Advance(0.1)
			AssertEq(RunTimer(Agio.MODULES.SearchTiming.LOST_AFTER_SEC), true, "the 15 s timer is armed")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "one lost line")
			AssertEq(lost[1].level, "warn", "warn level")
			AssertEq(lost[1].data.reason, "no_results", "the reason")
			AssertEq(lost[1].data.trigger, "select", "the trigger")
			AssertEq(lost[1].data.sent, true, "it was sent")
			AssertEq(lost[1].data.waitMs, 0, "sent at once")
			AssertEq(lost[1].data.ageMs, 15000, "waited 15 s")
			fx.Handlers.ITEM_SEARCH_RESULTS_UPDATED()
			AssertEq(Count("search.timing"), 0, "late results write no record")
		end)
	end)

	Test("ST6 A newer search replaces the open one: replaced is written once, the stale timer does nothing, the new one is drawn", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 2, "two searches sent")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "the first search is lost once")
			AssertEq(lost[1].data.reason, "replaced", "as replaced")
			AssertEq(lost[1].data.trigger, "select", "the replaced search's trigger")
			RunTimer(Agio.MODULES.SearchTiming.LOST_AFTER_SEC)
			AssertEq(Count("search.timing.lost"), 1, "the stale 15 s timer of the replaced search writes nothing")
			Advance(0.2)
			fx.ShowOffers()
			local rows = Events("search.timing")
			AssertEq(#rows, 1, "the new search is drawn")
			AssertEq(rows[1].data.trigger, "r", "trigger r")
			AssertEq(rows[1].data.serverMs, 200, "server time of the new search")
		end)
	end)

	Test("ST7 A parked search replaced by a newer one: its record is lost as replaced once, the newer one waits", function()
		WithSearchFixture(false, function(fx)
			fx.Select(2589)
			fx.root:QuickRefresh()
			AssertEq(Count("search.timing.lost"), 1, "one lost line for the replaced park")
			AssertEq(Events("search.timing.lost")[1].data.reason, "replaced", "as replaced")
			AssertEq(Events("search.timing.lost")[1].data.parked, true, "it was parked")
			AssertEq(Events("search.timing.lost")[1].data.parkReason, "throttled", "with the park reason")
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 1, "only the newer search is sent")
			fx.ShowOffers()
			AssertEq(Count("search.timing"), 1, "the newer search is drawn")
			AssertEq(Count("search.timing.lost"), 1, "and the replaced one is not written again")
		end)
	end)

	Test("ST8 The Auction House closes while the search waits: lost with reason ah_closed, nothing drawn", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			Agio.Events.Emit("AH_CLOSED")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "one lost line")
			AssertEq(lost[1].data.reason, "ah_closed", "the reason")
			fx.ShowOffers()
			AssertEq(Count("search.timing"), 0, "nothing is drawn afterwards")
		end)
	end)

	Test("ST9 Tab change while the search waits: CancelParkedQuery writes lost with the tab reason", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			fx.root:CancelParkedQuery("tab_changed")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "one lost line")
			AssertEq(lost[1].data.reason, "tab_changed", "the reason")
			fx.ShowOffers()
			AssertEq(Count("search.timing"), 0, "nothing is drawn afterwards")
		end)
	end)

	Test("ST10 A parked search stuck throttled past 8 s tries once: when refused, lost with park_timeout; parked and reason kept", function()
		WithSearchFixture(false, function(fx)
			local origSearch = Agio.AH.Query.SearchItem
			local first = true
			local attempts = 0
			Agio.AH.Query.SearchItem = function(itemKey, ...)
				if first then
					first = false
					-- First call runs through the real gate so it parks as throttled.
					return origSearch(itemKey, ...)
				end
				attempts = attempts + 1
				-- Simulate the single stuck retry still being refused by the client.
				return false, Agio.Enums.PurchaseRefusal.THROTTLED
			end
			fx.Select(2589)
			Advance(Agio.AH.Gate.PARK_TIMEOUT_SECONDS + 1)
			AssertEq(RunTimer(Agio.AH.Gate.PARK_POLL_SECONDS), true, "the safety poll runs")
			Agio.AH.Query.SearchItem = origSearch
			AssertEq(attempts, 1, "tried once at 8 s even when click was first observer (#219)")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "one lost line")
			AssertEq(lost[1].data.reason, "park_timeout", "the reason")
			AssertEq(lost[1].data.parked, true, "it was parked")
			AssertEq(lost[1].data.parkReason, "throttled", "the park reason")
			AssertEq(lost[1].data.sent, false, "never sent")
			AssertEq(#client.sent, 0, "no query was accepted")
		end)
	end)

	Test("ST10b A parked search stuck throttled past 8 s tries once: when accepted and answered, sent once and drawn", function()
		WithSearchFixture(false, function(fx)
			fx.Select(2589)
			Advance(Agio.AH.Gate.PARK_TIMEOUT_SECONDS + 1)
			AssertEq(RunTimer(Agio.AH.Gate.PARK_POLL_SECONDS), true, "the safety poll runs")
			AssertEq(#client.sent, 1, "tried and sent once at 8 s (#219)")
			Advance(0.2)
			fx.ShowOffers()
			local rows = Events("search.timing")
			AssertEq(#rows, 1, "one timing record when answered")
			AssertEq(rows[1].data.parked, true, "it was parked")
			AssertEq(rows[1].data.reason, "throttled", "the park reason")
			AssertEq(Count("search.timing.lost"), 0, "no lost line when answered")
			AssertEq(#client.sent, 1, "never sent a second time")
		end)
	end)

	Test("ST11 A Full Scan that finished re-renders the item once: trigger fullscan_reload", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			Advance(0.3)
			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 1, durationSec = 30, source = "own" })
			AssertEq(#client.sent, 2, "the Full Scan searches the open item once")
			Advance(0.1)
			fx.ShowOffers()
			local rows = Events("search.timing")
			AssertEq(#rows, 2, "a record for the selection and one for the reload")
			AssertEq(rows[2].data.trigger, "fullscan_reload", "trigger fullscan_reload")
			AssertEq(rows[2].data.waitMs, 0, "sent at once")
			AssertEq(rows[2].data.serverMs, 100, "server time of the reload")
		end)
	end)

	Test("ST12 A confirmed purchase of the selected item reloads it after the reload delay: trigger purchase_reload", function()
		WithSearchFixture(true, function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			Agio.Events.Emit("AH_PURCHASE_SUCCEEDED", { itemID = 2589 })
			AssertEq(#client.sent, 1, "nothing is sent before the reload delay")
			-- Every list view of this file that stayed subscribed reloads on the same event: the delays of all of them run.
			while RunTimer(Agio.AH.Buy.RELOAD_DELAY_SEC) do end
			AssertTrue(#client.sent >= 2, "the item is searched on the reload")
			fx.ShowOffers()
			local rows = Events("search.timing")
			AssertTrue(#rows >= 2, "a record for the selection and one for the reload")
			AssertEq(rows[#rows].data.trigger, "purchase_reload", "trigger purchase_reload on the reload of this view")
		end)
	end)

	Test("ST16 Debug mode off: the drawn line is not written and the record still ends; a lost search still writes its line", function()
		WithSearchFixture(true, function(fx)
			Agio.db.debugLogEnabled = false
			fx.Select(2589)
			Advance(0.25)
			fx.ShowOffers()
			AssertEq(Count("search.timing"), 0, "no drawn line with debug mode off")
			AssertEq(Count("search.timing.lost"), 0, "the drawn search is not lost")
			AssertEq(RunTimer(Agio.MODULES.SearchTiming.LOST_AFTER_SEC), true, "the 15 s timer is armed")
			AssertEq(Count("search.timing.lost"), 0, "the record ended when drawn: its timer writes nothing")
		end)
		WithSearchFixture(true, function(fx)
			Agio.db.debugLogEnabled = false
			fx.Select(2589)
			Advance(15)
			AssertEq(RunTimer(Agio.MODULES.SearchTiming.LOST_AFTER_SEC), true, "the 15 s timer is armed")
			local lost = Events("search.timing.lost")
			AssertEq(#lost, 1, "the lost line is written with debug mode off")
			AssertEq(lost[1].data.reason, "no_results", "the reason")
			AssertEq(Count("search.timing"), 0, "no drawn line")
		end)
	end)

	Test("ST13 Commodity results: the commodity flag and HasFullCommoditySearchResults of the item id are read", function()
		Begin(true)
		local asked = {}
		_G.C_AuctionHouse.HasFullCommoditySearchResults = function(itemID)
			asked[#asked + 1] = itemID
			return false
		end
		local SearchTiming = Agio.MODULES.SearchTiming
		local key = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }
		local rec = SearchTiming.Begin("select", key)
		SearchTiming.Wrap(rec, function() return true end)()
		Advance(0.5)
		local arrived = SearchTiming.ResultsArrived(key)
		SearchTiming.Drawn(arrived, { offers = 4, commodity = true })
		local rows = Events("search.timing")
		AssertEq(#rows, 1, "one record")
		AssertEq(rows[1].data.commodity, true, "the commodity flag")
		AssertEq(rows[1].data.full, false, "the commodity completeness flag")
		AssertEq(rows[1].data.offers, 4, "the offers count")
		AssertEq(rows[1].data.serverMs, 500, "server time")
		AssertEq(asked[1], 2589, "asked for the item id, not the key")
		End()
	end)

	Test("ST14 The completeness reads are read-only wrappers: nil when the client cannot tell, a boolean otherwise", function()
		Begin(true)
		local Api = Agio.AH.Api
		AssertEq(Api.HasFullItemSearchResults({ itemID = 2589 }), nil, "no function on the client: nil")
		_G.C_AuctionHouse.HasFullItemSearchResults = function(key) return key.itemID == 2589 end
		AssertEq(Api.HasFullItemSearchResults({ itemID = 2589 }), true, "the client's boolean")
		_G.C_AuctionHouse.HasFullCommoditySearchResults = function() return "yes" end
		AssertEq(Api.HasFullCommoditySearchResults(2589), nil, "a value that is not a boolean: nil")
		End()
	end)

	Test("ST15 Every selected-item search goes through the timed path: no bare SearchItem query in the Buy view", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(select(2, view:gsub('RunQuery%("search"', "")), 1, "the one RunQuery(search) is the timed helper")
		local count = 0
		for _ in view:gmatch("RunSearchTimed%(\"[%w_]+\"") do count = count + 1 end
		AssertEq(count, 5, "select, r, purchase_reload and fullscan_reload, and the check's search once more (select, OfferCheck)")
	end)
	Test("O1 Owned list: a throttled request waits and is sent with the time-remaining sort once the client is ready", function()
		Begin(false)
		local realEnum = _G.Enum
		_G.Enum = { AuctionHouseSortOrder = { TimeRemaining = 7 } }
		local sentSorts = nil
		_G.C_AuctionHouse.QueryOwnedAuctions = function(sorts)
			client.owned = client.owned + 1
			sentSorts = sorts
		end
		local ok = Agio.AH.Query.QueryOwned("refresh")
		AssertEq(ok, false, "a throttled request is not sent now")
		AssertEq(client.owned, 0, "nothing reaches the client while it is throttled")
		AssertEq(Agio.AH.Query.IsOwnedPending(), true, "the request waits")
		AssertEq(Count("owned.query.parked"), 1, "the wait is logged once")
		Agio.AH.Query.QueryOwned("sold_message")
		AssertEq(Count("owned.query.parked"), 1, "a second request joins the waiting one")

		client.ready = true
		local retry = nil
		for i = #client.afters, 1, -1 do
			if client.afters[i].sec == Agio.AH.Query.OWNED_RETRY_SECONDS then retry = client.afters[i] break end
		end
		AssertTrue(retry ~= nil, "a retry is armed")
		retry.fn()
		AssertEq(client.owned, 1, "the request goes out once the client is ready")
		AssertEq(Agio.AH.Query.IsOwnedPending(), false, "nothing waits any more")
		AssertEq(sentSorts and sentSorts[1] and sentSorts[1].sortOrder, 7, "the list is asked for by time remaining")
		AssertEq(Last("owned.query.sent").data.reason, "sold_message", "the latest reason is logged")

		Agio.AH.Query.QueryOwned("refresh")
		AssertEq(client.owned, 2, "a ready client gets the request at once")
		client.ready = false
		Agio.AH.Query.QueryOwned("refresh")
		Agio.Events.Emit("AH_CLOSED")
		AssertEq(Agio.AH.Query.IsOwnedPending(), false, "closing the auction house drops the waiting request")
		_G.Enum = realEnum
		End()
	end)

	-- Restore the globals this file replaced.
	Agio.AH.Query.GetBrowseItems, Agio.PriceEngine.GetTopSellers = realBrowseItems, realTopSellers
	Agio.AH.Query.GetOwnedList, Agio.AH.Query.GetSearchOffers = realOwned, realOffers
	_G.C_Timer, _G.GetLocale, _G.CreateFrame = realTimer, realLocale, realCreateFrame
	Agio.Kit.Notify, Agio.Kit.ShowModal, Agio.Log = realNotify, realModal, realLog
	_G.C_AuctionHouse = nil
	Test("R4 Favorites R: sends only the open item's search, no Favoritos request", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			ResetCaptures()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 1, "one request: the open item's search")
			AssertEq(client.sent[1].kind, "search", "a search of the item")
			AssertEq(client.sent[1].itemKey.itemID, 2589, "the open item")
			fx.Handlers.ITEM_SEARCH_RESULTS_UPDATED()
			AssertEq(#client.sent, 1, "its answer starts nothing else")
		end)
	end)

	Test("R5 Favorites R while throttled: the open item's search is parked and sent on readiness, nothing else", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			client.ready = false
			ResetCaptures()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 0, "the item search is parked")
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 1, "the item search goes out on readiness")
			AssertEq(client.sent[1].kind, "search", "as a search")
			fx.Handlers.ITEM_SEARCH_RESULTS_UPDATED()
			AssertEq(#client.sent, 1, "nothing else is sent after its answer")
		end)
	end)

	Test("R6 Favorites R, then the Auction House closes while the item search is parked: nothing is sent", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			client.ready = false
			ResetCaptures()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 0, "the item search is parked")
			-- The real close path: the parked search is dropped first (cancelled), then AH_CLOSED is published.
			Agio.AH.Buy.OnAHClosed()
			client.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#client.sent, 0, "nothing is sent after the close")
		end)
	end)

	Test("R7 Favorites with no item selected: R sends nothing", function()
		WithPurchase(function(fx)
			ResetCaptures()
			fx.root:QuickRefresh()
			AssertEq(#client.sent, 0, "no item, no request")
			AssertEq(Count("browse.parked"), 0, "nothing parked")
			AssertEq(#captured.toasts, 0, "no toast")
		end)
	end)

	Test("An item search answer stores its cheapest unit price in the history, and the price engine returns it", function()
		WithPurchase(function(fx)
			local stored = {}
			local realRecord = Agio.History365.RecordLiveMin
			Agio.History365.RecordLiveMin = function(key, copper, name, quality, icon)
				stored[#stored + 1] = { key = key, copper = copper }
				return realRecord(key, copper, name, quality, icon)
			end
			local ok, err = pcall(function()
				fx.Select(2589)
				fx.ShowOffers()
				-- The price of the answer is stored by the query's central recorder, from the client's event (the view does not write it).
				-- This fixture answers the view through GetSearchOffers, so the client's results are given to the recorder itself.
				local savedAH = _G.C_AuctionHouse
				_G.C_AuctionHouse = {
					GetNumCommoditySearchResults = function() return 1 end,
					GetCommoditySearchResultInfo = function() return { unitPrice = 500 } end,
				}
				Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
				_G.C_AuctionHouse = savedAH
				AssertEq(#stored, 1, "one answer, one stored price")
				AssertEq(stored[1].key, "i:2589", "keyed by the item")
				AssertEq(stored[1].copper, 500, "the cheapest unit price of its offers")
				AssertEq(Agio.PriceEngine.GetPrice("i:2589").lowest, 500, "the price engine returns it")
			end)
			Agio.History365.RecordLiveMin = realRecord
			AssertTrue(ok, tostring(err))
		end)
	end)


	-- Full Scan finished with prices stored: the Buy lists re-render at once with the latest prices (Favoritos rows are
	-- rebuilt from Agio.PriceEngine), no list is queried, and the selected item's offers are searched exactly once.
	Test("F1 Full Scan done: the Favoritos rows take the new prices, no list is queried, the selected item is searched once", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			local realPrice = Agio.PriceEngine.GetPrice
			Agio.PriceEngine.GetPrice = function() return { lowest = 1234 } end
			Agio.AH.Gate.SetAHOpen(true)
			ResetCaptures()
			local ok, err = pcall(function()
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 2, durationSec = 3, source = "own" })
				AssertEq(#client.sent, 1, "exactly one query: the selected item's search")
				AssertEq(client.sent[1].kind, "search", "a search of the item")
				AssertEq(client.sent[1].itemKey.itemID, 2589, "the selected item")
				local row
				for _, r in ipairs(fx.root:GetBrowseItems()) do
					if r.id == 2589 then row = r end
				end
				AssertEq(row and row.minPrice, 1234, "the Favoritos row shows the latest price")
				local logged = Last("fullscan.lists.refreshed")
				AssertTrue(logged ~= nil, "the re-render is logged")
				AssertEq(logged.data.searched, true, "logged with its one search")
				AssertTrue(logged.data.duration ~= nil and logged.data.rows ~= nil, "logged with its duration and row count")
			end)
			Agio.PriceEngine.GetPrice = realPrice
			Agio.AH.Gate.SetAHOpen(false)
			if not ok then error(err, 0) end
		end)
	end)

	-- The item was opened earlier in the session, so its live minimum is on the row. After a Full Scan the row shows the
	-- stored latest price instead: the session live reading is dropped.
	Test("F5 Full Scan done: a row shows the stored latest price, not the live minimum read earlier in the session", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			local realPrice = Agio.PriceEngine.GetPrice
			Agio.PriceEngine.GetPrice = function() return { lowest = 1234 } end
			Agio.AH.Gate.SetAHOpen(true)
			local ok, err = pcall(function()
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 2, durationSec = 3, source = "own" })
				AssertEq(fx.RowPrice(2589), Agio.Money.FormatCompact(1234), "the row draws the stored latest price")
			end)
			Agio.PriceEngine.GetPrice = realPrice
			Agio.AH.Gate.SetAHOpen(false)
			if not ok then error(err, 0) end
		end)
	end)

	Test("F2 Full Scan done with no item selected: the rows re-render and nothing is queried at all", function()
		WithPurchase(function(fx)
			local realPrice = Agio.PriceEngine.GetPrice
			Agio.PriceEngine.GetPrice = function() return { lowest = 4321 } end
			Agio.AH.Gate.SetAHOpen(true)
			ResetCaptures()
			local ok, err = pcall(function()
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 0, durationSec = 1, source = "own" })
				AssertEq(#client.sent, 0, "no query at all")
				local row
				for _, r in ipairs(fx.root:GetBrowseItems()) do
					if r.id == 2589 then row = r end
				end
				AssertEq(row and row.minPrice, 4321, "the rows show the latest price")
				AssertEq(Last("fullscan.lists.refreshed").data.searched, false, "logged without a search")
			end)
			Agio.PriceEngine.GetPrice = realPrice
			Agio.AH.Gate.SetAHOpen(false)
			if not ok then error(err, 0) end
		end)
	end)

	Test("F3 Full Scan done while the Auction House is closed: the lists re-render, the selected item is not searched", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			Agio.AH.Gate.SetAHOpen(false)
			ResetCaptures()
			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 1, durationSec = 1, source = "own" })
			AssertEq(#client.sent, 0, "no query while the window is closed")
			AssertEq(Last("fullscan.lists.refreshed").data.searched, false, "logged without a search")
		end)
	end)

	Test("F4 Full Scan that did not finish with done does not re-render the lists", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			ResetCaptures()
			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "timeout", items = 0, durationSec = 30, source = "own" })
			AssertEq(Count("fullscan.lists.refreshed"), 0, "no re-render")
			AssertEq(#client.sent, 0, "no query")
		end)
	end)

	-- The Buy list's stored price while an Auction House is open is that house's quote (PriceEngine.GetHouseQuote), never the
	-- player's own house: at the neutral house the row takes the neutral lowest. With no house open the own house, as before.
	Test("F6 Full Scan done at the neutral house: the row takes the neutral quote's lowest, not the own house's price", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			local PE = Agio.PriceEngine
			local AH = Agio.AH
			local realPrice, realQuote, realOpen = PE.GetPrice, PE.GetHouseQuote, AH.GetOpenHouseKey
			local quoted = {}
			PE.GetPrice = function() return { lowest = 1234 } end
			PE.GetHouseQuote = function(key, house)
				quoted[#quoted + 1] = key .. "@" .. tostring(house)
				return { house = house, lowest = 777 }
			end
			AH.GetOpenHouseKey = function() return "neutral" end
			local ok, err = pcall(function()
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 2, durationSec = 3, source = "own", house = "neutral" })
				AssertTrue(#quoted > 0, "the quote of the open house is read")
				AssertEq(quoted[1], "i:2589@neutral", "the neutral quote of the item")
				local row
				for _, r in ipairs(fx.root:GetBrowseItems()) do
					if r.id == 2589 then row = r end
				end
				AssertEq(row and row.minPrice, 777, "the row shows the neutral lowest")
				AssertEq(fx.RowPrice(2589), Agio.Money.FormatCompact(777), "the drawn price is the neutral lowest")
			end)
			PE.GetPrice, PE.GetHouseQuote, AH.GetOpenHouseKey = realPrice, realQuote, realOpen
			if not ok then error(err, 0) end
		end)
	end)

	Test("F7 Full Scan done with no house open: the row keeps the own house's stored price", function()
		WithPurchase(function(fx)
			fx.Select(2589)
			fx.ShowOffers()
			local PE = Agio.PriceEngine
			local AH = Agio.AH
			local realPrice, realQuote, realOpen = PE.GetPrice, PE.GetHouseQuote, AH.GetOpenHouseKey
			local quotes = 0
			PE.GetPrice = function() return { lowest = 1234 } end
			PE.GetHouseQuote = function() quotes = quotes + 1 return { lowest = 777 } end
			AH.GetOpenHouseKey = function() return nil end
			local ok, err = pcall(function()
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 2, durationSec = 3, source = "own" })
				AssertEq(quotes, 0, "no quote is read with no house open")
				AssertEq(fx.RowPrice(2589), Agio.Money.FormatCompact(1234), "the row draws the own house's stored price")
			end)
			PE.GetPrice, PE.GetHouseQuote, AH.GetOpenHouseKey = realPrice, realQuote, realOpen
			if not ok then error(err, 0) end
		end)
	end)

	-- The Sell price field counts every keystroke as the player's edit (the net line follows at once), and the bar's hide
	-- clears that flag after the helper empties the field, so the next item's price is filled from the market again.
	Test("SV1 Sell price: every keystroke updates the net line, the hide of the bar refills the price next time, AHFrame passes no bottomBar", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local a, b = sell:find("local priceInput = Theme.Fields.CreateMoneyInput(postBar, { height = 30 })", 1, true)
		AssertTrue(a ~= nil, "the price field is the three-box money input")
		local block = sell:sub(a, sell:find("local priceLbl = Theme.CreateText(postBar", b, true) - 1)
		AssertTrue(block:find("for _, box in ipairs({ priceInput.gold, priceInput.silver, priceInput.copper })", 1, true) ~= nil,
			"every box of the price field is hooked")
		AssertTrue(block:find("if userInput then", 1, true) ~= nil and block:find("userEditedPrice = true", 1, true) ~= nil,
			"a keystroke the player types marks the edit")
		AssertTrue(block:find("UpdateNetLine()", 1, true) ~= nil, "every keystroke updates the net line at once")
		local hook = sell:find([[postBar:HookScript("OnHide", function()]], 1, true)
		AssertTrue(hook ~= nil, "the bar's hide hook exists")
		AssertTrue(sell:find("userEditedPrice = false", hook, true) ~= nil, "the bar's hide clears the flag")
		AssertTrue(sell:find("priceInput:SetCopper(0)", hook, true) ~= nil, "the bar's hide empties the price")
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertEq(frame:find("bottomBar", 1, true), nil, "no bottomBar option is passed to StyleFrame")
		AssertTrue(frame:find('Theme.Window.Create({', 1, true) ~= nil, "the shell is built by Theme.Window.Create")
	end)

	-- "Más vendidos" at the neutral house: offered when the neutral house has sales data, hidden (topsellers.nodata) when
	-- it does not. The house is stubbed through Agio.AH.GetOpenHouse and Agio.AH.GetOpenHouseKey.
	local TOP_LABELS = { "Top sellers", "Más vendidos" }
	local FAV_LABELS = { "Favorites", "Favoritos" }
	local CATS_LABELS = { "Categories", "Categorías" }

	local function TabNamed(buttons, labels)
		for i = 1, #buttons do
			for j = 1, #labels do
				if buttons[i]._testLabel == labels[j] then return buttons[i] end
			end
		end
		return nil
	end

	local function OpenHouseKeyFor(house)
		if house == "neutral" then return "neutral" end
		if house == "faction" then
			return Agio.AH and Agio.AH.PlayerHouseKey and Agio.AH.PlayerHouseKey() or nil
		end
		return nil
	end

	-- Builds the Buy view while `house` is the open house (nil: the Auction House is closed), then puts the house back.
	local function BuildAtHouse(house)
		local AH = Agio.AH
		local realHouse, realKey = AH.GetOpenHouse, AH.GetOpenHouseKey
		AH.GetOpenHouse = function() return house end
		AH.GetOpenHouseKey = function() return OpenHouseKeyFor(house) end
		local ok, root, buttons = pcall(Build, function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		end)
		AH.GetOpenHouse, AH.GetOpenHouseKey = realHouse, realKey
		if not ok then error(root, 0) end
		return root, buttons
	end

	-- Shows the Buy view while `house` is the open house, as the window does when it opens.
	local function ShowAtHouse(root, house)
		local AH = Agio.AH
		local realHouse, realKey = AH.GetOpenHouse, AH.GetOpenHouseKey
		AH.GetOpenHouse = function() return house end
		AH.GetOpenHouseKey = function() return OpenHouseKeyFor(house) end
		local ok, err = pcall(function() root:GetScript("OnShow")(root) end)
		AH.GetOpenHouse, AH.GetOpenHouseKey = realHouse, realKey
		if not ok then error(err, 0) end
	end

	local function SaveBuyTab()
		local savedLayout = Agio.db.windowLayout
		local savedAh = savedLayout and savedLayout.ah
		local savedTab = savedAh and savedAh.buyListTab or nil
		return function()
			if type(savedLayout) == "table" then
				if type(savedAh) == "table" then
					savedAh.buyListTab = savedTab
				else
					savedLayout.ah = savedAh
				end
			else
				Agio.db.windowLayout = savedLayout
			end
		end
	end

	local function SetSavedBuyTab(value)
		Agio.db.windowLayout = Agio.db.windowLayout or {}
		Agio.db.windowLayout.ah = Agio.db.windowLayout.ah or {}
		Agio.db.windowLayout.ah.buyListTab = value
	end

	Test("TS1 Neutral house without sales data: Top sellers is not offered (tab hidden, Categorías default), nothing queried", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		Agio.db.windowLayout = Agio.db.windowLayout or {}
		if Agio.db.windowLayout.ah then Agio.db.windowLayout.ah.buyListTab = nil end
		salesStub.byHouse = { own = true, neutral = false }
		local ok, err = pcall(function()
			local _, buttons = BuildAtHouse("neutral")
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertTrue(top ~= nil and cats ~= nil, "the two mode tabs exist")
			AssertEq(TabNamed(buttons, FAV_LABELS), nil, "there is no Favoritos tab")
			AssertEq(top._shown, false, "Top sellers tab is hidden at the neutral house without sales data")
			AssertEq(cats._shown, true, "Categories tab is shown at the neutral house")
			AssertEq(cats._active, true, "Categorías is the mode (the default)")
			AssertEq(#client.sent, 0, "hiding the tab sends no auction query")
			AssertEq(Count("topsellers.nodata"), 1, "the hide is logged once as topsellers.nodata")
			AssertEq(Last("topsellers.nodata").data.switched, false, "no switch: the mode was Categorías")
			AssertEq(Last("topsellers.nodata").data.house, "neutral", "the line names the neutral house")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS2 Neutral house without sales data opens with Top sellers on: moves to Categorías without saving, logs topsellers.nodata", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("top")
		salesStub.byHouse = { own = true, neutral = false }
		local ok, err = pcall(function()
			local root, buttons = BuildAtHouse(nil)
			root:Refresh()
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(top._shown, true, "at the own house (house closed) Top sellers is offered")
			AssertEq(top._active, true, "the saved top tab starts as the mode")
			local sentBefore = #client.sent
			ShowAtHouse(root, "neutral")
			AssertEq(top._shown, false, "Top sellers tab is hidden once the neutral house without data is shown")
			AssertEq(top._active, false, "Top sellers is no longer the mode")
			AssertEq(cats._active, true, "the mode switched to Categorías")
			AssertEq(#client.sent, sentBefore, "the fallback to Categorías sends no auction query")
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "top", "the fallback does not overwrite the saved tab")
			AssertEq(Count("topsellers.nodata"), 1, "one debug line for the hide")
			local line = Last("topsellers.nodata")
			AssertEq(line.level, "debug", "the hide is logged at debug")
			AssertEq(line.data.house, "neutral", "the line names the neutral house")
			AssertEq(line.data.switched, true, "the line says the mode was switched")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS3 Neutral house with sales data offers Top sellers; back at the own house restores the saved tab after a data fallback", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("top")
		salesStub.byHouse = { own = true, neutral = true }
		local ok, err = pcall(function()
			local root, buttons = BuildAtHouse("neutral")
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(top._shown, true, "Top sellers tab is shown at the neutral house when it has sales data")
			AssertEq(Count("topsellers.nodata"), 0, "no hide logged when neutral has data")
			salesStub.byHouse.neutral = false
			ShowAtHouse(root, "neutral")
			AssertEq(top._shown, false, "hidden once neutral has no sales data")
			AssertEq(cats._active, true, "falls back to Categorías")
			ShowAtHouse(root, "faction")
			AssertEq(top._shown, true, "Top sellers tab is shown again at the own house")
			AssertEq(top._active, true, "the saved tab comes back when sales data are present again")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS4 Categorías at the neutral house without sales data: the list is untouched (no switch, no query, mode stays)", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		Agio.db.windowLayout = Agio.db.windowLayout or {}
		if Agio.db.windowLayout.ah then Agio.db.windowLayout.ah.buyListTab = nil end
		salesStub.byHouse = { own = true, neutral = false }
		local ok, err = pcall(function()
			local root, buttons = BuildAtHouse("neutral")
			local cats = TabNamed(buttons, CATS_LABELS)
			ShowAtHouse(root, "neutral")
			AssertEq(cats._active, true, "Categorías stays the mode")
			AssertEq(#client.sent, 0, "Categorías sends no auction query at the neutral house")
			AssertEq(Count("topsellers.nodata"), 1, "the tab hide is logged once; the show at the same house logs nothing more")
			AssertEq(Last("topsellers.nodata").data.switched, false, "Categorías was the mode: no switch")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS5 Own house: Top sellers is offered from the start and a Categories switch works as before", function()
		Begin(true)
		local ok, err = pcall(function()
			local _, buttons = BuildAtHouse("faction")
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(top._shown, true, "Top sellers tab is shown at the own house")
			cats:GetScript("OnClick")()
			AssertEq(cats._active, true, "Categories becomes the mode")
			AssertEq(Count("topsellers.nodata"), 0, "no hide is logged at the own house")
		end)
		End()
		if not ok then error(err, 0) end
	end)

	-- "Más vendidos" needs sales data (PriceEngine.HasSalesData, stubbed by salesStub). Without them the tab is not shown, the
	-- switch with one tab left is hidden and the list moves up; a saved Top sellers falls back to Categorías without being
	-- overwritten and comes back when the data arrive; a pricebook publish brings the data or takes them away at once.
	local function PublishPricebook()
		Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "test" })
	end

	Test("TS7 No sales data: Top sellers is not shown, Categorías alone has no mode switch and the list moves up", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("cats")
		local ok, err = pcall(function()
			salesStub.answer = false
			local root, buttons = BuildAtHouse(nil)
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(top._shown, false, "no sales data: the Top sellers tab is not shown")
			AssertEq(cats._shown, true, "Categorías is the one tab left")
			local without = root:ModeSwitchForTests()
			AssertEq(without.shown, false, "one tab left: the mode switch is hidden")
			AssertEq(without.mode, "categories", "the list is on Categorías")
			AssertEq(without.topOffered, false, "the view does not offer Top sellers")
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "cats", "the saved tab is not written")

			salesStub.answer = true
			local rootWith, buttonsWith = BuildAtHouse(nil)
			AssertEq(TabNamed(buttonsWith, TOP_LABELS)._shown, true, "sales data: the Top sellers tab is shown")
			local with = rootWith:ModeSwitchForTests()
			AssertEq(with.shown, true, "two tabs: the mode switch is shown")
			AssertEq(with.contentTop, without.contentTop + 36, "the list starts under the switch only when the switch is shown")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS8 A saved Top sellers without sales data shows Categorías; the saved tab comes back when the data arrive, live", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("top")
		local ok, err = pcall(function()
			salesStub.answer = false
			local root, buttons = BuildAtHouse(nil)
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(cats._active, true, "the list falls back to Categorías")
			AssertEq(top._shown, false, "the Top sellers tab is not shown")
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "top", "the fallback does not overwrite the saved tab")

			salesStub.answer = true
			PublishPricebook()
			AssertEq(top._shown, true, "the data arrive while the window is open: the tab appears by itself")
			AssertEq(top._active, true, "the saved tab comes back")
			AssertEq(root:ModeSwitchForTests().shown, true, "the mode switch is shown again")
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "top", "the saved tab is still top")

			salesStub.answer = false
			PublishPricebook()
			AssertEq(top._shown, false, "the data go away while the window is open: the tab goes")
			AssertEq(cats._active, true, "the list falls back to Categorías again")
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "top", "the saved tab stays")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS9 A choice of Categorías made by the player is not undone when the sales data come back", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("top")
		local ok, err = pcall(function()
			local root, buttons = BuildAtHouse(nil)
			local top, cats = TabNamed(buttons, TOP_LABELS), TabNamed(buttons, CATS_LABELS)
			AssertEq(top._active, true, "the saved tab starts as the mode")
			cats:GetScript("OnClick")()
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "cats", "the player's click saves Categorías")
			salesStub.answer = false
			PublishPricebook()
			salesStub.answer = true
			PublishPricebook()
			AssertEq(cats._active, true, "the player's Categorías stays the mode")
			AssertEq(top._active, false, "the saved choice is no longer Top sellers")
			AssertEq(top._shown, true, "the tab is shown again with the data")
		end)
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)

	Test("TS6 Opening the AH warms the open house ranking (including neutral); login prewarm skips top sellers", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find("WarmTopSellers(RequestTopSellerRows, openHouse)", 1, true) ~= nil,
			"opening the AH warms the open house ranking")
		AssertTrue(frame:find("if openHouse ~= nil or not Agio.IsNeutralAH() then", 1, true) ~= nil,
			"first-opening data prewarm stays own-house only when openHouse is nil")
	end)

	Test("TS10 House change to neutral while warm-up runs: GetTopSellers is not called, own rows clear, loading shows, then rows fill", function()
		Begin(true)
		local restoreTab = SaveBuyTab()
		SetSavedBuyTab("top")
		local PE = Agio.PriceEngine
		local AH = Agio.AH
		local realGetTop, realOpen, realOpenKey = PE.GetTopSellers, AH.GetOpenHouse, AH.GetOpenHouseKey
		local ownList = { { key = "i:2589", salesPerDay = 10, lowest = 100 } }
		local neutralList = { { key = "i:2590", salesPerDay = 20, lowest = 200 } }
		local neutralReady = false
		local neutralCalls = 0
		local onReadyCb = nil
		Agio.PriceEngine.HasSalesData = function(cb, houseKey)
			if houseKey == "neutral" then
				if not neutralReady then
					if cb then onReadyCb = cb end
					return nil
				end
				return true
			end
			return true
		end
		PE.GetTopSellers = function(houseKey)
			if houseKey == "neutral" then
				neutralCalls = neutralCalls + 1
				return neutralList
			end
			return ownList
		end
		local ok, err = pcall(function()
			AH.GetOpenHouse = function() return "faction" end
			AH.GetOpenHouseKey = function() return OpenHouseKeyFor("faction") end
			local root, buttons = Build(function()
				return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
			end)
			root:Refresh()
			AssertEq(TabNamed(buttons, TOP_LABELS)._active, true, "starts on Top sellers at own house")
			loading = {}
			AH.GetOpenHouse = function() return "neutral" end
			AH.GetOpenHouseKey = function() return "neutral" end
			root:RefreshPricesAfterHouseChange()
			AssertEq(neutralCalls, 0, "GetTopSellers(neutral) must not be called while warming up")
			AssertEq(#root:GetBrowseItems(), 0, "own house rows are not left on screen as neutral rows")
			AssertTrue(#loading > 0 and loading[#loading].active == true, "loading state is shown while waiting")
			neutralReady = true
			AssertTrue(type(onReadyCb) == "function", "RefreshTopSellersOffered registered its callback")
			onReadyCb()
			AssertTrue(neutralCalls >= 1, "GetTopSellers(neutral) runs once ranking is ready")
			local items = root:GetBrowseItems()
			AssertEq(#items, 1, "neutral row appears once warm-up ends")
			AssertEq(items[1].id, 2590, "neutral item is shown")
		end)
		PE.GetTopSellers, AH.GetOpenHouse, AH.GetOpenHouseKey = realGetTop, realOpen, realOpenKey
		restoreTab()
		End()
		if not ok then error(err, 0) end
	end)
end
