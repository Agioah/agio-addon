-- Materials: the shopping list of the craft queue (MaterialsTab.lua, SPEC 17.6, D23).
-- Rows aggregate the queue craft trees (craft, AH and NPC sources); the section can be detached as the floating
-- "Material list" widget (MaterialList.lua). A row click (or the Search button of an AH row) sends a single
-- reagent search to the Auction House through PROFESSION_REAGENTS_SEARCH; AHFrame handles or refuses it.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local MaterialsTab = {}
Agio.UI.MaterialsTab = MaterialsTab

local ROW_H = 28
local LINE_H = 22
local GAP = 6
local ACTION_W = 64
local ACTION_PAD = 30 -- matches FitButton's default button padding (side padding + 1 px edge on both sides)
local COST_W = 84
local BUY_W = 78
local HAVE_W = 78
local NEED_W = 84
local SOURCE_W = 58
local SOURCE_TOKEN = { Craft = "good", NPC = "warn", AH = "acc" }
-- A material name that does not fit its room takes two lines: the row grows to fit them (the name wraps, it is never cut).
local ROW_H2 = 40
-- The columns' right edges, from the row's right edge: each column is anchored to the row with its own fixed offset (no cell hangs
-- on another cell, so a missing size on one cell cannot blank the rest). The header uses the same offsets.
-- The action column width is measured at runtime so the Search button never overlaps the cost column.
local function ColumnOffsets(actionW)
	local actionRight = -GAP
	local costRight = actionRight - actionW - GAP
	local buyRight = costRight - COST_W - GAP
	local haveRight = buyRight - BUY_W - GAP
	local needRight = haveRight - HAVE_W - GAP
	local sourceRight = needRight - NEED_W - GAP
	local nameRight = sourceRight - SOURCE_W - GAP
	return actionRight, costRight, buyRight, haveRight, needRight, sourceRight, nameRight
end
-- The name runs from the icon (4 px, 20 px wide, then GAP) to the source column.
local NAME_LEFT = 4 + 20 + GAP
-- The list box's inset from the header: the rows' viewport starts 1 px in and ends 8 px before the header's right edge.
local VIEW_LEFT, VIEW_RIGHT = 1, -8

local FitCell = Agio.Theme.FitCell

local MutedCell = Agio.Theme.MutedCell

