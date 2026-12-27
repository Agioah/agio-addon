-- Offline tests of the two gestures of the buy lists window (QuickBuyDock.lua) on small frame stubs: the ease and the strip
-- width (no word is written on the strip); the roll (0.2 s, ease-out end, a reversal from the width it has, the end and
-- the cancel leave no OnUpdate, the content is hidden once when it starts, the window is never clipped); the drag (the
-- half of the Auction House under the cursor, the highlight in the accent colour, a release docks, a press that does not
-- move is a click, a drag never clicks, a cancelled drag docks nothing).
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Dock = Agio.UI.QuickBuyDock

	local Methods = {}
	local function NewStub(kind, parent)
		return setmetatable({ _kind = kind, _parent = parent, _points = {}, _scripts = {}, _w = 0, _h = 0, _shown = true }, { __index = Methods })
	end
	function Methods.SetPoint(self, point, rel, relPoint, x, y)
		self._points[#self._points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
	end
	function Methods.ClearAllPoints(self)
		self._points = {}
	end
	function Methods.SetAllPoints(self, rel)
		Methods.SetPoint(self, "TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0)
		Methods.SetPoint(self, "BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0)
	end
	function Methods.SetSize(self, w, h)
		self._w, self._h = w, h
	end
	function Methods.SetWidth(self, w)
		self._w = w
	end
	function Methods.SetHeight(self, h)
		self._h = h
	end
	function Methods.GetWidth(self)
		return self._w
	end
	function Methods.GetHeight(self)
		return self._h
	end
	function Methods.GetLeft(self)
		return self._l
	end
	function Methods.GetRight(self)
		return self._r
	end
	function Methods.GetEffectiveScale()
		return 1
	end
	function Methods.SetScript(self, name, fn)
		self._scripts[name] = fn
	end
	function Methods.GetScript(self, name)
		return self._scripts[name]
	end
	function Methods.Show(self)
		self._shown = true
	end
	function Methods.Hide(self)
		self._shown = false
	end
	function Methods.IsShown(self)
		return self._shown == true
	end
	function Methods.SetShown(self, on)
		self._shown = on and true or false
	end
	function Methods.EnableMouse() end
	function Methods.SetFrameStrata() end
	function Methods.SetFrameLevel() end
	function Methods.SetClipsChildren(self, on)
		self._clips = on and true or false
	end
	function Methods.CreateTexture(self)
		return NewStub("Texture", self)
	end
	function Methods.SetColorTexture(self, r, g, b, a)
		self._color = { r, g, b, a }
	end

	local function Fire(obj, name, ...)
		local script = obj._scripts[name]
		if script then
			script(obj, ...)
		end
	end

	-- The client's globals the module reads, replaced for one test and put back after it.
	local cx, cy = 0, 0
	local function WithStubs(fn)
		local saved = { create = _G.CreateFrame, parent = _G.UIParent, cursor = _G.GetCursorPosition }
		local ui = NewStub("Frame", nil)
		ui._w, ui._h = 1920, 1080
		_G.UIParent = ui
		_G.CreateFrame = function(kind, _, parent)
			return NewStub(kind, parent)
		end
		_G.GetCursorPosition = function()
			return cx, cy
		end
		local ok, err = pcall(fn)
		_G.CreateFrame, _G.UIParent, _G.GetCursorPosition = saved.create, saved.parent, saved.cursor
		if not ok then
			error(err, 0)
		end
	end

	local function RollWindow(width)
		local frame = NewStub("Frame", nil)
		frame._w, frame._h = width, 680
		return frame
	end

	local function Near(a, b, msg)
		AssertTrue(math.abs(a - b) < 0.01, string.format("%s (expected %s, got %s)", msg, tostring(b), tostring(a)))
	end

	-- ---------------------------------------------------------------------------
	-- Ease and the stacked label
	-- ---------------------------------------------------------------------------

	Test("Quick list dock ease: ease-out from 0 to 1, fast at the start and smooth at the end", function()
		AssertEq(Dock.Ease(0), 0, "starts at 0")
		AssertEq(Dock.Ease(1), 1, "ends at 1")
		AssertEq(Dock.Ease(-0.5), 0, "clamped below 0")
		AssertEq(Dock.Ease(2), 1, "clamped above 1")
		Near(Dock.Ease(0.5), 0.875, "ease-out cubic at the middle")
		AssertTrue(Dock.Ease(0.5) > 0.5, "ahead of a straight line at the middle")
		AssertTrue(Dock.Ease(0.9) - Dock.Ease(0.8) < Dock.Ease(0.2) - Dock.Ease(0.1), "the steps slow down towards the end")
	end)

	Test("Quick list dock strip: 44 px wide, and no helper writes a word down it", function()
		AssertEq(Dock.STRIP_W, 44, "the strip is 44 px wide")
		AssertEq(Dock.Stacked, nil, "the vertical label helper is gone: the strip has no word")
	end)

	-- ---------------------------------------------------------------------------
	-- The roll
	-- ---------------------------------------------------------------------------

	-- The window itself is never clipped: a clip set on it stayed on the client after a roll and cut it after a move.
	local function CountClips(frame)
		local calls = { n = 0 }
		frame.SetClipsChildren = function(_, on)
			calls.n = calls.n + 1
			frame._clips = on == true
		end
		return calls
	end

	Test("Quick list roll: 0.2 s to the target with an eased end, never clipped, and no OnUpdate left at the end", function()
		WithStubs(function()
			local frame = RollWindow(44)
			local clips = CountClips(frame)
			local ends = {}
			local roller = Dock.NewRoller(frame, function(w) ends[#ends + 1] = w end)
			roller.Start(340)
			AssertEq(roller.IsRunning(), true, "the roll runs")
			AssertEq(clips.n, 0, "the window is not clipped while it rolls")
			AssertTrue(frame:GetScript("OnUpdate") ~= nil, "the roll has its OnUpdate")
			Fire(frame, "OnUpdate", 0.1)
			Near(frame:GetWidth(), 44 + 296 * 0.875, "halfway the width is the eased step, not the straight one")
			AssertEq(#ends, 0, "the roll has not ended")
			Fire(frame, "OnUpdate", 0.1)
			AssertEq(frame:GetWidth(), 340, "the roll ends at its target")
			AssertEq(#ends, 1, "onEnd runs once")
			AssertEq(ends[1], 340, "with the target width")
			AssertEq(roller.IsRunning(), false, "the roll is over")
			AssertEq(frame:GetScript("OnUpdate"), nil, "the OnUpdate is removed when it ends")
			AssertEq(clips.n, 0, "and the window was never clipped, so there is no clip to release")
			Fire(frame, "OnUpdate", 0.5)
			AssertEq(#ends, 1, "nothing runs after the end")
		end)
	end)

	Test("Quick list roll: the content is hidden once when a roll starts from rest, not when it turns back or ends at once", function()
		WithStubs(function()
			local frame = RollWindow(44)
			local hides = 0
			local roller = Dock.NewRoller(frame, function() end, function() hides = hides + 1 end)
			roller.Start(340)
			AssertEq(hides, 1, "a roll from rest hides the content")
			Fire(frame, "OnUpdate", 0.05)
			roller.Start(44)
			AssertEq(hides, 1, "a roll that turns back while it runs does not hide it again")
			Fire(frame, "OnUpdate", 0.2)
			AssertEq(hides, 1, "the end of a roll does not hide anything")
			roller.Start(44)
			AssertEq(hides, 1, "a roll to the width it has ends at once and hides nothing")
		end)
	end)

	Test("Quick list roll: a cancel runs no end and no hide, and never clips the window", function()
		WithStubs(function()
			local frame = RollWindow(44)
			local clips = CountClips(frame)
			local ends, hides = {}, 0
			local roller = Dock.NewRoller(frame, function(w) ends[#ends + 1] = w end, function() hides = hides + 1 end)
			roller.Start(340)
			Fire(frame, "OnUpdate", 0.1)
			roller.Cancel()
			AssertEq(roller.IsRunning(), false, "the cancel stops the roll")
			AssertEq(frame:GetScript("OnUpdate"), nil, "and removes its OnUpdate")
			AssertEq(#ends, 0, "a cancel runs no end")
			AssertEq(hides, 1, "the hide ran once, at the start")
			AssertEq(clips.n, 0, "a cancelled roll never clips the window")
		end)
	end)

	Test("Quick list roll: a start during a roll turns it back from the width it has now", function()
		WithStubs(function()
			local frame = RollWindow(44)
			local ends = {}
			local roller = Dock.NewRoller(frame, function(w) ends[#ends + 1] = w end)
			roller.Start(340)
			Fire(frame, "OnUpdate", 0.1)
			local mid = frame:GetWidth()
			roller.Start(44)
			Fire(frame, "OnUpdate", 0.05)
			AssertTrue(frame:GetWidth() < mid, "it goes back from where it was")
			AssertTrue(frame:GetWidth() > 44, "not yet at the strip")
			Near(frame:GetWidth(), mid + (44 - mid) * Dock.Ease(0.25), "the new roll starts from the current width")
			Fire(frame, "OnUpdate", 0.2)
			AssertEq(frame:GetWidth(), 44, "it ends at the strip")
			AssertEq(#ends, 1, "one end, for the roll that was finished")
			AssertEq(ends[1], 44, "the end is the reversed target")
		end)
	end)

	Test("Quick list roll: a cancel stops it where it is, with no end", function()
		WithStubs(function()
			local frame = RollWindow(44)
			local ends = {}
			local roller = Dock.NewRoller(frame, function(w) ends[#ends + 1] = w end)
			roller.Start(340)
			Fire(frame, "OnUpdate", 0.1)
			local at = frame:GetWidth()
			roller.Cancel()
			AssertEq(roller.IsRunning(), false, "the cancel ends the roll")
			AssertEq(frame:GetScript("OnUpdate"), nil, "its OnUpdate is removed")
			AssertEq(frame:GetWidth(), at, "the width stays where it was")
			AssertEq(#ends, 0, "a cancel runs no end")
			roller.Cancel()
			AssertEq(frame:GetWidth(), at, "a second cancel changes nothing")
		end)
	end)

	Test("Quick list roll: a roll to the width it already has ends at once, with no OnUpdate", function()
		WithStubs(function()
			local frame = RollWindow(340)
			local ends = {}
			local roller = Dock.NewRoller(frame, function(w) ends[#ends + 1] = w end)
			roller.Start(340)
			AssertEq(#ends, 1, "the end runs at once")
			AssertEq(frame:GetScript("OnUpdate"), nil, "no OnUpdate was set")
			AssertEq(roller.IsRunning(), false, "nothing rolls")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The drag
	-- ---------------------------------------------------------------------------

	-- The Auction House at 400..1520 across, 680 high; the window is the strip (44 px) and the grip is the title bar.
	local function Setup(onClick)
		local ah = NewStub("Frame", nil)
		ah._l, ah._r, ah._w, ah._h = 400, 1520, 1120, 680
		local frame = RollWindow(44)
		local grab = NewStub("Button", nil)
		local calls = { dock = {}, click = 0 }
		local drag = Dock.NewDrag({
			frame = frame,
			house = function() return ah end,
			gap = 4,
			onDock = function(side) calls.dock[#calls.dock + 1] = side end,
		})
		drag.Attach(grab, onClick and function() calls.click = calls.click + 1 end or nil)
		return { ah = ah, frame = frame, grab = grab, drag = drag, calls = calls }
	end

	local function Press(s, x, y, button)
		cx, cy = x, y
		Fire(s.grab, "OnMouseDown", button or "LeftButton")
	end
	local function Move(s, x, y)
		cx, cy = x, y
		Fire(s.grab, "OnUpdate", 0)
	end
	local function Release(s, x, y, button)
		cx, cy = x, y
		Fire(s.grab, "OnMouseUp", button or "LeftButton")
	end

	Test("Quick list drag: a press that does not move past the threshold is not a drag and shows no highlight", function()
		WithStubs(function()
			local s = Setup(true)
			Press(s, 1000, 300)
			Move(s, 1003, 302)
			AssertEq(s.drag.IsDragging(), false, "a small wobble is not a drag")
			AssertEq(s.drag.Highlight(), nil, "no highlight was made")
			Release(s, 1003, 302)
			AssertEq(s.calls.click, 1, "a press that does not move is a click")
			AssertEq(#s.calls.dock, 0, "and docks nothing")
		end)
	end)

	Test("Quick list drag: the side is the half of the Auction House under the cursor, shown in the accent colour at the window's size", function()
		WithStubs(function()
			local s = Setup(false)
			Press(s, 1000, 300)
			Move(s, 1100, 300)
			AssertEq(s.drag.IsDragging(), true, "a move past the threshold is a drag")
			local h = s.drag.Highlight()
			AssertTrue(h ~= nil and h:IsShown(), "the highlight shows")
			AssertEq(h._points[1].point, "TOPLEFT", "on the right it starts at the Auction House's right edge")
			AssertEq(h._points[1].rel, s.ah, "anchored to the Auction House")
			AssertEq(h._points[1].x, 4, "with the 4 px gap")
			AssertEq(h._w, 44, "with the window's width now (the strip)")
			AssertEq(h._h, 680, "and the Auction House's height")
			local ar, ag, ab = Agio.Theme.Get("acc")
			AssertEq(h.tex._color[1], ar, "the highlight is the accent colour")
			AssertEq(h.tex._color[2], ag, "(red, green, blue)")
			AssertEq(h.tex._color[3], ab, "(blue)")
			AssertEq(h.tex._color[4], Dock.HILITE_ALPHA, "at the highlight's alpha")
			Move(s, 700, 300)
			AssertEq(h._points[1].point, "TOPRIGHT", "on the left it ends at the Auction House's left edge")
			AssertEq(h._points[1].x, -4, "with the 4 px gap")
		end)
	end)

	Test("Quick list drag: a release after a drag docks to the highlighted side, hides the highlight and is not a click", function()
		WithStubs(function()
			local s = Setup(true)
			Press(s, 1000, 300)
			Move(s, 700, 300)
			Release(s, 700, 300)
			AssertEq(s.calls.dock[1], "left", "docks to the left, the side the cursor is on")
			AssertEq(#s.calls.dock, 1, "once")
			AssertEq(s.calls.click, 0, "a drag is never a click")
			AssertEq(s.drag.Highlight():IsShown(), false, "the highlight is hidden at the release")
			AssertEq(s.drag.IsDragging(), false, "the drag is over")
			AssertEq(s.grab:GetScript("OnUpdate"), nil, "and the grip stops following the cursor")
		end)
	end)

	Test("Quick list drag: a strip press that moves is a drag, so the strip does not open on the release", function()
		WithStubs(function()
			local s = Setup(true)
			Press(s, 1000, 300)
			Move(s, 1010, 300)
			Release(s, 1010, 300)
			AssertEq(s.calls.click, 0, "the strip does not open after a drag")
			AssertEq(s.calls.dock[1], "right", "and it docks where the cursor was")
		end)
	end)

	Test("Quick list drag: a cancelled drag (the Auction House closed) docks nothing and hides the highlight", function()
		WithStubs(function()
			local s = Setup(true)
			Press(s, 1000, 300)
			Move(s, 700, 300)
			AssertEq(s.drag.Highlight():IsShown(), true, "the highlight shows while dragging")
			s.drag.Cancel()
			AssertEq(s.drag.Highlight():IsShown(), false, "the cancel hides it")
			AssertEq(s.drag.IsDragging(), false, "the drag is over")
			AssertEq(s.grab:GetScript("OnUpdate"), nil, "the grip stops following the cursor")
			Release(s, 700, 300)
			AssertEq(#s.calls.dock, 0, "nothing docks after a cancel")
			AssertEq(s.calls.click, 0, "and the release is not a click")
		end)
	end)

	Test("Quick list drag: only the left button starts it, and a right press changes nothing", function()
		WithStubs(function()
			local s = Setup(true)
			Press(s, 1000, 300, "RightButton")
			AssertEq(s.grab:GetScript("OnUpdate"), nil, "a right press follows nothing")
			Release(s, 1000, 300, "RightButton")
			AssertEq(s.calls.click, 0, "and is no click")
		end)
	end)

	Test("Quick list drag: when OnMouseUp never arrives, IsMouseButtonDown false ends the drag and docks once", function()
		local savedDown = _G.IsMouseButtonDown
		WithStubs(function()
			local down = true
			_G.IsMouseButtonDown = function(btn)
				return btn == "LeftButton" and down
			end
			local s = Setup(true)
			Press(s, 1000, 300)
			Move(s, 700, 300)
			AssertEq(s.drag.IsDragging(), true, "dragging while button is down")
			down = false
			Move(s, 700, 300)
			AssertEq(#s.calls.dock, 1, "docks once when button goes up without OnMouseUp")
			AssertEq(s.calls.dock[1], "left", "to the highlighted side")
			AssertEq(s.calls.click, 0, "not a click")
			AssertEq(s.drag.Highlight():IsShown(), false, "highlight hides")
			AssertEq(s.grab:GetScript("OnUpdate"), nil, "OnUpdate clears")
			-- A late OnMouseUp after OnUpdate already released does nothing.
			Release(s, 700, 300)
			AssertEq(#s.calls.dock, 1, "late OnMouseUp does not dock again")
		end)
		_G.IsMouseButtonDown = savedDown
	end)

	Test("Quick list roll: a drag pressed during a roll docks at its release, and the roll is never clipped", function()
		WithStubs(function()
			local s = Setup(false)
			local clips = CountClips(s.frame)
			local ends = {}
			local roller = Dock.NewRoller(s.frame, function(w) ends[#ends + 1] = w end)
			Press(s, 1000, 300)
			Move(s, 1100, 300)
			AssertEq(s.drag.IsDragging(), true, "the drag runs")
			roller.Start(340)
			Fire(s.frame, "OnUpdate", 0.1)
			Move(s, 1100, 300)
			Release(s, 1100, 300)
			AssertEq(s.calls.dock[1], "right", "the release docks to the side under the cursor")
			AssertEq(#s.calls.dock, 1, "once")
			AssertEq(s.calls.click, 0, "a drag is not a click")
			Fire(s.frame, "OnUpdate", 0.2)
			AssertEq(ends[1], 340, "the roll still ends at its target")
			AssertEq(clips.n, 0, "the window was never clipped during the drag or the roll")
		end)
	end)
end
