-- Offline tests of the Professions sections added by the redesign: Fabricación (QueueTab: table, queue +/- and aside,
-- total/subtitle/status, Fabricar siguiente toast, Lista de materiales switch, Vaciar cola confirmation), Materiales
-- (queue tree aggregation, source chips, total, single-reagent AH search), Lista de materiales (floating matlist: rows,
-- checked persistence in profMatChecked, stays open with the profession closed, live queue update) and Alts (core
-- character registry professions, skill/bar, cooldown, follow checkbox, aside KPI/detail).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	local CP = Agio.MODULES.CraftProfit
	local CQ = Agio.CraftQueue
	local Model = Agio.MODULES.AdvisorModel
	assert(Advisor and CP and CQ and Model, "prof_tabs: the advisor modules must be loaded first")
	assert(Agio.UI.QueueTab and Agio.UI.MaterialsTab and Agio.UI.MaterialList and Agio.UI.AltsTab,
		"prof_tabs: QueueTab, MaterialsTab, MaterialList and AltsTab must be loaded")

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
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function(self) return self._alpha or 1 end end
				if k == "SetAlpha" then return function(self, a) self._alpha = a end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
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
		local ok, err = pcall(fn, notifies, emitted)
		Agio.UI.MaterialList.Close()
		Advisor.Close()
		Advisor.ShowSection("profit")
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

	Test("Fabricación (QueueTab): the queue cell has a typed number and a Max icon that uses only bags materials", function()
		WithTabs(function()
			local savedGetCount = Agio.Inventory.GetCount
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
						if w._qAdd and w._recipeID then out[#out + 1] = w end
					end)
					return out
				end
				local row = Rows()[1]
				AssertTrue(row._countInput ~= nil, "the queue count is an editable number field")
				AssertTrue(row._qMax ~= nil and row._qMax._max == 3, "the Max icon knows it can queue three crafts from the bags")
				AssertEq(row._qMax._tooltip, T("queue_max_tip", 3), "the Max tooltip names the count from the bags")
				Click(row._qMax)
				AssertEq(CQ.GetQueue()[1].count, 3, "Max sets the queue to the three crafts the bags can pay for")
				-- Typing a number sets the exact queue count.
				row = Rows()[1]
				row._countInput:SetText("7")
				row._countInput._scripts.OnTextChanged(row._countInput, true)
				AssertEq(CQ.GetQueue()[1].count, 7, "a typed number sets the queue count")
				-- Zero removes the recipe from the queue.
				row = Rows()[1]
				row._countInput:SetText("0")
				row._countInput._scripts.OnTextChanged(row._countInput, true)
				AssertEq(#CQ.GetQueue(), 0, "zero removes the recipe")
				-- The incomplete recipe stays disabled for Max.
				counts[3001] = 0
				Advisor.ShowSection("recipes")
				local incomplete = Rows()[2]
				AssertTrue(incomplete._qMax._disabled == true, "Max is disabled when the recipe is incomplete")
			end)
			Agio.Inventory.GetCount = savedGetCount
			if not ok then error(err, 0) end
		end)
	end)

	Test("Fabricación (QueueTab): with no materials in the bags the typed count still goes to 999, and Max keeps the bags' count", function()
		WithTabs(function()
			local savedGetCount = Agio.Inventory.GetCount
			local counts = { [3001] = 10, [3002] = 10, [3004] = 6 }
			Agio.Inventory.GetCount = function(key)
				local id = tonumber(tostring(key):match("(%d+)"))
				return counts[id] or 0, {}
			end
			local function Fire(box, text)
				box:SetText(text)
				box._scripts.OnTextChanged(box, true)
			end
			local ok, err = pcall(function()
				Advisor.Open()
				Advisor.ShowSection("recipes")
				local root = _G.AgioProfitAdvisor
				local function Rows()
					local out = {}
					Walk(root, function(w)
						if w._qAdd and w._recipeID then out[#out + 1] = w end
					end)
					return out
				end
				AssertEq(Rows()[1]._qMax._max, 3, "the bags pay for three crafts")
				counts[3001], counts[3002], counts[3004] = 0, 0, 0
				Advisor.ShowSection("recipes")
				local row = Rows()[1]
				AssertEq(row._qMax._max, 0, "Max is 0 without materials")
				AssertEq(row._countInput._disabled, false, "the number box still takes typing without materials")
				Fire(row._countInput, "50")
				AssertEq(CQ.GetQueue()[1].count, 50, "50 is queued without any material")
				row = Rows()[1]
				Fire(row._countInput, "0212391293")
				AssertEq(row._countInput:GetText(), "999", "a typed 0212391293 shows 999")
				AssertEq(CQ.GetQueue()[1].count, 999, "and queues 999")
				row = Rows()[1]
				Click(row._qAdd)
				AssertEq(CQ.GetQueue()[1].count, 999, "the plus button at 999 stays at 999")
				counts[3001], counts[3002], counts[3004] = 10, 10, 6
				Advisor.ShowSection("recipes")
				row = Rows()[1]
				Click(row._qMax)
				AssertEq(CQ.GetQueue()[1].count, 3, "Max gives the count the bags pay for")
			end)
			Agio.Inventory.GetCount = savedGetCount
			if not ok then error(err, 0) end
		end)
	end)

	Test("Fabricación (QueueTab): table sorted by gain, +/- queue, add disabled for incomplete, subtitle and status", function()
		WithTabs(function()
			Advisor.Open()
			Advisor.ShowSection("recipes")
			local root = _G.AgioProfitAdvisor
			local rows = {}
			Walk(root, function(w)
				if w._qAdd and w._recipeID then
					rows[#rows + 1] = w
				end
			end)
			AssertEq(#rows, 2, "the two recipes of the open profession are listed")
			AssertEq(rows[1]._recipeID, 1001, "the profitable recipe is first (sort by gain)")
			AssertEq(rows[2]._recipeID, 1002, "the incomplete recipe goes last")
			AssertTrue(rows[2]._qAdd._disabled == true, "add is disabled when the recipe is incomplete")
			AssertEq(rows[2]._qAdd._tooltip, T("queue_add_disabled_tip"), "the disabled tooltip says prices or materials are missing")
			Click(rows[1]._qAdd)
			AssertEq(#CQ.GetQueue(), 1, "a click on + adds the recipe")
			AssertEq(CQ.GetQueue()[1].count, 1, "one craft in the queue")
			Click(rows[1]._qAdd)
			AssertEq(CQ.GetQueue()[1].count, 2, "a second click adds one more")
			AssertEq(root.headerSub:GetText(), " · " .. T("queue_subtitle", 1, Agio.Money.FormatCompact(200)), "the subtitle follows the profession picker and names the queue recipes and total cost")
			AssertEq(root.statusText:GetText(), T("queue_status_count", 1), "the footer status counts queue recipes")
			local remove = Find(root, function(w)
				return w._qSub and w._recipeID == 1001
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
			AssertEq(root.statusText:GetText(), T("queue_status_count", 0), "the status follows the empty queue")
		end)
	end)

	Test("Craft queue (QueueTab): Craft Next sends one craft from its hardware click, the result takes it off, and the material list opens the Materials section", function()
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
		end)
	end)

	Test("Materiales: aggregates the queue craft trees by source, totals, filters sources and searches one material in the AH", function()
		WithTabs(function(_, emitted)
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local root = _G.AgioProfitAdvisor
			AssertEq(root.headerTitle:GetText(), T("tab_materials"), "the section title is Materiales")
			AssertEq(root.headerSub:GetText(), T("mat_subtitle", 3), "three purchase materials (leaves) for the queue")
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
			AssertEq(byName["Loto"]._need._text, "×1", "Loto needs 1")
			AssertEq(byName["Sub-hierba"]._need._text, "×2", "the sub-recipe leaf is multiplied by its parent quantity")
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

	Test("Lista de materiales: floating window, rows, checked persistence, search icon, live updates and stays open when the profession closes", function()
		WithTabs(function(_, emitted)
			CQ.Add(1001, 1)
			Advisor.Open()
			Advisor.ShowSection("materials")
			local frame = Agio.UI.MaterialList.Open()
			AssertTrue(frame ~= nil and Agio.UI.MaterialList.IsShown(), "the floating list opens")
			local root = frame
			AssertEq(root.titleText:GetText(), T("matlist_title"), "the title is Lista de materiales")
			local rows = {}
			Walk(root, function(w)
				if w._rowKey ~= nil and w._check then
					rows[#rows + 1] = w
				end
			end)
			AssertEq(#rows, 4, "the list shows every material row")
			AssertEq(root.statusText:GetText(), T("matlist_status", 4, Agio.Money.FormatCompact(105)), "the status counts rows and total money")
			local loto = nil
			for _, r in ipairs(rows) do
				if r._rowKey == "3001|AH" then
					loto = r
				end
			end
			AssertTrue(loto ~= nil, "the Loto AH row exists")
			Click(loto._check)
			AssertEq(Agio.db.profMatChecked["Tester@normal"]["3001|AH"], true, "the checked row is saved in profMatChecked[character]")
			local checkAfter = Find(root, function(w)
				return w._rowKey == "3001|AH"
			end)
			AssertTrue(checkAfter._strike._shown == true, "a bought row is struck through")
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
			AssertEq(root.statusText:GetText(), T("matlist_status", 0, Agio.Money.FormatCompact(0)), "the list follows the queue live")
			AssertTrue(root.empty._shown == true and root.empty._text == T("matlist_empty"), "an empty queue shows the empty text")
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
end
