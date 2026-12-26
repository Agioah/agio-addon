local Agio = _G.Agio or {}
_G.Agio = Agio

-- Generic auction data and search API (Agio.AuctionApi). Every bridge or internal caller asks this module: prices, ages,
-- vendor values, the full scan and the searches; the Auctionator compatibility bridge (Agio.AuctionatorBridge) delegates
-- to it.
local Api = {}
Agio.AuctionApi = Api

local LOG = "auction.api"
local listeners = {}

local function Trim(value)
	return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Fold(value)
	return Trim(value):lower()
end

local function Positive(value)
	local n = tonumber(value)
	if n and n > 0 then
		return n
	end
	return nil
end

--- Extracts a positive item id from a number, item link, "i:<id>" key or a table with itemID/id/itemKey.
---@param source any
---@return number|nil
function Api.ExtractItemID(source)
	if type(source) == "number" then
		return source > 0 and math.floor(source) or nil
	end
	if type(source) == "table" then
		local id = tonumber(source.itemID or source.id)
		if id and id > 0 then
			return math.floor(id)
		end
		if source.itemKey ~= nil then
			return Api.ExtractItemID(source.itemKey)
		end
		return nil
	end
	if type(source) ~= "string" or source == "" then
		return nil
	end
	local matched = source:match("item:(%d+)") or source:match("^i:(%d+)$")
	if matched then
		local id = tonumber(matched)
		return (id and id > 0) and math.floor(id) or nil
	end
	if Agio.ItemKey and type(Agio.ItemKey.ToID) == "function" then
		local id = tonumber(Agio.ItemKey.ToID(source))
		if id and id > 0 then
			return math.floor(id)
		end
	end
	if Agio.Client and Agio.Client.Has("GetItemInfoInstant") then
		local ok, id = pcall(Agio.Client.GetItemInfoInstant, source)
		if not ok then
			if Agio.Log then
				Agio.Log("warn", LOG, "item.id.failed", "Item id read failed", { error = tostring(id) })
			end
			id = nil
		end
		id = tonumber(id)
		if id and id > 0 then
			return math.floor(id)
		end
	end
	return nil
end

--- The internal item key of an item id, link or descriptor.
---@param source any
---@return string|nil
function Api.ItemKey(source)
	local id = Api.ExtractItemID(source)
	return id and ("i:" .. tostring(id)) or nil
end

--- Latest lowest price of the item in copper, or nil.
---@param source any
---@return number|nil
function Api.Price(source)
	local key = Api.ItemKey(source)
	if not key or not Agio.PriceEngine or type(Agio.PriceEngine.GetReference) ~= "function" then
		return nil
	end
	return Positive((Agio.PriceEngine.GetReference(key)))
end

--- Age in days of the reference price, or nil.
---@param source any
---@return number|nil
function Api.Age(source)
	local key = Api.ItemKey(source)
	if not key or not Agio.PriceEngine or type(Agio.PriceEngine.GetReference) ~= "function" then
		return nil
	end
	local _, age = Agio.PriceEngine.GetReference(key)
	return age
end

--- NPC vendor sell price of the item in copper, or nil.
---@param source any
---@return number|nil
function Api.VendorPrice(source)
	local key = Api.ItemKey(source)
	if not key or not Agio.PriceEngine or type(Agio.PriceEngine.GetVendorInfo) ~= "function" then
		return nil
	end
	local info = Agio.PriceEngine.GetVendorInfo(key)
	local sell = type(info) == "table" and tonumber(info.sell) or nil
	if sell and sell > 0 then
		return sell
	end
	return nil
end

--- Disenchant price of the item in copper, or nil when the engine does not provide one.
---@param _ any
---@return number|nil
function Api.DisenchantPrice(_)
	return nil
end

