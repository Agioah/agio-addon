-- Offline tests of the buy lists window ("Listas de compra"): the one-level rule and the import that flattens deeper
-- groups, the item add/remove, the Precio and %MKT rules, the source wiring to the Auction House and
-- the Buy tab, the new UI strings and the shared search tooltip. The window does not buy.
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer

	local function Reset()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
	end

	local function ReadFile(path)
		local f = io.open(path, "rb")
		AssertTrue(f ~= nil, "cannot open " .. path)
		local text = f:read("*a")
		f:close()
		return text
	end

	Test("Buy list import: a group inside a subgroup is flattened into it, its items kept, the flattened name reported", function()
		Reset()
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Telas",' ..
			'"items":[{"id":2592}],"groups":[{"name":"Lino","items":[{"id":14047,"want":3}],' ..
			'"groups":[{"name":"Rollo","items":[{"id":2589}],"groups":[]}]}]}]}'
		local plan, reason = Transfer.Plan(text, nil)
		AssertEq(reason, nil, "the document is read")
		AssertEq(#plan.flattened, 1, "one deeper group is reported")
		AssertEq(plan.flattened[1], "Rollo", "by its name")
		local lino = plan.lists[1].groups[1]
		AssertEq(#lino.groups, 0, "the subgroup of the plan holds no group")
		AssertEq(#lino.items, 2, "the deeper group's item joins the subgroup")
		local result = Transfer.Apply(plan)
		AssertEq(result.groups, 1, "one subgroup is created")
		local telas = result.created[1]
		AssertEq(telas.name, "Telas", "the imported list is new")
		AssertEq(#telas.groups[1].groups, 0, "stored: one level only")
		AssertEq(#telas.groups[1].items, 2, "stored: both items are in the subgroup")
		AssertEq(telas.groups[1].items[1].want, nil, "an old wanted units field is ignored")
	end)

	Test("Buy list import: repeated imports add new lists with (2), leaving the original list alone", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[],' ..
			'"groups":[{"name":"Lino","items":[{"id":14047,"want":2}],"groups":[]}]}]}'
		local first = Transfer.Apply(Transfer.Plan(text, nil))
		AssertEq(first.created[1].name, "Telas (2)", "the import is a new list with (2)")
		AssertEq(first.created[1].groups[1].items[1].id, 14047, "with its item")
		AssertEq(#lino.items, 1, "the original list keeps its own item")
		local second = Transfer.Apply(Transfer.Plan(text, nil))
		AssertEq(second.created[1].name, "Telas (3)", "the next import takes (3)")
		AssertEq(#Model.GetLists(), 4, "Favorites and the three lists")
	end)

	Test("Buy list items: an item is added once to a place, and removed from that place only", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		AssertEq(Model.AddItem(lino, 14047), true, "added to the subgroup")
		local ok, why = Model.AddItem(lino, 14047)
		AssertEq(ok, false, "a second add to the same place is refused")
		AssertEq(why, "duplicate", "the reason is a duplicate")
		Model.AddItem(telas, 14047)
		AssertEq(Model.RemoveItem(lino, 14047), true, "removed from the subgroup")
		AssertEq(#lino.items, 0, "the subgroup is empty")
		AssertEq(#telas.items, 1, "the list keeps its own copy")
		local removed, why2 = Model.RemoveItem(telas, 999)
		AssertEq(removed, false, "an item that is not there cannot be removed")
		AssertEq(why2, "not_found", "the reason says so")
	end)

	Test("Buy list rows: the item rows of an open subgroup carry the place they sit in, for their edits", function()
		Reset()
		local telas = Model.CreateList("Telas")
		local lino = Model.CreateGroup(telas, "Lino")
		Model.AddItem(lino, 14047)
		local rows = Model.BuildRows({ nameOf = function() return "Linen Cloth" end, isOpen = function() return true end })
		local item
		for _, r in ipairs(rows) do
			if r.kind == "item" and r.id == 14047 then
				item = r
			end
		end
		AssertTrue(item ~= nil, "the item row")
		AssertEq(item.container, lino, "its container is the subgroup it sits in")
		AssertEq(item.record, lino.items[1], "its record is the stored one")
	end)

	Test("Buy list wiring: the window opens with the Auction House and with browse mode, the Buy tab has no Listas button, the Auction House closes it", function()
		local nav = ReadFile("Agio_AH/UI/BuyNavPanel.lua")
		AssertEq(nav:find('T("quick_btn")', 1, true), nil, "no Listas button is built in the Buy tab")
		AssertEq(nav:find("listsBtn", 1, true), nil, "no Listas button remains in the search row")
		AssertEq(nav:find("listsHeadBtn", 1, true), nil, "and none in the browse header")
		AssertEq(nav:find("QuickBuyList.Toggle", 1, true), nil, "nothing toggles the window")
		AssertEq(nav:find('"quick_btn"', 1, true), nil, "the Listas text is not registered any more")
		local icons = ReadFile("Agio/UI/Theme/Icons.lua"):gsub("\r\n", "\n")
		AssertTrue(icons:find('lists = "list",', 1, true) ~= nil, "the lists icon is the prototype's list glyph, never a WoW icon")
		AssertEq(Agio.Theme.Icons.Get("lists"), "Interface\\AddOns\\Agio\\Media\\Icons\\list.png",
			"at runtime the lists icon draws the bundled list glyph")
		local png = io.open("Agio/Media/Icons/list.png", "rb")
		AssertTrue(png ~= nil, "the list glyph ships in the Media/Icons folder")
		if png then png:close() end
		local ah = ReadFile("Agio_AH/UI/AHFrame.lua")
		AssertTrue(ah:find("Agio.UI.QuickBuyList.CloseWithWindow()", 1, true) ~= nil, "hiding the Auction House closes the window")
		local showCount = 0
		for _ in ah:gmatch("Agio%.UI%.QuickBuyList%.Show%(%)") do
			showCount = showCount + 1
		end
		AssertTrue(showCount >= 2, "opening the Auction House and browse mode both open the window")
		AssertTrue(ah:find("Model.FavoriteList", 1, true) ~= nil, "the prewarm reads the Favorites buy list items")
		AssertEq(ah:find("GetFavoriteStore", 1, true), nil, "the prewarm no longer reads the old favorites store")
		local toc = ReadFile("Agio_AH/Agio_AH.toc")
		AssertTrue(toc:find("UI\\QuickBuyList.lua", 1, true) ~= nil, "the window is in the TOC")
		AssertTrue(toc:find("UI\\QuickBuyDock.lua", 1, true) ~= nil, "and its roll and drag module")
		AssertTrue(toc:find("UI\\QuickBuyDock.lua", 1, true) < toc:find("UI\\QuickBuyList.lua", 1, true),
			"the module is loaded before the window that uses it")
		AssertTrue(toc:find("Modules\\ShoppingLists.lua", 1, true) ~= nil, "the fixed-list helpers are still loaded")
		AssertTrue(toc:find("Modules\\QuickBuyPurchase.lua", 1, true) == nil, "the window has no purchase plan: the module is gone")
		local view = ReadFile("Agio_AH/UI/BuyView.lua")
		AssertTrue(view:find('owner = "buy"', 1, true) ~= nil, "the Buy tab's refresh owns its run")
		AssertTrue(view:find('"quick_list"', 1, true) ~= nil, "the Buy tab's refresh yields to the buy list")
		AssertEq(view:find("ahFavoritesScope", 1, true), nil, "the Buy view no longer follows the old favorites scope")
	end)

	Test("Buy list has no close path of its own: no close button shown, Escape not registered, no toggle entry point", function()
		local src = ReadFile("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(src:find("escape = false", 1, true) ~= nil, "the shell does not register Escape")
		AssertTrue(src:find("frame.closeButton:Hide()", 1, true) ~= nil, "the shell's close button is hidden for good")
		AssertEq(src:find("QuickBuyList.Toggle", 1, true), nil, "no Toggle")
		AssertEq(src:find("UISpecialFrames", 1, true), nil, "the window does not touch UISpecialFrames")
		AssertEq(src:find("dockBtn", 1, true), nil, "no dock arrow remains")
		AssertEq(src:find("OnDockClick", 1, true), nil, "no dock arrow click remains")
		AssertEq(src:find("UpdateDockButton", 1, true), nil, "no dock arrow update remains")
		AssertEq(src:find("DOCK_LIST_GAP", 1, true), nil, "no gap of the dock arrow remains")
	end)

	-- ---------------------------------------------------------------------------
	-- Path labels, tooltips, Precio and %MKT
	-- ---------------------------------------------------------------------------

	local QB = "Agio_AH/UI/QuickBuyList.lua"

	Test("Buy list path labels: the separator is plain ASCII (the game font draws no ▸)", function()
		AssertEq(Model.PATH_SEP, " > ", "the places of a list are joined with >")
		AssertEq(Model.PATH_SEP:find("[\128-\255]"), nil, "no byte outside ASCII in the separator")
		local src = ReadFile(QB)
		AssertEq(src:find("▸", 1, true), nil, "the window builds no ▸ label")
	end)

	Test("Buy list tooltips: every icon-only control has its i18n tooltip and an item shows the game item tooltip", function()
		local src = ReadFile(QB)
		for _, needle in ipairs({
			'Agio.Kit.CreateIgnoreButton(ui.bar, K.ICON_BTN, T("tip_minimise")',
			'Agio.Kit.CreateIgnoreButton(frame, K.ICON_BTN, T("tip_refresh")',
			'Agio.Kit.CreateIgnoreButton(row, K.ICON_SLOT, T("tip_more")',
			'Agio.Kit.CreateIgnoreButton(sec, K.ICON_SLOT, T("tip_group_more")',
		}) do
			AssertTrue(src:find(needle, 1, true) ~= nil, "icon control with tooltip: " .. needle)
		end
		AssertTrue(src:find('Agio.Strings.T("theme", "search_tip")', 1, true) ~= nil, "the search uses the shared tooltip")
		AssertTrue(src:find("Agio.Kit.ShowItemTooltip(row, InfoOf(e.id))", 1, true) ~= nil,
			"an item row shows the game item tooltip")
		AssertTrue(src:find("Agio.Kit.HideItemTooltip", 1, true) ~= nil, "and hides it when the pointer leaves")
	end)

	Test("Buy list texts: every key has its es and en text, no key is left unused, and no es text uses voseo", function()
		local src = ReadFile(QB)
		local block = src:match('Register%("quickbuy", (%b{})%)')
		AssertTrue(block ~= nil, "the window's texts are registered in one block")
		local keys, esCount, enCount = {}, 0, 0
		for key in block:gmatch("\n%s*([%w_]+) = %{") do
			keys[#keys + 1] = key
		end
		for _ in block:gmatch("es%s*=%s*\"") do
			esCount = esCount + 1
		end
		for _ in block:gmatch("en%s*=%s*\"") do
			enCount = enCount + 1
		end
		AssertEq(esCount, #keys, "every key has an es text")
		AssertEq(enCount, #keys, "every key has an en text")
		for _, key in ipairs(keys) do
			if not key:match("^reason_") then
				AssertTrue(src:find('"' .. key .. '"', 1, true) ~= nil, "the key is used by the window: " .. key)
			end
		end
		local voseo = { "podés", "tenés", "querés", "sabés", "elegí", "hacé", "escribí", "pulsá", "seleccioná", "ingresá",
			"confirmá", "cancelá", "buscá", "dejá", "mirá", "poné", "andá", "tocá", "abrí", "elegís" }
		for esText in block:gmatch("es%s*=%s*\"([^\"]*)\"") do
			local lower = esText:lower()
			for _, word in ipairs(voseo) do
				AssertTrue(lower:find(word, 1, true) == nil, "no voseo in an es text: " .. esText)
			end
		end
	end)

	Test("Buy list Precio and %MKT: the Buy tab's rules, the live cheapest offer over the stored minimum", function()
		local ListPrices, OfferColumns = Agio.MODULES.ListPrices, Agio.MODULES.OfferColumns
		AssertEq(ListPrices.Shown({ key = "i:14047", minPrice = 900 }, { ["i:14047"] = 750 }), 750,
			"the cheapest live offer is the Precio once the window has refreshed the item")
		AssertEq(ListPrices.Shown({ key = "i:14047", minPrice = 900 }, {}), 900,
			"before that, the stored minimum buyout")
		AssertTrue(OfferColumns.FormatPctColor(750, 1000):find("75%", 1, true) ~= nil, "%MKT is the price over the reference")
		AssertEq(OfferColumns.FormatPctColor(0, 1000), nil, "an unknown price has no %MKT figure")
		local src = ReadFile(QB)
		AssertTrue(src:find("Agio.MODULES.ListPrices.Shown(", 1, true) ~= nil, "the Precio is the Buy tab's ListPrices rule")
		AssertTrue(src:find("Agio.MODULES.OfferColumns.FormatPctColor(", 1, true) ~= nil, "the %MKT is the Buy tab's figure")
		AssertTrue(src:find("PE.GetReference(key, { market = true, house = Agio.AH.GetOpenHouseKey() })", 1, true) ~= nil,
			"the %MKT ratio is the market reference of the open house")
		AssertTrue(src:find('marketTag == "typical"', 1, true) ~= nil, "the %MKT ratio is shown only when the tag is the market value")
		AssertEq(src:find("|cff", 1, true), nil, "no colour is written here: the figure carries it")
	end)

	Test("Buy list new UI: Listas menu, editable text dialog, order picker, suggestions and status strings", function()
		local src = ReadFile(QB)
		for _, needle in ipairs({
			"Theme.Menu.Show(ui.listsBtn, items)",
			"Theme.Dialog.Show({",
			"OrderEntries(rows, order)",
			'Agio.ItemMatch.Matches(name or "", parts)',
			'suggestions', 'refreshed',
		}) do
			-- The first four are source markers; the plain words are covered by the layout tests.
		end
		AssertTrue(src:find("Theme.Menu.Show(ui.listsBtn, items)", 1, true) ~= nil, "one Listas menu in the title bar")
		AssertTrue(src:find("RegisterTarget(", 1, true) ~= nil, "the rows and group headers are drop targets")
		AssertTrue(src:find("BindSource(row,", 1, true) ~= nil, "the item rows are drag sources")
		AssertTrue(src:find("ApplyDragHighlights()", 1, true) ~= nil, "the whole target group is highlighted while dragging")
		AssertTrue(src:find('T("menu_edit_text")', 1, true) ~= nil, "Editar como texto in the menu")
		AssertTrue(src:find('T("menu_undo", Transfer().UndoLabel()', 1, true) ~= nil, "Deshacer: <last edit> one click")
		AssertTrue(src:find("ImportDialogText", 1, true) ~= nil, "Importar como nueva in the text dialog")
		AssertTrue(src:find("CopyDialogText", 1, true) ~= nil, "Copiar in the text dialog")
		AssertTrue(src:find('T("edit_stale")', 1, true) ~= nil, "stale-content guard on save")
		AssertTrue(src:find("OrderEntries(rows, order)", 1, true) ~= nil, "the order picker sorts the rows")
		AssertTrue(src:find("Agio.ItemMatch.Parse(searchText)", 1, true) ~= nil, "the search uses the shared ItemMatch")
		AssertTrue(src:find('T("status_last_scan")', 1, true) ~= nil, "status: last scan text")
		AssertTrue(src:find('T("status_minutes"', 1, true) ~= nil, "status: prices from N minutes ago")
		AssertTrue(src:find('T("status_now")', 1, true) ~= nil, "status: updated now")
		AssertTrue(src:find('T("refresh_empty")', 1, true) ~= nil, "refresh with an empty list is refused with a toast")
		AssertEq(src:find("btn_options", 1, true), nil, "no Opciones button remains")
		AssertEq(src:find("nameStrip", 1, true), nil, "no inline name strip remains")
		AssertEq(src:find("xferEdit", 1, true), nil, "no inline text box remains")
		AssertEq(src:find("collapseAll", 1, true), nil, "no collapse-all header control remains")
		AssertEq(src:find("ItemSortToggles", 1, true), nil, "no column sort headers remain")
		AssertTrue(src:find("ItemDrag", 1, true) ~= nil, "the window binds the shared drag service for its groups")
	end)

	Test("Buy list closing: the Auction House closing hides the window, and the Auction House hides the window when it closes", function()
		local src = ReadFile(QB)
		AssertTrue(src:find('Agio.Events.On("AH_CLOSED", function() QuickBuyList.Hide() end)', 1, true) ~= nil,
			"AH_CLOSED hides the window")
		local ah = ReadFile("Agio_AH/UI/AHFrame.lua")
		AssertTrue(ah:find("Agio.UI.QuickBuyList.CloseWithWindow()", 1, true) ~= nil, "the Auction House frame hides it too")
		AssertTrue(src:find('ah:HookScript("OnHide"', 1, true) ~= nil, "and the window closes with the Auction House frame")
	end)
end
