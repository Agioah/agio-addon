-- Button and icon button components for Agio.Theme (SPEC §5.3).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Button = {}
Theme.Button = Button

---@class AgioThemeIconButton: Button
---@field _iconName string
---@field _icon Texture
---@field _hover boolean|nil
---@field _agioClose boolean|nil
---@field Restyle fun(self: AgioThemeIconButton)

---@class AgioThemeComponentButton: AgioThemeButton
---@field _variant string
---@field _role string
---@field _label FontString
---@field _hover boolean|nil
---@field _active boolean|nil
---@field _minWidth number
---@field _twFitWidth number|nil the last width FitButton gave; a layout width set later is kept on replay
---@field _icon Texture|nil the icon texture, created by the first SetIcon
---@field _iconName string|nil the prototype icon name (Theme.Icons)
---@field _iconSize number|nil the icon's side in px
---@field _iconHidden boolean|nil true when the icon is temporarily hidden (e.g. compact layout)
---@field _labelHidden boolean|nil true when SetLabelShown hid the label: the icon alone, centred
---@field Restyle fun(self: AgioThemeComponentButton)
---@field Fit fun(self: AgioThemeComponentButton)
---@field SetIcon fun(self: AgioThemeComponentButton, name: string)
---@field SetIconShown fun(self: AgioThemeComponentButton, shown: boolean)
---@field SetLabelShown fun(self: AgioThemeComponentButton, shown: boolean)

-- Prototype `.bt`: a regular-weight label (body), the primary button semibold (button_on). `.bt.sm` is 12 px.
local function FontRoleOf(variant)
  if variant == "small" then
    return "button_small"
  end
  return (variant == "primary") and "button_on" or "body"
end

---@param btn AgioThemeComponentButton
local function RestyleButton(btn)
  local variant = btn._variant or "default"
  local role = btn._role or (variant == "default" and "button" or ("button." .. variant))
  local disabled = btn.IsEnabled and not btn:IsEnabled()
  Theme.Paint(btn, role, { hover = btn._hover, active = btn._active, disabled = disabled })
  local fontRole = FontRoleOf(variant)
  local textToken = "text"
  if role == "tab" then
    -- Prototype .ft .tab: 13 px regular text, dim at rest, text on hover and the accent on the active tab.
    fontRole = "tab"
    textToken = btn._active and "acc" or (btn._hover and "text" or "dim")
    if disabled then
      textToken = "muted"
    end
  else
    if variant == "primary" then
      textToken = "btpt"
    elseif variant == "danger" then
      textToken = "bad"
    elseif variant == "good" then
      textToken = "good"
    end
    if btn._active and (variant == "default" or variant == "ghost") then
      textToken = "acc"
    end
    if role == "chip" then
      textToken = (btn._active or btn._hover) and "text" or "dim"
    end
    if role == "seg" then
      -- Prototype .sg button.on: the active option is filled with the accent and carries the dark text (on hover too).
      fontRole = btn._active and (variant == "small" and "button_small_on" or "button_on") or fontRole
      textToken = btn._active and "on" or (btn._hover and "text" or "dim")
    end
    if disabled then
      textToken = "muted"
    end
  end
  Theme.Text.Apply(btn._label, fontRole, textToken)
  if btn._variant == "primary" then
    local r, g, b, a = Theme.Get("btpt")
    btn._label:SetTextColor(r, g, b, a or 1)
  elseif variant == "danger" or variant == "good" then
    local r, g, b, a = Theme.Get(variant == "danger" and "bad" or "good")
    btn._label:SetTextColor(r, g, b, a or 1)
  end
  -- The icon takes the colour of the label, and is drawn again after every theme change (Icons.Bind).
  if type(btn._icon) == "table" and Theme.Icons and Theme.Icons.Bind then
    Theme.Icons.Bind(btn._icon, btn._iconName, textToken)
  end
end

-- Every labelled button of the component, re-measured on a font change (the width follows the text scale).
local fitted = setmetatable({}, { __mode = "k" })
local fitHooked = false

local ICON_GAP = 6 -- prototype `.bt` gap between an icon and its label
local FIT_WIDTH_TOLERANCE = 0.01 -- float noise allowed when comparing the present width with the fitted one

