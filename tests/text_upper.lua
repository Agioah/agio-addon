-- Uppercase of the texts (Agio.Theme.Text.Upper, the capitals of the labels): the letters of the translated languages
-- (de, fr, it, pt, ru) get their capitals, ASCII works as before, and the other scripts pass through unchanged.
return function(Test, AssertEq, AssertTrue)

Test("text upper: the accents of de, fr, it and pt get their capitals", function()
	local Text = Agio.Theme.Text
	AssertEq(Text.Upper("preços por leilão"), "PREÇOS POR LEILÃO", "pt accents")
	AssertEq(Text.Upper("Größe"), "GRÖßE", "de umlaut, sharp s kept")
	AssertEq(Text.Upper("café à côté où"), "CAFÉ À CÔTÉ OÙ", "fr accents")
	AssertEq(Text.Upper("città è più"), "CITTÀ È PIÙ", "it accents")
	AssertEq(Text.Upper("œuvre ÿ"), "ŒUVRE Ÿ", "ligature and y with diaeresis")
	AssertEq(Text.Upper("ñandú"), "ÑANDÚ", "Spanish letters still work")
end)

Test("text upper: the Cyrillic letters of ru get their capitals, yo included", function()
	local Text = Agio.Theme.Text
	AssertEq(Text.Upper("Персональный"), "ПЕРСОНАЛЬНЫЙ", "ru word")
	AssertEq(Text.Upper("ёж, ѐ, Ъ"), "ЁЖ, Ѐ, Ъ", "yo, the low-case ie with grave, hard sign")
	AssertEq(Text.Upper("Найти/добавить (через ;)"), "НАЙТИ/ДОБАВИТЬ (ЧЕРЕЗ ;)", "ru label")
end)

Test("text upper: ASCII, the sharp s and the other scripts are unchanged", function()
	local Text = Agio.Theme.Text
	AssertEq(Text.Upper("Agio 12 g"), "AGIO 12 G", "ascii")
	AssertEq(Text.Upper("ß"), "ß", "sharp s has no single-letter capital here")
	AssertEq(Text.Upper("한국어 中文"), "한국어 中文", "korean and chinese")
	AssertEq(Text.Upper(nil), "", "nil")
	AssertEq(Text.Upper(42), "42", "a number")
end)

Test("text upper: a broken byte sequence passes through", function()
	local Text = Agio.Theme.Text
	AssertEq(Text.Upper("a\195"), "A\195", "a lone lead byte at the end")
	AssertEq(Text.Upper("a\195x"), "A\195X", "a lead byte before ascii")
end)

end
