local Agio = _G.Agio or {}
_G.Agio = Agio

local Contracts = {}
Agio.Contracts = Contracts

local DEFAULT_ICON = 134400
local SECONDS_PER_DAY = 86400

-- Canonical internal event names emitted via Agio.Events.
Contracts.EVENTS = {
	ACCOUNTING_UPDATED = "ACCOUNTING_UPDATED",
	FULL_SCAN_STATE = "FULL_SCAN_STATE",
	FULL_SCAN_FINISHED = "FULL_SCAN_FINISHED",
	OFFER_COLUMNS_CHANGED = "OFFER_COLUMNS_CHANGED",
	AH_LAYOUT_RESET = "AH_LAYOUT_RESET",
	ITEM_INFO_UPDATED = "ITEM_INFO_UPDATED",
	-- One item's name, icon and quality became readable (ItemInfo; payload: itemID).
	ITEM_INFO_LOADED = "ITEM_INFO_LOADED",
	FARM_SESSION_CHANGED = "FARM_SESSION_CHANGED",
	-- One complete record of a loot event of the player (Agio_Farm/Core/LootFeed.lua; payload: the record table described there).
	LOOT_RECORDED = "LOOT_RECORDED",
	PROFESSION_REAGENTS_SEARCH = "PROFESSION_REAGENTS_SEARCH",
	CONFIG_CHANGED = "CONFIG_CHANGED",
	-- The Mailbox page of the configuration changed the market alt, an ignored suggestion or the saved data (no payload).
	MAIL_SETTINGS_CHANGED = "MAIL_SETTINGS_CHANGED",
	INVENTORY_CHANGED = "INVENTORY_CHANGED",
	LOG_ADDED = "LOG_ADDED",
	DISENCHANT_RECORDED = "DISENCHANT_RECORDED",
	DISENCHANT_CLEARED = "DISENCHANT_CLEARED",
	-- The last known price of one or more items in one house changed (Core/HouseLatest.lua Notify; payload
	-- { house, keys, source, at }: keys are "i:<id>" or nil for every item of the house).
	HOUSE_PRICES_UPDATED = "HOUSE_PRICES_UPDATED",
	-- One Agio Sync table was published to the pricebook registry (Core/Pricebook.lua Set; payload { kind }: "active",
	-- "status", "extras", "history" or "houses"). The caches of the market provider refresh on it.
	PRICEBOOK_PUBLISHED = "PRICEBOOK_PUBLISHED",
	-- The presence of Agio Sync flipped (Core/Sync.lua; payload { present, reason }: reason is "fresh", "no_status",
	-- "error", "no_data", "no_clock" or "stale"). Fired only when the presence changes, never on the first check.
	SYNC_STATE_CHANGED = "SYNC_STATE_CHANGED",
	-- The language of the texts changed (the uiLanguage preference, or the client language under "auto"); emitted once per
	-- real change, after CONFIG_CHANGED (Core/Config.lua). Payload: the new language, "es" or "en". The texts on screen are
	-- re-resolved by Agio.Theme.Text (RefreshLanguage).
	LANGUAGE_CHANGED = "LANGUAGE_CHANGED",
	-- The server confirmed a purchase of the Auction House (payload { itemKey, name, qty, totalCopper }).
	AH_BUY_COMPLETED = "AH_BUY_COMPLETED",
	-- The server confirmed a posting (payload { itemKey, name, qty, unitPrice, deposit }).
	AH_AUCTION_POSTED = "AH_AUCTION_POSTED",
	-- The server confirmed a cancellation (payload { itemKey, name, qty, unitPrice }).
	AH_AUCTION_CANCELLED = "AH_AUCTION_CANCELLED",
	-- The mail FSM is about to take mail at this inbox index (payload: the index). Read before the client's call, while the
	-- mail is still at its index.
	MAIL_TAKE_CAPTURE = "MAIL_TAKE_CAPTURE",
	-- The mail FSM brackets a client call that takes mail (no payload): the client's take hooks are muted between the two.
	MAIL_CLIENT_CALL_BEGIN = "MAIL_CLIENT_CALL_BEGIN",
	MAIL_CLIENT_CALL_END = "MAIL_CLIENT_CALL_END",
	-- A character was forgotten (payload: its accounting key, "Name-realm"; only the key the accounting stores use).
	CHARACTER_FORGOTTEN = "CHARACTER_FORGOTTEN",
	-- Bag-level item protection (lock) state changed in an external bag addon (no payload).
	BAG_LOCK_CHANGED = "BAG_LOCK_CHANGED",
}

local function CleanNumber(val)
	local n = tonumber(val)
	if not n or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	return n
end

-- Normalizes an item descriptor into a canonical UI/domain item contract.
---@param raw table|nil
---@return table
function Contracts.MakeItem(raw)
	if type(raw) ~= "table" then
		raw = {}
	end
	local ik = Agio.ItemKey
	local source = raw.itemKey or raw.key or raw.id
	local id = ik and ik.ToID(source) or nil
	local key = ik and ik.Normalize(source) or nil
	local icon = (raw.icon and raw.icon ~= 0 and raw.icon ~= "") and raw.icon or DEFAULT_ICON
	local name = ik and ik.GetName(key or id, raw.name) or tostring(raw.name or (ik and ik.GenericLabel()) or "")

	return {
		id = id,
		key = key,
		itemKey = raw.itemKey or (id and { itemID = id } or nil),
		name = name,
		quality = tonumber(raw.quality) or 1,
		icon = icon,
		isCommodity = raw.isCommodity == true,
		pendingInfo = raw.pendingInfo == true,
		minPrice = tonumber(raw.minPrice) or 0,
		totalQuantity = tonumber(raw.totalQuantity) or 0,
		-- maxStack == 1 marks a non-stackable item (weapon, armor, recipe, pet, mount, bag).
		maxStack = tonumber(raw.maxStack),
		link = raw.link,
	}
