-- Tests of the motion of Agio (issue #237, DECISIONS "Animations"): the one gate and the session suppression (Agio.Motion),
-- the progress driver, the windows (open fade, close fade, reopen, hide during the fade, combat, the farm alpha), the section
-- fade, the chart reveal, the Configuration section and the QA tester's suppression. The frames are a small stub with the
-- client's show and hide scripts (OnShow and OnHide fire on a change of state) and an alpha; the progress runs are ticked by
-- Agio.Motion.TickForTests, as the driver's OnUpdate does.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Motion = Agio.Motion
local Theme = Agio.Theme

local function Fire(obj, script, ...)
	local list = obj._scripts[script]
	if list then
		for i = 1, #list do
			list[i](obj, ...)
		end
	end
end

local function NoOp() end

-- Methods of the stub frames (an unknown capitalised method is a no-op, as in the other offline tests).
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
		_w = 100,
		_h = 100,
		_text = "",
		_points = {},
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
-- Matches the client: SetFrameStrata resets the strata of all child frames recursively.
function Methods.SetFrameStrata(self, strata)
	self._strata = strata
	for _, child in ipairs(self._children or {}) do
		if child._kind ~= "Texture" and child._kind ~= "FontString" and child._kind ~= "Line" then
			Methods.SetFrameStrata(child, strata)
		end
	end
end
function Methods.GetFrameStrata(self) return self._strata end
function Methods.SetFrameLevel(self, level) self._level = level end
function Methods.SetToplevel(self, v) self._toplevel = v == true end
function Methods.IsToplevel(self) return self._toplevel == true end
function Methods.SetAttribute(self, k, v)
	self._attrs = self._attrs or {}
	self._attrs[k] = v
end
function Methods.GetAttribute(self, k)
	return self._attrs and self._attrs[k] or nil
end
function Methods.GetChildren(self)
	local out = {}
	for _, child in ipairs(self._children or {}) do
		if child._kind ~= "Texture" and child._kind ~= "FontString" and child._kind ~= "Line" then
			out[#out + 1] = child
		end
	end
	return unpack(out)
end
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
-- As the client: the frame and every frame above it are shown.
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
function Methods.GetScript(self, ev)
	local list = self._scripts[ev]
	return list and list[1] or nil
end
function Methods.SetSize(self, w, h) self._w, self._h = w, h end
function Methods.SetWidth(self, w) self._w = w end
function Methods.SetHeight(self, h) self._h = h end
function Methods.GetWidth(self) return self._w end
function Methods.GetHeight(self) return self._h end
function Methods.SetPoint(self, ...) self._points[#self._points + 1] = { ... } end
function Methods.ClearAllPoints(self) self._points = {} end
function Methods.GetLeft() return 0 end
local topLevel = 1
-- The tests set levels of their own (ties, children): a raise after this one is above them.
local function RaiseFloor(level)
	if topLevel < level then
		topLevel = level
	end
end
function Methods.GetFrameLevel(self) return self._level or 1 end
-- Every raise of the stub counts (the client's and the windows' own), so a test can count the raises of a press.
local raiseCalls = 0
function Methods.Raise(self)
	raiseCalls = raiseCalls + 1
	topLevel = topLevel + 10
	self._level = topLevel
end
function Methods.GetTop() return 0 end
function Methods.GetParent(self) return self._parent end
function Methods.GetEffectiveScale() return 1 end
function Methods.IsMouseOver(self) return self._mouse == true end
function Methods.SetText(self, v) self._text = tostring(v or "") end
function Methods.GetText(self) return self._text end
function Methods.GetStringWidth(self) return 6 * #tostring(self._text or "") end
function Methods.CreateTexture(self) return NewFrame("Texture", nil, self) end
function Methods.CreateFontString(self) return NewFrame("FontString", nil, self) end
function Methods.CreateLine(self) return NewFrame("Line", nil, self) end
function Methods.CreateAnimationGroup()
	local group = { _anims = {}, _playing = false }
	group.CreateAnimation = function(g, kind)
		local anim = { _kind = kind }
		for _, m in ipairs({ "SetFromAlpha", "SetToAlpha", "SetDuration", "SetSmoothing", "SetOrder", "SetOffset", "SetLooping" }) do
			anim[m] = NoOp
		end
		g._anims[#g._anims + 1] = anim
		return anim
	end
	group.SetScript = function(g, ev, fn)
		if ev == "OnFinished" then
			g._onFinished = fn
		end
	end
	group.Play = function(g) g._playing = true end
	group.Stop = function(g) g._playing = false end
	return group
end

-- The stub client's mouse focus (GetMouseFoci, topmost first) and the C_Timer callbacks, run by FlushTimers.
local stubFoci, timerQueue = {}, {}
local function FlushTimers()
	local queued = timerQueue
	timerQueue = {}
	for _, fn in ipairs(queued) do
		fn()
	end
end

-- Runs fn with the stub client: CreateFrame, UIParent, the combat lockdown and the special frames. Every progress run is
-- ended at the end, so no run leaks into the next test.
local function WithStub(fn)
	local saved = {
		createFrame = _G.CreateFrame,
		uiparent = _G.UIParent,
		special = _G.UISpecialFrames,
		combat = _G.InCombatLockdown,
		tooltip = _G.GameTooltip,
		foci = _G.GetMouseFoci,
		focus = _G.GetMouseFocus,
		timer = _G.C_Timer,
	}
	stubFoci, timerQueue = {}, {}
	_G.GetMouseFoci = function() return stubFoci end
	_G.GetMouseFocus = nil
	_G.C_Timer = { After = function(_, fn) timerQueue[#timerQueue + 1] = fn end }
	local uiparent = NewFrame("Frame", "UIParent")
	_G.UIParent = uiparent
	_G.UISpecialFrames = {}
	_G.CreateFrame = function(kind, name, parent)
		return NewFrame(kind, name, parent)
	end
	_G.InCombatLockdown = function() return false end
	_G.GameTooltip = NewFrame("Frame", "GameTooltip", uiparent)
	local ok, err = pcall(fn, uiparent)
	Motion.TickForTests(100)
	Motion.SetSuppressed(false)
	_G.CreateFrame = saved.createFrame
	_G.UIParent = saved.uiparent
	_G.UISpecialFrames = saved.special
	_G.InCombatLockdown = saved.combat
	_G.GameTooltip = saved.tooltip
	_G.GetMouseFoci = saved.foci
	_G.GetMouseFocus = saved.focus
	_G.C_Timer = saved.timer
	if not ok then
		error(err, 0)
	end
end

-- The window the tests show: a Theme window with a close button that counts its onClose calls.
local function MakeWindow(name, sections)
	local closes = 0
	local f = Theme.Window.Create({
		key = "config",
		name = name,
		title = "Prueba",
		sections = sections,
		onClose = function() closes = closes + 1 end,
	})
	-- A window is built shown by the stub; the client builds it hidden, so the tests start from a hidden window.
	f:Hide()
	return f, function() return closes end
end

local function Lines(root, out)
	out = out or {}
	for _, child in ipairs(root._children or {}) do
		if child._kind == "Line" then
			out[#out + 1] = child
		end
		Lines(child, out)
	end
	return out
end

local function ShownCount(list)
	local n = 0
	for i = 1, #list do
		if list[i]:IsShown() then
			n = n + 1
		end
	end
	return n
end

local function NearAlpha(actual, expected, msg)
	AssertTrue(math.abs((actual or -1) - expected) < 0.0001, msg .. " (expected " .. tostring(expected) .. ", got " .. tostring(actual) .. ")")
end

-- =========================================================================
-- Gate and suppression
-- =========================================================================
Test("Motion gate: the session suppression turns every animation off and is never saved", function()
	Agio.Config.Init()
	WithStub(function()
		Agio.Config.Set("uiAnimationsEnabled", true)
		AssertEq(Motion.AnimationsEnabled(), true, "the preference on gives animations on")
		Motion.SetSuppressed(true)
		AssertEq(Motion.IsSuppressed(), true, "the suppression is on")
		AssertEq(Motion.AnimationsEnabled(), false, "suppressed: no animation")
		AssertEq(Agio.Config.Get("uiAnimationsEnabled"), true, "the suppression never writes the preference")
		Motion.SetSuppressed(false)
		AssertEq(Motion.AnimationsEnabled(), true, "released: the preference decides again")
		Agio.Config.Set("uiAnimationsEnabled", false)
		Motion.SetSuppressed(true)
		Motion.SetSuppressed(false)
		AssertEq(Motion.AnimationsEnabled(), false, "a preference off stays off after the suppression")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("Motion suppression finishes running fades in their final state", function()
	WithStub(function()
		Agio.Config.Set("uiAnimationsEnabled", true)
		local fading = NewFrame("Frame", nil)
		fading:SetAlpha(0.4)
		Motion.FadeIn(fading, 0.5)
		AssertEq(fading:GetAlpha(), 0, "the fade in starts transparent")
		Motion.SetSuppressed(true)
		AssertEq(fading:GetAlpha(), 1, "suppression ends the fade in at alpha 1")
		Motion.SetSuppressed(false)

		local closing = NewFrame("Frame", nil)
		closing:SetAlpha(1)
		Motion.FadeOut(closing, 0.5, true)
		AssertEq(closing:IsShown(), true, "the fade out is still running")
		Motion.SetSuppressed(true)
		AssertEq(closing:IsShown(), false, "suppression hides a frame that was closing")
		AssertEq(closing:GetAlpha(), 0, "and leaves it at alpha 0")
		Motion.SetSuppressed(false)
	end)
end)

-- =========================================================================
-- Progress driver
-- =========================================================================
Test("Motion.Progress: eased 0 to 1, one last fn(1), a new run replaces the old one, a hide ends the run", function()
	WithStub(function()
		Agio.Config.Set("uiAnimationsEnabled", true)
		local owner = NewFrame("Frame", nil)
		local values = {}
		Motion.Progress(owner, 1.0, function(p) values[#values + 1] = p end)
		AssertEq(values[1], 0, "the run starts at 0")
		Motion.TickForTests(0.5)
		AssertTrue(values[#values] > 0.5 and values[#values] < 1, "half way is eased out above one half")
		Motion.TickForTests(1.0)
		AssertEq(values[#values], 1, "the run ends at 1")
		local count = #values
		Motion.TickForTests(1.0)
		AssertEq(#values, count, "an ended run is not called again")

		local first, second = 0, 0
		Motion.Progress(owner, 1.0, function() first = first + 1 end)
		Motion.Progress(owner, 1.0, function() second = second + 1 end)
		Motion.TickForTests(0.1)
		AssertEq(first, 1, "the replaced run gets only its start")
		AssertTrue(second >= 2, "the new run drives the owner")
		Motion.CancelProgress(owner)
		AssertEq(Motion.IsProgressing(owner), false, "a cancelled run is gone")

		local ended = {}
		local hidden = NewFrame("Frame", nil)
		Motion.Progress(hidden, 5, function(p) ended[#ended + 1] = p end)
		hidden:Hide()
		AssertEq(ended[#ended], 1, "hiding the owner ends the run with 1")
		local n = #ended
		hidden:Show()
		hidden:Hide()
		AssertEq(#ended, n, "the ended run does not come back")
	end)
end)

Test("Motion.Progress: animations off or suppressed runs fn(1) at once", function()
	WithStub(function()
		local owner = NewFrame("Frame", nil)
		local seen = {}
		Agio.Config.Set("uiAnimationsEnabled", false)
		Motion.Progress(owner, 1.0, function(p) seen[#seen + 1] = p end)
		AssertEq(#seen, 1, "animations off: one call")
		AssertEq(seen[1], 1, "animations off: the final state")
		Agio.Config.Set("uiAnimationsEnabled", true)
		Motion.SetSuppressed(true)
		Motion.Progress(owner, 1.0, function(p) seen[#seen + 1] = p end)
		AssertEq(seen[#seen], 1, "suppressed: the final state at once")
		Motion.SetSuppressed(false)
	end)
end)

-- =========================================================================
-- Windows
-- =========================================================================
Test("Window open: the window fades in from 0 to its rest alpha, and a farm alpha is kept", function()
	WithStub(function()
		local f = MakeWindow("AgioMotionOpen")
		f:SetAlpha(0.6)
		f:Show()
		NearAlpha(f:GetAlpha(), 0, "the opening starts transparent")
		Motion.TickForTests(0.1)
		AssertTrue(f:GetAlpha() > 0 and f:GetAlpha() < 0.6, "the fade is in progress")
		Motion.TickForTests(0.2)
		NearAlpha(f:GetAlpha(), 0.6, "the fade ends at the frame's own alpha, not at 1")
	end)
end)

Test("Window open: a slow first frame does not eat the fade", function()
	WithStub(function()
		local f = MakeWindow("AgioMotionSlow")
		f:Show()
		Motion.FrameForTests(0.5)
		AssertTrue(f:GetAlpha() > 0 and f:GetAlpha() < 0.6, "after a half-second frame the fade has only begun")
		for _ = 1, 10 do Motion.FrameForTests(0.016) end
		AssertTrue(f:GetAlpha() < 1, "and normal frames go on with it")
		for _ = 1, 10 do Motion.FrameForTests(0.016) end
		NearAlpha(f:GetAlpha(), 1, "to its end")
	end)
end)

Test("Window open: Theme.Window.Create leaves a new window hidden and its first Show fades it in, once", function()
	WithStub(function()
		local f = Theme.Window.Create({ key = "config", name = "AgioMotionBorn", title = "Prueba" })
		AssertEq(f:IsShown(), false, "a new window leaves Theme.Window.Create hidden")
		f:Show()
		NearAlpha(f:GetAlpha(), 0, "the first opening starts transparent")
		Motion.TickForTests(0.3)
		NearAlpha(f:GetAlpha(), 1, "and ends at its alpha")
		f:Show()
		NearAlpha(f:GetAlpha(), 1, "a Show of a window already open does not fade it again")
	end)
end)

Test("Window order: a window that opens is on top, also when it was already shown", function()
	WithStub(function()
		local first, second = MakeWindow("AgioOrderA"), MakeWindow("AgioOrderB")
		first:Show()
		second:Show()
		AssertTrue(second:GetFrameLevel() > first:GetFrameLevel(), "the last window opened is on top")
		first:Show()
		AssertTrue(first:GetFrameLevel() > second:GetFrameLevel(), "opening a shown window again brings it to the top")
	end)
end)

Test("Window order: two windows kept together rise together, and the window clicked stays on top otherwise", function()
	WithStub(function()
		local house, list, other = MakeWindow("AgioOrderHouse"), MakeWindow("AgioOrderList"), MakeWindow("AgioOrderOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		Theme.Window.Regroup()
		AssertTrue(other:GetFrameLevel() > house:GetFrameLevel() and other:GetFrameLevel() > list:GetFrameLevel(), "a window over both stays on top")
		house:Raise() -- the client raises the clicked window by itself
		Theme.Window.Regroup()
		AssertTrue(list:GetFrameLevel() > other:GetFrameLevel(), "the list rises with the Auction House")
		other:Raise()
		list:Raise()
		Theme.Window.Regroup()
		AssertTrue(house:GetFrameLevel() > other:GetFrameLevel(), "the Auction House rises with the list")
		other:Raise()
		house:Raise()
		list:Hide()
		local level = list:GetFrameLevel()
		Theme.Window.Regroup()
		AssertEq(list:GetFrameLevel(), level, "a hidden list is left alone")
	end)
end)

Test("Window order: a drag that starts or ends with a docked window raises its pair, with no window left between them", function()
	WithStub(function()
		local house, list, other = MakeWindow("AgioDragHouse"), MakeWindow("AgioDragList"), MakeWindow("AgioDragOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		local function Fire(frame, event)
			for _, fn in ipairs(frame._scripts[event] or {}) do
				fn(frame)
			end
		end
		-- The list is under the window between the two (the state a drag of the house left behind).
		list:Raise()
		other:Raise()
		house:Raise()
		Fire(house, "OnDragStart")
		AssertTrue(list:GetFrameLevel() > other:GetFrameLevel(), "a drag start of the house brings the list over the window between them")
		AssertTrue(house:GetFrameLevel() > other:GetFrameLevel(), "and the house stays over it")

		list:Raise()
		other:Raise()
		house:Raise()
		Fire(list, "OnDragStop")
		AssertTrue(list:GetFrameLevel() > other:GetFrameLevel(), "a drop of the list checks the pair again")

		other:Raise()
		Fire(other, "OnDragStop")
		AssertTrue(other:GetFrameLevel() > house:GetFrameLevel() and other:GetFrameLevel() > list:GetFrameLevel(),
			"a window dropped over both stays over both")
	end)
end)

-- What a frame draws over: the highest level of the frame and of its children (the stub's children keep their own levels, as
-- the client's do; a raise of a frame does not move them).
local function DrawLevel(frame)
	local best = frame._level or 1
	for _, child in ipairs(frame._children or {}) do
		best = math.max(best, DrawLevel(child))
	end
	return best
end

-- A press on the frames under the cursor (topmost first): the mouse watcher reads them at the event, and the check runs one
-- frame later. The client has raised a pressed window already (Methods.Raise, its own raise).
local function Press(foci)
	stubFoci = foci
	Theme.Window.OnMouseDown()
	stubFoci = {}
	FlushTimers()
end

local function ClickOn(frame)
	Methods.Raise(frame)
	Press({ frame })
end

-- The raises of the stub so far (the client's and the windows' own): reset before a press to count what the press did.
local function Raises()
	return raiseCalls
end
local function ResetRaises()
	raiseCalls = 0
end

Test("Window order (#149): a list at the level of the window between it and the house rises with the house", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149TieHouse"), MakeWindow("Agio149TieList"), MakeWindow("Agio149TieOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		-- The list and the window between them have the same level (windows that never rose share one); the house is above.
		list._level, other._level, house._level = 50, 50, 60
		ClickOn(house)
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the list is over the window it shared a level with")
		AssertTrue(DrawLevel(house) > DrawLevel(other), "and the house is over it")
	end)
end)

Test("Window order (#149): the house at the level of the window between it and the list rises with the list", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149TieHouseB"), MakeWindow("Agio149TieListB"), MakeWindow("Agio149TieOtherB")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		-- The opposite direction: the house shares the level of the window between, and the list is under them.
		list._level, other._level, house._level = 40, 50, 50
		ClickOn(list)
		AssertTrue(DrawLevel(house) > DrawLevel(other), "the house is over the window it shared a level with")
		AssertTrue(DrawLevel(list) > DrawLevel(other), "and the list is over it")
	end)
end)

Test("Window order (#149): a child drawn above the list's level does not keep the window between over the pair", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149ChildHouse"), MakeWindow("Agio149ChildList"), MakeWindow("Agio149ChildOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		list._level, house._level, other._level = 20, 30, 10
		-- The window between has a child at a higher level than the list: what it draws is over the list's own level.
		local child = _G.CreateFrame("Frame", nil, other)
		child._level = 500
		ClickOn(house)
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the list draws over the child of the window between")
		AssertTrue(DrawLevel(house) > DrawLevel(other), "and the house too")
	end)
end)

Test("Window order (#149): a window raised from code (a toggle, the dashboard) with no mouse event checks the pair", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149CodeHouse"), MakeWindow("Agio149CodeList"), MakeWindow("Agio149CodeOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		list:Raise()
		AssertTrue(DrawLevel(list) > DrawLevel(other) and DrawLevel(house) > DrawLevel(other),
			"a list raised by code brings the pair over the window between")
		other:Raise()
		AssertTrue(DrawLevel(other) > DrawLevel(house) and DrawLevel(other) > DrawLevel(list),
			"a window raised by code over the pair is not pulled back under it")
	end)
end)

Test("Window order (#149): the pair is checked whichever of the two shows first", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149ShowHouse"), MakeWindow("Agio149ShowList"), MakeWindow("Agio149ShowOther")
		Theme.Window.KeepTogether(house, list)
		other:Show()
		-- The list opens first: its house is still hidden, so the pair is not checked yet.
		list:Show()
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the list opened on top")
		house:Show()
		AssertTrue(DrawLevel(house) > DrawLevel(other) and DrawLevel(list) > DrawLevel(other),
			"the house opened after its list brings both over the window between")
		other:Hide()
		other:Show()
		list:Hide()
		list:Show()
		AssertTrue(DrawLevel(list) > DrawLevel(house), "the list opened last is over its house")
		AssertTrue(DrawLevel(list) > DrawLevel(other) and DrawLevel(house) > DrawLevel(other),
			"and both stay over the window reopened before them")
	end)
end)

Test("Window order (#149): a third window clicked stays over the pair, and repeated checks change nothing", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149ThirdHouse"), MakeWindow("Agio149ThirdList"), MakeWindow("Agio149ThirdOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		ClickOn(house)
		ClickOn(other)
		local levels = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		AssertTrue(levels[3] > levels[1] and levels[3] > levels[2], "the window clicked last is over both")
		for _ = 1, 3 do
			Press({ other })
			Theme.Window.Regroup()
		end
		AssertEq(DrawLevel(house), levels[1], "the house is not raised again")
		AssertEq(DrawLevel(list), levels[2], "nor the list")
		AssertEq(DrawLevel(other), levels[3], "and the window over both is left on top")
	end)
end)

Test("Window order (#149): a press on a frame of another addon over the house raises nothing", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149ForeignHouse"), MakeWindow("Agio149ForeignList"), MakeWindow("Agio149ForeignOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		local foreign = _G.CreateFrame("Frame", nil, _G.UIParent)
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		ResetRaises()
		Press({ foreign, house })
		AssertEq(Raises(), 0, "a frame that is not a window of Agio gets the press: nothing is raised")
		AssertEq(DrawLevel(house), before[1], "the house is not raised over the window between")
		AssertEq(DrawLevel(list), before[2], "nor the list")
	end)
end)

Test("Window order (#149): a menu of Accounting over the house, a choice in it, does not bring the house over Accounting", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149MenuHouse"), MakeWindow("Agio149MenuList"), MakeWindow("Agio149MenuOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		-- A dropdown of Accounting that reaches over the house: a frame of Accounting, not a window of its own.
		local menu = _G.CreateFrame("Frame", nil, other)
		menu._level = 900
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		Press({ menu, house })
		AssertEq(DrawLevel(house), before[1], "the house stays where it was")
		AssertEq(DrawLevel(list), before[2], "and so does the list")
		AssertTrue(DrawLevel(other) > DrawLevel(house), "Accounting, the window the menu belongs to, stays over the house")
	end)
end)

Test("Window order (#149): an item dropped on the house from a bag changes no order", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149DropHouse"), MakeWindow("Agio149DropList"), MakeWindow("Agio149DropOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		local bagItem = _G.CreateFrame("Button", nil, _G.UIParent)
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		-- The press on the bag starts the drag: nothing of ours. The drop over the house is a release, which no check reads.
		ResetRaises()
		Press({ bagItem })
		AssertEq(Raises(), 0, "a press on a bag's item raises nothing")
		AssertEq(DrawLevel(other), before[3], "Accounting stays on top")
		AssertEq(DrawLevel(house), before[1], "the house is not raised by the drop")
		AssertEq(DrawLevel(list), before[2], "nor the list")
	end)
end)

Test("Window order (#149): a press outside every window changes no order and makes no check", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149OutHouse"), MakeWindow("Agio149OutList"), MakeWindow("Agio149OutOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		ResetRaises()
		Press({})
		AssertEq(Raises(), 0, "no frame under the cursor: no raise")
		AssertEq(DrawLevel(other), before[3], "the window on top stays on top")
	end)
end)

Test("Window order (#149): a press on the pair with the pair already in front raises nothing more than the client's raise", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149FrontHouse"), MakeWindow("Agio149FrontList"), MakeWindow("Agio149FrontOther")
		house:Show()
		other:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		house:Show()
		-- The pair is over the window between: the house pressed again is the client's raise only.
		local front = { house, list }
		AssertTrue(DrawLevel(house) > DrawLevel(other) and DrawLevel(list) > DrawLevel(other), "the pair starts over the window between")
		ResetRaises()
		ClickOn(house)
		AssertEq(Raises(), 1, "the press raises the house once (the client's raise) and nothing else")
		AssertTrue(DrawLevel(house) > DrawLevel(list) and DrawLevel(list) > DrawLevel(other), "the order of the pair stays")
		AssertTrue(front[1] == house, "the house is still the window pressed")
	end)
end)

Test("Window order (#149): a press on the pair raises the partner once, with ties, and both end over the window between", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149PressHouse"), MakeWindow("Agio149PressList"), MakeWindow("Agio149PressOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		list._level, other._level, house._level = 50, 50, 40
		ResetRaises()
		ClickOn(house)
		-- One raise by the client for the house, and one for the list (the older member, under the window between).
		AssertEq(Raises(), 2, "the press costs two raises: the client's and the partner's")
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the list is over the window it shared a level with")
		AssertTrue(DrawLevel(house) > DrawLevel(other), "and the house is over it")
	end)
end)

Test("Window order (#149): the press is read at the event, not after the frame", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149LateHouse"), MakeWindow("Agio149LateList"), MakeWindow("Agio149LateOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		list._level, other._level, house._level = 50, 50, 40
		Methods.Raise(house)
		stubFoci = { house }
		Theme.Window.OnMouseDown()
		-- The cursor moves onto the other window before the frame ends: the press is still on the house.
		stubFoci = { other }
		FlushTimers()
		stubFoci = {}
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the house was pressed, so its partner rises over the window between")
	end)
end)

Test("Window order (#149): a client without GetMouseFoci reads GetMouseFocus, and a client with neither changes nothing", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio149FallHouse"), MakeWindow("Agio149FallList"), MakeWindow("Agio149FallOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		list._level, other._level, house._level = 50, 50, 40
		_G.GetMouseFoci = nil
		_G.GetMouseFocus = function() return house end
		Methods.Raise(house)
		Theme.Window.OnMouseDown()
		FlushTimers()
		AssertTrue(DrawLevel(list) > DrawLevel(other), "the focus of the older client is read")
		_G.GetMouseFocus = nil
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other) }
		Theme.Window.OnMouseDown()
		FlushTimers()
		AssertEq(DrawLevel(other), before[3], "no focus function: no press is read, nothing changes")
	end)
end)

Test("Window open: a window opened with the animations off is at its alpha at once", function()
	WithStub(function()
		Agio.Config.Set("uiAnimationsEnabled", false)
		local f = MakeWindow("AgioMotionOff")
		f:Show()
		NearAlpha(f:GetAlpha(), 1, "no fade with the animations off")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("Window open: a hide during the fade resets to the rest alpha, and a reopen fades again", function()
	WithStub(function()
		local f = MakeWindow("AgioMotionHideOpen")
		f:Show()
		Motion.TickForTests(0.05)
		f:Hide()
		NearAlpha(f:GetAlpha(), 1, "the hide during the opening leaves alpha 1")
		f:Show()
		NearAlpha(f:GetAlpha(), 0, "the reopen starts again transparent")
		Motion.TickForTests(0.3)
		NearAlpha(f:GetAlpha(), 1, "and ends at 1")
	end)
end)

Test("Window close: the close button fades out, then hides and runs onClose once; a second click does nothing", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionClose")
		f:Show()
		Motion.TickForTests(1)
		Fire(f.closeButton, "OnClick")
		AssertEq(f:IsShown(), true, "the window stays shown during the fade")
		AssertEq(closes(), 0, "onClose waits for the end of the fade")
		Motion.TickForTests(0.07)
		AssertTrue(f:GetAlpha() > 0 and f:GetAlpha() < 1, "the window fades out")
		Fire(f.closeButton, "OnClick")
		AssertEq(closes(), 0, "a second click during the fade does nothing")
		Motion.TickForTests(0.2)
		AssertEq(f:IsShown(), false, "the fade ends hidden")
		AssertEq(closes(), 1, "onClose ran once")
		NearAlpha(f:GetAlpha(), 1, "the rest alpha is back for the next opening")
		Motion.TickForTests(1)
		AssertEq(closes(), 1, "onClose never runs again")
	end)
end)

Test("Window close: a hide during the close fade hides at once and still runs onClose once", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionHideClose")
		f:Show()
		Motion.TickForTests(1)
		Fire(f.closeButton, "OnClick")
		f:Hide()
		AssertEq(f:IsShown(), false, "a hide during the fade hides now")
		AssertEq(closes(), 1, "onClose ran with the hide")
		Motion.TickForTests(1)
		AssertEq(closes(), 1, "and only once")
	end)
end)

Test("Window close: a Show during the close fade cancels the close and returns to full alpha", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionReopenClose")
		f:Show()
		Motion.TickForTests(1)
		Fire(f.closeButton, "OnClick")
		Motion.TickForTests(0.05)
		f:Show()
		NearAlpha(f:GetAlpha(), 1, "the reopen returns to the rest alpha")
		Motion.TickForTests(1)
		AssertEq(f:IsShown(), true, "the window stays open")
		AssertEq(closes(), 0, "onClose does not run for a cancelled close")
		NearAlpha(f:GetAlpha(), 1, "full alpha")
	end)
end)

Test("Window close: a combat hide is immediate, and so is a close with animations off", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionCombat")
		_G.InCombatLockdown = function() return true end
		f:Show()
		NearAlpha(f:GetAlpha(), 1, "a window opened in combat does not fade")
		AssertEq(Motion.IsProgressing(f), false, "no progress run in combat")
		Fire(f.closeButton, "OnClick")
		AssertEq(f:IsShown(), false, "a close in combat hides at once")
		AssertEq(closes(), 1, "and runs onClose at once")
		_G.InCombatLockdown = function() return false end

		Agio.Config.Set("uiAnimationsEnabled", false)
		f:Show()
		Fire(f.closeButton, "OnClick")
		AssertEq(f:IsShown(), false, "animations off: the close is synchronous")
		AssertEq(closes(), 2, "animations off: onClose ran at once")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("Window close: a session suppression during the close fade finishes it at once, once", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionSuppressClose")
		f:Show()
		Motion.TickForTests(1)
		Fire(f.closeButton, "OnClick")
		Motion.SetSuppressed(true)
		AssertEq(f:IsShown(), false, "suppressed: the window is closed at once")
		AssertEq(closes(), 1, "onClose ran once")
		Motion.TickForTests(1)
		AssertEq(closes(), 1, "and never again")
	end)
end)

Test("Window hide without the close button (Escape, code) is immediate and runs no onClose", function()
	WithStub(function()
		local f, closes = MakeWindow("AgioMotionEscape")
		f:Show()
		Motion.TickForTests(1)
		f:Hide()
		AssertEq(f:IsShown(), false, "hidden at once")
		AssertEq(closes(), 0, "onClose is the close button's")
	end)
end)

-- =========================================================================
-- Sections
-- =========================================================================
Test("Section change: the content fades in for a player's change, not for the first draw, the same section or a refresh", function()
	WithStub(function()
		local f = MakeWindow("AgioMotionSections", {
			{ id = "a", label = "A" },
			{ id = "b", label = "B" },
		})
		f:Show()
		Motion.TickForTests(1)
		local content = f.content
		f:SetSection("a")
		NearAlpha(content:GetAlpha(), 1, "the same section does not fade")
		f:SetSection("b")
		AssertTrue(content:GetAlpha() < 1, "a change of section fades the content in")
		Motion.TickForTests(0.3)
		NearAlpha(content:GetAlpha(), 1, "and ends at alpha 1")
		f:SetSection("b")
		NearAlpha(content:GetAlpha(), 1, "the same section again does not fade")
		f:Hide()
		f:SetSection("a")
		NearAlpha(content:GetAlpha(), 1, "a change while the window is hidden does not fade")
	end)
end)

do
-- The client shows and hides a frame with its shown children, so their OnShow and OnHide fire too. The stub fires the
-- scripts of the frame only; this helper does the same for the frame's shown children (a child keeps its own shown flag).
local function SetShownTree(frame, shown)
	if frame:IsShown() == shown then
		return
	end
	frame._shown = shown
	local function Notify(f)
		Fire(f, shown and "OnShow" or "OnHide")
		for _, child in ipairs(f._children) do
			if child._shown then
				Notify(child)
			end
		end
	end
	Notify(frame)
end

-- A series of 12 points on the account line, starting at base.
local function ChartPoints(base)
	local points = {}
	for i = 1, 12 do
		points[i] = { label = "p" .. i, account = base + i * 10 }
	end
	return points
end

-- The alpha each area strip was last painted with (a strip is painted in the mark colour below 1). Returns that table and
-- the function that puts the real colour back.
local function WatchAreaAlpha()
	local painted, realColor = {}, Agio.Theme.Color
	Agio.Theme.Color = function(tex, key, r, g, b, a)
		if key == "mark" and type(a) == "number" and a < 1 then
			painted[tex] = a
		end
		return realColor(tex, key, r, g, b, a)
	end
	return painted, function() Agio.Theme.Color = realColor end
end

local function Strongest(painted)
	local top = 0
	for _, a in pairs(painted) do
		top = math.max(top, a)
	end
	return top
end

-- =========================================================================
-- Charts
-- =========================================================================
Test("Chart reveal: the same item selected again is drawn complete at once, after an empty state or a price refresh", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local painted, restore = WatchAreaAlpha()
		local ok, err = pcall(function()
			local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent))
			chart:SetSize(600, 300)
			chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
			Motion.TickForTests(1.5)
			local full = ShownCount(Lines(chart))
			local fullArea = Strongest(painted)
			AssertTrue(full > 3 and fullArea > 0, "the item is drawn complete")
			chart:SetData({}) -- the panel loads: no points yet
			chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
			AssertEq(ShownCount(Lines(chart)), full, "the same item after an empty state shows every line at once")
			AssertEq(Strongest(painted), fullArea, "and its area is at full alpha at once")
			chart:SetData(ChartPoints(1500), 1, { identity = "item:a|1D" })
			AssertEq(ShownCount(Lines(chart)), full, "a price refresh of the same item does not replay")
			AssertEq(Strongest(painted), fullArea, "and keeps the area at full alpha")
		end)
		restore()
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Chart reveal: a panel hidden and shown while its window stays open does not replay; a reopened window does", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local window = NewFrame("Frame", nil, uiparent)
		local panel = NewFrame("Frame", nil, window)
		local chart = Agio.UI.ChartWidget.Create(panel)
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		Motion.TickForTests(1.5)
		local full = ShownCount(Lines(chart))

		SetShownTree(panel, false)
		SetShownTree(panel, true)
		AssertEq(ShownCount(Lines(chart)), full, "a panel hidden and shown while the window stays open shows every line at once")

		SetShownTree(window, false)
		SetShownTree(window, true)
		AssertTrue(ShownCount(Lines(chart)) < full, "a window closed and opened again starts the reveal of its item")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and the reopened reveal completes")
	end)
end)

Test("Chart reveal: a different item plays each time it is selected (A, B, A), and the same item after it does not", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent))
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		Motion.TickForTests(1.5)
		local full = ShownCount(Lines(chart))

		chart:SetData(ChartPoints(2000), 1, { identity = "item:b|1D" })
		AssertTrue(ShownCount(Lines(chart)) < full, "B starts its reveal")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and completes it")

		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		AssertTrue(ShownCount(Lines(chart)) < full, "A again, after B, plays again")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and completes it")

		chart:SetData(ChartPoints(1100), 1, { identity = "item:a|1D" })
		AssertEq(ShownCount(Lines(chart)), full, "A selected again does not replay")
	end)
end)

Test("Chart reveal: an item whose data arrives late plays when the points arrive", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent))
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		Motion.TickForTests(1.5)
		local full = ShownCount(Lines(chart))

		chart:SetData({}, nil, { identity = "item:b|1D" })
		AssertEq(ShownCount(Lines(chart)), 0, "B without points shows the empty state")
		chart:SetData(ChartPoints(2000), 1, { identity = "item:b|1D" })
		AssertTrue(ShownCount(Lines(chart)) < full, "the points of B start its reveal when they arrive")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and it completes")
	end)
end)

Test("Chart reveal: an item that changes while its panel is hidden plays when the panel shows again", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local window = NewFrame("Frame", nil, uiparent)
		local panel = NewFrame("Frame", nil, window)
		local chart = Agio.UI.ChartWidget.Create(panel)
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		Motion.TickForTests(1.5)
		local full = ShownCount(Lines(chart))

		SetShownTree(panel, false)
		chart:SetData(ChartPoints(2000), 1, { identity = "item:b|1D" })
		SetShownTree(panel, true)
		AssertTrue(ShownCount(Lines(chart)) < full, "B plays when its panel shows, with the window open")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and completes it")
	end)
end)

Test("Chart reveal: a reveal in progress is not restarted by the same item, and ends complete", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent))
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		Motion.TickForTests(1.5)
		local full = ShownCount(Lines(chart))

		chart:SetData(ChartPoints(2000), 1, { identity = "item:b|1D" })
		Motion.TickForTests(0.3)
		local midway = ShownCount(Lines(chart))
		AssertTrue(midway > 0 and midway < full, "B is half revealed")
		chart:SetData(ChartPoints(2100), 1, { identity = "item:b|1D" })
		AssertEq(ShownCount(Lines(chart)), midway, "the same item again goes on from where it is, it does not restart")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and ends with every line shown")
	end)
end)

Test("Chart reveal: with animations off, a different item is drawn complete at once", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", false)
		local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent))
		chart:SetSize(600, 300)
		chart:SetData(ChartPoints(1000), 1, { identity = "item:a|1D" })
		chart:SetData(ChartPoints(2000), 1, { identity = "item:b|1D" })
		local full = ShownCount(Lines(chart))
		AssertTrue(full > 3, "B is drawn at once")
		Motion.TickForTests(1.5)
		AssertEq(ShownCount(Lines(chart)), full, "and nothing changes afterwards")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("Chart reveal: the side panel's identity is the item alone, so a period change does not replay it", function()
	local fh = assert(io.open("Agio_AH/UI/SideChartPanel.lua", "r"), "cannot open the side panel")
	local src = fh:read("*a")
	fh:close()
	AssertTrue(src:find("{ longTermRef = longTermRef, identity = tostring(key) })", 1, true) ~= nil,
		"the side panel's data identity is the item key")
	AssertTrue(src:find('identity = tostring(key) .. "|" .. tostring(range)', 1, true) == nil,
		"the period is not part of the side panel's identity")
end)
end


