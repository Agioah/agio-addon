-- Offline tests for the Auction House adapters (Agio.AH.Api, Gate, Post, Refresh). Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_services.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Refusal = Agio.Enums.PurchaseRefusal

	Test("AH.Gate.CanSend: refuses with the PurchaseRefusal enum while busy or throttled, and allows otherwise", function()
		local prevAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end }
		Agio.AH.Gate.SetStateForTests(true, false)
		local ok, why = Agio.AH.Gate.CanSend("search")
		AssertEq(ok, true, "ready and idle: allowed")
		AssertEq(why, nil, "no refusal")
		Agio.AH.Gate.SetStateForTests(true, true)
		ok, why = Agio.AH.Gate.CanSend("bid")
		AssertEq(ok, false, "busy: refused")
		AssertEq(why, Refusal.BUSY, "busy refusal")
		Agio.AH.Gate.SetStateForTests(true, false)
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return false end }
		ok, why = Agio.AH.Gate.CanSend("post")
		AssertEq(ok, false, "throttled: refused")
		AssertEq(why, Refusal.THROTTLED, "throttled refusal")
		AssertEq(Agio.AH.Gate.AH_BUSY_TIMEOUT, 5, "the busy safety timeout is 5 s")
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(false, false)
	end)

	Test("AH.Post.ClampPostUnits: whole units in [1, cap], NaN and junk post one unit; the cap is 500", function()
		local Post = Agio.AH.Post
		AssertEq(Post.MAX_POST_QTY, 500, "posting cap: 1000 in one message disconnects the player")
		AssertEq(Post.ClampPostUnits(5), 5, "plain value")
		AssertEq(Post.ClampPostUnits(0), 1, "zero becomes one")
		AssertEq(Post.ClampPostUnits("abc"), 1, "junk becomes one")
		AssertEq(Post.ClampPostUnits(0 / 0), 1, "NaN becomes one")
		AssertEq(Post.ClampPostUnits(7.9), 7, "floored")
		AssertEq(Post.ClampPostUnits(5000, Post.MAX_POST_QTY), 500, "clamped to the cap")
	end)

	Test("AH.Api: durations, key strings and missing client functions are handled without raising", function()
		local Api = Agio.AH.Api
		AssertEq(Api.DurationToIndex(2), 1, "2h")
		AssertEq(Api.DurationToIndex(24), 3, "24h")
		AssertEq(Api.IndexToHours(3), 24, "index 3")
		AssertEq(Api.KeyString({ itemID = 2589 }), "i:2589", "plain key")
		AssertEq(Api.KeyString({ itemID = 2589, itemSuffix = 5 }), "i:2589:5", "suffix key")
		local prevAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = nil
		AssertEq(Api.IsAvailable(), false, "no API")
		AssertEq(Api.IsMessageSystemReady(), false, "no API: not ready")
		AssertEq(Api.GetBrowseResults(), nil, "no API: no results")
		AssertEq(Api.SendBrowseQuery({}), false, "no API: nothing sent")
		_G.C_AuctionHouse = prevAH
	end)

	Test("AH.Refresh: R runs at once every time (no cooldown), a throttled client still runs it, the status has no cooldown", function()
		local Refresh = Agio.AH.Refresh
		local prevAH, prevGetTime = _G.C_AuctionHouse, _G.GetTime
		local clock = 100
		_G.GetTime = function() return clock end
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return false end }
		local performed = 0
		Refresh.Bind({ perform = function() performed = performed + 1 end })
		local Source = Agio.Enums.RefreshSource
		AssertEq(Refresh.RequestRefresh(Source.BUTTON), true, "first press runs")
		AssertEq(Refresh.RequestRefresh(Source.HOTKEY), true, "a second press in the same instant runs too")
		AssertEq(performed, 2, "both presses perform the tab's refresh (the gate parks the query)")
		AssertEq(Refresh.GetStatus().state, Agio.Enums.RefreshState.IDLE, "no COOLDOWN state exists")
		AssertEq(Refresh.GetStatus().cooldownRemaining, nil, "no cooldown is reported")
		AssertEq(Refresh.REFRESH_COOLDOWN, nil, "no cooldown constant")
		Refresh.Bind(nil)
		AssertEq(Refresh.RequestRefresh(Source.BUTTON), false, "unbound: nothing runs")
		_G.C_AuctionHouse, _G.GetTime = prevAH, prevGetTime
	end)

	-- ---------------------------------------------------------------------------
	-- The services reach the client only through Agio.AH.Api: the clock, timers, combat, popups and bag locations.
	-- ---------------------------------------------------------------------------

	Test("AH.Api client adapters: the clock, the timer, combat and the popup are read at the call, and absent ones are safe", function()
		local saved = { _G.GetTime, _G.C_Timer, _G.InCombatLockdown, _G.StaticPopup_Hide, _G.ItemLocation }
		local ok, err = pcall(function()
			_G.GetTime = nil
			AssertEq(Agio.AH.Api.Now(), nil, "no clock: nil, the caller keeps its own default")
			_G.GetTime = function() return 42.5 end
			AssertEq(Agio.AH.Api.Now(), 42.5, "the clock is read when called")

			_G.C_Timer = nil
			AssertEq(Agio.AH.Api.After(1, function() end), false, "no timer: nothing is scheduled, the caller runs at once")
			local fired = nil
			_G.C_Timer = { After = function(sec, fn) fired = { sec = sec, fn = fn } end }
			AssertEq(Agio.AH.Api.After(0.5, function() end), true, "a timer: scheduled")
			AssertEq(fired.sec, 0.5, "the delay is passed on")

			_G.InCombatLockdown = nil
			AssertEq(Agio.AH.Api.InCombat(), false, "no combat call: not in combat")
			_G.InCombatLockdown = function() return true end
			AssertEq(Agio.AH.Api.InCombat(), true, "in combat when the client says so")

			_G.StaticPopup_Hide = nil
			Agio.AH.Api.HideStaticPopup("AUCTION_HOUSE_POST_ERROR")
			local hidden = nil
			_G.StaticPopup_Hide = function(which) hidden = which end
			Agio.AH.Api.HideStaticPopup("AUCTION_HOUSE_POST_ERROR")
			AssertEq(hidden, "AUCTION_HOUSE_POST_ERROR", "the named popup is hidden")

			_G.ItemLocation = nil
			AssertEq(Agio.AH.Api.CanLocateBagItems(), false, "no ItemLocation: cannot locate")
			_G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
			AssertEq(Agio.AH.Api.CanLocateBagItems(), true, "ItemLocation with CreateFromBagAndSlot: can locate")
		end)
		_G.GetTime, _G.C_Timer, _G.InCombatLockdown, _G.StaticPopup_Hide, _G.ItemLocation = saved[1], saved[2], saved[3], saved[4], saved[5]
		if not ok then error(err, 0) end
	end)

	Test("AH.Post.CalculateDeposit: a bag row's location reaches the client's deposit call, the 100 c placeholder only without an answer", function()
		local Post, Api = Agio.AH.Post, Agio.AH.Api
		local saved = { _G.C_AuctionHouse, _G.ItemLocation }
		local ok, err = pcall(function()
			local asked = {}
			-- ItemLocation is a mixin: the client's call is a colon call, so the first argument is the ItemLocation itself.
			_G.ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
			_G.C_AuctionHouse = {
				CalculateItemDeposit = function(loc, idx, qty)
					asked[#asked + 1] = { kind = "item", loc = loc, idx = idx, qty = qty }
					return 1050
				end,
				CalculateCommodityDeposit = function(itemID, idx, qty)
					asked[#asked + 1] = { kind = "commodity", itemID = itemID, idx = idx, qty = qty }
					return 1050
				end,
			}
			-- A bag row with its location: the client's deposit for that slot, the 8 h index and the units asked, no placeholder.
			local loc = Api.ItemLocationFromBagSlot(1, 4)
			local dep, known = Post.CalculateDeposit(loc, false, 2589, 8, 3)
			AssertEq(dep, 1050, "the client's deposit is shown, not the 100 c placeholder")
			AssertEq(known, true, "a calculated deposit is known")
			AssertEq(asked[1].kind, "item", "a non-commodity asks the item call")
			AssertEq(asked[1].loc.bag, 1, "the bag of the row is passed")
			AssertEq(asked[1].loc.slot, 4, "the slot of the row is passed")
			AssertEq(asked[1].idx, Api.DurationToIndex(8), "the duration is the client's index")
			AssertEq(asked[1].qty, 3, "the units are passed")

			-- A commodity needs no location: the commodity call answers with none.
			dep, known = Post.CalculateDeposit(nil, true, 2589, 24, 10)
			AssertEq(dep, 1050, "a commodity is calculated without a location")
			AssertEq(known, true, "a commodity deposit is known")
			AssertEq(asked[2].kind, "commodity", "a commodity asks the commodity call")
			AssertEq(asked[2].idx, Api.DurationToIndex(24), "the 24 h index")

			-- No location for a non-commodity: the placeholder, not known.
			dep, known = Post.CalculateDeposit(nil, false, 2589, 8, 1)
			AssertEq(dep, 100, "no location: the placeholder")
			AssertEq(known, false, "the placeholder is not a known deposit")

			-- The client gives no answer for the location: the placeholder too.
			_G.C_AuctionHouse.CalculateItemDeposit = function() return nil end
			dep, known = Post.CalculateDeposit(loc, false, 2589, 8, 1)
			AssertEq(dep, 100, "no answer from the client: the placeholder")
			AssertEq(known, false, "no answer is not a known deposit")
		end)
		_G.C_AuctionHouse, _G.ItemLocation = saved[1], saved[2]
		if not ok then error(err, 0) end
	end)

	Test("AH services: the buy and post services name no client global of their own (only Agio.AH.Api reaches the client)", function()
		local function Read(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local text = fh:read("*a")
			fh:close()
			return (text:gsub("\r\n", "\n"))
		end
		local banned = { "GetTime", "C_Timer", "InCombatLockdown", "StaticPopup_Hide", "ItemLocation", "C_AuctionHouse", "C_Item", "C_Container" }
		for _, path in ipairs({
			"Agio_AH/Modules/Services/AuctionPostService.lua",
			"Agio_AH/Modules/Services/AuctionBuyService.lua",
		}) do
			-- Comments and text are not code: a comment or a log message may name the client function it explains.
			local code = {}
			for line in (Read(path) .. "\n"):gmatch("(.-)\n") do
				local bare = line:gsub('"[^"]*"', '""'):gsub("%-%-.*$", "")
				code[#code + 1] = bare
			end
			local src = table.concat(code, "\n")
			for name in src:gmatch("_G%.([%w_]+)") do
				AssertTrue(name == "Agio", path .. " reads _G." .. name .. ": the client goes through Agio.AH.Api")
			end
			for _, name in ipairs(banned) do
				AssertEq(src:find("%f[%w_]" .. name .. "%f[^%w_]"), nil, path .. " names " .. name .. ": the client goes through Agio.AH.Api")
			end
		end
	end)
end
