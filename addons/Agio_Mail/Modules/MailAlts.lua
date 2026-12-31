-- Pure rules of the Mail > Alts tab and of the "Repartir a mis alts" send (D18/D21): which account alt receives which bag item.
-- A rule is { alt, kind = "item" | "cat" | "text", v } and the priority is item > category > search > market alt.
-- The module also builds the shared plan, learns the items sent to a new account alt (dated counts in the last 30 days),
-- proposes rules from those counts and from the alt's profession, and stores the account state in Agio.db.mailAlts
-- (rules, dated send counts, ignored suggestions, market alt and market scope).
-- Nothing here reads WoW globals: the UI and MailFSM pass the account alts and bag items in.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Alts = {}
Agio.MODULES.MailAlts = Alts

Alts.COMPONENTS = { "Metal", "Hierba", "Tela", "Cuero", "Elemental", "Encantamiento", "Gema" }
Alts.CATEGORIES = { "Metal", "Hierba", "Tela", "Cuero", "Elemental", "Encantamiento", "Gema" }
Alts.MARKET_SCOPES = { "comp", "sell" }

local COMPONENT_SET = {}
for i = 1, #Alts.COMPONENTS do
	COMPONENT_SET[Alts.COMPONENTS[i]] = true
end

-- Profession -> trade good category (decisions D18/D21). Both the Spanish and the English client names and the skill line
-- ids are accepted so any shape the core character registry stores works.
Alts.PROF_CAT = {
	["Sastrería"] = "Tela", ["Sastreria"] = "Tela", ["Tailoring"] = "Tela",
	["Alquimia"] = "Hierba", ["Alchemy"] = "Hierba",
	["Herrería"] = "Metal", ["Herreria"] = "Metal", ["Blacksmithing"] = "Metal",
	["Peletería"] = "Cuero", ["Peleteria"] = "Cuero", ["Leatherworking"] = "Cuero",
	["Encantamiento"] = "Encantamiento", ["Enchanting"] = "Encantamiento",
	["Joyería"] = "Gema", ["Joyeria"] = "Gema", ["Jewelcrafting"] = "Gema",
}

local PROF_NAME_BY_SKILL = {
	[197] = "Sastrería",
	[171] = "Alquimia",
	[164] = "Herrería",
	[165] = "Peletería",
	[333] = "Encantamiento",
	[755] = "Joyería",
	[182] = "Herboristería",
	[202] = "Ingeniería",
	[393] = "Desuello",
	[186] = "Minería",
}

-- Item classes of the client (GetItemInfo, GetItemInfoInstant). The class and the subclass decide the category; the name
-- decides only where the class is unknown. Gems are class 3. Trade Goods are class 7, by subclass: 4 jewelcrafting,
-- 5 cloth, 6 leather, 7 metal and stone, 9 herb, 10 elemental, 12 enchanting. Subclass 8 (meat and cooking), 1-3 (parts,
-- explosives, devices) and any other class have no trade category. Subclass 11 (Other) holds gems too: there the name
-- decides only between a gem and nothing.
local CLASS_GEM = 3
local CLASS_TRADE_GOODS = 7
local SUBCLASS_OTHER = 11
local TRADE_SUBCLASS_CAT = {
	[4] = "Gema",
	[5] = "Tela",
	[6] = "Cuero",
	[7] = "Metal",
	[9] = "Hierba",
	[10] = "Elemental",
	[12] = "Encantamiento",
}

-- Gem names of the Other subclass (es and en, folded). Whole words only; pearls and dyes are not gems.
local GEM_WORDS = {
	"malaquita", "malachite", "ojo de tigre", "tigerseye", "gema", "gem", "shadowgem", "agata", "agate", "jade",
	"citrino", "citrine", "aguamarina", "aquamarine", "rubi", "ruby", "zafiro", "sapphire", "esmeralda", "emerald",
	"diamante", "diamond", "opalo", "opal", "piedra lunar", "moonstone",
}

-- Keywords of an item whose class is unknown (no catalog record and no client answer): whole words, in this order.
local NAME_KEYS = {
	{ cat = "Tela", words = { "cloth", "tela", "silk", "seda", "wool", "lana", "linen", "lino", "mageweave", "runecloth", "pano" } },
	{ cat = "Cuero", words = { "leather", "cuero", "hide", "pellejo", "skin", "piel" } },
	{ cat = "Metal", words = { "ore", "mena", "bar", "barra", "ingot", "lingote", "stone", "piedra", "metal", "hierro", "iron", "mithril", "mitril", "thorium", "torio", "arcanite", "arcanita", "cobre", "copper", "tin", "esta" } },
	{ cat = "Hierba", words = { "herb", "hierba", "leaf", "hoja", "root", "raiz", "petal", "petalo", "flower", "flor", "lotus", "loto", "weed", "mala hierba" } },
	{ cat = "Elemental", words = { "elemental", "mote", "particula", "earth", "tierra", "water", "agua", "fire", "fuego", "air", "aire", "wind", "viento" } },
	{ cat = "Encantamiento", words = { "dust", "polvo", "essence", "esencia", "shard", "esquirla", "crystal", "cristal", "enchant", "encantamiento", "rod", "varita" } },
	{ cat = "Gema", words = { "gem", "gema", "ruby", "rubi", "sapphire", "zafiro", "emerald", "esmeralda", "topaz", "topacio", "diamond", "diamante", "opal", "opalo", "pearl", "perla" } },
}

