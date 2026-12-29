-- Craft queue aside panel (QueueAside.lua, SPEC §3, §5): queue summary, enchant target slot, Craft/Enchant Next,
-- Materials button, Clear queue confirmation, and calculation settings card.
-- Lives inside the Recipes section's right aside (ui.asideHosts.recipes).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local QueueAside = {}
Agio.UI.QueueAside = QueueAside

local ASIDE_W = 248
local QUEUE_EMPTY_TOP, QUEUE_EMPTY_H = 26, 60
local ASIDE_LINE_H = 26
local ICON_SIZE, NAME_X, NAME_QTY_GAP, QTY_GAIN_GAP = 18, 24, 4, 8
local GAIN_COL_MIN_W, GAIN_COL_PAD, LINE_PAD_Y = 44, 2, 6
local EMPTY_ICON, EMPTY_GAP, EMPTY_LINE_H, EMPTY_PAD_X = 28, 8, 16.8, 20
local CRAFT_REFUSED_KEYS = {
	invalid = "queue_craft_invalid",
	no_character = "queue_no_character",
	in_combat = "queue_enchant_in_combat",
	targeting = "queue_enchant_targeting",
	casting = "queue_enchant_casting",
	target_mismatch = "queue_enchant_target_mismatch",
	send_failed = "queue_craft_refused",
	no_api = "queue_craft_refused",
	no_materials = "queue_craft_all_none_tip",
	busy = "queue_craft_busy",
}

---@class ProfQueueCraftButton: AgioThemeButton
---@field _disabled boolean|nil
---@field _tooltip string|nil

---@class ProfQueueEnchantSlot: Button
---@field _icon Texture
---@field _label FontString
---@field _clear ProfQueueIconButton
---@field _target table|nil
---@field _recipeID number|nil

---@class ProfQueueIconButton: Button
---@field _disabled boolean|nil
---@field _recipeID number|nil
---@field _tooltip string|nil
---@field _max number|nil

---@class AgioQueueEmptyState: Frame
---@field icon Texture
---@field text FontString
---@field SetMessage fun(self: AgioQueueEmptyState, text: string)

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

---@param value number|nil
---@return string
local function SignedMoney(value)
	local v = tonumber(value) or 0
	return Agio.Money.FormatCompact(v, true)
end

---@param name string|nil
---@param quality number|nil
---@return string
local function QualityColoredName(name, quality)
	local label = tostring(name or "")
	local q = tonumber(quality)
	if q and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[q] then
		local c = _G.ITEM_QUALITY_COLORS[q]
		if type(c.hex) == "string" and c.hex ~= "" then
			return c.hex .. label .. "|r"
		end
	end
	return label
end

