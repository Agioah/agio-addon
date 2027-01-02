-- Offline tests for SellView's posting row layout (LayoutPostBar): single-line packing, compression order,
-- fixed Publicar/Confirmar width, re-layout triggers, and tour target integrity across window sizes, bag widths,
-- languages (es/en) and text sizes (uiFontOffset 1 and 4). Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_post_row.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Strings = Agio.Strings

	local function Text(key, ...)
		return Strings.T("ah", key, ...)
	end

	local PAD = 18
	local COL_GAP = 14
	local ASIDE_INSET = 1
	local MIN_COL1, MIN_COL2, MIN_COL3 = 190, 300, 210
	local DEFAULT_COL1_W, DEFAULT_COL3_W = 262, 280
	local RATIO_MAX = 0.45
	local POST_PAD_X = 15

	local function ComputeColumnWidths(totalW, col1Ratio)
		local w = math.max(MIN_COL1 + MIN_COL2 + MIN_COL3 + COL_GAP, totalW)
		local c1 = col1Ratio and math.floor(w * col1Ratio + 0.5) or DEFAULT_COL1_W
		local c3 = DEFAULT_COL3_W
		local maxC1 = w - COL_GAP - MIN_COL2 - c3
		c1 = math.max(MIN_COL1, math.min(c1, maxC1))
		local maxC3 = w - COL_GAP - MIN_COL2 - c1
		c3 = math.max(MIN_COL3, math.min(c3, maxC3))
		return c1, c3
	end

	local function RoomFor(winW, col1Ratio)
		local bodyW = winW - 2 * PAD
		local c1, c3 = ComputeColumnWidths(bodyW, col1Ratio)
		local centerW = bodyW - c1 - COL_GAP - (c3 + ASIDE_INSET)
		return c1, c3, centerW, centerW - 2 * POST_PAD_X
	end

	local function Utf8Len(s)
		local _, n = tostring(s or ""):gsub("[^\128-\191]", "")
		return n
	end

	local function BuildFakeSellView(winW, col1Ratio, fontOffset, lang)
		local origCreateFrame = _G.CreateFrame
		local origMeasure = Theme.MeasureText
		local origTextMeasure = Theme.Text.Measure
		local origLang = Agio.Config.Get("uiLanguage")
		local origOff = Agio.Config.Get("uiFontOffset")
		local origScan = Agio.AH.Post.ScanSellableBags
		local origGetFont = Theme.Fonts and Theme.Fonts.Get

		Agio.Config.Set("uiLanguage", lang)
		Agio.Config.Set("uiFontOffset", fontOffset)
		if Theme.Text.SetOffset then
			Theme.Text.SetOffset(fontOffset)
		end

		local c1, c3, centerW, _ = RoomFor(winW, col1Ratio)
		
		local frameWidths = {}
		local fontSubs = {}
		local origOnFontsChanged = Theme.OnFontsChanged
		Theme.OnFontsChanged = function(fn)
			fontSubs[#fontSubs + 1] = fn
			return origOnFontsChanged(fn)
		end

		local function MakeWidget(ftype, name, parent)
			local w = {
				_type = ftype,
				_name = name,
				_parent = parent,
				_children = {},
				_scripts = {},
				_points = {},
				_shown = true,
				_enabled = true,
				_w = 0,
				_h = 0,
				_text = "",
				_fontSize = 12 + fontOffset,
			}
			local mt = {
				__index = function(self, k)
					-- Only WoW widget methods (capitalised) exist: a private field (_icon, _labelHidden, ...) that was never set is nil.
					if type(k) ~= "string" or not k:match("^%u") then
						return nil
					end
					if k == "GetWidth" then
						return function(s) return frameWidths[s] or s._w end
					elseif k == "GetHeight" then
						return function(s) return s._h end
					elseif k == "SetWidth" then
						return function(s, v)
							local old = frameWidths[s] or s._w
							s._w = v or 0
							frameWidths[s] = nil
							if s._scripts.OnSizeChanged and math.abs(s._w - old) > 0.5 then
								s._scripts.OnSizeChanged(s, s._w, s._h)
							end
						end
					elseif k == "SetHeight" then
						return function(s, v) s._h = v or 0 end
					elseif k == "SetSize" then
						return function(s, a, b) s._w = a or 0; s._h = b or 0; frameWidths[s] = nil end
					elseif k == "SetPoint" then
						return function(s, p1, rel, p2, x, y)
							s._points[#s._points + 1] = { p1 = p1, rel = rel, p2 = p2, x = x or 0, y = y or 0 }
						end
					elseif k == "ClearAllPoints" then
						return function(s) s._points = {} end
					elseif k == "GetPoint" then
						return function(s, idx)
							local p = s._points[idx or 1]
							if not p then return nil end
							return p.p1, p.rel, p.p2, p.x, p.y
						end
					elseif k == "GetNumPoints" then
						return function(s) return #s._points end
					elseif k == "SetText" then
						return function(s, t) s._text = tostring(t or "") end
					elseif k == "GetText" then
						return function(s) return s._text end
					elseif k == "SetFont" then
						return function(s, _, sz) s._fontSize = tonumber(sz) or s._fontSize end
					elseif k == "GetFont" then
						return function(s) return "font", s._fontSize, "" end
					elseif k == "GetStringWidth" then
						return function(s)
							local sz = tonumber(s._fontSize) or (12 + fontOffset)
							return math.ceil(Utf8Len(s._text) * sz * 0.55)
						end
					elseif k == "Show" then
						return function(s)
							s._shown = true
							if s._scripts.OnShow then s._scripts.OnShow(s) end
						end
					elseif k == "Hide" then
						return function(s) s._shown = false end
					elseif k == "SetShown" then
						return function(s, v)
							local nextV = v == true
							s._shown = nextV
							if nextV and s._scripts.OnShow then s._scripts.OnShow(s) end
						end
					elseif k == "IsShown" or k == "IsVisible" then
						return function(s) return s._shown end
					elseif k == "Enable" then
						return function(s) s._enabled = true end
					elseif k == "Disable" then
						return function(s) s._enabled = false end
					elseif k == "SetEnabled" then
						return function(s, v) s._enabled = v == true end
					elseif k == "IsEnabled" then
						return function(s) return s._enabled end
					elseif k == "SetScript" or k == "HookScript" then
						return function(s, ev, fn)
							local prev = s._scripts[ev]
							if k == "HookScript" and prev then
								s._scripts[ev] = function(...) prev(...); return fn(...) end
							else
								s._scripts[ev] = fn
							end
						end
					elseif k == "GetScript" then
						return function(s, ev) return s._scripts[ev] end
					elseif k == "CreateTexture" then
						return function(s)
							local tex = MakeWidget("Texture", nil, s)
							s._children[#s._children + 1] = tex
							return tex
						end
					elseif k == "CreateFontString" then
						return function(s)
							local fs = MakeWidget("FontString", nil, s)
							s._children[#s._children + 1] = fs
							return fs
						end
					elseif k == "CreateMaskTexture" then
						return function(s)
							local mask = MakeWidget("MaskTexture", nil, s)
							return mask
						end
					elseif k == "GetFrameLevel" then
						return function() return 1 end
					elseif k == "GetParent" then
						return function(s) return s._parent end
					end
					return function() end
				end,
			}
			setmetatable(w, mt)
			if parent and parent._children then
				parent._children[#parent._children + 1] = w
			end
			return w
		end

		local function MeasureFS(fs, fallback)
			if fs and fs.GetStringWidth then
				return math.ceil(fs:GetStringWidth() or fallback or 0)
			end
			return fallback or 0
		end
		Theme.MeasureText = MeasureFS
		Theme.Text.Measure = MeasureFS
		_G.CreateFrame = MakeWidget
		-- Kit.LabelsWidth keeps one measuring font string: it is made again for this fake client, and dropped after.
		Agio.Kit.ResetLabelMeasureForTests()
		Agio.AH.Post.ScanSellableBags = function() return {} end

		local parent = MakeWidget("Frame", "SellPostRowParent", nil)
		frameWidths[parent] = bodyW
		local side = MakeWidget("Frame", "SellPostRowSide", parent)
		frameWidths[side] = c3

		local ok, view = pcall(Agio.UI.SellView.Create, parent, side, function() end)

		local postBar
		if ok and view and view.tourParts and view.tourParts.publish then
			postBar = view.tourParts.publish._parent
			frameWidths[postBar] = centerW
			view:SetColumnWidths(c1, c3 + ASIDE_INSET)
		end

		local function SetCenterWidth(newW)
			frameWidths[postBar] = newW
			if postBar._scripts.OnSizeChanged then
				postBar._scripts.OnSizeChanged(postBar, newW, postBar._h)
			end
		end

		local function FireFontsChanged()
			for i = 1, #fontSubs do
				fontSubs[i]()
			end
		end

		local function Cleanup()
			_G.CreateFrame = origCreateFrame
			Agio.Kit.ResetLabelMeasureForTests()
			Theme.MeasureText = origMeasure
			Theme.Text.Measure = origTextMeasure
			Theme.OnFontsChanged = origOnFontsChanged
			if Theme.Fonts then Theme.Fonts.Get = origGetFont end
			Agio.AH.Post.ScanSellableBags = origScan
			Agio.Config.Set("uiLanguage", origLang)
			Agio.Config.Set("uiFontOffset", origOff)
			if Theme.Text.SetOffset then Theme.Text.SetOffset(origOff) end
		end

		return ok, view, postBar, SetCenterWidth, FireFontsChanged, Cleanup
	end

	-- Helper: checks whether postBtn is anchored to durSeg (single line) or qtyBox (wrapped second line).
	local function PostRowState(view)
		local p = view.tourParts
		local _, rel, _, x = p.publish:GetPoint(1)
		local _, _, _, gap = p.max:GetPoint(1)
		local wraps = (rel == p.quantity)
		local total = p.quantity:GetWidth() + gap + p.max:GetWidth() + gap
			+ p.price:GetWidth() + gap + p.duration:GetWidth() + gap + p.publish:GetWidth()
		return {
			wraps = wraps,
			rel = rel,
			gap = gap,
			postX = x,
			qtyW = p.quantity:GetWidth(),
			maxW = p.max:GetWidth(),
			priceW = p.price:GetWidth(),
			durW = p.duration:GetWidth(),
			postW = p.publish:GetWidth(),
			iconHidden = p.publish._iconHidden == true,
			labelHidden = p.publish._labelHidden == true,
			total = total,
		}
	end

	-- The form of Publicar on one row: icon and text, text alone, the icon alone, or wrapped under quantity.
	local FORM_RANK = { ["icon+text"] = 1, text = 2, icon = 3, wrapped = 4 }
	local function FormOf(st)
		if st.wraps then
			return "wrapped"
		end
		if st.labelHidden then
			return "icon"
		end
		if st.iconHidden then
			return "text"
		end
		return "icon+text"
	end

	-- The widest column (from 700 px down) where Publicar is the icon alone, or nil when there is none.
	local function IconAloneWidth(view, setCenterW)
		for w = 700, 150, -1 do
			setCenterW(w)
			if FormOf(PostRowState(view)) == "icon" then
				return w
			end
		end
		return nil
	end

	Test("Sell post row: default window (1232) with default bags (262) stays on one line in es/en at offset 1 and 4", function()
		local _, _, _, room = RoomFor(1232, nil)
		AssertEq(room, 609, "default room is 609 px")
		for _, lang in ipairs({ "es", "en" }) do
			for _, off in ipairs({ 1, 4 }) do
				local ok, view, _, _, _, cleanup = BuildFakeSellView(1232, nil, off, lang)
				AssertTrue(ok, "SellView.Create succeeded (" .. lang .. " off=" .. off .. ")")
				local st = PostRowState(view)
				local p = view.tourParts
				AssertTrue(not st.wraps, "one line at 1232 bags=def (" .. lang .. " off=" .. off .. ", total=" .. st.total .. ", room=" .. room .. ")")
				AssertEq(st.rel, p.duration, "Publicar sits right after duration (" .. lang .. " off=" .. off .. ")")
				AssertTrue(st.total <= room, "row fits inside room (" .. st.total .. " <= " .. room .. ", " .. lang .. " off=" .. off .. ")")
				AssertTrue(st.gap >= 6 and st.gap <= 10, "gap stays between 6 and 10 px")
				AssertTrue(st.qtyW >= 32, "quantity keeps enough width for 3 digits")
				AssertTrue(st.priceW >= 124, "price keeps enough width for g/s/c digits")
				cleanup()
			end
		end
	end)

	-- A bag item for the posting tests: no competition offers, so selecting it makes no auction house request.
	local function Herb(key, id, qty)
		return { key = key, id = id, name = "Herb " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id }, offers = {} }
	end

	-- Puts the bag items in the view (the bags are read again), so that they can be selected.
	local function ShowBags(view, items)
		Agio.AH.Post.ScanSellableBags = function() return items end
		view:Refresh()
	end

	-- Builds the Sell view and runs body(view, setCenterW) with it. The client stubs are put back also when body fails.
	local function WithSellView(winW, col1Ratio, fontOffset, lang, body)
		local cleanup = nil
		local ok, err = pcall(function()
			local built, view, _, setCenterW, _, done = BuildFakeSellView(winW, col1Ratio, fontOffset, lang)
			cleanup = done
			AssertTrue(built, "SellView.Create succeeded (" .. lang .. " off=" .. fontOffset .. ")")
			body(view, setCenterW)
		end)
		if cleanup then
			cleanup()
		end
		if not ok then
			error(err, 0)
		end
	end

	Test("Sell post row: narrow columns (269, 271, 277 px) wrap only as last resort: the icon alone does not fit in them", function()
		-- The line with the icon alone (Publicar a 30 px square, the rest at its narrowest) needs this much room in these metrics:
		-- 420 px at offset 1, 454 px at offset 4. Every narrow column is below it, so each one wraps; the boundary is exact below.
		local ICON_ALONE_ROOM = { [1] = 420, [4] = 454 }
		local narrow = {
			{ name = "1120 bags=max", w = 1120, r = RATIO_MAX, room = 271 },
			{ name = "900 bags=def", w = 900, r = nil, room = 277 },
			{ name = "900 bags=max", w = 900, r = RATIO_MAX, room = 269 },
		}
		for _, c in ipairs(narrow) do
			local _, _, _, room = RoomFor(c.w, c.r)
			AssertEq(room, c.room, c.name .. " room")
			for _, lang in ipairs({ "es", "en" }) do
				for _, off in ipairs({ 1, 4 }) do
					local tag = c.name .. " " .. lang .. " off=" .. off
					WithSellView(c.w, c.r, off, lang, function(view)
						local st = PostRowState(view)
						AssertTrue(room < ICON_ALONE_ROOM[off], "the icon-alone line needs " .. ICON_ALONE_ROOM[off] .. " px, the column has " .. room .. " px (" .. tag .. ")")
						AssertEq(FormOf(st), "wrapped", "wrapped as the last resort (" .. tag .. ")")
						AssertEq(st.rel, view.tourParts.quantity, "wrapped Publicar anchors under quantity (" .. tag .. ")")
						AssertTrue(not st.iconHidden and not st.labelHidden, "wrapped Publicar restores its send icon and its label (" .. tag .. ")")
						AssertTrue(st.postW <= room, "wrapped Publicar stays inside the column (" .. st.postW .. " <= " .. room .. ", " .. tag .. ")")
					end)
				end
			end
		end

		-- The exact boundary at the default window: the icon alone takes the first column that holds its line, one px less wraps.
		for _, lang in ipairs({ "es", "en" }) do
			for _, off in ipairs({ 1, 4 }) do
				local tag = lang .. " off=" .. off
				WithSellView(1232, nil, off, lang, function(view, setCenterW)
					local fitW = ICON_ALONE_ROOM[off] + 2 * POST_PAD_X
					setCenterW(fitW)
					AssertEq(FormOf(PostRowState(view)), "icon", "the icon alone at exactly its room of " .. ICON_ALONE_ROOM[off] .. " px (" .. tag .. ")")
					setCenterW(fitW - 1)
					AssertEq(FormOf(PostRowState(view)), "wrapped", "one px less than the icon alone wraps (" .. tag .. ")")
				end)
			end
		end
	end)

	Test("Sell post row: lowering the column px by px, the forms come only as icon and text, text, icon, wrapped, and each one appears", function()
		for _, lang in ipairs({ "es", "en" }) do
			for _, off in ipairs({ 1, 4 }) do
				local tag = lang .. " off=" .. off
				WithSellView(1232, nil, off, lang, function(view, setCenterW)
					local firstW = {}
					local prevForm, prevW, prevRank = nil, nil, 0
					for w = 700, 150, -1 do
						setCenterW(w)
						local st = PostRowState(view)
						local form = FormOf(st)
						local rank = FORM_RANK[form]
						local room = w - 2 * POST_PAD_X
						AssertTrue(rank >= prevRank, "the forms only step down as the column narrows (" .. tag .. "): " .. tostring(prevForm) .. " at " .. tostring(prevW) .. " px, then " .. form .. " at " .. w .. " px")
						if form ~= "wrapped" then
							AssertTrue(st.total <= room, "the row fits the room before it wraps (" .. form .. " at " .. w .. " px: " .. st.total .. " <= " .. room .. ", " .. tag .. ")")
						end
						if form == "icon" then
							AssertEq(st.postW, 30, "the icon alone is exactly 30 px wide (" .. tag .. " at " .. w .. " px)")
						end
						firstW[form] = firstW[form] or w
						prevForm, prevW, prevRank = form, w, rank
					end
					for _, form in ipairs({ "icon+text", "text", "icon", "wrapped" }) do
						AssertTrue(firstW[form] ~= nil, form .. " appears in the sweep (" .. tag .. ")")
					end
				end)
			end
		end
	end)

	Test("Sell post row: armed in the icon alone, Publicar shows the check icon with the same width and anchor, and goes back", function()
		local savedVendor, savedNotify = Agio.PriceEngine.VendorVsAuction, Agio.Kit.Notify
		-- The NPC pays more for the posting: the first click arms Confirmar and posts nothing.
		Agio.PriceEngine.VendorVsAuction = function()
			return { vendorTotal = 3000, netAuction = 2500, gain = 500, vendorWins = true }
		end
		Agio.Kit.Notify = function() end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err = pcall(WithSellView, 1232, nil, 1, "es", function(view, setCenterW)
			local btn = view.tourParts.publish
			local herbA, herbB = Herb("i:301", 301, 20), Herb("i:302", 302, 20)
			ShowBags(view, { herbA, herbB })
			view:SelectItemForTests(herbA)
			view:PriceBoxForTests():SetCopper(10000)
			local w = IconAloneWidth(view, setCenterW)
			AssertTrue(w ~= nil, "the icon alone is reached in the sweep")
			setCenterW(w)
			local before = PostRowState(view)
			AssertEq(FormOf(before), "icon", "the icon alone before arming")
			AssertEq(btn._iconName, "send", "the send icon before arming")
			local p1Before, relBefore, _, xBefore = btn:GetPoint(1)

			btn._scripts.OnClick(btn)
			AssertEq(btn._label:GetText(), Text("sell_post_confirm"), "armed: the label reads Confirmar")
			AssertEq(btn._iconName, "check", "armed in the icon alone: the check icon")
			local after = PostRowState(view)
			AssertEq(FormOf(after), "icon", "armed stays the icon alone")
			AssertEq(after.postW, before.postW, "armed keeps the 30 px width")
			local p1After, relAfter, _, xAfter = btn:GetPoint(1)
			AssertTrue(p1After == p1Before and relAfter == relBefore and xAfter == xBefore, "armed keeps the anchor")

			-- Back: another selection disarms the warning, and the label and the send icon return.
			view:SelectItemForTests(herbB)
			AssertEq(btn._label:GetText(), Text("sell_post"), "disarmed: the label reads Publicar again")
			AssertEq(btn._iconName, "send", "disarmed: the send icon is back")
			AssertEq(PostRowState(view).postW, before.postW, "disarmed keeps the 30 px width")

			-- With the label shown the icon stays the send icon, armed or not.
			setCenterW(700)
			view:SelectItemForTests(herbA)
			view:PriceBoxForTests():SetCopper(10000)
			btn._scripts.OnClick(btn)
			AssertEq(btn._label:GetText(), Text("sell_post_confirm"), "armed with the label shown reads Confirmar")
			AssertEq(btn._iconName, "send", "armed with the label shown keeps the send icon")
		end)
		Agio.PriceEngine.VendorVsAuction, Agio.Kit.Notify = savedVendor, savedNotify
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell post row: with the label hidden the tooltip names the action, then the reason, and follows the state", function()
		local savedVendor, savedNotify = Agio.PriceEngine.VendorVsAuction, Agio.Kit.Notify
		local savedShow, savedHide = Theme.Tooltip.ShowLines, Theme.Tooltip.Hide
		local tip = nil
		Theme.Tooltip.ShowLines = function(_, lines) tip = lines end
		Theme.Tooltip.Hide = function() tip = nil end
		Agio.PriceEngine.VendorVsAuction = function()
			return { vendorTotal = 3000, netAuction = 2500, gain = 500, vendorWins = true }
		end
		Agio.Kit.Notify = function() end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err = pcall(WithSellView, 1232, nil, 1, "es", function(view, setCenterW)
			local btn = view.tourParts.publish
			btn.IsMouseOver = function() return true end
			local function Hover()
				tip = nil
				btn._scripts.OnEnter(btn)
				return tip
			end
			local PUBLICAR = Text("sell_post")
			local CONFIRMAR = Text("sell_post_confirm")
			local NO_PRICE = Text("sell_post_no_price")
			local herbA, herbB = Herb("i:301", 301, 20), Herb("i:302", 302, 20)
			ShowBags(view, { herbA, herbB })
			view:SelectItemForTests(herbA)
			view:PriceBoxForTests():SetCopper(10000)

			setCenterW(700)
			AssertEq(Hover(), nil, "label shown and enabled: no tooltip, as before")
			view:PriceBoxForTests():SetCopper(0)
			local lines = Hover()
			AssertEq(lines and #lines, 1, "label shown and disabled: only the reason, as before")
			AssertEq(lines and lines[1], NO_PRICE, "label shown and disabled: the reason")

			local w = IconAloneWidth(view, setCenterW)
			AssertTrue(w ~= nil, "the icon alone is reached in the sweep")
			setCenterW(w)
			lines = Hover()
			AssertEq(lines and #lines, 2, "icon alone and disabled: the action, then the reason")
			AssertEq(lines and lines[1], PUBLICAR, "icon alone: the action first")
			AssertEq(lines and lines[2], NO_PRICE, "icon alone: the reason after it")
			view:PriceBoxForTests():SetCopper(10000)
			lines = Hover()
			AssertEq(lines and #lines, 1, "icon alone and enabled: the action only")
			AssertEq(lines and lines[1], PUBLICAR, "icon alone and enabled: Publicar")

			-- Armed: the tooltip follows the state at once and names Confirmar.
			btn._scripts.OnClick(btn)
			AssertTrue(tip ~= nil and #tip == 1 and tip[1] == CONFIRMAR, "armed in the icon alone: the tooltip names Confirmar")

			-- The label comes back in a wider column: armed, it has no reason and shows no name, so the tooltip closes.
			setCenterW(700)
			AssertEq(tip, nil, "the tooltip closes when the label is shown again")
		end)
		Theme.Tooltip.ShowLines, Theme.Tooltip.Hide = savedShow, savedHide
		Agio.PriceEngine.VendorVsAuction, Agio.Kit.Notify = savedVendor, savedNotify
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell post row: compression order keeps prototype sizes when room allows and drops in order when tight", function()
		local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1232, nil, 1, "es")
		AssertTrue(ok, "SellView.Create succeeded")

		-- Plenty of room: full prototype look.
		setCenterW(700)
		local full = PostRowState(view)
		AssertTrue(not full.wraps, "full fits on one line")
		AssertEq(full.gap, 10, "full keeps 10 px gaps")
		AssertEq(full.qtyW, 84, "full keeps 84 px quantity")
		AssertEq(full.priceW, 184, "full keeps 184 px price")
		AssertTrue(not full.iconHidden, "full keeps send icon")

		-- Slightly short (10 px less than full): shrinks gaps first, keeps qty/price/icon.
		setCenterW(full.total - 10 + 2 * POST_PAD_X)
		local s1 = PostRowState(view)
		AssertTrue(not s1.wraps, "step 1 stays on one line")
		AssertTrue(s1.gap < 10 and s1.gap >= 6, "step 1 shrinks gaps")
		AssertEq(s1.qtyW, 84, "step 1 keeps qty")
		AssertEq(s1.priceW, 184, "step 1 keeps price")
		AssertTrue(not s1.iconHidden, "step 1 keeps icon")

		-- At default 639 px center (609 px room): fits on one line without wrapping.
		setCenterW(639)
		local def = PostRowState(view)
		AssertTrue(not def.wraps, "default 639 px center stays on one line")
		AssertTrue(def.total <= 609, "default row fits in 609 px room")

		cleanup()
	end)

	Test("Sell post row: Publicar keeps exact width and anchor when swapped to Confirmar", function()
		for _, centerW in ipairs({ 700, 639 }) do
			local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1232, nil, 1, "es")
			AssertTrue(ok, "SellView.Create succeeded")
			setCenterW(centerW)
			local btn = view.tourParts.publish
			local wBefore = btn:GetWidth()
			local p1Before, relBefore, _, xBefore = btn:GetPoint(1)
			btn._label:SetText(Strings.T("ah", "sell_post_confirm"))
			btn:Fit()
			local wAfter = btn:GetWidth()
			local p1After, relAfter, _, xAfter = btn:GetPoint(1)
			AssertEq(wAfter, wBefore, "width unchanged at centerW=" .. centerW)
			AssertEq(p1After, p1Before, "anchor point unchanged at centerW=" .. centerW)
			AssertEq(relAfter, relBefore, "anchor target unchanged at centerW=" .. centerW)
			AssertEq(xAfter, xBefore, "anchor x unchanged at centerW=" .. centerW)
			cleanup()
		end
	end)

	Test("Sell post row: re-runs on width change, font change, and OnShow, and tour step points to publish", function()
		local ok, view, postBar, setCenterW, fireFonts, cleanup = BuildFakeSellView(1232, nil, 1, "es")
		AssertTrue(ok, "SellView.Create succeeded")

		-- Resize from narrow (wrapped) to default (single line).
		setCenterW(300)
		AssertTrue(PostRowState(view).wraps, "wraps when resized narrow")
		setCenterW(639)
		AssertTrue(not PostRowState(view).wraps, "unwraps when resized back to default")

		-- OnShow re-runs layout even if the frame width changed while hidden.
		setCenterW(700)
		AssertEq(PostRowState(view).gap, 10, "wide layout restored")
		postBar:Hide()
		view:Hide()
		view:Show()
		AssertTrue(not PostRowState(view).wraps, "OnShow runs layout without error")

		-- Theme.OnFontsChanged re-runs layout.
		fireFonts()
		AssertTrue(not PostRowState(view).wraps, "font change keeps one line at 700 px")

		-- Guided tour post step resolves to the publish button.
		local Def = Agio.Tour and Agio.Tour.Get("ah", "sell")
		AssertTrue(Def ~= nil, "Sell tour is registered")
		local fakeWin = { _viewOf = function(k) return k == "sell" and view or nil end }
		local postStep = Def.steps[#Def.steps]
		local targets = postStep.at(fakeWin)
		AssertTrue(type(targets) == "table" and targets[1] == view.tourParts.publish, "tour post step lights up publish button")

		cleanup()
	end)

	Test("Sell post row: quantity min widens for 1,000 and 10,000 units and never drops below 4 digits", function()
		local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1232, nil, 1, "es")
		AssertTrue(ok, "SellView.Create succeeded")
		setCenterW(639)
		local p = view.tourParts

		-- 4-digit floor with no item selected.
		local w4 = p.quantity:GetWidth()
		AssertTrue(w4 >= Agio.Kit.LabelsWidth({ "9999" }, 32, 12, "body"), "at least 4 digits at default width")

		-- Selecting a 1,000-unit stack keeps at least 4 digits.
		view:SelectItemForTests({ key = "i:5001", itemKey = { itemID = 5001 }, id = 5001, name = "Herb", bagQty = 1000, isCommodity = true, maxStack = 20, offers = {} })
		local w1k = p.quantity:GetWidth()
		AssertTrue(w1k >= Agio.Kit.LabelsWidth({ "9999" }, 32, 12, "body"), "1,000 units keeps 4-digit width (" .. w1k .. ")")

		-- Selecting a 10,000-unit stack widens quantity for 5 digits without clipping.
		view:SelectItemForTests({ key = "i:5002", itemKey = { itemID = 5002 }, id = 5002, name = "Ore", bagQty = 10000, isCommodity = true, maxStack = 20, offers = {} })
		local w10k = p.quantity:GetWidth()
		local need5 = Agio.Kit.LabelsWidth({ "99999" }, 32, 12, "body")
		AssertTrue(w10k >= need5, "10,000 units widens for 5 digits (" .. w10k .. " >= " .. need5 .. ")")

		cleanup()
	end)
end
