-- Offline tests for the client's own texts (Agio.Strings.ClientText / ClientPattern): a format global becomes a Lua
-- pattern with its placeholders as captures, its magic characters escaped, and a missing global matches nothing and
-- is logged once. Loaded by tests/run.lua after the modules, which have built their patterns at load.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Strings = Agio.Strings
	local Buy = Agio.AH.Buy

	-- Records the warn logs of client globals while the test runs.
	local function CaptureClientWarns(fn)
		local realLog = Agio.Log
		local seen = {}
		Agio.Log = function(level, mod, evt, msg, data)
			if evt == "strings.client_missing" then
				seen[#seen + 1] = { level = level, global = data and data.global }
			end
		end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		assert(ok, err)
		return seen
	end

	Test("ClientPattern: the English won text from its own global extracts the item name", function()
		local saved = _G.ERR_AUCTION_WON_S
		_G.ERR_AUCTION_WON_S = "You have won an auction for %s."
		local pat = Strings.ClientPattern("ERR_AUCTION_WON_S")
		_G.ERR_AUCTION_WON_S = saved
		AssertTrue(pat ~= nil, "a pattern is built from the stub")
		AssertEq(string.match("You have won an auction for Linen Cloth.", pat), "Linen Cloth", "English sample, item name extracted")
		AssertEq(string.match("Subasta cancelada", pat), nil, "an unrelated line does not match")
		AssertEq(string.match(string.format(_G.ERR_AUCTION_WON_S, "[Lino]"), pat), nil, "the Spanish line does not match the English global")
	end)

	Test("ClientPattern: the Spanish won text from its own global extracts the item name", function()
		local pat = Strings.ClientPattern("ERR_AUCTION_WON_S")
		AssertEq(string.match(string.format(_G.ERR_AUCTION_WON_S, "[Lino]"), pat), "[Lino]", "Spanish sample, item name extracted")
		AssertEq(string.match("You have won an auction for Linen Cloth.", pat), nil, "the English line does not match the Spanish global")
		AssertEq(string.match("Subasta cancelada", pat), nil, "an unrelated line does not match")
	end)

	Test("ClientPattern: the module's won matcher follows the client global (Spanish stub)", function()
		AssertEq(Buy.IsAuctionWonMessage(string.format(_G.ERR_AUCTION_WON_S, "[Lino]")), true, "the client's won text")
		AssertEq(Buy.IsAuctionWonMessage("Subasta cancelada"), false, "an unrelated message")
		AssertEq(Buy.IsAuctionWonMessage(nil), false, "nil is safe")
		AssertEq(Buy.IsAuctionWonMessage(42), false, "a non-string is safe")
		local secret = string.format(_G.ERR_AUCTION_WON_S, "[Lino]")
		local savedSecret = _G.issecretvalue
		_G.issecretvalue = function(v) return v == secret end
		AssertEq(Buy.IsAuctionWonMessage(secret), false, "a secret message is never matched")
		_G.issecretvalue = savedSecret
	end)

	Test("ClientPattern: magic characters of the text are escaped and %% is a literal percent", function()
		local saved = _G.TW_TEST_FORMAT
		_G.TW_TEST_FORMAT = "Fee 5.5%% of (%s) + [1]?"
		local pat = Strings.ClientPattern("TW_TEST_FORMAT")
		_G.TW_TEST_FORMAT = saved
		AssertEq(string.match("Fee 5.5% of (Lino) + [1]?", pat), "Lino", "the literal text, the percent and the item name")
		AssertEq(string.match("Fee 5x5% of (Lino) + [1]?", pat), nil, "the dot is a dot, not any character")
		AssertEq(string.match("Fee 5.5% of (Lino) + 1", pat), nil, "brackets and the question mark are literal")
	end)

	Test("ClientPattern: %d and positional %1$s / %2$d captures come back in text order", function()
		local saved = _G.TW_TEST_FORMAT
		_G.TW_TEST_FORMAT = "Level %d reached"
		local pat = Strings.ClientPattern("TW_TEST_FORMAT")
		AssertEq(string.match("Level 12 reached", pat), "12", "a %d capture")
		AssertEq(string.match("Level x reached", pat), nil, "a %d capture needs a number")
		_G.TW_TEST_FORMAT = "%1$s bought %2$d"
		local positional = Strings.ClientPattern("TW_TEST_FORMAT")
		_G.TW_TEST_FORMAT = saved
		local name, count = string.match("Lino bought 3", positional)
		AssertEq(name, "Lino", "first capture")
		AssertEq(count, "3", "second capture")
	end)

	Test("ClientPattern: a missing global matches nothing and is logged once (warn)", function()
		local missing = "TW_TEST_MISSING_GLOBAL"
		_G[missing] = nil
		local warns = CaptureClientWarns(function()
			AssertEq(Strings.ClientPattern(missing), nil, "no pattern for a missing global")
			AssertEq(Strings.ClientPattern(missing), nil, "still none on the second call")
			AssertEq(Strings.ClientText(missing), nil, "no text either")
		end)
		AssertEq(#warns, 1, "exactly one warn log for the missing global")
		AssertEq(warns[1].level, "warn", "the log is at warn")
		AssertEq(warns[1].global, missing, "the log names the global")
	end)

	Test("ClientPattern: AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE, English stub, matches its sample and nothing else", function()
		local saved = _G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE
		_G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE = "This item is no longer available."
		local pat = Strings.ClientPattern("AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE")
		_G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE = saved
		AssertTrue(pat ~= nil, "a pattern is built from the stub")
		AssertTrue(string.find("This item is no longer available.", pat) ~= nil, "the English sample matches")
		AssertEq(string.find("Este objeto ya no está disponible.", pat), nil, "the Spanish line does not match the English global")
		AssertEq(string.find("Price updated to the cheapest available.", pat), nil, "an unrelated line does not match")
		AssertEq(string.find("You won an auction for Linen Cloth", pat), nil, "a won line does not match")
	end)

	Test("ClientPattern: AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE, Spanish stub, matches its sample and nothing else", function()
		local saved = _G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE
		_G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE = "El objeto ya no está disponible."
		local pat = Strings.ClientPattern("AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE")
		_G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE = saved
		AssertTrue(string.find("El objeto ya no está disponible.", pat) ~= nil, "the Spanish sample matches")
		AssertEq(string.find("This item is no longer available.", pat), nil, "the English line does not match the Spanish global")
		AssertEq(string.find("Precio actualizado al más barato disponible.", pat), nil, "an unrelated line does not match")
	end)

	Test("Strings: the default auction name is Subasta on a Spanish client and Auction on an English one", function()
		local prevLocale = _G.GetLocale
		_G.GetLocale = function() return "esMX" end
		AssertEq(Strings.T("auction_adapter", "default_auction_name"), "Subasta", "the Spanish text")
		_G.GetLocale = function() return "enUS" end
		AssertEq(Strings.T("auction_adapter", "default_auction_name"), "Auction", "the English text")
		_G.GetLocale = prevLocale
	end)
end
