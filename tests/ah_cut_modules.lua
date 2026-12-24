-- Offline tests for the Auction House cut in the AH and Professions modules: the Sniper, the Flip Radar, the Goblin
-- mode, the owned auctions and the craft math read the cut of the open house from the core (Agio.Money), never from a local
-- copy. The open house is stubbed (Agio.AH.GetOpenHouse); the real detection is covered by tests/ah_house_detection.lua.
-- Loaded by tests/run.lua after the core and the modules:
--   assert(loadfile("../tests/ah_cut_modules.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Money = Agio.Money
	local AH = Agio.AH

	-- Runs fn with the given house open (nil: the Auction House is closed). Only Agio.AH.GetOpenHouse is replaced.
	local function AtHouse(house, fn)
		local saved = AH.GetOpenHouse
		AH.GetOpenHouse = function() return house end
		local ok, err = pcall(fn)
		AH.GetOpenHouse = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn while Agio.Money.NetAfterCut records the percent each call receives. fn gets the list of calls; a call with
	-- pct nil reads the cut of the open house.
	local function RecordNetCalls(fn)
		local saved = Money.NetAfterCut
		local calls = {}
		Money.NetAfterCut = function(copper, pct)
			calls[#calls + 1] = { copper = copper, pct = pct }
			return saved(copper, pct)
		end
		local ok, err = pcall(fn, calls)
		Money.NetAfterCut = saved
		if not ok then
			error(err, 0)
		end
	end

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	Test("Cut modules: the Flip Radar net target is 15 % at the neutral house and 5 % at a faction house or closed", function()
		local FlipRadar = Agio.MODULES.FlipRadar
		AtHouse("neutral", function()
			AssertEq(FlipRadar.NetTarget(10000), 8500, "neutral house: 15 %")
		end)
		AtHouse("faction", function()
			AssertEq(FlipRadar.NetTarget(10000), 9500, "faction house: 5 %")
		end)
		AtHouse(nil, function()
			AssertEq(FlipRadar.NetTarget(10000), 9500, "closed: 5 %")
			AssertEq(FlipRadar.NetTarget(0), 0, "no price, no target")
		end)
	end)

	Test("Cut modules: the Flip Radar asks the core for the open house's cut (no percent of its own)", function()
		local FlipRadar = Agio.MODULES.FlipRadar
		RecordNetCalls(function(calls)
			FlipRadar.NetTarget(10000)
			AssertEq(#calls, 1, "one core call")
			AssertEq(calls[1].pct, nil, "the percent is left to the core (the open house)")
		end)
	end)

	Test("Cut modules: the Sniper profit check uses 15 % at the neutral house and 5 % at a faction house", function()
		local Engine = Agio.MODULES.SniperEngine
		-- Bought at 8600, market 10000: the net sale is 8500 at 15 % (a loss of 100) and 9500 at 5 % (a profit of 900).
		local auction = { isCommodity = true, unitPrice = 8600, count = 1, typical = 10000, buyout = 8600 }
		local cfg = { maxPct = 90 }
		AtHouse("neutral", function()
			local ok, reason = Engine.CheckBuy(auction, cfg)
			AssertEq(ok, false, "neutral house: the lot loses 100, so it leaves no profit")
			AssertEq(reason, "below_profit", "neutral house refusal reason")
		end)
		AtHouse("faction", function()
			local ok = Engine.CheckBuy(auction, cfg)
			AssertEq(ok, true, "faction house: the lot leaves a profit of 900")
		end)
	end)

	Test("Cut modules: the Goblin net and its batch use 15 % at the neutral house and 5 % at a faction house", function()
		local Lot = Agio.MODULES.BuyLot
		AtHouse("neutral", function()
			AssertEq(Lot.NetAfterCut(10000), 8500, "neutral house net")
		end)
		AtHouse("faction", function()
			AssertEq(Lot.NetAfterCut(10000), 9500, "faction house net")
		end)
		AtHouse("neutral", function()
			local offers = {
				{ unitPrice = 9000, qty = 1 },
				{ unitPrice = 9600, qty = 1 },
			}
			local batch = Lot.ProfitBatch(offers, 2)
			AssertEq(batch.netTarget, 8160, "the batch target is the net of the last row (9600) at 15 %")
		end)
	end)

	Test("Cut modules: the owned-auction net and the craft math follow the open house", function()
		local O = Agio.MODULES.OwnedAuctions
		local M = Agio.MODULES.CraftMath
		local sold = { unitPrice = 10000, qty = 1, saleStatus = 1 }
		AtHouse("neutral", function()
			AssertEq(O.Net(sold), 8500, "owned sale at the neutral house")
			AssertEq(M.NetAfterCut(10000), 8500, "craft sale at the neutral house")
		end)
		AtHouse("faction", function()
			AssertEq(O.Net(sold), 9500, "owned sale at a faction house")
			AssertEq(M.NetAfterCut(10000), 9500, "craft sale at a faction house")
		end)
		AtHouse(nil, function()
			AssertEq(M.NetAfterCut(10000), 9500, "craft sale while closed: 5 %")
		end)
		AtHouse("neutral", function()
			AssertEq(M.NetAfterCut(10000, 0.10), 9000, "an explicit fraction is used as given (10 %)")
		end)
	end)

	Test("Cut modules: the craft math asks the core for the open house's cut (no rate of its own)", function()
		local M = Agio.MODULES.CraftMath
		RecordNetCalls(function(calls)
			M.NetAfterCut(10000)
			AssertEq(calls[#calls].pct, nil, "no cut given: the core reads the open house")
			M.NetAfterCut(10000, 0.05)
			AssertEq(calls[#calls].pct, 5, "a fraction becomes a percent for the core")
		end)
	end)

	Test("Cut modules: no module keeps its own cut constant, fallback formula or house flag", function()
		local files = {
			"Agio_AH/Modules/SniperEngine.lua",
			"Agio_AH/Modules/FlipRadar.lua",
			"Agio_AH/Modules/OwnedAuctions.lua",
			"Agio_AH/Modules/Buy/BuyLot.lua",
			"Agio_AH/Modules/OfferColumns.lua",
			"Agio_Professions/Core/CraftMath.lua",
			"Agio_Professions/Core/HubPrices.lua",
			"Agio_Professions/Core/AdvisorModel.lua",
			"Agio_Professions/UI/Advisor.lua",
		}
		local forbidden = { "AH_CUT_RATE", "DEFAULT_CUT_PCT", "IsNeutralAH", "and 15 or 5", "cutPct = 5" }
		for i = 1, #files do
			local src = ReadSource(files[i])
			for j = 1, #forbidden do
				AssertEq(src:find(forbidden[j], 1, true), nil, files[i] .. " has no " .. forbidden[j])
			end
		end
	end)
end
