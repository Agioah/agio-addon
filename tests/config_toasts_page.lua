-- Offline tests for the Avisos page of the configuration window (Agio/UI/Config/ConfigUI.lua, the "toasts" page): the
-- Move button is the accent button while the toasts can be dragged, it says how to finish, and Reset turns it off
-- (design/prototype/windows/config.js, cfgToastMove and cfgToastReset). The toast anchor (Agio.Kit) is replaced by a
-- stand-in that keeps its state, so no toast frame is built.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/config_toasts_page.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	local function LoadFresh(path)
		local chunk, err = loadfile(path)
		assert(chunk, "no carga " .. path .. ": " .. tostring(err))
		return chunk()
	end

	-- Runs fn with the client locale replaced, then restores it (also when fn fails).
	local function WithLocale(locale, fn)
		local prevLocale = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = prevLocale
		if not ok then error(err, 0) end
	end

	-- The clickable button that shows `text`: the first text under root whose parent has an OnClick script. With `row`,
	-- only a button built in that row (the Avisos page has several Reset buttons).
	local function ClickableText(root, text, row)
		for _, w in ipairs(Stub.Subtree(root)) do
			local parent = w.__text == text and w.__parent or nil
			if parent and parent.__scripts and parent.__scripts.OnClick and (row == nil or parent.__parent == row) then
				return parent
			end
		end
		return nil
	end

	-- Replaces the toast anchor functions of Agio.Kit with a stand-in that keeps the unlocked state and records the
	-- toasts shown, then restores the real ones (also when fn fails).
	local function WithAnchor(fn)
		local kit = Agio.Kit
		local real = {
			IsToastAnchorUnlocked = kit.IsToastAnchorUnlocked,
			SetToastAnchorUnlocked = kit.SetToastAnchorUnlocked,
			ToggleToastAnchor = kit.ToggleToastAnchor,
			ResetToastAnchor = kit.ResetToastAnchor,
			Notify = kit.Notify,
		}
		local state = { unlocked = false, notes = {}, resets = 0 }
		kit.IsToastAnchorUnlocked = function() return state.unlocked end
		kit.SetToastAnchorUnlocked = function(v) state.unlocked = v == true end
		kit.ToggleToastAnchor = function()
			state.unlocked = not state.unlocked
			return state.unlocked
		end
		kit.ResetToastAnchor = function() state.resets = state.resets + 1 end
		kit.Notify = function(text, kind) state.notes[#state.notes + 1] = { text = text, kind = kind } end
		local ok, err = pcall(fn, state)
		for name, value in pairs(real) do kit[name] = value end
		if not ok then error(err, 0) end
	end

	-- Records the roles the theme paints onto a frame while fn runs, then restores Agio.Theme.Paint.
	local function WithPaintSpy(fn)
		local theme = Agio.Theme
		local real = theme.Paint
		local painted = {}
		theme.Paint = function(frame, role, opts)
			painted[#painted + 1] = { frame = frame, role = role }
			return real(frame, role, opts)
		end
		local ok, err = pcall(fn, painted)
		theme.Paint = real
		if not ok then error(err, 0) end
	end

	-- The last role painted onto a frame, or nil.
	local function LastRole(painted, frame)
		local role = nil
		for _, p in ipairs(painted) do
			if p.frame == frame then role = p.role end
		end
		return role
	end

	Test("Avisos page: Mover is the accent button while the toasts move, says how to finish, and Reset turns it off", function()
		local ok, err = pcall(function()
			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail",
				"ConfigUI", "ConfigData" }) do
				LoadFresh("Agio/UI/Config/" .. file .. ".lua")
			end
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
		end)
		if not ok then error(err, 0) end

		Stub.InstallClient()
		Stub.Reset()
		local result, runErr = pcall(function()
			WithLocale("enUS", function()
				WithAnchor(function(anchor)
					WithPaintSpy(function(painted)
						Agio.UI.OpenConfig("test")
						Agio.UI.ConfigWindow.SelectPage("toasts")
						local cfg = Stub.FindFrame("AgioConfigFrame")
						AssertTrue(cfg ~= nil, "the configuration window is built")

						local move = ClickableText(cfg, "Move")
						AssertTrue(move ~= nil, "the Avisos page has the Move button")
						AssertEq(LastRole(painted, move), "button",
							"Mover is the plain button while the toasts are fixed (painted calls: " .. #painted .. ")")

						move:Click()
						AssertEq(anchor.unlocked, true, "Mover unlocks the toast anchor")
						AssertEq(LastRole(painted, move), "button.primary", "Mover is the accent button while the toasts move")
						AssertEq(#anchor.notes, 1, "Mover says how to finish, once")
						AssertEq(anchor.notes[1].text,
							"Drag the toasts wherever you want. Press Move again to finish.", "the finish hint is the one of the prototype")
						AssertEq(anchor.notes[1].kind, "info", "the finish hint is an info toast")

						move:Click()
						AssertEq(anchor.unlocked, false, "a second Mover locks the toast anchor")
						AssertEq(LastRole(painted, move), "button", "Mover is plain again when the toasts are fixed")

						-- Reset stops a move in progress (the prototype sets toastMove back to false).
						move:Click()
						AssertEq(LastRole(painted, move), "button.primary", "Mover is active again before Reset")
						local reset = ClickableText(cfg, "Reset", move.__parent)
						AssertTrue(reset ~= nil, "the Avisos page has the Reset button")
						reset:Click()
						AssertEq(anchor.resets, 1, "Reset puts the toast anchor back to its default")
						AssertEq(anchor.unlocked, false, "Reset ends a move in progress")
						AssertEq(LastRole(painted, move), "button", "Mover is plain after Reset")
					end)
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not result then error(runErr, 0) end
	end)
end