---@param itemID number|nil
---@param fallbackIcon number|string|nil
---@return number|string
local function ItemIcon(itemID, fallbackIcon)
	local id = tonumber(itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("prof.queue", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.queue", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		return 134400
	end
	if (type(fallbackIcon) == "number" and fallbackIcon > 0) or (type(fallbackIcon) == "string" and fallbackIcon ~= "") then
		return fallbackIcon
	end
	return 134400
end

---@param parent Frame
---@param text any
---@param width number|nil
---@param onClick fun()|nil
---@param opts table|nil
---@return AgioThemeButton|Button
local function Button(parent, text, width, onClick, opts)
	local o = type(opts) == "table" and opts or {}
	return Agio.Theme.Button.Create(parent, {
		text = text,
		width = width or 120,
		height = o.height or 28,
		variant = o.variant,
		icon = o.icon,
		onClick = onClick,
		guard = o.guard,
	})
end

---@param box AgioQueueEmptyState
---@param width number
local function LayoutEmpty(box, width)
	box.text:SetWidth(math.max(40, width))
	local textH = box.text:GetStringHeight()
	if type(textH) ~= "number" or textH < 1 then
		textH = EMPTY_LINE_H
	end
	local total = EMPTY_ICON + EMPTY_GAP + textH
	box.icon:ClearAllPoints()
	box.icon:SetPoint("TOP", box, "CENTER", 0, total / 2)
	box.text:ClearAllPoints()
	box.text:SetPoint("TOP", box.icon, "BOTTOM", 0, -EMPTY_GAP)
end

---@param parent Frame
---@param iconName string
---@return AgioQueueEmptyState box
local function NewEmptyState(parent, iconName)
	local Theme = Agio.Theme
	local box = _G.CreateFrame("Frame", nil, parent)
	---@cast box AgioQueueEmptyState
	box.icon = box:CreateTexture(nil, "ARTWORK")
	box.icon:SetSize(EMPTY_ICON, EMPTY_ICON)
	if Theme.Icons then
		Theme.Icons.Bind(box.icon, iconName, "muted")
	end
	box.text = Theme.CreateText(box, "body", "muted")
	box.text:SetJustifyH("CENTER")
	box.text:SetWordWrap(true)
	function box.SetMessage(self, text)
		self.text:SetText(text)
		LayoutEmpty(self, self:GetWidth() - 2 * EMPTY_PAD_X)
	end
	return box
end

---@param asideHost Frame
---@param ctx table
---@return table instance
function QueueAside.Create(asideHost, ctx)
	local CQ = Agio.CraftQueue
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local Theme = Agio.Theme
	local aside = {
		asideHost = asideHost,
		ctx = ctx,
		lines = {},
	}

	local function GetRecipeRow(recipeID)
		local row = ctx.GetRow and ctx.GetRow(recipeID) or nil
		if not row and Model and type(Model.GetCachedRow) == "function" then
			row = Model.GetCachedRow(recipeID)
		end
		if not row and Model and type(Model.BuildRow) == "function" then
			local opts = ctx.GetPriceOptions and ctx.GetPriceOptions() or nil
			row = Model.BuildRow(recipeID, opts)
		end
		return row
	end

	local function QueueItems()
		local queue = CQ and CQ.GetQueue() or {}
		local items = {}
		local totalCost, totalGain = 0, 0
		for i = 1, #queue do
			local entry = queue[i]
			local recipeID = tonumber(entry and entry.recipeID)
			local count = tonumber(entry and entry.count) or 0
			if recipeID and count > 0 then
				local row = GetRecipeRow(recipeID)
				local names = Agio.MODULES and Agio.MODULES.HubNames
				local name = row and row.name
					or (names and type(names.RecipeName) == "function" and names.RecipeName(recipeID))
					or tostring(recipeID)
				local cost = row and (tonumber(row.cost) or 0) or 0
				local gain = row and row.complete == true and (tonumber(row.profit) or 0) or nil
				items[#items + 1] = {
					recipeID = recipeID,
					count = count,
					name = name,
					cost = cost,
					gain = gain,
					row = row,
					icon = (entry and entry.icon) or (row and row.icon) or nil,
					maxCrafts = Model and type(Model.MaxCrafts) == "function" and Model.MaxCrafts(recipeID, { tree = row and row.tree }) or nil,
				}
				totalCost = totalCost + cost * count
				if gain then
					totalGain = totalGain + gain * count
				end
			end
		end
		return items, totalCost, totalGain
	end

	aside.title = Theme.CreateText(asideHost, "colhead", "muted")
	aside.title:SetText(Theme.Text.Upper(T("craft_queue")))
	aside.title:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, 0)
	aside.emptyText = NewEmptyState(asideHost, "info")
	aside.sep = asideHost:CreateTexture(nil, "ARTWORK")
	aside.sep:SetHeight(1)
	aside.sep:SetWidth(ASIDE_W)
	Theme.Color(aside.sep, "line", 1)
	aside.sep:Hide()
	aside.totalCostL = Theme.CreateText(asideHost, "dim", 11)
	aside.totalCostL:SetJustifyH("LEFT")
	aside.totalCostV = Theme.CreateText(asideHost, "text", 11)
	aside.totalCostV:SetJustifyH("RIGHT")
	aside.totalGainL = Theme.CreateText(asideHost, "dim", 11)
	aside.totalGainL:SetJustifyH("LEFT")
	aside.totalGainV = Theme.CreateText(asideHost, "text", 11)
	aside.totalGainV:SetJustifyH("RIGHT")

	local RefreshAside

	-- Enchant target slot (shown above Craft Next only when the next queued recipe is an enchant on an item).
	local slot = CreateFrame("Button", nil, asideHost) --[[@as ProfQueueEnchantSlot]]
	slot:SetSize(ASIDE_W, 32)
	Theme.Paint(slot, "inset")
	slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	slot._icon = slot:CreateTexture(nil, "ARTWORK")
	slot._icon:SetSize(22, 22)
	slot._icon:SetPoint("LEFT", slot, "LEFT", 5, 0)
	slot._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	slot._label = Theme.CreateText(slot, "text", 11)
	slot._label:SetJustifyH("LEFT")
	slot._label:SetWordWrap(false)
	slot._label:SetPoint("LEFT", slot._icon, "RIGHT", 6, 0)
	slot._label:SetPoint("RIGHT", slot, "RIGHT", -24, 0)
	slot._clear = Agio.Kit.CreateIgnoreButton(slot, 18, T("queue_enchant_target_clear_tip"), function()
		if Agio.CraftQueue and type(Agio.CraftQueue.ClearEnchantTarget) == "function" then
			Agio.CraftQueue.ClearEnchantTarget()
		end
		RefreshAside()
	end, { iconName = "close", iconSize = 12 }) --[[@as ProfQueueIconButton]]
	slot._clear:SetPoint("RIGHT", slot, "RIGHT", -6, 0)

	local function OpenEnchantMenu()
		if not slot._recipeID or not Agio.CraftQueue or type(Agio.CraftQueue.GetEnchantCandidates) ~= "function" then
			return
		end
		if not Theme.Menu or type(Theme.Menu.Show) ~= "function" then
			return
		end
		local list = Agio.CraftQueue.GetEnchantCandidates(slot._recipeID)
		local menuItems = {}
		local function AppendGroup(headerKey, entries)
			menuItems[#menuItems + 1] = { header = T(headerKey) }
			if #entries == 0 then
				menuItems[#menuItems + 1] = { label = T("queue_enchant_no_items"), disabled = true }
				return
			end
			for i = 1, #entries do
				local entry = entries[i]
				local text = QualityColoredName(entry.name, entry.quality)
				if entry.hasEnchant then
					text = text .. " · " .. (entry.currentEnchant and T("queue_enchant_current", entry.currentEnchant) or T("queue_enchanted"))
				end
				menuItems[#menuItems + 1] = {
					label = text,
					texture = entry.icon or 134400,
					onClick = function()
						Agio.CraftQueue.SetEnchantTarget(entry)
						RefreshAside()
					end,
				}
			end
		end
		AppendGroup("queue_enchant_equipped", list.equipped or {})
		menuItems[#menuItems + 1] = { separator = true }
		AppendGroup("queue_enchant_bags", list.bags or {})
		Theme.Menu.Show(slot, menuItems)
	end

	slot:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if Agio.CraftQueue and type(Agio.CraftQueue.ClearEnchantTarget) == "function" then
				Agio.CraftQueue.ClearEnchantTarget()
			end
			RefreshAside()
			return
		end
		local getCursor = _G["GetCursorInfo"]
		if type(getCursor) == "function" and getCursor() == "item" then
			if Agio.CraftQueue and type(Agio.CraftQueue.SetEnchantTargetFromCursor) == "function" then
				Agio.CraftQueue.SetEnchantTargetFromCursor()
				RefreshAside()
			end
			return
		end
		OpenEnchantMenu()
	end)
	slot:SetScript("OnReceiveDrag", function()
		if Agio.CraftQueue and type(Agio.CraftQueue.SetEnchantTargetFromCursor) == "function" then
			Agio.CraftQueue.SetEnchantTargetFromCursor()
			RefreshAside()
		end
	end)
	slot:SetScript("OnEnter", function()
		if slot._target and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(slot, slot._target)
			if slot._target.hasEnchant and _G.GameTooltip then
				local warn = slot._target.currentEnchant
					and T("queue_enchant_will_replace", slot._target.currentEnchant)
					or T("queue_enchant_will_replace_unknown")
				if type(_G.GameTooltip.AddLine) == "function" then
					_G.GameTooltip:AddLine(warn, 1, 0.72, 0.25)
					if type(_G.GameTooltip.Show) == "function" then
						_G.GameTooltip:Show()
					end
				end
			end
		elseif Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
			Theme.Tooltip.Show(slot, T("queue_enchant_target_tip"))
		end
	end)
	slot:SetScript("OnLeave", function()
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		end
		if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
			Theme.Tooltip.Hide()
		end
	end)
	slot:Hide()
	aside.enchantSlot = slot

	--- The click of a craft button: sends the craft the button starts (CraftNext or CraftAll), toasts a refusal and refreshes
	--- the aside. The caller has checked that the button is enabled.
	---@param send fun(queue: table[]): boolean, string|nil
	local function SendCraft(send)
		if not Agio.CraftQueue then
			return
		end
		local ok, reason = send(Agio.CraftQueue.GetQueue())
		if not ok and reason == "empty" and Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T("queue_empty"), "info")
		end
		local refusedKey = CRAFT_REFUSED_KEYS[reason]
		if not ok and refusedKey and Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T(refusedKey), "warn")
		end
		RefreshAside()
		if ctx.UpdateChrome then
			ctx.UpdateChrome()
		end
	end

	-- Craft all (primary): one hardware click sends one craft call for the most the bags allow of the first craftable recipe.
	-- Its state (text, disabled, tooltip) is set by RefreshCraftAll.
	local craftAllBtn = Button(asideHost, T("queue_craft_all_none"), ASIDE_W, function()
		if aside.craftAllBtn._disabled then
			return
		end
		SendCraft(function(queue)
			return Agio.CraftQueue.CraftAll(queue)
		end)
	end, { variant = "primary", icon = "hammer", height = 28, guard = false }) -- guard = false: CraftAll starts a craft (C_TradeSkillUI), a protected action on a hardware click.
	aside.craftAllBtn = craftAllBtn --[[@as ProfQueueCraftButton]]
	aside.craftAllBtn:HookScript("OnEnter", function()
		if aside.craftAllBtn._tooltip and Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
			Theme.Tooltip.Show(aside.craftAllBtn, aside.craftAllBtn._tooltip)
		end
	end)
	aside.craftAllBtn:HookScript("OnLeave", function()
		if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
			Theme.Tooltip.Hide()
		end
	end)

	-- Craft Next (secondary): one craft of the first queued recipe, from the hardware click.
	local craftBtn = Button(asideHost, T("adv_craft_next"), ASIDE_W, function()
		if aside.craftBtn._disabled then
			return
		end
		SendCraft(function(queue)
			return Agio.CraftQueue.CraftNext(queue)
		end)
	end, { icon = "hammer", height = 30, guard = false }) -- guard = false: CraftNext starts a craft (C_TradeSkillUI), a protected action on a hardware click.
	aside.craftBtn = craftBtn --[[@as ProfQueueCraftButton]]
	aside.craftBtn:HookScript("OnEnter", function()
		if aside.craftBtn._tooltip and Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
			Theme.Tooltip.Show(aside.craftBtn, aside.craftBtn._tooltip)
		end
	end)
	aside.craftBtn:HookScript("OnLeave", function()
		if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
			Theme.Tooltip.Hide()
		end
	end)
	aside.nextNote = Theme.CreateText(asideHost, "dim", 10)
	aside.nextNote:SetWidth(ASIDE_W)
	aside.nextNote:SetJustifyH("LEFT")
	aside.nextNote:SetWordWrap(true)

	aside.matsBtn = Button(asideHost, T("queue_btn_matlist"), ASIDE_W, function()
		if ctx.SwitchSection then
			ctx.SwitchSection("materials")
		end
	end, { icon = "list", height = 28 })
	aside.clearBtn = Button(asideHost, T("queue_btn_clear"), ASIDE_W, function()
		if not Agio.CraftQueue then
			return
		end
		if Agio.CraftQueue.RecipeCount() == 0 then
			if Agio.Kit and Agio.Kit.Notify then
				Agio.Kit.Notify(T("queue_empty"), "info")
			end
			return
		end
		local function DoClear()
			Agio.CraftQueue.Clear()
			RefreshAside()
			if ctx.UpdateChrome then
				ctx.UpdateChrome()
			end
		end
		if Theme.Dialog and type(Theme.Dialog.Confirm) == "function" then
			Theme.Dialog.Confirm(T("queue_clear_title"), T("queue_clear_confirm"), DoClear)
		else
			DoClear()
		end
	end, { variant = "danger", icon = "trash", height = 28 })

	local function AsideLine(i)
		local line = aside.lines[i]
		if not line then
			local row = CreateFrame("Frame", nil, asideHost)
			row:SetSize(ASIDE_W, ASIDE_LINE_H)
			local iconBox = CreateFrame("Frame", nil, row)
			iconBox:SetSize(ICON_SIZE, ICON_SIZE)
			iconBox:SetPoint("LEFT", row, "LEFT", 0, 0)
			local iconTex = iconBox:CreateTexture(nil, "ARTWORK")
			iconTex:SetPoint("TOPLEFT", 1, -1)
			iconTex:SetPoint("BOTTOMRIGHT", -1, 1)
			iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			Theme.PaintItemIcon(iconBox, nil, iconTex)
			local gain = Theme.CreateText(row, "text", 11)
			gain:SetJustifyH("RIGHT")
			gain:SetPoint("RIGHT", row, "RIGHT", 0, 0)
			local qty = Theme.CreateText(row, "dim", 11)
			qty:SetJustifyH("RIGHT")
			local name = Theme.CreateText(row, "text", 11)
			name:SetJustifyH("LEFT")
			name:SetWordWrap(true)
			if name.SetMaxLines then
				name:SetMaxLines(2)
			end
			name:SetPoint("LEFT", row, "LEFT", NAME_X, 0)
			line = { row = row, iconBox = iconBox, icon = iconTex, name = name, qty = qty, gain = gain }
			-- The shared item tooltip of the line (its crafted item, or the recipe's own spell), with the Max of the recipe.
			row:SetScript("OnEnter", function()
				if line.tip and Agio.Kit and type(Agio.Kit.ShowCraftableItemTooltip) == "function" then
					Agio.Kit.ShowCraftableItemTooltip(row, line.tip, line.maxCrafts)
				end
			end)
			row:SetScript("OnLeave", function()
				if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
					Agio.Kit.HideItemTooltip()
				end
			end)
			aside.lines[i] = line
		end
		return line
	end

	local function PlaceLeft(widget, y)
		widget:ClearAllPoints()
		widget:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, -y)
	end
	local function PlaceRight(widget, y)
		widget:ClearAllPoints()
		widget:SetPoint("TOPRIGHT", asideHost, "TOPRIGHT", 0, -y)
	end

	-- Calculation settings card pinned at the bottom of the queue aside.
	local settingsBox = CreateFrame("Frame", nil, asideHost)
	settingsBox:SetHeight(76)
	settingsBox:SetPoint("BOTTOMLEFT", asideHost, "BOTTOMLEFT", 0, 0)
	settingsBox:SetPoint("BOTTOMRIGHT", asideHost, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(settingsBox, "panel")
	local setTitle = Theme.CreateText(settingsBox, "colhead", "muted")
	setTitle:SetPoint("TOPLEFT", settingsBox, "TOPLEFT", 12, -10)
	Theme.Text.SetComposed(setTitle, function() return Theme.Text.Upper(T("adv_settings")) end)
	local setFeeL = Theme.CreateText(settingsBox, "dim", 11)
	setFeeL:SetPoint("TOPLEFT", setTitle, "BOTTOMLEFT", 0, -8)
	setFeeL:SetJustifyH("LEFT")
	Theme.Text.SetComposed(setFeeL, function() return T("adv_set_fee") end)
	local setFeeV = Theme.CreateText(settingsBox, "text", 11)
	setFeeV:SetPoint("RIGHT", settingsBox, "RIGHT", -12, 0)
	setFeeV:SetPoint("TOP", setFeeL, "TOP", 0, 0)
	setFeeV:SetJustifyH("RIGHT")
	local setAgeL = Theme.CreateText(settingsBox, "dim", 11)
	setAgeL:SetPoint("TOPLEFT", setFeeL, "BOTTOMLEFT", 0, -6)
	setAgeL:SetJustifyH("LEFT")
	Theme.Text.SetComposed(setAgeL, function() return T("adv_set_age") end)
	local setAgeV = Theme.CreateText(settingsBox, "text", 11)
	setAgeV:SetPoint("RIGHT", settingsBox, "RIGHT", -12, 0)
	setAgeV:SetPoint("TOP", setAgeL, "TOP", 0, 0)
	setAgeV:SetJustifyH("RIGHT")
	local function UpdateSettingsCard()
		local cfg = Agio.Config
		local fee = cfg and type(cfg.Get) == "function" and tonumber(cfg.Get("profHubAHFeePct")) or 0
		local age = cfg and type(cfg.Get) == "function" and tonumber(cfg.Get("profHubMinDataAgeDays")) or 7
		Theme.Text.SetComposed(setFeeV, function()
			return (not fee or fee == 0) and T("adv_set_fee_auto") or (tostring(fee) .. "%")
		end)
		Theme.Text.SetComposed(setAgeV, function() return T("adv_set_age_value", age or 7) end)
	end

	--- Sets Craft all from the bags and the queue: the recipe and count it would make (GetCraftAll). Busy (a craft is pending or
	--- the player is casting) and nothing to make both disable it, each with its reason in the tooltip. The state is read on every
	--- refresh, so a stale pending craft that expired is no longer shown as busy.
	---@param items table[]
	local function RefreshCraftAll(items)
		local CQ = Agio.CraftQueue
		local busy = CQ ~= nil and CQ.IsCraftAllBusy() == true
		local recipeID, n = nil, 0
		if CQ then
			recipeID, n = CQ.GetCraftAll(CQ.GetQueue())
		end
		n = n or 0
		local btn = aside.craftAllBtn
		if busy then
			btn:SetText(n > 0 and T("queue_craft_all", n) or T("queue_craft_all_none"))
			btn._disabled = true
			btn._tooltip = T("queue_craft_busy")
		elseif n <= 0 then
			btn:SetText(T("queue_craft_all_none"))
			btn._disabled = true
			btn._tooltip = T("queue_craft_all_none_tip")
		else
			local name = tostring(recipeID)
			for i = 1, #items do
				if items[i].recipeID == recipeID then
					name = tostring(items[i].name)
				end
			end
			btn:SetText(T("queue_craft_all", n))
			btn._disabled = false
			btn._tooltip = T("queue_craft_all_tip", n, name)
		end
		btn:SetAlpha(btn._disabled and 0.45 or 1)
		btn:SetWidth(ASIDE_W)
	end

	--- Updates the aside from the queue.
	RefreshAside = function()
		UpdateSettingsCard()
		local items, totalCost, totalGain = QueueItems()
		if #items == 0 then
			PlaceLeft(aside.emptyText, QUEUE_EMPTY_TOP)
			aside.emptyText:SetSize(ASIDE_W, QUEUE_EMPTY_H)
			aside.emptyText:SetMessage(T("queue_empty_hint"))
			aside.emptyText:Show()
			for i = 1, #aside.lines do
				aside.lines[i].row:Hide()
			end
			aside.sep:Hide()
			aside.totalCostL:Hide()
			aside.totalCostV:Hide()
			aside.totalGainL:Hide()
			aside.totalGainV:Hide()
			aside.enchantSlot:Hide()
			aside.craftAllBtn:Hide()
			aside.craftBtn:Hide()
			aside.nextNote:Hide()
			aside.matsBtn:Hide()
			aside.clearBtn:Hide()
			return
		end
		aside.emptyText:Hide()
		local y = 24
		local gainW = GAIN_COL_MIN_W
		local qtyW = 0
		for i = 1, #items do
			local item = items[i]
			local line = AsideLine(i)
			local outputID = item.row and item.row.outputItemID
			local quality = Agio.ItemInfo and type(Agio.ItemInfo.Quality) == "function" and Agio.ItemInfo.Quality(outputID) or nil
			Theme.PaintItemIcon(line.iconBox, quality)
			line.icon:SetTexture(ItemIcon(outputID, item.icon))
			line.name:SetText(tostring(item.name))
			if quality and Theme.QualityColor then
				line.name:SetTextColor(Theme.QualityColor(quality))
			else
				local tc = Theme.Token("text")
				Theme.SetTextColor(line.name, tc[1], tc[2], tc[3], tc[4])
			end
			line.qty:SetText(string.format("×%d", item.count))
			-- The tooltip and the Max are those of the item this line holds now (the frames are reused).
			line.tip = outputID and { itemID = outputID, id = outputID, name = item.name } or { link = "spell:" .. tostring(item.recipeID), name = item.name }
			line.maxCrafts = item.maxCrafts
			line.gain:SetText(item.gain and SignedMoney(item.gain * item.count) or "—")
			local gw = (Theme.MeasureText(line.gain, 0) or 0) + GAIN_COL_PAD
			if gw > gainW then
				gainW = gw
			end
			local qw = Theme.MeasureText(line.qty, 0) or 0
			if qw > qtyW then
				qtyW = qw
			end
		end
		local qtyRight = -(gainW + QTY_GAIN_GAP)
		local nameW = math.max(1, ASIDE_W - NAME_X - gainW - QTY_GAIN_GAP - qtyW - NAME_QTY_GAP)
		for i = 1, #items do
			local line = aside.lines[i]
			line.gain:SetWidth(gainW)
			line.gain:ClearAllPoints()
			line.gain:SetPoint("RIGHT", line.row, "RIGHT", 0, 0)
			line.qty:SetWidth(qtyW)
			line.qty:ClearAllPoints()
			line.qty:SetPoint("RIGHT", line.row, "RIGHT", qtyRight, 0)
			line.name:SetWidth(nameW)
			line.name:ClearAllPoints()
			line.name:SetPoint("LEFT", line.row, "LEFT", NAME_X, 0)
			local nameH = line.name.GetStringHeight and line.name:GetStringHeight() or 0
			local rowH = math.max(ASIDE_LINE_H, math.ceil(nameH) + LINE_PAD_Y)
			line.row:SetSize(ASIDE_W, rowH)
			PlaceLeft(line.row, y)
			line.row:Show()
			y = y + rowH
		end
		for i = #items + 1, #aside.lines do
			aside.lines[i].row:Hide()
		end
		y = y + 8
		PlaceLeft(aside.sep, y)
		aside.sep:Show()
		y = y + 10
		aside.totalCostL:SetText(T("queue_total_cost"))
		aside.totalCostV:SetText(Money(totalCost))
		PlaceLeft(aside.totalCostL, y)
		PlaceRight(aside.totalCostV, y)
		aside.totalCostL:Show()
		aside.totalCostV:Show()
		y = y + 20
		aside.totalGainL:SetText(T("queue_total_gain"))
		aside.totalGainV:SetText(SignedMoney(totalGain))
		PlaceLeft(aside.totalGainL, y)
		PlaceRight(aside.totalGainV, y)
		aside.totalGainL:Show()
		aside.totalGainV:Show()
		y = y + 26
		local firstRecipeID = items[1].recipeID
		local isEnchant = Agio.CraftQueue
			and type(Agio.CraftQueue.IsEnchantRecipe) == "function"
			and Agio.CraftQueue.IsEnchantRecipe(firstRecipeID)
		-- Craft all is not offered while the next recipe is an enchant: each enchant needs its own click and its target.
		if isEnchant then
			aside.craftAllBtn:Hide()
		else
			RefreshCraftAll(items)
			PlaceLeft(aside.craftAllBtn, y)
			aside.craftAllBtn:Show()
			-- 28 px button and an 8 px gap: the step of the note block's minimum, so the plain block never ends lower than HEAD.
			y = y + 36
		end
		local mismatch = false
		if isEnchant then
			local target = type(Agio.CraftQueue.GetEnchantTarget) == "function" and Agio.CraftQueue.GetEnchantTarget() or nil
			aside.enchantSlot._recipeID = firstRecipeID
			aside.enchantSlot._target = target
			if target then
				aside.enchantSlot._icon:SetTexture(target.icon or ItemIcon(target.itemID))
				aside.enchantSlot._icon:Show()
				aside.enchantSlot._label:SetText(QualityColoredName(target.name, target.quality))
				aside.enchantSlot._label:ClearAllPoints()
				aside.enchantSlot._label:SetPoint("LEFT", aside.enchantSlot._icon, "RIGHT", 6, 0)
				aside.enchantSlot._label:SetPoint("RIGHT", aside.enchantSlot, "RIGHT", -24, 0)
				aside.enchantSlot._clear:Show()
				if type(Agio.CraftQueue.IsEnchantTargetValid) == "function" and not Agio.CraftQueue.IsEnchantTargetValid(firstRecipeID, target) then
					mismatch = true
				end
			else
				aside.enchantSlot._icon:Hide()
				aside.enchantSlot._label:SetText(T("queue_enchant_target_empty"))
				aside.enchantSlot._label:ClearAllPoints()
				aside.enchantSlot._label:SetPoint("LEFT", aside.enchantSlot, "LEFT", 8, 0)
				aside.enchantSlot._label:SetPoint("RIGHT", aside.enchantSlot, "RIGHT", -8, 0)
				aside.enchantSlot._clear:Hide()
			end
			PlaceLeft(aside.enchantSlot, y)
			aside.enchantSlot:Show()
			y = y + 38
			aside.craftBtn:SetText(T("adv_enchant_next"))
		else
			aside.enchantSlot:Hide()
			aside.craftBtn:SetText(T("adv_craft_next"))
		end

		-- The note is drawn for the two warnings only. A plain craft names the next recipe in the Craft Next tooltip instead.
		local warn = nil
		local target = isEnchant and aside.enchantSlot._target or nil
		if mismatch then
			warn = T("queue_enchant_target_mismatch")
		elseif target and target.hasEnchant then
			warn = target.currentEnchant
				and T("queue_enchant_will_replace", target.currentEnchant)
				or T("queue_enchant_will_replace_unknown")
		end
		aside.craftBtn._disabled = mismatch
		aside.craftBtn._tooltip = mismatch and warn or T("queue_next_note", tostring(items[1].name))
		aside.craftBtn:SetAlpha(mismatch and 0.45 or 1)
		aside.craftBtn:SetWidth(ASIDE_W)
		PlaceLeft(aside.craftBtn, y)
		aside.craftBtn:Show()
		y = y + 38
		if warn then
			aside.nextNote:SetText(warn)
			Theme.Text.SetNoteLines(aside.nextNote)
			PlaceLeft(aside.nextNote, y)
			aside.nextNote:Show()
			local noteH = aside.nextNote.GetStringHeight and aside.nextNote:GetStringHeight() or 36
			y = y + math.max(36, math.ceil(noteH) + 12)
		else
			aside.nextNote:Hide()
		end

		aside.matsBtn:SetWidth(ASIDE_W)
		PlaceLeft(aside.matsBtn, y)
		aside.matsBtn:Show()
		y = y + 36
		aside.clearBtn:SetWidth(ASIDE_W)
		PlaceLeft(aside.clearBtn, y)
		aside.clearBtn:Show()
	end

	RefreshAside()

	return {
		Refresh = RefreshAside,
		RefreshAside = RefreshAside,
		OnQueueChanged = RefreshAside,
		tourParts = {
			craftAll = aside.craftAllBtn,
			craft = aside.craftBtn,
			matsBtn = aside.matsBtn,
			clearBtn = aside.clearBtn,
		},
		craftAllBtn = aside.craftAllBtn,
		craftBtn = aside.craftBtn,
		nextNote = aside.nextNote,
		matsBtn = aside.matsBtn,
		clearBtn = aside.clearBtn,
	}
end

return QueueAside
