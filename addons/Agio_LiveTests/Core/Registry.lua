-- Check and group registry for Agio_LiveTests.
-- Each check and group has a deterministic 6-hex-character code derived from its name and revision.
-- Changing a check's meaning requires bumping its revision so old results never match the new code.

local _, LT = ...
LT = LT or {}

local Registry = {}
LT.Registry = Registry

local checks = {}
local checksByName = {}
local checksByCode = {}
local groups = {}
local groupsByName = {}
local groupsByCode = {}
local oldCodes = {} -- oldCode -> { name, newCode }

---@class LTLiveCheck
---@field name string
---@field revision number
---@field digest string
---@field group string
---@field descKey string
---@field needsScanTurn boolean|nil
---@field usesDBCopy boolean|nil
---@field needsAHOpen boolean|nil
---@field byNameOnly boolean|nil a long check: left out of `all`, run only by its own name or code
---@field code string
---@field run fun(ctx: table): table

---@class LTLiveGroup
---@field name string
---@field revision number
---@field descKey string
---@field members string[]
---@field code string

-- One name and one code per check or group: a second one would replace the first in silence.
local function Taken(name, code)
	local key = name:lower()
	if not (checksByName[key] or groupsByName[key] or checksByCode[code:lower()] or groupsByCode[code:lower()]) then
		return false
	end
	local agio = _G.Agio
	if agio and agio.Log then
		agio.Log("error", "live_tests", "registry.duplicate", "Refused a second registration", { check = name, code = code })
	end
	return true
end

--- Registers a live check definition.
---@param def table
---@return LTLiveCheck|nil nil when the name or the code is taken
function Registry.RegisterCheck(def)
	local name = tostring(def.name)
	local revision = tonumber(def.revision) or 1
	local code = LT.Safety.CodeFor(name, revision)
	-- Checks and groups are one space of names and codes: a token resolves to one of them.
	if Taken(name, code) then
		return nil
	end
	local entry = {
		name = name,
		revision = revision,
		digest = tostring(def.digest or ""),
		group = tostring(def.group or "misc"),
		descKey = tostring(def.descKey or name),
		needsScanTurn = def.needsScanTurn == true,
		usesDBCopy = def.usesDBCopy ~= false,
		needsAHOpen = def.needsAHOpen == true,
		byNameOnly = def.byNameOnly == true,
		isFlow = def.isFlow == true,
		code = code,
		run = def.run,
	}
	checks[#checks + 1] = entry
	checksByName[name:lower()] = entry
	checksByCode[code:lower()] = entry
	-- Remember previous revision codes (1..revision-1) so old codes hint the current one.
	if revision > 1 then
		for oldRev = 1, revision - 1 do
			local old = LT.Safety.CodeFor(name, oldRev)
			oldCodes[old] = { name = name, code = code, kind = "check" }
		end
	end
	return entry
end

--- Registers a group of checks (e.g. "lists", "scan").
---@param def table
---@return LTLiveGroup|nil nil when the name or the code is taken
function Registry.RegisterGroup(def)
	local name = tostring(def.name)
	local revision = tonumber(def.revision) or 1
	local code = LT.Safety.CodeFor("group:" .. name, revision)
	if Taken(name, code) then
		return nil
	end
	local entry = {
		name = name,
		revision = revision,
		descKey = tostring(def.descKey or name),
		members = def.members or {},
		code = code,
	}
	groups[#groups + 1] = entry
	groupsByName[name:lower()] = entry
	groupsByCode[code:lower()] = entry
	if revision > 1 then
		for oldRev = 1, revision - 1 do
			local old = LT.Safety.CodeFor("group:" .. name, oldRev)
			oldCodes[old] = { name = name, code = code, kind = "group" }
		end
	end
	return entry
end

---@return LTLiveCheck[]
function Registry.Checks()
	return checks
end

---@return LTLiveGroup[]
function Registry.Groups()
	return groups
end

--- The checks `all` runs: free of a Full Scan turn and short (excluding live AH flows).
---@return LTLiveCheck[]
function Registry.ShortChecks()
	local out = {}
	for i = 1, #checks do
		if not checks[i].needsScanTurn and not checks[i].byNameOnly and not checks[i].isFlow then
			out[#out + 1] = checks[i]
		end
	end
	return out
end

--- The read-only live Auction House flows (run after short checks when the AH is open).
---@return LTLiveCheck[]
function Registry.FlowChecks()
	local out = {}
	for i = 1, #checks do
		if checks[i].isFlow then
			out[#out + 1] = checks[i]
		end
	end
	return out
end

--- Resolves a single token (`code`, `name`, or `name:code`).
--- Returns (listOfChecks, nil) on success, or (nil, errorReason, hintEntry) on failure.
---@param rawToken string
---@return LTLiveCheck[]|nil, string|nil, table|nil
function Registry.Resolve(rawToken)
	local token = tostring(rawToken or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if token == "" then
		return nil, "unknown", nil
	end

	local namePart, codePart = token:match("^([^:]+):([^:]+)$")
	if namePart and codePart then
		local chk = checksByName[namePart]
		if chk then
			if chk.code == codePart then
				return { chk }, nil, nil
			end
			return nil, "mismatch", { name = chk.name, code = chk.code }
		end
		local grp = groupsByName[namePart]
		if grp then
			if grp.code == codePart then
				local list = {}
				for i = 1, #grp.members do
					local m = checksByName[grp.members[i]:lower()]
					if m then
						list[#list + 1] = m
					end
				end
				return list, nil, nil
			end
			return nil, "mismatch", { name = grp.name, code = grp.code }
		end
		return nil, "unknown", nil
	end

	local byCode = checksByCode[token]
	if byCode then
		return { byCode }, nil, nil
	end
	local byName = checksByName[token]
	if byName then
		return { byName }, nil, nil
	end
	local grpCode = groupsByCode[token]
	if grpCode then
		local list = {}
		for i = 1, #grpCode.members do
			local m = checksByName[grpCode.members[i]:lower()]
			if m then
				list[#list + 1] = m
			end
		end
		return list, nil, nil
	end
	local grpName = groupsByName[token]
	if grpName then
		local list = {}
		for i = 1, #grpName.members do
			local m = checksByName[grpName.members[i]:lower()]
			if m then
				list[#list + 1] = m
			end
		end
		return list, nil, nil
	end

	local old = oldCodes[token]
	if old then
		return nil, "old_code", old
	end
	return nil, "unknown", nil
end

--- Finds the closest current check/group hint for an unknown token (prefix match on name or code).
---@param rawToken string
---@return table|nil
function Registry.FindClosest(rawToken)
	local token = tostring(rawToken or ""):lower()
	if token == "" then
		return nil
	end
	for i = 1, #checks do
		local c = checks[i]
		if c.name:lower():find(token, 1, true) or token:find(c.name:lower(), 1, true) then
			return { name = c.name, code = c.code }
		end
	end
	for i = 1, #groups do
		local g = groups[i]
		if g.name:lower():find(token, 1, true) or token:find(g.name:lower(), 1, true) then
			return { name = g.name, code = g.code }
		end
	end
	return nil
end
