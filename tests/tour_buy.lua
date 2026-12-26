-- Offline tests of the guided tour of the Auction House Buy section and of Ver subasta (UI/Tours/Buy.lua): the texts of
-- the steps in both languages (the limits, one sentence or two for the middle click and the purchase, neutral Spanish with
-- no voseo, no word that opens two steps in a row), the text of the purchase step for each mode, the zones each step
-- resolves to in the window built by the fake client (visible frames only; nil with no error when the zones are not
-- there), the browse section chosen while Ver subasta runs, and that the steps change nothing: no search and no
-- preference written. Loaded by tests/run.lua:
--   assert(loadfile("../tests/tour_buy.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	-- The engine (UI/Tour.lua) and the Buy tours (UI/Tours/Buy.lua) are loaded by tests/run.lua before its sandbox seal.
	local AHFrame = Agio.UI.AHFrame
	local Def = Agio.Tour and Agio.Tour.Get("ah", "buy")
	local BrowseDef = Agio.Tour and Agio.Tour.Get("ah", "buy_browse")
	assert(Def and BrowseDef and AHFrame, "tour buy: the tour engine, the Buy tours and the Auction House window must be loaded first")

	local LIMIT_TEXT = 110 -- characters (UTF-8 sequences count once)
	local LIMIT_TEXT_LONG = 150 -- the quick search, the middle click and the purchase texts: two short sentences
	local LIMIT_TITLE_WORDS = 3
	local MOUSE_BUTTONS = { left = true, middle = true, right = true, drag = true }
	-- Openings a step must not use: they say where the player is, not what they get.
	local FORBIDDEN_OPENINGS = { "aquí", "aqui", "este", "esta", "en esta", "here", "this" }
	-- Words a Spanish text must not use: the voseo the owner rules out (neutral "tú" only).
	local VOSEO = { "podés", "elegí", "tenés", "querés", "sabés", "fijate", "pulsá", "tocá", "mirá", "hacé", "poné", "andá" }

	local function CharCount(text)
		local _, bytesNotContinuation = text:gsub("[^\128-\191]", "")
		return bytesNotContinuation
	end

	local function FirstWord(text)
		return (text:lower():match("^%s*([%wáéíóúñü]+)") or "")
	end

	-- Sentences of a text: the full stops, question and exclamation marks that end one.
	local function SentenceCount(text)
		local count = 0
		for _ in text:gmatch("[%.!?]") do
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

	local function HasVoseo(text)
		local lower = text:lower()
		for i = 1, #VOSEO do
			if lower:find(VOSEO[i], 1, true) then
				return VOSEO[i]
			end
		end
		return nil
	end

	-- The text keys a step can show. A text that is a function is asked for each state it depends on: the purchase mode
	-- (Quick or Ask) and, for the middle click, whether the selected item is stackable (its quantity selector is shown).
	local function TextKeys(step)
		if type(step.text) == "string" then
			return { step.text }
		end
		local keys, seen = {}, {}
		local function Note(key)
			if not seen[key] then
				seen[key] = true
				keys[#keys + 1] = key
			end
		end
		local realGet = Agio.Config.Get
		local stackable = { IsVisible = function() return true end }
		local single = { IsVisible = function() return false end }
		for _, quick in ipairs({ false, true }) do
			Agio.Config.Get = function(key, ...)
				if key == "ahGoblinMode" then
					return quick
				end
				return realGet(key, ...)
			end
			Note(step.text({}))
			Note(step.text({ tourParts = { buy = { unit = stackable } } }))
			Note(step.text({ tourParts = { buy = { unit = single } } }))
		end
		Agio.Config.Get = realGet
		return keys
	end

	Test("tour buy: the first step tells the Shift + right click only while it is on", function()
		local realGet, click = Agio.Config.Get, "shift_right"
		Agio.Config.Get = function(key, ...)
			if key == "ahQuickSearchModifier" then
				return click
			end
			return realGet(key, ...)
		end
		local on = Def.steps[1].text({})
		click = "off"
		local off = Def.steps[1].text({})
		Agio.Config.Get = realGet
		AssertEq(on, "buy_search_quick_text", "the shortcut is told")
		AssertEq(off, "buy_search_text", "a shortcut that is off is not told")
	end)

	-- Checks every step of one tour: its strings in both languages, the limits, the openings and the mouse hints.
	local function CheckTour(def, label, expectedSteps)
		AssertEq(#def.steps, expectedSteps, label .. " has " .. expectedSteps .. " steps")
		AssertEq(def.window, "ah", label .. " belongs to the Auction House window")
		AssertEq(def.strings, "tour_buy", label .. " keeps its strings in tour_buy")
		local previousFirst = { es = nil, en = nil }
		for i = 1, #def.steps do
			local step = def.steps[i]
			AssertTrue(step.key == nil, label .. " step " .. i .. " has no key: one tour, not a quick one")
			local title = Agio.Strings.Entry("tour_buy", step.title)
			AssertTrue(type(title) == "table", label .. " step " .. i .. " has its title")
			local keys = TextKeys(step)
			AssertTrue(#keys > 0, label .. " step " .. i .. " has a text")
			for _, key in ipairs(keys) do
				local text = Agio.Strings.Entry("tour_buy", key)
				AssertTrue(type(text) == "table", label .. " step " .. i .. " text " .. key .. " is registered")
				local longText = key:match("^buy_mid_") ~= nil or key == "buy_search_quick_text" or key:match("^buy_buy_") ~= nil
				local limit = longText and LIMIT_TEXT_LONG or LIMIT_TEXT
				for _, lang in ipairs({ "es", "en" }) do
					local t, x = title[lang], text[lang]
					AssertTrue(type(t) == "string" and t ~= "", label .. " step " .. i .. " has a " .. lang .. " title")
					AssertTrue(type(x) == "string" and x ~= "", label .. " step " .. i .. " " .. key .. " has a " .. lang .. " text")
					AssertTrue(WordCount(t) <= LIMIT_TITLE_WORDS, label .. " step " .. i .. " " .. lang .. " title has at most three words: " .. t)
					AssertTrue(CharCount(x) <= limit, label .. " step " .. i .. " " .. key .. " " .. lang .. " text is at most " .. limit .. " characters: " .. x)
					AssertTrue(SentenceCount(x) <= (longText and 2 or 1), label .. " step " .. i .. " " .. key .. " " .. lang .. " text is short: " .. x)
					AssertTrue(not x:find("!", 1, true), label .. " step " .. i .. " " .. lang .. " text has no exclamation mark")
					AssertEq(HasVoseo(x), nil, label .. " step " .. i .. " " .. key .. " " .. lang .. " text has no voseo")
				end
			end
			-- The opening is checked on the first text of the step (the default one).
			local first = {}
			local defaultText = Agio.Strings.Entry("tour_buy", keys[1])
			for _, lang in ipairs({ "es", "en" }) do
				first[lang] = FirstWord(defaultText[lang])
				for _, opening in ipairs(FORBIDDEN_OPENINGS) do
					AssertTrue(first[lang] ~= opening, label .. " step " .. i .. " " .. lang .. " text does not open with '" .. opening .. "'")
				end
				AssertTrue(previousFirst[lang] == nil or previousFirst[lang] ~= first[lang],
					label .. " step " .. i .. " " .. lang .. " text does not open with the same word as the step before: " .. first[lang])
				previousFirst[lang] = first[lang]
			end
			if step.mouse ~= nil then
				AssertTrue(MOUSE_BUTTONS[step.mouse] == true, label .. " step " .. i .. " names a known mouse button: " .. tostring(step.mouse))
			end
		end
	end

	Test("Tour Buy: the window and Ver subasta include the shared lists steps and end on the minimize step, all texts within the limits", function()
		CheckTour(Def, "tour buy", 13)
		CheckTour(BrowseDef, "tour buy browse", 11)
		AssertEq(Def.steps[#Def.steps].title, "buy_lists_title", "the Buy tour closes on the lists minimize step")
		AssertEq(BrowseDef.steps[#BrowseDef.steps].title, "buy_lists_title", "the browse tour closes on the lists minimize step")
		AssertEq(Def.steps[#Def.steps - 1].title, "group_title", "the shared lists steps sit right before it")
		AssertEq(BrowseDef.steps[#BrowseDef.steps - 1].title, "group_title", "in both tours")
	end)

	Test("Tour Buy: the middle click has its own step, and the purchase step names the mode the player has and where to change it", function()
		local middle, buy
		for i = 1, #Def.steps do
			if Def.steps[i].mouse == "middle" then
				middle = Def.steps[i]
			end
			if Def.steps[i].title == "buy_buy_title" then
				buy = Def.steps[i]
			end
		end
		AssertTrue(middle ~= nil, "a step shows the middle click")
		AssertTrue(buy ~= nil, "a step explains the purchase button")
		local mid = Agio.Strings.Entry("tour_buy", "buy_mid_text")
		AssertTrue(mid.en:find("never", 1, true) or mid.en:find("Only Buy", 1, true), "the middle click text says that only Buy buys")
		local ask = Agio.Strings.Entry("tour_buy", "buy_buy_ask_text")
		local quick = Agio.Strings.Entry("tour_buy", "buy_buy_quick_text")
		AssertTrue(ask.es:find("Preguntar", 1, true) and ask.en:find("Ask", 1, true), "the Ask mode uses its real label")
		AssertTrue(quick.es:find("Rápido", 1, true) and quick.en:find("Quick", 1, true), "the Quick mode uses its real label")
		for _, text in ipairs({ ask, quick }) do
			AssertTrue(text.es:find("Configuración > Casa de subastas", 1, true) and text.en:find("Configuration > Auction House", 1, true), "both texts name the page of the setting")
			AssertTrue(text.es:find("Configuración > Casa de subastas", 1, true), "both texts say where to change it")
		end
	end)

	Test("Tour Buy: the purchase step shows the text of the mode now, and the middle click of a non-stackable item says one at a time", function()
		local buy, middle
		for i = 1, #Def.steps do
			if Def.steps[i].title == "buy_buy_title" then buy = Def.steps[i] end
			if Def.steps[i].mouse == "middle" then middle = Def.steps[i] end
		end
		local realGet = Agio.Config.Get
		local ok, err = pcall(function()
			Agio.Config.Get = function(key, ...)
				if key == "ahGoblinMode" then return false end
				return realGet(key, ...)
			end
			AssertEq(buy.text({}), "buy_buy_ask_text", "Ask mode shows the window text")
			Agio.Config.Get = function(key, ...)
				if key == "ahGoblinMode" then return true end
				return realGet(key, ...)
			end
			AssertEq(buy.text({}), "buy_buy_quick_text", "Quick mode shows the second-click text")
			AssertEq(middle.text({ tourParts = { buy = { unit = { IsVisible = function() return true end } } } }), "buy_mid_text",
				"a stackable item shows the batch text")
			AssertEq(middle.text({ tourParts = { buy = { unit = { IsVisible = function() return false end } } } }), "buy_mid_single_text",
				"a non-stackable item shows the one-at-a-time text")
		end)
		Agio.Config.Get = realGet
		if not ok then
			error(err, 0)
		end
	end)

	Test("Tour Buy: a step with no window or no zones resolves to nil without error", function()
		for _, def in ipairs({ Def, BrowseDef }) do
			for i = 1, #def.steps do
				local okEmpty, resEmpty = pcall(def.steps[i].at, {})
				AssertTrue(okEmpty, "step " .. i .. " does not fail on a window without zones: " .. tostring(resEmpty))
				AssertEq(resEmpty, nil, "step " .. i .. " is skipped on a window without zones")
				local okNil, resNil = pcall(def.steps[i].at, nil)
				AssertTrue(okNil, "step " .. i .. " does not fail with no window: " .. tostring(resNil))
				AssertEq(resNil, nil, "step " .. i .. " is skipped with no window")
			end
		end
	end)

	Test("Tour Buy: both lists steps ask for a left click and light the minimise button or the strip", function()
		local function VisFrame()
			return { IsVisible = function() return true end, IsShown = function() return true end }
		end
		local minBtn, strip = VisFrame(), VisFrame()
		local win = { tourParts = { lists = function() return minBtn end } }
		for _, def in ipairs({ Def, BrowseDef }) do
			local lists
			for i = 1, #def.steps do
				if def.steps[i].title == "buy_lists_title" then
					lists = def.steps[i]
				end
			end
			AssertTrue(lists ~= nil, "the tour has its lists step")
			AssertEq(lists.mouse, "left", "the lists step asks for a left click")
			AssertTrue(lists.at(win) == minBtn, "open lists: the step lights the minimise button")
			win.tourParts.lists = function() return strip end
			AssertTrue(lists.at(win) == strip, "minimised lists: the step lights the strip")
			win.tourParts.lists = function() return minBtn end
		end
	end)

	-- A fake client frame: it keeps its shown state and runs the OnShow and OnHide scripts when it changes, as a frame does.
	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {}, _points = {} }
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
				if k == "SetPoint" then
					return function(self, point, rel, relPoint, x, y)
						self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
					end
				end
				if k == "ClearAllPoints" then
					return function(self) self._points = {} end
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

	-- Builds the Auction House window with the fake client, runs the body, and puts the client surface back.
	local function WithWindow(body)
		local realCreateFrame, realUIParent, realNineSlice = _G.CreateFrame, _G.UIParent, _G.NineSliceUtil
		_G.CreateFrame = function(kind, _, parent) return NewWidget(kind, parent) end
		_G.UIParent = NewWidget("Frame")
		if _G.NineSliceUtil == nil then
			_G.NineSliceUtil = { ApplyLayoutByName = function() end }
		end
		local f = AHFrame.BuildForTests()
		local ok, err = pcall(body, f)
		if f and f:IsShown() then
			f:Hide()
		end
		_G.CreateFrame, _G.UIParent, _G.NineSliceUtil = realCreateFrame, realUIParent, realNineSlice
		if not ok then
			error(err, 0)
		end
	end

	-- The frames a step returns, as a list (one frame is a list of one; a joined box is already a list).
	local function AsList(result)
		if result == nil then
			return {}
		end
		if type(result) == "table" and type(result.IsVisible) ~= "function" then
			return result
		end
		return { result }
	end

	-- Offers of one test item: each one a commodity of quantity 1 at the given unit prices.
	local function OffersAt(prices, opts)
		opts = opts or {}
		local offers = {}
		for i = 1, #prices do
			offers[i] = {
				id = i,
				auctionID = 9000 + i,
				itemID = 990137,
				isCommodity = opts.commodity ~= false,
				maxStack = opts.commodity == false and 1 or 20,
				price = prices[i],
				unitPrice = prices[i],
				qty = 1,
				hasBuyout = true,
			}
		end
		return offers
	end

	local function ItemWithOffers(id, offers, opts)
		opts = opts or {}
		return {
			id = id,
			key = "i:" .. id,
			name = "Prueba de tour",
			quality = 1,
			icon = "",
			maxStack = opts.maxStack,
			isCommodity = opts.isCommodity ~= false,
			itemKey = { itemID = id },
			offers = offers,
		}
	end

	Test("Tour Buy: MarkFirstOffer marks the middle visible offer, restores the quantity, and 1 or 2 offers take the last", function()
		WithWindow(function(f)
			local buy = f._viewOf("buy")
			AssertTrue(buy and buy.tour ~= nil, "the built window has the Buy tour helpers")
			local box = buy:QuantityBoxForTests()

			buy:SelectItemForTests(ItemWithOffers(990137, OffersAt({ 100, 200, 300, 400, 500 })))
			box:SetValue(4)
			local before = box:GetValue()
			AssertEq(buy.tour.MarkFirstOffer(), true, "the tour marks an offer")
			AssertEq(buy.tour.IsMarked(), true, "a mark exists")
			AssertEq(box:GetValue(), 2, "the middle offer (300) leaves the two cheaper rows profitable")
			AssertEq(buy.tour.HasTourMark(), true, "the tour owns the mark")
			AssertEq(buy.tour.MarkFirstOffer(), true, "a second call keeps the mark")
			buy.tour.ClearTourMark()
			AssertEq(buy.tour.IsMarked(), false, "ClearTourMark clears it")
			AssertEq(box:GetValue(), before, "and restores the quantity")

			-- Many offers: the middle of the drawn rows is marked, not the first row and not the middle of the whole list.
			local prices = {}
			for i = 1, 100 do
				prices[i] = i * 100
			end
			buy:SelectItemForTests(ItemWithOffers(990138, OffersAt(prices)))
			box:SetValue(5)
			before = box:GetValue()
			AssertEq(buy.tour.MarkFirstOffer(), true, "the tour marks a visible offer")
			local marked = box:GetValue()
			AssertTrue(marked > 0 and marked < 20, "only the cheaper rows in the visible page are profitable: " .. tostring(marked))
			buy.tour.ClearTourMark()
			AssertEq(box:GetValue(), before, "quantity restored")

			-- Close prices: no drawn row leaves a profit, so the mark goes past the drawn page, up to one that does.
			for i = 1, 100 do
				prices[i] = i <= 60 and 10000 or 20000
			end
			buy:SelectItemForTests(ItemWithOffers(990141, OffersAt(prices)))
			AssertEq(buy.tour.MarkFirstOffer(), true, "the tour marks an offer past the first page")
			AssertEq(box:GetValue(), 60, "the first offer that leaves a profit is marked")
			buy.tour.ClearTourMark()

			buy:SelectItemForTests(ItemWithOffers(990139, OffersAt({ 100, 1000 })))
			box:SetValue(2)
			before = box:GetValue()
			AssertEq(buy.tour.MarkFirstOffer(), true, "with two offers the tour marks one")
			AssertEq(buy.tour.IsMarked(), true, "the last offer is marked")
			AssertEq(box:GetValue(), 1, "the last offer (1000) leaves the cheaper row profitable")
			buy.tour.ClearTourMark()
			AssertEq(box:GetValue(), before, "quantity restored")
			buy:SelectItemForTests(nil)
		end)
	end)

	Test("Tour Buy: MarkFirstOffer skips offers that cannot be marked and falls back to a markable one", function()
		WithWindow(function(f)
			local buy = f._viewOf("buy")
			local first = { id = 1, auctionID = 9001, itemID = 990140, isCommodity = true, price = 100, unitPrice = 100, qty = 1, hasBuyout = true }
			local second = { id = 2, auctionID = 9002, itemID = 990140, isCommodity = true, price = 100, unitPrice = 100, qty = 1, hasBuyout = true }
			local last = { id = 3, auctionID = 9003, itemID = 990140, isCommodity = false, price = 100, unitPrice = 100, qty = 1, hasBuyout = true }
			-- Unknown stack size and item.isCommodity = false: the commodity rows cannot be marked, the single-auction row can.
			local item = ItemWithOffers(990140, { first, second, last }, { isCommodity = false })
			AssertEq(Agio.MODULES.BuyValidation.StackSize(item), nil, "the test item has no known stack size")
			AssertEq(Agio.MODULES.BuyValidation.IsSingleAuctionRow(item, last), true, "the last row can be marked alone")
			local box = buy:QuantityBoxForTests()
			buy:SelectItemForTests(item)
			box:SetValue(2)
			local before = box:GetValue()
			AssertEq(buy.tour.MarkFirstOffer(), true, "the tour finds the markable row")
			AssertEq(buy.tour.IsMarked(), true, "the single-auction row is marked")
			AssertEq(box:GetValue(), before, "a single-auction mark writes no quantity")
			buy.tour.ClearTourMark()
			buy:SelectItemForTests(nil)
		end)
	end)

	Test("Tour Buy: in the built window the zones are visible frames, the empty state is what the steps find, nothing is changed", function()
		WithWindow(function(f)
			AssertTrue(f ~= nil, "the Auction House window builds with the fake client")
			local touched = {}
			local savedSearch = Agio.AH.Query.SearchItem
			local savedSet = Agio.Config.Set
			Agio.AH.Query.SearchItem = function() touched[#touched + 1] = "search"; return true end
			Agio.Config.Set = function() touched[#touched + 1] = "config"; return true end
			local ok, err = pcall(function()
				-- Nothing is selected: the search, the quantity selector and the empty offers card are on screen, the offer
				-- rows and the house prices (which need an item) are not drawn, and the Full Scan is.
				local atRest = { [1] = true, [2] = true, [3] = true, [4] = false, [5] = false, [6] = true }
				for i = 1, #Def.steps do
					local okStep, frames = pcall(Def.steps[i].at, f)
					AssertTrue(okStep, "buy step " .. i .. " resolves without error: " .. tostring(frames))
					for _, frame in ipairs(AsList(frames)) do
						AssertTrue(frame:IsVisible() == true, "buy step " .. i .. " lights a frame that is on screen")
					end
					if atRest[i] == true then
						AssertTrue(frames ~= nil, "buy step " .. i .. " has a zone at rest")
					elseif atRest[i] == false then
						AssertEq(frames, nil, "buy step " .. i .. " has no zone at rest")
					end
				end
				for i = 1, #BrowseDef.steps do
					local okStep, frames = pcall(BrowseDef.steps[i].at, f)
					AssertTrue(okStep, "browse step " .. i .. " resolves without error: " .. tostring(frames))
					for _, frame in ipairs(AsList(frames)) do
						AssertTrue(frame:IsVisible() == true, "browse step " .. i .. " lights a frame that is on screen")
					end
				end
				AssertEq(#touched, 0, "resolving the steps sends no search and writes no preference")
			end)
			Agio.AH.Query.SearchItem = savedSearch
			Agio.Config.Set = savedSet
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Tour Buy: a step whose zones are all hidden is skipped, and it lights them again when they show", function()
		WithWindow(function(f)
			local buy = f.tourParts.buy
			local zones = { buy.search, buy.refresh, buy.modes, buy.tree, buy.items }
			for i = 1, #zones do
				zones[i]:Hide()
			end
			AssertEq(Def.steps[1].at(f), nil, "the search step is skipped while its zones are hidden")
			buy.search:Show()
			AssertTrue(Def.steps[1].at(f) ~= nil, "the search step lights the search row when it shows again")
			for i = 1, #zones do
				zones[i]:Show()
			end
		end)
	end)

	Test("Tour Buy: Ver subasta has its own section, which the window names while the browse runs", function()
		WithWindow(function(f)
			local savedBrowse = Agio.AH.IsBrowse
			local ok, err = pcall(function()
				Agio.AH.IsBrowse = function() return false end
				AssertEq(f.tourSection(), nil, "the normal mode keeps the tab's section")
				Agio.AH.IsBrowse = function() return true end
				AssertEq(f.tourSection(), "buy_browse", "the browse mode names its own section")
				AssertTrue(Agio.Tour.Get("ah", "buy_browse") == BrowseDef, "the engine finds the browse tour")
			end)
			Agio.AH.IsBrowse = savedBrowse
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Tour AHFrame: HasTour is true, '?' button is shown, and automatic start follows buy, sell, sniper, auctions, and buy_browse", function()
		WithWindow(function(f)
			local savedBrowse = Agio.AH.IsBrowse
			local savedTimer = _G.C_Timer
			local savedDb = Agio.db
			local savedCombat = _G.InCombatLockdown
			local pending = {}
			local function FlushAuto()
				local list = pending
				pending = {}
				for i = 1, #list do
					list[i]()
				end
			end
			local restores = {}
			local function GiveBox(frame)
				if type(frame) ~= "table" then return end
				if frame.GetLeft == nil and frame[1] ~= nil then
					for i = 1, #frame do
						GiveBox(frame[i])
					end
					return
				end
				local prev = { frame.GetLeft, frame.GetRight, frame.GetTop, frame.GetBottom }
				frame.GetLeft = function() return 100 end
				frame.GetRight = function() return 300 end
				frame.GetTop = function() return 300 end
				frame.GetBottom = function() return 200 end
				restores[#restores + 1] = function()
					frame.GetLeft, frame.GetRight, frame.GetTop, frame.GetBottom = prev[1], prev[2], prev[3], prev[4]
				end
			end

			Agio.Tour.ForTests.reset()
			Agio.Motion.SetSuppressed(false)
			Agio.db = { welcomeStatus = { state = "done", at = 1 } }
			_G.InCombatLockdown = function() return false end
			_G.C_Timer = { After = function(_, cb) pending[#pending + 1] = cb end }
			Agio.AH.IsBrowse = function() return false end

			local savedTourZone = Agio.UI.SniperView and Agio.UI.SniperView.TourZone
			local sniperBox = NewWidget("Frame")
			GiveBox(sniperBox)
			if Agio.UI.SniperView then
				Agio.UI.SniperView.TourZone = function(name)
					if name == "start" then return sniperBox end
					return nil
				end
			end

			GiveBox(f.tourParts.fullScan)
			GiveBox(f.tourParts.buy and f.tourParts.buy.items)
			local ok, err = pcall(function()
				f:Show()
				for _, tab in ipairs({ "buy", "sell", "sniper", "auctions" }) do
					local btn = f._browseHooks.tabs[tab]
					local onClick = btn and btn:GetScript("OnClick")
					AssertTrue(type(onClick) == "function", "tab " .. tab .. " has OnClick")
					onClick(btn)
					if tab == "sell" then
						local sv = f._viewOf and f._viewOf("sell")
						GiveBox(sv and sv.tourParts and sv.tourParts.bags)
					elseif tab == "auctions" then
						local ap = Agio.UI.AuctionsView and Agio.UI.AuctionsView.GetTourParts and Agio.UI.AuctionsView.GetTourParts()
						GiveBox(ap and ap.totals)
					end
					AssertEq(f._activeSection, tab, "tab " .. tab .. " updates _activeSection")
					AssertEq(Agio.Tour.HasTour(f), true, "HasTour is true for tab " .. tab)
					AssertEq(f.helpButton:IsShown(), true, "'?' button is shown for tab " .. tab)
					FlushAuto()
					local r = Agio.Tour.ForTests.run()
					AssertTrue(r ~= nil, "automatic tour started for tab " .. tab)
					AssertEq(r and r.section, tab, "automatic tour section matches " .. tab)
					Agio.Tour.Finish(r, "section", false)
				end

				-- Browse mode ("buy_browse")
				Agio.AH.IsBrowse = function() return true end
				AHFrame.ApplyMode()
				AssertEq(Agio.Tour.HasTour(f), true, "HasTour is true for buy_browse")
				AssertEq(f.helpButton:IsShown(), true, "'?' button is shown for buy_browse")
				AssertEq(f.nativeButton:IsShown(), false, "the native button is hidden in browse mode")
				AssertEq(f.helpButton._points[1][4], -(1 + 38), "the help button takes the close-button offset without the native button")
				AssertEq(f.titleExtra._points[1][4], -42 - 30, "the titleExtra controls follow the help button")
				FlushAuto()
				local r = Agio.Tour.ForTests.run()
				AssertTrue(r ~= nil, "automatic tour started for buy_browse")
				AssertEq(r and r.section, "buy_browse", "automatic tour section matches buy_browse")
				Agio.Tour.Finish(r, "section", false)

				-- Back to the normal mode: the native button shows again and the "?" and titleExtra move back.
				Agio.AH.IsBrowse = function() return false end
				AHFrame.ApplyMode()
				AssertEq(f.nativeButton:IsShown(), true, "the native button is shown again in the normal mode")
				AssertEq(f.helpButton._points[1][4], -(1 + 68), "the help button takes the native-button offset again")
				AssertEq(f.titleExtra._points[1][4], -72 - 30, "the titleExtra controls stay left of the help button")
			end)

			if Agio.UI.SniperView then
				Agio.UI.SniperView.TourZone = savedTourZone
			end
			for i = #restores, 1, -1 do
				restores[i]()
			end
			Agio.Tour.ForTests.reset()
			Agio.AH.IsBrowse = savedBrowse
			_G.C_Timer = savedTimer
			Agio.db = savedDb
			_G.InCombatLockdown = savedCombat
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Tour Buy new player: empty index, waiting text, timeout text, and browse mode with no data", function()
		local function MakeBuyWin(opts)
			opts = opts or {}
			local state = { probe = opts.probeState or "idle", data = opts.hasData == true, selected = 0, marked = 0, cleared = 0 }
			local api = {
				SelectFirstItem = function()
					state.selected = state.selected + 1
					if opts.onSelect then
						opts.onSelect(state)
					end
					return state.data
				end,
				MarkFirstOffer = function()
					if opts.canMark then
						state.marked = state.marked + 1
						return true
					end
					return false
				end,
				ClearTourMark = function()
					state.cleared = state.cleared + 1
				end,
				OnOffersReady = function(cb)
					state.offersCb = cb
				end,
				OnProbeUpdate = function(cb)
					state.probeCb = cb
				end,
				GetProbeState = function()
					return state.probe
				end,
				HasData = function()
					return state.data
				end,
			}
			local function VisFrame()
				return {
					IsVisible = function() return true end,
					IsShown = function() return true end,
				}
			end
			local win = {
				_viewOf = function(name)
					return name == "buy" and { tour = api } or nil
				end,
				tourParts = {
					source = VisFrame(),
					lists = VisFrame(),
					fullScan = VisFrame(),
					buy = {
						search = VisFrame(),
						refresh = VisFrame(),
						modes = VisFrame(),
						tree = VisFrame(),
						items = VisFrame(),
						quantity = VisFrame(),
						unit = VisFrame(),
						stackSize = VisFrame(),
						bar = VisFrame(),
						offers = VisFrame(),
						offersEmpty = VisFrame(),
						hint = VisFrame(),
						firstBuy = VisFrame(),
					},
					side = {
						houses = VisFrame(),
						stats = VisFrame(),
						range = VisFrame(),
						chart = VisFrame(),
					},
				},
			}
			return win, state, api
		end

		-- 1. Waiting state: readable waiting text, step stays visible without false claims.
		local wWait, sWait = MakeBuyWin({ probeState = "waiting_rows", hasData = false })
		Def.steps[1].reveal(wWait)
		AssertTrue(sWait.selected >= 1, "step 1 reveal invokes SelectFirstItem to start probe")
		AssertEq(Def.steps[2].text(wWait), "buy_waiting_text", "quantity step shows waiting text while rows load")
		AssertEq(Def.steps[3].text(wWait), "buy_waiting_text", "middle-click step shows waiting text while offers load")

		-- 2. Timeout / empty / blocked state: steps explain in words instead of lighting empty offers area.
		for _, st in ipairs({ "timeout", "empty", "blocked" }) do
			local wNone = MakeBuyWin({ probeState = st, hasData = false })
			AssertEq(Def.steps[2].text(wNone), "buy_nodata_text", "quantity step explains no data on " .. st)
			AssertEq(Def.steps[3].text(wNone), "buy_nodata_text", "middle-click step explains no data on " .. st)
			AssertEq(Def.steps[3].at(wNone), nil, "middle-click step does not light empty zone on " .. st)
		end

		-- 3. Late offers callback: refreshes tour and marks offer when offers arrive.
		local refreshed = 0
		local savedRefresh = Agio.Tour.Refresh
		Agio.Tour.Refresh = function() refreshed = refreshed + 1 end
		local okLate, errLate = pcall(function()
			local wLate, sLate = MakeBuyWin({ probeState = "waiting_offers", hasData = true, canMark = false })
			Def.steps[3].reveal(wLate)
			AssertTrue(sLate.offersCb ~= nil, "middle-click step subscribes to late offers")
			AssertTrue(sLate.probeCb ~= nil, "middle-click step subscribes to probe updates")
			-- Late probe update refreshes the tour.
			sLate.probeCb("ready")
			AssertEq(refreshed, 1, "probe update calls Tour.Refresh")
			-- Late offers arrive and mark.
			wLate._viewOf("buy").tour.MarkFirstOffer = function()
				sLate.marked = sLate.marked + 1
				return true
			end
			sLate.offersCb(3)
			AssertEq(sLate.marked, 1, "late offers trigger MarkFirstOffer")
			AssertEq(refreshed, 2, "late offers call Tour.Refresh")
			Def.onEnd(wLate)
			AssertEq(sLate.cleared, 1, "onEnd clears tour mark")
			AssertEq(sLate.offersCb, nil, "onEnd clears offers callback")
			AssertEq(sLate.probeCb, nil, "onEnd clears probe callback")
		end)
		Agio.Tour.Refresh = savedRefresh
		if not okLate then
			error(errLate, 0)
		end

		-- 4. Browse mode (buy_browse) with no data: shows empty/Full Scan step, skips list & price steps.
		local wBrowseEmpty = MakeBuyWin({ hasData = false })
		AssertTrue(BrowseDef.steps[1].at(wBrowseEmpty) ~= nil, "browse empty keeps source step")
		AssertEq(BrowseDef.steps[2].title, "browse_empty_title", "browse empty shows Full Scan hint step")
		AssertTrue(BrowseDef.steps[2].at(wBrowseEmpty) ~= nil, "browse empty lights Full Scan hint step")
		AssertEq(BrowseDef.steps[3].at(wBrowseEmpty), nil, "browse empty skips list step")
		AssertEq(BrowseDef.steps[4].at(wBrowseEmpty), nil, "browse empty skips price step")

		-- 5. Browse mode with data: hides Full Scan hint step, shows list & price steps.
		local wBrowseData = MakeBuyWin({ hasData = true })
		AssertEq(BrowseDef.steps[2].at(wBrowseData), nil, "browse with data hides Full Scan hint step")
		AssertTrue(BrowseDef.steps[3].at(wBrowseData) ~= nil, "browse with data shows list step")
		AssertTrue(BrowseDef.steps[4].at(wBrowseData) ~= nil, "browse with data shows price step")
	end)
end
