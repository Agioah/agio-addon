local Agio = _G.Agio or {}
_G.Agio = Agio

-- Most valuable line animation (Agio.PriciestAnim, module Agio_Farm): how a new item appears on the most valuable line of the
-- farm widget (Agio_Farm/UI/FarmWidget.lua). The widget decides when its line shows a new item worth more
-- than the loot alert threshold and calls Play; this file plays the look the preference farmLootAlertAnim chooses:
--   pulse  the icon and the name zoom from 0.85 to 1.1 while they fade in, then settle on their place: about 0.4 s.
--   flash  an accent flash behind the line, twice; the line itself does not move: about 0.7 s.
--   rise   the line starts RISE_PX below its place and slides up into it while it fades in: about 0.4 s.
--   none   no animation: the line only shows the new item.
-- With the player's animations off (uiAnimationsEnabled), pulse, flash and rise play nothing either, like none. A new item
-- that comes while an animation runs restarts it: Play stops the running one first.
--
-- The widget hands over two frames with Bind: the line (its icon and name) and the flash frame behind it. The rise moves the
-- line through the widget's placement: the widget anchors the line at its place plus Offset(), so a rise sets the offset to
-- -RISE_PX, plays a translation back to 0 and resets it when the animation ends. The flash takes the skin accent through
-- Agio.Theme.Color (role glow, repainted on a skin change); no colour is set here. Every animation is a WoW AnimationGroup.
-- Offline (no animation groups, as in the tests of the widget) a style plays nothing and reports it.

local PriciestAnim = {}
Agio.PriciestAnim = PriciestAnim

local PULSE_FROM = 0.85
local PULSE_PEAK = 1.1
local PULSE_IN_SEC = 0.22
local PULSE_SETTLE_SEC = 0.18
local FLASH_PEAK = 0.9
local FLASH_IN_SEC = 0.15
local FLASH_OUT_SEC = 0.2
local RISE_PX = 12
local RISE_SEC = 0.4

-- The timelines. A step has an order and, per track ("line" or "flash"), a scale, an alpha or a move (a Translation of
-- `move = { dy, duration, smoothing }`, dy in pixels up). Steps of one order play together; each order starts when the
-- previous one has ended. A track's steps build one AnimationGroup on the frame of that track.
local PULSE = {
	{ order = 1, line = { scale = { PULSE_FROM, PULSE_PEAK, PULSE_IN_SEC, "OUT" }, alpha = { 0, 1, PULSE_IN_SEC } } },
	{ order = 2, line = { scale = { PULSE_PEAK, 1, PULSE_SETTLE_SEC, "IN_OUT" } } },
}
local FLASH = {
	{ order = 1, flash = { alpha = { 0, FLASH_PEAK, FLASH_IN_SEC } } },
	{ order = 2, flash = { alpha = { FLASH_PEAK, 0, FLASH_OUT_SEC } } },
	{ order = 3, flash = { alpha = { 0, FLASH_PEAK, FLASH_IN_SEC } } },
	{ order = 4, flash = { alpha = { FLASH_PEAK, 0, FLASH_OUT_SEC } } },
}
local RISE = {
	{ order = 1, line = { alpha = { 0, 1, RISE_SEC }, move = { RISE_PX, RISE_SEC, "OUT" } } },
}

-- The styles, by the value of the preference. `timeline` is absent for a style with no motion; `track` is the frame it moves
-- ("line" or "flash"); `startY` is the line's offset at the start (a rise starts below its place).
local STYLES = {
	pulse = { timeline = PULSE, track = "line" },
	flash = { timeline = FLASH, track = "flash" },
	rise = { timeline = RISE, track = "line", startY = -RISE_PX },
	none = {},
}
local DEFAULT_STYLE = "pulse"

--- The style ids, in the order the configuration window lists them.
PriciestAnim.STYLE_IDS = { "pulse", "flash", "rise", "none" }

