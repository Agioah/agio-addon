-- The posting flight (#256): when the house accepts a posting, a copy of the item's icon leaves its row in Vender and flies to
-- the "Mis Subastas" entry of the navigation. Three fading copies trail it. On landing, when the entry's label FontString is on
-- screen and animations are on, a second FontString over that label blinks once in the theme's accent colour (alpha 0 -> 0.8 -> 0
-- in 0.5 s, up 0.2 s, down 0.3 s). The label itself is never touched. Every progress is linear time (Motion.Progress with
-- opts.linear); the curves are written below. The flight runs on Motion.Progress (one run per copy, no work while idle) and the
-- copies and the trail are pooled. It ends when the copies go back to the pool. Nothing moves when the animations are off or the
-- entry is not on screen, and a flight never blocks or delays a click.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class AgioSaleMotion
local SaleMotion = {}
Agio.UI.SaleMotion = SaleMotion

local FLY_SEC = 0.95 -- the whole flight: the lift, then the travel
local LIFT_END = 0.16 -- the lift is the first 16 % of the flight: the copy grows on its start
local LIFT_SCALE = 1.5 -- the copy's scale at the end of the lift (the travel starts there)
local END_SCALE = 0.7 -- the copy's scale when it reaches the entry
local HOLD_END = 0.92 -- the copy stays fully opaque until 92 % of the flight, then fades out
local COPY = 32 -- the copy's size (the icon of the row, larger than the old 24)
local TRAIL_DELAY = 0.05 -- trail copy k shows the flight k times this much earlier (0.05, 0.10, 0.15)
local TRAIL_ALPHA = { 0.45, 0.30, 0.15 } -- each trail copy's alpha, as a share of the main copy's alpha
local MAIN_LEVEL = 20 -- the main copy is drawn above its trail (TRAIL_LEVEL)
local TRAIL_LEVEL = 19
local CONTROL_LIFT = 120 -- the curve's control point is raised (screen up) by this much at most, or by CONTROL_RATIO of the
local CONTROL_RATIO = 0.25 -- distance from the start to the aim, whichever is smaller
local BLINK_SEC = 0.5 -- the whole landing blink of the entry's text
local BLINK_UP_SEC = 0.2 -- rise: alpha 0 -> BLINK_PEAK (down takes the remaining 0.3 s)
local BLINK_PEAK = 0.8 -- peak alpha of the blink FontString

local pool = {} -- frames not in use (they are reused, never destroyed)
local flying = {} -- main copies flying now, in the order they started (FlyingCopies)
local trailsOf = setmetatable({}, { __mode = "k" }) -- main copy -> its trail copies, while it flies
local blinksOf = setmetatable({}, { __mode = "k" }) -- label FontString -> { fs: FontString, driver: Frame }
local targetOf = nil -- the function that returns the flight's aim and optional label FontString

--- Sets the function that returns where a flight lands. It returns the aim frame (the entry, its counter or the bar) and,
--- optionally as the second value, the entry's label FontString to blink on landing (nil for no blink). It is read at each
--- flight; nil clears it.
---@param fn (fun(): Frame|nil, FontString|nil)|nil
function SaleMotion.SetTarget(fn)
	targetOf = type(fn) == "function" and fn or nil
end

local function Shown(frame)
	return frame ~= nil and frame.IsVisible ~= nil and frame:IsVisible() and true or false
end

-- The centre of a frame in UIParent's units, so a copy can be anchored to UIParent.
local function CentreOf(frame)
	local x, y = frame:GetCenter()
	if not x or not y then
		return nil, nil
	end
	local k = (frame:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
	return x * k, y * k
end

-- Puts a copy at (x, y) in UIParent's units with scale s, both set together. The client reads the offset of SetPoint in the
-- frame's own scaled units, so the offset is the wanted place divided by the scale: the copy stands where x, y say at any s.
local function Move(copy, x, y, s)
	copy:SetScale(s)
	copy:ClearAllPoints()
	copy:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / s, y / s)
end

