-- Dialog component for Agio.Theme (SPEC §5.3, prototype `#modal`): a flexible dialog with an optional text field, a
-- multiline text area, extra action buttons, a name prompt (Enter confirms, focus and select) and the simple confirm.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Dialog = {}
Theme.Dialog = Dialog

if Agio.Strings and Agio.Strings.Register then
  Agio.Strings.Register("theme", {
    dialog_ok = { es = "Aceptar", en = "Accept" },
    dialog_cancel = { es = "Cancelar", en = "Cancel" },
  })
end

local function T(key)
  if Agio.Strings and Agio.Strings.T then
    return Agio.Strings.T("theme", key)
  end
  return key
end

local DIALOG_NAME = "AgioThemeDialog"
local activeDialog = nil

---@class AgioThemeDialog: Frame
---@field box Frame
---@field title FontString|nil
---@field bodyText FontString|nil
---@field input EditBox|nil
---@field text EditBox|nil
---@field content Frame|nil
---@field okButton Button|nil
---@field cancelButton Button|nil
---@field _closed boolean
---@field GetInput fun(self: AgioThemeDialog): string
---@field GetText fun(self: AgioThemeDialog): string
---@field SetText fun(self: AgioThemeDialog, value: string)
---@field Confirm fun(self: AgioThemeDialog)
---@field Cancel fun(self: AgioThemeDialog)

local function RegisterEscape()
  local special = _G.UISpecialFrames
  if type(special) ~= "table" then
    return
  end
  for i = 1, #special do
    if special[i] == DIALOG_NAME then
      return
    end
  end
  table.insert(special, DIALOG_NAME)
end

---@class AgioThemeTextArea: EditBox
---@field field Frame the painted box of the area: its height never changes

local TEXT_PAD = 8 -- the text inset of the area, all four sides
local SCROLL_BAR_W = 8 -- the slim bar of Theme.Panels.CreateScrollFrame, reserved at the right of the text
local WHEEL_STEP = 48 -- px a wheel notch scrolls

