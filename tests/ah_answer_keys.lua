-- Offline tests of the answer keys of the Sniper: while it waits for the answer of one item, a late answer of another item
-- (the Buy tab's price refresh, for one) changes nothing, and its own answer is read. The client events are delivered by
-- Agio.Events.FireWoWEventForTests, the offers and the log are faked. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Sniper = Agio.MODULES.SniperEngine

	Test("Sniper answers: while it waits for one item, a late answer of another item changes nothing, its own is read", function()
		Sniper.ResetForTests()
		local realOffers, realLog, realOwner = Agio.AH.Query.GetSearchOffers, Agio.Log, Agio.AH.Query.SearchOwner
		Agio.AH.Query.SearchOwner = function() return "sniper" end
		local read, logs = 0, {}
		Agio.AH.Query.GetSearchOffers = function()
			read = read + 1
			return {}, false
		end
		Agio.Log = function(level, _, evt)
			logs[#logs + 1] = { level = level, evt = evt }
		end
		local ok, err = pcall(function()
			local item = { key = "i:2589", name = "Linen", itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 } }
			Sniper.WaitAnswerForTests(item)
			local waiting = Sniper.GetState()

			-- A late answer of another item: an item key, then a commodity answer that names another item id.
			Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2592, itemLevel = 0, itemSuffix = 0 })
			Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 2592)
			AssertEq(read, 0, "no offer of another item is read")
			AssertEq(Sniper.GetState(), waiting, "the Sniper keeps waiting for its own answer")
			local ignored = false
			for _, l in ipairs(logs) do
				if l.evt == "search.answer.other" and l.level == "debug" then
					ignored = true
				end
			end
			AssertTrue(ignored, "the ignored answer is logged at debug")

			-- Its own answer: the offers are read and the Sniper goes on.
			Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2589, itemLevel = 0, itemSuffix = 0 })
			AssertEq(read, 1, "its own answer is read once")
			AssertTrue(Sniper.GetState() ~= waiting, "its own answer moves the Sniper on")
		end)
		Agio.AH.Query.GetSearchOffers, Agio.Log, Agio.AH.Query.SearchOwner = realOffers, realLog, realOwner
		Sniper.ResetForTests()
		AssertTrue(ok, tostring(err))
	end)
end
