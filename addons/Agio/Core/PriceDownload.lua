local Agio = _G.Agio or {}
_G.Agio = Agio

-- The price download preference (AgioDB.priceDownload): how much price history Agio Sync keeps for the addon, and for which
-- items and auction houses. It is the input of Agio Sync (it reads the saved table from the SavedVariables file), so its
-- names are a contract: { version = 1, historyRange = "30D", historyItems = "own", houses = { neutral = true, other = false } }.
--   historyRange  "none" | "1D" | "7D" | "14D" | "30D" | "60D" | "90D"
--   historyItems  "own" (the items the player is relevant to, see Core/HistoryWanted.lua) | "all"
--   houses        neutral (Blackwater) and other (the other faction's house): booleans. The player's own faction house is
--                 always downloaded and is not in the table.
-- This file owns the ranges, the presets, the defaults, the validation (Sanitize, used by Config) and the memory estimate.
-- The schema declares the preference with Defaults() and Sanitize (Core/ConfigSchema.lua, Core/Config.lua).
---@class AgioPriceDownload
---@field VERSION integer
---@field RANGES string[]
---@field ITEMS string[]
---@field COST table
---@field PRESET_ORDER string[]
local PriceDownload = {}
Agio.PriceDownload = PriceDownload

PriceDownload.VERSION = 1

-- The history ranges in order, "none" first: a range is downloaded when it is not longer than historyRange.
PriceDownload.RANGES = { "none", "1D", "7D", "14D", "30D", "60D", "90D" }
PriceDownload.ITEMS = { "own", "all" }

local RANK = {}
for i = 1, #PriceDownload.RANGES do
	RANK[PriceDownload.RANGES[i]] = i - 1
end
local ITEMS_SET = { own = true, all = true }

-- Memory cost constants (approximate). The rows and the items are those of the in-game memory report of 2026-12-16: the own house
-- had 55,146 rows, Blackwater 29,163 and the other faction 54,643; the history had 7,796 items with data for "all". The sizes are
-- those of the compact form (Core/PriceRows.lua), measured offline with invented data of that size: about 26 bytes per row, and for
-- the history about 35 % of the 13.5 bytes per point that the report gave for the raw text, plus about 0.06 KB per item. While
-- a new download is being packed the raw one is in memory too. 1D keeps 24 hourly points; 7D and longer keep 48 (24 hourly and
-- 24 six-hour buckets); a daily range adds one point per day. Sizes in KB unless stated; the total is shown in MB (1 MB = 1024 KB).
PriceDownload.COST = {
	ownPricesMB = 1.4, -- the own faction's current prices: always downloaded
	neutralPricesMB = 0.7, -- Blackwater's current prices
	otherPricesMB = 1.4, -- the other faction's current prices
	pointKB = 0.0047, -- one history point (hourly, bucket or daily)
	itemKB = 0.06, -- the fixed cost of one item's history string
	allItems = 7800, -- the items of "all" (the items the history has data for)
	ownItems = 500, -- the items of "own" (the typical count the player is relevant to)
}

-- The history points of each range: the hourly part (24 for 1D, 48 from 7D on) plus one point per day of a daily range.
local RANGE_POINTS = { ["1D"] = 24, ["7D"] = 48, ["14D"] = 48 + 14, ["30D"] = 48 + 30, ["60D"] = 48 + 60, ["90D"] = 48 + 90 }

-- The presets of the Welcome step, in their order: Light (the default), Recommended, Full.
PriceDownload.PRESET_ORDER = { "light", "recommended", "full" }
local PRESETS = {
	light = { historyRange = "7D", historyItems = "own", houses = { neutral = false, other = false } },
	recommended = { historyRange = "30D", historyItems = "own", houses = { neutral = true, other = false } },
	full = { historyRange = "90D", historyItems = "all", houses = { neutral = true, other = true } },
}

-- A fresh table of one preset entry (the same value PriceDownload.Preset returns for its name).
---@param p table
---@return table
local function FromPreset(p)
	return {
		version = PriceDownload.VERSION,
		historyRange = p.historyRange,
		historyItems = p.historyItems,
		houses = { neutral = p.houses.neutral, other = p.houses.other },
	}
end

--- A fresh table of the default value: the "Light" preset (7D, own items, no other house).
---@return table
function PriceDownload.Defaults()
	return FromPreset(PRESETS.light)
end

--- A fresh table of a preset (light, recommended or full), or nil for an unknown name.
---@param name string
---@return table|nil
function PriceDownload.Preset(name)
	local p = PRESETS[name]
	if not p then
		return nil
	end
	return FromPreset(p)
end

--- Whether a value equals a preset (the same three choices and the houses), so the window can mark it as the one chosen.
---@param value table|nil
---@param name string
---@return boolean
function PriceDownload.IsPreset(value, name)
	local p = PRESETS[name]
	if not p or type(value) ~= "table" or type(value.houses) ~= "table" then
		return false
	end
	return value.historyRange == p.historyRange and value.historyItems == p.historyItems
		and value.houses.neutral == p.houses.neutral and value.houses.other == p.houses.other
end

--- Whether a chart range is downloaded for a historyRange: it is not longer than it. "none" downloads no range.
---@param historyRange string
---@param range string  "1D" | "7D" | "14D" | "30D" | "60D" | "90D"
---@return boolean
function PriceDownload.RangeDownloaded(historyRange, range)
	local have, want = RANK[historyRange], RANK[range]
	return have ~= nil and want ~= nil and have > 0 and want <= have
end

-- The validated value. `onInvalid(field, raw)` is called for every saved field that is not valid (it takes the default).
-- A missing field (a fresh profile, a table written before the field existed) takes its default without a call.
local function Clean(value, onInvalid)
	local defaults = PriceDownload.Defaults()
	local src = type(value) == "table" and value or {}
	local function invalid(field, raw)
		if onInvalid then
			onInvalid(field, raw)
		end
	end
	if value ~= nil and type(value) ~= "table" then
		invalid("priceDownload", value)
	end

	local range = src.historyRange
	if range == nil then
		range = defaults.historyRange
	elseif RANK[range] == nil then
		invalid("historyRange", range)
		range = defaults.historyRange
	end

	local items = src.historyItems
	if items == nil then
		items = defaults.historyItems
	elseif not ITEMS_SET[items] then
		invalid("historyItems", items)
		items = defaults.historyItems
	end

	local houses = { neutral = defaults.houses.neutral, other = defaults.houses.other }
	if src.houses ~= nil and type(src.houses) ~= "table" then
		invalid("houses", src.houses)
	elseif type(src.houses) == "table" then
		for _, name in ipairs({ "neutral", "other" }) do
			local v = src.houses[name]
			if type(v) == "boolean" then
				houses[name] = v
			elseif v ~= nil then
				invalid("houses." .. name, v)
			end
		end
	end

	return { version = PriceDownload.VERSION, historyRange = range, historyItems = items, houses = houses }
end

--- The validated value of the preference: an unknown value falls back to its default and is logged as warn (Config.Sanitize).
---@param value any
---@return table
function PriceDownload.Sanitize(value)
	return Clean(value, function(field, raw)
		Agio.Log("warn", "config", "priceDownload.invalid", "Price download value is not valid, the default is used", {
			field = field,
			value = type(raw) == "string" and raw:sub(1, 16) or type(raw),
		})
	end)
end

--- The memory estimate of a choice in its two parts, in MB (floats): `pricesMB` is the current prices of the houses the choice
--- downloads (the own faction always), `historyMB` is the price history. The choice is validated first, without a log; a choice
--- that is not valid is estimated with its defaults.
---@param choice table|nil
---@return { pricesMB: number, historyMB: number }
function PriceDownload.EstimateParts(choice)
	local c = Clean(choice, nil)
	local cost = PriceDownload.COST
	local pricesMB = cost.ownPricesMB
	if c.houses.neutral then
		pricesMB = pricesMB + cost.neutralPricesMB
	end
	if c.houses.other then
		pricesMB = pricesMB + cost.otherPricesMB
	end
	local items = (c.historyItems == "all") and cost.allItems or cost.ownItems
	local kb = 0
	local points = RANGE_POINTS[c.historyRange]
	if points then
		kb = items * (cost.itemKB + points * cost.pointKB)
	end
	return { pricesMB = pricesMB, historyMB = kb / 1024 }
end

--- The memory estimate of a choice, in MB: the sum of its two parts (EstimateParts).
---@param choice table|nil
---@return number
function PriceDownload.EstimateMB(choice)
	local parts = PriceDownload.EstimateParts(choice)
	return parts.pricesMB + parts.historyMB
end

--- The two parts rounded to whole MB, as the windows show them ("Current prices ~30 MB, History ~1 MB"). A history above zero
--- and below 1 MB has `historyBelowMB` set (the window shows "<1 MB" for it); "none" has no history and reads "0 MB".
---@param choice table|nil
---@return { pricesMB: integer, historyMB: integer, historyBelowMB: boolean }
function PriceDownload.EstimateRoundedParts(choice)
	local parts = PriceDownload.EstimateParts(choice)
	return {
		pricesMB = math.floor(parts.pricesMB + 0.5),
		historyMB = math.floor(parts.historyMB + 0.5),
		historyBelowMB = parts.historyMB > 0 and parts.historyMB < 1,
	}
end

return PriceDownload
