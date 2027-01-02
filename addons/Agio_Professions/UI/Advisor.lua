local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The Professions window (a Theme.Window shell, 860 x 580, bounds in Theme.Window.SIZES.advisor) docked to the right of
-- Blizzard's profession window, opened and closed with it. Its four sections are Recetas (RecipesTable + QueueAside),
-- Materiales, Recetas que faltan, and Cooldowns. Escape does not close it.
local Advisor = {}
Agio.UI.ProfitAdvisor = Advisor

local DOCK_OFFSET_X = 66 -- clears the profession icon strip that sits on the right edge of the Blizzard window
local BATCH = 6 -- rows built per frame at least; more are built while SLICE_MS lasts
local SLICE_MS = 4
local FRAME_NAME = "AgioProfitAdvisor"
local LAYOUT_KEY = "profAdvisor"
local PRICE_MODE_KEY = "profHubPriceMode"

local frame = nil
local ui = {}
local recipesTable = nil
local rows = {}
local showAll = false -- session-only working control: known recipes (false) or every recipe (true)
local priceMode = "min" -- "market" | "min", saved as the preference profHubPriceMode (default min)
local searchQuery = "" -- session-only search (trimmed lowercase; the shared item search splits it on ";")
local presets = { rent = false, bags = false, fav = false, sell = false } -- session-only filter presets
local visibleRecipes = 0
local lastProfession = nil
local buildToken = 0
local buildDone, buildTotal = 0, 0
local buildOpen = false
local repriceIDs, repriceSet = {}, {}
local repriceScheduled = false
local repriceReplaced = false
local repriceCount = 0
local refreshQueued = false
local priceRefreshPending = false
local bagRefreshPending = false
local itemInfoPending = false
local activeSection = "recipes"

local LEGACY_SECTION = { profit = "recipes", unknown = "missing" }

---@param id string|nil
---@return string
local function NormalizeSection(id)
	if type(id) ~= "string" or id == "" then
		return "recipes"
	end
	return LEGACY_SECTION[id] or id
end

---@return string
local function StoredPriceMode()
	local cfg = Agio.Config
	if cfg and type(cfg.Get) == "function" and cfg.Get(PRICE_MODE_KEY) == "market" then
		return "market"
	end
	return "min"
end

local function ClearReprice()
	repriceIDs, repriceSet = {}, {}
	repriceReplaced = false
	repriceCount = 0
end

local ShowSection -- defined in Build; runs when the shell changes section
local profPickers = {}
local sectionTabs = {}

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@return table model
local function Model()
	return Agio.MODULES and Agio.MODULES.AdvisorModel
end

