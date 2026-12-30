-- Offline tests of the Ready-made lists section of the configuration's Auction House page (#260, Agio/UI/Config/ConfigAH.lua,
-- docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Auction House page"): the rows and their state, Import, Import missing, Reset with
-- its confirmation, what is never touched, Save, Cancel and the two resets, the toasts, the windows that follow, both languages.
-- The functions of Agio.PrebuiltLists behind it are tested in tests/prebuilt_lists.lua.
-- Loaded by tests/run.lua with (Test, AssertEq, AssertTrue).
return function(RunTest, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local Prebuilt = Agio.PrebuiltLists
	local Quick = Agio.UI and Agio.UI.QuickBuyList
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	local STATE = { "shoppingLists", "shoppingListPresets", "windowLayout", "uiLanguage", "safeBuyMaxPctMarket" }
	local ORIGINAL = { 13443, 6149, 20747, 9179, 13931, 3928, 14530 }
	local toasts = {}

	local function CT(key, ...)
		return Agio.UI.ConfigText(key, ...)
	end

	local function LoadFresh(path)
		local chunk, err = loadfile(path)
		assert(chunk, "cannot load " .. path .. ": " .. tostring(err))
		return chunk()
	end

	-- Runs fn(cfg) with the settings open on the Auction House page, in Spanish, over a store where the healer list is there (one
	-- item removed, one added, one group), the tank list was deleted and the others were never imported. Everything the test
	-- writes is given back, whatever its result.
	local function Test(name, fn)
		RunTest(name, function()
			if not Agio.db then Agio.Config.Init() end
			local saved = {}
			for _, key in ipairs(STATE) do saved[key] = Agio.db[key] end
			local realNotify = Agio.Kit.Notify
			toasts = {}
			local ok, err = pcall(function()
				Agio.db.shoppingLists = {}
				Agio.db.shoppingListPresets = nil
				Agio.db.uiLanguage = "es"
				Agio.db.windowLayout = {}
				Transfer.ClearUndo()
				Model.AddItem(Model.FavoriteList(), 2589)
				local own = Model.CreateList("Mis pociones")
				Model.AddItem(own, 929)
				Prebuilt.ApplySelection(Agio.db, { dungeon_healer = true, dungeon_tank = true })
				local healer = Prebuilt.FindList(Agio.db, "dungeon_healer")
				Model.RemoveItemEverywhere(healer, 6149)
				Model.AddItem(healer, 2592)
				Model.AddItem(Model.CreateGroup(healer, "Extra"), 4306)
				Model.DeleteNode(Prebuilt.FindList(Agio.db, "dungeon_tank"))

				for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail", "ConfigUI", "ConfigData", "ConfigGame", "ConfigAbout" }) do
					LoadFresh("Agio/UI/Config/" .. file .. ".lua")
				end
				LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
				LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
				LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
				LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
				LoadFresh("Agio/UI/ConfigWindow.lua")
				Stub.InstallClient()
				Stub.Reset()
				Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
				Agio.UI.OpenConfig("test")
				AssertTrue(Agio.UI.ConfigWindow.SelectPage("ah"), "the Auction House page is shown")
				fn(Stub.FindFrame("AgioConfigFrame"))
				Agio.UI.ToggleConfig("test")
			end)
			Agio.Kit.Notify = realNotify
			Stub.RestoreGlobals()
			Stub.Reset()
			for _, key in ipairs(STATE) do Agio.db[key] = saved[key] end
			Transfer.ClearUndo()
			Agio.Events.Emit("LANGUAGE_CHANGED")
			if not ok then error(err, 0) end
		end)
	end

	-- The row on screen whose name is `label`: { hint, button, text }; nil when there is none.
	local function Row(cfg, label)
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w.__text == label and w.__type == "FontString" and Stub.ShownUnder(w, cfg) then
				local row, hint, button = w.__parent, nil, nil
				for _, child in ipairs(row.__children) do
					if child.__type == "Button" then
						button = child
					elseif child.__type == "FontString" and child ~= w then
						hint = child
					end
				end
				if button then
					return { hint = hint and hint.__text, button = button, text = button._label:GetText() }
				end
			end
		end
		return nil
	end

	local function NameOf(key)
		return Agio.Strings.T("welcome", Prebuilt.ByKey(key).nameKey)
	end

	local function ConfirmButton(cfg)
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._agioConfirmOk and Stub.ShownUnder(w, cfg) then return w end
		end
		return nil
	end

	-- The visible button with that text: the last one built (the confirmation's Cancel comes before the footer's).
	local function Buttons(cfg, text)
		local hits = {}
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w.__type == "Button" and w._label and w._label:GetText() == text and Stub.ShownUnder(w, cfg) then
				hits[#hits + 1] = w
			end
		end
		return hits
	end

	local function ItemsOf(node)
		local ids = {}
		for i, rec in ipairs(node.items) do ids[i] = rec.id end
		return table.concat(ids, ",")
	end

	-- Favorites, the player's own list and, with `healer`, the changed ready-made list: one text to compare.
	local function Untouched(healer)
		local lists = Agio.db.shoppingLists
		local out = { lists[1].id .. "=" .. ItemsOf(lists[1]), lists[2].name .. "=" .. ItemsOf(lists[2]) }
		if healer then
			local list = Prebuilt.FindList(Agio.db, "dungeon_healer")
			out[#out + 1] = ItemsOf(list) .. "/" .. #list.groups
		end
		return table.concat(out, ";")
	end

	Test("Ready-made lists: one row per list with its state and its button, and the row that imports what is missing", function(cfg)
		for _, preset in ipairs(Prebuilt.Catalog()) do
			local row = Row(cfg, NameOf(preset.key))
			AssertTrue(row ~= nil, "a row for " .. preset.key)
			local there = preset.key == "dungeon_healer"
			AssertEq(row.hint, there and "En tus listas de compra." or "No está en tus listas de compra.", "the state of " .. preset.key)
			AssertEq(row.text, there and "Restablecer" or "Importar", "the button of " .. preset.key)
		end
		local all = Row(cfg, "Todas las listas prehechas")
		AssertEq(all.text, "Importar las que faltan", "the button that imports every missing list")
		AssertTrue(all.hint:find("no esperan a Guardar y Cancelar no los deshace", 1, true) ~= nil, "the help line says it is not part of Save and Cancel")
		AssertEq(all.button:GetAlpha(), 1, "it is lit while a list is missing")
	end)

	Test("Ready-made lists: Import brings a deleted list back, complete, at once and with one toast; Cancel keeps it", function(cfg)
		local before = Untouched(true)
		local events = 0
		Agio.Events.On("AH_LISTS_CHANGED", function() events = events + 1 end)
		Row(cfg, NameOf("dungeon_tank")).button:Click()
		local tank = Prebuilt.FindList(Agio.db, "dungeon_tank")
		AssertTrue(tank ~= nil, "the deleted list is back")
		AssertEq(#tank.items, #Prebuilt.ByKey("dungeon_tank").items, "with every item")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].text, "Lista importada: Mazmorra: tanque", "the toast names the list")
		AssertEq(toasts[1].kind, "success", "as a success")
		AssertEq(events, 1, "the open windows are told once")
		AssertEq(ConfirmButton(cfg), nil, "an import asks nothing")
		local row = Row(cfg, NameOf("dungeon_tank"))
		AssertEq(row.text, "Restablecer", "the row now resets")
		AssertEq(row.hint, "En tus listas de compra.", "and says the list is there")
		local cancels = Buttons(cfg, "Cancelar")
		cancels[#cancels]:Click()
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "Cancel does not undo it")
		AssertEq(Untouched(true), before, "Favorites, the player's list and the other ready-made list are the same")
	end)

	Test("Ready-made lists: Import missing imports only the missing lists, then it dims and says that none is missing", function(cfg)
		local before = Untouched(true)
		Row(cfg, "Todas las listas prehechas").button:Click()
		AssertEq(#Prebuilt.MissingKeys(Agio.db), 0, "no list is missing")
		AssertEq(Untouched(true), before, "the lists that were there are the same, the changed ready-made one too")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].text, "Listas prehechas importadas: 5", "with how many were imported")
		local all = Row(cfg, "Todas las listas prehechas")
		AssertEq(all.button:GetAlpha(), 0.45, "the button is dimmed")
		AssertEq(Row(cfg, NameOf("raid_consumes")).text, "Restablecer", "every row follows")
		all.button:Click()
		AssertEq(#toasts, 2, "a click with nothing to import answers once")
		AssertEq(toasts[2].text, "Ya tienes todas las listas prehechas.", "and says why")
		AssertEq(#Agio.db.shoppingLists, 8, "and adds no list")
	end)

	Test("Ready-made lists: Reset asks first and says what is lost; its Cancel changes nothing", function(cfg)
		local before = Untouched(true)
		Row(cfg, NameOf("dungeon_healer")).button:Click()
		AssertTrue(ConfirmButton(cfg) ~= nil, "it asks before anything")
		AssertEq(Untouched(true), before, "nothing changed yet")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue(texts["La lista Mazmorra: sanador vuelve a sus objetos originales. Se pierden los objetos que añadiste o cambiaste en esta lista, y sus grupos. No se puede deshacer."] ~= nil,
			"the message names the list and what is lost")
		-- The first visible Cancel belongs to the confirmation, the last one to the footer.
		Buttons(cfg, "Cancelar")[1]:Click()
		AssertEq(ConfirmButton(cfg), nil, "the question closes")
		AssertEq(Untouched(true), before, "the list keeps the player's changes")
		AssertEq(#toasts, 0, "no toast for a cancelled reset")
	end)

	Test("Ready-made lists: a confirmed Reset puts the original items back and keeps the name, the place and the other lists", function(cfg)
		local others = Untouched(false)
		local list = Prebuilt.FindList(Agio.db, "dungeon_healer")
		Model.RenameNode(list, "Mi sanador")
		Agio.Events.Emit("AH_LISTS_CHANGED")
		local row = Row(cfg, "Mi sanador")
		AssertTrue(row ~= nil, "the row shows the name the player gave the list")
		row.button:Click()
		ConfirmButton(cfg):Click()
		AssertEq(ItemsOf(list), table.concat(ORIGINAL, ","), "the original items, in their order")
		AssertEq(#list.groups, 0, "the player's group is gone")
		AssertEq(Agio.db.shoppingLists[3], list, "the list keeps its place")
		AssertEq(Model.LabelOf(list), "Mi sanador", "and its name")
		AssertEq(Untouched(false), others, "Favorites and the player's list are the same")
		AssertEq(Prebuilt.FindList(Agio.db, "dungeon_tank"), nil, "a deleted list does not come back with it")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].text, "Lista restablecida: Mi sanador", "that names the list")
		local cancels = Buttons(cfg, "Cancelar")
		cancels[#cancels]:Click()
		AssertEq(ItemsOf(list), table.concat(ORIGINAL, ","), "Cancel does not undo it")
	end)

	Test("Ready-made lists: Reset this page and Reset all settings never touch the lists", function(cfg)
		-- The section must be on the page, or this would only prove that nothing is there to reset.
		AssertTrue(Row(cfg, NameOf("dungeon_healer")) ~= nil, "the section is on the page")
		local before = Untouched(true)
		Agio.Config.Set("safeBuyMaxPctMarket", 200)
		Buttons(cfg, CT("cfg_reset_page"))[1]:Click()
		ConfirmButton(cfg):Click()
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 120, "the page reset ran")
		AssertEq(Untouched(true), before, "the page reset leaves the lists alone")
		AssertEq(#Prebuilt.MissingKeys(Agio.db), 5, "and imports none")

		Agio.Config.Set("safeBuyMaxPctMarket", 200)
		Agio.UI.ConfigWindow.SelectPage("about")
		local resets = Buttons(cfg, CT("cfg_reset"))
		resets[#resets]:Click()
		ConfirmButton(cfg):Click()
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 120, "the reset of every setting ran")
		AssertEq(Untouched(true), before, "the reset of every setting leaves the lists alone")
		AssertEq(#Prebuilt.MissingKeys(Agio.db), 5, "and imports none")
	end)

	Test("Ready-made lists: a list deleted in the lists window turns its row to Import, and an open lists window follows a reset", function(cfg)
		local w = Quick.WindowForTests()
		w.frame:Show()
		Quick.SetActiveList("preset:dungeon_healer")
		-- The count over the rows (the window draws only the rows that fit); it is read without asking for a render.
		local function Counted()
			return tonumber(tostring(w.countLabel:GetText()):match("%d+"))
		end
		AssertEq(Counted(), 8, "the lists window counts the changed list (6 original, 1 added, 1 in the group)")
		Row(cfg, NameOf("dungeon_healer")).button:Click()
		ConfirmButton(cfg):Click()
		AssertEq(Counted(), #ORIGINAL, "it shows the original items at once")
		w.frame:Hide()

		Model.DeleteNode(Prebuilt.FindList(Agio.db, "dungeon_healer"))
		Agio.Events.Emit("AH_LISTS_CHANGED")
		local row = Row(cfg, NameOf("dungeon_healer"))
		AssertEq(row.text, "Importar", "the row imports again")
		AssertEq(row.hint, "No está en tus listas de compra.", "and says that the list is missing")
	end)

	Test("Ready-made lists: every text of the section follows the language, and an import in English says so in English", function(cfg)
		Agio.Config.Set("uiLanguage", "en")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue((texts["Ready-made lists"] or texts[Agio.Theme.Text.Upper("Ready-made lists")]) ~= nil, "the section title")
		local all = Row(cfg, "All ready-made lists")
		AssertEq(all.text, "Import missing", "the button for every list")
		AssertTrue(all.hint:find("they do not wait for Save, and Cancel does not undo them", 1, true) ~= nil, "the help line")
		local tank = Row(cfg, "Dungeon: tank")
		AssertEq(tank.text, "Import", "the import button")
		AssertEq(tank.hint, "Not in your shopping lists.", "the missing state")
		local healer = Row(cfg, "Dungeon: healer")
		AssertEq(healer.text, "Reset", "the reset button")
		AssertEq(healer.hint, "In your shopping lists.", "the present state")
		tank.button:Click()
		AssertEq(toasts[#toasts].text, "List imported: Dungeon: tank", "the toast")
		healer.button:Click()
		AssertTrue(Stub.VisibleTexts(cfg)["The list Dungeon: healer goes back to its original items. The items you added or changed in this list are lost, and so are its groups. This cannot be undone."] ~= nil,
			"the confirmation")
	end)

	Test("Ready-made lists: without Agio_AH the page has no such section", function(cfg)
		AssertTrue(Row(cfg, "Todas las listas prehechas") ~= nil, "the section is there while the module runs")
		local realHas = Agio.Modules.Has
		Agio.Modules.Has = function(key)
			if key == "ah" then return false end
			return realHas(key)
		end
		local sections = {}
		local ok, err = pcall(function()
			local pages = Agio.UI.ConfigPages.AH.Create({ CT = CT, configControlSyncers = {}, offerColSyncers = {} }).pages
			local builder = setmetatable({ Section = function(title) sections[#sections + 1] = title end }, {
				__index = function() return function() end end,
			})
			pages.ah(builder, nil)
		end)
		Agio.Modules.Has = realHas
		if not ok then error(err, 0) end
		AssertEq(table.concat(sections, ","), "Comprar,RESTABLECER,Vender", "only the sections that do not need the module")
	end)

	Test("Ready-made lists: the search finds the rows, and in the results they work and follow the lists too", function(cfg)
		local content = Agio.UI.ConfigWindow.GetFrame().content
		content._searchBox:SetText("mazmorra")
		local onText = content._searchBox:GetScript("OnTextChanged")
		if onText then onText(content._searchBox, true) end
		AssertTrue(#content:GetSearchResults() > 0, "the search finds the lists")
		content._seeAll:Click()
		AssertEq(content:GetPageKey(), "__search", "the results are on screen")
		local row = Row(cfg, NameOf("dungeon_tank"))
		AssertEq(row.text, "Importar", "the row of the deleted list is a result")
		row.button:Click()
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "its button imports")
		AssertEq(Row(cfg, NameOf("dungeon_tank")).text, "Restablecer", "and the result follows at once")
	end)

	Test("Settings confirmation: the box grows with a message that needs more lines, and is the usual size again for a short one", function(cfg)
		local ok = nil
		local textHeight = 14
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._agioConfirmOk then ok = w end
			if w.__type == "FontString" then w.GetStringHeight = function() return textHeight end end
		end
		local box = ok.__parent.__parent
		Row(cfg, NameOf("dungeon_healer")).button:Click()
		AssertEq(box:GetHeight(), 128, "one line fits the usual box")
		Buttons(cfg, "Cancelar")[1]:Click()
		textHeight = 100
		Row(cfg, NameOf("dungeon_healer")).button:Click()
		local tall = box:GetHeight()
		AssertTrue(tall >= 128 + 100 - 64, "a tall message makes the box taller: " .. tostring(tall))
		Buttons(cfg, "Cancelar")[1]:Click()
		textHeight = 14
		Row(cfg, NameOf("dungeon_healer")).button:Click()
		AssertEq(box:GetHeight(), 128, "and the next short one has the usual box")
	end)
end
