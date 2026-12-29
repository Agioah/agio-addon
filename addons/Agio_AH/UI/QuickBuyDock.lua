local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- QuickBuyDock: the two gestures of the buy lists window (QuickBuyList.lua) that do not touch its content.
--   * The roll: minimising and opening the window slide its width in ROLL_SEC, with an ease-out end. The edge that is
--     anchored to the Auction House stays where it is, and nothing is laid out per frame (the window lays itself out
--     once, when the roll ends). A start during a roll turns it back from the width it has now. The window is never
--     clipped: the client keeps a clip area after a roll, which cut the window after a move. While it rolls, the content
--     is hidden instead (onRoll), and the window shows it again when the roll ends.
--   * The drag: a press on the title bar (or on the strip when minimised) that moves the cursor past DRAG_PX shows, in
--     the accent colour, the side of the Auction House the window would dock to (the half under the cursor, with the
--     size the window has now). Releasing docks it there; a press that never moves is a plain click.
-- The module owns no window state: the window passes its frame and its callbacks in.
local Dock = {}
Agio.UI.QuickBuyDock = Dock

Dock.ROLL_SEC = 0.2
Dock.STRIP_W = 44 -- the width of the minimised strip
Dock.DRAG_PX = 6 -- the cursor must move this far (UI units) before a press becomes a drag
Dock.HILITE_ALPHA = 0.32 -- the accent colour of the dock highlight

local function Log(level, event, message, fields)
	if Agio.Log then
		Agio.Log(level, "ah.quick", event, message, fields or {})
	end
end

--- The ease of a roll: ease-out cubic (fast start, smooth end). t runs from 0 to 1.
---@param t number
---@return number
function Dock.Ease(t)
	if t <= 0 then
		return 0
	end
	if t >= 1 then
		return 1
	end
	local u = 1 - t
	return 1 - u * u * u
end

--- The roller of a window frame: Start(target) rolls its width to target; Cancel() stops it where it is (a window that
--- hides). onEnd(target) runs when a roll reaches its target, once. A roll that is already at its target ends at once.
--- onRoll() runs when a roll starts from rest (not when a running roll turns back, and not when it ends at once): the
--- window hides its content there, because the frame itself is never clipped. A cancelled roll runs no onEnd and no
--- onRoll again: the window shows its content when it is opened again.
---@class AgioQuickRoller
---@field Start fun(to: number)
---@field Cancel fun()
---@field IsRunning fun(): boolean

---@param frame Frame
---@param onEnd fun(target: number)
---@param onRoll fun()|nil
---@return AgioQuickRoller roller
function Dock.NewRoller(frame, onEnd, onRoll)
	local roller = {}
	local running = false
	local from, target, elapsed = 0, 0, 0

	local function Stop()
		running = false
		frame:SetScript("OnUpdate", nil)
	end

	local function Step(_, dt)
		elapsed = elapsed + (dt or 0)
		local t = elapsed / Dock.ROLL_SEC
		if t >= 1 then
			Stop()
			frame:SetWidth(target)
			Log("debug", "dock.roll.end", "Quick buy list roll ended", { width = target })
			onEnd(target)
			return
		end
		frame:SetWidth(from + (target - from) * Dock.Ease(t))
	end

	--- Rolls the window to width `to` from the width it has now.
	---@param to number
	function roller.Start(to)
		from = frame:GetWidth() or to
		target = to
		elapsed = 0
		if math.abs(from - to) < 0.5 then
			Stop()
			frame:SetWidth(to)
			onEnd(to)
			return
		end
		if not running then
			running = true
			frame:SetScript("OnUpdate", Step)
			if onRoll then
				onRoll()
			end
		end
		Log("debug", "dock.roll.start", "Quick buy list roll started", { from = from, to = to })
	end

	--- Stops the roll that runs where it is, with no onEnd (the window hides in the middle of it).
	function roller.Cancel()
		if running then
			Stop()
		end
	end

	---@return boolean
	function roller.IsRunning()
		return running
	end

	return roller
end

--- The drag that moves a window from one side of the Auction House to the other. opts:
---   frame        the window (its width is the size the highlight shows)
---   house()      the Auction House frame, or nil
---   gap          the gap between the window and the Auction House (px)
---   onDock(side) the release after a drag, with "left" or "right"
---   onEnd()      every release of a press, after its click or drop (no more than once per press)
--- Attach(grab, onClick) makes a frame a grip of the drag: a left press on it that does not move is onClick(), a press that
--- moves past Dock.DRAG_PX is a drag. Cancel() ends a drag in progress without docking (the window hides).
---@class AgioQuickHighlight: Frame
---@field tex Texture

---@class AgioQuickDrag
---@field Attach fun(grab: Frame, onClick?: fun())
---@field Cancel fun()
---@field Grab fun(): Frame|nil
---@field IsDragging fun(): boolean
---@field IsPressed fun(): boolean
---@field Highlight fun(): Frame|nil

