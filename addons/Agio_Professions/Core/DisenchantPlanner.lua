local Agio = _G.Agio or {}
_G.Agio = Agio

-- Disenchant planner (Agio.DisenchantPlanner): pure planning, safety filtering, strict bag-slot verification and
-- session material tracking for the Disenchant window (#203). No frames, no timers, no event registration at load.
-- Every client read lives in the Reader table so offline tests can substitute bag and state snapshots cleanly.
-- Spec: docs/spec/08-PROFESSIONS-HUB.md section 13.

local Planner = {}
Agio.DisenchantPlanner = Planner

local LOG = "disenchant"
local ENCHANTING_SKILL_LINE = 333
local EPIC_QUALITY = 4
local BACKPACK_BAG = 0
local MAX_CARRIED_BAG = 4
local NO_MATERIALS = "—" -- the summary of an item whose materials are not known

-- Decided by the owner for this version (#203): soulbound items are left out of the list and counted in its note.
Planner.LEAVE_OUT_SOULBOUND = true

---@class DisenchantBagItem
---@field bag number
---@field slot number
---@field itemID number
---@field itemGUID string|nil
---@field link string|nil
---@field name string
---@field quality number|nil
---@field icon number|string|nil
---@field stackCount number
---@field isLocked boolean
---@field isBound boolean|nil
---@field itemLevel number|nil
---@field classID number|nil
---@field equipLoc string|nil

---@class DisenchantRow
---@field bag number
---@field slot number
---@field itemID number
---@field itemGUID string|nil
---@field link string|nil
---@field name string
---@field quality number|nil
---@field icon number|string|nil
---@field stackCount number
---@field isLocked boolean
---@field ahValue number
---@field deValue number
---@field diff number
---@field matSummary string
---@field hasMaterials boolean the materials it can give are known
---@field requiredSkill number|nil
---@field playerSkill number|nil
---@field skillOk boolean
---@field refusal number 0, or the order in which the game refused it in this session

---@class DisenchantState
---@field hasEnchanting boolean
---@field skillRank number|nil
---@field inCombat boolean
---@field bagsFull boolean
---@field lootOpen boolean
---@field isCasting boolean

---@class DisenchantPlan
---@field items DisenchantRow[]
---@field target DisenchantRow|nil the next item: the only one the button may act on
---@field second DisenchantRow|nil the item that follows it
---@field focus DisenchantRow|nil the item the aside shows: the next one, or the one that needs the least skill when none is
---@field blockedReason string|nil
---@field canDisenchant boolean
---@field excluded { ahHigher: number, epic: number, equipmentSet: number, hidden: number, ineligible: number, noValue: number, soulbound: number, bagLocked: number, noPrice: number }
---@field totals { count: number, deValue: number, totalGain: number }
---@field hiddenCount number

---@class DisenchantSessionEntry
---@field itemID number
---@field name string
---@field icon number|string|nil
---@field qty number
---@field unitPrice number|nil
---@field totalValue number|nil

---@class DisenchantSessionSummary
---@field count number
---@field items DisenchantSessionEntry[]
---@field totalValue number
---@field hasUnpriced boolean

-- ---------------------------------------------------------------------------
-- Pure helpers
-- ---------------------------------------------------------------------------

local function Log(level, event, msg, data)
	if Agio.Log then
		Agio.Log(level, LOG, event, msg, data)
	end
end

local function ItemName(itemID, fallback)
	local info = Agio.ItemInfo
	if info and type(info.Name) == "function" then
		local n = info.Name(itemID)
		if type(n) == "string" and n ~= "" and n ~= ("Item " .. tostring(itemID)) then
			return n
		end
	end
	if type(fallback) == "string" and fallback ~= "" then
		return fallback
	end
	local known = Agio.DisenchantYields and Agio.DisenchantYields.materialNames and Agio.DisenchantYields.materialNames[itemID]
	if type(known) == "table" then
		local lang = Agio.Strings and type(Agio.Strings.Lang) == "function" and Agio.Strings.Lang() or "en"
		local name = known[lang] or known.en
		if type(name) == "string" and name ~= "" then
			return name
		end
	end
	return tostring(itemID)
end

local function ItemIcon(itemID, fallback)
	local info = Agio.ItemInfo
	if info and type(info.InstantIcon) == "function" then
		local ic = info.InstantIcon(itemID)
		if ic and ic ~= 0 then
			return ic
		end
	end
	if fallback and fallback ~= 0 then
		return fallback
	end
	return 134400
end

local function MarketPrice(itemID, link)
	local engine = Agio.PriceEngine
	if not (engine and type(engine.GetReference) == "function") then
		return nil
	end
	local key = "i:" .. tostring(itemID)
	if link ~= nil and Agio.ItemKey and type(Agio.ItemKey.LinkSuffix) == "function" then
		local suffix = Agio.ItemKey.LinkSuffix(link)
		if suffix and suffix ~= 0 then
			key = key .. ":" .. tostring(suffix)
		end
	end
	local price = engine.GetReference(key, { market = true, exact = true })
	if type(price) == "number" and price > 0 then
		return price
	end
	return nil
end

--- The amount of one expected material: "1", or "1–2".
local function AmountText(row)
	local minQ = tonumber(row.min) or 1
	local maxQ = tonumber(row.max) or minQ
	return minQ == maxQ and tostring(minQ) or (tostring(minQ) .. "–" .. tostring(maxQ))
end

---@class DisenchantMaterialLine
---@field itemID number
---@field name string
---@field icon number|string
---@field quality number|nil nil while the client has not loaded the item (asking for it requests it)
---@field amount string
---@field percent number the chance as a whole percentage; 0 when it is below 1 %

--- Every material an item can give, the highest chance first (Agio.Disenchant.ExpectedMaterials, as the item tooltip's value).
---@param itemID number
---@return DisenchantMaterialLine[]
function Planner.MaterialLines(itemID)
	local de = Agio.Disenchant
	local source = de and type(de.ExpectedMaterials) == "function" and de.ExpectedMaterials(itemID) or {}
	local sorted = {}
	for i = 1, #source do
		sorted[i] = source[i]
	end
	table.sort(sorted, function(a, b)
		if (a.chance or 0) ~= (b.chance or 0) then
			return (a.chance or 0) > (b.chance or 0)
		end
		return a.material < b.material
	end)
	local lines = {}
	for i = 1, #sorted do
		local row = sorted[i]
		local percent = (row.chance or 0) * 100
		lines[i] = {
			itemID = row.material,
			name = ItemName(row.material),
			icon = ItemIcon(row.material),
			quality = Agio.ItemInfo and Agio.ItemInfo.Quality(row.material) or nil,
			amount = AmountText(row),
			percent = percent < 1 and 0 or math.floor(percent + 0.5),
		}
	end
	return lines
end

--- Builds the single-line summary of the most likely expected material (e.g. "1–2 Essence").
---@param itemID number
---@return string
function Planner.MaterialSummary(itemID)
	local de = Agio.Disenchant
	if not (de and type(de.ExpectedMaterials) == "function") then
		return NO_MATERIALS
	end
	local rows = de.ExpectedMaterials(itemID)
	if type(rows) ~= "table" or #rows == 0 then
		return NO_MATERIALS
	end
	local best = rows[1]
	for i = 2, #rows do
		if (rows[i].chance or 0) > (best.chance or 0) then
			best = rows[i]
		end
	end
	return AmountText(best) .. " " .. ItemName(best.material)
end

--- True when a bag addon locks the item (Agio.BagLock, the one adapter Sell and Mail ask too).
---@param itemID number
---@return boolean
function Planner.IsBagLocked(itemID)
	local lock = Agio.BagLock
	return lock ~= nil and type(lock.IsLocked) == "function" and lock.IsLocked(itemID) == true
end

--- Strictly verifies that the live bag slot still holds the exact item planned for the click.
--- Checks slot coordinates, itemID, unique itemGUID (when present on the planned target), link, stackCount and lock state.
---@param live DisenchantBagItem|nil
---@param planned DisenchantRow|DisenchantBagItem|nil
---@return boolean ok
---@return string|nil reason
function Planner.VerifyTarget(live, planned)
	if type(planned) ~= "table" then
		return false, "no_target"
	end
	if type(live) ~= "table" then
		return false, "missing"
	end
	if live.bag ~= planned.bag or live.slot ~= planned.slot then
		return false, "moved"
	end
	if live.itemID ~= planned.itemID then
		return false, "item_changed"
	end
	if planned.itemGUID ~= nil and planned.itemGUID ~= "" then
		if live.itemGUID == nil or live.itemGUID == "" or live.itemGUID ~= planned.itemGUID then
			return false, "guid_mismatch"
		end
	elseif live.itemGUID ~= nil and live.itemGUID ~= "" then
		-- The planned target lacked a GUID while the live slot has one: do not guess equality.
		return false, "guid_mismatch"
	end
	if type(planned.link) ~= "string" or planned.link == "" or live.link ~= planned.link then
		return false, "link_changed"
	end
	if (tonumber(live.stackCount) or 1) ~= (tonumber(planned.stackCount) or 1) then
		return false, "stack_changed"
	end
	if live.isLocked == true then
		return false, "locked"
	end
	return true, nil
end

--- The hidden items, to restore them, by name.
---@param hidden table<number, boolean>
---@return { itemID: number, name: string, icon: number|string|nil, quality: number|nil }[]
function Planner.HiddenItems(hidden)
	local out = {}
	local info = Agio.ItemInfo
	for itemID, flag in pairs(hidden) do
		if flag == true then
			out[#out + 1] = {
				itemID = itemID,
				name = ItemName(itemID),
				icon = ItemIcon(itemID),
				quality = info and type(info.Quality) == "function" and info.Quality(itemID) or nil,
			}
		end
	end
	table.sort(out, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.itemID < b.itemID
	end)
	return out
end

local function CountHidden(hidden)
	if type(hidden) ~= "table" then
		return 0
	end
	local count = 0
	for _, flag in pairs(hidden) do
		if flag == true then
			count = count + 1
		end
	end
	return count
end

-- The rows that may be disenchanted first, then the ones the game refused in this session (in the order of the refusals), then
-- the ones above the player's skill.
local function SortRows(a, b)
	if a.skillOk ~= b.skillOk then
		return a.skillOk
	end
	if a.refusal ~= b.refusal then
		return a.refusal < b.refusal
	end
	if a.diff ~= b.diff then
		return a.diff > b.diff
	end
	if a.deValue ~= b.deValue then
		return a.deValue > b.deValue
	end
	if a.name ~= b.name then
		return a.name < b.name
	end
	if a.bag ~= b.bag then
		return a.bag < b.bag
	end
	return a.slot < b.slot
end

--- Resolves the single highest-priority blocked reason, or nil when disenchanting is allowed.
---@param state DisenchantState
---@param target DisenchantRow|nil
---@param targetUncertain boolean
---@param listed number how many items the list has
---@param setsUnreadable boolean
---@return string|nil
local function ResolveBlockedReason(state, target, targetUncertain, listed, setsUnreadable)
	if not state.hasEnchanting then
		return "no_enchanting"
	end
	if state.inCombat then
		return "in_combat"
	end
	if state.isCasting then
		return "casting"
	end
	if state.lootOpen then
		return "loot_open"
	end
	if state.bagsFull then
		return "bags_full"
	end
	if listed == 0 then
		return "empty"
	end
	if setsUnreadable then
		return "sets_unreadable"
	end
	if not target then
		return "low_skill"
	end
	if targetUncertain or target.isLocked then
		return "target_uncertain"
	end
	return nil
end

--- Pure planner: filters, prices, sorts the bag snapshot and picks the single next safe target.
---@param bagItems DisenchantBagItem[]
---@param opts? { state?: DisenchantState, equipmentSet?: table<string, boolean>, hidden?: table<number, boolean>, previousTarget?: DisenchantRow|nil, uncertain?: boolean, setsUnreadable?: boolean, refused?: table<string, number> }
---@return DisenchantPlan
function Planner.BuildPlan(bagItems, opts)
	local o = type(opts) == "table" and opts or {}
	local state = o.state or {
		hasEnchanting = false,
		skillRank = nil,
		inCombat = false,
		bagsFull = false,
		lootOpen = false,
		isCasting = false,
	}
	local equipSet = type(o.equipmentSet) == "table" and o.equipmentSet or {}
	local hidden = type(o.hidden) == "table" and o.hidden or {}
	local refused = type(o.refused) == "table" and o.refused or {}
	local catalog = Agio.ItemCatalog
	local de = Agio.Disenchant

	local excluded = {
		ahHigher = 0,
		epic = 0,
		equipmentSet = 0,
		hidden = 0,
		ineligible = 0,
		noValue = 0,
		soulbound = 0,
		bagLocked = 0,
		noPrice = 0,
	}
	local rows = {}
	local totalDeValue = 0
	local totalGain = 0

	for i = 1, #bagItems do
		local entry = bagItems[i]
		local itemID = entry.itemID
		local slotKey = tostring(entry.bag) .. ":" .. tostring(entry.slot)
		local guidKey = entry.itemGUID and entry.itemGUID ~= "" and entry.itemGUID or nil
		local isEquipSet = (guidKey ~= nil and equipSet[guidKey] == true) or equipSet[slotKey] == true
		if isEquipSet then
			excluded.equipmentSet = excluded.equipmentSet + 1
		elseif hidden[itemID] == true then
			excluded.hidden = excluded.hidden + 1
		else
			local disenchantable, _, rec = nil, nil, nil
			if catalog and type(catalog.IsDisenchantable) == "function" then
				disenchantable, _, rec = catalog.IsDisenchantable(itemID)
			end
			if not disenchantable then
				excluded.ineligible = excluded.ineligible + 1
			else
				local quality = entry.quality or (rec and rec.quality) or nil
				if quality == EPIC_QUALITY then
					excluded.epic = excluded.epic + 1
				elseif entry.isBound == true and Planner.LEAVE_OUT_SOULBOUND then
					excluded.soulbound = excluded.soulbound + 1
				elseif Planner.IsBagLocked(itemID) then
					excluded.bagLocked = excluded.bagLocked + 1
				else
					local desc = de and type(de.Describe) == "function" and de.Describe(itemID) or nil
					local deValue = desc and type(desc.value) == "number" and desc.value > 0 and desc.value or nil
					local ahValue = nil
					local hasLink = type(entry.link) == "string" and entry.link ~= ""
					local suffix = hasLink and Agio.ItemKey and type(Agio.ItemKey.LinkSuffix) == "function"
						and Agio.ItemKey.LinkSuffix(entry.link) or nil
					local baseOk = true
					if suffix == 0 and entry.itemLevel and entry.itemLevel > 0 and Agio.ItemKey and type(Agio.ItemKey.IsBaseVariant) == "function" then
						baseOk = Agio.ItemKey.IsBaseVariant({ itemID = itemID, itemLevel = entry.itemLevel, itemSuffix = 0 }) == true
					end
					if hasLink and suffix ~= nil and baseOk then
						ahValue = MarketPrice(itemID, entry.link)
					end
					if not deValue then
						excluded.noValue = excluded.noValue + 1
					elseif not ahValue then
						-- With no auction price nothing says that the materials are worth more.
						excluded.noPrice = excluded.noPrice + 1
					else
						local diff = deValue - ahValue
						if diff <= 0 then
							excluded.ahHigher = excluded.ahHigher + 1
						else
							local requiredSkill = desc and desc.skill and desc.skill.required or nil
							local playerSkill = state.skillRank
							local skillOk = (requiredSkill == nil) or (type(playerSkill) == "number" and playerSkill >= requiredSkill)
							local matSummary = Planner.MaterialSummary(itemID)
							rows[#rows + 1] = {
								bag = entry.bag,
								slot = entry.slot,
								itemID = itemID,
								itemGUID = entry.itemGUID,
								link = entry.link,
								name = ItemName(itemID, entry.name),
								quality = quality,
								icon = ItemIcon(itemID, entry.icon),
								stackCount = tonumber(entry.stackCount) or 1,
								isLocked = entry.isLocked == true,
								ahValue = ahValue,
								deValue = deValue,
								diff = diff,
								matSummary = matSummary,
								hasMaterials = matSummary ~= NO_MATERIALS,
								requiredSkill = requiredSkill,
								playerSkill = playerSkill,
								skillOk = skillOk,
								refusal = refused[Agio.DisenchantGate.Identity(entry)] or 0,
							}
							totalDeValue = totalDeValue + deValue
							totalGain = totalGain + diff
						end
					end
				end
			end
		end
	end

	table.sort(rows, SortRows)

	local target = rows[1] and rows[1].skillOk and rows[1] or nil
	local second = target and rows[2] and rows[2].skillOk and rows[2] or nil
	local focus = target
	if not focus then
		for i = 1, #rows do
			if not focus or rows[i].requiredSkill < focus.requiredSkill then
				focus = rows[i]
			end
		end
	end
	local uncertain = o.uncertain == true
	if target and o.previousTarget and o.previousTarget.itemID == target.itemID and o.previousTarget.bag == target.bag and o.previousTarget.slot == target.slot then
		local ok = Planner.VerifyTarget(target, o.previousTarget)
		if not ok then
			uncertain = true
		end
	end

	local blockedReason = ResolveBlockedReason(state, target, uncertain, #rows, o.setsUnreadable == true)
	return {
		items = rows,
		target = target,
		second = second,
		focus = focus,
		blockedReason = blockedReason,
		canDisenchant = blockedReason == nil and target ~= nil,
		excluded = excluded,
		totals = {
			count = #rows,
			deValue = totalDeValue,
			totalGain = totalGain,
		},
		hiddenCount = CountHidden(hidden),
	}
end

-- ---------------------------------------------------------------------------
-- Session material tracker
-- ---------------------------------------------------------------------------

--- Creates a fresh session material accumulator for one open window session.
---@return { count: number, materials: table<number, number> }
function Planner.NewSession()
	return { count = 0, materials = {} }
end

--- Records one completed disenchant's material quantities into the session tracker.
---@param session { count: number, materials: table<number, number> }|nil
---@param quantities table<number, number>|nil
function Planner.RecordSession(session, quantities)
	if type(session) ~= "table" or type(quantities) ~= "table" then
		return
	end
	local any = false
	for materialID, qty in pairs(quantities) do
		local id = tonumber(materialID)
		local amount = tonumber(qty)
		if id and amount and amount > 0 then
			session.materials[id] = (session.materials[id] or 0) + amount
			any = true
		end
	end
	if any then
		session.count = (session.count or 0) + 1
	end
end

--- Summarizes obtained session materials and their current market value.
---@param session { count: number, materials: table<number, number> }|nil
---@return DisenchantSessionSummary
function Planner.SummarizeSession(session)
	local out = { count = 0, items = {}, totalValue = 0, hasUnpriced = false }
	if type(session) ~= "table" or type(session.materials) ~= "table" then
		return out
	end
	out.count = tonumber(session.count) or 0
	for materialID, qty in pairs(session.materials) do
		if qty > 0 then
			local unitPrice = MarketPrice(materialID)
			local totalValue = unitPrice and (unitPrice * qty) or nil
			if totalValue then
				out.totalValue = out.totalValue + totalValue
			else
				out.hasUnpriced = true
			end
			out.items[#out.items + 1] = {
				itemID = materialID,
				name = ItemName(materialID),
				icon = ItemIcon(materialID),
				qty = qty,
				unitPrice = unitPrice,
				totalValue = totalValue,
			}
		end
	end
	table.sort(out.items, function(a, b)
		if (a.totalValue or 0) ~= (b.totalValue or 0) then
			return (a.totalValue or 0) > (b.totalValue or 0)
		end
		return a.itemID < b.itemID
	end)
	return out
end

-- ---------------------------------------------------------------------------
-- Client reader (guarded, zero side effects when window is closed)
-- ---------------------------------------------------------------------------

local Reader = {}
Planner.Reader = Reader

local function GlobalAPI(name)
	return _G[name]
end

-- Where a saved set keeps one of its items: "bag" with its bag and slot, "elsewhere" (worn, bank) or "unknown".
-- EquipmentManager_UnpackLocation returns (player, bank, bags, slot, bag) in some clients and (player, bank, bags,
-- voidStorage, slot, bag) in others: the fourth value is a number only in the first.
---@param location number
---@return string where
---@return number|nil bag
---@return number|nil slot
local function UnpackSetLocation(location)
	local getData = GlobalAPI("EquipmentManager_GetLocationData")
	if type(getData) == "function" then
		local ok, data = Agio.SafeCall(LOG, "equip.location_data", getData, location)
		if ok and type(data) == "table" then
			if data.isBags and type(data.bag) == "number" and type(data.slot) == "number" then
				return "bag", data.bag, data.slot
			end
			if data.isBags == false and (data.isPlayer ~= nil or data.isBank ~= nil) then
				return "elsewhere"
			end
		end
	end
	local unpackLoc = GlobalAPI("EquipmentManager_UnpackLocation")
	if type(unpackLoc) ~= "function" then
		return "unknown"
	end
	local ok, player, bank, bags, fourth, fifth, sixth = Agio.SafeCall(LOG, "equip.unpack", unpackLoc, location)
	if not ok or (player == nil and bank == nil and bags == nil) then
		return "unknown"
	end
	if not bags then
		return "elsewhere"
	end
	local slot, bag = fourth, fifth
	if type(fourth) ~= "number" then
		slot, bag = fifth, sixth
	end
	if type(bag) == "number" and type(slot) == "number" then
		return "bag", bag, slot
	end
	return "unknown"
end

local lastUnread = nil ---@type string|nil the last reason logged: the bags are read often

--- Reads the bag places of the saved equipment sets as a lookup table of "bag:slot" -> true. readable is false when there
--- are sets and one place could not be read: the list cannot leave their items out, so nothing may be disenchanted.
---@return table<string, boolean> slots
---@return boolean readable
function Reader.EquipmentSetSlots()
	local out = {}
	local eq = GlobalAPI("C_EquipmentSet")
	if not (eq and type(eq.GetEquipmentSetIDs) == "function") then
		return out, true -- a client without saved sets
	end
	local okIds, ids = Agio.SafeCall(LOG, "equip.ids", eq.GetEquipmentSetIDs)
	local unread = nil
	if not (okIds and type(ids) == "table") then
		unread, ids = "ids", {}
	end
	for i = 1, #ids do
		local okLoc, locs = false, nil
		if type(eq.GetItemLocations) == "function" then
			okLoc, locs = Agio.SafeCall(LOG, "equip.locs", eq.GetItemLocations, ids[i])
		end
		if not (okLoc and type(locs) == "table") then
			unread = "locations"
		else
			for _, location in pairs(locs) do
				-- 0 is an empty slot, 1 a slot the set ignores and a negative number an item the player no longer has.
				if type(location) == "number" and location > 1 then
					local where, bag, slot = UnpackSetLocation(location)
					if where == "bag" then
						out[tostring(bag) .. ":" .. tostring(slot)] = true
					elseif where == "unknown" then
						unread = "place"
					end
				end
			end
		end
	end
	if unread and unread ~= lastUnread then
		Log("warn", "sets.unreadable", "The saved equipment sets could not be read", { reason = unread, sets = #ids })
	end
	lastUnread = unread
	return out, unread == nil
end

local function BagSlotMeta(bag, slot)
	local locCls = _G.ItemLocation
	local ci = _G.C_Item
	if not (locCls and type(locCls.CreateFromBagAndSlot) == "function" and ci) then
		return nil, nil
	end
	local okLoc, loc = Agio.SafeCall(LOG, "bag.loc", locCls.CreateFromBagAndSlot, locCls, bag, slot)
	if not (okLoc and loc) then
		return nil, nil
	end
	local guid = nil
	if type(ci.GetItemGUID) == "function" then
		local okGuid, g = Agio.SafeCall(LOG, "bag.guid", ci.GetItemGUID, loc)
		if okGuid and type(g) == "string" and g ~= "" then
			guid = g
		end
	end
	local itemLevel = nil
	if type(ci.GetCurrentItemLevel) == "function" then
		local okLvl, lvl = Agio.SafeCall(LOG, "bag.level", ci.GetCurrentItemLevel, loc)
		if okLvl and type(lvl) == "number" and lvl > 0 then
			itemLevel = lvl
		end
	end
	return guid, itemLevel
end

--- Reads one bag slot directly from the client via InventoryCapture for last-instant verification.
---@param bag number
---@param slot number
---@return DisenchantBagItem|nil
function Reader.ReadSlot(bag, slot)
	local capture = Agio.InventoryCapture
	if not (capture and type(capture.ReadBagSlot) == "function") then
		return nil
	end
	local slotInfo = capture.ReadBagSlot(bag, slot)
	if not (type(slotInfo) == "table" and type(slotInfo.itemID) == "number") then
		return nil
	end
	local guid, itemLevel = BagSlotMeta(bag, slot)
	return {
		bag = bag,
		slot = slot,
		itemID = slotInfo.itemID,
		itemGUID = guid,
		link = type(slotInfo.hyperlink) == "string" and slotInfo.hyperlink or nil,
		name = type(slotInfo.itemName) == "string" and slotInfo.itemName or tostring(slotInfo.itemID),
		quality = tonumber(slotInfo.quality),
		icon = slotInfo.iconFileID,
		stackCount = tonumber(slotInfo.stackCount) or 1,
		isLocked = slotInfo.isLocked == true,
		isBound = slotInfo.isBound == true,
		itemLevel = tonumber(slotInfo.itemLevel) or itemLevel,
	}
end

--- Scans carried bags (0..4) for items. Only called while the Disenchant window is open.
---@return DisenchantBagItem[]
function Reader.ScanBags()
	local cont = _G.C_Container
	if not (cont and type(cont.GetContainerNumSlots) == "function") then
		return {}
	end
	local items = {}
	for bag = BACKPACK_BAG, MAX_CARRIED_BAG do
		local okSlots, numSlots = Agio.SafeCall(LOG, "bag.slots", cont.GetContainerNumSlots, bag)
		if okSlots and type(numSlots) == "number" and numSlots > 0 then
			for slot = 1, numSlots do
				local entry = Reader.ReadSlot(bag, slot)
				if entry then
					items[#items + 1] = entry
				end
			end
		end
	end
	return items
end

--- True when no normal bag slot is free (bags 0..4).
---@return boolean
function Reader.BagsFull()
	local cont = _G.C_Container
	if not (cont and type(cont.GetContainerNumFreeSlots) == "function") then
		return false
	end
	local free = 0
	for bag = BACKPACK_BAG, MAX_CARRIED_BAG do
		local ok, count, family = Agio.SafeCall(LOG, "bag.free", cont.GetContainerNumFreeSlots, bag)
		if ok and type(count) == "number" and (family == nil or family == 0) then
			free = free + count
		end
	end
	return free <= 0
end

--- True while a spell of the player waits for its target (the glowing cursor).
---@return boolean
function Reader.SpellIsTargeting()
	local targeting = GlobalAPI("SpellIsTargeting")
	if type(targeting) ~= "function" then
		return false
	end
	local ok, waiting = Agio.SafeCall(LOG, "state.targeting", targeting)
	return not ok or waiting == true
end

--- Reads the current player state relevant to blocking disenchants.
---@param flags? { lootOpen?: boolean, isCasting?: boolean, inCombat?: boolean }
---@return DisenchantState
function Reader.PlayerState(flags)
	local f = type(flags) == "table" and flags or {}
	local rank = Agio.PlayerSkills and type(Agio.PlayerSkills.Rank) == "function"
		and Agio.PlayerSkills.Rank(ENCHANTING_SKILL_LINE) or nil
	local inCombat = f.inCombat == true or type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
	local numLoot = type(_G.GetNumLootItems) == "function" and _G.GetNumLootItems() or 0
	local lootOpen = f.lootOpen == true or (type(numLoot) == "number" and numLoot > 0)
	local casting = f.isCasting == true
	local castingInfoFn = GlobalAPI("UnitCastingInfo")
	if not casting and type(castingInfoFn) == "function" then
		local ok, name = Agio.SafeCall(LOG, "state.casting", castingInfoFn, "player")
		if ok and name ~= nil then
			casting = true
		end
	end
	local channelInfoFn = GlobalAPI("UnitChannelInfo")
	if not casting and type(channelInfoFn) == "function" then
		local ok, name = Agio.SafeCall(LOG, "state.channel", channelInfoFn, "player")
		if ok and name ~= nil then
			casting = true
		end
	end
	return {
		hasEnchanting = rank ~= nil,
		skillRank = rank,
		inCombat = inCombat,
		bagsFull = Reader.BagsFull(),
		lootOpen = lootOpen,
		isCasting = casting,
	}
end

return Planner
