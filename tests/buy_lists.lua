-- Offline tests of the Buy tab's lists model (Agio_AH/Modules/BuyLists.lua) and of the fixed Favorites list
-- (Agio_AH/Modules/ShoppingLists.lua). Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Lists = Agio.MODULES.ShoppingLists

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
	end

	local NAMES = { [14047] = "Linen Cloth", [2589] = "Linen Bolt", [2592] = "Wool Cloth", [2770] = "Copper Ore" }
	local function NameOf(id)
		return NAMES[id]
	end

	local function RecordOf(container, id)
		for i = 1, #container.items do
			if container.items[i].id == id then
				return container.items[i]
			end
		end
		return nil
	end

	Test("BuyLists: the fixed Favorites list exists first with its fixed id, and lists are created with stable ids", function()
		Reset()
		local lists = Model.GetLists()
		AssertEq(#lists, 1, "a fresh store holds the fixed Favorites list")
		AssertEq(lists[1].id, "favorites", "Favorites has its fixed id")
		AssertEq(Model.LabelOf(lists[1]), Agio.Strings.T("ahlists", "favorites"), "its label comes from i18n")
		AssertEq(lists[1].name, nil, "Favorites has no saved name")
		local telas = Model.CreateList("Telas")
		AssertTrue(telas ~= nil, "list created")
		AssertEq(type(telas.id), "string", "the new list has a stable id")
		AssertEq(#Model.GetLists(), 2, "two top-level lists")
		AssertEq(Model.GetLists()[1].id, "favorites", "Favorites stays first")
		AssertEq(Model.GetLists()[2], telas, "the new list follows it")
		local dup = Model.CreateList("telas")
		AssertEq(dup.name, "telas 2", "a list with the same name (folded) gets a unique name")
		AssertTrue(dup.id ~= telas.id, "every list has its own id")
		local empty, why = Model.CreateList("   ")
		AssertEq(empty, nil, "empty name refused")
		AssertEq(why, "empty_name", "empty name reason")
		Model.RenameNode(telas, "Cloth")
		AssertEq(telas.id, Model.GetListById(telas.id).id, "the id survives a rename")
		AssertEq(Model.GetListById(telas.id), telas, "the list is found by id after its rename")
		local lino = Model.CreateGroup(telas, "Lino")
		local lino2 = Model.CreateGroup(telas, "Lino")
		AssertEq(lino2.name, "Lino 2", "a sibling group gets a unique name")
		local rollo, rolloWhy = Model.CreateGroup(lino, "Rollo")
		AssertEq(rollo, nil, "a subgroup holds no group: one level only")
		AssertEq(rolloWhy, "too_deep", "the refusal names the depth")
		AssertEq(#Model.GetLists(), 3, "still three top-level lists")
	end)

	Test("BuyLists: items are added once per place and fields are validated", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		AssertEq(Model.AddItem(lino, 14047), true, "item added to a group")
		local ok, reason = Model.AddItem(lino, 14047)
		AssertEq(ok, false, "no duplicate inside one place")
		AssertEq(reason, "duplicate", "duplicate reason")
		AssertEq(Model.AddItem(telas, 14047), true, "the same item may sit in another place")
		AssertEq(Model.AddItem(telas, "abc"), false, "a non-numeric id is refused")
		AssertEq(Model.SetItemField(lino, 14047, "want", 80), true, "wanted units")
		AssertEq(Model.SetItemField(lino, 14047, "want", 2.5), false, "units must be whole")
		AssertEq(Model.SetItemField(lino, 14047, "maxPrice", 1000), true, "maximum price in copper")
		AssertEq(Model.SetItemField(lino, 14047, "maxPrice", -1), false, "a negative price is refused")
		AssertEq(RecordOf(lino, 14047).want, 80, "the wanted units are kept")
		AssertEq(Model.SetItemField(lino, 14047, "want", nil), true, "a nil value clears the field")
		AssertEq(RecordOf(lino, 14047).want, nil, "cleared")
		AssertTrue(RecordOf(telas, 14047) ~= nil, "the item is still in the list: each place keeps its own record")
		AssertEq(Model.ListHasItem(telas, 14047), true, "ListHasItem finds it in the group")
		AssertEq(Model.ListHasItem(telas, 2770), false, "and not another item")
	end)

	Test("BuyLists: deleting a group keeps its items in the list root for every list", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		Model.AddItem(telas, 2589)
		AssertEq(Model.DeleteNode(lino), true, "group deleted")
		AssertEq(#telas.groups, 0, "group gone")
		AssertEq(#telas.items, 2, "its item moved to the list root")
		AssertTrue(RecordOf(telas, 14047) ~= nil, "the item record is kept")
		AssertEq(Model.DeleteNode(telas), true, "list deleted")
		AssertEq(#Model.GetLists(), 1, "only Favorites is left")
		AssertEq(Model.DeleteNode(telas), false, "deleting twice is refused")
		-- A duplicate item already in the root is not copied twice.
		local otra = Model.CreateList("Otra")
		local g = Model.CreateGroup(otra, "G")
		Model.AddItem(otra, 2770)
		Model.AddItem(g, 2770)
		Model.DeleteNode(g)
		AssertEq(#otra.items, 1, "the root keeps one record of the item")
		-- The same rule holds in Favorites.
		local fav = Model.FavoriteList()
		local fg = Model.CreateGroup(fav, "Favoritos grupo")
		Model.AddItem(fg, 2592)
		AssertEq(Model.DeleteNode(fg), true, "a group of Favorites is deleted")
		AssertTrue(RecordOf(fav, 2592) ~= nil, "its item stays in the Favorites root")
	end)

	Test("BuyLists: Favorites is fixed: it cannot be deleted, and groups in it are normal groups", function()
		Reset()
		local fav = Model.FavoriteList()
		AssertEq(Model.DeleteNode(fav), false, "Favorites cannot be deleted")
		AssertEq(select(2, Model.RenameNode(fav, "Otra")), "fixed", "Favorites cannot be renamed")
		local group = Model.CreateGroup(fav, "Lino")
		AssertEq(Model.AddItem(group, 14047), true, "an item is added to a group of Favorites")
		Model.AddItem(fav, 2770)
		AssertEq(Lists.IsFavorite(14047), true, "an item in a group of Favorites is a favorite")
		AssertEq(Lists.IsFavorite(2770), true, "an item in the root is a favorite")
		AssertEq(Model.MoveItem(group, fav, 14047), true, "an item moves between Favorites places like any list")
		AssertEq(#group.items, 0, "it left the group")
		AssertTrue(RecordOf(fav, 14047) ~= nil, "and sits in the root")
	end)

	Test("ShoppingLists: the star adds to the Favorites root and removes from every place", function()
		Reset()
		local fav = Model.FavoriteList()
		local group = Model.CreateGroup(fav, "Lino")
		AssertEq(Lists.IsFavorite(12811), false, "not a favorite at first")
		AssertEq(Lists.SetFavorite(12811, true), true, "the star adds it")
		AssertEq(Lists.IsFavorite(12811), true, "it is a favorite now")
		AssertTrue(RecordOf(fav, 12811) ~= nil, "the star adds to the Favorites root")
		AssertEq(#group.items, 0, "not to a group")
		Model.MoveItem(fav, group, 12811)
		AssertEq(Lists.IsFavorite(12811), true, "a favorite in a group still reads as a favorite")
		AssertEq(Lists.SetFavorite(12811, true), true, "adding an existing favorite keeps it")
		AssertEq(#fav.items + #group.items, 1, "it is not duplicated")
		AssertEq(Lists.SetFavorite(12811, false), false, "the star removes it")
		AssertEq(Lists.IsFavorite(12811), false, "it is not a favorite any more")
		AssertEq(#fav.items + #group.items, 0, "removed from root and groups")
		AssertEq(Lists.SetFavorite(0, true), false, "a zero id is refused")
	end)

	Test("BuyLists: rows are the lists, their subgroups and items in stored order (manual)", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		Model.AddItem(lino, 2589)
		Model.AddItem(telas, 2592)
		local rows = Model.BuildRows({
			nameOf = NameOf,
			isOpen = function(node, kind) return kind == "list" end,
		})
		AssertEq(rows[1].kind, "list", "the first row is the fixed Favorites list")
		AssertEq(rows[1].node, Model.FavoriteList(), "with the Favorites list")
		AssertEq(rows[2].kind, "list", "then the created list")
		AssertEq(rows[2].node, telas, "the created list")
		AssertEq(rows[3].kind, "group", "then its closed group")
		AssertEq(rows[3].count, 2, "a subgroup counts its items")
		AssertEq(rows[2].count, 3, "a list counts its items and its subgroups' items")
		rows = Model.BuildRows({ nameOf = NameOf, isOpen = function() return true end })
		local order = {}
		for i = 1, #rows do
			if rows[i].kind == "item" then
				order[#order + 1] = rows[i].id
			end
		end
		AssertEq(table.concat(order, ","), "14047,2589,2592", "items keep their stored order, not sorted by name")
	end)

	Test("BuyLists: RemoveItem takes an item out of its own place only, and refuses one that is not there", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(telas, 14047)
		Model.AddItem(lino, 14047)
		local ok = Model.RemoveItem(lino, 14047)
		AssertTrue(ok, "removed from the subgroup")
		AssertEq(#lino.items, 0, "the subgroup no longer holds it")
		AssertEq(#telas.items, 1, "the list keeps its own place")
		local ok2, why = Model.RemoveItem(lino, 14047)
		AssertEq(ok2, false, "a second removal is refused")
		AssertEq(why, "not_found", "the reason says it is not there")
		Model.AddItem(lino, 14047)
		AssertEq(Model.RemoveItemEverywhere(telas, 14047), 2, "RemoveItemEverywhere removes root and groups")
		AssertEq(Model.ListHasItem(telas, 14047), false, "nothing is left in the list")
	end)

	Test("BuyLists: item ids for the price refresh are each once, in row order", function()
		local rows = {
			{ kind = "list", node = {} }, { kind = "item", id = 14047 }, { kind = "item", id = 2589 },
			{ kind = "item", id = 14047 },
		}
		local ids = Model.ItemIdsOf(rows)
		AssertEq(#ids, 2, "each id once")
		AssertEq(ids[1], 14047, "first in order")
		AssertEq(ids[2], 2589, "second in order")
	end)

	Test("ShoppingLists: old favorites scope helpers and stores are gone", function()
		for _, name in ipairs({ "GetFavoritesScope", "FavoriteSlots", "FavoritesWritable", "GetFavoriteStore", "RemovePlacements", "FilterFavorites", "SearchScope" }) do
			if name == "SearchScope" then
				AssertTrue(type(Lists[name]) == "function", "SearchScope stays for the Buy tab's category search")
			else
				AssertEq(Lists[name], nil, name .. " is removed")
			end
		end
		local src
		local f = assert(io.open("Agio_AH/Modules/ShoppingLists.lua", "r"))
		src = f:read("*a")
		f:close()
		AssertEq(src:find("ahFavoritesScope", 1, true), nil, "the favorites scope preference is not read")
		AssertEq(src:find("favoritesByChar", 1, true), nil, "the per-character store is gone")
	end)

	Test("BuyLists store: a list with a repeated id gets a free id, and a second Favorites list is dropped and logged", function()
		Agio.db.shoppingLists = {
			{ id = "list-1", name = "Telas", items = {}, groups = {} },
			{ id = "list-1", name = "Metales", items = {}, groups = {} },
			{ id = "favorites", items = {}, groups = {} },
			{ id = "favorites", items = { { id = 2592 } }, groups = {} },
		}
		local lists = Model.GetLists()
		AssertEq(#lists, 3, "Favorites, Telas and Metales: the second Favorites list is dropped")
		AssertEq(lists[1].id, "favorites", "Favorites is first")
		AssertEq(#lists[1].items, 0, "the first Favorites list is the one kept")
		AssertEq(lists[2].id, "list-1", "the first list keeps its id")
		AssertEq(lists[3].name, "Metales", "the repeated id moves to the second list, with its name")
		AssertTrue(lists[3].id ~= "list-1" and lists[3].id ~= "favorites", "and it gets a free id")
	end)

	Test("BuyLists groups: a new group goes before the unresolved group, which stays the last one", function()
		Reset()
		local telas = Model.CreateList("Telas")
		Model.KeepUnresolved(telas, Model.TermRecord("texto raro"))
		local lino = Model.CreateGroup(telas, "Lino")
		local seda = Model.CreateGroup(telas, "Seda")
		AssertEq(#telas.groups, 3, "two new groups and the unresolved one")
		AssertEq(telas.groups[1], lino, "the first new group is first")
		AssertEq(telas.groups[2], seda, "the second new group is before the unresolved group")
		AssertEq(telas.groups[3].unresolved, true, "the unresolved group stays last")
	end)

	Test("BuyLists names: the unresolved group's name is refused for a new group and for a rename, in both languages", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local group, why = Model.CreateGroup(telas, "Sin resolver")
		AssertEq(group, nil, "a group may not take the unresolved name (es)")
		AssertEq(why, "duplicate", "refused as a duplicate")
		group, why = Model.CreateGroup(telas, "unresolved")
		AssertEq(group, nil, "nor the unresolved name in English")
		local lino = Model.CreateGroup(telas, "Lino")
		local ok, renameWhy = Model.RenameNode(lino, "  SIN RESOLVER ")
		AssertEq(ok, false, "a rename to the unresolved name is refused")
		AssertEq(renameWhy, "duplicate", "as a duplicate")
		AssertEq(lino.name, "Lino", "the name is kept")
	end)

	Test("BuyLists count: an item in the root and in a group counts once, a text counts once, the list row shows the same", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local seda = Model.CreateGroup(telas, "Seda")
		Model.AddItem(telas, 2592)
		Model.AddItem(seda, 2592)
		Model.AddItem(seda, 14047)
		AssertEq(Model.CountOf(telas), 2, "two distinct items")
		Model.KeepUnresolved(telas, Model.TermRecord("texto raro"))
		AssertEq(Model.CountOf(telas), 3, "and the text")
		local rows = Model.BuildRows({ isOpen = function() return true end })
		local listRows = 0
		for i = 1, #rows do
			if rows[i].kind == "list" and rows[i].node == telas then
				listRows = listRows + 1
				AssertEq(rows[i].count, 3, "the list row shows the same count")
			end
		end
		AssertEq(listRows, 1, "the list has one row")
	end)
end
