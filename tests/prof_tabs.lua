-- Offline tests of the Professions sections: Recetas (RecipesTable + QueueAside: table, queue inputs/Max/+/−, pinned
-- EN COLA column, aside totals, Craft Next toast, Materials switch, Clear confirmation), Materiales (queue tree
-- aggregation, source chips, total, single-reagent AH search), Lista de materiales (floating matlist: rows, checked
-- persistence in profMatChecked, stays open with the profession closed, live queue update) and Alts (core character
-- registry professions, skill/bar, cooldown, follow checkbox, aside KPI/detail).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	local CP = Agio.MODULES.CraftProfit
	local CQ = Agio.CraftQueue
	local Model = Agio.MODULES.AdvisorModel
	assert(Advisor and CP and CQ and Model, "prof_tabs: the advisor modules must be loaded first")
	assert(Agio.UI.RecipesTable and Agio.UI.QueueAside and Agio.UI.MaterialsTab and Agio.UI.MaterialList and Agio.UI.AltsTab,
		"prof_tabs: RecipesTable, QueueAside, MaterialsTab, MaterialList and AltsTab must be loaded")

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
					-- The client measures what it draws: colour codes take no room.
					return function(self)
						local shown = tostring(self._text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
						return math.ceil(6 * #shown)
					end
				end
				-- The client raises an error when a size is not a number, and the whole window is then left empty.
				if k == "SetSize" then
					return function(self, w2, h2)
						assert(type(w2) == "number" and type(h2) == "number", "SetSize needs two numbers")
						self._w, self._h = w2, h2
					end
				end
				if k == "SetWidth" then
					return function(self, w2)
						assert(type(w2) == "number", "SetWidth needs a number")
						self._w = w2
					end
				end
				if k == "SetHeight" then
					return function(self, h2)
						assert(type(h2) == "number", "SetHeight needs a number")
						self._h = h2
					end
				end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function(self) return self._alpha or 1 end end
				if k == "SetAlpha" then return function(self, a) self._alpha = a end end
				if k == "IsShown" then return function(self) return self._shown end end
				if k == "IsVisible" then
					return function(self)
						local p = self
						while p do
							if p._shown == false then
								return false
							end
							p = p._parent
						end
						return true
					end
				end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetPoint" then
					return function(self, point, rel, relPoint, x, y)
						self._points = self._points or {}
						self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
					end
				end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				-- A hook runs after the frame's own script and after the hooks added before it, as the client does.
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HasFocus" then return function(self) return self._focused == true end end
				if k == "SetFocus" then
					return function(self)
						self._focused = true
						if self._scripts.OnEditFocusGained then
							self._scripts.OnEditFocusGained(self)
						end
					end
				end
				if k == "ClearFocus" then
					return function(self)
						self._focused = false
						if self._scripts.OnEditFocusLost then
							self._scripts.OnEditFocusLost(self)
						end
					end
				end
				if k == "SetEnabled" then
					return function(self, v)
						self._enabled = (v and true) or false
						self._disabled = not self._enabled
					end
				end
				if k == "IsEnabled" then return function(self) return self._enabled ~= false end end
				if k == "RegisterForClicks" or k == "RegisterForDrag" or k == "SetClipsChildren" or k == "EnableMouseWheel" then
					return function() end
				end
				return function() end
			end,
		})
	end

	local function Walk(root, visit)
		for _, child in ipairs(root._children or {}) do
			visit(child)
			Walk(child, visit)
		end
	end

	local function Find(root, pred)
		local found = nil
		Walk(root, function(w)
			if not found and pred(w) then
				found = w
			end
		end)
		return found
	end

	local function FindButton(root, text)
		return Find(root, function(w)
			return w._kind == "Button" and w._label and w._label._text == text
		end)
	end

	local function Click(btn)
		assert(btn, "prof_tabs: button not found")
		btn._scripts.OnClick(btn)
	end

	-- The Filtros button that lists this option in its menu (read as the player sees it: MenuItems is the menu's content).
	-- The Materiales Origen group has NPC; the Sin conocer Origen group does not.
	local function FiltersWith(root, label)
		return Find(root, function(w)
			if not rawget(w, "MenuItems") then
				return false
			end
			for _, item in ipairs(w:MenuItems()) do
				if item.label == label then
					return true
				end
			end
			return false
		end)
	end

	-- The state of an option in a Filtros menu, and the choice of it (the menu is closed after it).
	local function MenuOn(btn, label)
		for _, item in ipairs(btn:MenuItems()) do
			if item.label == label then
				return item.active == true
			end
		end
		return false
	end
	local function MenuChoose(btn, label)
		for _, item in ipairs(btn:MenuItems()) do
			if item.label == label then
				item.onClick()
				Agio.Theme.Menu.Hide()
				return
			end
		end
		error("prof_tabs: no filter option reads " .. tostring(label))
	end

	local function Shown(w, root)
		local p = w
		while p do
			if p._shown == false then
				return false
			end
			if p == root then
				return true
			end
			p = p._parent
		end
		return root == nil
	end

	local T = function(key, ...)
		return Agio.Strings.T("prof", key, ...)
	end

	-- The text the window shows in the language set (the composed footers and subtitles are built in the window, not from keys).
	local TREES = {
		[1001] = {
			name = "Elixir de Salud", outputItemID = 2001, outputQty = 1, craftCost = 100, outputValue = 300,
			profit = 185, complete = true,
			reagents = {
				{ name = "Loto", itemID = 3001, qty = 1, unitCost = 50, totalCost = 50, bestSource = "ah" },
				{ name = "Agua", itemID = 3002, qty = 1, unitCost = 35, totalCost = 35, bestSource = "vendor" },
				{ name = "Hierba", itemID = 3003, qty = 2, unitCost = 10, totalCost = 20, bestSource = "craft", children = {
					{ name = "Sub-hierba", itemID = 3004, qty = 1, unitCost = 10, totalCost = 10, bestSource = "ah" },
				} },
			},
		},
		[1002] = {
			name = "Frasco de Poder", outputItemID = 2002, outputQty = 1, craftCost = 0, outputValue = 0,
			profit = 0, complete = false, reagents = {},
		},
	}

	local function WithTabs(fn)
		local saved = {
			createFrame = _G.CreateFrame,
			tradeSkill = _G.C_TradeSkillUI,
			timer = _G.C_Timer,
			time = _G.time,
			item = _G.C_Item,
			getIcon = _G.GetItemIcon,
			getPrice = Agio.PriceEngine.GetPrice,
			getDemand = Agio.PriceEngine.GetDemand,
			reqIndex = CP.RequestOutputIndex,
			buildTree = CP.BuildCraftTree,
			notify = Agio.Kit.Notify,
			emit = Agio.Events.Emit,
			confirm = Agio.Theme.Dialog and Agio.Theme.Dialog.Confirm,
		}
		local db = Agio.db
		local savedQueue, savedChecked, savedChars = db.profQueue, db.profMatChecked, db.accountCharacters
		local savedKey = Agio.Characters.GetCurrentKey
		db.profQueue, db.profMatChecked = {}, {}
		Agio.Characters.GetCurrentKey = function() return "Tester@normal" end
		_G.CreateFrame = function(kind, name, parent) return NewWidget(kind, name, parent) end
		_G.C_TradeSkillUI = {
			GetAllRecipeIDs = function() return { 1001, 1002 } end,
			GetRecipeInfo = function(id) return { learned = TREES[id] ~= nil } end,
			GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end,
			CraftRecipe = function() end,
		}
		_G.C_Timer = nil
		_G.time = function() return 10000 end
		_G.C_Item = { GetItemInfo = function() return nil end }
		_G.GetItemIcon = nil
		Agio.PriceEngine.GetPrice = function() return { lowest = 300, typical = 300, market = 300 } end
		Agio.PriceEngine.GetDemand = function() return 2 end
		CP.RequestOutputIndex = function(_, cb)
			if cb then cb() end
			return false
		end
		CP.BuildCraftTree = function(id) return TREES[id] end
		local notifies = {}
		Agio.Kit.Notify = function(text, kind)
			notifies[#notifies + 1] = { text = text, kind = kind }
		end
		local emitted = {}
		local realEmit = saved.emit
		Agio.Events.Emit = function(name, payload)
			if name == "PROFESSION_REAGENTS_SEARCH" or name == CQ.CHANGED_EVENT then
				emitted[#emitted + 1] = { name = name, payload = payload }
			end
			if name ~= "PROFESSION_REAGENTS_SEARCH" and realEmit then
				realEmit(name, payload)
			end
		end
		Advisor.ResetForTests()
		local ok, err = pcall(fn, notifies, emitted)
		Agio.UI.MaterialList.Close()
		Advisor.Close()
		Advisor.ShowSection("recipes")
		_G.CreateFrame = saved.createFrame
		_G.C_TradeSkillUI = saved.tradeSkill
		_G.C_Timer = saved.timer
		_G.time = saved.time
		_G.C_Item = saved.item
		_G.GetItemIcon = saved.getIcon
		Agio.PriceEngine.GetPrice = saved.getPrice
		Agio.PriceEngine.GetDemand = saved.getDemand
		CP.RequestOutputIndex = saved.reqIndex
		CP.BuildCraftTree = saved.buildTree
		Agio.Kit.Notify = saved.notify
		Agio.Events.Emit = saved.emit
		if Agio.Theme.Dialog then
			Agio.Theme.Dialog.Confirm = saved.confirm
		end
		Agio.Characters.GetCurrentKey = savedKey
		db.profQueue, db.profMatChecked, db.accountCharacters = savedQueue, savedChecked, savedChars
		if not ok then
			error(err, 0)
		end
	end

	Test("MaxCrafts: the maximum crafts with the bags, crafting sub-recipes when the sub-item is missing", function()
		local Model = Agio.MODULES.AdvisorModel
		local tree = { reagents = {
			{ itemID = 3001, qty = 2 },
			{ itemID = 3003, qty = 1, children = { { itemID = 3004, qty = 1 } }, childOutputQty = 2 },
		} }
		local function max(counts)
			return Model.MaxCrafts(1001, { tree = tree, bagCount = function(id) return counts[id] or 0 end })
		end
		AssertEq(max({ [3001] = 4, [3004] = 1 }), 2, "two crafts: one sub-craft yields the two sub-items needed")
		AssertEq(max({ [3001] = 10, [3004] = 2 }), 4, "four crafts from two sub-crafts of two outputs each")
		AssertEq(max({ [3001] = 10 }), 0, "no sub-item in the bags means no craft")
		AssertEq(max({ [3001] = 1, [3004] = 4 }), 0, "a missing root reagent stops the craft")
		AssertEq(max({ [3001] = 4, [3003] = 2 }), 2, "a sub-item already in the bags is used directly")
		AssertEq(Model.MaxCrafts(9999, { bagCount = function() return 99 end }), 0, "a recipe without a tree has no crafts")
	end)

	Test("Recetas (RecipesTable): Max N uses only bags and works even with a missing price (complete == false)", function()
		WithTabs(function()
			local savedGetCount = Agio.Inventory.GetCount
			local savedTree1002 = TREES[1002]
			TREES[1002] = {
				name = "Frasco de Poder", outputItemID = 2002, outputQty = 1, craftCost = 0, outputValue = 0,
				profit = 0, complete = false,
				reagents = {
					{ name = "Loto", itemID = 3001, qty = 2, unitCost = 0, totalCost = 0, bestSource = "ah" },
				},
			}
			local counts = { [3001] = 10, [3002] = 10, [3004] = 6 }
			Agio.Inventory.GetCount = function(key)
				local id = tonumber(tostring(key):match("(%d+)"))
				return counts[id] or 0, {}
			end
			local ok, err = pcall(function()
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				local function Rows()
					local out = {}
					Walk(root, function(w)
						if w._qAdd and w._row and w._row.recipeID and Shown(w, root) then
							out[#out + 1] = w
						end
					end)
					return out
				end
				local row1 = Rows()[1]
				AssertTrue(row1._qInput ~= nil, "the queue count is an editable number field")
				AssertTrue(row1._qMax ~= nil and row1._maxCrafts == 3, "Max knows it can queue three crafts from the bags")
				AssertEq(row1._qMax:GetText(), T("adv_max_btn", 3), "Max button label shows Max 3")
				Click(row1._qMax)
				AssertEq(CQ.GetQueue()[1].count, 3, "Max sets the queue to the three crafts the bags can pay for")
				-- Incomplete recipe (complete == false) with materials in bags still enables and queues Max N.
				local row2 = Rows()[2]
				AssertEq(row2._row.recipeID, 1002, "second row is incomplete recipe 1002")
				AssertEq(row2._maxCrafts, 5, "Max N for incomplete recipe computes 5 crafts from 10 Loto / 2")
				AssertEq(row2._qMax:GetText(), T("adv_max_btn", 5), "incomplete Max button shows Max 5")
				Click(row2._qMax)
				local q1002 = nil
				for _, e in ipairs(CQ.GetQueue()) do
					if e.recipeID == 1002 then q1002 = e.count end
				end
				AssertEq(q1002, 5, "clicking Max N on incomplete recipe queues 5 crafts")
				-- When bags have 0 materials, Max N is disabled.
				CQ.Clear()
				counts[3001] = 0
				Agio.Events.FireWoWEventForTests("BAG_UPDATE")
				Advisor.Refresh()
				AssertTrue(Rows()[2]._qMax._disabled == true, "Max is disabled when bags have no materials")
			end)
			TREES[1002] = savedTree1002
			Agio.Inventory.GetCount = savedGetCount
			if not ok then error(err, 0) end
		end)
	end)

	Test("Recetas (RecipesTable): typed number input keeps focus across Render, saves on Enter/FocusLost, restores on Escape, and never leaks across pooled rows", function()
		WithTabs(function()
			local savedGetCount = Agio.Inventory.GetCount
			local counts = { [3001] = 0, [3002] = 0, [3004] = 0 }
			Agio.Inventory.GetCount = function(key)
				local id = tonumber(tostring(key):match("(%d+)"))
				return counts[id] or 0, {}
			end
			local ok, err = pcall(function()
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				local function Rows()
					local out = {}
					Walk(root, function(w)
						if w._qAdd and w._row and w._row.recipeID and Shown(w, root) then
							out[#out + 1] = w
						end
					end)
					return out
				end
				local row = Rows()[1]
				local input = row._qInput
				AssertEq(row._maxCrafts, 0, "Max is 0 without materials")
				-- 1) Enter saves and clamps to 999.
				input:SetFocus()
				input:SetText("50")
				-- Render while focused must NOT overwrite the user's in-progress text.
				Agio.CraftQueue.Add(1002, 1)
				AssertEq(input:GetText(), "50", "Render does not overwrite input while focused")
				input._scripts.OnEnterPressed(input)
				local qMap = {}
				for _, e in ipairs(CQ.GetQueue()) do qMap[e.recipeID] = e.count end
				AssertEq(qMap[1001], 50, "Enter saves 50 to the queue")
				AssertEq(input:HasFocus(), false, "Enter clears focus")

				-- 2) Typing 0212391293 + FocusLost saves 999.
				row = Rows()[1]
				input = row._qInput
				input:SetFocus()
				input:SetText("0212391293")
				input:ClearFocus()
				qMap = {}
				for _, e in ipairs(CQ.GetQueue()) do qMap[e.recipeID] = e.count end
				AssertEq(qMap[1001], 999, "OnEditFocusLost clamps and saves 999")
				Click(Rows()[1]._qAdd)
				qMap = {}
				for _, e in ipairs(CQ.GetQueue()) do qMap[e.recipeID] = e.count end
				AssertEq(qMap[1001], 999, "the plus button at 999 stays at 999")

				-- 3) Escape restores previous text without saving.
				row = Rows()[1]
				input = row._qInput
				input:SetFocus()
				input:SetText("12")
				input._scripts.OnEscapePressed(input)
				AssertEq(input:GetText(), "999", "Escape restores the previous saved text")
				qMap = {}
				for _, e in ipairs(CQ.GetQueue()) do qMap[e.recipeID] = e.count end
				AssertEq(qMap[1001], 999, "Escape does not save the aborted draft")

				-- 4) Reusing a pooled row while focused saves to the original recipe, never the new pooled recipe.
				CQ.Clear()
				CQ.Add(1001, 4)
				row = Rows()[1]
				input = row._qInput
				input:SetFocus()
				input:SetText("8")
				-- Simulate scrolling / pool reuse binding the same widget to recipe 1002 while focused.
				input._recipeID = 1002
				input:ClearFocus()
				qMap = {}
				for _, e in ipairs(CQ.GetQueue()) do qMap[e.recipeID] = e.count end
				AssertEq(qMap[1001], 8, "focused edit saves to the original recipe 1001")
				AssertEq(qMap[1002], nil, "pooled row reuse while focused never saves to recipe 1002")
			end)
			Agio.Inventory.GetCount = savedGetCount
			if not ok then error(err, 0) end
		end)
	end)

	local function ListBox(root)
		return Find(root, function(w)
			return w._kind == "Frame" and w._children and #w._children > 0 and w._children[1]._children and w._scripts and w._scripts.OnMouseWheel
		end)
	end

	Test("Recetas: at the default window (860 x 580) the four value columns fit without a horizontal scroll", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			root:SetSize(860, 580)
			Advisor.Refresh()
			local vp = Find(root, function(w)
				return w._gridFits ~= nil
			end)
			assert(vp, "prof_tabs: the grid viewport reports its layout")
			vp._w = 535
			if vp._scripts.OnSizeChanged then
				vp._scripts.OnSizeChanged(vp)
			end
			Advisor.Refresh()
			AssertEq(vp._gridFits, true, "COSTO, VENTA, GANANCIA and % MERC fit at the default width (no scroll)")
		end)
	end)

	-- The rows of the list at the default width: their top edge (from the TOPLEFT offset) and their height.
	local function VisibleRows(root)
		local out = {}
		Walk(root, function(w)
			if w._qPin ~= nil and w._row and Shown(w, root) then
				local top = nil
				for _, pt in ipairs(w._points or {}) do
					if pt[1] == "TOPLEFT" then top = -(pt[5] or 0) end
				end
				out[#out + 1] = { row = w, top = top or 0, h = w:GetHeight() or 0 }
			end
		end)
		table.sort(out, function(a, b) return a.top < b.top end)
		return out
	end

	Test("Recetas: at the default width no row overlaps the next and every name fits its row height", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			local vp = Find(root, function(w) return w._gridFits ~= nil end)
			assert(vp, "prof_tabs: the grid viewport reports its layout")
			vp._w = 535
			if vp._scripts.OnSizeChanged then
				vp._scripts.OnSizeChanged(vp)
			end
			Advisor.Refresh()
			local rows = VisibleRows(root)
			AssertTrue(#rows > 0, "rows are shown")
			for i = 1, #rows - 1 do
				local a, b = rows[i], rows[i + 1]
				AssertTrue(b.top >= a.top + a.h - 0.5, "row " .. i .. " does not run into row " .. (i + 1))
			end
			for _, r in ipairs(rows) do
				local nameFs = r.row._name
				local right = nil
				for _, pt in ipairs(nameFs._points or {}) do
					if pt[1] == "RIGHT" then right = pt[4] end
				end
				local room = math.max(1, (right or 0) - 50) -- the name runs from 50 px (icon and gap) to its RIGHT offset
				local need = math.max(1, math.ceil((Agio.Theme.MeasureText(nameFs, 0) or 0) / (room * 0.92)))
				AssertTrue(r.h >= 12 + 14 * need - 0.5 or need == 1,
					"the name of a row fits its row height (" .. tostring(nameFs._text) .. ")")
			end
		end)
	end)

	Test("Recetas: at the default width no column header label is cut (its cell is at least as wide as its text)", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			local vp = Find(root, function(w) return w._gridFits ~= nil end)
			assert(vp, "prof_tabs: the grid viewport reports its layout")
			vp._w = 535
			if vp._scripts.OnSizeChanged then
				vp._scripts.OnSizeChanged(vp)
			end
			Advisor.Refresh()
			for _, key in ipairs({ "adv_col_cost", "adv_col_sale", "adv_col_profit", "adv_col_mkt" }) do
				local label = T(key)
				local head = Find(root, function(w)
					return w._kind == "FontString" and w._text == label and Shown(w, root)
				end)
				AssertTrue(head ~= nil, label .. " header is shown")
				AssertTrue(head:GetWidth() + 0.5 >= (Agio.Theme.MeasureText(head, 0) or 0),
					label .. " header is not cut")
			end
		end)
	end)

	Test("Recetas: at viewport 525 with realistic widths every column fits in rows and header with matching x", function()
		WithTabs(function()
			local savedTree = TREES[1001]
			local savedMeasure = Agio.Theme.MeasureText
			local headerMkt = T("adv_col_mkt")
			local realistic = {
				[Agio.Money.FormatCompact(100)] = 51,
				[Agio.Money.FormatCompact(300)] = 58,
				["|cff0CD29D+|r" .. Agio.Money.FormatCompact(185)] = 68,
				[headerMkt] = 45,
			}
			Agio.Theme.MeasureText = function(fs, minW)
				local text = fs and (fs._text or (fs.GetText and fs:GetText())) or ""
				local w = realistic[text]
				if w then
					return math.max(minW or 0, w)
				end
				return savedMeasure(fs, minW)
			end
			local ok, err = pcall(function()
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				local vp = Find(root, function(w) return w._gridFits ~= nil end)
				assert(vp, "prof_tabs: the grid viewport reports its layout")
				vp._w = 525
				if vp._scripts.OnSizeChanged then
					vp._scripts.OnSizeChanged(vp)
				end
				Advisor.Refresh()
				AssertEq(vp._gridFits, true, "all four value columns fit inside viewport 525")

				local row = Find(root, function(w)
					return w._qPin ~= nil and w._row and Shown(w, root)
				end)
				assert(row, "prof_tabs: visible recipe row not found")
				local pinW = row._qPin:GetWidth()

				-- Helper to read a horizontal anchor offset on a frame.
				local function PointOffset(f, ptName)
					for _, pt in ipairs(f._points or {}) do
						if pt[1] == ptName then return pt[4] or 0, pt[2], pt[3] end
					end
					return nil
				end

				-- Row value view bounds relative to head (viewport starts at head.LEFT + 1, ends at head.RIGHT - 8).
				local vpW = 525
				local headW = vpW + 1 + 8
				local rowViewLeft = PointOffset(row._view, "TOPLEFT")
				local rowViewRightOff = PointOffset(row._view, "BOTTOMRIGHT")
				local rowViewW = vpW - rowViewLeft + rowViewRightOff
				local rowViewLeftInHead = 1 + rowViewLeft
				local rowViewRightInHead = 1 + vpW + rowViewRightOff

				-- Header value view bounds relative to head.
				local colCostHdr = Find(root, function(w) return w._kind == "FontString" and w._text == T("adv_col_cost") and Shown(w, root) end)
				assert(colCostHdr, "prof_tabs: cost header not found")
				local headStrip = colCostHdr._parent
				local headView = headStrip._parent
				local headViewLeft = PointOffset(headView, "TOPLEFT")
				local headViewRightOff = PointOffset(headView, "BOTTOMRIGHT")
				local headViewW = headW - headViewLeft + headViewRightOff
				local headViewRightInHead = headW + headViewRightOff

				AssertEq(headViewLeft, rowViewLeftInHead, "header view left matches row view left")
				AssertEq(headViewRightInHead, rowViewRightInHead, "header view right matches row view right")

				-- Resolve header label x relative to headStrip (supports both LEFT-anchored and RIGHT-anchored layouts).
				local function ResolveHeaderX(fs)
					local leftOff = PointOffset(fs, "LEFT")
					if leftOff ~= nil then
						return leftOff
					end
					local rightOff, rel, relPt = PointOffset(fs, "RIGHT")
					local anchorRight
					if rel == headStrip then
						anchorRight = relPt == "RIGHT" and headViewW or 0
					elseif rel then
						anchorRight = ResolveHeaderX(rel) + (relPt == "RIGHT" and (rel:GetWidth() or 0) or 0)
					else
						anchorRight = 0
					end
					return anchorRight + (rightOff or 0) - (fs:GetWidth() or 0)
				end

				local cols = {
					{ key = "cost", fs = row._cost, label = T("adv_col_cost") },
					{ key = "sale", fs = row._sale, label = T("adv_col_sale") },
					{ key = "profit", fs = row._profit, label = T("adv_col_profit") },
					{ key = "mkt", fs = row._mkt, label = headerMkt },
				}
				for _, c in ipairs(cols) do
					local hfs = Find(headStrip, function(w) return w._kind == "FontString" and w._text == c.label and Shown(w, root) end)
					assert(hfs, "prof_tabs: header not found for " .. c.key)
					local rLeft = PointOffset(c.fs, "LEFT")
					local rRight = rLeft + (c.fs:GetWidth() or 0)
					local hLeft = ResolveHeaderX(hfs)
					local hRight = hLeft + (hfs:GetWidth() or 0)
					AssertTrue(rRight <= rowViewW + 0.01, c.key .. " row right edge fits inside row view (" .. rRight .. " <= " .. rowViewW .. ")")
					AssertTrue(hRight <= headViewW + 0.01, c.key .. " header right edge fits inside header view (" .. hRight .. " <= " .. headViewW .. ")")
					AssertEq(hLeft, rLeft, c.key .. " header left x equals row left x")
					AssertEq(hRight, rRight, c.key .. " header right x equals row right x")
				end
				AssertTrue(pinW > 0, "queue pin width is positive")
				local hbar = Find(vp._parent, function(w)
					return rawget(w, "GetMaxOffset") ~= nil and w:GetHeight() == Agio.UI.GridHScroll.BAR_H
				end)
				assert(hbar, "prof_tabs: horizontal scroll bar not found")
				AssertEq(hbar:IsShown(), false, "horizontal scroll bar stays hidden when columns fit")
			end)
			Agio.Theme.MeasureText = savedMeasure
			TREES[1001] = savedTree
			if not ok then error(err, 0) end
		end)
	end)

	Test("Recetas: the Max button fits Max 9 and is 18 px high", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			local row = Find(root, function(w)
				return w._qPin ~= nil and w._row and Shown(w, root)
			end)
			assert(row, "prof_tabs: visible recipe row not found")
			-- The button is as wide as the widest Max of the shown rows (at least "Max 9"); a count of 999 grows it.
			for _, text in ipairs({ "Max 9" }) do
				row._qMax:SetText(text)
				local textW = Agio.Theme.MeasureText(row._qMax._label, 0) or 0
				AssertTrue(textW > 0 and textW <= row._qMax:GetWidth() - 6, text .. " fits the Max button with its side padding")
				AssertTrue(row._qMax:GetWidth() < row._qPin:GetWidth(), text .. " leaves room for the plus, the input and the minus")
				AssertEq(row._qMax:GetHeight(), 18, "the Max button is 18 px high")
			end
		end)
	end)

	Test("Recetas (RecipesTable + QueueAside): pinned EN COLA column stays visible and inside bounds at 700 x 420", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			root:SetSize(700, 420)
			-- Simulate the narrow list viewport width inside a 700 x 420 window (700 minus 248 aside & gutters).
			local box = Find(root, function(w)
				return w._kind == "Frame" and w._children and #w._children > 0 and w._children[1]._children and w._scripts and w._scripts.OnMouseWheel
			end)
			assert(box, "prof_tabs: list box not found")
			local vp = box._children[1]
			vp._w = 420
			if vp._scripts.OnSizeChanged then
				vp._scripts.OnSizeChanged(vp)
			end
			local row = Find(root, function(w)
				return w._qPin ~= nil and w._row and Shown(w, root)
			end)
			assert(row, "prof_tabs: visible recipe row not found")
			local PIN_W = row._qPin:GetWidth()
			local colQueue = Find(root, function(w)
				return w._kind == "FontString" and w._text == T("queue_col_queue")
			end)
			AssertTrue(colQueue ~= nil and Shown(colQueue, root), "EN COLA header stays visible at 700 x 420")
			AssertEq(colQueue:GetWidth(), PIN_W, "EN COLA header keeps the queue cell width")
			AssertTrue(Shown(row._qPin, root), "pinned EN COLA row controls stay visible at 700 x 420")
			AssertTrue(PIN_W > row._qMax:GetWidth(), "the queue cell is wider than its Max button")
			AssertTrue(Shown(row._qMax, root) and Shown(row._qAdd, root) and Shown(row._qInput, root) and Shown(row._qSub, root),
				"all four EN COLA controls stay visible")
			local rightPoint = nil
			for _, pt in ipairs(row._view._points or {}) do
				if pt[1] == "BOTTOMRIGHT" then rightPoint = pt end
			end
			AssertTrue(rightPoint ~= nil and rightPoint[4] == -(8 + PIN_W),
				"horizontally scrolled cell viewport stops before the pinned EN COLA column")
		end)
	end)

	Test("Recetas (RecipesTable + QueueAside): table sorted by gain, +/- queue, aside totals, status and Clear confirmation", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			local rows = {}
			Walk(root, function(w)
				if w._qAdd and w._row and w._row.recipeID and Shown(w, root) then
					rows[#rows + 1] = w
				end
			end)
			AssertEq(#rows, 2, "the two recipes of the open profession are listed")
			AssertEq(rows[1]._row.recipeID, 1001, "the profitable recipe is first (sort by gain)")
			AssertEq(rows[2]._row.recipeID, 1002, "the incomplete recipe goes last")
			Click(rows[1]._qAdd)
			AssertEq(#CQ.GetQueue(), 1, "a click on + adds the recipe")
			AssertEq(CQ.GetQueue()[1].count, 1, "one craft in the queue")
			Click(rows[1]._qAdd)
			AssertEq(CQ.GetQueue()[1].count, 2, "a second click adds one more")
			AssertEq(root.headerSub:GetText(), " · " .. T("adv_count", 2), "Recetas shows its count after the profession picker")
			AssertEq(root.statusText:GetText(), T("adv_count", 2) .. " · " .. T("queue_units_count", 2), "the Recetas footer counts visible recipes and the queue")
			AssertTrue(Find(root.asideBody, function(w)
				return w._kind == "FontString" and Shown(w, root) and w._text == Agio.Money.FormatCompact(200)
			end) ~= nil, "the aside shows the total queue cost")
			local remove = Find(root, function(w)
				return w._qSub and w._row and w._row.recipeID == 1001 and Shown(w, root)
			end)
			Click(remove._qSub)
			AssertEq(CQ.GetQueue()[1].count, 1, "- takes one off")
			-- Vaciar cola asks for confirmation and clears the queue when confirmed.
			local confirmTitle = nil
			Agio.Theme.Dialog.Confirm = function(title, body, onConfirm)
				confirmTitle = title
				onConfirm()
			end
			Click(FindButton(root, T("queue_btn_clear")))
			AssertEq(confirmTitle, T("queue_clear_title"), "Vaciar cola asks for confirmation")
			AssertEq(#CQ.GetQueue(), 0, "confirmed: the queue is empty")
			AssertTrue(Find(root.asideBody, function(w)
				return w._kind == "FontString" and Shown(w, root) and w._text == T("queue_empty_hint")
			end) ~= nil, "the aside shows the empty queue hint after clearing")
		end)
	end)

	Test("Recetas and the queue: the hover tooltip shows the item of the row or line it holds, with the Max of its recipe, and an enchant its spell", function()
		WithTabs(function()
			local shown = {}
			local savedCraftable, savedHide = Agio.Kit.ShowCraftableItemTooltip, Agio.Kit.HideItemTooltip
			Agio.Kit.ShowCraftableItemTooltip = function(owner, item, craftable)
				shown[#shown + 1] = { owner = owner, item = item, craftable = craftable }
				return true
			end
			Agio.Kit.HideItemTooltip = function() end
			local ok, err = pcall(function()
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				local rows = {}
				Walk(root, function(w)
					if w._qAdd and w._row and w._row.recipeID and Shown(w, root) then
						rows[#rows + 1] = w
					end
				end)
				AssertEq(#rows, 2, "the two recipes of the open profession are listed")
				-- The recipe rows: the crafted item of each row, with the Max its render cached.
				rows[1]._scripts.OnEnter(rows[1])
				AssertEq(shown[#shown].item.itemID, 2001, "the row of 1001 shows its crafted item")
				AssertEq(shown[#shown].craftable, rows[1]._maxCrafts, "the tooltip says the Max the row shows")
				rows[2]._scripts.OnEnter(rows[2])
				AssertEq(shown[#shown].item.itemID, 2002, "the next row shows its own crafted item")
				-- A recipe with no crafted item (an enchant) shows its own spell.
				rows[2]._itemID = nil
				rows[2]._scripts.OnEnter(rows[2])
				AssertEq(shown[#shown].item.link, "spell:1002", "no crafted item: the recipe's spell")
				-- The queue lines: the item of the line, and the same frame shows the item of the line it holds after a change.
				rows[2]._itemID = 2002
				Click(rows[1]._qAdd)
				Click(rows[2]._qAdd)
				local function FirstLine()
					local out = nil
					Walk(root.asideBody, function(w)
						if not out and w._agioIconMask ~= nil and Shown(w, root) then
							out = w._parent
						end
					end)
					return out
				end
				local line = FirstLine()
				AssertTrue(line ~= nil, "the queue lines exist")
				line._scripts.OnEnter(line)
				AssertEq(shown[#shown].item.itemID, 2001, "the first queue line shows the crafted item of 1001")
				AssertEq(type(shown[#shown].craftable), "number", "the queue line tooltip says how many can be crafted from the bags")
				local remove = Find(root, function(w)
					return w._qSub and w._row and w._row.recipeID == 1001 and Shown(w, root)
				end)
				Click(remove._qSub)
				AssertEq(#CQ.GetQueue(), 1, "the queue keeps only 1002 after the minus of 1001")
				line = FirstLine()
				line._scripts.OnEnter(line)
				AssertEq(shown[#shown].item.itemID, 2002, "the reused queue line now shows the item of the line it holds: 1002")
			end)
			Agio.Kit.ShowCraftableItemTooltip, Agio.Kit.HideItemTooltip = savedCraftable, savedHide
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Craft queue (QueueAside): Craft Next sends one craft from its hardware click, the result takes it off, and the material list opens the Materials section", function()
		WithTabs(function(notifies)
			CQ.ResetPendingForTests()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			CQ.Add(1001, 1)
			local crafted = {}
			-- The recipe name comes from ExtractSchematic when the client gives it; HubNames.RecipeName resolves it.
			local savedExtract = CP.ExtractSchematic
			CP.ExtractSchematic = function() return { name = "Elixir de Salud" } end
			_G.C_TradeSkillUI.CraftRecipe = function(id, count)
				crafted[#crafted + 1] = { id = id, count = count }
			end
			local btn = FindButton(root, T("adv_craft_next"))
			Click(btn)
			CP.ExtractSchematic = savedExtract
			AssertEq(#crafted, 1, "Craft Next calls CraftRecipe from the click")
			AssertEq(crafted[1].id, 1001, "the head recipe")
			AssertEq(crafted[1].count, 1, "one item per click")
			AssertEq(CQ.GetQueue()[1].count, 1, "the recipe stays queued until the client confirms the craft")
			local found = false
			for _, n in ipairs(notifies) do
				if n.text == T("queue_craft_sent_done", "Elixir de Salud") then
					found = true
				end
			end
			AssertTrue(found, "the toast says the craft was sent and names the recipe")
			CQ.ConfirmCraft()
			AssertEq(#CQ.GetQueue(), 0, "the client's craft result takes the recipe off the queue")
			Click(FindButton(root, T("queue_btn_matlist")))
			AssertEq(root.headerTitle:GetText(), T("tab_materials"), "the material list switches to the Materials section")
			AssertEq(Advisor.GetActiveSection(), "materials", "the active section is Materials")
			AssertEq(root.statusText:GetText(), T("mat_count", 0) .. " · " .. Agio.Money.FormatCompact(0), "the Materiales footer counts its materials and their cost")
		end)
	end)

	-- A frame's rect on one axis, as the client resolves it: a size set on the frame, or two opposite points. A frame with neither
	-- has no rect on that axis, and nothing anchored to it has one either (the stand-in sets no default size).
	local function AxisKnown(f, axis)
		if axis == "x" then
			if f._w ~= nil then return true end
		elseif f._h ~= nil then
			return true
		end
		local first, second = axis == "x" and "LEFT" or "TOP", axis == "x" and "RIGHT" or "BOTTOM"
		local a, b = false, false
		for _, p in ipairs(f._points or {}) do
			if p[1]:find(first, 1, true) then a = true end
			if p[1]:find(second, 1, true) then b = true end
		end
		return a and b
	end

	Test("Materiales: every column of a material row is anchored to a frame that has a rect, so each column is drawn and no name is cut", function()
		WithTabs(function()
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local root = _G.AgioProfitAdvisor
			local rows = {}
			Walk(root, function(w)
				if w._actionSlot and w._name and w._need then
					rows[#rows + 1] = w
				end
			end)
			AssertTrue(#rows > 0, "the materials list has rows")
			for _, row in ipairs(rows) do
				AssertTrue(AxisKnown(row, "x") and AxisKnown(row, "y"), "a material row has a rect")
				for _, key in ipairs({ "_name", "_source", "_need", "_have", "_buy", "_cost", "_actionSlot" }) do
					local cell = row[key]
					AssertTrue(cell ~= nil, key .. " exists")
					for _, p in ipairs(cell._points or {}) do
						local rel = p[2]
						if type(rel) == "table" and rel ~= row then
							AssertTrue(AxisKnown(rel, "x") and AxisKnown(rel, "y"), key .. " is anchored to a frame with no rect")
						end
					end
				end
				local text = row._name._text or ""
				AssertTrue(not text:find("…", 1, true) and not text:find("...", 1, true), "the material name is whole, never cut with dots: " .. text)
			end
		end)
	end)
	Test("Materiales: a long material name is written whole in the tab, the detached list and the recipe's lines", function()
		WithTabs(function()
			local saved = TREES[1001]
			local long = "Madeja de pano de lino encantado de los antiguos tejedores del bosque de la cancion eterna"
			TREES[1001] = {
				name = "Largo", outputItemID = 2001, outputQty = 1, craftCost = 10, outputValue = 50, profit = 35, complete = true,
				reagents = { { name = long, itemID = 3001, qty = 2, unitCost = 5, totalCost = 10, bestSource = "ah" } },
			}
			local ok, err = pcall(function()
				CQ.Add(1001, 1)
				Advisor.Open()
				local root = _G.AgioProfitAdvisor
				local function Has(host, want)
					return Find(host, function(w) return w._name and w._name._text == want end) ~= nil
				end
				Advisor.ShowSection("materials")
				AssertTrue(Has(root, long), "the tab writes the whole name")
				Agio.UI.MaterialList.Open()
				AssertTrue(Has(_G.AgioMaterialListFrame, long), "the detached list writes the whole name")
				Advisor.ShowSection("recipes")
				local row = Find(root, function(w) return w._arrow and w._name and w._name._text == "Largo" end)
				if row then
					Click(row)
					AssertTrue(Has(root, long .. " x2"), "the recipe's line writes the whole name")
				else
					error("the recipe row was not found")
				end
			end)
			TREES[1001] = saved
			if not ok then error(err, 0) end
		end)
	end)

	Test("Materiales: aggregates the queue craft trees by source, totals, filters sources and searches one material in the AH", function()
		WithTabs(function(_, emitted)
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local root = _G.AgioProfitAdvisor
			AssertEq(root.headerTitle:GetText(), T("tab_materials"), "the section title is Materiales")
			AssertEq(root.headerSub:GetText(), T("mat_to_buy_sub", 3), "three purchase materials (leaves) are to buy for the queue")
			local function MatRows()
				local out = {}
				Walk(root, function(w)
					if w._actionSlot and w._name and w._need then
						out[#out + 1] = w
					end
				end)
				return out
			end
			local rows = MatRows()
			AssertEq(#rows, 4, "three leaves and one sub-recipe row are built")
			local byName = {}
			for _, r in ipairs(rows) do
				byName[r._name._text] = r
			end
			AssertTrue(byName["Loto"] ~= nil, "AH leaf Loto is listed")
			AssertTrue(byName["Agua"] ~= nil, "NPC leaf Agua is listed")
			AssertTrue(byName["Sub-hierba"] ~= nil, "sub-recipe leaf Sub-hierba is listed")
			AssertTrue(byName["Hierba"] ~= nil, "sub-recipe Hierba is listed as Craft")
			AssertTrue(byName["Loto"]._source._text:find(T("src_ah"), 1, true) ~= nil, "Loto has the AH source tag")
			AssertTrue(byName["Agua"]._source._text:find(T("src_npc"), 1, true) ~= nil, "Agua has the NPC source tag")
			AssertTrue(byName["Hierba"]._source._text:find(T("src_craft"), 1, true) ~= nil, "Hierba has the Craft source tag")
			AssertEq(byName["Loto"]._need._text, "1", "Loto needs 1")
			AssertEq(byName["Sub-hierba"]._need._text, "2", "the sub-recipe leaf is multiplied by its parent quantity")
			AssertTrue(Find(root, function(w)
				return w._text == T("mat_total_buy", Agio.Money.FormatCompact(105))
			end) ~= nil, "the total purchase money is shown")
			-- The Origen filter: turn NPC off, Agua is filtered out; turn it on again.
			local sources = FiltersWith(root, T("src_npc"))
			AssertTrue(sources ~= nil, "the Materiales Filtros button lists the NPC source")
			AssertEq(MenuOn(sources, T("src_npc")), true, "every source is on at first")
			AssertEq(sources._badge:IsShown(), false, "no badge while every source is on")
			MenuChoose(sources, T("src_npc"))
			AssertEq(sources._badgeText:GetText(), "1", "one source off counts one in the badge")
			local shownAfter = 0
			for _, r in ipairs(MatRows()) do
				if Shown(r, root) then
					shownAfter = shownAfter + 1
				end
			end
			AssertEq(shownAfter, 3, "turning NPC off hides the NPC row")
			MenuChoose(sources, T("src_npc"))
			AssertEq(sources._badge:IsShown(), false, "every source on again: no badge")
			shownAfter = 0
			for _, r in ipairs(MatRows()) do
				if Shown(r, root) then
					shownAfter = shownAfter + 1
				end
			end
			AssertEq(shownAfter, 4, "turning NPC on lists all rows again")
			-- Buscar on an AH row sends a single-reagent payload through PROFESSION_REAGENTS_SEARCH.
			local searchBtn = Find(byName["Loto"], function(w)
				return w._kind == "Button" and w._label and w._label._text == T("mat_search")
			end)
			AssertTrue(searchBtn ~= nil, "an AH row has the Buscar button")
			Click(searchBtn)
			local payload = nil
			for _, e in ipairs(emitted) do
				if e.name == "PROFESSION_REAGENTS_SEARCH" then
					payload = e.payload
				end
			end
			AssertTrue(payload ~= nil, "the search is emitted on PROFESSION_REAGENTS_SEARCH")
			AssertEq(payload.recipeID, 0, "single-material payload")
			AssertEq(#payload.reagents, 1, "one reagent")
			AssertEq(payload.reagents[1].itemID, 3001, "the clicked material id")
			AssertEq(payload.reagents[1].itemKey, "i:3001", "canonical item key")
			-- Despegar opens the floating Lista de materiales.
			Click(FindButton(root, T("mat_detach")))
			AssertTrue(Agio.UI.MaterialList.IsShown(), "Despegar opens the floating list")
		end)
	end)

	local function MaterialListRefresh()
		Agio.UI.MaterialList.Refresh()
	end

	Test("Lista de materiales: floating window, rows, checked persistence, search icon, live updates and stays open when the profession closes", function()
		WithTabs(function(_, emitted)
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local frame = Agio.UI.MaterialList.Open()
			AssertTrue(frame ~= nil and Agio.UI.MaterialList.IsShown(), "the floating list opens")
			local root = frame
			AssertEq(root.titleText:GetText(), T("materials_title"), "the title is Materiales")
			local rows = {}
			Walk(root, function(w)
				if w._rowKey ~= nil and w._strike then
					rows[#rows + 1] = w
				end
			end)
			AssertEq(#rows, 4, "the list shows every material row")
			AssertEq(root.statusText:GetText(), Agio.Money.FormatCompact(105), "the footer shows the money left to buy")
			AssertTrue(root:GetHeight() < 250, "the window is as tall as its rows")
			local loto = nil
			for _, r in ipairs(rows) do
				if r._rowKey == "3001|AH" then
					loto = r
				end
			end
			AssertTrue(loto ~= nil, "the Loto AH row exists")
			loto._scripts.OnClick(loto, "RightButton")
			AssertEq(Agio.db.profMatChecked["Tester@normal"]["3001|AH"], true, "the checked row is saved in profMatChecked[character]")
			local checkAfter = Find(root, function(w)
				return w._rowKey == "3001|AH"
			end)
			AssertTrue(checkAfter._strike._shown == true, "a bought row is struck through")
			AssertEq(root._foldButton, nil, "the list has no fold button")
			-- The general search asks for everything left to buy, without what is marked as bought.
			local gate = Agio.AH.Gate
			local savedOpen = gate.IsAHOpen
			gate.IsAHOpen = function() return false end
			local before = #emitted
			AssertEq(Agio.UI.MaterialList.SearchAll(), false, "refused while the Auction House is closed")
			AssertEq(#emitted, before, "nothing is sent")
			gate.IsAHOpen = function() return true end
			loto._scripts.OnClick(loto, "RightButton")
			Click(root.searchAllButton)
			gate.IsAHOpen = savedOpen
			local all = emitted[#emitted].payload
			AssertEq(emitted[#emitted].name, "PROFESSION_REAGENTS_SEARCH", "the search goes to the Auction House")
			local expected = 0
			for _, row in ipairs(Agio.UI.MaterialList.GetRows()) do
				if row.source == "AH" and row.buy > 0 then
					expected = expected + 1
				end
			end
			AssertEq(#all.reagents, expected, "every material left to buy at the Auction House")
			AssertTrue(all.reagents[1].qty > 0, "with the units left to buy")
			loto._scripts.OnClick(loto, "RightButton")
			-- A purchase goes off the list at once.
			local savedBought = Agio.db.profBought
			Agio.db.profBought = nil
			Agio.CraftQueue.OnAuctionBought({ itemKey = "i:3001", qty = 500 })
			AssertTrue(checkAfter._find._shown == false or checkAfter._rowKey ~= "3001|AH", "nothing is left to search for it")
			Agio.db.profBought = savedBought
			MaterialListRefresh()
			Click(checkAfter._find)
			local payload = nil
			for _, e in ipairs(emitted) do
				if e.name == "PROFESSION_REAGENTS_SEARCH" then
					payload = e.payload
				end
			end
			AssertTrue(payload ~= nil and payload.reagents[1].itemID == 3001, "the search icon searches the AH item")
			Advisor.Close()
			AssertTrue(Agio.UI.MaterialList.IsShown(), "the floating list stays open when the profession window closes")
			CQ.Clear()
			AssertEq(root.statusText:GetText(), Agio.Money.FormatCompact(0), "the list follows the queue live")
			AssertTrue(root.empty._shown == true and root.empty._text == T("matlist_empty"), "an empty queue shows the empty text")
		end)
	end)

	Test("Materiales #177: subtracts bags, shares stock in queue order, reduces craft children, uses buy for cost/search", function()
		local function RowByKey(data, key)
			for _, r in ipairs(data.rows or {}) do
				if r.key == key then
					return r
				end
			end
			return nil
		end
		-- Partial cover, full cover, nil bag count (treated as 0)
		local r1 = {
			tree = {
				reagents = {
					{ itemID = 4001, name = "Herb", qty = 5, unitCost = 10, bestSource = "ah" },
					{ itemID = 4002, name = "Vial", qty = 3, unitCost = 20, bestSource = "vendor" },
					{ itemID = 4003, name = "Crystal", qty = 2, unitCost = 50, bestSource = "ah" },
				},
			},
		}
		local bags1 = { [4001] = 2, [4002] = 9, [4003] = nil }
		local d1 = Model.GetQueueMaterials(
			{ { recipeID = 9001, count = 1 } },
			{ bagCount = function(id) return bags1[id] end },
			function() return r1 end
		)
		local herb = RowByKey(d1, "4001|AH")
		local vial = RowByKey(d1, "4002|NPC")
		local crystal = RowByKey(d1, "4003|AH")
		AssertEq(herb.need, 5, "partial: need 5")
		AssertEq(herb.have, 2, "partial: have 2")
		AssertEq(herb.buy, 3, "partial: buy 3")
		AssertEq(herb.cost, 30, "partial: cost uses buy only")
		AssertEq(vial.need, 3, "full: need 3")
		AssertEq(vial.have, 3, "full: have capped at need")
		AssertEq(vial.buy, 0, "full: buy 0")
		AssertEq(vial.cost, 0, "full: cost 0")
		AssertEq(crystal.need, 2, "nil bag: need 2")
		AssertEq(crystal.have, 0, "nil bag: treated as 0")
		AssertEq(crystal.buy, 2, "nil bag: buy 2")
		AssertEq(crystal.cost, 100, "nil bag: full cost")
		AssertEq(d1.totalCost, 130, "totalCost sums buy costs only")

		-- Two recipes sharing a material (shared stock in queue order)
		local rowsById = {
			[9002] = { tree = { reagents = { { itemID = 5001, name = "Cloth", qty = 5, unitCost = 10, bestSource = "ah" } } } },
			[9003] = { tree = { reagents = { { itemID = 5001, name = "Cloth", qty = 5, unitCost = 10, bestSource = "ah" } } } },
		}
		local d2 = Model.GetQueueMaterials(
			{ { recipeID = 9002, count = 1 }, { recipeID = 9003, count = 1 } },
			{ bagCount = function(id) return id == 5001 and 7 or 0 end },
			function(id) return rowsById[id] end
		)
		local cloth = RowByKey(d2, "5001|AH")
		AssertEq(cloth.need, 10, "shared recipes: need 10")
		AssertEq(cloth.have, 7, "shared recipes: have 7 (never reused)")
		AssertEq(cloth.buy, 3, "shared recipes: buy 3")
		AssertEq(cloth.cost, 30, "shared recipes: cost uses buy only")

		-- Same item with two different sources (AH and NPC): shared stock, never double counted
		local r3 = {
			tree = {
				reagents = {
					{ itemID = 6001, name = "Dust", qty = 4, unitCost = 15, bestSource = "ah" },
					{ itemID = 6001, name = "Dust", qty = 4, unitCost = 10, bestSource = "vendor" },
				},
			},
		}
		local d3 = Model.GetQueueMaterials(
			{ { recipeID = 9004, count = 1 } },
			{ bagCount = function(id) return id == 6001 and 5 or 0 end },
			function() return r3 end
		)
		local dustAH = RowByKey(d3, "6001|AH")
		local dustNPC = RowByKey(d3, "6001|NPC")
		AssertEq(dustAH.have, 4, "two sources: first takes 4")
		AssertEq(dustAH.buy, 0, "two sources: first buy 0")
		AssertEq(dustNPC.have, 1, "two sources: second gets remaining 1")
		AssertEq(dustNPC.buy, 3, "two sources: second buy 3")
		AssertEq(dustAH.have + dustNPC.have, 5, "two sources: total have equals bag stock")

		-- Intermediate craft in bags reduces its own children (need 4 bolts, 3 in bags -> only materials for 1 bolt)
		local r4 = {
			tree = {
				reagents = {
					{
						itemID = 7001,
						name = "Bolt",
						qty = 4,
						bestSource = "craft",
						children = {
							{ itemID = 7002, name = "RawCloth", qty = 2, unitCost = 5, bestSource = "ah" },
						},
					},
				},
			},
		}
		local d4 = Model.GetQueueMaterials(
			{ { recipeID = 9005, count = 1 } },
			{ bagCount = function(id) return id == 7001 and 3 or 0 end },
			function() return r4 end
		)
		local bolt = RowByKey(d4, "7001|Craft")
		local rawCloth = RowByKey(d4, "7002|AH")
		AssertEq(bolt.need, 4, "craft: need 4")
		AssertEq(bolt.have, 3, "craft: have 3")
		AssertEq(bolt.buy, 1, "craft: buy 1")
		AssertEq(rawCloth.need, 2, "craft child: only materials for 1 bolt (2 raw cloth)")
		AssertEq(rawCloth.buy, 2, "craft child: buy 2")
		AssertEq(d4.totalCost, 10, "craft child: cost is 2 * 5")

		-- Full intermediate craft in bags skips children completely
		local d4Full = Model.GetQueueMaterials(
			{ { recipeID = 9005, count = 1 } },
			{ bagCount = function(id) return id == 7001 and 4 or 0 end },
			function() return r4 end
		)
		AssertEq(RowByKey(d4Full, "7001|Craft").buy, 0, "full craft: buy 0")
		AssertEq(RowByKey(d4Full, "7002|AH"), nil, "full craft: children skipped")
		AssertEq(d4Full.totalCost, 0, "full craft: totalCost 0")
	end)

	Test("Materiales #177 UI: Complete row has no cost/search and click searches nothing; partial searches buy; bags refresh once while shown", function()
		WithTabs(function(_, emitted)
			local savedGetCount = Agio.Inventory.GetCount
			local savedGetMats = Advisor.GetQueueMaterials
			local matRenders = 0
			local queued = {}
			local savedAfter = _G.C_Timer
			local bags = { [3001] = 1, [3002] = 0, [3003] = 0, [3004] = 1 }
			Agio.Inventory.GetCount = function(itemKey)
				local id = tonumber(tostring(itemKey):match("(%d+)$"))
				return bags[id]
			end
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local root = _G.AgioProfitAdvisor
			local byName = {}
			Walk(root, function(w)
				if w._actionSlot and w._name and w._need and w._buy and w._have then
					byName[w._name._text] = w
				end
			end)
			-- Loto: need 1, have 1, buy 0 -> Complete, no cost, no Search button
			local loto = byName["Loto"]
			AssertTrue(loto ~= nil, "Loto row exists")
			AssertEq(loto._have._text, "1", "Loto shows 1 in bags")
			AssertTrue(loto._buy._text:find(T("mat_complete"), 1, true) ~= nil, "Loto shows Complete")
			AssertEq(loto._cost._text, "—", "Complete row shows em-dash cost")
			local lotoSearch = Find(loto, function(w)
				return w._kind == "Button" and w._label and w._label._text == T("mat_search") and w._shown ~= false
			end)
			AssertTrue(lotoSearch == nil, "Complete row has no visible Search button")
			local beforeCount = #emitted
			Click(loto)
			AssertEq(#emitted, beforeCount, "clicking a Complete row searches nothing")

			-- Sub-hierba: need 2 (from Hierba qty 2), bags 1 -> buy 1, search sends qty = 1
			local sub = byName["Sub-hierba"]
			AssertTrue(sub ~= nil, "Sub-hierba row exists")
			AssertEq(sub._need._text, "2", "Sub-hierba need 2")
			AssertEq(sub._have._text, "1", "Sub-hierba have 1")
			AssertTrue(sub._buy._text:find("×1", 1, true) ~= nil, "Sub-hierba buy 1")
			local subSearch = Find(sub, function(w)
				return w._kind == "Button" and w._label and w._label._text == T("mat_search") and w._shown ~= false
			end)
			AssertTrue(subSearch ~= nil, "partial AH row has Search button")
			Click(subSearch)
			local lastSearch = nil
			for _, e in ipairs(emitted) do
				if e.name == "PROFESSION_REAGENTS_SEARCH" then
					lastSearch = e.payload
				end
			end
			AssertTrue(lastSearch ~= nil, "search emitted")
			AssertEq(lastSearch.reagents[1].qty, 1, "search sends buy (1), never need (2)")

			-- Live bag burst: coalesced into one refresh while shown, none while hidden
			if Agio.UI.MaterialList and Agio.UI.MaterialList.Close then
				Agio.UI.MaterialList.Close()
			end
			_G.C_Timer = {
				After = function(_, cb)
					queued[#queued + 1] = cb
				end,
			}
			Advisor.GetQueueMaterials = function()
				matRenders = matRenders + 1
				return savedGetMats()
			end
			Agio.Events.Emit("INVENTORY_CHANGED")
			Agio.Events.Emit("INVENTORY_CHANGED")
			AssertEq(#queued, 1, "two INVENTORY_CHANGED events while shown schedule one timer")
			AssertEq(matRenders, 0, "refresh waits for the coalesced timer")
			local cb = queued[1]
			queued = {}
			cb()
			AssertEq(matRenders, 1, "coalesced timer refreshes once")

			-- Hidden: does not schedule or redraw
			Advisor.Close()
			matRenders = 0
			Agio.Events.Emit("INVENTORY_CHANGED")
			Agio.Events.Emit("INVENTORY_CHANGED")
			AssertEq(#queued, 0, "hidden tab schedules no refresh")
			AssertEq(matRenders, 0, "hidden tab does not redraw")

			Advisor.GetQueueMaterials = savedGetMats
			Agio.Inventory.GetCount = savedGetCount
			_G.C_Timer = savedAfter
		end)
	end)

	Test("Alts: professions, skill bar, cooldown and follow checkbox from the core registry, with LISTOS KPI and detail", function()
		WithTabs(function()
			Agio.db.accountCharacters = {
				["AltA@normal"] = {
					name = "AltA", realm = "Realm 1 Normal", realmKey = "normal", class = "MAGE", level = 30, seen = 5,
					professions = { { slot = 1, skillLine = 171, name = "Alquimia", skill = 300, maxSkill = 375 } },
					cooldowns = { [171] = { startedAt = 1000, readyAt = 13000, duration = 12000 } },
					follow = false,
				},
				["Me@normal"] = {
					name = "Me", realm = "Realm 1 Normal", realmKey = "normal", class = "WARRIOR", level = 60, seen = 10,
					professions = { { slot = 1, skillLine = 164, name = "Herrería", skill = 375, maxSkill = 375 } },
					follow = true,
				},
				["NoProf@normal"] = { name = "NoProf", realmKey = "normal", class = "ROGUE", seen = 1, professions = {} },
			}
			Advisor.Open()
			Advisor.ShowSection("alts")
			local root = _G.AgioProfitAdvisor
			AssertEq(root.headerTitle:GetText(), T("tab_alts"), "the section title is Alts")
			AssertEq(root.headerSub:GetText(), T("alts_subtitle", 2), "only characters with a profession are listed")
			local rows = {}
			Walk(root, function(w)
				if w._altKey ~= nil and w._check then
					rows[#rows + 1] = w
				end
			end)
			AssertEq(#rows, 2, "two characters with professions")
			local altA = nil
			for _, r in ipairs(rows) do
				if r._altKey == "AltA@normal" then altA = r end
			end
			AssertTrue(altA ~= nil, "AltA row exists")
			AssertEq(altA._name._text, "AltA", "character name")
			AssertEq(altA._profName._text, "Alquimia", "profession name")
			AssertEq(altA._skillText._text, "300/375", "skill bar text skill/max")
			AssertEq(altA._cdText._text, T("alts_ago_min", 50), "the active cooldown shows the remaining time")
			AssertEq(altA._followLabel._text, T("alts_not_follow"), "AltA does not follow yet")
			Click(altA._check)
			AssertEq(Agio.db.accountCharacters["AltA@normal"].follow, true, "the follow checkbox writes the core follow flag")
			local selected = Find(root, function(w)
				return w._altKey == "AltA@normal" and w._check
			end)
			Click(selected)
			local kpiLabel = Agio.Theme.Text.Upper(T("alts_kpi_ready"))
			AssertTrue(Find(root, function(w)
				return w._text == kpiLabel
			end) ~= nil, "the LISTOS KPI exists")
			local detailSkill = 0
			Walk(root, function(w)
				if w._text == "300/375" then
					detailSkill = detailSkill + 1
				end
			end)
			AssertTrue(detailSkill >= 2, "the selected detail shows the skill")
		end)
	end)

	Test("Singular counts (0, 1, 2) and Cooldowns Don't follow column width", function()
		WithTabs(function()
			local savedTrees = {}
			for k, v in pairs(TREES) do savedTrees[k] = v end
			-- 0, 1, 2 recipes via adv_count / adv_count_one in Advisor & UnknownTab
			local savedGetAll = _G.C_TradeSkillUI.GetAllRecipeIDs
			local ok, err = pcall(function()
				-- 0 recipes
				_G.C_TradeSkillUI.GetAllRecipeIDs = function() return {} end
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				AssertEq(root.headerSub:GetText(), " · " .. T("adv_count", 0), "0 recipes uses plural adv_count")
				AssertEq(root.statusText:GetText(), T("adv_count", 0) .. " · " .. T("queue_units_count", 0), "0 recipes footer uses plural")

				-- 1 recipe
				_G.C_TradeSkillUI.GetAllRecipeIDs = function() return { 1001 } end
				Advisor.Refresh()
				AssertEq(root.headerSub:GetText(), " · " .. T("adv_count_one", 1), "1 recipe uses singular adv_count_one")
				AssertEq(root.statusText:GetText(), T("adv_count_one", 1) .. " · " .. T("queue_units_count", 0), "1 recipe footer uses singular")

				-- 2 recipes
				_G.C_TradeSkillUI.GetAllRecipeIDs = function() return { 1001, 1002 } end
				Advisor.Refresh()
				AssertEq(root.headerSub:GetText(), " · " .. T("adv_count", 2), "2 recipes uses plural adv_count")
				AssertEq(root.statusText:GetText(), T("adv_count", 2) .. " · " .. T("queue_units_count", 0), "2 recipes footer uses plural")

				-- UnknownTab: 0, 1, 2 recipes
				Advisor.ShowSection("missing")
				local unk = Agio.UI.UnknownTab
				if unk then
					AssertEq(root.headerSub:GetText(), " · " .. T("adv_count", 0), "UnknownTab 0 recipes uses plural")
				end

				-- MaterialsTab: 0, 1, 2 materials
				Advisor.ShowSection("materials")
				AssertEq(root.statusText:GetText(), T("mat_count", 0) .. " · " .. Agio.Money.FormatCompact(0), "0 materials uses plural mat_count")
				TREES[1001] = {
					name = "Solo Mat", outputItemID = 2001, outputQty = 1, craftCost = 10, outputValue = 50,
					profit = 35, complete = true,
					reagents = { { name = "Loto", itemID = 3001, qty = 1, unitCost = 10, totalCost = 10, bestSource = "ah" } },
				}
				CQ.Add(1001, 1)
				Advisor.Refresh()
				AssertEq(root.statusText:GetText(), T("mat_count_one", 1) .. " · " .. Agio.Money.FormatCompact(10), "1 material uses singular mat_count_one")
				TREES[1001] = {
					name = "Two Mats", outputItemID = 2001, outputQty = 1, craftCost = 20, outputValue = 50,
					profit = 25, complete = true,
					reagents = {
						{ name = "Loto", itemID = 3001, qty = 1, unitCost = 10, totalCost = 10, bestSource = "ah" },
						{ name = "Agua", itemID = 3002, qty = 1, unitCost = 10, totalCost = 10, bestSource = "vendor" },
					},
				}
				Advisor.Refresh()
				AssertEq(root.statusText:GetText(), T("mat_count", 2) .. " · " .. Agio.Money.FormatCompact(20), "2 materials uses plural mat_count")

				-- AltsTab: 0 characters
				Agio.db.accountCharacters = {}
				Advisor.ShowSection("alts")
				AssertEq(root.headerSub:GetText(), T("alts_subtitle", 0), "0 alts uses plural alts_subtitle")
				AssertEq(root.statusText:GetText(), T("alts_ready_many", 0) .. " · " .. T("alts_followed_many", 0), "0 ready and 0 followed use plural")

				-- AltsTab: 1 character, 1 ready, 1 followed
				Agio.db.accountCharacters = {
					["Alt1@normal"] = {
						name = "Alt1", realm = "Realm 1 Normal", realmKey = "normal", class = "MAGE", level = 30, seen = 5,
						professions = { { slot = 1, skillLine = 171, name = "Alquimia", skill = 300, maxSkill = 375 } },
						follow = true,
					},
				}
				Advisor.ShowSection("recipes")
				Advisor.ShowSection("alts")
				AssertEq(root.headerSub:GetText(), T("alts_subtitle_one", 1), "1 alt uses singular alts_subtitle_one")
				AssertEq(root.statusText:GetText(), T("alts_ready_one", 1) .. " · " .. T("alts_followed_one", 1), "1 ready and 1 followed use singular")

				-- AltsTab: 2 characters, 2 ready, 2 followed
				Agio.db.accountCharacters["Alt2@normal"] = {
					name = "Alt2", realm = "Realm 1 Normal", realmKey = "normal", class = "WARRIOR", level = 60, seen = 10,
					professions = { { slot = 1, skillLine = 164, name = "Herrería", skill = 375, maxSkill = 375 } },
					follow = true,
				}
				Advisor.ShowSection("recipes")
				Advisor.ShowSection("alts")
				AssertEq(root.headerSub:GetText(), T("alts_subtitle", 2), "2 alts uses plural alts_subtitle")
				AssertEq(root.statusText:GetText(), T("alts_ready_many", 2) .. " · " .. T("alts_followed_many", 2), "2 ready and 2 followed use plural")

				-- Check "Don't follow" fits inside its column (checkbox + 20 px offset + label width <= FOLLOW_W = 98)
				Agio.db.accountCharacters["Alt1@normal"].follow = false
				local savedLang = Agio.Config and Agio.Config.Get and Agio.Config.Get("uiLanguage")
				if Agio.Config and Agio.Config.Set then
					Agio.Config.Set("uiLanguage", "en")
				end
				Advisor.ShowSection("recipes")
				Advisor.ShowSection("alts")
				local row = Find(root, function(w)
					return w._altKey == "Alt1@normal" and w._followCell and w._followLabel
				end)
				assert(row, "prof_tabs: Alt1 row not found for Don't follow width check")
				local labelText = row._followLabel:GetText()
				local colW = row._followCell:GetWidth()
				local labelW = row._followLabel:GetStringWidth()
				AssertEq(colW, 98, "FOLLOW_W is 98 px")
				AssertTrue(20 + labelW <= colW, string.format("'%s' (20 + %d px) fits inside FOLLOW_W (%d px)", labelText, labelW, colW))
				if savedLang and Agio.Config and Agio.Config.Set then
					Agio.Config.Set("uiLanguage", savedLang)
				end
			end)
			for k, v in pairs(savedTrees) do TREES[k] = v end
			_G.C_TradeSkillUI.GetAllRecipeIDs = savedGetAll
			if not ok then error(err, 0) end
		end)
	end)

	Test("Materials #142/#167: ITEM_INFO_LOADED and GET_ITEM_INFO_RECEIVED update placeholder material names in MaterialsTab and MaterialList", function()
		WithTabs(function()
			local Names = Agio.MODULES.HubNames
			Names.ResetForTests()
			local savedTree = TREES[1001]
			TREES[1001] = {
				name = "Elixir de Salud", outputItemID = 2001, outputQty = 1, craftCost = 100, outputValue = 300,
				profit = 185, complete = true,
				reagents = {
					{ name = "?", itemID = 3099, qty = 2, unitCost = 50, totalCost = 100, bestSource = "ah" },
				},
			}
			local loadedName = nil
			_G.C_Item = {
				GetItemInfo = function(id)
					if id == 3099 then
						return loadedName
					end
					return nil
				end,
				RequestLoadItemDataByID = function() end,
			}
			local timers = {}
			_G.C_Timer = {
				After = function(_, fn) timers[#timers + 1] = fn end,
			}

			local ok, err = pcall(function()
				CQ.Add(1001, 1)
				Advisor.Open()
				Advisor.ShowSection("materials")
				local advisorRoot = _G.AgioProfitAdvisor
				local mlFrame = Agio.UI.MaterialList.Open()

				local function RowNames(root)
					local out = {}
					Walk(root, function(w)
						if w._kind == "Button" and w._name and Shown(w, root) and w._name._text then
							out[#out + 1] = w._name._text
						end
					end)
					return out
				end

				AssertEq(RowNames(advisorRoot)[1], "?", "MaterialsTab initially shows placeholder while item is uncached")
				AssertEq(RowNames(mlFrame)[1], "?", "MaterialList initially shows placeholder while item is uncached")

				-- Simulate client resolving item info and firing ITEM_INFO_LOADED + GET_ITEM_INFO_RECEIVED burst.
				loadedName = "Flor de loto dorada"
				timers = {}
				Agio.Events.Emit("ITEM_INFO_LOADED", 3099)
				Agio.Events.FireWoWEventForTests("GET_ITEM_INFO_RECEIVED", 3099, true)
				AssertTrue(#timers >= 1, "debounced refresh timers were scheduled")
				local pending = timers
				timers = {}
				for i = 1, #pending do
					pending[i]()
				end

				AssertEq(RowNames(advisorRoot)[1], "Flor de loto dorada", "MaterialsTab updates material name after item load")
				AssertEq(RowNames(mlFrame)[1], "Flor de loto dorada", "MaterialList updates material name after item load")
			end)

			TREES[1001] = savedTree
			Names.ResetForTests()
			if not ok then error(err, 0) end
		end)
	end)

	Test("prof_tabs: texts measured during a drag match between 50 and 250 recipes", function()
		local function MeasureDrag(count)
			local rows = {}
			for i = 1, count do
				rows[#rows + 1] = {
					recipeID = 8000 + i,
					itemID = 9000 + i,
					name = "Recipe " .. tostring(i) .. " Elixir",
					category = "Cat",
					profit = i * 100,
					margin = 0.25,
					cost = 500,
					sale = 500 + i * 100,
					maxCrafts = 5,
					skill = 1,
					isCraftable = true,
					reagents = { { itemID = 1001, name = "Herb", need = 1, unitPrice = 100 } },
				}
			end
			local measured = 0
			local saved = Model.GetRows
			Model.GetRows = function() return rows end
			local ok, err = pcall(function()
				WithTabs(function()
					Advisor.Open()
					Advisor.ShowSection("recipes")
					local root = _G.AgioProfitAdvisor
					root:SetSize(860, 580)
					Advisor.Refresh()
					local vp = Find(root, function(w)
						return w._gridFits ~= nil
					end)
					assert(vp, "prof_tabs: RecipesTable viewport not found")
					local grip = root._grip
					if grip and grip._scripts and grip._scripts.OnMouseDown then
						grip._scripts.OnMouseDown(grip, "LeftButton")
					else
						root._agioSizing = true
					end
					-- Count GetStringWidth calls across all FontStrings during the drag.
					local hooked = {}
					Walk(root, function(w)
						if w._kind == "FontString" then
							local orig = w.GetStringWidth
							hooked[#hooked + 1] = w
							w.GetStringWidth = function(self)
								measured = measured + 1
								return orig(self)
							end
						end
					end)
					local onSize = vp._scripts.OnSizeChanged
					for step = 1, 10 do
						vp._w = 535 + step * 5
						vp._h = 360 + step * 3
						if onSize then
							onSize(vp)
						end
					end
					if grip and grip._scripts and grip._scripts.OnMouseUp then
						grip._scripts.OnMouseUp(grip)
					else
						root._agioSizing = false
					end
					for i = 1, #hooked do
						hooked[i].GetStringWidth = nil
					end
				end)
			end)
			Model.GetRows = saved
			if not ok then error(err, 0) end
			return measured
		end

		local m50 = MeasureDrag(50)
		local m250 = MeasureDrag(250)
		AssertEq(m50, m250, "texts measured during drag must be identical for 50 and 250 recipes")
	end)
end
