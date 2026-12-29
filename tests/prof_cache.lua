-- Offline tests of the profession cache (Core/ProfessionCache.lua): the recipes of the open profession are saved, the other saved
-- professions get their rows ready in the background, and combat or a busy advisor holds that work.
-- Loaded by tests/run.lua: assert(loadfile("../tests/prof_cache.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Cache, Model, CP = Agio.MODULES.ProfessionCache, Agio.MODULES.AdvisorModel, Agio.MODULES.CraftProfit

	-- Alchemy (1101-1103, 1103 not learned) is open; Cooking (1201-1202) is only saved. Recipe r makes item r + 1000.
	local function WithProfessions(body)
		local saved = {
			ts = _G.C_TradeSkillUI, timer = _G.C_Timer, clock = _G.debugprofilestop, combat = _G.InCombatLockdown,
			own = Model.CraftProfessions, build = Model.BuildRow, recipes = Agio.db.profRecipes, key = Agio.Characters.GetCurrentKey,
		}
		local env = { queue = {}, built = {}, open = "Alchemy", linked = false, combat = false }
		_G.C_TradeSkillUI = {
			GetBaseProfessionInfo = function() return { professionName = env.open } end,
			IsTradeSkillLinked = function() return env.linked end,
			GetAllRecipeIDs = function() return { 1101, 1102, 1103 } end,
			GetRecipeInfo = function(id) return { learned = id ~= 1103 } end,
			GetRecipeSchematic = function(id) return { outputItemID = id + 1000 } end,
		}
		_G.C_Timer = { After = function(_, fn) env.queue[#env.queue + 1] = fn end }
		_G.debugprofilestop = nil
		_G.InCombatLockdown = function() return env.combat end
		Model.CraftProfessions = function() return { { id = 171, label = "Alchemy" }, { id = 185, label = "Cooking" } } end
		Model.BuildRow = function(id, opts)
			env.built[#env.built + 1] = id
			env.finder = opts.findRecipeByOutput
			return { recipeID = id, name = "R" .. id, profit = id, complete = true }
		end
		Agio.Characters.GetCurrentKey = function() return "Tester@normal" end
		Agio.db.profRecipes = { ["Tester@normal"] = { Cooking = { all = { 1201, 1202 }, learned = { 1201, 1202 } } } }
		Cache.Forget()
		CP.ForgetOutputIndex()
		function env.Drain(limit)
			local n = 0
			while #env.queue > 0 and n < (limit or 200) do
				n = n + 1
				table.remove(env.queue, 1)()
			end
			return n
		end
		local ok, err = pcall(body, env)
		_G.C_TradeSkillUI, _G.C_Timer, _G.debugprofilestop, _G.InCombatLockdown = saved.ts, saved.timer, saved.clock, saved.combat
		Model.CraftProfessions, Model.BuildRow, Agio.db.profRecipes = saved.own, saved.build, saved.recipes
		Agio.Characters.GetCurrentKey = saved.key
		Cache.Forget()
		CP.ForgetOutputIndex()
		if not ok then
			error(err, 0)
		end
	end

	Test("Profession cache: the first opening gets every saved profession ready, each with its own sub-recipes", function()
		WithProfessions(function(env)
			Cache.StartPreload()
			env.Drain()
			local rows = Cache.GetView("Cooking", Cache.Signature({ 1201, 1202 }, false, "min"))
			AssertTrue(rows ~= nil, "Cooking is ready without opening it")
			AssertEq(#rows, 2, "with its rows")
			AssertEq(rows[1].recipeID, 1202, "in the order of the list")
			AssertEq(env.finder(2201), 1201, "its sub-recipes are looked up in its own recipes")
			AssertEq(env.finder(2101), nil, "never in the open profession's")
			Cache.StartPreload()
			AssertEq(#env.queue, 0, "once per session")
		end)
	end)

	Test("Profession cache: the open profession is saved once with what is learned; another player's is not", function()
		WithProfessions(function(env)
			env.linked = true
			AssertEq(Cache.Capture(), false, "a linked profession is not the character's")
			env.linked = false
			AssertEq(Cache.Capture(), true, "the open profession is saved")
			local entry = Agio.db.profRecipes["Tester@normal"].Alchemy
			AssertEq(#entry.all, 3, "every recipe")
			AssertEq(table.concat(entry.learned, ","), "1101,1102", "and the learned ones apart")
			AssertEq(Cache.Capture(), false, "not again while nothing changed")
			env.Drain()
			AssertTrue(Cache.GetView("Alchemy", Cache.Signature({ 1101, 1102 }, false, "min")) ~= nil, "and its rows get ready")
		end)
	end)

	Test("Profession cache: nothing is read in combat or while the advisor builds its rows", function()
		WithProfessions(function(env)
			env.combat = true
			Cache.StartPreload()
			env.Drain(5)
			AssertEq(#env.built, 0, "combat holds the work")
			AssertEq(#env.queue, 1, "and it tries again later")
			env.combat = false
			env.Drain()
			AssertEq(#env.built, 2, "it goes on afterwards")
		end)
	end)
end
