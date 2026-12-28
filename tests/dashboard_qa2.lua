-- Offline tests of the accounting Dashboard (Contabilidad, prototype section A): Visión general opens on the 7-day period and
-- its four KPI cards show the figures under their labels, the Objetos table reads the Dashboard period and shows its short
-- headers (es and en), the purchase label and the market labels, the gold chart's hover readout (time and gold) on every
-- range, and the tab registry of the window (a tab registered after the window was built is not built in that session).
-- The views read their figures through Agio.AccountingWindow.Build, which these tests replace with a fixed figure set, so the
-- numbers on screen do not depend on the data of the other tests. Loaded by tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	assert(loadfile("Agio/UI/ChartWidget.lua"))()
	assert(loadfile("Agio/UI/DashboardFrame.lua"))()

	-- The text as the client draws it: colour codes are not part of the width.
	local function PlainText(s)
		return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	-- A recording frame stub: texts, anchors, sizes, visibility and scripts are kept; every other method does nothing.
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
				if k == "CreateLine" then
					return function() return nil end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return 6 * #PlainText(self._text) end end
				if k == "SetJustifyH" then return function(self, v) self._justify = v end end
				if k == "GetStringHeight" then return function() return 12 end end
				if k == "SetPoint" then return function(self, ...) self._points[#self._points + 1] = { ... } end end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetTop" or k == "GetRight" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetEffectiveScale" or k == "GetScale" then return function() return 1 end end
				if k == "IsMouseOver" then return function() return true end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				if k == "SetScript" then return function(self, name, fn) self._scripts[name] = fn end end
				if k == "HookScript" then
					return function(self, name, fn)
						local prev = self._scripts[name]
						self._scripts[name] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "GetScript" then return function(self, name) return self._scripts[name] end end
				return function() end
			end,
		})
	end

	-- Every text of a frame and of its children, in creation order.
	local function AllTexts(frame, out)
		out = out or {}
		if frame._kind == "FontString" then
			out[#out + 1] = frame
		end
		for i = 1, #frame._children do
			AllTexts(frame._children[i], out)
		end
		return out
	end

	-- True when some text of the frame is exactly `text`.
	local function HasText(frame, text)
		local list = AllTexts(frame)
		for i = 1, #list do
			if list[i]._text == text then
				return true
			end
		end
		return false
	end

	-- True when some text of the frame contains the plain text `part`.
	local function AnyTextContains(frame, part)
		local list = AllTexts(frame)
		for i = 1, #list do
			if list[i]._text:find(part, 1, true) then
				return true
			end
		end
		return false
	end

	-- The figures the window reads for every period: one sale of 20 gold for a purchase of 5 gold, one item, no previous
	-- period with data. The net result is 15 gold.
	local SALE_TOTAL, PURCHASE_TOTAL = 200000, 50000
	local ITEM = {
		itemKey = "i:2589", name = "Linen Cloth", sold = 2, bought = 1, expired = 0, received = SALE_TOTAL, spent = PURCHASE_TOTAL,
		avgSale = SALE_TOTAL / 2, avgBuy = PURCHASE_TOTAL, margin = 300, gain = SALE_TOTAL - PURCHASE_TOTAL,
	}
	local FIGURES = {
		period = { key = "7D", seconds = 7 * 86400 },
		since = 0,
		now = 0,
		rows = {
			{ seq = 1, ts = 100, char = "Ana-realm", kind = "sale", cat = "sale", itemKey = ITEM.itemKey, name = ITEM.name,
				qty = 2, unit = SALE_TOTAL / 2, amount = SALE_TOTAL, total = SALE_TOTAL },
		},
		totals = { sales = SALE_TOTAL, nSales = 1, purchases = PURCHASE_TOTAL, nPurchases = 1, expenses = 0,
			net = SALE_TOTAL - PURCHASE_TOTAL, expired = 0 },
		previous = { sales = 0, nSales = 0, purchases = 0, nPurchases = 0, expenses = 0, net = 0, expired = 0 },
		counts = { all = 1, sale = 1, buy = 0, mail = 0, fee = 0, exp = 0, other = 0 },
		items = { ITEM },
		top = { ITEM },
		chars = {},
	}

	-- Replaces the window's figures for the duration of a case; every call records the period it was asked for.
	local function StubBuild(periods)
		Agio.AccountingWindow.Build = function(_, opts)
			periods[#periods + 1] = opts.period
			return FIGURES
		end
	end

	-- Runs fn with the given client locale and the stubs restored afterwards, even when fn fails.
	local function WithStubs(locale, fn)
		local prev = {
			locale = _G.GetLocale,
			create = _G.CreateFrame,
			cursor = _G.GetCursorPosition,
			uiparent = _G.UIParent,
			build = Agio.AccountingWindow.Build,
			goldSeries = Agio.Accounting.GetGoldSeries,
			currentGold = Agio.Accounting.GetCurrentGold,
			goldBreakdown = Agio.Accounting.GetGoldBreakdown,
		}
		_G.GetLocale = function() return locale end
		_G.CreateFrame = function(kind, _, parent) return Widget(kind, parent) end
		_G.UIParent = Widget("Frame")
		local ok, err = pcall(fn)
		_G.GetLocale = prev.locale
		_G.CreateFrame = prev.create
		_G.GetCursorPosition = prev.cursor
		_G.UIParent = prev.uiparent
		Agio.AccountingWindow.Build = prev.build
		Agio.Accounting.GetGoldSeries = prev.goldSeries
		Agio.Accounting.GetCurrentGold = prev.currentGold
		Agio.Accounting.GetGoldBreakdown = prev.goldBreakdown
		if not ok then
			error(err, 0)
		end
	end

	-- The context a section gets from the window: the period and the character it reads, and the aside host.
	local function SectionContext()
		return {
			getPeriod = function() return "7D" end,
			getCharacter = function() return "all" end,
			openSection = function() end,
			aside = Widget("Frame"),
		}
	end

	Test("Dashboard QA2: the Objetos table reads the Dashboard period and shows its short headers in Spanish and English", function()
		local expected = {
			esES = { "Objeto", "Vend.", "Comp.", "Venta prom.", "Compra prom.", "Margen", "Ganancia" },
			enUS = { "Item", "Sold", "Bought", "Avg. sale", "Avg. buy", "Margin", "Gain" },
		}
		for _, locale in ipairs({ "esES", "enUS" }) do
			WithStubs(locale, function()
				local periods = {}
				StubBuild(periods)
				local host = Widget("Frame")
				local items = Agio.UI.ItemsTab.Create(host, SectionContext())
				items.Refresh()
				AssertEq(periods[1], "7D", locale .. ": the Objetos table reads the Dashboard period")
				for _, text in ipairs(expected[locale]) do
					AssertTrue(HasText(host, text), locale .. ": the table shows the header " .. text)
				end
			end)
		end
	end)

	Test("Dashboard QA2: the Objetos purchase label reads Compra prom. (es) and Avg. buy (en), and the market labels follow", function()
		WithStubs("esES", function()
			AssertEq(Agio.Strings.T("accounting_window", "col_avg_cost"), "Compra prom.", "es: the purchase column")
			AssertEq(Agio.Strings.T("tooltip", "tip_market"), "Precio de mercado", "es: the tooltip market line")
			AssertEq(Agio.Strings.T("tooltip", "tip_min_today"), "Mínimo hoy en subasta", "es: the tooltip today's AH low")
		end)
		WithStubs("enUS", function()
			AssertEq(Agio.Strings.T("accounting_window", "col_avg_cost"), "Avg. buy", "en: the purchase column")
			AssertEq(Agio.Strings.T("tooltip", "tip_market"), "Market price", "en: the tooltip market line")
			AssertEq(Agio.Strings.T("tooltip", "tip_min_today"), "Today's AH low", "en: the tooltip today's AH low")
		end)
	end)

	-- The justification of the first text (a header or a cell) that reads `text`, nil when no text reads so.
	local function JustifyOfText(frame, text)
		local list = AllTexts(frame)
		for i = 1, #list do
			if list[i]._text == text then
				return list[i]._justify
			end
		end
		return nil
	end

	Test("Dashboard QA2: the Objetos table applies the acc grid's alignment to its headers and cells", function()
		WithStubs("esES", function()
			Agio.Config.Set("accColumnAlign", { sold = "l", balance = "c" })
			local ok, err = pcall(function()
				StubBuild({})
				local host = Widget("Frame")
				local items = Agio.UI.ItemsTab.Create(host, SectionContext())
				items.Refresh()
				AssertEq(JustifyOfText(host, "Objeto"), "LEFT", "the fixed item column is left-aligned")
				AssertEq(JustifyOfText(host, "Vend."), "LEFT", "the sold header follows the saved alignment")
				AssertEq(JustifyOfText(host, tostring(ITEM.sold)), "LEFT", "the sold cells follow the saved alignment")
				AssertEq(JustifyOfText(host, "Ganancia"), "CENTER", "the gain header is centred")
				AssertEq(JustifyOfText(host, "Comp."), "RIGHT", "a column with no saved alignment is right-aligned")
			end)
			Agio.Config.Set("accColumnAlign", {})
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Dashboard QA2: Visión general opens on the 7-day period, and its cards show the figures under their labels", function()
		WithStubs("enUS", function()
			local named = {}
			_G.CreateFrame = function(kind, name, parent)
				local w = Widget(kind, parent)
				if name then
					named[name] = w
				end
				return w
			end
			local periods = {}
			StubBuild(periods)
			Agio.Accounting.GetGoldSeries = function() return {} end
			Agio.Accounting.GetCurrentGold = function() return { copper = 123456700, characters = 2 } end
			Agio.Accounting.GetGoldBreakdown = function() return {} end
			-- DashboardFrame.lua caches its window: loading it again builds a new one for this case.
			assert(loadfile("Agio/UI/DashboardFrame.lua"))()
			Agio.UI.ToggleDashboard()
			local dash = named["AgioDashboardFrame"]
			AssertTrue(dash ~= nil, "the Dashboard frame is built")
			dash._scripts.OnShow(dash)

			AssertEq(periods[1], "7D", "the window reads the 7-day period by default")
			AssertTrue(HasText(dash, Agio.Theme.Text.Upper(Agio.Strings.T("accounting_window", "kpi_gold"))), "the current gold card has its label")
			AssertTrue(HasText(dash, Agio.Theme.Text.Upper(Agio.Strings.T("accounting_window", "kpi_net"))), "the net result card has its label")
			AssertTrue(HasText(dash, Agio.Theme.Text.Upper(Agio.Strings.T("accounting_window", "kpi_sales"))), "the sales card has its label")
			AssertTrue(HasText(dash, Agio.Theme.Text.Upper(Agio.Strings.T("accounting_window", "kpi_purchases"))), "the purchases card has its label")
			AssertTrue(HasText(dash, Agio.Theme.Text.Upper(Agio.Strings.T("accounting_window", "kpi_expenses"))), "the expenses card has its label")
			AssertTrue(HasText(dash, Agio.Money.FormatCompact(123456700)), "the current gold card shows the current gold")
			AssertTrue(HasText(dash, Agio.Money.FormatCompact(FIGURES.totals.net, true)), "the net result card shows the net result")
			AssertTrue(HasText(dash, Agio.Money.FormatCompact(FIGURES.totals.sales)), "the sales card shows the sales")
			AssertTrue(HasText(dash, Agio.Money.FormatCompact(FIGURES.totals.purchases)), "the purchases card shows the purchases")
		end)
	end)

	-- The five KPI cards resolve a key of the accounting window's string table: every key is registered with its Spanish and
	-- English text, so no card ever shows a raw key.
	Test("Dashboard QA2: the five KPI card labels are registered with their Spanish and English texts", function()
		local keys = { "kpi_gold", "kpi_net", "kpi_sales", "kpi_purchases", "kpi_expenses" }
		for _, key in ipairs(keys) do
			local entry = Agio.Strings.Entry("accounting_window", key)
			AssertTrue(entry ~= nil, "the KPI key is registered: " .. key)
			AssertTrue(type(entry.es) == "string" and entry.es ~= "", "the Spanish text: " .. key)
			AssertTrue(type(entry.en) == "string" and entry.en ~= "", "the English text: " .. key)
			AssertTrue(Agio.Strings.T("accounting_window", key) ~= key, "the card never shows its raw key: " .. key)
		end
	end)

	Test("Dashboard QA2: a shortened signed net result keeps its sign and colour", function()
		WithStubs("enUS", function()
			local savedBuild = Agio.AccountingWindow.Build
			local savedGold = Agio.Accounting.GetCurrentGold
			local savedSeries = Agio.Accounting.GetGoldSeries
			local savedBreakdown = Agio.Accounting.GetGoldBreakdown
			Agio.Accounting.GetCurrentGold = function() return { copper = 100000000, characters = 1 } end
			Agio.Accounting.GetGoldSeries = function() return {} end
			Agio.Accounting.GetGoldBreakdown = function() return {} end
			local function CheckSigned(netValue, expectedSign)
				Agio.AccountingWindow.Build = function()
					return {
						period = { key = "7D" },
						rows = {},
						top = {},
						totals = { net = netValue, sales = 0, purchases = 0, expenses = 0, nSales = 0, nPurchases = 0 },
						previous = { net = 0 },
					}
				end
				local host = Widget("Frame")
				local view = Agio.UI.SummaryTab.Create(host, SectionContext())
				-- Force a narrow row so LayoutCards uses the shortened gold-only text for the net result card.
				local kpiRow = host._children[1]
				kpiRow:SetWidth(200)
				for _, card in ipairs(view.tourParts.kpis) do
					card.GetWidth = function() return 60 end
					if card.value then
						card.value.GetStringWidth = function() return 120 end
					end
				end
				view.Refresh()
				local text = view.tourParts.kpis[2].value._text or ""
				local signColor = Agio.Money.SignColor(netValue >= 0)
				AssertTrue(text:find(signColor, 1, true) == 1, "shortened net keeps sign colour: " .. text)
				AssertTrue(text:find(expectedSign, 1, true) ~= nil, "shortened net keeps sign: " .. text)
			end
			local ok, err = pcall(function()
				CheckSigned(12345670000, "+")
				CheckSigned(-12345670000, "-")
			end)
			Agio.AccountingWindow.Build = savedBuild
			Agio.Accounting.GetCurrentGold = savedGold
			Agio.Accounting.GetGoldSeries = savedSeries
			Agio.Accounting.GetGoldBreakdown = savedBreakdown
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Dashboard QA2: the gold chart hover reads the time of the point and its gold, on the Hoy range too", function()
		WithStubs("enUS", function()
			local parent = Widget("Frame")
			local chart = Agio.UI.ChartWidget.Create(parent)
			local frame = parent._children[1]
			local plot = nil
			for i = 1, #frame._children do
				if frame._children[i]._kind == "Frame" then
					plot = frame._children[i]
					break
				end
			end
			AssertTrue(plot ~= nil and frame._scripts.OnUpdate ~= nil, "the chart has a plot and a hover handler")

			-- Hoy: one point per gold movement of today, labelled with the time of the movement.
			chart:SetData({
				{ label = "09:15", account = 150000 },
				{ label = "10:40", account = 320000 },
			}, 1)
			_G.GetCursorPosition = function() return 200 end
			frame._scripts.OnUpdate()
			AssertTrue(HasText(frame, "10:40"), "the readout shows the time of the hovered point")
			local shownAccount = nil
			local list = AllTexts(frame)
			for i = 1, #list do
				if list[i]._shown and list[i]._text:find("Account: ", 1, true) == 1 then
					shownAccount = list[i]._text
				end
			end
			AssertTrue(shownAccount ~= nil, "the readout shows the gold of the point")
			AssertTrue(shownAccount:find(Agio.Money.FormatCompact(320000), 1, true) ~= nil, "the gold is the one of the point")

			_G.GetCursorPosition = function() return 0 end
			frame._scripts.OnUpdate()
			AssertTrue(HasText(frame, "09:15"), "the readout follows the cursor to the first point")
		end)
	end)

	-- A window built while every registered tab fails has no working section. A tab registered after it is listed for the next
	-- session, but it is not built into this window: the window keeps its sections from its first build.
	Test("Dashboard tabs: a tab registered after the window was built is listed but not built in that session", function()
		local savedTabs = Agio.dashboardTabs
		local hosts = {}
		local function Def(key)
			return {
				key = key,
				label = function() return key end,
				build = function(host)
					hosts[key] = host
					return { Refresh = function() end }
				end,
			}
		end
		WithStubs("enUS", function()
			local ok, err = pcall(function()
				-- A fresh registry for this case: the window is made with one tab that fails to build (no tab mounted).
				Agio.dashboardTabs = { list = {}, seq = 0 }
				assert(loadfile("Agio/UI/DashboardFrame.lua"))()
				local Dash = Agio.UI.DashboardFrame
				AssertEq(Dash.RegisterTab({ key = "broken", label = function() return "broken" end, build = function() return nil end }),
					true, "the failing tab is registered")
				Agio.UI.ToggleDashboard()
				AssertEq(#Dash.TabKeys(), 1, "the window has the registered key, and no working tab")
				AssertEq(hosts.broken, nil, "the failing tab never built a view")

				AssertEq(Dash.RegisterTab(Def("first")), true, "a working tab is registered after the window was built")
				AssertEq(hosts.first, nil, "the window keeps its sections: the new tab is not built in this session")
				AssertEq(#Dash.TabKeys(), 2, "the new tab is listed for the next session")
			end)
			-- The accounting registry is put back, and the module is loaded again on it, for the tests after this one.
			Agio.dashboardTabs = savedTabs
			assert(loadfile("Agio/UI/DashboardFrame.lua"))()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	-- A copy of the figures with other counts and rows, for the cases of the Movimientos section; FIGURES is not changed.
	local function FiguresWith(counts, rows)
		local copy = {}
		for k, v in pairs(FIGURES) do
			copy[k] = v
		end
		copy.counts = counts
		copy.rows = rows or FIGURES.rows
		return copy
	end

	local BUY_ROW = { seq = 2, ts = 200, char = "Ana-realm", kind = "buy", cat = "buy", itemKey = ITEM.itemKey, name = ITEM.name,
		qty = 1, unit = PURCHASE_TOTAL, amount = -PURCHASE_TOTAL, total = -PURCHASE_TOTAL }

	Test("Dashboard QA2: Movimientos holds one Filtros button whose Tipo menu lists each category with its count", function()
		WithStubs("esES", function()
			Agio.AccountingWindow.Build = function() return FiguresWith({ all = 5, sale = 3, buy = 2, mail = 0, fee = 0, exp = 0, other = 0 }) end
			local host = Widget("Frame")
			local moves = Agio.UI.MovesTab.Create(host, SectionContext())
			moves.Refresh()
			local filter = moves._filter
			AssertEq(filter._label:GetText(), "Filtros", "the one button reads Filtros")
			AssertEq(filter._badge:IsShown(), false, "no badge while the category is Todo")
			local items = filter:MenuItems()
			AssertEq(items[1].header, "Tipo", "the menu has one group, Tipo")
			AssertEq(items[2].label, "Todo (5)", "Todo shows its count")
			AssertEq(items[3].label, "Ventas (3)", "Ventas shows its count")
			AssertEq(items[4].label, "Compras (2)", "Compras shows its count")
			AssertEq(items[2].active, true, "Todo has its check at first")
		end)
		WithStubs("enUS", function()
			Agio.AccountingWindow.Build = function() return FiguresWith({ all = 5, sale = 3, buy = 2, mail = 0, fee = 0, exp = 0, other = 0 }) end
			local moves = Agio.UI.MovesTab.Create(Widget("Frame"), SectionContext())
			moves.Refresh()
			AssertEq(moves._filter._label:GetText(), "Filters", "the button reads Filters in English")
			local items = moves._filter:MenuItems()
			AssertEq(items[1].header, "Type", "the group is headed Type in English")
			AssertEq(items[3].label, "Sales (3)", "the sales count in English")
		end)
	end)

	Test("Dashboard QA2: Movimientos filters by category through the button, the badge shows 1 and the table follows", function()
		WithStubs("esES", function()
			Agio.AccountingWindow.Build = function() return FiguresWith({ all = 2, sale = 1, buy = 1, mail = 0, fee = 0, exp = 0, other = 0 }, { FIGURES.rows[1], BUY_ROW }) end
			local moves = Agio.UI.MovesTab.Create(Widget("Frame"), SectionContext())
			moves.Refresh()
			AssertEq(#moves._shown, 2, "Todo lists both movements")
			local filter = moves._filter
			filter:MenuItems()[3].onClick()
			AssertEq(moves._chip, "sale", "the chosen category is the section's filter")
			AssertEq(#moves._shown, 1, "Ventas lists the sale only")
			AssertEq(moves._shown[1].cat, "sale", "the movement shown is a sale")
			AssertEq(filter._badge:IsShown(), true, "the badge shows the chosen filter")
			AssertEq(filter._badgeText:GetText(), "1", "the badge counts the one filter that is not Todo")
			filter:MenuItems()[2].onClick()
			AssertEq(#moves._shown, 2, "Todo lists both movements again")
			AssertEq(filter._badge:IsShown(), false, "the badge goes when the category is Todo again")
		end)
	end)

	-- A long item name, as the client lists it: the prototype cuts the first column of the dashboard tables at 190 px.
	local LONG_ITEM = { itemKey = "i:2589", name = "Hombreras magnánimas de cólera sagrada del Sur del Reino", sold = 39,
		bought = 38, expired = 0, received = 0, spent = 0, avgSale = 90300, avgBuy = 100000, margin = 414, gain = 285630 }

	Test("Dashboard fit: the Objetos name column takes at most the prototype's 190 px and the columns fit 1000 px without a scroll", function()
		WithStubs("esES", function()
			Agio.AccountingWindow.Build = function()
				local copy = FiguresWith(FIGURES.counts)
				copy.items = { LONG_ITEM }
				return copy
			end
			local items = Agio.UI.ItemsTab.Create(Widget("Frame"), SectionContext())
			items.Refresh()
			local tbl = items._table
			tbl.body._w = 674 -- the 680 px panel of the 1000 px window less its border
			tbl:Refresh()
			AssertEq(tbl._widths[1], 190, "the name column is cut at 190 px, padding included")
			AssertEq(tbl.hbar:IsShown(), false, "the columns fit the panel: no horizontal scroll")
			local total = 0
			for i = 1, #tbl._widths do
				total = total + tbl._widths[i]
			end
			AssertEq(total, 674 - 6, "the columns share the room left by the name column, the scroll bar excluded")
		end)
	end)

	Test("Dashboard fit: the Objetos columns scroll sideways only when they really do not fit the panel", function()
		WithStubs("esES", function()
			Agio.AccountingWindow.Build = function()
				local copy = FiguresWith(FIGURES.counts)
				copy.items = { LONG_ITEM }
				return copy
			end
			local items = Agio.UI.ItemsTab.Create(Widget("Frame"), SectionContext())
			items.Refresh()
			local tbl = items._table
			tbl.body._w = 300
			tbl:Refresh()
			AssertEq(tbl.hbar:IsShown(), true, "a narrow panel scrolls")
			AssertEq(tbl._widths[1], 190, "the name column keeps its cap while the columns scroll")
		end)
	end)

	Test("Dashboard counts: the Objetos and Movimientos counts read the period and the character, not the last section shown", function()
		WithStubs("esES", function()
			local builds = {}
			local period, char = "7D", "all"
			Agio.AccountingWindow.Build = function(_, opts)
				builds[#builds + 1] = { period = opts.period, char = opts.char }
				return FiguresWith({ all = 1, sale = 1, buy = 0, mail = 0, fee = 0, exp = 0, other = 0 })
			end
			local ctx = {
				getPeriod = function() return period end,
				getCharacter = function() return char end,
				openSection = function() end,
				aside = Widget("Frame"),
			}
			local items = Agio.UI.ItemsTab.Create(Widget("Frame"), ctx)
			local moves = Agio.UI.MovesTab.Create(Widget("Frame"), ctx)
			AssertEq(items.Count(), #FIGURES.items, "the items count is read without the section on screen")
			AssertEq(moves.Count(), #FIGURES.rows, "the movements count is read without the section on screen")
			local before = #builds
			AssertEq(items.Count(), #FIGURES.items, "a second read with the same filters gives the same count")
			AssertEq(#builds, before, "a second read with the same filters does not read the ledger again")
			period = "30D"
			AssertEq(items.Count(), #FIGURES.items, "the count after a change of period")
			AssertEq(builds[#builds].period, "30D", "the count is read for the new period")
			char = "Ana-realm"
			moves.Count()
			AssertEq(builds[#builds].char, "Ana-realm", "the movements count is read for the new character")
			Agio.Events.Emit("ACCOUNTING_UPDATED", "sale")
			before = #builds
			items.Count()
			AssertEq(#builds, before + 1, "a ledger change makes the next count read the ledger again")
		end)
	end)
end
