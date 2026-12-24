-- Offline tests of the fixed Favorites list (owner decision D17): fixed id, always first, translated label ("Favoritos" /
-- "Favorites"), no saved name, no account/character scope, reserved name in both languages, edit ignore-name and
-- history relevance under ah.lists. Loaded by tests/run.lua with (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Lists = Agio.MODULES.ShoppingLists
	local Transfer = Agio.MODULES.BuyListsTransfer

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.favorites = nil
		Agio.db.favoritesByChar = nil
		Agio.db.favoriteGroups = nil
		Agio.db.favoriteGroupsByChar = nil
		Agio.db.ahFavoritesScope = nil
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
	end

	local function WithLanguage(lang, fn)
		local prev = Agio.db.uiLanguage
		Agio.db.uiLanguage = lang
		local ok, err = pcall(fn)
		Agio.db.uiLanguage = prev
		if not ok then
			error(err, 0)
		end
	end

	Test("Favorites fixed list: id, first position, translated label and no saved name", function()
		Reset()
		local fav = Model.FavoriteList()
		AssertEq(fav.id, "favorites", "the fixed id is favorites")
		AssertEq(Model.GetLists()[1], fav, "Favorites is always the first list")
		AssertEq(fav.name, nil, "it has no saved name")
		WithLanguage("es", function()
			AssertEq(Model.LabelOf(fav), "Favoritos", "Spanish label")
		end)
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(fav), "Favorites", "English label")
		end)
		-- A stored Favorites list placed later is moved first, keeps its content and loses any saved name.
		Agio.db.shoppingLists = {
			{ id = "list-1", name = "Telas", items = {}, groups = {} },
			{ id = "favorites", name = "Nombre viejo", items = { { id = 14047 } }, groups = {} },
		}
		local lists = Model.GetLists()
		AssertEq(lists[1].id, "favorites", "Favorites is moved to the first place")
		AssertEq(lists[1].name, nil, "its saved name is ignored and cleared")
		AssertEq(lists[1].items[1].id, 14047, "its items are kept")
		AssertEq(lists[2].id, "list-1", "the other list follows")
	end)

	Test("Favorites fixed list: never renamed or deleted, no Favorites name in either language", function()
		Reset()
		local fav = Model.FavoriteList()
		local ok, why = Model.RenameNode(fav, "Favoritos")
		AssertEq(ok, false, "rename refused")
		AssertEq(why, "fixed", "rename reason fixed")
		ok, why = Model.DeleteNode(fav)
		AssertEq(ok, false, "delete refused")
		AssertEq(why, "fixed", "delete reason fixed")
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		for _, name in ipairs({ "Favoritos", "Favorites", "favoritos", "★ Favorites" }) do
			AssertEq(Model.CreateList(name), nil, "CreateList refuses " .. name)
			AssertEq(Model.CreateGroup(telas, name), nil, "CreateGroup refuses " .. name)
			local listOk, listWhy = Model.RenameNode(telas, name)
			AssertEq(listOk, false, "RenameNode list refuses " .. name)
			AssertEq(listWhy, "duplicate", "reason duplicate")
			local groupOk, groupWhy = Model.RenameNode(lino, name)
			AssertEq(groupOk, false, "RenameNode group refuses " .. name)
			AssertEq(groupWhy, "duplicate", "reason duplicate")
		end
		AssertEq(telas.name, "Telas", "the list keeps its name")
		AssertEq(lino.name, "Lino", "the group keeps its name")
	end)

	Test("Favorites fixed list: groups work like any list, the star fills its root and clears all places", function()
		Reset()
		local fav = Model.FavoriteList()
		local group = Model.CreateGroup(fav, "Mallas")
		AssertTrue(group ~= nil, "a group is created in Favorites")
		Model.AddItem(group, 2589)
		AssertEq(Lists.IsFavorite(2589), true, "an item in its group reads as a favorite")
		AssertEq(Lists.SetFavorite(2589, false), false, "the star removes it from the group")
		AssertEq(#group.items, 0, "its group is empty now")
		AssertEq(Lists.SetFavorite(2589, true), true, "the star adds it again")
		AssertEq(Model.HasItem(fav, 2589), true, "at the root of Favorites")
		AssertEq(Model.ListHasItem(fav, 2589), true, "ListHasItem sees it")
		AssertEq(Model.DeleteNode(group), true, "a Favorites group can be deleted")
		AssertEq(#fav.groups, 0, "it is gone")
	end)

	Test("Favorites fixed list: transfer exports the translated label and ignores the name on edit", function()
		Reset()
		WithLanguage("es", function()
			local fav = Model.FavoriteList()
			Model.AddItem(fav, 14047)
			local text = Transfer.Export(function(id) return id == 14047 and "Linen Cloth" or nil end, fav)
			local doc = Agio.Json.Decode(text)
			AssertEq(doc.lists[1].name, "Favoritos", "exported with the Spanish label")
			local plan = Transfer.Plan('{"format":"agio-lists","version":1,"lists":[{"name":"Otra lista","items":[{"id":2589}]}]}', function() return nil end)
			AssertEq(Transfer.CheckEdit(plan, fav), true, "the name of the text is ignored for Favorites")
			Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), fav, { label = "editar" })
			AssertEq(fav.name, nil, "no name is saved")
			AssertEq(Model.LabelOf(fav), "Favoritos", "the label stays the translated one")
			AssertEq(Model.HasItem(fav, 2589), true, "the edit replaced the content")
			AssertEq(Model.HasItem(fav, 14047), false, "the old item is gone")
		end)
		WithLanguage("en", function()
			local text = Transfer.Export(function() return nil end, Model.FavoriteList())
			local doc = Agio.Json.Decode(text)
			AssertEq(doc.lists[1].name, "Favorites", "exported with the English label")
		end)
	end)

	Test("Favorites fixed list: no account/character scope keys are created and history relevance covers root and groups", function()
		Reset()
		local fav = Model.FavoriteList()
		local group = Model.CreateGroup(fav, "Grupo")
		Model.AddItem(fav, 770101)
		Model.AddItem(group, 770102)
		AssertEq(Agio.db.favorites, nil, "no legacy account favorites table")
		AssertEq(Agio.db.favoritesByChar, nil, "no legacy per-character favorites table")
		AssertEq(Agio.db.favoriteGroups, nil, "no legacy favorites groups table")
		AssertEq(Agio.db.favoriteGroupsByChar, nil, "no legacy per-character groups table")
		AssertEq(Agio.db.ahFavoritesScope, nil, "no scope preference is read or written")
		local relevant = Agio.HistoryStore.BuildRelevance()
		AssertEq(relevant["i:770101"], true, "an item at the Favorites root is relevant")
		AssertEq(relevant["i:770102"], true, "an item in a Favorites group is relevant")
		local withoutLists = Agio.HistoryStore.BuildRelevance({ ["ah.lists"] = true })
		AssertEq(withoutLists["i:770101"], nil, "excluded through ah.lists")
		AssertEq(withoutLists["i:770102"], nil, "excluded through ah.lists too")
		-- The old separate ah.favorites source is gone.
		local f = assert(io.open("Agio_AH/Modules/HistoryRelevance.lua", "r"))
		local src = f:read("*a")
		f:close()
		AssertEq(src:find("ah.favorites", 1, true), nil, "no ah.favorites relevance source")
	end)
end
