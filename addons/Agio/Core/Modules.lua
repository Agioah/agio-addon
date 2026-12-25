local Agio = _G.Agio or {}
_G.Agio = Agio

-- Module registry: the one place where an installed module declares what it adds to the core's hosts: a configuration
-- page, a minimap action, a /agio subcommand. The hosts render only what is registered, when they draw. A module that is
-- not installed registers nothing, so it leaves no trace in the game. A module that is installed but switched off did
-- not run, so it registers nothing either: the configuration window lists it from the catalog (Modules.Catalog, read from the
-- TOC of each installed addon) with its enable switch only. The addon list itself is read and written through Agio.AddonsAdapter, the only client reader.
--
-- Spec (Agio.Modules.Register), one table per module:
--   key         string, unique module key, for example "farm"
--   addon       string, the addon folder, for example "Agio_Farm"
--   ns          string, the module's Agio.Strings namespace: the texts of its slash entries resolve there
--   configPage  a page table or a list of them: { key, labelKey, descKey?, order?, usesSync?, build? }. The key is the
--               configuration window's page key; labelKey is a key of the configuration window's texts
--               (Agio/UI/Config/ConfigStrings.lua); descKey (optional) is the window's text of the one-line description the
--               page header shows under its title (a page without one shows no description); order sorts the sidebar
--               (default 50); usesSync marks a page that is better with Agio Sync (its SYNC tag; it closes nothing); build(ctx) returns
--               { pages = { [pageKey] = fn(b, page, tracked) } }, the page builders the module owns (one builder per page
--               key: a page is one scrolling column of sections), called by the configuration window with its helpers as
--               ctx. A page without build is built by the window itself.
--   minimap     list of { button = "middle", onClick }: the middle click of the minimap button. The left click opens the Agio
--               menu and the right click the configuration: both belong to the core. The minimap button's tooltip lists only
--               the core's left click line. Without a module that registered the middle click, it does nothing.
--   Entries of the minimap menu (the left click) are not part of this spec: a module adds them with
--   Modules.RegisterMinimapMenuEntry, once it is registered (see that function).
--   slash       list of { name, helpKey, handler, gate? }: a /agio subcommand. helpKey is the text of its help line in ns
--               (it carries its own separator, for example " · /agio farm"); gate() decides whether it is offered now.
--   schema      list of configuration fields the module owns, in the field format of Core/ConfigSchema.lua (build them with
--               Agio.ConfigSchema.Field). Their keys, defaults and bounds join the schema only while the module is registered;
--               a key already declared by the core or by another module refuses the spec.
-- Existing saved values are never deleted by a removed module: a key that is not in the schema is kept as it is.
--
-- A refused spec is logged (warn, module.invalid or module.duplicate) and leaves no part of itself behind.

local Modules = {}
Agio.Modules = Modules

-- The registrations live on Agio, so a reload of this file keeps them (the offline tests load files again).
local state = Agio.moduleRegistry or { specs = {}, byKey = {}, pageKeys = {}, slashNames = {}, menu = {}, menuByKey = {}, menuSeq = 0 }
Agio.moduleRegistry = state

-- The minimap buttons a module may use. The left click (the Agio menu) and the right click (the configuration) are the
-- core's. The middle entry is owned by the first module that registered it: Agio_Farm.
local MINIMAP_BUTTONS = { middle = true }
local DEFAULT_ORDER = 50
local CORE_SLASH = { config = true, welcome = true }

local function NonEmpty(value)
	return type(value) == "string" and value ~= ""
end

local function Refuse(event, reason, spec)
	Agio.Log("warn", "core", event, "Module registration refused", {
		reason = reason,
		key = type(spec) == "table" and tostring(spec.key) or "?",
	})
	return false
end

-- A list of tables, or nil for "none". Returns nil and the field name when the list is not valid.
local function ListOf(value, field)
	if value == nil then
		return {}
	end
	if type(value) ~= "table" then
		return nil, field
	end
	return value
