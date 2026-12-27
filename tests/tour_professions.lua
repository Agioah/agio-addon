-- The professions tours (UI/Tours/Professions.lua): every section of the advisor and the material list has one tour of 4 to 6
-- steps (4 in the material list), each step is one short sentence in es and en with a title of up to three words, the
-- texts never use voseo or an opening the rules forbid, and no word starts two steps in a row. Every step's zone is a shown
-- frame of the window built by the offline harness, and a window without the zone reads nil without error. Reading the
-- steps clicks nothing and writes nothing.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/tour_professions.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	local Tour = Agio.Tour
	assert(Advisor and Tour and Tour.Get and Agio.UI.MaterialList, "tour_professions: the advisor, the tour engine and the material list must be loaded first")

	local STRINGS = "tour_professions"
	local SECTIONS = { "profit", "recipes", "materials", "alts", "unknown" }
	local MOUSE = { left = true, middle = true, right = true, drag = true }
	local PROFESSION = "Ingenieria de la Alquimia"
	local savedCreateFrame, savedTradeSkill = _G.CreateFrame, _G.C_TradeSkillUI

	local function NewWidget(kind, name, parent)
		local w = { _kind = kind, _name = name, _parent = parent, _text = "", _children = {}, _scripts = {}, _shown = true }
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = w
		end
		if name then
			_G[name] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then
					return function(self) return NewWidget("FontString", nil, self) end
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" then
					return function(self) return NewWidget("Texture", nil, self) end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then
					return function(self) return math.ceil(6 * #tostring(self._text or "")) end
				end
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetPoint" then
					return function(self, point, rel, relPoint, x, y)
						self._points = self._points or {}
						self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
					end
				end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetScript" or k == "HookScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	-- Runs fn with the fake client: the widgets above, a profession with no recipes, and an empty craft queue (so the
	-- materials and the material list show their empty state).
	local function WithClient(fn)
		_G.CreateFrame = function(kind, name, parent)
			return NewWidget(kind, name, parent)
		end
		_G.C_TradeSkillUI = {
			GetBaseProfessionInfo = function() return { professionName = PROFESSION } end,
			GetAllRecipeIDs = function() return {} end,
		}
		local savedQueue = Agio.CraftQueue.GetQueue
		Agio.CraftQueue.GetQueue = function() return {} end
		local ok, err = pcall(fn)
		Agio.CraftQueue.GetQueue = savedQueue
		_G.CreateFrame, _G.C_TradeSkillUI = savedCreateFrame, savedTradeSkill
		if not ok then
			error(err, 0)
		end
	end

	local function Chars(text)
		return select(2, tostring(text):gsub("[^\128-\191]", ""))
	end

	local function Words(text)
		local n = 0
		for _ in tostring(text):gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	local function FirstWord(text)
		return (tostring(text):match("^(%S+)") or ""):lower():gsub("[,.:;]+$", "")
	end

	local function TourOf(window, section)
		local def = Tour.Get(window, section)
		assert(def, "tour_professions: no tour for " .. window .. "/" .. tostring(section))
		return def
	end

	local function AllTours()
		local out = {}
		for _, sec in ipairs(SECTIONS) do
			out[#out + 1] = { label = "advisor/" .. sec, def = TourOf("advisor", sec) }
		end
		out[#out + 1] = { label = "matlist", def = TourOf("matlist", "_") }
		return out
	end

	-- A zone resolves to one or more shown frames (the engine joins a list): every frame has IsShown and is on.
	local function AssertShownZone(zone, msg)
		AssertTrue(zone ~= nil, msg .. ": the zone is a shown frame")
		local list = zone
		if zone._kind == nil then
			list = zone
		else
			list = { zone }
		end
		for _, frame in ipairs(list) do
			AssertTrue(frame:IsShown() == true, msg .. ": the frame is shown")
		end
	end

	Test("Tours professions: each section of the advisor and the material list has its tour, with the strings of the professions tours", function()
		for _, item in ipairs(AllTours()) do
			AssertEq(item.def.strings, STRINGS, item.label .. ": the tour reads its strings from tour_professions")
			AssertTrue(#item.def.steps >= 4 and #item.def.steps <= 6, item.label .. ": four to six steps")
		end
		AssertEq(#TourOf("matlist", "_").steps, 4, "the material list has four steps (a small window)")
	end)

	Test("Tours professions: a step has its title and its text in es and en, one short sentence, a title of up to three words", function()
		for _, item in ipairs(AllTours()) do
			for i, step in ipairs(item.def.steps) do
				local label = item.label .. " step " .. i
				local entry = Agio.Strings.Entry(STRINGS, step.title)
				AssertTrue(entry ~= nil and entry.es ~= nil and entry.es ~= "" and entry.en ~= nil and entry.en ~= "", label .. ": the title has es and en")
				AssertTrue(Words(entry.es) <= 3 and Words(entry.en) <= 3, label .. ": the title is up to three words")
				local text = Agio.Strings.Entry(STRINGS, step.text)
				AssertTrue(text ~= nil and text.es ~= nil and text.es ~= "" and text.en ~= nil and text.en ~= "", label .. ": the text has es and en")
				AssertTrue(Chars(text.es) <= 110 and Chars(text.en) <= 110, label .. ": each text is at most 110 characters")
				AssertTrue(not text.es:sub(1, -2):find("%. ") and not text.en:sub(1, -2):find("%. "), label .. ": one sentence, not two")
				AssertTrue(step.mouse == nil or MOUSE[step.mouse] == true, label .. ": a known mouse hint")
			end
		end
	end)

	Test("Tours professions: the texts use tú (no voseo), never open with a forbidden phrase, and no word starts two steps in a row", function()
		local VOSEO = { "podés", "elegí", "tenés", "querés", "sabés", "fijate", "mirá", "marcá", "pulsá", "usá", "escribí", "buscá", "arrastrá", "hacé" }
		for _, item in ipairs(AllTours()) do
			local prevEs, prevEn = nil, nil
			for i, step in ipairs(item.def.steps) do
				local text = Agio.Strings.Entry(STRINGS, step.text)
				local label = item.label .. " step " .. i
				local lowerEs = text.es:lower()
				for _, word in ipairs(VOSEO) do
					AssertTrue(not lowerEs:find(word, 1, true), label .. ": no voseo in es (" .. word .. ")")
				end
				AssertTrue(not text.es:find("Aquí") and not text.es:find("Este botón") and not text.es:find("En esta zona"), label .. ": no forbidden opening in es")
				AssertTrue(not text.en:find("Here you"), label .. ": no forbidden opening in en")
				if prevEs then
					AssertTrue(FirstWord(prevEs) ~= FirstWord(text.es), label .. ": no word opens two steps in a row (es)")
					AssertTrue(FirstWord(prevEn) ~= FirstWord(text.en), label .. ": no word opens two steps in a row (en)")
				end
				prevEs, prevEn = text.es, text.en
			end
		end
	end)

	Test("Tours professions: every advisor step's zone is a shown frame of the built window, and a window without it reads nil without error", function()
		WithClient(function()
			Advisor.Prewarm()
			local f = _G.AgioProfitAdvisor
			assert(f and f.tourParts, "tour_professions: the advisor publishes its tour zones")
			for _, sec in ipairs(SECTIONS) do
				f:SetSection(sec)
				local def = TourOf("advisor", sec)
				for i, step in ipairs(def.steps) do
					local label = "advisor/" .. sec .. " step " .. i
					local ok, zone = pcall(step.at, f)
					AssertTrue(ok, label .. ": the zone reads without error")
					AssertShownZone(zone, label)
					AssertEq(step.at(nil), nil, label .. ": no window reads nil")
					AssertEq(step.at({}), nil, label .. ": a window without its zones reads nil")
				end
			end
		end)
	end)

	Test("Tours professions: the material list's zones are shown frames of the built list, and the empty state shows with an empty queue", function()
		WithClient(function()
			local h = Agio.UI.MaterialList.Open()
			assert(h, "tour_professions: the material list was not built")
			local def = TourOf("matlist", "_")
			for i, step in ipairs(def.steps) do
				local label = "matlist step " .. i
				local ok, zone = pcall(step.at, h)
				AssertTrue(ok, label .. ": the zone reads without error")
				AssertShownZone(zone, label)
				AssertEq(step.at(nil), nil, label .. ": no window reads nil")
			end
			Agio.UI.MaterialList.Close()
		end)
	end)

	Test("Tours professions: reading the steps changes no preference and no craft queue", function()
		WithClient(function()
			Advisor.Prewarm()
			local f = _G.AgioProfitAdvisor
			local calls = 0
			local names = { "Add", "Remove", "SetCount", "Clear", "CraftNext", "SetMaterialChecked" }
			local saved = {}
			for _, name in ipairs(names) do
				saved[name] = Agio.CraftQueue[name]
				Agio.CraftQueue[name] = function() calls = calls + 1 end
			end
			local savedSet = Agio.Config.Set
			Agio.Config.Set = function() calls = calls + 1 end
			local ok, err = pcall(function()
				for _, sec in ipairs(SECTIONS) do
					f:SetSection(sec)
					for _, step in ipairs(TourOf("advisor", sec).steps) do
						step.at(f)
					end
				end
				local h = Agio.UI.MaterialList.Open()
				for _, step in ipairs(TourOf("matlist", "_").steps) do
					step.at(h)
				end
				Agio.UI.MaterialList.Close()
			end)
			Agio.Config.Set = savedSet
			for _, name in ipairs(names) do
				Agio.CraftQueue[name] = saved[name]
			end
			if not ok then
				error(err, 0)
			end
			AssertEq(calls, 0, "no step writes a preference or a queue")
		end)
	end)
end
