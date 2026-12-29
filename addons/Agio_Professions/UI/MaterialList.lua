-- Material list (MaterialList.lua): the small floating shopping list of the craft queue (window "matlist", 220 px wide, layout
-- windowLayout.matlistCompact). Its height follows its rows: one 20 px line per material still missing, the complete ones behind
-- one fold line, and a footer with what is left to buy. It stays open when the profession window closes and when Escape is
-- pressed, follows the queue, the bags and the purchases live, and searches one AH material (its row) or all of them (the title
-- bar) with one click through PROFESSION_REAGENTS_SEARCH. A right click marks a row as bought (Agio.db.profMatChecked[<character>]).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local MaterialList = {}
Agio.UI.MaterialList = MaterialList

local FRAME_NAME = "AgioMaterialListFrame"
local WINDOW_KEY = "matlist"
-- Its own layout key: the size saved for the former 360 x 460 window is not used.
local LAYOUT_KEY = "matlistCompact"
-- The least height of a row; a larger text size makes it taller. A name that does not fit its room takes two lines (it wraps, it
-- is never cut).
local ROW_MIN_H = 20
local ROW_PAD, LINE_GAP = 8, 2
local MAX_ROWS = 14 -- more lines than these scroll
local TITLE_H, FOOTER_H, EDGE = 28, 24, 1
local PAD = 6
local ICON, FIND = 14, 16
local QTY_W = 40
local SCROLL_W = 7
local NAME_LEFT = PAD + ICON + 5
local NAME_RIGHT = PAD + FIND + 4 + QTY_W + 4
local measureName = nil -- a hidden line that measures the names (created on the first draw)

local SOURCE_TOKEN = { Craft = "good", NPC = "warn", AH = "acc" }

---@class ProfMatListRow: Button
---@field _bg Texture
---@field _icon Texture
---@field _name FontString
---@field _strike Texture
---@field _qty FontString
---@field _find Button
---@field _mail Texture
---@field _itemMail number|nil
---@field _itemSource string|nil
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
---@field title FontString
---@field titleExtra Frame
---@field footerLeft FontString
---@field searchAllButton Button searches every material left to buy at the Auction House
---@field doneButton Button
---@field _persistLayout fun()|nil
---@field _agioResizeBounds number[]|nil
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

