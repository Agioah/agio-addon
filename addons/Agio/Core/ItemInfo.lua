-- Core item classification shared by every module: stackable vs non-stackable.
-- The single source of truth is the client item metadata (GetItemInfo / C_Item.GetItemInfo,
-- 8th return value `maxStack`). A stackable item has maxStack > 1 (materials, ore, herbs,
-- cloth, consumables); a non-stackable item has maxStack == 1 (weapons, armor, trinkets,
-- recipes, pets, mounts, bags).
--
-- The client caches item metadata lazily. When the item is not cached yet this module returns
-- nil and asks the client to load it, so callers keep their legacy behaviour (stackable) until
-- the real value arrives. Nothing here touches frames or the auction house.
local Agio = _G.Agio or {}
_G.Agio = Agio

local ItemInfo = {}
Agio.ItemInfo = ItemInfo

local STACKABLE = "stackable"
local NON_STACKABLE = "non_stackable"

-- id -> maxStack, filled lazily from the client.
local cache = {}
-- id -> true, so RequestLoadItemDataByID is sent once per item.
local requested = {}

local function IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val)
end

local function SafeMaxStack(val)
	if IsSecret(val) then
		return nil
	end
	local n = tonumber(val)
	if not n or n <= 0 then
		return nil
	end
	return math.floor(n)
end

--- Extracts a positive itemID from a table, number, hyperlink or "i:<id>" key.
---@param source any
---@return number|nil
function ItemInfo.ToID(source)
	if type(source) == "table" then
		local known = tonumber(source.maxStack)
		if known and known > 0 then
			-- The caller already knows the answer; no id needed.
			return nil
		end
		if source.itemKey ~= nil then
			return ItemInfo.ToID(source.itemKey)
		end
		local id = tonumber(source.itemID) or tonumber(source.id)
		return (id and id > 0) and math.floor(id) or nil
	end
	if Agio.ItemKey and type(Agio.ItemKey.ToID) == "function" then
		return Agio.ItemKey.ToID(source)
	end
	return nil
end

--- Reads `maxStack` from the client for an id or link. Returns nil while it is not cached.
---@param idOrLink number|string
---@return number|nil
function ItemInfo.QueryMaxStack(idOrLink)
	if type(idOrLink) ~= "number" and type(idOrLink) ~= "string" then
		return nil
	end

	if not Agio.Client.Has("GetItemInfo") then
		return nil
	end
	local ok, info = Agio.SafeCall("iteminfo", "citem.maxStack", function()
		return (Agio.Client.GetItemInfo(idOrLink))
	end)
	if ok and type(info) == "table" then
		local n = SafeMaxStack(info.maxStack or info.itemStackCount or info.stackCount)
		if n then
			return n
		end
	end
	-- The classic positional values; maxStack is the 8th.
	local okPos, maxStack = Agio.SafeCall("iteminfo", "getItemInfo.maxStack", function()
		local _, _, _, _, _, _, _, ms = Agio.Client.GetItemInfo(idOrLink)
		return ms
	end)
	if okPos then
		return SafeMaxStack(maxStack)
	end
	return nil
end

--- Item quality (0-7) of an id, link or "i:<id>" key. nil while the client has not cached the item; the first miss
--- also requests the item so the next call answers.
---@param source any
---@return number|nil
function ItemInfo.Quality(source)
	local id = ItemInfo.ToID(source)
	if not id then
		return nil
	end
	if Agio.Client.Has("GetItemQualityByID") then
		local ok, quality = Agio.SafeCall("iteminfo", "quality", Agio.Client.GetItemQualityByID, id)
		if ok and type(quality) == "number" then
			return quality
		end
	end
	ItemInfo.Request(id)
	return nil
end

--- Requests the client to load an item's metadata (once per id) so the next resolve works.
---@param id number|nil
function ItemInfo.Request(id)
	local itemID = tonumber(id)
	if not itemID or itemID <= 0 or requested[itemID] then
		return
	end
	requested[itemID] = true
	Agio.SafeCall("iteminfo", "request", Agio.Client.RequestLoadItemDataByID, itemID)
end

-- Ids requested per tick and seconds between ticks of ItemInfo.RequestSpread.
local SPREAD_PER_TICK = 3
local SPREAD_TICK_SEC = 0.2