end

-- configPage: one page table or a list of them. Returns the normalized list, or nil and the field name.
local function NormalizePages(spec)
	local raw = spec.configPage
	if raw == nil then
		return {}
	end
	if type(raw) ~= "table" then
		return nil, "configPage"
	end
	local list = raw.key ~= nil and { raw } or raw
	local out = {}
	for _, page in ipairs(list) do
		if type(page) ~= "table" or not NonEmpty(page.key) or not NonEmpty(page.labelKey) then
			return nil, "configPage"
		end
		if page.descKey ~= nil and not NonEmpty(page.descKey) then
			return nil, "configPage.descKey"
		end
		if page.order ~= nil and type(page.order) ~= "number" then
			return nil, "configPage.order"
		end
		if page.usesSync ~= nil and type(page.usesSync) ~= "boolean" then
			return nil, "configPage.usesSync"
		end
		if page.build ~= nil and type(page.build) ~= "function" then
			return nil, "configPage.build"
		end
		out[#out + 1] = {
			key = page.key,
			labelKey = page.labelKey,
			descKey = page.descKey,
			order = page.order or DEFAULT_ORDER,
			usesSync = page.usesSync == true,
			build = page.build,
		}
	end
	return out
end

local function NormalizeMinimap(spec)
	local list, field = ListOf(spec.minimap, "minimap")
	if not list then
		return nil, field
	end
	local out = {}
	for _, entry in ipairs(list) do
		if type(entry) ~= "table" or not MINIMAP_BUTTONS[entry.button] or type(entry.onClick) ~= "function" then
			return nil, "minimap"
		end
		out[#out + 1] = { button = entry.button, onClick = entry.onClick }
	end
	return out
end

local function NormalizeSlash(spec)
	local list, field = ListOf(spec.slash, "slash")
	if not list then
		return nil, field
	end
	local out = {}
	for _, entry in ipairs(list) do
		if type(entry) ~= "table" or not NonEmpty(entry.name) or not NonEmpty(entry.helpKey)
			or type(entry.handler) ~= "function" or (entry.gate ~= nil and type(entry.gate) ~= "function") then
			return nil, "slash"
		end
		local name = entry.name:lower()
		if CORE_SLASH[name] then
			return nil, "slash.name"
		end
		out[#out + 1] = { name = name, helpKey = entry.helpKey, handler = entry.handler, gate = entry.gate }
	end
	return out
end

-- The help line of a subcommand: its text in the module's namespace, resolved in the client language when it is printed.
local function HelpFor(ns, helpKey)
	return function()
		return Agio.Strings.T(ns, helpKey)
	end
end

---@class ModuleSpec
---@field key string
---@field addon string
---@field ns string|nil
---@field pages { key: string, labelKey: string, order: number, usesSync: boolean }[]
---@field minimap { button: string, onClick: fun() }[]
---@field slash { name: string, helpKey: string, handler: fun(arg: string): string|nil, gate: (fun(): boolean)|nil }[]

--- Registers a module. Returns true when it is registered; false when the spec is not valid or repeats a key, a page or a
--- subcommand (each refusal is logged and nothing of the spec is kept).
---@param spec table
---@return boolean registered
function Modules.Register(spec)
	if type(spec) ~= "table" then
		return Refuse("module.invalid", "spec", nil)
	end
	if not NonEmpty(spec.key) or not NonEmpty(spec.addon) then
		return Refuse("module.invalid", "key or addon", spec)
	end
	if spec.ns ~= nil and not NonEmpty(spec.ns) then
		return Refuse("module.invalid", "ns", spec)
	end
	local pages, pageField = NormalizePages(spec)
	if not pages then
		return Refuse("module.invalid", pageField, spec)
	end
	local minimap, minimapField = NormalizeMinimap(spec)
	if not minimap then
		return Refuse("module.invalid", minimapField, spec)
	end
	local slash, slashField = NormalizeSlash(spec)
	if not slash then
		return Refuse("module.invalid", slashField, spec)
	end
	if #slash > 0 and not NonEmpty(spec.ns) then
		return Refuse("module.invalid", "ns is needed for slash texts", spec)
	end
	if spec.schema ~= nil and type(spec.schema) ~= "table" then
		return Refuse("module.invalid", "schema", spec)
	end
	local schemaReason = spec.schema and Agio.ConfigSchema.CheckModuleFields(spec.schema)
	if schemaReason then
		return Refuse("module.invalid", "schema: " .. schemaReason, spec)
	end
	if state.byKey[spec.key] then
		return Refuse("module.duplicate", "key", spec)
	end
	-- A name may not repeat inside the spec either: the registry is only updated after these checks.
	local seenPages, seenSlash = {}, {}
	for _, page in ipairs(pages) do
		if state.pageKeys[page.key] or seenPages[page.key] then
			return Refuse("module.duplicate", "configPage " .. page.key, spec)
		end
		seenPages[page.key] = true
	end
	for _, cmd in ipairs(slash) do
		if state.slashNames[cmd.name] or seenSlash[cmd.name]
			or (Agio.moduleSlashCommands and Agio.moduleSlashCommands[cmd.name]) then
			return Refuse("module.duplicate", "slash " .. cmd.name, spec)
		end
		seenSlash[cmd.name] = true
	end
	if spec.schema and #spec.schema > 0 then
		local schemaAdded = Agio.Config.AddModuleSchema(spec.key, spec.schema)
		if schemaAdded then
			return Refuse("module.invalid", "schema: " .. schemaAdded, spec)
		end
	end

	local entry = { key = spec.key, addon = spec.addon, ns = spec.ns, pages = pages, minimap = minimap, slash = slash }
	state.specs[#state.specs + 1] = entry
	state.byKey[spec.key] = entry
	for _, page in ipairs(pages) do
		state.pageKeys[page.key] = spec.key
	end
	for _, cmd in ipairs(slash) do
		state.slashNames[cmd.name] = spec.key
		Agio.RegisterSlashCommand(cmd.name, cmd.handler, cmd.gate, HelpFor(spec.ns, cmd.helpKey))
	end
	Agio.Log("info", "core", "module.registered", "Module registered", {
		key = spec.key,
		addon = spec.addon,
		pages = #pages,
		minimap = #minimap,
		slash = #slash,
	})
	return true
end

--- The registered modules, in the order they registered (stable for a session): `for _, spec in Modules.Each()`.
---@return fun(specs: ModuleSpec[], i: integer): integer, ModuleSpec iterator
---@return ModuleSpec[] specs
---@return integer start
function Modules.Each()
	return ipairs(state.specs)
end

--- True when a module with this key is registered (its code ran this session).
---@param key string
---@return boolean
function Modules.Has(key)
	return state.byKey[key] ~= nil
end

--- True when the client has the addon folder installed (enabled or not). See Agio.AddonsAdapter.
---@param addon string
---@return boolean
function Modules.Installed(addon)
	local adapter = Agio.AddonsAdapter
	return adapter ~= nil and adapter.IsInstalled(addon) == true
end

--- True when the installed addon folder is enabled for the character. The client's answer when it gives none is true.
---@param addon string
---@return boolean
function Modules.Enabled(addon)
	local adapter = Agio.AddonsAdapter
	return adapter == nil or adapter.IsEnabled(addon) == true
end

--- Enables or disables an addon folder for the character. The change takes effect after a reload.
---@param addon string
---@param enable boolean
function Modules.SetEnabled(addon, enable)
	local adapter = Agio.AddonsAdapter
	if adapter then
		adapter.SetEnabled(addon, enable == true)
	end
end

-- The TOC fields that declare a module (see the catalog below). The key is the module's registry key.
local TOC_MODULE = "X-Agio-Module"
local TOC_ORDER = "X-Agio-Order"
local TOC_USES_SYNC = "X-Agio-UsesSync"

-- The title without the client's colour codes ("|cffDCA77FAgio|r Farm" reads "Agio Farm").
local function PlainTitle(title)
	local text = (tostring(title or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- The module catalog: every installed addon folder whose TOC declares "## X-Agio-Module: <key>", in the order of its
--- "## X-Agio-Order" (50 when it has none). Each entry: { key, addon, order, usesSync, title } (title without colour codes).
--- An installed folder that is switched off is listed as well: it did not run, so it is only the configuration window's
--- entry with its enable switch. A folder that is not installed is not listed. When two folders declare one key, the first
--- one wins and the other is logged. A key is lower-case letters, digits or underscores.
---@return { key: string, addon: string, order: number, usesSync: boolean, title: string }[]
function Modules.Catalog()
	local out = {}
	local adapter = Agio.AddonsAdapter
	if adapter == nil then
		return out
	end
	local started = _G.debugprofilestop and _G.debugprofilestop() or 0
	local owner = {}
	for _, folder in ipairs(adapter.ListInstalled()) do
		local key = adapter.Metadata(folder.name, TOC_MODULE)
		if key ~= nil and not key:match("^[%l%d_]+$") then
			Agio.Log("warn", "core", "catalog.key", "A module key in the TOC is not a lower-case key: skipped", {
				addon = folder.name,
				key = key,
			})
		elseif key ~= nil and owner[key] then
			Agio.Log("warn", "core", "catalog.duplicate", "Two installed addons declare the same module key: the first is kept", {
				key = key,
				kept = owner[key],
				skipped = folder.name,
			})
		elseif key ~= nil then
			owner[key] = folder.name
			out[#out + 1] = {
				key = key,
				addon = folder.name,
				order = tonumber(adapter.Metadata(folder.name, TOC_ORDER)) or DEFAULT_ORDER,
				usesSync = adapter.Metadata(folder.name, TOC_USES_SYNC) == "1",
				title = PlainTitle(folder.title),
			}
		end
	end
	table.sort(out, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.key < b.key
	end)
	local ms = math.floor(((_G.debugprofilestop and _G.debugprofilestop() or 0) - started) + 0.5)
	Agio.Log("debug", "core", "catalog.read", "Module catalog read from the addon TOCs", { modules = #out, ms = ms })
	return out
end

--- The action of the first registered minimap entry of a button, or nil when no module registered one.
---@param button string
---@return (fun())|nil
function Modules.MinimapAction(button)
	for _, spec in ipairs(state.specs) do
		for _, entry in ipairs(spec.minimap) do
			if entry.button == button then
				return entry.onClick
			end
		end
	end
	return nil
end

-- The minimap menu (the left click of the button, UI/MinimapMenu.lua). A module adds one entry, once it is registered, with
-- Modules.RegisterMinimapMenuEntry; a module that is not loaded or not enabled registers none, so it has no entry.
-- Spec (RegisterMinimapMenuEntry), one table:
--   key        string, the key of the registered module that offers the entry
--   ns         string, the Agio.Strings namespace of the entry's texts
--   labelKey   string, the entry's text (in ns)
--   icon       string, a name of Agio.Theme.Icons (drawn by the skin layer)
--   onClick    function, the action of the entry; the menu runs it through Agio.SafeCall
--   order      number, sorts the menu from the lowest (default 50); equal orders keep the registration order
--   tagKey     string|nil, a small green tag after the label (in ns)
--   tag        fun(): { key, tone }|nil, a dynamic tag: key is a text of ns, tone "green" or "warn" (any other value reads as
--              green); nil shows no tag. It wins over tagKey and is read at each open of the menu.
--   hintKey    string|nil, a dim text at the right, always (in ns)
--   hint       fun(): string|nil, a dim text at the right while it returns a key of ns; nil shows none
--   visible    fun(): boolean|nil, the entry is offered only while it returns true (nil: always)

--- Registers an entry of the minimap menu. Returns true when it is registered; false when the spec is not valid, when its
--- module is not registered or when the module has an entry already (each refusal is logged; nothing is kept).
---@param spec table
---@return boolean registered
function Modules.RegisterMinimapMenuEntry(spec)
	if type(spec) ~= "table" then
		return Refuse("menu.invalid", "spec", nil)
	end
	if not NonEmpty(spec.key) or not state.byKey[spec.key] then
		return Refuse("menu.invalid", "key is not a registered module", spec)
	end
	if state.menuByKey[spec.key] then
		return Refuse("menu.duplicate", "key", spec)
	end
	if not NonEmpty(spec.ns) or not NonEmpty(spec.labelKey) or type(spec.onClick) ~= "function" then
		return Refuse("menu.invalid", "ns, labelKey or onClick", spec)
	end
	local icons = Agio.Theme and Agio.Theme.Icons
	if not NonEmpty(spec.icon) or not (icons and icons.Get(spec.icon)) then
		return Refuse("menu.invalid", "icon", spec)
	end
	if (spec.order ~= nil and type(spec.order) ~= "number")
		or (spec.tagKey ~= nil and not NonEmpty(spec.tagKey))
		or (spec.tag ~= nil and type(spec.tag) ~= "function")
		or (spec.hintKey ~= nil and not NonEmpty(spec.hintKey))
		or (spec.hint ~= nil and type(spec.hint) ~= "function")
		or (spec.visible ~= nil and type(spec.visible) ~= "function") then
		return Refuse("menu.invalid", "order, tagKey, tag, hintKey, hint or visible", spec)
	end
	state.menuSeq = state.menuSeq + 1
	local entry = {
		key = spec.key,
		ns = spec.ns,
		labelKey = spec.labelKey,
		icon = spec.icon,
		onClick = spec.onClick,
		order = spec.order or DEFAULT_ORDER,
		seq = state.menuSeq,
		tagKey = spec.tagKey,
		tag = spec.tag,
		hintKey = spec.hintKey,
		hint = spec.hint,
		visible = spec.visible,
	}
	state.menu[#state.menu + 1] = entry
	state.menuByKey[spec.key] = entry
	Agio.Log("info", "core", "menu.registered", "Minimap menu entry registered", { key = spec.key, order = entry.order })
	return true
end

-- An entry is offered when its visible function (when it has one) returns true. A visible function that fails hides
-- the entry; Agio.SafeCall logs the error.
local function MenuEntryOffered(entry)
	if entry.visible == nil then
		return true
	end
	local ok, shown = Agio.SafeCall("core", "menu.visible." .. entry.key, entry.visible)
	return ok and shown == true
end

-- The dim text of an entry now: its fixed hint, else the key its hint function returns (nil when it returns none).
local function MenuHint(entry)
	if entry.hintKey then
		return Agio.Strings.T(entry.ns, entry.hintKey)
	end
	if entry.hint then
		local ok, key = Agio.SafeCall("core", "menu.hint." .. entry.key, entry.hint)
		if ok and NonEmpty(key) then
			return Agio.Strings.T(entry.ns, key)
		end
	end
	return nil
end

--- The tag of an entry now: { text, role } with role "good" (green) or "warn", or nil. A dynamic tag (spec.tag) is read
--- through Agio.SafeCall; a tag that fails or returns nothing shows none.
local function MenuTag(entry)
	if entry.tag then
		local ok, t = Agio.SafeCall("core", "menu.tag." .. entry.key, entry.tag)
		if ok and type(t) == "table" and NonEmpty(t.key) then
			return Agio.Strings.T(entry.ns, t.key), (t.tone == "warn") and "warn" or "good"
		end
		return nil, nil
	end
	if entry.tagKey then
		return Agio.Strings.T(entry.ns, entry.tagKey), "good"
	end
	return nil, nil
end

--- The minimap menu entries offered now, sorted by order (then by registration): { key, label, hint, tag, tagRole, icon, onClick }.
--- The texts are in the client language now; hint and tag are nil when the entry has none.
---@return { key: string, label: string, hint: string|nil, tag: string|nil, tagRole: string|nil, icon: string, onClick: fun() }[]
function Modules.MinimapMenuEntries()
	local offered = {}
	for _, entry in ipairs(state.menu) do
		if MenuEntryOffered(entry) then
			offered[#offered + 1] = entry
		end
	end
	table.sort(offered, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.seq < b.seq
	end)
	local out = {}
	for _, entry in ipairs(offered) do
		local tag, tagRole = MenuTag(entry)
		out[#out + 1] = {
			key = entry.key,
			label = Agio.Strings.T(entry.ns, entry.labelKey),
			hint = MenuHint(entry),
			tag = tag,
			tagRole = tagRole,
			icon = entry.icon,
			onClick = entry.onClick,
		}
	end
	return out
end

-- Replaces the contents of a table in place (the subcommand tables are held by Core/Init.lua as upvalues).
local function ReplaceContents(target, source)
	for k in pairs(target) do
		target[k] = nil
	end
	for k, v in pairs(source or {}) do
		target[k] = v
	end
end

local function CopyOf(source)
	local out = {}
	for k, v in pairs(source or {}) do
		out[k] = v
	end
	return out
end

--- Offline tests: takes every registration away (the registry and the /agio subcommands) and returns it, so a test can
--- run as a core-only client. RestoreForTests gives the registrations back. Nothing else calls these.
---@return table snapshot
function Modules.SnapshotForTests()
	local snap = {
		specs = CopyOf(state.specs),
		byKey = CopyOf(state.byKey),
		pageKeys = CopyOf(state.pageKeys),
		slashNames = CopyOf(state.slashNames),
		menu = CopyOf(state.menu),
		menuByKey = CopyOf(state.menuByKey),
		menuSeq = state.menuSeq,
		commands = CopyOf(Agio.moduleSlashCommands),
		gates = CopyOf(Agio.moduleSlashGates),
		help = CopyOf(Agio.moduleSlashHelp),
		config = Agio.Config.TakeModuleSchemasForTests(),
	}
	ReplaceContents(state.specs, nil)
	ReplaceContents(state.byKey, nil)
	ReplaceContents(state.pageKeys, nil)
	ReplaceContents(state.slashNames, nil)
	ReplaceContents(state.menu, nil)
	ReplaceContents(state.menuByKey, nil)
	ReplaceContents(Agio.moduleSlashCommands, nil)
	ReplaceContents(Agio.moduleSlashGates, nil)
	ReplaceContents(Agio.moduleSlashHelp, nil)
	return snap
end

--- Offline tests: gives back the registrations taken by SnapshotForTests.
---@param snap table
function Modules.RestoreForTests(snap)
	ReplaceContents(state.specs, snap.specs)
	ReplaceContents(state.byKey, snap.byKey)
	ReplaceContents(state.pageKeys, snap.pageKeys)
	ReplaceContents(state.slashNames, snap.slashNames)
	ReplaceContents(state.menu, snap.menu)
	ReplaceContents(state.menuByKey, snap.menuByKey)
	state.menuSeq = snap.menuSeq
	ReplaceContents(Agio.moduleSlashCommands, snap.commands)
	ReplaceContents(Agio.moduleSlashGates, snap.gates)
	ReplaceContents(Agio.moduleSlashHelp, snap.help)
	Agio.Config.RestoreModuleSchemasForTests(snap.config)
end

-- ---------------------------------------------------------------------------
-- Reload requests: the one place where Agio asks the client to reload the interface (Agio.RequestReload).
-- ---------------------------------------------------------------------------

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("core", {
		reload_refused = {
			es = "WoW no permitió recargar. Escribe /reload en el chat.",
			en = "WoW did not allow the reload. Type /reload in the chat.",
		},
	})
end

-- The open request: its reason and a token that a timer checks before it closes the request. The table lives on Agio, so a
-- reload of this file keeps it.
local reloadState = Agio.reloadState or { reason = nil, token = 0 }
Agio.reloadState = reloadState

-- A request stays open this long for the client's refusal, which comes during the call or just after it.
local REFUSAL_WINDOW_SEC = 1
local REFUSAL_EVENTS = { "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }

--- A text of the client, or nil for a secret value (the client may give one) or a value that is not a string.
local function PlainString(value)
	if type(_G.issecretvalue) == "function" and _G.issecretvalue(value) == true then
		return nil
	end
	if type(value) == "string" then
		return value
	end
	return nil
end

--- True when a client refusal of an addon call is a refused reload of Agio: the addon is Agio and the function name contains
--- "Reload". The Auction House listener uses it to leave a reload refusal out of its purchase log.
---@param addonName any the addon of the refused call, as the client gives it
---@param funcName any the function of the refused call
---@return boolean
function Agio.IsReloadRefusal(addonName, funcName)
	local addon = PlainString(addonName)
	local func = PlainString(funcName)
	return addon == "Agio" and func ~= nil and string.find(func, "Reload", 1, true) ~= nil
end

--- Runs the work of a request through SafeCall (a failure is logged there and the request goes on).
local function RunWork(work)
	if type(work) == "function" then
		Agio.SafeCall("core", "reload.work", work)
	end
end

--- Closes the request after the refusal window, unless a newer request has replaced it. Without a timer the request closes now.
local function CloseWindowLater(token)
	if type(_G.C_Timer) ~= "table" or type(_G.C_Timer.After) ~= "function" then
		reloadState.reason = nil
		return
	end
	_G.C_Timer.After(REFUSAL_WINDOW_SEC, function()
		if reloadState.token == token then
			reloadState.reason = nil
		end
	end)
end

--- The client's refusal of a reload while a request is open: one warning and one toast for the request, then it is closed.
--- Other refusals, of other addons or functions, and refusals with no request open are not this listener's.
local function OnReloadRefused(_, addonName, funcName)
	if reloadState.reason == nil or not Agio.IsReloadRefusal(addonName, funcName) then
		return
	end
	local reason = reloadState.reason
	reloadState.reason = nil
	Agio.Log("warn", "core", "reload.refused", "WoW did not allow the reload", {
		reason = reason,
		func = PlainString(funcName),
	})
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(Agio.Strings.T("core", "reload_refused"), "warn")
	end
end

if not Agio.reloadListenersAttached and Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	Agio.reloadListenersAttached = true
	for _, eventName in ipairs(REFUSAL_EVENTS) do
		Agio.Events.RegisterWoWEvent(eventName, OnReloadRefused)
	end
end

--- Asks the client to reload the interface. The one reload of Agio: the welcome's last step, the configuration's Reload UI
--- button and the development key call it. ReloadUI is called first, before any other code of the request (no log and no
--- protected call before it). The client reloads only when the click's code has ended, so `work` (optional) still runs
--- after the request and its writes are saved; a caller that writes asks first and writes as the work. A refusal of the
--- client is reported by the core listener. When ReloadUI is missing, `work` runs and false is returned: the caller shows its
--- own notice.
---@param reason string why the reload is asked (the reason of the log)
---@param work function|nil what the player's click still has to do, run through Agio.SafeCall after the request
---@return boolean requested false when the client has no ReloadUI
function Agio.RequestReload(reason, work)
	if type(_G.ReloadUI) ~= "function" then
		RunWork(work)
		Agio.Log("warn", "core", "reload.unavailable", "ReloadUI is not available: the reload was not asked", { reason = reason })
		return false
	end
	reloadState.token = reloadState.token + 1
	local token = reloadState.token
	reloadState.reason = reason
	_G.ReloadUI()
	CloseWindowLater(token)
	RunWork(work)
	Agio.Log("info", "core", "reload.requested", "Reload asked", { reason = reason })
	return true
end

return Modules
