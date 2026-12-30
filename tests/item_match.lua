-- Agio.ItemMatch, the one item search of every window (SPEC R-S1): a query split on ";" matches when any part is a plain
-- substring of the item name, with case and Spanish accents folded and empty parts dropped.
return function(Test, AssertEq, AssertTrue)

local M = Agio.ItemMatch

Test("ItemMatch: case and accents are folded on both sides", function()
	AssertEq(M.Normalize("Paño de LINO"), "pano de lino", "accents and case fold")
	AssertEq(M.Normalize("ÁÉÍÓÚ Ññ Üç"), "aeiou nn uc", "the capital accents fold too")
	AssertEq(M.Normalize(nil), "", "nil normalises to the empty text")
	AssertTrue(M.Matches("Paño de lino", "PANO"), "a query without accents finds the accented name")
	AssertTrue(M.Matches("Pano de lino", "paño"), "an accented query finds the plain name")
end)

Test("ItemMatch: a semicolon query matches when any part matches", function()
	AssertTrue(M.Matches("Paño de lino", "seda; LINO"), "the second part matches")
	AssertTrue(not M.Matches("Paño de lino", "seda; cuero"), "no part matches")
	local parts = M.Parse(" seda ;; ; lino ")
	AssertEq(#parts, 2, "empty parts are dropped")
	AssertEq(parts[1], "seda", "a part is trimmed")
end)

Test("ItemMatch: an empty query matches everything, an empty name nothing", function()
	AssertTrue(M.Matches("Paño de lino", ""), "the empty query matches")
	AssertTrue(M.Matches("Paño de lino", " ; "), "a query of empty parts matches")
	AssertTrue(M.Matches("Paño de lino", nil), "no query matches")
	AssertTrue(not M.Matches("", "lino"), "an empty name does not match a query")
	AssertTrue(not M.Matches(nil, "lino"), "a missing name does not match a query")
end)

Test("ItemMatch: lingote and ingot also search the client's bar names (whole words, one way for ingot)", function()
	AssertTrue(M.Matches("Barra de cobre", "lingote de cobre"), "lingote de cobre finds Barra de cobre")
	AssertTrue(M.Matches("Lingote de cobre", "barra de cobre"), "the reverse: barra finds lingote")
	AssertTrue(M.Matches("Barras de cobre", "lingotes de cobre"), "the plural pair: lingotes finds barras")
	AssertTrue(M.Matches("Bar of Gold", "ingot"), "ingot finds bar")
	AssertTrue(not M.Matches("Ingot of Gold", "bar"), "bar does not find ingot: the synonym is one way")
	AssertTrue(M.Matches("Barrana de cobre", "barrana de cobre"), "a query word that only starts with bar is searched as it is")
	AssertEq(#M.Parse("barrana de cobre"), 1, "barrana does not become barra: no synonym for a longer word")
	AssertEq(#M.Parse("lingotero"), 1, "lingotero does not become a synonym either")
	AssertEq(#M.Parse("lingote de cobre"), 2, "the synonym is one more part: an alternative")
	AssertEq(#M.Parse("cobre"), 1, "a query without a synonym word keeps its parts")
	AssertEq(M.Parse("lingote de cobre")[2], "barra de cobre", "the alternative keeps the rest of the part")
	AssertEq(#M.Parse("lingote; barra"), 4, "each part gets its own alternatives")
end)

Test("ItemMatch: a parsed query is reused for many names, and its text is plain", function()
	local parts = M.Parse("lino;seda")
	AssertTrue(M.Matches("Paño de lino", parts), "the parsed query matches the first name")
	AssertTrue(M.Matches("Paño de seda", parts), "the parsed query matches the second name")
	AssertTrue(not M.Matches("Paño de lana", parts), "the parsed query does not match a third name")
	AssertTrue(not M.Matches("lino", "["), "a pattern character is plain text, not a Lua pattern")
	AssertTrue(M.Matches("Frasco [raro]", "[raro"), "a bracket in the query is found as text")
end)

-- Issue #251 table (excluding comma separator row "runa, lino", which is not decided yet).
local ISSUE_CASES = {
	{ query = "LINGOTE", item = "Lingote de cobre" },
	{ query = "pocion", item = "Poción de sanación" },
	{ query = "runi; lino", item = "Paño de lino" },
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

local function WideTwoPass(item, query, opts)
	local parts = M.ParseWide(query, opts)
	if M.MatchesWide(item, parts, false) then
		return true
	end
	if parts.hasFuzzy then
		return M.MatchesWide(item, parts, true)
	end
	return false
end

Test("ItemMatch wide: passes every decided row of issue #251", function()
	for i = 1, #ISSUE_CASES do
		local c = ISSUE_CASES[i]
		AssertTrue(WideTwoPass(c.item, c.query), string.format("wide match failed: %q -> %q", c.query, c.item))
	end
	AssertTrue(not WideTwoPass("Paño de lino", "runa, lino"), "comma must not separate searches")
end)

Test("ItemMatch wide: plural and fuzzy options can be turned off independently", function()
	AssertTrue(not WideTwoPass("Lingote de cobre", "lingotes de cobre", { plural = false, fuzzy = false }), "plural=false disables plural match")
	AssertTrue(WideTwoPass("Lingote de cobre", "cobre lingote", { plural = false }), "plural=false keeps word reordering")
	AssertTrue(not WideTwoPass("Lingote de cobre", "lingoe de cobre", { fuzzy = false }), "fuzzy=false disables typo correction")
	AssertTrue(not WideTwoPass("Copper Bar", "coper bar", { fuzzy = false }), "fuzzy=false disables English typo correction")
	AssertTrue(WideTwoPass("Lingote de cobre", "lingotes de cobre", { fuzzy = false }), "fuzzy=false keeps plural match")
	AssertTrue(WideTwoPass("Lingote de cobre", "lingote  cobre", { plural = false, fuzzy = false }), "core reordering/spaces stay on")
end)

Test("ItemMatch wide: exact and starts-with rank before inner and typo matches", function()
	local qExact = M.ParseWide("cobre")
	local rStart = M.ClassifyWide("Cobre puro", qExact, false)
	local rWord = M.ClassifyWide("Lingote de cobre", qExact, false)
	local rInner = M.ClassifyWide("Recobre", qExact, false)
	AssertTrue(rStart ~= nil and rWord ~= nil and rInner ~= nil, "all three match")
	AssertTrue(rStart < rWord and rWord < rInner, "start < word start < inner")

	local qTypo = M.ParseWide("lingoe")
	local rFuzzy = M.ClassifyWide("Lingote de cobre", qTypo, true)
	AssertEq(rFuzzy, 4, "fuzzy match ranks last (4)")
end)

Test("ItemMatch wide fast paths: ItemFinder, BrowseIndex and ItemCatalog match the issue #251 table", function()
	local Finder = Agio.UI and Agio.UI.ItemFinder
	local BrowseIndex = Agio.AH and Agio.AH.BrowseIndex
	local Catalog = Agio.ItemCatalog
	for i = 1, #ISSUE_CASES do
		local c = ISSUE_CASES[i]
		local id = 990000 + i
		if Finder and Finder.Rank then
			local hits = Finder.Rank(c.query, { { id = id, name = c.item, units = 1 } })
			AssertTrue(#hits == 1, string.format("ItemFinder.Rank failed: %q -> %q", c.query, c.item))
		end
		if BrowseIndex and BrowseIndex.StartNameSearch then
			local got = nil
			BrowseIndex.StartNameSearch({ entries = { { id = id, name = c.item } } }, c.query, function(hits)
				got = hits
			end, 10)
			AssertTrue(got ~= nil and #got == 1, string.format("BrowseIndex.StartNameSearch failed: %q -> %q", c.query, c.item))
		end
		if Catalog and Catalog.SearchSellable then
			local isTypo = (c.query == "lingoe de cobre" or c.query == "coper bar")
			local hits = Catalog.SearchSellable(c.query, {
				limit = 10,
				isKnown = function() return true end,
				extra = { { id = id, name = c.item } },
			})
			if isTypo then
				AssertEq(#hits, 0, string.format("ItemCatalog.SearchSellable skips fuzzy for frame budget: %q", c.query))
			else
				AssertTrue(#hits >= 1, string.format("ItemCatalog.SearchSellable failed: %q -> %q", c.query, c.item))
			end
		end
	end
end)

Test("ItemMatch strict: SearchNames and AuctionApi.ResolveItemID stay strict", function()
	local Catalog = Agio.ItemCatalog
	local Api = Agio.AH and Agio.AH.Api
	if not Catalog or not Catalog.SearchNames then
		return
	end
	Catalog.StoreForTests(991001, { name = "Lingote de cobre", quality = 1, icon = 134400 })
	if Catalog.BuildIndex then
		Catalog.BuildIndex()
	end
	if Catalog.IsIndexReady and Catalog.IsIndexReady() then
		AssertEq(#Catalog.SearchNames("lingote de cobre", 5), 1, "SearchNames finds exact continuous substring")
		AssertEq(#Catalog.SearchNames("cobre lingote", 5), 0, "SearchNames does not reorder words")
		AssertEq(#Catalog.SearchNames("lingoe de cobre", 5), 0, "SearchNames does not apply fuzzy correction")
		if Api and Api.ResolveItemID then
			AssertEq(Api.ResolveItemID("lingote de cobre"), 991001, "ResolveItemID resolves exact strict match")
			AssertEq(Api.ResolveItemID("cobre lingote"), nil, "ResolveItemID rejects reordered wide query")
		end
	end
end)

Test("ItemMatch wide: ItemFinder incremental narrowing matches fresh search letter by letter", function()
	local Finder = Agio.UI and Agio.UI.ItemFinder
	if not Finder or not Finder.SearchForTests or not Finder.Rank then
		return
	end
	local items = {
		{ id = 992001, name = "Axe Delirium", units = 1 },
		{ id = 992002, name = "Xarope Especial", units = 1 },
		{ id = 992003, name = "Barra de cobre", units = 1 },
		{ id = 992004, name = "Lingote de oro", units = 1 },
	}
	local owned = {}
	for i = 1, #items do
		owned[items[i].id] = 1
		if Agio.ItemCatalog and Agio.ItemCatalog.StoreForTests then
			Agio.ItemCatalog.StoreForTests(items[i].id, { name = items[i].name, quality = 1, icon = 134400 })
		end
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

Test("ItemMatch wide: FilterWide and MailAlts.AddChoices share two-pass fuzzy fallback", function()
	local list = { { name = "Lingote de cobre" }, { name = "Paño de lino" } }
	local hits = M.FilterWide(list, "lingoe cobre", function(it, parts, allowFuzzy)
		return M.MatchesWide(it.name, parts, allowFuzzy)
	end)
	AssertEq(#hits, 1, "FilterWide falls back to fuzzy when exact pass has 0 hits")
	AssertEq(hits[1].name, "Lingote de cobre", "FilterWide returns the typo match")
	local Alts = Agio.MODULES and Agio.MODULES.MailAlts
	if Alts and Alts.AddChoices then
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
	end
end)

Test("ItemMatch strict: saved mail text rules keep exact substring behaviour", function()
	AssertTrue(M.Matches("Lingote de cobre", "lingote de cobre"), "strict matches continuous substring")
	AssertTrue(not M.Matches("Lingote de cobre", "lingote cobre"), "strict does not reorder or skip words")
	AssertTrue(not M.Matches("Lingote de cobre", "cobre lingote"), "strict does not match reversed words")
	AssertTrue(not M.Matches("Lingote de cobre", "lingotes de cobre"), "strict does not match plural")
	AssertTrue(not M.Matches("Lingote de cobre", "lingoe de cobre"), "strict does not apply fuzzy correction")
	local Alts = Agio.MODULES and Agio.MODULES.MailAlts
	if Alts and Alts.TargetOf then
		local rules = {
			{ kind = "text", v = "lingote de cobre", alt = "Miner" },
			{ kind = "text", v = "cobre lingote", alt = "WrongAlt" },
		}
		local hit = Alts.TargetOf({ itemID = 2840, name = "Lingote de cobre" }, rules, "MarketAlt")
		local alt = type(hit) == "table" and hit.alt or hit
		AssertEq(alt, "Miner", "saved text rule routes strictly")
	end
end)

Test("ItemFinder fuzzy limit: skips typing correction above MAX_FUZZY_POOL", function()
	local Finder = Agio.UI and Agio.UI.ItemFinder
	if not Finder or not Finder.Rank or not Finder.MAX_FUZZY_POOL then
		return
	end
	local limit = Finder.MAX_FUZZY_POOL
	local entries = { { id = 1, name = "Lingote de cobre", units = 1 } }
	AssertEq(#Finder.Rank("lingoe cobre", entries), 1, "fuzzy runs when pool <= MAX_FUZZY_POOL")
	for i = 2, limit + 1 do
		entries[i] = { id = i, name = "Item " .. i, units = 1 }
	end
	AssertEq(#Finder.Rank("lingoe cobre", entries), 0, "fuzzy is skipped when pool > MAX_FUZZY_POOL")
	AssertEq(#Finder.Rank("cobre lingote", entries), 1, "normal wide match still runs above MAX_FUZZY_POOL")
end)

end