---@param itemID number|nil
---@param fallbackIcon number|string|nil
---@return number|string
local function ItemIcon(itemID, fallbackIcon)
	local id = tonumber(itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("prof.advisor", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.advisor", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		return 134400
	end
	if (type(fallbackIcon) == "number" and fallbackIcon > 0) or (type(fallbackIcon) == "string" and fallbackIcon ~= "") then
		return fallbackIcon
	end
	return 134400
end

--- True while the game's profession window shows its general page (every profession, none open). The page is part of the same
--- window, and the profession seen before may still be open behind it.
---@return boolean
function Advisor.InOverview()
	local window = _G.ProfessionsFrame --[[@as table]]
	local page = type(window) == "table" and window.BookPage or nil
	return type(page) == "table" and type(page.IsShown) == "function" and window:IsShown() == true and page:IsShown() == true
end

---@return string name of the profession the client has open, even behind the game's general page
local function ClientProfessionName()
	local api = _G.C_TradeSkillUI
	if api and type(api.GetBaseProfessionInfo) == "function" then
		local ok, info = Agio.SafeCall("prof.advisor", "baseInfo", api.GetBaseProfessionInfo)
		if ok and type(info) == "table" and type(info.professionName) == "string" then
			return info.professionName
		end
	end
	return ""
end

---@return string name of the profession on screen, "" when there is none
local function ProfessionName()
	return Advisor.InOverview() and "" or ClientProfessionName()
end

local PICKER_SECTIONS = { recipes = true, missing = true }

--- The section on screen needs an open profession and the game shows its general page.
---@return boolean
local function NoProfession()
	return PICKER_SECTIONS[activeSection] == true and Advisor.InOverview()
end

---@return table
local function Cache()
	return Agio.MODULES.ProfessionCache
end

---@param text string|nil
---@return string
local function NormalizeQuery(text)
	return tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
end

local function QueuedUnits()
	local CQ = Agio.CraftQueue
	if not CQ or type(CQ.GetQueue) ~= "function" then
		return 0
	end
	local total = 0
	for _, entry in ipairs(CQ.GetQueue() or {}) do
		total = total + (tonumber(entry and entry.count) or 0)
	end
	return total
end

local function UpdateStatus()
	if not frame then
		return
	end
	local text
	local tab = sectionTabs[activeSection]
	if NoProfession() then
		text = ""
	elseif activeSection == "recipes" and buildDone < buildTotal then
		text = T("adv_loading", buildDone, buildTotal)
	elseif activeSection == "recipes" then
		local qUnits = QueuedUnits()
		local countKey = visibleRecipes == 1 and "adv_count_one" or "adv_count"
		text = T(countKey, visibleRecipes) .. " · " .. T("queue_units_count", qUnits)
	elseif tab and type(tab.Status) == "function" then
		local ok, s = Agio.SafeCall("prof.advisor", "section.status", tab.Status)
		text = (ok and type(s) == "string") and s or ""
	else
		local count = 0
		if Agio.CraftQueue and type(Agio.CraftQueue.RecipeCount) == "function" then
			count = Agio.CraftQueue.RecipeCount()
		end
		text = T("queue_status_count", count)
	end
	frame:SetStatus(text)
	if ui.hintCount then
		ui.hintCount:SetText(text)
	end
	if frame.nav and type(frame.nav.Refresh) == "function" then
		frame.nav:Refresh()
	end
end

---@return number percent
local function AdvisorCut()
	local model = Model()
	return model and model.PriceOptions().cutPct or Agio.Money.CurrentCutPct()
end

---@param row table|nil
---@return string|nil
function Advisor.TooltipNetLine(row)
	if type(row) ~= "table" or (tonumber(row.sale) or 0) <= 0 or row.saleChannel ~= "auction" then
		return nil
	end
	local pct = Agio.Money.CutPctFor("neutral")
	return T("adv_tip_net_neutral", pct, Agio.Money.FormatCompact(Agio.Money.NetAfterCut(row.sale, pct)))
end

local function Render()
	if not frame or not recipesTable then
		return
	end
	recipesTable.Render()
	if activeSection == "recipes" and sectionTabs.queueAside and type(sectionTabs.queueAside.RefreshAside) == "function" then
		sectionTabs.queueAside.RefreshAside()
	end
end

---@return string
local function TitleText()
	local name = ProfessionName()
	if name ~= "" then
		local c = Agio.Theme and Agio.Theme.Token and Agio.Theme.Token("muted")
		if type(c) == "table" and type(c[1]) == "number" then
			local hex = string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
			return T("adv_title") .. hex .. " · " .. name .. "|r"
		end
		return T("adv_title_prof", name)
	end
	return T("adv_title")
end

-- Filter buttons shared across sections (Recipes, Materials, Missing recipes).
local filterButtons = {}

local function RefreshFilterButtons()
	for i = 1, #filterButtons do
		filterButtons[i]:Refresh()
	end
end

local Filters = {}
Advisor.Filters = Filters

---@param btn table
---@return table btn
function Filters.Track(btn)
	filterButtons[#filterButtons + 1] = btn
	return btn
end

---@param id any
---@param key string
---@return table option
local function Option(id, key)
	return { id = id, label = function() return T(key) end }
end

Filters.SCOPE = { Option("known", "adv_known"), Option("all", "adv_all") }
Filters.PRICE = { Option("market", "adv_price_market"), Option("min", "adv_price_min") }
Filters.PRESET = { Option("rent", "adv_preset_rent"), Option("bags", "adv_preset_bags"), Option("fav", "adv_preset_fav"), Option("sell", "adv_preset_sell") }
Filters.SOURCE = { Option("AH", "src_ah"), Option("NPC", "src_npc"), Option("Craft", "src_craft") }

---@param options table[]
---@param isOn fun(id: any): boolean
---@return integer
local function CountOn(options, isOn)
	local n = 0
	for _, opt in ipairs(options) do
		if isOn(opt.id) then
			n = n + 1
		end
	end
	return n
end

---@param labelKey string
---@param options table[]
---@param get fun(): any
---@param set fun(id: any)
---@param default any
---@return AgioThemeFilterGroup
function Filters.Single(labelKey, options, get, set, default)
	return {
		label = function() return T(labelKey) end,
		options = options,
		isOn = function(id) return get() == id end,
		choose = set,
		changed = function() return get() ~= default end,
		summary = function()
			for _, opt in ipairs(options) do
				if opt.id == get() then
					return opt.label()
				end
			end
			return ""
		end,
	}
end

---@param labelKey string
---@param options table[]
---@param isOn fun(id: any): boolean
---@param toggle fun(id: any)
---@param defaultAll boolean
---@return AgioThemeFilterGroup
function Filters.Multi(labelKey, options, isOn, toggle, defaultAll)
	local noneKey = defaultAll and "adv_filter_none" or "adv_filter_off"
	return {
		label = function() return T(labelKey) end,
		options = options,
		multi = true,
		isOn = isOn,
		choose = toggle,
		changed = function()
			return CountOn(options, isOn) ~= (defaultAll and #options or 0)
		end,
		summary = function()
			local n = CountOn(options, isOn)
			if n == 0 then
				return T(noneKey)
			end
			if defaultAll and n == #options then
				return T("adv_filter_all")
			end
			if n == 1 then
				for _, opt in ipairs(options) do
					if isOn(opt.id) then
						return opt.label()
					end
				end
			end
			return T("adv_filter_count", n)
		end,
	}
end

---@return table[]
local function ProfessionItems()
	local model = Model()
	return model and model.CraftProfessions() or {}
end

local PICKER_CHEVRON_W = 16
---@param picker table
---@return number
local function PickerWidth(picker)
	return math.ceil(picker._label:GetStringWidth() or 0) + PICKER_CHEVRON_W
end

local function ApplyProfessionPicker()
	local items = ProfessionItems()
	local name = ProfessionName()
	local current = nil
	for _, item in ipairs(items) do
		if item.label == name then
			current = item.id
		end
	end
	if Advisor.InOverview() then
		current = T("adv_prof_choose")
	elseif current == nil and name ~= "" then
		table.insert(items, 1, { id = name, label = name, disabled = true })
		current = name
	end
	for i = 1, #profPickers do
		local picker = profPickers[i]
		picker._items = items
		picker:SetValue(current)
		picker:SetWidth(PickerWidth(picker))
	end
end

--- Shows the list of the profession picker: secure rows, so the player's click opens the profession.
---@param picker Frame
local function ShowProfessionMenu(picker)
	local menu = Agio.UI.ProfessionMenu
	if menu.IsShown() then
		menu.Hide()
		return
	end
	local current, items, others = ProfessionName(), {}, 0
	for _, item in ipairs(ProfessionItems()) do
		local active = item.label == current
		if active or item.spellID then
			items[#items + 1] = { label = item.label, icon = item.icon, spellID = item.spellID, active = active, id = item.id }
			others = others + (active and 0 or 1)
		end
	end
	local shown = others > 0 and menu.Show(picker, items, function(item)
		-- Behind the game's general page the last profession is still open: casting it again would only close it.
		local api = _G.C_TradeSkillUI
		if Advisor.InOverview() and ClientProfessionName() == item.label and type(api.CloseTradeSkill) == "function" then
			api.CloseTradeSkill()
		end
		Agio.Log("info", "prof.advisor", "profession.switch", "Profession switch requested", { skillLine = item.id })
	end)
	if not shown then
		Agio.Log("warn", "prof.advisor", "profession.switch.refused", "The profession menu cannot open: combat, or no other profession to open", {
			others = others,
		})
		Agio.Kit.Notify(T("adv_prof_switch_unavailable"), "warn")
	end
end

---@return boolean
local function AHIsOpen()
	local gate = Agio.AH and Agio.AH.Gate
	return gate ~= nil and type(gate.IsAHOpen) == "function" and gate.IsAHOpen() == true
end

---@param recipeID number|nil
---@return table|nil
local function FindRow(recipeID)
	if recipeID == nil then
		return nil
	end
	local listed = nil
	for i = 1, #rows do
		if rows[i].recipeID == recipeID then
			listed = rows[i]
			break
		end
	end
	if listed then
		local model = Model()
		local cached = model and type(model.GetCachedRow) == "function" and model.GetCachedRow(recipeID) or nil
		return cached or listed
	end
	return nil
end

---@param r table|nil
---@return boolean sent
local function SearchMaterials(r)
	if not r then
		return false
	end
	local count = Agio.UI.RecipesTable.AHMaterialCount(r)
	if not AHIsOpen() then
		Agio.Log("warn", "prof.advisor", "reagents.refused", "Materials search refused: the Auction House is closed", {
			recipeID = r.recipeID,
			materials = count,
		})
		Agio.Kit.Notify(T("adv_search_ah_closed"), "warn")
		return false
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	local model = Model()
	local eval = nil
	if CP and type(CP.EvaluateRecipe) == "function" and model then
		eval = CP.EvaluateRecipe(r.recipeID, nil, model.PriceOptions())
	end
	if not eval or type(eval.reagents) ~= "table" or #eval.reagents == 0 or not (Agio.Events and Agio.Events.Emit) then
		Agio.Log("info", "prof.advisor", "reagents.none", "Materials search has nothing to search", { recipeID = r.recipeID })
		return false
	end
	Agio.Log("info", "prof.advisor", "reagents.search", "Materials search sent to the Auction House", {
		recipeID = r.recipeID,
		reagents = #eval.reagents,
		materials = count,
	})
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", { recipeID = r.recipeID, name = eval.name, reagents = eval.reagents })
	Agio.Kit.Notify(T("adv_search_started", count), "info")
	return true
end

local function ApplyLabels()
	if not frame then
		return
	end
	Agio.Theme.Text.SetComposed(frame.titleText, TitleText)
	if Advisor.UpdateHeader then
		Advisor.UpdateHeader()
	end
	ApplyProfessionPicker()
	if ui.footLeft then
		ui.footLeft:SetText(T("adv_hint"))
	end
	if recipesTable then
		recipesTable.ApplyLabels()
	end
	if ui.reload then
		ui.reload._tooltip = T("adv_reload")
	end
	if ui.missingBtn then
		ui.missingBtn:SetText(T("adv_btn_missing"))
	end
	RefreshFilterButtons()
	if ui.searchBox then
		local placeholder = Agio.Strings.T("theme", "search_placeholder")
		ui.searchBox._twPlaceholder = placeholder
		if type(ui.searchBox.Instructions) == "table" and ui.searchBox.Instructions.SetText then
			ui.searchBox.Instructions:SetText(placeholder)
		end
	end
	if frame and frame.nav and type(frame.nav.Refresh) == "function" then
		frame.nav:Refresh()
	end
end

local lastSignature = nil
local lastBuiltAt = 0
local lastCutPct = nil

---@param ids table
---@return string
local function Signature(ids)
	return Cache().Signature(ids, showAll, priceMode)
end
local buildingSignature = nil -- of the rows being built now (buildOpen)

--- True while a slice that started at `started` may build one more row.
---@param built integer rows built in this slice
---@param started number|nil
---@return boolean
local function SliceOpen(built, started)
	return built < BATCH or (started ~= nil and _G.debugprofilestop() - started < SLICE_MS)
end

---@param model table
---@return table
local function RowOptions(model)
	local opts = model.PriceOptions()
	opts.priceMode = priceMode
	return opts
end

---@param model table
---@param ids number[]
---@param rowOpts table
local function RebuildQueueOutside(model, ids, rowOpts)
	local CQ = Agio.CraftQueue
	if not CQ or type(CQ.GetQueue) ~= "function" then
		return
	end
	local listed = {}
	for i = 1, #ids do
		listed[ids[i]] = true
	end
	local queue = CQ.GetQueue()
	for i = 1, #queue do
		local id = tonumber(queue[i] and queue[i].recipeID)
		if id and not listed[id] then
			model.BuildRow(id, rowOpts)
		end
	end
end

---@param token number
---@param model table
---@param ids number[]
---@param target table[]
---@param firstBuild boolean
---@param signature string
---@param t0 number
---@param profession string
local function BuildRows(token, model, ids, target, firstBuild, signature, t0, profession)
	local idx = 0
	local rowOpts = RowOptions(model)
	local function Step()
		if token ~= buildToken or not frame or not frame:IsShown() then
			return
		end
		local started = type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or nil
		local built = 0
		while idx < #ids and SliceOpen(built, started) do
			idx, built = idx + 1, built + 1
			local row = model.BuildRow(ids[idx], rowOpts)
			if row then
				target[#target + 1] = row
			end
		end
		buildDone = idx
		if firstBuild then
			model.SortRows(target)
			Render()
		elseif idx >= #ids then
			model.SortRows(target)
			rows = target
			Render()
		end
		if idx < #ids then
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(0, function()
					Agio.SafeCall("prof.advisor", "refresh.step", Step)
				end)
			end
		else
			buildOpen = false
			RebuildQueueOutside(model, ids, rowOpts)
			lastSignature = signature
			Cache().SetView(profession, signature, rows)
			lastCutPct = rowOpts.cutPct
			lastBuiltAt = (_G.GetTime and _G.GetTime()) or 0
			if recipesTable then
				recipesTable.InvalidateMaxCrafts()
			end
			if not firstBuild then
				buildDone, buildTotal = #ids, #ids
				Render()
			end
			Agio.Log("info", "prof.advisor", "refresh.done", "Advisor rows built", {
				recipes = #rows,
				showAll = showAll,
				firstBuild = firstBuild,
			}, ((((_G.GetTime and _G.GetTime()) or 0) - t0) * 1000))
		end
	end
	Agio.SafeCall("prof.advisor", "refresh.first", Step)
end

function Advisor.Refresh()
	local model = Model()
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not frame or not model or not CP then
		return
	end
	Advisor.SyncOverview()
	if Advisor.InOverview() then
		-- No profession on screen: nothing to build. The rows of the last one stay for its return.
		buildToken = buildToken + 1
		buildOpen = false
		ClearReprice()
		ApplyLabels()
		UpdateStatus()
		return
	end
	local profession = ProfessionName()
	if lastProfession ~= nil and profession ~= lastProfession then
		if recipesTable then
			recipesTable.ClearExpanded()
			recipesTable.ResetScroll()
			recipesTable.ClearUndoToast()
			recipesTable.InvalidateMaxCrafts()
		end
	end
	lastProfession = profession
	if recipesTable then
		recipesTable.InvalidateMaxCrafts()
	end
	ApplyLabels()
	if activeSection == "missing" and sectionTabs.missing and type(sectionTabs.missing.Refresh) == "function" then
		sectionTabs.missing.Refresh()
	end
	buildToken = buildToken + 1
	local token = buildToken
	local ids = model.RecipeIDs(showAll)
	local signature = Signature(ids)
	local firstBuild = (#rows == 0) or (signature ~= lastSignature)
	local target = {}
	if firstBuild then
		-- A profession seen this session, or read in the background, shows its rows at once; they are built again silently.
		local view = Cache().GetView(profession, signature)
		rows = view or target
		if view then
			firstBuild, lastSignature = false, signature
			Agio.Log("info", "prof.advisor", "refresh.view", "The kept rows of the profession are on screen", {
				profession = profession, recipes = #view,
			})
		end
		if recipesTable then
			recipesTable.ResetScroll()
			recipesTable.ClearExpanded()
		end
	end
	buildDone, buildTotal = 0, #ids
	buildOpen, buildingSignature = true, signature
	ClearReprice()
	Render()
	local t0 = (_G.GetTime and _G.GetTime()) or 0
	if CP.RequestOutputIndex("advisor", function()
		if token == buildToken then
			BuildRows(token, model, ids, target, firstBuild, signature, t0, profession)
		end
	end) then
		BuildRows(token, model, ids, target, firstBuild, signature, t0, profession)
	end
end

---@return boolean true while the client swaps the recipe list: a TRADE_SKILL_LIST_UPDATE follows when it is ready
local function ListIsChanging()
	local api = _G.C_TradeSkillUI
	if type(api) ~= "table" or type(api.IsDataSourceChanging) ~= "function" then
		return false
	end
	local ok, changing = Agio.SafeCall("prof.advisor", "listChanging", api.IsDataSourceChanging)
	return ok and changing == true
end

local refreshSoon = false -- the queued refresh runs on the next frame
local refreshTicket = 0

---@param force boolean|nil
---@param soon boolean|nil on the next frame (a change of profession) instead of grouping the changes of 0.6 s
local function QueueRefresh(force, soon)
	if refreshQueued and (refreshSoon or not soon) then
		return
	end
	if not force then
		if ListIsChanging() then
			return
		end
		local model = Model()
		local now = (_G.GetTime and _G.GetTime()) or 0
		if model and not Advisor.InOverview() then
			local current = Signature(model.RecipeIDs(showAll))
			if buildOpen and current == buildingSignature then
				return
			end
			if current == lastSignature and (now - lastBuiltAt) < 20 and model.PriceOptions().cutPct == lastCutPct then
				return
			end
			soon = current ~= lastSignature
		end
	end
	refreshQueued, refreshSoon = true, soon == true
	refreshTicket = refreshTicket + 1
	local ticket = refreshTicket
	local function Run()
		-- A sooner refresh replaced this one.
		if ticket ~= refreshTicket then
			return
		end
		refreshQueued, refreshSoon = false, false
		if frame and frame:IsShown() and not ListIsChanging() then
			Advisor.Refresh()
		end
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(soon and 0 or 0.6, Run)
	else
		Run()
	end
end

---@param f Frame
local function Dock(f)
	local saved = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout(LAYOUT_KEY)
	if type(saved) == "table" and saved.point then
		return
	end
	local pf = _G.ProfessionsFrame
	f:ClearAllPoints()
	if pf and pf.GetRight then
		f:SetPoint("TOPLEFT", pf, "TOPRIGHT", DOCK_OFFSET_X, 0)
	else
		f:SetPoint("CENTER", _G.UIParent, "CENTER", 360, 0)
	end
end

local function SettingRow(key)
	local HS = Agio.UI and Agio.UI.HubSettings
	for _, section in ipairs(HS and HS.SECTIONS or {}) do
		for _, row in ipairs(section.rows or {}) do
			if row.key == key then
				return row
			end
		end
	end
	return nil
end

local function SettingMenuItems(items, headerKey, key)
	local HS = Agio.UI.HubSettings
	local row = SettingRow(key)
	if not row then
		return
	end
	items[#items + 1] = { header = T(headerKey) }
	local current = tostring(HS.Get(row))
	for _, value in ipairs(row.values) do
		items[#items + 1] = {
			label = HS.Label(row, value),
			active = tostring(value) == current,
			onClick = function()
				HS.Set(row, value)
			end,
		}
	end
end

local function ShowGear(anchor)
	local items = {}
	SettingMenuItems(items, "adv_set_fee", "profHubAHFeePct")
	items[#items + 1] = "-"
	SettingMenuItems(items, "adv_set_age", "profHubMinDataAgeDays")
	Agio.Theme.Menu.Show(anchor, items)
end

local function BuildTitleExtra(extra)
	local gear = Agio.Kit.CreateIgnoreButton(extra, 22, T("adv_gear_tip"), function(self)
		ShowGear(self)
	end, { iconName = "gear", iconSize = 16, restAlpha = 0.7 })
	gear:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
	ui.gear = gear
	extra:SetWidth(22)
end

---@param parent Frame
---@return Frame
local function CreateProfessionPicker(parent)
	local picker = Agio.Theme.Choice.CreateMinimalPicker(parent, {}, nil, nil, { tooltip = T("adv_prof_tip") })
	-- Its list is the secure profession menu, not the shared one: opening a profession is protected.
	picker:SetScript("OnClick", ShowProfessionMenu)
	profPickers[#profPickers + 1] = picker
	return picker
end

---@param id string
---@return string
local function SectionTitle(id)
	id = NormalizeSection(id)
	if id == "materials" then
		return T("tab_materials")
	elseif id == "alts" then
		return T("tab_alts")
	elseif id == "missing" then
		return T("tab_missing")
	end
	return T("tab_recipes")
end

---@param id string
---@return string
local function SectionSubtitle(id)
	id = NormalizeSection(id)
	if PICKER_SECTIONS[id] and Advisor.InOverview() then
		return " " -- the line stays: the profession picker sits on it
	end
	if id == "recipes" then
		return " · " .. T(visibleRecipes == 1 and "adv_count_one" or "adv_count", visibleRecipes)
	end
	local tab = sectionTabs[id]
	if tab and type(tab.Subtitle) == "function" then
		local ok, text = Agio.SafeCall("prof.advisor", "section.subtitle", tab.Subtitle)
		if ok and type(text) == "string" then
			return text
		end
	end
	return ""
end

local function UpdateHeader()
	if not frame then
		return
	end
	frame:SetHeader(function()
		return SectionTitle(activeSection)
	end, function()
		return SectionSubtitle(activeSection)
	end)
end
Advisor.UpdateHeader = UpdateHeader

---@return table|nil
function Advisor.GetRowOptions()
	local model = Model()
	return model and RowOptions(model) or nil
end

local RepriceStep

local function ScheduleReprice()
	if repriceScheduled then
		return
	end
	repriceScheduled = true
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(0, function()
			Agio.SafeCall("prof.advisor", "reprice.step", RepriceStep)
		end)
	else
		RepriceStep()
	end
end

RepriceStep = function()
	repriceScheduled = false
	local model = Model()
	if not model or not frame or not frame:IsShown() or #repriceIDs == 0 then
		ClearReprice()
		return
	end
	local rowOpts = RowOptions(model)
	local batch = math.min(BATCH, #repriceIDs)
	for _ = 1, batch do
		local id = table.remove(repriceIDs, 1)
		repriceSet[id] = nil
		local fresh = model.BuildRow(id, rowOpts)
		if fresh then
			for i = 1, #rows do
				if rows[i].recipeID == id then
					rows[i] = fresh
					repriceReplaced = true
					break
				end
			end
		end
	end
	repriceCount = repriceCount + batch
	if #repriceIDs > 0 then
		ScheduleReprice()
		return
	end
	if repriceReplaced then
		model.SortRows(rows)
		repriceReplaced = false
	end
	Agio.Log("debug", "prof.advisor", "reprice.done", "Advisor rows rebuilt for live prices", { recipes = repriceCount })
	repriceCount = 0
	Render()
	if activeSection == "materials" then
		local tab = sectionTabs.materials
		if tab and type(tab.Refresh) == "function" then
			tab:Refresh()
		end
	end
	UpdateHeader()
end

---@param keys string[]|nil
local function OnPricesChanged(keys)
	local model = Model()
	if not model or not frame then
		return
	end
	local missingTab = activeSection == "missing" and sectionTabs.missing or nil
	if keys == nil then
		if missingTab and not Advisor.InOverview() and type(missingTab.Refresh) == "function" then
			missingTab.Refresh()
		end
		QueueRefresh(true)
		return
	end
	local set = model.KeySet(keys)
	if missingTab and type(missingTab.Reprice) == "function" then
		missingTab.Reprice(set)
	end
	if buildOpen then
		QueueRefresh(true)
		return
	end
	local function Wait(id)
		if not repriceSet[id] then
			repriceSet[id] = true
			repriceIDs[#repriceIDs + 1] = id
		end
	end
	for _, id in ipairs(model.RecipesUsing(rows, set)) do
		Wait(id)
	end
	local queued = {}
	local queue = (Agio.CraftQueue and Agio.CraftQueue.GetQueue()) or {}
	for i = 1, #queue do
		local row = model.GetCachedRow(queue[i].recipeID)
		if row then
			queued[#queued + 1] = row
		end
	end
	for _, id in ipairs(model.RecipesUsing(queued, set)) do
		Wait(id)
	end
	if #repriceIDs > 0 then
		ScheduleReprice()
	end
end

local overviewOn = false -- the sections are laid out for the general page (no side panel)

--- The page of the game's general professions page: over the sections that need an open profession, a text asks to choose one.
function Advisor.SyncOverview()
	if not frame or not ui.overview then
		return
	end
	local on = NoProfession()
	ui.overview:SetShown(on)
	for key, host in pairs(ui.hosts) do
		host:SetShown(key == activeSection and not on)
	end
	if on then
		ui.overviewTitle:SetText(T("adv_prof_choose"))
		ui.overviewHint:SetText(T("adv_overview_hint"))
	end
	if ui.syncHeadButtons then
		ui.syncHeadButtons(activeSection)
	end
	if on ~= overviewOn then
		overviewOn = on
		for _, section in ipairs(ui.sections) do
			if PICKER_SECTIONS[section.id] then
				-- false hides the side panel; nil shows it.
				if on then
					section.aside = false
				else
					section.aside = nil
				end
			end
		end
		frame:RelayoutShell()
		UpdateHeader()
	end
end

---@param id string
local function SyncHeaderPicker(id)
	if not frame or not ui.profPicker then
		return
	end
	local on = PICKER_SECTIONS[NormalizeSection(id)] == true
	ui.profPicker:SetShown(on)
	frame.headerPicker = on and ui.profPicker or nil
	frame:RelayoutShell()
end

local function ApplyFilterChange()
	if recipesTable then
		recipesTable.ResetScroll()
	end
	Render()
	RefreshFilterButtons()
end

local function Build()
	if frame then
		return frame
	end
	local Theme = Agio.Theme
	local function TitleA() return SectionTitle("recipes") end
	local function SubA() return SectionSubtitle("recipes") end
	local function TitleC() return SectionTitle("materials") end
	local function SubC() return SectionSubtitle("materials") end
	local function TitleD() return SectionTitle("alts") end
	local function SubD() return SectionSubtitle("alts") end
	local function TitleE() return SectionTitle("missing") end
	local function SubE() return SectionSubtitle("missing") end
	local asideBodyRef = nil
	ui.sections = {
		{
			id = "recipes",
			label = function() return T("tab_recipes") end,
			short = function() return T("adv_short_recipes") end,
			icon = "hammer",
			title = TitleA,
			subtitle = SubA,
			count = function()
				return not Advisor.InOverview() and visibleRecipes or nil
			end,
		},
		{
			id = "materials",
			label = function() return T("tab_materials") end,
			short = function() return T("tab_materials") end,
			rail = function() return T("adv_rail_materials") end,
			icon = "bag",
			title = TitleC,
			subtitle = SubC,
			aside = false,
		},
		{
			id = "missing",
			label = function() return T("tab_missing") end,
			short = function() return T("adv_short_missing") end,
			icon = "search",
			title = TitleE,
			subtitle = SubE,
		},
		{
			id = "alts",
			label = function() return T("tab_alts") end,
			short = function() return T("tab_alts") end,
			icon = "users",
			title = TitleD,
			subtitle = SubD,
		},
	}
	local f = Theme.Window.Create({
		key = "advisor",
		layoutKey = LAYOUT_KEY,
		name = FRAME_NAME,
		escape = false,
		title = TitleText,
		sections = ui.sections,
		status = "",
		aside = function(body)
			asideBodyRef = body
		end,
		titleExtra = BuildTitleExtra,
		onSection = function(id)
			SyncHeaderPicker(id)
			if ShowSection then
				ShowSection(id)
			end
		end,
		onClose = function()
			Advisor.Close()
		end,
	})
	frame = f
	ui.hosts = {}
	ui.asideHosts = {}
	ui.tabs = sectionTabs
	f:Hide()
	f:HookScript("OnHide", function()
		if recipesTable then
			recipesTable.ClearUndoToast()
		end
		Agio.UI.ProfessionMenu.Hide()
	end)
	f.titlebar:HookScript("OnDragStop", function()
		if f._persistLayout then
			f._persistLayout()
		end
	end)

	for _, id in ipairs({ "recipes", "materials", "missing", "alts" }) do
		local host = CreateFrame("Frame", nil, f.content)
		host:SetAllPoints(f.content)
		host:Hide()
		ui.hosts[id] = host
		if id ~= "materials" and asideBodyRef then
			local asideHost = CreateFrame("Frame", nil, asideBodyRef)
			asideHost:SetAllPoints(asideBodyRef)
			asideHost:Hide()
			ui.asideHosts[id] = asideHost
		end
	end

	ui.overview = CreateFrame("Frame", nil, f.content)
	ui.overview:SetAllPoints(f.content)
	ui.overview:Hide()
	Theme.Paint(ui.overview, "panel")
	ui.overviewTitle = Theme.CreateText(ui.overview, "h2", "text")
	ui.overviewTitle:SetPoint("BOTTOM", ui.overview, "CENTER", 0, 4)
	ui.overviewHint = Theme.CreateText(ui.overview, "body", "muted")
	ui.overviewHint:SetPoint("TOP", ui.overview, "CENTER", 0, -4)
	ui.overviewHint:SetWidth(360)
	ui.overviewHint:SetJustifyH("CENTER")
	ui.overviewHint:SetWordWrap(true)

	ui.profPicker = CreateProfessionPicker(f.header)
	local metrics = Theme.Heading and Theme.Heading.Metrics and Theme.Heading.Metrics() or nil
	local headPad = Theme.Num and Theme.Num("pad") or 16
	if metrics then
		ui.profPicker:SetPoint("TOPLEFT", f.header, "TOPLEFT", headPad, -(metrics.sub - 2))
	else
		ui.profPicker:SetPoint("TOPLEFT", f.headerTitle, "BOTTOMLEFT", 0, -2)
	end
	Theme.OnFontsChanged(function()
		for i = 1, #profPickers do
			profPickers[i]:SetWidth(PickerWidth(profPickers[i]))
		end
	end)
	SyncHeaderPicker(activeSection)

	-- Recipes section toolbar: search, Filtros menu, "Buscar recetas que faltan", and reload.
	local body = ui.hosts.recipes
	local row1 = CreateFrame("Frame", nil, body)
	row1:SetHeight(26)
	row1:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
	row1:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)

	ui.reload = Agio.Kit.CreateIgnoreButton(row1, 20, T("adv_reload"), function()
		if Agio.UI.ProfessionsOverlay and type(Agio.UI.ProfessionsOverlay.ClearCache) == "function" then
			Agio.UI.ProfessionsOverlay.ClearCache()
		end
		Advisor.Refresh()
		Agio.Log("info", "prof.advisor", "reload.click", "Manual price reload requested")
	end, { iconName = "refresh", iconSize = 14, restAlpha = 0.7 })
	ui.reload:SetPoint("RIGHT", row1, "RIGHT", 0, 0)

	ui.missingBtn = Theme.Button.Create(row1, {
		text = T("adv_btn_missing"),
		icon = "search",
		height = 24,
		width = 160,
		onClick = function()
			Advisor.ShowSection("missing")
		end,
	})
	ui.missingBtn:SetPoint("RIGHT", ui.reload, "LEFT", -6, 0)

	priceMode = StoredPriceMode()
	local profitGroups = {
		Filters.Multi("adv_group_show", Filters.PRESET, function(id) return presets[id] == true end, function(id)
			presets[id] = not presets[id]
			ApplyFilterChange()
		end, false),
		Filters.Single("adv_group_recipes", Filters.SCOPE, function() return showAll and "all" or "known" end, function(id)
			showAll = id == "all"
			Advisor.Refresh()
		end, "known"),
		Filters.Single("adv_group_price", Filters.PRICE, function() return priceMode end, function(id)
			priceMode = id == "market" and "market" or "min"
			local HS = Agio.UI and Agio.UI.HubSettings
			if HS and type(HS.SetByKey) == "function" then
				HS.SetByKey(PRICE_MODE_KEY, priceMode)
			end
			Advisor.Refresh()
		end, "min"),
		{
			label = function() return T("adv_group_ignored") end,
			options = {
				{ id = "view", label = function() return T("adv_ignored_view", recipesTable and recipesTable.IgnoredCount() or 0) end },
				{ id = "restore_all", label = function() return T("adv_ignored_restore_all") end },
			},
			isOn = function(id) return id == "view" and recipesTable ~= nil and recipesTable.IsShowingIgnored() end,
			choose = function(id)
				if not recipesTable then
					return
				end
				if id == "view" then
					recipesTable.SetShowingIgnored(not recipesTable.IsShowingIgnored())
					ApplyFilterChange()
				elseif id == "restore_all" and recipesTable.IgnoredCount() > 0 then
					recipesTable.RestoreAllIgnored()
					if Agio.Kit and Agio.Kit.Notify then
						Agio.Kit.Notify(T("adv_ignored_restored_all"), "success")
					end
					ApplyFilterChange()
				end
			end,
			changed = function() return recipesTable ~= nil and recipesTable.IsShowingIgnored() end,
			summary = function()
				if recipesTable and recipesTable.IsShowingIgnored() then
					return T("adv_ignored_view", recipesTable.IgnoredCount())
				end
				return T("adv_filter_off")
			end,
		},
	}
	ui.filters = Filters.Track(Theme.Choice.CreateFilterButton(row1, {
		text = function() return T("adv_filters") end,
		groups = profitGroups,
		height = 22,
	}))
	ui.filters:SetPoint("RIGHT", ui.missingBtn, "LEFT", -6, 0)

	ui.searchBox = Theme.Fields.CreateSearchBox(row1, {
		width = 200,
		height = 22,
		placeholder = Agio.Strings.T("theme", "search_placeholder"),
		tip = Agio.Strings.T("theme", "search_tip"),
	})
	ui.searchBox:SetPoint("LEFT", row1, "LEFT", 0, 0)
	ui.searchBox:SetPoint("RIGHT", ui.filters, "LEFT", -8, 0)
	ui.searchBox:HookScript("OnTextChanged", function(self)
		local q = NormalizeQuery(self and self.GetText and self:GetText() or "")
		if q == searchQuery then
			return
		end
		searchQuery = q
		if recipesTable then
			recipesTable.ResetScroll()
		end
		Render()
	end)

	local HINT_ROW_H = 18
	local hintRow = CreateFrame("Frame", nil, body)
	hintRow:SetHeight(HINT_ROW_H)
	hintRow:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
	hintRow:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
	ui.hintCount = Theme.CreateText(hintRow, "dim", 11)
	ui.hintCount:SetPoint("RIGHT", hintRow, "RIGHT", 0, 0)
	ui.hintCount:SetJustifyH("RIGHT")
	ui.hintCount:SetWordWrap(false)
	ui.footLeft = Theme.CreateText(hintRow, "dim", 11)
	ui.footLeft:SetPoint("LEFT", hintRow, "LEFT", 0, 0)
	ui.footLeft:SetPoint("RIGHT", ui.hintCount, "LEFT", -8, 0)
	ui.footLeft:SetJustifyH("LEFT")
	ui.footLeft:SetWordWrap(false)

	local listPanel = CreateFrame("Frame", nil, body)
	listPanel:SetPoint("TOPLEFT", row1, "BOTTOMLEFT", 0, -6)
	listPanel:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, HINT_ROW_H + 6)
	Theme.Paint(listPanel, "panel")

	recipesTable = Agio.UI.RecipesTable.Create(listPanel, f, {
		Model = Model,
		ItemIcon = ItemIcon,
		AdvisorCut = AdvisorCut,
		TooltipNetLine = Advisor.TooltipNetLine,
		SearchMaterials = SearchMaterials,
		GetRows = function() return rows end,
		GetBuildCounts = function() return buildDone, buildTotal end,
		GetSearchQuery = function() return searchQuery end,
		GetPresets = function() return presets end,
		OnRendered = function(count)
			local changed = (count ~= visibleRecipes)
			visibleRecipes = count
			if changed and activeSection == "recipes" then
				UpdateHeader()
			end
			UpdateStatus()
		end,
	})

	Theme.Windows.Register("advisor", {
		frame = f,
		close = function()
			f:Hide()
		end,
		relayout = function()
			ApplyLabels()
			Render()
		end,
	})
	Theme.OnChange(function()
		if recipesTable then
			recipesTable.PaintRows()
		end
	end)

	local function UpdateChrome()
		UpdateHeader()
		UpdateStatus()
		if frame and frame.nav and type(frame.nav.Refresh) == "function" then
			frame.nav:Refresh()
		end
	end
	local ctx = {
		T = T,
		Theme = Theme,
		Filters = Filters,
		Advisor = Advisor,
		frame = f,
		GetRows = function()
			return rows
		end,
		GetRow = function(recipeID)
			return FindRow(recipeID)
		end,
		GetPriceOptions = function()
			local model = Model()
			local opts = model and model.PriceOptions() or {}
			opts.priceMode = priceMode
			return opts
		end,
		GetShowAll = function()
			return showAll
		end,
		SetShowAll = function(value)
			showAll = value == true
			Advisor.Refresh()
		end,
		SwitchSection = function(id)
			if frame then
				frame:SetSection(id)
			end
		end,
		SearchItem = function(itemID, name, qty)
			return Advisor.SearchItemInAH(itemID, name, qty)
		end,
		GetMaterials = function()
			return Advisor.GetQueueMaterials()
		end,
		UpdateChrome = UpdateChrome,
		Notify = Agio.Kit and Agio.Kit.Notify,
		managedItemInfo = true,
	}
	ui.context = ctx

	if Agio.UI and Agio.UI.QueueAside and type(Agio.UI.QueueAside.Create) == "function" and ui.asideHosts.recipes then
		sectionTabs.queueAside = Agio.UI.QueueAside.Create(ui.asideHosts.recipes, ctx)
	end
	if Agio.UI and Agio.UI.MaterialsTab and type(Agio.UI.MaterialsTab.Create) == "function" then
		sectionTabs.materials = Agio.UI.MaterialsTab.Create(ui.hosts.materials, ctx)
	end
	if Agio.UI and Agio.UI.AltsTab and type(Agio.UI.AltsTab.Create) == "function" and ui.asideHosts.alts then
		sectionTabs.alts = Agio.UI.AltsTab.Create(ui.hosts.alts, ui.asideHosts.alts, ctx)
	end
	if Agio.UI and Agio.UI.ProfUnknownTab and type(Agio.UI.ProfUnknownTab.Create) == "function" and ui.hosts.missing then
		sectionTabs.missing = Agio.UI.ProfUnknownTab.Create(ui.hosts.missing, ui.asideHosts.missing, ctx)
	end

	-- Section header right-side action buttons (Materials: Despegar, Missing: Buscar todas en subasta).
	local function SyncSectionHeadButtons(id)
		local matBtn = sectionTabs.materials and sectionTabs.materials.detachBtn
		local unkBtn = sectionTabs.missing and sectionTabs.missing.searchAllBtn
		if matBtn then
			if id == "materials" then
				matBtn:SetParent(f.head)
				matBtn:ClearAllPoints()
				matBtn:SetPoint("RIGHT", f.head, "RIGHT", 0, 0)
				matBtn:Show()
				f.head:SetSize(matBtn:GetWidth() or 96, 28)
			else
				matBtn:Hide()
			end
		end
		if unkBtn then
			if id == "missing" and not Advisor.InOverview() then
				unkBtn:SetParent(f.head)
				unkBtn:ClearAllPoints()
				unkBtn:SetPoint("RIGHT", f.head, "RIGHT", 0, 0)
				unkBtn:Show()
				f.head:SetSize(unkBtn:GetWidth() or 160, 28)
			else
				unkBtn:Hide()
			end
		end
	end

	ui.syncHeadButtons = SyncSectionHeadButtons

	ShowSection = function(id)
		local nextId = NormalizeSection(id)
		if activeSection == "missing" and nextId ~= "missing" and sectionTabs.missing and sectionTabs.missing.Cancel then
			sectionTabs.missing.Cancel()
		end
		activeSection = nextId
		for key, host in pairs(ui.hosts) do
			host:SetShown(key == activeSection)
		end
		for key, host in pairs(ui.asideHosts) do
			host:SetShown(key == activeSection)
		end
		Advisor.SyncOverview()
		local tab = sectionTabs[activeSection]
		if NoProfession() then
			UpdateChrome()
			return
		end
		if tab and type(tab.Refresh) == "function" then
			tab:Refresh()
		elseif activeSection == "recipes" then
			if sectionTabs.queueAside and type(sectionTabs.queueAside.RefreshAside) == "function" then
				sectionTabs.queueAside.RefreshAside()
			end
			Render()
		end
		UpdateChrome()
	end

	Agio.PriceFeed.Subscribe("professions", {
		frame = f,
		usesHouse = function(houseKey)
			return houseKey == Agio.AH.PlayerHouseKey()
		end,
		uses = function(key)
			local model = Model()
			return model ~= nil and model.UsesKey(key)
		end,
		interval = 0.5,
		readsOnShow = true,
		onChange = OnPricesChanged,
	})

	local tParts = recipesTable.tourParts
	local qParts = sectionTabs.queueAside and sectionTabs.queueAside.tourParts or nil
	f.tourParts = {
		recipes = {
			picker = ui.profPicker,
			search = ui.searchBox,
			filters = ui.filters,
			missingBtn = ui.missingBtn,
			reload = ui.reload,
			head = tParts and tParts.head or nil,
			rows = tParts and tParts.rows or nil,
			queueCol = tParts and tParts.queueCol or nil,
			craftAll = qParts and qParts.craftAll or nil,
			craft = qParts and qParts.craft or nil,
			matsBtn = qParts and qParts.matsBtn or nil,
			clearBtn = qParts and qParts.clearBtn or nil,
			detail = ui.asideHosts and ui.asideHosts.recipes or nil,
			gear = ui.gear,
		},
		materials = sectionTabs.materials and sectionTabs.materials.tourParts or nil,
		missing = sectionTabs.missing and sectionTabs.missing.tourParts or nil,
		alts = sectionTabs.alts and sectionTabs.alts.tourParts or nil,
	}

	ApplyLabels()
	ShowSection(activeSection)
	return f
end

---@return boolean
function Advisor.Prewarm()
	if frame then
		return true
	end
	if not Model() or not Agio.Theme then
		return false
	end
	local f = Build()
	if f then
		f:Hide()
	end
	return f ~= nil
end

function Advisor.Open()
	if not Model() then
		return
	end
	local f = Build()
	if not f then
		return
	end
	Dock(f)
	if activeSection ~= "recipes" then
		f:SetSection("recipes")
	end
	f:Show()
	Advisor.Refresh()
end

function Advisor.Close()
	if recipesTable then
		recipesTable.ClearUndoToast()
	end
	if frame then
		frame:Hide()
	end
	buildToken = buildToken + 1
	buildOpen = false
	ClearReprice()
	if sectionTabs.missing and sectionTabs.missing.Cancel then
		sectionTabs.missing.Cancel()
	end
end

function Advisor.Raise()
	if frame and frame:IsShown() and type(frame.Raise) == "function" then
		frame:Raise()
	end
end

---@return boolean
function Advisor.OpenFromIcon()
	if Advisor.IsShown() then
		Advisor.Raise()
		Agio.Log("info", "prof.advisor", "icon.raise", "Profession icon: the open advisor comes to the front")
		return true
	end
	if Model() and (ProfessionName() ~= "" or Advisor.InOverview()) then
		Advisor.Open()
		if Advisor.IsShown() then
			Agio.Log("info", "prof.advisor", "icon.open", "Profession icon: the advisor opened for the open profession")
			return true
		end
	end
	Agio.Log("warn", "prof.advisor", "icon.nodata", "Profession icon: the advisor cannot open, no profession data")
	Agio.Kit.Notify(T("prof_native_no_data"), "warn")
	return false
end

-- The opening by itself (preference profHubOpenWithProfession, off by default). `autoFor`: the profession it already answered since the
-- game's window opened, so an advisor the player closed stays closed until another profession or a new opening. `autoWaiting`:
-- the game's window opened and the client has not named its profession yet (the next TRADE_SKILL_LIST_UPDATE tries again).
local autoFor, autoWaiting = nil, false

local function AutoOpenOn()
	return Agio.Config ~= nil and Agio.Config.Get("profHubOpenWithProfession") == true and Agio.Modules.Enabled("Agio_Professions")
end

--- Opens the advisor for the profession on screen, once per opening of it. Another player's linked profession never opens it.
function Advisor.TryAutoOpen()
	if not autoWaiting then
		return
	end
	if not AutoOpenOn() then
		autoWaiting = false
		return
	end
	local window = _G.ProfessionsFrame
	local name = ProfessionName()
	if name == "" or not window or not window:IsShown() then
		return
	end
	autoWaiting = false
	if name == autoFor then
		return
	end
	autoFor = name
	local api = _G.C_TradeSkillUI
	if api and type(api.IsTradeSkillLinked) == "function" then
		local ok, linked = Agio.SafeCall("prof.advisor", "auto.linked", api.IsTradeSkillLinked)
		if ok and linked == true then
			Agio.Log("info", "prof.advisor", "auto.skipped", "The advisor does not open by itself: the profession is another player's link")
			return
		end
	end
	if Advisor.IsShown() then
		return
	end
	Advisor.Open()
	Agio.Log("info", "prof.advisor", "auto.open", "The advisor opened with the profession (preference on)", { opened = Advisor.IsShown() })
end

--- The game opened a profession: the advisor follows on the next frame, once the game's window is on screen.
function Advisor.OnProfessionShown()
	if not AutoOpenOn() then
		return
	end
	autoWaiting = true
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0, function()
			Agio.SafeCall("prof.advisor", "auto.open", Advisor.TryAutoOpen)
		end)
	else
		Advisor.TryAutoOpen()
	end
end

--- The game closed its profession window: the next opening counts again.
function Advisor.OnProfessionClosed()
	autoFor, autoWaiting = nil, false
end

--- Runs on the next frame, when the game's window has settled on a page or a profession.
---@param step string
---@param fn fun()
local function NextFrame(step, fn)
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0, function()
			Agio.SafeCall("prof.advisor", step, fn)
		end)
	else
		Agio.SafeCall("prof.advisor", step, fn)
	end
end

--- The game's general page came up: the open advisor asks to choose a profession, and with the preference on a new opening of
--- the game's window opens it on that page.
function Advisor.OnOverviewShown()
	Cache().StartPreload()
	if not Advisor.InOverview() then
		return
	end
	if Advisor.IsShown() then
		Advisor.Refresh()
	elseif autoFor == nil and AutoOpenOn() then
		autoFor = ""
		Advisor.Open()
		Agio.Log("info", "prof.advisor", "auto.open", "The advisor opened on the general page (preference on)", { opened = Advisor.IsShown() })
	end
end

local pagesHooked = false
--- Follows the game's window between its general page and a profession, and closes with it: on that page no trade skill may be
--- open, so TRADE_SKILL_CLOSE does not say it.
local function AttachPages()
	local window = _G.ProfessionsFrame --[[@as table]]
	local page = type(window) == "table" and window.BookPage or nil
	if pagesHooked or type(page) ~= "table" or type(page.HookScript) ~= "function" then
		return
	end
	pagesHooked = true
	page:HookScript("OnShow", function()
		NextFrame("overview.show", Advisor.OnOverviewShown)
	end)
	page:HookScript("OnHide", function()
		NextFrame("overview.hide", function()
			if Advisor.IsShown() and window:IsShown() then
				QueueRefresh(true, true)
			end
		end)
	end)
	window:HookScript("OnHide", function()
		Advisor.OnProfessionClosed()
		Agio.SafeCall("prof.advisor", "window.hide", Advisor.Close)
	end)
end

local function AttachProfessionIcon()
	AttachPages()
	if not Agio.NativeReturn or not _G.ProfessionsFrame then
		return
	end
	Agio.SafeCall("prof.advisor", "icon.attach", function()
		Agio.NativeReturn.Attach({
			key = "prof",
			window = _G.ProfessionsFrame,
			tooltip = function() return T("prof_native_tip") end,
			isOn = function() return Agio.Modules.Enabled("Agio_Professions") end,
			beside = { "MaximizeMinimize" },
			onClick = Advisor.OpenFromIcon,
		})
	end)
end

function Advisor.ForgetSession()
	buildToken = buildToken + 1
	buildOpen = false
	ClearReprice()
	if sectionTabs.missing and sectionTabs.missing.Cancel then
		sectionTabs.missing.Cancel()
	end
	if Model() and Model().ForgetUnknown then
		Model().ForgetUnknown()
	end
	showAll = false
	presets = { rent = false, bags = false, fav = false, sell = false }
	searchQuery = ""
	rows = {}
	Cache().Forget()
	visibleRecipes = 0
	lastSignature = nil
	lastProfession = nil
	priceMode = StoredPriceMode()
	if recipesTable then
		recipesTable.ForgetSession()
	end
	if ui.searchBox and ui.searchBox.SetText then
		ui.searchBox:SetText("")
	end
end

--- Test helper: forgets the built window, so a test never draws in a window built with another test's widgets.
function Advisor.ResetForTests()
	Advisor.Close()
	Advisor.ForgetSession()
	frame, ui, recipesTable = nil, {}, nil
	profPickers, sectionTabs, filterButtons = {}, {}, {}
	refreshSoon = false
	refreshQueued, priceRefreshPending, bagRefreshPending, itemInfoPending = false, false, false, false
	activeSection = "recipes"
	overviewOn = false
	Agio.UI.ProfessionMenu.ResetForTests()
end

function Advisor.ResetLayout()
	if not frame then
		return
	end
	local def = Agio.Theme.Window.SIZES.advisor.def
	frame:SetSize(def[1], def[2])
	Dock(frame)
end

---@return boolean
function Advisor.IsShown()
	return frame ~= nil and frame:IsShown()
end

---@return table[]
function Advisor.GetRows()
	return rows
end

---@param recipeID number|nil
---@return table|nil
function Advisor.GetRow(recipeID)
	if recipeID == nil then
		return nil
	end
	local row = FindRow(recipeID)
	if row then
		return row
	end
	local model = Model()
	if model and type(model.GetCachedRow) == "function" then
		return model.GetCachedRow(recipeID)
	end
	return nil
end

---@return boolean
function Advisor.GetShowAll()
	return showAll
end

---@return string
function Advisor.GetActiveSection()
	return activeSection
end

---@param id string
function Advisor.ShowSection(id)
	local target = NormalizeSection(id)
	if frame and frame.SetSection then
		frame:SetSection(target)
	else
		activeSection = target
	end
end

---@return table
function Advisor.GetQueueMaterials()
	local model = Model()
	local CQ = Agio.CraftQueue
	if not model or type(model.GetQueueMaterials) ~= "function" or not CQ then
		return { leaves = {}, crafts = {}, rows = {}, totalCost = 0, leavesCount = 0 }
	end
	local opts = model.PriceOptions and model.PriceOptions() or {}
	opts.priceMode = priceMode
	return model.GetQueueMaterials(CQ.GetQueue(), opts, function(recipeID)
		return FindRow(recipeID) or (model.GetCachedRow and model.GetCachedRow(recipeID))
	end)
end

---@param itemID number
---@param name string|nil
---@param qty number|nil
---@return boolean
function Advisor.SearchItemInAH(itemID, name, qty)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return false
	end
	if qty ~= nil and (tonumber(qty) or 0) <= 0 then
		return false
	end
	local names = Agio.MODULES and Agio.MODULES.HubNames
	local itemName = (type(name) == "string" and name ~= "") and name
		or (names and type(names.Name) == "function" and names.Name(id))
		or ("i:" .. tostring(id))
	local payload = {
		recipeID = 0,
		name = itemName,
		reagents = {
			{
				itemID = id,
				itemKey = "i:" .. tostring(id),
				name = itemName,
				qty = math.max(1, math.floor(tonumber(qty) or 1)),
			},
		},
	}
	if not (Agio.Events and type(Agio.Events.Emit) == "function") then
		return false
	end
	Agio.Log("info", "prof.advisor", "reagents.item", "Single material search sent to the Auction House", {
		itemID = id,
	})
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", payload)
	if AHIsOpen() and Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(T("adv_search_item_started", itemName), "info")
	end
	return true
end

--- Searches several materials at the Auction House at once (the material list's general search).
---@param reagents table[] { itemID, itemKey, name, qty }
---@param name string|nil what the search is for
---@return boolean sent
function Advisor.SearchReagentsInAH(reagents, name)
	if not AHIsOpen() then
		Agio.Log("warn", "prof.advisor", "reagents.refused", "Materials search refused: the Auction House is closed", { materials = #reagents })
		Agio.Kit.Notify(T("adv_search_ah_closed"), "warn")
		return false
	end
	Agio.Log("info", "prof.advisor", "reagents.search", "Materials search sent to the Auction House", { materials = #reagents })
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", { recipeID = 0, name = name, reagents = reagents })
	Agio.Kit.Notify(T("adv_search_started", #reagents), "info")
	return true
end

---@param text string|nil
function Advisor.SetSearch(text)
	searchQuery = NormalizeQuery(text)
	if recipesTable then
		recipesTable.ResetScroll()
	end
	if ui.searchBox and ui.searchBox.GetText and ui.searchBox.SetText then
		local cur = NormalizeQuery(ui.searchBox:GetText())
		if cur ~= searchQuery then
			ui.searchBox:SetText(tostring(text or ""))
		end
	end
	Render()
end

local function OnPriceUpdate()
	if not frame or not frame:IsShown() or priceRefreshPending then
		return
	end
	priceRefreshPending = true
	local function Flush()
		priceRefreshPending = false
		if frame and frame:IsShown() then
			QueueRefresh(true)
		end
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(0.3, Flush)
	else
		Flush()
	end
end

local function OnBagUpdate()
	if not frame or not frame:IsShown() then
		return
	end
	if recipesTable then
		recipesTable.InvalidateMaxCrafts()
	end
	if bagRefreshPending then
		return
	end
	bagRefreshPending = true
	local function Flush()
		bagRefreshPending = false
		if frame and frame:IsShown() and activeSection == "recipes" then
			Render()
		end
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0.1, function()
			Agio.SafeCall("prof.advisor", "bag.flush", Flush)
		end)
	else
		Flush()
	end
end

local function OnItemInfoReady(success)
	if success == false then
		return
	end
	if not frame or not frame:IsShown() or itemInfoPending then
		return
	end
	itemInfoPending = true
	local function Flush()
		itemInfoPending = false
		if not frame or not frame:IsShown() then
			return
		end
		if activeSection == "materials" and sectionTabs.materials and type(sectionTabs.materials.Refresh) == "function" then
			sectionTabs.materials.Refresh()
		elseif activeSection == "recipes" then
			if sectionTabs.queueAside and type(sectionTabs.queueAside.RefreshAside) == "function" then
				sectionTabs.queueAside.RefreshAside()
			end
			Render()
		end
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0.2, function()
			Agio.SafeCall("prof.advisor", "iteminfo.flush", Flush)
		end)
	else
		Flush()
	end
end

Cache().SetBusy(function()
	return buildOpen
end)

local prewarmStarted = false
local function StartPrewarm()
	if prewarmStarted then
		return
	end
	prewarmStarted = true
	local model = Model()
	if model and model.RunPrewarm then
		model.RunPrewarm({
			{ name = "advisor.frame", run = function(done)
				Advisor.Prewarm()
				done()
			end },
		})
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function(_, _, success)
		OnItemInfoReady(success)
	end)
	Agio.Events.RegisterWoWEvent("BAG_UPDATE_DELAYED", OnBagUpdate)
	Agio.Events.RegisterWoWEvent("BAG_UPDATE", OnBagUpdate)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_SHOW", function()
		AttachProfessionIcon()
		if frame and frame:IsShown() then
			Agio.SafeCall("prof.advisor", "event.show", QueueRefresh, true, true)
		end
		Agio.SafeCall("prof.advisor", "event.show.preload", Cache().StartPreload)
		Agio.SafeCall("prof.advisor", "event.show.auto", Advisor.OnProfessionShown)
	end)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_CLOSE", function()
		-- Closed behind the game's general page: the game's window stays, and so does the advisor.
		if Advisor.InOverview() then
			return
		end
		Advisor.OnProfessionClosed()
		Agio.SafeCall("prof.advisor", "event.close", Advisor.Close)
	end)
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName == "Blizzard_Professions" then
			AttachProfessionIcon()
		end
	end)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_LIST_UPDATE", function()
		if frame and frame:IsShown() then
			QueueRefresh()
		end
		Agio.SafeCall("prof.advisor", "event.list.auto", Advisor.TryAutoOpen)
	end)
	local function OnHouseChange()
		Agio.SafeCall("prof.advisor", "event.house", function()
			QueueRefresh(true)
		end)
	end
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", OnHouseChange)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnHouseChange)
	if _G.IsLoggedIn and _G.IsLoggedIn() then
		StartPrewarm()
	else
		Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", StartPrewarm)
	end
end

if Agio.Events and Agio.Events.On then
	local cfgEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
	Agio.Events.On(cfgEvent, function(key)
		if type(key) == "string" and key == PRICE_MODE_KEY then
			priceMode = StoredPriceMode()
			RefreshFilterButtons()
		end
		if frame and frame:IsShown() and type(key) == "string" and key:sub(1, 7) == "profHub" then
			lastSignature = nil
			QueueRefresh(true)
		end
	end)
	Agio.Events.On(cfgEvent, function(key)
		if type(key) == "string" and (key == "profColumns" or key == "profColumnOrder" or key == "profColumnAlign") and frame and frame:IsShown() then
			if recipesTable then
				recipesTable.LayoutHeader()
			end
			Render()
		end
	end)
	Agio.Events.On("PRICE_HISTORY_CHANGED", OnPriceUpdate)
	local infoEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED"
	Agio.Events.On(infoEvent, function()
		OnItemInfoReady(true)
	end)
	if Agio.CraftQueue and Agio.CraftQueue.CHANGED_EVENT then
		Agio.Events.On(Agio.CraftQueue.CHANGED_EVENT, function()
			if not frame then
				return
			end
			if sectionTabs.queueAside and type(sectionTabs.queueAside.OnQueueChanged) == "function" then
				sectionTabs.queueAside.OnQueueChanged()
			end
			if activeSection == "recipes" and frame:IsShown() then
				Render()
			end
			local mtab = sectionTabs.materials
			if mtab and type(mtab.OnQueueChanged) == "function" then
				mtab:OnQueueChanged()
			end
			UpdateHeader()
			UpdateStatus()
			if frame.nav and type(frame.nav.Refresh) == "function" then
				frame.nav:Refresh()
			end
		end)
	end
	if Agio.Characters and Agio.Characters.PROFESSIONS_EVENT then
		Agio.Events.On(Agio.Characters.PROFESSIONS_EVENT, function()
			if not frame then
				return
			end
			if activeSection == "alts" and sectionTabs.alts and type(sectionTabs.alts.Refresh) == "function" then
				sectionTabs.alts:Refresh()
			end
			UpdateHeader()
		end)
	end
end

Agio.Modules.Register({
	key = "prof",
	addon = "Agio_Professions",
	ns = "prof",
	slash = {
		{
			name = "disenchant",
			helpKey = "slash_disenchant",
			handler = function()
				local win = Agio.UI and Agio.UI.DisenchantWindow
				if win and type(win.Open) == "function" then
					win.Open()
				end
				return nil
			end,
		},
	},
	configPage = {
		key = "prof",
		labelKey = "cfg_mod_prof",
		descKey = "cfg_desc_prof",
		order = 40,
		build = function(ctx) return Agio.UI.ConfigPages.Professions.Create(ctx) end,
	},
	schema = {
		Agio.ConfigSchema.Field("profHubAHFeePct", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.PROFESSIONS, 0),
		Agio.ConfigSchema.Field("profHubMinDataAgeDays", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.PROFESSIONS, 7),
		Agio.ConfigSchema.Field("profHubPriceMode", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.PROFESSIONS, "min", { choices = { "market", "min" } }),
		Agio.ConfigSchema.Field("profHubOpenWithProfession", Agio.Enums.ConfigKind.BOOLEAN, Agio.Enums.ConfigPage.PROFESSIONS, false),
		Agio.ConfigSchema.Field("profColumns", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultVisible("prof"), { booleanMap = true }),
		Agio.ConfigSchema.Field("profColumnOrder", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultOrder("prof")),
		Agio.ConfigSchema.Field("profColumnAlign", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultAlign("prof")),
		Agio.ConfigSchema.Field("profQueue", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profBought", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profRecipes", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profMatChecked", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profFavorites", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profIgnored", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("disenchantHidden", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
	},
})

Agio.Modules.RegisterMinimapMenuEntry({
	key = "prof",
	ns = "prof",
	labelKey = "menu_professions",
	icon = "menu_professions",
	order = 50,
	onClick = Advisor.Open,
})

return Advisor