--- Requests the data of many items (ItemInfo.Request, once per id) spread over time, SPREAD_PER_TICK ids every
--- SPREAD_TICK_SEC, so the client is not flooded and names and icons are ready before the windows show them. Without
--- the client's timer all ids are requested at once. onDone (optional) runs after the last id is requested.
---@param ids number[]
---@param onDone fun()|nil
function ItemInfo.RequestSpread(ids, onDone)
	local timer = _G.C_Timer
	local spread = timer ~= nil and type(timer.After) == "function"
	local index = 0
	local function Tick()
		local limit = spread and SPREAD_PER_TICK or math.huge
		local n = 0
		while n < limit do
			index = index + 1
			if not ids[index] then
				if onDone then
					onDone()
				end
				return
			end
			ItemInfo.Request(ids[index])
			n = n + 1
		end
		if spread then
			timer.After(SPREAD_TICK_SEC, Tick)
		end
	end
	Tick()
end

-- ---------------------------------------------------------------------------
-- Icon textures (one chain for every window: AH buy/sell/sniper, side chart, mail)
-- ---------------------------------------------------------------------------

local DEFAULT_ICON = 134400
local DEFAULT_ICON_PATH = "Interface\\Icons\\INV_Misc_QuestionMark"

--- Rejects everything that would leave a texture blank: nil, 0, a negative number, "" and a string
--- made only of spaces. Returns the usable value untouched (fileID number or texture path string).
---@param val any
---@return number|string|nil
function ItemInfo.ValidIcon(val)
	if IsSecret(val) then
		return nil
	end
	if type(val) == "number" then
		if val > 0 then
			return val
		end
		return nil
	end
	if type(val) == "string" then
		local trimmed = val:match("^%s*(.-)%s*$")
		if trimmed ~= "" then
			return trimmed
		end
	end
	return nil
end

--- Positive itemID of any descriptor, ignoring the maxStack shortcut of ToID.
---@param source any
---@return number|nil
local function IconID(source)
	if type(source) == "table" then
		local id = tonumber(source.itemID) or tonumber(source.id)
		if not id and type(source.itemKey) == "table" then
			id = tonumber(source.itemKey.itemID)
		end
		return (id and id > 0) and math.floor(id) or nil
	end
	if type(source) == "number" then
		return (source > 0) and math.floor(source) or nil
	end
	return ItemInfo.ToID(source)
end

