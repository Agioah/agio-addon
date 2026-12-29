local Agio = _G.Agio or {}
_G.Agio = Agio

local ItemTooltip = {}
Agio.MODULES.ItemTooltip = ItemTooltip

-- Weak-keyed deduplication set per tooltip instance, cleared on OnTooltipCleared.
local seen = setmetatable({}, { __mode = "k" })
local hookedClear = setmetatable({}, { __mode = "k" })

---@param val any
---@return boolean
local function IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val)
end

---@param tooltip table
---@return boolean
local function IsAllowedTooltip(tooltip)
	if not tooltip then
		return false
	end
	return tooltip == _G.GameTooltip or tooltip == _G.ItemRefTooltip
end

---@param tooltip table
local function HookClearOnce(tooltip)
	if hookedClear[tooltip] or not tooltip.HookScript then
		return
	end
	hookedClear[tooltip] = true
	-- Never wrap GameTooltip.Hide (breaks GameTooltip_Hide on engine 1.60).
	Agio.SafeCall("tooltips", "hook.cleared", tooltip.HookScript, tooltip, "OnTooltipCleared", function(self)
		seen[self] = nil
	end)
end

---@param tooltip table
---@param data table|nil
---@return number|nil
local function ExtractItemId(tooltip, data)
	if type(data) == "table" and data.id and not IsSecret(data.id) and type(data.id) == "number" then
		return data.id
	end
	if tooltip.GetItem then
		local ok, _, link = Agio.SafeCall("tooltips", "tooltip.getItem", tooltip.GetItem, tooltip)
		if ok and type(link) == "string" and not IsSecret(link) then
			local id = link:match("item:(%d+)")
			if id then
				return tonumber(id)
			end
		end
	end
	return nil
end

---@param val any
---@return number|nil
local function SafePositive(val)
	if IsSecret(val) or type(val) ~= "number" or val <= 0 then
		return nil
	end
	return val
end

---@param lines table[]
---@param left string
---@param right string
---@param lr number|nil
---@param lg number|nil
---@param lb number|nil
---@param rr number|nil
---@param rg number|nil
---@param rb number|nil
local function AddLineEntry(lines, left, right, lr, lg, lb, rr, rg, rb)
	lines[#lines + 1] = {
		left = left,
		right = right,
		lr = lr,
		lg = lg,
		lb = lb,
		rr = rr,
		rg = rg,
		rb = rb,
	}
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tooltip", {
		tip_market = { es = "Precio de mercado", en = "Market price" },
		tip_min_today = { es = "Mínimo hoy en subasta", en = "Today's AH low" },
		tip_demand = { es = "Demanda", en = "Demand" },
		tip_stock = { es = "Stock en cuenta", en = "Stock on account" },
		tip_market_stock = { es = "Stock en subasta", en = "AH stock" },
		tip_vendor_sell = { es = "Venta a NPC", en = "Sell to vendor" },
		tip_units = { es = "u.", en = "pcs." },
		tip_disenchant = { es = "Desencantar", en = "Disenchant" },
		tip_disenchant_skill = { es = "Encantamiento", en = "Enchanting" },
	})
end

---@param key string
---@return string
local function TipText(key)
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("tooltip", key)
	end
	return key
end

-- The value of a line that has nothing to show (no price, no demand, no units, nothing captured yet).
local DASH = "—"

-- Client adapter of this module: the Shift read. The tooltip is never redrawn by Agio: the lines are built in the
-- TooltipDataProcessor post-call, which the client runs each time it sets the tooltip itself (a new hover, or a modifier
-- change for item comparison). Forcing a redraw from addon code makes the tooltip flicker and can taint the client's
-- refresh state (SkillUpForever, UI/Tooltip.lua, documents the same failure), so the values follow the client's next render.
local Client = {}

