-- Offline tests of the module registry (Agio/Core/Modules.lua), its addon adapter (Agio/Adapters/AddonsAdapter.lua) and the
-- hosts that render from it: the configuration window's navigation, the minimap button and the /agio help.
-- The hosts run against a small widget stub (the WoW frame methods; every other Capitalised method is a no-op). The
-- registrations are taken away with Modules.SnapshotForTests and given back with RestoreForTests.
-- Loaded by tests/run.lua, after the farm and arbitrage files (their registrations are the "loaded" state):
--   assert(loadfile("../tests/module_registry.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio.Modules and Agio.AddonsAdapter and Agio.Strings, "module_registry: the core modules must be loaded first")

-- ---------------------------------------------------------------------------
-- Widget stub
-- ---------------------------------------------------------------------------
local function Noop() end
local created = {}     -- every frame, texture and font string, in creation order
local timers = {}
local toasts = {}
local tooltipLines = {}
local saved = {}       -- globals replaced by the stub, restored by RestoreGlobals

local M = {}           -- widget methods that return something; any other Capitalised key is a no-op
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then
		return v
	end
	if type(k) == "string" and k:match("^%u") then
		return Noop
	end
	return nil
end

local function NewPiece(kind, owner, name)
	local f = setmetatable({
		__type = kind or "Frame", __name = name, __parent = owner, __shown = true, __scripts = {},
		__children = {}, __text = "", __w = 100, __h = 20, __alpha = 1, __enabled = true, __attrs = {},
	}, Meta)
	if type(owner) == "table" and owner.__children then
		owner.__children[#owner.__children + 1] = f
	end
	created[#created + 1] = f
	return f
end

local function NewFrame(kind, name, parent)
	return NewPiece(kind, parent, name)
end

function M:SetScript(event, fn) self.__scripts[event] = fn end
function M:GetScript(event) return self.__scripts[event] end
function M:HookScript(event, fn)
	local prev = self.__scripts[event]
	self.__scripts[event] = function(...)
		if prev then prev(...) end
		return fn(...)
	end
end
function M:Show() self.__shown = true end
function M:Hide() self.__shown = false end
function M:IsShown() return self.__shown == true end
function M:IsVisible() return self.__shown == true end
function M:SetShown(v) self.__shown = v and true or false end
function M:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetStringWidth() return #tostring(self.__text or "") * 7 end
function M:GetStringHeight() return 12 end
function M:GetObjectType() return self.__type end
function M:IsObjectType(t) return self.__type == t end
function M:GetParent() return self.__parent end
function M:SetParent(p)
	if type(self.__parent) == "table" and self.__parent.__children then
		for i, c in ipairs(self.__parent.__children) do
			if c == self then table.remove(self.__parent.__children, i) break end
		end
	end
	self.__parent = p
	if type(p) == "table" and p.__children then p.__children[#p.__children + 1] = self end
end
function M:GetName() return self.__name end
function M:GetChildren() return unpack(self.__children) end
function M:GetNumChildren() return #self.__children end
function M:GetAlpha() return self.__alpha end
function M:SetAlpha(a) self.__alpha = a end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:IsMouseEnabled() return true end
function M:IsMouseOver() return false end
function M:HasFocus() return false end
function M:GetFrameLevel() return 1 end
function M:GetScale() return 1 end
function M:GetEffectiveScale() return 1 end
function M:GetLeft() return 0 end
function M:GetRight() return self.__w end
function M:GetTop() return self.__h end
function M:GetBottom() return 0 end
function M:GetNumPoints() return 1 end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:SetAttribute(k, v) self.__attrs[k] = v end
function M:GetAttribute(k) return self.__attrs[k] end
function M:RegisterEvent() end
function M:UnregisterEvent() end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end

local function SetGlobal(name, value)
	saved[#saved + 1] = { name, rawget(_G, name) }
	_G[name] = value
end

local function RestoreGlobals()
	for i = #saved, 1, -1 do
		_G[saved[i][1]] = saved[i][2]
	end
	saved = {}
end

-- The addon list of the stub: the folders in `installed` exist; `states` gives the enable state (0 off, 2 on).
-- The folders of the suite's real TOC files that `installed` names; the metadata is the one the TOC files carry.
-- The fake's SaveAddOns counts the saves in calls.saved (the client writes the list there before a reload).
local function InstallAddons(installed, states)
	local calls = { disabled = {}, enabled = {}, saved = 0 }
	local scan = {}
	for _, addon in ipairs(_G.__addonScan) do
		if installed[addon.name] then scan[#scan + 1] = addon end
	end
	local api = _G.__addonApi(scan, states, calls)
	api.SaveAddOns = function() calls.saved = calls.saved + 1 end
	SetGlobal("C_AddOns", api)
	return calls
end

-- Runs fn with the widget stub installed and every global restored afterwards, even when fn fails.
local function WithClient(fn)
	created, timers, toasts, tooltipLines = {}, {}, {}, {}
	SetGlobal("CreateFrame", NewFrame)
	SetGlobal("UIParent", NewFrame("Frame", "UIParent"))
	SetGlobal("Minimap", NewFrame("Frame", "Minimap"))
	SetGlobal("GameTooltip", NewFrame("GameTooltip", "GameTooltip"))
	GameTooltip.AddLine = function(_, text) tooltipLines[#tooltipLines + 1] = tostring(text) end
	GameTooltip.SetText = function(_, text) tooltipLines[#tooltipLines + 1] = tostring(text) end
	SetGlobal("UISpecialFrames", {})
	SetGlobal("SlashCmdList", {})
	SetGlobal("InCombatLockdown", function() return false end)
	SetGlobal("GetLocale", function() return "esMX" end)
	SetGlobal("GetTime", function() return 1000 end)
	SetGlobal("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
	SetGlobal("GameMenuFrame", nil)
	SetGlobal("Settings", nil)
	SetGlobal("HideUIPanel", function(frame) frame:Hide() end)
	SetGlobal("hooksecurefunc", function() end)
	SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = function(_, msg) tooltipLines[#tooltipLines + 1] = tostring(msg) end })
	local realNotify = Agio.Kit.Notify
	Agio.Kit.Notify = function(msg) toasts[#toasts + 1] = tostring(msg) end
	local ok, err = pcall(fn)
	Agio.Kit.Notify = realNotify
	RestoreGlobals()
	if not ok then error(err, 0) end
end

-- Loads the configuration window's files fresh (the window is built from the registry when it opens).
local WINDOW_FILES = {
	"Agio/UI/Config/ConfigStrings.lua",
	"Agio/UI/Config/ConfigTooltips.lua",
	"Agio/UI/Config/ConfigColumns.lua",
	"Agio/UI/Config/ConfigAH.lua",
	"Agio/UI/Config/ConfigMail.lua",
	"Agio_Professions/UI/ConfigProfessionsPage.lua",
	"Agio_Accounting/UI/ConfigAccounting.lua",
	"Agio_Deals/UI/ConfigDealsPage.lua",
	"Agio_Farm/UI/ConfigFarmPage.lua",
	"Agio/UI/Config/ConfigUI.lua",
	"Agio/UI/Config/ConfigGame.lua",
	"Agio/UI/Config/ConfigData.lua",
	"Agio/UI/Config/ConfigAbout.lua",
	"Agio/UI/ConfigWindow.lua",
}

local function LoadWindow()
	for i = 1, #WINDOW_FILES do
		local chunk, err = loadfile(WINDOW_FILES[i])
		assert(chunk, "no carga " .. WINDOW_FILES[i] .. ": " .. tostring(err))
		chunk()
	end
end

local function CT(key, ...)
	return Agio.UI.ConfigText(key, ...)
end

-- Every frame and text under a root (the children, depth first).
local function Subtree(root, out)
	out = out or {}
	for _, c in ipairs(root.__children or {}) do
		out[#out + 1] = c
		Subtree(c, out)
	end
	return out
end

local function FindFrame(name)
	for _, f in ipairs(created) do
		if f.__name == name then return f end
	end
	return nil
end

local function HasText(root, text)
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "FontString" and w.__text == text then return true end
	end
	return false
end

local function AnyTextContains(root, fragment)
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "FontString" and type(w.__text) == "string" and w.__text:find(fragment, 1, true) then
			return true
		end
	end
	return false
end

-- Runs fn with the registry taken away (no module registered), and gives it back afterwards.
local function WithoutRegistry(fn)
	local snap = Agio.Modules.SnapshotForTests()
	local ok, err = pcall(fn)
	Agio.Modules.RestoreForTests(snap)
	if not ok then error(err, 0) end
end

-- The warnings and errors logged since a mark (a sequence number), by event.
local function LogMark()
	local mark = 0
	for _, e in ipairs(Agio.GetLogs()) do
		local seq = tonumber(e.seq) or 0
		if seq > mark then mark = seq end
	end
	return mark
end

local function LoggedSince(mark, event)
	local n = 0
	for _, e in ipairs(Agio.GetLogs()) do
		if (tonumber(e.seq) or 0) > mark and e.event == event then n = n + 1 end
	end
	return n
end

-- A fixture module used by the registry tests; it is never shown in a window or a menu.
local function Fixture(key, extra)
	local spec = { key = key, addon = "Agio_" .. key:gsub("^%l", string.upper) }
	for k, v in pairs(extra or {}) do spec[k] = v end
	return spec
end

-- ---------------------------------------------------------------------------
-- Registry
-- ---------------------------------------------------------------------------
Test("registry: a valid spec is registered; Has and Each report it, in registration order", function()
	WithoutRegistry(function()
		AssertEq(Agio.Modules.Register(Fixture("alpha", { configPage = { key = "alpha", labelKey = "cfg_mod_ah" } })), true,
			"alpha registers")
		AssertEq(Agio.Modules.Register(Fixture("beta", { configPage = { key = "beta", labelKey = "cfg_mod_mail", order = 5 } })), true,
			"beta registers")
		AssertEq(Agio.Modules.Has("alpha"), true, "alpha is registered")
		AssertEq(Agio.Modules.Has("gamma"), false, "gamma is not registered")
		local keys = {}
		for _, spec in Agio.Modules.Each() do keys[#keys + 1] = spec.key end
		AssertEq(#keys, 2, "two modules are listed")
		AssertEq(keys[1], "alpha", "the first registered is listed first")
		AssertEq(keys[2], "beta", "then the second")
		local pages = nil
		for _, spec in Agio.Modules.Each() do
			if spec.key == "beta" then pages = spec.pages end
		end
		AssertEq(pages[1].order, 5, "the page keeps its order")
		AssertEq(pages[1].usesSync, false, "a page has no SYNC tag unless it says so")
	end)
end)

Test("registry: an invalid spec is refused with a warning and leaves nothing behind", function()
	WithoutRegistry(function()
		local cases = {
			{ "no key", { addon = "Agio_X" } },
			{ "no addon", { key = "x1" } },
			{ "page without labelKey", Fixture("x2", { configPage = { key = "x2" } }) },
			{ "page with a bad order", Fixture("x3", { configPage = { key = "x3", labelKey = "cfg_mod_ah", order = "late" } }) },
			{ "minimap on the right button", Fixture("x4", { ns = "x4", minimap = { { button = "right", labelKey = "k", onClick = Noop } } }) },
			{ "slash without ns", Fixture("x5", { slash = { { name = "x5", helpKey = "h", handler = Noop } } }) },
			{ "slash without handler", Fixture("x6", { ns = "x6", slash = { { name = "x6", helpKey = "h" } } }) },
			{ "slash named config", Fixture("x7", { ns = "x7", slash = { { name = "config", helpKey = "h", handler = Noop } } }) },
		}
		for _, case in ipairs(cases) do
			local mark = LogMark()
			local ok = Agio.Modules.Register(case[2])
			AssertEq(ok, false, case[1] .. " is refused")
			AssertEq(LoggedSince(mark, "module.invalid") >= 1, true, case[1] .. " is logged as module.invalid")
		end
		local n = 0
		for _ in Agio.Modules.Each() do n = n + 1 end
		AssertEq(n, 0, "no refused spec is kept")
		AssertEq(Agio.moduleSlashCommands["x6"], nil, "a refused slash entry is not registered")
		AssertEq(Agio.moduleSlashCommands["config"], nil, "the core subcommand cannot be replaced")
	end)
end)

Test("registry: a repeated key, page key or subcommand is refused with a warning; the first one stays", function()
	WithoutRegistry(function()
		local first = Fixture("dup", { configPage = { key = "dup", labelKey = "cfg_mod_ah" } })
		AssertEq(Agio.Modules.Register(first), true, "the first registration")
		local mark = LogMark()
		AssertEq(Agio.Modules.Register(Fixture("dup", { configPage = { key = "dup2", labelKey = "cfg_mod_ah" } })), false,
			"the same key again is refused")
		AssertEq(LoggedSince(mark, "module.duplicate") >= 1, true, "the repeated key is logged as module.duplicate")
		AssertEq(Agio.Modules.Register(Fixture("other", { configPage = { key = "dup", labelKey = "cfg_mod_mail" } })), false,
			"a page key already used is refused")
		AssertEq(Agio.Modules.Register(Fixture("tool", { ns = "tool", slash = { { name = "tooltest", helpKey = "h", handler = Noop } } })),
			true, "a new subcommand registers")
		AssertEq(Agio.Modules.Register(Fixture("tool2", { ns = "tool", slash = { { name = "tooltest", helpKey = "h", handler = Noop } } })),
			false, "a subcommand name already used is refused")
	end)
end)

Test("registry: a subcommand's help line is its module's text, and the help lists it only while its gate is open", function()
	WithClient(function() WithoutRegistry(function()
		local open = false
		Agio.Strings.Register("fixture_help", { line = { es = " · /agio gatecmd", en = " · /agio gatecmd" } })
		AssertEq(Agio.Modules.Register(Fixture("gated", {
			ns = "fixture_help",
			slash = { { name = "gatecmd", helpKey = "line", handler = Noop, gate = function() return open end } },
		})), true, "the gated module registers")
		local base = Agio.Strings.T("slash", "help")
		Agio.HandleSlashCommand("")
		AssertEq(tooltipLines[#tooltipLines]:find("gatecmd", 1, true), nil, "a closed gate is not in the help")
		AssertEq(tooltipLines[#tooltipLines]:find(base, 1, true) ~= nil, true, "the base help is printed")
		open = true
		Agio.HandleSlashCommand("")
		AssertEq(tooltipLines[#tooltipLines]:find(" · /agio gatecmd", 1, true) ~= nil, true,
			"an open gate lists the module's own help line")
	end) end)
end)

Test("registry: the base help is the core's line alone without the farm and arbitrage modules", function()
	WithClient(function() WithoutRegistry(function()
		tooltipLines = {}
		Agio.HandleSlashCommand("")
		local printed = tooltipLines[#tooltipLines] or ""
		AssertEq(printed:find("/agio farm", 1, true), nil, "no /agio farm line without Agio_Farm")
		AssertEq(printed:find("/agio deals", 1, true), nil, "no /agio deals line without Agio_Deals")
		-- The core's line lists its own subcommands (config and welcome, as in Core/Init.lua), and nothing else is added.
		local base = Agio.Strings.T("slash", "help")
		-- The line is printed after the addon's coloured chat prefix.
		AssertEq(printed:sub(-#base), base, "the help is the core's line alone, listing config and welcome, and adds no module subcommand")
		local _, slashes = printed:gsub("/agio ", "")
		local _, baseSlashes = base:gsub("/agio ", "")
		AssertEq(slashes, baseSlashes, "the help adds no subcommand beyond the core's line")
		tooltipLines = {}
		Agio.HandleSlashCommand("farm")
		AssertEq(#tooltipLines, 1, "an unknown subcommand prints the help once")
		AssertEq(tooltipLines[1]:find("/agio farm", 1, true), nil, "and the help does not list farm")
	end) end)
end)

-- ---------------------------------------------------------------------------
-- Adapter: the client's addon list
-- ---------------------------------------------------------------------------
Test("adapter: an installed folder is installed, a missing one is not; the enable state and the switch go through the client", function()
	WithClient(function()
		local states = { Agio_Farm = 0 }
		local calls = InstallAddons({ Agio_Farm = true }, states)
		AssertEq(Agio.Modules.Installed("Agio_Farm"), true, "an installed folder is installed")
		AssertEq(Agio.Modules.Installed("Agio_Missing"), false, "a folder the client does not list is not installed")
		AssertEq(Agio.Modules.Installed(""), false, "an empty folder name is not installed")
		AssertEq(Agio.Modules.Enabled("Agio_Farm"), false, "a folder with state 0 is off")
		Agio.Modules.SetEnabled("Agio_Farm", true)
		AssertEq(calls.enabled[1], "Agio_Farm", "the switch on calls the client with the folder")
		AssertEq(calls.saved, 1, "the switch on saves the client's addon list once")
		AssertEq(Agio.Modules.Enabled("Agio_Farm"), true, "and the folder reads as on")
		Agio.Modules.SetEnabled("Agio_Farm", false)
		AssertEq(calls.disabled[1], "Agio_Farm", "the switch off calls the client with the folder")
		AssertEq(calls.saved, 2, "the switch off saves the client's addon list too")
	end)
end)

Test("adapter: a client without SaveAddOns still gets the disable call and the switch does not error", function()
	WithClient(function()
		local states = { Agio_Farm = 2 }
		local calls = InstallAddons({ Agio_Farm = true }, states)
		_G.C_AddOns.SaveAddOns = nil
		SetGlobal("SaveAddOns", nil)
		local ok, err = pcall(Agio.Modules.SetEnabled, "Agio_Farm", false)
		AssertEq(ok, true, "the switch off does not error without a save function: " .. tostring(err))
		AssertEq(calls.disabled[1], "Agio_Farm", "the switch off still calls DisableAddOn with the folder")
		AssertEq(calls.saved, 0, "no save happens when the client has none")
	end)
end)

Test("adapter: the installed folders are read from the client's indexed list; a name query answered MISSING is not installed", function()
	WithClient(function()
		local listed = { "Agio", "agio_farm" }
		SetGlobal("C_AddOns", {
			GetNumAddOns = function() return #listed end,
			GetAddOnInfo = function(q)
				if type(q) == "number" then return listed[q] end
				return q, nil, nil, false, "MISSING"
			end,
		})
		AssertEq(Agio.Modules.Installed("Agio_Farm"), true, "a listed folder is installed, case ignored")
		AssertEq(Agio.Modules.Installed("Agio_Deals"), false, "a folder the indexed list lacks is not installed")
		SetGlobal("C_AddOns", {
			GetAddOnInfo = function(q) return q, nil, nil, false, "MISSING" end,
		})
		AssertEq(Agio.Modules.Installed("Agio_Deals"), false, "without the count, a MISSING answer is not installed")
	end)
end)

-- ---------------------------------------------------------------------------
-- Configuration window navigation
-- ---------------------------------------------------------------------------
local function SidebarKeys(cw)
	local out = {}
	for _, key in ipairs(cw.GetFrame().content:GetSidebarOrder()) do out[key] = true end
	return out
end

Test("navigation: a loaded module lists the page it registered (farm)", function()
	WithClient(function()
		InstallAddons({ Agio_Farm = true }, { Agio_Farm = 2 })
		LoadWindow()
		Agio.UI.OpenConfig("test")
		local cw = Agio.UI.ConfigWindow
		local keys = SidebarKeys(cw)
		AssertEq(keys.farm, true, "the farming entry is listed")
		AssertEq(keys.game, true, "the quality-of-life core entry is listed")
		AssertEq(cw.SelectPage("farm", "test"), true, "the farming page is selected")
		AssertEq(cw.SelectPage("game", "test"), true, "the quality-of-life page is selected")
	end)
end)

Test("navigation: an installed module that is off keeps its entry with the enable switch; core pages stay listed", function()
	WithClient(function()
		InstallAddons({ Agio_Farm = true }, { Agio_Farm = 0 })
		WithoutRegistry(function()
			LoadWindow()
			Agio.UI.OpenConfig("test")
			local cw = Agio.UI.ConfigWindow
			local keys = SidebarKeys(cw)
			AssertEq(keys.farm, true, "the installed, off farming module keeps its entry")
			AssertEq(keys.game, true, "the quality-of-life core page stays listed")
			AssertEq(cw.SelectPage("game", "test"), true, "and it can still be selected")
			AssertEq(cw.SelectPage("farm", "test"), true, "its entry selects its page")
			AssertEq(HasText(cw.GetFrame(), CT("cfg_mod_disabled_msg", CT("cfg_mod_farm"))), true,
				"the page of an off module shows its enable switch only (the disabled banner)")
		end)
	end)
end)

Test("navigation: a module that is not installed has no entry, no page and no text of its own", function()
	WithClient(function()
		InstallAddons({}, {})
		WithoutRegistry(function()
			LoadWindow()
			Agio.UI.OpenConfig("test")
			local cw = Agio.UI.ConfigWindow
			local keys = SidebarKeys(cw)
			AssertEq(keys.farm, nil, "no farming entry")
			AssertEq(keys.game, true, "quality-of-life core entry stays listed")
			AssertEq(keys.prof, nil, "no professions entry")
			AssertEq(cw.SelectPage("farm", "test"), false, "the farming page cannot be selected")
			AssertEq(cw.SelectPage("prof", "test"), false, "the professions page cannot be selected")
			local root = cw.GetFrame()
			AssertEq(HasText(root, CT("cfg_mod_farm")), false, "the farming label is not in the window")
			AssertEq(AnyTextContains(root, "no está cargado"), false, "no 'not loaded' note of a module is in the window")
			AssertEq(AnyTextContains(root, "Agio_Professions"), false, "no addon name is in the window")
			AssertEq(keys.ui, true, "the core pages are listed")
		end)
	end)
end)

-- ---------------------------------------------------------------------------
-- Minimap button
-- ---------------------------------------------------------------------------
-- Loads MinimapButton.lua with its creation callback run at once, and returns the button.
local function MinimapButtonOf()
	local realOnReady = Agio.OnReady
	local ready = nil
	Agio.OnReady = function(fn) ready = fn end
	local chunk, err = loadfile("Agio/UI/MinimapButton.lua")
	assert(chunk, "no carga MinimapButton.lua: " .. tostring(err))
	chunk()
	Agio.OnReady = realOnReady
	if ready then ready() end
	return FindFrame("AgioMinimapButton")
end

Test("minimap: with Agio_Farm registered its middle click is the farm's, and the tooltip has its two lines", function()
	WithClient(function()
		LoadWindow()
		local button = MinimapButtonOf()
		AssertTrue(button ~= nil, "the minimap button is created")
		tooltipLines = {}
		button.__scripts.OnEnter(button)
		AssertEq(#tooltipLines, 2, "the tooltip has two lines: the title and the left click")
		AssertEq(tooltipLines[2], Agio.Strings.T("minimap", "tooltip_left"), "the second line is the left click")
		local widget = Agio.FarmWidget
		local toggles = 0
		Agio.FarmWidget = { Toggle = function() toggles = toggles + 1 end }
		button.__scripts.OnClick(button, "MiddleButton")
		Agio.FarmWidget = widget
		AssertEq(toggles, 1, "the middle click runs the farm's action")
	end)
end)

Test("minimap: without Agio_Farm there is no middle line, the middle click does nothing and shows no toast", function()
	WithClient(function()
		WithoutRegistry(function()
			LoadWindow()
			local button = MinimapButtonOf()
			AssertTrue(button ~= nil, "the minimap button is created")
			tooltipLines = {}
			button.__scripts.OnEnter(button)
			AssertEq(#tooltipLines, 2, "the tooltip has the same two lines without the farm")
			AssertEq(tooltipLines[2], Agio.Strings.T("minimap", "tooltip_left"), "the second line is the left click")
			for _, w in ipairs(created) do
				AssertEq(type(w.__text) == "string" and w.__text:find("Farmeo", 1, true) ~= nil, false, "no text names the farm")
			end
			local widget = Agio.FarmWidget
			local toggles = 0
			Agio.FarmWidget = { Toggle = function() toggles = toggles + 1 end }
			toasts = {}
			button.__scripts.OnClick(button, "MiddleButton")
			Agio.FarmWidget = widget
			AssertEq(toggles, 0, "the middle click does not reach a widget")
			AssertEq(#toasts, 0, "the middle click shows no toast")
		end)
	end)
end)

Test("registry: a name repeated inside one spec (a page key or a subcommand) refuses the whole spec", function()
	WithoutRegistry(function()
		local mark = LogMark()
		AssertEq(Agio.Modules.Register(Fixture("twice", { configPage = {
			{ key = "tw", labelKey = "cfg_mod_ah" },
			{ key = "tw", labelKey = "cfg_mod_mail" },
		} })), false, "a page key repeated in one spec is refused")
		AssertEq(LoggedSince(mark, "module.duplicate") >= 1, true, "the repeated page key is logged as module.duplicate")
		AssertEq(Agio.Modules.Register(Fixture("twicecmd", { ns = "tw", slash = {
			{ name = "twcmd", helpKey = "h", handler = Noop },
			{ name = "TwCmd", helpKey = "h", handler = Noop },
		} })), false, "a subcommand name repeated in one spec (case aside) is refused")
		local n = 0
		for _ in Agio.Modules.Each() do n = n + 1 end
		AssertEq(n, 0, "nothing of a refused spec is kept")
		AssertEq(Agio.moduleSlashCommands["twcmd"], nil, "the refused subcommand is not registered")
		AssertEq(Agio.Modules.Register(Fixture("tw", { configPage = { key = "tw", labelKey = "cfg_mod_ah" } })), true,
			"the page key is free after the refusal")
	end)
end)
end
