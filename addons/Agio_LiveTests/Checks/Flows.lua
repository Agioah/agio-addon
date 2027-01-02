-- Real read-only Auction House flow checks for Agio_LiveTests (group "flows", #263).
-- Uses the same public functions the windows use (Agio.AH.Query, Agio.AH.Api, Agio.AH.Gate, Agio.AH.Refresh,
-- Agio.MODULES.SellPlanner, Agio.MODULES.SniperEngine, Agio.MODULES.ItemListSort).
-- Never calls buy, bid, post, cancel or Full Scan APIs. Common trade goods are resolved by item ID (never fixed names).

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety

local FLOW_TIMEOUT_SEC = 12
local SNIPER_MAX_SEC = 30

-- Common trade goods by item ID (resolved at runtime in the client's locale).
local TRADE_GOOD_A = 2589 -- Linen Cloth (stackable commodity)
local TRADE_GOOD_B = 2770 -- Copper Ore (stackable commodity)
local SINGLE_ITEM_FALLBACK = 2901 -- Mining Pick (non-commodity fallback)

local function GetAH(ctx)
	local agio = (ctx and ctx.agio) or _G.Agio
	local ah = agio and agio.AH or nil
	if not ah or not ah.Api or not ah.Gate or not ah.Query then
		return nil, nil
	end
	return agio, ah
end

local function Result(status, reason, numbers)
	return { status = status, reason = reason, numbers = numbers or {} }
end

local function NA()
	return Result("na", Strings.T("na_version"))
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

local function KeyOf(ah, row)
	if not row then
		return ""
	end
	if type(row.key) == "string" and row.key ~= "" then
		return row.key
	end
	if type(ah.Api.KeyString) == "function" then
		return ah.Api.KeyString(row.itemKey or row.itemID)
	end
	local k = row.itemKey
	if type(k) == "table" then
		return "i:" .. tostring(k.itemID or 0)
	end
	return "i:" .. tostring(row.itemID or 0)
end

local function CheckAHOpen(ah)
	if not ah.Gate.IsAHOpen() then
		return Result("skipped", Strings.T("flow_ah_closed"))
	end
	return nil
end

-- Compares Agio's browse items against the client's raw browse results on the same answer.
local function CompareBrowse(ah, raw, items)
	local rawCount = type(raw) == "table" and #raw or 0
	local itemCount = type(items) == "table" and #items or 0
	if rawCount ~= itemCount then
		return false, string.format("count mismatch: client=%d agio=%d", rawCount, itemCount)
	end
	local byKey = {}
	for i = 1, itemCount do
		byKey[KeyOf(ah, items[i])] = items[i]
	end
	for i = 1, rawCount do
		local r = raw[i]
		local k = KeyOf(ah, r)
		local a = byKey[k]
		if not a then
			return false, "missing row in agio: " .. k
		end
		if r.minPrice ~= nil and a.minPrice ~= nil and r.minPrice ~= a.minPrice then
			return false, string.format("price mismatch for %s: client=%s agio=%s", k, tostring(r.minPrice), tostring(a.minPrice))
		end
		if r.totalQuantity ~= nil and a.totalQuantity ~= nil and r.totalQuantity ~= a.totalQuantity then
			return false, string.format("qty mismatch for %s: client=%s agio=%s", k, tostring(r.totalQuantity), tostring(a.totalQuantity))
		end
	end
	return true, nil
end

local function KeyCounts(ah, raw)
	local counts = {}
	local doubled = nil
	for i = 1, #(raw or {}) do
		local k = KeyOf(ah, raw[i])
		counts[k] = (counts[k] or 0) + 1
		if counts[k] > 1 and not doubled then
			doubled = k
		end
	end
	return counts, doubled
end

-- ---------------------------------------------------------------------------
-- 1. flow-search-text
-- ---------------------------------------------------------------------------

local function RunSearchText(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local text = ResolveItemName(agio, ah, TRADE_GOOD_A) or ResolveItemName(agio, ah, TRADE_GOOD_B) or ""
	local ok, refusal = ah.Query.Browse(text)
	if not ok then
		return Result("fail", "browse refused: " .. tostring(refusal or "unavailable"), { textLen = #text })
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-search-text"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					return nil
				end
				local raw = ah.Api.GetBrowseResults() or {}
				local items = ah.Query.GetBrowseItems() or {}
				local eq, diff = CompareBrowse(ah, raw, items)
				local nums = { textLen = #text, clientRows = #raw, agioRows = #items }
				if not eq then
					return Result("fail", diff, nums)
				end
				return Result("pass", string.format("rows=%d match client", #items), nums)
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC), { textLen = #text })
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 2. flow-multi-search
-- ---------------------------------------------------------------------------

local function RunMultiSearch(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end
	if type(ah.Query.SearchItemKeys) ~= "function" then
		return NA()
	end
	local keys = { MakeKey(ah, TRADE_GOOD_A), MakeKey(ah, TRADE_GOOD_B) }
	local ok, refusal = ah.Query.SearchItemKeys(keys)
	if not ok then
		return Result("fail", "multi search refused: " .. tostring(refusal or "unavailable"))
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-multi-search"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					return nil
				end
				local raw = ah.Api.GetBrowseResults() or {}
				local items = ah.Query.GetBrowseItems() or {}
				local byKey = {}
				for i = 1, #items do
					byKey[KeyOf(ah, items[i])] = true
				end
				for i = 1, #raw do
					local k = KeyOf(ah, raw[i])
					if not byKey[k] then
						return Result("fail", "missing listed item: " .. k, { clientRows = #raw, agioRows = #items })
					end
				end
				return Result("pass", string.format("listed=%d client=%d", #items, #raw), { clientRows = #raw, agioRows = #items })
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC))
			end,
		},
	}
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
		return NA()
	end
	local ok, refusal = ah.Query.Browse("", picked.filters)
	if not ok then
		return Result("fail", "category browse refused: " .. tostring(refusal or "unavailable"))
	end
	local stage = "page1"
	local page1Count = 0
	local page1Keys = nil
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-category-pages"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC * 2,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				local raw = ah.Api.GetBrowseResults() or {}
				if stage == "page1" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					page1Count = #raw
					local counts, doubled = KeyCounts(ah, raw)
					page1Keys = counts
					if doubled then
						return Result("fail", "doubled key on page 1: " .. doubled, { page1 = page1Count })
					end
					if ah.Api.HasFullBrowseResults() then
						return Result("pass", string.format("pages=1 rows=%d", page1Count), { pages = 1, page1 = page1Count })
					end
					stage = "page2"
					if type(ah.Query.RequestMoreBrowse) == "function" then
						ah.Query.RequestMoreBrowse()
					end
					return nil
				end
				if stage == "page2" and (event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") then
					local counts, doubled = KeyCounts(ah, raw)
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
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC * 2), { stage = stage, page1 = page1Count })
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 4. flow-offers-order
-- ---------------------------------------------------------------------------

local function CompareOffers(rawCount, offers)
	local agioCount = type(offers) == "table" and #offers or 0
	if rawCount ~= agioCount then
		return false, string.format("offer count mismatch: client=%d agio=%d", rawCount, agioCount)
	end
	return true, nil
end

local function RunOffersOrder(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local commKey = MakeKey(ah, TRADE_GOOD_A)
	local ok, refusal = ah.Query.SearchItem(commKey, "buy")
	if not ok then
		return Result("fail", "item search refused: " .. tostring(refusal or "unavailable"))
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-offers-order"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = { "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event, arg1)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
					local id = tonumber(arg1) or TRADE_GOOD_A
					local rawCount = ah.Api.GetNumCommoditySearchResults(id) or 0
					local offers = ah.Query.GetSearchOffers(commKey, true) or {}
					local eq, diff = CompareOffers(rawCount, offers)
					if not eq then
						return Result("fail", diff, { clientOffers = rawCount, agioOffers = #offers })
					end
					-- Verify sort reversal when picking the same order key again.
					local sorter = agio.MODULES and agio.MODULES.ItemListSort
					local sortReversed = true
					if sorter and type(sorter.NextOrder) == "function" then
						local _, dir1 = sorter.NextOrder("unit", "asc", "unit")
						local _, dir2 = sorter.NextOrder("unit", dir1, "unit")
						sortReversed = (dir1 ~= dir2)
						if not sortReversed then
							return Result("fail", "sort did not reverse on second pick", { clientOffers = rawCount })
						end
					end
					return Result("pass", string.format("offers=%d sortReversed=%s", #offers, tostring(sortReversed)), {
						clientOffers = rawCount,
						agioOffers = #offers,
						sortReversed = sortReversed,
					})
				end
				return nil
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC))
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 5. flow-refresh
-- ---------------------------------------------------------------------------

local function RunRefresh(ctx)
	local agio, ah = GetAH(ctx)
	if not agio or not ah then return NA() end
	local closed = CheckAHOpen(ah)
	if closed then return closed end

	local beforeAns = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().answered) or 0
	local triggered = false
	if ah.Refresh and type(ah.Refresh.RequestRefresh) == "function" then
		triggered = ah.Refresh.RequestRefresh("button") == true
	end
	if not triggered then
		triggered = ah.Query.Browse("") == true
	end
	if not triggered then
		return Result("fail", "refresh could not send a request")
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-refresh"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = {
				"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
				"COMMODITY_SEARCH_RESULTS_UPDATED",
				"ITEM_SEARCH_RESULTS_UPDATED",
				"AUCTION_HOUSE_CLOSED",
			},
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				local busy = ah.Gate.IsBusy()
				if busy then
					return Result("fail", "gate still busy after refresh answer")
				end
				local afterAns = (type(ah.Query.BrowseLedger) == "function" and ah.Query.BrowseLedger().answered) or beforeAns + 1
				return Result("pass", "answer arrived and gate is free", { before = beforeAns, after = afterAns, busy = busy })
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC))
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 6. flow-sell-read (read-only bag item -> search -> compare CheapestUnit)
-- ---------------------------------------------------------------------------

local function FindSellableBagItem(ah)
	if type(ah.Api.CanReadBags) ~= "function" or not ah.Api.CanReadBags() then
		return nil
	end
	local lastBag = (type(ah.Api.LastBagIndex) == "function" and ah.Api.LastBagIndex()) or 4
	for bag = 0, lastBag do
		local slots = ah.Api.GetContainerNumSlots(bag) or 0
		for slot = 1, slots do
			local info = ah.Api.GetContainerItemInfo(bag, slot)
			if type(info) == "table" and info.itemID and not info.isBound and not info.isLocked then
				return info.itemID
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

	local itemID = FindSellableBagItem(ah)
	if not itemID then
		return Result("na", Strings.T("flow_no_sell_item"))
	end
	local key = MakeKey(ah, itemID)
	local ok, refusal = ah.Query.SearchItem(key, "sell")
	if not ok then
		return Result("fail", "sell search refused: " .. tostring(refusal or "unavailable"), { itemID = itemID })
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-sell-read"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = { "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				local isComm = (event == "COMMODITY_SEARCH_RESULTS_UPDATED")
				local offers = ah.Query.GetSearchOffers(key, isComm) or {}
				local planner = agio.MODULES and agio.MODULES.SellPlanner
				if planner and type(planner.CheapestUnit) == "function" and #offers > 0 then
					local cheapest = planner.CheapestUnit(offers)
					local lowest = nil
					for i = 1, #offers do
						local p = tonumber(offers[i].unitPrice or offers[i].buyout)
						if p and p > 0 and (not lowest or p < lowest) then
							lowest = p
						end
					end
					if cheapest ~= lowest then
						return Result("fail", string.format("cheapest mismatch: planner=%s live=%s", tostring(cheapest), tostring(lowest)), { itemID = itemID })
					end
				end
				return Result("pass", string.format("itemID=%d offers=%d read-only", itemID, #offers), { itemID = itemID, offers = #offers })
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC), { itemID = itemID })
			end,
		},
	}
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
	local ok = ah.Query.QueryOwned("live_qa")
	if not ok then
		return Result("fail", "owned query refused")
	end
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-my-auctions"),
		wait = {
			limitSec = FLOW_TIMEOUT_SEC,
			events = { "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				local clientCount = ah.Api.GetNumOwnedAuctions() or 0
				local agioList = ah.Query.GetOwnedList() or {}
				if clientCount ~= #agioList then
					return Result("fail", string.format("owned mismatch: client=%d agio=%d", clientCount, #agioList), {
						clientOwned = clientCount,
						agioOwned = #agioList,
					})
				end
				return Result("pass", string.format("owned=%d match client", clientCount), {
					clientOwned = clientCount,
					agioOwned = #agioList,
				})
			end,
			onTimeout = function()
				return Result("fail", Strings.T("r_timeout", FLOW_TIMEOUT_SEC))
			end,
		},
	}
end

-- ---------------------------------------------------------------------------
-- 8. flow-sniper (up to 30 s, then verify a search still works)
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
	return {
		status = "open",
		reason = Strings.T("flow_waiting", "flow-sniper"),
		wait = {
			limitSec = SNIPER_MAX_SEC + FLOW_TIMEOUT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" },
			cancel = StopSniper,
			onTick = function(elapsed)
				if phase == "sniper" and (gotAnswer or elapsed >= SNIPER_MAX_SEC) then
					StopSniper()
					phase = "followup"
					local ok = ah.Query.Browse("")
					if not ok then
						return Result("fail", "follow-up search refused after sniper")
					end
				end
				return nil
			end,
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					StopSniper()
					return Result("stopped", Strings.T("flow_ah_closed"))
				end
				if phase == "sniper" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					gotAnswer = true
					StopSniper()
					phase = "followup"
					local ok = ah.Query.Browse("")
					if not ok then
						return Result("fail", "follow-up search refused after sniper")
					end
					return nil
				end
				if phase == "followup" and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					return Result("pass", "sniper stopped and follow-up search answered", { sniperAnswered = gotAnswer })
				end
				return nil
			end,
			onTimeout = function()
				StopSniper()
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
	if sniper and type(sniper.IsActive) == "function" and sniper.IsActive() then
		issues[#issues + 1] = "sniper_active"
	end
	if #issues > 0 then
		return Result("fail", "left open: " .. table.concat(issues, ", "))
	end
	return Result("pass", "no request or wait left open")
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
	{ name = "flow-sniper", digest = "flow-sniper-v1:sniper-30s-stop-followup", descKey = "desc_flow_sniper", run = RunSniper },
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
