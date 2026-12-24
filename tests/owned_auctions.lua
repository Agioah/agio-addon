-- Offline tests for the owned-auction rules (Agio_AH/Modules/OwnedAuctions.lua):
-- sale status, Todas | Activas | Vendidas filtering, net gold in transit and the undercut-scan
-- exclusion of sold auctions. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local O = Agio.MODULES.OwnedAuctions
	local US = Agio.MODULES.UndercutScan

	local active = { itemKey = { itemID = 2589 }, unitPrice = 10000, qty = 2, saleStatus = 0 }
	local sold = { itemKey = { itemID = 2592 }, unitPrice = 10000, qty = 2, saleStatus = 1 }
	local soldByStatus = { itemKey = { itemID = 2593 }, unitPrice = 10000, qty = 1, status = 1 }

	Test("OwnedAuctions: saleStatus 1 is sold, 0 active, and status is the API fallback", function()
		AssertEq(O.SaleStatus(active), 0, "active sale status")
		AssertEq(O.SaleStatus(sold), 1, "sold sale status")
		AssertEq(O.SaleStatus(soldByStatus), 1, "status fallback for sold")
		AssertTrue(O.IsSold(sold), "saleStatus 1 is sold")
		AssertTrue(O.IsSold(soldByStatus), "status 1 is sold")
		AssertEq(O.IsSold(active), false, "an active auction is not sold")
		AssertEq(O.IsSold(nil), false, "no row is never sold")
	end)

	Test("OwnedAuctions: the sale system message is the client's own ERR_AUCTION_SOLD_S and nothing else is", function()
		AssertTrue(O.IsSoldMessage(string.format(_G.ERR_AUCTION_SOLD_S, "[Barra de cobre]")), "the client's sale text")
		AssertEq(O.IsSoldMessage("A buyer has been found for your auction of [Copper Bar]."), false, "another language is not the client's text")
		AssertEq(O.IsSoldMessage(string.format(_G.ERR_AUCTION_WON_S, "[Barra de cobre]")), false, "a won auction is not a sale")
		AssertEq(O.IsSoldMessage(nil), false, "no text is not a sale")
		AssertEq(O.IsSoldMessage(42), false, "a non-string is not a sale")
	end)

	Test("OwnedAuctions: every sale notice is logged with its item, whatever window is open", function()
		AssertEq(O.SoldItemName(string.format(_G.ERR_AUCTION_SOLD_S, "[Barra de cobre]")), "[Barra de cobre]", "the item of the notice")
		AssertEq(O.SoldItemName(string.format(_G.ERR_AUCTION_WON_S, "[Barra de cobre]")), nil, "a won auction names no sale")
		local realLog = Agio.Log
		local logged = {}
		Agio.Log = function(level, mod, evt, msg, data)
			if evt == "sale.notice" then logged[#logged + 1] = { level = level, mod = mod, data = data } end
		end
		local fired = false
		if Agio.Events.FireWoWEventForTests then
			Agio.Events.FireWoWEventForTests("CHAT_MSG_SYSTEM", string.format(_G.ERR_AUCTION_SOLD_S, "[Paño de lana]"))
			Agio.Events.FireWoWEventForTests("CHAT_MSG_SYSTEM", "Otro mensaje")
			fired = true
		end
		Agio.Log = realLog
		AssertTrue(fired, "the events core can fire a client event in tests")
		AssertEq(#logged, 1, "one notice logged, the other system message ignored")
		AssertEq(logged[1] and logged[1].data.item, "[Paño de lana]", "the notice names the item")
		AssertEq(logged[1] and logged[1].mod, "ah.sale", "logged under ah.sale")
	end)

	Test("OwnedAuctions: Todas / Activas / Vendidas filtering", function()
		local rows = { active, sold, soldByStatus }
		AssertEq(#O.Filter(rows, "all"), 3, "Todas keeps every auction")
		AssertEq(#O.Filter(rows, "active"), 1, "Activas keeps only saleStatus 0")
		AssertEq(#O.Filter(rows, "sold"), 2, "Vendidas keeps only saleStatus 1")
		AssertEq(#O.Filter(rows, "unknown"), 3, "an unknown filter falls back to Todas")
		AssertEq(#O.Filter(rows, nil), 3, "no filter means Todas")
		local activeCount, soldCount, total = O.Counts(rows)
		AssertEq(activeCount, 1, "one active")
		AssertEq(soldCount, 2, "two sold")
		AssertEq(total, 3, "three total")
	end)

	-- Runs fn with the given house open (nil: the Auction House is closed); the real detection is not involved.
	local function AtHouse(house, fn)
		local saved = Agio.AH.GetOpenHouse
		Agio.AH.GetOpenHouse = function() return house end
		local ok, err = pcall(fn)
		Agio.AH.GetOpenHouse = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("OwnedAuctions: net gold applies the cut of the open house (15% neutral, 5% faction or closed)", function()
		local unit = { unitPrice = 100000, qty = 1, saleStatus = 1 }
		AtHouse("faction", function()
			AssertEq(O.Net(unit), 95000, "5% faction cut")
		end)
		AtHouse("neutral", function()
			AssertEq(O.Net(unit), 85000, "15% neutral cut")
		end)
		AtHouse(nil, function()
			AssertEq(O.Net(unit), 95000, "closed: 5% cut")
		end)
		local stack = { unitPrice = 50000, qty = 3, saleStatus = 1 }
		AssertEq(O.Gross(stack), 150000, "gross is unit price times quantity")
		AtHouse("faction", function()
			AssertEq(O.Net(stack), 142500, "cut applies to the whole stack")
			AssertEq(O.Net({ unitPrice = 0, qty = 5, saleStatus = 1 }), 0, "no price, no net")
		end)
	end)

	Test("OwnedAuctions: gold in transit sums sold auctions only, net of the cut", function()
		local rows = { active, sold, soldByStatus }
		AtHouse("faction", function()
			AssertEq(O.InTransitTotal(rows), 19000 + 9500, "only the two sold rows count, after 5%")
			AssertEq(O.InTransitTotal({ active }), 0, "active listings are not in transit")
			AssertEq(O.InTransitTotal(nil), 0, "no rows, no gold")
		end)
		AtHouse("neutral", function()
			AssertEq(O.InTransitTotal(rows), 17000 + 8500, "same rows at the 15% neutral cut")
		end)
	end)

	Test("UndercutScan: sold auctions are ignored by the queue and the summary", function()
		local scan = US.New()
		local rows = {
			{ itemKey = { itemID = 1 }, unitPrice = 100, saleStatus = 0 },
			{ itemKey = { itemID = 1 }, unitPrice = 100, saleStatus = 1 },
			{ itemKey = { itemID = 2 }, unitPrice = 100, saleStatus = 1 },
		}
		AssertEq(US.Build(scan, rows), 1, "one active item queued; both sold rows skipped")
		AssertEq(US.Total(scan), 1, "queue total excludes sold")
		AssertEq(US.Status(scan, rows[2]), "sold", "sold row reports sold")
		AssertEq(US.Status(scan, rows[3]), "sold", "sold row with status fallback reports sold")
		local undercut, cheapest, unknown = US.Summary(scan, rows)
		AssertEq(undercut, 0, "no undercut from sold rows")
		AssertEq(cheapest, 0, "no cheapest from sold rows")
		AssertEq(unknown, 1, "only the active row is counted as unscanned")
	end)

	Test("OwnedAuctions: buyoutPrice is the stack total, never multiplied by the quantity", function()
		-- 3.3.5a GetAuctionItemInfo("owner") returns the buyout of the whole stack.
		local row = { totalPrice = 100000, unitPrice = 50000, qty = 2, saleStatus = 0 }
		AssertEq(O.Gross(row), 100000, "gross is the stack total")
		AssertEq(O.UnitPrice(row), 50000, "unit price comes from total / count")
		local soldStack = { totalPrice = 100000, unitPrice = 50000, qty = 2, saleStatus = 1 }
		AtHouse("faction", function()
			AssertEq(O.Net(soldStack), 95000, "5% cut applies once to the stack total")
			AssertEq(O.InTransitTotal({ soldStack }), 95000, "in transit is not doubled by the quantity")
		end)
		AtHouse("neutral", function()
			AssertEq(O.InTransitTotal({ soldStack }), 85000, "15% neutral cut on the stack total")
		end)
		-- Legacy rows without totalPrice keep the unit price x quantity fallback.
		local legacy = { unitPrice = 10000, qty = 2, saleStatus = 0 }
		AssertEq(O.Gross(legacy), 20000, "legacy fallback still multiplies unit price")
		AssertEq(O.UnitPrice(legacy), 10000, "legacy unit price is respected")
	end)

	Test("OwnedAuctions: sold content is subtly dimmed while Vendido / En camino stay crisp", function()
		AssertEq(O.ContentAlpha(active), 1, "active rows use full alpha")
		AssertEq(O.ContentAlpha(sold), 0.65, "sold content uses the soft alpha")
		AssertEq(O.ContentAlpha(soldByStatus), 0.65, "status fallback rows are dimmed too")
		AssertEq(O.HighlightAlpha(sold), 1, "Vendido / En camino are never dimmed")
		AssertEq(O.SOLD_CONTENT_ALPHA, 0.65, "the alpha is one shared constant")
	end)

	Test("AH adapters: the owned buyout is stored as the stack total plus a derived unit price", function()
		local prev = _G.C_AuctionHouse
		_G.C_AuctionHouse = {
			GetNumOwnedAuctions = function() return 1 end,
			GetOwnedAuctionInfo = function()
				return {
					auctionID = 77,
					itemKey = { itemID = 2589 },
					quantity = 4,
					buyoutAmount = 100000,
					timeLeftSeconds = 3600,
					saleStatus = 1,
				}
			end,
			GetItemKeyInfo = function()
				return { itemName = "Tela de lino", quality = 1 }
			end,
		}
		local list = Agio.AH.Query.GetOwnedList()
		_G.C_AuctionHouse = prev
		AssertEq(#list, 1, "one owned auction")
		AssertEq(list[1].totalPrice, 100000, "buyout is the whole-stack total, untouched")
		AssertEq(list[1].unitPrice, 25000, "unit price is floor(total / count)")
		AssertEq(list[1].qty, 4, "quantity preserved")
		AssertEq(list[1].saleStatus, 1, "sold status preserved")
		AssertEq(O.Gross(list[1]), 100000, "gross never multiplies the stack total by the count")
		AtHouse("faction", function()
			AssertEq(O.InTransitTotal(list), 95000, "in transit applies the cut once")
		end)
	end)

	Test("AH adapters: an active commodity listing reports its buyout per unit, so its total is quantity x price", function()
		local prev = _G.C_AuctionHouse
		local rows = {
			{ auctionID = 1, itemKey = { itemID = 2835 }, quantity = 328, buyoutAmount = 13, timeLeftSeconds = 3600, saleStatus = 0 },
			{ auctionID = 2, itemKey = { itemID = 2589 }, quantity = 4, buyoutAmount = 100000, timeLeftSeconds = 3600, saleStatus = 0 },
		}
		_G.C_AuctionHouse = {
			GetNumOwnedAuctions = function() return #rows end,
			GetOwnedAuctionInfo = function(i) return rows[i] end,
			GetItemKeyInfo = function(key)
				return { itemName = "Item", quality = 1, isCommodity = key.itemID == 2835 }
			end,
		}
		local list = Agio.AH.Query.GetOwnedList()
		_G.C_AuctionHouse = prev
		AssertEq(list[1].unitPrice, 13, "a commodity buyout is already the unit price")
		AssertEq(list[1].totalPrice, 328 * 13, "the commodity total is quantity x unit price")
		AssertEq(O.ActiveListedTotal({ list[1] }), 328 * 13, "En venta multiplies unit price by quantity")
		AssertEq(list[2].totalPrice, 100000, "an item auction keeps its whole-stack buyout")
		AssertEq(list[2].unitPrice, 25000, "an item auction derives the unit price")
	end)

	Test("AuctionsView builds and shows the UNITARIO column next to CANT. and TU PRECIO", function()
		local function NewWidget(kind)
			local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
			return setmetatable(w, {
				__index = function(t, k)
					if type(k) ~= "string" or not k:match("^%u") then
						return nil
					end
					if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
						return function() return NewWidget("Texture") end
					end
					if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
					if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
					if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
					if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
					if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
					if k == "Show" then return function(self) self._shown = true end end
					if k == "Hide" then return function(self) self._shown = false end end
					if k == "GetStringWidth" then return function() return 60 end end
					if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
					if k == "GetText" then return function(self) return self._text end end
					if k == "GetNumber" then return function() return 0 end end
					if k == "HasFocus" then return function() return false end end
					if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
					if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
					return function() end
				end,
			})
		end
		local prevCreateFrame = _G.CreateFrame
		local prevCreateText = Agio.Theme.CreateText
		local texts = {}
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Agio.Theme.CreateText = function(parent, role, size)
			local fs = prevCreateText(parent, role, size)
			if type(fs) == "table" then texts[#texts + 1] = fs end
			return fs
		end
		local ok, err = pcall(function()
			local view = Agio.UI.AuctionsView.Create(NewWidget("Frame"))
			view:Refresh()
		end)
		_G.CreateFrame = prevCreateFrame
		Agio.Theme.CreateText = prevCreateText
		AssertTrue(ok, "AuctionsView builds and renders with the fake client: " .. tostring(err))
		local found = {}
		for i = 1, #texts do
			found[texts[i]._text] = true
		end
		AssertTrue(found["UNITARIO"], "UNITARIO header renders")
		AssertTrue(found["CANT."], "CANT. header renders")
		AssertTrue(found["TU PRECIO"], "TU PRECIO header renders")
	end)

	Test("AuctionsView: UNITARIO sits next to CANT. and TU PRECIO and restores alpha on reuse", function()
		local path = "Agio_AH/UI/AuctionsView.lua"
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		AssertTrue(src:find('"UNITARIO"', 1, true) ~= nil, "UNITARIO header exists")
		AssertTrue(src:find('"TU PRECIO"', 1, true) ~= nil, "TU PRECIO header still exists")
		AssertTrue(src:find("Owned.UnitPrice(auc)", 1, true) ~= nil, "unit price comes from the rule")
		AssertTrue(src:find("Owned.Gross(auc)", 1, true) ~= nil, "TU PRECIO uses the stack total")
		AssertTrue(src:find("ContentAlpha(auc)", 1, true) ~= nil, "sold rows use the soft alpha")
		AssertTrue(src:find("HighlightAlpha(auc)", 1, true) ~= nil, "Vendido / En camino keep alpha 1")
		AssertTrue(src:find("row._perUnit:SetAlpha(contentAlpha)", 1, true) ~= nil, "unit column follows the alpha")
		AssertTrue(src:find("row._name:SetAlpha(contentAlpha)", 1, true) ~= nil, "reused rows restore the content alpha")
	end)

	Test("Owned listings: ListedValue is quantity x unit price, a stack total counts once, a legacy row uses unit x quantity", function()
		-- Item auction: one stack of 3 with a 1000 copper total buyout. Quantity x unit price (1000 / 3) = the total.
		AssertEq(O.ListedValue({ qty = 3, totalPrice = 1000, unitPrice = 333 }), 1000, "a stack total is not rounded per unit")
		-- Commodity-style row with no stack total: unit price x quantity.
		AssertEq(O.ListedValue({ qty = 7, unitPrice = 150 }), 1050, "legacy row: unit price x quantity")
		AssertEq(O.ListedValue({ qty = 1, totalPrice = 250 }), 250, "a single item auction is its buyout")
		AssertEq(O.ListedValue({ qty = 0, totalPrice = 90 }), 90, "a zero quantity counts as one")
		AssertEq(O.ListedValue(nil), 0, "no row, no value")
		AssertEq(O.ListedValue({ qty = 3, totalPrice = 1001 }), 1001, "a total that does not divide by 3 is kept whole")
	end)

	Test("Owned listings: ActiveListedTotal sums only the active rows, excludes sold and in-transit rows, and is 0 when empty", function()
		local a1 = { qty = 2, unitPrice = 100, saleStatus = 0 }           -- commodity: 200
		local a2 = { qty = 1, totalPrice = 5000, saleStatus = 0 }         -- item auction: 5000
		local sold1 = { qty = 4, unitPrice = 999, saleStatus = 1 }        -- in transit: never listed
		local soldStatus = { qty = 1, totalPrice = 7000, status = 1 }    -- sold by the status field: never listed
		local rows = { a1, sold1, a2, soldStatus }
		AssertEq(O.ActiveListedTotal(rows), 5200, "only the two active rows, 200 + 5000")
		AssertEq(O.ActiveListedTotal({ sold1, soldStatus }), 0, "only sold rows: nothing is listed")
		AssertEq(O.ActiveListedTotal({}), 0, "an empty list is 0")
		AssertEq(O.ActiveListedTotal(nil), 0, "nil is 0")
		AssertEq(#rows, 4, "the input list is not mutated")
		AssertEq(O.ActiveListedTotal({ a2 }), 5000, "one item auction")
	end)

	Test("Mis Subastas: the totals are the plain subtitle under the title, the six counts sit in the filter bar", function()
		local function NewWidget(kind)
			local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
			return setmetatable(w, {
				__index = function(t, k)
					if type(k) ~= "string" or not k:match("^%u") then
						return nil
					end
					if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
						return function() return NewWidget("Texture") end
					end
					if k == "GetWidth" then return function() return 900 end end
					if k == "GetHeight" then return function() return 400 end end
					if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
					if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
					if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
					if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
					if k == "Show" then return function(self) self._shown = true end end
					if k == "Hide" then return function(self) self._shown = false end end
					if k == "GetStringWidth" then return function() return 60 end end
					if k == "GetStringHeight" then return function() return 14 end end
					if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
					if k == "GetText" then return function(self) return self._text end end
					if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
					if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
					return function() end
				end,
			})
		end
		local prevCreateFrame, prevCreateText = _G.CreateFrame, Agio.Theme.CreateText
		local prevOwned = Agio.AH.Query.GetOwnedList
		local texts = {}
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Agio.Theme.CreateText = function(parent, role, size)
			local fs = prevCreateText(parent, role, size)
			if type(fs) == "table" then texts[#texts + 1] = fs end
			return fs
		end
		Agio.AH.Query.GetOwnedList = function()
			return {
				{ itemId = 2589, name = "Synthetic cloth", qty = 2, unitPrice = 10000, totalPrice = 20000, saleStatus = 0 },
				{ itemId = 2592, name = "Synthetic wool", qty = 1, unitPrice = 5000, totalPrice = 5000, saleStatus = 0 },
				{ itemId = 2593, name = "Synthetic silk", qty = 1, unitPrice = 8000, totalPrice = 8000, saleStatus = 1 },
			}
		end
		local ok, err = pcall(function()
			Agio.UI.AuctionsView.Create(NewWidget("Frame")):Refresh()
		end)
		_G.CreateFrame, Agio.Theme.CreateText = prevCreateFrame, prevCreateText
		Agio.AH.Query.GetOwnedList = prevOwned
		AssertTrue(ok, "AuctionsView renders: " .. tostring(err))
		local byText, order = {}, {}
		for i = 1, #texts do
			byText[texts[i]._text] = texts[i]
			order[texts[i]._text] = i
		end
		AssertTrue(byText["Mis Subastas"] ~= nil, "the section title is shown")
		local transit = Agio.Strings.T("ah", "transit_label") .. ": " .. Agio.Money.Format(O.InTransitTotal({ { qty = 1, unitPrice = 8000, totalPrice = 8000, saleStatus = 1 } }))
		local listed = Agio.Strings.T("ah", "listed_label") .. ": " .. Agio.Money.Format(25000)
		AssertTrue(byText[transit] ~= nil, "subtitle: En camino with the net gold of the sold auction")
		AssertTrue(byText[listed] ~= nil, "subtitle: En venta with the value of the active auctions")
		AssertTrue(byText[" · "] ~= nil, "the two totals are joined by a middle dot")
		AssertTrue(order["Mis Subastas"] < order[transit] and order[transit] < order[listed], "title, then En camino, then En venta")
		AssertTrue(byText["Activas: 2 · Vendidas: 1 · 0 undercut · 0 más barato · 2 sin escanear · 0 sin datos"] ~= nil,
			"the six counts are in the filter bar even before a scan")

		local fh = assert(io.open("Agio_AH/UI/AuctionsView.lua", "rb"))
		local src = fh:read("*a")
		fh:close()
		AssertEq(src:find('SetScript("OnClick"', 1, true) ~= nil and src:find('SetSelected("sold")', 1, true), nil,
			"the totals are not clickable: no click selects the sold filter")
		AssertTrue(src:find("ActiveListedTotal", 1, true) ~= nil, "En venta uses the pure rule")
		AssertTrue(src:find("GetStringWidth", 1, true) ~= nil, "widths are measured, so the texts reflow")
		AssertEq(src:find('"|cffFF4D4D" .. AText("summary_undercut"', 1, true), nil, "the counts are plain text")
		local es = Agio.Strings.T("ah", "transit_tip_body")
		AssertEq(es:lower():find("clic", 1, true), nil, "the tooltip no longer asks for a click")
		local entry = Agio.Strings.Entry("ah", "transit_tip_body") or {}
		AssertEq(tostring(entry.en):lower():find("click", 1, true), nil, "en: the tooltip no longer asks for a click")
		AssertEq((Agio.Strings.Entry("ah", "auctions_title") or {}).en, "My Auctions", "en title")
	end)
end
