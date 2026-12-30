-- Offline tests of the Ready-made lists section of the configuration's Auction House page (#260, Agio/UI/Config/ConfigAH.lua,
-- docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Auction House page"): its place and its cards, the ticks, Load selected (import,
-- reset with one question, both), what is never touched, Save, Cancel and the two resets, the toast, the windows that follow, the
-- layout, the search and both languages.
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

	-- The control on screen with that mark: a list key (its card or its chip) or "load" (the button).
	local function Control(cfg, mark)
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._readyLists == mark and Stub.ShownUnder(w, cfg) then return w end
		end
		return nil
	end

	local function Ticked(cfg)
		local keys = {}
		for _, preset in ipairs(Prebuilt.Catalog()) do
			local c = Control(cfg, preset.key)
			if c._active == true or (c.check and c.check.mark:IsShown()) then keys[#keys + 1] = preset.key end
		end
		return table.concat(keys, ",")
	end

	local function Tick(cfg, ...)
		for _, key in ipairs({ ... }) do Control(cfg, key):Click() end
	end

	-- The ready-made lists the player does not have, in catalogue order.
	local function Missing(store)
		local keys = {}
		for _, preset in ipairs(Prebuilt.Catalog()) do
			if not Prebuilt.IsPresent(store, preset.key) then keys[#keys + 1] = preset.key end
		end
		return keys
	end

	local function Load(cfg)
		Control(cfg, "load"):Click()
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

	Test("Ready-made lists: the last section of the page, with the two cards of the Welcome, nothing ticked and the button off", function(cfg)
		local order, seen = {}, {}
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w.__type == "FontString" and Stub.ShownUnder(w, cfg) then
				for _, key in ipairs({ "cfg_sec_ah_buy", "cfg_sec_ah_sell", "cfg_cols_label_offers", "cfg_sec_ah_lists" }) do
					if not seen[key] and (w.__text == CT(key) or w.__text == Agio.Theme.Text.Upper(CT(key))) then
						seen[key] = true
						order[#order + 1] = key
					end
				end
			end
		end
		AssertEq(order[#order], "cfg_sec_ah_lists", "the section is after " .. table.concat(order, ", "))
		AssertTrue(#order >= 3, "the other sections are there")
		local raid = Control(cfg, "raid_consumes")
		AssertEq(raid.title:GetText(), "Consumibles de raid (23)", "the card of the single list, with how many items it has")
		AssertEq(raid.body:GetText(), "Frascos, elixires, pociones, comida y piedras de afilar.", "and its description")
		AssertTrue(raid.badge ~= nil and raid.badge.text:GetText() == "Recomendado", "Recommended badge is shown")
		local itemsPanel = Control(cfg, "items")
		AssertTrue(itemsPanel ~= nil, "the items panel is shown")
		AssertTrue(itemsPanel:GetAlpha() < 1, "dimmed while the focused list is not ticked")
		local chips = {}
		for _, preset in ipairs(Prebuilt.Catalog()) do
			if preset.card == "dungeon" then chips[#chips + 1] = Control(cfg, preset.key):GetText() end
		end
		AssertEq(table.concat(chips, ","), "Sanador,Tanque,DPS mágico,DPS a distancia,DPS cuerpo a cuerpo", "one chip per role")
		local dungeon = Control(cfg, "dungeon_tank").__parent
		AssertEq(dungeon.title:GetText(), "Mazmorras baratas", "on the card of the dungeon lists")
		AssertEq(dungeon.body:GetText(), "Consumibles baratos para mazmorras, una lista por rol.", "with its description")
		AssertEq(Ticked(cfg), "", "nothing is ticked, also for the list that is there")
		AssertEq(Control(cfg, "load"):GetText(), "Cargar elegidas", "the button")
		AssertEq(Control(cfg, "load"):IsEnabled(), false, "is off while nothing is ticked")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue(texts["Listas elegidas: 0"] ~= nil, "the dungeon counter is shown")
		AssertTrue(texts["Elige uno o varios roles."] ~= nil, "the dungeon role hint is shown")
		AssertTrue(texts["Hay más listas en agioah.com."] ~= nil, "the agioah.com line is shown")
		AssertTrue(texts["Las que ya tienes vuelven a sus objetos originales. No toca Favoritos ni tus listas."] ~= nil, "the help line")
	end)

	Test("Ready-made lists: a click ticks a card or a chip and a second one unticks it; the button follows", function(cfg)
		Tick(cfg, "raid_consumes", "dungeon_tank", "dungeon_melee")
		AssertEq(Ticked(cfg), "raid_consumes,dungeon_tank,dungeon_melee", "three ticked")
		AssertEq(Control(cfg, "load"):IsEnabled(), true, "the button is on")
		Tick(cfg, "raid_consumes", "dungeon_melee")
		AssertEq(Ticked(cfg), "dungeon_tank", "one left")
		AssertEq(Control(cfg, "load"):IsEnabled(), true, "the button is still on")
		Tick(cfg, "dungeon_tank")
		AssertEq(Control(cfg, "load"):IsEnabled(), false, "and off again with none")
		AssertEq(#toasts, 0, "a tick says nothing")
		AssertEq(#Missing(Agio.db), 5, "and loads nothing")
	end)

	Test("Ready-made lists: missing lists are imported complete, at once, with one toast; Cancel does not undo it", function(cfg)
		local before = Untouched(true)
		local events = 0
		Agio.Events.On("AH_LISTS_CHANGED", function() events = events + 1 end)
		Tick(cfg, "raid_consumes", "dungeon_tank")
		Load(cfg)
		AssertEq(ConfirmButton(cfg), nil, "an import asks nothing")
		local tank = Prebuilt.FindList(Agio.db, "dungeon_tank")
		AssertTrue(tank ~= nil, "the deleted list is back")
		AssertEq(#tank.items, #Prebuilt.ByKey("dungeon_tank").items, "with every item")
		AssertEq(#Prebuilt.FindList(Agio.db, "raid_consumes").items, 23, "and so is the one never imported")
		AssertEq(table.concat(Missing(Agio.db), ","), "dungeon_caster,dungeon_ranged,dungeon_melee", "the lists not ticked stay out")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 2", "with how many were loaded")
		AssertEq(toasts[1].kind, "success", "as a success")
		AssertEq(events, 1, "the open windows are told once")
		AssertEq(Ticked(cfg), "", "the ticks are cleared")
		AssertEq(Control(cfg, "load"):IsEnabled(), false, "and the button is off")
		local cancels = Buttons(cfg, "Cancelar")
		cancels[#cancels]:Click()
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "Cancel does not undo it")
		AssertEq(Untouched(true), before, "Favorites, the player's list and the other ready-made list are the same")
	end)

	Test("Ready-made lists: untouched lists (even renamed) load at once with no question and count in the toast", function(cfg)
		Prebuilt.Import(Agio.db, { "raid_consumes" })
		Model.RenameNode(Prebuilt.FindList(Agio.db, "raid_consumes"), "Mi raid")
		Tick(cfg, "raid_consumes", "dungeon_tank")
		Load(cfg)
		AssertEq(ConfirmButton(cfg), nil, "an untouched list asks nothing, even when renamed")
		AssertEq(Model.LabelOf(Prebuilt.FindList(Agio.db, "raid_consumes")), "Mi raid", "the custom name is kept")
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "the missing list is imported")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 2", "both the untouched list and the imported list are counted")
		AssertEq(Ticked(cfg), "", "the ticks are cleared")
	end)

	Test("Ready-made lists: one question names only the changed lists, not untouched ones; an untouched list changed meanwhile is kept", function(cfg)
		Prebuilt.Import(Agio.db, { "raid_consumes", "dungeon_caster" })
		Model.RenameNode(Prebuilt.FindList(Agio.db, "dungeon_healer"), "Mi sanador")
		Tick(cfg, "raid_consumes", "dungeon_caster", "dungeon_healer", "dungeon_tank")
		Load(cfg)
		AssertTrue(ConfirmButton(cfg) ~= nil, "it asks because healer changed")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue(texts["Se perderán los cambios que hiciste en: Mi sanador. Eso incluye los objetos que añadiste y los grupos. No se puede deshacer."] ~= nil,
			"the question names only the changed list, not untouched raid/caster or missing tank")
		-- While the question is open, the untouched caster list gets an extra item from the player.
		local caster = Prebuilt.FindList(Agio.db, "dungeon_caster")
		Model.AddItem(caster, 2592)
		local kept = ItemsOf(caster)
		ConfirmButton(cfg):Click()
		AssertEq(ItemsOf(caster), kept, "caster changed while the question was open and was not named, so it is kept")
		AssertEq(ItemsOf(Prebuilt.FindList(Agio.db, "dungeon_healer")), table.concat(ORIGINAL, ","), "healer is reset")
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "missing tank is imported")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 3", "raid (untouched) + healer (reset) + tank (imported)")
	end)

	Test("Ready-made lists: WouldLoseChanges detects order, extra item fields and empty groups, and ignores rename", function(cfg)
		Prebuilt.Import(Agio.db, { "raid_consumes" })
		local raid = Prebuilt.FindList(Agio.db, "raid_consumes")
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), false, "fresh import has no changes")
		Model.RenameNode(raid, "Raid renombrada")
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), false, "renaming alone is not a loss")
		-- Reorder first two items.
		raid.items[1], raid.items[2] = raid.items[2], raid.items[1]
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), true, "different order is a loss")
		raid.items[1], raid.items[2] = raid.items[2], raid.items[1]
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), false, "restored order is clean again")
		-- Extra field on an item.
		raid.items[1].note = "keep"
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), true, "extra item field is a loss")
		raid.items[1].note = nil
		-- Empty group.
		raid.groups = { { name = "G", items = {} } }
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), true, "any group (even empty) is a loss")
		raid.groups = {}
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "raid_consumes"), false, "clean again")
		AssertEq(Prebuilt.WouldLoseChanges(Agio.db, "dungeon_tank"), false, "missing list cannot lose changes")
	end)

	Test("Ready-made lists: one question names every list that is there; its Cancel imports nothing and keeps the ticks", function(cfg)
		Prebuilt.Import(Agio.db, { "raid_consumes" })
		Model.RenameNode(Prebuilt.FindList(Agio.db, "dungeon_healer"), "Mi sanador")
		local before = Untouched(true)
		Tick(cfg, "raid_consumes", "dungeon_healer", "dungeon_tank")
		Load(cfg)
		AssertTrue(ConfirmButton(cfg) ~= nil, "it asks before anything")
		AssertEq(ConfirmButton(cfg):GetText(), "Cargar elegidas", "the button that goes on")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue(texts["Restablecer listas prehechas"] ~= nil, "the title")
		AssertTrue(texts["Se perderán los cambios que hiciste en: Mi sanador. Eso incluye los objetos que añadiste y los grupos. No se puede deshacer."] ~= nil,
			"the question names only the changed list that is there, by the player's name, and not untouched raid or missing tank")
		-- The first visible Cancel belongs to the question, the last one to the footer.
		Buttons(cfg, "Cancelar")[1]:Click()
		AssertEq(ConfirmButton(cfg), nil, "the question closes")
		AssertEq(Untouched(true), before, "the list keeps the player's changes")
		AssertEq(Prebuilt.FindList(Agio.db, "dungeon_tank"), nil, "the missing list is not imported")
		AssertEq(Ticked(cfg), "raid_consumes,dungeon_healer,dungeon_tank", "the ticks are kept")
		AssertEq(Control(cfg, "load"):IsEnabled(), true, "and the button too")
		AssertEq(#toasts, 0, "no toast")
	end)

	Test("Ready-made lists: a confirmed load resets the ones that are there, imports the rest and touches nothing else", function(cfg)
		local others = Untouched(false)
		local list = Prebuilt.FindList(Agio.db, "dungeon_healer")
		Model.RenameNode(list, "Mi sanador")
		local events = 0
		Agio.Events.On("AH_LISTS_CHANGED", function() events = events + 1 end)
		Tick(cfg, "dungeon_healer", "dungeon_tank")
		Load(cfg)
		ConfirmButton(cfg):Click()
		AssertEq(ItemsOf(list), table.concat(ORIGINAL, ","), "the original items, in their order")
		AssertEq(#list.groups, 0, "the player's group is gone")
		AssertEq(Agio.db.shoppingLists[3], list, "the list keeps its place")
		AssertEq(Model.LabelOf(list), "Mi sanador", "and its name")
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "the missing one is imported with it")
		AssertEq(#Missing(Agio.db), 4, "and no other")
		AssertEq(Untouched(false), others, "Favorites and the player's list are the same")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 2", "that counts both")
		AssertEq(events, 1, "the open windows are told once")
		AssertEq(Ticked(cfg), "", "the ticks are cleared")
	end)

	Test("Ready-made lists: a list that is on but not stored yet is created complete, with no question", function(cfg)
		Agio.db.shoppingListPresets.enabled.dungeon_caster = true
		AssertEq(Prebuilt.FindList(Agio.db, "dungeon_caster"), nil, "it is not stored")
		Tick(cfg, "dungeon_caster")
		Load(cfg)
		AssertEq(ConfirmButton(cfg), nil, "nothing to lose, nothing asked")
		AssertEq(#Prebuilt.FindList(Agio.db, "dungeon_caster").items, #Prebuilt.ByKey("dungeon_caster").items, "every item")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 1", "and it is counted")
	end)

	Test("Ready-made lists: a list the question did not name is never reset", function(cfg)
		Tick(cfg, "dungeon_healer", "dungeon_tank")
		Load(cfg)
		-- While the question is open, the tank list comes back in the lists window, with an item of the player.
		Prebuilt.Import(Agio.db, { "dungeon_tank" })
		local tank = Prebuilt.FindList(Agio.db, "dungeon_tank")
		Model.AddItem(tank, 2592)
		local kept = ItemsOf(tank)
		ConfirmButton(cfg):Click()
		AssertEq(ItemsOf(tank), kept, "the tank list keeps what the player added")
		AssertEq(ItemsOf(Prebuilt.FindList(Agio.db, "dungeon_healer")), table.concat(ORIGINAL, ","), "the named one is reset")
		AssertEq(toasts[1].text, "Listas prehechas cargadas: 1", "the toast counts what was loaded")
	end)

	Test("Ready-made lists: nothing is ticked when the page opens; Save, Cancel and the resets leave the ticks and the lists alone", function(cfg)
		local before = Untouched(true)
		Tick(cfg, "raid_consumes", "dungeon_healer")
		Agio.Config.Set("safeBuyMaxPctMarket", 200)
		Buttons(cfg, "Guardar")[1]:Click()
		AssertEq(Ticked(cfg), "raid_consumes,dungeon_healer", "Save keeps the ticks")
		Agio.Config.Set("safeBuyMaxPctMarket", 210)
		local cancels = Buttons(cfg, "Cancelar")
		cancels[#cancels]:Click()
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 200, "Cancel ran")
		AssertEq(Ticked(cfg), "raid_consumes,dungeon_healer", "Cancel keeps them")
		Buttons(cfg, CT("cfg_reset_page"))[1]:Click()
		ConfirmButton(cfg):Click()
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 120, "the page reset ran")
		AssertEq(Ticked(cfg), "raid_consumes,dungeon_healer", "and keeps them")
		AssertEq(Untouched(true), before, "it leaves the lists alone")
		AssertEq(#Missing(Agio.db), 5, "and imports none")

		Agio.Config.Set("safeBuyMaxPctMarket", 200)
		Agio.UI.ConfigWindow.SelectPage("about")
		local resets = Buttons(cfg, CT("cfg_reset"))
		resets[#resets]:Click()
		ConfirmButton(cfg):Click()
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 120, "the reset of every setting ran")
		AssertEq(Untouched(true), before, "the reset of every setting leaves the lists alone")
		AssertEq(#Missing(Agio.db), 5, "and imports none")
		Agio.UI.ConfigWindow.SelectPage("ah")
		AssertEq(Ticked(cfg), "", "the page opens with nothing ticked")
		AssertEq(Control(cfg, "load"):IsEnabled(), false, "and the button off")
		Tick(cfg, "dungeon_tank")
		Agio.UI.ToggleConfig("test")
		Agio.UI.OpenConfig("test")
		AssertEq(Agio.UI.ConfigWindow.GetPageKey(), "ah", "the window opens again on the same page")
		AssertEq(Ticked(cfg), "", "also with nothing ticked")
	end)

	Test("Ready-made lists: a change made in the lists window counts at once, and an open lists window follows a load", function(cfg)
		local w = Quick.WindowForTests()
		w.frame:Show()
		Quick.SetActiveList("preset:dungeon_healer")
		-- The count over the rows (the window draws only the rows that fit); it is read without asking for a render.
		local function Counted()
			return tonumber(tostring(w.countLabel:GetText()):match("%d+"))
		end
		AssertEq(Counted(), 8, "the lists window counts the changed list (6 original, 1 added, 1 in the group)")
		Tick(cfg, "dungeon_healer")
		Load(cfg)
		ConfirmButton(cfg):Click()
		AssertEq(Counted(), #ORIGINAL, "it shows the original items at once")
		w.frame:Hide()

		Tick(cfg, "dungeon_healer")
		Model.DeleteNode(Prebuilt.FindList(Agio.db, "dungeon_healer"))
		Agio.Events.Emit("AH_LISTS_CHANGED")
		AssertEq(Ticked(cfg), "dungeon_healer", "the tick is kept")
		Load(cfg)
		AssertEq(ConfirmButton(cfg), nil, "the list was deleted, so nothing is asked")
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_healer") ~= nil, "and it is imported")
	end)

	Test("Ready-made lists: cards stack in the left column beside the items panel (same height), or stack above it when narrow", function(cfg)
		local raid = Control(cfg, "raid_consumes")
		local dungeon, block = Control(cfg, "dungeon_tank").__parent, raid.__parent
		local itemsPanel = Control(cfg, "items")
		local button = Control(cfg, "load")
		block:SetSize(780, 10)
		local gap = Agio.Theme.Num("gap")
		local leftW, rightW = Agio.UI.ListCards.SplitWidths(780, gap)
		AssertEq(select(4, raid:GetPoint()), 0, "the raid card at the left")
		AssertEq(select(4, dungeon:GetPoint()), 0, "the dungeon card under the raid card")
		AssertEq(-select(5, dungeon:GetPoint()), raid:GetHeight() + 6, "6 px below raid")
		AssertEq(math.floor(raid:GetWidth() + 0.5), math.floor(leftW + 0.5), "raid card uses left column width")
		AssertEq(math.floor(dungeon:GetWidth() + 0.5), math.floor(leftW + 0.5), "dungeon card uses left column width")
		AssertEq(math.floor(select(4, itemsPanel:GetPoint()) + 0.5), math.floor(leftW + gap + 0.5), "items panel is in the right column")
		AssertEq(select(5, itemsPanel:GetPoint()), 0, "items panel starts at the top")
		AssertEq(math.floor(itemsPanel:GetWidth() + 0.5), math.floor(rightW + 0.5), "items panel uses right column width")
		local wide = -select(5, button:GetPoint()) + button:GetHeight()
		AssertTrue(-select(5, button:GetPoint()) >= itemsPanel:GetHeight(), "the button is under the columns")

		-- Narrow width stacks the items panel under the left column with a fixed height.
		block:SetSize(480, 10)
		AssertEq(raid:GetWidth(), 480, "stacked left column takes full width")
		AssertEq(itemsPanel:GetWidth(), 480, "stacked items panel takes full width")
		AssertEq(select(4, itemsPanel:GetPoint()), 0, "stacked items panel starts at the left")
		AssertEq(itemsPanel:GetHeight(), Agio.UI.ListCards.STACKED_PANEL_H, "stacked items panel uses fixed height")
		AssertTrue(-select(5, button:GetPoint()) + button:GetHeight() > wide, "the button goes down with the stacked panel")
	end)

	Test("Ready-made lists: clicking a card or chip updates the items panel focus and opacity", function(cfg)
		local itemsPanel = Control(cfg, "items")
		AssertTrue(itemsPanel:GetAlpha() < 1, "dimmed when raid is not ticked")
		Tick(cfg, "raid_consumes")
		AssertEq(itemsPanel:GetAlpha(), 1, "full opacity when focused list is ticked")
		Tick(cfg, "dungeon_healer")
		AssertEq(itemsPanel:GetAlpha(), 1, "full opacity when clicked dungeon chip is ticked")
		Tick(cfg, "dungeon_healer")
		AssertTrue(itemsPanel:GetAlpha() < 1, "dimmed again when the focused list is unticked")
	end)

	Test("Slim scroll frame: chainWheel forwards to the parent scroll frame at boundaries or when empty, and never without the option", function()
		local function MakeOuter()
			local outer = _G.CreateFrame("ScrollFrame", nil, nil)
			local calls = {}
			outer.SetVerticalScroll = function() end
			outer.GetObjectType = function() return "ScrollFrame" end
			outer:SetScript("OnMouseWheel", function(_, delta)
				calls[#calls + 1] = delta
			end)
			return outer, calls
		end

		local outer1, calls1 = MakeOuter()
		local c1, sf1, _, sb1 = Agio.Kit.CreateSlimScrollFrame(outer1, { chainWheel = true })
		c1:SetSize(200, 100)
		sf1:SetSize(194, 100)
		local wheel1 = sf1:GetScript("OnMouseWheel")
		-- Nothing to scroll: always forwards.
		c1:UpdateScroll(50)
		wheel1(sf1, -1)
		wheel1(sf1, 1)
		AssertEq(table.concat(calls1, ","), "-1,1", "empty scroll frame forwards both directions")
		-- Scrollable: top end forwards up, consumes down.
		for i = #calls1, 1, -1 do calls1[i] = nil end
		sb1:SetOffset(0)
		c1:UpdateScroll(300)
		wheel1(sf1, 1)
		AssertEq(table.concat(calls1, ","), "1", "top end forwards scroll up")
		wheel1(sf1, -1)
		AssertEq(table.concat(calls1, ","), "1", "top end consumes scroll down")
		AssertEq(sb1:GetOffset(), 32, "inner offset moves down")
		-- Middle: consumes both directions.
		for i = #calls1, 1, -1 do calls1[i] = nil end
		wheel1(sf1, -1)
		wheel1(sf1, 1)
		AssertEq(#calls1, 0, "middle consumes wheel in both directions")
		-- Bottom end: forwards down, consumes up.
		sb1:SetOffset(sb1:GetMaxOffset())
		wheel1(sf1, -1)
		AssertEq(table.concat(calls1, ","), "-1", "bottom end forwards scroll down")
		wheel1(sf1, 1)
		AssertEq(table.concat(calls1, ","), "-1", "bottom end consumes scroll up")

		-- Without chainWheel: never forwards.
		local outer2, calls2 = MakeOuter()
		local c2, sf2 = Agio.Kit.CreateSlimScrollFrame(outer2, {})
		c2:SetSize(200, 100)
		local wheel2 = sf2:GetScript("OnMouseWheel")
		c2:UpdateScroll(50)
		wheel2(sf2, -1)
		wheel2(sf2, 1)
		c2:UpdateScroll(300)
		wheel2(sf2, 1)
		AssertEq(#calls2, 0, "default scroll frame never forwards wheel events")
	end)

	Test("Ready-made lists: SHOW_MORE_LISTS_LINK hides the agioah.com line in settings when false", function()
		local prev = Agio.UI.ListCards.SHOW_MORE_LISTS_LINK
		Agio.UI.ListCards.SHOW_MORE_LISTS_LINK = false
		local ok, err = pcall(function()
			local pages = Agio.UI.ConfigPages.AH.Create({
				CT = CT,
				Theme = Agio.Theme,
				LayoutPage = function() end,
				SmallButton = function(parent, text)
					return Agio.Theme.Button.Create(parent, { text = text, height = 22 })
				end,
				Confirm = function() end,
				InstallHoverCell = function() end,
				InstallHoverSweep = function() end,
				RecomputeHover = function() end,
				configControlSyncers = {},
				offerColSyncers = {},
			}).pages
			local page = _G.CreateFrame("Frame", nil, nil)
			page:SetSize(700, 600)
			local builder = {
				Section = function() end,
				Seg = function() end,
				Stepper = function() end,
				Toggle = function() end,
				Action = function() end,
				PageReset = function() end,
				Custom = function(fn)
					fn({
						LayoutKey = "ah_test",
						Track = function(f, h)
							f:SetSize(700, h)
							return { h = h }
						end,
					})
				end,
			}
			pages.ah(builder, page)
			local texts = Stub.VisibleTexts(page)
			AssertEq(texts["Hay más listas en agioah.com."], nil, "agioah.com line is hidden when shared switch is false")
		end)
		Agio.UI.ListCards.SHOW_MORE_LISTS_LINK = prev
		if not ok then error(err, 0) end
	end)

	Test("Ready-made lists: the chips wrap inside their card, and are laid out again when the text size or the language changes", function(cfg)
		local block = Control(cfg, "raid_consumes").__parent
		local function Lines()
			local dungeon = Control(cfg, "dungeon_tank").__parent
			local rows, n = {}, 0
			for _, preset in ipairs(Prebuilt.Catalog()) do
				if preset.card == "dungeon" then
					local chip = Control(cfg, preset.key)
					local x, y = select(4, chip:GetPoint())
					AssertTrue(x + chip:GetWidth() <= dungeon:GetWidth() - 13, preset.key .. " is inside the card")
					if not rows[y] then rows[y] = true; n = n + 1 end
				end
			end
			return n, dungeon:GetHeight()
		end
		block:SetSize(1400, 10)
		local wideRows, wideH = Lines()
		AssertEq(wideRows, 1, "one row of chips in a wide card")
		for _, preset in ipairs(Prebuilt.Catalog()) do
			if preset.card == "dungeon" then
				local chip = Control(cfg, preset.key)
				chip.GetWidth = function() return 200 end
			end
		end
		Agio.Theme.RefreshFonts()
		local rows, h = Lines()
		AssertEq(rows, 2, "wider chips take a second row")
		AssertEq(h, wideH + 32, "and the card grows by it")
	end)

	Test("Ready-made lists: every text of the section follows the language", function(cfg)
		Tick(cfg, "dungeon_healer")
		Agio.Config.Set("uiLanguage", "en")
		local texts = Stub.VisibleTexts(cfg)
		AssertTrue((texts["Ready-made lists"] or texts[Agio.Theme.Text.Upper("Ready-made lists")]) ~= nil, "the section title")
		AssertEq(Control(cfg, "raid_consumes").title:GetText(), "Raid consumables (23)", "the card")
		AssertEq(Control(cfg, "dungeon_tank"):GetText(), "Tank", "the chip")
		AssertEq(Control(cfg, "load"):GetText(), "Load selected", "the button")
		AssertTrue(texts["The ones you already have go back to their original items. Favorites and your lists are not touched."] ~= nil, "the help line")
		AssertEq(Ticked(cfg), "dungeon_healer", "the tick is kept")
		Load(cfg)
		texts = Stub.VisibleTexts(cfg)
		AssertTrue(texts["Reset ready-made lists"] ~= nil, "the title of the question")
		AssertTrue(texts["The changes you made will be lost in: Dungeon: healer. That includes the items you added and the groups. This cannot be undone."] ~= nil,
			"the question")
		ConfirmButton(cfg):Click()
		AssertEq(toasts[#toasts].text, "Ready-made lists loaded: 1", "the toast")
	end)

	Test("Ready-made lists: without Agio_AH the page has no such section", function(cfg)
		AssertTrue(Control(cfg, "load") ~= nil, "the section is there while the module runs")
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

	Test("Ready-made lists: the search finds the section by the name of every list, and in the results it works too", function(cfg)
		local content = Agio.UI.ConfigWindow.GetFrame().content
		local function Search(text)
			content._searchBox:SetText(text)
			local onText = content._searchBox:GetScript("OnTextChanged")
			if onText then onText(content._searchBox, true) end
			for _, hit in ipairs(content:GetSearchResults()) do
				if (hit.entry or hit).label == "Listas prehechas" then return true end
			end
			return false
		end
		for _, preset in ipairs(Prebuilt.Catalog()) do
			local name = Agio.Strings.Entry("welcome", preset.nameKey)
			AssertTrue(Search(name.es), "found by " .. name.es)
			AssertTrue(Search(name.en), "found by " .. name.en)
		end
		AssertTrue(Search("mazmorras baratas"), "found by the title of the dungeon card")
		content._seeAll:Click()
		AssertEq(content:GetPageKey(), "__search", "the results are on screen")
		Tick(cfg, "dungeon_tank")
		AssertEq(Ticked(cfg), "dungeon_tank", "a tick shows in the results")
		Load(cfg)
		AssertTrue(Prebuilt.FindList(Agio.db, "dungeon_tank") ~= nil, "the button loads")
		AssertEq(Ticked(cfg), "", "and clears the ticks")
	end)

	Test("Ready-made lists: the section has a zone that the window can show, as a section with a panel has", function(cfg)
		local CW = Agio.UI.ConfigWindow
		AssertEq(CW.RevealZone("ah", { section = "cfg_sec_ah_lists" }), true, "the window scrolls to it")
		local zone = CW.GetZone("ah", { section = "cfg_sec_ah_lists" })
		AssertEq(zone[#zone], Control(cfg, "raid_consumes").__parent, "its frames are the heading and the cards")
		AssertEq(#zone, 2, "and no panel")
	end)

	Test("Settings confirmation: the box grows with a message that needs more lines, and is the usual size again for a short one", function(cfg)
		local ok = nil
		local textHeight = 14
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._agioConfirmOk then ok = w end
			if w.__type == "FontString" then w.GetStringHeight = function() return textHeight end end
		end
		local box = ok.__parent.__parent
		Tick(cfg, "dungeon_healer")
		Load(cfg)
		AssertEq(box:GetHeight(), 128, "one line fits the usual box")
		Buttons(cfg, "Cancelar")[1]:Click()
		textHeight = 100
		Load(cfg)
		local tall = box:GetHeight()
		AssertTrue(tall >= 128 + 100 - 64, "a tall message makes the box taller: " .. tostring(tall))
		Buttons(cfg, "Cancelar")[1]:Click()
		textHeight = 14
		Load(cfg)
		AssertEq(box:GetHeight(), 128, "and the next short one has the usual box")
	end)
end
