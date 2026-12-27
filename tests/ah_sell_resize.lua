-- Offline tests for the Sell view resizing (#140): the competition card and the bag list survive a vertical and
-- horizontal resize in both directions at once (no tab change needed), keep their usable minimum, and end in exactly the
-- same state as a view opened at that size. The frame stub resolves anchors and fires OnSizeChanged as the client does.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_resize.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme

	local BODY_PAD = 18
	local TITLE_BOTTOM = 33
	local BODY_BOTTOM = 39 + BODY_PAD
	local function BodySize(winW, winH)
		return winW - 2 * BODY_PAD, winH - TITLE_BOTTOM - BODY_BOTTOM
	end

	-- The real AHFrame widths for a window of winW: the columns of AHFrame.ComputeColumnWidths (default ratios).
	local MIN_COL1, MIN_COL2, MIN_COL3 = 190, 300, 210
	local COL_GAP = 14
	local DEFAULT_COL1_W, DEFAULT_COL3_W = 262, 280
	local ASIDE_INSET = 1
	local function Columns(winW)
		local w = winW - 2 * BODY_PAD
		local c1 = math.max(MIN_COL1, math.min(DEFAULT_COL1_W, w - COL_GAP - MIN_COL2 - DEFAULT_COL3_W))
		local c3 = math.max(MIN_COL3, math.min(DEFAULT_COL3_W, w - COL_GAP - MIN_COL2 - c1))
		return c1, c3 + ASIDE_INSET
	end

	-- A frame stub that keeps anchors, sizes, scripts, children and visibility, resolves point anchors into widths and
	-- heights, and fires OnSizeChanged when a resolved size changes (as the client does after an anchor or size change).
	local function NewClient()
		local created = {}
		local pending = {}
		local firing = false
		local meta = {}

		local function Resolve()
			local oldW, oldH = {}, {}
			for i = 1, #created do
				oldW[i], oldH[i] = created[i]._rw or 0, created[i]._rh or 0
			end
			for _ = 1, 12 do
				local changed = false
				for i = 1, #created do
					local f = created[i]
					local cl, cr, ct, cb
					for _, p in ipairs(f._points) do
						local rel = p.rel or f._parent
						if type(rel) ~= "table" then
							rel = nil
						end
						local function Num(v)
							return type(v) == "number" and v or 0
						end
						-- A callback left by an earlier test can create a frame on a widget of its own stub through the
						-- current CreateFrame; that foreign parent has no geometry here, so it counts as zero sized.
						local rl = Num(rel and rel._left)
						local rt = Num(rel and rel._top)
						local rw = Num(rel and rel._rw)
						local rh = Num(rel and rel._rh)
						local rp = p.relPoint or p.point
						local ax = rl
						if rp:find("RIGHT", 1, true) then
							ax = rl + rw
						elseif not rp:find("LEFT", 1, true) then
							ax = rl + rw / 2
						end
						ax = ax + p.x
						local ay = rt
						if rp:find("BOTTOM", 1, true) then
							ay = rt + rh
						elseif not rp:find("TOP", 1, true) then
							ay = rt + rh / 2
						end
						ay = ay - p.y
						local pt = p.point
						if pt:find("LEFT", 1, true) then cl = ax end
						if pt:find("RIGHT", 1, true) then cr = ax end
						if pt:find("TOP", 1, true) then ct = ay end
						if pt:find("BOTTOM", 1, true) then cb = ay end
					end
					local w = f._explicitW
					if not w then
						if cl and cr then w = cr - cl else w = f._rw or 0 end
					end
					local h = f._explicitH
					if not h then
						if ct and cb then h = cb - ct else h = f._rh or 0 end
					end
					local l = cl
					if not l and cr and w then l = cr - w end
					l = l or f._left or 0
					local t = ct
					if not t and cb and h then t = cb - h end
					t = t or f._top or 0
					if math.abs(l - (f._left or 0)) > 1e-6 or math.abs(t - (f._top or 0)) > 1e-6
						or math.abs(w - (f._rw or 0)) > 1e-6 or math.abs(h - (f._rh or 0)) > 1e-6 then
						changed = true
					end
					f._left, f._top, f._rw, f._rh = l, t, w, h
				end
				if not changed then break end
			end
			for i = 1, #created do
				local f = created[i]
				if math.abs(oldW[i] - (f._rw or 0)) > 1e-6 or math.abs(oldH[i] - (f._rh or 0)) > 1e-6 then
					if not f._pendingSize then
						f._pendingSize = true
						pending[#pending + 1] = f
					end
				end
			end
		end

		local function FlushEvents()
			if firing then return end
			firing = true
			local guard = 0
			while #pending > 0 do
				guard = guard + 1
				if guard > 400 then
					firing = false
					error("frame geometry did not settle (layout recursion)")
				end
				local list = pending
				pending = {}
				for i = 1, #list do list[i]._pendingSize = false end
				for i = 1, #list do
					local f = list[i]
					local fn = f._scripts.OnSizeChanged
					if fn then fn(f, f._rw, f._rh) end
				end
			end
			firing = false
		end

		local function Changed()
			Resolve()
			FlushEvents()
		end

		local function NewObj(kind, name, parent)
			local o = setmetatable({
				_kind = kind, _name = name, _parent = parent, _children = {}, _points = {}, _scripts = {},
				_shown = true, _enabled = true, _text = "", _fontSize = 12, _alpha = 1, _rw = 0, _rh = 0,
				_left = 0, _top = 0, _clips = false, _justifyH = "LEFT",
			}, meta)
			created[#created + 1] = o
			if parent and parent._children then parent._children[#parent._children + 1] = o end
			return o
		end

		local function SetPointMethod(self, point, rel, relPoint, x, y)
			if type(rel) == "number" then
				y, x, rel, relPoint = relPoint, rel, nil, point
			end
			local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
			for i = #self._points, 1, -1 do
				if self._points[i].point == point then table.remove(self._points, i) end
			end
			self._points[#self._points + 1] = entry
			Changed()
		end
		local function SetAllPointsMethod(self, rel)
			self._points = {}
			self._points[1] = { point = "TOPLEFT", rel = rel or self._parent, relPoint = "TOPLEFT", x = 0, y = 0 }
			self._points[2] = { point = "BOTTOMRIGHT", rel = rel or self._parent, relPoint = "BOTTOMRIGHT", x = 0, y = 0 }
			Changed()
		end
		local function SetWidthMethod(self, w)
			self._explicitW = w
			Changed()
		end
		local function SetHeightMethod(self, h)
			self._explicitH = h
			Changed()
		end
		local function SetSizeMethod(self, w, h)
			self._explicitW, self._explicitH = w, h
			Changed()
		end

		meta.__index = function(self, k)
			if k == "GetWidth" then return function(s) return s._rw or 0 end end
			if k == "GetHeight" then return function(s) return s._rh or 0 end end
			if k == "SetWidth" then return SetWidthMethod end
			if k == "SetHeight" then return SetHeightMethod end
			if k == "SetSize" then return SetSizeMethod end
			if k == "SetPoint" then return SetPointMethod end
			if k == "SetAllPoints" then return SetAllPointsMethod end
			if k == "ClearAllPoints" then
				return function(s)
					s._points = {}
					-- Do not fire an event until a new point is set: the client lays the frame out once its anchors are complete.
				end
			end
			if k == "GetPoint" then
				return function(s, i)
					local p = s._points[i or 1]
					if not p then return nil end
					return p.point, p.rel, p.relPoint, p.x, p.y
				end
			end
			if k == "GetNumPoints" then return function(s) return #s._points end end
			if k == "SetClipsChildren" then return function(s, v) s._clips = v == true end end
			if k == "GetParent" then return function(s) return s._parent end end
			if k == "SetScript" then return function(s, ev, fn) s._scripts[ev] = fn end end
			if k == "GetScript" then return function(s, ev) return s._scripts[ev] end end
			if k == "HookScript" then
				return function(s, ev, fn)
					local prev = s._scripts[ev]
					s._scripts[ev] = function(...)
						if prev then prev(...) end
						return fn(...)
					end
				end
			end
			if k == "Show" then
				return function(s)
					s._shown = true
					if s._scripts.OnShow then s._scripts.OnShow(s) end
				end
			end
			if k == "Hide" then
				return function(s)
					s._shown = false
					if s._scripts.OnHide then s._scripts.OnHide(s) end
				end
			end
			if k == "SetShown" then
				return function(s, v)
					local nxt = v == true
					if nxt and not s._shown and s._scripts.OnShow then s._scripts.OnShow(s) end
					if not nxt and s._shown and s._scripts.OnHide then s._scripts.OnHide(s) end
					s._shown = nxt
				end
			end
			if k == "IsShown" or k == "IsVisible" then return function(s) return s._shown == true end end
			if k == "SetText" then return function(s, t) s._text = tostring(t or "") end end
			if k == "GetText" then return function(s) return s._text end end
			if k == "GetStringWidth" then
				return function(s)
					local n = 0
					for _ in tostring(s._text or ""):gmatch("[^\128-\191]") do n = n + 1 end
					return n * (tonumber(s._fontSize) or 12) * 0.55
				end
			end
			if k == "GetStringHeight" then return function(s) return (tonumber(s._fontSize) or 12) + 2 end end
			if k == "SetFont" then
				return function(s, path, size, flags)
					s._fontPath, s._fontSize, s._fontFlags = path, tonumber(size) or s._fontSize, flags
				end
			end
			if k == "GetFont" then return function(s) return s._fontPath or "font", s._fontSize or 12, s._fontFlags or "" end end
			if k == "SetJustifyH" then return function(s, v) s._justifyH = v end end
			if k == "GetJustifyH" then return function(s) return s._justifyH end end
			if k == "SetAlpha" then return function(s, v) s._alpha = v end end
			if k == "GetAlpha" then return function(s) return s._alpha end end
			if k == "SetEnabled" then return function(s, v) s._enabled = v == true end end
			if k == "IsEnabled" then return function(s) return s._enabled ~= false end end
			if k == "SetTexture" then return function(s, t) s._texture = t end end
			if k == "GetTexture" then return function(s) return s._texture end end
			if k == "GetFrameLevel" then return function() return 1 end end
			if k == "GetEffectiveScale" then return function() return 1 end end
			if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
				return function(s) return NewObj(k == "CreateFontString" and "FontString" or "Texture", nil, s) end
			end
			if type(k) == "string" and k:match("^%u") then
				return function() end
			end
			return nil
		end

		return {
			created = created,
			NewObj = NewObj,
			Sync = function() Resolve(); FlushEvents() end,
			SetRoot = function(parent, w, h)
				parent:SetSize(w, h)
			end,
		}
	end

	local function LongItem(id, name, qty)
		return {
			key = "i:" .. id, id = id, name = name, maxStack = 20, bagQty = qty, quality = 2, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
		}
	end

	local function Offers(base)
		local out = {}
		for i = 1, 8 do
			local price = base + i * 1200
			out[i] = {
				id = 9000 + i, unitPrice = price, price = price * 20, qty = 20,
				owner = "Seller" .. i, ownerCount = i, isMine = false,
			}
		end
		return out
	end

	local function BuildView(opts)
		local client = NewClient()
		local saved = {
			createFrame = _G.CreateFrame,
			onFonts = Theme.OnFontsChanged,
			scan = Agio.AH.Post.ScanSellableBags,
			search = Agio.AH.Query.SearchItem,
			offers = Agio.AH.Query.GetSearchOffers,
			record = Agio.AH.Query.RecordSearchAnswer,
			vendor = Agio.PriceEngine.VendorVsAuction,
			lang = Agio.Config.Get("uiLanguage"),
			off = Agio.Config.Get("uiFontOffset"),
		}
		local fontSubs = {}
		Agio.Config.Set("uiLanguage", opts.lang or "es")
		Agio.Config.Set("uiFontOffset", opts.offset or 1)
		Theme.OnFontsChanged = function(fn)
			if type(fn) == "function" then fontSubs[#fontSubs + 1] = fn end
		end
		_G.CreateFrame = function(kind, name, parent)
			return client.NewObj(kind, name, parent)
		end
		Agio.AH.Post.ScanSellableBags = function() return opts.bags end
		Agio.AH.Query.SearchItem = function() return true end
		Agio.AH.Query.GetSearchOffers = function() return {}, false end
		Agio.AH.Query.RecordSearchAnswer = function() end
		Agio.PriceEngine.VendorVsAuction = function() return nil end
		Agio.Kit.ResetLabelMeasureForTests()

		local winW, winH = opts.winW or 1232, opts.winH or 680
		local bodyW, bodyH = BodySize(winW, winH)
		local parent = client.NewObj("Frame", "Body", nil)
		parent:SetSize(bodyW, bodyH)
		local ok, view = pcall(Agio.UI.SellView.Create, parent, client.NewObj("Frame", "Aside", nil), function() end)
		local defC1, side = Columns(winW)
		local curW, curH, curLeft = winW, winH, opts.leftW or defC1
		if ok then
			view:SetColumnWidths(curLeft, side)
			view:Show()
			view:SelectItemForTests(opts.bags[1])
			view.tourParts.quantity:SetValue(opts.qty or 10)
		end

		local function Cleanup()
			_G.CreateFrame = saved.createFrame
			Theme.OnFontsChanged = saved.onFonts
			Agio.AH.Post.ScanSellableBags = saved.scan
			Agio.AH.Query.SearchItem = saved.search
			Agio.AH.Query.GetSearchOffers = saved.offers
			Agio.AH.Query.RecordSearchAnswer = saved.record
			Agio.PriceEngine.VendorVsAuction = saved.vendor
			Agio.Kit.ResetLabelMeasureForTests()
			Agio.Config.Set("uiLanguage", saved.lang)
			Agio.Config.Set("uiFontOffset", saved.off)
		end

		-- Changes only the frame sizes given: a height-only resize does not touch the column layout (as the issue says).
		local function Resize(newW, newH, newLeftW)
			local nextW = newW or curW
			local nextH = newH or curH
			local nextLeft = newLeftW or curLeft
			local nw, nh = BodySize(nextW, nextH)
			parent:SetSize(nw, nh)
			if nextW ~= curW or nextLeft ~= curLeft then
				local _, nside = Columns(nextW)
				view:SetColumnWidths(nextLeft, nside)
			end
			curW, curH, curLeft = nextW, nextH, nextLeft
			client.Sync()
			return nw, nh
		end

		local function SetFontOffset(off)
			Agio.Config.Set("uiFontOffset", off)
			Theme.Text.ApplyAll()
			for i = 1, #fontSubs do fontSubs[i]() end
			client.Sync()
		end

		return ok, view, {
			Cleanup = Cleanup,
			Resize = Resize,
			SetFontOffset = SetFontOffset,
			Parent = parent,
			Client = client,
		}
	end

	local function ShownCompRows(view)
		local rows = {}
		local box = view.tourParts.compRows
		for i = 1, #box._children do
			local child = box._children[i]
			if child._shown and child._cells and child._cells[1] then
				local texts = {}
				for j = 1, #child._cells do texts[j] = child._cells[j]:GetText() end
				rows[#rows + 1] = texts
			end
		end
		return rows
	end

	local function ShownBagRows(view)
		local rows = {}
		local box = view.tourParts.bags
		for i = 1, #box._children do
			local child = box._children[i]
			if child._shown and child._bagItem and child._name then
				rows[#rows + 1] = {
					name = child._name:GetText(),
					price = child._price and child._price:GetText() or "",
					width = child:GetWidth(),
				}
			end
		end
		return rows
	end

	local function Snapshot(view)
		local parts = view.tourParts
		local compRows = ShownCompRows(view)
		local bagRows = ShownBagRows(view)
		return {
			cardH = parts.competition:GetHeight(),
			compW = parts.compRows:GetWidth(),
			compH = parts.compRows:GetHeight(),
			compRows = compRows,
			compRowCount = #compRows,
			bagRows = bagRows,
			bagRowCount = #bagRows,
			bagW = parts.bags:GetWidth(),
			bagH = parts.bags:GetHeight(),
			strip = parts.radar:IsShown(),
		}
	end

	local function Format(value)
		if type(value) == "table" then
			local bits = {}
			for k, v in pairs(value) do
				bits[#bits + 1] = tostring(k) .. "=" .. Format(v)
			end
			table.sort(bits)
			return "{" .. table.concat(bits, ",") .. "}"
		end
		return tostring(value)
	end

	local function AssertSnapEq(actual, expected, label)
		local function SameValue(a, b)
			if type(a) ~= type(b) then return false end
			if type(a) ~= "table" then return a == b end
			for k, v in pairs(a) do
				if not SameValue(v, b[k]) then return false end
			end
			for k in pairs(b) do
				if a[k] == nil then return false end
			end
			return true
		end
		if not SameValue(actual, expected) then
			error(label .. "\nexpected " .. Format(expected) .. "\n     got " .. Format(actual), 2)
		end
	end

	local function WithView(opts, fn)
		local ok, view, h = BuildView(opts)
		AssertTrue(ok, "SellView.Create succeeded: " .. tostring(view))
		local done, err = pcall(fn, view, h)
		h.Cleanup()
		AssertTrue(done, tostring(err))
	end

	local function FreshSnapshot(opts, winH, offset)
		local copy = {
			winW = opts.winW, winH = winH, offset = offset or opts.offset, lang = opts.lang,
			bags = opts.bags, qty = opts.qty, leftW = opts.leftW,
		}
		local ok, view, h = BuildView(copy)
		AssertTrue(ok, "fresh SellView.Create succeeded: " .. tostring(view))
		if offset and offset ~= (opts.offset or 1) then
			h.SetFontOffset(offset)
		end
		local snap = Snapshot(view)
		h.Cleanup()
		return snap
	end

	local BAGS = {
		LongItem(5101, "Adamantite Ore from the deep mountain veins", 20),
		LongItem(5102, "Netherweave Cloth of the Shattered Halls", 14),
		LongItem(5103, "Superior Healing Potion of the Defenders", 9),
		LongItem(5104, "Pattern: Mooncloth Bag of the Moon", 3),
		LongItem(5105, "Flask of the Titans with a very long name", 5),
	}
	for i = 1, #BAGS do BAGS[i].offers = Offers(95000 + i * 3000) end

	local function BaseOpts(extra)
		local o = { winW = 1232, winH = 680, bags = BAGS, qty = 10 }
		if extra then
			for k, v in pairs(extra) do o[k] = v end
		end
		return o
	end

	Test("Sell resize #140: a height-only resize down to the minimum and back matches a fresh layout at each size", function()
		WithView(BaseOpts(), function(view, h)
			local initial = Snapshot(view)
			AssertTrue(initial.strip, "the posting strip is shown")
			-- Down to the window's minimum (900 x 560), same width.
			h.Resize(1232, 560)
			local atMin = Snapshot(view)
			AssertSnapEq(atMin, FreshSnapshot(BaseOpts(), 560), "minimum height layout matches a fresh view")
			AssertTrue(atMin.compRowCount >= 2, "competition keeps at least 2 whole rows at the minimum height")
			AssertTrue(atMin.compH >= 2 * 30 - 0.5, "competition box keeps at least 2 rows at the minimum height")
			local parts = view.tourParts
			local center = parts.competition._parent
			local cardBottom = parts.competition._top + parts.competition:GetHeight()
			AssertTrue(cardBottom <= center._top + center:GetHeight() + 0.5,
				"the card fits inside the column at the minimum window height")
			-- And back to the opening height: exactly the opening layout.
			h.Resize(1232, 680)
			AssertSnapEq(Snapshot(view), initial, "enlarging back matches the opening layout")
		end)
	end)

	Test("Sell resize #140: narrow minimum window with the strip and wrapped Post fits and matches a fresh view", function()
		WithView(BaseOpts({ winW = 900, winH = 680 }), function(view, h)
			local p = view.tourParts
			local _, rel = p.publish:GetPoint(1)
			AssertEq(rel, p.quantity, "Publicar is wrapped to a second line at the narrow minimum width")
			local initial = Snapshot(view)
			AssertTrue(initial.strip, "the posting strip is shown")
			h.Resize(900, 560)
			local atMin = Snapshot(view)
			AssertSnapEq(atMin, FreshSnapshot(BaseOpts({ winW = 900 }), 560), "narrow minimum layout matches a fresh view")
			AssertTrue(atMin.compRowCount >= 2, "competition keeps at least 2 whole rows in the narrow minimum window")
			AssertTrue(atMin.compH >= 2 * 30 - 0.5, "competition box keeps at least 2 rows in the narrow minimum window")
			local center = p.competition._parent
			local cardBottom = p.competition._top + p.competition:GetHeight()
			AssertTrue(cardBottom <= center._top + center:GetHeight() + 0.5,
				"the card fits inside the column in the narrow minimum window")
			h.Resize(900, 680)
			AssertSnapEq(Snapshot(view), initial, "narrow enlarging back matches the opening layout")
		end)
	end)

	Test("Sell resize #140: the largest text size resizes the same way and matches a fresh view at that size", function()
		WithView(BaseOpts({ winW = 900, winH = 680, offset = 4 }), function(view, h)
			local initial = Snapshot(view)
			AssertTrue(initial.strip, "the posting strip is shown at the largest text size")
			h.Resize(900, 560)
			local atMin = Snapshot(view)
			AssertSnapEq(atMin, FreshSnapshot(BaseOpts({ winW = 900 }), 560, 4),
				"largest text size at the minimum height matches a fresh view")
			AssertTrue(atMin.compRowCount >= 2, "competition keeps at least 2 whole rows at the largest text size")
			local rowh = Theme.Num("rowh") or 30
			AssertTrue(atMin.compH >= 2 * rowh - 0.5,
				"competition box keeps at least 2 whole rows at the largest text size")
			local parts = view.tourParts
			local center = parts.competition._parent
			local cardBottom = parts.competition._top + parts.competition:GetHeight()
			AssertTrue(cardBottom <= center._top + center:GetHeight() + 0.5,
				"the card fits inside the column at the largest text size in the minimum window")
			h.Resize(900, 680)
			AssertSnapEq(Snapshot(view), initial, "largest text size enlarging back matches the opening layout")
		end)
	end)

	Test("Sell resize #140: a room smaller than the usable minimum never gives the competition box a negative height", function()
		WithView(BaseOpts({ winW = 900, winH = 680, offset = 4 }), function(view, h)
			local parts = view.tourParts
			local rowh = Theme.Num("rowh") or 30
			-- Below the window's own minimum, as a stress of the minimum guard.
			h.Resize(900, 330)
			local snap = Snapshot(view)
			AssertTrue(snap.compH > 0, "competition box keeps a positive height")
			AssertTrue(snap.compH >= 2 * rowh - 0.5, "competition box keeps at least two whole rows")
			local postBar = parts.quantity._parent
			AssertTrue(parts.competition._top >= postBar._top + postBar:GetHeight() - 0.5,
				"the competition card never moves over the posting box")
			h.Resize(900, 680)
			AssertSnapEq(Snapshot(view), FreshSnapshot(BaseOpts({ winW = 900 }), 680, 4),
				"returning from the tiny height matches a fresh view")
		end)
	end)

	Test("Sell resize #140: changing the text size (uiFontOffset) and resizing matches a view opened at that size", function()
		WithView(BaseOpts({ winW = 1232, winH = 680 }), function(view, h)
			h.SetFontOffset(4)
			local changed = Snapshot(view)
			AssertSnapEq(changed, FreshSnapshot(BaseOpts(), 680, 4),
				"after changing the text size the layout matches a fresh view at that size")
			h.Resize(1232, 560)
			local atMin = Snapshot(view)
			AssertSnapEq(atMin, FreshSnapshot(BaseOpts(), 560, 4),
				"after changing the text size, the minimum height matches a fresh view")
			h.Resize(1232, 680)
			AssertSnapEq(Snapshot(view), changed, "after changing the text size, enlarging back matches")
		end)
	end)

	Test("Sell resize #140: a width change redraws the bag and competition texts at once", function()
		WithView(BaseOpts({ winW = 1232, winH = 680 }), function(view, h)
			local before = Snapshot(view)
			-- Narrow left column only, same height: the bag names must be refitted and the competition re-laid out.
			h.Resize(1232, 680, 190)
			local narrow = Snapshot(view)
			AssertSnapEq(narrow, FreshSnapshot(BaseOpts({ leftW = 190 }), 680),
				"narrow width with the same height matches a fresh view")
			AssertTrue(narrow.bagW < before.bagW, "the bag box narrowed")
			-- Widen again: the names come back, exactly as at the opening width.
			h.Resize(1232, 680, 262)
			AssertSnapEq(Snapshot(view), before, "widening back matches the opening layout")
		end)
	end)
end
