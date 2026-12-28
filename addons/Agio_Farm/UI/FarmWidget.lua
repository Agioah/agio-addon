local Agio = _G.Agio or {}
_G.Agio = Agio

-- Farm widget (Agio.FarmWidget, module Agio_Farm): a small meter-like frame with the running loot session. It is shown when
-- the player opens it, and `/agio farm` toggles it (the farming module is the Agio_Farm addon itself). It has the window's title bar (Farm), with its icon controls (start or pause, reset,
-- the compact or full switch) before the close button. Two
-- modes, switched by the header icon:
--   full:    the session figures and the most valuable item on the left, the last looted items on the right. A tab in the
--            gap between them hides and shows the item list (remembered). Start, pause and reset are the header icons.
--   compact: the item list fills the window, and its first row is the most valuable item, pinned (its value at the right, the
--            loot alert animation plays on it). A footer strip at the bottom holds the gold per hour, the coins, the time and
--            the item count. The list rows under the pinned row skip it.
-- The frame is movable by its body (drag anywhere that is not a button), resizable from the corner grip, and remembers its
-- position, size, mode and list state under windowLayout.farmWidget. Its opacity is the farmWindowAlpha preference
-- (live): it fades the whole widget (background, borders, panels, rules, icons), and every text keeps 5 percentage points
-- more opacity so it stays readable.
-- The most valuable line (both modes) plays the loot alert animation when it shows a new item worth more than the alert
-- threshold, and only while the widget is open (Agio.PriciestAnim, the farmLootAlertAnim preference; see OnPriciestChanged).
-- It has no settings of its own: preferences are edited in the configuration window only. The figures come from the
-- Agio.FarmSession snapshot; money goes through Agio.Money, the item name, icon and quality come from the snapshot, which reads
-- the core item data. Look: every part is painted through Agio.Theme.Paint (panel, inset, button) and Agio.Theme.Text.

local Theme = Agio.Theme
local Shell = Agio.Theme.Window
local Icons = Agio.Theme.Icons

local FarmWidget = {}
Agio.FarmWidget = FarmWidget

local LOG = "farm"
local FRAME_NAME = "AgioFarmWidget"
local LAYOUT_KEY = "farmWidget"
local MODE_FULL = "full"
local MODE_COMPACT = "compact"
local STATE = Agio.Enums.FarmState
local EVENTS = Agio.Contracts.EVENTS

