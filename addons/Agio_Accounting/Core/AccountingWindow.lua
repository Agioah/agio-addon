local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.AccountingWindow: the figures of the accounting window (Contabilidad) read from the ledger. For one period and one
-- character filter it gives the movements (newest first), the totals, the same totals of the previous period of the same
-- length, the characters present in the data, the per-item rows of "Objetos" and the top rows of "Lo que más deja".
-- Pure: it reads the store it is given and creates no frame. Money is copper.
--
-- The periods are rolling windows back from now (1D is the last 24 hours, then 7, 30 and 90 days). The categories of the movements:
--   sale  Venta:   sale, vendor_sale (the money received)
--   buy   Compra:  buy, vendor_buy (the money paid for items)
--   mail  Correo:  mail_gold, ah_refund (shown with its amount; not counted in the net result, the sale that paid it is)
--   fee   Gasto:   post (the deposit paid), cancel (the deposit lost), repair, taxi, mail_postage, mail_sent, expense_other
--   exp   Vencida: expire (an expired auction; no money moves)
--   other:         quest, income_other, transfer (shown in "Todo" only)
-- The net result is sales minus purchases minus expenses. Sales are shown gross: the ledger stores the money paid out by
-- the auction house (net) and the auction cut (`consignment`), so a sale row adds the cut back to its amount and the
-- totals sum the cut in the expenses.

local Window = {}
Agio.AccountingWindow = Window

local DAY = 86400

Window.PERIODS = {
	{ key = "1D", seconds = DAY },
	{ key = "7D", seconds = 7 * DAY },
	{ key = "30D", seconds = 30 * DAY },
	{ key = "90D", seconds = 90 * DAY },
}
Window.DEFAULT_PERIOD = "7D"
Window.ALL_CHARACTERS = "all"
-- The characters offered by the filter are the ones with a movement in this many days.
Window.CHARACTER_DAYS = 90

local PERIOD_BY_KEY = {}
for i = 1, #Window.PERIODS do
	PERIOD_BY_KEY[Window.PERIODS[i].key] = Window.PERIODS[i]
end

local CATEGORY = {
	sale = "sale",
	vendor_sale = "sale",
	buy = "buy",
	vendor_buy = "buy",
	mail_gold = "mail",
	ah_refund = "mail",
	post = "fee",
	cancel = "fee",
	repair = "fee",
	taxi = "fee",
	mail_postage = "fee",
	mail_sent = "fee",
	expense_other = "fee",
	expire = "exp",
}
-- The other income kinds that carry an amount shown as a plus.
local OTHER_INCOME = { quest = true, income_other = true }

Window.CATEGORIES = { "sale", "buy", "mail", "fee", "exp", "other" }

--- The period of a key ("1D", "7D", "30D", "90D", the keys of the Dashboard and of the store); any other key reads as the
--- default period.
---@param key string|nil
---@return { key: string, seconds: number }
function Window.Period(key)
	return PERIOD_BY_KEY[key] or PERIOD_BY_KEY[Window.DEFAULT_PERIOD]
end

--- The category of a ledger kind (see the header); "other" for a kind the window does not classify.
---@param kind string
---@return string
function Window.CategoryOf(kind)
	return CATEGORY[kind] or "other"
end

--- The name of a character from its accounting key ("Name-realm" reads as "Name").
---@param key string
---@return string
function Window.CharacterName(key)
	local text = tostring(key or "")
	return text:match("^(.-)%-") or text
end

local function Num(v)
	return tonumber(v) or 0
end

local function Clock()
	return (type(_G.GetTime) == "function" and _G.GetTime() * 1000) or 0
end

local function Now()
	return Agio.Client.Time()
end

-- One movement as a row of the window. `amount` is the positive money of the movement (nil when it carries none), `total`
-- the signed money shown in the Total column, `unit` the price per unit.
local function RowOf(e, seq)
	local kind = e.kind
	local cat = CATEGORY[kind] or "other"
	local qty = Num(e.qty)
	local total = Num(e.total)
	local amount, signed, fee = nil, nil, nil
	if cat == "sale" then
		fee = Num(e.consignment)
		amount = total + fee
		signed = amount
	elseif cat == "mail" then
		amount = total
		signed = total
	elseif cat == "buy" then
		amount = total
		signed = -total
	elseif cat == "fee" then
		amount = (kind == "post" or kind == "cancel") and Num(e.deposit) or total
		signed = -amount
	elseif OTHER_INCOME[kind] then
		amount = total
		signed = total
	end
	local unit = nil
	if amount ~= nil and qty > 0 and cat ~= "fee" then
		unit = amount / qty
	elseif cat == "fee" then
		unit = amount
	end
	return {
		seq = seq,
		ts = Num(e.ts),
		char = e.char,
		kind = kind,
		cat = cat,
		itemKey = e.itemKey,
		name = (Agio.AccountingLabels and Agio.AccountingLabels.DisplayName) and Agio.AccountingLabels.DisplayName(e) or tostring(e.name or ""),
		qty = qty,
		unit = unit,
		amount = amount,
		fee = fee,
		lost = (kind == "expire") and Num(e.deposit) or nil,
		total = signed,
	}
