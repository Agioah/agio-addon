---@class AgioNS
local Agio = _G.Agio or {}
_G.Agio = Agio

-- Suite version, Major.Minor.Fix (see docs/spec/05). The single source: the six .toc files repeat it and a test
-- keeps them equal. It is shown only in the configuration window.
Agio.VERSION = "0.18.0-beta2"
Agio.MODULES = Agio.MODULES or {}
Agio.UI = Agio.UI or {}

local readyCallbacks = {}
local isReady = false

---@param fn fun()
function Agio.OnReady(fn)
	if type(fn) ~= "function" then
		return
	end
	if isReady then
		Agio.SafeCall("core", "onready.immediate", fn)
		return
	end
	readyCallbacks[#readyCallbacks + 1] = fn
end

local function DispatchReady()
	if isReady then
		return
	end
	isReady = true
	for i = 1, #readyCallbacks do
		Agio.SafeCall("core", "onready.run", readyCallbacks[i])
	end
	readyCallbacks = {}
end

local function PrintChat(msg)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cffDCA77FAgio:|r " .. tostring(msg))
	else
		print("Agio: " .. tostring(msg))
	end
end
Agio.Print = PrintChat

-- The slash output texts (es and en). Strings.lua loads before this file, so the namespace exists here.
-- The base list is the core's own: config. Every other subcommand is added by the module that owns it (Agio.Modules, see
-- Core/Modules.lua) and listed after it only while its gate is open.
if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("slash", {
		help = {
			es = "Comandos: /agio config (configuración) · /agio welcome (bienvenida)",
			en = "Commands: /agio config (settings) · /agio welcome (welcome)",
		},
		-- The help line of a subcommand that registered none (Agio.Modules gives every one its own line).
		help_gated = { es = " · /agio %s", en = " · /agio %s" },
		config_missing = { es = "El módulo de configuración no está cargado.", en = "The configuration module is not loaded." },
		welcome_missing = { es = "La bienvenida no está cargada.", en = "The welcome is not loaded." },
	})
end

-- Development tools: a LoadOnDemand addon whose TOC declares "## X-Agio-DevTool: <key>" is a dev tool, and the core names none
-- of them. In a development build only, after login, every installed dev tool whose window layout says open
-- (windowLayout.<key>.open, saved by the tool itself) is loaded; the tool opens its own window when it loads. So is the tool
-- named by a request (Agio.DEV_REQUEST = { tool, id, code? }), which the offline viewer writes in the deployed DevMode.lua. A
-- player build never loads one.
Agio.DevTools = Agio.DevTools or {}
local DEV_TOOL_FIELD = "X-Agio-DevTool"
local DEV_TOOL_MENU_FIELD = "X-Agio-DevTool-Menu"
Agio.DevTools.openers = Agio.DevTools.openers or {}

--- Registers the action a dev tool runs when its minimap menu entry is chosen. Development builds only.
---@param key string the X-Agio-DevTool key of the tool
---@param opener fun()
---@return boolean registered
function Agio.DevTools.Register(key, opener)
	if type(key) ~= "string" or key == "" or type(opener) ~= "function" then
		return false
	end
	Agio.DevTools.openers[key] = opener
	return true
end

