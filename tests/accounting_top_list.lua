-- Offline tests of "Lo que más deja" in the accounting Visión general (Agio_Accounting/UI/SummaryTab.lua): the list shows as
-- many rows as its height holds, the wheel and the slim bar reach the rest (the last item at the bottom), a resize redraws with
-- the right rows and a valid offset, a new period or character goes back to the top while a refresh keeps the position, a
-- reused row takes the colour of its item (a name the client has not cached gets the neutral colour), the list is empty
-- without a sale, a long name is cut and its item tooltip shows on hover, the bars grow only when the section opens, and
-- 2 000 items draw only the rows in view. The figures are replaced by fixed sets, as in dashboard_qa2.lua. Loaded by
-- tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	assert(loadfile("Agio/UI/ChartWidget.lua"))()

	local ROW = 28 -- the prototype's row step of the list (TOP_ROW_STEP)

	-- The text as the client draws it: colour codes are not part of the width.
	local function PlainText(s)
		return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	-- A recording frame stub: texts, colours, anchors, sizes, visibility and scripts are kept; every other method does nothing.
	local function Widget(kind, parent)
		local w = { _kind = kind, _parent = parent, _text = "", _points = {}, _children = {}, _scripts = {}, _shown = true }
		if parent and parent._children then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then
					return function(self) return Widget("FontString", self) end
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" then
					return function(self) return Widget("Texture", self) end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return 6 * #PlainText(self._text) end end
				if k == "SetTextColor" then return function(self, r, g, b, a) self._rgb = { r, g, b, a } end end
				if k == "SetPoint" then return function(self, ...) self._points[#self._points + 1] = { ... } end end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetTop" or k == "GetRight" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetEffectiveScale" or k == "GetScale" then return function() return 1 end end
				if k == "IsMouseOver" then return function() return false end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				if k == "SetScript" or k == "HookScript" then return function(self, name, fn) self._scripts[name] = fn end end
				if k == "GetScript" then return function(self, name) return self._scripts[name] end end
				return function() end
			end,
		})
	end

	-- Every frame under `frame` (itself included), in creation order.
	local function Walk(frame, out)
		out = out or {}
		out[#out + 1] = frame
		for i = 1, #frame._children do
			Walk(frame._children[i], out)
		end
		return out
	end

	-- The rows of the list in view, top to bottom: the pooled rows that are shown, sorted by their y (the TOPLEFT anchor).
	local function ShownRows(list)
		local rows = {}
		for _, c in ipairs(list._children) do
			if c.name and c.gain and c._shown then
				rows[#rows + 1] = c
			end
		end
		local function YOf(row)
			for _, p in ipairs(row._points) do
				if p[1] == "TOPLEFT" then
					return p[5]
				end
			end
			return nil
		end
		table.sort(rows, function(a, b) return YOf(a) > YOf(b) end)
		return rows
	end

	local function NamesOf(list)
		local rows, names = ShownRows(list), {}
		for i = 1, #rows do
			names[i] = rows[i].name._text
		end
		return names
	end

	local function YOfRow(row)
		for _, p in ipairs(row._points) do
			if p[1] == "TOPLEFT" then
				return p[5]
			end
		end
		return nil
	end

	-- Every row in view lies inside the list: its top is at or below the list's top and its bottom at or above the list's bottom.
	local function AllInside(list, msg)
		local rows = ShownRows(list)
		for i = 1, #rows do
			local y = YOfRow(rows[i])
			AssertTrue(y <= 0 and y - ROW >= -(list._h or 200), msg .. ": row " .. i .. " at " .. tostring(y) .. " is inside the list")
		end
	end

	-- The figures of one period: `n` items, the best first, each with a sale and a gain (n+1-k)*100.
	local function Items(n, prefix)
		local top = {}
		for k = 1, n do
			top[k] = { itemKey = "i:" .. (1000 + k), name = string.format("%s%04d", prefix or "Item ", k), sold = 1, gain = (n + 1 - k) * 100 }
		end
		return top
	end

	local function FiguresOf(top)
		local net = 0
		for i = 1, #top do
			net = net + top[i].gain
		end
		return {
			period = { key = "7D", seconds = 7 * 86400 },
			since = 0,
			now = 0,
			rows = (#top > 0) and { {} } or {},
			totals = { sales = net, nSales = #top, purchases = 0, nPurchases = 0, expenses = 0, net = net, expired = 0 },
			previous = { sales = 0, nSales = 0, purchases = 0, nPurchases = 0, expenses = 0, net = 0, expired = 0 },
			counts = { all = #top, sale = #top, buy = 0, mail = 0, fee = 0, exp = 0, other = 0 },
			items = {},
			top = top,
			chars = {},
		}
	end

	-- Builds the section in a host with the figures the test sets; the list is the frame that takes the wheel.
	local function WithSection(fn)
		local prev = {
			create = _G.CreateFrame,
			build = Agio.AccountingWindow.Build,
			series = Agio.Accounting.GetGoldSeries,
			quality = Agio.ItemInfo and Agio.ItemInfo.Quality,
			progress = Agio.Motion.Progress,
			tooltip = Agio.Kit.ShowItemTooltip,
		}
		local state = { figs = FiguresOf({}), progressCalls = 0, tooltipItem = nil }
		_G.CreateFrame = function(kind, _, parent) return Widget(kind, parent) end
		Agio.Accounting.GetGoldSeries = function() return {} end
		Agio.AccountingWindow.Build = function() return state.figs end
		Agio.Motion.Progress = function() state.progressCalls = state.progressCalls + 1 end
		Agio.Kit.ShowItemTooltip = function(_, item)
			state.tooltipItem = item
			return true
		end
		local ok, err = pcall(function()
			local host = Widget("Frame")
			local ctx = { period = "7D", char = "all" }
			ctx.getPeriod = function() return ctx.period end
			ctx.getCharacter = function() return ctx.char end
			local view = Agio.UI.SummaryTab.Create(host, ctx)
			local lists = {}
			for _, f in ipairs(Walk(host)) do
				if f._scripts.OnMouseWheel then
					lists[#lists + 1] = f
				end
			end
			AssertEq(#lists, 1, "one list takes the wheel")
			local list = lists[1]
			list._h = 280
			fn({ host = host, view = view, ctx = ctx, list = list, state = state })
		end)
		_G.CreateFrame = prev.create
		Agio.AccountingWindow.Build = prev.build
		Agio.Accounting.GetGoldSeries = prev.series
		if Agio.ItemInfo then Agio.ItemInfo.Quality = prev.quality end
		Agio.Motion.Progress = prev.progress
		Agio.Kit.ShowItemTooltip = prev.tooltip
		if not ok then
			error(err, 0)
		end
	end

	local function Wheel(list, delta)
		list._scripts.OnMouseWheel(list, delta)
	end

	-- The name of the item at the top of the list in view.
	local function FirstName(list)
		return NamesOf(list)[1]
	end

	Test("Top list: more than five items fill the panel with the rows its height holds, the wheel reaches the last one", function()
		WithSection(function(s)
			s.state.figs = FiguresOf(Items(12))
			s.view.Refresh()
			AssertEq(#ShownRows(s.list), 10, "280 px hold ten rows of 28 px, not five")
			AssertEq(NamesOf(s.list)[1], "Item 0001", "the best item is at the top")
			AssertEq(NamesOf(s.list)[10], "Item 0010", "the tenth best is the last row in view")
			AllInside(s.list, "at rest")
			Wheel(s.list, -100)
			local names = NamesOf(s.list)
			AssertEq(#names, 10, "still ten rows in view after the wheel")
			AssertEq(names[1], "Item 0003", "the bar stops at the last full page: the first row in view")
			AssertEq(names[#names], "Item 0012", "the last item is at the bottom")
			AllInside(s.list, "at the bottom")
			Wheel(s.list, 100)
			AssertEq(FirstName(s.list), "Item 0001", "the wheel up goes back to the top")
		end)
	end)

	Test("Top list: a resize redraws with the right number of rows and keeps the offset valid", function()
		WithSection(function(s)
			s.state.figs = FiguresOf(Items(12))
			s.view.Refresh()
			Wheel(s.list, -100)
			AssertEq(FirstName(s.list), "Item 0003", "scrolled to the bottom before the resize")
			s.list._h = 140
			s.list._scripts.OnSizeChanged(s.list, 300, 140)
			local names = NamesOf(s.list)
			AssertEq(#names, 5, "140 px hold five rows")
			AssertEq(names[1], "Item 0003", "the offset stays: it is still valid for the smaller list")
			AssertEq(names[5], "Item 0007", "the last row in view")
			AllInside(s.list, "smaller list")
			s.list._h = 600
			s.list._scripts.OnSizeChanged(s.list, 300, 600)
			AssertEq(#NamesOf(s.list), 12, "600 px hold all twelve rows")
			AssertEq(FirstName(s.list), "Item 0001", "the list is not taller than its rows: the offset goes back to zero")
			AllInside(s.list, "taller list")
		end)
	end)

	Test("Top list: a new period or character goes back to the top, a refresh of the same one keeps the position", function()
		WithSection(function(s)
			s.state.figs = FiguresOf(Items(12))
			s.view.Refresh()
			Wheel(s.list, -100)
			AssertEq(FirstName(s.list), "Item 0003", "scrolled to the bottom")
			s.view.Refresh()
			AssertEq(FirstName(s.list), "Item 0003", "a refresh of the same period and character keeps the position")
			s.ctx.period = "30D"
			s.view.Refresh()
			AssertEq(FirstName(s.list), "Item 0001", "a new period starts at the top")
			Wheel(s.list, -100)
			s.ctx.char = "Ana-realm"
			s.view.Refresh()
			AssertEq(FirstName(s.list), "Item 0001", "a new character starts at the top")
		end)
	end)

	Test("Top list: a reused row takes the colour of its item, and the neutral colour when the client has not cached it", function()
		WithSection(function(s)
			local quality = Agio.ItemInfo and Agio.ItemInfo.Quality
			if Agio.ItemInfo then
				Agio.ItemInfo.Quality = function(source)
					if source == "i:2589" then return 3 end
					return nil
				end
			end
			local ok, err = pcall(function()
				s.state.figs = FiguresOf({ { itemKey = "i:2589", name = "Linen Cloth", sold = 1, gain = 300 } })
				s.view.Refresh()
				local first = ShownRows(s.list)[1]
				local qr, qg, qb = Agio.Theme.QualityColor(3)
				AssertEq(first.name._rgb[1], qr, "the cached item takes its quality colour")
				AssertEq(first.name._rgb[2], qg, "the quality colour, green")
				AssertEq(first.name._rgb[3], qb, "the quality colour, blue")
				s.state.figs = FiguresOf({ { itemKey = "i:9999", name = "Other", sold = 1, gain = 200 } })
				s.view.Refresh()
				local reused = ShownRows(s.list)[1]
				AssertTrue(reused == first, "the same pooled row shows the next item")
				local tok = Agio.Theme.Token("text")
				AssertEq(reused.name._rgb[1], tok[1], "the reused row takes the neutral colour, not the old quality colour")
				AssertEq(reused.name._rgb[2], tok[2], "neutral green")
				AssertEq(reused.name._rgb[3], tok[3], "neutral blue")
				AssertTrue(reused.name._rgb[1] ~= qr or reused.name._rgb[3] ~= qb, "the colour really changed")
			end)
			if Agio.ItemInfo then Agio.ItemInfo.Quality = quality end
			if not ok then error(err, 0) end
		end)
	end)

	Test("Top list: without a sale the list is empty and its empty text shows, and it fills again with the next sale", function()
		WithSection(function(s)
			s.state.figs = FiguresOf({})
			s.view.Refresh()
			AssertEq(#ShownRows(s.list), 0, "no row without a sale")
			local emptyText = Agio.Strings.T("accounting_window", "top_empty")
			local shownEmpty = false
			for _, f in ipairs(Walk(s.host)) do
				if f.text and f.text._text == emptyText and f._shown then
					shownEmpty = true
				end
			end
			AssertTrue(shownEmpty, "the empty text of the list shows")
			s.state.figs = FiguresOf(Items(3))
			s.view.Refresh()
			AssertEq(#ShownRows(s.list), 3, "three rows once there is a sale")
		end)
	end)

	Test("Top list: a long name is cut with an ellipsis in its column and its item tooltip shows on hover", function()
		WithSection(function(s)
			local full = "Un nombre de objeto muy largo para la prueba del corte"
			s.state.figs = FiguresOf({ { itemKey = "i:2589", name = full, sold = 1, gain = 300 } })
			s.view.Refresh()
			local row = ShownRows(s.list)[1]
			AssertTrue(row.name._text ~= full and #row.name._text < #full, "the name is cut to its column")
			AssertTrue(row.name._text:find("…", 1, true) ~= nil or row.name._text:find("...", 1, true) ~= nil, "the cut name ends with an ellipsis")
			row._scripts.OnEnter(row)
			AssertTrue(s.state.tooltipItem ~= nil and s.state.tooltipItem.itemID == 2589, "the hover shows the item tooltip of the item")
		end)
	end)

	Test("Top list: the bars grow only when the section opens, not on each scroll step", function()
		WithSection(function(s)
			s.state.figs = FiguresOf(Items(12))
			s.view.Refresh()
			AssertEq(s.state.progressCalls, 0, "a refresh alone does not grow the bars")
			s.host._scripts.OnShow(s.host)
			local afterOpen = s.state.progressCalls
			AssertEq(afterOpen, 10, "the ten rows in view grow once when the section opens")
			Wheel(s.list, -100)
			AssertEq(s.state.progressCalls, afterOpen, "a scroll step does not grow the bars again")
			s.view.Refresh()
			AssertEq(s.state.progressCalls, afterOpen, "nor does a refresh of the same figures")
		end)
	end)

	Test("Top list: 2 000 different items draw only the rows in view from a pool", function()
		WithSection(function(s)
			s.state.figs = FiguresOf(Items(2000))
			s.view.Refresh()
			AssertEq(#ShownRows(s.list), 10, "only the ten rows in view are shown")
			local pooled = 0
			for _, c in ipairs(s.list._children) do
				if c.name and c.gain then
					pooled = pooled + 1
				end
			end
			AssertTrue(pooled <= 11, "the pool holds the rows in view, not one per item: " .. pooled)
			AssertEq(NamesOf(s.list)[1], "Item 0001", "the best of the 2 000 first")
			Wheel(s.list, -100000)
			local names = NamesOf(s.list)
			AssertEq(#names, 10, "still ten rows at the end of the list")
			AssertEq(names[#names], "Item 2000", "the last of the 2 000 at the bottom")
			local after = 0
			for _, c in ipairs(s.list._children) do
				if c.name and c.gain then
					after = after + 1
				end
			end
			AssertTrue(after <= 11, "the pool does not grow while scrolling: " .. after)
			AllInside(s.list, "2 000 items at the bottom")
		end)
	end)
end
