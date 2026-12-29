-- Declarative schema of everything AgioDB persists: key, kind, page, default and bounds, plus the tooltip line
-- catalog and the mutually exclusive groups. Pure data (Core layer): Config.lua stores and validates against
-- it, and the configuration window builds its pages from it. A new core preference is declared here first. The keys of an
-- optional module are declared by the module itself (Agio.Modules.Register, spec.schema): they join the schema only while
-- the module is registered (AddModuleFields), so a module that is not installed leaves no key, default or text behind.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Enums = Agio.Enums
local Kind = Enums.ConfigKind
local Page = Enums.ConfigPage

-- The choices of uiLanguage: "auto", then Strings.LanguageChoices (Spanish, English and each translated language that is
-- complete). The locale files load before this file (Agio.toc), so the list is known here.
local function LanguageChoices()
	local out = { "auto" }
	for _, lang in ipairs(Agio.Strings.LanguageChoices()) do
		out[#out + 1] = lang
	end
	return out
end

---@class TWConfigSchema
---@field FIELDS TWConfigField[] Ordered declaration of every key: the core's, then the registered modules' (Rebuild).
---@field BY_KEY table<string, TWConfigField>
---@field MODULE_ORDER string[] The registered modules that declared a schema, in registration order.
---@field MODULE_FIELDS table<string, TWConfigField[]> The fields each of those modules declared.
---@field TOOLTIP_LINES TWTooltipLineDef[]
---@field DEFAULT_TOOLTIP_ORDER string[]
---@field EXCLUSIVE_GROUPS { keys: string[], preferred: string, fallback: string }[]
local Schema = {}
Agio.ConfigSchema = Schema

---@param key string
---@param kind TWConfigKind
---@param page TWConfigPage
---@param default any
---@param extra table?
---@return TWConfigField
local function F(key, kind, page, default, extra)
	---@type TWConfigField
	local field = { key = key, kind = kind, page = page, default = default }
	if extra then
		for k, v in pairs(extra) do
			field[k] = v
		end
	end
	return field
end

-- Visible text of the tooltip lines lives in i18n (labelKey); the catalog only names the keys.
Schema.TOOLTIP_LINES = {
	{ key = "typical",     labelKey = "cfg_tt_market",      cfgKey = "tooltipShowTypical",     default = true },
	{ key = "lowest",  labelKey = "cfg_tt_min_today",   cfgKey = "tooltipShowLowest",  default = true },
	{ key = "demand",     labelKey = "cfg_tt_demand",      cfgKey = "tooltipShowDemand",     default = true },
	{ key = "stock",      labelKey = "cfg_tt_stock",       cfgKey = "tooltipShowStock",      default = true },
	{ key = "marketStock", labelKey = "cfg_tt_market_stock", cfgKey = "tooltipShowMarketStock", default = true },
	{ key = "vendorSell", labelKey = "cfg_tt_vendor_sell", cfgKey = "tooltipShowVendorSell", default = true },
	{ key = "disenchant", labelKey = "cfg_tt_disenchant", cfgKey = "tooltipShowDisenchant", default = true },
}

Schema.DEFAULT_TOOLTIP_ORDER = {}
for i = 1, #Schema.TOOLTIP_LINES do
	Schema.DEFAULT_TOOLTIP_ORDER[i] = Schema.TOOLTIP_LINES[i].key
end

-- The core's fields: always declared. The fields of the optional modules are added to them (see below).
local CORE_FIELDS = {
	F("logLevel", Kind.STRING, Page.DATA, "info"),
	-- Debug mode, in both builds, off by default: when on, the measures run (Auction House timing, search timing) and the
	-- log keeps the logLevel preference in AgioLogDB; when off, only warn and error are saved (Core/Log.lua, Agio.LogDebugOn).
	-- logLevel is set by the log viewer, which exists in a development build only (DevMode.lua).
	F("debugLogEnabled", Kind.BOOLEAN, Page.DATA, false),

	-- Auction House
	F("safeBuyMaxPctMarket", Kind.NUMBER, Page.AH, 120),
	F("ahRefreshHotkey", Kind.BOOLEAN, Page.AH, true),
	F("ahQuickSearchModifier", Kind.STRING, Page.AH, "shift_right", { choices = { "off", "shift_right", "ctrl_right", "alt_right" } }),
	F("ahAskMode", Kind.BOOLEAN, Page.AH, true),
	F("ahGoblinMode", Kind.BOOLEAN, Page.AH, false),
	-- Unit of the Buy tab's quantity field: "units" (Cantidad: the units of the item), "max" (every unit from the cheapest offer
	-- up to the clicked row) or "stacks" (Stack: whole stacks of maxStack). Any other saved value reads as "units".
	-- Edited ONLY from the "Cantidad | Max | Stack" selector of the Buy view header (Agio_AH/UI/BuyView.lua), the one exception to
	-- the configuration rule (see AGENTS.md); the configuration window does not show it.
	F("ahQtyUnit", Kind.STRING, Page.AH, "units", { choices = { "units", "max", "stacks" } }),
	F("defaultSellDuration", Kind.NUMBER, Page.AH, 8),
	-- The Sniper's thresholds (Agio_AH, Agio.MODULES.SniperEngine), set in the Sniper window (the exception in AGENTS.md). A lot is listed when its
	-- price is at most sniperMaxPct percent of the market and it leaves a profit (no minimum). The offer limit
	-- hides an item (any kind) when its weighted count of other players' offers under sniperMaxPct or within 5 points of
	-- its best price is more than sniperMaxCrowdLots (0 = off). See docs/spec/03-AH-UI-AND-FLIP-RADAR.md.
	-- The former sniperMinProfit is retired: it is not in the schema and nothing reads a value saved under it.
	F("sniperMaxPct", Kind.NUMBER, Page.AH, 80, { min = 10, max = 200, integer = true, fallback = 80 }),
	F("sniperMaxCrowdLots", Kind.NUMBER, Page.AH, 0, { min = 0, max = 50, integer = true, fallback = 0 }),
	-- What the Sniper scans (Agio_AH, Agio.MODULES.SniperEngine), set in the Sniper window (the exception in AGENTS.md). The
	-- shapes and the rules are in Core/SniperSelection.lua: sniperCategories holds the categories scanned (true), and the two
	-- exclusion maps hold the BiS classes and the subcategories left out (false); a missing entry is scanned. Nothing scanned
	-- by default in categories; every class and subcategory scanned by default.
	F("sniperCategories", Kind.TABLE, Page.AH, {}, { sanitize = Agio.SniperSelection.SanitizeCategories }),
	F("sniperBisClasses", Kind.TABLE, Page.AH, {}, { sanitize = Agio.SniperSelection.SanitizeExcluded }),
	F("sniperSubCategories", Kind.TABLE, Page.AH, {}, { sanitize = Agio.SniperSelection.SanitizeExcluded }),
	F("ahHiddenSellItems", Kind.TABLE, Page.STATE, {}),
	F("ahHiddenTopSellers", Kind.TABLE, Page.STATE, {}),
	-- The client's category tree kept for the browse mode (issue #266): { locale, build, tree } as plain tables, written by the
	-- Buy view only when the tree changed (BrowseIndex.KeepCategoryTree). Not a preference.
	F("ahCategoryCopy", Kind.TABLE, Page.STATE, nil),
	F("mailHiddenItems", Kind.TABLE, Page.STATE, {}),
	F("shoppingLists", Kind.TABLE, Page.STATE, nil),
	F("shoppingListPresets", Kind.TABLE, Page.STATE, {}),

	-- Tooltips
	F("tooltipShowTypical", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowLowest", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowDemand", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowStock", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowMarketStock", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowVendorSell", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipShowDisenchant", Kind.BOOLEAN, Page.TOOLTIPS, true),
	F("tooltipLineOrder", Kind.TABLE, Page.TOOLTIPS, Schema.DEFAULT_TOOLTIP_ORDER),

	-- Mail
	F("mailThrottleSec", Kind.NUMBER, Page.MAIL, 0.25),
	F("mailAlts", Kind.TABLE, Page.STATE, { rules = {}, sends = {}, ignored = {}, marketScope = "comp" }),
	F("mailHistory", Kind.TABLE, Page.STATE, {}),
	F("mailRecents", Kind.TABLE, Page.STATE, {}),
	F("mailFriendChars", Kind.TABLE, Page.STATE, {}),
	F("mailFavorites", Kind.TABLE, Page.STATE, {}),
	F("mailHiddenContacts", Kind.TABLE, Page.STATE, {}),

	-- Owned stock sources that count toward Agio.Inventory reads (docs/spec/01-CORE-API.md section 5). The core reads them,
	-- and the core owns their control: it sits on the Data page (Agio/UI/Config/ConfigData.lua), so it works
	-- without Agio_Accounting. The accounting's own keys (its module switch, its grid columns) are declared by
	-- Agio_Accounting (Agio.Modules.Register, schema).
	F("inventorySources", Kind.TABLE, Page.DATA,
		{ bags = true, bank = true, mail = true, auction = true }, { booleanMap = true }),

	-- The price download (Core/PriceDownload.lua): the history Agio Sync keeps for the addon, by range, items and houses. It is
	-- a contract with Agio Sync (its names are fixed there). Validated by PriceDownload.Sanitize (Config.Sanitize); the Data page
	-- edits it, and the Welcome's presets write it.
	F("priceDownload", Kind.TABLE, Page.DATA, Agio.PriceDownload.Defaults(), { sanitize = Agio.PriceDownload.Sanitize }),

	-- How long Agio_Accounting and Agio_Farm keep their records (Core/DataRetention.lua): "30D" to "365D", or "forever". Read at
	-- their login purge; a value that is not a choice falls back to the default (Sanitize, logged as warn). The Data page edits it
	-- while one of those modules is on, and the Welcome's data step writes it.
	F("dataRetention", Kind.STRING, Page.DATA, Agio.DataRetention.Defaults(), { sanitize = Agio.DataRetention.Sanitize }),

	-- Interface
	F("uiFontOffset", Kind.NUMBER, Page.UI, 1, { min = 0, max = 4, integer = true, fallback = 1 }),
	F("uiAnimationsEnabled", Kind.BOOLEAN, Page.UI, true),
	F("uiToastsEnabled", Kind.BOOLEAN, Page.UI, true),
	F("uiToastShowInfo", Kind.BOOLEAN, Page.UI, true),
	F("uiToastShowSuccess", Kind.BOOLEAN, Page.UI, true),
	F("uiToastShowWarn", Kind.BOOLEAN, Page.UI, true),
	F("uiToastShowError", Kind.BOOLEAN, Page.UI, true),
	F("fullScanReadyNotice", Kind.BOOLEAN, Page.UI, false),
	-- The language of the texts: "auto" (default) follows the WoW client; "es" and "en" override it. Any other saved value
	-- reads as "auto" (Strings.Lang, Core/Strings.lua). Changing it refreshes the texts on screen at once (LANGUAGE_CHANGED).
	F("uiLanguage", Kind.STRING, Page.UI, "auto", { choices = LanguageChoices() }),
	-- The colour of the Agio look (33 ids in 3 skins; the skin follows from the colour). An unknown id reads as "noche".
	F("uiVariation", Kind.STRING, Page.UI, "noche", {
		choices = {
			"noche", "clasica", "bosque", "burdeos", "oceano", "arena",
			"ayu", "mirage", "onedark", "github", "dimmed", "gruvbox",
			"obsidiana", "forja", "acero", "rubi", "neon", "ambar",
			"dracula", "tokyo", "storm", "nightowl", "material",
			"jade", "nordica", "medianoche", "ciruela", "aurora", "grafito",
			"frappe", "macchiato", "mocha", "nord",
		},
	}),
	-- Window transparency (Theme/Paint.lua): the switch, and the degree the window backgrounds lose (5 to 30, step 5). The
	-- containers inside a window lose twice the degree. Session-only suppression (Theme.SetOpaque) never writes them.
	F("uiTransparency", Kind.BOOLEAN, Page.UI, false),
	F("uiTransparencyPct", Kind.NUMBER, Page.UI, 15, { min = 5, max = 30, step = 5, integer = true, fallback = 15 }),
	F("uiNavigation", Kind.STRING, Page.UI, "tabs", { choices = { "tabs", "side", "rail" } }),
	-- The skins the player imported (#244): records { id, name, shape, back, text, accent }. Theme/Skins.lua validates them
	-- (a damaged record is dropped) and registers them at load. STATE: it is the player's content, not a preference, so
	-- Reset (page or every setting) keeps it, as it keeps the lists.
	-- Without the theme (a partial load, as the core's tests run it) the saved list is kept as it is: the theme validates it when it loads.
	F("uiSkins", Kind.TABLE, Page.STATE, {}, { sanitize = function(value)
		local skins = Agio.Theme and Agio.Theme.Skins
		if not skins then
			return type(value) == "table" and value or {}
		end
		return skins.SanitizeList(value)
	end }),
	-- The accent of the Agio style: "default" is the colour's own accent; "class" is the player's class colour
	-- (the colour's own accent when the class colour is not readable).
	F("uiAccent", Kind.STRING, Page.UI, "default", {
		choices = { "default", "class" },
	}),
	F("minimapHide", Kind.BOOLEAN, Page.UI, false),
	F("fastLootEnabled", Kind.BOOLEAN, Page.GAME, false),
	-- The item finder's shortcut (Agio.UI.ItemFinder): on by default, and the key it is bound to (a binding of the client).
	F("itemFinderShortcut", Kind.BOOLEAN, Page.GAME, true),
	F("itemFinderKey", Kind.STRING, Page.GAME, "CTRL-F"),

	-- Window state (not preferences)
	F("minimapAngle", Kind.NUMBER, Page.STATE, 215),
	F("windowLayout", Kind.TABLE, Page.STATE, {}),
	F("inventory", Kind.TABLE, Page.STATE, nil),
	-- Account-wide: the first-run welcome (UI/Welcome.lua) has been shown on this account. Not a preference.
	F("welcomeStatus", Kind.TABLE, Page.STATE, nil),
	-- Account-wide: the guided tours (UI/Tour.lua). tourSeen[window][section] = true once a section's tour reached its last
	-- step; tourSilenced[window] = true once the player left a window's tour (Leave, Escape or closing the window). Not preferences.
	F("tourSeen", Kind.TABLE, Page.STATE, nil),
	F("tourSilenced", Kind.TABLE, Page.STATE, nil),
	-- Account-wide: unix seconds when the next Full Scan cooldown ends (Data/FullScanReady.lua). Not a preference.
	F("fullScanReadyAt", Kind.NUMBER, Page.STATE, nil),
}

-- The constructor of a field, for a module's schema: Agio.ConfigSchema.Field(key, kind, page, default, extra).
Schema.Field = F

-- The declared fields and their index by key. Rebuilt whenever a module's schema is added or replaced.
Schema.FIELDS = {}
---@type table<string, TWConfigField>
Schema.BY_KEY = {}
-- The modules whose schema is declared now (registration order) and the fields each one declared.
Schema.MODULE_ORDER = {}
Schema.MODULE_FIELDS = {}

local function Rebuild()
	local list = {}
	for i = 1, #CORE_FIELDS do
		list[#list + 1] = CORE_FIELDS[i]
	end
	for _, moduleKey in ipairs(Schema.MODULE_ORDER) do
		local fields = Schema.MODULE_FIELDS[moduleKey]
		for i = 1, #fields do
			list[#list + 1] = fields[i]
		end
	end
	for i = #Schema.FIELDS, 1, -1 do
		Schema.FIELDS[i] = nil
	end
	for k in pairs(Schema.BY_KEY) do
		Schema.BY_KEY[k] = nil
	end
	for i = 1, #list do
		Schema.FIELDS[i] = list[i]
		Schema.BY_KEY[list[i].key] = list[i]
	end
end
Rebuild()

local KIND_VALUES, PAGE_VALUES = {}, {}
for _, value in pairs(Kind) do
	KIND_VALUES[value] = true
end
for _, value in pairs(Page) do
	PAGE_VALUES[value] = true
end

--- Checks the fields a module declares before they join the schema. Returns nil when they are valid, or the reason.
---@param fields table[]
---@return string|nil reason
function Schema.CheckModuleFields(fields)
	if type(fields) ~= "table" then
		return "schema is not a list"
	end
	local seen = {}
	for i = 1, #fields do
		local field = fields[i]
		if type(field) ~= "table" or type(field.key) ~= "string" or field.key == "" then
			return "field " .. i .. " has no key"
		end
		if Schema.BY_KEY[field.key] or seen[field.key] then
			return "key " .. field.key .. " is already declared"
		end
		if not KIND_VALUES[field.kind] then
			return "field " .. field.key .. " has no valid kind"
		end
		if not PAGE_VALUES[field.page] then
			return "field " .. field.key .. " has no valid page"
		end
		if field.default == nil then
			return "field " .. field.key .. " has no default"
		end
		seen[field.key] = true
	end
	return nil
end

--- Adds the fields of a registered module to the schema. The fields are checked by CheckModuleFields first.
---@param moduleKey string
---@param fields TWConfigField[]
function Schema.AddModuleFields(moduleKey, fields)
	Schema.MODULE_ORDER[#Schema.MODULE_ORDER + 1] = moduleKey
	Schema.MODULE_FIELDS[moduleKey] = fields
	Rebuild()
end

--- Replaces every module schema at once (offline tests: Config.TakeModuleSchemasForTests and its restore).
---@param order string[]
---@param fieldsByKey table<string, TWConfigField[]>
function Schema.SetModules(order, fieldsByKey)
	Schema.MODULE_ORDER = order
	Schema.MODULE_FIELDS = fieldsByKey
	Rebuild()
end

-- Exactly one key of a group is on at any time. Both on keeps `preferred`; both off turns `fallback` on.
-- Today: Ask Mode xor Goblin Mode (Sniper is a separate view with its own flow).
Schema.EXCLUSIVE_GROUPS = {
	{ keys = { "ahAskMode", "ahGoblinMode" }, preferred = "ahGoblinMode", fallback = "ahAskMode" },
}

---@param key string
---@return { keys: string[], preferred: string, fallback: string }?
function Schema.GetExclusiveGroup(key)
	for i = 1, #Schema.EXCLUSIVE_GROUPS do
		local group = Schema.EXCLUSIVE_GROUPS[i]
		for j = 1, #group.keys do
			if group.keys[j] == key then
				return group
			end
		end
	end
	return nil
end

