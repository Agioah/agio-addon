local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

-- BuyListsTransfer: the JSON exchange of the Buy tab's lists, format `agio-lists` version 1 (no frames):
--   { "format": "agio-lists", "version": 1,
--     "lists": [ { "name": "Telas", "items": [ { "id": 14047 } ],
--                  "groups": [ { "name": "Lino", "items": [ { "name": "Rollo de lino" } ], "groups": [] } ] } ] }
-- An item has `id` or `name` (`id` wins); `groups` nest. Any other field of an item (an older `want` or `maxPrice`) is ignored.
-- A name that matches no item is kept in the group "Sin resolver" / "Unresolved" of its list, as text, never dropped.
-- ★ Favoritos / Favorites is the fixed list of the store (D17): it is exported under its translated label and its name is
-- ignored on an edit. Importing as new adds every list with a unique name, a repeated name taking " (2)", " (3)"...
--   Transfer.Export(nameOf, node) -> text | nil, reason
--   Transfer.Plan(text, resolveName) -> plan | nil, reason   (reason is a key: "invalid_json", "not_agio_lists", ...)
--   Transfer.Apply(plan, label, opts) -> { lists, groups, items, unresolved, failed, created }   import as new lists
--   Transfer.ShownLabels(node) -> { [node] = label }   the labels a list and its groups show now (the export writes them)
--   Transfer.SummarizeEdit(plan, target) -> { added, removed, unresolved }   what an edit changes
--   Transfer.CheckEdit(plan, target, labels) -> ok, reason
--   Transfer.ConfirmEdit(plan) -> plan   the player confirmed the summary: ApplyEdit runs only on a confirmed plan
--   Transfer.ApplyEdit(plan, target, opts) -> result | nil, reason   replaces thelist, keeping a snapshot for undo
-- Names (issue #102): a list or group may carry "names":{"es","en"} beside "name" (NamesFrom: valid pairs only, anything else is
-- ignored). Export never writes them. An edit keeps the stored names of a list or group whose text name equals the label shown
-- when the dialog opened (`labels`), and clears them when the name changed.
--   Transfer.Capture(label, active) / Commit(snapshot)   the undo snapshot is taken before an edit and kept only when it succeeded
--   Transfer.Record(label, active) / ClearUndo() / CanUndo() / UndoLabel() / Undo()   session undo stack (30 steps)
local Transfer = {}
Agio.MODULES.BuyListsTransfer = Transfer

