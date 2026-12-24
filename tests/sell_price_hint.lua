-- Offline tests of the Sell view's price hints (#245): the advice and its one tooltip text (AdviceText, ShowAdvice, the tooltip
-- that follows the price while it is open), the "Usar" control that shows only when the box holds something else, the player's
-- price line in the competition list (the advice on the whole row, its wheel, no click, its slide through Agio.Motion, its final
-- place), and the dots on the bag icons and the quantities. Loaded by tests/run.lua:
--   assert(loadfile("../tests/sell_price_hint.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Hint = Agio.UI.SellPriceHint

	-- A fake frame of the client: the widget methods the hints call are stored or ignored, as the client would hold them.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "CreateAnimationGroup" then
					return function() return NewWidget("AnimationGroup") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetStringWidth" then return function() return 20 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(s) return s._shown end end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then return function(s) s._shown = false end end
				if k == "SetShown" then return function(s, v) s._shown = (v and true) or false end end
				if k == "SetText" then return function(s, v) s._text = tostring(v or "") end end
				if k == "GetText" then return function(s) return s._text end end
				if k == "SetScript" then return function(s, ev, fn) s._scripts[ev] = fn end end
				if k == "GetScript" then return function(s, ev) return s._scripts[ev] end end
				if k == "HookScript" then
					return function(s, ev, fn)
						local prev = s._scripts[ev]
						s._scripts[ev] = prev and function(...) prev(...) fn(...) end or fn
					end
				end
				if k == "SetPoint" or k == "ClearAllPoints" or k == "SetSize" or k == "SetHeight" or k == "SetWidth" then
					return function() end
				end
				return function() end
			end,
		})
	end

	-- Runs fn with the Motion module on (or off), and the fake client's frame driver as the progress ticker.
	local function WithMotion(on, fn)
		local savedDb = Agio.db
		Agio.db = { uiAnimationsEnabled = on }
		local ok, err = pcall(fn)
		Agio.db = savedDb
		if not ok then
			error(err, 0)
		end
	end

	-- Runs a test with the fake client's frames: every frame the hints create is a NewWidget.
	local function Scoped(fn)
		return function()
			local saved = _G.CreateFrame
			_G.CreateFrame = function(kind) return NewWidget(kind) end
			local ok, err = pcall(fn)
			_G.CreateFrame = saved
			if not ok then
				error(err, 0)
			end
		end
	end
	local function TestHint(name, fn)
		Test(name, Scoped(fn))
	end

	-- The tooltip's lines are compared with the texts the addon registers, so the tests hold in both languages.
	local function Money(copper)
		return Agio.Money.FormatCompact(copper)
	end
	local function T(key, ...)
		return Agio.Strings.T("ah", key, ...)
	end

	TestHint("Sell price hints: the advice is one tooltip text: the title, the recommended price with its share, the reason, and the typed price when it differs", function()
		local title, lines = Hint.AdviceText({ kind = "price", price = 9900, market = 10000, cause = "nobody" }, 5000)
		AssertEq(title, T("sell_rec_label"), "the title is the advice")
		AssertEq(lines[1], string.format(T("sell_rec_price_line"), Money(9900), 99), "the recommended price with its share of the market")
		AssertEq(lines[2], T("sell_rec_why_nobody"), "the reason is the second line, as a sentence")
		AssertEq(lines[3], string.format(T("sell_rec_yours_line"), Money(5000), 50), "the typed price with its share, since it differs")
		AssertEq(#lines, 3, "nothing else")
	end)

	TestHint("Sell price hints: the typed price line is left out when the box holds the recommended price", function()
		local _, lines = Hint.AdviceText({ kind = "price", price = 9900, market = 10000, cause = "nobody" }, 9900)
		AssertEq(#lines, 2, "the recommended price and the reason only")
		AssertEq(lines[2], T("sell_rec_why_nobody"), "the reason is still there")
	end)

	TestHint("Sell price hints: each cause of a recommended price has its own full sentence as the reason", function()
		local causes = {
			{ cause = "nobody", key = "sell_rec_why_nobody" },
			{ cause = "same", key = "sell_rec_why_same" },
			{ cause = "under_market", key = "sell_rec_why_under" },
			{ cause = "all_dearer", key = "sell_rec_why_dearer" },
		}
		for i = 1, #causes do
			local _, lines = Hint.AdviceText({ kind = "price", price = 9900, market = 10000, cause = causes[i].cause }, 9900)
			AssertEq(lines[2], T(causes[i].key), "the reason of " .. causes[i].cause)
		end
		local _, wall = Hint.AdviceText({ kind = "price", price = 9900, market = 10000, cause = "wall", wallQty = 12 }, 9900)
		AssertEq(wall[2], string.format(T("sell_rec_why_wall"), 12), "the wall reason names the units of the lot")
		AssertTrue(not wall[2]:find("%%", 1, true), "no escape is left in the sentence")
		AssertTrue(not T("sell_rec_why_dearer"):find("%%", 1, true), "the all-dearer sentence has its single percent")
	end)

	TestHint("Sell price hints: a wait is titled by its advice and has no recommended price line; its typed price shows when the box holds one", function()
		local title, lines = Hint.AdviceText({ kind = "wait", reference = 8000, cause = "cheapest", market = 10000 }, 8000)
		AssertEq(title, T("sell_rec_wait"), "the advice to wait is the title")
		AssertEq(lines[1], string.format(T("sell_rec_why_cheapest"), 80), "the reason names the cheapest share")
		AssertEq(lines[2], string.format(T("sell_rec_yours_line"), Money(8000), 80), "the typed price with its share")
		title, lines = Hint.AdviceText({ kind = "wait", cause = "vendor", market = 10000 }, 0)
		AssertEq(title, T("sell_rec_vendor"), "the vendor advice is the title")
		AssertEq(#lines, 1, "no typed price, so only the reason")
		AssertEq(lines[1], T("sell_rec_why_vendor"), "the vendor reason is a sentence")
	end)

	TestHint("Sell price hints: no market price says there is no recommendation and why, in a tooltip with the typed price", function()
		local title, lines = Hint.AdviceText({ kind = "none", market = 0 }, 5000)
		AssertEq(title, T("sell_rec_none"), "the title says there is no recommendation")
		AssertEq(lines[1], T("sell_rec_none_why"), "the reason is that there is no market price")
		AssertEq(lines[2], string.format(T("sell_rec_yours_plain"), Money(5000)), "the typed price, with no share of a market that is not known")
		title, lines = Hint.AdviceText({ kind = "none", market = 0 }, 0)
		AssertEq(#lines, 1, "an empty box adds no typed line")
	end)

	TestHint("Sell price hints: Usar shows only when the box holds another price than the recommended one, and no text is beside it", function()
		local price = { kind = "price", price = 9900, market = 10000, cause = "nobody" }
		AssertEq(Hint.UseShown(price, 9900), false, "the box holds the recommended price: no Usar")
		AssertEq(Hint.UseShown(price, 5000), true, "the box holds something else: Usar shows")
		AssertEq(Hint.UseShown({ kind = "wait", reference = 8000 }, 8000), false, "a wait has no price to put back")
		AssertEq(Hint.UseShown({ kind = "none", market = 0 }, 5000), false, "no recommendation, no Usar")
		local btn = Hint.CreateUseButton(NewWidget("Frame"), function() end)
		AssertEq(btn._shown, false, "the control starts hidden")
		AssertEq(btn:GetText(), T("sell_rec_use"), "its only text is Usar")
	end)

	TestHint("Sell price hints: Usar runs its handler on click", function()
		local used = 0
		local btn = Hint.CreateUseButton(NewWidget("Frame"), function() used = used + 1 end)
		btn._scripts.OnClick(btn)
		AssertEq(used, 1, "the click runs onUse once")
	end)

	-- A fake GameTooltip that keeps the calls of the last tooltip, as the client would hold them.
	local function WithTooltip(fn)
		local saved = _G.GameTooltip
		local tip = { calls = {}, shown = false, lines = {} }
		function tip:SetOwner(owner, anchor) self.owner = owner; self.anchor = anchor; self.lines = {} end
		function tip:SetText(text) self.lines = { text }; end
		function tip:AddLine(text) self.lines[#self.lines + 1] = text end
		function tip:Show() self.shown = true end
		function tip:Hide() self.shown = false end
		_G.GameTooltip = tip
		local ok, err = pcall(fn, tip)
		_G.GameTooltip = saved
		if not ok then
			error(err, 0)
		end
	end

	TestHint("Sell price hints: the advice tooltip is the title and its lines; a disabled reason comes first", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			Agio.Theme.Tooltip.ShowLines(owner, { "A", "B" })
			AssertEq(tip.shown, true, "the tooltip is shown")
			AssertEq(tip.lines[1], "A", "the header is the first line")
			AssertEq(tip.lines[2], "B", "the body follows")
			Hint.ShowAdvice(owner, { kind = "wait", reference = 8000, cause = "cheapest", market = 10000 }, 0, T("sell_post_busy"))
			AssertEq(tip.lines[1], T("sell_post_busy"), "the disabled reason is the first line")
			AssertEq(tip.lines[2], T("sell_rec_wait"), "then the advice title")
			Hint.ShowAdvice(owner, { kind = "wait", reference = 8000, cause = "cheapest", market = 10000 }, 0, nil)
			AssertEq(tip.lines[1], T("sell_rec_wait"), "an enabled button shows the advice title first")
		end)
	end)

	TestHint("Sell price hints: an open advice tooltip follows the price while it is typed, and closes when the pointer leaves", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			local unit = 5000
			owner.IsMouseOver = function() return true end
			Hint.BindAdvice(owner, function()
				return { rec = { kind = "price", price = 9900, market = 10000, cause = "nobody" }, unit = unit }
			end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.shown, true, "the pointer on the button shows the advice")
			AssertEq(tip.lines[#tip.lines], string.format(T("sell_rec_yours_line"), Money(5000), 50), "the typed price is in it")
			unit = 9900
			Hint.RefreshAdvice()
			AssertEq(tip.shown, true, "still open after the price changed")
			AssertEq(tip.lines[#tip.lines], T("sell_rec_why_nobody"), "the typed line is gone: the box holds the recommended price")
			owner.IsMouseOver = function() return false end
			Hint.RefreshAdvice()
			AssertEq(tip.shown, false, "the pointer left: the open tooltip closes instead of keeping an old text")
		end)
	end)

	TestHint("Sell price hints: an open advice tooltip closes when its state has no advice any more, and never shows another frame's text", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			local other = NewWidget("Frame")
			local live = true
			owner.IsMouseOver = function() return true end
			Hint.BindAdvice(owner, function() if live then return { rec = { kind = "none", market = 0 }, unit = 0 } end return nil end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.shown, true, "the advice of the owner is shown")
			live = false
			Hint.RefreshAdvice()
			AssertEq(tip.shown, false, "no advice any more: closed")
			Hint.BindAdvice(other, function() return nil end)
			other._scripts.OnLeave(other)
			AssertEq(tip.shown, false, "a frame that holds no tooltip leaves the tooltip alone")
		end)
	end)

	TestHint("Sell price hints: Publicar's tooltip keeps its advice while the button is disabled, with the reason first; Confirmar has the advice and no reason", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			owner.IsMouseOver = function() return true end
			local blocked = T("sell_post_client_wait")
			local armed = false
			Hint.BindAdvice(owner, function()
				return {
					rec = { kind = "wait", cause = "vendor", market = 10000 },
					unit = 0,
					disabled = (not armed) and blocked or nil,
				}
			end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.lines[1], blocked, "disabled: the reason is the first line")
			AssertEq(tip.lines[2], T("sell_rec_vendor"), "and the advice follows")
			armed = true
			Hint.RefreshAdvice()
			AssertEq(tip.lines[1], T("sell_rec_vendor"), "Confirmar: no reason, the advice is the title")
			AssertEq(tip.lines[2], T("sell_rec_why_vendor"), "and its reason follows")
		end)
	end)

	TestHint("Sell price line: the whole row takes the pointer and shows the advice; its wheel goes to the list and it takes no click", function()
		WithTooltip(function(tip)
			local box = NewWidget("Frame")
			local listWheel = 0
			box._scripts.OnMouseWheel = function(_, delta) listWheel = listWheel + delta end
			local state = { rec = { kind = "price", price = 9900, market = 10000, cause = "nobody" }, unit = 9900 }
			local line = Hint.CreateHereLine(box, 30, function() return state end)
			AssertEq(line._scripts.OnClick, nil, "no click handler: a click on the line does nothing")
			line._scripts.OnEnter(line)
			AssertEq(tip.shown, true, "the pointer on the row shows the advice")
			AssertEq(tip.lines[1], T("sell_rec_label"), "the advice title")
			line._scripts.OnMouseWheel(line, 1)
			AssertEq(listWheel, 1, "the wheel on the line scrolls the list it sits in")
			line._scripts.OnLeave(line)
			AssertEq(tip.shown, false, "leaving the row hides it")
		end)
	end)

	TestHint("Sell price hints: the opening price is the recommendation, or the cheapest offer when it is better to wait", function()
		AssertEq(Hint.OpeningPrice({ kind = "price", price = 9900 }), 9900, "a price opens the box")
		AssertEq(Hint.OpeningPrice({ kind = "wait", reference = 8000 }), 8000, "a wait opens on the cheapest offer")
		AssertEq(Hint.OpeningPrice({ kind = "wait", reference = nil }), nil, "a vendor wait with no offer keeps the fallback")
		AssertEq(Hint.OpeningPrice({ kind = "none" }), nil, "no recommendation keeps the fallback")
	end)

	TestHint("Sell price line: it is drawn in its slot, hides from its click and a click never moves it", function()
		local box = NewWidget("Frame")
		local line = Hint.CreateHereLine(box, 30)
		AssertEq(line._scripts.OnClick, nil, "the line has no click handler")
		AssertEq(line._tag._text, Agio.Strings.T("ah", "sell_here_tag"), "the tag reads Tu precio")
		WithMotion(true, function()
			Hint.PlaceHereLine(line, box, 60, -6, false)
			AssertEq(line._top, 60, "placed at its slot")
			line:Show()
			Hint.PlaceHereLine(line, box, 30, -6, true)
			AssertEq(line._top, 30, "the new place is recorded")
			AssertEq(Agio.Motion.IsProgressing(line), true, "a row click slides the line to its new place")
			Agio.Motion.TickForTests(1)
			AssertEq(Agio.Motion.IsProgressing(line), false, "the slide ends in the final place")
		end)
	end)

	TestHint("Sell price line: with the animations off the line lands at once, and a move without a click does not slide", function()
		local box = NewWidget("Frame")
		local line = Hint.CreateHereLine(box, 30)
		WithMotion(false, function()
			Hint.PlaceHereLine(line, box, 60, -6, false)
			line:Show()
			Hint.PlaceHereLine(line, box, 30, -6, true)
			AssertEq(Agio.Motion.IsProgressing(line), false, "no slide with the animations off")
			AssertEq(line._top, 30, "the line is at its place at once")
		end)
		WithMotion(true, function()
			local other = Hint.CreateHereLine(box, 30)
			Hint.PlaceHereLine(other, box, 60, -6, false)
			other:Show()
			Hint.PlaceHereLine(other, box, 90, -6, false)
			AssertEq(Agio.Motion.IsProgressing(other), false, "a move that is not a row click does not slide")
		end)
	end)

	TestHint("Sell price dots: the icon dot is full when a price is due and a ring when it is better to wait; none without a recommendation", function()
		local row = { _icoBox = NewWidget("Frame") }
		Hint.PaintIconDot(row, { kind = "price", price = 9900 })
		AssertEq(row._recDot._shown, true, "a full dot when it is a good time to sell")
		Hint.PaintIconDot(row, { kind = "wait", reference = 8000 })
		AssertEq(row._recDot._shown, true, "a ring when it is better to wait")
		Hint.PaintIconDot(row, { kind = "none" })
		AssertEq(row._recDot._shown, false, "no dot without a known price")
		Hint.PaintIconDot(row, nil)
		AssertEq(row._recDot._shown, false, "no dot without a recommendation at all")
	end)

	TestHint("Sell price dots: the quantity dot shows on the wall lot only, and hides on the others", function()
		local row = { _view = NewWidget("Frame") }
		local cell = NewWidget("FontString")
		Hint.PaintWallDot(row, cell, "RIGHT", true)
		AssertEq(row._wallDot._shown, true, "the wall lot shows its dot")
		Hint.PaintWallDot(row, cell, "RIGHT", false)
		AssertEq(row._wallDot._shown, false, "another lot hides it")
		Hint.PaintWallDot(row, nil, "RIGHT", true)
		AssertEq(row._wallDot._shown, false, "no cell, no dot")
	end)

	TestHint("Sell price hints: the recommendation needs a known market price and the offers; the vendor pays more means a wait", function()
		local PE = Agio.PriceEngine
		local savedRef, savedVendor = PE.GetReference, PE.VendorVsAuction
		local item = { key = "i:901", id = 901, itemKey = { itemID = 901 }, maxStack = 20, bagQty = 1, isCommodity = true }
		local ok, err = pcall(function()
			PE.GetReference = function() return 10000, 0, "typical" end
			PE.VendorVsAuction = function() return nil end
			AssertEq(Hint.Recommend(item, nil).kind, "none", "offers not known: no recommendation")
			AssertEq(Hint.Recommend(item, {}).kind, "price", "known and empty: a price (nobody else sells it)")
			PE.GetReference = function() return 9000, 0, "lowest" end
			AssertEq(Hint.Recommend(item, {}).kind, "none", "a lowest standing in for the market is never a market price")
			PE.GetReference = function() return 10000, 0, "typical" end
			PE.VendorVsAuction = function() return { vendorWins = true } end
			AssertEq(Hint.Recommend(item, {}).cause, "vendor", "a vendor that pays more means sell to the vendor")
		end)
		PE.GetReference, PE.VendorVsAuction = savedRef, savedVendor
		AssertTrue(ok, tostring(err))
	end)
end
