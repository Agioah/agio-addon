-- Offline tests of the level of the loot log lines of the farm addon: a loot line that is counted (loot.recorded, and the
-- session line farm.item.added) and one that is not (loot.skipped, farm.loot.skipped) are logged at debug, never at info. The
-- fast loot slot lines (fastloot.slot.left) are debug too. Loaded by tests/run.lua:
--   assert(loadfile("../tests/farm_loot_log.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local L = Agio.FarmSession
	local Events = Agio.Events

	local function ReadFile(path)
		local f = io.open(path, "rb")
		AssertTrue(f ~= nil, "cannot open " .. path)
		local text = f:read("*a")
		f:close()
		return text
	end

	local function Link(id, name)
		return "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[" .. name .. "]|h|r"
	end

	-- Every Agio.Log call made while fn runs: { level, evt }. The modules call Agio.Log by name, so the wrapper sees them all.
	local function Capture(fn)
		local lines = {}
		local saved = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			lines[#lines + 1] = { level = level, evt = evt }
			return saved(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = saved
		if not ok then
			error(err, 0)
		end
		return lines
	end

	Test("Loot lines: a counted and a skipped loot line are logged at debug; none of the loot lines is at info", function()
		local savedUnit, savedFarm = _G.UnitName, _G.AgioFarmDB
		_G.UnitName = function() return "Tester" end
		_G.AgioFarmDB = nil
		L.ResetForTests()
		L.Start()
		local lines = Capture(function()
			Events.FireWoWEventForTests("CHAT_MSG_LOOT", "Recibes botín: " .. Link(4242, "Prueba") .. ".", "Tester", "", "", "Tester")
			Events.FireWoWEventForTests("CHAT_MSG_LOOT", "Bob recibe botín: " .. Link(4242, "Prueba") .. ".", "Bob", "", "", "Bob")
		end)
		L.ResetForTests()
		_G.UnitName, _G.AgioFarmDB = savedUnit, savedFarm

		local recorded, skipped, added = nil, nil, nil
		for i = 1, #lines do
			local l = lines[i]
			if l.evt == "loot.recorded" then
				recorded = recorded or l
			elseif l.evt == "loot.skipped" then
				skipped = skipped or l
			elseif l.evt == "farm.item.added" then
				added = added or l
			end
			if (l.evt:match("^loot%.") or l.evt:match("^farm%.item") or l.evt:match("^farm%.loot")) then
				AssertEq(l.level == "info", false, l.evt .. " is logged at info")
			end
		end
		AssertTrue(recorded ~= nil, "the counted line is logged as loot.recorded")
		AssertEq(recorded.level, "debug", "loot.recorded is debug")
		AssertTrue(skipped ~= nil, "the other player's line is logged as loot.skipped")
		AssertEq(skipped.level, "debug", "loot.skipped is debug")
		AssertTrue(added ~= nil, "the session counts the line as farm.item.added")
		AssertEq(added.level, "debug", "farm.item.added is debug")
	end)

	Test("Loot lines: the loot feed and fast loot write their per-line lines at debug (source check)", function()
		local feed = ReadFile("Agio_Farm/Core/LootFeed.lua")
		AssertTrue(feed:find('Agio.Log("debug", LOG, "loot.recorded"', 1, true) ~= nil, "loot.recorded is debug")
		AssertTrue(feed:find('Agio.Log("debug", LOG, "loot.skipped"', 1, true) ~= nil, "loot.skipped is debug")
		AssertEq(feed:find('"info", LOG, "loot.recorded"', 1, true), nil, "no recorded line of the feed is info")
		AssertEq(feed:find('"info", LOG, "loot.skipped"', 1, true), nil, "no skipped line of the feed is info")
		local fast = ReadFile("Agio/Core/FastLoot.lua")
		AssertTrue(fast:find('Agio.Log("debug", MODULE, "fastloot.slot.left"', 1, true) ~= nil, "fastloot.slot.left is debug")
		AssertEq(fast:find('"info", MODULE, "fastloot.slot', 1, true), nil, "no fast loot slot line is info")
	end)
end
