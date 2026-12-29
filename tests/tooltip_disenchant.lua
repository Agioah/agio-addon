-- Offline tests of the disenchant line on the item tooltip (Agio_Tooltips/Tooltips/ItemTooltip.lua): the title line
-- "Disenchant (Enchanting N)" with the requirement red when the player is below it and the bare label with no public skill
-- row, the expected value on its right (the dash when unknown), the toggle of the line, the rule that Shift never changes
-- the disenchant line and that Agio never redraws the owner tooltip, the bind-on-pickup rule (proposal decision 9) and the
-- locales. The client (C_Item, IsShiftKeyDown, GetLocale, GetBuildInfo, the price engine) is a stand-in, restored
-- afterwards. The per-item line cache is cleared before every render, so each test reads its own fixtures. Loaded by
-- tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Tooltip = Agio.MODULES.ItemTooltip
	local Catalog = Agio.ItemCatalog
	local ItemInfo = Agio.ItemInfo
	local Disenchant = Agio.Disenchant

	local BUILD_VERSION, BUILD_NUM = "1.60.1", 71139
	local ARMOR = 93400        -- uncommon armor, item level 18: band 16-20, bindType 0
	local ARMOR_BOP = 93401    -- rare armor, item level 18, bind on pickup (proposal decision 9)
	local SHIRT_BOP = 93402    -- a bind-on-pickup shirt: not disenchantable
	local UNKNOWN = 93403      -- not stored and unreadable: IsAuctionable unknown
	local DIS_LINE_KEYS = { "tooltipShowTypical", "tooltipShowLowest", "tooltipShowDemand",
		"tooltipShowStock", "tooltipShowMarketStock", "tooltipShowVendorSell" }

	local PRICES = { [10940] = 1000, [10939] = 5000, [10978] = 2000, [10938] = 800 }
	local shift = false
	local names = {}

	local function Rec(fields)
		local rec = { name = "Item", quality = 2, itemLevel = 18, requiredLevel = 0, classID = 4, subclassID = 0,
			equipLoc = "INVTYPE_CHEST", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }
		for k, v in pairs(fields or {}) do rec[k] = v end
		return rec
	end

	-- A tooltip stand-in. The client renders it with Render: OnTooltipCleared runs, the lines are cleared and the post-call
	-- builds them with the Shift state of that moment. The setters Agio could call on a tooltip are counted in
	-- `setters`; the client's own render never goes through them, so any count is a redraw by Agio.
	local function FakeTooltip()
		local tip = { lines = {}, setters = 0 }
		function tip:AddLine(text, r, g, b)
			self.lines[#self.lines + 1] = { left = text, right = nil }
		end
		function tip:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
			self.lines[#self.lines + 1] = { left = left, right = right, lr = lr, lg = lg, lb = lb, rr = rr, rg = rg, rb = rb }
		end
		function tip:HookScript(name, fn)
			if name == "OnTooltipCleared" then
				self.onCleared = fn
			end
		end
		function tip:SetHyperlink() self.setters = self.setters + 1 end
		function tip:SetBagItem() self.setters = self.setters + 1 end
		function tip:SetItemByID() self.setters = self.setters + 1 end
		function tip:RefreshData() self.setters = self.setters + 1 end
		return tip
	end

	-- The client renders the owner tooltip for an item (a hover, or its own re-set on a modifier change). The line cache is
	-- dropped first, so the render reads the fixtures of the test as they are now.
	local function Render(tip, id)
		if tip.onCleared then
			tip.onCleared(tip)
		end
		tip.lines = {}
		Tooltip.ClearLineCache()
		Tooltip.DecorateForTests(tip, { id = id })
	end

	-- Hovers an item with the owner tooltip as GameTooltip, and returns it.
	local function Hover(id)
		local tip = FakeTooltip()
		_G.GameTooltip = tip
		Render(tip, id)
		return tip
	end

	-- Delivers a client event to the listeners the item tooltip registered (none for the events the tooltip ignores).
	local function Deliver(name, ...)
		for _, fn in ipairs(_G.__tooltipWoWListeners[name] or {}) do
			fn(name, ...)
		end
	end

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	local function FindLine(tip, left)
		for i = 1, #tip.lines do
			if tip.lines[i].left == left then
				return tip.lines[i]
			end
		end
		return nil
	end

	local function Header(tip)
		return tip.lines[2] ~= nil and tip.lines[2].left == "Agio"
	end

	local function CountLines(tip, pred)
		local n = 0
		for i = 1, #tip.lines do
			if pred(tip.lines[i]) then n = n + 1 end
		end
		return n
	end

	-- The title line of the disenchant line: the label and the requirement in brackets, "Disenchant (Enchanting 1)" on an
	-- English client. `short` wraps the requirement in the red code the tooltip uses when the player is below it.
	local function Title(required, short)
		local req = Agio.Strings.T("tooltip", "tip_disenchant_skill") .. " " .. tostring(required)
		if short then
			req = "|cffff4040" .. req .. "|r"
		end
		return Agio.Strings.T("tooltip", "tip_disenchant") .. " (" .. req .. ")"
	end

	-- The title line of the disenchant line, found by its label (with or without the requirement in brackets).
	local function TitleLine(tip)
		local label = Agio.Strings.T("tooltip", "tip_disenchant")
		for i = 1, #tip.lines do
			local left = tip.lines[i].left
			if left == label or left:sub(1, #label + 2) == label .. " (" then
				return tip.lines[i]
			end
		end
		return nil
	end

	-- Runs fn with the stand-ins installed and the toggles set; restores every global and setting afterwards.
	local function WithTooltip(opts, fn)
		opts = opts or {}
		local prevGT, prevItem, prevShift, prevBuild, prevLocale = _G.GameTooltip, _G.C_Item, _G.IsShiftKeyDown, _G.GetBuildInfo, _G.GetLocale
		local prevPrice, prevLog = Agio.PriceEngine.GetPrice, Agio.Log
		local prevDb = _G.AgioDisenchantDB
		local prevItemDb = _G.AgioItemDB
		local prevProfs, prevProfInfo = _G.GetProfessions, _G.GetProfessionInfo
		local prevCfg = {}
		local cfgKeys = { "tooltipShowDisenchant" }
		for i = 1, #DIS_LINE_KEYS do cfgKeys[#cfgKeys + 1] = DIS_LINE_KEYS[i] end
		for i = 1, #cfgKeys do prevCfg[cfgKeys[i]] = Agio.Config.Get(cfgKeys[i]) end

		local prices = opts.prices or PRICES
		local locale = opts.locale or "enUS"
		shift = opts.shift == true
		_G.IsShiftKeyDown = function() return shift end
		_G.GetLocale = function() return locale end
		_G.GetBuildInfo = function() return BUILD_VERSION, BUILD_NUM end
		_G.C_Item = {
			GetItemInfo = function(id)
				return names[id]
			end,
			GetItemIconByID = function(id)
				return names[id] and (1000 + id) or nil
			end,
			RequestLoadItemDataByID = function() end,
		}
		Agio.PriceEngine.GetPrice = function(key)
			local id = tonumber(key:match("^i:(%d+)$"))
			return { typical = prices[id], lowest = nil }
		end
		Agio.Log = function() end
		_G.AgioDisenchantDB = { schema = 1, samples = opts.samples or {} }
		-- The profession API: absent unless the test gives it (opts.professions: { skillLine, rank } per profession), or
		-- a function that fails (opts.getProfessions).
		_G.GetProfessions, _G.GetProfessionInfo = nil, nil
		if opts.getProfessions then
			_G.GetProfessions = opts.getProfessions
			_G.GetProfessionInfo = function() return nil end
		elseif opts.professions then
			local list = opts.professions
			_G.GetProfessions = function()
				local out = {}
				for i = 1, #list do out[i] = i end
				return unpack(out, 1, #list)
			end
			_G.GetProfessionInfo = function(index)
				local p = list[index]
				return "Profession", nil, p.rank, 300, 0, 0, p.skillLine, 0
			end
		end
		Agio.Config.Set("tooltipShowDisenchant", opts.line ~= false)
		for i = 1, #DIS_LINE_KEYS do Agio.Config.Set(DIS_LINE_KEYS[i], opts.otherLines == true) end

		ItemInfo.ResetForTests()
		Catalog.ResetForTests()
		Tooltip.ClearLineCache()
		-- A fresh saved catalog for this test (records of other tests and files must not answer here); restored afterwards.
		_G.AgioItemDB = { schema = 1, items = {} }
		local records = opts.records or {}
		for id, rec in pairs(records) do
			_G.AgioItemDB.items[id] = Catalog.Pack(rec)
		end

		local ok, err = pcall(fn)

		_G.GameTooltip, _G.C_Item, _G.IsShiftKeyDown, _G.GetBuildInfo, _G.GetLocale = prevGT, prevItem, prevShift, prevBuild, prevLocale
		Agio.PriceEngine.GetPrice = prevPrice
		_G.AgioDisenchantDB = prevDb
		_G.AgioItemDB = prevItemDb
		_G.GetProfessions, _G.GetProfessionInfo = prevProfs, prevProfInfo
		-- The log stays muted until the settings are back: restoring them must not add config.change entries.
		for k, v in pairs(prevCfg) do Agio.Config.Set(k, v) end
		Agio.Log = prevLog
		Catalog.ResetForTests()
		ItemInfo.ResetForTests()
		Tooltip.ClearLineCache()
		names = {}
		if not ok then
			error(err, 0)
		end
	end

	local ARMOR_RECORDS = { [ARMOR] = Rec({}), [ARMOR_BOP] = Rec({ quality = 3, bindType = 1 }),
		[SHIRT_BOP] = Rec({ bindType = 1, equipLoc = "INVTYPE_BODY" }) }

	local DASH = "—"

	-- Runs fn with Agio.Disenchant.Describe answering `result`, restored afterwards.
	local function WithResult(result, fn)
		local prev = Agio.Disenchant.Describe
		Agio.Disenchant.Describe = function() return result end
		local ok, err = pcall(fn)
		Agio.Disenchant.Describe = prev
		if not ok then
			error(err, 0)
		end
	end

	Test("Tooltip disenchant: the title is the label and the requirement, with the expected value on its right", function()
		WithTooltip({ records = ARMOR_RECORDS }, function()
			local tip = Hover(ARMOR)
			AssertTrue(Header(tip), "the Agio header")
			local line = FindLine(tip, Title(1))
			AssertTrue(line ~= nil, "the title line")
			AssertEq(line.right, Agio.Money.Format(3475), "the expected value is the right side of the title")
			AssertEq(line.lr, 1, "gold title: red")
			AssertEq(line.lg, 0.82, "gold title: green")
			AssertEq(line.lb, 0, "gold title: blue")
			AssertTrue(not line.right:find("estim", 1, true) and not line.right:find("sin datos", 1, true),
				"no source tag on the line")
		end)
	end)

	Test("Tooltip disenchant: no public skill row shows the bare label; a unknown value shows the dash on the right", function()
		WithResult({ state = "nodata", value = nil, count = 0, skill = nil }, function()
			WithTooltip({ records = ARMOR_RECORDS }, function()
				local line = FindLine(Hover(ARMOR), Agio.Strings.T("tooltip", "tip_disenchant"))
				AssertTrue(line ~= nil, "the bare label, no requirement")
				AssertEq(line.right, DASH, "nodata: the dash")
			end)
		end)
		WithTooltip({ records = ARMOR_RECORDS, prices = {} }, function()
			local line = FindLine(Hover(ARMOR), Title(1))
			AssertTrue(line ~= nil, "no price: the requirement stays in the title")
			AssertEq(line.right, DASH, "no price: the dash on the right")
		end)
	end)

	Test("Tooltip disenchant: at 20 own samples the value switches to the player's data, the title keeps its form", function()
		local key = Disenchant.Key(BUILD_VERSION .. "." .. BUILD_NUM, 4, 2, "16-20")
		local before, after, stateBefore, stateAfter
		WithTooltip({ records = ARMOR_RECORDS, samples = { [key] = { count = 19, total = { [10940] = 38 },
			seen = { [10940] = 19 }, min = { [10940] = 2 }, max = { [10940] = 2 } } } }, function()
			before = FindLine(Hover(ARMOR), Title(1))
			stateBefore = Disenchant.Describe(ARMOR).state
		end)
		WithTooltip({ records = ARMOR_RECORDS, samples = { [key] = { count = 20, total = { [10940] = 40 },
			seen = { [10940] = 20 }, min = { [10940] = 2 }, max = { [10940] = 2 } } } }, function()
			after = FindLine(Hover(ARMOR), Title(1))
			stateAfter = Disenchant.Describe(ARMOR).state
		end)
		AssertEq(stateBefore, "estimated", "19 samples: the reference estimate")
		AssertEq(stateAfter, "measured", "20 samples: the player's own data")
		AssertTrue(before ~= nil and after ~= nil, "the title is shown in both states")
		AssertEq(after.left, before.left, "20 samples: the title keeps its form")
		AssertEq(before.right, Agio.Money.Format(3475), "19 samples: the reference estimate on the right")
		AssertEq(after.right, Agio.Money.Format(2000), "20 samples: the measured value (40 / 20 x 1000 copper)")
	end)

	Test("Tooltip disenchant: the line toggle off shows no block, even with Shift", function()
		WithTooltip({ records = ARMOR_RECORDS, line = false, shift = true }, function()
			local tip = Hover(ARMOR)
			AssertEq(TitleLine(tip), nil, "no disenchant line with the line off")
		end)
	end)

	Test("Tooltip disenchant: the requirement is in the title with and without Shift, no skill row, and Shift changes nothing on the line", function()
		local plain, held
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false,
			professions = { { skillLine = 333, rank = 300 } } }, function()
			local tip = Hover(ARMOR)
			AssertEq(FindLine(tip, "Requires Enchanting"), nil, "no separate skill row without Shift")
			plain = TitleLine(tip)
		end)
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = true,
			professions = { { skillLine = 333, rank = 300 } } }, function()
			local tip = Hover(ARMOR)
			AssertEq(CountLines(tip, function(l) return l.left == "Requires Enchanting" end), 0, "no skill row with Shift")
			held = TitleLine(tip)
		end)
		AssertTrue(plain ~= nil and held ~= nil, "the title with and without Shift")
		AssertEq(held.left, plain.left, "the requirement text is the same with Shift")
		AssertEq(held.right, plain.right, "the value is the same with Shift")
		AssertEq(held.right, Agio.Money.Format(3475), "the value stays on the title")
	end)

	Test("Tooltip disenchant: the requirement inside the title is red when the player's Enchanting is below it, plain otherwise", function()
		-- Rare armor at level 18 needs 25. The expected texts are built inside the test's locale (enUS).
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false,
			professions = { { skillLine = 333, rank = 20 } } }, function()
			local short = TitleLine(Hover(ARMOR_BOP))
			AssertEq(short.left, Title(25, true), "the requirement inside the title is red below the player's skill")
			AssertEq(short.right, Agio.Money.Format(2000), "the value on the right")
			AssertEq(short.lr, 1, "the title keeps its gold")
			AssertEq(short.lg, 0.82, "the title keeps its gold green")
		end)

		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false,
			professions = { { skillLine = 333, rank = 25 } } }, function()
			AssertEq(TitleLine(Hover(ARMOR_BOP)).left, Title(25), "no red when the skill is enough")
		end)

		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false,
			professions = { { skillLine = 171, rank = 300 } } }, function()
			AssertEq(TitleLine(Hover(ARMOR_BOP)).left, Title(25), "no Enchanting learned: no red")
		end)
	end)

	Test("Tooltip disenchant: a failing or missing profession API shows the requirement plain, no error", function()
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false,
			getProfessions = function() error("client refused the profession list") end }, function()
			local line = TitleLine(Hover(ARMOR_BOP))
			AssertTrue(line ~= nil, "the title line is still shown")
			AssertEq(line.left, Title(25), "the required skill is still the number, no red")
		end)
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false }, function()
			local line = TitleLine(Hover(ARMOR_BOP))
			AssertEq(line.left, Title(25), "a missing profession API keeps the requirement, not red")
		end)
	end)

	Test("Tooltip disenchant: the requirement stays red with Shift even when the value is unknown; no extra rows", function()
		local result = { state = "nodata", value = nil, count = 0, skill = { required = 25, player = 20 } }
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = true }, function()
			WithResult(result, function()
				local tip = Hover(ARMOR_BOP)
				local line = TitleLine(tip)
				AssertTrue(line ~= nil, "the title line without a value")
				AssertEq(line.left, Title(25, true), "red when the player is below it")
				AssertEq(line.right, DASH, "no value: the dash")
				AssertEq(#tip.lines, 3, "the blank line, the header and the title only")
			end)
		end)
	end)

	Test("Tooltip disenchant: the title label is English on enUS and deDE, Spanish on esMX and esES", function()
		WithTooltip({ records = ARMOR_RECORDS, locale = "enUS", shift = false }, function()
			AssertEq(TitleLine(Hover(ARMOR)).left, "Disenchant (Enchanting 1)", "enUS title")
		end)
		WithTooltip({ records = ARMOR_RECORDS, locale = "deDE", shift = false }, function()
			AssertEq(TitleLine(Hover(ARMOR)).left, "Disenchant (Enchanting 1)", "deDE shows the English title")
		end)
		WithTooltip({ records = ARMOR_RECORDS, locale = "esMX", shift = false }, function()
			AssertEq(TitleLine(Hover(ARMOR)).left, "Desencantar (Encantamiento 1)", "esMX title")
		end)
		WithTooltip({ records = ARMOR_RECORDS, locale = "esES", shift = false }, function()
			AssertEq(TitleLine(Hover(ARMOR)).left, "Desencantar (Encantamiento 1)", "esES title")
		end)
	end)

	Test("Tooltip disenchant: Shift never redraws the owner tooltip; the next client render keeps the same line", function()
		WithTooltip({ records = ARMOR_RECORDS, shift = false }, function()
			local tip = Hover(ARMOR)
			AssertTrue(TitleLine(tip) ~= nil, "the title without Shift")
			shift = true
			Deliver("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
			AssertEq(tip.setters, 0, "no tooltip setter on Shift down")
			AssertEq(#tip.lines, 3, "the Shift event alone draws nothing new")
			Render(tip, ARMOR)
			AssertEq(CountLines(tip, function(l) return l.left == "Agio" end), 1, "the header is not doubled")
			AssertEq(TitleLine(tip).right, Agio.Money.Format(3475), "the value is the same with Shift down")
			shift = false
			Deliver("MODIFIER_STATE_CHANGED", "RSHIFT", 0)
			AssertEq(tip.setters, 0, "no tooltip setter on Shift release")
		end)
	end)

	Test("Tooltip disenchant: no listener for Shift or item data, and ItemTooltip.lua names no tooltip setter", function()
		AssertEq(#(_G.__tooltipWoWListeners.MODIFIER_STATE_CHANGED or {}), 0, "no MODIFIER_STATE_CHANGED listener")
		AssertEq(#(_G.__tooltipWoWListeners.ITEM_DATA_LOAD_RESULT or {}), 0, "no ITEM_DATA_LOAD_RESULT listener")
		local src = ReadSource("Agio_Tooltips/Tooltips/ItemTooltip.lua")
		local setters = { "SetHyperlink", "SetBagItem", "SetItemByID", "SetOwnerItem", "RefreshData", "SetOwner" }
		for i = 1, #setters do
			AssertTrue(src:find(setters[i], 1, true) == nil, "ItemTooltip.lua never names " .. setters[i])
		end
	end)

	Test("Tooltip disenchant: a bind-on-pickup rare armor shows the title and no other Agio line", function()
		WithTooltip({ records = ARMOR_RECORDS, shift = true, otherLines = true }, function()
			local tip = Hover(ARMOR_BOP)
			AssertTrue(Header(tip), "the Agio header")
			AssertTrue(FindLine(tip, Title(25)) ~= nil, "the title line")
			AssertEq(FindLine(tip, Agio.Strings.T("tooltip", "tip_market")), nil, "no market line")
			AssertEq(FindLine(tip, Agio.Strings.T("tooltip", "tip_vendor_sell")), nil, "no vendor line")
			AssertEq(FindLine(tip, Agio.Strings.T("tooltip", "tip_stock")), nil, "no stock line")
			AssertEq(#tip.lines, 3, "the blank line, the header and the title only")
		end)
	end)

	Test("Tooltip disenchant: a bind-on-pickup shirt shows no Agio line", function()
		WithTooltip({ records = ARMOR_RECORDS, otherLines = true }, function()
			local tip = Hover(SHIRT_BOP)
			AssertEq(Header(tip), false, "no header for an ineligible bind-on-pickup item")
			AssertEq(#tip.lines, 0, "no line at all")
		end)
	end)

	Test("Tooltip disenchant: an unknown auctionable state is not hidden; every line follows its own toggle", function()
		WithTooltip({ records = {}, otherLines = true }, function()
			local tip = Hover(UNKNOWN)
			AssertTrue(Header(tip), "an unknown item is not hidden")
			AssertTrue(FindLine(tip, Agio.Strings.T("tooltip", "tip_market")) ~= nil, "the market line follows its toggle")
			AssertEq(TitleLine(tip), nil, "no disenchant line for an unreadable item")
		end)
	end)
end
