-- The Professions window's shell (Theme.Window.Create, SPEC §9 and the prototype's window): the advisor opens at the
-- shell's default size (860 x 580, bounds 700 x 420 to 1200 x 900), its title is "Profesiones · <profession>", Escape does not
-- close it (it is not in UISpecialFrames), it has four sections (Ganancia, Fabricación, Materiales, Alts) with the shared
-- navigation, the shared item-search tooltip, the filter presets as toggles of the Filtros menu, and "Fabricar siguiente" calls
-- CraftQueue.CraftNext from its click.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/advisor_shell.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	assert(Advisor and Agio.Theme and Agio.Theme.Window, "advisor_shell: the advisor and the theme shell must be loaded first")

	local savedCreateFrame, savedTradeSkill = _G.CreateFrame, _G.C_TradeSkillUI
	local PROFESSION = "Ingenieria de la Alquimia"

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
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" then return function(self) return self._level or 1 end end
				if k == "SetFrameLevel" then return function(self, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return 1 end end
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
						if self._scripts.OnEditFocusGained then self._scripts.OnEditFocusGained(self) end
					end
				end
				if k == "ClearFocus" then
					return function(self)
						self._focused = false
						if self._scripts.OnEditFocusLost then self._scripts.OnEditFocusLost(self) end
					end
				end
				if k == "SetEnabled" then
					return function(self, v)
						self._enabled = (v and true) or false
						self._disabled = not self._enabled
					end
				end
				if k == "IsEnabled" then return function(self) return self._enabled ~= false end end
				return function() end
			end,
		})
	end

	-- Every widget below `root` (depth first), so a test finds a control by its kind and its text.
	local function Walk(root, visit)
		for _, child in ipairs(root._children or {}) do
			visit(child)
			Walk(child, visit)
		end
	end

	local function FindButton(root, text)
		local found = nil
		Walk(root, function(w)
			if not found and w._kind == "Button" and w._label and w._label._text == text then
				found = w
			end
		end)
		return found
	end

	local function WithClient(fn)
		_G.CreateFrame = function(kind, name, parent)
			return NewWidget(kind, name, parent)
		end
		_G.C_TradeSkillUI = {
			GetBaseProfessionInfo = function() return { professionName = PROFESSION } end,
			GetAllRecipeIDs = function() return {} end,
		}
		local ok, err = pcall(fn)
		_G.CreateFrame, _G.C_TradeSkillUI = savedCreateFrame, savedTradeSkill
		if not ok then
			error(err, 0)
		end
	end

	Test("Advisor shell: 860 x 580 by default, the shell's bounds, and the title is Profesiones · <profession>", function()
		WithClient(function()
			Advisor.Prewarm()
			local f = _G.AgioProfitAdvisor
			assert(f, "advisor_shell: the advisor frame was not built")
			local bounds = Agio.Theme.Window.SIZES.advisor
			AssertEq(bounds.def[1], 860, "the default width is 860")
			AssertEq(bounds.def[2], 580, "the default height is 580")
			AssertEq(bounds.min[1], 700, "the minimum width is 700")
			AssertEq(bounds.min[2], 420, "the minimum height is 420")
			AssertEq(bounds.max[1], 1200, "the maximum width is 1200")
			AssertEq(bounds.max[2], 900, "the maximum height is 900")
			local saved = Agio.Config.GetLayout and Agio.Config.GetLayout("profAdvisor")
			if not saved then
				AssertEq(f._w, 860, "the window is built at its default width")
				AssertEq(f._h, 580, "the window is built at its default height")
			end
			AssertEq((f.titleText:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), Agio.Strings.T("prof", "adv_title_prof", PROFESSION), "the title is Profesiones · <profession>")
		end)
	end)

	Test("Advisor shell: the native profession window never opens it by itself; the minimap menu entry does", function()
		WithClient(function()
			Advisor.Prewarm()
			Advisor.Close()
			Agio.Events.FireWoWEventForTests("TRADE_SKILL_SHOW")
			AssertEq(Advisor.IsShown(), false, "TRADE_SKILL_SHOW alone does not open the advisor")
			local entries = Agio.Modules.MinimapMenuEntries()
			local prof = nil
			for _, it in ipairs(entries) do
				if it.key == "prof" then
					prof = it
				end
			end
			AssertTrue(prof ~= nil and type(prof.onClick) == "function", "the minimap menu has the Professions entry")
			prof.onClick()
			AssertEq(Advisor.IsShown(), true, "the Professions entry opens the advisor")
			Advisor.Close()
		end)
	end)

	Test("Advisor shell: Escape does not close the advisor (not in UISpecialFrames)", function()
		WithClient(function()
			Advisor.Prewarm()
			local special = _G.UISpecialFrames or {}
			for i = 1, #special do
				AssertTrue(special[i] ~= "AgioProfitAdvisor", "the advisor is not registered for Escape")
			end
		end)
	end)

	Test("Advisor shell: four sections (Recetas, Materiales, Recetas que faltan, Cooldowns) with navigation; Recetas is the header", function()
		WithClient(function()
			Advisor.Prewarm()
			local f = _G.AgioProfitAdvisor
			assert(f.nav, "a window with four sections has a navigation bar")
			local ids = {}
			for i, sec in ipairs(f.nav._sections) do
				ids[i] = sec.id
			end
			AssertEq(table.concat(ids, ","), "recipes,materials,missing,alts", "the four sections of the window, in order")
			AssertEq(f.headerTitle:GetText(), Agio.Strings.T("prof", "tab_recipes"), "the section title is Recetas")
			AssertEq(f.headerSub:GetText(), " · " .. Agio.Strings.T("prof", "adv_count", 0), "Recetas subtitle is its count: the profession picker sits on that line")
			AssertTrue(f.headerPicker ~= nil and f.headerPicker._shown == true, "the profession picker is the subtitle line of Recetas")
		end)
	end)

	Test("Advisor shell: the search box uses the shared item-search tooltip", function()
		WithClient(function()
			Advisor.Prewarm()
			local box = nil
			Walk(_G.AgioProfitAdvisor, function(w)
				if not box and w._kind == "EditBox" and w._twSearchTip then
					box = w
				end
			end)
			assert(box, "advisor_shell: the search box was not built")
			AssertEq(box._twSearchTip, Agio.Strings.T("theme", "search_tip"), "the shared search tooltip")
		end)
	end)

	Test("Advisor shell: Fabricar siguiente calls CraftQueue.CraftNext from its click", function()
		WithClient(function()
			Advisor.Prewarm()
			local btn = FindButton(_G.AgioProfitAdvisor, Agio.Strings.T("prof", "adv_craft_next"))
			assert(btn, "advisor_shell: the craft next button was not found")
			local queue = { { recipeID = 1, count = 1 } }
			local calls, got = 0, nil
			local savedGet, savedCraft = Agio.CraftQueue.GetQueue, Agio.CraftQueue.CraftNext
			Agio.CraftQueue.GetQueue = function() return queue end
			Agio.CraftQueue.CraftNext = function(q)
				calls = calls + 1
				got = q
				return true
			end
			local ok, err = pcall(function()
				btn._scripts.OnClick(btn)
			end)
			Agio.CraftQueue.GetQueue, Agio.CraftQueue.CraftNext = savedGet, savedCraft
			if not ok then
				error(err, 0)
			end
			AssertEq(calls, 1, "one click crafts once")
			AssertEq(got, queue, "the click passes the character's queue")
		end)
	end)

	-- The Ganancia section's Filtros button: the one whose menu has the Mostrar group (its items are read, not drawn).
	local function GanFilters(root)
		local found = nil
		Walk(root, function(w)
			if not found and rawget(w, "MenuItems") then
				for _, item in ipairs(w:MenuItems()) do
					if item.header == Agio.Strings.T("prof", "adv_group_show") then
						found = w
					end
				end
			end
		end)
		return found
	end

	-- The option of the Filtros menu with this label (its state and its click).
	local function MenuOption(btn, label)
		for _, item in ipairs(btn:MenuItems()) do
			if item.label == label then
				return item
			end
		end
		return nil
	end

	Test("Advisor shell: the filter presets are toggles of the Filtros menu that stay on until chosen again", function()
		WithClient(function()
			Advisor.Prewarm()
			local filters = GanFilters(_G.AgioProfitAdvisor)
			assert(filters, "advisor_shell: the Filtros button of Ganancia was not found")
			local labels = {
				rent = Agio.Strings.T("prof", "adv_preset_rent"),
				bags = Agio.Strings.T("prof", "adv_preset_bags"),
				fav = Agio.Strings.T("prof", "adv_preset_fav"),
				sell = Agio.Strings.T("prof", "adv_preset_sell"),
			}
			local function On(key)
				local item = MenuOption(filters, labels[key])
				assert(item, "advisor_shell: the preset " .. key .. " is not in the menu")
				return item.active == true
			end
			local function Choose(key)
				MenuOption(filters, labels[key]).onClick()
			end
			AssertEq(On("rent"), false, "the presets start off")
			Choose("rent")
			AssertEq(On("rent"), true, "a choice turns a preset on")
			Choose("bags")
			AssertEq(On("bags"), true, "presets combine")
			AssertEq(On("rent"), true, "the first preset stays on")
			Choose("fav")
			AssertEq(On("fav"), true, "the favorites preset turns on")
			Choose("rent")
			Choose("bags")
			Choose("fav")
			AssertEq(On("rent"), false, "a second choice turns it off")
			AssertEq(On("bags"), false, "the bags preset is off too")
			AssertEq(On("fav"), false, "the fav preset is off too")
			AssertEq(On("sell"), false, "a preset that was never chosen stays off")
			Agio.Theme.Menu.Hide()
		end)
	end)

	-- The client's profession list: GetProfessions gives the positions, GetProfessionInfo the name (1) and the skill line (7).
	-- Position 3 (archaeology) has no recipes and is not offered; position 4 (fishing) and the crafting professions are offered.
	local function WithProfessions(fn)
		local savedList, savedInfo = _G.GetProfessions, _G.GetProfessionInfo
		local infos = {
			[11] = { "Alquimia", nil, 300, 375, 0, 0, 171 },
			[12] = { "Herrería", nil, 300, 375, 0, 0, 164 },
			[13] = { "Arqueología", nil, 1, 1, 0, 0, 794 },
			[14] = { "Pesca", nil, 1, 1, 0, 0, 356 },
			[15] = { "Cocina", nil, 300, 375, 0, 0, 185 },
			[16] = { "Primeros auxilios", nil, 300, 375, 0, 0, 129 },
		}
		_G.GetProfessions = function() return 11, 12, 13, 14, 15, 16 end
		_G.GetProfessionInfo = function(index)
			local i = infos[index]
			return i[1], i[2], i[3], i[4], i[5], i[6], i[7]
		end
		local ok, err = pcall(fn)
		_G.GetProfessions, _G.GetProfessionInfo = savedList, savedInfo
		if not ok then
			error(err, 0)
		end
	end

	-- The profession picker: the shell's first row control that carries the items (Theme.Choice.CreateMinimalPicker).
	local function FindPicker(root)
		local found = nil
		local function Visit(w)
			if not found and w._items ~= nil then
				found = w
			end
			for _, c in ipairs(w._children or {}) do
				Visit(c)
			end
		end
		Visit(root)
		return found
	end

	Test("Advisor shell: the profession picker lists the professions that have recipes and selects the open one", function()
		WithClient(function()
			WithProfessions(function()
				_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end
				Advisor.Prewarm()
				Advisor.Refresh()
				local picker = FindPicker(_G.AgioProfitAdvisor)
				assert(picker, "advisor_shell: the profession picker was not found")
				local labels = {}
				for i, item in ipairs(picker._items) do
					labels[i] = item.label
				end
				AssertEq(table.concat(labels, ","), "Alquimia,Herrería,Pesca,Cocina,Primeros auxilios", "the professions with recipes (Fishing included, Archaeology excluded), in the client's order")
				AssertEq(picker._active, 171, "the open profession is selected by its skill line")
				AssertEq(picker._label._text, "Alquimia", "the picker shows the open profession")
			end)
		end)
	end)

	Test("Advisor shell: First Aid is offered in WoW: Forever, where it holds the third position", function()
		WithProfessions(function()
			_G.GetProfessions = function() return 11, 12, 16, 14, 15 end
			local labels = {}
			for i, item in ipairs(Agio.MODULES.AdvisorModel.CraftProfessions()) do
				labels[i] = item.label
			end
			AssertEq(table.concat(labels, ","), "Alquimia,Herrería,Primeros auxilios,Pesca,Cocina", "every learned profession, in the client's order")
		end)
	end)

	-- The spell of each profession in the client's spell book, by its offset (GetProfessionInfo's sixth value is 0 in the list above).
	local function WithSpells(fn)
		local savedInfo, savedBook, savedNotify = _G.GetProfessionInfo, _G.C_SpellBook, Agio.Kit.Notify
		local base = _G.GetProfessionInfo
		_G.GetProfessionInfo = function(index)
			local name, icon, rank, max, n, _, line = base(index)
			return name, icon, rank, max, n, index * 10, line
		end
		_G.C_SpellBook = { GetSpellBookItemInfo = function(slot) return { spellID = slot * 100 } end }
		-- Fishing's spell fishes: it opens no recipe list.
		_G.C_TradeSkillUI.CanTradeSkillShowCraftingUI = function(spellID) return spellID ~= 14100 end
		local toasts = {}
		Agio.Kit.Notify = function(text) toasts[#toasts + 1] = text end
		local ok, err = pcall(fn, toasts)
		_G.GetProfessionInfo, _G.C_SpellBook, Agio.Kit.Notify = savedInfo, savedBook, savedNotify
		_G.ProfessionsFrame, _G.InCombatLockdown = nil, nil
		Agio.UI.ProfessionMenu.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("Advisor shell: the profession list is made of secure buttons that cast each profession's spell; nothing protected is called", function()
		local savedFrame, savedCombat, savedParent = _G.ProfessionsFrame, _G.InCombatLockdown, _G.UIParent
		_G.UIParent = NewWidget("Frame")
		WithClient(function()
			WithProfessions(function()
				WithSpells(function(toasts)
					_G.ProfessionsFrame = nil
					_G.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alquimia" } end
					_G.C_TradeSkillUI.OpenTradeSkill = function() error("OpenTradeSkill is protected") end
					local closed = 0
					_G.C_TradeSkillUI.CloseTradeSkill = function() closed = closed + 1 end
					Agio.UI.ProfessionMenu.ResetForTests()
					local parents = {}
					local create = _G.CreateFrame
					_G.CreateFrame = function(kind, name, parent, template)
						local w = create(kind, name, parent)
						w._attr = {}
						w.SetAttribute = function(self, k, v) self._attr[k] = v end
						if template == "SecureActionButtonTemplate" then
							w._secure = true
							parents[#parents + 1] = parent
						end
						return w
					end
					Advisor.Refresh()
					local picker = FindPicker(_G.AgioProfitAdvisor)
					assert(picker, "advisor_shell: the profession picker was not found")
					picker._scripts.OnClick(picker)
					local rows, labels, spells = Agio.UI.ProfessionMenu.RowsForTests(), {}, {}
					for i, row in ipairs(rows) do
						AssertEq(row._secure, true, "each row is a secure button")
						labels[i], spells[i] = row._label._text, tostring(row._attr.spell)
						AssertEq(row._attr.type, row._attr.spell and "spell" or nil, "that casts, or does nothing on the open profession")
					end
					AssertEq(table.concat(labels, ","), "Alquimia,Herrería,Cocina,Primeros auxilios", "Fishing would fish: it is not offered")
					AssertEq(table.concat(spells, ","), "nil,12100,15100,16100", "the open profession casts nothing")
					AssertEq(parents[1]._parent, _G.UIParent, "the menu is no child of Agio's window, which would become protected")
					rows[2]._scripts.PreClick(rows[2])
					AssertEq(closed, 0, "a change of profession closes nothing first")
					rows[2]._scripts.PostClick(rows[2])
					AssertEq(Agio.UI.ProfessionMenu.IsShown(), false, "a choice closes the menu")

					-- The game's general page, with Alquimia still open behind it.
					_G.ProfessionsFrame = { IsShown = function() return true end, BookPage = { IsShown = function() return true end } }
					picker._scripts.OnClick(picker)
					rows = Agio.UI.ProfessionMenu.RowsForTests()
					AssertEq(rows[1]._attr.spell, 11100, "there every profession can be chosen")
					rows[1]._scripts.PreClick(rows[1])
					AssertEq(closed, 1, "the one still open is closed first, or its spell would only close it")
					Agio.UI.ProfessionMenu.Hide()

					_G.InCombatLockdown = function() return true end
					picker._scripts.OnClick(picker)
					AssertEq(toasts[#toasts], Agio.Strings.T("prof", "adv_prof_switch_unavailable"), "in combat it says it cannot")
					AssertEq(Agio.UI.ProfessionMenu.IsShown(), false, "and shows nothing")
				end)
			end)
		end)
		_G.ProfessionsFrame, _G.InCombatLockdown, _G.UIParent = savedFrame, savedCombat, savedParent
	end)

	Test("Advisor shell: on the game's general page the recipe sections show a text instead of the last profession", function()
		local savedFrame = _G.ProfessionsFrame
		local ok, err = pcall(WithClient, function()
			WithProfessions(function()
				local overview = true
				_G.ProfessionsFrame = { IsShown = function() return true end, BookPage = { IsShown = function() return overview end } }
				Advisor.ResetForTests()
				Advisor.Open()
				local f = _G.AgioProfitAdvisor
				local texts = {}
				Walk(f, function(w)
					if w._shown and w._text and w._text ~= "" then
						texts[w._text] = true
					end
				end)
				AssertEq(texts[Agio.Strings.T("prof", "adv_prof_choose")], true, "it asks to choose a profession")
				AssertEq(texts[Agio.Strings.T("prof", "adv_overview_hint")], true, "and says how")
				AssertEq(f.titleText:GetText(), Agio.Strings.T("prof", "adv_title"), "the title names no profession")
				AssertEq(f.aside:IsShown(), false, "there is no side panel")
				Agio.Events.FireWoWEventForTests("TRADE_SKILL_CLOSE")
				AssertEq(Advisor.IsShown(), true, "a profession closed behind the page does not close Agio")
				overview = false
				Advisor.Refresh()
				AssertEq(f.aside:IsShown(), true, "a profession brings the side panel back")
				Agio.Events.FireWoWEventForTests("TRADE_SKILL_CLOSE")
				AssertEq(Advisor.IsShown(), false, "and closing it closes Agio")
			end)
		end)
		_G.ProfessionsFrame = savedFrame
		if not ok then
			error(err, 0)
		end
	end)
end
