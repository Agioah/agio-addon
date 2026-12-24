-- Offline tests for the Sell tab's first listing (0.3.12): the first bag item is selected automatically when the view is
-- built (the Auction House opens, before the tab is shown), and its competition listing must load exactly like a click
-- once the tab is on screen. A search is never sent for a hidden tab; a refused search is parked and sent on readiness.
-- The real SellView, Query and Gate code runs against a fake C_AuctionHouse. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_select.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				-- A hook runs after the frame's own script, as the client does (the money boxes and the price box use it).
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
		}
	end

	local function Logs(env, evt)
		local out = {}
		for i = 1, #env.logs do
			if env.logs[i].evt == evt then
				out[#out + 1] = env.logs[i]
			end
		end
		return out
	end

	local function LastLog(env, evt)
		local list = Logs(env, evt)
		return list[#list]
	end

	-- The Sell view as the Auction House builds it: at the opening, before its tab is shown. `ShowTab` and `HideTab`
	-- do what AHFrame does when the player switches to the tab and away from it.
	local function BuildSell(env)
		local v = { frames = {} }
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			v.frames[#v.frames + 1] = w
			return w
		end
		local ok, root = pcall(Agio.UI.SellView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
		AssertTrue(ok, "the Sell view builds on the fake client: " .. tostring(root))
		v.root = root
		v.ShowTab = function()
			v.root:SetShown(true)
			v.root:Refresh()
		end
		v.HideTab = function()
			v.root:SetShown(false)
		end
		-- A player's click on the row of an item (the row's mouse-up handler, as the client delivers it).
		v.Click = function(id)
			for i = 1, #v.frames do
				local row = v.frames[i]
				if row._bagItem and row._bagItem.id == id and row._tipHit then
					row._tipHit:GetScript("OnMouseUp")(row._tipHit, "LeftButton")
					return true
				end
			end
			return false
		end
		return v
	end

	-- Runs fn(env) with the fake client, the bags, the log and the events captured. Everything is restored afterwards.
	local function WithSellSelect(fn)
		local saved = {
			ahApi = _G.C_AuctionHouse, getTime = _G.GetTime, createFrame = _G.CreateFrame, log = Agio.Log,
			register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify, scan = Agio.AH.Post.ScanSellableBags,
			offers = Agio.AH.Query.GetSearchOffers, answer = Agio.AH.Query.RecordSearchAnswer,
			vendor = Agio.PriceEngine.VendorVsAuction,
		}
		local env = { bags = {}, handlers = {}, logs = {}, toasts = {}, wire = {}, ready = true, clock = 100 }
		_G.C_AuctionHouse = {
			-- The client's send: the item searched is recorded. Readiness is the throttle flag of the fake client.
			SendSearchQuery = function(key)
				env.wire[#env.wire + 1] = key
				return true
			end,
			IsThrottledMessageSystemReady = function() return env.ready end,
			PostItem = function() return false end, -- accepted: no confirmation needed
		}
		_G.GetTime = function() return env.clock end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		Agio.Kit.Notify = function(message, kind)
			env.toasts[#env.toasts + 1] = { message = message, kind = kind }
		end
		Agio.AH.Post.ScanSellableBags = function() return env.bags end
		-- The answer of the search is empty but present: the listing of the item is loaded.
		Agio.AH.Query.GetSearchOffers = function() return {}, false end
		Agio.AH.Query.RecordSearchAnswer = function() end
		Agio.PriceEngine.VendorVsAuction = function() return nil end
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Agio.AH.Buy.ClearListStale("test_reset")

		local ok, err = pcall(fn, env)

		Agio.AH.Buy.ClearListStale("test_reset")
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		_G.C_AuctionHouse, _G.GetTime, _G.CreateFrame = saved.ahApi, saved.getTime, saved.createFrame
		Agio.Log, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.log, saved.register, saved.notify
		Agio.AH.Post.ScanSellableBags, Agio.AH.Query.GetSearchOffers = saved.scan, saved.offers
		Agio.AH.Query.RecordSearchAnswer, Agio.PriceEngine.VendorVsAuction = saved.answer, saved.vendor
		AssertTrue(ok, tostring(err))
	end

	Test("Sell first listing: the view built at the opening starts hidden and sends no search before its tab is shown", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			AssertTrue(not v.root:IsShown(), "a view built at the opening starts hidden, its tab is not shown yet")
			AssertEq(#env.wire, 0, "nothing is sent to the Auction House while the tab is hidden")
		end)
	end)

	Test("Sell first listing: the first show of the tab sends the search of the auto-selected item, once", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			v.ShowTab()
			local selectedId = v.root:GetSelectedItem().id
			AssertEq(#env.wire, 1, "the first show searches the auto-selected item")
			AssertEq(env.wire[1].itemID, selectedId, "the search is for the item selected on the view")
			-- The first selection is the auto pick of the first show; the show pass after it finds the listing pending.
			local sel = Logs(env, "sell.select")[1]
			AssertTrue(sel ~= nil, "the selection is logged as sell.select")
			AssertEq(sel.data.trigger, "auto", "the selection came from the view, not a click")
			AssertEq(sel.data.search, "sent", "the search was sent")
			AssertEq(sel.data.itemID, selectedId, "the log names the item")

			-- The answer arrives: a later show keeps the listing and sends no new search.
			env.handlers.ITEM_SEARCH_RESULTS_UPDATED()
			v.HideTab()
			v.ShowTab()
			AssertEq(#env.wire, 1, "a second show of a listed item sends no search")
		end)
	end)

	Test("Sell first listing: a throttled first show parks the auto-selected search and sends it on readiness", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			env.ready = false
			v.ShowTab()
			local selectedId = v.root:GetSelectedItem().id
			AssertEq(#env.wire, 0, "nothing reaches the client while it is throttled")
			local sel = Logs(env, "sell.select")[1]
			AssertEq(sel.data.search, "parked", "the refused search is parked, not dropped")

			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, 1, "the parked search is sent once the client is ready")
			AssertEq(env.wire[1].itemID, selectedId, "it is the search of the auto-selected item")
		end)
	end)

	Test("Sell first listing: a selection made while the tab is hidden sends nothing; the first show sends it", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12), Ore(203, 5) }
			local v = BuildSell(env)
			-- The bags are read while the tab is hidden: the first row is selected, with no search.
			v.root:Refresh()
			AssertEq(#env.wire, 0, "a hidden tab sends no search")
			local skipped = LastLog(env, "sell.select")
			AssertEq(skipped.data.search, "skipped", "the hidden selection is logged as skipped")
			AssertEq(skipped.data.reason, "hidden", "with its reason")

			-- The selected item leaves the bags while the tab is still hidden: the row at its position is selected, still no search.
			local gone = v.root:GetSelectedItem().id
			local left = {}
			for i = 1, #env.bags do
				if env.bags[i].id ~= gone then left[#left + 1] = env.bags[i] end
			end
			env.bags = left
			v.root:Refresh()
			AssertEq(#env.wire, 0, "a hidden tab sends no search, even when its selection moves")
			AssertTrue(v.root:GetSelectedItem().id ~= gone, "the row now at its position is selected")

			v.ShowTab()
			AssertEq(#env.wire, 1, "the first show searches the item now selected, once")
			AssertEq(env.wire[1].itemID, v.root:GetSelectedItem().id, "the search is for the selected item")
		end)
	end)

	Test("Sell first listing: a click on a row sends its search at once and is logged as a click", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			v.ShowTab()
			AssertEq(#env.wire, 1, "the auto-selected item is searched on the first show")
			AssertTrue(v.Click(202), "the row of item 202 is on screen")
			AssertEq(#env.wire, 2, "the click sends its search")
			AssertEq(env.wire[2].itemID, 202, "for the clicked item")
			local sel = LastLog(env, "sell.select")
			AssertEq(sel.data.trigger, "click", "the selection is logged as a click")
			AssertEq(sel.data.search, "sent", "and its search was sent")
		end)
	end)

	-- A user edit of an EditBox: the text is what the client holds after the keystroke, and every script and hook runs.
	local function UserType(box, text)
		box._text = text
		if box._scripts.OnTextChanged then
			box._scripts.OnTextChanged(box, true)
		end
	end

	Test("Sell quantity: the field holds the bag units of the selected item, 0212391293 is held to them, and an item change lowers it", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			v.ShowTab()
			local qty = v.root:QuantityBoxForTests()
			AssertEq(qty:GetValue(), 37, "the item opens on its whole bag")
			UserType(qty.editBox, "0212391293")
			AssertEq(qty.editBox:GetText(), "37", "a typed 0212391293 is shown at the bag's 37 units")
			AssertEq(qty:GetValue(), 37, "and posts 37 units")
			AssertTrue(v.Click(202), "the row of item 202 is clicked (12 units in the bag)")
			AssertEq(qty:GetValue(), 12, "the item change lowers the quantity to its 12 units")
			AssertEq(qty.editBox:GetText(), "12", "the field shows 12")
			UserType(qty.editBox, "0212391293")
			AssertEq(qty.editBox:GetText(), "12", "the same paste is held to 12")
			AssertTrue(v.Click(201), "the row of item 201 is clicked again")
			AssertEq(qty:GetValue(), 37, "the bag's 37 units come back on that item")
		end)
	end)

	Test("Sell quantity: a posting never carries more units than the bag holds, whatever the field shows", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37) }
			local v = BuildSell(env)
			v.ShowTab()
			local qty = v.root:QuantityBoxForTests()
			local item = v.root:GetSelectedItem()
			AssertEq(Agio.MODULES.SellPlanner.ClampPostQty(item, 500), 37, "the posting clamp holds the bag too")
			AssertEq(qty:GetValue(), 37, "the field holds the same 37")
		end)
	end)

	Test("Sell gold price: a typed 9999999 gold is clamped to the gold limit and the total to 214748g 36s 47c", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37) }
			local v = BuildSell(env)
			v.ShowTab()
			local edits = {}
			for i = 1, #v.frames do
				if v.frames[i]._kind == "EditBox" then edits[#edits + 1] = v.frames[i] end
			end
			local gold, silver, copper = edits[2], edits[3], edits[4]
			UserType(gold, "9999999")
			AssertEq(gold:GetText(), "214748", "the gold box holds the gold limit")
			UserType(silver, "99")
			UserType(copper, "99")
			AssertEq(silver:GetText(), "36", "silver drops to fit the total")
			AssertEq(copper:GetText(), "47", "copper drops to 47: 214748g 36s 47c")
		end)
	end)

	Test("Sell selection: the price field follows the selected item and clears when the item has no known price", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local savedPrice = Agio.PriceEngine.GetPrice
			Agio.PriceEngine.GetPrice = function(key)
				if key == "i:201" then return { lowest = 1111, typical = 5000 } end
				if key == "i:202" then return nil end
				return nil
			end
			local ok, err = pcall(function()
				local v = BuildSell(env)
				v.ShowTab()
				local edits = {}
				for i = 1, #v.frames do
					if v.frames[i]._kind == "EditBox" then edits[#edits + 1] = v.frames[i] end
				end
				AssertTrue(#edits >= 4, "the view has the quantity box and the three price boxes")
				local function Price()
					return edits[2]:GetText() .. "/" .. edits[3]:GetText() .. "/" .. edits[4]:GetText()
				end
				AssertEq(Price(), "0/50/0", "item 201 opens on its market price (50s)")
				AssertTrue(v.Click(202), "the row of item 202 is clicked")
				AssertEq(Price(), "0/0/0", "item 202 has no price: the box is cleared, not left on the previous item's price")
				AssertTrue(v.Click(201), "the row of item 201 is clicked again")
				AssertEq(Price(), "0/49/0", "item 201 gets its own price back: 99 % of its market, as nobody else sells it (#245)")
			end)
			Agio.PriceEngine.GetPrice = savedPrice
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Sell answers: a late answer of another item (item key or commodity id) changes nothing; the selected item's answer is read", function()
		WithSellSelect(function(env)
			env.bags = { Ore(201, 37), Ore(202, 12) }
			local v = BuildSell(env)
			v.ShowTab()
			local selectedId = v.root:GetSelectedItem().id
			local otherId = selectedId == 201 and 202 or 201
			local read, recorded = 0, 0
			Agio.AH.Query.GetSearchOffers = function() read = read + 1; return {}, false end
			Agio.AH.Query.RecordSearchAnswer = function() recorded = recorded + 1 end
			-- The late answer of another item's search: an item key, then a commodity answer that names its item id.
			env.handlers.ITEM_SEARCH_RESULTS_UPDATED("ITEM_SEARCH_RESULTS_UPDATED", { itemID = otherId, itemLevel = 0, itemSuffix = 0 })
			env.handlers.COMMODITY_SEARCH_RESULTS_UPDATED("COMMODITY_SEARCH_RESULTS_UPDATED", otherId)
			AssertEq(read, 0, "no offer of another item is read")
			AssertEq(recorded, 0, "and no price of another item is recorded")
			AssertEq(v.root:GetSelectedItem().id, selectedId, "the selection is unchanged")
			local ignored = LastLog(env, "search.answer.other")
			AssertTrue(ignored ~= nil, "the ignored answer is logged at debug")
			-- The answer of the selected item is read as before.
			env.handlers.ITEM_SEARCH_RESULTS_UPDATED("ITEM_SEARCH_RESULTS_UPDATED", { itemID = selectedId, itemLevel = 0, itemSuffix = 0 })
			AssertEq(read, 1, "the selected item's answer is read once")
			AssertEq(recorded, 1, "and recorded once")
			-- An answer without its argument is taken as before (the events of the client that carry no key).
			env.handlers.ITEM_SEARCH_RESULTS_UPDATED()
			AssertEq(read, 2, "an answer without a key is read as before")
		end)
	end)

	-- The first frame of a list that matches pred (the view's frames are plain lists).
	local function FindFrame(list, pred)
		for i = 1, #list do
			if pred(list[i]) then
				return list[i]
			end
		end
		return nil
	end
	-- The view's competition rows in slot order (the pooled rows), and its price line: the competition line is the one with a
	-- place (_top) once drawn; the posting bar's line has a tag and a rule too.
	local function CompRows(v)
		local rows = {}
		for i = 1, #v.frames do
			local f = v.frames[i]
			if f._cells and f._buy then
				rows[#rows + 1] = f
			end
		end
		return rows
	end
	local function PriceLine(v)
		return FindFrame(v.frames, function(f) return f._tagBox ~= nil and f._rule ~= nil and f._top ~= nil end)
	end

	Test("Sell price line: the box opens on the recommended price, the line sits where the posting lands, and a row click moves it", function()
		WithSellSelect(function(env)
			env.bags = { Ore(401, 37) }
			local savedRef = Agio.PriceEngine.GetReference
			local lots = {
				{ unitPrice = 9000, price = 9000, qty = 2, isMine = false, auctionID = 1 },
				{ unitPrice = 9500, price = 9500, qty = 3, isMine = false, auctionID = 2 },
				{ unitPrice = 10000, price = 10000, qty = 1, isMine = false, auctionID = 3 },
			}
			Agio.AH.Query.GetSearchOffers = function() return lots, false end
			Agio.PriceEngine.GetReference = function() return 10000, 0, "typical" end
			Agio.AH.Query.ForgetAnswers()
			local ok, err = pcall(function()
				local v = BuildSell(env)
				v.ShowTab()
				AssertTrue(v.Click(401), "the bag item is picked")
				env.handlers.ITEM_SEARCH_RESULTS_UPDATED()
				local edits = {}
				for i = 1, #v.frames do
					if v.frames[i]._kind == "EditBox" then edits[#edits + 1] = v.frames[i] end
				end
				AssertEq(edits[2]:GetText() .. "/" .. edits[3]:GetText(), "0/90", "the box opens on the cheapest offer, 90 silver: exactly 90 % of the market")
				local line = PriceLine(v)
				AssertTrue(line ~= nil, "the price line exists")
				AssertEq(line:IsShown(), true, "the price line shows")
				AssertEq(line._top, 0, "the line takes the first slot: its price is the cheapest offer")
				local rows = CompRows(v)
				-- Slot 1 is the line's; slots 2-4 are the 9000, 9500 and 10000 offers.
				AssertTrue(rows[3] ~= nil and rows[3]._scripts.OnClick ~= nil, "slot 3 is the 9500 offer's row")
				rows[3]._scripts.OnClick(rows[3], "LeftButton")
				AssertEq(edits[2]:GetText() .. "/" .. edits[3]:GetText(), "0/95", "the row click copies its price")
				local rowH = Agio.Theme.Num("rowh") or 30
				AssertEq(line._top, rowH, "the line moves to the place of 95 silver: after the first offer")
				AssertEq(Agio.Motion.IsProgressing(line) and true or false, Agio.Motion.AnimationsEnabled() and true or false,
					"the row click slides the line, unless animations are off")
			end)
			Agio.PriceEngine.GetReference = savedRef
			Agio.AH.Query.ForgetAnswers()
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Sell price dots: the quantity dot marks the wall lot, and the bag icon dot shows only for items whose competition is known", function()
		WithSellSelect(function(env)
			env.bags = { Ore(301, 37), Ore(302, 12) }
			local savedRef = Agio.PriceEngine.GetReference
			local lots = {
				{ unitPrice = 10100, price = 10100, qty = 5, isMine = false, auctionID = 1 },
				{ unitPrice = 10400, price = 10400, qty = 12, isMine = false, auctionID = 2 },
				{ unitPrice = 10900, price = 10900, qty = 20, isMine = false, auctionID = 3 },
			}
			Agio.AH.Query.GetSearchOffers = function() return lots, false end
			Agio.PriceEngine.GetReference = function() return 10000, 0, "typical" end
			Agio.AH.Query.ForgetAnswers()
			local ok, err = pcall(function()
				local v = BuildSell(env)
				v.ShowTab()
				v.Click(301)
				env.handlers.ITEM_SEARCH_RESULTS_UPDATED()
				local rows = CompRows(v)
				local marked = {}
				for i = 1, #rows do
					if rows[i]._wallDot and rows[i]._wallDot._shown and rows[i]:IsShown() then
						marked[#marked + 1] = i
					end
				end
				AssertEq(#marked, 1, "exactly one lot carries the quantity dot")
				-- The box opens on 10800 (the wall lot less one silver), so the line sits in slot 3 and the 10900 lot is slot 4.
				AssertEq(marked[1], 4, "the dot is on the 20-unit lot at 10900 (slot 4, after the line's slot 3)")
				local bagRows = {}
				for i = 1, #v.frames do
					local f = v.frames[i]
					if f._bagItem and f._recDot then bagRows[f._bagItem.id] = f end
				end
				AssertEq(bagRows[301]._recDot._shown, true, "the selected item with a known competition has its recommendation dot")
				AssertEq(bagRows[302]._recDot._shown, false, "an item whose competition is not known has no dot")
			end)
			Agio.PriceEngine.GetReference = savedRef
			Agio.AH.Query.ForgetAnswers()
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Sell favorite ribbon: a favorite bag item shows its ribbon, a click takes it out, and Deshacer puts it back (#250)", function()
		WithSellSelect(function(env)
			env.bags = { Ore(501, 5), Ore(502, 5) }
			local savedDb = Agio.db.shoppingLists
			Agio.db.shoppingLists = {}
			local Lists = Agio.MODULES.ShoppingLists
			local Transfer = Agio.MODULES.BuyListsTransfer
			local ok, err = pcall(function()
				AssertEq(Lists.SetFavorite(501, true), true, "setup: 501 is a favorite")
				local v = BuildSell(env)
				v.ShowTab()
				local rows = {}
				for i = 1, #v.frames do
					local f = v.frames[i]
					if f._bagItem and f._favBtn then rows[f._bagItem.id] = f end
				end
				AssertTrue(rows[501] ~= nil and rows[502] ~= nil, "both bag rows have their ribbon")
				AssertEq(rows[501]._favBtn:IsShown(), true, "a favorite shows its ribbon filled")
				AssertEq(rows[502]._favBtn:IsShown(), false, "another item shows no ribbon off its row")
				AssertEq(rows[501]._favBtn._drag, nil, "the ribbon never starts a drag")

				rows[501]._favBtn._scripts.OnClick(rows[501]._favBtn)
				AssertEq(Lists.IsFavorite(501), false, "the click takes the favorite out")
				AssertEq(Transfer.CanUndo(), true, "the change is one Deshacer entry")
				AssertEq(env.toasts[#env.toasts].message, Agio.Strings.T("ah", "favorite_removed", Ore(501, 5).name),
					"the toast names the item")

				AssertEq(Transfer.Undo(), true, "Deshacer runs")
				AssertEq(Lists.IsFavorite(501), true, "Deshacer brings the favorite back")

				rows[502]._favBtn._scripts.OnClick(rows[502]._favBtn)
				AssertEq(Lists.IsFavorite(502), true, "a click on another item's ribbon adds it")
			end)
			Agio.db.shoppingLists = savedDb
			AssertTrue(ok, tostring(err))
		end)
	end)
end
