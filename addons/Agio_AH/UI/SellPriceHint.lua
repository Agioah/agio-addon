-- The Sell view's price hints: the player's price line ("Tu precio") in the competition list, which marks where the posting
-- lands, and the tooltip of Publicar on hover: its action name when the label is hidden, then the reason it is disabled.
-- The price box opens on the lowest price for sale (SellPlanner.OpeningPrice, #160); nothing here chooses a price or
-- posts an auction.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class AHSellPriceHint
---@class AHHintLine: Frame
---@field _rule Texture the rule across the line
---@field _tagBox Frame the tag's box
---@field _tagFill Texture the tag's solid fill under its edge
---@field _tag FontString the tag text (Tu precio)
---@field _top number|nil the place the line was last put at (from the list's top)
---@field _syncSize fun()|nil re-measures the slot height and tag width after font changes

local SellPriceHint = {}
Agio.UI.SellPriceHint = SellPriceHint

local SLIDE_SEC = 0.22 -- the price line's slide when a competition row copies its price (the prototype's 220 ms)
local TAG_PAD = 6 -- the padding of the "Tu precio" tag on each side of its text
local TAG_MIN_H = 16 -- the tag's height at the default text size (#264)

local function Text(key, ...)
	return Agio.Strings.T("ah", key, ...)
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		sell_here_tag = { es = "Tu precio", en = "Your price" },
		sell_post_busy = {
			es = "Hay una subasta en curso; espera a que se confirme.",
			en = "An auction is being posted; wait until it is confirmed.",
		},
		sell_post_client_wait = {
			es = "El cliente aún no admite otra subasta; espera un momento.",
			en = "The client is not ready for another auction yet; wait a moment.",
		},
	})
end

-- The tooltip in use: the frame that shows it. Its readers give its lines now (action name, then reason), or none.
-- A frame that is hidden, or that the pointer leaves, drops it.
local reasonOwner = nil
-- The readers of each frame that shows a tooltip (weak keys: a frame that is gone takes its readers with it).
local reasonStates = setmetatable({}, { __mode = "k" })

local function DropReason(frame)
	if reasonOwner == frame then
		reasonOwner = nil
		Agio.Theme.Tooltip.Hide()
	end
end

