-- Real read-only Auction House flow checks for Agio_LiveTests (group "flows", #263).
-- Uses the same public functions the windows use (Agio.AH.Query, Agio.AH.Api, Agio.AH.Gate, Agio.AH.Refresh,
-- Agio.MODULES.SearchBatches, Agio.MODULES.SellPlanner, Agio.MODULES.SniperEngine, Agio.MODULES.ItemListSort).
-- Never calls buy, bid, post, cancel or Full Scan APIs.
-- Reads raw answers directly from _G.C_AuctionHouse (apart from Agio's adapters) so comparisons never compare Agio with itself.
-- Waits for a busy/throttled client before each request with a limit (F1).

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety

local FLOW_TIMEOUT_SEC = 12
local SEND_WAIT_SEC = 10
local SNIPER_MAX_SEC = 30
local MAX_OFFERS_READ = 80 -- Agio reads at most 80 offers by design (F3).

-- Common trade goods by item ID (resolved at runtime in the client's locale).
local TRADE_GOOD_A = 2589 -- Linen Cloth (stackable commodity)
local TRADE_GOOD_B = 2770 -- Copper Ore (stackable commodity)

-- Pre-run state shared across the flows of one run so flow-cleanup can verify restoration (F4).
local runState = {
	sniperWasActive = false,
	sniperStateCaptured = false,
	prefsBefore = nil,
}

local function GetAH(ctx)
	local agio = (ctx and ctx.agio) or _G.Agio
	local ah = agio and agio.AH or nil
	if not ah or not ah.Api or not ah.Gate or not ah.Query then
		return nil, nil
	end
	return agio, ah
end

local function ClientAH()
	return type(_G.C_AuctionHouse) == "table" and _G.C_AuctionHouse or nil
end

local function Result(status, reason, numbers)
	return { status = status, reason = reason, numbers = numbers or {} }
end

local function NA(reason)
	return Result("na", reason or Strings.T("na_version"))
end

local function FullKeyOf(row)
	if not row then
		return ""
	end
	local k = type(row.itemKey) == "table" and row.itemKey or nil
	local id = tonumber(k and k.itemID or row.itemID) or 0
	local lvl = tonumber(k and k.itemLevel or row.itemLevel) or 0
	local suf = tonumber(k and k.itemSuffix or row.itemSuffix) or 0
	return string.format("i:%d:%d:%d", math.floor(id), math.floor(lvl), math.floor(suf))
end

local function ResolveItemName(agio, ah, itemID)
	if agio.ItemInfo and type(agio.ItemInfo.Name) == "function" then
		local ok, n = pcall(agio.ItemInfo.Name, itemID)
		if ok and type(n) == "string" and n ~= "" then
			return n
		end
	end
	if type(ah.Api.GetItemDisplay) == "function" then
		local ok, n = pcall(ah.Api.GetItemDisplay, itemID)
		if ok and type(n) == "string" and n ~= "" then
			return n
		end
	end
	return nil
end

local function MakeKey(ah, itemID)
	if type(ah.Api.MakeItemKey) == "function" then
		return ah.Api.MakeItemKey(itemID, 0, 0)
	end
	return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

local function CheckAHOpen(ah)
	if not ah.Gate.IsAHOpen() then
		return Result("stopped", Strings.T("flow_ah_closed"))
	end
	return nil
end

local function IsBusyRefusal(refusal)
	if refusal == nil then
		return false
	end
	local r = tostring(refusal):lower()
	return r == "busy" or r == "throttled"
end

-- Reads raw browse results directly from _G.C_AuctionHouse (independent of Agio).
local function ReadClientBrowse(ah)
	local c = ClientAH()
	if c and type(c.GetBrowseResults) == "function" then
		local ok, raw = pcall(c.GetBrowseResults)
		if ok and type(raw) == "table" then
			return raw
		end
	end
	return ah.Api.GetBrowseResults()
end

local function ReadClientFullBrowse(ah)
	local c = ClientAH()
	if c and type(c.HasFullBrowseResults) == "function" then
		local ok, v = pcall(c.HasFullBrowseResults)
		if ok and type(v) == "boolean" then
			return v
		end
	end
	return ah.Api.HasFullBrowseResults()
end

local function ReadClientCommodityCount(ah, itemID)
	local c = ClientAH()
	if c and type(c.GetNumCommoditySearchResults) == "function" then
		local ok, n = pcall(c.GetNumCommoditySearchResults, itemID)
		if ok and type(n) == "number" then
			return n
		end
	end
	return ah.Api.GetNumCommoditySearchResults(itemID) or 0
end

local function ReadClientCommodityOffer(ah, itemID, index)
	local c = ClientAH()
	if c and type(c.GetCommoditySearchResultInfo) == "function" then
		local ok, info = pcall(c.GetCommoditySearchResultInfo, itemID, index)
		if ok and type(info) == "table" then
			return info
		end
	end
	if type(ah.Api.GetCommoditySearchResultInfo) == "function" then
		return ah.Api.GetCommoditySearchResultInfo(itemID, index)
	end
	return nil
end

local function ReadClientOwnedCount(ah)
	local c = ClientAH()
	if c and type(c.GetNumOwnedAuctions) == "function" then
		local ok, n = pcall(c.GetNumOwnedAuctions)
		if ok and type(n) == "number" then
			return n
		end
	end
	return ah.Api.GetNumOwnedAuctions() or 0
end

local function ReadClientOwnedInfo(ah, index)
	local c = ClientAH()
	if c and type(c.GetOwnedAuctionInfo) == "function" then
		local ok, info = pcall(c.GetOwnedAuctionInfo, index)
		if ok and type(info) == "table" then
			return info
		end
	end
	if type(ah.Api.GetOwnedAuctionInfo) == "function" then
		return ah.Api.GetOwnedAuctionInfo(index)
	end
	return nil
end

local function CompareBrowse(raw, items)
	local rawCount = type(raw) == "table" and #raw or 0
	local itemCount = type(items) == "table" and #items or 0
	if rawCount == 0 then
		return "na", "no rows returned by client"
	end
	if rawCount ~= itemCount then
		return "fail", string.format("count mismatch: client=%d agio=%d", rawCount, itemCount)
	end
	local byKey = {}
	for i = 1, itemCount do
		byKey[FullKeyOf(items[i])] = items[i]
	end
	for i = 1, rawCount do
		local r = raw[i]
		local k = FullKeyOf(r)
		local a = byKey[k]
		if not a then
			return "fail", "missing row in agio: " .. k
		end
		if r.minPrice ~= nil and a.minPrice ~= r.minPrice then
			return "fail", string.format("price mismatch for %s: client=%s agio=%s", k, tostring(r.minPrice), tostring(a.minPrice))
		end
		if r.totalQuantity ~= nil and a.totalQuantity ~= r.totalQuantity then
			return "fail", string.format("qty mismatch for %s: client=%s agio=%s", k, tostring(r.totalQuantity), tostring(a.totalQuantity))
		end
	end
	return "pass", nil
end

local function KeyCounts(raw)
	local counts = {}
	local doubled = nil
	for i = 1, #(raw or {}) do
		local k = FullKeyOf(raw[i])
		counts[k] = (counts[k] or 0) + 1
		if counts[k] > 1 and not doubled then
			doubled = k
		end
	end
	return counts, doubled
end

-- Snapshot preferences once at the start of the first flow (F4).
local function CapturePrefsOnce(agio)
	if runState.prefsBefore ~= nil then
		return
	end
	local db = agio and agio.db
	if type(db) == "table" then
		runState.prefsBefore = Safety.DeepCopy({
			uiLanguage = db.uiLanguage,
			ahQtyUnit = db.ahQtyUnit,
			sniperMaxPct = db.sniperMaxPct,
			sniperMaxCrowdLots = db.sniperMaxCrowdLots,
		})
	end
end

-- Wraps a flow so a busy/throttled client causes a wait (up to SEND_WAIT_SEC) instead of failing (F1).
local function RunFlowWithSend(name, ah, sendFn, events, onEvent, timeoutSec, onExtraTick, onCancel)
	local sent = false
	local waited = 0
	local extraEvents = { "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" }
	local allEvents = {}
	local seenEv = {}
	for i = 1, #events do
		allEvents[#allEvents + 1] = events[i]
		seenEv[events[i]] = true
	end
	for i = 1, #extraEvents do
		if not seenEv[extraEvents[i]] then
			allEvents[#allEvents + 1] = extraEvents[i]
		end
	end

	local function TrySend()
		if not ah.Gate.IsAHOpen() then
			return Result("stopped", Strings.T("flow_ah_closed"))
		end
		local ok, refusal = sendFn()
		if ok then
			sent = true
			return nil
		end
		if IsBusyRefusal(refusal) then
			return nil -- wait and retry
		end
		return Result("fail", name .. " refused: " .. tostring(refusal or "unavailable"))
	end

	local immediate = TrySend()
	if immediate then
		return immediate
	end

	return {
		status = "open",
		reason = Strings.T("flow_waiting", name),
		wait = {
			limitSec = (timeoutSec or FLOW_TIMEOUT_SEC) + SEND_WAIT_SEC,
			events = allEvents,
			cancel = onCancel,
			onTick = function(elapsed)
				if not ah.Gate.IsAHOpen() then
					if onCancel then onCancel() end
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if not sent then
					waited = elapsed
					if waited >= SEND_WAIT_SEC then
						return Result("fail", Strings.T("r_timeout", SEND_WAIT_SEC) .. " (busy)")
					end
					return TrySend()
				end
				if onExtraTick then
					return onExtraTick(elapsed)
				end
				return nil
			end,
			onEvent = function(event, a1, a2)
				if event == "AUCTION_HOUSE_CLOSED" then
					if onCancel then onCancel() end
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and not sent then
					return TrySend()
				end
				if not sent then
					return nil
				end
				return onEvent(event, a1, a2)
			end,
			onTimeout = function()
				if onCancel then onCancel() end
				return Result("fail", Strings.T("r_timeout", timeoutSec or FLOW_TIMEOUT_SEC))
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 1. flow-search-text
-- ---------------------------------------------------------------------------

local function RunSearchText(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	CapturePrefsOnce(agio)
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local text = ResolveItemName(agio, ah, TRADE_GOOD_A) or ResolveItemName(agio, ah, TRADE_GOOD_B) or ""
	return RunFlowWithSend(
		"flow-search-text",
		ah,
		function()
			return ah.Query.Browse(text)
		end,
		{ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" },
		function(event)
			if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
				return nil
			end
			local raw = ReadClientBrowse(ah) or {}
			local items = ah.Query.GetBrowseItems() or {}
			local status, diff = CompareBrowse(raw, items)
			local nums = { textLen = #text, clientRows = #raw, agioRows = #items }
			if status == "na" then
				return NA(diff)
			end
			if status == "fail" then
				return Result("fail", diff, nums)
			end
			return Result("pass", string.format("rows=%d match client", #items), nums)
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 2. flow-multi-search
-- ---------------------------------------------------------------------------

local function RunMultiSearch(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local keyIds = { TRADE_GOOD_A, TRADE_GOOD_B }
	local keys = { MakeKey(ah, TRADE_GOOD_A), MakeKey(ah, TRADE_GOOD_B) }
	local batches = agio.MODULES and agio.MODULES.SearchBatches or nil
	local usedBatches = false
	local job = nil

	local function SendMulti()
		if batches and type(batches.New) == "function" and type(batches.Start) == "function" then
			local okStart, started = pcall(function()
				job = batches.New({
					search = function(batchKeys)
						return ah.Query.SearchItemKeys(batchKeys)
					end,
				})
				return batches.Start(job, keyIds, #keyIds, function(id)
					return MakeKey(ah, id)
				end)
			end)
			if okStart and started then
				usedBatches = true
				return true, nil
			end
		end
		if type(ah.Query.SearchItemKeys) ~= "function" then
			return false, "unavailable"
		end
		return ah.Query.SearchItemKeys(keys)
	end

	return RunFlowWithSend(
		"flow-multi-search",
		ah,
		SendMulti,
		{ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" },
		function(event)
			if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
				return nil
			end
			local raw = ReadClientBrowse(ah) or {}
			local items = ah.Query.GetBrowseItems() or {}
			local nums = { clientRows = #raw, agioRows = #items, usedBatches = usedBatches }
			if #raw == 0 then
				return NA("no rows returned by client")
			end
			local status, diff = CompareBrowse(raw, items)
			if status == "fail" then
				return Result("fail", diff, nums)
			end
			return Result("pass", string.format("listed=%d client=%d", #items, #raw), nums)
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 3. flow-category-pages
-- ---------------------------------------------------------------------------

local function RunCategoryPages(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local cats = type(ah.Query.GetCategories) == "function" and ah.Query.GetCategories() or {}
	local picked = nil
	for i = 1, #cats do
		if type(cats[i].filters) == "table" and #cats[i].filters > 0 then
			picked = cats[i]
			break
		end
	end
	if not picked then
		return NA("no category with filters")
	end

	local stage = "page1"
	local page1Count = 0
	local page1Keys = nil
	local morePending = false
	local moreElapsed = 0

	local function TryMore()
		if type(ah.Query.RequestMoreBrowse) ~= "function" then
			return false
		end
		local ok, refusal = ah.Query.RequestMoreBrowse()
		if ok then
			morePending = false
			return true
		end
		if IsBusyRefusal(refusal) then
			morePending = true
			return true
		end
		return false
	end

	return RunFlowWithSend(
		"flow-category-pages",
		ah,
		function()
			return ah.Query.Browse("", picked.filters)
		end,
		{ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" },
		function(event)
			local raw = ReadClientBrowse(ah) or {}
			local items = ah.Query.GetBrowseItems() or {}
			if stage == "page1" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
				if #raw == 0 then
					return NA("category returned 0 rows")
				end
				local status, diff = CompareBrowse(raw, items)
				if status == "fail" then
					return Result("fail", "page1 " .. diff, { page1 = #raw, agioRows = #items })
				end
				page1Count = #raw
				local counts, doubled = KeyCounts(raw)
				page1Keys = counts
				if doubled then
					return Result("fail", "doubled key on page 1: " .. doubled, { page1 = page1Count })
				end
				if ReadClientFullBrowse(ah) then
					return Result("pass", string.format("pages=1 rows=%d", page1Count), { pages = 1, page1 = page1Count })
				end
				stage = "page2"
				TryMore()
				return nil
			end
			if stage == "page2" and (event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") then
				local status, diff = CompareBrowse(raw, items)
				if status == "fail" then
					return Result("fail", "page2 " .. diff, { page1 = page1Count, total = #raw, agioRows = #items })
				end
				local counts, doubled = KeyCounts(raw)
				if doubled then
					return Result("fail", "doubled key after more: " .. doubled, { page1 = page1Count, total = #raw })
				end
				for k in pairs(page1Keys or {}) do
					if not counts[k] then
						return Result("fail", "lost key after more: " .. k, { page1 = page1Count, total = #raw })
					end
				end
				if #raw <= page1Count then
					return Result("fail", string.format("no more rows: page1=%d total=%d", page1Count, #raw), { page1 = page1Count, total = #raw })
				end
				return Result("pass", string.format("pages=2 page1=%d total=%d", page1Count, #raw), { pages = 2, page1 = page1Count, total = #raw })
			end
			return nil
		end,
		FLOW_TIMEOUT_SEC * 2,
		function()
			if morePending then
				moreElapsed = moreElapsed + 0.1
				if moreElapsed < SEND_WAIT_SEC then
					TryMore()
				end
			end
			return nil
		end
	)
end

-- ---------------------------------------------------------------------------
-- 4. flow-offers-order
-- ---------------------------------------------------------------------------

local function RunOffersOrder(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local commKey = MakeKey(ah, TRADE_GOOD_A)
	return RunFlowWithSend(
		"flow-offers-order",
		ah,
		function()
			return ah.Query.SearchItem(commKey, "buy")
		end,
		{ "COMMODITY_SEARCH_RESULTS_UPDATED" },
		function(event, arg1)
			if event ~= "COMMODITY_SEARCH_RESULTS_UPDATED" then
				return nil
			end
			-- Ignore answers for any other item (F3).
			if tonumber(arg1) ~= TRADE_GOOD_A then
				return nil
			end
			local rawCount = ReadClientCommodityCount(ah, TRADE_GOOD_A)
			if rawCount == 0 then
				return NA("no offers for item " .. tostring(TRADE_GOOD_A))
			end
			local expectedCount = math.min(rawCount, MAX_OFFERS_READ)
			local offers = ah.Query.GetSearchOffers(commKey, true) or {}
			if #offers ~= expectedCount then
				return Result("fail", string.format("offer count mismatch: client=%d (cap %d) agio=%d", rawCount, expectedCount, #offers), {
					clientOffers = rawCount,
					expectedOffers = expectedCount,
					agioOffers = #offers,
				})
			end
			-- Compare every offer's unitPrice and quantity directly against the client (F2).
			for i = 1, expectedCount do
				local cOffer = ReadClientCommodityOffer(ah, TRADE_GOOD_A, i)
				local aOffer = offers[i]
				if cOffer and aOffer then
					local cPrice = tonumber(cOffer.unitPrice)
					local aPrice = tonumber(aOffer.unitPrice or aOffer.buyout)
					if cPrice and aPrice and cPrice ~= aPrice then
						return Result("fail", string.format("price mismatch at row %d: client=%d agio=%d", i, cPrice, aPrice))
					end
					local cQty = tonumber(cOffer.quantity)
					local aQty = tonumber(aOffer.quantity or aOffer.count)
					if cQty and aQty and cQty ~= aQty then
						return Result("fail", string.format("qty mismatch at row %d: client=%d agio=%d", i, cQty, aQty))
					end
				end
			end
			-- Verify real sort reversal when picking the same order key again.
			local sorter = agio.MODULES and agio.MODULES.ItemListSort
			if sorter and type(sorter.NextOrder) == "function" then
				local _, dir1 = sorter.NextOrder("unit", "asc", "unit")
				local _, dir2 = sorter.NextOrder("unit", dir1, "unit")
				if dir1 == dir2 then
					return Result("fail", "sort did not reverse on second pick")
				end
				if type(sorter.SortByOrder) == "function" and #offers >= 2 then
					local asc = sorter.SortByOrder(offers, "unit", function(o) return o.unitPrice or 0 end, false)
					local desc = sorter.SortByOrder(offers, "unit", function(o) return o.unitPrice or 0 end, true)
					if asc[1] and desc[1] and asc[1].unitPrice ~= desc[#desc].unitPrice then
						return Result("fail", "sorted order did not reverse offer list")
					end
				end
			end
			return Result("pass", string.format("offers=%d/%d match client", #offers, expectedCount), {
				clientOffers = rawCount,
				agioOffers = #offers,
			})
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 5. flow-refresh
-- ---------------------------------------------------------------------------

local function RunRefresh(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	-- Never run refresh while a purchase or posting waits for the player's confirmation (F4).
	if ah.Gate.IsBusy() or (type(ah.Gate.IsPurchaseHeld) == "function" and ah.Gate.IsPurchaseHeld()) then
		return NA("skipped: purchase or posting in flight")
	end

	local beforeAns = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().answered) or 0
	return RunFlowWithSend(
		"flow-refresh",
		ah,
		function()
			if ah.Refresh and type(ah.Refresh.RequestRefresh) == "function" then
				if ah.Refresh.RequestRefresh("button") == true then
					return true, nil
				end
			end
			return ah.Query.Browse("")
		end,
		{
			"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
			"COMMODITY_SEARCH_RESULTS_UPDATED",
			"ITEM_SEARCH_RESULTS_UPDATED",
			"OWNED_AUCTIONS_UPDATED",
		},
		function()
			local busy = ah.Gate.IsBusy()
			if busy then
				return Result("fail", "gate still busy after refresh answer")
			end
			local afterAns = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().answered) or beforeAns + 1
			return Result("pass", "answer arrived and gate is free", { before = beforeAns, after = afterAns, busy = busy })
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 6. flow-sell-read
-- ---------------------------------------------------------------------------

local function FindSellableBagItem(agio, ah)
	local inv = agio and agio.Inventory
	if inv and type(inv.GetCount) == "function" then
		for _, id in ipairs({ TRADE_GOOD_A, TRADE_GOOD_B }) do
			local ok, count = pcall(inv.GetCount, "i:" .. tostring(id))
			if ok and type(count) == "number" and count > 0 then
				return id
			elseif not ok and agio.Log then
				agio.Log("warn", "live_tests", "flow.bag.read_failed", "Could not read bag count", { error = tostring(count) })
			end
		end
	end
	return nil
end

local function RunSellRead(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local itemID = FindSellableBagItem(agio, ah)
	if not itemID then
		return NA(Strings.T("flow_no_sell_item"))
	end
	local key = MakeKey(ah, itemID)
	return RunFlowWithSend(
		"flow-sell-read",
		ah,
		function()
			return ah.Query.SearchItem(key, "sell")
		end,
		{ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED" },
		function(event, arg1)
			local isComm = (event == "COMMODITY_SEARCH_RESULTS_UPDATED")
			if isComm and tonumber(arg1) ~= itemID then
				return nil
			end
			if not isComm and type(arg1) == "table" and tonumber(arg1.itemID) ~= itemID then
				return nil
			end
			local offers = ah.Query.GetSearchOffers(key, isComm) or {}
			if #offers == 0 then
				return NA("no live offers for bag item " .. tostring(itemID))
			end
			-- Compare against client's own cheapest live offer (F2).
			local clientLowest = nil
			if isComm then
				local n = math.min(ReadClientCommodityCount(ah, itemID), MAX_OFFERS_READ)
				for i = 1, n do
					local info = ReadClientCommodityOffer(ah, itemID, i)
					local p = info and tonumber(info.unitPrice)
					if p and p > 0 and (not clientLowest or p < clientLowest) then
						clientLowest = p
					end
				end
			end
			local planner = agio.MODULES and agio.MODULES.SellPlanner
			if planner and type(planner.CheapestUnit) == "function" then
				local cheapest = planner.CheapestUnit(offers)
				if clientLowest and cheapest ~= clientLowest then
					return Result("fail", string.format("cheapest mismatch: planner=%s client=%s", tostring(cheapest), tostring(clientLowest)), { itemID = itemID })
				end
				if type(planner.OpeningPrice) == "function" then
					local suggested = planner.OpeningPrice(offers, nil, nil, nil, nil)
					if suggested ~= nil and clientLowest and suggested > clientLowest then
						return Result("fail", string.format("suggested price above cheapest: suggested=%s client=%s", tostring(suggested), tostring(clientLowest)), { itemID = itemID })
					end
				end
			end
			return Result("pass", string.format("itemID=%d offers=%d read-only", itemID, #offers), { itemID = itemID, offers = #offers })
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 7. flow-my-auctions
-- ---------------------------------------------------------------------------

local function RunMyAuctions(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end
	if type(ah.Query.QueryOwned) ~= "function" then
		return NA()
	end
	return RunFlowWithSend(
		"flow-my-auctions",
		ah,
		function()
			local ok = ah.Query.QueryOwned("live_qa")
			return ok, ok and nil or "throttled"
		end,
		{ "OWNED_AUCTIONS_UPDATED" },
		function()
			local clientCount = ReadClientOwnedCount(ah)
			local agioList = ah.Query.GetOwnedList() or {}
			if clientCount ~= #agioList then
				return Result("fail", string.format("owned mismatch: client=%d agio=%d", clientCount, #agioList), {
					clientOwned = clientCount,
					agioOwned = #agioList,
				})
			end
			-- Compare auctionIDs directly against the client (F2).
			local byID = {}
			for i = 1, #agioList do
				local a = agioList[i]
				if a and a.auctionID ~= nil then
					byID[a.auctionID] = a
				end
			end
			for i = 1, clientCount do
				local c = ReadClientOwnedInfo(ah, i)
				if c and c.auctionID ~= nil and not byID[c.auctionID] then
					return Result("fail", "missing owned auctionID in agio: " .. tostring(c.auctionID), {
						clientOwned = clientCount,
						agioOwned = #agioList,
					})
				end
			end
			return Result("pass", string.format("owned=%d match client", clientCount), {
				clientOwned = clientCount,
				agioOwned = #agioList,
			})
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 8. flow-sniper (up to 30 s, must have asked, restores prior active state)
-- ---------------------------------------------------------------------------

local function RunSniper(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end
	local sniper = agio.MODULES and agio.MODULES.SniperEngine
	if not sniper or type(sniper.Start) ~= "function" or type(sniper.Stop) ~= "function" then
		return NA()
	end

	-- Remember whether Sniper was already running so flow-sniper and flow-cleanup can restore it (F4).
	local wasActive = type(sniper.IsActive) == "function" and sniper.IsActive() == true
	runState.sniperWasActive = wasActive
	runState.sniperStateCaptured = true

	local sentBefore = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or 0
	local okStart = xpcall(function()
		sniper.Start()
	end, Safety.Traceback)
	if not okStart then
		return Result("fail", "sniper failed to start")
	end

	local phase = "sniper"
	local gotAnswer = false
	local function StopSniper()
		if type(sniper.IsActive) ~= "function" or sniper.IsActive() then
			sniper.Stop("live_qa")
		end
	end
	local function RestoreSniper()
		if wasActive and type(sniper.Start) == "function" then
			local okRestart, restartErr = pcall(sniper.Start)
			if not okRestart and agio.Log then
				agio.Log("error", "live_tests", "flow.sniper.restore_failed", "Could not restart Sniper", { error = tostring(restartErr) })
			end
		end
	end

	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-sniper"),
		wait = {
			limitSec = SNIPER_MAX_SEC + FLOW_TIMEOUT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			cancel = function()
				StopSniper()
				RestoreSniper()
			end,
			onTick = function(elapsed)
				if not ah.Gate.IsAHOpen() then
					StopSniper()
					RestoreSniper()
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if phase == "sniper" and (gotAnswer or elapsed >= SNIPER_MAX_SEC) then
					local sentAfter = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or sentBefore
					StopSniper()
					if sentAfter <= sentBefore then
						RestoreSniper()
						return Result("fail", "sniper never sent a request")
					end
					phase = "followup"
					local ok = ah.Query.Browse("")
					if not ok then
						RestoreSniper()
						return Result("fail", "follow-up search refused after sniper")
					end
				end
				return nil
			end,
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					StopSniper()
					RestoreSniper()
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if phase == "sniper" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					local sentAfter = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or sentBefore
					gotAnswer = true
					StopSniper()
					if sentAfter <= sentBefore then
						RestoreSniper()
						return Result("fail", "sniper received answer without sending a request")
					end
					phase = "followup"
					local ok = ah.Query.Browse("")
					if not ok then
						RestoreSniper()
						return Result("fail", "follow-up search refused after sniper")
					end
					return nil
				end
				if phase == "followup" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					RestoreSniper()
					return Result("pass", "sniper asked, stopped and follow-up search answered", { sniperAnswered = gotAnswer, restored = wasActive })
				end
				return nil
			end,
			onTimeout = function()
				StopSniper()
				RestoreSniper()
				return Result("fail", Strings.T("r_timeout", SNIPER_MAX_SEC + FLOW_TIMEOUT_SEC), { phase = phase, sniperAnswered = gotAnswer })
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 9. flow-cleanup
-- ---------------------------------------------------------------------------

local function RunCleanup(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local sniper = agio.MODULES and agio.MODULES.SniperEngine
	local issues = {}
	if ah.Gate.IsBusy() then
		issues[#issues + 1] = "gate_busy"
	end
	if type(ah.Gate.HasWaitingUser) == "function" and ah.Gate.HasWaitingUser() then
		issues[#issues + 1] = "waiting_user"
	end
	if type(ah.Gate.IsPurchaseHeld) == "function" and ah.Gate.IsPurchaseHeld() then
		issues[#issues + 1] = "purchase_held"
	end
	if sniper and type(sniper.IsActive) == "function" then
		local nowActive = sniper.IsActive() == true
		if runState.sniperStateCaptured then
			if nowActive ~= runState.sniperWasActive then
				issues[#issues + 1] = "sniper_state_changed"
			end
		elseif nowActive then
			issues[#issues + 1] = "sniper_active"
		end
	end
	if runState.prefsBefore and type(agio.db) == "table" then
		local db = agio.db ---@type table<string, any>
		local after = {
			uiLanguage = db.uiLanguage,
			ahQtyUnit = db.ahQtyUnit,
			sniperMaxPct = db.sniperMaxPct,
			sniperMaxCrowdLots = db.sniperMaxCrowdLots,
		}
		if not Safety.DeepEqual(runState.prefsBefore, after) then
			issues[#issues + 1] = "prefs_changed"
		end
	end
	-- Reset captured state for the next run.
	runState.sniperWasActive = false
	runState.sniperStateCaptured = false
	runState.prefsBefore = nil
	if #issues > 0 then
		return Result("fail", "left open: " .. table.concat(issues, ", "))
	end
	return Result("pass", "no request or wait left open; state restored")
end

-- ---------------------------------------------------------------------------
-- Registration
-- ---------------------------------------------------------------------------

local FLOW_DEFS = {
	{ name = "flow-search-text", digest = "flow-search-text-v1:browse-match-client", descKey = "desc_flow_search_text", run = RunSearchText },
	{ name = "flow-multi-search", digest = "flow-multi-search-v1:keys-none-absent", descKey = "desc_flow_multi_search", run = RunMultiSearch },
	{ name = "flow-category-pages", digest = "flow-category-pages-v1:page1-more-no-lost-doubled", descKey = "desc_flow_category_pages", run = RunCategoryPages },
	{ name = "flow-offers-order", digest = "flow-offers-order-v1:offers-match-sort-reverses", descKey = "desc_flow_offers_order", run = RunOffersOrder },
	{ name = "flow-refresh", digest = "flow-refresh-v1:refresh-answer-gate-free", descKey = "desc_flow_refresh", run = RunRefresh },
	{ name = "flow-sell-read", digest = "flow-sell-read-v1:bag-item-cheapest-unit", descKey = "desc_flow_sell_read", run = RunSellRead },
	{ name = "flow-my-auctions", digest = "flow-my-auctions-v1:owned-match-client", descKey = "desc_flow_my_auctions", run = RunMyAuctions },
	{ name = "flow-sniper", digest = "flow-sniper-v1:sniper-30sec-stop-followup", descKey = "desc_flow_sniper", run = RunSniper },
	{ name = "flow-cleanup", digest = "flow-cleanup-v1:no-request-or-wait-open", descKey = "desc_flow_cleanup", run = RunCleanup },
}

local members = {}
for i = 1, #FLOW_DEFS do
	local def = FLOW_DEFS[i]
	members[#members + 1] = def.name
	LT.Registry.RegisterCheck({
		name = def.name,
		revision = 1,
		digest = def.digest,
		group = "flows",
		descKey = def.descKey,
		needsScanTurn = false,
		usesDBCopy = false,
		needsAHOpen = true,
		isFlow = true,
		run = def.run,
	})
end

LT.Registry.RegisterGroup({
	name = "flows",
	revision = 1,
	descKey = "desc_group_flows",
	members = members,
})
