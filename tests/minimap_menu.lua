-- Offline tests of the minimap menu entries (Agio/Core/Modules.lua: RegisterMinimapMenuEntry and MinimapMenuEntries): the
-- registration checks, the order, the hint and tag texts, the visible function and the Agio Sync gate. The registrations are
-- taken away with Modules.SnapshotForTests and given back with RestoreForTests, also when a check fails.
-- Loaded by tests/run.lua, after the module registry tests:
--   assert(loadfile("../tests/minimap_menu.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio.Modules and Agio.Strings and Agio.Theme and Agio.Theme.Icons, "minimap_menu: the core modules must be loaded first")

Agio.Strings.Register("menutest", {
	entry_one = { es = "Uno", en = "One" },
	entry_two = { es = "Dos", en = "Two" },
	entry_hint = { es = "pista", en = "hint" },
	entry_tag = { es = "ETIQUETA", en = "TAG" },
	tag_active = { es = "ACTIVA", en = "ACTIVE" },
	tag_paused = { es = "PAUSA", en = "PAUSED" },
})

local function Noop() end

-- Runs fn with the registrations taken away, and gives them back whatever happens.
local function WithRegistry(fn)
	local snap = Agio.Modules.SnapshotForTests()
	local ok, err = pcall(fn)
	Agio.Modules.RestoreForTests(snap)
	if not ok then
		error(err, 0)
	end
end

-- A registered module with no page, minimap entry or slash command: only what the menu tests need.
local function RegisterModule(key)
	return Agio.Modules.Register({ key = key, addon = "Agio_" .. key, ns = "menutest" })
end

local function Spec(key, extra)
	local spec = { key = key, ns = "menutest", labelKey = "entry_one", icon = "menu_settings", onClick = Noop }
	for k, v in pairs(extra or {}) do
		spec[k] = v
	end
	return spec
end

-- The keys of the entries offered now, in order, joined with commas.
local function OfferedKeys()
	local keys = {}
	for _, entry in ipairs(Agio.Modules.MinimapMenuEntries()) do
		keys[#keys + 1] = entry.key
	end
	return table.concat(keys, ",")
end

Test("minimap menu: an entry needs a registered module, a text, an icon and a function", function()
	WithRegistry(function()
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_nobody")), false, "a module that is not registered is refused")
		RegisterModule("menu_a")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a", { icon = "no_such_icon" })), false, "an unknown icon is refused")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a", { onClick = "run" })), false, "an onClick that is not a function is refused")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a", { labelKey = "" })), false, "an empty label key is refused")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a", { order = "first" })), false, "a non-number order is refused")
		AssertEq(OfferedKeys(), "", "a refused entry is not offered")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a")), true, "a valid entry is registered")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_a")), false, "a second entry for the same module is refused")
		AssertEq(OfferedKeys(), "menu_a", "the module's one entry is offered")
	end)
end)

Test("minimap menu: entries are offered in order, the lower order first, then by registration", function()
	WithRegistry(function()
		RegisterModule("menu_b")
		RegisterModule("menu_c")
		RegisterModule("menu_d")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_b", { order = 30 })), true, "b registered")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_c", { order = 10 })), true, "c registered")
		AssertEq(Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_d", { order = 30 })), true, "d registered")
		AssertEq(OfferedKeys(), "menu_c,menu_b,menu_d", "order 10 first, then the equal orders in registration order")
	end)
end)

Test("minimap menu: the visible function filters the entries, Agio Sync never does", function()
	WithRegistry(function()
		RegisterModule("menu_e")
		RegisterModule("menu_f")
		RegisterModule("menu_g")
		RegisterModule("menu_h")
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_e", { visible = function() return false end }))
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_f", { visible = function() error("the visible check failed") end }))
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_g", { order = 20 }))
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_h", { visible = function() return true end }))
		local savedSync = Agio.Sync
		local ok, err = pcall(function()
			Agio.Sync = { IsPresent = function() return false end }
			AssertEq(OfferedKeys(), "menu_g,menu_h", "without Agio Sync: hidden and failing entries are filtered")
			Agio.Sync = { IsPresent = function() return true end }
			AssertEq(OfferedKeys(), "menu_g,menu_h", "the same entries with Agio Sync")
		end)
		Agio.Sync = savedSync
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("minimap menu: the label, the hint and the tag are texts of the module's namespace in the client language", function()
	WithRegistry(function()
		RegisterModule("menu_i")
		RegisterModule("menu_j")
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_i", { labelKey = "entry_one", hintKey = "entry_hint", tagKey = "entry_tag" }))
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_j", {
			labelKey = "entry_two",
			hint = function() return nil end,
			order = 60,
		}))
		local entries = Agio.Modules.MinimapMenuEntries()
		AssertEq(#entries, 2, "two entries are offered")
		AssertEq(entries[1].label, Agio.Strings.T("menutest", "entry_one"), "the label is the text of its key")
		AssertEq(entries[1].hint, Agio.Strings.T("menutest", "entry_hint"), "a fixed hint is shown")
		AssertEq(entries[1].tag, Agio.Strings.T("menutest", "entry_tag"), "the tag is shown")
		AssertEq(entries[2].hint, nil, "a hint function that returns nothing shows no hint")
		AssertEq(entries[2].tag, nil, "an entry without a tag has none")
		AssertEq(entries[2].icon, "menu_settings", "the icon is the registered name")
		AssertEq(entries[2].onClick, Noop, "the action is the registered function")
	end)
end)

Test("minimap menu: a module that is not registered offers no entry and no minimap menu line", function()
	WithRegistry(function()
		AssertEq(OfferedKeys(), "", "with no registration the menu has no module entry")
		AssertEq(Agio.Modules.MinimapAction("middle"), nil, "with no registration the middle click has no action")
	end)
end)


Test("minimap menu: a dynamic tag follows its state with its tone (green or warn), and shows nothing when the state has none", function()
	WithRegistry(function()
		RegisterModule("menu_state")
		local state = "idle"
		Agio.Modules.RegisterMinimapMenuEntry(Spec("menu_state", { tag = function()
			if state == "running" then return { key = "tag_active", tone = "green" } end
			if state == "paused" then return { key = "tag_paused", tone = "warn" } end
			return nil
		end }))
		local function Tag()
			local e = Agio.Modules.MinimapMenuEntries()[1]
			return e.tag, e.tagRole
		end
		state = "running"
		local text, role = Tag()
		AssertEq(text, Agio.Strings.T("menutest", "tag_active"), "running shows the active tag")
		AssertEq(role, "good", "running is green")
		state = "paused"
		text, role = Tag()
		AssertEq(text, Agio.Strings.T("menutest", "tag_paused"), "paused shows the paused tag")
		AssertEq(role, "warn", "paused uses the warning colour")
		state = "idle"
		text, role = Tag()
		AssertEq(text, nil, "idle shows no tag")
		AssertEq(role, nil, "and no tone")
	end)
end)
end
