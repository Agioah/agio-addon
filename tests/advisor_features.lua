-- Profit advisor features: %MKT calculation in AdvisorModel, session search filtering in Advisor,
-- and real-time refresh on PRICE_HISTORY_CHANGED and on a full scan (the live prices, Agio.PriceFeed).
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/advisor_features.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.AdvisorModel
	local Advisor = Agio.UI.ProfitAdvisor
	local CP = Agio.MODULES.CraftProfit
	assert(Model and Advisor and CP, "advisor_features: AdvisorModel, ProfitAdvisor and CraftProfit must be loaded")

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

	local function WithStubs(stubs, fn)
		local saved = {
			getPrice = Agio.PriceEngine.GetPrice,
			getDemand = Agio.PriceEngine.GetDemand,
			tradeSkill = _G.C_TradeSkillUI,
			timer = _G.C_Timer,
			item = _G.C_Item,
			createFrame = _G.CreateFrame,
			reqIndex = CP.RequestOutputIndex,
			buildTree = CP.BuildCraftTree,
			refresh = Advisor.Refresh,
		}
		if stubs.getPrice then
			Agio.PriceEngine.GetPrice = stubs.getPrice
		end
		if stubs.getDemand then
			Agio.PriceEngine.GetDemand = stubs.getDemand
		end
		if stubs.tradeSkill ~= nil then
			_G.C_TradeSkillUI = stubs.tradeSkill
		end
		if stubs.setTimer then
			_G.C_Timer = stubs.timer
		end
		if stubs.item ~= nil then
			_G.C_Item = stubs.item
		end
		if stubs.createFrame then
			_G.CreateFrame = stubs.createFrame
		end
		if stubs.reqIndex then
			CP.RequestOutputIndex = stubs.reqIndex
		end
		if stubs.buildTree then
			CP.BuildCraftTree = stubs.buildTree
		end
		local ok, err = pcall(fn)
		Agio.PriceEngine.GetPrice = saved.getPrice
		Agio.PriceEngine.GetDemand = saved.getDemand
		_G.C_TradeSkillUI = saved.tradeSkill
		_G.C_Timer = saved.timer
		_G.C_Item = saved.item
		_G.CreateFrame = saved.createFrame
		CP.RequestOutputIndex = saved.reqIndex
		CP.BuildCraftTree = saved.buildTree
		Advisor.Refresh = saved.refresh
		Advisor.SetSearch("")
		Advisor.Close()
		if not ok then
			error(err, 0)
		end
	end

	-- Recursively finds the viewport frame (parent of row buttons) inside AgioProfitAdvisor.
	local function FindViewport(root)
		local function Walk(node)
			if type(node) ~= "table" then
				return nil
			end
			for _, child in ipairs(node._children or {}) do
				if (child._kind == "Button" or child._kind == "row") and child._row ~= nil then
					return node
				end
				local found = Walk(child)
				if found then
					return found
				end
			end
			return nil
		end
		return Walk(root)
	end

	local function VisibleRows(viewport)
		local out = {}
		for _, child in ipairs(viewport and viewport._children or {}) do
			if (child._kind == "Button" or child._kind == "row") and child._shown then
				out[#out + 1] = child
			end
		end
		return out
	end

	local function EmptyLabel(viewport)
		for _, child in ipairs(viewport and viewport._children or {}) do
			if child._kind == "FontString" then
				return child
			end
		end
		return nil
	end

	Test("AdvisorModel.MarketPct: calculates rounded percentage from the latest lowest and the market (typical)", function()
		WithStubs({
			getPrice = function(key)
				if key == "i:101" then
					return { lowest = 800, typical = 1000 }
				elseif key == "i:102" then
					return { lowest = 1150, typical = 1000 }
				elseif key == "i:103" then
					return { lowest = 1006, typical = 1000 }
				elseif key == "i:104" then
					return { lowest = 500, typical = 0 }
				elseif key == "i:105" then
					return { typical = 1000 }
				elseif key == "i:106" then
					return { lowest = 750, typical = 1000 }
				end
				return { source = "none" }
			end,
		}, function()
			AssertEq(Model.MarketPct(101), 80, "800 / 1000 -> 80%")
			AssertEq(Model.MarketPct(102), 115, "the latest lowest 1150 / typical 1000 -> 115%")
			AssertEq(Model.MarketPct(103), 101, "1006 / 1000 rounds to 101%")
			AssertEq(Model.MarketPct(104), nil, "zero market returns nil")
			AssertEq(Model.MarketPct(105), nil, "missing lowest returns nil")
			AssertEq(Model.MarketPct(106), 75, "typical (PriceEngine.GetPrice field) + lowest -> 75%")
			AssertEq(Model.MarketPct(999), nil, "no prices returns nil")
			AssertEq(Model.MarketPct(nil), nil, "nil itemID returns nil")
			AssertEq(Model.MarketPct(0), nil, "zero itemID returns nil")
		end)
	end)

	Test("AdvisorModel.BuildRow: includes mktPct from outputItemID", function()
		WithStubs({
			getPrice = function(key)
				if key == "i:5001" then
					return { lowest = 1200, typical = 1000 }
				elseif key == "i:6001" then
					return { lowest = 200, typical = 200 }
				end
				return { source = "none" }
			end,
			getDemand = function()
				return 4
			end,
			tradeSkill = {
				GetRecipeSchematic = function(rid)
					if rid == 9001 then
						return {
							recipeID = 9001,
							name = "Pocion de prueba",
							outputItemID = 5001,
							quantityMin = 1,
							reagentSlotSchematics = {
								{ required = true, quantityRequired = 1, reagents = { { itemID = 6001 } } },
							},
						}
					end
					return nil
				end,
			},
			item = {
				GetItemInfo = function()
					return "Material"
				end,
			},
		}, function()
			local row = Model.BuildRow(9001, { maxAgeDays = 7, cutPct = 5 })
			AssertTrue(row ~= nil, "BuildRow returned a row")
			AssertEq(row.mktPct, 120, "row.mktPct matches AdvisorModel.MarketPct(outputItemID)")
			AssertEq(row.perDay, 4, "row.perDay matches demand")
		end)
	end)

	Test("Advisor.SetSearch: filters visible rows and shows adv_no_matches when empty", function()
		local recipes = {
			[1001] = { name = "Elixir de Salud", outputItemID = 2001, craftCost = 100, outputValue = 300, profit = 185, complete = true, reagents = {} },
			[1002] = { name = "Frasco de Poder", outputItemID = 2002, craftCost = 200, outputValue = 500, profit = 275, complete = true, reagents = {} },
		}
		WithStubs({
			setTimer = true,
			timer = nil,
			createFrame = function(kind, name, parent)
				return NewWidget(kind, name, parent)
			end,
			getPrice = function(key)
				if key == "i:2001" then
					return { lowest = 300, market = 300 }
				elseif key == "i:2002" then
					return { lowest = 500, market = 400 }
				end
				return { source = "none" }
			end,
			getDemand = function() return 2 end,
			tradeSkill = {
				GetAllRecipeIDs = function() return { 1001, 1002 } end,
				GetRecipeInfo = function(id) return { learned = recipes[id] ~= nil } end,
				GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
			},
			reqIndex = function(_, cb)
				if cb then cb() end
				return false
			end,
			buildTree = function(id)
				return recipes[id]
			end,
		}, function()
			Advisor.Open()
			AssertEq(#Advisor.GetRows(), 2, "both recipes built")
			local vp = FindViewport(_G.AgioProfitAdvisor)
			AssertTrue(vp ~= nil, "viewport located")
			AssertEq(#VisibleRows(vp), 2, "2 visible rows before filtering")

			Advisor.SetSearch("  salud  ")
			local filtered = VisibleRows(vp)
			AssertEq(#filtered, 1, "1 visible row matches 'salud'")
			AssertEq(filtered[1]._row.recipeID, 1001, "matched recipe is Elixir de Salud")
			AssertEq(EmptyLabel(vp)._shown, false, "empty label hidden when a row matches")

			Advisor.SetSearch("inexistente")
			AssertEq(#VisibleRows(vp), 0, "0 visible rows when nothing matches")
			local empty = EmptyLabel(vp)
			AssertEq(empty._shown, true, "empty label shown when filter has 0 matches")
			AssertEq(empty._text, Agio.Strings.T("prof", "adv_no_matches"), "empty label shows adv_no_matches")

			Advisor.SetSearch("")
			AssertEq(#VisibleRows(vp), 2, "clearing search restores all rows")
		end)
	end)

	Test("Advisor price events: a full scan and PRICE_HISTORY_CHANGED refresh only when open; search answers do not", function()
		local timerQueue = {}
		local refreshCount = 0
		WithStubs({
			setTimer = true,
			timer = {
				After = function(_, fn)
					timerQueue[#timerQueue + 1] = fn
				end,
			},
			createFrame = function(kind, name, parent)
				return NewWidget(kind, name, parent)
			end,
			tradeSkill = {
				GetAllRecipeIDs = function() return {} end,
				GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
			},
			reqIndex = function() return true end,
		}, function()
			local realRefresh = Advisor.Refresh
			Advisor.Refresh = function(...)
				refreshCount = refreshCount + 1
				return realRefresh(...)
			end
			local house = Agio.AH.PlayerHouseKey()

			local function DrainTimers()
				local guard = 0
				while #timerQueue > 0 and guard < 20 do
					guard = guard + 1
					local fn = table.remove(timerQueue, 1)
					fn()
				end
			end

			-- Window closed: nothing refreshes Advisor, even after timers drain.
			Advisor.Close()
			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = house, source = "fullscan" })
			Agio.Events.Emit("PRICE_HISTORY_CHANGED")
			DrainTimers()
			AssertEq(refreshCount, 0, "closed advisor does not refresh")

			-- Window open: a full scan (no keys) refreshes it once, however often it is announced in the same frame.
			Advisor.Open()
			DrainTimers()
			local base = refreshCount
			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = house, source = "fullscan" })
			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = house, source = "fullscan" })
			DrainTimers()
			AssertEq(refreshCount, base + 1, "a full scan refreshes the open advisor once")

			-- PRICE_HISTORY_CHANGED still triggers a refresh.
			Agio.Events.Emit("PRICE_HISTORY_CHANGED")
			DrainTimers()
			AssertEq(refreshCount, base + 2, "PRICE_HISTORY_CHANGED refreshes open advisor")

			-- The AH search answers are no longer triggers: the live prices (Agio.PriceFeed) reach the rows instead.
			Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 1234)
			Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1234 })
			DrainTimers()
			AssertEq(refreshCount, base + 2, "search answers no longer refresh the advisor by themselves")
		end)
	end)

	Test("HubPrices.Sell: respects priceMode min vs market", function()
		local HP = Agio.MODULES.HubPrices
		assert(HP, "HubPrices must be loaded")
		WithStubs({
			getPrice = function(key)
				if key == "i:7001" then
					return { lowest = 500, typical = 1000, market = 1000, lowestAgeDays = 1, typicalAgeDays = 1, ageDays = 1 }
				elseif key == "i:7002" then
					return { lowest = 600, typical = 1200, market = 1200, lowestAgeDays = 2, typicalAgeDays = 2, ageDays = 2 }
				elseif key == "i:7003" then
					return { lowest = 300, typical = 900, market = 900, lowestAgeDays = 10, typicalAgeDays = 1, ageDays = 1 }
				end
				return { source = "none" }
			end,
		}, function()
			local minRes = HP.Sell("i:7001", { priceMode = "min", maxAgeDays = 7 })
			AssertEq(minRes.copper, 500, "priceMode=min reads the latest lowest")
			AssertEq(minRes.channel, "auction", "priceMode=min uses auction channel")
			AssertEq(minRes.ageDays, 1, "priceMode=min preserves lowestAgeDays")

			local mktRes = HP.Sell("i:7001", { priceMode = "market", maxAgeDays = 7 })
			AssertEq(mktRes.copper, 1000, "priceMode=market reads the server market value (typical), not the lowest")
			AssertEq(mktRes.channel, "auction", "priceMode=market uses auction channel")

			local defRes = HP.Sell("i:7001", { maxAgeDays = 7 })
			AssertEq(defRes.copper, 1000, "the default priceMode is market")

			local lowestRes = HP.Sell("i:7002", { priceMode = "min", maxAgeDays = 7 })
			AssertEq(lowestRes.copper, 600, "priceMode=min reads the latest lowest of that item")

			local staleRes = HP.Sell("i:7003", { priceMode = "min", maxAgeDays = 5 })
			AssertEq(staleRes.copper, 0, "a reference (the lowest) past maxAgeDays is excluded; the older market is not used")
		end)
	end)

	Test("Advisor row hover tooltip: OnEnter shows GameTooltip for recipe and reagent lines, OnLeave hides it", function()
		local recipes = {
			[1001] = {
				name = "Elixir de Salud",
				outputItemID = 2001,
				craftCost = 100,
				outputValue = 300,
				profit = 185,
				complete = true,
				reagents = {
					{ name = "Hierba", qty = 2, totalCost = 100, costSource = "ah", itemID = 3001 },
				},
			},
		}
		local tipCalls = {}
		local prevTip = _G.GameTooltip
		_G.GameTooltip = {
			SetOwner = function(_, owner, anchor) tipCalls[#tipCalls + 1] = { op = "SetOwner", owner = owner, anchor = anchor } end,
			SetItemByID = function(_, id) tipCalls[#tipCalls + 1] = { op = "SetItemByID", id = id } end,
			Show = function() tipCalls[#tipCalls + 1] = { op = "Show" } end,
			Hide = function() tipCalls[#tipCalls + 1] = { op = "Hide" } end,
		}
		local ok, err = pcall(function()
			WithStubs({
				setTimer = true,
				timer = nil,
				createFrame = function(kind, name, parent)
					return NewWidget(kind, name, parent)
				end,
				getPrice = function(key)
					if key == "i:2001" then
						return { lowest = 240, typical = 300 }
					end
					return { source = "none" }
				end,
				getDemand = function() return 2 end,
				tradeSkill = {
					GetAllRecipeIDs = function() return { 1001 } end,
					GetRecipeInfo = function(id) return { learned = recipes[id] ~= nil } end,
					GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
				},
				reqIndex = function(_, cb)
					if cb then cb() end
					return false
				end,
				buildTree = function(id)
					return recipes[id]
				end,
			}, function()
				Advisor.Open()
				local vp = FindViewport(_G.AgioProfitAdvisor)
				local vis = VisibleRows(vp)
				AssertEq(#vis, 1, "1 recipe row rendered")
				local rowBtn = vis[1]
				AssertEq(rowBtn._itemID, 2001, "recipe row stores outputItemID")
				AssertEq(rowBtn._mkt._text, "|cffFF4D4D80%|r", "recipe row renders %MKT from typical/lowest")

				rowBtn._scripts.OnEnter(rowBtn)
				AssertEq(tipCalls[1].op, "SetOwner", "OnEnter sets GameTooltip owner")
				AssertEq(tipCalls[1].anchor, "ANCHOR_RIGHT", "OnEnter anchors tooltip on the right")
				AssertEq(tipCalls[2].op, "SetItemByID", "OnEnter calls SetItemByID")
				AssertEq(tipCalls[2].id, 2001, "OnEnter passes outputItemID")
				AssertEq(tipCalls[3].op, "Show", "OnEnter shows GameTooltip")

				rowBtn._scripts.OnLeave(rowBtn)
				AssertEq(tipCalls[4].op, "Hide", "OnLeave hides GameTooltip")

				-- Expand the recipe row to check the material sub-line.
				rowBtn._scripts.OnClick(rowBtn)
				local expandedVis = {}
				for _, child in ipairs(vp._children or {}) do
					if (child._kind == "row" or child._kind == "line") and child._shown then
						expandedVis[#expandedVis + 1] = child
					end
				end
				AssertEq(#expandedVis, 2, "recipe row + 1 reagent line visible after click")
				local lineBtn = expandedVis[2]
				AssertEq(lineBtn._itemID, 3001, "reagent line stores line.itemID")
				AssertEq(lineBtn._mkt._text, "", "reagent line clears %MKT text")

				lineBtn._scripts.OnEnter(lineBtn)
				AssertEq(tipCalls[6].op, "SetItemByID", "reagent line OnEnter calls SetItemByID")
				AssertEq(tipCalls[6].id, 3001, "reagent line OnEnter passes reagent itemID")
				lineBtn._scripts.OnLeave(lineBtn)
				AssertEq(tipCalls[8].op, "Hide", "reagent line OnLeave hides GameTooltip")
			end)
		end)
		_G.GameTooltip = prevTip
		if not ok then
			error(err, 0)
		end
	end)

	Test("Advisor column header: adv_col_perday is POR DÍA / PER DAY", function()
		local entry = Agio.Strings.Entry("prof", "adv_col_perday")
		AssertTrue(type(entry) == "table", "adv_col_perday exists in the prof namespace")
		AssertEq(entry.es, "POR DÍA", "Spanish short header is POR DÍA")
		AssertEq(entry.en, "PER DAY", "English short header is PER DAY")
	end)

	-- The header order of the advisor: the movable headers form a chain of RIGHT anchors that starts at the header bar.
	local function AdvisorHeaderOrder(root, labelToKey)
		local shown = {}
		local function Walk(f, hidden)
			-- The side panel has its own texts (its KPI caption is GANANCIA too): the list's headers are not in it.
			if f == root.asideBody then
				return
			end
			local isHidden = hidden or f._shown == false
			if not isHidden and f._text and labelToKey[f._text] and f._shown and f._points then
				shown[#shown + 1] = f
			end
			for _, c in ipairs(f._children or {}) do Walk(c, isHidden) end
		end
		Walk(root, false)
		local isShown = {}
		for _, f in ipairs(shown) do isShown[f] = true end
		local function RightRel(f)
			for _, p in ipairs(f._points) do
				if p[1] == "RIGHT" then return p[2] end
			end
			return nil
		end
		local start = nil
		for _, f in ipairs(shown) do
			if not isShown[RightRel(f)] then start = f end
		end
		local chain, cur = {}, start
		while cur do
			chain[#chain + 1] = labelToKey[cur._text]
			local nextF = nil
			for _, f in ipairs(shown) do
				if RightRel(f) == cur then nextF = f end
			end
			cur = nextF
		end
		local out = {}
		for i = #chain, 1, -1 do out[#out + 1] = chain[i] end
		return table.concat(out, ",")
	end

	Test("Profit advisor: hiding and reordering the columns changes the rendered header order, the recipe column stays first", function()
		local Gc = Agio.GridColumns
		local labelToKey = {}
		for _, col in ipairs(Gc.Catalog("prof")) do
			if not col.fixed then labelToKey[Agio.Strings.T("prof", col.labelKey)] = col.key end
		end
		local recipes = {
			[1001] = { name = "Elixir de Salud", outputItemID = 2001, craftCost = 100, outputValue = 300, profit = 185, complete = true, reagents = {} },
		}
		local prevVis = Agio.Config.Get("profColumns")
		local prevOrder = Agio.Config.Get("profColumnOrder")
		Agio.Config.Set("profColumns", Gc.DefaultVisible("prof"))
		Agio.Config.Set("profColumnOrder", Gc.DefaultOrder("prof"))
		local ok, err = pcall(function()
			WithStubs({
				setTimer = true,
				createFrame = function(kind, name, parent) return NewWidget(kind, name, parent) end,
				getPrice = function() return { lowest = 300, market = 300 } end,
				getDemand = function() return 2 end,
				tradeSkill = {
					GetAllRecipeIDs = function() return { 1001 } end,
					GetRecipeInfo = function(id) return { learned = recipes[id] ~= nil } end,
					GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
				},
				reqIndex = function(_, cb)
					if cb then cb() end
					return false
				end,
				buildTree = function(id) return recipes[id] end,
			}, function()
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				AssertEq(AdvisorHeaderOrder(root, labelToKey), "cost,sale,profit,mkt,perDay", "the default order of the movable headers")
				Agio.Config.Set("profColumns", { cost = false, sale = true, profit = true, mkt = true, perDay = true })
				AssertEq(AdvisorHeaderOrder(root, labelToKey), "sale,profit,mkt,perDay", "cost hidden: its header is gone")
				Agio.Config.Set("profColumnOrder", { "perDay", "mkt", "profit", "sale", "cost" })
				AssertEq(AdvisorHeaderOrder(root, labelToKey), "perDay,mkt,profit,sale", "the saved order is rendered")
			end)
		end)
		Agio.Config.Set("profColumns", prevVis)
		Agio.Config.Set("profColumnOrder", prevOrder)
		if not ok then error(err, 0) end
	end)
end