-- Shift is read when the post-call builds the lines (the client's standard IsShiftKeyDown global). Shift held with
-- bag units turns the market, minimum and vendor values into totals (see BuildLines).
function Client.ShiftDown()
	return type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() == true
end

local DEFAULT_LINE_ORDER = {
	"typical",
	"lowest",
	"demand",
	"stock",
	"marketStock",
	"vendorSell",
	"disenchant",
}

-- The account stock of an item (Agio.Inventory, account scope): the units with their unit suffix, or DASH when the
-- account has no units (or nothing was captured yet). The tooltip never states notes about the sources.
---@param itemKey string
---@return string
local function ReadStock(itemKey)
	local count = Agio.Inventory.GetCount(itemKey, { scope = "account" })
	if count and count > 0 then
		return tostring(count) .. " " .. TipText("tip_units")
	end
	return DASH
end

-- The market stock of an item (total units listed in the last recent full scan, through Agio.PriceEngine.GetMarketStock):
-- the units with their unit suffix, or DASH when there is no recent scan.
---@param pe table|nil
---@param itemKey string
---@return string
local function ReadMarketStock(pe, itemKey)
	local units = pe and pe.GetMarketStock and pe.GetMarketStock(itemKey) or nil
	if units and units > 0 then
		return tostring(units) .. " " .. TipText("tip_units")
	end
	return DASH
end

-- The units of an item in the bags of the logged-in character (Agio.Inventory, character scope, bags source only): not the
-- bank, the mail, the auction house, other characters or the account. 0 when the client gives no count.
---@param itemKey string
---@return number
local function BagUnits(itemKey)
	return Agio.Inventory.GetCount(itemKey, { scope = "character", sources = { "bags" } }) or 0
end

-- The disenchant line, in the game's own tooltip style: a gold title, "Desencantar (Encantamiento N)", with the expected
-- value on its right. The requirement turns red when the player knows Enchanting and is below it.
local TITLE = { 1, 0.82, 0 }
local SKILL_SHORT_CODE = "|cffff4040"

---@param skill table|nil { required, player } from Disenchant.Describe
---@return string
local function TitleText(skill)
	local label = TipText("tip_disenchant")
	if not skill then
		return label
	end
	local requirement = TipText("tip_disenchant_skill") .. " " .. tostring(skill.required)
	if skill.player ~= nil and skill.player < skill.required then
		requirement = SKILL_SHORT_CODE .. requirement .. "|r"
	end
	return label .. " (" .. requirement .. ")"
end

---@param itemId number
---@param onlyDisenchant boolean|nil true: only the disenchant line is built
---@return table[]
function ItemTooltip.BuildLines(itemId, onlyDisenchant)
	if IsSecret(itemId) or type(itemId) ~= "number" or itemId <= 0 then
		return {}
	end

	local itemKey = "i:" .. tostring(itemId)
	local PE = Agio.PriceEngine
	-- The market row is the market value only (GetReference market, tag "typical"); the minimum row is the latest lowest
	-- (GetReference, tag "lowest"). A value of the other tag is never shown in its row.
	local marketCopper, _, marketTag = PE.GetReference(itemKey, { market = true })
	local market = marketTag == "typical" and SafePositive(marketCopper) or nil
	local salesPerDay = PE and PE.GetDemand and PE.GetDemand(itemKey) or nil
	-- The demand line is always shown: without a demand (nil or zero) its value is the dash.
	local demandText = PE and PE.FormatDemandDaily(salesPerDay) or DASH
	local vendorSell = PE and PE.GetVendorInfo and SafePositive(PE.GetVendorInfo(itemKey).sell) or nil
	local cfgGet = Agio.Config and Agio.Config.Get
	local lines = {}

	local lowestCopper, _, lowestTag = PE.GetReference(itemKey)
	local lowest = lowestTag == "lowest" and SafePositive(lowestCopper) or nil

	-- Shift held and units in the bags: the market, minimum and vendor values are the totals (unit price x bag units).
	-- Without Shift, or with no bag units, they are the unit prices. The bags are read only when a value needs them.
	local bagUnits = nil
	local function Shown(unitPrice)
		if bagUnits == nil then
			bagUnits = Client.ShiftDown() and BagUnits(itemKey) or 0
		end
		if bagUnits > 0 then
			return unitPrice * bagUnits
		end
		return unitPrice
	end

	local function IsShown(cfgKey)
		if not cfgGet then
			return true
		end
		return cfgGet(cfgKey) == true
	end

	-- Every line is a label and its value, and a line whose value is missing shows "—" (the line stays while its
	-- preference is on). The tooltip states no notes, hints or warnings.
	local builders = {
		typical = function()
			-- A market value is shown as "Mercado". Without a market value the row reads "—": the minimum is never
			-- presented under the market label.
			if IsShown("tooltipShowTypical") then
				local value = market and Agio.Money.Format(Shown(market)) or DASH
				AddLineEntry(lines, TipText("tip_market"), value, 0.78, 0.78, 0.78, 1, 1, 1)
			end
		end,
		lowest = function()
			if IsShown("tooltipShowLowest") then
				local value = lowest and Agio.Money.Format(Shown(lowest)) or DASH
				AddLineEntry(lines, TipText("tip_min_today"), value, 0.78, 0.78, 0.78, 1, 1, 1)
			end
		end,
		demand = function()
			if IsShown("tooltipShowDemand") then
				AddLineEntry(lines, TipText("tip_demand"), demandText, 0.78, 0.78, 0.78, 0.9, 0.9, 0.9)
			end
		end,
		vendorSell = function()
			if IsShown("tooltipShowVendorSell") then
				local value = vendorSell and Agio.Money.Format(Shown(vendorSell)) or DASH
				AddLineEntry(lines, TipText("tip_vendor_sell"), value, 0.78, 0.78, 0.78, 1, 1, 1)
			end
		end,
		stock = function()
			if IsShown("tooltipShowStock") then
				AddLineEntry(lines, TipText("tip_stock"), ReadStock(itemKey), 0.78, 0.78, 0.78, 0.9, 0.9, 0.9)
			end
		end,
		marketStock = function()
			if IsShown("tooltipShowMarketStock") then
				AddLineEntry(lines, TipText("tip_market_stock"), ReadMarketStock(PE, itemKey), 0.78, 0.78, 0.78, 0.9, 0.9, 0.9)
			end
		end,
		-- The disenchant line (Agio.Disenchant): no line for an item that cannot be disenchanted or on another client
		-- build. The title carries the skill and, on its right, the expected value.
		disenchant = function()
			if not IsShown("tooltipShowDisenchant") or not (Agio.Disenchant and Agio.Disenchant.Describe) then
				return
			end
			local result = Agio.Disenchant.Describe(itemId)
			if result.state == "ineligible" or result.state == "off" then
				return
			end
			local known = result.state == "measured" or result.state == "estimated"
			local value = known and result.value and Agio.Money.Format(result.value) or DASH
			AddLineEntry(lines, TitleText(result.skill), value, TITLE[1], TITLE[2], TITLE[3], 1, 1, 1)
		end,
	}

	local order = (Agio.Config and Agio.Config.GetTooltipLineOrder and Agio.Config.GetTooltipLineOrder()) or DEFAULT_LINE_ORDER
	if type(order) ~= "table" then
		order = DEFAULT_LINE_ORDER
	end
	local rendered = {}
	for i = 1, #order do
		local key = order[i]
		local fn = builders[key]
		if fn and not rendered[key] and (not onlyDisenchant or key == "disenchant") then
			rendered[key] = true
			fn()
		end
	end

	return lines
end

ItemTooltip.BuildLinesForTests = ItemTooltip.BuildLines

-- Item ids whose skip was already logged (tooltip.skipped is written once per item).
local loggedSkip = {}

---@param itemId number
---@param reason string
local function LogSkipped(itemId, reason)
	if loggedSkip[itemId] then
		return
	end
	loggedSkip[itemId] = true
	Agio.Log("debug", "tooltips", "tooltip.skipped", "Item tooltip skipped: not auctionable", {
		itemID = itemId,
		reason = reason,
	})
end

-- Built lines by "<itemId>[:shift]": { lines, at }. Dropped whole when the bags, the settings, the professions or the
-- market data change, and an entry is rebuilt after LINE_CACHE_SEC anyway (prices and stock that change elsewhere).
local LINE_CACHE_SEC = 10
local lineCache = {}

---@return number|nil nil without a client clock (then nothing is cached)
local function Now()
	return type(_G.GetTime) == "function" and _G.GetTime() or nil
end

--- Drops every built line, so the next tooltip of each item reads fresh values.
function ItemTooltip.ClearLineCache()
	lineCache = {}
end

if Agio.Events then
	if Agio.Events.RegisterWoWEvent then
		for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED", "SKILL_LINES_CHANGED", "LOOT_CLOSED" }) do
			Agio.Events.RegisterWoWEvent(ev, ItemTooltip.ClearLineCache)
		end
	end
	if Agio.Events.On then
		local configChanged = Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED or "CONFIG_CHANGED"
		Agio.Events.On(configChanged, ItemTooltip.ClearLineCache)
		local inventoryChanged = Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.INVENTORY_CHANGED or "INVENTORY_CHANGED"
		Agio.Events.On(inventoryChanged, ItemTooltip.ClearLineCache)
	end
end

-- A live price: every built line may be old. The client sets the tooltip on screen again by itself, and it then reads the
-- new price.
Agio.PriceFeed.Subscribe("tooltips", { onChange = ItemTooltip.ClearLineCache })

-- Synchronous TooltipDataProcessor post-call (PrettyTooltip v1.4.2 compliant).
---@param tooltip table
---@param data table|nil
local function OnItemTooltip(tooltip, data)
	if not IsAllowedTooltip(tooltip) then
		return
	end
	if seen[tooltip] then
		return
	end
	HookClearOnce(tooltip)

	local itemId = ExtractItemId(tooltip, data)
	if not itemId then
		return
	end

	-- The client sets an item tooltip again and again while it stays open: the lines of an item are built once and reused
	-- (by item and Shift), as SkillUpForever does, until something they read changes (see ClearLineCache).
	local cacheKey = itemId .. (Client.ShiftDown() and ":shift" or "")
	local cached = lineCache[cacheKey]
	local lines
	local now = Now()
	if cached and now and now - cached.at < LINE_CACHE_SEC then
		lines = cached.lines
	else
		-- Items the Auction House cannot take get no Agio line except the disenchant line (proposal decision 9: it
		-- shows on bind-on-pickup and account-bound equipment). An unknown item (nil) is not hidden and not cached: it is
		-- evaluated again on the next tooltip.
		local auctionable, reason = Agio.ItemInfo.IsAuctionable(itemId)
		local onlyDisenchant = auctionable == false
		if onlyDisenchant then
			LogSkipped(itemId, reason)
		end
		lines = ItemTooltip.BuildLines(itemId, onlyDisenchant)
		if auctionable ~= nil and now then
			lineCache[cacheKey] = { lines = lines, at = now }
		end
		-- A tooltip shown is a view of the item (the history request list counts the days it was viewed).
		if #lines > 0 and Agio.HistoryWanted then
			Agio.HistoryWanted.MarkViewed(itemId)
		end
	end
	if #lines == 0 then
		return
	end

	seen[tooltip] = true
	tooltip:AddLine(" ")
	tooltip:AddLine("Agio", 0.863, 0.655, 0.498)
	for i = 1, #lines do
		local l = lines[i]
		tooltip:AddDoubleLine(l.left, l.right, l.lr, l.lg, l.lb, l.rr, l.rg, l.rb)
	end
end

ItemTooltip.DecorateForTests = OnItemTooltip

--- Registers the post-call on the tooltip data processor (guarded when it is missing).
local function Register()
	local proc = _G.TooltipDataProcessor
	local enumType = _G.Enum and _G.Enum.TooltipDataType and _G.Enum.TooltipDataType.Item
	if type(proc) ~= "table" or type(proc.AddTooltipPostCall) ~= "function" or not enumType then
		Agio.Log("warn", "tooltips", "processor.missing", "TooltipDataProcessor unavailable")
		return
	end
	Agio.SafeCall("tooltips", "register.postCall", proc.AddTooltipPostCall, enumType, OnItemTooltip)
	Agio.Log("info", "tooltips", "registered", "Item tooltip post-call registered")
end

Agio.OnReady(Register)

-- The module's registration (Agio.Modules): its configuration page.
Agio.Modules.Register({
	key = "tooltips",
	addon = "Agio_Tooltips",
	configPage = { key = "tooltips", labelKey = "cfg_mod_tooltips", descKey = "cfg_desc_tooltips", order = 20 },
})
