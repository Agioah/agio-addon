local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- Sniper: scans the selected categories through C_AuctionHouse (the same API the Buy tab uses),
-- keeps the items whose lowest price is under the sniper threshold, then reads each candidate's
-- offers and lists only the auctions that are worth buying.
local SniperEngine = {}
Agio.MODULES.SniperEngine = SniperEngine

local STATE_IDLE = "IDLE"
local STATE_WAIT_READY = "WAIT_READY"
local STATE_QUERYING = "QUERYING"
local STATE_SEARCHING = "SEARCHING"
local STATE_PAUSED = "PAUSED"

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah_sniper", {
		status_ah_closed = { es = "Abre la Casa de Subastas", en = "Open the Auction House" },
		status_waiting_turn = { es = "Esperando turno de la subasta...", en = "Waiting for the auction house..." },
		status_resuming = { es = "Reanudando Sniper...", en = "Resuming Sniper..." },
		status_new_scan = { es = "Nuevo escaneo...", en = "New scan..." },
		cat_bis_leveling = { es = "BiS Leveling", en = "Leveling BiS" },
		cat_bis_short = { es = "BiS nivel 55-60", en = "BiS level 55-60" },
		status_browse_done = { es = "%s: %d objetos, %d bajo el umbral", en = "%s: %d items, %d under the threshold" },
		status_reviewed = { es = "Revisado %d/%d · %d deals", en = "Checked %d/%d · %d deals" },
		status_no_answer_category = { es = "Sin respuesta · siguiente categoría", en = "No answer · next category" },
		status_no_answer_item = { es = "Sin respuesta · siguiente objeto", en = "No answer · next item" },
		status_loading_more = { es = "Cargando más resultados...", en = "Loading more results..." },
		status_api_unavailable = { es = "API de subasta no disponible", en = "Auction API not available" },
		status_starting = { es = "Iniciando Sniper...", en = "Starting Sniper..." },
		status_paused = { es = "En pausa", en = "Paused" },
		status_ready_next = { es = "Listo · %d deals · siguiente: %s", en = "Done · %d deals · next: %s" },
		status_scanning_category = { es = "Escaneando %s...", en = "Scanning %s..." },
		status_reviewing_item = { es = "Revisando %s (%d/%d)...", en = "Checking %s (%d/%d)..." },
	})
end

local WATCHDOG_SEC = 6.0
local POLL_INTERVAL_SEC = 0.25
local CYCLE_PAUSE_SEC = 3.0
-- A refused step never stops the scan: it waits this long and sends the same request again (no toast, no modal).
local RETRY_PAUSE_SEC = 2.0
local MAX_RESULTS = 200
local MAX_CANDIDATES = 40
local MAX_MORE_BROWSE_REQUESTS = 3
-- The offer limit: an item whose offers crowd the market is normal supply, not a snipe, so it is hidden. An offer counts when
-- it is under the max % of market or within this many percentage points of the best offer. The weighted count of those
-- offers that hides the whole item is the sniperMaxCrowdLots preference (0 = show every group).
local CROWD_BAND_PCT = 5
-- The resale rule of a non-stackable item (docs/spec/03, "Resale price of a non-stackable item"): the levels of the offers
-- join within RESALE_BAND_PCT, a normal-supply level needs RESALE_MIN_UNITS units, and allowed(M) is linear between the
-- points { market in copper, percent }: 1s 10 %, 5s 30 %, 10s 50 %, 50s 60 %, 1g 70 %, 2500g 80 %.
local RESALE_BAND_PCT = 5
local RESALE_MIN_UNITS = 3
local ALLOWED_POINTS = { { 100, 10 }, { 500, 30 }, { 1000, 50 }, { 5000, 60 }, { 10000, 70 }, { 25000000, 80 } }

local state = STATE_IDLE
-- nil until a state sets its text: the idle text (ah.sniper_status_idle) is registered by the Sniper view, which loads after
-- this module, so it is resolved when the status is read (CurrentStatus), never at load time.
local statusMessage = nil
local listeners = {}

local queryToken = 0
-- The numbers of the browse queries of the scan that have no answer yet, oldest first (Query.BrowseLedger).
local openQuestions = {}
local catQueue = {}
local catCursor = 1
local currentCat = nil
local candidates = {}
local candidateIdx = 0
local currentCandidate = nil
local deferredCandidate = nil
local moreBrowseRequests = 0
local keyBatches = nil
local keyBatchIdx = 0
-- The batch in `keyBatchIdx` was already counted and its request may be waiting for an answer: a retry or a resume
-- sends the same batch again instead of moving to the next one.
local keyBatchPending = false
local batchBrowseItems = nil
local batchBrowseSeen = nil
-- Priority live rechecks queued after a purchase GAME_ERROR: drained before any browse or normal candidate.
local recheckQueue = {}

-- The items the sniper holds as candidates keep their price history (Agio.HistoryStore.IsRelevant). The sniper's configuration
-- holds categories, not items, so its relevant items are the ones it is looking at now.
if Agio.HistoryStore and Agio.HistoryStore.RegisterRelevance then
	Agio.HistoryStore.RegisterRelevance("ah.sniper", function(add)
		for i = 1, #candidates do
			local item = candidates[i].item
			if item and item.itemKey then
				add(item.itemKey)
			end
		end
	end)
end
local cycleWaitUntil = 0
-- The next moment a refused step may try again. The scan never stops for a refusal: it waits and resends.
local retryAt = 0
-- True while the Auction House is closed: the scan keeps its position and waits, then goes on when it opens again.
local suspended = false
local phase = "browse" -- "browse" | "search"
-- Purchase attempts in progress (BeginBuy/EndBuy pairs). They no longer pause the scan: the gate keeps the auction
-- query channel for the buy, and the scan waits its turn and goes on by itself.
local buyDepth = 0
local buyingAny = 0
local buyingKeys = {}

local results = {}
local tickFrame = nil
local tickElapsed = 0
local eventsBound = false

-- The scan's selection (categories, BiS classes, subcategories) is three preferences (Core/SniperSelection.lua), read at each
-- use: the engine never writes them (the Sniper window does, through Agio.Config.ChangeSniperSelection).
local function CurrentSelection()
	return {
		categories = Agio.Config.Get("sniperCategories") or {},
		bisClasses = Agio.Config.Get("sniperBisClasses") or {},
		subCategories = Agio.Config.Get("sniperSubCategories") or {},
	}
end

--- The Sniper's thresholds, read from the configuration at each use (Agio.Config.Get). A change takes effect with the scan
--- restart that CONFIG_CHANGED makes (see below). The defaults: 80 % of market, crowd filter off. There is no minimum
--- profit: a lot is listed or bought only when it leaves a profit above zero (see `LeavesProfit`).
---@return { maxPct: number, maxCrowdLots: number }
local function Thresholds()
	return {
		maxPct = tonumber(Agio.Config.Get("sniperMaxPct")) or 80,
		maxCrowdLots = tonumber(Agio.Config.Get("sniperMaxCrowdLots")) or 0,
	}
end

--- Whether a lot leaves a profit: the net sale value minus the price paid is above zero. Break-even is not a profit.
---@param netSale integer The market value after the house cut, in copper.
---@param paid integer The price paid for the lot, in copper.
---@return boolean
local function LeavesProfit(netSale, paid)
	return (netSale - paid) > 0
end

--- Whether an item is non-stackable for the offer limit and the resale rule: one piece per unit and not a commodity. A missing
--- maxStack is not.
---@param isComm boolean|nil
---@param maxStack number|nil
---@return boolean
local function IsNonStackable(isComm, maxStack)
	return isComm ~= true and tonumber(maxStack) == 1
end

--- How many lots one offer adds to the offer limit's count. A commodity offer adds its number of sellers, because the client
--- gives no names. A non-stackable item (maxStack 1) adds its quantity, because one client row can hold several equal auctions.
--- Any other offer adds its number of sellers. Every offer adds at least 1.
---@param isComm boolean
---@param maxStack number|nil
---@param qty number|nil
---@param ownerCount number|nil
---@return integer
local function CrowdWeight(isComm, maxStack, qty, ownerCount)
	local sellers = math.max(1, math.floor(tonumber(ownerCount) or 1))
	if IsNonStackable(isComm, maxStack) then
		return math.max(sellers, math.floor(tonumber(qty) or 1))
	end
	return sellers
end

