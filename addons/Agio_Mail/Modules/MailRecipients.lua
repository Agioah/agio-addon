-- Pure recipient logic for the Mail panel: the account's character registry, who can receive mail from the
-- current character, ordering, the recipient autocomplete and the friend picker model.
-- Nothing here reads WoW globals, so the offline tests (tests/mail_recipients.lua) run it as it is.
-- The WoW reads (character, friends, guild) live in Modules/MailContacts.lua.

local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local MR = {}
Agio.MODULES.MailRecipients = MR

MR.RECENTS_MAX = 8
MR.AUTOCOMPLETE_MIN_CHARS = 2
MR.AUTOCOMPLETE_MAX = 6

local FACTION_BY_TOKEN = {
	alliance = "Alliance", horde = "Horde",
	alianza = "Alliance", horda = "Horde",
}

-- Case and accent folding shared with the item matcher, so "Jose" finds "José".
---@param str any
---@return string
local function Fold(str)
	return Agio.Strings.Fold(tostring(str or "")) or ""
end
MR.Fold = Fold

---@param str any
---@return string|nil trimmed text, or nil when empty or not text
function MR.Clean(str)
	if type(str) ~= "string" then
		return nil
	end
	local s = str:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then
		return nil
	end
	return s
end

---@param faction any
---@return string|nil "Alliance" or "Horde"; nil for Neutral or anything unknown
function MR.NormalizeFaction(faction)
	local s = MR.Clean(faction)
	return s and FACTION_BY_TOKEN[s:lower()] or nil
end

-- WoW Forever names a realm with its ruleset at the end ("TESTREALM EU5 Realm 7 PvE"). Every realm of one
-- ruleset shares mail, so the key is the ruleset ("pve"). Elsewhere the key is the realm name without spaces.
---@param realm any
---@return boolean
function MR.IsRulesetRealm(realm)
	local r = MR.Clean(realm)
	return r ~= nil and r:match("Realm%s*%d+%s*(%a+)$") ~= nil
end

---@param realm any
---@return string|nil realmKey
function MR.RealmKey(realm)
	local core = Agio.Characters
	if core and type(core.NormalizeRealmKey) == "function" then
		return core.NormalizeRealmKey(realm)
	end
	return nil
end

-- Realm keys reachable from a realm: its own and the connected ones.
---@param ownKey string
---@param connectedRealms string[]|nil
---@return table<string, boolean>
function MR.ConnectedKeys(ownKey, connectedRealms)
	local set = {}
	if ownKey then
		set[ownKey] = true
	end
	if type(connectedRealms) == "table" then
		for i = 1, #connectedRealms do
			local key = MR.RealmKey(connectedRealms[i])
			if key then
				set[key] = true
			end
		end
	end
	return set
end

-- Whether mail from `me` can reach `other`. Both are character-like tables { name, realmKey, faction, far };
-- a string is accepted as a typed address ("Name", "Name-Realm", "Name - Realm"). The canonical identity,
-- self check, faction and realm rules live in the Core (Agio.Characters); this module only adapts the mail
-- options to that contract.
--   opts.connected  set of realm keys reachable from me's realm (own key included)
--   opts.lenient    for names read from the game (friends, guild): an unknown faction or realm is allowed,
--                   a known mismatch never is. Stored characters are strict: unknown means not reachable.
-- Returns true, or false and the reason.
---@param me table|nil the sending character (nil: Agio.Characters.CanMailTo uses the current one; without it the answer is "no_data")
---@param other table|string|nil
---@param opts table|nil
---@return boolean, string|nil
function MR.CanMail(me, other, opts)
	opts = type(opts) == "table" and opts or {}
	local core = Agio.Characters
	if core and type(core.CanMailTo) == "function" then
		return core.CanMailTo(other, {
			me = me,
			connected = opts.connected or opts.mailConnected,
			lenient = opts.lenient,
			allowUnknownFaction = opts.allowUnknownFaction,
		})
	end
	return false, "no_data"
end

--- Canonical target identity (Core-backed).
---@param target string|table|nil
---@return table|nil
function MR.TargetRecord(target)
	local core = Agio.Characters
	if core and type(core.NormalizeIdentity) == "function" then
		return core.NormalizeIdentity(target)
	end
	return nil
end

