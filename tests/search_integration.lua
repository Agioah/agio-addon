-- Integration tests for wide and strict search across modules (#251, #255).
-- Loaded at the end of tests/run.lua after every module exists: no guards, no early returns.
return function(Test, AssertEq, AssertTrue)
	local Finder = assert(Agio.UI.ItemFinder, "ItemFinder must be loaded")
	local BrowseIndex = assert(Agio.MODULES.BrowseIndex, "BrowseIndex must be loaded")
	local Catalog = assert(Agio.ItemCatalog, "ItemCatalog must be loaded")
	local Api = assert(Agio.AuctionApi, "AuctionApi must be loaded")
	local Alts = assert(Agio.MODULES.MailAlts, "MailAlts must be loaded")

	-- Issue #251 table (now including comma separator row "runa, lino").
	local ISSUE_CASES = {
		{ query = "LINGOTE", item = "Lingote de cobre" },
		{ query = "pocion", item = "Poción de sanación" },
		{ query = "runi; lino", item = "Paño de lino" },
		{ query = "runa, lino", item = "Paño de lino" },
		{ query = "lingote cobre", item = "Lingote de cobre" },
		{ query = "cobre lingote", item = "Lingote de cobre" },
		{ query = "bar copper", item = "Copper Bar" },
		{ query = "ling cob", item = "Lingote de cobre" },
		{ query = "lingote  cobre", item = "Lingote de cobre" },
		{ query = "lingotes de cobre", item = "Lingote de cobre" },
		{ query = "aceite zahori", item = "Aceite de zahorí" },
		{ query = "wizards oil", item = "Wizard's Oil" },
		{ query = "lingoe de cobre", item = "Lingote de cobre" },
		{ query = "coper bar", item = "Copper Bar" },
		{ query = "медный", item = "Медный слиток" },
	}

	Test("Search integration: ItemFinder, BrowseIndex and ItemCatalog match the issue #251 table", function()
		for i = 1, #ISSUE_CASES do
			local c = ISSUE_CASES[i]
			local id = 990000 + i
			local rankHits = Finder.Rank(c.query, { { id = id, name = c.item, units = 1 } })
			AssertEq(#rankHits, 1, string.format("ItemFinder.Rank failed: %q -> %q", c.query, c.item))

			local browseHits = nil
			BrowseIndex.StartNameSearch({ entries = { { id = id, name = c.item } } }, c.query, function(hits)
				browseHits = hits
			end, 10)
			AssertTrue(browseHits ~= nil and #browseHits == 1, string.format("BrowseIndex.StartNameSearch failed: %q -> %q", c.query, c.item))

			local isTypo = (c.query == "lingoe de cobre" or c.query == "coper bar")
			local catHits = Catalog.SearchSellable(c.query, {
				limit = 10,
				isKnown = function() return true end,
				extra = { { id = id, name = c.item } },
			})
			if isTypo then
				AssertEq(#catHits, 0, string.format("ItemCatalog.SearchSellable skips fuzzy for frame budget: %q", c.query))
			else
				AssertTrue(#catHits >= 1, string.format("ItemCatalog.SearchSellable failed: %q -> %q", c.query, c.item))
			end
		end
	end)

	Test("Search integration: SearchNames and AuctionApi.ResolveItemID stay strict", function()
		Catalog.StoreForTests(991001, { name = "Lingote de cobre", quality = 1, icon = 134400 })
		Catalog.BuildIndex()
		AssertEq(Catalog.IsIndexReady(), true, "ItemCatalog index must be ready")
		AssertEq(#Catalog.SearchNames("lingote de cobre", 5), 1, "SearchNames finds exact continuous substring")
		AssertEq(#Catalog.SearchNames("cobre lingote", 5), 0, "SearchNames does not reorder words")
		AssertEq(#Catalog.SearchNames("lingoe de cobre", 5), 0, "SearchNames does not apply fuzzy correction")
		AssertEq(Api.ResolveItemID("lingote de cobre"), 991001, "ResolveItemID resolves exact strict match")
		AssertEq(Api.ResolveItemID("cobre lingote"), nil, "ResolveItemID rejects reordered wide query")
		AssertEq(Api.ResolveItemID("lingoe de cobre"), nil, "ResolveItemID rejects fuzzy wide query")
	end)

	Test("Search integration: ItemFinder incremental narrowing matches fresh search letter by letter", function()
		local items = {
			{ id = 992001, name = "Axe Delirium", units = 1 },
			{ id = 992002, name = "Xarope Especial", units = 1 },
			{ id = 992003, name = "Barra de cobre", units = 1 },
			{ id = 992004, name = "Lingote de oro", units = 1 },
		}
		local owned = {}
		for i = 1, #items do
			owned[items[i].id] = 1
			Catalog.StoreForTests(items[i].id, { name = items[i].name, quality = 1, icon = 134400 })
		end
		Finder.SetOwnedForTests(owned)
		local function IdList(list)
			local out = {}
			for i = 1, #list do
				out[#out + 1] = tostring(list[i].id)
			end
			table.sort(out)
			return table.concat(out, ",")
		end
		local sequences = {
			{ "x", "x ", "x d", "x de" },
			{ "d", "de", "de ", "de c", "de co", "de cob" },
			{ "l", "li", "lin", "ling", "lingo", "lingot", "lingote" },
		}
		for s = 1, #sequences do
			local seq = sequences[s]
			-- Reset previous narrowing state between sequences.
			Finder.SearchForTests("zzzzqqqqxx")
			for k = 1, #seq do
				local q = seq[k]
				local got = Finder.SearchForTests(q)
				local fresh = Finder.Rank(q, items)
				AssertEq(IdList(got), IdList(fresh), string.format("incremental %q matches fresh search", q))
			end
		end
		Finder.SetOwnedForTests({})
	end)

	Test("Search integration: MailAlts.AddChoices finds typo match through FilterWide", function()
		local choices = Alts.AddChoices("Miner", "lingoe cobre", {
			rules = {},
			bag = { { itemID = 2840, name = "Lingote de cobre" } },
		})
		local found = false
		for i = 1, #choices do
			if choices[i].kind == "item" and choices[i].v == 2840 then
				found = true
			end
		end
		AssertTrue(found, "MailAlts.AddChoices finds typo match through FilterWide")
	end)

	Test("Search integration: MailAlts.TargetOf keeps saved text rules strict", function()
		local rules = {
			{ kind = "text", v = "lingote de cobre", alt = "Miner" },
			{ kind = "text", v = "cobre lingote", alt = "WrongAlt" },
		}
		local hit = Alts.TargetOf({ itemID = 2840, name = "Lingote de cobre" }, rules, "MarketAlt")
		local alt = type(hit) == "table" and hit.alt or hit
		AssertEq(alt, "Miner", "saved text rule routes strictly")
		local miss = Alts.TargetOf({ itemID = 2840, name = "Lingote de cobre" }, {
			{ kind = "text", v = "cobre lingote", alt = "WrongAlt" },
		}, "MarketAlt")
		local missAlt = type(miss) == "table" and miss.alt or miss
		AssertEq(missAlt, "MarketAlt", "reordered text rule does not match and falls back to market alt")
		local commaMiss = Alts.TargetOf({ itemID = 2589, name = "Paño de lino" }, {
			{ kind = "text", v = "runa, lino", alt = "WrongAlt" },
		}, "MarketAlt")
		local commaAlt = type(commaMiss) == "table" and commaMiss.alt or commaMiss
		AssertEq(commaAlt, "MarketAlt", "comma in saved text rule is NOT a separator")
	end)

	Test("Search integration: full item name with comma ranks first and comma resets narrowing", function()
		local full = "Thunderfury, Blessed Blade of the Windseeker"
		local items = {
			{ id = 996001, name = "Blessed Blade of the Windseeker", units = 1 },
			{ id = 996002, name = "Thunderfury Replica", units = 1 },
			{ id = 996003, name = full, units = 1 },
		}
		local ranked = Finder.Rank(full, items)
		AssertEq(#ranked, 3, "full name and both halves match")
		AssertEq(ranked[1].id, 996003, "ItemFinder.Rank puts full comma name first")

		local catHits = Catalog.SearchSellable(full, {
			limit = 10,
			isKnown = function() return true end,
			extra = items,
		})
		AssertEq(catHits[1].id, 996003, "ItemCatalog.SearchSellable puts full comma name first")

		Catalog.StoreForTests(996010, { name = "Paño de lino", quality = 1, icon = 134400 })
		Catalog.StoreForTests(996011, { name = "Barra de cobre", quality = 1, icon = 134400 })
		Finder.SetOwnedForTests({ [996010] = 1, [996011] = 1 })
		AssertEq(#Finder.SearchForTests("lino"), 1, "first query matches lino only")
		AssertEq(#Finder.SearchForTests("lino, cobre"), 2, "adding comma widens search instead of narrowing")
		Finder.SetOwnedForTests({})
	end)

	Test("Search integration: ItemFinder skips typing correction above MAX_FUZZY_POOL in Rank and SearchForTests", function()
		local limit = Finder.MAX_FUZZY_POOL
		local entries = { { id = 995001, name = "Lingote de cobre", units = 1 } }
		Catalog.StoreForTests(995001, { name = "Lingote de cobre", quality = 1, icon = 134400 })
		AssertEq(#Finder.Rank("lingoe cobre", entries), 1, "Rank runs fuzzy when pool <= MAX_FUZZY_POOL")

		local owned = { [995001] = 1 }
		Finder.SetOwnedForTests(owned)
		AssertEq(#Finder.SearchForTests("lingoe cobre"), 1, "SearchForTests runs fuzzy when pool <= MAX_FUZZY_POOL")

		for i = 2, limit + 1 do
			local id = 995000 + i
			local name = "Item " .. i
			entries[i] = { id = id, name = name, units = 1 }
			owned[id] = 1
			Catalog.StoreForTests(id, { name = name, quality = 1, icon = 134400 })
		end
		AssertEq(#Finder.Rank("lingoe cobre", entries), 0, "Rank skips fuzzy when pool > MAX_FUZZY_POOL")
		AssertEq(#Finder.Rank("cobre lingote", entries), 1, "Rank keeps normal wide match above MAX_FUZZY_POOL")

		Finder.SetOwnedForTests(owned)
		AssertEq(#Finder.SearchForTests("lingoe cobre"), 0, "SearchForTests skips fuzzy when pool > MAX_FUZZY_POOL")
		AssertEq(#Finder.SearchForTests("cobre lingote"), 1, "SearchForTests keeps normal wide match above MAX_FUZZY_POOL")
		Finder.SetOwnedForTests({})
	end)
end
