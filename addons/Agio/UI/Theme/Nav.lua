-- Three navigation renderers for Agio.Theme.Window (tabs, side, rail) (SPEC §9, prototype `navHtml()`).
-- Sections: { id, label, short, rail, icon, group, count (number or function), tooltip }. Side mode shows group headers,
-- icons and counts; rail mode shows the icon and the short label, with the full label as tooltip; tabs mode shows labels.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Nav = {}
Theme.Nav = Nav

--- Writes a section label: a text, or a function that returns it in the UI language (it runs again on a language change).
---@param fs FontString
---@param label string|fun(): string
---@param upper boolean|nil
local function SetLabel(fs, label, upper)
  -- A plain string from a translation call is read from its source, so it follows a change of language too.
  local source = (type(label) == "string" and Agio.Strings and Agio.Strings.Live) and Agio.Strings.Live(label) or label
  Theme.Text.SetComposed(fs, function()
    local text = type(source) == "function" and source() or tostring(source or "")
    return upper and Theme.Text.Upper(text) or text
  end)
end

local function ToStringLabel(label)
  if type(label) == "function" then
    return tostring(label() or "")
  end
  return tostring(label or "")
end

local function CountOf(sec)
  local c = sec.count
  if type(c) == "function" then
    c = c()
  end
  if c == nil then
    return nil
  end
  return tostring(c)
end

-- One section button of the bar: its label, its icon and, in the side bar, its count.
---@class AgioThemeNavButton: Button
---@field _label FontString
---@field _icon Texture|nil
---@field _count FontString|nil
---@field _tooltip string|nil

local function EnsureButton(bar)
  local btn = _G.CreateFrame("Button", nil, bar) --[[@as AgioThemeNavButton]]
  btn._label = Theme.CreateText(btn, "button", "dim")
  btn._icon = btn:CreateTexture(nil, "ARTWORK")
  btn._icon:SetSize(18, 18)
  btn._icon:Hide()
  btn._count = Theme.CreateText(btn, "body", "muted")
  btn._count:Hide()
  return btn
end

local function ShowTooltip(anchor, text)
  local tip = _G.GameTooltip
  if tip and type(tip.SetOwner) == "function" and type(tip.SetText) == "function" and type(text) == "string" and text ~= "" then
    tip:SetOwner(anchor, "ANCHOR_RIGHT")
    tip:SetText(text)
    if tip.Show then
      tip:Show()
    end
  end
end

local function HideTooltip()
  local tip = _G.GameTooltip
  if tip and type(tip.Hide) == "function" then
    tip:Hide()
  end
end