--- Icon candidates for an item, in the order a texture owner must try them on WoW Forever (16001):
--- `GetItemIcon(id)`, `C_Item.GetItemIconByID(id)`, `GetItemInfo(id)` (10th), `GetItemInfoInstant(id)`
--- (5th) and finally the icon the caller already carries. Every value is validated with ValidIcon.
--- `C_Item.GetItemIcon` is never called: on 16001 it requires an ItemLocation, so a bare itemID raises
--- "Usage: local icon = C_Item.GetItemIcon(itemLocation)" (same trap as the item link call fixed for
--- `Agio.AH.Api.GetItemLink`).
---@param source any
---@return table<number|string>
function ItemInfo.IconCandidates(source)
	local out, seen = {}, {}
	local function add(val)
		local icon = ItemInfo.ValidIcon(val)
		if icon and not seen[icon] then
			seen[icon] = true
			out[#out + 1] = icon
		end
	end

	local id = IconID(source)
	if id then
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("iteminfo", "icon.legacy", _G.GetItemIcon, id)
			if ok then add(icon) end
		end
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("iteminfo", "icon.byID", Agio.Client.GetItemIconByID, id)
			if ok then add(icon) end
		end
		if Agio.Client.Has("GetItemInfo") then
			local ok, icon = Agio.SafeCall("iteminfo", "icon.citem", function()
				local first, _, _, _, _, _, _, _, _, tenth = Agio.Client.GetItemInfo(id)
				-- Some builds return the item as a table; Forever returns the classic positional values.
				if type(first) == "table" then
					return first.icon or first.iconFileID
				end
				return tenth
			end)
			if ok then add(icon) end
		end
		if Agio.Client.Has("GetItemInfoInstant") then
			local ok, icon = Agio.SafeCall("iteminfo", "icon.instant", function()
				return select(5, Agio.Client.GetItemInfoInstant(id))
			end)
			if ok then add(icon) end
		end
	end
	if type(source) == "table" then
		add(source.icon)
	end
	return out
end

--- First icon a non-frame caller can use: an already-known icon (validated) first, so bag rows never
--- pay an extra client call, then the client chain. nil when nothing resolves.
---@param source any
---@param explicit any an icon the caller already carries (bag item, offer, History365 metadata)
---@return number|string|nil
function ItemInfo.ResolveIcon(source, explicit)
	local known = ItemInfo.ValidIcon(explicit)
	if known then
		return known
	end
	if type(source) == "table" then
		known = ItemInfo.ValidIcon(source.icon)
		if known then
			return known
		end
	end
	local list = ItemInfo.IconCandidates(source)
	return list[1]
end

--- The name Agio ships for an item (Agio.DisenchantYields.materialNames), in the language shown: its Spanish or English
--- name, and the English one for any other language. Only a last resort: ItemInfo.Name uses it while the client has no
--- name for the item. nil for any other item.
---@param id number
---@return string|nil
function ItemInfo.KnownName(id)
	local data = Agio.DisenchantYields
	local names = data and data.materialNames and data.materialNames[id]
	if type(names) ~= "table" then
		return nil
	end
	local lang = (Agio.Strings and Agio.Strings.Lang) and Agio.Strings.Lang() or "en"
	return names[lang] or names.en
end

--- The name of an item as the client gives it: the item catalog's stored record first (client names only, kept across
--- sessions, so it is there right after a /reload), then C_Item.GetItemNameByID (answers at once, even for an item the
--- client has not cached), then the client's own cache (C_Item.GetItemInfo). nil while the client has none.
--- A caller that keeps the name beyond the frame reads this one, so a name Agio ships is never kept for good.
---@param source any itemID, "i:<id>" key or link
---@return string|nil
function ItemInfo.ClientName(source)
	local id = ItemInfo.ToID(source)
	if not id then
		return nil
	end
	local catalog = Agio.ItemCatalog
	local rec = catalog and catalog.Get and catalog.Get(id) or nil
	if rec and type(rec.name) == "string" and rec.name ~= "" then
		return rec.name
	end
	if Agio.Client.Has("GetItemNameByID") then
		local ok, name = Agio.SafeCall("iteminfo", "name.instant", Agio.Client.GetItemNameByID, id)
		if ok and type(name) == "string" and not IsSecret(name) and name ~= "" then
			return name
		end
	end
	if Agio.Client.Has("GetItemInfo") then
		local ok, name = Agio.SafeCall("iteminfo", "name.client", function()
			return (Agio.Client.GetItemInfo(id))
		end)
		if ok and type(name) == "string" and not IsSecret(name) and name ~= "" then
			return name
		end
	end
	return nil
end

--- The name of an item in the language shown, and whether it is the name Agio ships (shipped): ItemInfo.ClientName first.
--- While the client has none, the disenchant materials show the name Agio ships (ItemInfo.KnownName) and the item is requested
--- from the client: its answer (ITEM_INFO_LOADED) makes the windows read the name again. A reader that keeps the name (a row,
--- an index) keeps it only while shipped is false, and reads again when the client answers. nil for an item with no name at all.
---@param source any itemID, "i:<id>" key or link
---@return string|nil name
---@return boolean|nil shipped true when the name is the one Agio ships
function ItemInfo.Shown(source)
	local name = ItemInfo.ClientName(source)
	if name then
		return name, false
	end
	local id = ItemInfo.ToID(source)
	if not id then
		return nil, nil
	end
	local known = ItemInfo.KnownName(id)
	if known then
		ItemInfo.Request(id)
		return known, true
	end
	return nil, nil
end

--- The name of an item in the language shown (ItemInfo.Shown without the flag).
---@param source any itemID, "i:<id>" key or link
---@return string|nil
function ItemInfo.Name(source)
	return (ItemInfo.Shown(source))
end

--- The icon of an item without the item being cached: the catalog record's icon first, then C_Item.GetItemIconByID
--- (the client answers for an uncached item). nil when neither knows it.
---@param source any itemID, "i:<id>" key or link
---@return number|string|nil
function ItemInfo.InstantIcon(source)
	local id = ItemInfo.ToID(source)
	if not id then
		return nil
	end
	local catalog = Agio.ItemCatalog
	local rec = catalog and catalog.Get and catalog.Get(id) or nil
	local known = rec and ItemInfo.ValidIcon(rec.icon) or nil
	if known then
		return known
	end
	if Agio.Client.Has("GetItemIconByID") then
		local ok, icon = Agio.SafeCall("iteminfo", "icon.instant", function()
			return (Agio.Client.GetItemIconByID(id))
		end)
		if ok then
			return ItemInfo.ValidIcon(icon)
		end
	end
	return nil
end

