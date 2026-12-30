-- Configuration window: Data page: the owned-stock sources that count, the disenchant learning, log tools and the
-- read-only market data status. The addon version is on the About page (ConfigAbout.lua).
-- Built by ConfigWindow through ConfigPages.Data.Create(ctx): `ctx` carries the window helpers (theme,
-- texts, the page builder, the control syncers, the in-window confirmation); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Data = Page

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT, LayoutPage, Theme, configControlSyncers = ctx.CT, ctx.LayoutPage, ctx.Theme, ctx.configControlSyncers
	-- Market data status of the Datos page (docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md). It only reports
	-- Agio.PriceEngine.GetAvailability and never writes a preference. When the engine cannot answer, every source counts
	-- as unavailable, so nothing is shown as present without a real source.
	local MARKET_NOTES = {
		{ flag = "typical", key = "cfg_mkt_market_na" },
		{ flag = "demand", key = "cfg_mkt_demand_na" },
		{ flag = "longTerm", key = "cfg_mkt_hist_na" },
	}

	-- The owned-stock sources of the `inventorySources` preference, in row order (docs/spec/01-CORE-API.md section 5).
	local INVENTORY_SOURCES = {
		{ name = "bags", labelKey = "cfg_inv_src_bags" },
		{ name = "bank", labelKey = "cfg_inv_src_bank" },
		{ name = "mail", labelKey = "cfg_inv_src_mail" },
		{ name = "auction", labelKey = "cfg_inv_src_auction" },
	}

	-- The price download choices (`priceDownload`, Core/PriceDownload.lua): the range, the items and the houses. The labels of the
	-- ranges are their own keys (the same text in both languages).
	local RANGE_OPTIONS = {
		{ value = "none", labelKey = "cfg_pd_range_none" },
		{ value = "1D", labelKey = "cfg_pd_range_1d" },
		{ value = "7D", labelKey = "cfg_pd_range_7d" },
		{ value = "14D", labelKey = "cfg_pd_range_14d" },
		{ value = "30D", labelKey = "cfg_pd_range_30d" },
		{ value = "60D", labelKey = "cfg_pd_range_60d" },
		{ value = "90D", labelKey = "cfg_pd_range_90d" },
	}
	local ITEM_OPTIONS = {
		{ value = "own", labelKey = "cfg_pd_items_own" },
		{ value = "all", labelKey = "cfg_pd_items_all" },
	}

	-- The data retention choices (`dataRetention`, Core/DataRetention.lua): how long Accounting and Farm keep their records.
	local RETENTION_OPTIONS = {
		{ value = "30D", labelKey = "cfg_ret_30d" },
		{ value = "60D", labelKey = "cfg_ret_60d" },
		{ value = "90D", labelKey = "cfg_ret_90d" },
		{ value = "180D", labelKey = "cfg_ret_180d" },
		{ value = "365D", labelKey = "cfg_ret_365d" },
		{ value = Agio.DataRetention.FOREVER, labelKey = "cfg_ret_forever" },
	}

	-- Writes the whole priceDownload table with one field changed: the other fields keep their saved values.
	local function WritePriceDownload(change)
		local v = Agio.Config.Get("priceDownload")
		local nextValue = {
			version = v.version,
			historyRange = v.historyRange,
			historyItems = v.historyItems,
			houses = { neutral = v.houses.neutral, other = v.houses.other },
		}
		change(nextValue)
		Agio.Config.Set("priceDownload", nextValue)
	end

	-- The data retention block: the segmented choice of how long Accounting and Farm keep their records. Shown on the Data page
	-- only while one of those modules is registered (Agio.Modules.Has, the gate the Auction House page uses); it is not Agio Sync's.
	local function BuildRetentionBlock(b)
		local options = {}
		for i, o in ipairs(RETENTION_OPTIONS) do
			options[i] = { value = o.value, label = CT(o.labelKey) }
		end
		-- The label names only the modules that are registered: Accounting, Farm, or both.
		local keepKey = "cfg_ret_keep_both"
		if not Agio.Modules.Has("farm") then
			keepKey = "cfg_ret_keep_accounting"
		elseif not Agio.Modules.Has("accounting") then
			keepKey = "cfg_ret_keep_farm"
		end
		b.Section(CT("cfg_sec_retention"), nil, "cfg_sec_retention")
		b.Seg(CT(keepKey), "dataRetention", options,
			function() return Agio.Config.Get("dataRetention") end,
			function(v) Agio.Config.Set("dataRetention", v) end,
			{ hint = CT("cfg_ret_hint") })
	end

	-- The price download block. It is shown only while Agio Sync is present: Agio Sync is what downloads the history. The
	-- estimate is the memory cost of the current choice, in its two parts (approximate, from the constants of
	-- Core/PriceDownload.lua); a history below 1 MB reads "<1 MB".
	local function BuildPriceDownloadBlock(b)
		local function Estimate()
			local r = Agio.PriceDownload.EstimateRoundedParts(Agio.Config.Get("priceDownload"))
			if r.historyBelowMB then
				return CT("cfg_pd_estimate_low", r.pricesMB)
			end
			return CT("cfg_pd_estimate", r.pricesMB, r.historyMB)
		end
		local ranges, rangeLabels, itemOptions = {}, {}, {}
		for i, o in ipairs(RANGE_OPTIONS) do
			ranges[i] = o.value
			rangeLabels[o.value] = CT(o.labelKey)
		end
		for i, o in ipairs(ITEM_OPTIONS) do
			itemOptions[i] = { value = o.value, label = CT(o.labelKey) }
		end

		b.Section(CT("cfg_sec_price_download"), nil, "cfg_sec_price_download")
		b.Select(CT("cfg_pd_history"), "priceDownload", ranges, function(v) return rangeLabels[v] end,
			function() return Agio.Config.Get("priceDownload").historyRange end,
			function(v) WritePriceDownload(function(t) t.historyRange = v end) end,
			{ hintFn = Estimate, width = 120 })
		b.Seg(CT("cfg_pd_items"), "priceDownload", itemOptions,
			function() return Agio.Config.Get("priceDownload").historyItems end,
			function(v) WritePriceDownload(function(t) t.historyItems = v end) end)
		-- The player's own faction house is always downloaded: shown checked and locked, and not in the table.
		b.Check(CT("cfg_pd_house_own"), "priceDownload", function() return true end, function() end, { locked = true })
		b.Check(CT("cfg_pd_house_neutral"), "priceDownload",
			function() return Agio.Config.Get("priceDownload").houses.neutral == true end,
			function(v) WritePriceDownload(function(t) t.houses.neutral = v == true end) end)
		b.Check(CT("cfg_pd_house_other"), "priceDownload",
			function() return Agio.Config.Get("priceDownload").houses.other == true end,
			function(v) WritePriceDownload(function(t) t.houses.other = v == true end) end)
		b.Note(CT("cfg_pd_applies"))
	end

	local function ReadMarketAvailability()
		local none = { provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false }
		local PE = Agio.PriceEngine
		if not (PE and type(PE.GetAvailability) == "function") then
			return none
		end
		local ok, av = Agio.SafeCall("config", "market.availability", PE.GetAvailability)
		if ok and type(av) == "table" then
			return av
		end
		return none
	end

	-- Age phrase of a data source ("data from 3 days ago"), or nil when its age is unknown.
	local function MarketAgePhrase(days)
		days = tonumber(days)
		if not days then
			return nil
		end
		days = math.max(0, math.floor(days))
		if days == 0 then
			return CT("cfg_mkt_age_today")
		end
		if days == 1 then
			return CT("cfg_mkt_age_one")
		end
		return CT("cfg_mkt_age_many", days)
	end

	-- Stacked text lines in one tracked row. Every visible line wraps at the row width and is measured with its own
	-- height; the row is resized to the sum, and again on font or size changes (Theme.OnFontsChanged, OnSizeChanged).
	-- `specs` lists { role, size } per line. Returns the FontStrings in order and the Layout function.
	local function TextLines(b, page, key, tracked, specs)
		local box = CreateFrame("Frame", nil, page)
		box:SetHeight(40)
		b.Track(box, 40)
		local entry = tracked[#tracked]

		local lines = {}
		for i = 1, #specs do
			local fs = Theme.CreateText(box, specs[i][1], specs[i][2])
			fs:SetJustifyH("LEFT")
			fs:SetWordWrap(true)
			lines[i] = fs
		end

		-- Wrapped height of a line at its current width; the base size stands in when the client cannot measure.
		local function MeasureLine(fs)
			local h = nil
			if type(fs.GetStringHeight) == "function" then
				local ok, v = Agio.SafeCall("config", "lines.lineHeight", fs.GetStringHeight, fs)
				if ok then h = tonumber(v) end
			end
			if not h or h <= 0 then
				h = (fs._twBaseSize or 11) * 1.6
			end
			return math.ceil(h)
		end

		-- Stacks the visible lines under each other at the box width and resizes the tracked row of the page.
		local laying = false
		local function Layout()
			if laying then return end
			laying = true
			local w = math.max(120, (box:GetWidth() or 0) - 24)
			local y = 6
			for i = 1, #lines do
				local fs = lines[i]
				if fs:IsShown() then
					fs:ClearAllPoints()
					fs:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -y)
					fs:SetWidth(w)
					y = y + MeasureLine(fs) + 6
				end
			end
			local boxH = y + 4
			box:SetHeight(boxH)
			entry.h = boxH
			LayoutPage(key)
			laying = false
		end

		Theme.OnFontsChanged(Layout)
		box:SetScript("OnSizeChanged", function()
			Theme.Window.Resized(box, "config.data.layout", Layout)
		end)
		return lines, Layout
	end

	-- =========================================================================
	-- The provider line of the market status: whether the data provider (Agio Sync) is detected, the age of its data and the
	-- state of its app. Shared with the Arbitrage page ("Agio Sync" status), which calls Page.ProviderLine.
	local function ProviderLine(av)
		-- The app's state text comes from Agio.Sync (its presence decision is made there, not here).
		local syncCore = Agio and Agio.Sync
		local syncState = syncCore and type(syncCore.State) == "function" and syncCore.State() or nil
		local appTag = ""
		if type(syncState) == "table" then
			if syncState.state == "running" then
				appTag = CT("cfg_mkt_app_running")
			elseif syncState.state == "error" then
				appTag = CT("cfg_mkt_app_error")
			elseif syncState.state == "stopped" then
				appTag = CT("cfg_mkt_app_stopped")
			end
		end
		if av.provider == true then
			local age = MarketAgePhrase(av.providerAgeDays)
			if av.providerSource == "web_prices" then
				local label = (Agio and Agio.PriceEngine and Agio.PriceEngine.SourceLabel and Agio.PriceEngine.SourceLabel("web_prices")) or "Web download"
				return age and CT("cfg_mkt_web_yes", label, age) or CT("cfg_mkt_web_yes_plain", label)
			end
			local base = age and CT("cfg_mkt_provider_yes", age) or CT("cfg_mkt_provider_yes_plain")
			return base .. appTag
		end
		return CT("cfg_mkt_provider_no") .. appTag
	end
	Page.ProviderLine = function()
		return ProviderLine(ReadMarketAvailability())
	end

	-- Market data block (Datos page): read-only status, re-measured on every size and font change
	-- =========================================================================
	local function BuildMarketStatusBlock(b, page, key, tracked)
		b.Section(CT("cfg_sec_market"), nil, "cfg_sec_market")
		-- provider, history, one note per missing source, optional external-app notice, the explanation
		local specs = { { "text", 11 }, { "text", 11 } }
		for _ = 1, #MARKET_NOTES do
			specs[#specs + 1] = { "text", 11 }
		end
		specs[#specs + 1] = { "text", 11 }
		specs[#specs + 1] = { "dim", 10 }
		local lines, Layout = TextLines(b, page, key, tracked, specs)
		local providerFS, historyFS, extFS, explainFS = lines[1], lines[2], lines[#lines - 1], lines[#lines]
		local noteFS = {}
		for i = 1, #MARKET_NOTES do
			noteFS[i] = lines[2 + i]
		end

		-- Reads the engine and shows the provider and history lines, plus one unavailability note per missing source.
		local function Refresh()
			local av = ReadMarketAvailability()
			providerFS:SetText(ProviderLine(av))
			if av.pricebookHistory == true then
				if av.historySource == "web_prices" then
					local label = (Agio and Agio.PriceEngine and Agio.PriceEngine.SourceLabel and Agio.PriceEngine.SourceLabel("web_prices")) or "Web download"
					historyFS:SetText(CT("cfg_mkt_history_web", label))
				else
					historyFS:SetText(CT("cfg_mkt_history_yes"))
				end
			else
				historyFS:SetText(CT("cfg_mkt_history_no"))
			end
			local anyNote = false
			for i = 1, #MARKET_NOTES do
				local note = MARKET_NOTES[i]
				local missing = av[note.flag] ~= true
				noteFS[i]:SetText(CT(note.key))
				noteFS[i]:SetShown(missing)
				anyNote = anyNote or missing
			end
			local showExtNoApp = av.externalDetected == true and av.externalHasData ~= true
			extFS:SetText(CT("cfg_mkt_external_no_app"))
			extFS:SetShown(showExtNoApp)
			explainFS:SetText(CT("cfg_mkt_explain"))
			explainFS:SetShown(anyNote)
			Layout()
		end

		configControlSyncers[#configControlSyncers + 1] = Refresh
		Refresh()
	end

	-- =========================================================================
	-- Disenchant block (Datos page): the groups with measured data of the current build, and Borrar (proposal decision 14).
	-- It holds no preference: Borrar is an action on the learned samples (AgioDisenchantDB), with a confirmation here.
	-- =========================================================================
	local function BuildDisenchantBlock(b, page)
		local Learning = Agio.DisenchantLearning
		local EVENTS = (Agio.Contracts and Agio.Contracts.EVENTS) or {}

		b.Section(CT("cfg_dis_title"), nil, "cfg_dis_title")
		local clearBtn
		local r = b.ControlRow(CT("cfg_dis_groups", 0), function(row)
			clearBtn = ctx.SmallButton(row, CT("cfg_dis_clear"), function()
				local s = Learning.Summary()
				ctx.Confirm(CT("cfg_dis_clear_title"), CT("cfg_dis_clear_msg", s.groups, s.disenchants), CT("cfg_dis_clear"),
					function()
						Learning.Clear()
						Agio.Kit.Notify(CT("cfg_dis_clear_toast"), "success")
					end)
			end)
			return { clearBtn }
		end)

		-- Borrar is disabled (greyed) while no group is stored, as the Objetos block does when nothing is stored.
		local function Refresh()
			local s = Learning.Summary()
			r.txt:SetText(CT("cfg_dis_groups", s.measuredGroups))
			clearBtn:SetEnabled(s.groups > 0)
			clearBtn:SetAlpha(s.groups > 0 and 1 or 0.45)
		end

		-- The block follows the learning while its page is on screen (the events are ignored while the window is hidden).
		local function OnDisenchantEvent()
			if page:IsVisible() then
				Refresh()
			end
		end
		configControlSyncers[#configControlSyncers + 1] = Refresh
		if Agio.Events and Agio.Events.On then
			Agio.Events.On(EVENTS.DISENCHANT_RECORDED or "DISENCHANT_RECORDED", OnDisenchantEvent)
			Agio.Events.On(EVENTS.DISENCHANT_CLEARED or "DISENCHANT_CLEARED", OnDisenchantEvent)
		end
		page:HookScript("OnShow", Refresh)
		Refresh()
	end

	-- The log of a development build, inline in the Datos page: Abrir registro shows the last lines of Agio.GetLogs in a
	-- read-only box under the row, Cerrar registro hides it, and Limpiar registro clears the log (the box is refreshed).
	local LOG_LINES_SHOWN = 120
	local LOG_BOX_H = 200

	-- The last LOG_LINES_SHOWN entries of the log, one line each: "#seq [level][module.event] [op] message (ms)".
	local function FormatLogLines()
		local logs = Agio.GetLogs()
		local lines = {}
		local start = math.max(1, #logs - LOG_LINES_SHOWN + 1)
		for i = start, #logs do
			local e = logs[i]
			local opTxt = e.op and (" [" .. tostring(e.op) .. "]") or ""
			local durTxt = e.duration and (" (" .. tostring(e.duration) .. "ms)") or ""
			lines[#lines + 1] = string.format("#%d [%s][%s.%s]%s %s%s",
				e.seq or 0, tostring(e.level), tostring(e.module), tostring(e.event), opTxt, tostring(e.message), durTxt)
		end
		return table.concat(lines, "\n")
	end

	-- The log row (label Registro, Abrir registro and Limpiar registro) and, under it, the box of the lines. The box is
	-- tracked with height 0 while it is closed, so the page does not leave a gap.
	local function BuildLogBlock(api, page, key)
		local open = false
		local openBtn, logText, entry
		local function Refresh()
			if open then logText:SetText(FormatLogLines()) end
		end
		local function SetOpen(v)
			open = v
			openBtn:SetText(CT(open and "cfg_close_log" or "cfg_open_log"))
			entry.frame:SetShown(open)
			entry.h = open and LOG_BOX_H or 0
			if open then Refresh() end
			LayoutPage(key)
		end

		api.ControlRow(CT("cfg_log_tools"), function(row)
			openBtn = ctx.SmallButton(row, CT("cfg_open_log"), function() SetOpen(not open) end)
			local clearBtn = ctx.SmallButton(row, CT("cfg_clear_log"), function()
				Agio.ClearLog()
				Agio.Kit.Notify(CT("cfg_log_cleared"), "success")
				Refresh()
			end)
			return { openBtn, clearBtn }
		end)

		local box = Theme.Panels.Create(page, "inset")
		box:SetHeight(LOG_BOX_H)
		local scroll = Theme.Panels.CreateScrollFrame(box)
		scroll:SetPoint("TOPLEFT", 6, -6)
		scroll:SetPoint("BOTTOMRIGHT", -24, 6)
		logText = CreateFrame("EditBox", nil, scroll)
		logText:SetMultiLine(true)
		logText:SetAutoFocus(false)
		logText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
		Theme.Text.Apply(logText, "text", 10)
		logText:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		scroll:SetScrollChild(logText)
		box:SetScript("OnSizeChanged", function(_, w) logText:SetWidth(math.max(40, (w or 0) - 40)) end)
		entry = api.Track(box, 0)
		box:Hide()
	end

	local pages = {}

	pages["data"] = function(b, page, tracked)
		local key = "data"

		-- The owned stock sources that count toward Agio.Inventory (the core's preference: it works without any module).
		-- Each switch writes the whole map, so the other names keep their values.
		local function SetInventorySource(name, on)
			local sources = {}
			for n, v in pairs(Agio.Config.Get("inventorySources")) do
				sources[n] = v
			end
			sources[name] = on == true
			Agio.Config.Set("inventorySources", sources)
		end

		b.Section(CT("cfg_sec_inventory"), nil, "cfg_sec_inventory")
		local items = {}
		for i, src in ipairs(INVENTORY_SOURCES) do
			items[i] = {
				label = CT(src.labelKey),
				getFn = function() return Agio.Config.Get("inventorySources")[src.name] == true end,
				setFn = function(v) SetInventorySource(src.name, v) end,
			}
		end
		b.Chips(CT("cfg_inv_count"), "inventorySources", items, { hint = CT("cfg_inv_count_help") })

		if Agio.Modules.Has("accounting") or Agio.Modules.Has("farm") then
			BuildRetentionBlock(b)
		end

		if Agio.Sync ~= nil and Agio.Sync.IsPresent() == true then
			BuildPriceDownloadBlock(b)
		end

		b.Custom(function(api)
			BuildDisenchantBlock(api, page)
		end, CT("cfg_dis_title"), nil)

		b.Custom(function(api)
			BuildMarketStatusBlock(api, page, key, tracked)
		end, CT("cfg_sec_market"), nil)

		-- The log section: the debug mode in every build (off by default); the log viewer (its rows and the box of the lines)
		-- in a development build only (Agio.DEV_MODE, DevMode.lua).
		b.Section(CT("cfg_sec_log"), nil, "cfg_sec_log")
		b.Toggle(CT("cfg_debug_title"), "debugLogEnabled",
			function() return Agio.Config.Get("debugLogEnabled") == true end,
			function(v) Agio.Config.Set("debugLogEnabled", v == true) end,
			{ hint = CT("cfg_debug_desc") })
		if Agio.DEV_MODE == true then
			b.Custom(function(api)
				BuildLogBlock(api, page, key)
			end, CT("cfg_log_tools"), nil)
		end
	end

	return { pages = pages }
end

return Page