local DAY_SEC = 86400
Alts.SEND_WINDOW_DAYS = 30
Alts.SEND_WINDOW_SEC = 30 * DAY_SEC
Alts.SUGGEST_SENDS = 3

local function T(key, ...)
	if Agio.Strings and type(Agio.Strings.T) == "function" then
		return Agio.Strings.T("mail", key, ...)
	end
	return key
end

local function Fold(text)
	if Agio.ItemMatch and type(Agio.ItemMatch.Normalize) == "function" then
		return Agio.ItemMatch.Normalize(tostring(text or ""))
	end
	return tostring(text or ""):lower()
end

local function Trim(value)
	if type(value) ~= "string" then
		return ""
	end
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Now()
	return tonumber(Agio.Client.Time()) or 0
end

local function CatalogRecord(itemID)
	local Catalog = Agio.ItemCatalog
	if not Catalog or itemID == nil then
		return nil
	end
	local rec = nil
	if type(Catalog.Peek) == "function" then
		rec = Catalog.Peek(itemID)
	end
	if not rec and type(Catalog.Get) == "function" then
		rec = Catalog.Get(itemID)
	end
	return rec
end
Alts.CatalogRecord = CatalogRecord

-- Folded text with every run of other characters as one space, padded, so that a whole word sits between two spaces.
local function WordsOf(text)
	return " " .. (Fold(text):gsub("[^%w]+", " ")) .. " "
end

--- True when the word is one whole word of the text ("hoja" is in "Hoja de hierba", not in "Hojaplata").
---@param text any
---@param word string
---@return boolean
local function HasWord(text, word)
	if type(text) ~= "string" or text == "" then
		return false
	end
	return WordsOf(text):find(WordsOf(word), 1, true) ~= nil
end

-- A gem by its name (subclass Other only).
local function IsGemName(name)
	for i = 1, #GEM_WORDS do
		if HasWord(name, GEM_WORDS[i]) then
			return true
		end
	end
	return false
end

-- Category of a class and subclass of the client. The name is read only for subclass Other (a gem or nothing).
local function CategoryOfClass(classID, subclassID, name)
	if classID == CLASS_GEM then
		return "Gema"
	end
	if classID ~= CLASS_TRADE_GOODS then
		return nil
	end
	if subclassID == SUBCLASS_OTHER then
		return IsGemName(name) and "Gema" or nil
	end
	return TRADE_SUBCLASS_CAT[subclassID]
end

