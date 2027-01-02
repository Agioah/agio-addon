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
local FAR_BELOW_MIN = 3 -- Rule #221: median requires at least 3 offers.
local FAR_BELOW_SAMPLE = 5 -- Rule #221: sample up to first 5 offers.

-- Common trade goods by item ID (resolved at runtime in the client's locale).
local TRADE_GOOD_A = 2589 -- Linen Cloth (stackable commodity)
local TRADE_GOOD_B = 2770 -- Copper Ore (stackable commodity)

-- Pre-run state shared across the flows of one full run so flow-cleanup can verify restoration (F4).
local function StateOf(ctx) -- the runner gives one ctx table to every check of a run
	ctx.flowState = ctx.flowState or {}
	return ctx.flowState
end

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
	local id = tonumber(k and k.itemID or row.itemID or row.itemId) or 0
	local lvl = tonumber(k and k.itemLevel or row.itemLevel) or 0
	local suf = tonumber(k and k.itemSuffix or row.itemSuffix) or 0
	return string.format("i:%d:%d:%d", math.floor(id), math.floor(lvl), math.floor(suf))
end

local function ResolveItemName(agio, ah, itemID)
	if agio.ItemInfo and type(agio.ItemInfo.Name) == "function" then
		local ok, n = pcall(agio.ItemInfo.Name, itemID)
		if ok and type(n) == "string" and n ~= "" then
			return n
		elseif not ok and agio.Log then
			agio.Log("warn", "live_tests", "flow.name.failed", "ItemInfo.Name failed", { error = tostring(n) })
		end
	end
	if type(ah.Api.GetItemDisplay) == "function" then
		local ok, n = pcall(ah.Api.GetItemDisplay, itemID)
		if ok and type(n) == "string" and n ~= "" then
			return n
		elseif not ok and agio.Log then
			agio.Log("warn", "live_tests", "flow.display.failed", "GetItemDisplay failed", { error = tostring(n) })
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

-- Reads raw answers directly from _G.C_AuctionHouse (independent of Agio adapters).
local function ReadClientBrowse(ah)
	local c = ClientAH()
	if c and type(c.GetBrowseResults) == "function" then
		local ok, raw = pcall(c.GetBrowseResults)
		if ok and type(raw) == "table" then
			return raw
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.browse_failed", "GetBrowseResults failed", { error = tostring(raw) })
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
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.full_failed", "HasFullBrowseResults failed", { error = tostring(v) })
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
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.comm_count_failed", "GetNumCommoditySearchResults failed", { error = tostring(n) })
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
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.comm_offer_failed", "GetCommoditySearchResultInfo failed", { error = tostring(info) })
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
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.owned_count_failed", "GetNumOwnedAuctions failed", { error = tostring(n) })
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
		elseif not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "flow.client.owned_info_failed", "GetOwnedAuctionInfo failed", { error = tostring(info) })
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

local function SameKeySet(a, b, countA, countB)
	if countA ~= countB then
		return false
	end
	for k, n in pairs(a or {}) do
		if (b and b[k]) ~= n then
			return false
		end
	end
	return true
end

