-- BrowseIndex: the offline item index of the Auction House browse mode (Ver subasta, issue #42). Data only: no frame and no
-- auction query. The items are the ones Agio already knows (PriceEngine.GetKnownItemKeys: the Agio Sync pricebook and the
-- latest prices of the realm). A name comes from the stored catalog, from the names Agio ships or from the client's item
-- cache, read without any request. A name the client has not cached yet is requested (ItemInfo.RequestSpread) and filled
-- in by ApplyNames when its answer arrives. The index is built on first use and kept until Invalidate; the items a scan or a price
-- answer adds join it whatever window is open (StartJoin), so the Buy tab's counts follow the scan. It stores no price:
-- every price is read through Agio.PriceEngine when a row is drawn. A category lists only the named items (BuildCategories),
-- and the names of the favourites and buy lists the browse mode shows are waited for the same way (Want, ResolveWanted).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BrowseIndex = {}
Agio.MODULES.BrowseIndex = BrowseIndex

--- Rows a text search or a category lists at most (the list is drawn at the same cost on every search).
BrowseIndex.MAX_RESULTS = 300
--- Seconds between two name refreshes while the client answers the requested names (a burst of answers refreshes once).
BrowseIndex.NAME_REFRESH_SEC = 1

-- The built index: { entries, byId, missing, count, named, buildMs }, nil until Get builds it.
local current = nil
local refreshArmed = false

-- Milliseconds of the client's frame profiler, or of the clock without it (duration logs).
local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

-- The known keys (PriceEngine.GetKnownItemKeys): the same list object while nothing changed, so a join can tell.
local function KnownKeys()
	return Agio.PriceEngine and Agio.PriceEngine.GetKnownItemKeys and Agio.PriceEngine.GetKnownItemKeys() or {}
end

-- The name folded for lookups (case and accents, Agio.Strings.Fold). nil for a missing name.
local function Fold(text)
	if not (Agio.Strings and Agio.Strings.Fold) then
		return nil
	end
	return Agio.Strings.Fold(text)
end

--- What is known of an item without any request: its name, whether that name is the one Agio ships, and its class and
--- subclass. The name is the client's (Agio.ItemInfo.Shown: the stored catalog, then the client's item cache, which answers
--- at once); while the client has none, the name Agio ships (shipped true) is read again when the client answers. nil when
--- none has it. The class and subclass come from the stored catalog, then from the client.
---@param id integer
---@return string|nil name
---@return integer|nil classID
---@return integer|nil subClassID
---@return boolean|nil shipped
function BrowseIndex.ReadKnown(id)
	local classID, subClassID = nil, nil
	local catalog = Agio.ItemCatalog
	local rec = catalog and catalog.Peek and catalog.Peek(id) or nil
	if type(rec) == "table" then
		classID = tonumber(rec.classID)
		subClassID = tonumber(rec.subclassID)
	end
	local name, shipped = nil, nil
	if Agio.ItemInfo and Agio.ItemInfo.Shown then
		name, shipped = Agio.ItemInfo.Shown(id)
	end
	if (classID == nil or subClassID == nil) and Agio.Client.Has("GetItemInfoInstant") then
		local ok, _, _, _, _, _, instClass, instSub = Agio.SafeCall("ah", "browse.instant", Agio.Client.GetItemInfoInstant, id)
		if ok then
			classID = classID or tonumber(instClass)
			subClassID = subClassID or tonumber(instSub)
		end
	end
	return name, classID, subClassID, shipped
end

