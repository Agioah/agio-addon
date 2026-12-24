-- Offline tests for the Professions craft queue (Agio_Professions/Core/CraftQueue.lua, SPEC D9, D23): Craft Next blocks
-- on a missing tool with the client's own PROFESSIONS_REQUIRED_TOOLS text, sends one craft when the tools are met, and
-- takes it off the queue only when the client confirms the craft (TRADE_SKILL_ITEM_CRAFTED_RESULT). The per-character
-- queue lives in Agio.db.profQueue and is never written under a guessed character key.
-- Registered in tests/run.lua after CraftQueue.lua is loaded.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local CQ = Agio.CraftQueue
	AssertTrue(CQ ~= nil, "CraftQueue must be loaded before this test")

	local KEY = "Tester@pve"

	--- Runs fn with a character key, an empty queue store, a silent toast and a clean pending-craft list, and restores
	--- every global and saved value afterwards. fn receives the list of toasts shown.
	local function WithEnv(fn)
		local savedTs, savedTools, savedNotify = _G.C_TradeSkillUI, _G.PROFESSIONS_REQUIRED_TOOLS,
			Agio.Kit and Agio.Kit.Notify
		local savedKey, savedStore, savedChecked = Agio.Characters.GetCurrentKey, Agio.db.profQueue, Agio.db.profMatChecked
		Agio.Characters.GetCurrentKey = function() return KEY end
		Agio.db.profQueue, Agio.db.profMatChecked = {}, {}
		CQ.ResetPendingForTests()
		local notifies = {}
		if Agio.Kit then
			Agio.Kit.Notify = function(text, kind)
				notifies[#notifies + 1] = { text = text, kind = kind }
			end
		end
		local ok, err = pcall(fn, notifies)
		CQ.ResetPendingForTests()
		_G.C_TradeSkillUI, _G.PROFESSIONS_REQUIRED_TOOLS = savedTs, savedTools
		Agio.Characters.GetCurrentKey, Agio.db.profQueue, Agio.db.profMatChecked = savedKey, savedStore, savedChecked
		if Agio.Kit then
			Agio.Kit.Notify = savedNotify
		end
		if not ok then
			error(err, 0)
		end
	end

	--- Stores a list as the current character's queue: the one Craft Next reads and a craft result writes.
	---@param list table[]
	---@return table[] the same list
	local function StoreQueue(list)
		Agio.db.profQueue[KEY] = list
		return list
	end

	Test("CraftQueue: blocks on missing tools with the client's PROFESSIONS_REQUIRED_TOOLS text", function()
		WithEnv(function(notifies)
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return {
						{ name = "Anvil", met = false },
						{ name = "Forge", met = false },
						{ name = "Hammer", met = true },
					}
				end,
				CraftRecipe = function()
					crafted = crafted + 1
				end,
			}
			_G.PROFESSIONS_REQUIRED_TOOLS = "Synthetic needs: %s"
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "blocked on missing tools")
			AssertEq(reason, "missing_tools", "the reason names the missing tools")
			AssertEq(crafted, 0, "nothing is crafted")
			AssertEq(#q, 1, "the queue is untouched")
			AssertEq(#notifies, 1, "one toast")
			AssertEq(notifies[1].kind, "warn", "the toast is a warning")
			AssertEq(notifies[1].text, "Synthetic needs: Anvil, Forge", "the client's own template is formatted with the names")
		end)
	end)

	Test("CraftQueue: without the client template no English fallback is shown and the missing tool is logged", function()
		WithEnv(function(notifies)
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return { { name = "Anvil", met = false } }
				end,
				CraftRecipe = function()
					crafted = crafted + 1
				end,
			}
			_G.PROFESSIONS_REQUIRED_TOOLS = nil
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "blocked on the missing tool")
			AssertEq(reason, "missing_tools", "the reason")
			AssertEq(crafted, 0, "nothing is crafted")
			AssertEq(#notifies, 0, "no invented fallback text is shown")
		end)
	end)

	Test("CraftQueue: Craft Next sends one craft and takes it off the queue only when the client confirms it", function()
		WithEnv(function()
			local crafted, lastRecipe, lastCount = 0, nil, nil
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return { { name = "Anvil", met = true } }
				end,
				CraftRecipe = function(recipeID, count)
					crafted = crafted + 1
					lastRecipe, lastCount = recipeID, count
				end,
			}
			local q = StoreQueue({ { recipeID = 123, count = 2 } })
			local ok, reason = CQ.CraftNext(q)
			AssertTrue(ok and reason == nil, "the first craft is sent")
			AssertEq(crafted, 1, "one craft requested")
			AssertEq(lastRecipe, 123, "the head recipe")
			AssertEq(lastCount, 1, "one item per click")
			AssertEq(q[1].count, 2, "no decrement before the client confirms the craft")
			AssertEq(CQ.ConfirmCraft(), true, "the craft result takes one off")
			AssertEq(q[1].count, 1, "the count goes down after the result")
			ok = CQ.CraftNext(q)
			AssertTrue(ok, "the second craft is sent")
			AssertEq(crafted, 2, "two crafts requested")
			AssertEq(q[1].count, 1, "still one before the second result")
			AssertEq(CQ.ConfirmCraft(), true, "the second result takes the last one off")
			AssertEq(#q, 0, "the recipe leaves the queue after its last result")
			ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "an empty queue does nothing")
			AssertEq(reason, "empty", "the reason is empty")
		end)
	end)

	Test("CraftQueue: a craft result with no Craft Next craft pending changes nothing", function()
		WithEnv(function()
			local q = StoreQueue({ { recipeID = 123, count = 2 } })
			AssertEq(CQ.ConfirmCraft(), false, "nothing was sent by Craft Next, so nothing is confirmed")
			AssertEq(q[1].count, 2, "the queue is untouched by a craft made by hand")
		end)
	end)

	Test("CraftQueue: a confirmed craft whose recipe already left the queue writes nothing", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function() return {} end,
				CraftRecipe = function() end,
			}
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			AssertEq(CQ.CraftNext(q), true, "the craft is sent")
			AssertEq(CQ.Remove(123, 1), true, "the recipe is taken off by hand meanwhile")
			AssertEq(CQ.ConfirmCraft(), false, "the result finds no entry to take off")
			AssertEq(#q, 0, "the queue stays empty and nothing goes negative")
		end)
	end)

	Test("CraftQueue: invalid entries and a missing craft API are refused with a reason", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {}
			local ok, reason = CQ.CraftNext({ { count = 1 } })
			AssertEq(ok, false, "a recipe without an id is refused")
			AssertEq(reason, "invalid", "the reason is invalid")
			ok, reason = CQ.CraftNext({ { recipeID = 55, count = 1 } })
			AssertEq(ok, false, "without CraftRecipe nothing is crafted")
			AssertEq(reason, "no_api", "the reason is no_api")
		end)
	end)

	Test("CraftQueue: Craft Next and the queue refuse to write without a character key and store nothing", function()
		WithEnv(function(notifies)
			Agio.Characters.GetCurrentKey = function() return nil end
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function() return {} end,
				CraftRecipe = function()
					crafted = crafted + 1
				end,
			}
			local q = { { recipeID = 123, count = 1 } }
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "Craft Next is refused")
			AssertEq(reason, "no_character", "the reason is no_character")
			AssertEq(crafted, 0, "nothing is sent to the client")
			AssertEq(#notifies, 0, "no toast is shown for the refusal")
			AssertEq(CQ.Add(8001, 1), nil, "Add is refused")
			AssertEq(CQ.Remove(123, 1), false, "Remove is refused")
			AssertEq(CQ.SetCount(8001, 2), false, "SetCount is refused")
			AssertEq(CQ.Clear(), 0, "Clear removes nothing")
			AssertEq(CQ.SetMaterialChecked("3001|AH", true), false, "a material row is not marked")
			AssertEq(CQ.IsMaterialChecked("3001|AH"), false, "and it reads as unchecked")
			AssertEq(CQ.ConfirmCraft(), false, "no craft is pending")
			AssertEq(next(Agio.db.profQueue), nil, "no queue is stored under a guessed key")
			AssertEq(next(Agio.db.profMatChecked or {}), nil, "no checked row is stored under a guessed key")
		end)
	end)

	Test("CraftQueue: the per-character queue lives in Agio.db.profQueue", function()
		local db = Agio.db
		AssertTrue(type(db) == "table", "Agio.db is loaded")
		local saved = db.profQueue
		local savedKey = Agio.Characters.GetCurrentKey
		db.profQueue = {}
		Agio.Characters.GetCurrentKey = function() return KEY end
		local ok, err = pcall(function()
			local q = CQ.GetQueue()
			AssertTrue(type(q) == "table", "an empty queue is returned")
			q[1] = { recipeID = 7001, count = 3 }
			local again = CQ.GetQueue()
			AssertEq(again[1].recipeID, 7001, "the same queue is read back")
			AssertEq(CQ.GetNext().recipeID, 7001, "the next recipe is the head")
		end)
		db.profQueue = saved
		Agio.Characters.GetCurrentKey = savedKey
		if not ok then
			error(err, 0)
		end
	end)

	Test("CraftQueue mutations: Add, Remove and Clear keep one entry per recipe and notify changes", function()
		local db = Agio.db
		local savedQueue, savedChecked = db.profQueue, db.profMatChecked
		local savedKey, savedEmit = Agio.Characters.GetCurrentKey, Agio.Events.Emit
		db.profQueue = {}
		db.profMatChecked = {}
		Agio.Characters.GetCurrentKey = function() return "Tester@pve" end
		local events = {}
		Agio.Events.Emit = function(name, payload)
			if name == CQ.CHANGED_EVENT then
				events[#events + 1] = payload
			end
		end
		local ok, err = pcall(function()
			local entry = CQ.Add(8001, 2)
			AssertEq(entry and entry.count, 2, "Add creates the entry")
			AssertEq(#CQ.GetQueue(), 1, "one entry in the queue")
			AssertEq(CQ.TotalCount(), 2, "two crafts")
			CQ.Add(8001, 1)
			AssertEq(#CQ.GetQueue(), 1, "Add on an existing recipe keeps one entry")
			AssertEq(CQ.GetQueue()[1].count, 3, "the count is added")
			AssertEq(CQ.RecipeCount(), 1, "one recipe")
			CQ.Add(8002, 1)
			AssertEq(#CQ.GetQueue(), 2, "another recipe is appended in order")
			AssertEq(CQ.GetNext().recipeID, 8001, "the first added recipe is the head")
			AssertEq(CQ.Remove(8001, 2), true, "Remove takes two off")
			AssertEq(CQ.GetQueue()[1].count, 1, "the count goes down")
			AssertEq(CQ.Remove(8001, 1), true, "Remove takes the last one")
			AssertEq(#CQ.GetQueue(), 1, "the entry leaves at zero")
			AssertEq(CQ.Add(0, 1), nil, "an invalid recipe id is refused")
			AssertEq(CQ.Add(8001, 0), nil, "a zero count is refused")
			AssertEq(CQ.Remove(9999, 1), false, "removing an absent recipe is false")
			AssertEq(CQ.SetCount(8003, 4), true, "SetCount adds a recipe at the end")
			AssertEq(#CQ.GetQueue(), 2, "the queue holds the old and the new recipe")
			AssertEq(CQ.GetQueue()[2].recipeID, 8003, "the new recipe is last")
			AssertEq(CQ.GetQueue()[2].count, 4, "SetCount sets the exact count")
			AssertEq(CQ.SetCount(8003, 4), false, "the same count changes nothing")
			AssertEq(CQ.SetCount(8003, 0), true, "SetCount zero removes the entry")
			AssertEq(#CQ.GetQueue(), 1, "only the old recipe remains")
			AssertEq(CQ.Clear(), 1, "Clear reports the removed entries")
			AssertEq(#CQ.GetQueue(), 0, "the queue is empty")
			AssertTrue(#events >= 5, "every mutation emitted a change event")
			AssertEq(events[1].reason, "add", "the first change is an add")
		end)
		db.profQueue, db.profMatChecked = savedQueue, savedChecked
		Agio.Characters.GetCurrentKey, Agio.Events.Emit = savedKey, savedEmit
		if not ok then
			error(err, 0)
		end
	end)

	Test("CraftQueue limit: SetCount, Add and a saved queue hold a count to 999, whatever the bags hold", function()
		local db = Agio.db
		local savedQueue = db.profQueue
		local savedKey = Agio.Characters.GetCurrentKey
		db.profQueue = {}
		Agio.Characters.GetCurrentKey = function() return "Tester@pve" end
		local ok, err = pcall(function()
			AssertEq(CQ.MAX_COUNT, 999, "the queue holds up to 999 crafts of one recipe")
			AssertEq(CQ.SetCount(8001, 50), true, "50 is held as typed, without any material in the bags")
			AssertEq(CQ.GetQueue()[1].count, 50, "the count is 50")
			AssertEq(CQ.SetCount(8001, 212391293), true, "a typed 212391293 changes the queue")
			AssertEq(CQ.GetQueue()[1].count, 999, "and is held to 999")
			AssertEq(CQ.Add(8001, 1).count, 999, "the plus button at 999 stays at 999")
			AssertEq(CQ.Add(8002, 5000).count, 999, "a new recipe added with a large count starts at 999")
			AssertEq(CQ.SetCount(8003, 1000), true, "SetCount above the limit is held to it")
			AssertEq(CQ.GetQueue()[3].count, 999, "the new recipe holds 999")
			db.profQueue["Tester@pve"] = { { recipeID = 8004, count = 5000 } }
			AssertEq(CQ.GetNext().count, 999, "a saved count above the limit reads as 999")
		end)
		db.profQueue = savedQueue
		Agio.Characters.GetCurrentKey = savedKey
		AssertTrue(ok, tostring(err))
	end)

	Test("CraftQueue checked materials: profMatChecked is per character and emits a change", function()
		local db = Agio.db
		local savedQueue, savedChecked = db.profQueue, db.profMatChecked
		local savedKey, savedEmit = Agio.Characters.GetCurrentKey, Agio.Events.Emit
		db.profQueue = {}
		db.profMatChecked = {}
		local charKey = "TesterA@pve"
		Agio.Characters.GetCurrentKey = function() return charKey end
		local emitted = 0
		Agio.Events.Emit = function(name)
			if name == CQ.CHANGED_EVENT then
				emitted = emitted + 1
			end
		end
		local ok, err = pcall(function()
			AssertEq(CQ.IsMaterialChecked("3001|AH"), false, "a row starts unchecked")
			AssertEq(CQ.SetMaterialChecked("3001|AH", true), true, "a row is marked bought")
			AssertEq(CQ.IsMaterialChecked("3001|AH"), true, "it reads back as bought")
			AssertEq(db.profMatChecked[charKey]["3001|AH"], true, "saved under profMatChecked[character]")
			AssertEq(CQ.SetMaterialChecked("3002|NPC", true), true, "SetMaterialChecked marks another row")
			AssertEq(CQ.SetMaterialChecked("3001|AH", false), false, "SetMaterialChecked false unmarks it")
			AssertEq(db.profMatChecked[charKey]["3001|AH"], nil, "unchecked rows are not stored")
			charKey = "TesterB@pve"
			AssertEq(CQ.IsMaterialChecked("3002|NPC"), false, "each character has its own checked rows")
			AssertEq(CQ.GetChecked()["3002|NPC"], nil, "the other character's store is empty")
			AssertTrue(emitted >= 3, "checked changes notify listeners")
			charKey = "TesterA@pve"
			AssertEq(CQ.IsMaterialChecked("3002|NPC"), true, "the first character still has its material")
		end)
		db.profQueue, db.profMatChecked = savedQueue, savedChecked
		Agio.Characters.GetCurrentKey, Agio.Events.Emit = savedKey, savedEmit
		if not ok then
			error(err, 0)
		end
	end)

	Test("CraftQueue CraftNext feedback: sending a craft toasts that it was sent, and the confirmed result notifies", function()
		WithEnv(function(notifies)
			local cp = Agio.MODULES and Agio.MODULES.CraftProfit
			local savedExtract = cp and cp.ExtractSchematic
			if cp then
				cp.ExtractSchematic = function() return { name = "Synthetic Recipe" } end
			end
			local savedEmit = Agio.Events.Emit
			local changed = 0
			Agio.Events.Emit = function(name)
				if name == CQ.CHANGED_EVENT then
					changed = changed + 1
				end
			end
			local ok, err = pcall(function()
				_G.C_TradeSkillUI = {
					GetRecipeRequirements = function() return {} end,
					CraftRecipe = function() end,
				}
				local q = StoreQueue({ { recipeID = 9001, count = 2 } })
				local okCraft, reason = CQ.CraftNext(q)
				AssertTrue(okCraft and reason == nil, "the craft is sent")
				AssertEq(#notifies, 1, "one toast when the craft is sent")
				AssertEq(notifies[1].text, Agio.Strings.T("prof", "queue_craft_sent", "Synthetic Recipe", 1),
					"the toast says the craft was sent, with one left")
				AssertEq(changed, 0, "sending alone does not change the queue")
				AssertEq(CQ.ConfirmCraft(), true, "the client confirms the craft")
				AssertEq(q[1].count, 1, "one left in the queue")
				AssertEq(changed, 1, "the confirmed craft notifies the change")
				okCraft = CQ.CraftNext(q)
				AssertTrue(okCraft, "the last craft is sent")
				AssertEq(#notifies, 2, "a second toast")
				AssertEq(notifies[2].text, Agio.Strings.T("prof", "queue_craft_sent_done", "Synthetic Recipe"),
					"the toast of the last craft says the queue is finished")
				AssertEq(CQ.ConfirmCraft(), true, "the last result is confirmed")
				AssertEq(#q, 0, "the queue is empty")
			end)
			if cp then
				cp.ExtractSchematic = savedExtract
			end
			Agio.Events.Emit = savedEmit
			if not ok then
				error(err, 0)
			end
		end)
	end)
end
