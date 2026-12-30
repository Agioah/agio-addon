local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- Pure model of the profit advisor: one row per learned recipe with its cost, sale value, profit and a
-- flat list of materials (sub-recipes included). No frames here.
local AdvisorModel = {}
Agio.MODULES.AdvisorModel = AdvisorModel

local MAX_TREE_DEPTH = 3

---@param key string
---@param default any
---@return any
local function Config(key, default)
	if Agio.Config and type(Agio.Config.Get) == "function" then
		local v = Agio.Config.Get(key)
		if v ~= nil then
			return v
		end
	end
	return default
end

-- Price rules of the advisor: the Professions configuration page (data age, AH cut). The cut is read live on every call:
-- 0 (Auto) is the cut of the house that is open now (Agio.Money.CurrentCutPct, 5 while the Auction House is closed); a
-- manual 5, 10 or 15 overrides it.
---@return table { maxAgeDays, cutPct }
function AdvisorModel.PriceOptions()
	local manual = tonumber(Config("profHubAHFeePct", 0)) or 0
	local cut = manual > 0 and manual or Agio.Money.CurrentCutPct()
	return {
		maxAgeDays = tonumber(Config("profHubMinDataAgeDays", 7)) or 7,
		cutPct = cut,
	}
end

---@param showAll boolean|nil  true lists every recipe of the profession, false/nil only the learned ones
---@return table[] ids
function AdvisorModel.RecipeIDs(showAll)
	local ts = _G.C_TradeSkillUI
	if not ts or type(ts.GetAllRecipeIDs) ~= "function" then
		return {}
	end
	local ok, ids = Agio.SafeCall("prof.advisor", "allRecipes", ts.GetAllRecipeIDs)
	if not ok or type(ids) ~= "table" then
		return {}
	end
	local out = {}
	for i = 1, #ids do
		local id = tonumber(ids[i])
		if id and id > 0 then
			local learned = true
			if showAll ~= true and type(ts.GetRecipeInfo) == "function" then
				local okInfo, info = Agio.SafeCall("prof.advisor", "recipeInfo", ts.GetRecipeInfo, id)
				if okInfo and type(info) == "table" then
					learned = info.learned == true
				end
			end
			if learned then
				out[#out + 1] = id
			end
		end
	end
	return out
end

-- Items sold per day of an item (the engine's demand), or nil when unknown.
---@param itemID number|nil
---@return number|nil
function AdvisorModel.Demand(itemID)
	local id = tonumber(itemID)
	if not id or id <= 0 or not Agio.PriceEngine or type(Agio.PriceEngine.GetDemand) ~= "function" then
		return nil
	end
	local salesPerDay = Agio.PriceEngine.GetDemand("i:" .. tostring(id))
	if type(salesPerDay) == "number" and salesPerDay > 0 then
		return salesPerDay
	end
	return nil
end

-- Lowest price as a percentage of market value (rounded integer), or nil when either price is missing.
---@param itemID number|nil
---@return number|nil
function AdvisorModel.MarketPct(itemID)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return nil
	end
	local key = "i:" .. tostring(id)
	local lowest, _, lowestTag = Agio.PriceEngine.GetReference(key)
	local market, _, marketTag = Agio.PriceEngine.GetReference(key, { market = true })
	-- The percentage is against the server market value only: a lowest standing in for it gives no percentage.
	if lowestTag == "lowest" and marketTag == "typical" then
		return math.floor((lowest / market) * 100 + 0.5)
	end
	return nil
end

-- Flattens a craft tree into display lines: { name, qty, cost, source, itemID, depth }.
---@param tree table|nil
---@return table[]
function AdvisorModel.Flatten(tree)
	local lines = {}
	if type(tree) ~= "table" or type(tree.reagents) ~= "table" then
		return lines
	end
	local function Walk(list, depth)
		for i = 1, #list do
			local r = list[i]
			lines[#lines + 1] = {
				name = r.name,
				qty = r.qty or 1,
				cost = r.totalCost or 0,
				source = r.bestSource or r.costSource or "ah",
				itemID = r.itemID,
				depth = depth,
			}
			if type(r.children) == "table" and #r.children > 0 then
				Walk(r.children, depth + 1)
			end
		end
	end
	Walk(tree.reagents, 0)
	return lines
end

-- Rows built in this session, by recipe id: the queue and its material list still show costs and trees after the
-- profession window closes (until a reload or until BuildRow builds that recipe again).
local cachedRows = {}

-- The item key a reagent of a craft tree is priced with: its own key (a suffixed key stays what it is), else "i:<id>".
---@param r table
---@return string|nil
local function ReagentKey(r)
	if type(r.itemKey) == "string" and r.itemKey ~= "" then
		return r.itemKey
	end
	local id = tonumber(r.itemID)
	if id and id > 0 then
		return "i:" .. tostring(id)
	end
	return nil
end

---@param row table
---@return string|nil key "i:<id>" of the row's output item
local function OutputKey(row)
	local id = tonumber(row.outputItemID)
	if id and id > 0 then
		return "i:" .. tostring(id)
	end
	return nil
end

-- Adds the keys of a reagent list and of its sub-recipes (children, recursively) to `set`.
---@param reagents table|nil
---@param set table<string, boolean>
local function CollectKeys(reagents, set)
	if type(reagents) ~= "table" then
		return
	end
	for i = 1, #reagents do
		local r = reagents[i]
		if type(r) == "table" then
			local key = ReagentKey(r)
			if key then
				set[key] = true
			end
			CollectKeys(r.children, set)
		end
	end
end

-- True when a reagent list or one of its sub-recipes reads a key of `keys`.
---@param reagents table|nil
---@param keys table<string, boolean>
---@return boolean
local function TreeUses(reagents, keys)
	if type(reagents) ~= "table" then
		return false
	end
	for i = 1, #reagents do
		local r = reagents[i]
		if type(r) == "table" then
			local key = ReagentKey(r)
			if key and keys[key] then
				return true
			end
			if TreeUses(r.children, keys) then
				return true
			end
		end
	end
	return false
end

--- True when the numbers of a row depend on one of the keys: its output item, any reagent of its tree and, recursively,
--- their sub-recipes. Keys are compared as they are: "i:<id>" is the plain item, a suffixed key is another price.
---@param row table|nil  a row of BuildRow
---@param keys table<string, boolean>  map "i:<id>" -> true
---@return boolean
function AdvisorModel.UsesItem(row, keys)
	if type(row) ~= "table" or type(keys) ~= "table" then
		return false
	end
	local out = OutputKey(row)
	if out and keys[out] then
		return true
	end
	return TreeUses(type(row.tree) == "table" and row.tree.reagents or nil, keys)
end

--- The keys of a list ({ "i:<id>", ... }) as the map UsesItem and RepriceRows read.
---@param list string[]|nil
---@return table<string, boolean>
function AdvisorModel.KeySet(list)
	local set = {}
	if type(list) == "table" then
		for i = 1, #list do
			if type(list[i]) == "string" then
				set[list[i]] = true
			end
		end
	end
	return set
end

-- The index behind UsesKey: key -> { [recipeID] = true } over the cached rows. Built on the first UsesKey call, then
-- kept in step with BuildRow (a recipe's old keys are removed when it is built again), so no tree is walked per key.
local usage = nil ---@type table<string, table<number, boolean>>|nil
local indexedKeys = {} ---@type table<number, string[]>

---@param index table<string, table<number, boolean>>
---@param recipeID number
local function Unindex(index, recipeID)
	local keys = indexedKeys[recipeID]
	if not keys then
		return
	end
	for i = 1, #keys do
		local set = index[keys[i]]
		if set then
			set[recipeID] = nil
			if next(set) == nil then
				index[keys[i]] = nil
			end
		end
	end
	indexedKeys[recipeID] = nil
end

---@param index table<string, table<number, boolean>>
---@param recipeID number
---@param row table
local function Index(index, recipeID, row)
	local set = {}
	local out = OutputKey(row)
	if out then
		set[out] = true
	end
	CollectKeys(type(row.tree) == "table" and row.tree.reagents or nil, set)
	local list = {}
	for key in pairs(set) do
		list[#list + 1] = key
		local recipes = index[key] or {}
		index[key] = recipes
		recipes[recipeID] = true
	end
	indexedKeys[recipeID] = list
end

---@return table<string, table<number, boolean>>
local function EnsureUsage()
	if not usage then
		usage = {}
		for recipeID, row in pairs(cachedRows) do
			Index(usage, recipeID, row)
		end
	end
	return usage
end

--- True when a cached row reads the key (a row built this session, the window's list or the queue). A table read: the
--- index is built once and kept by BuildRow, so PriceFeed can ask it for every item of a page.
---@param key string "i:<id>"
---@return boolean
function AdvisorModel.UsesKey(key)
	return EnsureUsage()[key] ~= nil
end

--- The recipes of `list` (rows) whose numbers depend on one of the keys, in the list's order. Nil entries are skipped.
---@param list table[]
---@param keys table<string, boolean>
---@return number[] recipeIDs
function AdvisorModel.RecipesUsing(list, keys)
	local out = {}
	if type(list) ~= "table" then
		return out
	end
	for i = 1, #list do
		local row = list[i]
		if type(row) == "table" and AdvisorModel.UsesItem(row, keys) then
			out[#out + 1] = row.recipeID
		end
	end
	return out
end

--- The recipe's own icon from C_TradeSkillUI.GetRecipeInfo, or nil when unavailable.
---@param recipeID number|nil
---@return number|string|nil
local function RecipeIcon(recipeID)
	local id = tonumber(recipeID)
	local ts = _G.C_TradeSkillUI
	if not id or id <= 0 or not ts or type(ts.GetRecipeInfo) ~= "function" then
		return nil
	end
	local ok, info = Agio.SafeCall("prof.advisor", "recipeIcon", ts.GetRecipeInfo, id)
	if ok and type(info) == "table" then
		local icon = tonumber(info.icon)
		if icon and icon > 0 then
			return icon
		end
		if type(info.icon) == "string" and info.icon ~= "" then
			return info.icon
		end
	end
	return nil
end

-- Builds the row of one recipe from a craft tree.
---@param recipeID number
---@param opts table|nil  price options (HubPrices.Prefs)
---@return table|nil
function AdvisorModel.BuildRow(recipeID, opts)
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not CP or type(CP.BuildCraftTree) ~= "function" then
		return nil
	end
	local cfg = {}
	for k, v in pairs(type(opts) == "table" and opts or AdvisorModel.PriceOptions()) do
		cfg[k] = v
	end
	cfg.maxDepth = MAX_TREE_DEPTH
	local tree = CP.BuildCraftTree(recipeID, cfg)
	if not tree then
		return nil
	end
	local outputItemID = tonumber(tree.outputItemID)
	local icon = (not outputItemID or outputItemID <= 0) and RecipeIcon(recipeID) or nil
	local row = {
		recipeID = recipeID,
		name = tree.name,
		outputItemID = tree.outputItemID,
		outputQty = tree.outputQty,
		icon = icon,
		cost = tree.craftCost or 0,
		sale = tree.outputValue or 0,
		saleChannel = tree.saleChannel,
		profit = tree.profit or 0,
		complete = tree.complete == true,
		perDay = AdvisorModel.Demand(tree.outputItemID),
		mktPct = AdvisorModel.MarketPct(tree.outputItemID),
		lines = AdvisorModel.Flatten(tree),
		tree = tree,
	}
	cachedRows[recipeID] = row
	if usage then
		Unindex(usage, recipeID)
		Index(usage, recipeID, row)
	end
	return row
end

--- Rebuilds, with BuildRow, the rows of `rows` whose numbers depend on one of the keys, and replaces them in place. A row
--- whose rebuild returns nil is kept as it was. Returns the number of rows rebuilt.
---@param rows table[]
---@param keys table<string, boolean>  map "i:<id>" -> true of the prices that moved
---@param opts table|nil  price options of the rows (the same as the build)
---@return number rebuilt
function AdvisorModel.RepriceRows(rows, keys, opts)
	local rebuilt = 0
	for i = 1, #rows do
		local row = rows[i]
		if AdvisorModel.UsesItem(row, keys) then
			local fresh = AdvisorModel.BuildRow(row.recipeID, opts)
			if fresh then
				rows[i] = fresh
				rebuilt = rebuilt + 1
			end
		end
	end
	return rebuilt
end

--- Bags count of one item for Max (materials in the player's bags only; never the Auction House or an NPC).
--- opts.bagCount(itemID) overrides the source (tests).
---@param itemID number
---@param opts table|nil
---@return number
local function BagCount(itemID, opts)
	if type(opts) == "table" and type(opts.bagCount) == "function" then
		return math.max(0, math.floor(tonumber(opts.bagCount(itemID)) or 0))
	end
	local Inv = Agio.Inventory
	if Inv and type(Inv.GetCount) == "function" then
		local ok, n = pcall(function()
			return Inv.GetCount("i:" .. tostring(itemID), { scope = "character", sources = { "bags" } })
		end)
		if ok and type(n) == "number" and n == n then
			return math.max(0, math.floor(n))
		end
	end
	return 0
end

local function CopyCounts(counts)
	local out = {}
	for id, n in pairs(counts) do
		out[id] = n
	end
	return out
end

-- Consumes one craft of a reagent list from a copy of the bag counts, crafting a sub-item from its children when the
-- bags do not hold enough of it. Returns the remaining counts or nil when the bags cannot pay for one craft.
local function ConsumeReagents(nodes, counts, depth)
	local trial = CopyCounts(counts)
	local function Take(list, d)
		if type(list) ~= "table" then
			return true
		end
		for i = 1, #list do
			local node = list[i]
			local id = tonumber(node.itemID)
			local qty = math.max(0, math.floor(tonumber(node.qty) or 0))
			if id and id > 0 and qty > 0 then
				local have = tonumber(trial[id]) or 0
				local use = math.min(have, qty)
				trial[id] = have - use
				local need = qty - use
				if need > 0 then
					local children = node.children
					local outQty = math.max(1, math.floor(tonumber(node.childOutputQty) or 1))
					if type(children) == "table" and #children > 0 and d < MAX_TREE_DEPTH + 2 then
						local guard = 0
						while need > 0 do
							guard = guard + 1
							if guard > 999 or not Take(children, d + 1) then
								return false
							end
							trial[id] = (tonumber(trial[id]) or 0) + outQty
							local used = math.min(trial[id], need)
							trial[id] = trial[id] - used
							need = need - used
						end
					else
						return false
					end
				end
			end
		end
		return true
	end
	if not Take(nodes, depth) then
		return nil
	end
	return trial
end

-- The craft tree of a recipe that has reagents, for the bag counts: opts.tree, else the cached row's tree, else the tree
-- CraftProfit builds, else its schematic. nil when none of them has a reagent list.
---@param recipeID number
---@param opts table
---@return table|nil
local function TreeWithReagents(recipeID, opts)
	local tree = opts.tree
	if type(tree) ~= "table" then
		local CP = Agio.MODULES and Agio.MODULES.CraftProfit
		local cached = AdvisorModel.GetCachedRow(recipeID)
		tree = cached and cached.tree or (CP and type(CP.BuildCraftTree) == "function" and CP.BuildCraftTree(recipeID, opts) or nil)
		if (type(tree) ~= "table" or type(tree.reagents) ~= "table" or #tree.reagents == 0)
			and CP and type(CP.ExtractSchematic) == "function" then
			local schematic = CP.ExtractSchematic(recipeID)
			if type(schematic) == "table" and type(schematic.reagents) == "table" and #schematic.reagents > 0 then
				tree = schematic
			end
		end
	end
	if type(tree) ~= "table" or type(tree.reagents) ~= "table" or #tree.reagents == 0 then
		return nil
	end
	return tree
end

--- Maximum crafts of a recipe that the materials currently in the player's bags can pay for (no buying). A sub-recipe
--- is crafted from its own reagents when the bags lack the sub-item. Returns 0 when the recipe has no reagents or the
--- bags hold none. opts: { tree = cached tree, bagCount = test override, ...price options }.
---@param recipeID number
---@param opts table|nil
---@return number
function AdvisorModel.MaxCrafts(recipeID, opts)
	opts = type(opts) == "table" and opts or {}
	local tree = TreeWithReagents(recipeID, opts)
	if not tree then
		return 0
	end
	local counts = {}
	local function Collect(nodes)
		for i = 1, #nodes do
			local node = nodes[i]
			local id = tonumber(node.itemID)
			if id and id > 0 and counts[id] == nil then
				counts[id] = BagCount(id, opts)
			end
			if type(node.children) == "table" then
				Collect(node.children)
			end
		end
	end
	Collect(tree.reagents)
	local n = 0
	while n < 999 do
		local nextCounts = ConsumeReagents(tree.reagents, counts, 1)
		if not nextCounts then
			break
		end
		counts = nextCounts
		n = n + 1
	end
	return n
end

--- Maximum crafts that the DIRECT reagents of a recipe in the player's bags can pay for, one craft at a time. Sub-recipes
--- are not counted: a sub-item missing from the bags is never crafted here (the client cannot craft it within one call).
--- The quantities of one item are summed over the reagent list. A reagent without a valid itemID or quantity is skipped, as
--- ConsumeReagents skips it; when none is valid the result is 0. Capped at 999. Returns 0 when there is no reagent list.
--- opts: as MaxCrafts (tree, bagCount).
---@param recipeID number
---@param opts table|nil
---@return number
function AdvisorModel.MaxCraftsDirect(recipeID, opts)
	opts = type(opts) == "table" and opts or {}
	local tree = TreeWithReagents(recipeID, opts)
	if not tree then
		return 0
	end
	local perCraft = {}
	for i = 1, #tree.reagents do
		local node = tree.reagents[i]
		local id = tonumber(node.itemID)
		local qty = math.max(0, math.floor(tonumber(node.qty) or 0))
		if id and id > 0 and qty > 0 then
			perCraft[id] = (perCraft[id] or 0) + qty
		end
	end
	local n = nil
	for id, qty in pairs(perCraft) do
		local crafts = math.floor(BagCount(id, opts) / qty)
		if n == nil or crafts < n then
			n = crafts
		end
	end
	if n == nil then
		return 0
	end
	return math.min(999, n)
end

--- A row built earlier in this session for the recipe, or nil.
---@param recipeID number
---@return table|nil
function AdvisorModel.GetCachedRow(recipeID)
	local id = tonumber(recipeID)
	return id and cachedRows[id] or nil
end

--- Forgets every row built so far and the usage index over them, so the next list is built from the client again. The QA
--- tester calls it at Teardown, after a test whose rows came from its own recipes.
function AdvisorModel.ForgetRows()
	cachedRows = {}
	usage = nil
	indexedKeys = {}
end

---@param source string|nil
---@return string source "AH"|"NPC"|"Craft"
---@return string sourceKey "ah"|"npc"|"craft"
local function MaterialSource(source)
	if source == "craft" then
		return "Craft", "craft"
	end
	if source == "vendor" or source == "npc" then
		return "NPC", "npc"
	end
	return "AH", "ah"
end

-- Aggregates the queue's craft trees into the material rows of the Materials section and the material list:
--   leaves = rows bought at the Auction House (AH), from an NPC vendor (NPC), with { id, itemID, name, source,
--            sourceKey, need, have, mail (bought, in the mailbox), buy, qty, n, unitCost, cost, key }
--   crafts = sub-recipes of the queue, with { id, itemID, name, source = "Craft", sourceKey = "craft", need, have,
--            buy, qty, n, cost = nil, key = "<itemID>|Craft" }
-- Bag stock is read once per itemID from the logged-in character's bags only (BagCount, reusing Agio.Inventory.GetCount;
-- unknown/nil counts as 0) and shared across the entire queue in queue order so a unit is never used twice. An
-- intermediate Craft already in bags reduces its own children (only the missing quantity is expanded). Leaf cost and
-- totalCost use buy only; qty/n keep need for callers that read the raw queue total. Queue entries are { recipeID, count };
-- getRow(recipeID) can return a row built earlier (with its tree); otherwise the tree is built with
-- CraftProfit.BuildCraftTree (live schematic first, then the generated PROF_DB when the profession is closed).
---@param queue table[]
---@param opts table|nil
---@param getRow (fun(recipeID: number): table|nil)|nil
---@return table { leaves, crafts, rows, totalCost, leavesCount }
function AdvisorModel.GetQueueMaterials(queue, opts, getRow)
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	local Names = Agio.MODULES and Agio.MODULES.HubNames
	local cfg = {}
	for k, v in pairs(type(opts) == "table" and opts or AdvisorModel.PriceOptions()) do
		cfg[k] = v
	end
	cfg.maxDepth = MAX_TREE_DEPTH
	local leavesByKey, leaves = {}, {}
	local craftsByID, crafts = {}, {}
	local stock = {}
	local totalCost = 0

	---@param id number
	---@return number
	local function RemainingStock(id)
		local n = stock[id]
		if n == nil then
			n = BagCount(id, cfg)
			stock[id] = n
		end
		return n
	end

	-- Units bought at the Auction House that wait in the mailbox: they cover what the bags do not (opts.mailCount in tests).
	local mailStock = {}
	---@param id number
	---@param missing number
	---@return number
	local function TakeFromMail(id, missing)
		if mailStock[id] == nil then
			local CQ = Agio.CraftQueue
			mailStock[id] = type(cfg.mailCount) == "function" and cfg.mailCount(id)
				or (CQ and type(CQ.GetBoughtInMail) == "function" and CQ.GetBoughtInMail(id)) or 0
		end
		local taken = math.min(mailStock[id], missing)
		mailStock[id] = mailStock[id] - taken
		return taken
	end

	local function ItemName(id, hint)
		if type(hint) == "string" and hint ~= "" and hint ~= "?"
			and not (Names and type(Names.IsPlaceholder) == "function" and Names.IsPlaceholder(hint)) then
			return hint
		end
		if Names and type(Names.Name) == "function" then
			return Names.Name(id)
		end
		return "?"
	end

	local function Walk(list, mult)
		if type(list) ~= "table" then
			return
		end
		for i = 1, #list do
			local node = list[i]
			if type(node) == "table" then
				local id = tonumber(node.itemID) or tonumber(node.id)
				if id and id > 0 then
					local qty = math.max(1, math.floor(tonumber(node.qty) or tonumber(node.n) or 1))
					local totalQty = qty * mult
					local available = RemainingStock(id)
					local used = math.min(available, totalQty)
					stock[id] = available - used
					local mailed = TakeFromMail(id, totalQty - used)
					local missing = totalQty - used - mailed
					local source, sourceKey = MaterialSource(node.bestSource or node.costSource or node.source)
					if source == "Craft" then
						local craft = craftsByID[id]
						if not craft then
							craft = {
								id = id,
								itemID = id,
								name = ItemName(id, node.name),
								source = "Craft",
								src = "Craft",
								sourceKey = "craft",
								need = 0,
								have = 0,
								buy = 0,
								qty = 0,
								n = 0,
								cost = nil,
								key = tostring(id) .. "|Craft",
							}
							craftsByID[id] = craft
							crafts[#crafts + 1] = craft
						end
						craft.need = craft.need + totalQty
						craft.have = craft.have + used
						craft.mail = (craft.mail or 0) + mailed
						craft.buy = craft.buy + missing
						craft.qty = craft.need
						craft.n = craft.need
						if missing > 0 and type(node.children) == "table" and #node.children > 0 then
							Walk(node.children, missing)
						end
					else
						local key = tostring(id) .. "|" .. source
						local leaf = leavesByKey[key]
						local unit = tonumber(node.unitCost)
						if not unit then
							local total = tonumber(node.totalCost)
							unit = total and qty > 0 and (total / qty) or 0
						end
						if not leaf then
							leaf = {
								id = id,
								itemID = id,
								name = ItemName(id, node.name),
								source = source,
								src = source,
								sourceKey = sourceKey,
								need = 0,
								have = 0,
								buy = 0,
								qty = 0,
								n = 0,
								unitCost = unit,
								cost = 0,
								key = key,
							}
							leavesByKey[key] = leaf
							leaves[#leaves + 1] = leaf
						end
						leaf.unitCost = leaf.unitCost > 0 and leaf.unitCost or unit
						leaf.need = leaf.need + totalQty
						leaf.have = leaf.have + used
						leaf.mail = (leaf.mail or 0) + mailed
						leaf.buy = leaf.buy + missing
						leaf.qty = leaf.need
						leaf.n = leaf.need
						leaf.cost = math.floor(leaf.unitCost * leaf.buy + 0.5)
					end
				end
			end
		end
	end

	local entries = type(queue) == "table" and queue or {}
	for i = 1, #entries do
		local entry = entries[i]
		local recipeID = tonumber(entry and entry.recipeID)
		local count = math.max(1, math.floor(tonumber(entry and entry.count) or 1))
		if recipeID and recipeID > 0 then
			local row = type(getRow) == "function" and getRow(recipeID) or nil
			local tree = row and row.tree or nil
			if not tree and CP and type(CP.BuildCraftTree) == "function" then
				local ok, built = Agio.SafeCall("prof.materials", "tree", CP.BuildCraftTree, recipeID, cfg)
				if ok and type(built) == "table" then
					tree = built
				end
			end
			if type(tree) == "table" then
				Walk(tree.reagents, count)
			end
		end
	end

	table.sort(leaves, function(a, b)
		if a.cost ~= b.cost then
			return a.cost > b.cost
		end
		if a.id ~= b.id then
			return a.id < b.id
		end
		return a.source < b.source
	end)
	table.sort(crafts, function(a, b)
		return a.id < b.id
	end)
	for i = 1, #leaves do
		totalCost = totalCost + (leaves[i].cost or 0)
	end
	local rows = {}
	for i = 1, #leaves do
		rows[#rows + 1] = leaves[i]
	end
	for i = 1, #crafts do
		rows[#rows + 1] = crafts[i]
	end
	return {
		leaves = leaves,
		crafts = crafts,
		rows = rows,
		totalCost = totalCost,
		leavesCount = #leaves,
	}
end

-- Most profitable first; recipes without a full price go last, by name.
---@param rows table[]
function AdvisorModel.SortRows(rows)
	table.sort(rows, function(a, b)
		if a.complete ~= b.complete then
			return a.complete
		end
		if a.complete and a.profit ~= b.profit then
			return a.profit > b.profit
		end
		return tostring(a.name or ""):lower() < tostring(b.name or ""):lower()
	end)
end

--- Runs the profession windows' login prewarm through Agio.Prewarm (one step per frame, out of combat, the same runner as
--- the Auction House) and logs its start, end and duration as prof.prewarm.
---@param steps table[]  { name = "...", run = function(done) ... done() end }
function AdvisorModel.RunPrewarm(steps)
	if not Agio.Prewarm or type(Agio.Prewarm.Run) ~= "function" then
		return false
	end
	local started = (_G.GetTime and _G.GetTime()) or 0
	Agio.Log("info", "prof.prewarm", "start", "Profession windows prewarm started", { steps = #steps })
	Agio.Prewarm.Run(steps, function()
		Agio.Log("info", "prof.prewarm", "end", "Profession windows prewarm finished", {
			steps = #steps,
			durationSec = ((_G.GetTime and _G.GetTime()) or 0) - started,
		})
	end)
	return true
end

-- The recipe that stays expanded after a click on its row: a click on the expanded recipe collapses it (nil), any
-- other click expands the clicked one.
---@param expanded number|nil the recipe expanded now
---@param recipeID number the recipe of the clicked row
---@return number|nil the recipe expanded after the click
function AdvisorModel.ToggleExpanded(expanded, recipeID)
	if expanded == recipeID then
		return nil
	end
	return recipeID
end

-- The manual Auction House cut of the Professions configuration page: 0 is Auto (the cut of the house that is open).
---@return number percent
function AdvisorModel.ManualCutPct()
	return tonumber(Config("profHubAHFeePct", 0)) or 0
end

-- GetProfessions answers up to seven positions and their meaning depends on the client: in WoW: Forever the third is First Aid,
-- in others it is Archaeology. Every position is read, and archaeology (no recipe list) is left out by its skill line.
local PROFESSION_SLOTS = 7
local ARCHAEOLOGY = 794

--- The spell that opens a profession's window: the first one of its spell book section, as the tabs of the game's window read
--- it. nil when casting it opens no recipe list (fishing would fish).
---@param offset any the profession's spell offset (GetProfessionInfo)
---@return number|nil spellID
local function ProfessionSpell(offset)
	local book, ts = _G.C_SpellBook, _G.C_TradeSkillUI
	if type(offset) ~= "number" or type(book) ~= "table" or type(book.GetSpellBookItemInfo) ~= "function" then
		return nil
	end
	local bank = _G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player or 0
	local ok, info = Agio.SafeCall("prof.advisor", "professionSpell", book.GetSpellBookItemInfo, offset + 1, bank)
	local spellID = ok and type(info) == "table" and tonumber(info.spellID) or nil
	if not spellID or type(ts) ~= "table" or type(ts.CanTradeSkillShowCraftingUI) ~= "function" then
		return nil
	end
	local okShow, shows = Agio.SafeCall("prof.advisor", "professionShows", ts.CanTradeSkillShowCraftingUI, spellID)
	return okShow and shows == true and spellID or nil
end

--- The professions of the character that have recipes: the client's profession list (GetProfessions and
--- GetProfessionInfo). Each entry is { id = skill line, label = name, icon, spellID }; empty when the client has no profession API.
---@return table[] professions
function AdvisorModel.CraftProfessions()
	local getList, getInfo = _G.GetProfessions, _G.GetProfessionInfo
	if type(getList) ~= "function" or type(getInfo) ~= "function" then
		return {}
	end
	local ok, slots = Agio.SafeCall("prof.advisor", "professionList", function()
		return { getList() }
	end)
	if not ok or type(slots) ~= "table" then
		return {}
	end
	local out = {}
	for slot = 1, PROFESSION_SLOTS do
		local index = slots[slot]
		if type(index) == "number" then
			local okInfo, info = Agio.SafeCall("prof.advisor", "professionInfo", function()
				return { getInfo(index) }
			end)
			local name, skillLine = okInfo and type(info) == "table" and info[1], okInfo and type(info) == "table" and info[7]
			if type(name) == "string" and name ~= "" and type(skillLine) == "number" and skillLine ~= ARCHAEOLOGY then
				out[#out + 1] = { id = skillLine, label = name, icon = info[2], spellID = ProfessionSpell(info[6]) }
			end
		end
	end
	return out
end

-- Unknown recipes ("Recetas que faltan"): the recipes of the open profession the character has not learned and that a tradeable
-- item teaches (the ones sold on the Auction House; a trainer's or bound recipe is never listed). One row per recipe with
-- its skill, the client's source text, the recipe's icon, the crafted item (for the tooltip; enchants have none), and the
-- teaching item (RecipeItems: the cheapest one with a known price, else the lowest id) with its price (nil when unknown). There is no
-- craft tree here: the gain and the payback are not shown. The list is built in slices of a time budget
-- (StartUnknownBuild, then StepUnknownBuild once per frame), so a profession with many recipes never freezes the game. The
-- result is kept while the profession, the character and its unlearned recipes are unchanged; a live price reprices only the
-- rows whose teaching item moved.

-- Milliseconds one slice of a build may run (the frame's budget; the same figure as the Auction House's merge).
local UNKNOWN_SLICE_MS = 4

-- The result of the last complete build: { sig = string, rows = table[] }. Nil until a build completes.
local unknownCache = nil

-- Lower-case letters of the Spanish and English alphabets, by the second byte of their two-byte UTF-8 form (first byte C3).
local ACCENT_FOLD = {
	["\161"] = "a", ["\160"] = "a", ["\129"] = "a", ["\169"] = "e", ["\168"] = "e", ["\137"] = "e",
	["\173"] = "i", ["\172"] = "i", ["\141"] = "i", ["\179"] = "o", ["\178"] = "o", ["\147"] = "o",
	["\186"] = "u", ["\185"] = "u", ["\188"] = "u", ["\154"] = "u", ["\156"] = "u", ["\177"] = "n",
	["\145"] = "n", ["\167"] = "c", ["\135"] = "c",
}

local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

--- The name as the unknown list sorts it: without accents and in lower case, so "Ácido" and "acido" compare alike.
---@param name string|nil
---@return string
function AdvisorModel.FoldName(name)
	local text = type(name) == "string" and name or ""
	return (text:gsub("\195([\128-\191])", ACCENT_FOLD):lower())
end

-- The teaching items of a recipe, as a list of item ids (ascending); empty when no tradeable item teaches it.
---@param recipeID number
---@return number[]
local function TeachingItemsOf(recipeID)
	local byRecipe = Agio.RecipeItems and Agio.RecipeItems.BY_SPELL
	local value = byRecipe and byRecipe[recipeID]
	if type(value) == "number" then
		return { value }
	end
	if type(value) == "table" then
		return value
	end
	return {}
end

---@param itemID number
---@return number|nil price the reference price of the item, nil when unknown
local function PriceOf(itemID)
	if not (Agio.PriceEngine and type(Agio.PriceEngine.GetReference) == "function") then
		return nil
	end
	local price = Agio.PriceEngine.GetReference("i:" .. tostring(itemID))
	if type(price) == "number" and price > 0 then
		return price
	end
	return nil
end

--- The teaching item to price and search: the cheapest one with a known price, else the lowest id (nothing is priced yet).
---@param items number[]
---@return number|nil itemID
---@return number|nil price
local function PriceTeaching(items)
	local bestID, bestPrice = nil, nil
	for i = 1, #items do
		local price = PriceOf(items[i])
		if price and (bestPrice == nil or price < bestPrice) then
			bestID, bestPrice = items[i], price
		end
	end
	if bestID then
		return bestID, bestPrice
	end
	return items[1], nil
end

---@param recipeID number
---@param ts table C_TradeSkillUI
---@return string|nil text the client's source text of the recipe
local function SourceTextOf(recipeID, ts)
	if type(ts.GetRecipeSourceText) ~= "function" then
		return nil
	end
	local ok, text = Agio.SafeCall("prof.advisor", "unknownSourceText", ts.GetRecipeSourceText, recipeID)
	if ok and type(text) == "string" and text ~= "" then
		return text
	end
	return nil
end

--- The item a recipe crafts (its schematic's output). Enchants craft nothing: nil.
---@param recipeID number
---@param ts table C_TradeSkillUI
---@return number|nil itemID
local function CraftedItemOf(recipeID, ts)
	if type(ts.GetRecipeSchematic) ~= "function" then
		return nil
	end
	local ok, schematic = Agio.SafeCall("prof.advisor", "unknownSchematic", ts.GetRecipeSchematic, recipeID, false)
	if ok and type(schematic) == "table" then
		local id = tonumber(schematic.outputItemID)
		if id and id > 0 then
			return id
		end
	end
	return nil
end

---@param recipeID number a recipe with at least one teaching item (the scan skips the others)
---@param info table the client's RecipeInfo of the recipe
---@param ts table C_TradeSkillUI
---@return table row
local function NewRow(recipeID, info, ts)
	local items = TeachingItemsOf(recipeID)
	local itemID, price = PriceTeaching(items)
	local hyperlink = info.hyperlink
	return {
		recipeID = recipeID,
		name = info.name or ("#" .. tostring(recipeID)),
		skill = tonumber(info.learnedSkill or info.requiredSkill or info.minSkill) or 0,
		source = SourceTextOf(recipeID, ts),
		icon = tonumber(info.icon),
		hyperlink = (type(hyperlink) == "string" and hyperlink ~= "") and hyperlink or nil,
		craftedItemID = CraftedItemOf(recipeID, ts),
		items = items,
		recipeItemID = itemID,
		recipePrice = price,
	}
end

--- Sorts the unknown rows: the known skill first, the lowest skill first, then the name (folded); the recipes whose skill is
--- unknown (0) come last.
---@param rows table[]
function AdvisorModel.SortUnknownRows(rows)
	table.sort(rows, function(a, b)
		local sa, sb = a.skill or 0, b.skill or 0
		local unknownA, unknownB = sa <= 0, sb <= 0
		if unknownA ~= unknownB then
			return not unknownA
		end
		if sa ~= sb then
			return sa < sb
		end
		local na, nb = AdvisorModel.FoldName(a.name), AdvisorModel.FoldName(b.name)
		if na ~= nb then
			return na < nb
		end
		return (a.recipeID or 0) < (b.recipeID or 0)
	end)
end

--- Reprices the unknown rows whose teaching items moved: the rows that read one of the keys (map "i:<id>" -> true), or every
--- row when keys is nil. Only those rows read their prices again. Returns the number of rows repriced.
---@param rows table[]
---@param keys table<string, boolean>|nil
---@return number repriced
function AdvisorModel.RepriceUnknownRows(rows, keys)
	local repriced = 0
	for i = 1, #rows do
		local row = rows[i]
		local items = row.items or {}
		local hit = true
		if keys then
			hit = false
			for j = 1, #items do
				if keys["i:" .. tostring(items[j])] then
					hit = true
					break
				end
			end
		end
		if hit then
			row.recipeItemID, row.recipePrice = PriceTeaching(items)
			repriced = repriced + 1
		end
	end
	return repriced
end

---@return string name of the character: "Name-Realm", or "" outside the client
local function CharacterKey()
	local name = type(_G.UnitName) == "function" and _G.UnitName("player") or ""
	local realm = type(_G.GetRealmName) == "function" and _G.GetRealmName() or ""
	return tostring(name or "") .. "-" .. tostring(realm or "")
end

---@return string name of the open profession, "" when none
local function OpenProfessionName(ts)
	if type(ts.GetBaseProfessionInfo) ~= "function" then
		return ""
	end
	local ok, info = Agio.SafeCall("prof.advisor", "unknownProfession", ts.GetBaseProfessionInfo)
	if ok and type(info) == "table" and type(info.professionName) == "string" then
		return info.professionName
	end
	return ""
end

--- Starts the unknown list of the open profession. The job runs in three phases, each advanced by StepUnknownBuild in slices
--- of a time budget: "scan" reads the info of every recipe of the profession (no craft or source call yet); when the
--- character, the profession and its unlearned recipes match the last complete build, the job goes to "price" (the cached rows
--- are priced again, with no client call), otherwise to "rows" (the rows are built from the client). Opts (tests): now (a
--- clock in milliseconds), budgetMs.
---@param opts table|nil
---@return table job
function AdvisorModel.StartUnknownBuild(opts)
	local ts = _G.C_TradeSkillUI or {}
	local ids = {}
	if type(ts.GetAllRecipeIDs) == "function" then
		local ok, list = Agio.SafeCall("prof.advisor", "unknownAllRecipes", ts.GetAllRecipeIDs)
		if ok and type(list) == "table" then
			for i = 1, #list do
				local id = tonumber(list[i])
				if id and id > 0 then
					ids[#ids + 1] = id
				end
			end
		end
	end
	local o = type(opts) == "table" and opts or {}
	local now = o.now or NowMs
	return {
		ts = ts,
		ids = ids,
		phase = "scan",
		pos = 0,
		state = "running",
		head = { CharacterKey(), OpenProfessionName(ts) },
		unlearned = {},
		infoOf = {},
		rows = {},
		now = now,
		startedAt = now(),
		budgetMs = tonumber(o.budgetMs) or UNKNOWN_SLICE_MS,
		slices = 0,
		maxSliceMs = 0,
	}
end

-- One unit of work of a build: a recipe of the scan, a row of the rows or a row of the price phase. Moves the job on when its
-- phase has no work left.
---@param job table
local function BuildStep(job)
	if job.phase == "scan" then
		if job.pos >= #job.ids then
			local sig = table.concat(job.head, "|") .. "|" .. table.concat(job.unlearned, ",")
			job.signature = sig
			if unknownCache and unknownCache.sig == sig then
				job.rows = unknownCache.rows
				job.phase, job.pos = "price", 0
			else
				job.phase, job.pos = "rows", 0
			end
			return
		end
		job.pos = job.pos + 1
		local id = job.ids[job.pos]
		-- A recipe no tradeable item teaches (a trainer's or a bound one) is never listed: it is skipped before the client is asked.
		if #TeachingItemsOf(id) > 0 and type(job.ts.GetRecipeInfo) == "function" then
			local ok, info = Agio.SafeCall("prof.advisor", "unknownRecipeInfo", job.ts.GetRecipeInfo, id)
			if ok and type(info) == "table" and info.learned == false then
				job.unlearned[#job.unlearned + 1] = id
				job.infoOf[id] = info
			end
		end
	elseif job.phase == "rows" then
		if job.pos >= #job.unlearned then
			AdvisorModel.SortUnknownRows(job.rows)
			unknownCache = { sig = job.signature, rows = job.rows }
			job.phase = "done"
			return
		end
		job.pos = job.pos + 1
		local id = job.unlearned[job.pos]
		job.rows[#job.rows + 1] = NewRow(id, job.infoOf[id], job.ts)
	elseif job.phase == "price" then
		if job.pos >= #job.rows then
			AdvisorModel.SortUnknownRows(job.rows)
			job.phase = "done"
			return
		end
		job.pos = job.pos + 1
		AdvisorModel.RepriceUnknownRows({ job.rows[job.pos] }, nil)
	end
end

--- Advances a build: one slice runs until the budget (milliseconds) is spent, then yields to the next frame.
--- Returns the state: "running" (call again later), "done" (job.rows holds the sorted list) or "cancelled".
---@param job table
---@param budgetMs number|nil the slice budget; the job's own when nil
---@return string state
function AdvisorModel.StepUnknownBuild(job, budgetMs)
	if job.state ~= "running" then
		return job.state
	end
	local budget = tonumber(budgetMs) or job.budgetMs
	local t0 = job.now()
	job.slices = job.slices + 1
	while job.phase ~= "done" do
		BuildStep(job)
		if job.phase == "done" then
			job.state = "done"
			break
		end
		if job.now() - t0 >= budget then
			break
		end
	end
	local spent = job.now() - t0
	if spent > job.maxSliceMs then
		job.maxSliceMs = spent
	end
	return job.state
end

--- Cancels a build: its partial rows are dropped and the last complete build stays as it was.
---@param job table|nil
---@return boolean cancelled
function AdvisorModel.CancelUnknownBuild(job)
	if job and job.state == "running" then
		job.state = "cancelled"
		job.rows = {}
	end
	return job ~= nil and job.state == "cancelled"
end

--- Forgets the last complete build (the next list reads the client again). Called when the session is forgotten.
function AdvisorModel.ForgetUnknown()
	unknownCache = nil
end

---@param rows table[]|nil
---@param query string|nil the search text: the name or the source of a recipe matches it (Agio.ItemMatch: `;`
---  separates terms, case and accents ignored). The rows are the open profession's only, so no other recipe can match.
---@return table[]
function AdvisorModel.FilterUnknownRows(rows, query)
	if type(rows) ~= "table" then
		return {}
	end
	local matcher = Agio.ItemMatch
	local useWide = matcher.ParseWide ~= nil and matcher.MatchesWide ~= nil
	local parts = useWide and matcher.ParseWide(query) or matcher.Parse(query)
	local out = {}
	local function RunPass(allowFuzzy)
		for i = 1, #rows do
			local r = rows[i]
			local matchQ
			if useWide then
				matchQ = matcher.MatchesWide(r.name, parts, allowFuzzy) or matcher.MatchesWide(r.source, parts, allowFuzzy)
			else
				matchQ = matcher.Matches(r.name, parts) or matcher.Matches(r.source, parts)
			end
			if matchQ then
				out[#out + 1] = r
			end
		end
	end
	RunPass(false)
	if #out == 0 and useWide and parts.hasFuzzy then
		RunPass(true)
	end
	return out
end

return AdvisorModel
