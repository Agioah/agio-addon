local Agio = _G.Agio or {}
_G.Agio = Agio

local ItemKey = {}
Agio.ItemKey = ItemKey

-- id -> number of load requests sent to the client in this session (a login or a /reload).
local requestedIds = {}
-- id -> true after the client answered a request for it with a failure (ITEM_DATA_LOAD_RESULT, success not true).
local failedIds = {}
-- One request, then at most two more after a failed answer. Each new request needs a read of the name and an answer
-- that failed: nothing is requested again on a timer and nothing loops.
local MAX_REQUESTS = 3

-- The labels of an item whose name is not known (es and en). The number is the item id.
if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("itemkey", {
		item_number = { es = "Objeto #%d", en = "Item #%d" },
		item_generic = { es = "Objeto", en = "Item" },
	})
end

--- The label of an item whose name is unknown, in the client language: "Objeto #25" or "Item #25".
---@param id number
---@return string
function ItemKey.NumberLabel(id)
	return Agio.Strings.T("itemkey", "item_number", math.floor(tonumber(id) or 0))
end

--- The label of an item with neither an id nor a name, in the client language: "Objeto" or "Item".
---@return string
function ItemKey.GenericLabel()
	return Agio.Strings.T("itemkey", "item_generic")
end

--- True when a name carries no name of the item: nothing, or only the label of an unknown item, in either language.
---@param name any
---@param id number|nil
---@return boolean
function ItemKey.IsPlaceholderName(name, id)
	if type(name) ~= "string" or name == "" then
		return true
	end
	local number = Agio.Strings.Entry("itemkey", "item_number")
	local generic = Agio.Strings.Entry("itemkey", "item_generic")
	for _, lang in ipairs({ "es", "en" }) do
		if number and type(number[lang]) == "string" and name == string.format(number[lang], math.floor(tonumber(id) or 0)) then
			return true
		end
		if generic and name == generic[lang] then
			return true
		end
	end
	return false
end

-- Extracts a positive numeric itemID from a WoW ItemKey table, number, hyperlink,
-- Item string key ("i:765", "i:765::1:12726"), or numeric string ("765").
---@param raw any
---@return number|nil
function ItemKey.ToID(raw)
	local t = type(raw)
	if t == "table" then
		local id = tonumber(raw.itemID)
		return (id and id > 0) and math.floor(id) or nil
	end
	if t == "number" then
		return (raw > 0) and math.floor(raw) or nil
	end
	if t ~= "string" or raw == "" then
		return nil
	end
	local linkId = raw:match("|Hitem:(%d+)")
	if linkId then
		local id = tonumber(linkId)
		return (id and id > 0) and math.floor(id) or nil
	end
	local prefixed = raw:match("^i:(%d+)")
	if prefixed then
		local id = tonumber(prefixed)
		return (id and id > 0) and math.floor(id) or nil
	end
	if raw:match("^%d+$") then
		local id = tonumber(raw)
		return (id and id > 0) and math.floor(id) or nil
	end
	return nil
end

-- True when two WoW ItemKey tables name the same item: the same id, level, suffix and pet species. The tables
-- themselves are rebuilt on every bag scan, so their identity must never be compared.
---@param a table|nil
---@param b table|nil
---@return boolean
function ItemKey.Same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	if a == b then
		return true
	end
	return a.itemID ~= nil and a.itemID == b.itemID
		and (a.itemLevel or 0) == (b.itemLevel or 0)
		and (a.itemSuffix or 0) == (b.itemSuffix or 0)
		and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

--- Whether a client item key names the plain item: no random suffix, and no item level other than the base level of the
--- item. nil while the base level is not known: Agio.ItemCatalog asks the client for it, so a later call can answer.
---@param key table { itemID, itemLevel, itemSuffix }
---@return boolean|nil
function ItemKey.IsBaseVariant(key)
	if (tonumber(key.itemSuffix) or 0) ~= 0 then
		return false
	end
	local level = tonumber(key.itemLevel) or 0
	if level == 0 then
		return true
	end
	local record = Agio.ItemCatalog and Agio.ItemCatalog.Get(key.itemID)
	local base = record and record.itemLevel
	if not base then
		return nil
	end
	return level == base
end

--- The random suffix of an item link (the seventh field of "item:"), 0 when it has none; nil for a text with no item.
---@param link string|nil
---@return number|nil
function ItemKey.LinkSuffix(link)
	local payload = type(link) == "string" and link:match("item:([%-%d:]+)")
	if not payload then
		return nil
	end
	local index = 0
	for field in (payload .. ":"):gmatch("([^:]*):") do
		index = index + 1
		if index == 7 then
			return tonumber(field) or 0
		end
	end
	return 0
end

