-- Professions page of the configuration window, owned by Agio_Professions: one column of sections. The General sections
-- hold the profit advisor settings; the rows come from the module's own definition Agio.UI.HubSettings
-- (Core/HubSettings.lua), so this page and the Hub cannot
-- diverge. "Columnas": the columns of the advisor grid (Agio_Professions/UI/Advisor.lua) through the shared block
-- (ctx.ConfigColumns). The module registers the page (UI/Advisor.lua, configPage "prof") with `build`, which calls Create.
-- The module's texts come from the "prof" namespace of Agio.Strings (Core/ProfessionsStrings.lua); the shared texts come from ctx.CT.
-- `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Professions = Page

-- The module's own text (Agio.Strings, namespace "prof"), or the key itself when the text is missing.
local function PL(key)
	return Agio.Strings.T("prof", key)
end

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local pages = {}

	-- The help line of a row, by its label key (the Hub's own rows carry none): the "prof" namespace's keys.
	local PROF_HELP = {
		settings_cut = "settings_cut_help",
		settings_min_age = "settings_min_age_help",
		settings_auto_open = "settings_auto_open_help",
	}

	-- The General sections, first on the page: the profit advisor settings.
	local function GeneralSection(b)
		local HS = Agio.UI and Agio.UI.HubSettings
		if not HS then
			-- The page is built only while Agio_Professions is registered, so the rows always exist; a missing module
			-- shows nothing (no text of the module in the window), and the gap is logged.
			Agio.Log("warn", "config", "page.unavailable", "Professions page built without its settings", { page = "prof" })
			return
		end
		for _, sec in ipairs(HS.SECTIONS) do
			b.Section(PL(sec.titleKey), nil, sec.titleKey)
			for _, spec in ipairs(sec.rows) do
				local helpKey = PROF_HELP[spec.labelKey]
				local rowOpts = helpKey and { hint = PL(helpKey) } or nil
				if spec.offPage then
					-- Chosen in the advisor, not here.
				elseif spec.kind == "toggle" or spec.kind == "source" then
					b.Toggle(PL(spec.labelKey), spec.key,
						function() return HS.Get(spec) == true end,
						function(v) HS.Set(spec, v) end, rowOpts)
				elseif spec.kind == "seg" or spec.kind == "cycle" then
					-- A cycle of a few values is drawn as the prototype's segmented choice too (no cycling button).
					-- One segmented choice for every value (Automatic, 5 %, 10 %, 15 %): the labels are the row's own.
					local options = {}
					for i, v in ipairs(spec.values) do
						options[i] = { value = v, label = HS.Label(spec, v) }
					end
					b.Seg(PL(spec.labelKey), spec.key, options,
						function() return HS.Get(spec) end,
						function(v) HS.Set(spec, v) end, rowOpts)
				elseif spec.kind == "action" then
					b.Action(PL(spec.labelKey), {
						{ label = PL(spec.buttonKey), fn = function() HS.RunAction(spec) end },
					}, rowOpts)
				end
			end
		end
	end

	-- Columns of the advisor grid (Core/GridColumns.lua "prof"): the recipe column is fixed and locked first.
	local function AdvisorGridSpec()
		local GC = Agio.GridColumns
		return {
			gridId = "prof",
			label = CT("cfg_cols_label_prof"),
			labelOf = function(labelKey) return PL(labelKey) end,
			samples = ctx.ConfigColumns.SampleRows(GC.FixedKey("prof"), CT("cfg_cols_sample_name"), GC.DefaultOrder("prof")),
		}
	end

	-- The block's height is the track's height of its row; a font change re-stacks the page ("prof").
	local function ColumnsSection(b, page)
		b.Section(CT("cfg_sec_columns"), true, "cfg_sec_columns")
		b.Custom(function(api)
			local entry
			local spec = AdvisorGridSpec()
			spec.live = api.Filter == nil
			spec.onHeight = function(h)
				if entry then
					entry.h = h
					ctx.LayoutPage("prof")
				end
			end
			local container, h = ctx.ConfigColumns.Create(ctx, page, spec)
			entry = api.Track(container, h)
		end, CT("cfg_cols_label_prof"), { "profColumns", "profColumnOrder", "profColumnAlign" }, { kw = "cfg_kw_columns" })
	end

	-- The page is one column: the General sections, then the Columns section.
	pages["prof"] = function(b, page)
		GeneralSection(b)
		ColumnsSection(b, page)
	end

	return { pages = pages }
end

return Page
