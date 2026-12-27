-- Resilience of addon texts on a cold start and window transparency (issue #112):
-- - transparency slider steps do zero SetFont calls and zero text layout callbacks;
-- - duplicate CONFIG_CHANGED events for unchanged transparency state do zero repaints;
-- - Kit.CreateSlider throttles rapid drag bursts and flushes the final value on release;
-- - the fake client below implements the client facts F1 to F4 exactly:
--   F1 SetFont blanks a string; only a SetText with a different value than the present one, in a later frame than the
--      last SetFont, while the string is visible and the loading screen is gone, draws it; SetText with the same value
--      changes nothing and SetText("") then SetText(same) in one frame is not a safe change;
--   F2 every new SetFont blanks the string again;
--   F3 readiness is per face (path, size, flags) and only a visible, non-empty re-text in a later frame with the
--      loading screen gone makes it ready;
--   F4 a window or page built or painted while hidden shows blank texts until it is re-texted one frame after its show
--      and once more at 0.25 s; frames advance by hand and C_Timer.After runs on that clock.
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
		for i = #saved, 1, -1 do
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

-- ---------------------------------------------------------------------------
-- Fake client: implements F1 to F4 exactly. Frames advance by hand; C_Timer.After runs on that clock.
-- ---------------------------------------------------------------------------

local function FaceKey(font)
	return tostring(font.path) .. "|" .. tostring(font.size) .. "|" .. tostring(font.flags or "")
end

local function IsUnder(obj, container)
	local f = obj
	local depth = 0
	while type(f) == "table" and depth < 64 do
		if f == container then
			return true
		end
		local parent = type(f.GetParent) == "function" and f:GetParent() or nil
		if parent == f or type(parent) ~= "table" then
			break
		end
		f = parent
		depth = depth + 1
	end
	return false
end

local function NewFakeClient()
	local client = {
		frames = {},
		fontStrings = {},
		now = 0,
		frame = 0,
		loading = true,
		timers = {},
		timerSeq = 0,
		faceReady = {},
	}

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
			_lastFontFrame = -1,
			_blankFrame = nil,
			_drawn = false,
			_drawnText = nil,
			_setFontBehavior = nil,
			_width = 0,
			_height = 0,
			_justify = nil,
			_layoutJustify = nil,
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
			if self._setFontBehavior and self._setFontBehavior(self, path, size, flags) == false then
				return false
			end
			self._font = { path = path, size = size, flags = flags or "" }
			self._fontObject = nil
			self._lastFontFrame = client.frame
			self._drawn = false
			self._drawnText = nil
			return true
		end
		function fs:SetFontObject(obj)
			self._fontObject = obj
			self._font = nil
			self._lastFontFrame = client.frame
			self._drawn = false
			self._drawnText = nil
		end
		function fs:GetFont()
			if not self._font then
				return nil
			end
			return self._font.path, self._font.size, self._font.flags
		end
		function fs:SetText(value)
			self._textCalls = self._textCalls + 1
			local nextValue = value == nil and "" or tostring(value)
			local previous = self._text or ""
			local changed = nextValue ~= previous
			self._text = nextValue
			if nextValue == "" then
				self._drawn = false
				self._drawnText = nil
				self._blankFrame = client.frame
				return
			end
			if not changed then
				return
			end
			if self._blankFrame == client.frame then
				return
			end
			if not self._font then
				return
			end
			if not self:IsShown() then
				return
			end
			if client.loading then
				return
			end
			if client.frame <= self._lastFontFrame then
				return
			end
			client.faceReady[FaceKey(self._font)] = true
			self._drawn = true
			self._drawnText = nextValue
			self._layoutJustify = self._justify
		end
		function fs:GetText() return self._text end
		-- The client lays a drawn text out with the justification it has at that draw: a later SetJustifyH on the same
		-- text and width keeps the old layout until the text is drawn again.
		function fs:SetJustifyH(justify)
			self._justify = justify
		end
		function fs:GetObjectType() return "FontString" end
		function fs:IsObjectType(kind) return kind == "FontString" end
		function fs:SetTextColor() end
		function fs:SetShadowOffset() end
		function fs:SetShadowColor() end
		function fs:GetStringWidth()
			if not self._font then
				return 0
			end
			if not client.faceReady[FaceKey(self._font)] then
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
		client.fontStrings[#client.fontStrings + 1] = fs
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
		function f:GetObjectType() return self.__kind or "Frame" end
		function f:IsObjectType(kind) return (self.__kind or "Frame") == kind end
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
			if self._shown ~= false then
				return self
			end
			self._shown = true
			self:_Fire("OnShow")
			return self
		end
		function f:Hide()
			if self._shown == false then
				return self
			end
			self._shown = false
			self:_Fire("OnHide")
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
		function f:GetChildren() return unpack(self._children) end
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

	client.UIParent = NewFrame("Frame", "UIParent")
	client.GameTooltip = NewFrame("GameTooltip", "GameTooltip")
	client.NewFontString = NewFontString
	client.NewFrame = NewFrame
	function client.CreateFrame(kind, name, parent)
		return NewFrame(kind, name, parent)
	end
	client.C_Timer = {
		After = function(delay, fn)
			client.timerSeq = client.timerSeq + 1
			client.timers[#client.timers + 1] = {
				at = client.now + (tonumber(delay) or 0),
				seq = client.timerSeq,
				fn = fn,
			}
		end,
		NewTicker = function()
			return { Cancel = function() end }
		end,
		NewTimer = function()
			return { Cancel = function() end }
		end,
	}
	function client.GetTime()
		return client.now
	end
	function client.Step(dt)
		dt = tonumber(dt) or 0
		client.frame = client.frame + 1
		client.now = client.now + dt
		-- Timers already due at the start of the frame; timers scheduled during the frame belong to a later frame.
		local due = {}
		for i = #client.timers, 1, -1 do
			local timer = client.timers[i]
			if timer.at <= client.now + 1e-9 then
				due[#due + 1] = timer
				table.remove(client.timers, i)
			end
		end
		table.sort(due, function(a, b)
			if a.at ~= b.at then
				return a.at < b.at
			end
			return a.seq < b.seq
		end)
		local frames = {}
		for i = 1, #client.frames do
			frames[i] = client.frames[i]
		end
		for i = 1, #frames do
			local fn = frames[i]._scripts and frames[i]._scripts.OnUpdate
			if fn then
				fn(frames[i], dt)
			end
		end
		for i = 1, #due do
			due[i].fn()
		end
	end
	function client.Advance(seconds, dt)
		local left = tonumber(seconds) or 0
		local step = tonumber(dt) or (1 / 60)
		local guard = 0
		while left > 1e-9 and guard < 100000 do
			local d = math.min(step, left)
			client.Step(d)
			left = left - d
			guard = guard + 1
		end
	end
	-- Runs the timers already due at the current clock time without advancing the frame: After(0) may fire in the same
	-- frame. Timers scheduled by those callbacks stay for the next frame.
	function client.FireDueInSameFrame()
		local due = {}
		for i = #client.timers, 1, -1 do
			local timer = client.timers[i]
			if timer.at <= client.now + 1e-9 then
				due[#due + 1] = timer
				table.remove(client.timers, i)
			end
		end
		table.sort(due, function(a, b)
			if a.at ~= b.at then
				return a.at < b.at
			end
			return a.seq < b.seq
		end)
		for i = 1, #due do
			due[i].fn()
		end
	end
	function client.SetLoadingDone()
		client.loading = false
		Agio.Events.FireWoWEventForTests("LOADING_SCREEN_DISABLED")
	end
	function client.PendingTimerCount()
		return #client.timers
	end
	function client.VisibleTexts(root)
		local out = {}
		for i = 1, #client.fontStrings do
			local fs = client.fontStrings[i]
			if fs._text ~= "" and fs:IsShown() and (root == nil or IsUnder(fs, root)) then
				out[#out + 1] = fs
			end
		end
		return out
	end
	return client
end

local function WithFake(body)
	-- Set the look before resetting the text state, while the previous client's texts are still registered: a retry left
	-- by an earlier test file must not leak into this test.
	Agio.Config.Set("uiVariation", "jade")
	local saved = {
		CreateFrame = _G.CreateFrame,
		UIParent = _G.UIParent,
		GameTooltip = _G.GameTooltip,
		C_Timer = _G.C_Timer,
		GetTime = _G.GetTime,
	}
	local client = NewFakeClient()
	_G.CreateFrame = client.CreateFrame
	_G.UIParent = client.UIParent
	_G.GameTooltip = client.GameTooltip
	_G.C_Timer = client.C_Timer
	_G.GetTime = client.GetTime
	Text.ResetForTests()
	local ok, err = pcall(body, client)
	_G.CreateFrame = saved.CreateFrame
	_G.UIParent = saved.UIParent
	_G.GameTooltip = saved.GameTooltip
	_G.C_Timer = saved.C_Timer
	_G.GetTime = saved.GetTime
	Text.ResetForTests()
	if not ok then
		error(err, 0)
	end
end

local function AssertAllVisibleDrawn(client, root, label)
	local visible = client.VisibleTexts(root)
	AssertTrue(#visible > 0, label .. ": some visible text exists")
	for i = 1, #visible do
		local fs = visible[i]
		AssertTrue(fs._drawn == true, label .. ": drawn text '" .. tostring(fs._text) .. "'")
		AssertEq(fs._drawnText, fs._text, label .. ": drawn value matches '" .. tostring(fs._text) .. "'")
	end
	return visible
end

local function FindDirectPrimary(frame)
	for i = 1, #(frame._children or {}) do
		local child = frame._children[i]
		if child._variant == "primary" and child._label then
			return child
		end
	end
	return nil
end

local function FindVisibleWithText(client, root, text)
	local visible = client.VisibleTexts(root)
	for i = 1, #visible do
		if visible[i]._text == text then
			return visible[i]
		end
	end
	return nil
end

Test("bold text #112: a failed SetFont retries and re-texts in a later frame", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		client.SetLoadingDone()
		local calls = 0
		local fs = client.NewFontString(nil)
		fs:SetText("Reintento")
		fs._setFontBehavior = function()
			calls = calls + 1
			return calls >= 3
		end
		Text.Apply(fs, "header", 12)
		AssertEq(fs._fontCalls, 1, "first attempt called")
		AssertTrue(Text.PendingRetryCount() >= 1, "failed SetFont queued for retry")
		-- One fallback object replaces the failed font until the retry succeeds.
		AssertEq(fs._fontObject, "GameFontHighlightSmall", "fallback font object applied")
		client.Step(1 / 60) -- retry driver OnUpdate: still false
		client.Step(1 / 60) -- retry driver OnUpdate: succeeds
		AssertEq(Text.PendingRetryCount(), 0, "pending retry cleared after success")
		AssertTrue(fs._drawn == false, "the retry itself does not draw in the same frame")
		client.Step(1 / 60) -- the shared flush re-texts in a later frame
		AssertTrue(fs._drawn, "the text is re-texted and drawn in a later frame")
		AssertEq(fs._text, "Reintento", "text content preserved")
		AssertTrue(fs._font ~= nil and fs._font.path == Theme.FontFor("header"), "exact font applied")
		for i = 1, #client.frames do
			local f = client.frames[i]
			AssertTrue(not (f._scripts and f._scripts.OnUpdate ~= nil), "no frame keeps an OnUpdate after the retry")
		end
	end)
	restore()
end)

Test("bold text #112: a visible text too early after a same-frame C_Timer.After(0) gets another pass next frame, hidden and empty do not", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		fs:SetText("Mismo cuadro")
		AssertTrue(client.PendingTimerCount() >= 1, "SetFont arms the shared flush")
		client.FireDueInSameFrame() -- After(0) fires in the same frame
		AssertTrue(fs._drawn == false, "a re-text in the same frame as SetFont does not draw")
		AssertEq(client.PendingTimerCount(), 1, "the visible too-early text is scheduled again for the next frame")
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the next frame pass draws it")
		AssertEq(fs._drawnText, "Mismo cuadro", "text preserved")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays after the next frame pass")

		local hiddenRoot = client.NewFrame("Frame")
		hiddenRoot:Hide()
		local hidden = Text.Create(hiddenRoot, "header", 12)
		hidden:SetText("Oculta")
		AssertEq(client.PendingTimerCount(), 1, "the hidden text SetFont arms the shared flush")
		client.FireDueInSameFrame()
		AssertEq(client.PendingTimerCount(), 0, "a hidden text still too early does not reschedule")
		AssertTrue(hidden._drawn == false, "the hidden text stays blank")

		local emptyRoot = client.NewFrame("Frame")
		local empty = Text.Create(emptyRoot, "header", 12)
		AssertEq(client.PendingTimerCount(), 1, "the empty text SetFont arms the shared flush")
		client.FireDueInSameFrame()
		AssertEq(client.PendingTimerCount(), 0, "an empty text still too early does not reschedule")
		AssertEq(Text.RetextNow(empty), false, "an empty text is not re-texted")
	end)
	restore()
end)

Test("bold text #112: an EditBox registered with Text.Register is never re-texted and never waits in the pending list", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local edit = client.NewFrame("EditBox")
		edit._text = ""
		local fontCalls, textCalls = 0, 0
		function edit:SetFont(path, size, flags)
			fontCalls = fontCalls + 1
			self._font = { path = path, size = size, flags = flags or "" }
			return true
		end
		function edit:GetFont()
			if not self._font then return nil end
			return self._font.path, self._font.size, self._font.flags
		end
		function edit:SetText(value)
			textCalls = textCalls + 1
			self._text = tostring(value or "")
		end
		function edit:GetText() return self._text end
		function edit:SetTextColor() end
		function edit:SetShadowOffset() end
		function edit:SetShadowColor() end
		Text.Register(edit, 12, "text")
		AssertEq(fontCalls, 1, "the EditBox gets its font")
		AssertEq(client.PendingTimerCount(), 0, "an EditBox is not queued for the cold-start re-text")
		edit:SetText("Texto del jugador")
		textCalls = 0
		AssertEq(Text.RetextNow(edit), false, "RetextNow never touches an EditBox")
		Text.Apply(edit, "text", 13)
		AssertEq(fontCalls, 2, "a new size sets the font")
		AssertEq(client.PendingTimerCount(), 0, "the EditBox is not left in the pending list")
		client.Advance(1.2, 1 / 60)
		AssertEq(textCalls, 0, "no SetText from the text machinery")
		AssertEq(edit._text, "Texto del jugador", "the EditBox content is untouched")
		AssertEq(edit:GetObjectType(), "EditBox", "the fake is an EditBox")
	end)
	restore()
end)

Test("bold text #112: GetFont returning a normalised path does not make every repaint call SetFont again", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		local rawGetFont = fs.GetFont
		function fs:GetFont()
			local path, size, flags = rawGetFont(self)
			if not path then return nil end
			return path:gsub("\\", "/"):lower(), size, flags
		end
		fs:SetText("Normalizado")
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the text is drawn")
		local fontCalls = fs._fontCalls
		for _ = 1, 5 do
			Text.Apply(fs, "header", 12)
		end
		client.Advance(0.3, 1 / 60)
		AssertEq(fs._fontCalls, fontCalls, "a normalised GetFont never repeats SetFont")
		AssertTrue(fs._drawn, "the text stays drawn")
		-- Another caller changes the real font: it is neither the wanted one nor the remembered one.
		local wantedPath = Theme.FontFor("header")
		fs._font = { path = "Fonts/FRIZQT__.ttf", size = fs._font.size, flags = fs._font.flags }
		Text.Apply(fs, "header", 12)
		AssertEq(fs._fontCalls, fontCalls + 1, "a different real font triggers SetFont")
		AssertEq(fs._font.path, wantedPath, "the wanted font is restored")
	end)
	restore()
end)

Test("bold text #112: GetFont returning nil for the first second does not repeat SetFont", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		local rawGetFont = fs.GetFont
		local start = client.now
		function fs:GetFont()
			if client.now < start + 1 then
				return nil
			end
			return rawGetFont(self)
		end
		fs:SetText("Tarde")
		local fontCalls = fs._fontCalls
		for _ = 1, 5 do
			Text.Apply(fs, "header", 12)
			client.Advance(0.1, 1 / 60)
		end
		AssertTrue(client.now < start + 1, "still inside the nil window")
		AssertEq(fs._fontCalls, fontCalls, "a nil GetFont with the same wanted font does not repeat SetFont")
		client.Advance(0.7, 1 / 60)
		Text.Apply(fs, "header", 12)
		AssertEq(fs._fontCalls, fontCalls, "after GetFont answers, the same wanted font still does not repeat SetFont")
	end)
	restore()
end)

Test("bold text #112: the first show of a container schedules passes at the next frame, 0.25 s and 1 s", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		fs:SetText("Tres pasos")
		Text.OnContainerShown(root)
		local hasQuarter, hasSecond = false, false
		for i = 1, #client.timers do
			local delay = client.timers[i].at - client.now
			if math.abs(delay - 0.25) < 1e-6 then
				hasQuarter = true
			elseif math.abs(delay - 1) < 1e-6 then
				hasSecond = true
			end
		end
		AssertTrue(hasQuarter, "the 0.25 s pass is armed")
		AssertTrue(hasSecond, "the 1 s pass is armed")
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the next frame pass draws the text")
		client.Advance(0.3, 1 / 60)
		AssertEq(client.PendingTimerCount(), 1, "the 1 s pass is still armed")
		fs._drawn = false -- a hitch swallowed the first two passes
		client.Advance(0.7, 1 / 60)
		AssertTrue(fs._drawn, "the 1 s pass re-texts the text")
		AssertEq(fs._drawnText, "Tres pasos", "text preserved")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays after the 1 s pass")
	end)
	restore()
end)