-- Geometry (pixels), from the prototype's farm window (design/prototype/windows/farm.js and app.css). The title bar is the
-- window's own (Theme.Window: the variation's height, 32 px in Noche cobre). Its icon controls sit at its right, before the
-- close button, as the prototype's title bar does. The body has no outer inset: the summary and the list sit under the bar.
local LEFT_PAD_X = 14 -- the summary panel's padding (farm.js: 12 px 14 px)
local LEFT_PAD_Y = 12
local KV_GAP = 8 -- the gap between the stat rows (.kv row-gap)
local SUMMARY_GAP = 10 -- the gap between the stat rows and the most valuable box (the panel's flex gap)
local BOX_PAD_X = 8 -- the most valuable box (farm.js: padding 6 px 8 px)
local BOX_PAD_Y = 6
local LIST_W = 190 -- the item list's width at least (farm.js)
local SUMMARY_MIN_W = 200 -- the least width of the summary in the full view: its labels and figures stay whole
local TOGGLE_W = 16 -- the list tab's column, between the summary and the list
local TITLE_ICON = 28 -- .ib: the title bar's icon buttons
local TITLE_GLYPH = 16
local TITLE_GAP = 2
local TITLE_TEXT_X = 14 -- the title's left inset (.tb padding)
local ICON = 16 -- a list row's icon and the most valuable line's icon
local BAG_ICON = 28 -- the empty state's bag
local ROW_H = 25 -- a list row: 4 px padding, a line of text and the 1 px rule (.row)
local ROW_PAD_X = 8
local LIST_INSET = 0
local ROW_EDGE = 0
local LIST_MAX = 10
-- The footer strip: the window's footer bar (.ft: 38 px high, 10 px side padding), across the full width.
local FOOTER_H = 38
local FOOTER_INSET = 0
local FOOTER_GAP = 4
local FOOTER_TEXT_PAD = 10
-- The narrowest room for the coins and the time; below it the footer shows only the gold per hour and the item count.
local FOOTER_REST_MIN_W = 24
local STAT_H = 18 -- one 13 px line (1.4 of the size): the rows of the .kv block are 26 px apart with KV_GAP
-- The resize limits of each view (owner decision 2026-12-17): the full view resizes between 380 x 200 and 640 x 600, the
-- compact view between 260 x 200 and 640 x 600. The frame takes the limits of the view it shows.
local RESIZE_MIN = {
	[MODE_FULL] = { w = 380, h = 200 },
	[MODE_COMPACT] = { w = 260, h = 200 },
}
local RESIZE_MAX_W = 640
local RESIZE_MAX_H = 600 -- the absolute safety cap; the real maximum height is driven by the content (see Layout)

-- A size cut to the limits of its view.
local function FitToLimits(mode, size)
	local min = RESIZE_MIN[mode]
	return {
		w = math.max(min.w, math.min(RESIZE_MAX_W, size.w)),
		h = math.max(min.h, math.min(RESIZE_MAX_H, size.h)),
	}
end
local STAT_ORDER = { "time", "money", "items", "rate" }
-- The default size of each view: a new window, and the height a switch to compact takes.
local SIZES = {
	[MODE_FULL] = { w = 460, h = 300 },
	[MODE_COMPACT] = { w = 260, h = 240 },
}
local TICK_SEC = 1
-- The toast of a valuable loot stays 5 s when the widget is closed (it asks the player to open it), 2.5 s otherwise.
local TOAST_SEC = 2.5
local ALERT_HIDDEN_TOAST_SEC = 5
local DEFAULT_ALPHA = 1.0
local TEXT_ALPHA_BONUS = 0.05 -- the texts are always 5 percentage points less transparent than the widget

Agio.Strings.Register("farm_widget", {
	lbl_title = { es = "Farm", en = "Farm" },
	lbl_time = { es = "Tiempo", en = "Time" },
	-- The coin looted from corpses (money loot only, never the item value), in gold, silver and copper.
	lbl_money = { es = "Monedas", en = "Coins" },
	lbl_items = { es = "Objetos", en = "Items" },
	lbl_rate = { es = "Oro por hora", en = "Gold per hour" },
	btn_start = { es = "Iniciar", en = "Start" },
	btn_pause = { es = "Pausar", en = "Pause" },
	btn_resume = { es = "Continuar", en = "Resume" },
	btn_reset = { es = "Reiniciar", en = "Reset" },
	tip_mode_compact = { es = "Vista compacta", en = "Compact view" },
	tip_mode_full = { es = "Vista completa", en = "Full view" },
	tip_list_hide = { es = "Ocultar la lista", en = "Hide the list" },
	tip_list_show = { es = "Mostrar la lista", en = "Show the list" },
	empty_priciest = { es = "Sin objetos todavía", en = "No items yet" },
	empty_list = { es = "Sin botín todavía", en = "No loot yet" },
	unnamed = { es = "Objeto sin nombre", en = "Unnamed item" },
	item_qty = { es = "x%d", en = "x%d" },
	per_hour = { es = "%s / h", en = "%s / h" },
	-- The footer strip: the coins and the time after the gold per hour (per_hour, on the accent), the item count at the right.
	footer_rest = { es = "· %s · %s", en = "· %s · %s" },
	compact_items = { es = "%d obj.", en = "%d items" },
	toast_paused = { es = "Sesión de Farm en pausa.", en = "Farm session paused." },
	toast_reset = { es = "Sesión de Farm reiniciada.", en = "Farm session reset." },
	toast_alert = { es = "Botín valioso: %s · %s", en = "Valuable loot: %s · %s" },
	toast_alert_hidden = {
		es = "Botín valioso: %s · %s. Abre el widget de Farm.",
		en = "Valuable loot: %s · %s. Open the farm widget.",
	},
})

local function Str(key, ...)
	return Agio.Strings.T("farm_widget", key, ...)
end

local function FarmStr(key, ...)
	return Agio.Strings.T("farm", key, ...)
end

-- ---------------------------------------------------------------------------
-- Pure helpers (offline tests use them too)
-- ---------------------------------------------------------------------------

--- The entries of the item list: the last looted entries of the snapshot, newest first, without the entries of zero value
--- (quest and unsellable items count in the session, not in this list). At most LIST_MAX.
---@param snap table a Agio.FarmSession snapshot
---@return table[]
function FarmWidget.VisibleRecent(snap)
	local out = {}
	local recent = (snap and snap.recent) or {}
	for i = 1, #recent do
		local e = recent[i]
		if (tonumber(e.value) or 0) > 0 then
			out[#out + 1] = e
			if #out >= LIST_MAX then
				break
			end
		end
	end
	return out
end

--- The entries of the compact list: VisibleRecent without the most valuable item, which the compact view pins as its first row.
---@param snap table a Agio.FarmSession snapshot
---@return table[]
function FarmWidget.CompactRecent(snap)
	local pinned = snap and snap.priciest and snap.priciest.itemKey or nil
	local out = {}
	local list = FarmWidget.VisibleRecent(snap)
	for i = 1, #list do
		if pinned == nil or list[i].itemKey ~= pinned then
			out[#out + 1] = list[i]
		end
	end
	return out
end

--- The key of the start, pause or resume label for a session state.
---@param state string idle | running | paused
---@return string key
function FarmWidget.PrimaryKey(state)
	if state == STATE.RUNNING then
		return "btn_pause"
	end
	if state == STATE.PAUSED then
		return "btn_resume"
	end
	return "btn_start"
end

--- The mode a stored value means: compact only when it says so, full otherwise.
---@param value any
---@return string
function FarmWidget.ModeOf(value)
	return value == MODE_COMPACT and MODE_COMPACT or MODE_FULL
end

---@param value any
---@return number alpha between the preference bounds (0.3 to 1.0)
local function AlphaOf(value)
	local a = tonumber(value) or DEFAULT_ALPHA
	return math.max(0.3, math.min(1.0, a))
end

--- The rows of the item list that fit in an area of `areaH` pixels.
---@param areaH number
---@return integer
local function ListRowsFor(areaH)
	local n = math.floor(math.max(0, areaH - LIST_INSET) / ROW_H)
	return math.max(0, math.min(LIST_MAX, n))
end

--- The height of the title bar: the body starts under it (the skin's own height for the variation).
---@return number
local function BodyTop()
	return Agio.Theme.TitleBar.Bottom()
end

-- ---------------------------------------------------------------------------
-- State of the window (the frame exists after the first show)
-- ---------------------------------------------------------------------------

-- The window's frame; the window shell may set a save hook on it (_persistLayout).
---@class FarmWidgetFrame: Frame
---@field _persistLayout fun()|nil
---@field _agioResizeBounds number[]|nil
---@field _agioWindowKey string|nil
---@field UpdateHelpButton fun(self: FarmWidgetFrame)|nil
---@field titlebar Frame
---@field closeButton Button
---@field _twBgAlpha number|nil
---@field _farmOpacity number|nil
---@field _farmOpacityText number|nil
---@field _farmOpacityFactor number|nil

---@type FarmWidgetFrame?
local frame = nil
local ticker = nil
-- The widget was shown once in this session (manually or by the first loot of an auto-started session): a later loot does
-- not open it again.
local autoShown = false
local view = {
	mode = MODE_FULL,
	listHidden = false,
	-- The size each mode was left at (windowLayout.farmWidget.sizes); a mode without one takes SIZES.
	sizes = {},
}
local parts = {}

local function Stored()
	return Agio.Config.GetLayout(LAYOUT_KEY) or {}
end

-- SaveLayout merges the fields, so the position and size the frame saves keep these fields.
local function Remember(fields)
	Agio.Config.SaveLayout(LAYOUT_KEY, fields)
end

-- The sizes stored per mode; a mode with no valid stored size is left out (it takes its default).
local function StoredSizes()
	local stored = Stored().sizes
	local sizes = {}
	if type(stored) == "table" then
		for _, mode in ipairs({ MODE_FULL, MODE_COMPACT }) do
			local size = stored[mode]
			if type(size) == "table" and type(size.w) == "number" and type(size.h) == "number" then
				sizes[mode] = { w = size.w, h = size.h }
			end
		end
	end
	return sizes
end

local function Notify(text, kind, duration)
	Agio.Kit.Notify(text, kind or "info", duration or TOAST_SEC)
end

-- The toast that asks the player to open the widget: a valuable loot while it is closed, the test of the alert too.
local function ToastOpenWidget(name, copper)
	local itemName = (type(name) == "string" and name ~= "") and name or Str("unnamed")
	local valueText = Agio.Money.FormatCompact(tonumber(copper) or 0)
	Notify(Str("toast_alert_hidden", itemName, valueText), "info", ALERT_HIDDEN_TOAST_SEC)
end

-- The farmWindowAlpha preference fades the whole widget: backgrounds, borders, panels, rules and icons take `alpha`, while
-- the texts keep `min(1, alpha + 0.05)`. The frame carries the text alpha and the non-text parts are scaled by
-- alpha / textAlpha, so every text is exactly 5 percentage points less transparent than the rest of the widget.
local function ApplyOpacity()
	if not frame then
		return
	end
	local alpha = AlphaOf(Agio.Config.Get("farmWindowAlpha"))
	local textAlpha = math.min(1, alpha + TEXT_ALPHA_BONUS)
	local factor = textAlpha > 0 and (alpha / textAlpha) or 0
	frame._farmOpacity = alpha
	frame._farmOpacityText = textAlpha
	frame._farmOpacityFactor = factor
	frame:SetAlpha(textAlpha)
	local function FadeBackground(f)
		if type(f) == "table" then
			Agio.Theme.SetBackgroundAlpha(f, factor)
		end
	end
	FadeBackground(frame)
	FadeBackground(frame.titlebar)
	FadeBackground(parts.footer)
	FadeBackground(parts.priciestBox)
	for _, btn in ipairs({ parts.headerPrimary, parts.headerReset, parts.headerMode, parts.tab, frame.closeButton }) do
		if type(btn) == "table" and btn.SetAlpha then
			btn:SetAlpha(factor)
		end
	end
	if type(parts.pinnedSel) == "table" and parts.pinnedSel.SetAlpha then
		parts.pinnedSel:SetAlpha(factor)
	end
	for _, tex in ipairs({ parts.listEmptyIcon, parts.priciestIcon }) do
		if type(tex) == "table" and tex.SetAlpha then
			tex:SetAlpha(factor)
		end
	end
	local rows = parts.rows or {}
	for i = 1, LIST_MAX do
		local row = rows[i]
		if row then
			if type(row._icon) == "table" and row._icon.SetAlpha then
				row._icon:SetAlpha(factor)
			end
			FadeBackground(row)
		end
	end
end

-- ---------------------------------------------------------------------------
-- Controls
-- ---------------------------------------------------------------------------

-- A FontString that keeps the full text it is fitted from (the fit shortens the shown text, never this one).
---@class FarmWidgetText: FontString
---@field _full string|nil
---@field _coins string|nil the coins of the footer strip (inspection)
---@field _rate string|nil the gold per hour of the footer strip (inspection)

-- The icon button of the window: a Button with its glyph texture and the tooltip it shows on hover.
---@class FarmWidgetIcon: Button
---@field _tex Texture
---@field _tooltip string|nil

-- An icon with no frame and no background: the glyph alone, dimmed at rest and bright on hover. The tooltip is a translated
-- text. The glyph follows the skin layer (Agio.Theme.Icons.Bind), and SetIcon changes the glyph of the button.
local function IconButton(parent, size, iconName, tooltip, onClick, glyph)
	local btn = CreateFrame("Button", nil, parent) ---@cast btn FarmWidgetIcon
	btn:SetSize(size, size)
	btn:RegisterForClicks("LeftButtonUp")
	local tex = btn:CreateTexture(nil, "ARTWORK")
	local g = glyph or size
	tex:SetSize(g, g)
	tex:SetPoint("CENTER", btn, "CENTER", 0, 0)
	btn._tex = tex
	btn._tooltip = tooltip
	Icons.Bind(tex, iconName, { tint = "text" })
	tex:SetAlpha(0.75)
	btn:SetScript("OnEnter", function(self)
		self._tex:SetAlpha(1)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" and type(self._tooltip) == "string" and self._tooltip ~= "" then
			tip:SetOwner(self, "ANCHOR_LEFT")
			tip:SetText(self._tooltip)
			tip:Show()
		end
	end)
	btn:SetScript("OnLeave", function(self)
		self._tex:SetAlpha(0.75)
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)
	btn:SetScript("OnClick", onClick)
	return btn
end

local function SetIcon(btn, iconName, tooltip)
	Icons.Bind(btn._tex, iconName)
	btn._tooltip = tooltip
end

-- One stat row of the left panel: a label, and its value on the right (below the label when they do not fit beside each
-- other at the current text scale).
local function StatRow(panel, labelText)
	local row = { label = Agio.Theme.CreateText(panel, "muted", 12), value = Agio.Theme.CreateText(panel, "text", 12) } -- 13 px, the .kv rows
	row.label:SetText(labelText)
	row.label:SetJustifyH("LEFT")
	row.value:SetJustifyH("RIGHT")
	return row
end

-- A row of the session list: its icon, its name, its quantity and its value.
---@class FarmWidgetListRow: Frame
---@field _icon Texture
---@field _rule Texture
---@field _value FontString
---@field _qty FontString
---@field _name FontString
---@field _itemKey string|nil the item the row shows (inspection)

local function MakeListRow(parent)
	local row = CreateFrame("Frame", nil, parent) ---@cast row FarmWidgetListRow
	row:SetHeight(ROW_H)
	row._icon = row:CreateTexture(nil, "ARTWORK")
	row._icon:SetSize(ICON, ICON)
	row._icon:SetPoint("LEFT", row, "LEFT", ROW_PAD_X, 0)
	row._value = Agio.Theme.CreateText(row, "text", 12)
	row._value:SetPoint("RIGHT", row, "RIGHT", -ROW_PAD_X, 0)
	row._value:SetJustifyH("RIGHT")
	row._qty = Agio.Theme.CreateText(row, "dim", 12)
	row._qty:SetPoint("RIGHT", row._value, "LEFT", -8, 0)
	row._qty:SetJustifyH("RIGHT")
	row._name = Agio.Theme.CreateText(row, "text", 12)
	row._name:SetPoint("LEFT", row._icon, "RIGHT", 6, 0)
	row._name:SetJustifyH("LEFT")
	row._name:SetWordWrap(false)
	-- The row's rule (prototype .row border-bottom): a 1 px line of the skin's line colour, along the bottom edge.
	local rule = Theme.Region(row, "rule", "BORDER")
	---@cast rule Texture
	row._rule = rule
	row._rule:SetHeight(1)
	row._rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
	row._rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
	Agio.Theme.Color(row._rule, "line")
	return row
end

-- Paints one list entry: its icon, its name in the quality colour of the item (the skin's text colour when it has no
-- quality), fitted to the free width, the quantity and the value.
local function RenderListRow(row, e)
	row._itemKey = e.itemKey
	if e.icon then
		row._icon:SetTexture(e.icon)
		row._icon:Show()
	else
		row._icon:Hide()
	end
	row._value:SetText(Agio.Money.FormatCompact(tonumber(e.value) or 0))
	row._qty:SetText(Str("item_qty", tonumber(e.qty) or 0))
	local name = e.name or Str("unnamed")
	local rowW = row:GetWidth() or 0
	-- The name keeps 8 px from the quantity, which sits 8 px left of the value (the row's right side is pad + value + 8 + qty + 8).
	local rightW = ROW_PAD_X + (row._value:GetStringWidth() or 0) + 8 + (row._qty:GetStringWidth() or 0) + 8
	local free = rowW - (ROW_PAD_X + ICON + 6) - rightW
	Agio.Theme.FitText(row._name, name, math.max(24, free))
	local c = Agio.Theme.Token("text")
	if e.quality ~= nil then
		c = { Agio.Theme.QualityColor(e.quality) }
	end
	row._name:SetTextColor(c[1], c[2], c[3], 1)
end

-- The text of a footer figure, fitted to its width (the full text is kept on the string as `_full`).
local function FitLine(fs, maxW)
	Agio.Theme.FitText(fs, fs._full or "", math.max(0, maxW))
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------

-- The title bar's icon controls: start or pause, reset and the mode switch, left of the close button (the shell's extra
-- controls frame, anchored at the right of the bar). They are added from the right, each to the left of the one before, so
-- they keep their order at any size. The shell's close button stays; the title starts at the left inset as in the prototype.
local function BuildHeader(f)
	local extra = f.titleExtra
	parts.header = f.titlebar
	parts.headerClose = f.closeButton
	parts.headerMode = IconButton(extra, TITLE_ICON, "farm_collapse", Str("tip_mode_compact"), function()
		FarmWidget.ToggleMode()
	end, TITLE_GLYPH)
	parts.headerMode:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
	parts.headerReset = IconButton(extra, TITLE_ICON, "farm_reset", Str("btn_reset"), function()
		FarmWidget.OnReset()
	end, TITLE_GLYPH)
	parts.headerReset:SetPoint("RIGHT", parts.headerMode, "LEFT", -TITLE_GAP, 0)
	parts.headerPrimary = IconButton(extra, TITLE_ICON, "farm_play", Str("btn_start"), function()
		FarmWidget.OnPrimary()
	end, TITLE_GLYPH)
	parts.headerPrimary:SetPoint("RIGHT", parts.headerReset, "LEFT", -TITLE_GAP, 0)
	-- A zero-width frame does not lay out its children in the client: the strip takes the width of its three icon buttons.
	extra:SetWidth(3 * TITLE_ICON + 2 * TITLE_GAP)
	f.title:ClearAllPoints()
	f.title:SetPoint("LEFT", f.titlebar, "LEFT", TITLE_TEXT_X, 0)
	f.title:SetJustifyH("LEFT")
end

-- From this many copper the pinned value may drop its silver to fit the name (100 gold).
local PINNED_GOLD_ONLY_FROM = 100 * 10000

-- Fits the pinned name in the room that the row keeps for its quantity and value. The value is the full compact money first;
-- when the name is cut and the value is 100 gold or more, the value drops its silver (285g) and the name gets the room back.
---@param lineW number the row's inner width
---@param fixedW number what the row keeps before the name (icon and paddings)
local function FitPinnedName(lineW, fixedW)
	parts.priciestValue:SetText(Agio.Money.FormatCompact(parts.priciestCopper or 0))
	local function Fit()
		local valueW = parts.priciestValue:GetStringWidth() or 0
		local qtyW = parts.priciestQty:GetStringWidth() or 0
		local full = parts.priciestName._full or ""
		local shown = Agio.Theme.FitText(parts.priciestName, full, math.max(24, lineW - fixedW - qtyW - valueW - 16))
		return shown ~= full
	end
	if Fit() and (parts.priciestCopper or 0) >= PINNED_GOLD_ONLY_FROM then
		parts.priciestValue:SetText(Agio.Money.FormatGold(parts.priciestCopper))
		Fit()
	end
end

-- The most valuable line's place. Full: in the box of the summary (parts.priciestBox). Compact: the pinned row, at the top of
-- the item list (parts.right). Either way the offset of its animation is added (a rise moves it up and back; 0 at rest).
local function AnchorPriciest()
	if not parts.priciestLine then
		return
	end
	local offset = Agio.PriciestAnim.Offset()
	parts.priciestLine:ClearAllPoints()
	if view.mode == MODE_FULL then
		if not parts.priciestBox then
			return
		end
		parts.priciestLine:SetPoint("TOPLEFT", parts.priciestBox, "TOPLEFT", BOX_PAD_X, offset - BOX_PAD_Y)
	else
		parts.priciestLine:SetPoint("TOPLEFT", parts.right, "TOPLEFT", ROW_EDGE, offset - ROW_EDGE)
	end
end

-- Places the most valuable line's icon, name and flash inside the line (the line itself is placed by AnchorPriciest). The name
-- is fitted to the width left by the icon and never runs past the line's right edge.
---@param lineW number
---@param lineH number
---@param iconSize number
local function PlacePriciestParts(lineW, lineH, iconSize)
	parts.priciestLine:SetSize(lineW, lineH)
	parts.priciestIcon:SetSize(iconSize, iconSize)
	parts.priciestIcon:ClearAllPoints()
	parts.priciestIcon:SetPoint("TOPLEFT", parts.priciestLine, "TOPLEFT", 0, 0)
	parts.priciestValue:ClearAllPoints()
	parts.priciestValue:SetPoint("RIGHT", parts.priciestLine, "RIGHT", 0, 0)
	parts.priciestQty:ClearAllPoints()
	parts.priciestQty:SetPoint("RIGHT", parts.priciestValue, "LEFT", -8, 0)
	parts.priciestName:ClearAllPoints()
	parts.priciestName:SetPoint("LEFT", parts.priciestIcon, "RIGHT", 6, 0)
	parts.priciestName:SetPoint("RIGHT", parts.priciestQty, "LEFT", -8, 0)
	FitPinnedName(lineW, iconSize + 6)
	parts.priciestFlash:ClearAllPoints()
	parts.priciestFlash:SetPoint("TOPLEFT", parts.priciestLine, "TOPLEFT", -4, 3)
	parts.priciestFlash:SetPoint("BOTTOMRIGHT", parts.priciestLine, "BOTTOMRIGHT", 4, -3)
end

-- The pinned row's place in the compact list: its icon at the left, centred on the row, its value at the right, and the name
-- fitted between them. The flash frame covers the row, so the loot alert animation plays on it (the same frame as the full view).
---@param lineW number the row's width (the list's inner width)
local function PlacePinnedParts(lineW)
	parts.priciestLine:SetSize(lineW, ROW_H)
	parts.priciestIcon:SetSize(ICON, ICON)
	parts.priciestIcon:ClearAllPoints()
	parts.priciestIcon:SetPoint("LEFT", parts.priciestLine, "LEFT", ROW_PAD_X, 0)
	parts.priciestValue:ClearAllPoints()
	parts.priciestValue:SetPoint("RIGHT", parts.priciestLine, "RIGHT", -ROW_PAD_X, 0)
	parts.priciestQty:ClearAllPoints()
	parts.priciestQty:SetPoint("RIGHT", parts.priciestValue, "LEFT", -8, 0)
	parts.priciestName:ClearAllPoints()
	parts.priciestName:SetPoint("LEFT", parts.priciestIcon, "RIGHT", 6, 0)
	parts.priciestName:SetPoint("RIGHT", parts.priciestQty, "LEFT", -8, 0)
	FitPinnedName(lineW, 2 * ROW_PAD_X + ICON + 6)
	parts.priciestFlash:ClearAllPoints()
	parts.priciestFlash:SetPoint("TOPLEFT", parts.priciestLine, "TOPLEFT", -4, 3)
	parts.priciestFlash:SetPoint("BOTTOMRIGHT", parts.priciestLine, "BOTTOMRIGHT", 4, -3)
end

-- The pinned row's selection: the theme paints it (Agio.Theme.Selection, its accent tint and its bar when the skin
-- has one; the skin's own strength, so nothing is set here). Painted when the window is built and on every live style change.
local function PaintPinnedSelection()
	if parts.pinnedSelTex then
		Agio.Theme.Selection(parts.pinnedSelTex)
	end
end

local function BuildLeft(f)
	local left = CreateFrame("Frame", nil, f)
	parts.left = left
	parts.stats = {
		time = StatRow(left, Str("lbl_time")),
		money = StatRow(left, Str("lbl_money")),
		items = StatRow(left, Str("lbl_items")),
		rate = StatRow(left, Str("lbl_rate")),
	}
	-- The most valuable box (farm.js: a box with its padding and a 1 px rule): the item line only, with no heading.
	parts.priciestBox = CreateFrame("Frame", nil, left)
	Theme.Paint(parts.priciestBox, "panel")
	-- The line is one frame (its icon and name), which the alert animation moves (Agio.PriciestAnim). It belongs to the window,
	-- not to the summary panel, because the compact view shows it too and the panel is hidden there. The flash frame sits under
	-- it: the accent flash of the animation.
	local base = left:GetFrameLevel() or 0
	-- The pinned row's selection (compact only) sits under the flash and the line, and follows the line when the alert moves it.
	parts.pinnedSel = CreateFrame("Frame", nil, f)
	parts.pinnedSel:SetFrameLevel(base + 1)
	parts.pinnedSel:Hide()
	parts.pinnedSelTex = parts.pinnedSel:CreateTexture(nil, "BACKGROUND")
	parts.pinnedSelTex:SetPoint("TOPLEFT", parts.pinnedSel, "TOPLEFT", 0, 0)
	parts.pinnedSelTex:SetPoint("BOTTOMRIGHT", parts.pinnedSel, "BOTTOMRIGHT", 0, 0)
	parts.priciestFlash = CreateFrame("Frame", nil, f)
	parts.priciestFlash:SetFrameLevel(base + 2)
	-- At rest the flash is hidden; the animation shows it while it plays and hides it when it stops.
	parts.priciestFlash:Hide()
	parts.priciestLine = CreateFrame("Frame", nil, f)
	parts.priciestLine:SetFrameLevel(base + 3)
	parts.priciestIcon = parts.priciestLine:CreateTexture(nil, "ARTWORK")
	parts.priciestIcon:SetSize(ICON, ICON)
	local priciestName = Agio.Theme.CreateText(parts.priciestLine, "text", 12) ---@cast priciestName FarmWidgetText
	parts.priciestName = priciestName
	parts.priciestName:SetJustifyH("LEFT")
	parts.priciestName:SetWordWrap(false)
	-- The pinned row's value (compact only): the item's value in the list's money format, at the right of the row.
	local priciestValue = Agio.Theme.CreateText(parts.priciestLine, "text", 12) ---@cast priciestValue FarmWidgetText
	parts.priciestValue = priciestValue
	parts.priciestValue:SetJustifyH("RIGHT")
	parts.priciestValue:SetWordWrap(false)
	-- The stack quantity of the most valuable item (xN), in both modes, like the list rows and the prototype's A.item.
	local priciestQty = Agio.Theme.CreateText(parts.priciestLine, "dim", 12) ---@cast priciestQty FarmWidgetText
	parts.priciestQty = priciestQty
	parts.priciestQty:SetJustifyH("RIGHT")
	parts.priciestQty:SetWordWrap(false)
	-- The animation is an extra: if binding it raises, Agio.SafeCall logs the error with its stack, the frames are forgotten
	-- and the widget goes on without animation (Play then returns false), so Build never stops half way.
	if not Agio.SafeCall(LOG, "farm.widget.anim_bind_failed", Agio.PriciestAnim.Bind, parts.priciestLine, parts.priciestFlash, AnchorPriciest) then
		Agio.PriciestAnim.Bind(nil)
	end
	-- A live style change repaints the name in the palette role it had (dim or text); a quality colour stays. The pinned row's
	-- selection is repainted by the skin too.
	Agio.Theme.OnChange(function()
		local c = parts.priciestRole and Agio.Theme.Token(parts.priciestRole)
		if c and parts.priciestName then
			parts.priciestName:SetTextColor(c[1], c[2], c[3], 1)
		end
		PaintPinnedSelection()
		-- After the icons have repainted: Icons.Bind resets a texture's alpha to 1, and this keeps the widget opacity in
		-- force across a theme change.
		ApplyOpacity()
	end)
	PaintPinnedSelection()
	return left
end

local function BuildRight(f)
	local right = CreateFrame("Frame", nil, f)
	parts.right = right
	parts.rows = {}
	for i = 1, LIST_MAX do
		parts.rows[i] = MakeListRow(right)
	end
	-- The empty state (prototype .empty): a bag over the caption, centred in the list.
	parts.listEmptyIcon = right:CreateTexture(nil, "ARTWORK")
	parts.listEmptyIcon:SetSize(BAG_ICON, BAG_ICON)
	Icons.Bind(parts.listEmptyIcon, "bag", { tint = "muted" })
	parts.listEmpty = Agio.Theme.CreateText(right, "muted", 12)
	parts.listEmpty:SetText(Str("empty_list"))
	parts.listEmpty:SetJustifyH("CENTER")
	return right
end

-- The compact footer strip: the window's footer bar (the footer role: the side colour and a top rule), across the bottom. Its
-- texts: the gold per hour in the accent, the coins and the time after it, and the item count at the right, dim.
local function BuildFooter(f)
	local footer = CreateFrame("Frame", nil, f)
	Theme.Paint(footer, "footer")
	footer:SetHeight(FOOTER_H)
	footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", FOOTER_INSET, FOOTER_INSET)
	footer:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -FOOTER_INSET, FOOTER_INSET)
	parts.footer = footer
	local rate = Agio.Theme.CreateText(footer, "accent", 12) ---@cast rate FarmWidgetText
	rate:SetJustifyH("LEFT")
	rate:SetWordWrap(false)
	parts.footerRate = rate
	local rest = Agio.Theme.CreateText(footer, "text", 12) ---@cast rest FarmWidgetText
	rest:SetJustifyH("LEFT")
	rest:SetWordWrap(false)
	parts.footerRest = rest
	local items = Agio.Theme.CreateText(footer, "muted", 12) ---@cast items FarmWidgetText
	items:SetJustifyH("RIGHT")
	items:SetWordWrap(false)
	parts.footerItems = items
	return footer
end

local function BuildBody(f)
	BuildLeft(f)
	BuildRight(f)
	BuildFooter(f)
	-- The list tab sits in the gap between the summary panel and the list: the two panels carry their own edges.
	parts.tab = IconButton(f, TOGGLE_W, "chevron_right", Str("tip_list_hide"), function()
		FarmWidget.ToggleList()
	end)
end

local function SyncModeIcon()
	if view.mode == MODE_FULL then
		SetIcon(parts.headerMode, "farm_collapse", Str("tip_mode_compact"))
	else
		SetIcon(parts.headerMode, "farm_expand", Str("tip_mode_full"))
	end
end

-- Applies the resize limits of a view to the frame (the shell set those of the view the window opened in). The maximum
-- height defaults to the absolute cap until Layout computes the content-driven one (the end of the summary's "Most
-- valuable" box or of the item rows, whichever is taller).
local function SetResizeLimits(mode, maxH, minH)
	if not frame then
		return
	end
	local min = RESIZE_MIN[mode]
	maxH = tonumber(maxH) or RESIZE_MAX_H
	minH = tonumber(minH) or min.h
	frame._agioResizeBounds = { min.w, minH, RESIZE_MAX_W, maxH }
	if frame.SetResizeBounds then
		frame:SetResizeBounds(min.w, minH, RESIZE_MAX_W, maxH)
	elseif frame.SetMinResize and frame.SetMaxResize then
		frame:SetMinResize(min.w, minH)
		frame:SetMaxResize(RESIZE_MAX_W, maxH)
	end
end

local function Build()
	if frame then
		return frame
	end
	view.mode = FarmWidget.ModeOf(Stored().mode)
	view.listHidden = Stored().listHidden == true
	view.sizes = StoredSizes()
	local size = FitToLimits(view.mode, view.sizes[view.mode] or SIZES[view.mode])
	frame = Theme.Window.Create({
		key = view.mode == MODE_COMPACT and "farmCompact" or "farm",
		name = FRAME_NAME,
		title = Str("lbl_title"),
		logo = false,
		header = false,
		contentPad = false,
		nav = false,
		escape = false,
		-- The title bar's icon controls are added by BuildHeader to this extra frame (the shell makes it here).
		titleExtra = function() end,
		onClose = function()
			FarmWidget.Hide()
		end,
		width = size.w,
		height = size.h,
		layoutKey = LAYOUT_KEY,
		minW = RESIZE_MIN[view.mode].w,
		minH = RESIZE_MIN[view.mode].h,
		maxW = RESIZE_MAX_W,
		maxH = RESIZE_MAX_H,
	}) ---@cast frame FarmWidgetFrame
	-- The window transparency of the configuration does not apply to Farm: its farmWindowAlpha is its only opacity.
	Theme.SetOwnOpacity(frame)
	frame:EnableMouse(true)
	-- Dragging the body moves the frame; the buttons take their own clicks, so they do not drag it.
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self)
		self:StartMoving()
	end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
	end)
	BuildHeader(frame)
	BuildBody(frame)
	ApplyOpacity()
	SyncModeIcon()
	-- HookScript, not SetScript: the layer's background hooks this size change too (it refits the background texture of
	-- the window), and SetScript would replace that hook.
	-- A resize lays the window out and fills the rows the new size holds at once (Refresh lays out first), not at the next tick.
	frame:HookScript("OnSizeChanged", function()
		if frame:IsShown() and not parts.adjustingHeight then
			Agio.Theme.Window.Resized(frame, "farm.widget", function()
				if frame:IsShown() and not parts.adjustingHeight then
					FarmWidget.Refresh()
				end
			end)
		end
	end)
	Agio.Theme.OnFontsChanged(function()
		if frame:IsShown() then
			FarmWidget.Layout()
			FarmWidget.Refresh()
		end
	end)
	-- The prices of the player's own house value the loot: a new one values the running session again.
	Agio.PriceFeed.Subscribe("farm.widget", {
		frame = frame,
		usesHouse = function(houseKey)
			return houseKey == Agio.AH.PlayerHouseKey()
		end,
		interval = 0.5,
		onChange = Agio.FarmSession.RevalueItems,
	})
	Agio.Log("debug", LOG, "farm.widget.built", "Farm widget built", { mode = view.mode })
	return frame
