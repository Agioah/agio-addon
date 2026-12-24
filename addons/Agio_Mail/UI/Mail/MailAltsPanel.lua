-- MailAltsPanel: the Alts section of the mail window (D18/D21), laid out as the prototype's .ma grid: the account alts in
-- a card on the left (class colour, MERCADO / OTRO REINO tag or rule count, the chosen row with an accent bar) and the
-- chosen alt's detail in a second card on the right (head with the market toggle, RECIBE rules, the add search with its
-- drop list, SUGERIDOS cards with a dashed border, and the footer with the plan count and Enviar ahora). The page
-- background shows between the two cards. It builds the widgets and lays them out; MailPanel owns the state and passes a
-- view table to Render.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailAltsPanel
local Panel = {}
Agio.UI.MailAltsPanel = Panel

local RULE_ICON = { item = "bag", cat = "grid", text = "search" }

-- Prototype sizes (app.css .ma-alt, .ma-r, .ma-s, .ma-d): an alt row is 36 px with 2 px between rows, a rule row 34 px,
-- a suggestion card 52 px with 6 px between cards, the card padding 14 px. The dashed border of a card is 3 px dashes
-- with 2 px gaps.
local LIST_W = 210
local CARD_GAP = 10
local CARD_PAD = 14
local ALT_ROW_H, ALT_ROW_GAP = 36, 2
local RULE_ROW_H, RULE_ROW_GAP = 34, 2
local SUG_H, SUG_GAP = 52, 6
local DASH, DASH_GAP = 3, 2
local SUG_FALLBACK_W = 600

---@param class string|nil
---@return number, number, number
local function ClassRGB(class)
	local colors = _G.RAID_CLASS_COLORS
	local c = class and type(colors) == "table" and colors[class] or nil
	if type(c) == "table" and c.r then
		return c.r, c.g, c.b
	end
	return 1, 1, 1
end

--- One edge of a dashed border: `count` dashes along the top or the bottom (horizontal) or along the left or the right.
---@param card MailAltSugRow
---@param store table the dashes of this edge, reused between renders
---@param count integer
---@param horizontal boolean
---@param edge string "top" | "bottom" | "left" | "right"
local function DrawDashEdge(card, store, count, horizontal, edge)
	for i = 1, count do
		local d = store[i]
		if not d then
			d = card:CreateTexture(nil, "BORDER")
			store[i] = d
			Agio.Theme.Color(d, "line", 0, 0, 0, 0)
		end
		local along = (i - 1) * (DASH + DASH_GAP)
		d:ClearAllPoints()
		if horizontal then
			d:SetSize(DASH, 1)
			if edge == "top" then
				d:SetPoint("TOPLEFT", card, "TOPLEFT", along, 0)
			else
				d:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", along, 0)
			end
		else
			d:SetSize(1, DASH)
			if edge == "left" then
				d:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -along)
			else
				d:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, -along)
			end
		end
		d:Show()
	end
	for i = count + 1, #store do
		store[i]:Hide()
	end
end

--- The 1 px dashed border of a suggestion card (prototype .ma-s border: 1px dashed var(--line)).
---@param card MailAltSugRow
---@param width number
local function DashedBorder(card, width)
	card._dashes = card._dashes or { top = {}, bottom = {}, left = {}, right = {} }
	local across = math.max(1, math.floor((width + DASH_GAP) / (DASH + DASH_GAP)))
	local down = math.max(1, math.floor((SUG_H + DASH_GAP) / (DASH + DASH_GAP)))
	DrawDashEdge(card, card._dashes.top, across, true, "top")
	DrawDashEdge(card, card._dashes.bottom, across, true, "bottom")
	DrawDashEdge(card, card._dashes.left, down, false, "left")
	DrawDashEdge(card, card._dashes.right, down, false, "right")