Test("bold text #112: cold start welcome opened 2 s after login draws every visible text within 0.3 s and never blanks it again", function()
	if not Agio.Welcome or not Agio.Welcome.Open then
		return
	end
	local Welcome = Agio.Welcome
	local restore = SavePrefs({ "uiVariation", "welcomeStatus" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Welcome.ForTests.reset()
		Welcome.ForTests.forgetFrame()
		client.SetLoadingDone() -- LOGING_SCREEN_DISABLED at login
		client.Advance(2, 1 / 60) -- the welcome opens 2 s after login
		AssertTrue(Welcome.Open("command"), "welcome opens with the fake client")
		local root = Welcome.ForTests.frame()
		local main = FindDirectPrimary(root)
		AssertTrue(main ~= nil and main._label ~= nil, "the welcome footer has its primary button")
		local steps = Welcome.ForTests.steps()
		for i = 1, #steps do
			if i > 1 then
				Welcome.ForTests.goTo(i)
			end
			local elapsed = 0
			local drawnAt = nil
			while elapsed < 0.3 - 1e-9 do
				client.Step(1 / 60)
				elapsed = elapsed + 1 / 60
				local visible = client.VisibleTexts(root)
				local allDrawn = #visible > 0
				for j = 1, #visible do
					local fs = visible[j]
					if not fs._drawn or fs._drawnText ~= fs._text then
						allDrawn = false
						break
					end
				end
				if allDrawn then
					drawnAt = elapsed
					break
				end
			end
			AssertTrue(drawnAt ~= nil, "step " .. i .. " (" .. tostring(steps[i]) .. "): every visible text drawn within 0.3 s")
			local key = Welcome.ForTests.mainLabelKey(steps[i], Welcome.ForTests.modulesChanged())
			local expectedMain = Agio.Strings.T("welcome", key)
			AssertEq(main._label._text, expectedMain, "step " .. i .. " main button label")
			AssertTrue(main._label._drawn, "step " .. i .. " main button label drawn")
			AssertEq(main._label._drawnText, expectedMain, "step " .. i .. " main button label drawn value")
			local counterText = Agio.Strings.T("welcome", "step_counter", i, #steps)
			local counter = FindVisibleWithText(client, root, counterText)
			AssertTrue(counter ~= nil, "step " .. i .. " footer counter is visible")
			AssertTrue(counter._drawn, "step " .. i .. " footer counter is drawn")
			-- Once drawn, nothing blanks a visible text of this step again.
			local remaining = 0.4
			while remaining > 1e-9 do
				client.Step(1 / 60)
				remaining = remaining - 1 / 60
				AssertAllVisibleDrawn(client, root, "step " .. i .. " after drawn")
			end
		end
		-- All loading passes (next frame, 1 s, 3 s) are over: no timer stays armed.
		client.Advance(4, 1 / 60)
		AssertAllVisibleDrawn(client, root, "welcome settled")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays scheduled after the welcome settles")
		for f = 1, #client.frames do
			local frame = client.frames[f]
			AssertTrue(not (frame._scripts and frame._scripts.OnUpdate == Text.ProcessRetries),
				"no frame keeps the text retry OnUpdate")
		end
	end)
	Welcome.ForTests.reset()
	Welcome.ForTests.forgetFrame()
	restore()
end)

Test("bold text #112: the welcome prices note without Agio Sync draws on a cold start at the largest text size without another SetFont", function()
	if not Agio.Welcome or not Agio.Welcome.Open then
		return
	end
	local Welcome = Agio.Welcome
	local restore = SavePrefs({ "uiVariation", "welcomeStatus", "uiLanguage", "uiFontOffset" })
	local savedPresent = Agio.Sync.IsPresent
	local ok, err = pcall(function()
		WithFake(function(client)
			Agio.Config.Set("uiVariation", "jade")
			Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
			Agio.Config.Set("uiLanguage", "es")
			Agio.Config.Set("uiFontOffset", 4)
			Agio.Sync.IsPresent = function() return false end
			Welcome.ForTests.reset()
			Welcome.ForTests.forgetFrame()
			client.SetLoadingDone()
			client.Advance(2, 1 / 60)
			AssertTrue(Welcome.Open("command"), "welcome opens on the cold start")
			Welcome.ForTests.goTo(4)
			local root = Welcome.ForTests.frame()
			local expected = Agio.Strings.T("welcome", "sp_no_sync")
			local note = FindVisibleWithText(client, root, expected)
			AssertTrue(note ~= nil, "the no-Sync note is visible on the prices step")
			local elapsed = 0
			while elapsed < 0.3 - 1e-9 and not (note._drawn and note._drawnText == expected) do
				client.Step(1 / 60)
				elapsed = elapsed + 1 / 60
			end
			AssertTrue(note._drawn, "the note is drawn within 0.3 s")
			AssertEq(note._drawnText, expected, "the note is drawn with its exact text")
			local fontCalls = note._fontCalls
			client.Advance(4, 1 / 60)
			AssertTrue(note._drawn and note._drawnText == expected, "the note stays drawn after the passes")
			AssertEq(note._fontCalls, fontCalls, "the note never sets its font again")
			AssertEq(Agio.Sync.IsPresent(), false, "the note was decided with Agio.Sync.IsPresent")
		end)
	end)
	Agio.Sync.IsPresent = savedPresent
	Welcome.ForTests.reset()
	Welcome.ForTests.forgetFrame()
	restore()
	if not ok then error(err, 0) end
end)

Test("bold text #112: a 5 s hitch in the first frame still draws the welcome texts that open inside it", function()
	if not Agio.Welcome or not Agio.Welcome.Open then
		return
	end
	local Welcome = Agio.Welcome
	local restore = SavePrefs({ "uiVariation", "welcomeStatus" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Welcome.ForTests.reset()
		Welcome.ForTests.forgetFrame()
		client.SetLoadingDone()
		local opened = false
		client.C_Timer.After(2, function()
			opened = Welcome.Open("command") == true
		end)
		client.Step(5) -- the first frame hitches 5 seconds
		AssertTrue(opened, "the welcome opened inside the hitch")
		local root = Welcome.ForTests.frame()
		local elapsed = 0
		local allDrawn = false
		while elapsed < 0.3 - 1e-9 do
			client.Step(1 / 60)
			elapsed = elapsed + 1 / 60
			local visible = client.VisibleTexts(root)
			allDrawn = #visible > 0
			for j = 1, #visible do
				local fs = visible[j]
				if not fs._drawn or fs._drawnText ~= fs._text then
					allDrawn = false
					break
				end
			end
			if allDrawn then
				break
			end
		end
		AssertTrue(allDrawn, "every visible welcome text is drawn within 0.3 s after the hitch")
		client.Advance(4, 1 / 60)
		AssertAllVisibleDrawn(client, root, "after the hitch")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays scheduled after the passes")
	end)
	Welcome.ForTests.reset()
	Welcome.ForTests.forgetFrame()
	restore()
end)

Test("bold text #112: a new size of a known font file is queued and re-texted in the next frame", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60) -- loading passes finish
		local parent = client.NewFrame("Frame")
		local fs = Text.Create(parent, "header", 12)
		fs:SetText("Tamano")
		local path = Theme.FontFor("header")
		local size12 = 12 + Text.FontOffset()
		client.Step(1 / 60)
		client.Step(0.25)
		AssertTrue(fs._drawn, "the first face drew the text")
		local fontCalls = fs._fontCalls
		AssertEq(fs._font.size, size12, "first face size")
		-- Same role and size again: a repaint never touches the font nor the text.
		local textCalls = fs._textCalls
		Text.Apply(fs, "header", 12)
		client.Step(1 / 60)
		AssertEq(fs._fontCalls, fontCalls, "same font repaint issues zero SetFont calls")
		AssertEq(fs._textCalls, textCalls, "same font repaint touches no text")
		-- A new size of the same file is a new face: SetFont blanks it and the next frame re-texts it.
		Text.Apply(fs, "header", 19)
		local expectedSize = 19 + Text.FontOffset()
		AssertEq(fs._fontCalls, fontCalls + 1, "new size calls SetFont once")
		AssertEq(fs._font.path, path, "same known font file")
		AssertEq(fs._font.size, expectedSize, "new size applied")
		AssertTrue(fs._drawn == false, "the new SetFont blanks the string")
		local callsBefore = fs._textCalls
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the new face is re-texted in the next frame")
		AssertEq(fs._text, "Tamano", "text preserved at the new size")
		AssertEq(fs._fontCalls, fontCalls + 1, "re-texting never calls SetFont")
		AssertTrue(fs._textCalls > callsBefore, "the text changed in a later frame")
	end)
	restore()
end)

Test("bold text #112: a page built while hidden stays pending and draws when it is shown later", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local page = client.NewFrame("Frame", nil, root)
		page:Hide()
		local fs = Text.Create(page, "header", 12)
		fs:SetText("Pagina oculta")
		client.Advance(0.5, 1 / 60)
		AssertTrue(fs._drawn == false, "hidden text does not draw")
		page:Show()
		AssertTrue(fs._drawn == false, "showing alone does not draw it")
		Text.OnContainerShown(page)
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "one frame after the show it is re-texted and drawn")
		AssertEq(fs._drawnText, "Pagina oculta", "text preserved")
		client.Advance(0.4, 1 / 60)
		AssertTrue(fs._drawn, "the 0.25 s pass keeps it drawn")
		AssertTrue(client.PendingTimerCount() > 0, "the 1 s pass is still pending after 0.25 s")
		client.Advance(0.8, 1 / 60)
		AssertTrue(fs._drawn, "the 1 s pass keeps it drawn")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays after the three passes")
	end)
	restore()
