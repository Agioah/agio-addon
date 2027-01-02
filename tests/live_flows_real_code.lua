-- Offline tests of the nine Auction House flows (Agio_LiveTests, group "flows") over Agio's real code and a simulated client
-- (live_flows_client.lua, in the same folder).

local here = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/"):match("^(.*/)") or ""
local Client = assert(loadfile(here .. "live_flows_client.lua"))()

return function(Test, AssertEq)
	local Agio = _G.Agio
	local FLOWS = {
		"flow-search-text", "flow-multi-search", "flow-category-pages", "flow-offers-order", "flow-refresh",
		"flow-sell-read", "flow-my-auctions", "flow-sniper", "flow-cleanup",
	}
	local LINEN, COPPER = Client.LINEN, Client.COPPER

	-- Compares the statuses; the message of a failure names every flow that differs, with its reason.
	local function Check(got, want)
		local wrong = {}
		for _, name in ipairs(FLOWS) do
			local w, g = want[name], got[name]
			if w and (g == nil or g.status ~= w) then
				wrong[#wrong + 1] = name .. ": want " .. w .. ", got " .. (g and (g.status .. " (" .. g.reason .. ")") or "nothing")
			end
		end
		if #wrong > 0 then
			error("\n    " .. table.concat(wrong, "\n    "), 0)
		end
	end

	local function All(status, except)
		local want = {}
		for _, name in ipairs(FLOWS) do
			want[name] = (except and except[name]) or status
		end
		return want
	end

	-- All nine flows over a healthy Agio. No request may go out while the client is busy: the game drops it.
	local function Healthy(name, opts, except)
		Test("live flows, healthy Agio: " .. name, function()
			Client.Session(opts, function(s)
				Check(s.Run("flows"), All("pass", except))
				AssertEq(s.dropped, 0, "requests sent while the client was busy")
			end)
		end)
	end

	-- A broken Agio: each named flow must fail.
	local function Broken(name, command, patch, opts, status)
		Test("live flows, broken Agio: " .. name, function()
			opts = opts or {}
			opts.patch = patch
			Client.Session(opts, function(s)
				local want = {}
				for flow in command:gmatch("%S+") do
					want[flow] = status or "fail"
				end
				Check(s.Run(command), want)
			end)
		end)
	end

	local function OwnAuctions()
		return {
			{ auctionID = 71, status = 0, itemKey = { itemID = LINEN }, quantity = 20, buyoutAmount = 500 },
			{ auctionID = 72, status = 0, itemKey = { itemID = COPPER }, quantity = 1, buyoutAmount = 90 },
			{ auctionID = 73, status = 1, itemKey = { itemID = COPPER }, quantity = 3, buyoutAmount = 30 },
			{ auctionID = 74, status = 0, itemKey = { itemID = LINEN }, quantity = 1, bidAmount = 40 }, -- a bid and no buyout
		}
	end

	local function Prices(...)
		local out = {}
		for i, price in ipairs({ ... }) do
			out[i] = { unitPrice = price, quantity = i, containsOwnerItem = false, numOwnerItems = 0 }
		end
		return out
	end

	-- ---------------------------------------------------------------------------
	-- Healthy Agio: the client
	-- ---------------------------------------------------------------------------

	Healthy("the client is ready at once", {})
	Healthy("the client is busy 0.2 s after each answer", { busy = 0.2 })
	Healthy("the client is busy 1 s after each answer", { busy = 1 })
	Healthy("the client is busy 3 s after each answer", { busy = 3 })
	Healthy("the client is busy 5 s when the run starts", { firstBusy = 5, busy = 1 })
	Healthy("every answer comes twice", { repeated = true })
	Healthy("every answer comes twice and the client is busy 1 s", { repeated = true, busy = 1 })
	Healthy("the answer of an earlier search comes first", { late = true })
	Healthy("another addon searches too", { foreign = true })
	Healthy("another addon searches too and the client is busy 1 s", { foreign = true, busy = 1 })

	for _, flow in ipairs({ "flow-search-text", "flow-multi-search", "flow-category-pages", "flow-sniper" }) do
		Test("live flows, healthy Agio: " .. flow .. " alone, the answer of an earlier search comes first", function()
			Client.Session({ late = true }, function(s)
				Check(s.Run(flow), { [flow] = "pass" })
			end)
		end)
	end

	-- ---------------------------------------------------------------------------
	-- Healthy Agio: what the player has on screen
	-- ---------------------------------------------------------------------------

	Healthy("the player has auctions of their own", { owned = OwnAuctions() })
	Healthy("own auctions and a busy client", { owned = OwnAuctions(), busy = 1 })
	Healthy("own offer, by containsOwnerItem", { offers = { { unitPrice = 10, quantity = 2, containsOwnerItem = true, numOwnerItems = 2 }, { unitPrice = 20, quantity = 2 } } })
	Healthy("own offer, by numOwnerItems only", { offers = { { unitPrice = 10, quantity = 2, numOwnerItems = 2 }, { unitPrice = 20, quantity = 2 } } })
	Healthy("the first offer is far too cheap", { offers = Prices(10, 100, 101, 102, 103) })
	Healthy("the first offer is half of the median", { offers = Prices(50, 99, 101, 102) })
	Healthy("one offer", { offers = Prices(10) })
	Healthy("no offer", { offers = {} }, { ["flow-offers-order"] = "na", ["flow-sell-read"] = "na" })
	Healthy("two offers at one price", { offers = { { unitPrice = 50, quantity = 1 }, { unitPrice = 100, quantity = 2 }, { unitPrice = 100, quantity = 3 }, { unitPrice = 102, quantity = 4 } } })
	local many = {}
	for i = 1, 120 do many[i] = { unitPrice = i * 10, quantity = 1 } end
	Healthy("120 offers (Agio reads 80)", { offers = many })
	Healthy("a category with one page and one item at two levels", {
		onePage = true, categoryRows = { Client.Row(7000, 5, 45), Client.Row(7000, 9, 60) },
	})
	for _, busy in ipairs({ 0, 1, 3 }) do
		local suffix = ", busy " .. busy .. " s"
		busy = busy > 0 and busy or nil
		Healthy("R on a list" .. suffix, { refresh = "browse", busy = busy })
		Healthy("R on My auctions" .. suffix, { refresh = "owned", busy = busy })
		Healthy("R with no item selected" .. suffix, { refresh = "nothing", busy = busy }, { ["flow-refresh"] = "na" })
	end

	-- ---------------------------------------------------------------------------
	-- Healthy Agio: the Sniper, purchases and single runs
	-- ---------------------------------------------------------------------------

	for _, busy in ipairs({ 0, 1, 3 }) do
		for _, wasOn in ipairs({ true, false }) do
			Test("live flows, healthy Agio: the Sniper is left " .. (wasOn and "on" or "off") .. ", busy " .. busy .. " s", function()
				Client.Session({ busy = busy > 0 and busy or nil }, function(s)
					local Sniper = Agio.MODULES.SniperEngine
					if wasOn then Sniper.Start() end
					Check(s.Run("flow-sniper"), { ["flow-sniper"] = "pass" })
					AssertEq(Sniper.IsActive() == true, wasOn, "the Sniper is as the player left it")
				end)
			end)
		end
	end
	Test("live flows, healthy Agio: the Sniper's first answer takes more than 10 s", function()
		Client.Session({ firstBusy = 11, busy = 3 }, function(s)
			Check(s.Run("flow-sniper"), { ["flow-sniper"] = "pass" })
		end)
	end)
	Test("live flows, healthy Agio: R never runs while a purchase waits for the player", function()
		local calls = 0
		Client.Session({ patch = function(set)
			set(Agio.AH.Gate, "IsPurchaseHeld", function() return true end)
			set(Agio.AH.Refresh, "RequestRefresh", function() calls = calls + 1 return true end)
		end }, function(s)
			Check(s.Run("flow-refresh"), { ["flow-refresh"] = "na" })
			AssertEq(calls, 0, "refreshes")
		end)
	end)
	for _, second in ipairs({ "flow-cleanup", "flows" }) do
		Test("live flows, healthy Agio: the player changes a setting after a single run, then runs " .. second, function()
			Client.Session({}, function(s)
				s.Run("flow-search-text")
				local before = Agio.db.ahQtyUnit
				Agio.db.ahQtyUnit = "changed by the player"
				local got = s.Run(second)
				Agio.db.ahQtyUnit = before
				Check(got, { ["flow-cleanup"] = "pass" })
			end)
		end)
	end

	Test("live flows, healthy Agio: the player turns the Sniper on, then runs flow-cleanup alone", function()
		Client.Session({}, function(s)
			s.Run("flow-sniper")
			Agio.MODULES.SniperEngine.Start()
			Check(s.Run("flow-cleanup"), { ["flow-cleanup"] = "pass" })
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Broken Agio
	-- ---------------------------------------------------------------------------

	local function EachOffer(change)
		return function(set)
			local real = Agio.AH.Query.GetSearchOffers
			set(Agio.AH.Query, "GetSearchOffers", function(...)
				local list, more = real(...)
				for i = 1, #list do change(list[i], i) end
				return list, more
			end)
		end
	end
	local function EachOwned(change)
		return function(set)
			local real = Agio.AH.Query.GetOwnedList
			set(Agio.AH.Query, "GetOwnedList", function(...)
				local list = real(...)
				for i = 1, #list do change(list[i], i) end
				return list
			end)
		end
	end
	local function Items(change)
		return function(set)
			local real = Agio.AH.Query.GetBrowseItems
			set(Agio.AH.Query, "GetBrowseItems", function(...) return change(real(...)) end)
		end
	end
	local function Dropped(list) table.remove(list) return list end
	local function Twice(list) list[#list + 1] = list[1] return list end

	local LISTS = "flow-search-text flow-multi-search flow-category-pages"
	Broken("the lists are empty", LISTS, Items(function() return {} end))
	Broken("the lists lose a row", LISTS, Items(Dropped))
	Broken("the lists show a row twice", LISTS, Items(Twice))
	Broken("the search with several texts raises an error", "flow-multi-search", function(set)
		set(Agio.MODULES.SearchBatches, "Start", function() error("broken") end)
	end)
	Broken("the search by item keys finds nothing", "flow-multi-search", nil, { keyRows = {} }, "na")
	Broken("the rest of a category never comes", "flow-category-pages", function(set)
		set(Agio.AH.Query, "RequestMoreBrowse", function() return true end)
	end)
	Broken("prices times 7", "flow-offers-order flow-sell-read", EachOffer(function(o) o.unitPrice = o.unitPrice * 7 end))
	Broken("no unit price", "flow-offers-order", EachOffer(function(o) o.unitPrice = nil end))
	Broken("quantities are wrong", "flow-offers-order", EachOffer(function(o) o.qty = 99 end))
	Broken("every offer is the player's", "flow-offers-order", EachOffer(function(o) o.isMine = true end))
	Broken("the sort never turns", "flow-offers-order", function(set)
		set(Agio.MODULES.ItemListSort, "NextOrder", function(key) return key, "asc" end)
	end)
	Broken("R sends its request and the answer never comes", "flow-refresh", function(set)
		set(_G.C_AuctionHouse, "SendSearchQuery", function() end)
	end)
	Broken("Sell suggests 1 copper", "flow-sell-read", function(set)
		set(Agio.MODULES.SellPlanner, "OpeningPrice", function() return 1 end)
	end)
	Broken("Sell copies a far too cheap offer", "flow-sell-read", function(set)
		set(Agio.MODULES.SellPlanner, "IsFarBelow", function() return false end)
	end, { offers = Prices(10, 100, 101, 102, 103) })
	Broken("own auctions: another id", "flow-my-auctions", EachOwned(function(a) a.id = a.id + 900 end), { owned = OwnAuctions() })
	Broken("own auctions: quantity", "flow-my-auctions", EachOwned(function(a) a.qty = a.qty + 1 end), { owned = OwnAuctions() })
	Broken("own auctions: price", "flow-my-auctions", EachOwned(function(a) a.unitPrice, a.totalPrice = 7, 7 end), { owned = OwnAuctions() })
	Broken("own auctions: a row is missing", "flow-my-auctions", function(set)
		local real = Agio.AH.Query.GetOwnedList
		set(Agio.AH.Query, "GetOwnedList", function(...) return Dropped(real(...)) end)
	end, { owned = OwnAuctions() })
	Broken("the Sniper never asks", "flow-sniper", function(set)
		local on, Sniper = false, Agio.MODULES.SniperEngine
		set(Sniper, "Start", function() on = true return true end)
		set(Sniper, "Stop", function() on = false end)
		set(Sniper, "IsActive", function() return on end)
	end)
	Broken("a request of the player is left waiting", "flow-cleanup", function(set)
		set(Agio.AH.Gate, "HasWaitingUser", function() return true end)
	end)
	Test("live flows, broken Agio: the Sniper stays on after its flow", function()
		Client.Session({ patch = function(set)
			local Sniper = Agio.MODULES.SniperEngine
			local real, calls = Sniper.IsActive, 0
			set(Sniper, "IsActive", function()
				calls = calls + 1
				return calls > 1 or real()
			end)
		end }, function(s)
			Check(s.Run("flow-sniper flow-cleanup"), { ["flow-cleanup"] = "fail" })
		end)
	end)
end
