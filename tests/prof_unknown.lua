-- Offline tests of the Unknown recipes tab ("Sin conocer") and its model (AdvisorModel.StartUnknownBuild and the rows): no gain
-- anywhere, the order, the recipe icon and its tooltip (an item, an enchant), the build in slices with a time budget, the
-- cancel on leaving the tab, the second visit that rebuilds nothing, a recipe learned meanwhile, the teaching items (one,
-- several, none), the search by the teaching item's id and its own name, the reasons it cannot search, the live price, the
-- cell widths measured once per list, and both languages. The client is a stand-in (C_TradeSkillUI with a clock that moves
-- one tick per call, so the slices have a cost); the frames are a stand-in too. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel

	-- The fake clock (milliseconds): every client call of the stand-in costs one tick.
	local clock = 0
	local function Tick()
		clock = clock + 1
	end
	local function Now()
		return clock
	end

	-- A teaching item for every recipe of the list (the recipe's id plus 50000): the list of the tests that give none.
	local function Taught(list)
		local teaching = {}
		for i = 1, #list do
			teaching[list[i].id] = list[i].id + 50000
		end
		return teaching
	end

	-- The stand-in client. recipes = { { id, name, learned, skill, icon, hyperlink, source, output } }, in list order.
	local function NewClient(recipes)
		local byId, ids = {}, {}
		for i = 1, #recipes do
			byId[recipes[i].id] = recipes[i]
			ids[i] = recipes[i].id
		end
		local calls = { info = 0, source = 0, schematic = 0 }
		local client = { calls = calls, recipes = recipes }
		client.api = {
			GetAllRecipeIDs = function()
				Tick()
				return ids
			end,
			GetRecipeInfo = function(id)
				Tick()
				calls.info = calls.info + 1
				local r = byId[id]
				if not r then
					return nil
				end
				return { name = r.name, learned = r.learned == true, learnedSkill = r.skill, icon = r.icon, hyperlink = r.hyperlink }
			end,
			GetRecipeSourceText = function(id)
				Tick()
				calls.source = calls.source + 1
				local r = byId[id]
				return r and r.source or nil
			end,
			GetRecipeSchematic = function(id)
				Tick()
				calls.schematic = calls.schematic + 1
				local r = byId[id]
				return { recipeID = id, outputItemID = r and r.output or nil }
			end,
			GetBaseProfessionInfo = function()
				return { professionName = "Alquimia", professionID = 1 }
			end,
		}
		return client
	end

	-- Runs fn(client, prices) with the stand-in client, the teaching table and a price table; restores every global after it.
	local function WithEnv(recipes, teaching, fn)
		local saved = {
			ts = _G.C_TradeSkillUI, timer = _G.C_Timer, now = _G.debugprofilestop, pe = Agio.PriceEngine,
			byRecipe = Agio.RecipeItems and Agio.RecipeItems.BY_SPELL,
		}
		local client = NewClient(recipes)
		local prices = {}
		_G.C_TradeSkillUI = client.api
		_G.debugprofilestop = Now
		_G.C_Timer = nil
		Agio.PriceEngine = {
			GetReference = function(key)
				local p = prices[key]
				if p then
					return p, 1, "lowest"
				end
				return nil
			end,
			GetDemand = function() return nil end,
		}
		Agio.RecipeItems = Agio.RecipeItems or {}
		Agio.RecipeItems.BY_SPELL = teaching or Taught(recipes)
		local ok, err = pcall(fn, client, prices)
		_G.C_TradeSkillUI, _G.C_Timer, _G.debugprofilestop = saved.ts, saved.timer, saved.now
		Agio.PriceEngine = saved.pe
		Agio.RecipeItems.BY_SPELL = saved.byRecipe
		if not ok then
			error(err, 0)
		end
	end

	-- Builds the list in slices to the end (a budget of 4 ms; the clock moves one tick per client call).
	local function Drain()
		local job = Model.StartUnknownBuild({ now = Now, budgetMs = 4 })
		local state
		repeat
			state = Model.StepUnknownBuild(job)
		until state ~= "running"
		return state, job
	end

	local function Recipe(id, name, extra)
		local r = { id = id, name = name, learned = false, skill = 100, icon = 900000 + id, source = "Subasta / Botín" }
		for k, v in pairs(extra or {}) do
			r[k] = v
		end
		return r
	end

	local function FindRow(rows, id)
		for i = 1, #rows do
			if rows[i].recipeID == id then
				return rows[i]
			end
		end
		return nil
	end

	-- ---------------------------------------------------------------- model

	Test("Unknown recipes model: no gain on the rows; the learned recipes are left out; the teaching item and the crafted item are kept apart", function()
		WithEnv({
			Recipe(101, "Known", { learned = true }),
			Recipe(102, "Frasco de los titanes", { skill = 300, output = 5102, hyperlink = "|Hspell:102|h[Frasco]|h" }),
			Recipe(103, "Encantar guantes", { skill = 150 }),
		}, { [102] = 6102 }, function(_, prices)
			prices["i:6102"] = 50000
			local state, job = Drain()
			AssertEq(state, "done", "the build ends")
			AssertEq(#job.rows, 1, "the learned recipe is not listed")
			local flask = FindRow(job.rows, 102)
			AssertEq(flask.recipePrice, 50000, "the recipe price is the teaching item's price")
			AssertEq(flask.recipeItemID, 6102, "the search item is the teaching item")
			AssertEq(flask.craftedItemID, 5102, "the crafted item comes from the schematic")
			AssertTrue(flask.recipeItemID ~= flask.craftedItemID, "the crafted item is never the search item")
			AssertEq(flask.icon, 900102, "the recipe icon comes from the recipe info")
			AssertEq(flask.craftGain, nil, "no gain on the row")
			AssertEq(flask.paybackCrafts, nil, "no payback on the row")
			AssertEq(FindRow(job.rows, 103), nil, "an enchant without a teaching item is not listed")
		end)
	end)

	Test("Unknown recipes model: the order is the skill ascending, then the name without accents; the unknown skill comes last", function()
		WithEnv({
			Recipe(201, "Zeta", { skill = 300 }),
			Recipe(202, "Alfa", { skill = 150 }),
			Recipe(203, "Ñandú", { skill = 150 }),
			Recipe(204, "Beta", { skill = 0 }),
			Recipe(205, "álamo", { skill = 150 }),
		}, nil, function()
			local _, job = Drain()
			local names = {}
			for i = 1, #job.rows do
				names[i] = job.rows[i].name
			end
			AssertEq(table.concat(names, "|"), "álamo|Alfa|Ñandú|Zeta|Beta", "skill, then the folded name, unknown skill last")
			AssertEq(Model.FoldName("Ñandú"), "nandu", "the fold drops the accents and the case")
			AssertEq(Model.FoldName("ÁRBOL"), "arbol", "the fold handles the capitals")
		end)
	end)

	Test("Unknown recipes model: an item recipe has the crafted item for its tooltip; an enchant keeps its spell link; both have their icon", function()
		WithEnv({
			Recipe(301, "Poción", { skill = 200, output = 7301, hyperlink = "|Hspell:301|h[Poción]|h" }),
			Recipe(302, "Encantar botas", { skill = 200, hyperlink = "|Hspell:302|h[Encantar botas]|h" }),
			Recipe(303, "Encantar capa", { skill = 210 }),
		}, nil, function()
			local _, job = Drain()
			AssertEq(FindRow(job.rows, 301).craftedItemID, 7301, "the item recipe: the tooltip is the crafted item")
			AssertEq(FindRow(job.rows, 302).craftedItemID, nil, "the enchant: no crafted item")
			AssertEq(FindRow(job.rows, 302).hyperlink, "|Hspell:302|h[Encantar botas]|h", "the enchant: its spell link")
			AssertEq(FindRow(job.rows, 303).hyperlink, nil, "without a link the tooltip falls back to the spell id")
			AssertEq(FindRow(job.rows, 303).icon, 900303, "every row carries its recipe icon")
		end)
	end)

	Test("Unknown recipes model: the build of 1000 recipes runs in slices that respect the budget and ends with every row", function()
		local recipes = {}
		for i = 1, 1000 do
			recipes[i] = Recipe(10000 + i, "Receta " .. i, { skill = (i % 300) + 1 })
		end
		WithEnv(recipes, nil, function()
			local job = Model.StartUnknownBuild({ now = Now, budgetMs = 4 })
			local steps, state = 0, nil
			repeat
				state = Model.StepUnknownBuild(job)
				steps = steps + 1
			until state ~= "running"
			AssertEq(state, "done", "the build ends")
			AssertTrue(steps > 10, "the list is built in many slices (" .. steps .. ")")
			-- One recipe costs at most three ticks (the info, the source text and the schematic), and a slice stops as soon as
			-- the budget is spent: it never runs more than one recipe past it.
			AssertTrue(job.maxSliceMs <= 4 + 3, "no slice runs past its budget (" .. job.maxSliceMs .. " ms)")
			AssertEq(#job.rows, 1000, "one row per recipe")
		end)
	end)

	Test("Unknown recipes model: a cancelled build keeps nothing and runs no more slice; the next build lists the recipes", function()
		local recipes = {}
		for i = 1, 200 do
			recipes[i] = Recipe(20000 + i, "Receta " .. i, { skill = i })
		end
		WithEnv(recipes, nil, function()
			local job = Model.StartUnknownBuild({ now = Now, budgetMs = 4 })
			AssertEq(Model.StepUnknownBuild(job), "running", "the first slice does not end the build")
			AssertEq(Model.CancelUnknownBuild(job), true, "the build is cancelled")
			AssertEq(Model.StepUnknownBuild(job), "cancelled", "a cancelled build runs no more slice")
			AssertEq(#job.rows, 0, "its partial rows are dropped")
			local state, nextJob = Drain()
			AssertEq(state, "done", "the next build ends")
			AssertEq(#nextJob.rows, 200, "and lists every recipe")
		end)
	end)

	Test("Unknown recipes model: a second visit with the same profession and unlearned recipes rebuilds nothing", function()
		WithEnv({
			Recipe(401, "Poción", { skill = 200, output = 7401 }),
			Recipe(402, "Encantar capa", { skill = 210 }),
		}, { [401] = 6401, [402] = 6402 }, function(client, prices)
			prices["i:6401"] = 100
			local _, first = Drain()
			local sources, schematics = client.calls.source, client.calls.schematic
			local _, second = Drain()
			AssertEq(client.calls.source, sources, "no source text is read again")
			AssertEq(client.calls.schematic, schematics, "no schematic is read again")
			AssertEq(second.rows[1], first.rows[1], "the same row objects are kept")
			AssertEq(second.rows[2], first.rows[2], "the same row objects are kept (second)")
		end)
	end)

	Test("Unknown recipes model: a recipe learned meanwhile leaves the list, and the list is built again", function()
		WithEnv({
			Recipe(501, "Poción", { skill = 200 }),
			Recipe(502, "Elixir", { skill = 210 }),
		}, nil, function(client)
			local _, first = Drain()
			AssertEq(#first.rows, 2, "two unknown recipes first")
			client.recipes[1].learned = true
			local state, second = Drain()
			AssertEq(state, "done", "the list is built again")
			AssertEq(#second.rows, 1, "the learned recipe left the list")
			AssertEq(second.rows[1].recipeID, 502, "the other recipe stays")
		end)
	end)

	Test("Unknown recipes model: the teaching item is the one the table gives: a single item, several items (the cheapest priced), or none", function()
		WithEnv({
			Recipe(601, "Uno", { skill = 100 }),
			Recipe(602, "Varios", { skill = 110 }),
			Recipe(603, "Ninguno", { skill = 120 }),
		}, { [601] = 6601, [602] = { 6602, 6603, 6604 } }, function(client, prices)
			prices["i:6601"] = 300
			prices["i:6602"] = 900
			prices["i:6603"] = 200
			prices["i:6604"] = 500
			local _, job = Drain()
			AssertEq(FindRow(job.rows, 601).recipeItemID, 6601, "one item: that item")
			AssertEq(FindRow(job.rows, 601).recipePrice, 300, "one item: its price")
			AssertEq(FindRow(job.rows, 602).recipeItemID, 6603, "several items: the cheapest priced one")
			AssertEq(FindRow(job.rows, 602).recipePrice, 200, "several items: its price")
			AssertEq(#FindRow(job.rows, 602).items, 3, "several items: all of them are kept")
			AssertEq(FindRow(job.rows, 603), nil, "none: a recipe with no teaching item is not listed")
			AssertEq(#job.rows, 2, "none: the list holds the two taught recipes")
			AssertEq(client.calls.info, 2, "none: the client is not asked for the info of the recipe with no item")
		end)
	end)

	Test("Unknown recipes model: the search ignores case and accents, takes several terms with ; and reads the source", function()
		local list = {
			{ name = "Poción de maná", source = "Vendedor" },
			{ name = "Elixir de agilidad", source = "Botín" },
			{ name = "Barra de cobre" },
		}
		local function Names(query)
			local out = {}
			for _, r in ipairs(Model.FilterUnknownRows(list, query)) do
				out[#out + 1] = r.name
			end
			return table.concat(out, ",")
		end
		AssertEq(Names("pocion"), "Poción de maná", "accents do not matter")
		AssertEq(Names("MANA; agilidad"), "Poción de maná,Elixir de agilidad", "the terms separated by ;")
		AssertEq(Names("botin"), "Elixir de agilidad", "the source is searched too")
		AssertEq(Names("lingote"), "Barra de cobre", "the shared synonyms")
		AssertEq(#Model.FilterUnknownRows(list, ""), 3, "no text, every row")
		AssertEq(Names("espada"), "", "no match")
	end)

	Test("Unknown recipes model: a tradeable recipe without a known price stays listed, with no price", function()
		WithEnv({ Recipe(810, "Sin precio", { skill = 100 }) }, { [810] = 8810 }, function()
			local _, job = Drain()
			AssertEq(#job.rows, 1, "the recipe is listed")
			AssertEq(job.rows[1].recipeItemID, 8810, "its teaching item is the search item")
			AssertEq(job.rows[1].recipePrice, nil, "no known price: no price (the window shows a dash)")
		end)
	end)

	Test("Unknown recipes model: a moved price reprices only the rows whose teaching item moved", function()
		WithEnv({
			Recipe(701, "Uno", { skill = 100 }),
			Recipe(702, "Dos", { skill = 110 }),
		}, { [701] = 7701, [702] = 7702 }, function(_, prices)
			prices["i:7701"] = 1000
			prices["i:7702"] = 2000
			local _, job = Drain()
			prices["i:7701"] = 1500
			AssertEq(Model.RepriceUnknownRows(job.rows, { ["i:7701"] = true }), 1, "only the row of 7701 is repriced")
			AssertEq(FindRow(job.rows, 701).recipePrice, 1500, "the new price")
			AssertEq(FindRow(job.rows, 702).recipePrice, 2000, "the other row keeps its price")
			AssertEq(Model.RepriceUnknownRows(job.rows, { ["i:9999"] = true }), 0, "an item no row reads repriced nothing")
		end)
	end)

	-- ---------------------------------------------------------------- tab

	-- A widget stand-in: the methods the window calls are recorded (text, points, scripts); the others do nothing.
	local function NewWidget(kind, name, parent)
		local w = { _kind = kind, _name = name, _parent = parent, _text = "", _children = {}, _scripts = {}, _shown = true }
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then return function(self) return NewWidget("FontString", nil, self) end end
				if k == "CreateTexture" then return function(self) return NewWidget("Texture", nil, self) end end
				if k == "CreateMaskTexture" then return function(self) return NewWidget("MaskTexture", nil, self) end end
				if k == "SetTexture" then return function(self, v) self._texture = v end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return math.ceil(6 * #tostring(self._text or "")) end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetFrameLevel" then return function() return 1 end end
				if k == "SetWidth" then return function(self, v) self._w = v end end
				if k == "SetHeight" then return function(self, v) self._h = v end end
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
				if k == "SetScript" or k == "HookScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local function Walk(root, visit)
		for _, child in ipairs(root._children or {}) do
			visit(child)
			Walk(child, visit)
		end
	end

	local function Find(root, pred)
		local found = nil
		Walk(root, function(w)
			if not found and pred(w) then
				found = w
			end
		end)
		return found
	end

	local function T(key, ...)
		return Agio.Strings.T("prof", key, ...)
	end

	-- Runs fn with the frames, the timer queue (C_Timer.After is kept in a list the test runs), the notes and the searches.
	local function WithTab(recipes, teaching, fn)
		local savedCreateFrame, savedTS, savedTimerRoot, savedClock = _G.CreateFrame, _G.C_TradeSkillUI, _G.C_Timer, _G.debugprofilestop
		local savedKit = Agio.Kit
		local savedNotify = savedKit and savedKit.Notify
		local savedShow = savedKit and savedKit.ShowItemTooltip
		local savedHide = savedKit and savedKit.HideItemTooltip
		local savedGate = Agio.AH and Agio.AH.Gate
		local savedMeasure = Agio.Theme.MeasureText
		local savedEvents = Agio.Events and Agio.Events.Emit
		local savedHub = Agio.MODULES.HubNames and Agio.MODULES.HubNames.Name
		local queue, notes, emitted, measures = {}, {}, {}, 0
		local gateOpen = true
		_G.CreateFrame = function(kind, name, parent) return NewWidget(kind, name, parent) end
		_G.C_Timer = { After = function(_, cb) queue[#queue + 1] = cb end }
		_G.debugprofilestop = Now
		Agio.Theme.MeasureText = function(fs, ...)
			-- Only the measure of the list's longest name: its text sits in the hidden holder, one level under the host (the root).
			if type(fs) == "table" and fs._parent and fs._parent._parent and fs._parent._parent._parent == nil then
				measures = measures + 1
			end
			return savedMeasure(fs, ...)
		end
		Agio.Kit = Agio.Kit or {}
		Agio.Kit.Notify = function(text) notes[#notes + 1] = text end
		Agio.Kit.ShowItemTooltip = function(owner, item) Agio.Kit._lastTip = item; return true end
		Agio.Kit.HideItemTooltip = function() Agio.Kit._lastTip = nil end
		Agio.AH = Agio.AH or {}
		Agio.AH.Gate = { IsAHOpen = function() return gateOpen end }
		if Agio.Events then
			Agio.Events.Emit = function(name, payload)
				-- Only the reagent searches: the log's own events pass through the same function.
				if name == "PROFESSION_REAGENTS_SEARCH" then
					emitted[#emitted + 1] = { name = name, payload = payload }
				end
			end
		end
		if Agio.MODULES.HubNames then
			Agio.MODULES.HubNames.Name = function(id) return "Item " .. tostring(id) end
		end
		local client = NewClient(recipes)
		local prices = {}
		local savedPE = Agio.PriceEngine
		Agio.PriceEngine = {
			GetReference = function(key) if prices[key] then return prices[key], 1, "lowest" end return nil end,
			GetDemand = function() return nil end,
		}
		_G.C_TradeSkillUI = client.api
		local savedByRecipe = Agio.RecipeItems and Agio.RecipeItems.BY_SPELL
		Agio.RecipeItems = Agio.RecipeItems or {}
		Agio.RecipeItems.BY_SPELL = teaching or Taught(recipes)
		local function Pump(max)
			local n = 0
			while #queue > 0 and n < (max or math.huge) do
				local cb = table.remove(queue, 1)
				cb()
				n = n + 1
			end
			return n
		end
		local env = {
			queue = queue, notes = notes, emitted = emitted, client = client, prices = prices,
			measures = function() return measures end, setGate = function(open) gateOpen = open end, Pump = Pump,
		}
		local ok, err = pcall(fn, env)
		_G.CreateFrame, _G.C_TradeSkillUI, _G.C_Timer, _G.debugprofilestop = savedCreateFrame, savedTS, savedTimerRoot, savedClock
		Agio.Kit = savedKit or {}
		Agio.Kit.Notify, Agio.Kit.ShowItemTooltip, Agio.Kit.HideItemTooltip = savedNotify, savedShow, savedHide
		Agio.AH.Gate = savedGate
		Agio.Theme.MeasureText = savedMeasure
		if Agio.Events then
			Agio.Events.Emit = savedEvents
		end
		if Agio.MODULES.HubNames then
			Agio.MODULES.HubNames.Name = savedHub
		end
		Agio.PriceEngine = savedPE
		Agio.RecipeItems.BY_SPELL = savedByRecipe
		Agio.Theme.Menu.Hide()
		if not ok then
			error(err, 0)
		end
	end

	-- The tab of the test: the host frame, the tab and the first row button of the given recipe.
	local function MakeTab(env)
		local host = NewWidget("Frame", nil, nil)
		local tab = Agio.UI.ProfUnknownTab.Create(host, nil, {
			SearchItem = function(itemID, name, qty)
				Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", {
					recipeID = 0,
					name = name,
					reagents = { { itemID = itemID, itemKey = "i:" .. tostring(itemID), name = name, qty = qty } },
				})
				return true
			end,
		})
		return host, tab
	end

	local function RowButton(host, recipeID)
		return Find(host, function(w) return w._row ~= nil and w._row.recipeID == recipeID and w._shown end)
	end

	Test("Unknown recipes tab: the header is redrawn when the list is built, so its subtitle counts the recipes shown", function()
		WithTab({
			Recipe(301, "Poción", { skill = 200, output = 7301, hyperlink = "|Hspell:301|h[Poción]|h" }),
		}, { [301] = 6301 }, function(env)
			local host = NewWidget("Frame", nil, nil)
			local redraws = 0
			local tab = Agio.UI.ProfUnknownTab.Create(host, nil, {
				UpdateChrome = function() redraws = redraws + 1 end,
			})
			tab.Refresh()
			env.Pump()
			AssertEq(#tab.getState().filtered, 1, "the built list holds the recipe")
			AssertEq(tab.Subtitle(), " · " .. T("adv_count_one", 1), "the subtitle counts the recipes listed")
			AssertTrue(redraws >= 1, "the header is redrawn once the list is built, not left on the loading state")
		end)
	end)

	-- The widths of the cells for a price of 12.345g 67s 89c (6 px a character in the test font, plus the cell's padding).
	local WIDEST_PRICE_W = 6 * #"12345g 67s 89c" + 8
	local CELLS = { priceW = WIDEST_PRICE_W, actionW = 76 }

	Test("Unknown recipes tab: at the default and the minimum width every cell fits the list, the price is never cut and the name takes the rest", function()
		for _, availW in ipairs({ 520, 420, 300 }) do
			local p = Agio.UI.ProfUnknownTab.PlanColumns(availW, CELLS)
			local last = p.showAction and (p.actionX + p.actionW) or (p.priceX + p.priceW)
			AssertTrue(last <= availW - 6, "the last cell fits the list at " .. availW)
			AssertTrue(p.nameW >= 0, "the name is never negative at " .. availW)
			AssertEq(p.priceW, WIDEST_PRICE_W, "the price keeps its measured width at " .. availW)
			if p.showAction then
				AssertTrue(p.nameW >= 96, "the name keeps its minimum before the action is shown at " .. availW)
			end
		end
	end)

	Test("Unknown recipes tab: the row action goes first when the name would be too narrow, and the side panel keeps the search", function()
		local wide = Agio.UI.ProfUnknownTab.PlanColumns(520, CELLS)
		AssertEq(wide.showAction, true, "the action is shown at the default width")
		local narrow = Agio.UI.ProfUnknownTab.PlanColumns(300, CELLS)
		AssertEq(narrow.showAction, false, "the action is dropped at the minimum width")
		AssertEq(narrow.priceW, WIDEST_PRICE_W, "the price keeps its width when the action goes")
		AssertTrue(narrow.nameW >= 96, "the name takes the freed space")
	end)

	Test("Unknown recipes tab: at the minimum width the action is dropped first and the price is never cut", function()
		local p = Agio.UI.ProfUnknownTab.PlanColumns(300, CELLS)
		AssertEq(p.showAction, false, "the action is dropped first")
		AssertEq(p.priceW, WIDEST_PRICE_W, "the price keeps its width")
		AssertTrue(p.priceX + p.priceW <= 300 - 6, "the price stays inside the list")
	end)

	-- The left edge and the width of a cell as the tab placed it (PlaceAt: a LEFT anchor and a width).
	local function CellBox(fs)
		local x = nil
		for _, p in ipairs(fs._points or {}) do
			if p[1] == "LEFT" then
				x = p[4]
			end
		end
		return x, fs._w
	end

	Test("Unknown recipes tab: no level or source is drawn in the rows, the header or the side card, and the name, the price and the action never overlap", function()
		WithTab({
			Recipe(301, "Poción", { skill = 200, output = 7301, hyperlink = "|Hspell:301|h[Poción]|h" }),
			Recipe(302, "Encantar botas", { skill = 200, hyperlink = "|Hspell:302|h[Encantar botas]|h" }),
		}, { [301] = 6301, [302] = 6302 }, function(env)
			local host = NewWidget("Frame", nil, nil)
			local aside = NewWidget("Frame", nil, nil)
			local tab = Agio.UI.ProfUnknownTab.Create(host, aside, {})
			tab.Refresh()
			env.Pump()
			local banned = { "Nivel", "NIVEL", "Level", "LEVEL", "Origen", "ORIGEN", "Source", "SOURCE", "Skill", "SKILL" }
			local drawn = 0
			for _, root in ipairs({ host, aside }) do
				Walk(root, function(w)
					if w._kind == "FontString" and type(w._text) == "string" and w._text ~= "" and w._shown then
						drawn = drawn + 1
						for _, word in ipairs(banned) do
							AssertTrue(w._text:find(word, 1, true) == nil, "no level or source text is drawn: '" .. w._text .. "'")
						end
					end
				end)
			end
			AssertTrue(drawn > 0, "the tab draws its texts")
			local row = RowButton(host, 301)
			AssertEq(row._skill, nil, "the row has no level cell")
			AssertEq(row._source, nil, "the row has no source text")
			AssertEq(row._sourcePill, nil, "the row has no source pill")
			AssertEq(row._sourceDash, nil, "the row has no source dash")
			for _, width in ipairs({ 560, 420, 300 }) do
				tab.tourParts.head._w = width
				tab.Refresh()
				env.Pump()
				local b = RowButton(host, 301)
				AssertTrue(b ~= nil, "the row is drawn at " .. width)
				local nx, nw = CellBox(b._name)
				local px, pw = CellBox(b._price)
				AssertTrue(nx ~= nil and nw ~= nil and px ~= nil and pw ~= nil, "the name and the price are placed at " .. width)
				AssertTrue(nx + nw <= px, "the name ends before the price at " .. width)
				if b._act._shown then
					local ax = CellBox(b._act)
					AssertTrue(px + pw <= ax, "the price ends before the action at " .. width)
				end
				local hPrice = Find(tab.tourParts.head, function(w) return w._kind == "FontString" and w._text == T("unk_col_price") end)
				AssertEq(CellBox(hPrice), px, "the price header sits over the price cells at " .. width)
			end
		end)
	end)

	Test("Unknown recipes tab: the table has no gain column and no gain text; the icon hovers the crafted item's tooltip or the spell's; a click on the icon selects the row", function()
		WithTab({
			Recipe(301, "Poción", { skill = 200, output = 7301, hyperlink = "|Hspell:301|h[Poción]|h" }),
			Recipe(302, "Encantar botas", { skill = 200, hyperlink = "|Hspell:302|h[Encantar botas]|h" }),
		}, { [301] = 6301, [302] = 6302 }, function(env)
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			AssertEq(Find(host, function(w) return w._kind == "FontString" and w._text == "unk_col_gain" end), nil, "no GANANCIA header")
			AssertEq(Find(host, function(w) return w._kind == "FontString" and w._text == T("unk_col_price") end) ~= nil, true, "the PRECIO header")
			local item = RowButton(host, 301)
			AssertEq(item._icon._iconID, 900301, "the row shows the recipe's icon")
			Agio.Theme._RepaintAll()
			AssertEq(item._icon._tex._texture, 900301, "after a theme repaint the row still shows the recipe's picture, not the mask")
			item._icon._scripts.OnEnter(item._icon)
			AssertEq(Agio.Kit._lastTip and Agio.Kit._lastTip.itemID, 7301, "hovering an item recipe shows the crafted item")
			item._icon._scripts.OnLeave(item._icon)
			AssertEq(Agio.Kit._lastTip, nil, "leaving hides the tooltip")
			local enchant = RowButton(host, 302)
			enchant._icon._scripts.OnEnter(enchant._icon)
			AssertEq(Agio.Kit._lastTip and Agio.Kit._lastTip.link, "|Hspell:302|h[Encantar botas]|h", "hovering an enchant shows its spell")
			enchant._icon._scripts.OnClick(enchant._icon)
			AssertEq(tab.getState().selectedID, 302, "a click on the icon selects the row")
			local box = Find(host, function(w) return w._kind == "Frame" and w._scripts.OnMouseWheel ~= nil end)
			local before = tab.getState().selectedID
			box._scripts.OnMouseWheel(box, -1)
			AssertEq(tab.getState().selectedID, before, "the wheel scrolls and does not select")
		end)
	end)

	Test("Unknown recipes tab: the loading text shows while the list builds, leaving the tab cancels the build, and the next visit lists the recipes", function()
		local recipes = {}
		for i = 1, 60 do
			recipes[i] = Recipe(40000 + i, "Receta " .. i, { skill = i })
		end
		WithTab(recipes, nil, function(env)
			local host, tab = MakeTab(env)
			tab.Refresh()
			AssertTrue(Find(host, function(w) return w._kind == "FontString" and w._text == T("loading") end) ~= nil, "the loading text shows")
			env.Pump(1)
			AssertEq(tab.getState().loading, true, "still loading after one slice")
			tab.Cancel()
			local calls = env.client.calls.info
			env.Pump()
			AssertEq(env.client.calls.info, calls, "no slice runs after the cancel")
			AssertEq(tab.getState().loading, false, "the tab is not loading")
			AssertEq(#tab.getState().allRows, 0, "the cancelled list keeps nothing")
			tab.Refresh()
			env.Pump()
			AssertEq(#tab.getState().allRows, 60, "the next visit lists the recipes")
		end)
	end)

	Test("Unknown recipes tab: a second visit rebuilds nothing, and the cell widths are measured once per list, not per draw or scroll step", function()
		local recipes = {}
		for i = 1, 30 do
			recipes[i] = Recipe(50000 + i, "Receta de prueba número " .. i, { skill = i })
		end
		WithTab(recipes, nil, function(env)
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			local measuredAfterBuild = env.measures()
			AssertTrue(measuredAfterBuild > 0, "the list was measured")
			local box = Find(host, function(w) return w._kind == "Frame" and w._scripts.OnMouseWheel ~= nil end)
			for _ = 1, 5 do
				box._scripts.OnMouseWheel(box, -1)
			end
			AssertEq(env.measures(), measuredAfterBuild, "a scroll step measures nothing")
			local sources = env.client.calls.source
			tab.Refresh()
			env.Pump()
			AssertEq(env.client.calls.source, sources, "the second visit reads no source text again")
			AssertEq(#tab.getState().allRows, 30, "and lists the same recipes")
		end)
	end)

	Test("Unknown recipes tab: the search sends the teaching item's id and its own name; with the Auction House closed it says so; with no sold recipe it says that", function()
		WithTab({
			Recipe(801, "Frasco de los titanes", { skill = 300, output = 5801 }),
			Recipe(802, "Sin venta", { skill = 100 }),
		}, { [801] = 6801 }, function(env)
			env.prices["i:6801"] = 50000
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			local row = RowButton(host, 801)
			row._act._scripts.OnClick(row._act)
			AssertEq(#env.emitted, 1, "one search is sent")
			local reagent = env.emitted[1].payload.reagents[1]
			AssertEq(reagent.itemID, 6801, "the search uses the teaching item's id, never the crafted item 5801")
			AssertEq(reagent.name, "Item 6801", "the search uses the item's own name, not the recipe's")

			env.setGate(false)
			row._act._scripts.OnClick(row._act)
			AssertEq(#env.emitted, 1, "closed: nothing is sent")
			AssertEq(env.notes[#env.notes], T("unk_ah_closed"), "closed: the note says the Auction House is closed")

			env.setGate(true)
			AssertEq(#env.notes, 1, "only the closed-house note so far")
		end)
	end)

	Test("Unknown recipes tab: with no recipe of the list sold on the Auction House, the list says so and the search says so", function()
		WithTab({ Recipe(802, "Sin venta", { skill = 100 }) }, {}, function(env)
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			AssertEq(#tab.getState().filtered, 0, "the recipe is not listed: no teaching item")
			AssertTrue(Find(host, function(w) return w._kind == "FontString" and w._text == T("unk_no_tradeable") and w._shown end) ~= nil, "the empty state says that no recipe is sold")
			local label = Find(host, function(w) return w._kind == "FontString" and w._text == T("unk_search_all_ah") end)
			AssertTrue(label ~= nil, "the search-all button exists")
			label._parent._scripts.OnClick(label._parent)
			AssertEq(#env.emitted, 0, "nothing is searched")
			AssertEq(env.notes[#env.notes], T("unk_no_tradeable"), "the note says that no recipe of the list is sold")
		end)
	end)

	Test("Unknown recipes tab: with no profession open the list says so, and no recipe is asked of the client", function()
		WithTab({ Recipe(803, "Poción", { skill = 100, output = 7803 }) }, { [803] = 6803 }, function(env)
			env.client.api.GetBaseProfessionInfo = function() return nil end
			env.client.api.GetAllRecipeIDs = function() return {} end
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			AssertEq(#tab.getState().allRows, 0, "no profession: no row")
			AssertTrue(Find(host, function(w) return w._kind == "FontString" and w._text == T("unk_no_prof") and w._shown end) ~= nil, "the empty state asks for a profession")
		end)
	end)

	Test("Unknown recipes tab: search all sends only the teaching items, each once, and a recipe with no teaching item is never among them", function()
		WithTab({
			Recipe(811, "Uno", { skill = 100 }),
			Recipe(812, "Dos", { skill = 110 }),
			Recipe(813, "Tres", { skill = 120 }),
			Recipe(814, "Maestro", { skill = 130 }),
		}, { [811] = 6811, [812] = 6811, [813] = 6813 }, function(env)
			local host, tab = MakeTab(env)
			tab.Refresh()
			env.Pump()
			AssertEq(#tab.getState().filtered, 3, "the trainer's recipe is not listed")
			local label = Find(host, function(w) return w._kind == "FontString" and w._text == T("unk_search_all_ah") end)
			label._parent._scripts.OnClick(label._parent)
			AssertEq(#env.emitted, 1, "one search is sent")
			local reagents = env.emitted[1].payload.reagents
			local seen = {}
			for i = 1, #reagents do
				seen[reagents[i].itemID] = (seen[reagents[i].itemID] or 0) + 1
			end
			AssertEq(#reagents, 2, "two teaching items: each once")
			AssertEq(seen[6811], 1, "the item taught twice is searched once")
			AssertEq(seen[6813], 1, "the other item is searched")
			AssertEq(seen[6814], nil, "no item of the recipe with no teaching item")
		end)
	end)

	Test("Unknown recipes tab: both languages show the same texts of the tab, with the es and en entries of every key", function()
		local keys = {
			"unk_no_tradeable", "unk_ah_closed", "unk_search_all_ah", "unk_btn_search_one", "unk_col_price", "unk_col_recipe", "unk_btn_search", "unk_list_note",
			"unk_empty", "unk_no_prof", "loading",
		}
		for _, key in ipairs(keys) do
			local entry = Agio.Strings.Entry("prof", key)
			AssertTrue(entry ~= nil and type(entry.es) == "string" and entry.es ~= "", "es text of " .. key)
			AssertTrue(entry ~= nil and type(entry.en) == "string" and entry.en ~= "", "en text of " .. key)
		end
		AssertEq(Agio.Strings.Entry("prof", "unk_col_gain"), nil, "the gain column text is removed")
		AssertEq(Agio.Strings.Entry("prof", "unk_payback"), nil, "the payback text is removed")
		for _, dead in ipairs({ "unk_bound", "unk_not_tradeable", "unk_source_note", "unk_subtitle", "unk_filter_all", "unk_filter_ah", "unk_filter_other", "unk_buy_click_note", "unk_col_skill", "unk_col_source", "unk_aside_skill", "source" }) do
			AssertEq(Agio.Strings.Entry("prof", dead), nil, dead .. " is removed (the source filter and the bound texts are gone)")
		end
		local savedConfig = Agio.Config
		local function InLanguage(lang, key)
			Agio.Config = { Get = function(k) if k == "uiLanguage" then return lang end return nil end }
			local text = Agio.Strings.T("prof", key)
			Agio.Config = savedConfig
			return text
		end
		local enNoTradeable, esNoTradeable = InLanguage("en", "unk_no_tradeable"), InLanguage("es", "unk_no_tradeable")
		AssertTrue(enNoTradeable ~= esNoTradeable, "the two languages differ")
		AssertTrue(InLanguage("en", "unk_ah_closed"):find("Auction House", 1, true) ~= nil, "the English text names the Auction House")
		AssertTrue(esNoTradeable:find("subasta", 1, true) ~= nil, "the Spanish text is the Auction House")
		AssertTrue(esNoTradeable:find("puedes", 1, true) == nil and esNoTradeable:find("podés", 1, true) == nil, "no voseo")
	end)
end
