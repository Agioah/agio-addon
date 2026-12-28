-- Offline tests of the sale animations (#256): the posting flight (SaleMotion, on Motion.Progress with linear time: a trail of three
-- copies, pooled frames, and one short accent blink of the entry's label FontString on landing), the sale notice (SaleNotice: the sales
-- within one second make one toast, the exact net, the count up, the coin's effects on one timeline), the linear option of
-- Motion.Progress, and the wiring of the accounting event, the Vender posting and the "Mis Subastas" target. Loaded by
-- tests/run.lua:
--   assert(loadfile("../tests/sale_motion.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Motion = Agio.Motion
	local Flight = Agio.UI.SaleMotion
	local Notice = Agio.UI.SaleNotice

	-- An animation of the fake client: its Set* calls are stored as _SetName, and a bare one has no Set* at all.
	local function NewAnim(kind, bare)
		if bare then
			return {}
		end
		local a = { _kind = kind }
		return setmetatable(a, {
			__index = function(_, k)
				if type(k) == "string" and k:match("^Set") then
					return function(self, ...)
						self["_" .. k] = { ... }
						return self
					end
				end
				return nil
			end,
		})
	end

	-- An animation group of the fake client: Play counts, CreateAnimation keeps the animations in order.
	local function NewGroup(bare)
		local g = { _played = 0, _anims = {} }
		g.Play = function(self)
			self._played = self._played + 1
		end
		g.CreateAnimation = function(self, kind)
			local a = NewAnim(kind, bare)
			self._anims[#self._anims + 1] = a
			return a
		end
		return g
	end

	-- A fake frame of the client: its place, size, level, visibility, scale and alpha are stored as the code sets them. A hide
	-- fires the OnHide script that was hooked (as the client does), so a run owned by the frame ends with its hide.
	-- _noAnim: the client has no animation group for it; _bareAnim: its scale animation has no Set* methods.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _visible = true, _scale = 1, _alpha = 1, _cx = 0, _cy = 0, _text = "", _tex = nil }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "IsVisible" then return function(s) return s._visible end end
				if k == "IsShown" then return function(s) return s._shown end end
				if k == "GetCenter" then return function(s) return s._cx, s._cy end end
				if k == "GetEffectiveScale" then return function() return 1 end end
				if k == "SetScale" then return function(s, v) s._scale = v end end
				if k == "GetScale" then return function(s) return s._scale end end
				if k == "SetAlpha" then return function(s, v) s._alpha = v end end
				if k == "SetPoint" then return function(s, pt, rel, rpt, x, y) s._pt, s._rel, s._rpt, s._px, s._py = pt, rel, rpt, x, y; s._points = (s._points or 0) + 1 end end
				if k == "SetAllPoints" then return function(s) s._allPoints = true end end
				if k == "ClearAllPoints" then return function(s) s._points = 0 end end
				if k == "SetSize" then return function(s, width, height) s._w, s._h = width, height end end
				if k == "SetFrameLevel" then return function(s, level) s._level = level end end
				if k == "GetParent" then return function(s) return s._parent end end
				if k == "GetFontObject" then return function(s) return s._fontObj end end
				if k == "SetFontObject" then return function(s, fo) s._fontObj = fo end end
				if k == "GetFont" then return function(s) return s._fontFile, s._fontSize, s._fontFlags end end
				if k == "SetFont" then return function(s, file, size, flags) s._fontFile, s._fontSize, s._fontFlags = file, size, flags end end
				if k == "GetJustifyH" then return function(s) return s._justH end end
				if k == "SetJustifyH" then return function(s, v) s._justH = v end end
				if k == "GetJustifyV" then return function(s) return s._justV end end
				if k == "SetJustifyV" then return function(s, v) s._justV = v end end
				if k == "SetTextColor" then return function(s, r, g, b, a) s._color = { r, g, b, a } end end
				if k == "GetTextColor" then return function(s) local c = s._color or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end end
				if k == "HookScript" then
					return function(s, event, fn)
						if event == "OnHide" then
							s._onHide = fn
						end
					end
				end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then
					return function(s)
						local was = s._shown
						s._shown = false
						if was and s._onHide then
							s._onHide(s)
						end
					end
				end
				if k == "SetTexture" then return function(s, v) s._tex = v end end
				if k == "SetText" then return function(s, v) s._text = tostring(v or "") end end
				if k == "GetText" then return function(s) return s._text end end
				if k == "CreateAnimationGroup" then
					return function(s)
						if s._noAnim then
							return nil
						end
						s._groups = (s._groups or 0) + 1
						s._lastGroup = NewGroup(s._bareAnim)
						return s._lastGroup
					end
				end
				if k == "CreateTexture" then
					return function(s, name, layer)
						local t = NewWidget("Texture")
						t._name, t._layer, t._parent = name, layer, s
						s._textures = (s._textures or 0) + 1
						return t
					end
				end
				if k == "CreateFontString" then
					return function(s, name, layer)
						local fs = NewWidget("FontString")
						fs._name, fs._layer, fs._parent = name, layer, s
						s._fontStrings = s._fontStrings or {}
						s._fontStrings[#s._fontStrings + 1] = fs
						return fs
					end
				end
				if k == "CreateFrame" then return function() return NewWidget("Frame") end end
				return function() end
			end,
		})
	end

	-- Runs fn with the fake client's frames and UIParent, the animations on or off, and restores everything afterwards. A frame
	-- made with a parent is kept in the parent's _kids (the landing light is the entry's child).
	local function Scoped(on, fn)
		return function()
			local savedCreate, savedUI, savedDb = _G.CreateFrame, _G.UIParent, Agio.db
			local created = { n = 0 }
			_G.UIParent = NewWidget("Frame")
			_G.CreateFrame = function(kind, _, parent)
				created.n = created.n + 1
				local w = NewWidget(kind)
				if parent then
					parent._kids = parent._kids or {}
					parent._kids[#parent._kids + 1] = w
				end
				return w
			end
			Agio.db = { uiAnimationsEnabled = on }
			local ok, err = pcall(fn, created)
			_G.CreateFrame, _G.UIParent, Agio.db = savedCreate, savedUI, savedDb
			if not ok then
				error(err, 0)
			end
		end
	end

	-- A visible row icon box at (x, y) and a visible entry at (x, y).
	local function At(x, y)
		local f = NewWidget("Frame")
		f._cx, f._cy = x, y
		return f
	end

	-- Where a frame is on screen, in UIParent's units: its offset times its scale (the offset is divided by the scale).
	local function Real(frame)
		return frame._px * frame._scale, frame._py * frame._scale
	end

	local function Near(actual, wanted, msg, tol)
		AssertTrue(math.abs(actual - wanted) <= (tol or 0.01), msg .. " (got " .. tostring(actual) .. ", want " .. tostring(wanted) .. ")")
	end

	Test("Motion.Progress: opts.linear gives fn the linear time, and the default run stays eased", Scoped(true, function()
		local linear, eased = {}, {}
		local a, b = {}, {}
		Motion.Progress(a, 1.0, function(p) linear[#linear + 1] = p end, { linear = true })
		Motion.Progress(b, 1.0, function(p) eased[#eased + 1] = p end)
		Motion.TickForTests(0.5)
		AssertEq(linear[#linear], 0.5, "the linear run is at 0.5 of its time after half its time")
		Near(eased[#eased], 0.875, "the default run is eased: 1 - 0.5^3", 1e-9)
		Motion.TickForTests(1)
		AssertEq(linear[#linear], 1, "the linear run ends with 1")
		AssertEq(eased[#eased], 1, "the eased run ends with 1")
	end))

	Test("Sale flight: an accepted posting's icon flies to the entry for 0.95 s, and every copy goes back to the pool", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight starts")
		AssertEq(Motion.IsProgressing(source), false, "the source itself does not move")
		AssertEq(#Flight.FlyingCopies(), 1, "one copy flies")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), 1, "it is still flying at 0.5 s")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), 0, "it has landed at 0.95 s: no copy flies")
		local idle = Flight.Pooled()
		AssertTrue(idle >= 4, "the main copy and its three trail copies went back to the pool")
		AssertEq(Flight.Fly(source, "icon-path"), true, "a second flight starts after the first ended")
		AssertEq(Flight.Pooled(), idle - 4, "the second flight takes four pooled frames: its copy and its trail")
	end))

	Test("Sale flight: the copy is 32 px and drawn above its trail; it starts on its source, grows in the lift, and is opaque", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		Flight.Fly(source, "icon-path")
		local copy = Flight.FlyingCopies()[1]
		AssertEq(copy._w, 32, "the copy is 32 px")
		AssertTrue(copy._level > Flight.TrailsOf(copy)[1]._level, "the copy is drawn above its trail")
		local x, y = Real(copy)
		Near(x, 100, "the copy starts on its source (x)")
		Near(y, 100, "the copy starts on its source (y)")
		Near(copy._scale, 1, "the copy starts at scale 1")
		Motion.TickForTests(0.152)
		x, y = Real(copy)
		Near(x, 100, "the copy stays on its start through the lift (x)")
		Near(y, 100, "the copy stays on its start through the lift (y)")
		Near(copy._scale, 1.5, "the lift ends at scale 1.5")
		AssertEq(copy._alpha, 1, "opaque in the lift")
		Motion.TickForTests(1)
	end))

	Test("Sale flight: at 50 % of the time the copy is still on its way (30 to 70 % of the distance), opaque, and past 92 % it fades", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		Flight.Fly(source, "icon-path")
		local copy = Flight.FlyingCopies()[#Flight.FlyingCopies()]
		local total = math.sqrt(400 * 400 + 200 * 200)
		Motion.TickForTests(0.475)
		local x, y = Real(copy)
		local fraction = math.sqrt((x - 100) * (x - 100) + (y - 100) * (y - 100)) / total
		AssertTrue(fraction > 0.3 and fraction < 0.7, "at 50 % of the time the copy is " .. tostring(fraction) .. " of the way, not at the aim")
		AssertTrue(copy._scale > 0.7 and copy._scale < 1.5, "the copy is between its two scales in the travel")
		AssertEq(copy._alpha, 1, "opaque at 50 %")
		Motion.TickForTests(0.399)
		AssertTrue(copy._alpha > 0.99, "still opaque just before 92 %")
		Motion.TickForTests(0.038)
		Near(copy._alpha, 0.5, "half faded at 96 % of the flight", 0.02)
		Motion.TickForTests(0.1)
		AssertEq(#Flight.FlyingCopies(), 0, "landed")
	end))

	Test("Sale flight: the trail shows the flight 0.05, 0.10 and 0.15 of the flight earlier, is hidden in the lift, and is 45, 30 and 15 % opaque", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		Flight.Fly(source, "icon-path")
		local copy = Flight.FlyingCopies()[#Flight.FlyingCopies()]
		local trails = Flight.TrailsOf(copy)
		AssertEq(#trails, 3, "three trail copies")
		Motion.TickForTests(0.15)
		for k = 1, 3 do
			AssertEq(trails[k]._shown, false, "trail " .. k .. " is hidden while its delayed progress is in the lift")
		end
		Motion.TickForTests(0.325)
		local distances = {}
		local mx, my = Real(copy)
		distances[0] = math.sqrt((mx - 100) * (mx - 100) + (my - 100) * (my - 100))
		local alphas = { 0.45, 0.30, 0.15 }
		for k = 1, 3 do
			AssertEq(trails[k]._shown, true, "trail " .. k .. " is shown on the travel")
			AssertEq(trails[k]._alpha, alphas[k], "trail " .. k .. " is " .. alphas[k] .. " of the main alpha")
			local tx, ty = Real(trails[k])
			distances[k] = math.sqrt((tx - 100) * (tx - 100) + (ty - 100) * (ty - 100))
		end
		AssertTrue(distances[0] > distances[1] and distances[1] > distances[2] and distances[2] > distances[3] and distances[3] > 0,
			"each trail stands further back on the curve than the one before it")
		Motion.TickForTests(1)
		AssertEq(trails[1]._shown, false, "the trail ends with the copy")
	end))

	Test("Sale flight: landing without a label does not touch the entry or create any overlay", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		entry._scale = 1
		entry._alpha = 1
		Flight.SetTarget(function() return entry, nil end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight starts")
		local copy = Flight.FlyingCopies()[1]
		local trails = Flight.TrailsOf(copy)
		local beforePool = Flight.Pooled()
		Motion.TickForTests(1)
		AssertEq(#Flight.FlyingCopies(), 0, "no copy flies after the flight ends")
		AssertEq(entry._scale, 1, "the entry's scale does not change")
		AssertEq(entry._alpha, 1, "the entry's alpha does not change")
		AssertEq(entry._kids, nil, "no new frame is made on the entry")
		AssertEq(entry._textures, nil, "no new texture is made on the entry")
		AssertEq(entry._fontStrings, nil, "no blink FontString is made without a label")
		AssertEq(entry._groups, nil, "no animation group is made on the entry")
		AssertEq(Flight.Pooled(), beforePool + 4, "all four copies are back in the pool")
		AssertEq(copy._shown, false, "the main copy is hidden")
		for k = 1, 3 do
			AssertEq(trails[k]._shown, false, "trail copy " .. k .. " is hidden")
		end
	end))

	Test("Sale flight landing blink: one OVERLAY FontString blinks 0 -> 0.8 -> 0 in 0.5 s over the label without touching it", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		local label = entry:CreateFontString(nil, "ARTWORK")
		label._text = "Mis Subastas"
		label._fontFile, label._fontSize, label._fontFlags = "Fonts\\FRIZQT__.TTF", 12, ""
		label._fontObj = "GameFontNormal"
		label._justH, label._justV = "LEFT", "MIDDLE"
		label._color = { 0.8, 0.8, 0.8, 1 }
		label._alpha = 1
		label._pt, label._rel, label._rpt, label._px, label._py = "LEFT", entry, "LEFT", 10, 0

		Flight.SetTarget(function() return entry, label end)
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.95)
		-- Landing happened: one overlay FontString created on label's parent, no textures or animation groups.
		AssertEq(#entry._fontStrings, 2, "one blink FontString created on the label's parent")
		AssertEq(entry._textures, nil, "no texture is created for the blink")
		AssertEq(entry._groups, nil, "no animation group is created on the entry")
		local blink = entry._fontStrings[2]
		AssertEq(blink._layer, "OVERLAY", "blink FontString is on OVERLAY layer")
		AssertEq(blink._text, "Mis Subastas", "blink copies the label text")
		AssertEq(blink._fontFile, "Fonts\\FRIZQT__.TTF", "blink copies the font file")
		AssertEq(blink._fontSize, 12, "blink copies the font size")
		AssertEq(blink._fontObj, "GameFontNormal", "blink copies the font object")
		AssertEq(blink._justH, "LEFT", "blink copies horizontal justification")
		AssertEq(blink._pt, "LEFT", "blink anchors with one point to the label's justify side")
		AssertEq(blink._rel, label, "blink anchors to the label itself")
		AssertEq(blink._points, 1, "blink uses exactly one SetPoint")
		AssertEq(blink._allPoints, nil, "blink never calls SetAllPoints")
		AssertEq(blink._shown, true, "blink is shown on landing")
		Near(blink._alpha, 0, "blink starts at alpha 0")

		Motion.TickForTests(0.2)
		Near(blink._alpha, 0.8, "blink peaks at alpha 0.8 at 0.2 s")
		Motion.TickForTests(0.15)
		Near(blink._alpha, 0.4, "blink fades linearly down (0.4 at 0.35 s)")
		Motion.TickForTests(0.15)
		AssertEq(blink._shown, false, "blink is hidden after 0.5 s")
		AssertEq(blink._alpha, 0, "blink ends at alpha 0")
		-- The label itself is completely untouched.
		AssertEq(label._text, "Mis Subastas", "label text untouched")
		AssertEq(label._alpha, 1, "label alpha untouched")
		AssertEq(label._color[1], 0.8, "label colour untouched")
		AssertEq(label._pt, "LEFT", "label point untouched")
		AssertEq(label._px, 10, "label offset untouched")

		-- Second landing reuses the single FontString and restarts the blink.
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.95)
		AssertEq(#entry._fontStrings, 2, "still only one blink FontString after a second landing")
		AssertEq(blink._shown, true, "blink starts again on second landing")
		Motion.TickForTests(0.2)
		Near(blink._alpha, 0.8, "second landing peaks at 0.8")
		-- Third landing mid-blink restarts it cleanly instead of stacking.
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.95)
		AssertEq(#entry._fontStrings, 2, "still only one blink FontString after overlapping landings")
		Near(blink._alpha, 0, "overlapping landing restarts the blink at 0")
		Motion.TickForTests(0.5)
		AssertEq(blink._shown, false, "restarted blink hides after 0.5 s")
	end))

	Test("Sale flight landing blink: hiding the label during the blink hides it at once", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		local label = entry:CreateFontString(nil, "ARTWORK")
		label._text = "Mis Subastas"
		Flight.SetTarget(function() return entry, label end)
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.95)
		local blink = entry._fontStrings[2]
		Motion.TickForTests(0.1)
		AssertEq(blink._shown, true, "blink is running")
		label._visible = false
		Motion.TickForTests(0.05)
		AssertEq(blink._shown, false, "blink hides when the label is hidden")
	end))

	Test("Sale flight: an entry that is not on screen takes no flight", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		entry._visible = false
		Flight.SetTarget(function() return entry end)
		AssertEq(Flight.Fly(source, "icon-path"), false, "no flight to a hidden entry")
		Flight.SetTarget(nil)
		AssertEq(Flight.Fly(source, "icon-path"), false, "no target at all: no flight")
	end))

	Test("Sale flight: with the animations off nothing moves", Scoped(false, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		AssertEq(Flight.Fly(source, "icon-path"), false, "the animations off: no flight")
	end))

	Test("Sale flight: QA's suppression turns the flight off as well", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		Motion.SetSuppressed(true)
		local flying = Flight.Fly(source, "icon-path")
		Motion.SetSuppressed(false)
		AssertEq(flying, false, "QA's suppression: no flight")
	end))

	Test("Sale flight: several postings fly at once, each to the entry, and all end in the pool", Scoped(true, function()
		local entry = At(500, 300)
		Flight.SetTarget(function() return entry end)
		-- A copy left by an earlier test lands here first, so `before` counts only this test's own state.
		Motion.TickForTests(1)
		local before = #Flight.FlyingCopies()
		AssertEq(Flight.Fly(At(100, 100), "a"), true, "the first flight")
		AssertEq(Flight.Fly(At(100, 140), "b"), true, "the second flight, while the first flies")
		AssertEq(#Flight.FlyingCopies(), before + 2, "two copies fly together")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), before + 2, "both still fly at 0.5 s")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), before, "both landed")
		AssertEq(Flight.Fly(At(100, 180), "c"), true, "a third flight after both ended")
		AssertEq(#Flight.FlyingCopies(), before + 1, "the third flies alone")
		Motion.TickForTests(1)
		AssertEq(#Flight.FlyingCopies(), before, "and lands too")
	end))

	-- The notice: a fake toast as Kit shows it, with a message label the notice writes.
	local function FakeToast()
		local toast = NewWidget("Frame")
		toast._msg = NewWidget("FontString")
		return toast
	end

	-- Captures the notices Kit would show: { message, kind, duration, opts }.
	local function WithCapturedNotify(fn)
		local saved = Agio.Kit.Notify
		local shown = {}
		Agio.Kit.Notify = function(message, kind, duration, opts)
			shown[#shown + 1] = { message = message, kind = kind, duration = duration, opts = opts }
		end
		local ok, err = pcall(fn, shown)
		Agio.Kit.Notify = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with a fake client timer that keeps the scheduled callbacks; the real timer comes back afterwards. The window of
	-- the last sale is closed at the end, so the next test starts with no notice open.
	local function WithFakeTimer(fn)
		local saved = _G.C_Timer
		local timers = {}
		_G.C_Timer = { After = function(sec, cb) timers[#timers + 1] = { sec = sec, fn = cb } end }
		local ok, err = pcall(fn, timers)
		if timers[#timers] then
			timers[#timers].fn()
		end
		_G.C_Timer = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Sale notice: one toast names the item, counts up with out() to the exact net in 1.2 s, and stays 5.5 s", Scoped(true, function()
		WithCapturedNotify(function(shown)
			local net = 1234567
			AssertEq(Notice.Show({ name = "Ore", net = net }), true, "the sale shows its notice")
			AssertEq(#shown, 1, "one toast per sale")
			AssertEq(shown[1].kind, "success", "a sale is a success toast")
			AssertEq(shown[1].duration, 5.5, "the notice stays 5.5 s")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			local total = Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(net, false))
			AssertTrue(toast._msg._text ~= total, "the amount starts below the total")
			Motion.TickForTests(0.2)
			AssertTrue(toast._msg._text ~= total, "the amount is still counting")
			Motion.TickForTests(0.7)
			AssertTrue(toast._msg._text ~= total, "the count is still running at 0.9 s")
			Motion.TickForTests(0.3)
			AssertEq(toast._msg._text, total, "the count ends on the exact total at 1.2 s")
			AssertEq(toast._coin ~= nil, true, "the coin is on the toast")
		end)
	end))

	Test("Sale notice: the amount is coloured like every money text, and the count-up keeps its colours", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 124005 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			AssertTrue(toast._msg._text:find("|cff", 1, true) ~= nil, "the starting amount has colour codes")
			Motion.TickForTests(0.2)
			AssertTrue(toast._msg._text:find("|cff", 1, true) ~= nil, "the counting amount keeps its colour codes")
			Motion.TickForTests(1.0)
			AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(124005, false)),
				"the final text is the coloured exact total")
			AssertTrue(toast._msg._text:find("|r", 1, true) ~= nil, "every colour is closed")
		end)
	end))

	Test("Sale notice: with the animations off the exact total shows at once, and no coin shines", Scoped(false, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 5000 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(5000, false)),
				"the exact total at once")
			AssertEq(toast._coin, nil, "no coin with the animations off")
		end)
	end))

	Test("Sale notice: a sale with no gold shows no notice", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 0 }), false, "no gold, no notice")
			AssertEq(Notice.Show(nil), false, "no sale, no notice")
			AssertEq(Notice.Add({ name = "Ore", net = 0 }), false, "no gold, nothing waits")
			AssertEq(#shown, 0, "nothing is shown")
		end)
	end))

	Test("Sale notice: the accounting's sale event shows one notice for that sale", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				Agio.Events.Emit("AH_SALE_RECORDED", { itemKey = { itemID = 1 }, name = "Ore", qty = 1, net = 4321 })
				AssertEq(#timers, 1, "the sale opens its window")
				timers[1].fn()
				AssertEq(#shown, 1, "one sale, one notice")
				AssertEq(shown[1].message, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(0, false)),
					"the single sale keeps the single text (the amount counts up from 0)")
			end)
		end)
	end))

	Test("Sale notice window: a sale shows at once; thirty sales at once change that one notice to their number and sum", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				local toast = FakeToast()
				local sum = 0
				local first = 1000 + 7
				sum = sum + first
				AssertEq(Notice.Add({ name = "Ore", net = first }), true, "the first sale joins a window")
				AssertEq(#shown, 1, "the first sale shows its notice at once")
				shown[1].opts.onShown(toast)
				AssertEq(#timers, 1, "the window opens after the first sale")
				for i = 2, 30 do
					local net = 1000 * i + 7
					sum = sum + net
					AssertEq(Notice.Add({ name = "Ore", net = net }), true, "sale " .. i .. " joins the window")
				end
				AssertEq(#shown, 1, "the later sales do not open a second toast")
				AssertEq(#timers, 30, "each sale restarts the window")
				AssertEq(timers[1].sec, 1, "the window is one second")
				timers[1].fn()
				AssertEq(Notice.Add({ name = "Ore", net = 1 }), true, "an older window does not close the notice")
				sum = sum + 1
				AssertEq(#shown, 1, "still one notice")
				Motion.TickForTests(1.2)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 31, Agio.Money.Format(sum, false)),
					"the number of sales and the exact sum of their nets")
				timers[#timers].fn()
				AssertEq(Notice.Add({ name = "Ore", net = 500 }), true, "a sale after the window is its own notice")
				AssertEq(#shown, 2, "a later sale after the window shows a new toast")
				AssertEq(shown[2].message, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(0, false)),
					"a single sale keeps the single text (the amount counts up from 0)")
			end)
		end)
	end))

	Test("Sale notice window: sales that join before the toast is on screen show their count and sum when it appears", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function()
				Notice.Add({ name = "Ore", net = 1000 })
				Notice.Add({ name = "Ore", net = 2000 })
				AssertEq(#shown, 1, "one notice for the two sales")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				Motion.TickForTests(1.2)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 2, Agio.Money.Format(3000, false)),
					"the queued notice shows both sales")
			end)
		end)
	end))

	Test("Sale notice window: with the animations off a joining sale changes the text at once", Scoped(false, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function()
				Notice.Add({ name = "Ore", net = 1000 })
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(1000, false)),
					"the first sale at its exact total")
				Notice.Add({ name = "Ore", net = 500 })
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 2, Agio.Money.Format(1500, false)),
					"the joining sale changes the text at once")
			end)
		end)
	end))

	Test("Sale notice: the coin is 22 px and pops 0.2 -> 1.35 -> 1 in 0.4 s; the shines and the burst play on one timeline", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 5000 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			local coin, body = toast._coin, toast._coin._body
			local shine = body._shine
			local clock = 0
			local function GoTo(sec)
				Motion.TickForTests(sec - clock)
				clock = sec
			end
			AssertEq(coin._w, 22, "the coin is 22 px")
			Near(body._scale, 0.2, "the pop starts at 0.2")
			AssertEq(toast._coin._bursts[1]._shown, true, "the burst starts at the coin's centre")
			local startX = Real(toast._coin._bursts[6])
			Near(startX, 0, "the burst starts at the centre (x)", 0.01)

			GoTo(0.24)
			Near(body._scale, 1.35, "the pop peaks at 60 % of 0.4 s")
			AssertEq(shine._shown, true, "the first shine crosses")
			GoTo(0.3)
			Near(shine._px, 0, "the band is in the middle of the coin at half of its crossing")
			Near(shine._alpha, 0.85, "the band is at its brightest in the middle")
			GoTo(0.4)
			Near(body._scale, 1, "the pop ends at scale 1")
			GoTo(0.45)
			local bx, by = Real(toast._coin._bursts[6])
			Near(bx, 45.5, "the last burst coin is at its 52 px offset times out(0.5) (x)", 0.05)
			Near(by, 10.5, "the last burst coin is at its 12 px offset times out(0.5) (y)", 0.05)
			GoTo(0.8)
			AssertEq(shine._shown, false, "between the two shines the band is hidden")
			Near(toast._coin._bursts[1]._alpha, 0.2778, "the burst fades out after 60 %", 0.01)
			GoTo(1.0)
			AssertEq(toast._coin._bursts[1]._shown, false, "the burst is gone after 0.9 s")
			GoTo(1.4)
			AssertEq(shine._shown, true, "the second shine crosses from 1.1 s")
			Near(shine._px, 0, "the second band is in the middle at 1.4 s")
			GoTo(1.8)
			AssertEq(shine._shown, false, "the coin is at rest after its timeline")
			AssertEq(Motion.IsProgressing(coin), false, "the coin's timeline has ended")
		end)
	end))

	Test("Sale notice window: a joining sale plays the pop and the burst again, and not the shines", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function()
				Notice.Add({ name = "Ore", net = 1000 })
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				Motion.TickForTests(1.5)
				local body, bursts = toast._coin._body, toast._coin._bursts
				AssertEq(body._shine._shown, true, "the second shine is up before the join")
				Notice.Add({ name = "Ore", net = 500 })
				AssertEq(body._scale, 0.2, "the pop starts again at 0.2")
				AssertEq(bursts[1]._shown, true, "the burst starts again")
				AssertEq(body._shine._shown, false, "no shine on a join")
				Motion.TickForTests(0.5)
				AssertEq(body._scale, 1, "the pop is over")
				AssertEq(bursts[1]._shown, true, "the burst is still going")
				Motion.TickForTests(0.5)
				AssertEq(bursts[1]._shown, false, "the burst is over")
			end)
		end)
	end))

	Test("Sale notice: a toast that Kit reuses for a plain notice shows no burst", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 5000 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			Motion.TickForTests(0.3)
			-- Kit reuses a pooled toast for a plain notice: it hides the coin first (ShowToastItem).
			toast._coin:Hide()
			AssertEq(Motion.IsProgressing(toast._coin), false, "hiding the coin ends the coin's timeline")
			for i = 1, #toast._coin._bursts do
				AssertEq(toast._coin._bursts[i]._shown, false, "burst coin " .. i .. " is hidden")
			end
			Motion.TickForTests(2)
			AssertEq(toast._coin._body._shine._shown, false, "no shine comes back")
		end)
	end))

	Test("Live sale notice: single sale shows toast with coin shine, invalid input is ignored", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive(nil), false, "nil rejected")
				AssertEq(Notice.AddLive({ name = "" }), false, "empty name rejected")
				AssertEq(#shown, 0, "no toast for invalid input")
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "valid live sale accepted")
				AssertEq(#shown, 1, "one toast shown")
				AssertEq(shown[1].message, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "single live sale text")
				AssertEq(shown[1].duration, 5.5, "the live notice stays 5.5 s")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertTrue(toast._coin ~= nil, "coin created for shine animation")
				Motion.TickForTests(0.7)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "text remains after shine")
				timers[#timers].fn()
			end)
		end)
	end))

	Test("Live sale notice: multiple sales within window coalesce into count", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "first live sale")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(Notice.AddLive({ name = "Bar" }), true, "second live sale joins")
				AssertEq(#shown, 1, "still one toast")
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live_many", 2), "coalesced count text")
				timers[#timers].fn()
			end)
		end)
	end))

	Test("Live sale notice: animations off shows static text with no coin", Scoped(false, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "live sale accepted")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "static live sale text")
				AssertEq(toast._coin, nil, "no coin when animations off")
				timers[#timers].fn()
			end)
		end)
	end))

	-- The wiring: the sources the flight, the target and the notice read.
	local function ReadSrc(path)
		local f = assert(io.open(path, "rb"))
		local text = f:read("*a")
		f:close()
		return (text:gsub("\r\n", "\n"))
	end

	Test("Sale motion wiring: the accounting sends the exact net once per sale, Vender flies the accepted posting, and the nav entry is the target", function()
		local acc = ReadSrc("Agio_Accounting/Core/Accounting.lua")
		AssertTrue(acc:find('Agio.Events.Emit("AH_SALE_RECORDED"', 1, true) ~= nil, "the accounting emits the sale")
		AssertTrue(acc:find("net = netSale", 1, true) ~= nil, "the notice gets the net the seller receives")
		local owned = ReadSrc("Agio_AH/Modules/OwnedAuctions.lua")
		AssertTrue(owned:find('Agio.Events.Emit("AH_AUCTION_SOLD"', 1, true) ~= nil, "owned auctions emits live sale event")
		local notice = ReadSrc("Agio/UI/SaleNotice.lua")
		AssertTrue(notice:find('Agio.Events.On("AH_AUCTION_SOLD"', 1, true) ~= nil, "sale notice listens to live sale event")
		local sell = ReadSrc("Agio_AH/UI/SellView.lua")
		local created = sell:match('AUCTION_HOUSE_AUCTION_CREATED", function%(%)(.-)\n\t\tend%)')
		AssertTrue(created ~= nil, "the confirmation handler is read")
		AssertTrue(created:find('SettlePendingPost("confirmed")', 1, true) ~= nil, "the flight follows the accepted posting")
		AssertTrue(created:find("Agio.UI.SaleMotion.FlyFrom, start)", 1, true) ~= nil,
			"the flight starts from the place the click recorded, not from the row that may be gone (#256)")
		AssertTrue(sell:find("Agio.UI.SaleMotion.Start(sources)", 1, true) ~= nil, "the click finds the place: the row, else the form's icon")
		local _, flightSites = sell:gsub("flight = flight,", "")
		AssertEq(flightSites, 2, "both pending postings (client confirmation and direct accept) keep the place")
		local motion = ReadSrc("Agio/UI/SaleMotion.lua")
		AssertTrue(motion:find('f:SetFrameStrata("TOOLTIP")', 1, true) ~= nil,
			"the copy is above the windows (TOOLTIP strata, over the MEDIUM windows)")
		local frame = ReadSrc("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find('navBar:ButtonFor("auctions")', 1, true) ~= nil, "the target is the Mis Subastas entry")
		AssertTrue(frame:find("btn._count:IsShown()", 1, true) ~= nil, "the counter is the target when it shows")
		AssertTrue(frame:find("btn._label and btn._label:IsVisible()", 1, true) ~= nil, "side/rail returns the nav button's visible label")
		AssertTrue(frame:find("return navBar, nil", 1, true) ~= nil, "the bar fallback returns nil label")
		AssertTrue(frame:find('tabButtons["auctions"]', 1, true) ~= nil, "tabs mode targets the auctions tab button")
		AssertTrue(frame:find("tab._label and tab._label:IsVisible()", 1, true) ~= nil, "tabs mode returns the tab button's visible label")
		AssertTrue(frame:find("return tabRow, nil", 1, true) ~= nil, "the tab row fallback returns nil label")
		local kit = ReadSrc("Agio/UI/Kit.lua")
		AssertTrue(kit:find("item.onShown", 1, true) ~= nil, "Kit runs a notice's onShown once the toast is on screen")
	end)
end
