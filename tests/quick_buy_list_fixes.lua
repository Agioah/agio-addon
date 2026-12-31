-- Offline tests for the buy lists window fixes (#141): the minimise and strip chevrons point to and away from the Auction
-- House, dragging the house places the lists again (other side, MakeRoom, saved position) and a strip restored minimised
-- behaves like one minimised with the button. The frame stub is faithful to the client where this matters: OnUpdate and
-- OnMouseUp reach only shown frames, resize bounds clamp a shown frame to their minimum, clips are tracked and window
-- levels follow Raise. Loaded by tests/run.lua after the buy list layout tests:
--   assert(loadfile("../tests/quick_buy_list_fixes.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Quick = Agio.UI.QuickBuyList

	local CHAR_W = 7
	local M = {}
	local Meta = {}
	local function Noop() end
	Meta.__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") then
			return Noop
		end
		return nil
	end

	local function Scale()
		return 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
	end

	local function NewObj(kind, parent)
		return setmetatable({
			_kind = kind, _parent = parent, _points = {}, _scripts = {}, _hooks = {},
			_shown = true, _enabled = true, _text = "", _fontSize = 12, _level = 1,
			_strata = "MEDIUM", _clips = false, _faithfulStub = true,
		}, Meta)
	end

	M.SetPoint = function(self, point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, rel, relPoint, x
		end
		local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		for i = #self._points, 1, -1 do
			if self._points[i].point == point then table.remove(self._points, i) end
		end
		self._points[#self._points + 1] = entry
	end
	M.ClearAllPoints = function(self) self._points = {} end
	M.SetAllPoints = function(self, rel)
		M.SetPoint(self, "TOPLEFT", rel)
		M.SetPoint(self, "BOTTOMRIGHT", rel)
	end
	M.GetPoint = function(self, index)
		local p = self._points[index or 1]
		if p then
			return p.point, p.rel, p.relPoint, p.x, p.y
		end
		return nil
	end
	M.GetNumPoints = function(self) return #self._points end
	M.SetSize = function(self, w, h) self._w, self._h = w, h end
	M.SetWidth = function(self, w) self._w = w end
	M.SetHeight = function(self, h) self._h = h end
	M.GetWidth = function(self)
		if self._w then
			return self._w
		end
		local left, right
		for i = 1, #self._points do
			local p = self._points[i]
			if p.point:find("LEFT", 1, true) then
				left = p
			elseif p.point:find("RIGHT", 1, true) then
				right = p
			end
		end
		if left and right and left.rel and left.rel.GetWidth then
			return (left.rel:GetWidth() + right.x) - left.x
		end
		return 0
	end
	M.GetHeight = function(self) return self._h or 0 end
	M.GetLeft = function(self) return self._l end
	M.GetRight = function(self) return self._r end
	M.GetTop = function(self) return self._t end
	M.GetBottom = function(self) return self._b end
	M.GetEffectiveScale = function() return 1 end
	M.SetFrameStrata = function(self, s) self._strata = s end
	M.GetFrameStrata = function(self) return self._strata end
	M.SetToplevel = Noop
	M.SetClampedToScreen = function(self, on) self._clampedToScreen = on == true end
	M.SetMovable = Noop
	M.SetResizable = Noop
	M.SetHitRectInsets = Noop
	M.RegisterForDrag = Noop
	M.SetFrameLevel = function(self, level) self._level = tonumber(level) or 0 end
	M.GetFrameLevel = function(self) return self._level or 1 end
	M.Raise = function(self)
		self._level = (self._level or 1) + 1
		self._raised = (self._raised or 0) + 1
	end
	M.SetClipsChildren = function(self, on) self._clips = on == true end
	M.SetResizeBounds = function(self, minW, minH, maxW, maxH)
		self._bounds = { minW, minH, maxW, maxH }
		if self._shown and (self._w or 0) < minW then
			self._w = minW
			self._clamped = (self._clamped or 0) + 1
		end
	end
	M.SetMinResize = function(self, minW, minH)
		self._bounds = { minW, minH, self._bounds and self._bounds[3] or 9999, self._bounds and self._bounds[4] or 9999 }
	end
	M.SetMaxResize = function(self, maxW, maxH)
		self._bounds = { self._bounds and self._bounds[1] or 0, self._bounds and self._bounds[2] or 0, maxW, maxH }
	end
	local function RunHooks(self, name, ...)
		local script = self._scripts[name]
		if script then
			script(self, ...)
		end
		for _, fn in ipairs(self._hooks[name] or {}) do
			fn(self, ...)
		end
	end
	M.Show = function(self)
		local was = self._shown
		self._shown = true
		if not was then
			RunHooks(self, "OnShow")
		end
	end
	M.Hide = function(self)
		local was = self._shown
		self._shown = false
		if was then
			RunHooks(self, "OnHide")
		end
	end
	M.SetShown = function(self, on)
		if on and true or false then
			M.Show(self)
		else
			M.Hide(self)
		end
	end
	M.IsShown = function(self) return self._shown == true end
	M.IsVisible = function(self)
		local f = self
		while f do
			if f._shown == false then return false end
			f = f._parent
		end
		return true
	end
	M.SetScript = function(self, name, fn) self._scripts[name] = fn end
	M.GetScript = function(self, name) return self._scripts[name] end
	M.HookScript = function(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	M.SetText = function(self, text) self._text = tostring(text or "") end
	M.GetText = function(self) return self._text end
	M.SetFont = function(self, path, size, flags)
		self._fontPath, self._fontSize, self._fontFlags = path, tonumber(size) or self._fontSize, flags
	end
	M.GetFont = function(self) return self._fontPath or "font", self._fontSize or 12, self._fontFlags or "" end
	M.GetStringWidth = function(self) return #self._text * CHAR_W * Scale() end
	M.GetStringHeight = function(self) return (self._fontSize or 12) + 2 end
	M.SetJustifyH = Noop
	M.SetJustifyV = Noop
	M.SetWordWrap = Noop
	M.SetTextColor = Noop
	M.SetVertexColor = Noop
	M.SetAlpha = Noop
	M.GetAlpha = function() return 1 end
	M.SetTexture = function(self, texture) self._texture = texture end
	M.GetTexture = function(self) return self._texture end
	M.SetTexCoord = Noop
	M.SetBlendMode = Noop
	M.EnableMouse = Noop
	M.RegisterForClicks = Noop
	M.SetFocus = Noop
	M.ClearFocus = Noop
	M.HasFocus = function() return false end
	M.SetCursorPosition = Noop
	M.HighlightText = Noop
	M.SetColorTexture = Noop
	M.CreateFontString = function(self) return NewObj("FontString", self) end
	M.CreateTexture = function(self) return NewObj("Texture", self) end
	M.CreateMaskTexture = M.CreateTexture

	local function Fire(obj, name, ...)
		if (name == "OnUpdate" or name == "OnMouseUp") and not obj:IsVisible() then
			return
		end
		RunHooks(obj, name, ...)
	end

	local ITEMS = {
		[2592] = { name = "Wool Cloth", quality = 2, icon = 134400, lowest = 800, market = 1000 },
		[14047] = { name = "Linen Cloth", quality = 1, icon = 134401, lowest = 500, market = 800 },
	}
	local timers = {}
	local cursorX, cursorY = 0, 0
	local notices = {}
	local logs = {}

	local function RunTimers()
		for _ = 1, 20 do
			if #timers == 0 then return end
			local pending = timers
			timers = {}
			for i = 1, #pending do pending[i]() end
		end
	end

	local function NewAh(screenW)
		local up = NewObj("Frame", "UIParent", nil)
		up._w, up._h = screenW or 1920, 1080
		local ah = NewObj("Frame", "AH", up)
		ah._w, ah._h = 1120, 680
		ah._l, ah._r, ah._t, ah._b = 400, 1520, 800, 120
		ah._saves = 0
		ah._persistLayout = function()
			ah._saves = ah._saves + 1
			Agio.Config.SaveLayout("ah", { point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = ah._l, y = ah._t })
		end
		function ah:GetLeft() return self._l end
		function ah:GetRight() return self._r end
		function ah:GetTop() return self._t end
		function ah:GetBottom() return self._b end
		function ah:ClearAllPoints() self._points = {} end
		function ah:SetPoint(point, rel, relPoint, x, y)
			self._points = { { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 } }
			if point == "TOPLEFT" and rel == _G.UIParent then
				self._l = x or 0
				self._r = self._l + self._w
				self._t = y or 0
				self._b = self._t - self._h
			end
		end
		local tb = NewObj("Frame", "AHTitleBar", ah)
		tb._w, tb._h = ah._w, 32
		ah.titlebar = tb
		ah.titleBar = tb
		ah._tb = tb
		return ah, up
	end

	local function Env(fn)
		local saved = {
			create = _G.CreateFrame, parent = _G.UIParent, time = _G.GetTime,
			cursor = _G.GetCursorPosition, timer = _G.C_Timer, ah = _G.AgioAHFrame,
			itemGet = Agio.ItemCatalog.Get, itemSearch = Agio.ItemCatalog.SearchSellable,
			itemReady = Agio.ItemCatalog.IsIndexReady, infoName = Agio.ItemInfo.Name,
			infoRequest = Agio.ItemInfo.Request, ref = Agio.PriceEngine.GetReference,
			house = Agio.AH.GetOpenHouseKey, browse = Agio.AH.IsBrowse,
			showBuy = Agio.UI.AHFrame.ShowBuyItem, getBuy = Agio.UI.AHFrame.GetBuyItemId,
			entries = PriceRefresh.Entries, notify = Agio.Kit.Notify, log = Agio.Log,
			lang = Agio.Config.Get("uiLanguage"), off = Agio.Config.Get("uiFontOffset"),
		}
		_G.CreateFrame = function(kind, _, parent) return NewObj(kind, parent) end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil)
		_G.GetTime = function() return 1000 end
		_G.GetCursorPosition = function() return cursorX, cursorY end
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		timers = {}
		notices, logs = {}, {}
		Agio.Kit.Notify = function(text, kind) notices[#notices + 1] = { text = text, kind = kind } end
		Agio.Log = function(level, mod, evt, msg, data)
			logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
		end
		Agio.ItemCatalog.Get = function(id)
			local rec = ITEMS[tonumber(id)]
			return rec and { name = rec.name, quality = rec.quality, icon = rec.icon } or nil
		end
		Agio.ItemInfo.Name = function(id)
			local rec = ITEMS[tonumber(id)]
			return rec and rec.name or nil
		end
		Agio.ItemInfo.Request = Noop
		Agio.ItemCatalog.IsIndexReady = function() return true end
		Agio.ItemCatalog.SearchSellable = function() return {}, 0 end
		Agio.PriceEngine.GetReference = function(key, opts)
			local id = tonumber(tostring(key):match("(%d+)"))
			local rec = id and ITEMS[id]
			if not rec then return nil, nil, "none" end
			if type(opts) == "table" and opts.market then return rec.market, nil, "typical" end
			return rec.lowest, nil, "lowest"
		end
		Agio.AH.GetOpenHouseKey = function() return "horde" end
		Agio.AH.IsBrowse = function() return false end
		Agio.UI.AHFrame.GetBuyItemId = function() return nil end
		Agio.UI.AHFrame.ShowBuyItem = function() return true end
		PriceRefresh.Entries = function() return {} end
		Theme.Menu.Hide()
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Transfer.ClearUndo()
		local telas = Model.CreateList("Telas")
		Agio.db.windowLayout.quickList = { activeList = telas.id, w = 340 }
		Agio.Config.Set("uiLanguage", "es")
		Agio.Config.Set("uiFontOffset", 1)
		cursorX, cursorY = 0, 0

		local function WrapFrame()
			local w = Quick.WindowForTests()
			local frame = w.frame
			if not frame._testFaithful then
				frame._testFaithful = true
				local oldBounds = frame.SetResizeBounds
				frame.SetResizeBounds = function(self, minW, minH, maxW, maxH)
					if oldBounds then oldBounds(self, minW, minH, maxW, maxH) end
					self._bounds = { minW, minH, maxW, maxH }
					if self:IsShown() and (self:GetWidth() or 0) < minW then
						self._w = minW
						self._clamped = (self._clamped or 0) + 1
					end
				end
				local oldClips = frame.SetClipsChildren
				frame.SetClipsChildren = function(self, on)
					self._clips = on == true
					if oldClips then oldClips(self, on) end
				end
				local oldClamped = frame.SetClampedToScreen
				frame.SetClampedToScreen = function(self, on)
					self._clampedToScreen = on == true
					if oldClamped then oldClamped(self, on) end
				end
				local function WrapTexture(tex)
					if not tex or tex._testTexWrapped then return end
					tex._testTexWrapped = true
					local oldSet = tex.SetTexture
					tex.SetTexture = function(self, path)
						self._texture = path
						if oldSet then oldSet(self, path) end
					end
				end
				WrapTexture(w.minimiseBtn and w.minimiseBtn._icon)
				WrapTexture(w.stripChev)
			end
			return w, frame
		end

		local function HideFrame(f)
			f:Hide()
			if not f._faithfulStub then
				Fire(f, "OnHide")
			end
		end

		local function ResetList(minimized, w)
			Agio.db.windowLayout.quickList = { activeList = telas.id, w = w or 340, minimized = minimized }
			if Quick.IsShown() then
				local win = Quick.WindowForTests()
				HideFrame(win.frame)
			end
		end

		local function CloseWindow()
			if not Quick.IsShown() then return end
			local w = Quick.WindowForTests()
			HideFrame(w.frame)
		end

		local function ShowWithAh(screenW)
			local ah, up = NewAh(screenW)
			_G.AgioAHFrame = ah
			_G.UIParent = up
			Quick.Show()
			local w, frame = WrapFrame()
			return w, frame, ah
		end

		local function MouseClick(button)
			if button and button._scripts and button._scripts.OnClick then
				button._scripts.OnClick(button)
			end
		end

		local function DragCursor(grab, fromX, fromY, toX, toY)
			if not grab:IsVisible() then return end
			cursorX, cursorY = fromX, fromY
			Fire(grab, "OnMouseDown", "LeftButton")
			cursorX, cursorY = toX, toY
			Fire(grab, "OnUpdate")
			Fire(grab, "OnMouseUp", "LeftButton")
		end

		local function Roll(w, seconds)
			local frame = w.frame
			local script = frame:GetScript("OnUpdate")
			if script and frame:IsShown() then
				script(frame, seconds)
			end
		end

		local ok, err = pcall(function()
			Quick.WindowForTests() -- build with this stub if it is not built yet
			WrapFrame()
			ResetList(false, 340)
			fn({
				ResetList = ResetList, CloseWindow = CloseWindow, ShowWithAh = ShowWithAh,
				Window = function() return Quick.WindowForTests() end,
				Fire = Fire, MouseClick = MouseClick, DragCursor = DragCursor, Roll = Roll,
				RunTimers = RunTimers, Notices = function() return notices end, Logs = function() return logs end,
			})
		end)
		if Quick.IsShown() then
			local w = Quick.WindowForTests()
			HideFrame(w.frame)
		end
		Theme.Menu.Hide()
		_G.CreateFrame, _G.UIParent, _G.GetTime = saved.create, saved.parent, saved.time
		_G.GetCursorPosition, _G.C_Timer, _G.AgioAHFrame = saved.cursor, saved.timer, saved.ah
		Agio.ItemCatalog.Get, Agio.ItemCatalog.SearchSellable = saved.itemGet, saved.itemSearch
		Agio.ItemCatalog.IsIndexReady = saved.itemReady
		Agio.ItemInfo.Name, Agio.ItemInfo.Request = saved.infoName, saved.infoRequest
		Agio.PriceEngine.GetReference = saved.ref
		Agio.AH.GetOpenHouseKey, Agio.AH.IsBrowse = saved.house, saved.browse
		Agio.UI.AHFrame.ShowBuyItem, Agio.UI.AHFrame.GetBuyItemId = saved.showBuy, saved.getBuy
		PriceRefresh.Entries = saved.entries
		Agio.Kit.Notify = saved.notify
		Agio.Log = saved.log
		Agio.Config.Set("uiLanguage", saved.lang or "es")
		Agio.Config.Set("uiFontOffset", saved.off or 1)
		if not ok then error(err, 0) end
	end

	local function IconOf(tex)
		return tex and tex._texture or nil
	end

	Test("Quick list #141: the minimise chevron points to the Auction House and the strip's points away", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh()
			AssertEq(IconOf(w.minimiseBtn._icon), Theme.Icons.Get("chevron_left"), "docked right: minimise points left, to the house")
			AssertEq(IconOf(w.stripChev), Theme.Icons.Get("chevron_right"), "docked right: strip points right, away from the house")
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.25)
			w = env.Window()
			env.DragCursor(w.strip, 1100, 300, 500, 300)
			w = env.Window()
			AssertEq(w.dockSide, "left", "docked left after the drag")
			AssertEq(IconOf(w.minimiseBtn._icon), Theme.Icons.Get("chevron_right"), "docked left: minimise points right, to the house")
			AssertEq(IconOf(w.stripChev), Theme.Icons.Get("chevron_left"), "docked left: strip points left, away from the house")
		end)
	end)

	local function StateOf(w)
		local frame = w.frame
		local p = frame._points[1]
		return {
			width = frame:GetWidth(),
			height = frame:GetHeight(),
			minimized = w.minimised,
			dockSide = w.dockSide,
			dockPref = w.dockPref,
			strip = w.strip:IsShown(),
			titleBar = w.titleBar:IsShown(),
			box = w.box:IsShown(),
			search = w.search:IsShown(),
			footer = frame.footer and frame.footer:IsShown() or false,
			clips = frame._clips == true,
			roller = w.rolling == true,
			press = w.dragger.IsPressed() == true,
			bounds = frame._bounds and table.concat(frame._bounds, ",") or "",
			anchor = p and (tostring(p.point) .. ":" .. tostring(p.rel and (p.rel._name or "AH")) .. ":" .. tostring(p.x)) or "",
		}
	end

	local function AssertStateEq(actual, expected, label)
		for k, v in pairs(expected) do
			if actual[k] ~= v then
				error(string.format("%s [%s]: expected %s, got %s", label, k, tostring(v), tostring(actual[k])), 2)
			end
		end
	end

	Test("Quick list #141: open then minimise and a strip opened minimised reach the same layout and the drag keeps the strip", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh()
			-- The minimise button lives on the drag title bar: pressing it starts a press on the grip that must not survive.
			env.Fire(w.titleBar, "OnMouseDown", "LeftButton")
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.25)
			w = env.Window()
			local path1 = StateOf(w)
			AssertEq(path1.width, 44, "path 1: minimised width is 44")
			AssertEq(path1.strip, true, "path 1: the strip is shown")
			AssertEq(path1.titleBar, false, "path 1: the title bar is hidden")
			AssertEq(path1.box, false, "path 1: the body is hidden")
			AssertEq(path1.press, false, "path 1: no press is left over")
			local repaired = nil
			for i = 1, #env.Logs() do
				local l = env.Logs()[i]
				if l.level == "info" and l.evt == "window.state_repaired" then repaired = l end
			end
			AssertTrue(repaired ~= nil, "the leftover press was repaired with an info log")
			AssertEq(repaired.data.reason, "minimise", "the repair names the minimise")
			AssertEq(repaired.data.press, true, "the log carries the press state found")
			env.DragCursor(w.strip, 1100, 300, 500, 300)
			w = env.Window()
			local path1Left = StateOf(w)
			AssertEq(path1Left.dockSide, "left", "path 1: the strip drag docks to the left")
			AssertEq(path1Left.strip, true, "path 1: the strip stays shown after the drag")
			AssertEq(path1Left.width, 44, "path 1: the strip keeps width 44 after the drag")
			AssertEq(path1Left.press, false, "path 1: no press is left after the drag")
			env.CloseWindow()

			-- The same window opened already minimised.
			env.ResetList(true, 340)
			local w2, frame2 = env.ShowWithAh()
			AssertEq(w2.minimised, true, "path 2: opens minimised")
			AssertEq(w2.frame:GetWidth(), 44, "path 2: strip width 44 at open")
			AssertEq(w2.strip:IsShown(), true, "path 2: strip shown at open")
			local path2 = StateOf(w2)
			AssertStateEq(path2, path1, "path 1 and path 2 after the roll")
			env.DragCursor(w2.strip, 1100, 300, 500, 300)
			w2 = env.Window()
			local path2Left = StateOf(w2)
			AssertStateEq(path2Left, path1Left, "path 1 and path 2 after the strip drag")
			AssertEq(path2Left.width, 44, "path 2: strip width 44 after the drag")
		end)
	end)

	Test("Quick list #141: dragging the house places the lists on the other side or moves the house just enough, keeping the preference", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh(1920)
			-- While the house is dragged, the lists are unclamped so they follow cleanly instead of overlapping the house.
			env.Fire(ah._tb, "OnDragStart")
			AssertEq(frame._clampedToScreen, false, "unclamped during the house drag")
			-- Near the right edge: right (preferred) does not fit the 340 px window, left does.
			ah._l, ah._r, ah._t, ah._b = 560, 1680, 800, 120
			env.Fire(ah._tb, "OnDragStop")
			AssertEq(frame._clampedToScreen, true, "clamped to screen again after the drop")
			w = env.Window()
			AssertEq(w.dockSide, "left", "dropped near the right edge: moved to the left side")
			AssertEq(w.dockPref, "right", "the player's preferred side stays right")
			local p = w.frame._points[1]
			AssertEq(p.point, "TOPRIGHT", "anchored to the left edge of the house")
			AssertEq(p.rel, ah, "anchored to the Auction House")
			AssertEq(p.x, -4, "4 px gap")
			AssertEq(ah._l, 560, "the house did not move when the other side fit")

			-- Neither side fits now, but the house and the open window fit on the screen: MakeRoom moves the house only
			-- as much as needed.
			ah._w = 1500
			ah._l, ah._r, ah._t, ah._b = 100, 1600, 800, 120
			local saves = ah._saves
			env.Fire(ah._tb, "OnDragStop")
			w = env.Window()
			AssertEq(w.dockSide, "right", "moved the house to fit the preferred right side")
			AssertEq(ah._l, 76, "the house moved left only the 24 px needed")
			AssertEq(ah._saves, saves + 1, "the moved house position is saved")
			local saved = Agio.Config.GetLayout("ah")
			AssertEq(saved and saved.x, 76, "the saved house x is the final moved position")
			AssertEq(w.dockPref, "right", "the preference is still right")

			-- A second drag stop with the house at its new place does not repeat the work.
			local placements = w.counts.placement
			env.Fire(ah._tb, "OnDragStop")
			AssertEq(env.Window().counts.placement, placements, "the same drag stop reported twice places nothing again")
		end)
	end)

	Test("Quick list #141: a placement during a live strip press does not cancel the press or log a repair", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh(1920)
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.25)
			w = env.Window()
			AssertEq(w.minimised, true, "minimised")
			AssertEq(w.strip:IsShown(), true, "strip shown")
			-- Start a live press on the visible strip, then resize the house so placement runs in the middle of it.
			env.Fire(w.strip, "OnMouseDown", "LeftButton")
			AssertEq(w.dragger.IsPressed(), true, "press started on strip")
			local beforeLogs = #env.Logs()
			env.Fire(ah, "OnSizeChanged")
			w = env.Window()
			AssertEq(w.dragger.IsPressed(), true, "placement kept the live strip press")
			local repairs = 0
			for i = beforeLogs + 1, #env.Logs() do
				if env.Logs()[i].evt == "window.state_repaired" then
					repairs = repairs + 1
				end
			end
			AssertEq(repairs, 0, "no repair logged during a live strip press")
			env.Fire(w.strip, "OnMouseUp", "LeftButton")
			AssertEq(w.dragger.IsPressed(), false, "release ends the press")
		end)
	end)

	Test("Quick list #141: a placement during an open window resize does not undo a valid width", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh(1920)
			-- Simulate a width change before OnSizeChanged has updated expandedW.
			frame._w = 390
			local beforeLogs = #env.Logs()
			env.Fire(ah, "OnSizeChanged")
			AssertEq(frame:GetWidth(), 390, "valid open width kept during placement")
			local repairs = 0
			for i = beforeLogs + 1, #env.Logs() do
				if env.Logs()[i].evt == "window.state_repaired" then
					repairs = repairs + 1
				end
			end
			AssertEq(repairs, 0, "no repair logged for a valid open width")
		end)
	end)

	Test("Shell #141: a title bar drag stop saves the window layout, and the saved house position stays when QuickBuyList moves it", function()
		local savedSave = Agio.Config.SaveLayout
		local savedCreate, savedParent = _G.CreateFrame, _G.UIParent
		local saves = 0
		Agio.Config.SaveLayout = function(key, data)
			saves = saves + 1
			return savedSave(key, data)
		end
		local ok, err = pcall(function()
			_G.UIParent = NewObj("Frame", "UIParent", nil)
			_G.CreateFrame = function(kind, _, parent) return NewObj(kind, parent) end
			local frame = NewObj("Frame", "TestWindow", _G.UIParent)
			frame._w, frame._h, frame._l, frame._t = 400, 300, 50, 60
			local tb = NewObj("Frame", "TestTitleBar", frame)
			tb._w = 400
			frame.titlebar = tb
			frame.titleBar = tb
			frame._persistLayout = function() saves = saves + 1 end
			Theme.Window.MakeResizable(frame, "testWindow", 300, 200, 800, 600)
			Fire(tb, "OnDragStop")
			AssertEq(saves, 1, "the title bar drag stop saves the layout")
		end)
		Agio.Config.SaveLayout = savedSave
		_G.CreateFrame, _G.UIParent = savedCreate, savedParent
		if not ok then error(err, 0) end
	end)

	-- The owner's steps (#141, 0.18.0): minimise the lists, open them again, drag them to the other side of the Auction House,
	-- which is 1232 wide. The house is put next to each screen edge. After each step everything that decides whether the window
	-- is seen is checked: shown, width, height, the one anchor to the house on its side, inside the screen, body or strip, no clip,
	-- no alpha change, no press left; and after closing and opening the house the lists are on the side they were dropped on.
	local HOUSE_W, HOUSE_H, HOUSE_T, GAP = 1232, 680, 800, 4

	local function MoveHouse(ah, left)
		ah._w, ah._h = HOUSE_W, HOUSE_H
		ah:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", left, HOUSE_T)
	end

	local function CheckWindow(env, label, ah, side, minimised)
		local w = env.Window()
		local frame = w.frame
		local screen = _G.UIParent:GetWidth()
		local width = frame:GetWidth()
		AssertEq(frame:IsShown(), true, label .. ": the window is shown")
		AssertEq(w.minimised, minimised, label .. ": minimised state")
		if minimised then
			AssertEq(width, 44, label .. ": the strip is 44 wide")
		else
			AssertEq(width, w.expandedW, label .. ": the open width is the kept one")
			AssertTrue(width > 44, label .. ": the open width is not the strip's")
		end
		AssertEq(frame:GetHeight(), ah:GetHeight(), label .. ": the height is the house's")
		AssertEq(w.dockSide, side, label .. ": placed on the side")
		AssertEq(#frame._points, 1, label .. ": exactly one anchor (no contradictory points)")
		local p = frame._points[1]
		AssertEq(p.rel, ah, label .. ": anchored to the house")
		if side == "left" then
			AssertEq(p.point .. "/" .. p.relPoint .. "/" .. tostring(p.x), "TOPRIGHT/TOPLEFT/" .. tostring(-GAP), label .. ": left anchor")
		else
			AssertEq(p.point .. "/" .. p.relPoint .. "/" .. tostring(p.x), "TOPLEFT/TOPRIGHT/" .. tostring(GAP), label .. ": right anchor")
		end
		local left, right
		if side == "left" then
			right = ah._l - GAP
			left = right - width
		else
			left = ah._r + GAP
			right = left + width
		end
		AssertTrue(left >= 0 and right <= screen, label .. ": the window is inside the screen")
		AssertTrue(ah._l >= 0 and ah._r <= screen, label .. ": the house is inside the screen")
		AssertEq(w.strip:IsShown(), minimised, label .. ": the strip shows only when minimised")
		AssertEq(w.box:IsShown(), not minimised, label .. ": the body shows only when open")
		AssertEq(w.titleBar:IsShown(), not minimised, label .. ": the title bar shows only when open")
		AssertTrue(frame._clips ~= true, label .. ": never clipped")
		AssertTrue(frame._alpha == nil or frame._alpha == 1, label .. ": never faded")
		AssertEq(w.dragger.IsPressed(), false, label .. ": no press is left")
		AssertEq(frame._clampedToScreen, true, label .. ": clamped to the screen again")
	end

	-- Closes the window and opens it again on the same house (the saved state is what comes back).
	local function ReopenAndCheck(env, ah, label, side, minimised)
		env.CloseWindow()
		_G.AgioAHFrame = ah
		Quick.Show()
		CheckWindow(env, label, ah, side, minimised)
	end

	Test("Quick list #141 steps: minimise, open, drag to the other side, house at each screen edge (1232 wide), state kept", function()
		Env(function(env)
			-- Case A: the house at the left edge, the lists on its right; dragged to the left (the house must make room).
			local w, frame, ah = env.ShowWithAh(1920)
			frame.SetAlpha = function(self, a) self._alpha = a end
			MoveHouse(ah, 20)
			env.Fire(ah._tb, "OnDragStop")
			CheckWindow(env, "A open at the left edge", ah, "right", false)
			env.Fire(w.titleBar, "OnMouseDown", "LeftButton")
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.25)
			CheckWindow(env, "A minimised", ah, "right", true)
			env.DragCursor(env.Window().strip, 1000, 300, 1000, 300) -- a click on the strip opens the lists again
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "A opened again", ah, "right", false)
			env.DragCursor(env.Window().titleBar, 1000, 300, 150, 300)
			CheckWindow(env, "A dragged to the left", ah, "left", false)
			AssertEq(ah._l, GAP + 340, "A: the house moved right just enough for the lists on its left")
			ReopenAndCheck(env, ah, "A after closing and opening the house", "left", false)

			-- Minimised at the drop: the strip is dragged back to the right.
			env.Fire(env.Window().titleBar, "OnMouseDown", "LeftButton")
			env.MouseClick(env.Window().minimiseBtn)
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "A minimised on the left", ah, "left", true)
			env.DragCursor(env.Window().strip, 150, 300, 1400, 300)
			CheckWindow(env, "A strip dragged to the right", ah, "right", true)
			ReopenAndCheck(env, ah, "A strip after closing and opening the house", "right", true)
			env.CloseWindow()

			-- Case B: the house at the right edge; the lists do not fit on the right, so they open on the left; dragged right.
			env.ResetList(false, 340)
			w, frame, ah = env.ShowWithAh(1920)
			frame.SetAlpha = function(self, a) self._alpha = a end
			MoveHouse(ah, 668)
			env.Fire(ah._tb, "OnDragStop")
			CheckWindow(env, "B open at the right edge", ah, "left", false)
			env.Fire(env.Window().titleBar, "OnMouseDown", "LeftButton")
			env.MouseClick(env.Window().minimiseBtn)
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "B minimised", ah, "left", true)
			env.DragCursor(env.Window().strip, 500, 300, 500, 300)
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "B opened again", ah, "left", false)
			env.DragCursor(env.Window().titleBar, 500, 300, 1800, 300)
			CheckWindow(env, "B dragged to the right", ah, "right", false)
			AssertEq(ah._r, 1920 - GAP - 340, "B: the house moved left just enough for the lists on its right")
			ReopenAndCheck(env, ah, "B after closing and opening the house", "right", false)
			env.CloseWindow()
		end)
	end)

	Test("Quick list #141 steps: a drag that starts while the lists roll does nothing; the next drag after the roll docks them", function()
		Env(function(env)
			local w, frame, ah = env.ShowWithAh(1920)
			MoveHouse(ah, 20)
			env.Fire(ah._tb, "OnDragStop")
			env.Fire(w.titleBar, "OnMouseDown", "LeftButton")
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.1)
			-- In the middle of the roll the title bar is hidden: a drag over it starts nothing.
			env.DragCursor(env.Window().titleBar, 1000, 300, 150, 300)
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "C minimised, the drag during the roll did nothing", ah, "right", true)
			env.DragCursor(env.Window().strip, 1000, 300, 1000, 300)
			env.Roll(env.Window(), 0.25)
			CheckWindow(env, "C opened again", ah, "right", false)
			env.DragCursor(env.Window().titleBar, 1000, 300, 150, 300)
			CheckWindow(env, "C dragged to the left after the roll", ah, "left", false)
			env.CloseWindow()
		end)
	end)

	Test("Quick list roll: the window is never clipped; its view is hidden while it rolls and drawn when the roll ends", function()
		Env(function(env)
			local w, frame = env.ShowWithAh()
			env.MouseClick(w.minimiseBtn)
			w = env.Window()
			AssertEq(w.box:IsShown(), false, "minimising: the body is hidden from the first frame of the roll")
			AssertEq(w.titleBar:IsShown(), false, "minimising: the title bar is hidden too")
			AssertEq(w.strip:IsShown(), false, "minimising: the strip is not drawn before the roll ends")
			env.Roll(w, 0.1)
			AssertEq(w.box:IsShown(), false, "mid roll: the body stays hidden")
			AssertTrue(frame:GetWidth() > 44 and frame:GetWidth() < 340, "mid roll: the window is between the two widths")
			AssertTrue(frame._clips ~= true, "mid roll: the window is not clipped")
			env.Roll(w, 0.25)
			w = env.Window()
			AssertEq(w.strip:IsShown(), true, "the roll ends: the strip is drawn")
			AssertEq(w.box:IsShown(), false, "and the body is not")
			AssertEq(frame:GetWidth(), 44, "at the strip width")
			AssertTrue(frame._clips ~= true, "after the roll: the window was never clipped")

			env.DragCursor(w.strip, 1100, 300, 1100, 300)
			w = env.Window()
			AssertEq(w.box:IsShown(), false, "opening: the body is hidden from the first frame of the roll")
			AssertEq(w.strip:IsShown(), false, "opening: the strip is hidden during the roll")
			env.Roll(w, 0.1)
			AssertEq(w.box:IsShown(), false, "opening, mid roll: the body stays hidden")
			AssertTrue(frame._clips ~= true, "opening, mid roll: the window is not clipped")
			env.Roll(w, 0.25)
			w = env.Window()
			AssertEq(w.box:IsShown(), true, "the roll ends: the body is drawn at its width")
			AssertEq(w.titleBar:IsShown(), true, "with its title bar")
			AssertEq(w.strip:IsShown(), false, "and the strip is gone")
			AssertEq(frame:GetWidth(), 340, "at the open width")
			AssertTrue(frame._clips ~= true, "after opening: the window was never clipped")
			env.CloseWindow()
		end)
	end)

	Test("Quick list roll: a window hidden in the middle of a roll draws its view again when it opens", function()
		Env(function(env)
			-- Minimising, hidden mid roll: it opens minimised, with the strip.
			local w = env.ShowWithAh()
			env.MouseClick(w.minimiseBtn)
			env.Roll(w, 0.1)
			env.CloseWindow()
			local w2, frame2 = env.ShowWithAh()
			AssertEq(w2.minimised, true, "it opens minimised: the minimise was saved at its start")
			AssertEq(w2.strip:IsShown(), true, "with its strip drawn")
			AssertEq(w2.box:IsShown(), false, "and no body")
			AssertEq(frame2:GetWidth(), 44, "at the strip width")

			-- Opening from the strip, hidden mid roll: it opens open, with its body.
			env.DragCursor(w2.strip, 1100, 300, 1100, 300)
			env.Roll(env.Window(), 0.1)
			env.CloseWindow()
			local w3, frame3 = env.ShowWithAh()
			AssertEq(w3.minimised, false, "it opens open: the open was saved at its start")
			AssertEq(w3.box:IsShown(), true, "with its body drawn")
			AssertEq(w3.strip:IsShown(), false, "and no strip")
			AssertEq(frame3:GetWidth(), 340, "at the open width")
			AssertTrue(frame3._clips ~= true, "and the window was never clipped")
		end)
	end)

	-- Price alerts (#222): the item menu and the dialog of the window.
	local ALERT_ITEM = 14047

	local function AlertWindow(fn)
		Env(function(env)
			local BuyLists, BuyAlerts = Model, Agio.MODULES.BuyAlerts
			local list = BuyLists.GetListById(Agio.db.windowLayout.quickList.activeList)
			BuyLists.AddItem(list, ALERT_ITEM)
			Quick.SetActiveList(list.id)
			local function OpenMenu()
				local origShow, captured = Theme.Menu.Show, nil
				Theme.Menu.Show = function(_, items)
					captured = items
				end
				local row = Quick.WindowForTests().rows[1]
				env.MouseClick(row._more)
				Theme.Menu.Show = origShow
				return captured
			end
			local function OpenDialog()
				OpenMenu()[2].onClick()
				return Theme.Dialog.Active()
			end
			local ok, err = pcall(fn, env, list, OpenMenu, OpenDialog)
			Theme.Dialog.CloseActive()
			Transfer.ClearUndo()
			BuyAlerts.ClearTargets()
			if not ok then error(err, 0) end
		end)
	end

	Test("BuyAlerts #222: QuickBuyList item menu shows bell entry between search and remove", function()
		AlertWindow(function(_, _, OpenMenu)
			local items = OpenMenu()
			AssertTrue(type(items) == "table", "menu opened")
			AssertEq(items[1].icon, "search", "first item is search")
			AssertEq(items[2].icon, "bell", "second item is bell price alert")
			AssertTrue(type(items[2].label) == "string" and #items[2].label > 0, "bell entry has label")
			AssertEq(items[#items].icon, "trash", "remove is last")
		end)
	end)

	Test("BuyAlerts #222: setting, changing and removing an alert each keep their own undo step (review B-2)", function()
		AlertWindow(function(_, list, _, OpenDialog)
			local function Alert()
				return Model.GetItemAlert(Model.GetListById(list.id), ALERT_ITEM)
			end
			-- An older edit is on the stack, as a removed item would be.
			Transfer.ClearUndo()
			Transfer.Record("older edit", list.id)

			local dialog = OpenDialog()
			dialog.input:SetText("1g")
			dialog:Confirm()
			AssertEq(Alert(), 10000, "alert set")
			AssertTrue(Transfer.UndoLabel() ~= "older edit", "the set has its own step")

			dialog = OpenDialog()
			dialog.input:SetText("2g")
			dialog:Confirm()
			OpenDialog():Confirm()

			Transfer.Undo()
			AssertEq(Alert(), 10000, "undo reverts the change; saving the same price added no step")
			Transfer.Undo()
			AssertEq(Alert(), nil, "undo reverts the set")
			AssertEq(Transfer.UndoLabel(), "older edit", "then comes the older edit")
		end)
	end)

	Test("BuyAlerts #222: the dialog says why a thousands separator is refused (review B-7)", function()
		AlertWindow(function(env, list, _, OpenDialog)
			local dialog = OpenDialog()
			local plain = dialog.bodyText:GetText()
			dialog.input:SetText("1.500g")
			local toasts = #env.Notices()
			dialog:Confirm()
			local again = Theme.Dialog.Active()
			AssertTrue(again ~= nil and again ~= dialog, "the dialog opens again")
			AssertEq(again.input:GetText(), "1.500g", "with what was typed")
			AssertTrue(again.bodyText:GetText() ~= plain, "and says why")
			AssertTrue(again.bodyText:GetText():find("1500g", 1, true) ~= nil, "naming the form to type")
			AssertEq(Model.GetItemAlert(list, ALERT_ITEM), nil, "nothing saved")
			AssertEq(#env.Notices(), toasts, "said in the dialog, not twice")
		end)
	end)

	Test("BuyAlerts #222: Theme.Menu clamps horizontally when opening near the right edge of the screen", function()
		Env(function()
			_G.UIParent = NewObj("Frame", nil)
			_G.UIParent._w = 1000
			local anchor = _G.CreateFrame("Button", nil, _G.UIParent)
			anchor._l, anchor._b = 950, 500
			Theme.Menu.Show(anchor, { { label = "Item", icon = "bell" } })
			local menu = Theme.Menu.Active()
			local point = menu and menu:GetPoint(1)
			Theme.Menu.Hide()
			AssertTrue(type(point) == "string" and point:find("RIGHT", 1, true) ~= nil, "menu flips to RIGHT at screen edge")
		end)
	end)
end
