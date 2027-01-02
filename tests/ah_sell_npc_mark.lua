-- Offline tests for the NPC marks of the Sell tab's sell list (#60). When the list is built, every item the NPC pays more
-- for than the auction would net (the vendor rule of SellView, PriceEngine.VendorVsAuction) is marked: it shows the red
-- "Sell to NPC" tag, it always sorts at the bottom of the list regardless of the price sort (sorted among themselves),
-- and no automatic selection lands on it. A marked item stays selectable and postable (the posting warning still arms
-- Confirmar). Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_npc_mark.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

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
				if k == "SetWidth" then return function(self, w) self._w = w end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "SetTextColor" then return function(self, r, g, b, a) self._color = { r, g, b, a } end end
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	-- A stackable bag item. `price` (copper) is the cheapest known offer the item opens on; without it the item has no
	-- offer and its price comes from the reference (env.prices).
	local function Ore(id, qty, price)
		local item = {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
		}
		if price then
			item.offers = { { id = id, price = price, qty = 1, unitPrice = price } }
		end
		return item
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

	-- Builds the Sell view with the fake client. The first frame the view creates is its root: its OnHide hook is kept so a
	-- test can hide the view. The buttons keep their labels, the edit boxes are collected in creation order, every frame is
	-- kept so a test can find a bag row.
	local function Open(env)
		local v = { hooks = {}, buttons = {}, edits = {}, frames = {} }
		local capture = true
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			v.frames[#v.frames + 1] = w
			if kind == "EditBox" then
				v.edits[#v.edits + 1] = w
			end
			if kind == "Frame" and capture then
				capture = false
				w.HookScript = function(_, ev, fn) v.hooks[ev] = fn end
			end
			return w
		end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = env.prevCreateButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				v.buttons[#v.buttons + 1] = b
			end
			return b
		end
		local ok, root = pcall(Agio.UI.SellView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
		AssertTrue(ok, "the Sell view builds with the fake client: " .. tostring(root))
		v.root = root
		root:SetShown(true) -- the Sell tab is on screen

		local function ButtonLabelled(text)
			for i = 1, #v.buttons do
				if v.buttons[i]._testLabel == text then
					return v.buttons[i]
				end
			end
			return nil
		end
		v.postBtn = ButtonLabelled(Agio.Strings.T("ah", "sell_post"))
		AssertTrue(v.postBtn ~= nil, "the Sell tab has the Publicar button")

		-- The bag list as the window shows it: the sell list is re-read from the fake bags on every show.
		v.Show = function(items)
			env.bags = items
			v.root:Refresh()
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
		-- The drawn row of a bag item (the last one drawn for it).
		v.RowOf = function(id)
			local found = nil
			for i = 1, #v.frames do
				local row = v.frames[i]
				if row._bagItem and row._bagItem.id == id and row._tag and row:IsShown() then
					found = row
				end
			end
			return found
		end
		v.Publicar = function()
			v.postBtn:GetScript("OnClick")()
		end
		v.Label = function()
			return v.postBtn._label._text
		end
		v.SelectedKey = function()
			local sel = v.root:GetSelectedItem()
			return sel and sel.key or nil
		end
		v.Order = function()
			local keys = {}
			local items = v.root:GetBagItems()
			for i = 1, #items do
				keys[i] = items[i].key
			end
			return table.concat(keys, ",")
		end
		return v
	end

	-- Runs `fn(env)` with the bags, the prices, the vendor rule, the posting, the toasts, the log and the searches faked.
	-- Everything is restored afterwards, also when a test fails.
	local function WithNpcSell(fn)
		local saved = {
			scan = Agio.AH.Post.ScanSellableBags, find = Agio.AH.Post.FindSellableBag, post = Agio.AH.Post.PostFromBag,
			search = Agio.AH.Query.SearchItem, register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify,
			log = Agio.Log, vendor = Agio.PriceEngine.VendorVsAuction, reference = Agio.PriceEngine.GetReference,
			clock = _G.GetTime, createFrame = _G.CreateFrame, createButton = Agio.Theme.Button.Create,
		}
		local env = {
			bags = {}, posts = {}, toasts = {}, logs = {}, handlers = {}, searches = {}, vendorCalls = {},
			prices = {}, npcBeats = {}, prevCreateButton = saved.createButton,
		}
		Agio.AH.Post.ScanSellableBags = function() return env.bags end
		Agio.AH.Post.FindSellableBag = function(key)
			for i = 1, #env.bags do
				if env.bags[i].key == key then
					return env.bags[i]
				end
			end
			return nil
		end
		Agio.AH.Post.PostFromBag = function(bag, slot, duration, qty, unit)
			env.posts[#env.posts + 1] = { bag = bag, slot = slot, duration = duration, qty = qty, unit = unit }
			return true
		end
		Agio.AH.Query.SearchItem = function(key)
			env.searches[#env.searches + 1] = key
			return true
		end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		Agio.Kit.Notify = function(message, kind)
			env.toasts[#env.toasts + 1] = { message = message, kind = kind }
		end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		-- The reference price of an item (what the bag row shows when no offer is known); nil when there is none.
		Agio.PriceEngine.GetReference = function(key)
			return env.prices[key]
		end
		-- The vendor rule of the core: nil when the unit price is unknown, else whether the NPC beats the auction.
		Agio.PriceEngine.VendorVsAuction = function(key, unit, qty)
			env.vendorCalls[#env.vendorCalls + 1] = { key = key, unit = unit, qty = qty }
			if not unit or unit <= 0 then
				return nil
			end
			if env.npcBeats[key] then
				return { vendorTotal = 3000, netAuction = 2500, gain = 500, vendorWins = true }
			end
			return { vendorTotal = 100, netAuction = 2500, gain = -2400, vendorWins = false }
		end
		_G.GetTime = function() return 100 end
		Agio.AH.Gate.SetStateForTests(nil, false)

		local ok, err = pcall(fn, env)

		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.FindSellableBag, Agio.AH.Post.PostFromBag = saved.scan, saved.find, saved.post
		Agio.AH.Query.SearchItem, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.search, saved.register, saved.notify
		Agio.Log, Agio.PriceEngine.VendorVsAuction, Agio.PriceEngine.GetReference = saved.log, saved.vendor, saved.reference
		_G.GetTime, _G.CreateFrame, Agio.Theme.Button.Create = saved.clock, saved.createFrame, saved.createButton
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end

	local PLAN = Agio.MODULES.SellPlanner
	local PUBLICAR = Agio.Strings.T("ah", "sell_post")
	local CONFIRMAR = Agio.Strings.T("ah", "sell_post_confirm")

	Test("NPC marks: the list marks what the NPC pays more for by the vendor rule, and nothing without a known price", function()
		WithNpcSell(function(env)
			env.prices = { ["i:201"] = 1000, ["i:203"] = 1000, ["i:204"] = 800 }
			env.npcBeats = { ["i:203"] = true }
			local v = Open(env)
			-- 201, 203 and 204 open on their reference price (no offer yet), 202 has no price at all; 203 is the one the NPC beats.
			v.Show({ Ore(201, 5), Ore(202, 5), Ore(203, 5), Ore(204, 5) })

			local items = v.root:GetBagItems()
			AssertEq(#items, 4, "the four bag items are listed")
			local marks = {}
			for i = 1, #items do
				marks[items[i].key] = items[i].npcPaysMore == true
			end
			AssertEq(marks["i:203"], true, "the NPC pays more for 203: it is marked")
			AssertEq(marks["i:201"], false, "201 sells better on the auction: not marked")
			AssertEq(marks["i:204"], false, "204 sells better on the auction: not marked")
			AssertEq(marks["i:202"], false, "202 has no known price: not marked")

			-- The rule is the core's, read with the price the item opens on and the default units of its posting.
			local call = nil
			for i = 1, #env.vendorCalls do
				if env.vendorCalls[i].key == "i:203" then
					call = env.vendorCalls[i]
				end
			end
			AssertTrue(call ~= nil, "the vendor rule is asked for 203")
			AssertEq(call.unit, 1000, "with the price 203 opens on")
			AssertEq(call.qty, PLAN.PostDefaultQty(items[#items]), "with the units its default posting carries")

			-- No auction house request per row: the marks never search an item (only the selected one is searched, here 201).
			for i = 1, #env.searches do
				AssertTrue(not (type(env.searches[i]) == "table" and env.searches[i].itemID ~= 201),
					"marking sends no search for the other rows")
			end

			local marked = Logs(env, "sell.npc_marked")
			AssertEq(#marked, 1, "the list build logs its marks once")
			AssertEq(marked[1].level, "debug", "the mark count is a debug line")
			AssertEq(marked[1].data.marked, 1, "one item is marked")
			AssertEq(marked[1].data.total, 4, "out of four")
		end)
	end)

	Test("NPC marks: the deposit of the chosen duration counts in the tag and in the warning; an unknown one does not (#259)", function()
		local realRule, realPrice = Agio.PriceEngine.VendorVsAuction, Agio.PriceEngine.GetPrice
		local realDeposit, realCopper = Agio.AH.Api.CalculateCommodityDeposit, Agio.AH.Api.SupportsCopperValues
		WithNpcSell(function(env)
			-- 5 units at 10s leave 47s 50c after the fee, and the NPC pays 45s: only a deposit above 2s 50c changes who wins.
			local deposits = { [1] = 100, [2] = 200, [3] = 600 }
			Agio.PriceEngine.VendorVsAuction = realRule
			Agio.PriceEngine.GetPrice = function() return { vendorSell = 900 } end
			Agio.AH.Api.CalculateCommodityDeposit = function(_, durIdx) return deposits[durIdx] end
			local function Commodity()
				local item = Ore(301, 5, 1000)
				item.isCommodity = true
				return item
			end
			local ok, err = pcall(function()
				local v = Open(env)
				local function Pick(label)
					for i = 1, #v.buttons do
						if v.buttons[i]._testLabel == label then
							v.buttons[i]:GetScript("OnClick")()
							return
						end
					end
					error("no duration button " .. label)
				end
				v.Show({ Commodity() })
				Pick("8h")
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, false, "8h: the auction leaves more")
				Pick("24h")
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, true, "24h: its deposit marks the row at once")
				v.Publicar()
				AssertEq(#env.posts, 0, "24h: the first click posts nothing")
				AssertEq(v.Label(), CONFIRMAR, "and the button asks to confirm")
				Pick("8h")
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, false, "back to 8h: the mark goes")
				deposits = {}
				Pick("24h")
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, false, "a deposit the client does not tell counts as nothing")
				v.Publicar()
				AssertEq(#env.posts, 1, "and Publicar posts at the first click")
				-- Without copper values the client posts 951 as 1000: 4750 left beats the NPC's 4500, where 951 would leave 4518.
				Agio.AH.Api.SupportsCopperValues = function() return false end
				Agio.PriceEngine.GetPrice = function() return { vendorSell = 910 } end
				local rounded = Ore(302, 5, 951) -- another item: the selected one keeps the offers it had
				rounded.isCommodity = true
				v.Show({ rounded })
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, false, "the price that is really posted is the one compared")
				Agio.AH.Api.SupportsCopperValues = function() return true end
				v.Show({ rounded })
				AssertEq(v.root:GetBagItems()[1].npcPaysMore, true, "with copper values the typed price counts: 4518 is under 4550")			end)
			Agio.PriceEngine.GetPrice, Agio.AH.Api.CalculateCommodityDeposit = realPrice, realDeposit
			Agio.AH.Api.SupportsCopperValues = realCopper
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("NPC marks: marked items always go last, in their bag order, with no Precio control", function()
		WithNpcSell(function(env)
			env.prices = { ["i:201"] = 1000, ["i:203"] = 1000, ["i:204"] = 800, ["i:205"] = 1000 }
			env.npcBeats = { ["i:203"] = true, ["i:205"] = true }
			local v = Open(env)
			v.Show({ Ore(203, 5, 1000), Ore(201, 5, 1000), Ore(205, 5, 1000), Ore(204, 5, 800) })
			AssertEq(v.Order(), "i:201,i:204,i:203,i:205", "the marked rows go to the bottom, in their bag order")
			for i = 1, #v.frames do
				AssertTrue(not v.frames[i]._sortToggle, "the Sell bag list has no sort toggle")
			end
		end)
	end)

	Test("Sell order: choosing an order in the menu saves it and re-orders the list at once", function()
		WithNpcSell(function(env)
			local realCreate, realSave = Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout
			local callbacks, savedOrder = nil, nil
			Agio.UI.SellBagsPanel.Create = function(root, S)
				callbacks = S
				return realCreate(root, S)
			end
			Agio.Config.SaveLayout = function(_, layout) savedOrder = layout.sellOrder end
			local ok, err = pcall(function()
				env.prices = { ["i:201"] = 1000, ["i:202"] = 1000, ["i:203"] = 1000 }
				local v = Open(env)
				local function Named(id, name)
					local item = Ore(id, 5, 1000)
					item.name = name
					return item
				end
				v.Show({ Named(201, "Zinc"), Named(202, "Mithril"), Named(203, "Adamantite") })
				AssertEq(v.Order(), "i:201,i:202,i:203", "the bag order first")
				callbacks.SetSellOrder("name")
				AssertEq(savedOrder, "name", "the order is saved")
				AssertEq(v.Order(), "i:203,i:202,i:201", "and the list is by name at once")
				callbacks.SetSellOrder("")
				AssertEq(v.Order(), "i:201,i:202,i:203", "back to the bag order")
			end)
			Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout = realCreate, realSave
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Sell order: % of market compares the latest lowest, and an item with no price goes last", function()
		WithNpcSell(function(env)
			local realCreate, realSave = Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout
			local callbacks = nil
			Agio.UI.SellBagsPanel.Create = function(root, S)
				callbacks = S
				return realCreate(root, S)
			end
			Agio.Config.SaveLayout = function() end
			Agio.PriceFeed.ClearLive("test")
			local lowest = { ["i:201"] = 1500, ["i:202"] = 500 }
			Agio.PriceEngine.GetReference = function(key, opts)
				if opts and opts.market then
					return 1000, nil, "typical"
				end
				if lowest[key] then
					return lowest[key], nil, "lowest"
				end
				return 1000, nil, "typical"
			end
			local ok, err = pcall(function()
				local v = Open(env)
				v.Show({ Ore(203, 5), Ore(201, 5), Ore(202, 5) })
				callbacks.SetSellOrder("mkt")
				AssertEq(v.Order(), "i:202,i:201,i:203", "50 %, 150 %, then the item with a market value only")
			end)
			Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout = realCreate, realSave
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("NPC marks: marked items stay last in every order of the menu, and in either direction (#255)", function()
		WithNpcSell(function(env)
			local realCreate, realSave = Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout
			local callbacks = nil
			Agio.UI.SellBagsPanel.Create = function(root, S)
				callbacks = S
				return realCreate(root, S)
			end
			Agio.Config.SaveLayout = function() end
			local ok, err = pcall(function()
				local prices = { ["i:201"] = 700, ["i:202"] = 900, ["i:203"] = 100, ["i:204"] = 300 }
				env.prices = prices
				env.npcBeats = { ["i:203"] = true, ["i:204"] = true }
				Agio.PriceEngine.GetReference = function(key, opts)
					if opts and opts.market then
						return prices[key] + 1000, nil, "typical"
					end
					return prices[key], nil, "lowest"
				end
				local v = Open(env)
				local function Named(id, name)
					local item = Ore(id, 5, prices["i:" .. id])
					item.name = name
					return item
				end
				-- The marked ones are first in the bags, by name, by price and by % of market.
				v.Show({ Named(204, "Bronze"), Named(202, "Zinc"), Named(203, "Adamantite"), Named(201, "Mithril") })
				AssertEq(v.Order(), "i:202,i:201,i:204,i:203", "bag order: the marked ones last")
				callbacks.SetSellOrder("name")
				AssertEq(v.Order(), "i:201,i:202,i:203,i:204", "by name: the marked ones last, by name among themselves")
				callbacks.SetSellOrder("price")
				AssertEq(v.Order(), "i:201,i:202,i:203,i:204", "by price: the marked ones last, though they are the cheapest")
				callbacks.SetSellOrder("mkt")
				AssertEq(v.Order(), "i:201,i:202,i:203,i:204", "by % of market: the marked ones last")
				callbacks.SetSellOrder("")
				AssertEq(v.Order(), "i:202,i:201,i:204,i:203", "back to the bag order")
			end)
			Agio.UI.SellBagsPanel.Create, Agio.Config.SaveLayout = realCreate, realSave
			AssertTrue(ok, tostring(err))
		end)
		-- The direction is a rule of the pure sort: the menu of the Sell list has no control to turn it.
		local list = {
			{ key = "a", id = 1, price = 500, npcPaysMore = true }, { key = "b", id = 2, price = 100 },
			{ key = "c", id = 3, price = 900, npcPaysMore = true }, { key = "d", id = 4, price = 300 },
		}
		local function Keys(dir)
			local sorted = Agio.MODULES.ItemListSort.Sort(list, { dir = dir }, function(it) return it.price end)
			local out = {}
			for i, it in ipairs(Agio.MODULES.SellPlanner.MarkedLast(sorted)) do
				out[i] = it.key
			end
			return table.concat(out, ",")
		end
		AssertEq(Keys("asc"), "b,d,a,c", "ascending: the marked ones last")
		AssertEq(Keys("desc"), "d,b,c,a", "descending: the marked ones still last, turned among themselves")
	end)

	Test("NPC marks: a marked row shows the red Sell to NPC tag, an unmarked row shows none", function()
		WithNpcSell(function(env)
			env.npcBeats = { ["i:203"] = true }
			local v = Open(env)
			v.Show({ Ore(201, 5, 1000), Ore(203, 5, 1000) })

			local tagged = v.RowOf(203)
			AssertTrue(tagged ~= nil, "the marked row is drawn")
			AssertTrue(tagged._tag:IsShown(), "the marked row shows its tag")
			AssertEq(tagged._tag:GetText(), Agio.Strings.T("ah", "sell_npc_tag"), "the tag reads Sell to NPC in the current language")
			local red = Agio.Theme.Token("bad")
			AssertTrue(tagged._tag._color ~= nil, "the tag is coloured")
			AssertEq(tagged._tag._color[1], red[1], "the tag takes the skin's red token (red)")
			AssertEq(tagged._tag._color[2], red[2], "the tag takes the skin's red token (green)")
			AssertEq(tagged._tag._color[3], red[3], "the tag takes the skin's red token (blue)")

			local plain = v.RowOf(201)
			AssertTrue(plain ~= nil, "the unmarked row is drawn")
			AssertTrue(not plain._tag:IsShown(), "the unmarked row shows no tag")
		end)
	end)

	Test("NPC marks: the first selection of the list skips marked items while an unmarked one is left", function()
		WithNpcSell(function(env)
			env.npcBeats = { ["i:201"] = true }
			local v = Open(env)
			v.Show({ Ore(201, 5, 1000), Ore(202, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:202", "the first unmarked item is selected, not the marked first row")
			-- The first selection of the list is the automatic one; the Refresh of the show then re-selects the same item (cause
			-- "show"), so the first sell.select line is the one that reads the automatic path.
			AssertEq(Logs(env, "sell.select")[1].data.cause, "auto", "the first selection is automatic")
		end)
	end)

	Test("NPC marks: when only marked items remain, the first of them is selected", function()
		WithNpcSell(function(env)
			env.npcBeats = { ["i:201"] = true, ["i:202"] = true }
			local v = Open(env)
			v.Show({ Ore(201, 5, 1000), Ore(202, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:201", "with no unmarked item left, the first marked row is selected")
		end)
	end)

	Test("NPC marks: after the selected item sells out, the next unmarked row is selected, not a marked one", function()
		WithNpcSell(function(env)
			env.npcBeats = { ["i:203"] = true }
			local v = Open(env)
			v.Show({ Ore(201, 5, 1000), Ore(202, 5, 1000), Ore(203, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:201", "the first unmarked item is selected")
			AssertTrue(v.Click(202), "the player clicks 202")
			AssertEq(v.SelectedKey(), "i:202", "202 is selected by the click")

			-- 202 sells out. The row at its position is now the marked 203: the selection moves to the unmarked 201 instead.
			v.Show({ Ore(201, 5, 1000), Ore(203, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:201", "the sold out selection moves to the unmarked row, not to the marked one")
		end)
	end)

	Test("NPC marks: a marked item selected by a click stays selected and stays postable (the warning arms, the second click posts)", function()
		WithNpcSell(function(env)
			env.npcBeats = { ["i:203"] = true }
			local v = Open(env)
			v.Show({ Ore(201, 5, 1000), Ore(203, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:201", "the unmarked item is selected first")

			AssertTrue(v.Click(203), "the player clicks the marked row")
			AssertEq(v.SelectedKey(), "i:203", "the click selects the marked item")
			v.Show({ Ore(201, 5, 1000), Ore(203, 5, 1000) })
			AssertEq(v.SelectedKey(), "i:203", "a refresh keeps the marked item the player picked")

			v.Publicar()
			AssertEq(#env.posts, 0, "the first click posts nothing")
			AssertEq(v.Label(), CONFIRMAR, "the NPC warning arms Confirmar on the marked item")
			AssertEq(#env.toasts, 1, "one warning toast")
			AssertEq(env.toasts[1].kind, "warn", "the warning is a warn toast")

			v.Publicar()
			AssertEq(#env.posts, 1, "the second click posts the marked item")
			AssertEq(v.Label(), PUBLICAR, "the posting disarms the button")
		end)
	end)

	Test("NPC marks: the pure rules keep the stable order and never invent a row", function()
		local function Item(name, marked)
			return { name = name, npcPaysMore = marked }
		end
		local A, B, C, D = Item("A", false), Item("B", true), Item("C", true), Item("D", false)

		AssertEq(PLAN.NpcMarked(nil), false, "no item is not marked")
		AssertEq(PLAN.NpcMarked(B), true, "a marked item is marked")

		local function Names(list)
			local out = {}
			for i = 1, #list do
				out[i] = list[i].name
			end
			return table.concat(out, ",")
		end
		AssertEq(Names(PLAN.MarkedLast({ B, A, C, D })), "A,D,B,C", "unmarked rows keep their order, marked rows move last in their order")
		AssertEq(Names(PLAN.MarkedLast({ A, B, C, D })), "A,D,B,C", "an already partitioned list keeps its order")
		AssertEq(Names(PLAN.MarkedLast({ B })), "B", "a single marked item")
		AssertEq(Names(PLAN.MarkedLast({})), "", "an empty list")
		AssertEq(Names(PLAN.MarkedLast(nil)), "", "no list")
		AssertEq(Names({ B, A, C, D }), "B,A,C,D", "the input list is not changed")
	end)

	Test("NPC marks: the tag text is an i18n key with both languages", function()
		local es = Agio.Strings.T("ah", "sell_npc_tag")
		AssertTrue(type(es) == "string" and es ~= "" and es ~= "sell_npc_tag", "the tag key resolves to a text")
	end)

	Test("NPC marks: the tag is the theme's bad pill, and a recycled row hides it", function()
		local painted = {}
		local realPaint = Agio.Theme.Paint
		Agio.Theme.Paint = function(frame, role, opts)
			if role == "badge.bad" and opts and opts.outline then
				painted[#painted + 1] = frame
			end
			return realPaint(frame, role, opts)
		end
		local ok, err = pcall(function()
			WithNpcSell(function(env)
				env.npcBeats = { ["i:203"] = true }
				local v = Open(env)
				v.Show({ Ore(203, 5, 1000) })
				local tagged = v.RowOf(203)
				AssertTrue(tagged ~= nil, "the marked row is drawn")
				local isPill = false
				for i = 1, #painted do
					if painted[i] == tagged._tagBox then
						isPill = true
					end
				end
				AssertTrue(isPill, "the tag is painted with the theme's outlined bad badge role")
				AssertTrue(tagged._tagBox:IsShown(), "the marked row shows its pill")

				-- The same pooled row now draws an unmarked item: the pill and its text are hidden.
				v.Show({ Ore(201, 5, 1000) })
				AssertEq(tagged._bagItem and tagged._bagItem.id, 201, "the pooled row shows the other item now")
				AssertTrue(not tagged._tagBox:IsShown(), "the recycled row hides its pill")
				AssertTrue(not tagged._tag:IsShown(), "and its tag text")
			end)
		end)
		Agio.Theme.Paint = realPaint
		AssertTrue(ok, tostring(err))
	end)

	Test("NPC marks: the pill is as wide as its text plus the padding at each side, and follows a text size change", function()
		local realMeasure = Agio.Theme.MeasureText
		local tagText = Agio.Strings.T("ah", "sell_npc_tag")
		local measured = 30
		Agio.Theme.MeasureText = function(fs, fallback)
			if fs and fs._text == tagText then
				return measured
			end
			return realMeasure(fs, fallback)
		end
		local ok, err = pcall(function()
			WithNpcSell(function(env)
				env.npcBeats = { ["i:203"] = true }
				local v = Open(env)
				v.Show({ Ore(203, 5, 1000) })
				local tagged = v.RowOf(203)
				AssertTrue(tagged ~= nil, "the marked row is drawn")
				AssertEq(tagged._tagBox._w, 30 + 2 * 6, "the pill is the measured text with 6 px on each side")

				-- A text size change re-lays the bag rows at once: the pill is measured again at the new size.
				measured = 50
				Agio.Theme.Text.RunLayouts()
				AssertEq(tagged._tagBox._w, 50 + 2 * 6, "after a text size change the pill follows the new text")
			end)
		end)
		Agio.Theme.MeasureText = realMeasure
		AssertTrue(ok, tostring(err))
	end)
end
