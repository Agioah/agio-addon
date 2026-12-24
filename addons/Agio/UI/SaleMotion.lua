-- The posting flight (#256): when the house accepts a posting, a copy of the item's icon leaves its row in Vender and flies to
-- the "Mis Subastas" entry of the navigation; the entry then jumps once. The flight runs on Motion.Progress (one shared driver,
-- no work while idle) and the copies are pooled. The jump is a Scale animation group of the entry, built once per entry and
-- reused (visual only: it moves nothing and changes no layout). Nothing moves when the animations are off or the entry is not
-- on screen, a flight never blocks or delays a click, and the client without the animation API gets no jump and no error.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class AgioSaleMotion
local SaleMotion = {}
Agio.UI.SaleMotion = SaleMotion

local FLY_SEC = 0.45 -- the flight (the prototype's flyCopy)
local JUMP_SEC = 0.2 -- the landing jump of the entry (scale 1 -> 1.3 -> 1), two halves of this length
local COPY = 24 -- the copy's size: the 24 px icon box of the row
local LANDING_PEAK = 0.3 -- the entry grows by this much at the jump's peak

local pool = {} -- copies not in use (their frames are reused, never destroyed)
local flying = {} -- copies flying now, in the order they started
local targetOf = nil -- the function that returns the flight's aim and the frame that jumps (set by the window that owns it)
local jumps = setmetatable({}, { __mode = "k" }) -- entry frame -> its jump group, or false when the client has none

--- Sets the function that returns where a flight lands and what jumps when it does. It returns two values: the aim frame
--- (the entry, its counter or the bar) and the frame that jumps (a button), or nil for no jump (the bar fallback). It is
--- read at each flight; nil clears it.
---@param fn fun(): Frame|nil, Frame|nil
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

---@return AgioSaleCopy
local function Acquire()
	local n = #pool
	if n > 0 then
		local reused = pool[n]
		pool[n] = nil
		return reused
	end
	local f = CreateFrame("Frame", nil, UIParent)
	---@cast f AgioSaleCopy
	f:SetSize(COPY, COPY)
	f:SetFrameStrata("TOOLTIP")
	f:EnableMouse(false)
	f._tex = f:CreateTexture(nil, "ARTWORK")
	f._tex:SetAllPoints(f)
	return f
end

local function Release(copy)
	copy:Hide()
	copy:SetAlpha(1)
	copy:SetScale(1)
	for i = #flying, 1, -1 do
		if flying[i] == copy then
			table.remove(flying, i)
			break
		end
	end
	pool[#pool + 1] = copy
end

--- The copies flying now, in the order they started (a read for the tests and the QA; the list is not to be changed).
---@return AgioSaleCopy[]
function SaleMotion.FlyingCopies()
	return flying
end

--- The copies waiting in the pool (a read for the tests and the QA).
---@return integer
function SaleMotion.Pooled()
	return #pool
end

-- Ease-in-out (smoothstep): slow at both ends of the straight flight.
local function Ease(p)
	return p * p * (3 - 2 * p)
end

-- The copy's scale at flight progress p: 1 -> 0.6 by 80 % of the flight, then 0.6 -> 0.3 while it fades out.
local function ScaleAt(p)
	if p < 0.8 then
		return 1 - 0.4 * (p / 0.8)
	end
	return 0.6 - 0.3 * ((p - 0.8) / 0.2)
end

-- Builds the jump group of an entry once: two Scale steps, 1 -> peak and peak -> 1, centred on the frame. Nil (and cached as
-- false) when the client has no animation group or no scale animation: the entry then does not jump, and nothing errors.
---@param entry Frame
---@return AnimationGroup|nil
local function JumpGroupOf(entry)
	local cached = jumps[entry]
	if cached ~= nil then
		return cached or nil
	end
	jumps[entry] = false
	if type(entry.CreateAnimationGroup) ~= "function" then
		return nil
	end
	local ok, group = Agio.SafeCall("saleMotion", "jump.createGroup", entry.CreateAnimationGroup, entry)
	if not ok or not group then
		return nil
	end
	local up = group:CreateAnimation("Scale")
	local down = group:CreateAnimation("Scale")
	if up.SetScaleFrom == nil or up.SetScaleTo == nil or down.SetScaleFrom == nil or down.SetScaleTo == nil then
		return nil
	end
	local peak = 1 + LANDING_PEAK
	local half = JUMP_SEC / 2
	up:SetOrder(1)
	up:SetDuration(half)
	up:SetScaleFrom(1, 1)
	up:SetScaleTo(peak, peak)
	down:SetOrder(2)
	down:SetDuration(half)
	down:SetScaleFrom(peak, peak)
	down:SetScaleTo(1, 1)
	for _, anim in ipairs({ up, down }) do
		if anim.SetOrigin ~= nil then
			anim:SetOrigin("CENTER", 0, 0)
		end
		if anim.SetSmoothing then
			anim:SetSmoothing(anim == up and "OUT" or "IN")
		end
	end
	jumps[entry] = group
	return group
end

--- The landing jump of an entry: scale 1 -> 1.3 -> 1 in JUMP_SEC, played once. Nothing happens when the entry is not on screen
--- or the client has no scale animation for it.
---@param entry Frame|nil
function SaleMotion.Land(entry)
	if not entry or not Shown(entry) then
		return
	end
	local group = JumpGroupOf(entry)
	if group then
		group:Play()
	end
end

-- One debug line per reason a flight does not start (the owner's diagnostics of #256). Nothing personal goes in it.
local function Skipped(reason)
	Agio.Log("debug", "sale.motion", "flight.skipped", "No posting flight", { reason = reason })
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

--- Flies a copy of the start's icon from its place to the aim of the target (the copy is above every window: TOOLTIP strata,
--- the Auction House window is HIGH). Returns false, and writes one debug line with the reason, when the start is missing, the
--- animations are off, or the target is not on screen (the window closed, or the entry and its bar are hidden). It never
--- errors and never waits: the flight runs on Motion.Progress.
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
	local aim, jumper = nil, nil
	if targetOf then
		aim, jumper = targetOf()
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
	local copy = Acquire()
	copy._tex:SetTexture(start.icon)
	copy:SetAlpha(1)
	Move(copy, x0, y0, 1)
	copy:Show()
	flying[#flying + 1] = copy
	Agio.Motion.Progress(copy, FLY_SEC, function(p)
		local e = Ease(p)
		local s = ScaleAt(p)
		Move(copy, x0 + (x1 - x0) * e, y0 + (y1 - y0) * e, s)
		copy:SetAlpha(p < 0.8 and 1 or (1 - (p - 0.8) / 0.2))
		if p >= 1 then
			Release(copy)
			SaleMotion.Land(jumper)
		end
	end)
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