---@class PriciestAnimView
---@field line Frame the line (icon and name)
---@field flash Frame the frame behind the line
---@field tex Texture the accent texture of the flash frame
---@field relayout fun()|nil places the line again (the widget's placement)
---@field groups table<string, AnimationGroup> the group of each animated style
---@field active string|nil the style that plays, nil when none does
---@field offset number the line's offset in pixels up, 0 at rest
---@field alive boolean false once the line is released (its theme subscription then does nothing)

-- The bound frames (set by Bind), or nil offline.
---@type PriciestAnimView?
local view = nil

--- The style a saved value reads as: one of STYLE_IDS, or pulse for any other value (an unknown or a removed name).
---@param value any the value of farmLootAlertAnim
---@return string style
function PriciestAnim.StyleOf(value)
	if type(value) == "string" and STYLES[value] ~= nil then
		return value
	end
	return DEFAULT_STYLE
end

--- The plan of one new item for a style: whether the line moves. None never moves; every style is still while the
--- player's animations are off (uiAnimationsEnabled).
---@param style any the value of farmLootAlertAnim (read through StyleOf)
---@param animationsOn boolean|nil nil reads the player's preference
---@return { style: string, animated: boolean }
function PriciestAnim.Plan(style, animationsOn)
	local id = PriciestAnim.StyleOf(style)
	local on = animationsOn
	if on == nil then
		on = Agio.Motion ~= nil and Agio.Motion.AnimationsEnabled ~= nil and Agio.Motion.AnimationsEnabled() == true
	end
	return { style = id, animated = on == true and STYLES[id].timeline ~= nil }
end

-- One AnimationGroup of a frame, built from a timeline: the `track` of each step. Nil when the frame has no animation groups
-- (the offline stub of the tests). The client's Scale animation is set with SetScaleFrom and SetScaleTo; a Scale animation
-- without them gets no scale (the step keeps its alpha) instead of an error.
local function BuildGroup(frame, timeline, track)
	local group = frame:CreateAnimationGroup()
	if not group then
		return nil
	end
	for _, step in ipairs(timeline) do
		local spec = step[track]
		if spec and spec.scale then
			local anim = group:CreateAnimation("Scale")
			if anim.SetScaleFrom ~= nil and anim.SetScaleTo ~= nil then
				anim:SetOrder(step.order)
				anim:SetDuration(spec.scale[3])
				anim:SetScaleFrom(spec.scale[1], spec.scale[1])
				anim:SetScaleTo(spec.scale[2], spec.scale[2])
				if anim.SetSmoothing then
					anim:SetSmoothing(spec.scale[4])
				end
			end
		end
		if spec and spec.alpha then
			local anim = group:CreateAnimation("Alpha")
			anim:SetOrder(step.order)
			anim:SetDuration(spec.alpha[3])
			anim:SetFromAlpha(spec.alpha[1])
			anim:SetToAlpha(spec.alpha[2])
		end
		if spec and spec.move then
			local anim = group:CreateAnimation("Translation")
			anim:SetOrder(step.order)
			anim:SetDuration(spec.move[2])
			anim:SetOffset(0, spec.move[1])
			if anim.SetSmoothing then
				anim:SetSmoothing(spec.move[3])
			end
		end
	end
	return group
end

-- Sets the line's offset (pixels up) and places the line again, when it changed.
local function SetOffset(v, dy)
	if v.offset ~= dy then
		v.offset = dy
		if v.relayout then
			v.relayout()
		end
	end
end

-- Paints the flash with the theme accent token.
local function PaintFlash(v)
	if Agio.Theme and Agio.Theme.Get then
		local r, g, b = Agio.Theme.Get("acc")
		Agio.Theme.Color(v.tex, "glow", r or 1, g or 1, b or 1, 1)
	else
		Agio.Theme.Color(v.tex, "glow", 1, 1, 1, 1)
	end
end

-- Stops whatever plays on a line and returns the line and its flash to rest.
local function Stop(v)
	v.active = nil
	for _, group in pairs(v.groups) do
		group:Stop()
	end
	v.line:SetScale(1)
	v.line:SetAlpha(1)
	v.flash:Hide()
	SetOffset(v, 0)
end

-- A style's group has ended: the flash hides and the line is back at its place. An end of a style that was replaced does nothing.
local function Finished(v, id)
	if v.active ~= id then
		return
	end
	v.active = nil
	v.flash:Hide()
	SetOffset(v, 0)
end

-- Builds the animation of one line: its groups for every animated style, and the flash's accent after each theme change.
---@return PriciestAnimView
local function Attach(line, flash, relayout)
	local v = { line = line, flash = flash, relayout = relayout, groups = {}, active = nil, offset = 0, alive = true }
	v.tex = flash:CreateTexture(nil, "ARTWORK")
	v.tex:SetAllPoints(flash)
	v.tex:SetBlendMode("ADD")
	PaintFlash(v)
	for id, def in pairs(STYLES) do
		if def.timeline then
			local frame = def.track == "line" and line or flash
			local group = BuildGroup(frame, def.timeline, def.track)
			if group then
				group:SetScript("OnFinished", function()
					Finished(v, id)
				end)
				v.groups[id] = group
			end
		end
	end
	Agio.Theme.OnChange(function()
		if v.alive then
			PaintFlash(v)
		end
	end)
	return v
end

-- Stops a line's animation for good: its theme subscription and its groups stop acting.
local function Release(v)
	v.alive = false
	Stop(v)
end

-- Plays the look of a style on one line (see PriciestAnim.Play).
local function PlayOn(v, style)
	local id = PriciestAnim.StyleOf(style)
	Stop(v)
	local group = v.groups[id]
	if not group then
		return false
	end
	local def = STYLES[id]
	v.active = id
	if def.track == "flash" then
		v.flash:SetAlpha(0)
		v.flash:Show()
	end
	if def.startY then
		SetOffset(v, def.startY)
	end
	group:Play()
	return true
end

--- Hands the line and its flash frame to the animation: the widget calls it once it builds them. `relayout` places the line again
--- when a rise moves it (the widget reads Offset). Bind(nil) forgets the frames (the offline tests, a rebuilt window).
---@param line Frame|nil
---@param flash Frame|nil
---@param relayout fun()|nil
function PriciestAnim.Bind(line, flash, relayout)
	if view then
		Release(view)
	end
	view = nil
	if not line or not flash then
		return
	end
	view = Attach(line, flash, relayout)
end

--- A player of its own for another line with its own frames (the configuration window's preview of the alert). It has the same
--- looks as the widget's line; Bind and the widget's line are not touched.
---@param line Frame
---@param flash Frame
---@param relayout fun()|nil
---@return { Play: fun(style: any): boolean, Offset: fun(): number }
function PriciestAnim.NewPlayer(line, flash, relayout)
	local v = Attach(line, flash, relayout)
	return {
		Play = function(style)
			return PlayOn(v, style)
		end,
		Offset = function()
			return v.offset
		end,
	}
end

--- The line's offset in pixels up (0 at rest). The widget places the line at its place plus this offset.
---@return number
function PriciestAnim.Offset()
	return view and view.offset or 0
end

--- Plays the look of a style on the line: a new most valuable item. Returns true when an animation started; false for the styles
--- with no motion (none), when the frames are not bound (offline) or when the style has no animation group.
---@param style any the value of farmLootAlertAnim (read through StyleOf)
---@return boolean played
function PriciestAnim.Play(style)
	if not view then
		return false
	end
	return PlayOn(view, style)
end

return PriciestAnim
