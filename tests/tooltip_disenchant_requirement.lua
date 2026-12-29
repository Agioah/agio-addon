-- Offline tests of the disenchant line layout on the item tooltip (Agio_Tooltips/Tooltips/ItemTooltip.lua): the title
-- "Disenchant (Enchanting N)" carries the skill requirement inside its brackets (red when the player knows Enchanting and is
-- below it, the bare label when the item has no public skill row) and the expected value on its right (the dash when the
-- value is unknown). The line has no hint and no material rows, with or without Shift. The value of Agio.Disenchant is a
-- core contract and is not checked here. Agio.Disenchant.Describe and the preferences are stand-ins, restored afterwards.
-- The per-item line cache is cleared before every render. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Tooltip = Agio.MODULES.ItemTooltip
	local DASH = "—"
	local ITEM = 9311
	local GOLD = { 1, 0.82, 0 }
	local VALUE_KEYS = { "tooltipShowTypical", "tooltipShowLowest", "tooltipShowVendorSell", "tooltipShowDemand", "tooltipShowStock", "tooltipShowMarketStock" }

	local shift = false
	local describe = nil -- the Agio.Disenchant.Describe answer of the current test

	local function Label(key)
		return Agio.Strings.T("tooltip", key)
	end

	-- The title line: the label and the requirement in brackets, the requirement red (|cffff4040) when `short` is true.
	local function Title(required, short)
		local req = Label("tip_disenchant_skill") .. " " .. tostring(required)
		if short then
			req = "|cffff4040" .. req .. "|r"
		end
		return Label("tip_disenchant") .. " (" .. req .. ")"
	end

	-- The line of the disenchant line whose left side is the label, with or without the requirement in brackets.
	local function TitleLine(lines)
		local label = Label("tip_disenchant")
		for i = 1, #lines do
			local left = lines[i].left
			if left == label or left:sub(1, #label + 2) == label .. " (" then
				return lines[i]
			end
		end
		return nil
	end

	local function FindLine(lines, label)
		for i = 1, #lines do
			if lines[i].left == label then
				return lines[i]
			end
		end
		return nil
	end

	local function CountLeft(lines, label)
		local n = 0
		for i = 1, #lines do
			if lines[i].left == label then
				n = n + 1
			end
		end
		return n
	end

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

	local function Render(tip)
		if tip.onCleared then
			tip.onCleared(tip)
		end
		tip.lines = {}
		Tooltip.ClearLineCache()
		Tooltip.DecorateForTests(tip, { id = ITEM })
	end

	local function Same(a, b)
		return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
	end

	-- Runs fn with the stand-ins of the test (the answer of the disenchant contract, the Shift state), restores every
	-- global and setting afterwards.
	local function WithDisenchant(opts, fn)
		opts = opts or {}
		if not Agio.db then
			Agio.Config.Init()
		end
		local prevShift, prevGT, prevDescribe = _G.IsShiftKeyDown, _G.GameTooltip, Agio.Disenchant.Describe
		local prevAuctionable = Agio.ItemInfo.IsAuctionable
		local prevRaw, rawKeys = {}, { "tooltipShowDisenchant" }
		for i = 1, #VALUE_KEYS do rawKeys[#rawKeys + 1] = VALUE_KEYS[i] end
		for i = 1, #rawKeys do prevRaw[rawKeys[i]] = Agio.db[rawKeys[i]] end

		shift = opts.shift == true
		_G.IsShiftKeyDown = function() return shift end
		describe = opts.describe
		Agio.Disenchant.Describe = function(id)
			assert(id == ITEM, "the disenchant contract is asked for the hovered item")
			return describe
		end
		Agio.ItemInfo.IsAuctionable = function() return true, nil end
		Tooltip.ClearLineCache()

		Agio.db.tooltipShowDisenchant = true
		for i = 1, #VALUE_KEYS do
			Agio.db[VALUE_KEYS[i]] = false
		end
		_G.GameTooltip = FakeTooltip()

		local ok, err = pcall(fn)

		_G.IsShiftKeyDown, _G.GameTooltip = prevShift, prevGT
		Agio.Disenchant.Describe = prevDescribe
		Agio.ItemInfo.IsAuctionable = prevAuctionable
		for i = 1, #rawKeys do Agio.db[rawKeys[i]] = prevRaw[rawKeys[i]] end
		Tooltip.ClearLineCache()
		if not ok then
			error(err, 0)
		end
	end

	local KNOWN_SKILL = { required = 300, player = 325 }
	local BELOW_SKILL = { required = 300, player = 275 }
	local VALUE = 123456

	local function Measured(skill)
		return { state = "measured", value = VALUE, skill = skill }
	end

	Test("Disenchant requirement: the title carries the requirement and the value on its right, with no hint", function()
		WithDisenchant({ describe = Measured(KNOWN_SKILL) }, function()
			local tip = _G.GameTooltip
			Render(tip)
			AssertEq(#tip.lines, 3, "the blank line, the header and the title only")
			local line = TitleLine(tip.lines)
			AssertTrue(line ~= nil, "the title line")
			AssertEq(line.left, Title(300), "the requirement inside the title")
			AssertEq(line.right, Agio.Money.Format(VALUE), "the expected value is the right side of the title")
			AssertTrue(Same({ line.lr, line.lg, line.lb }, GOLD), "the title is gold")
			AssertEq(CountLeft(tip.lines, Label("tip_disenchant_skill")), 0, "no separate skill row")
		end)
	end)

	Test("Disenchant requirement: below the required skill the requirement inside the title is red", function()
		WithDisenchant({ describe = Measured(BELOW_SKILL) }, function()
			local tip = _G.GameTooltip
			Render(tip)
			local line = TitleLine(tip.lines)
			AssertEq(line.left, Title(300, true), "red requirement when the player knows Enchanting and is below it")
			AssertEq(line.right, Agio.Money.Format(VALUE), "the value stays on the right")
		end)
	end)

	Test("Disenchant requirement: a player without Enchanting sees the requirement plain, not red", function()
		WithDisenchant({ describe = Measured({ required = 300, player = nil }) }, function()
			local tip = _G.GameTooltip
			Render(tip)
			local line = TitleLine(tip.lines)
			AssertEq(line.left, Title(300), "no Enchanting: the requirement is plain")
		end)
	end)

	Test("Disenchant requirement: an item with no public skill row shows the bare label; the value stays on the right", function()
		WithDisenchant({ describe = Measured(nil) }, function()
			local tip = _G.GameTooltip
			Render(tip)
			local line = FindLine(tip.lines, Label("tip_disenchant"))
			AssertTrue(line ~= nil, "the bare label, no requirement")
			AssertEq(line.right, Agio.Money.Format(VALUE), "the value is still on the right")
		end)
		WithDisenchant({ describe = { state = "nodata", value = nil, skill = nil } }, function()
			local tip = _G.GameTooltip
			Render(tip)
			local line = FindLine(tip.lines, Label("tip_disenchant"))
			AssertTrue(line ~= nil, "the bare label stays")
			AssertEq(line.right, DASH, "no value and no skill row: the dash")
		end)
	end)

	Test("Disenchant requirement: with Shift the title is unchanged and no rows follow it", function()
		WithDisenchant({ describe = Measured(KNOWN_SKILL), shift = true }, function()
			local tip = _G.GameTooltip
			Render(tip)
			AssertEq(#tip.lines, 3, "the blank line, the header and the title only")
			AssertEq(tip.lines[3].left, Title(300), "the title comes first")
			AssertEq(tip.lines[3].right, Agio.Money.Format(VALUE), "the value stays on the title")
			AssertEq(CountLeft(tip.lines, Label("tip_disenchant_skill")), 0, "no separate skill row with Shift")
		end)
	end)

	Test("Disenchant requirement: an unknown value with Shift keeps the requirement, shows the dash and no rows", function()
		WithDisenchant({ describe = { state = "nodata", skill = KNOWN_SKILL }, shift = true }, function()
			local tip = _G.GameTooltip
			Render(tip)
			AssertEq(#tip.lines, 3, "the title only")
			local line = TitleLine(tip.lines)
			AssertEq(line.left, Title(300), "the requirement still shows")
			AssertEq(line.right, DASH, "no value: the dash")
		end)
	end)

	Test("Disenchant requirement: the line is hidden for an item that cannot be disenchanted", function()
		WithDisenchant({ describe = { state = "ineligible", skill = nil } }, function()
			local tip = _G.GameTooltip
			Render(tip)
			AssertEq(TitleLine(tip.lines), nil, "no disenchant line")
		end)
	end)
end
