-- Craft queue, checked materials and Craft Next for Agio_Professions (SPEC D9, D23, #105).
-- The queue lives per character in Agio.db.profQueue[<character key>] as a list of { recipeID = number, count = number }
-- in queue order; the material list ticks live per character in Agio.db.profMatChecked[<character key>] keyed by
-- "<itemID>|<source>" (source AH, NPC or Craft). Craft Next logs the requirements the client reports for the recipe (name,
-- type, met) when one is not met, and never blocks on them: the client decides whether the craft can be made. It then calls
-- C_TradeSkillUI.CraftRecipe(recipeID, 1) once per player click (the owner's exception in AGENTS.md). The queue entry leaves
-- only when the client confirms the craft:
-- UNIT_SPELLCAST_SUCCEEDED of the recipe's spell takes one off (OnSpellcastSucceeded), also when the player crafts it from the
-- game's own window. TRADE_SKILL_ITEM_CRAFTED_RESULT is only logged: this client does not send it for every craft.
-- Every mutation notifies PROFESSIONS_QUEUE_CHANGED so the MaterialList and the tabs follow live. Without a current
-- character key nothing is written: the write is refused and logged.
local Agio = _G.Agio or {}
_G.Agio = Agio

local CraftQueue = {}
Agio.CraftQueue = CraftQueue

CraftQueue.CHANGED_EVENT = "PROFESSIONS_QUEUE_CHANGED"
CraftQueue.CRAFT_RESULT_EVENT = "TRADE_SKILL_ITEM_CRAFTED_RESULT"
CraftQueue.SPELLCAST_SENT_EVENT = "UNIT_SPELLCAST_SENT"
CraftQueue.SPELLCAST_START_EVENT = "UNIT_SPELLCAST_START"
CraftQueue.SPELLCAST_SUCCEEDED_EVENT = "UNIT_SPELLCAST_SUCCEEDED"
CraftQueue.SPELLCAST_FAILED_EVENT = "UNIT_SPELLCAST_FAILED"
CraftQueue.SPELLCAST_INTERRUPTED_EVENT = "UNIT_SPELLCAST_INTERRUPTED"
CraftQueue.REPLACE_TRADESKILL_ENCHANT_EVENT = "REPLACE_TRADESKILL_ENCHANT"
CraftQueue.REPLACE_ENCHANT_EVENT = "REPLACE_ENCHANT"
CraftQueue.BAG_UPDATE_EVENT = "BAG_UPDATE_DELAYED"
CraftQueue.EQUIPMENT_CHANGED_EVENT = "PLAYER_EQUIPMENT_CHANGED"

local LOG = "prof.craftnext"
local ENCHANT_RECIPE_TYPE = 3
local REPLACE_WINDOW_SEC = 20
local PENDING_GRACE_SEC = 2
-- A refresh of the queue aside this long after a craft is sent or a batch is kept alive, so a button that waits on a refused
-- craft or a silent batch is re-read once the grace has passed (a refresh only: it never sends a craft).
local BUSY_CHECK_SEC = 2.5
-- How long a batch whose current cast was cancelled waits for the results it still owes (the client sends them at once).
local OWED_GRACE_SEC = 10
local ENCHANT_POPUPS = {
	"REPLACE_ENCHANT",
	"REPLACE_TRADESKILL_ENCHANT",
	"BIND_ENCHANT",
	"ACTION_WILL_BIND_ITEM",
	"TRADE_REPLACE_ENCHANT",
}
local REPLACE_API = {
	REPLACE_TRADESKILL_ENCHANT = "ReplaceTradeskillEnchant",
	REPLACE_ENCHANT = "ReplaceEnchant",
}
-- Equipped slots that can hold an enchant (skips shirt 4, tabard 19 and ranged 18).
local WORN_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17 }

-- Slot keyword lookup for fallback matching when the client lacks IsEnchantTargetValid.
-- Two-handed weapon patterns are checked before generic weapon patterns.
-- Matching uses whole words so "arma" never matches "armadura" and "pie" never matches "piel".
local SLOT_RULES = {
	{ keys = { "2h weapon", "two-hand", "arma de 2m", "dos manos" }, locs = { INVTYPE_2HWEAPON = true } },
	{ keys = { "shield", "escudo" }, locs = { INVTYPE_SHIELD = true } },
	{ keys = { "off-hand", "off hand", "mano izquierda" }, locs = { INVTYPE_HOLDABLE = true, INVTYPE_SHIELD = true, INVTYPE_WEAPONOFFHAND = true } },
	{ keys = { "weapon", "arma" }, locs = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_2HWEAPON = true } },
	{ keys = { "chest", "pecho", "pechera", "tunica" }, locs = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
	{ keys = { "bracers", "bracer", "wrist", "brazales", "brazal", "muneca" }, locs = { INVTYPE_WRIST = true } },
	{ keys = { "gloves", "glove", "hand", "guantes", "guante", "mano" }, locs = { INVTYPE_HAND = true } },
	{ keys = { "boots", "boot", "feet", "botas", "bota", "pie" }, locs = { INVTYPE_FEET = true } },
	{ keys = { "cloak", "back", "capa", "espalda" }, locs = { INVTYPE_CLOAK = true } },
	{ keys = { "ring", "finger", "anillo", "dedo" }, locs = { INVTYPE_FINGER = true } },
	{ keys = { "neck", "cuello" }, locs = { INVTYPE_NECK = true } },
}

-- Fixed mapping from item equipLoc strings to client inventory type numbers (for Agio.EnchantTargets bitmasks).
local EQUIP_LOC_TO_INV_TYPE = {
	INVTYPE_HEAD = 1,
	INVTYPE_NECK = 2,
	INVTYPE_SHOULDER = 3,
	INVTYPE_BODY = 4,
	INVTYPE_CHEST = 5,
	INVTYPE_WAIST = 6,
	INVTYPE_LEGS = 7,
	INVTYPE_FEET = 8,
	INVTYPE_WRIST = 9,
	INVTYPE_HAND = 10,
	INVTYPE_FINGER = 11,
	INVTYPE_TRINKET = 12,
	INVTYPE_WEAPON = 13,
	INVTYPE_SHIELD = 14,
	INVTYPE_RANGED = 15,
	INVTYPE_CLOAK = 16,
	INVTYPE_2HWEAPON = 17,
	INVTYPE_BAG = 18,
	INVTYPE_TABARD = 19,
	INVTYPE_ROBE = 20,
	INVTYPE_WEAPONMAINHAND = 21,
	INVTYPE_WEAPONOFFHAND = 22,
	INVTYPE_HOLDABLE = 23,
	INVTYPE_THROWN = 25,
	INVTYPE_RANGEDRIGHT = 26,
}

---@type table<number, AgioEnchantTargetGroup>|nil
local enchantTargetIndex
---@type table<number, boolean>
local loggedUnknownEnchantRecipes = {}

-- True when bit `index` (0-based) is set in integer `mask`. Plain arithmetic: Lua 5.1 has no bit operators.
---@param mask number
---@param index number
---@return boolean
local function HasBit(mask, index)
	if type(mask) ~= "number" or type(index) ~= "number" or index < 0 then
		return false
	end
	return math.floor(mask / (2 ^ index)) % 2 == 1
end

---@param recipeID number
---@return AgioEnchantTargetGroup|nil
local function GetEnchantTargetGroup(recipeID)
	if not enchantTargetIndex then
		local targetData = Agio.EnchantTargets
		local groups = type(targetData) == "table" and targetData.GROUPS or nil
		if type(groups) ~= "table" then
			return nil
		end
		local idx = {}
		for i = 1, #groups do
			local group = groups[i]
			local recipes = type(group) == "table" and group.recipes or nil
			if type(recipes) == "table" then
				for j = 1, #recipes do
					idx[recipes[j]] = group
				end
			end
		end
		enchantTargetIndex = idx
	end
	return enchantTargetIndex[recipeID]
end

---@param group AgioEnchantTargetGroup
---@param equipLoc string|nil
---@param classID number|nil
---@param subclassID number|nil
---@return boolean
local function ItemFitsEnchantGroup(group, equipLoc, classID, subclassID)
	if classID ~= group.class then
		return false
	end
	if group.inv ~= 0 then
		local invType = type(equipLoc) == "string" and EQUIP_LOC_TO_INV_TYPE[equipLoc] or nil
		if not invType or not HasBit(group.inv, invType) then
			return false
		end
	end
	if group.sub ~= 0 then
		if type(subclassID) ~= "number" or not HasBit(group.sub, subclassID) then
			return false
		end
	end
	return true
end

-- The most crafts one recipe holds in the queue, whatever the materials in the bags are: the queue plans the materials to
-- buy, so it never waits for them. Add, SetCount and a saved queue are all held to it (the queue cell's Max is the bags'
-- count, which is never above it).
CraftQueue.MAX_COUNT = 999

---@class CraftQueuePending
---@field recipeID number
---@field isEnchant boolean
---@field way string
---@field spellID number
---@field castGUID string|nil
---@field castStarted boolean|nil
---@field targetGUID string|nil
---@field sentAt number|nil
---@field replaceAnswered boolean|nil
---@field batch boolean|nil true for a craft-all batch: one CraftRecipe(recipeID, n) call, n results expected
---@field left number|nil results still expected from the client (1 for a single craft, n for a batch)
---@field ended number|nil batch casts superseded by a newer cast before their result came (owed results)
---@field dropped boolean|nil a batch whose current cast failed or was interrupted: it only waits for its owed results

---@class CraftQueueEnchantTarget
---@field guid string
---@field itemID number|nil
---@field name string|nil
---@field link string|nil
---@field icon number|string|nil
---@field quality number|nil
---@field equipLoc string|nil
---@field classID number|nil
---@field subclassID number|nil
---@field currentEnchant string|nil
---@field hasEnchant boolean|nil
---@field where string|nil
---@field slot number|nil
---@field bag number|nil

-- Crafts Craft Next has sent and the client has not confirmed yet, oldest first.
---@type CraftQueuePending[]
local pendingCrafts = {}

-- Session-only enchant target per character key (never stored in SavedVariables).
---@type table<string, CraftQueueEnchantTarget>
local enchantTargets = {}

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

--- The queue of the current character. create = true stores an empty list for a character that has none yet (only the
--- writes that add a recipe ask for it). Without a character the list is detached, so nothing is stored under a guessed key.
--- A saved count above MAX_COUNT is brought down to it when the queue is read.
---@param create boolean
---@return table[]
local function QueueOf(create)
	local db = Agio.db
	if type(db) ~= "table" then
		return {}
	end
	local key = CharacterKey()
	if not key then
		return {}
	end
	local queue = type(db.profQueue) == "table" and db.profQueue[key] or nil
	if type(queue) ~= "table" then
		if not create then
			return {}
		end
		if type(db.profQueue) ~= "table" then
			db.profQueue = {}
		end
		queue = {}
		db.profQueue[key] = queue
	end
	for i = 1, #queue do
		if (tonumber(queue[i].count) or 0) > CraftQueue.MAX_COUNT then
			queue[i].count = CraftQueue.MAX_COUNT
		end
	end
	return queue
end

--- The queue of the current character for reading. A read never stores anything: a character with no queue yet gets a
--- detached empty list (see QueueOf).
---@return table[]
function CraftQueue.GetQueue()
	return QueueOf(false)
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

--- Reads the icon to persist on a queue entry for recipes without an output item (e.g. enchants).
--- Uses the cached AdvisorModel row first, then C_TradeSkillUI.GetRecipeInfo; returns nil for items or when unavailable.
---@param recipeID number
---@return number|string|nil
local function QueueEntryIcon(recipeID)
	local model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local cached = model and type(model.GetCachedRow) == "function" and model.GetCachedRow(recipeID) or nil
	if cached then
		local outID = tonumber(cached.outputItemID)
		if outID and outID > 0 then
			return nil
		end
		local icon = cached.icon
		if (type(icon) == "number" and icon > 0) or (type(icon) == "string" and icon ~= "") then
			return icon
		end
	end
	local ts = _G.C_TradeSkillUI
	if ts and type(ts.GetRecipeInfo) == "function" then
		local ok, info
		if Agio.SafeCall then
			ok, info = Agio.SafeCall(LOG, "recipe.icon", ts.GetRecipeInfo, recipeID)
		else
			ok, info = pcall(ts.GetRecipeInfo, recipeID)
		end
		if ok and type(info) == "table" then
			local icon = tonumber(info.icon)
			if icon and icon > 0 then
				return icon
			end
			if type(info.icon) == "string" and info.icon ~= "" then
				return info.icon
			end
		end
	end
	return nil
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
	local queue = QueueOf(true)
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == id then
			entry.count = math.min(CraftQueue.MAX_COUNT, (tonumber(entry.count) or 0) + n)
			if not entry.icon then
				entry.icon = QueueEntryIcon(id)
			end
			Changed("add", id)
			return entry
		end
	end
	local entry = { recipeID = id, count = math.min(CraftQueue.MAX_COUNT, n) }
	local icon = QueueEntryIcon(id)
	if icon then
		entry.icon = icon
	end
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
	local queue = QueueOf(true)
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
				if not entry.icon then
					entry.icon = QueueEntryIcon(id)
				end
			end
			Changed("set", id)
			return true
		end
	end
	if n <= 0 then
		return false
	end
	local entry = { recipeID = id, count = n }
	local icon = QueueEntryIcon(id)
	if icon then
		entry.icon = icon
	end
	queue[#queue + 1] = entry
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

--- Forgets all session enchant targets (tests).
function CraftQueue.ResetTargetsForTests()
	for k in pairs(enchantTargets) do
		enchantTargets[k] = nil
	end
end

--- Number of pending crafts not yet confirmed (tests).
---@return number
function CraftQueue.GetPendingCountForTests()
	return #pendingCrafts
end

--- The pending crafts themselves, oldest first (tests; the live list, never changed by the caller).
---@return CraftQueuePending[]
function CraftQueue.GetPendingForTests()
	return pendingCrafts
end

---@return boolean
local function InCombat()
	if type(_G.InCombatLockdown) ~= "function" then
		return false
	end
	if Agio.SafeCall then
		local ok, val = Agio.SafeCall(LOG, "check.combat", _G.InCombatLockdown)
		return ok and val == true
	end
	return _G.InCombatLockdown() == true
end

---@param name string
---@return any
local function GlobalAPI(name)
	return _G[name]
end

---@return boolean
local function IsTargeting()
	local fn = GlobalAPI("SpellIsTargeting")
	if type(fn) ~= "function" then
		return false
	end
	if Agio.SafeCall then
		local ok, val = Agio.SafeCall(LOG, "check.targeting", fn)
		return ok and val == true
	end
	return fn() == true
end

---@param itemLink string|nil
---@return number|nil itemID
---@return string|nil equipLoc
---@return string|nil name
---@return number|nil quality
---@return number|string|nil icon
---@return number|nil classID
---@return number|nil subclassID
local function ReadItemMeta(itemLink)
	if type(itemLink) ~= "string" or itemLink == "" then
		return nil, nil, nil, nil, nil, nil, nil
	end
	local idStr = string.match(itemLink, "item:(%d+)")
	local itemID = idStr and tonumber(idStr) or nil
	local equipLoc, icon, classID, subclassID
	local instant = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
	if type(instant) == "function" then
		local ok, _, _, _, loc, ic, cid, scid = Agio.SafeCall(LOG, "item.instant", instant, itemLink)
		if ok then
			equipLoc = type(loc) == "string" and loc ~= "" and loc or nil
			icon = ic
			classID = tonumber(cid)
			subclassID = tonumber(scid)
		end
	end
	local name, quality
	local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
	if type(getInfo) == "function" then
		local ok, nm, _, q, _, _, _, _, _, _, ic = Agio.SafeCall(LOG, "item.info", getInfo, itemLink)
		if ok then
			name = type(nm) == "string" and nm ~= "" and nm or nil
			quality = tonumber(q)
			if not icon or icon == 0 then
				icon = ic
			end
		end
	end
	if not name then
		local bracket = string.match(itemLink, "%[(.-)%]")
		if bracket and bracket ~= "" then
			name = bracket
		end
	end
	return itemID, equipLoc, name, quality, icon, classID, subclassID
end

---@return number
local function NowSeconds()
	local fn = GlobalAPI("GetTime")
	if type(fn) == "function" then
		local t = tonumber(fn())
		if t then
			return t
		end
	end
	return 0
end

-- Materials bought at the Auction House that are still in the mailbox. Per character in Agio.db.profBought[<character key>]:
-- itemID -> { n = units, at = time of the last purchase, bag = units in the bags when last read }. The purchase adds them
-- (AH_BUY_COMPLETED); units that reach the bags while the mailbox is open take them off. Items from loot or the bank never do.
local BOUGHT_KEEP_SEC = 30 * 86400 -- the game keeps a mail 30 days
local MAIL_GRACE_SEC = 3 -- the bags may answer a little after the mailbox closes
local mailOpen, mailClosedAt = false, nil

---@param create boolean
---@return table<number, table>|nil
local function BoughtOf(create)
	local db, key = Agio.db, CharacterKey()
	if type(db) ~= "table" or not key then
		return nil
	end
	if type(db.profBought) ~= "table" then
		if not create then
			return nil
		end
		db.profBought = {}
	end
	if type(db.profBought[key]) ~= "table" and create then
		db.profBought[key] = {}
	end
	return db.profBought[key]
end

---@param itemID number
---@return number|nil units in the character's bags; nil when they are not read yet
local function BagUnits(itemID)
	local Inv = Agio.Inventory
	if not (Inv and type(Inv.GetCount) == "function") then
		return nil
	end
	local n = Inv.GetCount("i:" .. tostring(itemID), { scope = "character", sources = { "bags" } })
	return type(n) == "number" and n or nil
end

--- Units of a material bought at the Auction House and not collected from the mailbox yet.
---@param itemID number
---@return number
function CraftQueue.GetBoughtInMail(itemID)
	local list = BoughtOf(false)
	local rec = list and list[itemID] or nil
	if type(rec) ~= "table" or ((_G.time and _G.time() or 0) - (rec.at or 0)) > BOUGHT_KEEP_SEC then
		return 0
	end
	return math.max(0, math.floor(tonumber(rec.n) or 0))
end

--- A purchase of the player was confirmed: its units travel by mail and no longer have to be bought.
---@param buy table|nil the AH_BUY_COMPLETED payload
---@return boolean
function CraftQueue.OnAuctionBought(buy)
	local id = type(buy) == "table" and Agio.ItemKey and Agio.ItemKey.ToID(buy.itemKey) or nil
	local qty = type(buy) == "table" and math.floor(tonumber(buy.qty) or 0) or 0
	local list = id and qty > 0 and BoughtOf(true) or nil
	if not (id and list) then
		return false
	end
	local now = _G.time and _G.time() or 0
	for itemID, rec in pairs(list) do
		if type(rec) ~= "table" or (now - (rec.at or 0)) > BOUGHT_KEEP_SEC then
			list[itemID] = nil
		end
	end
	local rec = list[id] or { n = 0 }
	rec.n, rec.at, rec.bag = (rec.n or 0) + qty, now, BagUnits(id)
	list[id] = rec
	Agio.Log("info", LOG, "bought.mail", "Bought units wait in the mailbox and are no longer to buy", { itemID = id, qty = qty, waiting = rec.n })
	Changed("bought", nil)
	return true
end

--- The bags changed: units that came in while the mailbox is open are the bought ones being collected.
---@return boolean changed
function CraftQueue.CollectBought()
	local list = BoughtOf(false)
	if not list or next(list) == nil then
		return false
	end
	local collecting = mailOpen or (mailClosedAt ~= nil and (NowSeconds() - mailClosedAt) <= MAIL_GRACE_SEC)
	local changed = false
	for itemID, rec in pairs(list) do
		local bag = BagUnits(itemID)
		if bag then
			local gained = bag - (tonumber(rec.bag) or bag)
			if collecting and gained > 0 then
				rec.n = math.max(0, (tonumber(rec.n) or 0) - gained)
				changed = true
			end
			rec.bag = bag
			if (tonumber(rec.n) or 0) <= 0 then
				list[itemID] = nil
			end
		end
	end
	if changed then
		Changed("bought", nil)
	end
	return changed
end

---@param open boolean
function CraftQueue.SetMailOpen(open)
	mailOpen = open == true
	mailClosedAt = not mailOpen and NowSeconds() or nil
end

---@param text string
---@return string
local function FoldSimple(text)
	local s = string.lower(text)
	s = string.gsub(s, "ú", "u")
	s = string.gsub(s, "ñ", "n")
	s = string.gsub(s, "á", "a")
	s = string.gsub(s, "é", "e")
	s = string.gsub(s, "í", "i")
	s = string.gsub(s, "ó", "o")
	return s
end

---@param haystack string
---@param needle string
---@return boolean
local function HasWholeWord(haystack, needle)
	local startPos = 1
	local nLen = string.len(needle)
	while true do
		local i, j = string.find(haystack, needle, startPos, true)
		if not i then
			return false
		end
		local before = i > 1 and string.sub(haystack, i - 1, i - 1) or ""
		local after = j < string.len(haystack) and string.sub(haystack, j + 1, j + 1) or ""
		local leftOk = before == "" or not string.match(before, "[%a%d]")
		local rightOk = after == "" or not string.match(after, "[%a%d]")
		if leftOk and rightOk then
			return true
		end
		startPos = i + math.max(1, nLen)
	end
end

---@param link string|nil
---@return boolean
local function LinkHasEnchant(link)
	if type(link) ~= "string" or link == "" then
		return false
	end
	local enchId = string.match(link, "item:%-?%d+:(%-?%d*)")
	return enchId ~= nil and enchId ~= "" and enchId ~= "0"
end

---@param where string|nil
---@param bag number|nil
---@param slot number|nil
---@return string|nil
local function ReadTooltipEnchantName(where, bag, slot)
	local tipApi = GlobalAPI("C_TooltipInfo")
	if type(tipApi) ~= "table" or type(slot) ~= "number" then
		return nil
	end
	local ok, data
	if where == "equipped" and type(tipApi.GetInventoryItem) == "function" then
		ok, data = Agio.SafeCall(LOG, "tip.equip", tipApi.GetInventoryItem, "player", slot)
	elseif where == "bags" and type(bag) == "number" and type(tipApi.GetBagItem) == "function" then
		ok, data = Agio.SafeCall(LOG, "tip.bag", tipApi.GetBagItem, bag, slot)
	end
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
		return nil
	end
	local tpl = GlobalAPI("ENCHANTED_TOOLTIP_LINE")
	local pattern
	if type(tpl) == "string" and tpl ~= "" then
		pattern = "^" .. string.gsub(string.gsub(tpl, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"), "%%%%s", "(.+)") .. "$"
	end
	for i = 1, #data.lines do
		local line = data.lines[i]
		local text = type(line) == "table" and line.leftText or nil
		if type(text) == "string" and text ~= "" then
			if pattern then
				local matched = string.match(text, pattern)
				if matched and matched ~= "" then
					return matched
				end
			end
			if line.type == 34 then
				return text
			end
		end
	end
	return nil
end

---@param link string|nil
---@param where string|nil
---@param bag number|nil
---@param slot number|nil
---@return boolean hasEnchant
---@return string|nil enchantName
local function ReadCurrentEnchant(link, where, bag, slot)
	local name = ReadTooltipEnchantName(where, bag, slot)
	if name and name ~= "" then
		return true, name
	end
	if LinkHasEnchant(link) then
		return true, nil
	end
	return false, nil
end

---@return number
local function MaxBagIndex()
	local total = tonumber(GlobalAPI("NUM_TOTAL_EQUIPPED_BAG_SLOTS")) or 4
	if Agio.Client and type(Agio.Client.LastBagIndex) == "function" then
		return Agio.Client.LastBagIndex(total)
	end
	return total
end

---@param bag number
---@return number
local function BagSlots(bag)
	local cc = _G.C_Container
	if cc and type(cc.GetContainerNumSlots) == "function" then
		local ok, count = Agio.SafeCall(LOG, "bag.slots", cc.GetContainerNumSlots, bag)
		if ok and tonumber(count) then
			return math.max(0, math.floor(tonumber(count) or 0))
		end
	end
	if type(_G.GetContainerNumSlots) == "function" then
		local ok, count = Agio.SafeCall(LOG, "bag.slots", _G.GetContainerNumSlots, bag)
		if ok and tonumber(count) then
			return math.max(0, math.floor(tonumber(count) or 0))
		end
	end
	return 0
end

---@param bag number
---@param slot number
---@return string|nil
local function BagItemLink(bag, slot)
	local cc = _G.C_Container
	if cc and type(cc.GetContainerItemLink) == "function" then
		local ok, link = Agio.SafeCall(LOG, "bag.link", cc.GetContainerItemLink, bag, slot)
		if ok and type(link) == "string" and link ~= "" then
			return link
		end
	end
	local fn = GlobalAPI("GetContainerItemLink")
	if type(fn) == "function" then
		local ok, link = Agio.SafeCall(LOG, "bag.link", fn, bag, slot)
		if ok and type(link) == "string" and link ~= "" then
			return link
		end
	end
	return nil
end

---@param slot number
---@return string|nil
local function InventoryItemLink(slot)
	local fn = GlobalAPI("GetInventoryItemLink")
	if type(fn) ~= "function" then
		return nil
	end
	local link = fn("player", slot)
	if type(link) == "string" and link ~= "" then
		return link
	end
	return nil
end

---@param bag number|nil
---@param slot number|nil
---@return table|nil
local function BuildLocation(bag, slot)
	local locCls = GlobalAPI("ItemLocation")
	if type(locCls) ~= "table" or type(slot) ~= "number" then
		return nil
	end
	if bag ~= nil then
		local bagFn = locCls.CreateFromBagAndSlot
		if type(bagFn) == "function" then
			local ok, loc = Agio.SafeCall(LOG, "loc.bag", bagFn, locCls, bag, slot)
			if ok and loc then
				return loc
			end
		end
		return nil
	end
	local equipFn = locCls.CreateFromEquipmentSlot
	if type(equipFn) == "function" then
		local ok, loc = Agio.SafeCall(LOG, "loc.equip", equipFn, locCls, slot)
		if ok and loc then
			return loc
		end
	end
	return nil
end

---@param loc table|nil
---@return string|nil
local function LocationGUID(loc)
	if not loc then
		return nil
	end
	local ci = _G.C_Item
	if ci and type(ci.GetItemGUID) == "function" then
		local ok, guid = Agio.SafeCall(LOG, "loc.guid", ci.GetItemGUID, loc)
		if ok and type(guid) == "string" and guid ~= "" then
			return guid
		end
	end
	return nil
end

---@param guid string|nil
---@return string|nil where "equipped"|"bags"|nil
---@return number|nil slot
---@return number|nil bag
---@return string|nil link
local function LocateGUID(guid)
	if type(guid) ~= "string" or guid == "" then
		return nil, nil, nil, nil
	end
	local ci = _G.C_Item
	if ci and type(ci.GetItemLocation) == "function" then
		local ok, loc = Agio.SafeCall(LOG, "guid.loc", ci.GetItemLocation, guid)
		if ok and type(loc) == "table" then
			if type(loc.IsEquipmentSlot) == "function" and loc:IsEquipmentSlot() and type(loc.GetEquipmentSlot) == "function" then
				local slot = loc:GetEquipmentSlot()
				local link = InventoryItemLink(slot)
				if link then
					return "equipped", slot, nil, link
				end
			end
			if type(loc.IsBagAndSlot) == "function" and loc:IsBagAndSlot() and type(loc.GetBagAndSlot) == "function" then
				local bag, slot = loc:GetBagAndSlot()
				local link = BagItemLink(bag, slot)
				if type(link) == "string" and link ~= "" then
					return "bags", slot, bag, link
				end
			end
		end
	end
	for i = 1, #WORN_SLOTS do
		local slot = WORN_SLOTS[i]
		local link = InventoryItemLink(slot)
		if link then
			local loc = BuildLocation(nil, slot)
			if LocationGUID(loc) == guid then
				return "equipped", slot, nil, link
			end
		end
	end
	for bag = 0, MaxBagIndex() do
		local slots = BagSlots(bag)
		for slot = 1, slots do
			local link = BagItemLink(bag, slot)
			if link then
				local loc = BuildLocation(bag, slot)
				if LocationGUID(loc) == guid then
					return "bags", slot, bag, link
				end
			end
		end
	end
	return nil, nil, nil, nil
end

---@param guid string
---@param where string
---@param slot number
---@param bag number|nil
---@param link string
---@return CraftQueueEnchantTarget
local function MakeCandidate(guid, where, slot, bag, link)
	local itemID, equipLoc, name, quality, icon, classID, subclassID = ReadItemMeta(link)
	local hasEnchant, enchantName = ReadCurrentEnchant(link, where, bag, slot)
	return {
		guid = guid,
		itemID = itemID,
		name = name or link,
		link = link,
		icon = icon,
		quality = quality,
		equipLoc = equipLoc,
		classID = classID,
		subclassID = subclassID,
		hasEnchant = hasEnchant,
		currentEnchant = enchantName,
		where = where,
		slot = slot,
		bag = bag,
	}
end

---@param recipeID number
---@return table<string, boolean>|nil allowedLocs nil when the slot cannot be inferred
local function InferSlotLocs(recipeID)
	local name = RecipeDisplayName(recipeID)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local folded = FoldSimple(name)
	for i = 1, #SLOT_RULES do
		local rule = SLOT_RULES[i]
		for j = 1, #rule.keys do
			if HasWholeWord(folded, rule.keys[j]) then
				return rule.locs
			end
		end
	end
	return nil
end

--- True when `recipeID` is an enchant applied to an item (not an enchanting recipe that creates a rod, oil or wand).
---@param recipeID number|nil
---@return boolean
function CraftQueue.IsEnchantRecipe(recipeID)
	local id = tonumber(recipeID)
	if not id or id <= 0 then
		return false
	end
	local ts = _G.C_TradeSkillUI
	if not ts then
		return false
	end
	local schematic
	if type(ts.GetRecipeSchematic) == "function" then
		local ok, sch = Agio.SafeCall(LOG, "enchant.schematic", ts.GetRecipeSchematic, id, false)
		if ok and type(sch) == "table" then
			schematic = sch
			if sch.recipeType ~= nil then
				local enchantType = ENCHANT_RECIPE_TYPE
				if _G.Enum and _G.Enum.TradeskillRecipeType and _G.Enum.TradeskillRecipeType.Enchant ~= nil then
					enchantType = _G.Enum.TradeskillRecipeType.Enchant
				end
				return sch.recipeType == enchantType
			end
		end
	end
	if type(ts.GetRecipeInfo) == "function" then
		local ok, info = Agio.SafeCall(LOG, "enchant.info", ts.GetRecipeInfo, id)
		if ok and type(info) == "table" and info.isEnchantingRecipe == true then
			if schematic and (tonumber(schematic.outputItemID) or 0) > 0 then
				return false
			end
			if type(ts.GetRecipeOutputItemData) == "function" then
				local okOut, out = Agio.SafeCall(LOG, "enchant.output", ts.GetRecipeOutputItemData, id)
				if okOut and type(out) == "table" and (tonumber(out.itemID) or 0) > 0 then
					return false
				end
			end
			return true
		end
	end
	return false
end

--- Returns the current character's session enchant target with its live bag/equipment location.
--- If the item GUID is no longer in equipped slots or bags, clears the target, logs and notifies the player.
---@return CraftQueueEnchantTarget|nil
function CraftQueue.GetEnchantTarget()
	local key = CharacterKey()
	if not key then
		return nil
	end
	local target = enchantTargets[key]
	if not target then
		return nil
	end
	local where, slot, bag, link = LocateGUID(target.guid)
	if not where then
		enchantTargets[key] = nil
		Agio.Log("info", LOG, "target.gone", "Enchant target item is no longer available", {
			itemID = target.itemID,
		})
		if Agio.Kit and type(Agio.Kit.Notify) == "function" then
			local msg = Text("queue_enchant_target_gone")
			if msg and msg ~= "" then
				Agio.Kit.Notify(msg, "warn")
			end
		end
		Changed("target_gone", nil)
		return nil
	end
	target.where = where
	target.slot = slot
	target.bag = bag
	if link then
		target.link = link
		local itemID, equipLoc, name, quality, icon, classID, subclassID = ReadItemMeta(link)
		if itemID then target.itemID = itemID end
		if equipLoc then target.equipLoc = equipLoc end
		if classID ~= nil then target.classID = classID end
		if subclassID ~= nil then target.subclassID = subclassID end
		if name then target.name = name end
		if quality then target.quality = quality end
		if icon then target.icon = icon end
		local hasEnchant, enchantName = ReadCurrentEnchant(link, where, bag, slot)
		target.hasEnchant = hasEnchant
		target.currentEnchant = enchantName
	end
	return target
end

--- Stores the session enchant target for the current character (identified by GUID).
---@param entry CraftQueueEnchantTarget|nil
---@return boolean
function CraftQueue.SetEnchantTarget(entry)
	local key = CharacterKey()
	if not key or type(entry) ~= "table" or type(entry.guid) ~= "string" or entry.guid == "" then
		return false
	end
	enchantTargets[key] = {
		guid = entry.guid,
		itemID = entry.itemID,
		name = entry.name,
		link = entry.link,
		icon = entry.icon,
		quality = entry.quality,
		equipLoc = entry.equipLoc,
		classID = entry.classID,
		subclassID = entry.subclassID,
		hasEnchant = entry.hasEnchant,
		currentEnchant = entry.currentEnchant,
		where = entry.where,
		slot = entry.slot,
		bag = entry.bag,
	}
	Agio.Log("info", LOG, "target.set", "Enchant target selected", {
		itemID = entry.itemID,
		where = entry.where,
	})
	Changed("target", nil)
	return true
end

--- Sets the enchant target from the item currently held on the cursor.
---@return boolean ok
---@return string|nil reason
function CraftQueue.SetEnchantTargetFromCursor()
	local getCursor = GlobalAPI("GetCursorInfo")
	if type(getCursor) ~= "function" then
		return false, "no_api"
	end
	local kind, _, link = getCursor()
	if kind ~= "item" then
		return false, "no_item"
	end
	local guid
	local cursorApi = GlobalAPI("C_Cursor")
	if type(cursorApi) == "table" and type(cursorApi.GetCursorItem) == "function" then
		local ok, loc = Agio.SafeCall(LOG, "cursor.item", cursorApi.GetCursorItem)
		if ok and loc then
			guid = LocationGUID(loc)
		end
	end
	local where, slot, bag, resolvedLink
	if guid then
		where, slot, bag, resolvedLink = LocateGUID(guid)
	end
	if not guid and type(link) == "string" and link ~= "" then
		for i = 1, #WORN_SLOTS do
			local s = WORN_SLOTS[i]
			local wLink = InventoryItemLink(s)
			if wLink == link then
				guid = LocationGUID(BuildLocation(nil, s))
				where, slot, bag, resolvedLink = "equipped", s, nil, wLink
				break
			end
		end
	end
	if not guid and type(link) == "string" and link ~= "" then
		for b = 0, MaxBagIndex() do
			local slots = BagSlots(b)
			for s = 1, slots do
				local bLink = BagItemLink(b, s)
				if bLink == link then
					guid = LocationGUID(BuildLocation(b, s))
					where, slot, bag, resolvedLink = "bags", s, b, bLink
					break
				end
			end
			if guid then
				break
			end
		end
	end
	if not guid or not where or not slot then
		Agio.Log("warn", LOG, "target.cursor_invalid", "Could not resolve cursor item GUID for enchant target")
		return false, "invalid_item"
	end
	local entry = MakeCandidate(guid, where, slot, bag, resolvedLink or link)
	local ok = CraftQueue.SetEnchantTarget(entry)
	local clearCursor = GlobalAPI("ClearCursor")
	if ok and type(clearCursor) == "function" then
		Agio.SafeCall(LOG, "cursor.clear", clearCursor)
	end
	return ok, ok and nil or "invalid_item"
end

--- Clears the session enchant target of the current character.
---@param silent boolean|nil
---@return boolean
function CraftQueue.ClearEnchantTarget(silent)
	local key = CharacterKey()
	if not key or not enchantTargets[key] then
		return false
	end
	enchantTargets[key] = nil
	if not silent then
		Agio.Log("info", LOG, "target.clear", "Enchant target cleared")
	end
	Changed("target_clear", nil)
	return true
end

--- Single shared validation test for both the candidate menu and the pre-cast check.
---@param recipeID number
---@param target CraftQueueEnchantTarget|nil
---@return boolean
function CraftQueue.IsEnchantTargetValid(recipeID, target)
	if type(target) ~= "table" or type(target.guid) ~= "string" or target.guid == "" then
		return false
	end
	local equipLoc = target.equipLoc
	local classID = target.classID
	local subclassID = target.subclassID
	if (not equipLoc or classID == nil or subclassID == nil) and target.link then
		local _, loc, _, _, _, cid, scid = ReadItemMeta(target.link)
		if not equipLoc then equipLoc = loc end
		if classID == nil then classID = cid end
		if subclassID == nil then subclassID = scid end
	end
	if type(equipLoc) ~= "string" or string.sub(equipLoc, 1, 8) ~= "INVTYPE_" then
		return false
	end
	local clientValid
	local ts = _G.C_TradeSkillUI
	if ts and type(ts.IsEnchantTargetValid) == "function" then
		local ok, valid = Agio.SafeCall(LOG, "enchant.valid", ts.IsEnchantTargetValid, recipeID, target.guid)
		if ok and type(valid) == "boolean" then
			clientValid = valid
		end
	end
	local group = GetEnchantTargetGroup(recipeID)
	if group then
		local ourRule = ItemFitsEnchantGroup(group, equipLoc, classID, subclassID)
		if clientValid ~= nil then
			return ourRule and clientValid
		end
		return ourRule
	end
	local allowed = InferSlotLocs(recipeID)
	if allowed then
		local ourRule = allowed[equipLoc] == true
		if clientValid ~= nil then
			return ourRule and clientValid
		end
		return ourRule
	end
	if not loggedUnknownEnchantRecipes[recipeID] then
		loggedUnknownEnchantRecipes[recipeID] = true
		Agio.Log("warn", LOG, "enchant.unknown_recipe", "Enchant recipe is missing from EnchantTargets data and name rules", {
			recipeID = recipeID,
		})
	end
	if clientValid ~= nil then
		return clientValid
	end
	return true
end

--- Lists items matching `recipeID` grouped into `equipped` and `bags`.
--- Uses C_TradeSkillUI.IsEnchantTargetValid across all equipped slots and carried bags (plus GetEnchantItems)
--- without duplicates. Both the list and the pre-cast check use IsEnchantTargetValid.
---@param recipeID number
---@return table { equipped: CraftQueueEnchantTarget[], bags: CraftQueueEnchantTarget[], all: CraftQueueEnchantTarget[] }
function CraftQueue.GetEnchantCandidates(recipeID)
	local equipped, bags, all = {}, {}, {}
	local seen = {}
	local ts = _G.C_TradeSkillUI

	local function Push(entry)
		if not entry or seen[entry.guid] then
			return
		end
		seen[entry.guid] = true
		if entry.where == "equipped" then
			equipped[#equipped + 1] = entry
		else
			bags[#bags + 1] = entry
		end
		all[#all + 1] = entry
	end

	if ts and type(ts.GetEnchantItems) == "function" then
		local ok, guids = Agio.SafeCall(LOG, "enchant.candidates", ts.GetEnchantItems, recipeID)
		if ok and type(guids) == "table" then
			for i = 1, #guids do
				local guid = guids[i]
				if type(guid) == "string" and guid ~= "" and not seen[guid] then
					local where, slot, bag, link = LocateGUID(guid)
					if where and slot and link then
						local entry = MakeCandidate(guid, where, slot, bag, link)
						if CraftQueue.IsEnchantTargetValid(recipeID, entry) then
							Push(entry)
						end
					end
				end
			end
		end
	end

	for i = 1, #WORN_SLOTS do
		local slot = WORN_SLOTS[i]
		local link = InventoryItemLink(slot)
		if link then
			local guid = LocationGUID(BuildLocation(nil, slot))
			if guid and not seen[guid] then
				local entry = MakeCandidate(guid, "equipped", slot, nil, link)
				if CraftQueue.IsEnchantTargetValid(recipeID, entry) then
					Push(entry)
				end
			end
		end
	end

	for bag = 0, MaxBagIndex() do
		local slots = BagSlots(bag)
		for slot = 1, slots do
			local link = BagItemLink(bag, slot)
			if link then
				local guid = LocationGUID(BuildLocation(bag, slot))
				if guid and not seen[guid] then
					local entry = MakeCandidate(guid, "bags", slot, bag, link)
					if CraftQueue.IsEnchantTargetValid(recipeID, entry) then
						Push(entry)
					end
				end
			end
		end
	end

	return { equipped = equipped, bags = bags, all = all }
end

--- Takes one craft off the queue entry of a recipe, because the client confirmed it. The entry leaves at 0. A recipe that is
--- no longer queued (the player removed it meanwhile) is logged and changes nothing: the count never goes negative.
---@param recipeID number
---@param way string
---@param eventName string
---@param started number|nil
---@return boolean
local function TakeOneOff(recipeID, way, eventName, started)
	if not WritableKey("confirm") then
		return false
	end
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		local entry = queue[i]
		if entry.recipeID == recipeID then
			entry.count = math.max(0, (tonumber(entry.count) or 0) - 1)
			if entry.count <= 0 then
				table.remove(queue, i)
			end
			Changed("craft", recipeID)
			Agio.Log("info", LOG, eventName, "Craft result confirmed: one left the queue", {
				recipeID = recipeID,
				way = way,
				pending = #pendingCrafts,
			}, Duration(started))
			return true
		end
	end
	Agio.Log("warn", LOG, "confirm.not_queued", "Craft result for a recipe that is no longer in the queue", {
		recipeID = recipeID,
		way = way,
	}, Duration(started))
	return false
end

---@param index number
---@param started number|nil
---@param eventName string
---@return boolean
local function DecrementPending(index, started, eventName)
	local sent = table.remove(pendingCrafts, index)
	if not sent then
		return false
	end
	return TakeOneOff(sent.recipeID, sent.way, eventName, started)
end

---@return boolean
local function HasBatch()
	for i = 1, #pendingCrafts do
		if pendingCrafts[i].batch then
			return true
		end
	end
	return false
end

--- One refresh of the queue aside after BUSY_CHECK_SEC. It only re-reads the state of Craft all, so the pending crafts that went
--- stale (refused by the client, or a batch that went silent) are dropped and the button is enabled again. It never sends a craft.
local function ScheduleBusyCheck()
	local timer = GlobalAPI("C_Timer")
	if type(timer) == "table" and type(timer.After) == "function" then
		Agio.SafeCall(LOG, "busy.check", timer.After, BUSY_CHECK_SEC, function()
			Changed("busy_check", nil)
		end)
	end
end

--- A cast of a craft-all batch starts. The client starts each craft of the series under its own castGUID. A cast that starts while
--- the bound one is still bound means that the bound one finished and its result has not come yet: it is owed (ended), and the
--- new cast takes the binding. The result of an owed cast then leaves the binding alone (see ConfirmBatchCraft).
---@param p CraftQueuePending
---@param castGUID string|nil
local function BindBatchCast(p, castGUID)
	if type(castGUID) == "string" and castGUID ~= "" and p.castGUID ~= castGUID then
		if p.castGUID ~= nil then
			p.ended = (p.ended or 0) + 1
		end
		p.castGUID = castGUID
	end
	p.castStarted = true
	p.sentAt = NowSeconds()
	ScheduleBusyCheck()
end

--- One confirmed craft of a batch: the queue entry gives one off, and the results still expected go down by one. A result that
--- pairs with an owed cast leaves the bound cast alone. Otherwise it is the bound cast's own result: its binding is cleared, so the
--- next cast binds again and the 2 s rule applies between casts. The batch leaves with its last result.
---@param index number
---@param started number|nil
---@return boolean removedOne
local function ConfirmBatchCraft(index, started)
	local p = pendingCrafts[index]
	if (p.ended or 0) > 0 then
		p.ended = p.ended - 1
	else
		p.castGUID = nil
		p.castStarted = false
	end
	p.sentAt = NowSeconds()
	p.left = math.max(0, (p.left or 1) - 1)
	local finished = p.left == 0
	if finished then
		table.remove(pendingCrafts, index)
	else
		ScheduleBusyCheck()
	end
	local taken = TakeOneOff(p.recipeID, p.way, "craft.batch.confirmed", started)
	if finished then
		Agio.Log("info", LOG, "craft.batch.done", "Craft all finished: its last result is confirmed", {
			recipeID = p.recipeID,
			pending = #pendingCrafts,
		}, Duration(started))
		Changed("craft_all_end", p.recipeID)
	end
	return taken
end

--- The current cast of a batch failed or was interrupted: its result never comes. The crafts of the series that did not start stay
--- in the queue. Results still owed by casts that finished are kept (the batch waits for them, see PruneStalePendingCrafts).
---@param index number
---@param kind string "failed"|"interrupted"
---@param castGUID string|nil
local function CancelBatchCast(index, kind, castGUID)
	local p = pendingCrafts[index]
	p.left = p.ended or 0
	p.castGUID = nil
	p.castStarted = false
	p.sentAt = NowSeconds()
	local remove = p.left == 0
	if remove then
		table.remove(pendingCrafts, index)
	else
		p.dropped = true
		ScheduleBusyCheck()
	end
	Agio.Log("info", LOG, "craft.batch.cancelled", "Craft all: the cast did not finish, the rest stays in the queue", {
		recipeID = p.recipeID,
		reason = kind,
		owed = p.left,
		castGUID = castGUID,
		pending = #pendingCrafts,
	})
	Changed("craft_all_end", p.recipeID)
end

---@return boolean
local function IsPlayerCasting()
	local fn = GlobalAPI("UnitCastingInfo")
	if type(fn) ~= "function" then
		return false
	end
	if Agio.SafeCall then
		local ok, name = Agio.SafeCall(LOG, "check.casting", fn, "player")
		return ok and name ~= nil
	end
	return fn("player") ~= nil
end

---@return boolean
local function IsEnchantPopupVisible()
	local fn = GlobalAPI("StaticPopup_Visible")
	if type(fn) ~= "function" then
		return false
	end
	for i = 1, #ENCHANT_POPUPS do
		local ok, shown
		if Agio.SafeCall then
			ok, shown = Agio.SafeCall(LOG, "check.popup", fn, ENCHANT_POPUPS[i])
		else
			ok, shown = true, fn(ENCHANT_POPUPS[i])
		end
		if ok and shown then
			return true
		end
	end
	return false
end

--- Unified liveness check for every pending enchant (cursor or fixed target).
--- Keeps an entry while targeting, player is casting, an enchant popup is visible, or sent < 2 s ago.
--- Never prunes an entry whose castGUID matches `keepCastGUID` (e.g. SUCCEEDED arriving right after cast ends).
---@param keepCastGUID string|nil
local function PruneStalePendingEnchants(keepCastGUID)
	local now = NowSeconds()
	local targeting = IsTargeting()
	local casting = IsPlayerCasting()
	local popup = IsEnchantPopupVisible()
	for i = #pendingCrafts, 1, -1 do
		local p = pendingCrafts[i]
		if p.isEnchant then
			local matched = keepCastGUID ~= nil and keepCastGUID ~= "" and p.castGUID == keepCastGUID
			local fresh = (now - (p.sentAt or 0)) < PENDING_GRACE_SEC
			local alive = matched or targeting or casting or popup or fresh
			if not alive then
				table.remove(pendingCrafts, i)
				Agio.Log("info", LOG, "enchant.stale", "Dropped stale pending enchant entry", {
					recipeID = p.recipeID,
					way = p.way,
					pending = #pendingCrafts,
				})
			end
		end
	end
end

--- Liveness of the pending normal crafts, with the enchants' 2 s rule. A craft is kept while one of its casts has started,
--- while the player casts anything, and for PENDING_GRACE_SEC after it was sent. Any other is dropped: the client refused
--- it, so no result will come for it, and a later result must not be taken for it. Never runs on a timer: it runs on the
--- next click and before a craft result is taken (ConfirmCraft).
--- A craft-all batch is kept while the player casts or for PENDING_GRACE_SEC after its last activity (a cast or a result); a
--- dropped batch (its current cast failed or was interrupted) is kept for OWED_GRACE_SEC, the time its owed results have to
--- come. A batch the client never continued is dropped, so it cannot keep Craft all busy.
local function PruneStalePendingCrafts()
	local now = NowSeconds()
	local casting = IsPlayerCasting()
	local droppedBatch = nil
	for i = #pendingCrafts, 1, -1 do
		local p = pendingCrafts[i]
		if not p.isEnchant then
			if p.batch then
				local window = p.dropped and OWED_GRACE_SEC or PENDING_GRACE_SEC
				if not (casting or (now - (p.sentAt or 0)) < window) then
					table.remove(pendingCrafts, i)
					droppedBatch = droppedBatch or p.recipeID
					Agio.Log("info", LOG, "craft.batch.stale", "Dropped a craft-all batch the client did not continue", {
						recipeID = p.recipeID,
						way = p.way,
						left = p.left,
						pending = #pendingCrafts,
					})
				end
			else
				local fresh = (now - (p.sentAt or 0)) < PENDING_GRACE_SEC
				if not (p.castStarted or casting or fresh) then
					table.remove(pendingCrafts, i)
					Agio.Log("info", LOG, "craft.stale", "Dropped a pending craft the client never started", {
						recipeID = p.recipeID,
						way = p.way,
						pending = #pendingCrafts,
					})
				end
			end
		end
	end
	-- Emitted after the loop: a listener of the change reads the pending crafts again.
	if droppedBatch then
		Changed("craft_all_end", droppedBatch)
	end
end

--- The client confirmed a normal craft: takes one off the oldest NON-enchant craft (of `recipeID`, when it is given)
--- that Craft Next or Craft all sent (a batch gives one off per result). Never confirms a pending enchant. The stale pending crafts go first (PruneStalePendingCrafts), so a
--- craft the client refused is not the one a result is taken for.
---@param recipeID number|nil the recipe the client crafted
---@return boolean removedOne true when one item was taken off the queue
function CraftQueue.ConfirmCraft(recipeID)
	PruneStalePendingCrafts()
	for i = 1, #pendingCrafts do
		local p = pendingCrafts[i]
		if not p.isEnchant and (recipeID == nil or p.recipeID == recipeID) then
			if p.batch then
				return ConfirmBatchCraft(i, Clock())
			end
			return DecrementPending(i, Clock(), "confirmed")
		end
	end
	return false
end

--- The handler of TRADE_SKILL_ITEM_CRAFTED_RESULT. It takes nothing off the queue: the cast of the recipe does (see
--- OnSpellcastSucceeded), and counting both would take two. It logs the number and the Lua types of its arguments (debug, no values).
function CraftQueue.OnCraftResult(...)
	local n = select("#", ...)
	local types = {}
	for i = 1, n do
		types[i] = type((select(i, ...)))
	end
	Agio.Log("debug", LOG, "craft.result.shape", "Craft result payload shape (types only)", {
		count = n,
		types = table.concat(types, ","),
	})
end

---@return number|nil index
local function FindPendingEnchantIndex()
	for i = 1, #pendingCrafts do
		if pendingCrafts[i].isEnchant then
			return i
		end
	end
	return nil
end

--- Newest pending enchant sent to a pinned target whose replace prompt has not been answered yet.
---@return number|nil index
local function FindPendingEnchantTargetIndex()
	for i = #pendingCrafts, 1, -1 do
		local p = pendingCrafts[i]
		if p.isEnchant and p.way == "enchant_target" and not p.replaceAnswered then
			return i
		end
	end
	return nil
end

--- Whether a spellcast event belongs to a pending craft (enchant or normal): by its castGUID when the craft has one, else by
--- its spell id (the recipe) when the craft has no castGUID yet.
---@param p CraftQueuePending
---@param castGUID string|nil
---@param spellID number|nil
---@return boolean
local function MatchesPending(p, castGUID, spellID)
	if p.castGUID and type(castGUID) == "string" and castGUID ~= "" then
		return p.castGUID == castGUID
	end
	local sid = tonumber(spellID)
	if p.castGUID then
		return false
	end
	return sid ~= nil and (p.spellID == sid or p.recipeID == sid)
end

--- Records the castGUID from UNIT_SPELLCAST_SENT for the active pending enchant.
---@param unit string
---@param _target string|nil
---@param castGUID string|nil
---@param spellID number|nil
---@return boolean
function CraftQueue.OnSpellcastSent(unit, _target, castGUID, spellID)
	if unit ~= "player" then
		return false
	end
	local sid = tonumber(spellID)
	if not sid or type(castGUID) ~= "string" or castGUID == "" then
		return false
	end
	for i = 1, #pendingCrafts do
		local p = pendingCrafts[i]
		if p.isEnchant and not p.castGUID and (p.spellID == sid or p.recipeID == sid) then
			p.castGUID = castGUID
			p.castStarted = true
			return true
		end
	end
	return false
end

--- Records the castGUID and castStarted from UNIT_SPELLCAST_START for the oldest pending craft (enchant or normal) of the
--- spell. A craft already bound to another castGUID is skipped, so quick clicks of one recipe keep their order.
---@param unit string
---@param castGUID string|nil
---@param spellID number|nil
---@return boolean
function CraftQueue.OnSpellcastStart(unit, castGUID, spellID)
	if unit ~= "player" then
		return false
	end
	local sid = tonumber(spellID)
	if not sid then
		return false
	end
	for i = 1, #pendingCrafts do
		local p = pendingCrafts[i]
		if p.spellID == sid or p.recipeID == sid then
			if p.batch then
				if not p.dropped then
					BindBatchCast(p, castGUID)
					return true
				end
			else
				if not p.castGUID and type(castGUID) == "string" and castGUID ~= "" then
					p.castGUID = castGUID
				end
				if not p.castGUID or p.castGUID == castGUID then
					p.castStarted = true
					return true
				end
			end
		end
	end
	return false
end

---@param value any
---@return boolean secret true when the client hides the value (restricted content): it must never be compared
local function IsSecret(value)
	local isSecret = _G.issecretvalue
	return type(isSecret) == "function" and isSecret(value) == true
end

---@param recipeID number
---@return boolean
local function IsQueued(recipeID)
	local queue = CraftQueue.GetQueue()
	for i = 1, #queue do
		if queue[i].recipeID == recipeID then
			return true
		end
	end
	return false
end

-- The castGUID of the last finished cast that gave one off: the same cast never counts twice.
local lastCountedCast = nil

--- The player finished a cast: the recipe it crafted gives one off the queue. A pending enchant is confirmed first (by its
--- castGUID), then the oldest pending craft of the recipe (Craft Next or Craft all). A queued recipe with nothing pending was
--- crafted from the game's own window: it gives one off too (owner decision).
---@param unit string
---@param castGUID string|nil
---@param spellID number|nil
---@return boolean
function CraftQueue.OnSpellcastSucceeded(unit, castGUID, spellID)
	if unit ~= "player" or IsSecret(castGUID) or IsSecret(spellID) then
		return false
	end
	local guid = type(castGUID) == "string" and castGUID ~= "" and castGUID or nil
	if guid and guid == lastCountedCast then
		return false
	end
	PruneStalePendingEnchants(castGUID)
	local counted, isPendingEnchant = false, false
	for i = 1, #pendingCrafts do
		local p = pendingCrafts[i]
		if p.isEnchant and MatchesPending(p, castGUID, spellID) then
			isPendingEnchant = true
			counted = DecrementPending(i, Clock(), "enchant.confirmed")
			break
		end
	end
	local recipeID = tonumber(spellID)
	if not isPendingEnchant and recipeID then
		counted = CraftQueue.ConfirmCraft(recipeID)
			or (IsQueued(recipeID) and TakeOneOff(recipeID, "game", "craft.by_hand", Clock()))
	end
	if counted and guid then
		lastCountedCast = guid
	end
	return counted
end

--- Removes a pending craft (enchant or normal) without touching the queue when its cast fails or is interrupted. A normal
--- craft's result is never awaited after that: the client sends none for a cast that did not finish.
---@param kind string "failed"|"interrupted"
---@param unit string
---@param castGUID string|nil
---@param spellID number|nil
---@return boolean
function CraftQueue.OnSpellcastStopped(kind, unit, castGUID, spellID)
	if unit ~= "player" then
		return false
	end
	for i = 1, #pendingCrafts do
		local p = pendingCrafts[i]
		if not (p.batch and p.dropped) and MatchesPending(p, castGUID, spellID) then
			if p.batch then
				CancelBatchCast(i, kind, castGUID)
				return true
			end
			table.remove(pendingCrafts, i)
			Agio.Log("info", LOG, p.isEnchant and "enchant.cancelled" or "craft.cancelled",
				"Cast did not finish: removed from pending", {
					recipeID = p.recipeID,
					way = p.way,
					reason = kind,
					pending = #pendingCrafts,
				})
			return true
		end
	end
	return false
end

--- Answers REPLACE_TRADESKILL_ENCHANT / REPLACE_ENCHANT once when Agio sent a fixed-target enchant cast.
--- Never answers cursor casts, stale casts, mismatched GUIDs, late events, or any other popup.
---@param event string
---@param existing string|nil
---@param replacement string|nil
---@return boolean answered
function CraftQueue.OnReplaceEnchant(event, existing, replacement)
	local apiName = REPLACE_API[event]
	if not apiName then
		return false
	end
	PruneStalePendingEnchants(nil)
	local idx = FindPendingEnchantTargetIndex()
	if not idx then
		return false
	end
	local p = pendingCrafts[idx]
	if not p.targetGUID or (NowSeconds() - (p.sentAt or 0)) > REPLACE_WINDOW_SEC then
		Agio.Log("warn", LOG, "enchant.replace_skipped", "Skipped auto-replace: outside window or missing target GUID", {
			event = event,
			recipeID = p.recipeID,
		})
		return false
	end
	local where = LocateGUID(p.targetGUID)
	if not where then
		Agio.Log("warn", LOG, "enchant.replace_skipped", "Skipped auto-replace: target item GUID no longer found", {
			event = event,
			recipeID = p.recipeID,
		})
		return false
	end
	local cItem = GlobalAPI("C_Item")
	local fn = type(cItem) == "table" and cItem[apiName] or nil
	if type(fn) ~= "function" then
		Agio.Log("warn", LOG, "enchant.replace_missing_api", "Auto-replace API missing; leaving game box open", {
			event = event,
			recipeID = p.recipeID,
		})
		return false
	end
	local ok = Agio.SafeCall(LOG, "enchant.replace", fn)
	if not ok then
		Agio.Log("error", LOG, "enchant.replace_failed", "Auto-replace call failed; leaving game box open", {
			event = event,
			recipeID = p.recipeID,
		})
		return false
	end
	p.replaceAnswered = true
	local hidePopup = GlobalAPI("StaticPopup_Hide")
	if type(hidePopup) == "function" then
		Agio.SafeCall(LOG, "enchant.replace_hide", hidePopup, event)
		local timer = GlobalAPI("C_Timer")
		if type(timer) == "table" and type(timer.After) == "function" then
			Agio.SafeCall(LOG, "enchant.replace_hide_next", timer.After, 0, function()
				local h = GlobalAPI("StaticPopup_Hide")
				if type(h) == "function" then
					Agio.SafeCall(LOG, "enchant.replace_hide_deferred", h, event)
				end
			end)
		end
	end
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		local msg
		if type(existing) == "string" and existing ~= "" and type(replacement) == "string" and replacement ~= "" then
			msg = Text("queue_enchant_replaced", existing, replacement)
		end
		if not msg or msg == "" then
			msg = Text("queue_enchant_replaced_plain")
		end
		if msg and msg ~= "" then
			Agio.Kit.Notify(msg, "info")
		end
	end
	Agio.Log("info", LOG, "enchant.replaced", "Auto-replaced enchant on fixed target", {
		event = event,
		recipeID = p.recipeID,
		result = "replaced",
	})
	return true
end

--- Emits inventory refresh only when this character has a target and its place, link or existence changed.
function CraftQueue.OnInventoryChanged()
	local key = CharacterKey()
	if not key then
		return
	end
	local prev = enchantTargets[key]
	if not prev then
		return
	end
	local prevWhere, prevBag, prevSlot, prevLink = prev.where, prev.bag, prev.slot, prev.link
	local live = CraftQueue.GetEnchantTarget()
	if not live then
		return
	end
	if live.where ~= prevWhere or live.bag ~= prevBag or live.slot ~= prevSlot or live.link ~= prevLink then
		Changed("inventory", nil)
	end
end

---@param recipeID number
---@param isEnchant boolean
---@param way string
---@param targetGUID string|nil
---@param batchLeft number|nil the crafts of a craft-all batch (its results expected); nil for a single craft
---@return CraftQueuePending
local function AddPending(recipeID, isEnchant, way, targetGUID, batchLeft)
	local batch = batchLeft ~= nil
	local entry = {
		recipeID = recipeID,
		isEnchant = isEnchant,
		way = way,
		spellID = recipeID,
		castGUID = nil,
		castStarted = false,
		targetGUID = targetGUID,
		sentAt = NowSeconds(),
		replaceAnswered = false,
		batch = batch,
		left = batch and batchLeft or 1,
		ended = 0,
		dropped = false,
	}
	pendingCrafts[#pendingCrafts + 1] = entry
	return entry
end

---@param entry CraftQueuePending
local function RemovePending(entry)
	for i = #pendingCrafts, 1, -1 do
		if pendingCrafts[i] == entry then
			table.remove(pendingCrafts, i)
			return
		end
	end
end

--- Logs and toasts a craft that succeeded in being sent. `unmet` is true when the client reported a requirement not met:
--- then the default "sent" notice is not shown, because it would promise a craft the client may refuse (the game shows its own
--- error). A `customToast` (an instruction, such as the enchant pick) is always shown.
---@param queue table[]
---@param recipeID number
---@param way string
---@param started number|nil
---@param customToast string|nil
---@param unmet boolean|nil
local function NotifySent(queue, recipeID, way, started, customToast, unmet)
	local name = RecipeDisplayName(recipeID)
	local total = 0
	for i = 1, #queue do
		total = total + (tonumber(queue[i].count) or 0)
	end
	-- A craft-all batch holds as many of the queue as its results still expected.
	local pendingLeft = 0
	for i = 1, #pendingCrafts do
		pendingLeft = pendingLeft + (pendingCrafts[i].left or 1)
	end
	local left = math.max(0, total - pendingLeft)
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		local msg = customToast
		if not msg and not unmet then
			if left > 0 then
				msg = Text("queue_craft_sent", name, left) or Text("queue_craft_sent_plain", left)
			else
				msg = Text("queue_craft_sent_done", name) or Text("queue_craft_sent_plain", 0)
			end
		end
		if msg and msg ~= "" then
			Agio.Kit.Notify(msg, "info")
		end
	end
	Agio.Log("info", LOG, "end", "Craft Next sent to the client, waiting for its result", {
		recipeID = recipeID,
		way = way,
		pending = #pendingCrafts,
		result = way == "cursor" and "waiting_cursor" or "sent",
		unmet = unmet == true,
	}, Duration(started))
	-- The aside re-reads Craft all: a craft in flight makes it busy.
	Changed("craft_sent", recipeID)
	ScheduleBusyCheck()
end

--- Logs and toasts a craft-all batch that was sent. As NotifySent, no toast when a requirement is unmet.
---@param recipeID number
---@param n number
---@param started number|nil
---@param unmet boolean|nil
local function NotifyBatchSent(recipeID, n, started, unmet)
	if Agio.Kit and type(Agio.Kit.Notify) == "function" and not unmet then
		local msg = Text("queue_craft_all_sent", n, RecipeDisplayName(recipeID))
		if msg and msg ~= "" then
			Agio.Kit.Notify(msg, "info")
		end
	end
	Agio.Log("info", LOG, "end", "Craft all sent to the client, waiting for its results", {
		recipeID = recipeID,
		count = n,
		pending = #pendingCrafts,
		unmet = unmet == true,
	}, Duration(started))
	Changed("craft_all_start", recipeID)
	ScheduleBusyCheck()
end

--- Logs the requirements the client reports for a recipe, when one of them is not met: each one with its name, its type and
--- its met flag as the client gives them (the met flag is logged as text, so a missing value shows as "nil"). Nothing is logged
--- when every requirement is met. A failing read is logged by SafeCall and the craft goes on.
---@param recipeID number
---@return boolean unmet true when the client reported a requirement not met
local function LogRequirements(recipeID)
	local ts = _G.C_TradeSkillUI
	if not ts or type(ts.GetRecipeRequirements) ~= "function" then
		return false
	end
	local ok, reqs = Agio.SafeCall(LOG, "craft.requirements", ts.GetRecipeRequirements, recipeID)
	if not ok or type(reqs) ~= "table" then
		return false
	end
	local unmet = false
	for i = 1, #reqs do
		local r = reqs[i]
		if type(r) == "table" and r.met == false then
			unmet = true
		end
	end
	if not unmet then
		return false
	end
	for i = 1, #reqs do
		local r = reqs[i]
		if type(r) == "table" then
			Agio.Log("info", LOG, "requirement", "Recipe requirement as the client reports it", {
				recipeID = recipeID,
				index = i,
				requirement = tostring(r.name),
				type = tostring(r.type),
				met = tostring(r.met),
			})
		end
	end
	return true
end

--- Sends one item of the first recipe of `queue` to the client. The requirements the client reports for the recipe are logged
--- when one is not met (LogRequirements), but they never block the craft and no toast names them: a wrong reading of a station
--- would otherwise refuse a craft the client accepts. The queue entry is not changed here: it leaves when the client confirms
--- the craft (or spellcast for an enchant).
--- Returns true when the craft was sent, or false and a reason:
--- "empty", "invalid", "no_character", "in_combat", "targeting", "casting", "target_mismatch", "no_api", "send_failed".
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
	-- A craft-all batch owns the client until its last result: nothing else is sent meanwhile. Stale pending crafts go first.
	if HasBatch() then
		PruneStalePendingCrafts()
		if HasBatch() then
			Agio.Log("warn", LOG, "busy", "Craft Next refused: a craft-all batch is pending", { recipeID = recipeID })
			return false, "busy"
		end
	end

	local isEnchant = CraftQueue.IsEnchantRecipe(recipeID)
	if isEnchant then
		PruneStalePendingEnchants(nil)
		if InCombat() then
			Agio.Log("warn", LOG, "in_combat", "Enchant Next refused: player is in combat", { recipeID = recipeID })
			return false, "in_combat"
		end
		if IsTargeting() then
			Agio.Log("warn", LOG, "targeting", "Enchant Next refused: a cast is already waiting for a target", { recipeID = recipeID })
			return false, "targeting"
		end
		if FindPendingEnchantIndex() ~= nil then
			Agio.Log("warn", LOG, "casting", "Enchant Next refused: an enchant cast is already pending", { recipeID = recipeID })
			return false, "casting"
		end
	end

	Agio.Log("info", LOG, "start", "Craft Next requested", { recipeID = recipeID, count = head.count or 1 })

	PruneStalePendingCrafts()
	local unmet = LogRequirements(recipeID)

	local ts = _G.C_TradeSkillUI
	if isEnchant then
		local target = CraftQueue.GetEnchantTarget()
		if target and not CraftQueue.IsEnchantTargetValid(recipeID, target) then
			Agio.Log("warn", LOG, "target.mismatch", "Enchant target does not fit the next recipe", {
				recipeID = recipeID,
				itemID = target.itemID,
			})
			return false, "target_mismatch"
		end
		if target and ts and type(ts.CraftEnchant) == "function" and type(GlobalAPI("ItemLocation")) == "table" then
			local loc = BuildLocation(target.bag, target.slot)
			if loc then
				local pending = AddPending(recipeID, true, "enchant_target", target.guid)
				local sent = Agio.SafeCall(LOG, "craft.enchant", ts.CraftEnchant, recipeID, 1, nil, loc)
				if not sent then
					RemovePending(pending)
					Agio.Log("error", LOG, "end", "Craft Next enchant not sent: the client refused CraftEnchant", {
						recipeID = recipeID,
						way = "enchant_target",
					}, Duration(started))
					return false, "send_failed"
				end
				NotifySent(queue, recipeID, "enchant_target", started, nil, unmet)
				return true, nil
			end
		end
		if ts and type(ts.CraftRecipe) == "function" then
			local pending = AddPending(recipeID, true, "cursor", nil)
			local sent = Agio.SafeCall(LOG, "craft.enchant.cursor", ts.CraftRecipe, recipeID, 1)
			if not sent then
				RemovePending(pending)
				Agio.Log("error", LOG, "end", "Craft Next enchant not sent: the client refused CraftRecipe", {
					recipeID = recipeID,
					way = "cursor",
				}, Duration(started))
				return false, "send_failed"
			end
			NotifySent(queue, recipeID, "cursor", started, Text("queue_enchant_pick_item"), unmet)
			return true, nil
		end
		Agio.Log("warn", LOG, "no_api", "Neither CraftEnchant nor CraftRecipe is available", { recipeID = recipeID })
		return false, "no_api"
	end

	if ts and type(ts.CraftRecipe) == "function" then
		local pending = AddPending(recipeID, false, "normal", nil)
		local sent = Agio.SafeCall(LOG, "craft.send", ts.CraftRecipe, recipeID, 1)
		if not sent then
			RemovePending(pending)
			Agio.Log("error", LOG, "end", "Craft Next not sent: the client refused the craft call", {
				recipeID = recipeID,
				way = "normal",
			}, Duration(started))
			return false, "send_failed"
		end
		NotifySent(queue, recipeID, "normal", started, nil, unmet)
		return true, nil
	end
	Agio.Log("warn", LOG, "no_api", "C_TradeSkillUI.CraftRecipe is not available", { recipeID = recipeID })
	return false, "no_api"
end

--- Whether Craft all is busy: a craft is pending (a single, an enchant or a batch) or the player is casting. Prunes the stale
--- pending crafts first, so a craft the client refused does not keep the button disabled. A read for the UI: no craft is sent.
---@return boolean
function CraftQueue.IsCraftAllBusy()
	PruneStalePendingCrafts()
	return #pendingCrafts > 0 or IsPlayerCasting()
end

--- The recipe Craft all makes and how many: the first entry of the queue, in order, that is not an enchant and whose count is above
--- 0, with n = min(its count, the crafts its DIRECT materials in the bags allow). Returns nil, 0, reason when there is none:
--- "empty" (no entry has a count) or "no_materials" (every queued recipe lacks materials in the bags). A read for the UI: it
--- prunes the stale pending crafts and logs nothing per refresh.
---@param queue table[]|nil
---@return number|nil recipeID
---@return number n
---@return string|nil reason
function CraftQueue.GetCraftAll(queue)
	PruneStalePendingCrafts()
	local model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local list = type(queue) == "table" and queue or {}
	local anyCount = false
	for i = 1, #list do
		local entry = list[i]
		local recipeID = tonumber(entry and entry.recipeID)
		local count = math.floor(tonumber(entry and entry.count) or 0)
		if recipeID and recipeID > 0 and count > 0 then
			anyCount = true
			-- The materials first (a bag read): the enchant check reads the client, so it is made only for a recipe that has some.
			local direct = model and type(model.MaxCraftsDirect) == "function" and model.MaxCraftsDirect(recipeID, {}) or 0
			local n = math.min(count, direct)
			if n > 0 and not CraftQueue.IsEnchantRecipe(recipeID) then
				return recipeID, n, nil
			end
		end
	end
	if anyCount then
		return nil, 0, "no_materials"
	end
	return nil, 0, "empty"
end

--- Craft all: one click makes the most the bags allow of the first craftable recipe of the queue (see GetCraftAll), up to its
--- queued count. It sends ONE craft call, `C_TradeSkillUI.CraftRecipe(recipeID, n)`; the queue entry then leaves one by one as the
--- client confirms each craft (ConfirmCraft). Called from a hardware click only: never from a timer, an event or a hook.
--- Returns true when the batch was sent, or false and a reason: "empty", "no_character", "busy" (a craft is pending or the player
--- is casting), "no_materials", "no_api", "send_failed".
---@param queue table[]
---@return boolean, string|nil
function CraftQueue.CraftAll(queue)
	local started = Clock()
	if type(queue) ~= "table" or #queue == 0 then
		return false, "empty"
	end
	if not CharacterKey() then
		Agio.Log("warn", LOG, "no_character", "Craft all refused: no current character", {})
		return false, "no_character"
	end
	PruneStalePendingCrafts()
	if #pendingCrafts > 0 or IsPlayerCasting() then
		Agio.Log("warn", LOG, "busy", "Craft all refused: a craft is pending or the player is casting", { pending = #pendingCrafts })
		return false, "busy"
	end
	local recipeID, n, reason = CraftQueue.GetCraftAll(queue)
	if not recipeID then
		Agio.Log("info", LOG, "no_materials", "Craft all: no queued recipe can be made from the bags", { reason = reason })
		return false, reason
	end
	Agio.Log("info", LOG, "start", "Craft all requested", { recipeID = recipeID, count = n })

	local unmet = LogRequirements(recipeID)
	local ts = _G.C_TradeSkillUI
	if not (ts and type(ts.CraftRecipe) == "function") then
		Agio.Log("warn", LOG, "no_api", "C_TradeSkillUI.CraftRecipe is not available", { recipeID = recipeID })
		return false, "no_api"
	end
	local pending = AddPending(recipeID, false, "batch", nil, n)
	local sent = Agio.SafeCall(LOG, "craft.batch", ts.CraftRecipe, recipeID, n)
	if not sent then
		RemovePending(pending)
		Agio.Log("error", LOG, "end", "Craft all not sent: the client refused the craft call", {
			recipeID = recipeID,
			way = "batch",
			count = n,
		}, Duration(started))
		return false, "send_failed"
	end
	NotifyBatchSent(recipeID, n, started, unmet)
	return true, nil
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	Agio.Events.RegisterWoWEvent(CraftQueue.CRAFT_RESULT_EVENT, function(_, ...)
		Agio.SafeCall(LOG, "event.craftResult", CraftQueue.OnCraftResult, ...)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.SPELLCAST_SENT_EVENT, function(_, unit, target, castGUID, spellID)
		Agio.SafeCall(LOG, "event.spellcastSent", CraftQueue.OnSpellcastSent, unit, target, castGUID, spellID)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.SPELLCAST_START_EVENT, function(_, unit, castGUID, spellID)
		Agio.SafeCall(LOG, "event.spellcastStart", CraftQueue.OnSpellcastStart, unit, castGUID, spellID)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.SPELLCAST_SUCCEEDED_EVENT, function(_, unit, castGUID, spellID)
		Agio.SafeCall(LOG, "event.spellcastSucceeded", CraftQueue.OnSpellcastSucceeded, unit, castGUID, spellID)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.SPELLCAST_FAILED_EVENT, function(_, unit, castGUID, spellID)
		Agio.SafeCall(LOG, "event.spellcastFailed", CraftQueue.OnSpellcastStopped, "failed", unit, castGUID, spellID)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.SPELLCAST_INTERRUPTED_EVENT, function(_, unit, castGUID, spellID)
		Agio.SafeCall(LOG, "event.spellcastInterrupted", CraftQueue.OnSpellcastStopped, "interrupted", unit, castGUID, spellID)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.REPLACE_TRADESKILL_ENCHANT_EVENT, function(_, existing, replacement)
		Agio.SafeCall(LOG, "event.replaceTradeskillEnchant", CraftQueue.OnReplaceEnchant, CraftQueue.REPLACE_TRADESKILL_ENCHANT_EVENT, existing, replacement)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.REPLACE_ENCHANT_EVENT, function(_, existing, replacement)
		Agio.SafeCall(LOG, "event.replaceEnchant", CraftQueue.OnReplaceEnchant, CraftQueue.REPLACE_ENCHANT_EVENT, existing, replacement)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.BAG_UPDATE_EVENT, function()
		Agio.SafeCall(LOG, "event.bagUpdate", CraftQueue.OnInventoryChanged)
	end)
	Agio.Events.RegisterWoWEvent("MAIL_SHOW", function()
		-- The units before this visit are the base of what is collected in it.
		Agio.SafeCall(LOG, "event.mailShow", CraftQueue.CollectBought)
		CraftQueue.SetMailOpen(true)
	end)
	Agio.Events.RegisterWoWEvent("MAIL_CLOSED", function()
		CraftQueue.SetMailOpen(false)
	end)
	Agio.Events.RegisterWoWEvent(CraftQueue.EQUIPMENT_CHANGED_EVENT, function()
		Agio.SafeCall(LOG, "event.equipChanged", CraftQueue.OnInventoryChanged)
	end)
end

if Agio.Events and type(Agio.Events.On) == "function" then
	Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.AH_BUY_COMPLETED) or "AH_BUY_COMPLETED", function(buy)
		Agio.SafeCall(LOG, "event.bought", CraftQueue.OnAuctionBought, buy)
	end)
end
if Agio.Inventory and type(Agio.Inventory.Subscribe) == "function" then
	Agio.Inventory.Subscribe(function(payload)
		if type(payload) == "table" and payload.source == "bags" then
			Agio.SafeCall(LOG, "event.collected", CraftQueue.CollectBought)
		end
	end)
end

return CraftQueue
