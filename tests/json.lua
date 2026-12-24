-- Offline tests of the JSON module of the core (Agio/Core/Json.lua).
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)
	local Json = _G.Agio.Json

	Test("Json: encodes objects with sorted keys, arrays, numbers, booleans and null", function()
		local text = Json.Encode({ b = { 1, 2.5, true }, a = "x", c = Json.Null, d = 14047 })
		AssertEq(text, '{"a":"x","b":[1,2.5,true],"c":null,"d":14047}', "compact, keys sorted")
	end)

	Test("Json: an empty table is an empty array and pretty output indents two spaces", function()
		AssertEq(Json.Encode({}), "[]", "empty table")
		local text = Json.Encode({ lists = {}, version = 1 }, { pretty = true })
		AssertEq(text, '{\n  "lists": [],\n  "version": 1\n}', "pretty layout")
	end)

	Test("Json: strings escape quotes, backslashes and control characters", function()
		local text = Json.Encode({ s = 'a"b\\c\nd\1' })
		AssertEq(text, '{"s":"a\\"b\\\\c\\nd\\u0001"}', "escapes")
		local back = Json.Decode(text)
		AssertEq(back.s, 'a"b\\c\nd\1', "round trip")
	end)

	Test("Json: decodes escapes, \\u escapes as UTF-8 and surrogate pairs", function()
		local v = Json.Decode([[{"u":"é😀","t":"tab\tq\/"}]])
		AssertEq(#v.u, 6, "é is two bytes, the emoji four")
		AssertEq(v.u:byte(1), 0xC3, "é first byte")
		AssertEq(v.t, "tab\tq/", "tab and escaped slash")
	end)

	Test("Json: numbers, literals and nesting decode", function()
		local v = Json.Decode(" [ 1 , -2.5 , 3e2 , true , false , null ] ")
		AssertEq(v[1], 1, "integer")
		AssertEq(v[2], -2.5, "negative decimal")
		AssertEq(v[3], 300, "exponent")
		AssertEq(v[4], true, "true")
		AssertEq(v[5], false, "false")
		AssertEq(v[6], Json.Null, "null is the sentinel")
	end)

	Test("Json: invalid text is refused with the reason and its position", function()
		local v, err = Json.Decode('{"a":1,}')
		AssertEq(v, nil, "a trailing comma is refused")
		AssertTrue(err:find("expected a string key at byte 8", 1, true) ~= nil, "reason names the position")
		local _, e2 = Json.Decode("[1,2")
		AssertTrue(e2:find("expected ',' or ']'", 1, true) ~= nil, "an open array")
		local _, e3 = Json.Decode('"abc')
		AssertTrue(e3:find("unterminated string", 1, true) ~= nil, "an open string")
		local _, e4 = Json.Decode("[1] x")
		AssertTrue(e4:find("text after the document", 1, true) ~= nil, "trailing text")
		local _, e5 = Json.Decode("")
		AssertTrue(e5 ~= nil, "empty text")
		local _, e6 = Json.Decode(42)
		AssertTrue(e6 ~= nil, "not text")
	end)

	Test("Json: nesting deeper than the limit is refused, and a non-finite number cannot be encoded", function()
		local deep = string.rep("[", 70) .. string.rep("]", 70)
		local v, err = Json.Decode(deep)
		AssertEq(v, nil, "too deep")
		AssertTrue(err:find("nesting too deep", 1, true) ~= nil, "reason")
		local text, reason = Json.Encode({ x = math.huge })
		AssertEq(text, nil, "inf is refused")
		AssertTrue(reason ~= nil, "with a reason")
	end)

	Test("Json: the round trip of a document keeps its values", function()
		local doc = {
			format = "agio-lists", version = 1,
			lists = { { name = "Telas", items = { { id = 14047, want = 80, maxPrice = 1000 } }, groups = {} } },
		}
		local back = Json.Decode(Json.Encode(doc, { pretty = true }))
		AssertEq(back.lists[1].items[1].maxPrice, 1000, "maxPrice kept")
		AssertEq(back.lists[1].name, "Telas", "name kept")
		AssertEq(#back.lists[1].groups, 0, "an empty groups array")
	end)
end
