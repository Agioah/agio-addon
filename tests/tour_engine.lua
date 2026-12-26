-- Tests of the guided tour engine (addons/Agio/UI/Tour.lua, docs/spec/01-CORE-API.md "Guided tour"): the contract, the boxes of
-- the zones, the card's place, the automatic start and its blocks, the marks (Listo marks; Salir, Escape and closing silence),
-- the section change, the skipped steps, one automatic tour per opening, the click on the dimmed area, the "?" button and the
-- shared state. The frames are the stub of tests/motion_windows.lua with geometry: a zone is a frame with a position and a size.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Tour = Agio.Tour
local Motion = Agio.Motion
local Theme = Agio.Theme

local KEYS = {
	main = "tour_test",
	bare = "tour_test_bare",
	paged = "tour_test_paged",
	leader = "tour_test_leader",
	compact = "tour_test_compact",
}

local function Fire(obj, script, ...)
	local list = obj._scripts[script]
	if list then
		for i = 1, #list do
			list[i](obj, ...)
		end
	end
end

local function NoOp() end

local Methods = {}

local function NewFrame(kind, name, parent)
	local f = {
		_kind = kind or "Frame",
		_name = name,
		_parent = parent,
		_children = {},
		_scripts = {},
		_shown = true,
		_alpha = 1,
		_l = 0,
		_t = 0,
		_w = 100,
		_h = 100,
		_text = "",
		_points = {},
		_level = 1,
	}
	if type(parent) == "table" and parent._children then
		parent._children[#parent._children + 1] = f
	end
	return setmetatable(f, {
		__index = function(_, k)
			if type(k) ~= "string" or not k:match("^%u") then
				return nil
			end
			return Methods[k] or NoOp
		end,
	})
end

function Methods.SetAlpha(self, a) self._alpha = a end
function Methods.GetAlpha(self) return self._alpha end
function Methods.Show(self)
	if not self._shown then
		self._shown = true
		Fire(self, "OnShow")
	end
end
function Methods.Hide(self)
	if self._shown then
		self._shown = false
		Fire(self, "OnHide")
	end
end
function Methods.SetShown(self, v)
	if v then
		Methods.Show(self)
	else
		Methods.Hide(self)
	end
end
function Methods.IsShown(self) return self._shown == true end
function Methods.IsVisible(self)
	local f = self
	while f do
		if f._shown ~= true then
			return false
		end
		f = f._parent
	end
	return true
end
function Methods.SetScript(self, ev, fn) self._scripts[ev] = fn and { fn } or nil end
function Methods.HookScript(self, ev, fn)
	local list = self._scripts[ev] or {}
	list[#list + 1] = fn
	self._scripts[ev] = list
end
function Methods.SetSize(self, w, h) self._w, self._h = w, h end
function Methods.SetWidth(self, w) self._w = w end
function Methods.SetHeight(self, h) self._h = h end
function Methods.GetWidth(self) return self._w end
function Methods.GetHeight(self) return self._h end
function Methods.GetLeft(self) return self._l end
function Methods.GetRight(self) return self._l + self._w end
function Methods.GetTop(self) return self._t end
function Methods.GetBottom(self) return self._t - self._h end
function Methods.SetPoint(self, ...) self._points[#self._points + 1] = { ... } end
function Methods.ClearAllPoints(self) self._points = {} end
function Methods.SetAllPoints(self) end
function Methods.GetFrameLevel(self) return self._level or 1 end
function Methods.SetFrameLevel(self, lv) self._level = lv end
function Methods.GetParent(self) return self._parent end
function Methods.GetEffectiveScale() return 1 end
function Methods.IsMouseOver() return false end
function Methods.SetText(self, v) self._text = tostring(v or "") end
function Methods.GetText(self) return self._text end
function Methods.GetStringWidth(self) return 6 * #tostring(self._text or "") end
function Methods.GetStringHeight() return 14 end
function Methods.CreateTexture(self) return NewFrame("Texture", nil, self) end
function Methods.CreateFontString(self) return NewFrame("FontString", nil, self) end
function Methods.CreateAnimationGroup()
	local group = { _anims = {}, _plays = 0 }
	group.CreateAnimation = function(g, kind)
		local anim = {
			_kind = kind,
			SetOrder = NoOp,
			SetFromAlpha = NoOp,
			SetToAlpha = NoOp,
			SetDuration = NoOp,
			SetSmoothing = NoOp,
		}
		g._anims[#g._anims + 1] = anim
		return anim
	end
	group.SetLooping = NoOp
	group.SetScript = NoOp
	group.Play = function(g) g._plays = g._plays + 1 end
	group.Stop = NoOp
	return group
end

--- A zone: a frame at (l, t) of the size w x h in the screen coordinates of the stub client.
local function Zone(l, t, w, h, parent)
	local f = NewFrame("Frame", nil, parent)
	f._l, f._t, f._w, f._h = l, t, w, h
	return f
end

local clock = 0
local pending = {}

--- Runs fn with the stub client. Motion runs are ticked to their end; the saved state is put back.
local function WithStub(fn)
	local saved = {
		createFrame = _G.CreateFrame,
		uiparent = _G.UIParent,
		special = _G.UISpecialFrames,
		combat = _G.InCombatLockdown,
		getTime = _G.GetTime,
		timer = _G.C_Timer,
		db = Agio.db,
		tips = _G.GameTooltip,
	}
	local uiparent = NewFrame("Frame", "UIParent")
	uiparent._l, uiparent._t, uiparent._w, uiparent._h = 0, 800, 1000, 800
	_G.UIParent = uiparent
	_G.UISpecialFrames = {}
	_G.CreateFrame = function(kind, name, parent)
		return NewFrame(kind, name, parent)
	end
	local combat = false
	_G.InCombatLockdown = function() return combat end
	clock = 0
	_G.GetTime = function() return clock end
	pending = {}
	_G.C_Timer = { After = function(delay, cb) pending[#pending + 1] = { delay = delay, cb = cb } end }
	_G.GameTooltip = NewFrame("Frame", "GameTooltip", uiparent)
	Agio.db = { welcomeStatus = { state = "done", at = 1 } }
	local env = { setCombat = function(v) combat = v end }
	Tour.ForTests.reset()
	Tour.ForTests.resetUi()
	local ok, err = pcall(fn, uiparent, env)
	Tour.ForTests.reset()
	Tour.ForTests.resetUi()
	Motion.TickForTests(100)
	Motion.SetSuppressed(false)
	_G.CreateFrame = saved.createFrame
	_G.UIParent = saved.uiparent
	_G.UISpecialFrames = saved.special
	_G.InCombatLockdown = saved.combat
	_G.GetTime = saved.getTime
	_G.C_Timer = saved.timer
	_G.GameTooltip = saved.tips
	Agio.db = saved.db
	if not ok then
		error(err, 0)
	end
end

local function Settle()
	Motion.TickForTests(5)
	Motion.TickForTests(5)
end

--- Runs the armed timers (the automatic starts) in order; returns their delays.
local function RunPending()
	local list = pending
	pending = {}
	local delays = {}
	for i = 1, #list do
		delays[i] = list[i].delay
		list[i].cb()
	end
	return delays
end

local seq = 0

--- A window of the tests with three zones. `key` names its tours; `sections` gives it pages (Shell's sections).
local function MakeWindow(key, sections)
	seq = seq + 1
	local f = Theme.Window.Create({
		key = key,
		name = "AgioTourTest" .. seq,
		title = "Prueba",
		sections = sections,
	})
	f._l, f._t, f._w, f._h = 100, 700, 600, 400
	f.zoneA = Zone(120, 680, 120, 40, f)
	f.zoneB = Zone(300, 600, 200, 60, f)
	f.zoneC = Zone(120, 400, 80, 40, f)
	f:Hide()
	return f
end

local function Strings()
	Agio.Strings.Register("tour_test", {
		a_title = { es = "Título", en = "Title" },
		a_text = { es = "Texto corto.", en = "Short text." },
		mode_ask = { es = "Pregunta", en = "Ask" },
	})
end

local function StepsFor()
	return {
		{ at = function(w) return w.zoneA end, title = "a_title", text = "a_text" },
		{ at = function(w) return w.zoneB end, title = "a_title", text = "a_text", mouse = "left" },
		{ at = function() return nil end, title = "a_title", text = "a_text" },
		{ at = function(w) return w.zoneC end, title = "a_title", text = "a_text", reveal = function(w) w.revealed = true end },
	}
end

local function RegisterTour(key, section, steps)
	Tour.Register({ window = key, section = section, strings = "tour_test", steps = steps })
end

-- ----------------------------------------------------------------------------

Test("tour contract: Get falls back to the window's \"_\" tour; a section has its own tour", function()
	local def = { window = "tour_contract", section = "_", strings = "tour_test", steps = {} }
	Tour.Register(def)
	AssertTrue(Tour.Get("tour_contract", "anything") == def, "a section without its own tour falls back to _")
	AssertTrue(Tour.Get("tour_contract", nil) == def, "nil section reads _")
	local other = { window = "tour_contract", section = "b", strings = "tour_test", steps = {} }
	Tour.Register(other)
	AssertTrue(Tour.Get("tour_contract", "b") == other, "a section has its own tour")
	AssertTrue(Tour.Get("tour_contract", "_") == def, "_ still reads the window's default")
	AssertTrue(Tour.Get("tour_no_such_window", "_") == nil, "a window without tours has none")
end)

Test("tour boxes: a zone is its box; a list joins its visible frames; nil members, hidden and empty ones are ignored", function()
	WithStub(function()
		local root = NewFrame("Frame", "root")
		local a = Zone(10, 100, 50, 20, root)
		local b = Zone(40, 90, 30, 30, root)
		local hidden = Zone(500, 500, 10, 10, root)
		hidden._shown = false
		local empty = Zone(0, 0, 0, 0, root)
		local box = Tour.ForTests.box(a)
		AssertEq(box.L, 10, "left of a zone")
		AssertEq(box.R, 60, "right of a zone")
		AssertEq(box.T, 100, "top of a zone")
		AssertEq(box.B, 80, "bottom of a zone")
		local joined = Tour.ForTests.box({ a, nil, b, hidden, empty })
		AssertEq(joined.L, 10, "joined left")
		AssertEq(joined.R, 70, "joined right takes the visible ones only")
		AssertEq(joined.B, 60, "joined bottom")
		AssertEq(Tour.ForTests.box({ hidden, empty, nil }), nil, "nothing visible means no zone")
		AssertEq(Tour.ForTests.box(nil), nil, "nil means no zone")
	end)
end)

Test("tour card: right of the zone when it fits; another side when it does not; always on the screen", function()
	WithStub(function()
		local zone = { L = 100, B = 300, R = 200, T = 350 }
		local x, top, side = Tour.ForTests.place(zone, 260, 120)
		AssertEq(side, "right", "the card goes right of the zone first")
		AssertEq(x, 200 + 18, "a gap of 18 px from the outline")
		AssertEq(top, 350, "its top edge is the zone's top")
		local farRight = { L = 900, B = 300, R = 980, T = 350 }
		local x2, _, side2 = Tour.ForTests.place(farRight, 260, 120)
		AssertTrue(side2 ~= "right", "no room on the right: another side")
		AssertTrue(x2 >= 0 and x2 + 260 <= 1000, "the card stays on the screen horizontally")
	end)
end)

Test("tour automatic start: blocked by an unfinished welcome, combat, suppression and a module's hold; a manual start ignores holds", function()
	WithStub(function(_, env)
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Agio.db.welcomeStatus = nil
		AssertEq(Tour.ForTests.autoBlock(w), "welcome_unfinished", "an unfinished welcome blocks the automatic start")
		Agio.db.welcomeStatus = { state = "skipped", at = 1 }
		env.setCombat(true)
		AssertEq(Tour.ForTests.autoBlock(w), "combat", "combat blocks it")
		env.setCombat(false)
		Motion.SetSuppressed(true)
		AssertEq(Tour.ForTests.autoBlock(w), "suppressed", "suppressed animations (QA, the viewer, smoke) block it")
		Motion.SetSuppressed(false)
		local held = true
		Tour.AddHold(function() return held end)
		AssertEq(Tour.ForTests.autoBlock(w), "hold", "a module's hold blocks the automatic start")
		AssertEq(Tour.Start(w, "auto"), false, "the automatic start does not run while held")
		held = false
		AssertEq(Tour.ForTests.autoBlock(w), nil, "nothing blocks it now")
		Tour.AddHold(function() return true end)
		AssertEq(Tour.Start(w, "button"), true, "the manual start ignores the holds")
	end)
end)

Test("tour first time: the section starts, Listo marks only that section, and it never starts again by itself", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		AssertTrue(Tour.ForTests.run() ~= nil, "the first visit runs the tour")
		Tour.Next() -- the zone B
		Settle()
		Tour.Next() -- the zone C (the step without a zone was skipped and not counted)
		Settle()
		AssertTrue(Tour.ForTests.run() ~= nil, "still running on the last zone")
		Tour.Next() -- Listo
		Settle()
		AssertEq(Tour.ForTests.run(), nil, "Listo ends the tour")
		AssertEq(Agio.db.tourSeen[KEYS.main]["_"], true, "Listo marks the section")
		AssertEq(Agio.db.tourSilenced, nil, "Listo silences nothing")
		w:Hide()
		w:Show()
		Settle()
		AssertEq(Tour.ForTests.run(), nil, "a seen section does not start again by itself")
	end)
end)

Test("tour leave: Salir silences the window without marking it; Escape silences it and leaves the window open", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		Tour.Leave()
		Settle()
		AssertEq(Agio.db.tourSilenced[KEYS.main], true, "Salir silences the window")
		AssertEq(Agio.db.tourSeen, nil, "Salir marks nothing")
		w:Hide()
		Agio.db.tourSilenced = nil
		w:Show()
		Settle()
		Tour.TryAuto(w)
		Tour.OnKey("ESCAPE")
		Settle()
		AssertEq(Agio.db.tourSilenced[KEYS.main], true, "Escape silences the window")
		AssertTrue(w:IsShown(), "Escape leaves the tour, the window stays open")
		w:Hide()
	end)
end)

Test("tour close: closing the window during its tour silences it; combat ends the tour without silencing it", function()
	WithStub(function(_, env)
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		AssertTrue(Tour.ForTests.run() ~= nil, "running")
		w:Hide()
		AssertEq(Tour.ForTests.run(), nil, "closing ends the tour")
		AssertEq(Agio.db.tourSilenced[KEYS.main], true, "closing the window silences it")
		Agio.db.tourSilenced = nil
		w:Show()
		Settle()
		Tour.Start(w, "button")
		AssertTrue(Tour.ForTests.run() ~= nil, "the \"?\" runs the tour again")
		env.setCombat(true)
		Tour.Finish(Tour.ForTests.run(), "combat", false)
		AssertEq(Agio.db.tourSilenced, nil, "combat does not silence")
		AssertEq(Tour.ForTests.run(), nil, "combat ends the tour at once")
		env.setCombat(false)
		w:Hide()
	end)
end)

Test("tour section change: a page change ends the old tour without marking, and the new section starts its own first time", function()
	WithStub(function()
		Strings()
		local sections = { { id = "a", label = "A" }, { id = "b", label = "B" } }
		RegisterTour(KEYS.paged, "a", StepsFor())
		RegisterTour(KEYS.paged, "b", StepsFor())
		local w = MakeWindow(KEYS.paged, sections)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		AssertEq(Tour.ForTests.run().section, "a", "the first section runs")
		w:SetSection("b")
		AssertEq(Tour.ForTests.run(), nil, "the section change ends the old tour")
		AssertEq(Agio.db.tourSeen, nil, "a section change marks nothing")
		AssertEq(Agio.db.tourSilenced, nil, "a section change silences nothing")
		RunPending()
		AssertEq(Tour.ForTests.run().section, "b", "the new section starts by itself the first time")
		Tour.Leave()
		Settle()
	end)
end)

Test("tour steps: a step without a zone is skipped and not counted; reveal runs only for the step shown", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		local list = Tour.ForTests.visibleSteps({ window = w, key = KEYS.main, section = "_", def = Tour.Get(KEYS.main, "_"), bad = {} })
		AssertEq(#list, 3, "three steps have a zone")
		Tour.TryAuto(w)
		Settle()
		AssertEq(w.revealed, nil, "reveal did not run for the first step")
		Tour.Next()
		Settle()
		Tour.Next()
		Settle()
		AssertEq(w.revealed, true, "reveal runs when its step is shown")
		Tour.Leave()
		Settle()
	end)
end)

Test("tour errors: an `at` that fails skips its step and the tour goes on", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", {
			{ at = function() error("boom") end, title = "a_title", text = "a_text" },
			{ at = function(w) return w.zoneB end, title = "a_title", text = "a_text" },
		})
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		AssertTrue(Tour.ForTests.run() ~= nil, "the tour starts on the step that works")
		Tour.Leave()
		Settle()
	end)
end)

Test("tour text: a step's text may be a function of the window that returns its key", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", {
			{ at = function(w) return w.zoneA end, title = "a_title", text = function() return "mode_ask" end },
		})
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		AssertEq(Tour.ForTests.ui().body:GetText(), Agio.Strings.T("tour_test", "mode_ask"), "the text is the key the function returns")
		Tour.Leave()
		Settle()
	end)
