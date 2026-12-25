-- Offline tests of the My Auctions guided tour (Agio_AH/UI/Tours/Auctions.lua): the tour is registered for the Auction House
-- window and its section, its texts are short and in es and en (no voseo), every zone resolves to a shown frame of a
-- built view, a zone that is missing returns nil without error, and no step clicks or writes anything. Loaded by
-- tests/run.lua, which loads the tour core (Agio/UI/Tour.lua) and this tour's file (Agio_AH/UI/Tours/Auctions.lua) before
-- the tests, as the TOCs do in the game:
--   assert(loadfile("../tests/tour_auctions.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local VOSEO = { "podés", "tenés", "querés", "sabés", "elegí", "hacé", "poné", "mirá", "ingresá", "seleccioná", "vos " }

	-- A fake frame of the client: shown state and scripts only, the calls the view makes.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				-- A width is what the test sets with SetWidth (0 otherwise): the view then keeps every line it draws.
				if k == "SetWidth" then return function(s, v) s._w = v end end
				if k == "GetWidth" then return function(s) return s._w or 0 end end
				if k == "GetHeight" then return function() return 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(s) return s._shown end end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then return function(s) s._shown = false end end
				if k == "SetShown" then return function(s, v) s._shown = (v and true) or false end end
				if k == "SetText" then return function(s, v) s._text = tostring(v or "") end end
				if k == "GetText" then return function(s) return s._text end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "SetScript" then return function(s, ev, fn) s._scripts[ev] = fn end end
				if k == "GetScript" then return function(s, ev) return s._scripts[ev] end end
				if k == "HookScript" then return function() end end
				return function() end
			end,
		})
	end

	-- The view is built with the owned rows given (the query and the events are stubbed for the build only).
	local function BuildView(rows)
		local prevCreate = _G.CreateFrame
		local prevOwned = Agio.AH.Query.GetOwnedList
		local prevRegister = Agio.Events.RegisterWoWEvent
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Agio.AH.Query.GetOwnedList = function() return rows end
		Agio.Events.RegisterWoWEvent = function() end
		local ok, err = pcall(function()
			local view = Agio.UI.AuctionsView.Create(NewWidget("Frame"))
			view:Show()
			view:Refresh() -- the rows are drawn by the refresh
		end)
		_G.CreateFrame = prevCreate
		Agio.Events.RegisterWoWEvent = prevRegister
		Agio.AH.Query.GetOwnedList = prevOwned
		if not ok then error(err, 0) end
		return Agio.UI.AuctionsView.GetTourParts()
	end

	local function Def()
		return Agio.Tour.Get("ah", "auctions")
	end

	-- The position of the step with the given title key, or nil.
	local function StepOf(def, titleKey)
		for i = 1, #def.steps do
			if def.steps[i].title == titleKey then return i end
		end
		return nil
	end

	local function Words(text)
		local n = 0
		for _ in tostring(text):gmatch("%S+") do
			n = n + 1
		end
		return n
	end

	local function Characters(text)
		-- UTF-8 characters: every byte that does not continue a character.
		local _, continuation = tostring(text):gsub("[\128-\191]", "")
		return #tostring(text) - continuation
	end

	local function Sentences(text)
		local _, ends = tostring(text):gsub("[%.!%?]", "")
		return ends
	end

	-- Calls every step's `at` with the window the engine passes, and returns the results in step order.
	local function ResolveAll()
		local out = {}
		local steps = Def().steps
		for i = 1, #steps do
			out[i] = steps[i].at({})
		end
		return out
	end

	-- A list result is the joined box of its frames: at least one shown frame, and every frame shown.
	local function IsShownZone(zone)
		if zone == nil then return false end
		if type(zone) == "table" and zone.IsShown == nil and zone[1] ~= nil then
			for i = 1, #zone do
				if not zone[i]:IsShown() then return false end
			end
			return #zone > 0
		end
		return zone:IsShown() == true
	end

	Test("Auctions tour: registered for the Auction House window, section auctions, 4 to 6 steps", function()
		local def = Def()
		AssertTrue(def ~= nil, "the tour of ah / auctions is registered")
		AssertEq(def.window, "ah", "window key")
		AssertEq(def.section, "auctions", "section id")
		AssertEq(def.strings, "tour_auctions", "strings namespace")
		AssertTrue(#def.steps >= 4 and #def.steps <= 6, "4 to 6 steps, got " .. #def.steps)
		for i = 1, #def.steps do
			AssertTrue(type(def.steps[i].at) == "function", "step " .. i .. " has an at function")
		end
	end)

	Test("Auctions tour: one tour, no quick version: no step is a key step", function()
		local def = Def()
		for i = 1, #def.steps do
			AssertEq(def.steps[i].key, nil, "step " .. i .. " has no key")
		end
	end)

	Test("Auctions tour: every title and text is registered in es and en, short, and has no voseo", function()
		local def = Def()
		for i = 1, #def.steps do
			local step = def.steps[i]
			for _, field in ipairs({ "title", "text" }) do
				local key = step[field]
				AssertTrue(type(key) == "string", "step " .. i .. " has a " .. field .. " key")
				local entry = Agio.Strings.Entry(def.strings, key)
				AssertTrue(entry ~= nil, key .. " is registered")
				AssertTrue(type(entry.es) == "string" and entry.es ~= "", key .. " has es")
				AssertTrue(type(entry.en) == "string" and entry.en ~= "", key .. " has en")
				for _, lang in ipairs({ "es", "en" }) do
					local text = entry[lang]
					if field == "title" then
						AssertTrue(Words(text) >= 1 and Words(text) <= 3, key .. "/" .. lang .. " is 1 to 3 words: " .. text)
					else
						AssertTrue(Characters(text) <= 110, key .. "/" .. lang .. " is at most 110 characters: " .. text)
						AssertTrue(Sentences(text) == 1, key .. "/" .. lang .. " is one sentence: " .. text)
						AssertTrue(text:find("!", 1, true) == nil, key .. "/" .. lang .. " has no exclamation mark")
					end
				end
				for _, word in ipairs(VOSEO) do
					AssertTrue(entry.es:find(word, 1, true) == nil, key .. " has no voseo (" .. word .. ")")
				end
			end
		end
	end)

	Test("Auctions tour: no step repeats the first word of the one before, in es and en", function()
		local def = Def()
		local function FirstWord(text)
			return (tostring(text):match("^(%S+)") or ""):lower()
		end
		for _, lang in ipairs({ "es", "en" }) do
			for i = 2, #def.steps do
				local prev = Agio.Strings.Entry(def.strings, def.steps[i - 1].text)[lang]
				local cur = Agio.Strings.Entry(def.strings, def.steps[i].text)[lang]
				AssertTrue(FirstWord(prev) ~= FirstWord(cur), lang .. ": steps " .. (i - 1) .. " and " .. i .. " start alike")
			end
		end
	end)

	Test("Auctions tour: a mouse hint is only on a step whose zone is a click", function()
		local def = Def()
		local allowed = { left = true, middle = true, right = true, drag = true }
		for i = 1, #def.steps do
			local m = def.steps[i].mouse
			if m ~= nil then
				AssertTrue(allowed[m] == true, "step " .. i .. " has a known mouse button: " .. tostring(m))
			end
		end
		AssertEq(def.steps[StepOf(def, "totals_title")].mouse, nil, "the totals have no click")
		AssertEq(def.steps[StepOf(def, "bar_title")].mouse, "left", "the filters and Undercuts are clicks")
		AssertEq(def.steps[StepOf(def, "list_title")].mouse, nil, "the list has no click")
		AssertEq(def.steps[StepOf(def, "cancel_title")].mouse, "left", "Cancel is a click")
	end)

	Test("Auctions tour: the zones resolve in a built view, and nothing is clicked or cancelled", function()
		local rows = {
			{ id = 1, name = "Hierba", itemId = 2453, qty = 5, unitPrice = 1200, quality = 1, timeLeft = "8h", saleStatus = 0 },
			{ id = 2, name = "Mena", itemId = 2770, qty = 1, unitPrice = 9000, quality = 1, timeLeft = "2h", saleStatus = 1 },
		}
		local cancelled = 0
		local prevCancel = Agio.AH.Post.Cancel
		Agio.AH.Post.Cancel = function() cancelled = cancelled + 1 end
		local ok, err = pcall(function()
			BuildView(rows)
			local zones = ResolveAll()
			local def = Def()
			for i = 1, #def.steps do
				if def.steps[i].title == "empty_title" then
					-- The empty state is not on screen while rows are listed: its step is skipped.
					AssertEq(zones[i], nil, "the empty state is skipped while rows are listed")
				else
					AssertTrue(IsShownZone(zones[i]), "step " .. i .. " (" .. def.steps[i].title .. ") resolves to a shown zone")
				end
			end
		end)
		Agio.AH.Post.Cancel = prevCancel
		if not ok then error(err, 0) end
		AssertEq(cancelled, 0, "no step cancels an auction")
	end)

	Test("Auctions tour: the Cancel zone is the active row only, never a sold one", function()
		BuildView({
			{ id = 2, name = "Mena", itemId = 2770, qty = 1, unitPrice = 9000, quality = 1, timeLeft = "2h", saleStatus = 1 },
		})
		local def = Def()
		local zones = ResolveAll()
		AssertEq(zones[StepOf(def, "cancel_title")], nil, "no Cancel zone when every row is sold")
		AssertTrue(IsShownZone(zones[StepOf(def, "list_title")]), "the list still resolves with sold rows only")
	end)

	Test("Auctions tour: with no auctions the empty zone shows and the Cancel zone is skipped", function()
		BuildView({})
		local def = Def()
		local zones = ResolveAll()
		AssertEq(zones[StepOf(def, "cancel_title")], nil, "no Cancel zone without rows")
		AssertTrue(IsShownZone(zones[StepOf(def, "empty_title")]), "the empty state resolves when there are no auctions")
		AssertTrue(IsShownZone(zones[StepOf(def, "list_title")]), "the list still resolves when empty")
		AssertTrue(IsShownZone(zones[StepOf(def, "totals_title")]), "the totals still resolve when empty")
		AssertTrue(IsShownZone(zones[StepOf(def, "bar_title")]), "the filters and Undercuts still resolve when empty")
	end)

	Test("Auctions tour: a view that is not built resolves to nil in every step, without error", function()
		local prevParts = Agio.UI.AuctionsView.GetTourParts
		Agio.UI.AuctionsView.GetTourParts = function() return nil end
		local ok, err = pcall(function()
			local zones = ResolveAll()
			for i = 1, #zones do
				AssertEq(zones[i], nil, "step " .. i .. " is skipped when the view is missing")
			end
		end)
		Agio.UI.AuctionsView.GetTourParts = prevParts
		if not ok then error(err, 0) end
	end)
end