-- The random-enchant suffix of an item key ("i:<id>:<suffix>"), 0 when it has none.
---@param raw any
---@return number
local function SuffixOf(raw)
	if type(raw) == "table" then
		return math.floor(tonumber(raw.itemSuffix) or 0)
	end
	if type(raw) == "string" then
		local _, suffix = raw:match("^i:(%d+):(%-?%d+)")
		return math.floor(tonumber(suffix) or 0)
	end
	return 0
end

-- Normalizes any item identifier to canonical "i:<id>" (or "i:<id>:<suffix>" for a random-enchant item, or "p:<petID>").
-- The suffix is part of the identity: two rings with different stats are different items and never share a price.
-- Returns nil for "name:..." or unrecognized inputs.
---@param raw any
---@return string|nil
local function NormalizeUncached(raw)
	if type(raw) == "string" then
		if raw:match("^name:") then
			return nil
		end
		if raw:match("^p:%d+") then
			return raw
		end
	end
	local id = ItemKey.ToID(raw)
	if id then
		local suffix = SuffixOf(raw)
		if suffix ~= 0 then
			return "i:" .. tostring(id) .. ":" .. tostring(suffix)
		end
		return "i:" .. tostring(id)
	end
	return nil
end

-- The results for string keys, so a row that is read again (a repaint reads each row several times) is not parsed again.
-- Only a pure function of the string is kept: the table is emptied when it is full, so it stays small.
local normalizeMemo, normalizeMemoCount = {}, 0
local NORMALIZE_MEMO_MAX = 4096

function ItemKey.Normalize(raw)
	if type(raw) ~= "string" then
		return NormalizeUncached(raw)
	end
	local hit = normalizeMemo[raw]
	if hit ~= nil then
		return hit or nil
	end
	local out = NormalizeUncached(raw)
	if normalizeMemoCount >= NORMALIZE_MEMO_MAX then
		normalizeMemo, normalizeMemoCount = {}, 0
	end
	normalizeMemo[raw] = out or false
	normalizeMemoCount = normalizeMemoCount + 1
	return out
end

-- Accounting-safe normalizer that preserves "name:..." fallback keys.
---@param raw any
---@return string|nil
function ItemKey.NormalizeAccounting(raw)
	if type(raw) == "string" and raw:match("^name:.+") then
		return raw
	end
	return ItemKey.Normalize(raw)
end

-- Returns true if str looks like an unresolved raw key rather than a human item name.
---@param str any
---@return boolean
function ItemKey.IsRawKey(str)
	if type(str) ~= "string" or str == "" then
		return true
	end
	if str:match("^i:%d+") or str:match("^p:%d+") or str:match("^%d+$") or str:match("^name:") then
		return true
	end
	return false
end

-- The client answers every load request with ITEM_DATA_LOAD_RESULT. A failed answer lets the next read of the name ask
-- again (at most MAX_REQUESTS times in the session); a successful one needs no request.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ITEM_DATA_LOAD_RESULT", function(_, itemID, success)
		local id = tonumber(itemID)
		if not id or not requestedIds[id] or success == true then
			return
		end
		failedIds[id] = true
		Agio.Log("debug", "itemkey", "item.load_failed", "The client could not load a requested item: the next read asks again",
			{ itemID = id, requests = requestedIds[id] })
	end)
end

-- Resolves a human-readable item name from hintName, C_Item/GetItemInfo
-- (asking RequestLoadItemDataByID for an uncached ID: once, and again after a failed answer, up to MAX_REQUESTS),
-- or the localized label "Objeto #<id>" (ItemKey.NumberLabel).
---@param raw any
---@param hintName string|nil
---@return string
function ItemKey.GetName(raw, hintName)
	if type(hintName) == "string" and hintName ~= "" and not ItemKey.IsRawKey(hintName) then
		return hintName
	end
	if type(raw) == "string" then
		local named = raw:match("^name:(.+)$")
		if named and named ~= "" then
			return named
		end
	end

	local id = ItemKey.ToID(raw)

	if id and id > 0 then
		if Agio.Client.Has("GetItemInfo") then
			local ok, name = Agio.SafeCall("itemkey", "citem.info", function()
				return (Agio.Client.GetItemInfo(id))
			end)
			if ok and type(name) == "string" and name ~= "" then
				return name
			end
			local sent = requestedIds[id] or 0
			if sent == 0 or (failedIds[id] and sent < MAX_REQUESTS) then
				failedIds[id] = nil
				requestedIds[id] = sent + 1
				Agio.SafeCall("itemkey", "citem.request", Agio.Client.RequestLoadItemDataByID, id)
			end
		end
		return ItemKey.NumberLabel(id)
	end

	if type(hintName) == "string" and hintName ~= "" then
		return hintName
	end
	return ItemKey.GenericLabel()
end

function ItemKey.ResetForTests()
	requestedIds = {}
	failedIds = {}
end
