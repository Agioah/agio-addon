-- Agio.AH.Api: the one typed wrapper of the client's auction API (C_AuctionHouse), the item and bag reads the
-- auction code needs (C_Item, C_Container, ItemLocation) and Blizzard's AuctionHouseFrame. No other file of the
-- addon calls these client functions for the auction house. Every call is guarded (the function may be missing in
-- a client build) and runs under Agio.SafeCall, so a client error is logged and never propagates.
--
-- Return convention: a call with an effect returns `ok`; a read returns its value, or nil when it could not be read.
-- Rules (retry, busy state, refusals) do NOT live here: see AuctionGate and the services.
local Agio = _G.Agio or {}
_G.Agio = Agio

---@class TWAHApi
local Api = {}
Agio.AH = Agio.AH or {}
Agio.AH.Api = Api

local LOG = "ah.api"

local replicateHooked = false
local replicateOwn = false
local replicateListeners = {}

--- True when the player is on a trial, veteran trial or restricted account (Full Scan is refused by the server).
---@return boolean
function Api.IsLimitedAccount()
	local names = { "IsTrialAccount", "IsVeteranTrialAccount", "IsRestrictedAccount" }
	for i = 1, #names do
		local fn = _G[names[i]]
		if type(fn) == "function" then
			local ok, res = Agio.SafeCall(LOG, "limitedAccount." .. names[i], fn)
			if ok and res == true then
				return true
			end
		end
	end
	return false
end

--- Installs one secure hook on C_AuctionHouse.ReplicateItems and calls fn(own) after every request.
--- `own` is true only while Api.ReplicateItems is sending our own request. Never hooks twice.
---@param fn fun(own: boolean)
---@return boolean hooked
function Api.OnReplicateRequested(fn)
	if type(fn) ~= "function" then
		return false
	end
	local exists = false
	for i = 1, #replicateListeners do
		if replicateListeners[i] == fn then
			exists = true
			break
		end
	end
	if not exists then
		replicateListeners[#replicateListeners + 1] = fn
	end
	if replicateHooked then
		return true
	end
	if type(_G.hooksecurefunc) ~= "function" or not Api.Has("ReplicateItems") then
		return false
	end
	replicateHooked = true
	_G.hooksecurefunc(_G.C_AuctionHouse, "ReplicateItems", function()
		local own = replicateOwn
		for i = 1, #replicateListeners do
			Agio.SafeCall(LOG, "fullscan.replicate.listener", replicateListeners[i], own)
		end
	end)
	return true
end

---@param val any
---@return boolean
function Api.IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val) == true
end

-- WoW Forever (16001) auction durations: 2h=1, 8h=2, 24h=3.
local DURATION_TO_INDEX = { [2] = 1, [8] = 2, [24] = 3 }
local INDEX_TO_HOURS = { [1] = 2, [2] = 8, [3] = 24 }

---@param hours number
---@return integer
function Api.DurationToIndex(hours)
	return DURATION_TO_INDEX[tonumber(hours) or 8] or 2
end

---@param idx number
---@return integer
function Api.IndexToHours(idx)
	return INDEX_TO_HOURS[tonumber(idx) or 2] or 8
end

--- Canonical string of an item key ("i:<itemID>" or "i:<itemID>:<suffix>"), the key used by every table of the addon.
---@param itemKey table|number|string|nil
---@return string
function Api.KeyString(itemKey)
	if type(itemKey) == "table" then
		local id = tonumber(itemKey.itemID) or 0
		local suf = tonumber(itemKey.itemSuffix) or 0
		if suf ~= 0 then
			return "i:" .. tostring(id) .. ":" .. tostring(suf)
		end
		return "i:" .. tostring(id)
	end
	if type(itemKey) == "number" then
		return "i:" .. tostring(math.floor(itemKey))
	end
	return tostring(itemKey or "")
end

