local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local CraftProfit = {}
Agio.MODULES.CraftProfit = CraftProfit

---@param itemID number|nil
---@param itemKey any
---@return string|nil
local function ResolveItemName(itemID, itemKey)
	if itemID and Agio.Client.Has("GetItemInfo") then
		local ok, name = Agio.SafeCall("prof.profit", "item.name", function()
			return (Agio.Client.GetItemInfo(itemID))
		end)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	local names = Agio.MODULES and Agio.MODULES.HubNames
	return names and names.Name(itemID) or "?"
end

-- Recipe name for a row: the hint, then the shared resolver (HubNames), or the placeholder.
---@param spellID number
---@param hint string|nil
---@return string
local function RecipeName(spellID, hint)
	local names = Agio.MODULES and Agio.MODULES.HubNames
	return names and names.RecipeName(spellID, hint) or "?"
end

-- The generated recipe database (Agio.PROF_DB, when shipped or installed) is the fallback source when the live
-- C_TradeSkillUI schematic is unavailable (for example after the profession window closed). Its rows use the normalized
-- CraftMath.NormalizeRecipe shape: skillLine, reagents [{ itemID, quantity }], output { itemID, quantity }.
---@param recipeID number
---@return table|nil rec
local function ProfDbRecipe(recipeID)
	local db = Agio.PROF_DB
	local recipes = db and (db.RecipeData or db.Recipes)
	if type(recipes) ~= "table" then
		return nil
	end
	local rec = recipes[recipeID] or recipes[tostring(recipeID)]
	if type(rec) == "table" then
		return rec
	end
	return nil
end

---@param recipeID number
---@return table|nil schematic
local function ProfDbSchematic(recipeID)
	local id = tonumber(recipeID)
	if not id then
		return nil
	end
	local rec = id and ProfDbRecipe(id)
	if type(rec) ~= "table" then
		return nil
	end
	local cm = Agio.MODULES and Agio.MODULES.CraftMath
	local row = cm and type(cm.NormalizeRecipe) == "function" and cm.NormalizeRecipe(id, rec) or nil
	local outID, outQty = 0, 1
	if row then
		outID, outQty = row.outputItemID or 0, row.outputQty or 1
	else
		if type(rec.output) == "table" then
			outID = tonumber(rec.output.itemID) or 0
			outQty = math.max(1, math.floor(tonumber(rec.output.quantity) or 1))
		end
	end
	local reagents = {}
	local source = row and row.reagents or nil
	if type(source) == "table" then
		for i = 1, #source do
			local r = source[i]
			local rID = tonumber(r.itemID)
			if rID and rID > 0 then
				local key = "i:" .. tostring(rID)
				reagents[#reagents + 1] = {
					itemID = rID,
					itemKey = key,
					qty = math.max(1, math.floor(tonumber(r.qty) or 1)),
					name = ResolveItemName(rID, key),
				}
			end
		end
	elseif type(rec.reagents) == "table" then
		for i = 1, #rec.reagents do
			local r = rec.reagents[i]
			local rID = tonumber(r.itemID)
			if rID and rID > 0 then
				local key = "i:" .. tostring(rID)
				reagents[#reagents + 1] = {
					itemID = rID,
					itemKey = key,
					qty = math.max(1, math.floor(tonumber(r.quantity) or 1)),
					name = ResolveItemName(rID, key),
				}
			end
		end
	end
	return {
		recipeID = id,
		name = RecipeName(id),
		outputItemID = outID,
		outputQty = outQty,
		reagents = reagents,
	}
end

-- Output item -> recipe of the generated DB, built once per DB table.
local profDbIndexDb, profDbIndex = nil, nil
---@param itemID number
---@return number|nil recipeID
local function ProfDbFindRecipeByOutput(itemID)
	local outID = tonumber(itemID)
	if not outID or outID <= 0 then
		return nil
	end
	local db = Agio.PROF_DB
	local recipes = db and (db.RecipeData or db.Recipes)
	if type(recipes) ~= "table" then
		return nil
	end
	if profDbIndexDb ~= recipes or not profDbIndex then
		profDbIndexDb = recipes
		profDbIndex = {}
		for spellID, rec in pairs(recipes) do
			local id = tonumber(spellID)
			local normalized = id and type(rec) == "table" and (Agio.MODULES and Agio.MODULES.CraftMath
				and type(Agio.MODULES.CraftMath.NormalizeRecipe) == "function"
				and Agio.MODULES.CraftMath.NormalizeRecipe(id, rec)) or nil
			local outputID = nil
			if normalized then
				outputID = normalized.outputItemID
			elseif type(rec) == "table" and type(rec.output) == "table" then
				outputID = tonumber(rec.output.itemID)
			end
			outputID = tonumber(outputID)
			if outputID and outputID > 0 and profDbIndex[outputID] == nil then
				profDbIndex[outputID] = id
			end
		end
	end
	return profDbIndex[outID]