--- Places the icon and the label of a button with an icon: the pair is centred in the width `w` (icon, gap, label).
---@param btn AgioThemeComponentButton
---@param w number the button's width
local function LayoutContent(btn, w)
  if type(btn._icon) ~= "table" then
    return
  end
  if btn._labelHidden then
    -- The icon alone, centred in the button. The label stays hidden: a text change only changes its text.
    if btn._label.Hide then btn._label:Hide() end
    if btn._icon.Show then btn._icon:Show() end
    btn._icon:ClearAllPoints()
    btn._icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    return
  end
  if btn._iconHidden then
    if btn._icon.Hide then btn._icon:Hide() end
    btn._label:ClearAllPoints()
    btn._label:SetPoint("CENTER", btn, "CENTER", 0, Theme.Text.MiddleY(FontRoleOf(btn._variant)))
    btn._label:SetJustifyH("CENTER")
    return
  end
  if btn._icon.Show then btn._icon:Show() end
  local textW = Theme.MeasureText(btn._label, 0) or 0
  local x = math.max(0, ((w or 0) - ((tonumber(btn._iconSize) or 0) + ICON_GAP + textW)) / 2)
  btn._icon:ClearAllPoints()
  btn._icon:SetPoint("LEFT", btn, "LEFT", x, 0)
  btn._label:ClearAllPoints()
  btn._label:SetPoint("LEFT", btn._icon, "RIGHT", ICON_GAP, Theme.Text.MiddleY(FontRoleOf(btn._variant)))
  btn._label:SetJustifyH("LEFT")
end

--- Sizes a button to its label (measured, plus its padding, plus its icon), never narrower than its minimum.
---@param btn AgioThemeComponentButton
local function FitButton(btn)
  local w
  local pinned = btn._twPinnedWidth
  if pinned then
    w = pinned
  else
    -- Only what is visible counts: the label unless hidden, the icon when shown (always shown with the label hidden).
    local labelShown = not btn._labelHidden
    local iconShown = type(btn._icon) == "table" and (btn._labelHidden or not btn._iconHidden)
    local textW = labelShown and (Theme.MeasureText(btn._label, 0) or 0) or 0
    local iconSize = tonumber(btn._iconSize) or 0
    local contentW
    if iconShown and labelShown then
      contentW = iconSize + ICON_GAP + textW
    elseif iconShown then
      contentW = iconSize
    else
      contentW = textW
    end
    -- The prototype's side padding (9 or 14 px) and its 1 px edge, on both sides. A tab has no edge.
    local pad = btn._variant == "small" and 20 or (btn._role == "tab" and 28 or 30)
    w = math.max(btn._minWidth or 56, contentW + pad)
  end
  btn._twFitWidth = w
  btn:SetWidth(w)
  LayoutContent(btn, w)
end

--- Refits a button after a text replay only when its present width is still the one FitButton gave last. A width a layout
--- set afterwards is kept, and only the content is placed again in that width.
---@param btn AgioThemeComponentButton
local function RefitAfterReplay(btn)
  local present = type(btn.GetWidth) == "function" and btn:GetWidth() or nil
  local fittedWidth = btn._twFitWidth
  if type(present) == "number" and type(fittedWidth) == "number" and math.abs(present - fittedWidth) > FIT_WIDTH_TOLERANCE then
    LayoutContent(btn, present)
  else
    FitButton(btn)
  end
end

--- Gives a button its icon (a prototype glyph by name, drawn before the label and tinted like it).
---@param btn AgioThemeComponentButton
---@param name string the icon name (Theme.Icons)
---@param size number the icon's side in px
local function AttachIcon(btn, name, size)
  if not btn._icon then
    btn._icon = btn:CreateTexture(nil, "ARTWORK")
    btn._iconSize = size
    btn._icon:SetSize(size, size)
  end
  btn._iconName = name
  if btn.Restyle then
    btn:Restyle()
  end
  FitButton(btn)
end

---@param btn AgioThemeComponentButton
local function TrackFit(btn)
  fitted[btn] = true
  if fitHooked then
    return
  end
  fitHooked = true
  if Theme.Text and Theme.Text.OnFontsChanged then
    Theme.Text.OnFontsChanged(function()
      for b in pairs(fitted) do
        if b._label then
          FitButton(b)
        end
      end
    end)
  end
end

