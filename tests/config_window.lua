-- Offline tests for the configuration window and its entry points: Agio/UI/ConfigWindow.lua,
-- ConfigEntries.lua (Options > AddOns page), MinimapButton.lua, DashboardFrame.lua and
-- the /agio slash command of Agio/Core/Init.lua.
-- Loaded by tests/run.lua before the sandbox seals os and io (the addon files are read with loadfile here):
--   assert(loadfile("../tests/config_window.lua"))()(Test, AssertEq, AssertTrue)
-- Every global the tests replace (frames, Settings, GameMenuFrame, C_Timer...) is restored afterwards.

return function(Test, AssertEq, AssertTrue, loadFile)
local Agio = _G.Agio
assert(Agio and Agio.Theme and Agio.Config and Agio.Kit and Agio.Strings and Agio.UI.HubSettings, "config_window: the core modules must be loaded first")

-- ---------------------------------------------------------------------------
-- Frame stub: the WoW widget methods the configuration window and its entry points call
-- ---------------------------------------------------------------------------
local function Noop() end
local created = {}      -- every frame, texture and font string, in creation order
local lines = {}        -- GameTooltip lines recorded by the minimap tooltip
local nextId = 0

local saved = {} -- globals replaced by the stub, restored by RestoreGlobals
local M = {} -- widget methods; any other Capitalised key is a no-op (WoW widget methods), as in scripts/ui_smoke.lua
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then
		return v
	end
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
		return Noop
	end
	return nil
end

