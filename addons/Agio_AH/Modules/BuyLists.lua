local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- BuyLists: the shopping lists of the quick buy list ("Listas de compra"), as data (no frames). A list is
-- { id, name, items, groups } and a group is a subgroup of a list with ONE level only: a subgroup holds items, never another
-- group. An item is { id }. A text that matches no item
-- yet is a record { term } with no id: it is kept, never dropped, in the group flagged `unresolved`
-- ("Sin resolver" / "Unresolved") of its list, and RetryUnresolved turns it into an item when the catalogue knows the name.
-- ★ Favoritos / Favorites is a normal list of the store (owner decision D17): fixed id, always first, its label from
-- i18n, never renamed or deleted. Every list has a stable id for the saved active list. The store is
-- Agio.db.shoppingLists (state).
--   BuyLists.GetLists()                      the top-level lists (Favorites first)
--   BuyLists.FavoriteList()                  the fixed Favorites list
--   BuyLists.IsTopLevel(node)                true for a list of the store (Favorites included): the nodes that may hold groups
--   BuyLists.CreateList(name, opts) / CreateGroup(parent, name, opts)   a group goes under a list only ("too_deep" otherwise);
--                                            opts.strict refuses a duplicate name ("duplicate") instead of suffixing it
--   BuyLists.AddItem(container, id) / RemoveItem(container, id) / RemoveRecord(container, record)
--   BuyLists.RemoveItemEverywhere(list, id)  removes the item from the list root and its groups
--   BuyLists.HasItem(container, id) / ListHasItem(list, id)   an item record in a place / anywhere in a list
--   BuyLists.MoveItem(from, to, id)          an item record from one place to another
--   BuyLists.DeleteNode(node)                a list (not Favorites), or a group (its items stay in the list root)
--   BuyLists.RenameNode(node, name)          a list (not Favorites) or a subgroup; refuses a duplicate, never suffixes; clears `names`
--   BuyLists.MoveGroup(list, group, index)   reorders the groups of a list; the unresolved group stays last
--   BuyLists.BuildRows(opts)                 the flat rows of the lists: each list, its subgroups and items, open nodes only
--   BuyLists.ItemIdsOf(rows)                 the item ids of the rows, each once
--   BuyLists.UnresolvedGroup(parent, create) / KeepUnresolved(parent, record) / RetryUnresolved() / LabelOf(node)
--   BuyLists.CountOf(list)                   the items of a list (root and groups), each once
--   BuyLists.NamesFrom(raw)                  { es, en } of a text or a store when both are valid, else nil (issue #102)
--   BuyLists.NameClashes(siblings, name, names, except)   a sibling shows the name in any language
--   BuyLists.FreeNames(siblings, name, names, opts)       the name and its names, suffixed in every form when taken
-- A list or group the Agio delivers holds `names = { es, en }` beside `name` (issue #102): LabelOf shows the entry of the
-- language Agio shows, and `name` when it holds none. A player's own list or group has no `names`.
local BuyLists = {}
Agio.MODULES.BuyLists = BuyLists

--- Current shape of the stored lists: one group level and texts that match no item kept in the unresolved group.
--- Separator of the labels of nested places (a subgroup under its list). Plain ASCII: the game font draws no "▸".
BuyLists.PATH_SEP = " > "
BuyLists.FAVORITES_ID = (Agio.MODULES.ShoppingLists and Agio.MODULES.ShoppingLists.FAVORITES_ID) or "favorites"

--- The longest name of a list or a group, in characters (#252). A longer name saved before stays until it is renamed.
BuyLists.NAME_MAX = 30

local LOG = "ah.lists"
--- The label of the unresolved group in each language. The client language shows it (LabelOf); a text file names the group
--- by either label (IsUnresolvedName).
local UNRESOLVED_LABEL = { es = "Sin resolver", en = "Unresolved" }

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ahlists", {
		unresolved_group = UNRESOLVED_LABEL,
		favorites = { es = "Favoritos", en = "Favorites" },
	})
end

local function Trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Fold(s)
	return Trim(s):lower()
end

--- A text that is safe to show and short enough: no "|" (the client reads it as a colour, a texture or a link), no control
--- characters, trimmed and cut to `max` characters. A character of several bytes is never split.
---@param s any
---@param max number|nil NAME_MAX by default
---@return string
function BuyLists.CleanName(s, max)
	local clean = Trim((tostring(s or ""):gsub("|", ""):gsub("%c", " ")))
	local left = max or BuyLists.NAME_MAX
	for i = 1, #clean do
		local b = clean:byte(i)
		if b < 0x80 or b >= 0xC0 then -- the first byte of a character
			if left == 0 then
				return Trim(clean:sub(1, i - 1))
			end
			left = left - 1
		end
	end
	return clean
end

--- The saved store of the shopping lists (Agio.db): the lists and the version of their shape.
---@class AHShoppingStore
---@field shoppingLists table[]

---@return AHShoppingStore|nil
local function Store()
	if not Agio.db and Agio.Config then
		Agio.Config.Init()
	end
	local db = Agio.db ---@type table
	---@cast db AHShoppingStore
	return db
end

local function ShoppingLists()
	return Agio.MODULES.ShoppingLists
end

--- Item id of a record: the record is { id }. Nil for anything else.
local function IdOf(value)
	local id = tonumber(value)
	if id and id > 0 and id % 1 == 0 then
		return id
	end
	return nil
end

local function FindRecord(container, id)
	for i = 1, #container.items do
		if container.items[i].id == id then
			return container.items[i], i
		end
	end
	return nil, nil
end

--- True for the fixed Favorites name in either language. A list or group may not take it.
---@param name any
---@return boolean
local function IsFavoritesName(name)
	local lists = ShoppingLists()
	if lists and type(lists.IsFavoritesName) == "function" then
		return lists.IsFavoritesName(name)
	end
	local f = Fold(name)
	if f:sub(1, #"★ ") == "★ " then
		f = Trim(f:sub(#"★ " + 1))
	end
	return f == "favoritos" or f == "favorites"
end

--- True for a name the fixed lists hold: Favorites or the unresolved group, in either language.
---@param name any
---@return boolean
local function IsReservedName(name)
	return IsFavoritesName(name) or BuyLists.IsUnresolvedName(name)
end

--- Adds the folded name to a set, when it is not empty.
---@param into table<string, boolean>
---@param name any
local function PutFolded(into, name)
	local f = Fold(name)
	if f ~= "" then
		into[f] = true
	end
end

--- The folded labels a list or group answers to: its plain name and both of its names (issue #102).
---@param node table
---@param into table<string, boolean>
---@return table<string, boolean>
local function LabelsInto(node, into)
	PutFolded(into, node.name)
	if type(node.names) == "table" then
		PutFolded(into, node.names.es)
		PutFolded(into, node.names.en)
	end
	return into
end

--- The text of a name with a suffix, cut so the whole stays within NAME_MAX (#252): the name before the suffix gives up the room.
---@param text string
---@param suffix string "" for none
---@return string
local function WithSuffix(text, suffix)
	if suffix == "" then
		return text
	end
	return BuyLists.CleanName(text, BuyLists.NAME_MAX - #suffix) .. suffix
end

--- True when the node is the fixed Favorites list.
---@param node any
---@return boolean
local function IsFavorites(node)
	return type(node) == "table" and node.id == BuyLists.FAVORITES_ID
end

--- True for the fixed Favorites list (by its fixed id).
---@param node any
---@return boolean
function BuyLists.IsFavorites(node)
	return IsFavorites(node)
end

--- Logs one refused edit with its reason and returns the refusal (false, reason).
---@param evt string
---@param reason string
---@param data table|nil
---@return boolean ok
---@return string reason
local function Refuse(evt, reason, data)
	data = data or {}
	data.outcome = "refused"
	data.reason = reason
	Agio.Log("info", LOG, evt, "Shopping list edit refused", data)
	return false, reason
end

--- Logs one done edit and returns true.
---@param evt string
---@param data table|nil
---@return boolean ok
---@return nil reason
local function Done(evt, data)
	data = data or {}
	data.outcome = "done"
	Agio.Log("info", LOG, evt, "Shopping list edit done", data)
	return true, nil
end

-- ---------------------------------------------------------------------------
-- Store
-- ---------------------------------------------------------------------------

--- A stable id for a new list, free among the current lists.
---@param lists table[]
---@return string
local function NewListId(lists)
	local used = {}
	for i = 1, #lists do
		local id = type(lists[i]) == "table" and lists[i].id or nil
		if type(id) == "string" then
			used[id] = true
		end
	end
	local n = 1
	while used["list-" .. n] do
		n = n + 1
	end
	return "list-" .. n
end

local syncingPresets = false

--- Runs `fn` with the sync of the ready-made lists held: a rewrite of a list must not have its items added back halfway.
---@param fn function
function BuyLists.WithoutPresetSync(fn)
	local was = syncingPresets
	syncingPresets = true
	local ok, err = pcall(fn)
	syncingPresets = was
	if not ok then
		Agio.Log("error", "ah.lists", "lists.rewrite_failed", "A rewrite of a shopping list failed", { error = tostring(err) })
		error(err, 0)
	end
end

--- Normalizes the store and returns its array of lists with the fixed Favorites list first, with an id and with its
--- items and groups tables. Current shape only: no conversion of old keys.
---@return table[]
local function EnsureLists()
	local store = Store()
	if not store then
		return {}
	end
	if not syncingPresets and Agio.PrebuiltLists and type(Agio.PrebuiltLists.Sync) == "function" then
		syncingPresets = true
		Agio.PrebuiltLists.Sync(store)
		syncingPresets = false
	end
	local raw = store.shoppingLists
	if type(raw) ~= "table" then
		raw = {}
		store.shoppingLists = raw
	end
	local lists, favorites, seenId = {}, nil, {}
	for i = 1, #raw do
		local list = raw[i]
		if type(list) == "table" then
			list.items = type(list.items) == "table" and list.items or {}
			list.groups = type(list.groups) == "table" and list.groups or {}
			if IsFavorites(list) then
				if not favorites then
					favorites = list
					list.name = nil
				else
					-- A second list with the fixed Favorites id is not kept: the first one is the Favorites list.
					Agio.Log("warn", LOG, "list.favorites_duplicate", "A second Favorites list was dropped from the store", {
						items = #list.items, groups = #list.groups,
					})
				end
			else
				local id = type(list.id) == "string" and list.id or nil
				if not id or seenId[id] then
					local taken = {}
					for k = 1, #lists do
						taken[#taken + 1] = lists[k]
					end
					if favorites then
						taken[#taken + 1] = favorites
					end
					id = NewListId(taken)
					Agio.Log("warn", LOG, "list.id_repaired", "A shopping list had no id or a repeated one: it got a new id", {
						id = id,
					})
					list.id = id
				end
				seenId[id] = true
				lists[#lists + 1] = list
			end
		end
	end
	if not favorites then
		favorites = { id = BuyLists.FAVORITES_ID, items = {}, groups = {} }
	end
	table.insert(lists, 1, favorites)
	-- The store keeps its own table: the normalised order is written back into it, so the saved reference never changes
	-- (a window or the QA run that holds the store sees the same lists).
	for i = 1, #lists do
		raw[i] = lists[i]
	end
	for i = #raw, #lists + 1, -1 do
		raw[i] = nil
	end
	return raw
end

--- The top-level list that holds a place: the place itself for a list, its list for a subgroup. Nil when the place is not in
--- the store.
---@param place table
---@return table|nil list
local function OwningListOf(place)
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if lists[i] == place then
			return lists[i]
		end
		for j = 1, #lists[i].groups do
			if lists[i].groups[j] == place then
				return lists[i]
			end
		end
	end
	return nil
end

--- The list that holds a place, read from the stored lists as they are: no sync, so it is safe halfway through a change.
---@param place table
---@return table|nil list
local function StoredOwnerOf(place)
	local store = Store()
	local lists = store and store.shoppingLists or {}
	for i = 1, #lists do
		if lists[i] == place then
			return lists[i]
		end
		local groups = type(lists[i]) == "table" and lists[i].groups or {}
		for j = 1, #groups do
			if groups[j] == place then
				return lists[i]
			end
		end
	end
	return nil
end

--- Keeps the record of removed items of a ready-made list after one item entered or left it (PrebuiltLists.NoteItems).
---@param list table|nil the owning list
---@param id number
local function NoteItem(list, id)
	if Agio.PrebuiltLists and type(Agio.PrebuiltLists.NoteItems) == "function" then
		Agio.PrebuiltLists.NoteItems(Store(), list, { id })
	end
end

--- Adds a subgroup to a list so that the unresolved group stays the last one: the new group goes before it.
---@param parent table a list
---@param group table
local function AppendGroup(parent, group)
	local at = #parent.groups + 1
	for i = 1, #parent.groups do
		if parent.groups[i].unresolved == true then
			at = i
			break
		end
	end
	table.insert(parent.groups, at, group)
end

--- The unresolved group of a list: the subgroup flagged `unresolved`. Created when `create` is true.
---@param parent table a list
---@param create boolean|nil
---@return table|nil group
---@overload fun(parent: table, create: true): table
function BuyLists.UnresolvedGroup(parent, create)
	for i = 1, #parent.groups do
		if parent.groups[i].unresolved == true then
			return parent.groups[i]
		end
	end
	if not create then
		return nil
	end
	local label = Agio.Strings.T("ahlists", "unresolved_group")
	local name = BuyLists.FreeNames(parent.groups, label, nil, { allowFixed = true })
	local group = { name = name, items = {}, groups = {}, unresolved = true }
	AppendGroup(parent, group)
	return group
end

--- True for a group named as the unresolved group in either language (a text file names it so).
---@param name any
---@return boolean
function BuyLists.IsUnresolvedName(name)
	local f = Fold(name)
	return f == Fold(UNRESOLVED_LABEL.es) or f == Fold(UNRESOLVED_LABEL.en)
end

--- The fixed Favorites name check, shared with the transfer and the UI.
---@param name any
---@return boolean
function BuyLists.IsFavoritesName(name)
	return IsFavoritesName(name)
end

--- The text a list or a group shows: Favorites shows its translated label, an unresolved group its label in the client
--- language, a list or group with `names` the entry of the language Agio shows (Agio.Strings.Lang: its own setting, the
--- client's when it is on automatic), and every other one the name the player gave it.
---@param node table
---@return string
function BuyLists.LabelOf(node)
	if type(node) ~= "table" then
		return ""
	end
	if node.unresolved == true and Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("ahlists", "unresolved_group")
	end
	if IsFavorites(node) then
		if ShoppingLists() and type(ShoppingLists().FavoritesLabel) == "function" then
			return ShoppingLists().FavoritesLabel()
		end
		return "Favorites"
	end
	if type(node.names) == "table" and Agio.Strings and Agio.Strings.Pick then
		local text = Agio.Strings.Pick(node.names)
		if type(text) == "string" and text ~= "" then
			return text
		end
	end
	return tostring(node.name or "")
end

--- The `names` of a list or a group from a text or a store (issue #102): { es, en } when both are non-empty texts, cleaned
--- as a name is (NAME_MAX), and neither is a reserved name. Anything else is nil: a names pair is never an error.
---@param raw any
---@return table|nil names
function BuyLists.NamesFrom(raw)
	if type(raw) ~= "table" then
		return nil
	end
	local es = type(raw.es) == "string" and BuyLists.CleanName(raw.es) or ""
	local en = type(raw.en) == "string" and BuyLists.CleanName(raw.en) or ""
	if es == "" or en == "" or IsReservedName(es) or IsReservedName(en) then
		return nil
	end
	return { es = es, en = en }
end

--- True when a sibling (other than `except`) shows the name, or one of the names, in either language: a list or group with
--- that label would not be told apart from it.
---@param siblings table[]
---@param name string
---@param names table|nil { es, en }
---@param except table|nil the node itself, which may keep its own label
---@return boolean
function BuyLists.NameClashes(siblings, name, names, except)
	local held = {}
	for i = 1, #siblings do
		if siblings[i] ~= except then
			LabelsInto(siblings[i], held)
		end
	end
	local forms = { Fold(name) }
	if names then
		forms[#forms + 1] = Fold(names.es)
		forms[#forms + 1] = Fold(names.en)
	end
	for i = 1, #forms do
		if forms[i] ~= "" and held[forms[i]] then
			return true
		end
	end
	return false
end

--- The name a new list or group takes among `siblings` (issue #102): `name` with its names when no form of it clashes, else
--- the first try of `name` + suffix that is free, with the same suffix in every form. A fixed name (Favorites, the unresolved
--- group) counts as taken unless `opts.allowFixed`. The default suffix is " 2", " 3"...
---@param siblings table[]
---@param name string a clean name
---@param names table|nil a clean { es, en }
---@param opts table|nil { suffix = fun(n: number): string, except = node, allowFixed = boolean }
---@return string name
---@return table|nil names
function BuyLists.FreeNames(siblings, name, names, opts)
	opts = type(opts) == "table" and opts or {}
	local suffixOf = opts.suffix or function(n)
		return " " .. n
	end
	local n = 1
	while true do
		local suffix = n == 1 and "" or suffixOf(n)
		local candidate = WithSuffix(name, suffix)
		local candidateNames = nil
		if names then
			candidateNames = { es = WithSuffix(names.es, suffix), en = WithSuffix(names.en, suffix) }
		end
		local fixed = not opts.allowFixed and (IsReservedName(candidate)
			or (candidateNames ~= nil and (IsReservedName(candidateNames.es) or IsReservedName(candidateNames.en))))
		if not fixed and not BuyLists.NameClashes(siblings, candidate, candidateNames, opts.except) then
			return candidate, candidateNames
		end
		n = n + 1
	end
end

--- A text that matches no item yet, as a record: { term }. It has no id; the player sees the text and fixes it.
---@param term string
---@return table
function BuyLists.TermRecord(term)
	return { term = Trim(term) }
end

--- True when the unresolved group already holds the record: the same text, or the same item id.
local function HoldsRecord(group, record)
	for i = 1, #group.items do
		local have = group.items[i]
		if record.term then
			if have.term and Fold(have.term) == Fold(record.term) then
				return true
			end
		elseif record.id and have.id == record.id then
			return true
		end
	end
	return false
end

--- Keeps a text or an item that could not be placed in the unresolved group of its list (the parent's list when the parent is
--- a subgroup): nothing is dropped. A text the group holds already is not added twice (an import of the same text adds nothing).
---@param parent table the list
---@param record table a term record ({ term }) or an item record ({ id })
---@return boolean added
function BuyLists.KeepUnresolved(parent, record)
	-- The owning list keeps it: a subgroup never gets an unresolved group of its own (the one-level rule).
	local owner = OwningListOf(parent)
	if not owner then
		Agio.Log("warn", LOG, "unresolved.refused", "A text or item could not be kept: its place is not in the store", {})
		return false
	end
	local group = BuyLists.UnresolvedGroup(owner, true)
	if HoldsRecord(group, record) then
		return false
	end
	group.items[#group.items + 1] = record
	Agio.Log("info", LOG, "unresolved.kept", "A text or item that matched no place is kept in the unresolved group", {
		hasId = record.id ~= nil,
	})
	return true
end

--- Turns the unresolved texts that the catalogue knows now into items. Each one moves to its list root. A text whose item is
--- already there is simply dropped from the unresolved group. Does nothing while the name index is not ready.
---@return integer resolved
function BuyLists.RetryUnresolved()
	local Catalog = Agio.ItemCatalog
	if not (Catalog and Catalog.IsIndexReady and Catalog.IsIndexReady() and Catalog.FindByName) then
		return 0
	end
	local resolved = 0
	local function AddResolved(parent, id)
		if FindRecord(parent, id) then
			return true
		end
		return BuyLists.AddItem(parent, id)
	end
	local function Retry(parent)
		local group = BuyLists.UnresolvedGroup(parent, false)
		if not group then
			return
		end
		for i = #group.items, 1, -1 do
			local rec = group.items[i]
			local id = rec.term and Catalog.FindByName(rec.term) or nil
			if id and AddResolved(parent, id) then
				table.remove(group.items, i)
				resolved = resolved + 1
			end
		end
	end
	local store = Store()
	local lists = store and store.shoppingLists or {}
	for i = 1, #lists do
		local list = lists[i]
		if type(list) == "table" and type(list.groups) == "table" then
			Retry(list)
		end
	end
	if resolved > 0 then
		Agio.Log("info", LOG, "unresolved.resolved", "Unresolved texts resolved to items", { resolved = resolved })
	end
	return resolved
end

--- The top-level lists, in order (Favorites first), and resolves the unresolved texts the catalogue knows by now.
---@return table[]
function BuyLists.GetLists()
	local lists = EnsureLists()
	BuyLists.RetryUnresolved()
	return lists
end

--- The fixed Favorites list of the store.
---@return table|nil
function BuyLists.FavoriteList()
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if IsFavorites(lists[i]) then
			return lists[i]
		end
	end
	return lists[1]
end

--- The fixed Favorites list for a read only (the ribbon, the Buy and Sell marks). Without a store yet it is an empty stand-in
--- that is never saved: a read creates nothing. The first real change (FavoriteList) creates the store.
---@return table
function BuyLists.FavoriteListForRead()
	local store = Store()
	if not store or type(store.shoppingLists) ~= "table" then
		return { id = BuyLists.FAVORITES_ID, items = {}, groups = {} }
	end
	return BuyLists.FavoriteList() or { id = BuyLists.FAVORITES_ID, items = {}, groups = {} }
end

--- A top-level list by its stable id, nil when no list has it.
---@param id string|nil
---@return table|nil
function BuyLists.GetListById(id)
	if type(id) ~= "string" then
		return nil
	end
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if lists[i].id == id then
			return lists[i]
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- The top-level container of a node
-- ---------------------------------------------------------------------------

--- True for a node that may hold groups: a list of the store (Favorites included).
---@param node table
---@return boolean
function BuyLists.IsTopLevel(node)
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if lists[i] == node then
			return true
		end
	end
	return false
end

-- ---------------------------------------------------------------------------
-- Lists and groups
-- ---------------------------------------------------------------------------

--- Creates a top-level list. By default the name is made unique among the lists ("Telas" becomes "Telas 2"). With
--- `opts.strict` a name that a list already holds is refused ("duplicate") instead: the player decides. The fixed
--- Favorites name is refused in both languages, strict or not. `opts.names` (issue #102) gives the list its names in both
--- languages, when they are valid (NamesFrom); a player's list is created without them.
---@param name string
---@param opts table|nil { strict = true, names = { es, en } }
---@return table|nil list
---@return string|nil reason "empty_name" or "duplicate"
function BuyLists.CreateList(name, opts)
	local clean = BuyLists.CleanName(name)
	if clean == "" then
		Refuse("list.refused", "empty_name")
		return nil, "empty_name"
	end
	local lists = BuyLists.GetLists()
	local strict = type(opts) == "table" and opts.strict == true
	local names = type(opts) == "table" and BuyLists.NamesFrom(opts.names) or nil
	if IsReservedName(clean) then
		Refuse("list.refused", "duplicate")
		return nil, "duplicate"
	end
	if strict then
		if BuyLists.NameClashes(lists, clean, names) then
			Refuse("list.refused", "duplicate")
			return nil, "duplicate"
		end
	else
		clean, names = BuyLists.FreeNames(lists, clean, names)
	end
	local list = { id = NewListId(lists), name = clean, names = names, items = {}, groups = {} }
	lists[#lists + 1] = list
	Agio.Log("info", LOG, "list.created", "Shopping list created", { items = 0 })
	return list, nil
end

--- Creates a subgroup of a list. By default the name is made unique among the siblings. With `opts.strict` a sibling with
--- the same name is refused ("duplicate") instead. A subgroup holds no group: a parent that is a subgroup is refused
--- ("too_deep"). The fixed Favorites name and the unresolved group's name are refused in both languages ("duplicate").
---@param parent table list
---@param name string
---@param opts table|nil { strict = true, names = { es, en } }
---@return table|nil group
---@return string|nil reason "empty_name", "too_deep" or "duplicate"
function BuyLists.CreateGroup(parent, name, opts)
	local clean = BuyLists.CleanName(name)
	if clean == "" then
		Refuse("group.refused", "empty_name")
		return nil, "empty_name"
	end
	if not BuyLists.IsTopLevel(parent) then
		Refuse("group.refused", "too_deep")
		return nil, "too_deep"
	end
	local strict = type(opts) == "table" and opts.strict == true
	local names = type(opts) == "table" and BuyLists.NamesFrom(opts.names) or nil
	if IsReservedName(clean) then
		Refuse("group.refused", "duplicate")
		return nil, "duplicate"
	end
	if strict then
		if BuyLists.NameClashes(parent.groups, clean, names) then
			Refuse("group.refused", "duplicate")
			return nil, "duplicate"
		end
	else
		clean, names = BuyLists.FreeNames(parent.groups, clean, names)
	end
	local group = { name = clean, names = names, items = {}, groups = {} }
	AppendGroup(parent, group)
	Agio.Log("info", LOG, "group.created", "Shopping group created", {})
	return group, nil
end

-- ---------------------------------------------------------------------------
-- Deleting
-- ---------------------------------------------------------------------------

--- The sibling array and index of a list or group, and its parent container (nil for a top-level list). Nil when the node
--- is not in the store.
---@return table|nil siblings
---@return number|nil index
---@return table|nil parent
local function Locate(node)
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if lists[i] == node then
			return lists, i, nil
		end
	end
	local function Walk(container)
		for i = 1, #container.groups do
			if container.groups[i] == node then
				return container.groups, i, container
			end
			local s, idx, parent = Walk(container.groups[i])
			if s then
				return s, idx, parent
			end
		end
		return nil
	end
	for i = 1, #lists do
		local s, idx, parent = Walk(lists[i])
		if s then
			return s, idx, parent
		end
	end
	return nil
end

--- Deletes a list (with its groups and items) or a group. The items of a deleted group stay in their list: they move to
--- the list root, each once, for every list. Favorites cannot be deleted and the unresolved group is fixed.
---@param node table
---@return boolean ok
---@return string|nil reason "fixed" or "not_found"
function BuyLists.DeleteNode(node)
	if IsFavorites(node) then
		return false, "fixed"
	end
	local siblings, index, parent = Locate(node)
	if not siblings then
		return false, "not_found"
	end
	if node.unresolved == true then
		return false, "fixed"
	end
	local itemCount = #node.items
	local moved = {}
	if parent then
		local function Collect(container)
			for i = 1, #container.items do
				moved[#moved + 1] = container.items[i]
			end
			for i = 1, #container.groups do
				Collect(container.groups[i])
			end
		end
		Collect(node)
	end
	table.remove(siblings, index)
	if not parent and Agio.PrebuiltLists and type(Agio.PrebuiltLists.KeyFromListId) == "function" then
		local presetKey = Agio.PrebuiltLists.KeyFromListId(node.id)
		if presetKey then
			Agio.PrebuiltLists.RecordDeletedPreset(Store(), presetKey)
		end
	end
	if parent then
		for i = 1, #moved do
			local rec = moved[i]
			local duplicate = false
			if rec.id then
				duplicate = FindRecord(parent, rec.id) ~= nil
			elseif rec.term then
				for j = 1, #parent.items do
					local have = parent.items[j]
					if have.term and Fold(have.term) == Fold(rec.term) then
						duplicate = true
						break
					end
				end
			end
			if not duplicate then
				parent.items[#parent.items + 1] = rec
			end
		end
	end
	Agio.Log("info", LOG, "node.deleted", "Shopping list or group deleted", { items = itemCount })
	return true, nil
end

-- ---------------------------------------------------------------------------
-- Rename and reorder
-- ---------------------------------------------------------------------------

--- Renames a top-level list or a group of a list. The name is trimmed and is never suffixed: a name a sibling holds is
--- refused. Refusals: "fixed" for Favorites and for the unresolved group, "not_found" when the node is not in the store,
--- "empty_name", and "duplicate" when a sibling has the same folded name or when a list or group takes the fixed Favorites
--- name or the unresolved group's name in either language. Renaming to its own name, in another case too, is done.
---@param node table a list, or a group of a list
---@param name string
---@return boolean ok
---@return string|nil reason "fixed", "not_found", "empty_name" or "duplicate"
function BuyLists.RenameNode(node, name)
	local evt = "node.rename_refused"
	if type(node) ~= "table" then
		return Refuse(evt, "not_found")
	end
	if IsFavorites(node) then
		return Refuse(evt, "fixed")
	end
	local siblings = Locate(node)
	if not siblings then
		return Refuse(evt, "not_found")
	end
	if node.unresolved == true then
		return Refuse(evt, "fixed")
	end
	local clean = BuyLists.CleanName(name)
	if clean == "" then
		return Refuse(evt, "empty_name")
	end
	if IsReservedName(clean) then
		return Refuse(evt, "duplicate")
	end
	local isList = BuyLists.IsTopLevel(node)
	if BuyLists.NameClashes(siblings, clean, nil, node) then
		return Refuse(evt, "duplicate")
	end
	-- The new name is the player's own: the names the Agio delivered (issue #102) go with the old one.
	node.name = clean
	node.names = nil
	return Done("node.renamed", { kind = isList and "list" or "group" })
end

--- Moves a group to position `index` of the groups of a top-level list (Favorites included), clamped to 1..#groups.
--- The unresolved group always stays last: a move never puts a group after it, and it is moved to the end if it is not
--- there. The unresolved group itself cannot move ("fixed"). Refusals: "invalid" for bad arguments, "not_found" when the
--- list is not in the store or the group is not one of its groups.
---@param list table a top-level list
---@param group table a group of that list
---@param index number the position the group ends at
---@return boolean ok
---@return string|nil reason "invalid", "not_found" or "fixed"
function BuyLists.MoveGroup(list, group, index)
	local evt = "group.move_refused"
	local target = tonumber(index)
	if type(list) ~= "table" or type(list.groups) ~= "table" or type(group) ~= "table" or not target then
		return Refuse(evt, "invalid")
	end
	if not BuyLists.IsTopLevel(list) then
		return Refuse(evt, "not_found")
	end
	local groups = list.groups
	local from = nil
	for i = 1, #groups do
		if groups[i] == group then
			from = i
			break
		end
	end
	if not from then
		return Refuse(evt, "not_found")
	end
	if group.unresolved == true then
		return Refuse(evt, "fixed")
	end
	-- The other groups keep their order; the unresolved group, wherever it sits, goes after them.
	local rest, unresolved = {}, nil
	for i = 1, #groups do
		local g = groups[i]
		if g ~= group then
			if g.unresolved == true then
				unresolved = g
			else
				rest[#rest + 1] = g
			end
		end
	end
	local position = math.floor(target)
	if position < 1 then
		position = 1
	elseif position > #rest + 1 then
		position = #rest + 1
	end
	table.insert(rest, position, group)
	if unresolved then
		rest[#rest + 1] = unresolved
	end
	for i = 1, #rest do
		groups[i] = rest[i]
	end
	return Done("group.moved", { from = from, to = position })
end

-- ---------------------------------------------------------------------------
-- Items
-- ---------------------------------------------------------------------------

--- Adds an item to a list, a subgroup or the Favorites list. No duplicates inside one place.
---@param container table
---@param id number
---@return boolean ok
---@return string|nil reason "invalid" or "duplicate"
function BuyLists.AddItem(container, id)
	local itemId = IdOf(id)
	if not itemId then
		return false, "invalid"
	end
	if FindRecord(container, itemId) then
		return false, "duplicate"
	end
	local rec = { id = itemId }
	container.items[#container.items + 1] = rec
	NoteItem(StoredOwnerOf(container), itemId)
	Agio.Log("info", LOG, "item.added", "Item added to a shopping list", { id = itemId })
	return true, nil
end

--- Removes an item from one place (a list, a subgroup or the unresolved group). The item stays in the other places.
---@param container table
---@param id number
---@return boolean ok
---@return string|nil reason "invalid" or "not_found"
function BuyLists.RemoveItem(container, id)
	local itemId = IdOf(id)
	if not itemId then
		return false, "invalid"
	end
	local _, index = FindRecord(container, itemId)
	if not index then
		return false, "not_found"
	end
	table.remove(container.items, index)
	NoteItem(StoredOwnerOf(container), itemId)
	Agio.Log("info", LOG, "item.removed", "Item removed from a shopping list", { id = itemId })
	return true, nil
end

--- Removes an item from the root and every group of one list. Returns how many records were removed.
---@param list table
---@param id number
---@return integer removed
function BuyLists.RemoveItemEverywhere(list, id)
	local itemId = IdOf(id)
	if not itemId or type(list) ~= "table" then
		return 0
	end
	local removed = 0
	local function Remove(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return
		end
		for i = #container.items, 1, -1 do
			if container.items[i].id == itemId then
				table.remove(container.items, i)
				removed = removed + 1
			end
		end
	end
	Remove(list)
	if type(list.groups) == "table" then
		for i = 1, #list.groups do
			Remove(list.groups[i])
		end
	end
	if removed > 0 then
		NoteItem(list, itemId)
		Agio.Log("info", LOG, "item.removed", "Item removed from a shopping list", { id = itemId, removed = removed })
	end
	return removed
end

--- Sets or clears the price alert (`alertCopper`) on an item record across a list (its root and groups).
--- Passing nil or 0 clears the alert. Returns true when at least one record matched.
---@param list table
---@param id number
---@param copper number|nil positive integer copper, or nil/0 to clear
---@return boolean ok
---@return string|nil reason "invalid" or "not_found"
function BuyLists.SetItemAlert(list, id, copper)
	local itemId = IdOf(id)
	if type(list) ~= "table" or not itemId then
		return Refuse("alert.refused", "invalid", { id = itemId })
	end
	local value = nil
	if copper ~= nil and copper ~= 0 then
		local n = tonumber(copper)
		if not n or n <= 0 or n % 1 ~= 0 then
			return Refuse("alert.refused", "invalid", { id = itemId })
		end
		value = n
	end
	local updated = 0
	local function Apply(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return
		end
		for i = 1, #container.items do
			local rec = container.items[i]
			if rec.id == itemId then
				rec.alertCopper = value
				updated = updated + 1
			end
		end
	end
	Apply(list)
	if type(list.groups) == "table" then
		for i = 1, #list.groups do
			Apply(list.groups[i])
		end
	end
	if updated == 0 then
		return Refuse("alert.refused", "not_found", { id = itemId })
	end
	if Agio.MODULES.BuyAlerts and type(Agio.MODULES.BuyAlerts.Refresh) == "function" then
		Agio.MODULES.BuyAlerts.Refresh()
	end
	if value then
		return Done("alert.set", { id = itemId, alertCopper = value, updated = updated })
	end
	return Done("alert.cleared", { id = itemId, updated = updated })
end

--- Reads the saved price alert (`alertCopper`) for an item anywhere in a list (its root or groups).
---@param list table
---@param id number
---@return number|nil copper
function BuyLists.GetItemAlert(list, id)
	local itemId = IdOf(id)
	if type(list) ~= "table" or not itemId then
		return nil
	end
	local function Find(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return nil
		end
		for i = 1, #container.items do
			local rec = container.items[i]
			if rec.id == itemId and type(rec.alertCopper) == "number" and rec.alertCopper > 0 then
				return rec.alertCopper
			end
		end
		return nil
	end
	local found = Find(list)
	if found then
		return found
	end
	if type(list.groups) == "table" then
		for i = 1, #list.groups do
			found = Find(list.groups[i])
			if found then
				return found
			end
		end
	end
	return nil
end

--- The price alerts of a list (its root and groups) by item id, for an edit that rebuilds the records (RestoreAlerts).
---@param list table
---@return table<number, number> alerts
function BuyLists.AlertsOf(list)
	local out = {}
	local function Read(container)
		for i = 1, #container.items do
			local rec = container.items[i]
			if rec.id and rec.alertCopper then
				out[rec.id] = rec.alertCopper
			end
		end
		for i = 1, #(container.groups or {}) do
			Read(container.groups[i])
		end
	end
	Read(list)
	return out
end

--- Puts the alerts of AlertsOf back on the records of the items the list still holds.
---@param list table
---@param alerts table<number, number>
---@return integer restored
function BuyLists.RestoreAlerts(list, alerts)
	local restored = 0
	local function Write(container)
		for i = 1, #container.items do
			local rec = container.items[i]
			if rec.id and alerts[rec.id] then
				rec.alertCopper = alerts[rec.id]
				restored = restored + 1
			end
		end
		for i = 1, #(container.groups or {}) do
			Write(container.groups[i])
		end
	end
	Write(list)
	return restored
end

--- Removes one record from a place by identity: an unresolved text has no item id to look it up by. Returns true when the
--- record was there.
---@param container table
---@param record table
---@return boolean ok
function BuyLists.RemoveRecord(container, record)
	for i = 1, #container.items do
		if container.items[i] == record then
			table.remove(container.items, i)
			if record.id then
				NoteItem(StoredOwnerOf(container), record.id)
			end
			Agio.Log("info", LOG, "item.removed", "Unresolved text removed from a shopping list", {})
			return true
		end
	end
	return false
end

--- True when the place holds an item record with this id (a text record has no id and never matches).
---@param container table
---@param id number
---@return boolean
function BuyLists.HasItem(container, id)
	local itemId = IdOf(id)
	if type(container) ~= "table" or type(container.items) ~= "table" or not itemId then
		return false
	end
	return FindRecord(container, itemId) ~= nil
end

--- True when the list holds the item anywhere: its root or one of its groups.
---@param list table
---@param id number
---@return boolean
function BuyLists.ListHasItem(list, id)
	if type(list) ~= "table" then
		return false
	end
	if BuyLists.HasItem(list, id) then
		return true
	end
	if type(list.groups) == "table" then
		for i = 1, #list.groups do
			if BuyLists.HasItem(list.groups[i], id) then
				return true
			end
		end
	end
	return false
end

--- True when `node` is a list of the store or a group of one: the places an item moves between (Favorites included).
---@param node table
---@return boolean
local function IsListStoreNode(node)
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		if lists[i] == node then
			return true
		end
		for j = 1, #lists[i].groups do
			if lists[i].groups[j] == node then
				return true
			end
		end
	end
	return false
end

--- Moves an item record from one place to another, the same record. Both places must be a list or a group of a list.
--- Refusals: "invalid" for bad arguments, "same" when `from` and `to` are the same place, "not_found" when a place is not in the store or the item is not in `from`, and "duplicate" when
--- `to` already holds the item (nothing changes then).
---@param from table
---@param to table
---@param id number
---@return boolean ok
---@return string|nil reason "invalid", "same", "not_found" or "duplicate"
function BuyLists.MoveItem(from, to, id)
	local evt = "item.move_refused"
	local itemId = IdOf(id)
	if type(from) ~= "table" or type(to) ~= "table" or type(from.items) ~= "table" or type(to.items) ~= "table" or not itemId then
		return Refuse(evt, "invalid")
	end
	if from == to then
		return Refuse(evt, "same", { id = itemId })
	end
	if not (IsListStoreNode(from) and IsListStoreNode(to)) then
		return Refuse(evt, "not_found", { id = itemId })
	end
	local rec, index = FindRecord(from, itemId)
	if not rec then
		return Refuse(evt, "not_found", { id = itemId })
	end
	if FindRecord(to, itemId) then
		return Refuse(evt, "duplicate", { id = itemId })
	end
	table.remove(from.items, index)
	to.items[#to.items + 1] = rec
	NoteItem(StoredOwnerOf(from), itemId)
	NoteItem(StoredOwnerOf(to), itemId)
	return Done("item.moved", { id = itemId })
end

-- ---------------------------------------------------------------------------
-- The rows of the quick buy list
-- ---------------------------------------------------------------------------

--- Every item of a list (its own and those of its subgroups), each one once: an item in the root and in a group counts once.
--- A text that matches no item counts once per text.
---@param list table
---@return integer
function BuyLists.CountOf(list)
	local seen, n = {}, 0
	local function Add(container)
		for i = 1, #container.items do
			local rec = container.items[i]
			local key = rec.id and ("id:" .. tostring(rec.id)) or ("term:" .. Fold(rec.term))
			if not seen[key] then
				seen[key] = true
				n = n + 1
			end
		end
	end
	Add(list)
	for i = 1, #list.groups do
		Add(list.groups[i])
	end
	return n
end

--- The flat rows of the lists, in order, only the visible ones: a list's subgroups and items are rows only while the list is
--- open, and a subgroup's items only while the subgroup is open. Items keep their stored (manual) order; the view sorts
--- them with ItemListSort. Each row: { kind = "list"|"group"|"item", depth, node, count, open } for a list or a group;
--- { kind = "item", depth, id, record, container, name } for an item, where `container` is the place it sits in (its list or
--- subgroup).
---@param opts table { nameOf = fun(id): string|nil, isOpen = fun(node, kind): boolean, isListed = fun(id): boolean|nil }
--- isListed (optional) keeps an item out of the rows while it returns false (the browse mode lists only the named items).
---@return table[] rows
function BuyLists.BuildRows(opts)
	opts = type(opts) == "table" and opts or {}
	local nameOf = opts.nameOf or function(_id) return nil end
	local isOpen = opts.isOpen or function(_node, _kind) return false end
	local isListed = opts.isListed
	local rows = {}
	local function EmitItems(node, depth)
		for i = 1, #node.items do
			local rec = node.items[i]
			if not rec.id then
				-- A text that matches no item: shown as text, with no price and no Comprar.
				rows[#rows + 1] = { kind = "term", depth = depth, record = rec, container = node, name = rec.term }
			elseif not isListed or isListed(rec.id) then
				rows[#rows + 1] = {
					kind = "item", depth = depth, id = rec.id, record = rec, container = node, name = nameOf(rec.id),
				}
			end
		end
	end
	local lists = BuyLists.GetLists()
	for i = 1, #lists do
		local list = lists[i]
		local open = isOpen(list, "list") == true
		rows[#rows + 1] = { kind = "list", depth = 0, node = list, count = BuyLists.CountOf(list), open = open }
		if open then
			for j = 1, #list.groups do
				local group = list.groups[j]
				local groupOpen = isOpen(group, "group") == true
				rows[#rows + 1] = { kind = "group", depth = 1, node = group, count = #group.items, open = groupOpen }
				if groupOpen then
					EmitItems(group, 2)
				end
			end
			EmitItems(list, 1)
		end
	end
	return rows
end

--- The rows in the order of a sort (ItemListSort's state) inside each list or subgroup: the items of one container, or
--- the search matches, are one run that is sorted; the list, group and other rows keep their place. Items with no value
--- go last. Without a direction the order is kept. No frames: the view gives `valueOf(row)` (copper, percent, or with
--- `textual` a text such as the folded name). A section title or another row breaks a run, so a sort never crosses one.
---@param rows table[]
---@param state table|nil ItemListSort state
---@param valueOf fun(row: table): number|string|nil
---@param textual boolean|nil true when valueOf gives texts (ItemListSort.SortText)
---@return table[]
function BuyLists.SortRows(rows, state, valueOf, textual)
	local ItemListSort = Agio.MODULES.ItemListSort
	local out = {}
	if type(rows) ~= "table" then
		return out
	end
	if not (type(state) == "table" and state.dir) then
		for i = 1, #rows do
			out[i] = rows[i]
		end
		return out
	end
	local i = 1
	while i <= #rows do
		local r = rows[i]
		if r.kind == "item" or r.kind == "hit" then
			local run = {}
			local j = i
			while j <= #rows and rows[j].kind == r.kind and rows[j].container == r.container do
				run[#run + 1] = rows[j]
				j = j + 1
			end
			local sorted = textual and ItemListSort.SortText(run, state, valueOf) or ItemListSort.Sort(run, state, valueOf)
			for k = 1, #sorted do
				out[#out + 1] = sorted[k]
			end
			i = j
		else
			out[#out + 1] = r
			i = i + 1
		end
	end
	return out
end

--- The ids of every item row of a set of rows, each once, in order.
---@param rows table[]
---@return number[] ids
function BuyLists.ItemIdsOf(rows)
	local out, seen = {}, {}
	for i = 1, #rows do
		local r = rows[i]
		if r.kind == "item" and not seen[r.id] then
			seen[r.id] = true
			out[#out + 1] = r.id
		end
	end
	return out
end

return BuyLists
