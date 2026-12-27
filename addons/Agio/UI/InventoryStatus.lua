-- Agio.InventoryStatus: the names of the owned-stock sources and the age text of Agio.Inventory rows. Pure: it reads the
-- values it is given and no client API.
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

return Status
