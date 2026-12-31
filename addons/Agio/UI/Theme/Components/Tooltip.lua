-- Tooltip component for Agio.Theme (SPEC §5.3): the item tooltip frame look (game tooltip restyle) and a small simple
-- tooltip frame.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Tooltip = {}
Theme.Tooltip = Tooltip

--- Applies the tooltip look to a frame (the game tooltip or Agio's simple tooltip).
---@param tt Frame
function Tooltip.Apply(tt)
  if not tt then
    return
  end
  Theme.Paint(tt, "tooltip")
end

--- Shows a simple tooltip anchored to `owner` with the given text.
---@param owner Frame
---@param text string
---@param anchor string|nil
function Tooltip.Show(owner, text, anchor)
  local tip = _G.GameTooltip
  if not tip or not owner then
    return
  end
  if type(tip.SetOwner) == "function" then
    tip:SetOwner(owner, anchor or "ANCHOR_TOP")
  end
  if type(tip.SetText) == "function" then
    tip:SetText(tostring(text or ""))
  end
  if type(tip.Show) == "function" then
    tip:Show()
  end
end

--- Shows a tooltip anchored to `owner` with several lines: the first is its header (the large line), the others follow in
--- the body colour and wrap. A line given as { text, muted = true } takes the muted colour. Nothing is shown for an empty
--- list.
---@param owner Frame
---@param lines (string|{ text: string, muted: boolean|nil })[]
---@param anchor string|nil
function Tooltip.ShowLines(owner, lines, anchor)
  local tip = _G.GameTooltip
  if not tip or not owner or type(lines) ~= "table" or #lines == 0 then
    return
  end
  if type(tip.SetOwner) == "function" then
    tip:SetOwner(owner, anchor or "ANCHOR_TOP")
  end
  tip:SetText(tostring(lines[1]), 1, 1, 1, 1, true)
  for i = 2, #lines do
    local line = lines[i]
    local r, g, b = 0.85, 0.85, 0.85
    if type(line) == "table" then
      if line.muted then
        r, g, b = Theme.Get("muted")
      end
      line = line.text
    end
    tip:AddLine(tostring(line), r, g, b, true)
  end
  if type(tip.Show) == "function" then
    tip:Show()
  end
end

--- Hides the game tooltip.
function Tooltip.Hide()
  local tip = _G.GameTooltip
  if tip and type(tip.Hide) == "function" then
    tip:Hide()
  end
end
