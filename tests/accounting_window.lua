-- Offline tests of the accounting window figures (Agio.AccountingWindow, Agio_Accounting/Core/AccountingWindow.lua): the
-- periods and their default, the categories of the ledger kinds, the movement rows (newest first, the signed totals, the
-- unit prices), the totals and the net result (the deposits and the expenses, the mail that is not counted), the
-- comparison with the previous period of the same length, the character filter and the characters of the data, the
-- per-item rows of "Objetos" (sold, bought, average prices, margin, gain), "Lo que más deja" and the sale prices of the
-- item detail. Loaded by tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local W = Agio.AccountingWindow
	local DAY = 86400
	local NOW = 1795300000
	local ITEM_A = "i:2589"
	local ITEM_B = "i:2592"

	-- Writes one movement of the store through the ledger's own write (the one the recorders end in).
	local function Put(acc, ts, char, kind, fields)
		local e = { ts = ts, day = Agio.LocalTime.DayOf(ts), char = char, kind = kind, itemKey = "", name = "",
			qty = 1, unitPrice = 0, total = 0, deposit = 0 }
		for k, v in pairs(fields or {}) do
			e[k] = v
		end
		Agio.AccountingLedger.Push(acc, e)
	end

	local function WithStore(fn)
		Agio.Accounting.ResetForTests()
		local ok, err = pcall(fn, Agio.Accounting.Store())
		Agio.Accounting.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("Accounting window: the periods are 24 h, 7, 30 and 90 days, and 7 days is the default", function()
		AssertEq(#W.PERIODS, 4, "four periods")
		AssertEq(W.PERIODS[1].key, "1D", "the first period is the last 24 hours")
		AssertEq(W.PERIODS[1].seconds, DAY, "24 hours are one day")
		AssertEq(W.Period(nil).key, "7D", "no period reads as the default")
		AssertEq(W.Period("7D").seconds, 7 * DAY, "7 days")
		AssertEq(W.Period("90D").seconds, 90 * DAY, "90 days")
		AssertEq(W.Period("unknown").key, "7D", "an unknown key reads as the default")
		AssertEq(W.DEFAULT_PERIOD, "7D", "the default period is 7 days")
	end)

	Test("Accounting window: each ledger kind has its category, the rest is other", function()
		AssertEq(W.CategoryOf("sale"), "sale", "a sale")
		AssertEq(W.CategoryOf("vendor_sale"), "sale", "a vendor sale is a sale")
		AssertEq(W.CategoryOf("buy"), "buy", "a purchase")
		AssertEq(W.CategoryOf("vendor_buy"), "buy", "a vendor purchase is a purchase")
		AssertEq(W.CategoryOf("mail_gold"), "mail", "mail gold")
		AssertEq(W.CategoryOf("post"), "fee", "the deposit of a posting is an expense")
		AssertEq(W.CategoryOf("repair"), "fee", "a repair is an expense")
		AssertEq(W.CategoryOf("expire"), "exp", "an expired auction")
		AssertEq(W.CategoryOf("quest"), "other", "a quest reward is other")
		AssertEq(W.CategoryOf("transfer"), "other", "a transfer is other")
	end)

	Test("Accounting window: the totals of the period, the net result and the rows newest first", function()
		WithStore(function(acc)
			Put(acc, NOW - 3600, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 2, total = 2000 })
			Put(acc, NOW - 7200, "Ana-realm", "buy", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 500 })
			Put(acc, NOW - 9000, "Ana-realm", "post", { itemKey = ITEM_B, name = "Beta", qty = 1, total = 900, deposit = 150 })
			Put(acc, NOW - 9500, "Ana-realm", "repair", { name = "Reparación", total = 300 })
			Put(acc, NOW - 9800, "Ana-realm", "mail_gold", { name = "Correo", total = 4000 })
			Put(acc, NOW - 10000, "Ana-realm", "expire", { itemKey = ITEM_B, name = "Beta", qty = 3, total = 0 })
			local r = W.Build(acc, { period = "7D", char = "all", nowSec = NOW })
			AssertEq(#r.rows, 6, "six movements in the week")
			AssertEq(r.rows[1].kind, "sale", "the newest movement comes first")
			AssertEq(r.rows[6].kind, "expire", "the oldest comes last")
			AssertEq(r.totals.sales, 2000, "the sales are the money received")
			AssertEq(r.totals.nSales, 1, "one sale")
			AssertEq(r.totals.purchases, 500, "the purchases are the money paid")
			AssertEq(r.totals.nPurchases, 1, "one purchase")
			AssertEq(r.totals.expenses, 150 + 300, "the expenses are the deposit of the posting and the repair")
			AssertEq(r.totals.net, 2000 - 500 - 450, "net is sales minus purchases minus expenses")
			AssertEq(r.totals.expired, 3, "three units expired")
			AssertEq(r.counts.all, 6, "every movement is counted")
			AssertEq(r.counts.mail, 1, "the mail is counted in its own category")
			AssertEq(r.counts.exp, 1, "the expiration is counted")
		end)
	end)

	Test("Accounting window: the signed totals and the unit prices of the rows", function()
		WithStore(function(acc)
			Put(acc, NOW - 100, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 2, total = 2000 })
			Put(acc, NOW - 200, "Ana-realm", "buy", { itemKey = ITEM_A, name = "Alpha", qty = 4, total = 400 })
			Put(acc, NOW - 300, "Ana-realm", "post", { itemKey = ITEM_B, name = "Beta", qty = 1, total = 900, deposit = 150 })
			Put(acc, NOW - 400, "Ana-realm", "expire", { itemKey = ITEM_B, name = "Beta", qty = 3, total = 0 })
			local rows = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).rows
			AssertEq(rows[1].total, 2000, "a sale shows the money received, plus")
			AssertEq(rows[1].unit, 1000, "its unit price is the total over the units")
			AssertEq(rows[2].total, -400, "a purchase shows the money paid, minus")
			AssertEq(rows[2].unit, 100, "its unit price is the total over the units")
			AssertEq(rows[3].total, -150, "a posting shows the deposit it cost, minus")
			AssertEq(rows[3].unit, 150, "a fee's unit price is its amount")
			AssertEq(rows[4].total, nil, "an expiration has no money")
			AssertEq(rows[4].unit, nil, "an expiration has no unit price")
		end)
	end)

	Test("Accounting window: the previous period of the same length is compared, not added", function()
		WithStore(function(acc)
			Put(acc, NOW - 1 * DAY, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 1000 })
			Put(acc, NOW - 10 * DAY, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 600 })
			Put(acc, NOW - 20 * DAY, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 9999 })
			local r = W.Build(acc, { period = "7D", char = "all", nowSec = NOW })
			AssertEq(r.totals.sales, 1000, "the period counts only its own sale")
			AssertEq(r.previous.sales, 600, "the previous period is the 7 days before it")
			AssertEq(r.previous.net, 600, "its net result is its own")
			AssertEq(#r.rows, 1, "the movement of 20 days ago is in no period")
		end)
	end)

	Test("Accounting window: the 24 h period is rolling from now", function()
		WithStore(function(acc)
			Put(acc, NOW - 23 * 3600, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 100 })
			Put(acc, NOW - 25 * 3600, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 700 })
			local r = W.Build(acc, { period = "1D", char = "all", nowSec = NOW })
			AssertEq(r.totals.sales, 100, "the last 24 hours keep the sale 23 hours ago only")
			AssertEq(r.previous.sales, 700, "the 24 hours before keep the sale 25 hours ago")
		end)
	end)

	Test("Accounting window: the character filter and the characters of the data", function()
		WithStore(function(acc)
			Put(acc, NOW - 100, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 1000 })
			Put(acc, NOW - 200, "Berto-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 300 })
			Put(acc, NOW - 30 * DAY, "Carla-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 50 })
			local all = W.Build(acc, { period = "7D", char = "all", nowSec = NOW })
			AssertEq(all.totals.sales, 1300, "all characters add up")
			AssertEq(#all.chars, 3, "the characters with a movement in 90 days are offered")
			AssertEq(all.chars[1].name, "Ana", "the name of a character has no realm")
			AssertEq(all.chars[2].name, "Berto", "the characters are sorted by name")
			AssertEq(all.chars[3].name, "Carla", "a character of 30 days ago is still offered")
			local berto = W.Build(acc, { period = "7D", char = "Berto-realm", nowSec = NOW })
			AssertEq(berto.totals.sales, 300, "a character filter keeps its own movements")
			AssertEq(#berto.rows, 1, "one movement of that character")
			local carla = W.Build(acc, { period = "7D", char = "Carla-realm", nowSec = NOW })
			AssertEq(#carla.rows, 0, "no movement of the period for a character with old data only")
			AssertEq(carla.previous.sales, 0, "nor in the previous period (it is 30 days old)")
			AssertEq(#carla.chars, 3, "the offered characters do not depend on the filter")
		end)
	end)

	Test("Accounting window: the item rows give sold, bought, amounts, average prices, margin and gain", function()
		WithStore(function(acc)
			Put(acc, NOW - 100, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 100 })
			Put(acc, NOW - 200, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 120 })
			Put(acc, NOW - 300, "Ana-realm", "buy", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 50 })
			Put(acc, NOW - 400, "Ana-realm", "buy", { itemKey = ITEM_B, name = "Beta", qty = 2, total = 60 })
			Put(acc, NOW - 500, "Ana-realm", "expire", { itemKey = ITEM_B, name = "Beta", qty = 2, total = 0, deposit = 30 })
			local items = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).items
			AssertEq(#items, 2, "one row per item with activity")
			AssertEq(items[1].name, "Alpha", "the highest gain comes first")
			AssertEq(items[1].sold, 2, "two sold")
			AssertEq(items[1].bought, 1, "one bought")
			AssertEq(items[1].received, 220, "the gross amount received on sales")
			AssertEq(items[1].spent, 50, "the amount spent on purchases")
			AssertEq(items[1].avgSale, 110, "the average sale price")
			AssertEq(items[1].avgBuy, 50, "the average purchase price")
			AssertEq(items[1].margin, 120, "the margin is (sale minus purchase) over the purchase, in percent")
			AssertEq(items[1].gain, 220 - 50, "the gain is received minus spent")
			AssertEq(items[1].balance, 220 - 50, "the balance is the gain")
			AssertEq(items[1].lost, 0, "no lost deposit for the sold item")
			AssertEq(items[2].avgSale, nil, "an item never sold has no average sale price")
			AssertEq(items[2].margin, nil, "and no margin")
			AssertEq(items[2].expired, 2, "its expired units")
			AssertEq(items[2].lost, 30, "its lost deposit from the expired auction")
			AssertEq(items[2].gain, -60, "its gain is the money it cost")
		end)
	end)

	Test("Accounting window: the item rows carry the gross sale with its cut, the lifetime pending stock and live held units", function()
		WithStore(function(acc)
			local A = Agio.Accounting
			local savedInv = Agio.Inventory and Agio.Inventory.GetTotals
			local seenOpts = {}
			if Agio.Inventory then
				Agio.Inventory.GetTotals = function(opts)
					seenOpts = opts
					return { [ITEM_A] = 4, [ITEM_B] = 2 }
				end
			end
			local ok, err = pcall(function()
				local A = Agio.Accounting
				A.RecordBuy(ITEM_A, "Alpha", 5, 500, NOW - 600)
				A.RecordSale(ITEM_A, "Alpha", 2, 300, NOW - 100, { consignment = 30 })
				A.RecordBuy(ITEM_B, "Beta", 1, 70, NOW - 500)
				local items = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).items
				local alpha, beta = items[1], items[2]
				if alpha.itemKey ~= ITEM_A then alpha, beta = beta, alpha end
				AssertEq(alpha.received, 330, "a sale shows its gross amount (total plus cut)")
				AssertEq(alpha.spent, 500, "the purchase amount")
				AssertEq(alpha.gain, 330 - 500, "the balance is the gross received minus spent")
				AssertEq(alpha.stock, 3, "the lifetime pending units: bought minus sold and expired")
				AssertEq(alpha.held, 4, "the live held units from the inventory map")
				AssertEq(beta.stock, 1, "an unsold purchase stays pending")
				AssertEq(beta.held, 2, "its held units")
				AssertEq(seenOpts.scope, "account", "all characters read the account inventory")
				local one = W.Build(acc, { period = "7D", char = A.GetCharKey(), nowSec = NOW }).items
				AssertEq(#one, 2, "the character filter keeps both items of that character")
				AssertEq(seenOpts.scope, "character", "a character filter reads the character inventory")
				AssertEq(seenOpts.charKey, A.GetCharKey(), "for the selected character")
				-- The cut is shown in the sale row and counted once in the expenses.
				local rows = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).rows
				local saleRow = nil
				for i = 1, #rows do
					if rows[i].cat == "sale" then saleRow = rows[i] end
				end
				AssertEq(saleRow.total, 330, "the movement row shows the gross sale")
				AssertEq(saleRow.fee, 30, "with its auction cut")
			end)
			if Agio.Inventory then Agio.Inventory.GetTotals = savedInv end
			if not ok then error(err, 0) end
		end)
	end)

	Test("Accounting window: lo que más deja lists every item with a sale and a gain above zero, the best first, with no cap", function()
		local items = {}
		for i = 1, 7 do
			items[i] = { itemKey = "i:" .. i, name = "Item " .. i, sold = 1, gain = 100 * (8 - i) }
		end
		items[7].gain = -5
		items[8] = { itemKey = "i:9", name = "x", sold = 0, gain = 500 }
		items[9] = { itemKey = "i:10", name = "y", sold = 2, gain = 0 }
		local top = W.TopRows(items)
		AssertEq(#top, 6, "the items with a sale and a gain above zero, not capped at five")
		AssertEq(top[1].itemKey, "i:1", "the highest gain first")
		AssertEq(top[6].itemKey, "i:6", "the lowest gain last")
		for i = 1, #top do
			AssertTrue(top[i].sold > 0 and top[i].gain > 0, "a sold item with a gain")
		end
		AssertEq(#W.TopRows({ { itemKey = "i:9", name = "x", sold = 0, gain = 500 } }), 0, "an item with no sale is not in the list")
	end)

	Test("Accounting window: the figures keep more than five items of lo que más deja, the best first", function()
		WithStore(function(acc)
			for i = 1, 8 do
				Put(acc, NOW - i * 100, "Ana-realm", "sale", { itemKey = "i:" .. (2000 + i), name = "Item " .. i, qty = 1, total = 1000 * (9 - i) })
			end
			local top = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).top
			AssertEq(#top, 8, "every item with a gain is in the figures, not only the first five")
			AssertEq(top[1].name, "Item 1", "the best gain first")
			AssertEq(top[8].name, "Item 8", "the smallest gain last")
		end)
	end)

	Test("Accounting window: no sale in the period leaves lo que más deja empty, the purchases and expirations stay", function()
		WithStore(function(acc)
			Put(acc, NOW - 100, "Ana-realm", "buy", { itemKey = ITEM_A, name = "Alpha", qty = 2, total = 400 })
			Put(acc, NOW - 200, "Ana-realm", "expire", { itemKey = ITEM_B, name = "Beta", qty = 1, total = 0 })
			local f = W.Build(acc, { period = "7D", char = "all", nowSec = NOW })
			AssertEq(#f.top, 0, "no sale, no top item")
			AssertEq(#f.items, 2, "the item rows still show the purchase and the expiration")
			AssertEq(f.counts.buy, 1, "the purchase is counted")
		end)
	end)

	Test("Accounting window: 2 000 different items are all listed in gain order, the best first", function()
		WithStore(function(acc)
			local N = 2000
			for i = 1, N do
				Put(acc, NOW - 60 - (i % 500), "Ana-realm", "sale", { itemKey = "i:" .. (10000 + i), name = "Item " .. i, qty = 1,
					total = 100 + ((i * 37) % N) })
			end
			local f = W.Build(acc, { period = "7D", char = "all", nowSec = NOW })
			AssertEq(#f.items, N, "one item row per item")
			AssertEq(#f.top, N, "one top row per item with a gain")
			for i = 2, #f.top do
				AssertTrue(f.top[i - 1].gain >= f.top[i].gain, "gain order at " .. i)
			end
			AssertEq(f.top[1].gain, 100 + (N - 1), "the largest gain is first")
		end)
	end)

	Test("Accounting window: the sale prices of an item for its sparkline, oldest first", function()
		WithStore(function(acc)
			Put(acc, NOW - 100, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 1, total = 150 })
			Put(acc, NOW - 300, "Ana-realm", "sale", { itemKey = ITEM_A, name = "Alpha", qty = 2, total = 200 })
			Put(acc, NOW - 200, "Ana-realm", "sale", { itemKey = ITEM_B, name = "Beta", qty = 1, total = 999 })
			local rows = W.Build(acc, { period = "7D", char = "all", nowSec = NOW }).rows
			local prices = W.SalePrices(rows, ITEM_A)
			AssertEq(#prices, 2, "the two sales of the item")
			AssertEq(prices[1], 100, "the oldest first: the unit price of the older sale")
			AssertEq(prices[2], 150, "then the newer one")
		end)
	end)
end
