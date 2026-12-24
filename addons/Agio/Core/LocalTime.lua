-- Agio.LocalTime: the local calendar of the client. Every module that groups time by day (the accounting, the Dashboard)
-- reads it from here: the local time zone's offset from UTC (daylight saving included), the local day number and the
-- local midnight. Without a date function (the offline tests on a bare Lua) the clock is UTC.
local Agio = _G.Agio or {}
_G.Agio = Agio

local SECONDS_PER_DAY = 86400
local LocalTime = {}
Agio.LocalTime = LocalTime

-- Seconds the local time zone is ahead of UTC at `sec`. Both clocks show the same instant, so their time of day
-- differs by exactly that offset; a difference outside -12 h .. +14 h is a day wrap.
---@param sec number
---@return number
function LocalTime.OffsetSec(sec)
	if type(_G.date) ~= "function" then
		return 0
	end
	local l = _G.date("*t", sec)
	local u = _G.date("!*t", sec)
	if type(l) ~= "table" or type(u) ~= "table" then
		return 0
	end
	local diff = (l.hour * 3600 + l.min * 60 + l.sec) - (u.hour * 3600 + u.min * 60 + u.sec)
	if diff > 14 * 3600 then
		diff = diff - SECONDS_PER_DAY
	elseif diff < -12 * 3600 then
		diff = diff + SECONDS_PER_DAY
	end
	return diff
end

-- Local day number of an instant.
---@param sec number
---@return number
function LocalTime.DayOf(sec)
	return math.floor((sec + LocalTime.OffsetSec(sec)) / SECONDS_PER_DAY)
end

-- The instant at which the local day holding `sec` begins.
---@param sec number
---@return number
function LocalTime.Midnight(sec)
	local localSec = sec + LocalTime.OffsetSec(sec)
	return sec - (localSec % SECONDS_PER_DAY)
end

-- Local date of an instant as text ("" when the client has no date function or the instant is not positive).
---@param sec number|nil
---@return string
function LocalTime.DateText(sec)
	if type(sec) ~= "number" or sec <= 0 or type(_G.date) ~= "function" then
		return ""
	end
	-- tostring: the date format always gives a string (the client's date with a format never returns a table).
	return tostring(_G.date("%d/%m/%Y", sec))
end

-- Local time of day of an instant as "HH:MM" ("" when the client has no date function or the instant is not positive).
---@param sec number|nil
---@return string
function LocalTime.TimeText(sec)
	if type(sec) ~= "number" or sec <= 0 or type(_G.date) ~= "function" then
		return ""
	end
	-- tostring: the date format always gives a string (the client's date with a format never returns a table).
	return tostring(_G.date("%H:%M", sec))
end

-- Local hour of an instant as "HH:00" ("" when the client has no date function or the instant is not positive).
---@param sec number|nil
---@return string
function LocalTime.HourText(sec)
	if type(sec) ~= "number" or sec <= 0 or type(_G.date) ~= "function" then
		return ""
	end
	-- tostring: the date format always gives a string (the client's date with a format never returns a table).
	return tostring(_G.date("%H:00", sec))
end

-- A running time in seconds as "hh:mm:ss" (the hours are not capped at 24). Negative or missing values count as 0.
---@param seconds number|nil
---@return string
function LocalTime.DurationText(seconds)
	local s = math.max(0, math.floor(tonumber(seconds) or 0))
	return string.format("%02d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end

-- The period keys of the accounting Dashboard, shortest first. There is no longer period: the longest view is 90 days, whatever the
-- data retention keeps (Core/DataRetention.lua).
LocalTime.PERIODS = { "1D", "7D", "30D", "90D" }
-- Days back of each rolling period. "1D" (Hoy) is the local day and has its own cutoff (below).
local PERIOD_DAYS = { ["1D"] = 0, ["7D"] = 7, ["30D"] = 30, ["90D"] = 90 }

--- The period a typed or stored key stands for: a known key is itself, an unknown key reads as "30D", as the Dashboard
--- always treated it.
---@param period string|nil
---@return string key  "1D" | "7D" | "30D" | "90D"
function LocalTime.NormalizePeriod(period)
	return PERIOD_DAYS[period] and period or "30D"
end

--- Days back of a period (0 for "1D"), after NormalizePeriod.
---@param period string|nil
---@return number days
function LocalTime.PeriodDays(period)
	return PERIOD_DAYS[LocalTime.NormalizePeriod(period)]
end

--- First instant of a period of the Dashboard: "1D" starts at local midnight of `nowSec`, the others are rolling windows
--- back from it. The key is normalized (see NormalizePeriod).
---@param period string|nil "1D" | "7D" | "30D" | "90D"
---@param nowSec number
---@return number cutoff
function LocalTime.PeriodCutoff(period, nowSec)
	local key = LocalTime.NormalizePeriod(period)
	if key == "1D" then
		return LocalTime.Midnight(nowSec)
	end
	return nowSec - PERIOD_DAYS[key] * SECONDS_PER_DAY
end

return LocalTime
