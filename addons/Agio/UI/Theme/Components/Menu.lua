-- Custom menu component for Agio.Theme (SPEC D10, prototype `menu()`).
-- Items: { label, icon, active (check), key (hint), disabled, tone (label colour token), onClick }, { header = "..." } or "-" (separator).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Menu = {}
Theme.Menu = Menu

local PAD = 5
local ROW_H = 30
local HEADER_H = 22
local SEP_H = 9
local MIN_W = 200
local ICON_SIZE = 14
local TEXTURE_SIZE = 18
local ICON_GAP = 9
local KEY_GAP = 16

-- The one menu frame of the addon: its rows, reused by every Show, and the full-screen catcher that closes it on an
-- outside click.
---@class AgioThemeMenuFrame: Frame
---@field _rows AgioThemeMenuRow[]

-- One row of the menu: a header, a separator or a clickable item.
---@class AgioThemeMenuRow: Button
---@field _kind string "item"|"header"|"separator"
---@field _label FontString
---@field _icon Texture|nil
---@field _afterIcon Texture|nil
---@field _key FontString|nil
---@field _check Texture|nil
---@field _line Texture|nil
---@field _disabled boolean
---@field _active boolean
---@field _hover boolean|nil
---@field _item table|nil

---@type AgioThemeMenuFrame|nil
local activeMenu
---@type Frame|nil
local catcher

local function LabelOf(item)
  local text = item.label
  if text == nil then
    text = item.l
  end
  if type(text) == "function" then
    text = text()
  end
  return tostring(text or "")
end

local function KeyOf(item)
  local key = item.key
  if key == nil then
    key = item.k
  end
  return key ~= nil and tostring(key) or nil
end

local function HeaderOf(item)
  local head = item.header
  if head == nil then
    head = item.h
  end
  return head
end

local function IsSeparator(item)
  return item == "-" or (type(item) == "table" and item.separator == true)
end

local function IsHeader(item)
  return type(item) == "table" and HeaderOf(item) ~= nil
end

local function CreateCatcher()
  if catcher then
    return catcher
  end
  catcher = _G.CreateFrame("Frame", nil, _G.UIParent)
  catcher:SetAllPoints(_G.UIParent)
  catcher:SetFrameStrata("DIALOG")
  catcher:EnableMouse(true)
  catcher:SetScript("OnMouseDown", function()
    Menu.Hide()
  end)
  catcher:Hide()
  return catcher
end