---@param opts table
---@return AgioQuickDrag drag
function Dock.NewDrag(opts)
	local drag = {}
	local press = nil -- { x, y, grab, dragging, side, onClick } while the button is down
	local hilite = nil

	local function Highlight()
		if hilite then
			return hilite
		end
		local h = _G.CreateFrame("Frame", nil, _G.UIParent) --[[@as AgioQuickHighlight]]
		h:SetFrameStrata("DIALOG")
		h:EnableMouse(false)
		local tex = h:CreateTexture(nil, "OVERLAY")
		tex:SetAllPoints(h)
		h.tex = tex
		h:Hide()
		hilite = h
		return h
	end

	--- The place the window would dock to: the side of the Auction House, with the window's size now.
	local function Place(ah, side)
		local h = Highlight()
		-- The accent is read on every placement: the look may change between two drags.
		local ar, ag, ab = Agio.Theme.Get("acc")
		Agio.Theme.Color(h.tex, "dock_target", ar, ag, ab, Dock.HILITE_ALPHA)
		h:ClearAllPoints()
		if side == "left" then
			h:SetPoint("TOPRIGHT", ah, "TOPLEFT", -opts.gap, 0)
		else
			h:SetPoint("TOPLEFT", ah, "TOPRIGHT", opts.gap, 0)
		end
		h:SetSize(opts.frame:GetWidth() or 0, ah:GetHeight() or 0)
		h:Show()
	end

	local function Cursor()
		local x, y = _G.GetCursorPosition()
		local scale = _G.UIParent:GetEffectiveScale() or 1
		if scale <= 0 then
			scale = 1
		end
		return (x or 0) / scale, (y or 0) / scale
	end

	local Release

	local function Update()
		if not press then
			return
		end
		-- The client does not always send OnMouseUp after a drag: a button that is up ends the press here.
		if _G.IsMouseButtonDown and not _G.IsMouseButtonDown("LeftButton") then
			Release()
			return
		end
		local ah = opts.house()
		if not ah then
			return
		end
		local x, y = Cursor()
		if not press.dragging then
			local dx, dy = x - press.x, y - press.y
			if dx * dx + dy * dy < Dock.DRAG_PX * Dock.DRAG_PX then
				return
			end
			press.dragging = true
			Log("debug", "dock.drag.start", "Quick buy list drag started", {})
		end
		local ahScale = (ah.GetEffectiveScale and ah:GetEffectiveScale()) or 1
		local uiScale = (_G.UIParent and _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale()) or 1
		if uiScale <= 0 then
			uiScale = 1
		end
		local ratio = ahScale / uiScale
		local mid = (((ah:GetLeft() or 0) + (ah:GetRight() or 0)) / 2) * ratio
		press.side = x < mid and "left" or "right"
		Place(ah, press.side)
	end

	--- The button went up: a drag docks to the side it shows, a press that never moved is a click. Runs once per press.
	Release = function()
		local p = press
		if not p then
			return
		end
		press = nil
		p.grab:SetScript("OnUpdate", nil)
		if p.dragging then
			if hilite then
				hilite:Hide()
			end
			if p.side and opts.onDock then
				Log("info", "dock.drag.drop", "Quick buy list dropped on a side", { side = p.side })
				opts.onDock(p.side)
			end
		elseif p.onClick then
			p.onClick()
		end
		if opts.onEnd then
			opts.onEnd()
		end
	end

	function drag.Attach(grab, onClick)
		grab:SetScript("OnMouseDown", function(self, button)
			if button ~= "LeftButton" then
				return
			end
			if press and press.grab then
				press.grab:SetScript("OnUpdate", nil)
			end
			local x, y = Cursor()
			press = { x = x, y = y, grab = self, dragging = false, side = nil, onClick = onClick }
			self:SetScript("OnUpdate", Update)
		end)
		grab:SetScript("OnMouseUp", function(self, button)
			if button ~= "LeftButton" or not press or press.grab ~= self then
				return
			end
			Release()
		end)
	end

	--- Whether a press is held on a grip (dragging or not yet past the threshold).
	function drag.IsPressed()
		return press ~= nil
	end

	--- The grip that holds the press, or nil when no button is down (for the window's state check).
	---@return Frame|nil
	function drag.Grab()
		return press and press.grab or nil
	end

	--- Ends a drag in progress without docking, and hides its highlight.
	function drag.Cancel()
		if press then
			local grab = press.grab
			press = nil
			if grab then
				grab:SetScript("OnUpdate", nil)
			end
		end
		if hilite then
			hilite:Hide()
		end
	end

	---@return boolean
	function drag.IsDragging()
		return press ~= nil and press.dragging == true
	end

	--- The highlight frame (nil until the first drag). Tests read its anchors and whether it is shown.
	---@return Frame|nil
	function drag.Highlight()
		return hilite
	end

	return drag
end

return Dock
