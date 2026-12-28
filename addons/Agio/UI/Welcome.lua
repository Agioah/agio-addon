local Agio = _G.Agio or {}
_G.Agio = Agio

-- First-run welcome (Agio.Welcome): the window of design/prototype/windows/welcome.js, fixed at 760 x 620, always nine steps
-- (intro, modules, look, price history, data retention, auction house, tooltip prices, done). It opens by itself once per
-- account (AgioDB.welcomeStatus, see Status) and from `/agio welcome`. The choices are a draft: the look is applied at once as
-- a preview (Agio.Config.Set on the three look keys, which the look picker reads); every other choice is saved when the last
-- step finishes (CommitDraft). The look step asks only the colour (uiVariation): the accent and the navigation are not asked
-- here. Omitir and the close button keep the colour chosen and save the status as skipped. Built on the theme engine: the window is Theme.Window.Create, the controls are the prototype
-- components (Theme.Button, Theme.Fields), Agio.Kit and the look picker (Theme.LookPicker); the texts are Theme.Text and
-- the icons are Theme.Icons entries.
-- Texts: UI/WelcomeStrings.lua (namespace `welcome`).
local Theme = Agio.Theme
local Text = Theme.Text

local Welcome = {}
Agio.Welcome = Welcome

local FRAME_NAME = "AgioWelcomeFrame"
local WIDTH, HEIGHT = 760, 620
-- The prototype's .ct: a 1 px border and 22 px of padding at the sides, 18 px at the top (under the 32 px title bar).
local CONTENT_X = 23
local TOP_PAD = 18
-- The footer row (.ft, min-height 58) at the bottom of the window.
local FOOTER_H = 58
-- The degree slider of the transparency at the skins' line (the style step; the step must not overflow).
local TRANSPARENCY_SLIDER_W = 170 -- a 120 px track and its value
local FULL_CONTENT_W = WIDTH - 2 * CONTENT_X
local SCROLL_BAR_W = 6
local WHEEL_STEP = 40
-- The width of the content on screen: a page taller than the window leaves room for its scroll bar (LayoutPage).
local contentW = FULL_CONTENT_W
local AUTO_DELAY = 2
local SAFE_MIN, SAFE_MAX, SAFE_STEP, SAFE_DEFAULT = 50, 300, 5, 120
-- The sample offer of the auction house step: a cloth offered at 13 gold, its usual price 10 gold (copper).
local OFFER_PRICE, OFFER_MARKET = 130000, 100000

-- The module cards, in the order the window lists them, by catalog key (Agio.Modules.Catalog). The texts are
-- "mod_<key>_name" and "mod_<key>_desc". The addon folder of a card and whether it needs Agio Sync come from the catalog,
-- so the core names no optional module. A development tool (its TOC declares X-Agio-DevTool, not X-Agio-Module) is never
-- in the catalog. Agio_History declares no TOC key: it is listed when its folder is installed (it ships in every release).
local MODULE_ORDER = { "ah", "mail", "tooltips", "prof", "farm", "accounting", "history", "deals" }
local HISTORY_KEY, HISTORY_ADDON = "history", "Agio_History"

-- The steps in order, always nine. The ids name the step's page.
local PAGE_IDS = { "intro", "modules", "style", "prices", "retention", "ah", "lists", "tooltips", "done" }

-- The text keys of the price presets. Each key is written out in full, so the language guard (tests/ui_language.lua) reads a
-- literal key and not a key built by concatenation.
local PRESET_TEXTS = {
	light = { name = "sp_light_name", desc = "sp_light_desc" },
	recommended = { name = "sp_recommended_name", desc = "sp_recommended_desc" },
	full = { name = "sp_full_name", desc = "sp_full_desc" },
}

-- The data retention choices of the Data page (Agio.DataRetention.CHOICES; "forever" is DataRetention.FOREVER), with the
-- configuration's title of each and the welcome's description.
local RETENTION = {
	{ value = "30D", title = "cfg_ret_30d", desc = "sr_30d" },
	{ value = "60D", title = "cfg_ret_60d", desc = "sr_60d" },
	{ value = "90D", title = "cfg_ret_90d", desc = "sr_90d" },
	{ value = "180D", title = "cfg_ret_180d", desc = "sr_180d" },
	{ value = "365D", title = "cfg_ret_365d", desc = "sr_365d" },
	{ value = "forever", title = "cfg_ret_forever", desc = "sr_forever" },
}

-- The tooltip rows: the tooltipShow* preference, its texts, and the sample line of the preview.
local TOOLTIP_ROWS = {
	{ key = "tooltipShowTypical", name = "tip_market_name", desc = "tip_market_desc" },
	{ key = "tooltipShowLowest", name = "tip_lowest_name", desc = "tip_lowest_desc" },
	{ key = "tooltipShowDemand", name = "tip_demand_name", desc = "tip_demand_desc" },
	{ key = "tooltipShowStock", name = "tip_stock_name", desc = "tip_stock_desc" },
	{ key = "tooltipShowMarketStock", name = "tip_market_stock_name", desc = "tip_market_stock_desc" },
	{ key = "tooltipShowVendorSell", name = "tip_vendor_name", desc = "tip_vendor_desc" },
	{ key = "tooltipShowDisenchant", name = "tip_disenchant_name", desc = "tip_disenchant_desc" },
}

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

local function T(key, ...)
	return Agio.Strings.T("welcome", key, ...)
end

local function CfgT(key, ...)
	return Agio.Strings.T("cfg", key, ...)
end

local function Log(level, event, message, data, durationMs)
	Agio.Log(level, "welcome", event, message, data, durationMs)
end

local function Now()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function ElapsedMs(since)
	return math.floor((Now() - since) * 1000 + 0.5)
end

-- Saved welcome state (D20): { state = "done"|"skipped", at = <unix time> }, nil while pending.
local function Status()
	local st = Agio.Config.Get("welcomeStatus")
	if type(st) == "table" and (st.state == "done" or st.state == "skipped") then
		return st
	end
	return nil
end

local function SaveStatus(stateName)
	local at = type(_G.time) == "function" and _G.time() or 0
	Agio.Config.Set("welcomeStatus", { state = stateName, at = at })
	Log("info", "welcome.status", "Welcome status saved", { state = stateName, at = at })
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function PlayerName()
	if type(_G.UnitName) == "function" then
		return _G.UnitName("player") or ""
	end
	return ""
end

local function ClampSafeMax(value)
	local n = tonumber(value) or SAFE_DEFAULT
	if n < SAFE_MIN then n = SAFE_MIN end
	if n > SAFE_MAX then n = SAFE_MAX end
	return SAFE_MIN + math.floor((n - SAFE_MIN) / SAFE_STEP + 0.5) * SAFE_STEP
end

--- Whether an offer is above the safe maximum of its usual price (the percentage the player chose, ClampSafeMax).
local function PriceIsHigh(offer, market, pct)
	return offer > market * pct / 100
end

--- Shows or hides a region (a texture or a font string) by a flag.
local function SetVisible(region, on)
	if on then
		region:Show()
	else
		region:Hide()
	end
end

--- Snaps a position or a size to the whole pixel: a card on a half pixel is drawn with a blurred two-pixel edge, where the
--- prototype's edge is one crisp pixel.
local function Snap(v)
	return math.floor(v + 0.5)
end

--- Positions a card at (x, y) of `parent`, on the whole pixel grid.
local function Slot(card, parent, x, y)
	card:ClearAllPoints()
	card:SetPoint("TOPLEFT", parent, "TOPLEFT", Snap(x), -Snap(y))
end

--- Sets the height of a card on the whole pixel grid.
local function CardHeight(card, h)
	card:SetHeight(Snap(h))
end

--- Places a text at (x, y) of `parent` with width `w` (the prototype's block positions are set, not measured).
local function At(fs, parent, x, y, w)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
	if w then
		fs:SetWidth(w)
	end
end

--- The number of lines a wrapped text takes at its width (one when the client cannot tell).
local function Lines(fs)
	local n = fs.GetNumLines and fs:GetNumLines() or 1
	if type(n) ~= "number" or n < 1 then
		return 1
	end
	return n
end

local function NewLabel(parent, role, size, key)
	local fs = Text.Create(parent, role, size)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(true)
	fs:SetText(key and T(key) or "")
	return fs
end

-- ---------------------------------------------------------------------------
-- Baseline, draft and look
-- ---------------------------------------------------------------------------

--- The module cards shown: the installed modules of the catalog (plus Agio_History, which has no TOC key), in MODULE_ORDER.
--- Each card is { key, addon, name, desc }.
local function ModuleCardsShown()
	local byKey = {}
	for _, entry in ipairs(Agio.Modules.Catalog()) do
		byKey[entry.key] = entry
	end
	local shown = {}
	for _, key in ipairs(MODULE_ORDER) do
		local entry = byKey[key]
		local addon = entry and entry.addon or nil
		if not addon and key == HISTORY_KEY and Agio.Modules.Installed(HISTORY_ADDON) then
			addon = HISTORY_ADDON
		end
		if addon then
			shown[#shown + 1] = {
				key = key,
				addon = addon,
				name = "mod_" .. key .. "_name",
				desc = "mod_" .. key .. "_desc",
			}
		end
	end
	return shown
end

-- What runs now: each module folder's enabled state, taken once the player is in the world (before any choice of this
-- window). A module choice that differs from it needs the final reload.
local baseline = nil