--- Builds an index from item keys ("i:<id>"). `read(id)` returns the name, the classID, the subClassID and whether the name
--- is shipped (nil when unknown); Get passes BrowseIndex.ReadKnown, the offline tests pass synthetic items. Nothing is
--- requested here. An item whose name is shipped (or has none) is also in `missing`: it is read again when the client answers.
---@param keys string[]
---@param read fun(id: integer): string|nil, integer|nil, integer|nil, boolean|nil
---@return table index
function BrowseIndex.Build(keys, read)
	local t0 = NowMs()
	local entries, byId, missing = {}, {}, {}
	local named = 0
	for i = 1, #keys do
		local id = Agio.ItemKey and Agio.ItemKey.ToID and Agio.ItemKey.ToID(keys[i]) or nil
		if id and id > 0 and not byId[id] then
			local name, classID, subClassID, shipped = read(id)
			local entry = {
				id = id,
				key = "i:" .. tostring(id),
				name = name,
				folded = name and Fold(name) or nil,
				classID = classID,
				subClassID = subClassID,
				shipped = shipped and true or nil,
			}
			entries[#entries + 1] = entry
			byId[id] = entry
			if name then
				named = named + 1
			end
			if not name or shipped then
				missing[#missing + 1] = id
			end
		end
	end
	return {
		entries = entries,
		byId = byId,
		missing = missing,
		count = #entries,
		named = named,
		buildMs = math.floor(NowMs() - t0 + 0.5),
	}
end

--- Fills in the names that arrived since the last call (the client answered their requests), and replaces a shipped name by the
--- client's one. `read` is the reader of Build (BrowseIndex.ReadKnown by default). Returns how many names changed (new or
--- replaced): the windows that show the index read it again then.
---@param index? table defaults to the current index
---@param read? fun(id: integer): string|nil, integer|nil, integer|nil, boolean|nil
---@return integer arrived
function BrowseIndex.ApplyNames(index, read)
	index = index or current
	if not index then
		return 0
	end
	read = read or BrowseIndex.ReadKnown
	local still = {}
	local arrived = 0
	for i = 1, #index.missing do
		local id = index.missing[i]
		local entry = index.byId[id]
		local name, shipped = nil, nil
		if entry then
			name, _, _, shipped = read(id)
		end
		if name and entry.name ~= name then
			if entry.name == nil then
				index.named = index.named + 1
			end
			entry.name = name
			entry.folded = Fold(name)
			entry.searchKey = nil
			entry.shipped = shipped and true or nil
			arrived = arrived + 1
		end
		if not name or shipped then
			still[#still + 1] = id
		end
	end
	index.missing = still
	return arrived
end

-- Sorts entries by their folded name, then by id; entries without a name come last.
local function ByName(a, b)
	if (a.folded == nil) ~= (b.folded == nil) then
		return a.folded ~= nil
	end
	if a.folded ~= b.folded then
		return a.folded < b.folded
	end
	return a.id < b.id
end

-- The first `limit` entries of `matches` in name order, with the number that matched.
---@return table[] results
---@return integer total
local function Limit(matches, limit)
	table.sort(matches, ByName)
	local cap = math.max(1, math.floor(tonumber(limit) or BrowseIndex.MAX_RESULTS))
	local out = {}
	for i = 1, math.min(#matches, cap) do
		out[i] = matches[i]
	end
	return out, #matches
end

--- True when the entry belongs to one of the category filters ({ classID, subClassID }, as Query.ExtractCategoryFilters
--- gives them). A filter without a subClassID takes the whole class. A category without any filter matches nothing, as
--- the auction house's own category list does with no query. A filter that only names an inventory type matches nothing
--- offline (the index keeps no inventory type).
---@param entry table
---@param filters table[]|nil
---@return boolean
function BrowseIndex.InFilters(entry, filters)
	if type(filters) ~= "table" or #filters == 0 then
		return false
	end
	for i = 1, #filters do
		local flt = filters[i]
		if flt.classID ~= nil and entry.classID == flt.classID
			and (flt.subClassID == nil or entry.subClassID == flt.subClassID) then
			return true
		end
	end
	return false
end

--- The named entries of a category, in name order, at most `limit` of them (see InFilters). An entry whose name is not
--- loaded yet is not listed: it waits for its name (BROWSE_INDEX_CHANGED). `accept`, when given, runs after the class filter.
---@param index table
---@param filters table[]|nil
---@param limit integer|nil defaults to MAX_RESULTS
---@param accept? fun(entry: table): boolean
---@return table[] results
---@return integer total
function BrowseIndex.Filter(index, filters, limit, accept)
	local matches = {}
	for i = 1, #index.entries do
		local entry = index.entries[i]
		if entry.name and BrowseIndex.InFilters(entry, filters) and (not accept or accept(entry)) then
			matches[#matches + 1] = entry
		end
	end
	return Limit(matches, limit)
end

--- How many named entries a category holds (the count the Buy tree shows beside it). Same rule as Filter, nothing listed.
---@param index table
---@param filters table[]|nil
---@param accept? fun(entry: table): boolean
---@return integer count
function BrowseIndex.CountInFilters(index, filters, accept)
	local count = 0
	for i = 1, #index.entries do
		local entry = index.entries[i]
		if entry.name and BrowseIndex.InFilters(entry, filters) and (not accept or accept(entry)) then
			count = count + 1
		end
	end
	return count
end

--- Every named entry of the catalogue ("Todos los objetos"), at most `limit`, most sold first: `volumeOf(entry)` gives the
--- sales of an item (nil or 0 when unknown), ties and unknown volumes follow in name order. Nothing is listed unnamed.
---@param index table
---@param limit integer|nil defaults to MAX_RESULTS
---@param volumeOf fun(entry: table): number|nil
---@return table[] results
---@return integer total
function BrowseIndex.All(index, limit, volumeOf)
	local ranked = {}
	for i = 1, #index.entries do
		local entry = index.entries[i]
		if entry.name then
			local volume = volumeOf and tonumber(volumeOf(entry)) or 0
			ranked[#ranked + 1] = { entry = entry, volume = volume }
		end
	end
	table.sort(ranked, function(a, b)
		if a.volume ~= b.volume then
			return a.volume > b.volume
		end
		return ByName(a.entry, b.entry)
	end)
	local cap = math.max(1, math.floor(tonumber(limit) or BrowseIndex.MAX_RESULTS))
	local out = {}
	for i = 1, math.min(#ranked, cap) do
		out[i] = ranked[i].entry
	end
	return out, #ranked
end

-- The client's name of an item class or subclass, read through Agio.Client (nil when the client has none). It is read on
-- every build, never stored. The client's errors are logged by SafeCall and answer nil.
local function ClassNameOf(classID)
	local ok, name = Agio.SafeCall("ah", "browse.className", Agio.Client.GetItemClassInfo, classID)
	return ok and name or nil
end

local function SubClassNameOf(classID, subClassID)
	local ok, name = Agio.SafeCall("ah", "browse.subClassName", Agio.Client.GetItemSubClassInfo, classID, subClassID)
	return ok and name or nil
end

--- The category tree of the browse mode, built from the named entries of the index: one class per item class that has a
--- named item, with its subclasses that have one. A class or a subclass with no named item is not in the tree. The shape is
--- the one of the auction house's categories (Query.BuildCategories): { id, name, filters, subCategories }, so the Buy view
--- lists both the same way. The names come from the client (or from the readers given, for the offline tests).
---@param index table
---@param classNameOf? fun(classID: integer): string|nil the client's class names when nil
---@param subClassNameOf? fun(classID: integer, subClassID: integer): string|nil the client's subclass names when nil
---@param accept? fun(entry: table): boolean
---@return table[] tree
function BrowseIndex.BuildCategories(index, classNameOf, subClassNameOf, accept)
	local useCache = (classNameOf == nil and subClassNameOf == nil and accept == nil)
	if useCache and index._catCache then
		return index._catCache
	end
	classNameOf = classNameOf or ClassNameOf
	subClassNameOf = subClassNameOf or SubClassNameOf
	local classes = {} -- classID -> { count = named items, subs = { subClassID -> named items } }
	for i = 1, #index.entries do
		local entry = index.entries[i]
		if entry.name and entry.classID ~= nil and (not accept or accept(entry)) then
			local cls = classes[entry.classID] or { count = 0, subs = {} }
			classes[entry.classID] = cls
			cls.count = cls.count + 1
			if entry.subClassID ~= nil then
				cls.subs[entry.subClassID] = (cls.subs[entry.subClassID] or 0) + 1
			end
		end
	end
	local classIDs = {}
	for classID in pairs(classes) do
		classIDs[#classIDs + 1] = classID
	end
	table.sort(classIDs)
	local tree = {}
	for _, classID in ipairs(classIDs) do
		local name = classNameOf(classID)
		if name then
			local subIDs = {}
			for subClassID in pairs(classes[classID].subs) do
				subIDs[#subIDs + 1] = subClassID
			end
			table.sort(subIDs)
			local subs = {}
			for _, subClassID in ipairs(subIDs) do
				local subName = subClassNameOf(classID, subClassID)
				if subName then
					subs[#subs + 1] = {
						id = "b:" .. tostring(classID) .. "." .. tostring(subClassID),
						name = subName,
						filters = { { classID = classID, subClassID = subClassID } },
					}
				end
			end
			tree[#tree + 1] = {
				id = "b:" .. tostring(classID),
				name = name,
				filters = { { classID = classID } },
				subCategories = subs,
			}
		end
	end
	if useCache then
		index._catCache = tree
	end
	return tree
end

-- The client's category tree, kept for the browse mode (issue #266). The Buy view reads the client's own tree while a house is
-- open; the browse mode has no house, so it reads this copy (Config.GetCategoryCopy): the same tree, with the same ids, names
-- and order. The copy is plain tables only and carries the client language and build it was read with.
local copyDamageLogged = false

--- The client language and build a kept tree is tagged with ("" when the client does not say).
---@return string locale
---@return string build
function BrowseIndex.ClientTag()
	local locale = type(_G.GetLocale) == "function" and _G.GetLocale() or nil
	local build = Agio.ItemCatalog and Agio.ItemCatalog.ClientBuild and Agio.ItemCatalog.ClientBuild() or nil
	return type(locale) == "string" and locale or "", type(build) == "string" and build or ""
end

local function NumberOrNil(value)
	return type(value) == "number" and value or nil
end

-- The filters of a category as plain tables: the class, subclass and inventory type of each one (the three Query.ExtractCategoryFilters
-- keeps). A filter with neither a class nor an inventory type is left out.
local function CopyFilters(filters)
	local out = {}
	if type(filters) ~= "table" then
		return out
	end
	for i = 1, #filters do
		local f = filters[i]
		if type(f) == "table" and (NumberOrNil(f.classID) or NumberOrNil(f.inventoryType)) then
			out[#out + 1] = {
				classID = NumberOrNil(f.classID),
				subClassID = NumberOrNil(f.subClassID),
				inventoryType = NumberOrNil(f.inventoryType),
			}
		end
	end
	return out
end

-- A category or a subcategory as a plain table (id, name, filters, implicitFilter). No frame and no function is copied.
local function CopyChild(node)
	return {
		id = node.id,
		name = node.name,
		filters = CopyFilters(node.filters),
		implicitFilter = NumberOrNil(node.implicitFilter),
	}
end

--- The plain copy of a category tree, in the shape of Query.BuildCategories: each category has its subCategories. A node
--- without an id or a name is left out.
---@param tree table[]|nil
---@return table[] copy
function BrowseIndex.CopyCategoryTree(tree)
	local out = {}
	if type(tree) ~= "table" then
		return out
	end
	for i = 1, #tree do
		local c = tree[i]
		if type(c) == "table" and type(c.id) == "string" and type(c.name) == "string" then
			local node = CopyChild(c)
			node.subCategories = {}
			if type(c.subCategories) == "table" then
				for j = 1, #c.subCategories do
					local s = c.subCategories[j]
					if type(s) == "table" and type(s.id) == "string" and type(s.name) == "string" then
						node.subCategories[#node.subCategories + 1] = CopyChild(s)
					end
				end
			end
			out[#out + 1] = node
		end
	end
	return out
end

-- True when a node of a kept tree is well formed: an id, a name, a list of filters and an optional numeric implicitFilter.
local function ValidChild(node)
	if type(node) ~= "table" or type(node.id) ~= "string" or node.id == "" or type(node.name) ~= "string" or node.name == "" then
		return false
	end
	if type(node.filters) ~= "table" or not (node.implicitFilter == nil or type(node.implicitFilter) == "number") then
		return false
	end
	for i = 1, #node.filters do
		local f = node.filters[i]
		if type(f) ~= "table" or not (NumberOrNil(f.classID) or NumberOrNil(f.inventoryType)) then
			return false
		end
	end
	return true
end

-- True when a kept tree is usable: at least one category, every node well formed, and every category with its subCategories.
local function ValidTree(tree)
	if type(tree) ~= "table" or #tree == 0 then
		return false
	end
	for i = 1, #tree do
		local c = tree[i]
		if not ValidChild(c) or type(c.subCategories) ~= "table" then
			return false
		end
		for j = 1, #c.subCategories do
			if not ValidChild(c.subCategories[j]) then
				return false
			end
		end
	end
	return true
end

-- One line per node of a tree (id, name, implicitFilter, filters): two trees with the same key are the same tree.
local function NodeKey(node)
	local parts = { tostring(node.id), tostring(node.name), tostring(node.implicitFilter) }
	for i = 1, #node.filters do
		local f = node.filters[i]
		parts[#parts + 1] = tostring(f.classID) .. "/" .. tostring(f.subClassID) .. "/" .. tostring(f.inventoryType)
	end
	return table.concat(parts, "|")
end

local function TreeKey(tree)
	local parts = {}
	for i = 1, #tree do
		parts[#parts + 1] = NodeKey(tree[i])
		for j = 1, #tree[i].subCategories do
			parts[#parts + 1] = ">" .. NodeKey(tree[i].subCategories[j])
		end
	end
	return table.concat(parts, "\n")
end

--- Keeps the client's category tree for the browse mode, when it changed: a copy tagged with the client language and build,
--- written through Config.SetCategoryCopy. An empty tree, or one the stored copy already holds, writes nothing.
---@param tree table[] Query.GetCategories() while a house is open
---@param locale string the client language (BrowseIndex.ClientTag)
---@param build string the client build (BrowseIndex.ClientTag)
---@return boolean written
function BrowseIndex.KeepCategoryTree(tree, locale, build)
	local copy = BrowseIndex.CopyCategoryTree(tree)
	if not ValidTree(copy) then
		return false
	end
	locale, build = locale or "", build or ""
	local stored = Agio.Config.GetCategoryCopy()
	if type(stored) == "table" and stored.locale == locale and stored.build == build and ValidTree(stored.tree)
		and TreeKey(stored.tree) == TreeKey(copy) then
		return false
	end
	Agio.Config.SetCategoryCopy({ locale = locale, build = build, tree = copy })
	Agio.Log("info", "ah", "browse.categories.kept", "The client's category tree is kept for the browse mode", {
		categories = #copy, locale = locale, build = build,
	})
	return true
end

--- The kept tree of this client language: the same build first, else another build of the same language. A different language
--- is never used. A stored copy that is damaged (not tagged, or not a usable tree) is ignored and logged once per session.
---@param locale string
---@param build string
---@return table[]|nil tree the stored tree (plain tables; the caller does not change it)
---@return string|nil source "kept" (same build) or "kept_build" (another build)
function BrowseIndex.ReadKeptCategoryTree(locale, build)
	local stored = Agio.Config.GetCategoryCopy()
	if stored == nil then
		return nil, nil
	end
	if type(stored) ~= "table" or type(stored.locale) ~= "string" or type(stored.build) ~= "string" or not ValidTree(stored.tree) then
		if not copyDamageLogged then
			copyDamageLogged = true
			Agio.Log("warn", "ah", "browse.categories.damaged", "The kept category tree is damaged: it is ignored", {})
		end
		return nil, nil
	end
	if stored.locale ~= (locale or "") then
		return nil, nil
	end
	return stored.tree, stored.build == (build or "") and "kept" or "kept_build"
end

--- The category tree of the browse mode: the client's own tree when this session has it (live), else the kept copy of the same
--- language (the same build, or another build of it), else the tree the index builds (the fallback before the first visit).
---@param live table[] the client's tree now (Query.GetCategories; empty before a house has loaded)
---@param locale string
---@param build string
---@param fallback fun(): table[] builds the tree from the index
---@return table[] tree
---@return string source "live" | "kept" | "kept_build" | "index"
function BrowseIndex.PickCategoryTree(live, locale, build, fallback)
	if type(live) == "table" and #live > 0 then
		return live, "live"
	end
	local kept, source = BrowseIndex.ReadKeptCategoryTree(locale, build)
	if kept then
		return kept, source or "kept"
	end
	return fallback(), "index"
end

-- Ids a browse list waits for: an item of the favourites or of a buy list whose name the client has not loaded yet. Want
-- requests it; the refresh after its name arrives lists it (BROWSE_INDEX_CHANGED).
local wanted = {}

--- Asks for the name of an item a browse list shows or keeps (a favourite, a buy list row) and remembers it until the name
--- arrives. Nothing is listed meanwhile.
---@param id number
function BrowseIndex.Want(id)
	local itemID = tonumber(id)
	if not itemID or itemID <= 0 then
		return
	end
	if Agio.ItemInfo and Agio.ItemInfo.Request then
		Agio.ItemInfo.Request(itemID)
	end
	wanted[itemID] = true
end

--- True while an item waits for its name (Want, and the name has not arrived).
---@param id number
---@return boolean
function BrowseIndex.IsWanted(id)
	return wanted[tonumber(id) or -1] == true
end

--- The wanted ids whose name `read` gives now are no longer wanted (the refresh calls it after the client's answers).
---@param read fun(id: integer): string|nil, integer|nil, integer|nil
---@return integer arrived how many names arrived
function BrowseIndex.ResolveWanted(read)
	local arrived = 0
	for id in pairs(wanted) do
		if read(id) then
			wanted[id] = nil
			arrived = arrived + 1
		end
	end
	return arrived
end

local building = nil -- the build in frames: { keys, read, entries, byId, missing, named, i, t0, cancelled, onDone, browse }
local joinArmed = false -- a join of the items learned since is scheduled
local joining = nil -- the join in frames: { index, keys, i, added, newMissing, cancelled }
local joinWanted = false -- the known keys may hold items the index has not read yet (a price event came since its last read)
-- The category counts, by rule ("live" and "browse" every named item, "quoted" the ones an accept function lets in): each is
-- { index, named, sig, counts, done, job }. Apart, so a normal and a browse view never cancel each other's pass.
local countsStates = {}
local longestSliceMs = 0 -- the longest slice of frames the index spent since ResetSliceStats (for the browse.open log)
local houseKey = nil -- the realm the index was read in
local PREWARM_KEYS = 150
local PREWARM_MS = 4
local COUNT_MS = 4
local COUNT_ITEMS = 150 -- the most entries a count slice reads, whatever the clock says
local JOIN_DELAY_SEC = 5

-- The budget check of the browse slices. One helper for every browse job: KnownBrowse's (CONVERT_MS is its budget).
---@return boolean overBudget true once budgetMs have passed since t0 (NowMs)
local function OverBudget(t0, budgetMs)
	local KB = Agio.MODULES and Agio.MODULES.KnownBrowse
	if KB and KB.OverBudget then
		return KB.OverBudget(t0, budgetMs)
	end
	return NowMs() - t0 >= budgetMs
end

-- Records the length of one slice of frames: the longest one is what the browse.open log reports.
local function RecordSlice(t0)
	local ms = NowMs() - t0
	if ms > longestSliceMs then
		longestSliceMs = ms
	end
end

-- Adds one item key to a target that holds entries, byId, missing and named (a build or the current index): the name is read
-- now, or the id waits for it. Returns the new entry, nil when the key is not a new item.
local function AddKey(target, key, read)
	local id = Agio.ItemKey and Agio.ItemKey.ToID and Agio.ItemKey.ToID(key) or nil
	if not id or id <= 0 or target.byId[id] then
		return nil
	end
	local name, classID, subClassID = read(id)
	local entry = {
		id = id,
		key = "i:" .. tostring(id),
		name = name,
		folded = name and Fold(name) or nil,
		classID = classID,
		subClassID = subClassID,
	}
	target.entries[#target.entries + 1] = entry
	target.byId[id] = entry
	if name then
		target.named = target.named + 1
	else
		target.missing[#target.missing + 1] = id
	end
	return entry
end

local function FinishBuild(job)
	if job.cancelled then
		return
	end
	while job.i <= #job.keys do
		AddKey(job, job.keys[job.i], job.read)
		job.i = job.i + 1
	end
	current = {
		entries = job.entries,
		byId = job.byId,
		missing = job.missing,
		count = #job.entries,
		named = job.named,
		buildMs = math.floor(NowMs() - job.t0 + 0.5),
		readKeys = job.keys,
		readCount = #job.keys,
	}
	if building == job then
		building = nil
	end
	if Agio.Log then
		Agio.Log("info", "ah", "browse.index.ready", "Browse index built", {
			items = current.count,
			named = current.named,
			missing = #current.missing,
			longestSliceMs = longestSliceMs,
			browse = job.browse == true,
		}, current.buildMs)
	end
	-- A price event that came while the frames built the index read the keys before it: they join now.
	if joinWanted then
		BrowseIndex.StartJoin("built")
	end
	if #current.missing > 0 and Agio.ItemInfo and Agio.ItemInfo.RequestSpread then
		Agio.ItemInfo.RequestSpread(current.missing)
	end
end

--- Starts building the browse index in small frame chunks (PREWARM_KEYS / PREWARM_MS). Calls onDone when it is ready, or when
--- it is cancelled. `opts.browse` marks a build the browse window started: CancelBrowseWork stops it when the window closes.
---@param onDone? fun()
---@param opts? { browse: boolean|nil }
function BrowseIndex.StartPrewarm(onDone, opts)
	if current then
		if onDone then onDone() end
		return
	end
	if building then
		if onDone then
			local prev = building.onDone
			building.onDone = function()
				if prev then prev() end
				onDone()
			end
		end
		return
	end
	local timer = _G.C_Timer
	if not (timer and type(timer.After) == "function") then
		BrowseIndex.Get()
		if onDone then onDone() end
		return
	end
	local keys = KnownKeys()
	joinWanted = false
	local job = {
		keys = keys,
		read = BrowseIndex.ReadKnown,
		entries = {},
		byId = {},
		missing = {},
		named = 0,
		i = 1,
		t0 = NowMs(),
		cancelled = false,
		onDone = onDone,
		browse = opts ~= nil and opts.browse == true,
	}
	building = job
	local function Step()
		if job.cancelled or current then
			if building == job then building = nil end
			if job.onDone then job.onDone() end
			return
		end
		local chunkT0 = NowMs()
		local processed = 0
		while job.i <= #job.keys do
			AddKey(job, job.keys[job.i], job.read)
			job.i = job.i + 1
			processed = processed + 1
			if processed >= PREWARM_KEYS or OverBudget(chunkT0, PREWARM_MS) then
				break
			end
		end
		RecordSlice(chunkT0)
		if job.i > #job.keys then
			FinishBuild(job)
			if job.onDone then job.onDone() end
			return
		end
		timer.After(0, Step)
	end
	timer.After(0, Step)
end

--- The index of the browse mode, built now if it is missing (synchronous: for the offline tests and the QA session only; the
--- window uses Peek and StartPrewarm, so no frame builds the index at once).
---@return table index
function BrowseIndex.Get()
	if current then
		return current
	end
	if building then
		FinishBuild(building)
		if current then
			return current
		end
	end
	local keys = KnownKeys()
	joinWanted = false
	current = BrowseIndex.Build(keys, BrowseIndex.ReadKnown)
	current.readKeys, current.readCount = keys, #keys
	if #current.missing > 0 and Agio.ItemInfo and Agio.ItemInfo.RequestSpread then
		Agio.ItemInfo.RequestSpread(current.missing)
	end
	return current
end

--- The index if it is built, else nil. Never builds it: a window that needs it waits for StartPrewarm's onDone.
---@return table|nil index
function BrowseIndex.Peek()
	return current
end

-- The name search of the browse window (its text box): the same rule as Agio.ItemMatch (";" separates the parts, a part is
-- a substring of the name, case and accents ignored). The names are folded once and kept on their entry (searchKey).
BrowseIndex.SEARCH_SLICE = 400 -- entries read per frame: a search over a full catalogue never holds a frame for long
local nameSearch = nil -- the running search: { index, parts, i, hits, cancelled, onDone }

local function SearchKey(entry)
	if entry.searchKey == nil then
		local matcher = Agio.ItemMatch
		entry.searchKey = (matcher.NormalizeWide and matcher.NormalizeWide(entry.name)) or matcher.Normalize(entry.name)
	end
	return entry.searchKey
end

local function KeyMatches(key, parts, allowFuzzy)
	local matcher = Agio.ItemMatch
	if matcher.MatchesWideFolded and parts.hasFuzzy ~= nil then
		return matcher.MatchesWideFolded(key, parts, allowFuzzy)
	end
	for i = 1, #parts do
		if key:find(parts[i], 1, true) ~= nil then
			return true
		end
	end
	return false
end

--- Cancels the running name search, if any: its onDone is not called.
function BrowseIndex.CancelNameSearch()
	if nameSearch then
		nameSearch.cancelled = true
		nameSearch = nil
	end
end

--- Lists the named entries of `index` whose name matches `query` (at most `limit`, in index order), in slices of
--- SEARCH_SLICE entries, one frame each. onDone(hits) runs when the search ends; a new search or CancelNameSearch ends this one
--- without calling it. Nothing is asked of the client: the index holds the names. An empty query matches nothing.
---@param index table
---@param query string
---@param onDone fun(hits: table[])
---@param limit? integer defaults to MAX_RESULTS
function BrowseIndex.StartNameSearch(index, query, onDone, limit)
	local cap = math.max(1, math.floor(tonumber(limit) or BrowseIndex.MAX_RESULTS))
	BrowseIndex.CancelNameSearch()
	local matcher = Agio.ItemMatch
	local parts = (matcher.ParseWide and matcher.ParseWide(query)) or matcher.Parse(query)
	if not index or #parts == 0 then
		onDone({})
		return
	end
	local job = { index = index, parts = parts, i = 1, hits = {}, fuzzyPass = false, cancelled = false, onDone = onDone }
	nameSearch = job
	local function Finish()
		if nameSearch == job then
			nameSearch = nil
		end
		job.onDone(job.hits)
	end
	local timer = _G.C_Timer
	local function Step()
		if job.cancelled then
			return
		end
		local read = 0
		while job.i <= #index.entries and #job.hits < cap do
			local entry = index.entries[job.i]
			job.i = job.i + 1
			read = read + 1
			if entry.name and KeyMatches(SearchKey(entry), job.parts, job.fuzzyPass) then
				job.hits[#job.hits + 1] = entry
			end
			if read >= BrowseIndex.SEARCH_SLICE then
				break
			end
		end
		if job.i > #index.entries or #job.hits >= cap then
			-- Run a sliced fuzzy fallback pass only when the normal pass found nothing.
			if #job.hits == 0 and not job.fuzzyPass and job.parts.hasFuzzy then
				job.fuzzyPass = true
				job.i = 1
			else
				Finish()
				return
			end
		end
		if timer and type(timer.After) == "function" then
			timer.After(0, Step)
		else
			Step()
		end
	end
	Step()
end

--- Drops the index: the next Get builds it again. Only for what changes every item's data: the language (its names), another
--- realm. A new browse session keeps the index (it joins what was learned since, see StartJoin).
---@param reason string why it is dropped, for the log
function BrowseIndex.Invalidate(reason)
	if building then
		building.cancelled = true
		building = nil
	end
	if joining then
		joining.cancelled = true
		joining = nil
	end
	joinWanted = false
	if current then
		Agio.Log("debug", "ah", "browse.index.invalidated", "Browse index dropped", { reason = reason or "unknown" })
	end
	current = nil
	countsStates = {}
end

--- The realm the browse window is open in. The index holds the items of one realm: another realm drops it.
---@param key string|nil the house key (Agio.AH.PlayerHouseKey)
function BrowseIndex.EnsureRealm(key)
	if key == nil then
		return
	end
	if houseKey ~= nil and houseKey ~= key then
		BrowseIndex.Invalidate("realm")
	end
	houseKey = key
end

--- Adds the items learned since the index last read the known keys (new prices, a scan, a pricebook update). It runs
--- whatever window is open: the Buy tab counts its header and its categories from the index too, and a scan that ends
--- with the window shut is counted when it opens. A burst of events makes one join, JOIN_DELAY_SEC after the first one;
--- one join runs at a time, and an event that comes during a join makes one more pass when it ends. The keys are read in
--- slices of frames, only the new items are read, and the window is told once at the end of a pass that added items.
--- Nothing is read when the known keys are the list the index read last.
---@param reason string why it joins, for the log
function BrowseIndex.StartJoin(reason)
	joinWanted = true
	if not current or joinArmed or joining then
		return
	end
	-- A price update of known items sends the same keys: nothing to join, so no timer and no pass (issue #154).
	local known = KnownKeys()
	if known == current.readKeys and #known == current.readCount then
		joinWanted = false
		return
	end
	local timer = _G.C_Timer
	if not (timer and type(timer.After) == "function") then
		return
	end
	joinArmed = true
	timer.After(JOIN_DELAY_SEC, function()
		joinArmed = false
		local index = current
		if not index then
			joinWanted = false
			return
		end
		local keys = KnownKeys()
		joinWanted = false
		if keys == index.readKeys and #keys == index.readCount then
			return
		end
		index.readKeys, index.readCount = keys, #keys
		local job = { keys = keys, i = 1, added = 0, newMissing = {}, cancelled = false }
		joining = job
		local function Step()
			if job.cancelled or current ~= index then
				if joining == job then joining = nil end
				return
			end
			local chunkT0 = NowMs()
			local processed = 0
			while job.i <= #keys do
				local entry = AddKey(index, keys[job.i], BrowseIndex.ReadKnown)
				if entry then
					job.added = job.added + 1
					if not entry.name then
						job.newMissing[#job.newMissing + 1] = entry.id
					end
				end
				job.i = job.i + 1
				processed = processed + 1
				if processed >= PREWARM_KEYS or OverBudget(chunkT0, PREWARM_MS) then
					break
				end
			end
			RecordSlice(chunkT0)
			if job.i <= #keys then
				timer.After(0, Step)
				return
			end
			joining = nil
			index.count = #index.entries
			if job.added > 0 then
				index._catCache = nil
				countsStates = {}
				if #job.newMissing > 0 and Agio.ItemInfo and Agio.ItemInfo.RequestSpread then
					Agio.ItemInfo.RequestSpread(job.newMissing)
				end
				Agio.Log("debug", "ah", "browse.index.joined", "Browse index joined the items learned since", {
					added = job.added, items = index.count, known = #keys, reason = reason or "unknown",
				})
				if Agio.Events and Agio.Events.Emit then
					Agio.Events.Emit("BROWSE_INDEX_CHANGED", job.added)
				end
			end
			if joinWanted then
				BrowseIndex.StartJoin("again")
			end
		end
		timer.After(0, Step)
	end)
end

--- The category counts: every node of the tree (nodes = { { key, filters, all }, ... }) is counted in one sliced pass over
--- the index, an item once per node. Returns the counts (by node key) once the pass is done, else nil while it runs (onDone
--- then). The pass starts again when the names change (index.named), `cacheTag` changes or the nodes do; nothing is counted
--- again on each draw. When `accept` is given, it runs only after a node matches the entry, at most once per entry.
---@param index table|nil
---@param nodes table[]
---@param onDone fun()|nil
---@param accept? fun(entry: table): boolean
---@param cacheTag? string
---@return table<string, integer>|nil counts
function BrowseIndex.CountNodes(index, nodes, onDone, accept, cacheTag)
	if not index then
		return nil
	end
	local keys = {}
	for i = 1, #nodes do
		keys[i] = nodes[i].key
	end
	local sig = tostring(cacheTag or "") .. "\n" .. table.concat(keys, "\n")
	local rule = accept and "quoted" or cacheTag or "all"
	local st = countsStates[rule]
	if st and st.index == index and st.named == index.named and st.sig == sig then
		if st.done then
			return st.counts
		end
		return nil
	end
	if st and st.job then
		st.job.cancelled = true
	end
	local counts = {}
	for i = 1, #nodes do
		counts[nodes[i].key] = 0
	end
	local state = { index = index, named = index.named, sig = sig, counts = counts, done = false }
	local job = { entries = index.entries, n = #index.entries, i = 1, cancelled = false }
	state.job = job
	countsStates[rule] = state
	local timer = _G.C_Timer
	local function Slice()
		if job.cancelled or countsStates[rule] ~= state then
			return true
		end
		local chunkT0 = NowMs()
		local processed = 0
		while job.i <= job.n do
			local entry = job.entries[job.i]
			if entry.name then
				local accepted = accept == nil and true or nil
				for k = 1, #nodes do
					local node = nodes[k]
					if node.all or (node.filters and BrowseIndex.InFilters(entry, node.filters)) then
						if accept and accepted == nil then
							accepted = accept(entry) and true or false
						end
						if accepted then
							counts[node.key] = counts[node.key] + 1
						end
					end
				end
			end
			job.i = job.i + 1
			processed = processed + 1
			if processed >= COUNT_ITEMS or OverBudget(chunkT0, COUNT_MS) then
				break
			end
		end
		RecordSlice(chunkT0)
		if job.i <= job.n then
			return false
		end
		state.done = true
		state.job = nil
		if onDone then
			onDone()
		end
		return true
	end
	if timer and type(timer.After) == "function" then
		local function Run()
			if not Slice() then
				timer.After(0, Run)
			end
		end
		timer.After(0, Run)
	else
		while not Slice() do
		end
	end
	return nil
end

--- Stops the work the browse window started: its build and the category count. Called when the window closes and when a real
--- auction house opens. The index itself is kept, and so is the join: it also serves the Buy tab, so it runs on. A build another
--- part of the addon started (the prewarm at login) runs on too.
---@param reason string why, for the log
---@return integer stopped how many jobs were stopped
function BrowseIndex.CancelBrowseWork(reason)
	local stopped = {}
	if building and building.browse then
		local cancelled = building
		cancelled.cancelled = true
		building = nil
		local done = cancelled.onDone
		cancelled.onDone = nil
		if done then
			done()
		end
		stopped[#stopped + 1] = "build"
	end
	local counting = false
	for rule, state in pairs(countsStates) do
		if state.job then
			state.job.cancelled = true
			countsStates[rule] = nil
			counting = true
		end
	end
	if counting then
		stopped[#stopped + 1] = "counts"
	end
	if #stopped > 0 then
		Agio.Log("info", "ah", "browse.index.cancelled", "Browse index work stopped", {
			reason = reason or "unknown", stopped = table.concat(stopped, ","),
		})
	end
	return #stopped
end

--- The longest slice of frames the index spent since ResetSliceStats, in ms.
---@return number
function BrowseIndex.LongestSliceMs()
	return longestSliceMs
end

function BrowseIndex.ResetSliceStats()
	longestSliceMs = 0
end

-- The items learned since the index was built join it (a scan, a pricebook update); a pricebook publish is the same.
if Agio.Events and Agio.Events.On then
	local contracts = Agio.Contracts and Agio.Contracts.EVENTS or {}
	Agio.Events.On(contracts.HOUSE_PRICES_UPDATED or "HOUSE_PRICES_UPDATED", function()
		BrowseIndex.StartJoin("prices")
	end)
	Agio.Events.On(contracts.PRICEBOOK_PUBLISHED or "PRICEBOOK_PUBLISHED", function()
		BrowseIndex.StartJoin("pricebook")
	end)
end

--- True while an index is built (nothing is built until the browse mode asks for it).
---@return boolean
function BrowseIndex.IsBuilt()
	return current ~= nil
end

-- Refreshes the names once per NAME_REFRESH_SEC while requested names arrive, and tells the browse mode when some did.
local function ScheduleNameRefresh()
	if refreshArmed then
		return
	end
	local timer = _G.C_Timer
	if not (timer and type(timer.After) == "function") then
		return
	end
	refreshArmed = true
	timer.After(BrowseIndex.NAME_REFRESH_SEC, function()
		refreshArmed = false
		local arrived = BrowseIndex.ApplyNames() + BrowseIndex.ResolveWanted(BrowseIndex.ReadKnown)
		if arrived > 0 then
			if current then
				current._catCache = nil
			end
			if Agio.Events and Agio.Events.Emit then
				Agio.Log("debug", "ah", "browse.index.names", "Browse index names arrived", { arrived = arrived })
				Agio.Events.Emit("BROWSE_INDEX_CHANGED", arrived)
			end
		end
	end)
end

-- A language change drops the index: its names were read in the language of the build. The browse list on screen is drawn
-- again from the new index (BROWSE_INDEX_CHANGED).
if Agio.Events and Agio.Events.On then
	local langEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED) or "LANGUAGE_CHANGED"
	Agio.Events.On(langEvent, function()
		BrowseIndex.Invalidate("language")
		if Agio.Events.Emit then
			Agio.Events.Emit("BROWSE_INDEX_CHANGED", 0)
		end
	end)
end

-- An item the index is waiting for answered: its name is refreshed soon after (the answer is stored by the client).
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ITEM_DATA_LOAD_RESULT", function(_, itemID)
		local id = tonumber(itemID) or -1
		local entry = current and current.byId[id]
		if (entry and not entry.name) or wanted[id] then
			ScheduleNameRefresh()
		end
	end)
end

--- Offline tests: forgets the index and the pending refresh.
function BrowseIndex.ResetForTests()
	if building then
		building.cancelled = true
		building = nil
	end
	if joining then
		joining.cancelled = true
		joining = nil
	end
	current = nil
	countsStates = {}
	joinArmed = false
	refreshArmed = false
	wanted = {}
	copyDamageLogged = false
	houseKey = nil
	longestSliceMs = 0
end
