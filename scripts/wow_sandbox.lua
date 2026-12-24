-- WoW client sandbox for the offline tools (tests/run.lua and scripts/ui_smoke.lua).
-- The game's Lua has no os, io, require, package, dofile or loadfile. Addon code that touches them
-- runs offline and then fails in the client, so the harnesses seal those globals after they load
-- their own files, and provide the client's clock functions as stubs.
--
-- Usage (in a harness, before loading any addon file):
--   local Sandbox = assert(loadfile("../scripts/wow_sandbox.lua"))()
--   Sandbox.InstallClock()   -- time, date, GetTime, debugprofilestop exist while the addon loads
--   ... load the addon files with loadfile ...
--   Sandbox.Seal()           -- from here on os, io, require, package, dofile and loadfile are nil
--
-- The harness keeps what it needs in locals captured before Seal() (for example io.open and os.exit).

local Sandbox = {}

local SEALED_GLOBALS = { "os", "io", "require", "package", "dofile", "loadfile" }

local realTime, realDate, realClock = os.time, os.date, os.clock
local startClock = realClock()
-- Kept before Seal: the addon scan reads the TOC files with these.
local ioOpen, ioPopen = io.open, io.popen
local IS_WINDOWS = package.config:sub(1, 1) == "\\"

local function Elapsed()
	return realClock() - startClock
end

-- The TOC fields of one addon folder: every "## Key: value" line, the key as written ("Title", "X-Agio-Module").
local function ReadToc(path)
	local fh = ioOpen(path, "rb")
	if not fh then
		return nil
	end
	local text = fh:read("*a")
	fh:close()
	local meta = {}
	for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
		local line = raw:gsub("\r$", "")
		local key, value = line:match("^##%s*([%w%-]+)%s*:%s*(.-)%s*$")
		if key then
			meta[key] = value
		end
	end
	return meta
end

-- The folder names directly under the working directory (the addon folder), in name order.
local function ListFolders()
	local names = {}
	local p = ioPopen(IS_WINDOWS and "dir /b" or "ls -1")
	if not p then
		return names
	end
	for line in p:lines() do
		local name = line:gsub("%s+$", "")
		if name ~= "" then
			names[#names + 1] = name
		end
	end
	p:close()
	table.sort(names)
	return names
end

--- Client clock stubs: time() is epoch seconds, date() formats it, GetTime() is seconds since start,
--- debugprofilestop() is milliseconds since start. GetLocale() defaults to the Spanish client the addon is played
--- on (esMX) unless a test replaces it; a test that needs the no-locale path sets GetLocale to nil itself.
function Sandbox.InstallClock()
	if _G.GetLocale == nil then
		_G.GetLocale = function()
			return "esMX"
		end
	end
	_G.time = function(t)
		return realTime(t)
	end
	_G.date = function(fmt, t)
		return realDate(fmt, t)
	end
	_G.GetTime = function()
		return Elapsed()
	end
	_G.debugprofilestop = function()
		return Elapsed() * 1000
	end
end

--- Removes the globals the client does not have. Call after every file the harness loads.
function Sandbox.Seal()
	for _, name in ipairs(SEALED_GLOBALS) do
		_G[name] = nil
	end
	Sandbox.sealed = true
end

--- The addon folders of the suite, read from their TOC files: every folder under the working directory (addons/) whose TOC
--- has its own name. Each entry: { name, title, meta } with meta the TOC fields as the client reads them. Call it before
--- Sandbox.Seal (it reads files). The harness gives the same list to the client's addon API (Sandbox.AddonApi).
---@return { name: string, title: string, meta: table<string, string> }[]
function Sandbox.ScanAddons()
	local out = {}
	for _, name in ipairs(ListFolders()) do
		local meta = ReadToc(name .. "/" .. name .. ".toc")
		if meta then
			out[#out + 1] = { name = name, title = meta.Title or name, meta = meta }
		end
	end
	return out
end

--- The client's addon list (C_AddOns) over a scan: the folders of the scan are installed, and GetAddOnMetadata reads their
--- TOC fields. `states` gives an enable state per folder name (0 off, 2 on; a folder without one is on). `record`, when
--- given, collects the switch calls in record.disabled and record.enabled (the folder names as the caller passed them).
--- A name the scan lacks is missing for the client: its info answers the reason "MISSING" and its metadata query is an
--- error, as in the client.
---@param scan table
---@param states table<string, integer>|nil
---@param record table|nil
---@return table
function Sandbox.AddonApi(scan, states, record)
	states = states or {}
	record = record or {}
	local byLower = {}
	for _, addon in ipairs(scan) do
		byLower[addon.name:lower()] = addon
	end
	local function Find(name)
		return type(name) == "string" and byLower[name:lower()] or nil
	end
	local function Switch(list, name, enable)
		local addon = Find(name)
		if addon then
			states[addon.name] = enable and 2 or 0
		end
		if type(list) == "table" then
			list[#list + 1] = name
		end
	end
	return {
		GetNumAddOns = function()
			return #scan
		end,
		GetAddOnInfo = function(q)
			if type(q) == "number" then
				local addon = scan[q]
				if addon then
					return addon.name, addon.title, nil, true
				end
				return nil
			end
			local addon = Find(q)
			if addon then
				return addon.name, addon.title, nil, true
			end
			return q, nil, nil, false, "MISSING"
		end,
		GetAddOnMetadata = function(q, field)
			local addon = Find(q)
			if not addon then
				error("Invalid AddOn name: " .. tostring(q), 2)
			end
			return addon.meta[field]
		end,
		GetAddOnEnableState = function(q)
			local addon = Find(q)
			if not addon then
				return 0
			end
			return states[addon.name] or 2
		end,
		LoadAddOn = function(q)
			if Find(q) then
				return true
			end
			return false, "MISSING"
		end,
		EnableAddOn = function(q)
			Switch(record.enabled, q, true)
		end,
		DisableAddOn = function(q)
			Switch(record.disabled, q, false)
		end,
		SaveAddOns = function() end,
	}
end

return Sandbox
