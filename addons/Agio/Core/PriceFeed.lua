local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.PriceFeed: the live auction prices of this visit and the windows subscribed to them. A source publishes the prices
-- it read (a browse, a search answer, a refresh batch or a Full Scan) and never knows who shows them; each open window is
-- told only about its own items, and only when their price moved.
-- * Live() holds the last price read of each item in the open house: item key -> copper, 0 when a search found no offer,
--   nil when the item was not read. It is one shared table, emptied in place when the open house changes and when a Full
--   Scan stores its prices (Agio.PriceEngine answers for every item from then on). It keeps no history: the stores do.
-- * A window hears about a change once per frame at most (or once per `interval`). A closed window does no work: when it
--   is shown again it hears one "anything may have changed" if a change was missed meanwhile.

local PriceFeed = {}
Agio.PriceFeed = PriceFeed

local LOG = "prices.feed"

---@class AgioPriceFeedOptions
---@field frame table|nil          the window: open while it is visible; its OnShow delivers what it missed
---@field isOpen (fun(): boolean)|nil  replaces the visibility of `frame`
---@field onChange fun(keys: string[]|nil)  the changed items the window uses; nil when any item may have changed
---@field uses (fun(key: string): boolean)|nil  true for an item the window's numbers use; every item without it
---@field usesHouse (fun(houseKey: string): boolean)|nil  the houses the window reads; every house without it
---@field interval number|nil      seconds between two deliveries (0: the next frame)
---@field everyReading boolean|nil also told about a reading that left the price as it was (a window that shows its age)
---@field readsOnShow boolean|nil  the window reads its prices again by itself on each show

---@class AgioPriceFeedSubscription
---@field name string
---@field opts AgioPriceFeedOptions
---@field pending table<string, boolean>
---@field all boolean
---@field queued boolean
---@field missed boolean

local live = {} ---@type table<string, number>
local subscriptions = {} ---@type AgioPriceFeedSubscription[]

---@param sub AgioPriceFeedSubscription
---@return boolean
local function IsOpen(sub)
	local opts = sub.opts
	if opts.isOpen then
		return opts.isOpen() == true
	end
	local frame = opts.frame
	if not frame then
		return true
	end
	if type(frame.IsVisible) == "function" then
		return frame:IsVisible() == true
	end
	return frame:IsShown() == true
end

