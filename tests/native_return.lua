-- Offline tests for the back-to-Agio icon (Agio.NativeReturn, UI/NativeReturn.lua; docs/spec/03 "Back to Agio", 04 and 08
-- section 3b): one icon beside the game's close button, shown only while the module is on and the window is not parked,
-- the click that returns to Agio (repeated), the module off, no field written on the game's frame and no hook, the quiet
-- degrade without a close button, and the profession icon (open, raise, and the toast when there is no profession data).
-- Only fake frames are used: no client frame and no real window. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local NR = Agio.NativeReturn
	local NP = Agio.NativePanels
	assert(NR and NP and Agio.Theme and Agio.Theme.Icons, "native return: the piece, NativePanels and the theme icons load first")

	-- A fake client frame. A child is shown when its own flag and its parent's are on, as the client shows a child frame.
	local function Texture()
		local t = { alpha = 1 }
		function t:SetTexture(path) self.texture = path end
		function t:SetTexCoord() end
		function t:SetVertexColor() end
		function t:SetAlpha(a) self.alpha = a end
		function t:GetAlpha() return self.alpha end
		function t:SetAllPoints() end
		function t:SetSize() end
		function t:SetPoint() end
		return t
	end

	local function Frame(name, parent)
		local f = { name = name, parent = parent, flag = true, points = {}, level = 5, scripts = {}, textures = {}, raises = 0 }
		function f:IsShown() return self.flag and (self.parent == nil or self.parent:IsShown()) end
		function f:Show() self.flag = true end
		function f:Hide() self.flag = false end
		function f:SetSize() end
		function f:SetPoint(...) self.points[#self.points + 1] = { ... } end
		function f:ClearAllPoints() self.points = {} end
		function f:GetPoint() local p = self.points[1] if p then return p[1], p[2], p[3], p[4], p[5] end end
		function f:GetFrameLevel() return self.level end
		function f:SetFrameLevel(level) self.level = level end
		function f:RegisterForClicks() end
		function f:SetScript(event, fn) self.scripts[event] = fn end
		function f:CreateTexture()
			local t = Texture()
			self.textures[#self.textures + 1] = t
			return t
		end
		function f:Raise() self.raises = self.raises + 1 end
		function f:IsClampedToScreen() return false end
		function f:SetClampedToScreen() end
		function f:GetAlpha() return 1 end
		function f:SetAlpha() end
		function f:EnableMouse() end
		function f:GetName() return self.name end
		return f
	end

	-- The game's window with its close button (a child of the window), as the Blizzard windows have it.
	local function Window(name, withClose)
		local w = Frame(name)
		if withClose then
			w.CloseButton = Frame("CloseButton", w)
		end
		return w
	end

	local function Keys(t)
		local out = {}
		for k, v in pairs(t) do
			out[#out + 1] = tostring(k) .. ":" .. type(v)
		end
		table.sort(out)
		return table.concat(out, ",")
	end

	-- Runs body with the client's frame calls faked. `created` counts the frames made, `hooks` the secure hooks asked for.
	local function WithClient(body)
		local saved = { _G.CreateFrame, _G.hooksecurefunc, _G.UIParent, _G.InCombatLockdown }
		local env = { created = 0, hooks = 0 }
		_G.CreateFrame = function(kind, name, parent)
			env.created = env.created + 1
			return Frame(name or kind, parent)
		end
		_G.hooksecurefunc = function() env.hooks = env.hooks + 1 end
		_G.UIParent = Frame("UIParent")
		_G.InCombatLockdown = function() return false end
		local ok, err = pcall(body, env)
		_G.CreateFrame, _G.hooksecurefunc, _G.UIParent, _G.InCombatLockdown = saved[1], saved[2], saved[3], saved[4]
		if not ok then
			error(err, 0)
		end
	end

	-- The icon of a handle: the one the piece drew.
	local function Attach(window, opts)
		local def = { key = "test", window = window, tooltip = "Volver a Agio", onClick = function() end }
		for k, v in pairs(opts or {}) do
			def[k] = v
		end
		return NR.Attach(def)
	end

	Test("Back to Agio: one icon beside the close button, inside the game's window, with Agio's own mark", function()
		WithClient(function()
			local window = Window("GameWindow", true)
			local handle = Attach(window)
			AssertTrue(handle ~= nil, "the window has a close button: the icon is drawn")
			local btn = handle.button
			AssertEq(btn.parent, window, "the icon is a child of the game's window: it moves, scales and hides with it")
			local p = btn.points[1]
			AssertEq(p[1], "RIGHT", "anchored on its right edge")
			AssertEq(p[2], window.CloseButton, "to the close button")
			AssertEq(p[3], "LEFT", "at the close button's left edge")
			AssertEq(p[4], -4, "with a small gap")
			AssertEq(btn.level, window.level + 10, "drawn above the window's own parts")
			AssertEq(btn.textures[1].texture, Agio.Theme.Icons.Get("minimap_mark"), "Agio's own mark, no WoW icon")
			AssertEq(Agio.Strings.T("ah", "ah_return_tip") ~= "ah_return_tip", true, "the tooltip texts exist in the strings")
		end)
	end)

	Test("Back to Agio: one icon per window, and a second attach returns the same one", function()
		WithClient(function(env)
			local window = Window("GameWindow", true)
			local first = Attach(window)
			local second = Attach(window)
			AssertEq(second, first, "the same handle comes back")
			AssertEq(env.created, 1, "one frame was made")
		end)
	end)

	Test("Back to Agio: shown only while the window is on screen, not parked and the module is on", function()
		WithClient(function()
			local window = Window("GameWindow", true)
			local on = true
			local handle = Attach(window, {
				isOn = function() return on end,
				isParked = function() return NP.IsParked(window) end,
			})
			local btn = handle.button
			AssertEq(btn:IsShown(), true, "shown beside the window that is on screen")
			AssertEq(NP.Park(window), true, "Agio parks the game's window")
			AssertEq(btn:IsShown(), false, "hidden while the window is parked")
			AssertEq(NP.Unpark(window), true, "the game's window comes back")
			AssertEq(btn:IsShown(), true, "shown again")
			window:Hide()
			AssertEq(btn:IsShown(), false, "hidden with the game's window")
			window:Show()
			AssertEq(btn:IsShown(), true, "and shown with it again")
			on = false
			handle.Refresh()
			AssertEq(btn:IsShown(), false, "hidden when the module is off")
			on = true
			handle.Refresh()
			AssertEq(btn:IsShown(), true, "shown when the module is on again")
		end)
	end)

	Test("Back to Agio: a click gives the game's window back to Agio, the session stays, and it works any number of times", function()
		WithClient(function()
			local window = Window("GameWindow", true)
			local agio = Frame("AgioWindow")
			agio:Hide()
			local returns = 0
			local handle = Attach(window, {
				isOn = function() return true end,
				isParked = function() return NP.IsParked(window) end,
				onClick = function()
					-- What the module does on return: park the game's window again and show Agio's window.
					returns = returns + 1
					NP.Park(window)
					agio:Show()
				end,
			})
			local btn = handle.button
			for round = 1, 3 do
				AssertEq(btn:IsShown(), true, "round " .. round .. ": the icon is shown while the game's window is up")
				btn.scripts.OnClick()
				AssertEq(returns, round, "round " .. round .. ": the click ran once")
				AssertEq(NP.IsParked(window), true, "round " .. round .. ": the game's window is parked")
				AssertEq(window.points[#window.points][4], -5000, "round " .. round .. ": moved off screen, not hidden")
				AssertEq(window:IsShown(), true, "round " .. round .. ": the house session window is not closed")
				AssertEq(agio:IsShown(), true, "round " .. round .. ": Agio's window is shown")
				AssertEq(btn:IsShown(), false, "round " .. round .. ": the icon is hidden while Agio holds the window")
				-- The native icon of the module (the game's window back): Agio's window hides and the icon is shown again.
				NP.Unpark(window)
				agio:Hide()
				AssertEq(btn:IsShown(), true, "round " .. round .. ": the game's window is back, the icon shows again")
			end
			NP.Unpark(window)
		end)
	end)

	Test("Back to Agio: a failing click is logged and does not raise", function()
		WithClient(function()
			local window = Window("GameWindow", true)
			local handle = Attach(window, { onClick = function() error("boom") end })
			local ok = pcall(handle.button.scripts.OnClick)
			AssertEq(ok, true, "the error stays in the click's guard")
		end)
	end)

	Test("Back to Agio: the piece never writes a field on the game's frames and hooks none", function()
		WithClient(function(env)
			local window = Window("GameWindow", true)
			local close = window.CloseButton
			local beforeWindow, beforeClose = Keys(window), Keys(close)
			local handle = Attach(window, { isOn = function() return true end, onClick = function() end })
			handle.Refresh()
			handle.button.scripts.OnClick()
			NR.Refresh()
			AssertEq(Keys(window), beforeWindow, "no field of the game's window was written")
			AssertEq(Keys(close), beforeClose, "no field of the close button was written")
			AssertEq(env.hooks, 0, "no secure hook was asked for")
		end)
	end)

	Test("Back to Agio: a window without its close button gets no icon and no error", function()
		WithClient(function(env)
			local window = Window("ReplacedWindow", false)
			AssertEq(Attach(window), nil, "no close button: no icon")
			AssertEq(Attach(window), nil, "and again, with no error")
			AssertEq(env.created, 0, "no frame was made")
			AssertEq(Attach(nil), nil, "a window that is not built yet: no icon, no error")
		end)
	end)

	Test("Back to Agio: the tooltip is read on every hover, so a change of language applies at once", function()
		WithClient(function()
			local window = Window("GameWindow", true)
			local text = "Volver a Agio"
			local handle = Attach(window, { tooltip = function() return text end })
			local shown = {}
			local savedShow, savedHide = Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide
			Agio.Theme.Tooltip.Show = function(_, t) shown[#shown + 1] = t end
			Agio.Theme.Tooltip.Hide = function() end
			local ok, err = pcall(function()
				handle.button.scripts.OnEnter(handle.button)
				text = "Back to Agio"
				handle.button.scripts.OnEnter(handle.button)
			end)
			Agio.Theme.Tooltip.Show, Agio.Theme.Tooltip.Hide = savedShow, savedHide
			if not ok then
				error(err, 0)
			end
			AssertEq(shown[1], "Volver a Agio", "the first hover shows the text of the language then")
			AssertEq(shown[2], "Back to Agio", "the next hover shows the text of the language now")
		end)
	end)

	Test("Back to Agio: beside the window's maximise button while it shows, else beside the X; read only, it follows the button", function()
		WithClient(function()
			local window = Window("ProfessionsFrame", true)
			local maximize = Frame("MaximizeMinimize", window)
			window.MaximizeMinimize = maximize
			local keysBefore = Keys(maximize)
			local closeKeysBefore = Keys(window.CloseButton)
			local handle = Attach(window, { beside = { "MaximizeMinimize" } })
			local btn = handle.button
			local function Anchor()
				local p = btn.points[#btn.points]
				return p[2], p[3], p[4]
			end
			local target, side, gap = Anchor()
			AssertEq(target, maximize, "left of the maximise button while it is shown")
			AssertEq(side, "LEFT", "at its left edge")
			AssertEq(gap, -4, "with the gap")
			maximize:Hide()
			btn.scripts.OnUpdate(btn)
			AssertEq(Anchor(), window.CloseButton, "left of the X once the maximise button hides")
			maximize:Show()
			btn.scripts.OnShow(btn)
			AssertEq(Anchor(), maximize, "left of the maximise button again when it shows")
			AssertEq(Keys(maximize), keysBefore, "the maximise button was not written")
			AssertEq(Keys(window.CloseButton), closeKeysBefore, "nor the close button")
		end)
	end)

	Test("Back to Agio: the close button is found by its global name when the window has no field for it", function()
		WithClient(function()
			local window = Window("TestBackToAgioWindow", false)
			local close = Frame("TestBackToAgioWindowCloseButton", window)
			_G.TestBackToAgioWindowCloseButton = close
			local ok, err = pcall(function()
				local handle = Attach(window)
				AssertTrue(handle ~= nil, "the close button is found by its global name")
				AssertEq(handle.button.points[#handle.button.points][2], close, "and the icon sits beside it")
			end)
			_G.TestBackToAgioWindowCloseButton = nil
			if not ok then
				error(err, 0)
			end
		end)
	end)

	-- The profession icon (docs/spec/08 section 3b): the advisor opens for the open profession, a second click only raises
	-- it, and a profession with no data is said in a toast.
	local Advisor = Agio.UI.ProfitAdvisor
	assert(Advisor and Advisor.OpenFromIcon, "native return: the profit advisor loads first")

	local function WithAdvisor(profession, body)
		local saved = {
			notify = Agio.Kit.Notify, isShown = Advisor.IsShown, open = Advisor.Open, raise = Advisor.Raise,
			tradeSkill = _G.C_TradeSkillUI,
		}
		_G.C_TradeSkillUI = {
			GetBaseProfessionInfo = function() return { professionName = profession } end,
		}
		local ok, err = pcall(body)
		Agio.Kit.Notify, Advisor.IsShown, Advisor.Open, Advisor.Raise = saved.notify, saved.isShown, saved.open, saved.raise
		_G.C_TradeSkillUI = saved.tradeSkill
		if not ok then
			error(err, 0)
		end
	end

	Test("Profession icon: with no profession data the advisor does not open and a toast says so", function()
		WithAdvisor(nil, function()
			local toasts, opens = {}, 0
			Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
			Advisor.IsShown = function() return false end
			Advisor.Open = function() opens = opens + 1 end
			AssertEq(Advisor.OpenFromIcon(), false, "no profession: nothing opens")
			AssertEq(opens, 0, "the advisor was not asked to open")
			AssertEq(#toasts, 1, "one toast says there is no data")
			AssertEq(toasts[1].kind, "warn", "as a warning")
			AssertEq(toasts[1].text, Agio.Strings.T("prof", "prof_native_no_data"), "with the translated text")
		end)
	end)

	Test("Profession icon: a closed advisor opens for the open profession; an open one only comes to the front", function()
		WithAdvisor("Alchemy", function()
			local shown, opens, raises = false, 0, 0
			Advisor.IsShown = function() return shown end
			Advisor.Open = function() opens = opens + 1; shown = true end
			Advisor.Raise = function() raises = raises + 1 end
			AssertEq(Advisor.OpenFromIcon(), true, "the first click opens the advisor")
			AssertEq(opens, 1, "it was opened once")
			AssertEq(Advisor.OpenFromIcon(), true, "the second click finds it open")
			AssertEq(raises, 1, "and only brings it to the front")
			AssertEq(opens, 1, "without opening it again")
		end)
	end)

	-- The opening by itself (docs/spec/08 section 3, preference profHubOpenWithProfession). `body` gets the state of the fake client.
	local function WithAutoOpen(on, body)
		WithAdvisor(nil, function()
			local env = { shown = false, opens = 0, name = "Alchemy", linked = false, timers = {} }
			local savedFrame, savedTimer, savedPref = _G.ProfessionsFrame, _G.C_Timer, Agio.Config.Get("profHubOpenWithProfession")
			_G.ProfessionsFrame = Frame("ProfessionsFrame")
			_G.C_Timer = { After = function(_, fn) env.timers[#env.timers + 1] = fn end }
			_G.C_TradeSkillUI = {
				GetBaseProfessionInfo = function() return { professionName = env.name } end,
				IsTradeSkillLinked = function() return env.linked end,
			}
			Advisor.IsShown = function() return env.shown end
			Advisor.Open = function() env.opens = env.opens + 1; env.shown = true end
			function env.Show()
				Advisor.OnProfessionShown()
				local due = env.timers
				env.timers = {}
				for i = 1, #due do due[i]() end
			end
			Agio.Config.Set("profHubOpenWithProfession", on)
			local ok, err = pcall(body, env)
			Advisor.OnProfessionClosed()
			Agio.Config.Set("profHubOpenWithProfession", savedPref)
			_G.ProfessionsFrame, _G.C_Timer = savedFrame, savedTimer
			if not ok then
				error(err, 0)
			end
		end)
	end

	Test("Open with the profession: off by default, and off opens nothing", function()
		AssertEq(Agio.ConfigSchema.BY_KEY.profHubOpenWithProfession.default, false, "off by default")
		WithAutoOpen(false, function(env)
			env.Show()
			Advisor.TryAutoOpen()
			AssertEq(env.opens, 0, "the player opens it from the icon")
		end)
	end)

	Test("Open with the profession: on opens once per profession, and one the player closed stays closed until the next opening", function()
		WithAutoOpen(true, function(env)
			env.Show()
			AssertEq(env.opens, 1, "it opens with the profession")
			env.shown = false
			env.Show()
			Advisor.TryAutoOpen()
			AssertEq(env.opens, 1, "closed by the player: the same profession does not open it again")
			env.name = "Mining"
			env.Show()
			AssertEq(env.opens, 2, "another profession does")
			env.shown = false
			Advisor.OnProfessionClosed()
			env.Show()
			AssertEq(env.opens, 3, "and so does a new opening of the game's window")
		end)
	end)

	Test("Open with the profession: it waits for the profession's name and skips another player's link", function()
		WithAutoOpen(true, function(env)
			env.name = nil
			env.Show()
			AssertEq(env.opens, 0, "the client has not named the profession yet")
			env.name = "Alchemy"
			Advisor.TryAutoOpen()
			AssertEq(env.opens, 1, "the next list update opens it")
			env.shown = false
			Advisor.OnProfessionClosed()
			env.linked = true
			env.Show()
			AssertEq(env.opens, 1, "a linked profession opens nothing")
		end)
	end)
end
