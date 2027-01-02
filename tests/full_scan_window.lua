-- Offline tests for the Full Scan in the Auction House window: the status shown in the window's bottom progress bar
-- (waiting, processing, writing, paused, the slow notice, hidden when idle), the window that stays usable while a scan
-- runs (no cover, tabs, R and searches), the button label, the finish notice of FULL_SCAN_FINISHED, the events the scanner
-- emits for done, empty, timeout and failed, the guards of AHFrame, and the passive capture of a replicate list another
-- addon requested (settle time, guards, source external) together with the busy and throttled refusals of our press.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/full_scan_window.lua"))()(Test, AssertEq, AssertTrue)

-- The Blizzard base of the window builds the NineSlice of its frames through the client's NineSliceUtil: the test
-- client has it (the same stub as the skin tests).
if _G.NineSliceUtil == nil then
	_G.NineSliceUtil = { ApplyLayoutByName = function() end }
end

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	-- The window and its footer geometry asserted here are the Agio look's: the tab row sits in the footer band.
	local FullScanStatus = Agio.UI.FullScanStatus
	local Scanner = Agio.AuctionScanner
	local Api = Agio.AH.Api
	local Gate = Agio.AH.Gate
	local AHFrame = Agio.UI.AHFrame
	assert(FullScanStatus and Scanner and Gate and AHFrame, "full scan: the status, the scanner and the window must be loaded first")

	-- The drawn length of a text in characters: the colour codes are not drawn, so they are not counted (the fake measure
	-- of the tests that set _G.__measure uses it).
	local function PlainLength(s)
		local plain = (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
		return #plain
	end

	-- A frame fake: records the arguments of every method it does not model, keeps text, shown state, scripts and
	-- the mouse flags. A visibility change runs the OnShow or OnHide script, as a frame does (the window's own
	-- session end and sync run from them). Unknown getters return nil, so the layout falls back to its measured defaults.
	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {}, _mouse = false, _wheel = false, _calls = {}, _points = {} }
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				-- Anchors and sizes are recorded (_points, _h) for the window layout checks (tests/window_edges.lua).
				if k == "SetPoint" then
					return function(self, ...)
						local args = { ... }
						self._calls[k] = args
						local point, rel, relPoint, x, y = args[1], args[2], args[3], args[4], args[5]
						if type(rel) == "number" then
							rel, relPoint, x, y = nil, nil, rel, relPoint
						end
						self._points[#self._points + 1] = { point, rel, relPoint or point, x or 0, y or 0 }
					end
				end
				if k == "ClearAllPoints" then
					return function(self)
						self._calls[k] = {}
						self._points = {}
					end
				end
				if k == "SetHeight" or k == "SetSize" then
					return function(self, ...)
						self._calls[k] = { ... }
						local args = { ... }
						self._h = k == "SetSize" and args[2] or args[1]
					end
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "CreateFontString" then
					-- A font string is a child of its frame here, so a test finds the gold text among the footer's children.
					return function(self)
						local fs = NewWidget("Texture", self)
						self._kids = self._kids or {}
						self._kids[#self._kids + 1] = fs
						return fs
					end
				end
				if k == "IsShown" or k == "IsVisible" then
					return function(self) return self._shown end
				end
				if k == "Show" then
					return function(self)
						local was = self._shown
						self._shown = true
						if not was and self._scripts.OnShow then
							self._scripts.OnShow(self)
						end
					end
				end
				if k == "Hide" then
					return function(self)
						local was = self._shown
						self._shown = false
						if was and self._scripts.OnHide then
							self._scripts.OnHide(self)
						end
					end
				end
				if k == "SetShown" then
					return function(self, v)
						if v then
							self:Show()
						else
							self:Hide()
						end
					end
				end
				if k == "SetText" then
					return function(self, v) self._text = tostring(v or "") end
				end
				if k == "GetText" then
					return function(self) return self._text end
				end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then
					return function(self, ev) return self._scripts[ev] end
				end
				-- A hooked script runs the handler it had, then the hook (the client's HookScript).
				if k == "HookScript" then
					return function(self, ev, fn)
						self._calls[k] = { ev, fn }
						local prev = self._scripts[ev]
						self._scripts[ev] = prev and function(...)
							prev(...)
							return fn(...)
						end or fn
					end
				end
				-- The client sends a disabled button its pointer events only when its motion runs while it is disabled.
				if k == "SetMotionScriptsWhileDisabled" then
					return function(self, on) self._motion = on == true end
				end
				if k == "EnableMouse" then
					return function(self, v) self._mouse = v == true end
				end
				if k == "EnableMouseWheel" then
					return function(self, v) self._wheel = v == true end
				end
				if k == "GetFrameLevel" then
					return function() return 1 end
				end
				if k == "GetWidth" then
					return function() return 1000 end
				end
				if k == "GetStringWidth" then
					return function(self) if _G.__measure then return PlainLength(self._text) * _G.__measure end return 120 end
				end
				return function(self, ...)
					self._calls[k] = { ... }
				end
			end,
		})
	end

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- Client fakes shared by the tests; every one is put back by the test that changes it.
	local now = 1000
	local function Locale(locale)
		_G.GetLocale = function() return locale end
	end

	-- The client stubs stay in place for the whole file and are put back at its end.
	local realCreateFrame, realGetTime, realGetLocale, realUIParent = _G.CreateFrame, _G.GetTime, _G.GetLocale, _G.UIParent
	local realNotify = Agio.Kit.Notify
	_G.CreateFrame = function(kind, _, parent)
		local w = NewWidget(kind, parent)
		if type(parent) == "table" then
			parent._kids = parent._kids or {}
			parent._kids[#parent._kids + 1] = w
		end
		return w
	end
	_G.GetTime = function() return now end
	Locale("enUS")

	-- The real window is built once (the overlay is one per window); its tab buttons are captured as they are created.
	_G.UIParent = NewWidget("Frame")
	local tabs = {}
	local realCreateTab = Agio.Theme.Button.CreateTab
	Agio.Theme.Button.CreateTab = function(parent, text, width, height, onClick, opts)
		local b = realCreateTab(parent, text, width, height, onClick, opts)
		tabs[text] = b
		return b
	end
	local win = AHFrame.BuildForTests()
	Agio.Theme.Button.CreateTab = realCreateTab
	_G.UIParent = realUIParent
	-- The login prewarm builds this window too: a build never shows it (only the Auction House opening does).
	AssertEq(win:IsShown(), false, "the AH frame is not shown after its build")
	-- The bottom progress bar of the window (the Full Scan status while a scan runs, else the search loading).
	local bar = win._loadingBar
	assert(win and bar and tabs["Sell"] and tabs["My Auctions"], "the AH window builds with the fake client")
	-- The Full Scan button has a fixed 136 px slot: the fake reports the width the window last gave it.
	-- Its enabled state is recorded here too (the fake does not model it).
	local scanBtn = win._fullScanBtn
	assert(scanBtn, "the window exposes its Full Scan button")
	scanBtn.GetWidth = function(self)
		local c = self._calls.SetWidth
		return c and c[1] or 136
	end
	scanBtn.Disable = function(self) self._isEnabled = false end
	scanBtn.Enable = function(self) self._isEnabled = true end
	scanBtn.IsEnabled = function(self) return self._isEnabled ~= false end
	-- The label the bar shows for the scanner's current status (the phase line of the status, slow notice included).
	local function BarLabel()
		local view = FullScanStatus.BarView(Scanner.GetFullScanStatus())
		return view and view.label or nil
	end
	-- The progress slot is always shown (except in browse mode): idle it reads the last scan's age with an empty track.
	local function IdleBarText()
		return Agio.Strings.T("ah", "footer_last_scan", Agio.Strings.T("ah", "browse_scan_never"))
	end
	local function BarShowsScan()
		return bar:IsShown() == true and bar._shownText ~= IdleBarText()
	end
	local TRACK_W, LABEL_W = 160, 420 - 160 - 8

	-- The toasts of the notices are captured; the real Kit is put back at the end of the file.
	local toasts = {}
	Agio.Kit.Notify = function(message, kind)
		toasts[#toasts + 1] = { message = message, kind = kind }
	end

	-- Every FULL_SCAN_FINISHED the scanner emits is collected here (the list is cleared before each scan test).
	-- While a DriveScan runs, every FULL_SCAN_STATE the scanner emits samples the bar: a bar that shows and hides inside one
	-- step (a refused request) is still seen. The listener does nothing while no DriveScan runs.
	local sampler = nil
	Agio.Events.On("FULL_SCAN_STATE", function()
		if sampler then
			sampler()
		end
	end)

	local finished = {}
	Agio.Events.On("FULL_SCAN_FINISHED", function(payload)
		finished[#finished + 1] = payload
	end)

	local function Clear(list)
		for i = #list, 1, -1 do
			list[i] = nil
		end
	end

	-- Records the arguments of one method of the bar (the bar is a real Kit progress bar).
	-- Every fitted label of the bar is recorded: the text it shows and the room it had (Kit SetLabelFitted, the label cut to it).
	local fits = { last = nil }
	do
		local realFit = bar.SetLabelFitted
		bar.SetLabelFitted = function(self, text, maxW)
			local shown, full = realFit(self, text, maxW)
			fits.last = { text = shown, full = full, room = maxW }
			return shown, full
		end
	end

	local function SpyBar(method)
		local spy = {}
		local orig = bar[method]
		bar[method] = function(self, ...)
			spy.args = { ... }
			return orig(self, ...)
		end
		return spy
	end

	Test("FullScan: the button label is always the plain Full Scan, in every status and language; no minutes, no percentage", function()
		for _, lang in ipairs({ "enUS", "esES" }) do
			Locale(lang)
			AssertEq(FullScanStatus.ButtonLabel(), "Full Scan", lang .. ": the label has no argument and is the plain one")
			AssertEq(FullScanStatus.ButtonLabel(), "Full Scan", lang .. ": the label again")
		end
		Locale("enUS")
	end)

	Test("FullScan: the button is locked while a scan runs and during its cooldown only", function()
		AssertEq(FullScanStatus.ButtonLocked(nil), false, "no status: enabled")
		AssertEq(FullScanStatus.ButtonLocked({ state = "idle", remainingCooldown = 0 }), false, "idle: enabled")
		AssertEq(FullScanStatus.ButtonLocked({ state = "waiting" }), true, "waiting: locked")
		AssertEq(FullScanStatus.ButtonLocked({ state = "processing" }), true, "processing: locked")
		AssertEq(FullScanStatus.ButtonLocked({ state = "writing" }), true, "writing: locked")
		AssertEq(FullScanStatus.ButtonLocked({ state = "paused" }), true, "paused: locked")
		AssertEq(FullScanStatus.ButtonLocked({ state = "idle", remainingCooldown = 1 }), true, "cooldown: locked")
	end)

	Test("FullScan: IsRunning is true only in a live scan phase, never in idle or its cooldown", function()
		AssertEq(FullScanStatus.IsRunning(nil), false, "no status")
		AssertEq(FullScanStatus.IsRunning({ state = "idle", remainingCooldown = 0 }), false, "idle")
		AssertEq(FullScanStatus.IsRunning({ state = "idle", remainingCooldown = 1 }), false, "cooldown is not a scan")
		AssertEq(FullScanStatus.IsRunning({ state = "waiting" }), true, "waiting")
		AssertEq(FullScanStatus.IsRunning({ state = "processing" }), true, "processing")
		AssertEq(FullScanStatus.IsRunning({ state = "writing" }), true, "writing")
		AssertEq(FullScanStatus.IsRunning({ state = "paused" }), true, "paused")
	end)

	Test("FullScan: the finish notice uses the right text and kind for each outcome", function()
		Clear(toasts)
		Locale("enUS")
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 12, durationSec = 3.2 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "empty", items = 0, durationSec = 0.1 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "timeout", items = 0, durationSec = 30 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "failed", items = 0, durationSec = 0 })
		AssertEq(#toasts, 4, "one notice per finished scan")
		AssertEq(toasts[1].message, "Full Scan finished: 12 items updated in 3s", "done text")
		AssertEq(toasts[1].kind, "success", "done is a success")
		AssertEq(toasts[2].message, "Full Scan finished: the server returned no auctions", "empty text")
		AssertEq(toasts[2].kind, "info", "empty is info")
		AssertEq(toasts[3].message, "Full Scan: no answer in 120 s. Try again later.", "timeout text")
		AssertEq(toasts[3].kind, "warn", "timeout is a warning")
		AssertEq(toasts[4].message, "The Full Scan could not be started", "failed text")
		AssertEq(toasts[4].kind, "error", "failed is an error")

		Clear(toasts)
		Locale("esES")
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 12, durationSec = 3.2 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "empty", items = 0, durationSec = 0 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "timeout", items = 0, durationSec = 30 })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "failed", items = 0, durationSec = 0 })
		AssertEq(toasts[1].message, "Full Scan terminado: 12 objetos actualizados en 3s", "done in Spanish")
		AssertEq(toasts[2].message, "Full Scan terminado: el servidor no devolvió subastas", "empty in Spanish")
		AssertEq(toasts[3].message, "Full Scan sin respuesta en 120 s. Inténtalo más tarde.", "timeout in Spanish")
		AssertEq(toasts[4].message, "No se pudo iniciar el Full Scan", "failed in Spanish")
		Locale("enUS")

		Clear(toasts)
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "unknown", items = 0, durationSec = 0 })
		AssertEq(#toasts, 0, "an unknown outcome shows no notice")
	end)

	-- The scanner's status is replaced by the test's, and each status is emitted as FULL_SCAN_STATE: the window follows
	-- it the way it does in the game (the refresh service publishes it, AHFrame syncs the bar and the button). The real
	-- getter comes back when fn returns.
	local function WithScanner(fn)
		local realStatus = Scanner.GetFullScanStatus
		local ok, err = pcall(fn, function(status)
			Scanner.GetFullScanStatus = function() return status end
			Agio.Events.Emit("FULL_SCAN_STATE", status)
		end)
		Scanner.GetFullScanStatus = realStatus
		if not ok then
			error(err, 0)
		end
	end

	local function Status(state, extra)
		local st = { state = state, progress = 0, total = 0, remainingCooldown = 0, startedAt = now, source = "own" }
		for k, v in pairs(extra or {}) do
			st[k] = v
		end
		return st
	end

	Test("Full Scan: no percentage in the bar or on the button in any phase of a scan", function()
		Locale("enUS")
		local phases = {
			Status("waiting"),
			Status("processing", { progress = 50, total = 200 }),
			Status("writing", { progress = 3, total = 4 }),
			Status("paused", { progress = 20, total = 40 }),
		}
		for _, st in ipairs(phases) do
			AssertEq(FullScanStatus.BarView(st).label:find("%", 1, true), nil, st.state .. ": the bar label has no percentage")
			AssertEq(FullScanStatus.ButtonLabel():find("%", 1, true), nil, st.state .. ": the button label has no percentage")
		end
		WithScanner(function(Show)
			Show(Status("processing", { progress = 1, total = 4 }))
			AssertEq(BarLabel(), "Processing auctions", "the bar names the phase only")
			AssertEq(fits.last.text:find("%", 1, true), nil, "the fitted bar label has no percentage")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "the window's button keeps the plain label while the scan runs")
			Show(Status("idle"))
		end)
	end)

	Test("Full Scan button: disabled while the scan runs and during the cooldown, labelled in minutes, enabled again when it ends", function()
		Locale("enUS")
		WithScanner(function(Show)
			Show(Status("waiting"))
			AssertEq(scanBtn._isEnabled, false, "disabled while the scan waits")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "the label stays plain while the scan runs")
			Show(Status("processing", { progress = 1, total = 2 }))
			AssertEq(scanBtn._isEnabled, false, "disabled while the scan processes")
			Show(Status("writing", { progress = 1, total = 2 }))
			AssertEq(scanBtn._isEnabled, false, "disabled while the scan writes")
			Show(Status("paused", { progress = 1, total = 2 }))
			AssertEq(scanBtn._isEnabled, false, "disabled while the scan is paused")
			Show(Status("idle", { remainingCooldown = 900 }))
			AssertEq(scanBtn._isEnabled, false, "disabled during the cooldown")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "900 s left: the label stays plain")
			Show(Status("idle", { remainingCooldown = 61 }))
			AssertEq(scanBtn._label:GetText(), "Full Scan", "61 s left: the label stays plain")
			Show(Status("idle", { remainingCooldown = 0 }))
			AssertEq(scanBtn._isEnabled, true, "enabled again once the cooldown has ended")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "with its normal label")
		end)
	end)

	Test("Full Scan button: the label in Spanish uses the same minutes", function()
		Locale("esES")
		WithScanner(function(Show)
			Show(Status("processing", { progress = 1, total = 2 }))
			AssertEq(scanBtn._label:GetText(), "Full Scan", "the scan label in Spanish")
			Show(Status("idle", { remainingCooldown = 120 }))
			AssertEq(scanBtn._label:GetText(), "Full Scan", "the cooldown label in Spanish")
			Show(Status("idle"))
			AssertEq(scanBtn._label:GetText(), "Full Scan", "the plain label in Spanish")
		end)
		Locale("enUS")
	end)

	Test("Full Scan button: keeps its fixed 136 px slot whatever its label, and cuts a label too long with an ellipsis", function()
		Locale("enUS")
		_G.__measure = 20
		local ok, err = pcall(function()
			WithScanner(function(Show)
				Show(Status("waiting"))
				AssertEq(scanBtn._calls.SetWidth[1], 136, "the long label keeps the fixed slot width")
				AssertTrue(scanBtn._label:GetText():sub(-3) == "…", "the long label is cut with an ellipsis")
				_G.__measure = 8
				Show(Status("idle"))
				AssertEq(scanBtn._calls.SetWidth[1], 136, "the plain label keeps the same fixed width")
				AssertEq(scanBtn._label:GetText(), "Full Scan", "the plain label fits in the slot")
			end)
		end)
		_G.__measure = nil
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan button: the cooldown ends with no event, the window re-reads it each second and enables the button at its end", function()
		Locale("enUS")
		local realStatus, realTimer = Scanner.GetFullScanStatus, _G.C_Timer
		local startNow = now
		local queued = {}
		_G.C_Timer = { After = function(sec, fn) queued[#queued + 1] = { sec = sec, fn = fn } end }
		local ends = now + 61
		Scanner.GetFullScanStatus = function()
			local rem = math.ceil(ends - now)
			return Status("idle", { remainingCooldown = rem > 0 and rem or 0 })
		end
		local ok, err = pcall(function()
			win:Show()
			-- Showing the window syncs the button once (its OnShow): the ticks it arms there are not this test's.
			queued = {}
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(scanBtn._isEnabled, false, "disabled at the start of the cooldown")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "61 s left: the label stays plain")
			local ticks = 0
			while #queued > 0 do
				local job = table.remove(queued, 1)
				AssertEq(job.sec, 1, "the window re-reads the cooldown each second")
				now = now + 1
				job.fn()
				ticks = ticks + 1
				AssertTrue(ticks <= 100, "the tick chain ends with the cooldown")
			end
			AssertEq(ticks, 61, "one re-read per second until the cooldown ends")
			AssertEq(scanBtn._isEnabled, true, "enabled once the cooldown has ended")
			AssertEq(scanBtn._label:GetText(), "Full Scan", "with its normal label")
		end)
		win:Hide()
		now = startNow
		Scanner.GetFullScanStatus = realStatus
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan button: a hidden window arms no tick, and showing it again re-reads the cooldown", function()
		Locale("enUS")
		local realStatus, realTimer = Scanner.GetFullScanStatus, _G.C_Timer
		local queued = {}
		_G.C_Timer = { After = function(sec, fn) queued[#queued + 1] = { sec = sec, fn = fn } end }
		Scanner.GetFullScanStatus = function() return Status("idle", { remainingCooldown = 300 }) end
		local ok, err = pcall(function()
			win:Hide()
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(#queued, 0, "a hidden window arms no tick")
			AssertEq(scanBtn._isEnabled, false, "the button is still disabled by the cooldown")
			win:Show()
			-- Showing the window syncs the button once (its OnShow) and arms a tick there: only the event's tick is counted.
			queued = {}
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(#queued, 1, "shown, the cooldown arms a tick")
			-- A tick that runs after the window hid does nothing.
			local before = scanBtn._label:GetText()
			win:Hide()
			table.remove(queued, 1).fn()
			AssertEq(#queued, 0, "the hidden window arms no further tick")
			AssertEq(scanBtn._label:GetText(), before, "the hidden window does not re-read the label")
		end)
		win:Hide()
		Scanner.GetFullScanStatus = realStatus
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan: no cover: the overlay module is gone, the window builds no shield and the TOC lists none", function()
		AssertEq(Agio.UI.FullScanOverlay, nil, "the overlay module is removed")
		local src = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertEq(src:find("FullScanOverlay", 1, true), nil, "the window builds no overlay")
		AssertEq(src:find("SetFullScanHold", 1, true), nil, "the window holds no query for the scan")
		local toc = ReadSource("Agio_AH/Agio_AH.toc")
		AssertEq(toc:find("FullScanOverlay", 1, true), nil, "the TOC lists no overlay file")
		AssertTrue(toc:find("FullScanStatus.lua", 1, true) ~= nil, "the TOC lists the status module")
	end)

	Test("Full Scan running: the window is not covered, a tab switch works and the scan does not refuse it", function()
		local Coordinator = Agio.MODULES.BuyCoordinator
		local calls, closes = 0, 0
		local realSetTab, realClose = Agio.Theme.SetTabActive, Coordinator.CloseAskModal
		Agio.Theme.SetTabActive = function(...)
			calls = calls + 1
			return realSetTab(...)
		end
		Coordinator.CloseAskModal = function(reason)
			if reason == "fullscan" then closes = closes + 1 end
			return realClose(reason)
		end
		local ok, err = pcall(function()
			WithScanner(function(Show)
				Show(Status("waiting"))
				AssertEq(bar:IsShown(), true, "the bar shows the scan")
				AssertEq(tabs["Sell"]:IsShown(), true, "the tabs stay on screen")
				tabs["Sell"]._scripts.OnClick(tabs["Sell"])
				AssertTrue(calls > 0, "the tab switches while the scan runs")
				Show(Status("processing", { progress = 1, total = 4 }))
				calls = 0
				tabs["My Auctions"]._scripts.OnClick(tabs["My Auctions"])
				AssertTrue(calls > 0, "a second switch works in the middle of the scan too")
				AssertEq(closes, 0, "the scan does not close an open Ask confirmation")
				Show(Status("idle"))
				AssertEq(bar:IsShown(), true, "idle keeps the bar shown")
				AssertEq(fits.last.text, IdleBarText(), "idle returns the bar to the last scan text")
			end)
			tabs["Buy"]._scripts.OnClick(tabs["Buy"])
		end)
		Agio.Theme.SetTabActive, Coordinator.CloseAskModal = realSetTab, realClose
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan running: R still asks the window for a refresh and the key is consumed", function()
		local realRequest = Agio.AH.Refresh.RequestRefresh
		local asked = {}
		Agio.AH.Refresh.RequestRefresh = function(source)
			asked[#asked + 1] = source
			return true
		end
		local ok, err = pcall(function()
			WithScanner(function(Show)
				Show(Status("waiting"))
				win._calls.SetPropagateKeyboardInput = nil
				win._scripts.OnKeyDown(win, "R")
				AssertEq(#asked, 1, "R asks for the refresh while the scan runs")
				AssertEq(win._calls.SetPropagateKeyboardInput[1], false, "R is consumed by the window")
				Show(Status("idle"))
			end)
		end)
		Agio.AH.Refresh.RequestRefresh = realRequest
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan running: a search and a browse go out at once, the gate holds nothing for the scan", function()
		local realReady, wasOpen, wasBusy = Api.IsMessageSystemReady, Gate.IsAHOpen(), Gate.IsBusy()
		local ok, err = pcall(function()
			Api.IsMessageSystemReady = function() return true end
			Gate.SetStateForTests(true, false)
			WithScanner(function(Show)
				Show(Status("waiting"))
				local okSearch, reasonSearch = Gate.CanSend("search")
				AssertEq(okSearch, true, "a search is sent while the scan waits")
				AssertEq(reasonSearch, nil, "no refusal for the search")
				AssertEq(Gate.CanSend("browse"), true, "a browse is sent while the scan waits")
				Show(Status("idle"))
			end)
		end)
		Api.IsMessageSystemReady = realReady
		Gate.SetStateForTests(wasOpen, wasBusy)
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan bar: waiting is indeterminate, processing shows the progress with no number, paused names the state, idle shows the last scan", function()
		Locale("enUS")
		local ind = SpyBar("SetIndeterminate")
		local val = SpyBar("SetValue")
		WithScanner(function(Show)
			Show(Status("waiting"))
			AssertEq(bar:IsShown(), true, "the bar shows while the scan waits")
			AssertEq(ind.args[1], true, "waiting is an indeterminate bar")
			AssertEq(BarLabel(), "Downloading auctions from the server...", "the waiting phase is the label")
			Show(Status("processing", { progress = 50, total = 200 }))
			AssertEq(val.args[1], 50, "processing shows the rows read")
			AssertEq(val.args[2], 200, "out of the rows of the list")
			AssertEq(fits.last.text, "Processing auctions", "the label names the phase and no number")
			Show(Status("writing", { progress = 0, total = 40 }))
			AssertEq(fits.last.text, "Saving prices", "writing names its phase with no number")
			Show(Status("paused", { progress = 20, total = 40 }))
			AssertEq(val.args[1], 20, "a pause keeps the progress")
			AssertEq(fits.last.text, "Paused (combat or an operation)", "a pause names the state only")
			Show(Status("idle"))
			AssertEq(ind.args[1], false, "idle stops the indeterminate bar")
			AssertEq(val.args[1], 0, "idle empties the track")
			AssertEq(val.args[2], 1, "with no fill")
			AssertEq(fits.last.text, IdleBarText(), "idle shows the last scan text")
			AssertEq(bar:IsShown(), true, "the bar stays shown")
		end)
	end)

	Test("Full Scan bar: a slow own wait shows the no-answer phase, an external list the phases of any scan, in Spanish and English", function()
		local slow = Status("waiting", { slow = true })
		local ext = Status("processing", { source = "external", progress = 1, total = 4 })
		Locale("enUS")
		AssertEq(FullScanStatus.BarView(slow).label, "No answer from the server, waiting", "slow in English")
		AssertEq(FullScanStatus.BarView(ext).label, "Processing auctions", "external in English")
		Locale("esES")
		AssertEq(FullScanStatus.BarView(slow).label, "Sin respuesta del servidor, esperando", "slow in Spanish")
		AssertEq(FullScanStatus.BarView(ext).label, "Procesando subastas", "external in Spanish")
		Locale("enUS")
		AssertEq(FullScanStatus.BarView(Status("idle")), nil, "no bar view for an idle scan")
		AssertEq(FullScanStatus.BarView(nil), nil, "no bar view without a status")
	end)

	Test("Full Scan bar: a search loading shows again after the scan, and the scan takes the bar while it runs", function()
		Locale("enUS")
		local searching = Agio.Strings.T("ah", "ah_loading")
		win._setLoading(true, searching)
		AssertEq(bar:IsShown(), true, "the search loading shows the bar")
		WithScanner(function(Show)
			Show(Status("waiting"))
			AssertEq(fits.last.text, "Downloading auctions from the server...", "the scan takes the bar while it runs")
			Show(Status("idle"))
			AssertEq(fits.last.text, searching, "the search loading shows again after the scan")
			AssertEq(bar:IsShown(), true, "the bar stays up for the search")
		end)
		win._setLoading(false)
		AssertEq(bar:IsShown(), true, "the bar stays shown when the search ends")
		AssertEq(fits.last.text, IdleBarText(), "back to the last scan text")
	end)

	-- The footer bar of the window is always inside it: anchored to the window's bottom left (BOTTOMLEFT). The tab row is
	-- not the footer: with the tabs outside it hangs below the window (TOPLEFT on the window's BOTTOMLEFT).
	local function FooterAnchor(first)
		return first[2] == win and first[1] == "BOTTOMLEFT"
	end

	-- The strip at the bottom of the window (the footer band's strip, whose width the tests set).
	local function Strip()
		for _, c in ipairs(win._kids or {}) do
			local first = c._points[1]
			if first and FooterAnchor(first) then
				return c
			end
		end
		error("the window has its bottom strip")
	end

	-- Runs fn with the strip `width` wide, the text `charW` px per character, the font offset `offset`, and the purse `copper`.
	-- The gold text is the money text of the purse (the same string the window draws); everything is put back afterwards.
	local function WithStrip(opts, fn)
		local strip = Strip()
		local savedMeasure, savedMoney = _G.__measure, _G.GetMoney
		local savedOffset = Agio.Config.Get("uiFontOffset")
		strip.GetWidth = function() return opts.width end
		_G.__measure = opts.charW
		_G.GetMoney = function() return opts.copper end
		local ok, err = pcall(function()
			Agio.Config.Set("uiFontOffset", opts.offset); Agio.Theme.SetFontOffset(opts.offset)
			win._updateGold()
			fn(strip)
		end)
		strip.GetWidth = nil
		_G.__measure, _G.GetMoney = savedMeasure, savedMoney
		Agio.Config.Set("uiFontOffset", savedOffset); Agio.Theme.SetFontOffset(savedOffset)
		win._updateGold()
		if not ok then
			error(err, 0)
		end
	end

	-- The fixed slots of the footer (prototype .ah-foot): the 136 px Full Scan button, the 420 px progress slot and the
	-- 96 px gold slot, 10 px from the right edge; the bar starts 10 px after Full Scan.
	local function Room(strip, _copper, _charW)
		local rightGroup = strip.GetWidth() - (10 + 96 + 10 + 420 + 10 + 136)
		local barLeft = rightGroup + 136 + 10
		local goldLeft = strip.GetWidth() - 10 - 96
		return barLeft, goldLeft
	end

	-- Prototype .ah-prog: the 420 px slot holds a 160 px track and the 12 px label to its right (252 px). The slot is
	-- always shown: idle it reads the last scan's age with an empty track.
	Test("Full Scan bar: the 420 px slot holds the 160 px track and the 252 px label, cut at the maximum font offset", function()
		local copper = 123456
		local narrow = 900
		WithStrip({ width = narrow, offset = 4, charW = 9, copper = copper }, function(strip)
			WithScanner(function(Show)
				Show(Status("waiting"))
				local barLeftX, goldLeft = Room(strip, copper, 9)
				AssertEq(bar:IsShown(), true, "the fixed slot still shows the bar")
				AssertEq(bar._calls.SetSize[1], 420, "the progress slot is 420 px wide")
				AssertEq(bar._calls.SetSize[2], 4, "the track is 4 px high")
				AssertEq(goldLeft - barLeftX - 10, 420, "the prototype progress slot is 420 px wide")
				AssertEq(TRACK_W, 160, "the track is 160 px wide")
				AssertEq(LABEL_W, 252, "the label takes the remaining 252 px of the slot")
				AssertEq(fits.last.room, 252, "the cut label fits the label area")
				AssertTrue(fits.last.text:sub(-3) == "…", "the label is cut with an ellipsis")
				AssertTrue(fits.last.full > fits.last.room, "the whole label is wider than the room: that is why it is cut")
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Full Scan bar: a short label is not cut and keeps the 252 px label room", function()
		WithStrip({ width = 1078, offset = 0, charW = 6, copper = 123456 }, function()
			WithScanner(function(Show)
				Show(Status("processing", { progress = 50, total = 200 }))
				AssertEq(bar:IsShown(), true, "the bar shows the scan")
				AssertEq(fits.last.text, "Processing auctions", "the whole label is shown")
				AssertEq(fits.last.room, 252, "the label keeps its fixed room in the slot")
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Full Scan bar: a long label is cut to the 252 px label area with an ellipsis", function()
		WithStrip({ width = 1078, offset = 4, charW = 9, copper = 123456 }, function()
			WithScanner(function(Show)
				Show(Status("waiting"))
				AssertEq(fits.last.room, 252, "the label keeps its fixed room")
				AssertTrue(fits.last.text:sub(-3) == "…", "the label is cut")
				AssertTrue(#fits.last.text * 9 <= 252, "the cut label fits the 252 px label area")
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Full Scan bar: the label is re-cut when the text scale changes (Theme.OnFontsChanged)", function()
		WithStrip({ width = 1078, offset = 0, charW = 5, copper = 123456 }, function()
			WithScanner(function(Show)
				Show(Status("waiting"))
				AssertEq(fits.last.text, "Downloading auctions from the server...", "at the default size the whole label fits")
				_G.__measure = 9
				Agio.Config.Set("uiFontOffset", 4); Agio.Theme.SetFontOffset(4)
				AssertTrue(fits.last.text:sub(-3) == "…", "at the maximum size the same label is cut, with no other call")
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Full Scan bar: the 420 px progress slot keeps its geometry whatever the strip's width", function()
		local copper = 123456
		WithStrip({ width = 1078, offset = 0, charW = 6, copper = copper }, function(strip)
			WithScanner(function(Show)
				Show(Status("processing", { progress = 1, total = 4 }))
				AssertEq(bar:IsShown(), true, "the bar shows at the default window")
				AssertEq(fits.last.room, 252, "the label room is fixed")
				local barLeft = Room(strip, copper, 6)
				local wide = barLeft + 10 + 96 + 10 + 420
				strip.GetWidth = function() return wide end
				strip._calls.HookScript[2]()
				AssertEq(bar:IsShown(), true, "the wide strip keeps the bar")
				AssertEq(fits.last.room, 252, "the wide strip keeps the label room")
				AssertEq(bar._calls.SetSize[1], 420, "the slot stays 420 px wide")
				strip.GetWidth = function() return 1078 end
				strip._calls.HookScript[2]()
				AssertEq(fits.last.room, 252, "the default strip keeps the label room")
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Full Scan bar: idle by default shows the empty track and the last scan text", function()
		Locale("enUS")
		local val = SpyBar("SetValue")
		WithScanner(function(Show)
			Show(Status("idle"))
		end)
		AssertEq(bar:IsShown(), true, "the bar is visible at idle")
		AssertEq(bar._shownText, "Last scan: never", "idle names the last scan")
		AssertEq(val.args[1], 0, "the idle track is empty")
		AssertEq(bar._calls.SetSize[1], 420, "in its fixed 420 px slot")
	end)

	Test("Full Scan bar: with the Agio Sync app running, SYNC and the age of its prices; closed, the last scan", function()
		Locale("enUS")
		local realState, realAt, realTime = Agio.Sync.State, Agio.PriceEngine.GetHousePricesAt, _G.time
		local hour, syncAt, now, running = 1000 * 3600, 1000 * 3600 + 50 * 60, 0, true
		Agio.Sync.State = function() return { present = true, running = running, lastSyncAt = syncAt } end
		Agio.PriceEngine.GetHousePricesAt = function() return hour, false end
		_G.time = function() return now end
		local ok, err = pcall(function()
			for _, case in ipairs({ { 10, "good" }, { 29, "good" }, { 30, "warn" }, { 40, "warn" }, { 41, "bad" }, { 130, "bad" } }) do
				now = syncAt + case[1] * 60
				WithScanner(function(Show)
					Show(Status("idle"))
				end)
				AssertEq(bar._shownText, Agio.UI.SideChartPanel.FormatAge({ ageSec = case[1] * 60 }), "the minutes since the sync, not since the hour")
				AssertEq(bar._syncLevel, case[2], case[1] .. " minutes")
			end
			running = false
			WithScanner(function(Show)
				Show(Status("idle"))
			end)
			AssertEq(bar._shownText, "Last scan: never", "the app is closed")
			AssertEq(bar._syncLevel, nil, "with no SYNC word")
		end)
		Agio.Sync.State, Agio.PriceEngine.GetHousePricesAt, _G.time = realState, realAt, realTime
		if not ok then error(err, 0) end
	end)


	Test("Footer fixed slots: changing the status text or the gold value keeps every slot in place", function()
		Locale("enUS")
		local copper = 123456
		WithStrip({ width = 1078, offset = 0, charW = 6, copper = copper }, function(strip)
			WithScanner(function(Show)
				Show(Status("processing", { progress = 1, total = 4 }))
				local room = fits.last.room
				AssertEq(bar._calls.SetSize[1], 420, "the bar uses its fixed 420 px slot")
				Show(Status("waiting"))
				AssertEq(bar._calls.SetSize[1], 420, "a longer status text keeps the slot width")
				AssertEq(fits.last.room, room, "a longer status text keeps the label room")
				AssertEq(scanBtn._calls.SetWidth[1], 136, "a longer status text keeps the Full Scan slot")
				_G.GetMoney = function() return 99999999999 end
				win._updateGold()
				AssertEq(bar._calls.SetSize[1], 420, "a bigger gold value keeps the slot width")
				_G.GetMoney = function() return copper end
				win._updateGold()
				Show(Status("idle"))
			end)
		end)
	end)

	Test("Footer fixed slots: the gold is a right-aligned 96 px slot and the Full Scan button is a 136 px slot", function()
		local src = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(src:find("local GOLD_SLOT_W = 96", 1, true) ~= nil, "the gold slot is 96 px wide")
		AssertTrue(src:find("goldText:SetWidth(GOLD_SLOT_W)", 1, true) ~= nil, "the gold text keeps the fixed slot width")
		AssertTrue(src:find("goldText:SetJustifyH(\"RIGHT\")", 1, true) ~= nil, "the gold is right-aligned in its slot")
		AssertTrue(src:find("local FULL_SCAN_W = 136", 1, true) ~= nil, "the Full Scan button is a 136 px slot")
		AssertTrue(src:find("fullScanBtn._twPinnedWidth = FULL_SCAN_W", 1, true) ~= nil, "the Full Scan button keeps its width")
	end)

	Test("Full Scan tooltip: a wait names the rule and the minutes left, in Spanish and English, and says under one minute", function()
		Locale("esES")
		AssertEq(FullScanStatus.TooltipText(Status("idle", { remainingCooldown = 900 }), nil, nil),
			"Solo se puede repetir un Full Scan cada 15 minutos.\nPodrás escanear de nuevo en 15 min.", "900 s: 15 min")
		AssertEq(FullScanStatus.TooltipText(Status("idle", { remainingCooldown = 61 }), nil, nil),
			"Solo se puede repetir un Full Scan cada 15 minutos.\nPodrás escanear de nuevo en 2 min.", "61 s: the minutes, rounded up")
		AssertEq(FullScanStatus.TooltipText(Status("idle", { remainingCooldown = 59 }), nil, nil),
			"Solo se puede repetir un Full Scan cada 15 minutos.\nPodrás escanear de nuevo en menos de 1 min.", "59 s: under one minute")
		Locale("enUS")
		AssertEq(FullScanStatus.TooltipText(Status("idle", { remainingCooldown = 61 }), nil, nil),
			"A Full Scan can only be repeated every 15 minutes.\nYou can scan again in 2 min.", "English: the wait")
		AssertEq(FullScanStatus.TooltipText(Status("idle", { remainingCooldown = 59 }), nil, nil),
			"A Full Scan can only be repeated every 15 minutes.\nYou can scan again in less than 1 min.", "English: under one minute")
	end)

	Test("Full Scan tooltip: a scan running and each other refusal have their own text", function()
		Locale("esES")
		AssertEq(FullScanStatus.TooltipText(Status("waiting"), nil, nil), "Ya hay un Full Scan en curso.", "a scan running")
		local refusals = {
			{ Agio.Enums.PurchaseRefusal.BUSY, "start_busy" },
			{ Agio.Enums.PurchaseRefusal.THROTTLED, "start_throttled" },
			{ Agio.Enums.PurchaseRefusal.AH_CLOSED, "start_ah_closed" },
			{ "sniper", "start_sniper" },
			{ "unsupported", "start_unsupported" },
		}
		local seen = {}
		for _, pair in ipairs(refusals) do
			local text = FullScanStatus.TooltipText(Status("idle"), pair[1], "Último escaneo: nunca")
			AssertEq(text, Agio.Strings.T("fullscan", pair[2]), pair[2] .. " is the tooltip of its refusal, alone")
			AssertEq(seen[text], nil, pair[2] .. " has a text of its own")
			seen[text] = true
		end
		AssertEq(FullScanStatus.TooltipText(Status("idle"), "running", nil), "Ya hay un Full Scan en curso.", "a running refusal")
		Locale("enUS")
		AssertEq(FullScanStatus.TooltipText(Status("idle"), Agio.Enums.PurchaseRefusal.BUSY, nil),
			"Wait for the purchase or posting to finish.", "English: the busy refusal")
		Locale("esES")
	end)

	Test("Full Scan tooltip: when it can scan it says what the scan does, with the last scan line", function()
		Locale("esES")
		AssertEq(FullScanStatus.TooltipText(Status("idle"), nil, "Último escaneo: nunca"),
			"Lee todas las subastas de la casa abierta. Se puede repetir cada 15 minutos.\nDeja la subasta abierta hasta que termine.\nÚltimo escaneo: nunca", "the scan and the last scan")
		AssertEq(FullScanStatus.TooltipText(Status("idle"), nil, nil),
			"Lee todas las subastas de la casa abierta. Se puede repetir cada 15 minutos.\nDeja la subasta abierta hasta que termine.", "no last scan line when there is none")
		Locale("enUS")
		AssertEq(FullScanStatus.TooltipText(Status("idle"), nil, "Last scan: never"),
			"Reads every auction of the open house. It can be repeated every 15 minutes.\nKeep the Auction House open until it ends.\nLast scan: never", "English: the scan and the last scan")
		Locale("esES")
	end)

	Test("Full Scan button: its tooltip shows its reason while it waits, follows the minutes each second, and changes when the wait ends", function()
		Locale("enUS")
		local realStatus, realTimer, realCan = Scanner.GetFullScanStatus, _G.C_Timer, Scanner.CanFullScan
		local realShow, realHide = Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide
		local startNow = now
		local queued, shown, hidden = {}, {}, 0
		local ends = now + 61
		Scanner.GetFullScanStatus = function()
			local left = math.ceil(ends - now)
			return Status("idle", { remainingCooldown = left > 0 and left or 0 })
		end
		Scanner.CanFullScan = function() return true, 0 end
		_G.C_Timer = { After = function(sec, fn) queued[#queued + 1] = { sec = sec, fn = fn } end }
		Agio.Theme.Tooltip.Show = function(owner, text) shown[#shown + 1] = { owner = owner, text = text } end
		Agio.Theme.Tooltip.Hide = function() hidden = hidden + 1 end
		local ok, err = pcall(function()
			-- The client sends the pointer to a disabled button only when its motion runs while disabled.
			AssertEq(scanBtn._motion, true, "the Full Scan button takes the pointer while it is disabled")
			win:Show()
			queued = {}
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(#shown, 0, "no tooltip before the pointer is on the button")
			scanBtn:GetScript("OnEnter")(scanBtn)
			AssertEq(#shown, 1, "the pointer on the disabled button shows the tooltip")
			AssertEq(shown[1].owner, scanBtn, "the tooltip belongs to the Full Scan button")
			AssertEq(shown[1].text, "A Full Scan can only be repeated every 15 minutes.\nYou can scan again in 2 min.", "the wait and the minutes left")
			AssertEq(scanBtn._hover, false, "a disabled button takes no hover look")
			local ticks = 0
			while #queued > 0 do
				local job = table.remove(queued, 1)
				now = now + 1
				job.fn()
				ticks = ticks + 1
				AssertTrue(ticks <= 100, "the tick chain ends with the wait")
			end
			AssertEq(#shown, 1 + ticks, "the open tooltip is refreshed once a second")
			AssertEq(shown[2].text, "A Full Scan can only be repeated every 15 minutes.\nYou can scan again in 1 min.", "a second later: 60 s left, one minute")
			AssertEq(shown[#shown].text:find("can only be repeated", 1, true), nil, "the last refresh no longer shows the wait")
			AssertEq(shown[#shown].text:find("Reads every auction of the open house", 1, true), 1, "the tooltip says what the scan does once the wait is over")
			scanBtn:GetScript("OnLeave")(scanBtn)
			AssertEq(hidden, 1, "leaving the button hides the tooltip")
			local before = #shown
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(#shown, before, "a status while the pointer is away shows no tooltip")
		end)
		win:Hide()
		now = startNow
		Scanner.GetFullScanStatus, Scanner.CanFullScan = realStatus, realCan
		_G.C_Timer = realTimer
		Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide = realShow, realHide
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan button: a scan running shows its notice, and a window hidden under the pointer takes the tooltip with it", function()
		Locale("enUS")
		local realShow, realHide = Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide
		local shown, hidden = {}, 0
		Agio.Theme.Tooltip.Show = function(owner, text) shown[#shown + 1] = text end
		Agio.Theme.Tooltip.Hide = function() hidden = hidden + 1 end
		local ok, err = pcall(function()
			win:Show()
			WithScanner(function(Show)
				Show(Status("processing", { progress = 1, total = 4 }))
				scanBtn:GetScript("OnEnter")(scanBtn)
				AssertEq(shown[#shown], "A Full Scan is already running.", "a scan running has its own notice")
				win:Hide()
				AssertEq(hidden, 1, "a window hidden under the pointer hides the tooltip")
				win:Show()
			end)
		end)
		win:Hide()
		Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide = realShow, realHide
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan texts: every key resolves in Spanish and English and is used by the window or the status module", function()
		local keys = {
			"phase_waiting", "phase_processing", "phase_writing", "phase_paused", "phase_no_answer",
			"button_idle", "tip_scan", "tip_keep_open", "tip_other_addon", "tip_cooldown", "tip_again_in", "time_minutes", "time_under_minute",
			"start_started", "start_no_scanner", "start_sniper", "start_ah_closed", "start_busy", "start_throttled",
			"start_running", "start_limited_account", "start_unsupported", "start_cooldown", "notice_done", "notice_empty",
			"notice_timeout", "notice_failed", "notice_cancelled",
		}
		local src = ReadSource("Agio_AH/UI/FullScanStatus.lua") .. ReadSource("Agio_AH/UI/AHFrame.lua")
		for _, lang in ipairs({ "enUS", "esES" }) do
			Locale(lang)
			for _, key in ipairs(keys) do
				AssertTrue(Agio.Strings.T("fullscan", key, 1, 2, 3) ~= key, key .. " has a text in " .. lang)
			end
		end
		Locale("enUS")
		for _, key in ipairs(keys) do
			AssertTrue(src:find('"' .. key .. '"', 1, true) ~= nil, key .. " is used by the window or the status module")
		end
		-- The texts of the removed shield are gone: no key of it is left in the code.
		for _, key in ipairs({ "overlay_title", "overlay_note", "progress_count", "elapsed", "reagent_search_blocked", "phase_external", "notice_done_external", "notice_failed_external" }) do
			AssertEq(src:find('"' .. key .. '"', 1, true), nil, key .. " is no longer used")
		end
	end)

	Test("Full Scan: the notices never say that another addon asked for the list", function()
		Clear(toasts)
		Locale("esES")
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 12, durationSec = 3.2, source = "external" })
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "failed", items = 0, durationSec = 0, source = "external" })
		AssertEq(toasts[1].message, "Full Scan terminado: 12 objetos actualizados en 3s", "external done in Spanish")
		AssertEq(toasts[1].kind, "success", "external done is a success")
		AssertEq(toasts[2].message, "No se pudo iniciar el Full Scan", "external failed in Spanish")
		AssertEq(toasts[2].kind, "error", "external failed is an error")
		Locale("enUS")
		Clear(toasts)
		Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 12, durationSec = 3.2, source = "external" })
		AssertEq(toasts[1].message, "Full Scan finished: 12 items updated in 3s", "external done in English")
	end)

	-- Fires the latest settle timer not fired yet: the list is quiet for REPLICATE_SETTLE_SEC after its last event.
	local function FireSettle(timers)
		for i = #timers, 1, -1 do
			if timers[i].sec == 0.5 and not timers[i].fired then
				timers[i].fired = true
				timers[i].cb()
				return
			end
		end
		error("no settle timer is armed", 2)
	end

	-- Runs every timer still armed, in the order they were armed (a stale settle does nothing).
	local function RunTimers(timers)
		local i = 1
		while i <= #timers do
			if not timers[i].fired then
				timers[i].fired = true
				timers[i].cb()
			end
			i = i + 1
		end
	end

	-- The log entries of one event, in the order they were written.
	local function LogsNamed(event)
		local out = {}
		for _, e in ipairs(Agio.GetLogs()) do
			if e.event == event then
				out[#out + 1] = e
			end
		end
		return out
	end

	-- Grows the fake client list to `to` rows, the way the server's list arrives chunk by chunk.
	local function GrowRows(rows, to)
		for i = #rows + 1, to do
			rows[i] = { itemID = 30000 + i, count = 1, buyout = 1000 + i }
		end
	end

	-- Scanner fakes: the client replicate API, the gate and the timers. Put back by RunScan.
	-- opts.house: the open house of the scan (else the one the client says, unknown in most of these tests).
	local function RunScan(opts, fn)
		local openHouse = Agio.AH.GetOpenHouseKey
		if opts.house then
			Agio.AH.GetOpenHouseKey = function() return opts.house end
		end
		local saved = {
			CanReplicate = Api.CanReplicate, ReplicateItems = Api.ReplicateItems,
			CanReadReplicated = Api.CanReadReplicated, GetNumReplicateItems = Api.GetNumReplicateItems,
			GetReplicateItemRow = Api.GetReplicateItemRow,
		}
		local wasOpen, wasBusy = Gate.IsAHOpen(), Gate.IsBusy()
		local realTimer = _G.C_Timer
		local timers = {}
		local rows = opts.rows or {}
		Api.CanReplicate = function() return true end
		Api.ReplicateItems = function() return opts.replicateOk ~= false end
		Api.CanReadReplicated = function() return opts.readable ~= false end
		Api.GetNumReplicateItems = function() return #rows end
		Api.GetReplicateItemRow = function(index) return rows[index + 1] end
		Gate.SetStateForTests(true, false)
		-- `due` is the GetTime() second the timer fires at: DriveScan runs the timers and the client events in that order.
		_G.C_Timer = { After = function(sec, cb) timers[#timers + 1] = { sec = sec, cb = cb, due = now + sec } end }
		_G.GetLocale = function() return "enUS" end
		Clear(finished)
		Clear(toasts)
		Scanner.ResetForTests()
		-- The status creates the history meta on first use; the cooldown of an earlier scan is cleared for this one.
		Scanner.GetFullScanStatus()
		Agio.History365.EnsureDB().meta.lastFullScanAt = nil
		local ok, err = pcall(fn, timers)
		Api.CanReplicate, Api.ReplicateItems = saved.CanReplicate, saved.ReplicateItems
		Api.CanReadReplicated, Api.GetNumReplicateItems = saved.CanReadReplicated, saved.GetNumReplicateItems
		Api.GetReplicateItemRow = saved.GetReplicateItemRow
		Gate.SetStateForTests(wasOpen, wasBusy)
		_G.C_Timer = realTimer
		-- The results the client holds are of no page reading for the tests after this one.
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED") -- and the next answer repeats none of this test
		Agio.AH.GetOpenHouseKey = openHouse
		Scanner.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local TWO_ITEMS = {
		{ itemID = 1001, count = 1, buyout = 5000 },
		{ itemID = 1001, count = 2, buyout = 8000 },
		{ itemID = 2002, count = 1, buyout = 300 },
	}

	Test("Full Scan: a scan that reads the auctions ends with FULL_SCAN_FINISHED done and its notice", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			local ok = Scanner.StartFullScan()
			AssertEq(ok, true, "the scan starts")
			local status = Scanner.GetFullScanStatus()
			AssertEq(status.state, "waiting", "waiting for the server")
			AssertEq(status.startedAt, now, "the status carries the start time for the elapsed time")
			AssertEq(#finished, 0, "nothing finished while it waits")
			Scanner.HandleReplicateListForTests()
			AssertEq(#finished, 0, "the list is read once it has settled, not at its first event")
			FireSettle(timers)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "done", "outcome done")
			AssertEq(finished[1].items, 2, "two items were updated")
			AssertTrue(type(finished[1].durationSec) == "number" and finished[1].durationSec >= 0, "the duration is a number")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle again")
			AssertEq(#toasts, 1, "the window shows one notice")
			AssertEq(toasts[1].kind, "success", "done is a success notice")
			AssertEq(toasts[1].message, "Full Scan finished: 2 items updated in 0s", "the done notice names the items")
		end)
	end)

	Test("Full Scan: a server that answers with no auctions keeps the scan waiting, then ends once as empty at the timeout", function()
		RunScan({ rows = {} }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "the scan starts")
			Scanner.HandleReplicateListForTests()
			AssertEq(#finished, 0, "an empty list does not end the scan")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the scan keeps waiting for the next update")
			AssertEq(#timers, 2, "the 120 s timeout and the 30 s slow notice are armed")
			timers[1].cb()
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED, at the timeout")
			AssertEq(finished[1].outcome, "empty", "outcome empty: the server answered with an empty list")
			AssertEq(finished[1].items, 0, "no items")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
			AssertEq(toasts[1].message, "Full Scan finished: the server returned no auctions", "the empty notice")
		end)
	end)

	Test("Full Scan: no answer within 120 s ends with FULL_SCAN_FINISHED timeout", function()
		RunScan({ rows = TWO_ITEMS, readable = false, house = "horde" }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "the scan starts")
			AssertEq(timers[1].sec, 120, "the wait is 120 s")
			timers[1].cb()
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "timeout", "outcome timeout")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
			AssertEq(toasts[1].kind, "warn", "timeout is a warning")
			AssertEq(toasts[1].message, "Full Scan: no answer in 120 s. Press Continue to read by pages.", "the timeout notice")
		end)
	end)

	Test("Full Scan: a refused ReplicateItems ends with FULL_SCAN_FINISHED failed and the failed notice", function()
		RunScan({ rows = TWO_ITEMS, replicateOk = false }, function()
			local ok, reason = Scanner.StartFullScan()
			AssertEq(ok, false, "the start is refused")
			AssertEq(reason, "replicate_failed", "the reason")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "failed", "outcome failed")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
			AssertEq(toasts[1].kind, "error", "failed is an error notice")
			AssertEq(toasts[1].message, "The Full Scan could not be started", "the failed notice")
		end)
	end)

	Test("Full Scan: replicated data that is not readable yet keeps the scan waiting, then ends as a timeout", function()
		RunScan({ rows = TWO_ITEMS, readable = false }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "the scan starts")
			Scanner.HandleReplicateListForTests()
			AssertEq(#finished, 0, "unreadable data does not end the scan")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the scan keeps waiting")
			timers[1].cb()
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "timeout", "no readable answer by the timeout: timeout")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
		end)
	end)

	Test("Full Scan: the scanner keeps its log lines and prints nothing itself", function()
		local src = ReadSource("Agio/Data/AuctionScanner.lua")
		AssertEq(src:find("Agio.Print(", 1, true), nil, "the scanner never prints the Full Scan notices")
		AssertEq(src:find("Full Scan completado", 1, true), nil, "no hard-coded Spanish notice in the scanner")
		AssertTrue(src:find('"fullscan.done"', 1, true) ~= nil, "the done log line stays")
		AssertTrue(src:find('"fullscan.timeout"', 1, true) ~= nil, "the timeout log line stays")
		AssertTrue(src:find('EmitFullScanFinished("done"', 1, true) ~= nil, "done is announced")
		AssertTrue(src:find('EmitFullScanFinished("empty"', 1, true) ~= nil, "empty is announced")
		AssertTrue(src:find('EmitFullScanFinished("timeout"', 1, true) ~= nil, "timeout is announced")
		AssertTrue(src:find('EmitFullScanFinished("failed"', 1, true) ~= nil, "failed is announced")
	end)

	-- ---------------------------------------------------------------------
	-- Replicate lists requested by another addon (passive capture) and the refusals of our own press
	-- ---------------------------------------------------------------------

	-- Delivers REPLICATE_ITEM_LIST_UPDATE the way the client does: to the listener the scanner registered at load.
	local function Replicate()
		local listener = _G.__scannerWoWListeners["REPLICATE_ITEM_LIST_UPDATE"]
		assert(type(listener) == "function", "the scanner registered its REPLICATE_ITEM_LIST_UPDATE listener at load")
		listener()
	end

	local function ManyRows(n)
		local rows = {}
		for i = 1, n do
			rows[i] = { itemID = 30000 + i, count = 1, buyout = 1000 + i }
		end
		return rows
	end

	Test("Full Scan: the replicate listener is registered once, at load, and never by a press", function()
		local src = ReadSource("Agio/Data/AuctionScanner.lua")
		local count = 0
		for _ in src:gmatch('RegisterWoWEvent%("REPLICATE_ITEM_LIST_UPDATE"') do
			count = count + 1
		end
		AssertEq(count, 1, "one registration, outside StartFullScan")
		AssertTrue(type(_G.__scannerWoWListeners["REPLICATE_ITEM_LIST_UPDATE"]) == "function", "the listener exists after load")
	end)

	Test("External: a list another addon requested is read once after the settle time, with source external", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			Replicate()
			AssertEq(#timers, 1, "one settle timer")
			AssertEq(timers[1].sec, 0.5, "the settle time is 0.5 s")
			AssertEq(#finished, 0, "nothing is read before the settle time")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the capture is pending: the bar is up from its first event")
			AssertEq(Scanner.GetFullScanStatus().source, "external", "the pending capture belongs to the other addon")
			timers[1].cb()
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "done", "outcome done")
			AssertEq(finished[1].source, "external", "the payload names the external source")
			AssertEq(finished[1].items, 2, "two items were updated")
			AssertEq(Scanner.GetFullScanStatus().source, "external", "the status names the external source")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle again")
			local H = Agio.History365
			AssertEq(Agio.PriceLatest.Get("i:1001").lowest, 4000, "the lowest unit price is recorded")
			AssertTrue(Agio.History365.EnsureDB().meta.lastFullScanAt ~= nil, "the cooldown starts")
			AssertEq((Scanner.CanFullScan()), false, "our own press is on cooldown after the capture")
			AssertEq(toasts[1].kind, "success", "done is a success notice")
			AssertEq(toasts[1].message, "Full Scan finished: 2 items updated in 0s", "the external notice")
		end)
	end)

	Test("External: the settle time re-checks the window and drops the list when it closed meanwhile", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			Replicate()
			Gate.SetStateForTests(false, false)
			timers[1].cb()
			AssertEq(#finished, 0, "nothing is read: the window closed during the settle time")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
		end)
	end)

	Test("External: ignored when the window is closed, the data is unreadable or the list is empty", function()
		local cases = {
			{ name = "window closed", opts = { rows = TWO_ITEMS }, prep = function() Gate.SetStateForTests(false, false) end },
			{ name = "unreadable", opts = { rows = TWO_ITEMS, readable = false } },
			{ name = "empty", opts = { rows = {} } },
		}
		for _, c in ipairs(cases) do
			RunScan(c.opts, function(timers)
				if c.prep then c.prep() end
				Replicate()
				AssertEq(#timers, 0, c.name .. ": no settle timer is armed")
				AssertEq(#finished, 0, c.name .. ": nothing is announced")
			end)
		end
	end)

	Test("External: ignored while the Sniper runs", function()
		local sniper = Agio.MODULES.SniperEngine
		local realActive = sniper.IsActive
		sniper.IsActive = function() return true end
		local ok, err = pcall(function()
			RunScan({ rows = TWO_ITEMS }, function(timers)
				Replicate()
				AssertEq(#timers, 0, "no settle timer while the Sniper runs")
				AssertEq(#finished, 0, "nothing is announced")
			end)
		end)
		sniper.IsActive = realActive
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan: a list that grows while it is read is read to its new end", function()
		local rows = ManyRows(250)
		RunScan({ rows = rows }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "the scan starts")
			Replicate()
			FireSettle(timers)
			AssertEq(Scanner.GetFullScanStatus().state, "processing", "the first chunk was read")
			GrowRows(rows, 700)
			Replicate()
			RunTimers(timers)
			AssertEq(#finished, 1, "the scan ends once")
			AssertEq(finished[1].items, 700, "the rows that arrived during the read are recorded")
			AssertEq(finished[1].source, "own", "it is still our scan")
			AssertEq(#LogsNamed("fullscan.list.grown"), 1, "the growth is logged")
		end)
	end)

	Test("External: a second event while pending settles again, and an event while the read runs arms nothing", function()
		RunScan({ rows = ManyRows(250) }, function(timers)
			Replicate()
			Replicate()
			AssertEq(#timers, 2, "a second event while pending settles again: the list is still arriving")
			timers[1].fired = true
			timers[1].cb()
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the stale settle of the first event reads nothing: still settling")
			AssertEq(#finished, 0, "nothing is read by the stale settle")
			timers[2].fired = true
			timers[2].cb()
			AssertEq(Scanner.GetFullScanStatus().state, "processing", "the external read is running")
			local before = #timers
			Replicate()
			AssertEq(#timers, before, "an event while the read runs arms nothing")
			RunTimers(timers)
			AssertEq(#finished, 1, "the read ends once")
			AssertEq(finished[1].source, "external", "source external")
			AssertEq(finished[1].items, 250, "every item of the list is recorded")
		end)
	end)

	Test("External: a list this client read less than 5 s ago settles while the bar is up and is dropped, not read again", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			local t0 = now
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			Scanner.HandleReplicateListForTests()
			FireSettle(timers)
			AssertEq(#finished, 1, "our own scan ends")
			AssertEq(finished[1].source, "own", "our own scan names the own source")
			local before = #timers
			Replicate()
			AssertEq(#timers, before + 1, "the list still arrives: it settles")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "and the bar is up while it settles")
			FireSettle(timers)
			AssertEq(#finished, 1, "the same list is not read again: no second scan")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the bar goes hidden when it is dropped")
			local dropped = LogsNamed("fullscan.external.dropped")
			AssertEq(dropped[#dropped].data.reason, "duplicate", "the drop names the reread guard")
			now = t0 + 6
			Replicate()
			AssertEq(#timers, before + 2, "after 6 s a new list is read")
			now = t0
		end)
	end)

	Test("Own press: a replicate event while it waits is our scan, and an external capture pending does not block it", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			Replicate()
			AssertEq(#timers, 1, "the capture settles")
			AssertEq(Scanner.StartFullScan(), true, "our press starts while the capture is pending")
			timers[1].cb()
			AssertEq(#finished, 0, "the pending capture is dropped: our scan is waiting")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "our scan still waits for its list")
			Replicate()
			AssertEq(#finished, 0, "the list is read once it has settled")
			FireSettle(timers)
			AssertEq(#finished, 1, "the list answers our press")
			AssertEq(finished[1].source, "own", "the scan is ours")
			AssertEq(finished[1].outcome, "done", "outcome done")
		end)
	end)

	Test("External: 500 replicate events during one scan give one ignored log per reason and replicateEvents 500 on the end log", function()
		Agio.ClearLog()
		RunScan({ rows = ManyRows(450) }, function(timers)
			for _ = 1, 100 do
				Replicate()
			end
			AssertEq(#timers, 100, "each event while the list arrives settles again")
			AssertEq(#LogsNamed("fullscan.external.ignored"), 0, "the events of a pending list are not logged as ignored")
			FireSettle(timers)
			AssertEq(Scanner.GetFullScanStatus().state, "processing", "the settled list is read")
			for _ = 1, 400 do
				Replicate()
			end
			RunTimers(timers)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].source, "external", "the scan is the other addon's")
			AssertEq(finished[1].items, 450, "every item is recorded")
			local ignored = LogsNamed("fullscan.external.ignored")
			AssertEq(#ignored, 1, "one ignored log for the 400 events that came while the read ran")
			AssertEq(ignored[1].data.reason, "running", "the reason is running")
			local done = LogsNamed("fullscan.done")
			AssertEq(#done, 1, "one done log")
			AssertEq(done[1].data.replicateEvents, 500, "the end log counts all 500 events")

			-- Events after our read are inside the reread guard: they settle while the bar is up (no ignored line) and are
			-- dropped at the end as a duplicate, once, without a second read.
			for _ = 1, 300 do
				Replicate()
			end
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the list still arrives: the bar is up")
			AssertEq(#LogsNamed("fullscan.external.ignored"), 1, "no ignored line for the events that settle")
			RunTimers(timers)
			AssertEq(#finished, 1, "the duplicate list is not read again")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the bar goes hidden once the list is dropped")
			local dropped = LogsNamed("fullscan.external.dropped")
			AssertEq(dropped[#dropped].data.reason, "duplicate", "the drop names the reread guard")
		end)
	end)

	Test("Full Scan: 500 replicate events during our own wait settle once, log no ignored line and count 500 on the end log", function()
		Agio.ClearLog()
		RunScan({ rows = ManyRows(450) }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			for _ = 1, 500 do
				Replicate()
			end
			AssertEq(#finished, 0, "nothing is read while the list arrives")
			FireSettle(timers)
			RunTimers(timers)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].source, "own", "the scan is ours")
			AssertEq(finished[1].items, 450, "every item is recorded")
			AssertEq(#LogsNamed("fullscan.external.ignored"), 0, "no ignored line: every event belongs to our scan")
			AssertEq(LogsNamed("fullscan.done")[1].data.replicateEvents, 500, "the end log counts all 500 events")
			local settled = LogsNamed("fullscan.list.settled")
			AssertEq(#settled, 1, "the final size is logged once")
			AssertEq(settled[1].data.count, 450, "the final count is 450")
		end)
	end)

	Test("Full Scan: a list that grows over several events is read once, at its final size", function()
		Agio.ClearLog()
		local rows = {}
		RunScan({ rows = rows }, function(timers)
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			GrowRows(rows, 100)
			Replicate()
			GrowRows(rows, 250)
			Replicate()
			GrowRows(rows, 400)
			Replicate()
			-- The settles of the first two events are stale: the list is still growing under them.
			timers[2].fired = true
			timers[2].cb()
			timers[3].fired = true
			timers[3].cb()
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "no read while the list grows")
			AssertEq(#finished, 0, "nothing finished")

			local reads = {}
			local inner = Api.GetReplicateItemRow
			Api.GetReplicateItemRow = function(index)
				reads[#reads + 1] = index
				return inner(index)
			end
			FireSettle(timers)
			RunTimers(timers)
			Api.GetReplicateItemRow = inner

			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].items, 400, "the list is read at its final size, 400 rows")
			AssertEq(#reads, 400, "every row is read exactly once")
			AssertEq(reads[1], 0, "from the first row")
			AssertEq(reads[400], 399, "to the last row")
			local settled = LogsNamed("fullscan.list.settled")
			AssertEq(#settled, 1, "the list is settled once")
			AssertEq(settled[1].data.count, 400, "the settled count is the final size")
			AssertEq(LogsNamed("fullscan.done")[1].data.replicateEvents, 3, "the end log counts the three events")
		end)
	end)

	Test("External: a list that keeps arriving is read at the 120 s maximum wait", function()
		RunScan({ rows = ManyRows(300) }, function(timers)
			local t0 = now
			Replicate()
			local readAt = nil
			-- An event every 0.5 s never leaves the list quiet for the settle, so the maximum wait ends the wait.
			for k = 1, 300 do
				now = t0 + k * 0.5
				Replicate()
				if not readAt and Scanner.GetFullScanStatus().state == "processing" then
					readAt = k
				end
			end
			AssertEq(readAt, 240, "the list is read after 120 s, while it still arrives")
			RunTimers(timers)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].source, "external", "the scan is the other addon's")
			AssertEq(finished[1].items, 300, "the list is read at the size it had")
			now = t0
		end)
	end)

	Test("Own press: refused as throttled when the client's message system is throttled, and busy names its request", function()
		RunScan({ rows = TWO_ITEMS }, function()
			local realAvailable, realReady = Api.IsAvailable, Api.IsMessageSystemReady
			Api.IsAvailable = function() return true end
			Api.IsMessageSystemReady = function() return false end
			local startOk, startReason = Scanner.StartFullScan()
			Api.IsAvailable, Api.IsMessageSystemReady = realAvailable, realReady
			AssertEq(startOk, false, "a throttled press is refused")
			AssertEq(startReason, "throttled", "the reason is throttled")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "a throttled press starts nothing")

			Gate.SetBusy(true, "bid")
			local busyOk, busyReason = Scanner.StartFullScan()
			AssertEq(busyOk, false, "a purchase in flight refuses the press")
			AssertEq(busyReason, "busy", "the reason is busy")
			AssertEq(Scanner.DescribeBlock().busyKind, "bid", "the log names the request that holds the busy flag")
			Gate.SetBusy(false)
			AssertEq(Scanner.DescribeBlock().busyKind, nil, "no busy request once released")
		end)
	end)

	Test("Own press: the busy and the throttled notices are two different texts, in Spanish and English", function()
		Locale("enUS")
		AssertEq(Agio.Strings.T("fullscan", "start_busy"), "Wait for the purchase or posting to finish.", "busy in English")
		AssertEq(Agio.Strings.T("fullscan", "start_throttled"), "The Auction House is busy. Try again in a moment.", "throttled in English")
		Locale("esES")
		AssertEq(Agio.Strings.T("fullscan", "start_busy"), "Espera a que termine la compra o publicación.", "busy in Spanish")
		AssertEq(Agio.Strings.T("fullscan", "start_throttled"), "La subasta está ocupada. Inténtalo en un momento.", "throttled in Spanish")
		Locale("enUS")
	end)

	-- The title bar of the Auction House window has the height of the variation's title bar (token tbh, SPEC §4): 32 px in
	-- the default variation, the height every Agio window shares.
	Test("AHFrame title bar: the variation's title bar height (tbh), 32 px by default", function()
		AssertEq(Agio.Theme.TitleBar.Height(), Agio.Theme.Num("tbh"), "the title bar height is the tbh token")
		AssertEq(Agio.Theme.Num("tbh"), 32, "the default variation's title bar is 32 px")
		AssertEq(win.titleBar._h, Agio.Theme.TitleBar.Height(), "the Auction House title bar has that height")
	end)

	-- ---------------------------------------------------------------------
	-- One scan, one bar: the whole sequence of phases shows the bottom progress bar once and hides it once
	-- ---------------------------------------------------------------------

	-- `run` starts the scan or delivers the client's event, then every timer of the scanner runs in turn, the way the
	-- client does: the third tick happens in combat, so the scan pauses and resumes on the next tick. Records the phases
	-- the scanner stood in, and in order the bar's show / hide (`bar.show` / `bar.hide` in logs, with the phase of each)
	-- and the finish notices ("toast"). The bar is sampled after every step: the window follows the scanner's events at
	-- once. `events` are client events on the clock: { at = GetTime() second, fn = delivery }. The clock moves to the
	-- earliest due timer or event, so a list that arrives late (after 30 s, say) lands between the scanner's own ticks as
	-- it would in the game.
	local function DriveScan(timers, run, events)
		local realCombat = _G.InCombatLockdown
		local startNow = now
		local pending = events or {}
		local phases, seq, logs, waits = {}, {}, {}, {}
		local realLog, keptNotify = Agio.Log, Agio.Kit.Notify
		local shown, lastPhase, lastSource = BarShowsScan(), nil, nil
		local function Sample()
			local st = Scanner.GetFullScanStatus()
			local isShown = BarShowsScan()
			if isShown and not shown then
				seq[#seq + 1] = "show"
				logs[#logs + 1] = { evt = "bar.show", data = { phase = st.state, source = st.source or "own" } }
			elseif shown and not isShown then
				seq[#seq + 1] = "hide"
				logs[#logs + 1] = { evt = "bar.hide", data = { phase = lastPhase, source = lastSource or "own" } }
			end
			shown = isShown
			lastPhase, lastSource = st.state, st.source
		end
		sampler = Sample
		Agio.Log = function(level, mod, evt, msg, data, duration, op)
			if evt == "fullscan.list.empty_wait" then
				waits[#waits + 1] = data
			end
			return realLog(level, mod, evt, msg, data, duration, op)
		end
		Agio.Kit.Notify = function(message, kind)
			-- A notice comes after the scan's end: the bar that the end hid is sampled first.
			Sample()
			seq[#seq + 1] = "toast"
			keptNotify(message, kind)
		end
		local ok, err = pcall(function()
			run()
			Sample()
			local step = 0
			while #timers > 0 or #pending > 0 do
				step = step + 1
				assert(step < 400, "the scan ends within 400 steps")
				-- The earliest of the due timers and the scheduled client events (an event wins a tie).
				local ti, tdue = nil, math.huge
				for i = 1, #timers do
					if timers[i].due < tdue then ti, tdue = i, timers[i].due end
				end
				local ei, edue = nil, math.huge
				for i = 1, #pending do
					if pending[i].at < edue then ei, edue = i, pending[i].at end
				end
				local inCombat = step == 3
				_G.InCombatLockdown = function() return inCombat end
				phases[Scanner.GetFullScanStatus().state] = true
				if ei and (not ti or edue <= tdue) then
					local ev = table.remove(pending, ei)
					now = math.max(now, ev.at)
					ev.fn()
				else
					local t = table.remove(timers, ti)
					now = math.max(now, t.due)
					t.cb()
				end
				Sample()
			end
			phases[Scanner.GetFullScanStatus().state] = true
			Sample()
		end)
		now = startNow
		_G.InCombatLockdown = realCombat
		sampler = nil
		Agio.Log, Agio.Kit.Notify = realLog, keptNotify
		if not ok then
			error(err, 0)
		end
		return phases, seq, logs, waits
	end

	Test("Full Scan bar: an own scan through waiting, processing, writing and a pause shows once and hides once", function()
		RunScan({ rows = ManyRows(450) }, function(timers)
			AssertEq(BarShowsScan(), false, "the bar starts on the idle label")
			AssertEq(fits.last.text, IdleBarText(), "showing the last scan text")
			local phases, seq, logs = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
				Scanner.HandleReplicateListForTests()
			end)
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(logs[1].data.phase, "waiting", "the bar shows while the scan waits for the server")
			AssertEq(logs[1].data.source, "own", "the show names our own scan")
			AssertEq(logs[2].data.phase, "writing", "the hide names the last phase of the scan")
			AssertTrue(phases.processing and phases.writing and phases.paused, "the scan went through processing, writing and paused")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the scan")
			AssertEq(fits.last.text, IdleBarText(), "with the last scan text")
			AssertEq(bar:IsShown(), true, "and stays shown")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
			AssertEq(toasts[#toasts].kind, "success", "the notice of a done scan is a success")
		end)
	end)

	Test("Full Scan bar: a list another addon requested shows once and hides once, through the same phases", function()
		RunScan({ rows = ManyRows(450) }, function(timers)
			local phases, seq, logs = DriveScan(timers, Replicate)
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(logs[1].data.source, "external", "the show names the other addon's scan")
			AssertEq(logs[1].data.phase, "waiting", "the bar shows when the external list first arrives, while it settles")
			AssertTrue(phases.processing and phases.writing and phases.paused, "the external scan went through processing, writing and paused")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the external scan")
			AssertEq(fits.last.text, IdleBarText(), "with the last scan text")
			AssertEq(string.find(toasts[#toasts].message, "addon", 1, true), nil, "the notice names no addon")
		end)
	end)

	Test("Full Scan bar: a scan that ends at once (no auctions, or refused by the client) shows once and hides once", function()
		RunScan({ rows = {} }, function(timers)
			local _, seq = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "the scan starts")
				Scanner.HandleReplicateListForTests()
			end)
			AssertEq(table.concat(seq, ","), "show,hide,toast", "an empty list: one show, one hide, the notice")
		end)
		RunScan({ rows = TWO_ITEMS, replicateOk = false }, function(timers)
			local started
			local _, seq = DriveScan(timers, function() started = Scanner.StartFullScan() end)
			AssertEq(started, false, "the client refuses the request")
			AssertEq(table.concat(seq, ","), "show,hide,toast", "a refused request: one show, one hide, the notice")
		end)
	end)

	-- The own request waits up to 120 s. A replicate list that arrives after the old 30 s is still this scan: one bar, no
	-- idle in between, no second scan named "external".
	Test("Full Scan bar: a list that arrives after 45 s, past the old 30 s wait, continues the same own scan", function()
		RunScan({ rows = ManyRows(450) }, function(timers)
			local t0 = now
			local phases, seq, logs = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
				AssertEq(timers[1].sec, 120, "the own wait is 120 s")
			end, { { at = t0 + 45, fn = Replicate } })
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(logs[1].data.phase, "waiting", "the bar shows while the request waits")
			AssertEq(logs[1].data.source, "own", "the late list belongs to our own scan")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].source, "own", "the finished scan is ours")
			AssertEq(finished[1].outcome, "done", "the late list is read to its end")
			AssertTrue(phases.processing and phases.writing, "the late list went through processing and writing")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the scan")
			AssertEq(fits.last.text, IdleBarText(), "with the last scan text")
		end)
	end)

	Test("Full Scan bar: a request that gets no list ends once, when its 120 s wait expires, with the timeout notice", function()
		RunScan({ rows = {} }, function(timers)
			local _, seq, logs = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end)
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the notice")
			AssertEq(logs[2].data.phase, "waiting", "the bar hides at the end of the wait")
			AssertEq(finished[1].outcome, "timeout", "the scan ends with the timeout outcome")
			AssertEq(toasts[1].kind, "warn", "the timeout notice is a warning")
		end)
	end)

	Test("Full Scan bar: a second list event while the scan reads does not restart it or show the bar again", function()
		RunScan({ rows = ManyRows(450) }, function(timers)
			local t0 = now
			local _, seq, logs = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end, {
				{ at = t0 + 10, fn = Replicate },
				{ at = t0 + 10.005, fn = Replicate },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(#logs, 2, "exactly two bar logs")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].source, "own", "the scan stays ours")
			AssertEq(finished[1].items, 450, "every item is recorded once")
		end)
	end)

	-- A list that reads 0 items while our request waits does not end the scan: the same scan keeps waiting for the next update.
	Test("Full Scan bar: an empty first list keeps our scan waiting; the second list is read under the same bar", function()
		local rows = {}
		RunScan({ rows = rows }, function(timers)
			local t0 = now
			local _, seq, logs, waits = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
				Replicate()
			end, {
				{ at = t0 + 10, fn = function()
					local list = ManyRows(450)
					for i = 1, #list do
						rows[i] = list[i]
					end
					Replicate()
				end },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(#waits, 1, "the empty first list is logged as a wait, once")
			AssertEq(waits[1].attempt, 1, "the wait is the first attempt")
			AssertEq(waits[1].source, "own", "the wait belongs to our scan")
			AssertEq(logs[1].data.phase, "waiting", "the bar shows while the request waits")
			AssertEq(logs[1].data.source, "own", "the bar is for our scan")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].source, "own", "the scan is ours")
			AssertEq(finished[1].outcome, "done", "the second list is read to its end")
			AssertEq(finished[1].items, 450, "every item of the second list is recorded")
		end)
	end)

	-- Only empty answers while our request waits: the scan ends once, at the timeout, as empty (cooldown included).
	Test("Full Scan bar: empty answers only, then the timeout: one show, one hide, ends once as empty", function()
		RunScan({ rows = {} }, function(timers)
			local t0 = now
			local _, seq, logs, waits = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end, {
				{ at = t0 + 5, fn = Replicate },
				{ at = t0 + 60, fn = Replicate },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the notice")
			AssertEq(#waits, 1, "the empty answers are logged as one wait, not one line per answer")
			AssertEq(waits[1].attempt, 1, "the wait is logged at its first attempt")
			AssertEq(logs[2].data.phase, "waiting", "the bar hides at the end of the wait")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].outcome, "empty", "the server answered with an empty list: empty")
			AssertEq(toasts[#toasts].message, "Full Scan finished: the server returned no auctions", "the empty notice")
			AssertTrue(Agio.History365.EnsureDB().meta.lastFullScanAt ~= nil, "the cooldown starts, as an empty answer always did")
		end)
	end)

	-- ---------------------------------------------------------------------
	-- Slow server: after 30 s without an answer the own wait says so, and keeps waiting until the 120 s timeout
	-- ---------------------------------------------------------------------

	-- Fires the timer of `sec` seconds that is due at `at` (the clock moves there, as the client's would).
	local function FireTimer(timers, sec, at)
		for i = 1, #timers do
			local t = timers[i]
			if t.sec == sec and not t.fired and t.due == at then
				t.fired = true
				now = at
				t.cb()
				return
			end
		end
		error("no " .. sec .. " s timer is due at " .. at, 2)
	end

	local function SlowLogs()
		return LogsNamed("fullscan.slow")
	end

	Test("Full Scan slow notice: no answer for 30 s shows the no-answer phase and logs it, the scan keeps waiting, then the 120 s timeout ends it", function()
		local list = {}
		Agio.ClearLog()
		RunScan({ rows = list, house = "horde" }, function(timers)
			local t0 = now
			Agio.ClearLog()
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			AssertEq(timers[1].sec, 120, "the 120 s timeout is armed first")
			AssertEq(timers[2].sec, 30, "the 30 s slow notice is armed")
			AssertEq(Scanner.GetFullScanStatus().slow, false, "no slow notice at the start")
			FireTimer(timers, 30, t0 + 30)
			local status = Scanner.GetFullScanStatus()
			AssertEq(status.slow, true, "the status carries the slow notice")
			AssertEq(status.state, "waiting", "the scan is still waiting: it is not cancelled")
			AssertEq(#finished, 0, "nothing is announced at 30 s")
			AssertEq(#SlowLogs(), 1, "one fullscan.slow log")
			local log = SlowLogs()[1]
			AssertEq(log.level, "warn", "the slow notice is a warning")
			AssertEq(log.message, "No answer from the server after 30 s; still waiting", "the slow log names the wait")
			AssertEq(log.duration, 30000, "the log carries the 30 s wait")
			AssertEq(log.data.replicateEvents, 0, "no replicate event yet")
			AssertEq(log.data.attempts, 0, "no empty answer yet")
			AssertEq(bar:IsShown(), true, "the bar stays up while the server is slow")
			AssertEq(BarLabel(), "No answer from the server, waiting", "the no-answer phase")
			FireTimer(timers, 120, t0 + 120)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED, at the 120 s timeout")
			AssertEq(finished[1].outcome, "timeout", "outcome timeout, as before")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle")
			AssertEq(Scanner.GetFullScanStatus().slow, false, "an ended scan carries no slow notice")
			AssertEq(#SlowLogs(), 1, "the slow notice is logged once")
			AssertEq(toasts[#toasts].message, "Full Scan: no answer in 120 s. Press Continue to read by pages.", "the timeout notice is the new text")
			AssertEq(toasts[#toasts].kind, "warn", "the timeout is a warning")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the timeout")
			AssertEq(fits.last.text, IdleBarText(), "with the last scan text")
			now = t0
		end)
	end)

	Test("Full Scan slow notice: a list that arrives at 40 s, after the slow notice, completes the scan normally with no timeout", function()
		local list = {}
		Agio.ClearLog()
		RunScan({ rows = list }, function(timers)
			local t0 = now
			local phases, seq, logs = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end, {
				{ at = t0 + 35, fn = function()
					AssertEq(Scanner.GetFullScanStatus().slow, true, "at 35 s the slow notice is up")
					AssertEq(BarLabel(), "No answer from the server, waiting", "the no-answer phase at 35 s")
				end },
				{ at = t0 + 40, fn = function()
					for i, row in ipairs(ManyRows(450)) do
						list[i] = row
					end
					Scanner.HandleReplicateListForTests()
				end },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(logs[1].data.phase, "waiting", "the bar shows while the request waits")
			AssertEq(#SlowLogs(), 1, "the slow notice was logged while the server was silent")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].outcome, "done", "the list is read: outcome done, not timeout")
			AssertEq(finished[1].source, "own", "the scan is ours")
			AssertEq(finished[1].items, 450, "every item of the list is recorded")
			AssertEq(#LogsNamed("fullscan.timeout"), 0, "no timeout is logged")
			AssertEq(Scanner.GetFullScanStatus().slow, false, "the slow notice is gone with the scan")
			AssertTrue(phases.processing and phases.writing, "the list went through processing and writing")
			AssertEq(toasts[#toasts].kind, "success", "the notice is the done one")
			now = t0
		end)
	end)

	Test("Full Scan slow notice: an answer before 30 s (empty or with rows) means the server answered: no slow notice", function()
		local list = {}
		Agio.ClearLog()
		RunScan({ rows = list }, function(timers)
			local t0 = now
			local _, seq = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end, {
				{ at = t0 + 5, fn = Replicate },
				{ at = t0 + 12, fn = function()
					for i, row in ipairs(TWO_ITEMS) do
						list[i] = row
					end
					Replicate()
				end },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "one show, one hide, then the finish notice")
			AssertEq(#SlowLogs(), 0, "no slow notice: the server answered before 30 s")
			AssertEq(#finished, 1, "one scan finished")
			AssertEq(finished[1].outcome, "done", "outcome done")
			now = t0
		end)
		RunScan({ rows = {} }, function(timers)
			local t0 = now
			local _, seq = DriveScan(timers, function()
				AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			end, {
				{ at = t0 + 5, fn = Replicate },
			})
			AssertEq(table.concat(seq, ","), "show,hide,toast", "an empty answer, then the timeout: one show, one hide, the notice")
			AssertEq(#SlowLogs(), 0, "an empty answer at 5 s is an answer: no slow notice at 30 s")
			AssertEq(finished[1].outcome, "empty", "the empty answer ends the scan as empty at the timeout")
			now = t0
		end)
	end)

	Test("Full Scan slow notice: a stale 30 s timer of an earlier scan never flags a new one, and a new wait starts unflagged", function()
		local list = {}
		Agio.ClearLog()
		RunScan({ rows = list }, function(timers)
			local t0 = now
			AssertEq(Scanner.StartFullScan(), true, "scan A starts")
			now = t0 + 5
			for i, row in ipairs(TWO_ITEMS) do
				list[i] = row
			end
			Scanner.HandleReplicateListForTests()
			FireSettle(timers)
			AssertEq(#finished, 1, "scan A ends as done")
			-- The cooldown of A is cleared for B; B waits for an empty answer.
			Agio.History365.EnsureDB().meta.lastFullScanAt = nil
			for i = #list, 1, -1 do
				list[i] = nil
			end
			now = t0 + 10
			AssertEq(Scanner.StartFullScan(), true, "scan B starts while A's 30 s timer is still armed")
			AssertEq(Scanner.GetFullScanStatus().slow, false, "B starts unflagged")
			FireTimer(timers, 30, t0 + 30)
			AssertEq(Scanner.GetFullScanStatus().slow, false, "A's stale timer does not flag B")
			AssertEq(#SlowLogs(), 0, "A's stale timer logs nothing")
			FireTimer(timers, 30, t0 + 40)
			AssertEq(Scanner.GetFullScanStatus().slow, true, "B's own 30 s timer flags B")
			AssertEq(#SlowLogs(), 1, "one slow log, for B")
			now = t0
		end)
	end)

	Test("Full Scan slow notice: the texts resolve in Spanish and English, the no-answer label and the 120 s notice", function()
		Locale("enUS")
		AssertEq(FullScanStatus.BarView(Status("waiting", { slow = true })).label, "No answer from the server, waiting", "no-answer phase in English")
		local offer = { outcome = "timeout", items = 0, durationSec = 120, source = "own", offerPageScan = true }
		AssertEq(FullScanStatus.FinishNotice(offer), "Full Scan: no answer in 120 s. Press Continue to read by pages.", "with Continue, in English")
		local msg, kind = FullScanStatus.FinishNotice({ outcome = "timeout", items = 0, durationSec = 120, source = "own" })
		AssertEq(msg, "Full Scan: no answer in 120 s. Try again later.", "timeout notice in English")
		AssertEq(kind, "warn", "the timeout notice stays a warning")
		Locale("esES")
		AssertEq(FullScanStatus.BarView(Status("waiting", { slow = true })).label, "Sin respuesta del servidor, esperando", "no-answer phase in Spanish")
		msg, kind = FullScanStatus.FinishNotice({ outcome = "timeout", items = 0, durationSec = 120, source = "own" })
		AssertEq(msg, "Full Scan sin respuesta en 120 s. Inténtalo más tarde.", "timeout notice in Spanish")
		AssertEq(FullScanStatus.FinishNotice(offer), "Full Scan sin respuesta en 120 s. Pulsa Continuar para leer por páginas.", "with Continue, in Spanish")
		AssertEq(kind, "warn", "the timeout notice stays a warning in Spanish")
		AssertEq(FullScanStatus.BarView(Status("waiting")).label, "Descargando subastas del servidor...", "without the flag the waiting phase is the normal one")
		Locale("enUS")
	end)

	-- ---------------------------------------------------------------------
	-- The Auction House closes while our request waits: the scan is cancelled at once, the later timers do nothing
	-- ---------------------------------------------------------------------

	Test("Full Scan cancel: closing the Auction House while our request waits cancels the scan at once, with one warning and cooldown from request time", function()
		local savedTime = _G.time
		local fakeTime = 1700009000
		_G.time = function() return fakeTime end
		local ok, err = pcall(function()
		RunScan({ rows = {} }, function(timers)
			local t0 = now
			Agio.ClearLog()
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			now = t0 + 12
			fakeTime = fakeTime + 12
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle at once")
			AssertEq(Scanner.GetFullScanStatus().slow, false, "no slow notice is left")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "cancelled", "outcome cancelled")
			AssertEq(finished[1].source, "own", "the cancelled scan is ours")
			AssertEq(#toasts, 1, "one notice")
			AssertEq(toasts[1].kind, "warn", "the cancel is a warning, not a failure")
			AssertEq(toasts[1].message, "Full Scan cancelled. You may have to wait 15 min for another.", "the cancelled notice")
			AssertEq(Scanner.GetFullScanStatus().remainingCooldown, 900 - 12, "cooldown counts from the request time")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label")
			AssertEq(fits.last.text, IdleBarText(), "with the last scan text")
			local logs = LogsNamed("fullscan.cancelled")
			AssertEq(#logs, 1, "one fullscan.cancelled log")
			AssertEq(logs[1].level, "info", "the cancel is logged at info")
			AssertEq(logs[1].data.reason, "ah_closed", "the reason is ah_closed")
			AssertEq(logs[1].duration, 12000, "the log carries the 12 s waited")
			-- The 120 s timeout and the 30 s slow notice were armed by the press: they do nothing now.
			RunTimers(timers)
			AssertEq(#finished, 1, "no timeout is announced after the cancel")
			AssertEq(#toasts, 1, "no timeout notice after the cancel")
			AssertEq(#LogsNamed("fullscan.timeout"), 0, "no timeout is logged")
			AssertEq(#LogsNamed("fullscan.slow"), 0, "no slow notice is logged")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "still idle")
			now = t0
		end)
		end)
		_G.time = savedTime
		if not ok then
			error(err, 0)
		end
	end)

	Test("Full Scan cancel: a finished list (2+ events, quiet >= 1.5x max gap) completes after the Auction House closes", function()
		local list = {}
		RunScan({ rows = list }, function(timers)
			local t0 = now
			Agio.ClearLog()
			for i, row in ipairs(ManyRows(450)) do
				list[i] = row
			end
			AssertEq(Scanner.StartFullScan(), true, "our own scan starts")
			Scanner.HandleReplicateListForTests()
			now = now + 0.1
			Scanner.HandleReplicateListForTests()
			now = now + 0.15
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the list settles: the scan is still waiting")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			AssertEq(Scanner.GetFullScanStatus().state, "waiting", "the close does not drop a finished list")
			AssertEq(#finished, 0, "nothing finished at the close")
			AssertEq(#LogsNamed("fullscan.cancelled"), 0, "no immediate cancel is logged")
			FireSettle(timers)
			AssertEq(Scanner.GetFullScanStatus().state, "processing", "the list is read once it settled")
			RunTimers(timers)
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "done", "the finished scan completes: outcome done")
			AssertEq(finished[1].items, 450, "every item read is recorded")
			AssertEq(#LogsNamed("fullscan.partial"), 0, "no partial completion is logged")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "the scan is idle at the end")
			now = t0
		end)
	end)

	Test("FullScanStatus cancel notice (#255 point 9): shows real remaining minutes", function()
		local msg = FullScanStatus.FinishNotice({ outcome = "cancelled", remainingCooldown = 420 })
		AssertTrue(type(msg) == "string" and msg:find("7", 1, true) ~= nil, "420 s left shows 7 min: " .. tostring(msg))
		local msg1 = FullScanStatus.FinishNotice({ outcome = "cancelled", remainingCooldown = 25 })
		AssertTrue(type(msg1) == "string" and msg1:find("1", 1, true) ~= nil, "25 s left shows 1 min: " .. tostring(msg1))
	end)

	Test("Full Scan cancel: closing the Auction House with no scan running does nothing", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			Agio.ClearLog()
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "still idle")
			AssertEq(#finished, 0, "nothing is announced")
			AssertEq(#toasts, 0, "no notice")
			AssertEq(#LogsNamed("fullscan.cancelled"), 0, "no cancel is logged")
			AssertEq(#LogsNamed("fullscan.timeout"), 0, "no timeout is logged")
		end)
	end)

	Test("Full Scan cancel: a list another addon requested is dropped at its settle once the Auction House has closed, never cancelled as ours", function()
		RunScan({ rows = TWO_ITEMS }, function(timers)
			Agio.ClearLog()
			Scanner.HandleReplicateListForTests()
			AssertEq(Scanner.GetFullScanStatus().source, "external", "the list of another addon settles")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
			FireSettle(timers)
			AssertEq(#finished, 0, "the list is dropped at its settle: no read and no scan announced")
			AssertEq(#LogsNamed("fullscan.cancelled"), 0, "no own cancel is logged")
			local dropped = LogsNamed("fullscan.external.dropped")
			AssertEq(dropped[#dropped].data.reason, Agio.Enums.PurchaseRefusal.AH_CLOSED, "the drop names the closed Auction House")
			AssertEq(Scanner.GetFullScanStatus().state, "idle", "idle after the drop")
		end)
	end)

	Test("Full Scan cancel: the cancelled notice resolves in Spanish and English and is a warning", function()
		Locale("enUS")
		local msg, kind = FullScanStatus.FinishNotice({ outcome = "cancelled", items = 0, durationSec = 12, source = "own" })
		AssertEq(msg, "Full Scan cancelled. You may have to wait 15 min for another.", "cancelled notice in English")
		AssertEq(kind, "warn", "a warning")
		Locale("esES")
		msg, kind = FullScanStatus.FinishNotice({ outcome = "cancelled", items = 0, durationSec = 12, source = "own" })
		AssertEq(msg, "Full Scan cancelado. Quizá debas esperar 15 min para otro.", "cancelled notice in Spanish")
		AssertEq(kind, "warn", "a warning in Spanish")
		Locale("enUS")
	end)

	Test("Full Scan timeout fallback (#231): real button sends browse queries, handles late/lost/empty/player search, never marks complete", function()
		Locale("enUS")
		local savedApi = {
			Has = Agio.AH.Api.Has,
			GetBrowseResults = Agio.AH.Api.GetBrowseResults,
			HasFullBrowseResults = Agio.AH.Api.HasFullBrowseResults,
			IsMessageSystemReady = Agio.AH.Api.IsMessageSystemReady,
		}
		local savedRecordFor = Agio.HouseLatest and Agio.HouseLatest.RecordFor
		local savedMarkFull = Agio.HouseLatest and Agio.HouseLatest.MarkFullScan
		local savedMarkDay = Agio.UsualPrice and Agio.UsualPrice.MarkScanDay
		local savedOpenHouse, savedClient = Agio.AH.GetOpenHouseKey, _G.C_AuctionHouse

		local browseSent, moreSent = 0, 0
		local browseResults = {}
		local hasFull = false
		local recorded = {}
		local markFullCalled, markDayCalled = false, false

		local function Restore()
			Agio.AH.Api.Has = savedApi.Has
			_G.C_AuctionHouse = savedClient
			Agio.AH.Api.GetBrowseResults = savedApi.GetBrowseResults
			Agio.AH.Api.HasFullBrowseResults = savedApi.HasFullBrowseResults
			Agio.AH.Api.IsMessageSystemReady = savedApi.IsMessageSystemReady
			if Agio.HouseLatest then
				Agio.HouseLatest.RecordFor = savedRecordFor
				Agio.HouseLatest.MarkFullScan = savedMarkFull
			end
			if Agio.UsualPrice then
				Agio.UsualPrice.MarkScanDay = savedMarkDay
			end
			Agio.AH.GetOpenHouseKey = savedOpenHouse
		end

		local ok, err = pcall(function()
			Agio.AH.Api.Has = function(name)
				if name == "SendBrowseQuery" or name == "RequestMoreBrowseResults" or name == "HasFullBrowseResults" then
					return true
				end
				return savedApi.Has and savedApi.Has(name) or false
			end
			_G.C_AuctionHouse = {
				SendBrowseQuery = function() browseSent = browseSent + 1 end,
				RequestMoreBrowseResults = function() moreSent = moreSent + 1 end,
			}
			Agio.AH.Api.GetBrowseResults = function()
				return browseResults
			end
			Agio.AH.Api.HasFullBrowseResults = function()
				return hasFull
			end
			Agio.AH.Api.IsMessageSystemReady = function()
				return true
			end
			Agio.AH.GetOpenHouseKey = function()
				return "horde"
			end
			if Agio.HouseLatest then
				Agio.HouseLatest.RecordFor = function(house, key, price)
					recorded[key] = price
				end
				Agio.HouseLatest.MarkFullScan = function()
					markFullCalled = true
				end
			end
			if Agio.UsualPrice then
				Agio.UsualPrice.MarkScanDay = function()
					markDayCalled = true
				end
			end

			RunScan({ rows = TWO_ITEMS, readable = false }, function(timers)
				local btn = scanBtn
				-- 1. Trigger 120 s timeout -> Continue; never starts by itself
				AssertEq(Scanner.StartFullScan(), true, "scan starts")
				for _, t in ipairs(timers) do
					if t.sec == 120 then t.cb() end
				end
				local st = Scanner.GetFullScanStatus()
				AssertEq(st.offerPageScan, true, "offerPageScan is true after 120 s timeout")
				AssertEq(browseSent, 0, "no browse sent before player click")
				AssertEq(FullScanStatus.ButtonLocked(st), false, "button unlocked for offer")
				AssertEq(FullScanStatus.ButtonLabel(st), "Continue", "button says Continue")

				-- 2. Click the REAL window button -> sends SendBrowseQuery
				AssertTrue(btn:IsEnabled(), "button is enabled before click")
				btn:GetScript("OnClick")(btn)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "page scan running")
				AssertEq(browseSent, 1, "clicking Scan pages sends SendBrowseQuery")
				AssertEq(FullScanStatus.ButtonLabel(Scanner.GetFullScanStatus()), "Stop", "button says Stop")

				-- 3. Player sends a browse query mid-scan -> its answer MUST NOT be recorded as ours
				local prevRecorded = 0
				for _ in pairs(recorded) do prevRecorded = prevRecorded + 1 end
				Agio.AH.Query.Browse("player search", nil, nil, "browse")
				browseResults = {
					{ itemKey = { itemID = 9999, itemLevel = 0, itemSuffix = 0 }, minPrice = 77777, totalQuantity = 5 },
				}
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				-- The player's query ends the reading (rule 1): it never consumes that answer nor starts again by itself.
				AssertEq(prevRecorded, 0, "nothing recorded before our own answer")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "the player's browse query ends the reading")
				AssertEq(finished[#finished].outcome, "cancelled", "it did not finish")
				AssertEq(finished[#finished].items, 0, "and saved nothing")
				RunTimers(timers)
				AssertEq(browseSent, 2, "it does not start again by itself")
				AssertEq(FullScanStatus.ButtonLabel(Scanner.GetFullScanStatus()), "Continue", "Continue stays")

				-- 4. Continue starts from page 1, with a suffix and a commodity. The answer of the player's first query never came, so
				-- the reading waits until it is lost (15 s) before it asks.
				now = now + 16
				btn:GetScript("OnClick")(btn)
				AssertEq(browseSent, 3, "the click sends the browse query again")
				browseResults = {
					{ itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 200 },
					{ itemKey = { itemID = 1234, itemLevel = 10, itemSuffix = 42 }, minPrice = 5000, totalQuantity = 2 },
				}
				hasFull = false
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				-- minPrice MUST NOT be divided by totalQuantity!
				AssertEq(recorded["i:2589"], 100, "commodity minPrice kept as unit price (not divided by 200)")
				AssertEq(recorded["i:1234:42"], 5000, "the suffix keeps its own key and the unit price is intact")
				AssertEq(moreSent, 1, "requested next page with RequestMoreBrowseResults")

				-- 5. Page 2 arrives with HasFullBrowseResults == true -> finishes without MarkFullScan
				browseResults = {
					{ itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 200 },
					{ itemKey = { itemID = 1234, itemLevel = 10, itemSuffix = 42 }, minPrice = 5000, totalQuantity = 2 },
					{ itemKey = { itemID = 10620, itemLevel = 0, itemSuffix = 0 }, minPrice = 800, totalQuantity = 40 },
				}
				hasFull = true
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
				AssertEq(recorded["i:10620"], 800, "page 2 item recorded")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "page scan ended on last page")
				AssertEq(markFullCalled, false, "page scan must never call MarkFullScan")
				AssertEq(markDayCalled, false, "page scan must never call MarkScanDay")

				-- 6. Empty initial browse ends cleanly as empty
				Scanner.SetOfferPageScanForTests(true)
				btn:GetScript("OnClick")(btn)
				browseResults = {}
				hasFull = true
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "empty browse ends cleanly")
				AssertEq(finished[#finished].outcome, "empty", "empty outcome emitted")

				-- 7. Lost answer retries twice (bounded) then ends with failed + warning notice
				local beforeLost = browseSent
				Scanner.SetOfferPageScanForTests(true)
				btn:GetScript("OnClick")(btn)
				for _ = 1, 3 do
					now = now + 16 -- the answer counts as lost after 15 s: only then is the first query sent again
					for i = #timers, 1, -1 do
						if timers[i].sec == 10 then
							local cb = timers[i].cb
							timers[i].sec = -1
							cb()
							break
						end
					end
				end
				now = now + 16
				AssertEq(browseSent - beforeLost, 3, "1 initial + 2 retries = 3 attempts")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "stopped cleanly after bounded retries")
				AssertEq(finished[#finished].outcome, "failed", "failed outcome on lost answers")
				local timeoutMsg, timeoutKind = FullScanStatus.FinishNotice(finished[#finished])
				AssertEq(timeoutKind, "warn", "lost-answer notice is warn")
				AssertTrue(timeoutMsg:find("did not answer", 1, true) ~= nil, "clear lost-answer notice")

				-- 8. Stop button works even while the Sniper is active (B1) and never calls MarkFullScan
				Scanner.SetOfferPageScanForTests(true)
				btn:GetScript("OnClick")(btn)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "page scan started")
				local savedSniper = Agio.MODULES and Agio.MODULES.SniperEngine
				Agio.MODULES = Agio.MODULES or {}
				Agio.MODULES.SniperEngine = { IsActive = function() return true end }
				btn:GetScript("OnClick")(btn)
				Agio.MODULES.SniperEngine = savedSniper
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "Stop button stops page scan even while Sniper runs")
				AssertEq(finished[#finished].outcome, "cancelled", "Stop emits cancelled")
				AssertEq(markFullCalled, false, "Stop never calls MarkFullScan")

				-- 8b. The first player browse query ends the reading, and the later ones do not announce it again
				now = now + 16 -- the query of the stopped reading got no answer: it is lost by now
				Scanner.SetOfferPageScanForTests(true)
				btn:GetScript("OnClick")(btn)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "page scan started for the player's queries")
				local endsBefore = #finished
				Agio.AH.Query.Browse("p1", nil, nil, "browse")
				Agio.AH.Query.Browse("p2", nil, nil, "browse")
				Agio.AH.Query.Browse("p3", nil, nil, "browse")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "page scan ends with the player's browse")
				AssertEq(finished[#finished].outcome, "cancelled", "the end is cancelled")
				AssertEq(#finished - endsBefore, 1, "one end for three queries")

				-- 9. Late EMPTY replicate list leaves offer/pages untouched (B5); late READABLE list stops them
				now = now + 16
				Scanner.SetOfferPageScanForTests(true)
				btn:GetScript("OnClick")(btn)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "page scan active")
				-- RunScan was created with readable = false: late empty/unreadable list must NOT cancel page scan
				Scanner.HandleReplicateListForTests()
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "unreadable/empty late list keeps page scan running")
				local savedCanRead = Api.CanReadReplicated
				Api.CanReadReplicated = function() return true end
				Scanner.HandleReplicateListForTests()
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "its first event does not: the list may still be refused")
				FireSettle(timers)
				RunTimers(timers)
				Api.CanReadReplicated = savedCanRead
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "late readable full list stops page scan")
				AssertEq(Scanner.GetFullScanStatus().offerPageScan, false, "late readable full list clears offer")

				-- 10. Per-house memory state & closing during page scan keeps Continue (#231)
				Scanner.ResetForTests()
				local house = "horde"
				Agio.AH.GetOpenHouseKey = function() return house end
				Agio.History365.EnsureDB().meta.lastFullScanAt = _G.time()
				Scanner.SetOfferPageScanForTests("closed", "horde")
				AssertEq(FullScanStatus.ButtonLabel(Scanner.GetFullScanStatus()), "Continue", "horde shows Continue")
				local tipClosed = FullScanStatus.TooltipText(Scanner.GetFullScanStatus())
				AssertTrue(tipClosed:find("cut off", 1, true) ~= nil, "tooltip explains cut scan: " .. tostring(tipClosed))
				AssertTrue(tipClosed:find("Continue will read by pages", 1, true) ~= nil, "tooltip explains Continue action")
				house = "neutral"
				AssertEq(FullScanStatus.ButtonLabel(Scanner.GetFullScanStatus()), "Full Scan", "other house does not show Continue")
				house = "horde"
				-- Closing AH while reading by pages keeps Continue
				now = now + 16
				btn:GetScript("OnClick")(btn)
				AssertEq(Scanner.GetFullScanStatus().pageScan, "running", "page scan running")
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "AH close stops page scan")
				AssertEq(Scanner.GetFullScanStatus().unfinished, "pages", "AH close keeps Continue offered")
				-- With a free turn the button is Full Scan, unless a Full Scan got no answer (see the Continue tests below)
				Agio.History365.EnsureDB().meta.lastFullScanAt = nil
				for _, left in ipairs({ "pages", "closed" }) do
					Scanner.SetOfferPageScanForTests(left, "horde")
					local free = Scanner.GetFullScanStatus()
					AssertEq(free.offerPageScan, false, left .. ": nothing is offered")
					AssertEq(FullScanStatus.ButtonLabel(free), "Full Scan", left .. ": the button is Full Scan")
					AssertEq(FullScanStatus.TooltipText(free):find("Continue", 1, true), nil, left .. ": the tooltip offers no Continue")
				end
			end)
		end)
		Restore()
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------
	-- Continue (#231): each case starts at the window's button and at a real end of the scan, never at a test seam
	-- ---------------------------------------------------------------------

	-- Runs fn(ctl, timers) with a house that opens and closes, a clock and a browse that only counts its requests.
	local function WithContinue(opts, fn)
		local savedHouse, savedTime = Agio.AH.GetOpenHouseKey, _G.time
		local saved = { Has = Api.Has, SendBrowseQuery = Api.SendBrowseQuery, GetBrowseResults = Api.GetBrowseResults,
			HasFullBrowseResults = Api.HasFullBrowseResults, IsMessageSystemReady = Api.IsMessageSystemReady }
		local t0 = now
		local ctl = { house = "horde", clock = 1700009000, browses = 0, replicates = 0 }
		Agio.AH.GetOpenHouseKey = function() return ctl.house end
		_G.time = function() return ctl.clock end
		Api.Has = function(name)
			if name == "SendBrowseQuery" or name == "HasFullBrowseResults" then
				return true
			end
			return saved.Has(name)
		end
		Api.SendBrowseQuery = function()
			ctl.browses = ctl.browses + 1
			return true
		end
		Api.GetBrowseResults = function()
			return { { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 20 } }
		end
		Api.HasFullBrowseResults = function() return true end
		Api.IsMessageSystemReady = function() return true end
		function ctl.Wait(sec)
			now, ctl.clock = now + sec, ctl.clock + sec
		end
		function ctl.Close()
			ctl.house = nil
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		end
		function ctl.Open(house)
			ctl.house = house
			Gate.SetStateForTests(true, false)
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
		end
		function ctl.Click()
			AssertTrue(scanBtn:IsEnabled(), "the button takes the click")
			scanBtn:GetScript("OnClick")(scanBtn)
		end
		function ctl.Label()
			return scanBtn._label:GetText()
		end
		-- The turn is spent from now, as after another addon's request, and the window reads it.
		function ctl.SpendTurn()
			Agio.History365.EnsureDB().meta.lastFullScanAt = ctl.clock
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
		end
		local ok, err = pcall(RunScan, opts, function(timers)
			local replicate = Api.ReplicateItems
			Api.ReplicateItems = function()
				ctl.replicates = ctl.replicates + 1
				return replicate()
			end
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			fn(ctl, timers)
		end)
		for name, orig in pairs(saved) do
			Api[name] = orig
		end
		Agio.AH.GetOpenHouseKey, _G.time, now = savedHouse, savedTime, t0
		Locale("enUS")
		if not ok then
			error(err, 0)
		end
	end

	-- The 120 s of a request pass without an answer.
	local function NoAnswer(ctl, timers)
		ctl.Click()
		ctl.Wait(120)
		for _, t in ipairs(timers) do
			if t.sec == 120 and not t.fired then
				t.fired = true
				t.cb()
			end
		end
	end

	-- The Auction House closes 12 s after the press, before the list arrives.
	local function CutScan(ctl)
		ctl.Click()
		ctl.Wait(12)
		ctl.Close()
	end

	Test("Full Scan Continue (#231): a scan cut by closing keeps Continue for its house only, and the click reads by pages", function()
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl)
			AssertEq(ctl.Label(), "Full Scan", "a normal button first")
			CutScan(ctl)
			ctl.Open("neutral")
			AssertEq(ctl.Label(), "Full Scan", "another house does not show Continue")
			ctl.Close()
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "the house of the cut scan does")
			AssertEq(ctl.browses, 0, "nothing starts by itself")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()),
				"The scan was cut off when the Auction House closed. Continue will read by pages.\nYou can scan again in 15 min.", "the tooltip in English")
			Locale("esES")
			Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus())
			AssertEq(ctl.Label(), "Continuar", "the label in Spanish")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):match("^[^\n]+"),
				"El escaneo se cortó al cerrar la subasta. Continuar leerá por páginas.", "the tooltip in Spanish")
			Locale("enUS")
			ctl.Click()
			AssertEq(ctl.browses, 1, "the turn is spent: the click sends a normal search")
			AssertEq(ctl.replicates, 1, "and does not ask for the full list again")
			AssertEq(ctl.Label(), "Stop", "the button stops the reading")
		end)
	end)

	Test("Full Scan Continue (#231): with the turn free again the button is a Full Scan that asks for the full list", function()
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl)
			CutScan(ctl)
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "Continue while the turn is spent")
			ctl.Wait(900)
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Full Scan", "a normal Full Scan once it is free")
			ctl.Click()
			AssertEq(ctl.replicates, 2, "the click asks for the full list again")
			AssertEq(ctl.browses, 0, "without a search")
		end)
	end)

	-- The window reads the status again, as it does each second while the button can change by itself.
	local function Tick(timers)
		local last = nil
		for _, t in ipairs(timers) do
			if t.sec == 1 and not t.fired then last = t end
		end
		AssertTrue(last ~= nil, "the window waits to read the status again")
		last.fired = true
		last.cb()
	end

	Test("Full Scan Continue (#231): after no answer the button, its tooltip and the notice offer Continue until 15 min after the request", function()
		win:Show() -- a hidden window does not read the status by itself
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl, timers)
			NoAnswer(ctl, timers)
			AssertEq(ctl.Label(), "Continue", "the button")
			AssertEq(#toasts, 2, "the start and the end, one notice each")
			AssertEq(toasts[2].message, "Full Scan: no answer in 120 s. Press Continue to read by pages.", "the notice")
			AssertEq(finished[1].offerPageScan, true, "the end says that the button has it")
			AssertEq(Scanner.GetFullScanStatus().remainingCooldown, 0, "Agio does not know the turn as spent")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()),
				"The server did not answer in 120 s. Continue will read by pages.", "the tooltip says nothing of the turn")
			ctl.Wait(779)
			Tick(timers)
			AssertEq(ctl.Label(), "Continue", "899 s after the request")
			ctl.Wait(1)
			Tick(timers)
			AssertEq(ctl.Label(), "Full Scan", "900 s after the request the button changes by itself")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):find("Continue", 1, true), nil, "and its tooltip")
			ctl.Click()
			AssertEq(ctl.replicates, 2, "one click asks for the full list again")
			AssertEq(ctl.browses, 0, "without a search")
		end)
		win:Hide()
	end)

	Test("Full Scan Continue (#231): the time after no answer is of its house, and another addon's request only makes it longer", function()
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl, timers)
			NoAnswer(ctl, timers)
			ctl.Close()
			ctl.Open("neutral")
			AssertEq(ctl.Label(), "Full Scan", "another house")
			ctl.Close()
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "the house of the request")
			ctl.Wait(600)
			ctl.SpendTurn()
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()),
				"The server did not answer in 120 s. Continue will read by pages.\nYou can scan again in 15 min.", "a wait that Agio knows is told")
			ctl.Wait(899)
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "the turn is still spent")
			ctl.Wait(1)
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Full Scan", "and then free")
		end)
	end)

	Test("Full Scan Continue (#231): an unfinished page reading goes back to Full Scan when the turn is free, with one click", function()
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl)
			CutScan(ctl)
			ctl.Open("horde")
			ctl.Click()
			ctl.Close()
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "the reading did not finish and the turn is spent")
			ctl.Wait(900)
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Full Scan", "the turn is free")
			ctl.Click()
			AssertEq(ctl.replicates, 2, "one click asks for the full list")
			AssertEq(ctl.browses, 1, "and reads no page")
		end)
	end)

	Test("Full Scan Continue (#231): after no answer it reads by pages, and closing in the middle offers it again", function()
		WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl, timers)
			NoAnswer(ctl, timers)
			AssertEq(ctl.Label(), "Continue", "no answer in 120 s offers Continue")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):match("^[^\n]+"),
				"The server did not answer in 120 s. Continue will read by pages.", "the tooltip in English")
			Locale("esES")
			AssertEq(FullScanStatus.TooltipText(Scanner.GetFullScanStatus()):match("^[^\n]+"),
				"El servidor no respondió en 120 s. Continuar leerá por páginas.", "the tooltip in Spanish")
			Locale("enUS")
			ctl.Click()
			AssertEq(ctl.browses, 1, "the click reads by pages")
			ctl.Close()
			AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", "the close ends the reading")
			ctl.Open("horde")
			AssertEq(ctl.Label(), "Continue", "Continue again")
			ctl.Click()
			AssertEq(ctl.browses, 2, "the pages start again")
			AssertEq(ctl.replicates, 1, "the full list is not asked for again")
		end)
	end)

	Test("Full Scan Continue (#231): a reading that ends or that the player stops goes back to Full Scan", function()
		for _, case in ipairs({ "finished", "stopped" }) do
			WithContinue({ rows = TWO_ITEMS, readable = false }, function(ctl, timers)
				NoAnswer(ctl, timers)
				ctl.Click()
				AssertEq(ctl.Label(), "Stop", case .. ": reading")
				if case == "finished" then
					Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				else
					ctl.Click()
				end
				AssertEq(Scanner.GetFullScanStatus().pageScan, "idle", case .. ": the reading is over")
				AssertEq(ctl.Label(), "Full Scan", case .. ": no Continue is left")
			end)
		end
	end)

	Test("Full Scan Continue (#231): a list cut while it arrives offers it, a list that was complete at the close does not", function()
		for _, case in ipairs({ { events = 1, label = "Continue" }, { events = 2, label = "Full Scan" } }) do
			WithContinue({ rows = TWO_ITEMS }, function(ctl, timers)
				ctl.Click()
				for _ = 1, case.events do
					ctl.Wait(0.1)
					Scanner.HandleReplicateListForTests()
				end
				if case.events > 1 then
					ctl.Wait(0.4)
				end
				ctl.Close()
				FireSettle(timers)
				RunTimers(timers)
				AssertEq(finished[1].outcome, case.events > 1 and "done" or "cancelled", case.events .. " events: how the scan ended")
				ctl.Open("horde")
				AssertEq(ctl.Label(), case.label, case.events .. " events: the button")
			end)
		end
	end)

	-- Put the client back for the tests that run after this file.
	_G.CreateFrame, _G.GetTime, _G.GetLocale, _G.UIParent = realCreateFrame, realGetTime, realGetLocale, realUIParent
	Agio.Kit.Notify = realNotify
end
