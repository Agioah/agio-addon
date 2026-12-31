-- Cards and items panel of the ready-made shopping lists (Agio.PrebuiltLists): one card with a tick box per single list, the
-- card of the dungeon lists with one chip per role, and the scrollable panel of items for the list clicked last. One component
-- for the two windows that offer the lists: the lists step of the Welcome (UI/Welcome.lua) and the Ready-made lists section of
-- the settings (UI/Config/ConfigAH.lua).
-- The owner keeps which lists are picked (`isPicked`, `onPick`) and places the cards and panel in its page; this file draws
-- them, lays out their inside and shows their state. Texts: UI/WelcomeStrings.lua (namespace `welcome`).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
local Theme = Agio.Theme
local Text, Cards = Theme.Text, Theme.Cards

local ListCards = {}
Agio.UI.ListCards = ListCards

local CHIP_H = 26               -- a role chip's height (the prototype's .chip)
local CHIP_GAP = 6              -- between two chips, across and down
local LIST_CARD_X = 13          -- the text x of a list card (1 px border + 12 px)
local LABEL_LINE_H = 15.4       -- the 11 px label line of the prototype's .wl (1.4)
local LABEL_GAP = 8             -- .wl margin-bottom
local ROW_TOP = 9
local BADGE_H = 17.4            -- the 11 px badge line with its 1 px padding
local BADGE_PAD_X = 14          -- 7 px on each side of the badge's text
local ITEM_ROW_H = 21           -- one item line
local ITEM_ICON = 16            -- the item's icon, at the start of its line
local ITEM_TEXT_X = 22          -- the name starts after the icon
local ITEM_COL_GAP = 12         -- between two columns of items
local ITEM_MIN_COL_W = 150      -- a column needs this width for its names; a narrower panel lists one column
local ITEM_PANEL_DIM = 0.4      -- the panel's alpha while its list is not ticked
-- Shows the line under the cards that points to the other lists on agioah.com (shared by Welcome and Settings).
ListCards.SHOW_MORE_LISTS_LINK = true
-- Between two cards, one under the other.
ListCards.ROW_GAP = 6
-- Height of the items panel when stacked under the cards in a narrow window.
ListCards.STACKED_PANEL_H = 200
-- Minimum column widths for placing the cards and the items panel side by side.
ListCards.MIN_LEFT_W = 260
ListCards.MIN_RIGHT_W = 240

-- Weak registry of live items panels so one listener pair (GET_ITEM_INFO_RECEIVED and ITEM_INFO_LOADED) refreshes every
-- visible panel in view with no leaked references and no shared row/focus state.
local livePanels = setmetatable({}, { __mode = "k" })
local itemEventsWired = false

local function RefreshVisiblePanels()
	for p in pairs(livePanels) do
		if p.panel and p:IsShownOnScreen() then
			p:RefreshItems()
		end
	end
end

local function WireItemEvents()
	if itemEventsWired then
		return
	end
	local wiredAny = false
	if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
		Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", RefreshVisiblePanels)
		wiredAny = true
	end
	if Agio.Events and type(Agio.Events.On) == "function" then
		local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED"
		Agio.Events.On(ev, RefreshVisiblePanels)
		wiredAny = true
	end
	itemEventsWired = wiredAny
end

