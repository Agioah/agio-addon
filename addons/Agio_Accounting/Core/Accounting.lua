local Agio = _G.Agio or {}
_G.Agio = Agio

local Accounting = {}
Agio.Accounting = Accounting

local SECONDS_PER_DAY = 86400
-- The per-item lifetime stats (packed strings, see Agio.AccountingItems). Every read and write of acc.items goes through it.
local Items = Agio.AccountingItems
-- The periods ("1D", "7D", "30D", "90D") and their cutoffs are Agio.LocalTime's; an unknown key reads as "30D".
local function HasItemKey(key)
	return type(key) == "string" and key ~= ""
end

local INCOME_KINDS = {
	sale = true,
	vendor_sale = true,
	quest = true,
	mail_gold = true,
	ah_refund = true,
	income_other = true,
}

local EXPENSE_KINDS = {
	buy = true,
	post = true,
	vendor_buy = true,
	repair = true,
	taxi = true,
	mail_postage = true,
	mail_sent = true,
	expense_other = true,
}


local DEDUPE_WINDOW_SEC = 1.5
local PENDING_MAIL_TTL = 3.5
local SAME_CAPTURE_WINDOW_SEC = 0.15
local MAIL_KEY_LIMIT = 500 -- stable keys of recorded expired and sold mails kept in the store (oldest dropped first)

local hooksInstalled = false
local suppressMailHooks = 0
local recentExplicit = {} -- { { delta = number, ts = number } }
local pendingMailOps = {} -- FIFO queue of captured mail takes
local pendingExpiredOps = {} -- expired-mail takes waiting for MAIL_INBOX_UPDATE confirmation
local lastCapturedMail = nil -- { mailIndex, sig, at }
local expiredSnapshot = {} -- [mailIndex] = attachment of an expired-auction mail, read while the mailbox is open
local lastMailTake = nil -- last non-AH mail take snapshot for fallback
local pendingMailSend = nil -- { dest, subject, money, at }
local nameToItemKey = {} -- reverse lookup cache: lower(name) -> "i:1234"
local lastMoney = nil
local inMerchant = false
local inTaxi = false
local inMail = false
local pendingRepairAt = 0
local pendingQuestAt = 0
local pendingVendorBuy = nil -- { itemKey, name, qty, at }