end

-- ---------------------------------------------------------------------------
-- Layout: the parts shown for the mode, placed in the window
-- ---------------------------------------------------------------------------

-- The summary of the left panel, from its top as the prototype's panel: the four stat rows (a label at the left, its value at
-- the right; the value goes under its label when they do not fit side by side), then the most valuable box.
local function LayoutSummary(width)
	local inner = width - LEFT_PAD_X * 2
	local y = LEFT_PAD_Y
	for i = 1, #STAT_ORDER do
		local row = parts.stats[STAT_ORDER[i]]
		local labelW = row.label:GetStringWidth() or 0
		local valueW = row.value:GetStringWidth() or 0
		local wrapped = labelW + valueW + 10 > inner
		row.label:ClearAllPoints()
		row.value:ClearAllPoints()
		row.label:SetPoint("TOPLEFT", parts.left, "TOPLEFT", LEFT_PAD_X, -y)
		if wrapped then
			row.value:SetPoint("TOPLEFT", parts.left, "TOPLEFT", LEFT_PAD_X, -(y + STAT_H))
			y = y + STAT_H + (row.value:GetStringHeight() or 0) + KV_GAP
		else
			row.value:SetPoint("TOPRIGHT", parts.left, "TOPRIGHT", -LEFT_PAD_X, -y)
			y = y + STAT_H + KV_GAP
		end
	end
	-- The box follows the rows: the last row's gap is taken back and the panel's gap put in its place.
	local boxY = y - KV_GAP + SUMMARY_GAP
	local lineW = inner - BOX_PAD_X * 2
	local boxH = BOX_PAD_Y * 2 + ICON
	parts.priciestBox:ClearAllPoints()
	parts.priciestBox:SetSize(inner, boxH)
	parts.priciestBox:SetPoint("TOPLEFT", parts.left, "TOPLEFT", LEFT_PAD_X, -boxY)
	PlacePriciestParts(lineW, ICON, ICON)
	AnchorPriciest()
	-- The bottom of the summary content in the window: the last row of the most valuable box plus the panel's bottom pad.
	return boxY + boxH + LEFT_PAD_Y
