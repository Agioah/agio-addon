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
local COST_W = 84
local BUY_W = 78
local HAVE_W = 78
local NEED_W = 84
local SOURCE_W = 58
local SOURCE_TOKEN = { Craft = "good", NPC = "warn", AH = "acc" }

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
		return tostring(toBuy) .. " " .. (Agio.Config and Agio.Config.Get and Agio.Config.Get("uiLanguage") == "en" and "to buy for the queue" or "por comprar para la cola")
	end

	--- The footer status: "N materiales · cost".
	function self.Status()
		local data = Materials()
		local count = #(data.rows or {})
		return tostring(count) .. " " .. (Agio.Config and Agio.Config.Get and Agio.Config.Get("uiLanguage") == "en" and "materials" or "materiales") .. " · " .. Money(data.totalCost)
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

	local hAction = Theme.CreateText(head, "colhead")
	hAction:SetWidth(ACTION_W)
	hAction:SetPoint("RIGHT", head, "RIGHT", -8 - GAP, 0)
	local hCost = Theme.CreateText(head, "colhead")
	hCost:SetWidth(COST_W)
	hCost:SetJustifyH("RIGHT")
	hCost:SetPoint("RIGHT", hAction, "LEFT", -GAP, 0)
	hCost:SetText(T("mat_col_cost"))
	local hBuy = Theme.CreateText(head, "colhead")
	hBuy:SetWidth(BUY_W)
	hBuy:SetJustifyH("RIGHT")
	hBuy:SetPoint("RIGHT", hCost, "LEFT", -GAP, 0)
	hBuy:SetText(T("mat_col_buy"))
	local hHave = Theme.CreateText(head, "colhead")
	hHave:SetWidth(HAVE_W)
	hHave:SetJustifyH("RIGHT")
	hHave:SetPoint("RIGHT", hBuy, "LEFT", -GAP, 0)
	hHave:SetText(T("mat_col_have"))
	local hNeed = Theme.CreateText(head, "colhead")
	hNeed:SetWidth(NEED_W)
	hNeed:SetJustifyH("RIGHT")
	hNeed:SetPoint("RIGHT", hHave, "LEFT", -GAP, 0)
	hNeed:SetText(T("mat_col_need"))
	local hSource = Theme.CreateText(head, "colhead")
	hSource:SetWidth(SOURCE_W)
	hSource:SetJustifyH("LEFT")
	hSource:SetPoint("RIGHT", hNeed, "LEFT", -GAP, 0)
	hSource:SetText(T("mat_col_source"))
	local hMaterial = Theme.CreateText(head, "colhead")
	hMaterial:SetPoint("LEFT", head, "LEFT", 24, 0)
	hMaterial:SetPoint("RIGHT", hSource, "LEFT", -GAP, 0)
	hMaterial:SetJustifyH("LEFT")
	hMaterial:SetText(T("hdr_material"))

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
	viewport:SetScript("OnSizeChanged", function()
		self.Render()
	end)

	---@param slot number
	---@return ProfMaterialRow
	local function EnsureRow(slot)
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
		b._iconBox._agioIconMask = b._icon
		Theme.Paint(b._iconBox, "itemicon")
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
		b._action = nil
		b._actionSlot = CreateFrame("Frame", nil, b)
		b._actionSlot:SetWidth(ACTION_W)
		b._actionSlot:SetPoint("RIGHT", b, "RIGHT", -GAP, 0)
		b._cost:SetPoint("RIGHT", b._actionSlot, "LEFT", -GAP, 0)
		b._buy:SetPoint("RIGHT", b._cost, "LEFT", -GAP, 0)
		b._have:SetPoint("RIGHT", b._buy, "LEFT", -GAP, 0)
		b._need:SetPoint("RIGHT", b._have, "LEFT", -GAP, 0)
		b._source:SetPoint("RIGHT", b._need, "LEFT", -GAP, 0)
		b._name:SetPoint("LEFT", b._iconBox, "RIGHT", GAP, 0)
		b._name:SetPoint("RIGHT", b._source, "LEFT", -GAP, 0)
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
		self.total:SetText(T("mat_total_buy", Money(data.totalCost)))
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 190
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		local total = #filtered
		local maxOff = math.max(0, total - visible)
		if self.offset > maxOff then
			self.offset = maxOff
		end
		if self.offset < 0 then
			self.offset = 0
		end
		if self.scroll then
			self.scroll:SetRange(total, visible)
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
			local b = self.pool[slot]
			if row then
				b = b or EnsureRow(slot)
				---@cast b ProfMaterialRow
				local itemID = tonumber(row.itemID) or tonumber(row.id)
				local itemName = MaterialName(itemID, row.name)
				b._idx = self.offset + slot
				b:SetHeight(ROW_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + ROW_H
				local need, have, buy = RowAmounts(row)
				b._itemID = itemID
				b._itemName = itemName
				local quality = itemID and Agio.ItemInfo and type(Agio.ItemInfo.Quality) == "function" and Agio.ItemInfo.Quality(itemID) or nil
				Theme.Paint(b._iconBox, "itemicon", { quality = quality })
				b._icon:SetTexture(ItemIcon(itemID))
				FitCell(b._name, itemName)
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
					b._buy:SetText(Colored(T("mat_complete"), "good"))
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
						act = Theme.Button.Create(b._actionSlot, { text = T("mat_search"), width = ACTION_W, height = 20 })
						---@cast act AgioThemeCreateButton
						act:SetPoint("RIGHT", b._actionSlot, "RIGHT", 0, 0)
						b._action = act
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
