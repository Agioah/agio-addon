-- Toast component for Agio.Theme (SPEC §5.3): the prototype toast box with its kind stripe and text.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Toast = {}
Theme.Toast = Toast

local KIND_ROLE = {
  info = "toast.info",
  success = "toast.good",
  warn = "toast.warn",
  error = "toast.bad",
}

local KIND_STRIPE = {
  info = "info",
  success = "good",
  warn = "warn",
  error = "bad",
}

--- Applies the toast look to an existing frame: panel background, line border, kind stripe at the left edge.
---@param frame AgioThemeToast
---@param kind string|nil "info"|"success"|"warn"|"error"
function Toast.Apply(frame, kind)
  if not frame then return end
  local roleKind = type(kind) == "string" and kind:lower() or "info"
  Theme.Paint(frame, KIND_ROLE[roleKind] or KIND_ROLE.info)
  local stripe = frame._stripe
  if type(stripe) == "table" then
    local tok = KIND_STRIPE[roleKind] or KIND_STRIPE.info
    Theme.Color(stripe, tok)
  end
end

---@class AgioThemeToast: Frame
---@field _stripe Texture
---@field text FontString
---@field _msg FontString
---@field _kind string

--- Creates a toast frame with its text label.
---@param parent Frame|nil
---@param kind string|nil
---@param text string|nil
---@return AgioThemeToast
function Toast.Create(parent, kind, text)
  local kindName = type(kind) == "string" and kind:lower() or "info"
  local f = _G.CreateFrame("Frame", nil, parent or _G.UIParent) --[[@as AgioThemeToast]]
  f:SetSize(320, 38)
  local stripe = f:CreateTexture(nil, "ARTWORK")
  stripe:SetWidth(3)
  stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
  f._stripe = stripe
  Theme.Paint(f, KIND_ROLE[kindName] or "toast.info")
  Theme.Color(stripe, KIND_STRIPE[kindName] or KIND_STRIPE.info)
  f.text = Theme.CreateText(f, "body", "text")
  f.text:SetPoint("LEFT", f, "LEFT", 14, 0)
  f.text:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.text:SetText(text or "")
  f._msg = f.text
  f._kind = kindName
  Theme.Text.OnContainerShown(f)
  return f
end