Test("Chart reveal: data that arrives late still plays it, and the area ends in its own colour", function()
	WithStub(function(uiparent)
		Agio.Config.Set("uiAnimationsEnabled", true)
		local chart = Agio.UI.ChartWidget.Create(NewFrame("Frame", nil, uiparent), { plain = true })
		chart:SetSize(600, 300)
		local points = {}
		for i = 1, 12 do
			points[i] = { label = "p" .. i, lowest = 900 + i * 10, typical = 1000 + i * 10 }
		end
		-- The last colour each area strip was painted with.
		local painted, realColor = {}, Agio.Theme.Color
		local function Strongest()
			local top = 0
			for _, a in pairs(painted) do
				top = math.max(top, a)
			end
			return top
		end
		Agio.Theme.Color = function(tex, key, r, g, b, a)
			if key == "mark" and type(a) == "number" and a < 1 then -- the hover dots are opaque
				painted[tex] = a
			end
			return realColor(tex, key, r, g, b, a)
		end
		local ok, err = pcall(function()
			chart:SetData({}, 1, { identity = "item:a|1D" })
			chart:SetData(points, 1, { identity = "item:a|1D" })
			AssertTrue(next(painted) ~= nil, "the chart drew its area")
			local start = Strongest()
			Motion.TickForTests(1.5)
			local full = Strongest()
			AssertTrue(start < full, "the late data starts the reveal with a fainter area")
			painted = {}
			Motion.SetSuppressed(true)
			chart:SetData(points, 1, { identity = "item:b|1D" })
			Motion.SetSuppressed(false)
			AssertEq(full, Strongest(), "the reveal ends in the colour drawn with no animation")
		end)
		Agio.Theme.Color = realColor
		if not ok then
			error(err, 0)
		end
	end)
end)

