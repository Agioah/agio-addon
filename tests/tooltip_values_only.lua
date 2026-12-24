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
		"tooltipShowVendorSell",
	}
	local LABEL_KEYS = { "tip_market", "tip_min_today", "tip_demand", "tip_stock", "tip_vendor_sell" }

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
end
