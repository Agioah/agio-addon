-- Field, search box and g/s/c money input components for Agio.Theme (SPEC §5.3, D11).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Fields = {}
Theme.Fields = Fields

if Agio.Strings and Agio.Strings.Register then
  Agio.Strings.Register("theme", {
    search_placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
    search_tip = {
      es = "Busca por parte del nombre. Separa varias búsquedas con ;",
      en = "Search part of the name. Separate several searches with ;",
    },
  })
end

local SEARCH_H = 30
local SEARCH_ICON = 16
local SEARCH_PAD = 11 -- the prototype's 10 px padding and 1 px edge
local SEARCH_GAP = 8

---@class AgioThemeEditBox: EditBox
---@field _placeholder FontString|nil
---@field _twHint FontString|nil
---@field _twMax number|nil the most a numeric box holds (Fields.CreateEditBox)

---@class AgioThemeIconOnlyButton: Button
---@field _icon Texture

---@class AgioThemeSearchBox: EditBox
---@field searchIcon Texture
---@field clearButton AgioThemeIconOnlyButton
---@field Instructions FontString
---@field placeholder FontString
---@field _twPlaceholder string|nil
---@field _twSubmit fun(eb: EditBox)[]
---@field _twSearchTip string|nil

---@class AgioThemeMoneyInput: Frame
---@field gold AgioThemeEditBox
---@field silver AgioThemeEditBox
---@field copper AgioThemeEditBox
---@field GetCopper fun(self: AgioThemeMoneyInput): number
---@field SetCopper fun(self: AgioThemeMoneyInput, copper: number)
---@field SetPartWidths fun(self: AgioThemeMoneyInput, goldW: number, partW: number)

