-- Offline tests for the live prices (Core/PriceFeed.lua): who is told, about which items, how often, and what a closed
-- window hears when it is shown again. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Feed = Agio.PriceFeed
	local EVENTS = Agio.Contracts.EVENTS

	-- A window with the three things the feed reads from a frame.
	local function Window(shown)
		local w = { shown = shown, hooks = {} }
		function w.IsVisible() return w.shown end
		function w.IsShown() return w.shown end
		function w.HookScript(_, event, fn) w.hooks[event] = fn end
		function w.Show() w.shown = true; w.hooks.OnShow() end
		return w
	end

	-- Runs fn(env) with a clean feed, a fake timer and no open house; everything is put back.
	local function WithFeed(fn)
		local savedTimer, savedHouse = _G.C_Timer, Agio.AH.GetOpenHouseKey
		local restore = Feed.SwapForTests()
		local env = { timers = {}, house = "horde" }
		_G.C_Timer = { After = function(sec, cb) env.timers[#env.timers + 1] = { sec = sec, cb = cb } end }
		Agio.AH.GetOpenHouseKey = function() return env.house end
		function env.Frame()
			local due = env.timers
			env.timers = {}
			for i = 1, #due do due[i].cb() end
		end
		function env.Subscribe(name, opts)
			local got = {}
			opts.onChange = function(keys) got[#got + 1] = keys and table.concat(keys, ",") or "all" end
			Feed.Subscribe(name, opts)
			return got
		end
		local ok, err = pcall(fn, env)
		_G.C_Timer, Agio.AH.GetOpenHouseKey = savedTimer, savedHouse
		restore()
		if not ok then error(err, 0) end
	end


	-- Runs fn with the client's commodity answer of one item holding these rows (the rows the client lists, sorted by price).
	local function WithCommodityRows(rows, fn)
		local saved = _G.C_AuctionHouse
		_G.C_AuctionHouse = {
			GetNumCommoditySearchResults = function() return #rows end,
			GetCommoditySearchResultInfo = function(_, i) return rows[i] end,
		}
		local ok, err = pcall(fn)
		_G.C_AuctionHouse = saved
		if not ok then
			error(err, 0)
		end
	end
	Test("Live prices: an open window hears once per frame, only about its own items that moved", function()
		WithFeed(function(env)
			local got = env.Subscribe("w", { frame = Window(true), uses = function(key) return key ~= "i:9" end })
			Feed.Publish({ ["i:1"] = 100, ["i:9"] = 5 }, "browse")
			Feed.Publish({ ["i:2"] = 200 }, "search")
			AssertEq(#got, 0, "nothing before the frame ends")
			env.Frame()
			AssertEq(#got, 1, "two sources, one delivery")
			AssertEq(got[1], "i:1,i:2", "its two items, not the one it does not use")
			Feed.Publish({ ["i:1"] = 100, ["i:2"] = 200 }, "browse")
			AssertEq(#env.timers, 0, "the same prices wake nothing")
			Feed.Publish({ ["i:9"] = 6 }, "browse")
			AssertEq(#env.timers, 0, "an item nobody shows wakes nothing")
			Feed.Publish({ ["i:1"] = 0 }, "search")
			env.Frame()
			AssertEq(got[2], "i:1", "an item that sold out is a change")
			AssertEq(Feed.Live()["i:1"], 0, "kept as 0: seen with no offers")
			AssertEq(Feed.Live()["i:3"], nil, "nil: never read")
		end)
	end)

	Test("Live prices: a closed window does no work and hears once when it is shown again", function()
		WithFeed(function(env)
			local w = Window(false)
			local got = env.Subscribe("w", { frame = w })
			Feed.Publish({ ["i:1"] = 100 }, "browse")
			Feed.Publish({ ["i:2"] = 100 }, "browse")
			AssertEq(#env.timers, 0, "closed: nothing is queued")
			w:Show()
			env.Frame()
			AssertEq(table.concat(got, "|"), "all", "one delivery for everything it missed")
			w.shown = false
			w:Show()
			AssertEq(#env.timers, 0, "nothing missed: a new show does nothing")
		end)
	end)

	Test("Live prices: a window closed before its delivery hears it on the next show; one that reads on show is not told twice", function()
		WithFeed(function(env)
			local w, reader = Window(true), Window(false)
			local got = env.Subscribe("w", { frame = w, interval = 0.5 })
			local readerGot = env.Subscribe("reader", { frame = reader, readsOnShow = true })
			Feed.Publish({ ["i:1"] = 100 }, "search")
			AssertEq(env.timers[1].sec, 0.5, "the window's own interval")
			w.shown = false
			env.Frame()
			AssertEq(#got, 0, "closed meanwhile: no work")
			w:Show()
			reader:Show()
			env.Frame()
			AssertEq(got[1], "all", "delivered on the show")
			AssertEq(#readerGot, 0, "the other window already read its prices")
		end)
	end)

	Test("Live prices: a Full Scan is one delivery per open window that reads the house, and empties the live prices", function()
		WithFeed(function(env)
			local own = env.Subscribe("own", { frame = Window(true), usesHouse = function(house) return house == "horde" end })
			local neutral = env.Subscribe("neutral", { frame = Window(true), usesHouse = function(house) return house == "neutral" end })
			local live = Feed.Live()
			Feed.Publish({ ["i:1"] = 100 }, "browse")
			Agio.Events.Emit(EVENTS.HOUSE_PRICES_UPDATED, { house = "horde", source = "fullscan" })
			env.Frame()
			AssertEq(table.concat(own, "|"), "all", "one delivery")
			AssertEq(#neutral, 0, "the window of another house is not told")
			AssertEq(next(live), nil, "the stores answer from now on")
			AssertTrue(live == Feed.Live(), "the map is the same table for every list")
		end)
	end)

	Test("Live prices: a change of house forgets the prices of the other one", function()
		WithFeed(function()
			Feed.Publish({ ["i:1"] = 100 }, "browse")
			Agio.Events.Emit("AH_HOUSE_CHANGED")
			AssertEq(Feed.Live()["i:1"], nil, "never shown in the other house")
		end)
	end)

	Test("Live prices: a window that shows ages also hears about a reading that left the price as it was", function()
		WithFeed(function(env)
			local ages = env.Subscribe("ages", { frame = Window(true), everyReading = true })
			Feed.Publish({ ["i:1"] = 100 }, "refresh")
			env.Frame()
			Feed.Publish({ ["i:1"] = 100 }, "refresh")
			env.Frame()
			AssertEq(#ages, 2, "both readings")
		end)
	end)

	Test("Live prices: a search answer is published by the query service, whoever asked for it", function()
		WithFeed(function(env)
			local got = env.Subscribe("w", { frame = Window(true) })
			WithCommodityRows({ { unitPrice = 4200 } }, function()
				Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 990071)
			end)
			env.Frame()
			AssertEq(got[1], "i:990071", "told about the item of the answer")
			AssertEq(Feed.Live()["i:990071"], 4200, "at its cheapest unit price")
			Agio.AH.Query.RecordSearchAbsent("i:990071")
			env.Frame()
			AssertEq(Feed.Live()["i:990071"], 0, "an absence: none for sale")
		end)
	end)
end