--- Registers a callback run when the stored auction prices change. Returns nothing; a non-function is ignored.
---@param callback function|nil
function Api.OnUpdate(callback)
	if type(callback) == "function" then
		listeners[#listeners + 1] = callback
	end
end

--- Runs every registered update callback safely.
function Api.NotifyUpdate()
	for i = 1, #listeners do
		if Agio.SafeCall then
			Agio.SafeCall(LOG, "update", listeners[i])
		else
			local ok, err = pcall(listeners[i])
			if not ok and Agio.Log then
				Agio.Log("error", LOG, "update.failed", "Auction API update listener failed", { error = tostring(err) })
			end
		end
	end
end

--- Offline tests: forgets every registered update callback.
function Api.ClearListenersForTests()
	listeners = {}
end

--- Returns Auctionator-compatible browse rows sourced from the active house's latest readings.
---@return table[] rows
function Api.SnapshotScanRows()
	local hl = Agio.HouseLatest
	if not hl or type(hl.ExportActiveRows) ~= "function" then
		return {}
	end
	local source = hl.ExportActiveRows()
	if type(source) ~= "table" or #source == 0 then
		return {}
	end
	local rows = {}
	for i = 1, #source do
		local entry = source[i]
		if type(entry) == "table" and type(entry.itemID) == "number" and entry.itemID > 0
			and type(entry.copper) == "number" and entry.copper > 0 then
			rows[#rows + 1] = {
				itemKey = {
					itemID = entry.itemID,
					itemSuffix = entry.itemSuffix or 0,
				},
				minPrice = entry.copper,
				totalQuantity = 1,
			}
		end
	end
	return rows
end

--- Whether a full scan can start now.
---@return boolean
function Api.CanScan()
	local scanner = Agio.AuctionScanner
	if not scanner or type(scanner.CanFullScan) ~= "function" then
		return false
	end
	local ok = scanner.CanFullScan()
	return ok == true
end

--- Starts the full scan. Returns true, or false and the reason it cannot start.
---@return boolean ok
---@return string|number|nil reason
function Api.StartScan()
	local scanner = Agio.AuctionScanner
	if not scanner or type(scanner.StartFullScan) ~= "function" then
		return false, "no_scanner"
	end
	return scanner.StartFullScan()
end

--- Normalizes a search term (string or table) to { searchString, isExact, quantity, itemID }.
---@param value any
---@return table|nil term
function Api.ParseTerm(value)
	if type(value) == "table" then
		local name = value.searchString or value.name or value.term or value.searchTerm
		local id = tonumber(value.itemID or value.id)
		if type(name) ~= "string" and not (id and id > 0) then
			return nil
		end
		local qty = tonumber(value.quantity or value.count or value.want)
		return {
			searchString = type(name) == "string" and Trim(name) or "",
			isExact = value.isExact == true or value.exact == true,
			quantity = (qty and qty >= 1) and math.floor(qty) or nil,
			itemID = (id and id > 0) and math.floor(id) or nil,
		}
	elseif type(value) == "string" then
		local text = Trim(value)
		if text == "" then
			return nil
		end
		local qty = nil
		local body, q = text:match("^(.-)%s*|%s*(%d+)$")
		if body then
			text = Trim(body)
			qty = tonumber(q)
		end
		local exact = false
		local quoted = text:match('^"(.*)"$')
		if quoted then
			text = Trim(quoted)
			exact = true
		end
		if text == "" then
			return nil
		end
		return {
			searchString = text,
			isExact = exact,
			quantity = (qty and qty >= 1) and math.floor(qty) or nil,
		}
	end
	return nil
end

--- Alias of ParseTerm for callers that pass a term in either form.
---@param value any
---@return table|nil
function Api.NormalizeTerm(value)
	return Api.ParseTerm(value)
end

--- Converts a term to its plain search string form: exact names are quoted, and a quantity is kept as "|N".
---@param _ any
---@param value any
---@return string
function Api.ConvertTerm(_, value)
	local term = Api.ParseTerm(value)
	if not term then
		return ""
	end
	local text = term.searchString or ""
	if term.isExact then
		text = '"' .. text .. '"'
	end
	if term.quantity and term.quantity > 1 then
		text = text .. "|" .. tostring(term.quantity)
	end
	return text
end

--- Resolves an item id from a search term: explicit itemID, exact catalog name, then the first name suggestion.
---@param value any
---@return number|nil itemID
function Api.ResolveItemID(value)
	local term = Api.ParseTerm(value)
	if not term then
		return nil
	end
	if term.itemID then
		return term.itemID
	end
	local name = term.searchString
	if not name or name == "" then
		return nil
	end
	local catalog = Agio.ItemCatalog
	if not catalog then
		return nil
	end
	if type(catalog.FindByName) == "function" then
		local id = tonumber(catalog.FindByName(name))
		if id and id > 0 then
			return math.floor(id)
		end
	end
	if type(catalog.SearchNames) == "function" then
		local hits = catalog.SearchNames(name, 5) or {}
		local target = Fold(name)
		for i = 1, #hits do
			local hit = hits[i]
			if hit and hit.id and type(hit.name) == "string" and Fold(hit.name) == target then
				return hit.id
			end
		end
		if hits[1] and hits[1].id then
			return hits[1].id
		end
	end
	return nil
end

local function SearchFrame()
	return Agio.UI and Agio.UI.AHFrame or nil
end

--- Focuses one term in Agio's Auction House window: an exact item is selected in the Buy tab (its offers are searched);
--- otherwise the Buy tab's text search runs with the term.
---@param value any
---@return boolean handled
function Api.SearchTerm(value)
	local term = Api.ParseTerm(value)
	if not term then
		return false
	end
	local ah = SearchFrame()
	if not ah then
		return false
	end
	if term.itemID then
		if type(ah.ShowBuyItem) == "function" then
			local ok, shown = pcall(ah.ShowBuyItem, term.itemID)
			if ok and shown == true then
				return true
			end
		end
	end
	if term.searchString ~= "" and type(ah.SearchText) == "function" then
		if not term.isExact then
			local ok, shown = pcall(ah.SearchText, term.searchString)
			return ok and shown == true
		end
		-- An exact search gets its item id first; when the catalog cannot resolve it, the text search is the fallback.
		local id = Api.ResolveItemID(term)
		if id and type(ah.ShowBuyItem) == "function" then
			local ok, shown = pcall(ah.ShowBuyItem, id)
			if ok and shown == true then
				return true
			end
		end
		local ok, shown = pcall(ah.SearchText, term.searchString)
		return ok and shown == true
	end
	local id = Api.ResolveItemID(term)
	if id and type(ah.ShowBuyItem) == "function" then
		local ok, shown = pcall(ah.ShowBuyItem, id)
		return ok and shown == true
	end
	return false
end

--- Searches one or more terms in Agio's Auction House window. Returns true when at least one term was handled.
---@param searches table|any
---@return boolean handled
function Api.SearchTerms(searches)
	if type(searches) ~= "table" then
		return false
	end
	if searches.searchString ~= nil or searches.name ~= nil or searches.itemID ~= nil or searches.id ~= nil then
		searches = { searches }
	end
	local handled = false
	for i = 1, #searches do
		if Api.SearchTerm(searches[i]) then
			handled = true
		end
	end
	if handled then
		Agio.Log("info", LOG, "search", "Auction search handed to the Auction House window", { terms = #searches })
	end
	return handled
end
