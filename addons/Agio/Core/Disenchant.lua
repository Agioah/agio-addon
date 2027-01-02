local Agio = _G.Agio or {}
_G.Agio = Agio

-- Disenchant value (Agio.Disenchant): the expected value of disenchanting an item, from the reference table
-- (Data/DisenchantYields.lua) until the player's own measured data reaches MEASURED_AT disenchants in the group, then from
-- the measured data (Core/DisenchantLearning.lua). No frames and no timers. Prices only through Agio.PriceEngine
-- (market price only). The result carries the value, the state, the sample count and the skill; the per-material rows
-- are internal to the value math.
-- Spec: docs/spec/08-PROFESSIONS-HUB.md.
--
-- Group key: "<build>:<classID>:<quality>:<band>", where build is the full client build string (ItemCatalog.ClientBuild),
-- so a game update starts new groups by itself (proposal decision 15).
-- States: "ineligible" (not disenchantable, no line), "off" (client build outside the reference gate, no line),
-- "measured" (own data, 20 or more disenchants), "estimated" (reference row), "nodata" (no row and not enough own data).

local Disenchant = {}
Agio.Disenchant = Disenchant

local MEASURED_AT = 20

-- Reference rows by "classID:quality:band", built on first use (the table is static).
local referenceIndex = nil

local function ReferenceIndex()
	if referenceIndex then
		return referenceIndex
	end
	referenceIndex = {}
	local rows = Agio.DisenchantYields and Agio.DisenchantYields.rows or {}
	for i = 1, #rows do
		local row = rows[i]
		referenceIndex[row.classID .. ":" .. row.quality .. ":" .. row.band] = row
	end
	return referenceIndex
end

--- The DB2 band of an item level for a quality ("5-15", "61-99"; the bands are the same for weapons and armor).
---@param itemLevel number
---@param quality number 2 uncommon, 3 rare, 4 epic
---@return string|nil band nil when no band covers the level (for example an epic below 40)
function Disenchant.Band(itemLevel, quality)
	local list = Agio.DisenchantYields and Agio.DisenchantYields.bands and Agio.DisenchantYields.bands[quality]
	if type(itemLevel) ~= "number" or not list then
		return nil
	end
	for i = 1, #list do
		local lo, hi = list[i]:match("^(%d+)%-(%d+)$")
		if itemLevel >= tonumber(lo) and itemLevel <= tonumber(hi) then
			return list[i]
		end
	end
	return nil
end

-- The Enchanting skill line (the profession that disenchants).
local ENCHANTING_SKILL_LINE = 333

--- The Enchanting skill needed to disenchant an item of this level and quality (the public Classic rule, data in
--- Data/DisenchantYields.lua `skillRules`).
---@param itemLevel number
---@param quality number 2 uncommon, 3 rare, 4 epic
---@return number|nil skill nil when no public row covers the level
function Disenchant.RequiredSkill(itemLevel, quality)
	local rules = Agio.DisenchantYields and Agio.DisenchantYields.skillRules and Agio.DisenchantYields.skillRules[quality]
	if type(itemLevel) ~= "number" or not rules then
		return nil
	end
	for i = 1, #rules do
		local rule = rules[i]
		if itemLevel >= rule[1] and itemLevel <= rule[2] then
			return rule[3]
		end
	end
	return nil
end

---@param build string full client build, for example "1.60.1.71139"
---@param classID number
---@param quality number
---@param band string
---@return string key "build:classID:quality:band"
function Disenchant.Key(build, classID, quality, band)
	return build .. ":" .. classID .. ":" .. quality .. ":" .. band
end

-- Market price of a material (Agio.PriceEngine, GetReference with market = true: the market value, else the latest lowest),
-- nil when the item has no price.
local function MarketPrice(materialId)
	local market = Agio.PriceEngine.GetReference("i:" .. materialId, { market = true })
	if type(market) == "number" and market > 0 then
		return market
	end
	return nil
end

-- skill: { required, player } when the item has a public skill row, player nil when the player does not know Enchanting.
local function Result(state, value, count, skill)
	return { state = state, value = value, count = count, skill = skill }
end

-- Sum of unit amounts x price over the material rows; nil as soon as one material has no price.
local function ValueOf(rows, unitAmount)
	local sum = 0
	for i = 1, #rows do
		local row = rows[i]
		if row.price == nil then
			return nil
		end
		sum = sum + unitAmount(row) * row.price
	end
	return math.floor(sum + 0.5)
end