end)

Test("tour one per opening: a second new section waits for the grace time after the last click, and never after the player left", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.paged, "_", StepsFor())
		RegisterTour(KEYS.paged, "b", StepsFor())
		local w = MakeWindow(KEYS.paged)
		w:Show()
		Settle()
		RunPending() -- the opening's own start, armed by the show
		Tour.TryAuto(w)
		Tour.Finish(Tour.ForTests.run(), "section", false)
		w._agioTourOpen.autos = 1
		w._activeSection = "b"
		Tour.ForTests.setClick(0)
		clock = 0.5
		Tour.NotifySection(w)
		local delays = RunPending()
		AssertEq(#delays, 1, "one automatic start is armed for the new section")
		AssertEq(delays[1] >= 1.0, true, "it waits 1.5 s after the last click (0.5 s passed)")
		w._agioTourOpen.left = true
		w._activeSection = "_"
		Tour.NotifySection(w)
		AssertEq(#RunPending(), 0, "after the player left a tour in this opening, nothing starts")
	end)
end)

Test("tour dim click: a click on the dimmed area goes on; on the last step it only pulses the main button", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", {
			{ at = function(w) return w.zoneA end, title = "a_title", text = "a_text" },
			{ at = function(w) return w.zoneC end, title = "a_title", text = "a_text" },
		})
		local w = MakeWindow(KEYS.main)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		Tour.OnDimClick()
		Settle()
		AssertEq(Tour.ForTests.run().cur, 2, "the click went to the next step")
		Tour.OnDimClick()
		Settle()
		AssertTrue(Tour.ForTests.run() ~= nil, "on the last step the click does not finish the tour")
		AssertEq(Agio.db.tourSeen, nil, "the click on the last step marks nothing")
		Tour.Leave()
		Settle()
	end)