---@class AgioSaleCopy: Frame
---@field _tex Texture the copied icon

-- A frame for a copy: a pooled one when there is one, else a new one. Its draw level is set for its role (main or trail).
---@return AgioSaleCopy
local function Acquire(level)
	local copy = nil
	local n = #pool
	if n > 0 then
		copy = pool[n]
		pool[n] = nil
	else
		local f = CreateFrame("Frame", nil, UIParent)
		---@cast f AgioSaleCopy
		f:SetSize(COPY, COPY)
		f:SetFrameStrata("TOOLTIP")
		f:EnableMouse(false)
		f._tex = f:CreateTexture(nil, "ARTWORK")
		f._tex:SetAllPoints(f)
		copy = f
	end
	copy:SetFrameLevel(level)
	return copy
end

-- Hides a frame and puts it back in the pool, plain (alpha 1, scale 1).
local function Park(copy)
	copy:Hide()
	copy:SetAlpha(1)
	copy:SetScale(1)
	pool[#pool + 1] = copy
end

local function Release(copy)
	for i = #flying, 1, -1 do
		if flying[i] == copy then
			table.remove(flying, i)
			break
		end
	end
	local trails = trailsOf[copy]
	if trails then
		trailsOf[copy] = nil
		for i = 1, #trails do
			Park(trails[i])
		end
	end
	Park(copy)
end

--- The main copies flying now, in the order they started (a read for the tests and the QA; the list is not to be changed).
---@return AgioSaleCopy[]
function SaleMotion.FlyingCopies()
	return flying
end

--- The trail copies of a flying main copy (a read for the tests and the QA; nil when it does not fly).
---@param copy AgioSaleCopy
---@return AgioSaleCopy[]|nil
function SaleMotion.TrailsOf(copy)
	return trailsOf[copy]
end

--- The frames waiting in the pool (a read for the tests and the QA).
---@return integer
function SaleMotion.Pooled()
	return #pool
end

-- One debug line per reason a flight does not start (the owner's diagnostics of #256). Nothing personal goes in it.
local function Skipped(reason)
	Agio.Log("debug", "sale.motion", "flight.skipped", "No posting flight", { reason = reason })
end

-- Live accent colour from the theme store ("acc").
local function AccentColor()
	if Agio.Theme then
		if type(Agio.Theme.Get) == "function" then
			local r, g, b = Agio.Theme.Get("acc")
			if type(r) == "number" and type(g) == "number" and type(b) == "number" then
				return r, g, b
			end
		end
		if type(Agio.Theme.Token) == "function" then
			local acc = Agio.Theme.Token("acc")
			if type(acc) == "table" and type(acc[1]) == "number" then
				return acc[1], acc[2] or 0, acc[3] or 0
			end
		end
	end
	return 1, 0.82, 0
end

-- Alpha of the landing blink at linear progress p (0 -> BLINK_PEAK in BLINK_UP_SEC, then back to 0).
local function BlinkAlphaAt(p)
	local t = p * BLINK_SEC
	if t <= BLINK_UP_SEC then
		return BLINK_PEAK * (t / BLINK_UP_SEC)
	end
	return BLINK_PEAK * (1 - (t - BLINK_UP_SEC) / (BLINK_SEC - BLINK_UP_SEC))
end

---@class AgioSaleBlink
---@field fs FontString the overlay text drawn over the entry's label
---@field driver Frame small hidden-when-idle helper frame owning the Progress run

-- Builds (once per label) the overlay FontString and its helper frame on the label's own parent frame.
---@param label FontString
---@return AgioSaleBlink|nil
local function EnsureBlink(label)
	local existing = blinksOf[label]
	if existing then
		return existing
	end
	local parent = label.GetParent and label:GetParent() or nil
	if not parent or type(parent.CreateFontString) ~= "function" or type(_G.CreateFrame) ~= "function" then
		return nil
	end
	local driver = _G.CreateFrame("Frame", nil, parent)
	if not driver then
		return nil
	end
	driver:SetSize(1, 1)
	driver:EnableMouse(false)
	driver:Hide()
	local fs = parent:CreateFontString(nil, "OVERLAY")
	if not fs then
		return nil
	end
	fs:Hide()
	local blink = { fs = fs, driver = driver }
	blinksOf[label] = blink
	return blink
end

-- Syncs the overlay FontString to the label's current font, justification, anchor and text without touching the label.
---@param blink AgioSaleBlink
---@param label FontString
local function SyncBlink(blink, label)
	local fs = blink.fs
	if label.GetFontObject and fs.SetFontObject then
		local fo = label:GetFontObject()
		if fo then
			fs:SetFontObject(fo)
		end
	end
	if label.GetFont and fs.SetFont then
		local file, size, flags = label:GetFont()
		if file and size then
			fs:SetFont(file, size, flags)
		end
	end
	local justH = (label.GetJustifyH and label:GetJustifyH()) or "CENTER"
	local justV = (label.GetJustifyV and label:GetJustifyV()) or "MIDDLE"
	if fs.SetJustifyH then
		fs:SetJustifyH(justH)
	end
	if fs.SetJustifyV then
		fs:SetJustifyV(justV)
	end
	local point = (justH == "LEFT" or justH == "RIGHT") and justH or "CENTER"
	fs:ClearAllPoints()
	fs:SetPoint(point, label, point, 0, 0)
	if label.GetText and fs.SetText then
		fs:SetText(label:GetText() or "")
	end
	local r, g, b = AccentColor()
	if fs.SetTextColor then
		fs:SetTextColor(r, g, b, 1)
	end
end

-- Hides the blink FontString and parks its helper frame idle.
---@param blink AgioSaleBlink
local function HideBlink(blink)
	blink.fs:SetAlpha(0)
	blink.fs:Hide()
	blink.driver:Hide()
end

-- Starts (or restarts) the one short accent blink over the entry's label FontString.
---@param label FontString|nil
local function BlinkLabel(label)
	if not label or not Agio.Motion.AnimationsEnabled() or not Shown(label) then
		return
	end
	local blink = EnsureBlink(label)
	if not blink then
		return
	end
	SyncBlink(blink, label)
	blink.fs:SetAlpha(0)
	blink.fs:Show()
	blink.driver:Show()
	Agio.Motion.Progress(blink.driver, BLINK_SEC, function(p)
		if p >= 1 or not Shown(label) then
			HideBlink(blink)
			return
		end
		blink.fs:SetAlpha(BlinkAlphaAt(p))
	end, { linear = true })
end

--- Where a flight starts: the first of `sources` (each { frame, icon }) that is on screen now and has an icon, as its centre in
--- UIParent's units and its icon. The record is read at the click, so the flight does not depend on the row still being there
--- when the answer comes. Nil when none of them can start one; the reason is written when the flight is asked for (FlyFrom).
---@param sources { frame: Frame|nil, icon: any }[]
---@return table|nil start { x: number, y: number, icon: any }
function SaleMotion.Start(sources)
	for i = 1, #sources do
		local src = sources[i]
		if src.icon ~= nil and Shown(src.frame) then
			local x, y = CentreOf(src.frame)
			if x and y then
				return { x = x, y = y, icon = src.icon }
			end
		end
	end
	return nil
end

-- Smoothstep and ease-out of the curves (Motion owns them, so the notice uses the same ones).
local Out = Agio.Motion.Out
local Smooth = Agio.Motion.Smooth

-- The pose of a flight at linear progress p, written to these three values (no table is made per frame).
local poseX, poseY, poseS = 0, 0, 1

-- f = { x0, y0 (the start), x1, y1 (the aim), cx, cy (the control point of the curve) }.
local function PoseAt(f, p)
	if p <= LIFT_END then
		poseX, poseY = f.x0, f.y0
		poseS = 1 + (LIFT_SCALE - 1) * Out(p / LIFT_END)
		return
	end
	local e = Smooth((p - LIFT_END) / (1 - LIFT_END))
	local w = 1 - e
	poseX = w * w * f.x0 + 2 * w * e * f.cx + e * e * f.x1
	poseY = w * w * f.y0 + 2 * w * e * f.cy + e * e * f.y1
	poseS = LIFT_SCALE + (END_SCALE - LIFT_SCALE) * e
end

-- The main copy's alpha at progress p: full until HOLD_END, then linear to 0 at the end.
local function AlphaAt(p)
	if p < HOLD_END then
		return 1
	end
	return 1 - (p - HOLD_END) / (1 - HOLD_END)
end

-- One frame of a flight at linear progress p: the main copy, its three trail copies (each one delayed by TRAIL_DELAY, hidden
-- while its delayed progress is still in the lift), and returning them to the pool when the flight ends.
---@param copy AgioSaleCopy
---@param trails AgioSaleCopy[]
---@param f table
---@param p number
local function DrawFlight(copy, trails, f, p)
	PoseAt(f, p)
	Move(copy, poseX, poseY, poseS)
	local alpha = AlphaAt(p)
	copy:SetAlpha(alpha)
	for k = 1, #trails do
		local trail = trails[k]
		local pk = p - TRAIL_DELAY * k
		if pk > LIFT_END then
			PoseAt(f, pk)
			Move(trail, poseX, poseY, poseS)
			trail:SetAlpha(TRAIL_ALPHA[k] * alpha)
			trail:Show()
		else
			trail:Hide()
		end
	end
	if p >= 1 then
		Release(copy)
		if targetOf then
			local _, label = targetOf()
			BlinkLabel(label)
		end
	end
end

--- Flies a copy of the start's icon from its place to the aim of the target (the copy is above every window: TOOLTIP strata,
--- the Auction House window is HIGH), with three trail copies behind it. Returns false, and writes one debug line with the
--- reason, when the start is missing, the animations are off, or the target is not on screen (the window closed, or the entry
--- and its bar are hidden). It never errors and never waits: the flight runs on Motion.Progress.
---@param start table|nil a record from Start
---@return boolean flying
function SaleMotion.FlyFrom(start)
	if not Agio.Motion.AnimationsEnabled() then
		Skipped("animations_off")
		return false
	end
	if type(start) ~= "table" or start.x == nil or start.icon == nil then
		Skipped("no_source")
		return false
	end
	local aim = nil
	if targetOf then
		aim = targetOf()
	end
	if not Shown(aim) then
		Skipped("no_aim")
		return false
	end
	local x1, y1 = CentreOf(aim)
	if not (x1 and y1) then
		Skipped("no_aim")
		return false
	end
	local x0, y0 = start.x, start.y
	local dist = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0))
	local f = {
		x0 = x0,
		y0 = y0,
		x1 = x1,
		y1 = y1,
		cx = (x0 + x1) / 2,
		cy = (y0 + y1) / 2 + math.min(CONTROL_LIFT, CONTROL_RATIO * dist),
	}
	local copy = Acquire(MAIN_LEVEL)
	copy._tex:SetTexture(start.icon)
	local trails = {}
	for k = 1, #TRAIL_ALPHA do
		local trail = Acquire(TRAIL_LEVEL)
		trail._tex:SetTexture(start.icon)
		trail:Hide()
		trails[k] = trail
	end
	trailsOf[copy] = trails
	flying[#flying + 1] = copy
	Agio.Motion.Progress(copy, FLY_SEC, function(p)
		DrawFlight(copy, trails, f, p)
	end, { linear = true })
	return true
end

--- Flies a copy of `icon` from `source` (a frame whose centre is the start) to the aim of the target: Start, then FlyFrom.
---@param source Frame the row's icon box (the copy starts at its centre)
---@param icon any the icon's texture (a path or a file id, as GetTexture returns it)
---@return boolean flying
function SaleMotion.Fly(source, icon)
	return SaleMotion.FlyFrom(SaleMotion.Start({ { frame = source, icon = icon } }))
end

return SaleMotion