--- The materials the general search asks for: sold at the Auction House, still to buy, and not marked as bought.
---@param list table[]|nil the material rows
---@return table[] reagents of a PROFESSION_REAGENTS_SEARCH payload
local function MissingAtAuction(list)
	local out = {}
	for _, row in ipairs(list or {}) do
		local id = tonumber(row.itemID) or tonumber(row.id)
		local _, _, buy = RowAmounts(row)
		local marked = Agio.CraftQueue and Agio.CraftQueue.IsMaterialChecked(row.key) or false
		if row.source == "AH" and id and id > 0 and buy > 0 and not marked then
			out[#out + 1] = { itemID = id, itemKey = "i:" .. tostring(id), name = MaterialName(id, row.name), qty = buy }
		end
	end
	return out
end

--- Searches every material left to buy at the Auction House at once.
---@return boolean sent
function MaterialList.SearchAll()
	local reagents = MissingAtAuction(Materials().rows)
	local advisor = Agio.UI and Agio.UI.ProfitAdvisor
	if #reagents == 0 or not (advisor and type(advisor.SearchReagentsInAH) == "function") then
		Agio.Log("info", "prof.matlist", "search_all.none", "Nothing is left to search at the Auction House")
		return false
	end
	return advisor.SearchReagentsInAH(reagents, T("materials_title"))
end

---@return number oneLine
---@return number twoLines
local function RowHeights()
	local _, px = Agio.Theme.FontFor("cell")
	px = tonumber(px) or 12
	local one = math.max(ROW_MIN_H, math.ceil(px + ROW_PAD))
	return one, math.ceil(one + px + LINE_GAP)
end

---@param row ProfMatListRow
local function ShowRowTooltip(row)
	local tip = _G.GameTooltip
	if not (tip and type(tip.SetOwner) == "function" and type(tip.SetText) == "function") or row._itemNeed == nil then
		return
	end
	local shown = row._itemID and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function"
		and Agio.Kit.ShowItemTooltip(row, { itemID = row._itemID, id = row._itemID, name = row._itemName })
	if not shown then
		tip:SetOwner(row, "ANCHOR_RIGHT")
		tip:SetText(tostring(row._itemName or "?"))
	end
	-- The compact row shows only what is missing: the rest of its data is here.
	if type(tip.AddLine) == "function" then
		tip:AddLine(SourceTag(row._itemSource or "AH"))
		tip:AddLine(T("matlist_tip_need", row._itemNeed))
		tip:AddLine(T("matlist_tip_have", row._itemHave or 0))
		if (row._itemMail or 0) > 0 then
			tip:AddLine(T("matlist_tip_mail", row._itemMail))
		end
		if (row._itemBuy or 0) > 0 then
			tip:AddLine(T("matlist_tip_buy", row._itemBuy))
		else
			tip:AddLine(T((row._itemMail or 0) > 0 and "mat_in_mail" or "mat_complete"))
		end
		tip:AddLine(T("matlist_mark_bought"))
	end
	tip:Show()
end

---@param slot number
---@return ProfMatListRow
local function EnsureRow(slot)
	local b = pool[slot]
	if b then
		return b
	end
	local Theme = Agio.Theme
	b = CreateFrame("Button", nil, assert(ui, "MaterialList window not built").viewport)
	---@cast b ProfMatListRow
	b:RegisterForClicks("RightButtonUp")
	b._bg = b:CreateTexture(nil, "BACKGROUND")
	b._bg:SetAllPoints()
	b._icon = b:CreateTexture(nil, "ARTWORK")
	b._icon:SetSize(ICON, ICON)
	b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	b._icon:SetPoint("LEFT", PAD, 0)
	b._name = Theme.CreateText(b, "cell")
	b._name:SetJustifyH("LEFT")
	b._name:SetWordWrap(true)
	b._name:SetMaxLines(2)
	b._strike = b:CreateTexture(nil, "ARTWORK")
	b._strike:SetHeight(1)
	b._strike:SetPoint("LEFT", b._name, "LEFT", 0, 0)
	b._strike:SetPoint("RIGHT", b._name, "RIGHT", 0, 0)
	b._qty = Theme.CreateText(b, "cell")
	b._qty:SetWidth(QTY_W)
	b._qty:SetJustifyH("RIGHT")
	b._find = Agio.Kit.CreateIgnoreButton(b, FIND, T("matlist_search_ah"), function()
		if b._itemID and (b._itemQty or 0) > 0 then
			SearchItem(b._itemID, b._itemName, b._itemQty)
		end
	end, { iconName = "search", iconSize = 11, restAlpha = 0.75 })
	b._find:SetPoint("RIGHT", b, "RIGHT", -PAD, 0)
	-- The mark at the search button's place when nothing is left to buy: an envelope (it waits in the mailbox) or a tick.
	b._mail = b:CreateTexture(nil, "ARTWORK")
	b._mail:SetSize(12, 12)
	b._mail:SetPoint("CENTER", b._find, "CENTER", 0, 0)
	b._qty:SetPoint("RIGHT", b._find, "LEFT", -4, 0)
	b._name:SetPoint("LEFT", b._icon, "RIGHT", 5, 0)
	b._name:SetPoint("RIGHT", b._qty, "LEFT", -4, 0)
	b:SetScript("OnClick", function(row, button)
		if button == "RightButton" and row._rowKey then
			Agio.CraftQueue.SetMaterialChecked(row._rowKey, not Agio.CraftQueue.IsMaterialChecked(row._rowKey))
		end
	end)
	b:SetScript("OnEnter", function(row)
		local acc = Theme.Token("acc")
		Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.20)
		ShowRowTooltip(row)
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

---@param b ProfMatListRow
---@param row table the material
---@param index number its place in the list (the stripes)
local function DrawRow(b, row, index)
	local itemID = tonumber(row.itemID) or tonumber(row.id)
	local need, have, buy = RowAmounts(row)
	local mail = math.max(0, math.floor(tonumber(row.mail) or 0))
	local checked = Agio.CraftQueue and Agio.CraftQueue.IsMaterialChecked(row.key) or false
	b._idx, b._rowKey, b._itemID, b._itemSource = index, row.key, itemID, row.source
	b._itemName = MaterialName(itemID, row.name)
	b._itemQty, b._itemNeed, b._itemHave, b._itemMail, b._itemBuy = buy, need, have, mail, buy
	b._icon:SetTexture(ItemIcon(itemID))
	b._name:SetText(b._itemName)
	if buy > 0 then
		b._qty:SetText("×" .. tostring(buy))
	elseif mail > 0 then
		b._qty:SetText(Colored("×" .. tostring(mail), "warn"))
	else
		b._qty:SetText("")
	end
	b._find:SetShown(row.source == "AH" and buy > 0)
	b._mail:SetShown(buy <= 0)
	if buy <= 0 then
		Agio.Theme.Icons.Bind(b._mail, mail > 0 and "mail" or "check", { tint = mail > 0 and "warn" or "good" })
	end
	b._strike:SetShown(checked)
	if checked then
		Agio.Theme.Color(b._strike, "dim")
	end
	b._name:SetAlpha((checked or (buy <= 0 and mail <= 0)) and 0.5 or 1)
	Agio.Theme.Stripe(b._bg, index % 2 == 0, 0.24, 0.10)
end

local showDone = false -- the complete materials are unfolded (this session)
local layoutW = nil

--- Gives the window the height of its content. Its top edge stays where it is, whatever point it hangs from.
---@param height number
local function FitHeight(height)
	local h = assert(frame, "MaterialList window not built")
	local bounds = Agio.Theme.Window.SIZES[WINDOW_KEY]
	-- The player sets the width only: the height is the one of the rows.
	h._agioResizeBounds = { bounds.min[1], height, bounds.max[1], height }
	if h.SetResizeBounds then
		h:SetResizeBounds(bounds.min[1], height, bounds.max[1], height)
	end
	if math.abs((h:GetHeight() or 0) - height) < 0.5 then
		return
	end
	local point = h:GetPoint(1)
	local left, top = h:GetLeft(), h:GetTop()
	if type(point) == "string" and not point:find("TOP", 1, true) and left and top then
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", left, top)
	end
	h:SetHeight(height)
end

--- Renders the material list and its footer.
function MaterialList.Refresh()
	if not frame or not ui then
		dirty = true
		return
	end
	dirty = false
	local data = Materials()
	-- What is missing or on its way first, then the fold line, then the complete ones when they are unfolded.
	local items, done, toBuy = {}, {}, 0
	for _, row in ipairs(data.rows or {}) do
		local _, _, buy = RowAmounts(row)
		if buy > 0 or (tonumber(row.mail) or 0) > 0 then
			items[#items + 1] = row
			if buy > 0 and row.source ~= "Craft" then
				toBuy = toBuy + 1
			end
		else
			done[#done + 1] = row
		end
	end
	local pending = #items
	local FOLD_LINE = {}
	if #done > 0 then
		items[#items + 1] = FOLD_LINE
		if showDone then
			for i = 1, #done do
				items[#items + 1] = done[i]
			end
		end
	end
	local total = #items
	ui.left:SetText(T("matlist_left", toBuy))
	frame:SetStatus(Money(data.totalCost))
	-- Dimmed while nothing is left to search.
	ui.searchAll:SetAlpha(#MissingAtAuction(data.rows) > 0 and 1 or 0.35)
	ui.searchAll._tooltip = T("matlist_search_all")

	local rowH, rowH2 = RowHeights()
	local chrome = EDGE * 2 + TITLE_H + FOOTER_H
	local viewW = math.floor((frame:GetWidth() or 0) - EDGE * 2 + 0.5)
	layoutW = viewW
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
	local scrolls = total > MAX_ROWS
	local room = viewW > 0 and (viewW - (scrolls and SCROLL_W or 0) - NAME_LEFT - NAME_RIGHT) or math.huge
	local heights = {}
	for i = 1, total do
		if items[i] == FOLD_LINE then
			heights[i] = rowH
		else
			measureName:SetText(MaterialName(tonumber(items[i].itemID) or tonumber(items[i].id), items[i].name))
			heights[i] = (Agio.Theme.MeasureText(measureName, 0) or 0) > room and rowH2 or rowH
		end
	end
	local visible = math.min(total, MAX_ROWS)
	offset = math.max(0, math.min(offset, total - visible))
	ui.viewport:ClearAllPoints()
	ui.viewport:SetPoint("TOPLEFT", ui.box, "TOPLEFT", 0, 0)
	ui.viewport:SetPoint("BOTTOMRIGHT", ui.box, "BOTTOMRIGHT", scrolls and -SCROLL_W or 0, 0)
	if ui.scroll then
		ui.scroll:SetShown(scrolls)
		ui.scroll:SetRange(total, math.max(1, visible))
		ui.scroll:SetOffset(offset, true)
	end
	ui.empty:SetShown(total == 0)
	ui.doneBtn:Hide()
	local y, slot = 0, 0
	for i = offset + 1, offset + visible do
		local item, b = items[i], nil
		if item == FOLD_LINE then
			b = ui.doneBtn
			b._text:SetText(T("matlist_done", #done))
			Agio.Theme.Icons.Bind(b._arrow, showDone and "chevron_down" or "chevron_right", { tint = "good" })
		else
			slot = slot + 1
			b = EnsureRow(slot)
			DrawRow(b, item, i > pending and i - 1 or i)
		end
		b:SetHeight(heights[i])
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", ui.viewport, "TOPLEFT", 0, -y)
		b:SetPoint("TOPRIGHT", ui.viewport, "TOPRIGHT", 0, -y)
		b:Show()
		y = y + heights[i]
	end
	for i = slot + 1, #pool do
		pool[i]:Hide()
	end
	if total == 0 then
		ui.empty:SetWidth(math.max(80, viewW - PAD * 4))
		ui.empty:SetText(T("matlist_empty"))
		y = math.max(rowH * 3, math.ceil((ui.empty:GetStringHeight() or 0) + PAD * 3))
	end
	FitHeight(chrome + y)
end

--- The compact title bar, content and footer. The shell lays them out again on every theme change, so this runs after it.
---@param h ProfMatListFrame
local function PlaceChrome(h)
	h.title:ClearAllPoints()
	h.title:SetPoint("LEFT", h.titlebar, "LEFT", PAD + 2, 0)
	h.title:SetJustifyH("LEFT")
	if h.footer then
		h.footer:SetHeight(FOOTER_H)
		if h.statusText then
			h.statusText:ClearAllPoints()
			h.statusText:SetPoint("RIGHT", h.footer, "RIGHT", -(PAD + 12), 0)
		end
	end
	h.content:ClearAllPoints()
	h.content:SetPoint("TOPLEFT", h, "TOPLEFT", EDGE, -(EDGE + TITLE_H))
	h.content:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -EDGE, EDGE + FOOTER_H)
end

local function Build()
	if frame then
		return frame
	end
	local Theme = Agio.Theme
	if not Theme or not Theme.Window then
		return nil
	end
	ui = {}
	local created = Theme.Window.Create({
		key = WINDOW_KEY,
		layoutKey = LAYOUT_KEY,
		name = FRAME_NAME,
		escape = false,
		title = function()
			return T("materials_title")
		end,
		logo = false,
		header = false,
		contentPad = false,
		titlebarHeight = TITLE_H,
		sections = { { id = "list", label = function() return T("materials_title") end } },
		status = "",
		titleExtra = function(extra)
			ui.searchAll = Agio.Kit.CreateIgnoreButton(extra, 24, T("matlist_search_all"), function()
				MaterialList.SearchAll()
			end, { iconName = "search", iconSize = 14, restAlpha = 0.75 })
			ui.searchAll:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
			extra:SetWidth(24)
		end,
		footer = function(footer)
			ui.left = Theme.CreateText(footer, "small", "muted")
			ui.left:SetPoint("LEFT", footer, "LEFT", PAD, 0)
			ui.left:SetJustifyH("LEFT")
		end,
		relayout = PlaceChrome,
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
	ui.frame = h
	local saved = Agio.Config and type(Agio.Config.GetLayout) == "function" and Agio.Config.GetLayout(LAYOUT_KEY) or nil
	if not (type(saved) == "table" and saved.point) then
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 40, -140)
	end
	local box = CreateFrame("Frame", nil, h.content)
	box:SetAllPoints(h.content)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")
	ui.box = box
	ui.viewport = CreateFrame("Frame", nil, box)
	ui.viewport:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
	ui.viewport:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
	ui.viewport:SetClipsChildren(true)
	ui.empty = Theme.CreateText(ui.viewport, "dim", 10)
	ui.empty:SetPoint("CENTER")
	ui.empty:SetJustifyH("CENTER")
	ui.empty:SetWordWrap(true)
	-- The fold line of the complete materials: one line for all of them.
	---@class ProfMatListDoneButton: Button
	---@field _text FontString
	---@field _arrow Texture
	local doneBtn = CreateFrame("Button", nil, ui.viewport)
	doneBtn:RegisterForClicks("LeftButtonUp")
	doneBtn._text = Theme.CreateText(doneBtn, "cell", "good")
	doneBtn._text:SetPoint("LEFT", PAD, 0)
	doneBtn._arrow = doneBtn:CreateTexture(nil, "ARTWORK")
	doneBtn._arrow:SetSize(12, 12)
	doneBtn._arrow:SetPoint("RIGHT", -(PAD + 2), 0)
	doneBtn:SetScript("OnClick", function()
		showDone = not showDone
		MaterialList.Refresh()
	end)
	doneBtn:Hide()
	ui.doneBtn = doneBtn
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
	-- Only a new width changes the rows (the names wrap); the height is the list's own. While the player drags the grip the rows
	-- follow by their anchors, and the names are measured again when the drag ends.
	h:HookScript("OnSizeChanged", function()
		if Theme.Window.IsSizing(ui.viewport) then
			return
		end
		if math.floor((h:GetWidth() or 0) - EDGE * 2 + 0.5) ~= layoutW then
			MaterialList.Refresh()
		end
	end)
	Theme.Window.OnSizingEnd(h, function()
		MaterialList.Refresh()
	end)
	h.empty, h.viewport = ui.empty, ui.viewport
	h.footerLeft, h.searchAllButton, h.doneButton = ui.left, ui.searchAll, ui.doneBtn
	h:HookScript("OnShow", function()
		MaterialList.Refresh()
	end)
	Theme.Windows.Register(WINDOW_KEY, {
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
