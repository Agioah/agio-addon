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

	-- The recipe rows shown: the visible row buttons of the list (the expanded lines are not used here).
	local function ShownRecipeIDs(root)
		local ids = {}
		Walk(root, function(w)
			if (w._kind == "Button" or w._kind == "row") and w._row ~= nil and IsShown(w) then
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

	-- The footer of Recetas: the recipes shown, then the queued crafts (the window counts them in the language set).
	local function RecipesFooter(n, queued)
		local en = Agio.Config.Get("uiLanguage") == "en"
		return T("adv_count", n) .. " · " .. tostring(queued) .. " " .. (en and "in queue" or "en cola")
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

	-- Puts the window back: no search, no preset, no favorites/ignored filter, the known recipes and the minimum price.
	local function Reset()
		Advisor.SetSearch("")
		for _, key in ipairs({ "adv_preset_rent", "adv_preset_bags", "adv_preset_fav", "adv_preset_sell" }) do
			if IsOn(T(key)) then
				Choose(T(key))
			end
		end
		local ignView = T("adv_ignored_view", 0):gsub("0", "%%d+")
		for _, item in ipairs(GanFilters():MenuItems()) do
			if item.active and item.label and item.label:match("^" .. ignView .. "$") then
				item.onClick()
				Agio.Theme.Menu.Hide()
			end
		end
		Agio.Config.Set("profFavorites", {})
		Agio.Config.Set("profIgnored", {})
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
			AssertEq(root.statusText:GetText(), RecipesFooter(2, 0), "the status counts the recipes shown")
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
			local savedGetCount = Agio.Inventory.GetCount
			local counts = { [3001] = 2, [3002] = 2, [3004] = 2 }
			Agio.Inventory.GetCount = function(key)
				local id = tonumber(tostring(key):match("(%d+)"))
				return counts[id] or 0, {}
			end
			local ok, err = pcall(function()
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				Choose(T("adv_preset_rent"))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "rentable keeps the profitable recipe only")
				Choose(T("adv_preset_rent"))
				Choose(T("adv_preset_bags"))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "bags keeps only recipes with materials in bags")
				Choose(T("adv_preset_bags"))
				Agio.Config.Set("profFavorites", { ["1003"] = true })
				Choose(T("adv_preset_fav"))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1003", "favorites keeps only favorited recipes")
				Choose(T("adv_preset_fav"))
				Choose(T("adv_preset_sell"))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "sellable keeps the item with a sales rate")
				Choose(T("adv_preset_rent"))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "rentable and sellable together keep the recipe that passes both")
				AssertEq(root.statusText:GetText(), RecipesFooter(1, 0), "the status counts the filtered recipes")
			end)
			Agio.Inventory.GetCount = savedGetCount
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	-- The window's list row of a recipe (the row button Render paints), clicked as the player does.
	local function ClickRow(recipeID)
		local found = nil
		Walk(_G.AgioProfitAdvisor, function(w)
			if not found and (w._kind == "Button" or w._kind == "row") and w._row and w._row.recipeID == recipeID and IsShown(w) then
				found = w
			end
		end)
		assert(found, "advisor_ganancia: no row for recipe " .. tostring(recipeID))
		found._scripts.OnClick(found)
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

	-- A label and its value are two texts of the card: both must be shown.
	local function AsidePair(label, value)
		return AsideHas(label) and AsideHas(value)
	end


	local function ExpandedLines(root)
		local lines, totals = {}, {}
		Walk(root, function(w)
			if w._shown and w._kind == "line" and w._name then
				lines[#lines + 1] = w
			elseif w._shown and w._kind == "total" and w._totalRow then
				totals[#totals + 1] = w
			end
		end)
		return lines, totals
	end

	Test("Recetas aside: with an empty queue it shows the queue hint and the calculation settings card", function()
		WithStubs(function()
			local savedBase = _G.C_TradeSkillUI.GetBaseProfessionInfo
			_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Otra" } end
			Advisor.Open()
			Advisor.Refresh()
			_G.C_TradeSkillUI.GetBaseProfessionInfo = savedBase
			Advisor.Refresh()
			Advisor.SetSearch("")
			AssertTrue(AsideHas(T("queue_empty_hint")), "the empty queue aside says how to queue recipes")
			AssertTrue(AsideHas(Agio.Theme.Text.Upper(T("adv_settings"))), "the calculation settings card is shown")
			AssertTrue(AsidePair(T("adv_set_fee"), T("adv_set_fee_auto")), "the house cut is Auto by default")
			AssertTrue(AsidePair(T("adv_set_age"), T("adv_set_age_value", 7)), "the data age is the default 7 days")
			Reset()
		end)
	end)

	Test("Recetas inline expansion: clicking a recipe expands its reagents, totals and 'Buscar materiales (N)' button", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			ClickRow(1001)
			local lines, totals = ExpandedLines(root)
			AssertEq(#lines, 4, "four reagent lines (including depth-1 sub-reagent) are expanded inline")
			AssertEq(lines[1]._name:GetText(), "Loto x1", "first reagent line shows Loto x1")
			AssertEq(lines[2]._name:GetText(), "Agua x1", "second reagent line shows Agua x1")
			AssertEq(lines[3]._name:GetText(), "Hierba x2", "third reagent line shows Hierba x2")
			AssertEq(lines[4]._name:GetText(), "Sub-hierba x1", "fourth reagent line shows Sub-hierba x1")
			AssertEq(#totals, 1, "one total row is shown")
			AssertTrue(totals[1]._findMatsBtn ~= nil and IsShown(totals[1]._findMatsBtn), "the Search materials (N) button is shown")
			AssertEq(totals[1]._findMatsBtn:GetText(), T("adv_search_mats_count_btn", 2), "button counts both AH materials across depths")
			-- Expanding a recipe with 0 AH materials hides the Search materials button. The list is windowed: 1001 is collapsed first,
			-- so the row of 1003 is in the visible part of the list again.
			ClickRow(1001)
			ClickRow(1003)
			local _, totals1003 = ExpandedLines(root)
			AssertEq(#totals1003, 1, "1003 expands its total row")
			AssertTrue(totals1003[1]._findMatsBtn ~= nil and not IsShown(totals1003[1]._findMatsBtn), "0 AH materials hides the Search materials button")
			ClickRow(1003)
			Reset()
		end)
	end)

	Test("Recetas inline search: 'Buscar materiales (N)' emits PROFESSION_REAGENTS_SEARCH; with AH closed it warns", function()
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
			Agio.Events.Emit = function(event, payload)
				if event == "PROFESSION_REAGENTS_SEARCH" then
					emitted[#emitted + 1] = { event = event, payload = payload }
				end
			end
			Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
			Agio.MODULES.CraftProfit.EvaluateRecipe = function()
				return { name = "Elixir de Salud", reagents = { { name = "Loto" }, { name = "Agua" }, { name = "Hierba" } } }
			end
			local ok, err = pcall(function()
				local _, totals = ExpandedLines(root)
				local btn = totals[1] and totals[1]._findMatsBtn
				assert(btn and IsShown(btn), "advisor_ganancia: the inline material search button was not found")
				ah.Gate = { IsAHOpen = function() return false end }
				btn._scripts.OnClick(btn)
				AssertEq(#emitted, 0, "closed: nothing is sent to the reagent search")
				AssertEq(toasts[1].text, T("adv_search_ah_closed"), "closed: the refusal is a toast")
				ah.Gate = { IsAHOpen = function() return true end }
				btn._scripts.OnClick(btn)
				AssertEq(#emitted, 1, "open: one reagent search is sent")
				AssertEq(emitted[1].event, "PROFESSION_REAGENTS_SEARCH", "the search uses the overlay's event")
				AssertEq(emitted[1].payload.recipeID, 1001, "the search is for the expanded recipe")
				AssertEq(#emitted[1].payload.reagents, 3, "the search carries the recipe's materials")
				AssertEq(toasts[2].text, T("adv_search_started", 2), "open: the toast says how many materials are searched")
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

	Test("Recetas aside: the settings card shows the house cut and the data age the configuration holds", function()
		WithStubs(function()
			Advisor.Open()
			Agio.Config.Set("profHubAHFeePct", 10)
			Agio.Config.Set("profHubMinDataAgeDays", 14)
			Advisor.SetSearch("")
			AssertTrue(AsidePair(T("adv_set_fee"), "10%"), "a manual cut shows its percentage")
			AssertTrue(AsidePair(T("adv_set_age"), T("adv_set_age_value", 14)), "the data age shows the configured days")
			Agio.Config.Set("profHubAHFeePct", 0)
			Agio.Config.Set("profHubMinDataAgeDays", 7)
			Advisor.SetSearch("")
			AssertTrue(AsidePair(T("adv_set_fee"), T("adv_set_fee_auto")), "a cut of 0 is Auto")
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
				AssertTrue(AsidePair(T("adv_set_fee"), "10%"), "the side panel shows the new cut at once")
				ItemLabeled(menuItems, T("adv_set_age_value", 14)).onClick()
				AssertEq(Agio.Config.Get("profHubMinDataAgeDays"), 14, "the data age is written under the key of the Configuración page")
				AssertTrue(AsidePair(T("adv_set_age"), T("adv_set_age_value", 14)), "the side panel shows the new data age at once")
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

	Test("Recetas: a change of profession clears the expanded recipe", function()
		WithStubs(function()
			Advisor.Open()
			local root = _G.AgioProfitAdvisor
			ClickRow(1001)
			local lines, totals = ExpandedLines(root)
			AssertEq(#lines, 4, "recipe 1001 is expanded before profession change")
			AssertEq(#totals, 1, "total row is shown before profession change")
			local savedBase = _G.C_TradeSkillUI.GetBaseProfessionInfo
			_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Cocina" } end
			Advisor.Refresh()
			Advisor.SetSearch("")
			_G.C_TradeSkillUI.GetBaseProfessionInfo = savedBase
			local afterLines, afterTotals = ExpandedLines(root)
			AssertEq(#afterLines, 0, "the new profession clears expanded lines")
			AssertEq(#afterTotals, 0, "the new profession clears the expanded total row")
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
			AssertEq(root.statusText:GetText(), RecipesFooter(3, 0), "the status counts all three")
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

	Test("Professions review: legacy section ids normalize to recipes and missing", function()
		WithStubs(function()
			Advisor.Open()
			Advisor.ShowSection("profit")
			AssertEq(Advisor.GetActiveSection(), "recipes", "legacy 'profit' resolves to 'recipes'")
			Advisor.ShowSection("unknown")
			AssertEq(Advisor.GetActiveSection(), "missing", "legacy 'unknown' resolves to 'missing'")
			Advisor.ShowSection("recipes")
			Reset()
		end)
	end)

	Test("Professions review: favorite ribbon toggles profFavorites, sorts first, and shows add/remove tooltip", function()
		WithStubs(function()
			local savedTip = Agio.Theme.Tooltip
			local tips = {}
			Agio.Theme.Tooltip = {
				Show = function(_, text) tips[#tips + 1] = text end,
				Hide = function() end,
			}
			local ok, err = pcall(function()
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				local row1003 = nil
				Walk(root, function(w)
					if not row1003 and (w._kind == "Button" or w._kind == "row") and w._row and w._row.recipeID == 1003 and IsShown(w) then
						row1003 = w
					end
				end)
				assert(row1003 and row1003._favBtn, "favorite button missing on row 1003")
				row1003._favBtn._scripts.OnEnter(row1003._favBtn)
				AssertEq(tips[1], T("adv_fav_add"), "non-favorite shows add tooltip")
				row1003._favBtn._scripts.OnClick(row1003._favBtn)
				AssertEq(Agio.Config.Get("profFavorites")["1003"], true, "favorite saved per account in profFavorites")
				local ids = ShownRecipeIDs(root)
				AssertEq(ids[1], 1003, "favorited recipe sorts first ahead of higher-profit non-favorites")
				local favRow = nil
				Walk(root, function(w)
					if not favRow and (w._kind == "Button" or w._kind == "row") and w._row and w._row.recipeID == 1003 and IsShown(w) then
						favRow = w
					end
				end)
				favRow._favBtn._scripts.OnEnter(favRow._favBtn)
				AssertEq(tips[2], T("adv_fav_remove"), "favorited row shows remove tooltip")
				favRow._favBtn._scripts.OnClick(favRow._favBtn)
				AssertEq(Agio.Config.Get("profFavorites")["1003"], nil, "second click removes favorite")
			end)
			Agio.Theme.Tooltip = savedTip
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Professions review: a favorite and an ignored recipe are written to AgioDB and read back after the saved data loads again", function()
		WithStubs(function()
			local savedDB, savedLive = _G.AgioDB, Agio.db
			local savedNotify = Agio.Kit.Notify
			Agio.Kit.Notify = function() end
			local ok, err = pcall(function()
				_G.AgioDB = {}
				Agio.db = nil
				Agio.Config.Init()
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				local function RowFor(id)
					local out = nil
					Walk(root, function(w)
						if not out and (w._kind == "Button" or w._kind == "row") and w._row and w._row.recipeID == id and IsShown(w) then
							out = w
						end
					end)
					return out
				end
				-- The window's own buttons: the favorite of 1003 and the ignore of 1001.
				local favRow = RowFor(1003)
				favRow._favBtn._scripts.OnClick(favRow._favBtn)
				local ignRow = RowFor(1001)
				ignRow._ignBtn._scripts.OnClick(ignRow._ignBtn)
				AssertEq(_G.AgioDB.profFavorites["1003"], true, "the favorite is written to the saved data")
				AssertEq(_G.AgioDB.profIgnored["1001"], true, "the ignored recipe is written to the saved data")
				Advisor.Close()
				-- The saved data loads again (as at login): the same marks are read back, and the ignored recipe stays hidden.
				Agio.db = nil
				Agio.Config.Init()
				AssertEq(Agio.Config.Get("profFavorites")["1003"], true, "the favorite survives the reload")
				AssertEq(Agio.Config.Get("profIgnored")["1001"], true, "the ignored recipe survives the reload")
				Advisor.Open()
				AssertEq(Sorted(ShownRecipeIDs(_G.AgioProfitAdvisor)), "1003", "after the reload the ignored recipe is still hidden")
			end)
			_G.AgioDB, Agio.db = savedDB, savedLive
			Agio.Kit.Notify = savedNotify
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Professions review: ignoring shows one undo toast, undo restores, Ignoradas filter shows/restores, and close or profession change clears toast", function()
		WithStubs(function()
			local savedNotify = Agio.Kit.Notify
			local notifies = {}
			Agio.Kit.Notify = function(text, kind)
				notifies[#notifies + 1] = { text = text, kind = kind }
			end
			local ok, err = pcall(function()
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				local function RowFor(id)
					local out = nil
					Walk(root, function(w)
						if not out and (w._kind == "Button" or w._kind == "row") and w._row and w._row.recipeID == id and w._shown then
							out = w
						end
					end)
					return out
				end
				local function FindUndoButton()
					local out = nil
					Walk(root, function(w)
						if w._kind == "Button" and w._label and w._label._text == T("adv_undo") and IsShown(w) then
							out = w
						end
					end)
					return out
				end
				local function FindUndoText()
					local out = nil
					Walk(root, function(w)
						if w._kind == "FontString" and w._text == T("adv_ign_toast", "Pócima de Ñandú") and IsShown(w) then
							out = w
						end
					end)
					return out
				end
				-- Ignore 1003: stored in profIgnored, removed from list, one undo toast shown, zero Agio.Kit.Notify calls.
				local r1003 = RowFor(1003)
				assert(r1003 and r1003._ignBtn, "ignore button missing on row 1003")
				r1003._ignBtn._scripts.OnClick(r1003._ignBtn)
				AssertEq(Agio.Config.Get("profIgnored")["1003"], true, "ignored recipe saved in profIgnored")
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001", "ignored recipe is hidden from the main list")
				AssertEq(#notifies, 0, "ignoring does not send a second global notify")
				AssertTrue(FindUndoText() ~= nil, "undo toast message is shown")
				local undoBtn = FindUndoButton()
				assert(undoBtn, "undo button is shown inside the toast")
				-- Clicking Undo restores the recipe and hides the toast.
				undoBtn._scripts.OnClick(undoBtn)
				AssertEq(Agio.Config.Get("profIgnored")["1003"], nil, "undo removes recipe from profIgnored")
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1003", "undo restores recipe to the list")
				AssertTrue(FindUndoText() == nil, "undo hides the toast")
				-- Ignore again and verify Ignoradas filter + Restore all, plus Close clearing the toast.
				RowFor(1003)._ignBtn._scripts.OnClick(RowFor(1003)._ignBtn)
				AssertTrue(FindUndoText() ~= nil, "undo toast shown after second ignore")
				Advisor.Close()
				AssertTrue(FindUndoText() == nil, "closing the advisor clears the undo toast")
				Advisor.Open()
				Choose(T("adv_ignored_view", 1))
				AssertEq(Sorted(ShownRecipeIDs(root)), "1003", "Ignoradas view lists only ignored recipes")
				Choose(T("adv_ignored_restore_all"))
				AssertEq(Agio.Config.Get("profIgnored")["1003"], nil, "restore all clears profIgnored")
				AssertEq(Sorted(ShownRecipeIDs(root)), "1001,1003", "restore all brings recipes back")
				-- Changing profession also clears an active undo toast.
				RowFor(1003)._ignBtn._scripts.OnClick(RowFor(1003)._ignBtn)
				AssertTrue(FindUndoText() ~= nil, "undo toast shown before profession change")
				local savedBase = _G.C_TradeSkillUI.GetBaseProfessionInfo
				_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Cocina" } end
				Advisor.Refresh()
				_G.C_TradeSkillUI.GetBaseProfessionInfo = savedBase
				AssertTrue(FindUndoText() == nil, "changing profession clears the undo toast")
			end)
			Agio.Kit.Notify = savedNotify
			Reset()
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Professions review: Missing recipes (missing) tab displays the click-only notice", function()
		WithStubs(function()
			Advisor.Open()
			Advisor.ShowSection("missing")
			local root = _G.AgioProfitAdvisor
			AssertTrue(HasShownText(root, T("unk_list_note")), "Missing recipes tab shows the list notice")
			Advisor.ShowSection("recipes")
			Reset()
		end)
	end)
end