end

-- Extracts a normalized recipe schematic from Blizzard's C_TradeSkillUI.GetRecipeSchematic, falling back to the
-- generated recipe database when the client does not answer (the profession window may be closed).
---@param recipeID number
---@return table|nil
function CraftProfit.ExtractSchematic(recipeID)
	local id = tonumber(recipeID)
	if not id or id <= 0 then
		return nil
	end
	local ts = _G.C_TradeSkillUI
	local raw = nil
	if ts and type(ts.GetRecipeSchematic) == "function" then
		local ok, value = Agio.SafeCall("prof.profit", "getSchematic", ts.GetRecipeSchematic, id, false)
		if ok and type(value) == "table" then
			raw = value
		end
	end
	if type(raw) ~= "table" then
		return ProfDbSchematic(id)
	end

	local outID = tonumber(raw.outputItemID) or 0
	local outQty = math.max(1, math.floor(tonumber(raw.quantityMin) or tonumber(raw.quantityMax) or 1))
	local reagents = {}
	if type(raw.reagentSlotSchematics) == "table" then
		for i = 1, #raw.reagentSlotSchematics do
			local slot = raw.reagentSlotSchematics[i]
			if type(slot) == "table" and slot.required ~= false and type(slot.reagents) == "table" then
				local r1 = slot.reagents[1]
				local rID = r1 and tonumber(r1.itemID) or nil
				if rID and rID > 0 then
					local key = "i:" .. tostring(rID)
					reagents[#reagents + 1] = {
						itemID = rID,
						itemKey = key,
						qty = math.max(1, math.floor(tonumber(slot.quantityRequired) or 1)),
						name = ResolveItemName(rID, key),
					}
				end
			end
		end
	end

	return {
		recipeID = id,
		name = RecipeName(id, raw.name),
		outputItemID = outID,
		outputQty = outQty,
		reagents = reagents,
	}
end

-- Professions price rules (source, data age, AH cut); see Core/HubPrices.lua.
---@return table priceEngine Agio.PriceEngine
local function Prices()
	return Agio.MODULES and Agio.MODULES.HubPrices
end