ItemInfo.DEFAULT_ICON = DEFAULT_ICON
ItemInfo.DEFAULT_ICON_PATH = DEFAULT_ICON_PATH

--- Numeric max stack for any item descriptor.
--- Accepts `{ maxStack = n }`, `{ itemID = id }`, `{ id = id }`, a number, an "i:<id>" key or a link.
--- Returns nil when the client has not cached the item yet.
---@param source any
---@param explicit number|nil an already-read maxStack
---@return number|nil
function ItemInfo.Resolve(source, explicit)
	local n = SafeMaxStack(explicit)
	if n then
		return n
	end
	if type(source) == "table" then
		n = SafeMaxStack(source.maxStack)
		if n then
			return n
		end
	end
	local id = ItemInfo.ToID(source)
	if not id then
		return nil
	end
	if cache[id] then
		return cache[id]
	end
	local value = ItemInfo.QueryMaxStack(id)
	if value then
		cache[id] = value
		return value
	end
	ItemInfo.Request(id)
	return nil
end

--- The stack size of an item, one rule for every module: the explicit value, then the saved item catalog (the stored
--- record, the same answer IsStackable gives), then the client's cache. nil while none of them knows it.
---@param source any an item descriptor (see ItemInfo.Resolve)
---@param explicit number|nil an already-read maxStack
---@return number|nil
function ItemInfo.MaxStack(source, explicit)
	local n = SafeMaxStack(explicit)
	if n then
		return n
	end
	local catalog = Agio.ItemCatalog
	local rec = catalog and catalog.Get and catalog.Get(source) or nil
	n = rec and SafeMaxStack(rec.maxStack) or nil
	if n then
		return n
	end
	return ItemInfo.Resolve(source)
end

--- True only when the item is proven non-stackable (maxStack == 1). An item still waiting
--- for its client metadata is treated as stackable, which preserves the legacy behaviour.
---@param source any
---@param explicit number|nil
---@return boolean
function ItemInfo.IsNonStackable(source, explicit)
	return ItemInfo.Resolve(source, explicit) == 1
end

---@param source any
---@param explicit number|nil
---@return boolean
function ItemInfo.IsStackable(source, explicit)
	-- One rule: the item catalog answers for every stored item; the client's maxStack is the fallback while it does not.
	local catalog = Agio.ItemCatalog
	local stored = catalog and catalog.IsStackable and catalog.IsStackable(source)
	if stored ~= nil then
		return stored
	end
	return not ItemInfo.IsNonStackable(source, explicit)
end

--- "stackable" | "non_stackable"; nil when the item is not cached yet.
---@param source any
---@param explicit number|nil
---@return string|nil
function ItemInfo.Classify(source, explicit)
	local n = ItemInfo.Resolve(source, explicit)
	if not n then
		return nil
	end
	return n > 1 and STACKABLE or NON_STACKABLE
end

--- Copies the resolved maxStack onto an item/offer table when the client knows it.
---@param target table|nil
---@return table|nil
function ItemInfo.Apply(target)
	if type(target) ~= "table" then
		return target
	end
	local n = ItemInfo.Resolve(target)
	if n then
		target.maxStack = n
	end
	return target
end

-- ---------------------------------------------------------------------------
-- Auction House eligibility (item template only)
-- ---------------------------------------------------------------------------
-- An item the Auction House cannot take is one whose template is bind on pickup, bind to quest or bound to the account.
-- "quest" is the quest bind type (bindType 4), not the quest item class: a quest item that is not bound stays auctionable.
-- Only the template decides: a bind-on-equip template stays auctionable even when this copy is already soulbound. The item
-- catalog (Agio.ItemCatalog) holds the template of every item it has filled and answers first; the client template is the
-- fallback for an item the catalog does not store yet.

-- bindType of C_Item.GetItemInfo: LE_ITEM_BIND_ON_ACQUIRE and LE_ITEM_BIND_QUEST.
local BIND_ON_ACQUIRE = 1
local BIND_QUEST = 4

-- id -> { auctionable = boolean, reason = string|nil }, kept only for items whose template the client has answered.
local auctionCache = {}

--- Template fields of an item (classID, bindType) read from C_Item.GetItemInfo, or nil while it is not cached.
---@param id number
---@return { classID: number, bindType: number }|nil
local function ReadTemplate(id)
	if not Agio.Client.Has("GetItemInfo") then
		return nil
	end
	local ok, values = Agio.SafeCall("iteminfo", "auction.template", function()
		return { Agio.Client.GetItemInfo(id) }
	end)
	if not ok or type(values) ~= "table" or type(values[1]) ~= "string" then
		return nil
	end
	local classID, bindType = values[12], values[14]
	if IsSecret(classID) or IsSecret(bindType) then
		return nil
	end
	if type(classID) ~= "number" or type(bindType) ~= "number" then
		return nil
	end
	return { classID = classID, bindType = bindType }
