-- Arbitrage page of the configuration window, owned by Agio_Deals: one column of sections. The General sections come
-- first: the section "AGIO SYNC" with the status line of Agio Sync (whether the app is running and the age of its data),
-- read from the same helper the Datos page
-- uses (ctx.SyncStatusText); then the arbitrage options: "DIRECTIONS" (each direction on or off, at least one stays on),
-- "ON OPEN" (the direction and the type the window shows when it opens) and "FILTERS" (only items with sales). The window
-- reads these preferences (dealsDirections, dealsOpenDirection, dealsOpenKind, dealsOnlyWithSales) and reacts to CONFIG_CHANGED.
-- "Columnas": the columns of the arbitrage window (Agio_Deals/UI/DealsWindow.lua) through the shared block
-- (ctx.ConfigColumns). The module registers the page (Deals.lua, configPage "deals") with `build`, which calls
-- Create. The page is listed while Agio_Deals is loaded;
-- its module switch is in the header. The page's own texts are in the "deals" string namespace (T); the shared texts come
-- from ctx.CT. `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

Agio.Strings.Register("deals", {
	cfg_sec_deals_sync = { es = "AGIO SYNC", en = "AGIO SYNC" },
	cfg_deals_sync_label = { es = "Estado de Agio Sync", en = "Agio Sync status" },
	cfg_sec_deals_dirs = { es = "DIRECCIONES", en = "DIRECTIONS" },
	cfg_deals_dir_last = { es = "Al menos una dirección debe quedar activa.", en = "At least one direction must stay on." },
	cfg_deals_no_faction = { es = "No se conoce la facción del personaje: las direcciones no están disponibles.", en = "The character's faction is not known: the directions are not available." },
	cfg_sec_deals_open = { es = "AL ABRIR", en = "ON OPEN" },
	cfg_deals_open_dir = { es = "Dirección al abrir", en = "Direction on open" },
	cfg_deals_open_kind = { es = "Mostrar primero", en = "Show first" },
	cfg_sec_deals_filters = { es = "FILTROS", en = "FILTERS" },
	cfg_deals_only_sales = { es = "Solo objetos que se venden", en = "Only items that sell" },
	cfg_deals_dir_help = { es = "Apágala para no ver los objetos de esta dirección.", en = "Turn it off to hide the items of this direction." },
	cfg_deals_open_dir_help = { es = "Dirección que se muestra al abrir la ventana.", en = "The direction shown when the window opens." },
	cfg_deals_sync_on = { es = "Conectado", en = "Connected" },
	cfg_deals_sync_running = { es = "Agio Sync está activo y tu app responde.", en = "Agio Sync is on and your app answers." },
	cfg_deals_sync_off = { es = "App cerrada", en = "App closed" },
	cfg_deals_sync_error = { es = "Error", en = "Error" },
	cfg_deals_only_help = { es = "Oculta los objetos que no se venden.", en = "Hides the items that do not sell." },
})

local function T(key, ...)
	return Agio.Strings.T("deals", key, ...)
end

local Page = {}
Agio.UI.ConfigPages.Deals = Page

local LOG = "deals"

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT, Theme = ctx.CT, ctx.Theme
	local pages = {}

	-- The Agio Sync status: the provider line of the Datos page (state of the app, data age), read again on every sync.
	local function StatusText()
		return ctx.SyncStatusText()
	end

	-- The badge of the status: whether the Agio Sync app is running.
	local function StatusBadge()
		local state = Agio.Sync and Agio.Sync.State and Agio.Sync.State().state
		if state == "running" then
			return T("cfg_deals_sync_on"), "good"
		elseif state == "error" then
			return T("cfg_deals_sync_error"), "bad"
		end
		return T("cfg_deals_sync_off"), "warn"
	end

	-- What the status means: the app answers, or the provider line that says what is missing.
	local function StatusHint()
		local _, tone = StatusBadge()
		return tone == "good" and T("cfg_deals_sync_running") or StatusText()
	end

	-- The label of a direction as a text of this page: Agio's fonts have the prototype's arrow, so it needs no texture.
	local function DirectionText(dir)
		return (Agio.Deals.Strings.DirectionLabel(dir):gsub("|T.-|t", "›"))
	end

	-- The directions the player has, with the rules of Agio_Deals (Model.Directions: empty while the faction house is not
	-- known). The preference map dealsDirections is read on every call, so the controls follow it.
	local function ArbModel()
		return Agio.Deals.Model
	end

	local function Prefs()
		return Agio.Config.Get("dealsDirections")
	end

	-- The only direction on is locked: its switch is greyed out (the window always keeps one direction).
	local function Locked(key)
		local prefs = Prefs()
		return ArbModel().DirectionOn(prefs, key) and not ArbModel().CanDisableDirection(prefs, key)
	end

	-- Turns one direction on or off. The last one on is never turned off (the switch is greyed out; this is the same rule).
	local function SetDirectionOn(key, on)
		local prefs = Prefs()
		local map = {}
		for name, value in pairs(prefs) do
			map[name] = value
		end
		if on ~= true and not ArbModel().CanDisableDirection(map, key) then
			Agio.Log("warn", LOG, "config.direction_refused", "The last arbitrage direction cannot be turned off", { key = key })
			return
		end
		map[key] = on == true
		Agio.Config.Set("dealsDirections", map)
	end

	local function DirectionByKey(dirs, key)
		for _, dir in ipairs(dirs) do
			if dir.key == key then
				return dir
			end
		end
		return nil
	end

	-- The General sections, first on the page: the Agio Sync status, the directions, the open state and the filters.
	local function GeneralSection(b, page)
		b.Section(T("cfg_sec_deals_sync"), nil, "cfg_sec_deals_sync")
		b.Status(T("cfg_deals_sync_label"), StatusBadge, { hintFn = StatusHint })

		local ARB = Agio.Deals
		local dirs = ArbModel().Directions()

		-- 1. Directions: one switch per direction, labelled as the window labels it ("Blackwater > Horda", with the arrow texture).
		b.Section(T("cfg_sec_deals_dirs"), nil, "cfg_sec_deals_dirs")
		if #dirs == 0 then
			b.Note(T("cfg_deals_no_faction"))
		end
		for _, dir in ipairs(dirs) do
			local key = dir.key
			b.Toggle(DirectionText(dir), "dealsDirections",
				function() return ArbModel().DirectionOn(Prefs(), key) end,
				function(v) SetDirectionOn(key, v) end,
				{
					enabledFn = function() return not Locked(key) end,
					hintFn = function()
						if Locked(key) then
							return T("cfg_deals_dir_last")
						end
						return T("cfg_deals_dir_help")
					end,
				})
		end

		-- 2. On open: the direction shown when the window opens (an off direction cannot be chosen), and the type.
		b.Section(T("cfg_sec_deals_open"), nil, "cfg_sec_deals_open")
		if #dirs > 0 then
			local values = {}
			for i, dir in ipairs(dirs) do
				values[i] = dir.key
			end
			b.Select(T("cfg_deals_open_dir"), "dealsOpenDirection", values,
				function(v)
					local dir = DirectionByKey(dirs, v)
					return dir and DirectionText(dir) or v
				end,
				function()
					local enabled = ArbModel().EnabledDirections(dirs, Prefs())
					return ArbModel().OpenDirection(enabled, Agio.Config.Get("dealsOpenDirection")).key
				end,
				function(v) Agio.Config.Set("dealsOpenDirection", v) end,
				{ isEnabledFn = function(v) return ArbModel().DirectionOn(Prefs(), v) end, hint = T("cfg_deals_open_dir_help"), width = 220 })
		end
		b.Seg(T("cfg_deals_open_kind"), "dealsOpenKind", {
			{ value = "components", label = ARB.Strings.T("kind_components") },
			{ value = "equipment", label = ARB.Strings.T("kind_equipment") },
			{ value = "others", label = ARB.Strings.T("kind_others") },
		},
			function() return ArbModel().OpenKind(Agio.Config.Get("dealsOpenKind")) end,
			function(v) Agio.Config.Set("dealsOpenKind", v) end)

		-- 3. Filters: the window lists only the items that have sales in the destination house.
		b.Section(T("cfg_sec_deals_filters"), nil, "cfg_sec_deals_filters")
		b.Toggle(T("cfg_deals_only_sales"), "dealsOnlyWithSales",
			function() return Agio.Config.Get("dealsOnlyWithSales") == true end,
			function(v) Agio.Config.Set("dealsOnlyWithSales", v) end, { hint = T("cfg_deals_only_help") })
	end

	-- Columns of the arbitrage window (Core/GridColumns.lua "deals"): the item column is fixed and locked first.
	local function DealsGridSpec()
		local GC = Agio.GridColumns
		return {
			gridId = "deals",
			label = CT("cfg_cols_label_deals"),
			labelOf = function(labelKey) return Agio.Strings.T("deals", labelKey) end,
			samples = ctx.ConfigColumns.SampleRows(GC.FixedKey("deals"), CT("cfg_cols_sample_name"), GC.DefaultOrder("deals")),
		}
	end

	-- The block's height is the track's height of its row; a font change re-stacks the page ("deals").
	local function ColumnsSection(b, page)
		b.Section(CT("cfg_sec_columns"), true, "cfg_sec_columns")
		b.Custom(function(api)
			local entry
			local spec = DealsGridSpec()
			spec.live = api.Filter == nil
			spec.onHeight = function(h)
				if entry then
					entry.h = h
					ctx.LayoutPage("deals")
				end
			end
			local container, h = ctx.ConfigColumns.Create(ctx, page, spec)
			entry = api.Track(container, h)
		end, CT("cfg_cols_label_deals"), { "dealsColumns", "dealsColumnOrder", "dealsColumnAlign" }, { kw = "cfg_kw_columns" })
	end

	-- The page is one column: the General sections, then the Columns section.
	pages["deals"] = function(b, page)
		GeneralSection(b, page)
		ColumnsSection(b, page)
	end

	return { pages = pages }
end

return Page
