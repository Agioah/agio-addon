-- Cards for Agio.Theme: the card of a choice (the prototype's .wcard) with its title, its description and, when the window adds
-- them, its icon and its tick box. It holds no texts: the window that makes a card writes them.
-- Used by the steps of the Welcome (UI/Welcome.lua) and by the cards of the ready-made lists (UI/ListCards.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Cards = {}
Theme.Cards = Cards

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
local BADGE_CHECK_INSET = 37    -- .wbadge beside a check box: 36 px from the padding box
local CHECK_INSET = 13          -- .ck: 12 px from the padding box
local CHECK_SIZE = 16

-- The padding of a card, for a box that a window draws beside its cards.
Cards.PAD_X, Cards.PAD_TOP, Cards.PAD_BOTTOM = CARD_X, CARD_TOP, CARD_BOTTOM
-- The lines of a card's title and description, for the texts that a window sets like them.
Cards.TITLE_H, Cards.DESC_LINE_H = TITLE_H, DESC_LINE_H

---@class AgioThemeCard: Button
---@field def table|nil the module or choice the card stands for
---@field title FontString
---@field body FontString
---@field money FontString|nil a line under the description (the memory estimate of a price card)
---@field badge Frame|nil the small badge at the top right (Recommended, the price verdict)
---@field icon Texture|nil
---@field check AgioThemeCardCheck|nil the tick box of a selectable card

---@class AgioThemeCardCheck: Frame
---@field mark Texture

--- Snaps a position or a size to the whole pixel: a card on a half pixel is drawn with a blurred two-pixel edge, where the
--- prototype's edge is one crisp pixel.
local function Snap(v)
  return math.floor(v + 0.5)
end

--- Positions a card at (x, y) of `parent`, on the whole pixel grid.
function Cards.Slot(card, parent, x, y)
  card:ClearAllPoints()
  card:SetPoint("TOPLEFT", parent, "TOPLEFT", Snap(x), -Snap(y))
end

--- Sets the height of a card on the whole pixel grid.
function Cards.SetHeight(card, h)
  card:SetHeight(Snap(h))
end

--- Places a text at (x, y) of `parent` with width `w` (the prototype's block positions are set, not measured).
function Cards.At(fs, parent, x, y, w)
  fs:ClearAllPoints()
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
  if w then
    fs:SetWidth(w)
  end
end

--- The number of lines a wrapped text takes at its width (one when the client cannot tell).
---@return number
function Cards.Lines(fs)
  local n = fs.GetNumLines and fs:GetNumLines() or 1
  if type(n) ~= "number" or n < 1 then
    return 1
  end
  return n
end

--- A text of a card: at the left, on as many lines as it needs.
---@param parent Frame
---@param role string the text role (Theme.Text)
---@param size number|string|nil
---@param text string|nil
---@return FontString
function Cards.Label(parent, role, size, text)
  local fs = Theme.Text.Create(parent, role, size)
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(true)
  fs:SetText(text or "")
  return fs
end

--- A card: a plain frame (`onClick` nil) or a button. The prototype's .wcard: the panel fill with the panel edge (1 px, the
--- same on every side), the accent edge when selected.
---@param parent Frame
---@param onClick function|nil
---@return AgioThemeCard
function Cards.Create(parent, onClick)
  local card = _G.CreateFrame(onClick and "Button" or "Frame", nil, parent, "BackdropTemplate")
  ---@cast card AgioThemeCard
  Theme.Paint(card, "panel")
  card.title = Cards.Label(card, "header", 12)
  card.body = Cards.Label(card, "small", "muted")
  if onClick then
    card:SetScript("OnClick", onClick)
  end
  return card
end

--- Draws the accent edge of a selected card (the prototype's border), or the plain edge of an unselected one.
function Cards.SetSelected(card, selected)
  Theme.Paint(card, "panel", { selected = selected })
end

--- A card's icon, drawn by the skin from the Icons.lua entry `name` in the accent colour (the prototype's .wic), at the
--- card's top left. The accent is read again on every theme change, so it follows the variation and the accent.
---@return Texture
function Cards.AddIcon(card, name)
  card.icon = card:CreateTexture(nil, "ARTWORK")
  card.icon:SetSize(ICON, ICON)
  card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_X, -ICON_TOP)
  Theme.Icons.Bind(card.icon, name, "acc")
  return card.icon
end

--- The tick box of a selectable card, at its top right: a plain box when off, an accent box with a check when on (the
--- prototype's .ck). The whole card is the button; the box only shows the state (SetCheck).
---@return AgioThemeCardCheck
function Cards.AddCheck(card)
  local box = _G.CreateFrame("Frame", nil, card)
  ---@cast box AgioThemeCardCheck
  box:SetSize(CHECK_SIZE, CHECK_SIZE)
  box:SetPoint("TOPRIGHT", card, "TOPRIGHT", -CHECK_INSET, -CHECK_INSET)
  box.mark = box:CreateTexture(nil, "OVERLAY")
  box.mark:SetSize(12, 12)
  box.mark:SetPoint("CENTER", box, "CENTER", 0, 0)
  Theme.Icons.Bind(box.mark, "check", "on")
  card.check = box
  return box
end

--- Draws the tick box of a card for its state.
function Cards.SetCheck(card, on)
  Theme.Paint(card.check, "check", { active = on })
  card.check.mark:SetShown(on)
end

--- Lays out a card from the prototype's padding: the title (under the icon when the card has one), the description below it,
--- the memory line when `money` is on the card, the badge at the top right. `s` overrides the text x, the title's top, the
--- gap under the title and the bottom padding (the tooltip cards are tighter). Sets and returns the card's height.
---@param card AgioThemeCard
---@param w number
---@param s table|nil { x, top, gap, bottom }
---@return number height
function Cards.Place(card, w, s)
  s = s or {}
  local x = s.x or CARD_X
  local top = s.top or (card.icon and ICON_LINE_H + ICON_TOP + TEXT_GAP or CARD_TOP)
  Cards.At(card.title, card, x, top + TITLE_LEAD, w - 2 * x - TITLE_PAD_R)
  -- A title that wraps takes one title line per line of its text: the description goes below all of them.
  local titleH = TITLE_H * math.max(1, Cards.Lines(card.title))
  local descTop = top + titleH + (s.gap or TEXT_GAP)
  Cards.At(card.body, card, x, descTop + DESC_LEAD, w - 2 * x)
  local bottom = descTop + Cards.Lines(card.body) * DESC_LINE_H
  if card.money then
    -- The memory line: the description's margin (2 px) and the card's gap (6 px) above it.
    Cards.At(card.money, card, x, bottom + 8, w - 2 * x)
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
