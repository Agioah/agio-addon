-- Offline tests of the core loot reader (Agio.LootFeed), run once per client language: esMX (the target client; the values are
-- the fixture's, and the crafted texts and the coin symbols are not verified in game yet) and enUS (the English client's
-- texts). Every pattern is read from the client globals at runtime, so the same cases must pass in both.
-- The reader follows MoneyLooter: one record per self chat line, the owner of the line must be the connected character
-- (the part before the realm), and the money is the wallet change since a checkpoint that moves on every money line and when a
-- blocking interaction closes; the coin text is read only when the wallet gives no change.
-- Covered: the self loot lines (single and multiple, looted, pushed, crafted), the interactions and the trade that stop the
-- pushed lines, battle pets, lines of another owner or without one; two consecutive lines of one ore (fast loot on and off);
-- the money (wallet change, coin text fallback, colour-blind symbols, thousand separators, the checkpoint at an interaction
-- close); the session id and the client time carried by each record; and the reason logged for every line not counted.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/loot_parsing.lua"))()(Test, AssertEq, AssertTrue)
-- The client globals, the UnitName, the Enum, the wallet and the configuration the cases touch are restored afterwards.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Events = Agio.Events
	local EVENTS = Agio.Contracts.EVENTS
	local LootFeed = Agio.LootFeed
	local FarmSession = Agio.FarmSession

	-- The client globals the feed reads (the same names as the client's), and the functions it calls.
	local GLOBAL_NAMES = {
		"LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE",
		"LOOT_ITEM_CREATED_SELF", "LOOT_ITEM_CREATED_SELF_MULTIPLE", "YOU_LOOT_MONEY", "LOOT_MONEY_SPLIT",
		"GOLD_AMOUNT_SYMBOL", "SILVER_AMOUNT_SYMBOL", "COPPER_AMOUNT_SYMBOL", "GOLD_AMOUNT", "SILVER_AMOUNT", "COPPER_AMOUNT",
		"LOOT_ITEM_BONUS_ROLL_SELF", "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE",
		"GetMoney", "IsFishingLoot", "time", "C_Item",
	}

	-- esMX: the values of tests/fixtures/client_globals.lua; the coin symbols and the crafted texts are NOT verified in game.
	local ESMX = {
		LOOT_ITEM_SELF = "Recibes botín: %s.",
		LOOT_ITEM_SELF_MULTIPLE = "Recibes botín: %sx%d.",
		LOOT_ITEM_PUSHED_SELF = "Recibes objeto: %s.",
		LOOT_ITEM_PUSHED_SELF_MULTIPLE = "Recibes objeto: %sx%d.",
		LOOT_ITEM_CREATED_SELF = "Creas: %s.",
		LOOT_ITEM_CREATED_SELF_MULTIPLE = "Creas: %sx%d.",
		YOU_LOOT_MONEY = "Saqueas %s",
		LOOT_MONEY_SPLIT = "Tu parte del botín es %s",
		GOLD_AMOUNT_SYMBOL = "o",
		SILVER_AMOUNT_SYMBOL = "p",
		COPPER_AMOUNT_SYMBOL = "c",
		GOLD_AMOUNT = "%d Oro",
		SILVER_AMOUNT = "%d Plata",
		COPPER_AMOUNT = "%d Cobre",
		LOOT_ITEM_BONUS_ROLL_SELF = "Recibes botín adicional: %s.",
		LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE = "Recibes botín adicional: %sx%d.",
		THOUSANDS = ".",
	}

	-- enUS: the English client's texts.
	local ENUS = {
		LOOT_ITEM_SELF = "You receive loot: %s.",
		LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d.",
		LOOT_ITEM_PUSHED_SELF = "You receive item: %s.",
		LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d.",
		LOOT_ITEM_CREATED_SELF = "You create: %s.",
		LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %sx%d.",
		YOU_LOOT_MONEY = "You loot %s",
		LOOT_MONEY_SPLIT = "Your share of the loot is %s.",
		GOLD_AMOUNT_SYMBOL = "g",
		SILVER_AMOUNT_SYMBOL = "s",
		COPPER_AMOUNT_SYMBOL = "c",
		GOLD_AMOUNT = "%d Gold",
		SILVER_AMOUNT = "%d Silver",
		COPPER_AMOUNT = "%d Copper",
		LOOT_ITEM_BONUS_ROLL_SELF = "You receive bonus loot: %s.",
		LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE = "You receive bonus loot: %sx%d.",
		THOUSANDS = ",",
	}

	-- Interaction types of Enum.PlayerInteractionType (values only matter as distinct numbers in these tests).
	local INTERACTION = {
		Merchant = 2, MailInfo = 17, Banker = 8, GuildBanker = 10, Auctioneer = 21, BlackMarketAuctioneer = 38,
		TradePartner = 14,
	}

	-- Records of the core: the items and the money, captured for the whole run (the listener cannot be removed).
	local captured = {}
	local money = {}
	Events.On(EVENTS.LOOT_RECORDED, function(record)
		if record.kind == "item" then
			captured[#captured + 1] = record
		else
			money[#money + 1] = record
		end
	end)

	-- The log entries of the loot module, captured while a case asks for them.
	local logged = nil
	Events.On("LOG_ADDED", function(entry)
		if logged and entry.module == "loot" then
			logged[#logged + 1] = entry
		end
	end)

	local function Link(id, name)
		return "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[" .. name .. "]|h|r"
	end

	local function PetLink()
		return "|cffffffff|Hbattlepet:1234:1:3:1234|h[Mascota]|h|r"
	end

	-- Coin text as the client writes it into money chat lines: each amount followed by its coin texture.
	local function Coins(gold, silver, copper)
		local parts = {}
		if gold then parts[#parts + 1] = gold .. "|TInterface\\MoneyFrame\\UI-GoldIcon:0|t" end
		if silver then parts[#parts + 1] = silver .. "|TInterface\\MoneyFrame\\UI-SilverIcon:0|t" end
		if copper then parts[#parts + 1] = copper .. "|TInterface\\MoneyFrame\\UI-CopperIcon:0|t" end
		return table.concat(parts, " ")
	end

	-- Coin text in the colour-blind form: each amount followed by the client's symbol of its kind.
	local function Symbols(T, gold, silver, copper)
		local parts = {}
		if gold then parts[#parts + 1] = gold .. T.GOLD_AMOUNT_SYMBOL end
		if silver then parts[#parts + 1] = silver .. T.SILVER_AMOUNT_SYMBOL end
		if copper then parts[#parts + 1] = copper .. T.COPPER_AMOUNT_SYMBOL end
		return table.concat(parts, " ")
	end

	-- Runs fn with the client globals of one language, the caches rebuilt from them, and everything restored afterwards.
	local function WithLanguage(texts, fn)
		local saved = {}
		for i = 1, #GLOBAL_NAMES do
			saved[GLOBAL_NAMES[i]] = _G[GLOBAL_NAMES[i]]
			_G[GLOBAL_NAMES[i]] = texts[GLOBAL_NAMES[i]]
		end
		local savedEnum, savedUnit = _G.Enum, _G.UnitName
		local savedLevel = Agio.Config.Get("logLevel")
		_G.Enum = { PlayerInteractionType = INTERACTION }
		_G.UnitName = function() return "Tester" end
		LootFeed.ResetForTests()
		FarmSession.ResetForTests()
		local ok, err = pcall(fn)
		logged = nil
		Agio.Config.Set("logLevel", savedLevel)
		_G.Enum, _G.UnitName = savedEnum, savedUnit
		for i = 1, #GLOBAL_NAMES do
			_G[GLOBAL_NAMES[i]] = saved[GLOBAL_NAMES[i]]
		end
		LootFeed.ResetForTests()
		FarmSession.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- A chat line of the loot channel: the text, and the owner (the player the line belongs to; default: the connected one).
	-- The sender argument is the same name, as the client sends it for the character's own lines.
	local function Fire(text, owner)
		local who = owner or "Tester"
		Events.FireWoWEventForTests("CHAT_MSG_LOOT", text, who, "", "", who)
	end

	local function MoneyLine(text)
		Events.FireWoWEventForTests("CHAT_MSG_MONEY", text, "Tester")
	end

	local function Interaction(name, shown)
		local event = shown and "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or "PLAYER_INTERACTION_MANAGER_FRAME_HIDE"
		Events.FireWoWEventForTests(event, INTERACTION[name])
	end

	local function Trade(shown)
		Events.FireWoWEventForTests(shown and "TRADE_SHOW" or "TRADE_CLOSED")
	end

	local function Reset()
		captured = {}
		money = {}
		LootFeed.ResetForTests()
	end

	local function Count()
		return #captured
	end

	local function Languages()
		return { { name = "esMX", texts = ESMX }, { name = "enUS", texts = ENUS } }
	end

	-- The debug and info entries the loot module logged while fn runs, with the debug level on.
	local function Logged(fn)
		Agio.Config.Set("logLevel", "debug")
		logged = {}
		fn()
		local entries = logged
		logged = nil
		return entries
	end

	local function Reasons(entries)
		local out = {}
		for i = 1, #entries do
			if entries[i].event == "loot.skipped" and entries[i].data then
				out[#out + 1] = entries[i].data.reason
			end
		end
		return out
	end

	local function Has(list, value)
		for i = 1, #list do
			if list[i] == value then
				return true
			end
		end
		return false
	end

	for _, lang in ipairs(Languages()) do
		local L = lang.name
		local T = lang.texts

		Test(L .. " loot: a looted item counts once, a multiple line counts its quantity", function()
			WithLanguage(T, function()
				Reset()
				Fire(string.format(T.LOOT_ITEM_SELF, Link(1001, "Hierba")))
				AssertEq(Count(), 1, "one looted item is announced")
				AssertEq(captured[1].itemKey, "i:1001", "the item key of the looted item")
				AssertEq(captured[1].itemId, 1001, "the item id of the looted item")
				AssertEq(captured[1].qty, 1, "a single line is one unit")
				AssertEq(captured[1].source, "chat", "read from the chat line")
				AssertEq(captured[1].context, "chat", "the context of a chat line is chat")
				Reset()
				Fire(string.format(T.LOOT_ITEM_SELF_MULTIPLE, Link(1002, "Mineral"), 3))
				AssertEq(Count(), 1, "a multiple line is announced once")
				AssertEq(captured[1].qty, 3, "a multiple line carries its quantity")
			end)
		end)

		Test(L .. " loot: a quantity after the link of a single-item line is read when the multiple text is missing", function()
			WithLanguage(T, function()
				local savedMultiple = _G.LOOT_ITEM_SELF_MULTIPLE
				local ok, err = pcall(function()
					_G.LOOT_ITEM_SELF_MULTIPLE = nil
					LootFeed.ResetForTests()
					Reset()
					Fire(string.format(T.LOOT_ITEM_SELF, Link(1002, "Raíz de tierra") .. "x6"))
					AssertEq(Count(), 1, "the line is announced once")
					AssertEq(captured[1].qty, 6, "the quantity after the link is kept (x6)")
					AssertEq(captured[1].itemKey, "i:1002", "the item key ignores the quantity suffix")
					AssertEq(Agio.ItemKey.ToID(captured[1].link), 1002, "the stored link has no quantity suffix")
					Reset()
					Fire(string.format(T.LOOT_ITEM_SELF, Link(1002, "Raíz de tierra") .. " x6"))
					AssertEq(captured[1].qty, 6, "the quantity after a space is kept ( x6)")
					AssertEq(captured[1].itemKey, "i:1002", "the item key ignores the spaced quantity suffix")
				end)
				_G.LOOT_ITEM_SELF_MULTIPLE = savedMultiple
				LootFeed.ResetForTests()
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test(L .. " loot: two consecutive lines of one ore are two records, with fast loot on or off", function()
			WithLanguage(T, function()
				Reset()
				-- Fast loot off: one line per ore.
				Fire(string.format(T.LOOT_ITEM_SELF, Link(2775, "Mena de plata")))
				Fire(string.format(T.LOOT_ITEM_SELF, Link(2775, "Mena de plata")))
				AssertEq(Count(), 2, "fast loot off: two lines are two records")
				Reset()
				-- Fast loot on: the same lines between a loot start and a loot close (the window events are not needed).
				Events.FireWoWEventForTests("LOOT_READY")
				Fire(string.format(T.LOOT_ITEM_SELF, Link(2775, "Mena de plata")))
				Fire(string.format(T.LOOT_ITEM_SELF, Link(2775, "Mena de plata")))
				Events.FireWoWEventForTests("LOOT_CLOSED")
				AssertEq(Count(), 2, "fast loot on: two lines are two records")
				AssertEq(captured[1].itemKey, "i:2775", "each record is the ore")
				AssertEq(captured[2].itemKey, "i:2775", "each record is the ore")
			end)
		end)

		Test(L .. " loot: the parser tells looted, pushed and crafted lines apart", function()
			WithLanguage(T, function()
				local link, qty, kind = LootFeed.ParseItemLine(string.format(T.LOOT_ITEM_SELF, Link(1001, "Hierba")))
				AssertTrue(link ~= nil, "a looted line parses")
				AssertEq(qty, 1, "a looted line is one unit")
				AssertEq(kind, "looted", "a looted line has the looted kind")
				_, _, kind = LootFeed.ParseItemLine(string.format(T.LOOT_ITEM_PUSHED_SELF_MULTIPLE, Link(1003, "Bolsa"), 2))
				AssertEq(kind, "pushed", "a pushed multiple line has the pushed kind")
				local craftLink, craftQty, craftKind = LootFeed.ParseItemLine(string.format(T.LOOT_ITEM_CREATED_SELF_MULTIPLE, Link(1004, "Poción"), 5))
				AssertTrue(craftLink ~= nil, "a crafted multiple line parses")
				AssertEq(craftQty, 5, "a crafted multiple line carries its quantity")
				AssertEq(craftKind, "crafted", "a crafted line has the crafted kind")
			end)
		end)

		Test(L .. " loot: crafted items are never counted, and the drop is logged with its reason", function()
			WithLanguage(T, function()
				Reset()
				local entries = Logged(function()
					Fire(string.format(T.LOOT_ITEM_CREATED_SELF, Link(1004, "Poción")))
					Fire(string.format(T.LOOT_ITEM_CREATED_SELF_MULTIPLE, Link(1004, "Poción"), 5))
				end)
				AssertEq(Count(), 0, "crafted lines announce nothing")
				AssertEq(Has(Reasons(entries), "crafted"), true, "each crafted line is logged with the reason crafted")
			end)
		end)

		Test(L .. " loot: a pushed item counts when no interaction is open", function()
			WithLanguage(T, function()
				Reset()
				Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, Link(1005, "Anillo")))
				AssertEq(Count(), 1, "a pushed item with nothing open is announced")
			end)
		end)

		Test(L .. " loot: pushed items are not counted while a merchant or a mailbox is open", function()
			WithLanguage(T, function()
				Reset()
				Interaction("Merchant", true)
				local entries = Logged(function()
					Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, Link(1006, "Compra")))
				end)
				AssertEq(Count(), 0, "a merchant purchase is not farmed loot")
				AssertEq(Has(Reasons(entries), "interaction:Merchant"), true, "the drop names the open merchant")
				Interaction("Merchant", false)
				Interaction("MailInfo", true)
				Fire(string.format(T.LOOT_ITEM_PUSHED_SELF_MULTIPLE, Link(1007, "Correo"), 2))
				AssertEq(Count(), 0, "a mail take is not farmed loot")
				Interaction("MailInfo", false)
				Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, Link(1008, "Despues")))
				AssertEq(Count(), 1, "after the interaction closes a pushed item counts again")
			end)
		end)

		Test(L .. " loot: pushed items are not counted during a trade; looted items still are", function()
			WithLanguage(T, function()
				Reset()
				Trade(true)
				Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, Link(1009, "Intercambio")))
				AssertEq(Count(), 0, "a traded-in item is not farmed loot")
				Trade(false)
				Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, Link(1010, "Tras")))
				AssertEq(Count(), 1, "after the trade closes a pushed item counts again")
			end)
		end)

		Test(L .. " loot: a looted item counts with an interaction open, and normal loot counts after it closes", function()
			WithLanguage(T, function()
				Reset()
				Interaction("Merchant", true)
				Fire(string.format(T.LOOT_ITEM_SELF, Link(1011, "Saqueo")))
				AssertEq(Count(), 1, "a looted item is counted while a merchant is open")
				Interaction("Merchant", false)
				Fire(string.format(T.LOOT_ITEM_SELF_MULTIPLE, Link(1012, "Tras cerrar"), 2))
				AssertEq(Count(), 2, "normal loot counts after the interaction closes")
				AssertEq(captured[2].qty, 2, "its quantity is kept")
			end)
		end)

		Test(L .. " loot: battle pets are not items and are never counted", function()
			WithLanguage(T, function()
				Reset()
				local entries = Logged(function()
					Fire(string.format(T.LOOT_ITEM_SELF, PetLink()))
					Fire(string.format(T.LOOT_ITEM_PUSHED_SELF, PetLink()))
				end)
				AssertEq(Count(), 0, "a battle pet line announces nothing")
				AssertEq(Has(Reasons(entries), "battle_pet"), true, "the drop is logged as a battle pet")
			end)
		end)

		Test(L .. " loot: a line whose owner is another player is not the connected character's loot", function()
			WithLanguage(T, function()
				Reset()
				local entries = Logged(function()
					Fire(string.format(T.LOOT_ITEM_SELF, Link(1013, "Ajeno")), "Bob")
				end)
				AssertEq(Count(), 0, "a line of another player is ignored")
				AssertEq(Has(Reasons(entries), "other_player"), true, "the drop is logged as another player's line")
				Fire(string.format(T.LOOT_ITEM_SELF, Link(1014, "Propio")), "Tester")
				AssertEq(Count(), 1, "the connected character's own line counts")
			end)
		end)

		Test(L .. " loot: the owner is compared without the realm, and a self line with no owner counts", function()
			WithLanguage(T, function()
				Reset()
				Fire(string.format(T.LOOT_ITEM_SELF, Link(1016, "Con reino")), "Tester-Forever")
				AssertEq(Count(), 1, "a realm-qualified owner of the connected character counts")
				Reset()
				local entries = Logged(function()
					Events.FireWoWEventForTests("CHAT_MSG_LOOT", string.format(T.LOOT_ITEM_SELF, Link(1015, "Sin dueño")), "", "", "", "")
				end)
				AssertEq(Count(), 1, "a self loot text with no owner counts: the *_SELF text already names the player")
				AssertEq(Has(Reasons(entries), "no_owner"), false, "a line with no owner is not dropped")
			end)
		end)

		Test(L .. " money: the coins of a loot money text read the same copper (texture, symbol, thousand separator)", function()
			WithLanguage(T, function()
				AssertEq(LootFeed.ParseMoneyLine(string.format(T.YOU_LOOT_MONEY, Coins(1, 20, 5))), 12005, "textures: 1g 20s 5c")
				AssertEq(LootFeed.ParseMoneyLine(string.format(T.LOOT_MONEY_SPLIT, Coins(nil, 40, nil))), 4000, "LOOT_MONEY_SPLIT: 40s")
				AssertEq(LootFeed.ParseMoneyLine(string.format(T.YOU_LOOT_MONEY, Symbols(T, 1, 20, 5))), 12005, "the symbol form")
				AssertEq(LootFeed.ParseMoneyLine(string.format(T.YOU_LOOT_MONEY, Coins("1" .. T.THOUSANDS .. "234", nil, nil))), 12340000, "1,234 gold")
				AssertEq(LootFeed.ParseMoneyLine("Creas: algo"), nil, "an unrelated line has no money")
			end)
		end)

		Test(L .. " money: a loot money line of 1g 2s 3c is the wallet change since the checkpoint", function()
			WithLanguage(T, function()
				Reset()
				local wallet = 100
				_G.GetMoney = function() return wallet end
				MoneyLine("Otro dinero") -- any money line moves the checkpoint to the wallet as it is now
				wallet = wallet + 10203
				MoneyLine(string.format(T.YOU_LOOT_MONEY, Coins(1, 2, 3)))
				AssertEq(#money, 1, "one money record for one loot money line")
				AssertEq(money[1].kind, "money", "the record is money")
				AssertEq(money[1].copper, 10203, "the copper is the wallet change: 1g 2s 3c")
				AssertEq(money[1].source, "wallet", "read from the wallet")
			end)
		end)

		Test(L .. " money: without a wallet change, the coins of the text are the amount", function()
			WithLanguage(T, function()
				Reset()
				MoneyLine(string.format(T.LOOT_MONEY_SPLIT, Coins(nil, 40, nil)))
				AssertEq(#money, 1, "one money record")
				AssertEq(money[1].copper, 4000, "with the copper of its coins")
				AssertEq(money[1].source, "text", "read from the coin text")
			end)
		end)

		Test(L .. " money: a checkpoint moves when a blocking interaction closes, so a vendor's change is not loot", function()
			WithLanguage(T, function()
				Reset()
				local wallet = 100
				_G.GetMoney = function() return wallet end
				MoneyLine("Otro dinero")
				Interaction("Merchant", true)
				wallet = wallet + 50000 -- a sale to the vendor while it is open
				Interaction("Merchant", false)
				wallet = wallet + 10000
				MoneyLine(string.format(T.YOU_LOOT_MONEY, Coins(1, nil, nil)))
				AssertEq(#money, 1, "one money record")
				AssertEq(money[1].copper, 10000, "only the loot after the interaction is counted: 1g")
			end)
		end)

		Test(L .. " money: unreadable coins with no wallet change record nothing, and the drop is logged", function()
			WithLanguage(T, function()
				Reset()
				local wallet = 100
				_G.GetMoney = function() return wallet end
				local entries = Logged(function()
					MoneyLine(string.format(T.YOU_LOOT_MONEY, "sin monedas"))
				end)
				AssertEq(#money, 0, "no coins and no change: no record")
				AssertEq(Has(Reasons(entries), "money_unreadable"), true, "the drop is logged with its reason")
			end)
		end)

		Test(L .. " record: the client time is read", function()
			WithLanguage(T, function()
				Reset()
				_G.time = function() return 1795300123 end
				Fire(string.format(T.LOOT_ITEM_SELF, Link(1040, "Sesion")))
				AssertEq(captured[1].time, 1795300123, "the record carries the client time")
			end)
		end)

		Test(L .. " money: the amounts written in words (1 Oro 2 Plata 3 Cobre) read the same copper as the textures", function()
			WithLanguage(T, function()
				Reset()
				local words = string.format(T.GOLD_AMOUNT, 1) .. " " .. string.format(T.SILVER_AMOUNT, 2) .. " " .. string.format(T.COPPER_AMOUNT, 3)
				AssertEq(LootFeed.ParseMoneyLine(string.format(T.YOU_LOOT_MONEY, words)), 10203, "the words form: " .. words)
				MoneyLine(string.format(T.YOU_LOOT_MONEY, words))
				AssertEq(#money, 1, "a loot money line in words is one money record")
				AssertEq(money[1].copper, 10203, "with its copper")
			end)
		end)

		Test(L .. " loot: a bonus roll item is a looted item", function()
			WithLanguage(T, function()
				Reset()
				Fire(string.format(T.LOOT_ITEM_BONUS_ROLL_SELF, Link(1060, "Premio")))
				AssertEq(Count(), 1, "the bonus roll line counts")
				AssertEq(captured[1].itemKey, "i:1060", "with the item of its link")
				Fire(string.format(T.LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE, Link(1061, "Premios"), 2))
				AssertEq(captured[2].qty, 2, "and the multiple bonus roll line its quantity")
			end)
		end)

		Test(L .. " loot: a plain [Name] item (fishing, crafting in Forever) is read through the client's item id", function()
			WithLanguage(T, function()
				Reset()
				local savedItem = _G.C_Item
				_G.C_Item = { GetItemInfoInstant = function(name)
					if name == "Pescado" then return 9999 end
					return nil
				end }
				local ok, err = pcall(function()
					Fire(string.format(T.LOOT_ITEM_SELF, "[Pescado]"))
					AssertEq(Count(), 1, "a plain name the client knows counts")
					AssertEq(captured[1].itemKey, "i:9999", "with the id the client gives for the name")
					AssertEq(Agio.ItemKey.ToID(captured[1].link), 9999, "its record carries a readable link")
					Fire(string.format(T.LOOT_ITEM_SELF, "[Desconocido]"))
					AssertEq(Count(), 1, "a plain name the client does not know is not counted")
				end)
				_G.C_Item = savedItem
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test(L .. " logs: every line not counted is logged with its reason, and never a player's name", function()
			WithLanguage(T, function()
				Reset()
				local entries = Logged(function()
					Fire(string.format(T.LOOT_ITEM_SELF, Link(1050, "Ajeno")), "Bob")
					Fire(string.format(T.LOOT_ITEM_CREATED_SELF, Link(1051, "Creado")))
					Fire(string.format(T.LOOT_ITEM_SELF, PetLink()))
					Fire("Esto no es un botín")
				end)
				local reasons = Reasons(entries)
				AssertEq(Has(reasons, "other_player"), true, "another player's line has its reason")
				AssertEq(Has(reasons, "crafted"), true, "a crafted line has its reason")
				AssertEq(Has(reasons, "battle_pet"), true, "a battle pet line has its reason")
				AssertEq(Has(reasons, "no_loot_text"), true, "a line matching no loot text has its reason")
				for i = 1, #entries do
					local dump = ""
					for k, v in pairs(entries[i].data or {}) do
						dump = dump .. tostring(k) .. "=" .. tostring(v) .. ";"
					end
					AssertEq(dump:find("Bob", 1, true) == nil and dump:find("Tester", 1, true) == nil, true, "no player name in the log data")
				end
			end)
		end)
	end
end
