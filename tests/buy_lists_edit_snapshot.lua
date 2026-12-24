-- Offline tests of the shopping list edits and the session undo stack in BuyListsTransfer: the confirmation before an
-- edit runs, the summary, the unresolved texts kept in the "Sin resolver" group, the import as new lists, the multi-step
-- undo restoring the whole store and the active list id, and the edit of the fixed Favorites list.
-- Loaded by tests/run.lua with (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer

	local NAMES = { [14047] = "Linen Cloth", [2589] = "Linen Bolt", [2770] = "Copper Ore" }
	local IDS = { ["linen cloth"] = 14047, ["linen bolt"] = 2589 }
	local function NameOf(id) return NAMES[id] end
	local function Resolve(name) return IDS[name:lower()] end

	local function Reset()
		Transfer.ClearUndo()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
	end

	local function RecordOf(container, id)
		for i = 1, #container.items do
			if container.items[i].id == id then
				return container.items[i]
			end
		end
		return nil
	end

	local function Same(a, b)
		if type(a) ~= type(b) then
			return false
		end
		if type(a) ~= "table" then
			return a == b
		end
		for k, v in pairs(a) do
			if not Same(v, b[k]) then
				return false
			end
		end
		for k in pairs(b) do
			if a[k] == nil then
				return false
			end
		end
		return true
	end

	Test("Edit: nothing changes until the summary is confirmed, and the summary counts what the edit changes", function()
		Reset()
		local telas = Model.CreateList("Telas")
		Model.AddItem(telas, 14047)
		Model.AddItem(telas, 2770)
		local plan = Transfer.Plan('{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":2589},{"name":"Nada"}]}]}', Resolve)
		local summary = Transfer.SummarizeEdit(plan, telas)
		AssertEq(summary.added, 1, "one item is added")
		AssertEq(summary.removed, 2, "two items are removed")
		AssertEq(summary.unresolved, 1, "one text matches no item")
		local none, why = Transfer.ApplyEdit(plan, telas)
		AssertEq(none, nil, "an edit that was not confirmed does not run")
		AssertEq(why, "not_confirmed", "the reason says so")
		AssertEq(#telas.items, 2, "the list keeps its items")
		AssertEq(Transfer.CanUndo(), false, "a refused edit leaves no undo behind")
		local result = Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), telas, { label = "editar" })
		AssertTrue(result ~= nil, "the confirmed edit runs")
		AssertEq(plan.confirmed, nil, "a confirmed plan is spent: it cannot run twice")
		AssertEq(select(2, Transfer.ApplyEdit(plan, telas)), "not_confirmed", "a second run is refused")
	end)

	Test("Undo: the stack restores the exact store and active id in order, and the label is the last edit", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(telas, 14047)
		Model.SetItemField(telas, 14047, "want", 7)
		Model.AddItem(lino, 2770)
		Model.SetItemField(lino, 2770, "maxPrice", 900)
		local before = Model.GetLists()
		local copy = Agio.MODULES.ShoppingLists.CopyTree(before)
		Transfer.Record("crear grupo", "list-1")
		local group = Model.CreateGroup(telas, "Nuevo")
		AssertEq(#telas.groups, 2, "the group was created")
		Transfer.Record("borrar grupo", "list-1")
		Model.DeleteNode(group)
		AssertEq(#telas.groups, 1, "the group was deleted")
		AssertEq(Transfer.UndoLabel(), "borrar grupo", "the undo label names the last edit")
		local ok, _, active = Transfer.Undo()
		AssertEq(ok, true, "first undo runs")
		AssertEq(active, "list-1", "the undo returns the active id of its snapshot")
		local restoredTelas = Model.GetListById("list-1")
		AssertEq(#restoredTelas.groups, 2, "the deleted group is back")
		AssertEq(Transfer.UndoLabel(), "crear grupo", "the previous label is now on top")
		ok = Transfer.Undo()
		AssertEq(ok, true, "second undo runs")
		AssertEq(Same(Model.GetLists(), copy), true, "the store is exactly as it was before both edits")
		AssertEq(Transfer.CanUndo(), false, "the stack is empty now")
		local again, why = Transfer.Undo()
		AssertEq(again, false, "a further undo does nothing")
		AssertEq(why, "nothing_to_undo", "the reason says there is nothing to undo")
	end)

	Test("Undo: a list edit restores the exact previous list, its identity and its id", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(telas, 14047)
		Model.SetItemField(telas, 14047, "want", 7)
		Model.AddItem(lino, 2770)
		Model.SetItemField(lino, 2770, "maxPrice", 900)
		local before = Agio.MODULES.ShoppingLists.CopyTree({ name = telas.name, items = telas.items, groups = telas.groups })
		local id = telas.id
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Minería","items":[{"id":2589}],"groups":[{"name":"X","items":[{"id":2770}]}]}]}'
		Transfer.ApplyEdit(Transfer.ConfirmEdit(Transfer.Plan(text, Resolve)), telas, { label = "Minería" })
		AssertEq(telas.name, "Minería", "the edit changed the list")
		AssertEq(Transfer.UndoLabel(), "Minería", "the undo label is its given label")
		local ok = Transfer.Undo()
		AssertEq(ok, true, "the undo runs")
		local restored = Model.GetListById(id)
		AssertEq(restored.name, "Telas", "the name is back")
		AssertEq(Same({ name = restored.name, items = restored.items, groups = restored.groups }, before), true,
			"the list is exactly as it was before the edit")
		AssertEq(restored.id, id, "the list keeps its id")
	end)

	Test("Undo: a Favorites edit restores its root, groups and label exactly", function()
		Reset()
		local fav = Model.FavoriteList()
		Model.AddItem(fav, 2770)
		Model.SetItemField(fav, 2770, "want", 3)
		local grp = Model.CreateGroup(fav, "Cobre")
		Model.AddItem(grp, 2770)
		local rootBefore = Agio.MODULES.ShoppingLists.CopyTree({ items = fav.items, groups = fav.groups })
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"★ Favoritos","items":[{"id":14047,"want":2}]}]}'
		local plan = Transfer.Plan(text, Resolve)
		AssertEq(Transfer.CheckEdit(plan, fav), true, "the text name is ignored for Favorites")
		Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), fav, { label = "favoritos" })
		AssertEq(RecordOf(fav, 2770), nil, "the old favorite was removed")
		AssertEq(RecordOf(fav, 14047).want, 2, "and the new one added")
		AssertEq(Model.LabelOf(fav), Agio.Strings.T("ahlists", "favorites"), "its translated label stays")
		AssertEq(Transfer.Undo(), true, "the undo runs")
		local favNow = Model.FavoriteList()
		AssertEq(Same({ items = favNow.items, groups = favNow.groups }, rootBefore), true, "Favorites is exactly as before")
	end)

	Test("Edit: unresolved texts land in the visible 'Sin resolver' group, with their text, and show as term rows", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":14047}],' ..
			'"groups":[{"name":"Sin resolver","items":[{"name":"Nada"}]}]}]}'
		local plan = Transfer.Plan(text, Resolve)
		AssertEq(plan.lists[1].groups[1].unresolved, true, "a group named as the unresolved one is flagged")
		Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), telas, { label = "editar" })
		local group = Model.UnresolvedGroup(telas, false)
		AssertTrue(group ~= nil, "the unresolved group exists in the list")
		AssertEq(group.items[1].term, "Nada", "the text is kept")
		AssertEq(group.items[1].id, nil, "without an item id")
		local label = Model.LabelOf(group)
		AssertTrue(label == "Sin resolver" or label == "Unresolved", "the group shows its i18n label")
		local rows = Model.BuildRows({ nameOf = NameOf, isOpen = function() return true end })
		local found = false
		for _, r in ipairs(rows) do
			if r.kind == "term" and r.name == "Nada" then
				found = true
			end
		end
		AssertEq(found, true, "the text is a row of its own, without a price or a buy")
		AssertEq(#Model.ItemIdsOf(rows), 1, "only the resolved item is an item row")
	end)

	Test("Edit: the unresolved texts survive an export and an import, and importing twice adds two new lists", function()
		Reset()
		local telas = Model.CreateList("Telas")
		Model.KeepUnresolved(telas, Model.TermRecord("%ropa%"))
		local text = Transfer.Export(NameOf, telas)
		Reset()
		local firstResult = Transfer.Apply(Transfer.Plan(text, Resolve), "importar")
		local other = firstResult.created[1]
		local first = Model.UnresolvedGroup(other, false)
		AssertTrue(first ~= nil and first.items[1].term == "%ropa%", "the text came back in the unresolved group")
		local again = Transfer.Apply(Transfer.Plan(text, Resolve), "importar")
		AssertEq(again.created[1].name, "Telas (2)", "the repeated import is a new list with (2)")
		local second = Model.UnresolvedGroup(again.created[1], false)
		AssertTrue(second ~= nil and second.items[1].term == "%ropa%", "its text is kept in its own unresolved group")
		AssertEq(#first.items, 1, "the first imported list is unchanged")
	end)

	Test("Import: a name the store cannot place is kept in the unresolved group, never dropped (MergeNode failure)", function()
		Reset()
		Model.CreateList("Telas")
		local realAdd = Model.AddItem
		Model.AddItem = function(container, id)
			if id == 2589 then
				return false, "invalid"
			end
			return realAdd(container, id)
		end
		local ok, result = pcall(function()
			return Transfer.Apply(Transfer.Plan('{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":2589,"want":4},{"id":14047}]}]}', Resolve))
		end)
		Model.AddItem = realAdd
		AssertEq(ok, true, "the import runs")
		AssertEq(result.failed, 1, "one item could not be added")
		AssertEq(result.unresolved, 1, "and is kept")
		local imported = result.created[1]
		AssertEq(imported.name, "Telas (2)", "the import is a new list")
		local group = Model.UnresolvedGroup(imported, false)
		AssertTrue(group ~= nil, "in the unresolved group")
		AssertEq(group.items[1].id, 2589, "with its item id")
		AssertEq(group.items[1].want, 4, "and its wanted units")
		AssertEq(RecordOf(imported, 14047) ~= nil, true, "the other item was added")
	end)
end
