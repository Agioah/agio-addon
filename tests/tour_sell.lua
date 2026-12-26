-- Offline tests of the Sell section's guided tour (UI/Tours/Sell.lua): the texts of its six main steps in both languages
-- (the limits of a title and a text, neutral Spanish with no voseo), the zones each step resolves to in the Auction House
-- window built by the fake client (every one a visible frame of the Sell view), nil with no error while the Sell view is
-- not built, and that the steps change nothing: no search, no posting, no preference written. Loaded by tests/run.lua:
--   assert(loadfile("../tests/tour_sell.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	-- The engine (UI/Tour.lua) and the Sell steps (UI/Tours/Sell.lua) are loaded by tests/run.lua before its sandbox seal.
	local AHFrame = Agio.UI.AHFrame
	local Def = Agio.Tour and Agio.Tour.Get("ah", "sell")
	assert(Def and AHFrame, "tour sell: the tour engine, the Sell tour and the Auction House window must be loaded first")

	local LIMIT_TEXT = 110 -- characters (UTF-8 sequences count once); the buy step may use 150
	local LIMIT_TEXT_BUY = 150
	local LIMIT_TITLE_WORDS = 3
	local MOUSE_BUTTONS = { left = true, middle = true, right = true, drag = true }
	-- Openings a step must not use: they say where the player is, not what they get.
	local FORBIDDEN_OPENINGS = { "aquí", "aqui", "este", "esta", "en esta", "here", "this" }

	local function CharCount(text)
		local _, bytesNotContinuation = text:gsub("[^\128-\191]", "")
		return bytesNotContinuation
	end

	local function FirstWord(text)
		return (text:lower():match("^%s*([%wáéíóúñü]+)") or "")
	end

	-- Sentences of a text: the full stops, question and exclamation marks that end one, ignoring the ellipsis.
	local function SentenceCount(text)
		local clean = text:gsub("…", "")
		local count = 0
		for _ in clean:gmatch("[%.!?]") do
			count = count + 1
		end
		return count
	end

	local function WordCount(text)
		local count = 0
		for _ in text:gmatch("%S+") do
			count = count + 1
		end
		return count
	end

	-- Words a Spanish text must not use: the voseo the owner rules out (neutral "tú" only).
	local VOSEO = { "podés", "elegí", "tenés", "querés", "sabés", "fijate", "pulsá", "tocá", "mirá", "hacé", "poné", "andá" }

	local function HasVoseo(text)
		local lower = text:lower()
		for i = 1, #VOSEO do
			if lower:find(VOSEO[i], 1, true) then
				return VOSEO[i]
			end
		end
		return nil
	end

	Test("Tour Sell: six main steps, each with a title and a text in Spanish and English within the limits", function()
		AssertEq(#Def.steps, 6, "the Sell tour has six main steps")
		AssertEq(Def.window, "ah", "the tour belongs to the Auction House window")
		AssertEq(Def.section, "sell", "and to its Sell section")
		AssertEq(Def.strings, "tour_sell", "the strings of the steps live in tour_sell")
		local previousFirst = { es = nil, en = nil }
		for i = 1, #Def.steps do
			local step = Def.steps[i]
			local title = Agio.Strings.Entry("tour_sell", step.title)
			local text = Agio.Strings.Entry("tour_sell", step.text)
			AssertTrue(type(title) == "table" and type(text) == "table", "step " .. i .. " has its strings")
			for _, lang in ipairs({ "es", "en" }) do
				local t, x = title[lang], text[lang]
				AssertTrue(type(t) == "string" and t ~= "", "step " .. i .. " has a " .. lang .. " title")
				AssertTrue(type(x) == "string" and x ~= "", "step " .. i .. " has a " .. lang .. " text")
				AssertTrue(WordCount(t) <= LIMIT_TITLE_WORDS, "step " .. i .. " " .. lang .. " title has at most three words: " .. t)
				local limit = step.text == "buy_text" and LIMIT_TEXT_BUY or LIMIT_TEXT
				AssertTrue(CharCount(x) <= limit, "step " .. i .. " " .. lang .. " text is at most " .. limit .. " characters: " .. x)
				AssertTrue(SentenceCount(x) <= 2, "step " .. i .. " " .. lang .. " text has at most two sentences: " .. x)
				AssertTrue(not x:find("!", 1, true), "step " .. i .. " " .. lang .. " text has no exclamation mark")
				local first = FirstWord(x)
				for _, opening in ipairs(FORBIDDEN_OPENINGS) do
					AssertTrue(first ~= opening, "step " .. i .. " " .. lang .. " text does not open with '" .. opening .. "'")
				end
				AssertTrue(previousFirst[lang] == nil or previousFirst[lang] ~= first,
					"step " .. i .. " " .. lang .. " text does not open with the same word as the step before: " .. first)
				previousFirst[lang] = first
			end
			AssertEq(HasVoseo(title.es .. " " .. text.es), nil, "step " .. i .. " Spanish has no voseo")
			if step.mouse ~= nil then
				AssertTrue(MOUSE_BUTTONS[step.mouse] == true, "step " .. i .. " names a known mouse button: " .. tostring(step.mouse))
			end
		end
	end)

	Test("Tour Sell: one tour in the order of use, no key steps, and the buy step explains the row buy", function()
		local expected = { "bags_title", "price_title", "comp_title", "radar_title", "buy_title", "post_title" }
		for i = 1, #Def.steps do
			AssertEq(Def.steps[i].key, nil, "step " .. i .. " is not a key step: the tour is one whole pass")
			AssertEq(Def.steps[i].title, expected[i], "step " .. i .. " is in the order of use")
		end
		local buy = Agio.Strings.Entry("tour_sell", "buy_text")
		AssertTrue(buy.es:find("revende", 1, true) ~= nil, "the Spanish buy text says why to buy here")
		AssertTrue(buy.es:find("fila entera", 1, true) ~= nil, "the Spanish buy text says it takes the whole row")
		AssertTrue(buy.en:find("whole row", 1, true) ~= nil, "the English buy text says it takes the whole row")
		AssertTrue(buy.en:find("one per click", 1, true) ~= nil, "the English buy text says a non-stackable item buys one per click")
	end)

	Test("Tour Sell: a step with no Sell view built resolves to nil without error", function()
		local closed = { _viewOf = function() return nil end }
		for i = 1, #Def.steps do
			local ok, result = pcall(Def.steps[i].at, closed)
			AssertTrue(ok, "step " .. i .. " does not fail without the view: " .. tostring(result))
			AssertEq(result, nil, "step " .. i .. " is skipped without the view")
		end
		local nothing = {}
		local okNothing, resNothing = pcall(Def.steps[1].at, nothing)
		AssertTrue(okNothing, "a window with no view accessor does not fail the first step: " .. tostring(resNothing))
		AssertEq(resNothing, nil, "and that step resolves to nil")
	end)

	-- Synthetic bag item (obviously fake id and name), as the Sell tab's offline tests use.
	local function FakeItem(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Objeto de prueba " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
			offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
		}
	end

	-- A fake client frame: it keeps its shown state and runs the OnShow and OnHide scripts when it changes, as a frame does.
	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function(self) return NewWidget("Texture", self) end
				end
				if k == "IsShown" or k == "IsVisible" then
					return function(self) return self._shown end
				end
				if k == "Show" then
					return function(self)
						local was = self._shown
						self._shown = true
						if not was and self._scripts.OnShow then
							self._scripts.OnShow(self)
						end
					end
				end
				if k == "Hide" then
					return function(self)
						local was = self._shown
						self._shown = false
						if was and self._scripts.OnHide then
							self._scripts.OnHide(self)
						end
					end
				end
				if k == "SetShown" then
					return function(self, v)
						if v then
							self:Show()
						else
							self:Hide()
						end
					end
				end
				if k == "SetText" then
					return function(self, v) self._text = tostring(v or "") end
				end
				if k == "GetText" then
					return function(self) return self._text end
				end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then
					return function(self, ev) return self._scripts[ev] end
				end
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							fn(...)
						end
					end
				end
				if k == "GetWidth" or k == "GetHeight" or k == "GetStringWidth" then
					return function() return 200 end
				end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then
					return function() return 100 end
				end
				if k == "GetFrameLevel" or k == "GetID" then
					return function() return 1 end
				end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then
					return function() return 1 end
				end
				if k == "IsEnabled" or k == "HasFocus" then
					return function() return false end
				end
				-- Every other method is accepted and does nothing (the window only lays itself out).
				return function() end
			end,
		})
	end

	Test("Tour Sell: in the built window every step resolves to visible frames of the Sell view and changes nothing", function()
		-- The client surface the window reads, put back at the end of the test.
		local realCreateFrame, realUIParent, realNineSlice = _G.CreateFrame, _G.UIParent, _G.NineSliceUtil
		_G.CreateFrame = function(kind, _, parent) return NewWidget(kind, parent) end
		_G.UIParent = NewWidget("Frame")
		if _G.NineSliceUtil == nil then
			_G.NineSliceUtil = { ApplyLayoutByName = function() end }
		end
		local f = AHFrame.BuildForTests()
		AssertTrue(f ~= nil, "the Auction House window builds with the fake client")

		local bags = { FakeItem(910101, 7) }
		local savedScan = Agio.AH.Post.ScanSellableBags
		local savedSearch = Agio.AH.Query.SearchItem
		local savedPost = Agio.AH.Post.PostFromBag
		local savedSet = Agio.Config and Agio.Config.Set
		local touched = {}
		Agio.AH.Post.ScanSellableBags = function() return bags end
		Agio.AH.Query.SearchItem = function() touched[#touched + 1] = "search"; return true end
		Agio.AH.Post.PostFromBag = function() touched[#touched + 1] = "post"; return true end
		if Agio.Config then
			Agio.Config.Set = function() touched[#touched + 1] = "config"; return true end
		end
		local ok, err = pcall(function()
			local hooks = f._browseHooks
			AssertTrue(hooks and hooks.tabs and hooks.tabs.sell, "the Sell tab button exists")
			hooks.tabs.sell:GetScript("OnClick")()
			local view = f._viewOf("sell")
			AssertTrue(view ~= nil and view.tourParts ~= nil, "the Sell view is built and publishes its zones")
			-- Only the steps' own calls count: opening the tab may ask the client on its own.
			touched = {}

			for i = 1, #Def.steps do
				local ok2, frames = pcall(Def.steps[i].at, f)
				AssertTrue(ok2, "step " .. i .. " resolves without error: " .. tostring(frames))
				if frames ~= nil then
					AssertTrue(type(frames) == "table", "step " .. i .. " returns a frame or a list")
					for j = 1, #frames do
						AssertTrue(frames[j]:IsVisible() == true, "step " .. i .. " zone " .. j .. " is on screen")
					end
				end
			end
			-- The tab opens on the first bag item, so the posting box, the competition table and the publish button are all on screen.
			for i = 1, #Def.steps do
				AssertTrue(Def.steps[i].at(f) ~= nil, "step " .. i .. " has its zone once the first item is picked")
			end
			AssertEq(#touched, 0, "resolving the steps sends no search, posts nothing and writes no preference")
		end)
		Agio.AH.Post.ScanSellableBags = savedScan
		Agio.AH.Query.SearchItem = savedSearch
		Agio.AH.Post.PostFromBag = savedPost
		if Agio.Config then
			Agio.Config.Set = savedSet
		end
		if f:IsShown() then
			f:Hide()
		end
		_G.CreateFrame, _G.UIParent, _G.NineSliceUtil = realCreateFrame, realUIParent, realNineSlice
		if not ok then
			error(err, 0)
		end
	end)
end
