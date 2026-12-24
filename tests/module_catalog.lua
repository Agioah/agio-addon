-- Offline tests of the module catalog (Agio.Modules.Catalog) and of the addon reads it is built from (Agio.AddonsAdapter).
-- The catalog comes from the TOC fields of the installed addon folders (X-Agio-Module, X-Agio-Order, X-Agio-UsesSync), so the
-- configuration window lists an installed module that is off, lists nothing for a folder that is not installed, and keeps the
-- order and the sync gate of the modules. The addon list is the suite's real TOC files (_G.__addonScan, set by tests/run.lua).
-- Loaded by tests/run.lua, after the module registry tests:
--   assert(loadfile("../tests/module_catalog.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio.Modules and Agio.AddonsAdapter and _G.__addonScan and _G.__addonApi,
	"module_catalog: the core modules and the addon scan must be loaded first")

-- The suite's modules as their TOC files declare them, in the order of the catalog.
local EXPECTED = {
	{ key = "ah", addon = "Agio_AH", order = 10 },
	{ key = "tooltips", addon = "Agio_Tooltips", order = 20 },
	{ key = "mail", addon = "Agio_Mail", order = 30 },
	{ key = "prof", addon = "Agio_Professions", order = 40 },
	{ key = "accounting", addon = "Agio_Accounting", order = 50 },
	{ key = "deals", addon = "Agio_Deals", order = 60, usesSync = true },
	{ key = "farm", addon = "Agio_Farm", order = 70 },
}

-- Runs fn with the client's addon list over `scan` (a list of addon entries) and the enable states; restores the list after.
local function WithScan(scan, states, fn)
	local saved = _G.C_AddOns
	_G.C_AddOns = _G.__addonApi(scan, states or {}, {})
	local ok, err = pcall(fn)
	_G.C_AddOns = saved
	if not ok then
		error(err, 0)
	end
end

-- The real folders, minus the ones `drop` names.
local function RealFolders(drop)
	local scan = {}
	for _, addon in ipairs(_G.__addonScan) do
		if not (drop and drop[addon.name]) then
			scan[#scan + 1] = addon
		end
	end
	return scan
end

-- A folder that is not part of the suite, with the TOC fields given.
local function Fake(name, title, meta)
	meta = meta or {}
	meta.Title = meta.Title or title
	return { name = name, title = title, meta = meta }
end

local function FindEntry(catalog, key)
	for _, entry in ipairs(catalog) do
		if entry.key == key then
			return entry
		end
	end
	return nil
end

Test("catalog: the suite's modules come from their TOC fields, in order, and only Arbitrage is sync-gated", function()
	local catalog = Agio.Modules.Catalog()
	AssertEq(#catalog, #EXPECTED, "the catalog lists the seven modules of the suite")
	for i, want in ipairs(EXPECTED) do
		local got = catalog[i]
		AssertEq(got.key, want.key, "catalog entry " .. i .. " key")
		AssertEq(got.addon, want.addon, "catalog entry " .. i .. " addon folder")
		AssertEq(got.order, want.order, "catalog entry " .. i .. " order from X-Agio-Order")
		AssertEq(got.usesSync, want.usesSync == true, want.key .. " SYNC tag from X-Agio-UsesSync")
	end
end)

Test("catalog: a title has no colour codes (the TOC title of Agio_AH reads Agio Auction House)", function()
	local catalog = Agio.Modules.Catalog()
	AssertEq(FindEntry(catalog, "ah").title, "Agio Auction House", "the plain title of the Auction House module")
	for _, entry in ipairs(catalog) do
		AssertTrue(entry.title ~= "" and not entry.title:find("|", 1, true), entry.key .. " has a plain title")
	end
end)

Test("catalog: an installed folder that is switched off keeps its entry (only its switch is offered)", function()
	WithScan(RealFolders(), { Agio_Farm = 0 }, function()
		AssertEq(Agio.Modules.Enabled("Agio_Farm"), false, "the farm folder reads as off")
		AssertTrue(FindEntry(Agio.Modules.Catalog(), "farm") ~= nil, "the installed-but-off farm module is in the catalog")
	end)
end)

Test("catalog: a folder that is not installed has no entry, and the others keep theirs", function()
	WithScan(RealFolders({ Agio_Farm = true }), {}, function()
		AssertEq(Agio.Modules.Installed("Agio_Farm"), false, "the farm folder is not installed")
		local catalog = Agio.Modules.Catalog()
		AssertEq(FindEntry(catalog, "farm"), nil, "a module that is not installed has no catalog entry")
		AssertEq(#catalog, #EXPECTED - 1, "the other six modules are listed")
		AssertTrue(FindEntry(catalog, "deals") ~= nil, "the other modules keep their entries")
	end)
end)

Test("catalog: the first folder that declares a key is kept; a key that is not lower-case is skipped; an order defaults to 50", function()
	local scan = RealFolders()
	scan[#scan + 1] = Fake("Agio_FarmCopy", "|cffDCA77FAgio|r Copia", { ["X-Agio-Module"] = "farm", ["X-Agio-Order"] = "99" })
	scan[#scan + 1] = Fake("Agio_Broken", "Broken", { ["X-Agio-Module"] = "Bad Key" })
	scan[#scan + 1] = Fake("Agio_Zeta", "|cffDCA77FAgio|r Zeta", { ["X-Agio-Module"] = "zeta", ["X-Agio-UsesSync"] = "0" })
	WithScan(scan, {}, function()
		local catalog = Agio.Modules.Catalog()
		local farms = 0
		for _, entry in ipairs(catalog) do
			if entry.key == "farm" then
				farms = farms + 1
				AssertEq(entry.addon, "Agio_Farm", "the first folder that declares farm is the one kept")
			end
		end
		AssertEq(farms, 1, "a key is listed once")
		AssertEq(FindEntry(catalog, "Bad Key"), nil, "a key with a space is not listed")
		local zeta = FindEntry(catalog, "zeta")
		AssertTrue(zeta ~= nil, "a module without X-Agio-Order is listed")
		AssertEq(zeta.order, 50, "without X-Agio-Order the module sorts at 50")
		AssertEq(zeta.usesSync, false, "X-Agio-UsesSync other than 1 gives no tag")
		AssertEq(zeta.title, "Agio Zeta", "its title is the TOC title without colour codes")
	end)
end)

Test("adapter: the installed folders are listed with their titles; metadata reads a TOC field or nil; a load answers the client", function()
	local listed = Agio.AddonsAdapter.ListInstalled()
	AssertEq(#listed, #_G.__addonScan, "every folder of the scan is listed")
	AssertEq(listed[1].name, _G.__addonScan[1].name, "the folders are listed in the client's order")
	AssertEq(Agio.AddonsAdapter.Metadata("Agio_Farm", "X-Agio-Module"), "farm", "a declared field is read")
	AssertEq(Agio.AddonsAdapter.Metadata("Agio_Farm", "X-Agio-Missing"), nil, "an undeclared field reads as nil")
	AssertEq(Agio.AddonsAdapter.Load("Agio_Farm"), true, "an installed folder loads on demand")
	AssertEq(Agio.AddonsAdapter.Load("Agio_Missing"), false, "a missing folder is refused by the client")
end)
end
