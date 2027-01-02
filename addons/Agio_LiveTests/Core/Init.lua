-- Entry point for Agio_LiveTests (development only).
-- Registers only `/ag qa` (and `/agio qa`) via Agio.RegisterSlashCommand.
-- Registers zero events at login so idle cost is minimal.

local _, LT = ...
LT = LT or {}

_G.AgioLiveTests = LT

local function Register()
	local agio = _G.Agio
	if not agio or type(agio.RegisterSlashCommand) ~= "function" then
		return false
	end
	return agio.RegisterSlashCommand("qa", function(arg)
		return LT.Runner.HandleCommand(arg)
	end, nil, function()
		return LT.Strings.T("help_line")
	end)
end

Register()