end)

Test("bold text #112: changing the skin family with the window open re-texts every text without extra SetFont calls", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade") -- Manrope
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local a = Text.Create(root, "header", 12)
		a:SetText("Titulo")
		local b = Text.Create(root, "text", 12)
		b:SetText("Cuerpo")
		Text.OnContainerShown(root)
		client.Step(1 / 60)
		client.Step(0.25)
		AssertAllVisibleDrawn(client, root, "before skin change")
		local pathA, sizeA = Theme.FontFor("header")
		local callsA, callsB = a._fontCalls, b._fontCalls
		Agio.Config.Set("uiVariation", "noche") -- Inter
		local newPath, newSize = Theme.FontFor("header")
		AssertTrue(newPath ~= pathA or newSize ~= sizeA, "the skin family changed the face")
		AssertEq(a._fontCalls, callsA + 1, "one SetFont for the new face")
		AssertEq(b._fontCalls, callsB + 1, "one SetFont for the new face (body)")
		AssertTrue(a._drawn == false or b._drawn == false, "the new SetFont blanked the string")
		local elapsed = 0
		local allDrawn = false
		while elapsed < 0.3 - 1e-9 do
			client.Step(1 / 60)
			elapsed = elapsed + 1 / 60
			local visible = client.VisibleTexts(root)
			allDrawn = #visible == 2
			for j = 1, #visible do
				local fs = visible[j]
				if not fs._drawn or fs._drawnText ~= fs._text then
					allDrawn = false
					break
				end
			end
			if allDrawn then
				break
			end
		end
		AssertTrue(allDrawn, "every text is drawn again within 0.3 s of the family change")
		AssertEq(a._text, "Titulo", "text preserved")
		AssertEq(b._text, "Cuerpo", "text preserved")
		AssertEq(a._fontCalls, callsA + 1, "re-texting the new face does not set the font again")
		AssertEq(b._fontCalls, callsB + 1, "re-texting the new face does not set the font again")
		client.Advance(0.5, 1 / 60)
		AssertAllVisibleDrawn(client, root, "after the family change")
	end)
	restore()