--- The multi-line text area of a dialog. The client sizes a multi-line EditBox to its text and ignores the height it is
--- given, so the box cannot be the EditBox: the painted `field` has the wanted height and never changes, a scroll frame
--- fills it, and the EditBox is the scroll frame's child with the box's width (less the bar). The text is clipped by the
--- box, the wheel scrolls it, the caret stays in view while typing or pasting, the slim bar shows only when the text does
--- not fit, and a click anywhere in the box focuses the text. The placeholder stays at the top. The painted focus follows
--- the focus. Returns the EditBox (the dialog's `text`); its `field` is the box the dialog places.
---@param parent Frame
---@param width number
---@param height number
---@param opts table|nil { placeholder = string|nil, maxLetters = number|nil }
---@return AgioThemeTextArea
local function CreateMultiline(parent, width, height, opts)
  opts = opts or {}
  local field = _G.CreateFrame("Frame", nil, parent)
  field:SetSize(width, height)
  Theme.Paint(field, "field")
  field:EnableMouse(true)

  local sf = Theme.Panels.CreateScrollFrame(field)
  sf:SetAllPoints(field)
  sf:EnableMouse(true)
  local bar = sf.ScrollBar

  local eb = _G.CreateFrame("EditBox", nil, sf) --[[@as AgioThemeTextArea]]
  eb.field = field
  eb:SetAutoFocus(false)
  eb:SetMultiLine(true)
  eb:SetTextInsets(TEXT_PAD, TEXT_PAD, TEXT_PAD, TEXT_PAD)
  eb:SetWidth(width - SCROLL_BAR_W)
  eb:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
  sf:SetScrollChild(eb)
  local maxLetters = tonumber(opts.maxLetters)
  if maxLetters then
    eb:SetMaxLetters(math.floor(maxLetters))
  end
  Theme.Text.Apply(eb, "body", "text")

  -- The scroll position, moved by the wheel, the caret or the bar; the bar follows it.
  local function ScrollTo(v)
    sf._updateScrollRange()
    sf:SetVerticalScroll(v)
    bar:SetValue(sf:GetVerticalScroll())
  end
  local function Wheel(_, delta)
    ScrollTo(sf:GetVerticalScroll() - (tonumber(delta) or 0) * WHEEL_STEP)
  end
  local function FocusText()
    eb:SetFocus()
  end
  for _, frame in ipairs({ field, sf, eb }) do
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", Wheel)
  end
  field:SetScript("OnMouseDown", FocusText)
  sf:SetScript("OnMouseDown", FocusText)

  -- The caret report: keep the caret line inside the box while the player types or pastes (y is the offset below the top
  -- of the text, negative). A text set by the addon does not scroll the box: it opens at its top.
  local hasFocus = false
  eb:SetScript("OnCursorChanged", function(_, _, y, _, h)
    sf._updateScrollRange()
    if not hasFocus then
      return
    end
    local top = -(tonumber(y) or 0)
    local bottom = top + (tonumber(h) or 0)
    local cur = sf:GetVerticalScroll()
    if top < cur then
      ScrollTo(top)
    elseif bottom > cur + height then
      ScrollTo(bottom - height)
    end
  end)

  -- A change of the text re-sizes the child: the scroll is kept within the new range (a shorter text ends the scroll).
  eb:HookScript("OnTextChanged", function()
    ScrollTo(sf:GetVerticalScroll())
  end)

  eb:SetScript("OnEditFocusGained", function()
    hasFocus = true
    Theme.Paint(field, "field", { focus = true })
  end)
  eb:SetScript("OnEditFocusLost", function()
    hasFocus = false
    Theme.Paint(field, "field", { focus = false })
  end)
  eb:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)

  -- The placeholder: a dimmed text on the box, shown while the area is empty (the prototype's textarea placeholder).
  -- It is on the box, not in the scroll child, so it stays at the top.
  if type(opts.placeholder) == "string" and opts.placeholder ~= "" then
    local hint = Theme.Text.Create(field, "dim", 12)
    hint:SetPoint("TOPLEFT", field, "TOPLEFT", TEXT_PAD, -TEXT_PAD)
    hint:SetPoint("TOPRIGHT", field, "TOPRIGHT", -TEXT_PAD, -TEXT_PAD)
    hint:SetJustifyH("LEFT")
    hint:SetText(opts.placeholder)
    local function Sync()
      hint:SetShown(eb:GetText() == "")
    end
    eb:HookScript("OnTextChanged", Sync)
    Sync()
  end
  return eb
end

--- Shows a dialog. Options:
---  title, body (text), width (default 420)
---  input = { value, placeholder, maxLetters } (one-line text field; Enter confirms and Escape cancels)
---  text = { value, height = 220, placeholder = string|nil, maxLetters = number|nil, focus = bool, selectAll = bool }
---    (multiline text area: a box of that height, `dialog.text` is its EditBox; focus opens with the caret in it,
---    selectAll selects the whole text so that Ctrl+C copies it)
---  build = function(content, dialog) (custom content; content is a frame of width - 36 and bodyHeight tall)
---  bodyHeight = number (height of the custom content / body area)
---  actions = { { text, variant, icon, onClick = function(dialog), close = false }, ... }
---  ok = { text, variant, onClick = function(dialog) } | string | false
---  cancel = { text, onClick = function(dialog) } | string | false
---  onOk = function(dialog), onCancel = function(dialog)
---@param opts table
---@return AgioThemeDialog
function Dialog.Show(opts)
  opts = type(opts) == "table" and opts or {}
  if activeDialog then
    activeDialog._closed = true
    activeDialog:Hide()
    activeDialog = nil
  end
  local width = tonumber(opts.width) or 420

  local veil = _G.CreateFrame("Frame", DIALOG_NAME, _G.UIParent) --[[@as AgioThemeDialog]]
  veil:SetAllPoints(_G.UIParent)
  veil:SetFrameStrata("DIALOG")
  veil:EnableMouse(true)
  Theme.Paint(veil, "veil")

  local box = _G.CreateFrame("Frame", nil, veil)
  box:SetWidth(width)
  box:SetPoint("CENTER")
  Theme.Paint(box, "dialog")
  veil.box = box

  local padX = 18
  local contentW = width - padX * 2
  local top = -16

  local titleText = tostring(opts.title or "Agio")
  local title = Theme.CreateText(box, "h2", "text")
  title:SetPoint("TOPLEFT", box, "TOPLEFT", padX, top)
  title:SetWidth(contentW - 30)
  title:SetJustifyH("LEFT")
  title:SetText(titleText)
  veil.title = title
  top = top - 24 - 10

  local height = 16 + 24 + 10 - top - 26

  local bodyText = nil
  if type(opts.body) == "string" and opts.body ~= "" then
    bodyText = Theme.CreateText(box, "body", "dim")
    bodyText:SetWidth(contentW)
    bodyText:SetJustifyH("LEFT")
    bodyText:SetJustifyV("TOP")
    local lines = 1
    local count = 0
    for _ in opts.body:gmatch("\n") do
      lines = lines + 1
    end
    for word in opts.body:gmatch("%S+") do
      count = count + #word + 1
    end
    local perLine = math.max(20, math.floor(contentW / 6))
    local textLines = math.max(lines, math.ceil(count / perLine))
    local bodyH = math.max(18, textLines * 16 + 4)
    bodyText:SetPoint("TOPLEFT", box, "TOPLEFT", padX, top)
    bodyText:SetHeight(bodyH)
    bodyText:SetText(opts.body)
    veil.bodyText = bodyText
    top = top - bodyH - 10
    height = height + bodyH + 10
  end

  local content = nil
  local contentH = tonumber(opts.bodyHeight) or 0
  if type(opts.build) == "function" and contentH > 0 then
    content = _G.CreateFrame("Frame", nil, box)
    content:SetSize(contentW, contentH)
    content:SetPoint("TOPLEFT", box, "TOPLEFT", padX, top)
    veil.content = content
    top = top - contentH - 10
    height = height + contentH + 10
  end

  local input = nil
  if type(opts.input) == "table" then
    input = Theme.Fields.CreateEditBox(box, { width = contentW, height = 28, placeholder = opts.input.placeholder,
      maxLetters = opts.input.maxLetters })
    input:ClearAllPoints()
    input:SetPoint("TOPLEFT", box, "TOPLEFT", padX, top)
    input:SetText(tostring(opts.input.value or ""))
    veil.input = input
    top = top - 28 - 10
    height = height + 28 + 10
  end

  local textArea = nil
  local textH = 0
  if type(opts.text) == "table" then
    textH = tonumber(opts.text.height) or 220
    textArea = CreateMultiline(box, contentW, textH, opts.text)
    textArea.field:SetPoint("TOPLEFT", box, "TOPLEFT", padX, top)
    textArea:SetText(tostring(opts.text.value or ""))
    veil.text = textArea
    top = top - textH - 10
    height = height + textH + 10
  end

  local closed = false
  local function Dismiss(kind, fn)
    if closed then
      return
    end
    closed = true
    veil._closed = true
    if veil.Hide then
      veil:Hide()
    end
    if activeDialog == veil then
      activeDialog = nil
    end
    if not activeDialog and Agio.Tour and Agio.Tour.OnBlockEnded then
      Agio.Tour.OnBlockEnded()
    end
    if type(fn) == "function" then
      fn(veil)
    end
    if kind == "ok" and type(opts.onOk) == "function" then
      opts.onOk(veil)
    elseif kind == "cancel" and type(opts.onCancel) == "function" then
      opts.onCancel(veil)
    end
  end

  local okSpec = opts.ok
  local cancelSpec = opts.cancel
  local hasOk = okSpec ~= false
  local hasCancel = cancelSpec ~= false
  local function SpecText(spec, defaultKey)
    if type(spec) == "string" then
      return spec
    end
    if type(spec) == "table" and spec.text then
      return tostring(spec.text)
    end
    return T(defaultKey)
  end

  local function ConfirmOk()
    local custom = type(okSpec) == "table" and okSpec.onClick or nil
    Dismiss("ok", custom)
  end
  local buttons = {}
  if hasCancel then
    local cancelText = SpecText(cancelSpec, "dialog_cancel")
    local cancelBtn = Theme.Button.Create(box, {
      text = cancelText,
      variant = "default",
      onClick = function()
        local custom = type(cancelSpec) == "table" and cancelSpec.onClick or nil
        Dismiss("cancel", custom)
      end,
    })
    veil.cancelButton = cancelBtn
    buttons[#buttons + 1] = cancelBtn
  end
  if hasOk then
    local okText = SpecText(okSpec, "dialog_ok")
    local okVariant = type(okSpec) == "table" and okSpec.variant or "primary"
    local okBtn = Theme.Button.Create(box, {
      text = okText,
      variant = okVariant,
      onClick = ConfirmOk,
    })
    veil.okButton = okBtn
    buttons[#buttons + 1] = okBtn
  end

  local actions = type(opts.actions) == "table" and opts.actions or {}
  local actionButtons = {}
  for i = 1, #actions do
    local spec = actions[i]
    local btn = Theme.Button.Create(box, {
      text = tostring(spec.text or ""),
      variant = spec.variant or "default",
      onClick = function()
        if type(spec.onClick) == "function" then
          spec.onClick(veil)
        end
        if spec.close ~= false then
          Dismiss("action")
        end
      end,
    })
    actionButtons[i] = btn
  end

  -- Bottom action row: extra actions on the left, Cancelar / primary on the right.
  local actsH = (#buttons > 0 or #actionButtons > 0) and 30 or 0
  height = height + actsH + 16
  if textArea then
    -- The text area fills the dialog down to its buttons (10 px): the space a message dialog leaves there is taken out.
    height = height - 24
  end
  if type(opts.minHeight) == "number" and height < opts.minHeight then
    height = opts.minHeight
  end
  box:SetHeight(height)
  local actsY = -height + 16 + actsH
  local right = contentW
  for i = #buttons, 1, -1 do
    local btn = buttons[i]
    -- Each button sits to the left of the one already placed (the primary action is the rightmost).
    local w = btn:GetWidth() or 80
    btn:ClearAllPoints()
    btn:SetPoint("TOPRIGHT", box, "TOPRIGHT", -padX - (contentW - right), actsY)
    right = right - w - 8
  end
  local x = padX
  for i = 1, #actionButtons do
    local btn = actionButtons[i]
    btn:ClearAllPoints()
    btn:SetPoint("TOPLEFT", box, "TOPLEFT", x, actsY)
    x = x + (btn:GetWidth() or 80) + 8
  end

  -- The close X in the corner cancels.
  local closeBtn = Theme.Button.CreateIcon(box, "x", {
    size = 28,
    iconSize = 14,
    onClick = function()
      Dismiss("cancel")
    end,
  })
  closeBtn:SetPoint("TOPRIGHT", box, "TOPRIGHT", -10, -8)

  function veil:GetInput()
    return input and input:GetText() or ""
  end

  function veil:GetText()
    return textArea and textArea:GetText() or ""
  end

  function veil:SetText(value)
    if textArea then
      textArea:SetText(tostring(value or ""))
    end
  end

  function veil:Confirm()
    if hasOk then
      ConfirmOk()
    end
  end

  function veil:Cancel()
    Dismiss("cancel")
  end

  if input then
    input:SetScript("OnEnterPressed", function()
      if hasOk then
        ConfirmOk()
      end
    end)
    input:SetScript("OnEscapePressed", function()
      Dismiss("cancel")
    end)
  end
  if textArea then
    textArea:SetScript("OnEscapePressed", function()
      Dismiss("cancel")
    end)
  end

  veil._closed = false
  activeDialog = veil
  RegisterEscape()

  if content and type(opts.build) == "function" then
    opts.build(content, veil)
  end

  -- Escape (UISpecialFrames) hides the veil frame directly: treat that as Cancelar.
  veil:SetScript("OnHide", function()
    if not closed then
      closed = true
      veil._closed = true
      if activeDialog == veil then
        activeDialog = nil
      end
      if type(opts.onCancel) == "function" then
        opts.onCancel(veil)
      end
    end
  end)

  if input then
    input:SetFocus()
    if input.HighlightText then
      input:HighlightText()
    end
  elseif textArea and type(opts.text) == "table" and (opts.text.focus == true or opts.text.selectAll == true) then
    -- The text opens with the focus in the area; selectAll selects it whole, so Ctrl+C copies it.
    textArea:SetFocus()
    if opts.text.selectAll == true then
      textArea:HighlightText()
    end
  end
  Theme.Text.OnContainerShown(veil)
  Agio.Log("debug", "theme", "dialog.shown", "Dialog shown", { width = width })
  return veil
end

--- The open dialog frame, or nil when no dialog is shown.
---@return AgioThemeDialog|nil
function Dialog.Active()
  return activeDialog
end

--- Closes the open dialog as a cancel (its onCancel runs). The QA tester calls it so a dialog left open by the player
--- or by an earlier state never appears above a test's window. Returns true when a dialog was open.
---@return boolean closed
function Dialog.CloseActive()
  if not activeDialog then
    return false
  end
  local dlg = activeDialog
  if type(dlg.Cancel) == "function" then
    dlg:Cancel()
  else
    activeDialog = nil
    dlg._closed = true
    if dlg.Hide then
      dlg:Hide()
    end
    if Agio.Tour and Agio.Tour.OnBlockEnded then
      Agio.Tour.OnBlockEnded()
    end
  end
  return true
end

--- A small name prompt: one field with a placeholder, Enter confirms (focus and select on show), Escape cancels. `opts`:
--- title, value, placeholder, maxLetters, ok, cancel, validate = function(value): string|nil, onOk = function(value), onCancel.
---@param opts table
---@return AgioThemeDialog
function Dialog.Prompt(opts)
  opts = type(opts) == "table" and opts or {}
  local dlg = Dialog.Show({
    title = opts.title,
    width = opts.width or 420,
    input = { value = opts.value or "", placeholder = opts.placeholder or "", maxLetters = opts.maxLetters },
    ok = opts.ok,
    cancel = opts.cancel,
    onOk = function(d)
      local value = d:GetInput()
      local trimmed = (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
      if type(opts.validate) == "function" then
        local err = opts.validate(trimmed)
        if err then
          if Agio.Kit and Agio.Kit.Notify then
            Agio.Kit.Notify(tostring(err), "warn")
          end
          return
        end
      end
      if type(opts.onOk) == "function" then
        opts.onOk(trimmed)
      end
    end,
    onCancel = opts.onCancel,
  })
  return dlg
end

--- Simple confirmation, kept for the callers that only need a title, a body and a callback.
---@param title string
---@param body string
---@param onConfirm fun()|nil
---@return AgioThemeDialog
function Dialog.Confirm(title, body, onConfirm)
  return Dialog.Show({
    title = title,
    body = body,
    onOk = function()
      if onConfirm then
        onConfirm()
      end
    end,
  })
end
