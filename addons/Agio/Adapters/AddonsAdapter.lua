local Agio = _G.Agio or {}
_G.Agio = Agio

-- Addons adapter: the one place that reads or writes the client's addon list (installed, enabled). Agio.Modules asks
-- here, and the configuration window asks Agio.Modules; no UI file calls the client's addon API. Every client call runs
-- through Agio.SafeCall, so an error is logged with its context and the caller gets the fallback below.

local Addons = {}
Agio.AddonsAdapter = Addons

local warnedNoInfo = false

local function PlayerName()
	if type(_G.UnitGUID) == "function" then
		local guid = _G.UnitGUID("player")
		if type(guid) == "string" and guid ~= "" then
			return guid
		end
	end
	if type(_G.UnitName) == "function" then
		return _G.UnitName("player")
	end
	return nil
end

-- The client's addon info function: C_AddOns.GetAddOnInfo first, the legacy global otherwise. nil when neither exists.
local function InfoFunction()
	if _G.C_AddOns and type(_G.C_AddOns.GetAddOnInfo) == "function" then
		return _G.C_AddOns.GetAddOnInfo
	end
	if type(_G.GetAddOnInfo) == "function" then
		return _G.GetAddOnInfo
	end
	return nil
end

-- The client's addon count, TOC metadata and load readers: the same fallback order as InfoFunction. nil when none exists.
local function CountFunction()
	if _G.C_AddOns and type(_G.C_AddOns.GetNumAddOns) == "function" then
		return _G.C_AddOns.GetNumAddOns
	end
	if type(_G.GetNumAddOns) == "function" then
		return _G.GetNumAddOns
	end
	return nil
end

local function MetadataFunction()
	if _G.C_AddOns and type(_G.C_AddOns.GetAddOnMetadata) == "function" then
		return _G.C_AddOns.GetAddOnMetadata
	end
	if type(_G.GetAddOnMetadata) == "function" then
		return _G.GetAddOnMetadata
	end
	return nil
end

local function LoadFunction()
	if _G.C_AddOns and type(_G.C_AddOns.LoadAddOn) == "function" then
		return _G.C_AddOns.LoadAddOn
	end
	if type(_G.LoadAddOn) == "function" then
		return _G.LoadAddOn
	end
	return nil
end

-- Logged once: the client gives no addon info, so no addon counts as installed and the catalog is empty.
local function WarnNoInfo()
	if not warnedNoInfo then
		warnedNoInfo = true
		Agio.Log("warn", "addons", "info.missing", "The client gives no addon info: no addon counts as installed")
	end
end

--- True when the addon folder is installed (enabled or not): the client returns its name. Without the client function
--- nothing is known, so the folder counts as not installed, and that is logged once.
---@param folder string
---@return boolean
function Addons.IsInstalled(folder)
	if type(folder) ~= "string" or folder == "" then
		return false
	end
	local info = InfoFunction()
	if not info then
		WarnNoInfo()
		return false
	end
	-- The client answers a name query for a missing folder too (reason "MISSING"), so the installed folders are listed by
	-- index and compared by name; a client without the count falls back to the name query and its reason.
	local countFn = CountFunction()
	if countFn then
		local okCount, count = Agio.SafeCall("addons", "count", countFn)
		if okCount and type(count) == "number" then
			local wanted = string.lower(folder)
			for i = 1, count do
				local okName, name = Agio.SafeCall("addons", "installed.index", info, i)
				if okName and type(name) == "string" and string.lower(name) == wanted then
					return true
				end
			end
			return false
		end
	end
	local ok, name, _, _, _, reason = Agio.SafeCall("addons", "installed", info, folder)
	return ok == true and type(name) == "string" and name ~= "" and reason ~= "MISSING"
end