end)

Test("bold text #112: a text changed by the window between two passes keeps the newest value and is never overwritten", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		fs:SetText("Primero")
		Text.OnContainerShown(root) -- schedules the next-frame pass and the 0.25 s pass
		fs:SetText("Segundo") -- the window changes the text before the first pass
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the next-frame pass draws the newest text")
		AssertEq(fs._text, "Segundo", "the newest text was not overwritten by the pending pass")
		AssertEq(fs._drawnText, "Segundo", "the newest text is what was drawn")
		fs:SetText("Tercero") -- changed again between the two passes
		client.Advance(0.3, 1 / 60)
		AssertEq(fs._text, "Tercero", "the 0.25 s pass keeps the newest text")
		AssertTrue(fs._drawn, "the newest text stays drawn")
		AssertEq(fs._drawnText, "Tercero", "the drawn value is the newest text")
		client.Advance(0.8, 1 / 60)
		AssertEq(fs._text, "Tercero", "the 1 s pass keeps the newest text")
		AssertTrue(fs._drawn, "the newest text stays drawn after 1 s")
		AssertEq(client.PendingTimerCount(), 0, "no timer stays after the passes")
	end)
	restore()
end)

Test("bold text #112: SetComposed, Fit and the language keep their source, render and exact final text through re-texting", function()
	local restore = SavePrefs({ "uiVariation" })
	local language = "es"
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local composed = Text.Create(root, "header", 12)
		Text.SetComposed(composed, function() return "Idioma " .. language end)
		local fit = Text.Create(root, "header", 12)
		local fitShown = Text.Fit(fit, function() return "Texto " .. language end, 500)
		local coloured = Text.Create(root, "header", 12)
		local colouredShown = Text.Fit(coloured, "|cffffd100Hola mundo largo|r", 54)
		AssertTrue(colouredShown:find("|cffffd100", 1, true) ~= nil, "colour code kept by Fit")
		AssertTrue(colouredShown:find("|r", 1, true) ~= nil, "colour closed by Fit")
		Text.OnContainerShown(root)
		client.Step(1 / 60)
		client.Step(0.25)
		AssertAllVisibleDrawn(client, root, "composed and fitted texts")
		AssertEq(composed._text, "Idioma es", "composed text exact")
		AssertEq(fit._text, fitShown, "fit text exact")
		AssertEq(coloured._text, colouredShown, "fitted coloured text keeps colour codes and ellipsis exactly")
		AssertTrue(type(composed._twRender) == "function", "SetComposed keeps its render")
		AssertTrue(type(fit._twRender) == "function", "Fit keeps its render")
		local fontCalls = composed._fontCalls
		AssertTrue(Text.RetextNow(composed), "RetextNow re-texts the composed text")
		AssertTrue(Text.RetextNow(fit), "RetextNow re-texts the fitted text")
		AssertTrue(Text.RetextNow(coloured), "RetextNow re-texts the coloured text")
		AssertEq(composed._text, "Idioma es", "RetextNow keeps the exact composed text")
		AssertEq(fit._text, fitShown, "RetextNow keeps the exact fitted text")
		AssertEq(coloured._text, colouredShown, "RetextNow keeps colour codes and ellipsis")
		AssertEq(composed._fontCalls, fontCalls, "RetextNow never calls SetFont")
		AssertTrue(type(composed._twRender) == "function", "RetextNow keeps the composed render")
		AssertTrue(type(fit._twRender) == "function", "RetextNow keeps the fitted render")
		client.Step(1 / 60)
		language = "en"
		Text.RefreshLanguage()
		AssertEq(composed._text, "Idioma en", "SetComposed follows the language after re-texting")
		AssertEq(fit._text, "Texto en", "Fit follows the language after re-texting")
		AssertTrue(composed._drawn and fit._drawn and coloured._drawn, "language texts stay drawn")
		client.Advance(0.5, 1 / 60)
		AssertAllVisibleDrawn(client, root, "language change")
	end)
	restore()