end

--- Whether the template is bound to the account (C_Item.IsItemBindToAccount, or C_Item.IsItemBindToAccountUntilEquip).
--- true, false, or nil when a client call failed or returned a secret value (the caller then does not decide).
---@param id number
---@return boolean|nil
local function ReadAccountBound(id)
	local api = _G.C_Item
	if type(api) ~= "table" or type(api.IsItemBindToAccount) ~= "function"
		or type(api.IsItemBindToAccountUntilEquip) ~= "function" then
		return nil
	end
	local okAccount, bound = Agio.SafeCall("iteminfo", "auction.bindAccount", api.IsItemBindToAccount, id)
	local okEquip, boundUntilEquip = Agio.SafeCall("iteminfo", "auction.bindAccountEquip", api.IsItemBindToAccountUntilEquip, id)
	if not okAccount or not okEquip or IsSecret(bound) or IsSecret(boundUntilEquip) then
		return nil
	end
	return bound == true or boundUntilEquip == true
end

--- Whether the Auction House can take the item, judged by its template. Returns true, or false with the reason
--- ("bind_on_pickup", "quest" or "account_bound"). The item catalog answers first, on every call; the client template
--- answers while the catalog does not store the item (and is cached per id). Returns nil while neither knows the item:
--- the caller keeps the item visible, the item is requested, and the next call evaluates it again.
---@param source any itemID, item link or "i:<id>" key
---@return boolean|nil auctionable
---@return string|nil reason
function ItemInfo.IsAuctionable(source)
	local id = ItemInfo.ToID(source)
	if not id then
		return nil, nil
	end
	-- The catalog is asked before the cache: a stored answer is never shadowed by a client verdict cached earlier.
	local catalog = Agio.ItemCatalog
	if catalog and type(catalog.IsAuctionable) == "function" then
		local auctionable, reason = catalog.IsAuctionable(id)
		if auctionable ~= nil then
			return auctionable, reason
		end
	end

	local known = auctionCache[id]
	if known then
		return known.auctionable, known.reason
	end

	local template = ReadTemplate(id)
	if not template then
		ItemInfo.Request(id)
		return nil, nil
	end

	local verdict
	if template.bindType == BIND_ON_ACQUIRE then
		verdict = { auctionable = false, reason = "bind_on_pickup" }
	elseif template.bindType == BIND_QUEST then
		verdict = { auctionable = false, reason = "quest" }
	else
		local accountBound = ReadAccountBound(id)
		if accountBound == nil then
			return nil, nil
		end
		verdict = accountBound and { auctionable = false, reason = "account_bound" } or { auctionable = true }
	end

	auctionCache[id] = verdict
	return verdict.auctionable, verdict.reason
end

