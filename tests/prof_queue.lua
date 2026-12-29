-- Offline tests for the Professions craft queue (Agio_Professions/Core/CraftQueue.lua, SPEC D9, D23): Craft Next never blocks
-- on a requirement the client reports as not met (it logs each one), sends one craft per click, and
-- takes it off the queue only when the client confirms the craft (UNIT_SPELLCAST_SUCCEEDED of the recipe). The per-character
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

	--- Runs fn while Agio.Log keeps the entries of one event, and returns them (the log itself is restored afterwards).
	---@param evt string
	---@param fn fun()
	---@return table[] the data of each entry
	local function CaptureEvent(evt, fn)
		local entries = {}
		local savedLog = Agio.Log
		Agio.Log = function(level, mod, e, msg, data)
			if e == evt then
				entries[#entries + 1] = data
			end
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then
			error(err, 0)
		end
		return entries
	end

	Test("CraftQueue: an unmet station does not block the craft, no toast names it, and each requirement is logged", function()
		WithEnv(function(notifies)
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return {
						{ name = "Black Forge", type = "station", met = false },
						{ name = "Forge", type = "station", met = true },
					}
				end,
				CraftRecipe = function()
					crafted = crafted + 1
				end,
			}
			_G.PROFESSIONS_REQUIRED_TOOLS = "Synthetic needs: %s"
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			local entries = CaptureEvent("requirement", function()
				local ok, reason = CQ.CraftNext(q)
				AssertEq(ok, true, "the craft is sent although a requirement is not met")
				AssertEq(reason, nil, "no refusal reason")
			end)
			AssertEq(crafted, 1, "the craft is requested from the client")
			AssertEq(#entries, 2, "each requirement is logged")
			AssertEq(entries[1].requirement, "Black Forge", "the first requirement's name")
			AssertEq(entries[1].type, "station", "the first requirement's type")
			AssertEq(entries[1].met, "false", "the first requirement is not met")
			AssertEq(entries[2].requirement, "Forge", "the second requirement's name")
			AssertEq(entries[2].met, "true", "the second requirement is met")
			AssertEq(entries[2].recipeID, 123, "the recipe id is logged with each requirement")
			AssertEq(#notifies, 0, "no notice at all: a sent notice would promise a craft the client may refuse")
		end)
	end)

	Test("CraftQueue: with no client template a craft with an unmet requirement is still sent, and no notice promises it", function()
		WithEnv(function(notifies)
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return { { name = "Anvil", type = "tool", met = false } }
				end,
				CraftRecipe = function()
					crafted = crafted + 1
				end,
			}
			_G.PROFESSIONS_REQUIRED_TOOLS = nil
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			local ok = CQ.CraftNext(q)
			AssertEq(ok, true, "the craft is sent")
			AssertEq(crafted, 1, "one craft requested")
			AssertEq(#notifies, 0, "no sent notice: it would promise a craft the client may refuse")
		end)
	end)

	Test("CraftQueue: a recipe whose requirements are all met logs no requirement", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeRequirements = function()
					return { { name = "Forge", type = "station", met = true } }
				end,
				CraftRecipe = function() end,
			}
			local q = StoreQueue({ { recipeID = 123, count = 1 } })
			local entries = CaptureEvent("requirement", function()
				AssertEq(CQ.CraftNext(q), true, "the craft is sent")
			end)
			AssertEq(#entries, 0, "nothing is logged when every requirement is met")
		end)
	end)

	--- Runs fn with a clock the test moves (GetTime) and a player cast it sets (UnitCastingInfo), both restored afterwards.
	---@param fn fun(clock: table)
	local function WithClock(fn)
		local savedTime, savedCasting = _G.GetTime, _G.UnitCastingInfo
		local clock = { now = 0, casting = nil }
		_G.GetTime = function() return clock.now end
		_G.UnitCastingInfo = function() return clock.casting end
		local ok, err = pcall(fn, clock)
		_G.GetTime, _G.UnitCastingInfo = savedTime, savedCasting
		if not ok then
			error(err, 0)
		end
	end

	--- The client accepts every requirement: the craft is sent and no cast or result comes unless the test sends one.
	local function MetClient()
		_G.C_TradeSkillUI = {
			GetRecipeRequirements = function()
				return { { name = "Forge", type = "station", met = true } }
			end,
			CraftRecipe = function() end,
		}
	end

	Test("CraftQueue: a refused craft is dropped on the next click, so a later recipe's result takes its own entry", function()
		WithClock(function(clock)
			WithEnv(function()
				MetClient()
				local q = StoreQueue({ { recipeID = 301, count = 1 }, { recipeID = 302, count = 1 } })
				clock.now = 0
				AssertEq(CQ.CraftNext(q), true, "301 is sent")
				-- The client refuses 301: no cast and no result. The player takes it off and crafts 302 later.
				table.remove(q, 1)
				clock.now = 3
				AssertEq(CQ.CraftNext(q), true, "302 is sent")
				AssertEq(CQ.GetPendingCountForTests(), 1, "the refused craft is dropped: only 302 is pending")
				AssertEq(CQ.ConfirmCraft(302), true, "the result is taken for 302")
				AssertEq(#q, 0, "302 leaves the queue, and nothing else is touched")
			end)
		end)
	end)

	Test("CraftQueue: a failed or interrupted normal cast drops its pending craft and leaves the queue as it is", function()
		for _, kind in ipairs({ "failed", "interrupted" }) do
			WithClock(function(clock)
				WithEnv(function()
					MetClient()
					local q = StoreQueue({ { recipeID = 303, count = 2 } })
					clock.now = 0
					AssertEq(CQ.CraftNext(q), true, "303 is sent")
					clock.now = 0.5
					AssertEq(CQ.OnSpellcastStart("player", "G-" .. kind, 303), true, "its cast starts")
					AssertEq(CQ.OnSpellcastStopped(kind, "player", "G-" .. kind, 303), true, kind .. " removes the pending craft")
					AssertEq(CQ.GetPendingCountForTests(), 0, kind .. ": nothing is pending")
					AssertEq(q[1].count, 2, kind .. ": the queue is untouched")
				end)
			end)
		end
	end)

	Test("CraftQueue: a normal craft whose cast has started is never dropped by time, however long it lasts", function()
		WithClock(function(clock)
			WithEnv(function()
				MetClient()
				local q = StoreQueue({ { recipeID = 304, count = 3 } })
				clock.now = 0
				AssertEq(CQ.CraftNext(q), true, "the first craft is sent")
				clock.now = 0.5
				CQ.OnSpellcastStart("player", "LONG-1", 304)
				clock.now = 90
				AssertEq(CQ.CraftNext(q), true, "the next click sends another")
				AssertEq(CQ.GetPendingCountForTests(), 2, "the long cast is kept, the new click adds one")
			end)
		end)
	end)

	Test("CraftQueue: a normal craft with no cast start is kept while the player is casting something", function()
		WithClock(function(clock)
			WithEnv(function()
				MetClient()
				local q = StoreQueue({ { recipeID = 305, count = 3 } })
				clock.now = 0
				AssertEq(CQ.CraftNext(q), true, "the first craft is sent")
				clock.now = 60
				clock.casting = "another cast"
				AssertEq(CQ.CraftNext(q), true, "the second craft is sent while the player casts")
				AssertEq(CQ.GetPendingCountForTests(), 2, "the stale craft is kept while the player casts")
				clock.casting = nil
				clock.now = 61
				AssertEq(CQ.CraftNext(q), true, "the third craft is sent")
				AssertEq(CQ.GetPendingCountForTests(), 2, "the first craft, never started and 61 s old, is dropped; two remain")
			end)
		end)
	end)

	Test("CraftQueue: two quick clicks of one recipe keep their order and each result takes one off", function()
		WithClock(function(clock)
			WithEnv(function()
				MetClient()
				local q = StoreQueue({ { recipeID = 306, count = 2 } })
				clock.now = 0
				AssertEq(CQ.CraftNext(q), true, "the first click sends")
				clock.now = 0.4
				AssertEq(CQ.CraftNext(q), true, "the second click sends")
				AssertEq(CQ.GetPendingCountForTests(), 2, "both crafts are fresh: neither is dropped")
				AssertEq(CQ.ConfirmCraft(306), true, "the first result takes one off")
				AssertEq(q[1].count, 1, "one left after the first result")
				AssertEq(CQ.GetPendingCountForTests(), 1, "one craft still pending")
				AssertEq(CQ.ConfirmCraft(306), true, "the second result takes the last one off")
				AssertEq(#q, 0, "the recipe leaves the queue")
			end)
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
			AssertEq(q[1].count, 2, "the queue is untouched")
		end)
	end)

	Test("CraftQueue: every finished cast of a queued recipe takes one off, sent by Agio or by the game's window, and never twice", function()
		WithEnv(function()
			MetClient()
			local q = StoreQueue({ { recipeID = 401, count = 4 } })
			AssertEq(CQ.CraftNext(q), true, "Craft Next sends one")
			CQ.OnSpellcastStart("player", "Q-1", 401)
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-1", 401), true, "its cast finishes")
			AssertEq(q[1].count, 3, "one less")
			AssertEq(CQ.GetPendingCountForTests(), 0, "nothing is pending")
			CQ.OnCraftResult({})
			AssertEq(q[1].count, 3, "the craft result of the same craft does not count again")
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-1", 401), false, "the same cast does not count again")
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-2", 401), true, "a craft made in the game's window counts")
			AssertEq(q[1].count, 2, "one less")
			AssertEq(CQ.OnSpellcastSucceeded("party1", "Q-3", 401), false, "another player's cast does not count")
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-4", 999), false, "a spell that is not queued changes nothing")
			local savedSecret = _G.issecretvalue
			_G.issecretvalue = function() return true end
			local ok, counted = pcall(CQ.OnSpellcastSucceeded, "player", "Q-5", 401)
			_G.issecretvalue = savedSecret
			AssertTrue(ok and counted == false, "a hidden spell id is never compared")
			AssertEq(q[1].count, 2, "the queue keeps its count")
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-6", 401), true, "the third")
			AssertEq(CQ.OnSpellcastSucceeded("player", "Q-7", 401), true, "the last")
			AssertEq(#q, 0, "the recipe leaves the queue")
		end)
	end)

	Test("CraftQueue: Craft all goes down with each cast of its series, whatever the client says of the results", function()
		WithEnv(function()
			MetClient()
			local q = StoreQueue({ { recipeID = 402, count = 3 } })
			local savedMax = Agio.MODULES.AdvisorModel.MaxCraftsDirect
			Agio.MODULES.AdvisorModel.MaxCraftsDirect = function() return 3 end
			local ok, err = pcall(function()
				AssertEq(CQ.CraftAll(q), true, "the batch is sent")
				for i = 1, 3 do
					CQ.OnSpellcastStart("player", "B-" .. i, 402)
					AssertEq(CQ.OnSpellcastSucceeded("player", "B-" .. i, 402), true, "cast " .. i .. " finishes")
					AssertEq(q[1] and q[1].count or 0, 3 - i, "left after cast " .. i)
				end
				AssertEq(CQ.GetPendingCountForTests(), 0, "the batch is over")
			end)
			Agio.MODULES.AdvisorModel.MaxCraftsDirect = savedMax
			if not ok then error(err, 0) end
		end)
	end)

	Test("Materials: units bought at the Auction House stop being to buy, and collecting them from the mailbox never counts them twice", function()
		WithEnv(function()
			local savedBought, savedCount, savedTime = Agio.db.profBought, Agio.Inventory.GetCount, _G.time
			local bags, now = 2, 1000000
			Agio.db.profBought = nil
			Agio.Inventory.GetCount = function() return bags end
			_G.time = function() return now end
			local ok, err = pcall(function()
				local function Row()
					local data = Agio.MODULES.AdvisorModel.GetQueueMaterials({ { recipeID = 9001, count = 1 } },
						{ bagCount = function() return bags end },
						function()
							return { tree = { reagents = { { itemID = 4001, name = "Bar", qty = 10, unitCost = 5, bestSource = "ah" } } } }
						end)
					return data.rows[1]
				end
				AssertEq(Row().buy, 8, "eight are missing")
				Agio.Events.Emit("AH_BUY_COMPLETED", { itemKey = "i:4001", name = "Bar", qty = 5, totalCopper = 25 })
				AssertEq(CQ.GetBoughtInMail(4001), 5, "five wait in the mailbox")
				AssertEq(Row().buy, 3, "three are left to buy")
				AssertEq(Row().mail, 5, "the row says how many wait")
				AssertEq(Row().cost, 15, "the cost is that of the three")
				bags = 3
				CQ.CollectBought()
				AssertEq(CQ.GetBoughtInMail(4001), 5, "loot away from the mailbox collects nothing")
				AssertEq(Row().buy, 2, "the looted one counts too")
				CQ.SetMailOpen(true)
				bags = 7
				CQ.CollectBought()
				AssertEq(CQ.GetBoughtInMail(4001), 1, "four were collected")
				AssertEq(Row().buy, 2, "collecting changes nothing of what is left")
				bags = 8
				CQ.CollectBought()
				CQ.SetMailOpen(false)
				AssertEq(CQ.GetBoughtInMail(4001), 0, "all collected")
				AssertEq(Row().buy, 2, "still two")
				CQ.OnAuctionBought({ itemKey = "i:4001", qty = 5 })
				AssertEq(Row().buy, 0, "covered")
				now = now + 31 * 86400
				AssertEq(CQ.GetBoughtInMail(4001), 0, "a purchase older than the mail's life no longer counts")
			end)
			Agio.db.profBought, Agio.Inventory.GetCount, _G.time = savedBought, savedCount, savedTime
			CQ.SetMailOpen(false)
			if not ok then error(err, 0) end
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
			-- A read stores nothing: the character has no list until a recipe is added to it.
			local empty = CQ.GetQueue()
			AssertTrue(type(empty) == "table" and #empty == 0, "an empty queue is returned")
			AssertEq(db.profQueue[KEY], nil, "reading the queue does not store a list for the character")
			AssertTrue(CQ.Add(7001, 3) ~= nil, "a recipe is added")
			local stored = db.profQueue[KEY]
			AssertTrue(type(stored) == "table", "the added recipe is stored under the character's key")
			AssertEq(stored[1].recipeID, 7001, "the stored list holds the recipe")
			local again = CQ.GetQueue()
			AssertTrue(again == stored, "the queue read back is the stored list")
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
				AssertEq(changed, 1, "sending emits one change, so Craft all turns busy; the queue itself is untouched")
				AssertEq(q[1].count, 2, "still two in the queue before the client confirms")
				AssertEq(CQ.ConfirmCraft(), true, "the client confirms the craft")
				AssertEq(q[1].count, 1, "one left in the queue")
				AssertEq(changed, 2, "the confirmed craft notifies the change")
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
