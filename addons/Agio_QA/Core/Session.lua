-- Agio QA tester (development build only, Agio.DEV_MODE): runs the catalog of tests (Core/Catalog.lua) one at a time.
-- A test opens one window or modal in one state. Its sample data is put in place with ctx.swap, which swaps a
-- reference of the real stores for a throwaway table; Teardown (Next, Previous, Re-run, Close, PLAYER_LOGOUT and the
-- skin reload) hides what the test opened and puts every real reference back. The real tables are never written with
-- sample data: a test that cannot be shown without the client says so with ctx.notice.
--
-- Every test shows the prototype's state, not the player's (Core/Prototype.lua): the windowLayout and the settings are swapped
-- for throwaway tables holding the defaults, and every window the test shows is laid out at its SIZES default at 100 %.
-- Teardown puts the geometry and the stores back; the player's saved state is never written during a test.
--
-- Saved state (the only saved thing of this addon, documented in the spec):
--   AgioDB.windowLayout.qa   { index = <current test>, open = <QA window open> }
--   AgioDB.windowLayout.qaWindow is the window geometry, kept by Theme.Window.
-- The tester's own state is read and written in the player's windowLayout even while a test swaps it (realLayout).
-- The state survives the reload of the skin: after /reload the window opens on the same test.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local LOG = "qa"
local STATE_KEY = "qa"

--- The catalog of tests, filled by Core/Catalog.lua. Each entry: { id, name (a qa string key), run = fun(ctx) }.
QA.Catalog = QA.Catalog or {}

--- The state the window shows: the index of the current test (0 = none), the status and its message.
QA.active = QA.active or { index = 0, status = "idle", message = "" }
local active = QA.active

local stash = {} -- { owner, key, orig } in the order they were swapped
local frames = {} -- the windows the current test opened (hidden at Teardown)
local closers = {} -- functions a test registers to run at Teardown (for example closing a modal)
local restored = {} -- functions a test registers to run at Teardown after the real references are back (a view rebuilds)
local realLayout = nil -- the player's windowLayout while a test runs with a throwaway one (the tester's state lives there)

---@param key string
---@return string
function QA.Text(key, ...)
	return Agio.Strings.T("qa", key, ...)
end

---@return integer
function QA.Count()
	return #QA.Catalog
end

