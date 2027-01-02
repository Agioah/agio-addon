-- Agio.AH.Query: reads of the Auction House normalized to the addon's own contracts: browse results (TWBrowseItem),
-- the offers of one item (TWOffer), the player's own auctions (TWOwnedAuction), and the category tree.
-- Every client call goes through Agio.AH.Api and every request passes Agio.AH.Gate.CanSend.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Api = Agio.AH.Api
local Gate = Agio.AH.Gate

---@class TWAHQuery
local Query = {}
Agio.AH.Query = Query

local LOG = "ah.query"

if Agio.Strings and Agio.Strings.Register then
	-- Shared by the query and the buy services: the name of an auction whose item the client gives no name for, and
	-- the number of an item whose name is unknown (%d is the item id).
	Agio.Strings.Register("auction_adapter", {
		default_auction_name = { es = "Subasta", en = "Auction" },
		item_number = { es = "Objeto #%d", en = "Item #%d" },
		-- The seller of an offer that is the player's own.
		seller_you = { es = "Tú", en = "You" },
	})
end

-- Item ids whose display data is still being resolved by the client (ITEM_KEY_ITEM_INFO_RECEIVED clears them).
local pendingItemInfo = {}
local itemInfoFlushScheduled = false
local itemResultShapeLogged = false

-- The module that sent the last search of each item, keyed by the canonical item string. A search answer names its item
-- as a table (ITEM_SEARCH_RESULTS_UPDATED) or as a number (COMMODITY_SEARCH_RESULTS_UPDATED): both normalize to the same
-- key through Api.KeyString, so the owner matches whichever event shape the client sends.
local searchOwnerByKey = {}

-- Item metadata owned by the core: maxStack (stackable vs not) is resolved once in Agio.ItemInfo, from the saved item catalog
-- first and the client's cache after it (ItemInfo.MaxStack), so an offer carries the stack size the catalog already knows.
---@param source any
---@return number|nil
local function MaxStackFor(source)
	local info = Agio.ItemInfo
	if info and type(info.MaxStack) == "function" then
		return info.MaxStack(source)
	end
	return nil
end

--- Forgets every item whose display data was pending (a stale buy queue was dropped).
function Query.ClearPendingItemInfo()
	pendingItemInfo = {}
end

-- ---------------------------------------------------------------------------
-- Categories
-- ---------------------------------------------------------------------------

---@param rawFilters table|nil
---@return table[]
function Query.ExtractCategoryFilters(rawFilters)
	if type(rawFilters) ~= "table" then
		return {}
	end
	local out = {}
	local seen = {}
	for i = 1, #rawFilters do
		local flt = rawFilters[i]
		if type(flt) == "table" and (flt.classID ~= nil or flt.inventoryType ~= nil) then
			local sig = tostring(flt.classID or "") .. ":" .. tostring(flt.subClassID or "") .. ":" .. tostring(flt.inventoryType or "")
			if not seen[sig] then
				seen[sig] = true
				out[#out + 1] = {
					classID = flt.classID,
					subClassID = flt.subClassID,
					inventoryType = flt.inventoryType,
				}
			end
		end
	end
	return out
end

