-- Offline tests of the item finder's guided tour (Agio/UI/Tours/Finder.lua): the registration (one tour, four steps, no key),
-- the texts (one sentence of at most 110 characters, a title of 1 to 3 words, tú and not voseo, the empty state quoted as the
-- window writes it, no key written in a text), and every zone resolving to a shown frame of the window the harness builds (the
-- owned items are stubbed through the inventory and catalog contracts). Nothing is clicked or written while the steps resolve.
-- Loaded by tests/run.lua after the item finder and the tour engine are loaded:
--   assert(loadfile("../tests/tour_finder.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(Agio.Tour and Agio.Tour.Get and Agio.UI and Agio.UI.ItemFinder, "tour_finder: the tour engine and the item finder must be loaded first")
	local Finder = Agio.UI.ItemFinder
	local WINDOW_KEY = "finder"
	local STRINGS = "tour_finder"
	local ITEM_A, ITEM_B = 1001, 1002
	local ME, ALT = "Tito-Forever", "Alt-Forever"

	local savedCreateFrame = _G.CreateFrame
	local savedUIParent = _G.UIParent

	local function Words(text)
		local n = 0
		for _ in text:gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	-- Characters, not bytes: an accented letter is one character (its UTF-8 bytes are continuation bytes).
	local function Chars(text)
		local _, n = text:gsub("[^\128-\191]", "")
		return n
	end

	local function Sentences(text)
		local _, n = text:gsub("[%.!?]", "")
		return n
	end

	local function TextOf(key, lang)
		local entry = Agio.Strings.Entry(STRINGS, key)
		return entry and entry[lang] or ""
	end

	local function LabelOf(key, lang)
		local entry = Agio.Strings.Entry("finder", key)
		return entry and entry[lang] or ""
	end

	-- A zone is one frame, or a list of frames (the joined box of the list step): true when every frame of it is shown.
	local function ZoneShown(zone)
		if zone[1] ~= nil then
			for _, frame in ipairs(zone) do
				if not frame:IsShown() then
					return false
				end
			end
			return #zone > 0
		end
		return zone:IsShown() == true
	end

	-- A stand-in frame of the offline harness: methods that read or set state, every other method does nothing.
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
				if k == "GetWidth" then return function(self) return self._w or 640 end end
				if k == "GetHeight" then return function(self) return self._h or 520 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then
					return function(self)
						local was = self._shown
						self._shown = true
						if not was and self._scripts.OnShow then
							self._scripts.OnShow(self)
						end
					end
				end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				-- A hook runs after the handler it follows, as the client does: it does not replace it.
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	-- The number of frames below `root`, depth first.
	local function CountBelow(root)
		local n = 0
		local function Visit(w)
			for _, child in ipairs(w._children or {}) do
				n = n + 1
				Visit(child)
			end
		end
		Visit(root)
		return n
	end

	-- The owned items of the test: two items on two characters, every source, one stale source (a note under the open row).
	local function OwnedRows()
		return {
			[ITEM_A] = {
				{ charKey = ME, source = "bags", count = 12, enabled = true, ts = 1 },
				{ charKey = ME, source = "bank", count = 30, enabled = true, ts = 1 },
				{ charKey = ALT, source = "mail", count = 3, enabled = true, ts = 1 },
				{ charKey = ALT, source = "auction", count = 5, enabled = true, ts = 1 },
				{ charKey = ALT, source = "bags", count = 2, enabled = true, ts = 1, stale = true, ageSec = 3 * 86400, complete = true },
			},
			[ITEM_B] = {
				{ charKey = ME, source = "bags", count = 7, enabled = true, ts = 1 },
			},
		}
	end

	local NAMES = { [ITEM_A] = "Lingote de torio", [ITEM_B] = "Mineral de torio" }

	-- Runs `fn` with the owned items of `rows` (item id -> breakdown rows) and the client stand-ins, then puts the real ones back.
	local function WithOwned(rows, fn)
		local inv, catalog = Agio.Inventory, Agio.ItemCatalog
		local saved = {
			GetTotals = inv.GetTotals, GetBreakdown = inv.GetBreakdown, GetCharacters = inv.GetCharacters,
			IsStored = catalog.IsStored, Get = catalog.Get, Prioritize = catalog.Prioritize,
		}
		inv.GetTotals = function()
			local totals = {}
			for id, list in pairs(rows) do
				local units = 0
				for _, r in ipairs(list) do
					units = units + r.count
				end
				totals["i:" .. id] = units
			end
			return totals
		end
		inv.GetBreakdown = function(itemKey)
			local id = tonumber(string.match(itemKey, "(%d+)$"))
			local out = {}
			for _, r in ipairs(rows[id] or {}) do
				out[#out + 1] = r
			end
			return out
		end
		inv.GetCharacters = function()
			return { { charKey = ME, name = "Tito" }, { charKey = ALT, name = "Alt" } }
		end
		catalog.IsStored = function(id) return NAMES[tonumber(id)] ~= nil end
		catalog.Get = function(id)
			local name = NAMES[tonumber(id)]
			return name and { name = name } or nil
		end
		catalog.Prioritize = function() end
		local ok, err = pcall(fn)
		inv.GetTotals, inv.GetBreakdown, inv.GetCharacters = saved.GetTotals, saved.GetBreakdown, saved.GetCharacters
		catalog.IsStored, catalog.Get, catalog.Prioritize = saved.IsStored, saved.Get, saved.Prioritize
		if not ok then
			error(err, 0)
		end
	end

	-- Builds the finder with the harness's frames, shows it and runs its OnShow (reads the owned items and lays out the list).
	local function OpenFinder()
		_G.CreateFrame = function(kind, name, parent)
			return NewWidget(kind, name, parent)
		end
		if not _G.UIParent then
			_G.UIParent = NewWidget("Frame", "UIParent", nil)
		end
		Finder.Show()
		local window = _G.AgioItemFinderFrame
		assert(window, "tour_finder: the finder window was not built")
		-- The harness keeps a window shown once it has been (its close is a fade), so the open is run here as the client runs OnShow.
		window._scripts.OnShow(window)
		return window
	end

	local function Steps()
		return Agio.Tour.Get(WINDOW_KEY, "_").steps
	end

	Test("tour finder: one tour for the finder window (one section), four steps, no quick version, every key in the tour's strings", function()
		local def = Agio.Tour.Get(WINDOW_KEY, "_")
		AssertTrue(def ~= nil, "the finder registers its tour under its window key")
		AssertEq(Agio.Tour.Get(WINDOW_KEY, nil), def, "a window without sections uses the section _")
		AssertEq(def.strings, STRINGS, "the strings of the tour are tour_finder")
		AssertEq(#def.steps, 4, "four steps: the window, the search, the list and where the units are")
		for i, step in ipairs(def.steps) do
			AssertTrue(type(step.at) == "function", "step " .. i .. " has an at function")
			AssertEq(step.key, nil, "step " .. i .. " has no key: there is one tour")
			for _, key in ipairs({ step.title, step.text }) do
				local entry = Agio.Strings.Entry(STRINGS, key)
				AssertTrue(entry ~= nil, "step " .. i .. " key " .. tostring(key) .. " is registered")
				AssertTrue(entry.es ~= nil and entry.es ~= "", "step " .. i .. " key " .. tostring(key) .. " has Spanish")
				AssertTrue(entry.en ~= nil and entry.en ~= "", "step " .. i .. " key " .. tostring(key) .. " has English")
			end
		end
	end)

	Test("tour finder: only the list step carries a mouse hint, the left button of its click", function()
		local steps = Steps()
		for i, step in ipairs(steps) do
			if i == 3 then
				AssertEq(step.mouse, "left", "the list step shows the left click on a row")
			else
				AssertEq(step.mouse, nil, "step " .. i .. " has no mouse hint")
			end
		end
	end)

	Test("tour finder: titles are 1 to 3 words, each text is one sentence under 110 characters, in es and en", function()
		for i, step in ipairs(Steps()) do
			for _, lang in ipairs({ "es", "en" }) do
				local title, text = TextOf(step.title, lang), TextOf(step.text, lang)
				local words = Words(title)
				AssertTrue(words >= 1 and words <= 3, "step " .. i .. " title has 1 to 3 words (" .. lang .. "): " .. title)
				AssertTrue(Chars(text) <= 110, "step " .. i .. " text is at most 110 characters (" .. lang .. "): " .. text)
				AssertTrue(Sentences(text) == 1, "step " .. i .. " text is one sentence (" .. lang .. "): " .. text)
				AssertTrue(string.find(text, "!", 1, true) == nil, "step " .. i .. " text has no exclamation mark (" .. lang .. ")")
			end
		end
	end)

	Test("tour finder: each text opens with its gain, and no two steps in a row open with the same word", function()
		local openers = { "Aquí", "Este", "Esta", "En esta", "Here", "This", "In this" }
		local previous = nil
		for i, step in ipairs(Steps()) do
			local es = TextOf(step.text, "es")
			local en = TextOf(step.text, "en")
			for _, opener in ipairs(openers) do
				AssertTrue(string.sub(es, 1, #opener) ~= opener, "step " .. i .. " does not open with «" .. opener .. "»: " .. es)
				AssertTrue(string.sub(en, 1, #opener) ~= opener, "step " .. i .. " does not open with «" .. opener .. "»: " .. en)
			end
			local first = string.match(es, "^(%S+)")
			AssertTrue(first ~= previous, "step " .. i .. " does not open with the word the step before opens with: " .. es)
			previous = first
		end
	end)

	Test("tour finder: the Spanish texts use tú, never voseo", function()
		local forbidden = { "podés", "tenés", "querés", "elegí", "escribí", "mirá", "hacé", "separá", "vení", "fijate", "tocá", "sabés", "abrí", "cerrá" }
		for i, step in ipairs(Steps()) do
			for _, key in ipairs({ step.title, step.text }) do
				local es = TextOf(key, "es")
				for _, word in ipairs(forbidden) do
					AssertTrue(string.find(es, word, 1, true) == nil, "step " .. i .. " has the voseo «" .. word .. "»: " .. es)
				end
			end
		end
	end)

	Test("tour finder: the list text quotes the empty state as the window writes it, and no key is written in a text", function()
		AssertTrue(string.find(TextOf("list_text", "es"), LabelOf("no_results", "es"), 1, true) ~= nil, "the empty state is quoted (es)")
		AssertTrue(string.find(TextOf("list_text", "en"), LabelOf("no_results", "en"), 1, true) ~= nil, "the empty state is quoted (en)")
		for _, step in ipairs(Steps()) do
			for _, lang in ipairs({ "es", "en" }) do
				local text = TextOf(step.text, lang):upper()
				AssertTrue(string.find(text, "CTRL", 1, true) == nil and string.find(text, "ALT", 1, true) == nil
					and string.find(text, "SHIFT", 1, true) == nil, "no key combination is written in a text: " .. text)
			end
		end
	end)

	Test("tour finder: the zones resolve to shown frames of the built window, and the where step lights the row until a row opens", function()
		WithOwned(OwnedRows(), function()
			local window = OpenFinder()
			local steps = Steps()
			AssertTrue(ZoneShown(steps[1].at(window)), "the window step resolves to the title bar")
			AssertEq(steps[1].at(window), window.titleBar, "the window step lights the title bar")
			local parts = Finder.TourParts()
			AssertEq(steps[2].at(window), parts.search, "the search step lights the search box")
			local list = steps[3].at(window)
			AssertTrue(list ~= nil and list[1] == parts.header and list[2] == parts.row, "the list step joins the header and the first row")
			AssertTrue(ZoneShown(list), "the list step resolves to shown frames")
			AssertEq(steps[4].at(window), parts.row, "with no open row, the where step lights the row")

			-- Opened, the where step lights the first line of the open row.
			Finder.ToggleExpanded(ITEM_A, 1)
			local opened = Finder.TourParts()
			AssertTrue(opened.line ~= nil and opened.line:IsShown(), "an open row shows its character lines")
			AssertEq(steps[4].at(window), opened.line, "with a row open, the where step lights its first line")

			-- Every reveal scrolls without error.
			for i = 1, 4 do
				if steps[i].reveal then
					steps[i].reveal(window)
				end
			end
			Finder.ToggleExpanded(ITEM_A, 1)
		end)
	end)

	Test("tour finder: with nothing owned, the list step lights the header alone and the where step is skipped", function()
		WithOwned({}, function()
			local window = OpenFinder()
			local steps = Steps()
			local list = steps[3].at(window)
			AssertTrue(list ~= nil and #list == 1, "no row: the list step lights the header alone")
			AssertTrue(list[1]:IsShown(), "the header is shown with no owned item")
			AssertEq(list[1]:GetText(), Agio.Strings.T("finder", "owned_header", 0), "the header counts zero items")
			AssertEq(steps[4].at(window), nil, "no row: the where step is skipped")
			AssertTrue(steps[2].at(window) ~= nil, "the search box is still there")
		end)
	end)

	Test("tour finder: a step with no window, or a window without a title bar, returns nil without error", function()
		for i, step in ipairs(Steps()) do
			local ok, err = pcall(step.at, nil)
			AssertTrue(ok, "step " .. i .. " with no window does not error: " .. tostring(err))
		end
		AssertEq(Steps()[1].at(nil), nil, "the window step returns nil with no window")
		AssertEq(Steps()[1].at({}), nil, "the window step returns nil when the window has no title bar")
	end)

	Test("tour finder: resolving the steps clicks nothing, writes no preference and creates no frame", function()
		WithOwned(OwnedRows(), function()
			local window = OpenFinder()
			local steps = Steps()
			local parts = Finder.TourParts()
			local clicked = false
			local click = parts.row._scripts.OnClick
			parts.row._scripts.OnClick = function(...)
				clicked = true
				return click(...)
			end
			local savedSet = Agio.Config.Set
			local writes = 0
			Agio.Config.Set = function(...)
				writes = writes + 1
				return savedSet(...)
			end
			local before = CountBelow(window)
			local ok, err = pcall(function()
				for i = 1, 4 do
					steps[i].at(window)
					if steps[i].reveal then
						steps[i].reveal(window)
					end
				end
			end)
			Agio.Config.Set = savedSet
			parts.row._scripts.OnClick = click
			AssertTrue(ok, "resolving every step does not error: " .. tostring(err))
			AssertEq(clicked, false, "no row was clicked")
			AssertEq(writes, 0, "no preference was written")
			AssertEq(CountBelow(window), before, "no frame was created while the steps resolved")
			AssertEq(Finder.TourParts().line, nil, "no row was opened")
		end)
	end)

	_G.CreateFrame, _G.UIParent = savedCreateFrame, savedUIParent
end
