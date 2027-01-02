local Agio = _G.Agio or {}
_G.Agio = Agio

-- The item finder: a window with a title bar ("Buscar objeto", the Theme window shell, resizable between the bounds of
-- Theme.Window.SIZES.finder), opened by the shortcut (the binding AGIO_ITEM_FINDER, a preference of "Calidad de vida") and
-- by the minimap menu entry "Buscar objeto". One section, "LO TIENES": the items the player owns on any character, from
-- Agio.Inventory. It shows where the account's items are, by character and source; prices live in the Auction House. Enter
-- searches the selected item in the open Auction House and closes the finder; Escape closes it.
--
-- Pure functions (Finder.Fold, IsPlaceholderName, Rank, TabText, PlanShortcut, ComboOf, UsedPlaces, CharacterLines) read no
-- client API and are tested offline by tests/item_finder.lua (the colours of the names read the client's class table).
-- The panel reads counts only through Agio.Inventory, the classes through Agio.Characters, and names only
-- through Agio.ItemCatalog (stored records; an item whose name is not stored yet is not shown until the catalog stores it).
local Theme = Agio.Theme
local Text = Theme.Text

local Finder = {}
Agio.UI = Agio.UI or {}
Agio.UI.ItemFinder = Finder

local LOG = "finder"
local FRAME_NAME = "AgioItemFinderFrame"
local BINDING = "AGIO_ITEM_FINDER"
local DEFAULT_KEY = "CTRL-F"
local PAD = 14
local SEARCH_H = 36
local SEARCH_TOP = 8 -- the gap between the title bar and the search box
local SEARCH_GAP = 8 -- the gap between the search box and the list
local LIST_BOTTOM = 10 -- the prototype's .ct bottom padding: the list ends this far above the window's bottom edge
local ROW_H = 46
local HEADER_H = 26
local CHAR_H = 28 -- one line per character of an open item (the prototype's .fnd-ch min-height)
local CHAR_GAP = 10 -- the prototype's .fnd-ch gap between its columns
local CELL_GAP = 4 -- the gap between a place's label and its units
local NAME_W = 110 -- the character's name column (minmax(0, 110px))
local PLACE_W = 84 -- one column per place the item is in (minmax(0, 84px))
local SUM_MIN = 56 -- the units column at the right, at least this wide (minmax(56px, 1fr))
local DETAIL_PAD = 8 -- the prototype's .fnd-ex bottom padding, under the last line of an open item
local DETAIL_RIGHT = 10 -- the units column ends under the row's total
local ICON = 28
local ROW_TEXT_LEFT = 8 + ICON + 10
local SCROLL_BAR_W = 8
local MAX_CANDIDATES = 200
local MAX_FUZZY_POOL = 5000 -- measured with luajit -joff: <= 3 ms worst case at 5,000 items (keeps a frame under 5 ms)
Finder.MAX_FUZZY_POOL = MAX_FUZZY_POOL
local TOP_FRACTION = 0.15
local REFRESH_DELAY = 0.2
local TYPING_DELAY = 0.12
local DASH = "—"
local KNOWN_SOURCES = { bags = true, bank = true, mail = true, auction = true }
local MODIFIER_KEYS = {
	LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
	LMETA = true, RMETA = true, UNKNOWN = true,
}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("finder", {
		binding_header = { es = "Agio", en = "Agio" },
		binding_name = { es = "Buscar objeto", en = "Find item" },
		title = { es = "Buscar objeto", en = "Find item" },
		placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
		opening = {
			es = "Abriendo «%s» en la casa de subastas.",
			en = "Opening «%s» in the Auction House.",
		},
		reserved_key = {
			es = "%s ya lo usa WoW (%s). Elige otra tecla.",
			en = "%s is already used by WoW (%s). Choose another key.",
		},
		reserved_fps = { es = "Mostrar FPS", en = "Show FPS" },
		reserved_chat = { es = "Chat", en = "Chat" },
		reserved_target = { es = "Objetivo siguiente", en = "Next target" },
		owned_header = { es = "LO TIENES · %d", en = "YOU HAVE · %d" },
		no_results = { es = "Ningún objeto coincide", en = "No item matches" },
		units = { es = "%d u.", en = "%d u." },
		combat_blocked = {
			es = "El buscador no se abre en combate.",
			en = "The finder does not open in combat.",
		},
		source_bags = { es = "Bolsas", en = "Bags" },
		source_bank = { es = "Banco", en = "Bank" },
		source_mail = { es = "Correo", en = "Mail" },
		source_auction = { es = "Subasta", en = "Auction" },
		source_unknown = { es = "Otro", en = "Other" },
		shortcut_combat = {
			es = "El atajo del buscador se aplicará al salir del combate.",
			en = "The finder shortcut will be applied when combat ends.",
		},
		shortcut_taken = {
			es = "Esa tecla ya está en uso.",
			en = "That key is already in use.",
		},
	})
end

-- The client's Key Bindings headers and names (Bindings.xml, category BINDING_HEADER_AGIO).
local function T(key, ...)
	return Agio.Strings.T("finder", key, ...)
end

-- ---------------------------------------------------------------------------
-- Pure part: matching, ranking, the Tab text and the shortcut plan (no client API).
-- ---------------------------------------------------------------------------

--- Case and accent fold of a text through the shared matcher (Agio.ItemMatch.Normalize), trimmed.
---@param text any
---@return string
function Finder.Fold(text)
	local s = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if Agio.ItemMatch and Agio.ItemMatch.NormalizeWide then
		return Agio.ItemMatch.NormalizeWide(s)
	end
	if Agio.ItemMatch and Agio.ItemMatch.Normalize then
		return Agio.ItemMatch.Normalize(s)
	end
	if Agio.Strings and Agio.Strings.Fold then
		return Agio.Strings.Fold(s) or ""
	end
	return string.lower(s)
end

--- A name that is not a real name (the "Item #<id>" placeholder of a missing name, or blank): never shown.
---@param name any
---@return boolean
function Finder.IsPlaceholderName(name)
	if type(name) ~= "string" or name == "" then
		return true
	end
	return string.find(name, "^Item #") ~= nil or string.find(name, "^%s*$") ~= nil
end

--- Ranks the entries for a query: the owned entries (units > 0) whose folded name contains the folded query, ordered by
--- name, then id. entry = { id, name, folded, units }; units is a number or nil. A blank query lists every owned entry, as the
--- prototype's empty box does. Entries with a placeholder name are never listed.
---@param query string
---@param entries table[]
---@return table[] owned  the matching owned entries, in the order of the panel
function Finder.Rank(query, entries)
	local matcher = Agio.ItemMatch
	local useWide = matcher ~= nil and matcher.ParseWide ~= nil and matcher.MatchesWideFolded ~= nil
	local wideParts = useWide and matcher.ParseWide(query) or nil
	local parts = (not useWide and matcher) and matcher.Parse(query) or nil
	local key = Finder.Fold(query)
	local blank = (wideParts and #wideParts == 0) or (parts and #parts == 0) or (not wideParts and not parts and key == "")
	local owned = {}
	local ranks = (wideParts and wideParts.fullQuery) and {} or nil
	for i = 1, #entries do
		local e = entries[i]
		local ok = (e.units or 0) > 0 and not Finder.IsPlaceholderName(e.name)
		local cls = nil
		if ok and not blank then
			if useWide and wideParts then
				cls = matcher.ClassifyWideFolded(Finder.Fold(e.name), wideParts, false)
				ok = cls ~= nil
			elseif parts then
				ok = matcher.Matches(e.name, parts)
			else
				ok = string.find(e.folded or Finder.Fold(e.name), key, 1, true) ~= nil
			end
		end
		if ok then
			owned[#owned + 1] = e
			if ranks and cls ~= nil then
				ranks[e] = cls
			end
		end
	end
	-- Fuzzy fallback only when nothing else matched and the pool fits within the frame budget (MAX_FUZZY_POOL).
	if #owned == 0 and not blank and useWide and wideParts and wideParts.hasFuzzy and #entries <= MAX_FUZZY_POOL then
		for i = 1, #entries do
			local e = entries[i]
			if (e.units or 0) > 0 and not Finder.IsPlaceholderName(e.name) then
				local cls = matcher.ClassifyWideFolded(Finder.Fold(e.name), wideParts, true)
				if cls then
					owned[#owned + 1] = e
					if ranks then
						ranks[e] = cls
					end
				end
			end
		end
	end
	table.sort(owned, function(a, b)
		if ranks and ranks[a] ~= ranks[b] then
			return (ranks[a] or 9) < (ranks[b] or 9)
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.id < b.id
	end)
	return owned
end

--- The text the search box takes on Tab: the name of the highlighted row, as the prototype does (its Tab sets the box to the
--- current row's name). `rows` is the list the panel shows, `sel` the highlighted index. Nil when no row is highlighted, so the
--- box keeps its text.
---@param rows table[]
---@param sel integer|nil
---@return string|nil
function Finder.TabText(rows, sel)
	local e = sel and rows[sel] or nil
	return e and e.name or nil
end

--- The binding changes that make the shortcut match the preference. `wantedKey` is the preference's key (or nil), `boundKey`
--- the key the action holds now (or nil), `keyAction` the action the wanted key is bound to now (nil or "" when free).
--- Returns the operations ({ op = "clear" | "set", key }) and the reason: "disabled", "no_key", "unchanged", "taken" or "set".
--- A key used by another action is never taken over.
---@param enabled boolean
---@param wantedKey string|nil
---@param boundKey string|nil
---@param keyAction string|nil
---@return { op: string, key: string }[] ops
---@return string reason
function Finder.PlanShortcut(enabled, wantedKey, boundKey, keyAction)
	local ops = {}
	if not enabled then
		if boundKey then
			ops[#ops + 1] = { op = "clear", key = boundKey }
		end
		return ops, "disabled"
	end
	if type(wantedKey) ~= "string" or wantedKey == "" then
		return ops, "no_key"
	end
	if boundKey == wantedKey then
		return ops, "unchanged"
	end
	if keyAction ~= nil and keyAction ~= "" and keyAction ~= BINDING then
		return ops, "taken"
	end
	if boundKey then
		ops[#ops + 1] = { op = "clear", key = boundKey }
	end
	ops[#ops + 1] = { op = "set", key = wantedKey }
	return ops, "set"
end

--- The key combination text of a pressed key with its modifiers, in the client's binding form ("CTRL-SHIFT-F"), or nil when
--- the key is a modifier alone or not a key at all. The order is ALT, CTRL, SHIFT.
---@param key any
---@param ctrl boolean|nil
---@param alt boolean|nil
---@param shift boolean|nil
---@return string|nil
function Finder.ComboOf(key, ctrl, alt, shift)
	if type(key) ~= "string" or key == "" or MODIFIER_KEYS[key] then
		return nil
	end
	local prefix = ""
	if alt then
		prefix = prefix .. "ALT-"
	end
	if ctrl then
		prefix = prefix .. "CTRL-"
	end
	if shift then
		prefix = prefix .. "SHIFT-"
	end
	return prefix .. key
end

-- The keys WoW reserves and the action each one has: the finder never takes them as its key (the prototype's RESERVED).
local RESERVED = {
	["CTRL-R"] = "reserved_fps",
	ENTER = "reserved_chat",
	TAB = "reserved_target",
}

--- The text that refuses a combination the finder cannot take as its key, or nil when the combination is not reserved by WoW.
---@param combo any
---@return string|nil
function Finder.ReservedMessage(combo)
	local action = type(combo) == "string" and RESERVED[combo] or nil
	if not action then
		return nil
	end
	return T("reserved_key", combo, T(action))
end

Finder.BINDING = BINDING
Finder.DEFAULT_KEY = DEFAULT_KEY

-- ---------------------------------------------------------------------------
-- Session state (not saved). The panel is built on the first open.
-- ---------------------------------------------------------------------------

local state = {
	---@type Frame|nil
	frame = nil,
	---@type EditBox|nil
	box = nil,
	---@type AgioKitScrollContainer|nil
	scroll = nil,
	---@type Frame|nil
	content = nil,
	query = "",
	sel = 1,
	expanded = nil, -- the id of the owned row whose details are open
	owned = {}, -- item id -> units, every character, every source (Agio.Inventory, account scope)
	flat = {}, -- the visible entries, in order (the rows the selection moves over)
	items = {}, -- what the panel shows now, in order
	rowPool = {},
	headPool = {},
	charPool = {}, -- the lines of the characters of the open item
	rowY = {},
	tops = {}, -- frame or text -> { top, height } as the last layout placed it (the tour scrolls to them)
	refreshQueued = false,
	typingToken = 0, -- the debounce of the typing: only the last keystroke of a burst refreshes
	pool = nil, -- the searchable items (BuildPool), kept for the session
	inPool = {}, -- item id -> true, the ids already in the pool
	poolDirty = true,
	lastKey = nil, -- the folded query of the last match, and its matches (a longer query narrows them)
	lastMatches = nil,
	lastCapped = false,
	lastPlain = false, -- the last query was one plain part (no synonym, no ";"): only such a query narrows
	lastScanned = 0, -- the pool entries the last match read (tests check the narrowing through it)
	breakdownCache = {}, -- item id -> breakdown rows, for the open panel
	charInfo = nil, -- charKey -> { name, class }, for the open panel
	shortcutPending = false, -- a shortcut change waits for the end of combat
}

-- ---------------------------------------------------------------------------
-- Data: owned counts and names.
-- ---------------------------------------------------------------------------

--- The client's frame profiler in milliseconds (debugprofilestop), the unit of the Agio.Log durations. The clock in
--- milliseconds without it.
local function Now()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return ((_G.GetTime and _G.GetTime()) or 0) * 1000
end

local function CountKeys(set)
	local n = 0
	for _ in pairs(set) do
		n = n + 1
	end
	return n
end

--- Reads the owned counts of every character (Agio.Inventory, account scope) and asks the catalog for the names of the
--- owned items it does not store yet.
local function ReadOwned()
	local t0 = Now()
	state.owned = {}
	if Agio.Inventory and Agio.Inventory.GetTotals then
		local totals = Agio.Inventory.GetTotals({ scope = "account" }) or {}
		for key, units in pairs(totals) do
			local id = Agio.ItemKey.ToID(key)
			if id and type(units) == "number" and units > 0 then
				state.owned[id] = (state.owned[id] or 0) + units
			end
		end
	end
	local requested = 0
	for id in pairs(state.owned) do
		if not Agio.ItemCatalog.IsStored(id) then
			Agio.ItemCatalog.Prioritize(id)
			requested = requested + 1
		end
	end
	Agio.Log("debug", LOG, "owned.read", "Owned items read", {
		items = CountKeys(state.owned),
		requested = requested,
	}, Now() - t0)
end

local function IconOf(id, fallback)
	if Agio.Client.Has("GetItemIconByID") then
		local icon = Agio.Client.GetItemIconByID(id)
		if icon then
			return icon
		end
	end
	return fallback
end

-- Defined with the panel below; the pool build uses them.
local Guard, ScheduleRefresh

--- Adds one item to the searchable pool when its name is stored and it is not there yet. True when it was added.
local function PoolAdd(id)
	if state.inPool[id] or not Agio.ItemCatalog.IsStored(id) then
		return false
	end
	local rec = Agio.ItemCatalog.Get(id)
	local name = rec and rec.name
	if Finder.IsPlaceholderName(name) then
		return false
	end
	state.inPool[id] = true
	state.pool[#state.pool + 1] = { id = id, name = name, folded = Finder.Fold(name), icon = rec.icon }
	return true
end

--- The searchable items: the owned items whose name is stored, each with its folded name. The pool lives for
--- the session and only grows: an open adds the ids it has not seen, and a stored name adds its one item (PoolAddLoaded).
--- A keystroke never walks the catalog and a name load never rebuilds the pool. An item no longer owned stays in the pool
--- but is not listed (Rank lists owned entries only).
local function BuildPool()
	local t0 = Now()
	state.pool = state.pool or {}
	state.poolDirty = false
	local added = 0
	for id in pairs(state.owned) do
		if PoolAdd(id) then
			added = added + 1
		end
	end
	state.lastKey, state.lastMatches = nil, nil
	Agio.Log("debug", LOG, "pool.built", "Item finder pool updated", { items = #state.pool, added = added }, Now() - t0)
end

--- A name was stored: adds that item to the pool when the finder searches it. True when the results may change.
local function PoolAddLoaded(id)
	id = tonumber(id)
	if not id or not state.pool then
		return false
	end
	if not state.owned[id] then
		return false
	end
	if PoolAdd(id) then
		state.lastKey, state.lastMatches = nil, nil
		return true
	end
	return false
end

--- True only when every item matching `nextParts` (without fuzzy) is guaranteed to have matched `prevParts`.
--- Rejects multi-part queries, variants/synonyms, and cases where a connecting word is dropped ("x d" -> "x de").
---@param prevParts AgioWideQuery|nil
---@param nextParts AgioWideQuery
---@param key string
---@return boolean
local function IsStricterWide(prevParts, nextParts, key)
	if not prevParts or #prevParts ~= 1 or #nextParts ~= 1 or key:find("[;,]") then
		return false
	end
	local prevWords = prevParts[1].words
	local nextWords = nextParts[1].words
	for i = 1, #prevWords do
		if prevWords[i].variants then
			return false
		end
	end
	for j = 1, #nextWords do
		if nextWords[j].variants then
			return false
		end
	end
	for i = 1, #prevWords do
		local pw = prevWords[i].w
		local covered = false
		for j = 1, #nextWords do
			if nextWords[j].w:find(pw, 1, true) ~= nil then
				covered = true
				break
			end
		end
		if not covered then
			return false
		end
	end
	return true
end

--- The pool items whose name matches the query through Agio.ItemMatch. Narrowing reuses previous results only when
--- IsStricterWide proves the new parsed query is at least as strict as the previous non-fuzzy query.
local function Matches(key)
	if state.poolDirty or not state.pool then
		BuildPool()
	end
	local matcher = Agio.ItemMatch
	local wideParts = matcher.ParseWide(key)
	if #wideParts == 0 then
		return {}
	end
	local source = state.pool or {}
	local lastMatches = state.lastMatches
	if not state.lastUsedFuzzy and lastMatches and not state.lastCapped
		and IsStricterWide(state.lastParts, wideParts, key) then
		source = lastMatches
	end
	state.lastScanned = #source
	local keep, prefix, inner = {}, {}, {}
	local function ScanPass(allowFuzzy)
		for _, p in ipairs(source) do
			local cls = matcher.ClassifyWideFolded(p.folded, wideParts, allowFuzzy)
			if cls then
				if state.owned[p.id] then
					keep[#keep + 1] = p
				elseif cls <= 1 then
					prefix[#prefix + 1] = p
				else
					inner[#inner + 1] = p
				end
			end
		end
	end
	ScanPass(false)
	local usedFuzzy = false
	if #keep == 0 and #prefix == 0 and #inner == 0 and wideParts.hasFuzzy
		and #(state.pool or {}) <= MAX_FUZZY_POOL then
		usedFuzzy = true
		source = state.pool or {}
		ScanPass(true)
	end
	local capped = false
	for _, list in ipairs({ prefix, inner }) do
		for i = 1, #list do
			if #keep >= MAX_CANDIDATES then
				capped = true
				break
			end
			keep[#keep + 1] = list[i]
		end
	end
	state.lastKey, state.lastParts, state.lastMatches, state.lastCapped, state.lastUsedFuzzy = key, wideParts, keep, capped, usedFuzzy
	return keep
end

--- Entries of the search: the stored items whose name matches the query (Agio.ItemMatch), among the owned items.
local function QueryEntries(query)
	local trimmed = tostring(query or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then
		return {}
	end
	local hits = Matches(trimmed)
	local entries = {}
	for i = 1, #hits do
		local h = hits[i]
		entries[#entries + 1] = {
			id = h.id,
			name = h.name,
			folded = h.folded,
			icon = h.icon,
			units = state.owned[h.id],
		}
	end
	return entries
end

--- Every owned item whose name is stored: what the empty box lists (the prototype's empty search shows them all).
local function AllOwnedEntries()
	if state.poolDirty or not state.pool then
		BuildPool()
	end
	local entries = {}
	for _, p in ipairs(state.pool) do
		if state.owned[p.id] then
			entries[#entries + 1] = {
				id = p.id,
				name = p.name,
				folded = p.folded,
				icon = p.icon,
				units = state.owned[p.id],
			}
		end
	end
	return entries
end

local function EntriesFor(query)
	local trimmed = tostring(query or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then
		return AllOwnedEntries()
	end
	return QueryEntries(trimmed)
end

--- Test hook: the owned counts the finder reads (id -> units). The pool and the match cache are built again from them.
---@param owned table<integer, integer>
function Finder.SetOwnedForTests(owned)
	state.owned = owned
	state.pool, state.inPool, state.poolDirty = nil, {}, true
	state.lastKey, state.lastMatches, state.lastCapped, state.lastPlain = nil, nil, false, false
end

--- Test hook: the owned entries the panel ranks for a query (as Refresh does), and how many pool entries the match read.
---@return table[] ranked
---@return integer scanned
function Finder.SearchForTests(query)
	local ranked = Finder.Rank(query, EntriesFor(query))
	return ranked, state.lastScanned
end

-- ---------------------------------------------------------------------------
-- Details of an owned row: where the units are.
-- ---------------------------------------------------------------------------

-- The prototype's order of the places; a source the client adds later comes after them, in the order the breakdown gives it.
local PLACE_ORDER = { bags = 1, bank = 2, mail = 3, auction = 4 }

--- The places an item is in, in the prototype's order, keeping only the places where a character holds units: so the lines of
--- the characters line up under the same columns. Pure.
---@param rows table[] breakdown rows { charKey, source, count }
---@return string[] sources
function Finder.UsedPlaces(rows)
	local seen, out, first = {}, {}, {}
	for i = 1, #rows do
		local r = rows[i]
		if type(r.count) == "number" and r.count > 0 and not seen[r.source] then
			seen[r.source] = true
			out[#out + 1] = r.source
			first[r.source] = #out
		end
	end
	local function Rank(source)
		return PLACE_ORDER[source] or (10 + first[source])
	end
	table.sort(out, function(a, b)
		return Rank(a) < Rank(b)
	end)
	return out
end

--- The colour of a class from the client's class colours, nil when the class is unknown.
---@param classFile string|nil
---@return number|nil, number|nil, number|nil
function Finder.ClassRgb(classFile)
	local colors = _G.RAID_CLASS_COLORS
	local c = (type(classFile) == "string" and type(colors) == "table") and colors[classFile] or nil
	if type(c) == "table" and type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" then
		return c.r, c.g, c.b
	end
	return nil
end

--- A name in its class colour (the prototype's .fnd-pj); the text colour when the class is unknown.
---@param name string
---@param classFile string|nil
---@return string
function Finder.NameText(name, classFile)
	local r, g, b = Finder.ClassRgb(classFile)
	local code = Theme.ColorCode("text")
	if r then
		code = string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
	end
	return code .. tostring(name) .. "|r"
end

--- The names of the characters of a closed row: each in its class colour, separated by " · ". Pure.
---@param list table[] { name, class }
---@return string
function Finder.NamesText(list)
	local parts = {}
	for i = 1, #list do
		parts[i] = Finder.NameText(list[i].name, list[i].class)
	end
	return table.concat(parts, " · ")
end

--- The lines of an open owned row, one per character that holds units, in the breakdown's order: its name and class, its
--- units by place (`cells`, keyed by source) and its units in total. Pure: `info` maps a charKey to { name, class }.
---@param rows table[] breakdown rows { charKey, source, count }
---@param info table<string, { name: string|nil, class: string|nil }>|nil
---@return { places: string[], lines: table[] }
function Finder.CharacterLines(rows, info)
	local byChar, order = {}, {}
	for i = 1, #rows do
		local r = rows[i]
		local c = byChar[r.charKey]
		if not c then
			local entry = info and info[r.charKey] or nil
			c = { key = r.charKey, name = (entry and entry.name) or r.charKey, class = entry and entry.class or nil, cells = {}, units = 0 }
			byChar[r.charKey] = c
			order[#order + 1] = c
		end
		if type(r.count) == "number" and r.count > 0 then
			c.cells[r.source] = (c.cells[r.source] or 0) + r.count
			c.units = c.units + r.count
		end
	end
	local lines = {}
	for i = 1, #order do
		if order[i].units > 0 then
			lines[#lines + 1] = order[i]
		end
	end
	return { places = Finder.UsedPlaces(rows), lines = lines }
end

--- The name and the class of each character of the account, by character key (Agio.Inventory for the names, Agio.Characters
--- for the classes), read once per opening of the finder.
---@return table<string, { name: string|nil, class: string|nil }>
local function CharacterInfo()
	if state.charInfo then
		return state.charInfo
	end
	local info = {}
	if Agio.Inventory and Agio.Inventory.GetCharacters then
		local list = Agio.Inventory.GetCharacters() or {}
		for i = 1, #list do
			info[list[i].charKey] = { name = list[i].name or list[i].charKey }
		end
	end
	if Agio.Characters and type(Agio.Characters.GetAll) == "function" then
		local recs = Agio.Characters.GetAll() or {}
		for i = 1, #recs do
			local entry = info[recs[i].key] or {}
			entry.name = entry.name or recs[i].name
			entry.class = recs[i].class
			info[recs[i].key] = entry
		end
	end
	state.charInfo = info
	return info
end

--- The label of a source: the sources the breakdown returns are shown as they come (none is hard-coded as a column).
local function SourceLabel(source)
	if KNOWN_SOURCES[source] then
		return T("source_" .. source)
	end
	return T("source_unknown")
end

--- The breakdown rows of an item (Agio.Inventory.GetBreakdown): one per character and source, in the order the inventory
--- gives them. Empty when the inventory is not loaded.
local function BreakdownOf(id)
	local cached = state.breakdownCache[id]
	if cached then
		return cached
	end
	local rows = {}
	if Agio.Inventory and Agio.Inventory.GetBreakdown then
		-- The account scope: the finder lists the characters of the whole account, not only the logged-in one.
		rows = Agio.Inventory.GetBreakdown("i:" .. id, { scope = "account" }) or {}
	end
	state.breakdownCache[id] = rows
	return rows
end

--- The names of the characters holding units of an item, for the closed row (in class colour, joined by " · ").
local function WhereOf(rows)
	return Finder.NamesText(Finder.CharacterLines(rows, CharacterInfo()).lines)
end

-- ---------------------------------------------------------------------------
-- Panel: the frame, the search box, the rows and the details.
-- ---------------------------------------------------------------------------

local Refresh
local Layout

Guard = function(event, fn)
	return function(...)
		return Agio.SafeCall(LOG, event, fn, ...)
	end
end

-- The item tooltip of a row: the shared Kit helper, as the other item lists show it (Kit.ShowItemTooltip). A row is recycled,
-- so it reads its item when the mouse enters it. The tooltip hides on leave, on a scroll, on a new search and when the window
-- closes; a refresh that finds the mouse still over a row shows that row's item again (a row opened, a name that loaded).
local tipRow = nil

local function HideRowTip()
	if not tipRow then
		return
	end
	tipRow = nil
	if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
		Agio.Kit.HideItemTooltip()
	end
end

local function ShowRowTip(row)
	local e = row._entry
	if not (e and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function") then
		return
	end
	tipRow = row
	Agio.Kit.ShowItemTooltip(row, { itemID = e.id })
end

local function NewRow(content)
	---@class AgioItemFinderRow: Button
	---@field sel Texture
	---@field icon Texture
	---@field name FontString
	---@field where FontString
	---@field total FontString
	local row = CreateFrame("Button", nil, content)
	row:SetHeight(ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row.sel = row:CreateTexture(nil, "BACKGROUND")
	row.sel:SetAllPoints(row)
	row.sel:Hide()
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ICON, ICON)
	row.icon:SetPoint("LEFT", row, "LEFT", 8, 0)
	row.name = Text.Create(row, "text", 13)
	row.name:SetPoint("TOPLEFT", row, "TOPLEFT", ROW_TEXT_LEFT, -7)
	row.where = Text.Create(row, "muted", 11)
	row.where:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", ROW_TEXT_LEFT, 7)
	row.total = Text.Create(row, "text", 12)
	row.total:SetJustifyH("RIGHT")
	row.total:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -7)
	row:SetScript("OnEnter", Guard("row.tip", function(self)
		ShowRowTip(self)
	end))
	row:SetScript("OnLeave", Guard("row.tipHide", HideRowTip))
	return row
end

local function NewHead(content)
	return Text.Create(content, "accent", 11)
end

--- One line of an open row, for one character (the prototype's .fnd-ch): a 1 px rule on top, the name in its class colour,
--- one cell per place the item is in, and the character's units at the right.
local function NewCharLine(content)
	---@class AgioItemFinderCharLine: Frame
	---@field rule Texture
	---@field name FontString
	---@field units FontString
	---@field cells { label: FontString, count: FontString }[]
	local line = CreateFrame("Frame", nil, content)
	line:SetHeight(CHAR_H)
	line.rule = line:CreateTexture(nil, "ARTWORK")
	line.rule:SetHeight(1)
	line.rule:SetPoint("TOPLEFT", line, "TOPLEFT", 0, 0)
	line.rule:SetPoint("TOPRIGHT", line, "TOPRIGHT", 0, 0)
	Theme.Color(line.rule, "rule")
	line.name = Text.Create(line, "body", 12)
	line.units = Text.Create(line, "dim", 12)
	line.units:SetJustifyH("RIGHT")
	line.cells = {}
	return line
end

--- One cell of a character's line: the place's label (muted) and its units (bold, the text colour) after it.
local function NewCharCell(line)
	local label = Text.Create(line, "muted", 11)
	label:SetJustifyH("LEFT")
	label:SetWordWrap(false)
	local count = Text.Create(line, "small_strong", 11)
	count:SetJustifyH("LEFT")
	count:SetWordWrap(false)
	return { label = label, count = count }
end

local function Pooled(pool, index, make, parent)
	local item = pool[index]
	if not item then
		item = make(parent)
		pool[index] = item
	end
	return item
end

--- Scrolls the list so the band from `top` to `bottom` (in the list's own units) is in view.
local function ScrollInView(top, bottom)
	local bar = state.scrollBar
	if not bar then
		return
	end
	local cur = bar:GetOffset() or 0
	local view = state.scroll:GetHeight() or 0
	if top < cur then
		bar:SetOffset(top)
	elseif bottom > cur + view then
		bar:SetOffset(bottom - view)
	end
end

--- Scrolls the list so the row at `index` is in view.
local function EnsureVisible(index)
	if not state.rowY[index] then
		return
	end
	local top = state.rowY[index]
	ScrollInView(top, top + ROW_H)
end

--- Lays out one line of an open row for `places` columns: the name at the left, one cell per place (the columns share the room
--- left of the units column, as the prototype's grid does) and the character's units at the right. Text that does not fit is
--- cut with an ellipsis.
local function LayoutCharLine(line, width, places)
	local avail = width - ROW_TEXT_LEFT - DETAIL_RIGHT
	local cellW = PLACE_W
	if places > 0 then
		cellW = math.max(0, math.min(PLACE_W, (avail - NAME_W - SUM_MIN - (places + 1) * CHAR_GAP) / places))
	end
	line.name:ClearAllPoints()
	line.name:SetPoint("LEFT", line, "LEFT", ROW_TEXT_LEFT, 0)
	Text.Fit(line.name, line.fullName, NAME_W)
	local x = ROW_TEXT_LEFT + NAME_W + CHAR_GAP
	for i = 1, places do
		local cell = line.cells[i]
		if cell.used then
			cell.label:ClearAllPoints()
			cell.label:SetPoint("LEFT", line, "LEFT", x, 0)
			cell.count:ClearAllPoints()
			cell.count:SetPoint("LEFT", cell.label, "RIGHT", CELL_GAP, 0)
			local countW = cell.count:GetStringWidth() or 0
			Text.Fit(cell.label, cell.fullLabel, math.max(0, cellW - countW - CELL_GAP))
		end
		x = x + cellW + CHAR_GAP
	end
	line.units:ClearAllPoints()
	line.units:SetPoint("RIGHT", line, "RIGHT", -DETAIL_RIGHT, 0)
	line.units:SetWidth(math.max(SUM_MIN, width - DETAIL_RIGHT - x))
	Text.Fit(line.units, line.fullUnits, math.max(SUM_MIN, width - DETAIL_RIGHT - x))
end

--- Positions the items the panel shows (the rows, their lines and the headers) and sizes the scroll child. Runs again
--- when the text scale changes: every text is fitted to the room its row leaves, so nothing overlaps at a larger size.
Layout = function()
	local content = state.content
	if not content then
		return
	end
	local width = state.frame:GetWidth() - 2 * PAD - SCROLL_BAR_W
	content:SetWidth(width)
	local y = 0
	state.rowY = {}
	state.tops = {}
	for i = 1, #state.items do
		local it = state.items[i]
		if it.kind == "head" or it.kind == "empty" then
			it.fs:ClearAllPoints()
			it.fs:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -y - 6)
			it.fs:SetWidth(width - 8)
			state.tops[it.fs] = { top = y, height = HEADER_H }
			y = y + HEADER_H
		elseif it.kind == "row" then
			local row = it.frame
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
			row:SetWidth(width)
			local rightW = math.max(row.total:GetStringWidth() or 0, 56)
			local textW = math.max(40, width - ROW_TEXT_LEFT - rightW - 18)
			Text.Fit(row.name, row.fullName or "", textW)
			Text.Fit(row.where, row.fullWhere or "", textW)
			state.rowY[it.index] = y
			state.tops[row] = { top = y, height = ROW_H }
			y = y + ROW_H
		elseif it.kind == "char" then
			local line = it.frame
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
			line:SetWidth(width)
			LayoutCharLine(line, width, line.places)
			state.tops[line] = { top = y, height = CHAR_H }
			y = y + CHAR_H
		end
		-- The lines of an open row end with the prototype's bottom padding (.fnd-ex).
		if it.kind == "char" then
			local nextItem = state.items[i + 1]
			if not nextItem or nextItem.kind ~= "char" then
				y = y + DETAIL_PAD
			end
		end
	end
	state.scroll:UpdateScroll(math.max(y + 8, 1))
end

--- Opens or closes the details of an owned row (only one row is open at a time).
function Finder.ToggleExpanded(id, index)
	if state.expanded == id then
		state.expanded = nil
	else
		state.expanded = id
	end
	if index then
		state.sel = index
	end
	Agio.Log("debug", LOG, "expand", "Item finder row toggled", { open = state.expanded ~= nil })
	Refresh()
end

local function Move(delta)
	local n = #state.flat
	if n == 0 then
		return
	end
	state.sel = math.min(n, math.max(1, state.sel + delta))
	Refresh()
end

--- The id and the index of the selected row, or nil when no row is selected.
local function SelectedOwned()
	local e = state.flat[state.sel]
	if e then
		return e.id, state.sel
	end
	return nil, nil
end

--- Refresh the panel: builds the items from the ranked entries and the expanded row, then shows them.
Refresh = function()
	local t0 = Now()
	local keep = tipRow
	HideRowTip()
	local query = state.query
	local ranked = Finder.Rank(query, EntriesFor(query))

	state.flat = {}
	for i = 1, #ranked do
		state.flat[i] = ranked[i]
	end
	if state.sel > #state.flat then
		state.sel = math.max(1, #state.flat)
	end
	if state.expanded then
		local still = false
		for i = 1, #state.flat do
			if state.flat[i].id == state.expanded then
				still = true
			end
		end
		if not still then
			state.expanded = nil
		end
	end

	local items = {}
	local rowsUsed, headsUsed, charsUsed = 0, 0, 0
	local function AddText(kind, pool, text)
		headsUsed = headsUsed + 1
		local fs = Pooled(pool, headsUsed, NewHead, state.content)
		fs:SetText(text)
		fs:Show()
		items[#items + 1] = { kind = kind, fs = fs }
	end
	-- One line of an open row: the character's name in its class colour, its units in each place and its units in total.
	local function AddCharLine(line, places)
		charsUsed = charsUsed + 1
		local frame = Pooled(state.charPool, charsUsed, NewCharLine, state.content)
		frame.fullName = Finder.NameText(line.name, line.class)
		frame.fullUnits = T("units", line.units)
		frame.places = #places
		frame.name:SetText(frame.fullName)
		frame.units:SetText(frame.fullUnits)
		frame.name:Show()
		frame.units:Show()
		for i = 1, #places do
			local cell = frame.cells[i] or NewCharCell(frame)
			frame.cells[i] = cell
			local source = places[i]
			local units = line.cells[source]
			cell.used = units ~= nil
			if units then
				cell.fullLabel = SourceLabel(source)
				cell.label:SetText(cell.fullLabel)
				cell.count:SetText(tostring(units))
				cell.label:Show()
				cell.count:Show()
			else
				cell.label:Hide()
				cell.count:Hide()
			end
		end
		for i = #places + 1, #frame.cells do
			frame.cells[i].used = false
			frame.cells[i].label:Hide()
			frame.cells[i].count:Hide()
		end
		frame:Show()
		items[#items + 1] = { kind = "char", frame = frame }
	end
	local function AddRows()
		for index, e in ipairs(state.flat) do
			rowsUsed = rowsUsed + 1
			local row = Pooled(state.rowPool, rowsUsed, NewRow, state.content)
			row:Show()
			row._entry = e
			row:SetScript("OnClick", Guard("row.click", function()
				state.sel = index
				Finder.ToggleExpanded(e.id, index)
			end))
			-- Only the selected row is highlighted: a pooled row that is no longer selected clears the skin's highlight too (the
			-- Agio skin adds a side bar that only Selection(tex, 0) hides).
			local selected = index == state.sel
			Theme.Selection(row.sel, selected and 0.2 or 0)
			row.sel:SetShown(selected)
			row.fullName = e.name or ""
			row.name:SetText(row.fullName)
			local icon = IconOf(e.id, e.icon)
			if icon then
				row.icon:SetTexture(icon)
				row.icon:Show()
			else
				row.icon:Hide()
			end
			-- The open row names no one: its characters are the lines under it.
			local open = state.expanded == e.id
			row.fullWhere = open and "" or WhereOf(BreakdownOf(e.id))
			row.total:SetText(T("units", e.units or 0))
			row.where:SetText(row.fullWhere)
			items[#items + 1] = { kind = "row", frame = row, index = index }
			if open then
				local rows = BreakdownOf(e.id)
				local detail = Finder.CharacterLines(rows, CharacterInfo())
				for _, line in ipairs(detail.lines) do
					AddCharLine(line, detail.places)
				end
			end
		end
	end

	-- The header with the count is always shown, as the prototype's "LO TIENES · N"; no match (or no owned item) shows the empty state.
	AddText("head", state.headPool, T("owned_header", #ranked))
	if #ranked > 0 then
		AddRows()
	else
		AddText("empty", state.headPool, T("no_results"))
	end
	for i = rowsUsed + 1, #state.rowPool do
		state.rowPool[i]:Hide()
	end
	for i = headsUsed + 1, #state.headPool do
		state.headPool[i]:Hide()
	end
	for i = charsUsed + 1, #state.charPool do
		state.charPool[i]:Hide()
	end
	state.items = items
	Layout()
	EnsureVisible(state.sel)
	if keep and keep:IsShown() and keep:IsMouseOver() then
		ShowRowTip(keep)
	end
	Agio.Log("debug", LOG, "refresh", "Item finder results built", {
		owned = #ranked,
		queryLength = #query,
		expanded = state.expanded ~= nil,
	}, Now() - t0)
end

--- Tab sets the box to the name of the highlighted row, the caret at its end, and highlights the first row (the prototype's Tab).
local function OnTab(self)
	local text = Finder.TabText(state.flat, state.sel)
	if not text then
		return
	end
	state.sel = 1
	self:SetText(text)
	self:SetCursorPosition(string.len(text))
	Agio.Log("debug", LOG, "complete", "Search box set to the highlighted item's name", {})
end

ScheduleRefresh = function()
	if not (state.frame and state.frame:IsShown()) or state.refreshQueued then
		return
	end
	if not (_G.C_Timer and _G.C_Timer.After) then
		Refresh()
		return
	end
	state.refreshQueued = true
	_G.C_Timer.After(REFRESH_DELAY, Guard("refresh.deferred", function()
		state.refreshQueued = false
		if state.frame and state.frame:IsShown() then
			Refresh()
		end
	end))
end

--- The distance from the window's top edge to the search box: the title bar, then the gap.
local function ContentTop()
	return Theme.TitleBar.Bottom() + SEARCH_TOP
end

local function BuildFrame()
	local bounds = Theme.Window.SIZES.finder
	-- The window shell: the title bar with "Buscar objeto" and the close button, the resize grip with the size bounds and the
	-- position and size memory (windowLayout.finder). It opens at the top of the screen, as before, until it is moved.
	local screenH = UIParent:GetHeight() or 768
	local f = Theme.Window.Create({
		key = "finder",
		name = FRAME_NAME,
		title = T("title"),
		logo = false,
		header = false,
		nav = false,
		width = bounds.def[1],
		height = bounds.def[2],
		point = "TOP",
		relPoint = "TOP",
		x = 0,
		y = -math.floor(screenH * TOP_FRACTION),
		layoutKey = "finder",
		minW = bounds.min[1],
		minH = bounds.min[2],
		maxW = bounds.max[1],
		maxH = bounds.max[2],
		onClose = Guard("close.button", function()
			Agio.Log("debug", LOG, "close", "Item finder closed", { reason = "close_button" })
		end),
	})
	f:Hide()
	f:HookScript("OnSizeChanged", Guard("size.changed", function()
		Agio.Theme.Window.Resized(f, "finder.layout", Layout)
	end))

	local box = Theme.Fields.CreateSearchBox(f, { width = bounds.def[1] - 2 * PAD, height = SEARCH_H, placeholder = T("placeholder") })
	box:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ContentTop())
	box:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -ContentTop())
	box:HookScript("OnTextChanged", Guard("text.changed", function(self, userInput)
		HideRowTip()
		state.query = self:GetText() or ""
		if userInput then
			state.sel = 1
			state.expanded = nil
		end
		-- Typing is debounced: only the last keystroke of a burst builds the results, so the box never stalls.
		state.typingToken = state.typingToken + 1
		local token = state.typingToken
		if not (userInput and _G.C_Timer and _G.C_Timer.After) then
			Refresh()
			return
		end
		_G.C_Timer.After(TYPING_DELAY, Guard("typing.settled", function()
			if token == state.typingToken and state.frame and state.frame:IsShown() then
				Refresh()
			end
		end))
	end))
	-- The panel's keys: Tab completes, Up and Down move, Escape closes the finder.
	box:SetScript("OnTabPressed", Guard("key.tab", function(self)
		OnTab(self)
	end))
	box:SetScript("OnArrowPressed", Guard("key.arrow", function(_, key)
		if key == "UP" then
			Move(-1)
		elseif key == "DOWN" then
			Move(1)
		elseif key == "RIGHT" or key == "LEFT" then
			-- Right opens the details of the selected owned row, Left closes them.
			local id, index = SelectedOwned()
			if id and ((key == "RIGHT") ~= (state.expanded == id)) then
				Finder.ToggleExpanded(id, index)
			end
		end
	end))
	-- Escape closes the finder at once: no text is cleared first, and losing the focus never closes it (a click elsewhere
	-- leaves the finder open, as the prototype does).
	box:SetScript("OnEscapePressed", Guard("key.escape", function()
		Finder.Hide("escape")
	end))
	-- Enter searches the selected item in the open Auction House and closes the finder. With the Auction House closed, or with no
	-- selected row, it does nothing and the finder stays open.
	Theme.Fields.OnSearchSubmit(box, Guard("key.enter", function()
		local entry = state.flat[state.sel]
		if entry and Finder.OpenInAuctionHouse(entry) then
			Finder.Hide("enter")
		end
	end))

	-- Agio's slim scroll bar inside the list (the same as the settings window): the template's bar sat outside the panel.
	local scroll, _, content, scrollBar = Agio.Kit.CreateSlimScrollFrame(f, { barWidth = 5, wheelStep = ROW_H, onScroll = HideRowTip })
	---@cast scroll -nil
	---@cast content -nil
	-- The list fills the window below the search box to the bottom edge: the window has no footer (the prototype shows none).
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(ContentTop() + SEARCH_H + SEARCH_GAP))
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, LIST_BOTTOM)
	state.scrollBar = scrollBar

	state.frame, state.box, state.scroll, state.content = f, box, scroll, content
	f:HookScript("OnShow", Guard("show", function()
		local t0 = Now()
		state.expanded, state.sel, state.query = nil, 1, ""
		state.breakdownCache, state.charInfo = {}, nil
		state.poolDirty = true
		ReadOwned()
		box:SetText("")
		Refresh()
		box:SetFocus()
		Agio.Log("info", LOG, "open", "Item finder opened", {
			owned = CountKeys(state.owned),
			}, Now() - t0)
	end))
	f:HookScript("OnHide", Guard("hide", function()
		HideRowTip()
		box:ClearFocus()
	end))

	Theme.Windows.Register("item_finder", {
		frame = f,
		close = function()
			Finder.Hide("style")
		end,
		relayout = function()
			Layout()
		end,
	})
	Text.OnFontsChanged(Guard("fonts.changed", function()
		if state.content then
			Layout()
		end
	end))
	return f
end

-- ---------------------------------------------------------------------------
-- Opening and closing.
-- ---------------------------------------------------------------------------

--- Shows the finder (built on the first open).
function Finder.Show()
	if not _G.CreateFrame then
		return
	end
	-- The finder never opens in combat (a toast says so); an open finder closes when combat starts.
	if _G.InCombatLockdown and _G.InCombatLockdown() then
		Agio.Log("info", LOG, "open.combat", "Item finder not opened in combat", {})
		if Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T("combat_blocked"), "warn")
		end
		return
	end
	if not state.frame then
		BuildFrame()
	end
	state.frame:Show()
end

--- Hides the finder. `reason` goes to the log.
---@param reason string
function Finder.Hide(reason)
	if state.frame and state.frame:IsShown() then
		state.frame:Hide()
		Agio.Log("debug", LOG, "close", "Item finder closed", { reason = reason or "" })
	end
end

--- Opens the finder when it is closed, closes it when it is open (the shortcut and the minimap menu entry).
function Finder.Toggle()
	if state.frame and state.frame:IsShown() then
		Finder.Hide("toggle")
	else
		Finder.Show()
	end
end

--- Whether the finder is open now.
---@return boolean
function Finder.IsShown()
	return state.frame ~= nil and state.frame:IsShown() == true
end

--- The frames of the tour's zones (UI/Tours/Finder.lua), read when a step is shown: the search box, the header
--- "LO TIENES", the first row and the first line of an open row (nil when no row or no line is shown), and the title bar.
--- Nil until the panel is built. Creates nothing.
---@return { search: table, header: table, row: table|nil, line: table|nil, titleBar: table }|nil
function Finder.TourParts()
	if not (state.frame and state.box and state.scroll and state.headPool[1]) then
		return nil
	end
	local frame = state.frame
	---@cast frame AgioThemeWindowFrame
	local row = state.rowPool[1]
	local line = state.charPool[1]
	return {
		search = state.box,
		header = state.headPool[1],
		row = row and row:IsShown() and row or nil,
		line = line and line:IsShown() and line or nil,
		titleBar = frame.titleBar,
	}
end

--- Scrolls the list so a row, a line of an open row or the header is in view (the tour's reveal). Changes nothing else.
---@param frame table|nil one of the frames of TourParts
function Finder.TourReveal(frame)
	local place = frame and state.tops[frame] or nil
	if place then
		ScrollInView(place.top, place.top + place.height)
	end
end

--- Searches an owned item in the Auction House at the auctioneer (AHFrame.ShowBuyItem, the same call the buy lists and
--- Arbitrage make). Only when the Auction House is open at the auctioneer: with it closed nothing happens (owner decision,
--- 2026-12-17), no browse mode and no toast. The "Abriendo «item» en la casa de subastas." toast is shown when the item is shown.
---@param entry { id: integer, name: string }
---@return boolean opened
function Finder.OpenInAuctionHouse(entry)
	local t0 = Now()
	local AH = Agio.UI and Agio.UI.AHFrame
	local houseOpen = Agio.AH and Agio.AH.GetOpenHouse and Agio.AH.GetOpenHouse() ~= nil
	local opened = false
	if houseOpen and AH and type(AH.ShowBuyItem) == "function" then
		opened = AH.ShowBuyItem(entry.id) == true
	end
	if opened and Agio.Kit and Agio.Kit.Notify then
		Agio.Kit.Notify(T("opening", entry.name), "info")
	end
	Agio.Log("info", LOG, "ah.open", "Item finder searched an item in the Auction House", {
		itemID = entry.id,
		houseOpen = houseOpen,
		opened = opened,
	}, Now() - t0)
	return opened
end

-- The binding body (Bindings.xml) calls this global.
_G.AgioItemFinder_Toggle = Guard("binding.toggle", function()
	Finder.Toggle()
end)

-- ---------------------------------------------------------------------------
-- The shortcut: the preference itemFinderShortcut (on by default) and itemFinderKey (CTRL-F by default), set from
-- "Calidad de vida". The binding is set and cleared with SetBinding, out of combat only, and saved with SaveBindings.
-- ---------------------------------------------------------------------------

--- The key the player bound to the finder's action in the game's Key Bindings, or nil. The configuration page reads it at
--- login to adopt it (UI/Config/ConfigGame.lua).
---@return string|nil
function Finder.BoundKey()
	if not _G.GetBindingKey then
		return nil
	end
	return _G.GetBindingKey(BINDING)
end

--- The action another binding of the client holds on a key combination ("TOGGLEFPS" for CTRL-R), or nil when the key is
--- free or only the finder's own action holds it. The configuration page refuses such a key before saving it
--- (UI/Config/ConfigGame.lua); the finder never takes it over (PlanShortcut).
---@param combo string|nil
---@return string|nil
function Finder.KeyHolder(combo)
	if type(combo) ~= "string" or combo == "" or not _G.GetBindingAction then
		return nil
	end
	local action = _G.GetBindingAction(combo)
	if type(action) ~= "string" or action == "" or action == BINDING then
		return nil
	end
	return action
end

--- The preference's key, or the default when it is not set.
---@return string
function Finder.WantedKey()
	local key = Agio.Config and Agio.Config.Get and Agio.Config.Get("itemFinderKey")
	if type(key) == "string" and key ~= "" then
		return key
	end
	return DEFAULT_KEY
end

--- Makes the client's binding match the preference. In combat the change waits for PLAYER_REGEN_ENABLED (a toast says so).
--- A key the player's other action holds is not taken over (a toast says so). Logs every decision.
---@param reason string
---@return boolean applied
function Finder.ApplyShortcut(reason)
	if not (_G.GetBindingKey and _G.SetBinding and _G.GetBindingAction and Agio.Config) then
		return false
	end
	local t0 = Now()
	if _G.InCombatLockdown and _G.InCombatLockdown() then
		state.shortcutPending = true
		Agio.Log("info", LOG, "shortcut.deferred", "Item finder shortcut change waits for the end of combat", { reason = reason })
		if Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T("shortcut_combat"), "info")
		end
		return false
	end
	state.shortcutPending = false
	local enabled = Agio.Config.Get("itemFinderShortcut") == true
	local wanted = Finder.WantedKey()
	local boundKey = _G.GetBindingKey(BINDING)
	local action = _G.GetBindingAction(wanted)
	local ops, why = Finder.PlanShortcut(enabled, wanted, boundKey, action)
	for i = 1, #ops do
		local op = ops[i]
		_G.SetBinding(op.key, op.op == "set" and BINDING or nil)
	end
	if #ops > 0 and _G.SaveBindings and _G.GetCurrentBindingSet then
		_G.SaveBindings(_G.GetCurrentBindingSet())
	end
	if why == "taken" and Agio.Kit and Agio.Kit.Notify then
		Agio.Kit.Notify(T("shortcut_taken"), "warn")
	end
	Agio.Log(why == "taken" and "warn" or "info", LOG, "shortcut.apply", "Item finder shortcut applied", {
		reason = reason,
		outcome = why,
		enabled = enabled,
		ops = #ops,
	}, Now() - t0)
	return true
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	-- The key the player bound in Key Bindings is adopted by the configuration page first (UI/Config/ConfigGame.lua, on
	-- PLAYER_LOGIN); this applies the preference, which then holds that key.
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", Guard("login", function()
		Finder.ApplyShortcut("login")
	end))
	Agio.Events.RegisterWoWEvent("PLAYER_REGEN_DISABLED", Guard("combat.start", function()
		Finder.Hide("combat")
	end))
	Agio.Events.RegisterWoWEvent("PLAYER_REGEN_ENABLED", Guard("combat.end", function()
		if state.shortcutPending then
			Finder.ApplyShortcut("combat_end")
		end
	end))
end

if Agio.Events and Agio.Events.On then
	local configEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
	Agio.Events.On(configEvent, Guard("config.changed", function(key)
		if key == "itemFinderShortcut" or key == "itemFinderKey" then
			Finder.ApplyShortcut("config")
		end
	end))
	local itemEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED"
	Agio.Events.On(itemEvent, Guard("names.loaded", function(id)
		if PoolAddLoaded(id) then
			ScheduleRefresh()
		end
		-- The item under the mouse may have just loaded: its tooltip is read again, with the client's data.
		if tipRow and tipRow._entry and tipRow._entry.id == tonumber(id) and tipRow:IsShown() and tipRow:IsMouseOver() then
			ShowRowTip(tipRow)
		end
	end))
end

if Agio.Inventory and Agio.Inventory.Subscribe then
	Agio.Inventory.Subscribe(Guard("inventory.changed", function()
		if state.frame and state.frame:IsShown() then
			state.breakdownCache, state.charInfo = {}, nil
			ReadOwned()
			ScheduleRefresh()
		end
	end))
end

-- The client's Key Bindings header and name for AGIO_ITEM_FINDER (Bindings.xml: category BINDING_HEADER_AGIO).
if Agio.Strings and Agio.Strings.T then
	_G.BINDING_HEADER_AGIO = T("binding_header")
	_G.BINDING_NAME_AGIO_ITEM_FINDER = T("binding_name")
end

return Finder