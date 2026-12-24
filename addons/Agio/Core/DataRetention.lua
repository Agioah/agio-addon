local Agio = _G.Agio or {}
_G.Agio = Agio

-- The data retention preference (AgioDB.dataRetention): how long Agio_Accounting and Agio_Farm keep their movements and
-- their farm sessions. One of "30D" | "60D" | "90D" | "180D" | "365D" | "forever" (default "365D"). "forever" keeps everything.
-- The modules read it at purge time (their login purge), so a shorter value deletes the older records at the next login.
-- This file owns the choices, the default, the days of a choice and the validation (Sanitize, used by Config); the
-- schema declares the preference with the default and Sanitize (Core/ConfigSchema.lua).
---@class AgioDataRetention
---@field FOREVER string
---@field DEFAULT string
---@field CHOICES string[]
local DataRetention = {}
Agio.DataRetention = DataRetention

DataRetention.FOREVER = "forever"
DataRetention.DEFAULT = "365D"
-- The choices in the order the window and the Welcome show them.
DataRetention.CHOICES = { "30D", "60D", "90D", "180D", "365D", DataRetention.FOREVER }

local DAYS = { ["30D"] = 30, ["60D"] = 60, ["90D"] = 90, ["180D"] = 180, ["365D"] = 365 }
local IS_CHOICE = {}
for i = 1, #DataRetention.CHOICES do
	IS_CHOICE[DataRetention.CHOICES[i]] = true
end

--- The default choice ("365D").
---@return string
function DataRetention.Defaults()
	return DataRetention.DEFAULT
end

--- Whether a value is one of the choices.
---@param value any
---@return boolean
function DataRetention.IsChoice(value)
	return IS_CHOICE[value] == true
end

--- The validated value of the preference: a choice as it is; any other saved value falls back to the default and is logged
--- as warn (Config.Sanitize). A missing value (a fresh profile) takes the default without a log.
---@param value any
---@return string
function DataRetention.Sanitize(value)
	if IS_CHOICE[value] then
		return value
	end
	if value ~= nil then
		Agio.Log("warn", "config", "dataRetention.invalid", "Data retention value is not valid, the default is used", {
			value = type(value) == "string" and value:sub(1, 16) or type(value),
		})
	end
	return DataRetention.DEFAULT
end

--- The days a choice keeps, or nil for "forever" (nothing is purged). A value that is not a choice counts as the default.
---@param choice any
---@return integer|nil
function DataRetention.Days(choice)
	if choice == DataRetention.FOREVER then
		return nil
	end
	return DAYS[choice] or DAYS[DataRetention.DEFAULT]
end

return DataRetention
