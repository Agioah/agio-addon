-- Offline tests of the drag service Agio.UI.ItemDrag: the ghost (created once, follows the cursor), the target pick (shown,
-- mouse over, topmost level, last registered on a tie), the hover on each change of target, the refusal path (no drop), the
-- release with no target, the candidate marks, a failing handler (logged, the drag still ends), BindSource (hooks, no
-- replaced script, a frame that cannot drag), and a source guard: the file never reads or sets the game cursor item.
-- The frames, the cursor, the catalogue and Agio.Log are faked. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(loadfile("Agio/UI/ItemDrag.lua"))()
	local ItemDrag = Agio.UI.ItemDrag

	local ICON_FALLBACK = 134400

	-- The ghost the module creates (the only frame it creates through CreateFrame).
	local ghostFrame = nil

	-- A fake frame: the methods the drag uses are recorded, any other capitalised method is a no-op (the skin's painting).
	local METHODS = {}
	function METHODS.SetScript(self, name, fn) self._scripts[name] = fn end
	function METHODS.GetScript(self, name) return self._scripts[name] end
	function METHODS.HookScript(self, name, fn)
		self._hooks[name] = self._hooks[name] or {}
		table.insert(self._hooks[name], fn)
	end
	function METHODS.RegisterForDrag(self, ...) self._dragButtons = { ... } end
	function METHODS.IsVisible(self) return self._visible end
	function METHODS.IsMouseOver(self) return self._mouseOver end
	function METHODS.GetFrameLevel(self) return self._level end
	function METHODS.CreateTexture(self) return setmetatable({ _kind = "Texture" }, getmetatable(self)) end
	function METHODS.CreateFontString(self) return setmetatable({ _kind = "FontString" }, getmetatable(self)) end
	function METHODS.SetTexture(self, tex) self._texture = tex end
	function METHODS.SetText(self, text) self._text = tostring(text) end
	function METHODS.SetTextColor(self, r, g, b, a) self._color = { r, g, b, a } end
	function METHODS.GetStringWidth(self) return #(self._text or "") * 6 end
	function METHODS.SetPoint(self, ...)
		self._points = self._points or {}
		self._points[#self._points + 1] = { ... }
	end
	function METHODS.ClearAllPoints(self) self._points = {} end
	function METHODS.SetSize(self, w, h) self._size = { w, h } end
	function METHODS.Show(self) self._shown = true end
	function METHODS.Hide(self) self._shown = false end
	function METHODS.IsShown(self) return self._shown == true end
	function METHODS.EnableMouse(self, on) self._mouse = on end

	local function Widget(kind)
		local w = { _kind = kind, _scripts = {}, _hooks = {}, _level = 1, _visible = false, _mouseOver = false, _shown = false }
		return setmetatable(w, {
			__index = function(_, k)
				if METHODS[k] then
					return METHODS[k]
				end
				if type(k) == "string" and k:match("^%u") then
					return function() end
				end
				return nil
			end,
		})
	end

	-- Runs fn(env) with the client stubs in place and restores them after (also when fn fails).
	-- env.Target(name, opts) makes a frame (opts.level, opts.mouse, opts.visible); env.Handlers(name, opts) the handlers of a
	-- target, which log every call into env.calls; env.Count(name, call, on) counts them; env.Tick() runs one frame of the drag.
	local function WithStubs(fn)
		local saved = { CreateFrame = _G.CreateFrame, GetCursorPosition = _G.GetCursorPosition, UIParent = _G.UIParent }
		local savedGet, savedLog = Agio.ItemCatalog.Get, Agio.Log
		local env = { made = {}, calls = {}, logs = {}, cursor = { x = 100, y = 200 }, scale = 1 }
		_G.CreateFrame = function(kind)
			ghostFrame = Widget(kind)
			return ghostFrame
		end
		_G.GetCursorPosition = function() return env.cursor.x, env.cursor.y end
		_G.UIParent = { GetEffectiveScale = function() return env.scale end }
		Agio.ItemCatalog.Get = function(id)
			if id == 555 then
				return { name = "Test Ore", quality = 3, icon = 1234 }
			end
			return nil
		end
		Agio.Log = function(level, mod, evt, msg, data)
			env.logs[#env.logs + 1] = { level = level, mod = mod, evt = evt, data = data }
		end

		function env.Target(name, opts)
			opts = opts or {}
			local frame = Widget("Frame")
			frame._name = name
			frame._level = opts.level or 1
			frame._visible = opts.visible ~= false
			frame._mouseOver = opts.mouse == true
			env.made[#env.made + 1] = frame
			return frame
		end

		function env.Handlers(name, opts)
			opts = opts or {}
			local h = {}
			h.accept = function(itemId)
				env.calls[#env.calls + 1] = { who = name, call = "accept", itemId = itemId }
				if opts.error then
					error("accept failed on purpose")
				end
				return opts.ok ~= false, opts.reason
			end
			h.drop = function(itemId, source)
				env.calls[#env.calls + 1] = { who = name, call = "drop", itemId = itemId, source = source }
			end
			h.hover = function(itemId, on, ok, reason)
				env.calls[#env.calls + 1] = { who = name, call = "hover", on = on, ok = ok, reason = reason }
			end
			if opts.candidate then
				h.candidate = function(itemId, on)
					env.calls[#env.calls + 1] = { who = name, call = "candidate", on = on }
				end
			end
			return h
		end

		function env.Count(name, call, on)
			local n = 0
			for _, c in ipairs(env.calls) do
				if c.who == name and c.call == call and (on == nil or c.on == on) then
					n = n + 1
				end
			end
			return n
		end

		function env.Tick()
			ghostFrame._scripts.OnUpdate(ghostFrame)
		end

		local ok, err = pcall(fn, env)
		-- The frames of this test leave the targets: hidden and not under the mouse for the next tests.
		for _, frame in ipairs(env.made) do
			frame._visible, frame._mouseOver = false, false
		end
		if ItemDrag.IsDragging() then
			ItemDrag.Cancel()
		end
		_G.CreateFrame, _G.GetCursorPosition, _G.UIParent = saved.CreateFrame, saved.GetCursorPosition, saved.UIParent
		Agio.ItemCatalog.Get, Agio.Log = savedGet, savedLog
		if not ok then
			error(err, 0)
		end
	end

	Test("ItemDrag: the target under the cursor is the topmost shown one, the last registered on a level tie", function()
		WithStubs(function(env)
			local low = env.Target("low", { level = 3, mouse = true })
			local high = env.Target("high", { level = 9, mouse = true })
			local tie = env.Target("tie", { level = 9, mouse = true })
			ItemDrag.RegisterTarget(low, env.Handlers("low"))
			ItemDrag.RegisterTarget(high, env.Handlers("high"))
			ItemDrag.RegisterTarget(tie, env.Handlers("tie"))
			AssertTrue(ItemDrag.Begin(555, { kind = "ah" }), "the drag starts")
			env.Tick()
			AssertEq(env.Count("tie", "hover", true), 1, "the topmost (last registered at level 9) gets the hover")
			AssertEq(env.Count("high", "hover"), 0, "a target at the same level registered earlier is not the target")
			AssertEq(env.Count("low", "hover"), 0, "a lower level is not the target")
			AssertEq(env.Count("tie", "accept"), 1, "the target is asked once when it becomes the target")
		end)
	end)

	Test("ItemDrag: the hover runs on each change of target, off for the one left, and not on every frame", function()
		WithStubs(function(env)
			local a = env.Target("a", { mouse = true })
			local b = env.Target("b")
			ItemDrag.RegisterTarget(a, env.Handlers("a"))
			ItemDrag.RegisterTarget(b, env.Handlers("b"))
			ItemDrag.Begin(555, { kind = "ah" })
			env.Tick()
			env.Tick()
			AssertEq(env.Count("a", "hover", true), 1, "a gets one hover on while the cursor stays on it")
			a._mouseOver, b._mouseOver = false, true
			env.Tick()
			AssertEq(env.Count("a", "hover", false), 1, "a gets hover off when the cursor leaves it")
			AssertEq(env.Count("b", "hover", true), 1, "b gets hover on when the cursor enters it")
			AssertEq(env.Count("b", "hover", false), 0, "b is not switched off while the cursor is on it")
		end)
	end)

	Test("ItemDrag: a target that refuses shows the refusal on hover and never gets the drop", function()
		WithStubs(function(env)
			local target = env.Target("shelf", { mouse = true })
			ItemDrag.RegisterTarget(target, env.Handlers("shelf", { ok = false, reason = "already_here" }))
			ItemDrag.Begin(555, { kind = "list" })
			env.Tick()
			local hover
			for _, c in ipairs(env.calls) do
				if c.who == "shelf" and c.call == "hover" and c.on == true then hover = c end
			end
			AssertTrue(hover ~= nil, "the hover is shown")
			AssertEq(hover.ok, false, "the hover says the item is refused")
			AssertEq(hover.reason, "already_here", "the hover carries the reason")
			AssertEq(ItemDrag.Finish(), false, "the release does not drop on a refusing target")
			AssertEq(env.Count("shelf", "drop"), 0, "the refused drop is not called")
			AssertEq(env.Count("shelf", "hover", false), 1, "the hover is cleared when the drag ends")
			AssertEq(ItemDrag.IsDragging(), false, "the drag is ended")
		end)
	end)

	Test("ItemDrag: releasing with no target under the cursor drops nothing and ends the drag", function()
		WithStubs(function(env)
			local target = env.Target("shelf")
			ItemDrag.RegisterTarget(target, env.Handlers("shelf"))
			ItemDrag.Begin(555, { kind = "ah" })
			env.Tick()
			AssertEq(ItemDrag.Finish(), false, "no target: nothing is dropped")
			AssertEq(env.Count("shelf", "drop"), 0, "the drop is not called")
			AssertEq(env.Count("shelf", "accept"), 0, "no target is asked to accept")
			AssertEq(ItemDrag.IsDragging(), false, "the drag ends")
			AssertEq(ItemDrag.CurrentItem(), nil, "no item is current after the drag")
			AssertEq(ItemDrag.Finish(), false, "a second release with no drag does nothing")
		end)
	end)

	Test("ItemDrag: releasing on an accepting target drops the item with its source, once", function()
		WithStubs(function(env)
			local target = env.Target("group", { mouse = true })
			ItemDrag.RegisterTarget(target, env.Handlers("group"))
			local source = { kind = "list", container = { name = "list" } }
			AssertTrue(ItemDrag.Begin(555, source))
			AssertEq(ItemDrag.CurrentItem(), 555, "the current item is the dragged one")
			env.Tick()
			AssertEq(ItemDrag.Finish(), true, "the release drops on the accepting target")
			AssertEq(env.Count("group", "drop"), 1, "the drop is called once")
			local drop
			for _, c in ipairs(env.calls) do
				if c.call == "drop" then drop = c end
			end
			AssertEq(drop.itemId, 555, "the drop gets the item")
			AssertEq(drop.source, source, "the drop gets the source table of the drag")
			AssertEq(ItemDrag.IsDragging(), false, "the drag ends with the drop")
		end)
	end)

	Test("ItemDrag: a failing accept is logged as an error, refuses the item and the drag still ends", function()
		WithStubs(function(env)
			local target = env.Target("broken", { mouse = true })
			ItemDrag.RegisterTarget(target, env.Handlers("broken", { error = true }))
			ItemDrag.Begin(555, { kind = "ah" })
			env.Tick()
			AssertEq(ItemDrag.Finish(), false, "a failing accept drops nothing")
			AssertEq(env.Count("broken", "drop"), 0, "the drop is not called")
			local logged = false
			for _, l in ipairs(env.logs) do
				if l.level == "error" and l.evt == "accept" then logged = true end
			end
			AssertTrue(logged, "the failing accept is logged with its level and event")
			AssertEq(ItemDrag.IsDragging(), false, "the drag ends")
		end)
	end)

	Test("ItemDrag: candidates are told at the start for the shown targets only, and off at the end", function()
		WithStubs(function(env)
			local shown = env.Target("shown")
			local hidden = env.Target("hidden", { visible = false })
			local plain = env.Target("plain")
			ItemDrag.RegisterTarget(shown, env.Handlers("shown", { candidate = true }))
			ItemDrag.RegisterTarget(hidden, env.Handlers("hidden", { candidate = true }))
			ItemDrag.RegisterTarget(plain, env.Handlers("plain"))
			ItemDrag.Begin(555, { kind = "ah" })
			AssertEq(env.Count("shown", "candidate", true), 1, "a shown target is a candidate at the start")
			AssertEq(env.Count("hidden", "candidate"), 0, "a hidden target is not told")
			AssertEq(env.Count("plain", "candidate"), 0, "a target without the handler is not told")
			ItemDrag.Finish()
			AssertEq(env.Count("shown", "candidate", false), 1, "the candidate mark is cleared at the end")
			AssertEq(env.Count("hidden", "candidate", false), 0, "nothing is cleared where nothing was marked")
		end)
	end)

	Test("ItemDrag: cancel ends a drag without a drop and a second cancel does nothing", function()
		WithStubs(function(env)
			local target = env.Target("group", { mouse = true })
			ItemDrag.RegisterTarget(target, env.Handlers("group"))
			ItemDrag.Begin(555, { kind = "ah" })
			env.Tick()
			AssertEq(ItemDrag.Cancel(), true, "a drag on is cancelled")
			AssertEq(env.Count("group", "drop"), 0, "a cancel drops nothing")
			AssertEq(env.Count("group", "hover", false), 1, "the hover is cleared")
			AssertEq(ItemDrag.IsDragging(), false, "no drag after the cancel")
			AssertEq(ItemDrag.Cancel(), false, "a second cancel finds no drag")
		end)
	end)

	Test("ItemDrag: no item means no drag; the ghost follows the cursor and shows the catalogue name and icon", function()
		WithStubs(function(env)
			AssertEq(ItemDrag.Begin(nil, { kind = "ah" }), false, "a drag without an item does not start")
			AssertEq(ItemDrag.IsDragging(), false, "no drag was started")
			env.scale = 2
			env.cursor.x, env.cursor.y = 100, 200
			AssertTrue(ItemDrag.Begin(555, { kind = "ah" }))
			AssertEq(ghostFrame._twName._text, "Test Ore", "the name comes from the catalogue")
			AssertEq(ghostFrame._twIcon._texture, 1234, "the icon comes from the catalogue")
			local point = ghostFrame._points[#ghostFrame._points]
			AssertEq(point[4], 100 / 2 + 14, "the ghost is 14 units right of the cursor")
			AssertEq(point[5], 200 / 2 - 10, "the ghost is 10 units below the cursor")
			ItemDrag.Cancel()
			AssertTrue(ItemDrag.Begin(999, { kind = "ah" }))
			AssertEq(ghostFrame._twName._text, "#999", "an item without catalogue data shows its id")
			AssertEq(ghostFrame._twIcon._texture, ICON_FALLBACK, "an item without catalogue data shows the fallback icon")
		end)
	end)

	Test("ItemDrag: BindSource hooks the drag and keeps the button's own scripts", function()
		WithStubs(function(env)
			local button = Widget("Button")
			local click = function() end
			button:SetScript("OnClick", click)
			local seen = {}
			local bound = ItemDrag.BindSource(button, function(self)
				seen[#seen + 1] = self
				return 555, { kind = "ah", frame = self }
			end)
			AssertEq(bound, true, "a frame that can drag is bound")
			AssertEq(button._dragButtons[1], "LeftButton", "the left button starts the drag")
			AssertEq(button:GetScript("OnClick"), click, "the click script is not replaced")
			AssertTrue(button._hooks.OnDragStart ~= nil and button._hooks.OnDragStop ~= nil, "both drag scripts are hooked")
			button._hooks.OnDragStart[1](button)
			AssertEq(ItemDrag.CurrentItem(), 555, "the drag start begins the drag of the item")
			AssertEq(seen[1], button, "the source is asked with its button")
			button._hooks.OnDragStop[1](button)
			AssertEq(ItemDrag.IsDragging(), false, "the drag stop ends the drag")
			-- Binding again replaces only the item source; the hooks are not doubled.
			ItemDrag.BindSource(button, function() return nil end)
			button._hooks.OnDragStart[1](button)
			AssertEq(ItemDrag.IsDragging(), false, "a source that gives no item starts no drag")
			AssertEq(#button._hooks.OnDragStart, 1, "a second bind does not hook the scripts again")
		end)
	end)

	Test("ItemDrag: BindSource skips a frame that cannot drag", function()
		WithStubs(function()
			AssertEq(ItemDrag.BindSource({ SetScript = function() end }, function() return 1 end), false, "a stub without RegisterForDrag is skipped")
			AssertEq(ItemDrag.BindSource(nil, function() return 1 end), false, "no frame is skipped")
			AssertEq(ItemDrag.BindSource(Widget("Button"), nil), false, "no item source is skipped")
		end)
	end)

	Test("ItemDrag: EndedRecently is true only within the seconds after a drop or a cancel, so a row's release click can be ignored", function()
		WithStubs(function(env)
			local realGetTime = _G.GetTime
			local clock = 100
			_G.GetTime = function() return clock end
			local ok, err = pcall(function()
				AssertEq(ItemDrag.EndedRecently(0.3), false, "no drag has ended yet")
				local src = env.Target("src", { visible = true })
				ItemDrag.RegisterTarget(src, env.Handlers("src"))
				ItemDrag.Begin(555, { kind = "list" })
				AssertEq(ItemDrag.EndedRecently(0.3), false, "a drag on is not an ended drag")
				clock = 101
				ItemDrag.Finish()
				AssertEq(ItemDrag.EndedRecently(0.3), true, "the drop ended the drag at this moment")
				clock = 101.2
				AssertEq(ItemDrag.EndedRecently(0.3), true, "still inside the window")
				clock = 101.5
				AssertEq(ItemDrag.EndedRecently(0.3), false, "the window is over")
				ItemDrag.Begin(555, { kind = "list" })
				clock = 102
				AssertEq(ItemDrag.Cancel(), true, "a cancel ends the drag too")
				AssertEq(ItemDrag.EndedRecently(0.3), true, "a cancelled drag counts as ended")
			end)
			_G.GetTime = realGetTime
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("ItemDrag: JustDragged is true while a drag is on and for the window after it ends, so a release click is ignored", function()
		WithStubs(function(env)
			local realGetTime = _G.GetTime
			local clock = 200
			_G.GetTime = function() return clock end
			local ok, err = pcall(function()
				AssertEq(ItemDrag.JustDragged(), false, "no drag yet")
				local src = env.Target("src", { visible = true })
				ItemDrag.RegisterTarget(src, env.Handlers("src"))
				ItemDrag.Begin(777, { kind = "list" })
				AssertEq(ItemDrag.JustDragged(), true, "a drag on counts")
				clock = 201
				ItemDrag.Finish()
				AssertEq(ItemDrag.JustDragged(), true, "the drop just ended the drag")
				clock = 201.2
				AssertEq(ItemDrag.JustDragged(), true, "still inside the 0.3 s default window")
				clock = 201.5
				AssertEq(ItemDrag.JustDragged(), false, "the window is over")
				AssertEq(ItemDrag.JustDragged(0.1), false, "the seconds argument sets the window")
			end)
			_G.GetTime = realGetTime
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("ItemDrag: the source never reads or sets the game cursor item", function()
		local fh = assert(io.open("Agio/UI/ItemDrag.lua", "r"), "cannot open ItemDrag.lua")
		local src = fh:read("*a")
		fh:close()
		for _, api in ipairs({ "GetCursorInfo", "PickupItem", "ClearCursor" }) do
			AssertEq(src:find(api, 1, true), nil, "ItemDrag.lua must not use " .. api)
		end
		AssertTrue(src:find("RegisterForDrag", 1, true) ~= nil, "the drag uses the client's drag scripts")
	end)
end