end)

Test("bold text #112: re-texting a button label keeps a layout width and refits a label measured before its face was ready", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local parent = client.NewFrame("Frame")
		local layoutButton = Theme.Button.Create(parent, { text = "Layout", variant = "primary" })
		local measuredButton = Theme.Button.Create(parent, { text = "Medida", variant = "primary" })
		AssertEq(measuredButton._label:GetStringWidth(), 0, "the label measures 0 before its face is ready")
		local measuredInitial = measuredButton:GetWidth()
		layoutButton:SetWidth(85)
		AssertTrue(layoutButton._twFitWidth ~= nil and layoutButton._twFitWidth ~= 85,
			"the layout width differs from the last fitted width")
		AssertEq(layoutButton:GetWidth(), 85, "layout width set")
		Text.OnContainerShown(parent)
		client.Step(1 / 60)
		client.Step(0.25)
		AssertEq(layoutButton:GetWidth(), 85, "a width set by a layout is kept on re-text")
		AssertTrue(layoutButton._label._drawn, "the layout button label is drawn")
		local expected = math.max(56, #"Medida" * 6 + 30)
		AssertEq(measuredButton:GetWidth(), expected, "the button measured before its face was ready gets its right width")
		AssertTrue(measuredButton:GetWidth() > measuredInitial, "the refitted width grew from the not-ready measure")
		AssertTrue(measuredButton._label._drawn, "the measured button label is drawn")
		local fontCalls = layoutButton._label._fontCalls
		Text.OnContainerShown(parent)
		client.Advance(0.3, 1 / 60)
		AssertEq(layoutButton:GetWidth(), 85, "a later re-text keeps the layout width")
		AssertEq(layoutButton._label._fontCalls, fontCalls, "a later re-text never sets the font")
	end)
	restore()
end)

