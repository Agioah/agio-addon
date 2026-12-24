-- Pure helpers for craft-profit math and filtering.
-- No frame or WoW API dependencies so they can be unit-tested offline (tests/run.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local CraftMath = {}
Agio.MODULES.CraftMath = CraftMath

-- Deposit table (copper per auction, per item). Classic rules: 1s per 24h per item for
-- common items with a 5s flat minimum; here it is expressed as a per-item, per-hour rate.
local DEPOSIT_PER_ITEM_PER_DAY = 100

-- Item name for a plan row: the shared resolver (HubNames), or the placeholder when it is not loaded.
---@param id number|nil
---@return string|nil
local function NameOfItem(id)
	local names = Agio.MODULES and Agio.MODULES.HubNames
	return names and names.Name(id) or "?"
end

---@param n number|string|nil
---@return number
local function Floor(n)
	return math.floor((tonumber(n) or 0) + 0.5)
end

--- Net copper after the AH cut. cutRate is a fraction (0.05 = 5 %); nil is the cut of the open house (Agio.Money,
--- read live). Uses the shared 1-copper rule (Agio.Money.NetAfterCut) so every profit path rounds the same way.
---@param value number
---@param cutRate number|nil
---@return number
function CraftMath.NetAfterCut(value, cutRate)
	local v = math.floor(tonumber(value) or 0)
	if v <= 0 then
		return 0
	end
	local rate = tonumber(cutRate)
	local pct = rate ~= nil and rate * 100 or nil
	return Agio.Money.NetAfterCut(v, pct)
end

--- True when the Guide and Route must collapse to the "at max" state: the profession is at its
--- maximum skill and the Dashboard preference "hide at max" is on. The Hub itself still opens.
---@param skill number
---@param maxSkill number
---@param hideAtMax boolean|nil
---@return boolean
function CraftMath.PlanHidden(skill, maxSkill, hideAtMax)
	if hideAtMax ~= true then
		return false
	end
	local max = tonumber(maxSkill) or 0
	return max > 0 and (tonumber(skill) or 0) >= max
end

---@param hours number|nil
---@return number 2, 8 or 24
function CraftMath.NormalizeDepositHours(hours)
	local h = tonumber(hours) or 8
	if h <= 2 then
		return 2
	end
	if h >= 24 then
		return 24
	end
	return 8
end

---@param itemCount number
---@param hours number|nil
---@param ratePerItemPerDay number|nil
---@return number
function CraftMath.Deposit(itemCount, hours, ratePerItemPerDay)
	local n = math.max(0, math.floor(tonumber(itemCount) or 0))
	if n == 0 then
		return 0
	end
	local h = CraftMath.NormalizeDepositHours(hours)
	local rate = tonumber(ratePerItemPerDay) or DEPOSIT_PER_ITEM_PER_DAY
	-- Minimum 5 silver per posted stack, like Blizzard's AH.
	local cost = math.ceil(n * rate * (h / 24))
	if cost < 500 then
		cost = 500
	end
	return cost
end

--- Full sale evaluation for one craft batch.
---@param input table { materialsCost, outputQty, unitSalePrice, hours, cutRate }
---@return table
function CraftMath.EvaluateSale(input)
	input = type(input) == "table" and input or {}
	local materialsCost = math.max(0, tonumber(input.materialsCost) or 0)
	local qty = math.max(1, math.floor(tonumber(input.outputQty) or 1))
	local unitSale = math.max(0, tonumber(input.unitSalePrice) or 0)
	local hours = CraftMath.NormalizeDepositHours(input.hours)
	local gross = Floor(unitSale * qty)
	local net = CraftMath.NetAfterCut(gross, input.cutRate)
	local deposit = CraftMath.Deposit(qty, hours)
	local profit = net - deposit - materialsCost
	local profitPct = 0
	if materialsCost > 0 then
		profitPct = (profit / materialsCost) * 100
	end
	return {
		outputQty = qty,
		unitSalePrice = unitSale,
		gross = gross,
		net = net,
		deposit = deposit,
		depositHours = hours,
		materialsCost = materialsCost,
		profit = profit,
		profitPct = profitPct,
		totalCost = materialsCost + deposit,
		complete = (unitSale > 0),
	}
end

-- Weights used by the three guide modes: cheapest / fastest / least farming.
local MODE_WEIGHTS = {
	cheapest = { cost = 1.0, crafts = 0.05, reagents = 0.0 },
	fastest = { cost = 0.10, crafts = 1.0, reagents = 0.0 },
	least_farming = { cost = 0.20, crafts = 0.10, reagents = 1.0 },
}

---@param mode string|nil
---@return string
function CraftMath.NormalizeMode(mode)
	local m = tostring(mode or "cheapest")
	if MODE_WEIGHTS[m] then
		return m
	end
	return "cheapest"
end

---@param mode string|nil
---@return table
function CraftMath.GetModeWeights(mode)
	return MODE_WEIGHTS[CraftMath.NormalizeMode(mode)]
end

--- Deterministic rank score for a recipe option. Lower is better.
---@param option table { cost, crafts, reagents }
---@param mode string|nil
---@return number
function CraftMath.RankScore(option, mode)
	option = type(option) == "table" and option or {}
	local w = CraftMath.GetModeWeights(mode)
	local cost = math.max(0, tonumber(option.cost) or 0) / 10000
	local crafts = math.max(0, tonumber(option.crafts) or 0)
	local reagents = math.max(0, tonumber(option.reagents) or 0)
	return (cost * w.cost) + (crafts * w.crafts) + (reagents * w.reagents)
end

--- Shared state of a plan, used by the Guide header.
---@param steps table[]
---@param currentSkill number
---@param targetSkill number
---@return table
function CraftMath.SummarizePlan(steps, currentSkill, targetSkill)
	local list = type(steps) == "table" and steps or {}
	local totalCost = 0
	local totalCrafts = 0
	local craftSteps = 0
	local trainerVisits = 0
	for i = 1, #list do
		local st = list[i]
		if st.kind == "trainer" then
			trainerVisits = trainerVisits + 1
		else
			craftSteps = craftSteps + 1
			totalCrafts = totalCrafts + math.max(0, tonumber(st.crafts) or 0)
			totalCost = totalCost + math.max(0, tonumber(st.cost or st.totalCost) or 0)
		end
	end
	local cur = math.max(0, tonumber(currentSkill) or 0)
	local target = math.max(cur, tonumber(targetSkill) or cur)
	return {
		steps = #list,
		craftSteps = craftSteps,
		trainerVisits = trainerVisits,
		totalCrafts = totalCrafts,
		totalCost = totalCost,
		fromSkill = cur,
		toSkill = target,
		reached = (cur >= target and target > 0),
	}
end

--- Recipe rows sorted by their signed gain (Ganancia, the `gain` field): a copy, largest first when
--- descending. Ties keep the name order, so the result does not depend on table order.
---@param rows table[]
---@param descending boolean|nil
---@return table[]
function CraftMath.SortRowsByGain(rows, descending)
	local out = {}
	local list = type(rows) == "table" and rows or {}
	for i = 1, #list do
		out[i] = list[i]
	end
	table.sort(out, function(a, b)
		local ga, gb = tonumber(a.gain) or 0, tonumber(b.gain) or 0
		if ga ~= gb then
			if descending == false then
				return ga < gb
			end
			return ga > gb
		end
		return tostring(a.name or "") < tostring(b.name or "")
	end)
	return out
end

--- Aggregates a plan's reagents into a shopping list, sorted by gold spent.
---@param steps table[]
---@return table[]
function CraftMath.AggregatePlanReagents(steps)
	local list = type(steps) == "table" and steps or {}
	local byID = {}
	for i = 1, #list do
		local st = list[i]
		if st.kind ~= "trainer" and type(st.reagents) == "table" then
			local crafts = math.max(1, tonumber(st.crafts) or 1)
			for j = 1, #st.reagents do
				local r = st.reagents[j]
				local id = tonumber(r.itemID)
				if id and id > 0 then
					local entry = byID[id]
					if not entry then
						entry = {
							itemID = id,
							itemKey = "i:" .. tostring(id),
							name = r.name or NameOfItem(id),
							qty = 0,
							unitCost = tonumber(r.unitCost) or 0,
							costSource = r.costSource or "ah",
							isVendorItem = r.isVendorItem == true,
							steps = 0,
						}
						byID[id] = entry
					end
					entry.qty = entry.qty + ((tonumber(r.qty) or 1) * crafts)
					entry.steps = entry.steps + 1
				end
			end
		end
	end
	local out = {}
	for _, entry in pairs(byID) do
		entry.totalCost = entry.unitCost * entry.qty
		out[#out + 1] = entry
	end
	table.sort(out, function(a, b)
		if a.totalCost ~= b.totalCost then
			return a.totalCost > b.totalCost
		end
		return a.itemID < b.itemID
	end)
	return out
end

--- Normalizes a raw recipe DB row into the flat shape the Hub uses.
---@param spellID number
---@param rec table
---@return table|nil
function CraftMath.NormalizeRecipe(spellID, rec)
	local id = tonumber(spellID)
	if not id or type(rec) ~= "table" then
		return nil
	end
	local reagents = {}
	local src = type(rec.reagents) == "table" and rec.reagents or {}
	for i = 1, #src do
		local r = src[i]
		local rid = tonumber(r.itemID)
		if rid and rid > 0 then
			reagents[#reagents + 1] = {
				itemID = rid,
				itemKey = "i:" .. tostring(rid),
				qty = math.max(1, math.floor(tonumber(r.quantity) or 1)),
			}
		end
	end
	local outID = nil
	local outQty = 1
	if type(rec.output) == "table" then
		outID = tonumber(rec.output.itemID)
		outQty = math.max(1, math.floor(tonumber(rec.output.quantity) or 1))
	end
	return {
		spellID = id,
		professionID = tonumber(rec.skillLine),
		reagents = reagents,
		outputItemID = outID,
		outputQty = outQty,
	}
end

return CraftMath
