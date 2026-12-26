-- The item functions of the client, as one access layer for the whole addon. Every module reads item data through
-- Agio.Client and never calls C_Item, the legacy item globals or ItemLocation for an item directly.
--
-- Each function is a thin call to the client function that exists at call time: C_Item first, then the legacy global of
-- the same name (GetItemInfo, GetItemInfoInstant). A function the client does not have answers nil, and the caller keeps
-- its fallback. Nothing here writes to _G or to a Blizzard table: the development tester swaps the
-- fields of Agio.Client during a test and puts them back at Teardown, so a test never taints the Blizzard UI.
--
-- Callers look the field up at each call (Agio.Client.GetItemInfo(id)), never keep a reference to the function, so a swap
-- of a field is seen at once. Wrap a call in Agio.SafeCall when the client may raise an error (its usage errors).
local Agio = _G.Agio or {}
_G.Agio = Agio

local Client = {}
Agio.Client = Client

--- The C_Item function of a name, nil when the client does not have it.
---@param name string
---@return function|nil
local function CItem(name)
	local api = _G.C_Item
	local fn = type(api) == "table" and api[name] or nil
	return type(fn) == "function" and fn or nil
end

--- The legacy global function of a name, nil when the client does not have it.
---@param name string
---@return function|nil
local function Global(name)
	local fn = _G[name]
	return type(fn) == "function" and fn or nil
end

--- True when the client has the item function of that name (C_Item first, then the legacy global of the same name).
---@param name string
---@return boolean
function Client.Has(name)
	return CItem(name) ~= nil or Global(name) ~= nil
end

--- GetItemInfo of an id, a link or an "item:" string: the client's results (C_Item first, then the legacy global when
--- C_Item has no answer for it).
---@param source number|string
---@return ...
function Client.GetItemInfo(source)
	local fn = CItem("GetItemInfo")
	if fn then
		local function pack(...)
			return { n = select("#", ...), ... }
		end
		local packed = pack(fn(source))
		if packed[1] ~= nil then
			return unpack(packed, 1, packed.n)
		end
	end
	local legacy = Global("GetItemInfo")
	if legacy and legacy ~= fn then
		return legacy(source)
	end
	return nil
end

--- GetItemInfoInstant of an id, a link or an "item:" string: the client's results (C_Item, else the legacy global).
---@param source number|string
---@return ...
function Client.GetItemInfoInstant(source)
	local fn = CItem("GetItemInfoInstant") or Global("GetItemInfoInstant")
	if not fn then
		return nil
	end
	return fn(source)
end

--- The name of an item id, answered at once by the client even for an item it has not cached. nil without the function.
---@param itemID number
---@return string|nil
function Client.GetItemNameByID(itemID)
	local fn = CItem("GetItemNameByID") or Global("GetItemNameByID")
	return fn and fn(itemID) or nil
end

--- The icon (fileID) of an item id. nil without the function.
---@param itemID number
---@return number|nil
function Client.GetItemIconByID(itemID)
	local fn = CItem("GetItemIconByID") or Global("GetItemIconByID")
	return fn and fn(itemID) or nil
end

--- The quality (0-7) of an item id. nil without the function.
---@param itemID number
---@return number|nil
function Client.GetItemQualityByID(itemID)
	local fn = CItem("GetItemQualityByID") or Global("GetItemQualityByID")
	return fn and fn(itemID) or nil
end

--- The item link of an item id, as the client builds it. nil without the function.
---@param itemID number
---@return string|nil
function Client.GetItemLinkByID(itemID)
	local fn = CItem("GetItemLinkByID") or Global("GetItemLinkByID")
	return fn and fn(itemID) or nil
end

--- The item link of an item id read through an ItemLocation (the 16001 API resolves a link from a location, not from a bare
--- id). nil when the client has neither ItemLocation:CreateFromItemID nor C_Item.GetItemLink.
---@param itemID number
---@return string|nil
function Client.GetItemLinkOf(itemID)
	local getLink = CItem("GetItemLink")
	local location = _G.ItemLocation
	if not getLink or type(location) ~= "table" or type(location.CreateFromItemID) ~= "function" then
		return nil
	end
	local loc = location:CreateFromItemID(itemID)
	if not loc then
		return nil
	end
	return getLink(loc)
end

--- The count of an item the client gives (C_Item.GetItemCount: bags, bank and reagent bank as the arguments ask; the
--- legacy GetItemCount when C_Item has none or gives no count). nil without the function.
---@param itemID number
---@param ... any the client's flags (includeBank, includeUses, includeReagentBank)
---@return number|nil
function Client.GetItemCount(itemID, ...)
	local fn = CItem("GetItemCount")
	if fn then
		local value = fn(itemID, ...)
		if value ~= nil then
			return value
		end
	end
	local legacy = Global("GetItemCount")
	if legacy and legacy ~= fn then
		return legacy(itemID, ...)
	end
	return nil
end

--- The name of an item class id (C_Item.GetItemClassInfo), as the client shows it. nil without the function.
---@param classID integer
---@return string|nil
function Client.GetItemClassInfo(classID)
	local fn = CItem("GetItemClassInfo") or Global("GetItemClassInfo")
	local name = fn and fn(classID) or nil
	return type(name) == "string" and name ~= "" and name or nil
end

--- The name of an item subclass id of a class (C_Item.GetItemSubClassInfo), as the client shows it. nil without the function.
---@param classID integer
---@param subClassID integer
---@return string|nil
function Client.GetItemSubClassInfo(classID, subClassID)
	local fn = CItem("GetItemSubClassInfo") or Global("GetItemSubClassInfo")
	local name = fn and fn(classID, subClassID) or nil
	return type(name) == "string" and name ~= "" and name or nil
end

--- Asks the client to load an item's data (the answer comes later as ITEM_DATA_LOAD_RESULT). Does nothing without the function.
---@param itemID number
function Client.RequestLoadItemDataByID(itemID)
	local fn = CItem("RequestLoadItemDataByID") or Global("RequestLoadItemDataByID")
	if fn then
		fn(itemID)
	end
end

--- The clock in seconds (the client's time()), 0 when the client has none. The addon reads the time through this function, so a
--- development test can put a fixed clock in its place, so the dates it reads stay the same.
---@return number
function Client.Time()
	local fn = _G.time
	return type(fn) == "function" and fn() or 0
end

--- The server time in seconds (the client's GetServerTime), 0 when the client has none. Swapped by the QA clock like Client.Time.
---@return number
function Client.ServerTime()
	local fn = _G.GetServerTime
	return type(fn) == "function" and fn() or 0
end

--- The reagent bag index of this client (Enum.BagIndex.ReagentBag), nil when the client has no number for it.
---@return number|nil
function Client.ReagentBagIndex()
	local enum = _G.Enum
	local bagIndex = type(enum) == "table" and type(enum.BagIndex) == "table" and enum.BagIndex.ReagentBag or nil
	return type(bagIndex) == "number" and bagIndex or nil
end

--- Highest bag index to scan: `last` (the backpack and bag slots), extended to the reagent bag when the client has one.
---@param last number|nil
---@return number
function Client.LastBagIndex(last)
	local highest = tonumber(last) or 4
	local reagentBag = Client.ReagentBagIndex()
	if reagentBag ~= nil and reagentBag > highest then
		highest = reagentBag
	end
	return highest
end

return Client
