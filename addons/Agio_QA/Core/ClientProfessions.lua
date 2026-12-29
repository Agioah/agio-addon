-- The profession calls of the client (development build only), as the profit advisor reads them (Agio_Professions): the open
-- profession's recipes (C_TradeSkillUI.GetAllRecipeIDs, GetRecipeInfo, GetRecipeSchematic, GetRecipeSourceText,
-- GetRecipeCooldown, GetBaseProfessionInfo) and the player's professions (GetProfessions, GetProfessionInfo). While a QA test
-- runs they answer the prototype's recipes (Core/Fixtures.lua, Data/PrototypeSamples.lua), so every run shows the same list.
--
-- The advisor reads these functions from the client's globals, not through an Agio table, so the swap is on the fields of
-- C_TradeSkillUI (the table the client keeps, as the Auction House tests swap C_AuctionHouse) and on the two global functions.
-- Teardown puts every one of them back (the tester's Swap). Two calls never reach the client during a QA test:
-- C_TradeSkillUI.OpenTradeSkill (it would open a profession in the player's window) and C_TradeSkillUI.CraftRecipe (it would
-- craft). Both are refused here and logged once per call, as BlockAuctionWrites refuses the auction writes.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local ClientProfessions = {}
QA.ClientProfessions = ClientProfessions

local LOG = "qa"
local DEFAULT_PROFESSION = "Sastrería"
-- The player's profession slots of GetProfessions (1, 2, 5 and 6 hold a profession with recipes, see AdvisorModel). The
-- prototype's advisor lists five professions; the client allows two primary ones and cooking, so the first two primaries and
-- cooking are the slots that answer.
local SLOTS = { [1] = "Alquimia", [2] = "Sastrería", [5] = "Cocina" }
local SLOT_ORDER = { 1, 2, 5 }
local SKILL = 300

--- Logs one refused call (the name only) and answers the refusal.
---@param name string
local function Refuse(name)
	Agio.Log("warn", LOG, "profession.blocked", "QA sample data: profession call refused", { call = name })
	return nil
end

--- The C_TradeSkillUI functions of one open profession, answered from the prototype's recipes. A recipe of another profession
--- (or an id the prototype does not list) answers nil: the client is never asked about it.
---@param prof string the open profession (Spanish name)
---@return table api the functions and the blocked calls
local function Api(prof)
	local F = QA.Fixtures
	local line = F.ProfessionLine(prof)
	local ids = F.ProfessionRecipeIDs(prof)
	local function RecordOf(id)
		local n = tonumber(id)
		local rec = n and F.ProfessionRecipe(n) or nil
		if rec and rec.prof == prof then
			return rec
		end
		return nil
	end
	return {
		GetBaseProfessionInfo = function()
			return {
				professionID = line,
				professionName = F.ProfessionNameOf(prof),
				skillLevel = SKILL,
				maxSkillLevel = SKILL,
			}
		end,
		GetAllRecipeIDs = function()
			local out = {}
			for i = 1, #ids do
				out[i] = ids[i]
			end
			return out
		end,
		GetRecipeInfo = function(id)
			local rec = RecordOf(id)
			if not rec then
				return nil
			end
			return {
				recipeID = rec.id,
				name = F.RecipeNameOf(rec),
				learned = rec.known == true,
				learnedSkill = rec.skill,
				-- A recipe without a product answers its own icon (a QA enchant); the others answer none here.
				icon = F.RecipeIconOf(rec),
				-- An unknown recipe (it has a source) answers its source type.
				sourceType = rec.source and F.RecipeSourceType(rec) or nil,
			}
		end,
		GetRecipeSourceText = function(id)
			local rec = RecordOf(id)
			return rec and F.RecipeSourceOf(rec) or nil
		end,
		GetRecipeSchematic = function(id)
			local rec = RecordOf(id)
			return rec and F.RecipeSchematicOf(rec) or nil
		end,
		GetRecipeCooldown = function()
			return nil
		end,
		GetRecipeRequirements = function()
			return {}
		end,
		OpenTradeSkill = function()
			return Refuse("OpenTradeSkill")
		end,
		CraftRecipe = function()
			return Refuse("CraftRecipe")
		end,
	}
end

--- Puts the prototype's profession calls in place. Called by the tester's catalogue helper (Core/Catalog.lua) with its swap,
--- which keeps the real references for Teardown. prof is the open profession (default Sastrería, the prototype's).
---@param swap fun(owner: table, key: any, value: any)
---@param prof string|nil
---@return integer swapped the number of functions swapped
function ClientProfessions.Install(swap, prof)
	local F = QA.Fixtures
	if not F or not F.ProfessionRecipeIDs then
		return 0
	end
	prof = prof or DEFAULT_PROFESSION
	local n = 0
	local ts = _G.C_TradeSkillUI
	if type(ts) ~= "table" then
		-- The client has no profession namespace (a stub): the advisor finds its calls on a table the test provides.
		swap(_G, "C_TradeSkillUI", {})
		ts = _G.C_TradeSkillUI
	end
	local api = Api(prof)
	for name, fn in pairs(api) do
		swap(ts, name, fn)
		n = n + 1
	end

	-- The teaching items of the prototype's recipes: the table the addon reads for a recipe's item (Data/RecipeItems.lua), so
	-- the QA recipes are sold on the Auction House as the prototype shows them. Teardown puts the real table back.
	if Agio.RecipeItems then
		local taught = {}
		for _, id in ipairs(F.ProfessionRecipeIDs(prof)) do
			local rec = F.ProfessionRecipe(id)
			local item = rec and F.RecipeItemIDOf(rec)
			if item then
				taught[id] = item
			end
		end
		swap(Agio.RecipeItems, "BY_SPELL", taught)
		n = n + 1
	end

	-- The player's professions: the list the advisor's picker reads (AdvisorModel.CraftProfessions) and the Alts section.
	swap(_G, "GetProfessions", function()
		return 1, 2, nil, nil, 5, nil
	end)
	swap(_G, "GetProfessionInfo", function(index)
		local name = SLOTS[index]
		if not name then
			return nil
		end
		local line = F.ProfessionLine(name)
		return F.ProfessionNameOf(name), F.ProfessionIcon(name), SKILL, SKILL, 0, 0, line
	end)
	n = n + 2
	Agio.Log("debug", LOG, "profession.install", "QA profession calls in place", { profession = prof, functions = n })
	return n
end

--- The slots of the player's professions in the order the picker lists them (for the tests that read the list).
---@return string[] names Spanish names, in the GetProfessions order
function ClientProfessions.Slots()
	local out = {}
	for i = 1, #SLOT_ORDER do
		out[i] = SLOTS[SLOT_ORDER[i]]
	end
	return out
end

return ClientProfessions
