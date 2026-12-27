-- Offline tests for the Auction House views' layout on resizes and text size changes (#140): the heading and columns of
-- Buy, the heading of Sniper, and the row names of My Auctions match a view opened at the new size or text size. Each test
-- changes only one dimension (width, height or text size). My Auctions never sends a request for it and a height change
-- that keeps the visible rows redraws nothing. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_view_resize.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Text = Theme.Text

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
			for _ = 1, 16 do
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
					local plain = tostring(s._text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
					local n = 0
					for _ in plain:gmatch("[^\128-\191]") do n = n + 1 end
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
			Sync = function() Changed() end,
		}
	end

	local function FindLeftColumn(root)
		for _, c in ipairs(root._children or {}) do
			if c._kind == "Frame" and c._points then
				local tl, bl = false, false
				for _, p in ipairs(c._points) do
					if p.rel == root and p.point == "TOPLEFT" then tl = true end
					if p.rel == root and p.point == "BOTTOMLEFT" then bl = true end
				end
				if tl and bl then
					return c
				end
			end
		end
		return nil
	end

	local function WithFonts(build)
		local saved = {
			create = _G.CreateFrame,
			onFonts = Theme.OnFontsChanged,
			off = Agio.Config.Get("uiFontOffset"),
			categories = Agio.AH.Query.GetCategories,
		}
		local fontSubs = {}
		Theme.OnFontsChanged = function(fn)
			if type(fn) == "function" then fontSubs[#fontSubs + 1] = fn end
		end
		Agio.AH.Query.GetCategories = function() return {} end
		local env = {
			fontSubs = fontSubs,
			setOffset = function(off)
				Agio.Config.Set("uiFontOffset", off)
				Text.ApplyAll()
				for i = 1, #fontSubs do fontSubs[i]() end
			end,
			cleanup = function()
				_G.CreateFrame = saved.create
				Theme.OnFontsChanged = saved.onFonts
				Agio.AH.Query.GetCategories = saved.categories
				Agio.Config.Set("uiFontOffset", saved.off)
			end,
		}
		return env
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

	local function Same(a, b)
		if type(a) ~= type(b) then return false end
		if type(a) ~= "table" then return a == b end
		for k, v in pairs(a) do
			if not Same(v, b[k]) then return false end
		end
		for k in pairs(b) do
			if a[k] == nil then return false end
		end
		return true
	end

	local function AssertSnapEq(actual, expected, label)
		if not Same(actual, expected) then
			error(label .. "\nexpected " .. Format(expected) .. "\n     got " .. Format(actual), 2)
		end
	end

	-- ---------------------------------------------------------------------------
	-- Buy view
	-- ---------------------------------------------------------------------------

	local function BuildBuy(opts)
		local fonts = WithFonts()
		Agio.Config.Set("uiFontOffset", opts.offset or 1)
		local client = NewClient()
		_G.CreateFrame = function(kind, name, parent) return client.NewObj(kind, name, parent) end
		Agio.Kit.ResetLabelMeasureForTests()
		local parent = client.NewObj("Frame", "Body", nil)
		parent:SetSize(opts.w or 900, opts.h or 600)
		local labels = {}
		local realCreateText = Theme.CreateText
		Theme.CreateText = function(p, role, size, layer)
			local fs = realCreateText(p, role, size, layer)
			labels[#labels + 1] = { fs = fs, role = role, parent = p }
			return fs
		end
		local ok, view = pcall(Agio.UI.BuyView.Create, parent, client.NewObj("Frame", "Aside", nil), function() end)
		Theme.CreateText = realCreateText
		AssertTrue(ok, "BuyView.Create succeeded: " .. tostring(view))
		view:SetColumnWidths(opts.leftW or 262, opts.sideW or 280)
		client.Sync()
		local title = nil
		for i = 1, #labels do
			local l = labels[i]
			if l.role == "h2" and l.parent._parent == view then
				title = l.fs
				break
			end
		end
		local left = FindLeftColumn(view)
		AssertTrue(left ~= nil, "the Buy left column is found")
		local page = title and title._parent or nil
		AssertTrue(page ~= nil, "the Buy page heading is found")
		local center = view.tourParts.offers._parent
		local function Snapshot()
			client.Sync()
			return {
				headH = page:GetHeight(),
				pageW = page:GetWidth(),
				leftTop = left._top - view._top,
				leftW = left:GetWidth(),
				leftH = left:GetHeight(),
				centerTop = center and (center._top - view._top) or 0,
				centerW = center and center:GetWidth() or 0,
				centerH = center and center:GetHeight() or 0,
				titleTop = title._top - page._top,
				titleText = title:GetText(),
				titleSize = title._fontSize,
			}
		end
		return view, client, parent, Snapshot, fonts
	end

	local function WithBuy(opts, fn)
		local env = nil
		local view, client, parent, Snapshot, fonts = BuildBuy(opts)
		env = { view = view, client = client, parent = parent, Snapshot = Snapshot, fonts = fonts }
		local done, err = pcall(fn, env)
		fonts.cleanup()
		Agio.Kit.ResetLabelMeasureForTests()
		if not done then error(err, 0) end
	end

	local function BuyFresh(opts)
		local view, client, parent, Snapshot, fonts = BuildBuy(opts)
		local snap = Snapshot()
		fonts.cleanup()
		Agio.Kit.ResetLabelMeasureForTests()
		return snap
	end

	Test("Buy view #140: a text size change re-places the heading and matches a fresh view", function()
		WithBuy({ w = 900, h = 600, offset = 1 }, function(env)
			local before = env.Snapshot()
			env.fonts.setOffset(4)
			local after = env.Snapshot()
			AssertTrue(after.titleSize > before.titleSize, "the text grew")
			AssertSnapEq(after, BuyFresh({ w = 900, h = 600, offset = 4 }),
				"the Buy heading and columns match a fresh view at the new text size")
			env.fonts.setOffset(1)
			AssertSnapEq(env.Snapshot(), before, "back at the old text size the layout matches the opening one")
		end)
	end)

	Test("Buy view #140: a width-only change matches a fresh view", function()
		WithBuy({ w = 900, h = 600, offset = 1 }, function(env)
			env.parent:SetSize(820, 600)
			env.client.Sync()
			AssertSnapEq(env.Snapshot(), BuyFresh({ w = 820, h = 600, offset = 1 }),
				"the Buy heading and columns match a fresh view at the new width")
		end)
	end)

	Test("Buy view #140: a height-only change matches a fresh view", function()
		WithBuy({ w = 900, h = 600, offset = 1 }, function(env)
			env.parent:SetSize(900, 520)
			env.client.Sync()
			AssertSnapEq(env.Snapshot(), BuyFresh({ w = 900, h = 520, offset = 1 }),
				"the Buy heading and columns match a fresh view at the new height")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Sniper view
	-- ---------------------------------------------------------------------------

	local function BuildSniper(opts)
		local fonts = WithFonts()
		Agio.Config.Set("uiFontOffset", opts.offset or 1)
		local Engine = Agio.MODULES.SniperEngine
		local saved = {
			groups = Engine.GetGroups,
			notice = Engine.GetDataNotice,
			progress = Engine.GetProgress,
			state = Engine.GetState,
			active = Engine.IsActive,
		}
		Engine.GetGroups = function() return opts.groups or {} end
		Engine.GetDataNotice = function() return nil end
		Engine.GetProgress = function() return 0, 0 end
		Engine.GetState = function() return "IDLE", "Stopped" end
		Engine.IsActive = function() return false end
		local client = NewClient()
		_G.CreateFrame = function(kind, name, parent) return client.NewObj(kind, name, parent) end
		Agio.Kit.ResetLabelMeasureForTests()
		local parent = client.NewObj("Frame", "Body", nil)
		parent:SetSize(opts.w or 1000, opts.h or 640)
		local labels = {}
		local realCreateText = Theme.CreateText
		Theme.CreateText = function(p, role, size, layer)
			local fs = realCreateText(p, role, size, layer)
			labels[#labels + 1] = { fs = fs, role = role, size = size, parent = p }
			return fs
		end
		local ok, view = pcall(Agio.UI.SniperView.Create, parent, client.NewObj("Frame", "Aside", nil), function() end)
		Theme.CreateText = realCreateText
		AssertTrue(ok, "SniperView.Create succeeded: " .. tostring(view))
		local title, sub = nil, nil
		for i = 1, #labels do
			local l = labels[i]
			if l.parent == view and l.role == "h2" then title = l.fs end
			if l.parent == view and l.role == "body" and l.size == "dim" then sub = l.fs end
		end
		AssertTrue(title ~= nil and sub ~= nil, "the Sniper heading is found")
		view:SetColumnWidths(opts.leftW or 262, opts.sideW or 280)
		view:Refresh()
		client.Sync()
		local left = FindLeftColumn(view)
		AssertTrue(left ~= nil, "the Sniper left column is found")
		local center = nil
		for _, c in ipairs(view._children or {}) do
			if c._kind == "Frame" and c._points then
				for _, p in ipairs(c._points) do
					if p.rel == left and p.point == "TOPLEFT" then
						center = c
					end
				end
			end
		end
		AssertTrue(center ~= nil, "the Sniper centre column is found")
		local function Snapshot()
			client.Sync()
			return {
				leftTop = left._top - view._top,
				leftW = left:GetWidth(),
				leftH = left:GetHeight(),
				centerTop = center._top - view._top,
				centerW = center:GetWidth(),
				centerH = center:GetHeight(),
				titleTop = title._top - view._top,
				subTop = sub._top - view._top,
				titleSize = title._fontSize,
				subSize = sub._fontSize,
				subText = sub:GetText(),
			}
		end
		local function Cleanup()
			fonts.cleanup()
			Agio.Kit.ResetLabelMeasureForTests()
			Engine.GetGroups, Engine.GetDataNotice = saved.groups, saved.notice
			Engine.GetProgress, Engine.GetState, Engine.IsActive = saved.progress, saved.state, saved.active
		end
		return view, client, parent, Snapshot, fonts, Cleanup
	end

	local function WithSniper(opts, fn)
		local view, client, parent, Snapshot, fonts, Cleanup = BuildSniper(opts)
		local done, err = pcall(fn, { view = view, client = client, parent = parent, Snapshot = Snapshot, fonts = fonts })
		Cleanup()
		if not done then error(err, 0) end
	end

	local function SniperFresh(opts)
		local view, client, parent, Snapshot, fonts, Cleanup = BuildSniper(opts)
		local snap = Snapshot()
		Cleanup()
		return snap
	end

	Test("Sniper view #140: a text size change re-places the heading and matches a fresh view", function()
		WithSniper({ w = 1000, h = 640, offset = 1 }, function(env)
			local before = env.Snapshot()
			env.fonts.setOffset(4)
			local after = env.Snapshot()
			AssertTrue(after.titleSize > before.titleSize, "the text grew")
			AssertSnapEq(after, SniperFresh({ w = 1000, h = 640, offset = 4 }),
				"the Sniper heading and columns match a fresh view at the new text size")
			env.fonts.setOffset(1)
			AssertSnapEq(env.Snapshot(), before, "back at the old text size the layout matches the opening one")
		end)
	end)

	Test("Sniper view #140: a width-only change matches a fresh view", function()
		WithSniper({ w = 1000, h = 640, offset = 1 }, function(env)
			env.view:SetColumnWidths(240, 260)
			env.client.Sync()
			AssertSnapEq(env.Snapshot(), SniperFresh({ w = 1000, h = 640, offset = 1, leftW = 240, sideW = 260 }),
				"the Sniper heading and columns match a fresh view at the new column width")
		end)
	end)

	Test("Sniper view #140: a height-only change matches a fresh view", function()
		WithSniper({ w = 1000, h = 640, offset = 1 }, function(env)
			env.parent:SetSize(1000, 560)
			env.client.Sync()
			AssertSnapEq(env.Snapshot(), SniperFresh({ w = 1000, h = 560, offset = 1 }),
				"the Sniper heading and columns match a fresh view at the new height")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- My Auctions view
	-- ---------------------------------------------------------------------------

	local LONG_NAME = "Adamantite Ore from the deep mountain veins of Nagrand and the Shattered Halls"
	local ROWS = {}
	for i = 1, 6 do
		ROWS[i] = {
			id = 100 + i, name = LONG_NAME .. " #" .. i, itemId = 2000 + i, qty = i, unitPrice = 1000 * i,
			quality = 2, timeLeft = "8h", saleStatus = 0,
		}
	end

	local function BuildAuctions(opts)
		local fonts = WithFonts()
		Agio.Config.Set("uiFontOffset", opts.offset or 1)
		local Query = Agio.AH.Query
		local saved = {
			owned = Query.GetOwnedList,
			query = Query.QueryOwned,
			search = Query.SearchItem,
			cancel = Agio.AH.Post.Cancel,
		}
		local requests, renders = 0, 0
		Query.GetOwnedList = function()
			renders = renders + 1
			return opts.rows or ROWS
		end
		Query.QueryOwned = function() requests = requests + 1 end
		Query.SearchItem = function() requests = requests + 1 return false end
		Agio.AH.Post.Cancel = function() end
		local client = NewClient()
		_G.CreateFrame = function(kind, name, parent) return client.NewObj(kind, name, parent) end
		Agio.Kit.ResetLabelMeasureForTests()
		local parent = client.NewObj("Frame", "Body", nil)
		parent:SetSize(opts.w or 960, opts.h or 640)
		local prevRegister = Agio.Events.RegisterWoWEvent
		Agio.Events.RegisterWoWEvent = function() end
		local ok, view = pcall(Agio.UI.AuctionsView.Create, parent)
		Agio.Events.RegisterWoWEvent = prevRegister
		AssertTrue(ok, "AuctionsView.Create succeeded: " .. tostring(view))
		view:Show()
		view:Refresh()
		client.Sync()
		view:Refresh()
		client.Sync()
		requests, renders = 0, 0
		local function Rows()
			local listBox = Agio.UI.AuctionsView.GetTourParts().list
			local box = listBox and listBox[2] or nil
			local out = {}
			if not box then return out end
			for _, c in ipairs(box._children or {}) do
				if c._auc and c:IsShown() then
					local cancelLeft = c._cancel and c._cancel._left or 0
					local nameRight = c._name and (c._name._left + (c._name._rw or 0)) or 0
					out[#out + 1] = {
						id = c._auc.id,
						name = c._name and c._name:GetText() or "",
						nameW = c._name and (c._name._rw or 0) or 0,
						nameRight = nameRight,
						cancelLeft = cancelLeft,
					}
				end
			end
			table.sort(out, function(a, b) return a.id < b.id end)
			return out
		end
		local function Snapshot()
			client.Sync()
			return { rows = Rows() }
		end
		local function Cleanup()
			fonts.cleanup()
			Agio.Kit.ResetLabelMeasureForTests()
			Query.GetOwnedList, Query.QueryOwned, Query.SearchItem = saved.owned, saved.query, saved.search
			Agio.AH.Post.Cancel = saved.cancel
		end
		return view, client, parent, Snapshot, fonts, Cleanup,
			function() return requests end, function() return renders end
	end

	local function WithAuctions(opts, fn)
		local view, client, parent, Snapshot, fonts, Cleanup, Requests, Renders = BuildAuctions(opts)
		local done, err = pcall(fn, {
			view = view, client = client, parent = parent, Snapshot = Snapshot, fonts = fonts,
			Requests = Requests, Renders = Renders,
		})
		Cleanup()
		if not done then error(err, 0) end
	end

	local function AuctionsFresh(opts)
		local view, client, parent, Snapshot, fonts, Cleanup = BuildAuctions(opts)
		local snap = Snapshot()
		Cleanup()
		return snap
	end

	Test("Auctions view #140: a width-only change cuts the row names again and matches a fresh view, with no request", function()
		WithAuctions({ w = 960, h = 640, offset = 1 }, function(env)
			local before = env.Snapshot()
			env.parent:SetSize(760, 640)
			env.client.Sync()
			local after = env.Snapshot()
			AssertSnapEq(after, AuctionsFresh({ w = 760, h = 640, offset = 1 }),
				"the row names and columns match a fresh view at the new width")
			local lb = Agio.UI.AuctionsView.GetTourParts().list[2]
			AssertTrue(after.rows[1].name ~= before.rows[1].name,
				"the longer row names were cut again for the narrower column: " .. before.rows[1].name .. " | " .. after.rows[1].name
				.. " w=" .. tostring(before.rows[1].nameW) .. "->" .. tostring(after.rows[1].nameW)
				.. " lb=" .. tostring(lb:GetWidth()))
			for i = 1, #after.rows do
				AssertTrue(after.rows[i].nameRight <= after.rows[i].cancelLeft + 0.5,
					"row " .. i .. " name does not run into Cancelar")
			end
			AssertEq(env.Requests(), 0, "resizing sends no server request")
			AssertEq(env.Renders(), 1, "the width change redraws the rows once")
		end)
	end)

	Test("Auctions view #140: a height-only change with the same rows redraws nothing and matches a fresh view", function()
		WithAuctions({ w = 960, h = 640, offset = 1 }, function(env)
			local listBox = Agio.UI.AuctionsView.GetTourParts().list[2]
			local beforeVis = math.floor(((listBox:GetHeight() or 300) - 2) / 26)
			local delta = nil
			for d = 1, 8 do
				local nextVis = math.floor(((listBox:GetHeight() - d - 2) / 26))
				if nextVis == beforeVis then
					delta = d
					break
				end
			end
			AssertTrue(delta ~= nil, "a small height change that keeps the visible rows is found")
			env.parent:SetSize(960, 640 - delta)
			env.client.Sync()
			AssertEq(env.Renders(), 0, "a height change that keeps the visible rows redraws nothing")
			AssertEq(env.Requests(), 0, "a height change sends no server request")
			AssertSnapEq(env.Snapshot(), AuctionsFresh({ w = 960, h = 640 - delta, offset = 1 }),
				"the row names and columns match a fresh view at the new height")
		end)
	end)

	Test("Auctions view #140: a text size change cuts the row names again and matches a fresh view, with no request", function()
		WithAuctions({ w = 960, h = 640, offset = 1 }, function(env)
			-- Pick a height whose visible row count stays the same when the heading grows: only the text change can
			-- redraw the names there.
			local listBox = Agio.UI.AuctionsView.GetTourParts().list[2]
			local shift = (18 - ((listBox:GetHeight() - 2) % 26)) % 26
			env.parent:SetSize(960, 640 + shift)
			env.client.Sync()
			local before = env.Snapshot()
			local rendersBefore = env.Renders()
			env.fonts.setOffset(4)
			local after = env.Snapshot()
			AssertSnapEq(after, AuctionsFresh({ w = 960, h = 640 + shift, offset = 4 }),
				"the row names and columns match a fresh view at the new text size")
			AssertTrue(after.rows[1].name ~= before.rows[1].name, "the row names were cut again for the larger text")
			AssertEq(env.Requests(), 0, "a text size change sends no server request")
			AssertEq(env.Renders() - rendersBefore, 1, "the text size change redraws the rows once")
		end)
	end)
end
