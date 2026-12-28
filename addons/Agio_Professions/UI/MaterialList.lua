-- Material list (MaterialList.lua): the floating shopping list of the craft queue (window "matlist", default
-- 360 x 460, 300-480 x 280-800, layout windowLayout.matlist). It stays open when the profession window closes, follows
-- the queue live, ticks rows as bought (CraftQueue checked rows in Agio.db.profMatChecked[<character>]) and searches an
-- AH material with one click through PROFESSION_REAGENTS_SEARCH.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local MaterialList = {}
Agio.UI.MaterialList = MaterialList

local FRAME_NAME = "AgioMaterialListFrame"
local LAYOUT_KEY = "matlist"
local ROW_H = 30
-- A material name that does not fit its room takes two lines: the row grows to fit them (the name wraps, it is never cut).
local ROW_H2 = 40
local measureName = nil -- a hidden line that measures the names (created on the first draw)
local SOURCE_W = 46
local QTY_W = 56

local FitCell = Agio.Theme.FitCell

local MutedCell = Agio.Theme.MutedCell
local ICON_BTN = 18
-- The name runs from the icon (at 28 px, 16 px wide, then 6 px) to the quantity column (the search button, the source and the quantity
-- sit at the right edge, 4 px apart).
local NAME_LEFT = 28 + 16 + 6
local NAME_RIGHT = 4 + ICON_BTN + 4 + SOURCE_W + 4 + QTY_W + 6
local SOURCE_TOKEN = { Craft = "good", NPC = "warn", AH = "acc" }

---@class ProfMatListRow: Button
---@field _bg Texture
---@field _icon Texture
---@field _name FontString
---@field _strike Texture
---@field _qty FontString
---@field _source FontString
---@field _find Button
---@field _check AgioThemeCheck|nil
---@field _idx number
---@field _rowKey string|nil
---@field _itemID number|nil
---@field _itemName string|nil
---@field _itemQty number|nil
---@field _itemNeed number|nil
---@field _itemHave number|nil
---@field _itemBuy number|nil

---@param text string
---@param tokenName string
---@return string
local function Colored(text, tokenName)
	local c = Agio.Theme and Agio.Theme.Token(tokenName)
	if type(c) ~= "table" or type(c.r) ~= "number" then
		return text
	end
	return string.format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, text)
end

---@param row table
---@return number need
---@return number have
---@return number buy
local function RowAmounts(row)
	local need = math.max(0, math.floor(tonumber(row.need) or tonumber(row.qty) or tonumber(row.n) or 1))
	local have = math.max(0, math.floor(tonumber(row.have) or 0))
	local buy = tonumber(row.buy)
	if buy == nil then
		buy = math.max(0, need - have)
	else
		buy = math.max(0, math.floor(buy))
	end
	return need, have, buy
end

---@class ProfMatListFrame: Frame
---@field titleText FontString
---@field statusText FontString
---@field empty FontString
---@field viewport Frame
---@field content Frame
---@field footer Frame|nil
---@field titlebar Frame
---@field tourParts table<string, Frame|FontString|nil> the guided tour's zones (UI/Tours/Professions.lua), read live by the tour
---@field SetStatus fun(self: ProfMatListFrame, render: any)

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@param value number|nil
---@return string
local function Money(value)
	return Agio.Money.FormatCompact(tonumber(value) or 0)
end

---@param source string
---@return string
local function SourceTag(source)
	local label = T(source == "Craft" and "src_craft" or (source == "NPC" and "src_npc" or "src_ah"))
	local c = Agio.Theme and Agio.Theme.Token(SOURCE_TOKEN[source] or "acc")
	if type(c) ~= "table" or type(c.r) ~= "number" then
		return label
	end
	return string.format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, label)
end

---@param itemID number|nil
---@param rawName any
---@return string
local function MaterialName(itemID, rawName)
	local names = Agio.MODULES and Agio.MODULES.HubNames
	if names and type(names.IsPlaceholder) == "function" and type(names.Name) == "function" then
		if not rawName or names.IsPlaceholder(rawName) then
			return itemID and names.Name(itemID) or "?"
		end
	end
	return tostring(rawName or "?")