--- True when the target is the connected character in any supported spelling.
---@param target string|table|nil
---@param me table|nil
---@return boolean
function MR.IsSelfRecipient(target, me)
	local core = Agio.Characters
	if core and type(core.IsSelf) == "function" then
		return core.IsSelf(target, me)
	end
	return false
end

-- Battle.net and in-game friends (and guild members) that `me` can mail: read from the game, so lenient.
-- Online first, then most recently seen, then name.
---@param list table[]
---@param me table
---@param opts table|nil  { connected = set }
---@return table[]
function MR.Friends(list, me, opts)
	local lenientOpts = { connected = opts and opts.connected, lenient = true }
	local out = {}
	local seenNames = {}
	for i = 1, #(list or {}) do
		local f = list[i]
		local key = type(f) == "table" and MR.Clean(f.name) and Fold(f.name)
		if key and not seenNames[key] and MR.CanMail(me, f, lenientOpts) then
			seenNames[key] = true
			out[#out + 1] = f
		end
	end
	table.sort(out, function(a, b)
		local oa, ob = a.online == true, b.online == true
		if oa ~= ob then
			return oa
		end
		local sa, sb = a.seen or 0, b.seen or 0
		if sa ~= sb then
			return sa > sb
		end
		return Fold(a.name) < Fold(b.name)
	end)
	return out
end

-- Guild members who are online, other than `me`, by name.
---@param list table[]
---@param me table
---@return table[]
function MR.OnlineGuild(list, me)
	local out = {}
	for i = 1, #(list or {}) do
		local g = list[i]
		if type(g) == "table" and g.online == true and MR.CanMail(me, g, { lenient = true }) then
			out[#out + 1] = g
		end
	end
	table.sort(out, function(a, b)
		return Fold(a.name) < Fold(b.name)
	end)
	return out
end

-- Recent recipients, most recent first, without repeats and capped. Names only; `names` is the stored list.
---@param list string[]|nil
---@param name any
---@param max integer|nil
---@return string[] a new list
function MR.PushRecent(list, name, max)
	local clean = MR.Clean(name)
	if not clean then
		return list or {}
	end
	local cap = max or MR.RECENTS_MAX
	local low = Fold(clean)
	local out = { clean }
	local items = list or {}
	for i = 1, #items do
		local v = MR.Clean(items[i])
		if v and Fold(v) ~= low and #out < cap then
			out[#out + 1] = v
		end
	end
	return out
end

-- The recents as picker items. `known` maps Fold(name) to an item with class, level and online, when the
-- game has it right now; a recent recipient without a known character still shows by name.
-- `me` (optional) excludes the connected character even when an old SavedVariables entry contains it.
---@param names string[]|nil
---@param known table|nil
---@param me table|nil
---@return table[]
function MR.RecentItems(names, known, me)
	local out = {}
	local items = names or {}
	for i = 1, #items do
		local name = MR.Clean(items[i])
		if name and not (me and MR.IsSelfRecipient(name, me)) then
			local k = known and known[Fold(name)]
			out[#out + 1] = {
				name = name,
				source = "recent",
				class = k and k.class or nil,
				level = k and k.level or nil,
				online = k and k.online or nil,
			}
		end
	end
	return out
end

-- Whether `query` matches `name` at the start of the name or of one of its words. Returns 1 for a prefix
-- match, 2 for a word-start match, nil for none.
---@param name any
---@param query any
---@return integer|nil
function MR.MatchRank(name, query)
	local q = Fold(MR.Clean(query) or "")
	if q == "" then
		return nil
	end
	local n = Fold(MR.Clean(name) or "")
	if n:sub(1, #q) == q then
		return 1
	end
	local spaced = " " .. n:gsub("[%-_]", " ")
	if spaced:find(" " .. q, 1, true) then
		return 2
	end
	return nil
end

-- Autocomplete for the recipient box. `sources` = { alts = {...}, friends = {...}, recents = {...} } in that
-- priority; each item has a name. Needs MR.AUTOCOMPLETE_MIN_CHARS letters. Prefix matches rank before word-start
-- matches, then the source priority, and a name appears once.
---@param sources table
---@param query any
---@param limit integer|nil
---@return table[]
function MR.Suggest(sources, query, limit)
	local clean = MR.Clean(query)
	if not clean or #Fold(clean) < MR.AUTOCOMPLETE_MIN_CHARS then
		return {}
	end
	local candidates = {}
	local order = 0
	local lists = { sources and sources.alts, sources and sources.friends, sources and sources.recents }
	for sourceIndex = 1, 3 do
		local list = lists[sourceIndex] or {}
		for i = 1, #list do
			local item = list[i]
			order = order + 1
			local rank = type(item) == "table" and MR.MatchRank(item.name, clean)
			if rank then
				candidates[#candidates + 1] = { item = item, rank = rank, source = sourceIndex, order = order }
			end
		end
	end
	table.sort(candidates, function(a, b)
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		if a.source ~= b.source then
			return a.source < b.source
		end
		return a.order < b.order
	end)
	local out, seen = {}, {}
	local max = limit or MR.AUTOCOMPLETE_MAX
	for i = 1, #candidates do
		local item = candidates[i].item
		local key = Fold(item.name)
		if not seen[key] then
			seen[key] = true
			out[#out + 1] = item
			if #out >= max then
				break
			end
		end
	end
	return out
end

-- Arranges the picker sections: favorites first (FAVORITOS), the other sections after, each name once
-- (the first section that lists it wins). Hidden names are dropped, or kept and flagged when
-- opts.showHidden is on. opts: favorites / hidden = sets keyed by the folded name.
---@param sections table[]
---@param opts table|nil
---@return table[]
function MR.Arrange(sections, opts)
	local cfg = type(opts) == "table" and opts or {}
	local fav = type(cfg.favorites) == "table" and cfg.favorites or {}
	local hid = type(cfg.hidden) == "table" and cfg.hidden or {}
	local seen = {}
	local favItems = {}
	local out = {}
	for s = 1, #(sections or {}) do
		local sec = sections[s]
		local items = {}
		for i = 1, #(sec.items or {}) do
			local item = sec.items[i]
			local k = Fold(item.name)
			if k ~= "" and not seen[k] then
				local isHidden = hid[k] == true
				if not isHidden or cfg.showHidden == true then
					seen[k] = true
					local copy = {}
					for key, v in pairs(item) do
						copy[key] = v
					end
					copy.hidden = isHidden
					copy.favorite = fav[k] == true
					if copy.favorite then
						favItems[#favItems + 1] = copy
					else
						items[#items + 1] = copy
					end
				end
			end
		end
		out[#out + 1] = { key = sec.key, title = sec.title, items = items }
	end
	-- The favorites keep the order of the sections (alts, recents, friends, guild), as the prototype lists them.
	table.insert(out, 1, { key = "favorites", title = cfg.favoritesTitle or "FAVORITOS", items = favItems })
	return out
end

-- The friend picker model. `sections` = { { key, title, items }, ... }, shown in that order. The query filters
-- every section by a case- and accent-insensitive substring of the name; sections left empty are hidden.
local Picker = {}
Picker.__index = Picker

---@param sections table[]|nil
---@return table picker
function MR.NewPicker(sections)
	return setmetatable({ sections = sections or {}, query = "" }, Picker)
end

---@param query any
function Picker:SetQuery(query)
	self.query = MR.Clean(query) or ""
end

-- Rows to draw: { kind = "header", title, key } and { kind = "item", item, key }.
---@return table[]
function Picker:Rows()
	local q = Fold(self.query)
	local rows = {}
	for s = 1, #self.sections do
		local sec = self.sections[s]
		local matched = {}
		for i = 1, #(sec.items or {}) do
			local item = sec.items[i]
			if q == "" or Fold(item.name):find(q, 1, true) then
				matched[#matched + 1] = item
			end
		end
		if #matched > 0 then
			rows[#rows + 1] = { kind = "header", title = sec.title, key = sec.key }
			for i = 1, #matched do
				rows[#rows + 1] = { kind = "item", item = matched[i], key = sec.key }
			end
		end
	end
	return rows
end

-- The items only, in the order Rows gives them (Enter picks the first).
---@return table[]
function Picker:Items()
	local out = {}
	local rows = self:Rows()
	for i = 1, #rows do
		if rows[i].kind == "item" then
			out[#out + 1] = rows[i].item
		end
	end
	return out
end

-- Picks an item: fill(name) writes it into the recipient box. Returns the name, or nil for no usable item.
---@param item table|nil
---@param fill fun(name: string)|nil
---@return string|nil
function Picker:Choose(item, fill)
	local name = item and MR.Clean(item.name)
	if not name then
		return nil
	end
	self.selected = name
	if type(fill) == "function" then
		fill(name)
	end
	return name
end

return MR
