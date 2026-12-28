-- Tests for Professions game-window overlay (Option A) and shared craftable tooltip line.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local function WithFakeTooltip(fn)
		local oldTip = _G.GameTooltip
		local tip = {
			owner = nil,
			anchor = nil,
			shown = false,
			lines = {},
			doubleLines = {},
			SetOwner = function(self, owner, anchor)
				self.owner = owner
				self.anchor = anchor
				self.lines = {}
				self.doubleLines = {}
			end,
			SetText = function(self, text)
				self.lines = { tostring(text or "") }
			end,
			AddLine = function(self, text)
				self.lines[#self.lines + 1] = tostring(text or "")
			end,
			AddDoubleLine = function(self, left, right)
				self.doubleLines[#self.doubleLines + 1] = { left = tostring(left or ""), right = tostring(right or "") }
			end,
			SetItemByID = function(self, id)
				self.itemID = id
				return true
			end,
			Show = function(self)
				self.shown = true
			end,
			Hide = function(self)
				self.shown = false
			end,
		}
		_G.GameTooltip = tip
		local ok, err = pcall(fn, tip)
		_G.GameTooltip = oldTip
		if not ok then
			error(err, 0)
		end
	end

	Test("Kit.ShowItemTooltip appends craftable line when item.craftable is set", function()
		WithFakeTooltip(function(tip)
			local oldLang = Agio.Config and Agio.Config.Get and Agio.Config.Get("uiLanguage")
			if Agio.Config and Agio.Config.Set then
				Agio.Config.Set("uiLanguage", "es")
			end
			local ok = Agio.Kit.ShowItemTooltip({}, { itemID = 1234, craftable = 5 })
			AssertTrue(ok, "tooltip shown")
			AssertTrue(tip.shown, "GameTooltip:Show called")
			AssertEq(#tip.doubleLines, 1, "one double line appended")
			AssertEq(tip.doubleLines[1].left, "Fabricables con tus bolsas", "Spanish label matches prototype")
			AssertEq(tip.doubleLines[1].right, "5 u.", "count formatted")

			if Agio.Config and Agio.Config.Set then
				Agio.Config.Set("uiLanguage", "en")
			end
			Agio.Kit.ShowItemTooltip({}, { itemID = 1234, craftable = 0 })
			AssertEq(#tip.doubleLines, 1, "zero craftable still displays")
			AssertEq(tip.doubleLines[1].left, "Craftable with your bags", "English label")
			AssertEq(tip.doubleLines[1].right, "0 u.", "zero count formatted")

			Agio.Kit.ShowItemTooltip({}, { itemID = 1234, craftable = -1 })
			AssertEq(#tip.doubleLines, 0, "negative craftable ignored")

			Agio.Kit.ShowItemTooltip({}, { itemID = 1234 })
			AssertEq(#tip.doubleLines, 0, "missing craftable adds no line")

			if oldLang ~= nil and Agio.Config and Agio.Config.Set then
				Agio.Config.Set("uiLanguage", oldLang)
			end
		end)
	end)

	Test("Kit.ShowCraftableItemTooltip attaches craftable count without mutating item", function()
		WithFakeTooltip(function(tip)
			local item = { itemID = 4321 }
			local ok = Agio.Kit.ShowCraftableItemTooltip({}, item, 3)
			AssertTrue(ok, "tooltip shown")
			AssertEq(item.craftable, nil, "caller item table not mutated")
			AssertEq(#tip.doubleLines, 1, "craftable line added")
			AssertEq(tip.doubleLines[1].right, "3 u.", "count passed through")
		end)
	end)

	Test("ProfessionsOverlay.BuildBreakdownLines includes cost, sale, fee, profit and sub-recipes", function()
		local Overlay = Agio.UI.ProfessionsOverlay
		AssertTrue(Overlay and type(Overlay.BuildBreakdownLines) == "function", "BuildBreakdownLines exposed")

		local tree = {
			name = "Capa de prueba",
			craftCost = 10000,
			outputValue = 20000,
			netRevenue = 19000,
			profit = 9000,
			saleChannel = "auction",
			complete = true,
			hasCraftableChild = true,
			reagents = {
				{
					name = "Tela rúnica",
					qty = 2,
					totalCost = 10000,
					bestSource = "craft",
					children = {
						{ name = "Hilo fino", qty = 1, totalCost = 2000, bestSource = "vendor" },
					},
				},
			},
		}
		local lines = Overlay.BuildBreakdownLines(tree, 5)
		local joined = table.concat(lines, "\n")
		AssertEq(lines[1], "Capa de prueba", "recipe title first")
		AssertTrue(joined:find("5%%", 1, false) ~= nil, "auction fee percent shown")
		AssertTrue(joined:find("Tela rúnica", 1, true) ~= nil, "sub-recipe line shown")
		AssertTrue(joined:find("Hilo fino", 1, true) ~= nil, "nested child shown")

		local vendorTree = {
			name = "Objeto NPC",
			craftCost = 5000,
			outputValue = 8000,
			netRevenue = 8000,
			profit = 3000,
			saleChannel = "vendor",
			complete = true,
			hasCraftableChild = false,
			reagents = {},
		}
		local vJoined = table.concat(Overlay.BuildBreakdownLines(vendorTree, 5), "\n")
		AssertTrue(vJoined:find("5%%", 1, false) == nil, "no AH fee line for vendor sale")
	end)

	Test("ProfessionsOverlay Option A uses title badge, no old reagent box, and lower-right search button", function()
		local f = io.open("Agio_Professions/UI/ProfessionsOverlay.lua", "r")
		AssertTrue(f ~= nil, "ProfessionsOverlay.lua readable")
		local src = f:read("*a")
		f:close()
		AssertTrue(src:find("craftSummaryBox", 1, true) == nil, "old reagent summary box removed")
		AssertTrue(src:find("craft_summary", 1, true) == nil, "old craft_summary string removed")
		AssertTrue(src:find('searchMatsBtn:SetPoint("BOTTOMRIGHT"', 1, true) ~= nil, "search mats button in lower-right margin")
		AssertTrue(src:find('"OnFocusGained"', 1, true) ~= nil, "keyboard focus tooltip supported")
		AssertTrue(src:find('"UpdateDetailsStats"', 1, true) ~= nil, "quality/stats refresh hooked")
		AssertTrue(src:find('"UpdateAllSlotAllocations"', 1, true) ~= nil, "slot allocation refresh hooked")
		AssertTrue(src:find('CONFIG_CHANGED', 1, true) ~= nil, "config changes refresh overlay")
	end)
end
