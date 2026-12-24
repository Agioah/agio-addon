-- Tests of the identification frame of an Agio_QA capture (Core/CaptureFrame.lua, Core/Capture.lua; issue #98). The code
-- encoding and the geometry are checked on values. The frame is checked through a capture run on a synthetic catalog with
-- fake frames: it is on screen when Screenshot() runs, hidden after the client answers, and the item records its code and
-- its rects. Loaded by tests/run.lua after tests/qa_tester.lua, which has loaded the QA addon's files.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	local Frame = QA.CaptureFrame
	local Capture = QA.Capture

	AssertTrue(Frame ~= nil and Capture ~= nil, "the capture frame and the capture are loaded")

	Test("QA capture code: 12 bits of index, then the checksum index % 16 in 4 bits, and the code reads back", function()
		AssertEq(Frame.Code(1), 17, "index 1 is 0x001 with checksum 1")
		AssertEq(Frame.Code(240), 3840, "index 240 is 0xF00 with checksum 0")
		AssertEq(Frame.Code(4095), 4095 * 16 + 15, "the largest index keeps its checksum")
		AssertEq(Frame.Code(0), nil, "index 0 has no code")
		AssertEq(Frame.Code(4096), nil, "index 4096 does not fit in 12 bits")
		AssertEq(Frame.Code(2.5), nil, "a fraction has no code")
		for _, index in ipairs({ 1, 2, 15, 16, 17, 31, 240, 255, 4095 }) do
			AssertEq(Frame.Decode(Frame.Code(index)), index, "decode round trip of " .. index)
		end
		AssertEq(Frame.Decode(Frame.Code(5) + 1), nil, "a wrong checksum is not a capture code")
		AssertEq(Frame.Decode(-1), nil, "a negative value is not a capture code")
	end)

	Test("QA capture code: the squares are the index bits (most significant first) and then the checksum bits", function()
		local bits = Frame.Bits(Frame.Code(240))
		AssertEq(#bits, 16, "16 squares")
		local expected240 = { 0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0 }
		for k = 1, 16 do
			AssertEq(bits[k], expected240[k], "square " .. k .. " of index 240")
		end
		local expected17 = { 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1 }
		local bits17 = Frame.Bits(Frame.Code(17))
		for k = 1, 16 do
			AssertEq(bits17[k], expected17[k], "square " .. k .. " of index 17")
		end
	end)

	Test("QA capture frame: 5 px padding, 8 px border and a 28 px header above the window, in physical pixels", function()
		local g = Frame.Geometry({ left = 400, bottom = 300, width = 500, height = 400 })
		AssertEq(g.subject.left, 400, "the subject is the window")
		AssertEq(g.inner.left, 395, "inner left is 5 px outside the window")
		AssertEq(g.inner.bottom, 295, "inner bottom is 5 px below the window")
		AssertEq(g.inner.width, 510, "inner width is the window plus 5 px each side")
		AssertEq(g.inner.height, 438, "inner height adds the 5 px bottom padding, the 28 px header and the 5 px top padding")
		AssertEq(g.outer.left, 387, "outer left is the border outside the inner rect")
		AssertEq(g.outer.bottom, 287, "outer bottom is the border below the inner rect")
		AssertEq(g.outer.width, 526, "outer width adds the 8 px border on both sides")
		AssertEq(g.outer.height, 454, "outer height adds the 8 px border on both sides")
		AssertEq(Frame.LAYOUT.border, 8, "border thickness")
		AssertEq(Frame.LAYOUT.pad, 5, "padding")
		AssertEq(Frame.LAYOUT.header, 28, "header height")
		AssertEq(Frame.LAYOUT.color, "8000FF", "the purple is #8000FF, never the viewer's #FF00FF")
	end)

	Test("QA capture frame: with no window the subject is the screen minus a 60 px margin", function()
		local savedPhys = _G.GetPhysicalScreenSize
		_G.GetPhysicalScreenSize = function() return 1920, 1080 end
		local s = Frame.ScreenSubject()
		_G.GetPhysicalScreenSize = savedPhys
		AssertEq(s.left, 60, "left margin")
		AssertEq(s.bottom, 60, "bottom margin")
		AssertEq(s.width, 1800, "width minus the margins")
		AssertEq(s.height, 960, "height minus the margins")
	end)

	-- A widget of the client's frame API for the run: any method is a no-op, Show, Hide and IsShown keep their state.
	local function FakeWidget()
		local w = { _shown = false }
		return setmetatable(w, {
			__index = function(_, key)
				if key == "Show" then
					return function(self)
						self._shown = true
					end
				elseif key == "Hide" then
					return function(self)
						self._shown = false
					end
				elseif key == "IsShown" then
					return function(self)
						return self._shown
					end
				elseif key == "GetEffectiveScale" then
					return function()
						return 1
					end
				elseif key == "CreateTexture" or key == "CreateFontString" then
					return function()
						return FakeWidget()
					end
				end
				return function() end
			end,
		})
	end

	local function Near(a, b)
		return type(a) == "number" and math.abs(a - b) < 1e-6
	end

	Test("QA capture pixel scale: physical pixels per UI unit are the effective scale times the physical height over 768", function()
		local savedPhys, savedParent = _G.GetPhysicalScreenSize, _G.UIParent
		_G.UIParent = { GetEffectiveScale = function() return 1 end }
		_G.GetPhysicalScreenSize = function() return 3440, 1440 end
		AssertTrue(Near(Frame.PixelScale(), 1.875), "1440 px high at scale 1 is 1.875 physical pixels per unit")
		AssertTrue(Near(Frame.PixelScale(2), 3.75), "a frame of effective scale 2 is twice that")
		_G.GetPhysicalScreenSize = function() return 1920, 1080 end
		AssertTrue(Near(Frame.PixelScale(1), 1080 / 768), "1080 px high is 1080 / 768 at scale 1")
		_G.UIParent = { GetEffectiveScale = function() return 0.64 end }
		_G.GetPhysicalScreenSize = function() return 3440, 1440 end
		AssertTrue(Near(Frame.PixelScale(), 0.64 * 1.875), "UIParent's effective scale is used when none is given")
		_G.GetPhysicalScreenSize = function() return 3440, 0 end
		AssertEq(Frame.PixelScale(1.5), 1.5, "a zero physical height falls back to the effective scale alone")
		_G.GetPhysicalScreenSize = nil
		AssertEq(Frame.PixelScale(1.5), 1.5, "no GetPhysicalScreenSize falls back to the effective scale alone")
		_G.UIParent, _G.GetPhysicalScreenSize = savedParent, savedPhys
	end)

	-- A widget that records the size and the position of the regions it creates (the frame and its textures).
	local function RecordingWidget(record)
		local w = { _shown = false }
		return setmetatable(w, {
			__index = function(_, key)
				if key == "Show" then
					return function(self)
						self._shown = true
					end
				elseif key == "Hide" then
					return function(self)
						self._shown = false
					end
				elseif key == "IsShown" then
					return function(self)
						return self._shown
					end
				elseif key == "SetSize" then
					return function(self, width, height)
						self.width, self.height = width, height
					end
				elseif key == "SetPoint" then
					return function(self, _, _, _, x, y)
						self.x, self.y = x, y
					end
				elseif key == "GetEffectiveScale" then
					return function()
						return 1
					end
				elseif key == "CreateTexture" then
					return function()
						local texture = RecordingWidget(record)
						record[#record + 1] = texture
						return texture
					end
				elseif key == "CreateFontString" then
					return function()
						return FakeWidget()
					end
				end
				return function() end
			end,
		})
	end

	Test("QA capture frame: on a 3440x1440 screen the frame and its squares are sized in physical pixels, not in effective scale", function()
		local saved = {
			CreateFrame = _G.CreateFrame,
			UIParent = _G.UIParent,
			GetPhysicalScreenSize = _G.GetPhysicalScreenSize,
		}
		local record, overlayFrame = {}, nil
		local ok, err = pcall(function()
			_G.GetPhysicalScreenSize = function()
				return 3440, 1440
			end
			_G.UIParent = RecordingWidget({})
			_G.CreateFrame = function()
				overlayFrame = RecordingWidget(record)
				return overlayFrame
			end
			-- The frame may already be built by an earlier test; then it is shown through its recorded regions only.
			local geometry = Frame.Geometry({ left = 400, bottom = 300, width = 500, height = 400 })
			AssertTrue(Frame.Show(geometry, "layout", Frame.Code(3)), "the frame is shown on a 3440x1440 screen")
			Frame.Hide()
		end)
		_G.CreateFrame, _G.UIParent, _G.GetPhysicalScreenSize = saved.CreateFrame, saved.UIParent, saved.GetPhysicalScreenSize
		AssertTrue(ok, "the frame is shown: " .. tostring(err))

		local s = 1.875
		local layout = Frame.LAYOUT
		local squares = {}
		for _, texture in ipairs(record) do
			if Near(texture.width, layout.square / s) and Near(texture.height, layout.square / s) then
				squares[#squares + 1] = texture
			end
		end
		AssertEq(#squares, 16, "sixteen squares are 12 physical pixels wide (6.4 units at 1.875 pixels per unit)")
		table.sort(squares, function(a, b)
			return a.x < b.x
		end)
		for k, texture in ipairs(squares) do
			local expected = (layout.border + layout.codeLeft + (k - 1) * (layout.square + layout.squareGap)) / s
			AssertTrue(Near(texture.x, expected), "square " .. k .. " starts at its physical offset divided by the pixel scale")
		end
		AssertTrue(overlayFrame ~= nil, "the overlay was built in this test")
		if overlayFrame then
			AssertTrue(Near(overlayFrame.width, 526 / s), "the outer frame is 526 physical pixels wide")
			AssertTrue(Near(overlayFrame.height, 454 / s), "the outer frame is 454 physical pixels high")
		end
	end)

	Test("QA capture run: the frame is on screen when Screenshot() runs, hidden after the answer, and the items record it", function()
		local saved = {
			CreateFrame = _G.CreateFrame,
			UIParent = _G.UIParent,
			Screenshot = _G.Screenshot,
			C_Timer = _G.C_Timer,
			GetPhysicalScreenSize = _G.GetPhysicalScreenSize,
			GetCVar = _G.GetCVar,
			SetCVar = _G.SetCVar,
			AgioQADB = _G.AgioQADB,
			Catalog = QA.Catalog,
			Get = Agio.Config.Get,
			Set = Agio.Config.Set,
			Notify = Agio.Kit and Agio.Kit.Notify,
		}

		local queue, shots, hiddenAfterAnswer = {}, {}, {}
		local store = { uiLanguage = "en" }
		local win = {
			_shown = true,
			IsShown = function(self)
				return self._shown
			end,
			GetLeft = function()
				return 400
			end,
			GetBottom = function()
				return 300
			end,
			GetWidth = function()
				return 500
			end,
			GetHeight = function()
				return 400
			end,
			GetEffectiveScale = function()
				return 1
			end,
		}

		local ok, err = pcall(function()
			_G.CreateFrame = function()
				return FakeWidget()
			end
			_G.UIParent = FakeWidget()
			_G.GetPhysicalScreenSize = function()
				return 3440, 1536
			end
			_G.GetCVar = function(name)
				if name == "screenshotFormat" then
					return "png"
				elseif name == "uiScale" then
					return "0.64"
				end
				return nil
			end
			_G.SetCVar = function() end
			_G.C_Timer = {
				After = function(_, fn)
					queue[#queue + 1] = fn
				end,
			}
			_G.Screenshot = function()
				shots[#shots + 1] = Frame.IsShown()
				return true
			end
			_G.AgioQADB = {}
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			if Agio.Kit then
				Agio.Kit.Notify = function() end
			end
			-- One synthetic test: it shows a window, which the frame frames. The run takes it in the three looks (one per navigation).
			QA.Catalog = {
				{
					id = "synthetic_frame",
					name = "t_ah_buy_rows",
					run = function()
						QA.active.mainFrame = win
					end,
				},
			}

			local started = Capture.Start()
			AssertTrue(started, "the run starts")
			local answered, guard = 0, 0
			while Capture.Running() and guard < 500 do
				guard = guard + 1
				local fn = table.remove(queue, 1)
				if fn then
					fn()
				end
				while answered < #shots do
					answered = answered + 1
					Capture.OnShotEvent("SCREENSHOT_SUCCEEDED")
					hiddenAfterAnswer[#hiddenAfterAnswer + 1] = Frame.IsShown()
				end
			end
		end)
		local captures = _G.AgioQADB and _G.AgioQADB.captures

		_G.CreateFrame, _G.UIParent = saved.CreateFrame, saved.UIParent
		_G.Screenshot, _G.C_Timer = saved.Screenshot, saved.C_Timer
		_G.GetPhysicalScreenSize, _G.GetCVar, _G.SetCVar = saved.GetPhysicalScreenSize, saved.GetCVar, saved.SetCVar
		_G.AgioQADB = saved.AgioQADB
		QA.Catalog = saved.Catalog
		Agio.Config.Get, Agio.Config.Set = saved.Get, saved.Set
		if Agio.Kit then
			Agio.Kit.Notify = saved.Notify
		end
		AssertTrue(ok, "the capture run ran: " .. tostring(err))

		AssertEq(#shots, 3, "one screenshot per look (three looks, one test, Spanish)")
		for i = 1, #shots do
			AssertEq(shots[i], true, "the frame is on screen when Screenshot() runs (" .. i .. ")")
		end
		AssertEq(hiddenAfterAnswer[1], false, "the frame is hidden right after the first answer")
		AssertEq(hiddenAfterAnswer[#hiddenAfterAnswer], false, "the frame is hidden right after the last answer")
		AssertEq(Frame.IsShown(), false, "no frame is left on screen after the run")

		AssertTrue(captures ~= nil and captures.state == "done", "the run finished")
		AssertEq(#captures.items, 3, "three items recorded")
		local first, second = captures.items[1], captures.items[2]
		AssertEq(first.seq, 1, "the first capture is number 1 of the run")
		AssertEq(second.seq, 2, "the second capture is number 2 of the run")
		AssertEq(first.nav, "tabs", "the first capture is in bottom tabs")
		AssertEq(first.lang, "es", "the first capture is Spanish")
		AssertEq(second.lang, "es", "the second capture is Spanish too: Spanish is the default language of a run")
		AssertEq(second.nav, "side", "then the side bar")
		AssertEq(captures.items[3].nav, "rail", "then the icon rail")
		AssertEq(first.code, Frame.Code(1), "the first item records the code of its number")
		AssertEq(second.code, Frame.Code(2), "the second item records the code of its number")
		AssertEq(Frame.Decode(second.code), 2, "the code reads back to the number")
		AssertTrue(type(first.title) == "string" and first.title ~= "", "the item records the test's title")
		AssertTrue(type(first.variation) == "string" and first.variation ~= "", "the item records the variation")
		AssertEq(captures.pixelScale, 2, "the run records the pixel scale: 1536 px high at scale 1 is 2 pixels per unit")
		AssertEq(first.rect.left, 800, "the window rect is recorded in physical pixels (400 units x 2)")
		AssertEq(first.rect.width, 1000, "the window width is recorded in physical pixels (500 units x 2)")
		AssertEq(first.frame.outer.left, 787, "outer left in physical pixels")
		AssertEq(first.frame.outer.bottom, 587, "outer bottom in physical pixels")
		AssertEq(first.frame.outer.width, 1026, "outer width in physical pixels")
		AssertEq(first.frame.outer.height, 854, "outer height in physical pixels")
		AssertEq(first.frame.inner.left, 795, "inner left in physical pixels")
		AssertEq(first.frame.inner.height, 838, "inner height in physical pixels")
	end)

	Test("QA capture stop: Stop ends the run, restores the settings, hides the frame and ignores the timers in flight", function()
		local saved = {
			CreateFrame = _G.CreateFrame,
			UIParent = _G.UIParent,
			Screenshot = _G.Screenshot,
			C_Timer = _G.C_Timer,
			GetPhysicalScreenSize = _G.GetPhysicalScreenSize,
			GetCVar = _G.GetCVar,
			SetCVar = _G.SetCVar,
			AgioQADB = _G.AgioQADB,
			Catalog = QA.Catalog,
			Get = Agio.Config.Get,
			Set = Agio.Config.Set,
			Notify = Agio.Kit and Agio.Kit.Notify,
		}
		local queue, shots = {}, {}
		local savedWindow = QA.Window
		local store = { uiLanguage = "en", uiNavigation = "side", uiVariation = "noche" }
		local win = {
			IsShown = function() return true end,
			GetLeft = function() return 400 end,
			GetBottom = function() return 300 end,
			GetWidth = function() return 500 end,
			GetHeight = function() return 400 end,
			GetEffectiveScale = function() return 1 end,
		}
		local ok, err = pcall(function()
			_G.CreateFrame = function() return FakeWidget() end
			_G.UIParent = FakeWidget()
			_G.GetPhysicalScreenSize = function() return 3440, 1536 end
			_G.GetCVar = function(name)
				if name == "screenshotFormat" then
					return "png"
				elseif name == "uiScale" then
					return "0.64"
				end
				return nil
			end
			_G.SetCVar = function() end
			_G.C_Timer = {
				After = function(_, fn)
					queue[#queue + 1] = fn
				end,
			}
			_G.Screenshot = function()
				shots[#shots + 1] = Frame.IsShown()
				return true
			end
			_G.AgioQADB = {}
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			if Agio.Kit then
				Agio.Kit.Notify = function() end
			end
			QA.Window = { Show = function() end, Resume = function() end, Refresh = function() end }
			QA.Catalog = {
				{
					id = "synthetic_stop",
					name = "t_ah_buy_rows",
					run = function()
						QA.active.mainFrame = win
					end,
				},
			}
			AssertTrue(Capture.Start(), "the run starts")
			local guard = 0
			while #shots == 0 and guard < 60 do
				guard = guard + 1
				local fn = table.remove(queue, 1)
				if fn then
					fn()
				end
			end
			AssertEq(#shots, 1, "one screenshot is in flight")
			AssertTrue(Frame.IsShown(), "the identification frame is on screen for it")
			AssertTrue(Capture.Running(), "the run is in progress")
			AssertTrue(Capture.Stop(), "Stop ends the running capture")
			AssertEq(Capture.Running(), false, "the run is no longer in progress")
			AssertEq(Frame.IsShown(), false, "the identification frame is hidden")
			local captures = _G.AgioQADB.captures
			AssertEq(captures.state, "stopped", "the run records that the player stopped it")
			AssertEq(#captures.items, 0, "the capture in flight is not recorded")
			AssertEq(captures.okCount, 0, "no image is counted")
			AssertEq(store.uiLanguage, "en", "the player's language is restored")
			AssertEq(store.uiNavigation, "side", "the player's navigation is restored")
			AssertTrue(Capture.HasResult(), "the stopped run can be saved")
			AssertEq(Capture.Stop(), false, "Stop with no run in progress does nothing")
			for _ = 1, #queue + 4 do
				local fn = table.remove(queue, 1)
				if fn then
					fn()
				end
			end
			AssertEq(#shots, 1, "no screenshot is requested after Stop")
			AssertEq(_G.AgioQADB.captures.state, "stopped", "the stopped state is unchanged")
		end)
		_G.CreateFrame, _G.UIParent = saved.CreateFrame, saved.UIParent
		_G.Screenshot, _G.C_Timer = saved.Screenshot, saved.C_Timer
		_G.GetPhysicalScreenSize, _G.GetCVar, _G.SetCVar = saved.GetPhysicalScreenSize, saved.GetCVar, saved.SetCVar
		_G.AgioQADB = saved.AgioQADB
		QA.Catalog = saved.Catalog
		QA.Window = savedWindow
		Agio.Config.Get, Agio.Config.Set = saved.Get, saved.Set
		if Agio.Kit then
			Agio.Kit.Notify = saved.Notify
		end
		AssertTrue(ok, "the stop test ran: " .. tostring(err))
	end)

	Test("QA capture subject: a toast or modal subject is framed when there is no main window", function()
		local savedMain, savedSubject = QA.active.mainFrame, QA.active.subject
		local subject = {
			shown = true,
			IsShown = function(self)
				return self.shown
			end,
		}
		QA.active.mainFrame = nil
		QA.active.subject = subject
		AssertEq(QA.CaptureSubject(), subject, "the shown subject is the capture frame's subject")
		subject.shown = false
		AssertEq(QA.CaptureSubject(), nil, "a hidden subject is not framed")
		QA.active.mainFrame, QA.active.subject = savedMain, savedSubject
	end)

	-- The index of a catalog test by its id.
	local function IndexOf(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		error("no QA test " .. tostring(id))
	end

	-- A frame as the client gives it: userdata, not a table (newproxy), with the frame methods a capture reads.
	local function ClientFrame(shown, left)
		local ud = newproxy(true)
		local state = { shown = shown, left = left }
		getmetatable(ud).__index = {
			IsShown = function() return state.shown end,
			Show = function() state.shown = true end,
			Hide = function() state.shown = false end,
			GetLeft = function() return state.left end,
			GetBottom = function() return 300 end,
			GetWidth = function() return 200 end,
			GetHeight = function() return 100 end,
			GetEffectiveScale = function() return 1 end,
			GetScale = function() return 1 end,
			SetScale = function() end,
			SetSize = function() end,
			GetParent = function() return nil end,
			GetNumPoints = function() return 0 end,
			ClearAllPoints = function() end,
			SetPoint = function() end,
		}
		return ud, state
	end

	-- A minimal frame API for a toast or a modal: every method is a no-op, Show and Hide keep the shown state, and each texture
	-- or font string is another such widget (the same stand-in as the toast tests of tests/qa_tester.lua).
	local function Widget()
		local w = { _shown = false }
		return setmetatable(w, {
			__index = function(self, key)
				-- A field of the addon (_name) is not in the frame API: it reads nil until the code sets it.
				if type(key) == "string" and key:sub(1, 1) == "_" then
					return nil
				end
				if key == "Show" then
					return function(s) s._shown = true end
				elseif key == "Hide" then
					return function(s) s._shown = false end
				elseif key == "IsShown" then
					return function(s) return s._shown == true end
				elseif key == "GetStringHeight" then
					return function() return 14 end
				elseif key == "GetStringWidth" or key == "GetWidth" then
					return function() return 200 end
				elseif key == "GetHeight" then
					return function() return 40 end
				elseif key == "GetEffectiveScale" or key == "GetScale" then
					return function() return 1 end
				elseif key == "GetLeft" or key == "GetBottom" then
					return function() return 100 end
				elseif key == "GetText" then
					return function() return "" end
				elseif key == "GetFrameLevel" then
					return function() return 1 end
				elseif key == "GetNumPoints" then
					return function() return 0 end
				elseif key == "CreateTexture" or key == "CreateFontString" or key == "CreateFrame" then
					return function() return Widget() end
				end
				return function() end
			end,
		})
	end

	-- Runs fn with a frame API and a UIParent for it, then puts the real ones back and closes what the test opened.
	local function WithFrameApi(fn)
		local savedCreate, savedUI = _G.CreateFrame, _G.UIParent
		_G.CreateFrame = function() return Widget() end
		_G.UIParent = Widget()
		local ok, err = pcall(fn)
		QA.Dismiss()
		Agio.Kit.ClearToasts()
		_G.CreateFrame, _G.UIParent = savedCreate, savedUI
		if not ok then
			error(err, 0)
		end
	end

	Test("QA capture subject: a userdata frame (the client's frame type) that a test registers is the subject, shown", function()
		local ud = ClientFrame(true, 100)
		local index = #QA.Catalog + 1
		QA.Catalog[index] = {
			id = "synthetic_userdata_subject",
			name = "t_toast_info",
			run = function(ctx)
				ctx.subject(ud)
			end,
		}
		local ok, err = pcall(function()
			QA.RunTest(index)
			AssertTrue(QA.SubjectRegistered(), "the test registered its frame")
			AssertTrue(QA.CaptureSubject() == ud, "a userdata frame is the subject the capture frames")
		end)
		QA.Close()
		QA.Catalog[index] = nil
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA capture subject: a toast registered after Notify is the visible toast, the one the capture frames", function()
		WithFrameApi(function()
			QA.RunTest(IndexOf("toast_info"))
			AssertEq(QA.active.status, "shown", "the toast test runs (toasts are on in the harness)")
			AssertTrue(QA.SubjectRegistered(), "the toast test registers its toast")
			local toast = Agio.Kit.GetVisibleToastFrame()
			AssertTrue(toast ~= nil and toast:IsShown(), "the toast is on screen when the test has run")
			AssertTrue(QA.CaptureSubject() == toast, "the capture frames that toast")
		end)
	end)

	Test("QA capture subject: the AH ask modal frames its visible modal", function()
		WithFrameApi(function()
			QA.RunTest(IndexOf("ah_ask_modal"))
			AssertEq(QA.active.status, "shown", "the ask modal test runs")
			AssertTrue(QA.SubjectRegistered(), "the ask modal test registers its modal")
			local modal = Agio.Kit.GetModalFrame()
			AssertTrue(modal ~= nil and modal:IsShown(), "the modal is shown when the test has run")
			AssertTrue(QA.CaptureSubject() == modal, "the capture frames the modal alone")
		end)
	end)

	Test("QA: a test starts with the leftover modal, dialog and toasts of the player or an earlier test closed", function()
		WithFrameApi(function()
			local modal = Agio.Kit.ShowModal({ severity = "warn", title = "leftover", message = "leftover" })
			AssertTrue(modal ~= nil and modal:IsShown(), "a modal is open before the test")
			local dlg = Agio.Theme.Dialog.Show({ title = "leftover", body = "leftover" })
			AssertTrue(dlg ~= nil and dlg._closed == false, "a dialog is open before the test")
			Agio.Kit.Notify("leftover toast", "warn", 5)
			AssertTrue(Agio.Kit.GetVisibleToastFrame() ~= nil, "a toast is visible before the test")
			local index = #QA.Catalog + 1
			QA.Catalog[index] = {
				id = "synthetic_overlay_clean",
				name = "t_toast_info",
				run = function() end,
			}
			local ok, err = pcall(QA.RunTest, index)
			QA.Catalog[index] = nil
			if not ok then
				error(err, 0)
			end
			AssertEq(QA.active.status, "shown", "the test runs")
			AssertTrue(not modal:IsShown(), "the leftover modal is closed before the test")
			AssertTrue(dlg._closed == true, "the leftover dialog is closed before the test")
			AssertEq(Agio.Kit.GetVisibleToastFrame(), nil, "the leftover toast is cleared before the test")
		end)
	end)

	Test("QA capture rect: a frame without a rect yet is read one frame later, and nothing is drawn before", function()
		local queued = {}
		local savedTimer = _G.C_Timer
		_G.C_Timer = {
			After = function(_, fn)
				queued[#queued + 1] = fn
			end,
		}
		local reads = 0
		local frame = {
			GetLeft = function()
				reads = reads + 1
				return reads >= 2 and 900 or nil
			end,
			GetBottom = function() return 300 end,
			GetWidth = function() return 200 end,
			GetHeight = function() return 100 end,
			GetEffectiveScale = function() return 1 end,
		}
		local got = "unset"
		local ok, err = pcall(function()
			Capture.ReadRect(frame, function(rect)
				got = rect
			end)
			AssertEq(got, "unset", "the first read is not ready, so the capture waits")
			AssertEq(#queued, 1, "the read is scheduled one frame later")
			queued[1]()
			AssertTrue(type(got) == "table", "the rect is read on the next frame")
			AssertTrue(got.width ~= nil and got.height ~= nil, "the rect has its size")
		end)
		_G.C_Timer = savedTimer
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA capture rect: a frame that is never laid out gives nil after one frame, and no read when there is no frame", function()
		local queued = {}
		local savedTimer = _G.C_Timer
		_G.C_Timer = {
			After = function(_, fn)
				queued[#queued + 1] = fn
			end,
		}
		local never = {
			GetLeft = function() return nil end,
			GetBottom = function() return nil end,
			GetWidth = function() return 200 end,
			GetHeight = function() return 100 end,
			GetEffectiveScale = function() return 1 end,
		}
		local got = "unset"
		local ok, err = pcall(function()
			Capture.ReadRect(never, function(rect)
				got = rect
			end)
			queued[1]()
			AssertEq(got, nil, "after the second read the rect is still nil")
			local none = "unset"
			Capture.ReadRect(nil, function(rect)
				none = rect
			end)
			AssertEq(none, nil, "a nil frame is answered at once with nil")
			AssertEq(#queued, 1, "a nil frame schedules nothing")
		end)
		_G.C_Timer = savedTimer
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA capture: a test that registered a subject with no rect logs a warn, a framed rect or no subject does not", function()
		local warns = {}
		local realLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			if mod == "qa" and evt == "capture.whole_screen" then
				warns[#warns + 1] = level
			end
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(function()
			AssertEq(Capture.WarnWholeScreen({ subjectRegistered = true, rect = nil, index = 1, seq = 1, testId = "toast_info" }), true,
				"a registered subject without a rect warns")
			AssertEq(Capture.WarnWholeScreen({ subjectRegistered = true, rect = { left = 1 } }), false, "a framed subject does not warn")
			AssertEq(Capture.WarnWholeScreen({ subjectRegistered = false, rect = nil }), false,
				"no registered subject (a notice frames the screen) does not warn")
		end)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
		AssertEq(#warns, 1, "exactly one warn")
		AssertEq(warns[1], "warn", "the warn is logged at warn level")
	end)
end
