local Agio = _G.Agio or {}
_G.Agio = Agio

local Motion = {}
Agio.Motion = Motion

local DEFAULT_FADE_IN = 0.18
local DEFAULT_FADE_OUT = 0.16
local DEFAULT_PULSE_MIN = 0.45
local DEFAULT_PULSE_MAX = 1.0
local DEFAULT_PULSE_DUR = 0.65
local DEFAULT_SLIDE_Y = 12
local DEFAULT_SLIDE_DUR = 0.18

local frameSlots = setmetatable({}, { __mode = "k" })

-- Session-only suppression (Motion.SetSuppressed): never saved and never the player's preference. QA and the offline viewer
-- turn it on, so every screen they show is its final state.
local suppressed = false

-- What a running animation shows when it is cut short by the suppression: finishers[frame][slot] = fn. A new run of a slot
-- replaces its finisher; a stop or a natural end clears it, so a finished animation never sets a stale state.
local finishers = setmetatable({}, { __mode = "k" })

local function SetFinisher(frame, slot, fn)
	local slots = finishers[frame]
	if not slots then
		slots = {}
		finishers[frame] = slots
	end
	slots[slot] = fn
end

local function ClearFinisher(frame, slot)
	local slots = finishers[frame]
	if slots then
		slots[slot] = nil
	end
end

-- Progress runs (Motion.Progress): owner -> { dur, t, fn }. One shared driver frame ticks them; it has no OnUpdate when idle.
local progressRuns = setmetatable({}, { __mode = "k" })
local progressDriver = nil
-- The longest time one frame of the game may add to a run. Opening a window can take a long frame (it builds its rows), and
-- the client reports that time on the next update: counted whole, a 0.2 s fade would end before the player sees it.
local MAX_FRAME_STEP = 1 / 30
local progressHooked = setmetatable({}, { __mode = "k" })

local function IsEnabled()
	if suppressed then
		return false
	end
	if Agio.db and Agio.db.uiAnimationsEnabled ~= nil then
		return Agio.db.uiAnimationsEnabled == true
	end
	if Agio.Config and Agio.Config.Get then
		return Agio.Config.Get("uiAnimationsEnabled") ~= false
	end
	return true
end

local function CanAnimate(frame)
	return frame ~= nil and type(frame.CreateAnimationGroup) == "function"
end

local function GetSlots(frame)
	local slots = frameSlots[frame]
	if not slots then
		slots = {}
		frameSlots[frame] = slots
	end
	return slots
end

local function StopSlot(frame, slotName)
	ClearFinisher(frame, slotName)
	local slots = frameSlots[frame]
	if not slots then
		return
	end
	local group = slots[slotName]
	if group and group.Stop then
		group:Stop()
	end
end

local function ClampAlpha(v, fallback)
	if type(v) ~= "number" then
		return fallback
	end
	if v < 0 then
		return 0
	end
	if v > 1 then
		return 1
	end
	return v
end

local function ClampDuration(d, fallback)
	if type(d) ~= "number" or d <= 0 then
		return fallback
	end
	return d
end

--- The player's animations preference (uiAnimationsEnabled, read live). A window that animates on its own checks it first.
---@return boolean
function Motion.AnimationsEnabled()
	return IsEnabled()
end

---@param frame Frame
function Motion.Stop(frame)
	if not frame then
		return
	end
	finishers[frame] = nil
	local slots = frameSlots[frame]
	if not slots then
		return
	end
	for _, group in pairs(slots) do
		if group and group.Stop then
			group:Stop()
		end
	end
end

-- Ends a progress run now. Its last call fn(1) runs while the run is still registered (so RestAlpha reads the rest alpha
-- inside it); a second end of the same run, from a hide inside that call, does nothing.
local function EndRun(owner, run)
	if progressRuns[owner] ~= run or run.ending then
		return
	end
	run.ending = true
	Agio.SafeCall("motion", "progress.end", run.fn, 1)
	if progressRuns[owner] == run then
		progressRuns[owner] = nil
	end
end

local function EaseOut(t)
	local u = 1 - t
	return 1 - u * u * u
end

--- The ease-out curve of the sale animations and of Motion.Progress: out(x) = 1 - (1 - x)^3, for x from 0 to 1.
Motion.Out = EaseOut

