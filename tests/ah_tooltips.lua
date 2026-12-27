-- Offline tests for the unified Auction House item tooltips:
-- Agio_AH delegates every item hover to Agio.Kit.ShowItemTooltip, so TooltipDataProcessor
-- (Agio_Tooltips) decorates the tooltip with exactly the Configuración -> Tooltips lines,
-- and no window keeps a parallel price tooltip. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Kit = Agio.Kit
	local Tooltip = Agio.MODULES.ItemTooltip

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	local function NewFakeTooltip()
		local tip = { shown = false, calls = {} }
		function tip:SetOwner(owner, anchor)
			self.calls[#self.calls + 1] = "owner"
			self.owner = owner
			self.anchor = anchor
		end
		function tip:SetHyperlink(link)
			self.calls[#self.calls + 1] = "link"
			self.link = link
		end
		function tip:SetBagItem(bag, slot)
			self.calls[#self.calls + 1] = "bag"
			self.bag, self.slot = bag, slot
		end
		function tip:SetItemByID(id)
			self.calls[#self.calls + 1] = "itemID"
			self.itemID = id
		end
		function tip:Show()
			self.calls[#self.calls + 1] = "show"
			self.shown = true
		end
		function tip:Hide()
			self.calls[#self.calls + 1] = "hide"
			self.shown = false
		end
		return tip
	end

	Test("Kit.ShowItemTooltip: link, bag item and uncached fallback go through the client tooltip", function()
		local prev = _G.GameTooltip
		local tip = NewFakeTooltip()
		_G.GameTooltip = tip
		local owner = {}

		local link = "|cff9d9d9d|Hitem:2589::::::::2::::|h[Lino]|h|r"
		AssertEq(Kit.ShowItemTooltip(owner, { link = link }), true, "a link is shown")
		AssertEq(tip.calls[1], "owner", "SetOwner is always first")
		AssertEq(tip.anchor, "ANCHOR_RIGHT", "tooltip anchored to the row")
		AssertEq(tip.calls[2], "link", "SetHyperlink is used for the item link")
		AssertEq(tip.link, link, "the exact link is forwarded")

		tip = NewFakeTooltip()
		_G.GameTooltip = tip
		AssertEq(Kit.ShowItemTooltip(owner, { bag = 0, slot = 3, itemID = 2589 }), true, "a bag item is shown")
		AssertEq(tip.calls[2], "bag", "SetBagItem gives the full bag context")
		AssertEq(tip.bag, 0, "bag index")
		AssertEq(tip.slot, 3, "bag slot")

		tip = NewFakeTooltip()
		_G.GameTooltip = tip
		AssertEq(Kit.ShowItemTooltip(owner, { itemID = 13468 }), true, "an uncached item still opens a tooltip")
		AssertEq(tip.calls[2], "itemID", "SetItemByID is the safe fallback")
		AssertEq(tip.itemID, 13468, "item id forwarded")

		AssertEq(Kit.ShowItemTooltip(owner, {}), false, "no data, no tooltip")

		Kit.HideItemTooltip()
		AssertEq(tip.shown, false, "HideItemTooltip closes it")
		_G.GameTooltip = prev
	end)

	Test("ItemTooltip: market, minimum, demand, stock and NPC lines follow Configuración -> Tooltips", function()
		local H = Agio.History365
		_G.AgioHistoryStore = nil
		H.ResetLRU()
		local id = 990001
		local key = "i:" .. tostring(id)
		local today = H.TodayKey()
		H.RecordSnapshot(key, 5000, 6000, 5500, today)
		Agio.Accounting.ResetForTests()
		Agio.Accounting.RecordBuy(key, "Objeto de prueba", 2, 8000)
		Agio.Config.Init()

		local function Labels()
			local lines = Tooltip.BuildLines(id)
			local map = {}
			for i = 1, #lines do
				map[lines[i].left] = lines[i].right
			end
			return map, lines
		end

		local map, lines = Labels()
		AssertTrue(map["Precio de mercado"] ~= nil, "market line is shown by default")
		AssertTrue(map["Mínimo hoy en subasta"] ~= nil, "today's price line is shown by default")
		AssertTrue(lines[1].left == "Precio de mercado", "the default order starts with market")

		Agio.Config.Set("tooltipShowTypical", false)
		map = Labels()
		AssertTrue(map["Precio de mercado"] == nil, "turning market off removes exactly that line")
		AssertTrue(map["Mínimo hoy en subasta"] ~= nil, "the other lines are untouched")
		Agio.Config.Set("tooltipShowTypical", true)

		Agio.Config.Set("tooltipShowLowest", false)
		map = Labels()
		AssertTrue(map["Mínimo hoy en subasta"] == nil, "today's price line can be disabled")
		Agio.Config.Set("tooltipShowLowest", true)

		Agio.Config.SetTooltipLineOrder({ "lowest", "typical" })
		local ordered = Tooltip.BuildLines(id)
		AssertTrue(ordered[1].left == "Mínimo hoy en subasta", "the configured order is respected")
		Agio.Config.ResetTooltipLines()
	end)

	Test("Tooltip never shows the purchase cost, while accounting still returns the average cost of the item", function()
		local id = 990001
		TestPricebook.Set(TestAddonNs, { [990001] = { salesPerDay = 12 } }) -- a demand, so the demand line is one of the five
		local stats = Agio.Accounting.GetItemStats("i:" .. tostring(id))
		AssertEq(stats and stats.avgCost, 4000, "accounting still stores the average purchase cost: 8000 over 2 units")
		Agio.Config.ResetTooltipLines()
		local lines = Tooltip.BuildLines(id)
		AssertEq(#lines, 5, "every line is on by default: the five lines of the tooltip, without a purchase cost line")
		for i = 1, #lines do
			AssertTrue(lines[i].left ~= "Costo de compra" and lines[i].left ~= "Purchase cost", "the purchase cost line is never shown: " .. tostring(lines[i].left))
		end
	end)

	Test("Kit pending button: dots animate from one shared OnUpdate and the plain label returns", function()
		local label = { text = "Comprar" }
		function label:SetText(value)
			self.text = tostring(value or "")
		end
		local btn = { _label = label, _defaultLabel = "Comprar", scripts = {} }
		function btn:SetScript(event, fn)
			self.scripts[event] = fn
		end

		Kit.StartButtonWait(btn)
		AssertEq(label.text, ".", "waiting starts with one dot")
		AssertTrue(btn.scripts.OnUpdate ~= nil, "the shared OnUpdate is installed")
		btn.scripts.OnUpdate(btn, 0.36)
		AssertEq(label.text, "..", "second tick adds a dot")
		btn.scripts.OnUpdate(btn, 0.36)
		AssertEq(label.text, "...", "third tick adds the third dot")
		btn.scripts.OnUpdate(btn, 0.36)
		AssertEq(label.text, ".", "and the cycle restarts without a number")
		AssertTrue(Kit.IsButtonWaiting(btn), "the button reports it is waiting")

		Kit.StopButtonWait(btn)
		AssertEq(label.text, "Comprar", "the static default label is restored")
		AssertEq(btn.scripts.OnUpdate, nil, "the OnUpdate is removed")
		AssertEq(Kit.IsButtonWaiting(btn), false, "no longer waiting")

		Kit.StartButtonWait(btn)
		Kit.StopButtonWait(btn, "Confirmar")
		AssertEq(label.text, "Confirmar", "the confirm label is restored with no numbers")
	end)

	Test("SideChartPanel: the item icon resolves through the shared core chain, never C_Item.GetItemIcon", function()
		local panel = ReadSource("Agio_AH/UI/SideChartPanel.lua")
		local core = ReadSource("Agio/Core/ItemInfo.lua")
		AssertTrue(panel:find("IconCandidates", 1, true) ~= nil, "the panel delegates to Agio.ItemInfo")
		AssertTrue(core:find("function ItemInfo.IconCandidates", 1, true) ~= nil, "the core owns the chain")
		AssertTrue(core:find("icon.byID", 1, true) ~= nil, "C_Item.GetItemIconByID is part of the chain")
		AssertTrue(core:find("icon.instant", 1, true) ~= nil, "GetItemInfoInstant is the last client source")
		AssertEq(panel:find("item.iconCItem", 1, true), nil, "C_Item.GetItemIcon(itemID) is never called")
	end)

	Test("Native Blizzard expand/collapse and checkboxes are never hooked or restyled", function()
		local native = ReadSource("Agio/Adapters/NativePanels.lua")
		local themeFiles = { "Agio/UI/Theme/Frames.lua", "Agio/UI/Theme/Paint.lua", "Agio/UI/Theme/Shell.lua" }
		for _, needle in ipairs({ "ExpandableFilterButton", "UICheckButton", "CheckButton", "SetChecked", "AuctionHouseFrame:HookScript" }) do
			AssertEq(native:find(needle, 1, true), nil, "NativePanels touches " .. needle)
			for _, path in ipairs(themeFiles) do
				AssertEq(ReadSource(path):find(needle, 1, true), nil, path .. " touches " .. needle)
			end
		end
	end)

	Test("AH windows: every item hover delegates to the shared tooltip, no parallel price lines", function()
		local files = {
			"Agio_AH/UI/BuyView.lua",
			"Agio_AH/UI/SellView.lua",
			"Agio_AH/UI/AuctionsView.lua",
			"Agio_AH/UI/SniperView.lua",
			"Agio_AH/UI/SideChartPanel.lua",
		}
		for i = 1, #files do
			local src = ReadSource(files[i])
			AssertTrue(src:find("ShowItemTooltip", 1, true) ~= nil, files[i] .. " delegates the item tooltip")
			AssertTrue(src:find("SetHyperlink", 1, true) == nil, files[i] .. " has no manual tooltip path")
			AssertTrue(src:find("SetItemByID", 1, true) == nil, files[i] .. " has no manual fallback path")
			AssertTrue(src:find("tooltipShow", 1, true) == nil, files[i] .. " never reads tooltip preferences itself")
			AssertTrue(src:find('AddLine("Mercado"', 1, true) == nil, files[i] .. " adds no duplicate market line")
			AssertTrue(src:find('AddLine("Mínimo', 1, true) == nil, files[i] .. " adds no duplicate minimum line")
			AssertTrue(src:find('AddLine("Histórico', 1, true) == nil, files[i] .. " adds no duplicate history line")
			AssertTrue(src:find('AddLine("Demanda', 1, true) == nil, files[i] .. " adds no duplicate demand line")
			AssertTrue(src:find('AddLine("Venta a NPC', 1, true) == nil, files[i] .. " adds no duplicate vendor line")
		end
		-- The shared decorator is the only place that appends price lines.
		local tipSrc = ReadSource("Agio_Tooltips/Tooltips/ItemTooltip.lua")
		AssertTrue(tipSrc:find("AddTooltipPostCall", 1, true) ~= nil, "TooltipDataProcessor post-call is registered")
		AssertTrue(tipSrc:find("tooltipShowTypical", 1, true) ~= nil, "the decorator reads the tooltip preferences")
		AssertTrue(tipSrc:find("GameTooltip.Hide =", 1, true) == nil, "GameTooltip.Hide is never wrapped")
		AssertTrue(tipSrc:find("function GameTooltip.Hide", 1, true) == nil, "GameTooltip.Hide is never replaced")
	end)
end
