-- Offline tests of the Buy tab lists: JSON import/export (Agio_AH/Modules/BuyListsTransfer.lua) and the lists in the
-- current shape (BuyLists.GetLists), with Favorites as the fixed list and import-as-new list names. Loaded by
-- tests/run.lua with (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer

	local NAMES = { [14047] = "Linen Cloth", [2589] = "Linen Bolt", [2770] = "Copper Ore" }
	local IDS = { ["linen cloth"] = 14047, ["linen bolt"] = 2589 }
	local function NameOf(id) return NAMES[id] end
	local function Resolve(name) return IDS[name:lower()] end

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
	end

	local function RecordOf(container, id)
		for i = 1, #container.items do
			if container.items[i].id == id then
				return container.items[i]
			end
		end
		return nil
	end

	local function FindList(name)
		for _, list in ipairs(Model.GetLists()) do
			if list.name == name then
				return list
			end
		end
		return nil
	end

	Test("Transfer: export writes the selected list with its groups and names, nothing else", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		Model.CreateList("Minería")
		local text, reason = Transfer.Export(NameOf, telas)
		AssertEq(reason, nil, "exported")
		local doc = Agio.Json.Decode(text)
		AssertEq(doc.format, "agio-lists", "format")
		AssertEq(doc.version, 1, "version")
		AssertEq(#doc.lists, 1, "only the selected list is exported")
		AssertEq(doc.lists[1].name, "Telas", "the selected list")
		AssertEq(doc.lists[1].groups[1].name, "Lino", "its group")
		AssertEq(doc.lists[1].groups[1].items[1].name, "Linen Cloth", "name for reading")
		AssertEq(doc.lists[1].groups[1].items[1].maxPrice, nil, "no maximum price is written")
		AssertEq(doc.lists[1].groups[1].items[1].want, nil, "no wanted units are written")
	end)

	Test("Transfer: export of Favorites uses its translated label, and no selection exports nothing", function()
		Reset()
		Model.AddItem(Model.FavoriteList(), 2770)
		local text, reason = Transfer.Export(NameOf, Model.FavoriteList())
		AssertEq(reason, nil, "favorites exported")
		local doc = Agio.Json.Decode(text)
		AssertEq(doc.lists[1].name, Model.LabelOf(Model.FavoriteList()), "the translated Favorites label")
		AssertEq(doc.lists[1].items[1].id, 2770, "the favorite at the root")
		AssertEq(Transfer.Export(NameOf, nil), nil, "no selected list: nothing to export")
		AssertEq(select(2, Transfer.Export(NameOf, nil)), "no_selection", "the reason says there is no selection")
	end)

	Test("Transfer: a plan reads items by id or name, skips the unknown names and reports them", function()
		local text = [[{"format":"agio-lists","version":1,"lists":[
			{"name":"Telas","items":[{"id":14047,"want":80},{"name":"Linen Bolt","maxPrice":500},{"name":"Nada"}],
			 "groups":[{"name":"Lino","items":[{"id":2589,"name":"Ignored because id wins"}]}]}]}]]
		local plan, reason = Transfer.Plan(text, Resolve)
		AssertEq(reason, nil, "valid document")
		AssertEq(plan.counts.lists, 1, "one list")
		AssertEq(plan.counts.groups, 1, "one group")
		AssertEq(plan.counts.items, 3, "three recognised items (id wins over name)")
		AssertEq(#plan.skipped, 1, "one skipped name")
		AssertEq(plan.skipped[1], "Nada", "the skipped name is reported")
		AssertEq(plan.lists[1].items[1].want, nil, "an old wanted units field is ignored")
		AssertEq(plan.lists[1].items[2].id, 2589, "name resolved to its id")
		AssertEq(plan.lists[1].items[2].maxPrice, nil, "an old maximum price field is ignored")
	end)

	Test("Transfer: invalid JSON, a foreign format, another version or a missing lists array are refused with a reason", function()
		local plan, reason, detail = Transfer.Plan("{ nope", Resolve)
		AssertEq(plan, nil, "invalid JSON")
		AssertEq(reason, "invalid_json", "reason key")
		AssertTrue(detail ~= nil, "the position of the error")
		AssertEq(select(2, Transfer.Plan('{"format":"other","version":1,"lists":[]}', Resolve)), "not_agio_lists", "format")
		AssertEq(select(2, Transfer.Plan('{"format":"agio-lists","version":2,"lists":[]}', Resolve)), "unsupported_version", "version")
		AssertEq(select(2, Transfer.Plan('{"format":"agio-lists","version":1}', Resolve)), "missing_lists", "lists")
	end)

	Test("Transfer: a malformed or oversized document is refused whole and changes nothing", function()
		Reset()
		local before = #Model.GetLists()
		local function Reason(lists)
			return select(2, Transfer.Plan('{"format":"agio-lists","version":1,"lists":' .. lists .. "}", Resolve))
		end
		AssertEq(Reason('["Telas"]'), "bad_shape", "a list that is not an object")
		AssertEq(Reason('[{"name":"Telas","items":"14047"}]'), "bad_shape", "items that are not an array")
		AssertEq(Reason('[{"name":"Telas","items":{"id":14047}}]'), "bad_shape", "items as an object")
		AssertEq(Reason('[{"name":"Telas","items":[14047]}]'), "bad_shape", "an item that is not an object")
		AssertEq(Reason('[{"name":"Telas","groups":[{"name":"Lino","items":[5]}]}]'), "bad_shape", "a wrong item inside a group")
		AssertEq(Reason('[null]'), "bad_shape", "a null list")
		AssertEq(Reason('[{"name":"Telas","items":[null]}]'), "bad_shape", "a null item")
		AssertEq(Reason('[{"name":"Telas","groups":[null]}]'), "bad_shape", "a null group")
		AssertEq(Reason('{"name":"Telas"}'), "bad_shape", "lists as an object")
		AssertEq(Reason("null"), "missing_lists", "lists null")
		AssertEq(Reason('[{"name":"Telas","items":null,"groups":null}]'), nil, "null fields are empty")
		local item = '{"id":1},'
		AssertEq(Reason('[{"name":"Telas","items":[' .. item:rep(Transfer.MAX.items) .. '{"id":1}]}]'), "too_many", "too many items")
		AssertEq(select(2, Transfer.Plan((" "):rep(Transfer.MAX.bytes + 1), Resolve)), "too_large", "a text that is too long")
		AssertEq(#Model.GetLists(), before, "nothing was added")
	end)

	Test("Transfer: names are cut to 30 characters without splitting one, and carry no client codes", function()
		Reset()
		local long = ("ñ"):rep(40)
		AssertEq(Model.CleanName(long), ("ñ"):rep(30), "characters are counted, not bytes")
		AssertEq(Model.CleanName(" |cffff0000Rojo|r\n"), "cffff0000Rojor", "no colour code and no line break")
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"' .. long .. '","items":[{"id":1e300}]}]}'
		local plan = Transfer.Plan(text, Resolve)
		AssertEq(plan.lists[1].name, ("ñ"):rep(30), "the imported name is cut")
		AssertEq(plan.counts.items, 0, "an impossible id is no item")
		Transfer.Apply(plan, "import")
		local again = Transfer.Apply(Transfer.Plan(text, Resolve), "import")
		AssertEq(again.created[1].name, ("ñ"):rep(26) .. " (2)", "the suffix fits in the limit")
		local list = Model.CreateList(long)
		AssertTrue(list ~= nil and Model.RenameNode(list, ("a"):rep(50)), "renamed")
		AssertEq(list.name, ("a"):rep(30), "a new name is cut")
		local taken = Model.CreateList(("b"):rep(30))
		local suffixed = Model.CreateList(("b"):rep(30))
		AssertEq(taken.name, ("b"):rep(30), "the first list keeps its full name")
		AssertEq(suffixed.name, ("b"):rep(28) .. " 2", "a suffixed name fits in the limit too")
	end)

	Test("Transfer: a toast names at most five skipped or flattened names, then +N", function()
		AssertEq(Transfer.ShortNames({}), "", "none")
		AssertEq(Transfer.ShortNames({ "a", "b" }), "a, b", "two names")
		AssertEq(Transfer.ShortNames({ "a", "b", "c", "d", "e" }), "a, b, c, d, e", "five names")
		AssertEq(Transfer.ShortNames({ "a", "b", "c", "d", "e", "f", "g" }), "a, b, c, d, e, +2", "the rest is counted")
	end)

	Test("Transfer: import as new keeps existing lists and adds every planned list with a free name", function()
		Reset()
		local telas = Model.CreateList("Telas")
		Model.AddItem(telas, 14047)
		local text = [[{"format":"agio-lists","version":1,"lists":[
			{"name":"telas","items":[{"id":14047},{"id":2589}],"groups":[{"name":"Lino","items":[{"id":2589}]}]},
			{"name":"Favoritos","items":[{"id":2770}]}]}]]
		local plan = Transfer.Plan(text, Resolve)
		local result = Transfer.Apply(plan, "importar")
		AssertEq(result.lists, 2, "two new lists")
		AssertEq(result.created[1].name, "telas (2)", "a repeated name takes (2)")
		AssertEq(result.created[2].name, "Favoritos (2)", "the reserved Favorites label also takes (2), never merging into Favorites")
		AssertEq(#Model.GetLists(), 4, "Favorites, the original list and two new lists")
		AssertEq(RecordOf(telas, 14047).id, 14047, "the existing list is untouched")
		AssertEq(#telas.items, 1, "and keeps its one item")
		AssertEq(result.items, 4, "the items of both imported lists")
		AssertEq(result.groups, 1, "the group of the imported list")
		AssertEq(Model.HasItem(Model.FavoriteList(), 2770), false, "Favorites was not merged into")
		AssertEq(RecordOf(result.created[2], 2770).id, 2770, "its item is in the new list")
		AssertEq(Transfer.UndoLabel(), "importar", "the import is one undo step with its label")
	end)

	Test("Transfer: repeated names in one document take (2), (3), and export and import round-trip", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		local text = Transfer.Export(NameOf, telas)
		Reset()
		Model.CreateList("Telas")
		local result = Transfer.Apply(Transfer.Plan(text, Resolve))
		AssertEq(result.lists, 1, "one imported list")
		AssertEq(result.created[1].name, "Telas (2)", "the existing list name is kept and the import takes (2)")
		AssertEq(RecordOf(result.created[1].groups[1], 14047).id, 14047, "with its group")
		local twice = '{"format":"agio-lists","version":1,"lists":[{"name":"X","items":[]},{"name":"X","items":[]}]}'
		local res2 = Transfer.Apply(Transfer.Plan(twice, Resolve))
		AssertEq(res2.created[1].name, "X", "the first takes the free name")
		AssertEq(res2.created[2].name, "X (2)", "the second in the same document takes (2)")
		local res3 = Transfer.Apply(Transfer.Plan(twice, Resolve))
		AssertEq(res3.created[1].name, "X (3)", "a later import takes the next free suffix")
		AssertEq(res3.created[2].name, "X (4)", "and the following one (4)")
	end)

	Test("Transfer: a reviewed edit replaces only its list, keeps its id, and refuses a duplicate or reserved name", function()
		Reset()
		local telas = Model.CreateList("Telas")
		Model.CreateList("Minería")
		local mining = FindList("Minería")
		Model.AddItem(telas, 14047)
		Model.AddItem(mining, 2589)
		local id = telas.id
		local text = [[{"format":"agio-lists","version":1,"lists":[{"name":"Lino","items":[{"id":2589}],"groups":[{"name":"Rollo","items":[{"id":14047}]}]}]}]]
		local plan = Transfer.Plan(text, Resolve)
		AssertEq(Transfer.CheckEdit(plan, telas), true, "a new name for the list is fine")
		local unconfirmed, refused = Transfer.ApplyEdit(plan, telas)
		AssertEq(unconfirmed, nil, "an edit that was not confirmed runs nothing")
		AssertEq(refused, "not_confirmed", "the reason says so")
		AssertEq(telas.name, "Telas", "the list is untouched before the confirmation")
		local result = Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), telas, { label = "editar" })
		AssertEq(telas.name, "Lino", "the list takes the edited name")
		AssertEq(telas.id, id, "its stable id is kept")
		AssertEq(#telas.items, 1, "its root items are the text's: the old item is gone")
		AssertEq(RecordOf(telas, 2589).id, 2589, "the new root item")
		AssertEq(RecordOf(telas, 14047), nil, "the old item is not in the list any more")
		AssertEq(telas.groups[1].name, "Rollo", "its groups are the text's")
		AssertEq(result.items, 2, "two items written: the root one and the one in the group")
		AssertEq(#mining.items, 1, "the other list is untouched")
		AssertTrue(RecordOf(mining, 2589) ~= nil, "its item is kept")
		AssertEq(Model.GetLists()[3], mining, "the lists keep their order and identity")
		local clash = Transfer.Plan([[{"format":"agio-lists","version":1,"lists":[{"name":"minería","items":[]}]}]], Resolve)
		AssertEq(select(2, Transfer.CheckEdit(clash, telas)), "duplicate_name", "a name another list holds is refused")
		for _, reserved in ipairs({ "Favoritos", "Favorites" }) do
			local reservedPlan = Transfer.Plan('{"format":"agio-lists","version":1,"lists":[{"name":"' .. reserved .. '","items":[]}]}', Resolve)
			AssertEq(select(2, Transfer.CheckEdit(reservedPlan, telas)), "duplicate_name",
				"a list may not be renamed to " .. reserved .. " through an edit")
		end
		local two = Transfer.Plan([[{"format":"agio-lists","version":1,"lists":[{"name":"A"},{"name":"B"}]}]], Resolve)
		AssertEq(select(2, Transfer.CheckEdit(two, telas)), "one_list", "an edit holds exactly one list")
	end)

	Test("Transfer: editing Favorites accepts any text name and ignores it, replacing only its content", function()
		Reset()
		local fav = Model.FavoriteList()
		local group = Model.CreateGroup(fav, "Grupo")
		Model.AddItem(group, 2770)
		local plan = Transfer.Plan('{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":14047}]}]}', Resolve)
		AssertEq(Transfer.CheckEdit(plan, fav), true, "any name is accepted for Favorites")
		local summary = Transfer.SummarizeEdit(plan, fav)
		AssertEq(summary.added, 1, "one item added")
		AssertEq(summary.removed, 1, "the old item removed")
		Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), fav, { label = "editar favoritos" })
		AssertEq(Model.LabelOf(fav), Agio.Strings.T("ahlists", "favorites"), "the Favorites label stays")
		AssertEq(fav.name, nil, "no saved name is written")
		AssertEq(RecordOf(fav, 14047).id, 14047, "the new item replaced its content")
		AssertEq(#fav.groups, 0, "the old groups are gone")
		AssertEq(#fav.items, 1, "Favorites holds only the text's item")
	end)

	Test("Transfer: a text with the old want and maxPrice fields imports fine, and the stored items hold none of them", function()
		Reset()
		local text = [[{"format":"agio-lists","version":1,"lists":[{"name":"Telas",
			"items":[{"id":14047,"want":80,"maxPrice":1000},{"name":"Linen Bolt","want":10}],
			"groups":[{"name":"Lino","items":[{"id":2589,"maxPrice":500}]}]}]}]]
		local plan, reason = Transfer.Plan(text, Resolve)
		AssertEq(reason, nil, "the old fields do not refuse the text")
		AssertEq(plan.counts.items, 3, "three items are read")
		local result = Transfer.Apply(plan, "importar")
		AssertEq(result.items, 3, "three items are imported")
		local telas = result.created[1]
		local function OnlyId(rec)
			for key in pairs(rec) do
				if key ~= "id" then
					return false
				end
			end
			return true
		end
		AssertEq(OnlyId(telas.items[1]), true, "the root item holds only its id")
		AssertEq(telas.items[2].id, 2589, "the item read by name holds its id")
		AssertEq(OnlyId(telas.items[2]), true, "and only its id")
		AssertEq(OnlyId(telas.groups[1].items[1]), true, "the subgroup item holds only its id")
		local exported = Transfer.Export(NameOf, telas)
		AssertEq(exported:find("maxPrice", 1, true), nil, "the export writes no maximum price")
		AssertEq(exported:find('"want"', 1, true), nil, "the export writes no wanted units")
	end)

	Test("Buy list import: undo returns the active list the caller passed, and an import that adds no list leaves no undo entry", function()
		Reset()
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":14047}],"groups":[]}]}'
		Transfer.Apply(Transfer.Plan(text, Resolve), "importar", { active = "list-7" })
		AssertEq(Transfer.UndoLabel(), "importar", "the import is on the undo stack")
		local ok, _, active = Transfer.Undo()
		AssertEq(ok, true, "the import is undone")
		AssertEq(active, "list-7", "with the active list the caller passed")
		Transfer.ClearUndo()
		local empty = Transfer.Apply(Transfer.Plan('{"format":"agio-lists","version":1,"lists":[]}', Resolve), "importar")
		AssertEq(empty.lists, 0, "nothing was added")
		AssertEq(Transfer.CanUndo(), false, "and no undo entry was left behind")
	end)

	Test("Buy list undo: a snapshot taken before an edit is kept only when it is committed", function()
		Reset()
		Model.CreateList("Telas")
		local snapshot = Transfer.Capture("crear", nil)
		AssertEq(Transfer.CanUndo(), false, "taking the snapshot keeps nothing")
		AssertEq(Transfer.Commit(nil), false, "a missing snapshot commits nothing")
		AssertEq(Transfer.Commit(snapshot), true, "the committed snapshot is kept")
		AssertEq(Transfer.UndoLabel(), "crear", "under its label")
	end)
end