---@param parent table the window frame (`footer` is the frame of its status line, when it has one)
---@param sections table[]
---@param mode string "tabs"|"side"|"rail"
---@param activeId string|nil
---@param onSelect fun(id: string)
---@return AgioThemeNavBar
function Nav.Create(parent, sections, mode, activeId, onSelect)
  -- The navigation bar: its section buttons, its group headers, its mode, its sections and its active section.
  ---@class AgioThemeNavBar: Frame
  ---@field _buttons AgioThemeNavButton[]
  ---@field _headers FontString[]
  ---@field _mode string
  ---@field _sections table[]
  ---@field _activeId string|nil
  ---@field _onSelect fun(id: string)|nil
  ---@field Layout fun(self: AgioThemeNavBar)
  ---@field Refresh fun(self: AgioThemeNavBar)
  ---@field SetMode fun(self: AgioThemeNavBar, modeName: string)
  ---@field SetActive fun(self: AgioThemeNavBar, id: string)
  local bar = _G.CreateFrame("Frame", nil, parent)
  bar._buttons = {}
  bar._headers = {}
  bar._mode = mode
  bar._sections = sections or {}
  bar._activeId = activeId or (sections and sections[1] and sections[1].id) or nil
  bar._onSelect = onSelect

  local function EnsureHeader(index)
    local fs = bar._headers[index]
    if not fs then
      fs = Theme.CreateText(bar, "header", "muted")
      bar._headers[index] = fs
    end
    return fs
  end

  function bar:Layout()
    local m = self._mode or "tabs"
    for i = 1, #self._buttons do
      self._buttons[i]:Hide()
    end
    for i = 1, #self._headers do
      self._headers[i]:Hide()
    end
    self:SetScript("OnMouseDown", nil)
    if m == "tabs" then
      Theme.Paint(self, "nav.tabs")
      self:ClearAllPoints()
      self:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 1, 1)
      self:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -1, 1)
      self:SetHeight(38)
      -- Prototype .ft .tab: 37 px buttons under the 1 px footer rule, 14 px side padding, 2 px gap, body font.
      local x = 10
      for i = 1, #self._sections do
        local sec = self._sections[i]
        local btn = self._buttons[i]
        if not btn then
          btn = EnsureButton(self)
          self._buttons[i] = btn
        end
        btn:Show()
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", self, "TOPLEFT", x, -1)
        btn._icon:Hide()
        btn._count:Hide()
        btn._label:ClearAllPoints()
        btn._label:SetPoint("CENTER", btn, "CENTER", 0, Theme.Text.MiddleY("tab"))
        btn._label:SetJustifyH("CENTER")
        SetLabel(btn._label, sec.label)
        local isOn = (sec.id == self._activeId)
        Theme.Text.Apply(btn._label, "tab", isOn and "acc" or "dim")
        local textW = Theme.MeasureText(btn._label) or 0
        btn._label:SetWidth(math.max(1, textW))
        local w = textW + 28
        btn:SetSize(w, 37)
        Theme.Paint(btn, "tab", { active = isOn })
        btn:SetScript("OnEnter", function()
          if sec.id ~= self._activeId then
            Theme.Text.Apply(btn._label, "tab", "text")
          end
        end)
        btn:SetScript("OnLeave", function()
          if sec.id ~= self._activeId then
            Theme.Text.Apply(btn._label, "tab", "dim")
          end
        end)
        btn:SetScript("OnClick", function()
          self._activeId = sec.id
          self:Layout()
          if self._onSelect then
            self._onSelect(sec.id)
          end
        end)
        x = x + w + 2
      end
    elseif m == "side" then
      Theme.Paint(self, "nav.side")
      self:ClearAllPoints()
      self:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -Theme.TitleBar.Bottom())
      self:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 1, parent.footer and 39 or 1)
      self:SetWidth(196)
      local y = -10
      local group = nil
      local headerCount = 0
      for i = 1, #self._sections do
        local sec = self._sections[i]
        -- A title can be a function, one per section: the groups are compared by their text.
        local title = sec.group ~= nil and ToStringLabel(sec.group) or nil
        if title ~= nil and title ~= group then
          group = title
          headerCount = headerCount + 1
          local fs = EnsureHeader(headerCount)
          fs:Show()
          fs:ClearAllPoints()
          -- Prototype .snav .g: an 11 px line (15.4 px) with 12 px above, 4 px below and the 2 px gap of the list.
          fs:SetPoint("TOPLEFT", self, "TOPLEFT", 18, y - 14)
          SetLabel(fs, sec.group)
          y = y - 33.4
        end
        local btn = self._buttons[i]
        if not btn then
          btn = EnsureButton(self)
          self._buttons[i] = btn
        end
        btn:Show()
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", self, "TOPLEFT", 8, y)
        btn:SetSize(180, 34)
        btn._icon:ClearAllPoints()
        btn._icon:SetSize(16, 16)
        btn._icon:SetPoint("LEFT", btn, "LEFT", 10, 0)
        btn._icon:Show()
        Theme.Icon(btn._icon, sec.icon or "dot", sec.id == self._activeId and "acc" or "dim")
        btn._label:ClearAllPoints()
        btn._label:SetPoint("LEFT", btn, "LEFT", 35, Theme.Text.MiddleY("body"))
        btn._label:SetJustifyH("LEFT")
        SetLabel(btn._label, sec.label)
        btn._label:SetWidth(math.max(1, Theme.MeasureText(btn._label) or 0))
        local count = CountOf(sec)
        if count then
          btn._count:Show()
          btn._count:ClearAllPoints()
          btn._count:SetPoint("RIGHT", btn, "RIGHT", -10, Theme.Text.MiddleY("body"))
          btn._count:SetJustifyH("RIGHT")
          btn._count:SetText(count)
        else
          btn._count:Hide()
        end
        local isOn = (sec.id == self._activeId)
        Theme.Paint(btn, "nav.item", { active = isOn })
        -- Prototype .snav button.on: the accent, bold.
        Theme.Text.Apply(btn._label, isOn and "button" or "body", isOn and "acc" or "dim")
        btn._label:SetWidth(math.max(1, Theme.MeasureText(btn._label) or 0))
        btn:SetScript("OnEnter", nil)
        btn:SetScript("OnLeave", nil)
        btn:SetScript("OnClick", function()
          self._activeId = sec.id
          self:Layout()
          if self._onSelect then
            self._onSelect(sec.id)
          end
        end)
        y = y - 36
      end
    elseif m == "rail" then
      Theme.Paint(self, "nav.rail")
      self:ClearAllPoints()
      self:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -Theme.TitleBar.Bottom())
      self:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 1, parent.footer and 39 or 1)
      self:SetWidth(72)
      local y = -6
      for i = 1, #self._sections do
        local sec = self._sections[i]
        local btn = self._buttons[i]
        if not btn then
          btn = EnsureButton(self)
          self._buttons[i] = btn
        end
        btn:Show()
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", self, "TOPLEFT", 0, y)
        btn:SetSize(71, 56)
        btn._count:Hide()
        btn._icon:ClearAllPoints()
        btn._icon:SetSize(18, 18)
        btn._icon:SetPoint("TOP", btn, "TOP", 0, -10)
        btn._icon:Show()
        btn._label:ClearAllPoints()
        btn._label:SetPoint("BOTTOM", btn, "BOTTOM", 0, 12)
        btn._label:SetWidth(64)
        btn._label:SetJustifyH("CENTER")
        local railKey = sec.rail or sec.short or sec.label
        SetLabel(btn._label, railKey, true)
        local isOn = (sec.id == self._activeId)
        Theme.Paint(btn, "nav.item", { active = isOn, rail = true })
        Theme.Icon(btn._icon, sec.icon or "dot", isOn and "acc" or "muted")
        Theme.Text.Apply(btn._label, "rail", isOn and "acc" or "muted")
        local tip = ToStringLabel(sec.tooltip or sec.label)
        btn._tooltip = tip
        btn:SetScript("OnEnter", function(selfBtn)
          ShowTooltip(selfBtn, selfBtn._tooltip or tip)
        end)
        btn:SetScript("OnLeave", function()
          HideTooltip()
        end)
        btn:SetScript("OnClick", function()
          self._activeId = sec.id
          self:Layout()
          if self._onSelect then
            self._onSelect(sec.id)
          end
        end)
        y = y - 56
      end
    end
  end

  function bar:Refresh()
    self:Layout()
  end

  function bar:SetMode(modeName)
    self._mode = modeName
    self:Layout()
  end

  function bar:SetActive(id)
    self._activeId = id
    self:Layout()
  end

  --- The button of a section id, or nil when the bar has none of it. Its frame is where a flight lands (SaleMotion, #256).
  ---@param id string
  ---@return AgioThemeNavButton|nil
  function bar:ButtonFor(id)
    for i = 1, #self._sections do
      if self._sections[i].id == id then
        return self._buttons[i]
      end
    end
    return nil
  end

  bar:Layout()
  return bar
end