end

local function LayoutLeft(width, height)
	parts.left:ClearAllPoints()
	parts.left:SetSize(width, height)
	parts.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -BodyTop())
	LayoutSummary(width)
end

-- The item list in the given box: rows from the top, as many as the height holds (parts.rowCount), the empty state when
-- there are none. `topRows` rows above them are taken by the pinned row (compact), 0 in the full view.
local function LayoutList(right, width, height, rowCount, topRows)
	right:ClearAllPoints()
	right:SetSize(width, height)
	parts.rowCount = rowCount
	for i = 1, LIST_MAX do
		local row = parts.rows[i]
		local y = -(ROW_EDGE + (topRows + i - 1) * ROW_H)
		row._slot = topRows + i - 1
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", right, "TOPLEFT", ROW_EDGE, y)
		row:SetPoint("TOPRIGHT", right, "TOPRIGHT", -ROW_EDGE, y)
		row:SetHeight(ROW_H)
	end
	parts.listEmptyIcon:ClearAllPoints()
	parts.listEmptyIcon:SetPoint("CENTER", right, "CENTER", 0, 12)
	parts.listEmpty:ClearAllPoints()
	parts.listEmpty:SetPoint("TOP", parts.listEmptyIcon, "BOTTOM", 0, -6)
end

-- The item list's width in the full view: the window's width less the summary's least width, never less than LIST_W, so the
-- list takes the room the window has and its item names stay whole.
---@param w number the window's width
---@return number
local function ListW(w)
	return math.max(LIST_W, w - SUMMARY_MIN_W - TOGGLE_W)
