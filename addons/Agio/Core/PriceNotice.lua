-- Public price update notice for other addons: coalesces HOUSE_PRICES_UPDATED per house and source and emits
-- EventRegistry:TriggerEvent("Agio.PricesUpdated", house, source) 1 s after the last event of that pair.
local Agio = _G.Agio or {}
_G.Agio = Agio

local PriceNotice = {}
Agio.PriceNotice = PriceNotice

local EVENT_NAME = "Agio.PricesUpdated"
local COALESCE_SEC = 1
local LOG = "prices.notice"

local pendingGen = {}

local function OnHousePricesUpdated(payload)
	if type(payload) ~= "table" then
		return
	end
	local house = payload.house
	local source = payload.source
	if type(house) ~= "string" or type(source) ~= "string" then
		return
	end
	local registry = rawget(_G, "EventRegistry")
	local timer = _G.C_Timer
	if type(registry) ~= "table" or type(registry.TriggerEvent) ~= "function" then
		return
	end
	if type(timer) ~= "table" or type(timer.After) ~= "function" then
		return
	end
	local key = house .. ":" .. source
	local gen = (pendingGen[key] or 0) + 1
	pendingGen[key] = gen
	timer.After(COALESCE_SEC, function()
		if pendingGen[key] ~= gen then
			return
		end
		pendingGen[key] = nil
		local reg = rawget(_G, "EventRegistry")
		if type(reg) ~= "table" or type(reg.TriggerEvent) ~= "function" then
			return
		end
		Agio.SafeCall(LOG, "trigger", reg.TriggerEvent, reg, EVENT_NAME, house, source)
	end)
end

if Agio.Events and type(Agio.Events.On) == "function" then
	local eventKey = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED) or "HOUSE_PRICES_UPDATED"
	Agio.Events.On(eventKey, OnHousePricesUpdated)
end

function PriceNotice.ResetForTests()
	pendingGen = {}
end

return PriceNotice
