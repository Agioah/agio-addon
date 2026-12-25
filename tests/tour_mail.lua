-- Offline tests for the guided tour of the mailbox window (addons/Agio_Mail/UI/Tours/Mail.lua): one tour per section
-- (open, send, alts) of 4 to 6 steps, every text in es and en within the limits (one sentence up to 110 characters in
-- Buzón and Envío; up to two sentences and 150 characters in Alts), titles of 1 to 3 words, no voseo, no filler opening and
-- no repeated opening word in a row, every step's `at` resolving to frames on screen in the built window and returning nil
-- without error when the zone is missing, and reading the tour changing nothing.
-- Loaded by tests/run.lua after the mail window (tests/mail_panel.lua), which passes its helpers in:
--   assert(loadfile("../tests/tour_mail.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Tour = Agio.Tour
	local MailPanel = Agio.UI.MailPanel
	assert(Tour and Tour.Get and MailPanel and Agio.Strings and Agio.MODULES.MailFSM, "tour_mail: the tour engine, MailPanel and Agio.Strings must be loaded first")

	local NS = "tour_mail"
	local SECTIONS = { "open", "send", "alts" }
	local STEP_COUNT = { open = 4, send = 4, alts = 5 }
	local MOUSE = { left = true, middle = true, right = true, drag = true }
	-- Words a text must not open with (the owner's list), in both languages.
	local FILLER_START = { aqui = true, este = true, esta = true, here = true }
	local VOSEO = { "vos", "podés", "querés", "tenés", "elegí", "sabés", "hacés", "pulsá", "mirá", "ponés", "tomá", "decí" }

	local savedCreateFrame = _G.CreateFrame

	-- True when the frame and every frame above it is on screen (the fake frame tree keeps _shown per frame).
	local function Rendered(frame)
		local node = frame
		while node do
			if node._shown ~= true then
				return false
			end
			node = node._parent
		end
		return true
	end

	-- A fake widget (the same shape the mail window tests use): WoW methods are capitalised and return no-ops, the shown
	-- state is kept in _shown, and a frame made with a parent keeps it in _parent. As in the game, IsVisible is true only
	-- when the frame and every frame above it are shown.
	local function NewWidget(kind, parent)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {}, _parent = parent }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetStringWidth" then return function() return 40 end end
				if k == "GetStringHeight" then return function() return 14 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" then return function(self) return self._shown end end
				if k == "IsVisible" then return function(self) return Rendered(self) end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "IsEnabled" then return function(self) return self._enabled ~= false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "HookScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	-- The fake frame tree is installed only while the window is built (its frames keep their methods afterwards).
	local function WithFakeFrames(fn)
		_G.CreateFrame = function(kind, _, parent)
			return NewWidget(kind, type(parent) == "table" and parent or nil)
		end
		local ok, err = pcall(fn)
		_G.CreateFrame = savedCreateFrame
		if not ok then
			error(err, 0)
		end
	end

	-- The mail window, built on first use, reset to its default state. Returns its controller.
	local function Window()
		if not MailPanel.Controller then
			WithFakeFrames(function()
				Agio.UI.ToggleMail()
			end)
		end
		local ctl = MailPanel.Controller
		AssertTrue(ctl ~= nil, "the mail window is built")
		Agio.MODULES.MailFSM.StopByUser()
		ctl.CloseReader("test")
		ctl.SetBoxView("in")
		ctl.SetSendChoice("sel")
		ctl.ClearSelection()
		ctl.Frame():Show()
		return ctl
	end

	local function Steps(id)
		return Tour.Get("mail", id).steps
	end

	-- Characters of a string (UTF-8 continuation bytes do not count).
	local function CharCount(text)
		local continuation = select(2, text:gsub("[\128-\191]", ""))
		return #text - continuation
	end

	local function WordCount(text)
		return select(2, text:gsub("%S+", ""))
	end

	-- The first word of a text, lower case, without punctuation (for the opening-word checks).
	local function FirstWord(text)
		local word = text:match("^(%S+)") or ""
		return (word:lower():gsub("[,;:.!?¡¿]", ""))
	end

	Test("Mail tour: the three sections are registered on the mail window with the tour strings", function()
		for _, id in ipairs(SECTIONS) do
			local def = Tour.Get("mail", id)
			AssertTrue(def ~= nil, "a tour is registered for section " .. id)
			AssertEq(def.window, "mail", "the tour belongs to the mail window (" .. id .. ")")
			AssertEq(def.strings, NS, "the tour reads its texts from " .. NS .. " (" .. id .. ")")
		end
	end)

	Test("Mail tour: each section walks its zones in four to six steps, with no quick-step key", function()
		for _, id in ipairs(SECTIONS) do
			local steps = Steps(id)
			AssertTrue(#steps >= 4 and #steps <= 6, "4 to 6 steps in " .. id .. " (got " .. #steps .. ")")
			AssertEq(#steps, STEP_COUNT[id], "the steps of " .. id .. " are the ones this tour lists")
			for _, step in ipairs(steps) do
				AssertEq(step.key, nil, "a step has no key (" .. step.title .. ")")
			end
		end
	end)

	Test("Mail tour: every mouse hint is a button", function()
		for _, id in ipairs(SECTIONS) do
			for _, step in ipairs(Steps(id)) do
				if step.mouse ~= nil then
					AssertTrue(MOUSE[step.mouse] == true, "mouse hint " .. tostring(step.mouse) .. " of " .. step.title .. " is a button")
				end
			end
		end
	end)

	Test("Mail tour: every step has its title and text in es and en, within the limits", function()
		for _, id in ipairs(SECTIONS) do
			local maxChars = id == "alts" and 150 or 110
			local maxStops = id == "alts" and 2 or 1
			for i, step in ipairs(Steps(id)) do
				AssertTrue(type(step.at) == "function", "step " .. i .. " of " .. id .. " has an at")
				local entryTitle = Agio.Strings.Entry(NS, step.title)
				local entryText = Agio.Strings.Entry(NS, step.text)
				AssertTrue(entryTitle ~= nil and entryText ~= nil, "step " .. i .. " of " .. id .. " has its keys")
				for _, lang in ipairs({ "es", "en" }) do
					local title = entryTitle[lang] or ""
					local text = entryText[lang] or ""
					AssertTrue(title ~= "", step.title .. " has " .. lang)
					AssertTrue(text ~= "", step.text .. " has " .. lang)
					local words = WordCount(title)
					AssertTrue(words >= 1 and words <= 3, step.title .. " (" .. lang .. ") is 1 to 3 words (got " .. words .. ")")
					AssertTrue(CharCount(text) <= maxChars, step.text .. " (" .. lang .. ") is at most " .. maxChars .. " characters (got " .. CharCount(text) .. ")")
					local stops = select(2, text:gsub("%.", ""))
					AssertTrue(stops >= 1 and stops <= maxStops and text:sub(-1) == ".", step.text .. " (" .. lang .. ") is " .. maxStops .. " sentence(s) at most")
					AssertTrue(not text:find("!", 1, true) and not text:find("¡", 1, true), step.text .. " (" .. lang .. ") has no exclamation")
				end
			end
		end
	end)

	Test("Mail tour: no text opens with a filler word, repeats an opening word in a row, or uses voseo", function()
		for _, id in ipairs(SECTIONS) do
			local previous = nil
			for _, step in ipairs(Steps(id)) do
				local entry = Agio.Strings.Entry(NS, step.text)
				for _, lang in ipairs({ "es", "en" }) do
					local first = FirstWord(entry[lang] or "")
					AssertTrue(not FILLER_START[first], step.text .. " (" .. lang .. ") does not open with a filler word (" .. first .. ")")
				end
				local first = FirstWord(entry.es or "")
				if previous ~= nil then
					AssertTrue(first ~= previous, "consecutive steps of " .. id .. " do not open with the same word (" .. first .. ")")
				end
				previous = first
				for _, key in ipairs({ step.title, step.text }) do
					local e = Agio.Strings.Entry(NS, key)
					for _, lang in ipairs({ "es", "en" }) do
						local text = (e and e[lang] or ""):lower()
						for _, word in ipairs(VOSEO) do
							AssertTrue(not text:find(word, 1, true), key .. " (" .. lang .. ") has no voseo form " .. word)
						end
					end
				end
			end
		end
	end)

	Test("Mail tour: an at returns nil without error when the window or its zone is missing", function()
		for _, id in ipairs(SECTIONS) do
			for _, step in ipairs(Steps(id)) do
				AssertEq(step.at(nil), nil, "nil window gives no zone (" .. step.title .. ")")
				AssertEq(step.at({}), nil, "a window with no tourParts gives no zone (" .. step.title .. ")")
				AssertEq(step.at({ tourParts = {} }), nil, "an empty tourParts gives no zone (" .. step.title .. ")")
			end
		end
	end)

	Test("Mail tour: every zone is published on the window and every step lights a frame on screen by default", function()
		local ctl = Window()
		local f = ctl.Frame()
		AssertTrue(type(f.tourParts) == "table", "the window publishes tourParts")
		for zone, frames in pairs(f.tourParts) do
			AssertTrue(#frames > 0, "zone " .. zone .. " publishes frames")
			for i = 1, #frames do
				AssertTrue(frames[i] ~= nil, "zone " .. zone .. " has no missing frame at " .. i)
			end
		end
		for _, id in ipairs(SECTIONS) do
			f:SetSection(id)
			AssertEq(Rendered(f), true, "the window shows section " .. id)
			for _, step in ipairs(Steps(id)) do
				local frames = step.at(f)
				AssertTrue(frames ~= nil, "the default state of " .. id .. " lights " .. step.title)
				-- A zone may keep a frame that only shows when opened (a popover): the tour lights the frames on screen.
				local lit = 0
				for _, frame in ipairs(frames) do
					if Rendered(frame) then
						lit = lit + 1
					end
				end
				AssertTrue(lit > 0, "a lit frame is on screen (" .. step.title .. " in " .. id .. ")")
			end
		end
		f:SetSection("open")
	end)

	Test("Mail tour: the filters zone follows the Historial view, and the list zone falls back to the inbox", function()
		local ctl = Window()
		local f = ctl.Frame()
		f:SetSection("open")
		local filters = Steps("open")[2]
		local list = Steps("open")[3]

		ctl.SetBoxView("in")
		AssertEq(#filters.at(f), 3, "the filters zone is the two view buttons and the search box in Entrada")
		ctl.SetBoxView("hist")
		AssertEq(#filters.at(f), 4, "the filters zone adds the history table in Historial")
		ctl.SetBoxView("in")

		local lit = list.at(f)
		AssertEq(#lit, 1, "the list zone is the inbox while no mail is open")
		AssertEq(lit[1], f.tourParts.list[2], "with no mail open the inbox is lit")
	end)

	Test("Mail tour: reading the tour clicks nothing, selects nothing and sends nothing", function()
		local FSM = Agio.MODULES.MailFSM
		local ctl = Window()
		local f = ctl.Frame()
		local function Snapshot()
			return {
				state = FSM.GetState().state,
				to = ctl.Widgets.toInput:GetText(),
				search = ctl.Widgets.sendSearchBox:GetText(),
				reader = ctl.Reader() ~= nil,
				shown = f:IsShown(),
			}
		end
		local before = Snapshot()
		for _, id in ipairs(SECTIONS) do
			f:SetSection(id)
			for _, step in ipairs(Steps(id)) do
				step.at(f)
			end
		end
		local after = Snapshot()
		AssertEq(after.state, before.state, "the mail FSM does not change state")
		AssertEq(after.to, before.to, "the recipient is not written")
		AssertEq(after.search, before.search, "the search is not written")
		AssertEq(after.reader, before.reader, "no letter is opened")
		AssertEq(after.shown, before.shown, "the window keeps its shown state")
		f:SetSection("open")
	end)
end
