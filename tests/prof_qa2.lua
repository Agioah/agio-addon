-- Offline tests of the Professions output index (CraftProfit.RequestOutputIndex): the chunked build ends complete, a
-- refresh during a build neither duplicates work nor starts a second build, and the same recipe set reuses the index.
-- The client's recipe API, the chunk timer and Agio.Log are stand-ins, restored afterwards. Loaded by tests/run.lua:
--   assert(loadfile("../tests/prof_qa2.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local CP = Agio.MODULES.CraftProfit

	-- Recipe r makes item r + 1000 and needs item r + 1001, the output of the next recipe: a chain over any range.
	local function Schematic(recipeID)
		return {
			recipeID = recipeID,
			name = "Recipe " .. recipeID,
			outputItemID = recipeID + 1000,
			quantityMin = 1,
			reagentSlotSchematics = {
				{ required = true, quantityRequired = 1, reagents = { { itemID = recipeID + 1001 } } },
			},
		}
	end

	local function Range(first, count)
		local ids = {}
		for i = 0, count - 1 do
			ids[#ids + 1] = first + i
		end
		return ids
	end

	-- Runs body with the stand-ins installed. env.ids is the open profession's recipe list; env.queue holds the chunks
	-- the timer was asked to run; env.reads counts the schematic reads per recipe.
	local function WithStandIns(body)
		local saved = { ts = _G.C_TradeSkillUI, timer = _G.C_Timer, item = _G.C_Item, log = Agio.Log, clock = _G.debugprofilestop }
		_G.debugprofilestop = nil -- no frame clock: every slice reads exactly its least number of recipes
		CP.ForgetOutputIndex()
		local env = { queue = {}, reads = {}, logs = {}, itemCalls = 0, ids = {}, schematic = Schematic }
		_G.C_TradeSkillUI = {
			GetAllRecipeIDs = function()
				return env.ids
			end,
			GetRecipeSchematic = function(recipeID)
				env.reads[recipeID] = (env.reads[recipeID] or 0) + 1
				return env.schematic(recipeID)
			end,
		}
		_G.C_Timer = {
			After = function(_, fn)
				env.queue[#env.queue + 1] = fn
			end,
		}
		_G.C_Item = {
			GetItemInfo = function()
				env.itemCalls = env.itemCalls + 1
				return nil
			end,
		}
		Agio.Log = function(level, mod, evt, msg, data)
			env.logs[#env.logs + 1] = { level = level, module = mod, event = evt, data = data or {} }
		end
		local ok, err = pcall(body, env)
		_G.C_TradeSkillUI, _G.C_Timer, _G.C_Item, Agio.Log = saved.ts, saved.timer, saved.item, saved.log
		_G.debugprofilestop = saved.clock
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the next queued chunk (one frame). Returns false when nothing is queued.
	local function Frame(env)
		local fn = table.remove(env.queue, 1)
		if not fn then
			return false
		end
		fn()
		return true
	end

	local function TotalReads(env)
		local n = 0
		for _, count in pairs(env.reads) do
			n = n + count
		end
		return n
	end

	local function LogsOf(env, evt)
		local out = {}
		for _, entry in ipairs(env.logs) do
			if entry.event == evt then
				out[#out + 1] = entry
			end
		end
		return out
	end

	Test("Output index: the build runs in chunks of 8 and ends complete", function()
		WithStandIns(function(env)
			env.ids = Range(7001, 20)
			local finished = 0
			local ready = CP.RequestOutputIndex("advisor", function()
				finished = finished + 1
			end)
			AssertEq(ready, false, "a first request is not ready at once")
			AssertEq(#env.queue, 1, "one chunk is queued on the timer")
			AssertEq(TotalReads(env), 0, "nothing is read before the first frame")

			Frame(env)
			AssertEq(TotalReads(env), 8, "the first frame reads one chunk of 8 recipes")
			AssertEq(finished, 0, "the build is not finished after one chunk")

			while Frame(env) do
			end
			AssertEq(TotalReads(env), 20, "every recipe is read exactly once")
			AssertEq(finished, 1, "the waiter runs once when the build completes")
			AssertEq(#env.queue, 0, "no chunk is left queued")

			local ends = LogsOf(env, "end")
			AssertEq(#ends, 1, "one build end is logged")
			AssertEq(ends[1].module, "prof.index.build", "build end is logged under prof.index.build")
			AssertEq(ends[1].data.recipes, 20, "end log counts the recipes")
			AssertEq(ends[1].data.chunks, 3, "20 recipes take 3 chunks of 8")
			AssertEq(ends[1].data.failed, 0, "no schematic failed")
			AssertEq(type(ends[1].data.durationMs), "number", "end log carries durationMs")
			AssertEq(#LogsOf(env, "start"), 1, "one build start is logged")
			AssertEq(env.itemCalls, 0, "the index reads no item names")

			Agio.Config.Init()
			local tree = CP.BuildCraftTree(7001, {})
			AssertTrue(tree ~= nil and tree.hasCraftableChild == true, "a finished index resolves sub-recipes")
		end)
	end)

	Test("Output index: a refresh during the build neither duplicates reads nor starts a second build", function()
		WithStandIns(function(env)
			env.ids = Range(7101, 20)
			local advisorRuns, overlayRuns = 0, 0
			AssertEq(CP.RequestOutputIndex("advisor", function()
				advisorRuns = advisorRuns + 1
			end), false, "the first request starts the build")
			Frame(env)

			AssertEq(CP.RequestOutputIndex("advisor", function()
				advisorRuns = advisorRuns + 1
			end), false, "a refresh of the same set mid-build is still not ready")
			AssertEq(CP.RequestOutputIndex("overlay", function()
				overlayRuns = overlayRuns + 1
			end), false, "another owner joins the running build")
			AssertEq(#env.queue, 1, "still one chunk queued: no second build")

			-- The profession changes mid-build: the same build moves on to the new recipe set.
			local changed = Range(7101, 19)
			changed[#changed + 1] = 7200
			env.ids = changed
			AssertEq(CP.RequestOutputIndex("overlay", function()
				overlayRuns = overlayRuns + 1
			end), false, "a changed recipe set moves the running build on")
			AssertEq(#env.queue, 1, "still one chunk queued after the restart")

			while Frame(env) do
			end
			AssertEq(advisorRuns, 1, "the advisor waiter runs once; its repeated request replaced the first")
			AssertEq(overlayRuns, 1, "the overlay waiter runs once")
			for rid, count in pairs(env.reads) do
				AssertEq(count, 1, "recipe " .. tostring(rid) .. " is read once")
			end
			AssertEq(TotalReads(env), 20, "8 read before the change, then 12 new or unread ones")
			AssertEq(#LogsOf(env, "start"), 1, "still one build start")
			AssertEq(LogsOf(env, "end")[1].data.restarts, 1, "the end log counts the restart")
		end)
	end)

	Test("Output index: the same recipe set reuses the index, a changed set reads only what is new", function()
		WithStandIns(function(env)
			env.ids = Range(7301, 12)
			AssertEq(CP.RequestOutputIndex("advisor", nil), false, "the first request builds")
			while Frame(env) do
			end
			local reads = TotalReads(env)
			env.logs = {}

			AssertEq(CP.RequestOutputIndex("advisor", nil), true, "the same recipes are ready at once")
			AssertEq(#env.queue, 0, "no chunk is queued for a kept index")
			AssertEq(TotalReads(env), reads, "a kept index reads no schematic")
			local reuse = LogsOf(env, "reuse")
			AssertEq(#reuse, 1, "the kept index is logged as prof.index reuse")
			AssertEq(reuse[1].module, "prof.index", "reuse is logged under prof.index")
			AssertEq(reuse[1].data.recipes, 12, "reuse logs the recipe count")

			-- One recipe leaves the profession: the rest is known, so the answer is immediate.
			env.ids = Range(7301, 11)
			AssertEq(CP.RequestOutputIndex("advisor", nil), true, "a changed set of known recipes is ready at once")
			AssertEq(#env.queue, 0, "and spends no frame")
			AssertEq(TotalReads(env), reads, "the kept recipes are not read again")
			local start = LogsOf(env, "start")[1]
			AssertEq(start.data.recipes, 11, "the new build covers 11 recipes")
			AssertEq(start.data.kept, 11, "all 11 remaining recipes are kept")
			AssertEq(CP.RequestOutputIndex("advisor", nil), true, "after the rebuild the index is ready again")
		end)
	end)

	Test("Output index: going back to a profession of this session reads nothing and is ready at once", function()
		WithStandIns(function(env)
			local first, second = Range(7501, 20), Range(7601, 20)
			for _, ids in ipairs({ first, second }) do
				env.ids = ids
				CP.RequestOutputIndex("advisor", nil)
				while Frame(env) do
				end
			end
			local reads = TotalReads(env)
			env.ids = first
			AssertEq(CP.RequestOutputIndex("advisor", nil), true, "the first profession is ready at once")
			AssertEq(TotalReads(env), reads, "with no schematic read")
			AssertEq(CP.OutputFinder(second)(8602), 7602, "the finder of a list answers its own recipes")
			AssertEq(CP.OutputFinder(second)(8502), nil, "and never those of another profession")
		end)
	end)

	Test("Output index: a frame clock lets a slice read more recipes until its milliseconds are spent", function()
		WithStandIns(function(env)
			local ms = 0
			_G.debugprofilestop = function() ms = ms + 0.25; return ms end
			env.ids = Range(7701, 200)
			CP.RequestOutputIndex("advisor", nil)
			Frame(env)
			local read = TotalReads(env)
			AssertTrue(read > 8 and read < 200, "more than the least, not the whole profession: " .. read)
			while Frame(env) do
			end
			AssertEq(TotalReads(env), 200, "and the rest in the next frames")
		end)
	end)

	Test("Output index: without a client timer the build runs inline and is ready at once", function()
		WithStandIns(function(env)
			_G.C_Timer = nil
			env.ids = Range(7401, 10)
			AssertEq(CP.RequestOutputIndex("advisor", nil), true, "the inline build is ready when the request returns")
			AssertEq(TotalReads(env), 10, "every recipe is read inline")
		end)
	end)
end
