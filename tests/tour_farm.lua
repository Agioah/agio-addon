-- Offline checks of the Farm guided tour (Agio_Farm/UI/Tours/Farm.lua): its texts in es and en within the limits, its
-- registration under the two window keys of the widget (full and compact), the zones each step resolves to in the widget
-- built on a frame stub, and that a step lights and changes nothing. Loaded by tests/run.lua:
--   assert(loadfile("../tests/tour_farm.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Widget = Agio.FarmWidget
	local STRINGS = "tour_farm"
	local MAX_TITLE_WORDS = 3
	local MAX_TEXT_CHARS = 110
	-- Openers the guided tour never uses: the text says what the player gets, not where the thing is.
	local BANNED_OPENERS = { "Aquí puedes", "Este botón", "En esta zona", "Here you can", "This button", "In this area" }

	-- ---------------------------------------------------------------------------
	-- Frame stub (the widget API the window build uses; the same shape as tests/farm_ui.lua)
	-- ---------------------------------------------------------------------------
	local function Noop() end
	local M = {}
	local Meta = {}
	Meta.__index = function(t, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") and k ~= "CloseButton" and k ~= "NineSlice" and k ~= "ScrollBar" then
			return Noop
		end
		return nil
	end

	local function NewPiece(kind, parent)
		return setmetatable({ __type = kind, __parent = parent, __shown = true, __text = "", __w = 100, __h = 100,
			__alpha = 1, __enabled = true, __scripts = {}, __points = {} }, Meta)
	end

	function M:SetText(t) self.__text = tostring(t or "") end
	function M:GetText() return self.__text or "" end
	function M:SetShown(v) self.__shown = v and true or false end
	function M:Show() self.__shown = true end
	function M:Hide() self.__shown = false end
	function M:IsShown() return self.__shown == true end
	function M:IsVisible() return self.__shown == true end
	function M:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
	function M:SetWidth(w) self.__w = w or 0 end
	function M:SetHeight(h) self.__h = h or 0 end
	function M:GetWidth() return self.__w end
	function M:GetHeight() return self.__h end
	function M:SetResizeBounds(minW, minH, maxW, maxH) self.__bounds = { minW, minH, maxW, maxH } end
	function M:SetAlpha(a) self.__alpha = a end
	function M:GetAlpha() return self.__alpha or 1 end
	function M:SetVertexColor(r, g, b, a) self.__vcolor = { r, g, b, a } end
	function M:SetEnabled(v) self.__enabled = v ~= false end
	function M:IsEnabled() return self.__enabled ~= false end
	function M:SetScript(event, fn) self.__scripts[event] = fn end
	function M:GetScript(event) return self.__scripts[event] end
	function M:HookScript(event, fn)
		local prev = self.__scripts[event]
		self.__scripts[event] = function(...)
			if prev then
				prev(...)
			end
			return fn(...)
		end
	end
	function M:GetParent() return self.__parent end
	function M:ClearAllPoints() self.__points = {} end
	function M:SetPoint(point, rel, relPoint, x, y)
		self.__points[#self.__points + 1] = { point, rel, relPoint, x, y }
	end
	function M:SetAllPoints() end
	function M:CreateTexture() return NewPiece("Texture", self) end
	function M:CreateMaskTexture() return NewPiece("Texture", self) end
	function M:CreateFontString() return NewPiece("FontString", self) end
	function M:GetStringWidth()
		local shown = (self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		return #shown * 6
	end
	function M:GetStringHeight() return 12 end
	function M:GetLeft() return 0 end
	function M:GetTop() return 0 end
	function M:GetBottom() return 0 end
	function M:GetRight() return 0 end
	function M:GetEffectiveScale() return 1 end
	function M:GetScale() return 1 end
	function M:GetFrameLevel() return 1 end
	function M:GetNumChildren() return 0 end

	local saved = {}
	local function Save(name)
		saved[#saved + 1] = { name, rawget(_G, name) }
	end

	-- Runs fn with the stub installed and the widget built from nothing; the globals and the stored layout are restored.
	local function WithStub(fn)
		Widget.ResetForTests()
		Save("CreateFrame")
		Save("UIParent")
		Save("UnitName")
		Save("UISpecialFrames")
		Save("NineSliceUtil")
		_G.UISpecialFrames = {}
		_G.NineSliceUtil = { ApplyLayoutByName = function() end }
		_G.UIParent = NewPiece("Frame", nil)
		_G.CreateFrame = function(frameType, name, parent, template)
			local f = NewPiece(frameType or "Frame", parent)
			f.__name, f.__template = name, template
			if name then
				Save(name)
				_G[name] = f
			end
			return f
		end
		_G.UnitName = function() return "Tester" end
		local savedLayout = Agio.db and Agio.db.windowLayout and Agio.db.windowLayout.farmWidget
		local ok, err = pcall(fn)
		if Agio.db and Agio.db.windowLayout then
			Agio.db.windowLayout.farmWidget = savedLayout
		end
		if Widget.IsShown() then
			Widget.Hide()
		end
		for i = #saved, 1, -1 do
			_G[saved[i][1]] = saved[i][2]
		end
		saved = {}
		Widget.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function FreshDb()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
	end

	-- UTF-8 characters of a text (the limit counts letters, not bytes).
	local function Chars(s)
		local _, continuation = s:gsub("[\128-\191]", "")
		return #s - continuation
	end

	local function Words(s)
		local _, n = s:gsub("%S+", "")
		return n
	end

	local function Steps()
		return Agio.Tour.Get("farm", "_").steps
	end

	local function Entry(key)
		local entry = Agio.Strings.Entry(STRINGS, key)
		AssertTrue(entry ~= nil, "the string " .. key .. " is registered")
		return entry
	end

	-- ---------------------------------------------------------------------------
	-- Registration and texts
	-- ---------------------------------------------------------------------------
	Test("Farm tour: registered under the full and the compact widget key, four steps each, with the tour_farm strings", function()
		local full = Agio.Tour.Get("farm", "_")
		local compact = Agio.Tour.Get("farmCompact", "_")
		AssertTrue(full ~= nil, "the full widget has a tour")
		AssertTrue(compact ~= nil, "the compact widget has a tour")
		AssertEq(full.strings, STRINGS, "the full tour reads tour_farm")
		AssertEq(compact.strings, STRINGS, "the compact tour reads tour_farm")
		AssertEq(#full.steps, 4, "four steps in the full view")
		AssertEq(#compact.steps, 4, "four steps in the compact view")
	end)

	Test("Farm tour: every title and text has es and en, the titles 1 to 3 words, the texts under 110 letters", function()
		for i, step in ipairs(Steps()) do
			AssertTrue(type(step.at) == "function", "step " .. i .. " has its zone")
			local title, text = Entry(step.title), Entry(step.text)
			for _, lang in ipairs({ "es", "en" }) do
				local t, x = title[lang], text[lang]
				AssertTrue(type(t) == "string" and t ~= "", "step " .. i .. " title in " .. lang)
				AssertTrue(type(x) == "string" and x ~= "", "step " .. i .. " text in " .. lang)
				AssertTrue(Words(t) >= 1 and Words(t) <= MAX_TITLE_WORDS, "step " .. i .. " title in " .. lang .. " has 1 to 3 words: " .. t)
				AssertTrue(Chars(x) < MAX_TEXT_CHARS, "step " .. i .. " text in " .. lang .. " is under 110 letters: " .. Chars(x))
			end
		end
	end)

	Test("Farm tour: each text is one sentence, starts with what the player gets, and no two steps open with the same word", function()
		local previous = {}
		for i, step in ipairs(Steps()) do
			local entry = Entry(step.text)
			for _, lang in ipairs({ "es", "en" }) do
				local x = entry[lang]
				AssertEq(x:sub(-1), ".", "step " .. i .. " ends its one sentence in " .. lang)
				AssertEq(select(2, x:gsub("%.", "")), 1, "step " .. i .. " has one full stop in " .. lang)
				AssertEq(x:find("!", 1, true), nil, "step " .. i .. " has no exclamation in " .. lang)
				for _, opener in ipairs(BANNED_OPENERS) do
					AssertEq(x:find(opener, 1, true), nil, "step " .. i .. " does not open with " .. opener)
				end
				local first = x:match("^(%S+)")
				AssertTrue(previous[lang] ~= first, "step " .. i .. " does not open with the word of the step before in " .. lang)
				previous[lang] = first
			end
		end
	end)

	Test("Farm tour: one tour with no quick version (no key steps); the mouse hint is on the controls step only", function()
		local steps = Steps()
		for i, step in ipairs(steps) do
			AssertEq(step.key, nil, "step " .. i .. " has no key: there is one tour")
		end
		AssertEq(steps[1].mouse, "left", "the controls step shows the left click that starts it")
		for i = 2, #steps do
			AssertEq(steps[i].mouse, nil, "step " .. i .. " has no mouse action")
		end
	end)

	Test("Farm tour: the Spanish texts are neutral (tú, no voseo)", function()
		local voseo = { "vos", "podés", "tenés", "querés", "elegí", "mirá", "pulsá", "recogé", "sabés", "hacé", "usá", "cerrá", "abrí", "tocá" }
		for _, step in ipairs(Steps()) do
			for _, key in ipairs({ step.title, step.text }) do
				local es = Entry(key).es
				for _, form in ipairs(voseo) do
					AssertEq(es:find(form, 1, true), nil, key .. " has no voseo form " .. form)
				end
			end
		end
	end)

	Test("Farm tour: the control texts name the buttons with the widget's own labels", function()
		local controls = Entry("controls_text")
		for _, label in ipairs({ "btn_start", "btn_pause", "btn_reset" }) do
			local names = Agio.Strings.Entry("farm_widget", label)
			AssertTrue(names ~= nil, "the widget has " .. label)
			AssertTrue(controls.es:find(names.es, 1, true) ~= nil, "the Spanish control text names " .. names.es)
			AssertTrue(controls.en:find(names.en, 1, true) ~= nil, "the English control text names " .. names.en)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- Zones in the built widget
	-- ---------------------------------------------------------------------------
	Test("Farm tour: in the full widget every step resolves to shown frames", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local window = Widget.FrameForTests()
			AssertTrue(window ~= nil, "the widget is built")
			local shown = 0
			for i, step in ipairs(Steps()) do
				local zone = step.at(window)
				AssertTrue(zone ~= nil, "step " .. i .. " lights a zone in the full view")
				for _, f in ipairs(zone) do
					AssertTrue(f:IsShown(), "step " .. i .. " lights only shown frames")
				end
				shown = shown + 1
			end
			AssertEq(shown, 4, "all four steps show in the full view")
		end)
	end)

	Test("Farm tour: in the compact widget the full-only zones are skipped and three steps show when the list is empty", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			Widget.SetMode("compact")
			local window = Widget.FrameForTests()
			AssertEq(Widget.StateForTests().mode, "compact", "the widget is in the compact view")
			local shown = {}
			for i, step in ipairs(Steps()) do
				local zone = step.at(window)
				if zone then
					for _, f in ipairs(zone) do
						AssertTrue(f:IsShown(), "step " .. i .. " lights only shown frames")
					end
				end
				shown[i] = zone ~= nil
			end
			AssertEq(shown[1], true, "the controls show in the compact view")
			AssertEq(shown[2], true, "the figures of the footer show in the compact view")
			AssertEq(shown[3], false, "the most valuable step is skipped with no item (the pinned row is hidden)")
			AssertEq(shown[4], true, "the list shows in the compact view (its empty state)")
		end)
	end)

	Test("Farm tour: a window that is not the widget, or a widget not built, gives no zone and no error", function()
		FreshDb()
		WithStub(function()
			for i, step in ipairs(Steps()) do
				AssertEq(step.at(nil), nil, "step " .. i .. " with no window")
				AssertEq(step.at({}), nil, "step " .. i .. " with another window")
			end
			Widget.Show()
			for i, step in ipairs(Steps()) do
				AssertEq(step.at({}), nil, "step " .. i .. " with another frame, when the widget is built")
			end
		end)
	end)

	Test("Farm tour: lighting the zones changes no session and keeps the widget as it was", function()
		FreshDb()
		WithStub(function()
			Widget.Show()
			local window = Widget.FrameForTests()
			local stateBefore = Agio.FarmSession.GetState()
			local modeBefore = Widget.StateForTests().mode
			for _, step in ipairs(Steps()) do
				step.at(window)
			end
			AssertEq(Agio.FarmSession.GetState(), stateBefore, "the session state is the same")
			AssertEq(Widget.StateForTests().mode, modeBefore, "the widget view is the same")
			AssertEq(Widget.IsShown(), true, "the widget is still shown")
		end)
	end)
end