Transfer.FORMAT = "agio-lists"
Transfer.VERSION = 1
Transfer.UNDO_LIMIT = 30
--- The limits of a pasted document (#252): its bytes, and the lists, groups and items it may hold in all.
Transfer.MAX = { bytes = 1000000, lists = 100, groups = 1000, items = 10000 }
--- The highest item id a document may carry, and the longest text of an item that matches none.
local MAX_ID, TERM_MAX = 2147483647, 100

local LOG = "ah.lists"

--- The session undo stack: { label, lists = copy of Agio.db.shoppingLists, active = active list id }, and for the deletion of
--- a list { deletes = its id, preset = { key, state } of a ready-made list }, and { imported = ids a load added later }.
--- Never saved.
local history = {}

local function Trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Fold(s)
	return Trim(s):lower()
end

local function Json()
	return Agio.Json
end

local function Lists()
	return Agio.MODULES.ShoppingLists
end

local function Model()
	return Agio.MODULES.BuyLists
end

local function Store()
	if not Agio.db and Agio.Config then
		Agio.Config.Init()
	end
	return Agio.db
end

--- A whole number above zero, or nil.
local function PositiveInt(v)
	local n = tonumber(v)
	if n and n > 0 and n % 1 == 0 then
		return n
	end
	return nil
end

--- An item id of a document, or nil.
local function ItemId(v)
	local n = PositiveInt(v)
	return n and n <= MAX_ID and n or nil
end

local function IsFavoritesName(name)
	local lists = Lists()
	if lists and type(lists.IsFavoritesName) == "function" then
		return lists.IsFavoritesName(name)
	end
	return Fold(name) == "favoritos" or Fold(name) == "favorites"
end

-- ---------------------------------------------------------------------------
-- Session undo stack
-- ---------------------------------------------------------------------------

--- Keeps the current lists on the undo stack, labelled with the edit the player is about to do. One snapshot restores
--- the whole store and the active list by id. Session memory only (never saved; a /reload clears it).
---@param label string|nil the last edit's label, shown as "Deshacer: <label>"
---@param active string|nil the active list id to restore with the lists
function Transfer.Record(label, active)
	return Transfer.Commit(Transfer.Capture(label, active))
end

--- Takes the undo snapshot of an edit BEFORE it runs: the whole store and the active list id. Nothing is kept on the stack
--- until Commit, so an edit that is refused leaves no "Deshacer" entry behind.
---@param label string|nil
---@param active string|nil
---@param deletes string|nil the id of the list this edit deletes: undo brings that list back as it is now
---@return table|nil snapshot nil without a store
function Transfer.Capture(label, active, deletes)
	local db = Store()
	if not db then
		return nil
	end
	local snapshot = {
		label = tostring(label or ""),
		lists = Lists().CopyTree(Model().GetLists()),
		active = active,
		deletes = deletes,
	}
	local Prebuilt = Agio.PrebuiltLists
	local key = deletes and Prebuilt and Prebuilt.KeyFromListId(deletes) or nil
	if key then
		snapshot.preset = { key = key, state = Prebuilt.CaptureState(db, key) }
	end
	return snapshot
end

--- Keeps a snapshot from Capture on the undo stack. Call it only when the edit succeeded.
---@param snapshot table|nil
---@return boolean committed
function Transfer.Commit(snapshot)
	if type(snapshot) ~= "table" then
		return false
	end
	history[#history + 1] = snapshot
	if #history > Transfer.UNDO_LIMIT then
		table.remove(history, 1)
	end
	return true
end

--- Drops the whole undo stack (tests, and confirmed ready-made list resets from Settings > Auction House).
function Transfer.ClearUndo()
	while #history > 0 do
		table.remove(history)
	end
end

--- Copies the current live version of each given list id into the snapshots on the undo stack, so undoing an earlier edit
--- never removes or changes a list imported after that edit. The snapshot of that list's own deletion keeps it as it was
--- deleted, and the snapshots older than the deletion take that version, so they do not change the list it brings back.
---@param listIds string[]
---@return number preserved count of live lists synced into existing snapshots
function Transfer.PreserveInUndo(listIds)
	if type(listIds) ~= "table" or #listIds == 0 or #history == 0 then
		return 0
	end
	local db = Store()
	if not db or type(db.shoppingLists) ~= "table" then
		return 0
	end
	local live = {}
	local preserved = 0
	for i = 1, #listIds do
		local id = listIds[i]
		for j = 1, #db.shoppingLists do
			local list = db.shoppingLists[j]
			if type(list) == "table" and list.id == id then
				live[id] = list
				preserved = preserved + 1
				break
			end
		end
	end
	if preserved == 0 then
		return 0
	end
	local copyTree = Lists().CopyTree
	local deletions = 0
	for id, liveList in pairs(live) do
		-- Newest first: `kept` is what the steps older than the one at hand must leave in place.
		local kept = liveList
		for s = #history, 1, -1 do
			local snapshot = history[s]
			local snapLists = snapshot.lists
			if type(snapLists) == "table" then
				local at = nil
				for j = 1, #snapLists do
					if type(snapLists[j]) == "table" and snapLists[j].id == id then
						at = j
						break
					end
				end
				if snapshot.deletes == id and at then
					kept = snapLists[at]
					deletions = deletions + 1
				else
					snapLists[at or (#snapLists + 1)] = copyTree(kept)
					snapshot.imported = snapshot.imported or {}
					snapshot.imported[id] = true
				end
			end
		end
	end
	Agio.Log("info", LOG, "undo.preserved", "Kept imported lists across existing undo snapshots", {
		count = preserved,
		snapshots = #history,
		deletionsKept = deletions,
	})
	return preserved
end

--- True while a session edit can be undone.
---@return boolean
function Transfer.CanUndo()
	return #history > 0
end

--- The label of the last edit, for "Deshacer: <label>". Nil when there is nothing to undo.
---@return string|nil
function Transfer.UndoLabel()
	local last = history[#history]
	return last and last.label or nil
end

--- The lists a load added to a snapshot can meet, once restored, a list with the same label (the player had it before the
--- load took the free name). The player's list keeps its name and the imported one takes a free one.
local function FreeImportedNames(lists, imported)
	local model = Model()
	for i = 1, #lists do
		local list = lists[i]
		if imported[list.id] and model.NameClashes(lists, list.name or model.LabelOf(list), list.names, list) then
			local siblings = {}
			for j = 1, #lists do
				if j ~= i then
					siblings[#siblings + 1] = lists[j]
				end
			end
			list.name, list.names = model.FreeNames(siblings, list.name or model.LabelOf(list), list.names)
			Agio.Log("info", LOG, "undo.renamed", "An imported list took a free name after an undo", { list = list.id })
		end
	end
end

--- The restored ready-made lists and their record of removed items agree: what the undo brings back has no record, and
--- what it takes out stays out.
local function NoteRestoredLists(db)
	local Prebuilt = Agio.PrebuiltLists
	if not Prebuilt then
		return
	end
	for i = 1, #db.shoppingLists do
		Prebuilt.NoteItems(db, db.shoppingLists[i])
	end
end

--- Undoes the last edit: the store and the active list go back to the snapshot taken before it. The snapshot is popped
--- even when the restore could not run.
---@return boolean ok
---@return string|nil reason "nothing_to_undo"
---@return string|nil active the active list id kept in the snapshot
function Transfer.Undo()
	local last = table.remove(history)
	if not last then
		return false, "nothing_to_undo"
	end
	local db = Store()
	if not db then
		return false, "no_store"
	end
	db.shoppingLists = Lists().CopyTree(last.lists)
	if last.imported then
		FreeImportedNames(db.shoppingLists, last.imported)
	end
	if last.preset then
		Agio.PrebuiltLists.RestoreState(db, last.preset.key, last.preset.state)
	end
	NoteRestoredLists(db)
	Agio.Log("info", LOG, "edit.undone", "Last list edit undone", { label = last.label })
	return true, nil, last.active
end

-- ---------------------------------------------------------------------------
-- Export
-- ---------------------------------------------------------------------------

local function ExportItem(rec, nameOf)
	local out = {}
	if rec.id then
		out.id = rec.id
		local name = nameOf and nameOf(rec.id) or nil
		if name and name ~= "" then
			out.name = name
		end
	else
		out.name = rec.term
	end
	return out
end

local function ExportNode(node, name, nameOf)
	local out = { name = name, items = {}, groups = {} }
	for i = 1, #node.items do
		out.items[#out.items + 1] = ExportItem(node.items[i], nameOf)
	end
	for i = 1, #node.groups do
		local g = node.groups[i]
		out.groups[#out.groups + 1] = ExportNode(g, Model().LabelOf(g), nameOf)
	end
	return out
end

--- The document of one top-level list (the selected one, with its groups). Favorites is exported under its translated
--- label ("Favoritos" / "Favorites").
---@param nameOf fun(id: number): string|nil the item names, for reading
---@param node table|nil the top-level list
---@return string|nil text
---@return string|nil reason "no_selection" when there is no node
function Transfer.Export(nameOf, node)
	if not node then
		return nil, "no_selection"
	end
	local list = ExportNode(node, Model().LabelOf(node), nameOf)
	local text, reason = Json().Encode({ format = Transfer.FORMAT, version = Transfer.VERSION, lists = { list } },
		{ pretty = true })
	if not text then
		Agio.Log("warn", LOG, "export.failed", "Shopping list export failed", {
			reason = reason,
			groups = #list.groups,
			items = #list.items,
		})
		return nil, reason
	end
	Agio.Log("info", LOG, "export.done", "Shopping list exported", { groups = #list.groups, items = #list.items })
	return text, reason
end

-- ---------------------------------------------------------------------------
-- Plan (read and validate, change nothing)
-- ---------------------------------------------------------------------------

--- A decoded JSON object: a table that is not the `null` sentinel.
---@param v any
---@return boolean
local function IsObject(v)
	return type(v) == "table" and v ~= Json().Null
end

--- A decoded JSON array: an object table with no keys (`[]` and `{}` decode alike) or one with array entries. An object with
--- keys is not an array.
---@param v any
---@return boolean
local function IsArray(v)
	return IsObject(v) and (next(v) == nil or #v > 0)
end

--- Checks the shape of a document node and counts it: `items` and `groups` are arrays of objects when they are there.
---@param raw any
---@param total table { groups, items }
---@return string|nil reason "bad_shape" or "too_many"
local function CheckNode(raw, total)
	if not IsObject(raw) then
		return "bad_shape"
	end
	for _, key in ipairs({ "items", "groups" }) do
		local list = raw[key]
		if list ~= nil and list ~= Json().Null then
			if not IsArray(list) then
				return "bad_shape"
			end
			total[key] = total[key] + #list
			if total[key] > Transfer.MAX[key] then
				return "too_many"
			end
			for i = 1, #list do
				local reason
				if key == "groups" then
					reason = CheckNode(list[i], total)
				elseif not IsObject(list[i]) then
					reason = "bad_shape"
				end
				if reason then
					return reason
				end
			end
		end
	end
	return nil
end

--- A document refused before anything is read into a plan.
local function RefusePlan(reason, detail)
	Agio.Log("warn", LOG, "import.refused", "Shopping lists text refused", { reason = reason, detail = detail })
	return nil, reason, detail
end

--- Reads one node of the document into the plan: a list (depth 0) or a subgroup (depth 1). A subgroup holds one level only:
--- a group inside a subgroup is flattened, its valid items join the subgroup and its name is noted in `plan.flattened`.
--- A name that matches no item is kept as text in `node.terms` (and noted in `plan.skipped`). Anything else is skipped and
--- its name is noted in `plan.skipped`.
local function ReadNode(raw, name, plan, resolveName, depth)
	local node = { name = name, items = {}, groups = {}, terms = {} }
	local function HasId(id)
		for _, have in ipairs(node.items) do
			if have.id == id then
				return true
			end
		end
		return false
	end
	if type(raw.items) == "table" then
		for _, entry in ipairs(raw.items) do
			local isTable = type(entry) == "table"
			local id = isTable and ItemId(entry.id) or nil
			local label = isTable and Model().CleanName(type(entry.name) == "string" and entry.name or entry.id, TERM_MAX) or "?"
			local text = isTable and type(entry.name) == "string" and Model().CleanName(entry.name, TERM_MAX) or ""
			if not id and text ~= "" then
				id = resolveName(text)
			end
			if id then
				if not HasId(id) then
					node.items[#node.items + 1] = { id = id }
					plan.counts.items = plan.counts.items + 1
				end
			else
				plan.skipped[#plan.skipped + 1] = label
				if text ~= "" then
					node.terms[#node.terms + 1] = { term = text }
				end
			end
		end
	end
	if type(raw.groups) == "table" then
		for i, group in ipairs(raw.groups) do
			local gname = type(group) == "table" and type(group.name) == "string" and Model().CleanName(group.name) or ""
			if gname == "" then
				plan.skipped[#plan.skipped + 1] = "#" .. tostring(i)
			elseif depth >= 1 then
				-- Deeper than one level: the items join this subgroup (each one once); the group's own name is reported.
				local inner = ReadNode(group, gname, plan, resolveName, depth + 1)
				plan.flattened[#plan.flattened + 1] = gname
				for _, it in ipairs(inner.items) do
					if not HasId(it.id) then
						node.items[#node.items + 1] = it
					end
				end
				for _, t in ipairs(inner.terms) do
					node.terms[#node.terms + 1] = t
				end
			else
				local child = ReadNode(group, gname, plan, resolveName, depth + 1)
				child.unresolved = Model().IsUnresolvedName(gname)
				if not child.unresolved then
					child.names = Model().NamesFrom(group.names)
				end
				node.groups[#node.groups + 1] = child
				plan.counts.groups = plan.counts.groups + 1
			end
		end
	end
	return node
end

--- Reads and validates a document. Nothing is changed. The plan carries what Apply will add and the names it skips.
---@param text string
---@param resolveName fun(name: string): number|nil item id of a name (Agio.ItemCatalog.FindByName)
---@return table|nil plan { lists = node[], counts = { lists, groups, items }, skipped = string[], flattened = string[] (the deeper groups
---  flattened into their subgroup) }
---@return string|nil reason "too_large", "invalid_json", "not_agio_lists", "unsupported_version", "missing_lists",
---  "bad_shape" or "too_many": the whole document is refused
---@return string|nil detail the position or message of a JSON error
function Transfer.Plan(text, resolveName)
	if type(text) == "string" and #text > Transfer.MAX.bytes then
		return RefusePlan("too_large", nil)
	end
	local value, err = Json().Decode(text)
	if err then
		return RefusePlan("invalid_json", err)
	end
	if type(value) ~= "table" or value.format ~= Transfer.FORMAT then
		return RefusePlan("not_agio_lists", nil)
	end
	if value.version ~= Transfer.VERSION then
		return RefusePlan("unsupported_version", Model().CleanName(tostring(value.version)))
	end
	if not IsObject(value.lists) then
		return RefusePlan("missing_lists", nil)
	end
	if not IsArray(value.lists) then
		return RefusePlan("bad_shape", nil)
	end
	if #value.lists > Transfer.MAX.lists then
		return RefusePlan("too_many", nil)
	end
	local total = { groups = 0, items = 0 }
	for i = 1, #value.lists do
		local shape = CheckNode(value.lists[i], total)
		if shape then
			return RefusePlan(shape, nil)
		end
	end
	local resolve = resolveName or function(name)
		return Agio.ItemCatalog and Agio.ItemCatalog.FindByName and Agio.ItemCatalog.FindByName(name) or nil
	end
	local plan = { lists = {}, counts = { lists = 0, groups = 0, items = 0 }, skipped = {}, flattened = {} }
	for i, raw in ipairs(value.lists) do
		local name = type(raw) == "table" and type(raw.name) == "string" and Model().CleanName(raw.name) or ""
		if name == "" then
			plan.skipped[#plan.skipped + 1] = "#" .. tostring(i)
		else
			local node = ReadNode(raw, name, plan, resolve, 0)
			node.names = Model().NamesFrom(raw.names)
			plan.lists[#plan.lists + 1] = node
			plan.counts.lists = plan.counts.lists + 1
		end
	end
	Agio.Log("info", LOG, "import.planned", "Shopping lists import read", {
		lists = plan.counts.lists, groups = plan.counts.groups, items = plan.counts.items, skipped = #plan.skipped,
		flattened = #plan.flattened,
	})
	return plan, nil, nil
end

--- The names of a plan as one short line for a toast: the first `max` names joined by ", ", then "+N" for the rest (#252).
---@param names string[]
---@param max number|nil 5 by default
---@return string
function Transfer.ShortNames(names, max)
	local shown = {}
	for i = 1, math.min(#names, max or 5) do
		shown[i] = names[i]
	end
	local rest = #names - #shown
	if rest > 0 then
		shown[#shown + 1] = "+" .. rest
	end
	return table.concat(shown, ", ")
end

-- ---------------------------------------------------------------------------
-- Apply (import as new lists)
-- ---------------------------------------------------------------------------

local function FindGroup(groups, name)
	local f = Fold(name)
	for i = 1, #groups do
		if Fold(groups[i].name) == f then
			return groups[i]
		end
	end
	return nil
end

--- True when the container holds the item id at its root.
local function HasItem(container, id)
	local items = type(container) == "table" and container.items or nil
	if type(items) ~= "table" then
		return false
	end
	for i = 1, #items do
		if items[i] and items[i].id == id then
			return true
		end
	end
	return false
end

--- Keeps the unresolved texts of a planned node in its target's unresolved group. A text the group holds already is not added
--- again, so a repeated import adds nothing.
local function KeepTerms(target, src, result)
	local model = Model()
	for i = 1, #src.terms do
		local t = src.terms[i]
		if model.KeepUnresolved(target, model.TermRecord(t.term)) then
			result.unresolved = result.unresolved + 1
		end
	end
end

--- Merges a planned node into a stored container. Items already there keep their values; groups are matched by name. An item
--- that cannot be added is kept in the unresolved group with its values (never dropped).
local function MergeNode(target, src, result)
	local model = Model()
	for i = 1, #src.items do
		local it = src.items[i]
		if not HasItem(target, it.id) then
			local ok = model.AddItem(target, it.id)
			if ok then
				result.items = result.items + 1
			else
				result.failed = result.failed + 1
				if model.KeepUnresolved(target, { id = it.id }) then
					result.unresolved = result.unresolved + 1
				end
			end
		end
	end
	KeepTerms(target, src, result)
	for i = 1, #src.groups do
		local g = src.groups[i]
		local dest
		if g.unresolved then
			dest = model.UnresolvedGroup(target, true)
		else
			dest = FindGroup(target.groups, g.name)
			if not dest then
				dest = model.CreateGroup(target, g.name, { names = g.names })
				if not dest and IsFavoritesName(g.name) then
					-- A group may not take the fixed Favorites name: keep its items under a free name.
					local n = 2
					while not dest do
						dest = model.CreateGroup(target, g.name .. " (" .. n .. ")", { names = g.names })
						n = n + 1
					end
				end
				if dest then
					result.groups = result.groups + 1
				end
			end
		end
		if dest then
			MergeNode(dest, g, result)
		end
	end
end

--- The suffix of an imported list that repeats a name: " (2)", " (3)"... (issue #102: the same number in every form of the name).
---@param n number
---@return string
local function ImportSuffix(n)
	return " (" .. n .. ")"
end

--- Adds a plan as new lists: every planned list becomes a new stored list with a free name (a repeated name takes
--- " (2)"), its items, groups and unresolved texts. Nothing existing is changed. One undo snapshot is kept when a list was added.
---@param plan table the plan of Transfer.Plan
---@param label string|nil the undo label
---@param opts table|nil { active = active list id to restore on undo }
---@return table result { lists, groups, items, unresolved, failed, created }
function Transfer.Apply(plan, label, opts)
	local model = Model()
	local result = { lists = 0, groups = 0, items = 0, unresolved = 0, failed = 0, created = {} }
	if type(plan) ~= "table" or type(plan.lists) ~= "table" or #plan.lists == 0 then
		return result
	end
	local snapshot = Transfer.Capture(label or "import", type(opts) == "table" and opts.active or nil)
	for i = 1, #plan.lists do
		local src = plan.lists[i]
		local name, names = model.FreeNames(model.GetLists(), src.name, src.names, { suffix = ImportSuffix })
		local target = model.CreateList(name, { strict = true, names = names })
		if target then
			result.lists = result.lists + 1
			result.created[#result.created + 1] = target
			MergeNode(target, src, result)
		end
	end
	if result.lists > 0 then
		Transfer.Commit(snapshot)
	end
	Agio.Log("info", LOG, "import.applied", "Shopping lists import added", {
		lists = result.lists, groups = result.groups, items = result.items, unresolved = result.unresolved, failed = result.failed,
	})
	return result
end

-- ---------------------------------------------------------------------------
-- Reviewed edit
-- ---------------------------------------------------------------------------

--- The labels a list and its groups show now, by node: the list itself and each of its groups (the unresolved one included).
--- The export writes these labels, and a reviewed edit compares its names with them (issue #102).
---@param node table a top-level list
---@return table<table, string> labels
function Transfer.ShownLabels(node)
	local labels = {}
	local function Walk(n)
		labels[n] = Model().LabelOf(n)
		for i = 1, #n.groups do
			Walk(n.groups[i])
		end
	end
	Walk(node)
	return labels
end

--- The node of a reviewed edit with its names decided (issue #102). A text name equal to the label that `labels` gives the stored
--- node `old` keeps that node's name and names; any other name is a new name with no names. A group is matched to the stored
--- group that showed the same label. Returns a copy: the plan is not changed, so a check and the apply decide alike.
---@param src table a planned node
---@param old table|nil the stored list or group the node replaces
---@param labels table<table, string>|nil ShownLabels of the list when the dialog opened
---@return table node
local function DecideNames(src, old, labels)
	local out = {}
	for k, v in pairs(src) do
		out[k] = v
	end
	local shown = (old and labels) and labels[old] or nil
	if old and shown ~= nil and shown == src.name then
		out.name = old.name
		out.names = Lists().CopyTree(old.names)
	else
		out.names = nil
	end
	out.groups = {}
	for i = 1, #src.groups do
		local g = src.groups[i]
		local match = nil
		if old and labels and not g.unresolved then
			for j = 1, #old.groups do
				local og = old.groups[j]
				if og.unresolved ~= true and labels[og] ~= nil and labels[og] == g.name then
					match = og
					break
				end
			end
		end
		out.groups[i] = DecideNames(g, match, labels)
	end
	return out
end

--- Checks a reviewed edit of one list: the text must hold exactly one list. Favorites keeps its identity whatever name
--- the text carries (the name is ignored); another list cannot take a name another list holds in either language, nor the
--- fixed Favorites name.
---@param plan table the plan of Transfer.Plan
---@param target table the top-level list being edited
---@param labels table<table, string>|nil ShownLabels of the list when the dialog opened (its names are kept when the text keeps the label)
---@return boolean ok
---@return string|nil reason "one_list" or "duplicate_name"
function Transfer.CheckEdit(plan, target, labels)
	if type(plan) ~= "table" or type(plan.lists) ~= "table" or #plan.lists ~= 1 then
		return false, "one_list"
	end
	local model = Model()
	if model.IsFavorites(target) then
		return true, nil
	end
	local src = DecideNames(plan.lists[1], target, labels)
	if IsFavoritesName(src.name) then
		return false, "duplicate_name"
	end
	if model.NameClashes(model.GetLists(), src.name, src.names, target) then
		return false, "duplicate_name"
	end
	return true, nil
end

--- Item ids of a planned node, and the folded texts of its unresolved entries, at any depth.
local function PlanSets(node, ids, texts)
	for i = 1, #node.items do
		ids[node.items[i].id] = true
	end
	for i = 1, #node.terms do
		texts[Fold(node.terms[i].term)] = true
	end
	for i = 1, #node.groups do
		PlanSets(node.groups[i], ids, texts)
	end
	return ids, texts
end

--- Item ids of a stored container, and the folded texts it keeps unresolved, at any depth.
local function StoreSets(node, ids, texts)
	for i = 1, #node.items do
		local rec = node.items[i]
		if rec.id then
			ids[rec.id] = true
		elseif rec.term then
			texts[Fold(rec.term)] = true
		end
	end
	for i = 1, #node.groups do
		StoreSets(node.groups[i], ids, texts)
	end
	return ids, texts
end

--- What a confirmed edit changes, for the confirmation before it runs: the items it adds and removes (by id, against the
--- items the target holds now) and the texts it keeps unresolved.
---@param plan table the plan of Transfer.Plan, checked by CheckEdit
---@param target table the top-level list being edited
---@return table summary { added, removed, unresolved }
function Transfer.SummarizeEdit(plan, target)
	local src = plan.lists[1]
	local wantIds, wantTexts = PlanSets(src, {}, {})
	local haveIds, haveTexts = StoreSets(target, {}, {})
	local summary = { added = 0, removed = 0, unresolved = 0 }
	for id in pairs(wantIds) do
		if not haveIds[id] then
			summary.added = summary.added + 1
		end
	end
	for id in pairs(haveIds) do
		if not wantIds[id] then
			summary.removed = summary.removed + 1
		end
	end
	for text in pairs(wantTexts) do
		summary.unresolved = summary.unresolved + 1
	end
	for text in pairs(haveTexts) do
		if not wantTexts[text] then
			summary.removed = summary.removed + 1
		end
	end
	return summary
end

--- Marks a plan as confirmed by the player. ApplyEdit refuses a plan that was not confirmed.
---@param plan table
---@return table plan
function Transfer.ConfirmEdit(plan)
	plan.confirmed = true
	return plan
end

--- Replaces one list with the reviewed edit: its items and groups become exactly the text's (its name may change). For
--- Favorites the name is ignored and its label stays. The target keeps its identity and its stable id.
--- It runs only on a confirmed plan (ConfirmEdit). Before the change the whole store is kept on the undo stack (Record),
--- so Undo can restore it exactly.
---@param plan table the reviewed plan, checked by CheckEdit
---@param target table the top-level list being edited
---@param opts table|string|nil { label = undo label, active = active list id, labels = ShownLabels when the dialog opened } or the label string
---@return table|nil result { lists, groups, items, unresolved, failed }
---@return string|nil reason "not_confirmed", "one_list", "duplicate_name" or "not_found"
function Transfer.ApplyEdit(plan, target, opts)
	if not plan or plan.confirmed ~= true then
		Agio.Log("warn", LOG, "edit.refused", "List edit refused: the summary was not confirmed", {})
		return nil, "not_confirmed"
	end
	local labels = type(opts) == "table" and opts.labels or nil
	local ok, why = Transfer.CheckEdit(plan, target, labels)
	if not ok then
		return nil, why
	end
	local model = Model()
	local stored = model.GetLists()
	local found = nil
	for i = 1, #stored do
		if stored[i] == target then
			found = stored[i]
			break
		end
	end
	if not found then
		return nil, "not_found"
	end
	local label = type(opts) == "table" and opts.label or opts
	if type(label) ~= "string" then
		label = "edit"
	end
	local active = type(opts) == "table" and opts.active or nil
	local started = _G.GetTime and _G.GetTime() or 0
	Transfer.Record(label, active)
	-- The names are decided before the target is emptied: the groups are matched to the stored ones.
	local src = DecideNames(plan.lists[1], found, labels)
	plan.confirmed = nil
	-- The text carries no price alerts: the alerts of the items that stay are the player's and are put back after the rebuild.
	local alerts = model.AlertsOf(found)
	local isFav = model.IsFavorites(target)
	local result = { lists = 0, groups = 0, items = 0, unresolved = 0, failed = 0 }
	if isFav then
		target.name = nil
		target.names = nil
	else
		target.name = src.name
		target.names = src.names
	end
	-- No sync while the list is empty or half built, then the removed items are recorded from what the text left.
	local alertsKept = 0
	model.WithoutPresetSync(function()
		target.items = {}
		target.groups = {}
		MergeNode(target, src, result)
		alertsKept = model.RestoreAlerts(target, alerts)
		if Agio.PrebuiltLists then
			Agio.PrebuiltLists.NoteItems(Store(), target)
		end
	end)
	Agio.Log("info", LOG, "edit.applied", "Shopping list replaced from its edit", {
		groups = result.groups, items = result.items, unresolved = result.unresolved, failed = result.failed, alertsKept = alertsKept,
		durationSec = (_G.GetTime and _G.GetTime() or 0) - started,
	})
	return result, nil
end

return Transfer
