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

end
