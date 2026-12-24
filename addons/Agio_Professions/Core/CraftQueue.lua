-- Craft queue, checked materials and Craft Next for Agio_Professions (SPEC D9, D23, #105).
-- The queue lives per character in Agio.db.profQueue[<character key>] as a list of { recipeID = number, count = number }
-- in queue order; the material list ticks live per character in Agio.db.profMatChecked[<character key>] keyed by
-- "<itemID>|<source>" (source AH, NPC or Craft). Craft Next reads the client's C_TradeSkillUI.GetRecipeRequirements and
-- PROFESSIONS_REQUIRED_TOOLS for the missing-tool toast, then calls C_TradeSkillUI.CraftRecipe(recipeID, 1) once per
-- player click (the owner's exception in AGENTS.md). The queue entry leaves only when the client confirms the craft:
-- TRADE_SKILL_ITEM_CRAFTED_RESULT calls CraftQueue.ConfirmCraft, which takes one off for the oldest craft sent by Craft
-- Next. Every mutation notifies PROFESSIONS_QUEUE_CHANGED so the MaterialList and the tabs follow live. Without a current
-- character key nothing is written: the write is refused and logged.
local Agio = _G.Agio or {}
_G.Agio = Agio

local CraftQueue = {}
Agio.CraftQueue = CraftQueue

CraftQueue.CHANGED_EVENT = "PROFESSIONS_QUEUE_CHANGED"
CraftQueue.CRAFT_RESULT_EVENT = "TRADE_SKILL_ITEM_CRAFTED_RESULT"

local LOG = "prof.craftnext"

-- The most crafts one recipe holds in the queue, whatever the materials in the bags are: the queue plans the materials to
-- buy, so it never waits for them. Add, SetCount and a saved queue are all held to it (the queue cell's Max is the bags'
-- count, which is never above it).
CraftQueue.MAX_COUNT = 999

-- Crafts Craft Next has sent and the client has not confirmed yet, oldest first: { recipeID = number }.
local pendingCrafts = {}

---@return number|nil
local function Clock()
	return type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or nil
end

---@param started number|nil
---@return number|nil
local function Duration(started)
	if not started then
		return nil
	end
	return _G.debugprofilestop() - started
end

---@return string|nil key nil when there is no current character (nothing is guessed)
local function CharacterKey()
	local chars = Agio.Characters
	if chars and type(chars.GetCurrentKey) == "function" then
		local key = chars.GetCurrentKey()
		if type(key) == "string" and key ~= "" then
			return key
		end
	end
	return nil
end

---@param op string the write that is about to happen
---@return string|nil key nil (and a warning is logged) when the write has no character to go to
local function WritableKey(op)
	local key = CharacterKey()
	if not key then
		Agio.Log("warn", LOG, "no_character", "No current character: the craft queue write is refused", { op = op })
	end
	return key
end

---@param reason string
---@param recipeID number|nil
local function Changed(reason, recipeID)
	if Agio.Events and type(Agio.Events.Emit) == "function" then
		Agio.Events.Emit(CraftQueue.CHANGED_EVENT, { reason = reason, recipeID = recipeID })
	end
end

--- The queue of the current character. Without a character it is a detached empty list: reads see nothing and
--- every write checks WritableKey first, so nothing is stored under a guessed key. A saved count above MAX_COUNT is
--- brought down to it when the queue is read.
---@return table[]
function CraftQueue.GetQueue()
	local db = Agio.db
	if type(db) ~= "table" then
		return {}
	end
	local key = CharacterKey()
	if not key then
		return {}
	end
	if type(db.profQueue) ~= "table" then
		db.profQueue = {}
	end
	if type(db.profQueue[key]) ~= "table" then
		db.profQueue[key] = {}
	end
	local queue = db.profQueue[key]
	for i = 1, #queue do
		if (tonumber(queue[i].count) or 0) > CraftQueue.MAX_COUNT then
			queue[i].count = CraftQueue.MAX_COUNT
		end
	end
	return queue
end

--- The next recipe of the queue, nil when the queue is empty.
---@return table|nil
function CraftQueue.GetNext()
	local queue = CraftQueue.GetQueue()
	return queue[1]
end

--- Number of recipes in the queue (entries with count > 0).
---@return number
function CraftQueue.RecipeCount()
	local n = 0
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		if (tonumber(queue[i].count) or 0) > 0 then
			n = n + 1
		end
	end
	return n
end

--- Number of crafts left in the queue (sum of the counts).
---@return number
function CraftQueue.TotalCount()
	local n = 0
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		n = n + (tonumber(queue[i].count) or 0)
	end
	return n
end

--- Adds `count` items of a recipe to the queue, keeping one entry per recipe in first-added order. The count of a recipe
--- never goes above MAX_COUNT.
---@param recipeID number
---@param count number|nil defaults to 1
---@return table|nil entry (nil when the recipe id is invalid, there is no saved store or no current character)
function CraftQueue.Add(recipeID, count)
	local id = tonumber(recipeID)
	local n = math.floor(tonumber(count) or 1)
	if not id or id <= 0 or n <= 0 then
		return nil
	end
	if type(Agio.db) ~= "table" or not WritableKey("add") then
		return nil
	end
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == id then
			entry.count = math.min(CraftQueue.MAX_COUNT, (tonumber(entry.count) or 0) + n)
			Changed("add", id)
			return entry
		end
	end
	local entry = { recipeID = id, count = math.min(CraftQueue.MAX_COUNT, n) }
	queue[#queue + 1] = entry
	Changed("add", id)
	return entry
end

--- Takes `count` items of a recipe off the queue (the entry leaves when its count reaches 0).
---@param recipeID number
---@param count number|nil defaults to 1
---@return boolean changed
function CraftQueue.Remove(recipeID, count)
	local id = tonumber(recipeID)
	local n = math.max(1, math.floor(tonumber(count) or 1))
	if not id then
		return false
	end
	if type(Agio.db) ~= "table" or not WritableKey("remove") then
		return false
	end
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == id then
			entry.count = (tonumber(entry.count) or 0) - n
			if entry.count <= 0 then
				table.remove(queue, i)
			end
			Changed("remove", id)
			return true
		end
	end
	return false
end

--- Sets the count of one recipe (the queue cell's typed number or Max): removes the entry at 0 and adds it at the end
--- when it was not queued. The count is held to MAX_COUNT. Returns true when the queue changed.
---@param recipeID number
---@param count number
---@return boolean changed
function CraftQueue.SetCount(recipeID, count)
	local id = tonumber(recipeID)
	local n = math.min(CraftQueue.MAX_COUNT, math.floor(tonumber(count) or 0))
	if not id or id <= 0 or n < 0 then
		return false
	end
	if type(Agio.db) ~= "table" or not WritableKey("set_count") then
		return false
	end
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == id then
			if (tonumber(entry.count) or 0) == n then
				return false
			end
			if n <= 0 then
				table.remove(queue, i)
			else
				entry.count = n
			end
			Changed("set", id)
			return true
		end
	end
	if n <= 0 then
		return false
	end
	queue[#queue + 1] = { recipeID = id, count = n }
	Changed("set", id)
	return true
end

--- Empties the queue of the current character.
---@return number removed how many entries were in the queue
function CraftQueue.Clear()
	if type(Agio.db) ~= "table" or not WritableKey("clear") then
		return 0
	end
	local queue = CraftQueue.GetQueue()
	local removed = #queue
	for i = #queue, 1, -1 do
		queue[i] = nil
	end
	if removed > 0 then
		Changed("clear", nil)
	end
	return removed
end

--- The checked (bought) material rows of the current character, keyed by "<itemID>|<source>". Without a character it
--- is a detached empty table (every write checks WritableKey first).
---@return table<string, boolean>
function CraftQueue.GetChecked()
	local db = Agio.db
	if type(db) ~= "table" then
		return {}
	end
	local key = CharacterKey()
	if not key then
		return {}
	end
	if type(db.profMatChecked) ~= "table" then
		db.profMatChecked = {}
	end
	if type(db.profMatChecked[key]) ~= "table" then
		db.profMatChecked[key] = {}
	end
	return db.profMatChecked[key]
end

---@param rowKey string
---@return boolean
function CraftQueue.IsMaterialChecked(rowKey)
	if type(rowKey) ~= "string" then
		return false
	end
	return CraftQueue.GetChecked()[rowKey] == true
end

--- Marks or unmarks a material row as bought. Only checked rows are saved. Returns false when the row was not written.
---@param rowKey string
---@param checked boolean
---@return boolean checked
function CraftQueue.SetMaterialChecked(rowKey, checked)
	if type(rowKey) ~= "string" or rowKey == "" or type(Agio.db) ~= "table" or not WritableKey("checked") then
		return false
	end
	local checkedRows = CraftQueue.GetChecked()
	local on = checked == true
	if on then
		checkedRows[rowKey] = true
	else
		checkedRows[rowKey] = nil
	end
	Changed("checked", nil)
	return on
end

--- Display name of a queued recipe: the live schematic, then the shared recipe-name resolver, then its id.
---@param recipeID number
---@return string
local function RecipeDisplayName(recipeID)
	local cp = Agio.MODULES and Agio.MODULES.CraftProfit
	if cp and type(cp.ExtractSchematic) == "function" and Agio.SafeCall then
		local ok, sch = Agio.SafeCall("prof.craftnext", "recipe.name", cp.ExtractSchematic, recipeID)
		if ok and type(sch) == "table" and type(sch.name) == "string" and sch.name ~= "" and sch.name ~= "?" then
			return sch.name
		end
	end
	local names = Agio.MODULES and Agio.MODULES.HubNames
	if names and type(names.RecipeName) == "function" and Agio.SafeCall then
		local ok, name = Agio.SafeCall("prof.craftnext", "recipe.hubname", names.RecipeName, recipeID)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	return tostring(recipeID)
end

---@param key string
---@param ... any
---@return string|nil
local function Text(key, ...)
	if Agio.Strings and type(Agio.Strings.T) == "function" then
		return Agio.Strings.T("prof", key, ...)
	end
	return nil
end

--- Forgets the crafts Craft Next has sent and not seen confirmed (tests).
function CraftQueue.ResetPendingForTests()
	for i = #pendingCrafts, 1, -1 do
		pendingCrafts[i] = nil
	end
end

--- The client confirmed a craft (TRADE_SKILL_ITEM_CRAFTED_RESULT): takes one off the recipe of the oldest craft that
--- Craft Next sent. A craft made by hand has nothing pending here and changes nothing.
---@return boolean removedOne true when one item was taken off the queue
function CraftQueue.ConfirmCraft()
	local sent = table.remove(pendingCrafts, 1)
	if not sent then
		return false
	end
	local started = Clock()
	if not WritableKey("confirm") then
		return false
	end
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == sent.recipeID then
			entry.count = (tonumber(entry.count) or 0) - 1
			if entry.count <= 0 then
				table.remove(queue, i)
			end
			Changed("craft", sent.recipeID)
			Agio.Log("info", LOG, "confirmed", "Craft result confirmed: one left the queue", {
				recipeID = sent.recipeID,
				pending = #pendingCrafts,
			}, Duration(started))
			return true
		end
	end
	Agio.Log("warn", LOG, "confirm.not_queued", "Craft result for a recipe that is no longer in the queue", {
		recipeID = sent.recipeID,
	}, Duration(started))
	return false
end

--- Sends one item of the first recipe of `queue` to the client, when the recipe's tools are met. The queue entry is not
--- changed here: it leaves when ConfirmCraft sees the client's craft result. Returns true when the craft was sent, or
--- false and a reason: "empty", "invalid", "no_character", "missing_tools", "no_api" or "send_failed".
---@param queue table[]
---@return boolean, string|nil
function CraftQueue.CraftNext(queue)
	local started = Clock()
	if type(queue) ~= "table" or #queue == 0 then
		return false, "empty"
	end
	local head = queue[1]
	local recipeID = head and head.recipeID
	if type(recipeID) ~= "number" or recipeID <= 0 then
		Agio.Log("warn", LOG, "invalid", "The first queue entry has no recipe id", { recipeID = tostring(recipeID) })
		return false, "invalid"
	end
	if not CharacterKey() then
		Agio.Log("warn", LOG, "no_character", "Craft Next refused: no current character", { recipeID = recipeID })
		return false, "no_character"
	end
	Agio.Log("info", LOG, "start", "Craft Next requested", { recipeID = recipeID, count = head.count or 1 })

	local ts = _G.C_TradeSkillUI
	if ts and type(ts.GetRecipeRequirements) == "function" then
		local reqs = ts.GetRecipeRequirements(recipeID)
		if type(reqs) == "table" then
			local missing = {}
			for i = 1, #reqs do
				local r = reqs[i]
				if type(r) == "table" and r.met == false and type(r.name) == "string" and r.name ~= "" then
					missing[#missing + 1] = r.name
				end
			end
			if #missing > 0 then
				local tpl = _G.PROFESSIONS_REQUIRED_TOOLS
				if type(tpl) == "string" and tpl ~= "" then
					local msg = string.format(tpl, table.concat(missing, ", "))
					if Agio.Kit and Agio.Kit.Notify then
						Agio.Kit.Notify(msg, "warn")
					end
				else
					Agio.Log("warn", LOG, "no_tools_template", "The client has no PROFESSIONS_REQUIRED_TOOLS text", {
						recipeID = recipeID,
						missing = #missing,
					})
				end
				Agio.Log("info", LOG, "end", "Craft Next blocked by missing tools", {
					recipeID = recipeID,
					missing = #missing,
				}, Duration(started))
				return false, "missing_tools"
			end
		end
	end

	if ts and type(ts.CraftRecipe) == "function" then
		local sent = Agio.SafeCall(LOG, "craft.send", ts.CraftRecipe, recipeID, 1)
		if not sent then
			Agio.Log("error", LOG, "end", "Craft Next not sent: the client refused the craft call", {
				recipeID = recipeID,
			}, Duration(started))
			return false, "send_failed"
		end
		pendingCrafts[#pendingCrafts + 1] = { recipeID = recipeID }
		local name = RecipeDisplayName(recipeID)
		local total = 0
		for i = 1, #queue do
			total = total + (tonumber(queue[i].count) or 0)
		end
		-- The crafts still pending are counted as done: "left" is what the queue will hold once the client confirms them.
		local left = math.max(0, total - #pendingCrafts)
		if Agio.Kit and type(Agio.Kit.Notify) == "function" then
			local msg
			if left > 0 then
				msg = Text("queue_craft_sent", name, left) or Text("queue_craft_sent_plain", left)
			else
				msg = Text("queue_craft_sent_done", name) or Text("queue_craft_sent_plain", 0)
			end
			if msg and msg ~= "" then
				Agio.Kit.Notify(msg, "info")
			end
		end
		Agio.Log("info", LOG, "end", "Craft Next sent to the client, waiting for its result", {
			recipeID = recipeID,
			pending = #pendingCrafts,
		}, Duration(started))
		return true, nil
	end
	Agio.Log("warn", LOG, "no_api", "C_TradeSkillUI.CraftRecipe is not available", { recipeID = recipeID })
	return false, "no_api"
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	Agio.Events.RegisterWoWEvent(CraftQueue.CRAFT_RESULT_EVENT, function()
		Agio.SafeCall(LOG, "event.craftResult", CraftQueue.ConfirmCraft)
	end)
end

return CraftQueue