--- The smoothstep curve of the sale animations: smooth(x) = x * x * (3 - 2 * x), for x from 0 to 1.
---@param x number
---@return number
function Motion.Smooth(x)
	return x * x * (3 - 2 * x)
end

local function Advance(step)
	local runs = {}
	for owner, run in pairs(progressRuns) do
		runs[#runs + 1] = { owner = owner, run = run }
	end
	for i = 1, #runs do
		local owner, run = runs[i].owner, runs[i].run
		if progressRuns[owner] == run then
			run.t = run.t + step
			if run.t >= run.dur then
				EndRun(owner, run)
			else
				local linearP = run.t / run.dur
				Agio.SafeCall("motion", "progress.tick", run.fn, run.linear and linearP or EaseOut(linearP))
			end
		end
	end
	if progressDriver and next(progressRuns) == nil then
		progressDriver:SetScript("OnUpdate", nil)
	end
end

-- The driver's OnUpdate: a slow frame counts as one normal frame.
local function OnProgressTick(_, elapsed)
	Advance(math.min(tonumber(elapsed) or 0, MAX_FRAME_STEP))
end

local function EnsureDriver()
	if progressDriver then
		return progressDriver
	end
	if type(_G.CreateFrame) ~= "function" then
		return nil
	end
	local ok, frame = Agio.SafeCall("motion", "progress.driver", _G.CreateFrame, "Frame")
	if ok and frame then
		progressDriver = frame
	end
	return progressDriver
end

-- A progress run ends with its owner: hiding the owner calls its last fn(1) (once).
local function HookOwner(owner)
	if progressHooked[owner] or type(owner.HookScript) ~= "function" then
		return
	end
	progressHooked[owner] = true
	owner:HookScript("OnHide", function(self)
		local run = progressRuns[self]
		if run then
			EndRun(self, run)
		end
	end)
end

--- Session-only switch of every animation (never saved, never written to uiAnimationsEnabled). Turning it on ends each
--- running animation at once in its final state: fades reach their end alpha (a closing fade is hidden), pulses stop
--- at their static look, and progress runs (bars, charts) complete with fn(1).
---@param on boolean
function Motion.SetSuppressed(on)
	on = (on == true)
	if suppressed == on then
		return
	end
	suppressed = on
	if on then
		local pending = {}
		for frame, slots in pairs(finishers) do
			for slot, fn in pairs(slots) do
				pending[#pending + 1] = { frame = frame, slot = slot, fn = fn }
			end
		end
		for i = 1, #pending do
			local item = pending[i]
			ClearFinisher(item.frame, item.slot)
			StopSlot(item.frame, item.slot)
			Agio.SafeCall("motion", "finish.slot", item.fn)
		end
		local runs = {}
		for owner, run in pairs(progressRuns) do
			runs[#runs + 1] = { owner = owner, run = run }
		end
		for i = 1, #runs do
			EndRun(runs[i].owner, runs[i].run)
		end
	end
	if Agio.Log then
		Agio.Log("info", "motion", "motion.suppressed", on and "Animations suppressed for this session" or "Animations back to the player's setting", { on = on })
	end
end

--- True while Motion.SetSuppressed is on.
---@return boolean
function Motion.IsSuppressed()
	return suppressed
end

--- Runs fn(progress) from 0 to 1 over `duration` seconds on a shared driver, and always ends with fn(1). By default the
--- progress is eased (ease-out); with opts.linear = true it is the linear time, so the caller applies its own curve.
--- A new run for the same owner replaces the old one (the old run's last call is dropped). Hiding the owner ends the run
--- with fn(1). With animations off, or without a driver, fn(1) runs at once. The caller owns what the value draws.
---@param owner table|Frame the frame the run belongs to (its hide ends the run)
---@param duration number seconds
---@param fn fun(progress: number)
---@param opts table|nil optional: linear = true gives fn the linear time (0 to 1) instead of the ease-out
function Motion.Progress(owner, duration, fn, opts)
	if not owner or type(fn) ~= "function" then
		return
	end
	progressRuns[owner] = nil
	local dur = ClampDuration(duration, 0)
	local driver = nil
	if IsEnabled() and dur > 0 then
		driver = EnsureDriver()
	end
	if not driver then
		Agio.SafeCall("motion", "progress.instant", fn, 1)
		return
	end
	HookOwner(owner)
	progressRuns[owner] = { dur = dur, t = 0, fn = fn, linear = type(opts) == "table" and opts.linear == true }
	driver:SetScript("OnUpdate", OnProgressTick)
	Agio.SafeCall("motion", "progress.start", fn, 0)
end

local restAlpha = setmetatable({}, { __mode = "k" })

--- The alpha a frame rests at: the one it has when no fade of it runs (the player's transparency, the Farm widget's). A fade
--- ends at it and never forces 1 over it.
---@param frame Frame
---@return number
function Motion.RestAlpha(frame)
	if restAlpha[frame] == nil or not progressRuns[frame] then
		restAlpha[frame] = (frame.GetAlpha and frame:GetAlpha()) or 1
	end
	return restAlpha[frame]
end

--- Fades a frame in, alpha only, from transparent to its rest alpha over `duration`. With animations off it does nothing.
---@param frame Frame
---@param duration number seconds
function Motion.Reveal(frame, duration)
	if not frame or not frame.SetAlpha or not IsEnabled() then
		return
	end
	local rest = Motion.RestAlpha(frame)
	frame:SetAlpha(0)
	Motion.Progress(frame, duration, function(p)
		frame:SetAlpha(rest * p)
	end)
end

--- Drops a progress run without its last call (the caller sets the final state itself, for example a reopened window).
---@param owner table|Frame
function Motion.CancelProgress(owner)
	if owner then
		progressRuns[owner] = nil
	end
end

--- Offline tests: advances every progress run by exactly `elapsed` seconds.
---@param elapsed number
function Motion.TickForTests(elapsed)
	Advance(elapsed)
end

--- Offline tests: one frame of the game that took `elapsed` seconds, as the driver's OnUpdate receives it.
---@param elapsed number
function Motion.FrameForTests(elapsed)
	OnProgressTick(nil, elapsed)
end

--- True while a progress run of `owner` is going.
---@param owner table|Frame
---@return boolean
function Motion.IsProgressing(owner)
	return owner ~= nil and progressRuns[owner] ~= nil
end

---@param frame Frame
---@param duration number|nil
function Motion.FadeIn(frame, duration)
	if not frame then
		return
	end
	StopSlot(frame, "fade")
	StopSlot(frame, "pulse")

	if frame.Show then
		frame:Show()
	end

	local dur = ClampDuration(duration, DEFAULT_FADE_IN)
	if not IsEnabled() or not CanAnimate(frame) then
		if frame.SetAlpha then
			frame:SetAlpha(1)
		end
		return
	end

	local slots = GetSlots(frame)
	local group = slots.fade
	if not group then
		local ok, created = Agio.SafeCall("motion", "fadeIn.createGroup", frame.CreateAnimationGroup, frame)
		if not ok or not created then
			if frame.SetAlpha then
				frame:SetAlpha(1)
			end
			return
		end
		group = created
		group._alpha = group:CreateAnimation("Alpha")
		slots.fade = group
	end

	local anim = group._alpha
	anim:SetFromAlpha(0)
	anim:SetToAlpha(1)
	anim:SetDuration(dur)
	if anim.SetSmoothing then
		anim:SetSmoothing("OUT")
	end

	group:SetScript("OnFinished", function()
		ClearFinisher(frame, "fade")
		if frame.SetAlpha then
			frame:SetAlpha(1)
		end
	end)
	SetFinisher(frame, "fade", function()
		if frame.SetAlpha then
			frame:SetAlpha(1)
		end
	end)

	if frame.SetAlpha then
		frame:SetAlpha(0)
	end
	group:Play()
end

---@param frame Frame
---@param duration number|nil
---@param hideOnFinish boolean|nil
function Motion.FadeOut(frame, duration, hideOnFinish)
	if not frame then
		return
	end
	StopSlot(frame, "fade")
	StopSlot(frame, "pulse")

	local shouldHide = (hideOnFinish ~= false)
	local dur = ClampDuration(duration, DEFAULT_FADE_OUT)

	if not IsEnabled() or not CanAnimate(frame) then
		if frame.SetAlpha then
			frame:SetAlpha(0)
		end
		if shouldHide and frame.Hide then
			frame:Hide()
		end
		return
	end

	local slots = GetSlots(frame)
	local group = slots.fade
	if not group then
		local ok, created = Agio.SafeCall("motion", "fadeOut.createGroup", frame.CreateAnimationGroup, frame)
		if not ok or not created then
			if frame.SetAlpha then
				frame:SetAlpha(0)
			end
			if shouldHide and frame.Hide then
				frame:Hide()
			end
			return
		end
		group = created
		group._alpha = group:CreateAnimation("Alpha")
		slots.fade = group
	end

	local startAlpha = (frame.GetAlpha and frame:GetAlpha()) or 1
	local anim = group._alpha
	anim:SetFromAlpha(ClampAlpha(startAlpha, 1))
	anim:SetToAlpha(0)
	anim:SetDuration(dur)
	if anim.SetSmoothing then
		anim:SetSmoothing("IN")
	end

	group:SetScript("OnFinished", function()
		ClearFinisher(frame, "fade")
		if frame.SetAlpha then
			frame:SetAlpha(0)
		end
		if shouldHide and frame.Hide then
			frame:Hide()
		end
	end)
	SetFinisher(frame, "fade", function()
		if frame.SetAlpha then
			frame:SetAlpha(0)
		end
		if shouldHide and frame.Hide then
			frame:Hide()
		end
	end)

	group:Play()
end

---@param frame Frame
---@param minAlpha number|nil
---@param maxAlpha number|nil
---@param duration number|nil
function Motion.Pulse(frame, minAlpha, maxAlpha, duration)
	if not frame then
		return
	end
	StopSlot(frame, "pulse")

	local lo = ClampAlpha(minAlpha, DEFAULT_PULSE_MIN)
	local hi = ClampAlpha(maxAlpha, DEFAULT_PULSE_MAX)
	local dur = ClampDuration(duration, DEFAULT_PULSE_DUR)

	if not IsEnabled() or not CanAnimate(frame) then
		if frame.SetAlpha then
			frame:SetAlpha(hi)
		end
		return
	end

	local slots = GetSlots(frame)
	local group = slots.pulse
	if not group then
		local ok, created = Agio.SafeCall("motion", "pulse.createGroup", frame.CreateAnimationGroup, frame)
		if not ok or not created then
			if frame.SetAlpha then
				frame:SetAlpha(hi)
			end
			return
		end
		group = created
		group._down = group:CreateAnimation("Alpha")
		group._down:SetOrder(1)
		group._up = group:CreateAnimation("Alpha")
		group._up:SetOrder(2)
		if group.SetLooping then
			group:SetLooping("REPEAT")
		end
		slots.pulse = group
	end

	local half = dur * 0.5
	group._down:SetFromAlpha(hi)
	group._down:SetToAlpha(lo)
	group._down:SetDuration(half)
	if group._down.SetSmoothing then
		group._down:SetSmoothing("IN_OUT")
	end

	group._up:SetFromAlpha(lo)
	group._up:SetToAlpha(hi)
	group._up:SetDuration(half)
	if group._up.SetSmoothing then
		group._up:SetSmoothing("IN_OUT")
	end

	if frame.SetAlpha then
		frame:SetAlpha(hi)
	end
	SetFinisher(frame, "pulse", function()
		if frame.SetAlpha then
			frame:SetAlpha(hi)
		end
	end)
	group:Play()
end

-- The attention blink: a tint overlay child of the frame pulses between these alphas (see Motion.Blink).
local BLINK_LOW = 0.12
local BLINK_HIGH = 0.45
local BLINK_DUR = 1.0
---@class AgioBlinkOverlay: Frame
---@field tex Texture the tint drawn over the frame
local blinkOverlays = setmetatable({}, { __mode = "k" })

--- Starts the attention blink of a frame: a `color` tint pulses over it until Motion.StopBlink. With animations off the
--- tint stays static at its high alpha. The caller passes the colour read live from the skin.
---@param frame Frame
---@param color number[] {r, g, b}
function Motion.Blink(frame, color)
	if not frame or type(color) ~= "table" or not _G.CreateFrame then
		return
	end
	local overlay = blinkOverlays[frame]
	if not overlay then
		overlay = _G.CreateFrame("Frame", nil, frame)
		---@cast overlay AgioBlinkOverlay
		overlay:SetAllPoints(frame)
		overlay.tex = overlay:CreateTexture(nil, "OVERLAY")
		overlay.tex:SetAllPoints(overlay)
		blinkOverlays[frame] = overlay
	end
	Agio.Theme.Color(overlay.tex, "mark", color[1] or 0, color[2] or 0, color[3] or 0, 1)
	overlay:Show()
	Motion.Pulse(overlay, BLINK_LOW, BLINK_HIGH, BLINK_DUR)
end

--- Stops the attention blink of a frame and restores its normal look.
---@param frame Frame
function Motion.StopBlink(frame)
	local overlay = frame and blinkOverlays[frame]
	if not overlay then
		return
	end
	Motion.Stop(overlay)
	overlay:Hide()
end

-- ============================================================================
-- Breathing glow of a working button (SetPulse): an ADD overlay tinted with the skin accent. The button and its text are
-- never dimmed: only the overlay breathes.
-- ============================================================================
local PULSE_LOW = 0.10
local PULSE_HIGH = 0.45
local PULSE_DUR = 1.8
local pulseOverlays = setmetatable({}, { __mode = "k" })
local pulseSkinHooked = false

local function PulseAccent()
	if Agio.Theme and type(Agio.Theme.Get) == "function" then
		local r, g, b = Agio.Theme.Get("acc")
		return tonumber(r) or 0.2, tonumber(g) or 0.8, tonumber(b) or 0.5
	end
	return 0.2, 0.8, 0.5
end

local function PaintPulse(overlay)
	local r, g, b = PulseAccent()
	if Agio.Theme and type(Agio.Theme.Color) == "function" then
		Agio.Theme.Color(overlay.tex, "mark", r, g, b, 1)
	end
end

-- Repaints every active pulse with the current skin accent (also the offline test hook of the skin change).
local function RefreshPulseColors()
	for _, overlay in pairs(pulseOverlays) do
		if overlay._pulseActive then
			PaintPulse(overlay)
		end
	end
end

local function HookPulseSkin()
	if pulseSkinHooked then
		return
	end
	pulseSkinHooked = true
	if Agio.Theme and type(Agio.Theme.OnChange) == "function" then
		Agio.Theme.OnChange(RefreshPulseColors)
	end
end

--- Offline tests: repaints the active pulses with the current accent, as a skin change does.
function Motion.RefreshPulseColorsForTests()
	RefreshPulseColors()
end

---@class AgioPulseOverlay: Frame
---@field tex Texture the tint drawn over the button
---@field _pulseActive boolean|nil the pulse was requested on this button
---@field _pulseAnimating boolean|nil the breathing cycle runs
---@field _group AnimationGroup|nil the breathing cycle (ConfigurePulse)
---@field _down Animation|nil the fade down of the cycle
---@field _up Animation|nil the fade up of the cycle

---@return AgioPulseOverlay|nil
local function EnsurePulseOverlay(button)
	local overlay = pulseOverlays[button]
	if overlay then
		return overlay
	end
	if type(_G.CreateFrame) ~= "function" then
		return nil
	end
	overlay = _G.CreateFrame("Frame", nil, button)
	---@cast overlay AgioPulseOverlay
	if not overlay then
		return nil
	end
	overlay:SetAllPoints(button)
	if overlay.SetFrameLevel and button.GetFrameLevel then
		overlay:SetFrameLevel((button:GetFrameLevel() or 1) + 5)
	end
	overlay.tex = overlay:CreateTexture(nil, "OVERLAY")
	overlay.tex:SetAllPoints(overlay)
	if overlay.tex.SetBlendMode then
		overlay.tex:SetBlendMode("ADD")
	end
	overlay:Hide()
	pulseOverlays[button] = overlay
	return overlay
end

local function ConfigurePulse(overlay)
	if not CanAnimate(overlay) then
		return false, nil
	end
	local group = overlay._group
	if not group then
		local ok, created = Agio.SafeCall("motion", "pulseOverlay.createGroup", overlay.CreateAnimationGroup, overlay)
		if not ok or not created then
			return false, nil
		end
		group = created
		if group.SetLooping then
			group:SetLooping("REPEAT")
		end
		local down = group:CreateAnimation("Alpha")
		local up = group:CreateAnimation("Alpha")
		if down.SetOrder then down:SetOrder(1) end
		if up.SetOrder then up:SetOrder(2) end
		overlay._group, overlay._down, overlay._up = group, down, up
	end
	local half = PULSE_DUR * 0.5
	local down, up = overlay._down, overlay._up
	down:SetFromAlpha(PULSE_HIGH)
	down:SetToAlpha(PULSE_LOW)
	down:SetDuration(half)
	if down.SetSmoothing then down:SetSmoothing("IN_OUT") end
	up:SetFromAlpha(PULSE_LOW)
	up:SetToAlpha(PULSE_HIGH)
	up:SetDuration(half)
	if up.SetSmoothing then up:SetSmoothing("IN_OUT") end
	return true, group
end

-- Starts the breathing cycle of a glow. Cut short by the suppression, it stops at the static glow of the animations-off look.
local function StartGlow(overlay, group)
	overlay._pulseAnimating = true
	if overlay.SetAlpha then overlay:SetAlpha(PULSE_HIGH) end
	SetFinisher(overlay, "glow", function()
		if overlay._group and overlay._group.Stop then
			overlay._group:Stop()
		end
		overlay._pulseAnimating = false
		if overlay.SetAlpha then overlay:SetAlpha(0.25) end
	end)
	group:Play()
end

--- The breathing glow of a button that is working in the background. `active=false` stops and hides it. Idempotent: a
--- second true call only refreshes the skin colour; it never creates a second animation group or restarts the cycle.
--- Reusable for any tab or button (the Sniper tab, the Full Scan button, ...). The button itself and its text are never
--- touched.
---@param button Frame
---@param active boolean
function Motion.SetPulse(button, active)
	if not button then
		return
	end
	if not active then
		local overlay = pulseOverlays[button]
		if not overlay then
			return
		end
		overlay._pulseActive = false
		overlay._pulseAnimating = false
		ClearFinisher(overlay, "glow")
		if overlay._group and overlay._group.Stop then
			overlay._group:Stop()
		end
		overlay:Hide()
		return
	end
	HookPulseSkin()
	local overlay = EnsurePulseOverlay(button)
	if not overlay then
		return
	end
	PaintPulse(overlay)
	overlay:Show()
	if overlay._pulseActive then
		-- Already marked active: only the colour may have changed. If animations are on and the group stopped (for
		-- example because a parent frame was hidden in the client), start the cycle again.
		local hasIsPlaying = overlay._group and type(overlay._group.IsPlaying) == "function"
		local stopped = hasIsPlaying and overlay._group:IsPlaying() ~= true
		if IsEnabled() and (not overlay._pulseAnimating or stopped) then
			local started, group = ConfigurePulse(overlay)
			if started and group then
				StartGlow(overlay, group)
			end
		end
		return
	end
	overlay._pulseActive = true
	if IsEnabled() then
		local started, group = ConfigurePulse(overlay)
		if started and group then
			StartGlow(overlay, group)
			return
		end
	end
	overlay._pulseAnimating = false
	if overlay._group and overlay._group.Stop then
		overlay._group:Stop()
	end
	if overlay.SetAlpha then
		overlay:SetAlpha(0.25)
	end
end

--- True while the breathing glow of `button` is on (the animation may be static when animations are disabled).
---@param button Frame|nil
---@return boolean
function Motion.IsPulsing(button)
	local overlay = button and pulseOverlays[button]
	return overlay ~= nil and overlay._pulseActive == true
end

---@param frame Frame
---@param offsetY number|nil
---@param duration number|nil
function Motion.SlideY(frame, offsetY, duration)
	if not frame then
		return
	end
	StopSlot(frame, "slide")

	local dy = type(offsetY) == "number" and offsetY or DEFAULT_SLIDE_Y
	local dur = ClampDuration(duration, DEFAULT_SLIDE_DUR)

	if not IsEnabled() or not CanAnimate(frame) or dy == 0 then
		return
	end

	local slots = GetSlots(frame)
	local group = slots.slide
	if not group then
		local ok, created = Agio.SafeCall("motion", "slideY.createGroup", frame.CreateAnimationGroup, frame)
		if not ok or not created then
			return
		end
		group = created
		group._trans = group:CreateAnimation("Translation")
		slots.slide = group
	end

	local trans = group._trans
	trans:SetOffset(0, dy)
	trans:SetDuration(dur)
	if trans.SetSmoothing then
		trans:SetSmoothing("OUT")
	end

	group:Play()
end