--- The installed addon folders in the client's order: { name, title }. The title is the TOC's Title as the client gives it
--- (colour codes kept). Empty when the client gives no addon list (logged once, as IsInstalled does).
---@return { name: string, title: string }[]
function Addons.ListInstalled()
	local out = {}
	local info, countFn = InfoFunction(), CountFunction()
	if not info or not countFn then
		WarnNoInfo()
		return out
	end
	local okCount, count = Agio.SafeCall("addons", "count", countFn)
	if not okCount or type(count) ~= "number" then
		return out
	end
	for i = 1, count do
		local okName, name, title = Agio.SafeCall("addons", "installed.index", info, i)
		if okName and type(name) == "string" and name ~= "" then
			out[#out + 1] = { name = name, title = type(title) == "string" and title or name }
		end
	end
	return out
end

--- A TOC field of an addon folder ("## X-Agio-Module: farm" is the field "X-Agio-Module"), or nil when the field is not set or
--- the client has no metadata reader. A client error is logged by Agio.SafeCall and read as nil.
---@param folder string
---@param field string
---@return string|nil
function Addons.Metadata(folder, field)
	local read = MetadataFunction()
	if not read or type(folder) ~= "string" or folder == "" or type(field) ~= "string" then
		return nil
	end
	local ok, value = Agio.SafeCall("addons", "metadata", read, folder, field)
	if ok and type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

--- Loads an installed addon folder on demand (C_AddOns.LoadAddOn). True when the client reports it loaded; a refusal is
--- logged with the client's reason.
---@param folder string
---@return boolean
function Addons.Load(folder)
	local load = LoadFunction()
	if not load or type(folder) ~= "string" or folder == "" then
		Agio.Log("warn", "addons", "load.unavailable", "The client cannot load the addon on demand", { addon = tostring(folder) })
		return false
	end
	local started = _G.debugprofilestop and _G.debugprofilestop() or 0
	local ok, loaded, reason = Agio.SafeCall("addons", "load", load, folder)
	local ms = math.floor(((_G.debugprofilestop and _G.debugprofilestop() or 0) - started) + 0.5)
	if ok and loaded == true then
		Agio.Log("info", "addons", "load", "Addon loaded on demand", { addon = folder, ms = ms })
		return true
	end
	Agio.Log("warn", "addons", "load.refused", "The client did not load the addon", {
		addon = folder,
		reason = tostring(reason),
		ms = ms,
	})
	return false
end

--- True when the addon is enabled for the character. The client's enable state is read; when the client gives none, the
--- addon counts as enabled (the same answer as before the registry).
---@param folder string
---@return boolean
function Addons.IsEnabled(folder)
	if type(folder) ~= "string" or folder == "" then
		return true
	end
	local playerName = PlayerName()
	if _G.C_AddOns and type(_G.C_AddOns.GetAddOnEnableState) == "function" then
		local ok, state = Agio.SafeCall("addons", "enableState", _G.C_AddOns.GetAddOnEnableState, folder, playerName)
		if ok and type(state) == "number" then
			return state > 0
		end
	end
	if type(_G.GetAddOnEnableState) == "function" then
		local ok, state = Agio.SafeCall("addons", "enableStateLegacy", _G.GetAddOnEnableState, playerName, folder)
		if ok and type(state) == "number" then
			return state > 0
		end
	end
	if _G.C_AddOns and type(_G.C_AddOns.IsAddOnLoaded) == "function" then
		local ok, loaded = Agio.SafeCall("addons", "isLoaded", _G.C_AddOns.IsAddOnLoaded, folder)
		if ok then
			return loaded == true
		end
	end
	return true
end

--- Enables or disables the addon for the character, then saves the client's addon list so the change survives the
--- reload that the caller starts (the client's own AddOns list does the same before it reloads). When the client has
--- no save function, a warn is logged. The state is read back after the save; a different value is logged as a warn.
---@param folder string
---@param enable boolean
function Addons.SetEnabled(folder, enable)
	if type(folder) ~= "string" or folder == "" then
		return
	end
	local playerName = PlayerName()
	local event = enable and "enable" or "disable"
	Agio.Log("info", "addons", event, "Addon enable state changed for the next reload", { addon = folder })
	local function SetCharacterState(charArg)
		if enable then
			if _G.C_AddOns and type(_G.C_AddOns.EnableAddOn) == "function" then
				Agio.SafeCall("addons", "enable", _G.C_AddOns.EnableAddOn, folder, charArg)
			elseif type(_G.EnableAddOn) == "function" then
				Agio.SafeCall("addons", "enableLegacy", _G.EnableAddOn, folder, charArg)
			end
		else
			if _G.C_AddOns and type(_G.C_AddOns.DisableAddOn) == "function" then
				Agio.SafeCall("addons", "disable", _G.C_AddOns.DisableAddOn, folder, charArg)
			elseif type(_G.DisableAddOn) == "function" then
				Agio.SafeCall("addons", "disableLegacy", _G.DisableAddOn, folder, charArg)
			end
		end
	end
	SetCharacterState(playerName)
	local hasState = (_G.C_AddOns and type(_G.C_AddOns.GetAddOnEnableState) == "function")
		or type(_G.GetAddOnEnableState) == "function"
	if hasState and Addons.IsEnabled(folder) ~= enable then
		SetCharacterState(nil)
	end
	if _G.C_AddOns and type(_G.C_AddOns.SaveAddOns) == "function" then
		Agio.SafeCall("addons", "save", _G.C_AddOns.SaveAddOns)
	elseif type(_G.SaveAddOns) == "function" then
		Agio.SafeCall("addons", "saveLegacy", _G.SaveAddOns)
	else
		Agio.Log("warn", "addons", "save.unavailable",
			"The client cannot save the addon list: the change may not survive the reload", { addon = folder })
	end
	-- Read back only when the client gives an enable state: the loaded fallback of IsEnabled cannot see the change.
	local got = hasState and Addons.IsEnabled(folder)
	if hasState and got ~= enable then
		Agio.Log("warn", "addons", "state.mismatch", "The client's enable state differs from the one requested",
			{ addon = folder, wanted = enable, got = got })
	end
end

return Addons
