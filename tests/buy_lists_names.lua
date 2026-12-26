-- Offline tests of the names that follow the language (issue #102): the prebuilt list and the ready-made lists carry a name in
-- both languages and show the one of Agio's language at once; a player's list never changes; the import reads `names` and
-- ignores a broken pair; a repeated name takes the same suffix in both languages; a rename clears the names; a text edit keeps
-- or clears them; export writes no names; the uniqueness holds in both languages; undo keeps the names; an open window follows a
-- change of language. Loaded by tests/run.lua with (Test, AssertEq, AssertTrue).
return function(RunTest, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local Prebuilt = Agio.PrebuiltLists
	local Quick = Agio.UI and Agio.UI.QuickBuyList

	local NAMES = {}
	local function NameOf(id) return NAMES[id] end

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.shoppingListPresets = nil
		Agio.db.windowLayout = {}
		Agio.db.uiLanguage = "es"
		Transfer.ClearUndo()
	end

	-- Every test here writes the language and the stores: each one gives them back, whatever its result, so the next files
	-- of the run read the state they expect.
	local STATE = { "shoppingLists", "shoppingListPresets", "windowLayout", "uiLanguage" }
	local function Test(name, fn)
		RunTest(name, function()
			local saved = {}
			for _, key in ipairs(STATE) do
				saved[key] = Agio.db[key]
			end
			local ok, err = pcall(fn)
			local language = Agio.db.uiLanguage
			for _, key in ipairs(STATE) do
				Agio.db[key] = saved[key]
			end
			Transfer.ClearUndo()
			if language ~= saved.uiLanguage and Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit("LANGUAGE_CHANGED")
			end
			if not ok then
				error(err, 0)
			end
		end)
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

	local function FindById(id)
		local lists = Model.GetLists()
		for i = 1, #lists do
			if lists[i].id == id then
				return lists[i]
			end
		end
		return nil
	end

	local function Doc(lists)
		return '{"format":"agio-lists","version":1,"lists":[' .. lists .. ']}'
	end

	-- A ready-made list as agioah.com copies it: the names in both languages, one group with its names.
	local RAID = '{"name":"Consumibles de raid","names":{"es":"Consumibles de raid","en":"Raid consumables"},' ..
		'"items":[{"id":2592}],"groups":[{"name":"Lino","names":{"es":"Lino","en":"Linen"},"items":[{"id":14047}],"groups":[]}]}'

	local function ImportRaid()
		local plan, reason = Transfer.Plan(Doc(RAID), nil)
		AssertEq(reason, nil, "the ready-made text is read")
		local result = Transfer.Apply(plan, "import", {})
		AssertEq(result.lists, 1, "one list imported")
		return result.created[1]
	end

	Test("Names: the prebuilt list is created with both names and follows the language at once, back and forth", function()
		Reset()
		Prebuilt.ApplySelection(Agio.db, { raid_consumes = true })
		local list = FindById("preset:raid_consumes")
		AssertTrue(list ~= nil, "the prebuilt list exists")
		AssertEq(list.names.es, "Consumibles de raid", "Spanish name stored")
		AssertEq(list.names.en, "Raid consumables", "English name stored")
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(list), "Raid consumables", "English label")
		end)
		WithLanguage("es", function()
			AssertEq(Model.LabelOf(list), "Consumibles de raid", "Spanish label back")
		end)
	end)

	Test("Names: a prebuilt list stored before has no names and keeps its plain name (no migration)", function()
		Reset()
		Agio.db.shoppingLists = { { id = "preset:raid_consumes", name = "Consumibles de raid", items = {}, groups = {} } }
		Agio.db.shoppingListPresets = { enabled = { raid_consumes = true }, deletedPresets = {}, deletedItems = {} }
		local list = FindById("preset:raid_consumes")
		AssertEq(list.names, nil, "no names added to the stored list")
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(list), "Consumibles de raid", "the plain name stays")
		end)
	end)

	Test("Names: a player's list is never translated, even when it is called like a ready-made one", function()
		Reset()
		local potions = Model.CreateList("Pociones")
		local raid = Model.CreateList("Consumibles de raid", { strict = true })
		AssertEq(potions.names, nil, "a player's list has no names")
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(potions), "Pociones", "Pociones stays in English")
			AssertEq(Model.LabelOf(raid), "Consumibles de raid", "the player's raid name stays")
		end)
	end)

	Test("Names: import reads names of a list and of a group, and LabelOf follows the language", function()
		Reset()
		local list = ImportRaid()
		AssertEq(list.names.en, "Raid consumables", "list names kept")
		AssertEq(list.groups[1].names.en, "Linen", "group names kept")
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(list), "Raid consumables", "list label")
			AssertEq(Model.LabelOf(list.groups[1]), "Linen", "group label")
		end)
		WithLanguage("es", function()
			AssertEq(Model.LabelOf(list.groups[1]), "Lino", "group label in Spanish")
		end)
	end)

	Test("Names: a broken names pair is ignored without an error, and a long one is cut to 30 characters", function()
		Reset()
		local broken = {
			'"names":{"es":"Solo"}',
			'"names":{"es":"","en":"Empty"}',
			'"names":"Texto"',
			'"names":{"es":3,"en":"Tres"}',
			'"names":{"es":"Favoritos","en":"Other"}',
			'"names":null',
			'"names":[]',
		}
		for i = 1, #broken do
			local text = Doc('{"name":"Telas",' .. broken[i] .. ',"items":[],"groups":[]}')
			local plan, reason = Transfer.Plan(text, nil)
			AssertEq(reason, nil, "no error for " .. broken[i])
			AssertEq(plan.lists[1].names, nil, "ignored: " .. broken[i])
		end
		local long = string.rep("a", 40)
		local plan = Transfer.Plan(Doc('{"name":"Telas","names":{"es":"' .. long .. '","en":"Ok"},"items":[],"groups":[]}'), nil)
		AssertEq(#plan.lists[1].names.es, 30, "a long Spanish name is cut to 30")
	end)

	Test("Names: a repeated name takes the same suffix in both languages", function()
		Reset()
		Model.CreateList("Pociones", { strict = true })
		local text = Doc('{"name":"Pociones","names":{"es":"Pociones","en":"Potions"},"items":[],"groups":[]}')
		local first = Transfer.Apply((Transfer.Plan(text, nil)), "import", {}).created[1]
		AssertEq(first.name, "Pociones (2)", "plain name takes (2)")
		AssertEq(first.names.es, "Pociones (2)", "Spanish name takes (2)")
		AssertEq(first.names.en, "Potions (2)", "English name takes (2)")
		local second = Transfer.Apply((Transfer.Plan(text, nil)), "import", {}).created[1]
		AssertEq(second.names.en, "Potions (3)", "the next repeat takes (3) in English too")
	end)

	Test("Names: a name taken only in English still moves the suffix of both languages", function()
		Reset()
		Model.CreateList("Potions", { strict = true })
		local text = Doc('{"name":"Pociones","names":{"es":"Pociones","en":"Potions"},"items":[],"groups":[]}')
		local list = Transfer.Apply((Transfer.Plan(text, nil)), "import", {}).created[1]
		AssertEq(list.name, "Pociones (2)", "the plain name moves")
		AssertEq(list.names.en, "Potions (2)", "the English name moves with it")
	end)

	Test("Names: a rename clears the names, and the new name shows in both languages", function()
		Reset()
		local list = ImportRaid()
		local ok = Model.RenameNode(list, "Mis pociones")
		AssertTrue(ok, "renamed")
		AssertEq(list.names, nil, "the names are cleared")
		WithLanguage("en", function()
			AssertEq(Model.LabelOf(list), "Mis pociones", "the player's name in English")
		end)
	end)

	Test("Names: uniqueness holds in both languages for create, rename and groups", function()
		Reset()
		Prebuilt.ApplySelection(Agio.db, { raid_consumes = true })
		local list, why = Model.CreateList("Raid consumables", { strict = true })
		AssertEq(list, nil, "a strict create refuses the English label")
		AssertEq(why, "duplicate", "duplicate reason")
		local other = Model.CreateList("Raid consumables")
		AssertEq(other.name, "Raid consumables 2", "a free create takes the suffix")
		local mine = Model.CreateList("Mis cosas")
		local renamed, why2 = Model.RenameNode(mine, "Consumibles de raid")
		AssertEq(renamed, false, "rename to the Spanish label is refused")
		AssertEq(why2, "duplicate", "rename duplicate reason")
		local parent = ImportRaid()
		local group, why3 = Model.CreateGroup(parent, "Linen", { strict = true })
		AssertEq(group, nil, "a group refuses the English name of a sibling")
		AssertEq(why3, "duplicate", "group duplicate reason")
	end)

	Test("Names: an edit keeps the names when the name is the label shown, and clears them when it changed", function()
		Reset()
		local list = ImportRaid()
		local labels = Transfer.ShownLabels(list)
		-- Kept: the same name as the one shown (Spanish), the group keeps its names too.
		local keep = Transfer.Plan(Doc('{"name":"Consumibles de raid","items":[],"groups":[{"name":"Lino","items":[],"groups":[]}]}'), nil)
		local ok, why = Transfer.ApplyEdit(Transfer.ConfirmEdit(keep), list, { label = "edit", active = list.id, labels = labels })
		AssertTrue(ok ~= nil, "the edit applies: " .. tostring(why))
		AssertEq(list.names.en, "Raid consumables", "the list keeps its names")
		AssertEq(list.groups[1].names.en, "Linen", "the group keeps its names")
		-- Changed: a new name clears the names of the list and of a renamed group.
		local labels2 = Transfer.ShownLabels(list)
		local changed = Transfer.Plan(Doc('{"name":"Pociones","items":[],"groups":[{"name":"Hilo","items":[],"groups":[]}]}'), nil)
		local ok2 = Transfer.ApplyEdit(Transfer.ConfirmEdit(changed), list, { label = "edit", active = list.id, labels = labels2 })
		AssertTrue(ok2 ~= nil, "the second edit applies")
		AssertEq(list.name, "Pociones", "the plain name is the text's name")
		AssertEq(list.names, nil, "the list names are cleared")
		AssertEq(list.groups[1].names, nil, "the new group has no names")
	end)

	Test("Names: an edit that keeps the list name but changes a group clears only that group's names", function()
		Reset()
		local list = ImportRaid()
		local labels = Transfer.ShownLabels(list)
		local text = Doc('{"name":"Consumibles de raid","items":[],"groups":[{"name":"Hilo","items":[],"groups":[]}]}')
		local ok = Transfer.ApplyEdit(Transfer.ConfirmEdit((Transfer.Plan(text, nil))), list, { label = "edit", active = list.id, labels = labels })
		AssertTrue(ok ~= nil, "applies")
		AssertEq(list.names.en, "Raid consumables", "the list keeps its names")
		AssertEq(list.groups[1].names, nil, "the renamed group has no names")
	end)

	Test("Names: an edit checks the uniqueness of the names it keeps and refuses a clash in English", function()
		Reset()
		Prebuilt.ApplySelection(Agio.db, { raid_consumes = true })
		local preset = FindById("preset:raid_consumes")
		local mine = Model.CreateList("Mis cosas")
		local labels = Transfer.ShownLabels(mine)
		local clash = Transfer.Plan(Doc('{"name":"Raid consumables","items":[],"groups":[]}'), nil)
		local ok, why = Transfer.CheckEdit(clash, mine, labels)
		AssertEq(ok, false, "an English name of another list is refused")
		AssertEq(why, "duplicate_name", "duplicate reason")
		local own = Transfer.ShownLabels(preset)
		local same = Transfer.Plan(Doc('{"name":"Consumibles de raid","items":[],"groups":[]}'), nil)
		AssertTrue(Transfer.CheckEdit(same, preset, own), "the list keeps its own names without a clash")
	end)

	Test("Names: export writes the label shown now and never a names field", function()
		Reset()
		local list = ImportRaid()
		local doc = Agio.Json.Decode((Transfer.Export(NameOf, list)))
		AssertEq(doc.lists[1].names, nil, "no names at list level")
		AssertEq(doc.lists[1].groups[1].names, nil, "no names at group level")
		AssertEq(doc.lists[1].name, "Consumibles de raid", "the Spanish label")
		WithLanguage("en", function()
			local en = Agio.Json.Decode((Transfer.Export(NameOf, list)))
			AssertEq(en.lists[1].name, "Raid consumables", "the English label in English")
			AssertEq(en.lists[1].groups[1].name, "Linen", "the group's English label")
			AssertEq(en.lists[1].names, nil, "still no names")
		end)
	end)

	Test("Names: a player's list stays as written in an export in both languages", function()
		Reset()
		local potions = Model.CreateList("Pociones")
		WithLanguage("en", function()
			local doc = Agio.Json.Decode((Transfer.Export(NameOf, potions)))
			AssertEq(doc.lists[1].name, "Pociones", "the player's name is exported")
		end)
	end)

	Test("Names: undo keeps the names of a list renamed in between", function()
		Reset()
		local list = ImportRaid()
		Transfer.Record("rename", list.id)
		Model.RenameNode(list, "Pociones")
		AssertEq(list.names, nil, "renamed")
		local ok = Transfer.Undo()
		AssertTrue(ok, "undo runs")
		local back = FindById(list.id)
		AssertEq(back.names.en, "Raid consumables", "the names come back with the list")
		AssertEq(back.groups[1].names.en, "Linen", "and its group's names")
	end)

	Test("Names: an open window shows the new language at once, and the label of its title", function()
		Reset()
		if not Quick then
			return
		end
		Prebuilt.ApplySelection(Agio.db, { raid_consumes = true })
		local w = Quick.WindowForTests()
		if not w then
			return
		end
		w.frame:Show()
		Quick.SetActiveList("preset:raid_consumes")
		AssertEq(w.listName:GetText(), "Consumibles de raid", "the title in Spanish")
		Agio.Config.Set("uiLanguage", "en")
		AssertEq(w.listName:GetText(), "Raid consumables", "the title changes at once")
		Agio.Config.Set("uiLanguage", "es")
		AssertEq(w.listName:GetText(), "Consumibles de raid", "and back")
		w.frame:Hide()
	end)
end
