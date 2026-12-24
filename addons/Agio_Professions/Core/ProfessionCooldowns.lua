local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- Profession cooldowns of the current character, for the Alts tab (the ENFRIAMIENTO column of Professions > Alts).
-- When the profession window shows (TRADE_SKILL_SHOW) or its recipe list changes (TRADE_SKILL_LIST_UPDATE), each learned
-- recipe of the open profession is asked for its cooldown with C_TradeSkillUI.GetRecipeCooldown. The cooldown still running
-- longest is saved on the character record (Agio.Characters.SetProfessionCooldown, keyed by the profession's skill line);
-- when no recipe is cooling down the stored cooldown of that profession is cleared. Only the open profession is read, so only
-- its skill line changes, and a profession the character has not saved is never guessed at.
local ProfessionCooldowns = {}
Agio.MODULES.ProfessionCooldowns = ProfessionCooldowns

local LOG = "prof.cooldowns"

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

---@return number seconds the client clock (0 when the client has no time function)
local function Now()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

--- The skill line of the profession open in the trade skill window: the saved profession with the same name as the
--- window's profession. nil (nothing is guessed) when the client has no such call, the window names no profession, or
--- the character has not saved that profession.
---@return number|nil skillLine
---@return string|nil name
function ProfessionCooldowns.OpenSkillLine()
	local ts = _G.C_TradeSkillUI
	if not ts or type(ts.GetBaseProfessionInfo) ~= "function" then
		return nil, nil
	end
	local ok, info = Agio.SafeCall(LOG, "baseInfo", ts.GetBaseProfessionInfo)
	if not ok or type(info) ~= "table" or type(info.professionName) ~= "string" or info.professionName == "" then
		return nil, nil
	end
	local chars = Agio.Characters
	if not chars or type(chars.GetProfessions) ~= "function" then
		return nil, info.professionName
	end
	local saved = chars.GetProfessions()
	for i = 1, #saved do
		local p = saved[i]
		if p.name == info.professionName and tonumber(p.skillLine) then
			return tonumber(p.skillLine), info.professionName
		end
	end
	return nil, info.professionName
end

--- The learned recipe whose cooldown runs longest. A recipe that still has a charge left is craftable, so it does not
--- count as cooling down. A recipe whose read fails is logged by Agio.SafeCall and skipped.
---@return table|nil best { recipeID, remaining, daily } or nil when no recipe is cooling down
---@return string|nil reason "no_api" when the cooldown call or the recipe list is missing
function ProfessionCooldowns.LongestCooldown()
	local model = Agio.MODULES.AdvisorModel
	local ts = _G.C_TradeSkillUI
	if type(model) ~= "table" or type(model.RecipeIDs) ~= "function" or not ts or type(ts.GetRecipeCooldown) ~= "function" then
		return nil, "no_api"
	end
	local ids = model.RecipeIDs(false)
	local best = nil
	for i = 1, #ids do
		local id = ids[i]
		local ok, cooldown, daily, charges, maxCharges = Agio.SafeCall(LOG, "recipeCooldown", ts.GetRecipeCooldown, id)
		if ok then
			local remaining = tonumber(cooldown) or 0
			if (tonumber(maxCharges) or 0) > 0 and (tonumber(charges) or 0) > 0 then
				remaining = 0
			end
			if remaining > 0 and (not best or remaining > best.remaining) then
				best = { recipeID = id, remaining = remaining, daily = daily == true }
			end
		end
	end
	return best, nil
end

--- Reads the open profession's cooldown from the client and saves it on the current character. Returns true when the
--- stored cooldown was set or cleared, false when nothing was written (no open profession, no client API, or the same
--- cooldown is already stored).
---@return boolean changed
function ProfessionCooldowns.Capture()
	local started = Clock()
	local skillLine, name = ProfessionCooldowns.OpenSkillLine()
	if not skillLine then
		Agio.Log("debug", LOG, "no_skill_line", "The open profession is not one of the character's saved professions", {
			profession = name or "",
		}, Duration(started))
		return false
	end
	local best, reason = ProfessionCooldowns.LongestCooldown()
	if reason then
		Agio.Log("debug", LOG, "no_api", "The client has no recipe cooldown call or recipe list", { skillLine = skillLine }, Duration(started))
		return false
	end
	local chars = Agio.Characters
	if type(chars) ~= "table" or type(chars.SetProfessionCooldown) ~= "function" then
		return false
	end
	local now = Now()
	if best then
		local readyAt = now + best.remaining
		local stored = chars.GetProfessionCooldown(nil, skillLine, now)
		if stored and stored.recipeID == best.recipeID and math.abs((tonumber(stored.readyAt) or 0) - readyAt) <= 2 then
			return false
		end
		local saved = chars.SetProfessionCooldown(nil, skillLine, {
			startedAt = now,
			duration = best.remaining,
			readyAt = readyAt,
			recipeID = best.recipeID,
		})
		Agio.Log("info", LOG, "set", "Profession cooldown read from the profession window", {
			skillLine = skillLine,
			recipeID = best.recipeID,
			remaining = math.floor(best.remaining),
			daily = best.daily,
			saved = saved,
		}, Duration(started))
		return saved == true
	end
	local removed = chars.ClearProfessionCooldown(nil, skillLine)
	if removed then
		Agio.Log("info", LOG, "clear", "No recipe of the profession is cooling down: the stored cooldown is cleared", {
			skillLine = skillLine,
		}, Duration(started))
	end
	return removed == true
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE" }) do
		Agio.Events.RegisterWoWEvent(ev, function()
			Agio.SafeCall(LOG, "event." .. ev, ProfessionCooldowns.Capture)
		end)
	end
end

return ProfessionCooldowns