---@param name string
---@return boolean has True when C_AuctionHouse exists and carries that function.
function Api.Has(name)
	local ah = _G.C_AuctionHouse
	return type(ah) == "table" and type(ah[name]) == "function"
end

---@return boolean
function Api.IsAvailable()
	return type(_G.C_AuctionHouse) == "table"
end

--- False while the client's auction message system is throttled (a request sent then is dropped without an answer).
---@return boolean
function Api.IsMessageSystemReady()
	local ah = _G.C_AuctionHouse
	if type(ah) ~= "table" then
		return false
	end
	if type(ah.IsThrottledMessageSystemReady) == "function" then
		local ok, ready = Agio.SafeCall(LOG, "throttledReady", ah.IsThrottledMessageSystemReady)
		return ok and ready == true
	end
	return true
end

-- ---------------------------------------------------------------------------
-- The client's clock, timers, combat state and popups (read here, so the services never name the globals)
-- ---------------------------------------------------------------------------

--- The client clock in seconds (GetTime); nil when the client has none or cannot read it.
---@return number|nil
function Api.Now()
	local clock = _G.GetTime
	if type(clock) ~= "function" then
		return nil
	end
	return clock()
end

--- Runs fn after `seconds` on the client's timer (C_Timer.After). False when the client has no timer: the caller then
--- runs its work at once, as it did before.
---@param seconds number
---@param fn function
---@return boolean scheduled
function Api.After(seconds, fn)
	local timer = _G.C_Timer
	if type(timer) ~= "table" or type(timer.After) ~= "function" then
		return false
	end
	timer.After(seconds, fn)
	return true
end

--- True while the player is in combat lockdown (InCombatLockdown); false when the client cannot tell.
---@return boolean
function Api.InCombat()
	local lockdown = _G.InCombatLockdown
	return type(lockdown) == "function" and lockdown() == true
end

--- Hides one of the client's static popups by its name (StaticPopup_Hide); a missing call does nothing.
---@param which string the popup name, such as AUCTION_HOUSE_POST_ERROR
function Api.HideStaticPopup(which)
	local hide = _G.StaticPopup_Hide
	if type(hide) ~= "function" then
		return
	end
	Agio.SafeCall(LOG, "hidePopup", hide, which)
end

--- True when the client can locate an item in a bag slot (ItemLocation.CreateFromBagAndSlot exists).
---@return boolean
function Api.CanLocateBagItems()
	local location = _G.ItemLocation
	return type(location) == "table" and type(location.CreateFromBagAndSlot) == "function"
end

---@param name string C_AuctionHouse function name
---@param tag string log tag
---@param ... any
---@return boolean ok
---@return any value
local function Call(name, tag, ...)
	local ah = _G.C_AuctionHouse
	if type(ah) ~= "table" or type(ah[name]) ~= "function" then
		return false, nil
	end
	return Agio.SafeCall(LOG, tag, ah[name], ...)
end

-- ---------------------------------------------------------------------------
-- Session and Blizzard's frame
-- ---------------------------------------------------------------------------

function Api.CloseAuctionHouse()
	Call("CloseAuctionHouse", "closeAH")
end

--- Moves Blizzard's AuctionHouseFrame off screen WITHOUT calling :Hide(), so the server session stays open while
--- Agio's own window is active (the shared parking of the core: Agio.NativePanels.Park).
function Api.HideBlizzardFrame()
	if _G.AuctionHouseFrame and Agio.NativePanels then
		Agio.NativePanels.Park(_G.AuctionHouseFrame)
	end
end

--- Puts Blizzard's AuctionHouseFrame back where the game last placed it (the "WoW UI" button and every close), on its
--- Buy tab.
function Api.RestoreBlizzardFrame()
	local blizz = _G.AuctionHouseFrame
	if not (blizz and Agio.NativePanels and Agio.NativePanels.Unpark(blizz)) then
		return
	end
	local mode = _G.AuctionHouseFrameDisplayMode
	if mode and mode.Buy and type(blizz.SetDisplayMode) == "function" then
		Agio.SafeCall("ah", "blizzard.displayMode", blizz.SetDisplayMode, blizz, mode.Buy)
	end