local function ShowReasonFor(frame)
	local state = reasonStates[frame]
	local lines = {}
	local name = state and state.name and state.name() or nil
	if name then
		lines[#lines + 1] = name
	end
	local reason = state and state.reason and state.reason() or nil
	if reason then
		lines[#lines + 1] = reason
	end
	if #lines == 0 then
		DropReason(frame)
		return
	end
	reasonOwner = frame
	Agio.Theme.Tooltip.ShowLines(frame, lines)
end

--- Makes `frame` show the reason it is disabled while the pointer is over it; enabled, it shows nothing. `reason` is a function
--- returning the reason text or nil, read at each show. `name` (optional) returns the action name, shown first, or nil
--- when there is none to show (the frame keeps its visible label). Hooks only: the frame keeps its own scripts.
---@param frame Frame
---@param reason fun(): string|nil
---@param name (fun(): string|nil)|nil
function SellPriceHint.BindReason(frame, reason, name)
	reasonStates[frame] = { reason = reason, name = name }
	frame:HookScript("OnEnter", function(self)
		ShowReasonFor(self)
	end)
	frame:HookScript("OnLeave", function(self)
		DropReason(self)
	end)
	frame:HookScript("OnHide", function(self)
		DropReason(self)
	end)
end

--- Called whenever the state of the frame changes (the price, the quantity, the selection): an open reason follows its new text,
--- or closes when the frame is enabled or no longer holds the pointer. It never keeps an old text.
function SellPriceHint.RefreshReason()
	local frame = reasonOwner
	if not frame then
		return
	end
	if frame:IsShown() and frame:IsMouseOver() then
		ShowReasonFor(frame)
	else
		DropReason(frame)
	end
end

--- Height of the thin "Tu precio" slot (#264), which the tag fills: 16 px at the default text size (and the smaller one),
--- then one more px per step of the text size, as the tag's text grows. It reads only the text size, so the list lays its
--- rows out with the same height before and after the line is first drawn.
---@return number
function SellPriceHint.HereLineHeight()
	return TAG_MIN_H + math.max(0, Agio.Theme.Text.FontOffset() - 1)
end

--- The player's price line ("Tu precio") of the competition list: a thin slot exactly as tall as its tag (#264),
--- with a 1 px accent rule running through its middle and the tag filling it (no extra space above or below).
--- The slot takes the pointer for its wheel, which scrolls the list it sits in; it takes no click and shows no tooltip.
--- `parent` is the competition box; the caller places it with PlaceHereLine.
---@param parent Frame
---@return AHHintLine line
function SellPriceHint.CreateHereLine(parent)
	local Theme = Agio.Theme
	local line = CreateFrame("Frame", nil, parent)
	---@cast line AHHintLine
	line:EnableMouse(true)
	line:EnableMouseWheel(true)
	line:SetScript("OnMouseWheel", function(_, delta)
		local list = parent:GetScript("OnMouseWheel")
		if list then
			list(parent, delta)
		end
	end)
	line:Hide()
	line._rule = line:CreateTexture(nil, "ARTWORK")
	line._rule:SetHeight(1)
	line._rule:SetPoint("LEFT", line, "LEFT", 0, 0)
	line._rule:SetPoint("RIGHT", line, "RIGHT", 0, 0)
	local acc = Theme.Token("acc")
	Theme.Color(line._rule, "acc", acc[1], acc[2], acc[3], 1)
	line._tagBox = CreateFrame("Frame", nil, line)
	line._tagBox:SetPoint("LEFT", line, "LEFT", 8, 0)
	Theme.Paint(line._tagBox, "badge.acc", { outline = true })
	-- The prototype's .sl-here span has a solid panel fill under its accent edge: the rule does not show through the tag.
	line._tagFill = line._tagBox:CreateTexture(nil, "BACKGROUND")
	line._tagFill:SetPoint("TOPLEFT", line._tagBox, "TOPLEFT", 1, -1)
	line._tagFill:SetPoint("BOTTOMRIGHT", line._tagBox, "BOTTOMRIGHT", -1, 1)
	local panel = Theme.Token("panel2")
	Theme.Color(line._tagFill, "panel2", panel[1], panel[2], panel[3], 1)
	line._tag = Theme.CreateText(line._tagBox, "badge", 10)
	line._tag:SetPoint("CENTER", line._tagBox, "CENTER", 0, 0)
	line._tag:SetJustifyH("CENTER")
	line._tag:SetWordWrap(false)
	line._tag:SetText(Text("sell_here_tag"))
	local text = Theme.Token("text")
	line._tag:SetTextColor(text[1], text[2], text[3], 1)
	local function SyncSize()
		local h = SellPriceHint.HereLineHeight()
		line:SetHeight(h)
		line._tagBox:SetHeight(h)
		line._rule:ClearAllPoints()
		line._rule:SetPoint("LEFT", line, "LEFT", 0, 0)
		line._rule:SetPoint("RIGHT", line, "RIGHT", 0, 0)
		line._rule:SetPoint("TOP", line, "TOP", 0, -math.floor(h / 2))
		line._tagBox:SetWidth((Theme.MeasureText(line._tag, 60) or 60) + 2 * TAG_PAD)
	end
	SyncSize()
	line._syncSize = SyncSize
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(SyncSize)
	end
	return line
end

--- Places the price line at `top` (its offset under the top of `box`), spanning the box to its right pad. With `slide`
--- set and the line already placed at another top, it slides there from its old place (a Motion.Progress run: translation
--- only, 220 ms; with the animations off it lands at once).
---@param line AHHintLine
---@param box Frame
---@param top number
---@param rightPad number
---@param slide boolean|nil
function SellPriceHint.PlaceHereLine(line, box, top, rightPad, slide)
	local from = line._top
	line._top = top
	local function Place(y)
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -y)
		line:SetPoint("TOPRIGHT", box, "TOPRIGHT", rightPad, -y)
	end
	if slide and from and from ~= top and line:IsShown() then
		Agio.Motion.Progress(line, SLIDE_SEC, function(p)
			Place(top + (from - top) * (1 - p))
		end)
	elseif from == top and Agio.Motion.IsProgressing(line) then
		-- A slide to this same place is still running (the list draws again in the same click): let it finish.
		return
	else
		Agio.Motion.CancelProgress(line)
		Place(top)
	end
end

return SellPriceHint