--- Two-column split matching the Welcome step (.wsplit: 1fr and .9fr separated by the look's gap).
---@param totalW number
---@param gap number
---@return number leftW, number rightW
function ListCards.SplitWidths(totalW, gap)
	local leftW = (totalW - gap) / 1.9
	return leftW, totalW - gap - leftW
end

---@class AgioListCardBadge: Frame
---@field text FontString

--- Adds a small badge (the prototype's .badge.acc) to `card`.
---@param card Frame
---@param text string
---@return AgioListCardBadge badge
function ListCards.AddBadge(card, text)
	local badge = _G.CreateFrame("Frame", nil, card, "BackdropTemplate")
	---@cast badge AgioListCardBadge
	Theme.Paint(badge, "badge.acc", {})
	local label = Text.Create(badge, "accent", 10)
	label:SetPoint("CENTER", badge, "CENTER", 0, 0)
	label:SetText(text)
	badge.text = label
	badge:SetHeight(BADGE_H)
	return badge
end

--- Sizes a badge to its text.
---@param badge AgioListCardBadge
function ListCards.SizeBadge(badge)
	badge:SetWidth((badge.text:GetStringWidth() or 0) + BADGE_PAD_X)
end

local function T(key, ...)
	return Agio.Strings.T("welcome", key, ...)
end

---@class AgioListCards
---@field singles { preset: table, card: AgioThemeCard }[] the lists with a card of their own, in catalog order
---@field roles { preset: table, chip: table, pick: function }[] the dungeon lists, one chip each, in catalog order
---@field dungeon AgioThemeCard|nil the card of the dungeon lists
---@field count FontString|nil
---@field hint FontString|nil
---@field opts table
local Methods = {}
Methods.__index = Methods

--- Builds the cards as children of `parent`; the owner places them (PlaceSingle, PlaceDungeon) and then calls Refresh.
---@param parent Frame
---@param opts { isPicked: (fun(key: string): boolean), onPick: fun(preset: table), counter: boolean|nil } `counter`: the dungeon
--- card also says how many lists are picked, with a hint
---@return AgioListCards
function ListCards.Create(parent, opts)
	local self = setmetatable({ singles = {}, roles = {}, opts = opts }, Methods)
	for _, preset in ipairs(Agio.PrebuiltLists and Agio.PrebuiltLists.Catalog() or {}) do
		local function Pick()
			opts.onPick(preset)
		end
		if preset.card == "dungeon" then
			self.roles[#self.roles + 1] = { preset = preset, pick = Pick }
		else
			local card = Cards.Create(parent, Pick)
			Text.SetComposed(card.title, function()
				return string.format("%s (%d)", T(preset.nameKey), #preset.items)
			end)
			card.body:SetText(T(preset.descKey))
			Cards.AddCheck(card)
			self.singles[#self.singles + 1] = { preset = preset, card = card }
		end
	end
	if #self.roles > 0 then
		local card = Cards.Create(parent, nil)
		card.title:SetText(T("s_lists_dungeon_title"))
		card.body:SetText(T("s_lists_dungeon_desc"))
		if opts.counter then
			self.count = Cards.Label(card, "dim", 11)
			self.hint = Cards.Label(card, "dim", 11, T("s_lists_roles_hint"))
		end
		for _, role in ipairs(self.roles) do
			role.chip = Theme.Button.Create(card, {
				text = T(role.preset.roleKey),
				role = "chip",
				height = CHIP_H,
				minWidth = 0,
				onClick = role.pick,
			})
		end
		self.dungeon = card
	end
	return self
end

--- How many dungeon lists are picked.
---@return number
function Methods:DungeonPicked()
	local n = 0
	for _, role in ipairs(self.roles) do
		if self.opts.isPicked(role.preset.key) then
			n = n + 1
		end
	end
	return n
end

function Methods:WriteCount()
	if self.count then
		Text.SetComposed(self.count, function()
			return string.format(T("s_lists_dungeon_picked"), self:DungeonPicked())
		end)
	end
end

--- Lays out the card of a single list at width `w`. Returns its height.
---@return number
function Methods:PlaceSingle(item, w)
	local h = Cards.Place(item.card, w, { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = ROW_TOP })
	Cards.SetHeight(item.card, h)
	return h
end

--- Lays out the dungeon card at width `w`: the description, the count and the hint when it has them, then the chips in rows
--- that wrap when they do not fit the card at the largest text size. Returns its height.
---@return number
function Methods:PlaceDungeon(w)
	local card = self.dungeon
	self:WriteCount()
	local cy = Cards.Place(card, w, { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = 0 }) + 8
	local innerW = w - 2 * LIST_CARD_X
	if self.count then
		Cards.At(self.count, card, LIST_CARD_X, cy, innerW)
		cy = cy + Cards.Lines(self.count) * LABEL_LINE_H + 2
		Cards.At(self.hint, card, LIST_CARD_X, cy, innerW)
		cy = cy + Cards.Lines(self.hint) * LABEL_LINE_H + 8
	end
	local x, rowY = LIST_CARD_X, cy
	for _, role in ipairs(self.roles) do
		local chipW = role.chip:GetWidth()
		if x > LIST_CARD_X and x + chipW > LIST_CARD_X + innerW then
			x = LIST_CARD_X
			rowY = rowY + CHIP_H + CHIP_GAP
		end
		role.chip:ClearAllPoints()
		role.chip:SetPoint("TOPLEFT", card, "TOPLEFT", x, -rowY)
		x = x + chipW + CHIP_GAP
	end
	local total = rowY + CHIP_H + ROW_TOP
	Cards.SetHeight(card, total)
	return total
end

--- Shows which lists are picked: the edge and the tick of the cards, the chips and the count.
function Methods:Refresh()
	for _, item in ipairs(self.singles) do
		local on = self.opts.isPicked(item.preset.key)
		Cards.SetSelected(item.card, on)
		Cards.SetCheck(item.card, on)
	end
	if self.dungeon then
		Cards.SetSelected(self.dungeon, self:DungeonPicked() > 0)
		self:WriteCount()
		for _, role in ipairs(self.roles) do
			role.chip._active = self.opts.isPicked(role.preset.key)
			role.chip:Restyle()
		end
	end
end

-- ---------------------------------------------------------------------------
-- Items panel ("Qué trae (N)") with its own state, row pool and scroll frame.
-- ---------------------------------------------------------------------------

---@class AgioListItemsPanel
---@field panel Frame
---@field title FontString
---@field container AgioKitScrollContainer
---@field scrollChild Frame
---@field rows table[]
---@field focusKey string|nil
---@field visibleCount number
---@field itemCols number
---@field isInView (fun(): boolean)|nil
local PanelMethods = {}
PanelMethods.__index = PanelMethods

--- Creates an items panel as a child of `parent`. Each instance owns its rows, focus key and scroll frame.
---@param parent Frame
---@param opts { initialKey: string|nil, chainWheel: boolean|nil, isInView: (fun(): boolean)|nil }|nil
---@return AgioListItemsPanel
function ListCards.CreateItemsPanel(parent, opts)
	local catalog = Agio.PrebuiltLists and Agio.PrebuiltLists.Catalog() or {}
	local maxItems = 0
	for _, preset in ipairs(catalog) do
		maxItems = math.max(maxItems, #preset.items)
	end
	local initialKey = (opts and opts.initialKey) or (catalog[1] and catalog[1].key) or nil

	local panel = _G.CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Theme.Paint(panel, "popup", { kind = "inset" })
	local panelTitle = Text.Create(panel, "section", 10)
	panelTitle:SetJustifyH("LEFT")
	panelTitle:SetWordWrap(false)
	local container, _, scrollChild = Agio.Kit.CreateSlimScrollFrame(panel, {
		chainWheel = opts ~= nil and opts.chainWheel == true,
	})
	local rows = {}
	for i = 1, maxItems do
		local row = _G.CreateFrame("Frame", nil, scrollChild)
		row:EnableMouse(true)
		local icon = row:CreateTexture(nil, "ARTWORK")
		icon:SetSize(ITEM_ICON, ITEM_ICON)
		icon:SetPoint("LEFT", row, "LEFT", 0, 0)
		icon:SetTexture(Agio.ItemInfo.DEFAULT_ICON)
		local name = Text.Create(row, "text", 11)
		name:SetJustifyH("LEFT")
		name:SetWordWrap(false)
		name:SetPoint("LEFT", row, "LEFT", ITEM_TEXT_X, 0)
		local entry = {
			id = nil,
			frame = row,
			icon = icon,
			name = name,
			textW = 0,
			named = false,
			iconKnown = false,
			quality = nil,
			qualityKnown = false,
		}
		row:SetScript("OnEnter", function()
			if entry.id then
				Agio.Kit.ShowItemTooltip(row, { itemID = entry.id })
			end
		end)
		row:SetScript("OnLeave", function()
			Agio.Kit.HideItemTooltip()
		end)
		rows[i] = entry
	end

	local self = setmetatable({
		panel = panel,
		title = panelTitle,
		container = container,
		scrollChild = scrollChild,
		rows = rows,
		focusKey = initialKey,
		visibleCount = 0,
		itemCols = 1,
		isInView = opts and opts.isInView or nil,
	}, PanelMethods)
	livePanels[self] = true
	WireItemEvents()
	return self
end

function PanelMethods:ListShown()
	return Agio.PrebuiltLists and Agio.PrebuiltLists.ByKey(self.focusKey) or nil
end

function PanelMethods:SetFocus(key)
	self.focusKey = key
end

function PanelMethods:GetFocus()
	return self.focusKey
end

--- True when the panel is visible and (if constrained by a viewport predicate) currently inside its scroll view.
---@return boolean
function PanelMethods:IsShownOnScreen()
	if self.panel.IsVisible and not self.panel:IsVisible() then
		return false
	end
	if self.isInView and not self.isInView() then
		return false
	end
	return true
end

--- Fills the names, icons and quality colours the rows still lack (only when visible and in view).
function PanelMethods:RefreshItems()
	if not self:IsShownOnScreen() then
		return
	end
	for _, row in ipairs(self.rows) do
		if row.id then
			local nameWritten = false
			if not row.iconKnown then
				local icon = Agio.ItemInfo.InstantIcon(row.id)
				if icon then
					row.icon:SetTexture(icon)
					row.iconKnown = true
				end
			end
			if not row.named then
				local name, shipped = Agio.ItemInfo.Shown(row.id)
				if name then
					nameWritten = true
					row.named = not shipped
					row.fullName = (not shipped) and name or nil
					if row.textW > 0 then
						Text.Fit(row.name, name, row.textW)
					else
						row.name:SetText(name)
					end
				end
			end
			if not row.qualityKnown then
				local q = Agio.ItemInfo.Quality(row.id)
				if type(q) == "number" then
					row.quality = q
					row.qualityKnown = true
				end
			end
			-- A name written for a new item takes its colour now (common until the quality arrives), never the old item's.
			if nameWritten or row.named or row.qualityKnown then
				row.name:SetTextColor(Theme.QualityColor(row.quality))
			end
		end
	end
end

--- Updates the panel rows, title and dimmed state for the current focus list.
---@param isTicked boolean
function PanelMethods:ShowItems(isTicked)
	local list = self:ListShown()
	local items = list and list.items or {}
	self.visibleCount = #items
	for i, entry in ipairs(self.rows) do
		local id = items[i]
		if id then
			if entry.id ~= id then
				entry.id = id
				entry.named = false
				entry.fullName = nil
				entry.iconKnown = false
				entry.quality = nil
				entry.qualityKnown = false
				entry.icon:SetTexture(Agio.ItemInfo.DEFAULT_ICON)
				entry.name:SetText("")
			end
			entry.frame:Show()
		else
			entry.id = nil
			entry.frame:Hide()
		end
	end
	self.container:UpdateScroll(math.ceil(self.visibleCount / self.itemCols) * ITEM_ROW_H)
	Text.SetComposed(self.title, function()
		local current = self:ListShown()
		return Text.Upper(string.format(T("s_lists_has"), current and #current.items or 0))
	end)
	self.panel:SetAlpha(isTicked and 1 or ITEM_PANEL_DIM)
	self:RefreshItems()
end

--- Lays out the panel at width `w` and height `h` and arranges the item rows in 1 or 2 columns.
---@param w number
---@param h number
function PanelMethods:Layout(w, h)
	local padX, padTop, padBottom = Cards.PAD_X, Cards.PAD_TOP, Cards.PAD_BOTTOM
	self.panel:SetSize(w, h)
	local labelW = w - 2 * padX
	Cards.At(self.title, self.panel, padX, padTop, labelW)
	local listTop = padTop + Cards.Lines(self.title) * LABEL_LINE_H + LABEL_GAP
	self.container:ClearAllPoints()
	self.container:SetPoint("TOPLEFT", self.panel, "TOPLEFT", padX, -listTop)
	self.container:SetPoint("BOTTOMRIGHT", self.panel, "BOTTOMRIGHT", -padX, padBottom)

	local childW = labelW - 6
	local cols = (childW - ITEM_COL_GAP) / 2 >= ITEM_MIN_COL_W and 2 or 1
	local colW = cols == 2 and (childW - ITEM_COL_GAP) / 2 or childW
	self.itemCols = cols
	for i, entry in ipairs(self.rows) do
		local col, line = (i - 1) % cols, math.floor((i - 1) / cols)
		entry.frame:ClearAllPoints()
		entry.frame:SetPoint("TOPLEFT", self.scrollChild, "TOPLEFT", col * (colW + ITEM_COL_GAP), -line * ITEM_ROW_H)
		entry.frame:SetSize(colW, ITEM_ROW_H)
		entry.textW = colW - ITEM_TEXT_X
		entry.name:SetWidth(entry.textW)
		if entry.named then
			Text.Fit(entry.name, entry.fullName, entry.textW)
		end
	end
	self.container:UpdateScroll(math.ceil(self.visibleCount / cols) * ITEM_ROW_H)
	self:RefreshItems()
end