local function TakeBaseline()
	if baseline then
		return baseline
	end
	local modules = {}
	for _, def in ipairs(ModuleCardsShown()) do
		modules[def.addon] = Agio.Modules.Enabled(def.addon) == true
	end
	baseline = { modules = modules }
	Log("debug", "welcome.baseline", "Running module state taken", { modules = #ModuleCardsShown() })
	return baseline
end

---@class AgioWelcomeDraft
---@field modules table<string, boolean> addon name -> switched on in the draft
---@field prices string the price history preset: light, recommended or full
---@field retention string the data retention choice (a dataRetention value)
---@field buy string ask or instant
---@field pct number the safe maximum, in percent of the market price
---@field tips table<string, boolean> tooltip preference key -> shown in the draft
---@field lists table<string, boolean> preset key -> selected in the draft
---@field transparency { on: boolean, pct: number } the window transparency chosen in the draft
---@field savedTransparency { on: boolean, pct: number } the transparency saved when the window opened (a skip restores it)

-- The choices of the open window. Created by Open from the saved preferences; written by CommitDraft at the last step.
-- Nil while the window is closed: every reader runs only while it is open.
---@type AgioWelcomeDraft|nil
local draft = nil

--- The open draft. Only the window's own readers call it, and they run while it is open.
---@return AgioWelcomeDraft
local function Current()
	assert(draft, "welcome: no draft while the window is closed")
	return draft
end
-- The modules a first run starts unchecked (the prototype's defaults: mod_farm is false). A welcome that was never finished
-- or skipped is a first run; a later opening (/agio welcome) starts from what runs now.
local FIRST_RUN_OFF = { farm = true }

--- The draft of the saved preferences: the modules, the price history preset, the retention, the auction house purchase
--- mode and safe maximum, and the tooltip lines.
local function FreshDraft()
	local firstRun = Status() == nil
	local modules = {}
	for _, def in ipairs(ModuleCardsShown()) do
		modules[def.addon] = Agio.Modules.Enabled(def.addon) == true
		if firstRun and FIRST_RUN_OFF[def.key] then
			modules[def.addon] = false
		end
	end
	local prices = "light"
	local savedPrices = Agio.Config.Get("priceDownload")
	for _, name in ipairs(Agio.PriceDownload.PRESET_ORDER) do
		if Agio.PriceDownload.IsPreset(savedPrices, name) then
			prices = name
			break
		end
	end
	local tips = {}
	for _, row in ipairs(TOOLTIP_ROWS) do
		tips[row.key] = Agio.Config.Get(row.key) ~= false
	end
	local lists = {}
	if Agio.PrebuiltLists then
		if firstRun then
			lists = Agio.PrebuiltLists.DefaultSelection()
		else
			lists = Agio.PrebuiltLists.CreatedSelection(Agio.db)
		end
	end
	local transparencyOn = Agio.Config.Get("uiTransparency") == true
	local transparencyPct = Agio.Config.Get("uiTransparencyPct") or 15
	return {
		modules = modules,
		prices = prices,
		retention = Agio.Config.Get("dataRetention"),
		buy = Agio.Config.Get("ahGoblinMode") == true and "instant" or "ask",
		pct = ClampSafeMax(Agio.Config.Get("safeBuyMaxPctMarket")),
		tips = tips,
		lists = lists,
		transparency = { on = transparencyOn, pct = transparencyPct },
		savedTransparency = { on = transparencyOn, pct = transparencyPct },
	}
end

--- True when a module choice of the draft differs from what runs now: the last step then reloads the interface.
local function ModulesChanged()
	if not draft then
		return false
	end
	local base = TakeBaseline()
	for addon, on in pairs(Current().modules) do
		if on ~= (base.modules[addon] == true) then
			return true
		end
	end
	return false
end

--- Saves the draft through the configuration's own keys. A module switch takes effect at the reload of the last step.
local function CommitDraft()
	for addon, on in pairs(Current().modules) do
		if on ~= (Agio.Modules.Enabled(addon) == true) then
			Agio.Modules.SetEnabled(addon, on)
		end
	end
	Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset(Current().prices))
	Agio.Config.Set("dataRetention", Current().retention)
	-- Ask mode and Goblin mode are one choice: setting one on turns the other off.
	if Current().buy == "instant" then
		Agio.Config.Set("ahGoblinMode", true)
	else
		Agio.Config.Set("ahAskMode", true)
	end
	Agio.Config.Set("safeBuyMaxPctMarket", Current().pct)
	Agio.Config.Set("uiTransparency", Current().transparency.on)
	Agio.Config.Set("uiTransparencyPct", Current().transparency.pct)
	for _, row in ipairs(TOOLTIP_ROWS) do
		Agio.Config.Set(row.key, Current().tips[row.key] == true)
	end
	if Agio.PrebuiltLists and type(Agio.PrebuiltLists.ApplySelection) == "function" then
		Agio.PrebuiltLists.ApplySelection(Agio.db, Current().lists)
	end
	Log("info", "welcome.commit", "Welcome choices saved", { prices = Current().prices, retention = Current().retention, buy = Current().buy })
end

-- ---------------------------------------------------------------------------
-- Window state
-- ---------------------------------------------------------------------------

local state = {
	frame = nil,
	pages = {},        -- id -> { frame, layout, refresh }
	step = 1,          -- index into PAGE_IDS
	openedAt = 0,
	finished = false,  -- set by the final step (its reload or close is not a skip)
}

-- Session flags of the automatic open: decided once per session, and a wait for the end of combat.
local session = { decided = false, waitingRegen = false }

-- ---------------------------------------------------------------------------
-- Geometry. The prototype's numbers (welcome.js, app.css), in px. The content starts 50 px down (the 32 px title bar, then
-- 18 px) and 23 px in; the blocks of the content are 14 px apart; a note is 26 px below the block above it (12 px margin
-- and the 14 px gap). A card has a 1 px border, 12 px of padding at the top and bottom and 14 px at the sides; its icon is
-- 20 px and its title and description are 18.2 px and 16.8 px lines (1.4 of the 13 px and 12 px text).
-- ---------------------------------------------------------------------------
local TITLE_TOP = 37.4          -- the title: the kicker (15.4 px), 14 px gap and 6 px margin, the text box 2 px lower
local BLOCK_TOP = 82.2          -- the first block under the title (title bottom 64.2 + 14 gap + 4 margin)
local SUB_TOP = 84.7            -- the subtitle, in the same place (its text box sits 2.5 px lower than its line)
local BLOCK_TOP_SUB = 125.8     -- the first block under a subtitle (subtitle bottom 101.8 + 24)
-- The two columns of a split step (prototype .wsplit: 1fr and .9fr, a --gap apart).
---@return number
local function SplitGap()
	return Agio.Theme.Num("gap")
end
---@return number
local function LeftWidth()
	return (contentW - SplitGap()) / 1.9
end
---@return number
local function RightWidth()
	return contentW - SplitGap() - LeftWidth()
end
-- The distances above are the ones of a 14 px gap; each skin has its own (prototype --gap).
local BASE_GAP = 14
--- How much the active skin's gap differs from it.
---@return number
local function GapShift()
	return Agio.Theme.Num("gap") - BASE_GAP
end
local BOTTOM_PAD = 14           -- .ct padding-bottom
local NOTE_GAP = 26             -- .wnote: the 14 px gap and its 12 px margin
local NOTE_TEXT_GAP = NOTE_GAP + 2 -- the note's text box sits 2 px lower than its line
local NOTE_LINE_H = 15.4        -- one line of an 11 px note (1.4), when the client cannot measure it
local COL_GAP = 10              -- .wgrid gap
local ICON = 20
local ICON_TOP = 13             -- 1 px border + 12 px padding
local ICON_LINE_H = 24.2        -- the icon's line box
local CARD_X = 15               -- 1 px border + 14 px padding
local CARD_TOP = 13             -- 1 px border + 12 px padding
local CARD_BOTTOM = 13
local TITLE_H = 18.2            -- the 13 px title line
local TITLE_LEAD = 4            -- the title's text box sits this far below its line top (the 13 px text in its 18.2 px line)
local TEXT_GAP = 6              -- between the title and the description of a card
local DESC_LINE_H = 16.8        -- one line of the 12 px description
local DESC_LEAD = 1             -- the description's text box sits this far below its line top
local TITLE_PAD_R = 28          -- .wn padding-right: the room of the check or the badge
local BADGE_INSET = 11          -- .wbadge: 10 px from the padding box
local BADGE_CHECK_INSET = 37     -- .wbadge beside a check box: 36 px from the padding box
local CHECK_INSET = 13          -- .ck: 12 px from the padding box
local CHECK_SIZE = 16
local BADGE_H = 17.4            -- the 11 px badge line with its 1 px padding
local BADGE_PAD_X = 14          -- 7 px on each side of the badge's text
local PREVIEW_H = 68            -- .wprev of the auction house step (its padding and the two lines)
local PREVIEW_ROW_Y = 36.4      -- the offer row, below the preview's label (13 + 15.4 + 8)
local FLOW_GAP = 10             -- .wrow gap
local STEP_H = 80               -- .wstp of the auction house step
local SAFE_BOX_W, SAFE_BOX_H = 72, 30
local STEP_BUTTON = 28
local KICKER_TOP = 2            -- the kicker's text box sits 2 px lower than its line top
local KICKER_BLEED = 4          -- how far the clip of the content reaches above the page: the kicker's text box is taller than its line

--- Places a text at (x, y) of `parent` with width `w` (the prototype's block positions are set, not measured).
local function At(fs, parent, x, y, w)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
	if w then
		fs:SetWidth(w)
	end
end

--- The number of lines a wrapped text takes at its width (one when the client cannot tell).
local function Lines(fs)
	local n = fs.GetNumLines and fs:GetNumLines() or 1
	if type(n) ~= "number" or n < 1 then
		return 1
	end
	return n
end

--- The height of a wrapped note, or its line count when the client cannot measure it.
local function NoteHeight(fs)
	local h = fs.GetStringHeight and fs:GetStringHeight() or 0
	if type(h) == "number" and h > 0 then
		return h
	end
	return Lines(fs) * NOTE_LINE_H
end

--- True when Agio Sync is present (Agio.Sync.IsPresent is the one check).
local function SyncPresent()
	return Agio.Sync ~= nil and Agio.Sync.IsPresent() == true
end

-- ---------------------------------------------------------------------------
-- Cards
-- ---------------------------------------------------------------------------

-- The frames of this window: a card (a plain frame or a button) with its labels, its icon and its marks.
---@class AgioWelcomeDot: Button
---@field fill Texture the rounded fill of a step dot (a circle, or the pill of the current step)

---@class AgioWelcomeCard: Button
---@field def table|nil the module or choice the card stands for
---@field title FontString
---@field body FontString
---@field money FontString|nil the memory estimate line of a price card
---@field badge Frame|nil the small badge at the top right (Recommended, the price verdict)
---@field icon Texture|nil
---@field check Frame|nil the check box of a selectable module or tooltip card

--- A card of the window: a plain frame (`onClick` nil) or a button. The prototype's .wcard: the panel fill with the panel
--- edge (1 px, the same on every side), the accent edge when selected.
local function NewCard(parent, onClick)
	local card = CreateFrame(onClick and "Button" or "Frame", nil, parent, "BackdropTemplate")
	---@cast card AgioWelcomeCard
	Theme.Paint(card, "panel")
	card.title = NewLabel(card, "header", 12)
	card.body = NewLabel(card, "small", "muted")
	if onClick then
		card:SetScript("OnClick", onClick)
	end
	return card
end

--- Draws the accent edge of a selected card (the prototype's border), or the plain edge of an unselected one.
local function SetCardSelected(card, selected)
	Theme.Paint(card, "panel", { selected = selected })
end

--- A card's icon, drawn by the skin from the Icons.lua entry `name` in the accent colour (the prototype's .wic), at the
--- card's top left. The accent is read again on every theme change, so it follows the variation and the accent.
local function NewIcon(card, name)
	card.icon = card:CreateTexture(nil, "ARTWORK")
	card.icon:SetSize(ICON, ICON)
	card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_X, -ICON_TOP)
	Theme.Icons.Bind(card.icon, name, "acc")
	return card.icon
end

--- The check box of a selectable card, at its top right: a plain box when off, an accent box with a check when on (the
--- prototype's .ck).
local function NewCheck(card)
	---@class AgioWelcomeCheck: Frame
	---@field mark Texture
	local box = CreateFrame("Frame", nil, card)
	box:SetSize(CHECK_SIZE, CHECK_SIZE)
	box:SetPoint("TOPRIGHT", card, "TOPRIGHT", -CHECK_INSET, -CHECK_INSET)
	box.mark = box:CreateTexture(nil, "OVERLAY")
	box.mark:SetSize(12, 12)
	box.mark:SetPoint("CENTER", box, "CENTER", 0, 0)
	Theme.Icons.Bind(box.mark, "check", "on")
	card.check = box
	return box
end

--- Draws the check box of a card for its state.
local function SetCheck(card, on)
	Theme.Paint(card.check, "check", { active = on })
	card.check.mark:SetShown(on)
end

--- A small badge (the prototype's .badge.acc): a pill with its text, sized to the text by SizeBadge. `role` is the paint
--- role (badge.acc, badge.good, badge.bad).
---@class AgioWelcomeBadge: Frame
---@field text FontString
local function NewBadge(parent, key, role)
	local badge = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	---@cast badge AgioWelcomeBadge
	Theme.Paint(badge, role or "badge.acc", {})
	badge.text = Text.Create(badge, "accent", 10)
	badge.text:SetPoint("CENTER", badge, "CENTER", 0, 0)
	if key then
		badge.text:SetText(T(key))
	end
	badge:SetHeight(BADGE_H)
	return badge
end

--- Sizes a badge to its text.
local function SizeBadge(badge)
	badge:SetWidth(badge.text:GetStringWidth() + BADGE_PAD_X)
end

--- Lays out a card from the prototype's padding: the title (under the icon when the card has one), the description below it,
--- the memory line when `s.money` is on the card, the badge at the top right. `s` overrides the text x, the title's top, the
--- gap under the title and the bottom padding (the tooltip cards are tighter). Sets and returns the card's height.
---@param card AgioWelcomeCard
---@param w number
---@param s table|nil { x, top, gap, bottom }
---@return number height
local function PlaceCard(card, w, s)
	s = s or {}
	local x = s.x or CARD_X
	local top = s.top or (card.icon and ICON_LINE_H + ICON_TOP + TEXT_GAP or CARD_TOP)
	At(card.title, card, x, top + TITLE_LEAD, w - 2 * x - TITLE_PAD_R)
	-- A title that wraps takes one title line per line of its text: the description goes below all of them.
	local titleH = TITLE_H * math.max(1, Lines(card.title))
	local descTop = top + titleH + (s.gap or TEXT_GAP)
	At(card.body, card, x, descTop + DESC_LEAD, w - 2 * x)
	local bottom = descTop + Lines(card.body) * DESC_LINE_H
	if card.money then
		-- The memory line: the description's margin (2 px) and the card's gap (6 px) above it.
		At(card.money, card, x, bottom + 8, w - 2 * x)
		bottom = bottom + 8 + TITLE_H
	end
	if card.badge then
		-- A card with a check box moves its badge left of the box (.ck ~ .wbadge: 36 px from the padding box).
		local right = card.check and BADGE_CHECK_INSET or BADGE_INSET
		card.badge:ClearAllPoints()
		card.badge:SetPoint("TOPRIGHT", card, "TOPRIGHT", -right, -BADGE_INSET)
	end
	local h = bottom + (s.bottom or CARD_BOTTOM)
	card:SetSize(Snap(w), Snap(h))
	return h
end

-- ---------------------------------------------------------------------------
-- Choices
-- ---------------------------------------------------------------------------

-- Refreshes the open window: the steps, the page, the footer.
local Refresh

--- Applies a look choice at once (the preview): the configuration key is written and the window repaints.
local function ChooseLook(key, value)
	Agio.Config.Set(key, value)
	Log("info", "welcome.choice", "Welcome look applied", { key = key, value = value })
	Refresh()
end

--- Records a choice of the draft and repaints the window.
local function ChooseDraft(what, value)
	Log("info", "welcome.choice", "Welcome choice set", { choice = what, value = tostring(value) })
	Refresh()
end

-- The window transparency of the style step: the switch and the degree. Each choice is written at once (the open windows
-- repaint through CONFIG_CHANGED, no refresh of the window), and the draft keeps it. A skip puts the saved values back
-- (RestoreTransparency); finishing keeps them (CommitDraft). Set by BuildTransparency: the controls' syncer.
local syncTransparency = nil

--- Applies one transparency choice: key is uiTransparency (value: boolean) or uiTransparencyPct (value: 5 to 30).
---@param key string
---@param value boolean|number
local function ChooseTransparency(key, value)
	Agio.Config.Set(key, value)
	if draft then
		if key == "uiTransparency" then
			draft.transparency.on = value == true
		else
			---@cast value number
			draft.transparency.pct = value
		end
	end
	Log("info", "welcome.choice", "Welcome transparency set", { key = key, value = tostring(value) })
	if syncTransparency then
		syncTransparency()
	end
end

--- Puts back the transparency saved when the window opened (a skip). Finishing never calls it.
local function RestoreTransparency()
	local saved = draft and draft.savedTransparency
	if not saved then
		return
	end
	Agio.Config.Set("uiTransparency", saved.on)
	Agio.Config.Set("uiTransparencyPct", saved.pct)
	if draft then
		draft.transparency = { on = saved.on, pct = saved.pct }
	end
	Log("info", "welcome.restore", "Welcome transparency restored", { on = saved.on, pct = saved.pct })
end

-- ---------------------------------------------------------------------------
-- Header
-- ---------------------------------------------------------------------------

--- The head of a step: the kicker, the title and, on the two steps the prototype gives one, the subtitle. The keys are
--- literal (see the language guard). `place()` lays them out and returns the y where the step's block starts.
local function Header(page, kickerKey, titleKey, subKey)
	-- The kicker is the prototype's .wk: spaced capitals in the accent colour (the caps font of the skin).
	local kicker = Text.Create(page, "caps", "acc")
	kicker:SetJustifyH("LEFT")
	kicker:SetText(kickerKey and T(kickerKey) or "")
	-- The title is the prototype's .wt: the body font in bold in every variation (the heading font is for the title bar
	-- and the .hd headings only), with no letter spacing. The "button" font role is that bold body face.
	local title = NewLabel(page, "button", 23, titleKey)
	local sub = subKey and NewLabel(page, "dim", 13, subKey) or nil
	return {
		kicker = kicker,
		place = function()
			At(kicker, page, 0, KICKER_TOP, contentW)
			local shift = GapShift()
			At(title, page, 0, TITLE_TOP + shift, contentW)
			if sub then
				At(sub, page, 0, SUB_TOP + 2 * shift, contentW)
				return BLOCK_TOP_SUB + 3 * shift
			end
			return BLOCK_TOP + 2 * shift
		end,
	}
end

-- ---------------------------------------------------------------------------
-- Pages. Each builder returns { layout = fn, refresh = fn }: `layout` places the page and sets its texts (it runs before
-- `refresh` on every change), `refresh` reads the draft and the look and sets the selection of the controls.
-- ---------------------------------------------------------------------------

local function BuildIntro(page)
	local header = Header(page, "s1_kicker", "s1_title", "s1_sub")
	header.kicker:SetText(T("s1_kicker", PlayerName():upper()))
	local points = {
		{ "welcome_prices", "s1_card1_title", "s1_card1_text" },
		{ "module_ah", "s1_card2_title", "s1_card2_text" },
		{ "module_mail", "s1_card3_title", "s1_card3_text" },
	}
	local cards = {}
	for i, point in ipairs(points) do
		local card = NewCard(page)
		card.title:SetText(T(point[2]))
		card.body:SetText(T(point[3]))
		NewIcon(card, point[1])
		cards[i] = card
	end
	local note = NewLabel(page, "muted", 11, "s1_note")

	return {
		layout = function()
			local y = header.place()
			local w = (contentW - 2 * COL_GAP) / 3
			local h = 0
			for _, card in ipairs(cards) do
				h = math.max(h, PlaceCard(card, w))
			end
			for i, card in ipairs(cards) do
				Slot(card, page, (i - 1) * (w + COL_GAP), y)
				CardHeight(card, h)
			end
			At(note, page, 0, y + h + NOTE_TEXT_GAP + GapShift(), contentW)
		end,
		refresh = function() end,
	}
end

local function BuildModules(page)
	local header = Header(page, "s2_kicker", "s2_title")
	local note = NewLabel(page, "muted", 11, "s2_note")
	local cards = {}
	for _, def in ipairs(ModuleCardsShown()) do
		local card = NewCard(page, function()
			Current().modules[def.addon] = not Current().modules[def.addon]
			ChooseDraft("module:" .. def.key, Current().modules[def.addon])
		end)
		card.def = def
		card.title:SetText(T(def.name))
		NewIcon(card, "module_" .. def.key)
		NewCheck(card)
		cards[#cards + 1] = card
	end

	return {
		layout = function()
			local y = header.place()
			local colW = (contentW - COL_GAP) / 2
			local heights = {}
			for i, card in ipairs(cards) do
				local def = card.def
				card.body:SetText(T(def.desc))
				local row = math.floor((i - 1) / 2)
				heights[row] = math.max(heights[row] or 0, PlaceCard(card, colW))
			end
			local rowTop, acc = {}, y
			local rows = math.ceil(#cards / 2)
			for r = 0, rows - 1 do
				rowTop[r] = acc
				acc = acc + (heights[r] or 0) + COL_GAP
			end
			for i, card in ipairs(cards) do
				local row, col = math.floor((i - 1) / 2), (i - 1) % 2
				Slot(card, page, col * (colW + COL_GAP), rowTop[row])
				CardHeight(card, heights[row])
			end
			-- The note comes after the grid: its last row ends at acc - COL_GAP.
			local noteY = acc - COL_GAP + NOTE_TEXT_GAP + GapShift()
			At(note, page, 0, noteY, contentW)
			return noteY + note:GetStringHeight() + BOTTOM_PAD
		end,
		refresh = function()
			for _, card in ipairs(cards) do
				local def = card.def
				local on = Current().modules[def.addon] == true
				SetCardSelected(card, on)
				SetCheck(card, on)
			end
		end,
	}
end

--- The transparency at the right of the skins (the prototype's .lk-trl): its label, the degree (5 to 30 %) and the switch, on
--- one line. The degree is dimmed while the switch is off. Returns the frame and its refresh (the picker calls it).
---@param parent Frame
---@return Frame, fun()
local function BuildTransparency(parent)
	local holder = CreateFrame("Frame", nil, parent)
	local label = Text.Create(holder, "body", "dim")
	label:SetText(T("s3_transp"))
	local slider = Agio.UI.CreateSlider(holder, {
		min = 5,
		max = 30,
		step = 5,
		value = Agio.Config.Get("uiTransparencyPct") or 15,
		width = TRANSPARENCY_SLIDER_W,
		formatValue = function(v) return tostring(v) .. "%" end,
		onChange = function(v) ChooseTransparency("uiTransparencyPct", v) end,
	})
	-- The slider is built on our own holder, so it always exists; the assert narrows the type and fails as before if not.
	assert(slider, "welcome: the transparency slider was not built")
	local switch = Agio.Kit.CreateSwitch(holder, {
		checked = Agio.Config.Get("uiTransparency") == true,
		onChange = function(v) ChooseTransparency("uiTransparency", v == true) end,
	})
	-- The label, the degree and the switch from the left: the label takes its measured width, then a 10 px gap each.
	local function Place()
		label:ClearAllPoints()
		label:SetPoint("LEFT", holder, "LEFT", 0, 0)
		switch:ClearAllPoints()
		switch:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
		slider:ClearAllPoints()
		slider:SetPoint("RIGHT", switch, "LEFT", -10, 0)
		local labelW = label:GetStringWidth() or 0
		holder:SetWidth(math.ceil(labelW + 10 + TRANSPARENCY_SLIDER_W + 10 + switch:GetWidth()))
	end
	syncTransparency = function()
		local on = Agio.Config.Get("uiTransparency") == true
		switch:SetChecked(on)
		slider:SetValue(Agio.Config.Get("uiTransparencyPct") or 15, true)
		slider:SetEnabled(on)
		Place()
	end
	syncTransparency()
	-- The picker refreshes its end row on every change of the fonts and the look (syncTransparency, Place).
	return holder, syncTransparency
end

-- The look step: the colour (the skin and its dots) on the look picker shared with the configuration. A choice applies at once
-- (the preview of the window); a skip keeps the colour.
local function BuildStyle(page)
	local header = Header(page, "s3_kicker", "s3_title")
	local picker = Theme.LookPicker.Create(page, {
		width = FULL_CONTENT_W,
		onSelect = function(key, value)
			ChooseLook(key, value)
		end,
		endRow = BuildTransparency,
	})

	return {
		layout = function()
			-- The prototype's .wsty sits 6 px under the title block (its margin-top).
			local y = header.place() + 8
			picker:ClearAllPoints()
			picker:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -y)
			picker:SetWidth(contentW)
			picker:Refresh()
			return y + picker:GetHeight() + BOTTOM_PAD
		end,
		refresh = function()
			picker:Refresh()
		end,
	}
end

--- The price history step: the three presets with their memory estimate. The draft's preset is marked; the Recommended card
--- carries its badge.
local function BuildPrices(page)
	local header = Header(page, "sp_kicker", "sp_title")
	local cards = {}
	for _, name in ipairs(Agio.PriceDownload.PRESET_ORDER) do
		local texts = PRESET_TEXTS[name]
		local card = NewCard(page, function()
			Current().prices = name
			ChooseDraft("prices", name)
		end)
		card.money = Text.Create(card, "header", 12)
		if name == "recommended" then
			card.badge = NewBadge(card, "sp_badge")
		end
		card.title:SetText(T(texts.name))
		card.body:SetText(T(texts.desc))
		-- The memory estimate follows a change of language and of the preset's size, so it is composed.
		Text.SetComposed(card.money, function()
			local mb = Agio.PriceDownload.EstimateMB(Agio.PriceDownload.Preset(name))
			return T("sp_mb", math.floor(mb + 0.5))
		end)
		cards[name] = card
	end
	local noSync = NewLabel(page, "dim", 11, "sp_no_sync")
	local later = NewLabel(page, "dim", 11, "sp_later")

	return {
		layout = function()
			local y = header.place()
			local colW = (contentW - 2 * COL_GAP) / 3
			local h = 0
			for _, name in ipairs(Agio.PriceDownload.PRESET_ORDER) do
				local card = cards[name]
				if card.badge then
					SizeBadge(card.badge)
				end
				h = math.max(h, PlaceCard(card, colW))
			end
			for i, name in ipairs(Agio.PriceDownload.PRESET_ORDER) do
				Slot(cards[name], page, (i - 1) * (colW + COL_GAP), y)
				CardHeight(cards[name], h)
			end
			local noteY = y + h + NOTE_TEXT_GAP + GapShift()
			if SyncPresent() then
				SetVisible(noSync, false)
			else
				SetVisible(noSync, true)
				At(noSync, page, 0, noteY, contentW)
				noteY = noteY + NoteHeight(noSync) + NOTE_GAP + GapShift()
			end
			At(later, page, 0, noteY, contentW)
			return noteY + NoteHeight(later) + BOTTOM_PAD
		end,
		refresh = function()
			for _, name in ipairs(Agio.PriceDownload.PRESET_ORDER) do
				SetCardSelected(cards[name], Current().prices == name)
			end
		end,
	}
end

--- The data retention step: the six choices of the Data page, three to a row. The draft's choice is marked.
local function BuildRetention(page)
	local header = Header(page, "sr_kicker", "sr_title")
	local cards = {}
	for i, choice in ipairs(RETENTION) do
		local card = NewCard(page, function()
			Current().retention = choice.value
			ChooseDraft("retention", choice.value)
		end)
		card.title:SetText(CfgT(choice.title))
		card.body:SetText(T(choice.desc))
		cards[i] = card
	end

	return {
		layout = function()
			local y = header.place()
			local colW = (contentW - 2 * COL_GAP) / 3
			for row = 0, 1 do
				local h = 0
				for col = 0, 2 do
					h = math.max(h, PlaceCard(cards[row * 3 + col + 1], colW))
				end
				for col = 0, 2 do
					local card = cards[row * 3 + col + 1]
					Slot(card, page, col * (colW + COL_GAP), y)
					CardHeight(card, h)
				end
				y = y + h + COL_GAP
			end
		end,
		refresh = function()
			for i, choice in ipairs(RETENTION) do
				SetCardSelected(cards[i], Current().retention == choice.value)
			end
		end,
	}
end

--- The auction house step: the two purchase modes, the sample offer with its badge, and the safe maximum stepper.
local function BuildAuctionHouse(page)
	local header = Header(page, "s4_kicker", "s4_title")
	local askCard = NewCard(page, function()
		Current().buy = "ask"
		ChooseDraft("buy", "ask")
	end)
	askCard.badge = NewBadge(askCard, "s4_badge")
	askCard.title:SetText(T("s4_ask_title"))
	askCard.body:SetText(T("s4_ask_desc"))
	local instantCard = NewCard(page, function()
		Current().buy = "instant"
		ChooseDraft("buy", "instant")
	end)
	instantCard.title:SetText(T("s4_instant_title"))
	-- The warning half of the text is in the skin's red: an instant purchase cannot be undone.
	local red = Theme.Token("bad") or { 1, 0.3, 0.3 }
	local function Hex(v) return math.floor((v or 1) * 255 + 0.5) end
	-- The description and the coloured undo warning are one text: composed, so it follows a change of language.
	Text.SetComposed(instantCard.body, function()
		return T("s4_instant_desc") .. " " .. string.format("|cff%02x%02x%02x%s|r", Hex(red[1]), Hex(red[2]), Hex(red[3]), T("s4_instant_undo"))
	end)

	-- The offer preview (.wprev): its label, then one row: the item, the offer, the usual price and the verdict.
	local preview = CreateFrame("Frame", nil, page, "BackdropTemplate")
	Theme.Paint(preview, "popup", { kind = "inset" })
	local previewLabel = Text.Create(preview, "section", 10)
	previewLabel:SetJustifyH("LEFT")
	Text.SetComposed(previewLabel, function()
		return Text.Upper(T("s4_preview_title"))
	end)
	local item = Text.Create(preview, "header", 12)
	item:SetText(T("s4_preview_item"))
	local offerLabel = Text.Create(preview, "muted", 12)
	offerLabel:SetText(T("s4_preview_offer"))
	local offerValue = Text.Create(preview, "text", 12)
	local marketLabel = Text.Create(preview, "muted", 12)
	marketLabel:SetText(T("s4_preview_market"))
	local marketValue = Text.Create(preview, "text", 12)
	local verdict = NewBadge(preview, nil, "badge.good")

	-- The safe maximum stepper (.wstp): the text on the left, the value with its two buttons and the % on the right.
	local stepBox = CreateFrame("Frame", nil, page, "BackdropTemplate")
	Theme.Paint(stepBox, "panel")
	local stepTitle = Text.Create(stepBox, "header", 12)
	stepTitle:SetJustifyH("LEFT")
	stepTitle:SetText(T("s4_warn_title"))
	local stepDesc = NewLabel(stepBox, "muted", 11, "s4_warn_desc")
	local function SetPct(v)
		Current().pct = ClampSafeMax(v)
		ChooseDraft("pct", Current().pct)
	end
	local minus = Theme.Button.Create(stepBox, { text = "-", width = STEP_BUTTON, height = STEP_BUTTON, onClick = function() SetPct(Current().pct - SAFE_STEP) end })
	local valueBox = CreateFrame("Frame", nil, stepBox, "BackdropTemplate")
	Theme.Paint(valueBox, "popup", { kind = "inset" })
	local value = Text.Create(valueBox, "text", 12)
	value:SetPoint("CENTER", valueBox, "CENTER", 0, 0)
	local plus = Theme.Button.Create(stepBox, { text = "+", width = STEP_BUTTON, height = STEP_BUTTON, onClick = function() SetPct(Current().pct + SAFE_STEP) end })
	local percent = Text.Create(stepBox, "muted", 12)
	percent:SetText("%")

	return {
		layout = function()
			local y = header.place()
			local w = (contentW - COL_GAP) / 2
			SizeBadge(askCard.badge)
			local h = math.max(PlaceCard(askCard, w), PlaceCard(instantCard, w))
			CardHeight(askCard, h)
			CardHeight(instantCard, h)
			Slot(askCard, page, 0, y)
			Slot(instantCard, page, w + COL_GAP, y)

			local previewY = y + h + NOTE_GAP + GapShift()
			preview:ClearAllPoints()
			preview:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -previewY)
			preview:SetSize(contentW, PREVIEW_H)
			At(previewLabel, preview, CARD_X, CARD_TOP, contentW - 2 * CARD_X)
			local high = PriceIsHigh(OFFER_PRICE, OFFER_MARKET, Current().pct)
			offerValue:SetText(Agio.Money.Format(OFFER_PRICE))
			marketValue:SetText(Agio.Money.Format(OFFER_MARKET))
			verdict.text:SetText(T(high and "s4_preview_high" or "s4_preview_good"))
			Theme.Paint(verdict, high and "badge.bad" or "badge.good", {})
			SizeBadge(verdict)
			local x = CARD_X
			for _, fs in ipairs({ item, offerLabel, offerValue, marketLabel, marketValue }) do
				fs:ClearAllPoints()
				fs:SetPoint("TOPLEFT", preview, "TOPLEFT", x, -PREVIEW_ROW_Y)
				x = x + fs:GetStringWidth() + FLOW_GAP
			end
			verdict:ClearAllPoints()
			verdict:SetPoint("TOPLEFT", preview, "TOPLEFT", x, -(PREVIEW_ROW_Y - 0.5))

			local stepY = previewY + PREVIEW_H + NOTE_GAP + GapShift()
			stepBox:ClearAllPoints()
			stepBox:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -stepY)
			stepBox:SetSize(contentW, STEP_H)
			percent:ClearAllPoints()
			percent:SetPoint("RIGHT", stepBox, "RIGHT", -CARD_X, 0)
			plus:ClearAllPoints()
			plus:SetPoint("RIGHT", percent, "LEFT", -8, 0)
			valueBox:ClearAllPoints()
			valueBox:SetPoint("RIGHT", plus, "LEFT", -4, 0)
			valueBox:SetSize(SAFE_BOX_W, SAFE_BOX_H)
			minus:ClearAllPoints()
			minus:SetPoint("RIGHT", valueBox, "LEFT", -4, 0)
			local controlsW = percent:GetStringWidth() + 8 + STEP_BUTTON + 4 + SAFE_BOX_W + 4 + STEP_BUTTON
			local textW = contentW - 2 * CARD_X - 16 - controlsW
			At(stepTitle, stepBox, CARD_X, CARD_TOP, textW)
			At(stepDesc, stepBox, CARD_X, CARD_TOP + TITLE_H + 2, textW)
		end,
		refresh = function()
			SetCardSelected(askCard, Current().buy == "ask")
			SetCardSelected(instantCard, Current().buy == "instant")
			value:SetText(tostring(Current().pct))
		end,
	}
end

--- The tooltip step: the six tooltip lines on the left, the tooltip of the sample item on the right, with the lines checked.
local function BuildTooltips(page)
	local header = Header(page, "s5_kicker", "s5_title")
	local rows = {}
	for _, row in ipairs(TOOLTIP_ROWS) do
		local card = NewCard(page, function()
			Current().tips[row.key] = not Current().tips[row.key]
			ChooseDraft("tooltip:" .. row.key, Current().tips[row.key])
		end)
		card.title:SetText(T(row.name))
		card.body:SetText(T(row.desc))
		NewCheck(card)
		rows[#rows + 1] = { row = row, card = card }
	end

	-- The preview (.wprev): its label, then a tooltip box that reads like the tooltip of the sample item: its name, its
	-- type, a separator, then one line per checked row (the row's name and the sample value the tooltip shows), or the
	-- empty text when no row is checked.
	local preview = CreateFrame("Frame", nil, page, "BackdropTemplate")
	Theme.Paint(preview, "popup", { kind = "inset" })
	local previewLabel = Text.Create(preview, "section", 10)
	previewLabel:SetJustifyH("LEFT")
	Text.SetComposed(previewLabel, function()
		return Text.Upper(T("s5_preview_title"))
	end)
	local tip = CreateFrame("Frame", nil, preview, "BackdropTemplate")
	Theme.Paint(tip, "popup", { kind = "box" })
	local boxName = Text.Create(tip, "header", 13)
	boxName:SetText(CfgT("cfg_tt_sample_item"))
	local boxType = NewLabel(tip, "dim", 11, "tip_sample_type")
	local sep = tip:CreateTexture(nil, "ARTWORK")
	local empty = NewLabel(tip, "dim", 11, "s5_empty")
	local lines = {}
	for i, row in ipairs(TOOLTIP_ROWS) do
		local left = Text.Create(tip, "text", 11)
		left:SetJustifyH("LEFT")
		left:SetText(T(row.name))
		local right = Text.Create(tip, "text", 11)
		right:SetJustifyH("RIGHT")
		lines[i] = { left = left, right = right, key = row.key }
	end

	local function SampleValue(key)
		if key == "tooltipShowTypical" then return Agio.Money.Format(35) end
		if key == "tooltipShowLowest" then return Agio.Money.Format(20) end
		if key == "tooltipShowDemand" then return Agio.PriceEngine.FormatDemandDaily(142) end
		if key == "tooltipShowStock" then return CfgT("cfg_tt_stock_sample") end
		if key == "tooltipShowMarketStock" then return CfgT("cfg_tt_market_stock_sample") end
		if key == "tooltipShowVendorSell" then return Agio.Money.Format(9) end
		return Agio.Money.Format(1275)
	end

	-- The split of the prototype's .wsplit: the choices 1fr, the preview .9fr, a 14 px gap.
	local ROW_TOP, ROW_GAP_Y = 9, 6  -- .wsel: the card's 8 px padding and the 6 px gap between the cards
	local TIP_X, TIP_Y = 15, 36.4    -- the tooltip box: 1 px border and 14 px padding; 8 px under the label
	local TIP_LINE_H = 17.4          -- one line of the tooltip's 12 px text (1.45)
	local TIP_LINE_Y = 61.7          -- the first line: the separator (53.7) plus its 1 px and 6 px padding
	return {
		layout = function()
			local y = header.place()
			local cy = y
			for _, item in ipairs(rows) do
				local h = PlaceCard(item.card, LeftWidth(), { x = 13, top = ROW_TOP, gap = 2, bottom = ROW_TOP })
				Slot(item.card, page, 0, cy)
				CardHeight(item.card, h)
				cy = cy + h + ROW_GAP_Y
			end

			preview:ClearAllPoints()
			preview:SetPoint("TOPLEFT", page, "TOPLEFT", LeftWidth() + SplitGap(), -y)
			preview:SetWidth(RightWidth())
			At(previewLabel, preview, CARD_X, CARD_TOP + 2, RightWidth() - 2 * CARD_X)
			tip:ClearAllPoints()
			tip:SetPoint("TOPLEFT", preview, "TOPLEFT", TIP_X, -TIP_Y)
			tip:SetWidth(RightWidth() - 2 * TIP_X)
			boxName:ClearAllPoints()
			boxName:SetPoint("TOPLEFT", tip, "TOPLEFT", 12, -13)
			boxType:ClearAllPoints()
			boxType:SetPoint("TOPLEFT", tip, "TOPLEFT", 12, -31.3)
			sep:ClearAllPoints()
			sep:SetHeight(1)
			sep:SetPoint("TOPLEFT", tip, "TOPLEFT", 12, -53.7)
			sep:SetPoint("TOPRIGHT", tip, "TOPRIGHT", -12, -53.7)
			Theme.Tint(sep, "line", 1, 1, 1, 0.10)

			local lineY, anyLine = TIP_LINE_Y, false
			for _, line in ipairs(lines) do
				local on = Current().tips[line.key] == true
				line.left:ClearAllPoints()
				line.right:ClearAllPoints()
				SetVisible(line.left, on)
				SetVisible(line.right, on)
				if on then
					anyLine = true
					line.left:SetPoint("TOPLEFT", tip, "TOPLEFT", 12, -lineY)
					line.right:SetPoint("TOPRIGHT", tip, "TOPRIGHT", -12, -lineY)
					line.right:SetText(SampleValue(line.key))
					lineY = lineY + TIP_LINE_H
				end
			end
			empty:ClearAllPoints()
			empty:SetPoint("TOPLEFT", tip, "TOPLEFT", 12, -TIP_LINE_Y)
			SetVisible(empty, not anyLine)
			if not anyLine then
				lineY = TIP_LINE_Y + TIP_LINE_H
			end
			-- The tooltip's bottom padding (9 px) and border (1 px); the preview's bottom padding (12 px) and border (1 px).
			local tipH = lineY + 9 + 1
			tip:SetHeight(tipH)
			preview:SetHeight(TIP_Y + tipH + 12 + 1)
		end,
		refresh = function()
			for _, item in ipairs(rows) do
				local on = Current().tips[item.row.key] == true
				SetCardSelected(item.card, on)
				SetCheck(item.card, on)
			end
		end,
	}
end

--- The last step: the two notes of the prototype and the reload notice (the modules apply at the reload).
local function BuildDone(page)
	local header = Header(page, "s6_kicker", "s6_title", "s6_sub")
	local card1 = NewCard(page)
	card1.title:SetText(T("s6_card1_title"))
	card1.body:SetText(T("s6_card1_text"))
	local card2 = NewCard(page)
	card2.title:SetText(T("s6_card2_title"))
	card2.body:SetText(T("s6_card2_text"))
	local notice = NewLabel(page, "dim", 11, "s6_reload_notice")

	return {
		layout = function()
			local y = header.place()
			local w = (contentW - COL_GAP) / 2
			local h = math.max(PlaceCard(card1, w), PlaceCard(card2, w))
			Slot(card1, page, 0, y)
			Slot(card2, page, w + COL_GAP, y)
			CardHeight(card1, h)
			CardHeight(card2, h)
			At(notice, page, 0, y + h + NOTE_TEXT_GAP + GapShift(), contentW)
		end,
		refresh = function() end,
	}
end

-- Shows the line under the lists step that points to the other lists on agioah.com. Off until that page exists.
local SHOW_MORE_LISTS_LINK = true

--- The prebuilt lists step: toggle cards on the left (the dungeon lists share one card of role chips), the items of the list
--- the player clicked last on the right (dimmed while that list is not ticked).
local ITEM_ROW_H = 21          -- one item line
local ITEM_ICON = 16           -- the item's icon, at the start of its line
local ITEM_TEXT_X = 22         -- the name starts after the icon
local ITEM_COL_GAP = 12        -- between two columns of items
local ITEM_MIN_COL_W = 150     -- a column needs this width for its names; a narrower panel lists one column
local ITEM_PANEL_BOTTOM = 14   -- room kept under the items panel, above the footer
local ITEM_PANEL_DIM = 0.4     -- the panel's alpha while its list is not ticked
local listItemRows = {}        -- the item rows of the lists step: { id, name, icon, textW, named, iconKnown }
local listRoleChips = {}       -- the dungeon role chips of the lists step: { preset, chip }
local listItemEvents = false

--- Sets the names and icons the rows still lack. The client is asked once per item (ItemInfo.Request), and the answer
--- arrives as GET_ITEM_INFO_RECEIVED, so a row with no name yet shows its icon and fills in when the name comes.
local function RefreshItemRows()
	for _, row in ipairs(listItemRows) do
		if not row.iconKnown then
			local icon = Agio.ItemInfo.InstantIcon(row.id)
			if icon then
				row.icon:SetTexture(icon)
				row.iconKnown = true
			end
		end		if not row.named then
			-- The name Agio ships shows while the client has none (the item is requested), and only the client's name is kept on
			-- the row (row.named): the shipped one is read again on the next answer.
			local name, shipped = Agio.ItemInfo.Shown(row.id)
			if name then
				row.named = not shipped
				row.fullName = (not shipped) and name or nil
				row.name:SetTextColor(Theme.QualityColor(Agio.ItemInfo.Quality(row.id)))
				if row.textW > 0 then
					Text.Fit(row.name, name, row.textW)
				else
					row.name:SetText(name)
				end
			end
		end
	end
end

local function WireListItemEvents()
	if listItemEvents or not (Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function") then
		return
	end
	listItemEvents = true
	Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function()
		if state.frame and state.frame:IsShown() then
			RefreshItemRows()
		end
	end)
end

local CHIP_H = 26               -- a role chip's height (the prototype's .chip)
local CHIP_GAP = 6              -- between two chips, across and down
local LIST_CARD_X = 13          -- the text x of a list card (1 px border + 12 px)
local LABEL_LINE_H = 15.4       -- the 11 px label line of the prototype's .wl (1.4)
local LABEL_GAP = 8             -- .wl margin-bottom
local ROW_TOP, ROW_GAP_Y = 9, 6

local function BuildLists(page)
	local header = Header(page, "s_lists_kicker", "s_lists_title", "s_lists_sub")
	local catalog = Agio.PrebuiltLists and Agio.PrebuiltLists.Catalog() or {}
	local rows = {}   -- the cards of the single lists: { preset, card }
	local roles = {}  -- the chips of the dungeon card: { preset, chip }
	local maxItems = 0
	for _, preset in ipairs(catalog) do
		maxItems = math.max(maxItems, #preset.items)
	end
	listRoleChips = roles

	-- The list the items panel shows: the one the player clicked last (a session choice, not a preference). At the start it
	-- is the first list of the catalog. visibleCount and itemCols are the panel's own state: the items shown now and the
	-- columns of the last layout.
	local focusKey = catalog[1] and catalog[1].key or nil
	local visibleCount = 0
	local itemCols = 1

	--- Ticks or unticks a list of the draft, makes it the one the panel shows, and repaints the window.
	local function PickList(preset)
		Current().lists[preset.key] = not Current().lists[preset.key]
		focusKey = preset.key
		ChooseDraft("list:" .. preset.key, Current().lists[preset.key])
	end

	local function DungeonPicked()
		local n = 0
		for _, role in ipairs(roles) do
			if Current().lists[role.preset.key] == true then
				n = n + 1
			end
		end
		return n
	end
	local function DungeonCountText()
		return string.format(T("s_lists_dungeon_picked"), DungeonPicked())
	end

	local dungeonCard, dungeonCount, dungeonHint = nil, nil, nil
	for _, preset in ipairs(catalog) do
		if preset.card == "dungeon" then
			roles[#roles + 1] = { preset = preset }
		else
			local card = NewCard(page, function()
				PickList(preset)
			end)
			Text.SetComposed(card.title, function()
				return string.format("%s (%d)", T(preset.nameKey), #preset.items)
			end)
			card.body:SetText(T(preset.descKey))
			NewCheck(card)
			if preset.recommended then
				card.badge = NewBadge(card, "s_lists_badge")
			end
			rows[#rows + 1] = { preset = preset, card = card }
		end
	end
	if #roles > 0 then
		dungeonCard = NewCard(page, nil)
		dungeonCard.title:SetText(T("s_lists_dungeon_title"))
		dungeonCard.body:SetText(T("s_lists_dungeon_desc"))
		dungeonCount = NewLabel(dungeonCard, "dim", 11)
		dungeonHint = NewLabel(dungeonCard, "dim", 11, "s_lists_roles_hint")
		for _, role in ipairs(roles) do
			role.chip = Theme.Button.Create(dungeonCard, {
				text = T(role.preset.roleKey),
				role = "chip",
				height = CHIP_H,
				minWidth = 0,
				onClick = function()
					PickList(role.preset)
				end,
			})
		end
	end

	-- The items panel: its title, then the items of the list it shows, in a pool of rows as long as the longest list.
	local function ListShown()
		return Agio.PrebuiltLists and Agio.PrebuiltLists.ByKey(focusKey) or nil
	end
	local function PanelTitleText()
		local list = ListShown()
		return Text.Upper(string.format(T("s_lists_has"), list and #list.items or 0))
	end
	local panel = CreateFrame("Frame", nil, page, "BackdropTemplate")
	Theme.Paint(panel, "popup", { kind = "inset" })
	local panelTitle = Text.Create(panel, "section", 10)
	panelTitle:SetJustifyH("LEFT")
	panelTitle:SetWordWrap(false)
	local container, _, scrollChild = Agio.Kit.CreateSlimScrollFrame(panel, {})
	listItemRows = {}
	for i = 1, maxItems do
		local row = CreateFrame("Frame", nil, scrollChild)
		row:EnableMouse(true)
		local icon = row:CreateTexture(nil, "ARTWORK")
		icon:SetSize(ITEM_ICON, ITEM_ICON)
		icon:SetPoint("LEFT", row, "LEFT", 0, 0)
		icon:SetTexture(Agio.ItemInfo.DEFAULT_ICON)
		local name = Text.Create(row, "text", 11)
		name:SetJustifyH("LEFT")
		name:SetWordWrap(false)
		name:SetPoint("LEFT", row, "LEFT", ITEM_TEXT_X, 0)
		local entry = { id = nil, frame = row, icon = icon, name = name, textW = 0, named = false, iconKnown = false }
		row:SetScript("OnEnter", function()
			if entry.id then
				Agio.Kit.ShowItemTooltip(row, { itemID = entry.id })
			end
		end)
		row:SetScript("OnLeave", function()
			Agio.Kit.HideItemTooltip()
		end)
		listItemRows[i] = entry
	end
	WireListItemEvents()

	--- Fills the item rows with the items of the list the panel shows; the rows past its end are hidden.
	local function ShowFocusItems()
		local list = ListShown()
		local items = list and list.items or {}
		visibleCount = #items
		for i, entry in ipairs(listItemRows) do
			local id = items[i]
			if id then
				if entry.id ~= id then
					entry.id = id
					entry.named = false
					entry.fullName = nil
					entry.iconKnown = false
					entry.icon:SetTexture(Agio.ItemInfo.DEFAULT_ICON)
					entry.name:SetText("")
				end
				entry.frame:Show()
			else
				entry.id = nil
				entry.frame:Hide()
			end
		end
		container:UpdateScroll(math.ceil(visibleCount / itemCols) * ITEM_ROW_H)
	end

	-- The pointer to the rest of the lists, under the cards. It stays off until the page on the website exists.
	local more = SHOW_MORE_LISTS_LINK and NewLabel(page, "dim", 11, "s_lists_more") or nil

	--- Lays out the dungeon card under the list cards: the description, the count and the hint, then the chips in rows that
	--- wrap when they do not fit the card at the largest text size. Returns its height.
	local function PlaceDungeonCard(card)
		Text.SetComposed(dungeonCount, DungeonCountText)
		local h = PlaceCard(card, LeftWidth(), { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = 0 })
		local innerW = LeftWidth() - 2 * LIST_CARD_X
		local cy = h + 8
		At(dungeonCount, card, LIST_CARD_X, cy, innerW)
		cy = cy + Lines(dungeonCount) * LABEL_LINE_H + 2
		At(dungeonHint, card, LIST_CARD_X, cy, innerW)
		cy = cy + Lines(dungeonHint) * LABEL_LINE_H + 8
		local x, rowY = LIST_CARD_X, cy
		for _, role in ipairs(roles) do
			local w = role.chip:GetWidth()
			if x > LIST_CARD_X and x + w > LIST_CARD_X + innerW then
				x = LIST_CARD_X
				rowY = rowY + CHIP_H + CHIP_GAP
			end
			role.chip:ClearAllPoints()
			role.chip:SetPoint("TOPLEFT", card, "TOPLEFT", x, -rowY)
			x = x + w + CHIP_GAP
		end
		local total = rowY + CHIP_H + ROW_TOP
		CardHeight(card, total)
		return total
	end

	return {
		layout = function()
			local y = header.place()
			local cy = y
			for _, item in ipairs(rows) do
				if item.card.badge then
					SizeBadge(item.card.badge)
				end
				local h = PlaceCard(item.card, LeftWidth(), { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = ROW_TOP })
				Slot(item.card, page, 0, cy)
				CardHeight(item.card, h)
				cy = cy + h + ROW_GAP_Y
			end
			if dungeonCard then
				Slot(dungeonCard, page, 0, cy)
				cy = cy + PlaceDungeonCard(dungeonCard) + ROW_GAP_Y
			end
			if more then
				At(more, page, 0, cy - ROW_GAP_Y + NOTE_TEXT_GAP + GapShift(), LeftWidth())
			end

			-- The panel runs from the cards' top down to the footer: the free height of the step.
			local view = state.clip and (state.clip:GetHeight() - KICKER_BLEED) or 400
			local panelH = math.max(160, view - y - ITEM_PANEL_BOTTOM)
			panel:ClearAllPoints()
			panel:SetPoint("TOPLEFT", page, "TOPLEFT", LeftWidth() + SplitGap(), -y)
			panel:SetSize(RightWidth(), panelH)
			local labelW = RightWidth() - 2 * CARD_X
			At(panelTitle, panel, CARD_X, CARD_TOP, labelW)
			local listTop = CARD_TOP + Lines(panelTitle) * LABEL_LINE_H + LABEL_GAP
			container:ClearAllPoints()
			container:SetPoint("TOPLEFT", panel, "TOPLEFT", CARD_X, -listTop)
			container:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -CARD_X, CARD_BOTTOM)

			-- One column when the panel is narrow, two when the names have room; the list scrolls past the panel's height.
			local childW = labelW - 6
			local cols = (childW - ITEM_COL_GAP) / 2 >= ITEM_MIN_COL_W and 2 or 1
			local colW = cols == 2 and (childW - ITEM_COL_GAP) / 2 or childW
			itemCols = cols
			for i, entry in ipairs(listItemRows) do
				local col, line = (i - 1) % cols, math.floor((i - 1) / cols)
				entry.frame:ClearAllPoints()
				entry.frame:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", col * (colW + ITEM_COL_GAP), -line * ITEM_ROW_H)
				entry.frame:SetSize(colW, ITEM_ROW_H)
				entry.textW = colW - ITEM_TEXT_X
				entry.name:SetWidth(entry.textW)
				if entry.named then
					Text.Fit(entry.name, entry.fullName, entry.textW)
				end
			end
			container:UpdateScroll(math.ceil(visibleCount / cols) * ITEM_ROW_H)
			RefreshItemRows()
		end,
		refresh = function()
			for _, item in ipairs(rows) do
				local on = Current().lists[item.preset.key] == true
				SetCardSelected(item.card, on)
				SetCheck(item.card, on)
			end
			if dungeonCard then
				SetCardSelected(dungeonCard, DungeonPicked() > 0)
				Text.SetComposed(dungeonCount, DungeonCountText)
				for _, role in ipairs(roles) do
					role.chip._active = Current().lists[role.preset.key] == true
					role.chip:Restyle()
				end
			end
			ShowFocusItems()
			Text.SetComposed(panelTitle, PanelTitleText)
			local ticked = focusKey ~= nil and Current().lists[focusKey] == true
			panel:SetAlpha(ticked and 1 or ITEM_PANEL_DIM)
			RefreshItemRows()
		end,
	}
end

local PAGE_BUILDERS = {
	intro = BuildIntro,
	modules = BuildModules,
	style = BuildStyle,
	prices = BuildPrices,
	retention = BuildRetention,
	lists = BuildLists,
	ah = BuildAuctionHouse,
	tooltips = BuildTooltips,
	done = BuildDone,
}

-- ---------------------------------------------------------------------------
-- Navigation, footer and finish
-- ---------------------------------------------------------------------------

--- The label key of the main button of a step.
local function MainLabelKey(id, pending)
	if id == "intro" then
		return "btn_start"
	end
	if id == "done" then
		return pending and "btn_reload_start" or "btn_play"
	end
	return "btn_next"
end

local function CurrentId()
	return PAGE_IDS[state.step]
end

local function GoTo(index)
	state.step = index
	Log("info", "welcome.step", "Welcome step shown", { step = state.step, total = #PAGE_IDS, id = CurrentId() })
	Refresh()
end

--- The last step: saves the draft, closes the window and reloads the interface when a module changed. The decision comes
--- first and writes nothing: a reload in combat is refused (nothing is saved then), so the player can finish after the
--- combat. A pending reload is asked first in the click (Agio.RequestReload, before any write), and the save, the status,
--- the close and the notice are its work: the client reloads once the click ends, so they are saved.
local function Finish()
	local reload = ModulesChanged()
	if reload and InCombat() then
		Log("warn", "welcome.reload_blocked", "Welcome reload refused in combat")
		Agio.Kit.Notify(T("reload_combat"), "warn")
		return
	end
	local function Save()
		CommitDraft()
		state.finished = true
		SaveStatus("done")
		state.frame:Hide()
		Log("info", "welcome.finish", "Welcome finished", { reload = reload }, ElapsedMs(state.openedAt))
		Agio.Kit.Notify(T("toast_done"), "success")
		if Agio.Tour and Agio.Tour.OnBlockEnded then
			Agio.Tour.OnBlockEnded()
		end
	end
	if not reload then
		Save()
		return
	end
	if not Agio.RequestReload("welcome.finish", Save) then
		Agio.Kit.Notify(T("reload_unavailable"), "warn")
	end
end

local function MainAction()
	if CurrentId() == "done" then
		Finish()
		return
	end
	if state.step < #PAGE_IDS then
		GoTo(state.step + 1)
	end
end

--- Omitir: the window closes as a skip, and the notice says that everything stays as it was.
local function Omit()
	state.frame:Hide()
	Agio.Kit.Notify(T("toast_skipped"), "info")
end

local function OnKeyDown(self, key)
	if key == "ENTER" or key == "NUMPADENTER" then
		self:SetPropagateKeyboardInput(false)
		MainAction()
	else
		self:SetPropagateKeyboardInput(true)
	end
end

--- Closing without finishing (Omitir or the X) is a skip: the status is skipped and the colour chosen stays.
local function OnHidden()
	if state.finished then
		return
	end
	RestoreTransparency()
	SaveStatus("skipped")
	Log("info", "welcome.skip", "Welcome closed before the last step", { step = state.step })
	if Agio.Tour and Agio.Tour.OnBlockEnded then
		Agio.Tour.OnBlockEnded()
	end
end

-- The footer (.wf): Omitir on the left, the step count and the dots centred, Atrás and the main button on the right. The
-- row is centred 29.5 px above the bottom of the window (its controls are 30 px high, Omitir 24 px).
local FOOT_X = 17
local FOOT_CENTER = 29.5
local COUNTER_BOTTOM = 27.6
local DOTS_BOTTOM = 14.6
local DOT_SIZE, DOT_ON_W, DOT_GAP = 8, 20, 6
local FOOT_BUTTON_H, FOOT_SMALL_H = 30, 24

--- A step dot: one rounded fill (the prototype's .wf-dots button, border-radius 50 %), a circle when it is 8 px wide and a
--- pill when it is the current 20 px step. The fill is the shape texture of the radius, tinted with the line token when
--- off and with the accent when on.
local function NewDot(frame, onClick)
	local dot = CreateFrame("Button", nil, frame)
	---@cast dot AgioWelcomeDot
	dot:SetHeight(DOT_SIZE)
	dot.fill = dot:CreateTexture(nil, "ARTWORK")
	dot.fill:SetAllPoints(dot)
	dot:SetScript("OnClick", onClick)
	return dot
end

-- Lays a page out. A page taller than the window gives the scroll bar its room and is laid out again in the narrower width.
local function LayoutPage(page)
	contentW = FULL_CONTENT_W
	local height = page.layout() or 0
	local view = state.clip:GetHeight() - KICKER_BLEED
	local overflows = height > view
	if overflows then
		contentW = FULL_CONTENT_W - SCROLL_BAR_W
		height = page.layout() or height
	end
	state.scrollBar:SetShown(overflows)
	state.scrollBar:SetRange(overflows and height or view, view)
	if state.scrolledPage ~= page then
		state.scrolledPage = page
		state.scrollBar:SetOffset(0)
	end
end

-- Refresh: the current page is laid out and refreshed, the others are hidden; the footer follows the step. The step dots
-- are the prototype's .wf-dots: 8 px dots 6 px apart, the current one a 20 px bar, centred in the footer.
Refresh = function()
	local frame = state.frame
	if not frame or not draft then
		return
	end
	local id = CurrentId()
	for pageId, page in pairs(state.pages) do
		if pageId == id then
			page.frame:Show()
			LayoutPage(page)
			page.refresh()
		else
			page.frame:Hide()
		end
	end

	state.counter:SetText(T("step_counter", state.step, #PAGE_IDS))
	local total = 0
	for i = 1, #state.dots do
		total = total + (i == state.step and DOT_ON_W or DOT_SIZE)
	end
	total = total + DOT_GAP * (#state.dots - 1)
	local x = (WIDTH - total) / 2
	for i, dot in ipairs(state.dots) do
		local on = i == state.step
		local w = on and DOT_ON_W or DOT_SIZE
		dot:SetWidth(w)
		dot:ClearAllPoints()
		dot:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, DOTS_BOTTOM)
		x = x + w + DOT_GAP
		-- Both states use the same rounded shape: a texture sliced for the pill keeps its slice margins when it is set to a
		-- plain texture, and then it draws nothing.
		Theme.Shape.Apply(dot.fill, "fill", DOT_SIZE / 2)
		Theme.Color(dot.fill, on and "acc" or "line")
	end
	SetVisible(state.back, state.step > 1)
	SetVisible(state.skip, id ~= "done")
	state.main:SetText(T(MainLabelKey(id, ModulesChanged())))
	Text.OnContainerShown(state.pages[id].frame)
	if state.footer then
		Text.OnContainerShown(state.footer)
	end
	Text.OnContainerShown(state.main)
	Text.OnContainerShown(state.back)
	Text.OnContainerShown(state.skip)
end

-- ---------------------------------------------------------------------------
-- Window
-- ---------------------------------------------------------------------------

local function Build()
	local frame = Theme.Window.Create({
		key = "welcome",
		name = FRAME_NAME,
		title = T("window_title"),
		header = false,
		nav = false,
		width = WIDTH,
		height = HEIGHT,
	})
	local top = Theme.TitleBar.Bottom() + TOP_PAD

	-- The scrolling content of the prototype (.ct) is a clip frame: it cuts anything past the footer line, not drawn over it.
	-- The clip frame reaches KICKER_BLEED px above the page, so the kicker's text box is not cut at the top. The pages are its
	-- children: a clipping frame cuts its child frames and their texts, not its own texts, so the clip cannot be on a page.
	local clip = CreateFrame("Frame", nil, frame)
	clip:SetPoint("TOPLEFT", frame, "TOPLEFT", CONTENT_X, -(top - KICKER_BLEED))
	clip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -CONTENT_X, FOOTER_H)
	clip:SetClipsChildren(true)
	state.clip = clip
	-- The prototype's scroll bar, at the edge of the window.
	local bar = Agio.UI.CreateSlimScrollBar(frame, {
		width = SCROLL_BAR_W,
		onScroll = function(offset)
			local page = state.pages[CurrentId()]
			page.frame:ClearAllPoints()
			page.frame:SetPoint("TOPLEFT", clip, "TOPLEFT", 0, offset - KICKER_BLEED)
			page.frame:SetPoint("BOTTOMRIGHT", clip, "BOTTOMRIGHT", 0, offset)
		end,
	})
	---@cast bar AgioSlimScrollBar
	bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -Theme.TitleBar.Bottom())
	bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, FOOTER_H)
	state.scrollBar = bar
	clip:EnableMouseWheel(true)
	clip:SetScript("OnMouseWheel", function(_, delta)
		if bar:IsShown() then
			bar:SetOffset(bar:GetOffset() - delta * WHEEL_STEP)
		end
	end)

	for _, id in ipairs(PAGE_IDS) do
		local page = CreateFrame("Frame", nil, clip)
		page:SetPoint("TOPLEFT", clip, "TOPLEFT", 0, -KICKER_BLEED)
		page:SetPoint("BOTTOMRIGHT", clip, "BOTTOMRIGHT", 0, 0)
		local built = PAGE_BUILDERS[id](page)
		state.pages[id] = { frame = page, layout = built.layout, refresh = built.refresh }
	end

	-- Footer (the prototype's .ft): a band of the side colour under a 1 px rule across the whole width. It sits inside the
	-- window edge and is created before the buttons, so they draw over it.
	local footer = CreateFrame("Frame", nil, frame)
	footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 1)
	footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
	footer:SetHeight(FOOTER_H - 1)
	Theme.Paint(footer, "footer")
	state.footer = footer

	-- Footer: Omitir (small, 24 px high) on the left, the step count and the dots in the middle, Atrás and the main button.
	state.skip = Theme.Button.Create(frame, { text = T("btn_skip"), variant = "small", height = FOOT_SMALL_H, onClick = Omit })
	state.skip:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", FOOT_X, FOOT_CENTER - FOOT_SMALL_H / 2)
	state.skip:SetScript("OnEnter", function(self)
		if _G.GameTooltip then
			_G.GameTooltip:SetOwner(self, "ANCHOR_TOP")
			_G.GameTooltip:SetText(T("btn_skip_tip"), 1, 1, 1, 1, true)
			_G.GameTooltip:Show()
		end
	end)
	state.skip:SetScript("OnLeave", function()
		if _G.GameTooltip then
			_G.GameTooltip:Hide()
		end
	end)
	state.main = Theme.Button.Create(frame, { text = T("btn_start"), height = FOOT_BUTTON_H, variant = "primary", onClick = MainAction })
	state.main:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -FOOT_X, FOOT_CENTER - FOOT_BUTTON_H / 2)
	state.back = Theme.Button.Create(frame, { text = T("btn_back"), height = FOOT_BUTTON_H, onClick = function()
		if state.step > 1 then
			GoTo(state.step - 1)
		end
	end })
	state.back:SetPoint("RIGHT", state.main, "LEFT", -8, 0)
	-- The step count is drawn on the footer band: a child frame draws over the regions of its parent.
	state.counter = Theme.CreateText(footer, "small", "muted")
	state.counter:SetPoint("BOTTOM", frame, "BOTTOM", 0, COUNTER_BOTTOM)
	state.dots = {}
	for i = 1, #PAGE_IDS do
		state.dots[i] = NewDot(frame, function()
			GoTo(i)
		end)
		local dot = state.dots[i]
		dot:SetScript("OnEnter", function(self)
			if _G.GameTooltip then
				_G.GameTooltip:SetOwner(self, "ANCHOR_TOP")
				_G.GameTooltip:SetText(T("step_counter", i, #PAGE_IDS), 1, 1, 1, 1, true)
				_G.GameTooltip:Show()
			end
		end)
		dot:SetScript("OnLeave", function()
			if _G.GameTooltip then
				_G.GameTooltip:Hide()
			end
		end)
	end

	frame:EnableKeyboard(true)
	frame:SetScript("OnKeyDown", OnKeyDown)
	frame:HookScript("OnShow", function()
		Refresh()
	end)
	frame:Hide()
	frame:HookScript("OnHide", OnHidden)

	-- The texts follow the skin's font size and the language; the open page is laid out again.
	Text.OnFontsChanged(function()
		if Welcome.IsShown() then
			Refresh()
		end
	end)
	Theme.OnChange(function()
		if Welcome.IsShown() then
			Refresh()
		end
	end)
	state.frame = frame
	Theme.Windows.Register("welcome", {
		keep = true,
		frame = frame,
		relayout = function()
			if frame:IsShown() then
				Refresh()
			end
		end,
	})
	return frame
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

--- Opens the welcome at its first step, with the draft of the saved preferences. `reason` is "first_run", "command" or
--- "settings". Returns false when it is already open or the client has no frames.
---@param reason string
---@return boolean opened
function Welcome.Open(reason)
	if not _G.CreateFrame then
		Log("warn", "welcome.unavailable", "Welcome cannot be shown: no frame API", { reason = reason })
		return false
	end
	TakeBaseline()
	if Welcome.IsShown() then
		Log("debug", "welcome.open_skipped", "Welcome is already open", { reason = reason })
		return false
	end
	if not state.frame then
		state.frame = Build()
	end
	draft = FreshDraft()
	state.step = 1
	state.finished = false
	state.openedAt = Now()
	state.frame:Show()
	Log("info", "welcome.open", "Welcome opened", { reason = reason })
	return true
end

--- Closes the welcome as a skip (the same as the close button).
function Welcome.Close()
	if Welcome.IsShown() then
		state.frame:Hide()
	end
end

---@return boolean shown
function Welcome.IsShown()
	return state.frame ~= nil and state.frame:IsShown() == true
end

-- ---------------------------------------------------------------------------
-- Automatic open
-- ---------------------------------------------------------------------------

local function TryAutoOpen()
	if Welcome.IsShown() or Status() ~= nil then
		return
	end
	if InCombat() then
		session.waitingRegen = true
		Log("info", "welcome.combat_wait", "Welcome waits for the end of combat")
		return
	end
	Welcome.Open("first_run")
end

local function OnEnteringWorld()
	TakeBaseline()
	if session.decided then
		return
	end
	session.decided = true
	if Status() ~= nil then
		Log("debug", "welcome.auto_skip", "Welcome already seen on this account")
		return
	end
	if type(_G.C_Timer) == "table" and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(AUTO_DELAY, TryAutoOpen)
	else
		Log("warn", "welcome.no_timer", "C_Timer is missing: the welcome opens at once")
		TryAutoOpen()
	end
end

local function OnRegenEnabled()
	if not session.waitingRegen then
		return
	end
	session.waitingRegen = false
	TryAutoOpen()
end

if _G.CreateFrame and Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", OnEnteringWorld)
	Agio.Events.RegisterWoWEvent("PLAYER_REGEN_ENABLED", OnRegenEnabled)
end

-- Offline tests only: the pure readers, the draft and the session flags, without a frame.
Welcome.ForTests = {
	steps = function() return PAGE_IDS end,
	goTo = GoTo,
	step = function() return state.step end,
	frame = function() return state.frame end,
	mainLabelKey = MainLabelKey,
	modulesChanged = ModulesChanged,
	priceHigh = PriceIsHigh,
	freshDraft = FreshDraft,
	listRoles = function() return listRoleChips end,
	commit = CommitDraft,
	chooseTransparency = ChooseTransparency,
	hidden = OnHidden,
	setDraft = function(d) draft = d end,
	onEnteringWorld = OnEnteringWorld,
	onRegenEnabled = OnRegenEnabled,
	status = Status,
	finish = Finish,
	reset = function()
		-- A test reset closes a window that is still open quietly: no skip is saved for it.
		if state.frame and state.frame:IsShown() then
			state.finished = true
			state.frame:Hide()
		end
		baseline = nil
		draft = nil
		state.finished = false
		session.decided = false
		session.waitingRegen = false
	end,
	-- A test reset that also forgets the built window, so the next Open builds it again with the client of that test.
	forgetFrame = function()
		if state.frame and state.frame:IsShown() then
			state.finished = true
			state.frame:Hide()
		end
		state.frame = nil
		state.pages = {}
		state.dots = {}
		baseline = nil
		draft = nil
		state.finished = false
		session.decided = false
		session.waitingRegen = false
	end,
}

return Welcome
