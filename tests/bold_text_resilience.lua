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

-- Drives the warmup with short frames: each tick adds at most 0.1 s, so this is the clamped time that passes.
local function RunWarmup(seconds)
	local left = tonumber(seconds) or 0
	local guard = 0
	while left > 1e-9 and guard < 10000 do
		local dt = math.min(0.1, left)
		left = left - dt
		Text.TickWarmup(dt)
		guard = guard + 1
	end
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
		RunWarmup(0.25) -- stage 2: ~0.25 s (now ready, SetText("") then text draws it)
		for i = 1, #items do
			AssertTrue(items[i]._drawn, "role " .. roles[i].role .. " drawn after warmup replay")
			AssertEq(items[i]._text, roles[i].text, "text preserved for " .. roles[i].role)
		end

		RunWarmup(6.0) -- last stage: ~6 s finishes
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

-- A fake client for the warm-up tests: a font string stays blank when its font file was not ready at SetFont time and
-- ignores a SetFont call with the same arguments as the last one; it draws only when SetText is replayed on a ready, shown
-- string. Frames keep their children and scripts, and Show runs OnShow so the theme's container hook runs like the client.
local function NewFakeClient()
	local client = { filesReady = {}, frames = {} }

	local function NewFontString(parent)
		local fs = {
			__kind = "FontString",
			__parent = parent,
			_shown = true,
			_scripts = {},
			_hooks = {},
			_text = "",
			_fontCalls = 0,
			_textCalls = 0,
			_fontLog = {},
			_font = nil,
			_fontObject = nil,
			_setFontBehavior = nil,
			_lastArgs = nil,
			_fontValid = false,
			_drawn = false,
			_width = 0,
			_height = 0,
			_color = nil,
		}
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = fs
		end
		function fs:IsShown()
			if self._shown == false then
				return false
			end
			local p = self.__parent
			if type(p) == "table" and type(p.IsShown) == "function" then
				return p:IsShown()
			end
			return true
		end
		function fs:IsVisible() return self:IsShown() end
		function fs:SetFont(path, size, flags)
			self._fontCalls = self._fontCalls + 1
			self._fontLog[#self._fontLog + 1] = { path = path, size = size, flags = flags }
			if self._lastArgs and self._lastArgs.path == path and self._lastArgs.size == size and self._lastArgs.flags == flags then
				return true
			end
			if self._setFontBehavior and self._setFontBehavior(self, path, size, flags) == false then
				return false
			end
			self._lastArgs = { path = path, size = size, flags = flags }
			self._font = { path = path, size = size, flags = flags }
			self._fontObject = nil
			if client.filesReady[path] == true then
				self._fontValid = true
			else
				self._fontValid = false
				self._drawn = false
			end
			return true
		end
		function fs:SetFontObject(obj)
			self._fontObject = obj
			self._font = nil
			self._lastArgs = nil
			self._fontValid = false
			self._drawn = false
		end
		function fs:GetFont()
			if not self._font then
				return nil
			end
			return self._font.path, self._font.size, self._font.flags
		end
		function fs:SetText(val)
			self._textCalls = self._textCalls + 1
			self._text = tostring(val or "")
			if self._text == "" then
				self._drawn = false
			elseif self._fontValid and self:IsShown() then
				self._drawn = true
			else
				self._drawn = false
			end
		end
		function fs:GetText() return self._text end
		function fs:SetTextColor(r, g, b, a) self._color = { r, g, b, a or 1 } end
		function fs:SetShadowOffset() end
		function fs:SetShadowColor() end
		function fs:GetStringWidth()
			if not self._fontValid then
				return 0
			end
			local plain = tostring(self._text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			return #plain * 6
		end
		function fs:GetStringHeight() return 16 end
		function fs:GetNumLines() return 1 end
		function fs:GetWidth() return self._width end
		function fs:SetWidth(w) self._width = w; return self end
		function fs:GetHeight() return self._height end
		function fs:SetHeight(h) self._height = h; return self end
		function fs:SetShown(v) return v and self:Show() or self:Hide() end
		function fs:Show() self._shown = true; return self end
		function fs:Hide() self._shown = false; return self end
		function fs:GetParent() return self.__parent end
		function fs:SetScript(ev, fn) self._scripts[ev] = fn; return self end
		function fs:GetScript(ev) return self._scripts[ev] end
		function fs:HookScript(ev, fn)
			local list = self._hooks[ev] or {}
			self._hooks[ev] = list
			list[#list + 1] = fn
			return self
		end
		setmetatable(fs, {
			__index = function(_, k)
				if type(k) == "string" and k:match("^%u") then
					return function(s) return s end
				end
				return nil
			end,
		})
		return fs
	end

	local function NewFrame(kind, name, parent)
		local f = {
			__kind = kind or "Frame",
			__name = name,
			__parent = parent,
			_shown = true,
			_enabled = true,
			_alpha = 1,
			_children = {},
			_scripts = {},
			_hooks = {},
			_w = 100,
			_h = 40,
		}
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = f
		end
		function f:GetParent() return self.__parent end
		function f:GetName() return self.__name end
		function f:_Fire(ev, ...)
			local fn = self._scripts[ev]
			if fn then
				fn(self, ...)
			end
			local list = self._hooks[ev]
			if list then
				for i = 1, #list do
					list[i](self, ...)
				end
			end
		end
		function f:IsShown()
			if self._shown == false then
				return false
			end
			local p = self.__parent
			if type(p) == "table" and type(p.IsShown) == "function" then
				return p:IsShown()
			end
			return true
		end
		function f:IsVisible() return self:IsShown() end
		function f:Show()
			local was = self._shown ~= false
			self._shown = true
			if not was then
				self:_Fire("OnShow")
			end
			return self
		end
		function f:Hide()
			local was = self._shown ~= false
			self._shown = false
			if was then
				self:_Fire("OnHide")
			end
			return self
		end
		function f:SetShown(v) return v and self:Show() or self:Hide() end
		function f:IsEnabled() return self._enabled == true end
		function f:Enable() self._enabled = true; return self end
		function f:Disable() self._enabled = false; return self end
		function f:SetAlpha(a) self._alpha = a; return self end
		function f:GetAlpha() return self._alpha end
		function f:SetScript(ev, fn) self._scripts[ev] = fn; return self end
		function f:GetScript(ev) return self._scripts[ev] end
		function f:HookScript(ev, fn)
			local list = self._hooks[ev] or {}
			self._hooks[ev] = list
			list[#list + 1] = fn
			return self
		end
		function f:GetWidth() return self._w end
		function f:GetHeight() return self._h end
		function f:SetWidth(w) self._w = w; return self end
		function f:SetHeight(h) self._h = h; return self end
		function f:SetSize(w, h) self._w, self._h = w, h; return self end
		function f:GetFrameLevel() return 1 end
		function f:GetEffectiveScale() return 1 end
		function f:GetScale() return 1 end
		function f:GetStringWidth() return 0 end
		function f:GetStringHeight() return 0 end
		function f:CreateFontString() return NewFontString(self) end
		function f:CreateTexture() return NewFrame("Texture", nil, self) end
		function f:CreateMaskTexture() return NewFrame("MaskTexture", nil, self) end
		setmetatable(f, {
			__index = function(_, k)
				if type(k) == "string" and k:match("^Is") then
					return function() return false end
				end
				if type(k) == "string" and k:match("^%u") then
					return function(s) return s end
				end
				return nil
			end,
		})
		client.frames[#client.frames + 1] = f
		return f
	end

	client.NewFontString = NewFontString
	client.NewFrame = NewFrame
	function client.CreateFrame(kind, name, parent)
		return NewFrame(kind, name, parent)
	end
	function client.ReadyAll()
		for _, family in ipairs({ "Manrope", "Inter" }) do
			for _, path in ipairs(Theme.FontFilesOf(family)) do
				client.filesReady[path] = true
			end
		end
	end
	return client
end

local function ReadiedFake(body)
	local savedCreate = _G.CreateFrame
	local restore = SavePrefs({ "uiVariation", "welcomeStatus" })
	local client = NewFakeClient()
	_G.CreateFrame = client.CreateFrame
	if Text.ResetForTests then Text.ResetForTests() end
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		if Text.ResetForTests then Text.ResetForTests() end
		body(client)
	end)
	if Text.ResetForTests then Text.ResetForTests() end
	_G.CreateFrame = savedCreate
	restore()
	if not ok then error(err, 0) end
end

Test("bold text #112: every text of a young font file joins the warmup, not only the first", function()
	ReadiedFake(function(client)
		local path, _, flags = Theme.FontFor("header")
		local size = 12 + Text.FontOffset()
		local finalFlags = flags or ""
		local names = { "Primero", "Segundo", "Tercero" }
		local items = {}
		for i = 1, #names do
			local fs = client.NewFontString(nil)
			Text.Apply(fs, "header", 12)
			fs:SetText(names[i])
			items[i] = fs
		end
		AssertTrue(Text.WarmupActive(), "warmup active for the young file")
		Text.TickWarmup(0) -- stage 1, file not ready yet
		AssertTrue(Text.WarmupActive(), "still warming up after the first stage")
		client.filesReady[path] = true
		RunWarmup(0.2) -- save time for one stage-2 tick
		local fontCallsBefore = items[1]._fontCalls
		local textCallsBefore = items[1]._textCalls
		Text.TickWarmup(0.1) -- stage 2, ready: nudge, final font and replay in one tick
		AssertEq(items[1]._fontCalls - fontCallsBefore, 2, "the forced write makes both SetFont calls in this tick")
		AssertEq(items[1]._textCalls - textCallsBefore, 2, "the replay happens in the same tick")
		for i = 1, #items do
			local fs = items[i]
			AssertTrue(fs._drawn, "text " .. i .. " of the same file is drawn")
			AssertEq(fs._text, names[i], "text " .. i .. " preserved")
			AssertTrue(fs._font ~= nil and fs._font.path == path, "text " .. i .. " keeps the right font file")
			AssertTrue(fs._font ~= nil and fs._font.size == size and fs._font.flags == finalFlags, "text " .. i .. " keeps exact size and flags")
			local log = fs._fontLog
			AssertTrue(#log >= 3, "text " .. i .. " was forced through a different size and then the right one")
			AssertTrue(log[#log - 1].size ~= log[#log].size and log[#log].size == size, "final SetFont call is the exact size after a nudge")
		end
		RunWarmup(6.0)
		AssertEq(Text.WarmupActive(), false, "warmup finishes after the last stage")
	end)
end)

Test("bold text #112: a text added in the middle of a warmup gets all its stages", function()
	ReadiedFake(function(client)
		local path, _, flags = Theme.FontFor("header")
		local size = 12 + Text.FontOffset()
		local finalFlags = flags or ""
		local first = client.NewFontString(nil)
		Text.Apply(first, "header", 12)
		first:SetText("Uno")
		Text.TickWarmup(0) -- first: stage 1
		RunWarmup(1.5) -- first: stage 4, waiting for ~3 s

		local second = client.NewFontString(nil)
		Text.Apply(second, "header", 12)
		second:SetText("Dos")
		AssertTrue(Text.WarmupActive(), "warmup still active when the late text joins")

		client.filesReady[path] = true
		RunWarmup(4.6) -- first reaches ~6.1 s (done), second ~4.6 s (last stage still pending)
		AssertTrue(first._drawn, "first text drawn when the file is ready")
		AssertTrue(Text.WarmupActive(), "the warmup does not end while the late text still needs its last stage")
		local firstFontCalls = first._fontCalls
		local secondFontCalls = second._fontCalls

		RunWarmup(1.5) -- second reaches ~6.1 s (done)
		AssertEq(Text.WarmupActive(), false, "warmup finishes after the late text's last stage")
		AssertTrue(second._drawn, "late text is drawn")
		AssertEq(second._text, "Dos", "late text preserved")
		AssertTrue(second._font ~= nil and second._font.path == path and second._font.size == size and second._font.flags == finalFlags,
			"late text ends with the exact font, size and flags")
		AssertEq(first._fontCalls, firstFontCalls, "a text already done gets no repeated pass")
		AssertTrue(second._fontCalls > secondFontCalls, "the late text got its last stage")
	end)
end)

Test("bold text #112: a text hidden during the warmup is replayed when its window and page are shown", function()
	ReadiedFake(function(client)
		local root = client.NewFrame("Frame")
		root:Hide()
		local footer = client.NewFrame("Frame", nil, root)
		local page = client.NewFrame("Frame", nil, root)
		page:Hide()
		local footerText = Text.Create(footer, "header", 12)
		footerText:SetText("Pie")
		local pageText = Text.Create(page, "header", 12)
		pageText:SetText("Pagina")
		Text.OnContainerShown(root) -- seen while hidden, before the warmup

		client.ReadyAll()
		RunWarmup(6.1)
		AssertEq(Text.WarmupActive(), false, "warmup finished while the window was hidden")
		AssertEq(footerText._drawn, false, "replay on a hidden text does not draw it yet")
		AssertEq(pageText._drawn, false, "hidden page text does not draw yet")

		root:HookScript("OnShow", function(self)
			Text.OnContainerShown(self)
		end)
		root:Show()
		AssertTrue(footerText._drawn, "footer text replays on the first show of its window")
		AssertEq(footerText._text, "Pie", "footer text preserved")
		AssertEq(pageText._drawn, false, "the still hidden page waits for its own show")

		page:Show()
		Text.OnContainerShown(page)
		AssertTrue(pageText._drawn, "page text replays when its page is shown")
		AssertEq(pageText._text, "Pagina", "page text preserved")
		local path, _, flags = Theme.FontFor("header")
		AssertTrue(pageText._font ~= nil and pageText._font.path == path and pageText._font.size == 12 + Text.FontOffset()
			and pageText._font.flags == (flags or ""), "page text keeps the exact final font")
	end)
end)

Test("bold text #112: the warmup driver stops at the end and done texts are not warmed again", function()
	ReadiedFake(function(client)
		local parent = client.NewFrame("Frame")
		local fs = client.NewFontString(parent)
		Text.Apply(fs, "header", 12)
		fs:SetText("Final")
		local driver = nil
		for i = 1, #client.frames do
			if client.frames[i]._scripts and client.frames[i]._scripts.OnUpdate ~= nil then
				driver = client.frames[i]
				break
			end
		end
		AssertTrue(driver ~= nil, "warmup driver has an OnUpdate while active")
		local path = Theme.FontFor("header")
		client.filesReady[path] = true
		RunWarmup(6.1)
		AssertEq(Text.WarmupActive(), false, "warmup ended")
		AssertTrue(driver._scripts.OnUpdate == nil, "OnUpdate removed after the last stage")
		AssertEq(driver._shown, false, "driver hidden after the last stage")
		AssertTrue(fs._drawn, "text drawn during the warmup")

		local fontCalls = fs._fontCalls
		Text.Apply(fs, "header", 12)
		fs:SetText("Final")
		Text.TickWarmup(0)
		AssertEq(Text.WarmupActive(), false, "no repeated warmup pass for a text already done")
		AssertEq(fs._fontCalls, fontCalls, "no SetFont calls after the warmup finished")
		for i = 1, #client.frames do
			local frame = client.frames[i]
			AssertTrue(not (frame._scripts and frame._scripts.OnUpdate ~= nil), "no frame keeps an OnUpdate after the warmup")
		end
	end)
end)

Test("bold text #112: Fit and SetComposed keep their source, render and language refresh through the warmup", function()
	ReadiedFake(function(client)
		local language = "es"
		local path = Theme.FontFor("header")
		local composed = client.NewFontString(nil)
		Text.Apply(composed, "header", 12)
		Text.SetComposed(composed, function() return "Idioma " .. language end)
		local fit = client.NewFontString(nil)
		Text.Apply(fit, "header", 12)
		Text.Fit(fit, function() return "Texto " .. language end, 500)

		client.filesReady[path] = true
		RunWarmup(6.1)
		AssertEq(Text.WarmupActive(), false, "warmup finished")
		AssertTrue(composed._drawn and fit._drawn, "composed and fit texts are drawn")
		AssertEq(composed._text, "Idioma es", "composed text preserved")
		AssertEq(fit._text, "Texto es", "fit text preserved")
		AssertTrue(type(composed._twRender) == "function", "SetComposed keeps its render")
		AssertTrue(type(fit._twRender) == "function", "Fit keeps its render")

		language = "en"
		Text.RefreshLanguage()
		AssertEq(composed._text, "Idioma en", "SetComposed follows the language after the warmup")
		AssertEq(fit._text, "Texto en", "Fit follows the language after the warmup")
	end)
end)

Test("bold text #112: a hitch tick is clamped so the stages spread until the font file is ready", function()
	ReadiedFake(function(client)
		local path, _, flags = Theme.FontFor("header")
		local size = 12 + Text.FontOffset()
		local finalFlags = flags or ""
		local fs = client.NewFontString(nil)
		Text.Apply(fs, "header", 12)
		fs:SetText("Retrasado")

		Text.TickWarmup(5) -- first frame hitches: only 0.1 s may be added
		for _ = 1, 19 do
			Text.TickWarmup(1) -- 19 more clamped ticks: 2.0 s of clamped time in total
		end
		AssertEq(fs._drawn, false, "still blank while the file is not ready")
		client.filesReady[path] = true
		local guard = 0
		while Text.WarmupActive() and guard < 200 do
			Text.TickWarmup(1)
			guard = guard + 1
		end
		AssertEq(Text.WarmupActive(), false, "warmup finishes after the last stage")
		AssertTrue(fs._drawn, "text is drawn after the file becomes ready at 2 s")
		AssertEq(fs._text, "Retrasado", "text preserved")
		AssertTrue(fs._font ~= nil and fs._font.path == path and fs._font.size == size and fs._font.flags == finalFlags,
			"final font exact")
	end)
end)

Test("bold text #112: a file that becomes ready at about 4 seconds still ends drawn", function()
	ReadiedFake(function(client)
		local path, _, flags = Theme.FontFor("header")
		local size = 12 + Text.FontOffset()
		local finalFlags = flags or ""
		local fs = client.NewFontString(nil)
		Text.Apply(fs, "header", 12)
		fs:SetText("Tarde")
		RunWarmup(4.0)
		AssertTrue(Text.WarmupActive(), "warmup still active at 4 s")
		AssertEq(fs._drawn, false, "still blank before the file is ready")
		client.filesReady[path] = true
		RunWarmup(2.1)
		AssertEq(Text.WarmupActive(), false, "warmup finished after the 6 s stage")
		AssertTrue(fs._drawn, "text drawn once the file is ready at 4 s")
		AssertEq(fs._text, "Tarde", "text preserved")
		AssertTrue(fs._font ~= nil and fs._font.path == path and fs._font.size == size and fs._font.flags == finalFlags,
			"final font exact")
	end)
end)

Test("bold text #112: a label whose text changes between stages ends with the new text", function()
	ReadiedFake(function(client)
		local parent = client.NewFrame("Frame")
		local button = Theme.Button.Create(parent, { text = "Primero", variant = "primary" })
		local label = button._label
		AssertTrue(label ~= nil, "the primary button has a label")
		local path, expectedSize, expectedFlags = Theme.FontFor("button_on")

		Text.TickWarmup(0) -- stage 1
		RunWarmup(0.25) -- stage 2, file not ready
		button:SetText("Segundo") -- between stages
		client.filesReady[path] = true
		RunWarmup(0.8) -- stage 3, ready, replays the new label
		AssertEq(label._text, "Segundo", "stage 3 draws the text set between stages")
		AssertTrue(label._drawn, "the new text is drawn")
		AssertEq(button:GetWidth(), math.max(56, #"Segundo" * 6 + 30), "button width follows the new text")

		button:SetText("Tercero") -- changed again before the last stages
		RunWarmup(5.2) -- stages 4 and 5, ~3 s and ~6 s
		AssertEq(Text.WarmupActive(), false, "warmup finished after the last stage")
		AssertEq(label._text, "Tercero", "the label ends with the newest text")
		AssertTrue(label._drawn, "the newest text is drawn")
		AssertEq(button:GetWidth(), math.max(56, #"Tercero" * 6 + 30), "button width follows the newest text")
		AssertTrue(label._font ~= nil and label._font.path == path and label._font.size == expectedSize
			and label._font.flags == expectedFlags, "final primary font exact")
	end)
end)

Test("bold text #112: a replay keeps a layout width and refits a button measured before the font was ready", function()
	ReadiedFake(function(client)
		local parent = client.NewFrame("Frame")
		local layoutButton = Theme.Button.Create(parent, { text = "Layout", variant = "primary" })
		local measuredButton = Theme.Button.Create(parent, { text = "Medida", variant = "primary" })
		AssertEq(measuredButton._label:GetStringWidth(), 0, "the label measures 0 before the font is ready")
		local measuredInitial = measuredButton:GetWidth()
		layoutButton:SetWidth(85)
		AssertTrue(layoutButton._twFitWidth ~= nil and layoutButton._twFitWidth ~= 85,
			"the layout width differs from the last fitted width")
		AssertEq(layoutButton:GetWidth(), 85, "layout width set")

		client.ReadyAll()
		RunWarmup(6.1)
		AssertEq(Text.WarmupActive(), false, "warmup finished")
		AssertEq(layoutButton:GetWidth(), 85, "a width set by a layout is kept after the warm-up replay")
		AssertTrue(layoutButton._label._drawn, "the layout button label is drawn")
		local expected = math.max(56, #"Medida" * 6 + 30)
		AssertEq(measuredButton:GetWidth(), expected, "the button measured with a not-ready font gets its right width")
		AssertTrue(measuredButton:GetWidth() > measuredInitial, "the refitted width grew from the not-ready measure")
		AssertTrue(measuredButton._label._drawn, "the measured button label is drawn")
	end)
end)

Test("bold text #112: a failed second SetFont of the forced write goes to the retry path without the nudge", function()
	ReadiedFake(function(client)
		local path, _, flags = Theme.FontFor("header")
		local size = 12 + Text.FontOffset()
		local finalFlags = flags or ""
		local fs = client.NewFontString(nil)
		Text.Apply(fs, "header", 12)
		fs:SetText("Reintento")
		client.filesReady[path] = true
		fs._setFontBehavior = function(_, _, callSize, callFlags)
			if callSize == size and callFlags == finalFlags then
				return false
			end
			return true
		end
		local pendingBefore = Text.PendingRetryCount()

		Text.TickWarmup(0) -- stage 1: nudge succeeds, exact font fails
		AssertEq(Text.WarmupActive(), false, "warmup handed the text to the retry path")
		AssertTrue(Text.PendingRetryCount() >= pendingBefore + 1, "failed SetFont queued for retry")
		AssertEq(fs._fontObject, "GameFontHighlightSmall", "fallback font object replaces the nudge")
		AssertTrue(fs._font == nil or fs._font.size ~= size + 1, "the nudge is not left applied")

		fs._setFontBehavior = nil
		Text.ProcessRetries()
		AssertTrue(fs._font ~= nil and fs._font.path == path and fs._font.size == size and fs._font.flags == finalFlags,
			"retry applies the exact font")
		AssertTrue(fs._drawn, "retry replays the text")
		AssertEq(fs._text, "Reintento", "text preserved")
		AssertTrue(Text.PendingRetryCount() <= pendingBefore, "pending retry cleared after success")
	end)
end)

Test("bold text #112: Welcome primary button label is drawn on every step including the last one", function()
	if not Agio.Welcome or not Agio.Welcome.Open or not Agio.Welcome.ForTests.forgetFrame then
		return
	end
	local savedCreate = _G.CreateFrame
	local restore = SavePrefs({ "uiVariation", "welcomeStatus" })
	local client = NewFakeClient()
	local Welcome = Agio.Welcome
	local ok, err = pcall(function()
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		if Text.ResetForTests then Text.ResetForTests() end
		_G.CreateFrame = client.CreateFrame
		Welcome.ForTests.reset()
		Welcome.ForTests.forgetFrame()
		AssertTrue(Welcome.Open("command"), "welcome opens with the fake client")
		local root = Welcome.ForTests.frame()
		local main = nil
		for _, child in ipairs(root._children or {}) do
			if child._variant == "primary" and child._label then
				main = child
				break
			end
		end
		AssertTrue(main ~= nil and main._label ~= nil, "the welcome footer has its primary button")

		Text.TickWarmup(0) -- stage 1, files not ready yet
		client.ReadyAll()
		RunWarmup(6.1)
		AssertEq(Text.WarmupActive(), false, "warmup finished")
		AssertTrue(main._label._drawn, "primary label is drawn after the warmup")

		local steps = Welcome.ForTests.steps()
		local expectedPath, expectedSize, expectedFlags = Theme.FontFor("button_on")
		for i = 1, #steps do
			Welcome.ForTests.goTo(i)
			local id = steps[i]
			local key = Welcome.ForTests.mainLabelKey(id, Welcome.ForTests.modulesChanged())
			local expected = Agio.Strings.T("welcome", key)
			AssertEq(main._label._text, expected, "step " .. i .. " (" .. id .. ") has its main label")
			AssertTrue(main._label._drawn, "step " .. i .. " (" .. id .. ") draws the main label")
			AssertTrue(main._label._font ~= nil and main._label._font.path == expectedPath
				and main._label._font.size == expectedSize and main._label._font.flags == expectedFlags,
				"step " .. i .. " keeps the exact primary font, size and flags")
			local expectedW = math.max(56, #expected * 6 + 30)
			AssertEq(main:GetWidth(), expectedW, "step " .. i .. " keeps the button width for its label")
		end
	end)
	if Text.ResetForTests then Text.ResetForTests() end
	if Agio.Welcome and Agio.Welcome.ForTests and Agio.Welcome.ForTests.forgetFrame then
		Agio.Welcome.ForTests.reset()
		Agio.Welcome.ForTests.forgetFrame()
	end
	_G.CreateFrame = savedCreate
	restore()
	if not ok then error(err, 0) end
end)

end
