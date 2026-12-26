-- Resilience of bold texts and window transparency (issue #112):
-- - transparency slider steps do zero SetFont calls and zero text layout callbacks;
-- - duplicate CONFIG_CHANGED events for unchanged transparency state do zero repaints;
-- - Kit.CreateSlider throttles rapid drag bursts and flushes the final value on release;
-- - a SetFont that fails for the first calls and succeeds later retries, replays SetText, and clears pending retries;
-- - a SetFont that always fails hits the retry limit, falls back to a working font, replays SetText, and logs once per spec;
-- - refreshing with the same family/size/flags skips redundant SetFont calls;
-- - Welcome (style -> Manrope -> transparency -> step 4 prices) and ConfigWindow keep every text applied with zero SetFont
--   calls from transparency slider steps.
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Theme = Agio.Theme
local Text = Theme.Text

local function SavePrefs(keys)
	local saved = {}
	for i = 1, #keys do
		saved[i] = { key = keys[i], val = Agio.Config.Get(keys[i]) }
	end
	return function()
		for i = 1, #saved do
			Agio.Config.Set(saved[i].key, saved[i].val)
		end
	end
end

local function MakeFontString(behavior)
	local fs = {
		_text = nil,
		_fontCalls = 0,
		_textCalls = 0,
		_fallbackObjects = {},
		_lastFont = nil,
	}
	function fs:SetFont(path, size, flags)
		self._fontCalls = self._fontCalls + 1
		local res = behavior and behavior(self, path, size, flags)
		if res ~= false then
			self._lastFont = { path = path, size = size, flags = flags }
		end
		return res
	end
	function fs:SetFontObject(obj)
		self._fallbackObjects[#self._fallbackObjects + 1] = obj
	end
	function fs:SetText(val)
		self._textCalls = self._textCalls + 1
		self._text = val
	end
	function fs:GetText()
		return self._text
	end
	function fs:SetTextColor() end
	function fs:SetShadowOffset() end
	function fs:SetShadowColor() end
	return fs
end

Test("bold text #112: transparency changes do zero SetFont calls and skip duplicate CONFIG_CHANGED", function()
	local restore = SavePrefs({ "uiTransparency", "uiTransparencyPct", "uiVariation" })
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		Agio.Config.Set("uiTransparency", false)
		Agio.Config.Set("uiTransparencyPct", 15)

		local fs = MakeFontString(function() return true end)
		Text.Apply(fs, "header", 12)
		fs:SetText("Bold Label")
		local fontCallsBefore = fs._fontCalls

		local layoutCalls = 0
		local origRunLayouts = Text.RunLayouts
		Text.RunLayouts = function()
			layoutCalls = layoutCalls + 1
			return origRunLayouts()
		end

		local applyOk, applyErr = pcall(function()
			Agio.Config.Set("uiTransparency", true)
			Agio.Config.Set("uiTransparencyPct", 20)
			Agio.Config.Set("uiTransparencyPct", 25)
			Agio.Config.Set("uiTransparencyPct", 30)
		end)
		Text.RunLayouts = origRunLayouts
		if not applyOk then error(applyErr, 0) end

		AssertEq(fs._fontCalls, fontCallsBefore, "transparency steps must issue zero SetFont calls")
		AssertEq(layoutCalls, 0, "transparency steps must issue zero text layout callbacks")
		AssertEq(Theme._RepaintTransparency(true), false, "unchanged transparency state does zero repaint")
	end)
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: Kit.CreateSlider throttles rapid drags and flushes final value on release", function()
	if not _G.CreateFrame or not Agio.Kit or not Agio.Kit.CreateSlider then
		return
	end
	local origGetTime = _G.GetTime
	local origGetCursor = _G.GetCursorPosition
	local now = 100.0
	local cursorX = 0
	_G.GetTime = function() return now end
	_G.GetCursorPosition = function() return cursorX, 0 end

	local parent = _G.CreateFrame("Frame")
	local emitted = {}
	local slider = Agio.Kit.CreateSlider(parent, {
		min = 5,
		max = 30,
		step = 5,
		value = 5,
		width = 180,
		onChange = function(v) emitted[#emitted + 1] = v end,
	})
	AssertTrue(slider ~= nil, "slider created")
	local track = slider._children and slider._children[2] or nil
	if not track and slider.GetChildren then
		local kids = { slider:GetChildren() }
		for i = 1, #kids do
			if kids[i].GetScript and kids[i]:GetScript("OnMouseDown") then
				track = kids[i]
				break
			end
		end
	end
	if track and track.GetScript then
		track.GetEffectiveScale = function() return 1 end
		track.GetLeft = function() return 0 end
		track.GetWidth = function() return 112 end

		local onDown = track:GetScript("OnMouseDown")
		local onUpdate = track:GetScript("OnUpdate")
		local onUp = track:GetScript("OnMouseUp")

		cursorX = 26 -- ~10
		onDown(track, "LeftButton")
		now = 100.01
		cursorX = 46 -- ~15 (throttled)
		onUpdate(track, 0.01)
		now = 100.02
		cursorX = 66 -- ~20 (throttled)
		onUpdate(track, 0.01)
		now = 100.03
		cursorX = 106 -- 30 (throttled)
		onUpdate(track, 0.01)

		AssertEq(#emitted, 1, "rapid drag burst within 50ms emits once immediately")
		onUp(track)
		AssertEq(#emitted, 2, "release flushes final pending value")
		AssertEq(emitted[2], 30, "flushed value is the final dragged value")
	end

	_G.GetTime = origGetTime
	_G.GetCursorPosition = origGetCursor
end)

Test("bold text #112: late SetFont retries, replays SetText, and clears pending queue", function()
	local restore = SavePrefs({ "uiVariation" })
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		local calls = 0
		local fs = MakeFontString(function()
			calls = calls + 1
			return calls >= 3
		end)
		fs:SetText("Recomendado")
		local textCallsBefore = fs._textCalls

		Text.Apply(fs, "accent", 10)
		AssertEq(fs._fontCalls, 1, "first attempt called")
		AssertTrue(Text.PendingRetryCount() >= 1, "failed SetFont queued for retry")

		Text.ProcessRetries() -- call 2: still false
		AssertEq(fs._fontCalls, 2, "second attempt called")
		AssertTrue(Text.PendingRetryCount() >= 1, "still queued after second failure")

		Text.ProcessRetries() -- call 3: succeeds
		AssertEq(fs._fontCalls, 3, "third attempt succeeded")
		AssertEq(Text.PendingRetryCount(), 0, "pending retry cleared after success")
		AssertTrue(fs._textCalls > textCallsBefore, "SetText replayed after late SetFont succeeded")
		AssertEq(fs._text, "Recomendado", "text content preserved")
	end)
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: permanently failing SetFont falls back after retry limit and logs once per spec", function()
	local restore = SavePrefs({ "uiVariation" })
	local origLog = Agio.Log
	local logs = {}
	Agio.Log = function(level, mod, evt, msg, data)
		logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
	end

	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		local fallbackPath = _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
		local fs1 = MakeFontString(function(_, path)
			return path == fallbackPath
		end)
		fs1:SetText("Title One")
		local textCallsBefore1 = fs1._textCalls

		Text.Apply(fs1, "header", 19)
		for _ = 1, 6 do
			Text.ProcessRetries()
		end
		AssertEq(Text.PendingRetryCount(), 0, "retry queue cleared after hitting limit")
		AssertTrue(fs1._lastFont ~= nil and fs1._lastFont.path == fallbackPath, "last-resort fallback font applied")
		AssertTrue(fs1._textCalls > textCallsBefore1, "SetText replayed after fallback")

		local fs2 = MakeFontString(function(_, path)
			return path == fallbackPath
		end)
		fs2:SetText("Title Two")
		Text.Apply(fs2, "header", 19)
		for _ = 1, 6 do
			Text.ProcessRetries()
		end

		local fallbackLogs = 0
		for i = 1, #logs do
			if logs[i].evt == "text.font_fallback" and logs[i].data and logs[i].data.size == 20 then
				fallbackLogs = fallbackLogs + 1
				AssertEq(logs[i].data.family, "Manrope", "log carries family")
				AssertEq(logs[i].data.weight, 700, "log carries weight")
			end
		end
		AssertEq(fallbackLogs, 1, "fallback warning logged once per family/weight/size")
	end)
	Agio.Log = origLog
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: redundant Text.Refresh skips SetFont when family/size/flags are unchanged", function()
	local restore = SavePrefs({ "uiVariation" })
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "noche") -- Inter
		local fs = MakeFontString(function() return true end)
		Text.Apply(fs, "header", 12)
		AssertEq(fs._fontCalls, 1, "initial apply calls SetFont once")

		Text.Refresh()
		AssertEq(fs._fontCalls, 1, "refresh with same font skips SetFont")

		Agio.Config.Set("uiVariation", "jade") -- Manrope
		AssertEq(fs._fontCalls, 2, "switching to Manrope applies new font once")

		Text.Refresh()
		AssertEq(fs._fontCalls, 2, "second refresh on Manrope skips SetFont")
	end)
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: Fonts.FontFilesOf returns unique files for Manrope including caps", function()
	local files = Theme.FontFilesOf("Manrope")
	AssertTrue(#files >= 5, "Manrope has weight files")
	local hasBold = false
	local hasCaps = false
	local seen = {}
	for i = 1, #files do
		AssertTrue(not seen[files[i]], "no duplicate font paths")
		seen[files[i]] = true
		if files[i]:find("Manrope%-Bold%.ttf$") then hasBold = true end
		if files[i]:find("Manrope%-Bold%-Caps%.ttf$") then hasCaps = true end
	end
	AssertTrue(hasBold, "Manrope-Bold.ttf included")
	AssertTrue(hasCaps, "Manrope-Bold-Caps.ttf included")
end)

Test("bold text #112: Welcome Manrope + transparency + prices step issues zero SetFont from slider", function()
	if not Agio.Welcome or not Agio.Welcome.Open then
		return
	end
	local restore = SavePrefs({ "uiVariation", "uiTransparency", "uiTransparencyPct" })
	local ok, err = pcall(function()
		Agio.Welcome.Open()
		local origApplyAll = Text.ApplyAll
		local refreshes = 0
		Text.ApplyAll = function()
			refreshes = refreshes + 1
			return origApplyAll()
		end
		local runOk, runErr = pcall(function()
			Agio.Config.Set("uiVariation", "jade")
			local refreshesAfterSkin = refreshes
			Agio.Config.Set("uiTransparency", true)
			Agio.Config.Set("uiTransparencyPct", 10)
			Agio.Config.Set("uiTransparencyPct", 20)
			Agio.Config.Set("uiTransparencyPct", 30)
			AssertEq(refreshes, refreshesAfterSkin, "Welcome transparency slider triggers zero Text.ApplyAll")
		end)
		Text.ApplyAll = origApplyAll
		if not runOk then error(runErr, 0) end
	end)
	if Agio.Welcome.Close then
		Agio.Welcome.Close()
	end
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: ConfigWindow Manrope + transparency slider triggers zero Text.ApplyAll", function()
	local restore = SavePrefs({ "uiVariation", "uiTransparency", "uiTransparencyPct" })
	local ok, err = pcall(function()
		if Agio.UI and Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.Open then
			Agio.UI.ConfigWindow.Open()
		end
		local origApplyAll = Text.ApplyAll
		local refreshes = 0
		Text.ApplyAll = function()
			refreshes = refreshes + 1
			return origApplyAll()
		end
		local runOk, runErr = pcall(function()
			Agio.Config.Set("uiVariation", "medianoche")
			local refreshesAfterSkin = refreshes
			Agio.Config.Set("uiTransparency", true)
			Agio.Config.Set("uiTransparencyPct", 10)
			Agio.Config.Set("uiTransparencyPct", 25)
			AssertEq(refreshes, refreshesAfterSkin, "ConfigWindow transparency slider triggers zero Text.ApplyAll")
		end)
		Text.ApplyAll = origApplyAll
		if not runOk then error(runErr, 0) end
	end)
	if Agio.UI and Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.Close then
		Agio.UI.ConfigWindow.Close()
	end
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: SetFont returning true with delayed glyphs recovers via bounded warmup and leaves no OnUpdate", function()
	local restore = SavePrefs({ "uiVariation" })
	local origLog = Agio.Log
	local logs = {}
	Agio.Log = function(level, mod, evt, msg, data)
		logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
	end

	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "noche") -- Inter first
		local roles = {
			{ role = "h2", size = 23, text = "Precios" },
			{ role = "header", size = 12, text = "Ligero" },
			{ role = "header", size = 12, text = "12 MB" },
			{ role = "accent", size = 10, text = "Recomendado" },
		}
		local ready = false
		local items = {}
		for i = 1, #roles do
			local r = roles[i]
			local fs = MakeFontString(function() return true end)
			fs._drawn = false
			fs._cleared = false
			local rawSetText = fs.SetText
			function fs:SetText(val)
				if val == "" then
					self._cleared = true
				elseif ready and self._cleared then
					self._drawn = true
				end
				return rawSetText(self, val)
			end
			Text.Apply(fs, r.role, r.size)
			fs:SetText(r.text)
			items[#items + 1] = fs
		end

		Agio.Config.Set("uiVariation", "jade") -- switch to Manrope
		AssertTrue(Text.WarmupActive(), "warmup scheduled after family change")

		Text.TickWarmup(0) -- stage 1: next frame (still not ready)
		AssertTrue(Text.WarmupActive(), "warmup still active after stage 1")

		ready = true
		Text.TickWarmup(0.25) -- stage 2: ~0.25 s (now ready, SetText("") then text draws it)
		for i = 1, #items do
			AssertTrue(items[i]._drawn, "role " .. roles[i].role .. " drawn after warmup replay")
			AssertEq(items[i]._text, roles[i].text, "text preserved for " .. roles[i].role)
		end

		Text.TickWarmup(0.8) -- stage 3: ~1.0 s finishes
		AssertEq(Text.WarmupActive(), false, "warmup stops cleanly and leaves no OnUpdate")

		local warmupLogs = 0
		for i = 1, #logs do
			if logs[i].evt == "text.font_warmup" and logs[i].level == "info" then
				warmupLogs = warmupLogs + 1
				AssertTrue(logs[i].data and logs[i].data.files >= 1, "warmup log has file count")
				AssertTrue(logs[i].data and logs[i].data.texts >= #items, "warmup log has text count")
			end
		end
		AssertEq(warmupLogs, 1, "one info log emitted when warmup finishes")
	end)
	Agio.Log = origLog
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: skip compares against real GetFont when another caller changed the font", function()
	local restore = SavePrefs({ "uiVariation" })
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade")
		local fs = MakeFontString(function() return true end)
		function fs:GetFont()
			if not self._lastFont then
				return nil
			end
			return self._lastFont.path, self._lastFont.size, self._lastFont.flags
		end

		Text.Apply(fs, "button", 12)
		local expectedPath = fs._lastFont.path
		AssertEq(fs._fontCalls, 1, "initial SetFont called once")

		-- Same font really present: skip works
		Text.Refresh()
		AssertEq(fs._fontCalls, 1, "matching real GetFont skips SetFont")

		-- Another caller/button state swaps the font behind Text.lua's back
		fs._lastFont = { path = "Fonts\\FRIZQT__.TTF", size = 10, flags = "" }
		Text.Refresh()
		AssertEq(fs._fontCalls, 2, "mismatched real GetFont triggers SetFont")
		AssertEq(fs._lastFont.path, expectedPath, "font restored to expected path")
	end)
	restore()
	if not ok then error(err, 0) end
end)

end
