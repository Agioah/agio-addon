-- Offline tests for the open suggestions of the buy lists window on a width or text size change (#140): their names are
-- cut again to the new room, matching a fresh search layout, without running a new search. A height-only change leaves
-- them as they were. Loaded by tests/run.lua after the buy list layout tests:
--   assert(loadfile("../tests/quick_buy_suggest_resize.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Text = Theme.Text
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Quick = Agio.UI.QuickBuyList
	local Catalog = Agio.ItemCatalog
	-- The real search, kept before any Env replaces it: the real-catalogue tests run it over stored records.
	local REAL_SEARCH = Catalog.SearchSellable

	local CHAR_W = 7
	local M = {}
	local Meta = {}
	local function Noop() end
	Meta.__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") then
			return Noop
		end
		return nil
	end

	local function Scale()
		return 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
	end

	local function NewObj(kind, parent)
		return setmetatable({
			_kind = kind, _parent = parent, _points = {}, _scripts = {}, _hooks = {},
			_shown = true, _enabled = true, _text = "", _fontSize = 12,
		}, Meta)
	end

	M.SetPoint = function(self, point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, rel, relPoint, x
		end
		local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		for i = #self._points, 1, -1 do
			if self._points[i].point == point then table.remove(self._points, i) end
		end
		self._points[#self._points + 1] = entry
	end
	M.ClearAllPoints = function(self) self._points = {} end
	M.SetAllPoints = function(self, rel)
		M.SetPoint(self, "TOPLEFT", rel)
		M.SetPoint(self, "BOTTOMRIGHT", rel)
	end
	M.SetSize = function(self, w, h) self._w, self._h = w, h end
	M.SetWidth = function(self, w) self._w = w end
	M.SetHeight = function(self, h) self._h = h end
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
		if self._h then
			return self._h
		end
		local top, bottom
		for i = 1, #self._points do
			local p = self._points[i]
			if p.point:find("TOP", 1, true) then
				top = p
			elseif p.point:find("BOTTOM", 1, true) then
				bottom = p
			end
		end
		if top and bottom and top.rel and top.rel.GetHeight then
			return (top.rel:GetHeight() + top.y) - bottom.y
		end
		return 0
	end
	M.GetParent = function(self) return self._parent end
	M.SetShown = function(self, on) self._shown = on and true or false end
	M.Show = function(self) self._shown = true end
	M.Hide = function(self) self._shown = false end
	M.IsShown = function(self) return self._shown == true end
	M.IsVisible = function(self) return self._shown == true end
	M.SetScript = function(self, name, fn) self._scripts[name] = fn end
	M.GetScript = function(self, name) return self._scripts[name] end
	M.HookScript = function(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	M.SetText = function(self, text) self._text = tostring(text or "") end
	M.GetText = function(self) return self._text end
	M.SetFont = function(self, path, size, flags)
		self._fontPath, self._fontSize, self._fontFlags = path, tonumber(size) or self._fontSize, flags
	end
	M.GetFont = function(self) return self._fontPath or "font", self._fontSize or 12, self._fontFlags or "" end
	M.GetStringWidth = function(self) return #self._text * CHAR_W * Scale() end
	M.GetStringHeight = function(self) return (self._fontSize or 12) + 2 end
	M.SetJustifyH = Noop
	M.SetWordWrap = Noop
	M.SetTextColor = Noop
	M.SetAlpha = Noop
	M.SetTexture = Noop
	M.SetTexCoord = Noop
	M.EnableMouse = Noop
	M.RegisterForClicks = Noop
	M.SetFrameLevel = Noop
	M.GetFrameLevel = function() return 1 end
	M.GetEffectiveScale = function() return 1 end
	M.SetFocus = Noop
	M.ClearFocus = Noop
	M.HasFocus = function() return false end
	M.SetCursorPosition = Noop
	M.HighlightText = Noop
	M.CreateFontString = function(self) return NewObj("FontString", self) end
	M.CreateTexture = function(self) return NewObj("Texture", self) end
	M.CreateMaskTexture = M.CreateTexture

	local function Fire(obj, name, ...)
		local script = obj._scripts and obj._scripts[name]
		if script then
			script(obj, ...)
		end
		for _, fn in ipairs((obj._hooks and obj._hooks[name]) or {}) do
			fn(obj, ...)
		end
	end

	local ITEMS = {
		[5201] = { name = "Adamantite Ore from the deep mountain veins of Nagrand and beyond", quality = 2, icon = 134400, lowest = 800, market = 1000 },
		[5202] = { name = "Adamantite Powder of the Shattered Halls and the Netherstorm", quality = 1, icon = 134401, lowest = 500, market = 800 },
		[5203] = { name = "Adamantite Bar of the Burning Crusade craftsmen", quality = 1, icon = 134402, lowest = 2000, market = 2500 },
		[5204] = { name = "Adamantite Frame of the Engineers of Outland", quality = 2, icon = 134403, lowest = 1500, market = 2000 },
		-- Copper: the client's "Barra" (a bar) is what a player finds by "lingote"; a soulbound one; a shared name.
		[5205] = { name = "Barra de cobre", quality = 1, icon = 134404, lowest = 40, market = 60 },
		[5206] = { name = "Mena de cobre", quality = 1, icon = 134405, lowest = 20, market = 30 },
		[5207] = { name = "Cobre puro", quality = 2, icon = 134406, lowest = 90, market = 120 },
		[5208] = { name = "Hilo de cobre", quality = 1, icon = 134407, lowest = 5, market = 8, bind = 1 },
		[5209] = { name = "Mena de cobre", quality = 1, icon = 134405, lowest = 22, market = 31 },
		[5210] = { name = "Vena de cobre I", quality = 1, icon = 134408, lowest = 11, market = 12 },
		[5211] = { name = "Vena de cobre II", quality = 1, icon = 134408, lowest = 12, market = 13 },
		[5212] = { name = "Vena de cobre III", quality = 1, icon = 134408, lowest = 13, market = 14 },
		[5213] = { name = "Vena de cobre IV", quality = 1, icon = 134408, lowest = 14, market = 15 },
		[5214] = { name = "Vena de cobre V", quality = 1, icon = 134408, lowest = 15, market = 16 },
		[5215] = { name = "Vena de cobre VI", quality = 1, icon = 134408, lowest = 16, market = 17 },
	}

	-- opts.real: the real ItemCatalog.SearchSellable over the records of ITEMS (stored in a throwaway AgioItemDB), counted.
	-- Otherwise a stub over ITEMS. opts.browse: the browse index is stub-able (Peek, StartPrewarm), restored afterwards.
	local function Env(fn, opts)
		local saved = {
			create = _G.CreateFrame, parent = _G.UIParent, time = _G.GetTime,
			itemGet = Agio.ItemCatalog.Get, itemSearch = Agio.ItemCatalog.SearchSellable, itemDb = _G.AgioItemDB,
			bPeek = Agio.MODULES.BrowseIndex.Peek, bPrewarm = Agio.MODULES.BrowseIndex.StartPrewarm,
			itemReady = Agio.ItemCatalog.IsIndexReady, infoName = Agio.ItemInfo.Name,
			infoRequest = Agio.ItemInfo.Request, ref = Agio.PriceEngine.GetReference,
			house = Agio.AH.GetOpenHouseKey, browse = Agio.AH.IsBrowse,
			showBuy = Agio.UI.AHFrame.ShowBuyItem, getBuy = Agio.UI.AHFrame.GetBuyItemId,
			entries = PriceRefresh.Entries, notify = Agio.Kit.Notify,
			lang = Agio.Config.Get("uiLanguage"), off = Agio.Config.Get("uiFontOffset"),
		}
		local searchCalls = 0
		local names = {}
		for id, rec in pairs(ITEMS) do names[id] = rec.name end
		_G.CreateFrame = function(kind, _, parent) return NewObj(kind, parent) end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil)
		_G.GetTime = function() return 1000 end
		Agio.Kit.Notify = function() end
		Agio.ItemCatalog.Get = function(id)
			local rec = ITEMS[tonumber(id)]
			return rec and { name = rec.name, quality = rec.quality, icon = rec.icon } or nil
		end
		Agio.ItemInfo.Name = function(id)
			local rec = ITEMS[tonumber(id)]
			return rec and rec.name or nil
		end
		Agio.ItemInfo.Request = Noop
		Agio.ItemCatalog.IsIndexReady = function() return true end
		Agio.ItemCatalog.SearchSellable = function(text, o)
			searchCalls = searchCalls + 1
			local out = {}
			local matcher = Agio.ItemMatch
			for id, rec in pairs(ITEMS) do
				if matcher.Matches(rec.name, text) and not (o and o.exclude and o.exclude(id)) then
					out[#out + 1] = { id = id, name = rec.name, quality = rec.quality, icon = rec.icon }
				end
			end
			table.sort(out, function(a, b) return a.id < b.id end)
			local total = #out
			local limit = o and o.limit
			if limit and #out > limit then
				while #out > limit do out[#out] = nil end
			end
			return out, total
		end
		if opts and opts.real then
			_G.AgioItemDB = { schema = 1, items = {} }
			for id, rec in pairs(ITEMS) do
				_G.AgioItemDB.items[id] = Catalog.Pack({ name = rec.name, quality = rec.quality, icon = rec.icon, bindType = rec.bind or 0 })
			end
			Catalog.ResetForTests()
			Catalog.BuildIndex()
			Catalog.SearchSellable = function(text, o)
				searchCalls = searchCalls + 1
				return REAL_SEARCH(text, o)
			end
		end
		Agio.PriceEngine.GetReference = function(key, opts)
			local id = tonumber(tostring(key):match("(%d+)"))
			local rec = id and ITEMS[id]
			if not rec then return nil, nil, "none" end
			if type(opts) == "table" and opts.market then
				return rec.market, nil, "typical"
			end
			return rec.lowest, nil, "lowest"
		end
		Agio.AH.GetOpenHouseKey = function() return "horde" end
		Agio.AH.IsBrowse = function() return false end
		Agio.UI.AHFrame.GetBuyItemId = function() return nil end
		Agio.UI.AHFrame.ShowBuyItem = function() return true end
		PriceRefresh.Entries = function() return {} end
		Theme.Menu.Hide()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
		local telas = Model.CreateList("Telas")
		Agio.db.windowLayout.quickList = { activeList = telas.id }
		Agio.Config.Set("uiLanguage", "es")
		Agio.Config.Set("uiFontOffset", 1)

		-- The browse index is stubbed for the whole run: no index until a test sets one; StartPrewarm only records its callback.
		Quick.ResetSuggestionsForTests()
		local browseIndex, prewarmCalls, prewarmCb = nil, 0, nil
		Agio.MODULES.BrowseIndex.Peek = function() return browseIndex end
		Agio.MODULES.BrowseIndex.StartPrewarm = function(cb)
			prewarmCalls = prewarmCalls + 1
			prewarmCb = cb
		end

		local function CloseWindow()
			local w = Quick.WindowForTests()
			if w and w.frame:IsShown() then
				w.frame:Hide()
				Fire(w.frame, "OnHide")
			end
		end
		local function Snapshot()
			local w = Quick.WindowForTests()
			local out = {}
			for i = 1, #w.suggestionRows do
				local row = w.suggestionRows[i]
				if row:IsShown() and row._hit then
					out[#out + 1] = { id = row._hit.id, name = row._name:GetText() }
				end
			end
			return { rows = out, shown = w.suggestions:IsShown() }
		end
		local function OpenSearch(text)
			local w = Quick.WindowForTests()
			w.search:SetText(text)
			Fire(w.search, "OnTextChanged", true)
			return Snapshot()
		end
		local function SearchCalls() return searchCalls end
		local function ResetSearchCalls() searchCalls = 0 end

		local ok, err = pcall(function()
			Quick.Show()
			fn({
				Snapshot = Snapshot, OpenSearch = OpenSearch, CloseWindow = CloseWindow,
				SearchCalls = SearchCalls, ResetSearchCalls = ResetSearchCalls,
				Window = function() return Quick.WindowForTests() end,
				Fire = Fire, active = telas,
				SetIndex = function(index) browseIndex = index end,
				PrewarmCalls = function() return prewarmCalls end,
				FirePrewarm = function()
					local cb = prewarmCb
					prewarmCb = nil
					if cb then cb() end
				end,
			})
		end)
		-- A prewarm callback still waiting is run now: the browse index flag of the window is cleared for the next test.
		if prewarmCb then
			local cb = prewarmCb
			prewarmCb = nil
			browseIndex = browseIndex or { byId = {}, entries = {} }
			cb()
		end
		local w = Quick.WindowForTests()
		if w and w.search then
			w.search:SetText("")
			Fire(w.search, "OnTextChanged", true)
		end
		CloseWindow()
		Theme.Menu.Hide()
		_G.CreateFrame, _G.UIParent, _G.GetTime = saved.create, saved.parent, saved.time
		Agio.ItemCatalog.Get, Agio.ItemCatalog.SearchSellable = saved.itemGet, saved.itemSearch
		if opts and opts.real then
			_G.AgioItemDB = saved.itemDb
			Catalog.ResetForTests()
		end
		Agio.MODULES.BrowseIndex.Peek, Agio.MODULES.BrowseIndex.StartPrewarm = saved.bPeek, saved.bPrewarm
		Agio.ItemCatalog.IsIndexReady = saved.itemReady
		Agio.ItemInfo.Name, Agio.ItemInfo.Request = saved.infoName, saved.infoRequest
		Agio.PriceEngine.GetReference = saved.ref
		Agio.AH.GetOpenHouseKey, Agio.AH.IsBrowse = saved.house, saved.browse
		Agio.UI.AHFrame.ShowBuyItem, Agio.UI.AHFrame.GetBuyItemId = saved.showBuy, saved.getBuy
		PriceRefresh.Entries = saved.entries
		Agio.Kit.Notify = saved.notify
		Agio.Config.Set("uiLanguage", saved.lang or "es")
		Agio.Config.Set("uiFontOffset", saved.off or 1)
		Text.Refresh()
		if not ok then error(err, 0) end
	end

	local SEARCH = "adamantite"

	local function Same(a, b)
		if type(a) ~= type(b) then return false end
		if type(a) ~= "table" then return a == b end
		for k, v in pairs(a) do
			if not Same(v, b[k]) then return false end
		end
		for k in pairs(b) do
			if a[k] == nil then return false end
		end
		return true
	end

	local function Format(value)
		if type(value) == "table" then
			local bits = {}
			for k, v in pairs(value) do bits[#bits + 1] = tostring(k) .. "=" .. Format(v) end
			table.sort(bits)
			return "{" .. table.concat(bits, ",") .. "}"
		end
		return tostring(value)
	end

	local function AssertSnapEq(actual, expected, label)
		if not Same(actual, expected) then
			error(label .. "\nexpected " .. Format(expected) .. "\n     got " .. Format(actual), 2)
		end
	end

	Test("Quick list suggestions #140: a width-only change cuts the open names again and matches a fresh search, with no new search", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(340)
			env.Fire(w.frame, "OnSizeChanged")
			local before = env.OpenSearch(SEARCH)
			AssertTrue(before.shown and #before.rows > 0, "the suggestions open with the initial search")
			env.ResetSearchCalls()
			w.frame:SetWidth(300)
			env.Fire(w.frame, "OnSizeChanged")
			local after = env.Snapshot()
			AssertEq(env.SearchCalls(), 0, "resizing runs no new search")
			AssertTrue(after.rows[1].name ~= before.rows[1].name,
				"the narrower window cuts the suggestion name shorter: " .. before.rows[1].name .. " | " .. after.rows[1].name
				.. " fw=" .. tostring(w.frame:GetWidth()) .. " sw=" .. tostring(w.suggestions:GetWidth()))
			local fresh = env.OpenSearch(SEARCH)
			AssertSnapEq(after, fresh, "the open suggestions match a fresh search layout at the new width")
		end)
	end)

	Test("Quick list suggestions #140: a height-only change leaves the open names as they were, with no new search", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(340)
			env.Fire(w.frame, "OnSizeChanged")
			local before = env.OpenSearch(SEARCH)
			AssertTrue(before.shown and #before.rows > 0, "the suggestions open with the initial search")
			env.ResetSearchCalls()
			w.frame:SetHeight(640)
			env.Fire(w.frame, "OnSizeChanged")
			local after = env.Snapshot()
			AssertEq(env.SearchCalls(), 0, "a height change runs no new search")
			AssertSnapEq(after, before, "a height change leaves the suggestion names as they were")
			local fresh = env.OpenSearch(SEARCH)
			AssertSnapEq(after, fresh, "the names match a fresh search layout at the same width and text size")
		end)
	end)

	Test("Quick list suggestions #140: a text size change cuts the open names again and matches a fresh search, with no new search", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(300)
			env.Fire(w.frame, "OnSizeChanged")
			local before = env.OpenSearch(SEARCH)
			AssertTrue(before.shown and #before.rows > 0, "the suggestions open with the initial search")
			env.ResetSearchCalls()
			Agio.Config.Set("uiFontOffset", 4)
			Text.Refresh()
			local after = env.Snapshot()
			AssertEq(env.SearchCalls(), 0, "a text size change runs no new search")
			AssertTrue(after.rows[1].name ~= before.rows[1].name, "the larger text cuts the suggestion name shorter")
			local fresh = env.OpenSearch(SEARCH)
			AssertSnapEq(after, fresh, "the open suggestions match a fresh search layout at the new text size")
		end)
	end)

	-- The real search over the stored copper records (opts.real): the synonym, the ranking, the window and the wheel.
	local function SuggestionNames(w)
		local out = {}
		for i = 1, #w.suggestionRows do
			local row = w.suggestionRows[i]
			if row:IsShown() and row._hit then
				out[#out + 1] = row._name:GetText()
			end
		end
		return out
	end

	Test("Quick list suggestions #195: lingote de cobre finds Barra de cobre, the client's name, through the real search", function()
		Env(function(env)
			local w = env.Window()
			local snap = env.OpenSearch("lingote de cobre")
			AssertTrue(snap.shown and #snap.rows == 1, "one sellable bar matches the synonym")
			AssertEq(snap.rows[1].name, "Barra de cobre", "the client's name of the bar")
			AssertEq(w.suggestionCount:IsShown(), false, "no counter for a single row")
		end, { real = true })
	end)

	Test("Quick list suggestions #195: the wheel moves the window one row a notch, clamped, the counter shows the true total, no search runs", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(340)
			env.Fire(w.frame, "OnSizeChanged")
			local first = env.OpenSearch("cobre")
			AssertEq(#first.rows, 5, "five rows shown")
			AssertEq(w.suggestionCount:GetText(), "1–5 / 10", "the counter: first, last, total (the soulbound one is left out)")
			AssertEq(w.suggestionCount:IsShown(), true, "the counter shows over five")
			env.ResetSearchCalls()
			env.Fire(w.suggestions, "OnMouseWheel", -1)
			local second = env.Snapshot()
			AssertEq(env.SearchCalls(), 0, "the wheel runs no search")
			AssertEq(w.suggestionCount:GetText(), "2–6 / 10", "one row down")
			AssertEq(second.rows[1].name, first.rows[2].name, "the window starts at the second row")
			for _ = 1, 6 do
				env.Fire(w.suggestionRows[1], "OnMouseWheel", -1)
			end
			AssertEq(w.suggestionCount:GetText(), "6–10 / 10", "clamped at the last page")
			env.Fire(w.suggestions, "OnMouseWheel", 1)
			AssertEq(w.suggestionCount:GetText(), "5–9 / 10", "one row up")
			AssertEq(env.SearchCalls(), 0, "still no search")
		end, { real = true })
	end)

	Test("Quick list suggestions #195: Enter adds the first row shown after the window moved; a click adds its own row", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(340)
			env.Fire(w.frame, "OnSizeChanged")
			env.OpenSearch("cobre")
			env.Fire(w.suggestions, "OnMouseWheel", -1)
			env.Fire(w.search, "OnEnterPressed")
			AssertEq(Model.ListHasItem(env.active, 5205), true, "Enter adds the first visible row (Barra de cobre)")
			AssertEq(Model.ListHasItem(env.active, 5207), false, "the first hit of the search (Cobre puro) is not added")
			env.OpenSearch("cobre")
			env.Fire(w.suggestionRows[2], "OnClick")
			AssertEq(Model.ListHasItem(env.active, 5206), true, "a click adds the row it is on (Mena de cobre, id 5206)")
			AssertEq(Model.ListHasItem(env.active, 5209), false, "the other row with the same name is not added")
		end, { real = true })
	end)

	Test("Quick list suggestions #195: a missing browse index is asked once, and BROWSE_INDEX_CHANGED draws the open search again, keeping the window", function()
		Env(function(env)
			local w = env.Window()
			w.frame:SetWidth(340)
			env.Fire(w.frame, "OnSizeChanged")
			env.OpenSearch("cobre")
			AssertEq(env.PrewarmCalls(), 1, "no index yet: one prewarm is asked")
			env.OpenSearch("cobre")
			AssertEq(env.PrewarmCalls(), 1, "not asked again while it waits")
			env.Fire(w.suggestions, "OnMouseWheel", -1)
			AssertEq(w.suggestionCount:GetText(), "2–6 / 10", "the window is at the second row")
			env.SetIndex({ byId = { [5205] = { id = 5205 } }, entries = {} })
			env.ResetSearchCalls()
			Agio.Events.Emit("BROWSE_INDEX_CHANGED", 0)
			AssertEq(env.SearchCalls(), 1, "the open search runs again once")
			AssertEq(w.suggestionCount:GetText(), "2–6 / 10", "the window keeps its offset")
			local snap = env.Snapshot()
			AssertEq(snap.rows[1].name, "Cobre puro", "the known Barra de cobre now ranks first, so the window starts at the second")
			env.FirePrewarm()
			AssertEq(env.SearchCalls(), 2, "the prewarm callback draws the open search again too")
		end, { real = true })
	end)
end
