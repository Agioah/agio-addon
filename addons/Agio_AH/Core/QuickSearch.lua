-- Agio_AH/Core/QuickSearch.lua
-- Universal quick-search hook: while the Auction House is open at the auctioneer (never offline Browse mode),
-- pressing the configured modifier + right-click (default Shift+Right-Click) on any tradeable item in any other
-- window or addon searches that item in the Buy tab.

---@class AgioAHQuickSearch
local QuickSearch = {}

Agio.MODULES = Agio.MODULES or {}
Agio.MODULES.AHQuickSearch = QuickSearch

local LOG = "ah"

local MODIFIER_CHECKS = {
	shift_right = function()
		return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
	end,
	ctrl_right = function()
		return type(IsControlKeyDown) == "function" and IsControlKeyDown() == true
	end,
	alt_right = function()
		return type(IsAltKeyDown) == "function" and IsAltKeyDown() == true
	end,
}

---@return Frame|nil
local function GetTopMouseFocus()
	if type(GetMouseFoci) == "function" then
		local foci = GetMouseFoci()
		if type(foci) == "table" and foci[1] then
			return foci[1]
		end
	end
	if type(GetMouseFocus) == "function" then
		return GetMouseFocus()
	end
	return nil
end

---@param frame Frame|nil
---@return boolean
local function IsInsideAHFrame(frame)
	local ahFrame = _G.AgioAHFrame
	if not ahFrame or not frame then
		return false
	end
	local cur = frame
	local depth = 0
	while cur and depth < 32 do
		if cur == ahFrame then
			return true
		end
		if type(cur.GetParent) ~= "function" then
			return false
		end
		cur = cur:GetParent()
		depth = depth + 1
	end
	return false
end

---@param link string|nil
---@param id number|nil
---@return number|nil
local function ExtractItemID(link, id)
	local num = tonumber(id)
	if num and num > 0 then
		return num
	end
	if type(link) == "string" then
		local parsed = link:match("item:(%d+)")
		local parsedNum = tonumber(parsed)
		if parsedNum and parsedNum > 0 then
			return parsedNum
		end
	end
	return nil
end

---@return number|nil, string|nil
local function GetHoveredTooltipItem()
	local tt = _G.GameTooltip
	if not tt or type(tt.IsShown) ~= "function" or not tt:IsShown() then
		return nil, nil
	end
	if type(tt.GetItem) ~= "function" then
		return nil, nil
	end
	local _, link, id = tt:GetItem()
	local itemID = ExtractItemID(link, id)
	if not itemID then
		return nil, nil
	end
	return itemID, type(link) == "string" and link or nil
end

---@param focus Frame|nil
---@return boolean
local function IsHoveredBagSlotBound(focus)
	---@cast focus ContainerItemButton|nil
	if not focus or type(focus.GetBagID) ~= "function" or type(focus.GetID) ~= "function" then
		return false
	end
	local itemLocApi = _G.ItemLocation
	local cItem = _G.C_Item
	if not itemLocApi or type(itemLocApi.CreateFromBagAndSlot) ~= "function" then
		return false
	end
	if not cItem or type(cItem.IsBound) ~= "function" then
		return false
	end
	local bag = tonumber(focus:GetBagID())
	local slot = tonumber(focus:GetID())
	if not bag or not slot or slot <= 0 then
		return false
	end
	local okLoc, loc = Agio.SafeCall(LOG, "quick_search.item_location", itemLocApi.CreateFromBagAndSlot, itemLocApi, bag, slot)
	if not okLoc or not loc then
		return false
	end
	local okBound, bound = Agio.SafeCall(LOG, "quick_search.is_bound", cItem.IsBound, loc)
	return okBound and bound == true
end

---@return boolean
local function IsAuctioneerOpen()
	local ah = Agio.AH
	if not ah then
		return false
	end
	if type(ah.IsBrowse) == "function" and ah.IsBrowse() == true then
		return false
	end
	local gate = ah.Gate
	if not gate or type(gate.IsAHOpen) ~= "function" or gate.IsAHOpen() ~= true then
		return false
	end
	local ahFrame = _G.AgioAHFrame
	if not ahFrame or type(ahFrame.IsShown) ~= "function" or not ahFrame:IsShown() then
		return false
	end
	return true
end

--- Handles a global mouse-up event. Returns true when a Buy search was triggered.
---@param button string|nil
---@return boolean
function QuickSearch.OnGlobalMouseUp(button)
	if button ~= "RightButton" then
		return false
	end

	local binding = tostring(Agio.Config and Agio.Config.Get and Agio.Config.Get("ahQuickSearchModifier") or "shift_right")
	local checkMod = MODIFIER_CHECKS[binding]
	if not checkMod or not checkMod() then
		return false
	end

	if not IsAuctioneerOpen() then
		return false
	end

	local focus = GetTopMouseFocus()
	if IsInsideAHFrame(focus) then
		return false
	end

	local itemID, link = GetHoveredTooltipItem()
	if not itemID then
		return false
	end

	if Agio.ItemInfo and type(Agio.ItemInfo.IsAuctionable) == "function" then
		local ok = Agio.ItemInfo.IsAuctionable(link or itemID)
		if ok ~= true then
			return false
		end
	end

	if IsHoveredBagSlotBound(focus) then
		return false
	end

	local ahFrame = Agio.UI and Agio.UI.AHFrame
	if not ahFrame or type(ahFrame.ShowBuyItem) ~= "function" then
		return false
	end

	local triggered = ahFrame.ShowBuyItem(itemID) == true
	if triggered then
		Agio.Log("info", LOG, "quick_search.triggered", "AH quick search triggered", {
			itemID = itemID,
			binding = binding,
		})
	end
	return triggered
end

if type(CreateFrame) == "function" then
	local listener = CreateFrame("Frame")
	listener:RegisterEvent("GLOBAL_MOUSE_UP")
	listener:SetScript("OnEvent", function(_, event, button)
		if event == "GLOBAL_MOUSE_UP" then
			QuickSearch.OnGlobalMouseUp(button)
		end
	end)
end

return QuickSearch
