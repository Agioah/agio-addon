-- Pure undercut scan queue for the "Mis subastas" tab.
-- The AH only answers one item search at a time, so the scan walks the distinct items of the player's active auctions
-- and records the cheapest rival buyout per item. An item is identified by itemID, itemLevel and itemSuffix (never by the
-- ID alone). A read counts only when it returns at least one priced offer: an empty or unpriced read is a failed read.
-- The view retries a failed read, then a second pass queries once the items still unread. No frame or WoW API
-- dependencies (tests/run.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local UndercutScan = {}
Agio.MODULES.UndercutScan = UndercutScan

--- Identity of an item key: "itemID:itemLevel:itemSuffix". Nil when the key carries no item id.
---@param itemKey table|string|number|nil only a table carries an item id; any other value reads as no identity
---@return string|nil
local function IdentityOf(itemKey)
	if type(itemKey) ~= "table" then
		return nil
	end
	local id = tonumber(itemKey.itemID) or 0
	if id <= 0 then
		return nil
	end
	return tostring(id) .. ":" .. tostring(tonumber(itemKey.itemLevel) or 0) .. ":" .. tostring(tonumber(itemKey.itemSuffix) or 0)
end

--- A sold auction (saleStatus == 1) has no live competition to scan: the item already left the AH.
---@param row table|nil
---@return boolean
local function IsSold(row)
	local Owned = Agio.MODULES and Agio.MODULES.OwnedAuctions
	if Owned and type(Owned.IsSold) == "function" then
		return Owned.IsSold(row)
	end
	if type(row) ~= "table" then
		return false
	end
	return tonumber(row.saleStatus or row.status) == 1
end

--- The state of an undercut scan (UndercutScan.New): the items of the scan, its queue and its position.
---@class AHUndercutScan
---@field items table[]
---@field queue table[]
---@field idx integer
---@field pass integer
---@field active boolean
---@field lowest table
---@field noData table

---@return AHUndercutScan
function UndercutScan.New()
	return {
		items = {},
		queue = {},
		idx = 0,
		pass = 1,
		active = false,
		lowest = {},
		noData = {},
	}
end

--- Builds the scan from the owned auctions: one item per distinct identity. Sold auctions are ignored.
---@param scan table
---@param owned table[] owned auction rows with `itemKey`
---@return number items
function UndercutScan.Build(scan, owned)
	scan.items = {}
	scan.idx = 0
	scan.pass = 1
	scan.active = false
	scan.lowest = {}
	scan.noData = {}
	local seen = {}
	local list = type(owned) == "table" and owned or {}
	for i = 1, #list do
		local row = list[i]
		if not IsSold(row) then
			local key = row.itemKey
			local id = IdentityOf(key)
			if id and not seen[id] then
				seen[id] = true
				scan.items[#scan.items + 1] = { itemKey = key, id = id }
			end
		end
	end
	scan.queue = scan.items
	return #scan.items
end

---@param scan table
---@return number
function UndercutScan.Total(scan)
	return #scan.items
end

---@param scan table
---@return number pass 1 for the first walk over the items, 2 for the re-query of the items still unread
function UndercutScan.Pass(scan)
	return scan and scan.pass or 1
end

--- Next item to query of the current pass. When the first pass ends and some items are still unread, the second pass
--- starts with exactly those items. Returns nil when the scan is finished.
---@param scan table
---@return table|nil entry, number idx, number pass
function UndercutScan.Next(scan)
	if not scan or #scan.queue == 0 then
		return nil, 0, scan and scan.pass or 1
	end
	if scan.idx >= #scan.queue and scan.pass == 1 then
		local again = {}
		for i = 1, #scan.items do
			local entry = scan.items[i]
			if not scan.lowest[entry.id] then
				again[#again + 1] = entry
			end
		end
		if #again > 0 then
			scan.pass = 2
			scan.queue = again
			scan.idx = 0
		end
	end
	if scan.idx >= #scan.queue then
		scan.active = false
		return nil, scan.idx, scan.pass
	end
	scan.idx = scan.idx + 1
	scan.active = true
	return scan.queue[scan.idx], scan.idx, scan.pass
end

--- Does an answer event belong to this entry? A nil argument cannot be checked and is accepted (the step's watchdog
--- still bounds the wait). An item key must match the identity; a bare item id must match the item id.
---@param entry table
---@param arg table|number|string|nil the event argument
---@return boolean
function UndercutScan.Answers(entry, arg)
	if arg == nil or type(entry) ~= "table" then
		return true
	end
	if type(arg) == "table" then
		return IdentityOf(arg) == entry.id
	end
	local id = tonumber(arg)
	return id ~= nil and id == tonumber(entry.itemKey.itemID)
end

--- Records the cheapest priced offer of the item. Returns false when no offer carries a price (a failed read).
---@param scan table
---@param itemKey table
---@param offers table[] offers sorted by price with `price`
---@return boolean priced
function UndercutScan.Record(scan, itemKey, offers)
	local id = IdentityOf(itemKey)
	if not id then
		return false
	end
	local best = nil
	local list = type(offers) == "table" and offers or {}
	for i = 1, #list do
		local p = tonumber(list[i].price) or 0
		if p > 0 and (not best or p < best) then
			best = p
		end
	end
	if not best then
		return false
	end
	scan.lowest[id] = best
	scan.noData[id] = nil
	return true
end

--- Marks an item whose reads failed for good in this pass (the view has retried it). Read items are not marked.
---@param scan table
---@param itemKey table
function UndercutScan.MarkNoData(scan, itemKey)
	local id = IdentityOf(itemKey)
	if id and not scan.lowest[id] then
		scan.noData[id] = true
	end
end

---@param scan table
---@param itemKey table|string|number
---@return number|nil
function UndercutScan.Lowest(scan, itemKey)
	local id = IdentityOf(itemKey)
	return id and scan.lowest[id] or nil
end

--- Status of one owned auction against the scan results.
---@param scan table
---@param auction table { itemKey, unitPrice }
---@return string "cheapest" | "undercut" | "nodata" | "unknown" | "sold"
function UndercutScan.Status(scan, auction)
	if type(auction) ~= "table" then
		return "unknown"
	end
	if IsSold(auction) then
		return "sold"
	end
	local id = IdentityOf(auction.itemKey)
	local low = id and scan.lowest[id] or nil
	if not low then
		if id and scan.noData[id] then
			return "nodata"
		end
		return "unknown"
	end
	local mine = tonumber(auction.unitPrice) or 0
	if mine > 0 and mine <= low then
		return "cheapest"
	end
	return "undercut"
end

--- True once at least one item has a result or has been given up on (the rows then show their scan state).
---@param scan table
---@return boolean
function UndercutScan.HasOutcome(scan)
	if not scan then
		return false
	end
	return next(scan.lowest) ~= nil or next(scan.noData) ~= nil
end

---@param scan table
---@return boolean
function UndercutScan.IsActive(scan)
	return scan and scan.active == true
end

---@param scan table
---@return number idx, number count of the current pass
function UndercutScan.Progress(scan)
	if not scan then
		return 0, 0
	end
	return scan.idx or 0, #scan.queue
end

--- Distinct items of the scan: how many got a priced result and how many could not be read.
---@param scan table
---@return number scanned, number unread
function UndercutScan.Counts(scan)
	local items = scan and scan.items or {}
	local scanned = 0
	for i = 1, #items do
		if scan.lowest[items[i].id] then
			scanned = scanned + 1
		end
	end
	return scanned, #items - scanned
end

--- Status counts over the active auctions (one per row).
---@param scan table
---@param owned table[]
---@return number undercut, number cheapest, number unknown, number nodata
function UndercutScan.Summary(scan, owned)
	local list = type(owned) == "table" and owned or {}
	local undercut, cheapest, unknown, nodata = 0, 0, 0, 0
	for i = 1, #list do
		local row = list[i]
		if not IsSold(row) then
			local st = UndercutScan.Status(scan, row)
			if st == "undercut" then
				undercut = undercut + 1
			elseif st == "cheapest" then
				cheapest = cheapest + 1
			elseif st == "nodata" then
				nodata = nodata + 1
			else
				unknown = unknown + 1
			end
		end
	end
	return undercut, cheapest, unknown, nodata
end

return UndercutScan