--- The dev tools offered in the minimap menu, in installation order. Only a development build offers any.
---@return { key: string, label: string, addon: string }[]
function Agio.DevTools.MenuEntries()
	local out = {}
	if Agio.DEV_MODE ~= true or not Agio.AddonsAdapter then
		return out
	end
	for _, folder in ipairs(Agio.AddonsAdapter.ListInstalled()) do
		local key = Agio.AddonsAdapter.Metadata(folder.name, DEV_TOOL_FIELD)
		local label = Agio.AddonsAdapter.Metadata(folder.name, DEV_TOOL_MENU_FIELD)
		if type(key) == "string" and key ~= "" and type(label) == "string" and label ~= "" then
			out[#out + 1] = { key = key, label = label, addon = folder.name }
		end
	end
	return out
end

--- Loads the dev tool (when needed) and opens it. Development builds only: a player build never loads a dev tool.
---@param key string the X-Agio-DevTool key of the tool
---@return boolean opened
function Agio.DevTools.Open(key)
	if Agio.DEV_MODE ~= true or type(key) ~= "string" then
		return false
	end
	local opener = Agio.DevTools.openers[key]
	if not opener and Agio.AddonsAdapter then
		for _, tool in ipairs(Agio.DevTools.MenuEntries()) do
			if tool.key == key then
				if Agio.AddonsAdapter.Load(tool.addon) then
					opener = Agio.DevTools.openers[key]
				end
				break
			end
		end
	end
	if type(opener) == "function" then
		opener()
		return true
	end
	Agio.Log("warn", "core", "devtool.open_unavailable", "Development tool has no opener", { key = key })
	return false
end

--- The request the offline viewer left for a dev tool in the deployed DevMode.lua, or nil. Development builds only.
---@param key string the X-Agio-DevTool key of the tool
---@return table|nil request { tool, id, code? }
function Agio.DevTools.Request(key)
	-- The field exists only while a request is pending.
	local request = rawget(Agio, "DEV_REQUEST")
	if Agio.DEV_MODE == true and type(request) == "table" and request.tool == key and type(request.id) == "number" then
		return request
	end
	return nil
end

--- Loads each installed dev tool whose layout says it was open, or that has a request. Development builds only. Returns the folder names it loaded.
---@return string[]
function Agio.DevTools.ReopenAfterLogin()
	local opened = {}
	if Agio.DEV_MODE ~= true then
		Agio.Log("debug", "core", "devtool.skip", "Development tools are not loaded in a player build")
		return opened
	end
	if not (Agio.Config and Agio.Config.GetLayout) or not Agio.AddonsAdapter then
		Agio.Log("warn", "core", "devtool.unavailable", "Development tools cannot be read: the configuration or the addon list is missing")
		return opened
	end
	for _, folder in ipairs(Agio.AddonsAdapter.ListInstalled()) do
		local key = Agio.AddonsAdapter.Metadata(folder.name, DEV_TOOL_FIELD)
		if key ~= nil then
			local st = Agio.Config.GetLayout(key)
			local requested = Agio.DevTools.Request(key) ~= nil
			if requested or (type(st) == "table" and st.open == true) then
				Agio.Log("info", "core", "devtool.reopen", "Development tool was open or requested: loading it", {
					key = key,
					addon = folder.name,
					requested = requested,
				})
				if Agio.AddonsAdapter.Load(folder.name) then
					opened[#opened + 1] = folder.name
				end
			end
		end
	end
	return opened
end

--- Development builds only: ALT-CTRL-SHIFT-F11 reloads the interface (the client knows a combination only with its
--- modifiers in that order). The offline viewer presses it to run its review (the private QA viewer, game_window.rs:
--- keep both in step). A dev tool that is busy sets Agio.DevTools.HoldReload, a
--- function that answers true while a reload would break its work. The client refuses a binding in combat: it is set after it.
---@return boolean bound
function Agio.DevTools.BindReload()
	if Agio.DEV_MODE ~= true or type(_G.SetOverrideBindingClick) ~= "function" then
		return false
	end
	local button = CreateFrame("Button", "AgioDevReloadButton", _G.UIParent)
	-- The client clicks a bound button at the press or at the release, by a preference of the player.
	button:RegisterForClicks("AnyDown", "AnyUp")
	button:SetScript("OnClick", function()
		local hold = Agio.DevTools.HoldReload
		if type(hold) == "function" and hold() == true then
			Agio.Log("debug", "core", "devtool.reload_held", "Reload ignored: a development tool is busy")
			return
		end
		Agio.Log("info", "core", "devtool.reload", "Reload asked by the development key")
		_G.ReloadUI()
	end)
	local function Bind()
		_G.SetOverrideBindingClick(button, true, "ALT-CTRL-SHIFT-F11", "AgioDevReloadButton")
	end
	if _G.InCombatLockdown and _G.InCombatLockdown() then
		button:RegisterEvent("PLAYER_REGEN_ENABLED")
		button:SetScript("OnEvent", function(self)
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			Bind()
		end)
		return false
	end
	Bind()
	return true
end

-- Subcommands that a module adds to /agio (for example /agio loot start). The core commands are handled first, so a module
-- can never replace one. The handler receives the lower-case text after the subcommand name and returns the text to
-- print (or nothing).
-- Kept on Agio, so a module that registered before this file was loaded again (the offline tests reload it) still has its
-- subcommand.
Agio.moduleSlashCommands = Agio.moduleSlashCommands or {}
local moduleSubcommands = Agio.moduleSlashCommands
-- The gates of the subcommands that exist only under a condition (name -> function returning true while it is open).
Agio.moduleSlashGates = Agio.moduleSlashGates or {}
local moduleGates = Agio.moduleSlashGates
-- The help line of each subcommand (name -> function returning its text, separator included); see Core/Modules.lua.
Agio.moduleSlashHelp = Agio.moduleSlashHelp or {}
local moduleHelp = Agio.moduleSlashHelp

---@param name string
---@param handler fun(arg: string): string|nil
---@param gate (fun(): boolean)|nil  when given, the subcommand is offered (listed in the help, answered) only while it returns true
---@param help (fun(): string)|nil  the subcommand's help line, read when the help is printed
---@return boolean registered
function Agio.RegisterSlashCommand(name, handler, gate, help)
	if type(name) ~= "string" or name == "" or type(handler) ~= "function" then
		Agio.Log("warn", "core", "slash.register.invalid", "Slash subcommand needs a name and a handler", {
			subcommand = tostring(name),
		})
		return false
	end
	moduleSubcommands[name:lower()] = handler
	moduleGates[name:lower()] = type(gate) == "function" and gate or nil
	moduleHelp[name:lower()] = type(help) == "function" and help or nil
	return true
end

-- True when the subcommand is offered now: a subcommand without a gate always is.
local function SubcommandOpen(name)
	local gate = moduleGates[name]
	return gate == nil or gate() == true
end

-- The help line: the base list, then each subcommand that is open now, in name order.
local function HelpText()
	local text = Agio.Strings.T("slash", "help")
	local names = {}
	for name in pairs(moduleSubcommands) do
		names[#names + 1] = name
	end
	table.sort(names)
	for i = 1, #names do
		if SubcommandOpen(names[i]) then
			local help = moduleHelp[names[i]]
			text = text .. (help and help() or Agio.Strings.T("slash", "help_gated", names[i]))
		end
	end
	return text
end

local function HandleSlash(raw)
	local input = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, arg = input:match("^(%S+)%s*(.*)$")
	cmd = cmd and cmd:lower() or ""
	arg = arg and arg:lower() or ""

	-- `/agio config` opens the configuration window, the only place where preferences are edited.
	if cmd == "config" then
		if Agio.UI.OpenConfig then
			Agio.UI.OpenConfig("slash")
		else
			PrintChat(Agio.Strings.T("slash", "config_missing"))
		end
		return
	end

	-- `/agio welcome` reopens the first-run welcome (UI/Welcome.lua), whatever the saved flag says.
	if cmd == "welcome" then
		if Agio.Welcome then
			Agio.Welcome.Open("command")
		else
			PrintChat(Agio.Strings.T("slash", "welcome_missing"))
		end
		return
	end

	local subcommand = moduleSubcommands[cmd]
	if subcommand and not SubcommandOpen(cmd) then
		-- A gated subcommand that is closed now is refused as an unknown one (logged, the help is printed).
		Agio.Log("info", "core", "slash.closed", "Slash subcommand refused: its condition is not met", { subcommand = cmd })
		subcommand = nil
	end
	if subcommand then
		-- The module returns its text; this handler prints it (chat output stays in this file).
		local ok, text = Agio.SafeCall("core", "module_slash", subcommand, arg)
		if ok and type(text) == "string" and text ~= "" then
			PrintChat(text)
		end
		return
	end

	-- A bare `/agio` and any unknown subcommand print the help text.
	PrintChat(HelpText())
end

-- The slash entry point, also called by the offline tests (they have no client frame to type into).
Agio.HandleSlashCommand = HandleSlash

if _G.CreateFrame then
	local boot = CreateFrame("Frame", "AgioBoot")
	boot:RegisterEvent("ADDON_LOADED")
	boot:RegisterEvent("PLAYER_LOGIN")
	boot:SetScript("OnEvent", function(_, event, arg1)
		if event == "ADDON_LOADED" and arg1 == "Agio" then
			Agio.Config.Init()
			Agio.SafeCall("theme", "skins.load", Agio.Theme.Skins.Load)
			Agio.FlushLog()
			Agio.Log("info", "core", "addon.loaded", "Agio initialized", { version = Agio.VERSION })
			if SlashCmdList then
				SLASH_AGIO1 = "/agio"
				SLASH_AGIO2 = "/ag"
				SlashCmdList.AGIO = HandleSlash
			end
			return
		end
		if event == "PLAYER_LOGIN" then
			DispatchReady()
			Agio.SafeCall("core", "devtool.reopen", Agio.DevTools.ReopenAfterLogin)
			Agio.SafeCall("core", "devtool.bind_reload", Agio.DevTools.BindReload)
		end
	end)
end
