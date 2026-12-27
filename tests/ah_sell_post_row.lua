-- Offline tests for SellView's posting row layout (LayoutPostBar): single-line packing, compression order,
-- fixed Publicar/Confirmar width, re-layout triggers, and tour target integrity across window sizes, bag widths,
-- languages (es/en) and text sizes (uiFontOffset 1 and 4). Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_post_row.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Strings = Agio.Strings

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
		local bodyW = winW - 2 * PAD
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
			total = total,
		}
	end

	Test("Sell post row: default window (1120) with default bags (262) stays on one line in es/en at offset 1 and 4", function()
		local _, _, _, room = RoomFor(1120, nil)
		AssertEq(room, 497, "default room is 497 px")
		for _, lang in ipairs({ "es", "en" }) do
			for _, off in ipairs({ 1, 4 }) do
				local ok, view, _, _, _, cleanup = BuildFakeSellView(1120, nil, off, lang)
				AssertTrue(ok, "SellView.Create succeeded (" .. lang .. " off=" .. off .. ")")
				local st = PostRowState(view)
				local p = view.tourParts
				AssertTrue(not st.wraps, "one line at 1120 bags=def (" .. lang .. " off=" .. off .. ", total=" .. st.total .. ", room=" .. room .. ")")
				AssertEq(st.rel, p.duration, "Publicar sits right after duration (" .. lang .. " off=" .. off .. ")")
				AssertTrue(st.total <= room, "row fits inside room (" .. st.total .. " <= " .. room .. ", " .. lang .. " off=" .. off .. ")")
				AssertTrue(st.gap >= 6 and st.gap <= 10, "gap stays between 6 and 10 px")
				AssertTrue(st.qtyW >= 32, "quantity keeps enough width for 3 digits")
				AssertTrue(st.priceW >= 124, "price keeps enough width for g/s/c digits")
				cleanup()
			end
		end
	end)

	Test("Sell post row: narrow columns (269, 271, 277 px) wrap only as last resort", function()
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
					local ok, view, _, _, _, cleanup = BuildFakeSellView(c.w, c.r, off, lang)
					AssertTrue(ok, "SellView.Create succeeded (" .. c.name .. " " .. lang .. " off=" .. off .. ")")
					local st = PostRowState(view)
					AssertTrue(st.wraps, "wraps as last resort in " .. c.name .. " (" .. lang .. " off=" .. off .. ")")
					AssertEq(st.rel, view.tourParts.quantity, "wrapped Publicar anchors under quantity")
					AssertTrue(not st.iconHidden, "wrapped Publicar restores its send icon (" .. c.name .. " " .. lang .. " off=" .. off .. ")")
					AssertTrue(st.postW <= room, "wrapped Publicar stays inside the column (" .. st.postW .. " <= " .. room .. ")")
					cleanup()
				end
			end
		end
	end)

	Test("Sell post row: compression order keeps prototype sizes when room allows and drops in order when tight", function()
		local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1120, nil, 1, "es")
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

		-- At default 527 px center (497 px room): fits on one line without wrapping.
		setCenterW(527)
		local def = PostRowState(view)
		AssertTrue(not def.wraps, "default 527 px center stays on one line")
		AssertTrue(def.total <= 497, "default row fits in 497 px room")

		cleanup()
	end)

	Test("Sell post row: Publicar keeps exact width and anchor when swapped to Confirmar", function()
		for _, centerW in ipairs({ 700, 527 }) do
			local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1120, nil, 1, "es")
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
		local ok, view, postBar, setCenterW, fireFonts, cleanup = BuildFakeSellView(1120, nil, 1, "es")
		AssertTrue(ok, "SellView.Create succeeded")

		-- Resize from narrow (wrapped) to default (single line).
		setCenterW(300)
		AssertTrue(PostRowState(view).wraps, "wraps when resized narrow")
		setCenterW(527)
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
		local ok, view, _, setCenterW, _, cleanup = BuildFakeSellView(1120, nil, 1, "es")
		AssertTrue(ok, "SellView.Create succeeded")
		setCenterW(527)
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