-- Evaluates one craft with the Dashboard price rules. opts (all optional, the defaults are the
-- old behaviour: market prices, 5 % cut, no data-age limit):
--   maxAgeDays, cutPct, nowDay          -> HubPrices.Prefs
--   owned (counts), ownedSunk (bool)    -> owned stock is valued at zero (sunk) instead of market
---@param recipeID number
---@param schematicOverride table|nil
---@param opts table|nil
---@return table|nil
function CraftProfit.EvaluateRecipe(recipeID, schematicOverride, opts)
	local sch = schematicOverride or CraftProfit.ExtractSchematic(recipeID)
	if type(sch) ~= "table" then
		return nil
	end

	local HP = Prices()
	if not HP then
		return nil
	end
	local prefs = HP.Prefs(opts)
	local reagentsOut = {}
	local craftCost = 0
	local allPriced = true
	local hasVendorReagent = false
	local stale = false

	local srcReagents = type(sch.reagents) == "table" and sch.reagents or {}
	for i = 1, #srcReagents do
		local r = srcReagents[i]
		local rID = tonumber(r.itemID) or 0
		local key = r.itemKey or ("i:" .. tostring(rID))
		local qty = math.max(1, math.floor(tonumber(r.qty) or 1))
		local cost = HP.Cost(key, prefs)
		local ah = HP.Auction(key, prefs)
		local vendorBuy = HP.Npc(key).buy
		local unitCost = cost.copper
		local costSource = cost.costSource or "ah"

		local isVendorItem = (vendorBuy > 0)
		if isVendorItem then
			hasVendorReagent = true
		end
		if cost.stale then
			stale = true
		end
		if unitCost <= 0 then
			allPriced = false
		else
			craftCost = craftCost + (unitCost * qty)
		end

		reagentsOut[#reagentsOut + 1] = {
			itemID = rID,
			itemKey = key,
			qty = qty,
			name = (type(r.name) == "string" and r.name ~= "") and r.name or ResolveItemName(rID, key),
			unitCost = unitCost,
			costSource = costSource,
			vendorBuy = vendorBuy,
			ahPrice = ah.copper,
			isVendorItem = isVendorItem,
			stale = cost.stale,
		}
	end

	local outID = tonumber(sch.outputItemID) or 0
	local outQty = math.max(1, math.floor(tonumber(sch.outputQty) or 1))
	local outPrice = 0
	local saleChannel = nil -- "npc" | "auction" | nil: where the sale value comes from (nil = no sale price)
	if outID > 0 then
		local sell = HP.Sell("i:" .. tostring(outID), prefs)
		outPrice = sell.copper
		stale = stale or sell.stale
		saleChannel = sell.channel
	end

	-- Owned stock valued as sunk cost: the craft pays only for the reagents it has to buy.
	local craftCostMarket = craftCost
	local IM = Agio.MODULES and Agio.MODULES.InventoryModel
	if opts and opts.ownedSunk == true and type(opts.owned) == "table" and IM and allPriced then
		craftCost = IM.CostFor(reagentsOut, opts.owned, 1, true)
	end

	local outputValue = outPrice * outQty
	-- The AH cut applies to an auction sale only; a vendor sale pays its full price.
	local netRevenue = outputValue
	if saleChannel == "auction" then
		netRevenue = Agio.Money.NetAfterCut(outputValue, prefs.cutPct)
	end
	-- Ganancia: net sale value minus the material cost of one craft. With no sale price it is -craftCost.
	local profit = netRevenue - craftCost
	local complete = (outputValue > 0) and allPriced

	return {
		recipeID = sch.recipeID or recipeID,
		name = RecipeName(recipeID, sch.name),
		outputItemID = outID,
		outputQty = outQty,
		craftCost = craftCost,
		craftCostMarket = craftCostMarket,
		outputValue = outputValue,
		netRevenue = netRevenue,
		saleChannel = saleChannel,
		profit = profit,
		complete = complete,
		hasVendorReagent = hasVendorReagent,
		stale = stale,
		reagents = reagentsOut,
	}
end

