-- Panel, aside, inset, popup, section header, scroll frame, KPI card and badge components for Agio.Theme (SPEC §5.3).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Panels = {}
Theme.Panels = Panels

--- A plain frame painted with a structural role ("panel", "inset", "popup", "aside", "table.header", ...).
---@param parent Frame
---@param role string
---@param opts table|nil
---@param name string|nil
---@return Frame
function Panels.Create(parent, role, opts, name)
  local f = _G.CreateFrame("Frame", name, parent)
  if role then
    Theme.Paint(f, role, opts)
  end
  return f
end

--- A popup box ("box", "section", "inset", "toast" or "modal").
---@param parent Frame
---@param kind string|nil
---@param name string|nil
---@return Frame
function Panels.CreatePopup(parent, kind, name)
  return Panels.Create(parent, "popup", { kind = kind or "box" }, name)
end

--- A section header: a 28 px row with its label in capitals and accent colour.
---@param parent Frame
---@param text any
---@return Frame
function Panels.SectionHeader(parent, text)
  ---@class AgioThemeSectionHeader: Frame
  ---@field label FontString
  local f = _G.CreateFrame("Frame", nil, parent)
  f:SetHeight(28)
  local label = Theme.CreateText(f, "section", 11)
  label:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 5)
  label:SetText(tostring(text or ""))
  f.label = label
  Theme.Paint(f, "section_header")
  return f
end

--- A vertical scroll frame without any Blizzard template: the ScrollFrame plus its slim painted scroll bar.
---@param parent Frame
---@return ScrollFrame
function Panels.CreateScrollFrame(parent)
  ---@class AgioThemeScrollFrame: ScrollFrame
  ---@field ScrollBar Slider
  ---@field _updateScrollRange fun()
  local sf = _G.CreateFrame("ScrollFrame", nil, parent) --[[@as AgioThemeScrollFrame]]
  local bar = _G.CreateFrame("Slider", nil, sf) --[[@as Slider]]
  sf.ScrollBar = bar
  bar:SetOrientation("VERTICAL")
  bar:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, 0)
  bar:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 0, 0)
  bar:SetWidth(8)
  bar:SetMinMaxValues(0, 0)
  local thumb = bar:CreateTexture(nil, "OVERLAY")
  thumb:SetWidth(6)
  Theme.Color(thumb, "muted", 0.65)
  if bar.SetThumbTexture and type(thumb) == "table" then
    bar:SetThumbTexture(thumb)
  end
  Theme.Paint(bar, "scrollbar")
  -- The bar stays hidden at rest (the prototype's overlay scrollbars) and shows while the pointer is over it.
  bar:EnableMouse(true)
  bar:SetAlpha(0)
  bar:SetScript("OnEnter", function(self) self:SetAlpha(1) end)
  bar:SetScript("OnLeave", function(self) self:SetAlpha(0) end)
  bar:SetScript("OnValueChanged", function(self, value)
    if sf.SetVerticalScroll then
      sf:SetVerticalScroll(value or 0)
    end
  end)
  local function UpdateRange()
    local child = sf.GetScrollChild and sf:GetScrollChild() or nil
    local viewH = sf.GetHeight and (sf:GetHeight() or 0) or 0
    local childH = child and child.GetHeight and (child:GetHeight() or 0) or 0
    local maxScroll = math.max(0, childH - viewH)
    bar:SetMinMaxValues(0, maxScroll)
    if maxScroll <= 0 then
      bar:Hide()
    else
      bar:Show()
    end
  end
  sf:HookScript("OnSizeChanged", UpdateRange)
  sf:HookScript("OnShow", UpdateRange)
  if sf.HookScript then
    sf:HookScript("OnScrollRangeChanged", UpdateRange)
  end
  local setChild = sf.SetScrollChild
  sf.SetScrollChild = function(self, child)
    if setChild then
      setChild(self, child)
    end
    UpdateRange()
  end
  sf._updateScrollRange = UpdateRange
  return sf
end

-- The prototype's .kpi card (app.css, the "pn pad kpi" block): 12 px top padding and 14 px side padding, the caption
-- (.lb), the 22 px figure with a 6 px margin above it, and the 12 px line (.d) with a 3 px margin above it. The offsets
-- below place the client's text boxes on the prototype's lines (the client draws each text box from its font size).
local KPI_PAD_X = 14
local KPI_LABEL_TOP = -15 -- 12 px of padding plus the caption's half line, to its middle line
local KPI_VALUE_Y = -12 -- the figure's offset from the caption's bottom (WoW y: positive is up; the text box sits below the caption's box)
local KPI_SUB_Y = -9 -- the line's offset from the figure's box
local KPI_TEXT_X = 1 -- the client draws a text 1 px left of the prototype's box at the same padding

---@class AgioThemeKPI: Frame
---@field label FontString
---@field value FontString
---@field sub FontString

---@param parent Frame
---@param label string
---@param value string
---@return AgioThemeKPI
function Panels.CreateKPI(parent, label, value)
  -- A KPI card: its caption (`label`), its figure (`value`) and the line under it (`sub`, empty when not used).
  local f = _G.CreateFrame("Frame", nil, parent) --[[@as AgioThemeKPI]]
  f:SetSize(160, 76)
  Theme.Paint(f, "kpi")
  f.label = Theme.CreateText(f, "label", "muted")
  f.label:SetPoint("TOPLEFT", f, "TOPLEFT", KPI_PAD_X + KPI_TEXT_X, KPI_LABEL_TOP)
  f.label:SetText(Theme.Text.Upper(label))

  f.value = Theme.CreateText(f, "kpi", "text")
  f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, KPI_VALUE_Y)
  f.value:SetText(value or "0")

  f.sub = Theme.CreateText(f, "small", "muted")
  f.sub:SetPoint("TOPLEFT", f.value, "BOTTOMLEFT", 0, KPI_SUB_Y)
  f.sub:SetText("")
  return f
end
