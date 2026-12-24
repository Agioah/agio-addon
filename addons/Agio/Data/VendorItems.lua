local Agio = _G.Agio or {}
_G.Agio = Agio

-- Items that NPC vendors really sell, and what one unit costs.
--
-- Why this exists: the Forever-AH data dump carried a "vendorBuy" for ~95% of all items, but that number is the
-- item's nominal buy price, not proof that any NPC sells it (copper bars, herbs and cloth all have one and no
-- vendor stocks them). Treating it as "an NPC sells this" made crafts look cheaper than they are. The only
-- sources of truth are:
--   1. STATIC: the vendor-sold tradeskill materials (mostly secondary components: thread, flux, vials, dyes,
--      spices, ...). Items: LibPeriodicTable-3.1 Tradeskill.Mat.BySource.Vendor (LGPL-2.1), prices: wago.tools
--      ItemSparse BuyPrice / VendorStackCount (wow_classic_beta 1.60.1.70959), via cjber/skillup-forever
--      (GPL-3.0-or-later), see docs/third-party-notices.md.
--   2. LEARNED: every merchant window the player opens is read (MERCHANT_SHOW / MERCHANT_UPDATE) and each
--      item sold for plain gold is stored in AgioDB.vendorSold with its unit price. This is what the
--      WoW Forever vendors really stock.
local VendorItems = {}
Agio.VendorItems = VendorItems

-- [itemID] = copper per unit
local STATIC = {
	[159] = 5, -- Refreshing Spring Water
	[1179] = 25, -- Ice Cold Milk
	[2320] = 10, -- Coarse Thread
	[2321] = 100, -- Fine Thread
	[2324] = 25, -- Bleach
	[2325] = 1000, -- Black Dye
	[2596] = 120, -- Skin of Dwarven Stout
	[2604] = 50, -- Red Dye
	[2605] = 100, -- Green Dye
	[2678] = 2, -- Mild Spices
	[2692] = 40, -- Hot Spices
	[2880] = 100, -- Weak Flux
	[2894] = 50, -- Rhapsody Malt
	[2928] = 20, -- Dust of Decay
	[2930] = 50, -- Essence of Pain
	[3371] = 4, -- Empty Vial
	[3372] = 40, -- Leaded Vial
	[3466] = 2000, -- Strong Flux
	[3713] = 160, -- Soothing Spices
	[3857] = 500, -- Coal
	[4289] = 50, -- Salt
	[4291] = 500, -- Silken Thread
	[4340] = 350, -- Gray Dye
	[4341] = 500, -- Yellow Dye
	[4342] = 2500, -- Purple Dye
	[4400] = 2000, -- Heavy Stock
	[4470] = 38, -- Simple Wood
	[4536] = 5, -- Shiny Red Apple
	[5173] = 100, -- Deathweed
	[6260] = 50, -- Blue Dye
	[6261] = 1000, -- Orange Dye
	[6530] = 100, -- Nightcrawlers
	[8150] = 1000, -- Deeprock Salt
	[8343] = 2000, -- Heavy Silken Thread
	[8923] = 200, -- Essence of Agony
	[8924] = 100, -- Dust of Deterioration
	[8925] = 500, -- Crystal Vial
	[10290] = 2500, -- Pink Dye
	[10647] = 2000, -- Engineer's Ink
	[10648] = 500, -- Blank Parchment
	[11291] = 4500, -- Star Wood
	[14341] = 5000, -- Rune Thread
	[15409] = 4000, -- Refined Deeprock Salt
	[17020] = 1000, -- Arcane Powder
	[17034] = 200, -- Maple Seed
	[17035] = 400, -- Stranglethorn Seed
	[17194] = 2, -- Holiday Spices
	[17196] = 50, -- Holiday Spirits
	[18256] = 6000, -- Imbued Vial
	[18567] = 150000, -- Elemental Flux
}

local MAX_LEARNED = 3000
local SCAN_DEBOUNCE_SEC = 0.5

local function Learned()
	if not Agio.db and Agio.Config and Agio.Config.Init then
		Agio.Config.Init()
	end
	if type(Agio.db) ~= "table" then
		return {}
	end
	if type(Agio.db.vendorSold) ~= "table" then
		Agio.db.vendorSold = {}
	end
	return Agio.db.vendorSold
end