-- Evaluates one profession recipe using the generated DB (no live client needed). Prices follow
-- the same Dashboard rules as EvaluateRecipe (opts: source, maxAgeDays, nowDay); the static DB
-- vendor price is the NPC fallback.
---@param professionID number
---@param spellID number
---@param opts table|nil
---@return table|nil { name, outputItemID, outputQty, craftCost, reagents, stale }
function CraftProfit.EvaluateProfessionRecipe(professionID, spellID, opts)
	local id = tonumber(spellID)
	local prof = tonumber(professionID)
	local HP = Prices()
	if not id or not prof or not HP then
		return nil
	end
	local db = Agio.PROF_DB
	local rec = db and db.RecipeData and db.RecipeData[id]
	if type(rec) ~= "table" or tonumber(rec.skillLine) ~= prof then
		return nil
	end
	local CM = Agio.MODULES and Agio.MODULES.CraftMath
	local row = CM and CM.NormalizeRecipe(id, rec)
	if not row then
		return nil
	end
	local prefs = HP.Prefs(opts)
	local planner = Agio.MODULES and Agio.MODULES.DynamicLevelingPlanner
	local name = (planner and type(planner.GetRecipeName) == "function") and planner.GetRecipeName(id, row.outputItemID) or RecipeName(id)
	local reagents = {}
	local total = 0
	local stale = false
	local allPriced = true
	for i = 1, #row.reagents do
		local r = row.reagents[i]
		local key = r.itemKey or ("i:" .. tostring(r.itemID))
		local staticBuy = db.VendorPrices and tonumber(db.VendorPrices[r.itemID]) or nil
		local cost = HP.Cost(key, prefs, staticBuy)
		if cost.stale then
			stale = true
		end
		total = total + (cost.copper * r.qty)
		if cost.copper <= 0 then
			allPriced = false
		end
		reagents[#reagents + 1] = { itemID = r.itemID, itemKey = key, qty = r.qty, unitCost = cost.copper, costSource = cost.costSource, stale = cost.stale }
	end
	-- The sale side, so the profit of a DB-only evaluation follows the same rules as the live one.
	local outPrice = 0
	local saleChannel = nil
	if row.outputItemID and row.outputItemID > 0 then
		local sell = HP.Sell("i:" .. tostring(row.outputItemID), prefs)
		outPrice = sell.copper
		stale = stale or sell.stale
		saleChannel = sell.channel
	end
	local outputValue = outPrice * row.outputQty
	local netRevenue = outputValue
	if saleChannel == "auction" then
		netRevenue = Agio.Money.NetAfterCut(outputValue, prefs.cutPct)
	end
	return {
		name = name,
		outputItemID = row.outputItemID,
		outputQty = row.outputQty,
		craftCost = total,
		outputValue = outputValue,
		netRevenue = netRevenue,
		profit = netRevenue - total,
		complete = (outputValue > 0) and allPriced,
		stale = stale,
		reagents = reagents,
	}
end

---@param eval table|nil
---@return string
function CraftProfit.FormatProfit(eval)
	if type(eval) ~= "table" or not eval.complete then
		return ""
	end
	local p = tonumber(eval.profit) or 0
	if p > 0 then
		return "|cff0CD29D+" .. Agio.Money.FormatCompact(p) .. "|r"
	end
	if p < 0 then
		return "|cffFF4D4D-" .. Agio.Money.FormatCompact(-p) .. "|r"
	end
	return Agio.Money.FormatCompact(0)
end

-- Output index: the recipe that makes each output item, over the recipes of the open profession. It is built in chunks
-- of at least OUTPUT_CHUNK recipes per frame (C_Timer.After(0)), and as many more as fit in CHUNK_MS, so opening a profession
-- never stalls the game. The output item of a recipe is fixed by its ID: the outputs of every profession are kept for the
-- session, a request reads only the recipes it does not know yet, and one that knows them all is answered at once.
local OUTPUT_CHUNK = 8
local CHUNK_MS = 4

local outputOf = {} -- recipeID -> outputItemID (0 = no output); nil = not read yet, or its schematic failed
---@class ProfIndexBuild
---@field startedAt number
---@field chunks integer
---@field scanned integer
---@field restarts integer
---@field kept integer

-- The output index state (see RequestOutputIndex): pending and build are set while building is true.
---@class ProfOutputIndex
---@field ready boolean
---@field ids number[]
---@field byOutput table<number, number>
---@field building boolean
---@field pending number[]|nil
---@field cursor integer
---@field scheduled boolean
---@field build ProfIndexBuild|nil
---@field waiters table<string, fun()>

---@type ProfOutputIndex
local index = {
	ready = false, -- the last finished build covers index.ids
	ids = {},
	byOutput = {}, -- outputItemID -> first recipeID (in client order) that makes it
	building = false,
	pending = nil, -- recipe IDs the running build walks
	cursor = 0, -- how many of `pending` are walked
	scheduled = false, -- a chunk waits on C_Timer
	build = nil, -- stats of the running build, for its end log
	waiters = {}, -- owner -> callback, run once when the running build finishes
}

---@return number[] ids the valid recipe IDs of the open profession, in client order
local function OpenProfessionRecipeIDs()
	local ts = _G.C_TradeSkillUI
	if not ts or type(ts.GetAllRecipeIDs) ~= "function" then
		return {}
	end
	local ok, raw = Agio.SafeCall("prof.index", "allRecipes", ts.GetAllRecipeIDs)
	if not ok or type(raw) ~= "table" then
		return {}
	end
	local ids = {}
	for i = 1, #raw do
		local rid = tonumber(raw[i])
		if rid and rid > 0 then
			ids[#ids + 1] = rid
		end
	end
	return ids
end

---@param a number[]
---@param b number[]|nil
---@return boolean true when both hold the same IDs in the same order
local function SameIDs(a, b)
	if type(b) ~= "table" or #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

---@param ids number[]
---@return number known how many of these recipes already have their output item
local function CountKnown(ids)
	local known = 0
	for i = 1, #ids do
		if outputOf[ids[i]] ~= nil then
			known = known + 1
		end
	end
	return known
end

---@return number seconds on the client clock
local function Now()
	return (_G.GetTime and _G.GetTime()) or 0
end

-- Output item of one recipe, read from its schematic alone: the index needs no reagent names, so no item lookups.
---@param recipeID number
---@return number|nil outputItemID 0 when the recipe has no output, nil when the schematic is unavailable
local function ReadOutputItem(recipeID)
	local ts = _G.C_TradeSkillUI
	if not ts or type(ts.GetRecipeSchematic) ~= "function" then
		return nil
	end
	local ok, raw = Agio.SafeCall("prof.index", "outputItem", ts.GetRecipeSchematic, recipeID, false)
	if not ok or type(raw) ~= "table" then
		return nil
	end
	return tonumber(raw.outputItemID) or 0
end

--- The first recipe, in the list's order, that makes each output item.
---@param ids number[]
---@return table<number, number> byOutput
---@return integer failed recipes whose schematic could not be read
local function MapOutputs(ids)
	local byOutput, failed = {}, 0
	for i = 1, #ids do
		local out = outputOf[ids[i]]
		if out == nil then
			failed = failed + 1
		elseif out > 0 and byOutput[out] == nil then
			byOutput[out] = ids[i]
		end
	end
	return byOutput, failed
end

--- Reads the unknown outputs of `ids` after position `pos`: at least OUTPUT_CHUNK recipes, then until the budget is spent.
---@param ids number[]
---@param pos integer how many are walked already
---@param budgetMs number
---@return integer pos
---@return integer scanned
function CraftProfit.ReadOutputs(ids, pos, budgetMs)
	local clock = _G.debugprofilestop
	local started = type(clock) == "function" and clock() or nil
	local least, scanned = pos + OUTPUT_CHUNK, 0
	while pos < #ids and (pos < least or (started and clock() - started < budgetMs)) do
		pos = pos + 1
		local rid = ids[pos]
		if outputOf[rid] == nil then
			local out = ReadOutputItem(rid)
			if out ~= nil then
				outputOf[rid] = out
				scanned = scanned + 1
			end
		end
	end
	return pos, scanned
end

--- Ends the running build: rebuilds the output lookup and runs the waiters.
local function FinishBuild()
	local ids = index.pending ---@cast ids -nil -- set by RequestOutputIndex for the build that runs now
	local byOutput, failed = MapOutputs(ids)
	local b = index.build ---@cast b -nil -- set with pending: the build that FinishBuild ends
	index.ids, index.byOutput, index.ready = ids, byOutput, true
	index.building, index.pending, index.cursor, index.build = false, nil, 0, nil
	Agio.Log(failed > 0 and "warn" or "info", "prof.index.build", "end", "Output index build finished", {
		recipes = #ids,
		chunks = b.chunks,
		scanned = b.scanned,
		kept = b.kept,
		failed = failed,
		restarts = b.restarts,
		durationMs = (Now() - b.startedAt) * 1000,
	})
	local waiters = index.waiters
	index.waiters = {}
	for _, onReady in pairs(waiters) do
		Agio.SafeCall("prof.index", "waiter", onReady)
	end
end

--- Forgets the output index and the outputs read so far, so the next profession is read from the client again. The QA
--- tester calls it at Teardown, after a test whose recipes were its own. A build that is still walking stops at its next
--- chunk (BuildChunk runs only while index.building is set).
function CraftProfit.ForgetOutputIndex()
	outputOf = {}
	index.ready, index.ids, index.byOutput = false, {}, {}
	index.building, index.pending, index.cursor, index.build = false, nil, 0, nil
	index.waiters = {}
end

--- Walks the next chunk of the running build. Returns true while more chunks are left.
---@return boolean
local function BuildChunk()
	local ids = index.pending ---@cast ids -nil -- BuildChunk runs only while a build is running (index.building)
	local b = index.build ---@cast b -nil -- set with pending
	local pos, scanned = CraftProfit.ReadOutputs(ids, index.cursor, CHUNK_MS)
	b.scanned = b.scanned + scanned
	index.cursor = pos
	b.chunks = b.chunks + 1
	if pos < #ids then
		return true
	end
	FinishBuild()
	return false
end

local Tick

--- Keeps the build going: one chunk per C_Timer frame, or the whole build inline when the client has no timer (offline).
-- At most one chunk is ever queued, so two builds never run at once.
local function Advance()
	local timer = _G.C_Timer
	if not (timer and type(timer.After) == "function") then
		while index.building and BuildChunk() do
		end
		return
	end
	if index.scheduled or not index.building then
		return
	end
	index.scheduled = true
	timer.After(0, function()
		Agio.SafeCall("prof.index", "build.chunk", Tick)
	end)
end

Tick = function()
	index.scheduled = false
	if index.building and BuildChunk() then
		Advance()
	end
end

--- Makes the output index cover the recipes of the open profession. Returns true when it is ready now, and the caller
-- uses it at once. Otherwise the build runs in chunks and `onReady` runs once when it finishes. Each owner ("advisor",
-- "overlay") holds one callback, so a repeated request replaces its own. A request for another recipe set during a
-- build moves that same build on; it never starts a second one.
---@param owner string
---@param onReady fun()|nil
---@return boolean ready
function CraftProfit.RequestOutputIndex(owner, onReady)
	local ids = OpenProfessionRecipeIDs()
	if index.building then
		if not SameIDs(ids, index.pending) then
			index.pending, index.cursor = ids, 0
			local b = index.build ---@cast b -nil -- set with building
			b.restarts = b.restarts + 1
		end
	elseif index.ready and SameIDs(ids, index.ids) and CountKnown(ids) == #ids then
		Agio.Log("debug", "prof.index", "reuse", "Output index kept: same recipes", { recipes = #ids, owner = owner })
		return true
	else
		index.building, index.pending, index.cursor = true, ids, 0
		index.build = { startedAt = Now(), chunks = 0, scanned = 0, restarts = 0, kept = CountKnown(ids) }
		Agio.Log("info", "prof.index.build", "start", "Output index build started", {
			recipes = #ids,
			kept = index.build.kept,
			owner = owner,
		})
	end
	if #ids > 0 and CountKnown(ids) == #ids then
		-- Nothing to read (a profession already seen this session): no frame is spent.
		index.cursor = #ids
		FinishBuild()
		return true
	end
	Advance()
	if not index.building then
		return true
	end
	if type(onReady) == "function" then
		index.waiters[owner] = onReady
	end
	return false
end

---@param itemID number
---@return number|nil recipeID
local function DefaultFindRecipeByOutput(itemID)
	local id = tonumber(itemID)
	if not id or id <= 0 or not index.ready or index.building then
		return nil
	end
	return index.byOutput[id]
end

-- Default sub-recipe lookup: the live output index first, then the generated recipe database (when the profession
-- window is closed or the index does not cover the item).
---@param itemID number
---@return number|nil recipeID
local function FindRecipeByOutput(itemID)
	local rid = DefaultFindRecipeByOutput(itemID)
	if rid then
		return rid
	end
	return ProfDbFindRecipeByOutput(itemID)
end

--- The sub-recipe lookup of one profession's recipes, whatever profession is open (opts.findRecipeByOutput of BuildCraftTree).
--- Their outputs are read with ReadOutputs first.
---@param ids number[]
---@return fun(itemID: number): number|nil
function CraftProfit.OutputFinder(ids)
	local byOutput = MapOutputs(ids)
	return function(itemID)
		local id = tonumber(itemID)
		return id and (byOutput[id] or ProfDbFindRecipeByOutput(id)) or nil
	end
end

-- Recursive sub-recipe craft tree with cycle guard and optimal craft vs AH/NPC cost selection.
---@param recipeID number
---@param opts table|nil
---@return table|nil
function CraftProfit.BuildCraftTree(recipeID, opts)
	local cfg = type(opts) == "table" and opts or {}
	local maxDepth = math.max(1, math.floor(tonumber(cfg.maxDepth) or 4))
	local getSchematic = type(cfg.getSchematic) == "function" and cfg.getSchematic or CraftProfit.ExtractSchematic
	local findByOutput = type(cfg.findRecipeByOutput) == "function" and cfg.findRecipeByOutput or FindRecipeByOutput
	if findByOutput == FindRecipeByOutput and (index.building or not index.ready) then
		Agio.Log("warn", "prof.index", "notReady", "Craft tree built before the output index was ready", { recipeID = recipeID })
	end
	local HP = Prices()
	if not HP then
		return nil
	end
	local prefs = HP.Prefs(cfg)

	local function BuildNode(rid, depth, visited)
		local id = tonumber(rid)
		if not id or id <= 0 or depth > maxDepth or visited[id] then
			return nil
		end
		local sch = getSchematic(id)
		if type(sch) ~= "table" then
			return nil
		end

		visited[id] = true
		local reagentsOut = {}
		local craftCost = 0
		local allPriced = true
		local hasCraftableChild = false

		local srcReagents = type(sch.reagents) == "table" and sch.reagents or {}
		for i = 1, #srcReagents do
			local r = srcReagents[i]
			local rID = tonumber(r.itemID) or 0
			local key = r.itemKey or ("i:" .. tostring(rID))
			local qty = math.max(1, math.floor(tonumber(r.qty) or 1))

			local cost = HP.Cost(key, prefs)
			local directCost = cost.copper
			local directSource = cost.costSource or "ah"

			local unitCost = directCost
			local bestSource = directSource
			local children = nil
			local childOutputQty = nil

			if rID > 0 and depth < maxDepth then
				local subRid = findByOutput(rID)
				if subRid and not visited[subRid] then
					local subTree = BuildNode(subRid, depth + 1, visited)
					if subTree and type(subTree.reagents) == "table" and #subTree.reagents > 0 then
						children = subTree.reagents
						childOutputQty = math.max(1, math.floor(tonumber(subTree.outputQty) or 1))
						hasCraftableChild = true
						if subTree.craftCost and subTree.craftCost > 0 and subTree.allReagentsPriced then
							local craftUnit = math.floor((subTree.craftCost / math.max(1, subTree.outputQty)) + 0.5)
							if craftUnit > 0 and (directCost <= 0 or craftUnit < directCost) then
								unitCost = craftUnit
								bestSource = "craft"
							end
						end
					end
				end
			end

			if unitCost <= 0 then
				allPriced = false
			else
				craftCost = craftCost + (unitCost * qty)
			end

			reagentsOut[#reagentsOut + 1] = {
				itemID = rID,
				itemKey = key,
				qty = qty,
				name = (type(r.name) == "string" and r.name ~= "") and r.name or ResolveItemName(rID, key),
				unitCost = unitCost,
				totalCost = unitCost * qty,
				directCost = directCost,
				bestSource = bestSource,
				costSource = bestSource,
				children = children,
				childOutputQty = childOutputQty,
			}
		end
		visited[id] = nil

		local outID = tonumber(sch.outputItemID) or 0
		local outQty = math.max(1, math.floor(tonumber(sch.outputQty) or 1))
		local outPrice = 0
		local saleChannel = nil
		if outID > 0 then
			local sell = HP.Sell("i:" .. tostring(outID), prefs)
			outPrice = sell.copper
			saleChannel = sell.channel
		end

		local outputValue = outPrice * outQty
		-- The AH cut applies to an auction sale only; an NPC sale pays its full price.
		local netRevenue = outputValue
		if saleChannel == "auction" then
			netRevenue = Agio.Money.NetAfterCut(outputValue, prefs.cutPct)
		end
		local profit = netRevenue - craftCost
		local complete = (outputValue > 0) and allPriced

		return {
			recipeID = sch.recipeID or id,
			name = RecipeName(id, sch.name),
			outputItemID = outID,
			outputQty = outQty,
			craftCost = craftCost,
			outputValue = outputValue,
			saleChannel = saleChannel,
			netRevenue = netRevenue,
			profit = profit,
			complete = complete,
			allReagentsPriced = allPriced,
			hasCraftableChild = hasCraftableChild,
			reagents = reagentsOut,
		}
	end

	return BuildNode(recipeID, 1, {})
end

local SOURCE_LABEL = {
	craft = "|cff0CD29DCraft|r",
	vendor = "|cffffb020NPC|r",
	ah = "|cffDCA77FAH|r",
}

-- Formats a CraftTree into indented ASCII lines showing cost and optimal source.
---@param tree table|nil
---@param maxLines number|nil
---@return string[]
function CraftProfit.FormatTreeLines(tree, maxLines)
	if type(tree) ~= "table" or type(tree.reagents) ~= "table" then
		return {}
	end
	local limit = math.max(1, math.floor(tonumber(maxLines) or 12))
	local lines = {}

	local function Walk(list, depth)
		for i = 1, #list do
			if #lines >= limit then
				return
			end
			local r = list[i]
			local pad = string.rep("   ", depth)
			local src = SOURCE_LABEL[r.bestSource] or "AH"
			local costTxt = (r.totalCost and r.totalCost > 0) and Agio.Money.FormatCompact(r.totalCost) or "—"
			lines[#lines + 1] = string.format("%s|- %s x%d · %s (%s)", pad, tostring(r.name or ""), r.qty or 1, costTxt, src)
			if type(r.children) == "table" and #r.children > 0 and #lines < limit then
				Walk(r.children, depth + 1)
			end
		end
	end

	Walk(tree.reagents, 0)
	return lines
end
