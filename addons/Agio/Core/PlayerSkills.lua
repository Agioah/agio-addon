local Agio = _G.Agio or {}
_G.Agio = Agio

-- The player's profession ranks and profession list (Agio.PlayerSkills): the one core reader of the client's profession
-- list, shared by every module that needs a skill level or the character's professions. Read-only: no frames, no events.
-- Guarded: nil when the client has no profession API, when the player does not know the profession, or when the client
-- call fails (Agio.SafeCall logs the error).

local PlayerSkills = {}
Agio.PlayerSkills = PlayerSkills

-- The rank of the profession whose skill line matches, among the profession indexes that GetProfessions returned.
local function RankAmong(getInfo, skillLine, ...)
	for i = 1, select("#", ...) do
		local index = select(i, ...)
		if type(index) == "number" then
			local _, _, rank, _, _, _, line = getInfo(index)
			if tonumber(line) == skillLine and type(rank) == "number" then
				return rank
			end
		end
	end
	return nil
end

--- The player's current rank in a profession.
---@param skillLine number the profession's skill line (Enchanting is 333)
---@return number|nil rank nil when the player does not know the profession or the client has no profession API
function PlayerSkills.Rank(skillLine)
	local getProfessions, getInfo = _G.GetProfessions, _G.GetProfessionInfo
	if type(getProfessions) ~= "function" or type(getInfo) ~= "function" then
		return nil
	end
	local ok, rank = Agio.SafeCall("core", "skills.rank", function()
		return RankAmong(getInfo, skillLine, getProfessions())
	end)
	if not ok then
		return nil
	end
	return rank
end

-- The profession entries of one GetProfessions() result. GetProfessionInfo(index) returns name (1), icon (2), rank (3),
-- max rank (4), ... and skill line (7); the slot is the position in GetProfessions (1..8), kept for the picker order.
local function ReadProfessions(getProfessions, getInfo)
	local entries = { getProfessions() }
	local out = {}
	for slot = 1, 8 do
		local index = entries[slot]
		if type(index) == "number" then
			local info = { getInfo(index) }
			local name = info[1]
			local skillLine = tonumber(info[7])
			if type(name) == "string" and name ~= "" and skillLine and skillLine > 0 then
				local rank = tonumber(info[3]) or 0
				local maxSkill = tonumber(info[4]) or 0
				out[#out + 1] = {
					slot = slot,
					skillLine = skillLine,
					name = name,
					skill = rank,
					maxSkill = maxSkill > 0 and maxSkill or 375,
				}
			end
		end
	end
	return out
end

--- The professions of the player, in GetProfessions order: { slot, skillLine, name, skill, maxSkill }.
--- nil when the client has no profession API or the call fails (nothing is guessed or invented).
---@return table[]|nil
function PlayerSkills.Professions()
	local getProfessions, getInfo = _G.GetProfessions, _G.GetProfessionInfo
	if type(getProfessions) ~= "function" or type(getInfo) ~= "function" then
		return nil
	end
	local ok, list = Agio.SafeCall("core", "skills.professions", ReadProfessions, getProfessions, getInfo)
	if not ok or type(list) ~= "table" then
		return nil
	end
	return list
end

return PlayerSkills
