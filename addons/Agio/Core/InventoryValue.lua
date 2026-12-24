-- Agio.InventoryValue: the valued owned stock of the whole account: one total and one row per character. It is the one
-- place where the inventory becomes units and gold: the Dashboard "valued inventory" table reads it. Counts come from
-- Agio.Inventory only (sources picked by the inventorySources preference), value comes from Agio.PriceEngine.ValueUnits
-- only. A value with no price is 0 here; the caller shows it as "—".
-- Spec: docs/spec/01-CORE-API.md, section "Inventory contract", and docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Value = {}
Agio.InventoryValue = Value

local function Clock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

-- Display name of a registry key: "Name-Realm" when the registry knows the character, else the key itself.
---@return table<string, string> names  charKey -> display name
local function DisplayNames()
	local names = {}
	if Agio.Characters and type(Agio.Characters.GetAll) == "function" then
		for _, rec in ipairs(Agio.Characters.GetAll()) do
			local name = rec.name or rec.key
			if rec.realm and rec.realm ~= "" then
				name = name .. "-" .. rec.realm
			end
			names[rec.key] = name
		end
	end
	return names
end

-- The units and the value (reference price, unpriced items count 0) of one set of totals.
---@return number units, number copper
local function Summarize(totals)
	local copper = Agio.PriceEngine.ValueUnits(totals)
	local units = 0
	for _, n in pairs(totals) do
		units = units + n
	end
	return units, copper
end

--- The valued inventory of the account: every character with a snapshot, and the logged-in character even without one
--- (its bags and bank are read live). Characters are sorted by value (highest first), then by name.
---@return table result  { total = { units, copper }, characters = { charKey, name, units, copper }[] }
function Value.Read()
	local t0 = Clock()
	local names = DisplayNames()
	local Inv = Agio.Inventory

	local keys, seen = {}, {}
	for _, snap in ipairs(Inv.GetCharacters()) do
		keys[#keys + 1] = snap.charKey
		seen[snap.charKey] = true
	end
	local me = Agio.Characters and type(Agio.Characters.GetCurrentKey) == "function" and Agio.Characters.GetCurrentKey()
	if me and not seen[me] then
		keys[#keys + 1] = me
	end

	local characters = {}
	for _, key in ipairs(keys) do
		local units, copper = Summarize(Inv.GetTotals({ scope = "character", charKey = key }))
		characters[#characters + 1] = { charKey = key, name = names[key] or key or "", units = units, copper = copper }
	end
	table.sort(characters, function(a, b)
		if a.copper ~= b.copper then
			return a.copper > b.copper
		end
		return a.name:lower() < b.name:lower()
	end)

	local units, copper = Summarize(Inv.GetTotals({ scope = "account" }))
	Agio.Log("debug", "inventory", "value.read", "Valued the inventory", {
		characters = #characters,
		duration = Clock() - t0,
	})
	return { total = { units = units, copper = copper }, characters = characters }
end

return Value
