-- Offline tests of what price alerts (#222) do when the house opens, driven by the client's own events with the real
-- gate. Every module listens to them, so this file runs after the tests that build their windows.
return function(Test, AssertEq, AssertTrue)
	-- Saves alerts on a list, opens the house with the real events and runs the timers on demand.
	local function WithVisit(alerts, fn)
		local api, gate = Agio.AH.Api, Agio.AH.Gate
		local saved = { db = Agio.db.shoppingLists, timer = _G.C_Timer, has = api.Has, query = api.QueryOwnedAuctions,
			ready = gate.IsReadyToSend, waiting = gate.HasWaitingUser, catalog = Agio.ItemCatalog.Get }
		local visit = { sent = 0, asked = {}, waiting = false, timers = {} }
		local items = {}
		for id, copper in pairs(alerts) do
			items[#items + 1] = { id = id, alertCopper = copper }
		end
		Agio.db.shoppingLists = { { name = "L", items = items } }
		_G.C_Timer = { After = function(_, f) visit.timers[#visit.timers + 1] = f end }
		Agio.AH.Query.ResetOwnedForTests()
		api.Has = function(name) return name == "QueryOwnedAuctions" or saved.has(name) end
		api.QueryOwnedAuctions = function() visit.sent = visit.sent + 1 return true end
		gate.IsReadyToSend = function() return true end
		gate.HasWaitingUser = function() return visit.waiting end
		Agio.ItemCatalog.Get = function(id) visit.asked[id] = true end
		function visit.open() Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW") end
		function visit.close()
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		end
		function visit.tick(n)
			for _ = 1, n or 1 do
				local due = visit.timers
				visit.timers = {}
				for i = 1, #due do
					Agio.SafeCall("test", "timer", due[i])
				end
			end
		end
		visit.close()
		local ok, err = pcall(fn, visit)
		visit.close()
		visit.tick()
		Agio.AH.Query.ResetOwnedForTests()
		Agio.db.shoppingLists, _G.C_Timer, api.Has, api.QueryOwnedAuctions = saved.db, saved.timer, saved.has, saved.query
		gate.IsReadyToSend, gate.HasWaitingUser, Agio.ItemCatalog.Get = saved.ready, saved.waiting, saved.catalog
		Agio.MODULES.BuyAlerts.Refresh()
		if not ok then error(err, 0) end
	end

	Test("BuyAlerts #222: opening the house asks once for the own auctions, behind the player (review P-2)", function()
		WithVisit({ [14047] = 100000 }, function(visit)
			visit.waiting = true
			visit.open()
			AssertEq(visit.sent, 0, "nothing goes out while the house opens")
			visit.tick(3)
			AssertEq(visit.sent, 0, "a waiting player request goes first")
			visit.waiting = false
			visit.tick(3)
			AssertEq(visit.sent, 1, "asked")
			visit.open()
			visit.tick(3)
			AssertEq(visit.sent, 1, "once per visit")
			visit.close()
			visit.open()
			visit.tick(3)
			AssertEq(visit.sent, 2, "again on the next visit")
		end)
	end)

	Test("BuyAlerts #222: no alert asks nothing, and a refused request is not asked again (review P-2)", function()
		WithVisit({}, function(visit)
			visit.open()
			visit.tick(3)
			AssertEq(visit.sent, 0, "no alert, no request")
		end)
		WithVisit({ [14047] = 100000 }, function(visit)
			local refused = 0
			Agio.AH.Api.QueryOwnedAuctions = function() refused = refused + 1 return false end
			visit.open()
			visit.tick(10)
			AssertEq(refused, 1, "no retry loop")
			local hits = Agio.MODULES.BuyAlerts.CheckBrowse({ { id = 14047, itemKey = { itemID = 14047 }, minPrice = 50000, isOwner = true } })
			AssertEq(hits, nil, "without the list, a row with the player's auction stays silent")
		end)
	end)

	Test("BuyAlerts #222: opening the house asks for the data of the alerted items (review P-4)", function()
		WithVisit({ [14047] = 100000 }, function(visit)
			visit.open()
			AssertTrue(visit.asked[14047], "the item is requested on opening")
		end)
	end)
end