-- The most a numeric box holds: its typed digits, without leading zeros, never above maxValue. The text is rewritten
-- when it differs (a paste of 0212391293 into a box of 40 shows 40), the caret keeps its digits, and an empty box stays
-- empty while it is typed. Returns the value (0 when the text has no digit).
---@param eb EditBox
---@param maxValue number
---@return number value
local function FitNumericBox(eb, maxValue)
  local text = eb:GetText() or ""
  local digits = text:gsub("%D", "")
  if digits == "" then
    if text ~= "" then
      eb:SetText("")
    end
    return 0
  end
  local value = math.floor(math.min(tonumber(digits) or 0, maxValue))
  local shown = tostring(value)
  if shown ~= text then
    local caret = eb:GetCursorPosition()
    caret = math.min(type(caret) == "number" and caret or #text, #text)
    eb:SetText(shown)
    eb:SetCursorPosition(ns.Money.CaretAfterDigits(shown, ns.Money.CountDigits(text:sub(caret + 1))))
  end
  return value
end

-- The value a numeric box holds now, read without rewriting it.
---@param eb EditBox
---@param maxValue number
---@return number
local function ReadNumericBox(eb, maxValue)
  local digits = (eb:GetText() or ""):gsub("%D", "")
  return math.floor(math.min(tonumber(digits) or 0, maxValue))
end

--- An EditBox painted as a field, with an optional placeholder text. opts.numeric makes it digits only; opts.max (with
--- numeric) is the most it holds: a typed or pasted value above it is shown at the maximum at once (no notification).
---@param parent Frame
---@param opts table|nil { width, height, placeholder, numeric, max, maxLetters }
---@return AgioThemeEditBox
function Fields.CreateEditBox(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local eb = _G.CreateFrame("EditBox", nil, parent) --[[@as AgioThemeEditBox]]
  eb:SetSize(opts.width or 180, opts.height or SEARCH_H)
  eb:SetAutoFocus(false)
  eb:SetTextInsets(11, 9, 0, 0)
  if opts.numeric then
    eb:SetNumeric(true)
    eb._twMax = tonumber(opts.max) or ns.Money.MAX_COPPER
    eb:HookScript("OnTextChanged", function(self, userInput)
      if userInput then
        FitNumericBox(self, self._twMax)
      end
    end)
  end
  if opts.maxLetters then
    eb:SetMaxLetters(opts.maxLetters)
  end
  Theme.Text.Apply(eb, "body", "text")
  Theme.Paint(eb, "field")

  eb:SetScript("OnEditFocusGained", function(self)
    Theme.Paint(self, "field", { focus = true })
  end)
  eb:SetScript("OnEditFocusLost", function(self)
    Theme.Paint(self, "field", { focus = false })
  end)
  eb:HookScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)

  if type(opts.placeholder) == "string" and opts.placeholder ~= "" then
    local hint = Theme.CreateText(eb, "body", "muted")
    hint:SetPoint("LEFT", eb, "LEFT", 11, Theme.Text.MiddleY("body"))
    hint:SetPoint("RIGHT", eb, "RIGHT", -9, Theme.Text.MiddleY("body"))
    hint:SetJustifyH("LEFT")
    hint:SetText(opts.placeholder)
    eb._placeholder = hint
    eb._twHint = hint
    local function Sync(self)
      hint:SetShown((self:GetText() or "") == "")
    end
    eb:HookScript("OnTextChanged", function(self)
      Sync(self)
    end)
    Sync(eb)
  end
  return eb
end

--- A search box component: an EditBox painted as the prototype search field, with its magnifier icon, clear button,
--- placeholder and submit handlers.
---@param parent Frame
---@param opts table|nil { width, height, placeholder, tip, onChange }
---@return AgioThemeSearchBox
function Fields.CreateSearchBox(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local height = tonumber(opts.height) or SEARCH_H
  local eb = _G.CreateFrame("EditBox", nil, parent) --[[@as AgioThemeSearchBox]]
  eb:SetHeight(height)
  if type(opts.width) == "number" then
    eb:SetWidth(opts.width)
  end
  eb:SetAutoFocus(false)
  eb:SetTextInsets(SEARCH_PAD + SEARCH_ICON + SEARCH_GAP, 24, 0, 0)
  Theme.Text.Apply(eb, "body", "text")
  Theme.Paint(eb, "search")

  local icon = eb:CreateTexture(nil, "ARTWORK")
  icon:SetSize(SEARCH_ICON, SEARCH_ICON)
  icon:SetPoint("LEFT", eb, "LEFT", SEARCH_PAD, 0)
  Theme.Icon(icon, "search", "muted")
  eb.searchIcon = icon

  local clear = _G.CreateFrame("Button", nil, eb) --[[@as AgioThemeIconOnlyButton]]
  clear:SetSize(16, 16)
  clear:SetPoint("RIGHT", eb, "RIGHT", -6, 0)
  clear._icon = clear:CreateTexture(nil, "ARTWORK")
  clear._icon:SetSize(10, 10)
  clear._icon:SetPoint("CENTER")
  Theme.Icon(clear._icon, "x", "muted")
  clear:Hide()
  eb.clearButton = clear

  local placeholder = tostring(opts.placeholder or "")
  if placeholder == "" then
    placeholder = Agio.Strings and Agio.Strings.T("theme", "search_placeholder") or ""
  end
  local hint = Theme.CreateText(eb, "body", "muted")
  hint:SetPoint("LEFT", eb, "LEFT", SEARCH_PAD + SEARCH_ICON + SEARCH_GAP, Theme.Text.MiddleY("body"))
  hint:SetPoint("RIGHT", eb, "RIGHT", -11, Theme.Text.MiddleY("body"))
  hint:SetJustifyH("LEFT")
  hint:SetText(placeholder)
  hint:SetWordWrap(false)
  eb.Instructions = hint
  eb.placeholder = hint
  eb._twPlaceholder = placeholder
  eb._twSubmit = {}

  local function Sync(self)
    local empty = (self:GetText() or "") == ""
    local current = tostring(eb._twPlaceholder or placeholder)
    if empty then
      hint:SetText(current)
    end
    if hint.SetShown then
      hint:SetShown(empty)
    else
      hint:SetText(empty and current or "")
    end
    if clear.SetShown then
      clear:SetShown(not empty)
    end
  end

  eb:HookScript("OnTextChanged", function(self, userInput)
    Sync(self)
    if type(opts.onChange) == "function" then
      opts.onChange(self:GetText() or "")
    end
  end)
  eb:HookScript("OnEnterPressed", function(self)
    Fields.SubmitSearch(self)
  end)
  eb:HookScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  eb:SetScript("OnEditFocusGained", function()
    Theme.Paint(eb, "search", { focus = true })
  end)
  eb:SetScript("OnEditFocusLost", function()
    Theme.Paint(eb, "search", { focus = false })
  end)

  clear:SetScript("OnClick", function()
    eb:SetText("")
    eb:ClearFocus()
    Sync(eb)
    Fields.SubmitSearch(eb)
  end)

  if type(opts.tip) == "string" and opts.tip ~= "" then
    eb._twSearchTip = opts.tip
    eb:HookScript("OnEnter", function(self)
      local tt = _G.GameTooltip
      if tt and type(tt.SetOwner) == "function" and type(tt.SetText) == "function" then
        tt:SetOwner(self, "ANCHOR_TOP")
        tt:SetText(opts.tip)
        if tt.Show then tt:Show() end
      end
    end)
    eb:HookScript("OnLeave", function()
      local tt = _G.GameTooltip
      if tt and type(tt.Hide) == "function" then tt:Hide() end
    end)
  end

  Sync(eb)
  return eb
end

--- Registers a submit handler for a search box (Enter or a click on its clear button runs it).
---@param box Frame|EditBox
---@param fn fun(eb: EditBox)
function Fields.OnSearchSubmit(box, fn)
  if type(fn) ~= "function" or not box then return end
  local target = box --[[@as AgioThemeSearchBox]]
  local list = target._twSubmit
  if type(list) ~= "table" then
    list = {}
    target._twSubmit = list
    if type(target.HookScript) == "function" then
      target:HookScript("OnEnterPressed", function(self)
        Fields.SubmitSearch(self)
      end)
    end
  end
  list[#list + 1] = fn
end

--- Runs the submit handlers of a search box.
---@param box Frame|EditBox
function Fields.SubmitSearch(box)
  if not box then return end
  local target = box --[[@as AgioThemeSearchBox]]
  local list = target._twSubmit
  if type(list) ~= "table" then return end
  for i = 1, #list do
    list[i](target)
  end
end

--- A money input: three separate boxes (gold, silver and copper), each a field with its value and its coin letter, zeros
--- shown (the prototype's `.coins`: three `.fd.coin` fields, 4 px apart). The boxes are the `field` role. Every value is
--- kept within its unit while it is typed or pasted: gold within Money.MAX_GOLD, silver and copper within 99, and the total
--- within Money.MAX_COPPER (214748g 36s 47c). The lower coin that breaks the total is rewritten to what fits.
---@param parent Frame
---@param opts table|nil { height = number|nil (default 30) }
---@return AgioThemeMoneyInput
function Fields.CreateMoneyInput(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local h = tonumber(opts.height) or 30
  local GAP = 4
  local GOLD_W, PART_W = 76, 50 -- the prototype's coins: the gold box 76 px, the silver and copper boxes 50 px
  local f = _G.CreateFrame("Frame", nil, parent) --[[@as AgioThemeMoneyInput]]
  f:SetSize(GOLD_W + 2 * PART_W + 2 * GAP, h)
  local Money = ns.Money
  local settling = false

  local function makeBox(xOff, boxW, maxValue, letter, colorHex)
    local box = _G.CreateFrame("Frame", nil, f)
    box:SetSize(boxW, h)
    box:SetPoint("LEFT", f, "LEFT", xOff, 0)
    Theme.Paint(box, "field")

    -- The coin letter is the prototype's `.fd.coin i` (12 px bold) and the value is an input (body text, 13 px).
    local lbl = Theme.CreateText(box, "small_strong", "muted")
    lbl:SetPoint("RIGHT", box, "RIGHT", -9, 1)
    lbl:SetText("|c" .. colorHex .. letter .. "|r")

    local eb = _G.CreateFrame("EditBox", nil, box) --[[@as AgioThemeEditBox]]
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb._twMax = maxValue
    eb:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -2)
    eb:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -20, 0)
    eb:SetTextInsets(0, 0, 0, 0)
    -- The value is right-aligned and centred in its box, next to the coin letter (the prototype's `.fd.coin input`).
    eb:SetJustifyH("RIGHT")
    eb:SetJustifyV("MIDDLE")
    -- The same 12 base size as the inline quantity fields: at the default offset it renders the prototype's 13 px.
    Theme.Text.Apply(eb, "text", 12)
    return eb, box
  end

  local goldBox, silverBox, copperBox
  f.gold, goldBox = makeBox(0, GOLD_W, Money.MAX_GOLD, "g", "ffe5c158")
  f.silver, silverBox = makeBox(GOLD_W + GAP, PART_W, Money.MAX_SUBUNIT, "s", "ffb8bcc4")
  f.copper, copperBox = makeBox(GOLD_W + PART_W + 2 * GAP, PART_W, Money.MAX_SUBUNIT, "c", "ffc98b5a")

  --- Adjusts the gold, silver and copper box widths (silver and copper share `partW`) and repositions them.
  ---@param goldW number
  ---@param partW number
  function f:SetPartWidths(goldW, partW)
    local gw = math.max(1, tonumber(goldW) or GOLD_W)
    local pw = math.max(1, tonumber(partW) or PART_W)
    goldBox:SetSize(gw, h)
    goldBox:ClearAllPoints()
    goldBox:SetPoint("LEFT", f, "LEFT", 0, 0)
    silverBox:SetSize(pw, h)
    silverBox:ClearAllPoints()
    silverBox:SetPoint("LEFT", f, "LEFT", gw + GAP, 0)
    copperBox:SetSize(pw, h)
    copperBox:ClearAllPoints()
    copperBox:SetPoint("LEFT", f, "LEFT", gw + pw + 2 * GAP, 0)
    self:SetWidth(gw + 2 * pw + 2 * GAP)
  end

  -- Keeps the three boxes within their units and the total within the copper limit. The boxes are rewritten only when they
  -- hold something else; the guard stops the rewrite from running this again.
  local function Settle()
    if settling then
      return
    end
    settling = true
    local g = FitNumericBox(f.gold, f.gold._twMax)
    local s = FitNumericBox(f.silver, f.silver._twMax)
    local c = FitNumericBox(f.copper, f.copper._twMax)
    local total = Money.FromParts(g, s, c)
    if total > Money.MAX_COPPER then
      -- The clamped total is never above what the boxes hold (gold is capped already, and a silver or copper that breaks the
      -- total is above its clamped part), so each box is fitted to its part of the limit.
      local cg, cs, cc = Money.ToParts(Money.MAX_COPPER)
      FitNumericBox(f.gold, cg)
      FitNumericBox(f.silver, cs)
      FitNumericBox(f.copper, cc)
    end
    settling = false
  end
  for _, box in ipairs({ f.gold, f.silver, f.copper }) do
    box:HookScript("OnTextChanged", Settle)
  end

  ---@return number copper the amount in the boxes, clamped to the copper limit
  function f:GetCopper()
    local g = ReadNumericBox(self.gold, Money.MAX_GOLD)
    local s = ReadNumericBox(self.silver, Money.MAX_SUBUNIT)
    local c = ReadNumericBox(self.copper, Money.MAX_SUBUNIT)
    return Money.ClampCopper(Money.FromParts(g, s, c))
  end

  ---@param copper number|nil shown in the boxes, clamped to the copper limit
  function f:SetCopper(copper)
    local g, s, c = Money.ToParts(Money.ClampCopper(copper))
    self.gold:SetText(tostring(g))
    self.silver:SetText(tostring(s))
    self.copper:SetText(tostring(c))
  end

  return f
end
