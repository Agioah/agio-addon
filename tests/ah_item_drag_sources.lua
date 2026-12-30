-- Source guards of the Auction House drag sources and of the browse answer routing. The views are read as text (like the
-- other guard tests); the core Agio.UI.ItemDrag service is not loaded here. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_item_drag_sources.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end

	-- The text from `startMark` up to (not including) the next `endMark` after it; nil when a mark is missing.
	local function Between(src, startMark, endMark)
		local s = src:find(startMark, 1, true)
		if not s then return nil end
		local e = src:find(endMark, s + #startMark, true)
		return src:sub(s, (e or (#src + 1)) - 1)
	end

	local BUY = "Agio_AH/UI/BuyView.lua"
	local SNIPER = "Agio_AH/UI/SniperView.lua"

	Test("Item drag sources: the Buy item rows bind the core ItemDrag service once, in CreateItemRow", function()
		local buy = ReadSource(BUY)
		local body = Between(buy, "local function CreateItemRow(slot)", "local function ItemsEmptyText(")
		AssertTrue(body ~= nil, "CreateItemRow is found")
		AssertTrue(body:find("Agio.UI.ItemDrag.BindSource(btn,", 1, true) ~= nil, "each item row is bound as a drag source")
		AssertTrue(body:find("ItemID(self._item)", 1, true) ~= nil, "the row's item id is read from the row's item at drag time")
		AssertTrue(body:find('{ kind = "ah" }', 1, true) ~= nil, "the source is the Auction House")
	end)

	Test("Item drag sources: the Buy offer rows bind the selected item, in the pooled row creation of RenderOffers", function()
		local buy = ReadSource(BUY)
		local body = Between(buy, "RenderOffers = function()", "offerRows[slot] = row")
		AssertTrue(body ~= nil, "the offer row creation in RenderOffers is found")
		AssertTrue(body:find("Agio.UI.ItemDrag.BindSource(row,", 1, true) ~= nil, "each offer row is bound as a drag source")
		AssertTrue(body:find("ItemID(selectedItem)", 1, true) ~= nil, "an offer row drags the selected item's id")
	end)

	Test("Item drag sources: both views bind the core ItemDrag service directly, with no copy of its helpers", function()
		for _, pair in ipairs({ { "BuyView", ReadSource(BUY) }, { "SniperView", ReadSource(SNIPER) } }) do
			local name, src = pair[1], pair[2]
			AssertEq(src:find("BindItemDragSource", 1, true), nil, name .. " has no local bind wrapper")
			AssertEq(src:find("_itemDragBound", 1, true), nil, name .. " keeps no flag: ItemDrag.BindSource rebinds in place")
			AssertEq(src:find("local function JustDragged", 1, true), nil, name .. " has no local just-dragged copy")
			AssertTrue(src:find("Agio.UI.ItemDrag.BindSource(", 1, true) ~= nil, name .. " calls Agio.UI.ItemDrag.BindSource")
		end
	end)

	Test("Item drag sources: the Sniper result and child rows bind the group's item, in EnsureResultRow", function()
		local sniper = ReadSource(SNIPER)
		local body = Between(sniper, "local function EnsureResultRow(slot)", "RenderResults = function()")
		AssertTrue(body ~= nil, "EnsureResultRow is found")
		AssertTrue(body:find("Agio.UI.ItemDrag.BindSource(row,", 1, true) ~= nil, "the pooled result row is bound as a drag source")
		AssertTrue(body:find("button._group", 1, true) ~= nil, "the drag reads the row's group")
		AssertTrue(body:find("tonumber(g.itemID)", 1, true) ~= nil, "the item id is the group's item id")
		local render = Between(sniper, "RenderResults = function()", "SyncControls = function()")
		AssertTrue(render ~= nil, "RenderResults is found")
		AssertTrue(render:find("row._isChild = true", 1, true) ~= nil, "the child rows are drawn by RenderResults")
		AssertTrue(render:find("row._group = g", 1, true) ~= nil, "child rows keep their group, so the same binding drags their item")
		local bindCount = 0
		for _ in sniper:gmatch("Agio%.UI%.ItemDrag%.BindSource%(") do bindCount = bindCount + 1 end
		-- The pooled row and its icon-and-name overlay: a child row binding of its own would hook the drag scripts twice.
		AssertEq(bindCount, 2, "SniperView binds its pooled row and its overlay once each")
	end)

	Test("Item drag sources: the Buy item row's icon-and-name overlay is a drag source reading the row's item", function()
		local buy = ReadSource(BUY)
		local body = Between(buy, "local function CreateItemRow(slot)", "local function ItemsEmptyText(")
		AssertTrue(body ~= nil, "CreateItemRow is found")
		local overlay = Between(body, 'btn._tipHit:SetScript("OnMouseUp"', "btn._price = ")
		AssertTrue(overlay ~= nil, "the overlay's scripts are found")
		AssertTrue(overlay:find("Agio.UI.ItemDrag.BindSource(btn._tipHit,", 1, true) ~= nil, "the overlay is bound as a drag source")
		AssertTrue(overlay:find("ItemID(btn._item)", 1, true) ~= nil, "the overlay drags the item of its row")
		AssertTrue(overlay:find('{ kind = "ah" }', 1, true) ~= nil, "the overlay's source is the Auction House")
	end)

	Test("Item drag sources: the Sniper overlay is a drag source of the row's group, child rows included", function()
		local sniper = ReadSource(SNIPER)
		local body = Between(sniper, "local function EnsureResultRow(slot)", "RenderResults = function()")
		AssertTrue(body ~= nil, "EnsureResultRow is found")
		AssertTrue(body:find("Agio.UI.ItemDrag.BindSource(row._tipHit,", 1, true) ~= nil, "the overlay is bound as a drag source")
		AssertTrue(body:find("GroupItemDrag(row)", 1, true) ~= nil, "the overlay drags the row's group item")
		AssertTrue(body:find("tonumber(g.itemID)", 1, true) ~= nil, "the item id is the group's item id")
	end)

	Test("Item drag sources: a mouse-up that ends a drag never selects a row, in the Buy and Sniper overlays", function()
		for _, pair in ipairs({ { "BuyView", ReadSource(BUY) }, { "SniperView", ReadSource(SNIPER) } }) do
			local name, src = pair[1], pair[2]
			AssertTrue(src:find("Agio.UI.ItemDrag.JustDragged()", 1, true) ~= nil, name .. " asks the core whether a drag is on or just ended")
		end
		local buy = ReadSource(BUY)
		local up = Between(buy, 'btn._tipHit:SetScript("OnMouseUp"', "Agio.UI.ItemDrag.BindSource(btn._tipHit,")
		AssertTrue(up ~= nil and up:find("and not Agio.UI.ItemDrag.JustDragged() then", 1, true) ~= nil, "the Buy overlay's mouse-up checks it")
		local sniper = ReadSource(SNIPER)
		local sup = Between(sniper, 'row._tipHit:SetScript("OnMouseUp"', "row._view = CreateFrame")
		AssertTrue(sup ~= nil and sup:find("and not Agio.UI.ItemDrag.JustDragged() then", 1, true) ~= nil, "the Sniper overlay's mouse-up checks it")
	end)

	Test("Item drag sources: the favorite star and the hide icon of a Buy row are never drag sources", function()
		local buy = ReadSource(BUY)
		AssertEq(buy:find("Agio.UI.ItemDrag.BindSource(btn._favBtn", 1, true), nil, "the star stays a click-only control")
		AssertEq(buy:find("Agio.UI.ItemDrag.BindSource(btn._hideBtn", 1, true), nil, "the hide icon stays a click-only control")
		AssertEq(buy:find("ItemDrag.BindSource(btn._favBtn", 1, true), nil, "the star is not bound directly either")
	end)

	Test("Item drag sources: the browse answer goes to PriceRefresh.Dispatch before it can become the Categories list", function()
		local buy = ReadSource(BUY)
		local body = Between(buy, "local function HandleBrowseResults()", "local function HandleSearchResults()")
		AssertTrue(body ~= nil, "HandleBrowseResults is found")
		AssertTrue(body:find("local now = _G.GetTime and _G.GetTime() or nil", 1, true) ~= nil, "the clock is read once for the frame")
		local dispatch = body:find("Agio.MODULES.PriceRefresh.Dispatch(fresh, now)", 1, true)
		AssertTrue(dispatch ~= nil, "the answer is offered to PriceRefresh.Dispatch(fresh, now)")
		AssertTrue(body:find("if taken then return end", 1, true) ~= nil,
			"a taken answer ends the handler")
		AssertTrue(body:find("taken = refresh.Answer(fresh)", 1, true) ~= nil,
			"without Dispatch the view's own run still answers first")
		local takePageCond = body:find("not N.PriceRefreshRunning()", 1, true)
		local takePage = body:find("N.TakePage()", 1, true)
		AssertTrue(takePageCond ~= nil and takePage ~= nil and takePageCond < takePage,
			"N.TakePage() runs only when no price refresh is running")
		local mark = body:find("MarkMarket(fresh[i])", 1, true)
		AssertTrue(mark ~= nil and dispatch < mark, "Dispatch runs before the market marks of the Categories list")
	end)

	Test("Item drag sources: neither view touches the game cursor item (bag items are never dragged)", function()
		for _, pair in ipairs({ { "BuyView", ReadSource(BUY) }, { "SniperView", ReadSource(SNIPER) } }) do
			local name, src = pair[1], pair[2]
			AssertEq(src:find("GetCursorInfo", 1, true), nil, name .. " never reads GetCursorInfo")
			AssertEq(src:find("PickupItem", 1, true), nil, name .. " never calls PickupItem")
		end
	end)
end
