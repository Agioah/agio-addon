-- Offline tests of the buy lists window layout and actions (QuickBuyList.lua): always docked left or right to the Auction
-- House (gap 4 px, width 300-460, height = Auction House's height, closes only with it, no close button), minimised into
-- a 44 px strip and back (rolled by QuickBuyDock.lua, remembered), dragged to the other side by the title bar or the strip,
-- the title bar (active list with star for Favorites, minimise chevron, one Listas menu), the one search with shared ItemMatch and suggestions
-- ("Añadir a <lista>", up to 5 not in root+groups, Enter adds the first, adding clears the search), the count/order bar on
-- stored order by default, rows with icon/name/price/% and their hover ⋯ menu, synchronized highlight with the Buy tab,
-- collapsible groups, unresolved rows/groups, the name/delete dialogs, Editar como texto (Copiar, Importar como nueva,
-- Guardar with summary and stale-content guard), the status bar and Undis one-click undo. The window is built on a frame
-- stub that keeps anchors, sizes, texts, scripts, hooks and visibility. Loaded by tests/run.lua with (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme
	local Text = Theme.Text
	local Model = Agio.MODULES.BuyLists
	local Transfer = Agio.MODULES.BuyListsTransfer
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local Quick = Agio.UI.QuickBuyList
	local Dock = Agio.UI.QuickBuyDock

	local function T(key, ...)
		return Agio.Strings.T("quickbuy", key, ...)
	end
	-- The order menu's texts are shared with the Buy item list header (the "ahorder" strings of ItemListSort).
	local function OT(key, ...)
		return Agio.Strings.T("ahorder", key, ...)
	end

	-- ---------------------------------------------------------------------------
	-- Frame stub
	-- ---------------------------------------------------------------------------
	local CHAR_W = 7
	local M = {}
	local Meta = {}
	local created = {}
	local function Noop() end
	local FIELDS = { CloseButton = true, ScrollBar = true, Instructions = true }
	Meta.__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") and not FIELDS[k] then
			return Noop
		end
		return nil
	end

	local function NewObj(kind, name, parent)
		local o = setmetatable({
			_kind = kind, _name = name, _parent = parent, _points = {}, _scripts = {}, _hooks = {},
			_shown = true, _enabled = true, _text = "", _level = 1,
		}, Meta)
		created[#created + 1] = o
		return o
	end

	local function Scale()
		return 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
	end

	local function PointOf(self, name)
		for i = 1, #self._points do
			if self._points[i].point == name then
				return self._points[i]
			end
		end
		return nil
	end

	M.SetPoint = function(self, point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, rel, relPoint, x
		end
		local entry = { point = point, rel = rel or self._parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
		for i = #self._points, 1, -1 do
			if self._points[i].point == point then
				table.remove(self._points, i)
			end
		end
		self._points[#self._points + 1] = entry
	end
	M.ClearAllPoints = function(self)
		self._points = {}
	end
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
	M.SetParent = function(self, parent)
		self._parent = parent
	end
	M.GetParent = function(self)
		return self._parent
	end
	M.SetSize = function(self, w, h)
		self._w, self._h = w, h
	end
	M.SetWidth = function(self, w)
		self._w = w
	end
	M.SetHeight = function(self, h)
		self._h = h
	end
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
	M.GetHeight = function(self)
		return self._h or 0
	end
	M.SetResizeBounds = function(self, minW, minH, maxW, maxH)
		self._bounds = { minW, minH, maxW, maxH }
	end
	M.GetLeft = function(self) return self._l end
	M.GetRight = function(self) return self._r end
	M.GetTop = function(self) return self._t end
	M.GetBottom = function(self) return self._b end
	M.GetEffectiveScale = function() return 1 end
	M.SetFrameLevel = function(self, level) self._level = tonumber(level) or 0 end
	M.GetFrameLevel = function(self) return self._level or 1 end
	M.Show = function(self) self._shown = true end
	M.Hide = function(self) self._shown = false end
	M.SetShown = function(self, on) self._shown = on and true or false end
	M.IsShown = function(self) return self._shown == true end
	M.IsVisible = function(self) return self._shown == true end
	M.IsMouseOver = function(self) return _G.__qbMouseOver == self end
	M.Enable = function(self) self._enabled = true end
	M.Disable = function(self) self._enabled = false end
	M.IsEnabled = function(self) return self._enabled == true end
	M.SetScript = function(self, name, fn) self._scripts[name] = fn end
	M.HookScript = function(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	M.GetScript = function(self, name)
		return self._scripts[name]
	end
	M.SetText = function(self, text) self._text = tostring(text or "") end
	M.GetText = function(self) return self._text end
	M.GetStringWidth = function(self) return #self._text * CHAR_W * Scale() end
	M.SetWordWrap = function(self, on) self._wordWrap = on == true end
	M.GetFont = function(self) return "Font.ttf", 10, self._fontFlags or "" end
	M.SetFont = function(self, path, size, flags)
		self._fontPath, self._fontSize, self._fontFlags = path, size, flags
	end
	M.CreateFontString = function(self) return NewObj("FontString", nil, self) end
	M.CreateTexture = function(self) return NewObj("Texture", nil, self) end
	M.CreateMaskTexture = M.CreateTexture
	-- Textures keep their flat colour, so a test can read a selection tint and its accent bar.
	M.SetColorTexture = function(self, r, g, b, a) self._color = { r, g, b, a } end
	M.EnableMouse = function(self, on) self._mouse = on and true or false end
	M.SetFocus = function(self) self._focused = true end
	M.ClearFocus = function(self) self._focused = false end
	M.HasFocus = function(self) return self._focused == true end
	M.HighlightText = function(self) self._highlighted = true end
	M.SetCursorPosition = function(self, pos) self._cursor = pos end
	M.GetCursorPosition = function(self) return self._cursor or 0 end

	local function Fire(obj, name, ...)
		local script = obj._scripts[name]
		if script then
			script(obj, ...)
		end
		for _, fn in ipairs(obj._hooks[name] or {}) do
			fn(obj, ...)
		end
	end

	-- ---------------------------------------------------------------------------
	-- Stubs for the client data: items, prices, toasts, timers, a fake refresh run
	-- ---------------------------------------------------------------------------
	local ITEMS = {
		[2592] = { name = "Wool Cloth", quality = 2, icon = 134400, lowest = 800, market = 1000 },
		[14047] = { name = "Linen Cloth", quality = 1, icon = 134401, lowest = 500, market = 800 },
		[2589] = { name = "Linen Bolt", quality = 1, icon = 134402, lowest = 2000, market = 2500 },
		[2770] = { name = "Copper Ore", quality = 1, icon = 134403, lowest = 1500, market = 2000 },
		[3001] = { name = "Lino fino", quality = 2, icon = 134404, lowest = 600, market = 700 },
		[3002] = { name = "Lino basto", quality = 1, icon = 134405, lowest = 300, market = 350 },
		[3003] = { name = "Tela de lino", quality = 1, icon = 134406, lowest = 900, market = 1000 },
		[3004] = { name = "Hilo de lino", quality = 1, icon = 134407, lowest = 100, market = 120 },
		[3005] = { name = "Rollo de lino", quality = 1, icon = 134408, lowest = 700, market = 900 },
		[3006] = { name = "Seda", quality = 2, icon = 134409, lowest = 1100, market = 1300 },
	}
	local names = {}
	for id, rec in pairs(ITEMS) do names[id] = rec.name end

	local timers = {}
	local function RunTimers()
		for _ = 1, 20 do
			if #timers == 0 then return end
			local pending = timers
			timers = {}
			for i = 1, #pending do pending[i]() end
		end
	end

	local fakeRefresh, fakeDeps
	local function MakeFakeRefresh(deps)
		fakeDeps = deps
		local run = { running = false, entries = {} }
		function run.StartWhenFree(entries, mode, opts)
			run.entries = entries or {}
			run.running = true
			run.startedWith = opts
			if deps.onProgress then deps.onProgress(0, #run.entries) end
			return "started", nil
		end
		function run.Start(entries)
			run.entries = entries or {}
			run.running = true
			return true
		end
		function run.Stop(reason)
			local was = run.running
			run.running = false
			if was and deps.onStop then deps.onStop(reason or "stopped") end
			return was
		end
		function run.IsRunning() return run.running == true end
		function run.IsWaiting() return false end
		function run.Progress() return 0, #run.entries end
		function run.Reprioritise(keys) run.keys = keys; return 0 end
		function run.Pump() run.pumped = (run.pumped or 0) + 1 end
		function run.Answer(items) return false end
		return run
	end
	local realNew = PriceRefresh.New
	PriceRefresh.New = function(deps)
		fakeRefresh = MakeFakeRefresh(deps)
		return fakeRefresh
	end

	local function WithToasts(fn)
		local toasts = {}
		local realNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(text, kind)
			toasts[#toasts + 1] = { text = text, kind = kind }
		end
		local ok, err = pcall(fn, toasts)
		Agio.Kit.Notify = realNotify
		if not ok then error(err, 0) end
	end

	local savedEnv = {}
	local now = 1000
	-- The cursor of the drag tests: GetCursorPosition returns it, in UI units at scale 1.
	local cursorX, cursorY = 0, 0
	local quickEnv = {}
	-- The Buy tab's selected item id (nil when none), as AHFrame.GetBuyItemId reads it.
	local buyItem = nil
	local function BuySelect(id)
		buyItem = id
		Agio.Events.Emit("AH_BUY_SELECTION_CHANGED", id)
	end
	local Dialog
	local function ShowToastCollector()
		local toasts = {}
		local prev = Agio.Kit.Notify
		Agio.Kit.Notify = function(text, kind)
			toasts[#toasts + 1] = { text = text, kind = kind }
		end
		quickEnv.toasts = toasts
		quickEnv.prevNotify = prev
		return toasts
	end
	local function Env(fn)
		savedEnv = {
			create = _G.CreateFrame, parent = _G.UIParent, cursor = _G.GetCursorPosition,
			ah = _G.AgioAHFrame, over = _G.__qbMouseOver, timer = _G.C_Timer,
			item = Agio.ItemCatalog.Get, req = Agio.ItemInfo.Request, infoName = Agio.ItemInfo.Name,
			search = Agio.ItemCatalog.SearchSellable, ready = Agio.ItemCatalog.IsIndexReady,
			ref = Agio.PriceEngine.GetReference, house = Agio.AH.GetOpenHouseKey,
			browse = Agio.AH.IsBrowse, showBuy = Agio.UI.AHFrame.ShowBuyItem,
			getBrowse = Agio.AH.Query.GetBrowseItems, getBuy = Agio.UI.AHFrame.GetBuyItemId,
			getTime = _G.GetTime, tooltip = _G.GameTooltip, lang = Agio.db.uiLanguage,
			entries = PriceRefresh.Entries, notify = Agio.Kit.Notify,
		}
		ShowToastCollector()
		_G.CreateFrame = function(kind, name, parent)
			return NewObj(kind, name, parent)
		end
		_G.UIParent = _G.UIParent or NewObj("Frame", nil, nil)
		if not _G.UIParent.GetWidth then _G.UIParent.GetWidth = function() return 1920 end end
		_G.GetCursorPosition = function() return cursorX, cursorY end
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		timers = {}
		_G.__qbMouseOver = nil
		_G.GetTime = function() return now end
		_G.GameTooltip = {
			text = nil, itemID = nil, shown = false,
			SetOwner = function(self, owner) self.owner = owner end,
			SetText = function(self, text) self.text = text end,
			SetItemByID = function(self, id) self.itemID = id; return true end,
			Show = function(self) self.shown = true end,
			Hide = function(self) self.shown = false end,
		}
		local realLang = Agio.db.uiLanguage
		Agio.db.uiLanguage = savedEnv.lang or "es"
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
		Agio.ItemCatalog.SearchSellable = function(text, opts)
			local out = {}
			local matcher = Agio.ItemMatch
			for id, rec in pairs(ITEMS) do
				if matcher.Matches(rec.name, text) and not (opts and opts.exclude and opts.exclude(id)) then
					out[#out + 1] = { id = id, name = rec.name, quality = rec.quality, icon = rec.icon }
				end
			end
			table.sort(out, function(a, b) return a.name < b.name or (a.name == b.name and a.id < b.id) end)
			return out, #out
		end
		Agio.PriceEngine.GetReference = function(key, opts)
			local id = tonumber(tostring(key):match("(%d+)"))
			local rec = id and ITEMS[id]
			if not rec then return nil, nil, "none" end
			if type(opts) == "table" and opts.market then
				return rec.market, nil, "typical"
			end
			return rec.lowest, nil, "lowest"
		end
		Agio.AH.GetOpenHouseKey = function() return "horde" end
		Agio.AH.IsBrowse = function() return false end
		buyItem = nil
		Agio.UI.AHFrame.GetBuyItemId = function() return buyItem end
		Agio.UI.AHFrame.ShowBuyItem = function(id)
			quickEnv.lastShownId = id
			buyItem = id
			return true
		end
		PriceRefresh.Entries = function(rows)
			local out = {}
			for i = 1, #rows do
				if rows[i].kind == "item" and rows[i].id then
					out[#out + 1] = { key = "i:" .. rows[i].id, id = rows[i].id }
				end
			end
			return out
		end
		Theme.Menu.Hide()
		local ok, err = pcall(fn, quickEnv.toasts)
		if Quick.IsShown() then
			local w = Quick.WindowForTests()
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
		if fakeRefresh then
			if fakeRefresh.running then
				fakeRefresh.running = false
			end
			fakeRefresh.entries = {}
		end
		Theme.Menu.Hide()
		local dlg = Dialog()
		if dlg then dlg:Cancel() end
		Agio.Kit.Notify = savedEnv.notify
		PriceRefresh.Entries = savedEnv.entries
		Agio.ItemCatalog.Get = savedEnv.item
		Agio.ItemInfo.Request = savedEnv.req
		Agio.ItemInfo.Name = savedEnv.infoName
		Agio.ItemCatalog.SearchSellable = savedEnv.search
		Agio.ItemCatalog.IsIndexReady = savedEnv.ready
		Agio.PriceEngine.GetReference = savedEnv.ref
		Agio.AH.GetOpenHouseKey = savedEnv.house
		Agio.AH.IsBrowse = savedEnv.browse
		Agio.UI.AHFrame.ShowBuyItem = savedEnv.showBuy
		Agio.UI.AHFrame.GetBuyItemId = savedEnv.getBuy
		buyItem = nil
		Agio.AH.Query.GetBrowseItems = savedEnv.getBrowse
		_G.GetTime = savedEnv.getTime
		_G.GameTooltip = savedEnv.tooltip
		Agio.db.uiLanguage = realLang
		_G.CreateFrame, _G.UIParent, _G.GetCursorPosition = savedEnv.create, savedEnv.parent, savedEnv.cursor
		_G.AgioAHFrame, _G.__qbMouseOver, _G.C_Timer = savedEnv.ah, savedEnv.over, savedEnv.timer
		timers = {}
		if not ok then error(err, 0) end
	end
	local function Named(name)
		for i = #created, 1, -1 do
			if created[i]._name == name then
				return created[i]
			end
		end
		return nil
	end

	local function IsUnder(obj, ancestor)
		local p = obj
		while p do
			if p == ancestor then return true end
			p = p._parent
		end
		return false
	end

	Dialog = function()
		for i = #created, 1, -1 do
			local o = created[i]
			if o._name == "AgioThemeDialog" and o:IsShown() then
				return o
			end
		end
		return nil
	end

	local function ButtonIn(root, text)
		for i = #created, 1, -1 do
			local o = created[i]
			if o._kind == "Button" and o:IsShown() and o._label and o._label:GetText() == text and root and IsUnder(o, root) then
				return o
			end
		end
		return nil
	end

	local function Click(btn)
		AssertTrue(btn ~= nil and btn._scripts.OnClick ~= nil, "the control has a click")
		btn._scripts.OnClick(btn, "LeftButton")
	end

	--- A left-button drag on a grip (the title bar or the strip): press at (fromX, fromY), move to (toX, toY), release there.
	local function DragCursor(grab, fromX, fromY, toX, toY)
		cursorX, cursorY = fromX, fromY
		Fire(grab, "OnMouseDown", "LeftButton")
		cursorX, cursorY = toX, toY
		Fire(grab, "OnUpdate")
		Fire(grab, "OnMouseUp", "LeftButton")
	end
	--- A roll step of the window: the OnUpdate of its frame, with the seconds of the step.
	local function Roll(w, seconds)
		Fire(w.frame, "OnUpdate", seconds)
	end

	local function Win()
		local w = Quick.WindowForTests()
		AssertTrue(w ~= nil, "the window is built on the stub frame API")
		return w
	end

	local function CloseWindow()
		local w = Win()
		if w.frame:IsShown() then
			w.frame:Hide()
			Fire(w.frame, "OnHide")
		end
	end

	local function Reset()
		CloseWindow()
		Theme.Menu.Hide()
		local dlg = Dialog()
		if dlg then dlg:Cancel() end
		Agio.db.shoppingLists = {}
		Agio.db.windowLayout = {}
		Agio.db.uiLanguage = "es"
		Transfer.ClearUndo()
		now = 1000
		local telas = Model.CreateList("Telas")
		Model.AddItem(telas, 2592)
		local seda = Model.CreateGroup(telas, "Seda", { strict = true })
		Model.AddItem(seda, 14047)
		Model.CreateList("Botas")
		Agio.db.windowLayout.quickList = { activeList = telas.id }
		return telas
	end

	local function Menus()
		return Theme.Menu.Active()
	end

	local function MenuRow(label)
		local menu = Menus()
		if not menu or not menu:IsShown() then return nil end
		for i = 1, #(menu._rows or {}) do
			local row = menu._rows[i]
			if row:IsShown() and row._label and row._label:GetText() == label and row._scripts.OnClick ~= nil then
				return row
			end
		end
		return nil
	end

	local function MenuClick(label)
		local row = MenuRow(label)
		AssertTrue(row ~= nil, "menu row: " .. label)
		local script = row._scripts.OnClick
		if type(script) == "table" then
			script[1](row)
		else
			script(row)
		end
	end

	local function RowOf(w, id, kind)
		for i = 1, #w.rows do
			local e = w.rows[i]._entry
			if e and e.id == id and (kind == nil or e.kind == kind) then
				return w.rows[i]
			end
		end
		return nil
	end

	local function SectionOf(w, node)
		for i = 1, #w.sections do
			if w.sections[i]._node == node then
				return w.sections[i]
			end
		end
		return nil
	end

	local function SectionNamed(w, name)
		for i = 1, #w.sections do
			if w.sections[i]._node and w.sections[i]._node.name == name then
				return w.sections[i]
			end
		end
		return nil
	end

	local function Enter(btn)
		_G.__qbMouseOver = btn
		Fire(btn, "OnEnter")
	end

	local function Leave(btn)
		_G.__qbMouseOver = nil
		Fire(btn, "OnLeave")
	end

	local function OpenLists()
		local w = Win()
		Click(w.listsBtn)
		return w
	end

	local function PickList(node)
		local w = OpenLists()
		MenuClick(T("list_count", Model.LabelOf(node), (function()
			local n = #node.items
			for i = 1, #node.groups do n = n + #node.groups[i].items end
			return n
		end)()))
		return w
	end

	local function AnswerPrompt(value, useEnter)
		local dlg = Dialog()
		AssertTrue(dlg ~= nil and dlg.input ~= nil, "the name dialog is shown with an input")
		dlg.input:SetText(value or "")
		if useEnter then
			Fire(dlg.input, "OnEnterPressed")
		else
			Click(dlg.okButton)
		end
	end

	local function AnswerConfirm()
		local dlg = Dialog()
		AssertTrue(dlg ~= nil, "a confirmation dialog is shown")
		Click(dlg.okButton)
	end

	-- The inline name of "Nuevo grupo": a field on the line, with the focus. TypeName sets the text the way the client
	-- reports a typed one (OnTextChanged with userInput); Enter creates it, Blur is the focus lost, Escape closes it.
	local function GroupField()
		local field = Quick.NewGroupFieldForTests()
		AssertTrue(field ~= nil and field:IsShown(), "the inline name field is open")
		return field
	end
	local function FieldOpen()
		local field = Quick.NewGroupFieldForTests()
		return field ~= nil and field:IsShown()
	end
	local function TypeName(value, useEnter)
		local field = GroupField()
		field:SetText(value or "")
		Fire(field, "OnTextChanged", true)
		if useEnter then
			Fire(field, "OnEnterPressed")
		end
	end
	local function Blur(field)
		field._focused = false
		Fire(field, "OnEditFocusLost")
	end
	-- The "Nuevo grupo" line as drawn now, nil when a field takes its place or the list has none.
	local function ShownLine(w)
		for i = 1, #w.rows do
			local row = w.rows[i]
			if row:IsShown() and row._entry and row._entry.kind == "newgroup" then
				return row
			end
		end
		return nil
	end
	local function GroupCount(node)
		return #node.groups
	end

	-- ---------------------------------------------------------------------------
	-- Docking, size, close and persistence
	-- ---------------------------------------------------------------------------

	Test("Buy list docking: always left or right of the AH, gap 4, width 300-460, height follows AH, closes with it, no close button", function()
		Env(function()
			local telas = Reset()
			local ah = NewObj("Frame", "AH")
			ah._w, ah._h, ah._l, ah._r, ah._t, ah._b = 1120, 680, 400, 1520, 800, 120
			_G.AgioAHFrame = ah
			Quick.Show()
			local w = Win()
			local frame = w.frame
			AssertEq(w.dockSide, "right", "docked to the right by default")
			local a = PointOf(frame, "TOPLEFT")
			AssertEq(a.rel, ah, "anchored to the Auction House")
			AssertEq(a.x, 4, "gap of 4 px to the AH")
			AssertEq(frame:GetHeight(), 680, "height follows the AH")
			AssertEq(frame:GetWidth(), 340, "default width 340")
			AssertEq(frame._bounds[1], 300, "minimum width 300")
			AssertEq(frame._bounds[3], 460, "maximum width 460")
			AssertEq(frame._bounds[2], 680, "minimum height is the AH height")
			AssertEq(frame._bounds[4], 680, "maximum height is the AH height")
			AssertEq(w.closeButton:IsShown(), false, "no close button: only the Auction House closes the window")
			-- A drag by the title bar to the left half of the Auction House docks it there, with no toast.
			WithToasts(function(toasts)
				DragCursor(w.titleBar, 1100, 300, 500, 300)
				w = Win()
				AssertEq(w.dockSide, "left", "docked to the left now")
				local p = PointOf(frame, "TOPRIGHT")
				AssertEq(p.rel, ah, "anchored to the AH left edge")
				AssertEq(p.x, -4, "4 px gap on the left")
				AssertEq(#toasts, 0, "no toast: the highlight shows the side")
				AssertEq(w.minimiseBtn._tooltip, T("tip_minimise"), "the chevron's tooltip says it folds the window")
				AssertEq(Agio.db.windowLayout.quickList.dockSide, "left", "the side is saved")
			end)
			-- Follows a resize of the AH and closes with it.
			ah._h, ah._b = 760, 40
			Fire(ah, "OnSizeChanged")
			AssertEq(frame:GetHeight(), 760, "height follows the AH after a resize")
			CloseWindow()
			Quick.Show()
			ah._h = 600
			Fire(ah, "OnSizeChanged")
			AssertEq(Quick.WindowForTests().frame:GetHeight(), 600, "height follows it on a new show too")
			Fire(ah, "OnHide")
			AssertEq(Quick.IsShown(), false, "the window closes with the Auction House")
			-- The width is clamped to 300-460 when restored, and the saved active list id picks the list.
			local renamed = Model.CreateList("Nueva")
			Model.RenameNode(renamed, "Telas nuevas")
			Agio.db.windowLayout.quickList = { activeList = telas.id, w = 900, dockSide = "right" }
			Quick.Show()
			w = Win()
			AssertEq(w.frame:GetWidth(), 460, "a saved width above the maximum is clamped")
			AssertEq(w.activeList, telas, "the active list is restored by its stable id, not by name")
			AssertEq(Agio.db.windowLayout.quickList.activeList, telas.id, "the saved active list is the stable id")
			Agio.db.windowLayout.quickList.w = 100
			CloseWindow()
			Quick.Show()
			AssertEq(Win().frame:GetWidth(), 300, "a saved width below the minimum is clamped")
			-- Favorites is persisted by its fixed id.
			PickList(Model.FavoriteList())
			AssertEq(Agio.db.windowLayout.quickList.activeList, "favorites", "Favorites is saved by its fixed id")
			Agio.db.uiLanguage = "en"
			-- At the default width the title fits next to the logo, the star and the Listas menu.
			Agio.db.windowLayout.quickList.w = 340
			CloseWindow()
			Quick.Show()
			AssertEq(Win().listName:GetText(), "Favorites" or Model.LabelOf(Model.FavoriteList()), "the title uses the translated label")
			CloseWindow()
		end)
	end)

	Test("Buy list browse mode: no close button, and refresh is refused with a toast", function()
		Env(function()
			Reset()
			Quick.Show()
			Agio.AH.IsBrowse = function() return true end
			Quick.ApplyBrowseMode()
			WithToasts(function(toasts)
				Click(Win().refresh)
				AssertTrue(toasts[#toasts] ~= nil, "a toast explains the refusal")
				AssertEq(toasts[#toasts].text, T("refresh_refused_browse"), "no auction house toast")
			end)
			AssertEq(Win().closeButton:IsShown(), false, "no close button in browse mode either")
			-- Only the Auction House window closing takes the list away (AHFrame calls CloseWithWindow).
			Quick.CloseWithWindow()
			AssertEq(Quick.IsShown(), false, "the Auction House window closing closes the list")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Title bar and Listas menu
	-- ---------------------------------------------------------------------------

	Test("Buy list title bar: active list with star for Favorites, minimise chevron, one Listas menu and no footer controls", function()
		Env(function()
			Reset()
			PickList(Model.FavoriteList())
			Quick.Show()
			local w = Win()
			AssertEq(w.listName:GetText(), Model.LabelOf(Model.FavoriteList()), "the title shows the active list name")
			AssertTrue(w.titleStar:IsShown(), "Favorites shows the star in the title bar")
			PickList(Model.GetLists()[2])
			w = Win()
			AssertEq(w.listName:GetText(), "Telas", "switching the list updates the title")
			AssertEq(w.titleStar:IsShown(), false, "no star for a normal list")
			Click(w.listsBtn)
			local menu = Menus()
			AssertTrue(menu and menu:IsShown(), "the Listas menu opens")
			AssertTrue(MenuRow(T("list_count", "Telas", 2)) ~= nil, "the active list row with its count")
			AssertTrue(MenuRow(T("menu_new_list")) ~= nil, "Nueva lista")
			AssertTrue(MenuRow(T("menu_rename_list")) ~= nil, "Renombrar for a normal list")
			AssertTrue(MenuRow(T("menu_new_group")) ~= nil, "Nuevo grupo")
			AssertTrue(MenuRow(T("menu_edit_text")) ~= nil, "Editar como texto")
			AssertTrue(MenuRow(T("menu_delete_list")) ~= nil, "Borrar la lista for a normal list")
			AssertEq(MenuRow(T("menu_undo", "x")), nil, "no undo row when nothing was edited")
			-- Favorites hides Rename and Delete.
			PickList(Model.FavoriteList())
			Click(Win().listsBtn)
			AssertEq(MenuRow(T("menu_rename_list")), nil, "Favorites cannot be renamed")
			AssertEq(MenuRow(T("menu_delete_list")), nil, "Favorites cannot be deleted")
			AssertTrue(MenuRow(T("menu_edit_text")) ~= nil, "Favorites can be edited as text")
			AssertTrue(MenuRow(T("menu_new_group")) ~= nil, "Favorites can have groups")
		end)
	end)

	Test("Buy list menu actions: new list, rename, new group, rename/delete group and delete list with one-click undo", function()
		Env(function(toasts)
			local telas = Reset()
			Quick.Show()
			-- New list via the name dialog (Enter confirms).
			OpenLists()
			MenuClick(T("menu_new_list"))
			AnswerPrompt("Gemas", true)
			local nuevas = Win().activeList
			AssertEq(nuevas.name, "Gemas", "the new list is active")
			AssertEq(Win().listName:GetText(), "Gemas", "the title shows it")
			-- Undo one click without confirmation.
			OpenLists()
			MenuClick(T("menu_undo", T("undo_new_list", "Gemas")))
			AssertEq(Dialog(), nil, "undo has no confirmation dialog")
			AssertEq(#Model.GetLists(), 3, "the created list is gone")
			local current = Model.GetListById(telas.id)
			AssertEq(current.id, telas.id, "the active list is restored by its id")
			AssertEq(current.name, "Telas", "with its name")
			-- Rename the active list; a duplicate name is refused and the dialog reopens.
			PickList(current)
			OpenLists()
			MenuClick(T("menu_rename_list"))
			AnswerPrompt("Botas", false)
			AssertTrue(Dialog() ~= nil, "the name dialog reopens after a duplicate")
			AnswerPrompt("Telas refinadas", true)
			AssertEq(current.name, "Telas refinadas", "the list is renamed")
			AssertEq(Win().listName:GetText():sub(1, 10), "Telas refi", "the title follows, cut to its room")
			-- New group (typed inline, Enter) and rename it.
			OpenLists()
			MenuClick(T("menu_new_group"))
			AssertEq(Dialog(), nil, "the lists menu opens the inline name, not a dialog")
			TypeName("Lino", true)
			local lino = nil
			for _, g in ipairs(current.groups) do
				if g.name == "Lino" then lino = g end
			end
			AssertTrue(lino ~= nil, "the group exists")
			local seda = nil
			for _, g in ipairs(current.groups) do
				if g.name == "Seda" then seda = g end
			end
			local sec = SectionOf(Win(), seda)
			AssertTrue(sec ~= nil, "the group header is drawn")
			Enter(sec)
			Click(sec._more)
			MenuClick(T("menu_group_rename"))
			AnswerPrompt("Sedas", true)
			AssertEq(seda.name, "Sedas", "the group is renamed")
			-- Delete the group: its item stays in the list root, immediate, with a toast.
			sec = SectionNamed(Win(), "Sedas")
			Enter(sec)
			Click(sec._more)
			MenuClick(T("menu_group_delete"))
			AssertEq(Dialog(), nil, "deleting a group has no confirmation")
			AssertTrue(Model.HasItem(current, 14047), "the item moved to the list root")
			AssertEq(#current.groups, 1, "the group is gone")
			-- Delete the list: confirmation dialog, active falls back to Favorites, undo restores it.
			OpenLists()
			MenuClick(T("menu_delete_list"))
			AnswerConfirm()
			AssertEq(Win().activeList, Model.FavoriteList(), "deleting the active list selects Favorites")
			OpenLists()
			MenuClick(T("menu_undo", T("undo_delete_list", "Telas refinadas")))
			AssertEq(#Model.GetLists(), 3, "the deleted list is restored")
			AssertEq(Win().activeList.name, "Telas refinadas", "and active again")
		end)
	end)

	Test("Buy lists: undo of a ready-made list's deletion brings back the player's list after it was loaded again (#260)", function()
		Env(function()
			Reset()
			local db, Prebuilt = Agio.db, Agio.PrebuiltLists
			local saved = db.shoppingListPresets
			db.shoppingListPresets = nil
			local ok, err = pcall(function()
				Prebuilt.ApplySelection(db, { dungeon_healer = true })
				local list = Prebuilt.FindList(db, "dungeon_healer")
				local total = #list.items
				Model.RemoveItemEverywhere(list, list.items[1].id)
				Quick.SetActiveList(list.id)
				OpenLists()
				MenuClick(T("menu_delete_list"))
				AnswerConfirm()
				Prebuilt.Import(db, { "dungeon_healer" })
				Agio.MODULES.BuyListsTransfer.PreserveInUndo({ list.id })
				OpenLists()
				MenuClick(T("menu_undo", T("undo_delete_list", Model.LabelOf(list))))
				Model.GetLists()
				AssertEq(#Prebuilt.FindList(db, "dungeon_healer").items, total - 1, "without the item the player had removed")
			end)
			db.shoppingListPresets = saved
			if not ok then error(err, 0) end
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Search, suggestions, order and status
	-- ---------------------------------------------------------------------------

	Test("Buy list search: one search filters with ItemMatch, suggestions show up to 5 not in root+groups, Enter adds the first and clears", function()
		Env(function(toasts)
			local telas = Reset()
			Model.AddItem(telas, 3001) -- already in the list root: must not be suggested
			local seda = nil
			for _, g in ipairs(telas.groups) do if g.name == "Seda" then seda = g end end
			Model.AddItem(seda, 3002) -- already in a group: must not be suggested either
			Quick.Show()
			local w = Win()
			local box = w.search
			AssertEq(box._twSearchTip, Agio.Strings.T("quickbuy", "search_tip"), "the search tooltip says that items of the list are not suggested")
			box:SetText("lino")
			Fire(box, "OnTextChanged", true)
			w = Win()
			-- Items matching "lino" not in root+groups: 3003, 3004, 3005 (seda 3006 does not match). 3001 and 3002 are excluded.
			AssertTrue(w.suggestions:IsShown(), "the suggestions box shows")
			AssertEq(w.suggestionHeader:GetText(), T("suggest_header", "Telas"), "the header names the active list")
			local visible = 0
			for i = 1, #w.suggestionRows do
				if w.suggestionRows[i]:IsShown() then
					visible = visible + 1
					local id = w.suggestionRows[i]._hit.id
					AssertTrue(id ~= 3001 and id ~= 3002, "an item already in root or group is not suggested")
				end
			end
			-- The pool is internal; the entries show the suggestions count through the box height.
			AssertTrue(w.suggestions._height > 0, "the suggestions box has a height")
			-- Filtered rows only show matching items; the group is open while searching.
			local names = {}
			for i = 1, #w.rows do
				local e = w.rows[i]._entry
				if e and (e.kind == "item" or e.kind == "term") then names[#names + 1] = e.name end
			end
			-- Enter adds the first suggestion by name order (Hilo de lino: Lino basto and Lino fino are already in the list).
			local first = "Hilo de lino"
			Fire(box, "OnEnterPressed")
			AssertTrue(Model.HasItem(telas, 3004), "Enter adds the first suggestion: " .. first)
			AssertEq(box:GetText(), "", "adding clears the search")
			AssertEq(Win().suggestions:IsShown(), false, "the suggestions box hides")
			AssertEq(#Win().rows > 0, true, "the list is drawn again")
			-- A suggestion click adds and clears too; a max of 5 suggestions (all 6 "lino" items: 3001, 3002 in list, 3003 now in list; only 3004,3005,3006=>3 matching), use "a" query to check limit.
			box:SetText("a")
			Fire(box, "OnTextChanged", true)
			local shown = {}
			for i = 1, #Win().suggestionRows do
				if Win().suggestionRows[i]:IsShown() then shown[#shown + 1] = Win().suggestionRows[i] end
			end
			AssertTrue(#shown <= 5, "at most 5 suggestions")
			if #shown > 0 then
				local id = shown[1]._hit.id
				Click(shown[1])
				AssertTrue(Model.HasItem(telas, id), "the clicked suggestion is added to the root")
				AssertEq(box:GetText(), "", "adding clears the search")
			end
		end)
	end)

	Test("Buy list search empty text: points to suggestions when shown, says none otherwise, hidden when search is empty", function()
		Env(function()
			Reset()
			Quick.Show()
			local w = Win()
			local box = w.search
			AssertEq(w.empty:IsShown(), false, "empty search box on a non-empty list shows neither text")
			box:SetText("Rollo")
			Fire(box, "OnTextChanged", true)
			w = Win()
			AssertTrue(w.suggestions:IsShown(), "suggestions show for an item not in the list")
			AssertTrue(w.empty:IsShown(), "empty text shows when no row of the list matches")
			AssertEq(w.emptyText:GetText(), T("search_not_in_list"), "points to the suggestions")
			box:SetText("zzzzzz")
			Fire(box, "OnTextChanged", true)
			w = Win()
			AssertEq(w.suggestions:IsShown(), false, "no suggestions for an unknown query")
			AssertTrue(w.empty:IsShown(), "empty text shows when nothing matches")
			AssertEq(w.emptyText:GetText(), T("search_none"), "old text shows when there are no suggestions")
			box:SetText("")
			Fire(box, "OnTextChanged", true)
			w = Win()
			AssertEq(w.empty:IsShown(), false, "clearing the search hides the empty text")
		end)
	end)

	Test("Buy list order and count: N objects, order picker Manual/Nombre/Precio/% del mercado, manual keeps stored order", function()
		Env(function()
			local telas = Reset()
			Model.AddItem(telas, 2589) -- Linen Bolt price 2000 market 2500 = 80%
			Model.AddItem(telas, 2770) -- Copper Ore price 1500 market 2000 = 75%
			Quick.Show()
			local w = Win()
			AssertEq(w.countLabel:GetText(), T("count_many", 4), "N objetos counts root and groups")
			AssertEq(w.orderBtn._label:GetText(), OT("order_manual"), "Manual is the default")
			local function RootOrder()
				local out = {}
				for i = 1, #w.rows do
					local e = w.rows[i]._entry
					if e and e.kind == "item" and e.container == telas then out[#out + 1] = e.id end
				end
				return table.concat(out, ",")
			end
			AssertEq(RootOrder(), "2592,2589,2770", "manual keeps the stored order")
			Click(w.orderBtn)
			AssertTrue(Menus() and Menus():IsShown(), "the order menu opens")
			for _, key in ipairs({ "order_manual", "order_name", "order_price", "order_mkt" }) do
				AssertTrue(MenuRow(OT(key)) ~= nil, "order option " .. key)
			end
			MenuClick(OT("order_name"))
			w = Win()
			AssertEq(w.orderBtn._label:GetText(), OT("order_name"), "the picker shows Nombre")
			AssertEq(RootOrder(), "2770,2589,2592", "Nombre sorts by name: Copper Ore, Linen Bolt, Wool Cloth")
			Click(w.orderBtn); MenuClick(OT("order_price"))
			w = Win()
			AssertEq(RootOrder(), "2592,2770,2589", "Precio sorts ascending")
			AssertEq(Agio.db.windowLayout.quickList.order, "price", "the chosen order is saved in the layout")
			Click(w.orderBtn); MenuClick(OT("order_mkt"))
			w = Win()
			-- ratios: 2592 800/1000=80, 2589 2000/2500=80, 2770 1500/2000=75 -> 2770 first, tie keeps stored order 2592,2589
			AssertEq(RootOrder(), "2770,2592,2589", "% del mercado sorts by ratio")
			AssertEq(Agio.db.windowLayout.quickList.order, "mkt", "the last order is saved")
			Click(w.orderBtn); MenuClick(OT("order_manual"))
			AssertEq(Win().orderBtn._label:GetText(), OT("order_manual"), "back to Manual")
			AssertEq(RootOrder(), "2592,2589,2770", "Manual keeps stored order again")
			AssertEq(Agio.db.windowLayout.quickList.order, "", "choosing Manual saves the empty order too")
			Agio.db.windowLayout.quickList.order = "price"
			CloseWindow()
			Quick.Show()
			AssertEq(Win().orderBtn._label:GetText(), OT("order_price"), "the saved order is restored on the next open")
			Agio.db.windowLayout.quickList.order = "bogus"
			CloseWindow()
			Quick.Show()
			AssertEq(Win().orderBtn._label:GetText(), OT("order_manual"), "an unknown saved order reads as Manual")
		end)
	end)

	Test("Buy list status: last scan text, progress x of y, updated now and prices from N min ago; empty list refresh toast", function()
		Env(function(toasts)
			local telas = Reset()
			Quick.Show()
			local w = Win()
			-- On open the fake refresh is running after 0 of N.
			AssertEq(w.status:GetText(), T("refresh_progress", 0, #fakeRefresh.entries), "progress text while refreshing")
			fakeDeps.onProgress(2, #fakeRefresh.entries)
			AssertEq(Win().status:GetText(), T("refresh_progress", 2, #fakeRefresh.entries), "progress updates with done of total")
			now = 1000
			fakeDeps.onStop("done")
			AssertEq(Win().status:GetText(), T("status_now"), "prices updated now")
			now = 1000 + 5 * 60
			Win().frame:SetHeight(650) -- triggers a redraw
			Fire(Win().frame, "OnSizeChanged")
			AssertEq(Win().status:GetText(), T("status_minutes", 5), "prices from 5 min ago")
			-- New list empty -> refresh button toast, no call to StartWhenFree.
			local empty = Model.CreateList("Vacía")
			PickList(empty)
			local before = fakeRefresh.startedCount or 0
			local oldStart = fakeRefresh.StartWhenFree
			local calls = 0
			fakeRefresh.StartWhenFree = function(self, ...)
				calls = calls + 1
				return oldStart(self, ...)
			end
			Click(Win().refresh)
			AssertEq(calls, 0, "no refresh started for an empty list")
			AssertTrue(toasts[#toasts] and toasts[#toasts].text == T("refresh_empty"), "an empty list refresh shows its toast")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Rows, menus, highlight, groups and unresolved
	-- ---------------------------------------------------------------------------

	Test("Buy list rows: hover ⋯ menu moves, searches and removes; row click loads the Buy tab and the highlight follows it", function()
		Env(function(toasts)
			local telas = Reset()
			Quick.Show()
			local w = Win()
			local row = RowOf(w, 2592)
			AssertTrue(row ~= nil, "the item row is drawn")
			AssertEq(row._more:IsShown(), false, "the ⋯ button is hidden at rest")
			Enter(row)
			AssertEq(row._more:IsShown(), true, "the ⋯ button shows on hover")
			AssertEq(_G.GameTooltip.shown, true, "hovering a row shows the item tooltip")
			AssertEq(_G.GameTooltip.itemID, 2592, "for the row's item")
			Click(row)
			AssertEq(quickEnv.lastShownId, 2592, "a row click shows the item in the Buy tab")
			AssertEq(Quick.CurrentItemIdForTests(), 2592, "the row is the current one")
			-- The highlight is the row's selected state (OfferGrid.PaintListRow paints the tint from it).
			AssertEq(RowOf(Win(), 2592)._listSelected, true, "the current row is highlighted")
			-- Another selection in the Buy tab moves the highlight too.
			if Agio.Events and Agio.Events.Emit then
				BuySelect(14047)
			end
			AssertEq(Quick.CurrentItemIdForTests(), 14047, "the highlight follows the Buy tab selection")
			AssertEq(RowOf(Win(), 14047)._listSelected, true, "the row of the selected item is highlighted")
			AssertEq(RowOf(Win(), 2592)._listSelected, false, "the previous row is no longer highlighted")
			-- Row menu: move to Seda, then Sin grupo.
			row = RowOf(w, 2592)
			Enter(row)
			Click(row._more)
			AssertTrue(MenuRow(T("menu_find_ah")) ~= nil, "Buscar en la subasta in the row menu")
			AssertTrue(MenuRow(T("menu_remove")) ~= nil, "Quitar de la lista in the row menu")
			local seda = nil
			for _, g in ipairs(telas.groups) do if g.name == "Seda" then seda = g end end
			MenuClick(Model.LabelOf(seda))
			AssertEq(Model.HasItem(seda, 2592), true, "the item moved to the group")
			AssertEq(Model.HasItem(telas, 2592), false, "and left the root")
			AssertEq(#toasts >= 1, true, "moving shows a toast")
			row = RowOf(Win(), 2592)
			Enter(row)
			Click(row._more)
			AssertTrue(MenuRow(T("menu_no_group")) ~= nil, "Sin grupo is offered for an item in a group")
			MenuClick(T("menu_no_group"))
			AssertEq(Model.HasItem(telas, 2592), true, "the item moved back to the root")
			-- Removing an item takes it out of root and groups and is undoable.
			Model.AddItem(seda, 2592)
			w = Win()
			row = RowOf(w, 2592)
			Enter(row)
			Click(row._more)
			MenuClick(T("menu_remove"))
			AssertEq(Model.ListHasItem(telas, 2592), false, "removed from the whole list")
			OpenLists()
			AssertTrue(MenuRow(T("menu_undo", T("undo_remove_item", "Wool Cloth"))) ~= nil, "the removal is undoable")
			MenuClick(T("menu_undo", T("undo_remove_item", "Wool Cloth")))
			AssertEq(Model.ListHasItem(Model.GetListById(telas.id), 2592), true, "undo brings it back")
		end)
	end)

	Test("Buy list new group line: the last line of the list, one only, under the empty text, hidden by a search, and it asks the name", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			local function NewGroupRows()
				local out, last = {}, nil
				for i = 1, #Win().rows do
					local row = Win().rows[i]
					if row:IsShown() and row._entry then
						if row._entry.kind == "newgroup" then out[#out + 1] = row end
						if not last or row._entry.y > last._entry.y then last = row end
					end
				end
				return out, last
			end
			local found, last = NewGroupRows()
			AssertEq(#found, 1, "one line adds a group")
			AssertTrue(found[1] == last, "it is the last line of the list")
			AssertEq(found[1]._name:GetText(), T("menu_new_group"), "it reads Nuevo grupo")
			AssertTrue(found[1]._plus:IsShown(), "with the plus icon")
			AssertEq(ButtonIn(Win().frame, T("menu_new_group")), nil, "no Nuevo grupo button covers the window")
			Click(found[1])
			AssertEq(Dialog(), nil, "a click opens the inline name, not a dialog")
			AssertTrue(GroupField()._focused == true, "with the focus")
			Fire(GroupField(), "OnEscapePressed")
			-- An empty list shows its text first and the line under it.
			PickList(Model.CreateList("Sin nada", { strict = true }))
			AssertTrue(Win().empty:IsShown(), "the empty text shows")
			found = NewGroupRows()
			AssertEq(#found, 1, "the empty list has the line too")
			AssertTrue(found[1]._entry.y > 0, "under the empty text")
			PickList(Model.GetListById(Model.FAVORITES_ID))
			AssertEq(#NewGroupRows(), 0, "Favorites has no such line")
		end)
	end)

	Test("Buy list groups: collapsible chevron, small caps header with count, empty group text, unresolved group and rows", function()
		Env(function()
			local telas = Reset()
			Model.KeepUnresolved(telas, Model.TermRecord("texto raro"))
			local vacio = Model.CreateGroup(telas, "Vacío", { strict = true })
			Quick.Show()
			local w = Win()
			local seda = nil
			for _, g in ipairs(telas.groups) do if g.name == "Seda" then seda = g end end
			local sec = SectionOf(w, seda)
			AssertTrue(sec ~= nil, "the group has a header")
			AssertEq(sec._label:GetText(), Text.Upper("Seda"), "the name is in small caps")
			AssertEq(sec._count:GetText(), "1", "with its count")
			AssertTrue(RowOf(w, 14047) ~= nil, "its item is drawn while open")
			Click(sec)
			AssertEq(RowOf(Win(), 14047), nil, "clicking the header collapses the group")
			local emptySec = SectionOf(Win(), vacio)
			AssertTrue(emptySec ~= nil, "the empty group has its header")
			AssertEq(Win().empty:IsShown(), false, "the empty group does not show the list-empty text")
			local hasEmpty = false
			for i = 1, #Win().rows do
				local e = Win().rows[i]._entry
				if e and e.kind == "empty" and e.textKey == "group_empty" then hasEmpty = true end
			end
			AssertTrue(hasEmpty, "an open empty group shows its empty text")
			-- Unresolved group: no chevron, no menu, warn styling, its row shows ? / italic / dash and only Quitar.
			local unres = Model.UnresolvedGroup(telas, false)
			local uSec = SectionNamed(Win(), Model.LabelOf(unres))
			AssertTrue(uSec ~= nil, "the unresolved group header is drawn")
			AssertEq(uSec._kind, "unresolved", "it is the unresolved section")
			AssertEq(uSec._chev:IsShown(), false, "no chevron")
			Enter(uSec)
			AssertEq(uSec._more:IsShown(), false, "no group actions for the unresolved group")
			local termRow = nil
			for i = 1, #Win().rows do
				local e = Win().rows[i]._entry
				if e and e.kind == "term" then termRow = Win().rows[i] end
			end
			AssertTrue(termRow ~= nil, "the unresolved text has a row")
			AssertEq(termRow._q:GetText(), "?", "a ? icon")
			AssertEq(termRow._q:IsShown(), true, "shown")
			AssertTrue(termRow._name._fontFlags == "ITALIC", "its text is italic")
			AssertEq(termRow._price:GetText(), "—", "price is a dash")
			AssertEq(termRow._price:IsShown(), true, "price shown")
			Enter(termRow)
			Click(termRow._more)
			AssertTrue(MenuRow(T("menu_remove")) ~= nil, "only Quitar de la lista is offered")
			AssertEq(MenuRow(T("menu_find_ah")), nil, "no search in AH for an unresolved text")
			MenuClick(T("menu_remove"))
			AssertEq(#unres.items, 0, "the unresolved text is removed")
			AssertEq(SectionNamed(Win(), Model.LabelOf(unres)), nil, "the empty unresolved group is not drawn")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Editar como texto
	-- ---------------------------------------------------------------------------

	Test("Buy list Editar como texto: note, Copiar, Importar como nueva with (2), Guardar with summary and stale guard", function()
		Env(function(toasts)
			local telas = Reset()
			Quick.Show()
			OpenLists()
			MenuClick(T("menu_edit_text"))
			local dlg = Dialog()
			AssertTrue(dlg ~= nil, "the text dialog is open")
			AssertEq(dlg.title:GetText(), T("menu_edit_text"), "its title")
			AssertTrue(dlg.bodyText ~= nil, "it carries the note")
			AssertEq(dlg.bodyText:GetText(), T("edit_note"), "the note text is the prototype's")
			AssertTrue(dlg.text ~= nil and dlg.text:IsShown(), "the text area is shown")
			local decoded = Agio.Json.Decode(dlg:GetText())
			AssertEq(decoded.lists[1].name, "Telas", "the active list is exported in the text area")
			-- Copiar selects all, focuses and says Ctrl+C (D12).
			local copyBtn = ButtonIn(dlg.box, T("btn_copy"))
			AssertTrue(copyBtn ~= nil, "Copiar button")
			Click(copyBtn)
			AssertTrue(dlg.text._highlighted == true, "Copiar selects the text")
			AssertTrue(dlg.text._focused == true, "and focuses the box")
			AssertTrue(toasts[#toasts] and toasts[#toasts].text == T("copied_select"), "the D12 toast")
			AssertTrue(Dialog() == dlg, "Copiar keeps the dialog open")
			-- Importar como nueva from pasted text with the same name -> (2), closes the dialog and selects it.
			local importBtn = ButtonIn(dlg.box, T("btn_import_new"))
			AssertTrue(importBtn ~= nil, "Importar como nueva button")
			dlg.text:SetText('{"format":"agio-lists","version":1,"lists":[{"name":"Telas","items":[{"id":2770}]}]}')
			Click(importBtn)
			AssertEq(Dialog(), nil, "importing closes the dialog")
			AssertEq(Win().activeList.name, "Telas (2)", "a repeated name takes (2)")
			AssertEq(Win().activeList.items[1].id, 2770, "its item is there")
			-- Save an edit: first a bad JSON keeps the editor open with the text; then a valid edit asks summary and applies.
			local telas2 = Win().activeList
			OpenLists()
			MenuClick(T("menu_edit_text"))
			dlg = Dialog()
			dlg.text:SetText("{ nope")
			Click(dlg.okButton)
			AssertTrue(Dialog() ~= nil, "invalid JSON reopens the editor")
			local reopened = Dialog()
			AssertEq(reopened:GetText(), "{ nope", "keeping the typed text")
			reopened.text:SetText('{"format":"agio-lists","version":1,"lists":[{"name":"Telas renombrada","items":[{"id":2589,"want":3}]}]}')
			Click(reopened.okButton)
			local confirm = Dialog()
			AssertTrue(confirm ~= nil, "the summary confirmation dialog opens")
			AssertTrue(confirm.bodyText:GetText() == T("edit_confirm", 1, 1, 0), "summary counts added, removed and unresolved")
			Click(confirm.okButton)
			AssertEq(telas2.name, "Telas renombrada", "the list takes the new name")
			AssertEq(Model.HasItem(telas2, 2589), true, "and its new item")
			AssertEq(Model.HasItem(telas2, 2770), false, "the old item is gone")
			AssertEq(telas2.id, Win().activeList.id, "the list keeps its identity")
			-- Stale-content guard: the list changes between opening the dialog and confirming the summary.
			OpenLists()
			MenuClick(T("menu_edit_text"))
			dlg = Dialog()
			dlg.text:SetText('{"format":"agio-lists","version":1,"lists":[{"name":"Telas renombrada","items":[]}]}')
			Click(dlg.okButton)
			confirm = Dialog()
			AssertTrue(confirm ~= nil, "summary dialog")
			Model.AddItem(telas2, 14047) -- external change while confirming
			Click(confirm.okButton)
			AssertEq(Model.HasItem(telas2, 14047), true, "the stale edit did not overwrite the newer content")
			AssertTrue(toasts[#toasts] and toasts[#toasts].text == T("edit_stale"), "the stale toast warns")
			-- Favorites edit ignores the name in the text.
			PickList(Model.FavoriteList())
			OpenLists()
			MenuClick(T("menu_edit_text"))
			dlg = Dialog()
			dlg.text:SetText('{"format":"agio-lists","version":1,"lists":[{"name":"Otro nombre","items":[{"id":3001}]}]}')
			Click(dlg.okButton)
			confirm = Dialog()
			AssertTrue(confirm ~= nil, "summary dialog for Favorites")
			Click(confirm.okButton)
			AssertEq(Model.LabelOf(Model.FavoriteList()), Agio.Strings.T("ahlists", "favorites"), "Favorites keeps its label")
			AssertEq(Model.HasItem(Model.FavoriteList(), 3001), true, "its content is replaced")
			AssertEq(Model.FavoriteList().name, nil, "no saved name")
		end)
	end)

	-- Restore the real refresh constructor after the window has been built with the fake run.
	PriceRefresh.New = realNew

	-- ---------------------------------------------------------------------------
	-- Added with the redesign fix: undo, refresh scope, hover, italic, sort, dock
	-- ---------------------------------------------------------------------------

	Test("Quick list undo: a refused move leaves no Deshacer entry; an accepted move does", function()
		Env(function(toasts)
			local telas = Reset()
			local seda = nil
			for _, g in ipairs(telas.groups) do
				if g.name == "Seda" then seda = g end
			end
			Model.AddItem(seda, 2592) -- already in the group: a move there is refused
			Quick.Show()
			local row = RowOf(Win(), 2592)
			AssertTrue(row ~= nil and row._entry.container == telas, "the item sits in the list root")
			Enter(row)
			Click(row._more)
			MenuClick(Model.LabelOf(seda))
			AssertEq(Model.HasItem(telas, 2592), true, "the move is refused: the item stays in the root")
			AssertEq(Transfer.CanUndo(), false, "a refused move keeps no undo entry")
			AssertTrue(toasts[#toasts] ~= nil and toasts[#toasts].kind == "warn", "the player is told with a warning")
			-- The same move, once the group no longer holds the item, is accepted and can be undone.
			Model.RemoveItem(seda, 2592)
			row = RowOf(Win(), 2592)
			Enter(row)
			Click(row._more)
			MenuClick(Model.LabelOf(seda))
			AssertEq(Model.HasItem(seda, 2592), true, "the accepted move puts the item in the group")
			AssertEq(Transfer.CanUndo(), true, "and it is on the undo stack")
		end)
	end)

	Test("Quick list undo: an undone move puts the item back in its place, and nothing is left to undo", function()
		Env(function()
			local telas = Reset()
			local seda = nil
			for _, g in ipairs(telas.groups) do
				if g.name == "Seda" then seda = g end
			end
			Quick.Show()
			local row = RowOf(Win(), 2592)
			Enter(row)
			Click(row._more)
			MenuClick(Model.LabelOf(seda))
			AssertEq(Model.HasItem(seda, 2592), true, "moved to the group")
			OpenLists()
			MenuClick(T("menu_undo", T("undo_move_item", "Wool Cloth")))
			-- Undo restores a snapshot: the list and group tables are new ones, read them again.
			local restored, restoredSeda = nil, nil
			for _, l in ipairs(Model.GetLists()) do
				if l.id == telas.id then restored = l end
			end
			AssertTrue(restored ~= nil, "the list is still there")
			for _, g in ipairs(restored.groups or {}) do
				if g.name == "Seda" then restoredSeda = g end
			end
			AssertEq(Model.HasItem(restored, 2592), true, "back in the root")
			AssertEq(restoredSeda ~= nil and Model.HasItem(restoredSeda, 2592), false, "and out of the group")
			AssertEq(Transfer.CanUndo(), false, "nothing is left to undo")
		end)
	end)

	Test("Quick list refresh: the refresh covers the active list only, as its tooltip says", function()
		Env(function()
			local telas = Reset()
			local otra = Model.CreateList("Otra")
			Model.AddItem(otra, 2770)
			local realEntries = PriceRefresh.Entries
			local captured = {}
			PriceRefresh.Entries = function(rows, opts)
				captured = rows
				return realEntries(rows, opts)
			end
			local ok, err = pcall(function()
				PickList(telas)
				Click(Win().refresh)
				local ids = {}
				for i = 1, #captured do ids[#ids + 1] = captured[i].id end
				table.sort(ids)
				AssertEq(table.concat(ids, ","), "2592,14047", "the active list's items only: its root and its group")
				PickList(otra)
				Click(Win().refresh)
				ids = {}
				for i = 1, #captured do ids[#ids + 1] = captured[i].id end
				AssertEq(table.concat(ids, ","), "2770", "the other list is refreshed once it is the active one")
			end)
			PriceRefresh.Entries = realEntries
			if not ok then error(err, 0) end
		end)
	end)

	Test("Quick list rows: the empty placeholder of a group never shows the ⋯ button on hover; an item row does", function()
		Env(function()
			local telas = Reset()
			Model.CreateGroup(telas, "Vacío", { strict = true })
			Quick.Show()
			local w = Win()
			local placeholder = nil
			for i = 1, #w.rows do
				local e = w.rows[i]._entry
				if e and e.kind == "empty" then placeholder = w.rows[i] end
			end
			AssertTrue(placeholder ~= nil, "the open empty group draws its placeholder row")
			Enter(placeholder)
			AssertEq(placeholder._more:IsShown(), false, "the placeholder never shows the ⋯ button")
			Leave(placeholder)
			local item = RowOf(w, 2592)
			Enter(item)
			AssertEq(item._more:IsShown(), true, "an item row shows it on hover")
			Leave(item)
		end)
	end)

	Test("Quick list empty group: the text is not cut, it wraps onto a second line, and the row is as high as an item row", function()
		Env(function()
			local telas = Reset()
			Model.CreateGroup(telas, "Vacío", { strict = true })
			Quick.Show()
			local w = Win()
			local placeholder = nil
			for i = 1, #w.rows do
				local e = w.rows[i]._entry
				if e and e.kind == "empty" then placeholder = w.rows[i] end
			end
			AssertTrue(placeholder ~= nil, "the open empty group draws its placeholder row")
			AssertEq(placeholder._name:GetText(), T("group_empty"), "the whole text is drawn, not cut with an ellipsis")
			AssertEq(placeholder._name._wordWrap, true, "the text may wrap to a second line")
			AssertEq(placeholder._entry.h, RowOf(w, 2592)._entry.h, "the row is one item row high, which holds two lines")
		end)
	end)

	Test("Quick list text: an unresolved text is italic and stays italic through a font size change; an item is not", function()
		Env(function()
			local telas = Reset()
			Model.KeepUnresolved(telas, Model.TermRecord("texto raro"))
			Quick.Show()
			local w = Win()
			local term = nil
			for i = 1, #w.rows do
				local e = w.rows[i]._entry
				if e and e.kind == "term" then term = w.rows[i] end
			end
			AssertTrue(term ~= nil, "the unresolved text has a row")
			local item = RowOf(w, 2592)
			AssertEq(term._name._fontFlags, "ITALIC", "the text is italic")
			AssertEq(item._name._fontFlags, "", "an item is not")
			local ok, err = pcall(function()
				Agio.Config.Set("uiFontOffset", 3)
				Text.Refresh()
				AssertEq(term._name._fontFlags, "ITALIC", "still italic after the font size changed")
				AssertEq(term._name._fontSize, 13, "at the new size: the base 10 plus the offset 3")
			end)
			Agio.Config.Set("uiFontOffset", 1)
			Text.Refresh()
			if not ok then error(err, 0) end
		end)
	end)

	Test("Quick list sort: inside each section only; a group keeps its place and the manual order brings back the stored one", function()
		Env(function()
			local telas = Reset()
			local seda = nil
			for _, g in ipairs(telas.groups) do
				if g.name == "Seda" then seda = g end
			end
			Model.AddItem(telas, 2770) -- Copper Ore, after Wool Cloth in the stored order
			Model.AddItem(seda, 3006) -- Seda
			Model.AddItem(seda, 3002) -- Lino basto
			Quick.Show()
			local w = Win()
			local function Order(container)
				local out = {}
				for i = 1, #w.rows do
					local e = w.rows[i]._entry
					if e and e.kind == "item" and e.container == container then out[#out + 1] = e.id end
				end
				return table.concat(out, ",")
			end
			AssertEq(Order(seda), "14047,3006,3002", "the group keeps the stored order")
			Click(w.orderBtn)
			MenuClick(OT("order_name"))
			w = Win()
			AssertEq(Order(seda), "14047,3002,3006", "Nombre sorts the group: Linen Cloth, Lino basto, Seda")
			AssertEq(Order(telas), "2770,2592", "the list's own items sort inside their own section")
			Click(w.orderBtn)
			MenuClick(OT("order_manual"))
			w = Win()
			AssertEq(Order(seda), "14047,3006,3002", "Manual brings back the stored order of the group")
			AssertEq(Order(telas), "2592,2770", "and of the list")
		end)
	end)

	Test("Quick list dock: with no room on the right of the Auction House it docks on the left, 4 px apart", function()
		Env(function()
			Reset()
			Agio.db.windowLayout.quickList.dockSide = "right"
			local screen = NewObj("Frame", "UIParent")
			screen._w, screen._h = 1920, 1080
			_G.UIParent = screen
			local ah = NewObj("Frame", "AH")
			ah._w, ah._h, ah._l, ah._r, ah._t, ah._b = 420, 680, 1500, 1920, 800, 120
			_G.AgioAHFrame = ah
			Quick.Show()
			local w = Win()
			AssertEq(w.dockSide, "left", "no room on the right of a 1920 px screen: the left side")
			local p = PointOf(w.frame, "TOPRIGHT")
			AssertTrue(p ~= nil and p.rel == ah, "anchored to the Auction House")
			AssertEq(p.x, -4, "4 px to its left")
			CloseWindow()
		end)
	end)

	Test("Quick list collapse: a click on a group header hides its items, and a second click shows them again", function()
		Env(function()
			local telas = Reset()
			local seda = nil
			for _, g in ipairs(telas.groups) do
				if g.name == "Seda" then seda = g end
			end
			Quick.Show()
			AssertTrue(RowOf(Win(), 14047) ~= nil, "the open group draws its item")
			Click(SectionOf(Win(), seda))
			AssertEq(RowOf(Win(), 14047), nil, "collapsed: the item is not drawn")
			AssertTrue(SectionOf(Win(), seda) ~= nil, "the header stays")
			Click(SectionOf(Win(), seda))
			AssertTrue(RowOf(Win(), 14047) ~= nil, "expanded again: the item is drawn")
		end)
	end)

	Test("Quick list browse prices: a browse answer carrying a listed item refreshes its price through PriceEngine", function()
		Env(function()
			local telas = Reset()
			Quick.Show()
			local initial = RowOf(Win(), 2592)
			AssertEq(initial._price:GetText(), Agio.Money.FormatCompact(800), "the row starts at the tree price")
			-- The browse reading is in PriceEngine (GetBrowseItems records it in HouseLatest before the event).
			Agio.PriceEngine.GetReference = function(key, opts)
				local id = tonumber(tostring(key):match("(%d+)"))
				local rec = ITEMS[id]
				if type(opts) == "table" and opts.market then
					return rec and rec.market, nil, "typical"
				end
				if id == 2592 then
					return 625, nil, "lowest"
				end
				return rec and rec.lowest, nil, "lowest"
			end
			Agio.AH.Query.GetBrowseItems = function()
				return {
					{ key = "i:2592", minPrice = 625 },
					{ key = "i:9999", minPrice = 10 },
				}
			end
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			local row = RowOf(Win(), 2592)
			AssertEq(row._price:GetText(), Agio.Money.FormatCompact(625), "the listed item shows the browse price")
			AssertEq(row._entry.shown, 625, "the entry carries the new price")
			AssertTrue(row._pct:GetText() ~= "", "the % of market follows the new price")
			AssertEq(Model.HasItem(telas, 9999), false, "an item not in a list is ignored")
		end)
	end)

	Test("Quick list drag: dropping on a group row or its header adds the item to that group and highlights the whole group", function()
		Env(function()
			local telas = Reset()
			local seda
			for _, g in ipairs(telas.groups) do
				if g.name == "Seda" then seda = g end
			end
			Model.AddItem(seda, 3006)
			Quick.Show()
			local Drag = Agio.UI.ItemDrag
			local w = Win()
			local rootRow = RowOf(w, 2592)
			local rowA = RowOf(w, 14047)
			local rowB = RowOf(w, 3006)
			local sec = SectionNamed(w, "Seda")
			AssertTrue(rootRow and rowA and rowB and sec, "the rows and the group header are drawn")
			AssertTrue(Drag.Begin(2770, { kind = "ah" }), "the drag starts with an item from the Auction House")
			_G.__qbMouseOver = rowA
			Drag.Update()
			AssertTrue(sec._dragBg:IsShown(), "the group header is highlighted")
			AssertTrue(rowA._dragBg:IsShown(), "the hovered row is highlighted")
			AssertTrue(rowB._dragBg:IsShown(), "the other row of the group is highlighted too")
			AssertEq(rootRow._dragBg:IsShown(), false, "a row outside the group is not highlighted")
			AssertEq(Drag.Finish(), true, "the drop is accepted")
			AssertEq(Model.HasItem(seda, 2770), true, "the item is added to the group")
			AssertEq(Model.HasItem(telas, 2770), false, "and not to the list root")
			AssertEq(sec._dragBg:IsShown(), false, "the highlight is cleared after the drop")
			AssertEq(Model.ListHasItem(telas, 2770), true, "the item is in the list")
			-- The header of a collapsed group is a target too: dropping there adds to the group and opens it.
			Click(SectionOf(Win(), seda))
			AssertEq(RowOf(Win(), 14047), nil, "the group is collapsed")
			AssertTrue(Drag.Begin(2589, { kind = "ah" }), "a second drag starts")
			local header = SectionOf(Win(), seda)
			_G.__qbMouseOver = header
			Drag.Update()
			AssertTrue(header._dragBg:IsShown(), "the collapsed group header is highlighted")
			AssertEq(Drag.Finish(), true, "dropping on the header is accepted")
			AssertEq(Model.HasItem(seda, 2589), true, "the item is added to that group")
			AssertTrue(RowOf(Win(), 2589) ~= nil, "the group opens to show the added item")
			-- A row dragged to another group moves there instead of duplicating.
			AssertTrue(Drag.Begin(2592, { kind = "list", container = telas }), "a list row drag starts")
			_G.__qbMouseOver = RowOf(Win(), 14047)
			Drag.Update()
			AssertEq(Drag.Finish(), true, "the move is accepted")
			AssertEq(Model.HasItem(seda, 2592), true, "the item moved into the group")
			AssertEq(Model.HasItem(telas, 2592), false, "and left the root")
		end)
	end)

	Test("Quick list size: resizing only changes the width, the height follows the Auction House and the anchor stays on it", function()
		Env(function()
			Reset()
			local ah = NewObj("Frame", "AH")
			ah._w, ah._h, ah._l, ah._r, ah._t, ah._b = 1120, 680, 180, 1300, 800, 120
			_G.AgioAHFrame = ah
			Quick.Show()
			local w = Win()
			local frame = w.frame
			frame:SetWidth(400)
			frame:SetHeight(420)
			Fire(frame, "OnSizeChanged")
			AssertEq(frame:GetHeight(), 680, "a vertical resize is corrected back to the Auction House height")
			AssertEq(frame:GetWidth(), 400, "the requested width is kept")
			AssertEq(frame._bounds[2], 680, "the minimum height is the AH height")
			AssertEq(frame._bounds[4], 680, "the maximum height is the AH height")
			frame:SetWidth(900)
			Fire(frame, "OnSizeChanged")
			AssertEq(frame:GetWidth(), 460, "width clamps to its maximum")
			-- After the resize ends, the layout is saved and the window is anchored to the AH again.
			frame:ClearAllPoints()
			frame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
			frame._persistLayout()
			local p = PointOf(frame, "TOPLEFT")
			AssertTrue(p ~= nil and p.rel == ah, "the window is anchored to the Auction House again")
			AssertEq(p.x, 4, "with the 4 px dock gap")
			AssertEq(frame:GetHeight(), 680, "at the AH height")
			AssertEq(Agio.db.windowLayout.quickList.w, 460, "the saved width follows the resize")
			-- A later AH height change moves the list with it.
			ah._h, ah._b = 760, 40
			Fire(ah, "OnSizeChanged")
			AssertEq(frame:GetHeight(), 760, "the list height follows the AH")
			AssertEq(frame._bounds[2], 760, "and the resize bounds follow it")
		end)
	end)

	-- The selection mark: the item the Buy tab has selected (the prototype's ah.item) gets the selection tint and its accent
	-- bar (Theme.Selection); nothing else does. It follows the Buy tab, a list change and a sort, a removal clears it, and a
	-- row that is drawn again for another item never keeps the mark. Session state only: nothing is saved.
	Test("Buy list selection mark at first open: the item the Buy tab already has selected is marked when the window opens", function()
		Env(function()
			Reset()
			buyItem = 2592
			Quick.Show()
			local w = Win()
			AssertEq(RowOf(w, 2592)._listSelected, true, "the Buy tab's item is marked at the first open")
			AssertEq(RowOf(w, 14047)._listSelected, false, "and no other row is")
			AssertEq(Quick.CurrentItemIdForTests(), 2592, "the current item is the Buy tab's")
		end)
	end)

	Test("Buy list selection mark: the Buy tab's item gets the tint and accent bar and no other row; it follows the Buy tab, a list change, a sort and a removal", function()
		Env(function()
			local telas = Reset()
			Quick.Show()
			local acctR, acctG, acctB, acctA = Theme.Get("acct")
			local accR, accG, accB = Theme.Get("acc")
			local function MarkedRows(w)
				local out = {}
				for i = 1, #w.rows do
					local row = w.rows[i]
					if row._entry and row._entry.kind == "item" and row._listSelected == true then
						out[#out + 1] = row._entry.id
					end
				end
				return table.concat(out, ",")
			end
			local function Near(a, b)
				return math.abs(a - b) < 0.001
			end
			local function AssertMarked(w, id, msg)
				local row = RowOf(w, id)
				AssertTrue(row ~= nil, msg .. ": the row is drawn")
				local tint = row._listSel._color
				AssertTrue(Near(tint[1], acctR) and Near(tint[2], acctG) and Near(tint[3], acctB) and Near(tint[4], acctA),
					msg .. ": the tint is the accent tint (acct token)")
				AssertEq(row._twSelBar._shown, true, msg .. ": the accent bar shows")
				local bar = row._twSelBar._color
				AssertTrue(Near(bar[1], accR) and Near(bar[2], accG) and Near(bar[3], accB) and Near(bar[4], 1),
					msg .. ": the bar is the accent colour")
			end

			-- At first open nothing is selected in the Buy tab, so no row is marked.
			local w = Win()
			AssertEq(MarkedRows(w), "", "no Buy item at the start: no row is marked")
			AssertEq(Quick.CurrentItemIdForTests(), nil, "and the current item is none")

			-- A Buy tab selection marks its row and only that row.
			BuySelect(2592)
			w = Win()
			AssertEq(MarkedRows(w), "2592", "the selected item's row is marked alone")
			AssertMarked(w, 2592, "selected row")
			AssertEq(RowOf(w, 14047)._listSel._color[4], 0, "another row keeps no tint")
			AssertEq(RowOf(w, 14047)._twSelBar._shown, false, "and no accent bar")

			-- The mark moves with the Buy tab selection; the previous row is cleared.
			BuySelect(14047)
			w = Win()
			AssertEq(MarkedRows(w), "14047", "the mark moves with the Buy tab")
			AssertEq(RowOf(w, 2592)._listSel._color[4], 0, "the previous row is cleared")
			AssertEq(RowOf(w, 2592)._twSelBar._shown, false, "and its bar is hidden")

			-- A list change keeps the mark on the Buy item when the item is in the new list, and shows none when it is not.
			local botas = nil
			for _, l in ipairs(Model.GetLists()) do
				if l.name == "Botas" then botas = l end
			end
			Quick.SetActiveList(botas.id)
			w = Win()
			AssertEq(MarkedRows(w), "", "a list without the item marks no row")
			Quick.SetActiveList(telas.id)
			w = Win()
			AssertEq(MarkedRows(w), "14047", "back in the list, the Buy item is marked again")

			-- A sort redraws the rows and keeps the mark on the same item.
			Click(w.orderBtn)
			MenuClick(OT("order_name"))
			w = Win()
			AssertEq(MarkedRows(w), "14047", "a sort keeps the mark on the Buy item")
			Click(w.orderBtn)
			MenuClick(OT("order_manual"))

			-- Removing the marked item from the list takes its row and its mark away.
			local row = RowOf(Win(), 14047)
			Enter(row)
			Click(row._more)
			MenuClick(T("menu_remove"))
			w = Win()
			AssertEq(RowOf(w, 14047), nil, "the removed item has no row")
			AssertEq(MarkedRows(w), "", "and no row is marked")

			-- The Buy tab clears its selection: every drawn row is cleared, including rows that were marked before.
			BuySelect(2592)
			w = Win()
			AssertEq(MarkedRows(w), "2592", "marked again")
			BuySelect(nil)
			w = Win()
			AssertEq(MarkedRows(w), "", "a cleared Buy selection marks no row")
			AssertEq(Quick.CurrentItemIdForTests(), nil, "and the current item is none")
			for i = 1, #w.rows do
				local r = w.rows[i]
				if r._listSel then
					AssertEq(r._listSel._color[4], 0, "a drawn row keeps no tint after a clear")
				end
			end
		end)
	end)

	Test("Buy list inline group: a click turns the line into the field with the focus, Enter creates the group and the line comes back", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			local line = ShownLine(Win())
			AssertTrue(line ~= nil, "the line is drawn")
			local y, h = line._entry.y, line._entry.h
			Click(line)
			local field = GroupField()
			AssertEq(ShownLine(Win()), nil, "no row of the line is drawn while the field is open")
			AssertEq(field._focused, true, "the field has the focus")
			AssertEq(field:GetText(), "", "it starts empty")
			AssertEq(field._h, h, "the field has the height of the line")
			local top = PointOf(field, "TOPLEFT")
			AssertEq(top ~= nil and top.y, -y, "the field sits on the line's place")
			AssertEq(field._placeholder ~= nil and field._placeholder:GetText(), T("group_name_placeholder"), "the placeholder names the group")
			TypeName("  Lino  ", true)
			AssertEq(GroupCount(telas), 2, "one group added to the one that was there")
			AssertEq(telas.groups[2].name, "Lino", "trimmed, and created with Enter")
			AssertEq(FieldOpen(), false, "the field closes")
			AssertTrue(ShownLine(Win()) ~= nil, "the line goes back to Nuevo grupo")
		end)
	end)

	Test("Buy list inline group: Escape closes only the field, the window stays open and nothing is created", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName("Cosa", false)
			Fire(GroupField(), "OnEscapePressed")
			AssertEq(FieldOpen(), false, "the field closes")
			AssertTrue(Win().frame:IsShown(), "the window stays open")
			AssertEq(GroupCount(telas), 1, "nothing is created")
			AssertTrue(ShownLine(Win()) ~= nil, "the line is back")
		end)
	end)

	Test("Buy list inline group: a typed name is created when the focus is lost, an empty one creates nothing", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName("Tela fina", false)
			Blur(GroupField())
			AssertEq(GroupCount(telas), 2, "a typed name is created on focus lost")
			AssertEq(telas.groups[2].name, "Tela fina", "with its name")
			AssertEq(FieldOpen(), false, "the field closes")
			Click(ShownLine(Win()))
			Blur(GroupField())
			AssertEq(GroupCount(telas), 2, "an empty name on focus lost creates nothing")
			Click(ShownLine(Win()))
			TypeName("   ", true)
			AssertEq(GroupCount(telas), 2, "a blank name on Enter creates nothing")
			AssertEq(FieldOpen(), false, "and the field closes")
		end)
	end)

	Test("Buy list inline group: a repeated name is refused with its toast; Enter keeps it in the field, a focus loss closes it", function()
		Env(function(toasts)
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName("Seda", true)
			AssertEq(GroupCount(telas), 1, "no second Seda")
			AssertEq(toasts[#toasts].kind, "warn", "the refusal is a warning toast")
			AssertTrue(FieldOpen(), "the field stays open to fix the name")
			AssertEq(GroupField():GetText(), "Seda", "with the name kept")
			Blur(GroupField())
			AssertEq(GroupCount(telas), 1, "a focus loss with a repeated name creates nothing")
			AssertEq(FieldOpen(), false, "and closes the field")
		end)
	end)

	Test("Buy list inline group: the limit is 30 characters, counted as characters and not bytes", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName(string.rep("ñ", 35), false)
			AssertEq(GroupField():GetText(), string.rep("ñ", 30), "typed letters stop at 30 characters (60 bytes)")
			Fire(GroupField(), "OnEnterPressed")
			AssertEq(telas.groups[2].name, string.rep("ñ", 30), "the group keeps the 30 characters")
		end)
	end)

	Test("Buy list inline group: a live price update or a redraw keeps the typed text and the focus", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName("Lino fino", false)
			local field = GroupField()
			-- A house or price change, the item names that arrive late, a Buy selection and a resize all redraw the window.
			Agio.Events.Emit("AH_HOUSE_CHANGED")
			Agio.Events.Emit("ITEM_INFO_LOADED")
			RunTimers()
			BuySelect(2592)
			Win().frame:SetHeight(650)
			Fire(Win().frame, "OnSizeChanged")
			field = GroupField()
			AssertEq(field:GetText(), "Lino fino", "the typed text survives the redraws")
			AssertEq(field._focused, true, "and so does the focus")
			AssertEq(GroupCount(telas), 1, "nothing is created by a redraw")
		end)
	end)

	Test("Buy list inline group: changing the list or closing the window cancels the open name", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			TypeName("Nada", false)
			local otra = Model.CreateList("Otra", { strict = true })
			PickList(otra)
			AssertEq(FieldOpen(), false, "a list change closes the field")
			AssertEq(GroupCount(telas), 1, "and creates nothing in the list it leaves")
			PickList(telas)
			Click(ShownLine(Win()))
			TypeName("Cerrar", false)
			CloseWindow()
			Quick.Show()
			AssertEq(FieldOpen(), false, "closing the window cancels the name")
			AssertEq(GroupCount(telas), 1, "nothing is created when the window closes")
		end)
	end)

	Test("Buy list inline group: the lists menu opens the same field on every list, Favorites included, and not a dialog", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			OpenLists()
			AssertTrue(MenuRow(T("menu_new_group")) ~= nil, "the lists menu offers Nuevo grupo for a list")
			MenuClick(T("menu_new_group"))
			AssertEq(Dialog(), nil, "no name dialog")
			AssertEq(GroupField()._focused, true, "the inline field has the focus")
			TypeName("Desde menu", true)
			AssertEq(telas.groups[2].name, "Desde menu", "the group is created from the menu too")
			-- Favorites has no line: its field opens at the end of the list, and the group is created there.
			local favorites = Model.FavoriteList()
			PickList(favorites)
			OpenLists()
			AssertTrue(MenuRow(T("menu_new_group")) ~= nil, "Favorites offers Nuevo grupo too")
			MenuClick(T("menu_new_group"))
			AssertEq(Dialog(), nil, "Favorites: no dialog either")
			AssertTrue(GroupField()._focused == true, "the field opens with the focus")
			AssertEq(ShownLine(Win()), nil, "Favorites shows no line")
			TypeName("En favoritos", true)
			local made = false
			for i = 1, #favorites.groups do
				made = made or favorites.groups[i].name == "En favoritos"
			end
			AssertTrue(made, "the group is created in Favorites")
		end)
	end)

	Test("Buy list inline group: on a full Favorites list the field opens inside the box", function()
		Env(function()
			Reset()
			local favorites = Model.FavoriteList()
			for i = 1, 60 do
				Model.AddItem(favorites, 700000 + i)
			end
			PickList(favorites)
			Quick.Show()
			OpenLists()
			MenuClick(T("menu_new_group"))
			local field = GroupField()
			local _, box, _, _, y = field:GetPoint(1)
			local boxH = box:GetHeight()
			boxH = boxH > 0 and boxH or 400 -- the stub has no layout: the list then uses its fallback view (K.VIEW_FALLBACK_PX)
			AssertTrue(-y >= 0 and -y + field:GetHeight() <= boxH + 0.5,
				"the whole field is inside the box: top " .. tostring(-y) .. " of " .. tostring(boxH))
		end)
	end)

	Test("Buy list inline group: a list deleted while the field is open gets no group and raises no error", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			Click(ShownLine(Win()))
			local before = #telas.groups
			Model.DeleteNode(telas)
			local field = Quick.NewGroupFieldForTests()
			if field:IsShown() then
				TypeName("Perdido", true)
			end
			AssertEq(#telas.groups, before, "no group is added to the deleted list")
			AssertTrue(not field:IsShown(), "the field is closed")
		end)
	end)

	Test("Buy list inline group: the field works in combat too (no protected call)", function()
		Env(function()
			local telas = Reset()
			PickList(telas)
			Quick.Show()
			local realCombat = _G.InCombatLockdown
			_G.InCombatLockdown = function() return true end
			Click(ShownLine(Win()))
			TypeName("En combate", true)
			_G.InCombatLockdown = realCombat
			AssertEq(telas.groups[2].name, "En combate", "the group is created in combat")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Minimise, the roll, the strip and the drag (QuickBuyDock.lua rolls and drags; this window decides and shows)
	-- ---------------------------------------------------------------------------

	local function AuctionHouse()
		local ah = NewObj("Frame", "AH")
		ah._w, ah._h, ah._l, ah._r, ah._t, ah._b = 1120, 680, 400, 1520, 800, 120
		_G.AgioAHFrame = ah
		return ah
	end

	Test("Buy list minimise: the chevron rolls the window into a 44 px strip with no rows; the state is saved and the next opening restores it at once", function()
		Env(function()
			local telas = Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			AssertTrue(#w.rows > 0, "the open window draws its rows")
			AssertEq(w.minimised, false, "open by default")
			Click(w.minimiseBtn)
			w = Win()
			AssertEq(w.minimised, true, "the state is minimised at once")
			AssertEq(w.rolling, true, "the window rolls into the strip")
			AssertEq(w.frame:GetWidth(), 340, "the width has not moved yet")
			Roll(w, 0.1)
			Roll(w, 0.1)
			w = Win()
			AssertEq(w.rolling, false, "the roll is over")
			AssertEq(w.frame:GetWidth(), 44, "the window is the 44 px strip")
			AssertEq(w.strip:IsShown(), true, "the strip shows")
			AssertEq(w.titleBar:IsShown(), false, "the title bar is hidden in the strip")
			AssertEq(w.box:IsShown(), false, "the body is hidden in the strip")
			AssertEq(#w.rows, 0, "no row is drawn while minimised")
			AssertEq(w.stripCount:GetText(), tostring(Model.CountOf(telas)), "the strip shows the item count of the active list")
			AssertEq(w.stripText, nil, "the strip has no word: it has no text field for one")
			local strip = w.strip
			local shown = {}
			for _, o in ipairs(created) do
				if o._kind == "FontString" and o._parent == strip then
					shown[#shown + 1] = o._text
				end
			end
			AssertEq(#shown, 1, "the strip has one text, the count")
			AssertEq(shown[1], tostring(Model.CountOf(telas)), "and it is the item count, with no word")
			AssertEq(strip._tooltip, T("tip_show"), "the strip's tooltip says the click shows the lists")
			local saved = Agio.db.windowLayout.quickList
			AssertEq(saved.minimized, true, "the state is saved")
			AssertEq(saved.w, 340, "the open width is kept, not the strip's")
			CloseWindow()
			-- The next opening: the strip at once, no roll, no rows.
			Quick.Show()
			w = Win()
			AssertEq(w.frame:GetWidth(), 44, "shown again minimised, at once")
			AssertEq(w.rolling, false, "no animation when the Auction House opens")
			AssertEq(#w.rows, 0, "and no row is drawn")
			-- A click on the strip opens it, with the roll.
			Fire(w.strip, "OnMouseDown", "LeftButton")
			Fire(w.strip, "OnMouseUp", "LeftButton")
			w = Win()
			AssertEq(w.rolling, true, "a click on the strip rolls it open")
			AssertEq(Agio.db.windowLayout.quickList.minimized, false, "and the state is saved as open")
			Roll(w, 0.1)
			Roll(w, 0.1)
			w = Win()
			AssertEq(w.frame:GetWidth(), 340, "open at its width")
			AssertEq(w.strip:IsShown(), false, "the strip goes")
			AssertEq(w.titleBar:IsShown(), true, "the title bar is back")
			AssertTrue(#w.rows > 0, "the rows are drawn once it is open")
			CloseWindow()
		end)
	end)

	Test("Buy list minimise: the strip shows the count of the list that is active, and a list change updates it", function()
		Env(function()
			local telas = Reset()
			AuctionHouse()
			Quick.Show()
			Click(Win().minimiseBtn)
			Roll(Win(), 0.25)
			local w = Win()
			AssertEq(w.stripCount:GetText(), tostring(Model.CountOf(telas)), "the count of Telas")
			Model.AddItem(telas, 2770)
			Quick.SetActiveList(telas.id)
			AssertEq(Win().stripCount:GetText(), tostring(Model.CountOf(telas)), "a new item is counted at once")
			PickList(Model.GetLists()[3])
			AssertEq(Win().stripCount:GetText(), tostring(Model.CountOf(Model.GetLists()[3])), "another list: its count")
			CloseWindow()
		end)
	end)

	Test("Buy list roll: a click during the roll turns it back from the width it has; no draw while it rolls, one at its end, no OnUpdate after", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			Click(w.minimiseBtn)
			Roll(w, 0.1)
			local at = w.frame:GetWidth()
			AssertTrue(at < 340 and at > 44, "halfway the roll is between the open width and the strip")
			local drawn = w.counts.render
			Fire(w.frame, "OnSizeChanged")
			Roll(w, 0.02)
			AssertEq(w.counts.render, drawn, "no draw while the window rolls, a size change included")
			Click(w.minimiseBtn)
			AssertEq(w.minimised, false, "the second click opens it again")
			Roll(w, 0.1)
			AssertTrue(w.frame:GetWidth() > at, "it rolls back up from the width it had")
			Roll(w, 0.2)
			AssertEq(w.frame:GetWidth(), 340, "it ends at the open width")
			AssertEq(w.frame:GetScript("OnUpdate"), nil, "no OnUpdate is left")
			AssertEq(w.counts.render - drawn, 1, "the end of the roll draws the body once")
			RunTimers()
			AssertEq(w.counts.render - drawn, 1, "the next frame draws nothing more")
			CloseWindow()
		end)
	end)

	Test("Buy list roll: a hide in the middle stops it with no OnUpdate left, and the next opening restores the saved state", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			Click(w.minimiseBtn)
			Roll(w, 0.1)
			CloseWindow()
			AssertEq(w.frame:GetScript("OnUpdate"), nil, "the hide removes the OnUpdate")
			AssertEq(Quick.IsShown(), false, "the window is hidden")
			Quick.Show()
			w = Win()
			AssertEq(w.minimised, true, "the saved state is minimised")
			AssertEq(w.frame:GetWidth(), 44, "and it is restored at once, at the strip's width")
			CloseWindow()
		end)
	end)

	Test("Buy list one draw per opening holds: opened minimised it draws once and not on the next frame; the strip's roll draws once at its end", function()
		Env(function()
			local telas = Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			CloseWindow()
			Agio.db.windowLayout.quickList = { activeList = telas.id, minimized = true, w = 340 }
			local before = w.counts.render
			Quick.Show()
			AssertEq(w.counts.render - before, 1, "the opening, minimised, draws once")
			RunTimers()
			AssertEq(w.counts.render - before, 1, "and the next frame draws nothing")
			CloseWindow()
			Quick.Show()
			w = Win()
			Fire(w.strip, "OnMouseDown", "LeftButton")
			Fire(w.strip, "OnMouseUp", "LeftButton")
			local drawn = w.counts.render
			Roll(w, 0.1)
			Roll(w, 0.1)
			AssertEq(w.counts.render - drawn, 1, "the roll's end draws the body once")
			RunTimers()
			AssertEq(w.counts.render - drawn, 1, "and the next frame draws nothing more")
			CloseWindow()
		end)
	end)

	Test("Buy list size: a strip keeps its 44 px through the bounds, and a resize of the open window is the width it reopens at", function()
		Env(function()
			Reset()
			local ah = AuctionHouse()
			Quick.Show()
			local w = Win()
			Click(w.minimiseBtn)
			Roll(w, 0.25)
			Quick.ApplyBrowseMode()
			AssertEq(Win().frame:GetWidth(), 44, "the width bounds do not widen the strip")
			CloseWindow()
			Agio.db.windowLayout.quickList.minimized = false
			Agio.db.windowLayout.quickList.w = 340
			Quick.Show()
			w = Win()
			w.frame:SetWidth(400)
			Fire(w.frame, "OnSizeChanged")
			Fire(w.frame, "OnDragStop")
			AssertEq(Agio.db.windowLayout.quickList.w, 400, "the resized open width is saved")
			AssertEq(Agio.db.windowLayout.quickList.minimized, false, "and the window stays open")
			local p = PointOf(w.frame, "TOPLEFT")
			AssertTrue(p ~= nil and p.rel == ah, "anchored to the Auction House")
			CloseWindow()
		end)
	end)

	Test("Buy list drag: the title bar moves the window to the side of the Auction House under the cursor, shows it in the accent colour, and saves the side", function()
		Env(function()
			Reset()
			local ah = AuctionHouse()
			Quick.Show()
			local w = Win()
			local before = { ah._l, ah._r, ah._t, ah._b }
			-- Press on the right half, move to the left half: the highlight is on the left, and nothing is docked yet.
			cursorX, cursorY = 1100, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			cursorX, cursorY = 500, 300
			Fire(w.titleBar, "OnUpdate")
			local hl = w.dragger.Highlight()
			AssertTrue(hl ~= nil and hl:IsShown(), "the highlight shows while dragging")
			AssertEq(hl._points[1].point, "TOPRIGHT", "on the left of the Auction House")
			AssertEq(hl._points[1].rel, ah, "anchored to it")
			AssertEq(hl._points[1].x, -4, "with the 4 px gap")
			AssertEq(hl._w, 340, "with the window's width")
			local ar, ag, ab = Agio.Theme.Get("acc")
			AssertEq(hl.tex._color[1], ar, "in the accent colour")
			AssertEq(hl.tex._color[2], ag, "and not another one")
			AssertEq(hl.tex._color[3], ab, "(blue)")
			AssertEq(Win().dockSide, "right", "the window itself has not moved while the highlight shows")
			Fire(w.titleBar, "OnMouseUp", "LeftButton")
			w = Win()
			AssertEq(w.dockSide, "left", "released: docked to the left")
			AssertEq(PointOf(w.frame, "TOPRIGHT").rel, ah, "anchored to the Auction House's left edge")
			AssertEq(hl:IsShown(), false, "the highlight is gone")
			AssertEq(Agio.db.windowLayout.quickList.dockSide, "left", "the side is remembered")
			AssertEq(ah._l, before[1], "the Auction House did not move")
			AssertEq(ah._t, before[3], "nor its top")
			CloseWindow()
		end)
	end)

	Test("Buy list drag: a press on the title bar with no move is no drag, and it docks nothing", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			DragCursor(w.titleBar, 1100, 300, 1102, 301)
			w = Win()
			AssertEq(w.dockSide, "right", "a click on the title bar keeps the side")
			AssertEq(w.dragger.Highlight() == nil or w.dragger.Highlight():IsShown() == false, true, "no highlight")
			AssertEq(Agio.db.windowLayout.quickList.dockSide, nil, "nothing is saved")
			CloseWindow()
		end)
	end)

	Test("Buy list drag: the minimised strip drags the window to the other side, and a drag never opens the strip", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			Click(w.minimiseBtn)
			Roll(w, 0.25)
			w = Win()
			AssertEq(w.minimised, true, "the strip is shown")
			DragCursor(w.strip, 1100, 300, 500, 300)
			w = Win()
			AssertEq(w.dockSide, "left", "the strip's drag docks it to the left")
			AssertEq(w.minimised, true, "the drag did not open the strip")
			AssertEq(w.rolling, false, "no roll started")
			AssertEq(Agio.db.windowLayout.quickList.dockSide, "left", "the side is saved")
			-- A press and release on the strip without a move opens it.
			DragCursor(w.strip, 500, 300, 501, 300)
			AssertEq(Win().rolling, true, "a plain click on the strip opens it")
			CloseWindow()
		end)
	end)

	Test("Buy list drag: hiding the window in the middle of a drag docks nothing and hides the highlight", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			cursorX, cursorY = 1100, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			cursorX, cursorY = 500, 300
			Fire(w.titleBar, "OnUpdate")
			local hl = w.dragger.Highlight()
			AssertEq(hl:IsShown(), true, "the highlight shows")
			CloseWindow()
			AssertEq(hl:IsShown(), false, "the hide ends the highlight")
			AssertEq(w.dragger.IsDragging(), false, "the drag is over")
			Fire(w.titleBar, "OnMouseUp", "LeftButton")
			AssertEq(Win().dockSide, "right", "no side is docked")
			AssertEq(Agio.db.windowLayout.quickList.dockSide, nil, "and none is saved")
		end)
	end)

	Test("Buy list drag under a roll: a press held on the title bar when the window starts to roll is cancelled, and the strip shows at the end", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			cursorX, cursorY = 1100, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			cursorX, cursorY = 500, 300
			Fire(w.titleBar, "OnUpdate")
			AssertEq(w.dragger.IsDragging(), true, "the press is a drag before the minimise")
			Click(w.minimiseBtn)
			w = Win()
			AssertEq(w.dragger.IsPressed(), false, "the roll cancels the press: the title bar that held it is hidden for the roll")
			AssertEq(w.titleBar:IsShown(), false, "the title bar is hidden from the first frame of the roll")
			Roll(w, 0.2)
			w = Win()
			AssertEq(w.rolling, false, "the roll ended")
			AssertEq(w.frame:GetWidth(), 44, "at the strip's width")
			AssertEq(w.strip:IsShown(), true, "the strip shows once the roll ends")
			AssertEq(w.titleBar:IsShown(), false, "with no title bar")
			AssertEq(w.dockSide, "right", "the drag never moved the side: it was cancelled")
			CloseWindow()
		end)
	end)

	Test("Buy list drag under a roll: a title bar release after the roll is no click and changes nothing", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			cursorX, cursorY = 1100, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			Click(w.minimiseBtn)
			Roll(w, 0.2)
			w = Win()
			Fire(w.titleBar, "OnMouseUp", "LeftButton")
			w = Win()
			AssertEq(w.dockSide, "right", "no move: the side is kept")
			AssertEq(w.minimised, true, "and the window stays minimised")
			AssertEq(w.strip:IsShown(), true, "the strip shows once the roll ends")
			AssertEq(w.titleBar:IsShown(), false, "with no title bar")
			CloseWindow()
		end)
	end)

	Test("Buy list close: the window has no close button and no Escape; only the Auction House's hide or its event closes it", function()
		Env(function()
			Reset()
			AuctionHouse()
			Quick.Show()
			local w = Win()
			AssertEq(w.closeButton:IsShown(), false, "no close button")
			AssertEq(w.frame._escape, nil, "nothing was registered for Escape")
			Fire(w.titleBar, "OnKeyDown")
			AssertEq(Quick.IsShown(), true, "a key press does not close it")
			Fire(_G.AgioAHFrame, "OnHide")
			AssertEq(Quick.IsShown(), false, "the Auction House hiding closes it")
			Quick.Show()
			Agio.Events.Emit("AH_CLOSED")
			AssertEq(Quick.IsShown(), false, "and so does the Auction House closing")
		end)
	end)

	Test("Buy list dock MakeRoom: dropping on a side with no room moves the Auction House just enough and docks there", function()
		Env(function()
			Reset()
			local screen = NewObj("Frame", "UIParent")
			screen._w, screen._h = 1920, 1080
			_G.UIParent = screen
			local ah = AuctionHouse()
			ah._w, ah._h = 1000, 680
			-- Simulate the real client updating GetLeft/GetRight when SetPoint anchors to UIParent BOTTOMLEFT.
			local baseSetPoint = ah.SetPoint
			ah.SetPoint = function(self, point, rel, relPoint, x, y)
				baseSetPoint(self, point, rel, relPoint, x, y)
				if point == "TOPLEFT" and rel == _G.UIParent and relPoint == "BOTTOMLEFT" then
					self._l, self._r, self._t = x, x + (self._w or 0), y
				end
			end
			-- Near the left edge: no room on the left for a 340 px list + 4 px gap (344 px).
			ah._l, ah._r, ah._t = 50, 1050, 800
			Quick.Show()
			local w = Win()
			cursorX, cursorY = 550, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			cursorX, cursorY = 200, 300
			Fire(w.titleBar, "OnUpdate")
			Fire(w.titleBar, "OnMouseUp", "LeftButton")
			w = Win()
			AssertEq(w.dockSide, "left", "docks on the left")
			AssertEq(ah._points[1].point, "TOPLEFT", "AH moved with TOPLEFT anchor")
			AssertEq(ah._points[1].x, 344, "AH moved right just enough for list + gap")
			-- Near the right edge: no room on the right on a 1920 px screen.
			ah._l, ah._r, ah._t = 880, 1880, 800
			cursorX, cursorY = 1200, 300
			Fire(w.titleBar, "OnMouseDown", "LeftButton")
			cursorX, cursorY = 1700, 300
			Fire(w.titleBar, "OnUpdate")
			Fire(w.titleBar, "OnMouseUp", "LeftButton")
			w = Win()
			AssertEq(w.dockSide, "right", "docks on the right")
			AssertEq(ah._points[1].x, 1920 - 344 - 1000, "AH moved left just enough for list + gap")
			CloseWindow()
		end)
	end)

	Test("Buy list dock MakeRoom: house plus lists wider than the screen keeps its side and warns", function()
		Env(function()
			Reset()
			local screen = NewObj("Frame", "UIParent")
			screen._w, screen._h = 1920, 1080
			_G.UIParent = screen
			local ah = AuctionHouse()
			ah._w, ah._h = 1800, 680
			ah._l, ah._r, ah._t = 60, 1860, 800
			local savedNotify = Agio.Kit.Notify
			local notices = {}
			Agio.Kit.Notify = function(text, kind)
				notices[#notices + 1] = { text = text, kind = kind }
			end
			local ok, err = pcall(function()
				Quick.Show()
				local w = Win()
				local before = w.dockSide
				cursorX, cursorY = 900, 300
				Fire(w.titleBar, "OnMouseDown", "LeftButton")
				cursorX, cursorY = 200, 300
				Fire(w.titleBar, "OnUpdate")
				Fire(w.titleBar, "OnMouseUp", "LeftButton")
				w = Win()
				AssertEq(w.dockSide, before, "keeps its side when house + lists do not fit")
				AssertEq(#notices, 1, "shows one warning toast")
				AssertEq(notices[1].text, T("dock_no_room"), "with the dock_no_room text")
				CloseWindow()
			end)
			Agio.Kit.Notify = savedNotify
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Buy list initial placement (#153): centres the pair when it fits and keeps a saved AH position untouched", function()
		Env(function()
			Reset()
			local screen = NewObj("Frame", "UIParent")
			screen._w, screen._h = 1920, 1080
			_G.UIParent = screen
			local ah = AuctionHouse()
			ah._w, ah._h = 1232, 680
			ah._l, ah._r, ah._t = 344, 1576, 880
			ah._agioResizeKey = "ah"

			-- No saved layout: pair (1232 + 4 + 340 = 1576) fits in 1920 -> centred at (1920 - 1576) / 2 = 172.
			if Agio.db and Agio.db.windowLayout then
				Agio.db.windowLayout.ah = nil
			end
			Quick.Show()
			local pt = ah._points[1]
			AssertEq(pt.point, "TOPLEFT", "AH repositioned to centre the pair")
			AssertEq(pt.x, (1920 - (1232 + 4 + 340)) / 2, "pair starts centred on screen")
			AssertEq(Win().dockSide, "right", "lists docked on preferred side")
			CloseWindow()

			-- Saved AH layout exists: Quick.Show must NOT move the AH.
			Agio.Config.SaveLayout("ah", { point = "CENTER", relPoint = "CENTER", x = 50, y = 0, w = 1232, h = 680 })
			ah._points = { { point = "CENTER", rel = screen, relPoint = "CENTER", x = 50, y = 0 } }
			ah._l, ah._r, ah._t = 394, 1626, 880
			Quick.Show()
			AssertEq(ah._points[1].point, "CENTER", "saved AH anchor kept")
			AssertEq(ah._points[1].x, 50, "saved AH x offset kept")
			CloseWindow()
		end)
	end)

	Test("Buy list initial placement (#153): when pair is wider than screen, docks on the side with more room", function()
		Env(function()
			Reset()
			local screen = NewObj("Frame", "UIParent")
			screen._w, screen._h = 1366, 768
			_G.UIParent = screen
			local ah = AuctionHouse()
			ah._w, ah._h = 1232, 680
			-- Shifted slightly right so left has more room than right.
			ah._l, ah._r, ah._t = 100, 1332, 720
			ah._agioResizeKey = "ah"
			if Agio.db and Agio.db.windowLayout then
				Agio.db.windowLayout.ah = nil
			end
			Quick.Show()
			AssertEq(Win().dockSide, "left", "docks on the side with more room when pair does not fit")
			CloseWindow()
		end)
	end)
end
