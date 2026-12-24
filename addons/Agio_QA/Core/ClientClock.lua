-- The clock of the QA tests (development build only). While a test runs, Agio.Client.Time and Agio.Client.ServerTime answer
-- the fixed capture clock of the design prototype (Data/PrototypeSamples.lua, capture.epochSeconds), so the sample data and
-- every date the screens draw from the clock are the same on every run and in every language. The swap is on the fields of
-- Agio.Client only: the client's own time() and GetServerTime are never written. The tester's Swap puts both back at
-- Teardown.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local ClientClock = {}
QA.ClientClock = ClientClock

local LOG = "qa"

--- The fixed capture instant in seconds, the prototype's clock (qa-prototype-map.json "capture").
---@return number
function ClientClock.Epoch()
	return QA.PrototypeSamples.capture.epochSeconds
end

--- Puts the fixed clock in place. Called by the tester (QA.RunTest) with its swap, which keeps the real values for Teardown.
---@param swap fun(owner: table, key: any, value: any)
---@return integer swapped the number of Agio.Client functions swapped
function ClientClock.Install(swap)
	local client = Agio.Client
	if type(client) ~= "table" then
		return 0
	end
	local epoch = ClientClock.Epoch()
	swap(client, "Time", function()
		return epoch
	end)
	swap(client, "ServerTime", function()
		return epoch
	end)
	Agio.Log("debug", LOG, "clock.install", "QA clock in place", { epoch = epoch })
	return 2
end

return ClientClock
