-- Live prices of the profession windows (Agio.PriceFeed, GitHub #220, Professions part). The profit advisor rebuilds the rows
-- that read a moved price while it is open, in batches; the material list does the same for the queue's rows while it is open
-- on its own; the Unknown tab reprices its rows; a closed window does no work and is up to date when shown; a full scan
-- (no keys) refreshes an open window once. The craft trees are a fixture: CraftProfit.BuildCraftTree is replaced by a function
-- that prices the recipes from a table and counts its calls per recipe, so a test sees exactly which recipes were rebuilt.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/prof_price_feed.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	local MaterialList = Agio.UI.MaterialList
	local Model = Agio.MODULES.AdvisorModel
	local CP = Agio.MODULES.CraftProfit
	local Feed = Agio.PriceFeed
	assert(Advisor and MaterialList and Model and CP and Feed and Agio.CraftQueue and Agio.PriceEngine,
		"prof_price_feed: the advisor, the material list, the model, CraftProfit, PriceFeed and CraftQueue must be loaded first")

	-- The recipes. 1001 reads 6001 and 6002. 1002 reads 6003, which its sub-recipe 1003 makes from 6004. 2001..2012 are the
	-- list's filler: each reads the shared reagent 8888 and a reagent of its own (8000 + n), so the list scrolls. 3001 and 3002
	-- are unknown recipes (not learned): 3001 is tradeable (its recipe item is 9001), 3002 is not.
	local RECIPES = {
		[1001] = { out = 5001, reagents = { { itemID = 6001, qty = 2 }, { itemID = 6002, qty = 1 } } },
		[1002] = { out = 5002, reagents = { { itemID = 6003, qty = 1, sub = 1003 } } },
		[1003] = { out = 6003, reagents = { { itemID = 6004, qty = 3 } } },
		[3001] = { out = 5003, reagents = { { itemID = 6001, qty = 1 } } },
		[3002] = { out = 5004, reagents = { { itemID = 6002, qty = 1 } } },
	}
	local FILLER, ALL_IDS = {}, { 1001, 1002, 1003, 3001, 3002 }
	for n = 1, 12 do
		local id = 2000 + n
		FILLER[#FILLER + 1] = id
		ALL_IDS[#ALL_IDS + 1] = id
		RECIPES[id] = { out = 7000 + n, reagents = { { itemID = 8888, qty = 1 }, { itemID = 8000 + n, qty = 1 } } }
	end

	local DEFAULT_PRICES = {
		["i:6001"] = 100, ["i:6002"] = 50, ["i:6003"] = 400, ["i:6004"] = 20,
		["i:5001"] = 1000, ["i:5002"] = 1000, ["i:5003"] = 900, ["i:5004"] = 60,
		["i:9001"] = 50000, ["i:8888"] = 10,
	}
	for n = 1, 12 do
		DEFAULT_PRICES["i:" .. (7000 + n)] = 300
		DEFAULT_PRICES["i:" .. (8000 + n)] = 5
	end

	-- A stub widget, as the other profession tests build them (their children, scripts and shown state are readable).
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

	-- Runs with the fixture installed: the frames of the windows are stub widgets, the timers are a queue run by the test, the
	-- craft trees and the prices are the fixture. Everything is restored afterwards, pass or fail.
	---@param fn fun(env: table)
	local function WithFixture(fn)
		local saved = {
			createFrame = _G.CreateFrame,
			tradeSkill = _G.C_TradeSkillUI,
			timer = _G.C_Timer,
			build = CP.BuildCraftTree,
			requestIndex = CP.RequestOutputIndex,
			reference = Agio.PriceEngine.GetReference,
			demand = Agio.PriceEngine.GetDemand,
			getCurrentKey = Agio.Characters.GetCurrentKey,
			profQueue = Agio.db.profQueue,
		}
		local prices = {}
		for k, v in pairs(DEFAULT_PRICES) do
			prices[k] = v
		end
		local timers = {}
		local builds = {}
		local env = { prices = prices, builds = builds, timers = timers, refreshes = 0 }

		local function Price(key)
			return prices[key] or 0
		end

		-- The reagents of a recipe with the cost of one craft: a sub-recipe's craft is the cheaper source when it is cheaper.
		local function Reagents(def)
			local list, craftCost = {}, 0
			for _, r in ipairs(def.reagents) do
				local key = "i:" .. tostring(r.itemID)
				local unit, source = Price(key), "ah"
				local children, subCost = nil, nil
				if r.sub and RECIPES[r.sub] then
					children, subCost = Reagents(RECIPES[r.sub])
				end
				if subCost and subCost > 0 and (unit <= 0 or subCost < unit) then
					unit, source = subCost, "craft"
				end
				list[#list + 1] = {
					itemID = r.itemID, itemKey = key, qty = r.qty, name = "Reagent " .. r.itemID,
					unitCost = unit, totalCost = unit * r.qty, bestSource = source, costSource = source,
					children = children, childOutputQty = 1,
				}
				craftCost = craftCost + unit * r.qty
			end
			return list, craftCost
		end

		CP.BuildCraftTree = function(recipeID)
			builds[recipeID] = (builds[recipeID] or 0) + 1
			local def = RECIPES[recipeID]
			if not def then
				return nil
			end
			local list, craftCost = Reagents(def)
			local out = Price("i:" .. def.out)
			return {
				recipeID = recipeID, name = "Recipe " .. recipeID, outputItemID = def.out, outputQty = 1,
				craftCost = craftCost, outputValue = out, saleChannel = "auction",
				profit = out - craftCost, complete = out > 0, allReagentsPriced = true, reagents = list,
			}
		end
		CP.RequestOutputIndex = function(_, onReady)
			if onReady then
				onReady()
			end
			return false
		end
		Agio.PriceEngine.GetReference = function(key, opts)
			local v = prices[key]
			if v == nil then
				return nil
			end
			return v, 0, (type(opts) == "table" and opts.market) and "typical" or "lowest"
		end
		Agio.PriceEngine.GetDemand = function() return nil end
		Agio.Characters.GetCurrentKey = function() return "Tester-Fixture" end
		Agio.db.profQueue = {}
		_G.CreateFrame = function(kind, name, parent)
			return NewWidget(kind, name, parent)
		end
		_G.C_TradeSkillUI = {
			GetAllRecipeIDs = function() return ALL_IDS end,
			GetRecipeInfo = function(id)
				if id == 3001 then
					return { name = "Recipe 3001", learned = false, learnedSkill = 300, sourceType = 1, recipeItemID = 9001 }
				elseif id == 3002 then
					return { name = "Recipe 3002", learned = false, learnedSkill = 250, sourceType = 0 }
				end
				return { name = "Recipe " .. id, learned = true }
			end,
			GetBaseProfessionInfo = function() return { professionName = "Fixture" } end,
		}
		_G.C_Timer = {
			After = function(_, fn)
				timers[#timers + 1] = fn
			end,
		}

		-- Runs the next queued timer; false when none is queued.
		env.runOne = function()
			local fn = table.remove(timers, 1)
			if fn then
				fn()
			end
			return fn ~= nil
		end
		-- Runs timers until `done()` is true or none is left.
		env.runUntil = function(done)
			local guard = 0
			while not done() and env.runOne() do
				guard = guard + 1
				if guard > 200 then
					error("prof_price_feed: timers do not settle")
				end
			end
		end
		-- Runs timers until none is left (a guard stops a loop).
		env.drain = function()
			local guard = 0
			while env.runOne() do
				guard = guard + 1
				if guard > 200 then
					error("prof_price_feed: timers do not settle")
				end
			end
		end
		-- The windows' frames count their own refreshes: the advisor's Refresh is wrapped for the test.
		local realRefresh = Advisor.Refresh
		Advisor.Refresh = function(...)
			env.refreshes = env.refreshes + 1
			return realRefresh(...)
		end
		local realMatRefresh = MaterialList.Refresh
		env.matRefreshes = 0
		MaterialList.Refresh = function(...)
			env.matRefreshes = env.matRefreshes + 1
			return realMatRefresh(...)
		end

		local ok, err = pcall(fn, env)

		Advisor.Refresh = realRefresh
		MaterialList.Refresh = realMatRefresh
		Advisor.Close()
		MaterialList.Close()
		_G.CreateFrame = saved.createFrame
		_G.C_TradeSkillUI = saved.tradeSkill
		_G.C_Timer = saved.timer
		CP.BuildCraftTree = saved.build
		CP.RequestOutputIndex = saved.requestIndex
		Agio.PriceEngine.GetReference = saved.reference
		Agio.PriceEngine.GetDemand = saved.demand
		Agio.Characters.GetCurrentKey = saved.getCurrentKey
		Agio.db.profQueue = saved.profQueue
		Feed.ClearLive("test")
		if not ok then
			error(err, 0)
		end
	end

	-- The advisor's list: its viewport (the parent of the row buttons) and the shown rows of one kind.
	local function Viewport()
		local function Walk(node)
			if type(node) ~= "table" then
				return nil
			end
			for _, child in ipairs(node._children or {}) do
				if child._row ~= nil then
					return node
				end
				local found = Walk(child)
				if found then
					return found
				end
			end
			return nil
		end
		return Walk(_G.AgioProfitAdvisor)
	end

	local function Shown(vp, kind)
		local out = {}
		for _, child in ipairs(vp and vp._children or {}) do
			if child._kind == kind and child._shown then
				out[#out + 1] = child
			end
		end
		return out
	end

	-- How many shown text widgets under `node` read `text` (the list row and the side panel both show a recipe's name).
	local function CountText(node, text)
		local n = 0
		if type(node) ~= "table" then
			return 0
		end
		if node._kind == "FontString" and node._shown and node._text == text then
			n = n + 1
		end
		for _, child in ipairs(node._children or {}) do
			n = n + CountText(child, text)
		end
		return n
	end

	-- Opens the advisor on the fixture: the list is built, and every queued timer has run.
	local function OpenAdvisor(env)
		Advisor.Open()
		env.drain()
	end

	local function Reset(env)
		for id in pairs(env.builds) do
			env.builds[id] = nil
		end
	end

	local function RowCost(recipeID)
		local row = Advisor.GetRow(recipeID)
		return row and row.cost
	end

	-- A price read by the browse: published while the windows are closed, so they start from these values.
	local function PublishInitial()
		Feed.Publish(DEFAULT_PRICES, "browse")
	end

	-- A price moves: the craft trees read it from the fixture, and the browse publishes it to the open windows.
	local function Move(env, key, value)
		env.prices[key] = value
		Feed.Publish({ [key] = value }, "browse")
	end

	Test("Live prices: a reagent price rebuilds only the recipes that read it, a sub-recipe's reagent included", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			Reset(env)

			Move(env, "i:6001", 120)
			env.drain()
			AssertEq(env.builds[1001], 1, "1001 reads 6001 and is rebuilt once")
			AssertEq(env.builds[1002], nil, "1002 does not read 6001")
			AssertEq(env.builds[1003], nil, "1003 does not read 6001")
			AssertEq(RowCost(1001), 2 * 120 + 50, "the rebuilt row carries the new price")

			Reset(env)
			Move(env, "i:6004", 30)
			env.drain()
			AssertEq(env.builds[1003], 1, "1003 reads 6004 directly")
			AssertEq(env.builds[1002], 1, "1002 reads 6004 through its sub-recipe")
			AssertEq(env.builds[1001], nil, "1001 does not read 6004")
			AssertEq(RowCost(1002), 3 * 30, "the sub-recipe's cheaper craft is priced from the new reagent")
		end)
	end)

	Test("Live prices: an item nobody reads wakes nothing", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			Reset(env)
			local refreshes = env.refreshes

			Move(env, "i:9999", 5)
			env.drain()
			AssertEq(next(env.builds), nil, "no recipe is rebuilt")
			AssertEq(env.refreshes, refreshes, "the advisor does not refresh")
		end)
	end)

	Test("Live prices: a closed window does no work and is up to date when shown", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			Advisor.Close()
			Reset(env)
			local refreshes = env.refreshes

			Move(env, "i:6001", 200)
			env.drain()
			AssertEq(next(env.builds), nil, "a closed advisor rebuilds nothing")
			AssertEq(env.refreshes, refreshes, "a closed advisor does not refresh")

			OpenAdvisor(env)
			AssertEq(RowCost(1001), 2 * 200 + 50, "shown again, the advisor carries the price read while it was closed")
		end)
	end)

	Test("Live prices: a full scan (no keys) refreshes the open advisor once", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			local base = env.refreshes

			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = Agio.AH.PlayerHouseKey(), source = "fullscan" })
			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = Agio.AH.PlayerHouseKey(), source = "fullscan" })
			env.drain()
			AssertEq(env.refreshes, base + 1, "a full scan refreshes the open advisor once")
		end)
	end)

	Test("Live prices: the list keeps its scroll, its selection and its expanded recipe when a price moves", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			local vp = Viewport()
			AssertTrue(vp ~= nil, "the advisor list has a viewport")

			-- Scroll down by one wheel notch (three rows): the first shown row is the fourth one.
			local box = vp._parent
			box._scripts.OnMouseWheel(box, -1)
			AssertEq(Shown(vp, "row")[1]._idx, 4, "scrolled: the first shown row is the fourth")

			-- Select and expand the second shown row.
			local clicked = Shown(vp, "row")[2]
			local recipeID = clicked._row.recipeID
			clicked._scripts.OnClick(clicked)
			AssertEq(#Shown(vp, "line"), 2, "the expanded recipe shows its two reagents")
			AssertTrue(CountText(_G.AgioProfitAdvisor, Agio.Money.FormatCompact(RowCost(recipeID))) >= 2, "the selected recipe shows in the side panel")

			-- The shared reagent moves: every filler moves alike, so the order of the list (and the clicked row) does not change.
			Reset(env)
			Move(env, "i:8888", 11)
			env.drain()

			AssertEq(env.builds[recipeID], 1, "the expanded recipe is rebuilt")
			AssertEq(RowCost(recipeID), 11 + 5, "its new cost is shown")
			AssertEq(Shown(vp, "row")[1]._idx, 4, "the scroll position is kept")
			AssertEq(#Shown(vp, "line"), 2, "the expanded recipe stays expanded")
			AssertTrue(CountText(_G.AgioProfitAdvisor, Agio.Money.FormatCompact(RowCost(recipeID))) >= 2,
				"the selected recipe stays selected, its side panel shows the new cost")
		end)
	end)

	Test("Live prices: a large change is rebuilt in batches across frames", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			OpenAdvisor(env)
			Reset(env)

			-- Every filler reads 8888: twelve recipes move together, more than one batch of six.
			local refreshes = env.refreshes
			Move(env, "i:8888", 11)
			env.runUntil(function() return next(env.builds) ~= nil end)
			local first = 0
			for _, id in ipairs(FILLER) do
				first = first + (env.builds[id] or 0)
			end
			AssertEq(first, 6, "the first frame rebuilds one batch of six")
			AssertTrue(#env.timers >= 1, "the next batch waits for the next frame")
			env.drain()
			for _, id in ipairs(FILLER) do
				AssertEq(env.builds[id], 1, "each filler that reads the price is rebuilt once")
			end
			AssertEq(env.refreshes, refreshes, "the batches are not a full refresh")
			AssertEq(RowCost(FILLER[12]), 11 + 5, "the last filler carries the new shared price (its own reagent stays 5)")
		end)
	end)

	Test("Live prices: the material list reprices the queue's cached rows while it is open alone, and shows them when reopened", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			Agio.CraftQueue.Add(1001, 1)
			Agio.CraftQueue.Add(1002, 1)
			MaterialList.Open()
			env.drain()
			Reset(env)
			local refreshes = env.matRefreshes

			Move(env, "i:6001", 150)
			env.drain()
			AssertEq(env.builds[1001], 1, "the queued recipe that reads 6001 is rebuilt")
			AssertEq(env.builds[1002], nil, "the queued recipe that does not read 6001 is kept")
			AssertEq(env.matRefreshes, refreshes + 1, "the list refreshes only then")
			local leaf
			for _, row in ipairs(MaterialList.GetRows()) do
				if row.itemID == 6001 then
					leaf = row
				end
			end
			AssertTrue(leaf ~= nil, "6001 is a material of the queue")
			AssertEq(leaf.cost, 2 * 150, "the list shows the new cost")

			Reset(env)
			refreshes = env.matRefreshes
			Move(env, "i:9999", 5)
			env.drain()
			AssertEq(env.matRefreshes, refreshes, "an item the queue does not read does not refresh the list")
			AssertEq(next(env.builds), nil, "and rebuilds nothing")

			-- Closed: the change is missed; shown again, the list rebuilds its queue rows once and shows them.
			MaterialList.Close()
			Reset(env)
			Move(env, "i:6002", 70)
			env.drain()
			AssertEq(next(env.builds), nil, "a closed list rebuilds nothing")

			MaterialList.Open()
			local onShow = _G.AgioMaterialListFrame and _G.AgioMaterialListFrame._scripts.OnShow
			AssertTrue(type(onShow) == "function", "the list frame has its show hook")
			onShow(_G.AgioMaterialListFrame)
			env.drain()
			AssertEq(env.builds[1001], 1, "shown again, the queued recipe that reads 6002 is rebuilt")
			for _, row in ipairs(MaterialList.GetRows()) do
				if row.itemID == 6002 then
					AssertEq(row.cost, 70, "the list shows the price read while it was closed")
				end
			end
		end)
	end)

	Test("Live prices: a full scan reprices every queued row once while the material list is open", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			Advisor.Close()
			PublishInitial()
			Agio.CraftQueue.Add(1001, 1)
			Agio.CraftQueue.Add(1002, 1)
			MaterialList.Open()
			env.drain()
			Reset(env)
			local refreshes = env.matRefreshes

			Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = Agio.AH.PlayerHouseKey(), source = "fullscan" })
			env.drain()
			AssertEq(env.builds[1001], 1, "the first queued recipe is rebuilt once")
			AssertEq(env.builds[1002], 1, "the second queued recipe is rebuilt once")
			AssertEq(env.matRefreshes, refreshes + 1, "the list refreshes once")
		end)
	end)

	Test("Live prices: the unknown recipes reprice their teaching item only, and keep their order", function()
		WithFixture(function(env)
			Feed.ClearLive("test")
			local savedTaught = Agio.RecipeItems.BY_SPELL
			Agio.RecipeItems.BY_SPELL = { [3001] = 9001, [3002] = 9002 }
			local ok, err = pcall(function()
				local job = Model.StartUnknownBuild()
				while Model.StepUnknownBuild(job) == "running" do
				end
				local rows = job.rows
				AssertEq(#rows, 2, "two unknown recipes")
				local r3001, r3002
				for _, r in ipairs(rows) do
					if r.recipeID == 3001 then r3001 = r end
					if r.recipeID == 3002 then r3002 = r end
				end
				AssertEq(rows[1], r3002, "the lower skill comes first (3002 at 250, then 3001 at 300)")
				AssertEq(r3001.recipePrice, 50000, "the teaching item's price")
				AssertEq(r3002.recipePrice, nil, "a teaching item nobody sells has no price")
				AssertEq(r3001.craftGain, nil, "no craft gain on the row")

				-- The teaching item moves: only 3001 is repriced, in place.
				env.prices["i:9001"] = 80000
				AssertEq(Model.RepriceUnknownRows(rows, { ["i:9001"] = true }), 1, "only the row of 9001 is repriced")
				AssertEq(r3001.recipePrice, 80000, "the new teaching item price")
				AssertEq(rows[2], r3001, "the rows keep their identity and their order")

				-- A reagent of 3002 moves: no row reads it any more, so nothing is repriced.
				env.prices["i:6002"] = 500
				AssertEq(Model.RepriceUnknownRows(rows, { ["i:6002"] = true }), 0, "no row reads a reagent: nothing repriced")
			end)
			Agio.RecipeItems.BY_SPELL = savedTaught
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("AdvisorModel: a row depends on its output, its reagents and their sub-recipes; a suffixed key is another price", function()
		WithFixture(function()
			local row = Model.BuildRow(1002, nil)
			AssertTrue(row ~= nil, "1002 is built")
			AssertEq(Model.UsesItem(row, { ["i:5002"] = true }), true, "the output item")
			AssertEq(Model.UsesItem(row, { ["i:6003"] = true }), true, "a direct reagent")
			AssertEq(Model.UsesItem(row, { ["i:6004"] = true }), true, "a reagent of a sub-recipe")
			AssertEq(Model.UsesItem(row, { ["i:6001"] = true }), false, "an item the row does not read")
			AssertEq(Model.UsesKey("i:6004"), true, "the index knows the sub-recipe's reagent")
			AssertEq(Model.UsesKey("i:4242"), false, "the index does not know an unread item")

			local suffixed = { tree = { reagents = { { itemID = 6001, itemKey = "i:6001:42" } } } }
			AssertEq(Model.UsesItem(suffixed, { ["i:6001"] = true }), false, "a suffixed key is not the plain item")
			AssertEq(Model.UsesItem(suffixed, { ["i:6001:42"] = true }), true, "the suffixed key itself")
		end)
	end)

	Test("AdvisorModel.RepriceRows: rebuilds the rows that read the keys, keeps a row whose rebuild returns nil", function()
		WithFixture(function()
			local rows = { Model.BuildRow(1001, nil), Model.BuildRow(1002, nil), Model.BuildRow(1003, nil) }
			local kept = rows[1]
			AssertEq(Model.RepriceRows(rows, { ["i:6004"] = true }, nil), 2, "the sub-recipe's reagent rebuilds 1002 and 1003")
			AssertEq(rows[1], kept, "1001 is not rebuilt")

			local missing = RECIPES[1001]
			RECIPES[1001] = nil
			local single = { kept }
			local rebuilt = Model.RepriceRows(single, { ["i:6001"] = true }, nil)
			RECIPES[1001] = missing
			AssertEq(rebuilt, 0, "a rebuild that returns nil rebuilds nothing")
			AssertEq(single[1], kept, "the row is kept when its rebuild returns nil")
		end)
	end)
end
