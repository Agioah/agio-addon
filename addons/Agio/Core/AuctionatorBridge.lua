local Agio = _G.Agio or {}
_G.Agio = Agio

-- Compatibility bridge (Agio.AuctionatorBridge) for the API surface published by Auctionator:
-- Auctionator.API.v1 and Auctionator.State.FullScanFrameRef. Third-party add-ons look up this surface; the calls are
-- implemented by the generic Agio.AuctionApi. The bridge is skipped when another implementation already provides it.
local Bridge = {}
Agio.AuctionatorBridge = Bridge

-- The public global namespace of the compatibility surface.
local SURFACE_NAME = "Auctionator"
local SCAN_COMPLETE_EVENT = "incremental_scan_complete"
Bridge.SURFACE_NAME = SURFACE_NAME

local eventsSubscribed = false
local busListeners = {}
local busSources = {}

local function Surface()
	return _G[SURFACE_NAME]
end

local function PublishScanComplete()
	local Api = Agio.AuctionApi
	if not Api or type(Api.SnapshotScanRows) ~= "function" then
		return
	end
	local root = Surface()
	if type(root) ~= "table" or type(root.EventBus) ~= "table" then
		return
	end
	local events = type(root.IncrementalScan) == "table" and root.IncrementalScan.Events or nil
	local scanEvent = type(events) == "table" and events.ScanComplete or SCAN_COMPLETE_EVENT
	local list = busListeners[scanEvent]
	if type(list) ~= "table" or #list == 0 then
		return
	end
	local rows = Api.SnapshotScanRows()
	if type(rows) == "table" and #rows > 0 then
		root.EventBus:Fire(Bridge, scanEvent, rows)
	end
end

local function HasOtherSurface()
	local loaded = _G.C_AddOns and _G.C_AddOns.IsAddOnLoaded and _G.C_AddOns.IsAddOnLoaded(SURFACE_NAME)
	if loaded == nil and _G.IsAddOnLoaded then
		loaded = _G.IsAddOnLoaded(SURFACE_NAME)
	end
	if loaded then
		return true
	end
	local root = Surface()
	local api = type(root) == "table" and type(root.API) == "table" and root.API.v1 or nil
	if api and not api._isAgioBridge then
		return true
	end
	return false
end

