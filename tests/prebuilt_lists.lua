return function(Test, AssertEq, AssertTrue)
	local Prebuilt = Agio.PrebuiltLists
	local BuyLists = Agio.MODULES and Agio.MODULES.BuyLists

	Test("PrebuiltLists: the catalog is the raid consumables only, with valid unique ItemIds", function()
		local cat = Prebuilt.Catalog()
		AssertEq(#cat, 1, "one prebuilt list")
		AssertEq(cat[1].key, "raid_consumes", "the list is the raid consumables")
		-- The item table is delta-encoded: Decode() gives the ids of this client build (#260).
		if not (Agio.ItemIds and type(Agio.ItemIds.Decode) == "function") then
			assert(loadfile("Agio/Data/ItemIds.lua"))()
		end
		local itemSet = {}
		for _, id in ipairs(Agio.ItemIds.Decode()) do
			itemSet[id] = true
		end
		for _, preset in ipairs(cat) do
			AssertTrue(type(preset.key) == "string" and preset.key ~= "", "preset key")
			AssertTrue(#preset.items >= 10, "preset has items: " .. preset.key)
			local seen = {}
			for _, id in ipairs(preset.items) do
				AssertTrue(type(id) == "number" and id > 0 and math.floor(id) == id, "positive integer id")
				AssertTrue(not seen[id], "no duplicate id in " .. preset.key .. ": " .. tostring(id))
				seen[id] = true
				AssertTrue(itemSet[id] == true, "id exists in the item table of this build: " .. tostring(id))
			end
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
		list.items[1].want = 10
		list.items[1].maxPrice = 500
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
		AssertEq(list.items[1].want, 10, "want preserved")
		AssertEq(list.items[1].maxPrice, 500, "maxPrice preserved")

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

	-- Data safety (#260): a list loaded from one of the five removed presets stays as an ordinary list. Sync walks only the
	-- catalog, so it neither re-creates the list nor adds to it; the edits, the deletion and the tombstones of the removed
	-- keys raise no error and drop nothing; the list keeps its own name text (never a key).
	Test("PrebuiltLists: a list from a removed preset stays an ordinary list through Sync, edits, deletion and Welcome", function()
		local savedDb = Agio.db
		local store = {
			shoppingLists = {
				{ id = "favorites", items = {}, groups = {} },
				{
					id = "preset:enchant_mats",
					name = "Mis encantos",
					items = { { id = 10938, want = 5 }, { id = 10939 }, { id = 10940 } },
					groups = {},
				},
			},
			shoppingListPresets = {
				enabled = { enchant_mats = true },
				deletedPresets = { craft_mats = true },
				deletedItems = { enchant_mats = { [16204] = true } },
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
		AssertEq(list.id, "preset:enchant_mats", "the list keeps its id")
		AssertEq(list.name, "Mis encantos", "the list keeps its own name text")
		AssertEq(ItemIds(list), "10938,10939,10940", "the items keep their order")
		AssertEq(Prebuilt.KeyFromListId(list.id), nil, "a removed key is not a preset: no tombstone is recorded for it")

		if BuyLists then
			local okRename, whyRename = BuyLists.RenameNode(list, "Encantos")
			AssertTrue(okRename, "the list renames: " .. tostring(whyRename))
			AssertEq(BuyLists.LabelOf(list), "Encantos", "the renamed label reads the name")
			AssertEq(BuyLists.RemoveItem(list, 10939), true, "an item is removed from the list")
			AssertEq(ItemIds(list), "10938,10940", "the other items keep their order")
		else
			list.name = "Encantos"
			table.remove(list.items, 2)
		end
		AssertEq(Prebuilt.Sync(store).merged, 0, "a removed item is not merged back")
		AssertEq(ItemIds(list), "10938,10940", "the edits survive Sync")

		-- Welcome applies its selection of the current catalog only: the removed list is left as it is.
		local restore = Prebuilt.ApplySelection(store, { raid_consumes = true, enchant_mats = true })
		AssertEq(restore.created, 1, "only the raid consumables are created")
		AssertEq(store.shoppingLists[2], list, "the removed list keeps its place")
		AssertEq(ItemIds(list), "10938,10940", "and its items")

		if BuyLists then
			AssertEq(BuyLists.DeleteNode(list), true, "the list deletes like any other")
		else
			table.remove(store.shoppingLists, 2)
		end
		AssertEq(Prebuilt.Sync(store).created, 0, "a deleted removed list is not created again")
		Prebuilt.RecordDeletedPreset(store, "enchant_mats")
		Prebuilt.RecordDeletedItem(store, "enchant_mats", 10940)
		AssertEq(store.shoppingListPresets.deletedItems.enchant_mats[16204], true, "the old item tombstone is kept")

		Agio.db = savedDb
	end)
end