end

-- Normalizes an auction search offer (commodity or non-commodity) into a canonical offer contract.
---@param raw table|nil
---@return table
function Contracts.MakeOffer(raw)
	if type(raw) ~= "table" then
		raw = {}
	end
	local ik = Agio.ItemKey
	local source = raw.itemKey or raw.key or raw.itemID
	local itemID = (ik and ik.ToID(source)) or tonumber(raw.itemID)
	local key = ik and ik.Normalize(source) or nil
	local maxTotalCost = CleanNumber(raw.maxTotalCost)
	if maxTotalCost and maxTotalCost <= 0 then
		maxTotalCost = nil
	end

	return {
		id = raw.id,
		auctionID = raw.auctionID,
		itemID = itemID,
		key = key,
		-- The client's own item key table: the live-row read at purchase time needs it as a table
		-- (`key` above is only the normalized string).
		itemKey = (type(raw.itemKey) == "table") and raw.itemKey or nil,
		price = math.max(0, math.floor(tonumber(raw.price) or 0)),
		unitPrice = tonumber(raw.unitPrice),
		minBid = tonumber(raw.minBid),
		hasBuyout = raw.hasBuyout == true,
		searchIndex = tonumber(raw.searchIndex),
		qty = math.max(1, math.floor(tonumber(raw.qty) or 1)),
		ownerCount = tonumber(raw.ownerCount) or 0,
		isMine = raw.isMine == true,
		mineQty = tonumber(raw.mineQty) or 0,
		isCommodity = raw.isCommodity == true,
		seller = raw.seller,
		isMarket = raw.isMarket == true,
		isFlipSweep = raw.isFlipSweep == true,
		isSniper = raw.isSniper == true,
		isSellTab = raw.isSellTab == true,
		maxTotalCost = maxTotalCost,
		maxStack = tonumber(raw.maxStack),
		-- The item variant of an item search row ("level:suffix"), nil when not read (see AuctionQueryService).
		variant = type(raw.variant) == "string" and raw.variant or nil,
	}
end

-- Normalizes a chart point of the price mode ({ day, label, lowest, market, longTerm }).
---@param raw table|nil
---@return table
function Contracts.MakePricePoint(raw)
	if type(raw) ~= "table" then
		raw = {}
	end
	return {
		day = CleanNumber(raw.day),
		label = raw.label ~= nil and tostring(raw.label) or nil,
		lowest = CleanNumber(raw.lowest),
		typical = CleanNumber(raw.typical),
		longTerm = CleanNumber(raw.longTerm),
	}
end

-- Normalizes an accounting ledger entry into a canonical persistent record.
---@param raw table|nil
---@return table
function Contracts.MakeLedgerEntry(raw)
	if type(raw) ~= "table" then
		raw = {}
	end
	local ik = Agio.ItemKey
	local hasKey = raw.itemKey ~= nil and raw.itemKey ~= ""
	local normKey = (ik and hasKey) and ik.NormalizeAccounting(raw.itemKey) or nil
	local itemKey = normKey or ""
	local name = ik and ik.GetName(normKey or raw.itemKey, raw.name) or tostring(raw.name or itemKey)

	local qty = math.max(1, math.floor(tonumber(raw.qty) or 1))
	local unitPrice = math.max(0, math.floor(tonumber(raw.unitPrice) or 0))
	local totalRaw = tonumber(raw.total)
	local total = math.max(0, math.floor(totalRaw or (unitPrice * qty)))
	local deposit = math.max(0, math.floor(tonumber(raw.deposit) or 0))
	local ts = math.max(0, math.floor(tonumber(raw.ts) or 0))
	local day = math.max(0, math.floor(tonumber(raw.day) or math.floor(ts / SECONDS_PER_DAY)))
	local kind = (type(raw.kind) == "string" and raw.kind ~= "") and raw.kind or "unknown"
	local char = (type(raw.char) == "string" and raw.char ~= "") and raw.char or "Player-Realm"

	return {
		ts = ts,
		day = day,
		char = char,
		kind = kind,
		itemKey = itemKey,
		name = name,
		qty = qty,
		unitPrice = unitPrice,
		total = total,
		deposit = deposit,
	}
end

-- Canonical character identity and mail reachability. The implementation lives in Agio.Characters;
-- these wrappers are the public contract used by the feature modules.
---@param target string|table|nil
---@param me table|nil
---@return boolean
function Contracts.IsSelfCharacter(target, me)
	local chars = Agio.Characters
	return (chars and chars.IsSelf) and chars.IsSelf(target, me) or false
end

---@param target string|table|nil
---@param opts table|nil
---@return boolean, string|nil
function Contracts.CanMailCharacter(target, opts)
	local chars = Agio.Characters
	if chars and chars.CanMailTo then
		return chars.CanMailTo(target, opts)
	end
	return false, "no_data"
end
