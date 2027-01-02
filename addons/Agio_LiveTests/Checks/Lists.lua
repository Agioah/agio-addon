-- Ready-made list checks for Agio_LiveTests.
-- Group "lists": lists-untouched, lists-changed.
-- Both run on a deep copy of Agio.db through the real Configuration > Auction House window (Core/ConfigProbe.lua).

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety
local Probe = LT.ConfigProbe

local function HasFn(tbl, key)
	return type(tbl) == "table" and type(tbl[key]) == "function"
end

local function Result(status, key, numbers, ...)
	return { status = status, reason = Strings.T(key, ...), numbers = numbers or {} }
end

local function CheckListsAvailable()
	local agio = _G.Agio
	local prebuilt = agio and agio.PrebuiltLists
	if not HasFn(prebuilt, "WouldLoseChanges")
		or not HasFn(prebuilt, "Catalog")
		or not HasFn(prebuilt, "Import")
		or not HasFn(prebuilt, "FindList")
		or not Probe.Available()
		or not HasFn(agio.Strings, "T")
	then
		return false
	end
	return true
end

-- The name the settings window shows for a list or a ready-made list.
local function LabelOf(list)
	local agio = _G.Agio
	local buyLists = agio and agio.MODULES and agio.MODULES.BuyLists
	if list and HasFn(buyLists, "LabelOf") then
		return buyLists.LabelOf(list)
	end
	return list and tostring(list.name or list.id or "") or ""
end

local function CatalogKeys(prebuilt)
	local keys = {}
	for _, preset in ipairs(prebuilt.Catalog()) do
		if type(preset.key) == "string" then
			keys[#keys + 1] = preset.key
		end
	end
	return keys
end

-- Opens the page, ticks the cards and presses Load selected. Returns nil on success, or the result that ends the check.
local function TickAndLoad(keys)
	if not Probe.Open() then
		return Result("na", "na_version")
	end
	for i = 1, #keys do
		local card = Probe.Find(keys[i])
		if not card then
			return Result("na", "na_version")
		end
		if not Probe.IsTicked(card) then
			Probe.Click(card)
		end
		if not Probe.IsTicked(card) then
			return Result("fail", "r_not_ticked", { ticked = false })
		end
	end
	local button = Probe.Find("load")
	if not Probe.Click(button) then
		return Result("fail", "r_load_disabled", { loadEnabled = false })
	end
	return nil
end

local function RunListsUntouched(_ctx)
	if not CheckListsAvailable() then
		return Result("na", "na_version")
	end
	local agio = _G.Agio
	local prebuilt = agio.PrebuiltLists
	local key = CatalogKeys(prebuilt)[1]
	if not key then
		return Result("na", "na_version")
	end

	local db = agio.db ---@type table<string, table>
	db.shoppingLists = {}
	db.shoppingListPresets = {}
	prebuilt.Import(db, { key })
	local before = Safety.DeepCopy(prebuilt.FindList(db, key))

	local loadsBefore = Probe.Announcements()
	local stop = TickAndLoad({ key })
	if stop then
		return stop
	end
	local asked = Probe.Question() ~= nil
	local loaded = Probe.Announcements() > loadsBefore
	local equal = Safety.DeepEqual(before, prebuilt.FindList(db, key))
	local numbers = { confirmShown = asked, loaded = loaded, listEqual = equal }
	if asked then
		Probe.Leave()
		return Result("fail", "r_unexpected_question", numbers)
	end
	Probe.Close()
	if not loaded then
		return Result("fail", "r_nothing_loaded", numbers)
	end
	if not equal then
		return Result("fail", "r_untouched_changed", numbers)
	end
	return Result("pass", "r_untouched_ok", numbers)
end

local function RunListsChanged(_ctx)
	if not CheckListsAvailable() then
		return Result("na", "na_version")
	end
	local agio = _G.Agio
	local prebuilt = agio.PrebuiltLists
	local keys = CatalogKeys(prebuilt)
	local changedKey, untouchedKey, missingKey = keys[1], keys[2], keys[3]
	if not missingKey or not HasFn(prebuilt, "ByKey") then
		return Result("na", "na_version")
	end

	local db = agio.db ---@type table<string, table>
	db.shoppingLists = {}
	db.shoppingListPresets = {}
	prebuilt.Import(db, { changedKey, untouchedKey })
	local changedList = prebuilt.FindList(db, changedKey)
	local untouchedList = prebuilt.FindList(db, untouchedKey)
	if not changedList or not untouchedList then
		return Result("fail", "r_prepare")
	end
	changedList.items[#changedList.items + 1] = { id = 2592 }

	local changedLabel = LabelOf(changedList)
	local untouchedLabel = LabelOf(untouchedList)
	-- A list that is not there has no stored name: the one its card shows, which an import would give it.
	local missing = prebuilt.ByKey(missingKey)
	local missingLabel = missing and agio.Strings.T("welcome", missing.nameKey) or ""
	local beforeLists = Safety.DeepCopy(db.shoppingLists)
	local beforePresets = Safety.DeepCopy(db.shoppingListPresets)

	local stop = TickAndLoad({ changedKey, untouchedKey, missingKey })
	if stop then
		return stop
	end
	local cancel = Probe.Question()
	if not cancel then
		Probe.Close()
		return Result("fail", "r_no_question", { confirmShown = false })
	end
	local message = Probe.QuestionText()
	local function Names(label)
		return label ~= "" and message:find(label, 1, true) ~= nil
	end
	local namesChanged, namesUntouched, namesMissing = Names(changedLabel), Names(untouchedLabel), Names(missingLabel)
	local cancelled = Probe.Click(cancel) and Probe.Question() == nil
	local listsEqual = Safety.DeepEqual(beforeLists, db.shoppingLists)
	local presetsEqual = Safety.DeepEqual(beforePresets, db.shoppingListPresets)
	if cancelled then
		Probe.Close()
	end

	local numbers = {
		confirmShown = true,
		namesChanged = namesChanged,
		namesUntouched = namesUntouched,
		namesMissing = namesMissing,
		cancelled = cancelled,
		listsEqual = listsEqual,
		presetsEqual = presetsEqual,
	}
	if not cancelled then
		return Result("fail", "r_cancel_open", numbers)
	end
	if not namesChanged then
		return Result("fail", "r_not_named", numbers)
	end
	if namesUntouched or namesMissing then
		return Result("fail", "r_named_others", numbers)
	end
	if not listsEqual or not presetsEqual then
		return Result("fail", "r_cancel_changed", numbers)
	end
	return Result("pass", "r_changed_ok", numbers)
end

LT.Registry.RegisterGroup({
	name = "lists",
	revision = 1,
	descKey = "desc_group_lists",
	members = { "lists-untouched", "lists-changed" },
})

LT.Registry.RegisterCheck({
	name = "lists-untouched",
	revision = 1,
	digest = "lists-untouched-v1:copy-tick-load-no-confirm-equal",
	group = "lists",
	descKey = "desc_lists_untouched",
	needsScanTurn = false,
	usesDBCopy = true,
	run = RunListsUntouched,
})

LT.Registry.RegisterCheck({
	name = "lists-changed",
	revision = 1,
	digest = "lists-changed-v1:copy-3lists-only-changed-named-cancel-equal",
	group = "lists",
	descKey = "desc_lists_changed",
	needsScanTurn = false,
	usesDBCopy = true,
	run = RunListsChanged,
})
