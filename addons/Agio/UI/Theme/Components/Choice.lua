-- Choice components (toggle, checkbox, segmented, select, minimal picker) for Agio.Theme (SPEC §5.3).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Choice = {}
Theme.Choice = Choice

-- The menu of a picker or a select: its header, then one line per item; the chosen one becomes the active id and calls
-- onSelect. The menu opens at the control.
local function ShowPickerMenu(self, onSelect)
  if Theme.Menu and Theme.Menu.Show then
    local menuItems = {}
    if type(self._opts.header) == "string" and self._opts.header ~= "" then
      menuItems[#menuItems + 1] = { header = self._opts.header }
    end
    for i = 1, #self._items do
      local it = self._items[i]
      menuItems[#menuItems + 1] = {
        label = it.label or it.id,
        icon = it.icon,
        key = it.key,
        tone = it.tone,
        script = it.script,
        disabled = it.disabled,
        active = it.id == self._active,
        onClick = function()
          self:SetValue(it.id)
          if onSelect then
            onSelect(it.id)
          end
        end,
      }
    end
    Theme.Menu.Show(self, menuItems)
  end
end

---@param parent Frame
---@param items table[] { { id, label } }
---@param activeId string|nil
---@param onSelect fun(id: string)|nil
---@return Button
function Choice.CreateMinimalPicker(parent, items, activeId, onSelect, opts)
  -- A minimal picker: a text with a chevron that opens a menu of items; its active id and its label.
  -- opts: { header = string (menu header), tooltip = string (hover tooltip), small = boolean (12 px instead of 13) }.
  ---@class AgioThemeMinimalPicker: Button
  ---@field _items table[]
  ---@field _active any
  ---@field _label FontString
  ---@field _opts table
  ---@field _tooltip string|nil
  ---@field SetValue fun(self: AgioThemeMinimalPicker, id: any)
  local btn = _G.CreateFrame("Button", nil, parent)
  btn:SetHeight(22)
  btn._items = items or {}
  btn._opts = type(opts) == "table" and opts or {}
  btn._tooltip = btn._opts.tooltip
  btn._active = activeId or (btn._items[1] and btn._items[1].id)

  btn._label = Theme.CreateText(btn, btn._opts.small and "small_strong" or "button", "text")
  btn._label:SetPoint("LEFT", btn, "LEFT", 0, 0)

  local chev = btn:CreateTexture(nil, "ARTWORK")
  local CHEVRON, CHEVRON_GAP = 14, 2
  chev:SetSize(CHEVRON, CHEVRON)
  chev:SetPoint("LEFT", btn._label, "RIGHT", CHEVRON_GAP, 0)
  Theme.Icon(chev, "chevron_down", "text")

  -- The dashed underline (prototype .perpick: a 1 px dashed border, the accent at 60 % at rest and at full strength on hover;
  -- dashes of 3 px with 2 px gaps). It is a clipped holder under the label and the chevron, so their own width cuts the line (no text
  -- measure), and it holds enough dashes for the longest label of a picker (40 dashes of 5 px = 200 px). Every window that uses
  -- the picker shows the same line.
  local DASH_W, DASH_GAP, MAX_DASHES = 3, 2, 40
  local REST_ALPHA, HOVER_ALPHA = 0.6, 1
  local underline = _G.CreateFrame("Frame", nil, btn)
  underline:SetHeight(1)
  underline:SetPoint("BOTTOMLEFT", btn._label, "BOTTOMLEFT", 0, -3)
  underline:SetPoint("BOTTOMRIGHT", btn._label, "BOTTOMRIGHT", CHEVRON_GAP + CHEVRON, -3)
  underline:SetClipsChildren(true)
  local dashes = {}
  for i = 1, MAX_DASHES do
    local dash = underline:CreateTexture(nil, "ARTWORK")
    dash:SetColorTexture(1, 1, 1, 1)
    dash:SetSize(DASH_W, 1)
    dash:SetPoint("LEFT", underline, "LEFT", (i - 1) * (DASH_W + DASH_GAP), 0)
    dashes[i] = dash
  end
  local hovered = false
  local function PaintDashes()
    local alpha = hovered and HOVER_ALPHA or REST_ALPHA
    for i = 1, MAX_DASHES do
      Theme.Color(dashes[i], "acc", alpha)
    end
  end
  -- Only the dashes the label's width needs are shown (a client without a text measure shows them all; the clip cuts them).
  local function LayoutDashes()
    local width = tonumber(btn._label:GetStringWidth() or 0) or 0
    local line = width + CHEVRON_GAP + CHEVRON
    local count = width > 0 and math.min(MAX_DASHES, math.ceil(line / (DASH_W + DASH_GAP))) or MAX_DASHES
    for i = 1, MAX_DASHES do
      dashes[i]:SetShown(i <= count)
    end
  end
  PaintDashes()
  if Theme.OnChange then
    Theme.OnChange(PaintDashes)
  end
  -- The width follows the label: set with each value, and again when the text size changes.
  local function Resize()
    btn:SetWidth(math.max(48, (Theme.MeasureText(btn._label) or 0) + 18))
    LayoutDashes()
  end
  if Theme.OnFontsChanged then
    Theme.OnFontsChanged(Resize)
  end

  function btn:SetValue(id)
    self._active = id
    local text = id or ""
    for i = 1, #self._items do
      if self._items[i].id == id then
        text = self._items[i].label or id
        break
      end
    end
    self._label:SetText(text)
    Resize()
  end

  btn:SetScript("OnClick", function(self)
    ShowPickerMenu(self, onSelect)
  end)
  btn:SetScript("OnEnter", function(self)
    hovered = true
    PaintDashes()
    local tt = _G.GameTooltip
    if type(self._tooltip) == "string" and self._tooltip ~= "" and tt and type(tt.SetOwner) == "function" then
      tt:SetOwner(self, "ANCHOR_TOP")
      tt:SetText(self._tooltip)
      if tt.Show then
        tt:Show()
      end
    end
  end)
  btn:SetScript("OnLeave", function()
    hovered = false
    PaintDashes()
    if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
      _G.GameTooltip:Hide()
    end
  end)

  btn:SetValue(btn._active)
  return btn
end

--- A square check box (the prototype's .ck): a plain box when off, an accent box with a check mark when on. Its side is 16 px
--- unless `size` asks for another (a tight row); the mark is the side less 4 px.
---@param parent Frame
---@param opts table|nil { checked, enabled, size = number, onChange = fun(checked: boolean) }
---@return AgioThemeCheck
function Choice.CreateCheck(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local side = tonumber(opts.size) or 16
  ---@class AgioThemeCheck: Button
  ---@field SetChecked fun(self: AgioThemeCheck, checked: boolean)
  ---@field GetChecked fun(self: AgioThemeCheck): boolean
  local box = _G.CreateFrame("Button", nil, parent)
  box:SetSize(side, side)
  local checked, enabled = opts.checked == true, opts.enabled ~= false
  local mark = box:CreateTexture(nil, "OVERLAY")
  mark:SetSize(side - 4, side - 4)
  mark:SetPoint("CENTER", box, "CENTER", 0, 0)
  Theme.Icons.Bind(mark, "check", "on")

  local function Restyle()
    Theme.Paint(box, "check", { active = checked })
    mark:SetShown(checked)
  end

  function box:SetChecked(value)
    checked = value == true
    Restyle()
  end

  function box:GetChecked()
    return checked
  end

  function box:SetEnabled(value)
    enabled = value ~= false
    self:EnableMouse(enabled)
  end

  box:SetScript("OnClick", function()
    if not enabled then
      return
    end
    checked = not checked
    Restyle()
    if type(opts.onChange) == "function" then
      opts.onChange(checked)
    end
  end)

  box:SetEnabled(enabled)
  Restyle()
  return box
end

--- The item of a select with this id, or nil when the id is not in its list.
---@param items table[]
---@param id any
---@return table|nil
local function ItemOf(items, id)
  for i = 1, #items do
    if items[i].id == id then
      return items[i]
    end
  end
  return nil
end

--- The text a select shows for an id: the item's label (a function is read again, so it follows the language), or for an id
--- outside the list what opts.labelOf gives, or the id itself.
---@param self table
---@param id any
---@return string
local function SelectText(self, id)
  local item = ItemOf(self._items, id)
  if item then
    local text = item.label
    if type(text) == "function" then
      text = text()
    end
    return tostring(text == nil and item.id or text)
  end
  if type(self._opts.labelOf) == "function" then
    return tostring(self._opts.labelOf(id) or id)
  end
  return tostring(id or "")
end

--- The colour token of an id's text: the item's tone (a function is read at each draw), or opts.toneOf for an id outside the
--- list, or nil for the plain text colour.
---@param self table
---@param id any
---@return string|nil
local function SelectTone(self, id)
  local item = ItemOf(self._items, id)
  if item then
    local tone = item.tone
    if type(tone) == "function" then
      tone = tone()
    end
    return tone
  end
  if type(self._opts.toneOf) == "function" then
    return self._opts.toneOf(id)
  end
  return nil
end

--- The script font of an id's text: the item's script (a language code whose script the bundled fonts cannot draw), or nil.
---@param self table
---@param id any
---@return string|nil
local function SelectScript(self, id)
  local item = ItemOf(self._items, id)
  return item and item.script or nil
end

--- A select: a bordered box with the label of the active item and a chevron, opening the same menu as the minimal picker.
--- It is at least opts.minWidth wide (190, the prototype's select), and it grows with its label. opts: { header, tooltip,
--- minWidth, fixedWidth, labelOf, toneOf }.
--- An item may carry a `label` (a string, or a function for a text that follows the language) and a `tone` (a colour token, or
--- a function that returns one, read at each draw: the menu and the closed box take a palette change at once). An item may carry a `script` (a language code): its text is drawn in the client's font for that script.
--- fixedWidth: the box is as wide as its widest item, so it keeps its width when the value changes (the Sniper's selects).
--- labelOf(id) and toneOf(id) describe an active id that is not in the list: it is shown as the function says, or as it is.
---@param parent Frame
---@param items table[] { id, label, icon?, key?, disabled?, tone? }
---@param activeId any
---@param onSelect fun(id: any)|nil
---@param opts table|nil
---@return Button
function Choice.CreateSelect(parent, items, activeId, onSelect, opts)
  ---@class AgioThemeSelect: Button
  ---@field _items table[]
  ---@field _opts table
  ---@field _minWidth number
  ---@field _active any
  ---@field _label FontString
  ---@field _measure FontString
  ---@field SetValue fun(self: AgioThemeSelect, id: any)
  local btn = _G.CreateFrame("Button", nil, parent)
  btn:SetHeight(30)
  btn._items = items or {}
  btn._opts = type(opts) == "table" and opts or {}
  btn._minWidth = btn._opts.minWidth or 190
  btn._active = activeId or (btn._items[1] and btn._items[1].id)
  Theme.Paint(btn, "select")

  btn._label = Theme.CreateText(btn, "body", "text")
  btn._label:SetPoint("LEFT", btn, "LEFT", 11, Theme.Text.MiddleY("body"))

  -- A hidden text that measures every item of a fixed-width select (the box is as wide as the widest label).
  btn._measure = Theme.CreateText(btn, "body", "text")
  btn._measure:Hide()

  local chev = btn:CreateTexture(nil, "ARTWORK")
  chev:SetSize(16, 16)
  chev:SetPoint("RIGHT", btn, "RIGHT", -11, 0)
  Theme.Icon(chev, "chevron_down", "dim")

  --- The width: the label's width plus the padding, at least minWidth; with fixedWidth, the widest item's.
  local function Layout()
    local widest = Theme.MeasureText(btn._label) or 0
    if btn._opts.fixedWidth then
      widest = 0
      for i = 1, #btn._items do
        Theme.Text.Apply(btn._measure, "body", "text", btn._items[i].script)
        btn._measure:SetText(SelectText(btn, btn._items[i].id))
        widest = math.max(widest, Theme.MeasureText(btn._measure) or 0)
      end
    end
    btn:SetWidth(math.max(btn._minWidth, widest + 40))
  end

  function btn:SetValue(id)
    self._active = id
    local tone = SelectTone(self, id)
    Theme.Text.Apply(self._label, "body", tone or "text", SelectScript(self, id))
    local item = ItemOf(self._items, id)
    if item and type(item.label) == "function" then
      Theme.Text.SetComposed(self._label, function()
        return SelectText(self, self._active)
      end)
    else
      self._label:SetText(SelectText(self, id))
    end
    Layout()
  end

  -- The texts and the widths follow a change of the text size or of the language.
  if Theme.OnFontsChanged then
    Theme.OnFontsChanged(Layout)
  end

  btn:SetScript("OnClick", function(self)
    ShowPickerMenu(self, onSelect)
  end)

  btn:SetValue(btn._active)
  return btn
end

--- One group of a filter button. The texts are functions, so the menu follows the language.
---@class AgioThemeFilterGroup
---@field label fun(): string  the group's header in the menu
---@field options { id: any, label: fun(): string }[]
---@field isOn fun(id: any): boolean  whether an option is chosen now
---@field choose fun(id: any)  the click on an option: it sets it, or switches it in a multi group
---@field multi boolean|nil  several options at once: the menu stays open after a choice
---@field changed fun(): boolean  true while the group differs from its default (the badge counts these groups)
---@field summary fun(): string  what is chosen, for the tooltip

local FILTER_PAD, FILTER_GAP, FILTER_ICON = 15, 6, 14 -- the prototype's .bt padding with its edge, its gap and its icon
local FILTER_BADGE_H, FILTER_BADGE_PAD = 17, 7

--- The one button that holds every filter of a view (the prototype's "Filtros"): its icon, its text and a badge with the
--- number of groups that differ from their default. A click opens a menu with one headed section per group.
---@param parent Frame
---@param opts { text: (fun(): string), groups: AgioThemeFilterGroup[], height: number|nil }
---@return AgioThemeFilterButton
function Choice.CreateFilterButton(parent, opts)
  local groups = opts.groups
  ---@class AgioThemeFilterButton: AgioThemeComponentButton
  ---@field _badge Frame
  ---@field _badgeText FontString
  ---@field Refresh fun(self: AgioThemeFilterButton)
  ---@field ChangedCount fun(self: AgioThemeFilterButton): integer
  ---@field MenuItems fun(self: AgioThemeFilterButton): table[]
  local btn = Theme.Button.Create(parent, { text = opts.text(), icon = "filter", iconSize = FILTER_ICON, height = opts.height })

  local badge = _G.CreateFrame("Frame", nil, btn)
  badge:SetHeight(FILTER_BADGE_H)
  Theme.Paint(badge, "badge.acc", {})
  local badgeText = Theme.CreateText(badge, "header", "acc")
  badgeText:SetPoint("CENTER", badge, "CENTER", 0, -1)
  btn._badge, btn._badgeText = badge, badgeText

  function btn:ChangedCount()
    local count = 0
    for i = 1, #groups do
      if groups[i].changed() then
        count = count + 1
      end
    end
    return count
  end

  --- Reads the groups again: the text, the badge and the width.
  function btn:Refresh()
    local count = self:ChangedCount()
    self._twPinnedWidth = nil
    self._label:SetText(opts.text())
    local width = 2 * FILTER_PAD + FILTER_ICON + FILTER_GAP + (Theme.MeasureText(self._label) or 0)
    badge:SetShown(count > 0)
    if count > 0 then
      badgeText:SetText(tostring(count))
      local badgeW = (Theme.MeasureText(badgeText) or 0) + 2 * FILTER_BADGE_PAD
      badge:SetWidth(badgeW)
      width = width + FILTER_GAP + badgeW
    end
    width = math.ceil(width)
    self._twPinnedWidth = width
    self:SetWidth(width)
    self._icon:ClearAllPoints()
    self._icon:SetPoint("LEFT", self, "LEFT", FILTER_PAD, 0)
    badge:ClearAllPoints()
    badge:SetPoint("RIGHT", self, "RIGHT", -FILTER_PAD, 0)
  end

  function btn:MenuItems()
    local items = {}
    for i = 1, #groups do
      local group = groups[i]
      if i > 1 then
        items[#items + 1] = "-"
      end
      items[#items + 1] = { header = group.label() }
      for j = 1, #group.options do
        local option = group.options[j]
        items[#items + 1] = {
          label = option.label(),
          active = group.isOn(option.id) == true,
          onClick = function()
            group.choose(option.id)
            self:Refresh()
            Agio.Log("debug", "theme", "filter.changed", "Filter changed", { changed = self:ChangedCount() })
            if group.multi then
              Theme.Menu.Show(self, self:MenuItems())
            end
          end,
        }
      end
    end
    return items
  end

  btn:SetScript("OnClick", function(self)
    Theme.Menu.Show(self, self:MenuItems())
  end)
  btn:HookScript("OnEnter", function(self)
    local parts = {}
    for i = 1, #groups do
      parts[i] = groups[i].label() .. ": " .. groups[i].summary()
    end
    Theme.Tooltip.Show(self, table.concat(parts, " · "))
  end)
  btn:HookScript("OnLeave", function()
    Theme.Tooltip.Hide()
  end)
  if Theme.OnFontsChanged then
    Theme.OnFontsChanged(function()
      btn:Refresh()
    end)
  end
  btn:Refresh()
  return btn
end
