local Agio = _G.Agio or {}
_G.Agio = Agio

-- Automatic capture run (Agio_QA, development only). One click of the player (the "Capture all" button of the QA window)
-- runs every catalog test in the three looks (the reference colour of each skin, each with its navigation: noche with
-- the tabs, obsidiana with the side bar, jade with the icon rail) in one language: Spanish, the longest texts, unless the
-- viewer asks for English. For each capture: the language is set, the test runs
-- and the layout settles, the metadata of the state is recorded
-- in AgioQADB.captures, the QA window is hidden (the test stays on screen), Screenshot() is called and the run waits for
-- SCREENSHOT_SUCCEEDED, SCREENSHOT_FAILED or a timeout, then the QA window is shown again. The client writes the
-- SavedVariables at the reload that "Save and reload" asks for.
--
-- The language (uiLanguage), the navigation (uiNavigation) and the variation (uiVariation) are the player's preferences:
-- the run restores them at the end. An interrupted run (a reload or a logout in the middle) restores them at the next
-- load (Capture.Recover).
--
-- Each Screenshot() is taken with the identification frame on screen (Core/CaptureFrame.lua, issue #98): the frame is shown
-- one frame before the call and hidden when the client answers.
--
-- Saved data (AgioQADB, the SavedVariables of this addon):
--   captures = { run, request? (the code of a StartCode run, without spaces), state = "running"|"done"|"aborted"|"interrupted", screen = { w, h }, uiScale, effectiveScale, pixelScale,
--                format, skins, total, okCount, original = { lang, nav, variation, format }, items = { { index, seq, testId, title,
--                skin, lang, t, status, shot, ok, reason?, rect? = { left, bottom, width, height } (physical pixels, origin
--                bottom-left), code?, frame? = { outer = rect, inner = rect } (the identification frame, when it was shown) } } }
--   index is the test's number in the catalog; seq is the capture's number in the run (1-based, the value the frame's code
--   carries); code is the 16-bit code value (CaptureFrame.Code(seq)); title is the test's name in the capture's language.
local QA = Agio.QA or {}
Agio.QA = QA

local Capture = QA.Capture or {}
QA.Capture = Capture

local LOG = "qa"
-- The skin every capture is taken in: the Agio skin, the only one.
local SKIN = "agio"
local NAVS = { "tabs", "side", "rail" }
local FORMAT = "png"
local SETTLE_S = 0.6 -- the layout settles after the test is shown
local NEXT_S = 0.2 -- the pause between two captures
local SHOT_TIMEOUT_S = 5 -- the longest wait for SCREENSHOT_SUCCEEDED or SCREENSHOT_FAILED

local job = nil -- the run in progress (nil when none)
-- The QA window's "Colores planos" switch: a session value, on by default, never saved (issue #227).
local sessionFlat = true

local function Now()
	return (_G.GetTime and _G.GetTime()) or 0
end

local function Wall()
	return (_G.time and _G.time()) or 0
end

--- Runs fn after delay seconds (a frame timer), through SafeCall so an error is logged.
local function After(delay, fn)
	local function Run()
		if not Agio.SafeCall("qa", "capture.timer", fn) then
			Capture.Abort("timer")
		end
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(delay, Run)
	else
		Run()
	end
end

local function Toast(key, kind, ...)
	if Agio.Kit and Agio.Kit.Notify then
		Agio.Kit.Notify(QA.Text(key, ...), kind, 6)
	end
end

--- The rect of a frame in physical pixels, origin bottom-left. GetLeft, GetBottom, GetWidth and GetHeight are all in the
--- frame's own units (its effective scale), so all four take the frame's pixel scale: a QA window scaled to the prototype's
--- 100 % (Prototype.Fit) has a scale other than UIParent's. nil when the frame is not laid out.
---@return table|nil
local function RectOf(frame)
	if not (frame and frame.GetLeft) then
		return nil
	end
	local left, bottom = frame:GetLeft(), frame:GetBottom()
	local width, height = frame:GetWidth(), frame:GetHeight()
	if not (left and bottom and width and height) then
		return nil
	end
	local Frame = QA.CaptureFrame
	local pixels = Frame.PixelScale(frame:GetEffectiveScale())
	return {
		left = left * pixels,
		bottom = bottom * pixels,
		width = width * pixels,
		height = height * pixels,
	}
end

Capture.RectOf = RectOf

--- Reads the rect of the frame a capture frames and hands it to done. A frame that has no rect yet (GetLeft answers nil
--- right after its scale is set, before the layout) is read again one frame later; done then runs from that timer. A nil
--- frame (nothing to frame) is done at once with nil.
---@param frame table|nil
---@param done fun(rect: table|nil)
local function ReadRect(frame, done)
	local rect = RectOf(frame)
	if rect or frame == nil then
		done(rect)
		return
	end
	After(0, function()
		done(RectOf(frame))
	end)
end

Capture.ReadRect = ReadRect

--- Logs a warn when a test that registered a subject (a toast or a modal) is framed on the whole screen because its rect
--- was never read. Returns true when it warned.
---@param item table
---@return boolean
function Capture.WarnWholeScreen(item)
	if not (item.subjectRegistered and item.rect == nil) then
		return false
	end
	Agio.Log("warn", LOG, "capture.whole_screen", "The test's toast or modal has no rect: its frame encloses the whole screen", {
		index = item.index,
		seq = item.seq,
		test = item.testId,
	})
	return true
end

local function CurrentVariation()
	return (Agio.Theme and Agio.Theme.Variation and Agio.Theme.Variation()) or "noche"
end

--- The three looks of a run, paired in order: the reference colour of each skin (Agio.ThemeData.skinOrder and skins[skin].reference)
--- with the tabs, the side bar and the icon rail. A look is one skin, so each navigation is shown with one colour only.
local function Looks()
	local data = Agio.ThemeData
	local looks = {}
	for i, skin in ipairs(data.skinOrder) do
		looks[#looks + 1] = { variation = data.skins[skin].reference, nav = NAVS[i] }
	end
	return looks
end

--- The language of a run: English when asked for it, Spanish otherwise (Spanish has the longest texts, so it shows the most).
---@param lang string|nil
---@return string
local function RunLang(lang)
	if lang == "en" then
		return "en"
	end
	return "es"
end

--- The captures of a run in order: every catalog test in each of the three looks, in one language. The look does not depend on
--- the player's variation or navigation, which are restored at the end. seq is the capture's number in the run.
---@param lang string|nil "en" for English, anything else for Spanish
---@param flat boolean|nil true (the default) for the flat colours of the palette (issue #227), false for the look's own colours
---@return table[] plan
local function Plan(lang, flat)
	local plan = {}
	local language = RunLang(lang)
	for _, look in ipairs(Looks()) do
		for index, test in ipairs(QA.Catalog) do
			plan[#plan + 1] = {
				index = index,
				seq = #plan + 1,
				testId = test.id,
				skin = SKIN,
				variation = look.variation,
				nav = look.nav,
				lang = language,
				flat = flat ~= false,
			}
		end
	end
	return plan
end

--- The captures a code names (Core/CaptureCode.lua), as a plan. nil, the string key of the error and its detail when it is wrong.
---@param text string
---@return table[]|nil plan
---@return string|nil errorKey
---@return string|nil detail
local function PlanCode(text, flat)
	local plan, errorKey, detail = QA.CaptureCode.Decode(text)
	if not plan then
		return nil, errorKey, detail
	end
	for i = 1, #plan do
		plan[i].seq = i
		plan[i].skin = SKIN
		plan[i].flat = flat ~= false
	end
	return plan
end

--- The name of a test in the current language (the qa string of its name, with its format arguments).
local function TitleOf(index, testId)
	local test = QA.Catalog[index]
	if not test then
		return testId
	end
	return QA.Text(test.name, unpack(test.nameArgs or {}))
end

--- The label written in the frame's header: capture number, test id, variation, navigation, language, screen size and
--- UI scale.
local function FrameLabel(item, captures)
	local screen = captures.screen or { w = 0, h = 0 }
	return string.format("#%03d/%d · %s · %s · %s/%s · %s · %dx%d · %.2f", item.seq, captures.total, item.testId,
		item.title, tostring(item.variation or item.skin), tostring(item.nav or ""), item.lang, screen.w, screen.h,
		captures.uiScale or 0)
end

--- Shows the identification frame of the capture around its window (or the screen when no window is framed) and records
--- its code and rects in the item. Returns false when the frame is not shown, and the item then has no frame.
local function ShowFrame(item, captures)
	local Frame = QA.CaptureFrame
	local code = Frame.Code(item.seq)
	Capture.WarnWholeScreen(item)
	local subject = item.rect or Frame.ScreenSubject()
	if not (code and subject) then
		Agio.Log("warn", LOG, "capture.frame_skipped", "No identification frame for the capture", {
			index = item.index,
			seq = item.seq,
		})
		return false
	end
	local geometry = Frame.Geometry(subject)
	if not Frame.Show(geometry, FrameLabel(item, captures), code) then
		Agio.Log("warn", LOG, "capture.frame_refused", "The identification frame could not be shown", { seq = item.seq })
		return false
	end
	item.code = code
	item.frame = { outer = geometry.outer, inner = geometry.inner }
	return true
end

local function EnsureLang(lang)
	if lang ~= nil and Agio.Config.Get("uiLanguage") ~= lang then
		Agio.Config.Set("uiLanguage", lang)
	end
end

local function EnsureNav(nav)
	if nav ~= nil and Agio.Config.Get("uiNavigation") ~= nav then
		Agio.Config.Set("uiNavigation", nav)
	end
end

local function EnsureVariation(variation)
	if variation ~= nil and Agio.Config.Get("uiVariation") ~= variation then
		Agio.Config.Set("uiVariation", variation)
	end
end

--- The player's settings a run changes, saved to restore them.
local function PlayerSettings()
	return {
		lang = Agio.Config.Get("uiLanguage"),
		nav = Agio.Config.Get("uiNavigation"),
		variation = Agio.Config.Get("uiVariation"),
		format = _G.GetCVar and _G.GetCVar("screenshotFormat") or nil,
	}
end

--- Puts back the language, the navigation, the variation and the screenshot format the player had. Each setting is restored under pcall:
--- a failure on one is logged and does not stop the others.
local function Restore(orig)
	if not orig then
		return
	end
	if orig.lang ~= nil and Agio.Config.Get("uiLanguage") ~= orig.lang then
		local ok, err = pcall(Agio.Config.Set, "uiLanguage", orig.lang)
		if not ok then
			Agio.Log("error", LOG, "capture.restore_failed", "The QA capture could not restore the language", {
				error = tostring(err),
			})
		end
	end
	if orig.nav ~= nil and Agio.Config.Get("uiNavigation") ~= orig.nav then
		local ok, err = pcall(Agio.Config.Set, "uiNavigation", orig.nav)
		if not ok then
			Agio.Log("error", LOG, "capture.restore_failed", "The QA capture could not restore the navigation", {
				error = tostring(err),
			})
		end
	end
	if orig.variation ~= nil and Agio.Config.Get("uiVariation") ~= orig.variation then
		local ok, err = pcall(Agio.Config.Set, "uiVariation", orig.variation)
		if not ok then
			Agio.Log("error", LOG, "capture.restore_failed", "The QA capture could not restore the variation", {
				error = tostring(err),
			})
		end
	end
	if orig.format and _G.SetCVar then
		Agio.SafeCall("qa", "capture.cvar", _G.SetCVar, "screenshotFormat", orig.format)
	end
end

--- The redesign capture matrix: every navigation (tabs, side, rail) in one language, in that order. A visitor error
--- stops the walk with a log; the caller restores the navigation and language in its finally path (Restore).
---@param visit fun(nav: string, lang: string)
---@param lang string|nil "en" for English, anything else for Spanish
function Capture.RedesignMatrix(visit, lang)
	if type(visit) ~= "function" then
		Agio.Log("error", LOG, "matrix.invalid", "The capture matrix needs a visitor function")
		return false
	end
	local started = Now()
	local count = 0
	local ok, err = pcall(function()
		local language = RunLang(lang)
		for i = 1, #NAVS do
			count = count + 1
			visit(NAVS[i], language)
		end
	end)
	if not ok then
		Agio.Log("error", LOG, "matrix.failed", "The capture matrix visitor failed", {
			steps = count,
			error = tostring(err),
		}, math.floor((Now() - started) * 1000 + 0.5))
		return false
	end
	Agio.Log("info", LOG, "matrix.end", "Capture matrix walked", { steps = count }, math.floor((Now() - started) * 1000 + 0.5))
	return true
end

local Next, Snap, Done, Finish

--- Finishes the run: restores the player's settings, tears the test down and shows the window with the result.
Finish = function(j, state)
	if job ~= j then
		return
	end
	job = nil
	QA.FlatColours.Restore()
	Restore(j.orig)
	QA.Dismiss()
	j.captures.state = state
	j.captures.restored = true
	j.captures.finishedAt = Wall()
	local durationMs = math.floor((Now() - j.started) * 1000 + 0.5)
	Agio.Log(state == "done" and "info" or "warn", LOG, "capture.end", "Capture run finished", {
		state = state,
		captures = #j.plan,
		taken = j.okCount,
	}, durationMs)
	if state == "aborted" then
		Toast("cap_aborted", "error")
	elseif j.okCount == #j.plan then
		Toast("cap_done", "success", j.okCount, #j.plan)
	else
		Toast("cap_done_partial", "warn", j.okCount, #j.plan)
	end
	if QA.Window and QA.Window.Show then
		QA.Window.Show()
	end
	QA.Refresh()
	if j.onEnd then
		Agio.SafeCall("qa", "capture.on_end", j.onEnd, state)
	end
end

--- Records the capture in flight and moves on. okShot tells whether Screenshot() reported success. The identification frame
--- goes away with the answer (or the timeout), whatever the answer was.
Done = function(j, okShot, reason)
	QA.CaptureFrame.Hide()
	local p = j.pending
	if not p then
		return
	end
	j.pending = nil
	local item = p.item
	-- shot: Screenshot() reported success, so a file exists for this item (ok also needs the state to be as planned).
	item.shot = okShot and true or false
	item.ok = okShot and p.setupOk and item.status ~= "error"
	item.reason = reason
	j.items[#j.items + 1] = item
	j.done = j.done + 1
	if item.ok then
		j.okCount = j.okCount + 1
		j.captures.okCount = j.okCount
	end
	Agio.Log(item.ok and "info" or "warn", LOG, "capture.item", item.ok and "Capture taken" or "Capture not taken", {
		index = item.index,
		testId = item.testId,
		skin = item.skin,
		lang = item.lang,
		status = item.status,
		reason = reason,
	}, math.floor((Now() - p.started) * 1000 + 0.5))
	-- The QA window comes back after every capture; the run does not depend on it.
	if QA.Window and QA.Window.Resume then
		QA.Window.Resume()
	end
	QA.Refresh()
	-- The very first Screenshot() call failed: the client does not take it from an addon, so the run stops here.
	if reason ~= "test_error" and not okShot and j.okCount == 0 and j.shotTries == 1 then
		Finish(j, "aborted")
		return
	end
	After(NEXT_S, function()
		Next(j)
	end)
end

--- Draws the identification frame of one planned state (around its window, or its toast or modal, or the screen) and asks
--- for the screenshot one frame later. The run then waits for the event.
local function Draw(j, p, item)
	ShowFrame(item, j.captures)
	-- Only the QA window is hidden: hiding it through its own OnHide would tear the test down.
	if QA.Window and QA.Window.Suspend then
		QA.Window.Suspend()
	end
	j.shotTries = j.shotTries + 1
	-- One frame after the frame is shown, so it is on screen when Screenshot() runs.
	After(0, function()
		if job ~= j or j.pending ~= p then
			return
		end
		local called = Agio.SafeCall("qa", "capture.screenshot", _G.Screenshot)
		if not called then
			Done(j, false, "error")
			return
		end
		After(SHOT_TIMEOUT_S, function()
			if job == j and j.pending == p then
				Done(j, false, "timeout")
			end
		end)
	end)
end

--- Takes the capture of one planned state: the rect of what is framed is read (one frame later when the layout has not
--- answered yet), the identification frame is drawn and Screenshot() is called one frame after it.
Snap = function(j, entry, setupOk, status)
	if job ~= j then
		return
	end
	local frame = QA.CaptureSubject and QA.CaptureSubject() or (QA.MainFrame and QA.MainFrame())
	local item = {
		index = entry.index,
		seq = entry.seq,
		testId = entry.testId,
		title = TitleOf(entry.index, entry.testId),
		skin = entry.skin,
		variation = entry.variation or CurrentVariation(),
		nav = entry.nav,
		lang = entry.lang,
		flat = entry.flat == true,
		t = Wall(),
		status = status,
		-- A test that registered a toast or a modal must be framed on that frame, never on the screen.
		subjectRegistered = (QA.SubjectRegistered and QA.SubjectRegistered()) == true,
	}
	local p = { item = item, setupOk = setupOk, started = Now() }
	j.pending = p
	if status == "error" then
		Done(j, false, "test_error")
		return
	end
	Capture.ReadRect(frame, function(rect)
		if job ~= j or j.pending ~= p then
			return
		end
		item.rect = rect
		Draw(j, p, item)
	end)
end

--- The colours of one capture: the flat palette over its look when the capture is flat, the look's own colours otherwise.
--- Going to another look puts the previous one back first (Flat.Apply). False when the flat palette cannot be set.
---@param entry table
---@return boolean
local function ColoursFor(entry)
	if not entry.flat then
		QA.FlatColours.Restore()
		return true
	end
	return QA.FlatColours.Apply(entry.variation)
end

--- Moves to the next planned state, or finishes the run.
Next = function(j)
	if job ~= j then
		return
	end
	j.next = j.next + 1
	if j.next > #j.plan then
		Finish(j, "done")
		return
	end
	local entry = j.plan[j.next]
	local setupOk = true
	EnsureVariation(entry.variation)
	EnsureNav(entry.nav)
	EnsureLang(entry.lang)
	if not ColoursFor(entry) then
		-- A flat capture never runs on the look's colours: the run stops and says why.
		Agio.Log("error", LOG, "capture.flat_refused", "The flat colours could not be set: the run stops", { seq = entry.seq, variation = entry.variation })
		Finish(j, "aborted")
		return
	end
	QA.RunTest(entry.index)
	local status = QA.active.status
	After(SETTLE_S, function()
		Snap(j, entry, setupOk, status)
	end)
end

--- The Screenshot() answer. The event carries no data: the one capture in flight takes it.
---@param event string SCREENSHOT_SUCCEEDED or SCREENSHOT_FAILED
function Capture.OnShotEvent(event)
	local j = job
	if not j or not j.pending then
		return
	end
	local ok = Agio.SafeCall("qa", "capture.shot_event", function()
		if event == "SCREENSHOT_SUCCEEDED" then
			Done(j, true, nil)
		else
			Done(j, false, "failed")
		end
	end)
	if not ok then
		Capture.Abort("shot_event")
	end
end

--- Ends the run in progress after an error, with the flat colours put back. Without a run it only puts the colours back.
---@param where string where the error happened (for the log)
function Capture.Abort(where)
	QA.FlatColours.Restore()
	if job then
		Agio.Log("error", LOG, "capture.error_abort", "The capture run stopped after an error", { where = where })
		Finish(job, "aborted")
	end
end

--- The "Colores planos" switch of the QA window (issue #227). A session value: it is not saved.
---@return boolean
function Capture.Flat()
	return sessionFlat
end

---@param on boolean
function Capture.SetFlat(on)
	sessionFlat = on == true
end

local events = nil
if _G.CreateFrame then
	events = CreateFrame("Frame", "AgioQACaptureEvents")
	events:RegisterEvent("SCREENSHOT_SUCCEEDED")
	events:RegisterEvent("SCREENSHOT_FAILED")
	events:SetScript("OnEvent", function(_, event)
		Capture.OnShotEvent(event)
	end)
end

--- True while a run is in progress.
function Capture.Running()
	return job ~= nil
end

--- True when the last run left its data to save (finished, stopped by the player or aborted, not yet reloaded).
function Capture.HasResult()
	local c = _G.AgioQADB and _G.AgioQADB.captures
	return job == nil and c ~= nil and (c.state == "done" or c.state == "aborted" or c.state == "stopped")
end

--- The one-line status of the run for the QA window.
---@return string
function Capture.Line()
	if job then
		local entry = job.plan[job.next] or job.plan[#job.plan]
		if entry.nav then
			local navLabel = Agio.Strings and Agio.Strings.T and Agio.Strings.T("theme", "look_nav_" .. tostring(entry.nav))
				or tostring(entry.nav)
			return QA.Text("cap_progress_nav", job.done, #job.plan, tostring(entry.variation or entry.skin), navLabel, entry.lang)
		end
		return QA.Text("cap_progress", job.done, #job.plan, entry.skin, entry.lang)
	end
	local c = _G.AgioQADB and _G.AgioQADB.captures
	if c and c.state == "done" then
		return QA.Text("cap_done_line", c.okCount or 0, c.total or 0)
	elseif c and c.state == "aborted" then
		return QA.Text("cap_aborted")
	elseif c and c.state == "stopped" then
		return QA.Text("cap_stopped_line", c.okCount or 0, c.total or 0)
	elseif c and c.state == "interrupted" then
		return QA.Text("cap_interrupted")
	end
	return QA.Text("cap_hint")
end

local BeginJob

--- Starts a run of the plan that build returns.
---@param build fun(): table[]
---@param request string|nil the code the plan comes from
---@return boolean started
local function StartPlan(build, request)
	if job then
		Toast("cap_running", "warn")
		return false
	end
	if not (Agio.Config and Agio.Config.Get and Agio.Config.Set and Agio.Theme and Agio.Theme.Variation) then
		Agio.Log("error", LOG, "capture.unavailable", "The configuration or the skins are not available", {})
		return false
	end
	if type(QA.Catalog) ~= "table" or #QA.Catalog == 0 then
		Toast("cap_no_plan", "warn")
		return false
	end
	if type(_G.Screenshot) ~= "function" then
		Agio.Log("error", LOG, "capture.no_screenshot", "Screenshot is not available in this client", {})
		Toast("cap_aborted", "error")
		return false
	end

	-- The run shows the final state of every screen: the suppression is held while it runs, and follows the tester after it.
	QA.HoldMotion(true)
	local started = BeginJob(build(), { SKIN }, PlayerSettings(), request)
	QA.SyncMotion()
	return started
end

--- Starts the run of the three looks, every catalog test in one language. Called by the window's "Capture all" button (Spanish)
--- and by a viewer request (its lang: "en" for English, Spanish otherwise).
---@param lang string|nil
---@param flat boolean|nil true (the default) for the flat colours (issue #227), false for the look's own colours
---@return boolean started
function Capture.Start(lang, flat)
	return StartPlan(function()
		return Plan(lang, flat)
	end)
end

--- Runs fn(state) once, when the run in progress ends by itself. A run the player stops never calls it.
---@param fn fun(state: string)
function Capture.OnEnd(fn)
	if job then
		job.onEnd = fn
	end
end

--- Starts the run of the captures a code names. Called by the window's "Capture code" button (one click of the player).
---@param text string
---@param flat boolean|nil true (the default) for the flat colours, false for the look's own colours
---@return boolean started
function Capture.StartCode(text, flat)
	local plan, errorKey, detail = PlanCode(text, flat)
	if not plan then
		Agio.Log("warn", LOG, "capture.code_refused", "The capture code is not valid", { reason = errorKey, detail = detail })
		Toast(errorKey, "warn", detail)
		return false
	end
	return StartPlan(function()
		return plan
	end, (text:gsub("%s+", "")))
end

BeginJob = function(plan, skins, orig, request)
	if _G.SetCVar then
		Agio.SafeCall("qa", "capture.cvar", _G.SetCVar, "screenshotFormat", FORMAT)
	end
	local format = (_G.GetCVar and _G.GetCVar("screenshotFormat")) or orig.format
	if format ~= FORMAT then
		Agio.Log("warn", LOG, "capture.format_refused", "The client kept another screenshot format", {
			wanted = FORMAT,
			format = tostring(format),
		})
		Toast("cap_format_refused", "warn")
	end
	local screenW, screenH = 0, 0
	if _G.GetPhysicalScreenSize then
		screenW, screenH = _G.GetPhysicalScreenSize()
	end
	local captures = {
		run = Wall(),
		request = request,
		state = "running",
		screen = { w = screenW, h = screenH },
		uiScale = _G.GetCVar and tonumber(_G.GetCVar("uiScale")) or nil,
		effectiveScale = _G.UIParent and _G.UIParent:GetEffectiveScale() or nil,
		pixelScale = QA.CaptureFrame.PixelScale(),
		-- Physical pixels per UI unit of the captured windows: 1 when each test draws them at 100 % (Core/Prototype.lua).
		unitPx = QA.Prototype.UnitPixels(),
		format = format,
		skins = skins,
		total = #plan,
		okCount = 0,
		original = orig,
		items = {},
	}
	_G.AgioQADB = _G.AgioQADB or {}
	_G.AgioQADB.captures = captures
	job = {
		plan = plan,
		next = 0,
		done = 0,
		okCount = 0,
		shotTries = 0,
		pending = nil,
		items = captures.items,
		captures = captures,
		orig = orig,
		started = Now(),
	}
	Agio.Log("info", LOG, "capture.start", "Capture run started", {
		captures = #plan,
		tests = #QA.Catalog,
		skins = #skins,
		format = format,
		screenW = screenW,
		screenH = screenH,
	})
	QA.Refresh()
	Next(job)
	return true
end

--- The plan of the redesign matrix: the current test in the three navigations, in one language, captured in the active
--- variation (D25).
---@param lang string|nil
---@return table[]|nil
local function PlanMatrix(lang, flat)
	local index = (QA.active and QA.active.index or 0)
	if index < 1 then
		index = 1
	end
	local test = QA.Catalog and QA.Catalog[index]
	if not test then
		return nil
	end
	local plan = {}
	local variation = CurrentVariation()
	local ok = Capture.RedesignMatrix(function(nav, language)
		plan[#plan + 1] = {
			index = index,
			seq = #plan + 1,
			testId = test.id,
			skin = SKIN,
			variation = variation,
			nav = nav,
			lang = language,
			flat = flat ~= false,
		}
	end, lang)
	if not ok then
		return nil
	end
	return plan
end

--- Starts the redesign capture matrix: the current test in the 3 navigations, in one language, waiting for the repaint between
--- captures and restoring the navigation and language at the end (even when a capture fails).
---@param lang string|nil "en" for English, anything else for Spanish
---@param flat boolean|nil true (the default) for the flat colours (issue #227), false for the look's own colours
---@return boolean started
function Capture.StartMatrix(lang, flat)
	if job then
		Toast("cap_running", "warn")
		return false
	end
	if not (Agio.Config and Agio.Config.Get and Agio.Config.Set and Agio.Theme and Agio.Theme.Variation) then
		Agio.Log("error", LOG, "capture.unavailable", "The configuration or the skins are not available", {})
		return false
	end
	if type(_G.Screenshot) ~= "function" then
		Agio.Log("error", LOG, "capture.no_screenshot", "Screenshot is not available in this client", {})
		Toast("cap_aborted", "error")
		return false
	end
	local plan = PlanMatrix(lang, flat)
	if not plan or #plan == 0 then
		Toast("cap_no_plan", "warn")
		return false
	end
	QA.HoldMotion(true)
	local started = BeginJob(plan, { SKIN }, PlayerSettings())
	QA.SyncMotion()
	return started
end

--- Stops the run in progress from the Stop button: the capture in flight is discarded, the identification frame is
--- hidden, the player's settings are restored, the test is torn down and the QA window shows the stopped result. The
--- pending timers of the run do nothing once the job is cleared. Returns false when no run is in progress.
---@return boolean stopped
function Capture.Stop()
	local j = job
	if not j then
		return false
	end
	job = nil
	QA.CaptureFrame.Hide()
	j.pending = nil
	QA.FlatColours.Restore()
	Restore(j.orig)
	j.captures.state = "stopped"
	j.captures.restored = true
	j.captures.finishedAt = Wall()
	local durationMs = math.floor((Now() - j.started) * 1000 + 0.5)
	Agio.Log("info", LOG, "capture.end", "Capture run finished", {
		state = "stopped",
		captures = #j.plan,
		taken = j.okCount,
	}, durationMs)
	QA.Dismiss()
	Toast("cap_stopped", "info", j.okCount, #j.plan)
	if QA.Window and QA.Window.Resume then
		QA.Window.Resume()
	end
	if QA.Window and QA.Window.Show then
		QA.Window.Show()
	end
	QA.Refresh()
	return true
end

--- Reloads the UI from the click: the client writes the SavedVariables with the captures.
---@return boolean reloaded
function Capture.SaveAndReload()
	if job then
		Toast("cap_running", "warn")
		return false
	end
	if type(_G.ReloadUI) ~= "function" then
		Toast("reload_unavailable", "warn")
		return false
	end
	local c = _G.AgioQADB and _G.AgioQADB.captures
	Agio.Log("info", LOG, "capture.save", "Saving the capture data and reloading", {
		items = c and #c.items or 0,
	})
	Toast("cap_saving", "info")
	_G.ReloadUI()
	return true
end

--- Restores the settings of a run that a reload or a logout interrupted. Runs once, when this addon loads.
---@return boolean recovered
function Capture.Recover()
	local c = _G.AgioQADB and _G.AgioQADB.captures
	if not (c and c.state == "running") then
		return false
	end
	if not (Agio.Config and Agio.Config.Get and Agio.Config.Set) then
		return false
	end
	Restore(c.original)
	c.state = "interrupted"
	c.restored = true
	Agio.Log("warn", LOG, "capture.recovered", "An interrupted capture run restored the settings", {
		items = #c.items,
		total = c.total or 0,
	})
	return true
end

Agio.SafeCall("qa", "capture.recover", Capture.Recover)

-- Offline tests only: the matrix walk, its plan and the settings restore, without a frame or a screenshot.
Capture.ForTests = {
	RedesignMatrix = Capture.RedesignMatrix,
	PlanMatrix = PlanMatrix,
	Plan = Plan,
	Looks = Looks,
	PlanCode = PlanCode,
	Restore = Restore,
}