end)

Test("tour button: the \"?\" of the title bar shows only for a window with a tour for its section", function()
	WithStub(function()
		Strings()
		local w = MakeWindow(KEYS.bare)
		w:Show()
		Settle()
		AssertEq(w.helpButton:IsShown(), false, "no tour, no \"?\"")
		RegisterTour(KEYS.bare, "_", StepsFor())
		w:RelayoutShell()
		AssertEq(w.helpButton:IsShown(), true, "a tour shows the \"?\"")
	end)
end)

Test("tour button: the \"?\" blinks until the section's tour is finished, also after the player left it", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local w = MakeWindow(KEYS.main)
		w:Show()
		w:RelayoutShell()
		AssertEq(w.helpButton._pending, true, "a tour not seen yet blinks")
		Tour.TryAuto(w)
		AssertEq(w.helpButton._pending, false, "no blink while the tour runs")
		Tour.Leave()
		Settle()
		AssertEq(w.helpButton._pending, true, "a tour the player left still blinks")
		Tour.Start(w, "button")
		for _ = 1, 3 do
			Settle()
			Tour.Next()
		end
		Settle()
		AssertEq(Tour.ForTests.run(), nil, "Listo ends the tour")
		AssertEq(w.helpButton._pending, false, "a finished tour does not blink")
		AssertEq(w.helpButton:GetAlpha(), 1, "and the button is steady")
		w:Hide()
		w:Show()
		AssertEq(w.helpButton._pending, false, "nor on the next opening")
		-- Resetting the saved marks makes the blink come back on the next opening.
		Agio.db.tourSeen = nil
		w:Hide()
		w:Show()
		AssertEq(w.helpButton._pending, true, "resetting the mark brings the blink back")
	end)