--- Creates a prototype button.
---@param parent Frame
---@param opts table|nil { text, variant ("default"|"primary"|"danger"|"good"|"ghost"|"small"), width, height, minWidth, onClick, tooltip, disabled, role, icon (a Theme.Icons name drawn before the label), iconSize }
---@return AgioThemeComponentButton
function Button.Create(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local variant = opts.variant or "default"
  local role = opts.role or (variant == "default" and "button" or ("button." .. variant))
  if role == "button.ghost" or role == "button.small" or role == "tab" then
    -- keep the role names of the painter
  elseif variant == "ghost" then
    role = "button.ghost"
  end
  local h = tonumber(opts.height) or (variant == "small" and 24 or 30)
  local btn = _G.CreateFrame("Button", nil, parent) --[[@as AgioThemeComponentButton]]
  btn:SetHeight(h)
  btn._variant = variant
  btn._role = role
  btn._labelHidden = false -- SetLabelShown: the label is shown until a caller hides it
  btn._minWidth = tonumber(opts.width) or tonumber(opts.minWidth) or 56
  btn._label = Theme.CreateText(btn, "button", "text")
  btn._label:SetPoint("CENTER", btn, "CENTER", 0, Theme.Text.MiddleY(FontRoleOf(variant)))
  btn._label:SetJustifyH("CENTER")
  -- Any label change (a component call or a window setting the text directly) refits the button.
  local setLabelText = btn._label.SetText
  function btn._label:SetText(value)
    ---@cast self AgioThemeFontString
    setLabelText(self, value)
    if not self._twComposing then
      FitButton(btn)
    elseif self._twReplay then
      RefitAfterReplay(btn)
    end
  end
  TrackFit(btn)
  if opts.text ~= nil then
    btn._label:SetText(tostring(opts.text))
  end

  function btn:Restyle()
    RestyleButton(self)
  end

  function btn:Fit()
    FitButton(self)
  end

  function btn:SetText(value)
    local shown = tostring(value or "")
    self._label:SetText(shown)
  end

  function btn:GetText()
    return self._label:GetText() or ""
  end

  --- Sets the icon of the button by its prototype name (the icon is created on the first call).
  ---@param name string
  function btn:SetIcon(name)
    if type(name) ~= "string" or name == "" then
      return
    end
    AttachIcon(self, name, self._iconSize or (variant == "small" and 12 or 14))
  end

  --- Shows or hides the button's icon and re-centres the label accordingly.
  ---@param shown boolean
  function btn:SetIconShown(shown)
    local hidden = not shown
    if self._iconHidden == hidden then
      return
    end
    self._iconHidden = hidden
    LayoutContent(self, self:GetWidth() or 0)
  end

  --- Shows or hides the button's label. With the label hidden the icon is drawn alone, centred, and stays shown
  --- even when SetIconShown(false) was called. A button without an icon keeps its label (logged).
  ---@param shown boolean
  function btn:SetLabelShown(shown)
    local hidden = not shown
    if (self._labelHidden == true) == hidden then
      return
    end
    if hidden and type(self._icon) ~= "table" then
      Agio.Log("warn", "theme", "button.label_hidden_without_icon", "A button without an icon keeps its label", {
        variant = self._variant, role = self._role,
      })
      return
    end
    self._labelHidden = hidden
    if not hidden and self._label.Show then
      self._label:Show()
    end
    FitButton(self)
  end

  local origEnable, origDisable = btn.Enable, btn.Disable
  if origEnable then
    btn.Enable = function(self)
      origEnable(self)
      RestyleButton(self)
    end
  end
  if origDisable then
    btn.Disable = function(self)
      origDisable(self)
      RestyleButton(self)
    end
  end

  btn:SetScript("OnEnter", function(self)
    self._hover = true
    RestyleButton(self)
    if type(opts.tooltip) == "string" and opts.tooltip ~= "" then
      Theme.Tooltip.Show(self, opts.tooltip)
    end
  end)
  btn:SetScript("OnLeave", function(self)
    self._hover = false
    RestyleButton(self)
    if type(opts.tooltip) == "string" and opts.tooltip ~= "" then
      Theme.Tooltip.Hide()
    end
  end)
  if type(opts.onClick) == "function" then
    -- Guarded (Agio.Guard): a failure is logged and raised again, the click itself is unchanged. `guard = false` keeps a
    -- click as it was (the switch for a button whose click must not run inside a guard).
    local handler = opts.guard == false and opts.onClick or Agio.Guard("theme.button", "click", opts.onClick)
    btn:SetScript("OnClick", handler)
  end

  if opts.width then
    btn._minWidth = tonumber(opts.width) or btn._minWidth
  end
  -- opts.icon: a prototype icon name drawn before the label (`.bt` with an svg in the prototype).
  if type(opts.icon) == "string" and opts.icon ~= "" then
    AttachIcon(btn, opts.icon, tonumber(opts.iconSize) or (variant == "small" and 12 or 14))
  end
  FitButton(btn)
  if opts.disabled and btn.Disable then
    btn:Disable()
  end
  RestyleButton(btn)
  return btn
end

---@param parent Frame
---@param iconName string
---@param opts table|nil { size, iconSize, token, onClick, tooltip }
---@return AgioThemeIconButton
function Button.CreateIcon(parent, iconName, opts)
  opts = opts or {}
  local btn = _G.CreateFrame("Button", nil, parent) --[[@as AgioThemeIconButton]]
  btn:SetSize(opts.size or 28, opts.size or 28)
  btn._iconName = iconName
  btn._icon = btn:CreateTexture(nil, "ARTWORK")
  btn._icon:SetSize(opts.iconSize or 16, opts.iconSize or 16)
  btn._icon:SetPoint("CENTER")

  function btn:Restyle()
    Theme.Paint(self, "iconbutton", { hover = self._hover })
    Theme.Icon(self._icon, self._iconName, self._hover and "text" or (opts.token or "dim"))
  end

  btn:SetScript("OnEnter", function(self)
    self._hover = true
    self:Restyle()
    if type(opts.tooltip) == "string" and opts.tooltip ~= "" then
      Theme.Tooltip.Show(self, opts.tooltip)
    end
  end)
  btn:SetScript("OnLeave", function(self)
    self._hover = false
    self:Restyle()
    if type(opts.tooltip) == "string" and opts.tooltip ~= "" then
      Theme.Tooltip.Hide()
    end
  end)
  if opts.onClick then
    -- Guarded (Agio.Guard), as the text button: the click is unchanged, a failure is logged and raised again (`guard = false` off).
    local handler = opts.guard == false and opts.onClick or Agio.Guard("theme.button", "click", opts.onClick)
    btn:SetScript("OnClick", handler)
  end

  btn:Restyle()
  return btn
end

---@param parent Frame
---@param onClick function|nil
---@param opts table|nil { size, tooltip }
---@return AgioThemeShellButton
function Button.CreateClose(parent, onClick, opts)
  opts = type(opts) == "table" and opts or {}
  local size = tonumber(opts.size) or 28
  local btn = Button.CreateIcon(parent, "x", {
    size = size,
    iconSize = opts.small and 12 or 16,
    token = "muted",
    onClick = function(self, ...)
      if type(onClick) == "function" then
        return onClick(self, ...)
      end
    end,
    tooltip = opts.tooltip,
  }) --[[@as AgioThemeShellButton]]
  btn._agioClose = true
  return btn
end

---@param parent Frame
---@param onClick function|nil
---@param tooltip string|nil
---@return AgioThemeNativeButton
function Button.CreateNative(parent, onClick, tooltip)
  local btn = Button.CreateIcon(parent, "native", { size = 28, iconSize = 16, token = "muted", onClick = onClick, tooltip = tooltip }) --[[@as AgioThemeNativeButton]]
  btn:SetFrameLevel((parent and parent.GetFrameLevel and parent:GetFrameLevel() or 0) + 2)
  return btn
end

--- A navigation/tab style button (text with an accent underline when active).
---@param parent Frame
---@param text string
---@param width number|nil
---@param height number|nil
---@param onClick function|nil
---@param opts table|nil { position }
---@return AgioThemeComponentButton
function Button.CreateTab(parent, text, width, height, onClick, opts)
  local btn = Button.Create(parent, {
    text = text,
    width = width,
    minWidth = width == nil and 0 or nil,
    height = height or 24,
    onClick = onClick,
    variant = "ghost",
    role = "tab",
  })
  btn._twTabPosition = type(opts) == "table" and opts.position or "top"
  btn:Fit()
  return btn
end

--- Public Theme.CreateButton entry point (opts table only).
---@param parent Frame
---@param opts table
---@return AgioThemeComponentButton
function Theme.CreateButton(parent, opts)
  return Button.Create(parent, opts)
end
