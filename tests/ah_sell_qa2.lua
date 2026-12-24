-- Offline tests for the NPC-pays-more warning on the Sell tab's Publicar button (QA round 2, 2026-11-26).
-- The first click posts nothing: it shows the warning as a toast and arms the button ("Confirmar"). The second physical
-- click posts what was armed. Changing what was armed (selection, units, price, duration), hiding the view or closing the
-- Auction House disarms it. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_qa2.lua"))()(Test, AssertEq, AssertTrue)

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
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
			offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
		}
	end

	local function LastLog(env, evt)
		for i = #env.logs, 1, -1 do
			if env.logs[i].evt == evt then
				return env.logs[i]
			end
		end
		return nil
	end

	-- Builds the Sell view with the fake client. The first frame the view creates is its root: its OnHide hook is kept
	-- so a test can hide the view. The buttons keep their labels, the edit boxes are collected in creation order.
	local function Open(env)
		local v = { hooks = {}, buttons = {}, edits = {} }
		local capture = true
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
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
		-- The duration is a segment (2h, 8h, 24h): the default is 8h, so the test changes it with the 24h segment.
		v.durBtn = ButtonLabelled("24h")
		AssertTrue(v.postBtn ~= nil and v.durBtn ~= nil, "the Sell tab has the Publicar and duration buttons")

		v.Show = function(items)
			env.bags = items
			v.root:Refresh()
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
		-- The quantity box is the first edit box of the view (it opens on the item's default).
		v.QtyBox = function()
			return v.edits[1]
		end
		return v
	end

	-- Runs `fn(env)` with the bags, the posting, the toasts, the log and the vendor comparison faked. Everything is restored
	-- afterwards, also when a test fails.
	local function WithSell(fn)
		local saved = {
			scan = Agio.AH.Post.ScanSellableBags, find = Agio.AH.Post.FindSellableBag, post = Agio.AH.Post.PostFromBag,
			search = Agio.AH.Query.SearchItem, register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify,
			log = Agio.Log, vendor = Agio.PriceEngine.VendorVsAuction, clock = _G.GetTime,
			createFrame = _G.CreateFrame, createButton = Agio.Theme.Button.Create,
		}
		local env = {
			bags = {}, posts = {}, toasts = {}, logs = {}, handlers = {}, vendorWins = true,
			prevCreateButton = saved.createButton,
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
		Agio.AH.Query.SearchItem = function() return true end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		Agio.Kit.Notify = function(message, kind)
			env.toasts[#env.toasts + 1] = { message = message, kind = kind }
		end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.PriceEngine.VendorVsAuction = function()
			if not env.vendorWins then
				return nil
			end
			return { vendorTotal = 3000, netAuction = 2500, gain = 500, vendorWins = true }
		end
		_G.GetTime = function() return 100 end
		Agio.AH.Gate.SetStateForTests(nil, false)

		local ok, err = pcall(fn, env)

		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.FindSellableBag, Agio.AH.Post.PostFromBag = saved.scan, saved.find, saved.post
		Agio.AH.Query.SearchItem, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.search, saved.register, saved.notify
		Agio.Log, Agio.PriceEngine.VendorVsAuction, _G.GetTime = saved.log, saved.vendor, saved.clock
		_G.CreateFrame, Agio.Theme.Button.Create = saved.createFrame, saved.createButton
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end

	local PUBLICAR = Agio.Strings.T("ah", "sell_post")
	local CONFIRMAR = Agio.Strings.T("ah", "sell_post_confirm")

	Test("Sell NPC warning: the first click posts nothing, warns as a toast and arms Confirmar; the second click posts what was armed", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			AssertEq(v.SelectedKey(), "i:201", "the first row is selected")
			AssertEq(v.Label(), PUBLICAR, "not armed before the first click")

			v.Publicar()
			AssertEq(#env.posts, 0, "the first click posts nothing")
			AssertEq(v.Label(), CONFIRMAR, "the first click arms the button: its label becomes Confirmar")
			AssertEq(#env.toasts, 1, "the warning is one toast")
			AssertEq(env.toasts[1].kind, "warn", "the warning is a warn toast")
			AssertTrue(env.toasts[1].message ~= "", "the warning text is shown")
			local armed = LastLog(env, "post.npc_warn.armed")
			AssertTrue(armed ~= nil, "the arming is logged")
			AssertEq(armed.level, "info", "the arming is an info event")
			AssertEq(armed.data.key, "i:201", "the armed item key is logged")
			AssertEq(armed.data.qty, 37, "the armed units are logged")
			AssertTrue(armed.data.unit and armed.data.unit > 0, "the armed unit price is logged")
			AssertEq(armed.data.vendorTotal, 3000, "the NPC total is logged")
			AssertEq(armed.data.netAuction, 2500, "the net auction total is logged")

			v.Publicar()
			AssertEq(#env.posts, 1, "the second click posts")
			AssertEq(env.posts[1].qty, 37, "exactly the armed units")
			AssertEq(env.posts[1].unit, armed.data.unit, "exactly the armed unit price")
			AssertEq(env.posts[1].duration, 8, "exactly the armed duration")
			AssertEq(v.Label(), PUBLICAR, "the posting disarms the button")
			local disarmed = LastLog(env, "post.npc_warn.disarmed")
			AssertEq(disarmed.data.reason, "posting", "the disarm reason is the posting")
		end)
	end)

	Test("Sell NPC warning: when the auction nets more than the NPC, nothing is armed and the plain click posts at once", function()
		WithSell(function(env)
			env.vendorWins = false
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			v.Publicar()
			AssertEq(#env.posts, 1, "no NPC warning: one click posts")
			AssertEq(v.Label(), PUBLICAR, "nothing is armed")
			AssertEq(LastLog(env, "post.npc_warn.armed"), nil, "no arming is logged")
		end)
	end)

	Test("Sell NPC warning: changing the quantity disarms it; the next click is a first click again", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			v.Publicar()
			AssertEq(v.Label(), CONFIRMAR, "armed for 37 units")

			local box = v.QtyBox()
			AssertEq(box:GetText(), "37", "the quantity box holds the armed units")
			box:SetText("5")
			box:GetScript("OnTextChanged")(box, true)
			box:GetScript("OnEnterPressed")(box)
			AssertEq(v.Label(), PUBLICAR, "a changed quantity disarms the button")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "quantity", "the disarm reason is the quantity")
			AssertEq(#env.posts, 0, "the change posts nothing")

			v.Publicar()
			AssertEq(#env.posts, 0, "the click after the change is a first click: it arms again, posts nothing")
			AssertEq(v.Label(), CONFIRMAR, "armed again for the new quantity")
			v.Publicar()
			AssertEq(#env.posts, 1, "the second click posts the new quantity")
			AssertEq(env.posts[1].qty, 5, "5 units, as typed")
		end)
	end)

	Test("Sell NPC warning: changing the duration disarms it", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			v.Publicar()
			AssertEq(v.Label(), CONFIRMAR, "armed for 8 hours")
			v.durBtn:GetScript("OnClick")(v.durBtn)
			AssertEq(v.Label(), PUBLICAR, "the duration change disarms the button")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "duration", "the disarm reason is the duration")
			AssertEq(#env.posts, 0, "nothing is posted")
		end)
	end)

	Test("Sell NPC warning: a change of selection disarms it, and the armed item is never posted by a click on another one", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37), Ore(202, 12) })
			v.Publicar()
			AssertEq(v.Label(), CONFIRMAR, "armed for item 201")

			v.root:SelectItemForTests(Ore(202, 12))
			AssertEq(v.SelectedKey(), "i:202", "the other item is selected")
			AssertEq(v.Label(), PUBLICAR, "the selection change disarms the button")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "selection", "the disarm reason is the selection")

			v.Publicar()
			AssertEq(#env.posts, 0, "the click on item 202 is a first click: nothing is posted")
			AssertEq(LastLog(env, "post.npc_warn.armed").data.key, "i:202", "it arms for item 202")
		end)
	end)

	Test("Sell NPC warning: hiding the view disarms it", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			v.Publicar()
			AssertEq(v.Label(), CONFIRMAR, "armed")
			AssertTrue(v.hooks.OnHide ~= nil, "the view hooks its hide")
			v.hooks.OnHide()
			AssertEq(v.Label(), PUBLICAR, "the hidden view drops the armed warning")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "hidden", "the disarm reason is the hide")
			AssertEq(#env.posts, 0, "nothing is posted")
		end)
	end)

	Test("Sell NPC warning: closing the Auction House disarms it", function()
		WithSell(function(env)
			local v = Open(env)
			v.Show({ Ore(201, 37) })
			v.Publicar()
			AssertEq(v.Label(), CONFIRMAR, "armed")
			env.handlers["AUCTION_HOUSE_CLOSED"]()
			AssertEq(v.Label(), PUBLICAR, "the closed Auction House drops the armed warning")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "closed", "the disarm reason is the close")
			AssertEq(#env.posts, 0, "nothing is posted")
		end)
	end)

	Test("Sell NPC warning: the Confirmar label is a key with its own translations, not the Publicar text", function()
		local confirm = Agio.Strings.T("ah", "sell_post_confirm")
		AssertTrue(confirm ~= "sell_post_confirm", "the key is translated")
		AssertTrue(confirm ~= PUBLICAR, "the armed label differs from Publicar")
	end)
end