end

---@param itemID number|nil
---@return number|string
local function ItemIcon(itemID)
	local id = tonumber(itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("prof.matlist", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.matlist", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
	end
	return 134400
end

---@param itemID number|nil
---@param rawName any
---@return string
local function MaterialName(itemID, rawName)
	local names = Agio.MODULES and Agio.MODULES.HubNames
	if names and type(names.IsPlaceholder) == "function" and type(names.Name) == "function" then
		if not rawName or names.IsPlaceholder(rawName) then
			return itemID and names.Name(itemID) or "?"
		end
	end
	return tostring(rawName or "?")
end

---@param itemID number|nil
---@param name string|nil
---@param qty number|nil
---@return boolean sent
local function SearchItem(itemID, name, qty)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return false
	end
	local advisor = Agio.UI and Agio.UI.ProfitAdvisor
	if advisor and type(advisor.SearchItemInAH) == "function" then
		return advisor.SearchItemInAH(id, name, qty)
	end
	if not (Agio.Events and type(Agio.Events.Emit) == "function") then
		return false
	end
	local itemName = tostring(name or "")
	local payload = {
		recipeID = 0,
		name = itemName,
		reagents = {
			{ itemID = id, itemKey = "i:" .. tostring(id), name = itemName, qty = math.max(1, math.floor(tonumber(qty) or 1)) },
		},
	}
	Agio.Log("info", "prof.matlist", "item.search", "Material search sent to the Auction House", { itemID = id })
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", payload)
	return true
end

---@type ProfMatListFrame|nil
local frame = nil
local ui = nil
local pool = {}
local offset = 0
local dirty = true

--- Rebuilds the cached rows of the queue that read a moved live price (Agio.PriceFeed); keys nil rebuilds every queue row.
--- Returns true when a row was rebuilt, so the list refreshes only then. The rows keep the price options of the advisor.
---@param keys table<string, boolean>|nil
---@return boolean
local function RepriceQueue(keys)
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local CQ = Agio.CraftQueue
	if not Model or not CQ then
		return false
	end
	local advisor = Agio.UI and Agio.UI.ProfitAdvisor
	local opts = (advisor and type(advisor.GetRowOptions) == "function" and advisor.GetRowOptions()) or Model.PriceOptions()
	local queue = CQ.GetQueue()
	if keys == nil then
		local rebuilt = 0
		for i = 1, #queue do
			local id = tonumber(queue[i].recipeID)
			if id and Model.BuildRow(id, opts) then
				rebuilt = rebuilt + 1
			end
		end
		return rebuilt > 0
	end
	local cached = {}
	for i = 1, #queue do
		local row = Model.GetCachedRow(queue[i].recipeID)
		if row then
			cached[#cached + 1] = row
		end
	end
	-- RepriceRows rebuilds the rows that read the keys; BuildRow keeps the cache in step with them.
	return Model.RepriceRows(cached, keys, opts) > 0
end

local function Materials()
	local advisor = Agio.UI and Agio.UI.ProfitAdvisor
	if advisor and type(advisor.GetQueueMaterials) == "function" then
		return advisor.GetQueueMaterials()
	end
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local CQ = Agio.CraftQueue
	if Model and type(Model.GetQueueMaterials) == "function" and CQ then
		return Model.GetQueueMaterials(CQ.GetQueue(), Model.PriceOptions and Model.PriceOptions() or nil, nil)
	end
	return { rows = {}, totalCost = 0, leavesCount = 0 }
end

---@param slot number
---@return ProfMatListRow
local function EnsureRow(slot)
	local b = pool[slot]
	if b then
		return b
	end
	local Theme = Agio.Theme
	local viewport = assert(ui, "MaterialList window not built").viewport
	b = CreateFrame("Button", nil, viewport)
	---@cast b ProfMatListRow
	b._bg = b:CreateTexture(nil, "BACKGROUND")
	b._bg:SetAllPoints()
	b._icon = b:CreateTexture(nil, "ARTWORK")
	b._icon:SetSize(16, 16)
	b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	b._icon:SetPoint("LEFT", 28, 0)
	b._name = Theme.CreateText(b, "cell")
	b._name:SetJustifyH("LEFT")
	b._name:SetWordWrap(false)
	b._strike = b:CreateTexture(nil, "ARTWORK")
	b._strike:SetHeight(1)
	b._strike:SetPoint("LEFT", b._name, "LEFT", 0, 0)
	b._strike:SetPoint("RIGHT", b._name, "RIGHT", 0, 0)
	b._qty = Theme.CreateText(b, "cell")
	b._qty:SetWidth(QTY_W)
	b._qty:SetJustifyH("RIGHT")
	b._source = Theme.CreateText(b, "cell")
	b._source:SetWidth(SOURCE_W)
	b._source:SetJustifyH("LEFT")
	local findBtn = Agio.Kit.CreateIgnoreButton(b, ICON_BTN, T("matlist_search_ah"), function()
		if b._itemID and (b._itemQty or 0) > 0 then
			SearchItem(b._itemID, b._itemName, b._itemQty)
		end
	end, { iconName = "search", iconSize = 12, restAlpha = 0.75 })
	b._find = findBtn
	b._find:SetPoint("RIGHT", b, "RIGHT", -4, 0)
	b._source:SetPoint("RIGHT", b._find, "LEFT", -4, 0)
	b._qty:SetPoint("RIGHT", b._source, "LEFT", -4, 0)
	b._name:SetPoint("LEFT", b._icon, "RIGHT", 6, 0)
	b._name:SetPoint("RIGHT", b._qty, "LEFT", -6, 0)
	if Agio.Theme and Agio.Theme.Choice and type(Agio.Theme.Choice.CreateCheck) == "function" then
		local check = Agio.Theme.Choice.CreateCheck(b, { size = 16, onChange = function(checked)
			if b._rowKey then
				Agio.CraftQueue.SetMaterialChecked(b._rowKey, checked)
			end
		end })
		b._check = check
		if b._check then
			b._check:SetPoint("LEFT", 6, 0)
		end
	end
	b:SetScript("OnEnter", function(row)
		local acc = Theme.Token("acc")
		Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.20)
		local shown = false
		if row._itemID and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			shown = Agio.Kit.ShowItemTooltip(row, { itemID = row._itemID, id = row._itemID, name = row._itemName })
		end
		if not shown then
			local tip = _G.GameTooltip
			if tip and type(tip.SetOwner) == "function" and type(tip.SetText) == "function" and row._itemNeed ~= nil then
				tip:SetOwner(row, "ANCHOR_RIGHT")
				tip:SetText(tostring(row._itemName or "?"))
				if type(tip.AddLine) == "function" then
					tip:AddLine(T("matlist_tip_need", row._itemNeed))
					tip:AddLine(T("matlist_tip_have", row._itemHave or 0))
					if (row._itemBuy or 0) <= 0 then
						tip:AddLine(T("mat_complete"))
					else
						tip:AddLine(T("matlist_tip_buy", row._itemBuy))
					end
				end
				tip:Show()
			end
		end
	end)
	b:SetScript("OnLeave", function(row)
		Theme.Stripe(row._bg, row._idx % 2 == 0, 0.24, 0.10)
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		elseif _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)
	pool[slot] = b
	return b
end

local lastHeights = {} ---@type number[]
local lastRows = {} ---@type table[]
local lastLayoutW, lastLayoutVis = nil, nil
local sizingDirty = false

--- Renders the material list and its status.
function MaterialList.Refresh()
	if not frame or not ui then
		dirty = true
		return
	end
	dirty = false
	local data = Materials()
	local rows = data.rows or {}
	local viewH = ui.viewport:GetHeight() or 0
	if viewH < ROW_H then
		viewH = Agio.Theme.Window.SIZES.matlist.def[2] - 100
	end
	local total = #rows
	if not measureName then
		local holder = CreateFrame("Frame", nil, ui.viewport)
		holder:SetSize(1, 1)
		holder:SetPoint("TOPLEFT", ui.viewport, "TOPLEFT", 0, 0)
		holder:SetAlpha(0)
		measureName = Agio.Theme.CreateText(holder, "cell")
		measureName:SetWordWrap(false)
		measureName:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
	end
	-- Each row's height: two lines for a name that does not fit its room, measured once per draw.
	local viewW = ui.viewport:GetWidth() or 0
	local room = viewW > 0 and (viewW - NAME_LEFT - NAME_RIGHT) or math.huge
	local heights = {}
	for i = 1, total do
		local itemID = tonumber(rows[i].itemID) or tonumber(rows[i].id)
		measureName:SetText(MaterialName(itemID, rows[i].name))
		heights[i] = (Agio.Theme.MeasureText(measureName, 0) or 0) > room and ROW_H2 or ROW_H
	end
	-- The last offset that still fills the list: the rows above it are scrolled off.
	local maxOff, used = total, 0
	while maxOff > 0 and used + heights[maxOff] <= viewH do
		used = used + heights[maxOff]
		maxOff = maxOff - 1
	end
	if offset > maxOff then
		offset = maxOff
	end
	if offset < 0 then
		offset = 0
	end
	-- The rows that fit from the first one shown.
	local visible, acc = 0, 0
	for i = offset + 1, total do
		if visible > 0 and acc + heights[i] > viewH then
			break
		end
		acc = acc + heights[i]
		visible = visible + 1
	end
	lastHeights = heights
	lastRows = rows
	lastLayoutW = math.floor((ui.viewport:GetWidth() or 0) + 0.5)
	lastLayoutVis = visible
	if ui.scroll then
		ui.scroll:SetRange(total, math.max(1, visible))
		ui.scroll:SetOffset(offset, true)
	end
	ui.empty:SetShown(total == 0)
	if total == 0 then
		ui.empty:SetText(T("matlist_empty"))
	end
	local y = 0
	for slot = 1, visible do
		local row = rows[offset + slot]
		local h = heights[offset + slot] or ROW_H
		local b = pool[slot] or EnsureRow(slot)
		---@cast b ProfMatListRow
		if not row then
			b:Hide()
		else
			local itemID = tonumber(row.itemID) or tonumber(row.id)
			local itemName = MaterialName(itemID, row.name)
			local done = Agio.CraftQueue and Agio.CraftQueue.IsMaterialChecked(row.key) or false
			local need, have, buy = RowAmounts(row)
			b._idx = offset + slot
			b._rowKey = row.key
			b._itemID = itemID
			b._itemName = itemName
			b._itemQty = buy
			b._itemNeed = need
			b._itemHave = have
			b._itemBuy = buy
			b:SetHeight(h)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", ui.viewport, "TOPLEFT", 0, -y)
			b:SetPoint("TOPRIGHT", ui.viewport, "TOPRIGHT", 0, -y)
			y = y + h
			b._icon:SetTexture(ItemIcon(itemID))
			-- The name is the whole text: it wraps to a second line when it does not fit, and is never cut.
			b._name:SetText(itemName)
			b._name:SetWordWrap(true)
			b._name:SetMaxLines(2)
			if buy <= 0 then
				b._qty:SetText(Colored(T("mat_complete"), "good"))
			else
				b._qty:SetText("×" .. tostring(buy))
				MutedCell(b._qty)
			end
			FitCell(b._source, SourceTag(row.source))
			b._find:SetShown(row.source == "AH" and buy > 0)
			if b._check then
				b._check:SetChecked(done)
			end
			b._strike:SetShown(done)
			if done then
				Agio.Theme.Color(b._strike, "dim")
				b._name:SetAlpha(0.5)
			else
				b._name:SetAlpha(1)
			end
			Agio.Theme.Stripe(b._bg, (offset + slot) % 2 == 0, 0.24, 0.10)
			b:Show()
		end
	end
	for i = visible + 1, #pool do
		pool[i]:Hide()
	end
	frame:SetStatus(T("matlist_status", Money(data.totalCost)))
end

local function Build()
	if frame then
		return frame
	end
	local Theme = Agio.Theme
	if not Theme or not Theme.Window then
		return nil
	end
	local created = Theme.Window.Create({
		key = "matlist",
		name = FRAME_NAME,
		title = function()
			return T("matlist_title")
		end,
		header = false,
		sections = { { id = "list", label = function() return T("matlist_title") end } },
		status = "",
		onClose = function()
			if frame then
				frame:Hide()
			end
		end,
	})
	if not created then
		return nil
	end
	---@cast created ProfMatListFrame
	frame = created
	local h = frame
	local saved = Agio.Config and type(Agio.Config.GetLayout) == "function" and Agio.Config.GetLayout(LAYOUT_KEY) or nil
	if not (type(saved) == "table" and saved.point) then
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 40, -140)
	end
	ui = { frame = h }
	local content = h.content
	local panel = CreateFrame("Frame", nil, content)
	panel:SetPoint("TOPLEFT", content, "TOPLEFT", 8, -8)
	panel:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -8, 8)
	Theme.Paint(panel, "panel")
	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")
	ui.viewport = CreateFrame("Frame", nil, box)
	ui.viewport:SetPoint("TOPLEFT", 1, -1)
	ui.viewport:SetPoint("BOTTOMRIGHT", -8, 1)
	ui.viewport:SetClipsChildren(true)
	ui.empty = Theme.CreateText(ui.viewport, "dim", 10)
	ui.empty:SetPoint("CENTER")
	ui.empty:SetWidth(250)
	ui.empty:SetJustifyH("CENTER")
	ui.empty:SetWordWrap(true)
	if Agio.UI and Agio.UI.CreateSlimScrollBar then
		ui.scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				offset = math.floor(value + 0.5)
				MaterialList.Refresh()
			end,
		})
		if ui.scroll then
			ui.scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			ui.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end
	box:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - (delta or 0) * 3
		MaterialList.Refresh()
	end)
	local function CountVisible(viewH)
		local total = #lastRows
		local visible, acc = 0, 0
		for i = offset + 1, total do
			local h = lastHeights[i] or ROW_H
			if visible > 0 and acc + h > viewH then
				break
			end
			acc = acc + h
			visible = visible + 1
		end
		return visible
	end
	local function LightLayout()
		local viewH = ui.viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.matlist.def[2] - 100
		end
		local curW = math.floor((ui.viewport:GetWidth() or 0) + 0.5)
		local visible = CountVisible(viewH)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		lastLayoutW, lastLayoutVis = curW, visible
		if ui.scroll then
			ui.scroll:SetRange(#lastRows, math.max(1, visible))
			ui.scroll:SetOffset(offset, true)
		end
		local y = 0
		for slot = 1, visible do
			local row = lastRows[offset + slot]
			local h = lastHeights[offset + slot] or ROW_H
			if row then
				local b = pool[slot] or EnsureRow(slot)
				b:SetHeight(h)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", ui.viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", ui.viewport, "TOPRIGHT", 0, -y)
				y = y + h
				b:Show()
			elseif pool[slot] then
				pool[slot]:Hide()
			end
		end
		for i = visible + 1, #pool do
			pool[i]:Hide()
		end
	end
	ui.viewport:SetScript("OnSizeChanged", function()
		if Theme.Window and Theme.Window.IsSizing and Theme.Window.IsSizing(ui.viewport) then
			if not sizingDirty then
				sizingDirty = true
				ui.viewport:SetScript("OnUpdate", function(s)
					s:SetScript("OnUpdate", nil)
					sizingDirty = false
					LightLayout()
				end)
			end
			LightLayout()
			return
		end
		local viewH = ui.viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.matlist.def[2] - 100
		end
		local curW = math.floor((ui.viewport:GetWidth() or 0) + 0.5)
		local visible = CountVisible(viewH)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		MaterialList.Refresh()
	end)
	if Theme.Window and Theme.Window.OnSizingEnd then
		Theme.Window.OnSizingEnd(h, function()
			ui.viewport:SetScript("OnUpdate", nil)
			sizingDirty = false
			lastLayoutW, lastLayoutVis = nil, nil
			MaterialList.Refresh()
		end)
	end
	h.empty = ui.empty
	h.viewport = ui.viewport
	h:HookScript("OnShow", function()
		if dirty then
			MaterialList.Refresh()
		else
			MaterialList.Refresh()
		end
	end)
	Theme.Windows.Register(LAYOUT_KEY, {
		frame = h,
		close = function()
			h:Hide()
		end,
		relayout = function()
			MaterialList.Refresh()
		end,
	})
	-- The live prices (Agio.PriceFeed), while the list is open, even with the profession window closed: the queue's rows that
	-- read a moved item are rebuilt and the list refreshes only then. A change missed while it was closed arrives as a full
	-- delivery on its next show (readsOnShow is off), which rebuilds every queue row once.
	Agio.PriceFeed.Subscribe("professions.matlist", {
		frame = h,
		uses = function(key)
			local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
			return Model ~= nil and Model.UsesKey(key)
		end,
		interval = 0.5,
		onChange = function(keys)
			local set = nil
			if keys ~= nil then
				set = Agio.MODULES.AdvisorModel.KeySet(keys)
			end
			if RepriceQueue(set) then
				MaterialList.Refresh()
			end
		end,
	})
	-- The guided tour's zones (UI/Tours/Professions.lua): read live by the tour, never changed by it.
	h.tourParts = {
		rows = ui.viewport,
		empty = ui.empty,
		footer = h.footer,
		titlebar = h.titlebar,
	}
	MaterialList.Refresh()
	return h
