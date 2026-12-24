-- Rounded shape and soft shadow texture helpers (SPEC D13).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Shape = {}
Theme.Shape = Shape

local SHAPE_DIR = "Interface\\AddOns\\Agio\\Media\\Shapes\\"
local SUPPORTED_RADII = { 1, 2, 3, 4, 8, 10, 12, 13, 14, 15, 17, 22 }

---@param radius number|nil
---@return number
function Shape.ClampRadius(radius)
  local r = tonumber(radius) or 0
  if r <= 0 then
    return 0
  end
  local best = SUPPORTED_RADII[1]
  local bestDiff = math.abs(r - best)
  for i = 2, #SUPPORTED_RADII do
    local diff = math.abs(r - SUPPORTED_RADII[i])
    if diff < bestDiff then
      best = SUPPORTED_RADII[i]
      bestDiff = diff
    end
  end
  return best
end

---@param tex Texture
---@param kind string "fill"|"ring"|"logo"|"shadow"
---@param radius number|nil
function Shape.Apply(tex, kind, radius)
  if not tex or not tex.SetTexture then
    return
  end
  if kind == "shadow" then
    tex:SetTexture(SHAPE_DIR .. "shadow.png")
    if tex.SetTextureSliceMargins then
      tex:SetTextureSliceMargins(16, 16, 16, 16)
    end
    return
  end
  if kind == "logo" then
    -- The prototype .lg: the 9 px logo token is the 50 % radius of the 18 px box (circle); 4 px and up keep a 6 px corner.
    local logo = tonumber(radius) or 0
    local file = "logo_circle.png"
    if logo < 9 then
      file = logo >= 4 and "logo_r6.png" or "logo_r2.png"
    end
    tex:SetTexture(SHAPE_DIR .. file)
    if tex.SetTextureSliceMargins then
      tex:SetTextureSliceMargins(0, 0, 0, 0)
    end
    return
  end
  local r = Shape.ClampRadius(radius)
  if r == 0 and kind ~= "ring" then
    tex:SetColorTexture(1, 1, 1, 1)
    return
  end
  tex:SetTexture(SHAPE_DIR .. kind .. "_r" .. tostring(r) .. ".png")
  if tex.SetTextureSliceMargins then
    local m = r + 2
    tex:SetTextureSliceMargins(m, m, m, m)
  end
end

--- Cuts the picture of an item icon to the 4 px corners of its box (the prototype's .ico), so the picture never covers the
--- rounded frame.
---@param mask MaskTexture
function Shape.ApplyIconMask(mask)
  mask:SetTexture(SHAPE_DIR .. "icon_mask_r4.png", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
end