local function CollectSubFilters(subCategories)
	if type(subCategories) ~= "table" then
		return {}
	end
	local combined = {}
	for i = 1, #subCategories do
		local sub = subCategories[i]
		if type(sub) == "table" then
			local flts = Query.ExtractCategoryFilters(sub.filters)
			for j = 1, #flts do
				combined[#combined + 1] = flts[j]
			end
			if #flts == 0 and type(sub.subCategories) == "table" then
				local nested = CollectSubFilters(sub.subCategories)
				for j = 1, #nested do
					combined[#combined + 1] = nested[j]
				end
			end
		end
	end
	return Query.ExtractCategoryFilters(combined)
end

--- Builds a clean category tree from WoW's _G.AuctionCategories (or a test table). Handles Blizzard's implicitFilter,
--- skips WoW Token categories, and aggregates subcategory filters when a root category has no direct filters.
---@param rawCategories table|nil
---@return table[]
function Query.BuildCategories(rawCategories)
	if type(rawCategories) ~= "table" then
		return {}
	end
	local out = {}
	for i = 1, #rawCategories do
		local cat = rawCategories[i]
		local isToken = type(cat) == "table" and type(cat.HasFlag) == "function" and cat:HasFlag("WOW_TOKEN_FLAG")
		if type(cat) == "table" and not isToken and type(cat.name) == "string" and cat.name ~= "" then
			local subs = {}
			if type(cat.subCategories) == "table" then
				for j = 1, #cat.subCategories do
					local sub = cat.subCategories[j]
					if type(sub) == "table" and type(sub.name) == "string" and sub.name ~= "" then
						local subFlts = Query.ExtractCategoryFilters(sub.filters)
						if #subFlts == 0 and type(sub.subCategories) == "table" then
							subFlts = CollectSubFilters(sub.subCategories)
						end
						subs[#subs + 1] = {
							id = tostring(i) .. ":" .. tostring(j),
							name = sub.name,
							filters = subFlts,
							implicitFilter = sub.implicitFilter or cat.implicitFilter,
						}
					end
				end
			end
			local rootFlts = Query.ExtractCategoryFilters(cat.filters)
			if #rootFlts == 0 and #subs > 0 then
				rootFlts = CollectSubFilters(cat.subCategories)
			end
			out[#out + 1] = {
				id = tostring(i),
				name = cat.name,
				filters = rootFlts,
				implicitFilter = cat.implicitFilter,
				subCategories = subs,
			}
		end
	end
	return out
end

---@return table[]
function Query.GetCategories()
	return Query.BuildCategories(_G.AuctionCategories)
end

-- ---------------------------------------------------------------------------
-- Requests (browse, one item)
-- ---------------------------------------------------------------------------

-- The ledger of the browse queries (Query.Browse and Query.SearchItemKeys): how many were sent, how many browse answers
-- arrived (AUCTION_HOUSE_BROWSE_RESULTS_UPDATED), and whether every query sent before the last one was answered when that
-- one went out. An answer arrives for the last query sent only when nothing was sent after it (see PriceRefresh and OfferCheck,
-- which take a mark of the ledger right after their send). The answer counter is fed by the listener registered below, which
-- loads before the views register theirs. The client may never answer a query: one with no answer after BROWSE_LOST_SEC, or when
-- the Auction House closes, is counted as answered, so a lost answer does not spoil the ledger for the rest of the session.
local BROWSE_LOST_SEC = 15
local browseSent = 0
local browseAnswered = 0
local lastBrowseClean = false
local lastBrowseAt = nil
local lastBrowseGap = nil -- the seconds between the last query sent and the one before it
-- The numbers of the queries that may still be answered, oldest first (Query.OpenBrowses). The game does not say which question an
-- answer belongs to, so with two open an answer closes none here: its owner closes its own once it has its answer or gives up
-- (CloseBrowse, CloseAnsweredBrowse). One that nobody closes leaves after BROWSE_LOST_SEC.
local openBrowses = {}
local openBrowseAt = {} -- when each of them was sent, by number
local otherBrowses = 0 -- the browse queries of other addons seen so far
-- Every browse query, of Agio or of another addon, with no answer yet, and when the last one went out. Only answers and time lower
-- it: a module that gives its question up does not, because the answer can still come (Query.IsBrowseSettled).
local awaited = 0
local lastAskedAt = nil
-- The searches by item keys of the last BROWSE_LOST_SEC, open or not, oldest first: { number, at, keys }. They tell whose items an
-- answer holds.
local keySearches = {}
-- The questions that were open when the last answer came: what its listeners close while they handle it does not change it.
local openAtAnswer = {}
-- What the last browse answer held, and whether the one before held the same: the client may send the event of an answer twice.
-- false: unknown (more results of the same query, or an answer too long to compare).
local lastBrowseContent = false ---@type string|false
local lastBrowseRepeated = false
local lastBrowseMore = false -- the last event brought more results of an answer (AUCTION_HOUSE_BROWSE_RESULTS_ADDED)
local COMPARED_ENTRIES = 200

--- The queries whose time is over get no answer any more.
local function DropOldBrowses(now)
	while openBrowses[1] and now - openBrowseAt[openBrowses[1]] >= BROWSE_LOST_SEC do
		openBrowseAt[table.remove(openBrowses, 1)] = nil
	end
	while keySearches[1] and now - keySearches[1].at >= BROWSE_LOST_SEC do
		table.remove(keySearches, 1)
	end
end

--- True when a search by item keys asked for every item of the answer.
local function AskedForAll(search, raw)
	local asked = {}
	for i = 1, #search.keys do
		asked[search.keys[i].itemID or 0] = true
	end
	for i = 1, #raw do
		local key = raw[i].itemKey
		if not asked[type(key) == "table" and key.itemID or -1] then
			return false
		end
	end
	return true
end

--- True when the answer in the client can be the one of that query. A search by item keys names only the items it asked for, and
--- an answer whose items a search by keys asked for is not the one of a search by text or category. An empty answer can be anyone's.
local function CanAnswer(number)
	local raw = Api.GetBrowseResults() or {}
	if #raw == 0 then
		return true
	end
	local others = false
	for i = 1, #keySearches do
		local search = keySearches[i]
		if search.number == number then
			return AskedForAll(search, raw)
		end
		others = others or AskedForAll(search, raw)
	end
	return not others
end

--- Keeps which questions could have sent the answer that comes now.
local function NoteOpenAtAnswer()
	DropOldBrowses(_G.GetTime and _G.GetTime() or 0)
	-- A new table: a listener may still hold the list of the answer before.
	openAtAnswer = {}
	for i = 1, #openBrowses do
		openAtAnswer[i] = openBrowses[i]
	end
end

--- Keeps a query as an open question under its number.
local function Ask(number, now)
	DropOldBrowses(now)
	openBrowses[#openBrowses + 1], openBrowseAt[number] = number, now
	if lastAskedAt and now - lastAskedAt >= BROWSE_LOST_SEC then
		awaited = 0
	end
	awaited, lastAskedAt = awaited + 1, now
end

--- Counts a browse query that the client accepted.
---@param itemKeys table[]|nil the item keys it asks for
local function NoteBrowseSent(itemKeys)
	local now = _G.GetTime and _G.GetTime() or 0
	if browseAnswered < browseSent and lastBrowseAt and now - lastBrowseAt >= BROWSE_LOST_SEC then
		Agio.Log("debug", "ah.query", "browse.lost", "Browse queries with no answer given up", { count = browseSent - browseAnswered })
		browseAnswered = browseSent
	end
	lastBrowseGap = lastBrowseAt and now - lastBrowseAt or nil
	lastBrowseAt = now
	lastBrowseClean = browseAnswered >= browseSent
	browseSent = browseSent + 1
	pageScanLast = false
	Ask(browseSent, now)
	if itemKeys then
		keySearches[#keySearches + 1] = { number = browseSent, at = now, keys = itemKeys }
	end
end

--- What the client's browse results hold, as one text; false when they are too many to compare.
---@return string|false
local function BrowseContent()
	local raw = Api.GetBrowseResults()
	if not raw or #raw > COMPARED_ENTRIES then
		return false
	end
	local out = {}
	for i = 1, #raw do
		local key = raw[i].itemKey
		out[i] = tostring(type(key) == "table" and key.itemID) .. ":" .. tostring(raw[i].minPrice) .. ":" .. tostring(raw[i].totalQuantity)
	end
	return table.concat(out, ",")
end

-- The page reading of the scanner (owner "pagescan"). It asks only when no earlier question is open (Query.IsBrowseSettled), so
-- while its question is the oldest open one, the next answer is its own.
local pageScanSent = nil ---@type number|nil the number of its last query
local pageScanLast = false -- nobody asked anything after that query
local pageScanResults = false -- the results the client holds now are of the reading
local pageScanDoubted = false -- a repeat of somebody else's answer came while the reading waited for its own

--- Whose the answer that just came is: `mine` true when it is of the page reading, `new` true when it answers its open question.
---@return boolean mine, boolean new
local function PageScanOwns()
	local first = openBrowses[1]
	if first == nil then
		return pageScanLast, false
	end
	if first ~= pageScanSent then
		return lastBrowseRepeated and pageScanResults, false
	end
	if not CanAnswer(first) then
		return false, false
	end
	-- The same as the answer of somebody else before it: once it can be that event again, twice it is the answer.
	if lastBrowseRepeated and not pageScanResults and not pageScanDoubted then
		pageScanDoubted = true
		return false, false
	end
	return true, true
end

--- Counts a browse answer event. A repeated event of an answer already counted adds nothing.
local function OnBrowseAnswer()
	browseAnswered = math.min(browseAnswered + 1, browseSent)
	lastBrowseMore = false
	local content = BrowseContent()
	lastBrowseRepeated = content ~= false and content == lastBrowseContent
	lastBrowseContent = content
	if not lastBrowseRepeated then
		awaited = math.max(0, awaited - 1)
	end
	NoteOpenAtAnswer()
	local mine, new = PageScanOwns()
	pageScanResults = mine
	if new and pageScanSent then
		pageScanDoubted = false
		Query.CloseBrowse(pageScanSent)
		Agio.Events.Emit("AH_PAGE_SCAN_ANSWER", true)
	elseif not mine and #openBrowses == 1 and not lastBrowseRepeated and CanAnswer(openBrowses[1]) then
		openBrowses, openBrowseAt = {}, {}
	end
end

--- More results of the same query arrived: it is no repeat, and nothing is read for it.
local function OnBrowseMore()
	lastBrowseContent, lastBrowseRepeated, lastBrowseMore = false, false, true
	NoteOpenAtAnswer()
	if pageScanResults then
		Agio.Events.Emit("AH_PAGE_SCAN_ANSWER", false)
	end
end

--- True while the browse results the client holds are of the scanner's page reading, also after the reading ended: a browse
--- event is then no answer to a list of the player. The views ask it at the top of their browse handlers.
---@return boolean
function Query.IsPageScanAnswer()
	return pageScanResults
end

--- True when no answer of an earlier browse query, of Agio or of another addon, can arrive any more: all were answered or are lost.
---@return boolean
function Query.IsBrowseSettled()
	local now = _G.GetTime and _G.GetTime() or 0
	DropOldBrowses(now)
	return #openBrowses == 0 and (awaited == 0 or now - lastAskedAt >= BROWSE_LOST_SEC)
end

--- The Auction House closed: no answer of an earlier query arrives any more. The results the client holds stay whose they were.
local function OnBrowseHouseClosed()
	browseAnswered = browseSent
	pageScanSent, pageScanLast, pageScanDoubted = nil, false, false
	openBrowses, openBrowseAt, keySearches, openAtAnswer = {}, {}, {}, {}
	awaited = 0
	lastBrowseContent, lastBrowseRepeated = false, false
end

-- A browse query of another addon is an open question too: its answer can come before or instead of one of ours. It has a negative
-- number, so the count of Agio's own queries (Query.BrowseLedger) does not move.
local function OnOtherBrowseSent(request, owner)
	if owner ~= "other_addon" or request == "RequestMoreBrowseResults" then
		return
	end
	local now = _G.GetTime and _G.GetTime() or 0
	otherBrowses = otherBrowses + 1
	pageScanLast = false
	Ask(-otherBrowses, now)
	Agio.Log("debug", LOG, "browse.other_addon", "Another addon sent a browse query", { request = request, open = #openBrowses })
end

local function WatchOtherBrowses()
	Api.OnBrowseSent(OnOtherBrowseSent)
end
WatchOtherBrowses()

if Agio.Events and Agio.Events.RegisterWoWEvent then
	-- Again when the window opens: a client that had no Auction House functions at load has them now.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", WatchOtherBrowses)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowseAnswer)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnBrowseMore)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnBrowseHouseClosed)
end

--- The ledger of the browse queries: `sent` the queries sent so far, `answered` the browse answers so far, `clean` true when
--- every query sent before the last one had been answered when the last one went out, `gap` the seconds between the last two.
---@return { sent: number, answered: number, clean: boolean, gap: number|nil }
function Query.BrowseLedger()
	return { sent = browseSent, answered = browseAnswered, clean = lastBrowseClean, gap = lastBrowseGap }
end

--- The answer that arrived is known to be the one of the last query sent: the earlier queries get no answer any more.
function Query.SettleBrowse()
	browseAnswered = browseSent
end

--- The numbers of the browse queries that may still be answered (`sent` of the ledger when each went out; negative for a query of
--- another addon), oldest first.
---@return number[] the ledger's own list: read only
function Query.OpenBrowses()
	DropOldBrowses(_G.GetTime and _G.GetTime() or 0)
	return openBrowses
end

--- The numbers of the queries that could have sent the browse answer that just came, oldest first: every listener of the event
--- reads the same list, also after another one closed its question.
---@return number[] read only
function Query.OpenBrowsesAtAnswer()
	return openAtAnswer
end

--- True when the browse answer that just came holds the same as the one before: it may be the same event, sent twice.
---@return boolean
function Query.IsBrowseRepeated()
	return lastBrowseRepeated
end

--- True when the event that just came brought more results of an answer, not a new answer.
---@return boolean
function Query.IsBrowseMore()
	return lastBrowseMore
end

--- That query gets no answer any more: its owner has the answer, or has given up.
---@param number number
---@return boolean closed false when it was not open
function Query.CloseBrowse(number)
	for i = 1, #openBrowses do
		if openBrowses[i] == number then
			table.remove(openBrowses, i)
			openBrowseAt[number] = nil
			return true
		end
	end
	return false
end

--- An answer came for an owner that cannot tell which of its queries it answers: the oldest one it can be of is closed. An answer
--- with the items that somebody else asked for by their keys closes none.
---@param numbers number[] the owner's queries, oldest first; the ones that are no longer open are removed
function Query.CloseAnsweredBrowse(numbers)
	for i = #numbers, 1, -1 do
		if not openBrowseAt[numbers[i]] then
			table.remove(numbers, i)
		end
	end
	for i = 1, #numbers do
		if CanAnswer(numbers[i]) then
			Query.CloseBrowse(table.remove(numbers, i))
			return
		end
	end
end

---@param queryText string|nil
---@param itemClassFilters table[]|nil
---@param implicitFilter number|nil
---@param owner string|nil "sniper" or "pagescan" (yields to waiting player requests); else a player browse
---@param byName boolean|nil true to sort the answer by item name; else by price
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Query.Browse(queryText, itemClassFilters, implicitFilter, owner, byName)
	if not Api.Has("SendBrowseQuery") then
		return false
	end
	local gateKind = "browse"
	if owner == "sniper" then
		gateKind = "sniper"
	elseif owner == "pagescan" then
		gateKind = "refresh"
	end
	local gateOk, refusal = Gate.CanSend(gateKind)
	if not gateOk then
		return false, refusal
	end
	local filtersArr = {}
	if implicitFilter ~= nil then
		filtersArr[1] = implicitFilter
	end
	local classFilters = (type(itemClassFilters) == "table" and #itemClassFilters > 0) and itemClassFilters or nil
	local query = {
		searchString = tostring(queryText or ""),
		sorts = { { sortOrder = byName == true and Api.SortOrderName() or Api.SortOrderPrice(), reverseSort = false } },
		filters = filtersArr,
		itemClassFilters = classFilters,
	}
	local ok = Api.SendBrowseQuery(query, owner)
	if ok then
		NoteBrowseSent()
		if owner == "pagescan" then
			pageScanSent, pageScanLast = browseSent, true
		end
	end
	return ok
end

--- Requests the next page of the current browse results through the gate.
---@param owner string|nil "sniper" or "pagescan" (yields to waiting player requests); else "browse"
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Query.RequestMoreBrowse(owner)
	if not Api.Has("RequestMoreBrowseResults") then
		return false
	end
	local gateKind = "browse"
	if owner == "sniper" then
		gateKind = "sniper"
	elseif owner == "pagescan" then
		gateKind = "refresh"
	end
	local gateOk, refusal = Gate.CanSend(gateKind)
	if not gateOk then
		return false, refusal
	end
	return Api.RequestMoreBrowseResults(owner) == true, nil
end

--- Item keys one price refresh batch carries: the limit of one SearchForItemKeys request.
Query.REFRESH_KEYS_PER_REQUEST = 50

--- Critical-path search for a single item (item click and the 'R' refresh). `owner` names the module that sends it
--- ("sniper", "buy", ...): the answer handlers read it with SearchOwner so one module never takes another's answer when
--- both target the same item. Without an owner the search is recorded as "other". The Sniper's searches yield to a waiting
--- player request (the gate's "sniper" kind).
---@param itemKey table
---@param owner string|nil
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Query.SearchItem(itemKey, owner)
	if not Api.Has("SendSearchQuery") or type(itemKey) ~= "table" then
		return false
	end
	local gateOk, refusal = Gate.CanSend(owner == "sniper" and "sniper" or "search")
	if not gateOk then
		return false, refusal
	end
	-- The client may ignore the search of an item it has not cached: asking for its info first loads it (#234).
	Api.GetItemKeyInfo(itemKey)
	local ok, sendRefusal = Api.SendSearchQuery(itemKey, { { sortOrder = Api.SortOrderBuyout(), reverseSort = false } })
	if ok then
		searchOwnerByKey[Api.KeyString(itemKey)] = owner or "other"
	end
	return ok, sendRefusal
end

--- The module that sent the last search of `keyOrId` (an itemKey table, an item id or an "i:<id>" string), nil when no
--- search of it was sent in this session. Both event shapes normalize to the same key (Api.KeyString).
---@param keyOrId table|number|string|nil
---@return string|nil
function Query.SearchOwner(keyOrId)
	return searchOwnerByKey[Api.KeyString(keyOrId)]
end

--- Offline tests: forgets every recorded search owner.
function Query.ResetSearchOwnersForTests()
	searchOwnerByKey = {}
end

--- One price refresh batch: a search for up to REFRESH_KEYS_PER_REQUEST item keys. It passes the gate as a "refresh" query
--- (a purchase holds it, a waiting player request goes first); the answer is the browse results (see PriceRefresh).
---@param itemKeys table[]
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Query.SearchItemKeys(itemKeys)
	if not Api.Has("SearchForItemKeys") or type(itemKeys) ~= "table" or #itemKeys == 0 then
		return false
	end
	if #itemKeys > Query.REFRESH_KEYS_PER_REQUEST then
		Agio.Log("warn", LOG, "refresh.batch.tooMany", "Refresh batch not sent: more keys than one request carries", {
			keys = #itemKeys, limit = Query.REFRESH_KEYS_PER_REQUEST,
		})
		return false
	end
	local gateOk, refusal = Gate.CanSend("refresh")
	if not gateOk then
		return false, refusal
	end
	local ok = Api.SearchForItemKeys(itemKeys, { { sortOrder = Api.SortOrderBuyout(), reverseSort = false } })
	if ok then
		NoteBrowseSent(itemKeys)
	end
	return ok
end

-- The owned list request passes the gate like every other request: one sent while the client is throttled (right
-- after a posting) is dropped by the client, and the list would stay as the client last knew it. A refused request
-- waits here (one pending request, the latest reason wins) and is sent once the client is ready.
--- Seconds between two checks of a pending owned list request.
Query.OWNED_RETRY_SECONDS = 0.5
--- Seconds a pending owned list request may wait before it is given up.
Query.OWNED_RETRY_TIMEOUT_SECONDS = 15

local ownedPending = nil -- { reason, since, attempts, background }
local ownedTimerArmed = false
local SendOwned

local function Clock()
	return (_G.GetTime and _G.GetTime()) or 0
end

local function ArmOwnedRetry()
	if ownedTimerArmed or not ownedPending or not (_G.C_Timer and _G.C_Timer.After) then
		return
	end
	ownedTimerArmed = true
	_G.C_Timer.After(Query.OWNED_RETRY_SECONDS, function()
		ownedTimerArmed = false
		local p = ownedPending
		if not p then
			return
		end
		if Clock() - p.since >= Query.OWNED_RETRY_TIMEOUT_SECONDS then
			ownedPending = nil
			Agio.Log("warn", LOG, "owned.query.gave_up", "Owned auctions request given up: the client never became ready", {
				reason = p.reason, attempts = p.attempts, waitedSec = Clock() - p.since,
			})
			return
		end
		-- The gate is asked (and logs its refusal) only once the client looks ready and no purchase holds the throttle.
		-- A background request also lets every waiting request go first.
		if Gate.IsBusy() or Gate.IsPurchaseHeld() or not Gate.IsReadyToSend() or (p.background and Gate.HasWaitingUser()) then
			ArmOwnedRetry()
			return
		end
		p.attempts = p.attempts + 1
		SendOwned(p.reason, p)
	end)
end

SendOwned = function(reason, pending)
	local gateOk, refusal = Gate.CanSend("owned")
	if not gateOk then
		if refusal == Agio.Enums.PurchaseRefusal.THROTTLED or refusal == Agio.Enums.PurchaseRefusal.BUSY then
			if not ownedPending then
				ownedPending = pending or { reason = reason, since = Clock(), attempts = 1 }
				Agio.Log("info", LOG, "owned.query.parked", "Owned auctions request waits until the auction house is ready", {
					reason = reason, refusal = refusal,
				})
			else
				ownedPending.reason = reason
			end
			ArmOwnedRetry()
		else
			ownedPending = nil
		end
		return false
	end
	local waited = ownedPending
	ownedPending = nil
	local ok = Api.QueryOwnedAuctions()
	Agio.Log(ok and "info" or "warn", LOG, ok and "owned.query.sent" or "owned.query.failed",
		ok and "Owned auctions requested" or "Owned auctions request failed", {
			reason = reason,
			attempts = waited and waited.attempts or 1,
			waitedSec = waited and (Clock() - waited.since) or 0,
		})
	return ok
end

---@param reason string|nil why the list is asked for (logged)
---@param opts table|nil { background = true }: a request nobody asked for; it never goes out at once and waits behind the player
---@return boolean ok  true when the request went out now; false when it is unavailable, refused or waits
function Query.QueryOwned(reason, opts)
	if not Api.Has("QueryOwnedAuctions") then
		Agio.Log("warn", LOG, "owned.query.unavailable", "Owned auctions cannot be requested: the client has no QueryOwnedAuctions", {
			reason = reason,
		})
		return false
	end
	if opts and opts.background then
		-- A request already waiting brings the same list.
		if not ownedPending then
			ownedPending = { reason = reason, since = Clock(), attempts = 0, background = true }
			ArmOwnedRetry()
		end
		return false
	end
	if ownedPending then
		ownedPending.background = nil
	end
	return SendOwned(reason, ownedPending)
end

--- True while an owned list request waits for the client (offline tests and diagnostics).
---@return boolean
function Query.IsOwnedPending()
	return ownedPending ~= nil
end

--- Offline tests: forgets a waiting owned list request and its timer.
function Query.ResetOwnedForTests()
	ownedPending = nil
	ownedTimerArmed = false
end

if Agio.Events and Agio.Events.On then
	-- The session ended: a waiting owned list request is dropped.
	Agio.Events.On("AH_CLOSED", function()
		if ownedPending then
			Agio.Log("info", LOG, "owned.query.dropped", "Owned auctions request dropped: the auction house closed", {
				reason = ownedPending.reason,
			})
			ownedPending = nil
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Browse results
-- ---------------------------------------------------------------------------

local ELLIPSIS = "\226\128\166"

---@param name any
---@return string|nil
local function ValidItemName(name)
	if type(name) ~= "string" then
		return nil
	end
	if name == "" or name == "..." or name == ELLIPSIS then
		return nil
	end
	return name
end

--- Resolves display metadata for a browse itemKey using C_AuctionHouse.GetItemKeyInfo, falling back immediately to
--- the item cache while ITEM_KEY_ITEM_INFO_RECEIVED is in flight.
---@param key table
---@param keyStr string
---@return string name
---@return number quality
---@return number|string icon
---@return boolean isCommodity
---@return boolean pending
function Query.ResolveItemDisplay(key, keyStr)
	local info = Api.GetItemKeyInfo(key)
	local name = ValidItemName(info and info.itemName or nil)
	local quality = info and info.quality or nil
	local icon = info and info.iconFileID or nil
	local isCommodity = info and info.isCommodity == true or false
	local pending = (info == nil)

	local itemID = tonumber(key and key.itemID)
	if (not name or not icon or not quality) and itemID and itemID > 0 then
		if not name then
			local coreName = Agio.ItemInfo and type(Agio.ItemInfo.Name) == "function" and Agio.ItemInfo.Name(itemID) or nil
			name = ValidItemName(coreName)
		end
		if not name or not icon or not quality then
			local n, q, ic = Api.GetItemDisplay(itemID)
			if not name then name = ValidItemName(n) end
			if not quality and type(q) == "number" then quality = q end
			if not icon and ic then icon = ic end
		end
	end

	if (pending or not name) and itemID and itemID > 0 then
		pendingItemInfo[itemID] = true
	end
	if not name then
		name = Agio.Strings.T("auction_adapter", "item_number", itemID or 0)
		pending = true
	end
	if not quality then quality = 1 end
	if not icon or icon == "" then icon = "Interface\\Icons\\INV_Misc_QuestionMark" end
	return name, quality, icon, isCommodity, pending
end

--- Refreshes a browse item's display metadata in place after ITEM_KEY_ITEM_INFO_RECEIVED.
---@param item table
---@return boolean changed
function Query.RefreshItemDisplay(item)
	if type(item) ~= "table" or type(item.itemKey) ~= "table" then
		return false
	end
	local keyStr = item.key or Api.KeyString(item.itemKey)
	local name, quality, icon, isComm, pending = Query.ResolveItemDisplay(item.itemKey, keyStr)
	local changed = (name ~= item.name) or (icon ~= item.icon) or (quality ~= item.quality) or (isComm ~= item.isCommodity)
	item.name = name
	item.quality = quality
	item.icon = icon
	item.isCommodity = isComm
	item.pendingInfo = pending
	return changed
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("core", {
		offer_mkt_pct = { es = "%d%% mkt", en = "%d%% mkt" },
		offer_sellers_short = { es = "%d v.", en = "%d s." },
		offer_mine = { es = "Tuya", en = "Yours" },
	})
end

--- Formats the competition level cell: "% vs Market" + distinct sellers + "Tuya" badge.
---@param offer table
---@param marketPrice number|nil
---@return string
function Query.FormatOfferLevel(offer, marketPrice)
	local T = Agio.Strings and Agio.Strings.T
	local base = "—"
	local price = tonumber(offer and offer.price) or 0
	local mkt = tonumber(marketPrice) or 0
	if mkt > 0 and price > 0 then
		local pct = math.floor((price / mkt) * 100 + 0.5)
		local col
		if pct < 95 then
			col = "|cff0CD29D"
		elseif pct <= 105 then
			col = "|cffFFFFFF"
		elseif pct <= 120 then
			col = "|cffDCA77F"
		else
			col = "|cffFF4D4D"
		end
		local pctText = T and T("core", "offer_mkt_pct", pct) or (tostring(pct) .. "% mkt")
		base = col .. pctText .. "|r"
	end
	local owners = tonumber(offer and offer.ownerCount) or 0
	if owners > 0 then
		local sellersText = T and T("core", "offer_sellers_short", owners) or (tostring(owners) .. " v.")
		base = base .. " |cff888888· " .. sellersText .. "|r"
	end
	if offer and offer.isMine then
		local mineText = T and T("core", "offer_mine") or "Tuya"
		base = base .. " · |cff0CD29D" .. mineText .. "|r"
	end
	return base
end

-- The clock of the browse conversion, in milliseconds (the client's frame profiler, or the clock without it).
local function BrowseMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

--- Reads one entry of the browse results as a browse row (nil when the entry names no item). Each row records its own reading
--- (the house readings, the player's history, the live minimum) the way the whole answer always did: `prices` collects the live
--- minimum of every row with stock, `recorded` the keys the house stored, and FinishBrowseItems reports both once.
---@param entry table
---@param prices table<string, number>
---@param recorded string[]
---@param alertEntries table[]|nil collected only when price alerts are active
---@return TWBrowseItem|nil
local function BrowseItemOf(entry, prices, recorded, alertEntries)
	local key = entry.itemKey
	if type(key) ~= "table" or not key.itemID then
		return nil
	end
	local keyStr = Api.KeyString(key)
	local name, quality, icon, isCommodity, pending = Query.ResolveItemDisplay(key, keyStr)
	local minPrice = tonumber(entry.minPrice) or 0
	if minPrice > 0 then
		prices[keyStr] = minPrice
		if alertEntries and Agio.MODULES.BuyAlerts.Wants(key.itemID) then
			-- false is another variant; nil is a base level not known yet: neither is judged.
			if Agio.ItemKey.IsBaseVariant(key) then
				local isOwner = not Api.IsSecret(entry.containsOwnerItem) and entry.containsOwnerItem == true
				alertEntries[#alertEntries + 1] = {
					id = key.itemID,
					itemKey = key,
					minPrice = minPrice,
					isOwner = isOwner,
				}
			end
		end
	end

	-- Another house open (the neutral one): its browse keeps only the last known price (Core/HouseLatest.lua); the
	-- history addon is not loaded for it and the item is not marked as viewed in the player's history.
	local routed, stored = false, false
	if Agio.HouseLatest then
		routed, stored = Agio.HouseLatest.RouteReading(keyStr, minPrice)
	end
	if stored then
		recorded[#recorded + 1] = keyStr
	end
	-- The browse of the Auction House loads the history addon when it is not loaded yet (the reading is kept). Every
	-- browsed item is viewed: it keeps its history for 14 days, and its latest price is always recorded.
	if not routed and Agio.HistoryStore and Agio.HistoryStore.Ensure("ah.browse") then
		Agio.History365.MarkViewed(keyStr)
		if minPrice > 0 then
			Agio.History365.RecordLiveMin(keyStr, minPrice)
		end
	end

	local rawItem = {
		id = key.itemID,
		key = keyStr,
		itemKey = key,
		name = name,
		quality = quality,
		icon = icon,
		isCommodity = isCommodity,
		pendingInfo = pending,
		minPrice = minPrice,
		totalQuantity = tonumber(entry.totalQuantity) or 0,
		maxStack = MaxStackFor(key.itemID),
		link = Api.GetItemLink(key.itemID),
	}
	return (Agio.Contracts and Agio.Contracts.MakeItem) and Agio.Contracts.MakeItem(rawItem) or rawItem
end

local function ActiveAlerts()
	local alerts = Agio.MODULES and Agio.MODULES.BuyAlerts
	if alerts and type(alerts.HasAlerts) == "function" and alerts.HasAlerts() then
		return alerts
	end
	return nil
end

--- Ends a browse answer: one HouseLatest notice for the readings the house stored, and one price event for the open windows.
---@param prices table<string, number>
---@param recorded string[]
---@param alertEntries table[]|nil
local function FinishBrowseItems(prices, recorded, alertEntries)
	if #recorded > 0 and Agio.HouseLatest then
		Agio.HouseLatest.Notify(Agio.AH.GetOpenHouseKey(), recorded, "browse")
	end
	-- The live price of every item with stock, for the open windows (Agio.PriceFeed).
	Agio.PriceFeed.Publish(prices, "browse")
	if alertEntries and #alertEntries > 0 then
		local alerts = ActiveAlerts()
		if alerts and type(alerts.CheckBrowse) == "function" then
			alerts.CheckBrowse(alertEntries)
		end
	end
end

---@return TWBrowseItem[]
function Query.GetBrowseItems()
	local raw = Api.GetBrowseResults()
	if not raw then
		return {}
	end
	local out = {}
	-- The items whose reading the store kept during this browse: one HOUSE_PRICES_UPDATED for them at the end.
	local recorded = {}
	-- The live price of every item with stock, for the open windows (Agio.PriceFeed).
	local prices = {}
	local alertEntries = ActiveAlerts() and {} or nil
	for i = 1, #raw do
		local item = BrowseItemOf(raw[i], prices, recorded, alertEntries)
		if item then
			out[#out + 1] = item
		end
	end
	FinishBrowseItems(prices, recorded, alertEntries)
	return out
end

--- A browse answer read in steps (the Buy tab's known category, see Agio_AH KnownBrowse): the same rows and the same readings
--- as GetBrowseItems, converted a few entries at a time so that one answer never costs one frame. nil when the client holds
--- no results. `full` is what the client says about the results (Api.HasFullBrowseResults), read with them.
--- `from` is the number of entries already read in earlier pages: the session starts there (clamped to 0..#raw).
---@param from integer|nil
---@return table|nil session
function Query.BeginBrowseAnswer(from)
	local raw = Api.GetBrowseResults()
	if not raw then
		return nil
	end
	local pos = math.max(0, math.min(#raw, math.floor(tonumber(from) or 0)))
	local alertEntries = ActiveAlerts() and {} or nil
	return { raw = raw, pos = pos, items = {}, prices = {}, recorded = {}, alertEntries = alertEntries, full = Api.HasFullBrowseResults() == true }
end

--- Converts the next entries of a session: at most `maxEntries` of them and about `maxMs` milliseconds per call.
---@param session table from BeginBrowseAnswer
---@param maxEntries integer
---@param maxMs number
---@return boolean done every entry is converted
function Query.StepBrowseAnswer(session, maxEntries, maxMs)
	local raw = session.raw
	local t0 = BrowseMs()
	local n = 0
	while session.pos < #raw do
		session.pos = session.pos + 1
		local item = BrowseItemOf(raw[session.pos], session.prices, session.recorded, session.alertEntries)
		if item then
			session.items[#session.items + 1] = item
		end
		n = n + 1
		if n >= maxEntries or BrowseMs() - t0 >= maxMs then
			break
		end
	end
	return session.pos >= #raw
end

--- Ends a converted session: the same single notice and price event as GetBrowseItems.
---@param session table
---@return TWBrowseItem[] items
function Query.EndBrowseAnswer(session)
	FinishBrowseItems(session.prices, session.recorded, session.alertEntries)
	return session.items
end

--- The known items a full browse answer does not hold: the house has no stock of them now. Recorded as a search with no priced
--- offer is: 0 is published for each (the rows show "no offers", issue #220: 0 is not nil) and the absence is kept in the house's
--- last known readings. Nothing is bought or priced from it.
---@param keys string[] item keys ("i:<id>")
---@return integer count
function Query.RecordBrowseAbsent(keys)
	if type(keys) ~= "table" or #keys == 0 then
		return 0
	end
	local prices, absent = {}, {}
	for i = 1, #keys do
		prices[keys[i]] = 0
		if Agio.HouseLatest and Agio.HouseLatest.RouteAbsent(keys[i]) then
			absent[#absent + 1] = keys[i]
		end
	end
	Agio.PriceFeed.Publish(prices, "browse")
	if #absent > 0 then
		Agio.HouseLatest.Notify(Agio.AH.GetOpenHouseKey(), absent, "browse")
	end
	Agio.Log("debug", LOG, "browse.absent", "Known items with no offers in a full browse answer", {
		count = #keys, absent = #absent,
	})
	return #keys
end

-- ---------------------------------------------------------------------------
-- Offers of one item
-- ---------------------------------------------------------------------------

local function SafeNum(val)
	if Api.IsSecret(val) then
		return nil
	end
	return tonumber(val)
end

local function SafeBool(val)
	if Api.IsSecret(val) then
		return false
	end
	return val == true
end

-- The variant of an item search row: its item level and suffix ("level:suffix"), read from the row's own item key. One search of
-- an item can list several variants. nil when the client does not give the key.
local function VariantOf(rowKey)
	if type(rowKey) ~= "table" or Api.IsSecret(rowKey) then
		return nil
	end
	local level = SafeNum(rowKey.itemLevel) or 0
	local suffix = SafeNum(rowKey.itemSuffix) or 0
	return tostring(level) .. ":" .. tostring(suffix)
end

--- The variant of an item key ("level:suffix"): the Sell box opens only on offers of the variant of its item (#160).
Query.VariantOf = VariantOf

local function MakeOffer(rawOffer)
	return (Agio.Contracts and Agio.Contracts.MakeOffer) and Agio.Contracts.MakeOffer(rawOffer) or rawOffer
end

---@param itemKey table
---@param isCommodity boolean|nil
---@return TWOffer[] offers sorted from the cheapest
---@return boolean commodityMode
function Query.GetSearchOffers(itemKey, isCommodity)
	if not Api.IsAvailable() or type(itemKey) ~= "table" then
		return {}, false
	end

	local offers = {}
	local commodityMode = isCommodity == true
	local offerMaxStack = MaxStackFor(itemKey.itemID)

	if not commodityMode and Api.Has("GetNumCommoditySearchResults") then
		local nC = Api.GetNumCommoditySearchResults(itemKey.itemID)
		if nC and nC > 0 then
			commodityMode = true
		end
	end

	if commodityMode and Api.CanReadCommodityResults() then
		local n = SafeNum(Api.GetNumCommoditySearchResults(itemKey.itemID)) or 0
		for i = 1, math.min(n, 80) do
			local r = Api.GetCommoditySearchResultInfo(itemKey.itemID, i)
			if r then
				local unitPrice = SafeNum(r.unitPrice) or 0
				if unitPrice > 0 then
					local mineQty = SafeNum(r.numOwnerItems) or 0
					local isMine = SafeBool(r.containsOwnerItem) or (mineQty > 0)
					local ownerCount = SafeNum(r.totalNumberOfOwners)
					if (not ownerCount or ownerCount <= 0) and (not Api.IsSecret(r.owners)) and type(r.owners) == "table" and #r.owners > 0 then
						ownerCount = #r.owners
					end
					if not ownerCount or ownerCount <= 0 then
						ownerCount = nil
					end
					local auctionID = (not Api.IsSecret(r.auctionID)) and r.auctionID or nil
					offers[#offers + 1] = MakeOffer({
						id = auctionID or i,
						auctionID = auctionID,
						itemID = itemKey.itemID,
						itemKey = itemKey,
						isCommodity = true,
						seller = isMine and Agio.Strings.T("auction_adapter", "seller_you") or nil,
						isMarket = not isMine,
						isMine = isMine,
						mineQty = mineQty,
						ownerCount = ownerCount,
						qty = SafeNum(r.quantity) or 1,
						price = unitPrice,
						unitPrice = unitPrice,
						hasBuyout = true,
						searchIndex = i,
						maxStack = offerMaxStack,
					})
				end
			end
		end
	elseif Api.CanReadItemResults() then
		local n = SafeNum(Api.GetNumItemSearchResults(itemKey)) or 0
		for i = 1, math.min(n, 80) do
			local r = Api.GetItemSearchResultInfo(itemKey, i)
			if r then
				-- Buyout only: a row with no buyout is not purchasable by Agio. `minBid` is never a price
				-- source (it would turn a buyout into a bid).
				local buyout = SafeNum(r.buyoutAmount) or SafeNum(r.buyoutPrice) or 0
				-- One-time probe of the client's search-result shape: a non-commodity purchase needs a usable
				-- auctionID, and this is the only place that reads it.
				if not itemResultShapeLogged then
					itemResultShapeLogged = true
					local caps = Api.GetPurchaseCapabilities()
					Agio.Log("info", LOG, "item.result.shape", "Item search result inspected", {
						auctionID = (not Api.IsSecret(r.auctionID)) and tonumber(r.auctionID) or nil,
						auctionIDType = type(r.auctionID),
						auctionIDSecret = Api.IsSecret(r.auctionID),
						buyoutAmount = buyout,
						quantity = SafeNum(r.quantity),
						placeBid = caps.placeBid,
						placeAuctionBid = caps.placeAuctionBid,
						legacyListInfo = caps.legacyListInfo,
					})
				end
				if buyout > 0 then
					local ownersTbl = (not Api.IsSecret(r.owners)) and type(r.owners) == "table" and r.owners or nil
					-- The first owner's name when the client gives a readable one; nil otherwise (no owners, or a secret value).
					-- Never a placeholder: a caller that cannot show a name shows the owner count instead.
					local owner = ownersTbl and ownersTbl[1] or nil
					if owner and Api.IsSecret(owner) then owner = nil end
					if type(owner) ~= "string" or owner == "" then owner = nil end
					local ownerCount = (ownersTbl and #ownersTbl > 0) and #ownersTbl or nil
					local isMine = SafeBool(r.containsOwnerItem)
					local qty = SafeNum(r.quantity) or 1
					local auctionID = (not Api.IsSecret(r.auctionID)) and r.auctionID or nil
					offers[#offers + 1] = MakeOffer({
						id = auctionID or i,
						auctionID = auctionID,
						itemID = itemKey.itemID,
						itemKey = itemKey,
						isCommodity = false,
						seller = isMine and Agio.Strings.T("auction_adapter", "seller_you") or owner,
						isMine = isMine,
						mineQty = isMine and qty or 0,
						ownerCount = ownerCount,
						qty = qty,
						variant = VariantOf(r.itemKey),
						-- Whole-stack buyout: the only amount a purchase may send. The unit price is display/guard
						-- metadata and is never handed to PlaceBid.
						price = buyout,
						-- A non-stackable item (maxStack == 1) is priced as one piece: the grid shows its buyout as
						-- the unit price and never divides it by the quantity the client reports. Stackable item
						-- auctions keep buyout / quantity.
						unitPrice = (tonumber(offerMaxStack) == 1) and buyout or math.floor(buyout / math.max(1, qty)),
						hasBuyout = true,
						searchIndex = i,
						maxStack = offerMaxStack,
					})
				end
			end
		end
	end

	table.sort(offers, function(a, b)
		local pa = tonumber(a.unitPrice) or tonumber(a.price) or 0
		local pb = tonumber(b.unitPrice) or tonumber(b.price) or 0
		if pa ~= pb then
			return pa < pb
		end
		return (tonumber(a.price) or 0) < (tonumber(b.price) or 0)
	end)
	return offers, commodityMode
end

--- Unit price of the cheapest offer, the first one the client lists (GetSearchOffers sorts them); 0 when there is none.
---@param offers TWOffer[]|nil
---@return number copper
function Query.CheapestUnitPrice(offers)
	local first = type(offers) == "table" and offers[1] or nil
	if type(first) ~= "table" then
		return 0
	end
	return tonumber(first.unitPrice) or tonumber(first.price) or 0
end

--- True when two item keys name the same item the way the addon lists it: the item id, and the suffix when there is one
--- (Api.KeyString). A view or an engine that waits for one item's answer tests the key of each answer with it, so an
--- answer of another item (a late answer of an earlier search) is never taken for its own.
---@param a table|nil item key
---@param b table|nil item key
---@return boolean
function Query.SameItemKey(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	return Api.KeyString(a) == Api.KeyString(b)
end

--- The rows of an item search answer read for its cheapest price, at most this many (the first priced row is taken).
local CHEAPEST_MAX_ROWS = 80

--- The unit price of the cheapest priced offer of the client's answer to one item search: the first row the client lists with
--- a price (the results come sorted by price, as CheapestUnitPrice relies on), so no other row is read. The unit rule is the one of
--- GetSearchOffers. 0 when the answer holds no priced offer. A commodity answer is read by its item id, an item answer by its key.
---@param itemKey table|nil  the item key of an item search answer
---@param itemID number|nil  the item id of a commodity search answer (then itemKey is not read)
---@return number copper
local function CheapestOfAnswer(itemKey, itemID)
	if itemID then
		if not Api.CanReadCommodityResults() then
			return 0
		end
		local n = SafeNum(Api.GetNumCommoditySearchResults(itemID)) or 0
		for i = 1, math.min(n, CHEAPEST_MAX_ROWS) do
			local r = Api.GetCommoditySearchResultInfo(itemID, i)
			local unit = r and (SafeNum(r.unitPrice) or 0) or 0
			if unit > 0 then
				return unit
			end
		end
		return 0
	end
	if type(itemKey) ~= "table" or not Api.CanReadItemResults() then
		return 0
	end
	local n = SafeNum(Api.GetNumItemSearchResults(itemKey)) or 0
	local maxStack = MaxStackFor(itemKey.itemID)
	for i = 1, math.min(n, CHEAPEST_MAX_ROWS) do
		local r = Api.GetItemSearchResultInfo(itemKey, i)
		-- Buyout only, as GetSearchOffers: a row with no buyout is not a price.
		local buyout = r and (SafeNum(r.buyoutAmount) or SafeNum(r.buyoutPrice) or 0) or 0
		if buyout > 0 then
			if tonumber(maxStack) == 1 then
				return buyout
			end
			local qty = SafeNum(r.quantity) or 1
			return math.floor(buyout / math.max(1, qty))
		end
	end
	return 0
end

--- Stores the price of one item answer for the open house: the last known reading of that house (HouseLatest, the player's own
--- house included), and the player's price history for the player's own house only (a reading of the neutral house never enters
--- it). The caller publishes the live price feed after this store, so a window that reads it finds the reading stored.
---@param keyStr string  the normalized item key ("i:<id>" or "i:<id>:<suffix>")
---@param copper number  the unit price (> 0)
local function StorePrice(keyStr, copper)
	local routed, stored = false, false
	if Agio.HouseLatest then
		routed, stored = Agio.HouseLatest.RouteReading(keyStr, copper)
	end
	if stored then
		Agio.HouseLatest.Notify(Agio.AH.GetOpenHouseKey(), { keyStr }, "search")
	end
	if routed then
		return
	end
	if not Agio.History365 then
		Agio.Log("warn", LOG, "search.price.skipped", "Price history unavailable: search answer price not stored", {
			key = keyStr, copper = copper,
		})
		return
	end
	Agio.History365.MarkViewed(keyStr)
	Agio.History365.RecordLiveMin(keyStr, copper)
end

--- Cheapest unit price offered by another player for the exact base item (no variant suffix/level).
--- Skips the player's own auctions and other variants. Returns 0 when none is found.
---@param itemKey table|nil
---@param itemID number|nil
---@return number copper
local function CheapestNonOwnerOfAnswer(itemKey, itemID)
	if itemID then
		if not Api.CanReadCommodityResults() then
			return 0
		end
		local n = SafeNum(Api.GetNumCommoditySearchResults(itemID)) or 0
		for i = 1, math.min(n, CHEAPEST_MAX_ROWS) do
			local r = Api.GetCommoditySearchResultInfo(itemID, i)
			if r then
				local unit = SafeNum(r.unitPrice) or 0
				if unit > 0 then
					local qty = SafeNum(r.quantity) or 0
					local owned = SafeNum(r.numOwnerItems) or 0
					local isOwner = SafeBool(r.containsOwnerItem)
					local hasOther = (not isOwner) or (qty > owned and owned > 0)
					if hasOther then
						return unit
					end
				end
			end
		end
		return 0
	end
	if type(itemKey) ~= "table" or not Api.CanReadItemResults() then
		return 0
	end
	if not Agio.ItemKey.IsBaseVariant(itemKey) then
		return 0
	end
	local n = SafeNum(Api.GetNumItemSearchResults(itemKey)) or 0
	local maxStack = MaxStackFor(itemKey.itemID)
	for i = 1, math.min(n, CHEAPEST_MAX_ROWS) do
		local r = Api.GetItemSearchResultInfo(itemKey, i)
		if r and not SafeBool(r.containsOwnerItem) then
			local rowKey = r.itemKey
			local sameVariant = (type(rowKey) ~= "table") or Agio.ItemKey.IsBaseVariant(rowKey) == true
			if sameVariant then
				local buyout = SafeNum(r.buyoutAmount) or SafeNum(r.buyoutPrice) or 0
				if buyout > 0 then
					if tonumber(maxStack) == 1 then
						return buyout
					end
					local qty = SafeNum(r.quantity) or 1
					return math.floor(buyout / math.max(1, qty))
				end
			end
		end
	end
	return 0
end

--- The central recorder of the item search answers. It runs once per answer, from the event of the answer, whichever window asked
--- for it and whichever item is selected: `keyStr` and `itemKey` (or `itemID` for a commodity) name the event's own item. An answer
--- with no priced offer stores nothing here: an absence is recorded only by the caller that knows the empty answer is the item's
--- own (RecordSearchAbsent).
---@param keyStr string
---@param itemKey table|nil
---@param itemID number|nil
---@return number copper the price stored, 0 when none
local function RecordItemAnswer(keyStr, itemKey, itemID)
	local copper = CheapestOfAnswer(itemKey, itemID)
	if copper <= 0 then
		Agio.Log("debug", LOG, "search.answer.unpriced", "Search answer with no priced offer: no price stored", { key = keyStr })
		return 0
	end
	StorePrice(keyStr, copper)
	-- The open windows that use the item are told once the stores hold the reading.
	Agio.PriceFeed.Publish({ [keyStr] = copper }, "search")
	local alerts = ActiveAlerts()
	if alerts and type(alerts.CheckSearch) == "function" then
		local id = itemID or (itemKey and tonumber(itemKey.itemID))
		if id and id > 0 and alerts.Wants(id) then
			local otherCopper = CheapestNonOwnerOfAnswer(itemKey, itemID)
			if otherCopper > 0 then
				alerts.CheckSearch(id, otherCopper, false)
			end
		end
	end
	Agio.Log("debug", LOG, "search.answer.stored", "Cheapest unit price of a search answer stored", {
		key = keyStr, copper = copper, commodity = itemID ~= nil,
	})
	return copper
end

--- Records that the open house has no offer of an item. The caller knows that the empty answer is this item's own (its search was
--- sent for it and the client holds the answer in full, or the offer check found nobody): the item is kept as an absence in the
--- house's last readings (HouseLatest), and its live price is 0 for the open windows. The player's price history is not touched.
---@param itemKey table|string  the client's item key, or its normalized string ("i:<id>")
---@return boolean stored true when the absence was kept in the readings of the open house
function Query.RecordSearchAbsent(itemKey)
	local keyStr = type(itemKey) == "string" and itemKey or Api.KeyString(itemKey)
	local stored = false
	if Agio.HouseLatest then
		stored = Agio.HouseLatest.RouteAbsent(keyStr)
	end
	if stored then
		Agio.HouseLatest.Notify(Agio.AH.GetOpenHouseKey(), { keyStr }, "search")
	end
	Agio.PriceFeed.Publish({ [keyStr] = 0 }, "search")
	Agio.Log("debug", LOG, "search.absent", "Search answer with no offer: absence recorded", { key = keyStr, stored = stored })
	return stored
end

-- The item search answers of the client: a commodity answer names its item by id, an item answer by its key. Both are recorded
-- here, from the event's own item, before any window reads them (the core loads before the views register theirs).
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
		if Api.IsSecret(itemID) then
			return
		end
		local id = math.floor(tonumber(itemID) or 0)
		if id <= 0 then
			return
		end
		RecordItemAnswer("i:" .. tostring(id), nil, id)
	end)
	Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
		if type(itemKey) ~= "table" or Api.IsSecret(itemKey) or not tonumber(itemKey.itemID) then
			return
		end
		RecordItemAnswer(Api.KeyString(itemKey), itemKey, nil)
	end)
end

-- The last answer read for each item in this Auction House visit (key: Api.KeyString). Cleared when the house closes.
local answeredByKey = {}

--- Remembers the offers of the answer of a search of `itemKey`, read by a view when the answer arrives. Stored as a copy:
--- the view keeps its own list.
---@param itemKey table
---@param offers TWOffer[]
---@param isCommodity boolean|nil
function Query.RememberOffers(itemKey, offers, isCommodity)
	if type(itemKey) ~= "table" or type(offers) ~= "table" then
		return
	end
	local copy = {}
	for i = 1, #offers do
		copy[i] = offers[i]
	end
	answeredByKey[Api.KeyString(itemKey)] = { offers = copy, isCommodity = isCommodity == true }
end

--- The offers of an item that are known without a request, for a view to paint at once. The client's cached results of the
--- item come first (Api.HasSearchResults, read with GetSearchOffers, source "client"); else the last answer Agio read for it
--- in this visit (source "agio"). Nothing known: source nil and no offers. No request is sent.
---@param itemKey table
---@param isCommodity boolean|nil
---@return TWOffer[] offers a list the caller may keep
---@return boolean commodityMode
---@return string|nil source "client", "agio" or nil
function Query.KnownOffers(itemKey, isCommodity)
	if type(itemKey) ~= "table" then
		return {}, false, nil
	end
	if Api.HasSearchResults(itemKey) == true then
		local offers, commodityMode = Query.GetSearchOffers(itemKey, isCommodity)
		return offers, commodityMode, "client"
	end
	local known = answeredByKey[Api.KeyString(itemKey)]
	if known then
		local copy = {}
		for i = 1, #known.offers do
			copy[i] = known.offers[i]
		end
		return copy, known.isCommodity, "agio"
	end
	return {}, false, nil
end

--- Forgets the answers read in this visit (AUCTION_HOUSE_CLOSED): the next visit starts with no Agio answer.
function Query.ForgetAnswers()
	answeredByKey = {}
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		Query.ForgetAnswers()
	end)
end

--- Reads the live auction row behind an offer at click time. Legacy first (`GetAuctionItemInfo("list", index)`), then
--- the 16001 search result, then a scan by auctionID. Returns `row, true` when proven to still exist; returns `nil, true`
--- when results are complete and the row is gone; returns `nil, false` when results are incomplete or unavailable and the
--- row could not be confirmed. A purchase is never sent blind.
---@param offer table|nil
---@param itemKey any
---@return { auctionID: number|nil, itemID: number|nil, quantity: number|nil, buyoutAmount: number|nil }|nil row
---@return boolean complete
function Query.GetLiveAuctionRow(offer, itemKey)
	if type(offer) ~= "table" then
		return nil, false
	end
	local index = tonumber(offer.searchIndex)
	local itemID = tonumber(offer.itemID)
	local key = (type(itemKey) == "table" and itemKey)
		or (type(offer.itemKey) == "table" and offer.itemKey)
		or nil
	-- Defensive fallback: the reads below need a key table. A string or numeric key (an offer built without the
	-- table) is rebuilt from the item id instead of reading nothing.
	if type(key) ~= "table" and itemID and itemID > 0 then
		key = Api.MakeItemKey(itemID, 0, 0)
	end

	if index and index > 0 then
		local row = Api.GetLegacyListRow(index)
		-- The legacy index is a browse-list index: only trust it when the row proves it is the same item.
		-- Without a matching item id we fall through to the search-result row.
		if row and row.buyoutAmount and row.buyoutAmount > 0 and itemID and row.itemID == itemID then
			return { auctionID = nil, itemID = row.itemID, quantity = row.quantity, buyoutAmount = row.buyoutAmount }, true
		end
	end

	if not Api.IsAvailable() then
		return nil, false
	end
	local function ToLiveRow(r, rid)
		return {
			auctionID = rid or tonumber(offer.auctionID),
			itemID = key.itemID,
			quantity = (not Api.IsSecret(r.quantity)) and tonumber(r.quantity) or nil,
			buyoutAmount = (not Api.IsSecret(r.buyoutAmount)) and tonumber(r.buyoutAmount)
				or ((not Api.IsSecret(r.buyoutPrice)) and tonumber(r.buyoutPrice)) or 0,
		}
	end
	if Api.Has("GetItemSearchResultInfo") and index and index > 0 and type(key) == "table" then
		local r = Api.GetItemSearchResultInfo(key, index)
		if r then
			local rid = (not Api.IsSecret(r.auctionID)) and tonumber(r.auctionID) or nil
			-- A rotated index returns another auction: never verify against it, fall through to the scan by
			-- auctionID so a genuine row elsewhere is still found.
			if rid == nil or rid == tonumber(offer.auctionID) then
				return ToLiveRow(r, rid), true
			end
		end
	end
	if Api.CanReadItemResults() and type(key) == "table" and tonumber(offer.auctionID) then
		local n = tonumber(Api.GetNumItemSearchResults(key)) or 0
		for i = 1, n do
			local r = Api.GetItemSearchResultInfo(key, i)
			if r and (not Api.IsSecret(r.auctionID)) and tonumber(r.auctionID) == tonumber(offer.auctionID) then
				return ToLiveRow(r, tonumber(r.auctionID)), true
			end
		end
	end
	local complete = type(key) == "table"
		and type(Api.HasFullItemSearchResults) == "function"
		and Api.HasFullItemSearchResults(key) == true
	return nil, complete
end

-- ---------------------------------------------------------------------------
-- Owned auctions
-- ---------------------------------------------------------------------------

---@return TWOwnedAuction[]
function Query.GetOwnedList()
	if not Api.CanReadOwnedAuctions() then
		Agio.Log("warn", LOG, "owned.read.unavailable", "Owned auctions cannot be read: the client lacks the owned auction API")
		return {}
	end
	local reported = Api.GetNumOwnedAuctions()
	local n = reported or 0
	local out = {}
	local active, sold, unread = 0, 0, 0
	local dropped = {}
	for i = 1, n do
		local info = Api.GetOwnedAuctionInfo(i)
		if not info then
			unread = unread + 1
		else
			local rowStatus = info.saleStatus
			if rowStatus == nil then
				rowStatus = info.status
			end
			rowStatus = tonumber(rowStatus) or 0
			if rowStatus == 0 then
				active = active + 1
			elseif rowStatus == 1 then
				sold = sold + 1
			else
				dropped[#dropped + 1] = tostring(info.saleStatus) .. "/" .. tostring(info.status)
			end
		end
		if info then
			-- 3.3.5a exposes saleStatus (0 active, 1 sold, payment in transit). The Forever C_AuctionHouse API
			-- carries the same value in `status`; accept both.
			local rawSale = info.saleStatus
			if rawSale == nil then
				rawSale = info.status
			end
			local saleStatus = tonumber(rawSale) or 0
			if saleStatus == 0 or saleStatus == 1 then
				local key = info.itemKey
				local keyInfo = key and Api.GetItemKeyInfo(key) or nil
				local itemID = tonumber(key and key.itemID) or 0
				local name = ValidItemName(keyInfo and keyInfo.itemName or nil)
				local quality = keyInfo and keyInfo.quality or nil
				-- The key info arrives later (ITEM_KEY_ITEM_INFO_RECEIVED): while it has no name, show the item's name from
				-- its id when the client already has it (the same fallback as browse rows), for sold and active rows alike.
				if (not name or not quality) and itemID > 0 then
					local coreName = Agio.ItemInfo and type(Agio.ItemInfo.Name) == "function" and Agio.ItemInfo.Name(itemID) or nil
					if not name then
						name = ValidItemName(coreName)
					end
					if not name or not quality then
						local displayName, displayQuality = Api.GetItemDisplay(itemID)
						if not name then
							name = ValidItemName(displayName)
						end
						if not quality and type(displayQuality) == "number" then
							quality = displayQuality
						end
					end
				end
				if not name then
					name = key and Agio.Strings.T("auction_adapter", "item_number", itemID)
						or Agio.Strings.T("auction_adapter", "default_auction_name")
				end
				if not quality then
					quality = 1
				end
				local secs = tonumber(info.timeLeftSeconds) or 0
				local timeTxt = (secs >= 3600) and (tostring(math.floor(secs / 3600)) .. "h") or (tostring(math.max(1, math.floor(secs / 60))) .. "m")
				-- An item auction's buyoutAmount is the price of the WHOLE stack: it is kept as totalPrice and the unit
				-- price is derived. An ACTIVE commodity listing reports its buyoutAmount PER UNIT (a 328-unit listing
				-- reports 13 copper for each unit), so its total is quantity x that price.
				local amount = tonumber(info.buyoutAmount) or tonumber(info.buyoutPrice) or tonumber(info.bidAmount) or 0
				if amount < 0 then
					amount = 0
				end
				local qty = math.max(1, math.floor(tonumber(info.quantity) or tonumber(info.count) or 1))
				local maxStack = MaxStackFor(itemID)
				local isCommodity = keyInfo and keyInfo.isCommodity
				if isCommodity == nil then
					isCommodity = (tonumber(maxStack) or 1) > 1
				end
				local perUnit = saleStatus == 0 and isCommodity == true
				local totalPrice = perUnit and (amount * qty) or amount
				Agio.Log("debug", LOG, "owned.row", "Owned auction as the client reports it", {
					itemID = itemID, quantity = info.quantity, count = info.count, buyoutAmount = info.buyoutAmount,
					buyoutPrice = info.buyoutPrice, bidAmount = info.bidAmount, saleStatus = saleStatus,
					maxStack = maxStack, perUnit = perUnit,
				})
				out[#out + 1] = {
					id = info.auctionID,
					itemId = itemID,
					itemKey = key,
					name = name,
					quality = quality,
					qty = qty,
					totalPrice = totalPrice,
					unitPrice = perUnit and amount or math.floor(totalPrice / math.max(1, qty)),
					timeLeft = timeTxt,
					saleStatus = saleStatus,
					status = "unknown",
					maxStack = maxStack,
					link = info.itemLink or Api.GetItemLink(itemID),
				}
			end
		end
	end
	if #dropped > 0 then
		Agio.Log("warn", LOG, "owned.status.unknown", "Owned auctions with an unknown sale status were left out", {
			count = #dropped,
			statuses = table.concat(dropped, ",", 1, math.min(#dropped, 10)),
		})
	end
	Agio.Log("info", LOG, "owned.read", "Owned auctions read", {
		reported = reported,
		rows = #out,
		active = active,
		sold = sold,
		unread = unread,
		dropped = #dropped,
	})
	return out
end

-- Debounced ITEM_KEY_ITEM_INFO_RECEIVED so newly resolved browse items refresh without re-querying the Auction House.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, itemID)
		if Api.IsSecret(itemID) then return end
		local id = tonumber(itemID)
		if not id or id <= 0 then return end
		pendingItemInfo[id] = nil
		if itemInfoFlushScheduled then return end
		itemInfoFlushScheduled = true
		local function Flush()
			itemInfoFlushScheduled = false
			if Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit("ITEM_INFO_UPDATED")
			end
		end
		if _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(0.05, function()
				Agio.SafeCall(LOG, "itemInfo.flush", Flush)
			end)
		else
			Flush()
		end
	end)
end