--- Swaps owner[key] for value until Teardown. The real reference is kept and put back, as it was.
local function Swap(owner, key, value)
	stash[#stash + 1] = { owner = owner, key = key, orig = owner[key] }
	owner[key] = value
end

--- Puts back every reference swapped by the current test, in reverse order.
function QA.Restore()
	for i = #stash, 1, -1 do
		local s = stash[i]
		s.owner[s.key] = s.orig
	end
	stash = {}
end

--- Drops the browse index: the names it keeps were read in the language and with the item data of the moment it was built.
local function ForgetNameCaches()
	local browse = Agio.MODULES and Agio.MODULES.BrowseIndex
	if browse and browse.Invalidate then
		browse.Invalidate("qa")
	end
end

--- Closes the overlays that are not a window of the test: an open message modal, an open dialog and the visible toasts.
--- A test is validated alone: an overlay left by the player or by an earlier test must never appear above its window.
local function CloseOverlays()
	local Kit = Agio.Kit
	if Kit then
		if type(Kit.CloseOpenModal) == "function" then
			Agio.SafeCall("qa", "overlay.modal", Kit.CloseOpenModal, "qa")
		end
		if type(Kit.ClearToasts) == "function" then
			Agio.SafeCall("qa", "overlay.toasts", Kit.ClearToasts)
		end
	end
	local Dialog = Agio.Theme and Agio.Theme.Dialog
	if Dialog and type(Dialog.CloseActive) == "function" then
		Agio.SafeCall("qa", "overlay.dialog", Dialog.CloseActive)
	end
end

--- Hides the windows the current test opened, runs its closers, puts the real references back, closes any overlay
--- left open and then runs the restored functions (a view that drew sample data draws its list again from the real stores).
function QA.Teardown()
	active.mainFrame = nil
	active.subject = nil
	-- The geometry first: a closer that changes a window (the farm widget's mode) then reads the player's size, not the test's.
	QA.Prototype.Restore()
	for i = #closers, 1, -1 do
		Agio.SafeCall("qa", "test.close", closers[i])
	end
	closers = {}
	for i = #frames, 1, -1 do
		local f = frames[i]
		if f and f.IsShown and f:IsShown() then
			Agio.SafeCall("qa", "frame.hide", f.Hide, f)
		end
	end
	frames = {}
	QA.Restore()
	ForgetNameCaches()
	realLayout = nil
	CloseOverlays()
	local after = restored
	restored = {}
	for i = #after, 1, -1 do
		Agio.SafeCall("qa", "test.restored", after[i])
	end
end

--- The context a test runs with: the only way a test touches the window, the stores and the sample data.
local function NewContext()
	local ctx = { status = "shown", message = nil }

	--- Swaps a store reference for a throwaway value until Teardown.
	function ctx.swap(owner, key, value)
		Swap(owner, key, value)
	end

	--- The text of a qa string key (the texts of the test's own modals and toasts).
	function ctx.text(key, ...)
		return QA.Text(key, ...)
	end

	--- Runs fn at Teardown (closes a modal the test opened, for example).
	function ctx.onClose(fn)
		closers[#closers + 1] = fn
	end

	--- Runs fn at Teardown once the real references are back (a view clears its sample selection and draws its list again).
	function ctx.onRestored(fn)
		restored[#restored + 1] = fn
	end

	--- Marks the test as partial: the state cannot be shown here (it needs the client or a setting), and says why.
	function ctx.notice(key, ...)
		ctx.status = "notice"
		ctx.message = QA.Text(key, ...)
	end

	--- Sets the frame the capture frames when the test has no main window: a toast or a modal. The purple frame
	--- encloses that frame alone, not the whole screen.
	function ctx.subject(frame)
		-- A frame of the client is userdata, not a table: any frame the test passes is the subject (nil is not).
		if frame ~= nil then
			active.subject = frame
			QA.Prototype.Fit(frame)
		end
	end

	--- Shows the window named frameName (a global frame of the addon). openFn opens it when it is hidden and returns the
	--- frame it built (a window that is not a global, in a stub, is found through that return). The window is hidden at
	--- Teardown only when this test opened it: a window the player had open stays as it was.
	function ctx.open(frameName, openFn)
		local f = _G[frameName]
		if f and f:IsShown() then
			QA.Prototype.Fit(f)
			-- A window the player already had open is the test's main window too (the capture frames it alone). It is not
			-- added to frames, so Teardown leaves it shown as the player had it.
			if not active.mainFrame then
				active.mainFrame = f
			end
			return f
		end
		local opened = nil
		if openFn then
			local ok = Agio.SafeCall("qa", "test.open", function()
				opened = openFn()
			end)
			if not ok then
				active.status = "error"
			end
		end
		f = opened or _G[frameName]
		if f and f:IsShown() then
			frames[#frames + 1] = f
			QA.Prototype.Fit(f)
			-- The first window a test opens is its main window (the one a capture is cropped to).
			if not active.mainFrame then
				active.mainFrame = f
			end
		end
		return f
	end

	return ctx
end

--- Runs the test at index: tears the previous one down first. Errors are logged by Agio.SafeCall and shown as the status.
---@param index integer
---@return boolean ok false when the test raised an error
function QA.RunTest(index)
	-- The tester shows the final state of every screen: the session suppresses the animations before anything else runs.
	QA.HoldMotion(true)
	local test = QA.Catalog[index]
	if not test then
		Agio.Log("warn", LOG, "test.missing", "QA test index out of range", { index = index, count = #QA.Catalog })
		return false
	end
	local started = _G.GetTime and _G.GetTime() or 0
	QA.Teardown()
	active.index = index
	active.status = "running"
	active.message = ""
	active.test = test
	QA.SaveState()

	-- The sample items a test shows must not leave view days or request marks in the real saved data: both live in
	-- throwaway tables until Teardown puts the real ones back.
	if Agio.db then
		Swap(Agio.db, "viewedDays", {})
		Swap(Agio.db, "historyRequested", {})
	end
	-- The windows show the prototype's state: an empty windowLayout and the settings at their defaults (Core/Prototype.lua).
	-- The tester's own state stays in the player's windowLayout (realLayout), written by QA.SaveState.
	if Agio.db then
		realLayout = Agio.db.windowLayout
		QA.Prototype.Enter(Swap)
	end
	-- The item names the addon reads (Agio.ItemInfo.Name and KnownName) answer the fixture names of the language shown, in
	-- every test: a sample item shows its fixture name (Fixtures.ItemNameOf), any other item the client's name. Teardown
	-- puts the real functions back.
	local info = Agio.ItemInfo
	local fixtures = QA.Fixtures
	if info and fixtures and fixtures.ItemNameOf then
		local realName, realKnown = info.Name, info.KnownName
		Swap(info, "Name", function(source)
			return fixtures.ItemNameOf(source) or realName(source)
		end)
		Swap(info, "KnownName", function(source)
			return fixtures.ItemNameOf(source) or realKnown(source)
		end)
	end
	-- The client's item functions answer the sample items from the fixtures, and never from the client (Core/ClientItems.lua);
	-- Teardown puts them back. The browse index is built again for this test's names.
	if QA.ClientItems then
		QA.ClientItems.Install(Swap)
	end
	-- The fixed capture clock (Core/ClientClock.lua): every date the sample data and the screens draw is the prototype's.
	if QA.ClientClock then
		QA.ClientClock.Install(Swap)
	end
	ForgetNameCaches()
	local ctx = NewContext()
	local ok = Agio.SafeCall("qa", "test.run", test.run, ctx)
	active.status = ok and ctx.status or "error"
	active.message = ok and (ctx.message or "") or ""
	local elapsed = ((_G.GetTime and _G.GetTime() or 0) - started) * 1000
	Agio.Log(ok and "info" or "error", LOG, "test.result", "QA test finished", {
		test = test.id,
		status = active.status,
	}, math.floor(elapsed + 0.5))
	QA.Refresh()
	return ok
end

--- The main window of the current test (the first window it opened and left shown), or nil (a toast or a notice has none).
---@return table|nil
function QA.MainFrame()
	local f = active.mainFrame
	if f and f.IsShown and f:IsShown() then
		return f
	end
	return nil
end

--- True when the running test registered a subject (a toast or a modal), shown or not.
---@return boolean
function QA.SubjectRegistered()
	return active.subject ~= nil
end

--- The frame the capture frames: an explicitly registered subject (a toast or a modal), else the main window.
---@return table|nil
function QA.CaptureSubject()
	local subject = active.subject
	if subject and subject.IsShown and subject:IsShown() then
		return subject
	end
	local f = QA.MainFrame()
	if f then
		return f
	end
	return nil
end

--- Walks the catalog: delta 1 is Next, -1 is Previous (it wraps around).
function QA.Step(delta)
	local count = #QA.Catalog
	if count == 0 then
		return
	end
	local index = 1
	if active.index > 0 then
		index = ((active.index - 1 + delta) % count) + 1
	end
	QA.RunTest(index)
end

--- Runs the current test again (the first one when none ran).
function QA.Rerun()
	QA.RunTest(active.index > 0 and active.index or 1)
end

--- The saved state of the tester (windowLayout.qa). Missing values read as nil. It is read from the player's store even
--- while a test runs with a throwaway windowLayout.
---@return table
function QA.LoadState()
	local layout = realLayout or (Agio.db and Agio.db.windowLayout)
	local st = type(layout) == "table" and layout[STATE_KEY] or nil
	return type(st) == "table" and st or {}
end

--- Saves the current index and, when given, whether the window is open. The player's store takes it, never a test's.
---@param open boolean|nil
function QA.SaveState(open)
	if not realLayout and not (Agio.Config and Agio.Config.SaveLayout) then
		return
	end
	local st = QA.LoadState()
	if active.index > 0 then
		st.index = active.index
	end
	if open ~= nil then
		st.open = open
	end
	if realLayout then
		realLayout[STATE_KEY] = st
	else
		Agio.Config.SaveLayout(STATE_KEY, st)
	end
end

--- Holds or releases the session suppression of the animations (Agio.Motion, never saved, never uiAnimationsEnabled) and of
--- the window transparency (Agio.Theme.SetOpaque, never saved, never uiTransparency): the captures show the final, opaque
--- windows. The player's settings return when the hold is released.
---@param on boolean
function QA.HoldMotion(on)
	if Agio.Motion and type(Agio.Motion.SetSuppressed) == "function" then
		Agio.Motion.SetSuppressed(on == true)
	end
	if Agio.Theme and type(Agio.Theme.SetOpaque) == "function" then
		Agio.Theme.SetOpaque(on == true)
	end
end

--- The suppression follows the tester: on while a test runs, a capture runs or the window is shown; off otherwise.
function QA.SyncMotion()
	local capturing = QA.Capture ~= nil and type(QA.Capture.Running) == "function" and QA.Capture.Running() == true
	local windowOpen = QA.Window ~= nil and type(QA.Window.IsShown) == "function" and QA.Window.IsShown() == true
	QA.HoldMotion(active.index > 0 or capturing or windowOpen)
end

--- Opens the window (the core loads this addon only in a development build). A fresh window runs the saved test, or the first one.
function QA.Open()
	QA.HoldMotion(true)
	if QA.Window then
		QA.Window.Show()
	end
	if active.index == 0 then
		local index = tonumber(QA.LoadState().index) or 1
		if index < 1 or index > #QA.Catalog then
			index = 1
		end
		QA.RunTest(index)
	end
	QA.SaveState(true)
	Agio.Log("info", LOG, "window.open", "QA tester opened", { index = active.index, tests = #QA.Catalog })
end

--- Tears the current test down and forgets it as running. Called by the window's OnHide too.
function QA.Dismiss()
	QA.Teardown()
	active.index = 0
	active.status = "idle"
	active.message = ""
	active.test = nil
	QA.SaveState(false)
	QA.SyncMotion()
	QA.Refresh()
end

--- Closes the test and the window: tears down, then hides the window (its OnHide calls QA.Dismiss again, harmlessly).
function QA.Close()
	QA.Dismiss()
	if QA.Window then
		QA.Window.Hide()
	end
end

--- Redraws the window from the state (no-op before the window is built).
function QA.Refresh()
	if QA.Window and QA.Window.Refresh then
		QA.Window.Refresh()
	end
end

-- The dev build's minimap menu opens the tester from its "QA" entry; the core loads this addon on demand.
if Agio.DevTools and type(Agio.DevTools.Register) == "function" then
	Agio.DevTools.Register("qa", function()
		QA.Open()
	end)
end

-- The logout puts the real references back, so the saved data never keeps a sample value.
if _G.CreateFrame then
	local logout = CreateFrame("Frame", "AgioQALogout")
	logout:RegisterEvent("PLAYER_LOGOUT")
	logout:SetScript("OnEvent", function()
		QA.Teardown()
	end)
end