Test("bold text #112: re-texting never calls SetFont and nothing is scheduled when all is ready", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "header", 12)
		fs:SetText("Listo")
		Text.OnContainerShown(root)
		client.Step(1 / 60)
		client.Step(0.25)
		client.Advance(0.8, 1 / 60)
		AssertTrue(fs._drawn, "the text is drawn")
		AssertEq(client.PendingTimerCount(), 0, "all loading and show passes are done")
		local fontCalls, textCalls = fs._fontCalls, fs._textCalls
		AssertTrue(Text.RetextNow(fs), "RetextNow re-texts a visible non-empty registered text")
		AssertEq(fs._fontCalls, fontCalls, "RetextNow issues zero SetFont calls")
		AssertTrue(fs._textCalls > textCalls, "RetextNow changes the text twice and restores it")
		AssertEq(fs._text, "Listo", "RetextNow keeps the exact final text")
		AssertEq(fs._drawnText, "Listo", "RetextNow ends drawn with the exact text")
		-- A repaint with the same font never touches font or text and schedules nothing.
		textCalls = fs._textCalls
		Text.Apply(fs, "header", 12)
		Text.Apply(fs, "header", 12)
		AssertEq(fs._fontCalls, fontCalls, "same font repaint issues zero SetFont calls")
		AssertEq(fs._textCalls, textCalls, "same font repaint touches no text")
		AssertEq(client.PendingTimerCount(), 0, "nothing is scheduled when nothing is pending and every face is ready")
		for i = 1, #client.frames do
			local frame = client.frames[i]
			AssertTrue(not (frame._scripts and frame._scripts.OnUpdate ~= nil), "no frame keeps an OnUpdate")
		end
		-- An empty or hidden text is not re-texted.
		local hidden = Text.Create(root, "header", 12)
		hidden:Hide()
		hidden:SetText("Oculto")
		AssertEq(Text.RetextNow(hidden), false, "a hidden text is not re-texted")
		local empty = Text.Create(root, "header", 12)
		AssertEq(Text.RetextNow(empty), false, "an empty text is not re-texted")
	end)
	restore()
