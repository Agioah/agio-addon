-- Offline tests of the item finder's row tooltips (Agio/UI/ItemFinder.lua): a row shows the shared item tooltip of its item
-- (Agio.Kit.ShowItemTooltip, the helper of the other item lists), the rows are recycled so the tooltip always reads the item
-- under the mouse, it hides on leave, on a scroll, on a new search and on close, a refresh keeps it on the row under the
-- mouse, the character lines show none, and the clicks still open a row. Loaded by tests/run.lua after the item finder:
--   assert(loadfile("../tests/item_finder_tooltip.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(Agio.UI and Agio.UI.ItemFinder and Agio.Kit, "item_finder_tooltip: the item finder and Kit must be loaded first")
	local Finder = Agio.UI.ItemFinder
	local ITEM_A, ITEM_B = 1001, 1002
	local ME, ALT = "Tito-Forever", "Alt-Forever"
	local NAMES = { [ITEM_A] = "Lingote de torio", [ITEM_B] = "Mineral de torio" }

	local savedCreateFrame, savedUIParent, savedTooltip = _G.CreateFrame, _G.UIParent, _G.GameTooltip

	-- A stand-in frame: state and scripts are kept, every other method does nothing.
	local function NewWidget(kind, name, parent)
		local w = { _kind = kind, _name = name, _parent = parent, _text = "", _children = {}, _scripts = {}, _shown = true }
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = w
		end
		if name then
			_G[name] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then
					return function(self) return NewWidget("FontString", nil, self) end
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" then
					return function(self) return NewWidget("Texture", nil, self) end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then
					return function(self) return math.ceil(6 * #tostring(self._text or "")) end
				end
				if k == "GetWidth" then return function(self) return self._w or 640 end end
				if k == "GetHeight" then return function(self) return self._h or 520 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "IsMouseOver" then return function(self) return self._mouse == true end end
				if k == "Show" then
					return function(self)
						local was = self._shown
						self._shown = true
						if not was and self._scripts.OnShow then
							self._scripts.OnShow(self)
						end
					end
				end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				-- A hook runs after the handler it follows, as the client does: it does not replace it.
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				return function() end
			end,
		})
	end

	-- The client's tooltip: it records what the helper asks of it.
	local function NewTooltip()
		local tip = { shown = false, calls = {} }
		function tip:SetOwner(owner, anchor)
			self.owner, self.anchor = owner, anchor
		end
		function tip:SetItemByID(id)
			self.calls[#self.calls + 1] = "id:" .. tostring(id)
			self.item = id
		end
		function tip:SetHyperlink(link)
			self.calls[#self.calls + 1] = "link:" .. tostring(link)
			self.item = link
		end
		function tip:SetBagItem() self.calls[#self.calls + 1] = "bag" end
		function tip:Show() self.shown = true end
		function tip:Hide() self.shown = false end
		return tip
	end

	local function OwnedRows()
		return {
			[ITEM_A] = {
				{ charKey = ME, source = "bags", count = 12, enabled = true, ts = 1 },
				{ charKey = ALT, source = "mail", count = 3, enabled = true, ts = 1 },
			},
			[ITEM_B] = {
				{ charKey = ME, source = "bags", count = 7, enabled = true, ts = 1 },
			},
		}
	end

	-- Runs `fn` with the owned items (the inventory and catalog contracts stubbed), then puts the real ones back.
	local function WithOwned(fn)
		local inv, catalog = Agio.Inventory, Agio.ItemCatalog
		local saved = {
			GetTotals = inv.GetTotals, GetBreakdown = inv.GetBreakdown, GetCharacters = inv.GetCharacters,
			IsStored = catalog.IsStored, Get = catalog.Get, Prioritize = catalog.Prioritize,
		}
		local rows = OwnedRows()
		inv.GetTotals = function()
			local totals = {}
			for id, list in pairs(rows) do
				local units = 0
				for _, r in ipairs(list) do
					units = units + r.count
				end
				totals["i:" .. id] = units
			end
			return totals
		end
		inv.GetBreakdown = function(itemKey)
			local id = tonumber(string.match(itemKey, "(%d+)$"))
			local out = {}
			for _, r in ipairs(rows[id] or {}) do
				out[#out + 1] = r
			end
			return out
		end
		inv.GetCharacters = function()
			return { { charKey = ME, name = "Tito" }, { charKey = ALT, name = "Alt" } }
		end
		catalog.IsStored = function(id) return NAMES[tonumber(id)] ~= nil end
		catalog.Get = function(id)
			local name = NAMES[tonumber(id)]
			return name and { name = name } or nil
		end
		catalog.Prioritize = function() end
		local ok, err = pcall(fn)
		inv.GetTotals, inv.GetBreakdown, inv.GetCharacters = saved.GetTotals, saved.GetBreakdown, saved.GetCharacters
		catalog.IsStored, catalog.Get, catalog.Prioritize = saved.IsStored, saved.Get, saved.Prioritize
		if not ok then
			error(err, 0)
		end
	end

	-- Every frame below `root`, depth first.
	local function Walk(root, out)
		out = out or {}
		for _, child in ipairs(root._children or {}) do
			out[#out + 1] = child
			Walk(child, out)
		end
		return out
	end

	-- The rows of the list (the pooled buttons that carry an entry), in the order the pool made them.
	local function RowsOf(window)
		local rows = {}
		for _, w in ipairs(Walk(window)) do
			if w._kind == "Button" and w._entry and w._shown then
				rows[#rows + 1] = w
			end
		end
		return rows
	end

	-- Builds the finder with the harness frames and runs its OnShow, as the client does.
	local function OpenFinder()
		_G.CreateFrame = function(kind, name, parent)
			return NewWidget(kind, name, parent)
		end
		if not _G.UIParent then
			_G.UIParent = NewWidget("Frame", "UIParent", nil)
		end
		Finder.Show()
		local window = _G.AgioItemFinderFrame
		assert(window, "item_finder_tooltip: the finder window was not built")
		window._scripts.OnShow(window)
		return window
	end

	local function RowFor(window, id)
		for _, row in ipairs(RowsOf(window)) do
			if row._entry.id == id then
				return row
			end
		end
		return nil
	end

	local function Hover(row, mouseOver)
		row._mouse = mouseOver ~= false
		row._scripts.OnEnter(row)
	end

	local function Leave(row)
		row._mouse = false
		row._scripts.OnLeave(row)
	end

	-- Runs `fn` with a fresh client tooltip; restores the real globals afterwards.
	local function WithTooltip(fn)
		local tip = NewTooltip()
		_G.GameTooltip = tip
		local ok, err = pcall(fn, tip)
		_G.GameTooltip = savedTooltip
		_G.CreateFrame, _G.UIParent = savedCreateFrame, savedUIParent
		if not ok then
			error(err, 0)
		end
	end

	Test("item finder tooltip: a row shows the shared item tooltip of its item, anchored to the row", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_A)
				AssertTrue(row ~= nil, "the owned item is listed")
				Hover(row)
				AssertEq(tip.shown, true, "the tooltip shows on enter")
				AssertEq(tip.owner, row, "the row owns the tooltip")
				AssertEq(tip.anchor, "ANCHOR_RIGHT", "the anchor is the one of the other item lists")
				AssertEq(tip.item, ITEM_A, "the id of the row's item is the one shown (no link is kept for a listed id)")
				Leave(row)
				AssertEq(tip.shown, false, "the tooltip hides on leave")
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: the rows are recycled, so each row shows the item it holds when the mouse enters it", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local a, b = RowFor(window, ITEM_A), RowFor(window, ITEM_B)
				AssertTrue(a ~= nil and b ~= nil, "both items are listed")
				Hover(b)
				AssertEq(tip.item, ITEM_B, "the second row shows its own item")
				Leave(b)
				Hover(a)
				AssertEq(tip.item, ITEM_A, "the first row shows its own item")
				Leave(a)
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: a new search hides it", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_A)
				Hover(row)
				AssertEq(tip.shown, true, "shown before the search")
				local box = Finder.TourParts().search
				box._scripts.OnTextChanged(box, true)
				AssertEq(tip.shown, false, "a new search hides the tooltip")
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: a refresh with the mouse still on a row shows that row's item again (a row opened by its click)", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_A)
				Hover(row)
				tip.calls = {}
				row._scripts.OnClick(row)
				AssertEq(tip.shown, true, "the row under the mouse keeps its tooltip after the click opens it")
				AssertEq(tip.owner, RowFor(window, ITEM_A), "the tooltip belongs to the row that is under the mouse")
				AssertEq(tip.item, ITEM_A, "the same item is shown")
				Leave(row)
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: a refresh without the mouse on a row shows none", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_A)
				Hover(row)
				Leave(row)
				tip.calls = {}
				row._scripts.OnClick(row)
				AssertEq(tip.shown, false, "no tooltip is shown when the mouse is not on a row")
				AssertEq(#tip.calls, 0, "the helper is not called")
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: an item that loads while the mouse is on its row is shown again with the client's data", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_B)
				Hover(row)
				tip.calls = {}
				local loaded = Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED or "ITEM_INFO_LOADED"
				Agio.Events.Emit(loaded, ITEM_B)
				AssertEq(tip.calls[1], "id:" .. ITEM_B, "the tooltip of the row is read again when its item loads")
				AssertEq(tip.shown, true, "and it stays shown")
				Agio.Events.Emit(loaded, ITEM_A)
				AssertEq(#tip.calls, 1, "an item of another row does not change the tooltip")
				Leave(row)
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: closing the window hides the tooltip", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				Hover(RowFor(window, ITEM_A))
				AssertEq(tip.shown, true, "shown while open")
				window._scripts.OnHide(window)
				AssertEq(tip.shown, false, "closing the window hides it")
			end)
		end)
	end)

	Test("item finder tooltip: the character lines and the header show no tooltip, and the rows keep their click", function()
		WithOwned(function()
			WithTooltip(function(tip)
				local window = OpenFinder()
				local row = RowFor(window, ITEM_A)
				AssertEq(type(row._scripts.OnClick), "function", "the row keeps its click")
				AssertEq(Finder.TourParts().line, nil, "no row is open before the click")
				row._scripts.OnClick(row)
				local line, header = Finder.TourParts().line, Finder.TourParts().header
				AssertTrue(line ~= nil, "the click opens the row and its character lines show")
				AssertEq(line._scripts.OnEnter, nil, "a character line has no tooltip of its own")
				AssertEq(header._scripts.OnEnter, nil, "the header has no tooltip")
				Leave(row)
				window._scripts.OnHide(window)
			end)
		end)
	end)

	Test("item finder tooltip: the scroll hides the tooltip, through the list's scroll notice", function()
		local src = io.open("Agio/UI/ItemFinder.lua", "rb")
		local text = src:read("*a")
		src:close()
		AssertTrue(text:find("onScroll = HideRowTip", 1, true) ~= nil, "the list hides the row tooltip when it scrolls")
		AssertTrue(text:find("HideRowTip()\n\t\tbox:ClearFocus()", 1, true) ~= nil, "the window hides it on close")
		AssertTrue(text:find("Agio.Kit.ShowItemTooltip(row, { itemID = e.id })", 1, true) ~= nil,
			"a row shows its item through the shared helper and no tooltip of its own")
	end)
end
