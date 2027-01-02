local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.PriceDates: the one comparison of the dates of two sources of prices (docs/spec/02, "Which source answers a house").
-- A date is { hour = UTC hour key, day = UTC day key }, with the fields the source has. Two dates are compared in the finest
-- unit that both have, so a day without an hour neither wins nor loses against an hour of the same day.

local PriceDates = {}
Agio.PriceDates = PriceDates

local HOURS_PER_DAY = 24

---@class AgioPriceDate
---@field hour number|nil  unix seconds // 3600
---@field day number|nil  unix seconds // 86400

--- Days since 1970-01-01 (UTC) of a "YYYY-MM-DD" text: the day key of the pricebook. nil for any other text.
---@param text any
---@return number|nil
function PriceDates.DayOfIso(text)
	if type(text) ~= "string" then
		return nil
	end
	local y, m, d = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if not y then
		return nil
	end
	y, m, d = tonumber(y), tonumber(m), tonumber(d)
	if m < 1 or m > 12 or d < 1 or d > 31 then
		return nil
	end
	-- Civil date to day count, proleptic Gregorian calendar, the year starting in March.
	if m <= 2 then
		y = y - 1
	end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

---@param date AgioPriceDate
---@return number|nil
local function DayOf(date)
	return date.day or (date.hour and math.floor(date.hour / HOURS_PER_DAY)) or nil
end

--- Whether `a` is strictly newer than `b`. false when they are equal or cannot be compared (one has no date).
---@param a AgioPriceDate
---@param b AgioPriceDate
---@return boolean
function PriceDates.IsNewer(a, b)
	if a.hour and b.hour then
		return a.hour > b.hour
	end
	local dayA, dayB = DayOf(a), DayOf(b)
	return dayA ~= nil and dayB ~= nil and dayA > dayB
end

return PriceDates
