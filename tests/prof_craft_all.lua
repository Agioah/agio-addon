-- Offline tests for Craft all (Agio_Professions/Core/CraftQueue.lua: GetCraftAll, CraftAll, IsCraftAllBusy; AdvisorModel.MaxCraftsDirect;
-- the button of UI/QueueAside.lua). One hardware click sends ONE C_TradeSkillUI.CraftRecipe(recipeID, n), n = the most the bags
-- allow up to the queued count. Each confirmed craft takes one off the queue entry; the batch ends with its last result. The
-- client's cast and result events may come in either order. Registered in tests/run.lua after CraftQueue.lua and QueueAside.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local CQ = Agio.CraftQueue
	local Model = Agio.MODULES.AdvisorModel
	local CP = Agio.MODULES.CraftProfit
	local QA = Agio.UI and Agio.UI.QueueAside
	AssertTrue(CQ ~= nil and Model ~= nil and CP ~= nil and QA ~= nil,
		"CraftQueue, AdvisorModel, CraftProfit and QueueAside must be loaded before this test")

	local KEY = "Tester@craftall"

	--- Runs fn with an empty queue and pending list, a clock the test moves (GetTime), a player cast it sets (UnitCastingInfo), the
	--- bags it fills (Agio.Inventory.GetCount), recipe trees and enchant flags it sets, a CraftRecipe stub that records its calls, and
	--- a timer stub that keeps the refreshes it schedules. Every global and saved value is restored afterwards.
	---@param fn fun(env: table)
	local function WithEnv(fn)
		local saved = {
			ts = _G.C_TradeSkillUI,
			getTime = _G.GetTime,
			casting = _G.UnitCastingInfo,
			timer = _G.C_Timer,
			key = Agio.Characters.GetCurrentKey,
			queue = Agio.db.profQueue,
			checked = Agio.db.profMatChecked,
			notify = Agio.Kit.Notify,
			emit = Agio.Events.Emit,
			getCount = Agio.Inventory.GetCount,
			buildTree = CP.BuildCraftTree,
			extract = CP.ExtractSchematic,
			isEnchant = CQ.IsEnchantRecipe,
			target = CQ.GetEnchantTarget,
			targetValid = CQ.IsEnchantTargetValid,
			quality = Agio.ItemInfo and Agio.ItemInfo.Quality,
		}
		local env = {
			clock = { now = 0, casting = nil },
			bags = {},
			trees = {},
			enchants = {},
			reqs = nil,
			refuse = false,
			calls = {},
			toasts = {},
			changes = {},
			timers = {},
		}
		_G.GetTime = function() return env.clock.now end
		_G.UnitCastingInfo = function() return env.clock.casting end
		_G.C_Timer = { After = function(delay, fn) env.timers[#env.timers + 1] = { delay = delay, fn = fn } end }
		Agio.Characters.GetCurrentKey = function() return KEY end
		Agio.db.profQueue, Agio.db.profMatChecked = {}, {}
		Agio.Kit.Notify = function(text, kind) env.toasts[#env.toasts + 1] = { text = text, kind = kind } end
		Agio.Events.Emit = function(name, payload)
			if name == CQ.CHANGED_EVENT then
				env.changes[#env.changes + 1] = payload
			end
		end
		Agio.Inventory.GetCount = function(key)
			local id = tonumber(string.match(tostring(key), "^i:(%d+)$"))
			return id and env.bags[id] or 0
		end
		CP.BuildCraftTree = function(recipeID) return env.trees[recipeID] end
		CP.ExtractSchematic = function(recipeID) return { name = "Recipe " .. tostring(recipeID) } end
		CQ.IsEnchantRecipe = function(recipeID) return env.enchants[recipeID] == true end
		CQ.GetEnchantTarget = function() return env.target end
		CQ.IsEnchantTargetValid = function() return env.targetValid ~= false end
		if Agio.ItemInfo then
			Agio.ItemInfo.Quality = function() return 1 end
		end
		_G.C_TradeSkillUI = {
			GetRecipeRequirements = function()
				return env.reqs or { { name = "Forge", type = "station", met = true } }
			end,
			CraftRecipe = function(recipeID, count)
				if env.refuse then
					error("synthetic client refusal", 0)
				end
				env.calls[#env.calls + 1] = { id = recipeID, n = count }
			end,
		}
		CQ.ResetPendingForTests()
		local ok, err = pcall(fn, env)
		CQ.ResetPendingForTests()
		_G.C_TradeSkillUI, _G.GetTime, _G.UnitCastingInfo, _G.C_Timer = saved.ts, saved.getTime, saved.casting, saved.timer
		Agio.Characters.GetCurrentKey, Agio.db.profQueue, Agio.db.profMatChecked = saved.key, saved.queue, saved.checked
		Agio.Kit.Notify, Agio.Events.Emit = saved.notify, saved.emit
		Agio.Inventory.GetCount, CP.BuildCraftTree, CP.ExtractSchematic = saved.getCount, saved.buildTree, saved.extract
		CQ.IsEnchantRecipe = saved.isEnchant
		CQ.GetEnchantTarget, CQ.IsEnchantTargetValid = saved.target, saved.targetValid
		if Agio.ItemInfo then
			Agio.ItemInfo.Quality = saved.quality
		end
		if not ok then
			error(err, 0)
		end
	end

	--- Stores a list as the current character's queue, the one Craft all reads and a craft result writes.
	---@param list table[]
	---@return table[]
	local function StoreQueue(list)
		Agio.db.profQueue[KEY] = list
		return list
	end

	--- Gives a recipe a reagent list and the bag counts it needs.
	---@param env table
	---@param recipeID number
	---@param reagents table[]
	local function SetTree(env, recipeID, reagents)
		env.trees[recipeID] = { name = "Recipe " .. tostring(recipeID), reagents = reagents }
	end

	--- Confirms n crafts in a row (one client result each) and asserts that each one was taken.
	---@param n number
	local function Confirm(n)
		for _ = 1, n do
			AssertEq(CQ.ConfirmCraft(), true, "a client result takes one craft of the batch")
		end
	end

	Test("Craft all: MaxCraftsDirect is the least of the direct materials in the bags, and a sub-recipe is not counted", function()
		WithEnv(function(env)
			local recipeID = 9301
			SetTree(env, recipeID, {
				{ itemID = 93011, qty = 2 },
				{ itemID = 93012, qty = 1, children = { { itemID = 93013, qty = 1 } }, childOutputQty = 2 },
			})
			env.bags[93011], env.bags[93013] = 7, 10
			env.bags[93012] = 0
			AssertEq(Model.MaxCraftsDirect(recipeID, {}), 0, "the sub-item 93012 is not in the bags: a sub-craft is not counted")
			AssertEq(Model.MaxCrafts(recipeID, {}), 3, "the full Max crafts the sub-item from its own reagents")
			env.bags[93012] = 5
			AssertEq(Model.MaxCraftsDirect(recipeID, {}), 3, "the least of 7 // 2 and 5 // 1")
			env.bags[93012] = 1
			AssertEq(Model.MaxCraftsDirect(recipeID, {}), 1, "one sub-item in the bags caps it at one craft")
		end)
	end)

	Test("Craft all: MaxCraftsDirect sums the quantities of one item, skips reagents with no valid id or quantity, and is 0 when none is valid", function()
		WithEnv(function(env)
			SetTree(env, 9302, {
				{ itemID = 93021, qty = 2 },
				{ itemID = 93021, qty = 3 },
				{ qty = 4 },
				{ itemID = 93022, qty = 0 },
				{ itemID = 93023 },
			})
			env.bags[93021], env.bags[93022], env.bags[93023] = 12, 50, 50
			AssertEq(Model.MaxCraftsDirect(9302, {}), 2, "5 of 93021 per craft: 12 // 5, and the invalid reagents are skipped")
			SetTree(env, 9303, { { qty = 2 }, { itemID = 93031, qty = 0 } })
			env.bags[93031] = 9
			AssertEq(Model.MaxCraftsDirect(9303, {}), 0, "no valid reagent: 0")
			AssertEq(Model.MaxCraftsDirect(9304, {}), 0, "a recipe without a tree: 0")
		end)
	end)

	Test("Craft all: the recipe is the first queued one, in order, that is not an enchant and has materials; n is the lesser of its count and its materials", function()
		WithEnv(function(env)
			SetTree(env, 9311, { { itemID = 93111, qty = 1 } })
			SetTree(env, 9312, { { itemID = 93121, qty = 1 } })
			SetTree(env, 9313, { { itemID = 93131, qty = 1 } })
			env.bags[93111], env.bags[93121], env.bags[93131] = 0, 9, 3
			env.enchants[9312] = true
			local q = { { recipeID = 9311, count = 2 }, { recipeID = 9312, count = 4 }, { recipeID = 9313, count = 5 } }
			local recipeID, n, reason = CQ.GetCraftAll(q)
			AssertEq(recipeID, 9313, "9311 has no materials and 9312 is an enchant: the third entry is the one")
			AssertEq(n, 3, "min(count 5, materials 3)")
			AssertEq(reason, nil, "no reason when there is a recipe")
			env.enchants[9312] = nil
			recipeID, n = CQ.GetCraftAll({ { recipeID = 9312, count = 1 } })
			AssertEq(recipeID, 9312, "an enchant-free entry with materials is taken")
			AssertEq(n, 1, "min(count 1, materials 9)")
			env.enchants[9313] = true
			recipeID, n, reason = CQ.GetCraftAll({ { recipeID = 9313, count = 2 }, { recipeID = 9311, count = 2 } })
			AssertEq(recipeID, nil, "no craftable recipe that is not an enchant")
			AssertEq(n, 0, "0 crafts")
			AssertEq(reason, "no_materials", "the reason says the queue has no materials for it")
			recipeID, n, reason = CQ.GetCraftAll({})
			AssertEq(recipeID, nil, "an empty queue has no recipe")
			AssertEq(n, 0, "0 crafts")
			AssertEq(reason, "empty", "the reason is empty")
		end)
	end)

	Test("Craft all: one click sends exactly one CraftRecipe(recipeID, n), toasts the batch and leaves the queue until the results", function()
		WithEnv(function(env)
			SetTree(env, 9321, { { itemID = 93211, qty = 1 } })
			env.bags[93211] = 2
			local q = StoreQueue({ { recipeID = 9321, count = 4 } })
			local ok, reason = CQ.CraftAll(q)
			AssertEq(ok, true, "the batch is sent")
			AssertEq(reason, nil, "no refusal reason")
			AssertEq(#env.calls, 1, "exactly one CraftRecipe call")
			AssertEq(env.calls[1].id, 9321, "the recipe")
			AssertEq(env.calls[1].n, 2, "two: the bags allow two, the queue holds four")
			AssertEq(q[1].count, 4, "the queue is untouched until the client confirms")
			AssertEq(#env.toasts, 1, "one toast for the batch")
			AssertEq(env.toasts[1].text, Agio.Strings.T("prof", "queue_craft_all_sent", 2, "Recipe 9321"), "the toast names the count and the recipe")
			AssertEq(CQ.GetPendingCountForTests(), 1, "one pending entry for the whole batch")
			AssertEq(CQ.GetPendingForTests()[1].batch, true, "the entry is the batch")
			AssertEq(CQ.GetPendingForTests()[1].left, 2, "two results are expected")
		end)
	end)

	Test("Craft all: each confirmed craft takes one off the queue and the batch leaves with its last result", function()
		WithEnv(function(env)
			SetTree(env, 9331, { { itemID = 93311, qty = 1 } })
			env.bags[93311] = 5
			local q = StoreQueue({ { recipeID = 9331, count = 3 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			AssertEq(q[1].count, 3, "three before the first result")
			AssertEq(CQ.ConfirmCraft(), true, "the first result")
			AssertEq(q[1].count, 2, "two after the first result")
			AssertEq(CQ.GetPendingCountForTests(), 1, "the batch is still pending")
			AssertEq(CQ.ConfirmCraft(), true, "the second result")
			AssertEq(q[1].count, 1, "one after the second result")
			AssertEq(CQ.ConfirmCraft(), true, "the last result")
			AssertEq(#q, 0, "the recipe leaves the queue with its last result")
			AssertEq(CQ.GetPendingCountForTests(), 0, "nothing is pending")
			AssertEq(#env.calls, 1, "the results never send another craft: still one CraftRecipe call")
			AssertEq(CQ.ConfirmCraft(), false, "a result with nothing pending changes nothing")
		end)
	end)

	Test("Craft all: the client's events in either order keep the batch bound to the right cast", function()
		WithEnv(function(env)
			SetTree(env, 9341, { { itemID = 93411, qty = 1 } })
			env.bags[93411] = 9
			local q = StoreQueue({ { recipeID = 9341, count = 3 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			local p = CQ.GetPendingForTests()[1]
			-- Order A: each result comes before the next cast starts.
			AssertEq(CQ.OnSpellcastStart("player", "A1", 9341), true, "cast 1 starts")
			AssertEq(p.castGUID, "A1", "cast 1 is bound")
			Confirm(1)
			AssertEq(p.castGUID, nil, "the result of cast 1 clears its binding: the next cast binds again")
			AssertEq(p.castStarted, false, "not started until cast 2 starts")
			AssertEq(CQ.OnSpellcastStart("player", "A2", 9341), true, "cast 2 starts")
			AssertEq(p.castGUID, "A2", "cast 2 is bound")
			Confirm(1)
			AssertEq(CQ.OnSpellcastStart("player", "A3", 9341), true, "cast 3 starts")
			Confirm(1)
			AssertEq(#q, 0, "order A: three results take three crafts")
			AssertEq(CQ.GetPendingCountForTests(), 0, "order A: the batch is done")
		end)

		WithEnv(function(env)
			SetTree(env, 9342, { { itemID = 93421, qty = 1 } })
			env.bags[93421] = 9
			local q = StoreQueue({ { recipeID = 9342, count = 3 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			local p = CQ.GetPendingForTests()[1]
			-- Order B: cast 2 starts before the result of cast 1 comes.
			AssertEq(CQ.OnSpellcastStart("player", "B1", 9342), true, "cast 1 starts")
			AssertEq(CQ.OnSpellcastStart("player", "B2", 9342), true, "cast 2 starts before the result of cast 1")
			AssertEq(p.castGUID, "B2", "cast 2 takes the binding")
			AssertEq(p.ended, 1, "cast 1 is owed its result")
			Confirm(1)
			AssertEq(q[1].count, 2, "the result of cast 1 takes one off")
			AssertEq(p.castGUID, "B2", "the result of cast 1 does not clear the binding of cast 2")
			AssertEq(p.ended, 0, "the owed result is paid")
			AssertEq(CQ.OnSpellcastStart("player", "B3", 9342), true, "cast 3 starts before the result of cast 2")
			AssertEq(p.ended, 1, "cast 2 is owed its result")
			Confirm(1)
			AssertEq(p.castGUID, "B3", "the result of cast 2 leaves cast 3 bound")
			Confirm(1)
			AssertEq(#q, 0, "order B: three results take three crafts")
			AssertEq(CQ.GetPendingCountForTests(), 0, "order B: the batch is done")
		end)
	end)

	Test("Craft all: a cast that fails or is interrupted drops the batch, and the rest stays in the queue", function()
		for _, kind in ipairs({ "failed", "interrupted" }) do
			WithEnv(function(env)
				SetTree(env, 9351, { { itemID = 93511, qty = 1 } })
				env.bags[93511] = 5
				local q = StoreQueue({ { recipeID = 9351, count = 3 } })
				AssertEq(CQ.CraftAll(q), true, "the batch is sent")
				AssertEq(CQ.OnSpellcastStart("player", "I-" .. kind, 9351), true, "the first cast starts")
				AssertEq(CQ.OnSpellcastStopped(kind, "player", "I-" .. kind, 9351), true, kind .. " ends the batch's current cast")
				AssertEq(CQ.GetPendingCountForTests(), 0, kind .. ": nothing is pending")
				AssertEq(q[1].count, 3, kind .. ": the whole queue is untouched")
				AssertEq(CQ.IsCraftAllBusy(), false, kind .. ": Craft all is free again")
			end)
		end

		WithEnv(function(env)
			SetTree(env, 9352, { { itemID = 93521, qty = 1 } })
			env.bags[93521] = 5
			local q = StoreQueue({ { recipeID = 9352, count = 3 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			AssertEq(CQ.OnSpellcastStart("player", "K1", 9352), true, "cast 1 starts")
			Confirm(1)
			AssertEq(CQ.OnSpellcastStart("player", "K2", 9352), true, "cast 2 starts")
			AssertEq(CQ.OnSpellcastStopped("interrupted", "player", "K2", 9352), true, "cast 2 is interrupted")
			AssertEq(q[1].count, 2, "the craft that finished is taken, the interrupted one is not, and the rest stays queued")
			AssertEq(CQ.GetPendingCountForTests(), 0, "the batch is dropped")
		end)
	end)

	Test("Craft all: the result of a cast that finished before the interruption still counts when it comes late", function()
		WithEnv(function(env)
			SetTree(env, 9361, { { itemID = 93611, qty = 1 } })
			env.bags[93611] = 5
			local q = StoreQueue({ { recipeID = 9361, count = 3 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			local p = CQ.GetPendingForTests()[1]
			AssertEq(CQ.OnSpellcastStart("player", "L1", 9361), true, "cast 1 starts")
			AssertEq(CQ.OnSpellcastStart("player", "L2", 9361), true, "cast 2 starts before the result of cast 1")
			AssertEq(CQ.OnSpellcastStopped("interrupted", "player", "L2", 9361), true, "cast 2 is interrupted")
			AssertEq(p.dropped, true, "the batch is dropped but waits for the result it still owes")
			AssertEq(p.left, 1, "one result is owed")
			AssertEq(CQ.IsCraftAllBusy(), true, "while a result is owed, Craft all waits")
			AssertEq(q[1].count, 3, "nothing is taken before the late result")
			AssertEq(CQ.ConfirmCraft(), true, "the late result of cast 1 counts")
			AssertEq(q[1].count, 2, "one taken for the finished cast")
			AssertEq(CQ.GetPendingCountForTests(), 0, "the batch is over")
			AssertEq(CQ.IsCraftAllBusy(), false, "Craft all is free again")
		end)
	end)

	Test("Craft all: a refused batch the client never continues does not block: it is dropped after the grace and Craft all is free", function()
		WithEnv(function(env)
			SetTree(env, 9371, { { itemID = 93711, qty = 1 } })
			env.bags[93711] = 2
			local q = StoreQueue({ { recipeID = 9371, count = 2 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			env.clock.now = 1
			AssertEq(CQ.IsCraftAllBusy(), true, "a fresh batch is busy")
			env.clock.now = 3
			AssertEq(CQ.IsCraftAllBusy(), false, "after the grace with no cast the batch is dropped")
			AssertEq(CQ.GetPendingCountForTests(), 0, "nothing is pending")
			AssertEq(q[1].count, 2, "the queue is untouched")
			AssertEq(CQ.CraftAll(q), true, "Craft all sends again")
			AssertEq(#env.calls, 2, "two CraftRecipe calls in all, one per click")
		end)
	end)

	Test("Craft all: every refresh that a pending craft needs is scheduled, so a silent craft is re-read after the grace", function()
		WithEnv(function(env)
			SetTree(env, 9381, { { itemID = 93811, qty = 1 } })
			env.bags[93811] = 2
			local q = StoreQueue({ { recipeID = 9381, count = 2 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			AssertEq(#env.timers, 1, "one refresh is scheduled for the batch")
			AssertTrue(env.timers[1].delay > 2, "the refresh comes after the 2 s grace")
			env.clock.now = 3
			env.timers[1].fn()
			local reasons = {}
			for i = 1, #env.changes do
				reasons[#reasons + 1] = env.changes[i].reason
			end
			AssertTrue(table.concat(reasons, ","):find("busy_check", 1, true) ~= nil,
				"the refresh only re-reads the state and changes no queue entry")
			AssertEq(q[1].count, 2, "the timer never sends a craft or takes one off")
			AssertEq(#env.calls, 1, "still one CraftRecipe call")
		end)
	end)

	Test("Craft all: while a batch is pending Craft all and Craft Next both refuse as busy, and both are free once it ends", function()
		WithEnv(function(env)
			SetTree(env, 9391, { { itemID = 93911, qty = 1 } })
			SetTree(env, 9392, { { itemID = 93921, qty = 1 } })
			env.bags[93911], env.bags[93921] = 3, 3
			local q = StoreQueue({ { recipeID = 9391, count = 3 }, { recipeID = 9392, count = 1 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent")
			local ok, reason = CQ.CraftAll(q)
			AssertEq(ok, false, "a second Craft all is refused while the batch is pending")
			AssertEq(reason, "busy", "the reason is busy")
			ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "Craft Next is refused while the batch is pending")
			AssertEq(reason, "busy", "the reason is busy")
			AssertEq(#env.calls, 1, "the refused clicks sent nothing")
			Confirm(3)
			AssertEq(#q, 1, "the first recipe left the queue")
			ok = CQ.CraftNext(q)
			AssertEq(ok, true, "Craft Next works again after the batch ends")
			AssertEq(#env.calls, 2, "its own craft call")
		end)
	end)

	Test("Craft all: while the player casts something else, Craft all is busy and sends nothing", function()
		WithEnv(function(env)
			SetTree(env, 9401, { { itemID = 94011, qty = 1 } })
			env.bags[94011] = 3
			local q = StoreQueue({ { recipeID = 9401, count = 3 } })
			env.clock.casting = "another spell"
			local ok, reason = CQ.CraftAll(q)
			AssertEq(ok, false, "refused while casting")
			AssertEq(reason, "busy", "the reason is busy")
			AssertEq(CQ.IsCraftAllBusy(), true, "the button reads busy")
			AssertEq(#env.calls, 0, "nothing sent")
			env.clock.casting = nil
			AssertEq(CQ.CraftAll(q), true, "sent once the cast is over")
		end)
	end)

	Test("Craft all: when the queue entry is lowered during the series, a confirmation never goes negative and raises no error", function()
		WithEnv(function(env)
			SetTree(env, 9411, { { itemID = 94111, qty = 1 } })
			env.bags[94111] = 5
			local q = StoreQueue({ { recipeID = 9411, count = 2 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent for two")
			AssertEq(CQ.Remove(9411, 2), true, "the player takes the recipe off the queue meanwhile")
			AssertEq(#q, 0, "the queue is empty")
			AssertEq(CQ.ConfirmCraft(), false, "the first result finds no entry: nothing is taken, no error")
			AssertEq(CQ.GetPendingCountForTests(), 1, "one result is still expected")
			AssertEq(CQ.ConfirmCraft(), false, "the second result finds no entry either")
			AssertEq(CQ.GetPendingCountForTests(), 0, "the batch is over")
			AssertEq(#q, 0, "nothing went negative and nothing came back")
		end)

		WithEnv(function(env)
			SetTree(env, 9412, { { itemID = 94121, qty = 1 } })
			env.bags[94121] = 5
			local q = StoreQueue({ { recipeID = 9412, count = 2 } })
			AssertEq(CQ.CraftAll(q), true, "the batch is sent for two")
			AssertEq(CQ.SetCount(9412, 1), true, "the player lowers the entry to one")
			AssertEq(CQ.ConfirmCraft(), true, "the first result takes the last one off")
			AssertEq(#q, 0, "the entry leaves at zero")
			AssertEq(CQ.ConfirmCraft(), false, "the second result finds nothing to take")
			AssertEq(CQ.GetPendingCountForTests(), 0, "the batch is over")
		end)
	end)

	Test("Craft all: a refused client call sends nothing pending and reports send_failed", function()
		WithEnv(function(env)
			SetTree(env, 9421, { { itemID = 94211, qty = 1 } })
			env.bags[94211] = 4
			local q = StoreQueue({ { recipeID = 9421, count = 4 } })
			env.refuse = true
			local ok, reason = CQ.CraftAll(q)
			AssertEq(ok, false, "the batch is not sent")
			AssertEq(reason, "send_failed", "the reason is send_failed")
			AssertEq(CQ.GetPendingCountForTests(), 0, "nothing is pending")
			AssertEq(q[1].count, 4, "the queue is untouched")
			env.refuse = false
			AssertEq(CQ.CraftAll(q), true, "the next click sends")
		end)
	end)

	Test("Craft all: empty, no materials and no character are refused with their reasons, and nothing is sent", function()
		WithEnv(function(env)
			SetTree(env, 9431, { { itemID = 94311, qty = 1 } })
			local ok, reason = CQ.CraftAll({})
			AssertEq(reason, "empty", "an empty queue is empty")
			AssertEq(ok, false, "refused")
			local q = StoreQueue({ { recipeID = 9431, count = 2 } })
			ok, reason = CQ.CraftAll(q)
			AssertEq(reason, "no_materials", "no material in the bags is no_materials")
			AssertEq(ok, false, "refused")
			Agio.Characters.GetCurrentKey = function() return nil end
			env.bags[94311] = 2
			ok, reason = CQ.CraftAll(q)
			AssertEq(reason, "no_character", "without a character nothing is sent")
			AssertEq(ok, false, "refused")
			AssertEq(#env.calls, 0, "no CraftRecipe call in any refusal")
		end)
	end)

	Test("Craft all: a batch sent with an unmet requirement is sent but shows no toast", function()
		WithEnv(function(env)
			SetTree(env, 9441, { { itemID = 94411, qty = 1 } })
			env.bags[94411] = 2
			env.reqs = { { name = "Anvil", type = "tool", met = false } }
			local q = StoreQueue({ { recipeID = 9441, count = 2 } })
			AssertEq(CQ.CraftAll(q), true, "the craft is sent although a requirement is not met")
			AssertEq(#env.calls, 1, "the client is asked")
			AssertEq(#env.toasts, 0, "no toast promises a craft the client may refuse")
		end)
	end)

	-- The queue aside with its real Craft all button, on stand-in widgets (the same stand-in as the queue column tests).
	local function MakeWidget(widgetType, name, parent)
		local w = {
			_type = widgetType,
			_name = name,
			_parent = parent,
			_children = {},
			_regions = {},
			_points = {},
			_scripts = {},
			_w = 0,
			_h = 0,
			_text = "",
			_shown = true,
			_alpha = 1,
			_justifyH = "LEFT",
			_wordWrap = false,
			_maxLines = 0,
		}
		if parent and parent._children and widgetType ~= "Texture" and widgetType ~= "FontString" then
			parent._children[#parent._children + 1] = w
		end
		function w:GetObjectType() return self._type end
		function w:SetSize(width, height) self._w = width or 0; self._h = height or 0 end
		function w:GetSize() return self._w, self._h end
		function w:SetWidth(width) self._w = width or 0 end
		function w:GetWidth() return self._w end
		function w:SetHeight(height) self._h = height or 0 end
		function w:GetHeight() return self._h end
		function w:ClearAllPoints() self._points = {} end
		function w:SetPoint(point, rel, relPoint, x, y)
			if type(rel) == "number" then
				x, y, rel, relPoint = rel, relPoint, self._parent, point
			elseif rel == nil then
				rel = self._parent
				relPoint = relPoint or point
			end
			self._points[#self._points + 1] = { point = point, rel = rel, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		end
		function w:Show() self._shown = true end
		function w:Hide() self._shown = false end
		function w:IsShown() return self._shown end
		function w:SetAlpha(a) self._alpha = a end
		function w:GetAlpha() return self._alpha end
		function w:SetText(text) self._text = tostring(text or "") end
		function w:GetText() return self._text end
		function w:SetJustifyH(j) self._justifyH = j end
		function w:SetJustifyV() end
		function w:SetWordWrap(v) self._wordWrap = v and true or false end
		function w:SetMaxLines(n) self._maxLines = n or 0 end
		function w:SetTextColor() end
		function w:SetFont() end
		function w:SetFontObject() end
		function w:SetTexture() end
		function w:SetTexCoord() end
		function w:SetFrameLevel() end
		function w:GetFrameLevel() return 1 end
		function w:RegisterForClicks() end
		function w:EnableMouse() end
		function w:SetScript(ev, fn) self._scripts[ev] = fn end
		function w:HookScript(ev, fn)
			local prev = self._scripts[ev]
			self._scripts[ev] = function(...)
				if prev then prev(...) end
				fn(...)
			end
		end
		function w:CreateTexture()
			local tex = MakeWidget("Texture", nil, self)
			self._regions[#self._regions + 1] = tex
			return tex
		end
		function w:CreateFontString()
			local fs = MakeWidget("FontString", nil, self)
			self._regions[#self._regions + 1] = fs
			return fs
		end
		function w:GetStringWidth() return #self._text * 6 end
		function w:GetStringHeight() return self._text == "" and 0 or 13 end
		return w
	end

	--- Builds the queue aside on stand-in widgets and runs fn with it. Its Button.Create keeps each button's opts and click.
	---@param fn fun(aside: table, buttons: table<string, table>)
	local function WithAside(fn)
		local savedCreateFrame = _G.CreateFrame
		local savedButton = Agio.Theme.Button.Create
		local savedText = Agio.Theme.CreateText
		local savedPaint = Agio.Theme.Paint
		local savedMeasure = Agio.Theme.MeasureText
		local savedComposed = Agio.Theme.Text.SetComposed
		local savedNote = Agio.Theme.Text.SetNoteLines
		local savedColor = Agio.Theme.Color
		local savedIcon = Agio.Theme.PaintItemIcon
		local savedIgnore = Agio.Kit.CreateIgnoreButton
		_G.CreateFrame = function(t, n, p) return MakeWidget(t, n, p) end
		Agio.Theme.Button.Create = function(parent, opts)
			local b = MakeWidget("Button", nil, parent)
			b:SetSize(opts.width or 120, opts.height or 28)
			b:SetText(opts.text or "")
			b._variant = opts.variant
			b._onClick = opts.onClick
			return b
		end
		Agio.Theme.CreateText = function(parent) return parent:CreateFontString() end
		Agio.Theme.Paint = function() end
		Agio.Theme.MeasureText = function(fs, fallback) return fs and fs.GetStringWidth and fs:GetStringWidth() or fallback end
		Agio.Theme.Text.SetComposed = function(fs, builder) fs:SetText(builder()) end
		Agio.Theme.Text.SetNoteLines = function() end
		Agio.Theme.Color = function() end
		Agio.Theme.PaintItemIcon = function() end
		Agio.Kit.CreateIgnoreButton = function(parent, size)
			local b = MakeWidget("Button", nil, parent)
			b:SetSize(size or 18, size or 18)
			return b
		end
		local host = MakeWidget("Frame", "TestCraftAllAsideHost", nil)
		host:SetSize(248, 500)
		local ok, err = pcall(function()
			local aside = QA.Create(host, { GetRow = function(recipeID)
				return { name = "Recipe " .. tostring(recipeID), cost = 10, profit = 5, complete = true }
			end })
			fn(aside, { craftAll = aside.craftAllBtn, craftNext = aside.craftBtn })
		end)
		_G.CreateFrame = savedCreateFrame
		Agio.Theme.Button.Create = savedButton
		Agio.Theme.CreateText = savedText
		Agio.Theme.Paint = savedPaint
		Agio.Theme.MeasureText = savedMeasure
		Agio.Theme.Text.SetComposed = savedComposed
		Agio.Theme.Text.SetNoteLines = savedNote
		Agio.Theme.Color = savedColor
		Agio.Theme.PaintItemIcon = savedIcon
		Agio.Kit.CreateIgnoreButton = savedIgnore
		if not ok then
			error(err, 0)
		end
	end

	Test("Craft all button: the text, the enabled state and the tooltip follow the queue, the bags and a pending batch", function()
		WithEnv(function(env)
			SetTree(env, 9501, { { itemID = 95011, qty = 1 } })
			env.bags[95011] = 2
			StoreQueue({ { recipeID = 9501, count = 5 } })
			WithAside(function(aside, buttons)
				local btn = buttons.craftAll
				aside.Refresh()
				AssertEq(btn._variant, "primary", "Craft all is the primary button")
				AssertEq(buttons.craftNext._variant, nil, "Craft Next is the secondary (default) button")
				AssertEq(btn:GetText(), Agio.Strings.T("prof", "queue_craft_all", 2), "the text names the most the bags allow")
				AssertEq(btn._disabled, false, "enabled with materials")
				AssertEq(btn:GetAlpha(), 1, "full alpha when enabled")
				AssertEq(btn._tooltip, Agio.Strings.T("prof", "queue_craft_all_tip", 2, "Recipe 9501"), "the tooltip names the craft")
				AssertEq(btn:IsShown(), true, "shown with a queue")

				env.bags[95011] = 0
				aside.Refresh()
				AssertEq(btn:GetText(), Agio.Strings.T("prof", "queue_craft_all_none"), "no materials: the label has no count")
				AssertEq(btn._disabled, true, "disabled with no materials")
				AssertEq(btn:GetAlpha(), 0.45, "0.45 alpha when disabled")
				AssertEq(btn._tooltip, Agio.Strings.T("prof", "queue_craft_all_none_tip"), "the tooltip says there are no materials")

				env.bags[95011] = 2
				aside.Refresh()
				AssertEq(btn._disabled, false, "enabled again when the bags have materials")
				CQ.CraftAll(CQ.GetQueue())
				aside.Refresh()
				AssertEq(btn._disabled, true, "disabled while the batch is pending")
				AssertEq(btn._tooltip, Agio.Strings.T("prof", "queue_craft_busy"), "the tooltip says a craft is in progress")
				AssertEq(#env.calls, 1, "one CraftRecipe call from the click")
				btn._onClick()
				AssertEq(#env.calls, 1, "a disabled button sends nothing")

				CQ.ResetPendingForTests()
				aside.Refresh()
				AssertEq(btn._disabled, false, "enabled once the batch is gone")
				btn._onClick()
				AssertEq(#env.calls, 2, "an enabled click sends one more batch")
				AssertEq(env.calls[2].n, 2, "its count is the most the bags allow")
			end)
		end)
	end)

	Test("Craft all button: a stale refused batch does not keep the button disabled, and the Craft Next click shows the busy refusal", function()
		WithEnv(function(env)
			SetTree(env, 9511, { { itemID = 95111, qty = 1 } })
			env.bags[95111] = 4
			StoreQueue({ { recipeID = 9511, count = 4 } })
			WithAside(function(aside, buttons)
				aside.Refresh()
				buttons.craftAll._onClick()
				AssertEq(buttons.craftAll._disabled, true, "disabled after the click")
				env.clock.now = 3
				aside.Refresh()
				AssertEq(buttons.craftAll._disabled, false, "the refused batch expired: enabled on the next refresh")
				AssertEq(buttons.craftAll:GetText(), Agio.Strings.T("prof", "queue_craft_all", 4), "the text is back to the count")
			end)
		end)

		WithEnv(function(env)
			SetTree(env, 9512, { { itemID = 95121, qty = 1 } })
			env.bags[95121] = 4
			StoreQueue({ { recipeID = 9512, count = 4 } })
			WithAside(function(aside, buttons)
				aside.Refresh()
				buttons.craftAll._onClick()
				buttons.craftNext._onClick()
				AssertEq(env.toasts[#env.toasts].text, Agio.Strings.T("prof", "queue_craft_busy"), "Craft Next says a craft is in progress")
				AssertEq(#env.calls, 1, "Craft Next sent nothing")
			end)
		end)
	end)

	Test("Craft all button: an empty queue hides it, and so does an enchant at the top of the queue", function()
		WithEnv(function(env)
			SetTree(env, 9521, { { itemID = 95211, qty = 1 } })
			SetTree(env, 9522, { { itemID = 95221, qty = 1 } })
			env.bags[95211], env.bags[95221] = 9, 3
			env.enchants[9521] = true
			StoreQueue({ { recipeID = 9521, count = 5 }, { recipeID = 9522, count = 4 } })
			WithAside(function(aside, buttons)
				aside.Refresh()
				AssertEq(buttons.craftAll:IsShown(), false, "the next recipe is an enchant: Craft all is not offered")
				AssertEq(buttons.craftNext:IsShown(), true, "Craft Next stays")
				CQ.SetCount(9521, 0)
				aside.Refresh()
				AssertEq(buttons.craftAll:IsShown(), true, "the enchant left the queue: Craft all is back")
				AssertEq(buttons.craftAll:GetText(), Agio.Strings.T("prof", "queue_craft_all", 3), "for the recipe that is next, 3 of 4")
				CQ.SetCount(9522, 0)
				aside.Refresh()
				AssertEq(buttons.craftAll:IsShown(), false, "an empty queue hides Craft all")
				AssertEq(buttons.craftNext:IsShown(), false, "and Craft Next too")
			end)
		end)
	end)

	Test("Craft all aside: a plain craft hides the note, names the next recipe in the Craft Next tooltip and ends no lower than HEAD", function()
		WithEnv(function(env)
			SetTree(env, 9531, { { itemID = 95311, qty = 1 } })
			SetTree(env, 9532, { { itemID = 95321, qty = 1 } })
			env.bags[95311] = 3
			StoreQueue({ { recipeID = 9531, count = 3 }, { recipeID = 9532, count = 2 } })
			WithAside(function(aside, buttons)
				aside.Refresh()
				AssertEq(aside.nextNote:IsShown(), false, "the note is hidden for a plain craft")
				AssertEq(buttons.craftNext._tooltip, Agio.Strings.T("prof", "queue_next_note", "Recipe 9531"), "the Craft Next tooltip names the next recipe")
				local craftAllY = -buttons.craftAll._points[1].y
				local craftNextY = -buttons.craftNext._points[1].y
				local matsY = -aside.matsBtn._points[1].y
				AssertEq(craftNextY, craftAllY + 36, "Craft Next sits one 36 px step below Craft all")
				-- HEAD had Craft Next where Craft all is now, then the note block (at least 36 px; one 13 px line here) before the buttons.
				local headMatsY = craftAllY + 38 + math.max(36, 13 + 12)
				AssertTrue(matsY <= headMatsY, "the buttons end no lower than HEAD: " .. matsY .. " <= " .. headMatsY)
			end)
		end)
	end)

	Test("Craft all aside: the note stays for an enchant target mismatch and for a replaced enchant", function()
		WithEnv(function(env)
			SetTree(env, 9541, { { itemID = 95411, qty = 1 } })
			env.bags[95411] = 2
			env.enchants[9541] = true
			env.target = { itemID = 95412, name = "Target", icon = 1, quality = 1, hasEnchant = true, currentEnchant = "Old" }
			env.targetValid = false
			StoreQueue({ { recipeID = 9541, count = 2 } })
			WithAside(function(aside, buttons)
				aside.Refresh()
				AssertEq(aside.nextNote:IsShown(), true, "a mismatch shows the note")
				AssertEq(aside.nextNote:GetText(), Agio.Strings.T("prof", "queue_enchant_target_mismatch"), "the note is the mismatch text")
				AssertEq(buttons.craftNext._tooltip, Agio.Strings.T("prof", "queue_enchant_target_mismatch"), "the tooltip stays the mismatch text")
				AssertEq(buttons.craftNext._disabled, true, "Craft Next is disabled on a mismatch")

				env.targetValid = true
				aside.Refresh()
				AssertEq(aside.nextNote:IsShown(), true, "a replaced enchant shows the note")
				AssertEq(aside.nextNote:GetText(), Agio.Strings.T("prof", "queue_enchant_will_replace", "Old"), "the note names the enchant it replaces")
				AssertEq(buttons.craftNext._tooltip, Agio.Strings.T("prof", "queue_next_note", "Recipe 9541"), "the tooltip names the next recipe")
				AssertEq(buttons.craftNext._disabled, false, "a replacement is not disabled")

				env.target.currentEnchant = nil
				aside.Refresh()
				AssertEq(aside.nextNote:GetText(), Agio.Strings.T("prof", "queue_enchant_will_replace_unknown"), "an unknown enchant gets the unknown text")
			end)
		end)
	end)
end