end

-- ---------------------------------------------------------------------------
-- Items
-- ---------------------------------------------------------------------------

---@param itemID number
---@param itemLevel number|nil
---@param itemSuffix number|nil
---@return table itemKey
function Api.MakeItemKey(itemID, itemLevel, itemSuffix)
	local ok, key = Call("MakeItemKey", "makeItemKey", itemID, itemLevel or 0, itemSuffix or 0)
	if ok and type(key) == "table" then
		return key
	end
	return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0, battlePetSpeciesID = 0 }
end

---@param itemKey table
---@return ItemKeyInfo|nil
function Api.GetItemKeyInfo(itemKey)
	local ok, info = Call("GetItemKeyInfo", "itemKeyInfo", itemKey)
	if ok and type(info) == "table" then
		return info
	end
	return nil
end

--- Item link for GameTooltip:SetHyperlink. The 16001 API resolves a link from an ItemLocation, not from a bare itemID
--- (C_Item.GetItemLink(itemID) raises "Usage: ... (itemLocation)" and floods the log), so the location is tried first
--- and the id based reads are the only fallback: a miss is silent.
---@param itemID number|nil
---@param fallback string|nil
---@return string|nil
function Api.GetItemLink(itemID, fallback)
	local id = tonumber(itemID)
	if not (id and id > 0) then
		return fallback
	end
	local ok, link = Agio.SafeCall(LOG, "item.linkLocation", Agio.Client.GetItemLinkOf, id)
	if ok and type(link) == "string" and link ~= "" then
		return link
	end
	ok, link = Agio.SafeCall(LOG, "item.linkById", Agio.Client.GetItemLinkByID, id)
	if ok and type(link) == "string" and link ~= "" then
		return link
	end
	ok, link = Agio.SafeCall(LOG, "item.linkInfo", function()
		local _, itemLink = Agio.Client.GetItemInfo(id)
		return itemLink
	end)
	if ok and type(link) == "string" and link ~= "" then
		return link
	end
	return fallback
end

--- name, quality, icon of an item from the client's item cache (any part may be nil while it is not cached).
---@param itemID number
---@return string|nil name
---@return number|nil quality
---@return number|string|nil icon
function Api.GetItemDisplay(itemID)
	local name, quality, icon
	if Agio.Client.Has("GetItemInfo") then
		local ok, n, q, ic = Agio.SafeCall(LOG, "fallback.itemInfo", function()
			local itemName, _, itemQuality, _, _, _, _, _, _, itemTexture = Agio.Client.GetItemInfo(itemID)
			return itemName, itemQuality, itemTexture
		end)
		if ok then
			name, quality, icon = n, q, ic
		end
	end
	if not icon and Agio.Client.Has("GetItemInfoInstant") then
		local ok, instIcon = Agio.SafeCall(LOG, "fallback.itemInstant", function()
			return select(5, Agio.Client.GetItemInfoInstant(itemID))
		end)
		if ok and instIcon then
			icon = instIcon
		end
	end
	return name, quality, icon
end

--- Name and quality of an item from a link or an id (nil when not cached).
---@param linkOrID string|number
---@return string|nil name
---@return number|nil quality
function Api.GetItemNameQuality(linkOrID)
	if not Agio.Client.Has("GetItemInfo") then
		return nil, nil
	end
	local ok, n, _, q = Agio.SafeCall(LOG, "bagItemInfo", Agio.Client.GetItemInfo, linkOrID)
	if ok then
		return n, q
	end
	return nil, nil
end

-- ---------------------------------------------------------------------------
-- Queries (browse, one item, owned auctions)
-- ---------------------------------------------------------------------------