---@class ProfMaterialRow: Button
---@field _bg Texture
---@field _iconBox Frame
---@field _icon Texture
---@field _name FontString
---@field _source FontString
---@field _need FontString
---@field _have FontString
---@field _buy FontString
---@field _cost FontString
---@field _actionSlot Frame
---@field _action AgioThemeCreateButton|nil
---@field _idx number|nil
---@field _itemID number|nil
---@field _itemName string|nil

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
			local ok, icon = Agio.SafeCall("prof.materials", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.materials", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
	end
	return 134400
end

---@param host Frame
---@param ctx table
---@return table instance
function MaterialsTab.Create(host, ctx)
	local Theme = Agio.Theme
	local self = {
		host = host,
		ctx = ctx,
		pool = {},
		offset = 0,
		sources = { AH = true, NPC = true, Craft = true },
	}

	local function Materials()
		if ctx.GetMaterials then
			return ctx.GetMaterials()
		end
		local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
		local CQ = Agio.CraftQueue
		if Model and type(Model.GetQueueMaterials) == "function" and CQ then
			return Model.GetQueueMaterials(CQ.GetQueue(), ctx.GetPriceOptions and ctx.GetPriceOptions() or nil, nil)
		end
		return { leaves = {}, crafts = {}, rows = {}, totalCost = 0, leavesCount = 0 }
	end

	--- The subtitle of the section: "N por comprar para la cola".
	function self.Subtitle()
		local data = Materials()
		local toBuy = 0
		for _, r in ipairs(data.rows or {}) do
			-- A sub-recipe row is crafted, not bought: only the purchase materials (the leaves) count as "to buy".
			local _, _, buy = RowAmounts(r)
			if buy > 0 and r.sourceKey ~= "craft" then
				toBuy = toBuy + 1
			end
		end
		return T("mat_to_buy_sub", toBuy)
	end

	--- The footer status: "N materiales · cost".
	function self.Status()
		local data = Materials()
		local count = #(data.rows or {})
		return T(count == 1 and "mat_count_one" or "mat_count", count) .. " · " .. Money(data.totalCost)
	end

	-- Detach button lives on the section header line (f.head, placed by Advisor.lua).
	local detach = Theme.Button.Create(host, {
		text = T("mat_detach"),
		variant = "small",
		icon = "native",
		width = 92,
		height = 24,
		onClick = function()
			local ML = Agio.UI and Agio.UI.MaterialList
			if ML and type(ML.Open) == "function" then
				ML.Open()
			else
				Agio.Log("warn", "prof.materials", "detach.unavailable", "MaterialList module is not loaded")
			end
		end,
	})
	detach:SetScript("OnEnter", function(btn)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" and type(tip.SetText) == "function" then
			tip:SetOwner(btn, "ANCHOR_RIGHT")
			tip:SetText(T("mat_detach_tip"))
			tip:Show()
		end
	end)
	detach:SetScript("OnLeave", function()
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)
	detach:Hide()
	self.detachBtn = detach

	-- Filter row: the Filtros button (its Origen group: AH, NPC and Craft, all three at first) and the total purchase money.
	local filterRow = CreateFrame("Frame", nil, host)
	filterRow:SetHeight(26)
	filterRow:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	filterRow:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
	self.filters = ctx.Filters.Track(Theme.Choice.CreateFilterButton(filterRow, {
		text = function() return T("adv_filters") end,
		groups = {
			ctx.Filters.Multi("source", ctx.Filters.SOURCE, function(id)
				return self.sources[id] == true
			end, function(id)
				self.sources[id] = not (self.sources[id] == true)
				self.Render()
			end, true),
		},
		height = 22,
	}))
	self.filters:SetPoint("LEFT", filterRow, "LEFT", 0, 0)
	self.total = Theme.CreateText(filterRow, "dim", 10)
	self.total:SetPoint("RIGHT", filterRow, "RIGHT", 0, 0)
	self.total:SetJustifyH("RIGHT")
	self.total:SetText(T("mat_total_buy", Money(0)))

	local panel = CreateFrame("Frame", nil, host)
	panel:SetPoint("TOPLEFT", filterRow, "BOTTOMLEFT", 0, -8)
	panel:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(panel, "panel")

	local head = CreateFrame("Frame", nil, panel)
	head:SetHeight(24)
	head:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")

	-- The header's cells sit on the same offsets as the row's cells.
	local hAction = Theme.CreateText(head, "colhead")
	local hCost = Theme.CreateText(head, "colhead")
	hCost:SetWidth(COST_W)
	hCost:SetJustifyH("RIGHT")
	hCost:SetText(T("mat_col_cost"))
	local hBuy = Theme.CreateText(head, "colhead")
	hBuy:SetWidth(BUY_W)
	hBuy:SetJustifyH("RIGHT")
	hBuy:SetText(T("mat_col_buy"))
	local hHave = Theme.CreateText(head, "colhead")
	hHave:SetWidth(HAVE_W)
	hHave:SetJustifyH("RIGHT")
	hHave:SetText(T("mat_col_have"))
	local hNeed = Theme.CreateText(head, "colhead")
	hNeed:SetWidth(NEED_W)
	hNeed:SetJustifyH("RIGHT")
	hNeed:SetText(T("mat_col_need"))
	local hSource = Theme.CreateText(head, "colhead")
	hSource:SetWidth(SOURCE_W)
	hSource:SetJustifyH("LEFT")
	hSource:SetText(T("mat_col_source"))
	local hMaterial = Theme.CreateText(head, "colhead")
	hMaterial:SetJustifyH("LEFT")
	hMaterial:SetText(T("hdr_material"))
	-- Hidden lines that measure material names (row height) and the Search button label (reserved action column width).
	local measureHolder = CreateFrame("Frame", nil, host)
	measureHolder:SetSize(1, 1)
	measureHolder:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	measureHolder:SetAlpha(0)
	local measureName = Theme.CreateText(measureHolder, "cell")
	measureName:SetWordWrap(false)
	measureName:SetPoint("TOPLEFT", measureHolder, "TOPLEFT", 0, 0)
	local measureAction = Theme.CreateText(measureHolder, "button", "text")
	measureAction:SetWordWrap(false)
	measureAction:SetPoint("TOPLEFT", measureHolder, "TOPLEFT", 0, 0)

	local actionW = ACTION_W
	local function ApplyHeaderLayout(w)
		local actionRight, costRight, buyRight, haveRight, needRight, sourceRight, nameRight = ColumnOffsets(w)
		hAction:SetWidth(w)
		hAction:ClearAllPoints()
		hAction:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + actionRight, 0)
		hCost:ClearAllPoints()
		hCost:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + costRight, 0)
		hBuy:ClearAllPoints()
		hBuy:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + buyRight, 0)
		hHave:ClearAllPoints()
		hHave:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + haveRight, 0)
		hNeed:ClearAllPoints()
		hNeed:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + needRight, 0)
		hSource:ClearAllPoints()
		hSource:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + sourceRight, 0)
		hMaterial:ClearAllPoints()
		hMaterial:SetPoint("LEFT", head, "LEFT", VIEW_LEFT + NAME_LEFT, 0)
		hMaterial:SetPoint("RIGHT", head, "RIGHT", VIEW_RIGHT + nameRight, 0)
	end

	---@param b ProfMaterialRow
	---@param w number
	local function ApplyRowLayout(b, w)
		local actionRight, costRight, buyRight, haveRight, needRight, sourceRight, nameRight = ColumnOffsets(w)
		b._actionSlot:SetSize(w, ROW_H)
		b._actionSlot:ClearAllPoints()
		b._actionSlot:SetPoint("RIGHT", b, "RIGHT", actionRight, 0)
		b._cost:ClearAllPoints()
		b._cost:SetPoint("RIGHT", b, "RIGHT", costRight, 0)
		b._buy:ClearAllPoints()
		b._buy:SetPoint("RIGHT", b, "RIGHT", buyRight, 0)
		b._have:ClearAllPoints()
		b._have:SetPoint("RIGHT", b, "RIGHT", haveRight, 0)
		b._need:ClearAllPoints()
		b._need:SetPoint("RIGHT", b, "RIGHT", needRight, 0)
		b._source:ClearAllPoints()
		b._source:SetPoint("RIGHT", b, "RIGHT", sourceRight, 0)
		b._name:ClearAllPoints()
		b._name:SetPoint("LEFT", b, "LEFT", NAME_LEFT, 0)
		b._name:SetPoint("RIGHT", b, "RIGHT", nameRight, 0)
	end

	---@param w number
	local function ApplyLayout(w)
		actionW = w
		ApplyHeaderLayout(w)
		for i = 1, #self.pool do
			ApplyRowLayout(self.pool[i], w)
		end
	end

	---@return number
	local function MeasureActionWidth()
		measureAction:SetText(T("mat_search"))
		local textW = Theme.MeasureText(measureAction, 0) or 0
		return math.max(ACTION_W, math.ceil(textW + ACTION_PAD))
	end

	ApplyHeaderLayout(MeasureActionWidth())
	actionW = MeasureActionWidth()

	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")

	local viewport = CreateFrame("Frame", nil, box)
	viewport:SetPoint("TOPLEFT", 1, -1)
	viewport:SetPoint("BOTTOMRIGHT", -8, 1)
	viewport:SetClipsChildren(true)
	self.viewport = viewport

	local empty = Theme.CreateText(viewport, "dim", 10)
	empty:SetPoint("CENTER")
	self.empty = empty

	if Agio.UI and Agio.UI.CreateSlimScrollBar then
		self.scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				self.offset = math.floor(value + 0.5)
				self.Render()
			end,
		})
		if self.scroll then
			self.scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			self.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end
	box:SetScript("OnMouseWheel", function(_, delta)
		self.offset = self.offset - (delta or 0) * 3
		self.Render()
	end)
	local lastHeights = {} ---@type number[]
	local lastFiltered = {} ---@type table[]
	local lastLayoutW, lastLayoutVis = nil, nil
	local sizingDirty = false
	local EnsureRow

	local function CountVisible(viewH)
		local total = #lastFiltered
		local visible, acc = 0, 0
		for i = self.offset + 1, total do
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
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 190
		end
		local curW = math.floor((viewport:GetWidth() or 0) + 0.5)
		local visible = CountVisible(viewH)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		lastLayoutW, lastLayoutVis = curW, visible
		if self.scroll then
			self.scroll:SetRange(#lastFiltered, math.max(1, visible))
			self.scroll:SetOffset(self.offset, true)
		end
		local y = 0
		for slot = 1, visible do
			local row = lastFiltered[self.offset + slot]
			local h = lastHeights[self.offset + slot] or ROW_H
			if row then
				local b = self.pool[slot] or EnsureRow(slot)
				b:SetHeight(h)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + h
				b:Show()
			elseif self.pool[slot] then
				self.pool[slot]:Hide()
			end
		end
		for i = visible + 1, #self.pool do
			self.pool[i]:Hide()
		end
	end

	viewport:SetScript("OnSizeChanged", function()
		if Theme.Window and Theme.Window.IsSizing and Theme.Window.IsSizing(viewport) then
			if not sizingDirty then
				sizingDirty = true
				viewport:SetScript("OnUpdate", function(s)
					s:SetScript("OnUpdate", nil)
					sizingDirty = false
					LightLayout()
				end)
			end
			LightLayout()
			return
		end
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 190
		end
		local curW = math.floor((viewport:GetWidth() or 0) + 0.5)
		local visible = CountVisible(viewH)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		self.Render()
	end)

	local topWin = host
	while topWin and topWin.GetParent and topWin:GetParent() and topWin:GetParent() ~= _G.UIParent do
		topWin = topWin:GetParent()
	end
	if topWin and Theme.Window and Theme.Window.OnSizingEnd then
		Theme.Window.OnSizingEnd(topWin, function()
			viewport:SetScript("OnUpdate", nil)
			sizingDirty = false
			lastLayoutW, lastLayoutVis = nil, nil
			self.Render()
		end)
	end

	--- The height of a material row: two lines when its name does not fit the room (the name wraps and the row grows), else one.
	---@param measure FontString a hidden line of the name's font
	---@param row table a material row
	---@param room number the width the name has in a row
	---@return number
	local function RowHeightOf(measure, row, room)
		local itemID = tonumber(row.itemID) or tonumber(row.id)
		measure:SetText(MaterialName(itemID, row.name))
		local w = Agio.Theme.MeasureText(measure, 0) or 0
		return w > room and ROW_H2 or ROW_H
	end
	---@param slot number
	---@return ProfMaterialRow
	EnsureRow = function(slot)
		local b = self.pool[slot]
		if b then
			return b
		end
		b = CreateFrame("Button", nil, viewport)
		---@cast b ProfMaterialRow
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		b._iconBox = CreateFrame("Frame", nil, b)
		b._iconBox:SetSize(20, 20)
		b._iconBox:SetPoint("LEFT", 4, 0)
		b._icon = b._iconBox:CreateTexture(nil, "ARTWORK")
		b._icon:SetPoint("TOPLEFT", 1, -1)
		b._icon:SetPoint("BOTTOMRIGHT", -1, 1)
		b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		Theme.PaintItemIcon(b._iconBox, nil, b._icon)
		b._name = Theme.CreateText(b, "cell")
		b._name:SetJustifyH("LEFT")
		b._name:SetWordWrap(false)
		b._source = Theme.CreateText(b, "cell")
		b._source:SetWidth(SOURCE_W)
		b._source:SetJustifyH("LEFT")
		b._need = Theme.CreateText(b, "cell")
		b._need:SetWidth(NEED_W)
		b._need:SetJustifyH("RIGHT")
		b._have = Theme.CreateText(b, "cell")
		b._have:SetWidth(HAVE_W)
		b._have:SetJustifyH("RIGHT")
		b._buy = Theme.CreateText(b, "cell")
		b._buy:SetWidth(BUY_W)
		b._buy:SetJustifyH("RIGHT")
		b._cost = Theme.CreateText(b, "cell")
		b._cost:SetWidth(COST_W)
		b._cost:SetJustifyH("RIGHT")
		b._actionSlot = CreateFrame("Frame", nil, b)
		ApplyRowLayout(b, actionW)
		b:SetScript("OnEnter", function(row)
			local acc = Theme.Token("acc")
			Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.22)
			if row._itemID and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
				Agio.Kit.ShowItemTooltip(row, { itemID = row._itemID, id = row._itemID, name = row._itemName })
			end
		end)
		b:SetScript("OnLeave", function(row)
			Theme.Stripe(row._bg, row._idx % 2 == 0, 0.24, 0.10)
			if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
				Agio.Kit.HideItemTooltip()
			end
		end)
		self.pool[slot] = b
		return b
	end

	--- Renders the material rows.
	function self.Render()
		if not self.host then
			return
		end
		local data = Materials()
		local all = data.rows or {}
		local filtered = {}
		for i = 1, #all do
			local row = all[i]
			if self.sources[row.source] ~= false then
				filtered[#filtered + 1] = row
			end
		end
		local searchLabel = T("mat_search")
		local nextActionW = MeasureActionWidth()
		if nextActionW ~= actionW then
			ApplyLayout(nextActionW)
		end
		local _, _, _, _, _, _, nameRight = ColumnOffsets(actionW)
		self.total:SetText(T("mat_total_buy", Money(data.totalCost)))
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 190
		end
		local total = #filtered
		-- Each row's height: two lines for a name that does not fit its room, measured once per draw.
		local viewW = viewport:GetWidth() or 0
		local room = viewW > 0 and (viewW + nameRight - NAME_LEFT) or math.huge
		local heights = {}
		for i = 1, total do
			heights[i] = RowHeightOf(measureName, filtered[i], room)
		end
		-- The last offset that still fills the list: the rows above it are scrolled off.
		local maxOff, used = total, 0
		while maxOff > 0 and used + heights[maxOff] <= viewH do
			used = used + heights[maxOff]
			maxOff = maxOff - 1
		end
		if self.offset > maxOff then
			self.offset = maxOff
		end
		if self.offset < 0 then
			self.offset = 0
		end
		-- The rows that fit from the first one shown.
		local visible, acc = 0, 0
		for i = self.offset + 1, total do
			if visible > 0 and acc + heights[i] > viewH then
				break
			end
			acc = acc + heights[i]
			visible = visible + 1
		end
		lastHeights = heights
		lastFiltered = filtered
		lastLayoutW = math.floor((viewport:GetWidth() or 0) + 0.5)
		lastLayoutVis = visible
		if self.scroll then
			self.scroll:SetRange(total, math.max(1, visible))
			self.scroll:SetOffset(self.offset, true)
		end
		local showEmpty = total == 0
		empty:SetShown(showEmpty)
		if showEmpty then
			empty:SetText(#all == 0 and T("mat_empty_queue") or T("mat_empty_source"))
		end
		local y = 0
		for slot = 1, visible do
			local row = filtered[self.offset + slot]
			local h = heights[self.offset + slot] or ROW_H
			local b = self.pool[slot]
			if row then
				b = b or EnsureRow(slot)
				---@cast b ProfMaterialRow
				local itemID = tonumber(row.itemID) or tonumber(row.id)
				local itemName = MaterialName(itemID, row.name)
				b._idx = self.offset + slot
				b:SetHeight(h)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + h
				local need, have, buy = RowAmounts(row)
				b._itemID = itemID
				b._itemName = itemName
				local quality = itemID and Agio.ItemInfo and type(Agio.ItemInfo.Quality) == "function" and Agio.ItemInfo.Quality(itemID) or nil
				Theme.PaintItemIcon(b._iconBox, quality)
				b._icon:SetTexture(ItemIcon(itemID))
				-- The name is the whole text: it wraps to a second line when it does not fit, and is never cut.
				b._name:SetText(itemName)
				b._name:SetWordWrap(true)
				b._name:SetMaxLines(2)
				if quality and Theme.QualityColor then
					b._name:SetTextColor(Theme.QualityColor(quality))
				else
					local tc = Theme.Token("text")
					Theme.SetTextColor(b._name, tc[1], tc[2], tc[3], tc[4])
				end
				FitCell(b._source, SourceTag(row.source))
				b._need:SetText(tostring(need))
				MutedCell(b._need)
				b._have:SetText(tostring(have))
				MutedCell(b._have)
				if buy <= 0 then
					b._buy:SetText(Colored(T((row.mail or 0) > 0 and "mat_in_mail" or "mat_complete"), "good"))
					b._cost:SetText("—")
				else
					b._buy:SetText(Colored("×" .. tostring(buy), "acc"))
					b._cost:SetText(row.cost ~= nil and Money(row.cost) or "—")
				end
				b:SetScript("OnClick", function()
					if buy <= 0 then
						return
					end
					if ctx.SearchItem and itemID then
						ctx.SearchItem(itemID, itemName, buy)
					end
				end)
				-- The Buscar button exists only for AH rows with units left to buy.
				if row.source == "AH" and buy > 0 then
					local act = b._action
					if not act then
						act = Theme.Button.Create(b._actionSlot, { text = searchLabel, width = ACTION_W, height = 20 })
						---@cast act AgioThemeCreateButton
						act:SetPoint("RIGHT", b._actionSlot, "RIGHT", 0, 0)
						b._action = act
					elseif act.GetText and act.SetText and act:GetText() ~= searchLabel then
						act:SetText(searchLabel)
					end
					if type(act.GetWidth) == "function" then
						local actualW = math.ceil(act:GetWidth() or 0)
						if actualW > actionW then
							ApplyLayout(actualW)
						end
					end
					act:SetScript("OnClick", function()
						if ctx.SearchItem and itemID then
							ctx.SearchItem(itemID, itemName, buy)
						end
					end)
					act:Show()
				elseif b._action then
					b._action:Hide()
				end
				Theme.Stripe(b._bg, (self.offset + slot) % 2 == 0, 0.24, 0.10)
				b:Show()
			elseif b then
				b:Hide()
			end
		end
		for i = visible + 1, #self.pool do
			self.pool[i]:Hide()
		end
	end

	--- Redraws the material table.
	function self.Refresh()
		self.Render()
	end

	--- Called by Advisor when the queue or checked materials change.
	function self.OnQueueChanged()
		if self.host and self.host.IsShown and self.host:IsShown() then
			self.Render()
		end
	end

	-- Follow live bag changes (one refresh per burst, only while shown).
	local bagDirty = false
	local bagPending = false
	local function TabVisible()
		if not self.host then
			return false
		end
		local advisor = Agio.UI and Agio.UI.ProfitAdvisor
		if advisor and type(advisor.IsShown) == "function" and not advisor.IsShown() then
			return false
		end
		if type(self.host.IsVisible) == "function" then
			return self.host:IsVisible() == true
		end
		return self.host.IsShown ~= nil and self.host:IsShown() == true
	end
	if host and type(host.HookScript) == "function" then
		host:HookScript("OnShow", function()
			if bagDirty then
				bagDirty = false
				self.Render()
			end
		end)
	end
	if Agio.Inventory and type(Agio.Inventory.Subscribe) == "function" then
		Agio.Inventory.Subscribe(function()
			if not TabVisible() then
				bagDirty = true
				return
			end
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				if bagPending then
					return
				end
				bagPending = true
				_G.C_Timer.After(0, function()
					bagPending = false
					if TabVisible() then
						self.Render()
					else
						bagDirty = true
					end
				end)
			else
				self.Render()
			end
		end)
	end

	if not ctx.managedItemInfo and Agio.Events then
		local itemInfoPending = false
		local function OnItemInfoReady(success)
			if success == false then
				return
			end
			if not (self.host and self.host.IsShown and self.host:IsShown()) or itemInfoPending then
				return
			end
			itemInfoPending = true
			local function Flush()
				itemInfoPending = false
				if self.host and self.host.IsShown and self.host:IsShown() then
					self.Refresh()
				end
			end
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(0.2, function()
					Agio.SafeCall("prof.materials", "iteminfo.flush", Flush)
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

	if Theme.Text and type(Theme.Text.OnFontsChanged) == "function" then
		Theme.Text.OnFontsChanged(function()
			local nextW = MeasureActionWidth()
			if nextW ~= actionW then
				ApplyLayout(nextW)
			end
			if self.host and self.host.IsShown and self.host:IsShown() then
				self.Render()
			end
		end)
	end

	-- The guided tour's zones (UI/Tours/Professions.lua): read live by the tour, never changed by it.
	self.tourParts = {
		detach = self.detachBtn,
		filters = self.filters,
		total = self.total,
		head = head,
		rows = box,
		empty = empty,
	}
	return self
end

return MaterialsTab
