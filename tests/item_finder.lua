-- Offline tests of the item finder (Agio/UI/ItemFinder.lua): the pure matching and ranking (owned items by name, folded
-- substring, no placeholder names, every owned item on an empty box), the Tab text, the shortcut plan and the key text, the shortcut
-- preferences, and the minimap menu (the core entry "Buscar objeto" first, then "Ver subasta" with Agio Sync).
-- Loaded by tests/run.lua after the minimap menu is loaded:
--   assert(loadfile("../tests/item_finder.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio.UI and Agio.UI.ItemFinder, "item_finder: Agio/UI/ItemFinder.lua must be loaded first")
local Finder = Agio.UI.ItemFinder
local Theme = Agio.Theme

local function Names(list)
	local out = {}
	for i = 1, #list do
		out[#out + 1] = list[i].name
	end
	return table.concat(out, "|")
end

local function Ids(list)
	local out = {}
	for i = 1, #list do
		out[#out + 1] = tostring(list[i].id)
	end
	return table.concat(out, ",")
end

Test("item finder: the fold is case and accent insensitive", function()
	AssertEq(Finder.Fold("  TORÍO "), "torio", "case, accent and spaces folded")
	AssertEq(Finder.Fold("Lingote de Torio"), "lingote de torio", "a plain name folds to lower case")
	AssertEq(Finder.Fold(nil), "", "a missing text folds to the empty text")
end)

Test("item finder: owned items are ranked by name, then id; items with no units are not listed", function()
	local entries = {
		{ id = 1, name = "Barra de torio", units = nil },
		{ id = 2, name = "Lingote de torio", units = 2 },
		{ id = 3, name = "Mineral de torio", units = 85 },
		{ id = 4, name = "Cinturón de torio", units = nil },
		{ id = 5, name = "Mineral de torio", units = 1 },
	}
	local ranked = Finder.Rank("torio", entries)
	AssertEq(Ids(ranked), "2,3,5", "owned items by name, the equal names by id")
	AssertEq(Names(ranked), "Lingote de torio|Mineral de torio|Mineral de torio", "the names in the same order")
end)

Test("item finder: the query is a folded substring of the name, and only owned items match", function()
	local entries = {
		{ id = 1, name = "Ácido de cobre", units = 4 },
		{ id = 2, name = "Hierro", units = 10 },
		{ id = 3, name = "Cobre puro" },
	}
	AssertEq(Ids(Finder.Rank("acido", entries)), "1", "accent-folded substring matches")
	AssertEq(Ids(Finder.Rank("cobre", entries)), "1", "an item that is not owned is not listed")
	AssertEq(#Finder.Rank("zzz", entries), 0, "no match gives no items")
end)

Test("item finder: the shared matcher splits the query on ; and matches any part", function()
	local entries = {
		{ id = 1, name = "Cobre puro", units = 4 },
		{ id = 2, name = "Hierro", units = 10 },
		{ id = 3, name = "Seda de lino", units = 1 },
	}
	AssertEq(Ids(Finder.Rank("seda; COBRE", entries)), "1,3", "a query of parts matches an item matching any part")
	-- Only separators is a blank search: every owned item is listed (rewritten from "lists nothing" with the empty-box rule).
	AssertEq(Ids(Finder.Rank(" ; ", entries)), "1,2,3", "a query of separators alone is blank and lists every owned item")
end)

-- The finder's own search (the match cache), over owned items stored with their names. The records are the minimum the catalog
-- stores; the ids are not used by the other tests.
local function StoreNamed(id, name)
	Agio.ItemCatalog.StoreForTests(id, {
		name = name, quality = 1, itemLevel = 1, requiredLevel = 0, classID = 7, subclassID = 6, equipLoc = "",
		bindType = 0, maxStack = 200, sellPrice = 0, icon = 134400, expansion = 0,
	})
end

Test("item finder: typing lingot and then lingote finds Barra de cobre; the longer query with a synonym searches the whole pool", function()
	StoreNamed(9201, "Barra de cobre")
	StoreNamed(9202, "Mena de cobre")
	StoreNamed(9203, "Hierro en bruto")
	Finder.SetOwnedForTests({ [9201] = 3, [9202] = 2, [9203] = 1 })
	local shorter = Finder.SearchForTests("lingot")
	AssertEq(Names(shorter), "", "lingot names no item")
	local ranked, scanned = Finder.SearchForTests("lingote")
	AssertEq(Names(ranked), "Barra de cobre", "lingote finds the Barra item the client names it by")
	AssertEq(scanned, 3, "the synonym query reads the whole pool, not the matches of lingot")
	Finder.SetOwnedForTests({})
end)

Test("item finder: a plain query still narrows the matches of the query before it, and reads fewer entries", function()
	StoreNamed(9201, "Barra de cobre")
	StoreNamed(9202, "Mena de cobre")
	StoreNamed(9203, "Cobre pulido")
	StoreNamed(9204, "Hierro en bruto")
	Finder.SetOwnedForTests({ [9201] = 3, [9202] = 2, [9203] = 1, [9204] = 1 })
	local wide, scannedWide = Finder.SearchForTests("cobre")
	AssertEq(Names(wide), "Barra de cobre|Cobre pulido|Mena de cobre", "cobre matches the three names that hold it")
	AssertEq(scannedWide, 4, "the first query reads the whole pool")
	local narrow, scannedNarrow = Finder.SearchForTests("cobre p")
	AssertEq(Names(narrow), "Cobre pulido", "cobre p narrows the matches to the one name")
	AssertEq(scannedNarrow, 3, "the longer plain query reads the three matches of cobre, not the pool")
	Finder.SetOwnedForTests({})
end)

Test("item finder: names that are not real names are never listed", function()
	local entries = {
		{ id = 9, name = "Item #9", units = 3 },
		{ id = 8, name = "", units = 1 },
		{ id = 7, name = nil, units = 1 },
		{ id = 6, name = "Objeto real", units = 1 },
	}
	AssertTrue(Finder.IsPlaceholderName("Item #9"), "Item #<id> is a placeholder")
	AssertTrue(Finder.IsPlaceholderName("   "), "a blank name is a placeholder")
	AssertEq(Ids(Finder.Rank("objeto", entries)), "6", "only the entry with a real name is listed")
	AssertEq(#Finder.Rank("item", entries), 0, "a placeholder does not match its own text")
end)

Test("item finder: a blank query lists every owned item, as the prototype's empty box does", function()
	local entries = {
		{ id = 1, name = "Lingote", units = 4 },
		{ id = 2, name = "Piedra", units = 2 },
		{ id = 3, name = "Hierba", units = 0 },
		{ id = 4, name = "Item #4", units = 9 },
	}
	AssertEq(Names(Finder.Rank("", entries)), "Lingote|Piedra", "every owned item with a real name is listed, in name order")
	AssertEq(Names(Finder.Rank("   ", entries)), "Lingote|Piedra", "a blank text of spaces lists the same")
	AssertEq(#Finder.Rank("", {}), 0, "an empty inventory lists nothing")
end)

Test("item finder: Tab takes the name of the highlighted row, and nothing when no row is highlighted", function()
	local rows = { { id = 1, name = "Lingote de torio" }, { id = 2, name = "Mineral de torio" } }
	AssertEq(Finder.TabText(rows, 2), "Mineral de torio", "Tab takes the highlighted row's name")
	AssertEq(Finder.TabText(rows, 1), "Lingote de torio", "the first row's name when it is highlighted")
	AssertEq(Finder.TabText(rows, nil), nil, "no highlighted row: the box keeps its text")
	AssertEq(Finder.TabText({}, 1), nil, "an empty list gives no name")
end)

Test("item finder: the shortcut plan sets, keeps, moves and clears the binding without taking a key from another action", function()
	local ops, why = Finder.PlanShortcut(true, "CTRL-F", nil, nil)
	AssertEq(why, "set", "a free key is set")
	AssertEq(ops[1].op, "set", "the operation is a set")
	AssertEq(ops[1].key, "CTRL-F", "of the wanted key")

	ops, why = Finder.PlanShortcut(true, "CTRL-F", "CTRL-F", Finder.BINDING)
	AssertEq(why, "unchanged", "the key already bound to the action is kept")
	AssertEq(#ops, 0, "and nothing changes")

	ops, why = Finder.PlanShortcut(true, "CTRL-G", "CTRL-F", nil)
	AssertEq(why, "set", "a new key moves the binding")
	AssertEq(ops[1].op, "clear", "the old key is cleared first")
	AssertEq(ops[1].key, "CTRL-F", "the old key")
	AssertEq(ops[2].key, "CTRL-G", "then the new key is set")

	ops, why = Finder.PlanShortcut(true, "CTRL-F", nil, "OTHER_ACTION")
	AssertEq(why, "taken", "a key bound to another action is not taken over")
	AssertEq(#ops, 0, "and no operation is planned")

	ops, why = Finder.PlanShortcut(false, "CTRL-F", "CTRL-F", Finder.BINDING)
	AssertEq(why, "disabled", "a switch that is off clears the binding")
	AssertEq(ops[1].op, "clear", "a clear operation")
	AssertEq(ops[1].key, "CTRL-F", "of the bound key")

	ops, why = Finder.PlanShortcut(false, "CTRL-F", nil, nil)
	AssertEq(#ops, 0, "a switch that is off with no binding does nothing")
	AssertEq(why, "disabled", "the reason is disabled")

	ops, why = Finder.PlanShortcut(true, "", nil, nil)
	AssertEq(why, "no_key", "an empty key is not set")
	AssertEq(#ops, 0, "no operation")
end)

Test("item finder: a key combination is written in the client's form, and a modifier alone is not a key", function()
	AssertEq(Finder.ComboOf("F", true, false, false), "CTRL-F", "Ctrl with a key")
	AssertEq(Finder.ComboOf("F", false, false, false), "F", "a plain key")
	AssertEq(Finder.ComboOf("F", true, true, true), "ALT-CTRL-SHIFT-F", "all modifiers in the ALT, CTRL, SHIFT order")
	AssertEq(Finder.ComboOf("LCTRL", true, false, false), nil, "a modifier key alone gives no combination")
	AssertEq(Finder.ComboOf("", false, false, false), nil, "an empty key gives no combination")
end)

Test("item finder: a key another action holds is reported; the finder's own key and a free key are not", function()
	local realGetBindingAction = _G.GetBindingAction
	_G.GetBindingAction = function(combo)
		if combo == "CTRL-R" then return "TOGGLEFPS" end
		if combo == "CTRL-F" then return Finder.BINDING end
		return ""
	end
	local held, own, free, none = Finder.KeyHolder("CTRL-R"), Finder.KeyHolder("CTRL-F"), Finder.KeyHolder("CTRL-G"), Finder.KeyHolder("")
	_G.GetBindingAction = realGetBindingAction
	AssertEq(held, "TOGGLEFPS", "a key the client binds to another action is held by that action")
	AssertEq(own, nil, "the finder's own binding is not a conflict")
	AssertEq(free, nil, "a free key has no holder")
	AssertEq(none, nil, "an empty combination has no holder")
end)

Test("item finder: the shortcut preferences are on and CTRL-F by default", function()
	local Schema = Agio.ConfigSchema
	AssertEq(Schema.BY_KEY.itemFinderShortcut.default, true, "the finder shortcut is on by default")
	AssertEq(Schema.BY_KEY.itemFinderShortcut.page, Schema.BY_KEY.fastLootEnabled.page, "it sits in the Quality of life page")
	AssertEq(Schema.BY_KEY.itemFinderKey.default, "CTRL-F", "the key is CTRL-F by default")
	AssertEq(Schema.BY_KEY.itemFinderKey.page, Schema.BY_KEY.fastLootEnabled.page, "the key sits in the same page")
end)

Test("minimap menu: the item finder is the first entry, and Ver subasta comes right after it only with Agio Sync", function()
	local MinimapMenu = Agio.UI.MinimapMenu
	assert(MinimapMenu and MinimapMenu.Items, "item_finder: the minimap menu must be loaded first")
	local realPresent = Agio.Sync.IsPresent
	Agio.Sync.IsPresent = function() return true end
	local items = MinimapMenu.Items()
	AssertEq(items[1].key, "item_finder", "the item finder is the first entry")
	AssertEq(items[1].label, Agio.Strings.T("minimap", "menu_find_item"), "labelled Buscar objeto / Find item")
	AssertEq(items[1].icon, "menu_search", "with the finder icon")
	AssertEq(items[2].key, "ah", "with Agio Sync, Ver subasta is the entry after the finder")
	Agio.Sync.IsPresent = function() return false end
	items = MinimapMenu.Items()
	AssertEq(items[1].key, "item_finder", "the finder is still the first entry")
	AssertEq(items[2].key, "ah", "without Agio Sync Ver subasta stays visible with SYNC tag")
	Agio.Sync.IsPresent = realPresent
end)

Test("item finder: CTRL-R, ENTER and TAB are reserved by WoW and refused with the prototype's message", function()
	AssertEq(Finder.ReservedMessage("CTRL-F"), nil, "the finder's default key is not reserved")
	AssertEq(Finder.ReservedMessage("CTRL-G"), nil, "a free key is not reserved")
	AssertEq(Finder.ReservedMessage(nil), nil, "no key is not reserved")
	local previous = Agio.Config.Get("uiLanguage")
	Agio.Config.Set("uiLanguage", "es")
	AssertEq(Finder.ReservedMessage("CTRL-R"), "CTRL-R ya lo usa WoW (Mostrar FPS). Elige otra tecla.", "CTRL-R, in Spanish")
	AssertEq(Finder.ReservedMessage("ENTER"), "ENTER ya lo usa WoW (Chat). Elige otra tecla.", "ENTER, in Spanish")
	AssertEq(Finder.ReservedMessage("TAB"), "TAB ya lo usa WoW (Objetivo siguiente). Elige otra tecla.", "TAB, in Spanish")
	Agio.Config.Set("uiLanguage", "en")
	AssertEq(Finder.ReservedMessage("CTRL-R"), "CTRL-R is already used by WoW (Show FPS). Choose another key.", "CTRL-R, in English")
	Agio.Config.Set("uiLanguage", previous)
end)

Test("item finder: the capture of the Comodidades shortcut asks the reserved-key rule before the client's bindings", function()
	local h = assert(io.open("Agio/UI/Config/ConfigGame.lua", "rb"))
	local text = h:read("*a"):gsub("\r\n", "\n")
	h:close()
	AssertTrue(text:find("Finder.ReservedMessage(key)", 1, true) ~= nil, "the capture refuses reserved keys")
	AssertTrue(text:find("Agio.Kit.Notify(reserved, \"error\")", 1, true) ~= nil, "the refusal is an error toast")
	AssertTrue(text:find("Finder.ReservedMessage(key)", 1, true) < text:find("Finder.KeyHolder(key)", 1, true),
		"the reserved check runs before the client's binding check")
end)

Test("item finder: Enter searches the item in the open Auction House with its toast; with the Auction House closed it does nothing", function()
	local AH = Agio.UI.AHFrame
	local createdAH = AH == nil
	if createdAH then
		AH = {}
		Agio.UI.AHFrame = AH
	end
	local Core = Agio.AH
	local createdCore = Core == nil
	if createdCore then
		Core = {}
		Agio.AH = Core
	end
	local realShow, realHouse, realNotify = AH.ShowBuyItem, Core.GetOpenHouse, Agio.Kit.Notify
	local notes, calls = {}, {}
	Agio.Kit.Notify = function(text, kind) notes[#notes + 1] = { text = text, kind = kind } end
	local entry = { id = 7, name = "Hierro" }
	local function Reset()
		notes, calls = {}, {}
	end
	AH.ShowBuyItem = function(id)
		calls[#calls + 1] = "show:" .. id
		return true
	end

	-- The Auction House is open at the auctioneer: the item is selected in the Buy tab, with the toast.
	Core.GetOpenHouse = function() return "neutral" end
	AssertEq(Finder.OpenInAuctionHouse(entry), true, "an item is searched in the open Auction House")
	AssertEq(table.concat(calls, ","), "show:7", "the item is selected once")
	AssertEq(#notes, 1, "one toast")
	AssertEq(notes[1].text, Agio.Strings.T("finder", "opening", "Hierro"), "the toast names the item")
	AssertEq(notes[1].kind, "info", "an info toast")

	-- The Auction House is closed: nothing is searched, no window opens, no toast; the finder stays open (the owner's decision).
	Reset()
	Core.GetOpenHouse = function() return nil end
	AssertEq(Finder.OpenInAuctionHouse(entry), false, "with the Auction House closed the item is not searched")
	AssertEq(table.concat(calls, ","), "", "the window is not asked for the item")
	AssertEq(#notes, 0, "no toast when the Auction House is closed")

	AH.ShowBuyItem, Core.GetOpenHouse, Agio.Kit.Notify = realShow, realHouse, realNotify
	if createdAH then
		Agio.UI.AHFrame = nil
	end
	if createdCore then
		Agio.AH = nil
	end
end)

Test("item finder: the character breakdown reads the whole account, not only the logged-in character", function()
	local fh = assert(io.open("Agio/UI/ItemFinder.lua", "rb"))
	local src = (fh:read("*a"):gsub("\r\n", "\n"))
	fh:close()
	AssertTrue(src:find('Agio.Inventory.GetBreakdown("i:" .. id, { scope = "account" })', 1, true) ~= nil,
		"the row and detail breakdown use the account scope so every character holding the item is named")
end)

Test("item finder: the window has no keyboard footer: no hints, no footer text, so the shell draws no footer space", function()
	local h = assert(io.open("Agio/UI/ItemFinder.lua", "rb"))
	local text = h:read("*a"):gsub("\r\n", "\n")
	h:close()
	AssertTrue(text:find("hint_move", 1, true) == nil and text:find("key_arrows", 1, true) == nil, "the keyboard hints are gone")
	AssertTrue(text:find("footer:", 1, true) == nil and text:find("state.footer", 1, true) == nil, "the finder creates no footer text")
	AssertTrue(text:find("FOOTER_H", 1, true) == nil, "the list takes the window's bottom space")
end)

Test("item finder: the open item has no total line; the character lines are the only breakdown", function()
	local h = assert(io.open("Agio/UI/ItemFinder.lua", "rb"))
	local text = h:read("*a"):gsub("\r\n", "\n")
	h:close()
	AssertTrue(text:find("detail_total_label", 1, true) == nil, "the 'Total en la cuenta' line is gone")
	AssertTrue(text:find('T("char_cell"', 1, true) == nil, "the old cell text is no longer written")
end)

-- The class colour escape of a RGB triple, as the finder writes it into a text.
local function Code(r, g, b)
	return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

Test("item finder: the places of an item are the ones a character holds units in, in the prototype's order", function()
	local rows = {
		{ charKey = "A", source = "bank", count = 3 },
		{ charKey = "A", source = "bags", count = 0 },
		{ charKey = "B", source = "bags", count = 5 },
		{ charKey = "B", source = "other", count = 2 },
		{ charKey = "C", source = "mail", count = nil },
	}
	AssertEq(table.concat(Finder.UsedPlaces(rows), ","), "bags,bank,other", "bags, bank, then the others in the order they come: only the places with units")
	AssertEq(#Finder.UsedPlaces({ { charKey = "A", source = "bags", count = 0 } }), 0, "a place with no units is no column")
end)

Test("item finder: an open item gives one line per character that holds units, with its units by place and in total", function()
	local rows = {
		{ charKey = "A", source = "bank", count = 3 },
		{ charKey = "A", source = "bags", count = 0 },
		{ charKey = "B", source = "bags", count = 5 },
		{ charKey = "B", source = "other", count = 2 },
		{ charKey = "C", source = "bags", count = 0 },
	}
	local info = { A = { name = "Ana", class = "MAGE" }, B = { name = "Bruno" } }
	local data = Finder.CharacterLines(rows, info)
	AssertEq(table.concat(data.places, ","), "bags,bank,other", "the columns are the places in use")
	AssertEq(#data.lines, 2, "C holds no units: no line for it")
	AssertEq(data.lines[1].name, "Ana", "the first line is the first character of the breakdown")
	AssertEq(data.lines[1].class, "MAGE", "its class is kept for the colour")
	AssertEq(data.lines[1].units, 3, "its units in total")
	AssertEq(data.lines[1].cells.bank, 3, "its units in the bank")
	AssertEq(data.lines[1].cells.bags, nil, "no units in the bags: no cell text")
	AssertEq(data.lines[2].name, "Bruno", "the second character")
	AssertEq(data.lines[2].class, nil, "a character with no class has none")
	AssertEq(data.lines[2].units, 7, "the units in total of the second character")
	AssertEq(data.lines[2].cells.other, 2, "and its units in the other place")
	AssertEq(#Finder.CharacterLines({}, info).lines, 0, "an item nobody holds has no lines")
	AssertEq(#Finder.CharacterLines(rows, nil).places, 3, "without the character info the lines still come, named by their key")
	AssertEq(Finder.CharacterLines(rows, nil).lines[1].name, "A", "the key is the name when the name is unknown")
end)

Test("item finder: a name is in its class colour, and in the text colour when the class is unknown", function()
	local realColours = _G.RAID_CLASS_COLORS
	_G.RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 } }
	local ok, err = pcall(function()
		local text = Theme.ColorCode("text")
		AssertEq(Finder.ClassRgb("MAGE") ~= nil, true, "a known class has its colour")
		AssertEq(Finder.NameText("Ana", "MAGE"), Code(0.25, 0.78, 0.92) .. "Ana|r", "the name in the class colour")
		AssertEq(Finder.NameText("Bruno", nil), text .. "Bruno|r", "an unknown class keeps the text colour")
		AssertEq(Finder.NameText("Bruno", "NOPE"), text .. "Bruno|r", "a class the client does not know keeps the text colour")
		AssertEq(Finder.NamesText({ { name = "Ana", class = "MAGE" }, { name = "Bruno" } }),
			Code(0.25, 0.78, 0.92) .. "Ana|r" .. " · " .. text .. "Bruno|r", "closed rows join the names with a dot")
		AssertEq(Finder.NamesText({}), "", "no character, no names")
	end)
	_G.RAID_CLASS_COLORS = realColours
	if not ok then
		error(err, 0)
	end
end)

end