end)

Test("bold text #112: Theme.Window.Create hooks OnShow with HookScript so a later SetScript does not remove the text re-text", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		Agio.Config.Set("uiVariation", "jade")
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local window = Theme.Window.Create({ key = "fallback", title = "Ventana" })
		local fs = Text.Create(window.content, "header", 12)
		fs:SetText("Contenido")
		client.Advance(0.5, 1 / 60)
		AssertTrue(fs._drawn == false, "text built hidden stays blank")
		window:SetScript("OnShow", function() end) -- a later SetScript must not remove the hook
		window:Show()
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the window show hook re-texted the visible text in the next frame")
		AssertEq(fs._text, "Contenido", "text preserved")
		client.Advance(1.1, 1 / 60)
		local callsAfterShown = fs._textCalls
		window:Show() -- repeated Show on a shown window does nothing
		AssertEq(client.PendingTimerCount(), 0, "a repeated Show schedules no pass")
		AssertEq(fs._textCalls, callsAfterShown, "a repeated Show does not re-text")
		window:Hide()
		window:SetScript("OnShow", function() end)
		fs:SetText("Contenido") -- same value changes nothing
		fs._drawn = false -- force the next show to depend on the hook
		window:Show()
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the hook survives every later SetScript")
	end)
	restore()
end)