local function ItemIdOf(itemKey)
	if type(itemKey) == "number" then
		return math.floor(itemKey)
	end
	if type(itemKey) == "string" then
		local id = itemKey:match("^i:(%d+)") or itemKey:match("item:(%d+)")
		return id and tonumber(id) or nil
	end
	return nil
end

--- Copper an NPC charges for one unit of the item, or nil when no NPC is known to sell it.
---@param itemKey number|string  item id or "i:<id>" key
---@return number|nil
function VendorItems.GetBuyPrice(itemKey)
	local id = ItemIdOf(itemKey)
	if not id or id <= 0 then
		return nil
	end
	local learned = Learned()[id]
	if type(learned) == "number" and learned > 0 then
		return learned
	end
	local static = STATIC[id]
	if static and static > 0 then
		return static
	end
	return nil
end

---@param itemKey number|string
---@return boolean
function VendorItems.IsSold(itemKey)
	return VendorItems.GetBuyPrice(itemKey) ~= nil
end

---@return boolean
function VendorItems.IsLearned(itemKey)
	local id = ItemIdOf(itemKey)
	return id ~= nil and type(Learned()[id]) == "number"
end

--- Records one merchant entry. Items bought with tokens/honor (extendedCost) or free ones are ignored.
---@param itemID number
---@param price number|nil  copper for `quantity` units; a missing or non-positive one stores nothing
---@param quantity number|nil
---@param extendedCost boolean|nil
---@return boolean stored
function VendorItems.Record(itemID, price, quantity, extendedCost)
	local id = tonumber(itemID)
	local total = tonumber(price)
	if not id or id <= 0 or not total or total <= 0 or extendedCost == true then
		return false
	end
	local unit = math.max(1, math.floor(total / math.max(1, tonumber(quantity) or 1)))
	local store = Learned()
	if store[id] == nil then
		local n = 0
		for _ in pairs(store) do
			n = n + 1
			if n >= MAX_LEARNED then
				return false
			end
		end
	end
	store[id] = unit
	return true
end

local function MerchantEntry(index)
	if _G.C_MerchantFrame and type(_G.C_MerchantFrame.GetItemInfo) == "function" then
		local ok, info = Agio.SafeCall("vendor", "merchant.info", _G.C_MerchantFrame.GetItemInfo, index)
		if ok and type(info) == "table" then
			local link = (type(_G.GetMerchantItemLink) == "function") and select(2, Agio.SafeCall("vendor", "merchant.link", _G.GetMerchantItemLink, index)) or nil
			return ItemIdOf(link), info.price, info.stackCount, info.hasExtendedCost
		end
	end
	if type(_G.GetMerchantItemInfo) == "function" then
		-- pcall keeps every return value (SafeCall only forwards the first three): extendedCost is the 7th.
		local res = { pcall(_G.GetMerchantItemInfo, index) }
		if not res[1] then
			Agio.Log("warn", "vendor", "merchant.info.failed", "Merchant entry could not be read; the entry is skipped", {
				index = index,
				error = tostring(res[2]),
			})
			return nil
		end
		local price, quantity, extendedCost = res[4], res[5], res[8]
		local link = (type(_G.GetMerchantItemLink) == "function") and select(2, Agio.SafeCall("vendor", "merchant.link", _G.GetMerchantItemLink, index)) or nil
		return ItemIdOf(link), price, quantity, extendedCost and true or false
	end
	return nil
end

--- Reads the open merchant window. Returns the number of entries stored.
---@return number
function VendorItems.ScanMerchant()
	if type(_G.GetMerchantNumItems) ~= "function" then
		return 0
	end
	local okN, n = Agio.SafeCall("vendor", "merchant.count", _G.GetMerchantNumItems)
	n = (okN and tonumber(n)) or 0
	local stored = 0
	for i = 1, n do
		local id, price, qty, ext = MerchantEntry(i)
		if id and VendorItems.Record(id, price, qty, ext) then
			stored = stored + 1
		end
	end
	Agio.Log("info", "vendor", "merchant.scan", "Merchant window read", { entries = n, stored = stored })
	return stored
end

local scanQueued = false
local function QueueScan()
	if scanQueued then
		return
	end
	scanQueued = true
	local function Run()
		scanQueued = false
		Agio.SafeCall("vendor", "merchant.scan.run", VendorItems.ScanMerchant)
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(SCAN_DEBOUNCE_SEC, Run)
	else
		Run()
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("MERCHANT_SHOW", QueueScan)
	Agio.Events.RegisterWoWEvent("MERCHANT_UPDATE", QueueScan)
end

return VendorItems
