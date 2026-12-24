-- Offline tests of the boundary of the optional farm addon (Agio_Farm): the core loads and runs without it. It registers no
-- loot or chat-loot event, holds no farm code, and registers nothing with the module registry (Agio.Modules.Has("farm") is false).
-- It runs before the farm files are loaded by tests/run.lua, so the state it reads is the state of a core-only client. The
-- registrations are recorded by the wrapper that tests/run.lua installs right after Core/Events.lua (_G.__woWRegistered).
-- Loaded by tests/run.lua, before the farm addon files:
--   assert(loadfile("../tests/farm_optional_core.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	-- The client events of the farm's loot reader: the loot window of fast loot, the self loot lines, the money lines, the
	-- interactions and the trades. LOOT_READY and LOOT_CLOSED are not in the list: the disenchant learning of the core reads
	-- them (Core/DisenchantLearning.lua); that is disenchant data, not farm code, and it stays in the core.
	local LOOT_EVENTS = {
		"CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
		"PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "TRADE_SHOW", "TRADE_CLOSED",
	}

	Test("Farm addon absent: the core registers no farm loot or chat-loot client event", function()
		local registered = _G.__woWRegistered or {}
		for i = 1, #LOOT_EVENTS do
			AssertEq(registered[LOOT_EVENTS[i]], nil, LOOT_EVENTS[i] .. " is registered by the core without the farm addon")
		end
	end)

	Test("Farm addon absent: no farm module is loaded (loot feed, session, history, farming tab)", function()
		AssertEq(Agio.LootFeed, nil, "no loot feed")
		AssertEq(Agio.FarmSession, nil, "no farm session")
		AssertEq(Agio.FarmHistory, nil, "no farm history")
		AssertEq(Agio.UI.FarmTab, nil, "no farming tab")
		AssertEq(Agio.Modules.Has("farm"), false, "the farm module registers nothing: no page, no minimap action, no subcommand")
		AssertEq(Agio.Sounds, nil, "no loot alert sound catalog (it is Agio_Farm code)")
	end)

	Test("Farm addon absent: the core runs: preferences read and write, and the core keeps no farmed-loot accounting", function()
		-- The farm's keys and defaults belong to the farm module: without it the core declares none of them.
		AssertEq(Agio.Config.Get("farmAutoStart"), nil, "a farm preference has no default in the core")
		AssertEq((Agio.db or {}).farmAutoStart, nil, "the store has no farm key without the farm addon")
		Agio.Config.Set("uiToastsEnabled", false)
		AssertEq(Agio.Config.Get("uiToastsEnabled"), false, "a core preference is written and read back")
		Agio.Config.Set("uiToastsEnabled", true)
		-- The accounting may be absent too (Agio_Accounting): then it has no entry point and no window at all.
		local A = Agio.Accounting or {}
		AssertEq(A.RecordFarmedLoot, nil, "the core has no farmed-loot entry point: farmed loot never enters the accounting")
		AssertEq(Agio.AccountingWindow, nil, "the accounting window is not loaded without its module")
		-- A loot record with no farm addon to announce it changes nothing: the core listens to no loot event. The net result is
		-- compared only when the accounting is loaded; tests/run.lua loads it after this file, so here the comparison is skipped.
		local W = Agio.AccountingWindow
		local function NetResult()
			if W and A.Store then
				return W.Build(A.Store(), { period = "30D" }).totals.net
			end
			return nil
		end
		local before = NetResult()
		Agio.Events.Emit(Agio.Contracts.EVENTS.LOOT_RECORDED, { kind = "item", itemKey = "i:19019", qty = 3 })
		local after = NetResult()
		if before and after then
			AssertEq(after, before, "an announced loot record reaches no accounting without the farm addon")
		end
	end)
end