--- Installs the compatibility surface unless another implementation is loaded. Returns true when installed.
---@return boolean installed
function Bridge.Install()
	local Api = Agio.AuctionApi
	if not Api then
		return false
	end
	if HasOtherSurface() then
		if Agio.Log then
			Agio.Log("info", "bridge.auction", "skip", "Another auction API implementation is loaded; bridge disabled")
		end
		return false
	end

	local root = Surface()
	local hadBridge = type(root) == "table" and type(root.API) == "table" and type(root.API.v1) == "table"
		and root.API.v1._isAgioBridge == true
	if not hadBridge then
		Api.ClearListenersForTests()
		busListeners = {}
		busSources = {}
	end

	root = type(root) == "table" and root or {}
	_G[SURFACE_NAME] = root
	root.API = type(root.API) == "table" and root.API or {}
	root.State = type(root.State) == "table" and root.State or {}
	root.IncrementalScan = type(root.IncrementalScan) == "table" and root.IncrementalScan or {}
	local incScan = root.IncrementalScan
	incScan.Events = type(incScan.Events) == "table" and incScan.Events or {}
	if incScan.Events.ScanComplete == nil then
		incScan.Events.ScanComplete = SCAN_COMPLETE_EVENT
	end

	local eventBus = {
		_isAgioBridge = true,
	}
	function eventBus:Register(listener, eventList)
		if type(listener) ~= "table" or type(listener.ReceiveEvent) ~= "function" or type(eventList) ~= "table" then
			return self
		end
		for i = 1, #eventList do
			local eventName = eventList[i]
			if type(eventName) == "string" and eventName ~= "" then
				local list = busListeners[eventName]
				if not list then
					list = {}
					busListeners[eventName] = list
				end
				local exists = false
				for j = 1, #list do
					if list[j] == listener then
						exists = true
						break
					end
				end
				if not exists then
					list[#list + 1] = listener
				end
			end
		end
		return self
	end
	function eventBus:Unregister(listener, eventList)
		if type(listener) ~= "table" or type(eventList) ~= "table" then
			return self
		end
		for i = 1, #eventList do
			local eventName = eventList[i]
			local list = type(eventName) == "string" and busListeners[eventName] or nil
			if type(list) == "table" then
				for j = #list, 1, -1 do
					if list[j] == listener then
						table.remove(list, j)
					end
				end
				if #list == 0 then
					busListeners[eventName] = nil
				end
			end
		end
		return self
	end
	function eventBus:RegisterSource(source, name)
		if source ~= nil and type(name) == "string" then
			busSources[source] = name
		end
		return self
	end
	function eventBus:Fire(_, eventName, ...)
		if type(eventName) ~= "string" then
			return self
		end
		local list = busListeners[eventName]
		if type(list) ~= "table" or #list == 0 then
			return self
		end
		local snapshot = {}
		for i = 1, #list do
			snapshot[i] = list[i]
		end
		for i = 1, #snapshot do
			local listener = snapshot[i]
			if type(listener) == "table" and type(listener.ReceiveEvent) == "function" then
				if Agio.SafeCall then
					Agio.SafeCall("bridge.auction", "eventbus.fire", listener.ReceiveEvent, listener, eventName, ...)
				else
					local ok, err = pcall(listener.ReceiveEvent, listener, eventName, ...)
					if not ok and Agio.Log then
						Agio.Log("error", "bridge.auction", "eventbus.failed", "Auctionator EventBus listener failed", {
							event = eventName,
							error = tostring(err),
						})
					end
				end
			end
		end
		return self
	end
	root.EventBus = eventBus

	-- The full scan surface: CanInitiate mirrors Api.CanScan and InitiateScan starts Api.StartScan.
	local fullScanRef = {}
	function fullScanRef:CanInitiate()
		return Api.CanScan() == true
	end
	function fullScanRef:InitiateScan()
		local ok, reason = Api.StartScan()
		if not ok then
			error("The full scan cannot start: " .. tostring(reason), 2)
		end
		return true
	end
	root.State.FullScanFrameRef = fullScanRef

	local v1 = {
		_isAgioBridge = true,
	}

	--- Auctionator.API.v1.GetAuctionPriceByItemID contract. Returns the reference price in copper.
	function v1.GetAuctionPriceByItemID(_, itemID)
		return Api.Price(itemID)
	end
	--- Item link form of Auctionator.API.v1.GetAuctionPriceByItemID.
	function v1.GetAuctionPriceByItemLink(_, itemLink)
		return Api.Price(itemLink)
	end
	--- Auctionator.API.v1.GetAuctionAgeByItemID contract: age in days of the reference price.
	function v1.GetAuctionAgeByItemID(_, itemID)
		return Api.Age(itemID)
	end
	--- Item link form of Auctionator.API.v1.GetAuctionAgeByItemID.
	function v1.GetAuctionAgeByItemLink(_, itemLink)
		return Api.Age(itemLink)
	end
	--- Auctionator.API.v1.GetVendorPriceByItemID contract: NPC vendor sell price in copper.
	function v1.GetVendorPriceByItemID(_, itemID)
		return Api.VendorPrice(itemID)
	end
	--- Item link form of Auctionator.API.v1.GetVendorPriceByItemID.
	function v1.GetVendorPriceByItemLink(_, itemLink)
		return Api.VendorPrice(itemLink)
	end
	--- Auctionator.API.v1.GetDisenchantPriceByItemID contract (no value in this implementation).
	function v1.GetDisenchantPriceByItemID(_, itemID)
		return Api.DisenchantPrice(itemID)
	end
	--- Item link form of Auctionator.API.v1.GetDisenchantPriceByItemID.
	function v1.GetDisenchantPriceByItemLink(_, itemLink)
		return Api.DisenchantPrice(itemLink)
	end
	--- Auctionator.API.v1.RegisterForDBUpdate contract: the callback runs when a Full Scan stored its prices.
	function v1.RegisterForDBUpdate(_, callback)
		Api.OnUpdate(callback)
	end
	--- Auctionator.API.v1.ConvertToSearchString contract.
	function v1.ConvertToSearchString(_, term)
		return Api.ConvertTerm(nil, term)
	end
	--- Auctionator.API.v1.CreateShoppingList contract: creates or replaces a named shopping list.
	function v1.CreateShoppingList(caller, name, terms)
		local ok, result = Api.CreateShoppingList(caller, name, terms)
		if not ok then
			error(tostring(result or "shopping list refused"), 2)
		end
		return true
	end
	--- Auctionator.API.v1.DeleteShoppingList contract: removes a shopping list by name.
	function v1.DeleteShoppingList(caller, name)
		return Api.DeleteShoppingList(caller, name)
	end
	--- Auctionator.API.v1.MultiSearch contract: searches a list of item names.
	function v1.MultiSearch(caller, names)
		return Api.MultiSearch(caller, names)
	end
	--- Auctionator.API.v1.MultiSearchAdvanced contract: searches a list of structured terms.
	function v1.MultiSearchAdvanced(_, searches)
		return Api.SearchTerms(searches)
	end

	root.API.v1 = v1

	if Agio.Log then
		Agio.Log("info", "bridge.auction", "installed", "Auction API bridge installed")
	end

	if not eventsSubscribed and Agio.Events and type(Agio.Events.On) == "function" then
		eventsSubscribed = true
		-- Other add-ons process the whole price list on every announcement, so only a Full Scan that ended "done" is
		-- announced: never opening the Auction House or loading the price history.
		Agio.Events.On("FULL_SCAN_FINISHED", function(payload)
			if type(payload) == "table" and payload.outcome == "done" then
				Api.NotifyUpdate()
				PublishScanComplete()
			end
		end)
	end
	return true
end

Bridge.Install()