-- =========================================================================
-- Configuration section and texts
-- =========================================================================
Test("Configuration: the motion toggle is the last section after the minimap row, with its own texts and keywords", function()
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end
	local ui = ReadSource("Agio/UI/Config/ConfigUI.lua")
	local minimap = ui:find('cfg_ui_minimap', 1, true)
	local motion = ui:find('b.Section(CT("cfg_sec_motion")', 1, true)
	local toggle = ui:find('b.Toggle(CT("cfg_motion")', 1, true)
	AssertTrue(minimap and motion and toggle, "the motion section and its toggle exist")
	AssertTrue(motion > minimap, "the motion section comes after the minimap row")
	AssertTrue(toggle > motion, "the toggle is in the motion section")
	local toasts = ui:find('pages["toasts"]', 1, true)
	AssertTrue(toasts ~= nil and toasts > motion, "the notifications page follows the appearance page")
	AssertTrue(ui:sub(motion + 1, toasts - 1):find("b.Section(", 1, true) == nil, "the motion section is the last one of the appearance page")

	local strings = ReadSource("Agio/UI/Config/ConfigStrings.lua")
	AssertTrue(strings:find('cfg_sec_motion = { es = "MOVIMIENTO", en = "MOTION" }', 1, true) ~= nil, "the section title in es and en")
	AssertTrue(strings:find("Ventanas, secciones y gráficos entran con un movimiento corto. Apágalas si prefieres que todo aparezca al instante.", 1, true) ~= nil,
		"the es help text")
	AssertTrue(strings:find("Windows, sections and charts enter with a short motion. Turn them off if you prefer everything to appear at once.", 1, true) ~= nil,
		"the en help text")
	AssertTrue(strings:find("fundido gráficos", 1, true) ~= nil, "the es keywords")
	AssertTrue(strings:find("fade charts", 1, true) ~= nil, "the en keywords")
end)

