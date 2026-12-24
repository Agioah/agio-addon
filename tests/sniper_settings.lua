-- Offline tests of the Sniper's settings as preferences (issue #84): the two thresholds (the market percentage and the crowd
-- limit; the minimum profit is retired, #251) and the scan selection (categories, BiS classes, subcategories). The Sniper window sets them (the
-- exception in AGENTS.md, Agio_AH/UI/SniperView.lua), the configuration window does not show them, and the engine reads them at
-- each use. The rules are in Core/SniperSelection.lua.
-- Loaded by tests/run.lua: assert(loadfile("../tests/sniper_settings.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Engine = Agio.MODULES.SniperEngine

	-- A fresh store: the saved table becomes AgioDB, and the configuration reads it as on a login.
	local function Fresh(db)
		_G.AgioDB = db
		Agio.db = nil
		Agio.Config.Init()
	end

	-- A captured lot without a buyout: its unit price is the whole price, and its market is `market`.
	local function Lot(unit, market)
		return { unitPrice = unit, count = 1, typical = market }
	end

	-- Runs `fn` with a fresh store and restores the test's own store afterwards.
	local function WithStore(db, fn)
		local savedDB, savedAgioDB = _G.AgioDB, Agio.db
		local ok, err = pcall(function()
			Fresh(db)
			fn()
		end)
		_G.AgioDB, Agio.db = savedDB, savedAgioDB
		if not ok then
			error(err, 0)
		end
	end

	Test("Sniper preferences: the two thresholds default to 80 % of market and the crowd limit off, with no minimum profit", function()
		WithStore({}, function()
			local th = Engine.GetThresholds()
			AssertEq(th.maxPct, 80, "the market threshold defaults to 80 %")
			AssertEq(th.maxCrowdLots, 0, "the crowd limit defaults to 0 (off)")
			AssertEq(th.minProfit, nil, "there is no minimum profit threshold")
		end)
	end)

	Test("Sniper preferences: changing sniperMaxPct changes the market threshold the engine checks", function()
		WithStore({}, function()
			local lot = Lot(85, 100) -- 85 % of market
			local okDefault, reasonDefault = Engine.CheckBuy(lot)
			AssertEq(okDefault, false, "85 % is refused with the default 80 %")
			AssertEq(reasonDefault, "over_threshold", "the refusal names the threshold")

			Agio.Config.Set("sniperMaxPct", 90)
			AssertEq(Engine.GetThresholds().maxPct, 90, "the engine reads the new threshold at once")
			local okNew = Engine.CheckBuy(lot)
			AssertEq(okNew, true, "85 % is accepted with a 90 % threshold")

			Agio.Config.Set("sniperMaxPct", 50)
			local okLow, reasonLow = Engine.CheckBuy(lot)
			AssertEq(okLow, false, "the same lot is refused with 50 %")
			AssertEq(reasonLow, "over_threshold", "the lower threshold refuses it")
		end)
	end)

	Test("Sniper preferences: a saved sniperMinProfit is retired and filters nothing; a lot must still leave a profit", function()
		-- A value saved under the retired key (#251): the schema no longer has it, so nothing reads it.
		WithStore({ sniperMinProfit = 500000 }, function()
			AssertEq(Agio.ConfigSchema.BY_KEY.sniperMinProfit, nil, "the retired key is not in the schema")
			local cheap = Lot(50, 100) -- 50 % of market: it leaves a profit of 35 or more after the cut
			AssertEq((Engine.CheckBuy(cheap)), true, "a lot that leaves a profit is accepted whatever the old saved value")
			local ok, reason = Engine.CheckBuy({ unitPrice = 120, count = 1, typical = 100, buyout = 120 }, { maxPct = 200 })
			AssertEq(ok, false, "a lot that leaves no profit is refused")
			AssertEq(reason, "below_profit", "the refusal names the profit")
		end)
	end)

	Test("Sniper preferences: a lot that leaves exactly no profit is refused (break-even is not a profit)", function()
		WithStore({}, function()
			-- The net sale value of a market of 100 at the open house's cut: a price equal to it leaves 0 (break-even).
			local net = Agio.Money.NetAfterCut(100)
			local ok, reason = Engine.CheckBuy({ unitPrice = net, count = 1, typical = 100, buyout = net }, { maxPct = 100 })
			AssertEq(ok, false, "a lot at the net sale value leaves no profit, so it is refused")
			AssertEq(reason, "below_profit", "the refusal names the profit")
			ok, reason = Engine.CheckBuy({ unitPrice = net - 1, count = 1, typical = 100, buyout = net - 1 }, { maxPct = 100 })
			AssertEq(ok, true, "one copper under the net sale value leaves a profit, so it is kept")
		end)
	end)

	Test("Sniper preferences: the crowd limit reads its preference (0 is off)", function()
		WithStore({}, function()
			AssertEq(Engine.GetThresholds().maxCrowdLots, 0, "off by default")
			Agio.Config.Set("sniperMaxCrowdLots", 5)
			AssertEq(Engine.GetThresholds().maxCrowdLots, 5, "the preference is read at once")
			Agio.Config.Set("sniperMaxCrowdLots", 0)
			AssertEq(Engine.GetThresholds().maxCrowdLots, 0, "0 turns the crowd filter off")
		end)
	end)

	Test("Sniper selection defaults: no category is scanned, every BiS class and subcategory is", function()
		WithStore({}, function()
			AssertEq(next(Agio.Config.Get("sniperCategories")), nil, "no category is scanned by default")
			AssertEq(next(Agio.Config.Get("sniperBisClasses")), nil, "no BiS class is excluded by default")
			AssertEq(next(Agio.Config.Get("sniperSubCategories")), nil, "no subcategory is excluded by default")
			local sel = Engine.GetSelection()
			AssertEq(next(sel.categories), nil, "the engine reads the same empty selection")
			AssertEq(Engine.IsSubCategoryEnabled("1:1"), true, "a subcategory is scanned unless it is excluded")
		end)
	end)

	Test("Sniper selection preferences: the sanitizer keeps the right entries of each map", function()
		WithStore({}, function()
			Agio.Config.Set("sniperCategories", { ["1"] = true, ["2"] = false, [3] = true, [""] = true })
			AssertEq(Agio.Config.Get("sniperCategories")["1"], true, "a scanned category is kept")
			AssertEq(Agio.Config.Get("sniperCategories")["2"], nil, "an unscanned category is not stored as a category")
			AssertEq(Agio.Config.Get("sniperCategories")[3], nil, "a non-string id is dropped")
			Agio.Config.Set("sniperBisClasses", { WARRIOR = false, PALADIN = true })
			AssertEq(Agio.Config.Get("sniperBisClasses").WARRIOR, false, "an excluded class is kept")
			AssertEq(Agio.Config.Get("sniperBisClasses").PALADIN, nil, "a class marked as scanned is not an exclusion")
			Agio.Config.Set("sniperSubCategories", "nonsense")
			AssertEq(next(Agio.Config.Get("sniperSubCategories")), nil, "a value that is not a map reads as empty")
		end)
	end)

	-- A fake widget that takes any call the Sniper window makes (the window test below builds the window on it).
	local function MakeWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _scripts = {}, _shown = true, _w = 240, _h = 300, _text = "" }
		return setmetatable(w, {
			__index = function(self, k)
				-- Only the widget methods (capitalised) exist: a plain field such as _label or _twRegions stays nil, as on the client.
				if type(k) ~= "string" or not k:match("^%u") then return nil end
				if k == "SetScript" then return function(_, ev, fn) self._scripts[ev] = fn end end
				if k == "GetWidth" then return function() return self._w end end
				if k == "GetHeight" then return function() return self._h end end
				if k == "SetWidth" then return function(_, v) self._w = v end end
				if k == "SetHeight" then return function(_, v) self._h = v end end
				if k == "IsShown" then return function() return self._shown end end
				if k == "Show" then return function() self._shown = true end end
				if k == "Hide" then return function() self._shown = false end end
				if k == "SetText" then return function(_, t) self._text = tostring(t or "") end end
				if k == "GetText" then return function() return self._text end end
				if k == "GetStringWidth" then return function() return 60 end end
				if k == "GetFrameLevel" then return function() return 1 end end
				if k == "CreateFontString" or k == "CreateTexture" or k == "CreateMaskTexture" then
					return function() return MakeWidget("FontString", self) end
				end
				return function() end
			end,
		})
	end

	-- Opens a select of the Sniper window (its click) and picks the option with this id from the menu it shows.
	local function ChooseInSelect(select, id, labelOf)
		select._scripts.OnClick(select)
		local rows = Agio.Theme.Menu.Active()._rows
		local wanted = labelOf(id)
		for i = 1, #rows do
			if rows[i]._kind == "item" and rows[i]._label:GetText() == wanted then
				rows[i]._item.onClick()
				return
			end
		end
		error("the select has no option " .. wanted)
	end

	Test("Sniper window: the threshold selects and category buttons write their preferences, and the engine is told of each change", function()
		if not (Agio.UI and Agio.UI.SniperView and Agio.UI.SniperView.Create) then
			assert(loadfile("Agio_AH/UI/SniperView.lua"))()
		end
		local savedCreateFrame, savedLocale = _G.CreateFrame, _G.GetLocale
		local savedCategories, savedCreateButton = Agio.AH.Query.GetCategories, Agio.Theme.Button.Create
		local savedCreateSelect = Agio.Theme.Choice.CreateSelect
		local buttons, selects = {}, {}
		_G.CreateFrame = function(kind, _, parent) return MakeWidget(kind or "Frame", parent) end
		_G.GetLocale = function() return "esMX" end
		Agio.AH.Query.GetCategories = function()
			return {
				{ id = "1", name = "Uno", filters = {} },
				{ id = "2", name = "Dos", filters = {} },
			}
		end
		-- Every button the window creates, by the text it was created with.
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = savedCreateButton(parent, opts, ...)
			local text = type(opts) == "table" and opts.text or opts
			buttons[#buttons + 1] = { text = text, frame = b }
			return b
		end
		-- The two threshold selects, in the order the window creates them (market, then crowd).
		Agio.Theme.Choice.CreateSelect = function(parent, items, activeId, onSelect, opts)
			local sel = savedCreateSelect(parent, items, activeId, onSelect, opts)
			selects[#selects + 1] = sel
			return sel
		end
		local ok, err = pcall(function()
			WithStore({}, function()
				local updates = 0
				Engine.OnUpdate(function() updates = updates + 1 end)
				Agio.UI.SniperView.Create(MakeWidget("Frame"), MakeWidget("Frame"), function() end)
				local function Click(text)
					local found = nil
					for _, b in ipairs(buttons) do
						if b.text == text then
							AssertEq(found, nil, "one button reads " .. text)
							found = b.frame
						end
					end
					AssertTrue(found ~= nil, "the Sniper window has the button " .. text)
					found._scripts.OnClick()
				end

				AssertEq(Agio.Config.Get("sniperMaxPct"), 80, "the market threshold starts at 80 %")
				AssertEq(#selects, 2, "the window has the two threshold selects")
				ChooseInSelect(selects[1], 85, function(id) return id .. "%" end)
				AssertEq(Agio.Config.Get("sniperMaxPct"), 85, "the market select writes its chosen option to sniperMaxPct")

				ChooseInSelect(selects[2], 3, function(id) return tostring(id) end)
				AssertEq(Agio.Config.Get("sniperMaxCrowdLots"), 3, "the crowd select writes its chosen option to sniperMaxCrowdLots")
				AssertTrue(updates >= 2, "the engine is told of each threshold change (CONFIG_CHANGED restarts its scan)")

				Click(Agio.Strings.T("ah", "filter_all"))
				AssertEq(Agio.Config.Get("sniperCategories")["1"], true, "All writes the first category")
				AssertEq(Agio.Config.Get("sniperCategories")["2"], true, "All writes the second category")

				Click(Agio.Strings.T("ah", "sniper_none"))
				AssertEq(next(Agio.Config.Get("sniperCategories")), nil, "None clears the scanned categories")
			end)
		end)
		_G.CreateFrame, _G.GetLocale = savedCreateFrame, savedLocale
		Agio.AH.Query.GetCategories, Agio.Theme.Button.Create = savedCategories, savedCreateButton
		Agio.Theme.Choice.CreateSelect = savedCreateSelect
		if not ok then
			error(err, 0)
		end
	end)
end