local function Attach(obj, parent)
	obj.__parent = parent
	obj.__children = {}
	if parent and parent.__children then
		parent.__children[#parent.__children + 1] = obj
	end
	created[#created + 1] = obj
	return obj
end

local function NewPiece(kind, parent)
	return Attach(setmetatable({
		__type = kind, __scripts = {}, __shown = true, __text = "", __w = 0, __h = 0,
		__points = {}, __alpha = 1, __events = {},
	}, Meta), parent)
end

local function NewFrame(frameType, name, parent, template)
	nextId = nextId + 1
	local f = NewPiece(frameType or "Frame", parent)
	f.__name, f.__template, f.__id = name, template, nextId
	f.__h, f.__w = 100, 100
	if template == "SearchBoxTemplate" then
		-- The template's instructions line (the placeholder of a search box), as the client's SearchBoxTemplate has it.
		f.Instructions = NewPiece("FontString", f)
	end
	if name then
		saved[#saved + 1] = { name, rawget(_G, name) }
		_G[name] = f
	end
	return f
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
function M:RegisterEvent(event) self.__events[event] = true end
function M:Show()
	self.__shown = true
	if self.__scripts.OnShow then self.__scripts.OnShow(self) end
end
function M:Hide()
	self.__shown = false
	if self.__scripts.OnHide then self.__scripts.OnHide(self) end
end
function M:IsShown() return self.__shown == true end
function M:IsVisible() return self.__shown == true end
function M:SetShown(v) if v then self:Show() else self:Hide() end end
function M:SetSize(w, h)
	self.__w, self.__h = w or 0, h or 0
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self) end
end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetObjectType() return self.__type end
function M:IsObjectType(t) return self.__type == t end
function M:GetParent() return self.__parent end
function M:GetName() return self.__name end
function M:GetChildren() return unpack(self.__children) end
function M:GetNumChildren() return #self.__children end
function M:GetFrameLevel() return 1 end
function M:GetScale() return 1 end
function M:GetEffectiveScale() return 1 end
function M:GetAlpha() return self.__alpha or 1 end
function M:SetAlpha(a) self.__alpha = a end
function M:IsMouseEnabled() return true end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:SetAttribute(k, v) self.__attrs = self.__attrs or {}; self.__attrs[k] = v end
function M:GetAttribute(k) return self.__attrs and self.__attrs[k] end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateMaskTexture() return NewPiece("Texture", self) end
function M:ClearAllPoints() self.__points = {} end
function M:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], p[2], p[3], p[4], p[5]
end
function M:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then
		rel, relPoint, x, y = self.__parent, point, rel, relPoint
	end
	if rel == nil then rel = self.__parent end
	local entry = { point, rel, relPoint or point, x or 0, y or 0 }
	local replaced = false
	for i, p in ipairs(self.__points) do
		if p[1] == point then
			self.__points[i] = entry
			replaced = true
		end
	end
	if not replaced then self.__points[#self.__points + 1] = entry end
end
-- Bottom edge: a TOP anchor to a frame hangs below it; otherwise the value set by the test (or 0).
function M:GetBottom()
	if self.__bottom then return self.__bottom end
	local p = self.__points[1]
	if p and p[1] == "TOP" and type(p[2]) == "table" and p[2].GetBottom then
		return p[2]:GetBottom() + p[5] - self.__h
	end
	return 0
end
function M:GetTop() return self:GetBottom() + self.__h end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end
function M:EnableMouse() end
function M:SetClipsChildren() end
function M:SetFrameStrata(strata) self.__strata = strata end
function M:GetFrameStrata() return self.__strata end
function M:SetToplevel(v) self.__toplevel = v == true end
function M:Raise() self.__raises = (self.__raises or 0) + 1 end
function M:RegisterForDrag() end
function M:RegisterForClicks() end
function M:EnableMouseWheel() end

-- Every Lua file here sees the same stub; the previous globals come back when the tests end.
local function SetGlobal(name, value)
	saved[#saved + 1] = { name, rawget(_G, name) }
	_G[name] = value
end
local function RestoreGlobals()
	for i = #saved, 1, -1 do
		local entry = saved[i]
		if entry.restore then
			entry.restore()
		else
			_G[entry[1]] = entry[2]
		end
	end
	saved = {}
end

local combat = false
local toasts = {}
local timers = {}
local locale = "esMX"
local function RunTimers()
	local ran = 0
	while #timers > 0 do
		local fn = table.remove(timers, 1)
		fn()
		ran = ran + 1
	end
	return ran
end

-- The addon list of the stub: the suite's real folders (the TOC files of addons/) are installed; the enable state comes from
-- the test (WithAddonList), and `record` collects the switch calls.
local function AddonList(states, record)
	return _G.__addonApi(_G.__addonScan, states or {}, record)
end

local function InstallClient()
	SetGlobal("C_AddOns", AddonList({}))
	SetGlobal("CreateFrame", NewFrame)
	SetGlobal("UIParent", NewFrame("Frame", "UIParent"))
	SetGlobal("Minimap", NewFrame("Frame", "Minimap"))
	SetGlobal("GameTooltip", NewFrame("GameTooltip", "GameTooltip"))
	GameTooltip.AddLine = function(_, text) lines[#lines + 1] = tostring(text) end
	GameTooltip.SetText = function(_, text) lines[#lines + 1] = tostring(text) end
	SetGlobal("UISpecialFrames", {})
	SetGlobal("SlashCmdList", {})
	SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = Noop })
	SetGlobal("InCombatLockdown", function() return combat end)
	SetGlobal("GetLocale", function() return locale end)
	SetGlobal("GetTime", function() return 1000 end)
	SetGlobal("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
	SetGlobal("GameMenuFrame", nil)
	SetGlobal("Settings", nil)
	SetGlobal("SettingsPanel", nil)
	SetGlobal("InterfaceOptions_AddCategory", nil)
	SetGlobal("HideUIPanel", function(frame) frame:Hide() end)
	toasts = {}
	local realNotify = Agio.Kit.Notify
	saved[#saved + 1] = { realNotify, nil, restore = function() Agio.Kit.Notify = realNotify end }
	Agio.Kit.Notify = function(msg) toasts[#toasts + 1] = tostring(msg) end
	SetGlobal("hooksecurefunc", function(tbl, name, hook)
		local orig = tbl[name]
		tbl[name] = function(...)
			local r = { orig(...) }
			hook(...)
			return unpack(r)
		end
	end)
end

local function ClearLists()
	created = {}
	lines = {}
	timers = {}
	toasts = {}
	combat = false
end

local function Subtree(root, out)
	out = out or {}
	out[#out + 1] = root
	for _, child in ipairs(root.__children or {}) do
		Subtree(child, out)
	end
	return out
end

local function TextsUnder(root)
	local out = {}
	for _, w in ipairs(Subtree(root)) do
		if w.__text and w.__text ~= "" then
			out[w.__text] = true
		end
	end
	return out
end

local function FindFrame(name)
	for i = #created, 1, -1 do
		if created[i].__name == name then return created[i] end
	end
	return nil
end

-- The button whose own text or whose child font string reads `text`.
local function FindButtonByText(root, text)
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "Button" then
			for _, child in ipairs(w.__children) do
				if child.__text == text then return w end
			end
			if w.__text == text then return w end
		end
	end
	return nil
end


local function FindLogEvent(event)
	local hits = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if e.event == event then hits[#hits + 1] = e end
	end
	return hits
end

-- The last log entry of an event (the log keeps entries of earlier tests too).
local function LastLog(event)
	local hits = FindLogEvent(event)
	return hits[#hits]
end

-- Loads an addon file fresh (its module-level state starts empty).
local function LoadFresh(path)
	local chunk, err = loadFile(path)
	assert(chunk, "no carga " .. path .. ": " .. tostring(err))
	return chunk()
end

-- The accounting Dashboard needs the chart widget and the accounting window (Core/AccountingWindow.lua) that its tabs read,
-- and the shared table and item detail of the Movimientos and Objetos tabs, which the addon loads before it.
local function LoadDashboard()
	LoadFresh("Agio/UI/ChartWidget.lua")
	LoadFresh("Agio_Accounting/Core/AccountingWindow.lua")
	LoadFresh("Agio_Accounting/UI/AccountingTable.lua")
	LoadFresh("Agio_Accounting/UI/ItemDetail.lua")
	LoadFresh("Agio_Accounting/UI/MovesTab.lua")
	LoadFresh("Agio_Accounting/UI/ItemsTab.lua")
	LoadFresh("Agio/UI/DashboardFrame.lua")
end

-- Runs fn with the client stub installed and restores the globals afterwards, even when fn fails.
local function WithClient(fn)
	InstallClient()
	ClearLists()
	local ok, err = pcall(fn)
	RestoreGlobals()
	ClearLists()
	if not ok then error(err, 0) end
end

local function CT(key)
	return Agio.UI.ConfigText(key)
end

-- ---------------------------------------------------------------------------
-- Source checks: the configuration module, the Dashboard and the strings
-- ---------------------------------------------------------------------------
local function ReadSource(path)
	local fh = assert(io.open(path, "r"), "no se pudo abrir " .. path)
	local src = fh:read("*a")
	fh:close()
	return src
end

-- A text entry too long for one line is written over several lines (`cfg_x = {`, `es = "...",`, `en = "...",`, `},`).
-- Join such an entry back into the one-line form the parsers read; the strings themselves are not changed.
local function JoinMultilineTexts(src)
	return (src:gsub('(cfg_[%w_]+ = ){%s*\n%s*(es = "[^"]*"),%s*\n%s*(en = "[^"]*"),%s*\n%s*},', "%1{ %2, %3 },"))
end

Test("Dashboard: sin modulo de configuracion (ni pestana, ni BuildConfigTab, ni enlace)", function()
	local src = ReadSource("Agio/UI/DashboardFrame.lua")
	AssertEq(src:find("BuildConfigTab", 1, true), nil, "el Dashboard aun define BuildConfigTab")
	AssertEq(src:find("ConfigWindow", 1, true), nil, "el Dashboard referencia la ventana de configuracion")
	AssertEq(src:find("Configuración", 1, true), nil, "el Dashboard aun muestra el texto Configuración")
	AssertEq(src:find("AH_GENERAL_PREFS", 1, true), nil, "el Dashboard aun contiene las preferencias de Subasta")
	AssertEq(src:find("Agio.Config.Set", 1, true), nil, "el Dashboard escribe preferencias")
	AssertEq(src:find('"Config"', 1, true), nil, "el Dashboard aun tiene el boton Config")
	AssertEq(src:find("gearBtn", 1, true), nil, "el Dashboard aun conserva el boton de engranaje")
	AssertEq(src:find("Agio.UI.OpenConfig", 1, true), nil, "el Dashboard aun abre la configuracion")
	AssertTrue(src:find('periodPicker:SetPoint("TOPLEFT", f.headerTitle, "BOTTOMLEFT", 0, -2)', 1, true) ~= nil,
		"el selector de periodo va en la subtitulo, bajo el titulo (prototipo), no en la barra de titulo")
end)

Test("i18n: cada clave de la ventana de configuracion tiene es y en, y cada CT(...) usa una clave definida", function()
	local src = JoinMultilineTexts(ReadSource("Agio/UI/ConfigWindow.lua")
		.. ReadSource("Agio/UI/Config/ConfigStrings.lua")
		.. ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		.. ReadSource("Agio/UI/Config/ConfigAH.lua")
		.. ReadSource("Agio/UI/Config/ConfigMail.lua")
		.. ReadSource("Agio_Professions/UI/ConfigProfessionsPage.lua")
		.. ReadSource("Agio_Accounting/UI/ConfigAccounting.lua")
		.. ReadSource("Agio/UI/Config/ConfigUI.lua")
		.. ReadSource("Agio/UI/Config/ConfigGame.lua")
		.. ReadSource("Agio/UI/Config/ConfigData.lua"))
	local defined, count = {}, 0
	for key, es, en in src:gmatch('\t(cfg_[%w_]+) = { es = "(.-)", en = "(.-)" },') do
		AssertTrue(es ~= "" and en ~= "", "texto vacio en " .. key)
		defined[key] = true
		count = count + 1
	end
	AssertTrue(count > 80, "la tabla de textos tiene solo " .. count .. " claves")
	local missing = {}
	for key in src:gmatch('CT%("([%w_]+)"%)') do
		if not defined[key] then missing[#missing + 1] = key end
	end
	AssertEq(#missing, 0, "claves usadas sin texto: " .. table.concat(missing, ", "))
	-- Visible Spanish that escaped the table: accented words outside the es column.
	local leftovers = {}
	for line in src:gmatch("[^\n]+") do
		if not line:match("^%s*%-%-") and not line:match("^%s*cfg_[%w_]+ = ") then
			for s in line:gmatch('"([^"]*[áéíóúñÁÉÍÓÚÑ¿¡][^"]*)"') do
				leftovers[#leftovers + 1] = s
			end
		end
	end
	AssertEq(#leftovers, 0, "textos en espanol fuera de la tabla: " .. table.concat(leftovers, " | "))
end)

-- ---------------------------------------------------------------------------
-- Subasta: Ask Mode and Goblin Mode blocks (Prompt 2)
-- ---------------------------------------------------------------------------
Test("Subasta: Ask Mode and Goblin Mode are one segmented choice over the exclusive pair, with no old quantity mode", function()
	local src = ReadSource("Agio/UI/Config/ConfigAH.lua")
	AssertTrue(src:find('b.Seg(CT("cfg_ah_confirm"), { "ahAskMode", "ahGoblinMode" }', 1, true) ~= nil,
		"the confirmation is one segmented control over both keys")
	AssertTrue(src:find("SetPurchaseMode", 1, true) ~= nil and src:find('Agio.Config.Set("ahGoblinMode", true)', 1, true) ~= nil,
		"the choice writes the exclusive pair through Config.Set")
	AssertTrue(src:find("cfg_ah_confirm_goblin_hint", 1, true) ~= nil, "each mode shows its own hint")
	AssertTrue(src:find("cfg_ah_confirm_ask_hint", 1, true) ~= nil, "the ask hint is shown in ask mode")
	AssertEq(src:find("ahBuyQtyMode", 1, true), nil, "the old quantity mode is gone")
	local cfg = ReadSource("Agio/Core/ConfigSchema.lua")
	AssertTrue(cfg:find('F("ahAskMode", Kind.BOOLEAN, Page.AH, true)', 1, true) ~= nil, "Ask Mode default true")
	AssertTrue(cfg:find('F("ahGoblinMode", Kind.BOOLEAN, Page.AH, false)', 1, true) ~= nil, "Goblin Mode default false")
	AssertEq(cfg:find("ahBuyQtyMode =", 1, true), nil, "Config has no old quantity setting")
end)

-- ---------------------------------------------------------------------------
-- Dashboard and configuration window
-- ---------------------------------------------------------------------------
Test("Dashboard: el boton del modulo de configuracion no aparece dentro de la contabilidad", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		Agio.UI.ToggleDashboard()
		local dash = FindFrame("AgioDashboardFrame")
		AssertTrue(dash and dash:IsShown(), "el Dashboard no se mostro")
		AssertEq(FindFrame("AgioConfigFrame"), nil, "el Dashboard creo la ventana de configuracion")
		local texts = TextsUnder(dash)
		for _, key in ipairs({ "cfg_mod_ah", "cfg_mod_tooltips", "cfg_mod_mail", "cfg_mod_ui", "cfg_mod_data", "cfg_save" }) do
			AssertEq(texts[CT(key)], nil, "el Dashboard muestra " .. key)
		end
		AssertEq(texts[Agio.Strings.T("prof", "hub_title")], nil, "el Dashboard muestra la pagina Profesiones")
		AssertTrue(texts[Agio.Strings.T("dashboard", "dash_window_title")], "el Dashboard no muestra su titulo")
		AssertEq(texts["Agio"], nil, "el Dashboard usa la marca como titulo")
		Agio.UI.ToggleDashboard()
		AssertEq(dash:IsShown(), false, "ToggleDashboard no cerro la contabilidad")
	end)
end)

-- A key of a module-owned page is "ns:key": its text lives in the module's string namespace; the other keys are window texts.
local function TextOf(key)
	local ns, name = key:match("^(%a+):(.+)$")
	if ns then return Agio.Strings.T(ns, name) end
	return CT(key)
end

-- True when a text is on screen. The Agio skin draws the section headings in uppercase (Skin.Text.Upper), so a heading is
-- found by its raw text or by its uppercase form.
local function Shown(texts, text)
	return texts[text] or texts[Agio.Theme.Text.Upper(text)]
end
-- The pages every module button opens (one page per module, no submenus). The key list is the contract of the window.
local PAGES = {
	{ module = "cfg_mod_ah", name = "Subasta",
		keys = { "cfg_sec_ah_buy", "cfg_ah_confirm", "cfg_safe_buy_max", "cfg_refresh_hotkey", "cfg_sec_ah_sell",
			"cfg_default_sell_duration", "cfg_cols_label_offers",
			"cfg_cols_label_offers", "cfg_cols_help", "cfg_cols_preview", "cfg_sec_ah_restore", "cfg_ah_layout_label" } },
	{ module = "cfg_mod_tooltips", name = "Tooltips",
		keys = { "cfg_tt_preview_title", "cfg_sec_tt_lines", "cfg_tt_lines_title", "cfg_tt_reset_label" } },
	{ module = "cfg_mod_mail", name = "Buzon",
		keys = { "cfg_sec_mail_alts", "cfg_sec_mail_saved" } },
	{ module = "cfg_mod_ui", name = "Apariencia",
		keys = { "cfg_sec_style", "cfg_font_offset", "cfg_motion", "cfg_ui_minimap" } },
	{ module = "cfg_mod_toasts", name = "Avisos",
		keys = { "cfg_sec_toasts", "cfg_toasts", "cfg_toast_show_label", "cfg_toast_position" } },
	{ module = "cfg_mod_game", name = "Juego", keys = { "cfg_sec_game_loot", "cfg_fast_loot" } },
	{ module = "cfg_mod_accounting", name = "Contabilidad", keys = { "cfg_sec_window" } },
	{ module = "cfg_mod_farm", name = "Farming", keys = { "farm:cfg_sec_farm_value", "cfg_sec_window" } },
	-- The debug toggle is in every build; the log viewer rows exist in a development build only (Agio.DEV_MODE, DevMode.lua):
	-- devKeys are checked when it is set.
	{ module = "cfg_mod_data", name = "Datos", keys = { "cfg_sec_inventory", "cfg_sec_retention", "cfg_sec_market", "cfg_sec_log", "cfg_debug_title" },
		devKeys = { "cfg_open_log", "cfg_clear_log" } },
	{ module = "cfg_mod_about", name = "Acerca de Agio", keys = { "cfg_about_start_sec" } },
}

-- Opens every page of the window and the Professions page; returns the window frame.
local function OpenAllPages()
	Agio.UI.OpenConfig("test")
	local cfg = FindFrame("AgioConfigFrame")
	AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
	for _, page in ipairs(PAGES) do
		local btn
		for _, w in ipairs(Subtree(cfg)) do
			if w._lbl and w._lbl:GetText() == CT(page.module) then btn = w end
		end
		AssertTrue(btn, "no hay boton de modulo " .. page.module)
		btn:Click()
	end
	local prof
	for _, w in ipairs(Subtree(cfg)) do
		if w._lbl and w._lbl:GetText() == Agio.Strings.T("prof", "hub_title") then prof = w end
	end
	AssertTrue(prof, "no hay boton de la pagina Profesiones")
	prof:Click()
	return cfg
end

Test("ventana de configuracion: contiene cada pagina con sus claves", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		local cfg = OpenAllPages()
		local texts = TextsUnder(cfg)
		local missing = {}
		for _, page in ipairs(PAGES) do
			local keys = {}
			for _, key in ipairs(page.keys) do keys[#keys + 1] = key end
			if Agio.DEV_MODE == true then
				for _, key in ipairs(page.devKeys or {}) do keys[#keys + 1] = key end
			end
			for _, key in ipairs(keys) do
				if not Shown(texts, TextOf(key)) then missing[#missing + 1] = page.name .. ":" .. key end
			end
		end
		AssertEq(#missing, 0, "paginas sin su clave: " .. table.concat(missing, ", "))
		-- The Professions page is built from the shared definition (Agio.UI.HubSettings), first section title.
		local sec = Agio.UI.HubSettings.SECTIONS[1]
		AssertTrue(texts[Agio.Strings.T("prof", sec.titleKey)], "la pagina Profesiones no muestra " .. tostring(sec.titleKey))
		Agio.UI.ToggleConfig("test")
		AssertEq(cfg:IsShown(), false, "ToggleConfig no cerro la ventana")
	end)

Test("ventana de configuracion: el modo depuracion aparece en cada compilacion; las filas del visor solo en la de desarrollo", function()
	local VIEWER_KEYS = { "cfg_open_log", "cfg_clear_log" }
	local function TextsWithDevMode(devMode)
		local texts
		WithClient(function()
			Agio.DEV_MODE = devMode
			LoadFresh("Agio/UI/Config/ConfigStrings.lua")
			LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
			LoadFresh("Agio/UI/Config/ConfigColumns.lua")
			LoadFresh("Agio/UI/Config/ConfigAH.lua")
			LoadFresh("Agio/UI/Config/ConfigMail.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigUI.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/Config/ConfigData.lua")
			LoadFresh("Agio/UI/Config/ConfigAbout.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
			LoadDashboard()
			texts = TextsUnder(OpenAllPages())
			Agio.UI.ToggleConfig("test")
		end)
		return texts
	end
	local saved = Agio.DEV_MODE
	local ok, err = pcall(function()
		local player = TextsWithDevMode(nil)
		local dev = TextsWithDevMode(true)
		AssertTrue(player[CT("cfg_debug_title")] == true, "a player build shows the debug mode toggle")
		AssertTrue(dev[CT("cfg_debug_title")] == true, "a development build shows the debug mode toggle")
		AssertTrue(player[CT("cfg_sec_log")] == true, "a player build shows the LOG section")
		for _, key in ipairs(VIEWER_KEYS) do
			AssertTrue(not player[CT(key)], "a player build shows the log viewer row " .. key)
			AssertTrue(dev[CT(key)] ~= nil and dev[CT(key)] == true, "a development build hides the log viewer row " .. key)
		end
	end)
	Agio.DEV_MODE = saved
	if not ok then
		error(err, 0)
	end
end)
end)

Test("ventana de configuracion: Guardar sin cambios y Cancelar no alteran la configuracion", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		Agio.UI.OpenConfig("test")
		local before = Agio.Config.Get("uiAnimationsEnabled")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "la ventana no se mostro")
		local save = FindButtonByText(cfg, CT("cfg_save"))
		local cancel = FindButtonByText(cfg, CT("cfg_cancel"))
		AssertTrue(save and cancel, "faltan los botones Guardar o Cancelar")
		save:Click()
		cancel:Click()
		AssertEq(Agio.Config.Get("uiAnimationsEnabled"), before, "Guardar/Cancelar cambiaron una preferencia")
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("configuracion: cambiar el color de acento se aplica en vivo y Guardar no pide Recargar UI", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		Agio.Config.Set("uiAccent", "class")
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "la ventana no se mostro")
		local save = FindButtonByText(cfg, CT("cfg_save"))
		local reload = FindButtonByText(cfg, CT("cfg_reload_ui"))
		AssertTrue(save and reload, "faltan los botones Guardar o Recargar UI")

		Agio.Config.Set("uiAccent", "default")
		save:Click()
		AssertEq(reload:IsShown(), false, "Guardar con un acento nuevo pidio Recargar UI")

		Agio.Config.Set("uiAccent", "class")
		Agio.UI.ToggleConfig("test")
	end)
end)

-- ---------------------------------------------------------------------------
-- Slash command: /agio config opens the configuration window; in a player build nothing else opens a window
-- ---------------------------------------------------------------------------
Test("/agio: solo /agio config abre una ventana en cualquier compilacion; el resto imprime la ayuda", function()
	WithClient(function()
		-- Init.lua registers the slash command on ADDON_LOADED when the client (frames) exists.
		LoadFresh("Agio/Core/Init.lua")
		local boot = FindFrame("AgioBoot")
		AssertTrue(boot and boot.__scripts.OnEvent, "Init.lua no creo el marco de arranque")
		boot.__scripts.OnEvent(boot, "ADDON_LOADED", "Agio")
		local slash = SlashCmdList.AGIO
		AssertTrue(type(slash) == "function", "/agio no esta registrado")
		AssertEq(SLASH_AGIO1, "/agio", "el comando largo es /agio")
		AssertEq(SLASH_AGIO2, "/ag", "el alias corto es /ag")
		AssertEq(slash, Agio.HandleSlashCommand, "/agio y /ag comparten el mismo handler")
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()

		-- Every build: a bare /agio and every subcommand that is not config (farm and arb are added by their modules, so
		-- they are not loaded here) answer with the help text only and open nothing. The removed subcommands are among
		-- them, in a player build and in a development build alike.
		local savedDev = Agio.DEV_MODE
		local printed = {}
		SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = function(_, msg) printed[#printed + 1] = msg end })
		local help = Agio.Strings.T("slash", "help")
		local ok, err = pcall(function()
			for _, devMode in ipairs({ false, true }) do
				Agio.DEV_MODE = devMode
				for _, input in ipairs({ "", "dash", "dashboard", "mail", "buzon", "prof", "profesiones", "configuracion",
					"log", "log clear", "debug on", "qa", "import-external", "unknown" }) do
					printed = {}
					slash(input)
					AssertEq(#printed, 1, "/agio " .. input .. " prints one line (dev " .. tostring(devMode) .. ")")
					AssertTrue(printed[1] and printed[1]:find(help, 1, true) ~= nil,
						"/agio " .. input .. " does not print the help text (dev " .. tostring(devMode) .. ")")
				end
				local cfg = FindFrame("AgioConfigFrame")
				local dash = FindFrame("AgioDashboardFrame")
				AssertTrue(not (cfg and cfg:IsShown()), "a removed subcommand opened the configuration window")
				AssertTrue(not (dash and dash:IsShown()), "a bare or removed subcommand opened the accounting window")
			end
			Agio.DEV_MODE = nil

			printed = {}
			slash("config")
			AssertEq(#printed, 0, "/agio config prints nothing")
			local cfg = FindFrame("AgioConfigFrame")
			AssertTrue(cfg and cfg:IsShown(), "/agio config no abrio la configuracion")
			local dash = FindFrame("AgioDashboardFrame")
			AssertTrue(not (dash and dash:IsShown()), "/agio config abrio tambien la contabilidad")
			cfg:Hide()
		end)
		Agio.DEV_MODE = savedDev
		if not ok then error(err, 0) end
	end)
end)

-- ---------------------------------------------------------------------------
-- Minimap button: left click opens accounting, right click opens the configuration
-- ---------------------------------------------------------------------------
-- True when a text of obj or of one of its children (the menu's rows and labels) contains needle.
local function AnyTextIn(obj, needle)
	if type(obj.__text) == "string" and obj.__text:find(needle, 1, true) then
		return true
	end
	for _, child in ipairs(obj.__children or {}) do
		if AnyTextIn(child, needle) then
			return true
		end
	end
	return false
end

Test("boton del minimapa: clic izquierdo abre contabilidad y clic derecho la configuracion", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		-- MinimapButton.lua creates its button when the addon is ready; the test runs that callback directly.
		local realOnReady = Agio.OnReady
		local ready = nil
		Agio.OnReady = function(fn) ready = fn end
		LoadFresh("Agio/UI/MinimapMenu.lua")
		LoadFresh("Agio/UI/MinimapButton.lua")
		Agio.OnReady = realOnReady
		AssertTrue(type(ready) == "function", "MinimapButton.lua no registro su creacion")
		ready()
		local mini = FindFrame("AgioMinimapButton")
		AssertTrue(mini, "no se creo el boton del minimapa")

		-- The tooltip has exactly two lines: the title Agio and the left click (it opens the menu). No other line.
		lines = {}
		mini.__scripts.OnEnter(mini)
		AssertEq(#lines, 2, "the tooltip does not have exactly two lines")
		AssertEq(lines[1], Agio.Strings.T("minimap", "tooltip_title"), "the tooltip title is not Agio")
		AssertEq(lines[2], Agio.Strings.T("minimap", "tooltip_left"), "the tooltip does not show the left click")
		AssertTrue(mini.__scripts.OnLeave ~= nil, "the tooltip is not hidden on leave")
		
		-- The menu's open animation: one AnimationGroup on the menu frame, created once and played on every open.
		local groups = {}
		local savedCreateGroup = M.CreateAnimationGroup
		M.CreateAnimationGroup = function()
			local group = { plays = 0, anims = {} }
			function group:CreateAnimation(kind)
				local anim = { kind = kind }
				self.anims[#self.anims + 1] = anim
				return setmetatable(anim, { __index = function() return Noop end })
			end
			function group:Play() self.plays = self.plays + 1 end
			function group:Stop() end
			function group:SetScript() end
			groups[#groups + 1] = group
			return group
		end

		-- The left click opens the Agio menu; the entry of accounting opens the Dashboard and closes the menu.
		mini:Click()
		local menuFrame = FindFrame("AgioMinimapMenu")
		AssertTrue(menuFrame and menuFrame:IsShown(), "el clic izquierdo no abrio el menu de Agio")
		AssertEq(menuFrame.__strata, "FULLSCREEN_DIALOG", "the menu is not drawn above the other windows")
		AssertEq(menuFrame.__toplevel, true, "the menu is not top level")
		AssertEq(menuFrame.__raises, 1, "the menu is not raised on open")
		AssertEq(#groups, 1, "the menu does not have one open animation group")
		AssertEq(groups[1].plays, 1, "the open animation did not play")
		AssertEq(groups[1].anims[1].kind, "Alpha", "the open animation has no fade")
		AssertEq(groups[1].anims[2].kind, "Translation", "the open animation has no slide")
		AssertEq(AnyTextIn(menuFrame, "Arrastrar"), false, "the menu still has a footer")
		AssertEq(AnyTextIn(menuFrame, "Clic derecho"), false, "the menu still has a footer")
		AssertEq(FindFrame("AgioConfigFrame"), nil, "el clic izquierdo creo la configuracion")
		local accountingRow = FindButtonByText(menuFrame, Agio.Strings.T("accounting", "menu_accounting"))
		AssertTrue(accountingRow, "el menu no tiene la fila de contabilidad")
		accountingRow:Click()
		local dash = FindFrame("AgioDashboardFrame")
		AssertTrue(dash and dash:IsShown(), "la fila de contabilidad no abrio la contabilidad")
		AssertEq(menuFrame:IsShown(), false, "elegir una fila no cerro el menu")

		-- A left click on the button reopens the menu at once (the open plays again, raised again); a second click closes it.
		mini:Click()
		AssertTrue(menuFrame:IsShown(), "el clic izquierdo no reabrio el menu")
		AssertEq(groups[1].plays, 2, "the reopen did not play the open animation again")
		AssertEq(menuFrame.__raises, 2, "the reopen did not raise the menu")
		mini:Click()
		AssertEq(menuFrame:IsShown(), false, "el segundo clic izquierdo no cerro el menu")
		M.CreateAnimationGroup = savedCreateGroup

		AssertTrue(mini.__scripts.OnClick, "el boton del minimapa no tiene OnClick")
		-- The right click does nothing: the settings open only from the menu.
		local cfgBefore = FindFrame("AgioConfigFrame")
		local cfgShownBefore = cfgBefore ~= nil and cfgBefore:IsShown()
		mini.__scripts.OnClick(mini, "RightButton")
		local cfgFrame = FindFrame("AgioConfigFrame")
		AssertEq(cfgFrame ~= nil and cfgFrame:IsShown(), cfgShownBefore, "el clic derecho cambio la configuracion")
		AssertEq(menuFrame:IsShown(), false, "el clic derecho abrio el menu")

		local savedWidget = Agio.FarmWidget
		local toggles = 0
		Agio.FarmWidget = { Toggle = function() toggles = toggles + 1 end }
		mini.__scripts.OnClick(mini, "MiddleButton")
		AssertEq(toggles, 1, "the middle click toggles the Farm widget")
		Agio.FarmWidget = savedWidget
		-- Without the farm module (no registration) the middle click does nothing and shows no toast.
		local snapshot = Agio.Modules.SnapshotForTests()
		local savedNotify, notices = Agio.Kit.Notify, 0
		Agio.Kit.Notify = function() notices = notices + 1 end
		local withoutFarm = 0
		Agio.FarmWidget = { Toggle = function() withoutFarm = withoutFarm + 1 end }
		local okClick, errClick = pcall(function() mini.__scripts.OnClick(mini, "MiddleButton") end)
		Agio.Kit.Notify = savedNotify
		Agio.Modules.RestoreForTests(snapshot)
		Agio.FarmWidget = savedWidget
		AssertTrue(okClick, "the middle click without the Farm module failed: " .. tostring(errClick))
		AssertEq(withoutFarm, 0, "without the Farm module the middle click does nothing")
		AssertEq(notices, 0, "without the Farm module the middle click shows no toast")
	end)
end)

-- ---------------------------------------------------------------------------
-- Purchase modes: strict mutual exclusion and the removed preferences
-- ---------------------------------------------------------------------------
Test("Versionamiento: Major.Minor.Fix, igual en los seis .toc y visible solo en la configuración", function()
	local v = Agio.VERSION
	AssertTrue(type(v) == "string" and (v:match("^%d+%.%d+%.%d+$") or v:match("^%d+%.%d+%.%d+%-rc%d+$") or v:match("^%d+%.%d+%.%d+%-beta%d+$")) ~= nil, "Agio.VERSION is Major.Minor.Fix, optionally -betaN or -rcN")
	for _, mod in ipairs({ "Agio", "Agio_AH", "Agio_Accounting", "Agio_Mail", "Agio_Tooltips", "Agio_Professions", "Agio_Farm" }) do
		local toc = ReadSource("" .. mod .. "/" .. mod .. ".toc")
		AssertEq(toc:match("## Version:%s*([%w%.%-]+)"), v, mod .. ".toc repeats Agio.VERSION")
	end
	local about = ReadSource("Agio/UI/Config/ConfigAbout.lua")
	AssertTrue(about:find("Agio.VERSION", 1, true) ~= nil and about:find("cfg_about_version", 1, true) ~= nil, "the About page shows the version")
	-- The version is a row of the About page, not a row of the Datos page and not an overlay on the window.
	AssertEq(ReadSource("Agio/UI/Config/ConfigData.lua"):find("cfg_about_version", 1, true), nil, "the Datos page still shows the version")
	AssertEq(ReadSource("Agio/UI/ConfigWindow.lua"):find("versionFrame", 1, true), nil, "the window still draws the version as an overlay")
	-- The exact quoted key (not its prefix: the section and the hint keys start with it too), and Agio.VERSION once in the page.
	AssertEq(select(2, about:gsub('"cfg_about_version"', "")), 1, "the version has a single use: the About page")
	AssertEq(select(2, about:gsub("Agio%.VERSION", "")), 1, "the About page reads Agio.VERSION exactly once")
	for _, path in ipairs({ "Agio_AH/UI/AHFrame.lua", "Agio_AH/UI/BuyView.lua", "Agio_AH/UI/BuyHeader.lua",
		"Agio_AH/UI/BuyFlipBar.lua", "Agio_AH/Modules/Buy/BuyQueries.lua", "Agio/UI/MinimapButton.lua",
		"Agio/UI/DashboardFrame.lua", "Agio_Tooltips/Tooltips/ItemTooltip.lua", "Agio_Mail/UI/MailPanel.lua" }) do
		AssertEq(ReadSource(path):find("Agio.VERSION", 1, true), nil, path .. " does not show the version")
	end
end)

Test("Subasta: Goblin o Preguntar, siempre exactamente uno, y las claves viejas ya no existen", function()
	WithClient(function()
		local Cfg = Agio.Config
		Cfg.Init()
		Cfg.Set("ahGoblinMode", true)
		AssertEq(Cfg.Get("ahGoblinMode"), true, "Goblin Mode on")
		AssertEq(Cfg.Get("ahAskMode"), false, "turning Goblin Mode on turns Ask Mode off")
		Cfg.Set("ahAskMode", true)
		AssertEq(Cfg.Get("ahAskMode"), true, "Ask Mode on")
		AssertEq(Cfg.Get("ahGoblinMode"), false, "turning Ask Mode on turns Goblin Mode off")
		Cfg.Set("ahAskMode", false, "ask off")
		AssertEq(Cfg.Get("ahGoblinMode"), true, "turning Ask Mode off turns Goblin Mode on")
		Cfg.Set("ahGoblinMode", false)
		AssertEq(Cfg.Get("ahAskMode"), true, "turning Goblin Mode off turns Ask Mode on")

		-- A profile with both off (the removed Normal Mode) becomes Ask Mode on init.
		Agio.db.ahGoblinMode = false
		Agio.db.ahAskMode = false
		Cfg.Init()
		AssertEq(Agio.db.ahGoblinMode, false, "no Goblin Mode")
		AssertEq(Agio.db.ahAskMode, true, "both off is normalised to Ask Mode on load")

		-- A SavedVariables profile with both on is normalised on init.
		Agio.db.ahGoblinMode = true
		Agio.db.ahAskMode = true
		Cfg.Init()
		AssertEq(Agio.db.ahGoblinMode, true, "Goblin keeps priority on load")
		AssertEq(Agio.db.ahAskMode, false, "Ask Mode is normalised off on load")

		-- Removed preferences are neither stored nor read.
		local cfgSrc = ReadSource("Agio/Core/Config.lua") .. ReadSource("Agio/Core/ConfigSchema.lua")
		AssertEq(cfgSrc:find('ahRowPaintSell = "single"', 1, true), nil, "Config no longer defaults ahRowPaintSell")
		AssertEq(cfgSrc:find("ahMiddleClickRadar = true", 1, true), nil, "Config no longer defaults ahMiddleClickRadar")
		local win = (ReadSource("Agio/UI/ConfigWindow.lua")
		.. ReadSource("Agio/UI/Config/ConfigStrings.lua")
		.. ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		.. ReadSource("Agio/UI/Config/ConfigAH.lua")
		.. ReadSource("Agio/UI/Config/ConfigMail.lua")
		.. ReadSource("Agio_Professions/UI/ConfigProfessionsPage.lua")
		.. ReadSource("Agio_Accounting/UI/ConfigAccounting.lua")
		.. ReadSource("Agio/UI/Config/ConfigUI.lua")
		.. ReadSource("Agio/UI/Config/ConfigGame.lua")
		.. ReadSource("Agio/UI/Config/ConfigData.lua"))
		AssertEq(win:find("ahRowPaintSell", 1, true), nil, "the window no longer reads ahRowPaintSell")
		AssertEq(win:find("ahMiddleClickRadar", 1, true), nil, "the window no longer reads ahMiddleClickRadar")
		AssertEq(win:find("cfg_row_paint_sell", 1, true), nil, "the row-paint control is gone")
		AssertEq(win:find("cfg_middle_click_radar", 1, true), nil, "the middle-click control is gone")
		AssertTrue(win:find('{ "ahAskMode", "ahGoblinMode" }', 1, true) ~= nil, "the two modes are one segmented choice over the exclusive pair")
		Cfg.Set("ahGoblinMode", false)
		Cfg.Set("ahAskMode", true)
	end)
end)

-- ---------------------------------------------------------------------------
-- No game menu (ESC) entry: the configuration window has two entry points only
-- ---------------------------------------------------------------------------

-- Loads ConfigEntries.lua fresh and returns its module table (Agio.UI.ConfigEntries).
local function LoadEntriesWithLogin()
	LoadFresh("Agio/UI/ConfigEntries.lua")
	return Agio.UI.ConfigEntries
end

Test("no game menu entry: the login does not hook GameMenuFrame and creates no button in it", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		local menu = NewFrame("Frame", "GameMenuFrame", UIParent)
		local layout = function() end
		menu.Layout = layout
		local entries = LoadEntriesWithLogin()
		entries.OnLogin()
		entries.OnLogin()
		AssertEq(menu.Layout, layout, "GameMenuFrame.Layout was hooked")
		AssertEq(menu.__scripts.OnShow, nil, "GameMenuFrame received an OnShow script")
		AssertEq(FindFrame("Agio_GameMenuButton"), nil, "Agio_GameMenuButton was created")
		for _, w in ipairs(created) do
			AssertEq(w.__template == "MainMenuFrameButtonTemplate", false, "a Blizzard menu button template was used")
			AssertEq(w.__events.PLAYER_REGEN_DISABLED, nil, "a frame listens to combat state changes")
		end
	end)
end)

-- ---------------------------------------------------------------------------
-- Options > AddOns page
-- ---------------------------------------------------------------------------
Test("Opciones: la pagina Agio se registra una vez, con un solo boton que abre la configuracion", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		local registered, added = {}, 0
		SetGlobal("Settings", {
			RegisterCanvasLayoutCategory = function(panel, name)
				registered[#registered + 1] = { panel = panel, name = name }
				return { panel = panel }
			end,
			RegisterAddOnCategory = function() added = added + 1 end,
		})
		local entries = LoadEntriesWithLogin()
		entries.OnLogin()
		entries.OnLogin()
		AssertEq(#registered, 1, "la pagina se registro " .. #registered .. " veces")
		AssertEq(added, 1, "la categoria se anadio " .. added .. " veces")
		AssertEq(registered[1].name, "Agio", "nombre de la categoria")
		local panel = registered[1].panel
		AssertEq(panel.name, "Agio", "panel.name")

		local buttons = {}
		for _, child in ipairs(panel.__children) do
			if child.__type == "Button" then buttons[#buttons + 1] = child end
		end
		AssertEq(#buttons, 1, "la pagina debe tener un solo boton")
		local btn = buttons[1]
		AssertEq(btn.__template, nil, "el boton es del componente nuevo, sin plantilla de Blizzard")
		AssertEq(btn:GetWidth(), 200, "ancho del boton")
		AssertEq(btn:GetHeight(), 30, "alto del boton")
		AssertEq(btn:GetText(), CT("cfg_entry_open"), "texto del boton")

		-- Click: the Settings panel closes, then the window opens on the next frame.
		local settingsPanel = NewFrame("Frame", "SettingsPanel", UIParent)
		settingsPanel:Show()
		SetGlobal("SettingsPanel", settingsPanel)
		btn:Click()
		AssertEq(settingsPanel:IsShown(), false, "el clic no cerro SettingsPanel")
		AssertEq(FindFrame("AgioConfigFrame"), nil, "la ventana abrio antes del siguiente frame")
		AssertEq(RunTimers(), 1, "el clic no programo la apertura")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "el clic no abrio la configuracion")
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Opciones: en combate el boton se rechaza y sin Settings usa InterfaceOptions_AddCategory", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		local added = {}
		SetGlobal("InterfaceOptions_AddCategory", function(panel) added[#added + 1] = panel end)
		local entries = LoadEntriesWithLogin()
		entries.OnLogin()
		AssertEq(#added, 1, "InterfaceOptions_AddCategory no se llamo una vez")
		local btn
		for _, child in ipairs(added[1].__children) do
			if child.__type == "Button" then btn = child end
		end
		AssertTrue(btn, "la pagina no tiene boton")
		combat = true
		btn:Click()
		AssertEq(#toasts, 1, "en combate no se avisó")
		AssertEq(RunTimers(), 0, "en combate se programo la apertura")
		AssertEq(FindFrame("AgioConfigFrame"), nil, "en combate se abrio la configuracion")
	end)
end)

Test("Opciones: sin ninguna API de categorias se registra el error y no falla", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		local entries = LoadEntriesWithLogin()
		local before = #FindLogEvent("entry.settings.api")
		local settingsOk = entries.OnLogin()
		AssertEq(settingsOk, false, "sin API de Opciones la pagina debe marcarse como omitida")
		AssertEq(#FindLogEvent("entry.settings.api") - before, 1, "no se registro la falta de API de Opciones")
	end)
end)

-- Contabilidad is a shell window (Theme.Window.Create, design/prototype/windows/dashboard.js): its sections are Visión
-- general, Movimientos and Objetos, the period picker opens the subtitle, the character picker sits in the header, and
-- only Movimientos and Objetos keep the aside.
Test("Accounting: a shell window with its three sections, the period in the subtitle and the aside on Movimientos and Objetos", function()
	WithClient(function()
		LoadDashboard()
		Agio.UI.ToggleDashboard()
		local dash = FindFrame("AgioDashboardFrame")
		AssertTrue(dash and dash:IsShown(), "the Dashboard did not show")
		AssertTrue(dash.nav ~= nil and dash.header ~= nil and dash.content ~= nil, "the Dashboard is a shell window")
		local keys = Agio.UI.DashboardFrame.TabKeys()
		AssertEq(keys[1], "summary", "Visión general is the first section")
		AssertEq(keys[2], "moves", "Movimientos is the second section")
		AssertEq(keys[3], "items", "Objetos is the third section")
		AssertTrue(dash.periodPicker ~= nil, "the period picker is built")
		AssertEq(dash.periodPicker:GetParent(), dash.header, "the period picker sits in the section header")
		AssertEq(dash.titleBar, dash.titlebar, "the title band is drawn behind the shell's title bar")

		AssertEq(dash._activeSection, "summary", "the window opens on Visión general")
		AssertEq(dash.aside:IsShown(), false, "Visión general has no aside")
		dash:SetSection("moves")
		AssertTrue(dash.aside:IsShown(), "Movimientos shows its aside")
		dash:SetSection("items")
		AssertTrue(dash.aside:IsShown(), "Objetos shows its aside")
		dash:SetSection("summary")
		AssertEq(dash.aside:IsShown(), false, "back on Visión general the aside hides")
	end)
end)

-- ---------------------------------------------------------------------------
-- Layout of the configuration pages: rows reflow, fonts re-lay them out, the module header follows its text
-- ---------------------------------------------------------------------------
local function FindTextExact(root, text)
	for _, w in ipairs(Subtree(root)) do
		if w.__text == text then return w end
	end
	return nil
end

-- Opens the configuration window on the Datos page, with every market source reported as missing (so the explanation
-- shows). `fn(cfg, explainFS)` runs inside the client stub; the availability is restored afterwards.
local function WithDataPage(fn)
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		local PE = Agio.PriceEngine
		local realGet = PE and PE.GetAvailability
		if PE then
			PE.GetAvailability = function()
				return { provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false }
			end
		end
		local ok, err = pcall(function()
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
			local btn
			for _, w in ipairs(Subtree(cfg)) do
				if w._lbl and w._lbl:GetText() == CT("cfg_mod_data") then btn = w end
			end
			AssertTrue(btn, "no hay boton Datos en la barra lateral")
			btn:Click()
			local explain = FindTextExact(cfg, CT("cfg_mkt_explain"))
			AssertTrue(explain, "la explicacion del bloque de mercado falta")
			fn(cfg, explain)
		end)
		if PE then PE.GetAvailability = realGet end
		if not ok then error(err, 0) end
	end)
end

-- The rows stacked on a page, top to bottom, with their offsets from the top of the page and the left edge `x`. Every row is
-- full width, so the rows share `x`; a section's panel (a BackdropTemplate frame) is not a row and is left out.
local function StackedRows(page)
	local out = {}
	for _, c in ipairs(page.__children or {}) do
		local p = c.__points[1]
		if c.__type == "Frame" and c._agioRole ~= "panel" and c._agioRole ~= "inset" and p and p[1] == "TOPLEFT" and p[2] == page then
			local top = -(p[5] or 0)
			out[#out + 1] = { frame = c, top = top, bottom = top + c.__h, x = p[4] or 0 }
		end
	end
	table.sort(out, function(a, b)
		if a.top ~= b.top then return a.top < b.top end
		return a.x < b.x
	end)
	return out
end

-- No row overlaps the row above it: each row starts at or after the bottom of the row before it in its column (rows share one
-- column, so this is the whole page).
local function AssertNoOverlap(rows, msg)
	local lastBottom = {}
	for i = 1, #rows do
		local r = rows[i]
		local prev = lastBottom[r.x]
		AssertTrue(prev == nil or r.top >= prev,
			msg .. " (a row at " .. r.top .. " starts above the row before it ends at " .. tostring(prev) .. ")")
		lastBottom[r.x] = r.bottom
	end
end

-- Every FontString under `root` measures `height(fs)` (the stand-in for the client's GetStringHeight).
local function MeasureTexts(root, height)
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "FontString" then
			w.GetStringHeight = function() return height(w) end
		end
	end
end

Test("Datos: rows reflow after a text grows, and the rows under the market block move down by the same amount", function()
	WithDataPage(function(cfg, explain)
		local page = explain.__parent.__parent
		local box = explain.__parent
		local explainH = 40
		MeasureTexts(box, function(fs) return fs == explain and explainH or 20 end)
		Agio.Theme.RefreshFonts()
		local before = StackedRows(page)
		AssertNoOverlap(before, "before the text grew")
		local boxBefore = box.__h
		local boxRow
		for i, r in ipairs(before) do
			if r.frame == box then boxRow = i end
		end
		AssertTrue(boxRow ~= nil, "the market block is a row of the Datos page")
		AssertTrue(boxRow < #before, "the debug mode toggle (LOG section) comes under the market block")

		explainH = 60
		Agio.Theme.RefreshFonts()
		AssertEq(box.__h - boxBefore, 20, "the block did not grow with its text")
		local after = StackedRows(page)
		AssertNoOverlap(after, "after the text grew")
		AssertEq(after[boxRow].top, before[boxRow].top, "the block keeps its top: nothing above it moved")
		AssertEq(after[#after].top - before[#before].top, 20, "the rows under it move down 20 px with its text")
		AssertEq(after[#after].bottom - before[#before].bottom, 20, "the last row ends 20 px lower with its text")
	end)
end)

Test("Datos: a font offset change re-lays every row, and no row overlaps the next", function()
	WithDataPage(function(cfg, explain)
		local page = explain.__parent.__parent
		local box = explain.__parent
		-- Text grows 4 px per offset step: the stand-in for the client measuring a larger font.
		MeasureTexts(page, function() return 10 + 4 * (Agio.Config.Get("uiFontOffset") or 0) end)
		Agio.Config.Set("uiFontOffset", 0); Agio.Theme.SetFontOffset(0)
		local before = StackedRows(page)
		AssertNoOverlap(before, "at the base size")
		local boxBefore = box.__h
		local lastBefore = before[#before].top

		Agio.Config.Set("uiFontOffset", 3); Agio.Theme.SetFontOffset(3)
		local after = StackedRows(page)
		AssertNoOverlap(after, "after the font offset changed")
		AssertTrue(box.__h > boxBefore, "the market block did not grow with the font offset")
		-- The last row moves by exactly the height added to the rows above it (the gaps do not change).
		local function HeightAbove(rows)
			local sum = 0
			for i = 1, #rows - 1 do sum = sum + (rows[i].bottom - rows[i].top) end
			return sum
		end
		AssertEq(after[#after].top - lastBefore, HeightAbove(after) - HeightAbove(before),
			"the last row did not move by the height added above it")
		Agio.Config.Set("uiFontOffset", 0); Agio.Theme.SetFontOffset(0)
	end)
end)

-- The Tooltips and Farming modules are switched like the other addon modules: the sidebar power button (or the header
-- switch) asks for a confirmation, then disables the module's addon in the WoW addon list and reloads the UI. The addon
-- list is a stand-in here; Agio_Farm also keeps its configuration page while it is off (the banner replaces the page).
do
	local MODULE_LOAD = {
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

	-- Runs fn with `states` as the addon list (folder -> 0 disabled, 2 enabled) and the reload recorded in `calls`.
	local function WithAddonList(states, fn)
		local prevAddOns, prevReload = _G.C_AddOns, _G.ReloadUI
		local calls = { disabled = {}, reloads = 0 }
		_G.C_AddOns = AddonList(states, calls)
		_G.ReloadUI = function() calls.reloads = calls.reloads + 1 end
		local ok, err = pcall(fn, calls)
		_G.C_AddOns, _G.ReloadUI = prevAddOns, prevReload
		if not ok then
			error(err, 0)
		end
	end

	-- The sidebar entry of a module (its label and its power button).
	local function NavEntry(cfg, label)
		for _, w in ipairs(Subtree(cfg)) do
			if w._lbl and w._lbl:GetText() == label and w._pwr then
				return w
			end
		end
		return nil
	end

	-- Clicks the OK button of the open confirmation (its label is Confirm).
	local function ConfirmOk(cfg)
		for _, w in ipairs(Subtree(cfg)) do
			if w.__type == "Button" and w._label and w._label:GetText() == CT("cfg_confirm") then
				w:Click()
				return true
			end
		end
		return false
	end

	-- A module switch applies the addon list immediately without confirmation and never reloads (ReloadUI from addon code is blocked by the client);
	-- the action bar's Reload UI button is shown and glows until the player reloads (or reverts every switch), and it glows again on every open.
	Test("module switch: Tooltips and Farming toggle their addon directly through the sidebar button, do not reload, and manage Reload UI", function()
		WithClient(function()
			for i = 1, #MODULE_LOAD do LoadFresh(MODULE_LOAD[i]) end
			WithAddonList({ Agio_Tooltips = 2, Agio_Farm = 2 }, function(calls)
				-- Records the pulses of the Reload UI button; the real pulse still runs.
				local reload = nil
				local pulses = 0
				local prevPulse = Agio.Motion.Pulse
				Agio.Motion.Pulse = function(frame, ...)
					if reload and frame == reload then
						pulses = pulses + 1
					end
					return prevPulse(frame, ...)
				end
				local ok, err = pcall(function()
					Agio.UI.OpenConfig("test")
					local cfg = FindFrame("AgioConfigFrame")
					AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
					reload = FindButtonByText(cfg, CT("cfg_reload_ui"))
					AssertTrue(reload ~= nil, "the action bar has no Reload UI button")
					AssertEq(reload:IsShown(), false, "Reload UI is shown before any change")
					local modules = { { label = "cfg_mod_tooltips", folder = "Agio_Tooltips" }, { label = "cfg_mod_farm", folder = "Agio_Farm" } }
					for index, mod in ipairs(modules) do
						local nav = NavEntry(cfg, CT(mod.label))
						AssertTrue(nav ~= nil, mod.folder .. ": the sidebar entry has no power button")
						nav._pwr:Click()
						AssertEq(#calls.disabled, index, mod.folder .. ": the switch did not disable the addon immediately")
						AssertEq(calls.disabled[#calls.disabled], mod.folder, mod.folder .. ": the addon list was not switched")
						AssertEq(calls.reloads, 0, mod.folder .. ": the switch called ReloadUI from addon code")
						AssertEq(reload:IsShown(), true, mod.folder .. ": Reload UI is not shown after the switch")
					end
					AssertTrue(pulses > 0, "Reload UI does not glow after the switch")

					-- Closed and opened again in the same session: the pending reload is still shown and glows again.
					local pulsesBefore = pulses
					cfg:Hide()
					Agio.UI.OpenConfig("test")
					AssertEq(reload:IsShown(), true, "the pending reload is not shown when the window is opened again")
					AssertTrue(pulses > pulsesBefore, "the pending reload does not glow again after the window is opened again")

					-- Reverting every toggled module back to its initial state clears the pending reload button.
					for _, mod in ipairs(modules) do
						local nav = NavEntry(cfg, CT(mod.label))
						nav._pwr:Click()
					end
					AssertEq(reload:IsShown(), false, "Reload UI is still shown after reverting every module toggle")
				end)
				Agio.Motion.Pulse = prevPulse
				if not ok then
					error(err, 0)
				end
			end)
		end)
	end)

	-- The Reload UI button asks the core for the reload (Agio.RequestReload) and shows the core's notices: the configuration's
	-- notice when ReloadUI is missing, and the refusal toast when the client refuses the reload.
	Test("configuration: the Reload UI button asks the core reload, and shows the missing or refused notice", function()
		WithClient(function()
			for i = 1, #MODULE_LOAD do LoadFresh(MODULE_LOAD[i]) end
			WithAddonList({ Agio_Tooltips = 2 }, function(calls)
				local toasts = {}
				local prevNotify = Agio.Kit.Notify
				Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
				local ok, err = pcall(function()
					Agio.UI.OpenConfig("test")
					local cfg = FindFrame("AgioConfigFrame")
					AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
					local reload = FindButtonByText(cfg, CT("cfg_reload_ui"))
					AssertTrue(reload ~= nil, "the action bar has no Reload UI button")
					reload:Click()
					AssertEq(calls.reloads, 1, "the button asks the reload once")
					AssertEq(#toasts, 0, "a reload that is allowed shows no notice")

					_G.ReloadUI = nil
					reload:Click()
					AssertEq(#toasts, 1, "a missing ReloadUI shows one notice")
					AssertEq(toasts[1].text, CT("cfg_reload_unavailable"), "the notice is the configuration's")
					AssertEq(toasts[1].kind, "warn", "the notice is a warning")

					_G.ReloadUI = function()
						calls.reloads = calls.reloads + 1
						Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
					end
					reload:Click()
					AssertEq(#toasts, 2, "a refused reload shows the refusal toast")
					AssertEq(toasts[2].text, Agio.Strings.T("core", "reload_refused"), "the refusal is the core's notice")
				end)
				Agio.Kit.Notify = prevNotify
				if not ok then
					error(err, 0)
				end
			end)
		end)
	end)

	Test("module switch: a module whose addon is off shows the disabled banner in place of its page", function()
		WithClient(function()
			for i = 1, #MODULE_LOAD do LoadFresh(MODULE_LOAD[i]) end
			WithAddonList({ Agio_Farm = 0 }, function()
				Agio.UI.OpenConfig("test")
				local cfg = FindFrame("AgioConfigFrame")
				local nav = NavEntry(cfg, CT("cfg_mod_farm"))
				AssertTrue(nav ~= nil, "the Farming entry is missing")
				nav:Click()
				AssertTrue(FindTextExact(cfg, Agio.UI.ConfigText("cfg_mod_disabled_msg", CT("cfg_mod_farm"))) ~= nil,
					"no disabled banner while the Farming addon is off")
			end)
		end)
	end)

	-- A module the window has no text for, installed but not loaded: its sidebar entry is built from its TOC (X-Agio-Module) and
	-- labelled with its TOC title, and its switch is the only thing it offers.
	Test("catalog: an installed module that is not loaded is listed with its switch, labelled with its TOC title", function()
		WithClient(function()
			for i = 1, #MODULE_LOAD do LoadFresh(MODULE_LOAD[i]) end
			local scan = {}
			for _, addon in ipairs(_G.__addonScan) do scan[#scan + 1] = addon end
			local title = "|cffDCA77FAgio|r Zeta"
			scan[#scan + 1] = { name = "Agio_Zeta", title = title,
				meta = { Title = title, ["X-Agio-Module"] = "zeta", ["X-Agio-Order"] = "75" } }
			local prev = _G.C_AddOns
			_G.C_AddOns = _G.__addonApi(scan, { Agio_Zeta = 0 }, {})
			local ok, err = pcall(function()
				Agio.UI.OpenConfig("test")
				local cfg = FindFrame("AgioConfigFrame")
				AssertTrue(NavEntry(cfg, "Agio Zeta") ~= nil, "the installed-but-off module has no sidebar entry with its switch")
				Agio.UI.ToggleConfig("test")
			end)
			_G.C_AddOns = prev
			if not ok then error(err, 0) end
		end)
	end)
end
-- ConfigWindow.SelectPage: a page is chosen by its stable key, never by a sidebar label. A key that names no listed page
-- changes nothing and opens nothing.
Test("ConfigWindow.SelectPage: a stable key shows its page; a key with no listed page changes nothing and opens nothing", function()
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		local CW = Agio.UI.ConfigWindow
		AssertTrue(type(CW.SelectPage) == "function" and type(CW.GetPageKey) == "function", "the page API is public")
		AssertEq(CW.GetPageKey(), nil, "no page is on screen before the window is built")

		-- Refused keys: nothing opens.
		AssertEq(CW.SelectPage("no_such_page"), false, "an unknown key is refused")
		AssertEq(CW.SelectPage("tooltips.grid"), false, "a submenu of a module without submenus is refused")
		AssertEq(CW.SelectPage("ah.nope"), false, "an unknown submenu is refused")
		AssertEq(CW.SelectPage(nil), false, "no key is refused")
		AssertEq(CW.SelectPage(CT("cfg_mod_tooltips")), false, "a localised label is not a key")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg == nil or not cfg:IsShown(), "a refused key does not open the window")

		-- Listed keys open the window on their page.
		AssertEq(CW.SelectPage("ah"), true, "a listed module page is selected")
		cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "the window opens on the page")
		AssertEq(CW.GetPageKey(), "ah", "the page on screen is the one asked for")
		AssertEq(CW.SelectPage("mail"), true, "a second module page is selected")
		AssertEq(CW.GetPageKey(), "mail", "the open window moves to the new page")
		AssertEq(CW.SelectPage("tooltips"), true, "a module without submenus is selected")
		AssertEq(CW.GetPageKey(), "tooltips", "the module page is on screen")
		AssertEq(CW.SelectPage("ah.grid"), false, "a former submenu key is refused")
		AssertEq(CW.GetPageKey(), "tooltips", "a refused submenu key keeps the page on screen")

		-- A refused key leaves the page on screen as it was.
		AssertEq(CW.SelectPage("mail.settings"), false, "a retired key is refused again")
	end)
end)


-- ---------------------------------------------------------------------------
-- Coverage: every preference is edited on exactly one page, every page has its sections, and every text has es and en
-- ---------------------------------------------------------------------------
-- Preferences the window does not edit on purpose: the two column ratios are set by dragging the grid, the toast anchor
-- by the toast's own Mover button, and logLevel and mailThrottleSec never had a control. debugLogEnabled (the debug toggle)
-- is on the Data page in every build; logLevel has a control only in the log viewer of a development build. ahQtyUnit
-- ("Cantidad | Max | Stack") is set by the Buy view header only (AGENTS.md exception).
-- ahQuickSearchModifier keeps its default (the prototype has no row for it) and profHubPriceMode is chosen in the advisor.
-- The Sniper's five preferences are set by the Sniper window only (AGENTS.md exception): this page does not show them.
local NOT_EDITED = {
	ahQuickSearchModifier = true, profHubPriceMode = true,
	uiToastAnchor = true, logLevel = true, mailThrottleSec = true, ahQtyUnit = true,
	sniperMaxPct = true, sniperMaxCrowdLots = true,
	sniperCategories = true, sniperBisClasses = true, sniperSubCategories = true,
}
local DEV_ONLY = { logLevel = true }

Test("config window: every schema preference is edited on exactly one page, and every page has sections", function()
	WithClient(function()
		-- The Deals page lists its directions only for a character whose faction is known.
		SetGlobal("UnitFactionGroup", function() return "Horde", "Horde" end)
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		LoadDashboard()
		OpenAllPages()
		if Agio.UI.DealsWindow then
			AssertEq(Agio.UI.ConfigWindow.SelectPage("deals"), true, "the Deals page opens")
		end
		Agio.UI.ToggleConfig("test")

		local registry = Agio.UI.ConfigWindow.GetRegistry()
		AssertTrue(registry, "the window has no page registry")
		local count = {}
		for _, entry in pairs(registry) do
			for key in pairs(entry.keys) do count[key] = (count[key] or 0) + 1 end
		end
		local missing, repeated = {}, {}
		for _, field in ipairs(Agio.ConfigSchema.FIELDS) do
			local key = field.key
			-- uiAccent is edited only under a skin with an accent choice (the Agio skin).
			-- The arbitrage page is built only while Agio_Deals is registered.
			local arbitrageUnloaded = field.page == Agio.Enums.ConfigPage.DEALS and not Agio.UI.DealsWindow
			-- The price download block of the Datos page is built only while Agio Sync is present (ConfigData.lua).
			local priceDownloadUnlisted = key == "priceDownload" and not Agio.Sync.IsPresent()
			-- The retention choice of the Datos page is built only while Agio_Accounting or Agio_Farm is registered (ConfigData.lua).
			local retentionUnlisted = key == "dataRetention" and not (Agio.Modules.Has("accounting") or Agio.Modules.Has("farm"))
			local editable = field.page ~= Agio.Enums.ConfigPage.STATE and not NOT_EDITED[key] and not arbitrageUnloaded
				and not priceDownloadUnlisted and not retentionUnlisted
				and (Agio.DEV_MODE == true or not DEV_ONLY[key])
				and (key ~= "uiAccent" or Agio.Theme.HasAccentChoice())
			if editable then
				local n = count[key] or 0
				if n == 0 then missing[#missing + 1] = key end
				if n > 1 then repeated[#repeated + 1] = key end
			end
		end
		AssertEq(#missing, 0, "preferences no page edits: " .. table.concat(missing, ", "))
		AssertEq(#repeated, 0, "preferences edited on more than one page: " .. table.concat(repeated, ", "))

		for _, page in ipairs(PAGES) do
			local pageKey = page.module:gsub("^cfg_mod_", "")
			local entry = registry[pageKey]
			AssertTrue(entry and #entry.sections > 0, "page " .. page.name .. " has no sections")
		end
		AssertTrue(registry.prof and #registry.prof.sections > 0, "the Professions page has no sections")
		-- The minimap button is a window preference of the Appearance page; the Accounting page no longer holds it.
		AssertTrue(registry.ui and registry.ui.keys.minimapHide == 1, "the minimap button is not edited on the Appearance page")
		AssertTrue(registry.accounting and registry.accounting.keys.minimapHide == nil, "the minimap button is still on the Accounting page")
	end)
end)

Test("config texts: every cfg text has an es and an en value, and the Spanish has no voseo", function()
	local src = JoinMultilineTexts(ReadSource("Agio/UI/Config/ConfigStrings.lua"))
	local incomplete, voseo = {}, {}
	local VOSEO = { "podés", "tenés", "querés", "sabés", "elegí", "hacé", "poné", "mirá", "ingresá", "seleccioná", "vos " }
	for line in src:gmatch("[^\n]+") do
		local key = line:match("^%s*(cfg_[%w_]+) = ")
		if key then
			local es, en = line:match('^%s*cfg_[%w_]+ = { es = "(.-)", en = "(.-)" },?%s*$')
			if not es or es == "" or en == "" then
				incomplete[#incomplete + 1] = key
			else
				for _, word in ipairs(VOSEO) do
					if es:lower():find(word, 1, true) then voseo[#voseo + 1] = key .. " (" .. word .. ")" end
				end
			end
		end
	end
	AssertEq(#incomplete, 0, "texts without es and en: " .. table.concat(incomplete, ", "))
	AssertEq(#voseo, 0, "Spanish texts with voseo: " .. table.concat(voseo, ", "))
end)

-- ---------------------------------------------------------------------------
-- Layout of the window: the top bar (search box), the sidebar (order, pinned page), the panels and full-width
-- rows of a page, and the page reset (only the current page, unsaved, undone by Cancel)
-- ---------------------------------------------------------------------------
local function LoadConfigWindow()
	LoadFresh("Agio/UI/Config/ConfigStrings.lua")
	LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
	LoadFresh("Agio/UI/Config/ConfigColumns.lua")
	LoadFresh("Agio/UI/Config/ConfigAH.lua")
	LoadFresh("Agio/UI/Config/ConfigMail.lua")
	LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
	LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
	LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
	LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
	LoadFresh("Agio/UI/Config/ConfigUI.lua")
	LoadFresh("Agio/UI/Config/ConfigGame.lua")
	LoadFresh("Agio/UI/Config/ConfigData.lua")
	LoadFresh("Agio/UI/Config/ConfigAbout.lua")
	LoadFresh("Agio/UI/ConfigWindow.lua")
	LoadDashboard()
end

-- The sidebar entry of a page, found by its label (its label FontString is `_lbl`).
local function SidebarEntry(cfg, label)
	for _, w in ipairs(Subtree(cfg)) do
		if w.__type == "Button" and w._lbl and w._lbl:GetText() == label then return w end
	end
	return nil
end

-- Every button whose own text or child text reads `text`, in creation order.
local function AllButtonsWithText(root, text)
	local hits = {}
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "Button" then
			local hit = w.__text == text
			for _, child in ipairs(w.__children) do
				if child.__text == text then hit = true end
			end
			if hit then hits[#hits + 1] = w end
		end
	end
	return hits
end

-- True when `w` is `ancestor` or sits under it.
local function IsUnder(w, ancestor)
	local p = w
	while p do
		if p == ancestor then return true end
		p = p.__parent
	end
	return false
end

local function HasSection(entry, title)
	for _, s in ipairs(entry and entry.sections or {}) do
		if s == title then return true end
	end
	return false
end

-- Clicks the OK button of the open page reset confirmation (its label is Reset). The reset runs only through it.
-- Clicks the OK button of the confirmation dialog (a page may have its own "Restablecer" button too).
local function ConfirmResetOk(cfg)
	for _, w in ipairs(Subtree(cfg)) do
		if w.__type == "Button" and w._agioConfirmOk and w._label and w._label:GetText() == CT("cfg_reset") and w:IsShown() then
			w:Click()
			return true
		end
	end
	return false
end

-- The rows the page `pageKey` tracked when it was built: the full-width frames (at least 40 px high) anchored to the page,
-- sorted by top. Read from the page's own tracking, not from every frame of the window: the Columns lists of other pages are
-- frames too. The panels (BackdropTemplate frames) and the section headings (28 px) are not rows. Returns the rows and page.
local function PageRows(pageKey)
	local content = Agio.UI.ConfigWindow.GetFrame().content
	local rows, page = {}, nil
	for _, entry in ipairs(content._pageRows[pageKey] or {}) do
		local f = entry.frame
		local p = f and f.__points and f.__points[1]
		if p and p[1] == "TOPLEFT" and (f.__h or 0) >= 40 then
			page = page or p[2]
			if p[2] == page then
				rows[#rows + 1] = { top = -(p[5] or 0), x = p[4] or 0, h = f.__h }
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.top ~= b.top then return a.top < b.top end
		return a.x < b.x
	end)
	return rows, page
end
Test("ventana: la barra lateral lista Apariencia y Avisos arriba, los modulos en orden y Datos y Acerca de Agio fijados abajo", function()
	WithClient(function()
		LoadConfigWindow()
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
		local content = Agio.UI.ConfigWindow.GetFrame().content

		-- The sidebar order holds the module entries built for the installed modules; the Arbitrage entry is built while it is
		-- installed (Agio Sync only decides whether it is shown). The farm entries follow the registration, with the game page.
		local deals = (Agio.UI.DealsWindow ~= nil or Agio.Modules.Installed("Agio_Deals"))
		local expected = { "ui", "toasts", "game", "ah", "tooltips", "mail", "prof", "accounting" }
		if deals then table.insert(expected, "deals") end
		if Agio.Modules.Has("farm") then
			table.insert(expected, "farm")
		end
		table.insert(expected, "data")
		table.insert(expected, "about")
		local order = content:GetSidebarOrder()
		AssertEq(#order, #expected, "la barra lateral lista " .. #order .. " paginas, se esperaban " .. #expected)
		for i = 1, #expected do
			AssertEq(order[i], expected[i], "la pagina " .. i .. " de la barra lateral")
		end

		AssertEq(CT("cfg_mod_ui"), "Apariencia", "the appearance page is labelled Apariencia")
		AssertTrue(SidebarEntry(cfg, CT("cfg_mod_toasts")), "the sidebar has no Avisos entry")
		AssertTrue(TextsUnder(cfg)[CT("cfg_grp_modules")], "the sidebar has no MODULOS title")

		-- The sidebar flows top to bottom as the prototype: the general group, the modules, then the Agio group (data, about).
		AssertEq(SidebarEntry(cfg, CT("cfg_mod_ui")).__points[1][1], "TOPLEFT", "Apariencia is not a fixed top row")
		AssertEq(SidebarEntry(cfg, CT("cfg_mod_data")).__points[1][1], "TOPLEFT", "Datos does not flow after the modules")
		AssertEq(SidebarEntry(cfg, CT("cfg_mod_about")).__points[1][1], "TOPLEFT", "Acerca de Agio does not flow after the modules")
		AssertTrue(TextsUnder(cfg)[CT("cfg_grp_agio")], "the sidebar has no Agio title")

		-- The search box is in the title bar (the prototype's titleExtra), not in the sidebar, with a fixed 300 px width.
		local search = content._searchBox
		AssertTrue(search, "the window has no search box")
		AssertTrue(IsUnder(search, cfg), "the search box is not in the window")
		AssertTrue(IsUnder(search, cfg.titleBar), "the search box is not in the title bar")
		AssertTrue(not IsUnder(search, SidebarEntry(cfg, CT("cfg_mod_ui")).__parent), "the search box is in the sidebar")
		AssertEq(search.__points and search.__points[1][1], "RIGHT", "the search box is anchored at the right of the title bar")
		AssertEq(search.__points and search.__points[1][2], cfg.titleBar, "the search box is anchored to the title bar")
		cfg.titleBar:SetSize(960, 32)
		AssertEq(search:GetWidth(), 300, "the search box keeps its prototype width in a wide title bar")
		cfg.titleBar:SetSize(200, 32)
		AssertEq(search:GetWidth(), 300, "the search box keeps its prototype width in a narrow title bar")
		-- The welcome button is on the About page only (issue #17): the title bar has none, the About page has it.
		AssertTrue(Agio.UI.ConfigWindow.SelectPage("about"), "the About page is refused")
		local welcome = AllButtonsWithText(cfg, CT("cfg_about_welcome_btn"))[1]
		AssertTrue(welcome ~= nil, "the About page has no welcome button")
		AssertTrue(not IsUnder(welcome, cfg.titleBar), "the welcome button is on the title bar")
		AssertTrue(TextsUnder(cfg.titleBar)[CT("cfg_window_title")], "the title bar does not show the title")
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Avisos: la pagina tiene el interruptor, los cuatro tipos y la posicion; Apariencia ya no tiene ninguno", function()
	WithClient(function()
		LoadConfigWindow()
		local CW = Agio.UI.ConfigWindow
		AssertTrue(CW.SelectPage("toasts"), "the toasts key is refused")
		AssertEq(CW.GetPageKey(), "toasts", "the toasts page is not on screen")
		AssertTrue(CW.SelectPage("ui"), "the ui key is refused")
		local toastKeys = { "uiToastsEnabled", "uiToastShowInfo", "uiToastShowSuccess", "uiToastShowWarn", "uiToastShowError", "fullScanReadyNotice" }
		local reg = CW.GetRegistry()
		for _, key in ipairs(toastKeys) do
			AssertTrue(reg.toasts and reg.toasts.keys[key] == 1, "the notifications page does not edit " .. key)
			AssertEq(reg.ui.keys[key], nil, "the appearance page still edits " .. key)
		end
		AssertTrue(HasSection(reg.toasts, CT("cfg_sec_toasts")), "the notifications page has no section")
		AssertTrue(reg.ui.keys.uiAccent == 1 and reg.ui.keys.uiFontOffset == 1, "the appearance page lost its accent or text size row")

		-- The position controls (Probar, Mover, Restablecer) belong to the notifications page.
		AssertTrue(CW.SelectPage("toasts"), "the toasts page is refused")
		local cfg = FindFrame("AgioConfigFrame")
		AssertTrue(#AllButtonsWithText(cfg, CT("cfg_toast_move")) > 0, "the notifications page has no Mover button")
		AssertEq(CW.SelectPage("no_such_page"), false, "an unknown key is still refused")
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Subasta: sin pestanas; sus cuatro secciones (Comprar, Vender, Columnas, Favoritos) van en la misma pagina", function()
	WithClient(function()
		LoadConfigWindow()
		local CW = Agio.UI.ConfigWindow
		AssertTrue(CW.SelectPage("ah"), "the Auction House page is refused")
		local cfg = FindFrame("AgioConfigFrame")
		local content = CW.GetFrame().content
		AssertEq(content:GetPageKey(), "ah", "the Auction House page is not on screen")
		local reg = content:GetRegistry()
		local entry = reg.ah
		AssertTrue(entry, "the Auction House page has no registry entry")
		local keys = { "safeBuyMaxPctMarket", "ahRefreshHotkey", "ahAskMode", "ahGoblinMode", "defaultSellDuration" }
		for _, key in ipairs(keys) do
			AssertTrue(entry.keys[key] == 1, "the Auction House page does not edit " .. key)
		end
		local sections = { "cfg_sec_ah_buy", "cfg_sec_ah_restore", "cfg_sec_ah_sell", "cfg_sec_columns" }
		local texts = TextsUnder(cfg)
		for _, title in ipairs(sections) do
			AssertTrue(HasSection(entry, CT(title)), "the Auction House page has no section " .. title)
			-- The columns block names itself: its section title is for the search only.
			local visible = title == "cfg_sec_columns" and "cfg_cols_label_offers" or title
			AssertTrue(Shown(texts, CT(visible)), "the Auction House page does not show the section " .. title)
		end
		-- Hidden sell items are state: they are restored from the Sell tab, not from the settings (issue #18).
		AssertEq(texts["HIDDEN"], nil, "the Auction House page shows a HIDDEN section")
		AssertEq(texts["OCULTOS"], nil, "the Auction House page shows an OCULTOS section")
		AssertEq(CW.GetRegistry()["ah.buy"], nil, "a page key of a former tab is still registered")

		-- The page stays on screen while the rest of the window changes.
		AssertTrue(CW.SelectPage("mail"), "the mailbox page is refused")
		AssertEq(content:GetPageKey(), "mail", "the mailbox page is not on screen")
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Restablecer esta pagina: vuelve a los valores por defecto solo la pagina actual, sin guardar; Cancelar lo deshace", function()
	WithClient(function()
		LoadConfigWindow()
		Agio.Config.Set("tooltipShowLowest", false)
		Agio.Config.Set("safeBuyMaxPctMarket", 200)
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		local CW = Agio.UI.ConfigWindow
		AssertTrue(CW.SelectPage("tooltips"), "the tooltips page is refused")

		local resetBtn = AllButtonsWithText(cfg, CT("cfg_reset_page"))[1]
		AssertTrue(resetBtn and resetBtn:IsEnabled(), "the page reset is not offered on a module page")
		resetBtn:Click()
		AssertEq(Agio.Config.Get("tooltipShowLowest"), false, "the page reset ran before its confirmation")
		AssertTrue(ConfirmResetOk(cfg), "the page reset asks for no confirmation")
		AssertEq(Agio.Config.Get("tooltipShowLowest"), true, "the page reset did not restore the default")
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 200, "the page reset changed another page")

		-- The reset is unsaved: Cancel brings the value back to the one the window opened with.
		local cancels = AllButtonsWithText(cfg, CT("cfg_cancel"))
		AssertTrue(#cancels > 0, "the window has no Cancel button")
		cancels[#cancels]:Click()
		AssertEq(Agio.Config.Get("tooltipShowLowest"), false, "Cancel did not undo the page reset")
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 200, "Cancel changed the other page")

		-- Saved: the reset stays.
		CW.SelectPage("tooltips")
		AllButtonsWithText(cfg, CT("cfg_reset_page"))[1]:Click()
		AssertTrue(ConfirmResetOk(cfg), "the page reset asks for no confirmation")
		local saves = AllButtonsWithText(cfg, CT("cfg_save"))
		saves[#saves]:Click()
		AssertEq(Agio.Config.Get("tooltipShowLowest"), true, "Save did not keep the page reset")

		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		Agio.UI.ToggleConfig("test")
	end)
end)

-- The Apariencia page (its rows and its panels) on a scroll width of `width`.
local function OpenAppearance(width)
	local rows, panels
	WithClient(function()
		LoadConfigWindow()
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		for _, w in ipairs(Subtree(cfg)) do
			if w.__type == "ScrollFrame" then w.__w = width end
		end
		local ok, err = pcall(function()
			Agio.UI.ConfigWindow.SelectPage("ui")
			local page
			rows, page = PageRows("ui")
			panels = {}
			for _, w in ipairs(Subtree(cfg)) do
				local p = w.__points and w.__points[1]
				if w.__type == "Frame" and w._agioRole == "panel" and p and p[1] == "TOPLEFT" and p[2] == page and (w.__h or 0) > 0 then
					local top = -(p[5] or 0)
					panels[#panels + 1] = { frame = w, top = top, bottom = top + w.__h }
				end
			end
		end)
		Agio.UI.ToggleConfig("test")
		if not ok then error(err, 0) end
	end)
	return rows, panels
end

Test("Apariencia: cada opcion ocupa una fila de ancho completo, una debajo de otra, sin solaparse", function()
	local rows = OpenAppearance(900)
	-- The look block (the colour picker), the window transparency (under the colour, #238), the accent, the window navigation,
	-- language, text size, the minimap button and the animations: eight rows (the accent and the navigation are rows of their
	-- own since #234).
	AssertEq(#rows, 8, "Apariencia has eight rows")
	for i = 1, #rows do
		AssertEq(rows[i].x, rows[1].x, "row " .. i .. " does not start at the panel's edge")
		AssertTrue(rows[i].h >= 40, "row " .. i .. " is shorter than a full row")
		if i > 1 then
			AssertTrue(rows[i].top >= rows[i - 1].top + rows[i - 1].h, "row " .. i .. " overlaps the row above it")
		end
	end
end)

Test("Apariencia: su seccion va en un panel, y cada fila cae dentro de ese panel", function()
	local rows, panels = OpenAppearance(900)
	AssertEq(#panels, 2, "Apariencia has one panel for each of its two sections (Estilo and Movimiento)")
	for i = 1, #rows do
		local inside = 0
		for _, pn in ipairs(panels) do
			if rows[i].top >= pn.top and rows[i].top + rows[i].h <= pn.bottom then inside = inside + 1 end
		end
		AssertEq(inside, 1, "row " .. i .. " is not inside exactly one panel")
	end
end)
Test("Restablecer esta pagina: Datos la ofrece (tiene la preferencia inventorySources), solo restablece su pagina y Cancelar lo deshace", function()
	WithClient(function()
		LoadConfigWindow()
		Agio.Config.Set("inventorySources", { bags = true, bank = false, mail = true, auction = true })
		Agio.Config.Set("tooltipShowLowest", false)
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		local CW = Agio.UI.ConfigWindow
		AssertTrue(CW.SelectPage("data"), "the data page is refused")
		local resetBtn = AllButtonsWithText(cfg, CT("cfg_reset_page"))[1]
		AssertEq(resetBtn:IsEnabled(), true, "the data page does not offer the reset although it holds inventorySources")
		resetBtn:Click()
		AssertTrue(ConfirmResetOk(cfg), "the page reset asks for no confirmation")
		AssertEq(Agio.Config.Get("inventorySources").bank, true, "the page reset did not restore the inventory sources")
		AssertEq(Agio.Config.Get("tooltipShowLowest"), false, "the page reset changed another page")
		local cancels = AllButtonsWithText(cfg, CT("cfg_cancel"))
		cancels[#cancels]:Click()
		AssertEq(Agio.Config.Get("inventorySources").bank, false, "Cancel did not undo the page reset")
		Agio.Config.Set("inventorySources", { bags = true, bank = true, mail = true, auction = true })
		Agio.Config.Set("tooltipShowLowest", true)
		Agio.UI.ToggleConfig("test")
	end)
end)

-- The Data page is the core's page: with Agio_Accounting not registered (its registrations taken away as a core-only client
-- has them, and its page file not loaded), the owned-stock chips still show, and a chip writes inventorySources.
Test("Datos sin Agio_Accounting: las fuentes de inventario se ven y su pastilla escribe inventorySources", function()
	WithClient(function()
		local snap = Agio.Modules.SnapshotForTests()
		local ok, err = pcall(function()
			LoadFresh("Agio/UI/Config/ConfigStrings.lua")
			LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
			LoadFresh("Agio/UI/Config/ConfigColumns.lua")
			LoadFresh("Agio/UI/Config/ConfigAH.lua")
			LoadFresh("Agio/UI/Config/ConfigMail.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio/UI/Config/ConfigUI.lua")
			LoadFresh("Agio/UI/Config/ConfigData.lua")
			LoadFresh("Agio/UI/Config/ConfigAbout.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
			AssertEq(Agio.Modules.Has("accounting"), false, "the accounting module is still registered")
			Agio.Config.Set("inventorySources", { bags = true, bank = true, mail = true, auction = true })
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			AssertTrue(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
			local CW = Agio.UI.ConfigWindow
			AssertTrue(CW.SelectPage("data"), "the data page is refused without the accounting module")
			AssertTrue(FindTextExact(cfg, CT("cfg_sec_inventory")), "the inventory section is missing on the Data page")
			AssertTrue(FindTextExact(cfg, CT("cfg_inv_count")), "the inventory chips row is missing on the Data page")
			local bank = FindButtonByText(cfg, CT("cfg_inv_src_bank"))
			AssertTrue(bank, "the bank chip is missing on the Data page")
			AssertEq(Agio.Config.Get("inventorySources").bank, true, "the bank source starts on")
			bank:Click()
			AssertEq(Agio.Config.Get("inventorySources").bank, false, "the bank chip did not write inventorySources")
			AssertEq(Agio.Config.Get("inventorySources").bags, true, "the bank chip changed another source")
			bank:Click()
			AssertEq(Agio.Config.Get("inventorySources").bank, true, "the bank chip did not write it back on")

			local registry = CW.GetRegistry()
			AssertTrue(registry.data and registry.data.keys.inventorySources, "the Data page does not edit inventorySources")
			AssertTrue(registry.accounting == nil, "a page of the absent accounting module is in the registry")
			Agio.UI.ToggleConfig("test")
		end)
		Agio.Modules.RestoreForTests(snap)
		Agio.Config.Set("inventorySources", { bags = true, bank = true, mail = true, auction = true })
		if not ok then error(err, 0) end
	end)
end)

-- The modules whose columns tab this window lists: Arbitrage only while its window module is loaded.
-- Agio Sync present: the Arbitrage page is listed (ConfigWindow reads Agio.Sync live; the pricebook status is the source).
local function SetSyncPresent()
	_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
end

local function ColumnModules()
	local mods = { "accounting", "prof" }
	if Agio.UI.DealsWindow then mods[#mods + 1] = "deals" end
	return mods
end

Test("Contabilidad, Profesiones y Arbitraje: cada una es una sola pagina; sus columnas son la seccion Columnas de esa pagina", function()
	WithClient(function()
		LoadConfigWindow()
		SetSyncPresent()
		Agio.UI.OpenConfig("test")
		local CW = Agio.UI.ConfigWindow
		local content = CW.GetFrame().content
		for _, mod in ipairs(ColumnModules()) do
			AssertTrue(CW.SelectPage(mod), mod .. ": the module is refused")
			AssertEq(content:GetPageKey(), mod, mod .. ": the module page is not on screen")
			AssertTrue(HasSection(CW.GetRegistry()[mod], CT("cfg_sec_columns")), mod .. ": the page has no Columns section")
		end
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Contabilidad, Profesiones y Arbitraje: cada grilla edita sus preferencias de columnas en su pagina", function()
	WithClient(function()
		LoadConfigWindow()
		SetSyncPresent()
		Agio.UI.OpenConfig("test")
		local CW = Agio.UI.ConfigWindow
		for _, mod in ipairs(ColumnModules()) do
			AssertTrue(CW.SelectPage(mod), mod .. ": the module is refused")
		end
		local reg = CW.GetRegistry()
		AssertTrue(reg.accounting and reg.accounting.keys.accColumns and reg.accounting.keys.accColumnOrder, "accounting edits accColumns and accColumnOrder")
		AssertTrue(reg.prof and reg.prof.keys.profColumns and reg.prof.keys.profColumnOrder, "advisor edits profColumns and profColumnOrder")
		if Agio.UI.DealsWindow then
			AssertTrue(reg.deals and reg.deals.keys.dealsColumns and reg.deals.keys.dealsColumnOrder, "arbitrage edits dealsColumns and dealsColumnOrder")
		end
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Arbitraje: el modulo se lista mientras Agio_Deals esta instalado y Agio Sync presente; su General muestra el estado de Agio Sync", function()
	WithClient(function()
		LoadConfigWindow()
		SetSyncPresent()
		Agio.UI.OpenConfig("test")
		local cfg = FindFrame("AgioConfigFrame")
		local CW = Agio.UI.ConfigWindow
		local listed = false
		for _, w in ipairs(Subtree(cfg)) do
			if w.__type == "Button" and w._lbl and w._lbl:GetText() == CT("cfg_mod_deals") and w:IsShown() then listed = true end
		end
		local expected = Agio.UI.DealsWindow ~= nil or Agio.Modules.Installed("Agio_Deals")
		AssertEq(listed, expected, "the Arbitrage module is listed while it is installed")
		if Agio.UI.DealsWindow then
			AssertTrue(CW.SelectPage("deals"), "the Arbitrage module is refused")
			local texts = TextsUnder(cfg)
			AssertTrue(texts[Agio.Strings.T("deals", "cfg_sec_deals_sync")], "the Agio Sync section is shown")
			AssertTrue(texts[Agio.Strings.T("deals", "cfg_deals_sync_label")], "the Agio Sync status row is shown")
		end
		Agio.UI.ToggleConfig("test")
	end)
end)

Test("Config window: a reopen on the Deals page without Agio Sync shows the page and no notice", function()
	WithClient(function()
		LoadConfigWindow()
		if not Agio.UI.DealsWindow then
			return
		end
		local realPresent, realNotify = Agio.Sync.IsPresent, Agio.Kit.Notify
		local present, toasts = true, 0
		Agio.Sync.IsPresent = function() return present end
		Agio.Kit.Notify = function()
			toasts = toasts + 1
		end
		local ok, err = pcall(function()
			local cfg
			Agio.UI.OpenConfig("test")
			cfg = FindFrame("AgioConfigFrame")
			AssertTrue(Agio.UI.ConfigWindow.SelectPage("deals"), "the Deals page is refused with Agio Sync")
			AssertEq(cfg.content:GetPageKey(), "deals", "the Deals page is on screen")
			Agio.UI.ToggleConfig("test")
			present = false
			Agio.UI.OpenConfig("test")
			AssertEq(toasts, 0, "the reopen shows no notice")
			AssertEq(cfg.content:GetPageKey(), "deals", "the reopen stays on the Deals page")
			Agio.UI.ToggleConfig("test")
		end)
		Agio.Sync.IsPresent, Agio.Kit.Notify = realPresent, realNotify
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Restablecer esta pagina en Contabilidad (Columnas): devuelve las columnas y su orden por defecto, sin tocar otra pagina", function()
	WithClient(function()
		LoadConfigWindow()
		Agio.Config.Set("accColumns", { bought = false, spent = true, sold = true, received = true, balance = true,
			avg_cost = true, stock = true, held = true, margin = true, expired = true, lost = true })
		Agio.Config.Set("tooltipShowLowest", false)
		local ok, err = pcall(function()
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			local CW = Agio.UI.ConfigWindow
			AssertTrue(CW.SelectPage("accounting"), "the accounting module is refused")
			local resetBtn = AllButtonsWithText(cfg, CT("cfg_reset_page"))[1]
			AssertTrue(resetBtn and resetBtn:IsEnabled(), "the accounting page offers no page reset")
			resetBtn:Click()
			AssertTrue(ConfirmResetOk(cfg), "the page reset asks for no confirmation")
			AssertEq(Agio.Config.Get("accColumns").bought, true, "the reset shows the hidden column again")
			AssertEq(Agio.Config.Get("tooltipShowLowest"), false, "the reset touched another page")
			Agio.UI.ToggleConfig("test")
		end)
		Agio.Config.Set("accColumns", Agio.GridColumns.DefaultVisible("acc"))
		Agio.Config.Set("tooltipShowLowest", true)
		if not ok then error(err, 0) end
	end)
end)

-- The offer grid (Agio_AH's OfferColumns) is not a schema field: its columns, their order and the Buy split ratio are reset by
-- the Auction House page's reset hook, and by Reset every setting. Cancel undoes that reset like the schema preferences.
-- The helpers below sit in their own block, so they add no locals to the enclosing test function.
do
-- The grid is changed the way a player leaves it: the owners column off, the first two columns swapped, the split moved.
local function ChangeOfferGrid()
	if not Agio.db then Agio.Config.Init() end
	local OC = Agio.MODULES.OfferColumns
	OC.SetEnabled("owners", false)
	OC.MoveColumn(1, 2)
	OC.SetBuySplitRatio(0.55)
end

local function OfferOrderText(OC)
	return table.concat(OC.GetOrder(), ",")
end

local function DefaultOfferOrderText(OC)
	local keys = {}
	for i, def in ipairs(OC.GetCatalog()) do keys[i] = def.key end
	return table.concat(keys, ",")
end

-- True when the button and every frame above it are not hidden: a hidden page keeps its buttons, and the stub's IsShown reads
-- only the frame's own flag.
local function OnScreen(w)
	local p = w
	while p do
		if p.__shown == false then return false end
		p = p.__parent
	end
	return true
end

Test("Reset this page on the Auction House page also resets the offer grid (columns, order and split); Cancel brings it back", function()
	WithClient(function()
		LoadConfigWindow()
		local OC = Agio.MODULES.OfferColumns
		ChangeOfferGrid()
		local ok, err = pcall(function()
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			local CW = Agio.UI.ConfigWindow
			AssertTrue(CW.SelectPage("ah"), "the Auction House page is refused")

			local resetBtn = AllButtonsWithText(cfg, CT("cfg_reset_page"))[1]
			AssertTrue(resetBtn and resetBtn:IsEnabled(), "the Auction House page offers no page reset")
			resetBtn:Click()
			AssertEq(OC.IsEnabled("owners"), false, "the page reset ran before its confirmation")
			AssertTrue(ConfirmResetOk(cfg), "the page reset asks for no confirmation")
			AssertEq(OC.IsEnabled("owners"), true, "the page reset did not show the owners column again")
			AssertEq(OfferOrderText(OC), DefaultOfferOrderText(OC), "the page reset did not restore the column order")
			AssertEq(OC.GetBuySplitRatio(), 0.40, "the page reset did not restore the Buy split ratio")

			-- The reset is unsaved: Cancel brings the changed grid back.
			local cancels = AllButtonsWithText(cfg, CT("cfg_cancel"))
			AssertTrue(#cancels > 0, "the window has no Cancel button")
			cancels[#cancels]:Click()
			AssertEq(OC.IsEnabled("owners"), false, "Cancel did not undo the grid reset (columns)")
			AssertTrue(OfferOrderText(OC) ~= DefaultOfferOrderText(OC), "Cancel did not undo the grid reset (order)")
			AssertEq(OC.GetBuySplitRatio(), 0.55, "Cancel did not undo the grid reset (Buy split ratio)")
			Agio.UI.ToggleConfig("test")
		end)
		OC.ResetDefaults()
		if not ok then error(err, 0) end
	end)
end)

Test("Reset every setting keeps the imported skins and puts the default look back", function()
	WithClient(function()
		LoadConfigWindow()
		local Skins = Agio.Theme.Skins
		local imported = Skins.Add('{"format":"agio-skin","version":1,"name":"Reinicio","shape":"recta","back":"#101820","text":"#e0e8f0","accent":"#40a0ff"}')
		Agio.Config.Set("uiSkins", imported.list)
		Agio.Config.Set("uiVariation", imported.id)
		local ok, err = pcall(function()
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			AssertTrue(Agio.UI.ConfigWindow.SelectPage("about"), "the About page is refused")
			local resetAll = nil
			for _, w in ipairs(AllButtonsWithText(cfg, CT("cfg_reset"))) do
				if not w._agioConfirmOk and OnScreen(w) then
					resetAll = w
					break
				end
			end
			AssertTrue(resetAll, "the About page has no reset of every setting")
			resetAll:Click()
			AssertTrue(ConfirmResetOk(cfg), "reset of every setting asks for no confirmation")
			AssertEq(Agio.Config.Get("uiVariation"), "noche", "reset of every setting put the default look back")
			AssertTrue(Skins.IsImported(imported.id), "reset of every setting kept the imported skin")
			Agio.UI.ToggleConfig("test")
		end)
		Agio.Config.Set("uiSkins", {})
		Agio.Config.Set("uiVariation", "noche")
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Reset every setting also resets the offer grid; Cancel brings it back", function()
	WithClient(function()
		LoadConfigWindow()
		local OC = Agio.MODULES.OfferColumns
		ChangeOfferGrid()
		local ok, err = pcall(function()
			Agio.UI.OpenConfig("test")
			local cfg = FindFrame("AgioConfigFrame")
			local CW = Agio.UI.ConfigWindow
			AssertTrue(CW.SelectPage("about"), "the About page is refused")

			-- The reset of every setting is the About page's own button: not the confirmation's OK button (labelled the same way) and not
			-- the Auction House layout reset, which sits on the hidden page.
			local resetAll = nil
			for _, w in ipairs(AllButtonsWithText(cfg, CT("cfg_reset"))) do
				if not w._agioConfirmOk and OnScreen(w) then
					resetAll = w
					break
				end
			end
			AssertTrue(resetAll, "the About page has no reset of every setting")
			resetAll:Click()
			AssertTrue(ConfirmResetOk(cfg), "reset of every setting asks for no confirmation")
			AssertEq(OC.IsEnabled("owners"), true, "reset of every setting did not show the owners column again")
			AssertEq(OfferOrderText(OC), DefaultOfferOrderText(OC), "reset of every setting did not restore the column order")
			AssertEq(OC.GetBuySplitRatio(), 0.40, "reset of every setting did not restore the Buy split ratio")

			local cancels = AllButtonsWithText(cfg, CT("cfg_cancel"))
			AssertTrue(#cancels > 0, "the window has no Cancel button")
			cancels[#cancels]:Click()
			AssertEq(OC.IsEnabled("owners"), false, "Cancel did not undo the reset of every setting (columns)")
			AssertEq(OC.GetBuySplitRatio(), 0.55, "Cancel did not undo the reset of every setting (Buy split ratio)")
			Agio.UI.ToggleConfig("test")
		end)
		OC.ResetDefaults()
		if not ok then error(err, 0) end
	end)
end)

-- Issue #163: a change of language with the window open leaves no text of a page in the language it was built in. Each page is
-- read in Spanish and in English from a new window; after the change, no Spanish-only text of the page may be on it.
Test("Language change with the settings open: every text of every page follows (names, help lines, sidebar, header)", function()
	WithClient(function()
		local PAGES = { "ui", "toasts", "game", "data", "about", "ah", "tooltips", "mail", "prof", "accounting", "deals", "farm" }
		local saved = Agio.Config.Get("uiLanguage")
		local function OnScreenTexts(page)
			AssertTrue(Agio.UI.ConfigWindow.SelectPage(page), "the page " .. page .. " is refused")
			RunTimers()
			local out = {}
			for _, w in ipairs(Subtree(FindFrame("AgioConfigFrame"))) do
				if w.__text and w.__text ~= "" and OnScreen(w) then out[w.__text] = true end
			end
			return out
		end
		local function OpenIn(lang)
			Agio.Config.Set("uiLanguage", lang)
			LoadConfigWindow()
			Agio.UI.OpenConfig("test")
		end
		local ok, err = pcall(function()
			OpenIn("en")
			local english = {}
			for _, page in ipairs(PAGES) do english[page] = OnScreenTexts(page) end
			Agio.UI.ToggleConfig("test")

			OpenIn("es")
			local spanish = {}
			for _, page in ipairs(PAGES) do spanish[page] = OnScreenTexts(page) end
			local left = {}
			local function Check(page, when)
				local now = OnScreenTexts(page)
				for text in pairs(now) do
					if spanish[page][text] and not english[page][text] then
						left[#left + 1] = when .. " " .. page .. ": " .. text
					end
				end
			end
			-- The change on the Appearance page, where the player makes it, then every page visited after it.
			OnScreenTexts("ui")
			Agio.Config.Set("uiLanguage", "en")
			for _, w in ipairs(Subtree(FindFrame("AgioConfigFrame"))) do
				local text = w.__text
				if text and OnScreen(w) and spanish.ui[text] and not english.ui[text] then
					left[#left + 1] = "at once: " .. text
				end
			end
			for _, page in ipairs(PAGES) do Check(page, "later") end
			table.sort(left)
			AssertEq(#left, 0, "texts still in Spanish: " .. table.concat(left, " | "))
		end)
		Agio.Config.Set("uiLanguage", saved or "auto")
		if not ok then error(err, 0) end
	end)
end)
end

	-- The Mailbox page laid out against a recording builder: the sections in order, each with the number of controls under it.
	-- With withMail false the Agio_Mail modules are hidden for the build (the page then has only the saved data).
	local function MailboxSections(withMail)
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		local savedAlts, savedHistory = Agio.MODULES.MailAlts, Agio.MODULES.MailHistory
		if not withMail then
			Agio.MODULES.MailAlts, Agio.MODULES.MailHistory = nil, nil
		end
		if withMail then
			AssertTrue(savedAlts and savedHistory, "the Agio_Mail modules are loaded for the test")
		end
		local sections, current = {}, nil
		local function Item()
			if current then current.items = current.items + 1 end
		end
		local b = {}
		function b.Section(_, _, key)
			current = { key = key, items = 0 }
			sections[#sections + 1] = current
		end
		function b.Note() Item() end
		function b.Toggle() Item() end
		function b.Action() Item() end
		function b.Custom() Item() end
		function b.Seg() Item() end
		function b.Status() Item() end
		function b.Select() Item() end
		local ctx = {
			CT = function(key) return key end, Theme = Agio.Theme, RefreshPage = function() end,
			Confirm = function() end, FitButton = function() end,
		}
		local ok, err = pcall(function()
			local pages = Agio.UI.ConfigPages.Mail.Create(ctx).pages
			pages["mail"](b, nil, {})
		end)
		Agio.MODULES.MailAlts, Agio.MODULES.MailHistory = savedAlts, savedHistory
		if not ok then error(err, 0) end
		return sections
	end

	Test("configuration, Mailbox page: no section is empty, with Agio_Mail and without it", function()
		local function CheckSections(sections, expectedKeys, label)
			AssertEq(#sections, #expectedKeys, label .. ": the number of sections")
			for i = 1, #expectedKeys do
				local s = sections[i]
				AssertEq(s and s.key, expectedKeys[i], label .. ": section " .. i .. " key")
				AssertTrue(s and s.items > 0, label .. ": section " .. expectedKeys[i] .. " has no control under its heading")
			end
		end
		CheckSections(MailboxSections(true), { "cfg_sec_mail_alts", "cfg_sec_mail_ignored", "cfg_sec_mail_saved" }, "with Agio_Mail")
		CheckSections(MailboxSections(false), { "cfg_sec_mail_saved" }, "without Agio_Mail")
	end)

	-- Shared with tests/config_search.lua: the same client stub and the window helpers of this file.
	_G.__configWindowKit = {
		WithClient = WithClient, LoadConfigWindow = LoadConfigWindow, FindFrame = FindFrame, Subtree = Subtree,
		TextsUnder = TextsUnder, IsUnder = IsUnder, RunTimers = RunTimers, CT = CT,
	}
end
