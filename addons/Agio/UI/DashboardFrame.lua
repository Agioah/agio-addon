local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The Dashboard window is the accounting window (Contabilidad) on the shell engine (Theme.Window.Create). Its sections are
-- the tabs the modules register (Dashboard.RegisterTab): the accounting tabs come from Agio_Accounting, the Farm tab from
-- Agio_Farm. The window owns the period (1D, 7D, 30D, 90D) and the character filter that the tabs share: the period is
-- the minimal picker in the subtitle, the character is the minimal picker at the right of the header. A tab may have an
-- aside (the item detail of Movimientos and Objetos); the window hides it on the other sections. A window with no tab
-- registered has nothing to open, so nothing opens it.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("dashboard", {
		dash_window_title = { es = "Contabilidad", en = "Accounting" },
		dash_status_updated = { es = "Datos al día · %s", en = "Data up to date · %s" },
		dash_period_header = { es = "Periodo", en = "Period" },
		dash_period_tip = { es = "Cambiar el periodo", en = "Change the period" },
		dash_character_header = { es = "Personaje", en = "Character" },
		dash_character_all = { es = "Todos los personajes", en = "All characters" },
		dash_character_tip = { es = "Filtrar por personaje", en = "Filter by character" },
		range_1d = { es = "Últimas 24 h", en = "Last 24 h" },
		range_7d = { es = "Últimos 7 días", en = "Last 7 days" },
		range_30d = { es = "Últimos 30 días", en = "Last 30 days" },
		range_90d = { es = "Últimos 90 días", en = "Last 90 days" },
		group_accounting = { es = "Contabilidad", en = "Accounting" },
		group_modules = { es = "Módulos", en = "Modules" },
	})
end

local function DashboardText(key, ...)
	return (Agio.Strings and Agio.Strings.T) and Agio.Strings.T("dashboard", key, ...) or key
end

local Dashboard = {}
Agio.UI.DashboardFrame = Dashboard

-- The periods of the window, in the order of the picker. The keys are the Dashboard's range keys (the tabs read them).
local PERIODS = { "1D", "7D", "30D", "90D" }
local DEFAULT_PERIOD = "7D"
local ALL_CHARACTERS = "all"
local SIZE_KEY = "dashboard"
local NAV_LEFT = { side = 196, rail = 72 } -- the left room of the shell's navigation, by mode
local GROUP_OF = { farm = "modules" }
local TAB_ICONS = { summary = "chart", moves = "list", items = "tag", farm = "leaf" }
local DEFAULT_ICON = "dot"

local mainFrame = nil
local DEFAULT_TAB_ORDER = 50
-- The functions Dashboard.OnHide registered; the window runs them each time it hides.
local hideHooks = {}
-- The characters the filter offers: a function returning { { key, name }, ... } (Dashboard.RegisterCharacters).
local characterSource = nil

-- The registry of the tabs lives on Agio, so a reload of this file keeps the tabs the modules registered. `list` is sorted
-- by order, then by registration.
local tabState = Agio.dashboardTabs or { list = {}, seq = 0 }
Agio.dashboardTabs = tabState

local function SortTabs()
	table.sort(tabState.list, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.seq < b.seq
	end)
end