---@param row AgioThemeMenuRow
---@param item table
local function ApplyRow(row, item)
  local active = item.active == true or item.on == true or item.check == true
  local disabled = item.disabled == true
  row._item = item
  row._active = active
  row._disabled = disabled
  -- The tone and the font come first (Text.Apply: the item's own script font, or back to the normal one), then the text.
  local tone = item.tone
  if type(tone) == "function" then
    tone = tone()
  end
  local textToken = disabled and "muted" or (tone or (active and "acc" or "text"))
  Theme.Text.Apply(row._label, "body", textToken, item.script)
  row._label:SetText(LabelOf(item))
  row._label:ClearAllPoints()
  local hasTexture = item.texture ~= nil
  local hasIcon = not hasTexture and item.icon ~= nil
  local visualSize = hasTexture and TEXTURE_SIZE or ICON_SIZE
  row._label:SetPoint("LEFT", row, "LEFT", (hasTexture or hasIcon) and (10 + visualSize + ICON_GAP) or 10, 0)
  if row._icon then
    if hasTexture then
      row._icon:SetSize(TEXTURE_SIZE, TEXTURE_SIZE)
      row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
      row._icon:SetVertexColor(1, 1, 1, 1)
      row._icon:SetTexture(item.texture)
      row._icon:Show()
    elseif hasIcon then
      row._icon:SetSize(ICON_SIZE, ICON_SIZE)
      row._icon:SetTexCoord(0, 1, 0, 1)
      row._icon:SetVertexColor(1, 1, 1, 1)
      row._icon:Show()
      Theme.Icon(row._icon, item.icon, active and "acc" or "text")
    else
      row._icon:SetSize(ICON_SIZE, ICON_SIZE)
      row._icon:SetTexCoord(0, 1, 0, 1)
      row._icon:SetVertexColor(1, 1, 1, 1)
      row._icon:Hide()
    end
  end
  local key = KeyOf(item)
  if row._afterIcon then
    if item.afterIcon then
      row._afterIcon:ClearAllPoints()
      row._afterIcon:SetPoint("LEFT", row._label, "RIGHT", 4, 0)
      row._afterIcon:SetSize(11, 11)
      Theme.Icon(row._afterIcon, item.afterIcon, active and "acc" or "dim")
      row._afterIcon:Show()
    else
      row._afterIcon:Hide()
    end
  end
  if row._check then
    row._check:SetShown(active)
  end
  if row._key then
    row._key:SetText((key and not active) and key or "")
  end
  Theme.Paint(row, "menu.item", { hover = false, disabled = disabled })
  row:SetScript("OnEnter", function()
    if not disabled then
      row._hover = true
      Theme.Paint(row, "menu.item", { hover = true, disabled = false })
    end
  end)
  row:SetScript("OnLeave", function()
    if row._hover then
      row._hover = false
      Theme.Paint(row, "menu.item", { hover = false, disabled = disabled })
    end
  end)
  row:SetScript("OnClick", function()
    if disabled then
      return
    end
    Menu.Hide()
    if type(item.onClick) == "function" then
      item.onClick()
    end
  end)
end

---@param row AgioThemeMenuRow
---@param item table
local function ApplyHeader(row, item)
  row._kind = "header"
  row._label:SetText(tostring(HeaderOf(item) or ""))
  Theme.Text.Apply(row._label, "section", "muted")
  row:SetScript("OnClick", nil)
  row:SetScript("OnEnter", nil)
  row:SetScript("OnLeave", nil)
end

---@return AgioThemeMenuFrame
local function EnsureMenu()
  if activeMenu then
    return activeMenu
  end
  activeMenu = _G.CreateFrame("Frame", nil, _G.UIParent) --[[@as AgioThemeMenuFrame]]
  activeMenu:SetFrameStrata("TOOLTIP")
  activeMenu:SetClampedToScreen(true)
  activeMenu:EnableMouse(true)
  Theme.Paint(activeMenu, "menu")
  activeMenu._rows = {}
  return activeMenu
end

---@param index number
---@return AgioThemeMenuRow
local function EnsureRow(index)
  local menu = EnsureMenu()
  local row = menu._rows[index]
  if row then
    return row
  end
  row = _G.CreateFrame("Button", nil, menu) --[[@as AgioThemeMenuRow]]
  row._kind = "item"
  row._label = Theme.CreateText(row, "body", "text")
  row._label:SetPoint("LEFT", row, "LEFT", 10, 0)
  row._icon = row:CreateTexture(nil, "ARTWORK")
  row._icon:SetSize(ICON_SIZE, ICON_SIZE)
  row._icon:SetPoint("LEFT", row, "LEFT", 10, 0)
  row._icon:Hide()
  row._afterIcon = row:CreateTexture(nil, "ARTWORK")
  row._afterIcon:SetSize(11, 11)
  row._afterIcon:Hide()
  row._key = Theme.CreateText(row, "small", "muted")
  row._key:SetPoint("RIGHT", row, "RIGHT", -10, 0)
  row._key:SetJustifyH("RIGHT")
  row._check = row:CreateTexture(nil, "ARTWORK")
  row._check:SetSize(ICON_SIZE, ICON_SIZE)
  row._check:SetPoint("RIGHT", row, "RIGHT", -10, 0)
  Theme.Icon(row._check, "check", "acc")
  row._check:Hide()
  row._line = row:CreateTexture(nil, "ARTWORK")
  row._line:SetHeight(1)
  row._line:SetPoint("LEFT", row, "LEFT", 2, 0)
  row._line:SetPoint("RIGHT", row, "RIGHT", -2, 0)
  Theme.Color(row._line, "rule")
  row._line:Hide()
  menu._rows[index] = row
  return row
end

--- Shows the menu anchored to `anchor` (below it, or above it when there is no room; right-aligned when `opts.align == "right"`
--- or when it would pass the right edge of the screen). `items` are the rows: a header ({ header = "..." }), a separator ("-" or
--- { separator = true }) or an item ({ label, icon, active, key, disabled, onClick }).
---@param anchor Frame
---@param items table[]
---@param opts table|nil { align = "left"|"right" }
function Menu.Show(anchor, items, opts)
  if not anchor then
    Agio.Log("warn", "theme", "menu.no_anchor", "A menu needs an anchor frame")
    return
  end
  items = type(items) == "table" and items or {}
  local menu = EnsureMenu()
  local visible = 0
  for i = 1, #menu._rows do
    menu._rows[i]:Hide()
  end
  local y = -PAD
  local maxW = MIN_W
  local index = 0
  for i = 1, #items do
    local item = items[i]
    index = index + 1
    local row = EnsureRow(index)
    row:ClearAllPoints()
    row:Show()
    row._icon:SetShown(false)
    row._icon:SetSize(ICON_SIZE, ICON_SIZE)
    row._icon:SetTexCoord(0, 1, 0, 1)
    row._icon:SetVertexColor(1, 1, 1, 1)
    if row._afterIcon then
      row._afterIcon:Hide()
    end
    row._key:SetText("")
    row._check:SetShown(false)
    row._line:Hide()
    if IsSeparator(item) then
      row._kind = "separator"
      row._label:SetText("")
      row._line:Show()
      row:SetScript("OnClick", nil)
      row:SetScript("OnEnter", nil)
      row:SetScript("OnLeave", nil)
      row:SetPoint("TOPLEFT", menu, "TOPLEFT", PAD, y)
      row:SetSize(MIN_W - 2 * PAD, SEP_H)
      y = y - SEP_H
    elseif IsHeader(item) then
      row._kind = "header"
      ApplyHeader(row, item)
      row:SetPoint("TOPLEFT", menu, "TOPLEFT", PAD, y)
      row:SetSize(MIN_W - 2 * PAD, HEADER_H)
      local text = HeaderOf(item) or ""
      local w = (Theme.MeasureText(row._label) or 0) + 20 + 2 * PAD
      if w > maxW then
        maxW = w
      end
      y = y - HEADER_H
    else
      row._kind = "item"
      ApplyRow(row, item)
      row:SetPoint("TOPLEFT", menu, "TOPLEFT", PAD, y)
      row:SetSize(MIN_W - 2 * PAD, ROW_H)
      local labelW = Theme.MeasureText(row._label) or 0
      local w = 10 + labelW + 10 + 2 * PAD
      if item.texture ~= nil then
        w = w + TEXTURE_SIZE + ICON_GAP
      elseif item.icon then
        w = w + ICON_SIZE + ICON_GAP
      end
      if item.afterIcon then
        w = w + 15
      end
      local key = KeyOf(item)
      local active = item.active == true or item.on == true or item.check == true
      if active then
        w = w + ICON_SIZE + KEY_GAP
      elseif key then
        w = w + (Theme.MeasureText(row._key) or 0) + KEY_GAP
      end
      if w > maxW then
        maxW = w
      end
      y = y - ROW_H
    end
    visible = index
  end
  local height = math.max(ROW_H, -y + PAD)
  menu:SetSize(maxW, height)
  for i = 1, visible do
    menu._rows[i]:SetWidth(maxW - 2 * PAD)
  end
  menu:ClearAllPoints()
  local screenW = _G.UIParent and _G.UIParent.GetWidth and _G.UIParent:GetWidth()
  local anchorLeft = anchor.GetLeft and anchor:GetLeft()
  local hFrom, hTo = "LEFT", "LEFT"
  if (type(opts) == "table" and opts.align == "right")
      or (type(screenW) == "number" and screenW > 0 and type(anchorLeft) == "number" and anchorLeft + maxW > screenW) then
    hFrom, hTo = "RIGHT", "RIGHT"
  end
  local anchorBottom = anchor.GetBottom and anchor:GetBottom()
  if type(anchorBottom) == "number" and anchorBottom - height - 4 < 0 then
    menu:SetPoint("BOTTOM" .. hFrom, anchor, "TOP" .. hTo, 0, 4)
  else
    menu:SetPoint("TOP" .. hFrom, anchor, "BOTTOM" .. hTo, 0, -4)
  end
  local c = CreateCatcher()
  c:Show()
  menu:Show()
  Theme.Text.OnContainerShown(menu)
  Agio.Log("debug", "theme", "menu.shown", "Menu shown", { rows = visible })
end

--- Hides the menu and its outside-click catcher.
function Menu.Hide()
  local wasShown = activeMenu ~= nil and activeMenu:IsShown()
  if activeMenu then
    activeMenu:Hide()
  end
  if catcher then
    catcher:Hide()
  end
  if wasShown and Agio.Tour and Agio.Tour.OnBlockEnded then
    Agio.Tour.OnBlockEnded()
  end
end

---@return boolean
function Menu.IsShown()
  return activeMenu ~= nil and activeMenu:IsShown()
end

--- The menu frame (its `_rows` hold the current rows), for tests and tools.
---@return AgioThemeMenuFrame|nil
function Menu.Active()
  return activeMenu
end

--- Forgets the shared menu, so the next Show builds it again. Offline tests only: a menu built on one test's fake client is
--- of no use to the next test's.
function Menu.ResetForTests()
  Menu.Hide()
  activeMenu, catcher = nil, nil
end
