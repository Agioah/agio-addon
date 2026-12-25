-- Offline tests for the open Auction House detection (Core/AHHouse.lua): the auctioneer's faction read, the window state and
-- what it feeds (the open house key, the player's house, IsNeutralAH). The client functions are stubbed per test and
-- restored when the test ends. Loaded by tests/run.lua after the core.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local AH = Agio.AH

	local CLIENT_NAMES = { "UnitExists", "UnitFactionGroup", "UnitName" }

	-- Runs fn with the client's auction house functions stubbed from o:
	--   npc: an NPC is targeted; group: its faction group (nil for a neutral NPC); name: its name (never read by the
	--   detection); player: the player's faction group; missing: no function at all.
	local function WithClient(o, fn)
		local saved = {}
		for i = 1, #CLIENT_NAMES do
			saved[CLIENT_NAMES[i]] = _G[CLIENT_NAMES[i]]
		end
		if o.missing then
			for i = 1, #CLIENT_NAMES do
				_G[CLIENT_NAMES[i]] = nil
			end
		else
			_G.UnitExists = function(unit) return unit == "npc" and o.npc == true end
			_G.UnitFactionGroup = function(unit)
				if unit == "npc" then
					return o.group
				end
				if unit == "player" then
					return o.player
				end
				return nil
			end
			_G.UnitName = function(unit)
				if unit == "npc" then
					return o.name
				end
				return nil
			end
		end
		local ok, err = pcall(fn)
		for i = 1, #CLIENT_NAMES do
			_G[CLIENT_NAMES[i]] = saved[CLIENT_NAMES[i]]
		end
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the player's faction read from the core's character registry (Agio.Characters.GetCurrent).
	local function WithFaction(faction, fn)
		local characters = Agio.Characters
		local saved = characters.GetCurrent
		characters.GetCurrent = function() return { faction = faction } end
		local ok, err = pcall(fn)
		characters.GetCurrent = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Detects the house of the stubbed client and returns it with the step that decided it.
	local function Detect(o)
		local house, step
		WithClient(o, function()
			house, step = AH.DetectOpenHouse()
		end)
		return house, step
	end

	Test("House detection: an NPC without a faction group is the neutral house", function()
		local house, step = Detect({ npc = true, group = nil, name = "Thrall" })
		AssertEq(house, "neutral", "a neutral auctioneer has no faction group")
		AssertEq(step, "npc_faction_nil", "the faction step decided")
	end)

	Test("House detection: a Horde or Alliance auctioneer is the faction house", function()
		local horde, hordeStep = Detect({ npc = true, group = "Horde" })
		AssertEq(horde, "faction", "Horde auctioneer is the faction house")
		AssertEq(hordeStep, "npc_faction", "the faction step decided")
		local alliance, allianceStep = Detect({ npc = true, group = "Alliance", name = "Thrall" })
		AssertEq(alliance, "faction", "Alliance auctioneer is the faction house")
		AssertEq(allianceStep, "npc_faction", "the faction step decided")
	end)

	Test("House detection: without an NPC unit the house is the faction default", function()
		local house, step = Detect({ npc = false, group = nil, name = "Grinkle" })
		AssertEq(house, "faction", "no auctioneer targeted: the player's own faction house")
		AssertEq(step, "default", "the default step decided")
	end)

	Test("House detection: a neutral-looking name with a faction group stays the faction house", function()
		local horde, hordeStep = Detect({ npc = true, group = "Horde", name = "Grinkle" })
		AssertEq(horde, "faction", "a Horde auctioneer named Grinkle is the faction house")
		AssertEq(hordeStep, "npc_faction", "the faction step decided, not a name")
		local localized = Detect({ npc = true, group = "Alliance", name = "Subastador Tumbas" })
		AssertEq(localized, "faction", "an Alliance auctioneer named Tumbas is the faction house")
	end)

	Test("House detection: a failing faction read is not taken as the neutral house", function()
		local house, step
		WithClient({ npc = true }, function()
			_G.UnitFactionGroup = function() error("client failure") end
			house, step = AH.DetectOpenHouse()
		end)
		AssertEq(house, "faction", "a failed call falls back to the player's own house")
		AssertEq(step, "npc_faction_error", "the error step decided")
	end)

	Test("House detection: a faction group that is neither Horde nor Alliance is not neutral", function()
		local house, step = Detect({ npc = true, group = "Neutral" })
		AssertEq(house, "faction", "only a missing faction group is neutral")
		AssertEq(step, "default", "the default step decided")
	end)

	Test("House detection: missing client functions fall back to the faction default", function()
		local house, step = Detect({ missing = true })
		AssertEq(house, "faction", "nothing is known: the faction house")
		AssertEq(step, "default", "the default step decided")
	end)

	Test("House detection: the house is detected at the window opening and kept until it closes", function()
		AH.ResetForTests()
		AssertEq(AH.GetOpenHouse(), nil, "closed: no house")
		WithClient({ npc = true, group = nil }, function()
			AH.HandleShow()
		end)
		AssertEq(AH.GetOpenHouse(), "neutral", "the house is the one of the window opening")
		-- The client now reads a faction auctioneer: the house does not change until the window closes again.
		WithClient({ npc = true, group = "Horde" }, function()
			AssertEq(AH.GetOpenHouse(), "neutral", "still neutral while the window is open")
		end)
		AH.HandleClosed()
		AssertEq(AH.GetOpenHouse(), nil, "closed again: no house")
		AH.ResetForTests()
	end)

	Test("House detection: the window events are wired to the show and close handlers", function()
		-- tests/run.lua records the listeners AHHouse.lua registers at load.
		local show = _G.__houseListeners and _G.__houseListeners.AUCTION_HOUSE_SHOW
		local closed = _G.__houseListeners and _G.__houseListeners.AUCTION_HOUSE_CLOSED
		AssertTrue(type(show) == "function", "AUCTION_HOUSE_SHOW is registered")
		AssertTrue(type(closed) == "function", "AUCTION_HOUSE_CLOSED is registered")
		AH.ResetForTests()
		WithClient({ npc = true, group = nil }, function()
			show("AUCTION_HOUSE_SHOW")
		end)
		AssertEq(AH.GetOpenHouse(), "neutral", "the show event detects the house")
		closed("AUCTION_HOUSE_CLOSED")
		AssertEq(AH.GetOpenHouse(), nil, "the close event clears it")
		AH.ResetForTests()
	end)

	Test("House detection: every decision is logged with the step that decided it", function()
		local saved = Agio.Log
		local seen = nil
		Agio.Log = function(level, mod, evt, msg, data)
			if evt == "detected" then
				seen = { level = level, mod = mod, data = data }
			end
		end
		local ok, err = pcall(function()
			WithClient({ npc = true, group = nil }, function()
				AH.HandleShow()
			end)
		end)
		Agio.Log = saved
		AH.ResetForTests()
		if not ok then
			error(err, 0)
		end
		AssertTrue(seen ~= nil, "a detection is logged")
		AssertEq(seen.level, "debug", "logged at debug level")
		AssertEq(seen.mod, "house", "logged by the house module")
		AssertEq(seen.data.house, "neutral", "the decided house is logged")
		AssertEq(seen.data.step, "npc_faction_nil", "the deciding step is logged")
	end)

	Test("Open house key: neutral, the player's faction for the faction house, nil while closed", function()
		AH.ResetForTests()
		AssertEq(AH.GetOpenHouseKey(), nil, "closed: no key")
		WithFaction("Alliance", function()
			WithClient({ npc = true, group = "Alliance" }, function()
				AH.HandleShow()
			end)
			AssertEq(AH.GetOpenHouseKey(), "alliance", "the faction house is the player's faction, lower case")
			AH.HandleClosed()
			WithClient({ npc = true, group = nil }, function()
				AH.HandleShow()
			end)
			AssertEq(AH.GetOpenHouseKey(), "neutral", "the neutral house has the key neutral")
		end)
		AH.ResetForTests()
	end)

	Test("Player house: the faction of the character, then the client's player faction, nil when unknown", function()
		AH.ResetForTests()
		WithFaction("Horde", function()
			AssertEq(AH.PlayerHouseKey(), "horde", "the character registry's faction")
		end)
		AH.ResetForTests()
		WithFaction(nil, function()
			WithClient({ player = "Alliance" }, function()
				AssertEq(AH.PlayerHouseKey(), "alliance", "falls back to UnitFactionGroup('player')")
			end)
			AH.ResetForTests()
			WithClient({ player = nil }, function()
				AssertEq(AH.PlayerHouseKey(), nil, "a faction that nobody reports is unknown")
			end)
		end)
	end)

	Test("Player house: a known faction is read once per session; a faction nobody reports is asked again", function()
		AH.ResetForTests()
		WithFaction("Horde", function()
			local stub = Agio.Characters.GetCurrent
			local reads = 0
			Agio.Characters.GetCurrent = function()
				reads = reads + 1
				return stub()
			end
			for _ = 1, 50 do
				AssertEq(AH.PlayerHouseKey(), "horde", "the faction of the price reads")
			end
			AssertEq(reads, 1, "the character is read once, not on every price read")
		end)
		AH.ResetForTests()
		WithFaction(nil, function()
			WithClient({ player = nil }, function()
				AssertEq(AH.PlayerHouseKey(), nil, "unknown at first")
			end)
			WithClient({ player = "Horde" }, function()
				AssertEq(AH.PlayerHouseKey(), "horde", "a faction nobody reported before is asked again and kept")
			end)
		end)
		AH.ResetForTests()
	end)

	Test("Other house: only an open neutral house is another house for the player of a faction", function()
		AH.ResetForTests()
		WithFaction("Horde", function()
			AssertEq(AH.IsOtherHouseOpen(), false, "closed: no other house is open")
			WithClient({ npc = true, group = nil }, function()
				AH.HandleShow()
			end)
			AssertEq(AH.IsOtherHouseOpen(), true, "the neutral house is another house for a Horde player")
			AH.HandleClosed()
			WithClient({ npc = true, group = "Horde" }, function()
				AH.HandleShow()
			end)
			AssertEq(AH.IsOtherHouseOpen(), false, "the Horde house is the player's own house")
		end)
		AH.ResetForTests()
	end)

	Test("IsNeutralAH follows the open house (Agio.IsNeutralAH is GetOpenHouse == neutral)", function()
		AH.ResetForTests()
		AssertEq(Agio.IsNeutralAH(), false, "closed: not neutral")
		WithClient({ npc = true, group = nil }, function()
			AH.HandleShow()
		end)
		AssertEq(Agio.IsNeutralAH(), true, "open neutral house")
		AH.HandleClosed()
		AH.ResetForTests()
	end)
end