--- Adds a tab (a section of the window). A key that is already registered is replaced. A tab registered after the window
--- was first built is not shown until the next session: the sections are fixed when the window is built.
--- `order` sorts the sections (default 50; the accounting tabs are 10, 20 and 30).
---@param def table { key: string, label: fun(): string, build: fun(host: Frame, ctx: table): table, order: number|nil, aside: boolean|nil, short: (fun(): string)|nil, rail: (fun(): string)|nil }
---@return boolean ok false when the definition is not valid
function Dashboard.RegisterTab(def)
	if type(def) ~= "table" or type(def.key) ~= "string" or type(def.label) ~= "function" or type(def.build) ~= "function"
		or (def.order ~= nil and type(def.order) ~= "number") then
		Agio.Log("warn", "dashboard", "dashboard.tab.rejected", "Dashboard tab not added: its definition is not valid", {
			key = type(def) == "table" and tostring(def.key) or nil,
		})
		return false
	end
	local entry = { key = def.key, label = def.label, build = def.build, order = def.order or DEFAULT_TAB_ORDER, aside = def.aside == true,
		short = def.short, rail = def.rail }
	local list = tabState.list
	for i = 1, #list do
		if list[i].key == def.key then
			entry.seq = list[i].seq
			list[i] = entry
			SortTabs()
			return true
		end
	end
	tabState.seq = tabState.seq + 1
	entry.seq = tabState.seq
	list[#list + 1] = entry
	SortTabs()
	return true
end

--- Registers the source of the character filter: a function returning the characters of the data as { { key, name }, ... }.
---@param fn fun(): table[]
function Dashboard.RegisterCharacters(fn)
	if type(fn) == "function" then
		characterSource = fn
	end
end

--- Registers a function that runs each time the window hides (a module releases the data it cached for the window). It runs
--- under SafeCall: an error is logged and the other hooks still run.
---@param fn fun()
function Dashboard.OnHide(fn)
	if type(fn) == "function" then
		hideHooks[#hideHooks + 1] = fn
	end
end

--- The keys of the tabs of the window in order.
---@return string[]
function Dashboard.TabKeys()
	local keys = {}
	for i = 1, #tabState.list do
		keys[i] = tabState.list[i].key
	end
	return keys
end

local function PeriodItems()
	local items = {}
	for i = 1, #PERIODS do
		items[i] = { id = PERIODS[i], label = DashboardText("range_" .. PERIODS[i]:lower()) }
	end
	return items
end

local function CharacterItems()
	local items = { { id = ALL_CHARACTERS, label = DashboardText("dash_character_all") } }
	local list = characterSource and characterSource() or {}
	for i = 1, #list do
		items[#items + 1] = { id = list[i].key, label = list[i].name }
	end
	return items
end

local function BuildFrame()
	if mainFrame or not _G.CreateFrame then
		return mainFrame
	end
	local Theme = Agio.Theme
	local period = DEFAULT_PERIOD
	local character = ALL_CHARACTERS
	local asideBody = nil
	local tabs = {}
	local byKey = {}
	local activeKey = nil
	local periodPicker, characterPicker, characterSig = nil, nil, nil
	local RefreshActive -- declared here: the pickers and the tabs refresh the section on screen

	for i = 1, #tabState.list do
		local entry = tabState.list[i]
		tabs[#tabs + 1] = entry
		byKey[entry.key] = entry
	end
	if #tabs == 0 then
		return nil
	end

	local sections = {}
	for i = 1, #tabs do
		local entry = tabs[i]
		sections[i] = {
			id = entry.key,
			label = entry.label,
			short = entry.short or entry.label,
			rail = entry.rail or entry.short or entry.label,
			icon = TAB_ICONS[entry.key] or DEFAULT_ICON,
			aside = entry.aside == true, -- the shell hides the aside on the sections without one
			group = DashboardText(GROUP_OF[entry.key] == "modules" and "group_modules" or "group_accounting"),
			count = function()
				local view = entry.view
				return view and view.Count and view.Count() or nil
			end,
		}
	end

	local f

	local function Relayout()
		if f then
			f:RelayoutShell()
		end
	end

	-- The subtitle: the period picker, then the count of the section's view. The subtitle is a function, so a change of
	-- language runs the view's text again (a concatenated text would keep the language it was written in).
	local function SubtitleOf(entry)
		return function()
			local view = entry.view
			local text = view and view.Subtitle and view.Subtitle() or nil
			return text and (" · " .. text) or ""
		end
	end

	local function UpdateHeader(entry)
		f:SetHeader(function() return entry.label() end, SubtitleOf(entry))
	end

	local function RefreshCharacterPicker()
		local items = CharacterItems()
		local parts = {}
		for i = 1, #items do
			parts[#parts + 1] = items[i].id
		end
		local sig = table.concat(parts, "|")
		if sig == characterSig and characterPicker then
			characterPicker:SetValue(character)
			return
		end
		characterSig = sig
		if characterPicker then
			characterPicker:Hide()
		end
		-- The character filter is a select (the prototype's bordered dropdown, at least 190 wide), at the right of the header.
		characterPicker = Theme.Choice.CreateSelect(f.head, items, character, function(id)
			character = id
			RefreshActive()
		end, { header = DashboardText("dash_character_header"), tooltip = DashboardText("dash_character_tip"), minWidth = 190 })
		f.characterPicker = characterPicker -- the guided tour lights the filter
		-- The shell keeps the head on the bottom line of the heading (the prototype's .hd: flex-end).
		f.head:SetHeight(characterPicker:GetHeight())
		characterPicker:SetPoint("RIGHT", f.head, "RIGHT", 0, 0)
	end

	-- Refreshes the section on screen: its view reads the period and the character, then the header and the status follow.
	RefreshActive = function()
		local entry = activeKey and byKey[activeKey]
		if not entry or not entry.view then
			return
		end
		RefreshCharacterPicker()
		if periodPicker then
			periodPicker:SetValue(period)
		end
		entry.view.Refresh()
		UpdateHeader(entry)
		f:SetStatus(DashboardText("dash_status_updated", Agio.LocalTime.TimeText(Agio.Client.Time())))
	end

	local function ShowSection(key)
		activeKey = key
		local entry = byKey[key]
		for i = 1, #tabs do
			local t = tabs[i]
			if t.host then
				t.host:SetShown(t.key == key)
			end
			if t.asideHost then
				t.asideHost:SetShown(t.key == key and t.aside)
			end
		end
		if entry and entry.view then
			RefreshActive()
		end
	end

	f = Theme.Window.Create({
		key = SIZE_KEY,
		name = "AgioDashboardFrame",
		title = DashboardText("dash_window_title"),
		sections = sections,
		aside = function(body)
			asideBody = body
		end,
		status = "",
		onSection = function(id)
			ShowSection(id)
		end,
	})

	-- Each section publishes its zones for the guided tour in `tourParts[key]` (set by its view, nil when it has none).
	f.tourParts = {}
	-- The tabs: each section has its host below the content (and its aside host in the aside), built with the window's
	-- period and character. A tab whose build fails is logged and has no section content.
	local ctx = {
		getPeriod = function() return period end,
		getCharacter = function() return character end,
		openSection = function(key, opts)
			local entry = byKey[key]
			if entry and entry.view and entry.view.Open then
				entry.view.Open(opts)
			end
			f:SetSection(key)
		end,
	}
	for i = 1, #tabs do
		local entry = tabs[i]
		local host = CreateFrame("Frame", nil, f.content)
		host:SetAllPoints(f.content)
		host:Hide()
		local asideHost = nil
		if entry.aside and asideBody then
			asideHost = CreateFrame("Frame", nil, asideBody)
			asideHost:SetAllPoints(asideBody)
			asideHost:Hide()
		end
		entry.host = host
		entry.asideHost = asideHost
		local viewCtx = {
			getPeriod = ctx.getPeriod,
			getCharacter = ctx.getCharacter,
			openSection = ctx.openSection,
			aside = asideHost,
		}
		local ok, view = Agio.SafeCall("dashboard", "tab.build", entry.build, host, viewCtx)
		if ok and type(view) == "table" then
			entry.view = view
			f.tourParts[entry.key] = view.tourParts
		else
			Agio.Log("warn", "dashboard", "dashboard.tab.failed", "Dashboard tab not built", { key = entry.key })
			host:Hide()
		end
	end

	-- The period picker: the subtitle's period. The window reads the period through ctx.getPeriod.
	periodPicker = Theme.Choice.CreateMinimalPicker(f.header, PeriodItems(), period, function(id)
		period = id
		RefreshActive()
	end, { header = DashboardText("dash_period_header"), tooltip = DashboardText("dash_period_tip") })
	periodPicker:SetPoint("TOPLEFT", f.headerTitle, "BOTTOMLEFT", 0, -2)

	f.periodPicker = periodPicker
	f.headerPicker = periodPicker
	f:HookScript("OnShow", function()
		-- The tabs read the past series and the item names: the history addon loads on the first opening.
		Agio.SafeCall("dashboard", "history.ensure", Agio.HistoryStore.Ensure, "dashboard.open")
		RefreshActive()
	end)

	-- Every hide runs the hide hooks (Dashboard.OnHide), each one under SafeCall.
	f:HookScript("OnHide", function()
		for i = 1, #hideHooks do
			Agio.SafeCall("dashboard", "hide.hook", hideHooks[i])
		end
	end)

	Agio.Theme.Windows.Register("dashboard", { frame = f, close = function() f:Hide() end, relayout = Relayout })
	mainFrame = f
	-- The first section opens through the shell (SetSection runs onSection, which shows the section).
	f:SetSection(tabs[1].key)
	f:Hide()
	return f
end

-- Test hook: returns the Dashboard window, building it if needed (the client names the frame AgioDashboardFrame).
Agio.UI.DashboardFrame.BuildForTests = BuildFrame

--- Shows or hides the Dashboard window. With no tab registered it has nothing to show, so it does nothing.
function Agio.UI.ToggleDashboard()
	if #tabState.list == 0 then
		return
	end
	local f = BuildFrame()
	if not f then return end
	if f:IsShown() then f:Hide() else f:Show() end
end

--- Shows the Dashboard window and brings it to the front; an open window stays open (the minimap menu opens, never closes).
--- With no tab registered it has nothing to show, so it does nothing.
function Agio.UI.ShowDashboard()
	if #tabState.list == 0 then
		return
	end
	local f = BuildFrame()
	if not f then return end
	f:Show()
	if f.Raise then f:Raise() end
end
