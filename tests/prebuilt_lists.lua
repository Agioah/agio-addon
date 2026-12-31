return function(Test, AssertEq, AssertTrue)
	local Prebuilt = Agio.PrebuiltLists
	local BuyLists = Agio.MODULES and Agio.MODULES.BuyLists

	-- The expected items of each list, in order (the issue's table for the dungeon lists).
	local ORDER = { "raid_consumes", "dungeon_healer", "dungeon_tank", "dungeon_caster", "dungeon_ranged", "dungeon_melee" }
	local DUNGEON = { "dungeon_healer", "dungeon_tank", "dungeon_caster", "dungeon_ranged", "dungeon_melee" }
	local EXPECTED = {
		raid_consumes = { 13510, 13511, 13512, 13452, 13454, 9155, 9264, 21546, 13445, 250334, 13447, 13442, 13446, 13444,
			13457, 13456, 13458, 13459, 12404, 20452, 13928, 20520, 12820 },
		dungeon_healer = { 13443, 6149, 20747, 9179, 13931, 3928, 14530 },
		dungeon_tank = { 13445, 250334, 13927, 12404, 12643, 3928, 14530 },
		dungeon_caster = { 9155, 20746, 13443, 13931, 3928, 14530 },
		dungeon_ranged = { 9187, 13928, 6149, 18042, 15997, 3928, 14530 },
		dungeon_melee = { 9187, 9206, 20452, 12404, 12643, 3928, 14530 },
	}
	-- The names of each list and role, in both languages (the strings of WelcomeStrings.lua).
	local NAMES = {
		raid_consumes = { "Consumibles de raid", "Raid consumables" },
		dungeon_healer = { "Mazmorra: sanador", "Dungeon: healer" },
		dungeon_tank = { "Mazmorra: tanque", "Dungeon: tank" },
		dungeon_caster = { "Mazmorra: DPS mágico", "Dungeon: caster DPS" },
		dungeon_ranged = { "Mazmorra: DPS a distancia", "Dungeon: ranged DPS" },
		dungeon_melee = { "Mazmorra: DPS cuerpo a cuerpo", "Dungeon: melee DPS" },
	}
	local ROLES = {
		dungeon_healer = { "Sanador", "Healer" },
		dungeon_tank = { "Tanque", "Tank" },
		dungeon_caster = { "DPS mágico", "Caster DPS" },
		dungeon_ranged = { "DPS a distancia", "Ranged DPS" },
		dungeon_melee = { "DPS cuerpo a cuerpo", "Melee DPS" },
	}

	local function Join(ids)
		return table.concat(ids, ",")
	end

	-- The characters of a UTF-8 text (its continuation bytes are not counted).
	local function Chars(text)
		return #(text:gsub("[\128-\191]", ""))
	end

	local function FindById(store, id)
		for _, list in ipairs(store.shoppingLists) do
			if list.id == id then
				return list
			end
		end
		return nil
	end

	local function AllTicked()
		local sel = {}
		for _, key in ipairs(ORDER) do
			sel[key] = true
		end
		return sel
	end

	Test("PrebuiltLists: the catalog holds the raid consumables and the five dungeon lists, in order", function()
		local cat = Prebuilt.Catalog()
		local keys = {}
		for i, preset in ipairs(cat) do
			keys[i] = preset.key
		end
		AssertEq(Join(keys), table.concat(ORDER, ","), "the keys in order")
		-- The addon ships only the flag sets of the item table; the ids of this client build come from the test fixture.
		local itemSet = {}
		for _, id in ipairs(assert(loadfile("../tests/fixtures/item_ids.lua"))().ids()) do
			itemSet[id] = true
		end
		for _, preset in ipairs(cat) do
			AssertEq(Join(preset.items), Join(EXPECTED[preset.key]), "the items of " .. preset.key)
			local seen = {}
			for _, id in ipairs(preset.items) do
				AssertTrue(type(id) == "number" and id > 0 and math.floor(id) == id, "positive integer id")
				AssertTrue(not seen[id], "no duplicate id in " .. preset.key .. ": " .. tostring(id))
				seen[id] = true
				AssertTrue(itemSet[id] == true, "id exists in the item table of this build: " .. tostring(id))
			end
		end
		AssertTrue(Prebuilt.ByKey("dungeon_tank") ~= nil and Prebuilt.KeyFromListId("preset:dungeon_tank") == "dungeon_tank", "a dungeon list is a preset")
		AssertEq(Prebuilt.KeyFromListId("preset:craft_mats"), nil, "a key the addon no longer ships is not a preset")
		AssertEq(Prebuilt.ByKey("craft_mats"), nil, "and it is not in the catalog")
	end)

	Test("PrebuiltLists: the first run ticks the raid consumables and no dungeon list", function()
		local sel = Prebuilt.DefaultSelection()
		AssertEq(sel.raid_consumes, true, "the raid consumables are ticked")
		AssertEq(sel.craft_mats, nil, "the removed list is not in the selection")
		for _, key in ipairs(DUNGEON) do
			AssertEq(sel[key], false, key .. " starts unticked")
		end
	end)

	Test("PrebuiltLists: a list holds item ids only: no quantity and no price in the catalog or in a synced list", function()
		local allowed = { key = true, nameKey = true, descKey = true, recommended = true, defaultSelected = true, card = true,
			roleKey = true, items = true }
		for _, preset in ipairs(Prebuilt.Catalog()) do
			for field in pairs(preset) do
				AssertTrue(allowed[field] == true, "no field " .. field .. " in " .. preset.key)
			end
			for _, id in ipairs(preset.items) do
				AssertEq(type(id), "number", "an item of " .. preset.key .. " is a bare id")
			end
		end
		local store = { shoppingLists = {}, shoppingListPresets = {} }
		Prebuilt.ApplySelection(store, AllTicked())
		for _, list in ipairs(store.shoppingLists) do
			for _, rec in ipairs(list.items) do
				local fields = 0
				for field in pairs(rec) do
					fields = fields + 1
					AssertEq(field, "id", "a record of " .. list.id .. " holds only its id")
				end
				AssertEq(fields, 1, "one field per record")
			end
		end
	end)

	Test("PrebuiltLists: every list and role has its names in both languages, and a list name is at most 30 characters", function()
		for _, preset in ipairs(Prebuilt.Catalog()) do
			local names = Agio.Strings.Entry("welcome", preset.nameKey)
			AssertTrue(names ~= nil and names.es ~= "" and names.en ~= "", "both names of " .. preset.key)
			AssertEq(names.es, NAMES[preset.key][1], "the Spanish name of " .. preset.key)
			AssertEq(names.en, NAMES[preset.key][2], "the English name of " .. preset.key)
			AssertTrue(Chars(names.es) <= 30 and Chars(names.en) <= 30, "at most 30 characters: " .. preset.key)
			if preset.roleKey then
				local role = Agio.Strings.Entry("welcome", preset.roleKey)
				AssertEq(role.es, ROLES[preset.key][1], "the Spanish role of " .. preset.key)
				AssertEq(role.en, ROLES[preset.key][2], "the English role of " .. preset.key)
			end
		end
		for _, key in ipairs({ "s_lists_dungeon_title", "s_lists_dungeon_desc", "s_lists_dungeon_picked", "s_lists_roles_hint" }) do
			local entry = Agio.Strings.Entry("welcome", key)
			AssertTrue(entry ~= nil and entry.es ~= "" and entry.en ~= "", "both texts of " .. key)
		end
	end)

	Test("PrebuiltLists: each dungeon role makes its own list, named in both languages, with its own items", function()
		local store = { shoppingLists = {}, shoppingListPresets = {} }
		local res = Prebuilt.ApplySelection(store, { dungeon_healer = true, dungeon_melee = true })
		AssertEq(res.created, 2, "two lists are created")
		local healer = FindById(store, "preset:dungeon_healer")
		local melee = FindById(store, "preset:dungeon_melee")
		AssertTrue(healer ~= nil and melee ~= nil, "the two lists exist")
		AssertEq(Join((function()
			local ids = {}
			for i, rec in ipairs(healer.items) do
				ids[i] = rec.id
			end
			return ids
		end)()), Join(EXPECTED.dungeon_healer), "the healer list holds the healer items")
		AssertEq(healer.name, Agio.Strings.T("welcome", "preset_list_dungeon_healer_name"), "the list has its name in the language of the addon")
		AssertEq(healer.names.es, NAMES.dungeon_healer[1], "the Spanish name is stored")
		AssertEq(healer.names.en, NAMES.dungeon_healer[2], "the English name is stored")
		AssertEq(melee.names.en, NAMES.dungeon_melee[2], "the melee list keeps its English name")
		AssertEq(FindById(store, "preset:dungeon_tank"), nil, "an unpicked role creates no list")
	end)

	Test("PrebuiltLists: a dungeon list the player deleted is not created again, and reopening shows what exists", function()
		local store = { shoppingLists = {}, shoppingListPresets = {} }
		Prebuilt.ApplySelection(store, { raid_consumes = true, dungeon_healer = true, dungeon_tank = true })
		-- The player deletes the list itself (BuyLists.DeleteNode takes it out of the store), then the tombstone is recorded.
		for i, list in ipairs(store.shoppingLists) do
			if list.id == "preset:dungeon_healer" then
				table.remove(store.shoppingLists, i)
				break
			end
		end
		Prebuilt.RecordDeletedPreset(store, "dungeon_healer")
		local sel = Prebuilt.CreatedSelection(store)
		AssertEq(sel.raid_consumes, true, "the raid list exists")
		AssertEq(sel.dungeon_tank, true, "the tank list exists")
		AssertEq(sel.dungeon_healer, false, "the deleted healer list is not shown as created")
		AssertEq(sel.craft_mats, nil, "a removed list is not in the selection at all")
		local again = Prebuilt.ApplySelection(store, sel)
		AssertEq(again.created, 0, "finishing the welcome again creates nothing")
		AssertEq(FindById(store, "preset:dungeon_healer"), nil, "the deleted list does not come back")
		local back = Prebuilt.ApplySelection(store, { dungeon_healer = true })
		AssertEq(back.created, 1, "a list the player ticks again is created again")
	end)

	Test("PrebuiltLists: CreatedSelection reads an empty or missing store as nothing created", function()
		local none = Prebuilt.CreatedSelection({})
		local nilStore = Prebuilt.CreatedSelection(nil)
		for _, key in ipairs(ORDER) do
			AssertEq(none[key], false, "nothing created in a new store: " .. key)
			AssertEq(nilStore[key], false, "nothing created without a store: " .. key)
		end
	end)

	Test("PrebuiltLists: ApplySelection, silent merge, tombstones and restore", function()
		local savedDb = Agio.db
		local store = { shoppingLists = {}, shoppingListPresets = {} }
		Agio.db = store
		local size = #Prebuilt.ByKey("raid_consumes").items

		local res = Prebuilt.ApplySelection(store, { raid_consumes = true })
		AssertEq(res.created, 1, "created raid_consumes")
		AssertEq(res.merged, size, "merged every raid consumable")

		local list = nil
		for _, l in ipairs(store.shoppingLists) do
			if l.id == "preset:raid_consumes" then
				list = l
				break
			end
		end
		AssertTrue(list ~= nil, "preset list created")
		list.name = "My Flasks"
		local removedId = list.items[2].id

		if BuyLists and BuyLists.RemoveItem then
			local ok = BuyLists.RemoveItem(list, removedId)
			AssertTrue(ok, "RemoveItem succeeded")
		else
			table.remove(list.items, 2)
			Prebuilt.RecordDeletedItem(store, "raid_consumes", removedId)
		end

		-- Silent sync should not re-add tombstoned item and should preserve user edits
		local syncRes = Prebuilt.Sync(store)
		AssertEq(syncRes.merged, 0, "tombstoned item not re-added")
		AssertEq(list.name, "My Flasks", "rename preserved")

		-- Deleting the preset list records a preset tombstone
		if BuyLists and BuyLists.DeleteNode then
			local okDel = BuyLists.DeleteNode(list)
			AssertTrue(okDel, "DeleteNode succeeded")
		else
			Prebuilt.RecordDeletedPreset(store, "raid_consumes")
		end
		local syncAfterDel = Prebuilt.Sync(store)
		AssertEq(syncAfterDel.created, 0, "deleted preset not resurrected by Sync")

		-- Deliberate restore via Welcome clears tombstones
		local restoreRes = Prebuilt.ApplySelection(store, { raid_consumes = true })
		AssertEq(restoreRes.created, 1, "preset restored by ApplySelection")

		Agio.db = savedDb
	end)

	-- Data safety (#260): a list loaded from a key the addon no longer ships (craft_mats) stays an ordinary list. Sync walks
	-- only the catalog, so it neither re-creates the list nor adds to it; the edits, the deletion and the tombstones of the
	-- removed key raise no error and drop nothing. The list keeps its own name text: its `name` and its `names` (issue #102)
	-- were written when it was created, and LabelOf reads them from the list, never from the catalog.
	Test("PrebuiltLists: a list from a removed preset stays an ordinary list through Sync, names, edits, deletion and Welcome", function()
		local savedDb = Agio.db
		local store = {
			uiLanguage = "es",
			shoppingLists = {
				{ id = "favorites", items = {}, groups = {} },
				{
					id = "preset:craft_mats",
					name = "Telas, menas y hierbas",
					names = { es = "Telas, menas y hierbas", en = "Cloths, ores and herbs" },
					items = { { id = 2589, want = 5 }, { id = 2592 }, { id = 4306 } },
					groups = {},
				},
				{
					id = "preset:craft_mats_old",
					name = "Telas antiguas",
					items = { { id = 4338 } },
					groups = {},
				},
			},
			shoppingListPresets = {
				enabled = { craft_mats = true },
				deletedPresets = { enchant_mats = true },
				deletedItems = { craft_mats = { [8170] = true } },
			},
		}
		Agio.db = store
		local function ItemIds(list)
			local ids = {}
			for i, rec in ipairs(list.items) do
				ids[i] = rec.id
			end
			return table.concat(ids, ",")
		end

		local res = Prebuilt.Sync(store)
		AssertEq(res.created, 0, "a removed preset is not created again")
		AssertEq(res.merged, 0, "a removed preset is not merged again")
		local list = store.shoppingLists[2]
		AssertEq(list.id, "preset:craft_mats", "the list keeps its id")
		AssertEq(list.name, "Telas, menas y hierbas", "the list keeps its own name text")
		AssertEq(ItemIds(list), "2589,2592,4306", "the items keep their order")
		AssertEq(Prebuilt.KeyFromListId(list.id), nil, "a removed key is not a preset: no tombstone is recorded for it")

		-- The name follows the language of Agio, as for any list of the addon (the name was stored with both texts).
		if BuyLists then
			store.uiLanguage = "en"
			AssertEq(BuyLists.LabelOf(list), "Cloths, ores and herbs", "the stored English name shows in English")
			store.uiLanguage = "es"
			AssertEq(BuyLists.LabelOf(list), "Telas, menas y hierbas", "and the Spanish one in Spanish")
			-- A list stored without names keeps its plain name in both languages.
			AssertEq(BuyLists.LabelOf(store.shoppingLists[3]), "Telas antiguas", "a list stored before names keeps its plain name")
			store.uiLanguage = "en"
			AssertEq(BuyLists.LabelOf(store.shoppingLists[3]), "Telas antiguas", "and so in English")
			store.uiLanguage = "es"
		end

		if BuyLists then
			local okRename, whyRename = BuyLists.RenameNode(list, "Encantos")
			AssertTrue(okRename, "the list renames: " .. tostring(whyRename))
			AssertEq(BuyLists.LabelOf(list), "Encantos", "the renamed label reads the name")
			AssertEq(BuyLists.RemoveItem(list, 2592), true, "an item is removed from the list")
			AssertEq(ItemIds(list), "2589,4306", "the other items keep their order")
		else
			list.name = "Encantos"
			table.remove(list.items, 2)
		end
		AssertEq(Prebuilt.Sync(store).merged, 0, "a removed item is not merged back")
		AssertEq(ItemIds(list), "2589,4306", "the edits survive Sync")

		-- Welcome applies its selection of the current catalog only: the removed list is left as it is.
		local restore = Prebuilt.ApplySelection(store, { raid_consumes = true, craft_mats = true })
		AssertEq(restore.created, 1, "only the raid consumables are created")
		AssertEq(store.shoppingLists[2], list, "the removed list keeps its place")
		AssertEq(ItemIds(list), "2589,4306", "and its items")

		if BuyLists then
			AssertEq(BuyLists.DeleteNode(list), true, "the list deletes like any other")
		else
			table.remove(store.shoppingLists, 2)
		end
		AssertEq(Prebuilt.Sync(store).created, 0, "a deleted removed list is not created again")
		Prebuilt.RecordDeletedPreset(store, "craft_mats")
		Prebuilt.RecordDeletedItem(store, "craft_mats", 8170)
		AssertEq(store.shoppingListPresets.deletedItems.craft_mats[8170], true, "the old item tombstone is kept")

		Agio.db = savedDb
	end)

	-- Import and Reset of Configuration > Auction House (#260).
	local function Ids(list)
		local ids = {}
		for i, rec in ipairs(list.items) do
			ids[i] = rec.id
		end
		return Join(ids)
	end

	-- A store with Favorites, a list of the player, the tank list deleted and the healer list changed: an item removed, one added
	-- and a group.
	local function ChangedStore()
		local store = {
			shoppingLists = {
				{ id = "favorites", items = { { id = 2589 } }, groups = {} },
				{ id = "list-1", name = "Mine", items = { { id = 929 } }, groups = {} },
			},
		}
		Prebuilt.ApplySelection(store, { dungeon_healer = true, dungeon_tank = true })
		local healer = FindById(store, "preset:dungeon_healer")
		table.remove(healer.items, 2)
		Prebuilt.RecordDeletedItem(store, "dungeon_healer", 6149)
		healer.items[#healer.items + 1] = { id = 2592 }
		healer.groups[1] = { name = "Extra", items = { { id = 4306 } }, groups = {} }
		table.remove(store.shoppingLists, 4)
		Prebuilt.RecordDeletedItem(store, "dungeon_tank", 12404)
		Prebuilt.RecordDeletedPreset(store, "dungeon_tank")
		return store, healer
	end

	Test("PrebuiltLists: Import brings a deleted list back complete and leaves every list that is there as it is", function()
		local store, healer = ChangedStore()
		for _, preset in ipairs(Prebuilt.Catalog()) do
			AssertEq(Prebuilt.IsPresent(store, preset.key), preset.key == "dungeon_healer", "is there: " .. preset.key)
		end
		local before = Ids(healer)
		AssertEq(Prebuilt.Import(store, { "dungeon_tank", "dungeon_healer" }), 1, "only the missing list is created")
		AssertEq(Ids(FindById(store, "preset:dungeon_tank")), Join(EXPECTED.dungeon_tank), "every item, the one removed before too")
		AssertEq(Ids(healer), before, "the list that was there is not merged nor reset")
		AssertEq(#healer.groups, 1, "and keeps its group")
		AssertEq(store.shoppingListPresets.deletedItems.dungeon_healer[6149], true, "its removed item stays removed")
		AssertEq(Ids(store.shoppingLists[1]), "2589", "Favorites is the same")
		AssertEq(Ids(store.shoppingLists[2]), "929", "the player's list is the same")
	end)

	Test("PrebuiltLists: after Import or Reset of one list, a reload does not bring the deleted ones back", function()
		local store = ChangedStore()
		Prebuilt.Import(store, { "dungeon_caster" })
		Prebuilt.Reset(store, "dungeon_healer")
		AssertEq(Prebuilt.Sync(store).created, 0, "the next Sync creates nothing")
		AssertEq(FindById(store, "preset:dungeon_tank"), nil, "the deleted list stays deleted")
		AssertEq(Prebuilt.IsPresent(store, "dungeon_tank"), false, "and it reads as missing")
	end)

	Test("PrebuiltLists: Reset puts the original items back in the same list and touches no other", function()
		local store, healer = ChangedStore()
		healer.name, healer.names = "My healer", nil
		AssertEq(Prebuilt.Reset(store, "dungeon_healer"), true, "the reset is done")
		AssertEq(FindById(store, "preset:dungeon_healer"), healer, "the same list, for a window that holds it")
		AssertEq(Ids(healer), Join(EXPECTED.dungeon_healer), "the original items in their order")
		AssertEq(#healer.groups, 0, "without the player's group")
		AssertEq(healer.name, "My healer", "with the player's name")
		AssertEq(Prebuilt.Sync(store).merged, 0, "and nothing left to merge")
		AssertEq(#store.shoppingLists, 3, "no list is added")
		AssertEq(Ids(store.shoppingLists[1]), "2589", "Favorites is the same")
		AssertEq(Ids(store.shoppingLists[2]), "929", "the player's list is the same")
		AssertEq(Prebuilt.Reset(store, "craft_mats"), false, "a list the addon does not ship is refused")
	end)

	Test("PrebuiltLists: a list that an undo brought back counts as there, and Reset keeps it after a reload", function()
		local store, healer = ChangedStore()
		Prebuilt.RecordDeletedPreset(store, "dungeon_healer")
		AssertEq(Prebuilt.IsPresent(store, "dungeon_healer"), true, "the list is in the store")
		Prebuilt.Reset(store, "dungeon_healer")
		AssertEq(Ids(healer), Join(EXPECTED.dungeon_healer), "it resets")
		AssertEq(Prebuilt.CreatedSelection(store).dungeon_healer, true, "and is no longer recorded as deleted")
	end)

	Test("PrebuiltLists: an imported list whose name the player used for a list of their own takes a suffix in both languages", function()
		local store = ChangedStore()
		store.shoppingLists[2].name = "Dungeon: tank"
		Prebuilt.Import(store, { "dungeon_tank" })
		local tank = FindById(store, "preset:dungeon_tank")
		AssertEq(tank.names.es, "Mazmorra: tanque 2", "the Spanish name")
		AssertEq(tank.names.en, "Dungeon: tank 2", "the English name")
		AssertEq(store.shoppingLists[2].name, "Dungeon: tank", "the player's list keeps its name")
	end)

	-- A ready-made healer list and one of the player's, in Agio.db (the store the lists module reads). Restored afterwards.
	local function WithHealer(fn)
		local Transfer = Agio.MODULES.BuyListsTransfer
		local saved = Agio.db
		Agio.db = { shoppingLists = {}, shoppingListPresets = {}, uiLanguage = "es" }
		local ok, err = pcall(function()
			Transfer.ClearUndo()
			Prebuilt.ApplySelection(Agio.db, { dungeon_healer = true })
			local list = Prebuilt.FindList(Agio.db, "dungeon_healer")
			local mine = BuyLists.CreateList("Mia")
			fn(list, mine, Transfer)
		end)
		Transfer.ClearUndo()
		Agio.db = saved
		if not ok then error(err, 0) end
	end

	-- A read of the lists syncs the ready-made ones, as the game does.
	local function Has(id)
		BuyLists.GetLists()
		return BuyLists.ListHasItem(Prebuilt.FindList(Agio.db, "dungeon_healer"), id)
	end

	local function Recorded(id)
		local items = Agio.db.shoppingListPresets.deletedItems.dungeon_healer
		return items ~= nil and items[id] == true
	end

	-- Edits the list as text: the export, changed by `change`, applied over it.
	local function EditText(Transfer, list, change)
		local doc = Agio.Json.Decode(Transfer.Export(nil, list))
		change(doc.lists[1])
		local plan = Transfer.Plan(Agio.Json.Encode(doc), nil)
		AssertTrue(plan ~= nil, "the edited text is read")
		AssertTrue(Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), list, { label = "edit" }) ~= nil, "the edit is applied")
	end

	local function Without(doc, id)
		for i = #doc.items, 1, -1 do
			if doc.items[i].id == id then table.remove(doc.items, i) end
		end
	end

	Test("PrebuiltLists: an item moved out of a ready-made list stays out, and moving it back clears the record (#268)", function()
		WithHealer(function(list, mine)
			local id = list.items[2].id
			AssertTrue(BuyLists.MoveItem(list, mine, id), "moved")
			AssertTrue(not Has(id), "it stays out after a read")
			AssertTrue(BuyLists.MoveItem(mine, Prebuilt.FindList(Agio.db, "dungeon_healer"), id), "moved back")
			AssertTrue(Has(id) and not Recorded(id), "the record is cleared")
		end)
	end)

	Test("PrebuiltLists: an item moved out of a group of a ready-made list stays out (#268)", function()
		WithHealer(function(list, mine)
			local group = BuyLists.CreateGroup(list, "Extra")
			local id = list.items[2].id
			AssertTrue(BuyLists.MoveItem(list, group, id), "moved into a group of the same list")
			AssertTrue(not Recorded(id), "still in the list: no record")
			AssertTrue(BuyLists.MoveItem(group, mine, id), "moved out of the group")
			AssertTrue(not Has(id), "it stays out after a read")
		end)
	end)

	Test("PrebuiltLists: an item added by hand after it was removed clears the record (#268)", function()
		WithHealer(function(list)
			local id = list.items[2].id
			BuyLists.RemoveItemEverywhere(list, id)
			AssertTrue(Recorded(id), "removed is recorded")
			AssertTrue(BuyLists.AddItem(list, id), "added")
			AssertTrue(not Recorded(id), "the record is cleared")
		end)
	end)

	Test("PrebuiltLists: an item removed from a group or by itself is recorded before any sync (#268)", function()
		WithHealer(function(list)
			local id = list.items[2].id
			AssertTrue(BuyLists.RemoveItem(list, id), "removed")
			AssertTrue(not Has(id), "it stays out")
		end)
	end)

	Test("PrebuiltLists: an item record removed from the unresolved group of a ready-made list is recorded (#268)", function()
		WithHealer(function(list)
			local id = list.items[2].id
			local record = { id = id }
			-- Placed by hand: an item record that sits in the unresolved group (one that could not be added by an import).
			local group = BuyLists.UnresolvedGroup(list, true)
			table.remove(list.items, 2)
			group.items[#group.items + 1] = record
			AssertTrue(BuyLists.RemoveRecord(group, record), "removed")
			AssertTrue(not Has(id), "it stays out")
		end)
	end)

	Test("PrebuiltLists: an item deleted from the edited text stays out, and writing it again clears the record (#268)", function()
		WithHealer(function(list, _, Transfer)
			local id = list.items[2].id
			EditText(Transfer, list, function(doc) Without(doc, id) end)
			AssertTrue(not Has(id), "it stays out after a read")
			EditText(Transfer, Prebuilt.FindList(Agio.db, "dungeon_healer"), function(doc) doc.items[#doc.items + 1] = { id = id } end)
			AssertTrue(Has(id) and not Recorded(id), "the record is cleared")
		end)
	end)

	Test("PrebuiltLists: a text edit with groups does not bring items back while it is applied (#268)", function()
		WithHealer(function(list, _, Transfer)
			local gone, grouped = list.items[2].id, list.items[3].id
			EditText(Transfer, list, function(doc)
				Without(doc, gone)
				Without(doc, grouped)
				doc.groups = { { name = "Extra", items = { { id = grouped } } } }
			end)
			BuyLists.GetLists()
			local now = Prebuilt.FindList(Agio.db, "dungeon_healer")
			AssertTrue(not BuyLists.ListHasItem(now, gone), "the deleted item stays out")
			AssertTrue(not BuyLists.HasItem(now, grouped), "the grouped item is not also in the root")
			AssertTrue(BuyLists.HasItem(now.groups[1], grouped), "it is in its group")
		end)
	end)

	Test("PrebuiltLists: undo of a move or of a text edit brings the item and its record back (#268)", function()
		WithHealer(function(list, mine, Transfer)
			local id = list.items[2].id
			Transfer.Record("move", nil)
			BuyLists.MoveItem(list, mine, id)
			AssertTrue(Transfer.Undo(), "undo the move")
			AssertTrue(Has(id) and not Recorded(id), "the item is back without a record")
			EditText(Transfer, Prebuilt.FindList(Agio.db, "dungeon_healer"), function(doc) Without(doc, id) end)
			AssertTrue(Transfer.Undo(), "undo the edit")
			AssertTrue(Has(id) and not Recorded(id), "the item is back without a record")
			-- And undoing an addition records the removal again.
			BuyLists.RemoveItemEverywhere(Prebuilt.FindList(Agio.db, "dungeon_healer"), id)
			Transfer.Record("add", nil)
			BuyLists.AddItem(Prebuilt.FindList(Agio.db, "dungeon_healer"), id)
			AssertTrue(Transfer.Undo(), "undo the add")
			AssertTrue(not Has(id), "it stays out")
		end)
	end)
end
