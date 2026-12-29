-- The single painter for Agio.Theme (SPEC §5.2): Theme.Paint(frame, role, opts) is the only code that gives a frame
-- its background, border, radius and state look. Every role is a function of the generated tokens only.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local painted = {}

-- Window transparency (uiTransparency, uiTransparencyPct; DECISIONS "Window transparency", the levels). With the switch on and
-- a degree p, each part shows the game at its own share of p, as the see-through value it has in the prototype:
--   the window background: p;
--   panels, lists and tables (SHARE.panel): 0.6 p;
--   the frame (title bar, side bar, rail, tabs, footer, side panel) (SHARE.frame): 0.25 p.
-- Containers are drawn over one another, so the alpha of a layer is computed from what lies behind it: a layer that must show
-- `target` of the game, over a layer showing `behind`, has the alpha 1 - target / behind (never below 0). The window is the
-- first layer (behind it is the game itself), so its alpha is 1 - p; a panel over a window is 0.4 whatever the degree, and a
-- panel inside a panel (or inside a frame that shows less) adds nothing: alpha 0. The alpha multiplies the fill's own alpha
-- (its token alpha) and only the fill is cut: borders, rules, texts, icons and controls stay solid.
-- Selected and highlighted rows are solid: their tint is laid over the panel colour (the prototype's `acct` over `panel`).
-- Which frames are windows and which are overlays is marked on the frame (`_agioTransp`):
--   "window": a window that lets the game through (it carries its level in `_agioLevel`);
--   "opaque": an overlay (menus, tooltips, toasts, popups, dialogs, modals, the look preview) or a frame that keeps its own
--             opacity (Farm). Everything inside an opaque frame is opaque too.
-- A container with no transparent layer above it (a panel over the real UI, with no window) is opaque.
local TRANSP_WINDOW = "window"
local TRANSP_OPAQUE = "opaque"
-- The see-through share of the degree each container layer shows (DECISIONS "Window transparency", levels).
local SHARE = { panel = 0.6, frame = 0.25 }
-- Session-only suppression (Theme.SetOpaque, never saved): the QA tester, its captures, the offline viewer and the smoke run.
local sessionOpaque = false
-- The containers of a window: the roles whose fill is cut at the frame share (SPEC: .ft, .snav, .rail, .aside, ...).
local FRAME_ROLES = { ["nav.tabs"] = true, footer = true, ["nav.side"] = true, ["nav.rail"] = true, sidebar = true, titlebar = true }
-- The roles whose fill is cut at the panel share (SPEC: .pn, .cfg-card, .wcard, .ah-mh, lists, popup sections).
local PANEL_ROLES = { panel = true }
-- The roles that are always opaque (overlays), and the popup kinds that are not in-window panels.
local OVERLAY_ROLES = { menu = true, dialog = true, tooltip = true, veil = true }

--- The degree of the transparency when it is on (5 to 30), or nil when it is off.
---@return number|nil
local function TransparencyDegree()
  local cfg = ns.Config and ns.Config.Get
  if not cfg or cfg("uiTransparency") ~= true then
    return nil
  end
  local p = tonumber(cfg("uiTransparencyPct")) or 15
  if p ~= p then
    p = 15
  end
  return math.max(5, math.min(30, p))
end

--- The alpha of a window's fill: 1 - p/100 (the game shows p), or 1 when it is opaque.
---@param frame AgioThemePaintedFrame
---@return number
local function WindowFactor(frame)
  if sessionOpaque or frame._agioTransp == TRANSP_OPAQUE then
    return 1
  end
  local p = TransparencyDegree()
  return p and (1 - p / 100) or 1
end

--- The see-through level the nearest transparent layer above `frame` leaves behind it (a window's p, or a container's
--- effective level). nil when a marked frame above it is opaque or when no transparent layer lies above it.
---@param frame AgioThemePaintedFrame
---@return number|nil
local function LevelBehind(frame)
  ---@type table|nil
  local f = frame.GetParent and frame:GetParent() or nil
  local depth = 0
  while type(f) == "table" and depth < 64 do
    if f._agioLevel ~= nil then
      return f._agioLevel
    end
    local mark = f._agioTransp
    if mark == TRANSP_OPAQUE or mark == TRANSP_WINDOW then
      return nil
    end
    local parent = f.GetParent and f:GetParent() or nil
    if parent == f then
      break
    end
    f = parent
    depth = depth + 1
  end
  return nil
end

--- The alpha of a container's fill at its share of the degree (SHARE): 1 - target / behind, never below 0, where behind is
--- the level of the layer under it. It is 1 (opaque) when the switch is off, in a session suppression, or with no
--- transparent layer above. It records the container's own level for the layers over it.
---@param frame AgioThemePaintedFrame
---@param share number
---@return number
local function LayerAlpha(frame, share)
  local p = TransparencyDegree()
  if sessionOpaque or not p or frame._agioTransp == TRANSP_OPAQUE then
    return 1
  end
  local behind = LevelBehind(frame)
  if not behind or behind <= 0 then
    return 1
  end
  local target = share * p / 100
  frame._agioLevel = math.min(target, behind)
  return math.max(0, 1 - target / behind)
end

--- The frame share of a container's fill (the title bar, side bar, rail, tabs, footer, side panel).
---@param frame AgioThemePaintedFrame
---@return number
local function FrameAlpha(frame)
  return LayerAlpha(frame, SHARE.frame)
end

--- The panel share of a container's fill (panels, lists, tables, popup sections).
---@param frame AgioThemePaintedFrame
---@return number
local function PanelAlpha(frame)
  return LayerAlpha(frame, SHARE.panel)
end

--- With the transparency on, a selected or highlighted row is solid: its tint (`token`) is laid over the panel colour, opaque
--- (the prototype's `linear-gradient(acct), panel`). Returns the opaque RGB, or nil when the row keeps its own translucent tint.
---@param token string
---@return number|nil, number|nil, number|nil
local function SolidRowColor(token)
  if sessionOpaque or not TransparencyDegree() then
    return nil
  end
  local pr, pg, pb = Theme.Get("panel")
  local tr, tg, tb, ta = Theme.Get(token)
  local a = ta or 1
  return tr * a + pr * (1 - a), tg * a + pg * (1 - a), tb * a + pb * (1 - a)
end

-- A frame the painter has given its background and border textures.
---@class AgioThemePaintedFrame: Frame
---@field _agioBgMeta table|nil
---@field _agioIconMask MaskTexture|nil the mask of an item icon's picture
---@field _twBgAlpha number|nil
---@field _agioBg Texture|nil
---@field _agioBorder Texture|nil
---@field _agioBarRule Texture|nil
---@field _agioRule Texture|nil
---@field _agioAsideRule Texture|nil
---@field _agioOuterRing Texture|nil
---@field _agioInnerRing Texture|nil
---@field _agioDropShadow Texture|nil
---@field _agioActiveLine Texture|nil
---@field _agioGradient Texture|nil the window's gradient, above its flat background
---@field _agioRole string|nil
---@field _agioTransp "window"|"opaque"|nil the window transparency mark (see TRANSP_WINDOW)
---@field _agioLevel number|nil the see-through level this layer leaves to the layers over it (transparency on)
---@field label FontString|nil
---@field _label FontString|nil

--- The pill radii (999 in the tokens) clamp to half the control height, never beyond it.
---@param frame Frame
---@param radius number
---@return number
local function ControlRadius(frame, radius)
  if radius >= 999 then
    local h = frame.GetHeight and frame:GetHeight() or 0
    if type(h) == "number" and h > 0 then
      return math.floor(h / 2)
    end
    return 22
  end
  return radius
end

---@param frame AgioThemePaintedFrame
---@return Texture
local function ensureBg(frame)
  if not frame._agioBg then
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(frame)
    frame._agioBg = bg
  end
  return frame._agioBg
end

---@param frame AgioThemePaintedFrame
---@return Texture
local function ensureBorder(frame)
  if not frame._agioBorder then
    local bd = frame:CreateTexture(nil, "BORDER")
    bd:SetAllPoints(frame)
    frame._agioBorder = bd
  end
  return frame._agioBorder
end

---@param frame AgioThemePaintedFrame
---@param name string
---@param layer string|nil
---@param sublevel number|nil
---@return Texture|nil
local function ensureTexture(frame, name, layer, sublevel)
  if not frame or not frame.CreateTexture then
    return nil
  end
  local key = "_agio" .. name:sub(1, 1):upper() .. name:sub(2)
  local tex = frame[key]
  if not tex then
    tex = frame:CreateTexture(nil, layer or "OVERLAY", nil, sublevel or 3)
    frame[key] = tex
  end
  return tex
end

--- Clears the look of a frame previously painted with a role.
---@param frame AgioThemePaintedFrame
local function ClearPaint(frame)
  if frame._agioBg then
    frame._agioBg:Hide()
  end
  if frame._agioBorder then
    frame._agioBorder:Hide()
  end
  if frame._agioRule then
    frame._agioRule:Hide()
  end
  if frame._agioActiveLine then
    frame._agioActiveLine:Hide()
  end
  if frame._agioBarRule then
    frame._agioBarRule:Hide()
  end
  if frame._agioAsideRule then
    frame._agioAsideRule:Hide()
  end
  if frame._agioOuterRing then
    frame._agioOuterRing:Hide()
  end
  if frame._agioInnerRing then
    frame._agioInnerRing:Hide()
  end
  if frame._agioDropShadow then
    frame._agioDropShadow:Hide()
  end
  if frame._agioGradient then
    frame._agioGradient:Hide()
  end
end

---@class AgioThemeGradientTexture: Texture
---@field _agioGradientSet boolean|nil true while the texture carries a gradient (SetGradient)
---@field _twBaseColor number[]|nil the colour the texture was given (Theme.Color), its base for the window alpha

--- Gives a texture its flat colour. A texture that carried a gradient keeps it in the client: whether the vertex colour then
--- replaces or multiplies the gradient is not known here, so the gradient is first reset to white (neutral either way), and
--- only then the flat token colour and its alpha are applied as the vertex colour.
---@param tex Texture
---@param token string
---@param alpha number|nil
local function SetFlatColor(tex, token, alpha)
  ---@cast tex AgioThemeGradientTexture
  if tex._agioGradientSet and tex.SetGradient and _G.CreateColor then
    local white = _G.CreateColor(1, 1, 1, 1)
    tex:SetGradient("VERTICAL", white, white)
    tex._agioGradientSet = nil
  end
  Theme.Color(tex, token, alpha)
end

---@param frame AgioThemePaintedFrame
---@param token string|nil
---@param alpha number|nil
---@param radius number
---@param factor number|nil the window transparency factor of the fill (1 or nil: none)
local function PaintBackground(frame, token, alpha, radius, factor)
  if not token then
    if frame._agioBg then
      frame._agioBg:Hide()
    end
    return
  end
  if factor and factor < 1 then
    -- The token's own alpha is multiplied by the factor (a 3 % white panel stays at 3 % of the factor), never replaced.
    local _, _, _, own = Theme.Get(token, alpha)
    alpha = (own or 1) * factor
  end
  local bg = ensureBg(frame)
  if Theme.Shape and Theme.Shape.Apply then
    Theme.Shape.Apply(bg, "fill", radius)
  else
    bg:SetColorTexture(1, 1, 1, 1)
  end
  SetFlatColor(bg, token, alpha)
  bg:Show()
end

--- Paints a solid colour (an opaque RGB, a row's tint laid over the panel colour) as a fill, in the radius of its role.
---@param frame AgioThemePaintedFrame
---@param rgb number[] the opaque colour: r, g, b
---@param radius number
local function PaintSolidBackground(frame, rgb, radius)
  local bg = ensureBg(frame)
  if Theme.Shape and Theme.Shape.Apply then
    Theme.Shape.Apply(bg, "fill", radius)
  else
    bg:SetColorTexture(1, 1, 1, 1)
  end
  ---@cast bg AgioThemeGradientTexture
  if bg._agioGradientSet and bg.SetGradient and _G.CreateColor then
    local white = _G.CreateColor(1, 1, 1, 1)
    bg:SetGradient("VERTICAL", white, white)
    bg._agioGradientSet = nil
  end
  bg._twBaseColor = { rgb[1], rgb[2], rgb[3], 1 }
  if bg.SetVertexColor then
    bg:SetVertexColor(rgb[1], rgb[2], rgb[3], 1)
  end
  bg:Show()
end

--- Draws a gradient over a texture: VERTICAL runs from the top (`from`) down to the bottom (`to`), HORIZONTAL from the left
--- (`from`) to the right (`to`). The client's SetGradient takes the minimum (bottom or left) and the maximum (top or right).
---@param tex Texture|nil
---@param gradient table|nil { orientation, from, to } as Theme.Gradient gives it
local function PaintGradient(tex, gradient)
  if not (tex and type(gradient) == "table" and tex.SetGradient and _G.CreateColor and gradient.from and gradient.to) then
    return
  end
  ---@cast tex AgioThemeGradientTexture
  local from, to = gradient.from, gradient.to
  local horizontal = gradient.orientation == "HORIZONTAL"
  local low, high = to, from
  if horizontal then
    low, high = from, to
  end
  -- The vertex colour is white first, so the gradient is drawn in its own colours.
  tex:SetVertexColor(1, 1, 1, 1)
  tex:SetGradient(
    horizontal and "HORIZONTAL" or "VERTICAL",
    _G.CreateColor(low.r, low.g, low.b, low.a or 1),
    _G.CreateColor(high.r, high.g, high.b, high.a or 1)
  )
  tex._agioGradientSet = true
end

--- The gradient of the window (Theme.Gradient("win")): drawn above its flat background, from its top edge down over
--- `length` pixels (the whole frame without one), in the window's radius. Its bottom colour is the flat one, so the rest of
--- the window shows the same colour.
--- A translucent window has no gradient: over the flat fill it would take the transparency twice, and its end would show as
--- a seam across the window. The flat fill alone is the same at every height.
---@param frame AgioThemePaintedFrame
---@param radius number
---@param factor number|nil the window transparency factor
local function PaintWindowGradient(frame, radius, factor)
  local gradient = (not factor or factor >= 1) and Theme.Gradient("win") or nil
  local tex = ensureTexture(frame, "gradient", "BACKGROUND", 1)
  if not tex then
    return
  end
  if type(gradient) ~= "table" then
    tex:Hide()
    return
  end
  Theme.Shape.Apply(tex, "fill", radius)
  tex:ClearAllPoints()
  local length = tonumber(gradient.length)
  if length and length > 0 then
    local h = frame.GetHeight and frame:GetHeight() or 0
    tex:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    tex:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    tex:SetHeight((type(h) == "number" and h > 0) and math.min(length, h) or length)
  else
    tex:SetAllPoints(frame)
  end
  PaintGradient(tex, gradient)
  tex:Show()
end

---@param frame AgioThemePaintedFrame
---@param token string|nil
---@param radius number
---@param alpha number|nil
local function PaintBorder(frame, token, radius, alpha)
  if not token then
    if frame._agioBorder then
      frame._agioBorder:Hide()
    end
    return
  end
  local bd = ensureBorder(frame)
  if Theme.Shape and Theme.Shape.Apply then
    Theme.Shape.Apply(bd, "ring", radius)
  else
    bd:SetColorTexture(1, 1, 1, 1)
  end
  if alpha then
    SetFlatColor(bd, token, alpha)
  else
    Theme.Color(bd, token)
  end
  bd:Show()
end

--- The largest supported pill radius that fits the frame's height. A pill is drawn from a 9-slice shape whose two margins are
--- radius + 2: when they do not fit, the middle of the shape inverts and draws a line through the label.
---@param frame AgioThemePaintedFrame
---@param radius number
---@return number
local function PillRadius(frame, radius)
  local h = frame.GetHeight and frame:GetHeight() or 0
  if not (h > 0 and Theme.Shape and Theme.Shape.ClampRadius) then
    return radius
  end
  local fit = math.min(radius, math.floor(h / 2) - 2)
  local out = Theme.Shape.ClampRadius(fit)
  while out > 0 and out + 2 > h / 2 do
    fit = fit - 1
    out = Theme.Shape.ClampRadius(fit)
  end
  return out
end

--- Formats the label of a section or column header when the role asks for it.
---@param frame AgioThemePaintedFrame
---@param opts table
---@param upper boolean
local function StyleLabel(frame, opts, upper)
  local label = opts.label or frame.label or frame._label
  if type(label) ~= "table" then
    return
  end
  if upper and label.GetText and label.SetText then
    local text = label:GetText()
    local upperText = type(text) == "string" and Theme.Text.Upper(text) or text
    -- A label already in capitals is left alone: a new write would unbind it from the language.
    if type(text) == "string" and text ~= "" and text ~= upperText then
      local source = rawget(label, "_twSource")
      if source then
        Theme.Text.SetComposed(label, function()
          return Theme.Text.Upper(Agio.Strings.Resolve(source))
        end)
      else
        label:SetText(upperText)
      end
    end
  end
end

--- The sort mark of a column header: an arrow icon after the label (the arrow glyphs are not in every bundled font, so the
--- mark is drawn, never typed). The icon is hidden when the column is not sorted.
---@param frame table the header cell
---@param label table|nil its label (a FontString), the mark follows its text
---@param sort string|nil "asc" or "desc"
local function PaintSortMark(frame, label, sort)
  local icon = frame._sortIcon
  if sort ~= "asc" and sort ~= "desc" then
    if icon then
      icon:Hide()
    end
    return
  end
  if not icon then
    icon = frame:CreateTexture(nil, "OVERLAY")
    icon:SetSize(8, 8)
    frame._sortIcon = icon
  end
  icon:ClearAllPoints()
  if label and label.GetStringWidth then
    icon:SetPoint("LEFT", label, "LEFT", (label:GetStringWidth() or 0) + 4, 0)
  else
    icon:SetPoint("LEFT", frame, "LEFT", 6, 0)
  end
  Theme.Icons.Bind(icon, sort == "asc" and "up" or "down", "muted")
  icon:Show()
end

--- The 2 px accent line at the left of an active navigation item.
---@param frame AgioThemePaintedFrame
local function SideLine(frame)
  local line = ensureTexture(frame, "activeLine", "OVERLAY", 2)
  if line then
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    line:SetWidth(2)
    line:SetColorTexture(1, 1, 1, 1)
    Theme.Color(line, "acc")
    line:Show()
  end
end

local SHADOW_OUTSET = 12 -- the texture is at half strength this far from its edge, where the panel's edge goes

--- The shadow of a panel (prototype --psh): a dark line inside its edge or a soft shadow under it, as the colour's shadow token says.
---@param frame AgioThemePaintedFrame
---@param radius number
local function PanelShadow(frame, radius)
  local data = Theme.VariationData and Theme.VariationData() or {}
  local shadow = data.shadows and data.shadows.psh and data.shadows.psh[1] or nil
  if not shadow then
    return
  end
  local c = shadow.color
  if shadow.inset then
    local ring = ensureTexture(frame, "innerRing", "BORDER", 1)
    if ring then
      ring:ClearAllPoints()
      ring:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
      ring:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
      Theme.Shape.Apply(ring, "ring", math.max(0, radius - 1))
      ring:SetVertexColor(c.r, c.g, c.b, c.a)
      ring:Show()
    end
    return
  end
  local drop = ensureTexture(frame, "dropShadow", "BACKGROUND", -8)
  if drop then
    drop:ClearAllPoints()
    drop:SetPoint("TOPLEFT", frame, "TOPLEFT", shadow.x - SHADOW_OUTSET, SHADOW_OUTSET - shadow.y)
    drop:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", shadow.x + SHADOW_OUTSET, -SHADOW_OUTSET - shadow.y)
    Theme.Shape.Apply(drop, "shadow")
    drop:SetVertexColor(c.r, c.g, c.b, c.a)
    drop:Show()
  end
end

--- The second accent line around a selected card (prototype .wcard.on: a 1 px shadow outside its edge).
---@param frame AgioThemePaintedFrame
---@param radius number
local function OuterRing(frame, radius)
  local ring = ensureTexture(frame, "outerRing", "BORDER", 1)
  if ring then
    ring:ClearAllPoints()
    ring:SetPoint("TOPLEFT", frame, "TOPLEFT", -1, 1)
    ring:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 1, -1)
    Theme.Shape.Apply(ring, "ring", radius)
    Theme.Color(ring, "acc")
    ring:Show()
  end
end

---@param frame AgioThemePaintedFrame
---@param role string
---@param opts table
local function applyRole(frame, role, opts)
  opts = opts or {}
  -- The level of this layer is set again below when it is transparent (LayerAlpha, the window).
  frame._agioLevel = nil
  local r = Theme.Num("r")
  local br = ControlRadius(frame, Theme.Num("br"))
  local chip = ControlRadius(frame, Theme.Num("chip"))
  local bgToken = nil
  local bgAlpha = opts.alpha
  local bdToken = nil
  local bdAlpha = nil
  local radius = r
  -- The window transparency factor of the fill (nil: none), set below for the windows and their containers.
  local fillFactor = nil
  -- An opaque colour that replaces the fill (a selected or highlighted row with the transparency on), or nil.
  local solidFill = nil
  -- Overlays are opaque whatever they sit on: a menu, a dialog, a toast, a popup (but a section, an in-window panel).
  local isPopup = role == "popup" or role == "popup.selected"
  if OVERLAY_ROLES[role] or role:match("^toast%.") or (isPopup and opts.kind ~= "section") then
    frame._agioTransp = TRANSP_OPAQUE
  end

  if role == "window" then
    bgToken = "win"
    bdToken = "line"
    local firstMark = false
    if opts.opaque then
      frame._agioTransp = TRANSP_OPAQUE
    elseif frame._agioTransp == nil then
      frame._agioTransp = TRANSP_WINDOW
      firstMark = true
    end
    -- The window is the first layer: the game shows through it at p. Set before the repaint below, so the containers
    -- painted before this window read its level.
    local wp = TransparencyDegree()
    if wp and not sessionOpaque and frame._agioTransp == TRANSP_WINDOW then
      frame._agioLevel = wp / 100
    end
    -- The frames painted before this window (its content) do not know it yet: once it is marked, every painted frame is
    -- painted again. Only when the transparency is on; a window painted later takes its containers' factor at once.
    if firstMark and wp and not sessionOpaque then
      Theme._RepaintAll()
    end
  elseif role == "titlebar" then
    -- The bar has no fill of its own when the window has a gradient, so the gradient shows through it.
    -- A translucent window paints no gradient (PaintWindowGradient): its bar has the fill of the skins without one.
    local translucent = not sessionOpaque and TransparencyDegree() ~= nil and LevelBehind(frame) ~= nil
    bgToken = (translucent or not Theme.Gradient("win")) and "win" or nil
    radius = r
  elseif role == "logo" then
    -- The title bar's "A" mark: the prototype .lg captured as one mask (ring and letter), tinted with the accent.
    local bd = ensureBorder(frame)
    if Theme.Shape and Theme.Shape.Apply then
      Theme.Shape.Apply(bd, "logo", Theme.Num("logo"))
    else
      bd:SetColorTexture(1, 1, 1, 1)
    end
    Theme.Color(bd, "acc")
    bd:Show()
  frame._agioRole = role
    return
  elseif role == "itemicon" then
    -- Prototype .ico: 4 px corners in every colour.
    local corner = 4
    PaintBackground(frame, "panel2", nil, corner)
    PaintBorder(frame, "text", corner)
    if frame._agioIconMask then
      Theme.Shape.ApplyIconMask(frame._agioIconMask)
    end
    local quality = tonumber(opts.quality)
    if quality and frame._agioBorder then
      frame._agioBorder:SetVertexColor(Theme.QualityColor(quality))
    end
  frame._agioRole = role
    return
  elseif role == "nav.tabs" or role == "footer" then
    -- Prototype .ft: the side colour with a 1 px top rule in tbline (no full-frame border at radius 0).
    bgToken = "side"
    radius = 0
  elseif role == "nav.side" or role == "nav.rail" then
    -- Prototype .snav and .rail: the side colour with no box; the rail has a 1 px rule on its right (drawn below).
    bgToken = "side"
    radius = 0
  elseif role == "sidebar" then
    bgToken = "side"
    radius = 0
  elseif role == "footer_tabs" then
    -- The footer is the navigation bar in tabs mode: it paints itself.
  elseif role == "nav.item" then
    if opts.active then
      if opts.rail then
        SideLine(frame)
      end
      bgToken = "acct"
    elseif opts.hover then
      bgToken = "hover"
    end
    radius = opts.rail and 0 or 8
  elseif role == "aside" then
    local rule = ensureTexture(frame, "asideRule", "BORDER")
    -- Prototype .aside: color-mix(side 55 %, shell), with a single left rule in tbline. The side panel is never a card.
    local sr, sg, sb = Theme.Get("side")
    local hr, hg, hb = Theme.Get("shell")
    local bg = ensureBg(frame)
    -- The colour is opaque; the window transparency is its alpha (set fresh on every paint, so it never accumulates).
    bg:SetColorTexture(sr * 0.55 + hr * 0.45, sg * 0.55 + hg * 0.45, sb * 0.55 + hb * 0.45, FrameAlpha(frame))
    bg:Show()
    if frame._agioBorder then
      frame._agioBorder:Hide()
    end
    if rule then
      rule:ClearAllPoints()
      rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
      rule:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
      rule:SetWidth(1)
      rule:SetColorTexture(1, 1, 1, 1)
      Theme.Color(rule, "tbline")
      rule:Show()
    end
  frame._agioRole = role
    return
  elseif role == "panel" then
    -- Prototype .pn / .wcard: the panel fill with the panel edge; the accent edge when selected (.wcard.on).
    bgToken = "panel"
    bdToken = opts.selected and "acc" or "pbd"
    PanelShadow(frame, r)
    if opts.selected then
      OuterRing(frame, r)
    end
  elseif role == "inset" then
    bgToken = "field"
    bdToken = "line"
    radius = br
  elseif role == "kpi" then
    bgToken = "panel"
    bdToken = "pbd"
    PanelShadow(frame, r)
  elseif role == "table.header" then
    bgToken = "panel2"
    bdToken = nil
    radius = 0
    local rule = ensureTexture(frame, "rule", "OVERLAY")
    if rule then
      rule:ClearAllPoints()
      rule:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
      rule:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
      rule:SetHeight(1)
      rule:SetColorTexture(1, 1, 1, 1)
      Theme.Color(rule, "rule")
      rule:Show()
    end
    local label = opts.label or frame.label or frame._label
    if opts.text ~= nil and type(label) == "table" and label.SetText then
      label:SetText(tostring(opts.text))
    end
    PaintSortMark(frame, label, opts.sort)
  elseif role == "table.row" then
    -- The prototype stripes only the even rows; an odd row shows the window behind it.
    if opts.selected then
      bgToken = "acct"
    elseif opts.hover then
      bgToken = "hover"
    elseif opts.even then
      bgToken = "stripe"
    end
    -- With the transparency on, a selected or highlighted row is solid (its tint over the panel colour).
    if opts.selected or opts.hover then
      local sr, sg, sb = SolidRowColor(opts.selected and "acct" or "hover")
      if sr then
        solidFill = { sr, sg, sb }
      end
    end
    radius = 0
  elseif role == "table.group" then
    bgToken = "panel2"
    radius = 0
  elseif role == "button" or role == "button.small" then
    bgToken = opts.disabled and "panel2" or (opts.hover and "hover" or "panel2")
    bdToken = "line"
    radius = br
    if opts.hover then
      -- Prototype .bt:hover: the edge hue-shifts toward the accent.
      local ar, ag, ab = Theme.Get("acc")
      local lr, lg, lb = Theme.Get("line")
      local mix = { lr + (ar - lr) * 0.55, lg + (ag - lg) * 0.55, lb + (ab - lb) * 0.55, 1 }
      local bd = ensureBorder(frame)
      if Theme.Shape and Theme.Shape.Apply then
        Theme.Shape.Apply(bd, "ring", radius)
      end
      bd:SetVertexColor(mix[1], mix[2], mix[3], 1)
      bd:Show()
      bdToken = nil
    end
  elseif role == "button.primary" then
    bgToken = "btp"
    bdToken = "btpl"
    radius = br
  elseif role == "button.danger" then
    bgToken = "bad"
    bgAlpha = opts.disabled and 0.05 or 0.10
    bdToken = "bad"
    radius = br
  elseif role == "button.good" then
    bgToken = "good"
    bgAlpha = opts.disabled and 0.05 or 0.10
    bdToken = "good"
    radius = br
  elseif role == "button.ghost" or role == "iconbutton" then
    if opts.hover then
      bgToken = "hover"
    end
    bdToken = (role == "button.ghost" or opts.hover) and "line" or nil
    radius = br
  elseif role == "close" or role == "native" then
    if opts.hover then
      bgToken = "hover"
      bdToken = "line"
    end
    radius = br
  elseif role == "tab" then
    -- Prototype .ft .tab: no box; active shows a 2 px accent line inside the top edge and hover only recolors the label.
    if frame._agioBg then
      frame._agioBg:Hide()
    end
    if frame._agioBorder then
      frame._agioBorder:Hide()
    end
    local line = ensureTexture(frame, "activeLine", "OVERLAY", 2)
    if line then
      if opts.active then
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        line:SetHeight(2)
        line:SetColorTexture(1, 1, 1, 1)
        Theme.Color(line, "acc")
        line:Show()
      else
        line:Hide()
      end
    end
  frame._agioRole = role
    return
  elseif role == "field" or role == "search" or role == "coins" or role == "select" or role == "editbox" then
    bgToken = "field"
    bdToken = opts.focus and "acc" or "line"
    radius = br
  elseif role == "chip" then
    bgToken = opts.active and "acct" or "hover"
    bdToken = opts.active and "acc" or nil
    radius = PillRadius(frame, chip)
  elseif role == "seg" then
    -- Prototype .sg button: only the active option is filled; the box around the options is the control's own.
    bgToken = opts.active and "acc" or nil
    radius = math.max(0, br - 1)
  elseif role == "toggle" then
    bgToken = opts.active and "acc" or "field"
    bdToken = "line"
    radius = ControlRadius(frame, 999)
  elseif role == "check" then
    bgToken = opts.active and "acc" or "field"
    bdToken = opts.active and "acc" or "line"
    radius = math.floor(r / 2)
  elseif role == "menu" or role == "dialog" or role == "tooltip" then
    -- Prototype .menu: floating overlays must stay opaque in every colour (some panels have alpha 0.03).
    local _, _, _, pa = Theme.Get("panel")
    bgToken = (pa and pa < 1) and "panel2" or "panel"
    bgAlpha = 1
    bdToken = "line"
  elseif role == "menu.item" then
    bgToken = opts.hover and "hover" or nil
    -- The item's radius is the token radius divided by 1.5, rounded.
    radius = math.floor(r / 1.5 + 0.5)
  elseif role == "veil" then
    local bg = ensureBg(frame)
    bg:SetColorTexture(0, 0, 0, 0.55)
    bg:Show()
    if frame._agioBorder then frame._agioBorder:Hide() end
    return
  elseif role == "progress" then
    -- Prototype .prog: the hover tint as the track, 2 px radius and no border.
    bgToken = "hover"
    radius = 2
  elseif role == "scrollbar" then
    bgToken = "field"
    bdToken = opts.track and "line" or nil
    radius = 2
  elseif role == "popup" or role == "popup.selected" then
    local kind = opts.kind
    if kind == "modal" then
      -- A modal is a window in its look, but an overlay: it stays opaque (marked above, so the window takes no factor).
      applyRole(frame, "window", opts)
      return
    elseif kind == "inset" then
      bgToken, bdToken, radius = "field", "line", br
    elseif kind == "section" then
      bgToken, bdToken, radius = "panel", "pbd", r
    else
      -- Prototype .menu: floating popups must stay opaque in every colour.
      local _, _, _, pa = Theme.Get("panel")
      bgToken = (pa and pa < 1) and "panel2" or "panel"
      bgAlpha = 1
      bdToken, radius = "line", r
    end
    if role == "popup.selected" or opts.selected then
      bdToken = "acc"
    end
  elseif role == "section_header" then
    -- A section heading: the label only, in capitals, with no box of its own.
    StyleLabel(frame, opts, true)
  elseif role:match("^badge%.") then
    -- The prototype's .badge.good/.bad/.warn: a 15 % tint of the tone behind the text, which is drawn in the tone itself.
    -- A full-strength fill would hide a text of the same tone (the Movimientos Tipo pills were empty for that reason).
    -- The prototype's .badge.acc: the accent tint with no edge (.badge.good/.bad/.warn carry no edge either).
    local kind = role:sub(7)
    bgToken = kind == "acc" and "acct" or (kind == "sync" and "info" or kind)
    if kind ~= "acc" then
      bgAlpha = kind == "sync" and 0.18 or 0.15
    end
    radius = chip
    if opts.outline then
      -- An outlined tag (the prototype's .sl-tag): a 55 % edge of the tone and no fill.
      bdToken, bdAlpha = bgToken, 0.55
      bgToken = nil
      radius = PillRadius(frame, chip)
    end
  elseif role:match("^toast%.") then
    bgToken = "panel"
    bdToken = "line"
    radius = r
  elseif role == "empty" then
    bgToken = nil
  end

  if role == "window" then
    fillFactor = WindowFactor(frame)
  elseif FRAME_ROLES[role] then
    fillFactor = FrameAlpha(frame)
  elseif PANEL_ROLES[role] or (isPopup and opts.kind == "section") then
    fillFactor = PanelAlpha(frame)
  end
  if solidFill then
    PaintSolidBackground(frame, solidFill, radius)
  elseif bgToken then
    PaintBackground(frame, bgToken, bgAlpha, radius, fillFactor)
  else
    PaintBackground(frame, nil, nil, radius)
  end
  if role == "button.primary" then
    PaintGradient(frame._agioBg, Theme.Gradient("btp"))
  end
  if not (role == "button" and opts.hover) then
    PaintBorder(frame, bdToken, radius, bdAlpha)
  end

  if role == "titlebar" then
    local rule = ensureTexture(frame, "barRule", "OVERLAY")
    if rule then
      rule:ClearAllPoints()
      rule:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", radius, 0)
      rule:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -radius, 0)
      rule:SetHeight(1)
      rule:SetColorTexture(1, 1, 1, 1)
      Theme.Color(rule, "tbline")
      rule:Show()
    end
  end
  if role == "window" then
    PaintWindowGradient(frame, radius, fillFactor)
  end
  if role == "nav.rail" then
    local rule = ensureTexture(frame, "barRule", "OVERLAY")
    if rule then
      rule:ClearAllPoints()
      rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
      rule:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
      rule:SetWidth(1)
      rule:SetColorTexture(1, 1, 1, 1)
      Theme.Color(rule, "tbline")
      rule:Show()
    end
  end
  if role == "nav.tabs" or role == "footer" then
    local rule = ensureTexture(frame, "barRule", "OVERLAY")
    if rule then
      rule:ClearAllPoints()
      rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
      rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
      rule:SetHeight(1)
      rule:SetColorTexture(1, 1, 1, 1)
      Theme.Color(rule, "tbline")
      rule:Show()
    end
  end
  frame._agioBgMeta = {
    token = bgToken,
    alpha = bgAlpha,
    radius = radius,
    solid = solidFill ~= nil,
    popupSection = isPopup and opts.kind == "section" or false,
  }
  frame._agioRole = role
end

--- Paints `role` on `frame` from the active tokens and remembers it for a theme change.
---@param frame Frame
---@param role string
---@param opts table|nil
function Theme.Paint(frame, role, opts)
  if not frame or type(role) ~= "string" then
    return
  end
  ---@cast frame AgioThemePaintedFrame
  if painted[frame] then
    ClearPaint(frame)
  end
  local ok, err = true, nil
  if ns.SafeCall then
    ok, err = ns.SafeCall("theme", "paint." .. role, applyRole, frame, role, opts)
  else
    ok, err = pcall(applyRole, frame, role, opts)
  end
  if not ok then
    if ns.Log then
      ns.Log("error", "theme", "paint.failed", "Theme paint failed", { role = role, error = tostring(err) })
    end
    return
  end
  painted[frame] = { role = role, opts = opts }
  if frame._twBgAlpha ~= nil and Theme.SetBackgroundAlpha then
    Theme.SetBackgroundAlpha(frame, frame._twBgAlpha)
  end
end

--- The box of an item icon (the prototype's .ico): the raised fill and a 1 px frame in the colour of the item's quality.
--- Without a quality the frame is white, as a common item's.
---@param box Frame
---@param quality number|nil
---@param art Texture|nil  the picture, given once: it is cut to the corners of the box
function Theme.PaintItemIcon(box, quality, art)
  ---@cast box AgioThemePaintedFrame
  if art and not box._agioIconMask and box.CreateMaskTexture then
    local mask = box:CreateMaskTexture()
    mask:SetAllPoints(art)
    art:AddMaskTexture(mask)
    box._agioIconMask = mask
  end
  Theme.Paint(box, "itemicon", { quality = quality })
end

--- The number of parents of a frame (capped): a layer is repainted after the layers it lies on.
---@param frame table
---@return number
local function FrameDepth(frame)
  local depth = 0
  local f = frame
  while type(f) == "table" and depth < 64 do
    local parent = f.GetParent and f:GetParent() or nil
    if parent == f or type(parent) ~= "table" then
      break
    end
    f = parent
    depth = depth + 1
  end
  return depth
end

-- The failures of a repaint, by role and message: each distinct one is logged once, not at every theme change or slider step.
local loggedRepaintFailures = {}

--- True the first time a repaint failure of this role and message is seen (so it is logged once).
---@param role string
---@param err any
---@return boolean
local function IsNewRepaintFailure(role, err)
  local key = tostring(role) .. "|" .. tostring(err)
  if loggedRepaintFailures[key] then
    return false
  end
  loggedRepaintFailures[key] = true
  return true
end

-- The transparency state the painter last applied: duplicate CONFIG_CHANGED events do zero work.
local lastTranspOn = nil
local lastTranspPct = nil

local function CurrentTranspState()
  local cfg = ns.Config and ns.Config.Get
  local on = cfg and cfg("uiTransparency") == true or false
  local pct = cfg and tonumber(cfg("uiTransparencyPct")) or 15
  if pct ~= pct then
    pct = 15
  end
  return on, math.max(5, math.min(30, pct))
end

local function ClearLevel(frame)
  ---@cast frame AgioThemePaintedFrame
  frame._agioLevel = nil
end

--- Fast path for transparency changes: updates only background fill alpha and window gradient visibility.
--- Never calls ClearPaint, never rebuilds borders/corners/shadows/rings, never touches fonts or layouts.
---@param skipIfUnchanged boolean|nil
---@return boolean repainted
function Theme._RepaintTransparency(skipIfUnchanged)
  local on, pct = CurrentTranspState()
  if skipIfUnchanged and lastTranspOn == on and lastTranspPct == pct then
    return false
  end
  lastTranspOn, lastTranspPct = on, pct

  local list = {}
  for frame, info in pairs(painted) do
    local ok, depth = pcall(FrameDepth, frame)
    if not ok and IsNewRepaintFailure(info.role, depth) and ns.Log then
      ns.Log("error", "theme", "repaint.failed", "Theme transparency repaint failed for one frame; the others are repainted", { role = info.role, error = tostring(depth) })
    end
    list[#list + 1] = { frame = frame, info = info, depth = ok and depth or 0 }
  end
  table.sort(list, function(a, b)
    return a.depth < b.depth
  end)

  for _, item in ipairs(list) do
    local frame, info = item.frame, item.info
    ---@cast frame AgioThemePaintedFrame
    local role = info.role
    local meta = frame._agioBgMeta
    local isPopupSection = meta and meta.popupSection == true or false
    local affected = role == "window" or FRAME_ROLES[role] or PANEL_ROLES[role] or isPopupSection or frame._twBgAlpha ~= nil
    if affected then
      local ok, err = pcall(function()
        ClearLevel(frame)
        local fillFactor = nil
        if role == "window" then
          fillFactor = WindowFactor(frame)
          local p = TransparencyDegree()
          frame._agioLevel = (not sessionOpaque and frame._agioTransp ~= TRANSP_OPAQUE and p) and (p / 100) or nil
        elseif FRAME_ROLES[role] then
          fillFactor = FrameAlpha(frame)
        elseif PANEL_ROLES[role] or isPopupSection then
          fillFactor = PanelAlpha(frame)
        end
        if fillFactor and meta and meta.token and not meta.solid then
          local bg = frame._agioBg
          local r, g, b, own = Theme.Get(meta.token, meta.alpha)
          local finalAlpha = (own or 1) * fillFactor
          if bg and bg.SetVertexColor then
            ---@cast bg AgioThemeGradientTexture
            bg._twBaseColor = { r, g, b, finalAlpha }
            bg:SetVertexColor(r, g, b, finalAlpha)
          else
            PaintBackground(frame, meta.token, meta.alpha, meta.radius or 0, fillFactor)
          end
        end
        if role == "window" then
          PaintWindowGradient(frame, meta and meta.radius or 0, fillFactor)
        end
        if frame._twBgAlpha ~= nil then
          Theme.SetBackgroundAlpha(frame, frame._twBgAlpha)
        end
      end)
      if not ok and IsNewRepaintFailure(role, err) and ns.Log then
        ns.Log("error", "theme", "repaint.failed", "Theme transparency repaint failed for one frame; the others are repainted", { role = role, error = tostring(err) })
      end
    end
  end
  return true
end

--- Repaints every frame painted by Theme.Paint: a theme change. The frames are repainted from the outside in (by depth), so a
--- container reads the level of the window and the containers above it as they are now. Each frame is repainted on its own:
--- one that fails is logged once and left as it is, and the others are still repainted.
function Theme._RepaintAll()
  lastTranspOn, lastTranspPct = CurrentTranspState()
  local list = {}
  for frame, info in pairs(painted) do
    local ok, depth = pcall(FrameDepth, frame)
    if not ok and IsNewRepaintFailure(info.role, depth) and ns.Log then
      ns.Log("error", "theme", "repaint.failed", "Theme repaint failed for one frame; the others are repainted", { role = info.role, error = tostring(depth) })
    end
    list[#list + 1] = { frame = frame, info = info, depth = ok and depth or 0 }
  end
  table.sort(list, function(a, b)
    return a.depth < b.depth
  end)
  for _, item in ipairs(list) do
    local frame, info = item.frame, item.info
    ---@cast frame AgioThemePaintedFrame
    local ok, err = pcall(function()
      -- The parts of the previous colour (a gradient, a shadow, a ring) are hidden first: a role only shows the parts it paints.
      ClearPaint(frame)
      applyRole(frame, info.role, info.opts)
      if frame._twBgAlpha ~= nil then
        Theme.SetBackgroundAlpha(frame, frame._twBgAlpha)
      end
    end)
    if not ok and IsNewRepaintFailure(info.role, err) and ns.Log then
      ns.Log("error", "theme", "repaint.failed", "Theme repaint failed for one frame; the others are repainted", { role = info.role, error = tostring(err) })
    end
  end
end

--- Session-only opacity (never saved, never written to the configuration): while it is on, every window and container is
--- painted opaque whatever uiTransparency says. The QA tester and its captures, the offline viewer and the smoke run use it.
---@param on boolean
function Theme.SetOpaque(on)
  local v = on == true
  if v == sessionOpaque then
    return
  end
  sessionOpaque = v
  Theme._RepaintAll()
end

--- True while Theme.SetOpaque is on.
---@return boolean
function Theme.IsOpaque()
  return sessionOpaque
end

--- Keeps a frame's own opacity (Farm's window: its farmWindowAlpha is its only opacity). The frame and everything inside it
--- take no window transparency. Repaints the painted frames, since the frame may already have been painted as a window.
---@param frame Frame
function Theme.SetOwnOpacity(frame)
  if type(frame) ~= "table" then
    return
  end
  ---@cast frame AgioThemePaintedFrame
  frame._agioTransp = TRANSP_OPAQUE
  Theme._RepaintAll()
end

--- The window transparency alphas in force now: the window's fill, a panel's fill and a frame's fill (1 when opaque).
---@return number windowFactor
---@return number panelFactor
---@return number frameFactor
function Theme.TransparencyFactors()
  local p = TransparencyDegree()
  if sessionOpaque or not p then
    return 1, 1, 1
  end
  return 1 - p / 100, 1 - SHARE.panel, 1 - SHARE.frame
end

-- A change of the switch or of the degree updates only background alpha and window gradient visibility (no fonts, no relayout).
if ns.Events and ns.Events.On then
  ns.Events.On("CONFIG_CHANGED", function(key)
    if key == "uiTransparency" or key == "uiTransparencyPct" then
      Theme._RepaintTransparency(true)
    end
  end)
end

--- Sets the active state of a button or tab (its component repaints with it).
---@param frame table
---@param active boolean
---@return boolean
function Theme.SetActive(frame, active)
  if not frame then
    return false
  end
  frame._active = active and true or false
  if frame._role then
    local disabled = frame.IsEnabled and not frame:IsEnabled()
    local opts = { active = frame._active, hover = frame._hover, disabled = disabled }
    Theme.Paint(frame, frame._role, opts)
    if frame._label and Theme.Text and Theme.Text.Apply then
      if frame._role == "tab" then
        Theme.Text.Apply(frame._label, "tab", frame._active and "acc" or "dim")
      elseif frame._role == "seg" then
        -- Prototype .sg button.on: the active option is filled with the accent and carries the dark text.
        local small = frame._variant == "small"
        Theme.Text.Apply(
          frame._label,
          frame._active and (small and "button_small_on" or "button_on") or (small and "button_small" or "body"),
          frame._active and "on" or "dim"
        )
      elseif frame._variant == "primary" then
        -- The primary button keeps the dark text on the accent fill (never the accent text on the accent fill).
        Theme.Text.Apply(frame._label, "button_on", "btpt")
      elseif frame._role == "chip" then
        -- Prototype .ch: dim at rest, the text colour when it is on.
        Theme.Text.Apply(frame._label, "body", frame._active and "text" or "dim")
      else
        -- The same weight on and off, as the button draws itself on hover (Components/Button.lua): only the colour changes.
        Theme.Text.Apply(frame._label, frame._variant == "small" and "button_small" or "body", frame._active and "acc" or "text")
      end
    end
  end
  return true
end

Theme.SetButtonActive = Theme.SetActive
Theme.SetTabActive = Theme.SetActive

-- ----------------------------------------------------------------------------
-- Tints, row stripes and the selection of a row
-- ----------------------------------------------------------------------------

-- The window keys of a tint and the token each one takes (SPEC §4.3).
local TINT_TOKENS = {
  rowEven = "stripe",
  gridHeader = "panel2",
  rowHover = "hover",
  menuSeparator = "line",
  thumb = "muted",
  line = "line",
  rule = "rule",
  track = "field",
  glow = "acct",
}

--- Colours a texture: Theme.Color(tex, token, alpha) or the window tint form Theme.Color(tex, key, r, g, b, a).
---@param tex table|nil
---@param key string
---@param r number|nil
---@param g number|nil
---@param b number|nil
---@param a number|nil
function Theme.Color(tex, key, r, g, b, a)
  if not tex then
    return
  end
  if g == nil then
    local cr, cg, cb, ca = Theme.Get(key, r)
    -- The token colour (its alpha included) is the base of the texture: SetBackgroundAlpha multiplies it instead of
    -- replacing it (SetAlpha on a texture in the client replaces the alpha of its vertex colour).
    tex._twBaseColor = { cr, cg, cb, ca }
    if tex.SetVertexColor then
      tex:SetVertexColor(cr, cg, cb, ca)
    end
    return
  end
  if not tex.SetColorTexture then
    return
  end
  -- Nothing to draw: the stripe of an odd row, or a caller that clears the texture (alpha 0).
  if key == "rowOdd" or a == 0 then
    tex:SetColorTexture(0, 0, 0, 0)
    return
  end
  local token = TINT_TOKENS[key]
  if key == "rowHover" then
    -- A highlighted row is solid with the transparency on: its tint over the panel colour.
    local sr, sg, sb = SolidRowColor("hover")
    if sr then
      tex:SetColorTexture(sr, sg, sb, 1)
      return
    end
  end
  if token then
    local tr, tg, tb, ta = Theme.Get(token)
    tex:SetColorTexture(tr, tg, tb, ta)
    return
  end
  tex:SetColorTexture(r or 1, g or 1, b or 1, a or 1)
end

Theme.Tint = Theme.Color

--- The background of a grid row: the stripe tone on even rows, transparent on odd rows (the prototype's tr:nth-child(even)).
---@param tex table
---@param even any
---@param evenAlpha number|nil
---@param oddAlpha number|nil
---@param r number|nil
---@param g number|nil
---@param b number|nil
function Theme.Stripe(tex, even, evenAlpha, oddAlpha, r, g, b)
  Theme.Color(tex, even and "rowEven" or "rowOdd", r or 0, g or 0, b or 0, even and evenAlpha or oddAlpha)
end

--- The selection of a row: the accent tint over the row and a 2 px accent bar on its left edge.
---@param tex table
---@param strength number|nil
function Theme.Selection(tex, strength)
  if not tex or not tex.SetColorTexture then
    return
  end
  local on = (strength or 1) > 0
  local ar, ag, ab = Theme.Get("acc")
  local _, _, _, acctA = Theme.Get("acct")
  local sr, sg, sb = SolidRowColor("acct")
  if sr and on then
    -- A selected row is solid with the transparency on: its tint over the panel colour.
    tex:SetColorTexture(sr, sg, sb, 1)
  else
    tex:SetColorTexture(ar, ag, ab, on and acctA or 0)
  end
  local parent = tex.GetParent and tex:GetParent() or nil
  if type(parent) ~= "table" or not parent.CreateTexture then
    return
  end
  local bar = parent._twSelBar
  if not bar then
    bar = Theme.Own(parent, parent:CreateTexture(nil, "OVERLAY"))
    parent._twSelBar = bar
  end
  bar:ClearAllPoints()
  bar:SetPoint("TOPLEFT", tex, "TOPLEFT", 0, 0)
  bar:SetPoint("BOTTOMLEFT", tex, "BOTTOMLEFT", 0, 0)
  bar:SetWidth(2)
  bar:SetColorTexture(ar, ag, ab, 1)
  bar:SetShown(on)
end
