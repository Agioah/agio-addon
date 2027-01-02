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

Test("ItemMatch wide: passes every row of issue #251 including comma separator", function()
	for i = 1, #ISSUE_CASES do
		local c = ISSUE_CASES[i]
		AssertTrue(WideTwoPass(c.item, c.query), string.format("wide match failed: %q -> %q", c.query, c.item))
	end
end)

Test("ItemMatch wide: comma handling drops empty parts and keeps strict matcher semicolon-only", function()
	AssertEq(#M.ParseWide(", , ; ,"), 0, "only commas/semicolons/spaces produces an empty query")
	AssertEq(#M.ParseWide(",cobre,"), 1, "leading and trailing commas produce no empty part")
	AssertEq(#M.ParseWide("cobre,, , lino"), 2, "doubled commas produce no empty part")
	AssertTrue(not WideTwoPass("Hierro", ",cobre,"), "leading/trailing commas do not match unrelated items")
	AssertTrue(WideTwoPass("Paño de lino", "runa, lino"), "wide match separates on comma")
	AssertTrue(WideTwoPass("Paño de lino", "runa; lino"), "wide match still separates on semicolon")
	AssertTrue(not M.Matches("Paño de lino", "runa, lino"), "strict match does NOT separate on comma")
	AssertEq(#M.Parse("runa, lino"), 1, "strict Parse keeps comma inside one part")
	AssertTrue(M.Matches("Paño de lino", "runa; lino"), "strict match still separates on semicolon")
	AssertEq(#M.ParseWide("runa，lino"), 1, "full-width comma is out of scope")
	AssertEq(#M.ParseWide("runa،lino"), 1, "Arabic comma is out of scope")
end)

Test("ItemMatch wide: a full item name with a comma ranks strictly before half matches", function()
	local full = "Thunderfury, Blessed Blade of the Windseeker"
	local parsed = M.ParseWide(full)
	AssertEq(parsed.fullQuery, "thunderfury, blessed blade of the windseeker", "fullQuery keeps the comma")
	local rFull = M.ClassifyWide(full, parsed, false)
	local rHalf = M.ClassifyWide("Blessed Blade of the Windseeker", parsed, false)
	local rFirst = M.ClassifyWide("Thunderfury Replica", parsed, false)
	AssertEq(rFull, 0, "exact full name with comma ranks 0")
	AssertTrue(rHalf ~= nil and rFull < rHalf, "full name beats second-half match")
	AssertTrue(rFirst ~= nil and rFull < rFirst, "full name beats first-half match")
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

Test("ItemMatch wide: FilterWide falls back to fuzzy when exact pass has 0 hits", function()
	local list = { { name = "Lingote de cobre" }, { name = "Paño de lino" } }
	local hits = M.FilterWide(list, "lingoe cobre", function(it, parts, allowFuzzy)
		return M.MatchesWide(it.name, parts, allowFuzzy)
	end)
	AssertEq(#hits, 1, "FilterWide falls back to fuzzy when exact pass has 0 hits")
	AssertEq(hits[1].name, "Lingote de cobre", "FilterWide returns the typo match")
end)

Test("ItemMatch strict: keeps exact continuous substring behaviour", function()
	AssertTrue(M.Matches("Lingote de cobre", "lingote de cobre"), "strict matches continuous substring")
	AssertTrue(not M.Matches("Lingote de cobre", "lingote cobre"), "strict does not reorder or skip words")
	AssertTrue(not M.Matches("Lingote de cobre", "cobre lingote"), "strict does not match reversed words")
	AssertTrue(not M.Matches("Lingote de cobre", "lingotes de cobre"), "strict does not match plural")
	AssertTrue(not M.Matches("Lingote de cobre", "lingoe de cobre"), "strict does not apply fuzzy correction")
end)

end