end

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and render functions
function Panel.Create(S)
	---@class TWMailAltsPanelWidgets
	local N = {}
	local Guard, SCROLLBAR_W, T, Theme, host = S.Guard, S.SCROLLBAR_W, S.T, S.Theme, S.host
	local Callbacks = S.AltsCallbacks or {}
	local ItemIcon = S.ItemIcon

	-- The page itself has no card: the two cards below sit on the page background (prototype .ma).
	N.panel = CreateFrame("Frame", nil, host)
	N.panel:SetAllPoints(host)

	-- Left card: the account alts.
	N.listBox = CreateFrame("Frame", nil, N.panel)
	N.listBox:SetPoint("TOPLEFT", 0, 0)
	N.listBox:SetPoint("BOTTOMLEFT", 0, 0)
	N.listBox:SetWidth(LIST_W)
	N.listBox:SetClipsChildren(true)
	Theme.Paint(N.listBox, "panel")

	---@class MailAltRow: Button
	---@field _bg Texture
	---@field _bar Texture
	---@field _star Texture
	---@field _name FontString
	---@field _tag FontString
	---@field _altName string|nil
	---@field _isSelected boolean|nil
	---@field _rowEven boolean|nil

	N.altRows = {}
	local function CreateAltRow(i)
		local b = CreateFrame("Button", nil, N.listBox) ---@cast b MailAltRow
		local y = -(4 + (i - 1) * (ALT_ROW_H + ALT_ROW_GAP))
		b:SetHeight(ALT_ROW_H)
		b:SetPoint("TOPLEFT", N.listBox, "TOPLEFT", 4, y)
		b:SetPoint("TOPRIGHT", N.listBox, "TOPRIGHT", -4, y)
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		-- The selected row's accent bar (prototype .ma-alt.on: an inset 2 px accent rule on the left).
		b._bar = b:CreateTexture(nil, "ARTWORK")
		b._bar:SetWidth(2)
		b._bar:SetPoint("TOPLEFT", 0, 0)
		b._bar:SetPoint("BOTTOMLEFT", 0, 0)
		b._bar:Hide()
		b._name = Theme.CreateText(b, "header", 12)
		b._name:SetPoint("LEFT", 10, 0)
		b._name:SetPoint("RIGHT", b, "RIGHT", -92, 0)
		b._name:SetJustifyH("LEFT")
		b._tag = Theme.CreateText(b, "muted", 12)
		b._tag:SetPoint("RIGHT", b, "RIGHT", -10, 0)
		b._tag:SetWidth(84)
		b._tag:SetJustifyH("RIGHT")
		-- The market alt's star sits before its MERCADO tag (prototype .ma-tag.mk: the star icon in the accent).
		b._star = b:CreateTexture(nil, "ARTWORK")
		b._star:SetSize(11, 11)
		b._star:Hide()
		b:SetScript("OnEnter", function(self)
			if not self._isSelected then
				Agio.Theme.Color(self._bg, "rowHover", 0, 0, 0, 0)
			end
		end)
		b:SetScript("OnLeave", function(self)
			if not self._isSelected then
				Agio.Theme.Color(self._bg, "rowEven", 0, 0, 0, 0)
			end
		end)
		b:SetScript("OnClick", Guard("alts.pick", function(self)
			if self._altName and type(Callbacks.SelectAlt) == "function" then
				Callbacks.SelectAlt(self._altName)
			end
		end))
		return b
	end

	-- Right card: the chosen alt detail.
	N.detailBox = CreateFrame("Frame", nil, N.panel)
	N.detailBox:SetPoint("TOPLEFT", N.listBox, "TOPRIGHT", CARD_GAP, 0)
	N.detailBox:SetPoint("BOTTOMRIGHT", N.panel, "BOTTOMRIGHT", 0, 0)
	N.detailBox:SetClipsChildren(true)
	Theme.Paint(N.detailBox, "panel")

	N.emptyTxt = Theme.CreateText(N.detailBox, "muted", 10)
	N.emptyTxt:SetPoint("CENTER")
	N.emptyTxt:SetText(T("mail_alts_choose"))

	N.head = CreateFrame("Frame", nil, N.detailBox)
	N.head:SetPoint("TOPLEFT", CARD_PAD, -CARD_PAD)
	N.head:SetPoint("TOPRIGHT", -CARD_PAD, -CARD_PAD)
	N.head:SetHeight(44)

	-- The alt's name: 17 px bold in its class colour (prototype .ma-name).
	N.nameTxt = Theme.CreateText(N.head, "title", 16)
	N.nameTxt:SetPoint("TOPLEFT", 0, 0)
	N.nameTxt:SetJustifyH("LEFT")
	N.nameTxt:SetText("")

	-- "Druida 41 · Sastrería" (prototype .m under the name).
	N.infoTxt = Theme.CreateText(N.head, "muted", 12)
	N.infoTxt:SetPoint("TOPLEFT", N.nameTxt, "BOTTOMLEFT", 0, -10)
	N.infoTxt:SetJustifyH("LEFT")
	N.infoTxt:SetText("")

	-- The market toggle is a chip (prototype .ch) with the star icon.
	N.marketBtn = Theme.Button.Create(N.head, {
		text = T("mail_alt_market"),
		role = "chip",
		width = 130,
		height = 24,
		icon = "star",
		iconSize = 13,
	})
	N.marketBtn:SetPoint("TOPRIGHT", 0, 0)
	N.marketBtn:SetScript("OnClick", Guard("alts.market", function()
		if N.altName and type(Callbacks.ToggleMarketAlt) == "function" then
			Callbacks.ToggleMarketAlt(N.altName)
		end
	end))
	N.marketBtn:SetScript("OnEnter", function(self)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(self, "ANCHOR_TOP")
			tip:SetText(T("mail_alt_market_tip"))
			tip:Show()
		end
	end)
	N.marketBtn:SetScript("OnLeave", function()
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)

	N.awayTxt = Theme.CreateText(N.detailBox, "dim", 12)
	N.awayTxt:SetPoint("TOPLEFT", CARD_PAD, -(CARD_PAD + 54))
	N.awayTxt:SetPoint("TOPRIGHT", -CARD_PAD, -(CARD_PAD + 54))
	N.awayTxt:SetJustifyH("LEFT")
	N.awayTxt:SetWordWrap(true)
	N.awayTxt:SetHeight(48)
	N.awayTxt:Hide()

	-- Market fallback selector, shown only for the market alt.
	N.marketBox = CreateFrame("Frame", nil, N.detailBox)
	N.marketBox:SetPoint("TOPLEFT", CARD_PAD, -(CARD_PAD + 54))
	N.marketBox:SetPoint("TOPRIGHT", -CARD_PAD, -(CARD_PAD + 54))
	N.marketBox:SetHeight(30)
	local marketBg = N.marketBox:CreateTexture(nil, "BACKGROUND")
	marketBg:SetAllPoints()
	Agio.Theme.Color(marketBg, "fill", 1, 1, 1, 0.05)
	N.marketFallbackLbl = Theme.CreateText(N.marketBox, "dim", 10)
	N.marketFallbackLbl:SetPoint("LEFT", 8, 0)
	N.marketFallbackLbl:SetText(T("mail_alt_market_fallback"))
	local marketScopePicker = Theme.Choice and Theme.Choice.CreateMinimalPicker and Theme.Choice.CreateMinimalPicker(
		N.marketBox,
		{ { id = "comp", label = T("mail_alt_scope_comp") }, { id = "sell", label = T("mail_alt_scope_sell") } },
		"comp",
		function(id)
			if type(Callbacks.SetScope) == "function" then
				Callbacks.SetScope(id)
			end
		end
	) or nil
	---@cast marketScopePicker any
	N.marketScopePicker = marketScopePicker
	if marketScopePicker then
		marketScopePicker:SetPoint("RIGHT", -6, 0)
	end
	N.marketBox:Hide()

	N.receivesLbl = Theme.CreateText(N.detailBox, "section", 10)
	N.receivesLbl:SetPoint("TOPLEFT", N.head, "BOTTOMLEFT", 0, -10) -- under the market row when it shows (see Render)
	N.receivesLbl:SetText(T("mail_alt_receives"))

	N.rulesBox = CreateFrame("Frame", nil, N.detailBox)
	N.rulesBox:SetPoint("TOPLEFT", N.receivesLbl, "BOTTOMLEFT", 0, -8)
	N.rulesBox:SetPoint("RIGHT", N.detailBox, "RIGHT", -CARD_PAD, 0)
	-- The rules, the search, the suggestions and the footer stack down the card (prototype .ma-d): each block takes the
	-- height of its content, set by Render.
	N.rulesBox:SetHeight(RULE_ROW_H)
	N.ruleRows = {}

	---@class MailAltRuleRow: Frame
	---@field _bg Texture
	---@field _icon Texture
	---@field _label FontString
	---@field _kind FontString
	---@field _remove AgioIgnoreButton

	N.noRulesTxt = Theme.CreateText(N.rulesBox, "muted", 12)
	N.noRulesTxt:SetPoint("TOPLEFT", 2, -4)
	N.noRulesTxt:SetText(T("mail_alt_no_rules"))
	N.noRulesTxt:Hide()

	-- The add field is the shared search (prototype .ma-add: a search icon, the full width of the card).
	N.addBox = Theme.Fields.CreateSearchBox(N.detailBox, { height = 24, placeholder = T("mail_alt_add_placeholder") })
	N.addBox:SetPoint("TOPLEFT", N.rulesBox, "BOTTOMLEFT", 0, -10)
	N.addBox:SetPoint("TOPRIGHT", N.rulesBox, "BOTTOMRIGHT", 0, -10)
	N.addBox:HookScript("OnTextChanged", function(self)
		if N.ignoreText then
			return
		end
		if type(Callbacks.AddQuery) == "function" then
			Callbacks.AddQuery(self:GetText() or "")
		end
	end)
	N.addBox:SetScript("OnEnterPressed", function(self)
		if N.firstChoice and type(Callbacks.AddRule) == "function" then
			Callbacks.AddRule(N.firstChoice.kind, N.firstChoice.v)
		end
		self:ClearFocus()
	end)

	N.dropBox = CreateFrame("Frame", nil, N.detailBox)
	N.dropBox:SetPoint("TOPLEFT", N.addBox, "BOTTOMLEFT", 0, -4)
	N.dropBox:SetPoint("TOPRIGHT", N.addBox, "BOTTOMRIGHT", 0, -4)
	N.dropBox:SetHeight(0)
	N.dropRows = {}

	N.sugLbl = Theme.CreateText(N.detailBox, "section", 10)
	N.sugLbl:SetPoint("TOPLEFT", N.dropBox, "BOTTOMLEFT", 0, -12)
	N.sugLbl:SetText(T("mail_alt_suggested"))
	N.sugLbl:Hide()

	N.sugBox = CreateFrame("Frame", nil, N.detailBox)
	N.sugBox:SetPoint("TOPLEFT", N.sugLbl, "BOTTOMLEFT", 0, -6)
	N.sugBox:SetPoint("RIGHT", N.detailBox, "RIGHT", -CARD_PAD, 0)
	N.sugBox:SetHeight(SUG_H)
	N.sugRows = {}

	-- The footer (prototype .ma-f): a 1 px rule above, the plan count on the left, Enviar ahora on the right.
	N.footerRule = N.detailBox:CreateTexture(nil, "ARTWORK")
	N.footerRule:SetHeight(1)
	N.footerRule:SetPoint("BOTTOMLEFT", N.detailBox, "BOTTOMLEFT", CARD_PAD, 54)
	N.footerRule:SetPoint("BOTTOMRIGHT", N.detailBox, "BOTTOMRIGHT", -CARD_PAD, 54)
	Agio.Theme.Color(N.footerRule, "line", 0, 0, 0, 0)

	N.footerTxt = Theme.CreateText(N.detailBox, "muted", 12)
	N.footerTxt:SetPoint("BOTTOMLEFT", CARD_PAD, 22)
	N.footerTxt:SetPoint("BOTTOMRIGHT", -(CARD_PAD + 140), 22)
	N.footerTxt:SetJustifyH("LEFT")
	N.footerTxt:SetWordWrap(true)
	N.footerTxt:SetText("")

	N.sendNowBtn = Theme.Button.Create(N.detailBox, {
		text = T("mail_alt_send_now"),
		variant = "primary",
		width = 128,
		height = 30,
		icon = "send",
		iconSize = 14,
	})
	N.sendNowBtn:SetPoint("BOTTOMRIGHT", -CARD_PAD, CARD_PAD)
	N.sendNowBtn:SetScript("OnClick", Guard("alts.sendNow", function()
		if type(Callbacks.SendNow) == "function" then
			Callbacks.SendNow(N.altName)
		end
	end))
	N.sendNowBtn:SetScript("OnEnter", function(self)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(self, "ANCHOR_TOP")
			tip:SetText(T("mail_alt_send_now_tip"))
			tip:Show()
		end
	end)
	N.sendNowBtn:SetScript("OnLeave", function()
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)

	local function CatLabel(cat)
		if type(cat) == "string" and cat ~= "" then
			return T("mail_cat_" .. cat)
		end
		return ""
	end

	local function RuleLabel(rule)
		if rule.kind == "item" then
			return rule.name or T("mail_rule_kind_item")
		elseif rule.kind == "text" then
			return "«" .. tostring(rule.v) .. "»"
		elseif rule.kind == "cat" then
			return CatLabel(rule.v)
		end
		return tostring(rule.v or "")
	end

	local function RenderAltList(view)
		local alts = view.alts or {}
		local acc = Theme.Token("acc")
		for i = 1, #alts do
			local a = alts[i]
			local b = N.altRows[i] or CreateAltRow(i)
			N.altRows[i] = b
			b._altName = a.name
			b._isSelected = (view.selected == a.name)
			b._rowEven = (i % 2 == 0)
			if b._isSelected then
				Agio.Theme.Color(b._bg, "fill", acc[1], acc[2], acc[3], 0.22)
				Agio.Theme.Color(b._bar, "acc", acc[1], acc[2], acc[3], 1)
				b._bar:Show()
			else
				Agio.Theme.Color(b._bg, "rowEven", 0, 0, 0, 0)
				b._bar:Hide()
			end
			b._name:SetText(a.name)
			local cr, cg, cb = ClassRGB(a.class)
			b._name:SetTextColor(cr, cg, cb, a.away and 0.5 or 1)
			if a.away then
				Theme.Text.Apply(b._tag, "badge")
				local tag = a.awayReason == "faction" and T("mail_alt_other_faction") or T("mail_alt_other_realm")
				b._tag:SetText(tag)
				local mr, mg, mb, ma = Theme.Get("muted")
				b._tag:SetTextColor(mr, mg, mb, ma)
			elseif a.isMarket then
				Theme.Text.Apply(b._tag, "badge")
				b._tag:SetText(T("mail_alt_market_tag"))
				local ar, ag, ab, aa = Theme.Get("acc")
				b._tag:SetTextColor(ar, ag, ab, aa)
			else
				Theme.Text.Apply(b._tag, "muted", 12)
				if (a.ruleCount or 0) > 0 then
					b._tag:SetText(T(a.ruleCount == 1 and "mail_alt_rule_one" or "mail_alt_rule_many", a.ruleCount))
				else
					b._tag:SetText(T("mail_alt_rule_none"))
				end
			end
			if a.isMarket and not a.away then
				-- The star sits left of the tag, measured from the text it has now.
				local tagW = (b._tag.GetStringWidth and b._tag:GetStringWidth()) or 48
				b._star:ClearAllPoints()
				b._star:SetPoint("RIGHT", b, "RIGHT", -(10 + tagW + 5), 0)
				Theme.Icon(b._star, "star", "acc")
				b._star:Show()
			else
				b._star:Hide()
			end
			b:Show()
		end
		for i = #alts + 1, #N.altRows do
			N.altRows[i]:Hide()
		end
	end

	local function CreateRuleRow(i)
		local row = CreateFrame("Frame", nil, N.rulesBox) ---@cast row MailAltRuleRow
		local y = -(i - 1) * (RULE_ROW_H + RULE_ROW_GAP)
		row:SetHeight(RULE_ROW_H)
		row:SetPoint("TOPLEFT", N.rulesBox, "TOPLEFT", 0, y)
		row:SetPoint("TOPRIGHT", N.rulesBox, "TOPRIGHT", 0, y)
		row._bg = row:CreateTexture(nil, "BACKGROUND")
		row._bg:SetAllPoints()
		Agio.Theme.Color(row._bg, "rowHover", 0, 0, 0, 0)
		row._icon = row:CreateTexture(nil, "ARTWORK")
		row._icon:SetSize(14, 14)
		row._icon:SetPoint("LEFT", 10, 0)
		row._label = Theme.CreateText(row, "cell")
		row._label:SetPoint("LEFT", 32, 0)
		row._label:SetPoint("RIGHT", -112, 0)
		row._label:SetJustifyH("LEFT")
		row._kind = Theme.CreateText(row, "muted", 10)
		row._kind:SetPoint("RIGHT", -36, 0)
		row._kind:SetWidth(76)
		row._kind:SetJustifyH("RIGHT")
		-- The remove control is the x icon alone (prototype .ma-x): it shows on a hovered rule.
		local remove = Agio.Kit.CreateIgnoreButton(row, 18, T("mail_alt_remove_rule"), nil, { iconSize = 12, iconName = "close" }) ---@cast remove AgioIgnoreButton
		remove:SetPoint("RIGHT", -8, 0)
		row._remove = remove
		-- Shown while the rule is hovered (prototype .ma-r:hover .ma-x); a press on the x still reaches its button.
		remove:SetAlpha(0)
		row:EnableMouse(true)
		row:SetScript("OnEnter", function()
			remove:SetAlpha(1)
		end)
		row:SetScript("OnLeave", function()
			if not (row.IsMouseOver and row:IsMouseOver()) then
				remove:SetAlpha(0)
			end
		end)
		return row
	end

	local function RenderRules(view)
		local rules = view.rules or {}
		for i = 1, #rules do
			local r = rules[i]
			local row = N.ruleRows[i] or CreateRuleRow(i)
			N.ruleRows[i] = row
			Theme.Icon(row._icon, RULE_ICON[r.kind] or "bag", "muted")
			row._label:SetText(RuleLabel(r))
			local kind = r.kind
			Theme.Text.SetComposed(row._kind, function() return T("mail_rule_kind_" .. tostring(kind)) end)
			row._remove:SetScript("OnClick", Guard("alts.removeRule", function()
				if type(Callbacks.RemoveRule) == "function" then
					Callbacks.RemoveRule(r.kind, r.v)
				end
			end))
			row:Show()
		end
		for i = #rules + 1, #N.ruleRows do
			N.ruleRows[i]:Hide()
		end
		N.noRulesTxt:SetShown(#rules == 0)
		-- The block takes the height of its rows, or one line of the empty text.
		N.rulesBox:SetHeight(#rules > 0 and (#rules * (RULE_ROW_H + RULE_ROW_GAP) - RULE_ROW_GAP) or 18)
	end

	local function CreateDropRow()
		local b = Theme.Button.Create(N.dropBox, { text = "", width = 120, height = 24 })
		b:SetHeight(26)
		b._icon = b:CreateTexture(nil, "ARTWORK")
		b._icon:SetSize(14, 14)
		b._icon:SetPoint("LEFT", b, "LEFT", 8, 0)
		b._label:ClearAllPoints()
		b._label:SetPoint("LEFT", b, "LEFT", 28, 0)
		b._label:SetPoint("RIGHT", b, "RIGHT", -8, 0)
		b._label:SetJustifyH("LEFT")
		return b
	end

	local dropHeaders = {}
	local function EnsureDropHeader(idx)
		local hdr = dropHeaders[idx]
		if not hdr then
			hdr = Theme.CreateText(N.dropBox, "section", 10)
			hdr:SetJustifyH("LEFT")
			dropHeaders[idx] = hdr
		end
		return hdr
	end

	local function RenderChoices(view)
		local choices = view.choices or {}
		N.firstChoice = choices[1]
		local y = -2
		local hdrIdx = 0
		local shownCats = false
		local shownItems = false
		for i = 1, #choices do
			local c = choices[i]
			if c.kind == "cat" and not shownCats then
				shownCats = true
				hdrIdx = hdrIdx + 1
				local hdr = EnsureDropHeader(hdrIdx)
				hdr:ClearAllPoints()
				hdr:SetPoint("TOPLEFT", N.dropBox, "TOPLEFT", 8, y)
				hdr:SetPoint("TOPRIGHT", N.dropBox, "TOPRIGHT", -8, y)
				hdr:SetText(T("mail_alt_group_cats"))
				hdr:Show()
				y = y - 18
			elseif c.kind == "item" and not shownItems then
				shownItems = true
				hdrIdx = hdrIdx + 1
				local hdr = EnsureDropHeader(hdrIdx)
				hdr:ClearAllPoints()
				hdr:SetPoint("TOPLEFT", N.dropBox, "TOPLEFT", 8, y)
				hdr:SetPoint("TOPRIGHT", N.dropBox, "TOPRIGHT", -8, y)
				hdr:SetText(T("mail_alt_group_items"))
				hdr:Show()
				y = y - 18
			end
			local b = N.dropRows[i] or CreateDropRow()
			N.dropRows[i] = b
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", N.dropBox, "TOPLEFT", 0, y)
			b:SetPoint("TOPRIGHT", N.dropBox, "TOPRIGHT", 0, y)
			Theme.Icon(b._icon, RULE_ICON[c.kind] or "bag", "muted")
			local label
			if c.kind == "item" then
				label = c.name or tostring(c.v)
			elseif c.kind == "text" then
				label = T("mail_rule_why_text", c.v)
			else
				label = CatLabel(c.v)
			end
			b._label:SetText(label)
			b:SetScript("OnClick", Guard("alts.addRule", function()
				if type(Callbacks.AddRule) == "function" then
					Callbacks.AddRule(c.kind, c.v)
				end
			end))
			b:Show()
			y = y - 28
		end
		N.dropBox:SetHeight(#choices > 0 and (-y + 2) or 0)
		for i = #choices + 1, #N.dropRows do
			N.dropRows[i]:Hide()
		end
		for i = hdrIdx + 1, #dropHeaders do
			dropHeaders[i]:Hide()
		end
	end

	---@class MailAltSugRow: Frame
	---@field _holder Frame
	---@field _icon Texture
	---@field _glyph Texture
	---@field _name FontString
	---@field _why FontString
	---@field _addBtn AgioThemeCreateButton
	---@field _ignoreBtn AgioThemeCreateButton
	---@field _dashes table

	-- One suggestion: a card with a dashed border, the icon in a bordered 26 px box, the name (semibold) and the reason
	-- below it, and the two small buttons on the right (prototype .ma-s).
	local function CreateSugRow(i)
		local row = CreateFrame("Frame", nil, N.sugBox) ---@cast row MailAltSugRow
		row:SetHeight(SUG_H)
		local y = -(i - 1) * (SUG_H + SUG_GAP)
		row:SetPoint("TOPLEFT", N.sugBox, "TOPLEFT", 0, y)
		row:SetPoint("TOPRIGHT", N.sugBox, "TOPRIGHT", 0, y)
		row._holder = CreateFrame("Frame", nil, row)
		row._holder:SetSize(26, 26)
		row._holder:SetPoint("LEFT", 10, 0)
		Theme.Paint(row._holder, "inset")
		row._icon = row._holder:CreateTexture(nil, "ARTWORK")
		row._icon:SetSize(22, 22)
		row._icon:SetPoint("CENTER")
		row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		row._glyph = row._holder:CreateTexture(nil, "ARTWORK")
		row._glyph:SetSize(15, 15)
		row._glyph:SetPoint("CENTER")
		row._name = Theme.CreateText(row, "header", 12)
		row._name:SetPoint("TOPLEFT", 46, -9)
		row._name:SetPoint("RIGHT", row, "RIGHT", -156, 0)
		row._name:SetJustifyH("LEFT")
		row._why = Theme.CreateText(row, "dim", 12)
		row._why:SetPoint("TOPLEFT", 46, -27)
		row._why:SetPoint("RIGHT", row, "RIGHT", -156, 0)
		row._why:SetJustifyH("LEFT")
		row._why:SetWordWrap(true)
		row._ignoreBtn = Theme.Button.Create(row, { text = T("mail_alt_suggest_ignore"), variant = "small", width = 66, height = 24 })
		row._ignoreBtn:SetPoint("RIGHT", row, "RIGHT", -10, 0)
		row._addBtn = Theme.Button.Create(row, { text = T("mail_alt_suggest_add"), variant = "primary", width = 66, height = 24 })
		row._addBtn:SetPoint("RIGHT", row._ignoreBtn, "LEFT", -6, 0)
		return row
	end

	local function RenderSuggestions(view)
		local sug = view.suggestions or {}
		N.sugLbl:SetShown(#sug > 0)
		N.sugBox:SetShown(#sug > 0)
		N.sugBox:SetHeight(#sug > 0 and (#sug * (SUG_H + SUG_GAP) - SUG_GAP) or 1)
		local width = N.sugBox:GetWidth() or 0
		if width <= 0 then
			width = SUG_FALLBACK_W
		end
		for i = 1, #sug do
			local x = sug[i]
			local row = N.sugRows[i] or CreateSugRow(i)
			N.sugRows[i] = row
			DashedBorder(row, width)
			if x.kind == "item" then
				-- An item is named as itself with its icon (the prototype's card); a category keeps its kind before its name.
				local xname = tostring(x.name or x.v)
				Theme.Text.SetComposed(row._name, function() return xname end)
				row._icon:SetTexture(ItemIcon and ItemIcon({ itemID = x.v }) or 134400)
				row._icon:Show()
				row._glyph:Hide()
			else
				local xv = x.v
				Theme.Text.SetComposed(row._name, function() return T("mail_rule_kind_cat") .. ": " .. CatLabel(xv) end)
				Theme.Icon(row._glyph, RULE_ICON[x.kind] or "grid", "muted")
				row._glyph:Show()
				row._icon:Hide()
			end
			row._why:SetText(tostring(x.why or ""))
			row._addBtn:SetScript("OnClick", Guard("alts.sugAdd", function()
				if type(Callbacks.SuggestionAdd) == "function" then
					Callbacks.SuggestionAdd(x.kind, x.v)
				end
			end))
			row._ignoreBtn:SetScript("OnClick", Guard("alts.sugIgnore", function()
				if type(Callbacks.SuggestionIgnore) == "function" then
					Callbacks.SuggestionIgnore(x.kind, x.v)
				end
			end))
			row:Show()
		end
		for i = #sug + 1, #N.sugRows do
			N.sugRows[i]:Hide()
		end
	end

	---@param view table
	function N.Render(view)
		view = type(view) == "table" and view or {}
		RenderAltList(view)
		local alt = view.alt
		N.emptyTxt:SetShown(alt == nil)
		N.head:SetShown(alt ~= nil)
		N.receivesLbl:SetShown(alt ~= nil and not alt.away)
		N.rulesBox:SetShown(alt ~= nil and not alt.away)
		N.noRulesTxt:SetShown(alt ~= nil and not alt.away and #(view.rules or {}) == 0)
		N.addBox:SetShown(alt ~= nil and not alt.away)
		N.dropBox:SetShown(alt ~= nil and not alt.away)
		N.marketBox:SetShown(alt ~= nil and not alt.away and alt.isMarket == true)
		N.marketBtn:SetShown(alt ~= nil and not alt.away)
		-- "RECIBE" sits under the market row when the alt is the market alt, under the head otherwise.
		N.receivesLbl:ClearAllPoints()
		local marketRow = alt ~= nil and not alt.away and alt.isMarket == true
		N.receivesLbl:SetPoint("TOPLEFT", marketRow and N.marketBox or N.head, "BOTTOMLEFT", 0, -10)
		N.footerRule:SetShown(alt ~= nil and not alt.away)
		N.footerTxt:SetShown(alt ~= nil and not alt.away)
		N.sendNowBtn:SetShown(alt ~= nil and not alt.away)
		N.awayTxt:SetShown(alt ~= nil and alt.away == true)
		if not alt then
			N.nameTxt:SetText("")
			N.infoTxt:SetText("")
			N.awayTxt:SetText("")
			N.sugLbl:Hide()
			N.sugBox:Hide()
			return
		end
		N.altName = alt.name
		N.nameTxt:SetText(alt.name)
		local cr, cg, cb = ClassRGB(alt.class)
		N.nameTxt:SetTextColor(cr, cg, cb, 1)
		-- "Druida 41 · Sastrería": the class and the level together, then the profession.
		local who = (alt.classLabel and alt.classLabel ~= "") and alt.classLabel or ""
		if tonumber(alt.level) and alt.level > 0 then
			who = (who ~= "" and (who .. " ") or "") .. tostring(alt.level)
		end
		local prof = alt.profession or T("mail_alt_no_prof")
		N.infoTxt:SetText(who ~= "" and (who .. " · " .. prof) or prof)
		Theme.SetButtonActive(N.marketBtn, alt.isMarket == true)
		if alt.isMarket and marketScopePicker then
			marketScopePicker:SetValue(view.scope == "sell" and "sell" or "comp")
		end
		if alt.away then
			local tag = alt.awayReason == "faction" and T("mail_alt_other_faction") or T("mail_alt_other_realm")
			N.awayTxt:SetText(T("mail_alt_away_message", tag))
		else
			N.awayTxt:SetText("")
		end
		RenderRules(view)
		RenderChoices(view)
		RenderSuggestions(view)
		local q = view.addQuery or ""
		N.ignoreText = true
		if (N.addBox:GetText() or "") ~= q then
			N.addBox:SetText(q)
		end
		N.ignoreText = false
		if not alt.away then
			local count = tonumber(view.planCount) or 0
			if count <= 0 then
				N.footerTxt:SetText(T("mail_alt_footer_none", alt.name))
			elseif count == 1 then
				N.footerTxt:SetText(T("mail_alt_footer_one", alt.name))
			else
				N.footerTxt:SetText(T("mail_alt_footer_many", count, alt.name))
			end
		end
	end

	return N
end

return Panel