end

-- Full mode: the summary on the left, the list tab at the divider, and the item list on the right (when it is shown). With the
-- list hidden the summary takes the room of the list and the tab stays at the right edge.
local function LayoutFull(w, h, showList)
	local top = BodyTop()
	local bodyH = h - top
	local toggleX = w - (showList and ListW(w) or 0) - TOGGLE_W
	LayoutLeft(toggleX, bodyH)
	if showList then
		LayoutList(parts.right, ListW(w), bodyH, ListRowsFor(bodyH), 0)
		parts.right:ClearAllPoints()
		parts.right:SetPoint("TOPLEFT", frame, "TOPLEFT", toggleX + TOGGLE_W, -top)
	end
	parts.tab:ClearAllPoints()
	parts.tab:SetPoint("CENTER", frame, "TOPLEFT", toggleX + TOGGLE_W / 2, -(top + bodyH / 2))
	SetIcon(parts.tab, showList and "chevron_right" or "chevron_left", Str(showList and "tip_list_hide" or "tip_list_show"))
end

-- The footer strip's texts, fitted to the strip: the item count at the right; the gold per hour (accent) at the left, then the
-- coins and the time, cut with an ellipsis before they reach the item count.
---@param w number the window's width
local function LayoutFooter(w)
	local inner = w - FOOTER_INSET * 2 - FOOTER_TEXT_PAD * 2
	parts.footerItems:ClearAllPoints()
	parts.footerItems:SetPoint("RIGHT", parts.footer, "RIGHT", -FOOTER_TEXT_PAD, 0)
	FitLine(parts.footerItems, inner)
	local leftW = inner - (parts.footerItems:GetStringWidth() or 0) - FOOTER_GAP
	parts.footerRate:ClearAllPoints()
	parts.footerRate:SetPoint("LEFT", parts.footer, "LEFT", FOOTER_TEXT_PAD, 0)
	FitLine(parts.footerRate, leftW)
	local rateW = parts.footerRate:GetStringWidth() or 0
	parts.footerRest:ClearAllPoints()
	parts.footerRest:SetPoint("LEFT", parts.footerRate, "RIGHT", FOOTER_GAP, 0)
	-- The coins and the time take what is left; with too little room for a readable cut they are left out, never a bare "…".
	local restW = leftW - rateW - FOOTER_GAP
	if restW < FOOTER_REST_MIN_W then
		parts.footerRest:SetText("")
	else
		FitLine(parts.footerRest, restW)
	end