local function MeasuredRows(group)
	local rows = {}
	for materialId, seen in pairs(group.seen) do
		if seen > 0 then
			rows[#rows + 1] = {
				material = materialId,
				chance = seen / group.count,
				min = group.min[materialId],
				max = group.max[materialId],
				price = MarketPrice(materialId),
				seen = seen,
			}
		end
	end
	-- The most frequent material first; a tie keeps the lower item id first, so the order is the same on every call.
	table.sort(rows, function(a, b)
		if a.seen ~= b.seen then
			return a.seen > b.seen
		end
		return a.material < b.material
	end)
	return rows
end

local function ReferenceRows(ref)
	local rows = {}
	for i = 1, #ref.rows do
		local r = ref.rows[i]
		rows[i] = { material = r[1], chance = r[2] / 100, min = r[3], max = r[4], price = MarketPrice(r[1]) }
	end
	return rows
end

--- The disenchant value of an item.
---@param itemId number
---@return table result { state, value (copper, nil when unknown), count (disenchants of the group), skill }; skill is
---  { required, player } (player nil when the player does not know Enchanting), or nil when no public row covers the
---  item level
function Disenchant.Describe(itemId)
	local Catalog = Agio.ItemCatalog
	if not Catalog then
		return Result("ineligible", nil, 0)
	end
	local ok, _, rec = Catalog.IsDisenchantable(itemId)
	if not ok then
		return Result("ineligible", nil, 0)
	end

	local build = Catalog.ClientBuild and Catalog.ClientBuild()
	local gate = Agio.DisenchantYields and Agio.DisenchantYields.build or ""
	if type(build) ~= "string" or build:sub(1, #gate) ~= gate then
		return Result("off", nil, 0)
	end

	local skill = nil
	local required = Disenchant.RequiredSkill(rec.itemLevel, rec.quality)
	if required then
		local rank = Agio.PlayerSkills and Agio.PlayerSkills.Rank and Agio.PlayerSkills.Rank(ENCHANTING_SKILL_LINE)
		skill = { required = required, player = rank }
	end

	local band = Disenchant.Band(rec.itemLevel, rec.quality)
	local key = band and Disenchant.Key(build, rec.classID, rec.quality, band) or nil
	local learning = Agio.DisenchantLearning
	local group = key and learning and learning.GetGroup and learning.GetGroup(key) or nil
	local count = group and group.count or 0

	if group and count >= MEASURED_AT then
		local rows = MeasuredRows(group)
		local value = ValueOf(rows, function(row)
			return (group.total[row.material] or 0) / count
		end)
		return Result("measured", value, count, skill)
	end

	local ref = band and ReferenceIndex()[rec.classID .. ":" .. rec.quality .. ":" .. band] or nil
	if ref and ref.rows then
		local rows = ReferenceRows(ref)
		local value = ValueOf(rows, function(row)
			return row.chance * (row.min + row.max) / 2
		end)
		return Result("estimated", value, count, skill)
	end

	return Result("nodata", nil, count, skill)
end

--- The expected material rows of an item for display (reuses the same reference/measured logic as Describe).
---@param itemId number
---@return table[] rows { { material, chance, min, max, price, seen? }, ... }
---@return string source "measured" | "estimated" | "nodata" | "ineligible" | "off"
function Disenchant.ExpectedMaterials(itemId)
	local Catalog = Agio.ItemCatalog
	if not Catalog then
		return {}, "ineligible"
	end
	local ok, _, rec = Catalog.IsDisenchantable(itemId)
	if not ok then
		return {}, "ineligible"
	end

	local build = Catalog.ClientBuild and Catalog.ClientBuild()
	local gate = Agio.DisenchantYields and Agio.DisenchantYields.build or ""
	if type(build) ~= "string" or build:sub(1, #gate) ~= gate then
		return {}, "off"
	end

	local band = Disenchant.Band(rec.itemLevel, rec.quality)
	local key = band and Disenchant.Key(build, rec.classID, rec.quality, band) or nil
	local learning = Agio.DisenchantLearning
	local group = key and learning and learning.GetGroup and learning.GetGroup(key) or nil
	local count = group and group.count or 0

	if group and count >= MEASURED_AT then
		return MeasuredRows(group), "measured"
	end

	local ref = band and ReferenceIndex()[rec.classID .. ":" .. rec.quality .. ":" .. band] or nil
	if ref and ref.rows then
		return ReferenceRows(ref), "estimated"
	end

	return {}, "nodata"
end

return Disenchant
