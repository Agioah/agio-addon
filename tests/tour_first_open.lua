-- Tests for first-open tour start, Shell.lua hiding new windows, Farm ShareState + SetMode, and retrying blocked auto-starts.
-- Uses a client-faithful stub: CreateFrame returns a SHOWN frame, and Show() on a shown frame fires NO OnShow.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Tour = Agio.Tour
local Theme = Agio.Theme
local Motion = Agio.Motion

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
		_events = {},
		_shown = true, -- WoW client: CreateFrame returns a shown frame
		_alpha = 1,
		_l = 0,
		_t = 0,
		_w = 100,
		_h = 100,
		_text = "",
		_points = {},
		_level = 1,
		_onShowCount = 0,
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

function Methods:CreateTexture()
	return NewFrame("Texture", nil, self)
end

function Methods:CreateFontString()
	return NewFrame("FontString", nil, self)
end

function Methods:SetScript(script, fn)
	self._scripts[script] = fn and { fn } or nil
end

function Methods:HookScript(script, fn)
	if not fn then
		return
	end
	self._scripts[script] = self._scripts[script] or {}
	self._scripts[script][#self._scripts[script] + 1] = fn
end

function Methods:GetScript(script)
	local list = self._scripts[script]
	return list and list[1] or nil
end

function Methods:HasScript()
	return true
end

function Methods:RegisterEvent(ev)
	self._events[ev] = true
end

function Methods:UnregisterEvent(ev)
	self._events[ev] = nil
end

function Methods:Show()
	-- WoW client: Show() on an already-shown frame fires NO OnShow.
	if not self._shown then
		self._shown = true
		self._onShowCount = self._onShowCount + 1
		Fire(self, "OnShow")
	end
end

function Methods:Hide()
	if self._shown then
		self._shown = false
		Fire(self, "OnHide")
	end
end

function Methods:SetShown(on)
	if on then
		self:Show()
	else
		self:Hide()
	end
end

function Methods:IsShown()
	return self._shown == true
end

function Methods:IsVisible()
	local f = self
	while type(f) == "table" do
		if f._shown ~= true then
			return false
		end
		f = f._parent
	end
	return true
end

function Methods:SetParent(p)
	self._parent = p
end

function Methods:GetParent()
	return self._parent
end

function Methods:SetAlpha(a)
	self._alpha = a
end

function Methods:GetAlpha()
	return self._alpha
end

function Methods:SetSize(w, h)
	self._w, self._h = w, h
	Fire(self, "OnSizeChanged", w, h)
end

function Methods:SetWidth(w)
	self._w = w
end

function Methods:SetHeight(h)
	self._h = h
end

function Methods:GetWidth()
	return self._w
end

function Methods:GetHeight()
	return self._h
end

function Methods:GetLeft()
	return self._l
end

function Methods:GetTop()
	return self._t
end

function Methods:GetRight()
	return self._l + self._w
end

function Methods:GetBottom()
	return self._t - self._h
end

function Methods:SetPoint(point, rel, relPoint, x, y)
	self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
	if type(rel) == "table" and rel._l then
		self._l = rel._l + (x or 0)
		self._t = rel._t + (y or 0)
	end
end

function Methods:ClearAllPoints()
	self._points = {}
end

function Methods:SetAllPoints(rel)
	self._points = { { "ALL", rel } }
	if type(rel) == "table" and rel._l then
		self._l, self._t, self._w, self._h = rel._l, rel._t, rel._w, rel._h
	end
end

function Methods:SetText(t)
	self._text = t or ""
end

function Methods:GetText()
	return self._text
end

function Methods:GetStringWidth()
	return #(self._text or "") * 7
end

function Methods:GetStringHeight()
	return 14
end

function Methods:GetFrameLevel()
	return self._level or 1
end

function Methods:SetFrameLevel(l)
	self._level = l
end

function Methods:SetFrameStrata(s)
	self._strata = s
end

function Methods:GetFrameStrata()
	return self._strata or "MEDIUM"
end

function Methods:GetName()
	return self._name
end

function Methods:GetObjectType()
	return self._kind
end

function Methods:GetNumRegions()
	return 0
end

function Methods:GetNumChildren()
	return #self._children
end

function Methods:GetChildren()
	return unpack(self._children)
end

function Methods:IsObjectType(t)
	return self._kind == t
end

function Methods:IsMouseOver()
	return true
end

function Methods:SetTexture() end
function Methods:SetColorTexture() end
function Methods:SetVertexColor() end
function Methods:SetTexCoord() end
function Methods:SetFont() end
function Methods:SetFontObject() end
function Methods:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
function Methods:SetJustifyH() end
function Methods:SetJustifyV() end
function Methods:SetWordWrap() end
function Methods:SetNonSpaceWrap() end
function Methods:SetClipsChildren() end
function Methods:SetToplevel() end
function Methods:SetMovable() end
function Methods:SetClampedToScreen() end
function Methods:EnableMouse() end
function Methods:EnableMouseWheel() end
function Methods:EnableKeyboard() end
function Methods:RegisterForDrag() end
function Methods:RegisterForClicks() end
function Methods:SetResizable() end
function Methods:SetResizeBounds() end
function Methods:SetPropagateKeyboardInput() end
function Methods:Raise() end
function Methods:Lower() end
function Methods:Disable() self._enabled = false end
function Methods:Enable() self._enabled = true end
function Methods:IsEnabled() return self._enabled ~= false end
function Methods:SetEnabled(on) self._enabled = on == true end
function Methods:SetBackdrop() end
function Methods:SetBackdropColor() end
function Methods:SetBackdropBorderColor() end
function Methods:CreateAnimationGroup()
	return {
		CreateAnimation = function()
			return setmetatable({}, { __index = function() return NoOp end })
		end,
		SetLooping = NoOp,
		Play = NoOp,
		Stop = NoOp,
		IsPlaying = function() return false end,
		SetScript = NoOp,
	}
end

local function WithEnv(fn)
	local oldCreate = _G.CreateFrame
	local oldParent = _G.UIParent
	local oldTimer = _G.C_Timer
	local oldTime = _G.GetTime
	local oldCombat = _G.InCombatLockdown
	local oldDb = Agio.db
	local oldWelcome = Agio.Welcome
	local oldDialog = rawget(_G, "AgioThemeDialog")
	local oldMenu = Theme.Menu
	local oldSuppressed = Motion and Motion.IsSuppressed() or false
	local oldAnim = Motion and Motion.AnimationsEnabled() or true

	local now = 100
	local timers = {}
	local combat = false
	local welcomeShown = false
	local savedDb = {
		welcomeStatus = { state = "done" },
		tourSeen = {},
		tourSilenced = {},
		windowLayout = {},
	}
	local menuShown = false

	_G.UIParent = NewFrame("Frame", "UIParent", nil)
	_G.UIParent._w, _G.UIParent._h, _G.UIParent._l, _G.UIParent._t = 1920, 1080, 0, 1080
	_G.CreateFrame = function(kind, name, parent)
		return NewFrame(kind, name, parent or _G.UIParent)
	end
	_G.GetTime = function()
		return now
	end
	_G.InCombatLockdown = function()
		return combat
	end
	_G.C_Timer = {
		After = function(delay, cb)
			timers[#timers + 1] = { at = now + (delay or 0), delay = delay or 0, cb = cb }
		end,
		NewTicker = function(_, cb)
			return { Cancel = NoOp, cb = cb }
		end,
	}
	Agio.db = savedDb
	Agio.Welcome = {
		IsShown = function()
			return welcomeShown
		end,
	}
	Theme.Menu = {
		IsShown = function()
			return menuShown
		end,
	}
	if Motion then
		Motion.SetSuppressed(false)
	end

	-- Reload combat listener frame inside this stub? Tour registers its load-time combat listener once.
	-- We can trigger combat end directly through Tour.OnBlockEnded() AND verify the real listener exists.
	local function Flush(dt)
		now = now + (dt or 0)
		local due = {}
		local keep = {}
		for i = 1, #timers do
			if timers[i].at <= now then
				due[#due + 1] = timers[i]
			else
				keep[#keep + 1] = timers[i]
			end
		end
		timers = keep
		for i = 1, #due do
			due[i].cb()
		end
	end

	local env = {
		db = savedDb,
		timers = timers,
		flush = Flush,
		setNow = function(t) now = t end,
		getNow = function() return now end,
		setCombat = function(on) combat = on end,
		setWelcomeShown = function(on) welcomeShown = on end,
		setMenuShown = function(on) menuShown = on end,
		setDialogShown = function(on)
			if on then
				rawset(_G, "AgioThemeDialog", { IsShown = function() return true end })
			else
				rawset(_G, "AgioThemeDialog", nil)
			end
		end,
		clearTimers = function() timers = {} end,
		pendingDelays = function()
			local out = {}
			for i = 1, #timers do
				out[#out + 1] = timers[i].delay
			end
			return out
		end,
	}

	Tour.ForTests.reset()
	Tour.ForTests.resetUi()
	local ok, err = pcall(fn, env)
	Tour.ForTests.reset()
	Tour.ForTests.resetUi()

	_G.CreateFrame = oldCreate
	_G.UIParent = oldParent
	_G.C_Timer = oldTimer
	_G.GetTime = oldTime
	_G.InCombatLockdown = oldCombat
	Agio.db = oldDb
	Agio.Welcome = oldWelcome
	rawset(_G, "AgioThemeDialog", oldDialog)
	Theme.Menu = oldMenu
	if Motion then
		Motion.SetSuppressed(oldSuppressed)
		if oldAnim ~= Motion.AnimationsEnabled() then
			Motion.SetAnimationsEnabled(oldAnim)
		end
	end
	if not ok then
		error(err, 0)
	end
end

local function MakeZoneWindow(key, section)
	local w = Theme.Window.Create({
		key = key,
		name = "AgioTourFirstOpen_" .. key,
		title = key,
		width = 400,
		height = 300,
		nav = false,
	})
	local zone = NewFrame("Frame", nil, w)
	zone._l, zone._t, zone._w, zone._h = 20, 260, 120, 40
	if section and section ~= "_" then
		w._activeSection = section
	end
	return w, zone
end

Test("Tour first open: Theme.Window.Create leaves every guided window hidden and first Show() fires OnShow once", function()
	WithEnv(function(env)
		local keys = {
			{ key = "farm", section = "_" },
			{ key = "farmCompact", section = "_" },
			{ key = "deals", section = "_" },
			{ key = "matlist", section = "_" },
			{ key = "ah", section = "buy" },
			{ key = "mail", section = "open" },
			{ key = "advisor", section = "recipes" },
			{ key = "dashboard", section = "summary" },
			{ key = "config", section = "ui" },
			{ key = "finder", section = "_" },
		}
		for _, entry in ipairs(keys) do
			Tour.ForTests.reset()
			Tour.ForTests.resetUi()
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			env.clearTimers()

			local w = MakeZoneWindow(entry.key, entry.section)
			AssertEq(w:IsShown(), false, entry.key .. " leaves Theme.Window.Create hidden")
			AssertEq(w._onShowCount, 0, entry.key .. " does not fire OnShow during Create")

			-- Prove the real registered tour exists for this window/section.
			AssertTrue(Tour.Get(entry.key, entry.section) ~= nil, entry.key .. " has a registered tour")

			local zone = NewFrame("Frame", nil, w)
			zone._l, zone._t, zone._w, zone._h = 20, 260, 120, 40
			local origTour = Tour.Get(entry.key, entry.section)
			-- Temporarily provide a visible step zone so StartRun succeeds for every window key.
			local origSteps = origTour.steps
			origTour.steps = { { at = function() return zone end, title = origSteps[1].title, text = origSteps[1].text } }

			local ok, err = pcall(function()
				w:Show()
				AssertEq(w._onShowCount, 1, entry.key .. " fires OnShow exactly once on first Show()")
				env.flush(0.35)
				local r = Tour.ForTests.run()
				AssertTrue(r ~= nil, entry.key .. " starts its tour automatically on first opening")
				AssertEq(r.key, entry.key, entry.key .. " started the right tour key")
			end)
			origTour.steps = origSteps
			w:Hide()
			if not ok then
				error(err, 0)
			end
		end
	end)
end)

Test("Tour first open: real FarmWidget.Show() fires OnShow and starts tour on first open", function()
	WithEnv(function(env)
		local FW = Agio.FarmWidget
		if not FW then
			return
		end
		FW.ResetForTests()
		local origZones = FW.TourZones
		local fakeZone
		FW.TourZones = function(win)
			if not fakeZone then
				fakeZone = NewFrame("Frame", nil, win)
				fakeZone._l, fakeZone._t, fakeZone._w, fakeZone._h = 10, 250, 100, 40
			end
			return { controls = { fakeZone } }
		end
		local ok, err = pcall(function()
			AssertTrue(FW.Show(), "FarmWidget.Show returns true")
			local f = FW.FrameForTests()
			AssertTrue(f ~= nil, "FarmWidget built its frame")
			AssertEq(f._onShowCount, 1, "FarmWidget first Show() fired OnShow once")
			env.flush(0.35)
			local r = Tour.ForTests.run()
			AssertTrue(r ~= nil, "FarmWidget auto-tour started on first opening")
			AssertEq(r.key, "farm", "FarmWidget started farm tour")
		end)
		FW.TourZones = origZones
		FW.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Tour first open: farmCompact shares state with farm and SetMode updates window key without rebuild", function()
	WithEnv(function(env)
		local FW = Agio.FarmWidget
		if not FW then
			return
		end
		FW.ResetForTests()
		local fakeZone
		local origZones = FW.TourZones
		FW.TourZones = function(win)
			if not fakeZone then
				fakeZone = NewFrame("Frame", nil, win)
				fakeZone._l, fakeZone._t, fakeZone._w, fakeZone._h = 10, 250, 100, 40
			end
			return { controls = { fakeZone } }
		end
		local ok, err = pcall(function()
			FW.Show()
			local f = FW.FrameForTests()
			AssertEq(f._agioWindowKey, "farm", "starts in full mode with key farm")
			AssertEq(Tour.IsPending(f), true, "farm ? is pending before finishing")

			FW.SetMode("compact")
			AssertEq(FW.FrameForTests(), f, "SetMode keeps the same frame without rebuilding")
			AssertEq(f._agioWindowKey, "farmCompact", "SetMode updates _agioWindowKey to farmCompact")
			AssertEq(Tour.IsPending(f), true, "farmCompact ? is still pending")

			-- Finish the tour in compact mode: marks shared state "farm", so full mode is seen too.
			AssertTrue(Tour.Start(f, "button"), "starts tour in compact mode")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			AssertEq(Tour.IsPending(f), false, "farmCompact ? is no longer pending")
			FW.SetMode("full")
			AssertEq(f._agioWindowKey, "farm", "back to full mode key farm")
			AssertEq(Tour.IsPending(f), false, "farm ? shares seen state with farmCompact")

			-- Silencing in one view silences the other too.
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			AssertTrue(Tour.Start(f, "button"), "starts tour in full mode")
			Tour.Finish(Tour.ForTests.run(), "leave", false)
			FW.SetMode("compact")
			AssertEq(env.db.tourSilenced.farm, true, "silencing farm sets tourSilenced.farm")
			env.clearTimers()
			f:Hide()
			f:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run(), nil, "silencing farm silences farmCompact auto-start")
		end)
		FW.TourZones = origZones
		FW.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Tour first open: blocked auto-start retries after combat, welcome, dialog, and other tour end", function()
	WithEnv(function(env)
		local origFarm = Tour.Get("farm", "_")
		local origDeals = Tour.Get("deals", "_")
		local origFarmSteps, origDealsSteps = origFarm.steps, origDeals.steps
		local ok, err = pcall(function()
			-- 1. Combat block
			local w1, z1 = MakeZoneWindow("farm", "_")
			origFarm.steps = { { at = function() return z1 end, title = origFarmSteps[1].title, text = origFarmSteps[1].text } }
			env.setCombat(true)
			w1:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run(), nil, "does not start in combat")
			env.setCombat(false)
			Tour.OnBlockEnded()
			local delays = env.pendingDelays()
			AssertEq(delays[1], 0.3, "retry after combat uses OPEN_DELAY")
			AssertEq(Tour.ForTests.run(), nil, "does not start before delay elapses")
			env.flush(0.35)
			AssertTrue(Tour.ForTests.run() ~= nil, "starts once combat ends and delay elapses")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			w1:Hide()

			-- 2. Welcome unfinished at login (reopened widget must not start over welcome)
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			env.db.welcomeStatus = nil
			env.setWelcomeShown(true)
			env.clearTimers()
			w1:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run(), nil, "reopened widget does not start over welcome")
			env.db.welcomeStatus = { state = "done" }
			env.setWelcomeShown(false)
			Tour.OnBlockEnded()
			env.flush(0.35)
			AssertTrue(Tour.ForTests.run() ~= nil, "starts after welcome closes")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			w1:Hide()

			-- 3. Dialog block
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			env.setDialogShown(true)
			env.clearTimers()
			w1:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run(), nil, "does not start over dialog")
			env.setDialogShown(false)
			Tour.OnBlockEnded()
			env.flush(0.35)
			AssertTrue(Tour.ForTests.run() ~= nil, "starts after dialog closes")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			w1:Hide()

			-- 4. Another tour running -> waits until it ends, never starts over it
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			env.clearTimers()
			local w2, z2 = MakeZoneWindow("deals", "_")
			origDeals.steps = { { at = function() return z2 end, title = origDealsSteps[1].title, text = origDealsSteps[1].text } }
			w1:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run().key, "farm", "first tour runs")
			w2:Show()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run().key, "farm", "second tour does not start over first")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			-- Teardown called OnBlockEnded(), scheduling deals after OPEN_DELAY
			AssertEq(Tour.ForTests.run(), nil, "second tour waits for delay after first ends")
			env.flush(0.35)
			AssertTrue(Tour.ForTests.run() ~= nil, "second tour starts after first ends")
			AssertEq(Tour.ForTests.run().key, "deals", "second tour is deals")
			Tour.Finish(Tour.ForTests.run(), "done", false)
			w2:Hide()
			w1:Hide()

			-- 5. Closed while blocked -> never starts when block ends
			env.db.tourSeen = {}
			env.db.tourSilenced = {}
			env.setCombat(true)
			env.clearTimers()
			w1:Show()
			env.flush(0.35)
			w1:Hide()
			env.setCombat(false)
			Tour.OnBlockEnded()
			env.flush(0.35)
			AssertEq(Tour.ForTests.run(), nil, "hidden window does not start after block ends")
		end)
		origFarm.steps, origDeals.steps = origFarmSteps, origDealsSteps
		if not ok then
			error(err, 0)
		end
	end)
end)

end
