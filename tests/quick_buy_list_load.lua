-- Offline tests of the buy list's row click and price refresh: a primary click on an item row loads that item in the Auction
-- House's Buy tab (AHFrame.ShowBuyItem with the item id, the same selection the Buy tab's own item list makes) and
-- highlights the row as the current item, while the window stays open. The refresh covers every item of every list and
-- subgroup, collapsed subgroups included, and starts (StartWhenFree) when the window opens; a browse answer goes to
-- PriceRefresh.Dispatch first. The window is built on a small frame stub (as in quick_buy_list_layout.lua). Loaded by
-- tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Quick = Agio.UI.QuickBuyList

	local CHAR_W = 7
	local M = {}
	local Meta = {}
	local function Noop() end
	local FIELDS = { CloseButton = true, ScrollBar = true, Instructions = true }
	Meta.__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") and not FIELDS[k] then
			return Noop
		end
		return nil
	end

	local function NewObj(kind, parent)
		return setmetatable({
			_kind = kind, _parent = parent, _points = {}, _scripts = {}, _hooks = {},
			_shown = true, _enabled = true, _text = "",
		}, Meta)
	end

	local function Scale()
		return 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
	end

	M.SetPoint = function(self, point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, rel, relPoint, x
		end
		local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		for i = #self._points, 1, -1 do
			if self._points[i].point == point then
				table.remove(self._points, i)
			end
		end
		self._points[#self._points + 1] = entry
	end
	M.ClearAllPoints = function(self)
		self._points = {}
	end
	M.SetAllPoints = function(self, rel)
		M.SetPoint(self, "TOPLEFT", rel)
		M.SetPoint(self, "BOTTOMRIGHT", rel)
	end
	M.SetSize = function(self, w, h)
		self._w, self._h = w, h
	end
	M.SetWidth = function(self, w)
		self._w = w
	end
	M.SetHeight = function(self, h)
		self._h = h
	end
	M.GetWidth = function(self)
		if self._w then
			return self._w
		end
		local left, right
		for i = 1, #self._points do
			local p = self._points[i]
			if p.point:find("LEFT", 1, true) then
				left = p
			elseif p.point:find("RIGHT", 1, true) then
				right = p
			end
		end
		if left and right and left.rel and left.rel.GetWidth then
			return (left.rel:GetWidth() + right.x) - left.x
		end
		return 0
	end
	M.GetHeight = function(self)
		return self._h or 0
	end
	M.GetFrameLevel = function()
		return 1
	end
	M.GetEffectiveScale = function()
		return 1
	end
	M.Show = function(self)
		self._shown = true
	end
	M.Hide = function(self)
		self._shown = false
	end
	M.SetShown = function(self, on)
		self._shown = on and true or false
	end
	M.IsShown = function(self)
		return self._shown == true
	end
	M.IsVisible = function(self)
		return self._shown == true
	end
	M.IsMouseOver = function(self)
		return _G.__qbMouseOver == self
	end
	M.Enable = function(self)
		self._enabled = true
	end
	M.Disable = function(self)
		self._enabled = false
	end
	M.SetScript = function(self, name, fn)
		self._scripts[name] = fn
	end
	M.HookScript = function(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	M.GetScript = function(self, name)
		return self._scripts[name]
	end
	M.SetText = function(self, text)
		self._text = tostring(text or "")
	end
	M.GetText = function(self)
		return self._text
	end
	M.GetStringWidth = function(self)
		return #self._text * CHAR_W * Scale()
	end
	M.CreateFontString = function(self)
		return NewObj("FontString", self)
	end
	M.CreateTexture = function(self)
		return NewObj("Texture", self)
	end
	M.CreateMaskTexture = M.CreateTexture
	M.SetFocus = function() end
	M.ClearFocus = function() end

	local function Fire(obj, name, ...)
		local script = obj._scripts[name]
		if script then
			script(obj, ...)
		end
		for _, fn in ipairs(obj._hooks[name] or {}) do
			fn(obj, ...)
		end
	end

	local function WithStub(fn, entriesAnswer)
		local savedCreate, savedParent, savedEntries = _G.CreateFrame, _G.UIParent, PriceRefresh.Entries
		_G.CreateFrame = function(kind, _, parent)
			return NewObj(kind, parent)
		end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil)
		PriceRefresh.Entries = entriesAnswer or function()
			return {}
		end
		local ok, err = pcall(fn)
		if Quick.IsShown() then
			local w = Quick.WindowForTests()
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
		_G.CreateFrame, _G.UIParent, PriceRefresh.Entries = savedCreate, savedParent, savedEntries
		if not ok then
			error(err, 0)
		end
	end

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
		local telas = Model.CreateList("Telas")
		Model.AddItem(telas, 2592)
		Model.AddItem(Model.CreateGroup(telas, "Seda", { strict = true }), 14047)
		Agio.db.windowLayout.quickList = { activeList = telas.id }
		return telas
	end

	local function Close()
		local w = Quick.WindowForTests()
		if w.frame:IsShown() then
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
	end

	local function RowOf(id)
		local w = Quick.WindowForTests()
		for i = 1, #w.rows do
			local e = w.rows[i]._entry
			if e and e.kind == "item" and e.id == id then
				return w.rows[i]
			end
		end
		return nil
	end

	local function WithBuyTab(answer, fn)
		local AH = Agio.UI.AHFrame
		local saved = AH.ShowBuyItem
		local asked = {}
		AH.ShowBuyItem = function(id)
			asked[#asked + 1] = id
			return answer
		end
		local ok, err = pcall(fn, asked)
		AH.ShowBuyItem = saved
		if not ok then
			error(err, 0)
		end
	end

	local function ReadFile(path)
		local f = io.open(path, "rb")
		AssertTrue(f ~= nil, "cannot open " .. path)
		local text = f:read("*a")
		f:close()
		return text
	end

	Test("Buy list row: an item row has a click, and a primary click loads the item in the Buy tab; the row is highlighted and the window stays open", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			WithBuyTab(true, function(asked)
				local row = RowOf(2592)
				AssertTrue(row ~= nil, "the item of the open list is drawn")
				AssertTrue(row._scripts.OnClick ~= nil, "an item row has a click")
				row._scripts.OnClick(row, "LeftButton")
				AssertEq(#asked, 1, "the Buy tab is asked once")
				AssertEq(asked[1], 2592, "for the clicked item")
				AssertEq(Quick.CurrentItemIdForTests(), 2592, "the clicked row is the current item")
				AssertTrue(Quick.IsShown(), "the buy list stays open")
			end)
			Close()
		end)
	end)

	Test("Buy list row: a click while the Auction House is not on screen loads nothing and keeps the highlight as it was", function()
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			local before = Quick.CurrentItemIdForTests()
			WithBuyTab(false, function(asked)
				local row = RowOf(2592)
				row._scripts.OnClick(row, "LeftButton")
				AssertEq(#asked, 1, "the Buy tab is still asked")
				AssertEq(Quick.CurrentItemIdForTests(), before, "the highlight does not move when the item was not loaded")
			end)
			Close()
		end)
	end)

	Test("Buy list prices: the refresh covers every item of every list and subgroup, a collapsed subgroup included, on each open", function()
		local asked = {}
		WithStub(function()
			Reset()
			Close()
			Quick.Show()
			AssertEq(#asked, 1, "opening the window asks the refresh once")
			local ids = {}
			for i = 1, #asked[1] do
				ids[asked[1][i].id] = true
			end
			AssertTrue(ids[2592], "the item of the open list is refreshed")
			AssertTrue(ids[14047], "the item of the subgroup is refreshed")
			local w = Quick.WindowForTests()
			local seda = nil
			for i = 1, #w.sections do
				if w.sections[i]._node and w.sections[i]._node.name == "Seda" then
					seda = w.sections[i]
				end
			end
			AssertTrue(seda ~= nil, "the subgroup has its title")
			Fire(seda, "OnClick", seda)
			AssertEq(RowOf(14047), nil, "the subgroup is collapsed: its item is not drawn")
			Close()
			Quick.Show()
			AssertEq(#asked, 2, "reopening the window asks the refresh again")
			AssertTrue(#asked[2] == #asked[1], "with the same items, collapsed or not")
			AssertEq(RowOf(14047), nil, "and the collapsed subgroup stays collapsed")
			Close()
		end, function(rows)
			asked[#asked + 1] = rows
			return {}
		end)
	end)

	Test("Buy list prices: the window starts its refresh with StartWhenFree (never Start), the active list's items first, on each open", function()
		local src = ReadFile("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(src:find("refresh.StartWhenFree(Agio.MODULES.PriceRefresh.Entries(rows, nil), \"quick\", { firstKeys = ActiveKeys() })", 1, true) ~= nil,
			"the refresh is requested with StartWhenFree, the active list first")
		AssertEq(src:find("refresh.Start(", 1, true), nil, "the window never starts a run directly")
		AssertTrue(src:find("StartRefresh(\"open\")", 1, true) ~= nil, "opening the window requests the refresh")
		AssertTrue(src:find("refresh.Reprioritise(ActiveKeys())", 1, true) ~= nil, "a list switch moves the active list's prices first")
	end)

	Test("Buy list browse answers: the window's listener hands them to PriceRefresh.Dispatch, and the throttle pump runs the refresh on", function()
		local src = ReadFile("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(src:find("PriceRefresh.Dispatch(items, now)", 1, true) ~= nil, "a browse answer goes to Dispatch first")
		AssertTrue(src:find('Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowse)', 1, true) ~= nil,
			"the update event is listened to")
		AssertTrue(src:find('Agio.Events.On("AH_THROTTLE_READY"', 1, true) ~= nil, "the throttle ready event pumps the run")
		AssertTrue(src:find("refresh.Pump()", 1, true) ~= nil, "and pumps it")
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(view:find("PriceRefresh.Dispatch(", 1, true) ~= nil, "the Buy tab's browse answer is dispatched the same way")
	end)

	
	Test("Buy list row click: the window hands the item to AHFrame.ShowBuyItem, which selects it through the Buy view's item selection", function()
		local frame = Agio.UI.AHFrame
		AssertTrue(frame ~= nil, "the Auction House frame module is loaded")
		local ahText = ReadFile("Agio_AH/UI/AHFrame.lua")
		AssertTrue(ahText:find("AHFrame.ShowBuyItem = function(itemID, source)", 1, true) ~= nil, "the bridge is defined")
		AssertTrue(ahText:find('SelectTab("buy")', 1, true) ~= nil, "the bridge switches to the Buy tab when needed")
		AssertTrue(ahText:find("return buyView:SelectItemById(itemID, source)", 1, true) ~= nil, "and selects the item in the Buy view")
		AssertTrue(ahText:find("AHFrame.GetBuyItemId = function()", 1, true) ~= nil, "the current Buy item is readable for the row highlight")
		local viewText = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(viewText:find("function root:SelectItemById(id, source)", 1, true) ~= nil, "the Buy view selects by id")
		AssertTrue(viewText:find("SelectItem(item, false, source)", 1, true) ~= nil, "through the same SelectItem as the item list's click")
		AssertTrue(viewText:find('Agio.Events.Emit("AH_BUY_SELECTION_CHANGED"', 1, true) ~= nil, "and tells the lists of its selection")
		local qbText = ReadFile("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(qbText:find('AH.ShowBuyItem(id, "lists")', 1, true) ~= nil, "the row click calls the bridge with the item id, from the lists")
		AssertEq(qbText:find("BuyCoordinator", 1, true), nil, "the window no longer buys through the coordinator")
	end)

	Test("Buy list row click, Buy view: SelectItemById selects the item as the Buy tab's list does, and searches its offers", function()
		local saved = _G.CreateFrame
		_G.CreateFrame = function(kind, _, parent)
			return NewObj(kind, parent)
		end
		local asked = {}
		local realSearch = Agio.AH.Query.SearchItem
		Agio.AH.Query.SearchItem = function(itemKey)
			asked[#asked + 1] = itemKey
			return true
		end
		local ok, err = pcall(function()
			local root = Agio.UI.BuyView.Create(NewObj("Frame", nil), { SetItem = function() end }, function() end)
			AssertEq(root:GetSelectedItem(), nil, "nothing is selected at the start")
			AssertEq(root:SelectItemById(0), false, "an id that is not an item selects nothing")
			AssertEq(#asked, 0, "and sends no search")
			AssertEq(root:SelectItemById(2592), true, "the item is selected by its id")
			local item = root:GetSelectedItem()
			AssertEq(item.id, 2592, "the selected item is the one clicked")
			AssertEq(item.key, "i:2592", "under the key of the item list")
			AssertEq(#asked, 1, "its offers are searched once, as the item list's click does")
			AssertEq(asked[1].itemID, 2592, "for that item")
			root:SelectItemForTests(nil)
			root:Hide()
		end)
		Agio.AH.Query.SearchItem = realSearch
		_G.CreateFrame = saved
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- The cost of an opening (#71): each price text is measured once, and an opening draws the body once
	-- ---------------------------------------------------------------------------
	local Text = Agio.Theme.Text
	local priceOf = {} -- item id -> lowest price (copper) the stub answers; nil: no price yet
	local frameQueue = {} -- the C_Timer callbacks of the stub, run by RunNextFrame
	-- The client's measures are counted where the window asks for them (Text.Measure), so the count holds whichever stub
	-- built the window's frames (the window is built once per session, under the first test file that opens it).
	local measureLog = nil -- while a list: every text the window measures is logged here
	local measureFailAll = false -- while true: the client gives no width (Text.Measure answers its fallback)

	local function RunNextFrame()
		local pending = frameQueue
		frameQueue = {}
		for i = 1, #pending do
			pending[i]()
		end
	end

	--- A list of 100 items: 10 on the root, 30 in the group "Lino" and 60 in "Seda" (both open until a test collapses one).
	--- Prices repeat over seven values; item 3 has no price yet and item 5 is worth 0 (an empty text).
	local function LoteList()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
		local lote = Model.CreateList("Lote")
		local lino = Model.CreateGroup(lote, "Lino", { strict = true })
		local seda = Model.CreateGroup(lote, "Seda", { strict = true })
		for i = 1, 100 do
			local id = 30000 + i
			local target = i <= 10 and lote or (i <= 40 and lino or seda)
			Model.AddItem(target, id)
			if i == 3 then
				priceOf[id] = nil
			elseif i == 5 then
				priceOf[id] = 0
			else
				priceOf[id] = 2500 * ((i % 7) + 1)
			end
		end
		Agio.db.windowLayout.quickList = { activeList = lote.id }
		return lote
	end

	local function Opening(fn)
		local saved = {
			create = _G.CreateFrame, parent = _G.UIParent, timer = _G.C_Timer, ref = Agio.PriceEngine.GetReference,
			entries = PriceRefresh.Entries, send = Agio.AH.Query.SearchItemKeys, house = Agio.AH.GetOpenHouseKey,
		}
		_G.CreateFrame = function(kind, _, parent)
			return NewObj(kind, parent)
		end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil)
		_G.C_Timer = { After = function(_, fn2) frameQueue[#frameQueue + 1] = fn2 end }
		frameQueue = {}
		Agio.PriceEngine.GetReference = function(key, opts)
			local id = tonumber(tostring(key):match("(%d+)"))
			local copper = id and priceOf[id] or nil
			if copper == nil then
				return nil, nil, "none"
			end
			-- The market price is half as high again: every row with a price has a percentage text.
			if type(opts) == "table" and opts.market then
				return math.floor(copper * 1.5), nil, "typical"
			end
			return copper, nil, "lowest"
		end
		Agio.AH.GetOpenHouseKey = function() return "horde" end
		-- The refresh runs for real: its start reports its progress, and its batch waits for an answer that never comes.
		Agio.AH.Query.SearchItemKeys = function() return true end
		PriceRefresh.Entries = function(rows)
			local out = {}
			for i = 1, #rows do
				out[#out + 1] = { key = "i:" .. rows[i].id, id = rows[i].id }
			end
			return out
		end
		local realMeasure = Text.Measure
		Text.Measure = function(fs, fallback)
			local text = fs and fs.GetText and fs:GetText() or nil
			if type(text) == "string" then
				if measureLog then
					measureLog[#measureLog + 1] = text
				end
				if measureFailAll and text ~= "" then
					return fallback
				end
			end
			return realMeasure(fs, fallback)
		end
		local ok, err = pcall(fn)
		Text.Measure = realMeasure
		if Quick.IsShown() then
			local w = Quick.WindowForTests()
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
		Agio.PriceFeed.ClearLive("test")
		frameQueue = {}
		measureLog, measureFailAll = nil, false
		_G.CreateFrame, _G.UIParent, _G.C_Timer = saved.create, saved.parent, saved.timer
		Agio.PriceEngine.GetReference = saved.ref
		PriceRefresh.Entries = saved.entries
		Agio.AH.Query.SearchItemKeys = saved.send
		Agio.AH.GetOpenHouseKey = saved.house
		if not ok then
			error(err, 0)
		end
	end

	local function CloseWin(win)
		if win.frame:IsShown() then
			win.frame:Hide()
			Fire(win.frame, "OnHide")
		end
	end

	--- Shows and closes the window once: the widths are dropped, as when a player closes it. A test starts cold this way,
	--- because a draw of a hidden window (WindowForTests) keeps its widths until the window is shown and closed.
	local function Cold(win)
		Quick.Show()
		CloseWin(win)
	end

	--- Opens the window with the client's measures logged, then runs the next frame: the whole opening. Returns the logged
	--- texts (names included) and the number of full draws the opening made.
	local function OpenLogged(win)
		measureLog = {}
		local before = win.counts.render
		Quick.Show()
		RunNextFrame()
		local log = measureLog
		measureLog = nil
		return log, win.counts.render - before
	end

	--- The distinct price and percentage texts of the window's items (all of them, drawn or not).
	local function TextSets(w)
		local prices, pcts = {}, {}
		for i = 1, #w.entries do
			local e = w.entries[i]
			if e.kind == "item" then
				if e.priceText ~= "" then
					prices[e.priceText] = true
				end
				if e.pctText ~= "" then
					pcts[e.pctText] = true
				end
			end
		end
		return prices, pcts
	end

	local function SizeOf(set)
		local n = 0
		for _ in pairs(set) do
			n = n + 1
		end
		return n
	end

	--- How many logged measures hit the texts of `set`, and the most times one of them was measured.
	local function MeasuredOf(log, set)
		local total, most, per = 0, 0, {}
		for i = 1, #log do
			local text = log[i]
			if set[text] then
				total = total + 1
				per[text] = (per[text] or 0) + 1
				if per[text] > most then
					most = per[text]
				end
			end
		end
		return total, most
	end

	--- How many logged measures were of an empty text, and how many of a text with a percentage sign.
	local function EmptyAndPercent(log)
		local empty, percent = 0, 0
		for i = 1, #log do
			if log[i] == "" then
				empty = empty + 1
			end
			if log[i]:find("%", 1, true) then
				percent = percent + 1
			end
		end
		return empty, percent
	end

	local function PriceTextOf(w, id)
		for i = 1, #w.entries do
			local e = w.entries[i]
			if e.kind == "item" and e.id == id then
				return e.priceText
			end
		end
		return nil
	end

	Test("Buy list opening: each price text is measured once (not once per row or per draw), and no percentage is measured", function()
		Opening(function()
			LoteList()
			local win = Quick.WindowForTests()
			Quick.Show()
			-- "Lino" is collapsed by a click on its section: its 30 rows are not drawn, so they are not measured.
			local shown = Quick.WindowForTests()
			local lino = nil
			for i = 1, #shown.sections do
				if shown.sections[i]._node and shown.sections[i]._node.name == "Lino" then
					lino = shown.sections[i]
				end
			end
			AssertTrue(lino ~= nil, "the group's section is in view")
			Fire(lino, "OnClick", lino)
			CloseWin(win)
			local log = OpenLogged(win)
			local prices = TextSets(Quick.WindowForTests())
			local total, most = MeasuredOf(log, prices)
			AssertTrue(total <= SizeOf(prices), "the price texts measured (" .. total .. ") are at most the distinct ones (" .. SizeOf(prices) .. ")")
			AssertEq(most, 1, "and no price text is measured twice")
			local empty, percent = EmptyAndPercent(log)
			AssertEq(percent, 0, "no percentage is measured")
			AssertEq(empty, 0, "an empty text costs no client call")
		end)
	end)

	Test("Buy list opening: one full draw per opening when the box keeps its size in the next frame; a size change draws once more", function()
		Opening(function()
			LoteList()
			local win = Quick.WindowForTests()
			Cold(win)
			-- The box keeps its size: the opening draws once and the next frame draws nothing.
			local before = win.counts.render
			Quick.Show()
			AssertEq(win.counts.render - before, 1, "the opening draws the body once, before the next frame")
			local drawn = win.counts.render
			RunNextFrame()
			AssertEq(win.counts.render - drawn, 0, "the next frame draws nothing when the box keeps its size")
			CloseWin(win)
			-- The box gets another width after the opening, before the next frame: that frame draws once, and no more after it.
			local again = win.counts.render
			Quick.Show()
			AssertEq(win.counts.render - again, 1, "the second opening draws the body once")
			local shown = win.counts.render
			win.frame:SetWidth(win.frame:GetWidth() + 40)
			RunNextFrame()
			AssertEq(win.counts.render - shown, 1, "the next frame draws again for the box of another width")
			RunNextFrame()
			AssertEq(win.counts.render - shown, 1, "and not again after that")
		end)
	end)

	Test("Buy list opening: reopening draws once and measures each price text again, the widths are dropped when the window hides", function()
		Opening(function()
			LoteList()
			local win = Quick.WindowForTests()
			Cold(win)
			local firstLog, firstDraws = OpenLogged(win)
			AssertEq(firstDraws, 1, "the first opening draws the body once")
			local prices = TextSets(Quick.WindowForTests())
			CloseWin(win)
			local secondLog, secondDraws = OpenLogged(win)
			AssertEq(secondDraws, 1, "the reopening draws the body once")
			local total, most = MeasuredOf(secondLog, prices)
			AssertEq(total, SizeOf(prices), "every distinct price text is measured again on the reopening")
			AssertEq(most, 1, "each once")
			AssertEq(MeasuredOf(firstLog, prices), SizeOf(prices), "the first opening measured each one too")
		end)
	end)

	Test("Buy list opening: after a text size change each price text is measured again once, and the column fits the widest one", function()
		Opening(function()
			LoteList()
			local win = Quick.WindowForTests()
			Cold(win)
			OpenLogged(win)
			local prices = TextSets(Quick.WindowForTests())
			local saved = Agio.Config.Get("uiFontOffset") or 1
			local ok, err = pcall(function()
				-- One change of the text size, as the configuration makes it: it repaints and lays out the texts once.
				measureLog = {}
				Agio.Config.Set("uiFontOffset", 3)
				local log = measureLog
				measureLog = nil
				local total, most = MeasuredOf(log, prices)
				AssertEq(total, SizeOf(prices), "every distinct price text is measured again at the new size")
				AssertEq(most, 1, "each once, not once per row")
				local widest = 0
				for text in pairs(prices) do
					widest = math.max(widest, math.ceil(#text * CHAR_W * Scale()))
				end
				AssertTrue(Quick.Grid().priceW >= widest, "the price column is at least as wide as the widest price at the new size")
			end)
			measureLog = nil
			Agio.Config.Set("uiFontOffset", saved)
			Text.Refresh()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Buy list opening: a new, wider price widens the column, and only that new text is measured", function()
		Opening(function()
			LoteList()
			local win = Quick.WindowForTests()
			Cold(win)
			OpenLogged(win)
			local before = Quick.Grid().priceW
			local drawsBefore = win.counts.render
			measureLog = {}
			-- Three pieces (gold, silver, copper): a text wider than the widest of the list's prices.
			Agio.PriceFeed.Publish({ ["i:30001"] = 1234567 }, "test")
			Agio.PriceFeed.FlushForTests()
			local log = measureLog
			measureLog = nil
			local draws = win.counts.render - drawsBefore
			local now = Quick.WindowForTests()
			local prices = TextSets(now)
			AssertEq(draws, 1, "the new price draws the body once")
			local total = MeasuredOf(log, prices)
			AssertEq(total, 1, "only the new price text is measured; the others come from the cache")
			AssertTrue(Quick.Grid().priceW > before, "the column is wider for the wider price")
			local newText = PriceTextOf(now, 30001)
			AssertTrue(newText ~= nil and newText ~= "", "the item shows the new price")
			AssertTrue(Quick.Grid().priceW >= math.ceil(#newText * CHAR_W * Scale()), "and the column fits the new text")
		end)
	end)

	Test("Buy list opening: a width the client did not give is never kept, so the next draw measures again", function()
		Opening(function()
			local lote = LoteList()
			local win = Quick.WindowForTests()
			Cold(win)
			measureFailAll = true
			local _, failDraws = OpenLogged(win)
			AssertEq(failDraws, 1, "the opening draws with no width from the client")
			AssertEq(Quick.Grid().priceW, 44, "the price column keeps its minimum: no fallback is stored as a width")
			local prices = TextSets(Quick.WindowForTests())
			measureFailAll = false
			measureLog = {}
			AssertTrue(Quick.SetActiveList(lote.id), "the list is drawn again")
			local log = measureLog
			measureLog = nil
			local total, most = MeasuredOf(log, prices)
			AssertEq(total, SizeOf(prices), "the texts the client did not measure are measured now")
			AssertEq(most, 1, "each once")
			AssertTrue(Quick.Grid().priceW > 44, "and the column takes the widest of them")
			measureLog = {}
			Quick.SetActiveList(lote.id)
			local again = measureLog
			measureLog = nil
			AssertEq(MeasuredOf(again, prices), 0, "a known width is kept: the next draw measures no price text")
		end)
	end)
end
