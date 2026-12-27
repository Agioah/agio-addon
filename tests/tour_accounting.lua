-- Offline tests of the guided tour of the accounting Dashboard (Agio_Accounting/UI/Tours/Accounting.lua): one tour per section
-- (summary, moves, items and the farm tab), each one walking the section from top to bottom in 4 to 6 steps. The texts keep the
-- brief's limits in es and en (one sentence of up to 110 characters, a title of one to four words, neutral Spanish with no
-- voseo). Every step's zone resolves to a shown frame of the Dashboard the offline harness builds, and to nil without error when
-- its zone is missing or hidden. The steps only read frames: nothing is clicked or written.
-- Loaded by tests/run.lua with the accounting files.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local STRINGS = "tour_accounting"
	local SECTIONS = { "summary", "moves", "items", "farm" }

	-- Characters of a text, not bytes: an accent counts once.
	local function Chars(s)
		return #s - select(2, s:gsub("[\128-\191]", ""))
	end

	local function Words(s)
		local n = 0
		for _ in s:gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	-- The sentences of a text: one full stop, question or exclamation mark each.
	local function Sentences(s)
		return select(2, s:gsub("[%.!?]", ""))
	end

	-- Forms of the Spanish voseo, which the texts never use (the neutral "tú" only).
	local VOSEO = { "podés", "elegí", "tenés", "querés", "mirá", "sabés", "pasá", "fijate", "sacá", "buscá", "vos " }

	-- Openings the brief forbids: a text starts with what the player gets, never with a filler.
	local FILLER = { "aquí", "este botón", "en esta zona", "here you can", "this button", "in this area" }

	-- A recording frame stub, as tests/dashboard_qa2.lua builds it: texts, anchors, sizes and visibility are kept; the other
	-- methods do nothing. IsVisible reads the frame's own flag (the stub has no parent chain).
	local function Widget(kind, parent)
		local w = { _kind = kind, _parent = parent, _text = "", _points = {}, _children = {}, _scripts = {}, _shown = true }
		if parent and parent._children then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then
					return function(self) return Widget("FontString", self) end
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" then
					return function(self) return Widget("Texture", self) end
				end
				if k == "CreateLine" then
					return function() return nil end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return 6 * #self._text end end
				if k == "GetStringHeight" then return function() return 12 end end
				if k == "GetLeft" or k == "GetTop" or k == "GetRight" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetEffectiveScale" or k == "GetScale" then return function() return 1 end end
				if k == "SetPoint" then return function(self, ...) self._points[#self._points + 1] = { ... } end end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				if k == "SetScript" then return function(self, name, fn) self._scripts[name] = fn end end
				if k == "GetScript" then return function(self, name) return self._scripts[name] end end
				return function() end
			end,
		})
	end

	-- Runs fn with the stubs of the frames and the client locale, restored afterwards even when fn fails.
	local function WithFrames(fn)
		local prev = { create = _G.CreateFrame, locale = _G.GetLocale, uiparent = _G.UIParent }
		_G.GetLocale = function() return "esES" end
		_G.CreateFrame = function(kind, _, parent) return Widget(kind, parent) end
		_G.UIParent = Widget("Frame")
		local ok, err = pcall(fn)
		_G.CreateFrame, _G.GetLocale, _G.UIParent = prev.create, prev.locale, prev.uiparent
		if not ok then
			error(err, 0)
		end
	end

	-- Every step of the four tours, as fn(section, index, step).
	local function EachStep(fn)
		for _, section in ipairs(SECTIONS) do
			local def = Agio.Tour.Get("dashboard", section)
			AssertTrue(def ~= nil, section .. ": the tour is registered under the dashboard window")
			AssertEq(def.section, section, section .. ": the tour names its section")
			AssertEq(def.strings, STRINGS, section .. ": the tour reads its own strings")
			for i = 1, #def.steps do
				fn(section, i, def.steps[i])
			end
		end
	end

	-- The sections the window shows: the farm tab joins it only when Agio_Farm is loaded before this file runs.
	local function ShownSections()
		local listed = {}
		for _, key in ipairs(Agio.UI.DashboardFrame.TabKeys()) do
			listed[key] = true
		end
		local out = {}
		for _, section in ipairs(SECTIONS) do
			if listed[section] then
				out[#out + 1] = section
			end
		end
		return out
	end

	Test("Tour accounting: each section is one tour of 4 to 6 steps, with no key step", function()
		for _, section in ipairs(SECTIONS) do
			local def = Agio.Tour.Get("dashboard", section)
			AssertTrue(def ~= nil, section .. ": the tour is registered")
			AssertTrue(#def.steps >= 4 and #def.steps <= 6, section .. ": " .. #def.steps .. " steps, 4 to 6 expected")
		end
		EachStep(function(section, i, step)
			AssertEq(step.key, nil, section .. " step " .. i .. ": no key (one tour, the same for the first time and the ?)")
		end)
	end)

	Test("Tour accounting: every title and text has an es and an en text, within the limits of the brief", function()
		EachStep(function(section, i, step)
			local where = section .. " step " .. i
			AssertTrue(type(step.at) == "function", where .. ": a zone function")
			for _, lang in ipairs({ "es", "en" }) do
				local title = Agio.Strings.Entry(STRINGS, step.title)
				local text = Agio.Strings.Entry(STRINGS, step.text)
				AssertTrue(title and title[lang] and title[lang] ~= "", where .. ": title in " .. lang)
				AssertTrue(text and text[lang] and text[lang] ~= "", where .. ": text in " .. lang)
				AssertTrue(Words(title[lang]) >= 1 and Words(title[lang]) <= 4, where .. " " .. lang .. ": the title has one to four words")
				AssertTrue(Chars(text[lang]) <= 110, where .. " " .. lang .. ": the text has up to 110 characters (" .. Chars(text[lang]) .. ")")
				AssertEq(Sentences(text[lang]), 1, where .. " " .. lang .. ": one sentence")
				AssertTrue(not text[lang]:find("!", 1, true) and not text[lang]:find("¡", 1, true), where .. " " .. lang .. ": no exclamation")
			end
		end)
	end)

	Test("Tour accounting: the Spanish texts use the neutral tú, never the voseo", function()
		EachStep(function(section, i, step)
			local title = Agio.Strings.Entry(STRINGS, step.title).es
			local text = Agio.Strings.Entry(STRINGS, step.text).es
			for _, form in ipairs(VOSEO) do
				AssertTrue(not text:find(form, 1, true), section .. " step " .. i .. ": no voseo (" .. form .. ") in the text")
				AssertTrue(not title:find(form, 1, true), section .. " step " .. i .. ": no voseo in the title")
			end
		end)
	end)

	Test("Tour accounting: a mouse hint names a real button, and no two steps in a row open with the same word", function()
		EachStep(function(section, i, step)
			if step.mouse ~= nil then
				AssertTrue(step.mouse == "left" or step.mouse == "middle" or step.mouse == "right" or step.mouse == "drag",
					section .. " step " .. i .. ": a known mouse button")
			end
		end)
		for _, section in ipairs(SECTIONS) do
			local previous = {}
			for i, step in ipairs(Agio.Tour.Get("dashboard", section).steps) do
				for _, lang in ipairs({ "es", "en" }) do
					local text = Agio.Strings.Entry(STRINGS, step.text)[lang]
					local first = text:match("^(%S+)")
					local where = section .. " step " .. i .. " " .. lang
					AssertTrue(first ~= previous[lang], where .. ": the opening word is not the one of the step before")
					previous[lang] = first
					local lower = text:lower()
					for _, filler in ipairs(FILLER) do
						AssertTrue(lower:sub(1, #filler) ~= filler, where .. ": no filler opening")
					end
				end
			end
		end
	end)

	Test("Tour accounting: the Dashboard publishes the period picker and the zones of its four sections", function()
		WithFrames(function()
			local window = Agio.UI.DashboardFrame.BuildForTests()
			AssertTrue(window ~= nil, "the Dashboard is built by the offline harness")
			AssertTrue(window.periodPicker ~= nil, "the period picker is published")
			AssertTrue(type(window.tourParts) == "table", "the window publishes tourParts")
			for _, section in ipairs(ShownSections()) do
				AssertTrue(type(window.tourParts[section]) == "table", section .. ": its zones are published")
			end
		end)
	end)

	Test("Tour accounting: every zone resolves to a shown frame, and to nil without error when it is missing", function()
		WithFrames(function()
			local window = Agio.UI.DashboardFrame.BuildForTests()
			-- The window the steps read: the pickers and the section's own zones, all on screen. The character filter is
			-- built when the window first shows a section, which the stub does not run, so a shown stand-in takes its place.
			local function WindowOf(section)
				return { periodPicker = window.periodPicker, characterPicker = window.characterPicker or Widget("Frame"),
					tourParts = { [section] = window.tourParts[section] } }
			end
			for _, section in ipairs(ShownSections()) do
				local win = WindowOf(section)
				for i, step in ipairs(Agio.Tour.Get("dashboard", section).steps) do
					local where = section .. " step " .. i
					AssertTrue(step.at(nil) == nil, where .. ": nil without a window")
					AssertTrue(step.at({}) == nil, where .. ": nil without the zones")
					AssertTrue(step.at(win) ~= nil, where .. ": the zone is shown in the built Dashboard")
				end
			end
		end)
	end)

	Test("Tour accounting: a hidden zone resolves to nil, so its step is skipped", function()
		WithFrames(function()
			local window = Agio.UI.DashboardFrame.BuildForTests()
			local win = { periodPicker = window.periodPicker, characterPicker = window.characterPicker or Widget("Frame"),
				tourParts = { summary = window.tourParts.summary } }
			local steps = Agio.Tour.Get("dashboard", "summary").steps
			-- The pickers step is one zone of the two pickers: it keeps the one on screen, and skips only when both are hidden.
			window.periodPicker:Hide()
			AssertEq(#steps[1].at(win), 1, "a hidden period picker leaves the character filter in the step")
			win.characterPicker:Hide()
			AssertTrue(steps[1].at(win) == nil, "both pickers hidden skip the pickers step")
			window.periodPicker:Show()
			win.characterPicker:Show()
			AssertEq(#steps[1].at(win), 2, "the pickers show again")
			for _, card in ipairs(window.tourParts.summary.kpis) do
				card:Hide()
			end
			AssertTrue(steps[2].at(win) == nil, "hidden cards skip the figures step")
			for _, card in ipairs(window.tourParts.summary.kpis) do
				card:Show()
			end
			AssertTrue(steps[2].at(win) ~= nil, "the cards show again")
		end)
	end)
end