end)

Test("tour button: blink with animations off stays steady, does not restart on relayout, and shared windows agree", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		RegisterTour(KEYS.bare, "_", StepsFor())
		Tour.ShareState(KEYS.bare, KEYS.main)
		local w = MakeWindow(KEYS.main)
		local shared = MakeWindow(KEYS.bare)
		w:Show()
		w:RelayoutShell()
		AssertEq(w.helpButton._pending, true, "starts pending")
		local plays = w.helpButton._agioMotion and w.helpButton._agioMotion.pulse and w.helpButton._agioMotion.pulse._plays or 0
		w:RelayoutShell()
		local playsAfter = w.helpButton._agioMotion and w.helpButton._agioMotion.pulse and w.helpButton._agioMotion.pulse._plays or 0
		AssertEq(playsAfter, plays, "relayout does not restart the blink")
		-- Animations off: pending accent, steady alpha = 1.
		Motion.SetSuppressed(true)
		w:Hide()
		w:Show()
		AssertEq(w.helpButton._pending, true, "still pending with animations off")
		AssertEq(w.helpButton:GetAlpha(), 1, "steady alpha with animations off")
		Motion.SetSuppressed(false)
		-- Finishing one window marks the shared state so the sibling stops blinking on its next opening.
		Tour.Start(w, "button")
		for _ = 1, 3 do
			Settle()
			Tour.Next()
		end
		Settle()
		AssertEq(w.helpButton._pending, false, "finished window stops blinking")
		shared:Show()
		AssertEq(shared.helpButton._pending, false, "shared window agrees after finishing")
	end)