-- =========================================================================
-- QA tester: no animation at all
-- =========================================================================
Test("QA tester: the suppression is on while a test runs (also an erroring one) and off when it is dismissed; the preference is untouched", function()
	WithStub(function()
		local QA = Agio.QA
		AssertTrue(QA ~= nil and QA.RunTest ~= nil and QA.HoldMotion ~= nil, "the QA tester is loaded")
		Agio.Config.Set("uiAnimationsEnabled", true)
		local catalog = QA.Catalog
		QA.Catalog = { { id = "motion_error", name = "motion error", run = function() error("motion test error") end } }
		local ok = QA.RunTest(1)
		QA.Catalog = catalog
		AssertEq(ok, false, "the erroring test reports its error")
		AssertEq(Motion.IsSuppressed(), true, "the suppression stays on while the tester runs an erroring test")
		AssertEq(Motion.AnimationsEnabled(), false, "no animation while the tester runs")
		AssertEq(Agio.Config.Get("uiAnimationsEnabled"), true, "the tester never writes the preference")
		QA.Dismiss()
		AssertEq(Motion.IsSuppressed(), false, "dismissed: the suppression is off")
		AssertEq(Motion.AnimationsEnabled(), true, "and the preference decides again")
	end)
end)

Test("QA tester: a prototype test still shows no animation, and Agio.db keeps the player's preference", function()
	WithStub(function()
		local QA = Agio.QA
		Agio.Config.Set("uiAnimationsEnabled", false)
		local index = nil
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == "toast_warn" then
				index = i
			end
		end
		AssertTrue(index ~= nil, "the toast test exists")
		QA.RunTest(index)
		AssertEq(Motion.AnimationsEnabled(), false, "the tester keeps the animations off")
		QA.Dismiss()
		AssertEq(Agio.Config.Get("uiAnimationsEnabled"), false, "the player's preference is the same after the tester")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("QA tester: opening and dismissing the window hold and release the suppression, and a capture run holds it too", function()
	WithStub(function()
		local QA = Agio.QA
		Agio.Config.Set("uiAnimationsEnabled", true)
		QA.HoldMotion(true)
		AssertEq(Motion.IsSuppressed(), true, "the tester holds the suppression")
		QA.SyncMotion()
		AssertEq(Motion.IsSuppressed(), false, "nothing open or running: the sync releases it")
		QA.HoldMotion(true)
		QA.Dismiss()
		AssertEq(Motion.IsSuppressed(), false, "a dismiss releases it")
		AssertEq(Agio.Config.Get("uiAnimationsEnabled"), true, "the preference is never written")
	end)
end)


-- Every window of the shell, one per key of Theme.Window.SIZES (the windows of the addon: each one a key of its own).
local function WindowPerKey()
	local keys = {}
	for key in pairs(Theme.Window.SIZES) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	local out = {}
	for i, key in ipairs(keys) do
		local f = Theme.Window.Create({ key = key, name = "Agio155Win" .. i, title = "Prueba" })
		f:Hide()
		out[#out + 1] = f
	end
	return out
end

-- The raise of a frame by the client (a press on it) and the press read by the watcher, as the game does it.
local function Pressed(frame)
	Methods.Raise(frame)
	Press({ frame })
end

local STRATA_RANK = {
	BACKGROUND = 1,
	LOW = 2,
	MEDIUM = 3,
	HIGH = 4,
	DIALOG = 5,
	FULLSCREEN = 6,
	FULLSCREEN_DIALOG = 7,
	TOOLTIP = 8,
}

local function StrataRank(frame)
	return STRATA_RANK[frame:GetFrameStrata() or "MEDIUM"] or 3
end

local function IsAbove(top, bottom)
	local tr, br = StrataRank(top), StrataRank(bottom)
	if tr ~= br then
		return tr > br
	end
	return DrawLevel(top) > DrawLevel(bottom)
end

Test("Window strata (#155): every window starts MEDIUM and opens in FRONT (HIGH, level >= 500)", function()
	WithStub(function()
		local windows = WindowPerKey()
		for _, f in ipairs(windows) do
			AssertEq(f:GetFrameStrata(), "MEDIUM", "hidden window " .. tostring(f._agioWindowKey) .. " starts MEDIUM")
		end
		for _, f in ipairs(windows) do
			f:Show()
		end
		AssertEq(Theme.Window.LayerState(), "FRONT", "showing a window switches to FRONT")
		for _, f in ipairs(windows) do
			AssertEq(f:GetFrameStrata(), "HIGH", "in FRONT, window " .. tostring(f._agioWindowKey) .. " is HIGH")
			AssertTrue(f:GetFrameLevel() >= 500, "in FRONT, window " .. tostring(f._agioWindowKey) .. " level is >= 500")
		end
	end)
end)

Test("Window order (#155): a press on any window, in both directions, puts it over every other window and the game's MEDIUM frame", function()
	WithStub(function()
		RaiseFloor(1000)
		local windows = WindowPerKey()
		local game = _G.CreateFrame("Frame", "GameBags", _G.UIParent)
		game:SetFrameStrata("MEDIUM")
		game:SetToplevel(true)
		for _, a in ipairs(windows) do
			a:Show()
		end
		for _, a in ipairs(windows) do
			for _, b in ipairs(windows) do
				if a ~= b then
					Pressed(a)
					AssertTrue(IsAbove(a, b), "a press on " .. a._agioWindowKey .. " puts it over " .. b._agioWindowKey)
					AssertTrue(IsAbove(a, game), "and over the game's MEDIUM frame")
				end
			end
		end
	end)
end)

Test("Window order (#155): a press on a child that takes the mouse raises its window, in both directions", function()
	WithStub(function()
		RaiseFloor(1000)
		local a, b = MakeWindow("Agio155ChildA"), MakeWindow("Agio155ChildB")
		a:Show()
		b:Show()
		local childA = _G.CreateFrame("Button", nil, a)
		local childB = _G.CreateFrame("Button", nil, b)
		Methods.Raise(childA)
		Press({ childA })
		AssertTrue(IsAbove(a, b), "a button of the first window raises it over the second")
		Methods.Raise(childB)
		Press({ childB })
		AssertTrue(IsAbove(b, a), "a button of the second window raises it over the first")
	end)
end)

Test("Window order (#155): a window of the game's or another addon's MEDIUM toplevel frame goes over Agio's, and a press on Agio's brings it back", function()
	WithStub(function()
		RaiseFloor(1000)
		local windows = WindowPerKey()
		for _, f in ipairs(windows) do
			f:Show()
		end
		local bag = _G.CreateFrame("Frame", "GameBag", _G.UIParent)
		bag:SetFrameStrata("MEDIUM")
		bag:SetToplevel(true)
		for _, a in ipairs(windows) do
			Pressed(a)
			Methods.Raise(bag)
			Press({ bag })
			AssertEq(Theme.Window.LayerState(), "BEHIND", "clicking the bag switches Agio to BEHIND")
			AssertTrue(IsAbove(bag, a), "the bag clicked over " .. a._agioWindowKey)
			Pressed(a)
			AssertEq(Theme.Window.LayerState(), "FRONT", "clicking Agio switches back to FRONT")
			AssertTrue(IsAbove(a, bag), "and the window clicked back over the bag")
		end
	end)
end)

Test("Window order (#155): a bag over the docked pair is not pulled back by a check; a press on the pair brings both over it", function()
	WithStub(function()
		RaiseFloor(1000)
		local house, list, other = MakeWindow("Agio155BagHouse"), MakeWindow("Agio155BagList"), MakeWindow("Agio155BagOther")
		house:Show()
		list:Show()
		Theme.Window.KeepTogether(house, list)
		other:Show()
		local bag = _G.CreateFrame("Frame", "GameBagPair", _G.UIParent)
		bag:SetFrameStrata("MEDIUM")
		bag:SetToplevel(true)
		Methods.Raise(bag)
		Press({ bag })
		local before = { DrawLevel(house), DrawLevel(list), DrawLevel(other), DrawLevel(bag) }
		AssertTrue(IsAbove(bag, house) and IsAbove(bag, list), "the bag is over the pair")
		ResetRaises()
		Theme.Window.Regroup()
		FlushTimers()
		AssertEq(Raises(), 0, "a check with nothing new raises nothing: the pair does not come back over the bag")
		AssertEq(DrawLevel(bag), before[4], "the bag keeps its place")
		ClickOn(house)
		AssertEq(Raises(), 2, "a press on the house raises it and its list (once) over the bag")
		AssertTrue(IsAbove(house, bag) and IsAbove(list, bag), "both over the bag")
		AssertTrue(IsAbove(list, other) and IsAbove(house, other), "and over the window between")
	end)
end)

Test("Window order (#155): the minimap menu stays over every window and a press on a window does not move it", function()
	WithStub(function()
		RaiseFloor(1000)
		local windows = WindowPerKey()
		for _, f in ipairs(windows) do
			f:Show()
		end
		local menu = _G.CreateFrame("Frame", "AgioMinimapMenuTest", _G.UIParent)
		menu:SetFrameStrata("FULLSCREEN_DIALOG")
		menu._level = 900
		local dialog = _G.CreateFrame("Frame", "AgioDialogTest", _G.UIParent)
		dialog:SetFrameStrata("DIALOG")
		dialog._level = 10
		for _, a in ipairs(windows) do
			Pressed(a)
			AssertTrue(IsAbove(menu, a), "the minimap menu stays over " .. a._agioWindowKey)
			AssertTrue(IsAbove(dialog, a), "a DIALOG frame stays over " .. a._agioWindowKey)
		end
		AssertEq(menu:GetFrameStrata(), "FULLSCREEN_DIALOG", "the minimap menu keeps its strata")
		AssertEq(menu._level, 900, "a press on a window does not raise the menu, nor lower it")
		AssertEq(dialog:GetFrameStrata(), "DIALOG", "the dialog keeps its strata")
	end)
end)

Test("Window order: an open window covers a MEDIUM unit frame and a HIGH cast bar; pressing them or the world does not change that", function()
	WithStub(function()
		local win = MakeWindow("AgioBarCoverWin")
		win:Show()
		local unitFrame = _G.CreateFrame("Frame", "EUI_Player", _G.UIParent)
		unitFrame:SetFrameStrata("MEDIUM")
		unitFrame:SetAttribute("unit", "player")
		unitFrame._level = 20
		local castBar = _G.CreateFrame("Frame", "EUI_PlayerCast", unitFrame)
		castBar:SetFrameStrata("HIGH")
		castBar._level = 80
		local world = _G.CreateFrame("Frame", "WorldFrame")
		_G.WorldFrame = world

		AssertTrue(IsAbove(win, unitFrame), "open Agio window is over a MEDIUM unit frame")
		AssertTrue(IsAbove(win, castBar), "open Agio window is over a HIGH cast bar")
		Press({ castBar, unitFrame })
		AssertEq(Theme.Window.LayerState(), "FRONT", "pressing a cast bar inside a unit frame keeps Agio in FRONT")
		AssertTrue(IsAbove(win, castBar), "Agio stays over the HIGH cast bar")
		Press({ world })
		AssertEq(Theme.Window.LayerState(), "FRONT", "pressing WorldFrame keeps Agio in FRONT")
		_G.WorldFrame = nil
	end)
end)

Test("Window order: a bag or panel opened by key switches Agio to BEHIND, except during auto-open events", function()
	WithStub(function()
		local savedHook = _G.hooksecurefunc
		local savedShow = _G.ShowUIPanel
		local savedOpen = _G.OpenAllBags
		local savedToggle = _G.ToggleAllBags
		local savedTime = _G.GetTime
		local savedEui = _G.EUI_Bags
		local now = 100
		_G.GetTime = function() return now end
		local postHooks = {}
		_G.hooksecurefunc = function(name, fn)
			postHooks[name] = postHooks[name] or {}
			postHooks[name][#postHooks[name] + 1] = fn
		end
		local function CallHooked(name, orig, ...)
			orig(...)
			for _, fn in ipairs(postHooks[name] or {}) do
				fn(...)
			end
		end

		local bag = _G.CreateFrame("Frame", "ContainerFrame1", _G.UIParent)
		bag:SetFrameStrata("MEDIUM")
		bag:SetToplevel(true)
		bag._level = 200
		bag:Hide()
		_G.ContainerFrame1 = bag

		local charPanel = _G.CreateFrame("Frame", "CharacterFrame", _G.UIParent)
		charPanel:SetFrameStrata("MEDIUM")
		charPanel:SetToplevel(true)
		charPanel._level = 200
		charPanel:Hide()

		local euiBags = _G.CreateFrame("Frame", "EUI_Bags", _G.UIParent)
		euiBags:SetFrameStrata("MEDIUM")
		euiBags:SetToplevel(true)
		euiBags._level = 200
		euiBags:Hide()
		_G.EUI_Bags = euiBags

		_G.ShowUIPanel = function(frame) if frame then frame:Show() end end
		_G.OpenAllBags = function() bag:Show() end
		_G.ToggleAllBags = function()
			if bag:IsShown() then bag:Hide() else bag:Show() end
		end

		local win = MakeWindow("AgioKeyOpenWin")
		win:Show()
		AssertEq(Theme.Window.LayerState(), "FRONT", "window opens in FRONT")

		CallHooked("OpenAllBags", _G.OpenAllBags)
		AssertEq(Theme.Window.LayerState(), "BEHIND", "OpenAllBags switches Agio to BEHIND")
		AssertTrue(IsAbove(bag, win), "the bag opened by key is over Agio")

		Pressed(win)
		AssertEq(Theme.Window.LayerState(), "FRONT", "pressing Agio returns to FRONT")
		CallHooked("ToggleAllBags", _G.ToggleAllBags) -- closes the bag
		AssertEq(Theme.Window.LayerState(), "FRONT", "closing bags does not switch to BEHIND")

		CallHooked("ShowUIPanel", _G.ShowUIPanel, charPanel)
		AssertEq(Theme.Window.LayerState(), "BEHIND", "ShowUIPanel switches Agio to BEHIND")
		AssertTrue(IsAbove(charPanel, win), "character panel is over Agio")

		Pressed(win)
		euiBags:Show()
		AssertEq(Theme.Window.LayerState(), "BEHIND", "EUI_Bags OnShow switches Agio to BEHIND")

		-- Auto-open exception (AUCTION_HOUSE_SHOW / MAIL_SHOW / MERCHANT_SHOW)
		euiBags:Hide()
		bag:Hide()
		Pressed(win)
		AssertEq(Theme.Window.LayerState(), "FRONT", "back in FRONT before auto-open")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW")
		CallHooked("OpenAllBags", _G.OpenAllBags)
		AssertEq(Theme.Window.LayerState(), "FRONT", "auto-opened bag during AUCTION_HOUSE_SHOW keeps Agio in FRONT")

		now = now + 1
		CallHooked("OpenAllBags", _G.OpenAllBags)
		AssertEq(Theme.Window.LayerState(), "BEHIND", "after the grace window, OpenAllBags switches Agio to BEHIND")

		_G.hooksecurefunc = savedHook
		_G.ShowUIPanel = savedShow
		_G.OpenAllBags = savedOpen
		_G.ToggleAllBags = savedToggle
		_G.GetTime = savedTime
		_G.EUI_Bags = savedEui
		_G.ContainerFrame1 = nil
	end)
end)

Test("Window order: every frame inside a window keeps its distance to the window's level after each switch", function()
	WithStub(function()
		local win = MakeWindow("AgioLevelsWin")
		-- The stub's raise leaves the frames inside where they are: it stays out, only the switch is under test.
		win.Raise = function() end
		local panel = _G.CreateFrame("Frame", nil, win)
		local overlay = _G.CreateFrame("Frame", nil, panel)
		panel:SetFrameLevel(win:GetFrameLevel() + 2)
		overlay:SetFrameLevel(win:GetFrameLevel() + 20)
		local bag = _G.CreateFrame("Frame", "GameBagLevels", _G.UIParent)
		bag:SetFrameStrata("MEDIUM")
		bag:SetToplevel(true)
		bag:Show()
		local function Check(step)
			AssertEq(panel:GetFrameLevel() - win:GetFrameLevel(), 2, step .. ": the panel")
			AssertEq(overlay:GetFrameLevel() - win:GetFrameLevel(), 20, step .. ": the overlay")
		end
		win:Show()
		AssertEq(win:GetFrameStrata(), "HIGH", "the window opens in front")
		Check("front")
		Press({ bag })
		AssertEq(win:GetFrameStrata(), "MEDIUM", "a press on the bag puts it behind")
		Check("behind")
		Press({ win })
		Check("front again")
	end)
end)

Test("Window order: children with their own strata keep it after two switches", function()
	WithStub(function()
		local win = MakeWindow("AgioChildStrataWin")
		local suggest = _G.CreateFrame("Frame", nil, win)
		suggest:SetFrameStrata("DIALOG")
		local bag = _G.CreateFrame("Frame", "GameBagStrata", _G.UIParent)
		bag:SetFrameStrata("MEDIUM")
		bag:SetToplevel(true)

		win:Show()
		AssertEq(win:GetFrameStrata(), "HIGH", "window is HIGH in FRONT")
		AssertEq(suggest:GetFrameStrata(), "DIALOG", "child keeps DIALOG after switching to FRONT")

		Press({ bag })
		AssertEq(win:GetFrameStrata(), "MEDIUM", "window is MEDIUM in BEHIND")
		AssertEq(suggest:GetFrameStrata(), "DIALOG", "child keeps DIALOG after switching to BEHIND")

		Pressed(win)
		AssertEq(win:GetFrameStrata(), "HIGH", "window is HIGH in FRONT again")
		AssertEq(suggest:GetFrameStrata(), "DIALOG", "child keeps DIALOG after second switch back to FRONT")
	end)
end)

end