-- Issue #148: the client keeps the layout of a drawn text when only its justification changes. Text.SetAlign re-texts the
-- text when the alignment changes, keeping its source and render, and does nothing for the same alignment.
Test("bold text #148: SetAlign re-lays out a drawn text only when the alignment changes", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local fs = Text.Create(root, "text", 12)
		fs:SetText("Ancho")
		client.Step(1 / 60)
		AssertTrue(fs._drawn, "the text is drawn")
		fs:SetJustifyH("LEFT") -- a raw change: the drawn layout stays as it was
		AssertEq(fs._layoutJustify, nil, "a raw SetJustifyH leaves the drawn layout")
		local textCalls, fontCalls = fs._textCalls, fs._fontCalls
		AssertTrue(Text.SetAlign(fs, "CENTER"), "a new alignment is applied")
		AssertEq(fs._justify, "CENTER", "the justification is set")
		AssertEq(fs._layoutJustify, "CENTER", "the drawn text is laid out again with the new justification")
		AssertEq(fs._drawnText, "Ancho", "the text is drawn again with its text")
		AssertTrue(fs._textCalls > textCalls, "the text is re-set")
		AssertEq(fs._fontCalls, fontCalls, "SetAlign never calls SetFont")
		textCalls = fs._textCalls
		AssertTrue(not Text.SetAlign(fs, "CENTER"), "the same alignment changes nothing")
		AssertEq(fs._textCalls, textCalls, "the text is not re-set for the same alignment")
		AssertTrue(Text.SetAlign(fs, "RIGHT"), "the next alignment is applied")
		AssertEq(fs._layoutJustify, "RIGHT", "the layout follows the next alignment")
	end)
	restore()
end)

Test("bold text #148: SetAlign keeps the i18n source and the render of a text", function()
	local restore = SavePrefs({ "uiVariation" })
	Agio.Strings.Register("text_align_test", { label = { es = "Etiqueta", en = "Label" } })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		local sourced = Text.Create(root, "text", 12)
		sourced:SetText(Agio.Strings.T("text_align_test", "label"))
		local source = sourced._twSource
		AssertTrue(source ~= nil, "a T text is bound to its source")
		local composed = Text.Create(root, "text", 12)
		local render = function() return "Compuesto" end
		Text.SetComposed(composed, render)
		client.Step(1 / 60)
		AssertTrue(sourced._drawn and composed._drawn, "both texts are drawn")
		Text.SetAlign(sourced, "CENTER")
		Text.SetAlign(composed, "CENTER")
		client.Step(1 / 60)
		AssertTrue(sourced._twSource == source, "the source table survives the re-text")
		AssertEq(sourced._drawnText, Agio.Strings.T("text_align_test", "label"), "the source text is drawn again")
		AssertTrue(composed._twRender == render, "the render function survives the re-text")
		AssertEq(composed._drawnText, "Compuesto", "the composed text is drawn again")
	end)
	restore()
end)

Test("bold text #148: SetAlign on a hidden text lays it out again when its container is shown", function()
	local restore = SavePrefs({ "uiVariation" })
	WithFake(function(client)
		client.SetLoadingDone()
		client.Advance(4, 1 / 60)
		local root = client.NewFrame("Frame")
		root:Hide()
		local fs = Text.Create(root, "text", 12)
		fs:SetText("Oculto")
		client.Step(1 / 60)
		AssertTrue(fs._drawn == false, "a hidden text is not drawn")
		Text.SetAlign(fs, "CENTER")
		client.Step(1 / 60)
		AssertTrue(fs._layoutJustify ~= "CENTER", "a hidden text is not laid out while hidden")
		root:Show()
		Text.OnContainerShown(root)
		client.Step(1 / 60)
		AssertEq(fs._layoutJustify, "CENTER", "shown: the text is laid out with the new alignment")
		AssertEq(fs._drawnText, "Oculto", "the text is drawn with its text")
	end)
	restore()
end)

end
