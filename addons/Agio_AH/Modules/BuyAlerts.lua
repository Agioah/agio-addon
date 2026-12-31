local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- BuyAlerts: pure price-alert rule for buy list items (#222).
-- Fires an in-game toast only (never the bell) when a live price read in the open Auction House
-- (search, refresh, or Full Scan) is at or below the player's target unit price (`alertCopper`).
-- Once per drop: arms again only after the item has been read above its target.
-- Never buys and never sends a search (its one request: the player's own auctions, once per visit), and ignores saved, imported or synced prices, the player's
-- own auctions, other item variants, and stack totals.
-- With no alert set, scans pay no extra work; with alerts set, each row does one table lookup and only the rows of an
-- alerted item read their seller and link.
local BuyAlerts = {}
Agio.MODULES.BuyAlerts = BuyAlerts

local LOG = "ah.alerts"
local TOAST_SEC = 6

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("buyalerts", {
		alert_single = {
			es = "%s bajó a %s (tu aviso: %s).",
			en = "%s dropped to %s (your alert: %s).",
		},
		alert_many = {
			es = "%d objetos bajaron a tu precio.",
			en = "%d items dropped to your price.",
		},
	})
end

local MAX_COPPER = (Agio.Money and Agio.Money.MAX_COPPER) or 99999999999

---@type table<number, number|number[]>
local targets = {}
-- The once-per-drop state of each house (AH.GetOpenHouseKey), kept until the client is reloaded.
---@type table<string, table<number, boolean|table<number, boolean>>>
local firedByHouse = {}
local hasAlerts = false
-- Lowest unit price of each variant posted through Agio in this session, by item key, and the items posted.
---@type table<string, number>
local postedMin = {}
---@type table<number, boolean>
local postedIds = {}
---@type table<number, number>|nil
local scanMin = nil
-- Whether this visit to the house already asked for the player's own auctions.
local askedOwned = false
-- Rows of alerted items the running scan did not judge, by reason (logged once when it ends).
---@type table<string, number>
local scanSkipped = {}

local function T(key, ...)
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("buyalerts", key, ...)
	end
	return key
end

local function IsHouseOpen()
	local ah = Agio.AH
	local gate = ah and ah.Gate
	if gate and type(gate.IsAHOpen) == "function" then
		return gate.IsAHOpen() == true
	end
	return false
end

--- The fired state of the open house.
---@return table<number, boolean|table<number, boolean>>
local function FiredHere()
	local ah = Agio.AH
	local key = ah and ah.GetOpenHouseKey and ah.GetOpenHouseKey() or "unknown"
	local state = firedByHouse[key]
	if not state then
		state = {}
		firedByHouse[key] = state
	end
	return state
end

local function IsSelfOwner(owner, ownerFullName)
	local chars = Agio.Characters
	if chars and type(chars.IsSelf) == "function" then
		if owner and owner ~= "" and chars.IsSelf(owner) then
			return true
		end
		if ownerFullName and ownerFullName ~= "" and chars.IsSelf(ownerFullName) then
			return true
		end
	end
	return false
end

--- The active auctions of the player as the client's list holds them now; empty while it was never read.
---@return TWOwnedAuction[]
local function OwnedRows()
	local ah = Agio.AH
	if not (ah.Query and ah.Api and ah.Api.CanReadOwnedAuctions()) then
		return {}
	end
	local out = {}
	for _, row in ipairs(ah.Query.GetOwnedList()) do
		if row.saleStatus == 0 then
			out[#out + 1] = row
		end
	end
	return out
end

--- The player's lowest unit price of one variant, nil when the client's list holds none of it: an auction posted through
--- Agio only lowers a known price, because older and cheaper auctions could be unknown.
---@param itemKey table
---@return number|nil copper
local function LowestOwnPrice(itemKey)
	local lowest = nil
	for _, row in ipairs(OwnedRows()) do
		if Agio.ItemKey.Same(row.itemKey, itemKey) and row.unitPrice > 0 and (not lowest or row.unitPrice < lowest) then
			lowest = row.unitPrice
		end
	end
	local posted = postedMin[Agio.ItemKey.Normalize(itemKey) or ""]
	if lowest and posted and posted < lowest then
		return posted
	end
	return lowest
end

--- Whether the player is known to have an auction of an item: posted through Agio in this session, in the client's list,
--- or in the auctions captured for the inventory. No request is sent.
---@param id number
---@return boolean
local function HasOwnAuction(id)
	if postedIds[id] then
		return true
	end
	for _, row in ipairs(OwnedRows()) do
		if row.itemId == id then
			return true
		end
	end
	local inventory = Agio.Inventory
	local count = inventory and inventory.GetCount("i:" .. id, { scope = "account", sources = { "auction" } })
	return (count or 0) > 0
end

--- Remembers an auction posted through Agio (Contracts.EVENTS.AH_AUCTION_POSTED).
---@param post table { itemKey, unitPrice }
function BuyAlerts.RecordPost(post)
	local key = type(post) == "table" and Agio.ItemKey.Normalize(post.itemKey) or nil
	local id = key and Agio.ItemKey.ToID(key) or nil
	if not key or not id then
		return
	end
	postedIds[id] = true
	local unit = tonumber(post.unitPrice) or 0
	if unit > 0 and (not postedMin[key] or unit < postedMin[key]) then
		postedMin[key] = unit
	end
end

--- The player's list was read again: it now holds what was posted, so the posted prices are no longer needed.
local function ForgetPostedPrices()
	postedMin = {}
end

--- A cancelled auction (Contracts.EVENTS.AH_AUCTION_CANCELLED): the posted price of that variant no longer holds.
---@param cancel table|nil { itemKey }
local function ForgetCancelled(cancel)
	local key = type(cancel) == "table" and Agio.ItemKey.Normalize(cancel.itemKey) or nil
	if key then
		postedMin[key] = nil
	end
end

--- Whether a price is at or below any target of an item.
---@param itemId number
---@param copper number
---@return boolean
local function AtTarget(itemId, copper)
	local target = targets[itemId]
	if type(target) == "table" then
		target = target[#target]
	end
	return target ~= nil and copper <= target
end

local function ItemName(id)
	if Agio.ItemInfo and type(Agio.ItemInfo.Name) == "function" then
		local name = Agio.ItemInfo.Name(id)
		if name and name ~= "" then
			return name
		end
	end
	return "#" .. tostring(id)
end

local function FormatPrice(copper)
	if Agio.Money and type(Agio.Money.FormatCompact) == "function" then
		return Agio.Money.FormatCompact(copper)
	end
	return tostring(copper) .. "c"
end

--- Parses a player-typed price string using g/s/c units (e.g. "10g 50s", "50s", "100c", "1.5g").
--- Returns copper (> 0), or nil and "empty" (when empty or zero), "thousands" (a thousands separator) or "invalid".
---@param text any
---@return number|nil copper
---@return string|nil reason
function BuyAlerts.ParsePrice(text)
	if type(text) ~= "string" then
		return nil, "invalid"
	end
	local s = (text:gsub("^%s+", ""):gsub("%s+$", "")):lower()
	if s == "" then
		return nil, "empty"
	end
	local seen = {}
	local total = 0
	local pos = 1
	local len = #s
	local any = false
	while pos <= len do
		local wsEnd = s:match("^%s*()", pos)
		pos = wsEnd or pos
		if pos > len then
			break
		end
		local numStr, unit, nextPos = s:match("^(%d+[%.%,]?%d*)%s*([gsc])()", pos)
		if not numStr or not unit then
			return nil, "invalid"
		end
		if seen[unit] then
			return nil, "invalid"
		end
		seen[unit] = true
		any = true
		-- "1.500g" is one thousand five hundred to many players: never read it as 1.5.
		if numStr:find("^%d+[%.%,]%d%d%d$") then
			return nil, "thousands"
		end
		local normalized = (numStr:gsub(",", "."))
		local n = tonumber(normalized)
		if not n or n < 0 then
			return nil, "invalid"
		end
		if unit == "g" then
			total = total + n * 10000
		elseif unit == "s" then
			if normalized:find("%.") then
				return nil, "invalid"
			end
			total = total + n * 100
		else
			if normalized:find("%.") then
				return nil, "invalid"
			end
			total = total + n
		end
		pos = nextPos
	end
	if not any then
		return nil, "invalid"
	end
	local copper = math.floor(total + 0.5)
	if copper <= 0 then
		return nil, "empty"
	end
	if copper > MAX_COPPER then
		return nil, "invalid"
	end
	return copper, nil
end

--- Formats a positive copper amount into a compact round-trippable input string (e.g. "10g 50s").
---@param copper number|nil
---@return string
function BuyAlerts.FormatInput(copper)
	local c = math.floor(tonumber(copper) or 0)
	if c <= 0 then
		return ""
	end
	local g = math.floor(c / 10000)
	local rem = c % 10000
	local s = math.floor(rem / 100)
	local cp = rem % 100
	local parts = {}
	if g > 0 then
		parts[#parts + 1] = tostring(g) .. "g"
	end
	if s > 0 then
		parts[#parts + 1] = tostring(s) .. "s"
	end
	if cp > 0 then
		parts[#parts + 1] = tostring(cp) .. "c"
	end
	return table.concat(parts, " ")
end

local function AddTarget(map, id, copper)
	local prev = map[id]
	if not prev then
		map[id] = copper
		return
	end
	if type(prev) == "number" then
		if prev == copper then
			return
		end
		if copper < prev then
			map[id] = { copper, prev }
		else
			map[id] = { prev, copper }
		end
		return
	end
	for i = 1, #prev do
		if prev[i] == copper then
			return
		end
	end
	prev[#prev + 1] = copper
	table.sort(prev)
end

local function CollectContainer(map, container)
	if type(container) ~= "table" or type(container.items) ~= "table" then
		return
	end
	for i = 1, #container.items do
		local rec = container.items[i]
		if type(rec) == "table" and type(rec.id) == "number" then
			local copper = tonumber(rec.alertCopper)
			if copper and copper > 0 and copper % 1 == 0 then
				AddTarget(map, rec.id, copper)
			end
		end
	end
end

--- The fired state that still holds for new targets: a target that stays unchanged stays fired.
local function CarryFired(fired, nextTargets)
	local nextFired = {}
	for id, target in pairs(nextTargets) do
		local oldTarget = targets[id]
		local oldFired = fired[id]
		if oldFired then
			if type(target) == "number" and type(oldTarget) == "number" and target == oldTarget then
				nextFired[id] = true
			elseif type(target) == "table" and type(oldFired) == "table" then
				local kept = nil
				for i = 1, #target do
					local t = target[i]
					if oldFired[t] then
						kept = kept or {}
						kept[t] = true
					end
				end
				if kept then
					nextFired[id] = kept
				end
			elseif type(target) == "table" and type(oldTarget) == "number" and oldFired == true then
				for i = 1, #target do
					if target[i] == oldTarget then
						nextFired[id] = { [oldTarget] = true }
						break
					end
				end
			elseif type(target) == "number" and type(oldFired) == "table" and oldFired[target] then
				nextFired[id] = true
			end
		end
	end
	return nextFired
end

local function ApplyTargets(nextTargets)
	for house, fired in pairs(firedByHouse) do
		firedByHouse[house] = CarryFired(fired, nextTargets)
	end
	targets = nextTargets
	hasAlerts = next(targets) ~= nil
end

--- Rebuilds the fast lookup index from `Agio.db.shoppingLists`. Preserves `fired` state for unchanged targets.
---@return boolean hasAlerts
function BuyAlerts.Refresh()
	local nextTargets = {}
	local lists = Agio.db and Agio.db.shoppingLists
	if type(lists) == "table" then
		for i = 1, #lists do
			local list = lists[i]
			if type(list) == "table" then
				CollectContainer(nextTargets, list)
				if type(list.groups) == "table" then
					for g = 1, #list.groups do
						CollectContainer(nextTargets, list.groups[g])
					end
				end
			end
		end
	end
	ApplyTargets(nextTargets)
	return hasAlerts
end

---@return boolean
function BuyAlerts.HasAlerts()
	return hasAlerts
end

--- Whether an item has an alert: the readers look further into a row only for these.
---@param itemId number
---@return boolean
function BuyAlerts.Wants(itemId)
	return targets[itemId] ~= nil
end

--- Asks for the data of the alerted items while the house is open, so their base level is known when a reading of
--- another item level arrives.
function BuyAlerts.PrepareItems()
	if not hasAlerts or not IsHouseOpen() or not Agio.ItemCatalog then
		return
	end
	for id in pairs(targets) do
		Agio.ItemCatalog.Get(id)
	end
end

--- Clears all targets and fired state (for tests).
function BuyAlerts.ClearTargets()
	targets = {}
	firedByHouse = {}
	postedMin = {}
	postedIds = {}
	hasAlerts = false
	scanMin = nil
	askedOwned = false
end

--- Sets targets directly without reading Agio.db (for pure unit tests).
---@param map table<number, number|number[]>
function BuyAlerts.SetTargetsForTests(map)
	local nextTargets = {}
	if type(map) == "table" then
		for id, val in pairs(map) do
			if type(id) == "number" then
				if type(val) == "number" and val > 0 then
					nextTargets[id] = val
				elseif type(val) == "table" then
					local copy = {}
					for i = 1, #val do
						if type(val[i]) == "number" and val[i] > 0 then
							copy[#copy + 1] = val[i]
						end
					end
					if #copy > 0 then
						table.sort(copy)
						nextTargets[id] = #copy == 1 and copy[1] or copy
					end
				end
			end
		end
	end
	ApplyTargets(nextTargets)
end

--- Arms again every target of an item that the price is above, without firing anything.
local function Rearm(itemId, unitCopper)
	local fired = FiredHere()
	local target, state = targets[itemId], fired[itemId]
	if type(state) == "table" then
		for t in pairs(state) do
			if unitCopper > t then
				state[t] = nil
			end
		end
		if next(state) == nil then
			fired[itemId] = nil
		end
	elseif state and type(target) == "number" and unitCopper > target then
		fired[itemId] = nil
	end
end

local function EvaluateOne(itemId, unitCopper, isOwner, outHits)
	if not hasAlerts then
		return false
	end
	local target = targets[itemId]
	if not target then
		return false
	end
	if type(unitCopper) ~= "number" or unitCopper <= 0 then
		return false
	end
	if isOwner == true then
		-- The player's own auction never fires, but a price above the target still ends the drop.
		Rearm(itemId, unitCopper)
		return false
	end
	local fired = FiredHere()
	if type(target) == "number" then
		if unitCopper <= target then
			if not fired[itemId] then
				fired[itemId] = true
				if outHits then
					outHits[#outHits + 1] = { id = itemId, found = unitCopper, target = target }
				end
				return true
			end
			return false
		end
		if fired[itemId] then
			fired[itemId] = nil
		end
		return false
	end
	-- Multiple distinct targets for the same item across lists.
	local prevFired = fired[itemId]
	---@type table<number, boolean>|nil
	local state = type(prevFired) == "table" and prevFired or nil
	local hitTarget = nil
	for i = 1, #target do
		local t = target[i]
		if unitCopper <= t then
			if not (state and state[t]) then
				if not state then
					state = {}
					fired[itemId] = state
				end
				state[t] = true
				if not hitTarget then
					hitTarget = t
				end
			end
		elseif state and state[t] then
			state[t] = nil
		end
	end
	if state and next(state) == nil then
		fired[itemId] = nil
	end
	if hitTarget then
		if outHits then
			outHits[#outHits + 1] = { id = itemId, found = unitCopper, target = hitTarget }
		end
		return true
	end
	return false
end

--- Shows one in-game toast (never the bell) for the hits of a single search, refresh or scan.
---@param hits table[]|nil
function BuyAlerts.Notify(hits)
	if type(hits) ~= "table" or #hits == 0 then
		return
	end
	local text
	if #hits == 1 then
		local h = hits[1]
		text = T("alert_single", ItemName(h.id), FormatPrice(h.found), FormatPrice(h.target))
	else
		text = T("alert_many", #hits)
	end
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(text, "info", TOAST_SEC)
	end
	if Agio.Log then
		Agio.Log("info", LOG, "alert.fired", "Price alert triggered", {
			count = #hits,
			itemId = #hits == 1 and hits[1].id or nil,
		})
	end
end

--- Evaluates a single live item/commodity search reading in the open Auction House.
---@param itemId number
---@param unitCopper number
---@param isOwner boolean|nil
---@return table[]|nil hits
function BuyAlerts.CheckSearch(itemId, unitCopper, isOwner)
	if not hasAlerts or not IsHouseOpen() then
		return nil
	end
	if not targets[itemId] then
		return nil
	end
	local hits = {}
	EvaluateOne(itemId, unitCopper, isOwner, hits)
	if #hits > 0 then
		BuyAlerts.Notify(hits)
		return hits
	end
	return nil
end

--- Evaluates a batch of live browse/refresh readings in the open Auction House.
--- Each entry: { id = number, itemKey = table|nil, minPrice = number, isOwner = boolean|nil }. `isOwner` says the player
--- has an auction in the row: it is judged only when the price is below the player's own lowest one.
---@param entries table[]|nil
---@return table[]|nil hits
function BuyAlerts.CheckBrowse(entries)
	if not hasAlerts or not IsHouseOpen() or type(entries) ~= "table" or #entries == 0 then
		return nil
	end
	local hits = {}
	for i = 1, #entries do
		local e = entries[i]
		local isOwner = e.isOwner
		if isOwner and e.itemKey and AtTarget(e.id, e.minPrice) then
			local own = LowestOwnPrice(e.itemKey)
			isOwner = not (own and e.minPrice < own)
		end
		EvaluateOne(e.id, e.minPrice, isOwner, hits)
	end
	if #hits > 0 then
		BuyAlerts.Notify(hits)
		return hits
	end
	return nil
end

--- Why a scan row of an alerted item must not be judged, or nil. Only these rows read their seller and their link.
---@param index number
---@param id number
---@param ownCache table<number, boolean> one answer of HasOwnAuction per item and scan
---@return string|nil reason
local function ScanRowSkip(index, id, ownCache)
	local api = Agio.AH.Api
	local owner, ownerFullName = api.GetReplicateItemOwner(index)
	if IsSelfOwner(owner, ownerFullName) then
		return "own"
	end
	if not owner and not ownerFullName then
		if ownCache[id] == nil then
			ownCache[id] = HasOwnAuction(id)
		end
		if ownCache[id] then
			return "owner_unknown"
		end
	end
	local suffix = Agio.ItemKey.LinkSuffix(api.GetReplicateItemLink(index))
	if not suffix then
		return "no_link"
	end
	if suffix ~= 0 then
		return "variant"
	end
	return nil
end

--- Starts a Full Scan alert pass. Returns nil immediately when no alerts are set or the house is closed,
--- so the scan loop pays zero function calls and zero allocations.
---@return (fun(index: number, itemID: any, count: any, buyout: any))|nil checkFn
function BuyAlerts.BeginScan()
	if not hasAlerts or not IsHouseOpen() then
		scanMin = nil
		return nil
	end
	local mins = {}
	scanMin = mins
	local skipped = {}
	scanSkipped = skipped
	local activeTargets = targets
	local ownCache = {}
	return function(index, itemID, count, buyout)
		local id = tonumber(itemID)
		if not id or not activeTargets[id] then
			return
		end
		local total = tonumber(buyout)
		if not total or total <= 0 then
			return
		end
		local qty = math.floor(tonumber(count) or 1)
		if qty < 1 then
			qty = 1
		end
		local unit = math.floor(total / qty)
		if unit <= 0 then
			return
		end
		local reason = ScanRowSkip(index, id, ownCache)
		if reason then
			skipped[reason] = (skipped[reason] or 0) + 1
			return
		end
		local prev = mins[id]
		if not prev or unit < prev then
			mins[id] = unit
		end
	end
end

--- Ends a Full Scan alert pass and shows at most one toast for all items found at or below their target.
---@param partial boolean|nil true when the Auction House closed before the scan finished
---@return table[]|nil hits
function BuyAlerts.EndScan(partial)
	local mins = scanMin
	scanMin = nil
	if mins and next(scanSkipped) and Agio.Log then
		Agio.Log("debug", LOG, "scan.rows.skipped", "Rows of alerted items not judged", {
			own = scanSkipped.own, variant = scanSkipped.variant, noLink = scanSkipped.no_link, ownerUnknown = scanSkipped.owner_unknown,
		})
	end
	if not mins or not hasAlerts or partial or not IsHouseOpen() then
		return nil
	end
	local hits = {}
	for id, unit in pairs(mins) do
		EvaluateOne(id, unit, false, hits)
	end
	if #hits > 0 then
		BuyAlerts.Notify(hits)
		return hits
	end
	return nil
end

--- The house opened: asks for the data of the alerted items and, once per visit, for the player's own auctions, which
--- tell their rows apart. Registered after the gate's own listener, so the house already counts as open.
local function OnHouseOpened()
	if not BuyAlerts.Refresh() or not IsHouseOpen() then
		return
	end
	BuyAlerts.PrepareItems()
	local query = Agio.AH.Query
	if not askedOwned and query then
		askedOwned = true
		query.QueryOwned("price_alert", { background = true })
	end
end

local function OnHouseClosed()
	askedOwned = false
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", OnHouseOpened)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnHouseClosed)
	Agio.Events.RegisterWoWEvent("OWNED_AUCTIONS_UPDATED", ForgetPostedPrices)
end

if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_LISTS_CHANGED", function()
		BuyAlerts.Refresh()
		BuyAlerts.PrepareItems()
	end)
	Agio.Events.On(Agio.Contracts.EVENTS.AH_AUCTION_POSTED, BuyAlerts.RecordPost)
	Agio.Events.On(Agio.Contracts.EVENTS.AH_AUCTION_CANCELLED, ForgetCancelled)
end

BuyAlerts.Refresh()

return BuyAlerts
