-- Tests of the flat test palette of the QA captures (issue #227): Core/FlatColours.lua, the flat flag of each capture, the run
-- that sets and puts back the colours (finish, stop, error, look change), and the configuration that is never written.
-- Loaded by tests/run.lua after tests/qa_matrix.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	local Capture = QA.Capture
	local Flat = QA.FlatColours

	AssertTrue(Flat ~= nil and Capture ~= nil and QA.FlatPalette ~= nil, "the flat colours, the capture and the palette are loaded")

	-- The chart and status tokens that the palette never replaces.
	local KEPT = { "acc", "on", "good", "bad", "hist", "warn", "info" }

	local function Look(name)
		return Agio.ThemeData.variations[name]
	end

	local function SameColour(a, b)
		return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a
	end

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

	-- Saves the globals and the configuration a run touches; the returned function puts them back.
	local function SaveRunGlobals()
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
			Palette = QA.FlatPalette,
			Notify = Agio.Kit and Agio.Kit.Notify,
			Window = QA.Window,
		}
		if Agio.Kit then
			Agio.Kit.Notify = function() end
		end
		-- The QA window is not built here: the run only needs its calls to be skipped.
		QA.Window = nil
		return function()
			QA.Window = saved.Window
			if Agio.Kit then
				Agio.Kit.Notify = saved.Notify
			end
			_G.CreateFrame, _G.UIParent = saved.CreateFrame, saved.UIParent
			_G.Screenshot, _G.C_Timer = saved.Screenshot, saved.C_Timer
			_G.GetPhysicalScreenSize, _G.GetCVar, _G.SetCVar = saved.GetPhysicalScreenSize, saved.GetCVar, saved.SetCVar
			_G.AgioQADB = saved.AgioQADB
			QA.Catalog = saved.Catalog
			Agio.Config.Get, Agio.Config.Set = saved.Get, saved.Set
			QA.FlatPalette = saved.Palette
		end
	end

	Test("flat colours: the palette names are colour tokens of the look and leave the chart and status tokens out", function()
		local tokens = Look("noche").colors
		for token in pairs(QA.FlatPalette.colors) do
			AssertTrue(tokens[token] ~= nil, token .. " is a colour token of Agio.ThemeData")
			for _, kept in ipairs(KEPT) do
				AssertTrue(token ~= kept, token .. " keeps the look's colour")
			end
		end
		for token in pairs(tokens) do
			local isKept = false
			for _, kept in ipairs(KEPT) do
				isKept = isKept or token == kept
			end
			if not isKept then
				AssertTrue(QA.FlatPalette.colors[token] ~= nil, token .. " has a flat colour")
			end
		end
	end)

	Test("flat colours: Apply sets the palette over the look in memory, clears gradients and shadows, and Restore gives back the same tables", function()
		local look = Look("noche")
		local origColors, origGradients, origShadows = look.colors, look.gradients, look.shadows
		local origAcc = { r = origColors.acc.r, g = origColors.acc.g, b = origColors.acc.b, a = origColors.acc.a }
		local origShellR = origColors.shell.r
		AssertTrue(next(origShadows.wsh) ~= nil, "the look has a soft shadow to clear")

		AssertEq(Flat.Apply("noche"), true, "the palette applies to the look")
		AssertEq(Flat.Active(), "noche", "the flat look is noche")
		AssertEq(look.colors.shell.r, QA.FlatPalette.colors.shell.r, "the surface takes the palette colour")
		AssertTrue(look.colors ~= origColors, "the colours are a new table while flat")
		AssertTrue(SameColour(look.colors.acc, origAcc), "the chart colour keeps the look's own value")
		AssertEq(look.colors.acc, origColors.acc, "the chart colour is the same table")
		AssertEq(next(look.gradients), nil, "no gradients while flat")
		AssertEq(next(look.shadows.wsh), nil, "no soft window shadow while flat")
		AssertEq(next(look.shadows.psh), nil, "no soft panel shadow while flat")
		AssertEq(origShadows.wsh[1] ~= nil, true, "the look's own shadow table is not changed")
		AssertEq(origColors.shell.r, origShellR, "the look's own colours are not changed")

		AssertEq(Flat.Restore(), true, "the flat colours are removed")
		AssertEq(look.colors, origColors, "the colours table is the one the look had")
		AssertEq(look.gradients, origGradients, "the gradients table is the one the look had")
		AssertEq(look.shadows, origShadows, "the shadows table is the one the look had")
		AssertEq(Flat.Active(), nil, "nothing is flat after Restore")
		AssertEq(Flat.Restore(), false, "a second Restore has nothing to put back")
	end)

	Test("flat colours: a change of look restores the previous look before the new one is set", function()
		local noche, jade = Look("noche"), Look("jade")
		local nocheColors, jadeColors = noche.colors, jade.colors
		AssertEq(Flat.Apply("noche"), true, "noche is flat")
		AssertEq(Flat.Apply("jade"), true, "then jade is flat")
		AssertEq(Flat.Active(), "jade", "the flat look is jade")
		AssertEq(noche.colors, nocheColors, "noche is back to its own colours")
		AssertTrue(jade.colors ~= jadeColors, "jade is the flat one")
		AssertEq(Flat.Apply("jade"), true, "the same look stays flat")
		Flat.Restore()
		AssertEq(jade.colors, jadeColors, "jade is back to its own colours too")
	end)

	Test("flat colours: a missing look or palette applies nothing, and the look is left as it was", function()
		local saved = QA.FlatPalette
		local colours = Look("noche").colors
		AssertEq(Flat.Apply("no-such-look"), false, "an unknown look is refused")
		QA.FlatPalette = nil
		local ok = Flat.Apply("noche")
		QA.FlatPalette = saved
		AssertEq(ok, false, "a missing palette is refused")
		AssertEq(Flat.Active(), nil, "nothing is flat after a refusal")
		AssertEq(Look("noche").colors, colours, "the colours are the look's own")
	end)

	Test("flat colours: the configuration and the saved data are never written by the palette", function()
		local writes = 0
		local savedSet = Agio.Config.Set
		local savedDb = _G.AgioQADB
		Agio.Config.Set = function(...)
			writes = writes + 1
			return savedSet(...)
		end
		_G.AgioQADB = {}
		local ok, err = pcall(function()
			Flat.Apply("noche")
			Flat.Restore()
		end)
		Agio.Config.Set = savedSet
		local dbAfter = _G.AgioQADB
		_G.AgioQADB = savedDb
		AssertTrue(ok, "apply and restore ran: " .. tostring(err))
		AssertEq(writes, 0, "no configuration write")
		AssertEq(next(dbAfter), nil, "no saved data is written")
	end)

	Test("flat capture: the plan is flat by default, and the switch and the flag of each capture are the player's", function()
		local plan = Capture.ForTests.Plan(nil)
		AssertTrue(#plan > 0, "the plan has captures")
		AssertEq(plan[1].flat, true, "the first capture is flat by default")
		AssertEq(Capture.ForTests.Plan(nil, false)[1].flat, false, "a plan asked for the real colours is not flat")
		AssertEq(Capture.Flat(), true, "the QA window's switch is on by default")
		Capture.SetFlat(false)
		AssertEq(Capture.Flat(), false, "the switch is off after the player turns it off")
		Capture.SetFlat(true)
		AssertEq(Capture.Flat(), true, "and on again")
	end)

	Test("flat capture run: the captures are flat when asked, each records its flag, and the colours are back when the run ends", function()
		local restore = SaveRunGlobals()
		local queue, flatAtShot, shots, answered = {}, {}, 0, 0
		local look = Look("noche")
		local origColors = look.colors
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
				shots = shots + 1
				flatAtShot[#flatAtShot + 1] = Flat.Active()
				return true
			end
			_G.AgioQADB = {}
			local store = { uiLanguage = "en", uiVariation = "noche", uiNavigation = "tabs" }
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			QA.Catalog = {
				{ id = "synthetic_flat", name = "t_ah_buy_rows", run = function() end },
			}
			AssertEq(Capture.Start(nil, true), true, "the flat run starts")
			local guard = 0
			while Capture.Running() and guard < 500 do
				guard = guard + 1
				local fn = table.remove(queue, 1)
				if fn then
					fn()
				end
				while answered < shots and Capture.Running() do
					answered = answered + 1
					Capture.OnShotEvent("SCREENSHOT_SUCCEEDED")
				end
			end
		end)
		local captures = _G.AgioQADB and _G.AgioQADB.captures
		restore()
		AssertTrue(ok, "the flat run ran: " .. tostring(err))
		AssertEq(shots, 3, "three captures, one per look")
		for i = 1, shots do
			AssertEq(flatAtShot[i] ~= nil, true, "capture " .. i .. " is taken with the flat colours on")
		end
		AssertEq(captures.state, "done", "the run finished")
		for _, item in ipairs(captures.items) do
			AssertEq(item.flat, true, "each capture records that it is flat")
		end
		AssertEq(Flat.Active(), nil, "nothing is flat after the run")
		AssertEq(look.colors, origColors, "the look's own colours are back")
	end)

	Test("flat capture run: the real-colour run records flat = false and never applies the palette", function()
		local restore = SaveRunGlobals()
		local queue, flatAtShot, shots, answered = {}, {}, 0, 0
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
				shots = shots + 1
				flatAtShot[#flatAtShot + 1] = Flat.Active()
				return true
			end
			_G.AgioQADB = {}
			local store = { uiLanguage = "es", uiVariation = "noche", uiNavigation = "tabs" }
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			QA.Catalog = {
				{ id = "synthetic_real", name = "t_ah_buy_rows", run = function() end },
			}
			AssertEq(Capture.Start(nil, false), true, "the real-colour run starts")
			local guard = 0
			while Capture.Running() and guard < 500 do
				guard = guard + 1
				local fn = table.remove(queue, 1)
				if fn then
					fn()
				end
				while answered < shots and Capture.Running() do
					answered = answered + 1
					Capture.OnShotEvent("SCREENSHOT_SUCCEEDED")
				end
			end
		end)
		local captures = _G.AgioQADB and _G.AgioQADB.captures
		restore()
		AssertTrue(ok, "the real-colour run ran: " .. tostring(err))
		AssertEq(shots, 3, "three captures")
		for i = 1, shots do
			AssertEq(flatAtShot[i], nil, "capture " .. i .. " is taken with the look's own colours")
		end
		for _, item in ipairs(captures.items) do
			AssertEq(item.flat, false, "each capture records that it is not flat")
		end
	end)

	Test("flat capture stop: Stop puts the flat colours back at once", function()
		local restore = SaveRunGlobals()
		local queue, shots = {}, 0
		local look = Look("noche")
		local origColors = look.colors
		local ok, err = pcall(function()
			_G.CreateFrame = function()
				return FakeWidget()
			end
			_G.UIParent = FakeWidget()
			_G.GetPhysicalScreenSize = function()
				return 3440, 1536
			end
			_G.GetCVar = function()
				return "png"
			end
			_G.SetCVar = function() end
			_G.C_Timer = {
				After = function(_, fn)
					queue[#queue + 1] = fn
				end,
			}
			_G.Screenshot = function()
				shots = shots + 1
				return true
			end
			_G.AgioQADB = {}
			local store = { uiLanguage = "es", uiVariation = "noche", uiNavigation = "tabs" }
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			QA.Catalog = {
				{ id = "synthetic_stop", name = "t_ah_buy_rows", run = function() end },
			}
			AssertEq(Capture.Start(nil, true), true, "the run starts")
			local fn = table.remove(queue, 1)
			if fn then
				fn()
			end
			AssertEq(Flat.Active(), "noche", "the first capture is flat while it waits for its answer")
			AssertEq(Capture.Stop(), true, "the run is stopped")
			AssertEq(Flat.Active(), nil, "Stop puts the flat colours back")
		end)
		restore()
		AssertTrue(ok, "the run was stopped: " .. tostring(err))
		AssertEq(look.colors, origColors, "the look's own colours are back after Stop")
	end)

	Test("flat capture error: a palette that cannot be set stops the run and leaves the look's colours in place", function()
		local restore = SaveRunGlobals()
		local shots = 0
		local look = Look("noche")
		local origColors = look.colors
		local ok, err = pcall(function()
			_G.CreateFrame = function()
				return FakeWidget()
			end
			_G.UIParent = FakeWidget()
			_G.GetPhysicalScreenSize = function()
				return 3440, 1536
			end
			_G.GetCVar = function()
				return "png"
			end
			_G.SetCVar = function() end
			_G.C_Timer = {
				After = function(_, fn)
					fn()
				end,
			}
			_G.Screenshot = function()
				shots = shots + 1
				return true
			end
			_G.AgioQADB = {}
			local store = { uiLanguage = "es", uiVariation = "noche", uiNavigation = "tabs" }
			Agio.Config.Get = function(key)
				return store[key]
			end
			Agio.Config.Set = function(key, value)
				store[key] = value
			end
			QA.Catalog = {
				{ id = "synthetic_error", name = "t_ah_buy_rows", run = function() end },
			}
			QA.FlatPalette = nil
			Capture.Start(nil, true)
		end)
		local captures = _G.AgioQADB and _G.AgioQADB.captures
		restore()
		AssertTrue(ok, "the run returned without an error: " .. tostring(err))
		AssertEq(shots, 0, "no capture is taken on the look's colours instead")
		AssertEq(captures.state, "aborted", "the run stops and says so")
		AssertEq(Flat.Active(), nil, "nothing is left flat")
		AssertEq(look.colors, origColors, "the look's own colours are back")
	end)
end
