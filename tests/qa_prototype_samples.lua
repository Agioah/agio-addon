-- Offline tests of the QA sample data generated from the design prototype (Agio_QA/Data/PrototypeSamples.lua, written by
-- the private design tools, extract-fixtures.mjs): the fixed capture clock, the series of every range with its three lines, the samples
-- that read the generated figures, a sample history that never reads the real clock, and the English texts of the mail.
-- Loaded by tests/run.lua after tests/qa_item_names.lua (the QA addon's files are loaded by tests/qa_tester.lua).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	AssertTrue(QA ~= nil and QA.PrototypeSamples ~= nil and QA.ClientClock ~= nil, "the generated samples and the QA clock are loaded")
	local GEN = QA.PrototypeSamples
	local Fixtures = QA.Fixtures
	local RANGES = { "1D", "7D", "14D", "30D", "60D", "90D" }
	local RANGE_POINTS = { ["1D"] = 24, ["7D"] = 28, ["14D"] = 14, ["30D"] = 30, ["60D"] = 60, ["90D"] = 90 }

	Test("QA samples: the generated file names the prototype's capture clock (UTC, 2026-12-16 14:32)", function()
		AssertEq(GEN.capture.epochSeconds, 1797431520, "the capture instant in epoch seconds")
		AssertEq(GEN.capture.timezone, "UTC", "the capture timezone")
		AssertEq(GEN.capture.iso, "2026-12-16T14:32:00Z", "the capture instant as written in qa-prototype-map.json")
	end)

	Test("QA samples: every sample item has the series of every range, with lowest, typical and long-term lines", function()
		for i = 1, #Fixtures.SAMPLES do
			local sample = Fixtures.SAMPLES[i]
			local gen = GEN.items[sample.proto]
			AssertTrue(gen ~= nil, "generated figures of " .. sample.proto)
			for r = 1, #RANGES do
				local range = RANGES[r]
				local line = gen.series[range]
				AssertTrue(line ~= nil, sample.proto .. " has the " .. range .. " series")
				AssertEq(#line.typical, RANGE_POINTS[range], sample.proto .. " " .. range .. " typical points")
				AssertEq(#line.lowest, RANGE_POINTS[range], sample.proto .. " " .. range .. " lowest points")
				AssertEq(#line.longTerm, RANGE_POINTS[range], sample.proto .. " " .. range .. " long-term points")
			end
		end
	end)

	Test("QA samples: the 7D and 1D history gives the three lines of the prototype, and the points are the generated ones", function()
		local sample = Fixtures.SELECTED
		local gen = GEN.items[sample.proto]
		local week = Fixtures.Series(sample, "7D")
		AssertEq(#week, 28, "7D has 28 six-hour points")
		AssertEq(week[1].lowest, gen.series["7D"].lowest[1], "7D first lowest is the prototype's")
		AssertEq(week[1].typical, gen.series["7D"].typical[1], "7D first typical is the prototype's")
		AssertEq(week[28].longTerm, gen.series["7D"].longTerm[28], "7D last long-term is the prototype's")
		local day = Fixtures.Series(sample, "1D")
		AssertEq(#day, 24, "1D has 24 hourly points")
		AssertEq(day[24].lowest, gen.series["1D"].lowest[24], "1D last lowest is the prototype's")
		AssertTrue(day[12].longTerm ~= nil, "1D keeps the long-term line")
	end)

	Test("QA samples: the sample history is anchored on the QA clock, not on the real one", function()
		local sample = Fixtures.SELECTED
		local restore = {}
		local function swap(owner, key, value)
			restore[#restore + 1] = { owner = owner, key = key, orig = owner[key] }
			owner[key] = value
		end
		local realTime = _G.time
		_G.time = function()
			return 0
		end
		-- The real references come back even when an assertion fails.
		local ok, err = pcall(function()
			QA.ClientClock.Install(swap)
			AssertEq(Agio.Client.Time(), GEN.capture.epochSeconds, "the QA clock answers the capture instant")
			AssertEq(Agio.Client.ServerTime(), GEN.capture.epochSeconds, "the QA server clock answers the capture instant")
			AssertEq(Fixtures.Now(), GEN.capture.epochSeconds, "the fixtures read the QA clock")
			local points = Fixtures.Series(sample, "1D")
			AssertEq(points[#points].at, math.floor(GEN.capture.epochSeconds / 3600), "the last hourly point is the capture hour")
		end)
		for i = #restore, 1, -1 do
			restore[i].owner[restore[i].key] = restore[i].orig
		end
		-- The stub still answers 0 here, so a client clock left in place would show as the capture instant.
		local restored = Agio.Client.Time()
		_G.time = realTime
		if not ok then
			error(err, 0)
		end
		AssertEq(restored, 0, "Teardown puts the client clock back (the stub answers 0 during this test)")
	end)

	Test("QA samples: the sample figures are the prototype's (sales, stock, offers, npc) and the offers are ascending", function()
		local hierro = Fixtures.SampleById(11370)
		local gen = GEN.items.hierro
		AssertEq(hierro.sales, gen.sales, "sales per day of Dark Iron Ore")
		AssertEq(hierro.bags, gen.bags, "bag count of Dark Iron Ore")
		AssertEq(hierro.npc, gen.npc, "NPC price of Dark Iron Ore")
		AssertEq(#hierro.offers, #gen.offers, "offers of Dark Iron Ore")
		for i = 2, #hierro.offers do
			AssertTrue(hierro.offers[i][1] >= hierro.offers[i - 1][1], "offer " .. i .. " is not cheaper than the one before")
		end
		local generated = 0
		for _ in pairs(GEN.items) do
			generated = generated + 1
		end
		AssertEq(#Fixtures.SAMPLES, generated, "one sample per generated item")
	end)

	Test("QA samples: the accounting, the farm loot and the mail name only sample items, and the mail has English texts", function()
		local known = {}
		for i = 1, #Fixtures.SAMPLES do
			known[Fixtures.SAMPLES[i].proto] = true
		end
		AssertTrue(#GEN.events > 0, "the accounting events of the 7 day period are generated")
		for i = 1, #GEN.events do
			local e = GEN.events[i]
			if e.id then
				AssertTrue(known[e.id], "event " .. i .. " names a sample item")
			end
		end
		for i = 1, #GEN.farm do
			for k = 1, #GEN.farm[i].loot do
				AssertTrue(known[GEN.farm[i].loot[k][1]], "farm session " .. i .. " loot is a sample item")
			end
		end
		local strings = Agio.Strings
		local realLang = strings.Lang
		strings.Lang = function()
			return "en"
		end
		local ok, err = pcall(function()
			local inbox = Fixtures.Inbox()
			AssertEq(inbox.GetInboxNumItems(), #GEN.letters, "one inbox row per generated letter")
			for i = 1, #GEN.letters do
				local _, _, sender, subject = inbox.GetInboxHeaderInfo(i)
				AssertTrue(sender ~= nil and sender ~= "", "letter " .. i .. " has an English sender")
				if GEN.letters[i].from == "Casa de subastas" then
					AssertEq(sender, "Auction House", "the auction house letter " .. i .. " is signed in English")
				end
				if GEN.letters[i].subj ~= "" then
					AssertTrue(subject ~= GEN.letters[i].subj, "letter " .. i .. " has an English subject")
				end
			end
		end)
		strings.Lang = realLang
		if not ok then
			error(err, 0)
		end
	end)
end
