-- A simulated game client for the offline tests of the Auction House flows (Agio_LiveTests, group "flows").
-- Only the client is simulated: the clock, timers, frames and C_AuctionHouse. Agio's own code (Api, Gate, Query, Refresh,
-- SearchBatches, SellPlanner, ItemListSort, SniperEngine) and the whole Agio_LiveTests addon run as they are.
-- Two values of Agio are replaced: Inventory.GetCount (the bag holds 5 of each item) and Kit.Notify (the chat is silent).

local LINEN, COPPER = 2589, 2770
local FRAME_SEC = 0.05 -- one frame of the simulated game
local ANSWER_SEC = 0.3 -- the time the server takes to answer

local Client = { LINEN = LINEN, COPPER = COPPER }

-- The clock and the frames are shared by every session of one process: some modules keep their frame for good.
local now = 1000
local frames = {}

local function NewFrame(_, name)
	local frame = { events = {}, scripts = {} }
	function frame:SetScript(kind, fn) self.scripts[kind] = fn end
	function frame:GetScript(kind) return self.scripts[kind] end
	function frame:RegisterEvent(event) self.events[event] = true end
	function frame:UnregisterEvent(event) self.events[event] = nil end
	function frame:UnregisterAllEvents() self.events = {} end
	setmetatable(frame, { __index = function(_, key)
		if type(key) == "string" and key:match("^%u") then
			return function() end
		end
	end })
	-- Agio's event hub gets the events through Events.FireWoWEventForTests.
	if name ~= "AgioEventHub" then
		frames[#frames + 1] = frame
	end
	return frame
end

function Client.Row(itemID, price, level, suffix)
	return {
		itemKey = { itemID = itemID, itemLevel = level or 0, itemSuffix = suffix or 0, battlePetSpeciesID = 0 },
		minPrice = price, totalQuantity = 5,
	}
end

local function Rows(first, count)
	local out = {}
	for i = 1, count do
		out[i] = Client.Row(first + i - 1, 100 * i)
	end
	return out
end

local function LoadLiveTests()
	local ns, dir = {}, "Agio_LiveTests"
	local fh = assert(io.open(dir .. "/" .. dir .. ".toc", "rb"))
	local toc = fh:read("*a")
	fh:close()
	for line in toc:gmatch("[^\r\n]+") do
		local file = line:match("^%s*([^#%s].-%.lua)%s*$")
		if file then
			assert(loadfile(dir .. "/" .. file:gsub("\\", "/")))(dir, ns)
		end
	end
	return ns
end

-- What R does in the real window, by what is on screen.
local function Perform(kind)
	local Agio = _G.Agio
	local Gate, Query = Agio.AH.Gate, Agio.AH.Query
	local send
	if kind == "item" then -- the Buy tab with an item selected, and the Sell tab
		send = function() return Query.SearchItem({ itemID = LINEN, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, "r") end
	elseif kind == "browse" then
		send = function() return Query.Browse("") end
	elseif kind == "owned" then -- the My auctions tab
		return function() Query.QueryOwned("refresh") end
	else -- the Buy tab with no item selected
		return function() end
	end
	return function()
		local ok, refusal = send()
		if not ok then
			Gate.ParkUser(kind == "item" and "search" or "browse", refusal, send, { onDrop = function() end })
		end
	end
end

--- Opens a session of the simulated game, runs fn(s) and puts everything back.
--- opts: busy (seconds the client takes no request after an answer), firstBusy (seconds it is busy when the session starts),
---   offers (list of { unitPrice, quantity, containsOwnerItem, numOwnerItems }), owned (list of owned auctions),
---   browseRows, categoryRows, keyRows (answers), onePage (the category has one page), repeated (every answer comes twice),
---   foreign (before every answer, the answer of another addon comes), late (an answer of an earlier search comes first),
---   refresh ("item" | "browse" | "owned" | "nothing"), patch (fn(set): breaks Agio; set(table, key, value) is undone).
--- s: ns (the addon), log (requests), dropped (requests sent while busy), Advance(seconds), Run(command), Statuses(run).
function Client.Session(opts, fn)
	local Agio = _G.Agio
	local undo = {}
	local function set(t, k, v)
		undo[#undo + 1] = { t, k, rawget(t, k) }
		t[k] = v
	end
	now = now + 100
	local queue, listeners = {}, {}
	local ready, browse, full = true, {}, true
	local s = { log = {}, dropped = 0 }

	local function After(seconds, cb)
		queue[#queue + 1] = { at = now + seconds, cb = cb }
	end
	local function Fire(event, ...)
		Agio.Events.FireWoWEventForTests(event, ...)
		for i = 1, #(listeners[event] or {}) do
			listeners[event][i](event, ...)
		end
		for i = 1, #frames do
			if frames[i].events[event] and frames[i].scripts.OnEvent then
				frames[i].scripts.OnEvent(frames[i], event, ...)
			end
		end
	end
	local function Busy(seconds)
		ready = false
		After(seconds, function()
			ready = true
			Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end)
	end
	local function Answer(name, apply, event, arg)
		s.log[#s.log + 1] = name
		if not ready then
			s.dropped = s.dropped + 1 -- the real client drops it with no answer
			return
		end
		if opts.busy then
			Busy(ANSWER_SEC + opts.busy)
		end
		if opts.foreign then
			After(ANSWER_SEC / 2, function()
				if event:find("BROWSE", 1, true) then
					browse, full = Rows(9001, 4), false
					Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				else
					Fire("COMMODITY_SEARCH_RESULTS_UPDATED", 9001)
				end
			end)
		end
		After(ANSWER_SEC, function()
			apply()
			Fire(event, arg)
		end)
		if opts.repeated then
			After(ANSWER_SEC + 0.1, function() Fire(event, arg) end)
		end
	end

	local offers = opts.offers or { { unitPrice = 10, quantity = 2 }, { unitPrice = 20, quantity = 2 }, { unitPrice = 30, quantity = 2 } }
	local owned = opts.owned or {}
	local house = {
		IsThrottledMessageSystemReady = function() return ready end,
		SendBrowseQuery = function(query)
			local category = type(query.itemClassFilters) == "table" and #query.itemClassFilters > 0
			Answer(category and "category" or "browse", function()
				browse = category and (opts.categoryRows or Rows(5001, 3)) or opts.browseRows or Rows(LINEN, 1)
				full = not category or opts.onePage == true
			end, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		end,
		SearchForItemKeys = function()
			Answer("keys", function()
				browse, full = opts.keyRows or { Client.Row(LINEN, 100), Client.Row(COPPER, 200) }, true
			end, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		end,
		RequestMoreBrowseResults = function()
			Answer("more", function()
				local all = {}
				for i = 1, #browse do all[i] = browse[i] end
				for _, row in ipairs(Rows(6001 + #browse, 3)) do all[#all + 1] = row end
				browse, full = all, true
			end, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", {})
		end,
		SendSearchQuery = function(key)
			Answer("item", function() end, "COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
		end,
		QueryOwnedAuctions = function()
			Answer("owned", function() end, "OWNED_AUCTIONS_UPDATED")
		end,
		GetBrowseResults = function() return browse end,
		HasFullBrowseResults = function() return full end,
		GetNumCommoditySearchResults = function() return #offers end,
		GetCommoditySearchResultInfo = function(_, i) return offers[i] end,
		GetNumItemSearchResults = function() return 0 end,
		GetItemSearchResultInfo = function() return nil end,
		GetNumOwnedAuctions = function() return #owned end,
		GetOwnedAuctionInfo = function(i) return owned[i] end,
		GetItemKeyInfo = function(key) return { itemName = "Item " .. tostring(key.itemID), quality = 1, isCommodity = true } end,
		GetItemCommodityStatus = function() return 2 end,
		MakeItemKey = function(id, level, suffix)
			return { itemID = id, itemLevel = level or 0, itemSuffix = suffix or 0, battlePetSpeciesID = 0 }
		end,
	}

	if not Agio.db then
		Agio.Config.Init()
	end
	set(_G, "GetTime", function() return now end)
	set(_G, "C_Timer", { After = After })
	set(_G, "CreateFrame", NewFrame)
	set(_G, "InCombatLockdown", function() return false end)
	set(_G, "AgioDB", Agio.db)
	set(_G, "AgioLiveTestsDB", nil)
	set(_G, "AgioLiveTests", nil)
	set(_G, "C_AuctionHouse", house)
	set(_G, "AuctionCategories", { { name = "Trade Goods", filters = { { classID = 7 } } } })
	set(Agio.Kit, "Notify", function() end)
	if not Agio.Inventory then
		set(Agio, "Inventory", {})
	end
	set(Agio.Inventory, "GetCount", function() return 5 end)
	-- The listeners registered during a session end with it.
	set(Agio.Events, "RegisterWoWEvent", function(event, cb)
		listeners[event] = listeners[event] or {}
		table.insert(listeners[event], cb)
	end)

	local AH, Sniper = Agio.AH, Agio.MODULES.SniperEngine
	AH.Gate.ResetForTests()
	AH.Gate.SetStateForTests(true, false)
	AH.Query.ResetOwnedForTests()
	AH.Refresh.Bind({ perform = Perform(opts.refresh or "item") })
	Sniper.ResetForTests()
	if opts.patch then
		opts.patch(set)
	end

	function s.Advance(seconds)
		local target = now + seconds
		while now < target do
			now = now + FRAME_SEC
			local i = 1
			while i <= #queue do
				if queue[i].at <= now + 1e-6 then
					table.remove(queue, i).cb()
				else
					i = i + 1
				end
			end
			for k = 1, #frames do
				if frames[k].scripts.OnUpdate then
					frames[k].scripts.OnUpdate(frames[k], FRAME_SEC)
				end
			end
		end
	end
	--- Runs one or more flows ("flows" is all nine) to their end; returns { [flow] = { status, reason } }.
	function s.Run(command)
		s.ns.Runner.HandleCommand(command)
		for _ = 1, 400 do
			s.Advance(1)
			if not s.ns.Runner.IsRunning() then
				break
			end
		end
		local out, run = {}, s.ns.Store.GetLatestRun()
		for _, r in ipairs(run and run.results or {}) do
			out[r.name] = { status = r.status, reason = tostring(r.reason) }
		end
		return out
	end

	local ok, err = pcall(function()
		s.ns = LoadLiveTests()
		if opts.firstBusy then
			Busy(opts.firstBusy)
		end
		if opts.late then
			After(ANSWER_SEC / 2, function()
				browse, full = Rows(9001, 4), false
				Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			end)
		end
		fn(s)
	end)

	if s.ns and s.ns.Runner then
		s.ns.Runner.ResetForTests()
	end
	if Sniper.IsActive() then
		Sniper.Stop("test_end")
	end
	Sniper.ResetForTests()
	AH.Refresh.Bind(nil)
	AH.Query.ResetOwnedForTests()
	AH.Gate.ResetForTests()
	AH.Gate.SetStateForTests(false, false)
	for i = #undo, 1, -1 do
		undo[i][1][undo[i][2]] = undo[i][3]
	end
	if not ok then
		error(err, 0)
	end
end

return Client
