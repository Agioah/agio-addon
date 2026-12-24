local Agio = _G.Agio or {}
_G.Agio = Agio

-- Entry points of the configuration window that use only Blizzard and game APIs. The window has exactly three entry points:
--   1. Options > AddOns > Agio: a page with one centred button, "Open configuration" (this file).
--   2. /agio config (Agio/Core/Init.lua).
--   3. Right click on AgioMinimapButton (its left click opens the Agio menu).
-- The game menu (ESC) is not hooked and holds no Agio entry. All entry points open the window
-- through Agio.UI.OpenConfig.

local Entries = {}
Agio.UI.ConfigEntries = Entries

local PANEL_W, PANEL_H = 200, 30

local settingsRegistered = false

local function Notify(text)
	Agio.Kit.Notify(text, "warn", 3.0)
end

local function InCombat()
	return _G.InCombatLockdown and _G.InCombatLockdown() or false
end

local function ClockMs()
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

-- ---------------------------------------------------------------------------
-- Options > AddOns page
-- ---------------------------------------------------------------------------

local function OnSettingsButtonClick()
	if InCombat() then
		Notify(Agio.UI.ConfigText("cfg_entry_combat"))
		Agio.Log("warn", "config", "entry.settings.combat", "Configuration refused in combat", { source = "settings" })
		return
	end
	local panel = _G.SettingsPanel
	if panel and panel.IsShown and panel:IsShown() and _G.HideUIPanel then
		_G.HideUIPanel(panel)
	end
	-- Deferred one frame so the settings panel is fully closed before the window opens (avoids taint).
	C_Timer.After(0, function()
		Agio.SafeCall("config", "entry.settings.open", Agio.UI.OpenConfig, "settings")
	end)
end

local function RegisterSettingsPanel()
	if settingsRegistered then
		return true
	end
	---@class AgioSettingsPanel: Frame
	---@field name string the addon name the Options list shows
	local panel = CreateFrame("Frame")
	panel.name = "Agio"

	local btn = Agio.Theme.Button.Create(panel, {
		text = Agio.UI.ConfigText("cfg_entry_open"),
		width = PANEL_W,
		height = PANEL_H,
		onClick = function()
			Agio.SafeCall("config", "entry.settings.click", OnSettingsButtonClick)
		end,
	})
	btn:SetPoint("CENTER")

	if _G.Settings and _G.Settings.RegisterCanvasLayoutCategory and _G.Settings.RegisterAddOnCategory then
		local category = _G.Settings.RegisterCanvasLayoutCategory(panel, "Agio")
		_G.Settings.RegisterAddOnCategory(category)
	elseif type(_G.InterfaceOptions_AddCategory) == "function" then
		_G.InterfaceOptions_AddCategory(panel)
	else
		Agio.Log("error", "config", "entry.settings.api", "No Settings API to register the Agio page")
		return false
	end
	settingsRegistered = true
	Agio.Log("info", "config", "entry.settings.registered", "Agio page registered in Options > AddOns")
	return true
end

-- ---------------------------------------------------------------------------
-- Login
-- ---------------------------------------------------------------------------

-- Installs the Options > AddOns page once per session. A second PLAYER_LOGIN does nothing.
function Entries.OnLogin()
	local started = ClockMs()
	Agio.Log("info", "config", "entry.login.start", "Installing configuration entry points")
	local settingsOk = RegisterSettingsPanel()
	local durationMs = ClockMs() - started
	Agio.Log("info", "config", "entry.login.end", "Configuration entry points installed",
		{ settings = settingsOk }, durationMs)
	return settingsOk
end

if _G.CreateFrame then
	local boot = CreateFrame("Frame")
	boot:RegisterEvent("PLAYER_LOGIN")
	boot:SetScript("OnEvent", function()
		Agio.SafeCall("config", "entry.login", Entries.OnLogin)
	end)
end