end

-- Newest first; equal instants keep the newest recorded first.
local function NewestFirst(a, b)
	if a.ts ~= b.ts then
		return a.ts > b.ts
	end
	return a.seq > b.seq
end

--- The totals of a list of movement rows: sales and purchases with their counts, the expenses, the net result and the
--- expired units.
---@param rows table[]
---@return table { sales, nSales, purchases, nPurchases, expenses, net, expired }
function Window.Totals(rows)
	local t = { sales = 0, nSales = 0, purchases = 0, nPurchases = 0, expenses = 0, net = 0, expired = 0 }
	for i = 1, #rows do
		local r = rows[i]
		if r.cat == "sale" then
			t.sales = t.sales + r.amount
			t.nSales = t.nSales + 1
			t.expenses = t.expenses + (r.fee or 0)
		elseif r.cat == "buy" then
			t.purchases = t.purchases + r.amount
			t.nPurchases = t.nPurchases + 1
		elseif r.cat == "fee" then
			t.expenses = t.expenses + r.amount
		elseif r.cat == "exp" then
			t.expired = t.expired + r.qty
		end
	end
	t.net = t.sales - t.purchases - t.expenses
	return t
end

--- The number of movements of each category, and "all" for every movement (the counts of the filter chips).
---@param rows table[]
---@return table<string, number>
function Window.Counts(rows)
	local counts = { all = #rows }
	for i = 1, #Window.CATEGORIES do
		counts[Window.CATEGORIES[i]] = 0
	end
	for i = 1, #rows do
		counts[rows[i].cat] = counts[rows[i].cat] + 1
	end
	return counts
end

--- The per-item rows of a list of movement rows, for "Objetos": units sold and bought, the gross amount received on
--- sales, the amount spent on purchases, the average gross sale and purchase price, the margin in percent over the
--- purchase price, the expired units, the lost deposits, the lifetime pending units (bought minus sold and expired, from
--- the item stats) and the units held now (the live inventory map). Only the items with a sale, a purchase or an
--- expiration in the list get a row. Sorted by gain, the highest first.
---@param rows table[]
---@param opts { acc: table|nil, held: table<string, number>|nil }|nil
---@return table[]
function Window.ItemRows(rows, opts)
	local o = type(opts) == "table" and opts or {}
	local acc = o.acc
	local held = type(o.held) == "table" and o.held or {}
	local byKey, list = {}, {}
	for i = 1, #rows do
		local r = rows[i]
		if r.itemKey and r.itemKey ~= "" and (r.cat == "sale" or r.cat == "buy" or r.cat == "exp") then
			local it = byKey[r.itemKey]
			if not it then
				it = { itemKey = r.itemKey, name = r.name, sold = 0, bought = 0, expired = 0, received = 0, spent = 0, lost = 0 }
				byKey[r.itemKey] = it
				list[#list + 1] = it
			end
			if r.cat == "sale" then
				it.sold = it.sold + r.qty
				it.received = it.received + r.amount
			elseif r.cat == "buy" then
				it.bought = it.bought + r.qty
				it.spent = it.spent + r.amount
			else
				it.expired = it.expired + r.qty
				it.lost = it.lost + (r.lost or 0)
			end
		end
	end
	local Items = Agio.AccountingItems
	for i = 1, #list do
		local it = list[i]
		it.gain = it.received - it.spent
		it.balance = it.gain
		it.avgSale = it.sold > 0 and it.received / it.sold or nil
		it.avgBuy = it.bought > 0 and it.spent / it.bought or nil
		if it.avgSale and it.avgBuy and it.avgBuy > 0 then
			it.margin = (it.avgSale - it.avgBuy) / it.avgBuy * 100
		else
			it.margin = nil
		end
		local stats = (acc and Items and Items.Get) and Items.Get(acc, it.itemKey) or nil
		it.stock = (Items and Items.UnsoldUnits) and Items.UnsoldUnits(stats) or 0
		it.held = tonumber(held[it.itemKey]) or 0
	end
	table.sort(list, function(a, b)
		if a.gain ~= b.gain then
			return a.gain > b.gain
		end
		local na, nb = string.lower(a.name or ""), string.lower(b.name or "")
		if na ~= nb then
			return na < nb
		end
		return tostring(a.itemKey) < tostring(b.itemKey)
	end)
	return list
end

--- The rows of "Lo que más deja": every item with a sale and a gain above zero, the highest gain first. The list is not
--- capped: the window draws only the rows its panel holds and scrolls to the rest.
---@param items table[] the rows of Window.ItemRows
---@return table[]
function Window.TopRows(items)
	local out = {}
	for i = 1, #items do
		if items[i].sold > 0 and items[i].gain > 0 then
			out[#out + 1] = items[i]
		end
	end
	return out
end

--- Money as the prototype's money() writes it in every accounting table and card: gold with two digits of silver ("22g 00s",
--- "1.044g" from one thousand gold), silver alone ("5s") and copper only when there is no silver ("50c"). The copper of an
--- amount that has silver is cut first, because Money.FormatCompact keeps it. nil reads as "—".
---@param copper number|nil
---@param signed boolean|nil a positive amount gets a "+" and a negative one the minus, coloured as a good or a bad amount
---@return string
function Window.Money(copper, signed)
	if copper == nil then
		return "—"
	end
	local n = tonumber(copper) or 0
	local sign = n < 0 and -1 or 1
	local whole = math.floor(math.abs(n))
	if whole >= 100 then
		whole = whole - whole % 100
	end
	return Agio.Money.FormatCompact(sign * whole, signed == true)
end

--- The unit sale prices of an item in the rows, oldest first (the sparkline of its detail).
---@param rows table[]
---@param itemKey string
---@return number[]
function Window.SalePrices(rows, itemKey)
	local prices = {}
	for i = #rows, 1, -1 do
		local r = rows[i]
		if r.cat == "sale" and r.itemKey == itemKey and r.unit then
			prices[#prices + 1] = r.unit
		end
	end
	return prices
end

-- The characters with a movement in the entries from `since` to `now`, as { key, name }, sorted by name.
local function CharactersOf(entries, since, now)
	local seen, chars = {}, {}
	for i = 1, #entries do
		local e = entries[i]
		local ts = Num(e.ts)
		if ts >= since and ts <= now and type(e.char) == "string" and e.char ~= "" and not seen[e.char] then
			seen[e.char] = true
			chars[#chars + 1] = { key = e.char, name = Window.CharacterName(e.char) }
		end
	end
	table.sort(chars, function(a, b)
		local na, nb = string.lower(a.name), string.lower(b.name)
		if na ~= nb then
			return na < nb
		end
		return a.key < b.key
	end)
	return chars
end

--- The characters the character filter offers: the ones with a movement in the last CHARACTER_DAYS days.
---@param acc table the accounting store
---@param nowSec number|nil
---@return table[] { key, name }
function Window.Characters(acc, nowSec)
	local now = tonumber(nowSec) or Now()
	local since = now - Window.CHARACTER_DAYS * DAY
	return CharactersOf(Agio.AccountingLedger.EntriesBetween(acc, Agio.LocalTime.DayOf(since) - 1, nil), since, now)
end

--- Builds the window's figures for a period and a character.
--- The store is read only for the days of the current period, the previous one and the character list.
---@param acc table the accounting store (Agio.db.accounting)
---@param opts { period: string|nil, char: string|nil, nowSec: number|nil }
---@return table { period, rows, totals, previous, counts, items, top, chars, since, now }
function Window.Build(acc, opts)
	local t0 = Clock()
	local o = opts or {}
	local now = tonumber(o.nowSec) or Now()
	local period = Window.Period(o.period)
	local since = now - period.seconds
	local previousSince = since - period.seconds
	local charsSince = math.min(previousSince, now - Window.CHARACTER_DAYS * DAY)
	local char = o.char
	if char == nil or char == Window.ALL_CHARACTERS then
		char = nil
	end

	local entries = Agio.AccountingLedger.EntriesBetween(acc, Agio.LocalTime.DayOf(charsSince) - 1, nil)
	local rows, previous = {}, {}
	for i = 1, #entries do
		local e = entries[i]
		local ts = Num(e.ts)
		if char == nil or e.char == char then
			if ts >= since and ts <= now then
				rows[#rows + 1] = RowOf(e, i)
			elseif ts >= previousSince and ts < since then
				previous[#previous + 1] = RowOf(e, i)
			end
		end
	end
	table.sort(rows, NewestFirst)
	local chars = CharactersOf(entries, charsSince, now)

	-- The units currently held: live inventory for the account or the selected character.
	local held = {}
	if Agio.Inventory and type(Agio.Inventory.GetTotals) == "function" then
		if char then
			held = Agio.Inventory.GetTotals({ scope = "character", charKey = char }) or {}
		else
			held = Agio.Inventory.GetTotals({ scope = "account" }) or {}
		end
	end
	local items = Window.ItemRows(rows, { acc = acc, held = held })
	local result = {
		period = period,
		since = since,
		now = now,
		rows = rows,
		totals = Window.Totals(rows),
		previous = Window.Totals(previous),
		counts = Window.Counts(rows),
		items = items,
		top = Window.TopRows(items),
		chars = chars,
	}
	Agio.Log("debug", "accounting", "window.built", "Built the accounting window figures", {
		period = period.key,
		filtered = char ~= nil and char ~= Window.ALL_CHARACTERS,
		movements = #rows,
		items = #items,
		characters = #chars,
	}, Clock() - t0)
	return result
end
