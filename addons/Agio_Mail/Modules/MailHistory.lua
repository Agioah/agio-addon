-- Buzón history (7 days): the letters from players that were emptied, kept only to look at.
-- It caches the sender and subject by the letter's stable key, merges every take of one letter into one entry (gold,
-- items and timestamp) and drops entries older than 7 days. Nothing here takes or deletes mail.
-- The pure helpers work on a plain list so tests can drive them without the client; the storage helpers read and write
-- Agio.db.mailHistory[characterKey] (SavedVariables, current shape only).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local History = {}
Agio.MODULES.MailHistory = History

History.HISTORY_DAYS = 7
History.DAY_SEC = 86400
History.MAX_ENTRIES = 200

local clockOverride = nil
local observed = {} -- stable key -> { from, subj } read while the letter was in the inbox

local function Now()
	if type(clockOverride) == "function" then
		return tonumber(clockOverride()) or 0
	end
	return tonumber(Agio.Client.Time()) or 0
end
History.Now = Now

--- Test hook: forces the clock (nil restores the client's `time`).
---@param fn (fun(): number)|nil
function History.SetClockForTests(fn)
	clockOverride = type(fn) == "function" and fn or nil
end

function History.ResetForTests()
	clockOverride = nil
	observed = {}
end

local function Fold(text)
	if Agio.ItemMatch and Agio.ItemMatch.Normalize then
		return Agio.ItemMatch.Normalize(tostring(text or ""))
	end
	return tostring(text or ""):lower()
end

local SYSTEM_SENDERS = {
	["casa de subastas"] = true,
	["auction house"] = true,
	["sistema"] = true,
	["system"] = true,
	["blizzard entertainment"] = true,
}

--- True when a letter is auction house or system mail and never belongs in the player history.
---@param sender any
---@param subject any
---@param isAh boolean|nil an auction mail header (invoice or auction subject/sender)
---@param invoiceType string|nil GetInboxInvoiceInfo result
---@return boolean
function History.IsSystemMail(sender, subject, isAh, invoiceType)
	if isAh == true then
		return true
	end
	if invoiceType == "seller" or invoiceType == "buyer" or invoiceType == "seller_temp_invoice" then
		return true
	end
	local AuctionMail = Agio.AuctionMail
	if AuctionMail then
		if type(AuctionMail.IsSender) == "function" and AuctionMail.IsSender(sender) then
			return true
		end
		if type(AuctionMail.IsSubject) == "function" and AuctionMail.IsSubject(subject) then
			return true
		end
	end
	local clientAh = nil
	if Agio.Strings and type(Agio.Strings.ClientText) == "function" then
		clientAh = Agio.Strings.ClientText("AUCTION_HOUSE")
	end
	local folded = Fold(sender)
	if clientAh and folded == Fold(clientAh) then
		return true
	end
	return SYSTEM_SENDERS[folded] == true
end

--- Current character key for the per-character history (the core registry key when available).
---@return string
function History.CurrentCharacterKey()
	local core = Agio.Characters
	if core and type(core.GetCurrentKey) == "function" then
		local ok, key = pcall(core.GetCurrentKey)
		if not ok then
			Agio.Log("warn", "mail", "history.key.failed", "Reading the current character key failed; the name is used instead", {
				error = tostring(key),
			})
		elseif type(key) == "string" and key ~= "" then
			return key
		end
	end
	local name = type(_G.UnitName) == "function" and _G.UnitName("player") or nil
	if type(name) == "string" and name ~= "" then
		return name
	end
	return "__default__"
end

local function EnsureStore()
	local db = Agio.Config.Store()
	if type(db.mailHistory) ~= "table" then
		db.mailHistory = {}
	end
	return db.mailHistory
end

--- Stored history list of a character (empty when none).
---@param key string|nil
---@param create boolean|nil
---@return table[]
function History.Entries(key, create)
	local store = EnsureStore()
	key = key or History.CurrentCharacterKey()
	local list = store[key]
	if type(list) ~= "table" then
		if not create then
			return {}
		end
		list = {}
		store[key] = list
	end
	return list
end

--- Remembers the sender, subject and body text of a letter by its stable key while it is in the inbox.
---@param lid string|nil
---@param from any
---@param subj any
---@param text any
function History.Observe(lid, from, subj, text)
	if type(lid) ~= "string" or lid == "" then
		return
	end
	local prev = observed[lid] or {}
	local cleanFrom = (type(from) == "string" and from ~= "") and from or prev.from
	local cleanSubj = (type(subj) == "string") and subj or prev.subj
	local cleanText = (type(text) == "string" and text ~= "") and text or prev.text
	if cleanFrom ~= nil or cleanSubj ~= nil or cleanText ~= nil then
		observed[lid] = { from = cleanFrom or "", subj = cleanSubj or "", text = cleanText or "" }
	end
end

---@param lid string
---@return table|nil
function History.Observed(lid)
	return observed[lid]
end

--- Aggregates attachment-like entries into history items `{ id, name, qty }`.
---@param items table[]|nil
---@return table[]
function History.AggregateItems(items)
	local out = {}
	local byKey = {}
	local list = type(items) == "table" and items or {}
	for i = 1, #list do
		local it = list[i]
		if type(it) == "table" then
			local id = it.itemID or it.id
			local name = it.name
			local qty = math.max(1, math.floor(tonumber(it.count or it.qty) or 1))
			local key = id ~= nil and ("i:" .. tostring(id)) or ("n:" .. tostring(name or ""))
			local row = byKey[key]
			if row then
				row.qty = row.qty + qty
				if (row.name == nil or row.name == "") and type(name) == "string" and name ~= "" then
					row.name = name
				end
			else
				row = { id = id, name = (type(name) == "string" and name ~= "") and name or nil, qty = qty }
				byKey[key] = row
				out[#out + 1] = row
			end
		end
	end
	return out
end

local function FindEntry(list, lid)
	for i = 1, #list do
		if list[i].lid == lid then
			return list[i], i
		end
	end
	return nil, nil
end

--- Pure record: merges one take (gold and/or items) into the list under lid, keeping the letter's body text.
---@param list table[]
---@param lid string
---@param meta table|nil { from, subj, text, system }
---@param gold any copper
---@param items table[]|nil list of { itemID/id, name, count/qty }
---@param now number|nil unix seconds
---@return table|nil entry
function History.AddTake(list, lid, meta, gold, items, now)
	if type(list) ~= "table" or type(lid) ~= "string" or lid == "" then
		return nil
	end
	meta = type(meta) == "table" and meta or {}
	local seen = observed[lid]
	local fromCheck = (type(meta.from) == "string" and meta.from ~= "") and meta.from or (seen and seen.from) or ""
	local subjCheck = type(meta.subj) == "string" and meta.subj or (seen and seen.subj) or ""
	if meta.system == true or History.IsSystemMail(fromCheck, subjCheck) then
		return nil
	end
	local copper = math.max(0, math.floor(tonumber(gold) or 0))
	local agg = History.AggregateItems(items)
	if copper <= 0 and #agg == 0 then
		return nil
	end
	local at = tonumber(now) or Now()
	local text = (type(meta.text) == "string" and meta.text ~= "") and meta.text
		or (seen and type(seen.text) == "string" and seen.text ~= "") and seen.text or ""
	local entry = FindEntry(list, lid)
	if not entry then
		entry = { lid = lid, from = "", subj = "", gold = 0, items = {}, text = text, at = at }
		if type(meta.from) == "string" and meta.from ~= "" then
			entry.from = meta.from
		elseif seen and type(seen.from) == "string" then
			entry.from = seen.from
		end
		if type(meta.subj) == "string" then
			entry.subj = meta.subj
		elseif seen and type(seen.subj) == "string" then
			entry.subj = seen.subj
		end
		table.insert(list, 1, entry)
	else
		if type(meta.from) == "string" and meta.from ~= "" then
			entry.from = meta.from
		end
		if type(meta.subj) == "string" then
			entry.subj = meta.subj
		end
		if (type(entry.text) ~= "string" or entry.text == "") and text ~= "" then
			entry.text = text
		end
	end
	entry.gold = (tonumber(entry.gold) or 0) + copper
	local current = type(entry.items) == "table" and entry.items or {}
	entry.items = current
	for i = 1, #agg do
		local it = agg[i]
		local found = nil
		for j = 1, #current do
			local cur = current[j]
			if (cur.id ~= nil and it.id ~= nil and tostring(cur.id) == tostring(it.id))
				or (cur.id == nil and it.id == nil and cur.name == it.name) then
				found = cur
				break
			end
		end
		if found then
			found.qty = (tonumber(found.qty) or 0) + it.qty
			if (not found.name or found.name == "") and it.name then
				found.name = it.name
			end
		else
			current[#current + 1] = { id = it.id, name = it.name, qty = it.qty }
		end
	end
	entry.at = at
	-- Keep the newest first and the list bounded.
	table.sort(list, function(a, b)
		return (tonumber(a.at) or 0) > (tonumber(b.at) or 0)
	end)
	while #list > History.MAX_ENTRIES do
		table.remove(list)
	end
	return entry
end

--- Pure prune: drops entries older than the history window.
---@param list table[]
---@param now number|nil
---@param days number|nil
---@return number removed
function History.PruneList(list, now, days)
	if type(list) ~= "table" then
		return 0
	end
	local t = tonumber(now) or Now()
	if t <= 0 then
		return 0
	end
	local window = (tonumber(days) or History.HISTORY_DAYS) * History.DAY_SEC
	local removed = 0
	for i = #list, 1, -1 do
		local at = tonumber(list[i].at) or 0
		if t - at > window then
			table.remove(list, i)
			removed = removed + 1
		end
	end
	return removed
end

--- Pure view: entries within the window, newest first, hiding a letter that still holds gold or items in the inbox.
---@param list table[]
---@param now number|nil
---@param liveHasContent table<string, boolean>|nil stable key -> true while the letter still holds something
---@return table[]
function History.VisibleList(list, now, liveHasContent)
	local t = tonumber(now) or Now()
	local window = History.HISTORY_DAYS * History.DAY_SEC
	local out = {}
	for i = 1, #(list or {}) do
		local e = list[i]
		local at = tonumber(e.at) or 0
		local fresh = t <= 0 or (t - at) <= window
		if fresh and not (liveHasContent and liveHasContent[e.lid] == true) then
			out[#out + 1] = e
		end
	end
	table.sort(out, function(a, b)
		return (tonumber(a.at) or 0) > (tonumber(b.at) or 0)
	end)
	return out
end

--- Pure search filter over sender, subject, body text and item names.
---@param list table[]
---@param query string|nil
---@return table[]
function History.Filter(list, query)
	local ItemMatch = Agio.ItemMatch
	local useWide = ItemMatch ~= nil and ItemMatch.ParseWide ~= nil and ItemMatch.MatchesWide ~= nil
	local parts = useWide and ItemMatch.ParseWide(query or "") or (ItemMatch and ItemMatch.Parse(query or "") or {})
	if #parts == 0 then
		local out = {}
		for i = 1, #list do
			out[i] = list[i]
		end
		return out
	end
	local out = {}
	local Catalog = Agio.ItemCatalog
	local function MatchText(text, allowFuzzy)
		if useWide then
			return ItemMatch.MatchesWide(text, parts, allowFuzzy)
		end
		return ItemMatch.Matches(text, parts)
	end
	local function RunPass(allowFuzzy)
		for i = 1, #list do
			local e = list[i]
			local hit = MatchText(e.from, allowFuzzy) or MatchText(e.subj, allowFuzzy) or MatchText(e.text or "", allowFuzzy)
			if not hit then
				for j = 1, #(e.items or {}) do
					local it = e.items[j]
					local name = it.name
					if (not name or name == "") and it.id and Catalog and Catalog.Peek then
						local rec = Catalog.Peek(it.id)
						name = rec and rec.name or nil
					end
					if name and MatchText(name, allowFuzzy) then
						hit = true
						break
					end
				end
			end
			if hit then
				out[#out + 1] = e
			end
		end
	end
	RunPass(false)
	if #out == 0 and useWide and parts.hasFuzzy then
		RunPass(true)
	end
	return out
end

--- Relative age of an entry: { kind = "days" | "hours" | "now", n = number }.
---@param at number|nil
---@param now number|nil
---@return table
function History.Relative(at, now)
	local t = tonumber(now) or Now()
	local thenSec = tonumber(at) or t
	local diff = math.max(0, t - thenSec)
	local days = math.floor(diff / History.DAY_SEC)
	if days >= 1 then
		return { kind = "days", n = days }
	end
	local hours = math.floor(diff / 3600)
	if hours >= 1 then
		return { kind = "hours", n = hours }
	end
	return { kind = "now", n = 0 }
end

--- Persisted record for the current character.
---@param lid string
---@param meta table|nil
---@param gold any
---@param items table[]|nil
---@return table|nil entry
function History.RecordTake(lid, meta, gold, items)
	local list = History.Entries(nil, true)
	return History.AddTake(list, lid, meta, gold, items, Now())
end

--- Drops entries older than 7 days on every character (run at login and on ready).
---@param now number|nil
---@return number removed
function History.PruneAll(now)
	local store = EnsureStore()
	local t = tonumber(now) or Now()
	local removed = 0
	for key, list in pairs(store) do
		if type(list) == "table" then
			removed = removed + History.PruneList(list, t)
			if #list == 0 then
				store[key] = nil
			end
		end
	end
	return removed
end

--- Entries to show in the Historial view for the current character, already filtered by time and search.
---@param query string|nil
---@param liveHasContent table<string, boolean>|nil
---@return table[]
function History.View(query, liveHasContent)
	local list = History.Entries(nil, false)
	local visible = History.VisibleList(list, Now(), liveHasContent)
	return History.Filter(visible, query)
end

--- All entries of the current character within the 7-day window (the count of the Historial tab).
---@param liveHasContent table<string, boolean>|nil
---@return table[]
function History.CurrentVisible(liveHasContent)
	return History.VisibleList(History.Entries(nil, false), Now(), liveHasContent)
end

--- Letters of every character that are still inside the 7-day window (the count of the configuration's Mailbox page).
---@param now number|nil
---@return integer
function History.CountAll(now)
	local store = EnsureStore()
	local t = tonumber(now) or Now()
	local window = History.HISTORY_DAYS * History.DAY_SEC
	local count = 0
	for _, list in pairs(store) do
		if type(list) == "table" then
			for i = 1, #list do
				local at = tonumber(list[i].at) or 0
				if t <= 0 or (t - at) <= window then
					count = count + 1
				end
			end
		end
	end
	return count
end

--- Deletes the history of every character (the configuration's Mailbox page, Clear). Returns the letters removed.
---@return integer removed
function History.ClearAll()
	local store = EnsureStore()
	local removed = 0
	for key, list in pairs(store) do
		if type(list) == "table" then
			removed = removed + #list
		end
		store[key] = nil
	end
	return removed
end

local function OnLogin()
	Agio.SafeCall("mail", "history.prune", function()
		local removed = History.PruneAll()
		if removed > 0 then
			Agio.Log("info", "mail", "history.prune", "Old mail history entries dropped", { removed = removed })
		end
	end)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", OnLogin)
end
if Agio.OnReady then
	Agio.OnReady(OnLogin)
end

return History
