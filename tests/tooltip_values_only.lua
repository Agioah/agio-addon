-- Guard for the item tooltip rule (docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Tooltips"): the tooltip shows values only.
-- Every line is a label and one value, a line with no value shows the dash, and the decorator adds no text line other
-- than its header (no notes, hints, warnings or status text). Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Tooltip = Agio.MODULES.ItemTooltip
	local DASH = "—"
	local UNKNOWN_ID = 9123457 -- no price, no sale, no vendor price and no stock: every line has no value
	local TOGGLES = {
		"tooltipShowTypical", "tooltipShowLowest", "tooltipShowDemand", "tooltipShowStock",
		"tooltipShowMarketStock", "tooltipShowVendorSell",
	}
	local LABEL_KEYS = { "tip_market", "tip_min_today", "tip_demand", "tip_stock", "tip_market_stock", "tip_vendor_sell" }

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	local function CountPlain(src, needle)
		local count, from = 0, 1
		while true do
			local s, e = src:find(needle, from, true)
			if not s then
				return count
			end
			count = count + 1
			from = e + 1
		end
	end

	-- Runs fn with the client locale replaced (Strings.Lang reads GetLocale on every call).
	local function WithLocale(locale, fn)
		local prev = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = prev
		if not ok then
			error(err, 0)
		end
	end

	-- Every line on, in the default order; returns the previous values so the caller can restore them.
	local function AllLinesOn()
		local prev = {}
		for _, key in ipairs(TOGGLES) do
			prev[key] = Agio.Config.Get(key)
			Agio.Config.Set(key, true)
		end
		Agio.Config.ResetTooltipLines()
		return prev
	end

	local function Restore(prev)
		for key, value in pairs(prev) do
			Agio.Config.Set(key, value)
		end
	end

	local function LabelsFor(locale)
		local set = {}
		for _, key in ipairs(LABEL_KEYS) do
			set[Agio.Strings.T("tooltip", key)] = true
		end
		return set
	end

	Test("Tooltip values only: every line is a label and one value, and an empty value is the dash", function()
		for _, locale in ipairs({ "esES", "enUS" }) do
			WithLocale(locale, function()
				local prev = AllLinesOn()
				local lines = Tooltip.BuildLines(UNKNOWN_ID)
				Restore(prev)

				-- The demand line is shown without a demand too (prototype tooltip.js): every enabled line is shown, and each
				-- one without a value shows the dash.
				AssertEq(#lines, #LABEL_KEYS, locale .. ": every enabled line is shown, the demand line included")
				local labels = LabelsFor(locale)
				for i = 1, #lines do
					local l = lines[i]
					AssertTrue(type(l.left) == "string" and labels[l.left] == true, locale .. ": the label is a known line label: " .. tostring(l.left))
					AssertEq(l.right, DASH, locale .. ": a line without a value shows the dash (" .. tostring(l.left) .. ")")
				end
			end)
		end
	end)

	Test("Tooltip demand line: always shown, the dash without a demand and the price engine's daily units with one", function()
		local DEMAND_ID = 9123458 -- a sample demand of 12 units a day in the pricebook fixture
		WithLocale("esES", function()
			local prev = AllLinesOn()
			local withoutDemand = Tooltip.BuildLines(UNKNOWN_ID)
			TestPricebook.Set(TestAddonNs, { [DEMAND_ID] = { salesPerDay = 12 } })
			local withDemand = Tooltip.BuildLines(DEMAND_ID)
			Restore(prev)

			local demandLabel = Agio.Strings.T("tooltip", "tip_demand")
			local function DemandValue(lines)
				for i = 1, #lines do
					if lines[i].left == demandLabel then return lines[i].right end
				end
				return "<missing>"
			end
			AssertEq(DemandValue(withoutDemand), DASH, "without a demand the line is shown with the dash")
			AssertEq(DemandValue(withDemand), Agio.PriceEngine.FormatDemandDaily(12), "with a demand the line shows the daily units")
			AssertTrue(DemandValue(withDemand) ~= DASH, "the demand value is not the dash when the item sells")
		end)
	end)

	Test("Tooltip values only: a line without a value stays while its preference is on, and a turned-off line is removed", function()
		WithLocale("esES", function()
			local prev = AllLinesOn()
			Agio.Config.Set("tooltipShowDemand", false)
			local lines = Tooltip.BuildLines(UNKNOWN_ID)
			Restore(prev)
			AssertEq(#lines, #LABEL_KEYS - 1, "only the line whose preference is off is removed")
			for i = 1, #lines do
				AssertTrue(lines[i].left ~= Agio.Strings.T("tooltip", "tip_demand"), "the demand line is off")
			end
		end)
	end)

	Test("Tooltip values only: the decorator adds the header and label/value lines, and no text of its own", function()
		local src = ReadSource("Agio_Tooltips/Tooltips/ItemTooltip.lua")
		AssertEq(CountPlain(src, "tooltip:AddLine("), 2, "only the blank spacer and the header are single lines")
		AssertEq(CountPlain(src, "tooltip:AddDoubleLine("), 1, "every other line is a label with its value")
		AssertEq(src:find("InventoryStatus", 1, true), nil, "the decorator never reads the status notes")
		AssertEq(src:find("Agio.Theme.C.warn", 1, true), nil, "no warning colour is left for notes")
		AssertEq(src:find('" u."', 1, true), nil, "the unit suffix is an i18n key, never a literal")
	end)

	Test("Tooltip market stock: shows units for a recent scan, dash when missing or old, hides when off, and appends on old saved order", function()
		local ITEM_ID = 9123459
		local ITEM_KEY = "i:" .. tostring(ITEM_ID)
		local today = Agio.LocalTime and Agio.LocalTime.DayKey and Agio.LocalTime.DayKey() or math.floor((_G.time and _G.time() or 0) / 86400)
		local prevGet = Agio.PriceLatest.Get
		local stubRecord = nil
		Agio.PriceLatest.Get = function(key)
			if key == ITEM_KEY then return stubRecord end
			return prevGet(key)
		end

		local function LineOf(lines, label)
			for i = 1, #lines do
				if lines[i].left == label then return lines[i] end
			end
			return nil
		end

		local ok, err = pcall(function()
			WithLocale("esES", function()
				local prev = AllLinesOn()
				local label = Agio.Strings.T("tooltip", "tip_market_stock")
				local unitsSuffix = Agio.Strings.T("tooltip", "tip_units")

				-- No scan
				stubRecord = nil
				local noScan = LineOf(Tooltip.BuildLines(ITEM_ID), label)
				AssertTrue(noScan ~= nil, "market stock line is shown without a scan")
				AssertEq(noScan.right, DASH, "no scan shows dash")

				-- Recent scan
				stubRecord = { day = today, lowest = 100, totalQty = 42, listings = 5, qtyDay = today }
				local units, age = Agio.PriceEngine.GetMarketStock(ITEM_KEY, today)
				AssertEq(units, 42, "GetMarketStock returns units")
				AssertEq(age, 0, "GetMarketStock returns ageDays")
				local withScan = LineOf(Tooltip.BuildLines(ITEM_ID), label)
				AssertTrue(withScan ~= nil, "market stock line is shown with a recent scan")
				AssertEq(withScan.right, "42 " .. unitsSuffix, "recent scan shows units with suffix")

				-- Old scan (> 14 days)
				stubRecord = { day = today - 15, lowest = 100, totalQty = 42, listings = 5, qtyDay = today - 15 }
				local oldUnits, oldAge = Agio.PriceEngine.GetMarketStock(ITEM_KEY, today)
				AssertEq(oldUnits, nil, "old scan returns nil units")
				AssertEq(oldAge, nil, "old scan returns nil age")
				local withOldScan = LineOf(Tooltip.BuildLines(ITEM_ID), label)
				AssertTrue(withOldScan ~= nil, "market stock line stays on old scan")
				AssertEq(withOldScan.right, DASH, "old scan shows dash")

				-- Zero totalQty never shown as 0
				stubRecord = { day = today, lowest = 100, totalQty = 0, listings = 0, qtyDay = today }
				AssertEq(Agio.PriceEngine.GetMarketStock(ITEM_KEY, today), nil, "zero totalQty returns nil")

				-- Preference off
				stubRecord = { day = today, lowest = 100, totalQty = 42, listings = 5, qtyDay = today }
				Agio.Config.Set("tooltipShowMarketStock", false)
				AssertEq(LineOf(Tooltip.BuildLines(ITEM_ID), label), nil, "preference off hides the line")

				-- Old saved order without marketStock still gets it appended and rendered
				Agio.Config.Set("tooltipShowMarketStock", true)
				Agio.db.tooltipLineOrder = { "typical", "lowest", "demand", "stock", "vendorSell", "disenchant" }
				local order = Agio.Config.GetTooltipLineOrder()
				AssertEq(#order, 7, "old saved order gains the missing line")
				AssertEq(order[7], "marketStock", "missing marketStock is appended")
				AssertTrue(LineOf(Tooltip.BuildLines(ITEM_ID), label) ~= nil, "old saved order still renders marketStock")

				Restore(prev)
				Agio.Config.ResetTooltipLines()
			end)
		end)

		Agio.PriceLatest.Get = prevGet
		if not ok then
			error(err, 0)
		end
	end)

	Test("Tooltip market stock: qtyDay survives newer price-only publishes, old 6-field records decode, newer full scan clears, and GetPrice.quantity stays same-day", function()
		local ITEM_ID = 9123460
		local ITEM_KEY = "i:" .. tostring(ITEM_ID)
		local PL = Agio.PriceLatest
		local PE = Agio.PriceEngine
		local series = (Agio.MarketProvider and Agio.MarketProvider.GetActiveSeriesId and Agio.MarketProvider.GetActiveSeriesId()) or "us.normal.horde"
		local savedDb = Agio.db
		Agio.db = { latestPrices = { series = series, items = {} } }

		local prevActive = Agio.MarketProvider and Agio.MarketProvider.GetActiveSeriesId
		if Agio.MarketProvider then
			Agio.MarketProvider.GetActiveSeriesId = function() return series end
		end

		local today = Agio.LocalTime and Agio.LocalTime.DayKey and Agio.LocalTime.DayKey() or math.floor((_G.time and _G.time() or 0) / 86400)
		local day1 = today - 2
		local day2 = today - 1

		local ok, err = pcall(function()
			-- 1. Full scan on day1, then price-only publish on day2 keeps units and qtyDay
			PL.Publish(series, ITEM_KEY, day1, { lowest = 500, totalQty = 33, listings = 4 })
			PL.Publish(series, ITEM_KEY, day2, { lowest = 450, typical = 480 })
			local rec = PL.Get(ITEM_KEY)
			AssertEq(rec.day, day2, "price day advances to day2")
			AssertEq(rec.lowest, 450, "price updates to day2")
			AssertEq(rec.totalQty, 33, "totalQty survives price-only publish")
			AssertEq(rec.listings, 4, "listings survives price-only publish")
			AssertEq(rec.qtyDay, day1, "qtyDay stays on day1")

			-- Older unit publish never replaces newer units
			PL.Publish(series, ITEM_KEY, day1 - 1, { totalQty = 99, listings = 9 })
			AssertEq(PL.Get(ITEM_KEY).totalQty, 33, "older day never replaces newer units")

			-- 2. GetPrice.quantity is nil when qtyDay ~= day (same behavior as before)
			local peCross = PE.GetPrice(ITEM_KEY, today)
			AssertEq(peCross.quantity, nil, "GetPrice.quantity nil when units are from an older day")
			AssertEq(peCross.listings, nil, "GetPrice.listings nil when units are from an older day")

			-- GetMarketStock still returns the surviving units using qtyDay for age
			local units, age = PE.GetMarketStock(ITEM_KEY, today)
			AssertEq(units, 33, "GetMarketStock returns surviving units")
			AssertEq(age, 2, "GetMarketStock age uses qtyDay")

			-- 3. Old 6-field record decodes with qtyDay = day when totalQty is set
			local oldEncoded = table.concat({
				PL.Encode({ day = day1, lowest = 100, typical = 120, longTerm = 110, totalQty = 17, listings = 3 }):match("^([^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*);"),
			})
			local decodedOld = PL.Decode(oldEncoded)
			AssertEq(decodedOld.totalQty, 17, "old 6-field record decodes totalQty")
			AssertEq(decodedOld.qtyDay, day1, "old 6-field record sets qtyDay = day")

			-- 4. Units older than 14 days return nil
			PL.Put(series, ITEM_KEY, { day = today, lowest = 100, totalQty = 10, listings = 2, qtyDay = today - 15 })
			AssertEq(PE.GetMarketStock(ITEM_KEY, today), nil, "units older than 14 days return nil")

			-- 5. Newer full scan without the item returns nil
			PL.Put(series, ITEM_KEY, { day = day1, lowest = 100, totalQty = 25, listings = 3, qtyDay = day1 })
			PL.SetFullScanDay(series, day2)
			AssertEq(PE.GetMarketStock(ITEM_KEY, today), nil, "newer full scan without item returns nil")

			-- Same-day full scan keeps the item
			PL.SetFullScanDay(series, day1)
			AssertEq(PE.GetMarketStock(ITEM_KEY, today), 25, "same-day full scan keeps units")
			AssertEq(PE.GetPrice(ITEM_KEY, today).quantity, 25, "GetPrice.quantity returns units when qtyDay == day")
		end)

		if Agio.MarketProvider then
			Agio.MarketProvider.GetActiveSeriesId = prevActive
		end
		Agio.db = savedDb
		if not ok then
			error(err, 0)
		end
	end)
end