-- Independent computation of rule #221 from raw client offers (never calls SellPlanner).
local function ExpectedSuggestedFromClient(rawPrices)
	local prices = {}
	for i = 1, #(rawPrices or {}) do
		local p = math.floor(tonumber(rawPrices[i]) or 0)
		if p > 0 then
			prices[#prices + 1] = p
		end
	end
	if #prices == 0 then
		return nil, nil
	end
	table.sort(prices)
	local cheapest = prices[1]
	if #prices < FAR_BELOW_MIN then
		return cheapest, cheapest
	end
	local n = math.min(#prices, FAR_BELOW_SAMPLE)
	local median
	if n % 2 == 1 then
		median = prices[(n + 1) / 2]
	else
		local mid = n / 2
		median = (prices[mid] + prices[mid + 1]) / 2
	end
	if cheapest * 2 >= median then
		return cheapest, cheapest
	end
	for i = 1, #prices do
		if prices[i] * 2 >= median then
			return cheapest, prices[i]
		end
	end
	return cheapest, cheapest
end

-- Snapshot preferences once at the start of the first flow in a full run (F4).
local function CapturePrefs(agio, runState)
	local db = agio and agio.db ---@type table<string, any>|nil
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
		local okSend, ok, refusal = xpcall(sendFn, Safety.Traceback)
		if not okSend then
			return Result("fail", "error: " .. Safety.ShortError(ok))
		end
		if ok then
			sent = true
			return nil
		end
		if IsBusyRefusal(refusal) then
			return nil -- wait and retry
		end
		if refusal == "nothing_to_refresh" then
			return NA("nothing to refresh on active tab")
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
	CapturePrefs(agio, StateOf(ctx))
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
-- 2. flow-multi-search (uses real SearchBatches contract, never hides errors)
-- ---------------------------------------------------------------------------

local function RunMultiSearch(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local hits = {
		{ id = TRADE_GOOD_A, name = ResolveItemName(agio, ah, TRADE_GOOD_A) or "" },
		{ id = TRADE_GOOD_B, name = ResolveItemName(agio, ah, TRADE_GOOD_B) or "" },
	}
	local batches = agio.MODULES and agio.MODULES.SearchBatches or nil
	local usedBatches = false
	local job = nil
	local batchError = nil
	local keys = { MakeKey(ah, TRADE_GOOD_A), MakeKey(ah, TRADE_GOOD_B) }

	local function SendMulti()
		if batches and type(batches.New) == "function" and type(batches.Start) == "function" then
			local lastRefusal = nil
			local sentOk = false
			local function StartBatches()
				job = batches.New({
					first = function(send)
						return send() and "sent" or "refused"
					end,
					send = function(batchKeys)
						local ok, ref = ah.Query.SearchItemKeys(batchKeys)
						sentOk = ok == true
						lastRefusal = ref
						return ok, ref
					end,
					more = function()
						if type(ah.Query.RequestMoreBrowse) == "function" then
							return ah.Query.RequestMoreBrowse()
						end
						return false, "unavailable"
					end,
					sent = function()
						return (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or 0
					end,
					open = function()
						return (type(ah.Query.OpenBrowsesAtAnswer) == "function" and ah.Query.OpenBrowsesAtAnswer()) or {}
					end,
					close = function(n)
						if type(ah.Query.CloseBrowse) == "function" then
							ah.Query.CloseBrowse(n)
						end
					end,
					after = ah.Api.After,
					read = function(_, done)
						if type(done) == "function" then
							done()
						end
					end,
					wanted = function()
						return false
					end,
					silent = function() end,
					ended = function() end,
				})
				batches.Start(job, hits, #hits, function(id)
					return MakeKey(ah, id)
				end)
			end
			local okRun, errRun = xpcall(StartBatches, Safety.Traceback)
			if not okRun then
				if agio.Log then
					agio.Log("error", "live_tests", "flow.multi.error", "SearchBatches failed", { error = tostring(errRun) })
				end
				batchError = Safety.ShortError(errRun)
				return false, "error:" .. batchError
			end
			usedBatches = true
			if sentOk then
				return true, nil
			end
			return false, lastRefusal or "throttled"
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
			-- An answer with an item this search did not ask for is of another search.
			for i = 1, #raw do
				local id = raw[i].itemKey and raw[i].itemKey.itemID
				if id ~= TRADE_GOOD_A and id ~= TRADE_GOOD_B then
					return nil
				end
			end
			if job then
				batches.Cancel(job)
			end
			if #raw == 0 then
				return NA("no rows returned by client")
			end
			local status, diff = CompareBrowse(raw, items)
			if status == "fail" then
				return Result("fail", diff, nums)
			end
			return Result("pass", string.format("listed=%d client=%d", #items, #raw), nums)
		end,
		FLOW_TIMEOUT_SEC,
		nil,
		function()
			if job and batches and type(batches.Cancel) == "function" then
				batches.Cancel(job)
			end
		end
	)
end

-- ---------------------------------------------------------------------------
-- 3. flow-category-pages (ignores repeated event of page 1)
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

	local function ReadPage1(raw, items)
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
				return ReadPage1(raw, items)
			end
			if stage == "page2" then
				local counts, doubled = KeyCounts(raw)
				-- More rows of a search come with RESULTS_ADDED. RESULTS_UPDATED with other rows is a new answer: page 1 again.
				if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and not SameKeySet(page1Keys, counts, page1Count, #raw) then
					return ReadPage1(raw, items)
				end
				-- Ignore a repeated event of page 1 while waiting for more results (round 3 fix #6).
				if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and SameKeySet(page1Keys, counts, page1Count, #raw) then
					return nil
				end
				if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					local status, diff = CompareBrowse(raw, items)
					if status == "fail" then
						return Result("fail", "page2 " .. diff, { page1 = page1Count, total = #raw, agioRows = #items })
					end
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
-- 4. flow-offers-order (real fields: unitPrice, qty, isMine; missing value fails)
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
			local balance = {}
			for i = 1, expectedCount do
				local cOffer = ReadClientCommodityOffer(ah, TRADE_GOOD_A, i)
				local aOffer = offers[i]
				if not cOffer or not aOffer then
					return Result("fail", string.format("missing offer at row %d", i))
				end
				-- Real Agio offer fields: unitPrice, qty, isMine. Missing value FAILS (never skipped).
				local cPrice = tonumber(cOffer.unitPrice)
				local aPrice = tonumber(aOffer.unitPrice)
				if cPrice == nil or aPrice == nil or cPrice ~= aPrice then
					return Result("fail", string.format("price mismatch at row %d: client=%s agio=%s", i, tostring(cPrice), tostring(aPrice)))
				end
				local cQty = tonumber(cOffer.quantity)
				local aQty = tonumber(aOffer.qty)
				if cQty == nil or aQty == nil or aOffer.isMine == nil then
					return Result("fail", string.format("missing value at row %d: client qty=%s agio qty=%s isMine=%s", i, tostring(cQty), tostring(aQty), tostring(aOffer.isMine)))
				end
				local cMine = cOffer.containsOwnerItem == true or (tonumber(cOffer.numOwnerItems) or 0) > 0
				-- Offers at one price have no fixed order: each (price, quantity, own) is counted on both sides.
				local cKey = string.format("price=%d qty=%d own=%s", cPrice, cQty, tostring(cMine))
				local aKey = string.format("price=%d qty=%d own=%s", aPrice, aQty, tostring(aOffer.isMine == true))
				balance[cKey] = (balance[cKey] or 0) + 1
				balance[aKey] = (balance[aKey] or 0) - 1
			end
			for key, n in pairs(balance) do
				if n ~= 0 then
					return Result("fail", string.format("offer only in %s: %s", n > 0 and "client" or "agio", key))
				end
			end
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
-- 5. flow-refresh (N/A when nothing to refresh on active tab)
-- ---------------------------------------------------------------------------

local gateSends = 0 -- every request the gate let through, of any kind
local gateWatched = false

local function RunRefresh(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	if ah.Gate.IsBusy() or (type(ah.Gate.IsPurchaseHeld) == "function" and ah.Gate.IsPurchaseHeld()) then
		return NA("skipped: purchase or posting in flight")
	end

	if not gateWatched then
		gateWatched = true
		ah.Gate.OnRequestSent(function()
			gateSends = gateSends + 1
		end)
	end
	local beforeAns = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().answered) or 0
	return RunFlowWithSend(
		"flow-refresh",
		ah,
		function()
			if ah.Refresh and type(ah.Refresh.RequestRefresh) == "function" then
				-- R is pressed once the client is ready: its request goes out at once and is counted.
				if not ah.Gate.IsReadyToSend() then
					return false, "throttled"
				end
				local before = gateSends
				if ah.Refresh.RequestRefresh("button") == true then
					if gateSends == before and not ah.Gate.HasWaitingUser() then
						return false, "nothing_to_refresh"
					end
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
-- 6. flow-sell-read (checks rule #221 against raw client offers)
-- ---------------------------------------------------------------------------

local function FindSellableBagItem(agio)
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

	local itemID = FindSellableBagItem(agio)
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
			local rawPrices = {}
			if isComm then
				local n = math.min(ReadClientCommodityCount(ah, itemID), MAX_OFFERS_READ)
				for i = 1, n do
					local info = ReadClientCommodityOffer(ah, itemID, i)
					local p = info and tonumber(info.unitPrice)
					if p and p > 0 then
						rawPrices[#rawPrices + 1] = p
					end
				end
			else
				for i = 1, #offers do
					local p = tonumber(offers[i].unitPrice)
					if p and p > 0 then
						rawPrices[#rawPrices + 1] = p
					end
				end
			end
			local clientCheapest, expectedSuggested = ExpectedSuggestedFromClient(rawPrices)
			local planner = agio.MODULES and agio.MODULES.SellPlanner
			if planner and type(planner.CheapestUnit) == "function" then
				local cheapest = planner.CheapestUnit(offers)
				if clientCheapest and cheapest ~= clientCheapest then
					return Result("fail", string.format("cheapest mismatch: planner=%s client=%s", tostring(cheapest), tostring(clientCheapest)), { itemID = itemID })
				end
				if type(planner.OpeningPrice) == "function" and expectedSuggested ~= nil then
					local suggested = planner.OpeningPrice(offers, nil, nil, nil, nil)
					if suggested ~= expectedSuggested then
						return Result("fail", string.format("suggested mismatch (#221): planner=%s expected=%s", tostring(suggested), tostring(expectedSuggested)), { itemID = itemID })
					end
				end
			end
			return Result("pass", string.format("itemID=%d offers=%d suggested=%s", itemID, #offers, tostring(expectedSuggested)), { itemID = itemID, offers = #offers })
		end,
		FLOW_TIMEOUT_SEC
	)
end

-- ---------------------------------------------------------------------------
-- 7. flow-my-auctions (real fields: id, qty, unitPrice/totalPrice)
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
			-- Real Agio owned row fields: id, qty, unitPrice, totalPrice. Missing value FAILS.
			local byID = {}
			for i = 1, #agioList do
				local a = agioList[i]
				if not a or a.id == nil then
					return Result("fail", string.format("missing id in agio owned row %d", i))
				end
				byID[a.id] = a
			end
			for i = 1, clientCount do
				local c = ReadClientOwnedInfo(ah, i)
				if not c or c.auctionID == nil then
					return Result("fail", string.format("missing auctionID in client owned row %d", i))
				end
				local a = byID[c.auctionID]
				if not a then
					return Result("fail", "missing owned id in agio: " .. tostring(c.auctionID), {
						clientOwned = clientCount,
						agioOwned = #agioList,
					})
				end
				local cQty = math.max(1, math.floor(tonumber(c.quantity) or tonumber(c.count) or 1))
				local aQty = tonumber(a.qty)
				if aQty == nil or aQty ~= cQty then
					return Result("fail", string.format("owned qty mismatch for %s: client=%d agio=%s", tostring(c.auctionID), cQty, tostring(aQty)))
				end
				local cPrice = tonumber(c.buyoutAmount) or tonumber(c.buyoutPrice) or tonumber(c.bidAmount)
				local aPrice = tonumber(a.unitPrice)
				local aTotal = tonumber(a.totalPrice)
				if cPrice ~= nil and cPrice > 0 and aPrice ~= cPrice and aTotal ~= cPrice then
					return Result("fail", string.format("owned price mismatch for %s: client=%d agio=%s/%s", tostring(c.auctionID), cPrice, tostring(aPrice), tostring(aTotal)))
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
-- 8. flow-sniper (follow-up search waits for busy/throttled client!)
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

	local wasActive = type(sniper.IsActive) == "function" and sniper.IsActive() == true
	local runState = StateOf(ctx)
	runState.sniperWasActive = wasActive
	runState.sniperStateCaptured = true

	local sentBefore = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or 0
	local okStart, errStart = xpcall(function()
		sniper.Start()
	end, Safety.Traceback)
	if not okStart then
		return Result("fail", "sniper failed to start: " .. Safety.ShortError(errStart))
	end

	local phase = "sniper"
	local gotAnswer = false
	local followupSent = false
	local followupWaitStart = nil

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

	local function TryFollowup(elapsed)
		local ok, refusal = ah.Query.Browse("")
		if ok then
			followupSent = true
			return nil
		end
		if IsBusyRefusal(refusal) then
			followupWaitStart = followupWaitStart or elapsed
			if elapsed and (elapsed - followupWaitStart) >= SEND_WAIT_SEC then
				RestoreSniper()
				return Result("fail", Strings.T("r_timeout", SEND_WAIT_SEC) .. " (followup busy)")
			end
			return nil
		end
		RestoreSniper()
		return Result("fail", "follow-up search refused after sniper: " .. tostring(refusal))
	end

	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-sniper"),
		wait = {
			limitSec = SNIPER_MAX_SEC + SEND_WAIT_SEC + FLOW_TIMEOUT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_CLOSED" },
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
					return TryFollowup(elapsed)
				end
				if phase == "followup" and not followupSent then
					return TryFollowup(elapsed)
				end
				return nil
			end,
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					StopSniper()
					RestoreSniper()
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and phase == "followup" and not followupSent then
					return TryFollowup(nil)
				end
				if phase == "sniper" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					local sentAfter = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().sent) or sentBefore
					if sentAfter == sentBefore then
						return nil -- the answer of another search: the Sniper has not asked yet
					end
					gotAnswer = true
					StopSniper()
					if sentAfter <= sentBefore then
						RestoreSniper()
						return Result("fail", "sniper received answer without sending a request")
					end
					phase = "followup"
					return TryFollowup(nil)
				end
				if phase == "followup" and followupSent and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					RestoreSniper()
					return Result("pass", "sniper asked, stopped and follow-up search answered", { sniperAnswered = gotAnswer, restored = wasActive })
				end
				return nil
			end,
			onTimeout = function()
				StopSniper()
				RestoreSniper()
				return Result("fail", Strings.T("r_timeout", SNIPER_MAX_SEC + SEND_WAIT_SEC + FLOW_TIMEOUT_SEC), { phase = phase, sniperAnswered = gotAnswer })
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 9. flow-cleanup (single run never blames player settings)
-- ---------------------------------------------------------------------------

local function RunCleanup(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local sniper = agio.MODULES and agio.MODULES.SniperEngine
	local runState = StateOf(ctx)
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
		end
	end
	if runState.prefsBefore ~= nil and type(agio.db) == "table" then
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