---@param sub AgioPriceFeedSubscription
local function Deliver(sub)
	sub.queued = false
	local all, pending = sub.all, sub.pending
	sub.all, sub.pending = false, {}
	if not all and next(pending) == nil then
		return
	end
	if not IsOpen(sub) then
		sub.missed = true
		return
	end
	if all then
		Agio.Log("debug", LOG, "deliver", "Prices delivered to an open window", { window = sub.name, items = "all" })
		Agio.SafeCall(LOG, "deliver." .. sub.name, sub.opts.onChange, nil)
		return
	end
	local keys = {}
	for key in pairs(pending) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	Agio.Log("debug", LOG, "deliver", "Prices delivered to an open window", { window = sub.name, items = #keys })
	Agio.SafeCall(LOG, "deliver." .. sub.name, sub.opts.onChange, keys)
end

---@param sub AgioPriceFeedSubscription
local function Queue(sub)
	if sub.queued then
		return
	end
	sub.queued = true
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		timer.After(sub.opts.interval or 0, function()
			Deliver(sub)
		end)
	else
		Deliver(sub)
	end
end

---@param sub AgioPriceFeedSubscription
---@param houseKey string|nil
---@return boolean
local function ReadsHouse(sub, houseKey)
	local usesHouse = sub.opts.usesHouse
	return houseKey == nil or usesHouse == nil or usesHouse(houseKey) == true
end

-- Every item of a house may have changed.
---@param houseKey string|nil
local function NotifyAll(houseKey)
	for i = 1, #subscriptions do
		local sub = subscriptions[i]
		if ReadsHouse(sub, houseKey) then
			if IsOpen(sub) then
				sub.all = true
				Queue(sub)
			else
				sub.missed = true
			end
		end
	end
end

--- Subscribes a window to the live prices. A window subscribes once, when it is built.
---@param name string  the window, for the log
---@param opts AgioPriceFeedOptions
function PriceFeed.Subscribe(name, opts)
	assert(type(name) == "string" and type(opts) == "table" and type(opts.onChange) == "function",
		"PriceFeed.Subscribe(name, { onChange = fn, ... })")
	---@type AgioPriceFeedSubscription
	local sub = { name = name, opts = opts, pending = {}, all = false, queued = false, missed = false }
	subscriptions[#subscriptions + 1] = sub
	local frame = opts.frame
	if frame and type(frame.HookScript) == "function" then
		frame:HookScript("OnShow", function()
			if not sub.missed then
				return
			end
			sub.missed = false
			if not opts.readsOnShow then
				sub.all = true
				Queue(sub)
			end
		end)
	end
end

--- Publishes the prices read in the open house.
---@param prices table<string, number>  item key -> copper; 0 when a search found no offer
---@param source string  "browse" | "search" | "refresh"
function PriceFeed.Publish(prices, source)
	local AH = Agio.AH
	local houseKey = AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
	local moved, read, changed = {}, 0, 0
	for key, value in pairs(prices) do
		local copper = tonumber(value)
		if type(key) == "string" and copper and copper >= 0 then
			read = read + 1
			moved[key] = live[key] ~= copper
			if moved[key] then
				changed = changed + 1
				live[key] = copper
			end
		end
	end
	if read == 0 then
		return
	end
	Agio.Log("debug", LOG, "publish", "Live prices published", { source = source, read = read, changed = changed })
	for i = 1, #subscriptions do
		local sub = subscriptions[i]
		local opts = sub.opts
		if (changed > 0 or opts.everyReading) and ReadsHouse(sub, houseKey) then
			if IsOpen(sub) then
				local wanted = false
				for key, didMove in pairs(moved) do
					if (didMove or opts.everyReading) and (opts.uses == nil or opts.uses(key) == true) then
						sub.pending[key] = true
						wanted = true
					end
				end
				if wanted then
					Queue(sub)
				end
			else
				sub.missed = true
			end
		end
	end
end

--- The last price read of each item in the open house (see the top of the file). Read only: a source calls Publish.
---@return table<string, number>
function PriceFeed.Live()
	return live
end

--- Forgets the live prices (the table stays the same one).
---@param reason string
function PriceFeed.ClearLive(reason)
	if next(live) == nil then
		return
	end
	for key in pairs(live) do
		live[key] = nil
	end
	Agio.Log("debug", LOG, "live.cleared", "Live prices forgotten", { reason = reason })
end

--- Offline tests: delivers now what waits for the next frame.
function PriceFeed.FlushForTests()
	for i = 1, #subscriptions do
		if subscriptions[i].queued then
			Deliver(subscriptions[i])
		end
	end
end

--- Offline tests: no live price and no subscription until the returned function puts the subscriptions back.
---@return function restore
function PriceFeed.SwapForTests()
	local saved = subscriptions
	PriceFeed.ClearLive("tests")
	subscriptions = {}
	return function()
		PriceFeed.ClearLive("tests")
		subscriptions = saved
	end
end

Agio.Events.On(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED, function(payload)
	-- Readings with item keys arrive through Publish; a payload without keys is a whole house (a Full Scan).
	if type(payload) ~= "table" or payload.keys ~= nil then
		return
	end
	PriceFeed.ClearLive("fullscan")
	NotifyAll(payload.house)
end)

Agio.Events.On("AH_HOUSE_CHANGED", function()
	-- The windows read the prices of the house now open by themselves on this event.
	PriceFeed.ClearLive("house_changed")
end)