--- allowed(M): the percent a lot may be compared with its resale price, by the market value M (copper). Linear between the
--- points of ALLOWED_POINTS, flat outside them.
---@param market number
---@return number
local function AllowedPct(market)
	local first, last = ALLOWED_POINTS[1], ALLOWED_POINTS[#ALLOWED_POINTS]
	if market <= first[1] then
		return first[2]
	end
	for i = 2, #ALLOWED_POINTS do
		local hi = ALLOWED_POINTS[i]
		if market <= hi[1] then
			local lo = ALLOWED_POINTS[i - 1]
			return lo[2] + (hi[2] - lo[2]) * (market - lo[1]) / (hi[1] - lo[1])
		end
	end
	return last[2]
end

--- The margin of a non-stackable lot: its price is at most resale * min(max %, allowed(M)) / 100. The list and the purchase
--- check both use it, so they agree.
---@param unit number the unit price of the lot (copper)
---@param market number the market value M (copper)
---@param resale number the resale price R (copper)
---@param maxPct number the Sniper's max % of market
---@return boolean
local function WithinResaleMargin(unit, market, resale, maxPct)
	return unit <= resale * math.min(maxPct, AllowedPct(market)) / 100
end

--- The resale rule of one non-stackable item's answer (docs/spec/03, "Resale price of a non-stackable item"). Pure: it reads the
--- offers and the market only and sorts its own copy. Own offers, offers without a price and offers over the market never count.
---@param offers table[] the normalised offers of the answer (unitPrice or price, isMine, qty, ownerCount)
---@param market number the market value M (copper)
---@return { resale: number, normalSupply: boolean, reason: string, cheapUnits: integer, wallUnits: integer|nil }
local function ResaleRule(offers, market)
	local ladder = {}
	for i = 1, #offers do
		local o = offers[i]
		local unit = tonumber(o.unitPrice) or tonumber(o.price) or 0
		if unit > 0 and not o.isMine and unit <= market then
			ladder[#ladder + 1] = { price = unit, units = CrowdWeight(false, 1, o.qty, o.ownerCount) }
		end
	end
	table.sort(ladder, function(a, b)
		return a.price < b.price
	end)

	-- A level's price is its lowest price, the first offer that opened it.
	local levels = {}
	for i = 1, #ladder do
		local e = ladder[i]
		local open = levels[#levels]
		if open and e.price * 100 <= open.price * (100 + RESALE_BAND_PCT) then
			open.units = open.units + e.units
		else
			levels[#levels + 1] = { price = e.price, units = e.units }
		end
	end

	local cheapest = levels[1]
	if not cheapest then
		return { resale = market, normalSupply = false, reason = "no_offers", cheapUnits = 0, wallUnits = nil }
	end
	-- The wall: the level with the most units above the cheapest; on a tie the cheaper one (the first found).
	local wall = nil
	for i = 2, #levels do
		if wall == nil or levels[i].units > wall.units then
			wall = levels[i]
		end
	end
	local normalSupply = cheapest.units >= RESALE_MIN_UNITS and (wall == nil or cheapest.units >= wall.units)
	local resale = wall and math.min(wall.price, market) or market
	local reason = normalSupply and "normal_supply" or (wall and "wall" or "no_wall")
	return {
		resale = resale,
		normalSupply = normalSupply,
		reason = reason,
		cheapUnits = cheapest.units,
		wallUnits = wall and wall.units or nil,
	}
end

local function CurrentStatus()
	return statusMessage or Agio.Strings.T("ah", "sniper_status_idle")
end

local function EmitUpdate()
	for i = 1, #listeners do
		Agio.SafeCall("ah.sniper", "listener", listeners[i], state, CurrentStatus())
	end
end

local function SetState(nextState, msg)
	state = nextState
	if msg ~= nil then
		statusMessage = msg
	end
	EmitUpdate()
end

-- The reference of an item in the open house, in copper (0 when there is none): the market value (typical) when there is one,
-- else the usual price (the median of the complete Full Scans of the house, Agio_History/UsualPrice.lua). The latest lowest is never
-- a reference: the Sniper's own browses write it, so every price would compare with itself and no lot would pass.
local function ResolveMarketPrice(key)
	local pe = Agio.PriceEngine
	local house = Agio.AH.GetOpenHouseKey()
	if not key or key == "" or not pe or not house then
		return 0
	end
	local market = pe.GetMarketValue(key, { house = house })
	if (tonumber(market) or 0) > 0 then
		return math.floor(market)
	end
	local usual = pe.GetUsualPrice(key, { house = house })
	return math.floor(tonumber(usual) or 0)
end

-- The usual prices live in the load-on-demand history addon (Agio_History/UsualPrice.lua): the Sniper loads it before it reads
-- them. Ensure returns at once when it is loaded.
local function EnsureUsualStore(reason)
	if Agio.HistoryStore and Agio.HistoryStore.Ensure then
		Agio.HistoryStore.Ensure(reason)
	end
end

--- The notice of the open house when no market data covers it (see PriceEngine.HasMarketData): "first" with no complete Full
--- Scan day yet, "few" with one or two days (the Sniper still works), nil with three or more days or with market data.
---@param of? string the house to look at (the open house when nil)
---@return string|nil
function SniperEngine.GetDataNotice(of)
	local pe = Agio.PriceEngine
	local house = of or Agio.AH.GetOpenHouseKey()
	if not pe or not house or pe.HasMarketData(house) then
		return nil
	end
	EnsureUsualStore("sniper.notice")
	local days = pe.GetScanDays(house)
	if days <= 0 then
		return "first"
	end
	if days <= 2 then
		return "few"
	end
	return nil
end

local function Now()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

-- Only the results of the category being read go stale: the rows of the other categories stay as they are until their
-- own turn comes, so a scan pass never overwrites the list the player is reading. A stale row is awaiting the answer of
-- its item: the pass searches every such row again (CollectCandidates), and its answer keeps or removes it.
local function MarkCategoryStale(catName)
	for i = 1, #results do
		if results[i].category == catName then
			results[i].stale = true
		end
	end
end

-- Removes the rows that `drop` selects and logs how many went, per item, with the reason. Returns how
-- many rows went; nothing is logged when none did.
---@param drop fun(row: table): boolean
---@param reason string no_answer | not_offered | other_view | house_closed | category_off | offer_gone | game_error | stale_quote | row_unconfirmed
---@return integer
local function RetireRows(drop, reason)
	local perItem, items = {}, {}
	local total = 0
	for i = #results, 1, -1 do
		local entry = results[i]
		if drop(entry) then
			table.remove(results, i)
			total = total + 1
			local k = entry.itemKeyStr
			if not perItem[k] then
				perItem[k] = { itemID = entry.itemID, removed = 0 }
				items[#items + 1] = k
			end
			perItem[k].removed = perItem[k].removed + 1
		end
	end
	for i = 1, #items do
		local info = perItem[items[i]]
		Agio.Log("info", "ah.sniper", "rows.retired", "Sniper rows of a lot no longer for sale were removed", {
			itemID = info.itemID, removed = info.removed, reason = reason,
		})
	end
	return total
end

-- The rows of one item (by its key string).
---@param itemKeyStr string|nil
---@param reason string
---@return integer
local function RetireItemRows(itemKeyStr, reason)
	if not itemKeyStr then
		return 0
	end
	return RetireRows(function(row)
		return row.itemKeyStr == itemKeyStr
	end, reason)
end

local function ResetKeyBatchState()
	keyBatches = nil
	keyBatchIdx = 0
	keyBatchPending = false
	batchBrowseItems = nil
	batchBrowseSeen = nil
end

-- The BiS category has its item list: the shipped level 55-60 list (Agio.BisShort) always has one, and Agio Sync adds to it.
---@return boolean
local function BisAvailable()
	local pe = Agio.PriceEngine
	return pe ~= nil and type(pe.GetBisLevelingItemIds) == "function" and pe.GetBisLevelingItemIds() ~= nil
end

--- Category list for the Sniper UI and scan queue: always inserts the virtual BiS category at position 3 (right after
--- Weapons and Armor). It is always usable: its name tells which list it scans, "BiS Leveling" when Agio Sync published
--- the list, "BiS nivel 55-60" (the shipped short list) otherwise.
---@return table[]
function SniperEngine.GetCategories()
	local raw = (Agio.AH and Agio.AH.Query and Agio.AH.Query.GetCategories and Agio.AH.Query.GetCategories()) or {}
	local cats = {}
	for i = 1, #raw do
		cats[i] = raw[i]
	end
	local bisIds, bisClasses = nil, nil
	local hasList = BisAvailable()
	if hasList then
		bisIds = Agio.PriceEngine and type(Agio.PriceEngine.GetBisLevelingItemIds) == "function"
			and Agio.PriceEngine.GetBisLevelingItemIds() or nil
		bisClasses = Agio.PriceEngine and type(Agio.PriceEngine.GetBisLevelingClasses) == "function"
			and Agio.PriceEngine.GetBisLevelingClasses() or nil
	end
	local withSync = Agio.PriceEngine and type(Agio.PriceEngine.HasBisSyncList) == "function"
		and Agio.PriceEngine.HasBisSyncList() == true
	local bisName = Agio.Strings.T("ah_sniper", withSync and "cat_bis_leveling" or "cat_bis_short")
	local classesForUi = hasList and ((SniperEngine.GetBisClasses and SniperEngine.GetBisClasses()) or bisClasses) or {}
	local bisCat = {
		id = "bis_leveling",
		name = bisName,
		kind = "item_keys",
		itemIds = hasList and bisIds or nil,
		classes = classesForUi,
	}
	table.insert(cats, math.min(#cats + 1, 3), bisCat)
	return cats
end

local function FindCategory(catId)
	local cats = SniperEngine.GetCategories()
	for i = 1, #cats do
		if cats[i].id == catId then
			return cats[i]
		end
	end
	return nil
end

local SelectionRules = Agio.SniperSelection

local function IsSubCategoryEnabled(cfg, subId)
	return SelectionRules.IsSubCategoryEnabled(cfg, subId)
end

local function CombineSubFilters(subs)
	local out, seen = {}, {}
	for i = 1, #subs do
		local filters = subs[i].filters or {}
		for j = 1, #filters do
			local f = filters[j]
			local sig = tostring(f.classID or "") .. ":" .. tostring(f.subClassID or "") .. ":" .. tostring(f.inventoryType or "")
			if not seen[sig] then
				seen[sig] = true
				out[#out + 1] = f
			end
		end
	end
	return out
end

-- The filters of one category: the whole parent when every subcategory is active, the union of the selected
-- subcategories otherwise, and nil when the category has subcategories and none of them is selected.
local function CategoryFilters(cfg, cat)
	local subs = cat.subCategories
	if type(subs) ~= "table" or #subs == 0 then
		return cat.filters, cat.implicitFilter
	end
	local selected = {}
	for i = 1, #subs do
		if IsSubCategoryEnabled(cfg, subs[i].id) then
			selected[#selected + 1] = subs[i]
		end
	end
	if #selected == 0 then
		return nil, nil
	end
	if #selected == #subs then
		return cat.filters, cat.implicitFilter
	end
	return CombineSubFilters(selected), (selected[1].implicitFilter or cat.implicitFilter)
end

local function BuildCategoryQueue()
	local cfg = CurrentSelection()
	local cats = SniperEngine.GetCategories()
	local queue = {}
	for i = 1, #cats do
		local c = cats[i]
		local bisReady = c.id ~= "bis_leveling"
			or (BisAvailable() and ((type(c.itemIds) == "table" and #c.itemIds > 0) or (type(c.classes) == "table" and #c.classes > 0)))
		if c and c.id ~= nil and cfg.categories[c.id] == true and bisReady then
			local filters, implicitFilter = CategoryFilters(cfg, c)
			local hasSubs = type(c.subCategories) == "table" and #c.subCategories > 0
			if not (hasSubs and filters == nil) then
				queue[#queue + 1] = {
					id = c.id,
					name = c.name or tostring(c.id),
					kind = c.kind,
					itemIds = c.itemIds,
					filters = filters,
					implicitFilter = implicitFilter,
					subCategories = c.subCategories,
				}
			end
		end
	end
	if #queue == 0 then
		queue[1] = { id = nil, name = "Global", filters = nil, implicitFilter = nil }
	end
	catQueue = queue
	if catCursor > #catQueue then
		catCursor = 1
	end
end

-- The classes of the BiS list (the shipped ones joined with Agio Sync's), or an empty list when neither has classes.
local function BisClassList()
	if not BisAvailable() then
		return {}
	end
	if Agio.PriceEngine and type(Agio.PriceEngine.GetBisLevelingClasses) == "function" then
		return Agio.PriceEngine.GetBisLevelingClasses() or {}
	end
	return {}
end

local function IsBisClassEnabled(cfg, token)
	return SelectionRules.IsBisClassEnabled(cfg, token)
end

-- The BiS item IDs of the selected classes, or nil when the list has no class metadata (the flat list is used).
local function ResolveBisItemIds(cfg)
	if #BisClassList() == 0 then
		return nil
	end
	if Agio.PriceEngine and type(Agio.PriceEngine.GetBisLevelingItemIdsForClasses) == "function" then
		return Agio.PriceEngine.GetBisLevelingItemIdsForClasses(cfg.bisClasses) or {}
	end
	return nil
end

local function CategoryItemIds(cat)
	if cat.id == "bis_leveling" then
		if not BisAvailable() then
			return {}
		end
		local selected = ResolveBisItemIds(CurrentSelection())
		if selected ~= nil then
			return selected
		end
	end
	return cat.itemIds or {}
end

-- Rebuilds the queue and retires the rows of every category it no longer holds: a deselected category, a BiS list that left
-- the scan, and the old name of a renamed BiS category (its rows would never be rechecked under that name). The queue names
-- its categories by row.category; with nothing selected it holds the one "Global" category. A threshold change keeps the rows.
local function RebuildQueue()
	local before = {}
	for i = 1, #catQueue do
		before[catQueue[i].name] = true
	end
	BuildCategoryQueue()
	local after = {}
	for i = 1, #catQueue do
		after[catQueue[i].name] = true
	end
	local gone = {}
	for name in pairs(before) do
		if not after[name] then
			gone[name] = true
		end
	end
	-- Drop any queued recheck whose category, subcategory or BiS class left the scan.
	local function PruneRechecks(allowedFn)
		local kept = {}
		for i = 1, #recheckQueue do
			local cand = recheckQueue[i]
			local probe = {
				category = cand.category,
				itemID = cand.item and cand.item.id,
				classID = cand.item and cand.item.classID,
				subClassID = cand.item and cand.item.subClassID,
			}
			if allowedFn(probe) then
				kept[#kept + 1] = cand
			end
		end
		recheckQueue = kept
	end

	-- A category that left the selection takes its rows and queued rechecks with it at once.
	if next(gone) ~= nil then
		local catAllowed = function(row)
			return not gone[row.category]
		end
		RetireRows(function(row)
			return not catAllowed(row)
		end, "category_off")
		PruneRechecks(catAllowed)
	end

	-- A subcategory or BiS class that leaves the scan takes its rows and queued rechecks with it at once, even while its parent stays queued.
	for i = 1, #catQueue do
		local q = catQueue[i]
		if q.id == "bis_leveling" then
			local allowed = {}
			local ids = CategoryItemIds(q)
			for j = 1, #ids do
				allowed[ids[j]] = true
			end
			local keepBis = function(row)
				return row.category ~= q.name or allowed[row.itemID] == true
			end
			RetireRows(function(row)
				return not keepBis(row)
			end, "category_off")
			PruneRechecks(keepBis)
		elseif type(q.subCategories) == "table" and #q.subCategories > 0 and type(q.filters) == "table" then
			local filters = q.filters
			local function MatchesFilters(row)
				local cid, sid = row.classID, row.subClassID
				if cid == nil and row.itemID and Agio.Client and Agio.Client.Has and Agio.Client.Has("GetItemInfoInstant") then
					local _, _, _, _, _, c, s = Agio.Client.GetItemInfoInstant(row.itemID)
					cid, sid = c, s
				end
				if cid == nil then
					return true
				end
				for j = 1, #filters do
					local f = filters[j]
					if f.classID == cid and (f.subClassID == nil or sid == nil or f.subClassID == sid) then
						return true
					end
				end
				return false
			end
			local keepSub = function(row)
				return row.category ~= q.name or MatchesFilters(row)
			end
			RetireRows(function(row)
				return not keepSub(row)
			end, "category_off")
			PruneRechecks(keepSub)
		end
	end
end

local function ResolveMarket(item)
	local m = ResolveMarketPrice(item.key)
	if m > 0 then
		return m
	end
	if item.id then
		return ResolveMarketPrice("i:" .. tostring(item.id))
	end
	return 0
end

-- The fields of a result that may change between two answers of the same lot. The key (and so the row identity) stays.
local RESULT_FIELDS = {
	"itemKeyStr", "itemKey", "itemID", "id", "isCommodity", "auctionID", "offerId", "searchIndex", "name", "quality",
	"icon", "count", "unitPrice", "buyout", "typical", "pctMarket", "estProfit", "owner", "isMarket", "category",
	"maxStack", "crowdLots", "ownerCount", "resale",
}

local function CopyResultFields(dst, src)
	for i = 1, #RESULT_FIELDS do
		local field = RESULT_FIELDS[i]
		dst[field] = src[field]
	end
	dst.stale = false
end

local function RemoveAuction(auction)
	if not auction then
		return
	end
	for i = #results, 1, -1 do
		if results[i] == auction or results[i].key == auction.key then
			table.remove(results, i)
		end
	end
end

local function FinishCandidate()
	currentCandidate = deferredCandidate
	deferredCandidate = nil
end

local function NextCategory()
	if #catQueue == 0 then
		BuildCategoryQueue()
	end
	catCursor = catCursor + 1
	if catCursor > #catQueue then
		catCursor = 1
		cycleWaitUntil = Now() + CYCLE_PAUSE_SEC
	end
	currentCat = catQueue[catCursor]
	phase = "browse"
	candidates = {}
	candidateIdx = 0
	currentCandidate = nil
	deferredCandidate = nil
	moreBrowseRequests = 0
	ResetKeyBatchState()
end

-- Browse results of the current category: the candidates are the items whose lowest price is under the sniper threshold
-- (at most MAX_CANDIDATES) and, first, every item that still has rows of this category. Those rechecks are searched even
-- when the browse no longer returns them, or returns them over the threshold or past the cap: a lot that sold out leaves
-- the list only when its item is searched again. An item that is both is one candidate, the browse item, moved first.
-- Returns the browse count and the number of candidates under the threshold (the rechecks are not counted).
local function CollectCandidates(sourceItems)
	local fresh = sourceItems or (Agio.AH.Query.GetBrowseItems() or {})
	local catName = currentCat and currentCat.name or "Global"
	local th = Thresholds()
	local maxFactor = th.maxPct / 100
	local browseByKey = {}
	local picked = {}
	for i = 1, #fresh do
		local it = fresh[i]
		if it.key then
			browseByKey[it.key] = it
		end
		local minPrice = tonumber(it.minPrice) or 0
		if minPrice > 0 and it.itemKey then
			local market = ResolveMarket(it)
			if market > 0 and minPrice <= market * maxFactor and LeavesProfit(Agio.Money.NetAfterCut(market), minPrice) then
				picked[#picked + 1] = { item = it, typical = market, pct = minPrice / market }
			end
		end
	end
	table.sort(picked, function(a, b) return a.pct < b.pct end)
	local underThreshold = {}
	for i = 1, math.min(#picked, MAX_CANDIDATES) do
		underThreshold[#underThreshold + 1] = picked[i]
	end

	candidates = {}
	local rechecked = {}
	for i = 1, #results do
		local row = results[i]
		local key = row.itemKeyStr
		if row.category == catName and key and not rechecked[key] then
			local item = browseByKey[key]
			if not (item and type(item.itemKey) == "table") then
				item = {
					key = key, itemKey = row.itemKey, id = row.itemID, name = row.name, quality = row.quality,
					icon = row.icon, isCommodity = row.isCommodity, maxStack = row.maxStack,
				}
			end
			if type(item.itemKey) == "table" then
				rechecked[key] = true
				local market = ResolveMarket(item)
				if market <= 0 then
					market = tonumber(row.typical) or 0
				end
				candidates[#candidates + 1] = { item = item, typical = market }
			end
		end
	end
	for i = 1, #underThreshold do
		local cand = underThreshold[i]
		if not rechecked[cand.item.key] then
			candidates[#candidates + 1] = cand
		end
	end

	if Agio.HistoryStore and Agio.HistoryStore.InvalidateRelevance then
		Agio.HistoryStore.InvalidateRelevance()
	end
	candidateIdx = 0
	return #fresh, #underThreshold
end

local function FinishBrowse()
	local sourceItems = (currentCat and currentCat.kind == "item_keys") and batchBrowseItems or nil
	ResetKeyBatchState()
	local total, found = CollectCandidates(sourceItems)
	local catName = currentCat and currentCat.name or "Global"
	Agio.Log("debug", "ah.sniper", "browse.done", "Sniper browse finished", { category = catName, items = total, candidates = found })
	phase = "search"
	SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_browse_done", catName, total, found))
end

-- Whether the client holds every result of this item search. nil (the client cannot tell) counts as incomplete. An
-- incomplete answer is read as far as it goes: the rows whose lot it offers are kept, the others are removed; an incomplete
-- empty answer confirms nothing, so it removes every row of the item (see ProcessSearchResults).
local function IsSearchAnswerComplete(it, isComm)
	local api = Agio.AH and Agio.AH.Api
	if not api then
		return false
	end
	if isComm == true then
		local itemID = it.id or (Agio.ItemKey and Agio.ItemKey.ToID(it.itemKey)) or nil
		return type(api.HasFullCommoditySearchResults) == "function"
			and itemID ~= nil
			and api.HasFullCommoditySearchResults(itemID) == true
	end
	return type(api.HasFullItemSearchResults) == "function"
		and it.itemKey ~= nil
		and api.HasFullItemSearchResults(it.itemKey) == true
end

-- The identity of one offer's lot inside its item: the auction id when the client gives it, the search index when it hides
-- the id (commodities), and the answer position only as a last resort. A row's key is its item key plus this part.
---@param o table an offer of the answer
---@param i integer the offer's position in the answer
---@return string
local function LotIdPart(o, i)
	if o.auctionID ~= nil then
		return "a:" .. tostring(o.auctionID)
	end
	if o.searchIndex ~= nil then
		return "s:" .. tostring(o.searchIndex)
	end
	return "i:" .. tostring(i)
end

-- Whether row `a` beats row `b` for the MAX_RESULTS cap. Profit is the copper net profit already computed for the row
-- (`estProfit`, from `Agio.Money.NetAfterCut`). Tie order: higher profit, active over stale, lower unit price, then
-- smaller row key.
---@param a table
---@param b table
---@return boolean
local function RowBeats(a, b)
	local pa, pb = tonumber(a.estProfit) or 0, tonumber(b.estProfit) or 0
	if pa ~= pb then
		return pa > pb
	end
	local sa, sb = a.stale == true, b.stale == true
	if sa ~= sb then
		return not sa
	end
	local ua, ub = tonumber(a.unitPrice) or 0, tonumber(b.unitPrice) or 0
	if ua ~= ub then
		return ua < ub
	end
	return tostring(a.key or "") < tostring(b.key or "")
end

local function IsRowProtected(row)
	if buyingAny > 0 then
		return true
	end
	local key = row and row.key
	return key ~= nil and buyingKeys[key] ~= nil
end

-- Inserts `entry` while keeping `#results <= MAX_RESULTS` with a single linear scan only when the list is full (no sort,
-- no table.remove shift). A row protected by an in-flight purchase is never evicted.
---@param entry table
---@return boolean
local function InsertCapped(entry)
	if #results < MAX_RESULTS then
		results[#results + 1] = entry
		return true
	end
	local worstIdx, worstRow = nil, nil
	for j = 1, #results do
		local row = results[j]
		if not IsRowProtected(row) then
			if worstRow == nil or RowBeats(worstRow, row) then
				worstIdx = j
				worstRow = row
			end
		end
	end
	if worstIdx == nil or not worstRow or not RowBeats(entry, worstRow) then
		return false
	end
	results[worstIdx] = entry
	Agio.Log("debug", "ah.sniper", "rows.capped", "Sniper row dropped by MAX_RESULTS cap", {
		droppedItemID = worstRow.itemID,
		droppedProfit = tonumber(worstRow.estProfit) or 0,
		keptItemID = entry.itemID,
		keptProfit = tonumber(entry.estProfit) or 0,
	})
	return true
end

local function ProcessSearchResults()
	local cand = currentCandidate
	if not cand then
		return
	end
	local it = cand.item
	local offers, isComm = Agio.AH.Query.GetSearchOffers(it.itemKey, it.isCommodity)
	local complete = IsSearchAnswerComplete(it, isComm)
	-- The price is stored by the query's central recorder, from the event. An empty answer is an absence only when the client
	-- holds all of it.
	if #offers == 0 and complete then
		Agio.AH.Query.RecordSearchAbsent(it.itemKey)
	end
	local th = Thresholds()
	local maxFactor = th.maxPct / 100
	local market = cand.typical
	local keyStr = it.key
	local catName = cand.category or (currentCat and currentCat.name or "Global")

	-- The offer limit counts, for every kind of item, the offers of other players that are under the max % of market or
	-- within CROWD_BAND_PCT points of the best offer, the lots over the max % included: an item whose cheapest lot is
	-- surrounded by lots just above it is normal supply, even when those lots never become rows. Own offers and offers
	-- without a price never count. Each counted offer adds its weight (CrowdWeight). Every row of the item takes this count.
	local itemMaxStack = it.maxStack or (Agio.ItemInfo and Agio.ItemInfo.Resolve(it.id)) or nil
	local crowdLots = 0
	if market > 0 then
		local bestPct = nil
		for i = 1, #offers do
			local o = offers[i]
			local unit = tonumber(o.unitPrice) or tonumber(o.price) or 0
			if unit > 0 and not o.isMine then
				local pct = (unit / market) * 100
				if bestPct == nil or pct < bestPct then
					bestPct = pct
				end
			end
		end
		if bestPct ~= nil then
			local band = bestPct + CROWD_BAND_PCT
			for i = 1, #offers do
				local o = offers[i]
				local unit = tonumber(o.unitPrice) or tonumber(o.price) or 0
				local counted = unit <= market * maxFactor or (unit / market) * 100 <= band
				if unit > 0 and not o.isMine and counted then
					crowdLots = crowdLots + CrowdWeight(isComm == true, itemMaxStack, o.qty, o.ownerCount)
				end
			end
		end
	end

	-- The resale rule of a non-stackable item (docs/spec/03, "Resale price of a non-stackable item"): the resale price R
	-- replaces the market in the margin and in the profit, and a normal-supply item keeps no rows. Any other item keeps
	-- R = market and the max % only.
	local nonStackable = IsNonStackable(isComm, itemMaxStack)
	local resale = market
	local normalSupply = false
	if nonStackable and market > 0 then
		local rule = ResaleRule(offers, market)
		resale = rule.resale
		normalSupply = rule.normalSupply
		Agio.Log("debug", "ah.sniper", "resale.decision", "Sniper resale rule decided", {
			itemID = it.id,
			market = market,
			resale = resale,
			wallUnits = rule.wallUnits or 0,
			cheapUnits = rule.cheapUnits,
			normalSupply = normalSupply,
			reason = rule.reason,
		})
	end

	-- One entry per lot the answer offers. A lot keeps the same key across answers (its auction id), so the next answer
	-- updates that row instead of removing it and adding a new one.
	local fresh, order = {}, {}
	for i = 1, #offers do
		local o = offers[i]
		-- A commodity row carries its unit price in `price`; an item auction carries the whole-stack buyout in
		-- `price` and the per-unit price in `unitPrice`.
		local unit = tonumber(o.unitPrice) or tonumber(o.price) or 0
		local qty = math.max(1, math.floor(tonumber(o.qty) or 1))
		local listable = unit <= market * maxFactor
			and (not nonStackable or WithinResaleMargin(unit, market, resale, th.maxPct))
		if unit > 0 and not o.isMine and listable and not normalSupply then
			local buyout = (isComm == true) and (unit * qty) or (tonumber(o.price) or unit * qty)
			local netSale = Agio.Money.NetAfterCut(resale * qty)
			local estProfit = netSale - buyout
			-- The sellers the client names for this lot (0 when it gives none): a count, never a name.
			local sellers = math.floor(tonumber(o.ownerCount) or 0)
			if LeavesProfit(netSale, buyout) then
				local dKey = keyStr .. ":" .. LotIdPart(o, i)
				if not fresh[dKey] then
					order[#order + 1] = dKey
				end
				fresh[dKey] = {
					key = dKey,
					itemKeyStr = keyStr,
					itemKey = it.itemKey,
					itemID = it.id,
					id = it.id,
					isCommodity = isComm == true,
					auctionID = o.auctionID,
					offerId = o.id,
					searchIndex = o.searchIndex,
					name = it.name,
					quality = it.quality,
					icon = it.icon,
					count = qty,
					unitPrice = unit,
					buyout = buyout,
					typical = market,
					pctMarket = (unit / market) * 100,
					estProfit = estProfit,
					-- The resale price the profit and the margin use (the market for every item but a non-stackable one).
					resale = resale,
					-- A market lot (a commodity) has no seller name: owner stays empty and isMarket carries the fact.
					-- An unknown name is nil in the offer, so owner is empty too: the row then shows the seller count only.
					owner = (o.isMarket ~= true and o.seller) or "",
					ownerCount = sellers > 0 and sellers or nil,
					isMarket = o.isMarket == true,
					category = catName,
					maxStack = itemMaxStack,
					crowdLots = crowdLots,
					stale = false,
				}
			end
		end
	end

	-- The rows the item already had: a row whose lot this answer does not offer is removed, complete or not (an incomplete
	-- empty answer confirms nothing, so it removes them all). The rows it offers are updated in place, and each takes the
	-- offer count of this answer, also a lower one. The lots still to add are the ones left in `fresh`.
	local reason = (#offers == 0 and not complete) and "no_answer" or "not_offered"
	RetireRows(function(entry)
		return entry.itemKeyStr == keyStr and not fresh[entry.key]
	end, reason)
	for i = 1, #results do
		local entry = results[i]
		if entry.itemKeyStr == keyStr then
			local updated = fresh[entry.key]
			if updated then
				CopyResultFields(entry, updated)
				fresh[entry.key] = nil
			end
		end
	end

	-- A lot seen for the first time is added; no shown row is overwritten by it. At MAX_RESULTS (200) the hard cap keeps
	-- the most profitable rows and never evicts a row whose purchase is in flight.
	for i = 1, #order do
		local entry = fresh[order[i]]
		if entry then
			InsertCapped(entry)
		end
	end
	FinishCandidate()
	SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_reviewed", candidateIdx, #candidates, #results))
end

-- A browse query of the scan went out: its number is kept until it has its answer or the scan gives it up.
local function NoteQuestion()
	openQuestions[#openQuestions + 1] = Agio.AH.Query.BrowseLedger().sent
end

-- The scan gave up its browse queries (no answer in time, a pause, a stop, a new scan): none of them stays open.
local function GiveUpQuestions()
	for i = 1, #openQuestions do
		Agio.AH.Query.CloseBrowse(openQuestions[i])
	end
	openQuestions = {}
end

local function Watchdog(myToken, what)
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(WATCHDOG_SEC, function()
			if queryToken ~= myToken then
				return
			end
			if state == STATE_QUERYING then
				local catName = (currentCat and currentCat.name) or "Global"
				Agio.Log("warn", "ah.sniper", "browse.watchdog", "Sniper browse timed out", { category = currentCat and currentCat.name })
				queryToken = queryToken + 1
				GiveUpQuestions()
				retryAt = 0
				keyBatchPending = false
				-- No answer in time confirms nothing: the rows of the timed-out category go until a live browse confirms them.
				RetireRows(function(row)
					return row.category == catName
				end, "no_answer")
				NextCategory()
				SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_no_answer_category"))
			elseif state == STATE_SEARCHING then
				Agio.Log("warn", "ah.sniper", "search.watchdog", "Sniper item search timed out", { what = what })
				queryToken = queryToken + 1
				retryAt = 0
				-- No answer in time confirms nothing: the item's rows go (a refused send never gets here, it keeps them).
				RetireItemRows(currentCandidate and currentCandidate.item.key, "no_answer")
				FinishCandidate()
				SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_no_answer_item"))
			end
		end)
	end
end

-- The next page of the running category, through the gate. Sent once it returns true; refused, it returns false and the
-- reason. The watchdog starts only with the request that really went out.
local function SendMorePage(myToken)
	local ok, reason = Agio.AH.Gate.CanSend("sniper")
	if not ok then
		return false, reason
	end
	Agio.AH.Api.RequestMoreBrowseResults()
	Watchdog(myToken, "more")
	return true
end

-- Ends the wait of the page that the gate holds for the Sniper (a Pause or a Stop): the page is never sent.
local function CancelParkedPage()
	Agio.AH.Gate.CancelUser(Agio.Enums.PurchaseRefusal.CANCELLED, function(kind)
		return kind == "sniper"
	end)
end

-- A page refused by the gate (a purchase in flight holds the throttle, the client is throttled, a player request waits)
-- is parked in the gate as an automatic request: the gate sends it once the hold ends, exactly once, and the Sniper
-- neither resends it nor subscribes to the client's readiness. If the gate drops it instead (a newer player request
-- took its slot, or it timed out), the category ends with the results it has.
local function RequestMorePage(myToken)
	local ok, reason = SendMorePage(myToken)
	if ok then
		return
	end
	Agio.AH.Gate.ParkUser("sniper", reason, function()
		return SendMorePage(myToken)
	end, {
		automatic = true,
		onDrop = function(dropReason)
			-- A Pause or a Stop has moved on already (its token is gone): nothing is left to finish.
			if queryToken ~= myToken then
				return
			end
			queryToken = queryToken + 1
			Agio.Log("warn", "ah.sniper", "browse.page_dropped", "Sniper next page not fetched: the category ends with the results it has", {
				category = currentCat and currentCat.name or "Global", reason = dropReason, pages = moreBrowseRequests,
			})
			FinishBrowse()
		end,
	})
end

local function BuildKeyBatches(itemIds)
	local batches = {}
	if type(itemIds) ~= "table" then
		return batches
	end
	local limit = math.min(50, (Agio.AH and Agio.AH.Query and Agio.AH.Query.REFRESH_KEYS_PER_REQUEST) or 50)
	local makeKey = Agio.AH and Agio.AH.Api and Agio.AH.Api.MakeItemKey
	local seen = {}
	local current = {}
	for i = 1, #itemIds do
		local id = math.floor(tonumber(itemIds[i]) or 0)
		if id > 0 and not seen[id] then
			seen[id] = true
			local key = makeKey and makeKey(id, 0, 0) or { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
			current[#current + 1] = key
			if #current >= limit then
				batches[#batches + 1] = current
				current = {}
			end
		end
	end
	if #current > 0 then
		batches[#batches + 1] = current
	end
	return batches
end

local function AccumulateBrowseItems(fresh)
	local items, seen = batchBrowseItems, batchBrowseSeen
	if not items or not seen then
		items, seen = {}, {}
		batchBrowseItems, batchBrowseSeen = items, seen
	end
	for i = 1, #fresh do
		local it = fresh[i]
		local k = it and (it.key or (it.id and ("i:" .. tostring(it.id)))) or nil
		if k then
			local existingIdx = seen[k]
			if not existingIdx then
				seen[k] = #items + 1
				items[#items + 1] = it
			else
				local prev = items[existingIdx]
				local newMin = tonumber(it.minPrice) or 0
				local oldMin = tonumber(prev.minPrice) or 0
				if newMin > 0 and (oldMin <= 0 or newMin < oldMin) then
					items[existingIdx] = it
				end
			end
		end
	end
end

local function OnBrowseResults(eventName)
	-- An answer of the page reading is never one of the scan, and closes none of its questions (#231).
	if Agio.AH.Query.IsPageScanAnswer() then
		return
	end
	-- Also when the scan went on already (it took an answer of somebody else): this can be the answer of its query.
	if eventName ~= "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and #openQuestions > 0 then
		Agio.AH.Query.CloseAnsweredBrowse(openQuestions)
	end
	if state ~= STATE_QUERYING then
		return
	end
	-- Additional pages arrive as `..._ADDED`. They finish a normal browse, but a BiS item-keys batch is answered by
	-- its own UPDATED event: an ADDED page of keys must not move the batch cursor twice.
	if eventName == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
		and currentCat and currentCat.kind == "item_keys" then
		return
	end
	-- A processing error must not wedge the state with its watchdog token already spent: fall back to the next category.
	local ok = Agio.SafeCall("ah.sniper", "browse.process", function()
		if currentCat and currentCat.kind == "item_keys" then
			queryToken = queryToken + 1
			keyBatchPending = false
			AccumulateBrowseItems(Agio.AH.Query.GetBrowseItems() or {})
			if keyBatches and keyBatchIdx < #keyBatches then
				local catName = currentCat.name or "Global"
				SetState(STATE_WAIT_READY, string.format("%s (%d/%d)...", catName, keyBatchIdx, #keyBatches))
				return
			end
			FinishBrowse()
			return
		end
		local full = Agio.AH.Api.HasFullBrowseResults()
		if not full and moreBrowseRequests < MAX_MORE_BROWSE_REQUESTS and Agio.AH.Api.Has("RequestMoreBrowseResults") then
			moreBrowseRequests = moreBrowseRequests + 1
			queryToken = queryToken + 1
			local myToken = queryToken
			SetState(STATE_QUERYING, Agio.Strings.T("ah_sniper", "status_loading_more"))
			RequestMorePage(myToken)
			return
		end
		queryToken = queryToken + 1
		FinishBrowse()
	end)
	if not ok and state == STATE_QUERYING then
		queryToken = queryToken + 1
		retryAt = 0
		keyBatchPending = false
		NextCategory()
		SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_no_answer_category"))
	end
end

-- True when an answer is the one the Sniper waits for: its item key (or its item id, for a commodity answer) names the
-- candidate's item. An answer of another item (a late answer of the Buy tab's price refresh, for one) is not the
-- Sniper's and changes nothing. An answer without its argument is taken as before.
local function IsRequestedAnswer(answer)
	if not currentCandidate then
		return true
	end
	local want = currentCandidate.item.itemKey
	if type(answer) == "table" then
		return Agio.AH.Query.SameItemKey(want, answer)
	end
	if type(answer) == "number" then
		return Agio.ItemKey.ToID(want) == answer
	end
	return true
end

-- Whether an answer names the item of a row: an item key table (Query.SameItemKey) or a commodity's item id (ItemKey.ToID), as
-- IsRequestedAnswer tests it.
---@param answer any
---@param row table
---@return boolean
local function AnswerNamesRow(answer, row)
	if type(answer) == "table" then
		return Agio.AH.Query.SameItemKey(row.itemKey, answer)
	end
	if type(answer) == "number" then
		return Agio.ItemKey.ToID(row.itemKey) == answer
	end
	return false
end

-- An answer of another view (the Buy tab's Ver, for one) that names an item with rows: when it is complete, the rows of that
-- item whose lot it does not hold are removed. It never adds a row and never reprices one. A commodity lot is held by an offer
-- of another player at its price or below (a commodity's identity may be only its search index); a non-commodity lot is held
-- by its auction id, through the same identity as the row key (LotIdPart). Nothing is read from the client unless a row
-- names the item of the answer. Returns the rows removed.
---@param answer any the answer's argument: an item key table, or the item id of a commodity answer
---@return integer
local function RetireRowsOfOtherView(answer)
	if answer == nil then
		return 0
	end
	local samples, seen = {}, {}
	for i = 1, #results do
		local row = results[i]
		local key = row.itemKeyStr
		if key and not seen[key] and AnswerNamesRow(answer, row) then
			seen[key] = true
			samples[#samples + 1] = row
		end
	end
	local removed = 0
	for s = 1, #samples do
		local sample = samples[s]
		local keyStr = sample.itemKeyStr
		local offers, isComm = Agio.AH.Query.GetSearchOffers(sample.itemKey, sample.isCommodity)
		if IsSearchAnswerComplete({ id = sample.itemID, itemKey = sample.itemKey }, isComm) then
			local held
			if isComm == true then
				local prices = {}
				for i = 1, #offers do
					local o = offers[i]
					local unit = tonumber(o.unitPrice) or tonumber(o.price) or 0
					if unit > 0 and not o.isMine then
						prices[unit] = true
					end
				end
				held = function(row)
					return prices[row.unitPrice or 0] == true
				end
			else
				local lots = {}
				for i = 1, #offers do
					lots[keyStr .. ":" .. LotIdPart(offers[i], i)] = true
				end
				held = function(row)
					return lots[row.key] == true
				end
			end
			removed = removed + RetireRows(function(row)
				return row.itemKeyStr == keyStr and not held(row)
			end, "other_view")
		end
	end
	return removed
end

local function OnSearchResults(_, answer)
	if state == STATE_SEARCHING and IsRequestedAnswer(answer) then
		-- The answer must belong to the search the Sniper sent. When the Buy tab searches the same item, only the module
		-- that sent the latest search reads it (AuctionQueryService.SearchOwner normalizes table and number payloads).
		local want = currentCandidate and currentCandidate.item.itemKey
		local ownerFn = Agio.AH.Query and Agio.AH.Query.SearchOwner
		local owner = "sniper"
		if type(ownerFn) == "function" and want then
			owner = ownerFn(want)
		end
		if owner == "sniper" then
			queryToken = queryToken + 1
			local waited = currentCandidate
			-- A processing error must not wedge the state with its watchdog token already spent: fall back to the next item.
			local ok = Agio.SafeCall("ah.sniper", "search.process", ProcessSearchResults)
			if not ok then
				-- An answer that could not be read confirms nothing: the item's rows go.
				RetireItemRows(waited and waited.item.key, "no_answer")
				FinishCandidate()
				retryAt = 0
				SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_no_answer_item"))
			end
			return
		end
		Agio.Log("debug", "ah.sniper", "search.answer.owner", "Search answer of another module ignored while the Sniper waits", {
			owner = owner,
			answerItemID = type(answer) == "table" and answer.itemID or answer,
		})
		-- Any complete answer, or incomplete answer that holds offers, for the item the Sniper waits for ends the wait,
		-- whoever asked for it, so its watchdog never removes rows that this answer confirmed. The other view's answer still
		-- never adds or reprices a row.
		local waited = currentCandidate
		if waited then
			local offers, isComm = Agio.AH.Query.GetSearchOffers(waited.item.itemKey, waited.item.isCommodity)
			if IsSearchAnswerComplete(waited.item, isComm) or (offers and #offers > 0) then
				queryToken = queryToken + 1
				RetireRowsOfOtherView(answer)
				FinishCandidate()
				retryAt = 0
				SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_reviewed", candidateIdx, #candidates, #results))
				return
			end
		end
	elseif state == STATE_SEARCHING then
		Agio.Log("debug", "ah.sniper", "search.answer.other", "Search answer of another item ignored while the Sniper waits", {
			answerItemID = type(answer) == "table" and answer.itemID or answer,
		})
	end
	-- Any other answer: a complete one removes the rows of its item that it does not hold.
	if RetireRowsOfOtherView(answer) > 0 then
		EmitUpdate()
	end
end

-- A refused step never stops the scan: it waits a moment and sends the same request again. The gate is the only owner
-- of the auction channel, so the retry goes out as soon as the purchase or the client's throttle lets it.
local function WaitTurn()
	retryAt = Now() + RETRY_PAUSE_SEC
	SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_waiting_turn"))
end

-- A scan setting changed (category, subcategory, class, threshold): start a new scan from the first queued category
-- with the new selection. Captured results stay; the next browse updates or retires them.
local function RestartRun()
	if state == STATE_IDLE then
		return
	end
	queryToken = queryToken + 1
	GiveUpQuestions()
	CancelParkedPage()
	catCursor = 1
	currentCat = catQueue[1]
	phase = "browse"
	candidates = {}
	candidateIdx = 0
	currentCandidate = nil
	deferredCandidate = nil
	moreBrowseRequests = 0
	cycleWaitUntil = 0
	retryAt = 0
	tickElapsed = POLL_INTERVAL_SEC
	ResetKeyBatchState()
	if state ~= STATE_PAUSED then
		SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_new_scan"))
	end
end

-- The Sniper's preferences are written by the Sniper window (and by Reset every setting): a change restarts the scan with
-- them at once, and the listeners (the window) are told.
local SNIPER_PREFERENCES = {
	sniperMaxPct = true, sniperMaxCrowdLots = true,
	sniperCategories = true, sniperBisClasses = true, sniperSubCategories = true,
}
if Agio.Events and Agio.Events.On then
	Agio.Events.On("CONFIG_CHANGED", function(key)
		if SNIPER_PREFERENCES[key] then
			-- The queue follows the selection: it is rebuilt before the scan restarts from its first category. The rows of a
			-- category that left the selection go at once, also while the scan is idle or paused.
			RebuildQueue()
			RestartRun()
			EmitUpdate()
		end
	end)
end

local function Step()
	if state ~= STATE_WAIT_READY then
		return
	end
	-- The Auction House was closed: the scan keeps its place and goes on by itself once it opens again.
	if suspended then
		if not Agio.AH.Gate.IsAHOpen() then
			return
		end
		suspended = false
		retryAt = 0
		SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_resuming"))
	end
	if not Agio.AH.Api.IsAvailable() then
		return
	end
	-- A purchase in flight holds the throttle (its quote included): the scan waits, as it does for a busy flag.
	if Agio.AH.Gate.IsBusy() or Agio.AH.Gate.IsPurchaseHeld() then
		return
	end
	if not Agio.AH.Gate.IsReadyToSend() then
		return
	end
	if Now() < retryAt or Now() < cycleWaitUntil then
		return
	end

	-- A purchase refused with a game error queues its item ahead of everything else: search it live before any browse or
	-- other candidate so a sold lot stays gone and a lot still for sale comes back.
	if #recheckQueue > 0 then
		local cand = table.remove(recheckQueue, 1)
		if currentCandidate and not currentCandidate.isRecheck then
			deferredCandidate = currentCandidate
		end
		currentCandidate = cand
		queryToken = queryToken + 1
		local myToken = queryToken
		SetState(STATE_SEARCHING, Agio.Strings.T("ah_sniper", "status_reviewing_item", cand.item.name or "?", 1, 1))
		local sent, reason = Agio.AH.Query.SearchItem(cand.item.itemKey, "sniper")
		if not sent then
			table.insert(recheckQueue, 1, cand)
			FinishCandidate()
			Agio.Log("warn", "ah.sniper", "search.refused", "Sniper item search refused: the scan waits and sends it again", {
				reason = reason, item = cand.item.name,
			})
			WaitTurn()
			return
		end
		retryAt = 0
		Watchdog(myToken, cand.item.name)
		return
	end

	if not currentCat then
		RebuildQueue()
		currentCat = catQueue[catCursor]
	end
	-- The queue always holds at least one category (the "Global" one when nothing is selected).
	if not currentCat then
		return
	end

	if phase == "browse" then
		local catName = currentCat.name or "Global"
		if currentCat.kind == "item_keys" then
			if keyBatches == nil then
				-- Resolved here, not when the queue is built: a class changed in the middle of a run applies to the
				-- next BiS cycle without cancelling the batches already in flight or touching captured results.
				keyBatches = BuildKeyBatches(CategoryItemIds(currentCat))
				keyBatchIdx = 0
				keyBatchPending = false
				batchBrowseItems = {}
				batchBrowseSeen = {}
				MarkCategoryStale(catName)
			end
			local batches = keyBatches or {}
			-- A retry or a resume sends the batch that was already counted; only a new batch moves the cursor.
			if not keyBatchPending then
				keyBatchIdx = keyBatchIdx + 1
			end
			local batch = batches[keyBatchIdx]
			if not batch then
				FinishBrowse()
				return
			end
			keyBatchPending = true
			queryToken = queryToken + 1
			local myToken = queryToken
			SetState(STATE_QUERYING, string.format("%s (%d/%d)...", catName, keyBatchIdx, #batches))
			local ok, reason = Agio.AH.Query.SearchItemKeys(batch)
			if not ok then
				Agio.Log("warn", "ah.sniper", "browse.keys.refused", "Sniper item-keys search refused: the scan waits and sends it again", {
					category = catName, batch = keyBatchIdx, totalBatches = #batches, reason = reason,
				})
				WaitTurn()
				return
			end
			NoteQuestion()
			retryAt = 0
			Watchdog(myToken, catName)
			return
		end
		MarkCategoryStale(catName)
		queryToken = queryToken + 1
		local myToken = queryToken
		SetState(STATE_QUERYING, Agio.Strings.T("ah_sniper", "status_scanning_category", catName))
		local ok, reason = Agio.AH.Query.Browse("", currentCat.filters, currentCat.implicitFilter, "sniper")
		if not ok then
			Agio.Log("warn", "ah.sniper", "browse.refused", "Sniper browse refused: the scan waits and sends it again", {
				category = catName, reason = reason,
			})
			WaitTurn()
			return
		end
		NoteQuestion()
		moreBrowseRequests = 0
		retryAt = 0
		Watchdog(myToken, catName)
		return
	end

	-- phase == "search": read the offers of the next candidate under the threshold. A candidate whose search was
	-- refused or interrupted is the same one the retry or the resume sends again (its cursor is not moved twice).
	local cand = currentCandidate
	if not cand then
		candidateIdx = candidateIdx + 1
		cand = candidates[candidateIdx]
	end
	if not cand then
		NextCategory()
		SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_ready_next", #results, currentCat and currentCat.name or "Global"))
		return
	end
	currentCandidate = cand
	queryToken = queryToken + 1
	local myToken = queryToken
	SetState(STATE_SEARCHING, Agio.Strings.T("ah_sniper", "status_reviewing_item", cand.item.name or "?", candidateIdx, #candidates))
	local sent, reason = Agio.AH.Query.SearchItem(cand.item.itemKey, "sniper")
	if not sent then
		-- The candidate stays current: the retry asks for the same item, never the next one.
		Agio.Log("warn", "ah.sniper", "search.refused", "Sniper item search refused: the scan waits and sends it again", {
			reason = reason, item = cand.item.name,
		})
		WaitTurn()
		return
	end
	retryAt = 0
	Watchdog(myToken, cand.item.name)
end

local function EnsureRuntimeHooks()
	if not eventsBound and Agio.Events and Agio.Events.RegisterWoWEvent then
		eventsBound = true
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowseResults)
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnBrowseResults)
		Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", OnSearchResults)
		Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", OnSearchResults)
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
			GiveUpQuestions()
			-- Every lot in the list was read from this house, so closing it empties the list, whatever the state of the scan.
			-- The scan keeps its place (its candidates are searched again when the house opens); a row comes back only when
			-- its lot is still for sale.
			RetireRows(function()
				return true
			end, "house_closed")
			recheckQueue = {}
			if currentCandidate and currentCandidate.isRecheck then
				FinishCandidate()
			end
			-- A paused scan stays paused: closing the house never turns it into a scan that resumes by itself.
			if state ~= STATE_IDLE and state ~= STATE_PAUSED and not suspended then
				-- The scan keeps its place: a step in flight is ignored and the next one waits for the house to open.
				queryToken = queryToken + 1
				suspended = true
				SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_ah_closed"))
			else
				EmitUpdate()
			end
		end)
	end
	if not tickFrame and type(_G.CreateFrame) == "function" then
		tickFrame = _G.CreateFrame("Frame")
		tickFrame:SetScript("OnUpdate", function(_, elapsed)
			if state ~= STATE_WAIT_READY then
				return
			end
			tickElapsed = tickElapsed + (elapsed or 0)
			if tickElapsed < POLL_INTERVAL_SEC then
				return
			end
			tickElapsed = 0
			Agio.SafeCall("ah.sniper", "step", Step)
		end)
	end
end

-- ============================================================================
-- Public API
-- ============================================================================

--- The scan's selection as the preferences hold it: categories (id -> true), bisClasses and subCategories (id -> false when left out).
--- Read only: the Sniper window changes it (Agio.Config.ChangeSniperSelection).
---@return { categories: table, bisClasses: table, subCategories: table }
function SniperEngine.GetSelection()
	return CurrentSelection()
end

--- The thresholds the scan uses now (maxPct, maxCrowdLots), from the configuration preferences. Read only.
---@return { maxPct: number, maxCrowdLots: number }
function SniperEngine.GetThresholds()
	return Thresholds()
end

--- The BiS classes published by the provider and whether each one is selected.
---@return table[] { { token, id, itemCount, enabled }, ... }
function SniperEngine.GetBisClasses()
	local cfg = CurrentSelection()
	local classes = BisClassList()
	local out = {}
	for i = 1, #classes do
		local cls = classes[i]
		out[i] = {
			token = cls.token,
			id = cls.id,
			itemCount = cls.itemCount,
			enabled = IsBisClassEnabled(cfg, cls.token),
		}
	end
	return out
end

-- Class tokens of the provider -> the i18n key (namespace "ah") of their visible name. Unknown tokens read as the token.
local BIS_CLASS_KEYS = {
	WARRIOR = "class_warrior", PALADIN = "class_paladin", HUNTER = "class_hunter", ROGUE = "class_rogue", PRIEST = "class_priest",
	SHAMAN = "class_shaman", MAGE = "class_mage", WARLOCK = "class_warlock", DRUID = "class_druid", DEATHKNIGHT = "class_deathknight",
}

--- The visible name of a BiS class token.
---@param token string|nil
---@return string
function SniperEngine.BisClassName(token)
	local key = token and BIS_CLASS_KEYS[token]
	if key then
		return Agio.Strings.T("ah", key)
	end
	return tostring(token or "")
end

--- Whether one BiS class is selected (a missing deny-map means every class is selected).
---@param token string
---@return boolean
function SniperEngine.IsBisClassEnabled(token)
	if type(token) ~= "string" or token == "" then
		return false
	end
	return IsBisClassEnabled(CurrentSelection(), token)
end

--- Whether one subcategory of a real category is selected (a missing deny-map means every subcategory is selected).
---@param subId string
---@return boolean
function SniperEngine.IsSubCategoryEnabled(subId)
	if type(subId) ~= "string" or subId == "" then
		return false
	end
	return IsSubCategoryEnabled(CurrentSelection(), subId)
end

--- The reference of an item in the open house (see ResolveMarketPrice), for the offline tests.
---@param key string
---@return integer
function SniperEngine.ResolveMarketPriceForTests(key)
	return ResolveMarketPrice(key)
end

--- Offline tests: the BiS item IDs resolved from the current class selection (nil/empty when no class is selected).
---@return integer[]
function SniperEngine.ResolveBisItemIdsForTests()
	return ResolveBisItemIds(CurrentSelection()) or {}
end

--- Offline tests: the filters one category scans with the current subcategory selection (nil when none is selected).
---@param catId string
---@return table|nil filters, table|nil implicitFilter
function SniperEngine.GetCategoryFiltersForTests(catId)
	local cat = FindCategory(catId)
	if not cat then
		return nil, nil
	end
	return CategoryFilters(CurrentSelection(), cat)
end

function SniperEngine.OnUpdate(fn)
	if type(fn) == "function" then
		listeners[#listeners + 1] = fn
	end
end

function SniperEngine.GetState()
	return state, CurrentStatus()
end

--- The scan's progress: the candidates reviewed so far and the length of the queue (the Sniper's bar and its "de N en la cola").
---@return number checked
---@return number queued
function SniperEngine.GetProgress()
	return candidateIdx, #candidates
end

function SniperEngine.IsActive()
	return state == STATE_WAIT_READY or state == STATE_QUERYING or state == STATE_SEARCHING
end

---@return boolean ok, string|nil reason
function SniperEngine.Start()
	if not Agio.AH.Api.IsAvailable() then
		SetState(STATE_IDLE, Agio.Strings.T("ah_sniper", "status_api_unavailable"))
		return false, Agio.Enums.PurchaseRefusal.UNAVAILABLE
	end
	if not Agio.AH.Gate.IsAHOpen() then
		SetState(STATE_IDLE, Agio.Strings.T("ah_sniper", "status_ah_closed"))
		return false, Agio.Enums.PurchaseRefusal.AH_CLOSED
	end
	EnsureUsualStore("sniper.start")
	EnsureRuntimeHooks()
	RebuildQueue()
	catCursor = 1
	currentCat = catQueue[1]
	phase = "browse"
	candidates = {}
	candidateIdx = 0
	currentCandidate = nil
	deferredCandidate = nil
	moreBrowseRequests = 0
	ResetKeyBatchState()
	cycleWaitUntil = 0
	retryAt = 0
	suspended = false
	tickElapsed = POLL_INTERVAL_SEC
	Agio.Log("info", "ah.sniper", "start", "Sniper started", { categories = #catQueue })
	SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_starting"))
	return true
end

function SniperEngine.Pause(reason)
	if state == STATE_IDLE then
		return
	end
	if state == STATE_SEARCHING and currentCandidate and currentCandidate.isRecheck then
		table.insert(recheckQueue, 1, currentCandidate)
		FinishCandidate()
	end
	queryToken = queryToken + 1
	GiveUpQuestions()
	CancelParkedPage()
	SetState(STATE_PAUSED, reason or Agio.Strings.T("ah_sniper", "status_paused"))
end

function SniperEngine.Resume()
	if state ~= STATE_PAUSED then
		return
	end
	EnsureRuntimeHooks()
	tickElapsed = POLL_INTERVAL_SEC
	-- The scan goes on from the last item: the phase, its category, the candidate cursor and the batch already counted
	-- are kept. A candidate whose search was interrupted is the same one the next step sends again.
	retryAt = 0
	suspended = false
	SetState(STATE_WAIT_READY, Agio.Strings.T("ah_sniper", "status_resuming"))
end

function SniperEngine.Stop(reason)
	queryToken = queryToken + 1
	GiveUpQuestions()
	CancelParkedPage()
	currentCat = nil
	currentCandidate = nil
	deferredCandidate = nil
	candidates = {}
	candidateIdx = 0
	phase = "browse"
	retryAt = 0
	suspended = false
	recheckQueue = {}
	ResetKeyBatchState()
	Agio.Log("info", "ah.sniper", "stop", "Sniper stopped", { reason = reason })
	SetState(STATE_IDLE, reason or Agio.Strings.T("ah", "sniper_status_idle"))
end

--- Offline tests: sets the sniper's candidates ({ item = { itemKey, ... } } each) as a browse would, without the Auction House.
function SniperEngine.SetCandidatesForTests(list)
	candidates = list or {}
end

--- Offline tests: sets the captured results exactly as ProcessSearchResults leaves them, without the Auction House.
---@param list table[]
function SniperEngine.SetResultsForTests(list)
	results = list or {}
	EmitUpdate()
end

--- Offline tests: forgets the run and the runtime hooks (event handlers and tick frame), so the next Start binds them again
--- to the test's own event and frame functions.
function SniperEngine.ResetForTests()
	queryToken = queryToken + 1
	GiveUpQuestions()
	state = STATE_IDLE
	statusMessage = nil
	eventsBound = false
	tickFrame = nil
	tickElapsed = 0
	catQueue = {}
	catCursor = 1
	currentCat = nil
	candidates = {}
	candidateIdx = 0
	currentCandidate = nil
	deferredCandidate = nil
	moreBrowseRequests = 0
	phase = "browse"
	cycleWaitUntil = 0
	retryAt = 0
	suspended = false
	recheckQueue = {}
	buyDepth = 0
	buyingAny = 0
	buyingKeys = {}
	ResetKeyBatchState()
end

--- Offline tests: the Sniper waits for the answer of `item`, as after the item search it sent for it (nothing is sent).
--- The answer events are bound as Start binds them.
---@param item table a candidate's item ({ itemKey, name, ... })
---@param typical number|nil the market reference of the candidate (the search result processing needs it)
function SniperEngine.WaitAnswerForTests(item, typical)
	EnsureRuntimeHooks()
	currentCandidate = { item = item, typical = typical or 0 }
	SetState(STATE_SEARCHING, "test")
end

--- Test hooks for the pure resale rule and allowed(M). The scan does not use them.
---@param offers table[]
---@param market number
---@return table
function SniperEngine.ResaleRuleForTests(offers, market)
	return ResaleRule(offers, market)
end

---@param market number
---@return number
function SniperEngine.AllowedPctForTests(market)
	return AllowedPct(market)
end

function SniperEngine.ClearResults()
	results = {}
	EmitUpdate()
end

--- The offer count of a group whose rows carry no count (rows made without one): the same rules, over the rows shown.
---@param group table
---@param maxPct number the Sniper's max % of market
---@return integer
local function CountShownCrowd(group, maxPct)
	local band = (group.bestPctMarket or 100) + CROWD_BAND_PCT
	local lots = 0
	for j = 1, #group.auctions do
		local r = group.auctions[j]
		local pct = r.pctMarket or 100
		if pct <= maxPct or pct <= band then
			lots = lots + CrowdWeight(r.isCommodity, r.maxStack, r.count, r.ownerCount)
		end
	end
	return lots
end

---@return table[]
function SniperEngine.GetGroups()
	local byId = {}
	local groups = {}
	for i = 1, #results do
		local a = results[i]
		local gk = a.itemKeyStr or tostring(a.itemID)
		local g = byId[gk]
		if not g then
			g = {
				itemID = a.itemID,
				id = a.itemID,
				key = a.itemKeyStr or ("i:" .. tostring(a.itemID)),
				itemKey = a.itemKey,
				isCommodity = a.isCommodity,
				name = a.name,
				quality = a.quality,
				icon = a.icon,
				typical = a.typical,
				bestUnitPrice = a.unitPrice,
				bestPctMarket = a.pctMarket,
				bestProfit = a.estProfit,
				crowdLots = a.crowdLots,
				totalUnits = 0,
				auctions = {},
			}
			byId[gk] = g
			groups[#groups + 1] = g
		end
		g.auctions[#g.auctions + 1] = a
		g.totalUnits = g.totalUnits + (a.count or 1)
		if a.unitPrice < g.bestUnitPrice then
			g.bestUnitPrice = a.unitPrice
		end
		if a.pctMarket < g.bestPctMarket then
			g.bestPctMarket = a.pctMarket
		end
		if a.estProfit > g.bestProfit then
			g.bestProfit = a.estProfit
		end
	end

	-- The offer limit: an item of any kind whose weighted count of competing offers is more than sniperMaxCrowdLots is normal
	-- supply, not a snipe: the whole group is left out. `crowdLots` was counted in ProcessSearchResults on every real offer,
	-- including the ones over the max % that never become rows; every row carries the count of the newest answer. 0 turns
	-- the filter off.
	local th = Thresholds()
	if th.maxCrowdLots > 0 then
		local kept = {}
		for i = 1, #groups do
			local g = groups[i]
			local crowded = g.crowdLots or CountShownCrowd(g, th.maxPct)
			local hide = crowded > th.maxCrowdLots
			if not hide then
				kept[#kept + 1] = g
			end
		end
		groups = kept
	end

	for i = 1, #groups do
		table.sort(groups[i].auctions, function(x, y)
			if x.unitPrice ~= y.unitPrice then
				return x.unitPrice < y.unitPrice
			end
			return (x.estProfit or 0) > (y.estProfit or 0)
		end)
	end

	table.sort(groups, function(a, b)
		if a.bestPctMarket ~= b.bestPctMarket then
			return a.bestPctMarket < b.bestPctMarket
		end
		return (a.bestProfit or 0) > (b.bestProfit or 0)
	end)

	return groups
end

--- Builds the offer table the shared AH buy flow (HandleBuy) expects for one sniper auction.
---@param auction table
---@return table
function SniperEngine.ToOffer(auction)
	return {
		id = auction.offerId or auction.auctionID or auction.key,
		auctionID = auction.auctionID,
		itemID = auction.itemID,
		itemKey = auction.itemKey,
		isCommodity = auction.isCommodity == true,
		seller = (auction.owner ~= "" and auction.owner) or nil,
		qty = auction.count or 1,
		price = auction.unitPrice,
		buyout = auction.buyout,
		hasBuyout = true,
		unitPrice = auction.unitPrice,
		searchIndex = auction.searchIndex,
		maxStack = auction.maxStack,
		isSniper = true,
	}
end

--- Whether the Buy button of one sniper auction may be enabled. A non-commodity auction is bought by its id.
--- A commodity purchase fills from the cheapest listing of the item, so only the cheapest lot of its group
--- can be bought as that lot.
---@param auction table|nil
---@param group table|nil
---@return boolean ok, string reason
function SniperEngine.CanBuyNow(auction, group)
	if type(auction) ~= "table" then
		return false, "no_auction"
	end
	if auction.isCommodity ~= true then
		return true, "ok"
	end
	local first = group and group.auctions and group.auctions[1]
	if first and first.key == auction.key then
		return true, "ok"
	end
	return false, "not_cheapest"
end

--- A captured row is one atomic lot: its buyout must still be unit price x count.
---@param auction table|nil
---@return boolean
function SniperEngine.CapturedLotIntact(auction)
	if type(auction) ~= "table" then
		return false
	end
	local unit = tonumber(auction.unitPrice)
	local count = math.max(1, math.floor(tonumber(auction.count) or 1))
	local buyout = tonumber(auction.buyout)
	if not unit or unit <= 0 then
		return false
	end
	if not buyout then
		return true
	end
	if auction.isCommodity ~= false then
		return math.abs(buyout - (unit * count)) < 1
	end
	-- A non-commodity lot is its whole-stack buyout; its unit price is rounded down from that buyout.
	return buyout > 0
end

--- Validates a sniper purchase at click time against the Sniper's own thresholds, never against
--- the Buy tab quantity, Max mode or row selection. The captured price is the ceiling: the shared
--- bridge already rejects a commodity whose live unit price is higher (COMMODITY_PRICE_UPDATED)
--- and a non-commodity auction whose buyout changed (PlaceBid by auctionID).
---@param auction table|nil
---@param cfg table|nil
---@return boolean ok, string reason
function SniperEngine.CheckBuy(auction, cfg)
	if type(auction) ~= "table" then
		return false, "no_auction"
	end
	local conf = cfg or Thresholds()
	if not SniperEngine.CapturedLotIntact(auction) then
		return false, "bad_lot"
	end
	local unit = tonumber(auction.unitPrice) or 0
	local count = math.max(1, math.floor(tonumber(auction.count) or 1))
	local market = tonumber(auction.typical) or 0
	if unit <= 0 then
		return false, "no_price"
	end
	if market <= 0 then
		-- No market reference: the threshold cannot be evaluated, never invent one.
		return false, "no_market"
	end
	local pct = (unit / market) * 100
	if pct > (tonumber(conf.maxPct) or 80) then
		return false, "over_threshold"
	end
	-- The same rule as the list (ProcessSearchResults): a non-stackable lot is judged against its resale price R, which
	-- the row carries; a row without R, or any other item, uses the market.
	local resale = tonumber(auction.resale) or market
	if IsNonStackable(auction.isCommodity, auction.maxStack) and not WithinResaleMargin(unit, market, resale, conf.maxPct or 80) then
		return false, "over_threshold"
	end
	local lot = tonumber(auction.buyout) or (unit * count)
	if not LeavesProfit(Agio.Money.NetAfterCut(resale * count), lot) then
		return false, "below_profit"
	end
	return true, "ok"
end

--- Called when the user starts a purchase attempt. The scan is not paused: the gate keeps the auction channel for the
--- purchase, and the next step waits its turn and goes on by itself when the purchase ends. When `auction` is given, only
--- that row is protected from the MAX_RESULTS cap until EndBuy; otherwise every existing row is protected.
---@param auction table|nil
function SniperEngine.BeginBuy(auction)
	buyDepth = buyDepth + 1
	local key = auction and auction.key or nil
	if key ~= nil then
		buyingKeys[key] = (buyingKeys[key] or 0) + 1
	else
		buyingAny = buyingAny + 1
	end
	Agio.Log("info", "ah.sniper", "buy.begin", "Sniper purchase started: the scan waits its turn", {
		openAttempts = buyDepth,
	})
end

local function QueueRecheck(item, typical, category)
	if not item or not item.key or type(item.itemKey) ~= "table" then
		return
	end
	for i = 1, #recheckQueue do
		if recheckQueue[i].item.key == item.key then
			return
		end
	end
	local market = ResolveMarket(item)
	if market <= 0 then
		market = tonumber(typical) or 0
	end
	recheckQueue[#recheckQueue + 1] = { item = item, typical = market, category = category, isRecheck = true }
	Agio.Log("info", "ah.sniper", "recheck.queued", "Sniper item queued for priority live recheck after game error", {
		itemID = item.id, category = category,
	})
end

--- Called when a purchase attempt ends for any reason (confirmed, refused, failed, cancelled, the Auction House closed,
--- or waiting for the client). The bought auction leaves the list when `ok`; a lot the house no longer offers (`reason` is
--- OFFER_GONE) leaves it too. A purchase refused with a game error (`reason` is GAME_ERROR) removes the item's unconfirmed
--- rows and queues a live recheck ahead of everything else so a lot still for sale comes back. Any other failure keeps the
--- row. The scan was never waiting for this call.
---@param auction table
---@param ok boolean
---@param reason string|nil the refusal of a failed attempt (PurchaseRefusal)
function SniperEngine.EndBuy(auction, ok, reason)
	if ok then
		RemoveAuction(auction)
		EmitUpdate()
	elseif auction and reason == Agio.Enums.PurchaseRefusal.OFFER_GONE then
		local removed = RetireRows(function(row)
			return row == auction or row.key == auction.key
		end, "offer_gone")
		if removed > 0 then
			EmitUpdate()
		end
	elseif auction and (reason == Agio.Enums.PurchaseRefusal.GAME_ERROR
		or reason == Agio.Enums.PurchaseRefusal.STALE_QUOTE
		or reason == Agio.Enums.PurchaseRefusal.ROW_UNCONFIRMED) then
		local keyStr = auction.itemKeyStr or (auction.itemID and ("i:" .. tostring(auction.itemID))) or nil
		local itemKey = auction.itemKey or (auction.itemID and { itemID = auction.itemID, itemLevel = 0, itemSuffix = 0 }) or nil
		local item = {
			key = keyStr, itemKey = itemKey, id = auction.itemID or auction.id,
			name = auction.name, quality = auction.quality, icon = auction.icon,
			isCommodity = auction.isCommodity, maxStack = auction.maxStack,
		}
		if keyStr then
			local retireReason = reason or Agio.Enums.PurchaseRefusal.GAME_ERROR
			RetireItemRows(keyStr, retireReason)
			QueueRecheck(item, tonumber(auction.typical) or 0, auction.category)
			EmitUpdate()
		end
	end
	local key = auction and auction.key or nil
	if key ~= nil and buyingKeys[key] then
		if buyingKeys[key] <= 1 then
			buyingKeys[key] = nil
		else
			buyingKeys[key] = buyingKeys[key] - 1
		end
	elseif buyingAny > 0 then
		buyingAny = buyingAny - 1
	end
	if buyDepth > 0 then
		buyDepth = buyDepth - 1
	end
	Agio.Log("info", "ah.sniper", "buy.end", "Sniper purchase attempt ended", {
		purchased = ok == true, openAttempts = buyDepth,
	})
end

-- Agio Sync came or went: the queue is built again, a running scan starts its new queue, and the
-- Sniper view redraws its category list (OnUpdate).
Agio.Sync.OnFeatureChange("bis_leveling", function()
	-- The BiS category may be renamed with the list: its rows under the old name leave with it (RebuildQueue).
	RebuildQueue()
	RestartRun()
	EmitUpdate()
end)

return SniperEngine
