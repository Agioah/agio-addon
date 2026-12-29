-- Offline tests of the Shift bag totals on the item tooltip (Agio_Tooltips/Tooltips/ItemTooltip.lua): with Shift held
-- and units in the bags of the logged-in character, the market, minimum and vendor values are the totals (unit price x bag
-- units); without Shift, or with no bag units, they are the unit prices; a missing price stays the dash; a hidden line stays
-- hidden; only the bags of the logged-in character count (bank, other characters and the account are ignored); the client's
-- render with Shift pressed or released is what changes the values. The client (IsShiftKeyDown, C_Item, the price engine, the
-- registry key of the character, the inventory store) is a stand-in, restored afterwards. The preferences are written into
-- the saved table directly, so the configuration log and its events stay as the other tests left them. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Tooltip = Agio.MODULES.ItemTooltip

	local ITEM = 9301
	local ITEM_KEY = "i:" .. tostring(ITEM)
	local ME = "Tester-TestRealm"
	local OTHER = "Alt-TestRealm"
	local MARKET, MIN, VENDOR = 12345, 9000, 250 -- copper, unit prices
	local DASH = "—"
	local VALUE_KEYS = { "tooltipShowTypical", "tooltipShowLowest", "tooltipShowVendorSell" }
	local OTHER_LINE_KEYS = { "tooltipShowDemand", "tooltipShowStock", "tooltipShowMarketStock", "tooltipShowDisenchant" }
	local RAW_KEYS = {}
	for i = 1, #VALUE_KEYS do RAW_KEYS[#RAW_KEYS + 1] = VALUE_KEYS[i] end
	for i = 1, #OTHER_LINE_KEYS do RAW_KEYS[#RAW_KEYS + 1] = OTHER_LINE_KEYS[i] end

	local shift = false

	-- A tooltip stand-in with the calls the owner decorator makes (header, lines, the clear hook).
	local function FakeTooltip()
		local tip = { lines = {} }
		function tip:AddLine(text)
			self.lines[#self.lines + 1] = { left = text }
		end
		function tip:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
			self.lines[#self.lines + 1] = { left = left, right = right, lr = lr, lg = lg, lb = lb, rr = rr, rg = rg, rb = rb }
		end
		function tip:HookScript(name, fn)
			if name == "OnTooltipCleared" then
				self.onCleared = fn
			end
		end
		return tip
	end

	-- The client renders the owner tooltip: OnTooltipCleared runs, then the post-call builds the lines with the Shift state
	-- of that moment.
	local function Render(tip)
		if tip.onCleared then
			tip.onCleared(tip)
		end
		tip.lines = {}
		Tooltip.DecorateForTests(tip, { id = ITEM })
	end

	local function FindLine(lines, label)
		for i = 1, #lines do
			if lines[i].left == label then
				return lines[i]
			end
		end
		return nil
	end

	local function Label(key)
		return Agio.Strings.T("tooltip", key)
	end

	-- Installs the stand-ins from opts, runs fn, then restores every global, setting and store it touched.
	--   opts.shift    Shift held
	--   opts.prices   { market, lowest, vendor } unit prices (nil: no price)
	--   opts.bags     units in the bags of the logged-in character
	--   opts.bank     units in the bank of the logged-in character (live client count, bags and bank together)
	--   opts.other    units in the bags snapshot of another character
	--   opts.show     { market, lowest, vendorSell } preferences (default true)
	local function WithClient(opts, fn)
		opts = opts or {}
		if not Agio.db then
			Agio.Config.Init()
		end
		local prevShift, prevItemCount = _G.IsShiftKeyDown, _G.C_Item
		local prevGT, prevGetKey = _G.GameTooltip, Agio.Characters.GetCurrentKey
		local prevAuctionable = Agio.ItemInfo.IsAuctionable
		local prevPrice, prevReference = Agio.PriceEngine.GetPrice, Agio.PriceEngine.GetReference
		local prevVendor, prevDemand = Agio.PriceEngine.GetVendorInfo, Agio.PriceEngine.GetDemand
		local prevInventory = Agio.db.inventory
		local prevRaw = {}
		for i = 1, #RAW_KEYS do
			prevRaw[RAW_KEYS[i]] = Agio.db[RAW_KEYS[i]]
		end

		shift = opts.shift == true
		_G.IsShiftKeyDown = function() return shift end
		Agio.Characters.GetCurrentKey = function() return ME end
		Agio.ItemInfo.IsAuctionable = function() return true, nil end

		local prices = opts.prices or {}
		Agio.PriceEngine.GetPrice = function(key)
			if key ~= ITEM_KEY then
				return nil
			end
			return { typical = prices.typical, lowest = prices.lowest }
		end
		Agio.PriceEngine.GetVendorInfo = function(key)
			return { sell = (key == ITEM_KEY and prices.vendor) or 0, buy = 0 }
		end
		Agio.PriceEngine.GetDemand = function() return nil end

		local bags, bank = opts.bags or 0, opts.bank or 0
		_G.C_Item = {
			GetItemCount = function(id, includeBank)
				if id ~= ITEM then
					return 0
				end
				if includeBank then
					return bags + bank
				end
				return bags
			end,
		}

		-- The bags snapshot of another character: never read for the logged-in character's count.
		local chars = {}
		if opts.other and opts.other > 0 then
			chars[OTHER] = { ts = 0, sources = { bags = { ts = 0, complete = true, items = { [ITEM] = opts.other } } } }
		end
		Agio.db.inventory = { schema = 1, chars = chars }

		local show = opts.show or {}
		Agio.db.tooltipShowTypical = show.typical ~= false
		Agio.db.tooltipShowLowest = show.lowest ~= false
		Agio.db.tooltipShowVendorSell = show.vendorSell ~= false
		for i = 1, #OTHER_LINE_KEYS do
			Agio.db[OTHER_LINE_KEYS[i]] = false
		end

		local ok, err = pcall(fn)

		_G.IsShiftKeyDown, _G.C_Item = prevShift, prevItemCount
		_G.GameTooltip = prevGT
		Agio.Characters.GetCurrentKey = prevGetKey
		Agio.ItemInfo.IsAuctionable = prevAuctionable
		Agio.PriceEngine.GetPrice, Agio.PriceEngine.GetReference = prevPrice, prevReference
		Agio.PriceEngine.GetVendorInfo, Agio.PriceEngine.GetDemand = prevVendor, prevDemand
		Agio.db.inventory = prevInventory
		for i = 1, #RAW_KEYS do
			Agio.db[RAW_KEYS[i]] = prevRaw[RAW_KEYS[i]]
		end
		if not ok then
			error(err, 0)
		end
	end

	local FULL = { typical = MARKET, lowest = MIN, vendor = VENDOR }

	Test("Shift bag totals: with Shift and bag units the market, minimum and vendor values are the totals", function()
		WithClient({ shift = true, bags = 3, prices = FULL }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(#lines, 3, "exactly the three value lines: no bags line is added")
			AssertEq(FindLine(lines, Label("tip_market")).right, Agio.Money.Format(MARKET * 3), "market total")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN * 3), "minimum total")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR * 3), "vendor total")
		end)
	end)

	Test("Shift bag totals: without Shift the values are the unit prices, even with bag units", function()
		WithClient({ shift = false, bags = 3, prices = FULL }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(#lines, 3, "three value lines")
			AssertEq(FindLine(lines, Label("tip_market")).right, Agio.Money.Format(MARKET), "market is the unit price")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN), "minimum is the unit price")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR), "vendor is the unit price")
		end)
	end)

	Test("Shift bag totals: with Shift and no bag units the values are the unit prices", function()
		WithClient({ shift = true, bags = 0, bank = 5, prices = FULL }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(FindLine(lines, Label("tip_market")).right, Agio.Money.Format(MARKET), "market is the unit price (bank units do not count)")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN), "minimum is the unit price")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR), "vendor is the unit price")
		end)
	end)

	Test("Shift bag totals: a missing price stays the dash, the others are still totals", function()
		WithClient({ shift = true, bags = 3, prices = { lowest = MIN } }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(FindLine(lines, Label("tip_market")).right, DASH, "no market value (refTag is lowest) stays the dash")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN * 3), "minimum total")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, DASH, "no vendor value stays the dash")
		end)
		WithClient({ shift = true, bags = 3, prices = {} }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(#lines, 3, "the lines stay while their preference is on")
			for i = 1, #lines do
				AssertEq(lines[i].right, DASH, "every value without a price is the dash")
			end
		end)
	end)

	Test("Shift bag totals: a hidden preference stays hidden and the other values are totals", function()
		WithClient({ shift = true, bags = 3, prices = FULL, show = { typical = false } }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(#lines, 2, "the market line is hidden")
			AssertEq(FindLine(lines, Label("tip_market")), nil, "no market line")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN * 3), "minimum total")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR * 3), "vendor total")
		end)
		WithClient({ shift = true, bags = 3, prices = FULL, show = { lowest = false, vendorSell = false } }, function()
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(#lines, 1, "only the market line")
			AssertEq(lines[1].right, Agio.Money.Format(MARKET * 3), "market total")
		end)
	end)

	Test("Shift bag totals: only the bags of the logged-in character count (bank and other characters are ignored)", function()
		WithClient({ shift = true, bags = 3, bank = 5, other = 9, prices = FULL }, function()
			local count = Agio.Inventory.GetCount(ITEM_KEY, { scope = "character", sources = { "bags" } })
			AssertEq(count, 3, "the bags source of the logged-in character is 3 units")
			local lines = Tooltip.BuildLines(ITEM)
			AssertEq(FindLine(lines, Label("tip_market")).right, Agio.Money.Format(MARKET * 3), "market total uses 3 units")
			AssertEq(FindLine(lines, Label("tip_min_today")).right, Agio.Money.Format(MIN * 3), "minimum total uses 3 units")
			AssertEq(FindLine(lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR * 3), "vendor total uses 3 units")
		end)
	end)

	Test("Shift bag totals: the client render with Shift pressed or released changes the values", function()
		WithClient({ shift = false, bags = 2, prices = FULL }, function()
			local tip = FakeTooltip()
			_G.GameTooltip = tip
			Render(tip)
			AssertEq(FindLine(tip.lines, Label("tip_market")).right, Agio.Money.Format(MARKET), "no Shift: unit price")
			shift = true
			Render(tip)
			AssertEq(FindLine(tip.lines, Label("tip_market")).right, Agio.Money.Format(MARKET * 2), "Shift render: total")
			AssertEq(FindLine(tip.lines, Label("tip_vendor_sell")).right, Agio.Money.Format(VENDOR * 2), "Shift render: vendor total")
			shift = false
			Render(tip)
			AssertEq(FindLine(tip.lines, Label("tip_market")).right, Agio.Money.Format(MARKET), "Shift released: unit price")
		end)
	end)
end
