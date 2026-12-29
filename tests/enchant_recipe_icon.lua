-- Offline tests for enchanting recipe icons (issue #193):
-- Recipes without an output item (enchants) keep their own icon from C_TradeSkillUI.GetRecipeInfo
-- in AdvisorModel's row and in CraftQueue's saved entry, and render it in RecipesTable and QueueAside
-- without calling the game API per row on repaint. Recipes with an output item keep the item icon.
-- The question mark (134400) appears only when the game gives no icon.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	local CQ = Agio.CraftQueue
	local RT = Agio.UI and Agio.UI.RecipesTable
	local QA = Agio.UI and Agio.UI.QueueAside
	assert(Model and CP and CQ and RT and QA, "enchant_recipe_icon: AdvisorModel, CraftProfit, CraftQueue, RecipesTable and QueueAside must be loaded")

	local CHAR_KEY = "EnchantIconTester@pve"

	local function MakeWidget(widgetType, name, parent)
		local w = {
			_type = widgetType,
			_name = name,
			_parent = parent,
			_children = {},
			_regions = {},
			_points = {},
			_scripts = {},
			_w = 248,
			_h = 200,
			_text = "",
			_shown = true,
			_alpha = 1,
			_texture = nil,
		}
		if parent and parent._children and widgetType ~= "Texture" and widgetType ~= "FontString" and widgetType ~= "MaskTexture" then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" then
					return nil
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" then
					return function(p)
						local tex = MakeWidget("Texture", nil, p)
						self._regions[#self._regions + 1] = tex
						return tex
					end
				end
				if k == "CreateFontString" then
					return function(p)
						local fs = MakeWidget("FontString", nil, p)
						self._regions[#self._regions + 1] = fs
						return fs
					end
				end
				if k == "SetTexture" then return function(_, v) self._texture = v end end
				if k == "GetTexture" then return function() return self._texture end end
				if k == "SetText" then return function(_, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function() return self._text end end
				if k == "GetStringWidth" then return function() return #tostring(self._text or "") * 6 end end
				if k == "GetStringHeight" then return function() return 13 end end
				if k == "SetSize" then return function(_, w2, h2) self._w = w2 or 0; self._h = h2 or 0 end end
				if k == "SetWidth" then return function(_, w2) self._w = w2 or 0 end end
				if k == "SetHeight" then return function(_, h2) self._h = h2 or 0 end end
				if k == "GetWidth" then return function() return self._w or 248 end end
				if k == "GetHeight" then return function() return self._h or 200 end end
				if k == "GetFrameLevel" then return function() return self._level or 1 end end
				if k == "SetFrameLevel" then return function(_, n) self._level = n end end
				if k == "GetScale" or k == "GetEffectiveScale" then return function() return 1 end end
				if k == "GetAlpha" then return function() return self._alpha end end
				if k == "SetAlpha" then return function(_, a) self._alpha = a end end
				if k == "Show" then return function() self._shown = true end end
				if k == "Hide" then return function() self._shown = false end end
				if k == "SetShown" then return function(_, v) self._shown = v and true or false end end
				if k == "IsShown" or k == "IsVisible" then return function() return self._shown end end
				if k == "IsMouseOver" then return function() return false end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetPoint" then
					return function(_, point, rel, relPoint, x, y)
						self._points[#self._points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
					end
				end
				if k == "ClearAllPoints" then return function() self._points = {} end end
				if k == "SetAllPoints" then return function() end end
				if k == "SetScript" or k == "HookScript" then
					return function(_, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then return function(_, ev) return self._scripts[ev] end end
				if k:match("^Get%u") then return function() return 0 end end
				if k:match("^%u") then return function() end end
				return nil
			end,
		})
	end

	local function WithEnv(fn)
		local saved = {
			ts = _G.C_TradeSkillUI,
			getItemIcon = _G.GetItemIcon,
			createFrame = _G.CreateFrame,
			buildTree = CP.BuildCraftTree,
			clientHas = Agio.Client.Has,
			clientGetIcon = Agio.Client.GetItemIconByID,
			charKey = Agio.Characters.GetCurrentKey,
			queue = Agio.db.profQueue,
			checked = Agio.db.profMatChecked,
		}
		Agio.Characters.GetCurrentKey = function() return CHAR_KEY end
		Agio.db.profQueue = {}
		Agio.db.profMatChecked = {}
		Model.ForgetRows()
		local ok, err = pcall(fn)
		Model.ForgetRows()
		_G.C_TradeSkillUI = saved.ts
		_G.GetItemIcon = saved.getItemIcon
		_G.CreateFrame = saved.createFrame
		CP.BuildCraftTree = saved.buildTree
		Agio.Client.Has = saved.clientHas
		Agio.Client.GetItemIconByID = saved.clientGetIcon
		Agio.Characters.GetCurrentKey = saved.charKey
		Agio.db.profQueue = saved.queue
		Agio.db.profMatChecked = saved.checked
		if not ok then
			error(err, 0)
		end
	end

	local function LoadAdvisorItemIcon()
		local candidates = {
			"Agio_Professions/UI/Advisor.lua",
			"addons/Agio_Professions/UI/Advisor.lua",
		}
		local src
		for i = 1, #candidates do
			local fh = io.open(candidates[i], "rb")
			if fh then
				src = fh:read("*a")
				fh:close()
				break
			end
		end
		assert(src, "readable Advisor.lua")
		local chunk = src:match("(local function ItemIcon%b()[\r\n].-\nend)\r?\n")
		assert(chunk, "ItemIcon function found in Advisor.lua")
		local loader = assert(loadstring(chunk .. "\nreturn ItemIcon"))
		return loader()
	end

	Test("AdvisorModel: enchant row stores recipe icon from GetRecipeInfo once, item row does not", function()
		WithEnv(function()
			local recipeInfoCalls = {}
			_G.C_TradeSkillUI = {
				GetRecipeInfo = function(id)
					recipeInfoCalls[#recipeInfoCalls + 1] = id
					if id == 7418 then
						return { recipeID = 7418, name = "Enchant Bracer", icon = 136244 }
					end
					if id == 7419 then
						return { recipeID = 7419, name = "Enchant No Icon" }
					end
					return { recipeID = id, name = "Crafted Item", icon = 99999 }
				end,
			}
			CP.BuildCraftTree = function(id)
				if id == 7418 then
					return { recipeID = 7418, name = "Enchant Bracer", outputItemID = nil, reagents = {}, craftCost = 100, outputValue = 0, profit = 0, complete = false }
				end
				if id == 7419 then
					return { recipeID = 7419, name = "Enchant No Icon", outputItemID = nil, reagents = {}, craftCost = 100, outputValue = 0, profit = 0, complete = false }
				end
				return { recipeID = id, name = "Iron Dagger", outputItemID = 12345, reagents = {}, craftCost = 100, outputValue = 200, profit = 100, complete = true }
			end

			local enchantRow = Model.BuildRow(7418, {})
			AssertEq(enchantRow.icon, 136244, "enchant row keeps its own recipe icon")
			AssertEq(#recipeInfoCalls, 1, "GetRecipeInfo called once for the enchant row")

			local noIconRow = Model.BuildRow(7419, {})
			AssertEq(noIconRow.icon, nil, "enchant row without game icon keeps nil")
			AssertEq(#recipeInfoCalls, 2, "GetRecipeInfo called once for the enchant row without icon")

			local itemRow = Model.BuildRow(2001, {})
			AssertEq(itemRow.outputItemID, 12345, "crafted item row keeps outputItemID")
			AssertEq(itemRow.icon, nil, "crafted item row does not store an enchant fallback icon")
			AssertEq(#recipeInfoCalls, 2, "GetRecipeInfo is not called for a crafted item row")
		end)
	end)

	Test("CraftQueue: queue entries persist enchant icon and ignore item recipes", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeInfo = function(id)
					if id == 7418 then
						return { recipeID = 7418, icon = 136244 }
					end
					if id == 7420 then
						return { recipeID = 7420, icon = 136245 }
					end
					if id == 7421 then
						return { recipeID = 7421, icon = 136246 }
					end
					return { recipeID = id, icon = 99999 }
				end,
			}
			CP.BuildCraftTree = function(id)
				if id == 2001 then
					return { recipeID = 2001, name = "Iron Dagger", outputItemID = 12345, reagents = {} }
				end
				return { recipeID = id, name = "Enchant", outputItemID = nil, reagents = {} }
			end

			-- Cached enchant row
			Model.BuildRow(7418, {})
			local e1 = CQ.Add(7418, 1)
			AssertTrue(e1 ~= nil, "enchant entry added")
			AssertEq(e1.icon, 136244, "cached enchant icon persisted on queue entry")

			-- Uncached enchant (falls back to GetRecipeInfo)
			local e2 = CQ.Add(7420, 1)
			AssertEq(e2.icon, 136245, "uncached enchant icon persisted from GetRecipeInfo")

			-- SetCount adds a new entry with icon
			AssertEq(CQ.SetCount(7421, 2), true, "SetCount added entry")
			local q = CQ.GetQueue()
			AssertEq(q[3].icon, 136246, "SetCount persists enchant icon")

			-- Existing saved entry without icon gets populated when incremented
			q[#q + 1] = { recipeID = 7418, count = 1 }
			local saved = { recipeID = 7422, count = 1 }
			q[#q + 1] = saved
			_G.C_TradeSkillUI.GetRecipeInfo = function(id)
				if id == 7422 then return { recipeID = 7422, icon = 136247 } end
				return nil
			end
			CQ.Add(7422, 1)
			AssertEq(saved.icon, 136247, "existing queue entry without icon gets filled on update")

			-- Cached item row must not persist enchant icon
			Model.BuildRow(2001, {})
			local eItem = CQ.Add(2001, 1)
			AssertEq(eItem.icon, nil, "crafted item queue entry does not store an enchant icon")
		end)
	end)

	Test("Advisor ItemIcon: returns fallback icon when outputItemID is missing, item icon otherwise, 134400 when none", function()
		WithEnv(function()
			local calls = 0
			Agio.Client.Has = function(name) return name == "GetItemIconByID" end
			Agio.Client.GetItemIconByID = function(id)
				calls = calls + 1
				if id == 12345 then
					return 555111
				end
				return 0
			end
			_G.GetItemIcon = nil

			local ItemIcon = LoadAdvisorItemIcon()
			AssertEq(ItemIcon(nil, 136244), 136244, "enchant uses its own icon")
			AssertEq(calls, 0, "no game icon lookup for enchant without outputItemID")
			AssertEq(ItemIcon(nil, nil), 134400, "enchant without any icon uses question mark")
			AssertEq(ItemIcon(12345, 99999), 555111, "crafted item keeps its item icon")
			AssertEq(ItemIcon(99999, 136244), 134400, "crafted item with no game icon keeps question mark")
		end)
	end)

	Test("RecipesTable: enchant rows render cached recipe icon with zero game calls on repaint", function()
		WithEnv(function()
			local getInfoCalls = {}
			_G.C_TradeSkillUI = {
				GetRecipeInfo = function(id)
					getInfoCalls[#getInfoCalls + 1] = id
					return nil
				end,
			}
			_G.CreateFrame = function(kind, name, parent) return MakeWidget(kind, name, parent) end
			Agio.Client.Has = function(name) return name == "GetItemIconByID" end
			Agio.Client.GetItemIconByID = function(id)
				if id == 12345 then return 555111 end
				return 0
			end

			local ItemIcon = LoadAdvisorItemIcon()
			local host = MakeWidget("Frame")
			host:SetSize(800, 400)
			local root = MakeWidget("Frame")
			local testRows = {
				{ recipeID = 7418, name = "Enchant Bracer", outputItemID = nil, icon = 136244, cost = 100, sale = 0, profit = 0, complete = false, lines = {} },
				{ recipeID = 2001, name = "Iron Dagger", outputItemID = 12345, icon = 99999, cost = 100, sale = 200, profit = 100, complete = true, lines = {} },
				{ recipeID = 7419, name = "Enchant Unknown", outputItemID = nil, icon = nil, cost = 100, sale = 0, profit = 0, complete = false, lines = {} },
			}
			local iconCalls = {}
			local tbl = RT.Create(host, root, {
				Model = function() return Model end,
				ItemIcon = function(itemID, fallback)
					iconCalls[#iconCalls + 1] = { itemID = itemID, fallback = fallback }
					return ItemIcon(itemID, fallback)
				end,
				AdvisorCut = function() return 5 end,
				GetRows = function() return testRows end,
				GetBuildCounts = function() return 3, 3 end,
			})
			tbl.Render()

			local byRecipe = {}
			local function Walk(frame)
				if frame._kind == "row" and frame._row and frame._icon then
					byRecipe[frame._row.recipeID] = frame._icon._texture
				end
				for i = 1, #(frame._children or {}) do
					Walk(frame._children[i])
				end
			end
			Walk(host)

			AssertEq(byRecipe[7418], 136244, "enchant row shows its cached recipe icon")
			AssertEq(byRecipe[2001], 555111, "item row keeps its item icon")
			AssertEq(byRecipe[7419], 134400, "enchant row without icon shows question mark")
			AssertEq(#getInfoCalls, 0, "RecipesTable never calls GetRecipeInfo on repaint")
		end)
	end)

	Test("QueueAside: renders persisted enchant icon when profession is closed and cached icon when open", function()
		WithEnv(function()
			local getInfoCalls = {}
			_G.C_TradeSkillUI = {
				GetRecipeInfo = function(id)
					getInfoCalls[#getInfoCalls + 1] = id
					return nil
				end,
			}
			_G.CreateFrame = function(kind, name, parent) return MakeWidget(kind, name, parent) end
			Agio.Client.Has = function(name) return name == "GetItemIconByID" end
			Agio.Client.GetItemIconByID = function(id)
				if id == 12345 then return 555111 end
				return 0
			end
			CP.BuildCraftTree = function(id)
				if id == 2001 then
					return { recipeID = 2001, name = "Iron Dagger", outputItemID = 12345, reagents = {}, craftCost = 100, outputValue = 200, profit = 100, complete = true }
				end
				return { recipeID = id, name = "Enchant", outputItemID = nil, reagents = {}, craftCost = 100, outputValue = 0, profit = 0, complete = false }
			end

			-- Profession closed for 7418 (only entry.icon), cached row for 7420, item for 2001, no icon for 7419.
			Agio.db.profQueue[CHAR_KEY] = {
				{ recipeID = 7418, count = 1, icon = 136244 },
				{ recipeID = 7420, count = 1 },
				{ recipeID = 2001, count = 1, icon = 99999 },
				{ recipeID = 7419, count = 1 },
			}
			local cachedRows = {
				[7420] = { recipeID = 7420, name = "Cached Enchant", outputItemID = nil, icon = 136245, cost = 100, profit = 0, complete = false },
				[2001] = { recipeID = 2001, name = "Iron Dagger", outputItemID = 12345, cost = 100, profit = 100, complete = true },
			}

			local asideHost = MakeWidget("Frame")
			asideHost:SetSize(248, 500)
			local qa = QA.Create(asideHost, {
				GetRow = function(id) return cachedRows[id] end,
				GetPriceOptions = function() return {} end,
				SwitchSection = function() end,
			})
			getInfoCalls = {}
			qa.RefreshAside()

			local lineTextures = {}
			for i = 1, #asideHost._children do
				local child = asideHost._children[i]
				if child._shown and child._children and #child._children == 1 then
					local iconBox = child._children[1]
					for j = 1, #(iconBox._regions or {}) do
						local r = iconBox._regions[j]
						if r._texture ~= nil and not tostring(r._texture):find("Media\\Shapes\\", 1, true) and not tostring(r._texture):find("mask", 1, true) then
							lineTextures[#lineTextures + 1] = r._texture
						end
					end
				end
			end

			AssertEq(lineTextures[1], 136244, "queued enchant shows persisted entry icon when closed")
			AssertEq(lineTextures[2], 136245, "queued enchant shows cached row icon")
			AssertEq(lineTextures[3], 555111, "queued crafted item keeps its item icon")
			AssertEq(lineTextures[4], 134400, "queued enchant with no icon shows question mark")
			-- Only the existing IsEnchantRecipe check on the first queued recipe calls GetRecipeInfo; no row calls it for icons.
			AssertEq(#getInfoCalls, 1, "QueueAside calls GetRecipeInfo only once (IsEnchantRecipe for the first item)")
			AssertEq(getInfoCalls[1], 7418, "QueueAside never calls GetRecipeInfo for the other rows' icons")
		end)
	end)
end