-- Keeps the stable keys of recorded mails (expired or sold) bounded: the oldest ones are dropped first.
---@param keysByMail table  stable key -> time it was recorded
local function PruneMailKeys(keysByMail)
	local keys = {}
	for k, ts in pairs(keysByMail) do
		keys[#keys + 1] = { key = k, ts = tonumber(ts) or 0 }
	end
	local excess = #keys - MAIL_KEY_LIMIT
	if excess <= 0 then
		return
	end
	table.sort(keys, function(a, b)
		return a.ts < b.ts
	end)
	for i = 1, excess do
		keysByMail[keys[i].key] = nil
	end
end

local function MarkExplicitDelta(delta, ts)
	if type(delta) ~= "number" or delta == 0 then
		return
	end
	recentExplicit[#recentExplicit + 1] = { delta = delta, ts = ts }
	while #recentExplicit > 12 do
		table.remove(recentExplicit, 1)
	end
end

local function ConsumeDuplicateDelta(delta, ts)
	for i = #recentExplicit, 1, -1 do
		local rec = recentExplicit[i]
		if math.abs(ts - rec.ts) > 5 then
			table.remove(recentExplicit, i)
		elseif rec.delta == delta and math.abs(ts - rec.ts) <= DEDUPE_WINDOW_SEC then
			table.remove(recentExplicit, i)
			return true
		end
	end
	return false
end

local function NowSec(override)
	if type(override) == "number" and override > 0 then
		return math.floor(override)
	end
	return Agio.Client.Time()
end

-- Local day number of an instant (the days follow the local time zone, see Agio.LocalTime).
local function DayFromSec(sec)
	return Agio.LocalTime.DayOf(sec)
end


-- The layout of the store: `ledgerDays` (one packed string per local day, Agio.AccountingLedger) and `items` (one packed
-- string per item, Agio.AccountingItems). The items are packed without lootedQty, and no ledger entry has the kind "farm".
local function NormalizeKey(k)
	return Agio.ItemKey and Agio.ItemKey.NormalizeAccounting(k) or nil
end

local function TrimString(str)
	if type(str) ~= "string" then
		return nil
	end
	local trimmed = str:gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then
		return nil
	end
	return trimmed
end

---@param realm string|nil
---@return string|nil
function Accounting.NormalizeRealmName(realm)
	local core = Agio.Characters
	if core and type(core.NormalizeRealmKey) == "function" then
		return core.NormalizeRealmKey(realm)
	end
	return nil
end

---@param rawKey string|nil
---@return string|nil, string|nil
local function SplitCharKey(rawKey)
	local trimmed = TrimString(rawKey)
	if not trimmed then
		return nil, nil
	end
	local name, realm = trimmed:match("^([^%-]+)%-(.+)$")
	if not name then
		return trimmed, nil
	end
	local cleanName = TrimString(name)
	if not cleanName then
		return nil, nil
	end
	return cleanName, Accounting.NormalizeRealmName(realm)
end

---@param rawKey string|nil
---@return string|nil
function Accounting.NormalizeCharKey(rawKey)
	local name, normRealm = SplitCharKey(rawKey)
	if not name then
		return nil
	end
	if normRealm then
		return name .. "-" .. normRealm
	end
	return name
end

---@param charKey string|nil
---@return string|nil
local function RealmFromCharKey(charKey)
	local _, normRealm = SplitCharKey(charKey)
	return normRealm
end

-- The lifetime average cost of an item: what was spent over the units bought (boughtTotal / boughtQty).
local function AvgCostOfBought(st)
	return math.floor(((st.boughtTotal or 0) / math.max(1, st.boughtQty or 0)) + 0.5)
end

-- Clock in seconds for log durations (the client clock; 0 when the client has none).
local function Clock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function ElapsedMs(t0)
	return math.max(0, (Clock() - t0) * 1000)
end

-- The accounting store (Agio.db.accounting), created with the current shape when it is missing.
local function EnsureStore()
	local db = Agio.Config.Store()
	if type(db.accounting) ~= "table" then
		db.accounting = {}
	end
	local acc = db.accounting
	if type(acc.items) ~= "table" then acc.items = {} end
	if type(acc.goldByChar) ~= "table" then acc.goldByChar = {} end
	if type(acc.goldDaily) ~= "table" then acc.goldDaily = {} end
	if type(acc.expiredMails) ~= "table" then acc.expiredMails = {} end
	if type(acc.soldMails) ~= "table" then acc.soldMails = {} end
	if type(acc.ledgerDays) ~= "table" then acc.ledgerDays = {} end
	if type(acc.goldMoves) ~= "table" then acc.goldMoves = {} end
	return acc
end

--- Requests the names of the items the store holds (the item catalog queues each id once). The module runs it at login;
--- nothing is read while the module is off.
---@return integer queued the number of items queued now
function Accounting.SeedItemNames()
	local acc = Agio.db and Agio.db.accounting
	if type(acc) ~= "table" or type(acc.items) ~= "table" then
		return 0
	end
	local queued = 0
	for _, key in ipairs(Items.Keys(acc)) do
		if Agio.ItemCatalog.Seed(key) then
			queued = queued + 1
		end
	end
	return queued
end

--- Appends a movement to the accounting ledger. The item of the movement is queued for the item catalog (a throttled
--- request, once per id), so the name lookups keep working for the items the player trades or farms.
---@param acc table the accounting store (Agio.db.accounting)
---@param entry table the ledger entry; itemKey is read when present
local function PushLedger(acc, entry)
	Agio.AccountingLedger.Push(acc, entry)
	if type(entry) == "table" and entry.itemKey and Agio.ItemCatalog and type(Agio.ItemCatalog.Seed) == "function" then
		Agio.ItemCatalog.Seed(entry.itemKey)
	end
end

local function EmitUpdated(kind)
	if Agio.Events and Agio.Events.Emit then
		local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ACCOUNTING_UPDATED) or "ACCOUNTING_UPDATED"
		Agio.Events.Emit(ev, kind)
	end
end

--- The accounting store (the `accounting` table of the saved data), created on first use. The window figures are read from it.
---@return table
function Accounting.Store()
	return EnsureStore()
end

function Accounting.GetCharKey()
	local core = Agio.Characters
	if core and type(core.AccountingKey) == "function" then
		return core.AccountingKey() or "Player-realm"
	end
	return "Player-realm"
end

---@param itemKey string|number
---@param name string|nil
---@param qty number
---@param totalCopper number
---@param nowSec number|nil
function Accounting.RecordBuy(itemKey, name, qty, totalCopper, nowSec)
	local key = NormalizeKey(itemKey)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local total = math.max(0, math.floor(tonumber(totalCopper) or 0))
	if not key or total <= 0 then
		return
	end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local day = DayFromSec(ts)
	local unitPrice = math.floor((total / q) + 0.5)

	local st = Items.Get(acc, key) or Items.NewStats()
	st.boughtQty = (st.boughtQty or 0) + q
	st.boughtTotal = (st.boughtTotal or 0) + total
	st.avgCost = AvgCostOfBought(st)
	Items.Set(acc, key, st)

	PushLedger(acc, {
		ts = ts,
		day = day,
		char = Accounting.GetCharKey(),
		kind = "buy",
		itemKey = key,
		name = tostring(name or key),
		qty = q,
		unitPrice = unitPrice,
		total = total,
		deposit = 0,
	})
	MarkExplicitDelta(-total, type(nowSec) == "number" and nowSec or ts)
	Agio.Log("info", "accounting", "acct.buy", "Recorded AH buy", { itemKey = key, qty = q, total = total })
	EmitUpdated("buy")
end

-- Matches `qty` units of an item of this character to its earliest postings that are not matched yet (a `matched`
-- counter on the "post" ledger entry), so each posting's deposit is lost or returned at most once. Used by expired
-- auctions (their lost deposit), by cancelled auctions (their posting is consumed and no deposit is lost) and by sold
-- auctions (their posting is consumed; the sale figures and the deposit of the sale entry are not changed).
---@param acc table
---@param itemKey string
---@param qty number
---@param nowTs number
---@return number lost  deposit of the matched units, proportional to their quantity (0 without a posting)
local function ConsumePostings(acc, itemKey, qty, nowTs)
	local charKey = Accounting.NormalizeCharKey(Accounting.GetCharKey())
	-- Only the postings are read: the days with no posting are not decoded.
	local ledger = Agio.AccountingLedger.EntriesOfKind(acc, "post")
	local remaining = math.max(0, tonumber(qty) or 0)
	local lost = 0
	for i = 1, #ledger do
		if remaining <= 0 then
			break
		end
		local e = ledger[i]
		if e.kind == "post" and e.itemKey == itemKey and Accounting.NormalizeCharKey(e.char) == charKey and (e.ts or 0) <= nowTs then
			local postQty = math.max(1, tonumber(e.qty) or 1)
			local matched = math.max(0, tonumber(e.matched) or 0)
			local free = postQty - matched
			if free > 0 then
				local take = math.min(free, remaining)
				lost = lost + math.floor(math.max(0, tonumber(e.deposit) or 0) * take / postQty + 0.5)
				e.matched = matched + take
				Agio.AccountingLedger.Changed(acc, e.day)
				remaining = remaining - take
			end
		end
	end
	return lost
end

---@param itemKey string|number
---@param name string|nil
---@param qty number
---@param totalCopper number
---@param nowSec number|nil
---@param meta table|nil
function Accounting.RecordSale(itemKey, name, qty, totalCopper, nowSec, meta)
	local key = NormalizeKey(itemKey)
	if type(key) == "string" and key:sub(1, 5) == "name:" then
		key = nil
	end
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local total = math.max(0, math.floor(tonumber(totalCopper) or 0))
	local displayName = (type(name) == "string" and name ~= "") and name or nil
	-- A sale without an item key is kept (its gold is real) and shown as "Unidentified" by the item breakdown.
	if total <= 0 then
		return
	end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local day = DayFromSec(ts)
	local unitPrice = math.floor((total / q) + 0.5)
	local m = type(meta) == "table" and meta or nil
	local deposit = m and math.max(0, math.floor(tonumber(m.deposit) or 0)) or 0

	if key then
		ConsumePostings(acc, key, q, ts)
		local st = Items.Get(acc, key) or Items.NewStats()
		st.soldQty = (st.soldQty or 0) + q
		st.soldTotal = (st.soldTotal or 0) + total
		Items.Set(acc, key, st)
	end

	PushLedger(acc, {
		ts = ts,
		day = day,
		char = Accounting.GetCharKey(),
		kind = "sale",
		itemKey = key,
		name = displayName or key,
		label = (not displayName and not key) and "unidentified" or nil,
		qty = q,
		unitPrice = unitPrice,
		total = total,
		deposit = deposit,
		source = m and m.source or nil,
		bid = m and m.bid or nil,
		consignment = m and m.consignment or nil,
		buyer = m and m.buyer or nil,
	})
	if not (m and m.fromMoneyEvent) then
		local explicitDelta = (m and tonumber(m.mailMoney)) or total
		MarkExplicitDelta(explicitDelta, type(nowSec) == "number" and nowSec or ts)
	end
	Agio.Log("info", "accounting", "acct.sale", "Recorded AH sale", {
		itemKey = key,
		qty = q,
		total = total,
		deposit = deposit,
		source = m and m.source or "direct",
	})
	EmitUpdated("sale")
end

---@param itemKey string|number
---@param name string|nil
---@param qty number
---@param unitPrice number
---@param deposit number|nil
---@param nowSec number|nil
function Accounting.RecordPost(itemKey, name, qty, unitPrice, deposit, nowSec)
	local key = NormalizeKey(itemKey)
	if not key then return end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local up = math.max(0, math.floor(tonumber(unitPrice) or 0))
	local dep = math.max(0, math.floor(tonumber(deposit) or 0))

	PushLedger(acc, {
		ts = ts,
		day = DayFromSec(ts),
		char = Accounting.GetCharKey(),
		kind = "post",
		itemKey = key,
		name = tostring(name or key),
		qty = q,
		unitPrice = up,
		total = up * q,
		deposit = dep,
	})
	if dep > 0 then
		MarkExplicitDelta(-dep, type(nowSec) == "number" and nowSec or ts)
	end
	EmitUpdated("post")
end

-- A cancelled auction (confirmed by the server): its posting is consumed and the deposit of the matched units is lost,
-- like an expiration, but the units are not counted as expired. Returns false when the item has no key.
---@param itemKey string|number
---@param name string|nil
---@param qty number|nil
---@param unitPrice number|nil
---@param nowSec number|nil
---@return boolean recorded
function Accounting.RecordCancel(itemKey, name, qty, unitPrice, nowSec)
	local key = NormalizeKey(itemKey)
	if not key then
		Agio.Log("warn", "accounting", "cancel.unresolved", "Cancelled auction without a canonical itemKey, not recorded", {
			item = tostring(name or ""),
		})
		return false
	end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local up = math.max(0, math.floor(tonumber(unitPrice) or 0))
	local lost = ConsumePostings(acc, key, q, ts)

	local st = Items.Get(acc, key) or Items.NewStats()
	st.lostDeposit = (st.lostDeposit or 0) + lost
	Items.Set(acc, key, st)

	PushLedger(acc, {
		ts = ts,
		day = DayFromSec(ts),
		char = Accounting.GetCharKey(),
		kind = "cancel",
		itemKey = key,
		name = tostring(name or key),
		qty = q,
		unitPrice = up,
		total = up * q,
		deposit = lost,
	})
	Agio.Log("info", "accounting", "acct.cancel", "Recorded cancelled auction", {
		itemKey = key,
		qty = q,
		lostDeposit = lost,
	})
	EmitUpdated("cancel")
	return true
end

-- An expired auction: the item comes back by mail and the deposit posted with it is lost. The lost deposit is
-- stored on the entry (`deposit`) and summed per item (`expiredQty`, `lostDeposit`). Callers record each mail once
-- (see RecordExpiredMail).
---@param itemKey string|number
---@param name string|nil
---@param qty number|nil
---@param lostDeposit number|nil  deposit lost with this expiration (0 when no posting matched)
---@param nowSec number|nil
---@return boolean recorded
function Accounting.RecordExpire(itemKey, name, qty, lostDeposit, nowSec)
	local key = NormalizeKey(itemKey)
	if not key then
		Agio.Log("warn", "accounting", "expire.unresolved", "Expired auction without a canonical itemKey", {
			item = tostring(name or ""),
		})
		return false
	end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local lost = math.max(0, math.floor(tonumber(lostDeposit) or 0))

	local st = Items.Get(acc, key) or Items.NewStats()
	st.expiredQty = (st.expiredQty or 0) + q
	st.lostDeposit = (st.lostDeposit or 0) + lost
	Items.Set(acc, key, st)

	PushLedger(acc, {
		ts = ts,
		day = DayFromSec(ts),
		char = Accounting.GetCharKey(),
		kind = "expire",
		itemKey = key,
		name = tostring(name or key),
		qty = q,
		unitPrice = 0,
		total = 0,
		deposit = lost,
	})
	EmitUpdated("expire")
	return true
end

-- An NPC purchase. Without an item it is still an expense (the summary counts it); the item breakdown leaves it out.
---@param itemKey string|number|nil
---@param name string|nil
---@param qty number|nil
---@param totalCopper number
---@param nowSec number|nil
---@param meta table|nil  { label = built-in label key, used when there is no name }
function Accounting.RecordVendorBuy(itemKey, name, qty, totalCopper, nowSec, meta)
	local total = math.max(0, math.floor(tonumber(totalCopper) or 0))
	if total <= 0 then
		return
	end
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local day = DayFromSec(ts)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local unitPrice = math.floor((total / q) + 0.5)
	local key = itemKey and NormalizeKey(itemKey) or nil
	local m = type(meta) == "table" and meta or nil
	local display = (type(name) == "string" and name ~= "") and name or (HasItemKey(key) and key) or nil

	if HasItemKey(key) then
		local st = Items.Get(acc, key) or Items.NewStats()
		st.boughtQty = (st.boughtQty or 0) + q
		st.boughtTotal = (st.boughtTotal or 0) + total
		st.avgCost = AvgCostOfBought(st)
		Items.Set(acc, key, st)
	end

	PushLedger(acc, {
		ts = ts,
		day = day,
		char = Accounting.GetCharKey(),
		kind = "vendor_buy",
		itemKey = key or "",
		name = display,
		label = (not display) and ((m and m.label) or Agio.AccountingLabels.DefaultFor("vendor_buy")) or nil,
		qty = q,
		unitPrice = unitPrice,
		total = total,
		deposit = 0,
	})
	Agio.Log("info", "accounting", "acct.vendor_buy", "Recorded NPC purchase", { itemKey = key, qty = q, total = total })
	EmitUpdated("vendor_buy")
end

---@param kind string
---@param name string|nil
---@param amountCopper number
---@param nowSec number|nil
---@param itemKey string|number|nil
---@param qty number|nil
---@param meta table|nil
function Accounting.RecordIncome(kind, name, amountCopper, nowSec, itemKey, qty, meta)
	local amt = math.max(0, math.floor(tonumber(amountCopper) or 0))
	if amt <= 0 then
		return
	end
	local k = INCOME_KINDS[kind] and kind or "income_other"
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local key = itemKey and NormalizeKey(itemKey) or ""
	local m = type(meta) == "table" and meta or nil
	local display = (type(name) == "string" and name ~= "") and name or nil

	PushLedger(acc, {
		ts = ts,
		day = DayFromSec(ts),
		char = Accounting.GetCharKey(),
		kind = k,
		itemKey = key,
		name = display,
		label = (not display) and ((m and m.label) or Agio.AccountingLabels.DefaultFor(k)) or nil,
		labelArg = m and m.labelArg or nil,
		qty = q,
		unitPrice = math.floor((amt / q) + 0.5),
		total = amt,
		deposit = 0,
		source = m and m.source or nil,
		sender = m and m.sender or nil,
	})
	Agio.Log("debug", "accounting", "acct." .. k, "Recorded income", { kind = k, total = amt, source = m and m.source or nil })
	EmitUpdated(k)
end

---@param kind string
---@param name string|nil
---@param amountCopper number
---@param nowSec number|nil
---@param itemKey string|number|nil
---@param qty number|nil
---@param meta table|nil
function Accounting.RecordExpense(kind, name, amountCopper, nowSec, itemKey, qty, meta)
	local amt = math.max(0, math.floor(tonumber(amountCopper) or 0))
	if amt <= 0 then
		return
	end
	local k = EXPENSE_KINDS[kind] and kind or "expense_other"
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local q = math.max(1, math.floor(tonumber(qty) or 1))
	local key = itemKey and NormalizeKey(itemKey) or ""
	local m = type(meta) == "table" and meta or nil
	local display = (type(name) == "string" and name ~= "") and name or nil

	PushLedger(acc, {
		ts = ts,
		day = DayFromSec(ts),
		char = Accounting.GetCharKey(),
		kind = k,
		itemKey = key,
		name = display,
		label = (not display) and ((m and m.label) or Agio.AccountingLabels.DefaultFor(k)) or nil,
		labelArg = m and m.labelArg or nil,
		qty = q,
		unitPrice = math.floor((amt / q) + 0.5),
		total = amt,
		deposit = 0,
		source = m and m.source or nil,
		sender = m and m.sender or nil,
	})
	Agio.Log("debug", "accounting", "acct." .. k, "Recorded expense", { kind = k, total = amt, source = m and m.source or nil })
	EmitUpdated(k)
end

local function PrunePendingMailOps(nowTs)
	local i = 1
	while i <= #pendingMailOps do
		if (pendingMailOps[i].expiresAt or 0) < nowTs then
			table.remove(pendingMailOps, i)
		else
			i = i + 1
		end
	end
end

local function ConsumePendingMailOp(amt, nowTs)
	PrunePendingMailOps(nowTs)
	for i = 1, #pendingMailOps do
		local entry = pendingMailOps[i]
		if entry.mailMoney == amt then
			table.remove(pendingMailOps, i)
			return entry
		end
	end
	for i = 1, #pendingMailOps do
		local entry = pendingMailOps[i]
		if entry.kind == "sale" and entry.mailMoney == 0 and ((entry.netSale or 0) + (entry.deposit or 0)) == amt then
			table.remove(pendingMailOps, i)
			return entry
		end
	end
	return nil
end

-- True when the name or the full name-realm is one of the player's characters (the core registry, Agio.Characters).
---@param target string|nil
---@return boolean
local function IsOwnCharacter(target)
	local core = Agio.Characters
	if not target or target == "" or not core or type(core.GetAll) ~= "function" or type(core.IsSelf) ~= "function" then
		return false
	end
	for _, rec in ipairs(core.GetAll()) do
		if core.IsSelf(target, rec) then
			return true
		end
	end
	return false
end

-- Gold moved between two of the player's own characters: neither income nor expense on either side.
---@param amountCopper number
---@param nowSec number
---@param otherChar string|nil  the other character of the mail (sender or recipient)
local function RecordTransfer(amountCopper, nowSec, otherChar)
	local amt = math.max(0, math.floor(tonumber(amountCopper) or 0))
	if amt <= 0 then
		return
	end
	local acc = EnsureStore()
	PushLedger(acc, {
		ts = nowSec,
		day = DayFromSec(nowSec),
		char = Accounting.GetCharKey(),
		kind = "transfer",
		itemKey = "",
		label = "transfer",
		qty = 1,
		unitPrice = amt,
		total = amt,
		deposit = 0,
		sender = otherChar,
	})
	Agio.Log("info", "accounting", "acct.transfer", "Recorded gold moved between own characters", { total = amt })
	EmitUpdated("transfer")
end

-- Gold received by mail: income, unless the sender is one of the player's characters (then a transfer). The sender is
-- kept on the entry, so the transfer can be matched from either side.
---@param amount number
---@param name string|nil
---@param sender string|nil
---@param ts number
---@return string kind  "transfer" or "mail_gold"
local function RecordMailGold(amount, name, sender, ts)
	if IsOwnCharacter(sender) then
		RecordTransfer(amount, ts, sender)
		return "transfer"
	end
	Accounting.RecordIncome("mail_gold", name, amount, ts, nil, 1, { source = "mail_gold", sender = sender })
	return "mail_gold"
end

-- What ClassifyAndRecordMoneyDelta reads: the state of the player's last explicit actions (the money events they explain).
---@class AccountingPendingVendorBuy
---@field itemKey string|number|nil
---@field name string|nil
---@field qty integer
---@field at number|nil

---@class AccountingPendingMailSend
---@field dest string
---@field subject string
---@field money number
---@field at number

---@class AccountingMoneyContext
---@field isRepair boolean|nil
---@field isQuest boolean|nil
---@field inMerchant boolean|nil
---@field inTaxi boolean|nil
---@field inMail boolean|nil
---@field pendingRepairAt number|nil
---@field pendingQuestAt number|nil
---@field pendingVendorBuy AccountingPendingVendorBuy|nil
---@field pendingMailSend AccountingPendingMailSend|nil

-- Pure testable classifier for PLAYER_MONEY deltas with explicit-action anti-duplication.
---@param delta number
---@param ctx AccountingMoneyContext|nil
---@param nowSec number|nil
---@return string|nil, string|nil
function Accounting.ClassifyAndRecordMoneyDelta(delta, ctx, nowSec)
	local d = tonumber(delta) or 0
	if d == 0 then
		return nil, "zero"
	end
	local exactTs = (type(nowSec) == "number" and nowSec > 0) and nowSec or NowSec()
	if ConsumeDuplicateDelta(d, exactTs) then
		return nil, "duplicate"
	end
	local c = type(ctx) == "table" and ctx or {}
	local ts = math.floor(exactTs)

	if d < 0 then
		local amt = math.floor(math.abs(d) + 0.5)
		local isRepair = (c.isRepair == true)
			or (c.pendingRepairAt and c.pendingRepairAt > 0 and (exactTs - c.pendingRepairAt) <= 3)
		if isRepair then
			Accounting.RecordExpense("repair", nil, amt, ts)
			return "repair", nil
		end
		local vb = type(c.pendingVendorBuy) == "table" and c.pendingVendorBuy or nil
		if vb and (not vb.at or (exactTs - vb.at) <= 3) then
			Accounting.RecordVendorBuy(vb.itemKey, vb.name, vb.qty, amt, ts)
			return "vendor_buy", nil
		end
		if c.inMerchant then
			Accounting.RecordVendorBuy(nil, nil, 1, amt, ts)
			return "vendor_buy", nil
		end
		if c.inTaxi then
			Accounting.RecordExpense("taxi", nil, amt, ts)
			return "taxi", nil
		end
		local pSend = (type(c.pendingMailSend) == "table" and c.pendingMailSend) or pendingMailSend
		if pSend and (pSend.money or 0) > 0 and (not pSend.at or (exactTs - pSend.at) <= PENDING_MAIL_TTL) and amt >= pSend.money then
			local sentMoney = math.floor(pSend.money)
			local dest = (type(pSend.dest) == "string" and pSend.dest ~= "") and pSend.dest or nil
			local kind = "mail_sent"
			if IsOwnCharacter(dest) then
				RecordTransfer(sentMoney, ts, dest)
				kind = "transfer"
			else
				Accounting.RecordExpense("mail_sent", nil, sentMoney, ts, nil, 1, {
					source = "mail_sent",
					sender = dest,
					labelArg = dest,
				})
			end
			-- The postage is paid whoever the recipient is.
			local postage = amt - sentMoney
			if postage > 0 then
				Accounting.RecordExpense("mail_postage", nil, postage, ts, nil, 1, {
					source = "mail_postage",
					sender = dest,
					label = "mail_postage_split",
				})
			end
			if pSend == pendingMailSend then
				pendingMailSend = nil
			end
			return kind, nil
		end
		if c.inMail then
			Accounting.RecordExpense("mail_postage", nil, amt, ts, nil, 1, { source = "mail_postage" })
			return "mail_postage", nil
		end
		Accounting.RecordExpense("expense_other", nil, amt, ts)
		return "expense_other", nil
	end

	local amt = math.floor(d + 0.5)
	if c.inMerchant then
		Accounting.RecordIncome("vendor_sale", nil, amt, ts)
		return "vendor_sale", nil
	end
	local isQuest = (c.isQuest == true)
		or (c.pendingQuestAt and c.pendingQuestAt > 0 and (exactTs - c.pendingQuestAt) <= 4)
	if isQuest then
		Accounting.RecordIncome("quest", nil, amt, ts)
		return "quest", nil
	end

	PrunePendingMailOps(exactTs)
	if c.inMail or #pendingMailOps > 0 then
		local matched = ConsumePendingMailOp(amt, exactTs)
		if matched then
			if matched.kind == "sale" then
				if matched.soldKey then
					local acc = EnsureStore()
					acc.soldMails[matched.soldKey] = ts
					PruneMailKeys(acc.soldMails)
				end
				local netSale = (matched.netSale and matched.netSale > 0) and matched.netSale or amt
				-- The deposit comes back with the sale mail: the gold above the net price is income (ah_refund).
				local refund = ((matched.deposit or 0) > 0) and math.max(0, amt - netSale) or 0
				Accounting.RecordSale(matched.itemKey, matched.itemName, matched.count or 1, netSale, ts, {
					deposit = matched.deposit or 0,
					consignment = matched.consignment or 0,
					bid = matched.bid or 0,
					buyer = matched.buyer,
					source = "ah_mail",
					mailMoney = matched.mailMoney,
					fromMoneyEvent = true,
				})
				-- The sale notice (#256): once per recorded sale, with the net the seller receives after the AH cut.
				if Agio.Events and Agio.Events.Emit and netSale > 0 then
					Agio.Events.Emit("AH_SALE_RECORDED", {
						itemKey = matched.itemKey,
						name = matched.itemName or matched.subject,
						qty = matched.count or 1,
						net = netSale,
					})
				end
				if refund > 0 then
					Accounting.RecordIncome("ah_refund", nil, refund, ts, matched.itemKey, matched.count or 1, {
						source = "ah_refund",
						sender = matched.sender,
					})
				end
				return "sale", nil
			elseif matched.kind == "ah_refund" then
				Accounting.RecordIncome("ah_refund", matched.itemName or matched.subject, amt, ts, matched.itemKey, matched.count or 1, {
					source = "ah_refund",
					sender = matched.sender,
				})
				return "ah_refund", nil
			else
				return RecordMailGold(amt, matched.subject or matched.sender, matched.sender, ts), nil
			end
		end
		if lastMailTake and lastMailTake.mailMoney == amt and (exactTs - (lastMailTake.at or 0)) <= PENDING_MAIL_TTL then
			local snap = lastMailTake
			lastMailTake = nil
			if snap.kind == "mail_gold" then
				return RecordMailGold(amt, snap.subject or snap.sender, snap.sender, ts), nil
			end
		end
		if c.inMail then
			return RecordMailGold(amt, nil, nil, ts), nil
		end
	end

	Accounting.RecordIncome("income_other", nil, amt, ts)
	return "income_other", nil
end

-- Forgets a deleted character by its full accounting key ("Name-realm", see Characters.AccountingKey): its stored gold,
-- its daily gold history and its ledger entries (purchases, sales, postings...) leave the store, so the account
-- views stop counting it. Another character with the same name on another realm is not touched.
---@param charKey string
---@return number removed  gold records and ledger entries removed
function Accounting.ForgetCharacter(charKey)
	local wanted = Accounting.NormalizeCharKey(charKey)
	if not wanted then
		Agio.Log("warn", "accounting", "forget.invalid_key", "Forgetting a character needs its accounting key", {})
		return 0
	end
	local t0 = Clock()
	local acc = EnsureStore()
	local removed = 0
	for k in pairs(acc.goldByChar) do
		if Accounting.NormalizeCharKey(k) == wanted then
			acc.goldByChar[k] = nil
			removed = removed + 1
		end
	end
	removed = removed + Agio.AccountingLedger.RemoveWhere(acc, function(e)
		return Accounting.NormalizeCharKey(e.char) == wanted
	end)
	-- The Hoy points of this character leave with it; the points of the other characters stay.
	local movesLeft = {}
	for _, m in ipairs(acc.goldMoves) do
		if Accounting.NormalizeCharKey(m.char) == wanted then
			removed = removed + 1
		else
			movesLeft[#movesLeft + 1] = m
		end
	end
	acc.goldMoves = movesLeft
	Agio.Log("info", "accounting", "forget.character", "Character forgotten from the accounting", {
		key = wanted,
		removed = removed,
		duration = ElapsedMs(t0),
	})
	EmitUpdated("gold")
	return removed
end

-- The gold of the account: the stored gold of every character of the realm (ruleset), summed.
---@param acc table
---@param targetRealm string|nil
---@return number total
local function RealmTotal(acc, targetRealm)
	local total = 0
	for k, v in pairs(acc.goldByChar) do
		if not targetRealm or RealmFromCharKey(k) == targetRealm then
			total = total + ((type(v) == "table" and tonumber(v.copper)) or 0)
		end
	end
	return total
end

-- One point of the Hoy gold curve: the account gold after a movement of today, with the character that moved. Only
-- today's movements are kept, so the points of earlier days drop first.
local function AppendGoldMove(acc, day, ts, total, char)
	local moves = acc.goldMoves
	while moves[1] and moves[1].day < day do
		table.remove(moves, 1)
	end
	moves[#moves + 1] = { ts = ts, day = day, copper = total, char = char }
end

-- Stores the gold of a character. A change of its gold is a movement: it adds one point to the Hoy curve.
function Accounting.RecordGoldSnapshot(charKey, copper, nowSec)
	local ck = Accounting.NormalizeCharKey(charKey) or Accounting.GetCharKey()
	local targetRealm = RealmFromCharKey(ck)
	local amt = math.max(0, math.floor(tonumber(copper) or 0))
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local day = DayFromSec(ts)

	local previous = acc.goldByChar[ck]
	local previousCopper = type(previous) == "table" and tonumber(previous.copper) or nil
	acc.goldByChar[ck] = { copper = amt, updatedAt = ts }

	local total = RealmTotal(acc, targetRealm)
	acc.goldDaily[day] = { total = total }
	if previousCopper ~= nil and previousCopper ~= amt then
		AppendGoldMove(acc, day, ts, total, ck)
	end
	EmitUpdated("gold")
end

---@param itemKey string|number
---@return table|nil
function Accounting.GetItemStats(itemKey)
	local key = NormalizeKey(itemKey)
	if not key then return nil end
	local acc = EnsureStore()
	return Items.Get(acc, key)
end

-- The local hour number of an instant and the instant at which a local hour begins.
local function LocalHourNumber(sec)
	return math.floor((sec + Agio.LocalTime.OffsetSec(sec)) / 3600)
end

-- The x-axis text of a day of the gold chart, as the prototype draws it: "Hoy" for today, the weekday for the 7 days, and
-- "d mon" for the longer periods. The day's noon is read, so a daylight saving change never moves it to another day.
local function DayAxisText(d, today, range)
	if d == today then
		return Agio.AccountingLabels.Text("today")
	end
	if type(_G.date) ~= "function" then
		return ""
	end
	local guess = d * 86400
	local noon = guess - Agio.LocalTime.OffsetSec(guess) + 12 * 3600
	if range == "7D" then
		return Agio.AccountingLabels.Text("weekday_" .. tostring(tonumber(_G.date("%w", noon)) or 0))
	end
	local month = tonumber(_G.date("%m", noon)) or 1
	return tostring(tonumber(_G.date("%d", noon)) or 0) .. " " .. Agio.AccountingLabels.Text("month_" .. tostring(month))
end

local function LocalHourStart(hour)
	local guess = hour * 3600
	return guess - Agio.LocalTime.OffsetSec(guess)
end

-- The cash change of one ledger movement (what the gold line subtracts for points older than it). A sale carries the
-- net amount received; the auction cut is not a cash change. The deposit of a posting or cancellation is its deposit.
-- An own-character transfer has no stored direction and is ignored: it nets zero for the account.
local function CashDelta(e)
	local kind = e.kind
	local total = tonumber(e.total) or 0
	local deposit = tonumber(e.deposit) or 0
	if kind == "sale" or kind == "vendor_sale" or kind == "mail_gold" or kind == "ah_refund"
		or kind == "quest" or kind == "income_other" then
		return total
	end
	if kind == "buy" or kind == "vendor_buy" then
		return -total
	end
	if kind == "post" or kind == "cancel" then
		return -deposit
	end
	if kind == "repair" or kind == "taxi" or kind == "mail_postage" or kind == "mail_sent" or kind == "expense_other" then
		return -total
	end
	return 0
end

-- Reads the current gold of the target realm (ruleset), shared by GetCurrentGold, GetGoldBreakdown and GetGoldSeries so
-- the current gold card always equals the chart's last point. For the character being played, live GetMoney() is used
-- when available so the value is never behind the last snapshot.
---@param acc table
---@param charKey string|nil
---@return table { filterKey, targetRealm, selfKey, total, count, byChar }
local function ReadRealmGold(acc, charKey)
	local filterKey = nil
	if charKey ~= nil and charKey ~= "" and charKey ~= "all" then
		filterKey = Accounting.NormalizeCharKey(charKey) or charKey
	end
	local selfKey = Accounting.NormalizeCharKey(Accounting.GetCharKey())
	local targetRealm = RealmFromCharKey(filterKey or selfKey)
	local byChar = {}
	local total, count = 0, 0
	for k, v in pairs(acc.goldByChar) do
		local nk = Accounting.NormalizeCharKey(k) or k
		if not targetRealm or RealmFromCharKey(nk) == targetRealm then
			local copper = (type(v) == "table" and tonumber(v.copper)) or 0
			if byChar[nk] == nil then
				count = count + 1
			else
				total = total - byChar[nk]
			end
			byChar[nk] = copper
			total = total + copper
		end
	end
	if selfKey and type(_G.GetMoney) == "function" and (not targetRealm or RealmFromCharKey(selfKey) == targetRealm) then
		local live = tonumber(_G.GetMoney())
		if live ~= nil then
			local amt = math.max(0, math.floor(live))
			if byChar[selfKey] == nil then
				count = count + 1
			else
				total = total - byChar[selfKey]
			end
			byChar[selfKey] = amt
			total = total + amt
		end
	end
	return {
		filterKey = filterKey,
		targetRealm = targetRealm,
		selfKey = selfKey,
		total = total,
		count = count,
		byChar = byChar,
	}
end

--- Current gold for one character or the whole realm ("all" or nil).
--- A selected character with no stored gold (and not the live player) returns copper = nil, characters = 0.
---@param charKey string|nil
---@return table { copper: number|nil, characters: number }
function Accounting.GetCurrentGold(charKey)
	local acc = EnsureStore()
	local data = ReadRealmGold(acc, charKey)
	if data.filterKey then
		local copper = data.byChar[data.filterKey]
		if copper == nil then
			return { copper = nil, characters = 0 }
		end
		return { copper = copper, characters = 1 }
	end
	return { copper = data.total, characters = data.count }
end

--- Per-character gold on the current realm, largest first (for the current gold card tooltip).
---@return table[] { key, name, copper }
function Accounting.GetGoldBreakdown()
	local acc = EnsureStore()
	local data = ReadRealmGold(acc, nil)
	local out = {}
	for nk, copper in pairs(data.byChar) do
		local name = nk:match("^([^%-]+)") or nk
		out[#out + 1] = {
			key = nk,
			name = name,
			copper = copper,
		}
	end
	table.sort(out, function(a, b)
		if a.copper ~= b.copper then
			return a.copper > b.copper
		end
		local na, nb = string.lower(a.name), string.lower(b.name)
		if na ~= nb then
			return na < nb
		end
		return a.key < b.key
	end)
	return out
end

-- The gold curve. "1D" (Hoy) is the 24 local hours that end with the current one (one point per hour); "7D" is the
-- 7 local days that end with today (one point per day); the 30D and 90D ranges keep one point per recorded day. Both
-- series are computed from the current gold (goldByChar of the realm) and the cash movements of the ledger of the window:
-- the value at a point is the current gold minus the cash movements after that point. No daily balance is stored for the
-- curve. The character line is the selected character's gold, or the average per character (account / characters) when
-- charKey is nil or "all". "1A" and any unknown key read as "30D" (Agio.LocalTime.NormalizePeriod).
---@param rangeKey string|nil
---@param nowDay number|nil   local day key (defaults to the day of nowSec)
---@param nowSec number|nil   instant of "now" for the 1D window (defaults to the client clock)
---@param charKey string|nil  character filter (nil or "all" for every character)
---@return table[]  { label, account, character }
function Accounting.GetGoldSeries(rangeKey, nowDay, nowSec, charKey)
	local acc = EnsureStore()
	local now = tonumber(nowSec) or NowSec()
	local today = nowDay or DayFromSec(now)
	local range = Agio.LocalTime.NormalizePeriod(rangeKey)
	local data = ReadRealmGold(acc, charKey)
	local filterKey = data.filterKey
	local targetRealm = data.targetRealm
	local currentAccount, charCount, charGold = data.total, data.count, data.byChar
	local currentChar = filterKey and (charGold[filterKey] or 0) or nil

	local function LoadMoves(fromDay)
		local out = {}
		local entries = Agio.AccountingLedger.EntriesBetween(acc, fromDay, today)
		for i = 1, #entries do
			local e = entries[i]
			local delta = CashDelta(e)
			if delta ~= 0 then
				local ck = Accounting.NormalizeCharKey(e.char) or e.char
				if not targetRealm or RealmFromCharKey(ck) == targetRealm then
					local ts = tonumber(e.ts) or 0
					if ts <= now then
						out[#out + 1] = { ts = ts, day = tonumber(e.day) or DayFromSec(ts), char = ck, delta = delta }
					end
				end
			end
		end
		return out
	end

	local function CharacterOf(account, accountDelta, charDelta)
		if filterKey then
			return currentChar - charDelta
		end
		if charCount > 0 then
			return account / charCount
		end
		return 0
	end

	if range == "1D" then
		local hourNow = LocalHourNumber(now)
		local firstHour = hourNow - 23
		local moves = LoadMoves(DayFromSec(LocalHourStart(firstHour)))
		local pts = {}
		for hour = firstHour, hourNow do
			local endSec = LocalHourStart(hour + 1)
			local accountDelta, charDelta = 0, 0
			for i = 1, #moves do
				local m = moves[i]
				if m.ts >= endSec then
					accountDelta = accountDelta + m.delta
					if filterKey and m.char == filterKey then
						charDelta = charDelta + m.delta
					end
				end
			end
			local account = currentAccount - accountDelta
			pts[#pts + 1] = {
				label = Agio.LocalTime.HourText(LocalHourStart(hour)),
				account = account,
				character = CharacterOf(account, accountDelta, charDelta),
			}
		end
		return pts
	end

	local window = (range == "7D") and 7 or Agio.LocalTime.PeriodDays(range)
	local startDay = today - window
	local moves = LoadMoves(startDay)
	local function AddDay(pts, d)
		local accountDelta, charDelta = 0, 0
		for i = 1, #moves do
			local m = moves[i]
			if m.day > d then
				accountDelta = accountDelta + m.delta
				if filterKey and m.char == filterKey then
					charDelta = charDelta + m.delta
				end
			end
		end
		local account = currentAccount - accountDelta
		local delta = today - d
		pts[#pts + 1] = {
			label = (delta == 0) and Agio.AccountingLabels.Text("today") or ("-" .. tostring(delta) .. "d"),
			axisLabel = DayAxisText(d, today, range),
			account = account,
			character = CharacterOf(account, accountDelta, charDelta),
		}
	end

	if range == "7D" then
		local pts = {}
		for d = today - 6, today do
			AddDay(pts, d)
		end
		return pts
	end

	local dayKeys = {}
	for d in pairs(acc.goldDaily) do
		local dn = tonumber(d)
		if dn and dn >= startDay and dn <= today then
			dayKeys[#dayKeys + 1] = dn
		end
	end
	table.sort(dayKeys)
	local pts = {}
	for i = 1, #dayKeys do
		local d = dayKeys[i]
		local rec = acc.goldDaily[d]
		if type(rec) == "table" then
			AddDay(pts, d)
		end
	end
	return pts
end

-- Compacts the past days of the ledger (same amounts, fewer rows) and logs it when a day was compacted.
local function CompactLedger(acc, ts)
	local cDays, rBefore, rAfter = Agio.AccountingLedger.Compact(acc, ts)
	if cDays > 0 then
		Agio.Log("info", "accounting", "ledger.compact", "Compacted past accounting ledger days", {
			days = cDays,
			before = rBefore,
			after = rAfter,
		})
	end
end

-- Login: the movements older than the retention window leave the store (whole days, Agio.AccountingLedger.Purge), and so
-- do the gold days older than it. The window is the data retention preference (Core/DataRetention.lua), read now: "forever"
-- keeps everything, so nothing is purged and the skip is logged. The per-item stats of an item are kept while the item is
-- owned, whatever their age; an item that is not owned and has no movement left in the window is forgotten. The ledger is
-- compacted in every case (compaction keeps every amount). Logs the counts and the duration.
---@param nowSec number|nil
---@return table removed  { movements, days, goldDays, items }
function Accounting.PurgeRetention(nowSec)
	local t0 = Clock()
	local acc = EnsureStore()
	local ts = NowSec(nowSec)
	local retentionDays = Agio.DataRetention.Days(Agio.Config.Get("dataRetention"))
	if retentionDays == nil then
		CompactLedger(acc, ts)
		Agio.Log("info", "accounting", "retention.skipped", "Accounting kept forever, nothing purged", {
			retention = Agio.DataRetention.FOREVER,
			duration = ElapsedMs(t0),
		})
		return { movements = 0, days = 0, goldDays = 0, items = 0 }
	end

	local movements, days = Agio.AccountingLedger.Purge(acc, ts, retentionDays)
	CompactLedger(acc, ts)

	local goldCut = DayFromSec(ts) - retentionDays
	local goldDays = 0
	for day in pairs(acc.goldDaily) do
		local dn = tonumber(day)
		if dn and dn < goldCut then
			acc.goldDaily[day] = nil
			goldDays = goldDays + 1
		end
	end

	local moved = Agio.AccountingLedger.ItemKeys(acc)
	local owned = {}
	if Agio.Inventory and type(Agio.Inventory.GetTotals) == "function" then
		for key in pairs(Agio.Inventory.GetTotals({ scope = "account" })) do
			owned[key] = true
		end
	end
	local items = 0
	local keys = Items.Keys(acc)
	for i = 1, #keys do
		if not owned[keys[i]] and not moved[keys[i]] then
			Items.Remove(acc, keys[i])
			items = items + 1
		end
	end

	Agio.Log("info", "accounting", "retention.purge", "Accounting older than the retention window purged", {
		movements = movements,
		days = days,
		goldDays = goldDays,
		items = items,
		retentionDays = retentionDays,
		duration = ElapsedMs(t0),
	})
	return { movements = movements, days = days, goldDays = goldDays, items = items }
end

function Accounting.ResetForTests()
	if Agio.db then
		Agio.db.accounting = nil
	end
	recentExplicit = {}
	pendingMailOps = {}
	pendingExpiredOps = {}
	lastCapturedMail = nil
	expiredSnapshot = {}
	lastMailTake = nil
	pendingMailSend = nil
	nameToItemKey = {}
	lastMoney = nil
	inMerchant = false
	inTaxi = false
	inMail = false
	pendingRepairAt = 0
	pendingQuestAt = 0
	pendingVendorBuy = nil
	suppressMailHooks = 0
end

local function NormalizeNameKey(name)
	if type(name) ~= "string" then
		return ""
	end
	return name:gsub("^%s+", ""):gsub("%s+$", ""):lower()
end

-- Resolves the canonical itemKey of an item name. The steps run in order and the first one that answers wins; each
-- resolution is logged at debug with its step. A name already resolved in this session is answered from the memo
-- without a log line:
--   catalog   Agio.ItemCatalog.FindByName (client-language names of the item table) -> "i:<id>"
--   ledger    an earlier post, buy or other entry of the accounting ledger with that name
--   client    GetItemInfo(name), the item link the client returns
local function ResolveItemKeyByName(itemName)
	local clean = type(itemName) == "string" and itemName:gsub("^%s+", ""):gsub("%s+$", "") or ""
	if clean == "" then
		Agio.Log("warn", "Accounting", "unresolved_item_name", "Empty item name cannot resolve canonical itemKey")
		return nil
	end
	local low = clean:lower()
	local function Resolved(step, key)
		nameToItemKey[low] = key
		Agio.Log("debug", "Accounting", "item_key.resolved", "Item name resolved to an itemKey",
			{ itemName = clean, itemKey = key, step = step })
		return key
	end
	if nameToItemKey[low] then
		return nameToItemKey[low]
	end

	-- 0. Item catalog (i:<id>)
	local catalog = Agio.ItemCatalog
	if catalog and type(catalog.FindByName) == "function" then
		local id = catalog.FindByName(clean)
		if id then
			return Resolved("catalog", "i:" .. tostring(id))
		end
	end

	-- 1. Prior post/buy/other entries in accounting ledger
	-- The movements are read from the newest day back, each day newest first (the order of the first match).
	local acc = Agio.db and Agio.db.accounting
	if type(acc) == "table" then
		local fallbackKey = nil
		local days = Agio.AccountingLedger.DayKeys(acc)
		for d = #days, 1, -1 do
			local ledger = Agio.AccountingLedger.DayEntries(acc, days[d])
			for i = #ledger, 1, -1 do
				local e = ledger[i]
				if type(e) == "table" and type(e.itemKey) == "string" and (e.itemKey:match("^i:%d+") or e.itemKey:match("^p:%d+")) then
					if NormalizeNameKey(e.name) == low then
						if e.kind == "post" or e.kind == "buy" then
							return Resolved("ledger", e.itemKey)
						elseif not fallbackKey then
							fallbackKey = e.itemKey
						end
					end
				end
			end
		end
		if fallbackKey then
			return Resolved("ledger", fallbackKey)
		end
	end

	-- 2. WoW GetItemInfo(itemName)
	if Agio.Client.Has("GetItemInfo") then
		local _, link = Agio.Client.GetItemInfo(clean)
		local id = type(link) == "string" and link:match("item:(%d+)") or nil
		if id then
			return Resolved("client", "i:" .. id)
		end
	end

	Agio.Log("warn", "Accounting", "unresolved_item_name", "Could not resolve canonical itemKey by name", { itemName = clean })
	return nil
end

-- Canonical itemKey of an item link ("i:<id>"), or nil.
local function ItemKeyFromLink(link)
	local id = type(link) == "string" and link:match("item:(%d+)") or nil
	if id then
		return "i:" .. id
	end
	return nil
end

-- Canonical itemKey of an inbox attachment: its link first, then the item name of the mail.
local function ResolveMailItemKey(mailIndex, resolvedName)
	if type(_G.GetInboxItemLink) == "function" then
		local key = ItemKeyFromLink(_G.GetInboxItemLink(mailIndex, 1))
		if key then
			return key
		end
	end
	if resolvedName then
		return ResolveItemKeyByName(resolvedName)
	end
	return nil
end

-- The first attachment of an inbox mail, read while the client still holds it. nil when the client gives no item or
-- no count for it (after the item was taken, for example): a count that cannot be read is never recorded as 1.
---@param mailIndex number
---@return table|nil att  { name, link, count }
local function ReadInboxAttachment(mailIndex)
	if type(_G.GetInboxItem) ~= "function" then
		return nil
	end
	local name, itemID, _, attachCount = _G.GetInboxItem(mailIndex, 1)
	if name == nil and itemID == nil then
		return nil
	end
	local count = tonumber(attachCount)
	if not count or count < 1 then
		return nil
	end
	local link = (type(_G.GetInboxItemLink) == "function") and _G.GetInboxItemLink(mailIndex, 1) or nil
	return { name = (type(name) == "string" and name ~= "") and name or nil, link = link, count = math.floor(count) }
end

-- Position-independent base key for a sold mail (no mailIndex, so inbox shifts never collide or duplicate).
local function SaleBaseKey(sender, subject, itemKeyOrName, count, mailMoney, bid, consignment, textCreated)
	return table.concat({
		"sale",
		tostring(sender or ""),
		tostring(subject or ""),
		tostring(itemKeyOrName or ""),
		tostring(count or 1),
		tostring(mailMoney or 0),
		tostring(bid or 0),
		tostring(consignment or 0),
		tostring(textCreated or ""),
	}, "|")
end

-- Position-independent base key for an expired mail (no mailIndex and no ticking daysLeft).
local function ExpiredBaseKey(sender, subject, itemKey, count, textCreated)
	return table.concat({
		"expire",
		tostring(sender or ""),
		tostring(subject or ""),
		tostring(itemKey or ""),
		tostring(count or 1),
		tostring(textCreated or ""),
	}, "|")
end

local function IsExpiredSubject(subject)
	return Agio.AuctionMail.MatchSubject(subject, "expired")
end

local function DetectAuctionMailKind(sender, subject, invoiceType, mailMoney, bid)
	if invoiceType == "seller" and (mailMoney > 0 or bid > 0) then
		return "sale", nil
	end

	local isSold, soldItem = Agio.AuctionMail.MatchSubject(subject, "sold")
	if isSold and (mailMoney > 0 or bid > 0) then
		return "sale", soldItem
	end

	local isOutbid, outbidItem = Agio.AuctionMail.MatchSubject(subject, "outbid")
	if isOutbid then
		return "ah_refund", outbidItem
	end

	local isExpired, expItem = IsExpiredSubject(subject)
	if isExpired then
		return "expired", expItem
	end

	local isRemoved, remItem = Agio.AuctionMail.MatchSubject(subject, "removed")
	if isRemoved then
		return "ah_refund", remItem
	end

	local isWon, wonItem = Agio.AuctionMail.MatchSubject(subject, "won")
	if isWon or invoiceType == "buyer" then
		if mailMoney > 0 then
			return "ah_refund", wonItem
		end
		return nil, wonItem
	end

	-- Extra signal, reached only when no auction subject matched: an auction-house sender with gold (never required).
	if Agio.AuctionMail.IsSender(sender) and mailMoney > 0 then
		return "ah_refund", nil
	end

	if mailMoney > 0 then
		return "mail_gold", nil
	end
	return nil, nil
end

-- Counts how many collectible mails in the current inbox share `targetBase` (either sale or expired).
-- Falls back to `1` when GetInboxNumItems is unavailable (e.g. unit-test stubs that only mock slot 1).
local function CountMatchingInboxMails(kind, targetBase)
	if type(_G.GetInboxNumItems) ~= "function" or type(_G.GetInboxHeaderInfo) ~= "function" then
		return 1
	end
	local n = math.floor(tonumber((_G.GetInboxNumItems())) or 0)
	if n <= 0 then
		return 1
	end
	local matches = 0
	for i = 1, n do
		local _, _, sender, subject, mailMoney, cod, _, _, _, _, textCreated = _G.GetInboxHeaderInfo(i)
		cod = math.max(0, math.floor(tonumber(cod) or 0))
		if cod <= 0 then
			mailMoney = math.max(0, math.floor(tonumber(mailMoney) or 0))
			if kind == "expired" then
				local isExpired, expItem = IsExpiredSubject(subject)
				if isExpired then
					local att = ReadInboxAttachment(i)
					if att then
						local iName = att.name or ((type(expItem) == "string" and expItem ~= "") and expItem or nil)
						local iKey = ItemKeyFromLink(att.link) or (iName and ResolveItemKeyByName(iName)) or nil
						if iKey and ExpiredBaseKey(sender, subject, iKey, att.count, textCreated) == targetBase then
							matches = matches + 1
						end
					end
				end
			elseif kind == "sale" then
				local invoiceType, invItem, _, invBid, _, invDeposit, invConsignment, _, _, _, invCount = nil, nil, nil, 0, 0, 0, 0, nil, nil, nil, 1
				if type(_G.GetInboxInvoiceInfo) == "function" then
					invoiceType, invItem, _, invBid, _, invDeposit, invConsignment, _, _, _, invCount = _G.GetInboxInvoiceInfo(i)
				end
				local bid = math.max(0, math.floor(tonumber(invBid) or 0))
				local deposit = math.max(0, math.floor(tonumber(invDeposit) or 0))
				local consignment = math.max(0, math.floor(tonumber(invConsignment) or 0))
				local count = math.max(1, math.floor(tonumber(invCount) or 1))
				local detected, soldItem = DetectAuctionMailKind(sender, subject, invoiceType, mailMoney, bid)
				if detected == "sale" then
					local effectiveMoney = (mailMoney > 0) and mailMoney or math.max(0, bid + deposit - consignment)
					if effectiveMoney > 0 then
						local rName = (type(invItem) == "string" and invItem ~= "") and invItem
							or (type(soldItem) == "string" and soldItem ~= "" and soldItem)
							or nil
						local iKey = ResolveMailItemKey(i, rName)
						if SaleBaseKey(sender, subject, iKey or tostring(rName or ""), count, effectiveMoney, bid, consignment, textCreated) == targetBase then
							matches = matches + 1
						end
					end
				end
			end
		end
	end
	return math.max(1, matches)
end

local function PrunePendingExpiredOps(nowTs)
	local i = 1
	while i <= #pendingExpiredOps do
		if (pendingExpiredOps[i].expiresAt or 0) < nowTs then
			table.remove(pendingExpiredOps, i)
		else
			i = i + 1
		end
	end
end

local function CommitExpiredOp(acc, op)
	acc.expiredMails[op.stableKey] = op.now
	PruneMailKeys(acc.expiredMails)
	local lost = ConsumePostings(acc, op.itemKey, op.count, op.now)
	Accounting.RecordExpire(op.itemKey, op.itemName or op.itemKey, op.count, lost, op.now)
	Agio.Log("info", "accounting", "expire.record", "Recorded expired auction", {
		itemKey = op.itemKey,
		qty = op.count,
		lostDeposit = lost,
		fromSnapshot = op.fromSnapshot == true,
	})
end

-- Drops persisted mail keys once all matching mails have left the inbox and no take for that signature is in flight,
-- so future identical sales/expirations are never skipped across sessions.
local function PruneAbsentMailKeys(keysByMail, activeBases, pendingBases)
	for k in pairs(keysByMail) do
		local base = type(k) == "string" and k:match("^(.*)|#%d+$") or nil
		if base and (activeBases[base] or 0) == 0 and not pendingBases[base] then
			keysByMail[k] = nil
		end
	end
end

-- Queues an "Auction expired" mail take without writing acc.expiredMails, ConsumePostings or RecordExpire until
-- MAIL_INBOX_UPDATE confirms the attachment actually left the inbox. The deduplication key uses the position-independent
-- mail signature plus the count of matching mails currently in the inbox (never mailIndex).
---@param mailIndex number
---@param sender string|nil
---@param subject string|nil
---@param textCreated any
---@param subjectItem string|nil
---@param now number
---@return table|nil record
---@return boolean skipped
local function PrepareExpiredTake(mailIndex, sender, subject, textCreated, subjectItem, now)
	local liveAtt = ReadInboxAttachment(mailIndex)
	local att = liveAtt
	local fromSnapshot = false
	if not att then
		local snap = expiredSnapshot[mailIndex]
		if snap and snap.sender == sender and snap.subject == subject and snap.textCreated == textCreated then
			att = snap
			fromSnapshot = true
		end
	end
	if not att then
		Agio.Log("warn", "accounting", "expire.attachment_unreadable", "Expired auction mail taken without a readable attachment, not recorded", {
			mailIndex = mailIndex,
		})
		return nil, false
	end

	local itemName = att.name or ((type(subjectItem) == "string" and subjectItem ~= "") and subjectItem or nil)
	local itemKey = ItemKeyFromLink(att.link) or (itemName and ResolveItemKeyByName(itemName)) or nil
	if not itemKey then
		Agio.Log("warn", "accounting", "expire.unresolved_mail", "Expired auction mail without a resolvable item", {
			subject = tostring(subject or ""),
		})
		return nil, false
	end

	local acc = EnsureStore()
	local count = att.count
	local baseKey = ExpiredBaseKey(sender, subject, itemKey, count, textCreated)
	local inboxCount = liveAtt and CountMatchingInboxMails("expired", baseKey) or 1
	local stableKey = baseKey .. "|#" .. tostring(inboxCount)
	if acc.expiredMails[stableKey] ~= nil then
		Agio.Log("debug", "accounting", "expire.dedupe_skip", "Expired mail already recorded, skipped", {
			itemKey = itemKey,
			qty = count,
		})
		return nil, true
	end

	PrunePendingExpiredOps(now)
	for i = 1, #pendingExpiredOps do
		local op = pendingExpiredOps[i]
		if op.stableKey == stableKey then
			op.now = now
			op.expiresAt = now + PENDING_MAIL_TTL
			return { kind = "expired", itemKey = itemKey, qty = count, pending = true }, false
		end
	end

	pendingExpiredOps[#pendingExpiredOps + 1] = {
		stableKey = stableKey,
		baseKey = baseKey,
		beforeCount = liveAtt and inboxCount or 1,
		itemKey = itemKey,
		itemName = itemName,
		count = count,
		now = now,
		expiresAt = now + PENDING_MAIL_TTL,
		fromSnapshot = fromSnapshot,
	}
	return { kind = "expired", itemKey = itemKey, qty = count, pending = true }, false
end

-- Reads the attachments of the expired-auction mails still in the mailbox and confirms any pending expired takes whose
-- attachment disappeared from the inbox. Also prunes stale dedupe keys whose mails are no longer in the inbox.
function Accounting.RefreshExpiredSnapshot()
	local previous = expiredSnapshot
	expiredSnapshot = {}
	if type(_G.GetInboxNumItems) ~= "function" or type(_G.GetInboxHeaderInfo) ~= "function" then
		return
	end
	local activeExpiredBases = {}
	local activeSaleBases = {}
	local n = math.floor(tonumber((_G.GetInboxNumItems())) or 0)
	for i = 1, n do
		local _, _, sender, subject, mailMoney, cod, _, _, _, _, textCreated = _G.GetInboxHeaderInfo(i)
		cod = math.max(0, math.floor(tonumber(cod) or 0))
		mailMoney = math.max(0, math.floor(tonumber(mailMoney) or 0))
		if cod <= 0 then
			local isExpired, expItem = IsExpiredSubject(subject)
			if isExpired then
				local att = ReadInboxAttachment(i)
				if att then
					local iName = att.name or ((type(expItem) == "string" and expItem ~= "") and expItem or nil)
					local iKey = ItemKeyFromLink(att.link) or (iName and ResolveItemKeyByName(iName)) or nil
					if iKey then
						local bKey = ExpiredBaseKey(sender, subject, iKey, att.count, textCreated)
						activeExpiredBases[bKey] = (activeExpiredBases[bKey] or 0) + 1
					end
				end
				local old = previous[i]
				if not att and old and old.sender == sender and old.subject == subject and old.textCreated == textCreated then
					att = old
				end
				if att then
					att.sender = sender
					att.subject = subject
					att.textCreated = textCreated
					expiredSnapshot[i] = att
				end
			else
				local invoiceType, invItem, _, invBid, _, invDeposit, invConsignment, _, _, _, invCount = nil, nil, nil, 0, 0, 0, 0, nil, nil, nil, 1
				if type(_G.GetInboxInvoiceInfo) == "function" then
					invoiceType, invItem, _, invBid, _, invDeposit, invConsignment, _, _, _, invCount = _G.GetInboxInvoiceInfo(i)
				end
				local bid = math.max(0, math.floor(tonumber(invBid) or 0))
				local deposit = math.max(0, math.floor(tonumber(invDeposit) or 0))
				local consignment = math.max(0, math.floor(tonumber(invConsignment) or 0))
				local count = math.max(1, math.floor(tonumber(invCount) or 1))
				local detected, soldItem = DetectAuctionMailKind(sender, subject, invoiceType, mailMoney, bid)
				if detected == "sale" then
					local effectiveMoney = (mailMoney > 0) and mailMoney or math.max(0, bid + deposit - consignment)
					if effectiveMoney > 0 then
						local rName = (type(invItem) == "string" and invItem ~= "") and invItem
							or (type(soldItem) == "string" and soldItem ~= "" and soldItem)
							or nil
						local iKey = ResolveMailItemKey(i, rName)
						local sBase = SaleBaseKey(sender, subject, iKey or tostring(rName or ""), count, effectiveMoney, bid, consignment, textCreated)
						activeSaleBases[sBase] = (activeSaleBases[sBase] or 0) + 1
					end
				end
			end
		end
	end

	local now = NowSec()
	PrunePendingExpiredOps(now)
	local acc = EnsureStore()
	if #pendingExpiredOps > 0 then
		local committedDelta = {}
		local remaining = {}
		for i = 1, #pendingExpiredOps do
			local op = pendingExpiredOps[i]
			local cur = activeExpiredBases[op.baseKey] or 0
			local used = committedDelta[op.baseKey] or 0
			if (cur + used) < op.beforeCount then
				committedDelta[op.baseKey] = used + 1
				CommitExpiredOp(acc, op)
			else
				remaining[#remaining + 1] = op
			end
		end
		pendingExpiredOps = remaining
	end

	local pendingExpBases = {}
	for i = 1, #pendingExpiredOps do
		pendingExpBases[pendingExpiredOps[i].baseKey] = true
	end
	PruneAbsentMailKeys(acc.expiredMails, activeExpiredBases, pendingExpBases)

	PrunePendingMailOps(now)
	local pendingSaleBases = {}
	for i = 1, #pendingMailOps do
		local b = pendingMailOps[i].saleBase
		if b then
			pendingSaleBases[b] = true
		end
	end
	PruneAbsentMailKeys(acc.soldMails, activeSaleBases, pendingSaleBases)
end

-- Public helper invoked by hooks and MailFSM before taking inbox money/items.
---@param mailIndex number
---@param nowSec number|nil
---@return table|nil
function Accounting.CaptureInboxTake(mailIndex, nowSec)
	if type(mailIndex) ~= "number" or mailIndex < 1 then
		return nil
	end
	local sender, subject, mailMoney, cod, daysLeft, hasItem, textCreated = nil, nil, 0, 0, nil, 0, nil
	if type(_G.GetInboxHeaderInfo) == "function" then
		local _, _, hSender, hSubject, hMoney, hCod, hDaysLeft, hHasItem, _, _, hTextCreated = _G.GetInboxHeaderInfo(mailIndex)
		sender = hSender
		subject = hSubject
		mailMoney = math.max(0, math.floor(tonumber(hMoney) or 0))
		cod = math.max(0, math.floor(tonumber(hCod) or 0))
		daysLeft = hDaysLeft
		hasItem = math.max(0, math.floor(tonumber(hHasItem) or 0))
		textCreated = hTextCreated
	end
	if cod > 0 then
		return nil
	end

	local invoiceType, itemName, playerName, bid, buyout, deposit, consignment, count = nil, nil, nil, 0, 0, 0, 0, 1
	if type(_G.GetInboxInvoiceInfo) == "function" then
		local invType, invItem, invPlayer, invBid, invBuyout, invDeposit, invConsignment, _, _, _, invCount = _G.GetInboxInvoiceInfo(mailIndex)
		invoiceType = invType
		itemName = invItem
		playerName = invPlayer
		bid = math.max(0, math.floor(tonumber(invBid) or 0))
		buyout = math.max(0, math.floor(tonumber(invBuyout) or 0))
		deposit = math.max(0, math.floor(tonumber(invDeposit) or 0))
		consignment = math.max(0, math.floor(tonumber(invConsignment) or 0))
		count = math.max(1, math.floor(tonumber(invCount) or 1))
	end

	local kind, subjectItem = DetectAuctionMailKind(sender, subject, invoiceType, mailMoney, bid)
	if not kind then
		return nil
	end
	local now = (type(nowSec) == "number" and nowSec > 0) and nowSec or NowSec()
	if kind == "expired" then
		-- The expiration is queued now and committed only when MAIL_INBOX_UPDATE confirms the attachment left. An expired
		-- mail that still carries gold goes on to the refund path for that gold, whatever order the item and the gold are taken in.
		local record = PrepareExpiredTake(mailIndex, sender, subject, textCreated, subjectItem, now)
		if mailMoney <= 0 then
			return record
		end
		kind = "ah_refund"
	end
	if mailMoney <= 0 and kind == "sale" then
		mailMoney = math.max(0, bid + deposit - consignment)
	end
	if mailMoney <= 0 then
		return nil
	end

	local resolvedName = (type(itemName) == "string" and itemName ~= "") and itemName
		or (type(subjectItem) == "string" and subjectItem ~= "" and subjectItem)
		or nil
	local sig = table.concat({
		tostring(sender or ""),
		tostring(resolvedName or ""),
		tostring(mailMoney),
		tostring(bid),
		tostring(count),
		tostring(daysLeft or ""),
	}, "|")

	if lastCapturedMail
		and lastCapturedMail.mailIndex == mailIndex
		and lastCapturedMail.sig == sig
		and math.abs(now - lastCapturedMail.at) <= SAME_CAPTURE_WINDOW_SEC then
		return nil
	end
	lastCapturedMail = { mailIndex = mailIndex, sig = sig, at = now }

	local itemKey = ResolveMailItemKey(mailIndex, resolvedName)
	if not itemKey and not resolvedName and kind == "sale" then
		Agio.Log("warn", "Accounting", "unresolved_item_name", "Auction sale mail missing item link and name", {
			subject = subject,
		})
	end

	local netSale = mailMoney
	if kind == "sale" and bid > 0 then
		netSale = math.max(0, math.floor(bid - consignment))
	end

	local saleBase, soldKey = nil, nil
	if kind == "sale" then
		-- A sold mail is recorded once (and marked in soldMails only when PLAYER_MONEY confirms the gold arrived).
		-- Its key uses the position-independent mail signature plus matching inbox count, never mailIndex.
		local acc = EnsureStore()
		saleBase = SaleBaseKey(sender, subject, itemKey or tostring(resolvedName or ""), count, mailMoney, bid, consignment, textCreated)
		soldKey = saleBase .. "|#" .. tostring(CountMatchingInboxMails("sale", saleBase))
		if acc.soldMails[soldKey] ~= nil then
			Agio.Log("debug", "accounting", "sale.dedupe_skip", "Sold mail already recorded, skipped", {
				itemKey = itemKey,
				qty = count,
			})
			return nil
		end
	end

	PrunePendingMailOps(now)
	local entry = {
		kind = kind,
		sig = sig,
		saleBase = saleBase,
		soldKey = soldKey,
		mailMoney = mailMoney,
		netSale = netSale,
		bid = bid,
		buyout = buyout,
		deposit = deposit,
		consignment = consignment,
		count = count,
		itemName = resolvedName,
		itemKey = itemKey,
		buyer = playerName,
		sender = sender,
		subject = subject,
		hasItem = hasItem,
		expiresAt = now + PENDING_MAIL_TTL,
	}
	pendingMailOps[#pendingMailOps + 1] = entry
	if kind == "mail_gold" then
		lastMailTake = {
			kind = "mail_gold",
			mailMoney = mailMoney,
			sender = sender,
			subject = subject,
			at = now,
		}
	end
	Agio.Log("debug", "accounting", "mail.capture", "Captured inbox take", {
		kind = kind,
		mailMoney = mailMoney,
		netSale = netSale,
		deposit = deposit,
		consignment = consignment,
		itemKey = itemKey,
	})
	return entry
end

---@param dest string|nil
---@param subject string|nil
---@param nowSec number|nil
function Accounting.CaptureSendMail(dest, subject, nowSec)
	local sendMoney = 0
	if type(_G.GetSendMailMoney) == "function" then
		sendMoney = math.max(0, math.floor(tonumber(_G.GetSendMailMoney()) or 0))
	end
	if sendMoney <= 0 then
		return
	end
	local now = (type(nowSec) == "number" and nowSec > 0) and nowSec or NowSec()
	pendingMailSend = {
		dest = tostring(dest or ""),
		subject = tostring(subject or ""),
		money = sendMoney,
		at = now,
	}
	Agio.Log("debug", "accounting", "mail.sendCapture", "Captured outgoing mail gold", {
		hasDest = pendingMailSend.dest ~= "",
		money = sendMoney,
	})
end

local function CaptureMerchantBuy(index, quantity)
	local itemKey, name = nil, nil
	if type(_G.GetMerchantItemLink) == "function" then
		local link = _G.GetMerchantItemLink(index)
		local id = type(link) == "string" and link:match("item:(%d+)") or nil
		if id then
			itemKey = "i:" .. id
		end
	end
	if type(_G.GetMerchantItemInfo) == "function" then
		local info = _G.GetMerchantItemInfo(index)
		if type(info) == "string" and info ~= "" then
			name = info
		end
	end
	pendingVendorBuy = {
		itemKey = itemKey,
		name = name,
		qty = math.max(1, math.floor(tonumber(quantity) or 1)),
		at = NowSec(),
	}
end

local function InstallHooks()
	if hooksInstalled or type(_G.hooksecurefunc) ~= "function" then
		return
	end
	hooksInstalled = true
	if type(_G.TakeInboxMoney) == "function" then
		_G.hooksecurefunc("TakeInboxMoney", function(mailIndex)
			if suppressMailHooks > 0 then
				return
			end
			Agio.SafeCall("accounting", "mail.takeMoney", Accounting.CaptureInboxTake, mailIndex)
		end)
	end
	if type(_G.AutoLootMailItem) == "function" then
		_G.hooksecurefunc("AutoLootMailItem", function(mailIndex)
			if suppressMailHooks > 0 then
				return
			end
			Agio.SafeCall("accounting", "mail.autoLoot", Accounting.CaptureInboxTake, mailIndex)
		end)
	end
	if type(_G.TakeInboxItem) == "function" then
		_G.hooksecurefunc("TakeInboxItem", function(mailIndex)
			if suppressMailHooks > 0 then
				return
			end
			Agio.SafeCall("accounting", "mail.takeItem", Accounting.CaptureInboxTake, mailIndex)
		end)
	end
	if type(_G.SendMail) == "function" then
		_G.hooksecurefunc("SendMail", function(dest, subject)
			Agio.SafeCall("accounting", "mail.send", Accounting.CaptureSendMail, dest, subject)
		end)
	end
	if type(_G.RepairAllItems) == "function" then
		_G.hooksecurefunc("RepairAllItems", function()
			pendingRepairAt = NowSec()
		end)
	end
	if type(_G.BuyMerchantItem) == "function" then
		_G.hooksecurefunc("BuyMerchantItem", function(index, quantity)
			Agio.SafeCall("accounting", "merchant.buy", CaptureMerchantBuy, index, quantity)
		end)
	end
end

Agio.OnReady(function()
	Agio.SafeCall("accounting", "retention.purge", Accounting.PurgeRetention)
	if type(_G.GetMoney) == "function" then
		local m = tonumber(_G.GetMoney()) or 0
		lastMoney = m
		Agio.SafeCall("accounting", "gold.login", Accounting.RecordGoldSnapshot, Accounting.GetCharKey(), m)
	end
	InstallHooks()
end)

-- The Auction House confirms a purchase, a posting or a cancellation through the core events: the poster never calls
-- the accounting directly.
if Agio.Events and Agio.Events.On and Agio.Contracts then
	local EV = Agio.Contracts.EVENTS
	Agio.Events.On(EV.AH_BUY_COMPLETED, function(buy)
		Accounting.RecordBuy(buy.itemKey, buy.name, buy.qty, buy.totalCopper)
	end)
	Agio.Events.On(EV.AH_AUCTION_POSTED, function(post)
		Accounting.RecordPost(post.itemKey, post.name, post.qty, post.unitPrice, post.deposit)
	end)
	Agio.Events.On(EV.AH_AUCTION_CANCELLED, function(cancel)
		Accounting.RecordCancel(cancel.itemKey, cancel.name, cancel.qty, cancel.unitPrice)
	end)
	-- The mail FSM reads a take before it calls the client (the mail is still at its index), and brackets the calls that
	-- take mail: the client's own take hooks do not record a take the FSM has already recorded.
	Agio.Events.On(EV.MAIL_TAKE_CAPTURE, function(mailIndex)
		Accounting.CaptureInboxTake(mailIndex)
	end)
	Agio.Events.On(EV.MAIL_CLIENT_CALL_BEGIN, function()
		suppressMailHooks = suppressMailHooks + 1
	end)
	Agio.Events.On(EV.MAIL_CLIENT_CALL_END, function()
		suppressMailHooks = math.max(0, suppressMailHooks - 1)
	end)
	Agio.Events.On(EV.CHARACTER_FORGOTTEN, function(accountingKey)
		Accounting.ForgetCharacter(accountingKey)
	end)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_MONEY", function()
		if type(_G.GetMoney) ~= "function" then
			return
		end
		local cur = tonumber(_G.GetMoney()) or 0
		if lastMoney ~= nil then
			local delta = cur - lastMoney
			if delta ~= 0 then
				local kind = Accounting.ClassifyAndRecordMoneyDelta(delta, {
					inMerchant = inMerchant,
					inTaxi = inTaxi,
					inMail = inMail,
					pendingRepairAt = pendingRepairAt,
					pendingQuestAt = pendingQuestAt,
					pendingVendorBuy = pendingVendorBuy,
					pendingMailSend = pendingMailSend,
				})
				if kind == "repair" then
					pendingRepairAt = 0
				elseif kind == "vendor_buy" then
					pendingVendorBuy = nil
				elseif kind == "quest" then
					pendingQuestAt = 0
				elseif kind == "mail_sent" then
					pendingMailSend = nil
				end
			end
		end
		lastMoney = cur
		Accounting.RecordGoldSnapshot(Accounting.GetCharKey(), cur)
	end)
	Agio.Events.RegisterWoWEvent("MERCHANT_SHOW", function()
		inMerchant = true
	end)
	Agio.Events.RegisterWoWEvent("MERCHANT_CLOSED", function()
		inMerchant = false
		pendingVendorBuy = nil
		pendingRepairAt = 0
	end)
	Agio.Events.RegisterWoWEvent("TAXIMAP_OPENED", function()
		inTaxi = true
	end)
	Agio.Events.RegisterWoWEvent("TAXIMAP_CLOSED", function()
		inTaxi = false
	end)
	Agio.Events.RegisterWoWEvent("MAIL_SHOW", function()
		inMail = true
	end)
	Agio.Events.RegisterWoWEvent("MAIL_CLOSED", function()
		inMail = false
		lastCapturedMail = nil
		lastMailTake = nil
		pendingMailSend = nil
		pendingExpiredOps = {}
		expiredSnapshot = {}
	end)
	Agio.Events.RegisterWoWEvent("MAIL_INBOX_UPDATE", function()
		Agio.SafeCall("accounting", "mail.expiredSnapshot", Accounting.RefreshExpiredSnapshot)
	end)
	Agio.Events.RegisterWoWEvent("QUEST_TURNED_IN", function()
		pendingQuestAt = NowSec()
	end)
end