---@return number price sort order of the browse list
function Api.SortOrderPrice()
	return (_G.Enum and _G.Enum.AuctionHouseSortOrder and _G.Enum.AuctionHouseSortOrder.Price) or 0
end

---@return number name sort order of the browse list (by item name)
function Api.SortOrderName()
	return (_G.Enum and _G.Enum.AuctionHouseSortOrder and _G.Enum.AuctionHouseSortOrder.Name) or 1
end

---@return number buyout sort order of an item's offers
function Api.SortOrderBuyout()
	return (_G.Enum and _G.Enum.AuctionHouseSortOrder and _G.Enum.AuctionHouseSortOrder.Buyout) or 4
end

-- Every request that replaces or extends the client's browse results. The page reading of the scanner owns those results only
-- until another one goes out (Api.OnBrowseSent).
local BROWSE_REQUESTS = { "SendBrowseQuery", "SearchForItemKeys", "RequestMoreBrowseResults" }
local browseListeners = {}
local browseHookedOn = nil -- the C_AuctionHouse table that carries the hooks
local browseSending = false -- true while Agio itself sends one: the hooks report the requests of others only

local function NotifyBrowseSent(name, owner)
	for i = 1, #browseListeners do
		Agio.SafeCall(LOG, "browse.sent.listener", browseListeners[i], name, owner)
	end
end

local function SendBrowse(name, ctx, owner, ...)
	browseSending = true
	local ok = Call(name, ctx, ...)
	browseSending = false
	if ok then
		NotifyBrowseSent(name, owner or "agio")
	end
	return ok
end