end

--- Shows the floating material list (building it on first use).
---@return Frame|nil
function MaterialList.Open()
	local f = Build()
	if not f then
		return nil
	end
	f:Show()
	MaterialList.Refresh()
	return f
end

--- Hides the floating material list (it stays open when the profession window closes; this is the close button).
function MaterialList.Close()
	if frame then
		frame:Hide()
	end
end

---@return boolean
function MaterialList.IsShown()
	return frame ~= nil and frame:IsShown() == true
end

--- The rows shown by the material list (for tests).
---@return table[]
function MaterialList.GetRows()
	local data = Materials()
	return data.rows or {}
end

if Agio.Events and type(Agio.Events.On) == "function" and Agio.CraftQueue and Agio.CraftQueue.CHANGED_EVENT then
	Agio.Events.On(Agio.CraftQueue.CHANGED_EVENT, function()
		if frame and frame:IsShown() then
			MaterialList.Refresh()
		else
			dirty = true
		end
	end)
end

local bagPending = false
if Agio.Inventory and type(Agio.Inventory.Subscribe) == "function" then
	Agio.Inventory.Subscribe(function()
		if not (frame and frame:IsShown()) then
			dirty = true
			return
		end
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			if bagPending then
				return
			end
			bagPending = true
			_G.C_Timer.After(0, function()
				bagPending = false
				if frame and frame:IsShown() then
					MaterialList.Refresh()
				else
					dirty = true
				end
			end)
		else
			MaterialList.Refresh()
		end
	end)
end

if Agio.Events then
	local itemInfoPending = false
	local function OnItemInfoReady(success)
		if success == false then
			return
		end
		if not frame or not frame:IsShown() then
			dirty = true
			return
		end
		if itemInfoPending then
			return
		end
		itemInfoPending = true
		local function Flush()
			itemInfoPending = false
			if frame and frame:IsShown() then
				MaterialList.Refresh()
			end
		end
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0.2, function()
				Agio.SafeCall("prof.matlist", "iteminfo.flush", Flush)
			end)
		else
			Flush()
		end
	end
	if type(Agio.Events.RegisterWoWEvent) == "function" then
		Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function(_, _, success)
			OnItemInfoReady(success)
		end)
	end
	if type(Agio.Events.On) == "function" then
		local infoEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED"
		Agio.Events.On(infoEvent, function()
			OnItemInfoReady(true)
		end)
	end
end

return MaterialList
