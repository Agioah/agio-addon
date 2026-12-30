-- Offline tests for the horizontal scroll of the Buy offer grid (OfferColumns.ComputeGridLayout): the shared room
-- while every column fits, and the pinned first column with the other columns at their natural widths when they
-- do not. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local OC = Agio.MODULES.OfferColumns
	local PAD = 10 -- the padding of a cell, on each side of its content (the prototype's table cells)

	Test("Offer grid hscroll: while every column fits they share the spare room, and nothing scrolls", function()
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(900, function() return 40 end, 92)
		AssertTrue(grid.plan.fits, "every column fits at 900 px")
		AssertEq(#grid.layout, #OC.GetVisible(), "one rect per visible column")
		AssertEq(grid.plan.maxOffset, 0, "nothing to scroll")
		for i = 1, #grid.layout do
			AssertTrue(grid.layout[i].width >= 40, "no column is under its natural width")
		end
		AssertEq(grid.viewLeft, grid.layout[2].x - PAD, "the scrolling view starts at the cell of the second column")
	end)

	Test("Offer grid hscroll: a narrow grid pins the first column and scrolls the others at their natural widths", function()
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(300, function() return 90 end, 92)
		AssertTrue(not grid.plan.fits, "the columns do not fit at 300 px")
		AssertEq(grid.layout[1].x, PAD, "the first column stays at the left edge")
		AssertEq(grid.layout[1].width, 90, "the first column keeps its natural width")
		AssertEq(grid.layout[2].width, 90, "a scrolling column keeps its natural width")
		AssertEq(grid.viewLeft, 90 + 2 * PAD, "the view starts after the cell of the pinned column")
		AssertTrue(grid.plan.maxOffset > 0, "there is something to scroll")
	end)

	Test("Offer grid hscroll: the buy column is the last column and sits at the right end while everything fits", function()
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(900, function() return 40 end, 92)
		local last = grid.layout[#grid.layout]
		AssertEq(grid.actionRightX, 900 - PAD - 92, "a right-aligned button ends at the padding of the right edge")
		AssertTrue(grid.actionX <= grid.actionRightX, "the buy cell is at the right end")
		AssertEq(last.x + last.width + 2 * PAD, grid.actionX, "the buy cell follows the last data column")
		AssertEq(grid.rightPad, 0, "the clipped view ends at the right edge, with no reserved band")
	end)

	Test("Offer grid hscroll: the buy column counts in the scroll width and follows the last data column", function()
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(300, function() return 90 end, 92)
		local dataCols = #OC.GetVisible()
		AssertEq(grid.scrollW, (dataCols - 1) * (90 + 2 * PAD) + 92 + 2 * PAD, "scroll width: the other columns, then the buy column")
		AssertEq(grid.actionX, grid.viewLeft + (dataCols - 1) * (90 + 2 * PAD) + PAD, "the buy column follows the last data column")
	end)

	Test("Offer grid hscroll: a narrow grid scrolls the buy column out, then reveals it whole at the end", function()
		local GridHScroll = Agio.UI.GridHScroll
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(300, function() return 90 end, 92)
		local plan = grid.plan
		AssertTrue(not plan.fits, "the columns do not fit at 300 px")
		AssertTrue(GridHScroll.CellX(grid.actionX, grid.viewLeft, 0) >= plan.viewW, "at the start the buy button is beyond the view")
		local atEnd = GridHScroll.CellX(grid.actionX, grid.viewLeft, plan.maxOffset)
		AssertTrue(atEnd >= 0 and atEnd + 92 <= plan.viewW, "at the end of the scroll the whole buy button is inside the view")
	end)

	Test("Offer grid hscroll: the buy button can stop half visible at the edge of the view", function()
		local GridHScroll = Agio.UI.GridHScroll
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(300, function() return 90 end, 92)
		local plan = grid.plan
		local x = GridHScroll.CellX(grid.actionX, grid.viewLeft, plan.maxOffset - (46 + PAD))
		AssertEq(x, plan.viewW - 46, "46 px of the 92 px button are inside the view")
		AssertTrue(x < plan.viewW and x + 92 > plan.viewW, "the button is clipped by the view edge")
	end)

	Test("Owned auctions hscroll: the columns scroll through the shared GridHScroll, Shift + wheel too, Cancelar stays pinned", function()
		local fh = assert(io.open("Agio_AH/UI/AuctionsView.lua", "r"), "cannot open AuctionsView.lua")
		local auctions = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		AssertTrue(auctions:find("GridHScroll.CellX(", 1, true) ~= nil, "cells move with GridHScroll.CellX")
		AssertTrue(auctions:find("GridHScroll.CreateBar(root", 1, true) ~= nil, "the bar comes from GridHScroll.CreateBar")
		AssertTrue(auctions:find("IsShiftKeyDown", 1, true) ~= nil, "Shift + wheel scrolls the columns")
		AssertTrue(auctions:find("row._view", 1, true) ~= nil, "the row cells sit in a clipped view")
		AssertTrue(auctions:find('row._cancel:SetPoint("RIGHT", -8, 0)', 1, true) ~= nil, "the Cancelar button stays pinned at the right")
	end)

	Test("Sniper hscroll: the result columns scroll through the shared GridHScroll, Shift + wheel too, the Buy button stays pinned", function()
		local fh = assert(io.open("Agio_AH/UI/SniperView.lua", "r"), "cannot open SniperView.lua")
		local sniper = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		AssertTrue(sniper:find("GridHScroll.CellX(", 1, true) ~= nil, "cells move with GridHScroll.CellX")
		AssertTrue(sniper:find("GridHScroll.CreateBar(center", 1, true) ~= nil, "the bar comes from GridHScroll.CreateBar")
		AssertTrue(sniper:find("IsShiftKeyDown", 1, true) ~= nil, "Shift + wheel scrolls the columns")
		AssertTrue(sniper:find("row._view", 1, true) ~= nil, "the row cells sit in a clipped view")
		AssertTrue(sniper:find("CreateBuyButton(row._view, 64, SMALL_BTN_H)", 1, true) ~= nil, "the Buy button is a cell of the clipped view")
		AssertTrue(sniper:find("GridHScroll.CellX(buyX, viewLeft, resultHScroll)", 1, true) ~= nil, "the Buy button scrolls as the last column")
		AssertTrue(sniper:find('row._buy:SetPoint("RIGHT"', 1, true) == nil, "the Buy button is no longer pinned to the row's right edge")
		AssertTrue(sniper:find("(listBox:GetWidth() or 460) + resultRowsPad", 1, true) ~= nil, "the layout width is the real row width")
		AssertTrue(sniper:find('Agio.Kit.LabelsWidth({ Text("sniper_view") }, 44)', 1, true) ~= nil, "the Buy / View column takes the width of the View label too")
		AssertTrue(sniper:find("local shift = math.min(0, (w - rightPad - buyW - MIN_COLUMN_GAP)", 1, true) ~= nil, "the price and profit columns end before the Buy / View column, in every language")
		AssertTrue(sniper:find("local iconOnly = room > 0 and pair > room", 1, true) ~= nil, "Clear becomes its icon only when the pair of Start and Clear does not fit the card")
		AssertTrue(sniper:find('Theme.Button.CreateIcon(cfgCard, "trash", clearIconOpts)', 1, true) ~= nil, "the icon-only Clear is an icon button of the addon, its text is the tooltip")
	end)

	Test("Offer grid hscroll: a scroll bar takes its width from the row, and the buy cell keeps its padding", function()
		OC.ResetForTests()
		for _, width in ipairs({ 760, 754 }) do
			local grid = OC.ComputeGridLayout(width, function() return 40 end, 92)
			AssertTrue(grid.plan.fits, "the grid fits at " .. width)
			AssertEq(width - (grid.actionRightX + 92), PAD, "the buy cell keeps its padding at " .. width)
		end
	end)

	Test("Offer grid hscroll: scrolled to the end, the buy button ends at the padding of the view", function()
		local GridHScroll = Agio.UI.GridHScroll
		OC.ResetForTests()
		local grid = OC.ComputeGridLayout(300, function() return 90 end, 92)
		AssertEq(grid.rightPad, 0, "the view ends at the row edge")
		local atEnd = GridHScroll.CellX(grid.actionX, grid.viewLeft, grid.plan.maxOffset)
		AssertEq(grid.plan.viewW - (atEnd + 92), PAD, "at the end the whole button is inside the view, at its padding")
	end)

	Test("Buy offers and Sell competition: the Buy button is the last scrolling column, no pinned band", function()
		local function Read(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local src = (fh:read("*a"):gsub(string.char(13), ""))
			fh:close()
			return src
		end
		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(buy:find("OfferColumns.ComputeGridLayout(w, MeasureOfferColumn, buyW)", 1, true) ~= nil,
			"the buy width is part of the grid layout")
		AssertTrue(buy:find("CreateBuyButton(row._view, 0, 24)", 1, true) ~= nil, "the row button is a cell of the clipped view")
		AssertTrue(buy:find("GridHScroll.CellX(grid.actionX, grid.viewLeft, offerHScroll)", 1, true) ~= nil,
			"the row button scrolls with GridHScroll.CellX")
		AssertTrue(buy:find("OFFER_RESERVE", 1, true) == nil, "no reserved band on the Buy offers grid")
		AssertTrue(buy:find("(hasScroll and OFFER_SCROLL_W or 0)", 1, true) ~= nil, "the layout width is the real row width")
		AssertTrue(buy:find('row._buy:SetPoint("RIGHT"', 1, true) == nil, "the row button is not pinned to the right edge")

		local sell = Read("Agio_AH/UI/SellView.lua")
		AssertTrue(sell:find("OfferColumns.ComputeGridLayout(w, MeasureCompColumn, buyW)", 1, true) ~= nil,
			"the buy width is part of the grid layout")
		AssertTrue(sell:find("CreateBuyButton(row._view, 0, 24)", 1, true) ~= nil, "the row button is a cell of the clipped view")
		AssertTrue(sell:find("GridHScroll.CellX(grid.actionX, grid.viewLeft, compHScroll)", 1, true) ~= nil,
			"the row button scrolls with GridHScroll.CellX")
		AssertTrue(sell:find("buyW + 12", 1, true) == nil, "no reserved band on the Sell competition grid")
		AssertTrue(sell:find("(hasScroll and SCROLL_W or 0)", 1, true) ~= nil, "the layout width is the real row width")
		AssertTrue(sell:find('row._buy:SetPoint("RIGHT"', 1, true) == nil, "the row button is not pinned to the right edge")
	end)
end
