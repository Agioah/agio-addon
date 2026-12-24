-- Agio.InventoryStatus: the visible text of the owned-stock status of Agio.Inventory rows. Every consumer (the account
-- tooltip, the side chart line, the Dashboard inventory table and the accounting "En inventario" column) states a
-- stale or missing source the same way, with its age. Pure: it reads the rows it is given and no client API.
--
-- Rows are the ones of Agio.Inventory.GetBreakdown: { charKey, source, enabled, count, ts,
-- ageSec, complete, stale }. A disabled source is never reported; a source with ts = nil was never captured.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Status = {}
Agio.InventoryStatus = Status

local NS = "inventory_status"
local DAY_SEC = 86400
local HOUR_SEC = 3600
local ORDER = { bags = 1, bank = 2, mail = 3, auction = 4 }

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register(NS, {
		source_bags = { es = "bolsas", en = "bags" },
		source_bank = { es = "banco", en = "bank" },
		source_mail = { es = "correo", en = "mail" },
		source_auction = { es = "subasta", en = "auction" },
		age_days = { es = "hace %d días", en = "%d days ago" },
		age_day = { es = "hace 1 día", en = "1 day ago" },
		age_hours = { es = "hace %d h", en = "%d h ago" },
		age_minutes = { es = "hace %d min", en = "%d min ago" },
		stale_line = { es = "%s: %s", en = "%s: %s" },
		incomplete_line = { es = "%s: incompleto", en = "%s: incomplete" },
		missing_line = { es = "sin datos: %s", en = "no data: %s" },
	})
end

local function T(key, ...)
	return Agio.Strings.T(NS, key, ...)
end

--- The name of a source in the current language.
---@param source string
---@return string
function Status.SourceName(source)
	return T("source_" .. tostring(source))
end

--- An age in seconds as a short text ("hace 3 días", "3 h ago", ...).
---@param sec number
---@return string
function Status.AgeText(sec)
	local s = math.max(0, tonumber(sec) or 0)
	local days = math.floor(s / DAY_SEC)
	if days >= 2 then
		return T("age_days", days)
	end
	if days == 1 then
		return T("age_day")
	end
	local hours = math.floor(s / HOUR_SEC)
	if hours >= 1 then
		return T("age_hours", hours)
	end
	return T("age_minutes", math.max(1, math.floor(s / 60)))
end

--- The lines that state the stale, incomplete and missing enabled sources of the rows: one line per stale source (its
--- oldest age), one per incomplete source, and one line listing the sources never captured. Empty when all is current.
---@param rows table[]
---@return string[] lines
function Status.Notes(rows)
	local staleAge, incomplete, missing = {}, {}, {}
	for i = 1, #(rows or {}) do
		local row = rows[i]
		if row.enabled then
			if row.ts == nil then
				missing[row.source] = true
			else
				if row.stale then
					local age = tonumber(row.ageSec) or 0
					if staleAge[row.source] == nil or age > staleAge[row.source] then
						staleAge[row.source] = age
					end
				end
				if row.complete == false then
					incomplete[row.source] = true
				end
			end
		end
	end

	local lines = {}
	local names = {}
	for name in pairs(ORDER) do
		names[#names + 1] = name
	end
	table.sort(names, function(a, b)
		return ORDER[a] < ORDER[b]
	end)
	for _, name in ipairs(names) do
		if staleAge[name] then
			lines[#lines + 1] = T("stale_line", Status.SourceName(name), Status.AgeText(staleAge[name]))
		end
	end
	for _, name in ipairs(names) do
		if incomplete[name] then
			lines[#lines + 1] = T("incomplete_line", Status.SourceName(name))
		end
	end
	local missingNames = {}
	for _, name in ipairs(names) do
		if missing[name] then
			missingNames[#missingNames + 1] = Status.SourceName(name)
		end
	end
	if #missingNames > 0 then
		lines[#lines + 1] = T("missing_line", table.concat(missingNames, ", "))
	end
	return lines
end

return Status
