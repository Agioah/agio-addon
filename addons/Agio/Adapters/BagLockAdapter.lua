local Agio = _G.Agio or {}
_G.Agio = Agio

-- Bag lock adapter: single integration boundary for external bag/UI item protection (lock) systems.
-- Every UI and domain module queries Agio.BagLock.IsLocked(itemID) instead of reading third-party addon globals.
local BagLock = {}
Agio.BagLock = BagLock

local hooked = false
local lastSignature = nil

-- Provider 1: EllesmereUI / EllesmereUIBags item protection (Ctrl + Right-Click in bag slots).
---@param itemID number
---@return boolean
local function CheckEllesmereUI(itemID)
	local euiBags = rawget(_G, "EUI_Bags")
	if type(euiBags) == "table" and type(euiBags.IsItemProtected) == "function" then
		local ok, result = pcall(euiBags.IsItemProtected, itemID)
		if not ok then
			Agio.Log("warn", "baglock", "ellesmere.is_item_protected_failed", "EllesmereUI IsItemProtected failed", {
				itemID = itemID,
				err = tostring(result),
			})
			return false
		end
		return result == true
	end
	local db = rawget(_G, "EllesmereUIDB")
	return type(db) == "table" and type(db.bagProtectedItems) == "table" and db.bagProtectedItems[itemID] == true
end

---@param tbl any
---@param itemID number
---@return boolean
local function HasTrueKey(tbl, itemID)
	if type(tbl) ~= "table" then
		return false
	end
	return tbl[itemID] == true or tbl[tostring(itemID)] == true
end

-- Provider 2: Dejunk item exclusions (global and per-character SavedVariables).
---@param itemID number
---@return boolean
local function CheckDejunk(itemID)
	local globalDB = rawget(_G, "__DEJUNK_ADDON_GLOBAL_SAVED_VARIABLES__")
	if type(globalDB) == "table" and HasTrueKey(globalDB.exclusions, itemID) then
		return true
	end
	local charDB = rawget(_G, "__DEJUNK_ADDON_PERCHAR_SAVED_VARIABLES__")
	if type(charDB) == "table" and HasTrueKey(charDB.exclusions, itemID) then
		return true
	end
	return false
end

-- Provider 3: Scrap explicit safe / not-junk list (strictly == false, never nil).
---@param itemID number
---@return boolean
local function CheckScrap(itemID)
	local scrap = rawget(_G, "Scrap")
	if type(scrap) == "table" and type(scrap.junk) == "table" and scrap.junk[itemID] == false then
		return true
	end
	local sets = rawget(_G, "Scrap_Sets")
	if type(sets) == "table" and type(sets.list) == "table" and sets.list[itemID] == false then
		return true
	end
	local charSets = rawget(_G, "Scrap_CharSets")
	if type(charSets) == "table" and type(charSets.list) == "table" and charSets.list[itemID] == false then
		return true
	end
	return false
end

---@return table[]
local function BuildBuiltinProviders()
	return {
		-- EllesmereUI / EllesmereUIBags: item lock toggled via Ctrl + Right-Click on a bag slot.
		{ id = "EllesmereUI", label = "EllesmereUI", check = CheckEllesmereUI },
		-- Dejunk: global and per-character exclusions list (__DEJUNK_ADDON_*_SAVED_VARIABLES__.exclusions).
		{ id = "Dejunk", label = "Dejunk", check = CheckDejunk },
		-- Scrap: explicit safe / not-junk override (Scrap.junk / Scrap_Sets.list / Scrap_CharSets.list == false).
		{ id = "Scrap", label = "Scrap", check = CheckScrap },
	}
end

-- Supported UI/bag addon lock providers, checked in order by IsLocked / GetLockedBy.
local PROVIDERS = BuildBuiltinProviders()

---@return string
local function ComputeProtectedSignature()
	local db = rawget(_G, "EllesmereUIDB")
	local protected = type(db) == "table" and db.bagProtectedItems or nil
	if type(protected) ~= "table" then
		return ""
	end
	local ids = {}
	for k, v in pairs(protected) do
		if v == true then
			ids[#ids + 1] = tostring(k)
		end
	end
	table.sort(ids)
	return table.concat(ids, ",")
end

---@param itemID any
---@return string|nil
local function FindMatchingProvider(itemID)
	local id = tonumber(itemID)
	if not id then
		return nil
	end
	for i = 1, #PROVIDERS do
		local p = PROVIDERS[i]
		if p.check(id) == true then
			return p.id
		end
	end
	return nil
end

--- Registers or replaces a bag lock provider at runtime.
---@param id string
---@param checkFn fun(itemID: number): boolean
---@return boolean
function BagLock.RegisterProvider(id, checkFn)
	if type(id) ~= "string" or id == "" or type(checkFn) ~= "function" then
		return false
	end
	for i = 1, #PROVIDERS do
		if PROVIDERS[i].id == id then
			PROVIDERS[i].check = checkFn
			return true
		end
	end
	PROVIDERS[#PROVIDERS + 1] = { id = id, label = id, check = checkFn }
	return true
end

--- Returns true when any supported bag/UI addon has locked this itemID.
---@param itemID any
---@return boolean
function BagLock.IsLocked(itemID)
	return FindMatchingProvider(itemID) ~= nil
end

--- Returns the provider id (e.g. "EllesmereUI", "Dejunk", "Scrap") that locked this itemID, or nil.
---@param itemID any
---@return string|nil
function BagLock.GetLockedBy(itemID)
	return FindMatchingProvider(itemID)
end

--- Hooks supported bag addons once when loaded and emits BAG_LOCK_CHANGED when the locked set changes.
---@return boolean
function BagLock.InstallHooks()
	if hooked then
		return true
	end
	local euiBags = rawget(_G, "EUI_Bags")
	if type(euiBags) ~= "table" or type(euiBags.RefreshInventory) ~= "function" then
		return false
	end
	local hookFn = rawget(_G, "hooksecurefunc")
	if type(hookFn) ~= "function" then
		return false
	end
	hooked = true
	lastSignature = ComputeProtectedSignature()
	hookFn(euiBags, "RefreshInventory", function()
		local sig = ComputeProtectedSignature()
		if sig ~= lastSignature then
			lastSignature = sig
			Agio.Log("debug", "baglock", "baglock.changed", "Bag lock state changed", { provider = "EllesmereUI" })
			local ev = Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.BAG_LOCK_CHANGED
			if ev and Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit(ev)
			end
		end
	end)
	return true
end

--- Resets hook, signature, and custom provider state for offline tests.
function BagLock.ResetForTests()
	hooked = false
	lastSignature = nil
	PROVIDERS = BuildBuiltinProviders()
end

BagLock.InstallHooks()
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", function()
		BagLock.InstallHooks()
	end)
end

return BagLock
