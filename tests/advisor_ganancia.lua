-- The Ganancia section's list (the prototype's first row and presets): the shared item search (";" separates the searches,
-- case and accents are ignored), the filter presets (each one a toggle, every preset that is on must pass), the Conocidas /
-- Todas and Mercado / Mínimo segments, and the status count. The rows come from AdvisorModel.BuildRow with stubbed recipe
-- trees, as in tests/advisor_features.lua. Every test puts the window back the way it found it.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/advisor_ganancia.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	local CP = Agio.MODULES.CraftProfit
	assert(Advisor and CP, "advisor_ganancia: the advisor and CraftProfit must be loaded first")

	-- Recipe 1001 is learned, complete and profitable; 1003 is learned and complete at a loss with no sales rate; 1002 is
	-- not learned (it shows only under "Todas") and has no full price.
	local RECIPES = {
		-- 1001's materials: Loto (AH), Agua (vendor) and Hierba (a craft of Sub-hierba, AH): the side panel shows the top
		-- level, and the auction materials counted at every depth are Loto and Sub-hierba.
		[1001] = { name = "Elixir de Salud", outputItemID = 2001, craftCost = 100, outputValue = 300, profit = 185, complete = true, learned = true, reagents = {
			{ name = "Loto", itemID = 3001, qty = 1, totalCost = 50, bestSource = "ah" },
			{ name = "Agua", itemID = 3002, qty = 1, totalCost = 35, bestSource = "vendor" },
			{ name = "Hierba", itemID = 3003, qty = 2, totalCost = 20, bestSource = "craft", children = {
				{ name = "Sub-hierba", itemID = 3004, qty = 1, totalCost = 10, bestSource = "ah" },
			} },
		} },
		[1002] = { name = "Frasco de Poder", outputItemID = 2002, craftCost = 0, outputValue = 500, profit = 0, complete = false, learned = false, reagents = {} },
		[1003] = { name = "Pócima de Ñandú", outputItemID = 2003, craftCost = 200, outputValue = 150, profit = -50, complete = true, learned = true, reagents = {} },
	}
	-- Sales a day of the products: 1001 sells 3 a day (sellable: 2.5 or more), 1002 sells 1 a day (not sellable).
	local SALES_PER_DAY = { ["i:2001"] = 3, ["i:2002"] = 1 }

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
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetPoint" then
					return function(self, point, rel, relPoint, x, y)
						self._points = self._points or {}
						self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
					end
				end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetScript" or k == "HookScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local lastPriceMode = nil

	local function WithStubs(fn)
		local saved = {
			getPrice = Agio.PriceEngine.GetPrice,
			getDemand = Agio.PriceEngine.GetDemand,
			tradeSkill = _G.C_TradeSkillUI,
			timer = _G.C_Timer,
			createFrame = _G.CreateFrame,
			reqIndex = CP.RequestOutputIndex,
			buildTree = CP.BuildCraftTree,
		}
		Agio.PriceEngine.GetPrice = function() return { lowest = 300, market = 300, typical = 300 } end
		Agio.PriceEngine.GetDemand = function(key) return SALES_PER_DAY[key] end
		_G.C_TradeSkillUI = {
			GetAllRecipeIDs = function() return { 1001, 1002, 1003 } end,
			GetRecipeInfo = function(id) return { learned = RECIPES[id] ~= nil and RECIPES[id].learned == true } end,
			GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
		}
		_G.C_Timer = nil
		_G.CreateFrame = function(kind, name, parent) return NewWidget(kind, name, parent) end
		CP.RequestOutputIndex = function(_, cb)
			if cb then cb() end
			return false
		end
		CP.BuildCraftTree = function(id, cfg)
			lastPriceMode = cfg and cfg.priceMode
			return RECIPES[id]
		end
		local ok, err = pcall(fn)
		Agio.PriceEngine.GetPrice = saved.getPrice
		Agio.PriceEngine.GetDemand = saved.getDemand
		_G.C_TradeSkillUI = saved.tradeSkill
		_G.C_Timer = saved.timer
		_G.CreateFrame = saved.createFrame
		CP.RequestOutputIndex = saved.reqIndex
		CP.BuildCraftTree = saved.buildTree
		if not ok then
			error(err, 0)
		end
	end

	-- Every widget below `root` (depth first), so a test finds a control by its kind and its text.
	local function Walk(root, visit)
		for _, child in ipairs(root._children or {}) do
			visit(child)
			Walk(child, visit)
		end
	end

	local function FindButton(root, text)
		local found = nil
		Walk(root, function(w)
			if not found and w._kind == "Button" and w._label and w._label._text == text then
				found = w
			end
		end)
		return found
	end

	-- The recipe rows shown: the visible row buttons of the list (the expanded lines are not used here).
	local function ShownRecipeIDs(root)
		local ids = {}
		Walk(root, function(w)
			if (w._kind == "Button" or w._kind == "row") and w._row ~= nil and w._shown then
				ids[#ids + 1] = w._row.recipeID
			end
		end)
		return ids
	end

	-- True when a shown text reads `text` (the empty text of the list is one of them).
	local function HasShownText(root, text)
		local found = false
		Walk(root, function(w)
			if w._kind == "FontString" and w._shown and w._text == text then
				found = true
			end
		end)
		return found
	end

	local function T(key, ...)
		return Agio.Strings.T("prof", key, ...)
	end

	-- The Ganancia section's Filtros button: the one whose menu has the Mostrar group. Its menu is read and chosen as the
	-- player does: an option of the menu is its click (Theme.Choice.CreateFilterButton, MenuItems).
	local function GanFilters()
		local found = nil
		Walk(_G.AgioProfitAdvisor, function(w)
			if not found and rawget(w, "MenuItems") then
				for _, item in ipairs(w:MenuItems()) do
					if item.header == T("adv_group_show") then
						found = w
					end
				end
			end
		end)
		assert(found, "advisor_ganancia: the Filtros button of Ganancia was not found")
		return found
	end

	-- The option of the Filtros menu that reads `label` (nil when the menu has none).
	local function MenuItem(label)
		for _, item in ipairs(GanFilters():MenuItems()) do
			if item.label == label then
				return item
			end
		end
		return nil
	end

	-- Chooses an option of the Filtros menu; the menu closes after the choice (a multi group reopens it in the game).
	local function Choose(label)
		local item = MenuItem(label)
		assert(item, "advisor_ganancia: no filter option reads " .. tostring(label))
		item.onClick()
		Agio.Theme.Menu.Hide()
	end

	-- True when the option of the Filtros menu is chosen now.
	local function IsOn(label)
		local item = MenuItem(label)
		return item ~= nil and item.active == true
	end

	-- Puts the window back: no search, no preset, the known recipes and the minimum price.
	local function Reset()
		Advisor.SetSearch("")
		for _, key in ipairs({ "adv_preset_rent", "adv_preset_craft", "adv_preset_sell" }) do
			if IsOn(T(key)) then
				Choose(T(key))
			end
		end
		Choose(T("adv_known"))
		Choose(T("adv_price_min"))
		Advisor.Close()
	end

	local function Sorted(ids)
		table.sort(ids)
		return table.concat(ids, ",")
	end

	Test("Ganancia: the known recipes, most profitable first, and the status count", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			local ids = ShownRecipeIDs(root)
			AssertEq(#ids, 2, "the two known recipes are listed")
			AssertEq(ids[1], 1001, "the profitable recipe is first")
			AssertEq(ids[2], 1003, "the loss is last")
			AssertEq(root.statusText:GetText(), T("adv_count", 2), "the status counts the recipes shown")
			-- The hint row is in the Ganancia content, never in the shell footer (the tab bar in tabs navigation).
			local hints = 0
			Walk(root, function(w)
				if w._text == T("adv_hint") then
					hints = hints + 1
					local p = w._parent
					while p do
						AssertTrue(p ~= root.footer, "the Ganancia hint is not a child of the shell footer")
						p = p._parent
					end
				end
			end)
			AssertTrue(hints > 0, "the Ganancia hint shows")
			Reset()
		end)
	end)

	Test("Ganancia presets: each preset keeps only its recipes and two presets pass only what both allow", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			Choose(T("adv_preset_rent"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "rentable keeps the profitable recipe only")
			Choose(T("adv_preset_rent"))
			Choose(T("adv_preset_craft"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1003", "craftable keeps the recipes with a full price")
			Choose(T("adv_preset_craft"))
			Choose(T("adv_preset_sell"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "sellable keeps the item with a sales rate")
			Choose(T("adv_preset_rent"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "rentable and sellable together keep the recipe that passes both")
			AssertEq(root.statusText:GetText(), T("adv_count", 1), "the status counts the filtered recipes")
			Reset()
		end)
	end)

	-- The window's list row of a recipe (the row button Render paints), clicked as the player does.
	local function ClickRow(recipeID)
		local found = nil
		Walk(_G.AgioProfitAdvisor, function(w)
			if not found and w._kind == "row" and w._row and w._row.recipeID == recipeID then
				found = w
			end
		end)
		assert(found, "advisor_ganancia: no row for recipe " .. tostring(recipeID))
		found._scripts.OnClick(found)
	end

	-- A widget is shown when it and every ancestor is shown.
	local function IsShown(w)
		local p = w
		while p do
			if p._shown == false then
				return false
			end
			p = p._parent
		end
		return true
	end

	-- The texts shown in the side panel (the shell's aside body).
	local function AsideTexts()
		local out = {}
		local function Visit(w)
			if w._kind == "FontString" and w._text ~= "" and IsShown(w) then
				out[#out + 1] = w._text
			end
			for _, c in ipairs(w._children or {}) do
				Visit(c)
			end
		end
		Visit(_G.AgioProfitAdvisor.asideBody)
		return out
	end

	local function AsideHas(text)
		for _, t in ipairs(AsideTexts()) do
			if t == text then
				return true
			end
		end
		return false
	end

	local function AsideHasPart(part)
		for _, t in ipairs(AsideTexts()) do
			if t:find(part, 1, true) then
				return true
			end
		end
		return false
	end

	Test("Ganancia aside: without a selection it shows the hint, the settings and no material search", function()
		WithStubs(function()
			-- A selection left by an earlier test goes with a change of profession: switch away and back.
			local savedBase = _G.C_TradeSkillUI.GetBaseProfessionInfo
			_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Otra" } end
			Advisor.Open()
			Advisor.Refresh()
			_G.C_TradeSkillUI.GetBaseProfessionInfo = savedBase
			Advisor.Refresh()
			local root = _G.AgioProfitAdvisor
			Advisor.SetSearch("")
			AssertTrue(AsideHas(T("adv_hint")), "the empty side panel says what to click")
			AssertTrue(AsideHas(T("adv_settings")), "the calculation settings are shown")
			AssertTrue(AsideHas(T("adv_set_fee_auto")), "the house cut is Auto by default")
			AssertTrue(AsideHas(T("adv_set_age_value", 7)), "the data age is the default 7 days")
			AssertTrue(FindButton(root, T("adv_search_mats")) ~= nil and not IsShown(FindButton(root, T("adv_search_mats"))), "the material search is hidden without a selection")
			Reset()
		end)
	end)

	Test("Ganancia aside: a row click selects the recipe; its card shows the profit, the net sale and the top-level materials", function()
		WithStubs(function()
			Advisor.Open()
			ClickRow(1001)
			AssertTrue(AsideHas("+" .. Agio.Money.FormatCompact(185)), "the profit card shows the profit of the recipe")
			AssertTrue(AsideHas(T("adv_net_sale", Agio.Money.FormatCompact(285))), "the net sale is the profit plus the cost")
			AssertTrue(AsideHasPart("Loto ×1"), "the top-level material Loto is listed")
			AssertTrue(AsideHasPart("Agua ×1"), "the vendor material is listed")
			AssertTrue(AsideHasPart("Hierba ×2"), "the craft material is listed at its top level")
			AssertTrue(not AsideHasPart("Sub-hierba"), "the sub-recipe is not in the side panel")
			AssertTrue(AsideHas(T("adv_search_mats_count", 2)), "two materials are sold by the auction house, at every depth")
			Reset()
		end)
	end)

	Test("Ganancia aside: the material search goes to the Auction House reagent search; with the house closed it is refused with a toast", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			ClickRow(1001)
			local hadAH = Agio.AH ~= nil
			local ah = Agio.AH or {}
			Agio.AH = ah
			local savedGate = ah.Gate
			local savedEmit, savedNotify, savedEval = Agio.Events.Emit, Agio.Kit.Notify, Agio.MODULES.CraftProfit.EvaluateRecipe
			local emitted, toasts = {}, {}
			-- Only the reagent search counts: the log also goes through Events.Emit (LOG_ADDED).
			Agio.Events.Emit = function(event, payload)
				if event == "PROFESSION_REAGENTS_SEARCH" then
					emitted[#emitted + 1] = { event = event, payload = payload }
				end
			end
			Agio.Kit.Notify = function(text) toasts[#toasts + 1] = text end
			Agio.MODULES.CraftProfit.EvaluateRecipe = function(recipeID)
				return { name = "Elixir de Salud", reagents = { { name = "Loto" }, { name = "Agua" }, { name = "Hierba" } } }
			end
			local ok, err = pcall(function()
				local btn = FindButton(root, T("adv_search_mats"))
				assert(btn, "advisor_ganancia: the material search button was not found")
				ah.Gate = { IsAHOpen = function() return false end }
				btn._scripts.OnClick(btn)
				AssertEq(#emitted, 0, "closed: nothing is sent to the reagent search")
				AssertEq(toasts[1], T("adv_search_ah_closed"), "closed: the refusal is a toast")
				ah.Gate = { IsAHOpen = function() return true end }
				btn._scripts.OnClick(btn)
				AssertEq(#emitted, 1, "open: one reagent search is sent")
				AssertEq(emitted[1].event, "PROFESSION_REAGENTS_SEARCH", "the search uses the overlay's event")
				AssertEq(emitted[1].payload.recipeID, 1001, "the search is for the selected recipe")
				AssertEq(#emitted[1].payload.reagents, 3, "the search carries the recipe's materials")
				AssertEq(toasts[2], T("adv_search_started", 2), "open: the toast says how many materials are searched")
			end)
			Agio.Events.Emit, Agio.Kit.Notify = savedEmit, savedNotify
			Agio.MODULES.CraftProfit.EvaluateRecipe = savedEval
			ah.Gate = savedGate
			if not hadAH then
				Agio.AH = nil
			end
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Ganancia aside: the settings show the house cut and the data age the configuration holds", function()
		WithStubs(function()
			Advisor.Open()
			Agio.Config.Set("profHubAHFeePct", 10)
			Agio.Config.Set("profHubMinDataAgeDays", 14)
			Advisor.SetSearch("")
			AssertTrue(AsideHas("10%"), "a manual cut shows its percentage")
			AssertTrue(AsideHas(T("adv_set_age_value", 14)), "the data age shows the configured days")
			Agio.Config.Set("profHubAHFeePct", 0)
			Agio.Config.Set("profHubMinDataAgeDays", 7)
			Advisor.SetSearch("")
			AssertTrue(AsideHas(T("adv_set_fee_auto")), "a cut of 0 is Auto")
			Reset()
		end)
	end)

	-- The first button under a widget (the title bar's gear), and the menu row with a given label.
	local function FirstButton(root)
		for _, child in ipairs(root._children or {}) do
			if child._kind == "Button" then
				return child
			end
			local nested = FirstButton(child)
			if nested then
				return nested
			end
		end
		return nil
	end

	local function SettingRow(key)
		for _, section in ipairs(Agio.UI.HubSettings.SECTIONS) do
			for _, row in ipairs(section.rows or {}) do
				if row.key == key then
					return row
				end
			end
		end
		return nil
	end

	local function ItemLabeled(items, label)
		for _, item in ipairs(items or {}) do
			if item.label == label then
				return item
			end
		end
		return nil
	end

	Test("Ganancia gear: the title bar menu writes the cut and the data age the Configuración page writes, and the side panel follows", function()
		WithStubs(function()
			local savedMenu = Agio.Theme.Menu
			local menuItems = nil
			Agio.Theme.Menu = { Show = function(_, items) menuItems = items end }
			local ok, err = pcall(function()
				Advisor.Open()
				local gear = FirstButton(_G.AgioProfitAdvisor.titleExtra)
				AssertTrue(gear ~= nil, "the title bar has the gear")
				gear._scripts.OnClick(gear)
				AssertEq(menuItems[1].header, T("adv_set_fee"), "the menu opens with the house cut")
				AssertTrue(ItemLabeled(menuItems, T("adv_set_fee_auto")).active == true, "the cut menu marks Auto, the current value")
				AssertTrue(ItemLabeled(menuItems, T("adv_set_age_value", 7)).active == true, "the menu marks the current data age")
				local header = nil
				for _, item in ipairs(menuItems) do
					if item.header == T("adv_set_age") then
						header = item
					end
				end
				AssertTrue(header ~= nil, "the menu has the data age section")
				ItemLabeled(menuItems, Agio.UI.HubSettings.Label(SettingRow("profHubAHFeePct"), 10)).onClick()
				AssertEq(Agio.Config.Get("profHubAHFeePct"), 10, "the cut is written under the key of the Configuración page")
				AssertTrue(AsideHas("10%"), "the side panel shows the new cut at once")
				ItemLabeled(menuItems, T("adv_set_age_value", 14)).onClick()
				AssertEq(Agio.Config.Get("profHubMinDataAgeDays"), 14, "the data age is written under the key of the Configuración page")
				AssertTrue(AsideHas(T("adv_set_age_value", 14)), "the side panel shows the new data age at once")
			end)
			Agio.Theme.Menu = savedMenu
			Agio.Config.Set("profHubAHFeePct", 0)
			Agio.Config.Set("profHubMinDataAgeDays", 7)
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Ganancia aside: a change of profession clears the selection, as the prototype does", function()
		WithStubs(function()
			Advisor.Open()
			ClickRow(1001)
			AssertTrue(AsideHasPart("Loto ×1"), "the recipe is selected before the change")
			local savedBase = _G.C_TradeSkillUI.GetBaseProfessionInfo
			_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Cocina" } end
			Advisor.Refresh()
			Advisor.SetSearch("")
			_G.C_TradeSkillUI.GetBaseProfessionInfo = savedBase
			AssertTrue(AsideHas(T("adv_hint")), "the new profession has no selection")
			AssertTrue(not AsideHasPart("Loto ×1"), "the old recipe's materials are gone")
			Reset()
		end)
	end)

	Test("Ganancia presets: sellable is 2.5 sales a day or more (the prototype's volume rule), and the Filtros menu reads the price mode", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			Choose(T("adv_preset_sell"))
			SALES_PER_DAY["i:2001"] = 2.49
			Choose(T("adv_price_min"))
			Choose(T("adv_price_market"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "", "2.49 sales a day is not sellable")
			SALES_PER_DAY["i:2001"] = 2.5
			Choose(T("adv_price_min"))
			Choose(T("adv_price_market"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "2.5 sales a day is sellable")
			SALES_PER_DAY["i:2001"] = 3
			Choose(T("adv_preset_sell"))
			Choose(T("adv_price_min"))
			AssertTrue(IsOn(T("adv_price_min")), "the Precio group of the menu reads the lowest prices")
			Reset()
			AssertTrue(IsOn(T("adv_price_min")), "minimum stays the default after Reset")
		end)
	end)
	Test("Ganancia search: ';' separates the searches, case and accents are ignored, and no match says so", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			Advisor.SetSearch("elixir; nandu")
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1003", "any of the searches matches")
			Advisor.SetSearch("pocima")
			AssertEq(Sorted(ShownRecipeIDs(root)), "1003", "an accent-free search finds the accented name")
			Advisor.SetSearch("ÑANDÚ")
			AssertEq(Sorted(ShownRecipeIDs(root)), "1003", "an upper-case accented search finds the name")
			Advisor.SetSearch("zzz")
			AssertEq(#ShownRecipeIDs(root), 0, "no recipe matches")
			AssertTrue(HasShownText(root, T("adv_no_matches")), "the list says that no recipe matches")
			Advisor.SetSearch("")
			AssertEq(#ShownRecipeIDs(root), 2, "clearing the search lists the known recipes again")
			Reset()
		end)
	end)

	Test("Ganancia segments: Todas lists the unlearned recipes too, and Mínimo builds the rows from the lowest price", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			Choose(T("adv_all"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1002,1003", "all the recipes of the profession are listed")
			AssertEq(root.statusText:GetText(), T("adv_count", 3), "the status counts all three")
			Choose(T("adv_known"))
			AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1003", "back to the known recipes")
			AssertEq(lastPriceMode, "min", "Mínimo is the default")
			Choose(T("adv_price_market"))
			AssertEq(lastPriceMode, "market", "Mercado builds the rows from the market price")
			Choose(T("adv_price_min"))
			AssertEq(lastPriceMode, "min", "Mínimo builds the rows from the lowest price")
			Reset()
		end)
	end)

	Test("Ganancia price mode: Mínimo is on the right of Mercado, is saved, and is remembered after leaving and reopening", function()
		WithStubs(function()
			Agio.Config.Set("profHubPriceMode", "min")
			Advisor.Close()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			AssertEq(Agio.ConfigSchema.BY_KEY.profHubPriceMode.default, "min", "the schema default is Minimum")
			AssertEq(Agio.Config.Get("profHubPriceMode"), "min", "Minimum is selected by default")
			local order = {}
			for _, item in ipairs(GanFilters():MenuItems()) do
				order[#order + 1] = item.label
			end
			local marketAt, minAt = nil, nil
			for i, label in ipairs(order) do
				if label == T("adv_price_market") then marketAt = i end
				if label == T("adv_price_min") then minAt = i end
			end
			AssertTrue(marketAt ~= nil and minAt ~= nil, "both price modes are in the Filtros menu")
			AssertTrue(marketAt < minAt, "Mínimo is listed after Mercado")
			-- Choosing Mercado writes the preference; leaving and reopening keeps it.
			Choose(T("adv_price_market"))
			AssertEq(Agio.Config.Get("profHubPriceMode"), "market", "the choice is saved")
			AssertEq(lastPriceMode, "market", "the rows use the market price")
			Advisor.Close()
			Advisor.Open()
			AssertEq(lastPriceMode, "market", "reopening keeps the saved market price")
			-- Changing it in the configuration page updates the advisor live.
			Agio.Config.Set("profHubPriceMode", "min")
			Advisor.Refresh()
			AssertEq(lastPriceMode, "min", "the saved Minimum reaches the advisor at once")
			Agio.Config.Set("profHubPriceMode", "bogus")
			Advisor.Refresh()
			AssertEq(lastPriceMode, "min", "an unknown saved value reads as Minimum")
			Reset()
		end)
	end)

	Test("Ganancia filters: one Filtros button, and its badge counts the groups that differ from their default", function()
		WithStubs(function()
			Advisor.Open()
			local btn = GanFilters()
			AssertEq(btn._badge:IsShown(), false, "no badge at the defaults: known, minimum and no preset")
			Choose(T("adv_all"))
			AssertEq(btn._badgeText:GetText(), "1", "Todas is one group away from its default")
			AssertEq(Sorted(ShownRecipeIDs(_G.AgioProfitAdvisor)), "1001,1002,1003", "the menu's choice filters the table")
			Choose(T("adv_preset_rent"))
			AssertEq(btn._badgeText:GetText(), "2", "a preset is one more group")
			Choose(T("adv_preset_sell"))
			AssertEq(btn._badgeText:GetText(), "2", "two presets are still one group: the badge counts groups, not options")
			Choose(T("adv_price_market"))
			AssertEq(btn._badgeText:GetText(), "3", "Mercado is the third group away from its default")
			AssertEq(IsOn(T("adv_price_market")), true, "the Precio group reads the market price")
			AssertEq(lastPriceMode, "market", "the rows are built from the market price")
			Choose(T("adv_price_min"))
			Choose(T("adv_known"))
			Choose(T("adv_preset_rent"))
			Choose(T("adv_preset_sell"))
			AssertEq(btn._badge:IsShown(), false, "back at the defaults the badge is gone")
			Reset()
		end)
	end)
end
