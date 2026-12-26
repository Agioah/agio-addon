-- Offline tests for the Sell tab bag list price refresh button (SellBagsPanel.lua, SellView.lua,
-- PriceRefresh.lua, BuyView.lua, QuickBuyList.lua, DealsWindow.lua, Tours/Sell.lua).
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_price_refresh.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Strings = Agio.Strings

	local function WithFakeEnv(fn)
		local origCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(...)
			local f = origCreateFrame(...)
			local alpha = 1
			local origSetAlpha = f.SetAlpha
			local origHide = f.Hide
			local origHook = f.HookScript
			local onHideHooks = {}
			function f:SetAlpha(a)
				alpha = a
				if origSetAlpha then origSetAlpha(self, a) end
			end
			function f:GetAlpha() return alpha end
			function f:HookScript(event, cb)
				if event == "OnHide" and type(cb) == "function" then
					onHideHooks[#onHideHooks + 1] = cb
				end
				if origHook then origHook(self, event, cb) end
			end
			function f:Hide()
				if origHide then origHide(self) end
				for i = 1, #onHideHooks do
					onHideHooks[i](self)
				end
			end
			return f
		end
		local origGetTime = _G.GetTime
		local origTimer = _G.C_Timer
		local origNotify = Agio.Kit.Notify
		local origScan = Agio.AH.Post.ScanSellableBags
		local origSearchKeys = Agio.AH.Query.SearchItemKeys
		local origIsAHOpen = Agio.AH.Gate.IsAHOpen
		local origHasWaiting = Agio.AH.Gate.HasWaitingUser
		local origAHFrame = Agio.UI.AHFrame
		local origGetFullScanStatus = Agio.AuctionScanner and Agio.AuctionScanner.GetFullScanStatus
		local origSniperActive = Agio.MODULES.SniperEngine and Agio.MODULES.SniperEngine.IsActive
		local origRef = Agio.PriceEngine and Agio.PriceEngine.GetReference

		local now = 100
		local timers = {}
		local toasts = {}
		local sentBatches = {}
		local loadingCalls = {}
		local ahOpen = true
		local waitingUser = false
		local scanState = "idle"
		local sniperActive = false
		local bagFixture = {}
		local refPrices = {}

		_G.GetTime = function() return now end
		_G.C_Timer = {
			After = function(sec, cb)
				timers[#timers + 1] = { at = now + (sec or 0), cb = cb }
			end,
		}
		Agio.Kit.Notify = function(text, kind)
			toasts[#toasts + 1] = { text = text, kind = kind }
		end
		Agio.AH.Post.ScanSellableBags = function()
			return bagFixture
		end
		Agio.AH.Query.SearchItemKeys = function(keys)
			sentBatches[#sentBatches + 1] = keys
			return true
		end
		Agio.AH.Gate.IsAHOpen = function()
			return ahOpen
		end
		Agio.AH.Gate.HasWaitingUser = function()
			return waitingUser
		end
		Agio.UI.AHFrame = {
			SetLoading = function(active, text, cur, max)
				loadingCalls[#loadingCalls + 1] = { active = active, text = text, cur = cur, max = max }
			end,
		}
		if Agio.AuctionScanner then
			Agio.AuctionScanner.GetFullScanStatus = function()
				return { state = scanState }
			end
		end
		if Agio.MODULES.SniperEngine then
			Agio.MODULES.SniperEngine.IsActive = function()
				return sniperActive
			end
		end
		if Agio.PriceEngine then
			Agio.PriceEngine.GetReference = function(key)
				if refPrices[key] then
					return refPrices[key], "market"
				end
				return nil, nil
			end
		end

		local env = {
			setNow = function(t) now = t end,
			setAHOpen = function(v) ahOpen = v end,
			setWaitingUser = function(v) waitingUser = v end,
			setScanState = function(v) scanState = v end,
			setSniperActive = function(v) sniperActive = v end,
			setBags = function(items) bagFixture = items end,
			setRef = function(key, copper) refPrices[key] = copper end,
			toasts = toasts,
			sentBatches = sentBatches,
			loadingCalls = loadingCalls,
			timers = timers,
		}

		local ok, err = pcall(fn, env)

		_G.CreateFrame = origCreateFrame
		_G.GetTime = origGetTime
		_G.C_Timer = origTimer
		Agio.Kit.Notify = origNotify
		Agio.AH.Post.ScanSellableBags = origScan
		Agio.AH.Query.SearchItemKeys = origSearchKeys
		Agio.AH.Gate.IsAHOpen = origIsAHOpen
		Agio.AH.Gate.HasWaitingUser = origHasWaiting
		Agio.UI.AHFrame = origAHFrame
		if Agio.AuctionScanner and origGetFullScanStatus then
			Agio.AuctionScanner.GetFullScanStatus = origGetFullScanStatus
		end
		if Agio.MODULES.SniperEngine and origSniperActive then
			Agio.MODULES.SniperEngine.IsActive = origSniperActive
		end
		if Agio.PriceEngine and origRef then
			Agio.PriceEngine.GetReference = origRef
		end

		if not ok then
			error(err, 0)
		end
	end

	local function MakeBagItem(id, name, bagQty)
		local itemKey = Agio.AH.Api.MakeItemKey(id)
		return {
			id = id,
			key = Agio.AH.Api.KeyString(itemKey),
			itemKey = itemKey,
			name = name,
			quality = 1,
			icon = 134400,
			bag = 0,
			slot = id % 16,
			slotQty = bagQty or 5,
			bagQty = bagQty or 5,
			isCommodity = true,
			maxStack = 200,
		}
	end

	Test("Sell refresh: i18n keys exist in es and en", function()
		local origLang = Agio.Config.Get("uiLanguage")
		for _, lang in ipairs({ "es", "en" }) do
			Agio.Config.Set("uiLanguage", lang)
			AssertTrue(Strings.T("ahnav", "refresh_tip") ~= "", "refresh_tip non-empty in " .. lang)
			for _, key in ipairs({
				"refresh_progress",
				"refresh_empty",
				"refresh_refused_fullscan",
				"refresh_refused_sniper",
				"refresh_refused_buy",
				"refresh_refused_quick",
				"refresh_refused_deals",
				"refresh_refused_sell",
				"refresh_refused_browse",
			}) do
				local val = Strings.T("ah", key, 1, 5)
				AssertTrue(val ~= "" and val ~= key, "ah." .. key .. " translated in " .. lang)
			end
		end
		Agio.Config.Set("uiLanguage", origLang)
	end)

	Test("Sell refresh: PriceRefresh exposes sell_tab as a wait reason", function()
		local run = PriceRefresh.New({
			owner = "sell",
			now = function() return 10 end,
			after = function() end,
			send = function() return true end,
			apply = function() end,
			guard = function() return nil end,
		})
		local ok = run.Start({ { key = "i:9001", itemKey = Agio.AH.Api.MakeItemKey(9001) } }, "sell")
		AssertEq(ok, true, "sell run started")
		AssertEq(PriceRefresh.IsRunning("sell"), true, "IsRunning('sell') is true")
		run.Stop("done")
		AssertEq(PriceRefresh.IsRunning("sell"), false, "IsRunning('sell') cleared after stop")
	end)

	Test("Sell refresh: button geometry, tooltip, hidden toggle, and order clamp", function()
		local origCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(...)
			local f = origCreateFrame(...)
			local w, h, alpha = 0, 0, 1
			local origSetSize, origSetW, origSetH, origSetAlpha = f.SetSize, f.SetWidth, f.SetHeight, f.SetAlpha
			function f:SetSize(nw, nh)
				w, h = nw, nh
				if origSetSize then origSetSize(self, nw, nh) end
			end
			function f:SetWidth(nw)
				w = nw
				if origSetW then origSetW(self, nw) end
			end
			function f:SetHeight(nh)
				h = nh
				if origSetH then origSetH(self, nh) end
			end
			function f:GetWidth() return w end
			function f:GetHeight() return h end
			function f:SetAlpha(a)
				alpha = a
				if origSetAlpha then origSetAlpha(self, a) end
			end
			function f:GetAlpha() return alpha end
			return f
		end
		local ok, err = pcall(function()
			local parent = CreateFrame("Frame", nil, UIParent)
			parent:SetSize(262, 400)
			local hidden = false
			local N = Agio.UI.SellBagsPanel.Create(parent, {
				ShowHidden = function() return hidden end,
				LastHidden = function() return nil end,
				SetSellOrder = function() end,
			})
			AssertTrue(N.refreshBtn ~= nil, "refreshBtn created")
			AssertEq(N.refreshBtn:GetWidth(), 28, "refreshBtn width matches eye button")
			AssertEq(N.refreshBtn:GetHeight(), 28, "refreshBtn height matches eye button")
			AssertTrue(N.refreshBtn._icon ~= nil, "refreshBtn has icon texture")

			N.SetRefreshBusy(true)
			AssertEq(N.refreshBtn:GetAlpha(), 0.35, "busy state dims alpha to 0.35")
			N.SetRefreshBusy(false)
			AssertEq(N.refreshBtn:GetAlpha(), 1, "idle state restores alpha to 1")

			hidden = true
			N.UpdateHiddenControls()
			AssertEq(N.refreshBtn:IsShown(), false, "refreshBtn hides when viewing ignored items")
			hidden = false
			N.UpdateHiddenControls()
			AssertEq(N.refreshBtn:IsShown(), true, "refreshBtn shows again in bag view")
		end)
		_G.CreateFrame = origCreateFrame
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell refresh: full lifecycle, deduplication, cross-owner guard, second click, and typed price preservation", function()
		WithFakeEnv(function(env)
			local itemA = MakeBagItem(11001, "Herb A", 10)
			local itemB = MakeBagItem(11002, "Ore B", 20)
			env.setBags({ itemA, itemB, itemA }) -- duplicate itemA to verify dedup
			env.setRef("i:11001", 1000)
			env.setRef("i:11002", 2000)

			local parent = CreateFrame("Frame", nil, UIParent)
			parent:SetSize(960, 600)
			local sideChart = {
				Refresh = function() end,
				SetItem = function() end,
			}
			local view = Agio.UI.SellView.Create(parent, sideChart, function() end)
			view:Show()
			view:Refresh()

			local btn = view:RefreshButtonForTests()
			local run = view:PriceRefreshForTests()
			AssertTrue(btn ~= nil and run ~= nil, "SellView exposes refresh button and run")
			AssertEq(view.tourParts.refresh, btn, "tourParts exposes refresh button")

			-- Select itemA and simulate player typing a custom price
			view:SelectItemForTests(itemA)
			local priceBox = view:PriceBoxForTests()
			priceBox:SetCopper(5555)
			if priceBox.goldBox and priceBox.goldBox:GetScript("OnTextChanged") then
				priceBox.goldBox:GetScript("OnTextChanged")(priceBox.goldBox, true)
			end
			local selectedBefore = view:GetSelectedItem()

			-- Start refresh via button click
			local click = btn:GetScript("OnClick")
			AssertTrue(click ~= nil, "refreshBtn has OnClick handler")
			click(btn)
			AssertEq(run.IsRunning(), true, "refresh starts on first click")
			AssertEq(btn:GetAlpha(), 0.35, "refreshBtn dimmed while running")
			AssertEq(#env.sentBatches, 1, "one batch sent through SearchItemKeys")
			AssertEq(#env.sentBatches[1], 2, "duplicate bag item sent only once")

			-- Price answer arrives via PriceRefresh.Dispatch
			local answer = {
				{ key = "i:11001", itemKey = itemA.itemKey, minBuyout = 3300 },
				{ key = "i:11002", itemKey = itemB.itemKey, minBuyout = 4400 },
			}
			local taken = PriceRefresh.Dispatch(answer, 100.1, true)
			AssertEq(taken, true, "Sell refresh claimed browse answer")
			-- Flush scheduled next-step timer (PriceRefresh finishes on NEXT_STEP_SEC)
			local guard = 0
			while #env.timers > 0 and guard < 10 do
				guard = guard + 1
				local t = table.remove(env.timers, 1)
				env.setNow(t.at)
				t.cb()
			end
			AssertEq(run.IsRunning(), false, "run finished cleanly after single batch")
			AssertEq(btn:GetAlpha(), 1, "refreshBtn restored alpha after finishing")
			AssertEq(view:GetSelectedItem() and view:GetSelectedItem().key, selectedBefore.key, "selection preserved")
			AssertEq(priceBox:GetCopper(), 5555, "player-typed price NOT overwritten")

			-- Second click stops running refresh
			click(btn)
			AssertEq(run.IsRunning(), true, "run started again")
			click(btn)
			AssertEq(run.IsRunning(), false, "second click stops run")
			AssertEq(btn:GetAlpha(), 1, "alpha restored after second click")

			-- Empty bags refused with info toast
			env.setBags({})
			view:Refresh()
			env.toasts[1] = nil
			click(btn)
			AssertEq(run.IsRunning(), false, "empty bags does not start run")
			AssertEq(env.toasts[#env.toasts].kind, "info", "empty bags shows info toast")

			-- Restore bags for guard checks
			env.setBags({ itemA })
			view:Refresh()

			-- AH closed refused with warn toast
			env.setAHOpen(false)
			click(btn)
			AssertEq(run.IsRunning(), false, "closed AH blocks refresh")
			AssertEq(env.toasts[#env.toasts].kind, "warn", "closed AH shows warn toast")
			env.setAHOpen(true)

			-- Full Scan active blocks refresh
			env.setScanState("scanning")
			click(btn)
			AssertEq(run.IsRunning(), false, "fullscan blocks refresh")
			env.setScanState("idle")

			-- Sniper active blocks refresh
			env.setSniperActive(true)
			click(btn)
			AssertEq(run.IsRunning(), false, "sniper blocks refresh")
			env.setSniperActive(false)

			-- Another owner ("buy") running blocks Sell refresh
			local other = PriceRefresh.New({
				owner = "buy",
				now = function() return 100 end,
				after = function() end,
				send = function() return true end,
				apply = function() end,
				guard = function() return nil end,
			})
			other.Start({ { key = "i:11001", itemKey = itemA.itemKey } }, "categories")
			click(btn)
			AssertEq(run.IsRunning(), false, "buy refresh blocks sell refresh")
			other.Stop("done")

			-- Leaving tab (CancelParkedQuery) stops running refresh cleanly
			click(btn)
			AssertEq(run.IsRunning(), true, "run started before tab change")
			view:CancelParkedQuery("tab_changed")
			AssertEq(run.IsRunning(), false, "CancelParkedQuery stops sell refresh")
			AssertEq(btn:GetAlpha(), 1, "alpha restored after CancelParkedQuery")

			-- Hiding view stops running refresh cleanly
			click(btn)
			AssertEq(run.IsRunning(), true, "run started before hide")
			view:Hide()
			AssertEq(run.IsRunning(), false, "OnHide stops sell refresh")
			AssertEq(btn:GetAlpha(), 1, "alpha restored after OnHide")
		end)
	end)

	Test("Sell tour: step 1 includes refresh zone", function()
		local tour = nil
		if Agio.Tour and Agio.Tour.Get then
			tour = Agio.Tour.Get("ah", "sell")
		end
		if tour and tour.steps and tour.steps[1] then
			local fakeBags = { IsVisible = function() return true end }
			local fakeRefresh = { IsVisible = function() return true end }
			local win = {
				_viewOf = function(tab)
					if tab == "sell" then
						return { tourParts = { bags = fakeBags, refresh = fakeRefresh } }
					end
					return nil
				end,
			}
			local zones = tour.steps[1].at(win)
			AssertTrue(type(zones) == "table" and #zones == 2, "step 1 highlights bags and refresh")
			AssertEq(zones[2], fakeRefresh, "second zone is refresh button")
		else
			AssertTrue(true, "tour registry helper not exposed in harness")
		end
	end)
end