end

-- Compact mode: the item list fills the window above the footer bar. Its first row is the pinned row (the most valuable item)
-- when there is one; the recent rows follow it and skip that item (FarmWidget.CompactRecent).
local function LayoutCompact(w, h)
	local top = BodyTop()
	local listH = h - top - FOOTER_H
	local rows = ListRowsFor(listH)
	local showList = rows > 0
	local pinnedOn = showList and parts.hasPriciest == true
	parts.pinnedOn = pinnedOn
	parts.right:SetShown(showList)
	if showList then
		LayoutList(parts.right, w, listH, pinnedOn and rows - 1 or rows, pinnedOn and 1 or 0)
		parts.right:ClearAllPoints()
		parts.right:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
		parts.right:SetSize(w, listH)
	else
		parts.rowCount = 0
	end
	-- The pinned row and its selection: one row wide, at the top of the list; hidden when there is no item or no row.
	parts.priciestLine:SetShown(pinnedOn)
	parts.pinnedSel:SetShown(pinnedOn)
	if pinnedOn then
		PlacePinnedParts(w - ROW_EDGE * 2)
		parts.pinnedSel:ClearAllPoints()
		parts.pinnedSel:SetPoint("TOPLEFT", parts.priciestLine, "TOPLEFT", 0, 0)
		parts.pinnedSel:SetPoint("BOTTOMRIGHT", parts.priciestLine, "BOTTOMRIGHT", 0, 0)
		AnchorPriciest()
	end
	LayoutFooter(w)
end

