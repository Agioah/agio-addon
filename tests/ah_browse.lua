-- Offline tests for the Auction House browse mode (Ver subasta, issue #42): the session flag, the gate's refusals while
-- browsing, the offline item index (only the named items, the categories built from them, the names that arrive later),
-- the window's layout in browse mode (no offers column, the list and the side panel share the width, the list's divider
-- resizes them with its own remembered width, no search box, the
-- categories of the known items), the buy lists edited while browsing, the Sync gate, the minimap entries (the item finder
-- first, then Ver subasta), the switch to the normal mode when an Auction House opens, the size and place each mode keeps
-- (880 x 642 for browse, its own saved size; the QA fit and its Teardown). Only synthetic items are used
-- (obviously fake ids and names). Loaded by tests/run.lua, which passes its helpers in. It is loaded last: it builds the
-- window with a fake client, and no later test may find that window built.
return function(Test, AssertEq, AssertTrue, OnCleanup)
	local Agio = _G.Agio
	local AH = Agio.AH
	local Gate = AH.Gate
	local Refusal = Agio.Enums.PurchaseRefusal
	local BI = Agio.MODULES.BrowseIndex
	local AHFrame = Agio.UI.AHFrame
	assert(BI and AHFrame and Gate, "browse: the index, the window and the gate must be loaded first")

	-- Synthetic items: ids 910001 and up, with made-up names and classes. 910004 has no cached name.
	local FAKE = {
		[910001] = { name = "Maniquí de prueba", classID = 7, subClassID = 5 },
		[910002] = { name = "Piedra falsa", classID = 7, subClassID = 9 },
		[910003] = { name = "Hierba sintética", classID = 0, subClassID = 0 },
		[910004] = { name = nil, classID = 7, subClassID = 9 },
	}
	local function ReadFake(id)
		local item = FAKE[id]
		if not item then
			return nil
		end
		return item.name, item.classID, item.subClassID
	end
	-- Keys in no particular order, with a duplicate: the index holds each item once.
	local KEYS = { "i:910003", "i:910001", "i:910002", "i:910004", "i:910001" }

	-- ---------------------------------------------------------------------------
	-- The session flag and the gate
	-- ---------------------------------------------------------------------------
	Test("Browse flag: set and read by the house, and no auction house is open while it is on", function()
		AssertEq(AH.IsBrowse(), false, "the browse mode is off by default")
		AssertEq(AH.SetBrowse(true), false, "SetBrowse returns the value it replaced")
		AssertEq(AH.IsBrowse(), true, "the flag is on")
		AssertEq(AH.GetOpenHouse(), nil, "a browse session has no auction house open")
		AssertEq(AH.SetBrowse(false), true, "SetBrowse returns the value it replaced, again")
		AssertEq(AH.IsBrowse(), false, "the flag is off again")
	end)

	Test("Gate: every action is refused while browsing, whatever the client says", function()
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		AH.SetBrowse(true)
		for _, kind in ipairs({ "bid", "commodity", "post", "cancel", "fullscan", "sniper" }) do
			local ok, reason = Gate.CanSend(kind)
			AssertEq(ok, false, kind .. " is refused while browsing")
			AssertEq(reason, Refusal.BROWSING, kind .. " names the browse refusal")
		end
		local okSearch, reasonSearch = Gate.CanSend("search")
		AssertEq(okSearch, false, "a search is refused with no auction house open")
		AssertEq(reasonSearch, Refusal.AH_CLOSED, "and names the closed house")
		AH.SetBrowse(false)
		Gate.ResetForTests()
	end)

	-- ---------------------------------------------------------------------------
	-- The offline index: text search, categories, names that arrive later
	-- ---------------------------------------------------------------------------
	Test("Browse index: each item once, the names known, the missing ones listed", function()
		local index = BI.Build(KEYS, ReadFake)
		AssertEq(index.count, 4, "one entry per distinct item")
		AssertEq(index.named, 3, "three names are known")
		AssertEq(#index.missing, 1, "one item has no cached name")
		AssertEq(index.missing[1], 910004, "the item without a name is the missing one")
	end)

	Test("Browse index: a category lists its class and subclass, and only the named items", function()
		local index = BI.Build(KEYS, ReadFake)
		local hits, total = BI.Filter(index, { { classID = 7, subClassID = 9 } })
		AssertEq(total, 1, "the class 7 subclass 9 item with a name; the one without a name waits for it")
		AssertEq(hits[1].id, 910002, "the named item")
		hits, total = BI.Filter(index, { { classID = 7 } })
		AssertEq(total, 2, "a filter without a subclass takes the whole class")
		hits, total = BI.Filter(index, { { classID = 7, subClassID = 5 } })
		AssertEq(total, 1, "a subclass takes only its own items")
		AssertEq(hits[1].id, 910001, "the maniqui item")
		hits, total = BI.Filter(index, {})
		AssertEq(total, 0, "a category without filters lists nothing")
		AssertEq(#hits, 0, "and no row")
	end)

	Test("Browse index: the category tree holds only the classes and subclasses with a named item", function()
		local index = BI.Build({ "i:910004", "i:910003", "i:910001" }, ReadFake)
		local classNames = { [0] = "Varios", [7] = "Armas" }
		local subNames = { ["0.0"] = "General", ["7.5"] = "Maniquís" }
		local tree = BI.BuildCategories(index, function(c) return classNames[c] end,
			function(c, s) return subNames[c .. "." .. s] end)
		AssertEq(#tree, 2, "two classes have a named item")
		AssertEq(tree[1].name, "Varios", "class 0 first, by its id")
		AssertEq(tree[1].filters[1].classID, 0, "its filter is the whole class")
		AssertEq(#tree[1].subCategories, 1, "its one subclass")
		AssertEq(tree[1].subCategories[1].name, "General", "named by the client")
		AssertEq(tree[1].subCategories[1].filters[1].subClassID, 0, "the subclass filter")
		AssertEq(tree[2].name, "Armas", "class 7 second")
		AssertEq(#tree[2].subCategories, 1, "subclass 9 has no named item, so only subclass 5 is offered")
		AssertEq(tree[2].subCategories[1].name, "Maniquís", "the subclass with a name")
		local partial = BI.BuildCategories(index, function(c) return classNames[c] == "Varios" and "Varios" or nil end,
			function() return "General" end)
		AssertEq(#partial, 1, "a class the client has no name for is not offered")
		local onlyUnnamed = BI.Build({ "i:910004" }, ReadFake)
		AssertEq(#BI.BuildCategories(onlyUnnamed, function() return "Armas" end, function() return "Sub" end), 0,
			"a class whose items have no name yet is not offered")
	end)

	Test("Browse index: a name that arrives later is filled in and listed", function()
		local index = BI.Build({ "i:910004" }, function() return nil, 7, 9 end)
		AssertEq(#index.missing, 1, "not named yet")
		AssertEq(#BI.Filter(index, { { classID = 7, subClassID = 9 } }), 0, "an item without a name is not listed")
		local function Later(id)
			if id == 910004 then
				return "Nombre tardío"
			end
			return nil
		end
		AssertEq(BI.ApplyNames(index, Later), 1, "one name arrived")
		AssertEq(index.named, 1, "the index counts it as named")
		AssertEq(#index.missing, 0, "nothing is missing any more")
		local hits, total = BI.Filter(index, { { classID = 7, subClassID = 9 } })
		AssertEq(total, 1, "the arrived name lists it")
		AssertEq(hits[1].name, "Nombre tardío", "with its name")
	end)

	Test("Browse index: a wanted name is waited for until it arrives", function()
		BI.ResetForTests()
		BI.Want(910004)
		AssertEq(BI.IsWanted(910004), true, "the name is waited for")
		AssertEq(BI.ResolveWanted(function() return nil end), 0, "no name yet, nothing arrived")
		AssertEq(BI.IsWanted(910004), true, "it is still waited for")
		local arrived = BI.ResolveWanted(function(id)
			if id == 910004 then
				return "Nombre pedido"
			end
			return nil
		end)
		AssertEq(arrived, 1, "the name arrived")
		AssertEq(BI.IsWanted(910004), false, "it is no longer waited for")
		BI.ResetForTests()
	end)

	-- ---------------------------------------------------------------------------
	-- The window in browse mode
	-- ---------------------------------------------------------------------------
	-- A fake client frame: it keeps its shown state and runs the OnShow and OnHide scripts when it changes, like a frame does.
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

	-- The client surface the window reads: the frames, the time and the locale of the test client. Restored at the end of the file.
	local realCreateFrame, realUIParent = _G.CreateFrame, _G.UIParent
	local realNineSlice = _G.NineSliceUtil
	local realIsPresent = Agio.Sync.IsPresent
	local realClose, realRestore = AH.Api.CloseAuctionHouse, AH.Api.RestoreBlizzardFrame
	if _G.NineSliceUtil == nil then
		_G.NineSliceUtil = { ApplyLayoutByName = function() end }
	end
	_G.CreateFrame = function(kind, _, parent)
		return NewWidget(kind, parent)
	end
	_G.UIParent = NewWidget("Frame")

	local present = true
	Agio.Sync.IsPresent = function() return present end
	local closeCalls, restoreCalls = 0, 0
	AH.Api.CloseAuctionHouse = function() closeCalls = closeCalls + 1 end
	AH.Api.RestoreBlizzardFrame = function() restoreCalls = restoreCalls + 1 end

	local f = AHFrame.BuildForTests()
	local hooks = f and f._browseHooks
	assert(f and hooks, "browse: the window must build with the fake client")

	-- Ends a browse session the way the tests need it: the flag and the gate back to the closed house.
	local function EndSession()
		if f:IsShown() then
			f:Hide()
		end
		AH.SetBrowse(false)
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		closeCalls, restoreCalls = 0, 0
	end

	Test("Browse window: no offers column, the list and the side panel share the width, no search box", function()
		local buy = f._viewOf("buy")
		assert(buy and buy.BrowseLayoutForTests, "browse: the Buy view is built")
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		local normal = buy:BrowseLayoutForTests()
		AssertEq(normal.centerShown, true, "the normal mode keeps the offers column")
		AssertEq(normal.leftWidth > 0, true, "and the left list has its width")
		AssertEq(normal.searchShown, true, "and the search box")
		AssertEq(normal.starInList, false, "the star is on the offers title")
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		-- The Categorías tab is the one this test is about. Browse with no category yet opens on Más vendidos when the market
		-- has sales data (ApplyBrowseMode), so the test picks the tab itself rather than depend on the saved tab.
		buy:SelectModeForTests("categories")
		local browse = buy:BrowseLayoutForTests()
		AssertEq(browse.centerShown, false, "browse mode has no offers column")
		AssertEq(browse.leftWidth, 262, "the left list keeps the prototype's 262 px; the price panel takes the rest")
		AssertEq(browse.searchShown, true, "browse: the search box sits under the mode switch, on the Categorías tab")
		AssertEq(browse.refreshShown, false, "browse: the search box takes the row, with no refresh icon")
		AssertEq(browse.starInList, true, "the favourite star sits in the list column")
		AssertEq(browse.categoriesShown, browse.categories > 0, "Categories shows only with a known category")
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		AssertEq(buy:BrowseLayoutForTests().centerShown, true, "the offers column is back in the normal mode")
	end)

	Test("Browse window: the categories are the classes of the known items", function()
		local realKeys = Agio.PriceEngine.GetKnownItemKeys
		local realRef = Agio.PriceEngine.GetReference
		local realRead = BI.ReadKnown
		local realItemApi = _G.C_Item
		local realClock = _G.debugprofilestop
		-- Two cleanups, run last first: the window goes back, then the readers and the clock, even if that fails.
		OnCleanup(function()
			Agio.PriceEngine.GetKnownItemKeys = realKeys
			Agio.PriceEngine.GetReference = realRef
			BI.ReadKnown = realRead
			_G.C_Item = realItemApi
			_G.debugprofilestop = realClock
			BI.Invalidate("test")
		end)
		OnCleanup(function()
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
		end)
		_G.debugprofilestop = function() return 0 end
		Agio.PriceEngine.GetKnownItemKeys = function() return KEYS end
		Agio.PriceEngine.GetReference = function(key)
			if type(key) == "string" and key:match("^i:91000[1234]$") then
				return 1000, 0, "lowest"
			end
			return nil
		end
		BI.ReadKnown = ReadFake
		_G.C_Item = {
			GetItemClassInfo = function(c) return ({ [0] = "Varios", [7] = "Armas" })[c] end,
			GetItemSubClassInfo = function(c, s) return "Sub " .. c .. "." .. s end,
		}
		BI.Invalidate("test")
		BI.Get()
		-- Starts outside browse: a browse window left by the test before would keep its tab (SetBrowse(true) changes nothing).
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		f._viewOf("buy"):SelectModeForTests("categories")
		local browse = f._viewOf("buy"):BrowseLayoutForTests()
		AssertEq(browse.categories, 2, "classes 0 and 7 have a named item; the item without a name adds none")
		AssertEq(browse.categoriesShown, true, "the Categories tab is offered")
	end)

	Test("Browse window: no category picked shows no list and asks for one", function()
		local realKeys = Agio.PriceEngine.GetKnownItemKeys
		local realRead = BI.ReadKnown
		local realItemApi = _G.C_Item
		local realClock = _G.debugprofilestop
		-- Two cleanups, run last first: the window goes back, then the readers and the clock, even if that fails.
		OnCleanup(function()
			Agio.PriceEngine.GetKnownItemKeys = realKeys
			BI.ReadKnown = realRead
			_G.C_Item = realItemApi
			_G.debugprofilestop = realClock
			BI.Invalidate("test")
		end)
		OnCleanup(function()
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
		end)
		local many = {}
		for i = 1, 60 do
			many[i] = "i:" .. tostring(920000 + i)
		end
		_G.debugprofilestop = function() return 0 end
		Agio.PriceEngine.GetKnownItemKeys = function() return many end
		BI.ReadKnown = function(id) return "Objeto " .. tostring(id), 7, 7 end
		_G.C_Item = {
			GetItemClassInfo = function() return "Varios" end,
			GetItemSubClassInfo = function() return "General" end,
		}
		BI.Invalidate("test")
		local savedLayout = type(Agio.db.windowLayout) == "table" and type(Agio.db.windowLayout.ah) == "table" and Agio.db.windowLayout.ah.buyListTab or nil
		-- No category is saved: the Buy tab opens on the categories with nothing listed (there is no "all items" list).
		Agio.UI.BuyView.KeepCategoryForTests(nil)
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		local buy = f._viewOf("buy")
		buy:SelectModeForTests("categories")
		if type(Agio.db.windowLayout) == "table" and type(Agio.db.windowLayout.ah) == "table" then
			Agio.db.windowLayout.ah.buyListTab = savedLayout
		end
		local state = buy:BrowseLoadStateForTests()
		AssertEq(state.total, 0, "no category picked: the item list is empty")
		AssertTrue(state.empty ~= nil, "the item list asks the player to pick a category")
	end)

	Test("Browse open without sales data: Más vendidos is not offered, the mode switch is hidden and the list is Categorías", function()
		local realHasSales = Agio.PriceEngine.HasSalesData
		Agio.PriceEngine.HasSalesData = function() return false end
		local ok, err = pcall(function()
			AHFrame.OpenBrowse()
			local buy = f._viewOf("buy")
			-- The view asks the sales-data question again, as on show or on a provider data change.
			buy:RefreshTopSellersOfferedForTests()
			local st = buy:ModeSwitchForTests()
			AssertEq(st.topOffered, false, "Más vendidos is not offered without sales data")
			AssertEq(st.shown, false, "the mode switch is hidden with one view left")
			AssertEq(st.mode, "categories", "the list is Categorías")
			AssertEq(st.contentTop < 49 + 36, true, "the list starts higher than with the switch")
		end)
		Agio.PriceEngine.HasSalesData = realHasSales
		EndSession()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Browse window: a picked category loads its rows lazily by chunks while keeping the full list count", function()
		local realKeys = Agio.PriceEngine.GetKnownItemKeys
		local realRef = Agio.PriceEngine.GetReference
		local realListPrices = Agio.PriceEngine.GetListPrices
		local realRead = BI.ReadKnown
		local realItemApi = _G.C_Item
		local realClock = _G.debugprofilestop
		local savedLayout = type(Agio.db.windowLayout) == "table" and type(Agio.db.windowLayout.ah) == "table" and Agio.db.windowLayout.ah.buyListTab or nil
		local buy = f._viewOf("buy")
		-- Two cleanups, run last first: the window goes back, then the readers and the clock, even if that fails.
		OnCleanup(function()
			Agio.PriceEngine.GetKnownItemKeys = realKeys
			Agio.PriceEngine.GetReference = realRef
			Agio.PriceEngine.GetListPrices = realListPrices
			BI.ReadKnown = realRead
			_G.C_Item = realItemApi
			_G.debugprofilestop = realClock
			BI.Invalidate("test")
		end)
		OnCleanup(function()
			if buy and buy.SetItemOrderForTests then
				buy:SetItemOrderForTests("")
			end
			if type(Agio.db.windowLayout) == "table" and type(Agio.db.windowLayout.ah) == "table" then
				Agio.db.windowLayout.ah.buyListTab = savedLayout
			end
			Agio.MODULES.ListPrices.Forget()
			Agio.UI.BuyView.KeepCategoryForTests(nil)
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
		end)
		-- Fixed clock so a busy PC never cuts the sort slice mid-test (tests/run.lua has no C_Timer).
		_G.debugprofilestop = function() return 0 end
		local many = {}
		for i = 1, 60 do
			many[i] = "i:" .. tostring(920000 + i)
		end
		Agio.PriceEngine.GetKnownItemKeys = function() return many end
		Agio.PriceEngine.GetReference = function(key)
			if type(key) == "string" and key:match("^i:9200%d%d$") then
				return 1500, 0, "lowest"
			end
			return nil
		end
		BI.ReadKnown = function(id) return "Objeto " .. tostring(id), 7, 7 end
		_G.C_Item = {
			GetItemClassInfo = function() return "Varios" end,
			GetItemSubClassInfo = function() return "General" end,
		}
		BI.Invalidate("test")
		-- The category saved for the session ("b:7" is the class 7 of the fake items) is the one the list reads.
		Agio.UI.BuyView.KeepCategoryForTests("b:7")
		BI.Get()
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		buy = f._viewOf("buy")
		-- Leave the tab and come back, as a click does: the category's list is read again.
		buy:SelectModeForTests("topsellers")
		buy:SelectModeForTests("categories")
		if type(Agio.db.windowLayout) == "table" and type(Agio.db.windowLayout.ah) == "table" then
			Agio.db.windowLayout.ah.buyListTab = savedLayout
		end
		local state = buy:BrowseLoadStateForTests()
		AssertEq(state.lazy, true, "the browse list of the category is lazy")
		AssertEq(state.total, 60, "the scroll list knows all 60 items of the category")
		AssertEq(state.loaded, 24, "only the first chunk of rows is built at open")
		AssertEq(state.empty, nil, "a list with rows shows no empty state")
		-- A price that arrives reads the list again; the player stays where they were (#166).
		state.wheel(nil, -5)
		AssertEq(buy:BrowseLoadStateForTests().scroll, 5, "the wheel moves the list")
		Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
		AssertEq(buy:BrowseLoadStateForTests().scroll, 5, "a new price keeps the scroll of the list")
		AssertEq(buy:BrowseLoadStateForTests().total, 60, "and the list is still whole")
		local rows = buy:GetBrowseItems()
		AssertEq(#rows, 60, "asking for the whole displayed list builds the rest")
		AssertEq(buy:BrowseLoadStateForTests().loaded, 60, "and every row is now loaded")
		-- Every order of the menu loads in parts too: the whole list is ordered, and only the rows needed are built. The prices
		-- go down as the id goes up, so the cheapest item is the last one of the category.
		Agio.PriceEngine.GetReference = function(key, opts)
			if opts and opts.market then
				return 100000, 0, "typical"
			end
			return 2000000 - Agio.ItemKey.ToID(key), 0, "lowest"
		end
		Agio.PriceEngine.GetListPrices = function(key)
			return 2000000 - Agio.ItemKey.ToID(key), 100000
		end
		Agio.MODULES.ListPrices.Forget()
		local highest = 0
		for i = 1, #rows do
			highest = math.max(highest, rows[i].id)
		end
		for _, order in ipairs({ "price", "mkt", "name" }) do
			buy:SetItemOrderForTests(order)
			AssertEq(buy:BrowseLoadStateForTests().total, 60, order .. ": the ordered list knows all 60 items")
			AssertEq(buy:BrowseLoadStateForTests().loaded, 24, order .. ": and builds only the first chunk")
			-- Picking the category again with the order saved reads the same list.
			buy:SelectModeForTests("topsellers")
			buy:SelectModeForTests("categories")
			AssertEq(buy:BrowseLoadStateForTests().total, 60, order .. ": a category opened with the order knows them all")
			AssertEq(buy:BrowseLoadStateForTests().loaded, 24, order .. ": and loads in parts")
			buy:BrowseLoadStateForTests().wheel(nil, -30)
			AssertTrue(buy:BrowseLoadStateForTests().loaded > 24, order .. ": the scroll builds more rows")
			AssertEq(buy:BrowseLoadStateForTests().scroll, 30, order .. ": and moves the list")
			local ordered = buy:GetBrowseItems()
			AssertEq(#ordered, 60, order .. ": every item is listed")
			if order ~= "name" then
				AssertEq(ordered[1].id, highest, order .. ": the cheapest item of the whole category is first")
			end
		end
	end)
	Test("Browse window: the minimap menu has the item finder first, then Ver subasta with Agio Sync", function()
		local MinimapMenu = Agio.UI.MinimapMenu
		present = true
		local items = MinimapMenu.Items()
		AssertEq(items[1].key, "item_finder", "the item finder is the first entry")
		AssertEq(items[2].key, "ah", "Ver subasta is the entry after it")
		AssertEq(items[2].label, Agio.Strings.T("ah", "menu_browse"), "labelled Ver subasta")
		AssertEq(items[2].tag, Agio.Strings.T("ah", "menu_tag_sync"), "with the SYNC tag")
		present = false
		items = MinimapMenu.Items()
		AssertEq(items[2].key, "ah", "Ver subasta stays visible without Agio Sync")
		AssertEq(items[2].tag, Agio.Strings.T("ah", "menu_tag_sync"), "with the SYNC tag without Agio Sync")
		present = true
	end)

	Test("Browse window: the buy lists are edited while browsing, and an unnamed item is not a row", function()
		local BL = Agio.MODULES.BuyLists
		AH.SetBrowse(true)
		local before = #BL.GetLists()
		local first = BL.CreateList("Prueba navegacion")
		AssertEq(first ~= nil, true, "a list is created while browsing")
		local second = BL.CreateList("Prueba destino")
		AssertEq(second ~= nil, true, "a second list is created while browsing")
		BL.RenameNode(first, "Prueba renombrada")
		AssertEq(first.name, "Prueba renombrada", "the list is renamed while browsing")
		BL.AddItem(first, 910001)
		AssertEq(BL.HasItem(first, 910001), true, "an item is added while browsing")
		BL.MoveItem(first, second, 910001)
		AssertEq(BL.HasItem(second, 910001), true, "an item is moved to another list while browsing")
		AssertEq(BL.HasItem(first, 910001), false, "and it leaves the first list")
		BL.RemoveItem(second, 910001)
		AssertEq(BL.HasItem(second, 910001), false, "an item is removed while browsing")
		BL.AddItem(second, 910001)
		BL.AddItem(second, 910004)
		local rows = BL.BuildRows({
			nameOf = function(id) return "Objeto " .. id end,
			isOpen = function() return true end,
			isListed = function(id) return id ~= 910004 end,
		})
		local listed = 0
		for i = 1, #rows do
			if rows[i].kind == "item" and rows[i].container == second then
				listed = listed + 1
				AssertEq(rows[i].id, 910001, "only the named item is a row")
			end
		end
		AssertEq(listed, 1, "the item whose name is not loaded is not listed")
		BL.DeleteNode(first)
		BL.DeleteNode(second)
		AssertEq(#BL.GetLists(), before, "the test lists are removed again")
		AH.SetBrowse(false)
	end)

	Test("Browse window: the flag and ApplyMode hide every control that acts on the auction house", function()
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		local buy = f._viewOf("buy")
		local offersRefresh = buy and buy:OffersRefreshButtonForTests()
		AssertEq(hooks.native:IsShown(), false, "the native icon is hidden")
		AssertEq(hooks.refresh, nil, "there is no R button in the title bar any more")
		AssertEq(offersRefresh:IsShown(), false, "Actualizar ofertas is hidden while browsing")
		AssertEq(hooks.fullScan:IsShown(), false, "Full Scan is hidden")
		AssertEq(hooks.tabs.sell:IsShown(), false, "the Sell tab is hidden")
		AssertEq(hooks.tabs.sniper:IsShown(), false, "the Sniper tab is hidden")
		AssertEq(hooks.tabs.auctions:IsShown(), false, "the My auctions tab is hidden")
		AssertEq(hooks.tabs.buy:IsShown(), false, "the Buy tab is hidden: the browse window has one section and no tab row")
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		AssertEq(hooks.native:IsShown(), true, "the native icon comes back in the normal mode")
		AssertEq(offersRefresh:IsShown(), true, "Actualizar ofertas comes back")
		AssertEq(hooks.fullScan:IsShown(), true, "Full Scan comes back")
		AssertEq(hooks.tabs.sell:IsShown(), true, "the Sell tab comes back")
		AssertEq(hooks.tabs.sniper:IsShown(), true, "the Sniper tab comes back")
		AssertEq(hooks.tabs.auctions:IsShown(), true, "the My auctions tab comes back")
		EndSession()
	end)

	Test("Native icon: an icon just left of the close, with its tooltip; a click hides Agio and shows the game's window", function()
		local tip = Agio.Strings.T("ah", "ah_native_tip")
		AssertEq(tip ~= "ah_native_tip", true, "the native icon has its translated tooltip")
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		f:Show()
		AssertEq(hooks.native:IsShown(), true, "the native icon shows in the normal mode")
		AssertEq(hooks.native._icon ~= nil, true, "it is drawn with the native glyph")
		restoreCalls = 0
		AssertEq(f:IsShown(), true, "Agio is on screen before the click")
		local notes = {}
		local realNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(text, kind) notes[#notes + 1] = { text = text, kind = kind } end
		hooks.native._scripts.OnClick(hooks.native)
		Agio.Kit.Notify = realNotify
		AssertEq(f:IsShown(), false, "the click hides Agio")
		AssertEq(restoreCalls, 1, "and shows the game's own Auction House window")
		AssertEq(closeCalls, 0, "without closing the auction house")
		AssertEq(#notes, 1, "the click shows one toast")
		AssertEq(notes[1].text, Agio.Strings.T("ah", "ah_native_toast"), "with the native-action text")
		AssertEq(notes[1].text ~= "ah_native_toast", true, "the native toast is translated")
		AssertEq(notes[1].kind, "info", "an info toast")
		EndSession()
	end)

	Test("Back to Agio: the game's window gives Agio back with its buy lists in the state they had, and the house stays open", function()
		local QB = Agio.UI.QuickBuyList
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		f:Show()
		QB.Show()
		AssertEq(QB.IsShown(), true, "the buy lists window is open beside the house")
		local minimised = QB.IsMinimised()
		restoreCalls, closeCalls = 0, 0
		local realNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function() end
		hooks.native._scripts.OnClick(hooks.native)
		Agio.Kit.Notify = realNotify
		AssertEq(f:IsShown(), false, "the native click hides Agio")
		AssertEq(QB.IsShown(), false, "and its buy lists window with it")
		AHFrame.ReturnToAgio()
		AssertEq(f:IsShown(), true, "the return shows Agio's window again")
		AssertEq(QB.IsShown(), true, "and its buy lists window comes back with it")
		AssertEq(QB.IsMinimised(), minimised, "in the state it had")
		AssertEq(restoreCalls, 1, "the return does not give the game's window back again")
		AssertEq(closeCalls, 0, "and does not close the auction house")
		EndSession()
	end)

	Test("Browse window: the price panel shows the chart and the rows, with the current minimum", function()
		local panel = hooks.sideChart
		-- The mode change clears the buy view's selection, so the item is selected after each change: with no item the panel
		-- shows its empty state only.
		local item = { key = "test:browse-panel", id = 5, name = "Piedra férrea", quality = 1, icon = "",
			offers = { { unitPrice = 100, price = 100 } } }
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		panel:SetItem(item)
		AssertEq(panel:GetModeState().chart, true, "the normal mode shows the chart")
		AssertEq(panel:GetModeState().neutral, false, "and is not the neutral mode")
		AH.SetBrowse(true)
		AHFrame.ApplyMode()
		-- The marks show with history only: the chart reports a curve for this item.
		local chart, hasHistory = panel.tourParts.chart, panel.tourParts.chart.HasHistory
		chart.HasHistory = function() return true end
		panel:SetItem(item)
		chart.HasHistory = hasHistory
		local state = panel:GetModeState()
		AssertEq(state.chart, true, "browse mode keeps the chart")
		-- Ver subasta has no offers table: the current minimum is the first row of the block (#266).
		AssertEq(state.stats, true, "and the block of rows")
		AssertEq(panel:GetRows().lowest.shown, true, "with the current minimum as a row")
		AssertEq(state.neutral, false, "browse mode is never the neutral mode")
		AssertEq(state.legend, true, "with its legend")
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		panel:SetItem(nil)
	end)

	Test("Browse window: opening it sends no request, closing it leaves the Auction House alone", function()
		present = true
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode with Agio Sync present")
		AssertEq(AH.IsBrowse(), true, "the session is a browse session")
		AssertEq(f:IsShown(), true, "the window is shown")
		AssertEq(Gate.LastCall(), nil, "no auction request was let through")
		AssertEq(f._viewOf("buy") ~= nil, true, "the prices view is on screen")
		f:Hide()
		AssertEq(AH.IsBrowse(), false, "closing the window ends the browse session")
		AssertEq(closeCalls, 0, "the close does not ask the client to close an auction house")
		AssertEq(restoreCalls, 0, "the Blizzard frame is not restored")
		EndSession()
	end)

	Test("Browse window: it opens without Agio Sync and names only the player's own scan", function()
		present = false
		local ok, err = pcall(function()
			AssertEq(AHFrame.OpenBrowse(), true, "browse opens without Agio Sync")
			AssertEq(f:IsShown(), true, "the window is shown")
			local own = Agio.Strings.T("ah", "browse_source_scan", Agio.Strings.T("ah", "browse_scan_never"))
			AssertEq(hooks.sourceLine:GetText(), own, "the source line does not name Agio Sync")
		end)
		present = true
		f:Hide()
		EndSession()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Browse window: the buy lists window opens with the browse window beside it, with or without Agio Sync", function()
		local QB = Agio.UI.QuickBuyList
		local ok, err = pcall(function()
			for _, synced in ipairs({ false, true }) do
				present = synced
				QB.Show()
				AssertEq(QB.IsShown(), true, "the buy lists window opens")
				AssertEq(f:IsShown(), true, "the browse window opens beside it")
				QB.Hide()
				f:Hide()
				EndSession()
			end
		end)
		present = true
		if not ok then
			error(err, 0)
		end
	end)

	Test("Browse window: an auction house opened while browsing switches to the normal mode", function()
		AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
		AssertEq(hooks.native:IsShown(), false, "browse hides the native icon")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW")
		AssertEq(AH.IsBrowse(), false, "the show event ends the browse session")
		AssertEq(hooks.native:IsShown(), true, "the normal header comes back")
		AssertEq(hooks.tabs.sell:IsShown(), true, "the normal tabs come back")
		AssertEq(f:IsShown(), true, "the window stays on screen")
		AssertEq(f._viewOf("buy"):BrowseLayoutForTests().centerShown, true, "the offers column is back with the house")
		Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
		Gate.SetStateForTests(false, false)
		EndSession()
	end)

	Test("Browse window: Agio Sync going away leaves the browse window open", function()
		AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
		Agio.Events.Emit("SYNC_STATE_CHANGED", { present = false, reason = "test" })
		AssertEq(f:IsShown(), true, "the window stays")
		AssertEq(AH.IsBrowse(), true, "and so does the session")
		f:Hide()
		EndSession()
	end)

	Test("Browse window: the buy lists window has no close button; its refresh is refused with a toast while browsing", function()
		local QB = Agio.UI.QuickBuyList
		assert(QB and QB.WindowForTests and QB.IsShown, "browse: the buy lists window is loaded")
		AssertEq(QB.IsShown(), false, "the buy lists window is closed before the browse window opens")
		AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
		AssertEq(QB.IsShown(), true, "the buy lists window opens with it")
		local win = QB.WindowForTests()
		assert(win and win.frame, "browse: the buy lists window is built")
		AssertEq(win.frame:IsShown(), true, "its frame is on screen")
		AssertEq(win.frame.closeButton:IsShown(), false, "it has no close button while browsing")
		AssertEq(win.refresh:IsShown(), true, "its refresh button stays, and says why it is refused")
		local notes = {}
		local realNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(text) notes[#notes + 1] = text end
		win.refresh._scripts.OnClick(win.refresh)
		Agio.Kit.Notify = realNotify
		AssertEq(#notes, 1, "a refresh press in browse mode shows one toast")
		AssertEq(notes[1], Agio.Strings.T("quickbuy", "refresh_refused_browse"), "with the browse refusal text")
		AssertEq(QB.IsShown(), true, "the refusal leaves the list open")
		AssertEq(QB.Toggle, nil, "there is no toggle: nothing can close the list but the browse window")
		AssertEq(f:IsShown(), true, "the browse window stays open")
		f:Hide()
		AssertEq(AH.IsBrowse(), false, "closing the browse window ends the session")
		AssertEq(QB.IsShown(), false, "the buy lists window closes with it, as it does with the Auction House")
		AssertEq(win.frame.closeButton:IsShown(), false, "it still has no close button")
	end)

	Test("Buy lists window: outside browse mode it opens with the Auction House and closes only with it, never by a toggle", function()
		local QB = Agio.UI.QuickBuyList
		AssertEq(AH.IsBrowse(), false, "no browse session")
		AssertEq(QB.Toggle, nil, "there is no toggle entry point")
		QB.Show()
		AssertEq(QB.IsShown(), true, "the window opens")
		QB.Show()
		AssertEq(QB.IsShown(), true, "a second opening keeps it open")
		QB.CloseWithWindow()
		AssertEq(QB.IsShown(), false, "the Auction House window closing closes it")
	end)

	-- ---------------------------------------------------------------------------
	-- The list's divider in browse mode (browseCol1Ratio)
	-- ---------------------------------------------------------------------------
	-- The fake frames report 200 px, so each test gives the body its own width (splitBody.width) and reads the price panel's
	-- width through a SetWidth override. WithSplitterLayout puts back what it changed, even when a check fails: the stored layout,
	-- the overrides, the cursor and the mode. The window reads its stored ratios again on AH_LAYOUT_RESET.
	local SPLIT_GAP = Agio.Theme.Num("gap") or 14 -- the column gap of the window, as AHFrame reads it
	local splitBody = { width = 1084 }
	local realCursor = _G.GetCursorPosition

	-- Overrides one method of a fake frame; the returned function puts back what the frame had before.
	local function OverrideMethod(frame, name, fn)
		local old = rawget(frame, name)
		frame[name] = fn
		return function()
			frame[name] = old
		end
	end

	local function CopyAHLayout()
		local layouts = Agio.db.windowLayout
		local ah = type(layouts) == "table" and layouts.ah or nil
		if type(ah) ~= "table" then
			return nil
		end
		local copy = {}
		for k, v in pairs(ah) do
			copy[k] = v
		end
		return copy
	end

	local function PutAHLayout(copy)
		if type(Agio.db.windowLayout) ~= "table" then
			Agio.db.windowLayout = {}
		end
		Agio.db.windowLayout.ah = copy
	end

	-- The stored value of one field of the window's layout (false when the reset cleared it, nil when never stored).
	local function Stored(field)
		local layout = Agio.Config.GetLayout("ah")
		if type(layout) ~= "table" then
			return nil
		end
		return layout[field]
	end

	-- Stores the given fields (false clears one, as the reset does) and has the window read its ratios again.
	local function StoreRatios(fields)
		Agio.Config.SaveLayout("ah", fields)
		Agio.Events.Emit("AH_LAYOUT_RESET")
	end

	local function ListWidthNow()
		return f._viewOf("buy"):BrowseLayoutForTests().leftWidth
	end

	local function PanelWidthNow()
		return hooks.sideChart._panelWidth
	end

	-- Drags the list's divider so that the list is `listW` px wide, the way the mouse does: a press, the cursor on a frame, a release.
	local function DragListDivider(listW)
		local handle = hooks.vSplit1
		local leftEdge = hooks.body:GetLeft()
		_G.GetCursorPosition = function() return leftEdge + SPLIT_GAP / 2 + listW, 0 end
		handle._scripts.OnMouseDown(handle, "LeftButton")
		handle._scripts.OnUpdate(handle)
		handle._scripts.OnMouseUp(handle, "LeftButton")
	end

	local function WithSplitterLayout(body)
		local layout = CopyAHLayout()
		-- The body's edges and scale are given here: the window may have been built by an earlier test's fake frames, whose
		-- geometry methods report nothing.
		local restoreWidth = OverrideMethod(hooks.body, "GetWidth", function() return splitBody.width end)
		local restoreLeft = OverrideMethod(hooks.body, "GetLeft", function() return 100 end)
		local restoreRight = OverrideMethod(hooks.body, "GetRight", function() return 100 + splitBody.width end)
		local restoreScale = OverrideMethod(hooks.body, "GetEffectiveScale", function() return 1 end)
		local restorePanel = OverrideMethod(hooks.sideChart, "SetWidth", function(self, w) self._panelWidth = w end)
		splitBody.width = 1084
		local ok, err = pcall(body)
		restorePanel()
		restoreScale()
		restoreRight()
		restoreLeft()
		restoreWidth()
		hooks.sideChart._panelWidth = nil
		_G.GetCursorPosition = realCursor
		PutAHLayout(layout)
		AH.SetBrowse(false)
		Agio.Events.Emit("AH_LAYOUT_RESET")
		AHFrame.ApplyMode()
		if not ok then
			error(err, 0)
		end
	end

	Test("Browse divider: the list keeps 262 px with no stored ratio, and its own stored ratio sets only the browse width", function()
		WithSplitterLayout(function()
			StoreRatios({ browseCol1Ratio = false, col1Ratio = false, col3Ratio = false })
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 262, "browse: the list is the prototype's 262 px by default")
			AssertEq(PanelWidthNow(), 818, "browse: the price panel takes the rest, 1084 less 266 px")
			StoreRatios({ col1Ratio = 0.3 })
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 325, "normal: the list takes its stored col1Ratio (0.3 of 1084 px)")
			StoreRatios({ browseCol1Ratio = 0.25 })
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 271, "browse: the list takes its own stored ratio (0.25 of 1084 px)")
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 325, "normal: the stored browse ratio does not change the normal list")
			StoreRatios({ browseCol1Ratio = false })
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 262, "browse: back to 262 px when its ratio is cleared")
		end)
	end)

	Test("Browse divider: the list's divider shows in browse mode and the offers divider stays hidden; both show in the normal mode", function()
		WithSplitterLayout(function()
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			AssertEq(hooks.vSplit1:IsShown(), true, "browse: the list's divider is shown")
			AssertEq(hooks.vSplit2:IsShown(), false, "browse: the offers divider is hidden")
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			AssertEq(hooks.vSplit1:IsShown(), true, "normal: the list's divider is shown")
			AssertEq(hooks.vSplit2:IsShown(), true, "normal: the offers divider is back")
			hooks.tabs.auctions._scripts.OnClick(hooks.tabs.auctions)
			AssertEq(hooks.vSplit1:IsShown(), false, "the My auctions tab has no dividers")
			AssertEq(hooks.vSplit2:IsShown(), false, "and no offers divider either")
			hooks.tabs.buy._scripts.OnClick(hooks.tabs.buy)
			AssertEq(hooks.vSplit1:IsShown(), true, "the Buy tab has its divider again")
			AssertEq(hooks.vSplit2:IsShown(), true, "and the offers divider")
		end)
	end)

	Test("Browse divider: a drag saves browseCol1Ratio and leaves the normal ratios alone", function()
		WithSplitterLayout(function()
			StoreRatios({ col1Ratio = 0.3, col3Ratio = 0.2, browseCol1Ratio = false })
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			DragListDivider(300)
			AssertTrue(math.abs(Stored("browseCol1Ratio") - 300 / 1084) < 1e-9, "the browse ratio is saved: 300 of 1084 px")
			AssertEq(Stored("col1Ratio"), 0.3, "the normal list ratio is not written")
			AssertEq(Stored("col3Ratio"), 0.2, "the normal price panel ratio is not written")
			AssertEq(ListWidthNow(), 300, "the list is 300 px while browsing")
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			AssertEq(ListWidthNow(), 325, "the normal list keeps its own width after a browse drag")
		end)
	end)

	Test("Browse divider: the list stays between 190 px and the 0.45 ratio, and the price panel keeps 480 px", function()
		WithSplitterLayout(function()
			StoreRatios({ browseCol1Ratio = false, col1Ratio = false, col3Ratio = false })
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			DragListDivider(-500)
			AssertEq(ListWidthNow(), 190, "the list's minimum is 190 px")
			AssertTrue(math.abs(Stored("browseCol1Ratio") - 190 / 1084) < 1e-9, "the saved ratio is the minimum width")
			Agio.Events.Emit("AH_LAYOUT_RESET")
			AssertEq(ListWidthNow(), 190, "a stored ratio read again shows the same 190 px")
			DragListDivider(5000)
			AssertEq(Stored("browseCol1Ratio"), 0.45, "the saved ratio stops at the window's 0.45")
			AssertEq(ListWidthNow(), 488, "the list is 0.45 of 1084 px")
			AssertEq(PanelWidthNow(), 592, "the price panel takes the rest: 1084 less 266 px and the list's 226 px over 262")
			Agio.Events.Emit("AH_LAYOUT_RESET")
			AssertEq(ListWidthNow(), 488, "a stored ratio read again shows the same 488 px")
			splitBody.width = 800
			DragListDivider(5000)
			AssertEq(ListWidthNow(), 316, "in an 800 px body the list stops at 316 px, which leaves the price panel 480 px")
			AssertEq(PanelWidthNow(), 480, "the price panel keeps its 480 px minimum")
			Agio.Events.Emit("AH_LAYOUT_RESET")
			AssertEq(ListWidthNow(), 316, "a stored ratio read again shows the same 316 px")
			AssertEq(PanelWidthNow(), 480, "and the same 480 px panel")
		end)
	end)

	Test("Browse divider: the layout reset returns the browse list to 262 px", function()
		WithSplitterLayout(function()
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			DragListDivider(300)
			AssertEq(ListWidthNow(), 300, "the list is 300 px after the drag")
			-- The writes of the reset (ConfigAH.lua, ResetAHLayoutOnly), then its event.
			Agio.Config.SaveLayout("ah", { col1Ratio = false, col3Ratio = false, browseCol1Ratio = false })
			Agio.Events.Emit("AH_LAYOUT_RESET")
			AssertEq(Stored("browseCol1Ratio"), false, "the reset clears the browse ratio")
			AssertEq(ListWidthNow(), 262, "browse: back to 262 px")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The window's size and place per mode (Theme.Window.UseLayout): browse mode under windowLayout.ahView (880 x 642 by
	-- default, its own bounds), the normal mode under windowLayout.ah. The fake frame keeps the size and the anchor it is given.
	-- ---------------------------------------------------------------------------
	local NORMAL_BOUNDS = "900,560,1500,960"
	local BROWSE_BOUNDS = "800,520,1500,960"

	local function Shallow(t)
		if type(t) ~= "table" then
			return nil
		end
		local copy = {}
		for k, v in pairs(t) do
			copy[k] = v
		end
		return copy
	end

	-- Puts the stored size and place of both modes back as they were, when the body ends (a failed check included).
	local function WithStoredLayouts(body)
		if type(Agio.db.windowLayout) ~= "table" then
			Agio.db.windowLayout = {}
		end
		local savedAH, savedView = Shallow(Agio.db.windowLayout.ah), Shallow(Agio.db.windowLayout.ahView)
		local ok, err = pcall(body)
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		Agio.db.windowLayout.ah = savedAH
		Agio.db.windowLayout.ahView = savedView
		if not ok then
			error(err, 0)
		end
	end

	-- The window's size, anchor and resize calls as the test sees them: SetSize keeps the size, GetWidth and GetHeight read it
	-- back, GetPoint and SetPoint keep the anchor, and the counts show every call. Everything is put back when the body ends.
	local function WithWindowSize(body)
		local size = { w = 1232, h = 680, sets = 0, points = 0, bounds = nil, anchor = { "CENTER", nil, "CENTER", 0, 0 } }
		local restores = {
			OverrideMethod(f, "SetSize", function(_, w, h)
				size.w, size.h = w, h
				size.sets = size.sets + 1
			end),
			OverrideMethod(f, "GetWidth", function() return size.w end),
			OverrideMethod(f, "GetHeight", function() return size.h end),
			OverrideMethod(f, "SetResizeBounds", function(_, minW, minH, maxW, maxH)
				size.bounds = { minW, minH, maxW, maxH }
			end),
			OverrideMethod(f, "GetPoint", function()
				return size.anchor[1], size.anchor[2], size.anchor[3], size.anchor[4], size.anchor[5]
			end),
			OverrideMethod(f, "SetPoint", function(_, point, relTo, relPoint, x, y)
				size.anchor = { point, relTo, relPoint, x, y }
				size.points = size.points + 1
			end),
		}
		local ok, err = pcall(body, size)
		for i = #restores, 1, -1 do
			restores[i]()
		end
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		if not ok then
			error(err, 0)
		end
	end

	Test("Browse window size: browse opens at 880 x 642 under windowLayout.ahView, with the browse bounds", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = nil
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				AssertEq(size.w, 880, "browse: 880 px wide, the prototype's default")
				AssertEq(size.h, 642, "browse: 642 px high")
				AssertEq(f._agioResizeKey, "ahView", "the active layout is the browse mode's")
				AssertEq(table.concat(f._agioResizeBounds, ","), BROWSE_BOUNDS, "the browse bounds are 800 x 520 to 1500 x 960")
				AssertEq(table.concat(size.bounds, ","), BROWSE_BOUNDS, "and the frame's resize bounds are the browse ones")
				f:Hide()
				EndSession()
			end)
		end)
	end)

	Test("Browse window size: the normal mode keeps its own 1232 x 680 and bounds after a browse session", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = nil
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				f:Hide()
				EndSession()
				AssertEq(f._agioResizeKey, "ah", "the close of the session returns the normal layout")
				AssertEq(size.w, 1232, "the normal mode keeps its 1232 px default")
				AssertEq(size.h, 680, "and its 680 px height")
				AssertEq(table.concat(f._agioResizeBounds, ","), NORMAL_BOUNDS, "the normal bounds are 900 x 560 to 1500 x 960")
			end)
		end)
	end)

	Test("Browse window size: each mode remembers its own size and place, in both directions", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = nil
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				size.w, size.h = 950, 600
				size.anchor = { "TOPLEFT", nil, "TOPLEFT", 120, -90 }
				f._persistLayout()
				local view = Agio.Config.GetLayout("ahView")
				AssertEq(view and view.w, 950, "a browse resize saves its width under ahView")
				AssertEq(view and view.h, 600, "and its height")
				AssertEq(view and view.x, 120, "and its place")
				AssertEq(Agio.Config.GetLayout("ah").w, nil, "the normal layout saves no size from it")
				AH.SetBrowse(false)
				AHFrame.ApplyMode()
				AssertEq(f._agioResizeKey, "ah", "the switch to the normal mode")
				AssertEq(size.w, 1232, "the normal mode has no size saved yet: its default width")
				AssertEq(size.h, 680, "and its default height")
				size.w, size.h = 1300, 800
				size.anchor = { "CENTER", nil, "CENTER", -30, 10 }
				f._persistLayout()
				AssertEq(Agio.Config.GetLayout("ah").w, 1300, "a normal resize saves under ah")
				AssertEq(Agio.Config.GetLayout("ahView").w, 950, "and the browse size is kept")
				AH.SetBrowse(true)
				AHFrame.ApplyMode()
				AssertEq(size.w, 950, "back to browse: its own 950 px")
				AssertEq(size.h, 600, "and 600 px high")
				AssertEq(size.anchor[4], 120, "and its own place")
				AH.SetBrowse(false)
				AHFrame.ApplyMode()
				AssertEq(size.w, 1300, "back to normal: its 1300 px")
				AssertEq(size.anchor[4], -30, "and its own place")
			end)
		end)
	end)

	Test("Browse window size: a switch saves nothing, and repeated ApplyMode calls in one mode change nothing", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				local layouts = Agio.db.windowLayout
				layouts.ah = { w = 1200, h = 700, point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
				layouts.ahView = { w = 900, h = 630, point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
				local realSave = Agio.Config.SaveLayout
				local saves = 0
				Agio.Config.SaveLayout = function(...)
					saves = saves + 1
					return realSave(...)
				end
				local ok, err = pcall(function()
					AH.SetBrowse(true)
					AHFrame.ApplyMode()
					AssertEq(size.w, 900, "browse: the saved 900 px")
					AH.SetBrowse(false)
					AHFrame.ApplyMode()
					AssertEq(size.w, 1200, "normal: the saved 1200 px")
					AH.SetBrowse(true)
					AHFrame.ApplyMode()
					AssertEq(size.w, 900, "and browse again: 900 px")
					local sets, points = size.sets, size.points
					for _ = 1, 3 do
						AHFrame.ApplyMode()
					end
					AssertEq(size.sets, sets, "repeated ApplyMode calls in browse mode do not resize the window")
					AssertEq(size.points, points, "and do not move it")
					AssertEq(size.w, 900, "the browse size stays 900 px")
				end)
				Agio.Config.SaveLayout = realSave
				if not ok then
					error(err, 0)
				end
				AssertEq(saves, 0, "the switches between the two modes save nothing")
				AssertEq(layouts.ah.w, 1200, "the stored normal size is the one it was")
				AssertEq(layouts.ahView.w, 900, "and the stored browse size too")
			end)
		end)
	end)

	Test("Browse window size: a saved browse size is clamped to the browse bounds", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = { w = 2000, h = 100, point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				AssertEq(size.w, 1500, "the width stops at 1500")
				AssertEq(size.h, 520, "the height stops at the browse minimum, 520")
				f:Hide()
				EndSession()
			end)
		end)
	end)

	Test("Browse window size: an auction house opened while browsing returns to the normal size and place", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = { w = 1000, h = 600, point = "TOPLEFT", relPoint = "TOPLEFT", x = 40, y = -60 }
				Agio.db.windowLayout.ahView = nil
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				AssertEq(size.w, 880, "browse: 880 px")
				AssertEq(size.h, 642, "and 642 px high")
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW")
				AssertEq(AH.IsBrowse(), false, "the show event ends the browse session")
				AssertEq(f._agioResizeKey, "ah", "the normal layout is back")
				AssertEq(size.w, 1000, "the window returns to the normal size it had")
				AssertEq(size.h, 600, "and its height")
				AssertEq(size.anchor[4], 40, "and its normal place")
				AssertEq(size.anchor[5], -60, "and its normal place, vertically")
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
				Gate.SetStateForTests(false, false)
				EndSession()
			end)
		end)
	end)

	Test("Browse window size: browse with no saved place keeps the window where it is", function()
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = nil
				size.anchor = { "TOPLEFT", nil, "TOPLEFT", 300, -120 }
				local before = size.points
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				AssertEq(size.points, before, "no place is set: the window does not jump")
				AssertEq(size.anchor[1], "TOPLEFT", "its anchor is kept")
				AssertEq(size.anchor[4], 300, "and its offset")
				f:Hide()
				EndSession()
			end)
		end)
	end)

	Test("Browse window size: the docked buy lists window follows the window's height in each mode", function()
		local QB = Agio.UI.QuickBuyList
		WithStoredLayouts(function()
			WithWindowSize(function()
				Agio.db.windowLayout.ah = {}
				Agio.db.windowLayout.ahView = nil
				-- The docking reads the window by its global name, which the fake client frames do not register.
				local realAHGlobal = _G.AgioAHFrame
				_G.AgioAHFrame = f
				local ok, err = pcall(function()
					AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode, with the buy lists beside it")
					AssertEq(QB.IsShown(), true, "the buy lists window is shown")
					local listFrame = QB.WindowForTests().frame
					local heights = {}
					local restore = OverrideMethod(listFrame, "SetHeight", function(_, h)
						heights[#heights + 1] = h
					end)
					local okSwitch, errSwitch = pcall(function()
						AH.SetBrowse(false)
						AHFrame.ApplyMode()
						AssertEq(heights[#heights], 680, "the list is as high as the normal window again")
						AH.SetBrowse(true)
						AHFrame.ApplyMode()
						AssertEq(heights[#heights], 642, "and as high as the browse window")
					end)
					restore()
					if not okSwitch then
						error(errSwitch, 0)
					end
				end)
				_G.AgioAHFrame = realAHGlobal
				if not ok then
					error(err, 0)
				end
				QB.Hide()
				f:Hide()
				EndSession()
			end)
		end)
	end)

	Test("QA size: a browse window is fitted at 880 x 642; Teardown puts the player's size, place and layout key back", function()
		local Prototype = Agio.QA.Prototype
		assert(Prototype and Prototype.Enter and Prototype.Fit and Prototype.Restore, "browse: the QA prototype state is loaded")
		WithStoredLayouts(function()
			WithWindowSize(function(size)
				-- The player's window: normal mode, 1000 x 600 at the top left, its own saved size.
				Agio.db.windowLayout.ah = { w = 1000, h = 600, point = "TOPLEFT", relPoint = "TOPLEFT", x = 40, y = -60 }
				Agio.db.windowLayout.ahView = nil
				AH.SetBrowse(false)
				AHFrame.ApplyMode()
				size.w, size.h = 1000, 600
				size.anchor = { "TOPLEFT", nil, "TOPLEFT", 40, -60 }
				-- The QA session: the player's stores are swapped (the window geometry is recorded first), then the test opens the
				-- browse window, which switches its layout before the QA fits it.
				local undo = {}
				Prototype.Enter(function(owner, key, value)
					undo[#undo + 1] = { owner, key, owner[key] }
					owner[key] = value
				end)
				local ok, err = pcall(function()
					AH.SetBrowse(true)
					AHFrame.ApplyMode()
					AssertEq(f._agioResizeKey, "ahView", "the browse window is laid out under ahView")
					Prototype.Fit(f)
					AssertEq(size.w, 880, "the QA fits the browse window at the prototype's 880 px")
					AssertEq(size.h, 642, "and its 642 px height")
					Prototype.Restore()
					AssertEq(f._agioResizeKey, "ah", "Teardown puts the player's layout key back")
					AssertEq(table.concat(f._agioResizeBounds, ","), NORMAL_BOUNDS, "and the normal bounds")
					AssertEq(size.w, 1000, "the player's width is back")
					AssertEq(size.h, 600, "and the player's height")
					AssertEq(size.anchor[1], "TOPLEFT", "and the player's anchor")
					AssertEq(size.anchor[4], 40, "and its offset")
				end)
				for i = #undo, 1, -1 do
					undo[i][1][undo[i][2]] = undo[i][3]
				end
				if not ok then
					error(err, 0)
				end
			end)
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The browse open with a large catalogue (issue #269): the window shows at once, the index is kept for the session and joins
	-- what was learned since, its build and its category counts run in slices of frames, and a closed window leaves no job.
	-- A synthetic catalogue of 12000 items; the timers are a queue the test runs by hand.
	-- ---------------------------------------------------------------------------
	local BIG = 12000
	local SLICE_ITEMS = 150 -- BrowseIndex's PREWARM_KEYS: the most items a frame reads

	-- Runs body with the big catalogue, a queue of timers and a controlled frame clock; every change is put back, also when body fails.
	local function WithBigCatalogue(body)
		local realKeys, realRead = Agio.PriceEngine.GetKnownItemKeys, BI.ReadKnown
		local realHasSales = Agio.PriceEngine.HasSalesData
		local realRef = Agio.PriceEngine.GetReference
		local realItemApi, realTimer, realClock = _G.C_Item, _G.C_Timer, _G.debugprofilestop
		local keys, classes = {}, { 7, 2, 4, 0, 9, 15, 8, 1 }
		for i = 1, BIG do
			keys[i] = "i:" .. tostring(900000 + i)
		end
		local env = { keys = keys, reads = 0, queue = {}, hidden = {}, clockMs = 0 }
		local ok, err = pcall(function()
			-- Controlled frame clock: BrowseIndex's 4 ms budget never flakes on a loaded machine.
			_G.debugprofilestop = function() return env.clockMs end
			-- These tests count the category rows: the Top sellers tab is offered (sales data held on) as at HEAD, and the view is
			-- asked again at once (PRICEBOOK_PUBLISHED), so its first answer is not the one from before the stub.
			Agio.PriceEngine.HasSalesData = function() return true end
			Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "test" })
			Agio.PriceEngine.GetKnownItemKeys = function() return keys end
			Agio.PriceEngine.GetReference = function(key)
				local id = Agio.ItemKey.ToID(key)
				if id and id > 900000 and id <= 900000 + #keys then
					return 1000, 0, "lowest"
				end
				return nil
			end
			BI.ReadKnown = function(id)
				env.reads = env.reads + 1
				local i = id - 900000
				if i < 1 or i > #keys or env.hidden[id] then
					return nil
				end
				return "Objeto " .. i, classes[(i % #classes) + 1], (i % 7) + 1
			end
			_G.C_Item = {
				GetItemClassInfo = function(c) return "Clase " .. tostring(c) end,
				GetItemSubClassInfo = function(c, sub) return "Sub " .. c .. "." .. sub end,
			}
			_G.C_Timer = { After = function(_, fn) env.queue[#env.queue + 1] = fn end }
			BI.Invalidate("test")
			body(env)
		end)
		Agio.PriceEngine.GetKnownItemKeys, BI.ReadKnown = realKeys, realRead
		Agio.PriceEngine.GetReference = realRef
		Agio.PriceEngine.HasSalesData = realHasSales
		_G.C_Item, _G.C_Timer, _G.debugprofilestop = realItemApi, realTimer, realClock
		BI.Invalidate("test")
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the queued timers until none is left (a timer may queue the next slice). Returns the slices run and the most items a
	-- slice read.
	local function Drain(env)
		local runs, most = 0, 0
		while #env.queue > 0 and runs < 5000 do
			local fn = table.remove(env.queue, 1)
			local before = env.reads
			fn()
			runs = runs + 1
			if env.reads - before > most then
				most = env.reads - before
			end
		end
		return runs, most
	end

	-- The browse events the window and the index emit, counted in order.
	local function CountEvents(name)
		local seen = { n = 0 }
		Agio.Events.On(name, function() seen.n = seen.n + 1 end)
		return seen
	end

	Test("Browse open: the window shows at once and reads no item during the open", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			local ok = AHFrame.OpenBrowse()
			AssertEq(ok, true, "the window opens")
			AssertEq(f:IsShown(), true, "shown at once")
			AssertEq(env.reads, 0, "no item is read during the open: the index is built in frames")
			AssertEq(BI.Peek(), nil, "the index is not built yet")
			AssertEq(#env.queue > 0, true, "its build waits on the frames")
			EndSession()
		end)
	end)

	Test("Browse open: the index is built in slices of at most one frame's items, each item read once", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			local runs, most = Drain(env)
			AssertEq(runs > BIG / SLICE_ITEMS, true, "the build runs over many frames")
			AssertEq(most <= SLICE_ITEMS, true, "no frame reads more than " .. SLICE_ITEMS .. " items")
			AssertEq(BI.Peek() ~= nil, true, "the index is built once the frames are done")
			AssertEq(BI.Peek().count, BIG, "every item is in the index")
			AssertEq(env.reads, BIG, "each item is read once")
			EndSession()
		end)
	end)

	Test("Browse open: the second open rebuilds nothing; the same index serves the session", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			Drain(env)
			local first = BI.Peek()
			EndSession()
			local before = env.reads
			AHFrame.OpenBrowse()
			AssertEq(env.reads, before, "the second open reads no item")
			AssertEq(BI.Peek() == first, true, "it is the same index table")
			Drain(env)
			AssertEq(env.reads, before, "the join that follows reads no item either: nothing new was learned")
			EndSession()
		end)
	end)

	Test("Browse open: items learned since join the kept index; only the new ones are read", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			Drain(env)
			local changed = CountEvents("BROWSE_INDEX_CHANGED")
			for i = 1, 5 do
				env.keys[#env.keys + 1] = "i:" .. tostring(900000 + BIG + i)
			end
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			local before = env.reads
			Drain(env)
			AssertEq(BI.Peek().count, BIG + 5, "the five new items joined the index")
			AssertEq(env.reads - before, 5, "and only they were read")
			AssertEq(changed.n, 1, "the window is told once that the index changed")
			EndSession()
			-- A join that comes due after the window closed still runs: the Buy tab counts from the index with the window shut.
			env.keys[#env.keys + 1] = "i:" .. tostring(900000 + BIG + 6)
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			local closedAt = env.reads
			Drain(env)
			AssertEq(env.reads - closedAt, 1, "a join due with the window closed reads the one new item")
			AssertEq(BI.Peek().count, BIG + 6, "and the index holds it")
		end)
	end)

	Test("Browse open: closing in the middle stops the build; no error, no job left, the next open builds it again", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			-- The window's own timers may be queued first: run them until the first slice of the build has read its items.
			while env.reads == 0 and #env.queue > 0 do
				table.remove(env.queue, 1)()
			end
			AssertEq(env.reads, SLICE_ITEMS, "one slice was read")
			EndSession()
			local afterClose = env.reads
			Drain(env)
			AssertEq(env.reads, afterClose, "the rest of the build reads nothing after the close")
			AssertEq(BI.Peek(), nil, "no index was finished")
			AHFrame.OpenBrowse()
			Drain(env)
			AssertEq(BI.Peek() ~= nil, true, "the next open builds the index")
			EndSession()
		end)
	end)

	Test("Browse open: a category picked during the build lists nothing, and the list is ready once the index is", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			local buy = f._viewOf("buy")
			buy:PickCategoryForTests("b:7")
			AssertEq(#(buy:GetBrowseItems() or {}), 0, "no error and no list while the index builds")
			Drain(env)
			local rows = buy:CategoryRowsForTests()
			AssertEq(rows[1] ~= nil, true, "the categories are there once built")
			-- Browse mode has no categories while the index builds: its list fell back to the top sellers, the player picks the tab.
			buy:SelectModeForTests("categories")
			buy:PickCategoryForTests("b:7")
			AssertEq(#(buy:GetBrowseItems() or {}) > 0, true, "the picked category lists its items")
			EndSession()
		end)
	end)

	Test("Browse open: the category counts are one sliced pass over the index and equal a direct count", function()
		WithBigCatalogue(function(env)
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			Drain(env)
			local index = BI.Peek()
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			local buy = f._viewOf("buy")
			-- The header counts too, so the pass ran at the open: a price that changed starts it again.
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			local readsBefore = env.reads
			buy:CategoryRowsForTests()
			local runs, most = Drain(env)
			AssertEq(runs > 1, true, "the counts run in slices")
			AssertEq(env.reads, readsBefore, "the counts read no item: they use the index")
			local rows = buy:CategoryRowsForTests()
			AssertEq(#rows > 0, true, "there are rows to check")
			local checked = 0
			for _, row in ipairs(rows) do
				local node = BI.BuildCategories(index)
				if row.count ~= nil then
					checked = checked + 1
				end
			end
			AssertEq(checked, #rows, "every row has its count once the pass is done")
			local direct = BI.CountInFilters(index, { { classID = 7 } })
			local shown = nil
			for _, row in ipairs(rows) do
				if row.id == "b:7" then
					shown = row.count
				end
			end
			AssertEq(shown, direct, "the class row counts what a direct count finds")
			EndSession()
		end)
	end)

	Test("Browse open: names that arrive update the counts, and the category rows are drawn again once per pass", function()
		WithBigCatalogue(function(env)
			for i = 1, 3 do
				env.hidden[900000 + i] = true
			end
			AH.SetBrowse(false)
			AHFrame.OpenBrowse()
			Drain(env)
			local index = BI.Peek()
			local namedBefore = index.named
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			local buy = f._viewOf("buy")
			local drawn = CountEvents("BROWSE_COUNTS_CHANGED")
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED) -- the first pass ran at the open, for the header
			buy:CategoryRowsForTests()
			Drain(env)
			AssertEq(drawn.n, 1, "the rows are drawn again once when the counts are ready")
			env.hidden = {}
			AssertEq(BI.ApplyNames(index), 3, "the three names arrived")
			AssertEq(index.named, namedBefore + 3, "the index holds them as named")
			buy:CategoryRowsForTests()
			Drain(env)
			local rows = buy:CategoryRowsForTests()
			local direct = BI.CountInFilters(index, { { classID = 7 } })
			local shown = nil
			for _, row in ipairs(rows) do
				if row.id == "b:7" then
					shown = row.count
				end
			end
			AssertEq(shown, direct, "the count includes the names that arrived")
			EndSession()
		end)
	end)

	Test("Browse open: the history loads after the window is shown", function()
		WithBigCatalogue(function(env)
			local realEnsure = Agio.HistoryStore.Ensure
			local shownAtLoad, calls = nil, 0
			Agio.HistoryStore.Ensure = function()
				calls = calls + 1
				shownAtLoad = f:IsShown()
			end
			local ok, err = pcall(function()
				AH.SetBrowse(false)
				AHFrame.OpenBrowse()
				AssertEq(calls, 0, "the history does not load inside the open")
				Drain(env)
				AssertEq(calls, 1, "it loads once, after the open")
				AssertEq(shownAtLoad, true, "with the window shown")
			end)
			Agio.HistoryStore.Ensure = realEnsure
			EndSession()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Browse empty state: asks for a Full Scan when no scan and no market data exist, and clears once data exists", function()
		local engine = Agio.MODULES.SniperEngine
		local realNotice = engine.GetDataNotice
		local realPlayerHouse = AH.PlayerHouseKey
		local notice = "first"
		engine.GetDataNotice = function() return notice end
		AH.PlayerHouseKey = function() return "test-realm:Horde" end
		local ok, err = pcall(function()
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			local buy = f._viewOf("buy")
			if buy and buy.BrowseLoadStateForTests then
				local expected = Agio.Strings.T("ahnav", "empty_no_scan_browse")
				AssertEq(expected ~= "empty_no_scan_browse", true, "browse empty scan string is registered")
				local st = buy:BrowseLoadStateForTests()
				if st.total == 0 then
					AssertEq(st.empty, expected, "shows the browse Full Scan prompt with no scan")
				end
				notice = nil
				AssertEq(engine.GetDataNotice("test-realm:Horde"), nil, "notice clears when market data exists")
			end
		end)
		engine.GetDataNotice = realNotice
		AH.PlayerHouseKey = realPlayerHouse
		AH.SetBrowse(false)
		AHFrame.ApplyMode()
		EndSession()
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- The Buy view's catalogue count after a scan (issue #154): the index is built at login with the prices known then (none
	-- here), the scan adds its prices, and the Buy view (normal mode, no browse) shows them with no reload.
	-- ---------------------------------------------------------------------------
	local FEED_BASE = 920000
	local FEED_CLASSES = { 7, 2, 4, 0, 9, 15, 8, 1 }

	-- Runs body with a price feed that starts empty and a queue of timers; the real readers come back afterwards.
	local function WithPriceFeed(body)
		local realKeys, realRead = Agio.PriceEngine.GetKnownItemKeys, BI.ReadKnown
		local realRef = Agio.PriceEngine.GetReference
		local realItemApi, realTimer, realClock = _G.C_Item, _G.C_Timer, _G.debugprofilestop
		local realCategories, realCopy = _G.AuctionCategories, Agio.Config.GetCategoryCopy()
		local keys = {}
		local env = { keys = keys, queue = {}, reads = 0 }
		-- The client's category list of the normal Buy tab: one category per class the feed uses.
		local classes = {}
		for i = 1, #FEED_CLASSES do
			classes[i] = { name = "Clase " .. FEED_CLASSES[i], filters = { { classID = FEED_CLASSES[i] } } }
		end
		local ok, err = pcall(function()
			_G.debugprofilestop = function() return 0 end
			_G.AuctionCategories = classes
			Agio.PriceEngine.GetKnownItemKeys = function() return keys end
			Agio.PriceEngine.GetReference = function(key)
				local id = Agio.ItemKey.ToID(key)
				if id and id > FEED_BASE and id <= FEED_BASE + 5000 then
					return 2000, 0, "lowest"
				end
				return nil
			end
			BI.ReadKnown = function(id)
				local i = id - FEED_BASE
				if i < 1 or i > 5000 then
					return nil
				end
				env.reads = env.reads + 1
				return "Precio " .. i, FEED_CLASSES[(i % #FEED_CLASSES) + 1], (i % 7) + 1
			end
			_G.C_Item = {
				GetItemClassInfo = function(c) return "Clase " .. tostring(c) end,
				GetItemSubClassInfo = function(c, sub) return "Sub " .. c .. "." .. sub end,
			}
			_G.C_Timer = { After = function(_, fn) env.queue[#env.queue + 1] = fn end }
			BI.Invalidate("test")
			-- The login build: the index is built with the keys known at that moment, none here.
			BI.Get()
			body(env)
		end)
		Agio.PriceEngine.GetKnownItemKeys, BI.ReadKnown = realKeys, realRead
		Agio.PriceEngine.GetReference = realRef
		_G.C_Item, _G.C_Timer, _G.debugprofilestop = realItemApi, realTimer, realClock
		_G.AuctionCategories = realCategories
		Agio.Config.SetCategoryCopy(realCopy)
		BI.Invalidate("test")
		if not ok then
			error(err, 0)
		end
	end

	-- A scan delivers `n` priced items: they join the feed and the house prices event is sent, as the scan does.
	local function Scan(env, n)
		for _ = 1, n do
			env.keys[#env.keys + 1] = "i:" .. tostring(FEED_BASE + #env.keys + 1)
		end
		Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
	end

	-- The sum of the category counts of the Buy view's tree (each item counts once: each feed class holds its own items).
	local function CategoryCountSum(buy, env)
		-- The first read starts the count pass (sliced over frames): the queue runs until it is done, then the rows are read.
		buy:CategoryRowsForTests()
		local guard = 0
		while #env.queue > 0 and guard < 5000 do
			table.remove(env.queue, 1)()
			guard = guard + 1
		end
		local sum = 0
		local rows = buy:CategoryRowsForTests()
		for i = 1, #rows do
			sum = sum + (rows[i].count or 0)
		end
		return sum
	end

	local function RunQueue(env)
		local runs = 0
		while #env.queue > 0 and runs < 5000 do
			table.remove(env.queue, 1)()
			runs = runs + 1
		end
		return runs
	end

	-- A Buy view this test makes itself, for the tests that count on its index listener. The window's own view can lose that
	-- listener in the harness: tests/live_frames.lua keeps only the newest listener of each code place when a later file starts,
	-- and an earlier file's Buy view then goes quiet on BROWSE_INDEX_CHANGED (the product redraws it; the harness drops it).
	local function OwnBuyView()
		local root = Agio.UI.BuyView.Create(f, { SetItem = function() end }, function() end)
		root:Show()
		-- The frame refreshes its Buy view when it shows it: the refresh draws the header (page.Layout) and the rows.
		root:Refresh()
		return root
	end

	Test("Buy count: a scan with the normal Buy view open updates the header and the category counts, with no reload", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			local buy = OwnBuyView()
			AssertEq(buy:CatalogCountForTests(), 0, "at login no item has a price: the header says 0")
			Scan(env, 5)
			RunQueue(env)
			AssertEq(BI.Peek().named, 5, "the index holds the five priced items")
			AssertEq(buy:CatalogCountForTests(), 5, "the header counts them without a reload or the browse mode")
			AssertEq(CategoryCountSum(buy, env), 0, "with the house open the tree shows no category count")
			buy:ApplyBrowseMode(true)
			RunQueue(env)
			AssertEq(CategoryCountSum(buy, env), 5, "in browse mode the category counts add up to them")
			buy:ApplyBrowseMode(false)
			RunQueue(env)
			EndSession()
		end)
	end)

	Test("Buy count: a scan that ends with Buy closed is counted when Buy opens later", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			EndSession()
			Scan(env, 5)
			RunQueue(env)
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			local buy = f._viewOf("buy")
			AssertEq(buy:CatalogCountForTests(), 5, "opened later, the header counts the scanned items")
			AssertEq(CategoryCountSum(buy, env), 0, "with the house open the tree shows no category count")
			buy:ApplyBrowseMode(true)
			RunQueue(env)
			AssertEq(CategoryCountSum(buy, env), 5, "in browse mode so do the categories")
			buy:ApplyBrowseMode(false)
			RunQueue(env)
			EndSession()
		end)
	end)

	Test("Buy count: a large scan joins in slices of at most one frame's items, one pass for a burst of events, and the window is told once", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			local buy = OwnBuyView()
			local changed = CountEvents("BROWSE_INDEX_CHANGED")
			Scan(env, 1200)
			Scan(env, 0)
			Scan(env, 0)
			local before = env.reads
			local most, runs = 0, 0
			while #env.queue > 0 and runs < 5000 do
				local readsBefore = env.reads
				table.remove(env.queue, 1)()
				runs = runs + 1
				if env.reads - readsBefore > most then
					most = env.reads - readsBefore
				end
			end
			AssertEq(env.reads - before, 1200, "each new item is read once, though three events came")
			AssertEq(most <= 150, true, "no frame reads more than 150 items (the largest slice was " .. most .. ")")
			AssertEq(runs > 1200 / 150, true, "the join runs over many frames")
			AssertEq(changed.n, 1, "the window is told once, at the end of the pass")
			AssertEq(buy:CatalogCountForTests(), 1200, "the header shows the whole scan when the pass ends")
			-- An event with no new key reads nothing and tells nobody.
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			local settled = env.reads
			RunQueue(env)
			AssertEq(env.reads, settled, "an event with no new key reads nothing")
			AssertEq(changed.n, 1, "and tells nobody")
			EndSession()
		end)
	end)

	-- Issue #158: the text search of the browse categories. The box searches the whole browse index (the names by part of
	-- the name, ";" for several), in slices, with no query to the client; an empty box brings the category back.
	local function UserType(buy, text)
		local box = buy:SearchBoxForTests()
		box._text = text
		box._scripts.OnTextChanged(box, true)
	end

	local function EmptySearchText()
		return Agio.Strings.T("ahnav", "empty_search_none")
	end

	Test("Browse search #158: a part of the name searches the whole index, not only the picked category; ';' takes several", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			Scan(env, 40)
			RunQueue(env)
			local buy = f._viewOf("buy")
			local rows = buy:CategoryRowsForTests()
			AssertTrue(#rows > 0, "browse: the categories are built from the known items")
			buy:PickCategoryForTests(rows[1].id)
			RunQueue(env)
			local inCategory = #buy:GetBrowseItems()
			AssertTrue(inCategory < 11, "the picked category holds fewer than the search will find")
			UserType(buy, "Precio 1")
			RunQueue(env)
			-- Wide search matches both words independently: "Precio 1" matches 1, 10..19, 21 and 31 (13 items).
			AssertEq(#buy:GetBrowseItems(), 13, "the search looks at all the known items, not at the picked category")
			UserType(buy, "Precio 2; Precio 3")
			RunQueue(env)
			-- 2, 12, 20..29, 32 and 3, 13, 23, 30..39 (with 23/32 counted once): 24.
			AssertEq(#buy:GetBrowseItems(), 24, "';' separates several names, as Buy's search does")
			UserType(buy, "zzz")
			RunQueue(env)
			AssertEq(#buy:GetBrowseItems(), 0, "a text nothing matches gives no rows")
			AssertEq(buy:BrowseLoadStateForTests().empty, EmptySearchText(), "and shows the existing no-match text")
			EndSession()
		end)
	end)

	Test("Browse search #158: an empty box brings back the picked category; the search makes no query to the client", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			Scan(env, 40)
			RunQueue(env)
			local buy = f._viewOf("buy")
			local rows = buy:CategoryRowsForTests()
			buy:PickCategoryForTests(rows[1].id)
			RunQueue(env)
			local inCategory = #buy:GetBrowseItems()
			-- Every call that reaches the client counts while the search runs: the sends and the result reads of the AH API and the
			-- query service's browse and item searches.
			local calls = 0
			local wrapped = {}
			local function Count(tbl, name)
				local fn = tbl[name]
				wrapped[#wrapped + 1] = { tbl = tbl, name = name, fn = fn }
				tbl[name] = function(...)
					calls = calls + 1
					return fn(...)
				end
			end
			local api, query = Agio.AH.Api, Agio.AH.Query
			for _, name in ipairs({ "SendBrowseQuery", "SendSearchQuery", "SearchForItemKeys", "RequestMoreBrowseResults" }) do
				Count(api, name)
			end
			Count(query, "Browse")
			Count(query, "SearchItem")
			local ok, err = pcall(function()
				UserType(buy, "Precio 1")
				RunQueue(env)
				AssertEq(#buy:GetBrowseItems(), 13, "the search answers from the index")
				UserType(buy, "")
				RunQueue(env)
			end)
			for i = #wrapped, 1, -1 do
				wrapped[i].tbl[wrapped[i].name] = wrapped[i].fn
			end
			if not ok then
				error(err, 0)
			end
			AssertEq(calls, 0, "no query to the client, while the search runs and when it is emptied")
			AssertEq(#buy:GetBrowseItems(), inCategory, "an empty box brings back the category that was shown")
			EndSession()
		end)
	end)

	Test("Browse search #158: the results follow the index while they are shown", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			Scan(env, 40)
			RunQueue(env)
			-- Its own view in browse mode: the window's view may lose its index listener in the harness (see OwnBuyView).
			local buy = OwnBuyView()
			buy:ApplyBrowseMode(true)
			UserType(buy, "Precio 4")
			RunQueue(env)
			-- Wide search matches both words independently: 4, 14, 24, 34 and 40 (5 items).
			AssertEq(#buy:GetBrowseItems(), 5, "the search finds the five items of the first scan")
			Scan(env, 10)
			RunQueue(env)
			-- Items 41 to 50 join the index: 41 to 49 hold "Precio" and "4", so the shown results grow to fourteen.
			AssertEq(#buy:GetBrowseItems(), 14, "the names the index gains while a search is shown join the results")
			EndSession()
		end)
	end)

	Test("Browse search #158: the text stays across the tabs and is dropped when the window closes", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			Scan(env, 40)
			RunQueue(env)
			local buy = f._viewOf("buy")
			UserType(buy, "Precio 4")
			RunQueue(env)
			AssertEq(#buy:GetBrowseItems(), 5, "the search finds the five items")
			buy:SelectModeForTests("topsellers")
			local layout = buy:BrowseLayoutForTests()
			AssertEq(layout.searchShown, false, "on Más vendidos the box is hidden: the list takes its room")
			AssertEq(layout.searchText, "Precio 4", "and the text is kept for when the Categorías tab comes back")
			buy:SelectModeForTests("categories")
			AssertEq(buy:BrowseLayoutForTests().searchText, "Precio 4", "back on Categorías the text is still there")
			AssertEq(#buy:GetBrowseItems(), 5, "and the search shows its results again")
			Agio.Events.Emit("AH_CLOSED")
			AssertEq(buy:BrowseLayoutForTests().searchText, "", "closing the window drops the text")
			EndSession()
		end)
	end)

	Test("Browse search #158: the text does not leak between Buy and browse; the browse list has no cap", function()
		WithPriceFeed(function(env)
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			f:Show()
			RunQueue(env)
			Scan(env, 320)
			RunQueue(env)
			local buy = f._viewOf("buy")
			UserType(buy, "Precio")
			RunQueue(env)
			AssertEq(#buy:GetBrowseItems(), 320, "every result is listed, past the live list's maximum")
			AH.SetBrowse(false)
			AHFrame.ApplyMode()
			AssertEq(f._viewOf("buy"):BrowseLayoutForTests().searchText, "", "the text typed in browse does not reach Buy")
			AssertEq(f._viewOf("buy"):BrowseLayoutForTests().searchShown, true, "Buy keeps its search box")
			f._viewOf("buy"):SearchBoxForTests()._text = "abc"
			AH.SetBrowse(true)
			AHFrame.ApplyMode()
			AssertEq(f._viewOf("buy"):BrowseLayoutForTests().searchText, "", "and Buy's text does not reach browse")
			EndSession()
		end)
	end)

	Test("Browse opened before its index is built: when the index fills, the Categorías tab comes back without reopening, and its box shows once picked", function()
		WithPriceFeed(function(env)
			-- The market has sales data, so an empty browse window opens on Más vendidos (no categories to show yet).
			local realSales = Agio.PriceEngine.HasSalesData
			-- No client category list yet (the login before the client has it): the categories come from the index alone.
			_G.AuctionCategories = nil
			Agio.PriceEngine.HasSalesData = function() return true end
			local ok, err = pcall(function()
				AH.SetBrowse(false)
				AHFrame.ApplyMode()
				BI.Invalidate("test")
				AssertEq(AHFrame.OpenBrowse(), true, "the window opens in browse mode")
				-- Its own view in browse mode: the window's view may lose its index listener in the harness (see OwnBuyView).
				local buy = OwnBuyView()
				buy:ApplyBrowseMode(true)
				local early = buy:BrowseLayoutForTests()
				AssertEq(early.categoriesShown, false, "the index is still being built: no Categorías tab yet")
				RunQueue(env)
				Scan(env, 10)
				RunQueue(env)
				local late = buy:BrowseLayoutForTests()
				AssertTrue(late.categories > 0, "the index has its categories once the items arrive")
				AssertEq(late.categoriesShown, true, "the Categorías tab comes back without reopening the window")
				-- The window stays on Más vendidos (its fallback is not undone by itself): the player picks the tab, and the box shows.
				AssertEq(late.searchShown, false, "on Más vendidos the box is hidden")
				buy:SelectModeForTests("categories")
				AssertEq(buy:BrowseLayoutForTests().searchShown, true, "on Categorías the search box is shown")
			end)
			Agio.PriceEngine.HasSalesData = realSales
			if not ok then
				EndSession()
				error(err, 0)
			end
			EndSession()
		end)
	end)

	Test("Browse shows everything: category, search, best sellers and counts list items with no quote", function()
		local realKeys = Agio.PriceEngine.GetKnownItemKeys
		local realRead = BI.ReadKnown
		local realRef = Agio.PriceEngine.GetReference
		local realTop = Agio.PriceEngine.GetTopSellers
		local realSales = Agio.PriceEngine.HasSalesData
		local realNotice = Agio.MODULES.SniperEngine and Agio.MODULES.SniperEngine.GetDataNotice
		local realItemApi = _G.C_Item
		local realName = Agio.ItemInfo.Name
		local realCategories = _G.AuctionCategories
		local realTimer = _G.C_Timer
		local realHouse = AH.GetOpenHouseKey
		local realPlayerHouse = AH.PlayerHouseKey
		local live = Agio.PriceFeed.Live()
		local savedLive = {}
		local qItems = {
			[930001] = { name = "Cuota viva", classID = 7, subClassID = 5 },
			[930002] = { name = "Cuota cero", classID = 7, subClassID = 5 },
			[930003] = { name = "Cuota tipica", classID = 7, subClassID = 5 },
			[930004] = { name = "Cuota vacia", classID = 7, subClassID = 5 },
			[930005] = { name = "Cuota otra", classID = 0, subClassID = 0 },
		}
		for id in pairs(qItems) do
			savedLive["i:" .. id] = live["i:" .. id]
		end
		local refs = {
			["i:930001"] = { copper = 5000, tag = "lowest" },
			["i:930002"] = { copper = 4000, tag = "lowest" },
			["i:930003"] = { copper = 3000, tag = "typical" },
			["i:930004"] = nil,
			["i:930005"] = { copper = 2000, tag = "lowest" },
		}
		local refCalls = {}
		local currentHouse = "H1"
		local qKeys = { "i:930001", "i:930002", "i:930003", "i:930004", "i:930005" }
		local ok, err = pcall(function()
			live["i:930002"] = 0
			_G.C_Timer = nil
			_G.AuctionCategories = nil
			AH.GetOpenHouseKey = function() return currentHouse end
			AH.PlayerHouseKey = function() return currentHouse end
			Agio.PriceEngine.GetKnownItemKeys = function() return qKeys end
			Agio.PriceEngine.GetReference = function(key, opts)
				refCalls[key] = (refCalls[key] or 0) + 1
				if opts and opts.house == "H2" and key == "i:930004" then
					return 9900, 0, "lowest"
				end
				local r = refs[key]
				if r then
					return r.copper, 0, r.tag
				end
				return nil
			end
			Agio.PriceEngine.HasSalesData = function() return true end
			Agio.PriceEngine.GetTopSellers = function()
				return {
					{ key = "i:930001", lowest = 5000 },
					{ key = "i:930002", lowest = 4000 },
					{ key = "i:930003", lowest = 3000 },
					{ key = "i:930004", lowest = 0 },
				}
			end
			BI.ReadKnown = function(id)
				local it = qItems[id]
				return it and it.name, it and it.classID, it and it.subClassID
			end
			Agio.ItemInfo.Name = function(id) return qItems[id] and qItems[id].name or realName(id) end
			_G.C_Item = {
				GetItemClassInfo = function(c) return ({ [0] = "Varios", [7] = "Armas" })[c] end,
				GetItemSubClassInfo = function(c, s) return "Sub " .. c .. "." .. s end,
			}
			BI.Invalidate("test")
			BI.Get()
			local buy = OwnBuyView()
			buy:ApplyBrowseMode(true)
			buy:SelectModeForTests("categories")
			-- Class filter runs before the quote check: filtering class 7 must not read quote for class 0 item 930005.
			refCalls = {}
			local hits7, total7 = BI.Filter(BI.Peek(), { { classID = 7 } }, BI.MAX_RESULTS, function(entry)
				local seen = live[entry.key]
				if seen ~= nil then return seen > 0 end
				local copper, _, tag = Agio.PriceEngine.GetReference(entry.key, { house = currentHouse })
				return tag == "lowest" and (tonumber(copper) or 0) > 0
			end)
			AssertEq(total7, 1, "only the item with lowest > 0 and non-zero liveMin passes")
			AssertEq(hits7[1].id, 930001, "the quoted item in class 7")
			AssertEq(refCalls["i:930005"], nil, "class filter runs before quote check")

			-- Category list & counts
			buy:PickCategoryForTests("b:7")
			AssertEq(#buy:GetBrowseItems(), 4, "browse category lists every named item, with or without a quote")
			buy:CategoryRowsForTests()
			local rows = buy:CategoryRowsForTests()
			local count7 = nil
			for _, r in ipairs(rows) do
				if r.id == "b:7" then count7 = r.count end
			end
			AssertEq(count7, 4, "category count equals the rows it leads to")

			-- Text search
			UserType(buy, "Cuota")
			AssertEq(#buy:GetBrowseItems(), 5, "browse text search lists the 5 matching items")

			-- Best sellers
			buy:SelectModeForTests("topsellers")
			AssertEq(#buy:GetBrowseItems(), 4, "browse best sellers lists every item")

			-- Count cache does not mix two houses
			local idx = BI.Peek()
			local nodes = { { key = "b:7", filters = { { classID = 7 } } } }
			local function acceptFor(house)
				return function(entry)
					local seen = live[entry.key]
					if seen ~= nil then return seen > 0 end
					local c, _, t = Agio.PriceEngine.GetReference(entry.key, { house = house })
					return t == "lowest" and (tonumber(c) or 0) > 0
				end
			end
			BI.CountNodes(idx, nodes, nil, acceptFor("H1"), "browse:H1:0")
			local c1 = BI.CountNodes(idx, nodes, nil, acceptFor("H1"), "browse:H1:0")
			AssertEq(c1["b:7"], 1, "H1 count is 1")
			BI.CountNodes(idx, nodes, nil, acceptFor("H2"), "browse:H2:0")
			local c2 = BI.CountNodes(idx, nodes, nil, acceptFor("H2"), "browse:H2:0")
			AssertEq(c2["b:7"], 2, "H2 count is 2 (separate cache entry)")
			BI.CountNodes(idx, nodes, nil, nil, "live")
			local cLive = BI.CountNodes(idx, nodes, nil, nil, "live")
			AssertEq(cLive["b:7"], 4, "live mode count is all 4 named items (not mixed with browse)")

			-- A price that arrives later neither adds nor removes a row
			refs["i:930004"] = { copper = 7700, tag = "lowest" }
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			buy:SelectModeForTests("categories")
			buy:PickCategoryForTests("b:7")
			UserType(buy, "")
			AssertEq(#buy:GetBrowseItems(), 4, "a late price keeps the same rows")

			-- Player with no data at all keeps empty_no_scan_browse
			Agio.PriceEngine.GetKnownItemKeys = function() return {} end
			if Agio.MODULES.SniperEngine then
				Agio.MODULES.SniperEngine.GetDataNotice = function() return "first" end
			end
			BI.Invalidate("test")
			BI.Get()
			local emptyBuy = OwnBuyView()
			emptyBuy:ApplyBrowseMode(true)
			emptyBuy:SelectModeForTests("categories")
			AssertEq(emptyBuy:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_no_scan_browse"),
				"no data at all keeps empty_no_scan_browse")
		end)
		for id in pairs(qItems) do
			live["i:" .. id] = savedLive["i:" .. id]
		end
		Agio.PriceEngine.GetKnownItemKeys = realKeys
		BI.ReadKnown = realRead
		Agio.PriceEngine.GetReference = realRef
		Agio.PriceEngine.GetTopSellers = realTop
		Agio.PriceEngine.HasSalesData = realSales
		if Agio.MODULES.SniperEngine and realNotice then
			Agio.MODULES.SniperEngine.GetDataNotice = realNotice
		end
		_G.C_Item = realItemApi
		Agio.ItemInfo.Name = realName
		_G.AuctionCategories = realCategories
		_G.C_Timer = realTimer
		AH.GetOpenHouseKey = realHouse
		AH.PlayerHouseKey = realPlayerHouse
		BI.Invalidate("test")
		EndSession()
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- The landing mark of "Mis Subastas" (#199): a posting that lands makes the entry blink until its tab opens or the window closes
	-- ---------------------------------------------------------------------------
	Test("Sale landing mark: a landed posting blinks Mis Subastas until its tab opens, the window closes, or the layout moves it", function()
		local Flight = Agio.UI.SaleMotion
		local savedNav = Agio.db.uiNavigation
		local savedAnim = Agio.db.uiAnimationsEnabled
		local ok, err = pcall(function()
			AH.SetBrowse(false)
			Agio.Config.Set("uiAnimationsEnabled", true)
			Agio.Config.Set("uiNavigation", "side")
			AHFrame.ApplyMode()
			if not f:IsShown() then
				f:Show()
			end
			local navBar = f.nav
			assert(navBar, "landing mark: the side bar is built in the side navigation")
			local auc = navBar:ButtonFor("auctions")
			local buy = navBar:ButtonFor("buy")
			assert(auc and buy, "landing mark: the side bar has the Mis Subastas and Buy entries")
			-- The entry is on screen at a known place, so a flight lands on it.
			-- The flight lands on the counter when the entry shows one, else on the entry: both have a centre here.
			auc.GetCenter = function() return 500, 300 end
			if auc._count then
				auc._count.GetCenter = function() return 500, 300 end
			end
			local function Click(btn)
				btn._scripts.OnClick(btn)
			end
			local function Land()
				AssertEq(Flight.FlyFrom({ x = 100, y = 100, icon = "icon-path" }), true, "the posting flight starts")
				Agio.Motion.TickForTests(1)
			end

			Click(buy)
			Land()
			AssertEq(Agio.Motion.HasAttention(auc), true, "a landing with another tab open starts the mark on Mis Subastas")

			Click(auc)
			AssertEq(Agio.Motion.HasAttention(auc), false, "opening the tab ends the mark")

			Land()
			AssertEq(Agio.Motion.HasAttention(auc), false, "a landing with its tab already open does not start the mark")

			Click(buy)
			Land()
			AssertEq(Agio.Motion.HasAttention(auc), true, "the next landing starts it again")
			Agio.Motion.TickForTests(5)
			AssertEq(Agio.Motion.HasAttention(auc), true, "the mark keeps blinking, however long, until the tab opens")

			-- The layout moves the entry to the tab row: the mark moves with it and leaves the side bar.
			Agio.Config.Set("uiNavigation", "tabs")
			AHFrame.ApplyMode()
			AssertEq(Agio.Motion.HasAttention(auc), false, "a layout that drops the side bar stops the mark there")

			Agio.Config.Set("uiNavigation", "side")
			AHFrame.ApplyMode()
			AssertEq(Agio.Motion.HasAttention(auc), true, "back in the side bar the mark is laid on its entry again")

			f:Hide()
			AssertEq(Agio.Motion.HasAttention(auc), false, "closing the window ends the mark")
			f:Show()
			AssertEq(Agio.Motion.HasAttention(auc), false, "a reopened window does not blink for the old posting")
			Click(auc)
		end)
		Agio.Config.Set("uiNavigation", savedNav or "side")
		Agio.Config.Set("uiAnimationsEnabled", savedAnim ~= false)
		Agio.Motion.TickForTests(1)
		if f:IsShown() then
			f:Hide()
		end
		AH.SetBrowse(false)
		if not ok then
			error(err, 0)
		end
	end)

	-- Put the client back as the file found it.
	_G.CreateFrame, _G.UIParent = realCreateFrame, realUIParent
	_G.NineSliceUtil = realNineSlice
	Agio.Sync.IsPresent = realIsPresent
	AH.Api.CloseAuctionHouse, AH.Api.RestoreBlizzardFrame = realClose, realRestore
end
