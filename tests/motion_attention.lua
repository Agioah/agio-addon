-- Offline tests of Motion.SetAttention and Motion.HasAttention (#199): the whole-control part (the look of the "?"), the text
-- part (only the label blinks, with an animation group or with the shared driver), idempotence, the restart on show, the steady
-- look with the animations off or suppressed, the live follow of the setting, and the restore of the alpha on a stop. Loaded by
-- tests/run.lua:
--   assert(loadfile("../tests/motion_attention.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Motion = Agio.Motion

	local function Fire(frame, event)
		for _, fn in ipairs(frame._hooks[event]) do
			fn(frame)
		end
	end

	-- An animation of the fake client: the Set* calls are stored in plain fields.
	local function NewAnim()
		local a = {}
		function a:SetOrder(v) self.order = v end
		function a:SetFromAlpha(v) self.from = v end
		function a:SetToAlpha(v) self.to = v end
		function a:SetDuration(v) self.dur = v end
		function a:SetSmoothing(v) self.smooth = v end
		return a
	end

	-- A frame of the fake client. groups = true gives it CreateAnimationGroup (a FontString of the client, or a button).
	-- HookScript keeps every hook, and Show/Hide fire OnShow/OnHide on a real change, as the client does.
	local function NewFrame(groups)
		local f = { _alpha = 1, _shown = true, _hooks = { OnShow = {}, OnHide = {} }, _groups = {} }
		function f:SetAlpha(a) self._alpha = a end
		function f:GetAlpha() return self._alpha end
		function f:IsShown() return self._shown == true end
		function f:Show()
			if not self._shown then
				self._shown = true
				Fire(self, "OnShow")
			end
		end
		function f:Hide()
			if self._shown then
				self._shown = false
				Fire(self, "OnHide")
			end
		end
		function f:HookScript(event, fn)
			self._hooks[event] = self._hooks[event] or {}
			table.insert(self._hooks[event], fn)
		end
		function f:SetScript(event, fn) self["_script_" .. event] = fn end
		function f:SetAllPoints() end
		function f:SetFrameLevel() end
		function f:GetFrameLevel() return 1 end
		function f:SetSize() end
		if groups then
			f.CreateAnimationGroup = function(self)
				local g = { playing = false, plays = 0, stops = 0, anims = {} }
				function g:CreateAnimation()
					local a = NewAnim()
					self.anims[#self.anims + 1] = a
					return a
				end
				function g:SetLooping(mode) self.loop = mode end
				function g:SetScript() end
				function g:Play()
					self.playing = true
					self.plays = self.plays + 1
				end
				function g:Stop()
					self.playing = false
					self.stops = self.stops + 1
				end
				function g:IsPlaying() return self.playing == true end
				self._groups[#self._groups + 1] = g
				return g
			end
		end
		return f
	end

	-- The number of times the frame's animation groups started, and whether one of them runs.
	local function Plays(frame)
		local n = 0
		for _, g in ipairs(frame._groups) do
			n = n + g.plays
		end
		return n
	end

	local function Playing(frame)
		for _, g in ipairs(frame._groups) do
			if g.playing then
				return true
			end
		end
		return false
	end

	-- Runs fn with the fake client's frame creation (the glow overlays of Motion.SetPulse) and the colour painter stubbed.
	local function Sandboxed(fn)
		return function()
			local savedCreate, savedColor = _G.CreateFrame, Agio.Theme.Color
			_G.CreateFrame = function()
				local overlay = NewFrame(true)
				overlay.CreateTexture = function()
					return { SetAllPoints = function() end, SetBlendMode = function() end, SetColorTexture = function() end }
				end
				return overlay
			end
			Agio.Theme.Color = function() end
			Agio.Config.Init()
			Agio.Config.Set("uiAnimationsEnabled", true)
			local ok, err = pcall(fn)
			Motion.SetSuppressed(false)
			_G.CreateFrame, Agio.Theme.Color = savedCreate, savedColor
			if not ok then
				error(err, 0)
			end
		end
	end

	Test("Motion.SetAttention all: the whole control pulses like the tour's '?' and stops at its alpha", Sandboxed(function()
		local btn = NewFrame(true)
		btn:SetAlpha(0.6)
		AssertEq(Motion.HasAttention(btn), false, "no attention before the first call")

		Motion.SetAttention(btn, true)
		AssertEq(Motion.HasAttention(btn), true, "the attention is on")
		AssertEq(Plays(btn), 1, "the control's cycle plays once")
		AssertEq(btn._groups[1].loop, "REPEAT", "the cycle loops")
		local down, up = btn._groups[1].anims[1], btn._groups[1].anims[2]
		AssertEq(down.from, 1.0, "the cycle starts at the full alpha")
		AssertEq(down.to, 0.25, "and falls to 0.25")
		AssertEq(down.dur, 0.5, "half of the 1 s cycle")
		AssertEq(up.to, 1.0, "and comes back to the full alpha")
		AssertEq(btn:GetAlpha(), 1, "the control starts at full alpha")

		Motion.SetAttention(btn, true)
		AssertEq(Plays(btn), 1, "a second call changes nothing: the cycle is not restarted")

		Motion.SetAttention(btn, false)
		AssertEq(Motion.HasAttention(btn), false, "the attention is off")
		AssertEq(Playing(btn), false, "stopping stops the cycle")
		AssertEq(btn:GetAlpha(), 0.6, "stopping puts back the alpha the control had before")
	end))

	Test("Motion.SetAttention text: only the label blinks, the control stays steady", Sandboxed(function()
		local label = NewFrame(true)
		local btn = NewFrame(true)
		btn._label = label

		Motion.SetAttention(btn, true, { part = "text" })
		AssertEq(Plays(label), 1, "the label's own cycle plays (the default label is the control's _label)")
		AssertEq(Plays(btn), 0, "the control has no cycle of its own")
		AssertEq(btn:GetAlpha(), 1, "the control's alpha is not touched")
		AssertEq(label:GetAlpha(), 1, "the label starts at full alpha")

		Motion.SetAttention(btn, false)
		AssertEq(Playing(label), false, "stopping stops the label's cycle")
		AssertEq(label:GetAlpha(), 1, "stopping leaves the label at the alpha it had")
		AssertEq(btn:GetAlpha(), 1, "the control was never touched")
	end))

	Test("Motion.SetAttention text: an explicit label, and a stop restores the label's own alpha", Sandboxed(function()
		local label = NewFrame(true)
		label:SetAlpha(0.8)
		local btn = NewFrame(true)
		Motion.SetAttention(btn, true, { part = "text", label = label })
		AssertEq(Plays(label), 1, "the given label blinks")
		Motion.SetAttention(btn, false)
		AssertEq(label:GetAlpha(), 0.8, "a stop puts back the label's alpha, not 1")
	end))

	Test("Motion.SetAttention text: a label without an animation group blinks on the shared driver", Sandboxed(function()
		local label = NewFrame(false)
		label:SetAlpha(1)
		local btn = NewFrame(true)
		Motion.SetAttention(btn, true, { part = "text", label = label })
		AssertEq(Motion.IsProgressing(label), true, "the driver runs the label's cycle")
		AssertEq(label:GetAlpha(), 1, "the cycle starts at full alpha")
		Motion.TickForTests(0.5)
		AssertTrue(math.abs(label:GetAlpha() - 0.25) < 1e-9, "the middle of the cycle is the low alpha")
		Motion.TickForTests(0.5)
		AssertTrue(math.abs(label:GetAlpha() - 1) < 1e-9, "the cycle ends at full alpha")
		AssertEq(Motion.IsProgressing(label), true, "and starts again by itself")
		Motion.SetAttention(btn, false)
		AssertEq(Motion.IsProgressing(label), false, "a stop ends the driver's run")
		AssertEq(label:GetAlpha(), 1, "and leaves the label at its own alpha")
	end))

	Test("Motion.SetAttention: a second call with the same part is idempotent, and a new label moves the blink", Sandboxed(function()
		local a = NewFrame(true)
		local b = NewFrame(true)
		local btn = NewFrame(true)
		Motion.SetAttention(btn, true, { part = "text", label = a })
		Motion.SetAttention(btn, true, { part = "text", label = a })
		AssertEq(Plays(a), 1, "the same call again does not restart the cycle")
		Motion.SetAttention(btn, true, { part = "text", label = b })
		AssertEq(Playing(a), false, "a new label stops the blink of the old one")
		AssertEq(Plays(b), 1, "and the new label blinks")
		AssertEq(Motion.HasAttention(btn), true, "the attention stays on")
		Motion.SetAttention(btn, true, { part = "all" })
		AssertEq(Playing(b), false, "a new part stops the label's blink")
		AssertEq(Plays(btn), 1, "and the whole control blinks instead")
		Motion.SetAttention(btn, false)
	end))

	Test("Motion.SetAttention: a control hidden at the call blinks when it is shown, and a hide stops it", Sandboxed(function()
		local btn = NewFrame(true)
		btn:Hide()
		Motion.SetAttention(btn, true)
		AssertEq(Motion.HasAttention(btn), true, "the attention is on while hidden")
		AssertEq(Plays(btn), 0, "nothing plays while the control is hidden")
		btn:Show()
		AssertEq(Plays(btn), 1, "the blink starts when the control is shown")
		btn:Hide()
		AssertEq(Playing(btn), false, "hiding the control stops its cycle")
		btn:Show()
		AssertEq(Plays(btn), 2, "showing it again restarts the cycle by itself")
		Motion.SetAttention(btn, false)
	end))

	Test("Motion.SetAttention text: a parent hidden and shown again restarts the label's blink", Sandboxed(function()
		local label = NewFrame(true)
		local btn = NewFrame(true)
		Motion.SetAttention(btn, true, { part = "text", label = label })
		AssertEq(Plays(label), 1, "the label blinks")
		btn:Hide()
		AssertEq(Playing(label), false, "the hide stops the label")
		btn:Show()
		AssertEq(Plays(label), 2, "the show restarts it")
		Motion.SetAttention(btn, false)
	end))

	Test("Motion.SetAttention: with the animations off the control is steady at full alpha, and the setting is followed live", Sandboxed(function()
		local btn = NewFrame(true)
		local label = NewFrame(true)
		btn._label = label
		Agio.Config.Set("uiAnimationsEnabled", false)

		Motion.SetAttention(btn, true)
		AssertEq(Motion.HasAttention(btn), true, "the attention counts as on with the animations off")
		AssertEq(Plays(btn), 0, "no group plays")
		AssertEq(btn:GetAlpha(), 1, "the control is steady at full alpha")

		Motion.SetAttention(btn, true, { part = "text" })
		AssertEq(Plays(label), 0, "the text part plays nothing either")
		AssertEq(label:GetAlpha(), 1, "the label is steady at full alpha")

		Agio.Config.Set("uiAnimationsEnabled", true)
		AssertEq(Plays(label), 1, "turning the animations back on starts the blink, at once")
		Agio.Config.Set("uiAnimationsEnabled", false)
		AssertEq(Playing(label), false, "turning them off stops it, at once")
		AssertEq(label:GetAlpha(), 1, "and leaves the label steady at full alpha")
		Motion.SetAttention(btn, false)
	end))

	Test("Motion.SetAttention: a session suppression ends the blink at its steady look, and lifting it starts it again", Sandboxed(function()
		local btn = NewFrame(true)
		Motion.SetAttention(btn, true)
		AssertEq(Playing(btn), true, "the control blinks")

		Motion.SetSuppressed(true)
		AssertEq(Playing(btn), false, "the suppression stops the cycle")
		AssertEq(btn:GetAlpha(), 1, "at its steady alpha")
		AssertEq(Motion.HasAttention(btn), true, "the attention is still on, steady")

		Motion.SetSuppressed(false)
		AssertEq(Playing(btn), true, "lifting the suppression starts the blink again")
		Motion.SetAttention(btn, false)
	end))

	Test("Motion.SetAttention: a stop with no attention is a no-op, and a stop restores the alpha after an interrupted blink", Sandboxed(function()
		local btn = NewFrame(true)
		btn:SetAlpha(0.7)
		Motion.SetAttention(btn, false)
		AssertEq(btn:GetAlpha(), 0.7, "a stop of a control never on changes nothing")
		Motion.SetAttention(btn, true)
		btn:SetAlpha(0.3)
		Motion.SetAttention(btn, false)
		AssertEq(btn:GetAlpha(), 0.7, "the alpha from before the blink comes back, whatever the cycle left")
	end))
end