-- ---------------------------------------------------------------------------
-- Header subtitle metadata (#241): item level for equipment, capacity for containers
-- ---------------------------------------------------------------------------

local CLASS_CONTAINER = 1
local CLASS_WEAPON = 2
local CLASS_ARMOR = 4

local function ContainerSlotPattern()
	local globalFmt = rawget(_G, "CONTAINER_SLOTS")
	if type(globalFmt) ~= "string" or globalFmt == "" then
		return nil
	end
	-- Escape every Lua pattern magic character including '%' first so positional tokens (%1$d, %2$s)
	-- and stray '%' characters can never become invalid capture back-references.
	local pat = globalFmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")
	-- Literal escaped percent ('%%') becomes a sentinel so it is not treated as a format token.
	local pctSentinel = "\1PCT\1"
	pat = pat:gsub("%%%%%%%%", pctSentinel)
	-- Replace WoW plural sequences (|4one:many; or Slavic |4one:two:many;) with a non-greedy match.
	pat = pat:gsub("|4[^;]-;", ".-")
	-- Convert positional or plain %d / %s specifiers; only %d captures the slot count.
	local digitCount = 0
	pat = pat:gsub("%%%%(%d*)%%%$d", function()
		digitCount = digitCount + 1
		return "(%d+)"
	end)
	pat = pat:gsub("%%%%d", function()
		digitCount = digitCount + 1
		return "(%d+)"
	end)
	pat = pat:gsub("%%%%%d*%%%$s", ".+")
	pat = pat:gsub("%%%%s", ".+")
	pat = pat:gsub(pctSentinel, "%%%%")
	if digitCount ~= 1 then
		return nil
	end
	return "^" .. pat .. "$"
end

--- Reads real container slot count from an explicit field on `source` or from C_TooltipInfo.GetItemByID.
--- Returns nil when capacity cannot be read (never guesses).
---@param source any
---@param id number
---@return integer|nil
local function ReadContainerSlots(source, id)
	if type(source) == "table" then
		local explicit = tonumber(source.slots) or tonumber(source.bagSlots)
		if explicit and explicit > 0 then
			return math.floor(explicit)
		end
	end
	local tipApi = rawget(_G, "C_TooltipInfo")
	if type(tipApi) ~= "table" or type(tipApi.GetItemByID) ~= "function" then
		return nil
	end
	local ok, tipData = Agio.SafeCall("iteminfo", "container.slots", tipApi.GetItemByID, id)
	if not ok or type(tipData) ~= "table" or type(tipData.lines) ~= "table" then
		return nil
	end
	local pat = ContainerSlotPattern()
	if not pat then
		return nil
	end
	for i = 1, #tipData.lines do
		local line = tipData.lines[i]
		local text = type(line) == "table" and line.leftText or nil
		if type(text) == "string" and not IsSecret(text) and text ~= "" then
			local matchOk, matched = Agio.SafeCall("iteminfo", "container.slots.match", string.match, text, pat)
			if not matchOk then
				return nil
			end
			if matched then
				local n = tonumber(matched)
				if n and n > 0 then
					return math.floor(n)
				end
			end
		end
	end
	return nil
end

--- Subtitle info shown under the item name in the Auction House header (#241):
--- - Equipment (Weapon/Armor): `{ kind = "gear", itemLevel = N }`
--- - Container (Bag/Quiver/Profession bag): `{ kind = "bag", slots = N, subType = string|nil }`
--- Returns nil when the item is neither, when its metadata is not loaded yet (requests it once),
--- or when a container's real slot capacity cannot be read.
---@param source any
---@return { kind: string, itemLevel: integer|nil, slots: integer|nil, subType: string|nil }|nil
function ItemInfo.SubtitleInfo(source)
	local id = IconID(source)
	if not id then
		return nil
	end
	if not Agio.Client.Has("GetItemInfo") then
		return nil
	end
	local ok, values = Agio.SafeCall("iteminfo", "subtitle.info", function()
		return { Agio.Client.GetItemInfo(id) }
	end)
	if not ok or type(values) ~= "table" or type(values[1]) ~= "string" then
		ItemInfo.Request(id)
		return nil
	end
	local ilvl, subType, equipLoc, classID = values[4], values[7], values[9], values[12]
	if IsSecret(ilvl) or IsSecret(subType) or IsSecret(equipLoc) or IsSecret(classID) then
		return nil
	end
	if classID == CLASS_CONTAINER or equipLoc == "INVTYPE_BAG" then
		local slots = ReadContainerSlots(source, id)
		if not slots then
			return nil
		end
		local label = (type(subType) == "string" and subType ~= "") and subType or nil
		return { kind = "bag", slots = slots, subType = label }
	end
	if classID == CLASS_WEAPON or classID == CLASS_ARMOR then
		local lvl = tonumber(ilvl)
		if lvl and lvl > 0 then
			return { kind = "gear", itemLevel = math.floor(lvl) }
		end
	end
	return nil
end

function ItemInfo.ResetForTests()
	cache = {}
	requested = {}
	auctionCache = {}
end

ItemInfo.STACKABLE = STACKABLE
ItemInfo.NON_STACKABLE = NON_STACKABLE

-- The client reports every item it finished loading. An item this module asked for (ItemInfo.Request) is announced as
-- ITEM_INFO_LOADED with its itemID, so a window that showed a placeholder can read the name, icon and quality again.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ITEM_DATA_LOAD_RESULT", function(_, itemID, success)
		local id = tonumber(itemID)
		if not id or not requested[id] or success ~= true then
			return
		end
		Agio.Log("debug", "iteminfo", "item.loaded", "Requested item loaded by the client", { itemID = id })
		if Agio.Events.Emit then
			Agio.Events.Emit((Agio.Contracts and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED", id)
		end
	end)
end

return ItemInfo