--- Calls fn(request, owner) after every browse request the client took. `owner` is the one its sender gave, "agio" when it gave
--- none, and "other_addon" for a request that Agio did not send (secure hooks, installed once).
---@param fn fun(request: string, owner: string)
function Api.OnBrowseSent(fn)
	local known = false
	for i = 1, #browseListeners do
		known = known or browseListeners[i] == fn
	end
	if not known then
		browseListeners[#browseListeners + 1] = fn
	end
	if browseHookedOn == _G.C_AuctionHouse or type(_G.hooksecurefunc) ~= "function" then
		return
	end
	browseHookedOn = _G.C_AuctionHouse
	for i = 1, #BROWSE_REQUESTS do
		local name = BROWSE_REQUESTS[i]
		if Api.Has(name) then
			_G.hooksecurefunc(_G.C_AuctionHouse, name, function()
				if not browseSending then
					NotifyBrowseSent(name, "other_addon")
				end
			end)
		end
	end
end

---@param query AuctionHouseBrowseQuery
---@param owner string|nil who sends it (Api.OnBrowseSent)
---@return boolean ok
function Api.SendBrowseQuery(query, owner)
	return SendBrowse("SendBrowseQuery", "browse", owner, query)
end

---@param itemKey table
---@param sorts table[]
---@return boolean ok
function Api.SendSearchQuery(itemKey, sorts)
	return (Call("SendSearchQuery", "searchItem", itemKey, sorts, false))
end

--- One search for several item keys: the answer is the browse results (the minimum buyout of each item).
---@param itemKeys table[]
---@param sorts table[]
---@return boolean ok
function Api.SearchForItemKeys(itemKeys, sorts)
	return SendBrowse("SearchForItemKeys", "searchItemKeys", nil, itemKeys, sorts)
end

---@return BrowseResultInfo[]|nil
function Api.GetBrowseResults()
	local ok, raw = Call("GetBrowseResults", "getBrowseResults")
	if ok and type(raw) == "table" then
		return raw
	end
	return nil
end

---@return boolean
function Api.CanReadCommodityResults()
	return Api.Has("GetNumCommoditySearchResults") and Api.Has("GetCommoditySearchResultInfo")
end

---@return boolean
function Api.CanReadItemResults()
	return Api.Has("GetNumItemSearchResults") and Api.Has("GetItemSearchResultInfo")
end

---@param itemID number
---@return number|nil
function Api.GetNumCommoditySearchResults(itemID)
	local ok, n = Call("GetNumCommoditySearchResults", "numCommodity", itemID)
	if ok and type(n) == "number" then
		return n
	end
	return nil
end

---@param itemID number
---@param index number
---@return CommoditySearchResultInfo|nil
function Api.GetCommoditySearchResultInfo(itemID, index)
	local ok, r = Call("GetCommoditySearchResultInfo", "commodityInfo", itemID, index)
	if ok and type(r) == "table" then
		return r
	end
	return nil
end

---@param itemKey table
---@return number|nil
function Api.GetNumItemSearchResults(itemKey)
	local ok, n = Call("GetNumItemSearchResults", "numItem", itemKey)
	if ok and type(n) == "number" then
		return n
	end
	return nil
end

---@param itemKey table
---@param index number
---@return ItemSearchResultInfo|nil
function Api.GetItemSearchResultInfo(itemKey, index)
	local ok, r = Call("GetItemSearchResultInfo", "itemInfo", itemKey, index)
	if ok and type(r) == "table" then
		return r
	end
	return nil
end

--- Legacy (3.3.5a) list row: GetAuctionItemInfo("list", index). It carries no auctionID.
---@param index number
---@return { itemID: number|nil, quantity: number|nil, buyoutAmount: number|nil }|nil
function Api.GetLegacyListRow(index)
	if type(_G.GetAuctionItemInfo) ~= "function" then
		return nil
	end
	local ok, row = Agio.SafeCall(LOG, "liveLegacyRow", function()
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, legacyID = _G.GetAuctionItemInfo("list", index)
		return { itemID = tonumber(legacyID), quantity = tonumber(count), buyoutAmount = tonumber(buyout) }
	end)
	if ok and type(row) == "table" then
		return row
	end
	return nil
end

--- Which purchase and legacy entry points the client carries (logged once with the first item result).
---@return { placeBid: boolean, placeAuctionBid: boolean, legacyListInfo: boolean }
function Api.GetPurchaseCapabilities()
	return {
		placeBid = Api.Has("PlaceBid"),
		placeAuctionBid = type(_G.PlaceAuctionBid) == "function",
		legacyListInfo = type(_G.GetAuctionItemInfo) == "function",
	}
end

---@return boolean full True when the client holds every browse result (or cannot tell).
function Api.HasFullBrowseResults()
	if not Api.Has("HasFullBrowseResults") then
		return true
	end
	local ok, v = Call("HasFullBrowseResults", "browse.full")
	return (not ok) or v == true
end

--- Read-only: whether the client holds every result of the item search (no request). nil when the client cannot tell.
---@param itemKey table
---@return boolean|nil full
function Api.HasFullItemSearchResults(itemKey)
	if not Api.Has("HasFullItemSearchResults") then
		return nil
	end
	local ok, v = Call("HasFullItemSearchResults", "itemSearch.full", itemKey)
	if ok and type(v) == "boolean" then
		return v
	end
	return nil
end

--- Read-only: whether the client holds every result of the commodity search (no request). nil when the client cannot tell.
---@param itemID number
---@return boolean|nil full
function Api.HasFullCommoditySearchResults(itemID)
	if not Api.Has("HasFullCommoditySearchResults") then
		return nil
	end
	local ok, v = Call("HasFullCommoditySearchResults", "commoditySearch.full", itemID)
	if ok and type(v) == "boolean" then
		return v
	end
	return nil
end

--- Read-only: whether the client already holds results of the item search of this key (no request). The game's own Auction
--- House shows them at once; Agio paints them before its own search answers (Query.KnownOffers). nil when the client cannot tell.
---@param itemKey table
---@return boolean|nil has
function Api.HasSearchResults(itemKey)
	if not Api.Has("HasSearchResults") then
		return nil
	end
	local ok, v = Call("HasSearchResults", "itemSearch.has", itemKey)
	if ok and type(v) == "boolean" then
		return v
	end
	return nil
end

---@param owner string|nil who sends it (Api.OnBrowseSent)
---@return boolean ok
function Api.RequestMoreBrowseResults(owner)
	return SendBrowse("RequestMoreBrowseResults", "browse.more", owner)
end

-- Full Scan (replicate): the whole auction list in one download.

---@return boolean
function Api.CanReplicate()
	return Api.Has("ReplicateItems")
end

---@return boolean
function Api.CanReadReplicated()
	return Api.Has("GetNumReplicateItems") and Api.Has("GetReplicateItemInfo")
end

---@return boolean ok
function Api.ReplicateItems()
	replicateOwn = true
	local ok = Call("ReplicateItems", "fullscan.replicate")
	replicateOwn = false
	return ok == true
end

---@return number|nil
function Api.GetNumReplicateItems()
	local ok, n = Call("GetNumReplicateItems", "fullscan.numItems")
	if ok then
		return tonumber(n)
	end
	return nil
end

--- One row of the replicated list: the stack size, the whole-stack buyout and the item id.
---@param index number
---@return { count: number|nil, buyout: number|nil, itemID: number|nil }|nil
function Api.GetReplicateItemRow(index)
	-- WoW Forever/Retail GetReplicateItemInfo(0..total-1): 3 = count, 10 = buyoutPrice, 17 = itemID.
	local ok, c, bo, id = Agio.SafeCall(LOG, "fullscan.itemInfo", function()
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = _G.C_AuctionHouse.GetReplicateItemInfo(index)
		return count, buyout, itemID
	end)
	if ok then
		return { count = c, buyout = bo, itemID = id }
	end
	return nil
end

--- The seller of one row of the replicated list; nil for a name the client does not give or keeps secret. Read only for
--- the rows that need it, not for the whole list.
---@param index number
---@return string|nil owner
---@return string|nil ownerFullName
function Api.GetReplicateItemOwner(index)
	local ok, owner, ownerFull = Agio.SafeCall(LOG, "fullscan.itemOwner", function()
		local _, _, _, _, _, _, _, _, _, _, _, _, _, ownerName, ownerFullName = _G.C_AuctionHouse.GetReplicateItemInfo(index)
		return ownerName, ownerFullName
	end)
	if not ok then
		return nil, nil
	end
	local function Name(v)
		if Api.IsSecret(v) or type(v) ~= "string" or v == "" then
			return nil
		end
		return v
	end
	return Name(owner), Name(ownerFull)
end

--- The item link of one row of the replicated list, nil when the client does not give a readable one.
---@param index number
---@return string|nil
function Api.GetReplicateItemLink(index)
	local ok, link = Call("GetReplicateItemLink", "fullscan.itemLink", index)
	if ok and not Api.IsSecret(link) and type(link) == "string" then
		return link
	end
	return nil
end

-- The sort the client requires for the owned list: by time remaining, as the game's own window asks for it. Without the
-- client enum the list is asked for with no sort.
---@return table sorts the sort list of the owned query (empty without the client enum)
local function OwnedSorts()
	local enum = _G.Enum and _G.Enum.AuctionHouseSortOrder
	local order = enum and enum.TimeRemaining
	if order == nil then
		return {}
	end
	return { { sortOrder = order, reverseSort = false } }
end

function Api.QueryOwnedAuctions()
	return (Call("QueryOwnedAuctions", "queryOwned", OwnedSorts()))
end

---@return number|nil
function Api.GetNumOwnedAuctions()
	local ok, n = Call("GetNumOwnedAuctions", "numOwned")
	if ok then
		return tonumber(n)
	end
	return nil
end

---@param index number
---@return OwnedAuctionInfo|nil
function Api.GetOwnedAuctionInfo(index)
	local ok, info = Call("GetOwnedAuctionInfo", "ownedInfo", index)
	if ok and type(info) == "table" then
		return info
	end
	return nil
end

---@return boolean
function Api.CanReadOwnedAuctions()
	return Api.Has("GetNumOwnedAuctions") and Api.Has("GetOwnedAuctionInfo")
end

-- ---------------------------------------------------------------------------
-- Purchases
-- ---------------------------------------------------------------------------

---@param auctionID number
---@param amount number copper
---@return boolean ok
function Api.PlaceBid(auctionID, amount)
	return (Call("PlaceBid", "placeBid", auctionID, amount))
end

---@param itemID number
---@param quantity number
---@return boolean ok
function Api.StartCommoditiesPurchase(itemID, quantity)
	return (Call("StartCommoditiesPurchase", "startCommodity", itemID, quantity))
end

--- The trailing nil is mandatory on Forever/Retail for multi-quantity commodity purchases.
---@param itemID number
---@param quantity number
---@return boolean ok
function Api.ConfirmCommoditiesPurchase(itemID, quantity)
	return (Call("ConfirmCommoditiesPurchase", "confirmCommodity", itemID, quantity, nil))
end

-- ---------------------------------------------------------------------------
-- Posting and cancelling
-- ---------------------------------------------------------------------------

---@param auctionID number
---@return boolean ok
function Api.CancelAuction(auctionID)
	return (Call("CancelAuction", "cancelAuction", auctionID))
end

--- Cancels the commodity purchase the client holds for the player (StartCommoditiesPurchase, not confirmed yet). The
--- call is guarded: a client without the function returns false and nothing is called.
---@return boolean ok
function Api.CancelCommoditiesPurchase()
	return (Call("CancelCommoditiesPurchase", "cancelCommoditiesPurchase"))
end

---@param itemID number
---@param durationIndex number
---@param quantity number
---@return number|nil copper
function Api.CalculateCommodityDeposit(itemID, durationIndex, quantity)
	local ok, dep = Call("CalculateCommodityDeposit", "calcCommDeposit", itemID, durationIndex, quantity)
	if ok and type(dep) == "number" then
		return dep
	end
	return nil
end

---@param itemLocation table
---@param durationIndex number
---@param quantity number
---@return number|nil copper
function Api.CalculateItemDeposit(itemLocation, durationIndex, quantity)
	local ok, dep = Call("CalculateItemDeposit", "calcItemDeposit", itemLocation, durationIndex, quantity)
	if ok and type(dep) == "number" then
		return dep
	end
	return nil
end

---@param itemLocation table
---@return number|nil status Enum.ItemCommodityStatus value
function Api.GetItemCommodityStatus(itemLocation)
	local ok, st = Call("GetItemCommodityStatus", "commodityStatus", itemLocation)
	if ok then
		return st
	end
	return nil
end

---@return number|nil
function Api.CommodityStatusValue()
	return _G.Enum and _G.Enum.ItemCommodityStatus and _G.Enum.ItemCommodityStatus.Commodity
end

---@param itemLocation table
---@return boolean
function Api.IsSellItemValid(itemLocation)
	local ok, res = Call("IsSellItemValid", "isSellValid", itemLocation, false)
	return ok and res == true
end

--- The client returns needsConfirmation: true when it holds the posting until the player accepts the
--- AUCTION_HOUSE_POST_WARNING popup. The posting is then NOT done: it goes on with Api.ConfirmPostCommodity, with the same
--- arguments, from a click of the player (Blizzard's own frame does the same; the posting itself is Agio_AH's).
---@param itemLocation table
---@param durationIndex number
---@param quantity number
---@param unitPrice number copper, a whole multiple of 100 for a commodity
---@return boolean ok the call went through
---@return boolean needsConfirmation the client holds the posting for the player's confirmation
function Api.PostCommodity(itemLocation, durationIndex, quantity, unitPrice)
	local ok, needs = Call("PostCommodity", "postCommodity", itemLocation, durationIndex, quantity, unitPrice)
	return ok, (ok and needs) and true or false
end

--- PostItem(item, duration, quantity, bid, buyout): Agio posts buyout only (no bid). Same needsConfirmation as
--- Api.PostCommodity, confirmed by Api.ConfirmPostItem.
---@param itemLocation table
---@param durationIndex number
---@param quantity number
---@param buyout number copper
---@return boolean ok the call went through
---@return boolean needsConfirmation the client holds the posting for the player's confirmation
function Api.PostItem(itemLocation, durationIndex, quantity, buyout)
	local ok, needs = Call("PostItem", "postItem", itemLocation, durationIndex, quantity, nil, buyout)
	return ok, (ok and needs) and true or false
end

--- Accepts a commodity posting the client held for confirmation (the same arguments as Api.PostCommodity). Must come from
--- a hardware click of the player: it is called only from the confirmation modal's Confirmar.
---@param itemLocation table
---@param durationIndex number
---@param quantity number
---@param unitPrice number copper
---@return boolean ok
function Api.ConfirmPostCommodity(itemLocation, durationIndex, quantity, unitPrice)
	return (Call("ConfirmPostCommodity", "confirmPostCommodity", itemLocation, durationIndex, quantity, unitPrice))
end

--- Accepts an item posting the client held for confirmation (the same arguments as Api.PostItem, bid nil).
---@param itemLocation table
---@param durationIndex number
---@param quantity number
---@param buyout number copper
---@return boolean ok
function Api.ConfirmPostItem(itemLocation, durationIndex, quantity, buyout)
	return (Call("ConfirmPostItem", "confirmPostItem", itemLocation, durationIndex, quantity, nil, buyout))
end

--- True when the client takes copper in commodity unit prices (C_AuctionHouse.SupportsCopperValues). False when the function
--- is missing or says no: then a commodity price must be whole silver (the posting price rule is Agio_AH's).
---@return boolean
function Api.SupportsCopperValues()
	local ok, supported = Call("SupportsCopperValues", "supportsCopper")
	return ok and supported == true
end

--- The most units the client lets one posting of this location carry (the commodity total across the bags, or the
--- item's count). nil when the client does not report it (the function is missing or returned no number).
---@param itemLocation table
---@return integer|nil
function Api.GetAvailablePostCount(itemLocation)
	local ok, count = Call("GetAvailablePostCount", "availablePostCount", itemLocation)
	if ok and type(count) == "number" and count == count then
		return math.floor(count)
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Bags
-- ---------------------------------------------------------------------------

---@return boolean
function Api.CanReadBags()
	local cont = _G.C_Container
	return type(cont) == "table" and type(cont.GetContainerNumSlots) == "function" and _G.ItemLocation ~= nil
end

---@return number lastBag highest bag index to scan (backpack, bags and the reagent bag)
function Api.LastBagIndex()
	return Agio.Client.LastBagIndex(_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4)
end

---@param bag number
---@return number
function Api.GetContainerNumSlots(bag)
	local cont = _G.C_Container
	if type(cont) ~= "table" or type(cont.GetContainerNumSlots) ~= "function" then
		return 0
	end
	return cont.GetContainerNumSlots(bag) or 0
end

---@param bag number
---@param slot number
---@return ContainerItemInfo|nil
function Api.GetContainerItemInfo(bag, slot)
	local cont = _G.C_Container
	if type(cont) ~= "table" or type(cont.GetContainerItemInfo) ~= "function" then
		return nil
	end
	local ok, info = Agio.SafeCall(LOG, "bagInfo", cont.GetContainerItemInfo, bag, slot)
	if ok and type(info) == "table" then
		return info
	end
	return nil
end

---@param bag number
---@param slot number
---@return table|nil itemLocation
function Api.ItemLocationFromBagSlot(bag, slot)
	if not _G.ItemLocation or type(_G.ItemLocation.CreateFromBagAndSlot) ~= "function" then
		return nil
	end
	return _G.ItemLocation:CreateFromBagAndSlot(bag, slot)
end