end)

Test("tour onEnd: called once on every way a tour ends (done, leave, escape, close, combat, section)", function()
	WithStub(function(_, env)
		Strings()
		local reasons = {}
		Tour.Register({
			window = KEYS.main,
			section = "_",
			strings = KEYS.main,
			steps = StepsFor(),
			onEnd = function(_, reason)
				reasons[#reasons + 1] = reason
			end,
		})
		local w = MakeWindow(KEYS.main)
		w:Show()
		-- 1. done
		Tour.Start(w, "button")
		for _ = 1, 3 do
			Settle()
			Tour.Next()
		end
		Settle()
		AssertEq(reasons[#reasons], "done", "onEnd fires on done")
		-- 2. leave
		Tour.Start(w, "button")
		Tour.Leave()
		Settle()
		AssertEq(reasons[#reasons], "leave", "onEnd fires on leave")
		-- 3. escape
		Tour.Start(w, "button")
		Tour.OnKey("ESCAPE")
		Settle()
		AssertEq(reasons[#reasons], "escape", "onEnd fires on escape")
		-- 4. close
		Tour.Start(w, "button")
		w:Hide()
		Settle()
		AssertEq(reasons[#reasons], "close", "onEnd fires on close")
		w:Show()
		-- 5. combat
		Tour.Start(w, "button")
		env.setCombat(true)
		Tour.Finish(Tour.ForTests.run(), "combat", false)
		env.setCombat(false)
		Settle()
		AssertEq(reasons[#reasons], "combat", "onEnd fires on combat")
		-- 6. section
		Tour.Start(w, "button")
		Tour.Finish(Tour.ForTests.run(), "section", false)
		Settle()
		AssertEq(reasons[#reasons], "section", "onEnd fires on section")
		AssertEq(#reasons, 6, "onEnd ran exactly once per ending")
	end)
end)

Test("buy tour preview: selects first item, marks first offer on late arrival, never buys, clears on end, no query in browse", function()
	local buyTour = Tour.Get("ah", "buy")
	local browseTour = Tour.Get("ah", "buy_browse")
	AssertTrue(buyTour ~= nil and type(buyTour.onEnd) == "function", "buy tour registers onEnd cleanup")
	AssertTrue(browseTour ~= nil, "buy_browse tour is registered")
	local qtyStep = buyTour.steps[2]
	local midStep = buyTour.steps[3]
	local browsePriceStep = browseTour.steps[4]
	AssertTrue(type(qtyStep.reveal) == "function", "buy qty step has reveal")
	AssertTrue(type(midStep.reveal) == "function", "buy middle-click step has reveal")
	AssertTrue(type(browsePriceStep.reveal) == "function", "browse price step has reveal")

	-- Simulate a Buy view tour API: tracks calls without touching the client.
	local function MakeMockWindow(opts)
		local st = {
			selected = opts.selected,
			marked = opts.marked == true,
			tourMarked = false,
			offersReady = opts.offersReady == true,
			cb = nil,
			cleared = 0,
			selectCalls = 0,
			markCalls = 0,
			buys = 0,
			queries = 0,
			browse = opts.browse == true,
		}
		local api = {
			SelectFirstItem = function()
				st.selectCalls = st.selectCalls + 1
				if st.selected == nil and opts.hasRows ~= false then
					st.selected = "first"
					if not st.browse then
						st.queries = st.queries + 1
					end
					return true
				end
				return st.selected ~= nil
			end,
			MarkFirstOffer = function()
				st.markCalls = st.markCalls + 1
				if not st.selected or not st.offersReady then
					return false
				end
				if st.marked then
					return true
				end
				st.marked = true
				st.tourMarked = true
				return true
			end,
			ClearTourMark = function()
				st.cleared = st.cleared + 1
				if st.tourMarked then
					st.marked = false
					st.tourMarked = false
				end
			end,
			OnOffersReady = function(cb)
				st.cb = cb
			end,
		}
		local w = {
			_viewOf = function(k)
				if k == "buy" then
					return { tour = api }
				end
				return nil
			end,
		}
		return w, st
	end

	-- 1. Empty list: no error, nothing marked, nothing bought.
	local w1, s1 = MakeMockWindow({ hasRows = false })
	qtyStep.reveal(w1)
	midStep.reveal(w1)
	AssertEq(s1.selected, nil, "empty list keeps nil selection")
	AssertEq(s1.marked, false, "empty list marks nothing")
	AssertEq(s1.buys, 0, "never buys")
	buyTour.onEnd(w1, "done")

	-- 2. Player's own selection and mark are preserved.
	local w2, s2 = MakeMockWindow({ selected = "player_item", marked = true, offersReady = true })
	qtyStep.reveal(w2)
	midStep.reveal(w2)
	AssertEq(s2.selected, "player_item", "player selection kept")
	AssertEq(s2.queries, 0, "no extra query when player already selected")
	AssertEq(s2.tourMarked, false, "player mark is not replaced")
	buyTour.onEnd(w2, "leave")
	AssertEq(s2.marked, true, "player mark stays after tour ends")

	-- 3. Offers arrive late: callback marks once they arrive; never arriving causes no error; ending clears mark.
	local w3, s3 = MakeMockWindow({ offersReady = false })
	qtyStep.reveal(w3)
	AssertEq(s3.selected, "first", "first item selected")
	AssertEq(s3.queries, 1, "at most one query")
	midStep.reveal(w3)
	AssertEq(s3.marked, false, "not marked while offers are pending")
	AssertTrue(type(s3.cb) == "function", "registers OnOffersReady callback instead of polling")
	s3.offersReady = true
	s3.cb(3)
	AssertEq(s3.marked, true, "late offers get marked")
	AssertEq(s3.tourMarked, true, "recorded as tour mark")
	AssertEq(s3.buys, 0, "never buys on middle-click step")
	buyTour.onEnd(w3, "escape")
	AssertEq(s3.marked, false, "tour mark cleared on end")
	AssertEq(s3.cb, nil, "pending callback cleared on end")

	-- 4. Browse mode: selects first item with zero auction queries.
	local w4, s4 = MakeMockWindow({ browse = true })
	browsePriceStep.reveal(w4)
	AssertEq(s4.selected, "first", "browse selects first item")
	AssertEq(s4.queries, 0, "no query in browse mode")
end)

Test("tour docked windows: a window opened by another one waits for a click inside it", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		local leader = MakeWindow(KEYS.leader)
		local follower = MakeWindow(KEYS.main)
		Theme.Window.KeepTogether(leader, follower)
		AssertEq(Theme.Window.IsFollower(follower), true, "the follower is marked")
		AssertEq(Theme.Window.IsFollower(leader), false, "the leader is not")
		follower:Show()
		AssertEq(#RunPending(), 0, "a docked window does not start by itself")
		AssertEq(Tour.ForTests.run(), nil, "no tour runs")
	end)
end)

Test("tour docked windows: one that opens or closes beside its leader does not cancel the leader's automatic start", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.leader, "_", StepsFor())
		RegisterTour(KEYS.main, "_", StepsFor())
		local leader = MakeWindow(KEYS.leader)
		local follower = MakeWindow(KEYS.main)
		Theme.Window.KeepTogether(leader, follower)
		leader:Show()
		follower:Show()
		follower:Hide()
		follower:Show()
		RunPending()
		local r = Tour.ForTests.run()
		AssertTrue(r ~= nil, "the leader's tour started")
		AssertEq(r.window, leader, "the tour is the leader's")
	end)
end)

Test("tour state sharing: two windows that share their state count as one tour (Farm's two windows)", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", StepsFor())
		RegisterTour(KEYS.compact, "_", StepsFor())
		Tour.ShareState(KEYS.compact, KEYS.main)
		local w = MakeWindow(KEYS.compact)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		Tour.Next()
		Settle()
		Tour.Next()
		Settle()
		Tour.Next()
		Settle()
		AssertEq(Agio.db.tourSeen[KEYS.main]["_"], true, "Listo marks the shared state")
		AssertEq(Agio.db.tourSeen[KEYS.compact], nil, "the window's own key is not written")
	end)
end)

Test("tour card layout and levels: child frames sit above card, body wraps to card inner width, and titlebar zone outline is not clamped", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "_", {
			{ at = function(w) return w.titleZone end, title = "a_title", text = "a_text", mouse = "left" },
			{ at = function(w) return w.zoneB end, title = "a_title", text = "a_text" },
		})
		local w = MakeWindow(KEYS.main)
		w.titlebar = Zone(100, 700, 600, 32, w)
		w.titleZone = Zone(500, 696, 80, 24, w)
		w:Show()
		Settle()
		Tour.TryAuto(w)
		Settle()
		local u = Tour.ForTests.ui()
		local cardLv = u.card:GetFrameLevel()
		AssertTrue(u.leave:GetFrameLevel() > cardLv, "leave button sits above card")
		AssertTrue(u.back:GetFrameLevel() > cardLv, "back button sits above card")
		AssertTrue(u.next:GetFrameLevel() > cardLv, "next button sits above card")
		AssertTrue(u.mouse:GetFrameLevel() > cardLv, "mouse hint sits above card")
		AssertTrue(u.segments[1].track:GetFrameLevel() > cardLv, "progress track sits above card")
		AssertTrue(u.segments[1].fill:GetFrameLevel() > u.segments[1].track:GetFrameLevel(), "progress fill sits above track")
		AssertEq(u.body:GetWidth(), u.card:GetWidth() - 32, "body width is set to inner width for wrapping")
		-- Titlebar zone outline must not be clamped down to titlebar bottom (-32)
		local outTopPt = u.outline._points[1]
		AssertTrue(outTopPt and outTopPt[5] > -32, "outline top is above titlebar bottom: " .. tostring(outTopPt and outTopPt[5]))
		Tour.Leave()
		Settle()
	end)
end)

Test("tour placement: avoids outlined zone box and picks a free side outside window content when available", function()
	WithStub(function()
		local win = { L = 300, B = 200, R = 800, T = 600 }
		local zone = { L = 320, B = 220, R = 480, T = 560 }
		local x, top, side = Tour.ForTests.place(zone, 240, 140, win)
		-- Placing to the left is outside win (free side) whereas right covers window content
		AssertEq(side, "left", "free side outside window wins over overlapping window content")
		AssertTrue(x >= 0 and x + 240 <= 1000 and top <= 800 and top - 140 >= 0, "card stays on screen")
		AssertTrue(x + 240 <= zone.L - 8, "card never overlaps outlined zone")
	end)
end)

Test("tour exhaustive: HasTour returns true for every registered window and section", function()
	local count = 0
	for windowKey, bySection in pairs(Tour.ForTests.tours()) do
		for sectionId in pairs(bySection) do
			count = count + 1
			local w = { _agioWindowKey = windowKey, _activeSection = sectionId }
			if windowKey == "ah" and sectionId == "buy_browse" then
				w.tourSection = function() return "buy_browse" end
			end
			local hasButton = windowKey ~= "quicklist" -- the Auction House's own "?" covers the lists beside it
			AssertEq(Tour.HasTour(w), hasButton, "the \"?\" of " .. windowKey .. "/" .. sectionId)
		end
	end
	AssertTrue(count >= 20, "all module tours are registered (" .. count .. ")")
	for _, entry in ipairs(Theme.Windows.Frames()) do
		local f = entry.frame
		if f._agioWindowKey and Tour.Get(f._agioWindowKey, f._activeSection or "_") then
			AssertEq(Tour.HasTour(f), f._agioWindowKey ~= "quicklist", "real built window has tour: " .. tostring(f._agioWindowKey))
		end
	end
end)

Test("tour help button pulse: client-faithful hide/show, section change, leave, done, shared windows, animations off", function()
	WithStub(function()
		Strings()
		RegisterTour(KEYS.main, "a", StepsFor())
		RegisterTour(KEYS.main, "b", StepsFor())
		RegisterTour(KEYS.compact, "a", StepsFor())
		Tour.ShareState(KEYS.compact, KEYS.main)

		local savedAnim = Agio.Motion.AnimationsEnabled
		local savedCreateGroup = Methods.CreateAnimationGroup
		local animEnabled = true
		Agio.Motion.AnimationsEnabled = function() return animEnabled end
		Agio.Motion.SetSuppressed(false)
		Agio.db.uiAnimationsEnabled = true

		local function MakeClientHelpWindow(key, sections)
			local groups = {}
			Methods.CreateAnimationGroup = function()
				local playing = false
				local g = {
					SetLooping = function() end,
					CreateAnimation = function()
						return {
							SetOrder = function() end,
							SetFromAlpha = function() end,
							SetToAlpha = function() end,
							SetDuration = function() end,
							SetSmoothing = function() end,
						}
					end,
					Play = function() playing = true end,
					Stop = function() playing = false end,
					IsPlaying = function() return playing end,
				}
				groups[#groups + 1] = g
				return g
			end
			local w = MakeWindow(key, sections)
			local btn = w.helpButton
			-- Client-faithful: hiding the window stops all animation groups without changing SetAlpha or _pending.
			local origHide = w.Hide
			w.Hide = function(self, ...)
				for i = 1, #groups do
					groups[i]:Stop()
				end
				return origHide(self, ...)
			end
			local origShow = w.Show
			w.Show = function(self, ...)
				local r = origShow(self, ...)
				if btn.IsShown and btn:IsShown() and btn._pending and btn.SyncPulse then
					btn:SyncPulse()
				end
				return r
			end
			if not btn.SyncPulse then
				function btn:SyncPulse()
					if not self._pending or not Agio.Motion.AnimationsEnabled() then
						Agio.Motion.Stop(self)
						self:SetAlpha(1)
						return
					end
					if self.IsShown and not self:IsShown() then
						return
					end
					Agio.Motion.Pulse(self, 0.25, 1.0, 1.0)
				end
				function btn:SetPending(p)
					self._pending = p == true
					self:SyncPulse()
				end
			end
			return w, btn, groups
		end

		local function AnyPlaying(groups)
			for i = 1, #groups do
				if groups[i]:IsPlaying() then
					return true
				end
			end
			return false
		end

		local ok, err = pcall(function()
			local w, btn, groups = MakeClientHelpWindow(KEYS.main, { { id = "a", label = "A" }, { id = "b", label = "B" } })
			local sib, sibBtn, sibGroups = MakeClientHelpWindow(KEYS.compact, { { id = "a", label = "A" } })

			-- 1. Born shown -> SetPending(true) -> Hide() -> Show(): group restarts and IS playing.
			w:UpdateHelpButton()
			w:Hide()
			AssertEq(AnyPlaying(groups), false, "hiding the parent stops all animation groups")
			w:Show()
			AssertEq(btn._pending, true, "help button remains pending after Show")
			AssertEq(AnyPlaying(groups), true, "help button pulse restarts after Hide -> Show")

			-- 2. Section change to another unseen section while _pending was already true: still playing.
			w._activeSection = "b"
			Tour.NotifySection(w)
			AssertEq(btn._pending, true, "unseen section stays pending")
			AssertEq(AnyPlaying(groups), true, "pulse keeps playing on section change")
			w._activeSection = "a"
			Tour.NotifySection(w)

			-- 3. Leaving halfway silences auto-start but keeps '?' blinking.
			sib:Show()
			AssertEq(AnyPlaying(sibGroups), true, "shared sibling window blinks while unseen")
			AssertTrue(Tour.Start(w, "button"), "tour starts from button")
			Tour.Leave()
			Settle()
			AssertEq(btn._pending, true, "leaving halfway keeps '?' pending")
			AssertEq(AnyPlaying(groups), true, "leaving halfway restarts '?' pulse")

			-- 4. Finishing section 'a' stops '?' permanently on both main and shared sibling window.
			AssertTrue(Tour.Start(w, "button"), "tour restarts from button")
			Tour.Next()
			Settle()
			Tour.Next()
			Settle()
			Tour.Next()
			Settle()
			AssertEq(btn._pending, false, "finishing stops '?' pending on main window")
			AssertEq(AnyPlaying(groups), false, "finishing stops animation on main window")
			AssertEq(btn:GetAlpha(), 1, "finishing leaves main '?' at alpha 1")
			AssertEq(sibBtn._pending, false, "finishing stops '?' pending on shared sibling window")
			AssertEq(AnyPlaying(sibGroups), false, "finishing stops animation on shared sibling window")

			-- 5. Unseen section 'b' still blinks with animations on, stays solid alpha 1 with animations off.
			w._activeSection = "b"
			Tour.NotifySection(w)
			AssertEq(btn._pending, true, "section b is still pending")
			AssertEq(AnyPlaying(groups), true, "section b blinks with animations on")
			animEnabled = false
			Agio.db.uiAnimationsEnabled = false
			w:UpdateHelpButton()
			AssertEq(btn._pending, true, "section b stays pending (accent color) with animations off")
			AssertEq(AnyPlaying(groups), false, "no animation plays with animations off")
			AssertEq(btn:GetAlpha(), 1, "alpha stays 1 with animations off")
		end)
		Agio.Motion.AnimationsEnabled = savedAnim
		Methods.CreateAnimationGroup = savedCreateGroup
		if not ok then
			error(err, 0)
		end
	end)
end)

end