--- Places every part for the current mode and the window size. Runs on show, resize, mode and list changes and after a
--- font change.
function FarmWidget.Layout()
	if not frame then
		return
	end
	local w = frame:GetWidth() or SIZES[view.mode].w
	local h = frame:GetHeight() or SIZES[view.mode].h
	local full = view.mode == MODE_FULL
	local showList = full and not view.listHidden
	-- The maximum size follows the content: in the full view the end of the summary's most valuable box (with the
	-- panel's bottom pad), and in the compact view the ten rows the list can hold above the footer. The window is
	-- clamped to that maximum, so it can never grow into a large empty area.
	-- The minimum height follows the text size too: the window never gets so short that its content (the summary's box in
	-- the full view, the pinned row and the footer in the compact one) is cut at the bottom.
	local maxH, contentMinH
	if full then
		local toggleX = w - (showList and ListW(w) or 0) - TOGGLE_W
		parts.left:SetWidth(toggleX)
		local summaryBottom = LayoutSummary(toggleX)
		maxH = BodyTop() + summaryBottom
		contentMinH = maxH
	else
		maxH = BodyTop() + LIST_MAX * ROW_H + FOOTER_H
		contentMinH = BodyTop() + ROW_H + FOOTER_H
	end
	-- The window's default height (the prototype's 300 px full view) is never cut to the content: the content limit caps
	-- only a larger size the player asks for.
	maxH = math.max(maxH, SIZES[view.mode].h)
	maxH = math.floor(math.min(RESIZE_MAX_H, maxH) + 0.5)
	local minH = math.max(RESIZE_MIN[view.mode].h, math.min(RESIZE_MAX_H, math.ceil(contentMinH)))
	maxH = math.max(minH, maxH)
	SetResizeLimits(view.mode, maxH, minH)
	if h > maxH or h < minH then
		h = math.max(minH, math.min(maxH, h))
		parts.adjustingHeight = true
		frame:SetHeight(h)
		parts.adjustingHeight = false
	end
	parts.left:SetShown(full)
	parts.tab:SetShown(full)
	parts.right:SetShown(full and showList)
	parts.footer:SetShown(not full)
	for _, key in ipairs({ "time", "money", "items", "rate" }) do
		parts.stats[key].label:SetShown(full)
		parts.stats[key].value:SetShown(full)
	end
	-- The most valuable line is shown in both modes (in compact only when it has a row, see LayoutCompact); its quantity and
	-- value show in both modes when there is an item (the prototype's topLine and pinned row). Its flash is left to the
	-- animation (it hides when the animation stops).
	local hasPriciest = parts.hasPriciest == true
	parts.priciestValue:SetShown(hasPriciest)
	parts.priciestQty:SetShown(hasPriciest)

	if full then
		parts.priciestLine:Show()
		parts.pinnedSel:Hide()
		LayoutFull(w, h, showList)
	else
		LayoutCompact(w, h)
	end
	Agio.Log("debug", LOG, "farm.widget.layout", "Farm widget laid out", {
		mode = view.mode,
		listHidden = view.listHidden,
		width = math.floor(w + 0.5),
		height = math.floor(h + 0.5),
	})
end

-- ---------------------------------------------------------------------------
-- Refresh: the figures and the list of the current snapshot
-- ---------------------------------------------------------------------------

-- The item key of a snapshot's most valuable item, or nil when there is none.
---@param snap table|nil
---@return string|nil
local function PriciestKey(snap)
	local p = snap and snap.priciest
	return p and p.itemKey or nil
end

-- The most valuable line shows a new item (the first one of the session, or one that replaces the previous one). When the loot
-- alert is on and the item is worth more than its threshold, the line plays the chosen animation (Agio.PriciestAnim). The
-- line is shown in both modes, so the animation plays in either one, as long as the widget is open. Closed, nothing is queued:
-- the line shows the item the next time, and Show reads the line again without animating it.
---@param priciest table|nil the snapshot's most valuable item { itemKey, value }
local function OnPriciestChanged(priciest)
	if not priciest or Agio.Config.Get("farmLootAlertEnabled") ~= true then
		return
	end
	local threshold = tonumber(Agio.Config.Get("farmLootAlertThreshold")) or 0
	if not ((tonumber(priciest.value) or 0) > threshold) then
		return
	end
	local visible = FarmWidget.IsShown()
	local plan = Agio.PriciestAnim.Plan(Agio.Config.Get("farmLootAlertAnim"))
	local animated = visible and plan.animated and Agio.PriciestAnim.Play(plan.style) == true
	Agio.Log("debug", LOG, "farm.alert.anim", "Valuable item shown on the most valuable line", {
		style = plan.style,
		animated = animated,
		visible = visible,
		itemId = Agio.ItemKey.ToID(priciest.itemKey),
	})
end

--- Redraws the figures, the buttons and the list from a snapshot (the current one when none is given).
---@param snap table|nil
function FarmWidget.Refresh(snap)
	if not frame then
		return
	end
	local s = snap or Agio.FarmSession.GetSnapshot()
	local label = Str(FarmWidget.PrimaryKey(s.state))
	SetIcon(parts.headerPrimary, s.state == STATE.RUNNING and "farm_pause" or "farm_play", label)
	parts.stats.time.value:SetText(Agio.LocalTime.DurationText(s.elapsedSeconds))
	parts.stats.money.value:SetText(Agio.Money.Format(s.money))
	-- Objetos is the number of looted units (the prototype's m.objects = sum of quantities), never a money figure.
	parts.stats.items.value:SetText(tostring(math.floor(tonumber(s.itemCount) or 0)))
	parts.stats.rate.value:SetText(Agio.Money.FormatCompact(s.goldPerHour))

	-- The most valuable item of the session: its entry carries the name, icon and quality the core item data gave.
	local priciestEntry = nil
	if s.priciest then
		for i = 1, #s.items do
			if s.items[i].itemKey == s.priciest.itemKey then
				priciestEntry = s.items[i]
				break
			end
		end
	end
	local C = { dim = Agio.Theme.Token("muted"), text = Agio.Theme.Token("text"), accent = Agio.Theme.Token("acc"), shell = Agio.Theme.Token("shell"), green = Agio.Theme.Token("good"), red = Agio.Theme.Token("bad"), warn = Agio.Theme.Token("warn") }
	local r, g, b = C.dim[1], C.dim[2], C.dim[3]
	-- The palette role the name takes (nil: an item's quality colour, which does not follow the skin).
	---@type string|nil
	local role = "muted"
	if priciestEntry then
		role = "text"
		r, g, b = C.text[1], C.text[2], C.text[3]
		if priciestEntry.quality ~= nil then
			role = nil
			r, g, b = Agio.Theme.QualityColor(priciestEntry.quality)
		end
		parts.priciestName._full = priciestEntry.name or Str("unnamed")
		if priciestEntry.icon then
			parts.priciestIcon:SetTexture(priciestEntry.icon)
			parts.priciestIcon:Show()
		else
			parts.priciestIcon:Hide()
		end
	else
		parts.priciestName._full = Str("empty_priciest")
		parts.priciestIcon:Hide()
	end
	parts.priciestRole = role
	parts.priciestName:SetTextColor(r, g, b, 1)
	-- The pinned row (compact) shows the item's value in the list's money format; it has a row only when there is an item.
	parts.hasPriciest = s.priciest ~= nil
	-- The value of the pinned item is its line total (the units it shows as xN), as the item list shows it: the unit value times
	-- the quantity. The session's priciest entry carries the unit value only (FarmSession), so it is not the figure shown.
	local priciestValue = 0
	if priciestEntry then
		priciestValue = priciestEntry.value or (tonumber(priciestEntry.unitValue) or 0) * (tonumber(priciestEntry.qty) or 0)
	end
	parts.priciestCopper = tonumber(priciestValue) or 0
	parts.priciestValue:SetText(Agio.Money.FormatCompact(parts.priciestCopper))
	-- The stack quantity (xN) of the most valuable item: its total units in the session, as the item list shows it.
	local priciestQty = priciestEntry and tonumber(priciestEntry.qty) or 0
	parts.priciestQty:SetText(priciestEntry and Str("item_qty", math.floor(priciestQty)) or "")
	-- A new most valuable item plays its line's animation (after the line shows it).
	local key = PriciestKey(s)
	if key ~= parts.priciestKey then
		parts.priciestKey = key
		OnPriciestChanged(s.priciest)
	end

	-- The compact footer: the gold per hour (accent), then the coins and the time; the item count at the right. The layout fits
	-- the texts to the strip. The coins are kept apart for the inspection.
	parts.footerRate._rate = Str("per_hour", Agio.Money.FormatCompact(s.goldPerHour))
	parts.footerRate._full = parts.footerRate._rate
	parts.footerRest._coins = Agio.Money.Format(s.money)
	parts.footerRest._full = Str("footer_rest", parts.footerRest._coins, Agio.LocalTime.DurationText(s.elapsedSeconds))
	parts.footerItems._full = Str("compact_items", tonumber(s.itemCount) or 0)

	-- The layout decides how many rows the list holds; the rows past that count stay hidden. The compact list skips the pinned item.
	local list = view.mode == MODE_COMPACT and FarmWidget.CompactRecent(s) or FarmWidget.VisibleRecent(s)
	parts.listCount = #list
	FarmWidget.Layout()
	local capacity = parts.rowCount or 0
	for i = 1, LIST_MAX do
		local row = parts.rows[i]
		if list[i] and i <= capacity then
			RenderListRow(row, list[i])
			row:Show()
		else
			row:Hide()
		end
	end
	-- The compact view pins the most valuable item as its first row and removes it from the recent rows; that pinned row is
	-- still loot, so the "No loot yet" empty state shows only when nothing at all is shown (the prototype's compact body
	-- shows the empty state only while there is no most valuable item).
	local hasPinnedRow = view.mode == MODE_COMPACT and parts.pinnedOn == true
	local showEmpty = #list == 0 and not hasPinnedRow
	parts.listEmpty:SetShown(showEmpty)
	parts.listEmptyIcon:SetShown(showEmpty)
end

-- ---------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------

--- The start, pause or resume action of the state the session is in.
function FarmWidget.OnPrimary()
	local FS = Agio.FarmSession
	local state = FS.GetState()
	if state == STATE.RUNNING then
		if FS.Pause() then
			Notify(Str("toast_paused"), "info")
		end
	elseif state == STATE.PAUSED then
		if FS.Resume() then
			Notify(FarmStr("resumed"), "success")
		end
	else
		if FS.Start() then
			Notify(FarmStr("started"), "success")
		end
	end
	FarmWidget.Refresh()
end

--- Ends the session and clears its figures. Nothing is kept: the session lives in memory only.
function FarmWidget.OnReset()
	Agio.FarmSession.Reset()
	Notify(Str("toast_reset"), "success")
	FarmWidget.Refresh()
end

--- Switches the mode (full or compact) and remembers it. The window keeps the size it had in the mode it leaves; the mode it
--- enters takes the size stored for it, or its default (SIZES: full 460 x 300, compact 260 x 240). Both sizes are saved in
--- windowLayout.farmWidget.sizes.
---@param mode string "full" | "compact"
function FarmWidget.SetMode(mode)
	local m = FarmWidget.ModeOf(mode)
	if view.mode == m and frame then
		return
	end
	if frame then
		view.sizes[view.mode] = { w = math.floor(frame:GetWidth() + 0.5), h = math.floor(frame:GetHeight() + 0.5) }
		SetResizeLimits(m)
		local size = FitToLimits(m, view.sizes[m] or SIZES[m])
		frame:SetSize(size.w, size.h)
	end
	view.mode = m
	if frame then
		frame._agioWindowKey = m == MODE_COMPACT and "farmCompact" or "farm"
		SyncModeIcon()
		if frame.UpdateHelpButton then
			frame:UpdateHelpButton()
		end
	end
	Remember({ mode = m, sizes = view.sizes })
	if frame and frame._persistLayout then
		frame._persistLayout()
	end
	if frame then
		FarmWidget.Refresh()
		Theme.Text.OnContainerShown(frame)
		if Agio.Tour and Agio.Tour.Refresh then
			Agio.Tour.Refresh(frame)
		end
	end
	Agio.Log("info", LOG, "farm.widget.mode", "Farm widget mode changed", { mode = m })
end

function FarmWidget.ToggleMode()
	FarmWidget.SetMode(view.mode == MODE_FULL and MODE_COMPACT or MODE_FULL)
end

--- Shows or hides the item list of the full mode (remembered).
function FarmWidget.ToggleList()
	view.listHidden = not view.listHidden
	Remember({ listHidden = view.listHidden })
	Agio.Log("debug", LOG, "farm.widget.list", "Farm widget list toggled", { hidden = view.listHidden })
	FarmWidget.Layout()
	FarmWidget.Refresh()
	if frame then
		Theme.Text.OnContainerShown(frame)
	end
end

local function StartTicker()
	if ticker then
		return
	end
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.NewTicker) == "function" then
		ticker = timer.NewTicker(TICK_SEC, function()
			if frame and frame:IsShown() then
				FarmWidget.Refresh()
			end
		end)
	end
end

local function StopTicker()
	if ticker and type(ticker.Cancel) == "function" then
		ticker:Cancel()
	end
	ticker = nil
end

--- Shows the widget.
---@return boolean shown
function FarmWidget.Show()
	Build()
	---@cast frame -nil -- Build has just made the frame (it returns early only when it exists)
	ApplyOpacity()
	-- The line starts from the session as it is now: an item that came while the widget was hidden shows without its animation.
	parts.priciestKey = PriciestKey(Agio.FarmSession.GetSnapshot())
	frame:Show()
	autoShown = true
	Remember({ open = true })
	StartTicker()
	FarmWidget.Refresh()
	Theme.Text.OnContainerShown(frame)
	Agio.Log("info", LOG, "farm.widget.shown", "Farm widget shown", { mode = view.mode })
	return true
end

--- The toast of a valuable loot (LootAlert): the item and its value when the widget is open, else a toast that asks to open it.
---@param name string the item's name ("" when it has none)
---@param copper number the value of the stack
function FarmWidget.AlertToast(name, copper)
	if not FarmWidget.IsShown() then
		ToastOpenWidget(name, copper)
		return
	end
	Notify(Str("toast_alert", name ~= "" and name or Str("unnamed"), Agio.Money.FormatCompact(copper)), "success")
end

--- Hides the widget and remembers that it is closed (the close button and the `/agio farm` toggle both come here).
function FarmWidget.Hide()
	if frame then
		frame:Hide()
	end
	StopTicker()
	Remember({ open = false })
	Agio.Log("info", LOG, "farm.widget.hidden", "Farm widget hidden", { reason = "user" })
end

--- The `/agio farm` action: shows the widget when it is hidden, hides it when it is shown.
function FarmWidget.Toggle()
	if FarmWidget.IsShown() then
		FarmWidget.Hide()
		return false
	end
	return FarmWidget.Show()
end

---@return boolean
function FarmWidget.IsShown()
	return frame ~= nil and frame:IsShown() == true
end

--- Offline tests: the widget's frame, built or nil (the client also names it AgioFarmWidget).
---@return Frame|nil
function FarmWidget.FrameForTests()
	return frame
end

--- The zones the guided tour lights (UI/Tours/Farm.lua), for the widget's own window. Each zone lists the frames of the
--- current view; a frame the view hides is listed too, and the tour skips it. Nil for another window or before the build.
---@param window table|nil the window frame the tour passes
---@return table<string, table[]>|nil
function FarmWidget.TourZones(window)
	if not frame or window ~= frame then
		return nil
	end
	local full = view.mode == MODE_FULL
	local figures = {}
	if full then
		for _, key in ipairs(STAT_ORDER) do
			figures[#figures + 1] = parts.stats[key].label
			figures[#figures + 1] = parts.stats[key].value
		end
	else
		figures = { parts.footerRate, parts.footerRest, parts.footerItems }
	end
	local priciest = { parts.priciestBox }
	if not full then
		priciest = parts.pinnedOn == true and { parts.priciestLine } or {}
	end
	return {
		controls = { parts.headerPrimary, parts.headerReset, parts.headerMode },
		figures = figures,
		priciest = priciest,
		list = full and { parts.right, parts.tab } or { parts.right },
	}
end

--- Offline tests: drops the built window and its state, so the next show builds it again from the stored layout.
function FarmWidget.ResetForTests()
	StopTicker()
	if frame then
		frame:Hide()
	end
	frame = nil
	parts = {}
	autoShown = false
	view = { mode = MODE_FULL, listHidden = false }
end

--- Offline tests: the state the window shows (mode, parts, list rows, the header icons, the opacity, the size and the header).
--- The header icons are the frames themselves (`headerPrimary`, `headerReset`): a test clicks them through their OnClick.
function FarmWidget.StateForTests()
	local rows = 0
	local recentKeys, recentSlots = {}, {}
	-- Before the widget is built there are no rows (parts.rows is set by the build): zero rows, not an error.
	local listRows = parts.rows or {}
	for i = 1, LIST_MAX do
		local row = listRows[i]
		if row and row:IsShown() then
			rows = rows + 1
			recentKeys[#recentKeys + 1] = row._itemKey
			recentSlots[#recentSlots + 1] = row._slot
		end
	end
	return {
		built = frame ~= nil,
		shown = FarmWidget.IsShown(),
		mode = view.mode,
		listHidden = view.listHidden,
		leftShown = parts.left ~= nil and parts.left:IsShown() == true,
		-- The compact footer strip is shown in the compact view only.
		footerShown = parts.footer ~= nil and parts.footer:IsShown() == true,
		footer = parts.footer,
		footerRate = parts.footerRate,
		footerRest = parts.footerRest,
		footerItems = parts.footerItems,
		-- The footer's texts: the full text of each figure, and the coins apart (the coins of the footer, in both views' money format).
		footerRateText = parts.footerRate and parts.footerRate._full or nil,
		footerRestText = parts.footerRest and parts.footerRest._full or nil,
		footerCoins = parts.footerRest and parts.footerRest._coins or nil,
		footerItemsText = parts.footerItems and parts.footerItems._full or nil,
		-- The list: the rows shown, their items (the pinned item is never among the recent rows in compact), and the slot of each row
		-- (slot 0 is the top of the list; the pinned row is slot 0 when it shows, so the recent rows start at slot 1).
		rows = rows,
		recentKeys = recentKeys,
		recentSlots = recentSlots,
		right = parts.right,
		listEmptyShown = parts.listEmpty ~= nil and parts.listEmpty:IsShown() == true,
		listEmptyIconShown = parts.listEmptyIcon ~= nil and parts.listEmptyIcon:IsShown() == true,
		listEmptyText = parts.listEmpty and parts.listEmpty:GetText() or nil,
		headerPrimary = parts.headerPrimary,
		headerReset = parts.headerReset,
		-- The coin figure of the full view: the money row.
		coinsValue = parts.stats and parts.stats.money and parts.stats.money.value and parts.stats.money.value:GetText() or nil,
		coinsLabel = parts.stats and parts.stats.money and parts.stats.money.label and parts.stats.money.label:GetText() or nil,
		-- The most valuable item: shown in both modes; the pinned row is the compact list's first row (pinnedShown), with its item,
		-- its value and its selection.
		priciestShown = parts.priciestLine ~= nil and parts.priciestLine:IsShown() == true,
		pinnedShown = view.mode == MODE_COMPACT and parts.pinnedOn == true,
		pinnedKey = parts.priciestKey,
		pinnedValue = parts.priciestValue and parts.priciestValue:GetText() or nil,
		pinnedSelShown = parts.pinnedSel ~= nil and parts.pinnedSel:IsShown() == true,
		pinnedSel = parts.pinnedSel,
		pinnedSelTex = parts.pinnedSelTex,
		frame = frame,
		priciestLine = parts.priciestLine,
		priciestName = parts.priciestName,
		priciestValue = parts.priciestValue,
		priciestQty = parts.priciestQty,
		-- The Objetos figure of the full view: the looted unit count.
		itemsCountValue = parts.stats and parts.stats.items and parts.stats.items.value and parts.stats.items.value:GetText() or nil,
		-- The sizes the layout works with (pixels): the row height, the footer, the default and minimum heights.
		geometry = {
			rowHeight = ROW_H,
			listInset = LIST_INSET,
			footerH = FOOTER_H,
			footerInset = FOOTER_INSET,
			fullDefaultW = SIZES[MODE_FULL].w,
			fullDefaultH = SIZES[MODE_FULL].h,
			compactDefaultW = SIZES[MODE_COMPACT].w,
			compactDefaultH = SIZES[MODE_COMPACT].h,
			resizeMinW = RESIZE_MIN[view.mode].w,
			resizeMinH = RESIZE_MIN[view.mode].h,
			fullMinW = RESIZE_MIN[MODE_FULL].w,
			fullMinH = RESIZE_MIN[MODE_FULL].h,
			compactMinW = RESIZE_MIN[MODE_COMPACT].w,
			compactMinH = RESIZE_MIN[MODE_COMPACT].h,
			resizeMaxW = RESIZE_MAX_W,
			resizeMaxH = (frame and frame._agioResizeBounds and frame._agioResizeBounds[4]) or RESIZE_MAX_H,
		},
		headerPrimaryTip = parts.headerPrimary and parts.headerPrimary._tooltip or nil,
		headerHeight = Agio.Theme.TitleBar.Height(),
		draggable = frame ~= nil and frame:GetScript("OnDragStart") ~= nil,
		width = frame and frame:GetWidth() or nil,
		height = frame and frame:GetHeight() or nil,
		-- The frame carries the text opacity (widget opacity + 5 points); backgroundAlpha is the widget opacity itself.
		alpha = frame and frame:GetAlpha() or nil,
		backgroundAlpha = frame and frame._farmOpacity or nil,
	}
end

-- ---------------------------------------------------------------------------
-- Wiring
-- ---------------------------------------------------------------------------

-- A session with something looted (an item or money).
local function HasLoot(snap)
	return type(snap) == "table"
		and ((tonumber(snap.itemCount) or 0) > 0 or (tonumber(snap.money) or 0) > 0)
end

-- The window follows the session: every change of the snapshot refreshes it while it is shown. With farmAutoStart on, the
-- session counts from login but the widget stays hidden until its first loot; then it opens once. A manual open or a manual
-- close counts as that first show (a later loot does not reopen it).
Agio.Events.On(EVENTS.FARM_SESSION_CHANGED, function(snap)
	if type(snap) == "table" and snap.state == "idle" then
		autoShown = false
	end
	if FarmWidget.IsShown() then
		FarmWidget.Refresh(snap)
		return
	end
	if not autoShown and Agio.Config.Get("farmAutoStart") == true and type(snap) == "table"
		and snap.state ~= "idle" and HasLoot(snap) then
		Agio.Log("info", LOG, "farm.widget.first_loot", "Farm widget shown after the first loot of an auto-started session")
		FarmWidget.Show()
	end
end)

Agio.Events.On(EVENTS.CONFIG_CHANGED, function(key)
	if key == "farmWindowAlpha" then
		ApplyOpacity()
	end
end)

-- At login the widget comes back when the player left it open, except with farmAutoStart on: the session counts from login
-- but the widget waits for the first loot (or for the player to open it).
Agio.OnReady(function()
	local stored = Stored()
	if stored.open == true and Agio.Config.Get("farmAutoStart") ~= true then
		FarmWidget.Show()
	end
end)

return FarmWidget