-- Category from the name alone: only for an item whose class is unknown (no record, no client answer).
local function NameCategory(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	for _, entry in ipairs(NAME_KEYS) do
		for _, word in ipairs(entry.words) do
			if HasWord(name, word) then
				return entry.cat
			end
		end
	end
	return nil
end

-- Class and subclass the client gives at once (GetItemInfoInstant, 6th and 7th values): no cache, no request.
---@param itemID any
---@return integer|nil classID
---@return integer|nil subclassID
local function InstantClass(itemID)
	local id = tonumber(itemID)
	local client = Agio.Client
	if not id or not client or type(client.Has) ~= "function" or not client.Has("GetItemInfoInstant") then
		return nil, nil
	end
	local ok, _, _, _, _, _, classID, subclassID = Agio.SafeCall("mail", "alts.instantClass", client.GetItemInfoInstant, id)
	if not ok then
		return nil, nil
	end
	return tonumber(classID), tonumber(subclassID)
end

--- Category of a stored ItemCatalog record ("Metal", "Hierba", "Tela", "Cuero", "Elemental", "Encantamiento" or "Gema").
--- A record without a class has no category: its name is never read.
---@param rec table|nil { name, classID, subclassID, equipLoc, ... }
---@return string|nil
function Alts.CategoryOfRecord(rec)
	if type(rec) ~= "table" then
		return nil
	end
	local classID = tonumber(rec.classID)
	if classID == nil then
		return nil
	end
	return CategoryOfClass(classID, tonumber(rec.subclassID), rec.name)
end

--- Category of an item: the catalog record's class, else the client's instant class, and the name only when the class
--- is unknown and there is no record. Accepts an item id, or a bag item table in place of the id.
---@param itemID any item id, or a bag item { itemID, name }
---@param rec table|nil a catalog record (the catalog is read when nil)
---@param name string|nil the item name (the bag name)
---@return string|nil
function Alts.CategoryOf(itemID, rec, name)
	local id = itemID
	if type(itemID) == "table" then
		id = itemID.itemID or itemID.id
		name = name or itemID.name
	end
	rec = rec or CatalogRecord(id)
	local classID, subclassID = nil, nil
	local shownName = name
	if type(rec) == "table" then
		classID = tonumber(rec.classID)
		subclassID = tonumber(rec.subclassID)
		if type(rec.name) == "string" and rec.name ~= "" then
			shownName = rec.name
		end
	end
	if classID == nil then
		classID, subclassID = InstantClass(id)
	end
	if classID ~= nil then
		return CategoryOfClass(classID, subclassID, shownName)
	end
	-- The class is unknown. A stored record is never judged by its name.
	if type(rec) == "table" then
		return nil
	end
	return NameCategory(name)
end

--- Name of an item for UI labels: the passed name, else the catalog, else "Item #id".
---@param itemID any
---@param fallbackName string|nil
---@return string
function Alts.ItemName(itemID, fallbackName)
	if type(fallbackName) == "string" and fallbackName ~= "" then
		return fallbackName
	end
	local rec = CatalogRecord(itemID)
	if rec and type(rec.name) == "string" and rec.name ~= "" then
		return rec.name
	end
	if Agio.ItemKey and type(Agio.ItemKey.NumberLabel) == "function" then
		local id = tonumber(itemID)
		if id then
			return Agio.ItemKey.NumberLabel(id)
		end
	end
	return tostring(itemID or "")
end

--- True when the item can be sold on the auction house (market scope "sell"): not bound, auctionable and with a real
--- reference price in Agio.PriceEngine.
---@param itemID any
---@param rec table|nil
---@return boolean
function Alts.IsSellable(itemID, rec)
	rec = rec or CatalogRecord(itemID)
	if rec == nil then
		return false
	end
	local Catalog = Agio.ItemCatalog
	if Catalog and type(Catalog.IsAuctionable) == "function" then
		local ok = Catalog.IsAuctionable(itemID)
		if ok == false then
			return false
		end
	end
	local PE = Agio.PriceEngine
	if PE and type(PE.GetReference) == "function" then
		local okCall, copper = pcall(PE.GetReference, itemID)
		if not okCall then
			Agio.Log("warn", "mail", "alts.price.failed", "Reading the reference price of an item failed", {
				itemID = itemID,
				error = tostring(copper),
			})
		elseif tonumber(copper) and tonumber(copper) > 0 then
			return true
		end
	end
	return false
end

--- True when an item is in the market alt's fallback scope.
---@param category string|nil
---@param scope string|nil "comp" (only trade goods, default) | "sell" (anything sellable)
---@param itemID any
---@param rec table|nil
---@return boolean
function Alts.InMarketScope(category, scope, itemID, rec)
	if scope == "sell" then
		return Alts.IsSellable(itemID, rec)
	end
	return category ~= nil and COMPONENT_SET[category] == true
end

--- True when an item is one the plan may route: not ignored, not soulbound and named.
---@param item table|nil
---@return boolean
function Alts.EligibleItem(item)
	if type(item) ~= "table" or item.ignored == true or item.isIgnored == true or item.isBound == true then
		return false
	end
	local id = item.itemID or item.id
	if id == nil then
		return false
	end
	if type(item.name) ~= "string" or item.name == "" then
		return false
	end
	return true
end

--- Normalized rule or nil when invalid.
---@param rule any
---@return table|nil
function Alts.NormalizeRule(rule)
	if type(rule) ~= "table" then
		return nil
	end
	local alt = Trim(rule.alt)
	local kind = rule.kind
	if alt == "" or (kind ~= "item" and kind ~= "cat" and kind ~= "text") then
		return nil
	end
	local v
	if kind == "item" then
		local n = tonumber(rule.v)
		v = n and math.floor(n) or (type(rule.v) == "string" and Trim(rule.v) or nil)
		if v == "" or v == nil then
			return nil
		end
	else
		v = Trim(rule.v)
		if v == "" then
			return nil
		end
		if kind == "cat" and not COMPONENT_SET[v] then
			return nil
		end
	end
	return { alt = alt, kind = kind, v = v }
end

local function SameRule(a, b)
	return a and b and a.alt == b.alt and a.kind == b.kind and tostring(a.v) == tostring(b.v)
end

---@param rules table[]|nil
---@param alt string
---@param kind string
---@param v any
---@return boolean
function Alts.HasRule(rules, alt, kind, v)
	local want = { alt = alt, kind = kind, v = v }
	local list = type(rules) == "table" and rules or {}
	for i = 1, #list do
		local rule = list[i]
		if type(rule) == "table" and SameRule(rule, want) then
			return true
		end
	end
	return false
end

---@param rules table[]|nil
---@param kind string
---@param v any
---@return boolean
function Alts.HasRuleAny(rules, kind, v)
	local list = type(rules) == "table" and rules or {}
	local wantV = tostring(v)
	for i = 1, #list do
		local rule = list[i]
		if type(rule) == "table" and rule.kind == kind and tostring(rule.v) == wantV then
			return true
		end
	end
	return false
end

---@param rules table[]|nil
---@param alt string
---@return integer
function Alts.RuleCount(rules, alt)
	local n = 0
	local list = type(rules) == "table" and rules or {}
	for i = 1, #list do
		local rule = list[i]
		if type(rule) == "table" and rule.alt == alt then
			n = n + 1
		end
	end
	return n
end

---@param rules table[]
---@param alt string
---@return table[]
function Alts.RulesFor(rules, alt)
	local out = {}
	for i = 1, #(rules or {}) do
		if rules[i].alt == alt then
			out[#out + 1] = rules[i]
		end
	end
	return out
end

--- Label of a rule value without its kind: item name, category or `«search»`.
---@param rule table
---@return string
function Alts.RuleLabel(rule)
	if rule.kind == "item" then
		return Alts.ItemName(rule.v)
	elseif rule.kind == "text" then
		return "«" .. tostring(rule.v) .. "»"
	elseif rule.kind == "cat" then
		return T("mail_cat_" .. tostring(rule.v))
	end
	return tostring(rule.v)
end

---@param kind string "item" | "cat" | "text"
---@return string
function Alts.KindLabel(kind)
	return T("mail_rule_kind_" .. tostring(kind))
end

--- Localized label of a rule: "Item: X" / "Category: Tela" / "Search: «lana»" / "Market alt" (the texts are in Agio.Strings).
---@param target table|nil { kind, rule, alt }
---@return string
function Alts.DescribeWhy(target)
	if type(target) ~= "table" then
		return ""
	end
	if target.kind == "market" or target.rule == nil then
		return T("mail_rule_why_market")
	end
	local key = "mail_rule_why_" .. tostring(target.rule.kind)
	return T(key, Alts.RuleLabel(target.rule))
end

--- Whether the text rule value is usable (at least one non-empty search part).
---@param value any
---@return boolean
function Alts.ValidSearch(value)
	local ItemMatch = Agio.ItemMatch
	if not ItemMatch then
		return Trim(value) ~= ""
	end
	return #ItemMatch.Parse(tostring(value or "")) > 0
end

--- The alt that receives an item: item rule > category rule > search rule > market alt. Never self, unreachable or ignored.
---@param item table { itemID, name, count, isBound, ignored }
---@param rules table[]
---@param marketAlt string|nil
---@param scope string|nil
---@param opts table|nil { allowed = function(alt): boolean, me = table|nil }
---@return table|nil { alt, kind = "item"|"cat"|"text"|"market", rule = rule|nil, why = string }
function Alts.TargetOf(item, rules, marketAlt, scope, opts)
	if not Alts.EligibleItem(item) then
		return nil
	end
	opts = type(opts) == "table" and opts or {}
	local allowed = opts.allowed
	local function AltOk(alt)
		if type(alt) ~= "string" or alt == "" then
			return false
		end
		if opts.me and Agio.MODULES and Agio.MODULES.MailRecipients and Agio.MODULES.MailRecipients.IsSelfRecipient then
			if Agio.MODULES.MailRecipients.IsSelfRecipient(alt, opts.me) then
				return false
			end
		end
		if type(allowed) == "function" then
			return allowed(alt) == true
		end
		return true
	end
	local id = item.itemID or item.id
	local name = item.name or ""
	local category = Alts.CategoryOf(id, item.record, name)
	local ItemMatch = Agio.ItemMatch
	local function MatchesText(value)
		if not ItemMatch then
			return Fold(name):find(Fold(value), 1, true) ~= nil
		end
		if #ItemMatch.Parse(tostring(value or "")) == 0 then
			return false
		end
		return ItemMatch.Matches(name, value)
	end
	local function Find(kind, test)
		for i = 1, #(rules or {}) do
			local r = rules[i]
			if r.kind == kind and AltOk(r.alt) and test(r) then
				return r
			end
		end
		return nil
	end
	local rule = Find("item", function(r) return tostring(r.v) == tostring(id) end)
		or Find("cat", function(r) return category ~= nil and tostring(r.v) == category end)
		or Find("text", function(r) return MatchesText(r.v) end)
	if rule then
		local target = { alt = rule.alt, kind = rule.kind, rule = rule }
		target.why = Alts.DescribeWhy(target)
		return target
	end
	if type(marketAlt) == "string" and marketAlt ~= "" and AltOk(marketAlt) then
		if Alts.InMarketScope(category, scope, id, item.record) then
			local target = { alt = marketAlt, kind = "market", rule = nil }
			target.why = Alts.DescribeWhy(target)
			return target
		end
	end
	return nil
end

--- Groups bag items by destination alt. Returns the plan map keyed by alt and the ordered alt list.
--- Each plan item is a copy with `alt`, `why`, `whyKind`, `ruleKind`, `ruleValue`.
---@param bag table[]
---@param rules table[]
---@param marketAlt string|nil
---@param scope string|nil
---@param opts table|nil
---@return table<string, table[]>, string[]
function Alts.BuildPlan(bag, rules, marketAlt, scope, opts)
	local plan = {}
	local order = {}
	for i = 1, #(bag or {}) do
		local item = bag[i]
		local target = Alts.TargetOf(item, rules, marketAlt, scope, opts)
		if target then
			local list = plan[target.alt]
			if not list then
				list = {}
				plan[target.alt] = list
				order[#order + 1] = target.alt
			end
			local copy = {}
			for k, v in pairs(item) do
				copy[k] = v
			end
			copy.itemID = item.itemID or item.id
			copy.alt = target.alt
			copy.whyKind = target.kind
			copy.why = target.why
			copy.ruleKind = target.rule and target.rule.kind or nil
			copy.ruleValue = target.rule and target.rule.v or nil
			copy.category = Alts.CategoryOf(copy.itemID, item.record, item.name)
			list[#list + 1] = copy
		end
	end
	return plan, order
end

-- Why a bag item has no target: bound, ignored and unnamed come from the item itself; "alt_unreachable" when a rule (or the
-- market alt) names an alt that cannot receive; otherwise its category is missing or is not in the market scope.
---@param item table
---@param free table|nil the target with every alt allowed (nil when no rule or market alt claims the item)
---@param category string|nil
---@return string
local function NoTargetReason(item, free, category)
	if item.isBound == true then
		return "bound"
	end
	if item.ignored == true or item.isIgnored == true then
		return "ignored"
	end
	if type(item.name) ~= "string" or item.name == "" then
		return "unnamed"
	end
	if free then
		return "alt_unreachable"
	end
	if category == nil then
		return "no_category"
	end
	return "out_of_scope"
end

--- The plan of BuildPlan with the facts of a send: how many items each rule kind takes, how many go to each alt position
--- (in plan order), why each other item has no target, and how many items a rule sent to the market alt because its own
--- alt cannot receive. Names and realms never appear in the report.
---@param bag table[] bag items (the sendable ones, one per item id)
---@param rules table[]
---@param marketAlt string|nil
---@param scope string|nil
---@param opts table|nil { allowed = function(alt): boolean, skipped = { ignored, bound, locked, unnamed } from the bag scan }
---@return table<string, table[]>, string[], table report
function Alts.PlanReport(bag, rules, marketAlt, scope, opts)
	opts = type(opts) == "table" and opts or {}
	local plan, order = Alts.BuildPlan(bag, rules, marketAlt, scope, opts)
	local skipped = type(opts.skipped) == "table" and opts.skipped or {}
	local report = {
		bagItems = #(bag or {}),
		planned = Alts.PlanCount(plan),
		byKind = { item = 0, cat = 0, text = 0, market = 0 },
		positions = {},
		rerouted = 0,
		unplanned = {
			no_category = 0,
			out_of_scope = 0,
			alt_unreachable = 0,
			bound = tonumber(skipped.bound) or 0,
			ignored = tonumber(skipped.ignored) or 0,
			locked = tonumber(skipped.locked) or 0,
			unnamed = tonumber(skipped.unnamed) or 0,
		},
	}
	for i = 1, #order do
		local list = plan[order[i]]
		report.positions[i] = { items = #list }
		for j = 1, #list do
			local kind = list[j].whyKind
			report.byKind[kind] = (report.byKind[kind] or 0) + 1
		end
	end
	local allowAll = { allowed = function() return true end }
	for i = 1, #(bag or {}) do
		local item = bag[i]
		local id = item.itemID or item.id
		local real = Alts.TargetOf(item, rules, marketAlt, scope, opts)
		if real == nil or real.kind == "market" then
			local free = Alts.TargetOf(item, rules, marketAlt, scope, allowAll)
			if real and free and free.kind ~= "market" then
				report.rerouted = report.rerouted + 1
			elseif real == nil then
				local reason = NoTargetReason(item, free, Alts.CategoryOf(id, item.record, item.name))
				report.unplanned[reason] = (report.unplanned[reason] or 0) + 1
			end
		end
	end
	return plan, order, report
end

--- The destinations of a plan for MailFSM.SendPlan: one entry per alt whose address the resolver gives, with the set of
--- the item ids it receives. An alt the resolver refuses (nil) is left out and listed in `refused` by its position.
---@param plan table<string, table[]>
---@param order string[]
---@param resolve fun(alt: string): string|nil the mail address of an account alt, nil when it cannot receive
---@return table[] entries
---@return integer[] refused positions in the plan order
function Alts.SendEntries(plan, order, resolve)
	local entries, refused = {}, {}
	for i = 1, #(order or {}) do
		local alt = order[i]
		local dest = resolve(alt)
		if type(dest) == "string" and dest ~= "" then
			local selection, itemIDs = {}, {}
			local list = plan[alt] or {}
			for j = 1, #list do
				selection[list[j].itemID] = true
				itemIDs[#itemIDs + 1] = list[j].itemID
			end
			entries[#entries + 1] = { dest = dest, selection = selection, itemIDs = itemIDs, money = 0 }
		else
			refused[#refused + 1] = i
		end
	end
	return entries, refused
end

--- Count of plan items across all alts.
---@param plan table<string, table[]>
---@return integer
function Alts.PlanCount(plan)
	local n = 0
	for _, list in pairs(plan or {}) do
		n = n + #list
	end
	return n
end

--- Reachability of an account alt for mail: ok, or false and the reason "realm" | "faction" | "self" | ...
---@param alt table
---@param me table|nil
---@param opts table|nil { connected = set }
---@return boolean, string|nil
function Alts.AltReachable(alt, me, opts)
	local MR = Agio.MODULES and Agio.MODULES.MailRecipients
	if not MR or type(MR.CanMail) ~= "function" then
		return true, nil
	end
	return MR.CanMail(me, alt, { connected = opts and opts.connected, lenient = true })
end

-- ---------------------------------------------------------------------------
-- Professions of the account alts (core registry fields, graceful when the core has no professions yet)
-- ---------------------------------------------------------------------------

local function ProfessionName(value)
	if type(value) == "string" then
		return Trim(value) ~= "" and Trim(value) or nil
	elseif type(value) == "number" then
		return PROF_NAME_BY_SKILL[value]
	elseif type(value) == "table" then
		local keys = { "name", "localizedName", "label", "profession", "key", "id", "skillLine", "skillLineId" }
		for i = 1, #keys do
			local name = ProfessionName(value[keys[i]])
			if name then
				return name
			end
		end
	end
	return nil
end

--- First profession name of a character record, from the shapes the core may store.
---@param record table|nil
---@return string|nil
function Alts.ProfessionNameOf(record)
	if type(record) ~= "table" then
		return nil
	end
	local core = Agio.Characters
	if core and type(core.GetProfessions) == "function" then
		local ok, list = pcall(core.GetProfessions, record.key or record)
		if not ok then
			Agio.Log("warn", "mail", "alts.professions.failed", "Reading the professions of an account alt failed", {
				error = tostring(list),
			})
		else
			if type(list) == "table" then
				for i = 1, #list do
					local name = ProfessionName(list[i])
					if name then
						return name
					end
				end
			else
				local name = ProfessionName(list)
				if name then
					return name
				end
			end
		end
	end
	for _, key in ipairs({ "professions", "professionsList", "skills", "profession", "prof1", "profession1" }) do
		local value = record[key]
		if type(value) == "table" then
			for i = 1, #value do
				local name = ProfessionName(value[i])
				if name then
					return name
				end
			end
			local name = ProfessionName(value)
			if name then
				return name
			end
		elseif value ~= nil then
			local name = ProfessionName(value)
			if name then
				return name
			end
		end
	end
	return nil
end

--- Category suggested by a record's profession (tailoring -> cloth, alchemy -> herb, ...), or nil.
---@param record table|nil
---@return string|nil category
---@return string|nil profession
function Alts.ProfessionCategory(record)
	local prof = Alts.ProfessionNameOf(record)
	if not prof then
		return nil, nil
	end
	local cat = Alts.PROF_CAT[prof]
	if not cat then
		local folded = Fold(prof)
		for name, value in pairs(Alts.PROF_CAT) do
			if Fold(name) == folded then
				cat = value
				break
			end
		end
	end
	return cat, prof
end

-- ---------------------------------------------------------------------------
-- Account state (SavedVariables, current shape only)
-- ---------------------------------------------------------------------------

local function EnsureState()
	local db = Agio.Config.Store()
	if type(db.mailAlts) ~= "table" then
		db.mailAlts = {}
	end
	local st = db.mailAlts
	if type(st.rules) ~= "table" then
		st.rules = {}
	end
	if type(st.sends) ~= "table" then
		st.sends = {}
	end
	if type(st.ignored) ~= "table" then
		st.ignored = {}
	end
	if st.marketScope ~= "sell" then
		st.marketScope = "comp"
	end
	return st
end
Alts.EnsureState = EnsureState

function Alts.GetRules()
	return EnsureState().rules
end

---@param alt string
---@param kind string
---@param v any
---@return table|nil rule added, or nil when invalid or already present
function Alts.AddRule(alt, kind, v)
	local rule = Alts.NormalizeRule({ alt = alt, kind = kind, v = v })
	if not rule then
		return nil
	end
	local st = EnsureState()
	if Alts.HasRuleAny(st.rules, rule.kind, rule.v) then
		return nil
	end
	st.rules[#st.rules + 1] = rule
	return rule
end

---@param alt string
---@param kind string
---@param v any
---@return boolean removed
function Alts.RemoveRule(alt, kind, v)
	local st = EnsureState()
	for i = #st.rules, 1, -1 do
		local r = st.rules[i]
		if r.alt == alt and r.kind == kind and tostring(r.v) == tostring(v) then
			table.remove(st.rules, i)
			return true
		end
	end
	return false
end

---@param alt string|nil pass nil to clear the market alt
function Alts.SetMarketAlt(alt)
	local st = EnsureState()
	if type(alt) == "string" and alt ~= "" then
		st.marketAlt = alt
	else
		st.marketAlt = nil
	end
end

---@return string|nil
function Alts.GetMarketAlt()
	return EnsureState().marketAlt
end

---@param alt string
---@return boolean now  true when the alt is the market alt
function Alts.ToggleMarketAlt(alt)
	local st = EnsureState()
	if st.marketAlt == alt then
		st.marketAlt = nil
		return false
	end
	st.marketAlt = alt
	return true
end

---@param scope string|nil "comp" | "sell"
---@return string current scope
function Alts.SetMarketScope(scope)
	local st = EnsureState()
	st.marketScope = (scope == "sell") and "sell" or "comp"
	return st.marketScope
end

---@return string
function Alts.GetMarketScope()
	return EnsureState().marketScope
end

local function IgnoreKey(alt, kind, v)
	return tostring(alt) .. "|" .. tostring(kind) .. "|" .. tostring(v)
end
Alts.IgnoreKey = IgnoreKey

---@param alt string
---@param kind string
---@param v any
function Alts.IgnoreSuggestion(alt, kind, v)
	local st = EnsureState()
	st.ignored[IgnoreKey(alt, kind, v)] = true
end

---@param alt string
---@param kind string
---@param v any
---@return boolean
function Alts.IsSuggestionIgnored(alt, kind, v)
	return EnsureState().ignored[IgnoreKey(alt, kind, v)] == true
end

--- The suggestions the player ignored, one per alt, kind and item or category, sorted by alt, kind and value. An item id
--- comes back as a number. The map keys are "alt|kind|v" (IgnoreKey), so the value is the rest of the key after two bars.
---@return { alt: string, kind: string, v: any }[]
function Alts.IgnoredSuggestions()
	local st = EnsureState()
	local out = {}
	for key, on in pairs(st.ignored) do
		if on == true then
			local alt, kind, v = tostring(key):match("^([^|]*)|([^|]*)|(.*)$")
			if alt and alt ~= "" and kind and kind ~= "" then
				out[#out + 1] = { alt = alt, kind = kind, v = (kind == "item" and tonumber(v)) or v }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.alt ~= b.alt then return a.alt < b.alt end
		if a.kind ~= b.kind then return a.kind < b.kind end
		return tostring(a.v) < tostring(b.v)
	end)
	return out
end

--- Restores one ignored suggestion, so Suggestions offers it again. An item is kept under its id and under its string key
--- (Suggestions checks both); both forms resolve to the same map key.
---@param alt string
---@param kind string
---@param v any
---@return boolean removed
function Alts.RestoreSuggestion(alt, kind, v)
	local st = EnsureState()
	local removed = false
	local forms = { tonumber(v) or v, tostring(v) }
	for i = 1, #forms do
		local key = IgnoreKey(alt, kind, forms[i])
		if st.ignored[key] ~= nil then
			st.ignored[key] = nil
			removed = true
		end
	end
	return removed
end

--- The name an item had when it was last sent (kept by Learn), or nil.
---@param itemID any
---@return string|nil
function Alts.LearnedName(itemID)
	local st = EnsureState()
	local key = itemID ~= nil and tostring(itemID) or nil
	local names = type(st.names) == "table" and st.names or nil
	local name = names and key and names[key]
	if type(name) == "string" then
		return name
	end
	return nil
end

--- Dated send counts: state.sends[alt][tostring(itemID)] = { { at = unix, n = 1 }, ... }.
---@param alt string
---@param items table[] list of items with itemID/itemID or id, or plain item ids
---@param now number|nil
---@return table events added
function Alts.Learn(alt, items, now)
	local name = Trim(alt)
	if name == "" then
		return {}
	end
	local st = EnsureState()
	local byAlt = st.sends[name]
	if type(byAlt) ~= "table" then
		byAlt = {}
		st.sends[name] = byAlt
	end
	local t = tonumber(now) or Now()
	local cutoff = t - Alts.SEND_WINDOW_SEC
	local added = {}
	local seen = {}
	for i = 1, #(items or {}) do
		local entry = items[i]
		local id = type(entry) == "table" and (entry.itemID or entry.id) or entry
		local key = id ~= nil and tostring(id) or nil
		if key and key ~= "" and not seen[key] then
			seen[key] = true
			-- The name of the sent item is kept with it: a suggestion names the item without a catalog record.
			local sentName = type(entry) == "table" and entry.name or nil
			if type(sentName) == "string" and sentName ~= "" then
				st.names = type(st.names) == "table" and st.names or {}
				st.names[key] = sentName
			end
			local events = byAlt[key]
			if type(events) ~= "table" then
				events = {}
				byAlt[key] = events
			end
			-- Drop events outside the 30-day window before adding the new one.
			for j = #events, 1, -1 do
				if t > 0 and cutoff > 0 and (tonumber(events[j].at) or 0) < cutoff then
					table.remove(events, j)
				end
			end
			local ev = { at = t, n = 1 }
			events[#events + 1] = ev
			added[#added + 1] = ev
		end
	end
	return added
end

--- Count of times an item was sent to the alt in the last 30 days.
---@param alt string
---@param itemID any
---@param now number|nil
---@return integer
function Alts.SentCount(alt, itemID, now)
	local st = EnsureState()
	local byAlt = st.sends[alt]
	local events = type(byAlt) == "table" and byAlt[tostring(itemID)] or nil
	if type(events) ~= "table" then
		return 0
	end
	local t = tonumber(now) or Now()
	local cutoff = t - Alts.SEND_WINDOW_SEC
	local n = 0
	for i = 1, #events do
		local e = events[i]
		if t <= 0 or (tonumber(e.at) or 0) >= cutoff then
			n = n + (tonumber(e.n) or 1)
		end
	end
	return n
end

-- The parsed identity of a name or address: its folded name and its realm key (nil when the text names no realm).
---@param target any
---@return string|nil name
---@return string|nil realmKey
local function IdentityOf(target)
	local MR = Agio.MODULES and Agio.MODULES.MailRecipients
	local rec = MR and type(MR.TargetRecord) == "function" and MR.TargetRecord(target) or nil
	if type(rec) ~= "table" or type(rec.name) ~= "string" or rec.name == "" then
		return nil, nil
	end
	return Fold(rec.name), rec.realmKey
end

--- True when the destination address is one of the account's alts (same character, any spelling).
--- The name is compared exactly after folding; the realm only when both sides spell one.
---@param dest any
---@param opts table|nil { alts = table[] }
---@return boolean
---@return table|nil altRecord
function Alts.IsAccountAlt(dest, opts)
	local MR = Agio.MODULES and Agio.MODULES.MailRecipients
	local list = opts and opts.alts
	if type(list) ~= "table" then
		local Contacts = Agio.MODULES and Agio.MODULES.MailContacts
		if Contacts and type(Contacts.Alts) == "function" then
			local ok, alts = pcall(Contacts.Alts)
			if not ok then
				Agio.Log("warn", "mail", "alts.list.failed", "Reading the account alts failed", { source = "contacts", error = tostring(alts) })
			elseif type(alts) == "table" then
				list = alts
			end
		end
	end
	if type(list) ~= "table" then
		local core = Agio.Characters
		if core and type(core.GetAlts) == "function" then
			local ok, alts = pcall(core.GetAlts)
			if not ok then
				Agio.Log("warn", "mail", "alts.list.failed", "Reading the account alts failed", { source = "core", error = tostring(alts) })
			elseif type(alts) == "table" then
				list = alts
			end
		end
	end
	if type(list) ~= "table" then
		return false, nil
	end
	-- A substring is never a match: "Lumen" is not the alt "Lum".
	local wantName, wantRealm = IdentityOf(dest)
	if not wantName then
		return false, nil
	end
	for i = 1, #list do
		local alt = list[i]
		if type(alt) == "table" and type(alt.name) == "string" then
			local altName, altRealm = IdentityOf(alt.name)
			if altRealm == nil and type(alt.realm) == "string" and alt.realm ~= "" then
				local _, realmOfAlt = IdentityOf(alt.name .. "-" .. alt.realm)
				altRealm = realmOfAlt
			end
			if altName == wantName and (wantRealm == nil or altRealm == nil or altRealm == wantRealm) then
				return true, alt
			end
		end
	end
	return false, nil
end

-- ---------------------------------------------------------------------------
-- Suggestions (learned sends + profession category)
-- ---------------------------------------------------------------------------

--- Suggestions for an alt: learned items sent >= 3 times in the last 30 days without a rule, and its profession's
--- category. Ignored ones stay hidden. Each item is { kind, v, n?, why, whyKind = "sent"|"profession", profession? }.
---@param alt string
---@param altRecord table|nil
---@param now number|nil
---@param state table|nil
---@return table[]
function Alts.Suggestions(alt, altRecord, now, state)
	local st = state or EnsureState()
	local out = {}
	if type(alt) ~= "string" or alt == "" then
		return out
	end
	local record = type(altRecord) == "table" and altRecord or {}
	if record.away then
		return out
	end
	local t = tonumber(now) or Now()
	local byAlt = st.sends and st.sends[alt]
	if type(byAlt) == "table" then
		local ids = {}
		for idKey in pairs(byAlt) do
			ids[#ids + 1] = idKey
		end
		table.sort(ids, function(a, b)
			return tostring(a) < tostring(b)
		end)
		for i = 1, #ids do
			local idKey = ids[i]
			local idValue = tonumber(idKey) or idKey
			local count = Alts.SentCount(alt, idKey, t)
			if count >= Alts.SUGGEST_SENDS
				and not Alts.HasRule(st.rules, alt, "item", idValue)
				and not Alts.IsSuggestionIgnored(alt, "item", idValue)
				and not Alts.IsSuggestionIgnored(alt, "item", idKey) then
				out[#out + 1] = {
					kind = "item",
					v = idValue,
					-- The name the item was sent under (the bag name, learned at send time); the catalog is the fallback.
					name = Alts.ItemName(idValue, Alts.LearnedName(idKey)),
					n = count,
					whyKind = "sent",
					why = T("mail_alt_suggest_sent", count),
				}
			end
		end
	end
	local cat, prof = Alts.ProfessionCategory(record)
	if cat and not Alts.HasRule(st.rules, alt, "cat", cat) and not Alts.IsSuggestionIgnored(alt, "cat", cat) then
		out[#out + 1] = {
			kind = "cat",
			v = cat,
			whyKind = "profession",
			profession = prof,
			why = T("mail_alt_suggest_prof", tostring(record.name or alt), tostring(prof or "")),
		}
	end
	return out
end

--- Choices offered while typing in the add rule field: up to 2 categories, 4 items and the search itself.
---@param alt string
---@param query string|nil
---@param opts table|nil { rules = table[]|nil, bag = table[]|nil }
---@return table[] { kind, v, name }
function Alts.AddChoices(alt, query, opts)
	local q = Trim(query)
	if q == "" then
		return {}
	end
	local st = opts and type(opts.rules) == "table" and { rules = opts.rules } or EnsureState()
	local rules = st.rules or {}
	local ItemMatch = Agio.ItemMatch
	local function Has(kind, v)
		return Alts.HasRuleAny(rules, kind, v)
	end
	local cats = {}
	local seenCats = {}
	local function AddCat(cat)
		if #cats >= 2 or not cat or seenCats[cat] or Has("cat", cat) then
			return
		end
		seenCats[cat] = true
		cats[#cats + 1] = { kind = "cat", v = cat, name = cat }
	end
	-- Categories matching the query text first (wide two-pass filter).
	local matchedCats = ItemMatch.FilterWide(Alts.CATEGORIES, q, function(cat, parts, allowFuzzy)
		return ItemMatch.MatchesWide(cat, parts, allowFuzzy)
	end)
	for i = 1, #matchedCats do
		AddCat(matchedCats[i])
	end
	local items = {}
	local seenItems = {}
	local function AddItem(it, id, name)
		if #items >= 4 or id == nil or seenItems[tostring(id)] then
			return
		end
		if Has("item", id) or not Alts.EligibleItem({ itemID = id, name = name or Alts.ItemName(id) }) then
			return
		end
		seenItems[tostring(id)] = true
		items[#items + 1] = { kind = "item", v = tonumber(id) or id, name = name or Alts.ItemName(id) }
		AddCat(Alts.CategoryOf(it))
	end
	-- Bag items the player has are the most useful suggestions (wide two-pass filter).
	local bags = type(opts) == "table" and type(opts.bag) == "table" and opts.bag or {}
	local matchedBags = ItemMatch.FilterWide(bags, q, function(it, parts, allowFuzzy)
		if type(it) ~= "table" then
			return false
		end
		local id = it.itemID or it.id
		if id == nil then
			return false
		end
		local name = it.name or Alts.ItemName(id)
		return ItemMatch.MatchesWide(name, parts, allowFuzzy)
	end)
	for i = 1, #matchedBags do
		local it = matchedBags[i]
		local id = it.itemID or it.id
		local name = it.name or Alts.ItemName(id)
		AddItem(it, id, name)
	end
	local out = {}
	for i = 1, #cats do
		out[#out + 1] = cats[i]
	end
	for i = 1, #items do
		out[#out + 1] = items[i]
	end
	if not Has("text", q) and Alts.ValidSearch(q) then
		-- A saved rule matches its text as written. It is offered unless the bags show that this text needs another word order:
		-- the wide search finds items without any typing correction, and the search of the rules finds none.
		local strictParts, wideParts = ItemMatch.Parse(q), ItemMatch.ParseWide(q)
		local strictMatch, wideMatch = false, false
		for i = 1, #matchedBags > 0 and #bags or 0 do
			local it = bags[i]
			local id = type(it) == "table" and (it.itemID or it.id) or nil
			if id ~= nil then
				local name = it.name or Alts.ItemName(id)
				strictMatch = strictMatch or ItemMatch.Matches(name, strictParts)
				wideMatch = wideMatch or ItemMatch.MatchesWide(name, wideParts, false)
			end
		end
		if strictMatch or not wideMatch then
			out[#out + 1] = { kind = "text", v = q, name = q }
		end
	end
	return out
end

return Alts
