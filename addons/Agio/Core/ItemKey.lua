local Agio = _G.Agio or {}
_G.Agio = Agio

local ItemKey = {}
Agio.ItemKey = ItemKey

local requestedIds = {}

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

-- The random-enchant suffix of an item key ("i:<id>:<suffix>"), 0 when it has none.
---@param raw any
---@return number
local function SuffixOf(raw)
	if type(raw) == "table" then
		return math.floor(tonumber(raw.itemSuffix) or 0)
	end
	if type(raw) == "string" then
		local _, suffix = raw:match("^i:(%d+):(%d+)")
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

-- Resolves a human-readable item name from hintName, C_Item/GetItemInfo
-- (triggering RequestLoadItemDataByID once per ID if uncached), or the localized label "Objeto #<id>" (ItemKey.NumberLabel).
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
			if not requestedIds[id] then
				requestedIds[id] = true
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
end
