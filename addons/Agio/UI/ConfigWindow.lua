local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The configuration window, laid out as the approved mockup: a top bar (the search over every row), a
-- sidebar of pages (the general pages on top, the modules in the middle, the data and about pages pinned at the bottom),
-- and the page itself: a header (breadcrumb, title, one-line description and the page reset), then one scrolling column of
-- sections. Each section is a panel (its accent heading above it) holding its rows: one option per full-width row, its label
-- and a dim help line on the left, its control on the right, a thin separator between the rows. The close button is the
-- window's title bar (the skin places it). The footer holds the Save / Cancel bar. There are no tabs: every former tab is a
-- section of its page. Every row reports the preference keys it edits to the page registry (ConfigWindow.GetRegistry), which
-- the offline tests check against ConfigSchema.
local ConfigWindow = {}
Agio.UI.ConfigWindow = ConfigWindow

local SIDEBAR_W = 196       -- the navigation column (the prototype's .snav)
local TOP_BAR_H = 0         -- no top bar: the search lives in the title bar (prototype titleExtra)
local ACTION_BAR_H = 51     -- the footer bar with the status and Cancel / Save (prototype .cfg-bar, in the content column)
local SEARCH_KEY = "__search"
local SEARCH_MIN_W = 300    -- the search box in the top bar: the least width it keeps
local SEARCH_MAX_W = 560    -- and the most (the approved mockup): a wider bar leaves room on the right
local SEARCH_MARGIN = 12    -- the search box's inset from the left and right edges of the top bar
local SEARCH_TOP_N = 6      -- the results the dropdown under the search box lists
local SEARCH_ROW_H = 40     -- one result of the dropdown: its label over its page and section
local SEARCH_FLASH_SEC = 1.8 -- how long a row picked from the search stays flashed before it fades
local ROW_MIN_H = 44        -- a settings row: its label and its control (taller when the help line wraps)
local ROW_PAD = 9           -- a row's inner margin above and below its text (prototype .cfg-row padding: 9 px)
local ROW_TEXT_LEFT = 15    -- a row's label and control are inset this far from the panel's edge (the 1 px border and the 14 px card pad)
local LINE_LABEL = 18.2     -- a row's label line (13 px text at the prototype line height 1.4)
local LINE_HINT = 16.8      -- a row's help line (12 px text at 1.4)
local TEXT_TOP = 12.8       -- the label's box top under the row's top: its capitals on the middle of the line at 9 px
local HINT_TOP = 18.1       -- the help line's box top under the label's box top (the prototype's 2 px gap under the label's line)
local TEXT_GAP = 16         -- between a row's texts and its first control (prototype .cfg-row gap)
local HINT_SPACING = 4      -- between the lines of a wrapped help line (its 16.8 px line over the 13 px of the text)
local CTL_GAP = 6            -- between the controls of a row (prototype .cfg-ctl gap)
local NOTE_TOP, NOTE_BOTTOM = 8, 10 -- the padding of an explanation line (prototype .cfg-note)
local CHECK_ROW_H = 37      -- a check row (prototype .cfg-ckrow)
local ROW_GAP = 6           -- between two rows that are not in a panel (a block, a note)
--- The page's inner margin, left and right (prototype --pad).
---@return number
local function PagePad()
	return Agio.Theme.Num("pad")
end
-- The page runs to the content column's right edge: the scroll frame stops 7 px short of it (
-- the scroll bar's 6 px reserve), and the rows keep PagePad from the column's edge, as the prototype's .cfg-body does.
local PAGE_GUTTER = 7
local SCROLL_BAR_W = 6
local SCROLL_BAR_RISE = 22   -- the scroll bar starts this far above the rows, beside the description
-- The page's heading (prototype .hd): the title's line is 1.15 times its size, then 2 px, the 18.2 px breadcrumb and 10 px.
local TITLE_LINE, CRUMB_LINE = 1.15, 18.2
local TEXT_RISE = 3         -- a 13 px text box under the top of its 18.2 px line
local PANEL_PAD = 3          -- a card's edge and its padding above the first row and under the last one (prototype .cfg-card)
local SECTION_GAP = 14      -- above every section but the first (prototype .cfg-body gap)
local SECTION_HEAD_H = 19.4 -- the heading of a section: 4 px, its 15.4 px line; ROW_GAP separates it from the card
local SIDEBAR_ITEM_H = 34
local SIDEBAR_ITEM_GAP = 2
local SIDEBAR_TEXT_LEFT = 35 -- the label after the 16 px icon (Theme.Nav)
local SIDEBAR_INDENT = 8
local SIDEBAR_ICONS = {
	ui = "sliders", toasts = "bell", game = "star", ah = "gavel", tooltips = "info", mail = "mail",
	prof = "hammer", accounting = "chart", deals = "swap", farm = "leaf", data = "grid", about = "book",
}
local CT = Agio.UI.ConfigText

-- The section heading of a page (the prototype's .cfg-gh): 11 px capitals, 2 px inside the card's edge, its text on the
-- bottom line of the heading. Panels.SectionHeader builds the frame; the text takes the prototype's size and inset.
local SECTION_TEXT_LEFT = 2
local SECTION_TEXT_BOTTOM = 2.4
local function SectionHeading(parent, title)
	local f = Agio.Theme.Panels.SectionHeader(parent, title)
	local label = f.label
	label:ClearAllPoints()
	label:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", SECTION_TEXT_LEFT, SECTION_TEXT_BOTTOM)
	Agio.Theme.Text.Apply(label, "section", 10)
	return f
end

local function ClassColor(classFile)
	local colors = _G.RAID_CLASS_COLORS
	local c = classFile and type(colors) == "table" and colors[classFile] or nil
	if type(c) == "table" and c.r then
		return c.r, c.g, c.b
	end
	return 0.92, 0.92, 0.92
end

local function CountMap(t)
	local n = 0
	if type(t) ~= "table" then return 0 end
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Lower case with the Spanish accents folded, for the search (UTF-8 bytes of the accented letters).
local ACCENTS = {
	["\195\161"] = "a", ["\195\169"] = "e", ["\195\173"] = "i", ["\195\179"] = "o", ["\195\186"] = "u", ["\195\188"] = "u", ["\195\177"] = "n",
	["\195\129"] = "a", ["\195\137"] = "e", ["\195\141"] = "i", ["\195\147"] = "o", ["\195\154"] = "u", ["\195\156"] = "u", ["\195\145"] = "n",
}
local function Fold(s)
	local out = tostring(s or ""):lower()
	out = out:gsub("[\195][\128-\191]", function(ch) return ACCENTS[ch] or ch end)
	return out
end
ConfigWindow.Fold = Fold

-- ---------------------------------------------------------------------------
-- Search (issue #19): the index of every option and the matching of a question against it. The matching is pure (no frames):
-- the lexicon (stop words and synonym groups) comes from the i18n keys cfg_search_stopwords and cfg_search_synonyms, read in
-- both languages, so an English word finds a Spanish option and the other way round.
-- ---------------------------------------------------------------------------
local SEARCH_SCORE_LABEL = 3   -- a word of the question found in the row label
local SEARCH_SCORE_OTHER = 1   -- a word found only in the other fields (help line, keywords, page name, section title)

-- Folds a text for the search: lower case, accents off, the Latin-1 punctuation (¿ ¡ « ») and the ASCII punctuation as
-- spaces, single spaces, trimmed.
local function NormalizeSearch(s)
	local out = Fold(s):gsub("\194[\128-\191]", " ")
	out = out:gsub("[%p%c]", " ")
	out = out:gsub("%s+", " ")
	return (out:match("^ ?(.-) ?$"))
end
ConfigWindow.NormalizeSearch = NormalizeSearch

-- The keywords of a row (rowOpts.kw, an i18n key): the words of Spanish and English, so an English word finds a Spanish row
-- too, and the words of the language shown when it is a translated one (Strings.Pick gives them, else the English).
local function KeywordsOf(key)
	local entry = Agio.Strings.Entry("cfg", key)
	if not entry then
		return CT(key)
	end
	local words = (entry.es or "") .. " " .. (entry.en or "")
	local shown = Agio.Strings.Pick({ es = entry.es, en = entry.en })
	if type(shown) == "string" and shown ~= entry.es and shown ~= entry.en then
		words = words .. " " .. shown
	end
	return words
end
ConfigWindow.KeywordsOf = KeywordsOf

-- The identity of an option: its page, its section and its label. The index records it, the page builders tag their rows with it.
local function SearchKey(pageKey, sectionTitle, label)
	return tostring(pageKey) .. "\31" .. tostring(sectionTitle or "") .. "\31" .. tostring(label or "")
end
ConfigWindow.SearchKey = SearchKey

-- The lexicon of the search: the stop words (dropped from a question) and the synonym groups, from both languages.
---@return { stop: table<string, boolean>, groups: string[][] }
local function SearchLexicon()
	local stop, groups = {}, {}
	local stopEntry = Agio.Strings.Entry("cfg", "cfg_search_stopwords") or {}
	local synEntry = Agio.Strings.Entry("cfg", "cfg_search_synonyms") or {}
	for _, lang in ipairs({ "es", "en" }) do
		for w in NormalizeSearch(stopEntry[lang] or ""):gmatch("%S+") do
			stop[w] = true
		end
		-- The groups are separated by "|" (the words of a group by spaces).
		for group in Fold(synEntry[lang] or ""):gmatch("[^|]+") do
			local list = {}
			for w in NormalizeSearch(group):gmatch("%S+") do
				list[#list + 1] = w
			end
			if #list > 0 then
				groups[#groups + 1] = list
			end
		end
	end
	return { stop = stop, groups = groups }
end
ConfigWindow.SearchLexicon = SearchLexicon

-- The words of a question that carry the search: folded, without the stop words. A text of stop words only has none.
---@return string[]
local function SearchWords(text, lexicon)
	local words = {}
	for w in NormalizeSearch(text):gmatch("%S+") do
		if not lexicon.stop[w] then
			words[#words + 1] = w
		end
	end
	return words
end
ConfigWindow.SearchWords = SearchWords

-- The words a query word may stand for: itself, and every word of a synonym group that one of its words starts with the query
-- word, or that starts with it.
---@return string[]
local function SearchCandidates(word, lexicon)
	local seen, list = { [word] = true }, { word }
	for _, group in ipairs(lexicon.groups) do
		local active = false
		for _, w in ipairs(group) do
			if w:sub(1, #word) == word or word:sub(1, #w) == w then
				active = true
				break
			end
		end
		if active then
			for _, w in ipairs(group) do
				if not seen[w] then
					seen[w] = true
					list[#list + 1] = w
				end
			end
		end
	end
	return list
end

-- Prepares an option for the matching: the folded label alone (`lab`) and the folded label, help line, keywords, page name and
-- section title (`hay`), each padded with a space at both ends so that a word is found from its first letter.
local function PrepareSearchEntry(e)
	e.lab = " " .. NormalizeSearch(e.label or "") .. " "
	e.hay = " " .. NormalizeSearch(table.concat({
		e.label or "", e.hint or "", e.kw or "", e.pageLabel or "", e.section or "",
	}, " ")) .. " "
	return e
end
ConfigWindow.PrepareSearchEntry = PrepareSearchEntry

--- Matches a question (or a few words) against the entries of the index. An entry matches when every word of the question,
--- without its stop words, is found in it: the word itself, or a word of its synonym group, starts a word of the entry. The
--- score is 3 for a word found in the label and 1 for a word found only in the other fields. The results are sorted by score,
--- then by the order of the entries (the page order). Pure: it reads the entries and the lexicon only.
---@param entries table[] the entries of the index (see PrepareSearchEntry)
---@param text string the question as typed
---@param lexicon table|nil SearchLexicon(); read from the i18n keys when nil
---@return table[] results { entry = entry, score = number } in order
---@return string[] words the folded words that were searched
function ConfigWindow.MatchQuery(entries, text, lexicon)
	lexicon = lexicon or SearchLexicon()
	local words = SearchWords(text, lexicon)
	local results = {}
	if #words == 0 then
		return results, words
	end
	local candidates = {}
	for i = 1, #words do
		candidates[i] = SearchCandidates(words[i], lexicon)
	end
	for seq, e in ipairs(entries or {}) do
		if not e.hay then
			PrepareSearchEntry(e)
		end
		local score, matched = 0, true
		for i = 1, #words do
			local inLabel, inOther = false, false
			for _, c in ipairs(candidates[i]) do
				local pat = " " .. c
				if e.lab:find(pat, 1, true) then
					inLabel = true
					break
				end
				if e.hay:find(pat, 1, true) then
					inOther = true
				end
			end
			if inLabel then
				score = score + SEARCH_SCORE_LABEL
			elseif inOther then
				score = score + SEARCH_SCORE_OTHER
			else
				matched = false
				break
			end
		end
		if matched then
			results[#results + 1] = { entry = e, score = score, seq = seq }
		end
	end
	table.sort(results, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.seq < b.seq
	end)
	for i = 1, #results do
		results[i].seq = nil
	end
	return results, words
end

-- Measured size of a FontString (GetStringHeight or GetStringWidth, `method`), rounded up. The fallback stands in when
-- the client cannot measure or the text is empty.
local function MeasureText(fs, method, fallback)
	local getter = fs[method]
	if type(getter) == "function" then
		local ok, v = Agio.SafeCall("config", "measure." .. method, getter, fs)
		local n = tonumber(v)
		if ok and n and n > 0 then
			return math.ceil(n)
		end
	end
	return fallback
end

-- The core's keys Save and Cancel compare and restore: every preference of the core the window can change, except the state
-- pages (and toast anchor, which lives in windowLayout.toast and has its own Mover). The keys of an optional module (its
-- schema fields, except state) join them only while the module is registered: SnapshotKeys. tests/config_qa2.lua checks the
-- core list against the schema.
local CORE_SNAPSHOT_KEYS = {
	"logLevel",
	"debugLogEnabled",
	"safeBuyMaxPctMarket",
	"ahRefreshHotkey",
	"ahQuickSearchModifier",
	"ahAskMode",
	"ahGoblinMode",
	"defaultSellDuration",
	"tooltipShowTypical",
	"tooltipShowLowest",
	"tooltipShowDemand",
	"tooltipShowStock",
	"tooltipShowMarketStock",
	"tooltipShowVendorSell",
	"tooltipShowDisenchant",
	"tooltipLineOrder",
	"mailThrottleSec",
	"inventorySources",
	"priceDownload",
	"dataRetention",
	"uiFontOffset",
	"uiLanguage",
	"uiAnimationsEnabled",
	"uiToastsEnabled",
	"uiToastShowInfo",
	"uiToastShowSuccess",
	"uiToastShowWarn",
	"uiToastShowError",
	"fullScanReadyNotice",
	"uiVariation",
	"uiAccent",
	"uiTransparency",
	"uiTransparencyPct",
	"uiNavigation",
	"minimapHide",
	"fastLootEnabled",
	-- The Sniper's five preferences (sniperMaxPct ... sniperSubCategories) are not listed: the Sniper window sets them and
	-- this window does not show them (AGENTS.md, the Sniper exception), so Save and Cancel leave them alone.
	"itemFinderShortcut",
	"itemFinderKey",
}
--- The keys Save and Cancel work on right now: the core's, then the schema fields of the registered modules (except state).
--- A module that is not registered adds none, so its preferences are not compared, restored or written by this window.
---@return string[]
local function SnapshotKeys()
	local keys = {}
	for i = 1, #CORE_SNAPSHOT_KEYS do
		keys[#keys + 1] = CORE_SNAPSHOT_KEYS[i]
	end
	local schema = Agio.ConfigSchema
	for _, moduleKey in ipairs(schema.MODULE_ORDER) do
		local fields = schema.MODULE_FIELDS[moduleKey]
		for i = 1, #fields do
			if fields[i].page ~= Agio.Enums.ConfigPage.STATE then
				keys[#keys + 1] = fields[i].key
			end
		end
	end
	return keys
end
ConfigWindow.SnapshotKeys = SnapshotKeys

-- No preference of this window needs a reload any more: the accent repaints the open windows (Theme.NotifyChange).
-- Only a module switch keeps the reload.

local function DeepCopyValue(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, val in pairs(v) do
		out[k] = DeepCopyValue(val)
	end
	return out
end

local function ValuesEqual(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for k, v in pairs(a) do
		if not ValuesEqual(v, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

-- Hover state of the configuration grids (docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Hover paint in the configuration
-- grids"). Each cell keeps `_hovered`, set by its own OnEnter/OnLeave and cleared when it is hidden, and `paint(cell)`
-- is the only writer of its background.

-- Wires OnEnter, OnLeave and OnHide of a grid cell to its hover state. A leave onto one of the cell's own child
-- buttons (the header arrows, a row's buttons) is not a leave: the cell is still under the mouse.
local function InstallHoverCell(cell, paint)
	cell:SetScript("OnEnter", function(self)
		self._hovered = true
		paint(self)
	end)
	cell:SetScript("OnLeave", function(self)
		if self:IsMouseOver() then return end
		self._hovered = false
		paint(self)
	end)
	cell:SetScript("OnHide", function(self)
		self._hovered = false
		paint(self)
	end)
end

-- The grid frame's OnUpdate, the safety net for a hover whose OnLeave never came (a re-layout or a child button took
-- the mouse). `poll`, the grid's own drag poll (nil when it has none), runs first and keeps working as before; then
-- every hovered cell whose mouse is gone is cleared and repainted. It does nothing while no cell is hovered.
local function InstallHoverSweep(host, cells, paint, poll)
	host:SetScript("OnUpdate", function()
		if poll then poll() end
		for i = 1, #cells do
			local cell = cells[i]
			if cell._hovered and not cell:IsMouseOver() then
				cell._hovered = false
				paint(cell)
			end
		end
	end)
end

-- After a drag ends (drop or cancel) the hover comes from the mouse position, not from the last event: the cell under
-- the cursor is hovered and every other cell is not.
local function RecomputeHover(cells, count, paint)
	for i = 1, count do
		local cell = cells[i]
		cell._hovered = cell:IsMouseOver() == true
		paint(cell)
	end
end


-- Sizes a config button to its label (Theme.FitButton, never narrower than `minW`) and measures it again on every font
-- change. The returned function re-measures after the label text changed.
local function FitButtonToLabel(btn, minW)
	local function Fit()
		-- A component button sizes itself (its prototype padding, its icon and the label's centre) through its own Fit; the
		-- Theme.FitButton helper with a minimum width only sets the width (text plus 16 px) and leaves the icon where it was.
		if type(btn.Fit) == "function" then
			if minW ~= nil and minW > (btn._minWidth or 0) then
				btn._minWidth = minW
			end
			btn:Fit()
			return
		end
		Agio.Theme.FitButton(btn, minW)
	end
	Fit()
	Agio.Theme.OnFontsChanged(Fit)
	return Fit
end

-- Sizes a chip (the prototype's .ch: 0 10 px padding and a 1 px edge on both sides) to its label, and measures it again on every
-- font change. No minimum width: a chip is as wide as its text.
local function FitChip(btn)
	local function Fit()
		local textW = Agio.Theme.MeasureText(btn._label, 0) or 0
		btn._twPinnedWidth = math.ceil(textW + 22)
		btn:SetWidth(btn._twPinnedWidth)
	end
	Fit()
	Agio.Theme.OnFontsChanged(Fit)
	return Fit
end

-- A small button of a row (the prototype's .bt.sm): 24 px, 12 px text, as wide as its label, its label on the prototype line.
local function SmallButton(parent, text, onClick)
	local b = Agio.Theme.Button.Create(parent, { text = text, variant = "small", minWidth = 0, height = 24, onClick = onClick })
	FitButtonToLabel(b, 0)
	return b
end

-- Lays `buttons` out left to right in `row` with `gap` between them. A button that does not fit the row width starts a
-- new line of height `lineH`. Sets the row height to the lines needed and returns it.
local function FlowButtons(row, buttons, gap, lineH)
	local avail = (row:GetWidth() or 0) - 20
	local x, line = 10, 0
	for i = 1, #buttons do
		local btn = buttons[i]
		local w = btn:GetWidth() or 0
		if avail > 0 and x > 10 and x + w > avail then
			line = line + 1
			x = 10
		end
		btn:ClearAllPoints()
		btn:SetPoint("TOPLEFT", row, "TOPLEFT", x, -(4 + line * (lineH + gap)))
		x = x + w + gap
	end
	local h = 8 + (line + 1) * lineH + line * gap
	row:SetHeight(h)
	return h
end

-- Clamps a stepper value to [min, max] on the grid min + k * step, rounded to 1e-6 (as Core/Config.lua stores it).
local function SnapStep(x, min, max, step)
	local k = math.floor((x - min) / step + 0.5)
	local v = min + k * step
	v = math.floor(v * 1000000 + 0.5) / 1000000
	if v < min then v = min end
	if v > max then v = max end
	return v
end

-- The switch is the shared Kit.CreateSwitch (Kit.lua): the configuration and the welcome use the same one.
local CreateSwitch = Agio.Kit.CreateSwitch

local function BuildConfigContent(parent)
	local Theme = Agio.Theme
	---@class AgioConfigContent: Frame
	---@field _searchBox Frame the search box of the top bar
	---@field _searchDropdown Frame the results dropdown of the search box
	---@field _searchRows Button[] the dropdown's result rows
	---@field _seeAll Button the "see all results" row of the dropdown
	---@field _pageBuilders table the page builders by key
	---@field _moduleOrder string[] the module keys in sidebar order
	---@field _pageRows table the rows of each page
	---@field _scrollBar AgioSlimScrollBar|nil the scroll bar of the content
	---@field EnsureBuilt fun(self: AgioConfigContent)
	---@field ResetSearch fun(self: AgioConfigContent)
	---@field CancelConfirm fun(self: AgioConfigContent)
	---@field GetSearchResults fun(self: AgioConfigContent): table[]
	---@field GetSearchIndex fun(self: AgioConfigContent): table
	---@field CanSelectPage fun(self: AgioConfigContent, pageKey: string): boolean
	---@field SelectPage fun(self: AgioConfigContent, pageKey: string): boolean
	---@field GetPageKey fun(self: AgioConfigContent): string
	---@field GetRegistry fun(self: AgioConfigContent): table
	---@field GetSidebarOrder fun(self: AgioConfigContent): string[]
	---@field GetZone fun(self: AgioConfigContent, pageKey: string, zone: AgioConfigZone): table|nil
	---@field RevealZone fun(self: AgioConfigContent, pageKey: string, zone: AgioConfigZone): boolean
	---@field GetActionBar fun(self: AgioConfigContent, pageKey: string): Frame|nil
	local root = CreateFrame("Frame", nil, parent)
	-- Built by the page modules (UI/Config/Config*.lua) after the helpers below exist; declared here so every closure sees them.
	local SyncTooltipUI, EmitOfferColsChanged
	-- The page reset's confirmation (the header button asks for it); defined with the reset, below the page builders.
	local ConfirmResetPage
	root:SetAllPoints()

	-- Navigation: one entry per page. The top group (Appearance, Notifications) is fixed at the top of the sidebar, the
	-- modules follow the search box, and the data page is pinned at the bottom. A module page carries the module switch in
	-- the header; the general pages do not.
	-- The module entries come from the module registry (Agio.Modules): a module that is loaded lists the pages it registered.
	-- A module that is installed but off did not run, so it registered nothing: it keeps its entry from the catalog below,
	-- with its enable switch only. A module that is not installed has no entry at all.
	-- The catalog (Agio.Modules.Catalog) is read from the TOC of each installed addon (X-Agio-Module, X-Agio-Order,
	-- X-Agio-UsesSync). Its label is the window's text of the module (cfg_mod_<key>); a module without one shows its title.
	local function CatalogLabel(entry)
		local key = "cfg_mod_" .. entry.key
		local text = CT(key)
		if text == key then
			return entry.title
		end
		return text
	end

	-- The module entries of the sidebar, in order: the registered pages, then the catalog entries of installed modules that
	-- are not loaded (accounting among them, with its switch).
	local function ModuleNavItems()
		local items, seen = {}, {}
		local function Add(item)
			items[#items + 1] = item
			seen[item.key] = true
		end
		for _, spec in Agio.Modules.Each() do
			for _, page in ipairs(spec.pages) do
				if not seen[page.key] then
					Add({ key = page.key, label = CT(page.labelKey), addon = spec.addon,
						usesSync = page.usesSync, order = page.order, descKey = page.descKey })
				end
			end
		end
		-- A module that is installed but off registered nothing: its description is the window's "cfg_desc_<key>" text.
		for _, entry in ipairs(Agio.Modules.Catalog()) do
			if not seen[entry.key] and not Agio.Modules.Has(entry.key) then
				Add({ key = entry.key, label = CatalogLabel(entry), addon = entry.addon,
					usesSync = entry.usesSync, order = entry.order, descKey = "cfg_desc_" .. entry.key })
			end
		end
		table.sort(items, function(a, b)
			if a.order ~= b.order then return a.order < b.order end
			return a.key < b.key
		end)
		return items
	end

	local NAV_GROUPS = {
		{
			key = "top",
			title = CT("cfg_grp_general"),
			items = {
				{ key = "ui", label = CT("cfg_mod_ui"), descKey = "cfg_desc_ui" },
				{ key = "toasts", label = CT("cfg_mod_toasts"), descKey = "cfg_desc_toasts" },
				{ key = "game", label = CT("cfg_mod_game"), descKey = "cfg_desc_game" },
			},
		},
		{
			key = "modules",
			title = CT("cfg_grp_modules"),
			items = ModuleNavItems(),
		},
		{
			-- The prototype's "Agio" group, after the modules: the data page above the about page.
			key = "bottom",
			title = CT("cfg_grp_agio"),
			items = {
				{ key = "data", label = CT("cfg_mod_data"), descKey = "cfg_desc_data" },
				{ key = "about", label = CT("cfg_mod_about"), descKey = "cfg_desc_about" },
			},
		},
	}

	-- Every page is one frame, keyed by its navigation key ("ah", "accounting", "ui"...). A page has no tabs: its former tabs
	-- are sections of the same page.
	local MODULE_BY_KEY = {}
	local MODULE_ORDER = {}
	for g = 1, #NAV_GROUPS do
		local grp = NAV_GROUPS[g]
		for i = 1, #grp.items do
			local item = grp.items[i]
			item.group = grp.key
			-- The page's name in the language shown: read again when the language changes (issue #163).
			item.liveLabel = Agio.Strings.Live(item.label)
			MODULE_BY_KEY[item.key] = item
			MODULE_ORDER[#MODULE_ORDER + 1] = item
		end
	end

	local function IsModuleEnabled(modDef)
		if not modDef then return true end
		if modDef.configToggle then
			return Agio.Config.Get(modDef.configToggle) ~= false
		end
		if modDef.addon then
			return Agio.Modules.Enabled(modDef.addon)
		end
		return true
	end

	-- A module is listed in the navigation (its page can be selected, searched and resolved) when it is in the list.
	local function IsModuleListed(modDef)
		return modDef ~= nil
	end

	-- Left navigation (the prototype's .snav): the side color, full height above the footer.
	local sidebar = CreateFrame("Frame", nil, root)
	sidebar:SetWidth(SIDEBAR_W)
	-- The prototype's .snav starts 1 px inside the window's edge (the border), as Theme.Nav's side bar does.
	sidebar:SetPoint("TOPLEFT", root, "TOPLEFT", 1, 0)
	sidebar:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 1, 0)
	sidebar:SetClipsChildren(true)
	Theme.Paint(sidebar, "sidebar")

	-- Right host
	local rightHost = CreateFrame("Frame", nil, root)
	rightHost:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 0, 0)
	rightHost:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, ACTION_BAR_H)

	-- Page header, top to bottom: the breadcrumb (dim), the title row (the title on the left, the module switch and the page
	-- reset on the right) and the one-line description (dim). It sits on the window's background, as in the mockup.
	-- LayoutHeader sizes it to the measured lines.
	local header = CreateFrame("Frame", nil, rightHost)
	header:SetPoint("TOPLEFT", 0, 0)
	header:SetPoint("TOPRIGHT", 0, 0)

	local crumb = Theme.CreateText(header, "dim", 12)
	crumb:SetJustifyH("LEFT")
	local pageTitle = Theme.CreateText(header, "h2", "text")
	local pageDesc = Theme.CreateText(header, "dim", 12)
	pageDesc:SetJustifyH("LEFT")
	pageDesc:SetWordWrap(true)

	-- The page the window falls back to when the page asked for is not listed: the Auction House when it is listed, else the
	-- appearance page (which is always listed).
	local function FallbackModuleKey()
		local ah = MODULE_BY_KEY.ah
		if ah and IsModuleListed(ah) then
			return "ah"
		end
		return "ui"
	end

	-- Declared before the header switch: its onChange reads them (a later local would be a nil global there).
	local activeModule = FallbackModuleKey()
	local RequestToggleModule
	-- The page reset: it asks for the confirmation first (ConfirmResetPage). Off on a page that shows no preference.
	-- Prototype .bt.ghost.sm: a 24 px ghost button with the 12 px text and the refresh glyph.
	local resetPageBtn = Theme.Button.Create(header, { text = CT("cfg_reset_page"), variant = "small", role = "button.ghost", height = 24, icon = "refresh", iconSize = 14, minWidth = 0, onClick = function()
		if ConfirmResetPage then ConfirmResetPage() end
	end })
	FitButtonToLabel(resetPageBtn, 0)
	local moduleSwitch = CreateSwitch(header, {
		checked = false,
		onChange = function()
			local modDef = MODULE_BY_KEY[activeModule]
			if modDef then RequestToggleModule(modDef) end
		end,
	})
	moduleSwitch:SetPoint("RIGHT", resetPageBtn, "LEFT", -12, 0)
	-- Prototype .lb: the switch's caption in spaced capitals, muted.
	local moduleSwitchLbl = Theme.CreateText(header, "caps", "muted")
	moduleSwitchLbl:SetPoint("RIGHT", moduleSwitch, "LEFT", -8, 0)
	Theme.Text.SetComposed(moduleSwitchLbl, function() return Theme.Text.Upper(CT("cfg_module_switch")) end)

	-- The scrolling content: the sections sit on the window's background, each one in its own panel (see CreatePageBuilder).
	local contentPanel = CreateFrame("Frame", nil, rightHost)
	contentPanel:SetClipsChildren(true)

	-- Sizes the header to its measured lines and places the title row and the content panel under it. Called on every page
	-- change and on every font change, so a larger text never overlaps the rows.
	local function LayoutHeader()
		-- The prototype order: the title, the breadcrumb under it, then the description. The module switch and the page
		-- reset sit on the breadcrumb line, at the right edge.
		local pad = PagePad()
		local _, titlePx = Theme.FontFor("h2")
		local lineTop = pad - 4
		local y = lineTop + (titlePx == 20 and 2 or 1)
		pageTitle:ClearAllPoints()
		pageTitle:SetPoint("TOPLEFT", header, "TOPLEFT", PagePad(), -y)
		lineTop = lineTop + titlePx * TITLE_LINE + 2
		y = math.floor(lineTop + TEXT_RISE + 0.5)
		local crumbLineY = y
		if crumb:IsShown() then
			crumb:ClearAllPoints()
			crumb:SetPoint("TOPLEFT", header, "TOPLEFT", PagePad(), -y)
			local crumbH = MeasureText(crumb, "GetStringHeight", 12)
			crumbLineY = y + crumbH / 2
		end
		resetPageBtn:ClearAllPoints()
		-- The controls sit on the bottom line of the heading, a little above the middle of the breadcrumb.
		resetPageBtn:SetPoint("RIGHT", header, "TOPRIGHT", -PagePad(), 4 - crumbLineY)
		y = math.floor(lineTop + CRUMB_LINE + 10 + TEXT_RISE + 1)
		if pageDesc:IsShown() then
			pageDesc:ClearAllPoints()
			pageDesc:SetPoint("TOPLEFT", header, "TOPLEFT", PagePad(), -y)
			pageDesc:SetPoint("RIGHT", header, "RIGHT", -PagePad(), 0)
			y = y + MeasureText(pageDesc, "GetStringHeight", 12)
		end
		local headerH = y + 4
		header:SetHeight(headerH)
		contentPanel:ClearAllPoints()
		contentPanel:SetPoint("TOPLEFT", rightHost, "TOPLEFT", 0, -headerH)
		contentPanel:SetPoint("BOTTOMRIGHT", rightHost, "BOTTOMRIGHT", 0, 0)
	end
	Theme.OnFontsChanged(LayoutHeader)
	LayoutHeader()

	local scrollListeners = {}
	local function NotifyScroll()
		for i = 1, #scrollListeners do
			Agio.SafeCall("config", "page.scroll", scrollListeners[i])
		end
	end

	local scrollWrap, scrollFrame, scrollChild, scrollBar = Agio.UI.CreateSlimScrollFrame(contentPanel, {
		barWidth = SCROLL_BAR_W,
		wheelStep = 34,
		onScroll = NotifyScroll,
	})
	-- The scroll builder returns nil only outside the client (no CreateFrame); this window is built in the client.
	---@cast scrollWrap AgioKitScrollContainer
	---@cast scrollFrame ScrollFrame
	---@cast scrollBar AgioSlimScrollBar
	-- The page starts PagePad from the navigation's edge (the prototype's .cfg-body padding), so no extra inset on the left.
	scrollWrap:SetPoint("TOPLEFT", contentPanel, "TOPLEFT", 0, -4)
	scrollWrap:SetPoint("BOTTOMRIGHT", contentPanel, "BOTTOMRIGHT", 0, 0)

	-- Disabled module banner (the module's pages are not reachable while it is off)
	local disabledBanner = CreateFrame("Frame", nil, contentPanel)
	disabledBanner:SetAllPoints()
	disabledBanner:Hide()

	local disabledMsg = Theme.CreateText(disabledBanner, "text", 12)
	disabledMsg:SetPoint("CENTER", 0, 18)

	local disabledEnableBtn = Theme.Button.Create(disabledBanner, { text = "", width = 160, height = 26 })
	disabledEnableBtn:SetPoint("CENTER", 0, -14)
	local refitEnableBtn = FitButtonToLabel(disabledEnableBtn, 160)
	Theme.SetButtonActive(disabledEnableBtn, true)

	-- Inline Confirm Modal inside the window: module toggles (reload) and the pages' own confirmations (ctx.Confirm)
	local confirmOverlay = CreateFrame("Frame", nil, root)
	confirmOverlay:SetAllPoints()
	confirmOverlay:SetFrameLevel(root:GetFrameLevel() + 40)
	confirmOverlay:EnableMouse(true)
	local overlayBg = confirmOverlay:CreateTexture(nil, "BACKGROUND")
	overlayBg:SetAllPoints()
	Agio.Theme.Color(overlayBg, "fill", 0, 0, 0, 0.72)
	confirmOverlay:Hide()

	-- The confirmation is a window: a title bar (title and close, placed by the skin) above the skin's frame art, and a
	-- content frame above the window's fill for the message and the buttons. Painted last, once the bar exists.
	---@class AgioThemeConfirmBox: Frame
	---@field titleBar Frame
	local confirmBox = CreateFrame("Frame", nil, confirmOverlay) --[[@as AgioThemeConfirmBox]]
	local CONFIRM_W, CONFIRM_H = 380, 128
	confirmBox:SetSize(CONFIRM_W, CONFIRM_H)
	confirmBox:SetPoint("CENTER")

	local pendingConfirmFn = nil
	local confirmBar = CreateFrame("Frame", nil, confirmBox)
	confirmBar:SetHeight(Agio.Theme.TitleBar.Height())
	confirmBar:SetPoint("TOPLEFT", 1, -1)
	confirmBar:SetPoint("TOPRIGHT", -1, -1)
	confirmBox.titleBar = confirmBar

	local confirmContent = CreateFrame("Frame", nil, confirmBox)
	confirmContent:SetAllPoints(confirmBox)
	confirmContent:SetFrameLevel(confirmBox:GetFrameLevel() + 2)

	-- Closing the confirmation is a cancel.
	local confirmClose = Agio.Theme.Button.CreateClose(confirmBar, function()
		pendingConfirmFn = nil
		confirmOverlay:Hide()
	end)

	local confirmTitle = Agio.Theme.Text.Create(confirmBar, "bar_title", Agio.Theme.TitleBar.Value("title_size", 12))
	confirmTitle:SetWordWrap(false)
	Agio.Theme.TitleBar.Place(confirmBox, confirmBar, confirmTitle, confirmClose, { titleInset = 10, closeInset = 4 })
	if Theme.OnChange then
		Theme.OnChange(function()
			confirmBar:SetHeight(Agio.Theme.TitleBar.Height())
			Agio.Theme.TitleBar.Place(confirmBox, confirmBar, confirmTitle, confirmClose, { titleInset = 10, closeInset = 4 })
		end)
	end

	local confirmMsg = Theme.CreateText(confirmContent, "text", 11)
	confirmMsg:SetPoint("TOPLEFT", confirmBar, "BOTTOMLEFT", 13, -10)
	confirmMsg:SetWidth(CONFIRM_W - 2 * 14)
	confirmMsg:SetJustifyH("LEFT")
	confirmMsg:SetWordWrap(true)

	-- The confirm button is marked so a test can tell it apart from a page button with the same label.
	local confirmOkBtn = Theme.Button.Create(confirmContent, { text = "", width = 150, height = 24, onClick = function()
		confirmOverlay:Hide()
		local fn = pendingConfirmFn
		pendingConfirmFn = nil
		if type(fn) == "function" then
			Agio.SafeCall("config", "addon.toggleConfirm", fn)
		end
	end })
	confirmOkBtn:SetPoint("BOTTOMRIGHT", -12, 12)
	confirmOkBtn._agioConfirmOk = true
	Theme.SetButtonActive(confirmOkBtn, true)

	local confirmCancelBtn = Theme.Button.Create(confirmContent, { text = CT("cfg_cancel"), width = 92, height = 24, onClick = function()
		pendingConfirmFn = nil
		confirmOverlay:Hide()
	end })
	confirmCancelBtn:SetPoint("RIGHT", confirmOkBtn, "LEFT", -8, 0)
	confirmCancelBtn._agioConfirmCancel = true
	Theme.Paint(confirmBox, "popup", { kind = "modal" })

	-- The buttons size to their labels (the OK label is set per prompt) and are measured again on a font change.
	local function FitConfirmButtons()
		Theme.FitButton(confirmOkBtn, 150)
		Theme.FitButton(confirmCancelBtn, 92)
	end
	-- The message is centred in the room of the usual box, between the bar (and its 11 px) and the buttons. When it needs more
	-- lines than that room holds (a long text, a large text size) the box grows by the difference, so it is never cut.
	local function FitConfirmBox()
		local room = CONFIRM_H - 2 * (confirmBar:GetHeight() + 11)
		confirmMsg:SetHeight(0)
		local textH = math.max(room, MeasureText(confirmMsg, "GetStringHeight", 14))
		confirmMsg:SetHeight(textH)
		confirmBox:SetHeight(CONFIRM_H + textH - room)
	end
	local function FitConfirm()
		FitConfirmButtons()
		FitConfirmBox()
	end
	FitConfirm()
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(FitConfirm)
	end

	-- Shows the modal inside this window; `onOk` runs only when the player confirms (Cancel discards it).
	local function ShowConfirm(title, message, okLabel, onOk)
		confirmTitle:SetText(title)
		confirmMsg:SetText(message)
		confirmOkBtn._label:SetText(okLabel)
		pendingConfirmFn = onOk
		confirmOverlay:Show()
		Agio.Theme.Text.OnContainerShown(confirmOverlay)
		FitConfirm()
	end

	-- Bottom fixed action bar
	local actionBar = CreateFrame("Frame", nil, root)
	actionBar:SetHeight(ACTION_BAR_H)
	actionBar:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT", 0, 0)
	actionBar:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(actionBar, "footer")

	-- The scroll bar runs along the window's edge, from the breadcrumb down past the action bar, as the prototype's.
	scrollBar:SetParent(root)
	scrollBar:SetFrameLevel(actionBar:GetFrameLevel() + 2)
	scrollBar:ClearAllPoints()
	scrollBar:SetPoint("TOPRIGHT", contentPanel, "TOPRIGHT", 0, SCROLL_BAR_RISE)
	scrollBar:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)

	-- The prototype's .cfg-bar buttons: 30 px, sized to their label (no minimum width), 8 px apart, centred 4 px higher.
	local saveBtn = Theme.Button.Create(actionBar, { text = CT("cfg_save"), variant = "primary", minWidth = 0, height = 30 })
	local function PlaceSave(right)
		saveBtn:ClearAllPoints()
		saveBtn:SetPoint("RIGHT", actionBar, "RIGHT", -(right or PagePad()), 0)
	end
	PlaceSave()
	Theme.OnChange(function()
		PlaceSave()
		LayoutHeader()
	end)
	FitButtonToLabel(saveBtn, 0)

	local cancelBtn = Theme.Button.Create(actionBar, { text = CT("cfg_cancel"), minWidth = 0, height = 30, variant = "ghost" })
	cancelBtn:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0)
	FitButtonToLabel(cancelBtn, 0)

	-- Left of Cancel: the unsaved hint, or the reload button after a save that changed the style.
	local dirtyLbl = Theme.CreateText(actionBar, "dim", 10)
	dirtyLbl:SetPoint("RIGHT", cancelBtn, "LEFT", -12, 0)
	dirtyLbl:SetText(CT("cfg_unsaved"))
	dirtyLbl:Hide()

	-- A reload is pending: a style save that needs one, or a module switch (it takes effect at the next reload). The flag
	-- lives as long as the window, so the reload button keeps glowing across pages and window opens until the player reloads.
	local needsReload = false
	local initialAddonState = {}
	local function HasPendingReload()
		for addon, initial in pairs(initialAddonState) do
			if Agio.Modules.Enabled(addon) ~= initial then return true end
		end
		return false
	end
	local reloadPulsing = false
	local reloadBtn = Theme.Button.Create(actionBar, { text = CT("cfg_reload_ui"), width = 112, height = 28, onClick = function()
		-- The core asks the reload (Agio.RequestReload) and shows the refusal itself; this notice is for a missing ReloadUI only.
		if not Agio.RequestReload("config.reload") then
			Agio.Kit.Notify(CT("cfg_reload_unavailable"), "warn")
		end
	end })
	reloadBtn:SetPoint("RIGHT", cancelBtn, "LEFT", -12, 0)
	Theme.SetButtonActive(reloadBtn, true)
	FitButtonToLabel(reloadBtn, 112)
	reloadBtn:Hide()

	-- State
	-- The search (issue #19). `typed` is the search box's text (trimmed; "" when it is empty) and drives the dropdown. `searchView`
	-- is true while the full results page ("See all") is on screen, the only state in which the page is replaced by results.
	local typed = ""
	local searchView = false
	local searchIndex = nil    -- { entries } of every option, built by EnsureSearchIndex
	local indexDirty = true    -- the index is built again before the next search (language, modules, preferences changed)
	local searchResults = {}   -- the dropdown's results, in order (ConfigWindow.MatchQuery)
	local searchPick = 1       -- the highlighted result of the dropdown
	local sidebarBtns = {}
	local pageFrames = {}
	local pageRows = {}
	local builtPages = {}
	local registry = {}
	local offerColSyncers = {}
	local tooltipSyncers = {}
	local configControlSyncers = {}
	local baseSnapshot = nil
	local PAGE_BUILDERS = {}

	local sidebarOrder = {}    -- the module keys in the order they are listed in the sidebar
	local SelectModule
	local RebuildPage
	local RebuildSearch
	local EnsurePage
	local EnsureSearchIndex
	local RefreshDropdown
	local CloseDropdown
	local PickSearchResult
	local HighlightSearchResult
	local ShowSearchResultsPage

	local function ActiveKey()
		if searchView then return SEARCH_KEY end
		return activeModule
	end

	-- The search of the options is stale: the index is built again on the next search, and an open dropdown is searched again.
	local function MarkSearchStale()
		indexDirty = true
		if RefreshDropdown and searchView == false and typed ~= "" then
			RefreshDropdown()
		elseif RebuildSearch and searchView then
			RebuildSearch()
		end
	end

	function RequestToggleModule(modDef)
		if not modDef then return end
		if modDef.configToggle then
			local nextVal = not (Agio.Config.Get(modDef.configToggle) ~= false)
			Agio.Config.Set(modDef.configToggle, nextVal)
			SelectModule(activeModule)
			MarkSearchStale()
			return
		end
		if not modDef.addon then return end
		local currentlyOn = Agio.Modules.Enabled(modDef.addon)
		if initialAddonState[modDef.addon] == nil then
			initialAddonState[modDef.addon] = currentlyOn
		end
		-- The addon list is switched now and takes effect at the next reload: the reload button glows until then.
		Agio.Modules.SetEnabled(modDef.addon, not currentlyOn)
		needsReload = HasPendingReload()
		Agio.Log("info", "config", "module.switch", "Module switched; reload pending", {
			addon = modDef.addon,
			enabled = not currentlyOn,
			needsReload = needsReload,
		})
		SelectModule(activeModule)
		MarkSearchStale()
	end

	local function CaptureConfigSnapshot()
		if not Agio.db and Agio.Config and Agio.Config.Init then Agio.Config.Init() end
		local snap = {}
		local snapshotKeys = SnapshotKeys()
		for i = 1, #snapshotKeys do
			local k = snapshotKeys[i]
			local val = (Agio.db and Agio.db[k] ~= nil) and Agio.db[k] or (Agio.Config and Agio.Config.Get and Agio.Config.Get(k))
			snap[k] = DeepCopyValue(val)
		end
		local wl = Agio.db and Agio.db.windowLayout
		snap._ahBuyLayout = DeepCopyValue(type(wl) == "table" and wl.ah_buy or nil)
		snap._ahOffersLayout = DeepCopyValue(type(wl) == "table" and wl.ah_offers or nil)
		return snap
	end

	-- The snapshot keys changed since this open of the window (the baseline of Save and Cancel).
	local function ChangedSinceOpen()
		local keys = {}
		if not baseSnapshot then return keys end
		local cur = CaptureConfigSnapshot()
		local snapshotKeys = SnapshotKeys()
		for i = 1, #snapshotKeys do
			local k = snapshotKeys[i]
			if not ValuesEqual(cur[k], baseSnapshot[k]) then
				keys[#keys + 1] = k
			end
		end
		if not ValuesEqual(cur._ahBuyLayout, baseSnapshot._ahBuyLayout) then
			keys[#keys + 1] = "windowLayout.ah_buy"
		end
		if not ValuesEqual(cur._ahOffersLayout, baseSnapshot._ahOffersLayout) then
			keys[#keys + 1] = "windowLayout.ah_offers"
		end
		return keys
	end

	local function HasPendingChanges()
		return #ChangedSinceOpen() > 0
	end

	-- The schema page (Agio.Enums.ConfigPage) of a navigation key: the enum's name in upper case, except the professions page
	-- ("prof"), whose preferences are tagged PROFESSIONS.
	local SCHEMA_PAGE_OF_KEY = { prof = "PROFESSIONS" }

	-- The preferences of a page, sorted: what "Restablecer esta página" resets. Every schema field tagged with the page's
	-- ConfigPage counts (its columns and column order included, the grids keep theirs there), as long as the window saves
	-- and cancels it (SnapshotKeys: a preference the window does not carry, such as the Buy selector's ahQtyUnit or the Sniper's settings, is left
	-- alone). The keys its rows edit count too. Window state (ConfigPage.STATE) is never one of them, and neither is the
	-- module switch (configToggle), which is the module's on/off. The offer grid's columns, order and Buy split are not
	-- schema fields: the page's reset hook (PageReset) resets them, and ResetCurrentPage runs it too.
	local function PageKeysOf(pageKey)
		if type(pageKey) ~= "string" then return {} end
		local modDef = MODULE_BY_KEY[pageKey]
		local skip = modDef and modDef.configToggle or nil
		local tag = SCHEMA_PAGE_OF_KEY[pageKey] or pageKey:upper()
		local statePage = Agio.Enums.ConfigPage.STATE
		local carried = {}
		local snapshotKeys = SnapshotKeys()
		for i = 1, #snapshotKeys do
			carried[snapshotKeys[i]] = true
		end
		local seen = {}
		local fields = Agio.ConfigSchema.FIELDS
		for i = 1, #fields do
			if fields[i].page == tag and carried[fields[i].key] then
				seen[fields[i].key] = true
			end
		end
		local entry = registry[pageKey]
		if entry then
			for key in pairs(entry.keys) do
				seen[key] = true
			end
		end
		local out = {}
		for key in pairs(seen) do
			local field = Agio.ConfigSchema.BY_KEY[key]
			if key ~= skip and field and field.page ~= statePage and field.default ~= nil then
				out[#out + 1] = key
			end
		end
		table.sort(out)
		return out
	end

	-- A page can be reset when it shows a preference or registered a reset hook. A page with neither (the About page) cannot.
	local function CanResetPage(pageKey)
		local entry = registry[pageKey]
		return #PageKeysOf(pageKey) > 0 or (entry ~= nil and #entry.resets > 0)
	end

	local function SyncActionBar()
		local dirty = HasPendingChanges()
		if needsReload then
			reloadBtn:Show()
			dirtyLbl:Hide()
			if not reloadPulsing and Agio.Motion and type(Agio.Motion.Pulse) == "function" then
				reloadPulsing = true
				Agio.Motion.Pulse(reloadBtn, 0.45, 1.0, 0.75)
			end
		else
			if reloadPulsing and Agio.Motion and type(Agio.Motion.Stop) == "function" then
				Agio.Motion.Stop(reloadBtn)
				reloadPulsing = false
			end
			reloadBtn:Hide()
			dirtyLbl:SetShown(dirty)
		end
	end

	local function SyncAllConfigControls()
		for i = 1, #configControlSyncers do
			configControlSyncers[i]()
		end
	end

	-- The one-line description of a page (its descKey text), or nil when the page has none.
	local function DescOf(modDef)
		local key = modDef and modDef.descKey
		if not key then return nil end
		local text = CT(key)
		if text == key then return nil end
		return text
	end

	-- The breadcrumb of a page: "General > Apariencia" on the top group, "Modules > Casa de subastas" on the modules; the
	-- pages pinned at the foot of the sidebar show the window's name only.
	local function BreadcrumbOf(modDef)
		if modDef.group == "top" then
			return CT("cfg_crumb", CT("cfg_crumb_general"), modDef.label)
		end
		if modDef.group == "modules" then
			return CT("cfg_crumb", CT("cfg_crumb_modules"), modDef.label)
		end
		return CT("cfg_crumb_root")
	end

	-- The header follows the page on screen (or the search results): breadcrumb, title, description, module switch and reset.
	local function SyncHeader()
		local searching = searchView
		local modDef = MODULE_BY_KEY[activeModule]
		local title = searching and CT("cfg_results_title") or (modDef and modDef.label or "")
		pageTitle:SetText(Theme.Enum("tt") == "upper" and Theme.Text.Upper(title) or title)
		crumb:SetShown(not searching and modDef ~= nil)
		if not searching and modDef then
			crumb:SetText(BreadcrumbOf(modDef))
		end
		local desc = (not searching) and DescOf(modDef) or nil
		pageDesc:SetShown(desc ~= nil)
		if desc then
			pageDesc:SetText(desc)
		end
		local hasSwitch = not searching and modDef ~= nil and (modDef.addon ~= nil or modDef.configToggle ~= nil)
		moduleSwitch:SetShown(hasSwitch)
		moduleSwitchLbl:SetShown(hasSwitch)
		if hasSwitch then
			moduleSwitch:SetChecked(IsModuleEnabled(modDef))
		end
		-- The page reset is offered on an enabled page that shows preferences or has a reset hook (greyed on the search results,
		-- on a module that is off and on About).
		local canReset = not searching and modDef ~= nil and IsModuleEnabled(modDef) and CanResetPage(activeModule)
		resetPageBtn:SetEnabled(canReset)
		resetPageBtn:SetAlpha(canReset and 1.0 or 0.45)
		LayoutHeader()
	end

	-- Layout of a page: the rows stack from the top. The y of each row is the sum of the heights of the rows above it, so a
	-- row whose height changed (a wrapped text that grew) moves every row below it. Gap entries have no frame and only add
	-- their height. Called on every build, every change and every font change (Theme.OnFontsChanged).
	local pageHeights = {}
	-- The top of each section panel, from the top of its page (set by LayoutPage): the guided tour scrolls to a section with it.
	local panelTop = setmetatable({}, { __mode = "k" })
	local relaying = false
	local function LayoutPage(key)
		local page = pageFrames[key]
		if not page then return end
		-- The page is the whole content column: its rows keep PagePad from each side (the prototype's .cfg-body padding), and
		-- the scroll bar sits in the gutter on the right, outside the rows.
		local availW = math.max(300, math.floor(contentPanel:GetWidth() or 680))
		local rows = pageRows[key]
		local maxBottom = 0
		local pad = PagePad()
		local top = Agio.Theme.Num("gap") - 6.7
		-- A page taller than the view shows the scroll bar, and its rows (and the action bar's buttons) leave it its width.
		local right = pad + ((pageHeights[key] or 0) > (scrollFrame:GetHeight() or 0) and SCROLL_BAR_W or 0)
		local function RowH(r)
			return r.h or (r.frame and r.frame:GetHeight()) or ROW_MIN_H
		end
		-- The panels of the sections: a panel marker (panelStart) has no height; the rows that follow it, while they carry its
		-- panel, span it from the first one's top to the last one's bottom. A panel with no row is hidden.
		local panels = {}
		if rows then
			for i = 1, #rows do
				local r = rows[i]
				if r.panelStart then
					panels[r.panelStart] = {}
				elseif r.frame then
					local h = RowH(r)
					local ext = r.panel and panels[r.panel] or nil
					if ext and not ext.top then
						ext.top = top
						top = top + PANEL_PAD
					end
					r.frame:ClearAllPoints()
					-- Whole pixels: a frame between two loses its 1 px edge.
					r.y = -math.floor(top + 0.5)
					r.frame:SetPoint("TOPLEFT", page, "TOPLEFT", pad, r.y)
					r.frame:SetPoint("TOPRIGHT", page, "TOPRIGHT", -right, r.y)
					if r.h then
						r.frame:SetHeight(r.h)
					end
					if top + h > maxBottom then
						maxBottom = top + h
					end
					if ext then
						ext.bottom = top + h + PANEL_PAD - 1 -- the last row has no rule
						ext.last = r
					end
					local after = rows[i + 1]
					local isLast = ext and not (after and after.frame and after.panel == r.panel)
					top = top + h + (r.panel and (isLast and PANEL_PAD - 1 or 0) or ROW_GAP)
				else
					-- A gap: only its height adds to the rows below.
					top = top + (r.h or 0)
				end
			end
			for box, ext in pairs(panels) do
				box:ClearAllPoints()
				if ext.top then
					local boxTop, boxBottom = math.floor(ext.top + 0.5), math.floor(ext.bottom + 0.5)
					panelTop[box] = boxTop
					box:SetPoint("TOPLEFT", page, "TOPLEFT", pad, -boxTop)
					box:SetPoint("TOPRIGHT", page, "TOPRIGHT", -right, -boxTop)
					box:SetHeight(boxBottom - boxTop)
					box:Show()
				else
					box:Hide()
				end
			end
			-- The separator under a row is hidden on the last row of its panel.
			for i = 1, #rows do
				local r = rows[i]
				if r.sep then
					local ext = r.panel and panels[r.panel] or nil
					r.sep:SetShown(not (ext and ext.last == r))
				end
			end
		end
		local contentH = math.max(120, maxBottom + 16)
		page:SetSize(availW, contentH)
		local known = pageHeights[key]
		pageHeights[key] = contentH
		if known ~= contentH and not relaying then
			relaying = true
			LayoutPage(key)
			relaying = false
			return
		end
		if key == ActiveKey() then
			scrollWrap:UpdateScroll(contentH)
			PlaceSave(right)
			NotifyScroll()
		end
	end
	-- A row of buttons that flows (FlowButtons) and keeps its page in step: it re-flows on every font change and on
	-- every width change of the row, and the page is re-stacked whenever the row height changes.
	local function ManageButtonRow(pageKey, row, entry, buttons, gap, lineH)
		local busy = false
		local function Reflow()
			if busy then return end
			busy = true
			entry.h = FlowButtons(row, buttons, gap, lineH)
			LayoutPage(pageKey)
			busy = false
		end
		row:SetScript("OnSizeChanged", function()
			Theme.Window.Resized(row, "config.btnrow", Reflow)
		end)
		Theme.OnFontsChanged(Reflow)
		Reflow()
		return Reflow
	end

	-- =========================================================================
	-- Row builder of a page. A page module builds its sections and rows through `b`; the same calls build the full results
	-- page when `opts.filter` is set (only the rows whose key is matched, ConfigWindow.MatchQuery) and the search index when
	-- `opts.index` is set: the index build records every row (label, help line, keywords, section) and builds none.
	-- `opts.registry` (a normal build) records the preference keys each row edits, for the window's coverage test.
	-- =========================================================================
	local function CreatePageBuilder(page, tracked, key, opts)
		opts = opts or {}
		local filter = opts.filter        -- { keys = { [SearchKey] = true }, pageName = text } for the full results page
		local index = opts.index          -- { entries = {}, pageLabel = text } for the search index
		local reg = opts.registry         -- { keys = {}, sections = {} } of a normal build
		local layoutKey = opts.layoutKey or key
		local api = {}
		local section = nil               -- the current section: { title, emitted }
		local panel = nil                 -- the panel of the current section: its rows are drawn on it
		local openBlocks = nil            -- the frames of the current section when it has no panel (Section, `open`)

		-- A panel is the box of one section. Its marker is tracked before the section's rows (it has no height), and the box is
		-- created with the section, so it is drawn under the controls that the rows build afterwards.
		local function NewPanel()
			local box = CreateFrame("Frame", nil, page)
			Theme.Paint(box, "panel")
			box:Hide()
			tracked[#tracked + 1] = { panelStart = box, h = 0 }
			return box
		end

		local function Track(f, h)
			local entry = { frame = f, h = h, panel = panel }
			tracked[#tracked + 1] = entry
			if openBlocks then openBlocks[#openBlocks + 1] = f end
			return entry
		end

		-- Tags a row with its search key. The search index is built in the language shown, so the key is read again after a change
		-- of language (issue #163).
		local function BindSearchKey(entry, label)
			local liveLabel = Agio.Strings.Live(label)
			local liveSection = section and Agio.Strings.Live(section.title) or nil
			entry.liveSearchKey = function()
				return SearchKey(key, liveSection and liveSection(), liveLabel())
			end
			entry.searchKey = entry.liveSearchKey()
		end

		-- The accent heading of a section: it sits above the panel, not in it.
		local function EmitSectionHeader(title)
			local row = SectionHeading(page, title)
			local entry = { frame = row, h = SECTION_HEAD_H }
			tracked[#tracked + 1] = entry
			return entry
		end

		-- In the search results a section header is shown only before its first matching row.
		local function EnsureSection()
			if filter and section and not section.emitted then
				section.emitted = true
				EmitSectionHeader(CT("cfg_results_section", filter.pageName, section.title))
			end
		end

		-- The rows of a block are indexed or matched by label. In the index build a row is recorded and not built (Visible is false,
		-- so the builder returns before it makes a frame). In the full results page a row is shown when its key was matched.
		local function Visible(label, rowOpts)
			if index then
				if type(label) == "string" and label ~= "" then
					rowOpts = rowOpts or {}
					local entry = {
						key = SearchKey(key, section and section.title, label),
						pageKey = key,
						pageLabel = index.pageLabel,
						section = section and section.title or nil,
						label = label,
						hint = type(rowOpts.hint) == "string" and rowOpts.hint or nil,
						kw = type(rowOpts.kw) == "string" and KeywordsOf(rowOpts.kw) or nil,
					}
					if not entry.hint and type(rowOpts.hintFn) == "function" then
						local ok, text = Agio.SafeCall("config", "search.hint", rowOpts.hintFn)
						if ok and type(text) == "string" then
							entry.hint = text
						end
					end
					index.entries[#index.entries + 1] = PrepareSearchEntry(entry)
				end
				return false
			end
			if not filter then return true end
			if type(label) ~= "string" then return false end
			local hit = filter.keys[SearchKey(key, section and section.title, label)] == true
			if hit then
				EnsureSection()
			end
			return hit
		end

	-- A reset hook of the page, run by the page reset and by Reset every setting (see ResetPreferenceKeys). It resets what the
		-- page owns outside the schema, such as the offer grid. A search build has no registry, so it keeps no hook.
		local function PageReset(fn)
			if not reg or filter or type(fn) ~= "function" then return end
			reg.resets[#reg.resets + 1] = fn
		end

		-- The keys of the row being built: Register sets them, and the next row (ControlRow) or block (Custom) takes them.
		local pendingKeys = nil

		local function Register(keys)
			pendingKeys = nil
			if not reg or keys == nil then return end
			if type(keys) == "string" then keys = { keys } end
			for i = 1, #keys do
				reg.keys[keys[i]] = (reg.keys[keys[i]] or 0) + 1
			end
			pendingKeys = keys
		end

		-- Records a tracked row under each preference key it edits (reg.rows), so the guided tour finds the row by its key.
		local function AttachKeys(entry, keys)
			if not reg or not reg.rows or keys == nil or entry.keys then return end
			if type(keys) == "string" then keys = { keys } end
			entry.keys = keys
			for i = 1, #keys do
				local list = reg.rows[keys[i]] or {}
				reg.rows[keys[i]] = list
				list[#list + 1] = entry
			end
		end

		-- Live controls: a normal build keeps their syncers for every CONFIG_CHANGED; the search results sync once.
		local function AddSync(fn)
			fn()
			if not filter then
				configControlSyncers[#configControlSyncers + 1] = fn
			end
		end

		-- A row: one full-width line of its panel. The label is on the left with a dim help line under it (`rowOpts.hint`, or
		-- `rowOpts.hintFn` read live, which returns it or nil); the controls are on the right (`controls` is left to right; they
		-- stack from the right edge and the label stops before the first one). A thin separator sits under the row (LayoutPage
		-- hides it on the last row of a panel). The row height follows the measured text on every font change.
		local function ControlRow(label, makeControls, rowOpts)
			rowOpts = rowOpts or {}
			local rowKeys = pendingKeys
			pendingKeys = nil
			local row = CreateFrame("Frame", nil, page)
			row:SetHeight(ROW_MIN_H)
			local sep = row:CreateTexture(nil, "ARTWORK")
			sep:SetHeight(1)
			sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", ROW_TEXT_LEFT, 0)
			sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -ROW_TEXT_LEFT, 0)
			Agio.Theme.Color(sep, "rule", 1, 1, 1, 0.06)
			local entry = Track(row, ROW_MIN_H)
			entry.sep = sep
			AttachKeys(entry, rowKeys)
			-- The key of the row (ConfigWindow.SearchKey): a search result finds the row by it and flashes it.
			if type(label) == "string" and label ~= "" then
				BindSearchKey(entry, label)
			end

			local txt = Theme.CreateText(row, "strong", "text")
			txt:SetJustifyH("LEFT")
			txt:SetWordWrap(true)
			txt:SetText(label or "")

			local hint = nil
			if rowOpts.hint or rowOpts.hintFn then
				hint = Theme.CreateText(row, "small", "muted")
				hint:SetJustifyH("LEFT")
				hint:SetWordWrap(true)
				hint:SetSpacing(HINT_SPACING)
				-- The label and the help line sit on the prototype's line boxes (TEXT_TOP, HINT_TOP).
				txt:SetPoint("TOPLEFT", row, "TOPLEFT", ROW_TEXT_LEFT, -TEXT_TOP)
				hint:SetPoint("TOPLEFT", txt, "TOPLEFT", 0, -HINT_TOP)
			else
				txt:SetPoint("LEFT", row, "LEFT", ROW_TEXT_LEFT, 0)
			end

			local controls = makeControls and makeControls(row) or {}
			local right = nil
			for i = #controls, 1, -1 do
				local c = controls[i]
				c:ClearAllPoints()
				if right then
					c:SetPoint("RIGHT", right, "LEFT", -CTL_GAP, 0)
				else
					c:SetPoint("RIGHT", row, "RIGHT", -ROW_TEXT_LEFT, 0)
				end
				right = c
			end
			-- The texts take the room left of the controls as a width of their own: a second anchor on a control's middle would
			-- also set their height.
			local function FitTexts()
				local w = row:GetWidth() or 0
				if w <= 0 then
					w = (contentPanel:GetWidth() or 0) - 2 * PagePad()
				end
				w = w - 2 * ROW_TEXT_LEFT
				for i = 1, #controls do
					w = w - (controls[i]:GetWidth() or 0) - (i > 1 and CTL_GAP or TEXT_GAP)
				end
				w = math.max(80, w)
				txt:SetWidth(w)
				if hint then
					hint:SetWidth(w)
				end
			end

			-- The help line is written again on each layout, which also runs after a change of language: it is read in the language
			-- shown, never as the text the row was built with (issue #163).
			local liveHint = rowOpts.hint and Agio.Strings.Live(rowOpts.hint) or nil
			local function HintText()
				return rowOpts.hintFn and rowOpts.hintFn() or (liveHint and liveHint()) or nil
			end

			local function Refit()
				FitTexts()
				if hint then
					local hintText = HintText()
					hint:SetText(hintText or "")
					hint:SetShown(hintText ~= nil and hintText ~= "")
				end
				-- The line boxes of the prototype (1.4 of the font size), or the measured text when it is taller (a wrapped text).
				local textH = math.max(LINE_LABEL, MeasureText(txt, "GetStringHeight", 14))
				if hint and hint:IsShown() then
					textH = textH + 2 + math.max(LINE_HINT, MeasureText(hint, "GetStringHeight", 11))
				end
				for i = 1, #controls do
					textH = math.max(textH, controls[i]:GetHeight() or 0)
				end
				-- The rule under the row is 1 px of the row's height (the prototype's .cfg-row border-bottom).
				local h = math.max(ROW_MIN_H, textH + 2 * ROW_PAD + 1)
				row:SetHeight(h)
				entry.h = h
				LayoutPage(layoutKey)
			end
			Theme.OnFontsChanged(Refit)
			Refit()
			local lastW = row:GetWidth()
			row:HookScript("OnSizeChanged", function(_, w)
				if w and w ~= lastW then
					Theme.Window.Resized(row, "config.row", function()
						local curW = row:GetWidth()
						if curW and curW ~= lastW then
							lastW = curW
							Refit()
						end
					end)
				end
			end)
			return {
				row = row, entry = entry, txt = txt, controls = controls,
				Refit = Refit,
				Refresh = function()
					if hint and rowOpts.hintFn then
						Refit()
					end
				end,
			}
		end

		--- Starts a section: its accent heading (emitted lazily in the search results), then its panel, which holds its rows.
		--- The section is recorded under its title key (`titleKey`, default the title), for ConfigWindow.GetGroupFrames.
		---@param title string
		---@param bare boolean|nil true for a block that carries its own title: no heading above its panel
		---@param titleKey string|nil the key of the section's title (the guided tour finds the section by it)
		---@param open boolean|nil true for a block that draws its own cards: they stand on the page, with no panel around them
		function api.Section(title, bare, titleKey, open)
			if index then
				section = { title = title, emitted = true }
				return
			end
			if filter then
				section = { title = title, emitted = false }
				panel = not open and NewPanel() or nil
				return
			end
			-- A section starts a new block: a gap above it (not above the first one).
			if #tracked > 0 then
				tracked[#tracked + 1] = { h = SECTION_GAP }
			end
			section = { title = title, emitted = true }
			local heading = nil
			if not bare then
				heading = EmitSectionHeader(title)
			end
			panel = not open and NewPanel() or nil
			openBlocks = open and {} or nil
			if reg then
				reg.sections[#reg.sections + 1] = title
				reg.groups[titleKey or title] = { heading = heading, panel = panel, blocks = openBlocks }
			end
		end

		--- A preference that is on or off (the check box). `keys` are the schema keys it edits (registry).
		---@param label string
		---@param keys string|string[]|nil
		---@param getFn fun(): boolean
		---@param setFn fun(v: boolean)
		---@param rowOpts table|nil { hint, hintFn, enabledFn, invert = false }
		function api.Toggle(label, keys, getFn, setFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			rowOpts = rowOpts or {}
			local chk
			local r = ControlRow(label, function(row)
				chk = CreateSwitch(row, {
					checked = getFn() == true,
					onChange = function(v) setFn(v == true) end,
				})
				return { chk }
			end, rowOpts)
			AddSync(function()
				chk:SetChecked(getFn() == true)
				if rowOpts.enabledFn then
					local on = rowOpts.enabledFn() == true
					chk:SetEnabled(on)
					r.row:SetAlpha(on and 1 or 0.45)
				end
				r.Refresh()
			end)
			return r.row, chk
		end

		--- A choice between a few values, as one segmented control (Kit.CreateSegmented).
		---@param label string
		---@param keys string|string[]|nil
		---@param options { value: any, label: string }[]
		---@param getFn fun(): any
		---@param setFn fun(v: any)
		---@param rowOpts table|nil { hint, hintFn }
		function api.Seg(label, keys, options, getFn, setFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			local seg
			local r = ControlRow(label, function(row)
				local opts2 = {}
				for i = 1, #options do
					opts2[i] = { key = options[i].value, label = options[i].label }
				end
				seg = Agio.Kit.CreateSegmented(row, {
					options = opts2,
					height = 28, -- the prototype's .sg button height
					padding = 11,
					activeKey = getFn(),
					onSelect = function(v) setFn(v) end,
				})
				return { seg.frame }
			end, rowOpts)
			AddSync(function()
				seg:SetSelected(getFn(), true)
				r.Refresh()
			end)
			return r.row, seg
		end

		--- A number between min and max, moved one step with the minus and plus buttons.
		---@param label string
		---@param keys string|string[]|nil
		---@param min number
		---@param max number
		---@param step number
		---@param fmt fun(v: number): string
		---@param getFn fun(): number
		---@param setFn fun(v: number)
		---@param rowOpts table|nil { hint, hintFn }
		function api.Stepper(label, keys, min, max, step, fmt, getFn, setFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			local display, minus, plus
			local r = ControlRow(label, function(row)
				local holder = CreateFrame("Frame", nil, row)
				-- Prototype: a 28 px icon button on each side of a 72 px field, 6 px apart.
				holder:SetSize(28 + 6 + 72 + 6 + 28, 30)
				minus = Theme.Button.CreateIcon(holder, "minus", { size = 28, onClick = function()
					local cur = tonumber(getFn()) or min
					setFn(SnapStep(cur - step, min, max, step))
				end })
				minus:SetPoint("LEFT", holder, "LEFT", 0, 0)
				plus = Theme.Button.CreateIcon(holder, "plus", { size = 28, onClick = function()
					local cur = tonumber(getFn()) or min
					setFn(SnapStep(cur + step, min, max, step))
				end })
				plus:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
				local box = CreateFrame("Frame", nil, holder)
				box:SetSize(72, 30)
				box:SetPoint("CENTER")
				Theme.Paint(box, "inset")
				display = Theme.CreateText(box, "text", 12)
				display:SetPoint("CENTER", box, "CENTER", 0, Theme.Text.MiddleY("body"))
				display:SetJustifyH("CENTER")
				return { holder }
			end, rowOpts)
			AddSync(function()
				local cur = tonumber(getFn()) or min
				display:SetText(fmt(cur))
				minus:SetAlpha(cur > min and 1 or 0.45)
				plus:SetAlpha(cur < max and 1 or 0.45)
				r.Refresh()
			end)
			return r.row
		end

		--- A number on a slider (the slider shows the value next to it).
		---@param label string
		---@param keys string|string[]|nil
		---@param minV number
		---@param maxV number
		---@param stepV number
		---@param getFn fun(): number
		---@param setFn fun(v: number)
		---@param formatFn fun(v: number): string
		---@param rowOpts table|nil { hint, hintFn }
		function api.Slider(label, keys, minV, maxV, stepV, getFn, setFn, formatFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			local slider
			local r = ControlRow(label, function(row)
				slider = Agio.UI.CreateSlider(row, {
					min = minV,
					max = maxV,
					step = stepV,
					value = getFn(),
					width = 190,
					formatValue = formatFn,
					onChange = function(v) setFn(v) end,
				})
				return { slider }
			end, rowOpts)
			AddSync(function()
				slider:SetValue(getFn(), true)
				r.Refresh()
			end)
			return r.row, slider
		end

		---@class AgioSwitchedSliderSpec
		---@field min number
		---@field max number
		---@field step number
		---@field format fun(v: number): string
		---@field get fun(): number
		---@field set fun(v: number)
		---@field isOn fun(): boolean
		---@field setOn fun(v: boolean)

		--- A number on a slider and a switch that turns it on or off, on one line: the slider, then the switch at the right edge
		--- (the prototype's transpCtl). The slider takes no input and is faded while the switch is off. `keys` are the switch's
		--- key and the slider's key.
		---@param label string
		---@param keys string[]
		---@param spec AgioSwitchedSliderSpec
		---@param rowOpts table|nil { hint, hintFn, kw }
		function api.SwitchedSlider(label, keys, spec, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			local slider, chk
			local r = ControlRow(label, function(row)
				slider = Agio.UI.CreateSlider(row, {
					min = spec.min,
					max = spec.max,
					step = spec.step,
					value = spec.get(),
					width = 210,
					formatValue = spec.format,
					onChange = function(v) spec.set(v) end,
				})
				chk = CreateSwitch(row, {
					checked = spec.isOn() == true,
					onChange = function(v) spec.setOn(v == true) end,
				})
				return { slider, chk }
			end, rowOpts)
			AddSync(function()
				local on = spec.isOn() == true
				chk:SetChecked(on)
				slider:SetValue(spec.get(), true)
				slider:SetEnabled(on)
				r.Refresh()
			end)
			return r.row, slider, chk
		end

		--- A choice from a list of values (Theme.Choice.CreateSelect): a box with the current value that opens the list.
		---@param label string
		---@param keys string|string[]|nil
		---@param values any[]
		---@param formatFn fun(v: any): string
		---@param getFn fun(): any
		---@param setFn fun(v: any)
		---@param rowOpts table|nil { hint, hintFn, width, isEnabledFn: fun(v: any): boolean|nil values that cannot be chosen now, scriptOf: fun(v: any): string|nil the language whose script font draws the item's own text }
		function api.Select(label, keys, values, formatFn, getFn, setFn, rowOpts)
			rowOpts = rowOpts or {}
			local isEnabledFn = rowOpts.isEnabledFn
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			local items = {}
			local function SyncItems()
				for i = 1, #values do
					items[i] = {
						id = values[i], label = formatFn(values[i]),
						disabled = isEnabledFn ~= nil and not isEnabledFn(values[i]) or nil,
						script = rowOpts.scriptOf and rowOpts.scriptOf(values[i]) or nil,
					}
				end
			end
			SyncItems()
			local select
			local r = ControlRow(label, function(row)
				select = Theme.Choice.CreateSelect(row, items, getFn(), setFn, { minWidth = rowOpts.width or 190 })
				return { select }
			end, rowOpts)
			AddSync(function()
				SyncItems()
				select:SetValue(getFn())
				r.Refresh()
			end)
			return r.row, select
		end

		--- An on/off value as a check box before its label, on one line (the prototype's .cfg-ckrow).
		---@param label string
		---@param keys string|string[]|nil
		---@param getFn fun(): boolean
		---@param setFn fun(v: boolean)
		---@param rowOpts table|nil { locked = true for a value that never changes }
		function api.Check(label, keys, getFn, setFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			rowOpts = rowOpts or {}
			local locked = rowOpts.locked == true
			local row = CreateFrame("Button", nil, page)
			row:SetHeight(CHECK_ROW_H)
			local entry = Track(row, CHECK_ROW_H)
			BindSearchKey(entry, label)
			local rule = row:CreateTexture(nil, "ARTWORK")
			rule:SetHeight(1)
			rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", ROW_TEXT_LEFT, 0)
			rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -ROW_TEXT_LEFT, 0)
			Agio.Theme.Color(rule, "rule", 1, 1, 1, 0.06)
			entry.sep = rule
			local box = Theme.Choice.CreateCheck(row, { checked = getFn() == true, enabled = not locked, onChange = setFn })
			box:SetPoint("LEFT", row, "LEFT", ROW_TEXT_LEFT, 0)
			local txt = Theme.CreateText(row, "body", "text")
			txt:SetPoint("LEFT", box, "RIGHT", 10, Theme.Text.MiddleY("body"))
			txt:SetText(label)
			row:SetAlpha(locked and 0.6 or 1)
			row:SetScript("OnClick", function()
				if not locked then
					setFn(getFn() ~= true)
				end
			end)
			AddSync(function() box:SetChecked(getFn() == true) end)
			return row, box
		end

		--- A row that shows a state: its label, a help line read live, and a badge. `stateFn` returns the badge's text and its
		--- tone ("good", "warn", "bad" or "acc").
		---@param label string
		---@param stateFn fun(): string, string
		---@param rowOpts table|nil { hint, hintFn }
		function api.Status(label, stateFn, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			local badge, badgeTxt
			local r = ControlRow(label, function(row)
				badge = CreateFrame("Frame", nil, row)
				badge:SetHeight(17)
				badgeTxt = Theme.CreateText(badge, "header", "text")
				badgeTxt:SetPoint("CENTER", badge, "CENTER", 0, 0)
				return { badge }
			end, rowOpts)
			AddSync(function()
				local text, tone = stateFn()
				badgeTxt:SetText(text)
				Theme.Text.Apply(badgeTxt, "header", tone)
				Theme.Paint(badge, "badge." .. tone, {})
				badge:SetWidth((Theme.MeasureText(badgeTxt) or 0) + 14)
				r.Refit()
			end)
			return r.row, badge
		end

		--- Several on/off values as pill buttons in one row. `items` = { { label, getFn, setFn, enabledFn? } ... }.
		---@param label string
		---@param keys string|string[]|nil
		---@param items table[]
		---@param rowOpts table|nil { hint, hintFn, enabledFn }
		function api.Chips(label, keys, items, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			Register(keys)
			rowOpts = rowOpts or {}
			local btns = {}
			local r = ControlRow(label, function(row)
				local out = {}
				for i = 1, #items do
					local it = items[i]
					local b = Theme.Button.Create(row, { text = it.label, role = "chip", height = 26, minWidth = 0, onClick = function()
						it.setFn(not (it.getFn() == true))
					end })
					FitChip(b)
					btns[i] = b
					out[i] = b
				end
				return out
			end, rowOpts)
			AddSync(function()
				local globalOn = rowOpts.enabledFn == nil or rowOpts.enabledFn() == true
				for i = 1, #items do
					Theme.SetButtonActive(btns[i], items[i].getFn() == true)
					btns[i]:SetAlpha(globalOn and 1 or 0.45)
				end
				r.row:SetAlpha(globalOn and 1 or 0.45)
				r.Refresh()
			end)
			return r.row
		end

		--- A row with one or more buttons. `buttons` = { { label, fn, enabledFn? } ... }; `rowOpts.labelFn` (live) sets the
		--- text of the row, `rowOpts.hint` a dim line under it.
		---@param label string
		---@param buttons table[]
		---@param rowOpts table|nil
		function api.Action(label, buttons, rowOpts)
			if not Visible(label, rowOpts) then return nil end
			rowOpts = rowOpts or {}
			-- rowOpts.keys: the schema keys the buttons edit (the registry counts them, as Toggle does).
			-- rowOpts.large: the prototype's plain button (30 px, 13 px text) instead of the small one (.bt.sm, the default here).
			Register(rowOpts.keys)
			local btns = {}
			local r = ControlRow(label, function(row)
				local out = {}
				for i = 1, #buttons do
					local def = buttons[i]
					local b
					if rowOpts.large then
						b = Theme.Button.Create(row, { text = def.label, minWidth = 0, height = 30, onClick = def.fn })
					else
						b = Theme.Button.Create(row, { text = def.label, variant = "small", minWidth = 0, height = 24, onClick = def.fn })
					end
					FitButtonToLabel(b, 0)
					btns[i] = b
					out[i] = b
				end
				return out
			end, rowOpts)
			AddSync(function()
				if rowOpts.labelFn then
					r.txt:SetText(rowOpts.labelFn())
				end
				for i = 1, #btns do
					local on = buttons[i].enabledFn == nil or buttons[i].enabledFn() == true
					btns[i]:SetAlpha(on and 1 or 0.45)
				end
				r.Refresh()
			end)
			return r.row, btns
		end

		--- A dim line of explanation (not a control), a line of its panel.
		---@param text string
		function api.Note(text)
			if filter or index then return end
			local note = CreateFrame("Frame", nil, page)
			local noteTxt = Theme.CreateText(note, "small", "muted")
			noteTxt:SetSpacing(HINT_SPACING)
			noteTxt:SetPoint("TOPLEFT", ROW_TEXT_LEFT, -(NOTE_TOP + 2))
			noteTxt:SetPoint("RIGHT", -ROW_TEXT_LEFT, 0)
			noteTxt:SetJustifyH("LEFT")
			noteTxt:SetWordWrap(true)
			noteTxt:SetText(text)
			local noteH = NOTE_TOP + LINE_HINT + NOTE_BOTTOM
			if type(noteTxt.GetStringHeight) == "function" then
				local ok, h = Agio.SafeCall("config", "note.height", noteTxt.GetStringHeight, noteTxt)
				local n = tonumber(h)
				if ok and n and n > 0 then
					noteH = math.ceil(NOTE_TOP + n + HINT_SPACING + NOTE_BOTTOM)
				end
			end
			Track(note, noteH)
		end

		--- A block the window does not build from rows (a grid, a list with its own layout, a status). `build(api)` lays
		--- it out with Track. `label` is its text for the search: the block is shown in the results only when it matches.
		---@param build fun(api: table)
		---@param label string|nil
		---@param keys string|string[]|nil
		function api.Custom(build, label, keys, rowOpts)
			if not Visible(label, rowOpts) then return end
			Register(keys)
			-- The block's own keys go to its frames, not to a row the build creates: the pending keys are dropped here.
			pendingKeys = nil
			-- The frames of a labelled block carry its key too, so a result of the search can scroll to and flash the block.
			local first = #tracked + 1
			build(api)
			for i = first, #tracked do
				local t = tracked[i]
				if t.frame then
					AttachKeys(t, keys)
				end
				if type(label) == "string" and label ~= "" and t.frame and not t.searchKey then
					BindSearchKey(t, label)
				end
			end
		end

		--- A spacing entry without a frame: LayoutPage adds its height to the rows below.
		function api.Gap(px)
			if filter or index then return end
			tracked[#tracked + 1] = { h = px or 8 }
		end

		--- A tracked frame of height h (the block builders of Custom); returns its tracked entry, whose `h` the block sets.
		function api.Track(f, h)
			Track(f, h)
			return tracked[#tracked]
		end

		-- The helpers of the block builders: a row with its own controls, its live syncer, the test of a label in the search
		-- results, and the page key its rows are stacked under.
		api.ControlRow = ControlRow
		api.AddSync = AddSync
		api.Visible = Visible
		api.PageReset = PageReset
		api.LayoutKey = layoutKey
		api.Filter = filter
		return api
	end

	-- =========================================================================
	-- Resets. Each one sets preferences to their schema defaults, then runs the reset hooks of the pages it covers (what a page
	-- owns outside the schema, such as the Auction House offer grid), as an unsaved change: the rows are redrawn from the new
	-- values, the baseline of Save and Cancel does not move, so Cancel undoes the reset. Every reset asks first.
	-- =========================================================================
	-- Runs the reset hooks the given pages registered (PageReset): what they own outside the schema, such as the offer grid. Each
	-- hook runs under SafeCall, so a failing hook is logged with its stack and the other hooks still run. Returns the number of
	-- hooks run and the number that failed.
	local function RunPageResets(pageKeys)
		local ran, failed = 0, 0
		for _, pageKey in ipairs(pageKeys) do
			local entry = registry[pageKey]
			local hooks = entry and entry.resets or {}
			for i = 1, #hooks do
				if Agio.SafeCall("config", "config.reset.hook", hooks[i]) then
					ran = ran + 1
				else
					failed = failed + 1
				end
			end
		end
		return ran, failed
	end

	-- Resets the given preference keys to their schema defaults, then runs the reset hooks of the given pages (pageKeys). The font
	-- scale is saved here and then applied by the theme (SetFontOffset repaints the texts); the toast position is saved by its
	-- own reset (it moves the frame).
	-- Logs the start and the end with the number of keys reset and of hooks run, and returns the number of keys reset.
	local function ResetPreferenceKeys(keys, scope, pageKeys)
		Agio.Log("debug", "config", "config.reset.start", "Configuration reset started", { scope = scope, requested = #keys })
		local reset = {}
		for i = 1, #keys do
			local key = keys[i]
			local field = Agio.ConfigSchema.BY_KEY[key]
			if field and field.default ~= nil then
				local value = DeepCopyValue(field.default)
				Agio.Config.Set(key, value)
				if key == "uiFontOffset" and Agio.Theme and Agio.Theme.SetFontOffset then
					Agio.Theme.SetFontOffset(value)
				end
				reset[#reset + 1] = key
			end
		end
		local resetToast = scope == "all"
		if not resetToast and type(pageKeys) == "table" then
			local uiPage = (Agio.Enums and Agio.Enums.ConfigPage and Agio.Enums.ConfigPage.UI) or "ui"
			for i = 1, #pageKeys do
				if pageKeys[i] == uiPage then
					resetToast = true
					break
				end
			end
		end
		if resetToast and Agio.Kit and Agio.Kit.ResetToastAnchor then
			Agio.Kit.ResetToastAnchor()
		end
		local hooksRun, hooksFailed = RunPageResets(pageKeys or {})
		Agio.Log("info", "config", "config.reset.done", "Configuration reset to defaults (unsaved)", {
			scope = scope,
			count = #reset,
			keys = reset,
			hooks = hooksRun,
			hooksFailed = hooksFailed,
		})
		SyncAllConfigControls()
		return #reset
	end

	-- Runs `fn` (a relayout of the open page) and puts the page back at the scroll it had. The bar's range is read, not the
	-- scroll frame's: the client updates GetVerticalScrollRange on the next frame, so right after a relayout it still reads 0.
	local function KeepScroll(fn)
		local offset = scrollBar:GetOffset() or 0
		fn()
		scrollBar:SetOffset(math.min(offset, scrollBar:GetMaxOffset() or 0), false)
		return offset
	end

	-- Resets the preference rows of the page on screen and its reset hooks (the header button, once the player confirms). The
	-- hooks run after the schema keys, so the offer grid and the Buy split are back to their defaults with the rest of the page.
	local function ResetCurrentPage()
		if searchView or not CanResetPage(activeModule) then return end
		ResetPreferenceKeys(PageKeysOf(activeModule), "page:" .. activeModule, { activeModule })
		KeepScroll(function() SelectModule(activeModule) end)
		Agio.Kit.Notify(CT("cfg_page_reset_toast"), "info", 2.5)
	end

	-- Asks for the confirmation of the page reset (the header button); the reset runs only when the player confirms.
	ConfirmResetPage = function()
		if searchView or not CanResetPage(activeModule) then return end
		ShowConfirm(CT("cfg_reset_page"), CT("cfg_reset_page_msg"), CT("cfg_reset"), ResetCurrentPage)
	end

	-- Every preference: the schema fields that are not window state and have a default.
	local function AllPreferenceKeys()
		local keys = {}
		local fields = Agio.ConfigSchema.FIELDS
		for i = 1, #fields do
			local field = fields[i]
			if field.page ~= Agio.Enums.ConfigPage.STATE and field.default ~= nil then
				keys[#keys + 1] = field.key
			end
		end
		return keys
	end

	-- Every listed page that is on, built now (the rule of the search build): a page the player has not opened yet has no reset
	-- hooks registered, and Reset every setting must run them too. Returns the keys of those pages. The pages it builds are
	-- hidden by the SelectModule or RebuildSearch that follows the reset.
	local function EnsureListedPages()
		local keys = {}
		for i = 1, #MODULE_ORDER do
			local modDef = MODULE_ORDER[i]
			if IsModuleListed(modDef) and (modDef.addon == nil or IsModuleEnabled(modDef)) and PAGE_BUILDERS[modDef.key] then
				EnsurePage(modDef.key)
				keys[#keys + 1] = modDef.key
			end
		end
		return keys
	end

	-- Asks for the confirmation of the reset of every preference (the About page); the reset runs only when the player confirms.
	-- It resets the schema keys and runs the reset hooks of every page (the offer grid included).
	local function ConfirmResetAll()
		ShowConfirm(CT("cfg_reset_all_title"), CT("cfg_reset_all_msg"), CT("cfg_reset"), function()
			ResetPreferenceKeys(AllPreferenceKeys(), "all", EnsureListedPages())
			if searchView then RebuildSearch() else SelectModule(activeModule) end
			SyncActionBar()
			Agio.Kit.Notify(CT("cfg_reset_all_toast"), "info", 2.5)
		end)
	end

	-- =========================================================================
	-- Page modules (UI/Config/Config*.lua): each `Create(ctx)` returns the page builders by page key.
	-- =========================================================================
	local pageCtx = {
		CT = CT,
		ClassColor = ClassColor,
		CountMap = CountMap,
		ConfigColumns = Agio.UI.ConfigColumns,
		CreatePageBuilder = CreatePageBuilder,
		FitButton = FitButtonToLabel,
		SmallButton = SmallButton,
		InstallHoverCell = InstallHoverCell,
		InstallHoverSweep = InstallHoverSweep,
		LayoutPage = LayoutPage,
		ManageButtonRow = ManageButtonRow,
		MeasureText = MeasureText,
		RecomputeHover = RecomputeHover,
		Theme = Theme,
		Confirm = ShowConfirm,
		ConfirmResetAll = ConfirmResetAll,
		configControlSyncers = configControlSyncers,
		offerColSyncers = offerColSyncers,
		pageFrames = pageFrames,
		pageRows = pageRows,
		tooltipSyncers = tooltipSyncers,
	}
	-- Rebuilds a dynamic page (its rows come from saved data) in place, after a change made on it.
	pageCtx.RefreshPage = function(key)
		if builtPages[key] then RebuildPage(key) end
	end
	pageCtx.OnScroll = function(fn)
		if type(fn) == "function" then
			scrollListeners[#scrollListeners + 1] = fn
		end
	end
	pageCtx.IsEntryInView = function(entry, pageKey)
		if not entry or pageKey ~= ActiveKey() or not root:IsVisible() then
			return false
		end
		local viewH = scrollFrame:GetHeight() or 0
		if viewH <= 0 or entry.y == nil then
			return false
		end
		local top = -entry.y
		local h = entry.h or (entry.frame and entry.frame:GetHeight()) or 0
		local offset = scrollBar:GetOffset() or 0
		return top < offset + viewH and (top + h) > offset
	end
	-- The Agio Sync status line of the Datos page (its provider line, or the "not detected" text): read by the Arbitrage page.
	pageCtx.SyncStatusText = function()
		local data = Agio.UI.ConfigPages.Data
		if data and type(data.ProviderLine) == "function" then
			return data.ProviderLine()
		end
		return CT("cfg_mkt_provider_no")
	end

	local pageModules = { "Tooltips", "AH", "Mail", "UI", "Data", "Game", "About" }
	for _, name in ipairs(pageModules) do
		local pages = Agio.UI.ConfigPages[name]
		if pages and type(pages.Create) == "function" then
			local built = pages.Create(pageCtx)
			for pageKey, fn in pairs(built.pages) do
				PAGE_BUILDERS[pageKey] = fn
			end
			-- helpers some modules hand back to the window (declared at the top of this function)
			if built.EmitOfferColsChanged then EmitOfferColsChanged = built.EmitOfferColsChanged end
			if built.SyncTooltipUI then SyncTooltipUI = built.SyncTooltipUI end
		end
	end
	-- The pages an installed module owns are built by the module (configPage.build in its registration), with this ctx. A
	-- build is shared by the entries of one module that point at it, so it runs once.
	local builtByModule = {}
	for _, spec in Agio.Modules.Each() do
		for _, page in ipairs(spec.pages) do
			if page.build and not builtByModule[page.build] then
				builtByModule[page.build] = true
				local built = page.build(pageCtx)
				for pageKey, fn in pairs(built.pages) do
					PAGE_BUILDERS[pageKey] = fn
				end
			end
		end
	end

	-- Builds a page from its builder: the frame is cleaned first, so a dynamic page (rebuilt from saved data) starts clean.
	RebuildPage = function(pageKey)
		local page = pageFrames[pageKey]
		local build = PAGE_BUILDERS[pageKey]
		if not page or not build then return end
		local children = { page:GetChildren() }
		for i = 1, #children do
			children[i]:Hide()
			children[i]:SetParent(nil)
		end
		local tracked = pageRows[pageKey]
		for i = #tracked, 1, -1 do tracked[i] = nil end
		registry[pageKey] = { keys = {}, sections = {}, resets = {}, groups = {}, rows = {} }
		-- The module switch of the header edits the module's own preference (configToggle): it counts for the page.
		local modDef = MODULE_BY_KEY[pageKey]
		if modDef and modDef.configToggle then
			registry[pageKey].keys[modDef.configToggle] = 1
		end
		local b = CreatePageBuilder(page, tracked, pageKey, { registry = registry[pageKey], layoutKey = pageKey })
		build(b, page, tracked)
		builtPages[pageKey] = true
	end

	-- Creates the frame of a page on first use and builds it (or rebuilds it when it is dynamic).
	EnsurePage = function(pageKey)
		if not pageFrames[pageKey] then
			local page = CreateFrame("Frame", nil, scrollChild)
			page:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, 0)
			page:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", PAGE_GUTTER, 0)
			pageFrames[pageKey] = page
			pageRows[pageKey] = {}
		end
		if not builtPages[pageKey] or pageKey == "mail" then
			RebuildPage(pageKey)
		end
	end

	-- The key ShowOnly last showed (nil until the window opens). Showing the same key again is a redraw of that page (a Cancel,
	-- a reset, a theme change): it keeps the scroll. A key that differs from it, or a `toTop` request, starts at the top.
	local shownKey = nil

	-- Shows one frame of the scroll child and hides the others. The scroll goes to the top only for a different key or when
	-- `toTop` is set (a new search query); LayoutPage clamps the kept offset to the new range.
	local function ShowOnly(key, toTop)
		local previous = shownKey
		for k, p in pairs(pageFrames) do
			p:SetShown(k == key)
		end
		if toTop or key ~= shownKey then
			scrollBar:SetOffset(0, false)
		end
		shownKey = key
		LayoutPage(key)
		if pageFrames[key] then
			Agio.Theme.Text.OnContainerShown(pageFrames[key])
		end
		-- The player changed page in the open window: the page fades in (alpha only). The window's own fade covers its opening.
		if previous ~= nil and previous ~= key and root:IsShown() and pageFrames[key] then
			Agio.Motion.Reveal(pageFrames[key], 0.22)
		end
	end

	-- =========================================================================
	-- Search (issue #19). The index holds every row of every listed page: an index build runs the page builders on a hidden
	-- frame in index mode (CreatePageBuilder), which records the rows and builds none. The index is built again on the next
	-- search after a change of the language, of the listed modules or of a preference (indexDirty). The dropdown under the
	-- search box lists the best matches (MatchQuery); "See all" opens the full results page (RebuildSearch): the page builders
	-- again, with the rows of the matched keys only, under "Page · Section" headers.
	-- =========================================================================
	local indexHost, indexPage = nil, nil
	local indexBuilding = false
	EnsureSearchIndex = function()
		if indexBuilding then
			return searchIndex or { entries = {} }
		end
		if searchIndex and not indexDirty then
			return searchIndex
		end
		indexBuilding = true
		local t0 = _G.GetTime and _G.GetTime() or nil
		if not indexHost then
			indexHost = CreateFrame("Frame", nil, root)
			indexHost:Hide()
			indexPage = CreateFrame("Frame", nil, indexHost)
		end
		-- The page exists once the host does (created just above on the first build).
		---@cast indexPage Frame
		local children = { indexPage:GetChildren() }
		for i = 1, #children do
			children[i]:Hide()
			children[i]:SetParent(nil)
		end
		local entries = {}
		for i = 1, #MODULE_ORDER do
			local modDef = MODULE_ORDER[i]
			-- The rows of a module that is off are not listed (the same rule as the full results page).
			local listed = IsModuleListed(modDef) and (modDef.addon == nil or IsModuleEnabled(modDef))
			local build = listed and PAGE_BUILDERS[modDef.key] or nil
			if build then
				local b = CreatePageBuilder(indexPage, {}, modDef.key, {
					index = { entries = entries, pageLabel = modDef.label },
				})
				Agio.SafeCall("config", "search.index", build, b, indexPage, {})
			end
		end
		searchIndex = { entries = entries }
		indexDirty = false
		indexBuilding = false
		Agio.Log("debug", "config", "config.search.index", "Search index built", {
			entries = #entries,
			duration = t0 and (_G.GetTime() - t0) or nil,
		})
		return searchIndex
	end

	-- The full results page: every page is built again with the rows of the matched keys (the question of the search box).
	-- `newQuery` is set when the text of the search changed: the page starts at the top. A plain redraw keeps its scroll.
	RebuildSearch = function(newQuery)
		if not pageFrames[SEARCH_KEY] then
			local page = CreateFrame("Frame", nil, scrollChild)
			page:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, 0)
			page:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", PAGE_GUTTER, 0)
			pageFrames[SEARCH_KEY] = page
			pageRows[SEARCH_KEY] = {}
		end
		local page = pageFrames[SEARCH_KEY]
		local children = { page:GetChildren() }
		for i = 1, #children do
			children[i]:Hide()
			children[i]:SetParent(nil)
		end
		local tracked = pageRows[SEARCH_KEY]
		for i = #tracked, 1, -1 do tracked[i] = nil end
		-- The rows of the matched options (the question of the search box), each under its page's name.
		local keys = {}
		local matches = ConfigWindow.MatchQuery(EnsureSearchIndex().entries, typed)
		for i = 1, #matches do
			keys[matches[i].entry.key] = true
		end
		for i = 1, #MODULE_ORDER do
			local modDef = MODULE_ORDER[i]
			-- A module that is off has no rows: only the switch of its entry is shown.
			local listed = IsModuleListed(modDef) and (modDef.addon == nil or IsModuleEnabled(modDef))
			local build = listed and PAGE_BUILDERS[modDef.key] or nil
			if build then
				local b = CreatePageBuilder(page, tracked, modDef.key, {
					filter = { keys = keys, pageName = modDef.label },
					layoutKey = SEARCH_KEY,
				})
				build(b, page, tracked)
			end
		end
		local found = 0
		for i = 1, #tracked do
			if tracked[i].frame then found = found + 1 end
		end
		if found == 0 then
			local row = CreateFrame("Frame", nil, page)
			row:SetHeight(30)
			local txt = Theme.CreateText(row, "dim", 11)
			txt:SetPoint("LEFT", 12, 0)
			txt:SetText(CT("cfg_no_results"))
			tracked[#tracked + 1] = { frame = row, h = 34 }
		end
		SyncHeader()
		disabledBanner:Hide()
		scrollWrap:Show()
		ShowOnly(SEARCH_KEY, newQuery == true)
		SyncActionBar()
	end


	-- =========================================================================
	-- Navigation (sidebar): one entry per page, a status dot on the module entries (the module switch is in the header)
	-- =========================================================================
	-- The search box of the top bar. Its text is searched as it is typed (OnSearchText); Enter picks the highlighted result,
	-- the arrows move the highlight, and the box's own clear (Escape) empties it, which closes the dropdown.
	-- The search box sits in the title bar at the right (the prototype's titleExtra .cfg-sbox), close to the close button.
	---@type table|nil
	local winFrame = parent.GetParent and parent:GetParent() or nil
	local titlebar = winFrame and winFrame.titlebar or nil
	local searchBox = Theme.Fields.CreateSearchBox(titlebar or root, { width = 300, height = 30, placeholder = CT("cfg_search_placeholder") })
	if winFrame and titlebar then
		searchBox:SetPoint("RIGHT", titlebar, "RIGHT", -45, 0)
		winFrame.titleReserve = 310 -- the title centres in the room left of the search box
		-- The shell was laid out before the reserve was set: lay it out again so the title takes it.
		if type(winFrame.RelayoutShell) == "function" then winFrame:RelayoutShell() end
	else
		searchBox:SetPoint("TOPRIGHT", root, "TOPRIGHT", -12, -2)
	end
	root._searchBox = searchBox

	-- The placeholder is the question example of the current language (it follows a language change on the next open).
	local function SyncSearchPlaceholder()
		local hint = searchBox.Instructions
		if type(hint) == "table" and type(hint.SetText) == "function" then
			hint:SetText(CT("cfg_search_placeholder"))
		end
		searchBox._twPlaceholder = CT("cfg_search_placeholder")
	end
	SyncSearchPlaceholder()

	-- The search box keeps the prototype's fixed width (300 px) in the title bar.
	local function LayoutTopBar()
		searchBox:SetWidth(300)
	end
	Theme.OnFontsChanged(LayoutTopBar)
	LayoutTopBar()

	-- The dropdown under the search box: up to SEARCH_TOP_N results (the label, over "Page · Section"), the line that opens the
	-- full results page, or the two no-result texts. It is an Agio popup box (the skin paints it) over the page, which stays as
	-- it was while the dropdown is open.
	local dropdown = CreateFrame("Frame", nil, root)
	dropdown:SetFrameLevel(root:GetFrameLevel() + 30)
	dropdown:SetPoint("TOPRIGHT", searchBox, "BOTTOMRIGHT", 0, -8)
	dropdown:SetWidth(400)
	dropdown:SetHeight(SEARCH_ROW_H)
	dropdown:EnableMouse(true)
	Theme.Paint(dropdown, "popup", { kind = "box" })
	dropdown:Hide()
	root._searchDropdown = dropdown

	local dropRows = {}
	for i = 1, SEARCH_TOP_N do
		---@class AgioConfigSearchRow: Button
		---@field _bg Texture
		---@field _lbl FontString
		---@field _sub FontString
		local btn = CreateFrame("Button", nil, dropdown)
		local top = -4 - (i - 1) * SEARCH_ROW_H
		btn:SetPoint("TOPLEFT", dropdown, "TOPLEFT", 4, top)
		btn:SetPoint("TOPRIGHT", dropdown, "TOPRIGHT", -4, top)
		btn:SetHeight(SEARCH_ROW_H)
		btn._bg = btn:CreateTexture(nil, "BACKGROUND")
		btn._bg:SetAllPoints()
		btn._lbl = Theme.CreateText(btn, "text", 12)
		btn._lbl:SetPoint("TOPLEFT", btn, "TOPLEFT", 10, -6)
		btn._lbl:SetPoint("RIGHT", btn, "RIGHT", -10, 0)
		btn._lbl:SetJustifyH("LEFT")
		btn._lbl:SetWordWrap(false)
		btn._sub = Theme.CreateText(btn, "dim", 10)
		btn._sub:SetPoint("TOPLEFT", btn._lbl, "BOTTOMLEFT", 0, -2)
		btn._sub:SetPoint("RIGHT", btn, "RIGHT", -10, 0)
		btn._sub:SetJustifyH("LEFT")
		btn._sub:SetWordWrap(false)
		local rank = i
		btn:SetScript("OnClick", function() PickSearchResult(rank) end)
		btn:SetScript("OnEnter", function() HighlightSearchResult(rank) end)
		btn:Hide()
		dropRows[i] = btn
	end
	root._searchRows = dropRows

	---@class AgioConfigSeeAll: Button
	---@field _lbl FontString
	local seeAll = CreateFrame("Button", nil, dropdown)
	seeAll:SetHeight(24)
	seeAll._lbl = Theme.CreateText(seeAll, "accent", 11)
	seeAll._lbl:SetPoint("LEFT", seeAll, "LEFT", 10, 0)
	seeAll:SetScript("OnClick", function() ShowSearchResultsPage() end)
	seeAll:Hide()
	root._seeAll = seeAll

	local noneTxt = Theme.CreateText(dropdown, "text", 12)
	noneTxt:SetPoint("TOPLEFT", dropdown, "TOPLEFT", 12, -10)
	noneTxt:SetPoint("RIGHT", dropdown, "RIGHT", -12, 0)
	noneTxt:SetJustifyH("LEFT")
	noneTxt:SetWordWrap(true)
	noneTxt:Hide()
	local noneHint = Theme.CreateText(dropdown, "dim", 11)
	noneHint:SetPoint("TOPLEFT", noneTxt, "BOTTOMLEFT", 0, -4)
	noneHint:SetPoint("RIGHT", dropdown, "RIGHT", -12, 0)
	noneHint:SetJustifyH("LEFT")
	noneHint:SetWordWrap(true)
	noneHint:Hide()

	-- The highlighted result is the accent row (the skin's selection colour at 16 %); the others are clear.
	local function PaintSearchRows()
		local acc = Theme.Token("acc")
		for i = 1, SEARCH_TOP_N do
			Agio.Theme.Color(dropRows[i]._bg, "fill", acc[1], acc[2], acc[3], (i == searchPick) and 0.16 or 0)
		end
	end

	HighlightSearchResult = function(rank)
		searchPick = rank
		PaintSearchRows()
	end

	-- Sizes the dropdown to its lines: `count` result rows and the "See all" line, or the no-result texts.
	local function LayoutDropdown(count, total, noResult)
		if noResult then
			for i = 1, SEARCH_TOP_N do dropRows[i]:Hide() end
			seeAll:Hide()
			noneTxt:SetText(CT("cfg_search_none", typed))
			noneHint:SetText(CT("cfg_search_none_hint"))
			noneTxt:Show()
			noneHint:Show()
			local h1 = MeasureText(noneTxt, "GetStringHeight", 14)
			local h2 = MeasureText(noneHint, "GetStringHeight", 11)
			dropdown:SetHeight(10 + h1 + 4 + h2 + 12)
			return
		end
		noneTxt:Hide()
		noneHint:Hide()
		for i = 1, SEARCH_TOP_N do
			local btn = dropRows[i]
			local hit = searchResults[i]
			if hit then
				btn._lbl:SetText(hit.entry.label)
				if hit.entry.section then
					btn._sub:SetText(CT("cfg_results_section", hit.entry.pageLabel, hit.entry.section))
				else
					btn._sub:SetText(hit.entry.pageLabel)
				end
				btn:Show()
			else
				btn:Hide()
			end
		end
		local rowsH = count * SEARCH_ROW_H
		seeAll:ClearAllPoints()
		seeAll:SetPoint("TOPLEFT", dropdown, "TOPLEFT", 4, -(4 + rowsH))
		seeAll:SetPoint("TOPRIGHT", dropdown, "TOPRIGHT", -4, -(4 + rowsH))
		if total == 1 then
			seeAll._lbl:SetText(CT("cfg_search_one"))
		else
			seeAll._lbl:SetText(CT("cfg_search_all", total))
		end
		seeAll:Show()
		dropdown:SetHeight(rowsH + 32)
	end

	-- Searches the index for the text of the box and shows the dropdown. The page on screen does not change.
	RefreshDropdown = function()
		local index = EnsureSearchIndex()
		local results, words = ConfigWindow.MatchQuery(index.entries, typed)
		searchResults = results
		searchPick = 1
		Agio.Log("debug", "config", "config.search", "Search run", {
			queryLength = #typed,
			wordCount = #words,
			words = table.concat(words, " "),
			results = #results,
		})
		local total = #results
		LayoutDropdown(math.min(total, SEARCH_TOP_N), total, total == 0)
		PaintSearchRows()
		dropdown:Show()
		Agio.Theme.Text.OnContainerShown(dropdown)
	end

	CloseDropdown = function()
		searchResults = {}
		searchPick = 1
		dropdown:Hide()
	end

	-- Flashes a row: the accent over the row and a thin accent edge, held for SEARCH_FLASH_SEC and then faded (with no
	-- animations, hidden at once). A second flash of the row restarts the hold.
	local function FlashRow(entry)
		local row = entry.frame
		if not entry.flash then
			---@class AgioConfigFlash: Frame
			---@field _bg Texture
			---@field _edge Texture
			---@field _token integer|nil
			local f = CreateFrame("Frame", nil, row)
			f:SetAllPoints(row)
			f._bg = f:CreateTexture(nil, "BACKGROUND")
			f._bg:SetAllPoints()
			f._edge = f:CreateTexture(nil, "OVERLAY")
			f._edge:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
			f._edge:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
			f._edge:SetWidth(3)
			f:Hide()
			entry.flash = f
		end
		local f = entry.flash
		---@cast f AgioConfigFlash
		local acc = Theme.Token("acc")
		Agio.Theme.Color(f._bg, "fill", acc[1], acc[2], acc[3], 0.22)
		Agio.Theme.Color(f._edge, "line", acc[1], acc[2], acc[3], 1)
		if Agio.Motion and type(Agio.Motion.Stop) == "function" then
			Agio.Motion.Stop(f)
		end
		f:SetAlpha(1)
		f:Show()
		f._token = (f._token or 0) + 1
		local token = f._token
		local function Fade()
			if f._token ~= token then return end
			if Agio.Motion and type(Agio.Motion.FadeOut) == "function" then
				Agio.Motion.FadeOut(f, 0.5, true)
			else
				f:Hide()
			end
		end
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(SEARCH_FLASH_SEC, Fade)
		else
			Fade()
		end
	end

	-- Scrolls the page to the row of a result (its top, a little above) and flashes it. False when the page has no such row.
	local function RevealSearchRow(pageKey, key)
		for _, entry in ipairs(pageRows[pageKey] or {}) do
			if entry.searchKey == key and entry.frame then
				scrollBar:SetOffset(math.max(0, -(entry.y or 0) - 12), false)
				FlashRow(entry)
				return true
			end
		end
		Agio.Log("warn", "config", "config.search.reveal", "The picked search result has no row on its page", { page = tostring(pageKey) })
		return false
	end

	-- Picks a result: the search is cleared, its page is shown, the row is scrolled to and flashed.
	PickSearchResult = function(rank)
		local hit = searchResults[rank]
		if not hit then return end
		local entry = hit.entry
		Agio.Log("info", "config", "config.search.pick", "Search result picked", {
			page = entry.pageKey,
			rank = rank,
			score = hit.score,
		})
		CloseDropdown()
		searchView = false
		typed = ""
		searchBox:SetText("")
		SelectModule(entry.pageKey)
		RevealSearchRow(entry.pageKey, entry.key)
	end

	-- "See all N results": the full results page (RebuildSearch) for the same text.
	ShowSearchResultsPage = function()
		if typed == "" then return end
		local total = #searchResults
		CloseDropdown()
		searchView = true
		Agio.Log("debug", "config", "config.search.all", "Full search results shown", { results = total })
		RebuildSearch(true)
	end

	-- The text of the box changed: an empty text closes the dropdown (and leaves the full results page); any other text searches
	-- and opens the dropdown, or redraws the full results page while it is on screen.
	local function OnSearchText(text)
		typed = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if typed == "" then
			CloseDropdown()
			if searchView then
				searchView = false
				SelectModule(activeModule)
			end
			return
		end
		if searchView then
			RebuildSearch(true)
		else
			RefreshDropdown()
		end
	end

	-- HookScript, not SetScript: the search box's own OnTextChanged hides the placeholder (Widgets.SearchBox); a SetScript would drop it.
	searchBox:HookScript("OnTextChanged", function(self)
		OnSearchText(self:GetText())
	end)
	searchBox:HookScript("OnArrowPressed", function(_, key)
		if not dropdown:IsShown() or #searchResults == 0 then return end
		local n = math.min(#searchResults, SEARCH_TOP_N)
		local nextRank = searchPick + ((key == "DOWN") and 1 or -1)
		if nextRank < 1 then
			nextRank = n
		elseif nextRank > n then
			nextRank = 1
		end
		HighlightSearchResult(nextRank)
	end)
	-- Escape clears the search (and so closes the dropdown); the skin's own handler then drops the focus.
	searchBox:HookScript("OnEscapePressed", function(self)
		if self:GetText() ~= "" then self:SetText("") end
	end)
	Theme.Fields.OnSearchSubmit(searchBox, function()
		if dropdown:IsShown() and searchResults[searchPick] then
			PickSearchResult(searchPick)
		end
	end)

	-- The sidebar, top to bottom: the top group (Appearance, Notifications), the modules (with their title), and the data and
	-- about pages pinned at the bottom, above a thin line. The buttons, group titles and the line are built once; LayoutSidebar
	-- places them, and places again when the listed modules change.
	local groupTitles = {}   -- group index -> its title
	local function BuildSidebar()
		for g = 1, #NAV_GROUPS do
			local grp = NAV_GROUPS[g]
			if grp.title then
				-- Prototype .snav .g: an 11 px bold heading (Theme.Nav's group header).
				local grpLbl = Theme.CreateText(sidebar, "header", "muted")
				grpLbl:SetText(grp.title)
				groupTitles[g] = grpLbl
			end

			for i = 1, #grp.items do
				local mod = grp.items[i]
				---@class AgioConfigSidebarItem: Button
				---@field _hover Texture
				---@field _icon Texture|nil
				---@field _lbl FontString
				---@field _badge Frame|nil
				---@field _pwr AgioConfigPower|nil
				local btn = CreateFrame("Button", nil, sidebar)
				btn:SetHeight(SIDEBAR_ITEM_H)

				-- The hover tint, shown while the mouse is over the entry (a selected entry is painted by Theme.Paint).
				btn._hover = btn:CreateTexture(nil, "BACKGROUND")
				btn._hover:SetAllPoints()
				btn._hover:Hide()
				btn:SetScript("OnEnter", function()
					Agio.Theme.Color(btn._hover, "rowHover", 1, 1, 1, 0.06)
					btn._hover:Show()
				end)
				btn:SetScript("OnLeave", function()
					btn._hover:Hide()
				end)

				-- The section icon (Theme.Nav: 16 px at 10 px), then the label and the Sync badge (Arbitrage), on the left of the
				-- power switch.
				local iconName = SIDEBAR_ICONS[mod.key]
				if iconName then
					btn._icon = btn:CreateTexture(nil, "ARTWORK")
					btn._icon:SetSize(16, 16)
					btn._icon:SetPoint("LEFT", btn, "LEFT", 10, 0)
					Agio.Theme.Icons.Bind(btn._icon, iconName, "muted")
				end
				local hasPower = (mod.addon or mod.configToggle) ~= nil
				local rightEdge = hasPower and -23 or -10
				-- Theme.Nav's label: the body text (13 px), its middle on the line.
				btn._lbl = Theme.CreateText(btn, "body", "dim")
				btn._lbl:SetPoint("LEFT", btn, "LEFT", SIDEBAR_TEXT_LEFT, Theme.Text.MiddleY("body"))
				btn._lbl:SetJustifyH("LEFT")
				btn._lbl:SetWordWrap(false)
				btn._lbl:SetText(mod.label)
				if mod.usesSync then
					-- Prototype .badge.sync: a blue tint behind the 11 px text.
					local badge = CreateFrame("Frame", nil, btn)
					local badgeText = Theme.CreateText(badge, "header", "info")
					badgeText:SetPoint("CENTER", 0, -1)
					badgeText:SetText(CT("cfg_badge_sync"))
					badge:SetSize(math.ceil(Theme.MeasureText(badgeText) or 0) + 14, 17)
					badge:SetPoint("RIGHT", btn, "RIGHT", rightEdge, 0)
					Theme.Paint(badge, "badge.sync", {})
					btn._badge = badge
					btn._lbl:SetPoint("RIGHT", badge, "LEFT", -6, 0)
				else
					btn._lbl:SetPoint("RIGHT", btn, "RIGHT", rightEdge, 0)
				end

				if hasPower then
					---@class AgioConfigPower: Button
					---@field _dot Texture
					local pwr = CreateFrame("Button", nil, btn) --[[@as AgioConfigPower]]
					pwr:SetSize(20, 20)
					pwr:SetPoint("RIGHT", -4, 0) -- the 8 px dot ends 10 px from the edge, as the prototype's .pdot in .snav button
					pwr:SetFrameLevel(btn:GetFrameLevel() + 4)

					-- The prototype's .pdot: an 8 px dot, green while the module is on and muted while it is off.
					local dot = pwr:CreateTexture(nil, "ARTWORK")
					dot:SetSize(8, 8)
					dot:SetPoint("CENTER")
					dot:SetTexture("Interface\\AddOns\\Agio\\Media\\Shapes\\dot.png") -- white, tinted by the theme colour below
					pwr._dot = dot
					pwr:SetScript("OnClick", function()
						RequestToggleModule(mod)
					end)
					btn._pwr = pwr
				end

				btn:SetScript("OnClick", function()
					SelectModule(mod.key)
				end)
				sidebarBtns[mod.key] = btn
				sidebarOrder[#sidebarOrder + 1] = mod.key
			end
		end
	end

	-- Places the sidebar top to bottom, as the prototype's .snav: each group with its title, its entries in order. A module
	-- that is not listed is hidden and takes no place, so the ones below move up.
	-- Theme.Nav's side metrics: a group heading is 33.4 px (its text at 15 px below the running y, then 12 px above and 4 px
	-- below the line, and the 2 px gap), and each entry takes 36 px (34 px high and the gap). No space follows a group.
	local function LayoutSidebar()
		local cursorY = -10
		for g = 1, #NAV_GROUPS do
			local grp = NAV_GROUPS[g]
			if groupTitles[g] then
				groupTitles[g]:ClearAllPoints()
				groupTitles[g]:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 18, cursorY - 15)
				cursorY = cursorY - 33.4
			end
			for i = 1, #grp.items do
				local mod = grp.items[i]
				local btn = sidebarBtns[mod.key]
				if IsModuleListed(mod) then
					btn:Show()
					btn:ClearAllPoints()
					btn:SetPoint("TOPLEFT", sidebar, "TOPLEFT", SIDEBAR_INDENT, math.floor(cursorY + 0.5))
					btn:SetPoint("TOPRIGHT", sidebar, "TOPRIGHT", -SIDEBAR_INDENT, math.floor(cursorY + 0.5))
					cursorY = cursorY - (SIDEBAR_ITEM_H + SIDEBAR_ITEM_GAP)
				else
					btn:Hide()
				end
			end
		end
	end
	BuildSidebar()
	LayoutSidebar()
	local function RenderSidebarStates()
		local searching = searchView
		for key, btn in pairs(sidebarBtns) do
			local modDef = MODULE_BY_KEY[key]
			local enabled = IsModuleEnabled(modDef)
			local selected = (not searching) and (key == activeModule)
			-- Theme.Nav's entry: the active one is painted by the theme (its fill), its label is semibold in the accent; the
			-- others are dim. A module that is off is faded.
			Theme.Paint(btn, "nav.item", { active = selected })
			Theme.Text.Apply(btn._lbl, selected and "button" or "body", selected and "acc" or "dim")
			btn._lbl:SetAlpha(enabled and 1 or 0.5)
			if btn._icon then
				Theme.Icon(btn._icon, SIDEBAR_ICONS[key], selected and "acc" or "dim")
				btn._icon:SetAlpha(enabled and 1 or 0.5)
			end
			if btn._pwr then
				Agio.Theme.Color(btn._pwr._dot, enabled and "good" or "muted")
			end
		end
	end

	--- True when the current page is listed.
	---@return boolean
	local function CanShowActivePage()
		return IsModuleListed(MODULE_BY_KEY[activeModule])
	end

	-- Shows the page of a module (or the full search results while they are on screen).
	SelectModule = function(modKey)
		local modDef = MODULE_BY_KEY[modKey] or MODULE_BY_KEY[FallbackModuleKey()]
		if not IsModuleListed(modDef) then
			-- A page that is not listed now (its condition is gone) falls back to the Auction House page.
			modDef = MODULE_BY_KEY[FallbackModuleKey()]
		end
		activeModule = modDef.key
		if searchView then
			RebuildSearch()
			return
		end
		-- The page is built before the header: the page reset is offered by the preference rows the page shows. A page
		-- whose module is off is not built; its banner takes the place of the rows.
		if IsModuleEnabled(modDef) then
			EnsurePage(modDef.key)
		end
		SyncHeader()
		RenderSidebarStates()

		if not IsModuleEnabled(modDef) then
			-- No page is shown here: the next time this page is shown it starts at the top.
			shownKey = nil
			scrollWrap:Hide()
			disabledMsg:SetText(CT("cfg_mod_disabled_msg", modDef.label))
			disabledEnableBtn._label:SetText(CT("cfg_mod_enable_now"))
			refitEnableBtn()
			disabledEnableBtn:SetScript("OnClick", function()
				RequestToggleModule(modDef)
			end)
			disabledBanner:Show()
			SyncActionBar()
			return
		end

		disabledBanner:Hide()
		scrollWrap:Show()
		ShowOnly(modDef.key)
		SyncActionBar()
	end

	-- Save (Aceptar) keeps the changes: they are already in Agio.db, which WoW writes to AgioDB on logout or reload.
	-- The baseline moves to the current values, so the next Cancel reverts only what changes after this point.
	saveBtn:SetScript("OnClick", function()
		local changed = ChangedSinceOpen()
		baseSnapshot = CaptureConfigSnapshot()
		Agio.Log("info", "config", "config.accept", "Configuration accepted", {
			keys = changed,
			reloadRequired = needsReload,
		})
		Agio.Kit.Notify(CT("cfg_saved_toast"), "success", 3.0)
		SyncActionBar()
	end)

	--- A theme change while the window is open (Theme.Windows relayout): the frames are already painted with the new tokens; the
	--- open page is laid out again for them, on the same page and at the same scroll. The search view is rebuilt in place.
	function root:RelayoutInPlace()
		if not root:IsShown() then
			return
		end
		local offset = KeepScroll(function()
			SyncAllConfigControls()
			if searchView then
				RebuildSearch()
			else
				LayoutPage(ActiveKey())
			end
		end)
		SyncActionBar()
		Agio.Log("info", "config", "config.relayout", "Settings laid out again for the style", {
			page = ActiveKey(),
			offset = offset,
		})
	end

	-- Cancel (Cancelar) reverts every snapshot key to the baseline of this open of the window.
	cancelBtn:SetScript("OnClick", function()
		if not baseSnapshot then return end
		if not Agio.db then Agio.Config.Init() end
		local reverted = ChangedSinceOpen()
		local curBuy = Agio.db.windowLayout and Agio.db.windowLayout.ah_buy
		local curSplit = type(curBuy) == "table" and curBuy.splitRatio or nil
		local baseSplit = type(baseSnapshot._ahBuyLayout) == "table" and baseSnapshot._ahBuyLayout.splitRatio or nil
		local splitChanged = not ValuesEqual(curSplit, baseSplit)
		local snapshotKeys = SnapshotKeys()
		for i = 1, #snapshotKeys do
			local k = snapshotKeys[i]
			Agio.db[k] = DeepCopyValue(baseSnapshot[k])
		end
		if type(Agio.db.windowLayout) ~= "table" then
			rawset(Agio.db, "windowLayout", {})
		end
		Agio.db.windowLayout.ah_buy = DeepCopyValue(baseSnapshot._ahBuyLayout)
		Agio.db.windowLayout.ah_offers = DeepCopyValue(baseSnapshot._ahOffersLayout)
		Agio.Log("info", "config", "config.cancel", "Configuration changes reverted", { keys = reverted })
		if Agio.Events and Agio.Events.Emit then
			local cfgEv = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
			local snapshotKeys = SnapshotKeys()
			for i = 1, #snapshotKeys do
				local k = snapshotKeys[i]
				Agio.Events.Emit(cfgEv, k, Agio.db[k])
			end
			EmitOfferColsChanged("cancel", true)
			if splitChanged then
				Agio.Events.Emit((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.AH_LAYOUT_RESET) or "AH_LAYOUT_RESET")
			end
		end
		if Agio.Theme and Agio.Theme.RefreshFonts then Agio.Theme.RefreshFonts() end
		SyncTooltipUI()
		for i = 1, #offerColSyncers do offerColSyncers[i]() end
		-- The page is drawn again at the same scroll: a Cancel does not send the player back to the top.
		KeepScroll(function()
			SyncAllConfigControls()
			if searchView then RebuildSearch() else SelectModule(activeModule) end
		end)
		SyncActionBar()
		Agio.Kit.Notify(CT("cfg_discarded_toast"), "info", 2.5)
	end)

	if Agio.Events and Agio.Events.On then
		-- The names the window keeps (its pages, the keys of its rows) are read in the new language, then the header, the breadcrumb
		-- and the search are written from them (issue #163). The other texts follow by themselves (Agio.Theme.Text).
		Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED) or "LANGUAGE_CHANGED", function()
			for i = 1, #MODULE_ORDER do
				MODULE_ORDER[i].label = MODULE_ORDER[i].liveLabel()
			end
			for _, tracked in pairs(pageRows) do
				for i = 1, #tracked do
					if tracked[i].liveSearchKey then
						tracked[i].searchKey = tracked[i].liveSearchKey()
					end
				end
			end
			indexDirty = true
			if searchView then
				RebuildSearch()
			else
				SyncHeader()
			end
			if dropdown:IsShown() then
				RefreshDropdown()
			end
		end)
		Agio.Events.On("OFFER_COLUMNS_CHANGED", function()
			for i = 1, #offerColSyncers do offerColSyncers[i]() end
			SyncActionBar()
		end)
		Agio.Events.On("CONFIG_CHANGED", function(cfgKey)
			if type(cfgKey) == "string" and cfgKey:sub(1, 7) == "tooltip" then
				SyncTooltipUI()
			end
			-- The index follows the change (a label can show a count or a language): it is built again on the next search.
			indexDirty = true
			if searchView then
				RebuildSearch()
			else
				SyncAllConfigControls()
				SyncHeader()
			end
			if dropdown:IsShown() then
				RefreshDropdown()
			end
			SyncActionBar()
		end)
	end

	scrollFrame:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(scrollFrame, "config.page", function()
			LayoutPage(ActiveKey())
		end)
	end)
	Theme.OnChange(function()
		if root:IsShown() then
			if searchView then RebuildSearch() else SelectModule(activeModule) end
		end
	end)

	function root:EnsureBuilt()
		-- Every open takes its own baseline: Cancel reverts what was changed since the window was opened.
		baseSnapshot = CaptureConfigSnapshot()
		-- A pending reload glows again on every open: the hidden window stopped its animation.
		reloadPulsing = false
		-- Every show re-reads the live state (the market data status included), not only the last CONFIG_CHANGED.
		SyncAllConfigControls()
		-- A language or a module changed while the window was closed: the index is built again on the next search.
		indexDirty = true
		SyncSearchPlaceholder()
		-- Every open starts at the top of its page, also when the same page was the last one shown.
		shownKey = nil
		if searchView then
			RebuildSearch()
		else
			-- The page of the last visit may need Agio Sync, and it is gone: the window opens on the fallback page, without
			-- the notice (that one answers a click).
			SelectModule(CanShowActivePage() and activeModule or FallbackModuleKey())
		end
		SyncActionBar()
	end

	--- Closes any open confirmation modal without running its callback.
	function root:CancelConfirm()
		if pendingConfirmFn or confirmOverlay:IsShown() then
			pendingConfirmFn = nil
			confirmOverlay:Hide()
		end
	end

	--- Closes the search: the dropdown, the full results page and the text of the box. The caller shows the page it needs.
	function root:ResetSearch()
		CloseDropdown()
		typed = ""
		searchView = false
		if searchBox:GetText() ~= "" then
			searchBox:SetText("")
		end
	end

	--- The results of the dropdown, in order: { entry, score } (empty while the dropdown is closed).
	---@return table[]
	function root:GetSearchResults()
		return searchResults
	end

	--- The search index: { entries } of every row of every listed page (built on first use).
	---@return table
	function root:GetSearchIndex()
		return EnsureSearchIndex()
	end

	-- The stable page keys: the module key ("tooltips", "farm"...). The search results are not a page key.
	-- Returns the module key, or nil when no listed page has the key.
	local function ResolvePage(pageKey)
		if type(pageKey) ~= "string" then
			return nil
		end
		local modDef = MODULE_BY_KEY[pageKey]
		if not IsModuleListed(modDef) then
			return nil
		end
		return modDef.key
	end

	--- True when the key names a listed page. Nothing changes.
	---@param pageKey string
	---@return boolean
	function root:CanSelectPage(pageKey)
		return ResolvePage(pageKey) ~= nil
	end

	--- Shows the page of the stable key (see ResolvePage). False, and nothing changes, when the key names no listed page.
	---@param pageKey string
	---@return boolean selected
	function root:SelectPage(pageKey)
		local modKey = ResolvePage(pageKey)
		if not modKey then
			Agio.Log("warn", "config", "page.unknown", "Configuration page key names no listed page", { page = tostring(pageKey) })
			return false
		end
		root:ResetSearch()
		local ok = SelectModule(modKey)
		if ok == false then
			return false
		end
		Agio.Log("debug", "config", "page.selected", "Configuration page selected", { page = modKey })
		return true
	end

	--- The stable key of the page on screen ("ah", "tooltips", "about"...), or the search results key while searching.
	---@return string
	function root:GetPageKey()
		if searchView then return SEARCH_KEY end
		return activeModule
	end

	--- The page registry per page: the keys each row edits (with the count of rows per key) and the section titles.
	---@return table
	function root:GetRegistry()
		return registry
	end

	--- The module keys in the order the sidebar lists them (top group, modules, then the pinned data page).
	---@return string[]
	function root:GetSidebarOrder()
		return sidebarOrder
	end

	-- True while the page is the one on screen: not the search results, the page of the window's current module, and its module
	-- is on (a page of a module that is off is not built).
	local function PageOnScreen(pageKey)
		return not searchView and activeModule == pageKey and IsModuleEnabled(MODULE_BY_KEY[pageKey]) and registry[pageKey] ~= nil
	end

	-- The record of a section (its heading and its panel, or its blocks when it has none) of a page on screen, by its title key;
	-- nil when there is none.
	local function GroupOf(pageKey, titleKey)
		if not PageOnScreen(pageKey) then return nil end
		local group = registry[pageKey].groups[titleKey]
		local body = group and (group.panel or (group.blocks and group.blocks[1]))
		if not body or not body:IsShown() then return nil end
		return group
	end

	-- The tracked rows of a page on screen that edit one of the preference keys, in order, each once.
	local function RowsOf(pageKey, keys)
		if not PageOnScreen(pageKey) then return {} end
		local byKey, out, seen = registry[pageKey].rows, {}, {}
		for _, key in ipairs(keys) do
			for _, entry in ipairs(byKey[key] or {}) do
				if entry.frame and entry.frame:IsShown() and not seen[entry] then
					seen[entry] = true
					out[#out + 1] = entry
				end
			end
		end
		return out
	end

	--- A zone of a page for the guided tour: `{ section = titleKey }` (the heading and the panel of that section) or
	--- `{ rows = { prefKey, ... } }` (the rows that edit those preferences). Returns the frames, or nil while the zone is not on
	--- screen (another page, a module that is off, a section without rows).
	---@param pageKey string
	---@param zone AgioConfigZone
	---@return table|nil frames
	function root:GetZone(pageKey, zone)
		if zone.section then
			local group = GroupOf(pageKey, zone.section)
			if not group then return nil end
			local frames = {}
			if group.heading then frames[#frames + 1] = group.heading.frame end
			frames[#frames + 1] = group.panel
			for _, block in ipairs(group.blocks or {}) do frames[#frames + 1] = block end
			return frames
		end
		local rows = RowsOf(pageKey, zone.rows or {})
		if #rows == 0 then return nil end
		local frames = {}
		for i, entry in ipairs(rows) do
			frames[i] = entry.frame
		end
		return frames
	end

	--- Scrolls the page (the window's own scroll) so that the top of a zone is in view, 12 px under the top edge. False when the
	--- zone is not on screen.
	---@param pageKey string
	---@param zone AgioConfigZone
	---@return boolean revealed
	function root:RevealZone(pageKey, zone)
		local top = nil
		if zone.section then
			local group = GroupOf(pageKey, zone.section)
			if group then
				top = group.heading and -(group.heading.y or 0) or panelTop[group.panel]
			end
		else
			for _, entry in ipairs(RowsOf(pageKey, zone.rows or {})) do
				local y = -(entry.y or 0)
				if top == nil or y < top then top = y end
			end
		end
		if top == nil then return false end
		scrollBar:SetOffset(math.max(0, top - 12), false)
		return true
	end

	--- The footer bar with Save and Cancel, while the page is on screen (the tour's last step on a page with settings); nil otherwise.
	---@param pageKey string
	---@return Frame|nil
	function root:GetActionBar(pageKey)
		if not PageOnScreen(pageKey) then return nil end
		return actionBar
	end

	-- Agio Sync goes away or comes back: the search index is built again (the price download rows need Agio Sync).
	Agio.Sync.OnFeatureChange("config_search", function()
		indexDirty = true
		if searchView then
			RebuildSearch()
		end
		if dropdown:IsShown() then
			RefreshDropdown()
		end
	end)

	-- The window's page builders are kept on the root for the tests (the pages and their keys).
	root._pageBuilders = PAGE_BUILDERS
	root._moduleOrder = MODULE_ORDER
	root._pageRows = pageRows
	root._scrollBar = scrollBar

	return root
end

local mainFrame = nil

local function BuildConfigFrame()
	if mainFrame or not _G.CreateFrame then
		return mainFrame
	end
	local Theme = Agio.Theme
	local f = Theme.Window.Create({
		key = "config",
		name = "AgioConfigFrame",
		title = CT("cfg_window_title"),
		header = false,
		contentPad = false,
		nav = false,
	})

	local body = CreateFrame("Frame", nil, f)
	body:SetPoint("TOPLEFT", 0, -Agio.Theme.TitleBar.Bottom())
	body:SetPoint("BOTTOMRIGHT", 0, 0)
	-- A live theme change re-places the bar and the body with the new metrics (Theme.Windows relayout, after the repaint).
	local function RelayoutBar()
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", 0, -Agio.Theme.TitleBar.Bottom())
		body:SetPoint("BOTTOMRIGHT", 0, 0)
	end

	-- The title bar holds only the title and the close button; the search of every option is in the sidebar.
	local cfgView = BuildConfigContent(body)
	cfgView:Hide()
	f.content = cfgView -- the page API (SelectPage, GetPageKey) of ConfigWindow

	f:HookScript("OnShow", function()
		cfgView:Show()
		cfgView:EnsureBuilt()
	end)
	f:HookScript("OnHide", function()
		cfgView:ResetSearch()
		cfgView:CancelConfirm()
	end)

	-- The settings window is the one window a style change keeps open: it lays its page out again (RelayoutInPlace).
	Agio.Theme.Windows.Register("config", {
		keep = true,
		frame = f,
		relayout = function()
			RelayoutBar()
			cfgView:RelayoutInPlace()
		end,
	})

	f:Hide()
	mainFrame = f
	Agio.Log("info", "config", "window.built", "Configuration window built")
	return f
end

function Agio.UI.OpenConfig(source)
	local f = BuildConfigFrame()
	if not f then
		Agio.Log("error", "config", "window.unavailable", "Configuration window could not be built", { source = source })
		return false
	end
	if not f:IsShown() then
		f:Show()
		Agio.Log("info", "config", "window.open", "Configuration window opened", { source = source or "api" })
	end
	return true
end

function Agio.UI.ToggleConfig(source)
	local f = BuildConfigFrame()
	if not f then return end
	if f:IsShown() then
		f:Hide()
	else
		Agio.UI.OpenConfig(source)
	end
end

--- Opens the configuration window on a page, by its stable key ("tooltips", "farm"...; see root:SelectPage).
--- A key that names no listed page returns false and changes nothing: the window does not open.
---@param pageKey string
---@param source string|nil who asks (for the log)
---@return boolean selected
function ConfigWindow.SelectPage(pageKey, source)
	local f = BuildConfigFrame()
	if not f or not f.content then
		return false
	end
	if not f.content:CanSelectPage(pageKey) then
		Agio.Log("warn", "config", "page.refused", "Configuration page key names no listed page: the window stays as it was",
			{ page = tostring(pageKey), source = source or "page" })
		return false
	end
	Agio.UI.OpenConfig(source or "page")
	return f.content:SelectPage(pageKey)
end

--- The stable key of the page on screen, or nil while the window is not built.
---@return string|nil
function ConfigWindow.GetPageKey()
	local f = mainFrame
	if not f or not f.content then
		return nil
	end
	return f.content:GetPageKey()
end

--- The page registry (keys each row edits, section titles) of the built pages, or nil while the window is not built.
---@return table|nil
function ConfigWindow.GetRegistry()
	local f = mainFrame
	if not f or not f.content then
		return nil
	end
	return f.content:GetRegistry()
end

---@class AgioConfigZone
---@field section string|nil the title key of a section: its heading and its panel
---@field rows string[]|nil the preference keys of the rows that edit them (the tour lights those rows)

--- The frames of a zone of a page for the guided tour (see AgioConfigContent:GetZone); nil while the zone is not on screen or
--- the window is not built.
---@param pageKey string
---@param zone AgioConfigZone
---@return table|nil frames
function ConfigWindow.GetZone(pageKey, zone)
	local f = mainFrame
	if not f or not f.content then
		return nil
	end
	return f.content:GetZone(pageKey, zone)
end

--- Scrolls the page so that the top of a zone is in view. False when the zone is not on screen.
---@param pageKey string
---@param zone AgioConfigZone
---@return boolean revealed
function ConfigWindow.RevealZone(pageKey, zone)
	local f = mainFrame
	if not f or not f.content then
		return false
	end
	return f.content:RevealZone(pageKey, zone)
end

--- The footer bar with Save and Cancel while the page is on screen; nil while the window is not built or the page is not shown.
---@param pageKey string
---@return Frame|nil
function ConfigWindow.GetActionBar(pageKey)
	local f = mainFrame
	if not f or not f.content then
		return nil
	end
	return f.content:GetActionBar(pageKey)
end

function ConfigWindow.GetFrame()
	return mainFrame
end
