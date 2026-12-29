-- Professions preferences: the single definition of the configuration window's "Professions" page.
-- Both configuration branches render from SECTIONS, so they cannot diverge. Values live in Agio.Config
-- (AgioDB); the profit advisor reads them through AdvisorModel.PriceOptions and refreshes on
-- CONFIG_CHANGED. Pure (no frames).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local HubSettings = {}
Agio.UI.HubSettings = HubSettings

-- Row kinds: toggle (boolean), cycle (one of values), seg (one of values as a segmented control), source (one flag of a
-- table), action (button). labelKey / valueKeys / buttonKey are keys of the "prof" namespace (Core/ProfessionsStrings.lua,
-- es and en).
HubSettings.SECTIONS = {
	{
		titleKey = "settings_section_amounts",
		rows = {
			-- 0 is Auto: the cut of the open house (15 % neutral, 5 % faction or closed); 5, 10 and 15 are manual.
			{ key = "profHubAHFeePct", kind = "seg", default = 0, values = { 0, 5, 10, 15 }, suffix = " %", labelKey = "settings_cut",
				valueKeys = { ["0"] = "settings_cut_auto" } },
			{ key = "profHubMinDataAgeDays", kind = "cycle", default = 7, values = { 1, 3, 7, 14, 30 }, suffix = " d", labelKey = "settings_min_age" },
			-- The advisor's price mode: Minimum (default) or Market. It is chosen in the advisor itself (SetByKey), so the
			-- configuration page does not draw it.
			{ key = "profHubPriceMode", kind = "seg", offPage = true, default = "min", values = { "market", "min" }, labelKey = "settings_price_mode",
				valueKeys = { market = "adv_price_market", min = "adv_price_min" } },
		},
	},
	{
		titleKey = "settings_section_window",
		rows = {
			{ key = "profHubOpenWithProfession", kind = "toggle", default = false, labelKey = "settings_auto_open" },
			{ kind = "action", action = "resetWindow", labelKey = "settings_reset_window", buttonKey = "reset" },
		},
	},
}

---@return table config the Agio.Config module (or a stub before it loads)
local function Config()
	return Agio.Config
end

--- True when `key` is a preference of this page. Navigation and working keys the Hub writes itself
--- (profHubTab, profHubView, profHubProfession, sort, presets) are not, so they never re-render the Hub.
---@param key string
---@return boolean
function HubSettings.IsPreference(key)
	if HubSettings.keySet == nil then
		local set = { profHubCraftWithOwned = false }
		for _, sec in ipairs(HubSettings.SECTIONS) do
			for _, row in ipairs(sec.rows) do
				if row.key then
					set[row.key] = true
				end
			end
		end
		HubSettings.keySet = set
	end
	return HubSettings.keySet[key] == true
end

--- Current value of a row (the default when nothing is stored).
---@param row table
---@return any
function HubSettings.Get(row)
	local cfg = Config()
	if row.kind == "source" then
		local t = cfg and cfg.Get(row.key) or nil
		if type(t) == "table" and t[row.source] ~= nil then
			return t[row.source] == true
		end
		return row.default
	end
	local v = cfg and cfg.Get(row.key) or nil
	if v == nil then
		return row.default
	end
	return v
end

--- The value of a cycle row that matches `value` (values may arrive as strings from a dropdown).
---@param row table
---@param value any
---@return any
function HubSettings.Coerce(row, value)
	for i = 1, #(row.values or {}) do
		if tostring(row.values[i]) == tostring(value) then
			return row.values[i]
		end
	end
	return row.default
end

--- Writes a row through Agio.Config.Set, so CONFIG_CHANGED reaches the Hub at once.
---@param row table
---@param value any
function HubSettings.Set(row, value)
	local cfg = Config()
	if not cfg then
		return
	end
	if row.kind == "source" then
		local current = cfg.Get(row.key)
		local copy = {}
		if type(current) == "table" then
			for k, v in pairs(current) do
				copy[k] = v
			end
		end
		copy[row.source] = value == true
		cfg.Set(row.key, copy)
	elseif row.kind == "cycle" or row.kind == "seg" then
		cfg.Set(row.key, HubSettings.Coerce(row, value))
	else
		cfg.Set(row.key, value == true)
	end
end

-- The window's own state maps (ConfigSchema STATE in UI/Advisor.lua): the favorite and the ignored recipes. They are not rows of
-- the page, so SetByKey writes them as they are; they are state, not preferences.
local STATE_KEYS = { profFavorites = true, profIgnored = true }

--- Writes a preference by its key through its HubSettings row (the same path as the configuration page), or a state map
--- of STATE_KEYS as it is.
---@param key string|nil
---@param value any
---@return boolean written
function HubSettings.SetByKey(key, value)
	if type(key) ~= "string" then
		return false
	end
	for _, sec in ipairs(HubSettings.SECTIONS) do
		for _, row in ipairs(sec.rows) do
			if row.key == key then
				HubSettings.Set(row, value)
				return true
			end
		end
	end
	if STATE_KEYS[key] then
		local cfg = Config()
		if cfg and type(cfg.Set) == "function" then
			cfg.Set(key, value)
			return true
		end
	end
	return false
end

--- Text of a row's value for its button or dropdown.
---@param row table
---@param value any
---@return string
function HubSettings.Label(row, value)
	if row.valueKeys and row.valueKeys[tostring(value)] then
		return Agio.Strings.T("prof", row.valueKeys[tostring(value)])
	end
	return tostring(value) .. (row.suffix or "")
end

--- The button of an action row.
---@param row table
function HubSettings.RunAction(row)
	if row.action == "resetWindow" then
		local db = Agio.db
		if db and type(db.windowLayout) == "table" then
			db.windowLayout.profAdvisor = nil
		end
		local adv = Agio.UI and Agio.UI.ProfitAdvisor
		if adv and adv.ResetLayout then
			adv.ResetLayout()
		end
		Agio.Log("info", "prof.advisor", "settings.window_reset", "Advisor window size and position reset")
	end
end

return HubSettings
