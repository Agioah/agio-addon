-- Offline tests for the Mail window (Agio_Mail/UI/MailPanel.lua): the reader (open, actions, COD, stable key,
-- timeout), the manual selection (toggle, pruning, send overrides the pattern), the g / s / c boxes (clamp, clear
-- only on a successful send that carried the gold), the single Enviar (its routes, tooltip and notice), the
-- right-panel layout (bottom bar, no second send button), the coin colours taken from Agio.Money, and source guards.
-- The window runs on a fake frame tree and a fake mailbox; the buttons' own click handlers are called.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_panel.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	local MailPanel = Agio.UI.MailPanel
	assert(FSM and MailPanel and Agio.Strings, "mail_panel: MailFSM, MailPanel and Agio.Strings must be loaded first")

	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB
	local savedCreateFrame = _G.CreateFrame
	local savedLog = Agio.Log
	local savedPrint = Agio.Print

	local PLAYER_GLOBALS = { "UnitName", "GetRealmName", "UnitFactionGroup", "UnitClass", "UnitLevel", "IsInGuild" }

	-- Client calls that change the game (reads are not in this list).
	local MUTATING = {
		ClearSendMail = true, PickupContainerItem = true, ClickSendMailItemButton = true, SendMail = true,
		SetSendMailMoney = true, TakeInboxMoney = true, TakeInboxItem = true, DeleteInboxItem = true,
		AutoLootMailItem = true, CheckInbox = true,
	}

	local BAG = {
		{ itemID = 1001, name = "Hilo de Lino", stackCount = 5 },
		{ itemID = 1002, name = "Piedra de Luz", stackCount = 3 },
		{ itemID = 1003, name = "Hilo de Seda", stackCount = 2 },
	}

	-- Inbox: 1 an auction sale (gold), 2 a letter with gold-free attachments, 3 a COD bill, 4 an empty mail.
	local function Mails()
		return {
			{ sender = "Casa de Subastas", subject = "Venta: Hilo", money = 5000, cod = 0, daysLeft = 29, hasItem = 0, invoiceType = "seller" },
			{
				sender = "Amigo Uno", subject = "Regalo", money = 0, cod = 0, daysLeft = 20, hasItem = 2,
				body = "Hola, aqui tienes el hilo.",
				items = {
					{ name = "Hilo de Lino", itemID = 1001, icon = 1, count = 5, link = "|Hitem:1001|" },
					{ name = "Piedra de Luz", itemID = 1002, icon = 2, count = 3, link = "|Hitem:1002|" },
				},
			},
			{ sender = "Banco", subject = "Factura", money = 0, cod = 300, daysLeft = 10, hasItem = 0, body = "Pago pendiente." },
			{ sender = "Sistema", subject = "Vacio", money = 0, cod = 0, daysLeft = 5, hasItem = 0 },
		}
	end

	local function Str(key, ...)
		return Agio.Strings.T("mail", key, ...)
	end

	-- Fake client: every call is recorded in c.calls; the timers the FSM schedules are kept in c.timers.
	local function NewClient(opts)
		local c = {
			calls = {}, timers = {}, picked = {}, taken = {}, sent = {}, moneySet = {},
			mails = opts.mails or Mails(),
			refuse = false, -- TakeInboxItem is refused silently
			deferred = false, -- TakeInboxItem is sent but applied later by ApplyDeferred
			deferredTakes = {},
			bag = opts.bag or BAG,
			money = opts.money or 10000000,
			price = 30,
			freeSlots = opts.freeSlots or 10,
			now = 0,
		}
		local raw = {
			GetInboxNumItems = function()
				return #c.mails, #c.mails
			end,
			GetInboxHeaderInfo = function(i)
				local m = c.mails[i]
				if not m then
					return nil
				end
				return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, m.daysLeft or 20, m.hasItem or 0
			end,
			GetInboxInvoiceInfo = function(i)
				local m = c.mails[i]
				return m and m.invoiceType or nil
			end,
			GetInboxText = function(i)
				local m = c.mails[i]
				return m and m.body or nil
			end,
			GetInboxItem = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items and m.items[slot]
				if a then
					return a.name, a.itemID, a.icon, a.count, 1, true
				end
				return nil
			end,
			GetInboxItemLink = function(i, slot)
				local m = c.mails[i]
				local a = m and m.items and m.items[slot]
				return a and a.link or nil
			end,
			TakeInboxMoney = function(i)
				c.mails[i].money = 0
			end,
			TakeInboxItem = function(i, slot)
				c.taken[#c.taken + 1] = slot
				if c.refuse then
					return -- the client refuses the take and sends no inbox update
				end
				if c.deferred then
					c.deferredTakes[#c.deferredTakes + 1] = { i = i, slot = slot }
					return -- the take is sent; the client applies it later (ApplyDeferred)
				end
				local m = c.mails[i]
				if m and m.items then
					m.items[slot] = nil
				end
			end,
			DeleteInboxItem = function(i)
				table.remove(c.mails, i)
			end,
			-- One call takes the gold and the items of the mail together (AutoLootMailItem), as the client does. With
			-- opts.autoLootOne the call takes one attachment only (the bags filled up during the take): the mail stays partly taken.
			AutoLootMailItem = function(i)
				local m = c.mails[i]
				if not m then
					return
				end
				m.money = 0
				if opts.autoLootOne then
					for slot = 1, 16 do
						if m.items and m.items[slot] then
							m.items[slot] = nil
							m.hasItem = math.max(0, (m.hasItem or 0) - 1)
							break
						end
					end
					return
				end
				m.items = nil
				m.hasItem = 0
			end,
			CheckInbox = function() end,
			GetContainerNumSlots = function(bag)
				return (bag == 0) and #c.bag or 0
			end,
			GetContainerItemInfo = function(bag, slot)
				local e = (bag == 0) and c.bag[slot] or nil
				if not e then
					return nil
				end
				return {
					itemID = e.itemID, stackCount = e.stackCount, isLocked = false, isBound = false,
					quality = 1, name = e.name,
				}
			end,
			GetContainerNumFreeSlots = function(bag)
				if bag == 0 then
					return c.freeSlots, 0
				end
				return 0, 0
			end,
			PickupContainerItem = function(bag, slot)
				c.picked[#c.picked + 1] = slot
			end,
			GetItemInfo = function()
				return nil
			end,
			ClearSendMail = function() end,
			ClickSendMailItemButton = function() end,
			SendMail = function(dest, subject)
				c.sent[#c.sent + 1] = { dest = dest, subject = subject }
			end,
			SetSendMailMoney = function(copper)
				c.moneySet[#c.moneySet + 1] = copper
			end,
			GetMoney = function()
				return c.money
			end,
			GetSendMailPrice = function()
				return c.price
			end,
			After = function(delay, fn)
				c.timers[#c.timers + 1] = { delay = delay, fn = fn }
			end,
			GetTime = function()
				return c.now
			end,
		}

		-- Applies the takes the client held back (c.deferred), in the order they were sent.
		function c.ApplyDeferred()
			local list = c.deferredTakes
			c.deferredTakes = {}
			for _, t in ipairs(list) do
				local m = c.mails[t.i]
				if m and m.items then
					m.items[t.slot] = nil
				end
			end
		end
		FSM._api = {}
		for name, fn in pairs(raw) do
			FSM._api[name] = function(...)
				c.calls[#c.calls + 1] = name
				return fn(...)
			end
		end
		return c
	end

	local function CountCalls(c, name)
		local n = 0
		for i = 1, #c.calls do
			if c.calls[i] == name then
				n = n + 1
			end
		end
		return n
	end

	local function CountMutating(c)
		local n = 0
		for i = 1, #c.calls do
			if MUTATING[c.calls[i]] then
				n = n + 1
			end
		end
		return n
	end

	-- A fake widget: WoW methods are capitalised and return no-ops; the state the tests read is kept in fields.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {}, _enabled = true, _alpha = 1 }
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetStringWidth" then return function() return 40 end end
				if k == "GetStringHeight" then return function() return 14 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetID" then return function() return 1 end end
				if k == "EnableMouse" then return function(self, on) self._mouse = (on and true) or false end end
				if k == "IsMouseEnabled" then return function(self) return self._mouse == true end end
				if k == "SetColorTexture" then return function(self, r, g, b, a) self._texColor = { r, g, b, a } end end
				if k == "SetTexture" then return function(self, tex) self._texture = tex end end
				if k == "GetTexture" then return function(self) return self._texture end end
				if k == "SetVertexColor" then return function(self, r, g, b, a) self._vcolor = { r, g, b, a } end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function(self) return self._alpha end end
				if k == "SetAlpha" then return function(self, a) self._alpha = a end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "SetTextColor" then return function(self, r, g, b, a) self._color = { r, g, b, a } end end
				if k == "SetEnabled" then return function(self, on) self._enabled = (on and true) or false end end
				if k == "IsEnabled" then return function(self) return self._enabled end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "HookScript" then
					return function(self, ev, fn)
						self._scripts[ev] = fn
						self._hooks = self._hooks or {}
						self._hooks[ev] = self._hooks[ev] or {}
						table.insert(self._hooks[ev], fn)
					end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				-- Anchors are recorded with their arguments as they were given, so a test can read where a frame sits.
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetPoint" then
					return function(self, ...)
						self._points = self._points or {}
						self._points[#self._points + 1] = { ... }
					end
				end
				return function() end
			end,
		})
	end

	-- The fake frame tree is installed for the duration of each test (the window creates rows lazily). A frame made
	-- with a parent is kept in the parent's _children, so a test can find a section's host and its controls.
	local function InstallFakes()
		_G.CreateFrame = function(kind, _, parent)
			local w = NewWidget(kind)
			if type(parent) == "table" then
				w._parent = parent
				parent._children = parent._children or {}
				parent._children[#parent._children + 1] = w
			end
			return w
		end
	end

	local function RemoveFakes()
		_G.CreateFrame = savedCreateFrame
	end

	local lastDialog = nil
	local autoConfirm = true

	local function Run(name, fn)
		Test(name, function()
			InstallFakes()
			lastDialog = nil
			autoConfirm = true
			local Dialog = Agio.Theme and Agio.Theme.Dialog
			local savedShow = Dialog and Dialog.Show
			if Dialog then
				Dialog.Show = function(opts)
					lastDialog = opts
					if autoConfirm and type(opts.onOk) == "function" then
						opts.onOk()
					end
					return { Hide = function() end }
				end
			end
			local ok, err = pcall(fn)
			if Dialog then
				Dialog.Show = savedShow
			end
			RemoveFakes()
			if not ok then
				error(err, 0)
			end
		end)
	end

	local function Fresh()
		-- The take queue lives in the FSM: a queue left by an earlier test would hold the next one, so it is emptied too.
		FSM.StopByUser()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		Agio.db.mailAltMemory = nil
		Agio.db.mailAlts = nil
		Agio.db.mailHistory = {}
		Agio.db.mailFavorites = {}
		Agio.db.mailHiddenContacts = {}
		if Agio.MODULES.MailHistory then
			Agio.MODULES.MailHistory.ResetForTests()
		end
	end

	-- Captures the toasts (Agio.Kit.Notify) raised while fn runs: { message, kind } per call.
	local function CaptureToasts(fn)
		local out = {}
		local savedNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(message, kind)
			out[#out + 1] = { message = tostring(message), kind = kind }
		end
		local ok, err = pcall(fn)
		Agio.Kit.Notify = savedNotify
		if not ok then
			error(err, 0)
		end
		return out
	end

	-- Builds the window once (it opens shown) and resets the session state the tests share.
	local function Setup(opts)
		Fresh()
		local c = NewClient(opts or {})
		if not MailPanel.Controller then
			Agio.UI.ToggleMail()
		end
		local ctl = MailPanel.Controller
		ctl.CloseReader("test")
		-- Every test starts on Buzón, Entrada, Enviar lo marcado (the section is session state of the window).
		ctl.Frame():SetSection("open")
		ctl.SetBoxView("in")
		ctl.SetSendChoice("sel")
		ctl.ClearSelection()
		ctl.SetMoneyCopper(0)
		ctl.Widgets.toInput:SetText("Amigo Uno")
		ctl.Widgets.sendSearchBox:SetText("")
		ctl.Refresh()
		return c
	end

	local function Ctl()
		return MailPanel.Controller
	end

	local function FindInboxRow(index)
		local rows = Ctl().InboxRows()
		for i = 1, #rows do
			if rows[i]._shown and rows[i]._index == index then
				return rows[i]
			end
		end
		return nil
	end

	local function FindPreviewRow(itemID)
		local rows = Ctl().PreviewRows()
		for i = 1, #rows do
			if rows[i]._shown and rows[i]._itemID == itemID then
				return rows[i]
			end
		end
		return nil
	end

	local function Click(widget)
		local fn = widget._scripts.OnClick
		AssertTrue(type(fn) == "function", "the widget has an OnClick handler")
		fn(widget)
	end

	-- Captures the notices of the window (toasts) while fn runs: their texts, in order. A chat line in the same
	-- window is an error: user feedback is a toast, never chat (Agio.Print is for slash commands only).
	local function CaptureNotices(fn)
		local toasts
		local savedChat = Agio.Print
		Agio.Print = function(msg)
			error("chat line in the mail window: " .. tostring(msg), 0)
		end
		local ok, err = pcall(function()
			toasts = CaptureToasts(fn)
		end)
		Agio.Print = savedChat
		if not ok then
			error(err, 0)
		end
		local out = {}
		for i = 1, #toasts do
			out[i] = toasts[i].message
		end
		return out
	end

	local function Contains(list, text)
		for i = 1, #list do
			if list[i] == text then
				return true
			end
		end
		return false
	end

	-- Runs fn with the client locale set to the given value (Agio.Strings follows the client when uiLanguage is auto).
	local function InLocale(locale, fn)
		local saved = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Types text into the Buzón search box the way the client does: the text is set, then its OnTextChanged hooks run.
	local function TypeSearch(box, text)
		box:SetText(text)
		for _, fn in ipairs(box._hooks and box._hooks.OnTextChanged or {}) do
			fn(box)
		end
	end

	-- Calls fn once for every fake widget under root: its children and the widgets held in its fields (labels, icons).
	local function EachWidget(root, fn)
		local seen = {}
		local function Walk(node)
			if seen[node] then
				return
			end
			seen[node] = true
			fn(node)
			for _, child in ipairs(node._children or {}) do
				Walk(child)
			end
			for key, value in pairs(node) do
				if key ~= "_parent" and type(value) == "table" and value._kind then
					Walk(value)
				end
			end
		end
		Walk(root)
	end

	-- The horizontal offset of the last RIGHT anchor a fake widget was given (the title bar places its buttons so).
	local function RightOffset(widget)
		local found = nil
		for _, p in ipairs(widget._points or {}) do
			if p[1] == "RIGHT" then
				found = p[4]
			end
		end
		return found
	end

	-- The shown button under root (searched through the children) whose label reads text.
	local function FindButton(root, text)
		local found = nil
		EachWidget(root, function(node)
			if not found and node._kind == "Button" and node._shown and node._label and node._label._text == text then
				found = node
			end
		end)
		return found
	end


	-- Runs the queued timers of one delay (all of them when delay is nil), in order, the way the client fires them.
	-- Returns how many ran; a timer that schedules another one of the same delay keeps the loop going.
	local function RunTimers(c, delay)
		local runs = 0
		while true do
			local idx = nil
			for i = 1, #c.timers do
				if delay == nil or c.timers[i].delay == delay then
					idx = i
					break
				end
			end
			if not idx then
				return runs
			end
			runs = runs + 1
			assert(runs <= 100, "the timers do not settle")
			local t = table.remove(c.timers, idx)
			t.fn()
		end
	end

	-- Captures the structured entries of several events (Agio.Log) while fn runs. Not nestable with CaptureLog.
	local function CaptureEvents(events, fn)
		local out = {}
		Agio.Log = function(level, mod, evt, msg, data, duration, op)
			if events[evt] then
				out[#out + 1] = { event = evt, level = level, data = data, duration = duration }
			end
			return savedLog(level, mod, evt, msg, data, duration, op)
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then
			error(err, 0)
		end
		return out
	end

	-- Captures structured log entries of one event (Agio.Log) while fn runs.
	local function CaptureLog(event, fn)
		local out = {}
		Agio.Log = function(level, mod, evt, msg, data, duration, op)
			if evt == event then
				out[#out + 1] = { level = level, data = data, duration = duration }
			end
			return savedLog(level, mod, evt, msg, data, duration, op)
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then
			error(err, 0)
		end
		return out
	end

	local function WithPlayer(fn)
		local saved = {}
		for i = 1, #PLAYER_GLOBALS do
			saved[PLAYER_GLOBALS[i]] = _G[PLAYER_GLOBALS[i]]
		end
		_G.UnitName = function() return "Lumen", "Ventisca" end
		_G.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
		_G.UnitFactionGroup = function() return "Alliance", "Alianza" end
		_G.UnitClass = function() return "Mage", "MAGE" end
		_G.UnitLevel = function() return 60 end
		_G.IsInGuild = function() return false end
		local ok, err = pcall(fn)
		for i = 1, #PLAYER_GLOBALS do
			_G[PLAYER_GLOBALS[i]] = saved[PLAYER_GLOBALS[i]]
		end
		if not ok then
			error(err, 0)
		end
	end

	-- =========================================================================
	-- Reader
	-- =========================================================================
	Run("Mail panel: a click on an inbox row opens the reader with the body and the attachments", function()
		local c = Setup()
		local ctl = Ctl()
		local row = FindInboxRow(2)
		AssertTrue(row ~= nil, "the row of mail 2 is listed")
		local logs = CaptureLog("mail.read.open", function()
			Click(row)
		end)
		local mail, index = ctl.Reader()
		AssertEq(index, 2, "the reader holds mail 2")
		AssertEq(mail.subject, "Regalo", "the subject")
		AssertEq(ctl.Widgets.readerBox._shown, true, "the reader is shown over the list")
		AssertEq(ctl.Widgets.bodyTxt._text, "Hola, aqui tienes el hilo.", "the body is shown")
		AssertEq(ctl.Widgets.attachBtns[1]._shown, true, "first attachment slot shown")
		AssertEq(ctl.Widgets.attachBtns[1]._item.name, "Hilo de Lino", "first attachment")
		AssertEq(ctl.Widgets.attachBtns[2]._item.count, 3, "second attachment count")
		AssertEq(ctl.Widgets.attachBtns[3]._shown, false, "no third slot")
		AssertEq(CountCalls(c, "GetInboxText") >= 1, true, "the body was read from the client")
		AssertEq(#logs, 1, "one mail.read.open entry")
		AssertEq(logs[1].level, "info", "mail.read.open is info")
		AssertEq(logs[1].data.sender, nil, "the log holds no sender")
		AssertEq(logs[1].data.body, nil, "the log holds no body")
		AssertTrue(type(logs[1].duration) == "number", "the log holds a duration")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Back returns to the list and logs mail.read.close", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(1))
		local logs = CaptureLog("mail.read.close", function()
			Click(ctl.Widgets.backBtn)
		end)
		AssertEq(ctl.Reader(), nil, "the reader is closed")
		AssertEq(ctl.Widgets.readerBox._shown, false, "the list is back")
		AssertEq(#logs, 1, "one mail.read.close entry")
		AssertEq(logs[1].data.reason, "back", "the close reason")
	end)

	Run("Mail panel: the open reader has the panel background, takes the mouse above the list and hides the list", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindInboxRow(2))
		AssertEq(w.readerBox._shown, true, "the reader is shown")
		AssertEq(w.inboxBox._shown, false, "the list is hidden while the reader is open")
		AssertEq(w.readerBox._mouse, true, "the reader takes the mouse, so rows behind it are not clicked")
		AssertTrue(w.readerBox:GetFrameLevel() > w.inboxBox:GetFrameLevel(), "the reader sits above the list")
		-- The reader's background is painted by Theme.Paint("popup", { kind = "section" }): its painter background texture.
		local bg = w.readerBox._agioBg
		AssertTrue(bg ~= nil and bg._shown ~= false, "the reader has a solid background from the painter popup role")
		local bgColour = bg._vcolor or bg._texColor
		AssertTrue(bgColour ~= nil, "the background carries the panel tint")
		AssertEq(bgColour[4], select(4, Agio.Theme.Get("panel")), "the background keeps the panel tint's own alpha")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: closing the reader with Back shows the list again", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindInboxRow(1))
		Click(w.backBtn)
		AssertEq(w.readerBox._shown, false, "the reader is hidden")
		AssertEq(w.inboxBox._shown, true, "the list is shown again")
	end)

	Run("Mail panel: an inbox update while the reader is open keeps the list hidden", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindInboxRow(1))
		ctl.OnInboxUpdate()
		ctl.Refresh()
		AssertTrue(ctl.Reader() ~= nil, "the reader is still open")
		AssertEq(w.readerBox._shown, true, "the reader is still shown")
		AssertEq(w.inboxBox._shown, false, "the list does not reappear under the reader")
		ctl.CloseReader("test")
		AssertEq(w.inboxBox._shown, true, "the list returns when the reader closes")
	end)

	Run("Mail panel: the mail leaving the inbox while open closes the reader and shows the list", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindInboxRow(4))
		table.remove(c.mails, 4)
		local logs = CaptureLog("mail.read.close", function()
			ctl.OnInboxUpdate()
		end)
		AssertEq(ctl.Reader(), nil, "the reader closed because its mail is gone")
		AssertEq(w.readerBox._shown, false, "the reader is hidden")
		AssertEq(w.inboxBox._shown, true, "the list is shown again")
		AssertEq(#logs, 1, "one mail.read.close entry")
		AssertEq(logs[1].data.reason, "gone", "the close reason")
	end)

	Run("Mail panel: hiding the window with the reader open shows the list on the next open", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local f = ctl.Frame()
		Click(FindInboxRow(1))
		-- The stub does not fire OnHide/OnShow by itself: run the handlers the way the client does.
		f:Hide()
		f._scripts.OnHide(f)
		AssertEq(ctl.Reader(), nil, "hiding the window closes the reader")
		AssertEq(w.readerBox._shown, false, "the reader is hidden")
		AssertEq(w.inboxBox._shown, true, "the list is shown while the window is hidden")
		f:Show()
		f._scripts.OnShow(f)
		AssertEq(w.inboxBox._shown, true, "the list is shown when the window opens again")
		AssertEq(w.readerBox._shown, false, "the reader stays closed")
	end)

	Run("Mail panel: a COD mail shows the amount due in the reader and disables every take", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(3))
		AssertEq(ctl.Widgets.takeAllBtn._enabled, false, "Take all is disabled on COD")
		AssertEq(ctl.Widgets.deleteBtn._enabled, false, "Delete is disabled on COD")
		AssertTrue(ctl.Widgets.rdMoney._text ~= "", "the COD amount line is shown")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Delete is enabled only on an empty mail; Take all is enabled on gold or items", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(4))
		AssertEq(ctl.Widgets.deleteBtn._enabled, true, "an empty mail can be deleted")
		AssertEq(ctl.Widgets.takeAllBtn._enabled, false, "an empty mail has nothing to take")
		Click(FindInboxRow(1))
		AssertEq(ctl.Widgets.deleteBtn._enabled, false, "a mail with gold cannot be deleted")
		AssertEq(ctl.Widgets.takeAllBtn._enabled, true, "a gold-only mail can be taken")
		Click(FindInboxRow(2))
		AssertEq(ctl.Widgets.deleteBtn._enabled, false, "a mail with attachments cannot be deleted")
		AssertEq(ctl.Widgets.takeAllBtn._enabled, true, "a mail with attachments can be taken")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: the reader survives taking gold (stable key) and follows its mail after an index shift", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		-- Mail 1 leaves the inbox before the next update: mail 2 moves to index 1.
		table.remove(c.mails, 1)
		ctl.OnInboxUpdate()
		local mail, index = ctl.Reader()
		AssertTrue(mail ~= nil, "the reader is still open")
		AssertEq(index, 1, "the reader follows the mail to its new index")
		AssertEq(mail.subject, "Regalo", "the same mail")
		ctl.CloseReader("test")
	end)

	-- Mail 2 with three attachments (slots 1..3): the take-all chain and the right click work on it.
	local function ThreeItemMails()
		local m = Mails()
		m[2].items = {
			{ name = "Hilo de Lino", itemID = 1001, icon = 1, count = 5, link = "|Hitem:1001|" },
			{ name = "Piedra de Luz", itemID = 1002, icon = 2, count = 3, link = "|Hitem:1002|" },
			{ name = "Hilo de Seda", itemID = 1003, icon = 3, count = 2, link = "|Hitem:1003|" },
		}
		return m
	end

	-- =========================================================================
	-- Take items (one engine call, the reader closes), refusals, the bags-full notice, no timers
	-- =========================================================================
	local function MutatingCalls(c)
		local out = {}
		for i = 1, #c.calls do
			if MUTATING[c.calls[i]] then
				out[#out + 1] = c.calls[i]
			end
		end
		return out
	end

	local function MixedMails()
		return {
			{
				sender = "Amigo Dos", subject = "Mixto", money = 300, cod = 0, daysLeft = 20, hasItem = 1,
				body = "Dinero y hilo.",
				items = { { name = "Hilo de Lino", itemID = 1001, icon = 1, count = 5, link = "|Hitem:1001|" } },
			},
		}
	end

	Run("Mail panel: Take items closes the reader and takes every attachment with one engine call; only the watchdog timer is armed", function()
		local c = Setup({ mails = ThreeItemMails() })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		local timersBefore = #c.timers
		local logs = CaptureEvents({ ["mail.read.takeall"] = true }, function()
			Click(ctl.Widgets.takeAllBtn)
		end)
		AssertEq(ctl.Reader(), nil, "the reader closes")
		AssertEq(ctl.Widgets.readerBox._shown, false, "the reader view is hidden")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 1, "one AutoLootMailItem call for the mail")
		AssertEq(CountCalls(c, "TakeInboxItem"), 0, "no per-slot take")
		AssertEq(CountCalls(c, "TakeInboxMoney"), 0, "no gold call: the mail has no gold")
		AssertEq(#c.timers, timersBefore + 1, "one timer is armed: the watchdog of the take")
		AssertEq(#logs, 1, "one mail.read.takeall entry")
		AssertEq(logs[1].level, "info", "a sent take is info")
		AssertTrue(type(logs[1].duration) == "number", "the entry holds its duration")
	end)

	Run("Mail panel: Take items takes the gold and the attachments of a mail with one AutoLootMailItem call", function()
		local c = Setup({ mails = MixedMails() })
		local ctl = Ctl()
		Click(FindInboxRow(1))
		Click(ctl.Widgets.takeAllBtn)
		local sent = MutatingCalls(c)
		AssertEq(sent[1], "AutoLootMailItem", "one call takes the gold and the attachments together")
		AssertEq(#sent, 1, "nothing else is called")
		AssertEq(ctl.Reader(), nil, "the reader closes")
	end)

	Run("Mail panel: Take items on a COD mail is refused with its notice; nothing is called and the reader stays", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindInboxRow(3))
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.takeAllBtn)
		end)
		AssertEq(CountMutating(c), 0, "no client call")
		AssertTrue(Contains(notices, Str("mail_notice_cod")), "the COD notice is shown")
		AssertTrue(ctl.Reader() ~= nil, "the reader stays open")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Take items with no bag room and no gold is refused once, logged, and the reader stays open", function()
		local c = Setup({ freeSlots = 0 })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		local logs = CaptureEvents({ ["mail.read.takeall.refused"] = true }, function()
			local notices = CaptureNotices(function()
				Click(ctl.Widgets.takeAllBtn)
			end)
			AssertTrue(Contains(notices, Str("mail_notice_bags_full")), "the bags-full notice is shown once")
			AssertEq(#notices, 1, "one notice")
		end)
		AssertEq(CountMutating(c), 0, "no client call")
		AssertTrue(ctl.Reader() ~= nil, "the reader stays open")
		AssertEq(#logs, 1, "one refusal entry")
		AssertEq(logs[1].level, "warn", "a refusal is a warning")
		AssertEq(logs[1].data.reason, "bags_full", "the reason is bags_full")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Take items with gold and no bag room takes the gold, raises one bags-full toast (no chat line) and closes", function()
		local c = Setup({ freeSlots = 0, mails = MixedMails() })
		local ctl = Ctl()
		Click(FindInboxRow(1))
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.takeAllBtn)
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE") -- the client applies the gold take
		end)
		AssertEq(MutatingCalls(c)[1], "TakeInboxMoney", "the gold is taken")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 0, "the items are not requested with no room")
		AssertEq(#notices, 1, "one bags-full toast (CaptureNotices fails on any chat line)")
		AssertEq(notices[1], Str("mail_toast_bags_full"), "it is the bags-full toast")
		AssertEq(FSM.GetState().reason, "bags_full", "the operation is stopped for bags full")
		AssertEq(ctl.Reader(), nil, "the reader closes")
	end)

	Run("Mail panel: an inventory-full error during Take items skips that mail once, with one toast and one log, never retried", function()
		local c = Setup({ mails = ThreeItemMails() })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		local logs = CaptureEvents({ ["fsm.bagsFull"] = true }, function()
			local toasts = CaptureToasts(function()
				FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
				FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
			end)
			AssertEq(#toasts, 1, "the toast is shown once")
			AssertEq(toasts[1].message, Str("mail_toast_bags_full"), "it is the bags-full toast")
		end)
		AssertEq(#logs, 1, "one bags-full entry")
		AssertEq(logs[1].data.source, "queue", "the error came from the queued take")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 1, "the take is never sent again")
	end)

	Run("Mail panel: a partly taken take stays in flight after the inbox update, so a later inventory-full error still stops it", function()
		Setup({ mails = ThreeItemMails(), autoLootOne = true })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(FSM.GetState().queued, 1, "the mail still holds items, so its take is still in flight")
		local toasts = CaptureToasts(function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		end)
		AssertEq(#toasts, 1, "the in-flight take is stopped by the error")
		AssertEq(FSM.GetState().queued, 0, "the queue is emptied by the stop")
	end)

	Run("Mail panel: a right click on one attachment takes only that slot and never starts a second take", function()
		local c = Setup({ mails = ThreeItemMails() })
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindInboxRow(2))
		w.attachBtns[2]._scripts.OnClick(w.attachBtns[2], "LeftButton")
		AssertEq(CountCalls(c, "TakeInboxItem"), 0, "a left click takes nothing")
		w.attachBtns[2]._scripts.OnClick(w.attachBtns[2], "RightButton")
		AssertEq(CountCalls(c, "TakeInboxItem"), 1, "one TakeInboxItem call")
		AssertEq(c.taken[1], 2, "the call takes the clicked slot")
		AssertEq(ctl.IsReadPending(), true, "the pending lock holds until the inbox update")
		ctl.OnInboxUpdate()
		AssertEq(CountCalls(c, "TakeInboxItem"), 1, "the inbox update does not send a second take")
		AssertEq(ctl.IsReadPending(), false, "nothing is pending")
		local mail = ctl.Reader()
		AssertEq(#mail.attachments, 2, "the other two attachments stay")
		AssertEq(mail.attachments[1].name, "Hilo de Lino", "slot 1 is untouched")
		AssertEq(mail.attachments[2].name, "Hilo de Seda", "slot 3 is untouched")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: a slot take holds the pending lock until the inbox update, with no timeout", function()
		local c = Setup()
		local ctl = Ctl()
		local before = #c.timers
		Click(FindInboxRow(2))
		ctl.Widgets.attachBtns[1]._scripts.OnClick(ctl.Widgets.attachBtns[1], "RightButton")
		AssertEq(ctl.IsReadPending(), true, "the slot take is pending")
		AssertEq(#c.timers, before, "no timer is scheduled for the pending lock")
		AssertEq(ctl.Widgets.openAllBtn._enabled, false, "Todo waits for the update")
		ctl.OnInboxUpdate()
		AssertEq(ctl.IsReadPending(), false, "the inbox update clears the lock")
		AssertEq(ctl.Widgets.openAllBtn._enabled, true, "Todo is enabled again")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: the reader's actions schedule no timer and no retry (source guard)", function()
		local fh = assert(io.open("Agio_Mail/UI/MailPanel.lua", "rb"))
		local src = fh:read("*a")
		fh:close()
		local rStart = src:find("-- Reader: open, show, act", 1, true)
		local rEnd = src:find("-- Inbox Dynamic Virtual List", 1, true)
		AssertTrue(rStart ~= nil and rEnd ~= nil and rStart < rEnd, "the reader block is found between its markers")
		local readerBlock = src:sub(rStart, rEnd - 1)
		for _, banned in ipairs({ "After(", "C_Timer" }) do
			AssertTrue(not readerBlock:find(banned, 1, true), "the reader block has no '" .. banned .. "' (no timer or retry)")
		end
		for _, banned in ipairs({ "TAKE_ALL", "READ_PENDING", "Chain", "takeAllItems", "watchdog", "stall" }) do
			AssertTrue(not src:find(banned, 1, true), "the window has no '" .. banned .. "' (no timer, retry or chain)")
		end
	end)

	Run("Mail panel: rows do not open the reader while the FSM is busy (mutual exclusion)", function()
		local c = Setup()
		local ctl = Ctl()
		FSM.StartOpenAll("all")
		AssertTrue(FSM.GetState().state ~= "IDLE", "the FSM is running")
		ctl.OpenReader(2)
		AssertEq(ctl.Reader(), nil, "no reader while Open All runs")
		AssertTrue(#c.mails == 4, "the inbox is untouched")
		FSM.Stop("test_done")
	end)

	-- =========================================================================
	-- Selection
	-- =========================================================================
	Run("Mail panel: a row toggles its item; the header counts it and the preview says Manual selection", function()
		Setup()
		local ctl = Ctl()
		local row = FindPreviewRow(1001)
		AssertTrue(row ~= nil, "the row of item 1001 is listed")
		Click(row)
		AssertEq(ctl.Selection()[1001], true, "the item is selected")
		AssertEq(row._selected, true, "the row is painted as selected")
		AssertEq(row._check._shown, true, "the check mark shows")
		AssertEq(ctl.Widgets.selCountTxt._text, Str("mail_selected_count", 1), "the N selected count")
		Click(row)
		AssertEq(ctl.Selection()[1001], nil, "a second click clears it")
		AssertEq(row._selected, false, "the row is no longer selected")
	end)

	Run("Mail panel: choosing what to send leaves the ignored view, so an ignored item never looks like one to send (#280)", function()
		Setup()
		local ctl = Ctl()
		local function IgnoredRow()
			for _, row in ipairs(ctl.PreviewRows()) do
				if row._shown and row._isIgnored then
					return row
				end
			end
			return nil
		end
		FSM.HideItem(1001, "Hojaplata")
		local ok, err = pcall(function()
			ctl.Refresh()
			AssertEq(FindPreviewRow(1001), nil, "an ignored item is not in the list of items to send")
			Click(ctl.Widgets.sendHeadEye)
			AssertTrue(IgnoredRow() ~= nil, "the eye button lists the ignored items")
			ctl.SetSendChoice("alts")
			AssertEq(IgnoredRow(), nil, "the share-out never lists the ignored items as its own")
			Click(ctl.Widgets.sendHeadEye)
			AssertTrue(IgnoredRow() ~= nil, "the eye button still opens them there")
			ctl.SetSendChoice("sel")
			AssertEq(IgnoredRow(), nil, "and any other choice leaves them too")
		end)
		FSM.UnhideItem(1001)
		if not ok then
			error(err, 0)
		end
	end)

	Run("Mail panel: a selected item that leaves the bags is pruned from the selection", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindPreviewRow(1001))
		Click(FindPreviewRow(1002))
		AssertEq(ctl.Selection()[1002], true, "two items selected")
		c.bag = { BAG[2], BAG[3] } -- item 1001 is gone from the bags
		ctl.Refresh()
		AssertEq(ctl.Selection()[1001], nil, "the vanished item is pruned")
		AssertEq(ctl.Selection()[1002], true, "the other one stays")
	end)

	Run("Mail panel: a blank pattern with no selection and no money sends nothing and says so", function()
		local c = Setup()
		AssertEq(Ctl().SendMode(), "none", "nothing to send")
		local notices = CaptureNotices(function()
			Click(Ctl().Widgets.sendBtn)
		end)
		AssertEq(CountMutating(c), 0, "no client call that changes the game")
		AssertEq(#c.sent, 0, "nothing mailed")
		AssertTrue(Contains(notices, Str("mail_notice_nothing")), "the notice says to tick items, type a pattern or enter money")
	end)

	Run("Mail panel: separators alone are a blank pattern: nothing to send, the list browses every item", function()
		local c = Setup()
		local ctl = Ctl()
		ctl.Widgets.sendSearchBox:SetText(" ; ; ")
		ctl.Refresh()
		AssertEq(ctl.SendMode(), "none", "a box of separators sends nothing")
		AssertTrue(FindPreviewRow(1001) ~= nil and FindPreviewRow(1002) ~= nil, "the browsing list shows every item")
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.sendBtn)
		end)
		AssertEq(#c.sent, 0, "nothing mailed")
		AssertTrue(Contains(notices, Str("mail_notice_nothing")), "the nothing-to-send notice")
		ctl.Widgets.sendSearchBox:SetText("")
	end)

	Run("Mail panel: typed text with nothing ticked only filters the list and never sends (#251)", function()
		local c = Setup()
		local ctl = Ctl()
		ctl.Widgets.sendSearchBox:SetText("lino; seda")
		ctl.Refresh()
		AssertEq(ctl.SendMode(), "none", "a non-blank box with nothing ticked sends nothing")
		AssertTrue(FindPreviewRow(1001) ~= nil, "Hilo de Lino is in the preview")
		AssertTrue(FindPreviewRow(1003) ~= nil, "Hilo de Seda is in the preview")
		AssertEq(FindPreviewRow(1002), nil, "Piedra de Luz is not in the preview")
		AssertEq(ctl.Widgets.sendBtn:IsEnabled(), false, "Enviar is disabled when text is typed and nothing is ticked")
		Click(ctl.Widgets.sendBtn)
		AssertEq(#c.sent, 0, "no mail is sent from typed text")
		AssertEq(#c.picked, 0, "no stack picked")
		ctl.Widgets.sendSearchBox:SetText("")
	end)

	Run("Mail panel: Send follows text, tick, clear and mode without a full redraw and keeps tooltip while disabled (A1)", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		w.sendSearchBox:SetText("Hilo")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, true)
		AssertEq(w.sendBtn:IsEnabled(), false, "disabled after typing with nothing ticked")
		-- Tick one item: Send enables without ctl.Refresh().
		Click(FindPreviewRow(1001))
		AssertEq(w.sendBtn:IsEnabled(), true, "enabled after ticking an item")
		-- Send it; finish the send so the tick clears while text stays, so Send disables.
		Click(w.sendBtn)
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		RunTimers(c, nil)
		AssertEq(FSM.IsBusy(), false, "FSM is idle after MAIL_SEND_SUCCESS")
		AssertEq(w.sendBtn:IsEnabled(), false, "disabled after send clears the tick while text remains")
		-- Tick the second item without a refresh: Send must enable again.
		Click(FindPreviewRow(1003))
		AssertEq(ctl.Selection()[1003], true, "second item is ticked")
		AssertEq(w.sendBtn:IsEnabled(), true, "enabled after ticking second item without Refresh")
		-- Confirm the disabled button opts into hover scripts so its tooltip can show in game.
		local panelSrc = assert(io.open("Agio_Mail/UI/MailPanel.lua", "r")):read("*a")
		AssertTrue(panelSrc:find("sendBtn:SetMotionScriptsWhileDisabled(true)", 1, true) ~= nil,
			"Send button enables motion scripts while disabled")
		w.sendSearchBox:SetText("")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, true)
	end)

	Run("Mail panel: Send box only falls back to fuzzy matching when nothing else matches (A8)", function()
		Setup({
			bag = {
				{ itemID = 2001, name = "Lingote de cobre", stackCount = 1 },
				{ itemID = 2002, name = "Cofre de roble", stackCount = 1 },
			},
		})
		local ctl = Ctl()
		local w = ctl.Widgets
		w.sendSearchBox:SetText("cobre")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, true)
		AssertTrue(FindPreviewRow(2001) ~= nil, "cobre finds Lingote de cobre")
		AssertEq(FindPreviewRow(2002), nil, "cobre does not mix in fuzzy Cofre de roble")
		w.sendSearchBox:SetText("cobfe")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, true)
		AssertTrue(FindPreviewRow(2001) ~= nil, "cobfe falls back to fuzzy Lingote de cobre")
		w.sendSearchBox:SetText("")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, true)
	end)

	Run("Mail panel: clearing the SQL search box refreshes the preview and the browsing list", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		w.sendSearchBox:SetText("Hilo")
		ctl.Refresh()
		AssertEq(FindPreviewRow(1002), nil, "the pattern hides Piedra de Luz")
		-- The box's clear button calls SetText(""), which fires OnTextChanged on the client; the panel's hook refreshes the list.
		w.sendSearchBox:SetText("")
		w.sendSearchBox._scripts.OnTextChanged(w.sendSearchBox, false)
		AssertTrue(FindPreviewRow(1002) ~= nil, "the browsing list shows every item again")
	end)

	Run("Mail panel: Enviar with ticked items and money attaches the money to batch 1 (#251)", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		Click(FindPreviewRow(1001))
		w.goldInput:SetCopper(5)
		AssertEq(ctl.SendMode(), "items_money", "a ticked item and a total: items with money")
		Click(w.sendBtn)
		AssertEq(c.moneySet[1], 5, "the 5 copper ride on the first batch")
		AssertEq(#c.moneySet, 1, "the gold is set once")
		AssertEq(#c.sent, 1, "one mail with the items")
		AssertEq(#c.picked, 1, "the ticked stack was picked")
		w.goldInput:SetCopper(0)
	end)

	Run("Mail panel: a manual selection overrides the SQL pattern and sends only the selected items", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindPreviewRow(1001))
		-- The pattern now hides item 1001 from the list; the selection still sends it, and only it.
		ctl.Widgets.sendSearchBox:SetText("zzz")
		ctl.Refresh()
		AssertEq(ctl.Selection()[1001], true, "the tick survives a pattern that hides its row")
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.sendBtn)
		end)
		AssertEq(#notices, 0, "no notice: the send started")
		AssertEq(#c.sent, 1, "one mail")
		AssertEq(c.sent[1].dest, "Amigo Uno", "to the recipient")
		AssertEq(#c.picked, 1, "one stack picked")
		AssertEq(c.picked[1], 1, "the selected item's stack (slot 1), not the others")
	end)

	Run("Mail panel: a new recipient keeps the manual selection", function()
		Setup()
		local ctl = Ctl()
		Click(FindPreviewRow(1001))
		ctl.Widgets.toInput:SetText("Otro Personaje")
		ctl.Widgets.toInput._scripts.OnTextChanged(ctl.Widgets.toInput, true)
		AssertEq(ctl.Selection()[1001], true, "the selection is kept across recipient changes")
	end)

	-- =========================================================================
	-- Gold field and Enviar Dinero
	-- =========================================================================
	Run("Mail panel: the gold field reads a typed amount as gold, silver and copper boxes, and zeros when cleared", function()
		Setup()
		local w = Ctl().Widgets
		w.goldInput:SetCopper(1234567)
		AssertEq(w.goldInput.gold:GetText(), "123", "the gold box holds 123 gold")
		AssertEq(w.goldInput.silver:GetText(), "45", "the silver box holds 45")
		AssertEq(w.goldInput.copper:GetText(), "67", "the copper box holds 67")
		AssertEq(w.goldInput:GetCopper(), 1234567, "the field reads the typed amount in copper")
		w.goldInput:SetCopper(0)
		AssertEq(w.goldInput.gold:GetText(), "0", "an empty field shows the zeros of the prototype")
	end)

	-- The gold field's cap follows the money: the money the character carries less one postage. The postage is the
	-- client's GetSendMailPrice, 30 copper when the client does not give one. Each test clears the cap it sets.
	local function TypeGold(edit, text)
		edit:SetText(text)
		edit._scripts.OnTextChanged(edit, true)
	end
	local function ClearCap(w)
		w.goldInput:SetCopper(0)
	end

	Run("Mail panel: the gold field is clamped live to the money less one postage: 1203910239123 with 100g is 99g 99s 70c", function()
		local c = Setup({ money = 1000000 })
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		TypeGold(w.goldInput.gold, "1203910239123")
		AssertEq(w.goldInput:GetCopper(), 999970, "100g less the 30 copper postage")
		AssertEq(w.goldInput.gold:GetText(), "99", "gold 99")
		AssertEq(w.goldInput.silver:GetText(), "99", "silver 99")
		AssertEq(w.goldInput.copper:GetText(), "70", "copper 70")
		AssertEq(c.price, 30, "the client postage is 30 copper in this test")
		ClearCap(w)
	end)

	Run("Mail panel: gold-only overflow: 150 gold with 100g clamps the total to the money less the postage", function()
		Setup({ money = 1000000 })
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		TypeGold(w.goldInput.gold, "150")
		AssertEq(w.goldInput:GetCopper(), 999970, "the total, not only the gold, is clamped")
		AssertEq(w.goldInput.gold:GetText(), "99", "gold 99")
		AssertEq(w.goldInput.silver:GetText(), "99", "silver 99")
		AssertEq(w.goldInput.copper:GetText(), "70", "copper 70")
		ClearCap(w)
	end)

	Run("Mail panel: the postage is read from GetSendMailPrice: 50 copper postage gives a cap of 999950", function()
		local c = Setup({ money = 1000000 })
		c.price = 50
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		TypeGold(w.goldInput.gold, "1203910239123")
		AssertEq(w.goldInput:GetCopper(), 999950, "100g less the client's 50 copper postage")
		AssertEq(w.goldInput.copper:GetText(), "50", "copper 50")
		ClearCap(w)
	end)

	Run("Mail panel: postage API absent: the cap falls back to 30 copper of postage", function()
		local c = Setup({ money = 1000000 })
		c.price = nil
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		AssertEq(FSM._api.GetSendMailPrice(), nil, "the client gives no postage")
		TypeGold(w.goldInput.gold, "1203910239123")
		AssertEq(w.goldInput:GetCopper(), 999970, "the 30 copper fallback")
		ClearCap(w)
	end)

	Run("Mail panel: a change of money while the panel is open re-clamps the gold field; a closed panel is left alone", function()
		local c = Setup({ money = 1000000 })
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		TypeGold(w.goldInput.gold, "1203910239123")
		AssertEq(w.goldInput:GetCopper(), 999970, "clamped to 100g less the postage")
		c.money = 500000
		MailPanel.OnPlayerMoney()
		AssertEq(w.goldInput:GetCopper(), 499970, "50g less the postage: the field follows the money")
		AssertEq(w.goldInput.gold:GetText(), "49", "gold 49")
		AssertEq(w.goldInput.silver:GetText(), "99", "silver 99")
		AssertEq(w.goldInput.copper:GetText(), "70", "copper 70")
		Ctl().Frame():Hide()
		w.goldInput:SetCopper(499970)
		c.money = 100
		MailPanel.OnPlayerMoney()
		AssertEq(w.goldInput:GetCopper(), 499970, "a closed panel does not re-clamp")
		ClearCap(w)
	end)

	Run("Mail panel: the gold amount stays while the player changes section, and only closing the window empties it", function()
		Setup({ money = 1000000 })
		MailPanel.OnMailShow()
		local w = Ctl().Widgets
		TypeGold(w.goldInput.gold, "150")
		AssertEq(w.goldInput:GetCopper(), 999970, "the amount is set before the close")
		for _, id in ipairs({ "open", "alts", "send" }) do
			Ctl().Frame():SetSection(id)
			-- The offline frames do not pass a hide on to their children: run the bottom bar's own handlers.
			for _, fn in ipairs(w.bottomBar._hooks and w.bottomBar._hooks.OnHide or {}) do
				fn(w.bottomBar)
			end
			AssertEq(w.goldInput:GetCopper(), 999970, "the amount stays in the section " .. id)
		end
		Ctl().Frame():SetSection("open")
		local onHide = Ctl().Frame():GetScript("OnHide")
		onHide(Ctl().Frame())
		AssertEq(w.goldInput:GetCopper(), 0, "the close resets the amount")
		AssertEq(w.goldInput.gold:GetText(), "0", "the gold part shows 0 again")
		ClearCap(w)
	end)

	Run("Mail panel: Enviar with a total and nothing picked sends the money alone through MailFSM.Send once", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		AssertEq(w.sendBtn._enabled, true, "Enviar is always enabled")
		AssertEq(ctl.SendMode(), "none", "no total and no items: nothing")
		w.goldInput:SetCopper(5)
		AssertEq(ctl.SendMode(), "money", "a total with no items is the money route")
		local calls, requests = 0, {}
		local original = FSM.Send
		FSM.Send = function(request)
			calls = calls + 1
			requests[#requests + 1] = request
			return original(request)
		end
		local ok, err = pcall(function()
			Click(w.sendBtn)
		end)
		FSM.Send = original
		AssertTrue(ok, "the click ran: " .. tostring(err))
		AssertEq(calls, 1, "MailFSM.Send was called once")
		AssertEq(requests[1].money, 5, "the total goes in the request")
		AssertEq(next(requests[1].selection or {}), nil, "no item is selected")
		AssertEq(#c.moneySet, 1, "the gold was set once")
		AssertEq(c.moneySet[1], 5, "5 copper")
		AssertEq(#c.sent, 1, "one mail")
		AssertEq(CountCalls(c, "PickupContainerItem"), 0, "no item was attached")
		AssertEq(#c.picked, 0, "the bags were not touched")
	end)

	Run("Mail panel: with a selection, Enviar takes the items route and never the money-only route", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		w.goldInput:SetCopper(5)
		Click(FindPreviewRow(1001))
		AssertEq(ctl.SendMode(), "items_money", "a selection with money is the items route")
		local moneyCalls = 0
		local original = FSM.StartMoneySend
		FSM.StartMoneySend = function(...)
			moneyCalls = moneyCalls + 1
			return original(...)
		end
		Click(w.sendBtn)
		FSM.StartMoneySend = original
		AssertEq(moneyCalls, 0, "StartMoneySend is not used")
		AssertEq(c.moneySet[1], 5, "the money rides on the item batch")
		AssertEq(#c.picked, 1, "the selected stack was picked")
		w.goldInput:SetCopper(0)
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		ctl.ClearSelection()
	end)

	Run("Mail panel: the Enviar tooltip says what the click will do now", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local savedTip = _G.GameTooltip
		local tip = { lines = {} }
		function tip.SetOwner(self, owner, anchor) self.owner = owner; self.anchor = anchor end
		function tip.SetText(self, text) self.lines[1] = text end
		function tip.Show() end
		function tip.Hide() end
		_G.GameTooltip = tip
		local function Hover()
			w.sendBtn._scripts.OnEnter(w.sendBtn)
			return tip.lines[1]
		end
		local ok, err = pcall(function()
			AssertEq(Hover(), Str("mail_notice_nothing"), "nothing to send: the tooltip says so")
			w.sendSearchBox:SetText("Hilo")
			ctl.Refresh()
			AssertEq(Hover(), Str("mail_send_tip_pick"), "typed text with nothing ticked: the tooltip gives the reason")
			w.goldInput:SetCopper(5)
			AssertEq(Hover(), Str("mail_send_tip_pick"), "typed text with nothing ticked and money: still disabled with reason")
			w.sendSearchBox:SetText("")
			ctl.Refresh()
			AssertEq(Hover(), Str("mail_send_tip_money"), "only a total: money only")
		end)
		_G.GameTooltip = savedTip
		w.goldInput:SetCopper(0)
		if not ok then
			error(err, 0)
		end
	end)

	Run("Mail panel: the gold field clears only when the send succeeds with the gold", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		w.goldInput:SetCopper(59907)
		Click(FindPreviewRow(1001))
		Click(w.sendBtn)
		AssertEq(c.moneySet[1], 59907, "the total goes with the first batch")
		AssertEq(w.goldInput:GetCopper(), 59907, "the field stays while the mail is in flight")

		FSM.OnWoWEvent("MAIL_FAILED")
		AssertEq(w.goldInput:GetCopper(), 59907, "a failed send keeps the field so the player can retry")
		AssertEq(ctl.Selection()[1001], true, "a failed send keeps the selection")

		Click(w.sendBtn)
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(w.goldInput:GetCopper(), 0, "a success that carried the gold clears the field")
		AssertEq(ctl.Selection()[1001], nil, "the selection clears after the last batch")
	end)

	Run("Mail panel: the funds check refuses the amount and postage before any client call", function()
		local c = Setup({ money = 1000 })
		local ctl = Ctl()
		local w = ctl.Widgets
		w.goldInput:SetCopper(5000)
		local notices = CaptureNotices(function()
			Click(w.sendBtn)
		end)
		AssertEq(CountMutating(c), 0, "nothing was called")
		AssertTrue(Contains(notices, Str("mail_notice_funds")), "the notice says there is not enough money")
		w.goldInput:SetCopper(0)
	end)

	Run("Mail panel: Enviar todo (mode all) passes the typed gold as money and the default subject to MailFSM.Send", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.SetSendChoice("all")
		w.goldInput:SetCopper(5000)
		local calls = {}
		local original = FSM.Send
		FSM.Send = function(request)
			calls[#calls + 1] = request
			return original(request)
		end
		local ok, err = pcall(function()
			Click(w.sendBtn)
		end)
		FSM.Send = original
		AssertTrue(ok, "the click ran: " .. tostring(err))
		AssertEq(#calls, 1, "MailFSM.Send was called once")
		AssertEq(calls[1].dest, "Amigo Uno", "the typed recipient")
		AssertEq(calls[1].all, true, "every non-ignored item: the all mode")
		AssertEq(calls[1].subject, Str("mail_default_subject"), "the default subject, as Enviar uses")
		AssertTrue(calls[1].subject ~= 5000, "the gold is not the subject")
		AssertEq(calls[1].money, 5000, "the typed gold in copper goes in money")
		AssertEq(calls[1].selection, nil, "no manual selection: the whole bag")
		AssertEq(c.moneySet[1], 5000, "the client attaches the gold to the first mail")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(w.goldInput:GetCopper(), 0, "a success that carried the gold clears the field")
	end)

	Run("Mail panel: Enviar todo with more gold than the funds shows the funds notice and sends nothing", function()
		local c = Setup({ money = 1000 })
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.SetSendChoice("all")
		w.goldInput:SetCopper(5000)
		local notices = CaptureNotices(function()
			Click(w.sendBtn)
		end)
		AssertEq(CountMutating(c), 0, "nothing was called")
		AssertTrue(Contains(notices, Str("mail_notice_funds")), "the notice says there is not enough money")
		w.goldInput:SetCopper(0)
	end)

	-- =========================================================================
	-- Take items queue in the window (validation O2.5 and O4): queued notices, locks, status, toast, errors
	-- =========================================================================
	Run("Mail panel: Take items on a mail while a take is in flight closes the reader with no toast: the mark says it is queued", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(1))
		local before = CountMutating(c)
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.takeAllBtn)
		end)
		AssertEq(#notices, 0, "no info toast for a queued take")
		AssertEq(ctl.Reader(), nil, "the reader closes")
		AssertEq(CountMutating(c), before, "the queued mail makes no client call")
		AssertEq(FSM.GetState().queued, 2, "the queue holds the take in flight and the queued mail")
		FSM.StopByUser()
	end)

	Run("Mail panel: Take items on a mail that is already queued says so, keeps the reader open and calls nothing", function()
		local c = Setup({ autoLootOne = true })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(2))
		local before = CountMutating(c)
		local notices = CaptureNotices(function()
			Click(ctl.Widgets.takeAllBtn)
		end)
		AssertEq(#notices, 1, "one notice")
		AssertTrue(Contains(notices, Str("mail_notice_queued_already")), "the already-queued notice is shown")
		AssertTrue(ctl.Reader() ~= nil, "the reader stays open")
		AssertEq(CountMutating(c), before, "no client call")
		AssertEq(FSM.GetState().queued, 1, "the queue did not grow")
		ctl.CloseReader("test")
		FSM.StopByUser()
	end)

	Run("Mail panel: Take all is enabled while the FSM runs, disabled on COD and while a reader lock is pending", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		FSM.StartOpenAll("all")
		AssertTrue(FSM.GetState().state ~= "IDLE", "Open All runs")
		ctl.Refresh()
		AssertEq(ctl.Widgets.takeAllBtn._enabled, true, "take all stays enabled while Open All runs")
		ctl.CloseReader("test")
		FSM.Stop("test_done")

		Setup()
		Click(FindInboxRow(3))
		AssertEq(ctl.Widgets.takeAllBtn._enabled, false, "a COD mail: take all is disabled")
		ctl.CloseReader("test")

		Setup()
		Click(FindInboxRow(2))
		ctl.Widgets.attachBtns[1]._scripts.OnClick(ctl.Widgets.attachBtns[1], "RightButton")
		AssertEq(ctl.IsReadPending(), true, "the slot take is pending")
		AssertEq(ctl.Widgets.takeAllBtn._enabled, false, "a reader lock pending: take all is disabled")
		ctl.OnInboxUpdate()
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Todo is the filled button while it can run and plain while the take queue waits; the Buzón segment fills its side", function()
		Setup()
		local ctl = Ctl()
		ctl.Refresh()
		AssertEq(ctl.Widgets.openAllBtn._variant, "primary", "Todo is filled when it can run")
		AssertEq(ctl.Widgets.openGoldBtn._variant, "default", "Oro is a plain button")
		AssertEq(ctl.Widgets.viewInBtn._variant, "primary", "Entrada is the filled side of the segment")
		AssertEq(ctl.Widgets.viewHistBtn._variant, "ghost", "Historial is plain while Entrada shows")
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(1))
		Click(ctl.Widgets.takeAllBtn)
		ctl.Refresh()
		AssertEq(ctl.Widgets.openAllBtn._variant, "default", "Todo is plain while the queue waits")
		FSM.StopByUser()
		ctl.Refresh()
		AssertEq(ctl.Widgets.openAllBtn._variant, "primary", "Todo is filled again once the queue is empty")
	end)

	Run("Mail panel: with a take queue, Todo and Oro are disabled until it is empty", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(1))
		Click(ctl.Widgets.takeAllBtn)
		ctl.Refresh()
		AssertEq(ctl.Widgets.openAllBtn._enabled, false, "Todo is disabled")
		AssertEq(ctl.Widgets.openGoldBtn._enabled, false, "Oro is disabled")
		FSM.StopByUser()
		ctl.Refresh()
		AssertEq(ctl.Widgets.openAllBtn._enabled, true, "Open All is enabled again once the queue is empty")
	end)

	Run("Mail panel: the Stop button always reads Stop and empties the take queue before it stops", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(1))
		Click(ctl.Widgets.takeAllBtn)
		ctl.Refresh()
		AssertEq(ctl.Widgets.stopBtn._label._text, Str("mail_stop"), "the label is Stop")
		local before = CountMutating(c)
		local logs = CaptureEvents({ ["mail.queue.cleared"] = true }, function()
			Click(ctl.Widgets.stopBtn)
		end)
		AssertEq(#logs, 1, "the queue is cleared once")
		AssertEq(logs[1].data.reason, "user_stop", "by the user's stop")
		AssertEq(FSM.GetState().queued, 0, "the queue is empty")
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(CountMutating(c), before, "no queued take starts afterwards")
	end)

	Run("Mail panel: a mail in the take queue carries the queued mark on its row until the queue lets it go", function()
		Setup({ autoLootOne = true })
		local ctl = Ctl()
		local function RowText(index)
			for _, row in ipairs(ctl.InboxRows()) do
				if row._shown and row._index == index then
					return row._subj._text
				end
			end
			return nil
		end
		local mark = Str("mail_row_queued")
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		AssertEq(FSM.GetState().queued, 1, "the take is in the queue")
		AssertTrue(RowText(2) ~= nil and RowText(2):find(mark, 1, true) ~= nil, "the queued row carries the queued mark")
		AssertTrue(RowText(1) ~= nil and RowText(1):find(mark, 1, true) == nil, "the other rows do not")
		FSM.StopByUser()
		AssertEq(FSM.GetState().queued, 0, "Stop empties the queue")
		AssertTrue(RowText(2) ~= nil and RowText(2):find(mark, 1, true) == nil, "the mark clears with the queue")
	end)

	Run("Mail panel: the status line shows the queue count, and joins it to a running Open All", function()
		Setup({ autoLootOne = true })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		ctl.Refresh()
		AssertEq(ctl.Widgets.statusTxt._text, Str("mail_status_queue", 1), "the queue count alone: the take in flight")
		FSM.StopByUser()

		Setup({ autoLootOne = true })
		ctl = Ctl()
		Click(FindInboxRow(2))
		FSM.StartOpenAll("all")
		Click(ctl.Widgets.takeAllBtn)
		ctl.Refresh()
		local text = ctl.Widgets.statusTxt._text
		AssertEq(text, Str("mail_status_queue", 1), "the queue text shows without the Open All skipped/opened text: " .. text)
		FSM.StopByUser()
	end)

	Run("Mail panel: a bags-full stop raises one warning toast and never a chat line", function()
		Setup({ autoLootOne = true })
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		local toasts = CaptureToasts(function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		end)
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].message, Str("mail_toast_bags_full"), "it is the bags-full toast")
		AssertEq(toasts[1].kind, "warn", "a warning")

		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		local notices = CaptureNotices(function()
			FSM.OnWoWEvent("UI_ERROR_MESSAGE", _G.ERR_INV_FULL)
		end)
		AssertEq(#notices, 1, "a second stop of the same kind is a second toast, not a chat line")
		AssertEq(notices[1], Str("mail_toast_bags_full"), "the notice is the bags-full text")
	end)

	Run("Mail panel: after a bags-full stop the status says Bags full, and the text clears when the next operation starts", function()
		local c = Setup({ freeSlots = 0 })
		local ctl = Ctl()
		CaptureToasts(function()
			FSM.StartOpenAll("all")
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE") -- the gold of #1 is applied; the item mail #2 does not fit and is skipped
			RunTimers(c, 0)
		end)
		ctl.Refresh()
		AssertEq(ctl.Widgets.statusTxt._text, Str("mail_status_full"), "the status says Bags full")
		c.freeSlots = 10
		FSM.StartOpenAll("all")
		AssertTrue(ctl.Widgets.statusTxt._text ~= Str("mail_status_full"), "the next operation clears the text")
		FSM.Stop("test_done")
	end)

	Run("Mail panel: an error in Take all is logged as reader.take_all and does not escape the click", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		local saved = FSM.QueueTakeItems
		FSM.QueueTakeItems = function()
			error("take boom", 0)
		end
		local ok, err = pcall(function()
			local logs = CaptureEvents({ ["reader.take_all"] = true }, function()
				Click(ctl.Widgets.takeAllBtn)
			end)
			AssertEq(#logs, 1, "one reader.take_all entry")
			AssertEq(logs[1].level, "error", "the entry is an error")
		end)
		FSM.QueueTakeItems = saved
		AssertTrue(ok, "the click does not throw: " .. tostring(err))
		ctl.CloseReader("test")
	end)

	Run("Mail panel: Volver closes the reader and leaves the take queue unchanged", function()
		Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(1))
		Click(ctl.Widgets.takeAllBtn)
		Click(FindInboxRow(3))
		Click(ctl.Widgets.backBtn)
		AssertEq(ctl.Reader(), nil, "the reader closed")
		AssertEq(FSM.GetState().queued, 2, "the queue is unchanged")
		FSM.StopByUser()
	end)

	-- =========================================================================
	-- Source guards
	-- =========================================================================
	Run("Mail panel: source guards (no fixed text in the window code, no settings control, wiring kept)", function()
		local fh = assert(io.open("Agio_Mail/UI/MailPanel.lua", "rb"))
		local src = fh:read("*a")
		fh:close()
		for line in src:gmatch("[^\n]+") do
			local code = line:gsub("%-%-.*$", "")
			if code:find("SetText(", 1, true) or code:find("Agio.Print(", 1, true) or code:find("AddLine(", 1, true) then
				-- Translation keys are passed to T("...") and are not text: remove them before looking for literals.
				local stripped = code:gsub('T%("[%w_]*"', "T(")
				for lit in stripped:gmatch('"([^"]*)"') do
					local visible = lit:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
					AssertTrue(not visible:find("%a"), "fixed visible text in the window: " .. line)
				end
			end
		end
		AssertTrue(not src:find("Config", 1, true), "the mail window has no configuration reference")
		AssertTrue(not src:find("Settings", 1, true), "the mail window has no settings control")
		-- The coin colours come from Agio.Money: the panel never copies their hex values.
		for _, hex in ipairs({ "e5c158", "b8bcc4", "c98b5a" }) do
			AssertTrue(not src:find(hex, 1, true), "the panel does not copy the coin colour " .. hex)
		end
		AssertTrue(not src:find("sendMoneyBtn", 1, true), "there is no second send button")
		AssertTrue(not src:find("mail_send_batches", 1, true), "the old Enviar Lotes key is gone")
		AssertTrue(not src:find("mail_send_money", 1, true), "the old Enviar Dinero key is gone")
		AssertTrue(src:find('MailFSM.StartOpenAll("all")', 1, true) ~= nil, "Todo wiring kept (it takes every mail: the Buzón search is a view filter)")
		AssertTrue(src:find("SearchPattern", 1, true) == nil, "Todo passes no inbox search pattern: a search takes nothing")
		AssertTrue(src:find('MailFSM.StartOpenAll("gold")', 1, true) ~= nil, "Oro wiring exists")
		AssertTrue(src:find("openGoldBtn", 1, true) ~= nil, "Oro button exists")
		AssertTrue(src:find('"ah"', 1, true) == nil, "the auction-only mode is gone")
		AssertTrue(src:find("openAhBtn", 1, true) == nil, "the auction-only button is gone")
		AssertTrue(src:find('MailFSM.StopByUser()', 1, true) ~= nil, "Detener wiring kept (empties the take queue first)")
	end)

	-- The text of every mail key resolves in both languages (es and en), and no key is missing.
	Run("Mail panel: every mail text resolves in es and en", function()
		local keys = {
			"mail_title", "mail_send", "mail_send_tip_items", "mail_send_tip_items_money", "mail_send_tip_money",
			"mail_send_tip_alts", "mail_notice_nothing", "mail_reader_cod",
			"mail_collect_label", "mail_collect_all", "mail_collect_gold", "mail_mode_gold",
			"mail_contacts", "mail_section_open", "mail_section_send_nav", "mail_section_send_short",
			"mail_section_group_inbox", "mail_section_group_send", "mail_native_tip", "mail_native_toast", "mail_subtitle",
			"mail_subtitle_sale_one", "mail_subtitle_sale_many", "mail_aside_sales", "mail_aside_sales_empty",
			"mail_aside_ops", "mail_aside_ops_empty", "mail_aside_clear", "mail_aside_recipient", "mail_aside_wallet",
			"mail_send_mode_sel", "mail_send_mode_all", "mail_send_mode_alts",
			"mail_history_entry", "mail_history_note", "mail_history_empty", "mail_history_search_empty",
			"mail_history_col_sender", "mail_history_col_subject", "mail_history_col_got", "mail_history_col_emptied",
			"mail_contacts_col_name", "mail_contacts_col_data", "mail_contacts_col_status", "mail_alt_market",
			"mail_alt_scope_comp", "mail_alt_scope_sell", "mail_alt_receives", "mail_alt_suggested", "mail_alt_send_now",
			"mail_rule_kind_item", "mail_rule_kind_cat", "mail_rule_kind_text", "mail_rule_why_market",
			"mail_plan_empty", "mail_notice_no_plan",
		}
		-- Keys with placeholders are resolved with their arguments.
		local ARGS = {
			mail_subtitle = { 2, "1 oro" }, mail_subtitle_sale_one = { 1 }, mail_subtitle_sale_many = { 2 },
			mail_history_entry = {}, mail_alt_market = {}, mail_alt_receives = {}, mail_alt_suggested = {},
			mail_alt_send_now = {}, mail_rule_kind_item = {}, mail_rule_kind_cat = {}, mail_rule_kind_text = {},
			mail_plan_empty = {}, mail_notice_no_plan = {},
			mail_send_mode_sel = {}, mail_send_mode_all = {}, mail_send_mode_alts = {},
			mail_history_note = {}, mail_history_empty = {}, mail_history_search_empty = {},
			mail_history_col_sender = {}, mail_history_col_subject = {}, mail_history_col_got = {}, mail_history_col_emptied = {},
			mail_contacts_col_name = {}, mail_contacts_col_data = {}, mail_contacts_col_status = {},
			mail_alt_scope_comp = {}, mail_alt_scope_sell = {}, mail_rule_why_market = {},
		}
		local savedGetLocale = _G.GetLocale
		for _, locale in ipairs({ "esES", "enUS" }) do
			_G.GetLocale = function() return locale end
			for i = 1, #keys do
				local args = ARGS[keys[i]] or {}
				local text = Str(keys[i], args[1], args[2])
				AssertTrue(text ~= keys[i], "a translation exists for " .. keys[i] .. " in " .. locale)
			end
		end
		_G.GetLocale = savedGetLocale
		AssertTrue(Str("mail_history_note"):find("7", 1, true) ~= nil, "the history note explains the 7-day window")
	end)

	-- The one send button sits in the bottom bar with the gold field; the chips and the preview header follow the field.
	Run("Mail panel: Enviar keeps its label and the gold field sits in the bottom bar", function()
		Setup()
		local w = Ctl().Widgets
		AssertEq(w.sendBtn._label._text, Str("mail_send"), "the Enviar label is the plain text")
		AssertTrue(not tostring(w.sendBtn._label._text):find("%d"), "the label never carries a count")
		AssertTrue(w.sendMoneyBtn == nil, "no Enviar Dinero button")
		AssertTrue(w.goldInput ~= nil and w.bottomBar ~= nil, "the gold field exists")
	end)

	-- The send buttons have one door: MailFSM.Send. The old methods are gone, so nothing else can start a send.
	Run("Mail panel: Enviar and Enviar todo go through MailFSM.Send only, and the old door methods are gone", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		AssertEq(FSM.StartBulkSend, nil, "FSM.StartBulkSend is gone")
		AssertEq(FSM.StartMoneySend, nil, "FSM.StartMoneySend is gone")
		ctl.Frame():Show()
		local calls = 0
		local original = FSM.Send
		FSM.Send = function(request)
			calls = calls + 1
			return original(request)
		end
		local ok, err = pcall(function()
			Click(FindPreviewRow(1001))
			Click(w.sendBtn)
			AssertEq(calls, 1, "Enviar with a picked row calls MailFSM.Send once")
			FSM.OnWoWEvent("MAIL_FAILED")
			AssertEq(FSM.GetState().state, "IDLE", "the send ends")
			ctl.ClearSelection()
			w.goldInput:SetCopper(5)
			Click(w.sendBtn)
			AssertEq(calls, 2, "Enviar with a total and no pick calls it again")
			FSM.OnWoWEvent("MAIL_FAILED")
			ctl.SetSendChoice("all")
			Click(w.sendBtn)
			AssertEq(calls, 3, "Enviar todo (mode all) calls it too")
			FSM.OnWoWEvent("MAIL_FAILED")
			ctl.SetSendChoice("sel")
		end)
		FSM.Send = original
		w.goldInput:SetCopper(0)
		AssertTrue(ok, "the clicks ran: " .. tostring(err))
	end)

	-- Every refusal reason of MailFSM.Send maps to its notice, through both buttons.
	Run("Mail panel: every refusal reason of MailFSM.Send shows its notice through Enviar and Enviar todo", function()
		local c = Setup()
		local w = Ctl().Widgets
		local refusals = {
			{ "no_dest", "mail_notice_no_dest" },
			{ "self_recipient", "mail_notice_self" },
			{ "no_filter", "mail_notice_nothing" },
			{ "no_items", "mail_notice_no_items" },
			{ "insufficient_funds", "mail_notice_funds" },
			{ "busy", "mail_notice_busy" },
		}
		local reason = nil
		local original = FSM.Send
		FSM.Send = function()
			return false, reason
		end
		local ctl = Ctl()
		Click(FindPreviewRow(1001))
		local ok, err = pcall(function()
			for i = 1, #refusals do
				reason = refusals[i][1]
				for _, mode in ipairs({ "sel", "all" }) do
					ctl.SetSendChoice(mode)
					local notices = CaptureNotices(function()
						Click(w.sendBtn)
					end)
					AssertTrue(Contains(notices, Str(refusals[i][2])), reason .. " shows " .. refusals[i][2])
				end
			end
		end)
		ctl.SetSendChoice("sel")
		FSM.Send = original
		AssertTrue(ok, "the clicks ran: " .. tostring(err))
		AssertEq(CountMutating(c), 0, "nothing was called")
	end)

	-- The connected character is refused by the one door, before any work: no client call, the FSM stays idle.
	Run("Mail panel: the connected character as recipient is refused by Enviar and Enviar todo before any client call", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local notices = {}
		WithPlayer(function()
			w.toInput:SetText("Lumen Ventisca")
			w.goldInput:SetCopper(5)
			notices[1] = CaptureNotices(function()
				Click(w.sendBtn)
			end)
			ctl.SetSendChoice("all")
			notices[2] = CaptureNotices(function()
				Click(w.sendBtn)
			end)
			ctl.SetSendChoice("sel")
		end)
		AssertTrue(Contains(notices[1], Str("mail_notice_self")), "Enviar says it is the connected character")
		AssertTrue(Contains(notices[2], Str("mail_notice_self")), "Enviar todo says it too")
		AssertEq(CountMutating(c), 0, "no client call was made")
		AssertEq(FSM.GetState().state, "IDLE", "the FSM stays idle")
		w.toInput:SetText("Amigo Uno")
		w.goldInput:SetCopper(0)
	end)

	-- The Buzón search box is always shown: there is no SQL toggle and no fold. It filters the view only: a word matches a
	-- mail by its sender, its subject or an attached item, and Todo still takes every mail, the hidden ones too.
	Run("Mail panel: the Buzón search box is always shown, with no SQL toggle, and Todo still takes the mails the search hides", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		AssertEq(w.searchToggle, nil, "there is no SQL toggle")
		AssertEq(w.searchBox._shown, true, "the search box is always shown")
		AssertEq(w.searchBox._twSearchTip, Agio.Strings.T("theme", "search_tip"), "the shared search tooltip")
		TypeSearch(w.searchBox, "lino")
		AssertTrue(FindInboxRow(2) ~= nil, "the mail whose attached item is Hilo de Lino stays in the list")
		AssertEq(FindInboxRow(1), nil, "a mail without a match is hidden")
		AssertEq(FindInboxRow(3), nil, "a COD mail without a match is hidden")
		local goldBefore = c.mails[1].money
		AssertTrue(goldBefore > 0, "the hidden sale mail holds gold")
		Click(w.openAllBtn)
		-- Open All walks the inbox from the last mail: the visible item mail is taken first, then the hidden sale mail. Each
		-- take waits for the client's inbox update, which the fake client applies at once.
		for _ = 1, 20 do
			local ran = RunTimers(c, nil)
			if FSM.GetState().state == "WAIT_UPDATE" then
				FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
			elseif ran == 0 then
				break
			end
		end
		AssertEq(c.mails[1].money, 0, "Todo takes the gold of the mail the search hides")
		AssertEq(FSM.GetState().state, "IDLE", "Todo ends")
		TypeSearch(w.searchBox, "")
	end)

	-- The activity strip at the bottom of the inbox column shows only while an operation runs or a search is active.
	Run("Mail panel: the activity strip is hidden when idle and shows while a search is active", function()
		Setup()
		local w = Ctl().Widgets
		TypeSearch(w.searchBox, "")
		AssertEq(w.statusWrap._shown, false, "idle with no search: no strip")
		TypeSearch(w.searchBox, "lino")
		AssertEq(w.statusWrap._shown, true, "a search is active: the strip shows the match count")
		AssertEq(w.statusTxt._text, Str("mail_search_count_one"), "one mail with matches")
		TypeSearch(w.searchBox, "")
		AssertEq(w.statusWrap._shown, false, "search cleared and idle: the strip is hidden again")
	end)

	-- The Buzón filter, word by word: sender, subject and attached item; ';' separates the words; case and accents are
	-- ignored. A search takes nothing: Todo starts the same pass as without a search.
	Run("Mail panel: the Buzón search matches the sender, the subject and an item, ';' separates words, and Todo starts unchanged", function()
		local c = Setup()
		local w = Ctl().Widgets
		local function Shown(index)
			return FindInboxRow(index) ~= nil
		end
		TypeSearch(w.searchBox, "AMIGO")
		AssertTrue(Shown(2), "the sender Amigo Uno matches, whatever the case")
		AssertTrue(not Shown(1) and not Shown(3) and not Shown(4), "the other mails do not match")
		TypeSearch(w.searchBox, "factura")
		AssertTrue(Shown(3) and not Shown(2), "the subject Factura matches")
		TypeSearch(w.searchBox, "piedra")
		AssertTrue(Shown(2) and not Shown(1), "the attached item Piedra de Luz matches")
		TypeSearch(w.searchBox, "banco;sistema")
		AssertTrue(Shown(3) and Shown(4), "';' gives alternatives: Banco and Sistema both match")
		AssertTrue(not Shown(1) and not Shown(2), "and the rest do not")
		TypeSearch(w.searchBox, "subástas")
		AssertTrue(Shown(1), "an accent in the search matches the sender without accents")
		TypeSearch(w.searchBox, "lino")
		local starts = {}
		local saved = FSM.StartOpenAll
		FSM.StartOpenAll = function(...)
			starts[#starts + 1] = { n = select("#", ...), ... }
			return saved(...)
		end
		Click(w.openAllBtn)
		FSM.StartOpenAll = saved
		AssertEq(#starts, 1, "Todo starts one pass")
		AssertEq(starts[1].n, 1, "Todo passes no search pattern")
		AssertEq(starts[1][1], "all", "Todo is the take of every mail")
		FSM.Stop("test_done")
		TypeSearch(w.searchBox, "")
		AssertTrue(Shown(1) and Shown(2) and Shown(3) and Shown(4), "with no search every mail shows")
		AssertEq(#c.mails, 4, "the inbox is untouched by the searches")
	end)

	-- The aside of the shell (prototype openAside and sendAside). Buzón: the auction sales of the mailbox, then the last
	-- Open All runs with Limpiar, and the activity strip at the foot. Envío masivo: the recipient and the gold available.
	-- Contactos has no aside in the prototype, so both aside hosts are hidden there.
	Run("Mail panel: the Buzón aside lists the alts' mail expiring in the next 7 days, soonest first", function()

		WithPlayer(function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local Boxes = Agio.MODULES.MailAltBoxes
		local DAY = Boxes.DAY_SEC
		local now = 100 * DAY
		Boxes.SetClockForTests(function() return now end)
		Agio.db.mailAltBoxes.lyssia = { name = "Lyssia", letters = 4, next = { subject = "Venta: Tela de lino", tag = "AH", gold = 62000, cod = 0, hasItem = 0, expiresAt = now + 0.25 * DAY }, updatedAt = now }
		Agio.db.mailAltBoxes.mordath = { name = "Mordath", letters = 2, next = { subject = "Compra: Mena de torio", tag = "Sub", gold = 0, cod = 0, hasItem = 2, expiresAt = now + DAY }, updatedAt = now }
		Agio.db.mailAltBoxes.thrandor = { name = "Thrandor", letters = 1, next = { subject = "Hierbas para Thrandor", tag = "", gold = 0, cod = 0, hasItem = 4, expiresAt = now + 6 * DAY }, updatedAt = now }
		Agio.db.mailAltBoxes.lejos = { name = "Lejos", letters = 1, next = { subject = "Lejos", tag = "", gold = 0, cod = 0, hasItem = 0, expiresAt = now + 9 * DAY }, updatedAt = now }
		ctl.Refresh()
		AssertEq(w.asideTitle._text, Str("mail_expiring_title") .. " (3)", "the heading counts the three expiring alts")
		AssertTrue(w.asideNote._text:find("7", 1, true) ~= nil, "the note explains the 7-day window")
		AssertEq(w.asideEmpty._shown, false, "the empty text is hidden while cards show")
		local cards = {}
		for i = 1, #w.asideCards do
			if w.asideCards[i]._shown then cards[#cards + 1] = w.asideCards[i] end
		end
		AssertEq(#cards, 3, "three cards")
		AssertEq(cards[1].alt._text, "Lyssia", "soonest first")
		AssertEq(cards[1].badgeLbl._text, Str("mail_expiring_hours", 6), "6 h badge")
		AssertTrue(cards[1].subject._text:find("Venta: Tela de lino", 1, true) ~= nil, "the soonest subject")
		AssertEq(cards[1].value._text, Agio.Money.FormatCompact(62000), "its gold")
		AssertEq(cards[1].letters._text, Str("mail_expiring_letters_many", 4), "its letter count")
		AssertEq(cards[2].alt._text, "Mordath", "then one day")
		AssertEq(cards[2].badgeLbl._text, Str("mail_expiring_day_one"), "1 day badge")
		AssertTrue(cards[2].subject._text:find("[Sub]", 1, true) ~= nil, "the tag of the letter")
		AssertEq(cards[3].alt._text, "Thrandor", "then six days")
		AssertEq(cards[3].badgeLbl._text, Str("mail_expiring_day_many", 6), "6 days badge")
		-- The current character's snapshot is recorded on the inbox draw and left out of the list.
		local me = Agio.MODULES.MailContacts.ReadMe()
		AssertTrue(Boxes.Get(me.name) ~= nil, "the current mailbox snapshot is saved")
		AssertEq(Boxes.Get(me.name).letters, 4, "the four inbox mails are counted")
		Agio.db.mailAltBoxes = { lejos = { name = "Lejos", letters = 1, next = { subject = "Lejos", tag = "", gold = 0, cod = 0, hasItem = 0, expiresAt = now + 9 * DAY }, updatedAt = now } }
		ctl.Refresh()
		AssertTrue(w.asideEmpty._shown, "no expiring alt shows the empty text")
		Boxes.ResetForTests()
	end)
		end)

	Run("Mail panel: the activity strip sits at the foot of the Buzón aside", function()
		Setup()
		local frame = Ctl().Frame()
		local w = Ctl().Widgets
		local function Inside(frame, ancestor)
			local cur = frame
			while cur do
				if cur == ancestor then
					return true
				end
				cur = cur._parent
			end
			return false
		end
		AssertTrue(w.statusWrap._parent == w.asideOpenHost and Inside(w.asideOpenHost, frame.asideBody),
			"the activity strip sits at the foot of the Buzón aside, inside its scroll host")
		AssertTrue(not w.statusWrap._shown, "the strip is hidden while nothing runs")
	end)
	Run("Mail panel: the Envío aside holds the recipient, the embedded contacts picker and the gold available", function()
		Setup()
		local ctl = Ctl()
		local frame = ctl.Frame()
		local w = ctl.Widgets
		local sendHost = w.asideSendHost
		AssertTrue(w.toInput._parent == sendHost and sendHost._parent == frame.asideBody, "the recipient box sits in the aside")
		AssertTrue(w.contactosBtn._parent == sendHost, "Contactos sits next to the recipient box")
		AssertTrue(w.sendSearchBox._parent == w.sendSearchRow, "OBJETOS A ENVIAR search lives in the send column, above the table")
		AssertTrue(not sendHost._shown, "the Envío aside is hidden on Buzón")
		frame:SetSection("send")
		AssertTrue(sendHost._shown and not w.asideOpenHost._shown, "the Envío aside shows on Envío, the Buzón one hides")
		AssertEq(w.asideWalletTxt._text, Agio.Money.FormatCompact(10000000), "the gold available is the character's gold")
		AssertEq(w.asideContactsHost._shown, false, "the contacts picker starts closed")
		Agio.MODULES.MailContacts.RememberRecent("Amigo Uno")
		Click(w.contactosBtn)
		AssertEq(w.asideContactsHost._shown, true, "Contactos opens the embedded picker")
		AssertEq(w.contactShowHidden._parent, w.contactPanel, "the show-hidden eye lives inside the picker")
		local row = FindButton(w.contactPanel, "Amigo Uno")
		AssertTrue(row ~= nil, "the picker lists the recent contact")
		AssertTrue(w.contactCountTxt._text:find("contactos", 1, true) ~= nil, "the picker counts contacts and hidden ones")
		Click(row)
		AssertEq(w.toInput:GetText(), "Amigo Uno", "a pick sets the recipient")
		AssertEq(w.asideContactsHost._shown, false, "picking closes the picker")
		AssertEq(frame.nav._activeId, "send", "the window stays on Envío")
		-- Right click hides the contact; the eye brings hidden contacts back.
		Click(w.contactosBtn)
		local row2 = FindButton(w.contactPanel, "Amigo Uno")
		AssertTrue(row2 ~= nil, "the picker opens again")
		row2._scripts.OnClick(row2, "RightButton")
		AssertEq(FindButton(w.contactPanel, "Amigo Uno"), nil, "a right click hides the contact")
		Click(w.contactShowHidden)
		AssertTrue(FindButton(w.contactPanel, "Amigo Uno") ~= nil, "the eye shows the hidden contact again")
		Click(w.contactosBtn)
		AssertEq(w.asideContactsHost._shown, false, "Contactos closes the picker")
		frame:SetSection("open")
		AssertTrue(not sendHost._shown and w.asideOpenHost._shown, "Buzón shows its own aside host again")
	end)
	-- Sections: Buzón, Envío masivo, Contactos and Alts are the four nav buttons; Buzón is active after open.
	Run("Mail panel: the window has three sections, Buzón first and active after open", function()
		Setup()
		local frame = Ctl().Frame()
		local labels = {}
		for _, b in ipairs(frame.nav._buttons) do
			if b._shown then
				labels[#labels + 1] = b._label._text
			end
		end
		AssertEq(#labels, 3, "three navigation buttons")
		AssertEq(labels[1], Str("mail_section_open"), "the first is Buzón")
		AssertEq(labels[2], Str("mail_section_send_nav"), "the second is Envío")
		AssertEq(labels[3], Str("mail_section_alts_tab"), "the third is Alts")
		AssertEq(frame.nav._activeId, "open", "Buzón is active after open")
		InLocale("esES", function()
			AssertEq(labels[1], "Buzón", "Spanish: Buzón")
			AssertEq(labels[2], "Envío", "Spanish: Envío")
			AssertEq(labels[3], "Alts", "Spanish: Alts")
		end)
	end)
	-- The Contactos section: its nav button and the send panel's own button show its host and hide the others; a contact
	-- picked there sets the recipient and goes back to Envío masivo.
	Run("Mail panel: the contacts picker lives only in the Envío aside and picking a contact keeps Envío", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local frame = ctl.Frame()
		for _, b in ipairs(frame.nav._buttons) do
			AssertTrue(not (b._shown and b._label._text == Str("mail_contacts")), "there is no Contactos navigation button")
		end
		frame:SetSection("send")
		Agio.MODULES.MailContacts.RememberRecent("Amigo Uno")
		Click(w.contactosBtn)
		AssertEq(w.asideContactsHost._shown, true, "the picker opens inside the Envío aside")
		AssertEq(w.bottomBar._parent:IsShown(), true, "the Envío column stays on screen")
		local row = FindButton(w.contactPanel, "Amigo Uno")
		AssertTrue(row ~= nil, "the picker lists the recent recipient")
		Click(row)
		AssertEq(w.toInput:GetText(), "Amigo Uno", "the picked contact becomes the recipient")
		AssertEq(w.asideContactsHost._shown, false, "the picker closes")
		AssertEq(frame.nav._activeId, "send", "Envío stays the active section")
	end)
	-- Buzón subtitle: "N cartas · <gold>", and the auction-sale part only when the inbox holds auction sales.
	Run("Mail panel: the Buzón subtitle is the letters and the gold, with the auction sales only when there are some", function()
		local c = Setup()
		local frame = Ctl().Frame()
		local gold = Agio.Money.FormatCompact(5000)
		InLocale("esES", function()
			Ctl().Refresh()
			AssertEq(frame.headerSub._text, "4 cartas · " .. gold .. " · 1 venta de la subasta", "the sale of Casa de Subastas counts")
		end)
		InLocale("enUS", function()
			Ctl().Refresh()
			AssertEq(frame.headerSub._text, "4 mails · " .. gold .. " · 1 auction sale", "English: the same subtitle")
		end)
		c.mails[1].invoiceType = nil
		InLocale("esES", function()
			Ctl().Refresh()
			AssertEq(frame.headerSub._text, "4 cartas · " .. gold, "no auction sale: no sales part")
			AssertTrue(not frame.headerSub._text:find("subasta", 1, true), "the word subasta is not in the subtitle")
		end)
		c.mails[1].invoiceType = "seller"
		InLocale("esES", function()
			Ctl().Refresh()
			AssertEq(frame.headerSub._text, "4 cartas · " .. gold .. " · 1 venta de la subasta", "back to one sale")
		end)
	end)

	-- The gold card of the Buzón is gone: no gold widget and no text of the old card anywhere in the window.
	Run("Mail panel: no Oro en buzón card, and no text of the old card in the window", function()
		Setup()
		local ctl = Ctl()
		AssertEq(ctl.Widgets.goldTotalTxt, nil, "no gold total widget")
		AssertEq(Str("mail_gold_card"), "mail_gold_card", "the card's key is retired")
		local shown = {}
		EachWidget(ctl.Frame(), function(node)
			if type(node._text) == "string" then
				shown[#shown + 1] = node._text
			end
		end)
		AssertTrue(not Contains(shown, "ORO EN BUZÓN"), "no ORO EN BUZÓN text")
		AssertTrue(not Contains(shown, "GOLD IN MAILBOX"), "no GOLD IN MAILBOX text")
	end)

	-- The native button (the WoW mailbox) sits left of the close button, and its click hides Agio and gives the mailbox back.
	Run("Mail panel: the native button sits left of the close and its click hides Agio and gives the mailbox back", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local frame = ctl.Frame()
		frame:Show()
		AssertTrue(w.headerNativeBtn ~= nil, "the native button exists")
		AssertTrue(RightOffset(w.headerNativeBtn) < RightOffset(w.headerCloseBtn), "the native button is left of the close button")
		local savedMailFrame = _G.MailFrame
		local savedUnpark = Agio.NativePanels.Unpark
		local given = {}
		_G.MailFrame = { isBlizzardMailFrame = true }
		Agio.NativePanels.Unpark = function(target)
			given[#given + 1] = target
			return true
		end
		local notes = {}
		local savedNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(message, kind)
			notes[#notes + 1] = { message = tostring(message), kind = kind }
		end
		local ok, err = pcall(function()
			Click(w.headerNativeBtn)
		end)
		Agio.Kit.Notify = savedNotify
		Agio.NativePanels.Unpark = savedUnpark
		_G.MailFrame = savedMailFrame
		AssertTrue(ok, "the native click does not throw: " .. tostring(err))
		AssertEq(frame:IsShown(), false, "the click hides Agio")
		AssertEq(#given, 1, "the Blizzard mailbox is given back once")
		AssertEq(given[1] and given[1].isBlizzardMailFrame, true, "the given frame is the Blizzard mailbox")
		AssertEq(#notes, 1, "the click shows one toast")
		AssertEq(notes[1].message, Str("mail_native_toast"), "with the native-action text")
		AssertEq(notes[1].kind, "info", "an info toast")
		frame:Show()
	end)

	-- =========================================================================
	-- Reader while Open All is paused, busy notice, guarded handlers
	-- =========================================================================
	-- A bags-full stop ends Open All (nothing pauses), so the FSM is idle again and the reader opens on a row click.
	Run("Mail panel: a row opens the reader after a bags-full stop of Open All, and the inbox is not touched", function()
		local c = Setup({ freeSlots = 0 })
		local ctl = Ctl()
		local toasts = CaptureToasts(function()
			FSM.StartOpenAll("all")
			FSM.OnWoWEvent("MAIL_INBOX_UPDATE") -- the gold of #1 is applied; the item mail #2 does not fit and is skipped
			RunTimers(c, 0)
		end)
		AssertEq(FSM.GetState().state, "IDLE", "Open All ends on full bags")
		AssertEq(FSM.GetState().reason, "bags_full", "the stop reason is bags_full")
		AssertEq(#toasts, 1, "one bags-full toast")
		local before = CountMutating(c)
		local notices = CaptureNotices(function()
			Click(FindInboxRow(2))
		end)
		local mail, index = ctl.Reader()
		AssertTrue(mail ~= nil, "the reader opens after the stop")
		AssertEq(index, 2, "the reader holds mail 2")
		AssertEq(ctl.Widgets.readerBox._shown, true, "the reader is shown")
		AssertEq(#notices, 0, "no notice when the reader opens")
		AssertEq(CountMutating(c), before, "reading makes no client change")
		AssertEq(ctl.Widgets.takeAllBtn._enabled, true, "take items is enabled: the mail holds items and gold is not required")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: a row click while Open All runs says the reader is busy and opens nothing", function()
		local c = Setup()
		local ctl = Ctl()
		FSM.StartOpenAll("all")
		local st = FSM.GetState().state
		AssertTrue(st ~= "IDLE", "Open All is running")
		local notices = CaptureNotices(function()
			Click(FindInboxRow(2))
		end)
		AssertEq(ctl.Reader(), nil, "no reader while Open All runs")
		AssertEq(#c.mails, 4, "the inbox is untouched")
		AssertTrue(Contains(notices, Str("mail_notice_busy")), "the busy notice is shown in chat")
		FSM.Stop("test_done")
	end)

	Run("Mail panel: a row click while a reader action is pending says the reader is busy", function()
		local c = Setup()
		local ctl = Ctl()
		Click(FindInboxRow(2))
		ctl.Widgets.attachBtns[1]._scripts.OnClick(ctl.Widgets.attachBtns[1], "RightButton")
		AssertEq(ctl.IsReadPending(), true, "the slot take is pending")
		local notices = CaptureNotices(function()
			Click(FindInboxRow(1))
		end)
		local mail = ctl.Reader()
		AssertEq(mail.subject, "Regalo", "the reader still holds mail 2")
		AssertTrue(Contains(notices, Str("mail_notice_busy")), "the busy notice is shown in chat")
		ctl.OnInboxUpdate()
		AssertEq(ctl.IsReadPending(), false, "the inbox update unlocks the action")
		ctl.CloseReader("test")
	end)

	Run("Mail panel: an error in a row click is logged as row.open and does not escape the handler", function()
		Setup()
		local savedReadMail = FSM.ReadMail
		FSM.ReadMail = function()
			error("reader boom", 0)
		end
		local logs = {}
		local ok, err = pcall(function()
			logs = CaptureEvents({ ["row.open"] = true }, function()
				Click(FindInboxRow(2))
			end)
		end)
		FSM.ReadMail = savedReadMail
		AssertTrue(ok, "the row click does not throw: " .. tostring(err))
		AssertEq(#logs, 1, "one row.open entry")
		AssertEq(logs[1].level, "error", "the entry is an error")
		AssertEq(Ctl().Reader(), nil, "no reader after the failed open")
	end)

	Run("Mail panel: an error in Todo is logged as openall.all and the click does not throw", function()
		local c = Setup()
		local ctl = Ctl()
		local savedStart = FSM.StartOpenAll
		FSM.StartOpenAll = function()
			error("open all boom", 0)
		end
		local logs = {}
		local ok, err = pcall(function()
			logs = CaptureEvents({ ["openall.all"] = true }, function()
				Click(ctl.Widgets.openAllBtn)
			end)
		end)
		FSM.StartOpenAll = savedStart
		AssertTrue(ok, "the Todo click does not throw: " .. tostring(err))
		AssertEq(#logs, 1, "one openall.all entry")
		AssertEq(logs[1].level, "error", "the entry is an error")
		AssertEq(CountMutating(c), 0, "the client was not changed by the failed start")
	end)

	-- MAIL_SHOW shows our panel before the Blizzard mailbox is hidden, and a failing hide is logged, not fatal.
	Run("Mail panel: MAIL_SHOW shows the panel when hiding the Blizzard mailbox fails, and logs it", function()
		Setup()
		local frame = Ctl().Frame()
		frame:Hide()
		local savedMailFrame = _G.MailFrame
		_G.MailFrame = {
			GetPoint = function() error("blizzard boom", 0) end,
			SetPoint = function() end,
			ClearAllPoints = function() end,
		}
		local logs = CaptureEvents({ ["blizzard.hide"] = true }, function()
			MailPanel.OnMailShow()
		end)
		_G.MailFrame = savedMailFrame
		AssertEq(#logs, 1, "one blizzard.hide entry")
		AssertEq(logs[1].level, "error", "the entry is an error")
		AssertEq(frame._shown, true, "our panel is shown")
	end)

	-- The take queue contract: the removed states and names are gone, the queue block arms only its watchdog (one After,
	-- no C_Timer and no Schedule), every new key has an es and an en text, and the new es texts have no voseo. The files
	-- are read here, before the sandbox seal.
	Run("Mail panel: the take queue source guards (no PAUSED_FULL, Resume, mail_resume, only the watchdog and the busy-client poll in the queue block)", function()
		local files = { "Agio_Mail/Modules/MailFSM.lua", "Agio_Mail/UI/MailPanel.lua", "Agio_Mail/Modules/MailText.lua" }
		local banned = { "PAUSED_FULL", "Resume", "mail_resume", "takeAllPending", "TakeMailAll" }
		local sources = {}
		for _, path in ipairs(files) do
			local fh = assert(io.open(path, "rb"))
			local src = fh:read("*a")
			fh:close()
			sources[path] = src
			for _, word in ipairs(banned) do
				AssertTrue(not src:find(word, 1, true), path .. " has no " .. word)
			end
		end
		local src = sources["Agio_Mail/Modules/MailFSM.lua"]
		local first = src:find("-- Take items queue, the watchdog and the bags-full skips", 1, true)
		local last = src:find("-- Bulk Send FSM (IDLE -> BATCH -> WAIT_ACK)", 1, true)
		AssertTrue(first ~= nil and last ~= nil and first < last, "the queue block is found between its markers")
		local block = src:sub(first, last - 1)
		AssertTrue(block:find("function MailFSM.QueueTakeItems", 1, true) ~= nil, "the block holds QueueTakeItems")
		AssertTrue(not block:find("C_Timer", 1, true), "the queue block has no C_Timer")
		-- A busy client is polled every COMMAND_POLL_SEC; no other delayed step is in the queue block.
		for delayArg in block:gmatch("Schedule%(([%w_]+)") do
			AssertEq(delayArg, "COMMAND_POLL_SEC", "the queue block delays only the poll of a busy client")
		end
		local _, afters = block:gsub("_api%.After%(", "")
		AssertEq(afters, 1, "the queue block arms exactly one timer: the watchdog")
	end)

	Run("Mail panel: every new key has a non-empty es and en text, and the new es texts have no voseo", function()
		local keys = { "mail_status_full", "mail_status_queue", "mail_status_opening", "mail_notice_queued_already", "mail_toast_bags_full", "mail_row_queued" }
		local fh = assert(io.open("Agio_Mail/Modules/MailText.lua", "rb"))
		local src = fh:read("*a")
		fh:close()
		local voseo = { "podés", "querés", "tenés", "elegí", "hacé", "decí", "sabés", " sos ", " vos " }
		for _, key in ipairs(keys) do
			local es, en = src:match("\n%s*" .. key .. " = { es = \"(.-)\", en = \"(.-)\" }")
			AssertTrue(es ~= nil and es ~= "", "the es text of " .. key)
			AssertTrue(en ~= nil and en ~= "", "the en text of " .. key)
			local lowerEs = " " .. es:lower() .. " "
			for _, word in ipairs(voseo) do
				AssertTrue(not lowerEs:find(word, 1, true), "no voseo in " .. key .. ": " .. word)
			end
		end
		AssertTrue(not src:find("mail_resume", 1, true), "mail_resume is removed from the strings")
	end)

	-- Every click, show, hide and size handler of the window runs through the guard (a source guard).
	Run("Mail panel: every click, show, hide and size handler of the window is guarded", function()
		local src = ""
		for _, path in ipairs({ "Agio_Mail/UI/MailPanel.lua", "Agio_Mail/UI/Mail/MailInboxPanel.lua",
			"Agio_Mail/UI/Mail/MailAsidePanel.lua", "Agio_Mail/UI/Mail/MailReaderPanel.lua", "Agio_Mail/UI/Mail/MailSendPanel.lua",
			"Agio_Mail/UI/Mail/MailContactPopover.lua" }) do
			local fh = assert(io.open(path, "rb"))
			src = src .. fh:read("*a") .. string.char(10)
			fh:close()
		end
		local checked = 0
		for line in src:gmatch("[^\r\n]+") do
			local code = line:gsub("%-%-.*$", "")
			local hook = code:match('Script%("On(%a+)"')
			if (hook == "Click" or hook == "Show" or hook == "Hide" or hook == "SizeChanged") and not code:find(", nil)", 1, true) then
				AssertTrue(code:find('Guard("', 1, true) ~= nil, "unguarded handler: " .. line)
				checked = checked + 1
			end
			if code:find("Theme.Button.Create(N.readerBox", 1, true) or code:find("Theme.Button.Create(readerBox", 1, true) then
				AssertTrue(code:find('Guard("', 1, true) ~= nil, "unguarded reader button: " .. line)
				checked = checked + 1
			end
		end
		AssertTrue(checked >= 20, "the guard covers the window handlers (checked " .. checked .. ")")
	end)

	-- =========================================================================
	-- Open All pace, bag room and the identity of every take and delete
	-- =========================================================================
	-- Records the mail of the last take the FSM sent, so the driver can finish it the way the client does.
	local function TrackTakes(c)
		for _, name in ipairs({ "TakeInboxMoney", "AutoLootMailItem" }) do
			local inner = FSM._api[name]
			FSM._api[name] = function(i)
				c.lastTake = i
				c.lastKind = name
				return inner(i)
			end
		end
	end

	-- The client completes the last take: the gold or every attachment leaves the mail; an empty mail leaves the inbox.
	local function FinishTake(c)
		local i = c.lastTake
		local m = c.mails[i]
		if c.lastKind == "AutoLootMailItem" and m then
			m.items = nil
			m.hasItem = 0
		end
		if m and (m.money or 0) == 0 and (m.hasItem or 0) == 0 then
			table.remove(c.mails, i)
		end
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
	end

	-- Runs the zero-delay timers (the next step) and finishes each take, until the pass waits for nothing more.
	local function Drive(c, maxSteps)
		for _ = 1, maxSteps do
			local ran = RunTimers(c, 0)
			if FSM.GetState().state == "WAIT_UPDATE" then
				FinishTake(c)
			elseif ran == 0 then
				return
			end
		end
	end

	-- Removes and returns the first pending timer of one delay.
	local function TakeTimer(c, delay)
		for i = 1, #c.timers do
			if c.timers[i].delay == delay then
				return table.remove(c.timers, i)
			end
		end
		return nil
	end

	Run("Mail FSM status: the line shows opened, skipped and remaining, and the bar is the share of the pass that is finished", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		TrackTakes(c)
		w.statusFill.SetWidth = function(self, width) self._width = width end
		FSM.StartOpenAll("all")
		ctl.Refresh()
		AssertEq(FSM.GetState().eligible, 2, "two mails are eligible when the pass starts: the sale and the item mail")
		AssertEq(w.statusFill._shown, false, "the bar is empty at the start")
		FinishTake(c) -- the item mail is emptied: one mail finished; the sale still holds its gold, so it is pending
		ctl.Refresh()
		AssertEq(w.statusFill._width, 100, "one of two mails finished: half of the track")
		AssertEq(w.statusTxt._text, "", "bottom opening/skipped status text is hidden while Open All runs")
		Drive(c, 20)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		FSM.StopByUser()
	end)

	Run("Mail FSM skip: a take that gets no answer is skipped with no toast, and the line counts it", function()
		local c = Setup({ mails = { { sender = "Banco", subject = "Oro", money = 5000, cod = 0, daysLeft = 20, hasItem = 0 } } })
		local ctl = Ctl()
		-- The client never answers the gold take: the call is sent and nothing changes.
		FSM._api.AutoLootMailItem = function() end
		local toasts = CaptureToasts(function()
			FSM.StartOpenAll("all")
			RunTimers(c, 1.0)
			RunTimers(c, 1.0)
		end)
		AssertEq(#toasts, 0, "no toast: the skip is only logged")
		AssertEq(FSM.GetState().skipped, 1, "the mail is counted as skipped")
		RunTimers(c, 0.25) -- the scan after the skip finds no gold mail left
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		ctl.Refresh()
		AssertEq(ctl.Widgets.statusTxt._text, Str("mail_status_done", 0, Agio.Money.FormatCompact(0)), "the pass reports its end")
	end)

	Run("Mail FSM pending: the mails Open All still has to process carry the queued mark until the pass ends", function()
		local c = Setup()
		local ctl = Ctl()
		TrackTakes(c)
		local mark = Str("mail_row_queued")
		local function RowText(index)
			for _, row in ipairs(ctl.InboxRows()) do
				if row._shown and row._index == index then
					return row._subj._text
				end
			end
			return nil
		end
		FSM.StartOpenAll("all")
		ctl.Refresh()
		AssertTrue(RowText(2) ~= nil and RowText(2):find(mark, 1, true) ~= nil, "the item mail in flight is marked")
		AssertTrue(RowText(1) ~= nil and RowText(1):find(mark, 1, true) ~= nil, "the sale still to do is marked")
		AssertTrue(RowText(3) ~= nil and RowText(3):find(mark, 1, true) == nil, "the COD mail is not eligible: no mark")
		AssertTrue(RowText(4) ~= nil and RowText(4):find(mark, 1, true) == nil, "the empty mail is not eligible: no mark")
		Drive(c, 20)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		ctl.Refresh()
		for _, row in ipairs(ctl.InboxRows()) do
			AssertTrue(not row._shown or row._subj._text:find(mark, 1, true) == nil, "no mark is left when the pass ends")
		end
	end)

	Run("Mail FSM close: hiding the window stops a running Open All at once, with reason mail_closed", function()
		local c = Setup()
		local ctl = Ctl()
		TrackTakes(c)
		FSM.StartOpenAll("all")
		AssertTrue(FSM.GetState().state ~= "IDLE", "Open All runs")
		AssertEq(FSM.QueueTakeItems(1), true, "a take of the sale is queued behind the running pass")
		AssertEq(FSM.GetState().queued, 1, "the queued take waits")
		local mutating = CountMutating(c)
		local f = ctl.Frame()
		f:Hide()
		f._scripts.OnHide(f)
		AssertEq(FSM.GetState().state, "IDLE", "the window closed: the pass stops at once")
		AssertEq(FSM.GetState().reason, "mail_closed", "the reason is mail_closed")
		AssertEq(FSM.GetState().queued, 0, "the queued take is dropped with the close")
		RunTimers(c, nil)
		AssertEq(CountMutating(c), mutating, "no client change is made after the close: the queued take does not start")
	end)

	Run("Mail send freeze: while a bulk send runs the list is frozen and Enviar is off, and the list redraws when it ends", function()
		-- A copy of the bag: this test removes an item from it.
		local c = Setup({ bag = { BAG[1], BAG[2], BAG[3] } })
		local ctl = Ctl()
		local w = ctl.Widgets
		-- The window renders on the FSM's callbacks only while shown; an earlier test hid it.
		ctl.Frame():Show()
		Click(FindPreviewRow(1001))
		AssertEq(ctl.Selection()[1001], true, "the item is picked")
		Click(w.sendBtn)
		AssertEq(FSM.GetState().kind, "send", "the bulk send runs")
		AssertEq(w.sendBtn._enabled, false, "Enviar is off while the send runs")
		ctl.ToggleItem(1002)
		AssertEq(ctl.Selection()[1002], nil, "a row toggle is refused while the send runs")
		ctl.ClearSelection()
		AssertEq(ctl.Selection()[1001], true, "Clear is refused while the send runs")
		c.bag[1] = nil -- the item leaves the bags: a redraw would prune it and drop its row
		ctl.Refresh()
		AssertEq(ctl.Selection()[1001], true, "the selection is not pruned while the send runs")
		AssertTrue(FindPreviewRow(1001) ~= nil, "the frozen list keeps its rows")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS") -- the last batch: its selection clears, then the send ends
		RunTimers(c, nil)
		AssertEq(FSM.GetState().state, "IDLE", "the send ends")
		AssertEq(w.sendBtn._enabled, true, "Enviar is back once the send ends")
		AssertEq(ctl.Selection()[1001], nil, "the sent selection clears")
		AssertEq(FindPreviewRow(1001), nil, "the list is redrawn once the send ends")
	end)

	Run("Mail send freeze: a recipient change during a send keeps the selection even after the send fails", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.Frame():Show()
		Click(FindPreviewRow(1001))
		Click(w.sendBtn)
		AssertEq(FSM.GetState().kind, "send", "the bulk send runs")
		w.toInput:SetText("Otro Amigo")
		w.toInput._scripts.OnTextChanged(w.toInput, true)
		AssertEq(ctl.Selection()[1001], true, "the recipient change does not clear the selection during the send")
		AssertTrue(FindPreviewRow(1001) ~= nil, "the frozen list keeps its rows")
		FSM.OnWoWEvent("MAIL_FAILED") -- the send ends without the item leaving the bags
		AssertEq(FSM.GetState().state, "IDLE", "the send ends")
		AssertEq(ctl.Selection()[1001], true, "the selection is kept after a failed send even when the recipient changed")
	end)

	Run("Mail send lock: while a bulk send runs the item rows and the Limpiar link look disabled, and come back when it ends", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.Frame():Show()
		local row = FindPreviewRow(1001)
		Click(row)
		AssertEq(ctl.Selection()[1001], true, "the item is picked")
		Click(w.sendBtn)
		AssertEq(FSM.GetState().kind, "send", "the bulk send runs")
		AssertEq(row._enabled, false, "the row is disabled while the send runs")
		AssertEq(row._alpha, 0.4, "and looks faded")
		AssertEq(w.clearSelBtn._enabled, false, "Limpiar is disabled while the send runs")
		AssertEq(w.clearSelBtn._alpha, 0.4, "and looks faded")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		RunTimers(c, nil)
		AssertEq(FSM.GetState().state, "IDLE", "the send ends")
		AssertEq(row._enabled, true, "the row is enabled again")
		AssertEq(row._alpha, 1, "and looks normal")
		AssertEq(w.clearSelBtn._enabled, true, "Limpiar is enabled again")
		AssertEq(w.clearSelBtn._alpha, 1, "and looks normal")
	end)

	Run("Mail send guard: Enviar clicked again while a send runs does not start it again, and sends nothing", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.Frame():Show()
		Click(FindPreviewRow(1001))
		Click(w.sendBtn)
		AssertEq(FSM.GetState().state, "WAIT_ACK", "the bulk send waits for its ACK")
		local function SendCalls()
			local n = 0
			for i = 1, #c.calls do
				if c.calls[i] == "SendMail" then
					n = n + 1
				end
			end
			return n
		end
		local sends = SendCalls()
		local mutating = CountMutating(c)
		Click(w.sendBtn) -- the button still takes the click while the send runs (only its look is off)
		AssertEq(SendCalls(), sends, "no second SendMail is called")
		AssertEq(CountMutating(c), mutating, "no client change is made by the second click")
		AssertEq(FSM.GetState().state, "WAIT_ACK", "the running send is not restarted")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		RunTimers(c, nil)
		AssertEq(FSM.GetState().state, "IDLE", "the send ends")
	end)

	-- The refresh button beside the inbox search box: an icon in Entrada, hidden in Historial. Its click is the only door to the
	-- client's CheckInbox of the addon. It blinks while mail waits on the server and the client allows a refresh, and it dims
	-- while a refresh cannot run (busy or cooling down).
	local function GoldMail(i)
		return { sender = "Banco", subject = "Oro " .. i, money = 100, cod = 0, daysLeft = 20, hasItem = 0 }
	end

	Run("Mail panel: the refresh button sits in Entrada, hides in Historial, and one click sends one CheckInbox", function()
		local c = Setup()
		TrackTakes(c)
		local w = Ctl().Widgets
		AssertEq(w.refreshBtn._shown, true, "shown in Entrada")
		Click(w.viewHistBtn)
		AssertEq(w.refreshBtn._shown, false, "hidden in Historial")
		Click(w.viewInBtn)
		AssertEq(w.refreshBtn._shown, true, "shown again in Entrada")
		AssertEq(CountCalls(c, "CheckInbox"), 0, "switching views never refreshes the inbox")
		FSM.OnWoWEvent("MAIL_SHOW")
		Click(w.refreshBtn)
		AssertEq(CountCalls(c, "CheckInbox"), 1, "one click, one CheckInbox")
		FSM.OnWoWEvent("MAIL_CLOSED")
	end)

	Run("Mail panel: Open All ends with the notice of the mails left on the server, singular and plural, and never refreshes", function()
		local c = Setup({ mails = { GoldMail(1) } })
		TrackTakes(c)
		FSM._api.GetInboxNumItems = function()
			return #c.mails, #c.mails + 1
		end
		local texts = CaptureNotices(function()
			Click(Ctl().Widgets.openAllBtn)
			Drive(c, 200)
		end)
		AssertEq(texts[#texts], Str("mail_toast_more_left_one", 1), "the singular notice names the one mail left")
		AssertEq(CountCalls(c, "CheckInbox"), 0, "the end of the pass never refreshes the inbox")

		local many = Setup({ mails = { GoldMail(1), GoldMail(2) } })
		TrackTakes(many)
		FSM._api.GetInboxNumItems = function()
			return #many.mails, #many.mails + 26
		end
		local manyTexts = CaptureNotices(function()
			Click(Ctl().Widgets.openAllBtn)
			Drive(many, 200)
		end)
		AssertEq(manyTexts[#manyTexts], Str("mail_toast_more_left_many", 26), "the plural notice names the 26 mails left")
	end)

	Run("Mail panel: the refresh button blinks when mail waits on the server, dims while busy or cooling down, and stops when nothing is missing", function()
		local c = Setup({ mails = { GoldMail(1), GoldMail(2) } })
		TrackTakes(c)
		local w = Ctl().Widgets
		FSM._api.GetInboxNumItems = function()
			return #c.mails, #c.mails + 4
		end
		Ctl().Refresh()
		AssertEq(Agio.Motion.HasAttention(w.refreshBtn), true, "mail waits on the server and the client allows a refresh: it blinks")
		AssertEq(w.refreshBtn._restAlpha, 1, "calling: the glyph is at full strength at rest (it shows with the animations off too)")
		AssertEq(w.refreshBtn._tooltip, Str("mail_refresh_tip") .. "\n" .. Str("mail_refresh_more_many", 4), "the tooltip says what is missing")

		Click(w.openAllBtn)
		Ctl().Refresh()
		AssertEq(Agio.Motion.HasAttention(w.refreshBtn), false, "busy: no blink")
		AssertEq(w.refreshBtn:GetAlpha(), 0.35, "busy: dimmed")
		AssertEq(w.refreshBtn._restAlpha, 0.75, "busy: the glyph is back to its rest look")
		AssertEq(w.refreshBtn._tooltip, Str("mail_refresh_tip") .. "\n" .. Str("mail_refresh_more_many", 4) .. "\n" .. Str("mail_refresh_wait"), "busy: the tooltip says to wait")
		Drive(c, 200)
		Ctl().Refresh()

		FSM._api.CanCheckInbox = function()
			return false, 30
		end
		Ctl().Refresh()
		AssertEq(Agio.Motion.HasAttention(w.refreshBtn), false, "cooling down: no blink")
		AssertEq(w.refreshBtn:GetAlpha(), 0.35, "cooling down: dimmed")
		AssertEq(w.refreshBtn._tooltip, Str("mail_refresh_tip") .. "\n" .. Str("mail_refresh_more_many", 4) .. "\n" .. Str("mail_refresh_cooldown", 30), "cooling down: the tooltip says the seconds left")

		FSM._api.CanCheckInbox = nil
		FSM._api.GetInboxNumItems = function()
			return #c.mails, #c.mails
		end
		Ctl().Refresh()
		AssertEq(Agio.Motion.HasAttention(w.refreshBtn), false, "nothing missing: no blink")
		AssertEq(w.refreshBtn:GetAlpha(), 1, "nothing missing: full alpha")
	end)

	Run("Mail FSM pace: a confirmed take starts the next mail on the next frame (no throttle delay)", function()
		local c = Setup()
		TrackTakes(c)
		FSM.StartOpenAll("all")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "the item of #2 is being taken")
		AssertEq(c.lastKind, "AutoLootMailItem", "the first take is the item auto loot of #2")
		FinishTake(c)
		AssertEq(c.lastTake, 1, "the next mail is called at once, by the confirmation, with no timer")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "its take is in flight")
		Drive(c, 20)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends after the gold of #1")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 2, "one call for each mail")
		AssertEq(CountCalls(c, "TakeInboxMoney"), 0, "the gold mail is taken whole, with no gold-only call")
	end)

	Run("Mail FSM pace: a partly taken mail is progress, its next call goes out on the update, and it is not taken twice", function()
		local c = Setup({ autoLootOne = true })
		TrackTakes(c)
		FSM.StartOpenAll("all")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 1, "one auto loot for mail #2")
		-- The client took one attachment: the mail stays with a new fingerprint, so the next call goes out on the update.
		FSM.OnWoWEvent("MAIL_INBOX_UPDATE")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 2, "the partly taken mail gets its next call on the update")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "the pass waits for that take")
		AssertEq(c.lastTake, 2, "the same mail")
		-- The second take empties the mail: its update finishes it, and the pass moves on to the gold of #1, once.
		FinishTake(c)
		AssertEq(CountCalls(c, "AutoLootMailItem"), 3, "after the mail is empty, the gold of #1 is called")
		Drive(c, 20)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends once the mails are empty")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 3, "no mail was taken twice")
	end)

	Run("Mail FSM pace: an Open All over a full page of 50 with more on the server ends with no automatic refresh", function()
		local mails = {}
		for i = 1, 50 do
			mails[i] = { sender = "Banco", subject = "Oro " .. i, money = 100, cod = 0, daysLeft = 20, hasItem = 0 }
		end
		local c = Setup({ mails = mails })
		TrackTakes(c)
		FSM._api.GetInboxNumItems = function()
			return #c.mails, 76
		end
		FSM.StartOpenAll("all")
		Drive(c, 200)
		AssertEq(FSM.GetState().state, "IDLE", "the loaded mails are done and the pass ends")
		AssertEq(FSM.GetState().reason, "done", "the pass ends normally")
		c.now = 1
		RunTimers(c, 5)
		AssertEq(CountCalls(c, "CheckInbox"), 0, "no inbox refresh: the player presses Refrescar for the other 26 mails")
	end)

	Run("Mail FSM pace: an item with stack room in a partial stack is taken with the bags full", function()
		local c = Setup({ freeSlots = 0 })
		FSM._api.GetItemInfo = function(itemID)
			if itemID == 1001 or itemID == 1002 then
				return "Item", nil, 1, 1, 1, "Trade Goods", "Cloth", 20
			end
			return nil
		end
		FSM.StartOpenAll("all")
		AssertEq(FSM.GetState().state, "WAIT_UPDATE", "the pass takes the items: they stack into partial stacks")
		AssertEq(CountCalls(c, "AutoLootMailItem"), 1, "the auto loot of #2 is issued")
		FSM.Stop("test_done")
	end)

	Run("Mail FSM pace: an unknown stack limit counts as no room, so the item of #2 is skipped and no false take starts", function()
		local c = Setup({ freeSlots = 0 })
		TrackTakes(c)
		FSM.StartOpenAll("all")
		Drive(c, 20)
		AssertEq(CountCalls(c, "AutoLootMailItem"), 1, "only the gold mail #1 is called: the item of #2 is not taken with full bags and no known stack limit")
		AssertEq(CountCalls(c, "TakeInboxMoney"), 0, "no gold-only call: the gold mail is taken whole, full bags never hold gold back")
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(FSM.GetState().reason, "bags_full", "the stop reason is bags_full")
	end)

	Run("Mail FSM pace: Open All never deletes a mail", function()
		local c = Setup()
		TrackTakes(c)
		FSM.StartOpenAll("all")
		Drive(c, 20)
		AssertEq(FSM.GetState().state, "IDLE", "the pass ends")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "no DeleteInboxItem call during Open All")
	end)

	Run("Mail FSM delete: a delete with a stale key never reaches the client", function()
		local c = Setup()
		local key = FSM.ReadMail(4).stableKey
		local ok, why = FSM.ReadDelete(2, key)
		AssertEq(ok, false, "the delete is refused")
		AssertEq(why, "stale", "the reason is stale: index 2 holds another mail")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "no DeleteInboxItem call")
	end)

	Run("Mail FSM delete: a delete on a mail with items, money or COD never reaches the client", function()
		local c = Setup()
		local logs = CaptureEvents({ ["mail.read.delete.refused"] = true }, function()
			local ok2, why2 = FSM.ReadDelete(2, FSM.ReadMail(2).stableKey)
			AssertEq(ok2, false, "items: refused")
			AssertEq(why2, "not_empty", "items: not_empty")
			local ok1, why1 = FSM.ReadDelete(1, FSM.ReadMail(1).stableKey)
			AssertEq(ok1, false, "gold: refused")
			AssertEq(why1, "not_empty", "gold: not_empty")
			local ok3, why3 = FSM.ReadDelete(3, FSM.ReadMail(3).stableKey)
			AssertEq(ok3, false, "COD: refused")
			AssertEq(why3, "cod", "COD: cod")
		end)
		AssertEq(CountCalls(c, "DeleteInboxItem"), 0, "DeleteInboxItem is never called on a mail that is not empty")
		AssertEq(#logs, 3, "each refusal is logged")
		AssertEq(logs[1].level, "warn", "a refusal is a warning")
	end)

	Run("Mail FSM delete: the empty mail the reader holds is deleted once, with its key", function()
		local c = Setup()
		local key = FSM.ReadMail(4).stableKey
		local ok, why = FSM.ReadDelete(4, key)
		AssertEq(ok, true, "the empty mail is deleted")
		AssertEq(why, nil, "no reason")
		AssertEq(CountCalls(c, "DeleteInboxItem"), 1, "one DeleteInboxItem call")
	end)

	Run("Mail FSM take: a take with a stale key never reaches the client", function()
		local c = Setup()
		local keyOne = FSM.ReadMail(1).stableKey
		local ok, why = FSM.QueueTakeItems(2, keyOne)
		AssertEq(ok, false, "the take all is refused")
		AssertEq(why, "stale", "stale")
		local okItem, whyItem = FSM.ReadTakeItem(2, 1, keyOne)
		AssertEq(okItem, false, "the item take is refused")
		AssertEq(whyItem, "stale", "stale")
		AssertEq(CountMutating(c), 0, "no take reached the client")
	end)

	-- Title bar: the title is the plain "Buzón" (Spanish) or "Mail" (English), with no letter count. The native button (the WoW
	-- mailbox) sits left of the close button, and the window has no "WoW UI" text button and no counter.
	Test("Mail title bar: the title is Buzón in Spanish and Mail in English with no counter, and the native button sits left of the close", function()
		Setup()
		local w = Ctl().Widgets
		local function TitleText()
			return w.headerTitle._twRender and w.headerTitle._twRender() or w.headerTitle._text
		end
		InLocale("esES", function()
			AssertEq(TitleText(), "Buzón", "the Spanish title is Buzón")
		end)
		InLocale("enUS", function()
			AssertEq(TitleText(), "Mail", "the English title is Mail")
		end)
		AssertEq(w.headerSummaryTxt, nil, "the title bar has no counter")
		AssertEq(w.headerWowUiBtn, nil, "there is no WoW UI text button")
		AssertEq(Str("mail_wow_ui"), "mail_wow_ui", "the WoW UI key is retired")
		EachWidget(Ctl().Frame(), function(node)
			AssertTrue(node._text ~= "WoW UI", "no widget reads WoW UI")
		end)
		AssertTrue(RightOffset(w.headerNativeBtn) < RightOffset(w.headerCloseBtn), "the native button sits left of the close button")
	end)

	Run("Mail panel: OpenAll skips BuildSendBatches while running, decouples MAIL_INBOX_UPDATE, and refreshes once on IDLE", function()
		local c = Setup({ bag = { BAG[1], BAG[2], BAG[3] } })
		local ctl = Ctl()
		ctl.Frame():Show()
		TrackTakes(c)

		local buildCalls = 0
		local savedBuild = FSM.BuildSendBatches
		FSM.BuildSendBatches = function(...)
			buildCalls = buildCalls + 1
			return savedBuild(...)
		end

		local ok, err = pcall(function()
			-- 1. Idle MAIL_INBOX_UPDATE does not scan bags (BuildSendBatches == 0).
			ctl.OnInboxUpdate()
			AssertEq(buildCalls, 0, "MAIL_INBOX_UPDATE never triggers BuildSendBatches")

			-- 2. During active OpenAll, neither FSM callbacks, OnInboxUpdate, nor BAG_UPDATE_DELAYED run BuildSendBatches.
			FSM.StartOpenAll("all")
			AssertTrue(FSM.GetState().state ~= "IDLE", "OpenAll is active")
			ctl.OnInboxUpdate()
			if MailPanel._renderPreview then
				MailPanel._renderPreview()
			end
			AssertEq(buildCalls, 0, "BuildSendBatches is skipped while OpenAll is active")

			-- Update bags while OpenAll is running (adds an item), then finish OpenAll.
			c.bag = { BAG[1], BAG[2] }
			Drive(c, 20)
			AssertEq(FSM.GetState().state, "IDLE", "OpenAll finished")
			AssertEq(buildCalls, 1, "BuildSendBatches runs once when OpenAll returns to IDLE")
			AssertEq(FindPreviewRow(1003), nil, "preview list reflects the bag change once OpenAll finishes")
		end)

		FSM.BuildSendBatches = savedBuild
		if not ok then
			error(err, 0)
		end
	end)

	Run("Mail panel: coalesces OpenAll redraws with C_Timer.After(0.05) when C_Timer is available", function()
		local savedTimer = _G.C_Timer
		local scheduled = {}
		_G.C_Timer = {
			After = function(delay, fn)
				scheduled[#scheduled + 1] = { delay = delay, fn = fn }
			end,
		}

		local c = Setup()
		local ctl = Ctl()
		ctl.Frame():Show()
		TrackTakes(c)

		local summaryCalls = 0
		local savedSummary = FSM.GetSummary
		FSM.GetSummary = function(...)
			summaryCalls = summaryCalls + 1
			return savedSummary(...)
		end

		local ok, err = pcall(function()
			FSM.StartOpenAll("all")
			-- StartOpenAll causes multiple FSM notifications (SCAN -> LOOT -> WAIT_UPDATE) plus an inbox update.
			ctl.OnInboxUpdate()
			ctl.OnInboxUpdate()
			AssertEq(summaryCalls, 0, "no synchronous GetSummary burst while C_Timer coalesces during OpenAll")
			-- Only the render timers count: the guided tour of the shown window arms its own 0.3 s start timer too.
			local renders = {}
			for _, timer in ipairs(scheduled) do
				if timer.delay == 0.05 then
					renders[#renders + 1] = timer
				end
			end
			AssertEq(#renders, 1, "only one 0.05s render timer is armed for the burst")
			AssertEq(renders[1].delay, 0.05, "coalesce delay is 0.05s")

			-- Firing the coalesced timer performs a single inbox redraw.
			renders[1].fn()
			AssertEq(summaryCalls, 1, "the coalesced timer executes one GetSummary redraw")

			-- Finish OpenAll cleanly and restore synchronous state.
			Drive(c, 20)
			AssertEq(FSM.GetState().state, "IDLE", "OpenAll returns to IDLE")
		end)

		FSM.GetSummary = savedSummary
		_G.C_Timer = savedTimer
		if not ok then
			error(err, 0)
		end
	end)

	-- =========================================================================
	-- New Mail redesign: history view, Contacts table, Alts section, send modes and confirmations
	-- =========================================================================
	Run("Mail panel: Buzón history saves the letter text, searches it and opens a read-only reader", function()
		Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local now = 1000 + 2 * 86400
		local History = Agio.MODULES.MailHistory
		History.ResetForTests()
		History.SetClockForTests(function() return now end)
		History.RecordTake("Brunilda|Lo del raid|20", { from = "Brunilda", subj = "Lo del raid", text = "Te dejo el oro del reparto del raid." }, 500, nil)
		History.RecordTake("Mordath|Telas|20", { from = "Mordath", subj = "Telas", text = "Ahí van las telas." }, 0, {
			{ itemID = 1001, name = "Hilo de Lino", count = 12 },
		})
		History.RecordTake(FSM.ReadMail(2).stableKey, { from = "Amigo Uno", subj = "Regalo" }, 10, nil)
		ctl.Refresh()
		AssertEq(w.viewHistBtn._label._text, Str("mail_history_tab"), "the tab label is plain Historial")
		AssertEq(w.viewHistBtn._badgeTxt._text, "2", "the tab badge counts the two visible history entries")
		AssertEq(w.histBox._shown, false, "the history is hidden on Entrada")
		Click(w.viewHistBtn)
		AssertEq(ctl.GetBoxView(), "hist", "the history view is chosen")
		AssertEq(w.histBox._shown, true, "the history table shows")
		AssertEq(w.histNote._shown, true, "the history note shows")
		AssertEq(w.histReaderBox._shown, false, "the reader is closed")
		AssertEq(w.inboxBox._shown, false, "the inbox list hides")
		local rows = ctl.HistoryRows()
		local function RowSubject(name)
			for i = 1, #rows do
				if rows[i]._shown and rows[i]._sender._text == name then
					return rows[i]
				end
			end
			return nil
		end
		AssertTrue(RowSubject("Brunilda") ~= nil, "sender shown")
		AssertTrue(RowSubject("Amigo Uno") == nil, "a letter with live content is not in the history")
		AssertTrue(RowSubject("Brunilda")._got == nil, "the TRAIA column is removed from the history grid")
		AssertTrue(RowSubject("Brunilda")._emptied._text ~= "", "the emptied relative time is shown")
		TypeSearch(w.searchBox, "reparto")
		AssertTrue(RowSubject("Brunilda") ~= nil, "search matches the saved body text")
		AssertTrue(RowSubject("Mordath") == nil, "non-matching history entries are hidden")
		TypeSearch(w.searchBox, "telas")
		local row = RowSubject("Mordath")
		AssertTrue(row ~= nil, "search filters the history by subject")
		Click(row)
		AssertEq(w.histReaderBox._shown, true, "clicking a row opens the read-only history reader")
		AssertEq(w.histBox._shown, false, "the table hides behind the reader")
		AssertEq(w.histSubjectTxt._text, "Telas", "the reader shows the subject")
		AssertTrue(w.histFromTxt._text:find("Mordath", 1, true) ~= nil, "the reader shows the sender")
		AssertTrue(w.histMetaTxt._text:find("7", 1, true) ~= nil, "the reader says it is kept for 7 days")
		AssertTrue(w.histGotTxt._text:find("Hilo de Lino", 1, true) ~= nil, "the reader shows what it brought")
		AssertEq(w.histBodyTxt._text, "Ahí van las telas.", "the reader shows the saved body text")
		TypeSearch(w.searchBox, "zzz")
		AssertEq(w.histReaderBox._shown, false, "the reader hides when the entry no longer matches")
		AssertEq(w.histBox._shown, true, "the history table shows instead")
		TypeSearch(w.searchBox, "telas")
		Click(w.histBackBtn)
		AssertEq(w.histReaderBox._shown, false, "Volver closes the reader")
		AssertEq(w.histBox._shown, true, "the history table shows again")
		Click(w.viewInBtn)
		AssertEq(ctl.GetBoxView(), "in", "Entrada is chosen again")
		AssertEq(w.inboxBox._shown, true, "the inbox list shows again")
		AssertEq(w.histBox._shown, false, "the history table hides")
		TypeSearch(w.searchBox, "")
		History.ResetForTests()
	end)
	Run("Mail panel: the contacts picker shows contacts and hidden counts, groups and the favourite star", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local Contacts = Agio.MODULES.MailContacts
		Contacts.RememberRecent("Amigo Uno")
		local savedAlts = Contacts.Alts
		Contacts.Alts = function() return { { name = "Alt Uno", class = "WARRIOR", level = 60, faction = "Alliance", realmKey = "pve" } } end
		local ok, err = pcall(function()
			ctl.Frame():SetSection("send")
			Click(w.contactosBtn)
			AssertEq(w.asideContactsHost._shown, true, "the picker shows inside Envío")
			local count = w.contactCountTxt._text
			AssertTrue(count:find("contactos", 1, true) ~= nil, "the count line counts contacts")
			AssertTrue(w.contactShowHidden ~= nil, "the show hidden toggle exists")
			local row = FindButton(w.contactPanel, "Amigo Uno")
			AssertTrue(row ~= nil, "the picker lists the recent contact")
			AssertTrue(row._star ~= nil and row._star._shown, "each contact row has its favourite star")
		end)
		Contacts.Alts = savedAlts
		_ = c
		if not ok then
			error(err, 0)
		end
	end)
	Run("Mail panel: Alts section lists account alts, edits rules, suggestions, market alt and opens the plan", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local Contacts = Agio.MODULES.MailContacts
		local Alts = Agio.MODULES.MailAlts
		local savedAlts, savedMe = Contacts.Alts, Contacts.ReadMe
		local savedPeek = Agio.ItemCatalog.Peek
		Agio.ItemCatalog.Peek = function(id)
			if tonumber(id) == 1001 then
				return { name = "Hilo de Lino", classID = 7, subclassID = 5 }
			end
			return savedPeek(id)
		end
		Contacts.Alts = function()
			return {
				{ name = "Lyssia", class = "DRUID", level = 41, faction = "Alliance", realmKey = "pve", profession = "Sastrería" },
				{ name = "Kaelen", class = "MAGE", level = 30, faction = "Alliance", realmKey = "pvp" },
			}
		end
		Contacts.ReadMe = function()
			return { name = "Lumen", realmKey = "pve", faction = "Alliance" }
		end
		local ok, err = pcall(function()
			Alts.AddRule("Lyssia", "item", 1001)
			Alts.SetMarketAlt("Lyssia")
			ctl.Frame():SetSection("alts")
			AssertEq(w.altsPanel._shown, true, "the Alts panel shows")
			local sub = w.headerSub._text
			AssertTrue(sub:find("alts", 1, true) ~= nil and sub:find("Lyssia", 1, true) ~= nil, "subtitle counts alts and names the market alt")
			AssertEq(#w.altsAltRows >= 2, true, "the alt list has rows")
			local rowLyssia, rowKaelen = nil, nil
			for _, r in ipairs(w.altsAltRows) do
				if r._shown and r._name._text == "Lyssia" then rowLyssia = r end
				if r._shown and r._name._text == "Kaelen" then rowKaelen = r end
			end
			AssertTrue(rowLyssia ~= nil and rowKaelen ~= nil, "both alts are listed")
			AssertEq(rowLyssia._tag._text, Str("mail_alt_market_tag"), "the market alt carries MERCADO")
			AssertEq(rowKaelen._tag._text, Str("mail_alt_other_realm"), "an alt on another realm is marked OTRO REINO")
			-- Select the reachable alt and check its detail, rule, suggestion and footer.
			Click(rowLyssia)
			AssertEq(w.altsNameTxt._text, "Lyssia", "the detail shows the chosen alt")
			AssertTrue(w.altsInfoTxt._text:find("Sastrería", 1, true) ~= nil, "the detail shows the profession")
			local ruleRow = w.altsRuleRows[1]
			AssertTrue(ruleRow ~= nil and ruleRow._shown, "the RECIBE rule row is shown")
			AssertEq(ruleRow._label._text, "Hilo de Lino", "the item rule shows the item name")
			local sugRow = w.altsSugRows[1]
			AssertTrue(sugRow ~= nil and sugRow._shown, "the profession suggestion is listed")
			AssertEq(sugRow._name._text:find("Tela", 1, true) ~= nil, true, "tailoring suggests Tela")
			Click(sugRow._addBtn)
			AssertEq(Alts.HasRule(Alts.GetRules(), "Lyssia", "cat", "Tela"), true, "Añadir adds the suggested rule")
			-- Remove the rule with its x.
			local second = w.altsRuleRows[2]
			AssertTrue(second ~= nil and second._shown, "the new rule is listed")
			Click(second._remove)
			AssertEq(Alts.HasRule(Alts.GetRules(), "Lyssia", "cat", "Tela"), false, "the x removes the rule")
			-- Market toggle off.
			Click(w.marketAltBtn)
			AssertEq(Alts.GetMarketAlt(), nil, "the market alt toggle clears the market alt")
			-- Send now switches Envío masivo to Repartir a mis alts.
			Click(w.altsSendNowBtn)
			AssertEq(ctl.Frame().nav._activeId, "send", "Enviar ahora opens Envío masivo")
			AssertEq(ctl.GetSendChoice(), "alts", "in Repartir a mis alts mode")
			AssertEq(w.previewHdrWhy._shown, true, "the plan shows the POR QUÉ column")
			AssertEq(w.goldInput._shown, false, "the money field hides in the plan")
			AssertEq(w.asideEditRulesBtn._shown, true, "the aside offers Editar las reglas")
		end)
		Contacts.Alts, Contacts.ReadMe = savedAlts, savedMe
		Agio.ItemCatalog.Peek = savedPeek
		Alts.SetMarketAlt(nil)
		Alts.RemoveRule("Lyssia", "item", 1001)
		_ = c
		if not ok then
			error(err, 0)
		end
	end)

	Run("Mail panel: the hidden-items eye lives in the Envío table header over the row eyes, and the market alt has its star", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local Contacts = Agio.MODULES.MailContacts
		local Alts = Agio.MODULES.MailAlts
		local savedAlts, savedMe = Contacts.Alts, Contacts.ReadMe
		Contacts.Alts = function()
			return {
				{ name = "Mordath", key = "Mordath-pve", class = "WARRIOR", level = 58, faction = "Alliance", realmKey = "pve", profession = "Herrería" },
				{ name = "Thrandor", key = "Thrandor-pve", class = "HUNTER", level = 12, faction = "Alliance", realmKey = "pve" },
			}
		end
		Contacts.ReadMe = function()
			return { name = "Lumen", realmKey = "pve", faction = "Alliance" }
		end
		Alts.SetMarketAlt("Mordath")
		local ok, err = pcall(function()
			ctl.Frame():SetSection("send")
			AssertTrue(w.sendHeadEye ~= nil and w.sendHeadEye._shown, "the hidden-items eye exists in Envío")
			AssertEq(w.sendHeadEye._parent, w.previewTblHdr, "the eye sits in the table header, right of CANT.")
			AssertEq(w.contactShowHidden._parent, w.contactPanel, "the contacts eye belongs to the embedded picker")
			Click(w.contactosBtn)
			AssertEq(w.asideContactsHost._shown, true, "the picker opens in the Envío aside")
			Click(w.contactosBtn)
			AssertEq(w.asideContactsHost._shown, false, "and closes")
			ctl.Frame():SetSection("alts")
			local star = nil
			for _, r in ipairs(w.altsAltRows) do
				if r._shown and r._name._text == "Mordath" then
					star = r._star
				end
			end
			AssertTrue(star ~= nil and star._shown == true, "the market alt carries its star")
		end)
		Contacts.Alts, Contacts.ReadMe = savedAlts, savedMe
		Alts.SetMarketAlt(nil)
		_ = c
		if not ok then
			error(err, 0)
		end
	end)
	Run("Mail panel: an account alt without a mail address is refused by Repartir a mis alts, logged, and never mailed by its bare name", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		local Contacts = Agio.MODULES.MailContacts
		local Alts = Agio.MODULES.MailAlts
		local Characters = Agio.Characters
		local savedAlts, savedMe = Contacts.Alts, Contacts.ReadMe
		local savedTarget = Characters.MailTarget
		Contacts.Alts = function()
			return { { name = "Lyssia", class = "DRUID", level = 41, faction = "Alliance", realmKey = "pve", profession = "Sastrería" } }
		end
		Contacts.ReadMe = function()
			return { name = "Lumen", realmKey = "pve", faction = "Alliance" }
		end
		local ok, err = pcall(function()
			Alts.AddRule("Lyssia", "item", 1001)
			Alts.SetMarketAlt(nil)
			-- The core gives no mail address for the alt: the alt must be refused, not sent to its bare name.
			Characters.MailTarget = function()
				return nil
			end
			ctl.SetSendChoice("alts")
			local logs = CaptureEvents({ ["panel.alt.address"] = true }, function()
				Click(w.sendBtn)
			end)
			AssertEq(#c.sent, 0, "nothing is mailed to the alt by its bare name")
			AssertEq(#logs, 1, "the refused alt is logged once")
		end)
		Characters.MailTarget = savedTarget
		Contacts.Alts, Contacts.ReadMe = savedAlts, savedMe
		Alts.RemoveRule("Lyssia", "item", 1001)
		Alts.SetMarketAlt(nil)
		ctl.SetSendChoice("sel")
		if not ok then
			error(err, 0)
		end
	end)

	Run("Mail panel: send mode select and Enviar sends directly with no confirmation dialog", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		AssertTrue(w.sendModePicker ~= nil, "one mode select exists")
		AssertEq(w.sendAllBtn, nil, "there is no second send button")
		ctl.SetSendChoice("all")
		AssertEq(ctl.GetSendChoice(), "all", "mode all chosen")
		ctl.SetSendChoice("alts")
		AssertEq(w.goldInput._shown, false, "money hides in Repartir a mis alts")
		AssertEq(w.asideAltsBody._shown, true, "the aside explains the share-out")
		ctl.SetSendChoice("sel")
		AssertEq(w.goldInput._shown, true, "money shows again in Enviar lo marcado")
		Click(FindPreviewRow(1001))
		Click(w.sendBtn)
		AssertEq(lastDialog, nil, "no confirmation dialog opens")
		AssertEq(#c.sent, 1, "Enviar sends the mail directly")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
	end)

	Run("Mail panel: ignored items are restored by the row click and by the restore eye button", function()
		local c = Setup()
		local ctl = Ctl()
		local w = ctl.Widgets
		ctl.Frame():SetSection("send")
		ctl.Refresh()
		local row = FindPreviewRow(1001)
		AssertTrue(row ~= nil, "the row of item 1001 is listed")
		local ignored = CaptureNotices(function()
			Click(row._hideBtn)
		end)
		AssertEq(#ignored, 0, "ignoring an item shows no notice")
		AssertEq(#FSM.GetHiddenItems(), 1, "the item is ignored")
		AssertTrue(w.sendHeadEye:IsShown(), "the header eye shows in the bulk send section")
		Click(w.sendHeadEye)
		local hiddenRow = FindPreviewRow(1001)
		AssertTrue(hiddenRow ~= nil and hiddenRow._isIgnored == true, "the ignored row is listed in the ignored view")
		AssertTrue(hiddenRow._restoreBtn ~= nil and hiddenRow._restoreBtn:IsShown(), "the ignored row shows the restore eye button")
		local restored = CaptureNotices(function()
			Click(hiddenRow._restoreBtn)
		end)
		AssertEq(#FSM.GetHiddenItems(), 0, "the restore eye button restores the item")
		AssertEq(#restored, 0, "restoring an item shows no notice")

		-- The row click restores too: a second ignored item is ignored, opened in the ignored view and its row clicked.
		local row2 = FindPreviewRow(1002)
		AssertTrue(row2 ~= nil, "the row of item 1002 is listed")
		Click(row2._hideBtn)
		AssertEq(#FSM.GetHiddenItems(), 1, "item 1002 is ignored")
		Click(w.sendHeadEye)
		local hiddenRow2 = FindPreviewRow(1002)
		AssertTrue(hiddenRow2 ~= nil and hiddenRow2._isIgnored == true, "the ignored row of item 1002 is listed")
		Click(hiddenRow2)
		AssertEq(#FSM.GetHiddenItems(), 0, "the ignored row click restores the item")
	end)

	-- Restore the shared state the other tests expect.
	FSM.Stop("test_done")
	FSM.SetCallback(nil)
	FSM.SetSendDoneCallback(nil)
	FSM.ResetAPI()
	Agio.Log = savedLog
	Agio.Print = savedPrint
	RemoveFakes()
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
