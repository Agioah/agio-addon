-- Offline tests for the Mail > Alts rules and the Repartir a mis alts plan (Agio_Mail/Modules/MailAlts.lua):
-- rule priority Objeto > Categoría > Búsqueda > alt de mercado, never ignored/soulbound/unreachable, category
-- mapping and market scope, dated learned send counts (30 days), profession-category suggestions, ignored suggestions
-- and the saved account shape (mailAlts).
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_alts_rules.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Alts = Agio.MODULES.MailAlts
	assert(Alts and Agio.ItemMatch and Agio.Strings, "mail_alts_rules: MailAlts, ItemMatch and Strings must be loaded first")
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local DAY = 86400
	local ITEMS = {
		[1001] = { name = "Tela de lino", classID = 7, subclassID = 5, bindType = 0, price = 120 },
		[1002] = { name = "Cuero rugoso", classID = 7, subclassID = 6, bindType = 0, price = 80 },
		[1003] = { name = "Mena de hierro", classID = 7, subclassID = 7, bindType = 0, price = 200 },
		[1004] = { name = "Hoja de hierba", classID = 7, subclassID = 9, bindType = 0, price = 40 },
		[1005] = { name = "Polvo arcano", classID = 7, subclassID = 12, bindType = 0, price = 90 },
		[1006] = { name = "Gema brillante", classID = 3, subclassID = 0, bindType = 0, price = 300 },
		[1007] = { name = "Espada ligada", classID = 2, subclassID = 7, bindType = 1, price = 5000 },
		[1008] = { name = "Poción azul", classID = 0, subclassID = 0, bindType = 0, price = 50 },
		[1009] = { name = "Tela de seda", classID = 7, subclassID = 5, bindType = 0, price = 150 },
	}

	-- Real items of the client catalogue (scripts/catalogue.json: id, class, subclass). They have no ItemCatalog record in
	-- these tests, as a bag item the addon has not requested yet: only the client's instant answer knows their class.
	local REAL = {
		[2452] = { name = "Cardoveloz", classID = 7, subclassID = 9 },
		[785] = { name = "Marregal", classID = 7, subclassID = 9 },
		[234012] = { name = "Cardo de la colmena", classID = 7, subclassID = 9 },
		[2453] = { name = "Hierba cardenal", classID = 7, subclassID = 9 },
		[6338] = { name = "Vara de plata", classID = 7, subclassID = 12 },
		[6217] = { name = "Vara de cobre", classID = 7, subclassID = 12 },
		[11083] = { name = "Polvo de alma", classID = 7, subclassID = 12 },
		[239012] = { name = "Astilla de luz cristalizada", classID = 7, subclassID = 0 },
		[1081] = { name = "Carne de araña crujiente", classID = 7, subclassID = 8 },
		[774] = { name = "Malaquita", classID = 7, subclassID = 11 },
		[818] = { name = "Ojo de tigre", classID = 7, subclassID = 11 },
		[1210] = { name = "Gema de las Sombras", classID = 7, subclassID = 11 },
		[1206] = { name = "Ágata musgosa", classID = 7, subclassID = 11 },
		[7909] = { name = "Aguamarina", classID = 7, subclassID = 11 },
		[3371] = { name = "Vial vacío", classID = 7, subclassID = 11 },
		[4611] = { name = "Perla azul", classID = 7, subclassID = 11 },
		[2771] = { name = "Mineral de estaño", classID = 7, subclassID = 7 },
		[2589] = { name = "Paño de lino", classID = 7, subclassID = 5 },
		[2318] = { name = "Cuero ligero", classID = 7, subclassID = 6 },
		[7076] = { name = "Esencia de tierra", classID = 7, subclassID = 10 },
		[816] = { name = "Hoja de mano pequeña", classID = 2, subclassID = 15 },
		[1155] = { name = "Vara del Insomne", classID = 2, subclassID = 10 },
	}

	local savedPeek = Agio.ItemCatalog.Peek
	local savedGet = Agio.ItemCatalog.Get
	local savedAuctionable = Agio.ItemCatalog.IsAuctionable
	local savedRef = Agio.PriceEngine.GetReference
	local savedHas = Agio.Client.Has
	local savedInstant = Agio.Client.GetItemInfoInstant

	local function StubCatalog()
		local function rec(id)
			return ITEMS[tonumber(id)]
		end
		Agio.ItemCatalog.Peek = rec
		Agio.ItemCatalog.Get = rec
		Agio.ItemCatalog.IsAuctionable = function(source)
			local r = type(source) == "table" and source or rec(source)
			return r == nil or r.bindType ~= 1
		end
		Agio.PriceEngine.GetReference = function(id)
			local r = rec(id)
			return r and r.price or nil
		end
		-- The client's GetItemInfoInstant: id, type, subtype, equip location, icon, classID, subclassID.
		Agio.Client.Has = function(name) return name == "GetItemInfoInstant" end
		Agio.Client.GetItemInfoInstant = function(id)
			local r = REAL[tonumber(id)] or ITEMS[tonumber(id)]
			if not r then
				return nil
			end
			return tonumber(id), "", "", "", 0, r.classID, r.subclassID
		end
	end

	local function RestoreCatalog()
		Agio.ItemCatalog.Peek = savedPeek
		Agio.ItemCatalog.Get = savedGet
		Agio.ItemCatalog.IsAuctionable = savedAuctionable
		Agio.PriceEngine.GetReference = savedRef
		Agio.Client.Has = savedHas
		Agio.Client.GetItemInfoInstant = savedInstant
	end

	local function Fresh(now)
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailAlts = nil
		Agio.db.mailAltMemory = nil
		StubCatalog()
		_ = now
	end

	local function Item(id, count, extra)
		local it = { itemID = id, name = ITEMS[id].name, count = count or 1 }
		for k, v in pairs(extra or {}) do
			it[k] = v
		end
		return it
	end

	Test("MailAlts: rules are stored in the current account shape; no SQL mailAltMemory is read or written", function()
		Fresh()
		local rules = Alts.GetRules()
		AssertEq(#rules, 0, "fresh rules empty")
		AssertTrue(Alts.AddRule("Lyssia", "cat", "Tela") ~= nil, "category rule added")
		AssertTrue(Alts.AddRule("Lyssia", "text", "lana; lino") ~= nil, "text rule added")
		AssertTrue(Alts.AddRule("Mordath", "item", 1003) ~= nil, "item rule added")
		AssertEq(Alts.AddRule("Lyssia", "cat", "Tela"), nil, "duplicate rule refused")
		AssertEq(Alts.AddRule("Lyssia", "bad", "Tela"), nil, "unknown kind refused")
		AssertEq(Alts.AddRule("Lyssia", "cat", "NoExiste"), nil, "unknown category refused")
		AssertEq(Alts.RuleCount(rules, "Lyssia"), 2, "two rules on Lyssia")
		AssertEq(Alts.RuleCount(rules, "Mordath"), 1, "one on Mordath")
		AssertTrue(Alts.RemoveRule("Lyssia", "text", "lana; lino"), "rule removed")
		AssertEq(Alts.RuleCount(rules, "Lyssia"), 1, "one left")
		AssertEq(Alts.ToggleMarketAlt("Mordath"), true, "market alt set")
		AssertEq(Alts.GetMarketAlt(), "Mordath", "market alt saved")
		AssertEq(Alts.ToggleMarketAlt("Mordath"), false, "toggling clears it")
		AssertEq(Alts.GetMarketAlt(), nil, "no market alt")
		Alts.SetMarketAlt("Mordath")
		Alts.SetMarketAlt(nil)
		AssertEq(Alts.GetMarketAlt(), nil, "nil clears the market alt")
		AssertEq(Alts.GetMarketScope(), "comp", "default scope is only components")
		Alts.SetMarketScope("sell")
		AssertEq(Alts.GetMarketScope(), "sell", "sell scope saved")
		Alts.SetMarketScope("weird")
		AssertEq(Alts.GetMarketScope(), "comp", "unknown scope falls back to components")
		AssertEq(next(Agio.db.mailAltMemory or {}), nil, "no mailAltMemory entry written")
		RestoreCatalog()
	end)

	Test("MailAlts: category mapping from ItemCatalog records and market scope sellable/component", function()
		Fresh()
		AssertEq(Alts.CategoryOf(1001), "Tela", "cloth subclass")
		AssertEq(Alts.CategoryOf(1002), "Cuero", "leather subclass")
		AssertEq(Alts.CategoryOf(1003), "Metal", "metal subclass")
		AssertEq(Alts.CategoryOf(1004), "Hierba", "herb subclass")
		AssertEq(Alts.CategoryOf(1005), "Encantamiento", "enchanting subclass")
		AssertEq(Alts.CategoryOf(1006), "Gema", "gem class")
		AssertEq(Alts.IsSellable(1003), true, "priced auctionable item is sellable")
		AssertEq(Alts.IsSellable(1007), false, "bound item is not sellable")
		AssertEq(Alts.InMarketScope("Metal", "comp", 1003), true, "component scope takes metal")
		AssertEq(Alts.InMarketScope("Tela", "comp", 1001), true, "component scope takes cloth")
		AssertEq(Alts.InMarketScope(nil, "comp", 1008), false, "component scope rejects other categories")
		AssertEq(Alts.InMarketScope(nil, "sell", 1008), true, "sell scope takes a sellable non-component")
		AssertEq(Alts.InMarketScope(nil, "sell", 1007), false, "sell scope rejects a bound item")
		AssertEq(Alts.CategoryOfRecord({ name = "Tela de lino", classID = 7, subclassID = 99 }), nil,
			"a known class with an unknown subclass has no category, whatever the name says")
		RestoreCatalog()
	end)

	Test("MailAlts: plan priority Objeto > Categoría > Búsqueda > alt de mercado; ignored/soulbound/unreachable never", function()
		Fresh()
		local rules = {
			{ alt = "Lyssia", kind = "cat", v = "Tela" },
			{ alt = "Lyssia", kind = "text", v = "seda" },
			{ alt = "Mordath", kind = "item", v = 1001 },
			{ alt = "Mordath", kind = "text", v = "brillante" },
		}
		local opts = { allowed = function(name) return name ~= "Fuera" end }
		local t = Alts.TargetOf(Item(1001), rules, "Mercado", "comp", opts)
		AssertEq(t.alt, "Mordath", "item rule beats category and text")
		AssertEq(t.kind, "item", "item kind")
		AssertTrue(type(t.why) == "string" and t.why ~= "", "why label is built")
		-- Cat Tela beats text seda for an item with no item rule.
		t = Alts.TargetOf(Item(1009), rules, "Mercado", "comp", opts)
		AssertEq(t.alt, "Lyssia", "category rule wins")
		AssertEq(t.kind, "cat", "category kind")
		-- Text rule beats the market alt when no item/category rule claims it.
		t = Alts.TargetOf(Item(1006), rules, "Mercado", "comp", opts)
		AssertEq(t.alt, "Mordath", "text rule matches the item name")
		AssertEq(t.kind, "text", "text kind")
		-- No rule: market alt receives only what its scope allows.
		t = Alts.TargetOf(Item(1002), rules, "Mercado", "comp", opts)
		AssertEq(t.alt, "Mercado", "market alt fallback")
		AssertEq(t.kind, "market", "market why")
		t = Alts.TargetOf(Item(1008), rules, "Mercado", "comp", opts)
		AssertEq(t, nil, "component scope does not take a non-component")
		t = Alts.TargetOf(Item(1008), rules, "Mercado", "sell", opts)
		AssertEq(t.alt, "Mercado", "sell scope takes the sellable non-component")
		AssertEq(Alts.TargetOf(Item(1001, 1, { ignored = true }), rules, "Mercado", "comp", opts), nil, "ignored item is never planned")
		AssertEq(Alts.TargetOf(Item(1001, 1, { isBound = true }), rules, "Mercado", "comp", opts), nil, "soulbound item is never planned")
		-- Disallowed alt rules are skipped.
		t = Alts.TargetOf(Item(1001), rules, "Mercado", "comp", { allowed = function(name) return name ~= "Mordath" end })
		AssertEq(t.alt, "Lyssia", "a disallowed alt's rule is skipped; category catches it next")
		t = Alts.TargetOf(Item(1006), rules, "Mercado", "sell", { allowed = function(name) return name ~= "Mordath" end })
		AssertEq(t.alt, "Mercado", "disallowed text rule skipped; market fallback")
		t = Alts.TargetOf(Item(1006), rules, "Fuera", "sell", { allowed = function() return false end })
		AssertEq(t, nil, "a disallowed market alt receives nothing")
		-- Plan groups by alt with the shared why label.
		local plan, order = Alts.BuildPlan({
			Item(1001, 5), Item(1009, 2), Item(1006, 1), Item(1002, 4), Item(1003, 1), Item(1007, 1, { isBound = true }),
		}, rules, "Mercado", "comp", opts)
		AssertEq(#order, 3, "three destinations in the plan")
		AssertEq(#plan["Mordath"], 2, "Mordath receives the item rule and the text rule item")
		AssertEq(#plan["Lyssia"], 1, "Lyssia receives the category item")
		AssertEq(#plan["Mercado"], 2, "Mercado receives the unclaimed components (Cuero and Metal)")
		AssertEq(plan["Mordath"][1].whyKind, "item", "plan item carries its why")
		AssertEq(Alts.PlanCount(plan), 5, "bound item is excluded from the count")
		RestoreCatalog()
	end)

	Test("MailAlts: learned sends are dated and only 3+ in the last 30 days suggest an item; ignored stay hidden", function()
		Fresh(100 * DAY)
		Alts.Learn("Lyssia", { 1001 }, 99 * DAY)
		Alts.Learn("Lyssia", { { itemID = 1001 } }, 98 * DAY)
		AssertEq(Alts.SentCount("Lyssia", 1001, 100 * DAY), 2, "two sends")
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY), 0, "below three sends: no suggestion")
		Alts.Learn("Lyssia", { 1001, 1001 }, 97 * DAY)
		AssertEq(Alts.SentCount("Lyssia", 1001, 100 * DAY), 3, "one send with the same item twice counts once")
		local sug = Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY)
		AssertEq(#sug, 1, "one learned suggestion")
		AssertEq(sug[1].kind, "item", "item kind")
		AssertEq(sug[1].v, 1001, "item id")
		AssertEq(sug[1].n, 3, "times sent")
		AssertEq(sug[1].whyKind, "sent", "why kind")
		-- Adding the rule hides the suggestion; ignoring another prevents it coming back.
		Alts.AddRule("Lyssia", "item", 1001)
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY), 0, "an existing rule hides the suggestion")
		for i = 1, 3 do Alts.Learn("Lyssia", { 1009 }, (95 - i) * DAY) end
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY), 1, "a second learned item is suggested")
		Alts.IgnoreSuggestion("Lyssia", "item", 1009)
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY), 0, "ignored suggestion stays hidden")
		-- Events older than 30 days no longer count.
		Fresh(100 * DAY)
		for i = 1, 3 do Alts.Learn("Lyssia", { 1003 }, (100 - 31 - i) * DAY) end
		AssertEq(Alts.SentCount("Lyssia", 1003, 100 * DAY), 0, "older than 30 days: not counted")
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY), 0, "no expired suggestion")
		RestoreCatalog()
	end)

	Test("MailAlts: profession category suggestions from the alt record and add choices", function()
		Fresh(100 * DAY)
		local sug = Alts.Suggestions("Lyssia", { name = "Lyssia", profession = "Sastrería" }, 100 * DAY)
		AssertEq(#sug, 1, "tailoring suggests cloth")
		AssertEq(sug[1].kind, "cat", "category suggestion")
		AssertEq(sug[1].v, "Tela", "cloth category")
		Alts.IgnoreSuggestion("Lyssia", "cat", "Tela")
		AssertEq(#Alts.Suggestions("Lyssia", { name = "Lyssia", profession = "Sastrería" }, 100 * DAY), 0, "ignored profession suggestion stays hidden")
		AssertEq(Alts.Suggestions("Mordath", { name = "Mordath", profession = "Alchemy" }, 100 * DAY)[1].v, "Hierba", "alchemy suggests herb")
		AssertEq(Alts.Suggestions("T", { name = "T", professions = { { name = "Blacksmithing" } } }, 100 * DAY)[1].v, "Metal", "blacksmithing suggests metal")
		AssertEq(Alts.Suggestions("T", { name = "T", prof1 = { skillLine = 333 } }, 100 * DAY)[1].v, "Encantamiento", "skill line 333 is enchanting")
		AssertEq(Alts.Suggestions("T", { name = "T", profession = "Jewelcrafting" }, 100 * DAY)[1].v, "Gema", "jewelcrafting suggests gem")
		AssertEq(Alts.Suggestions("Away", { name = "Away", profession = "Tailoring", away = true }, 100 * DAY)[1], nil, "away alt has no suggestions")
		-- Add choices: matching categories, bag items and the search itself.
		Alts.AddRule("Lyssia", "cat", "Tela")
		local choices = Alts.AddChoices("Lyssia", "cuero", {
			rules = {},
			bag = { Item(1002), Item(1001) },
		})
		local kinds = {}
		for _, c in ipairs(choices) do
			kinds[#kinds + 1] = c.kind .. ":" .. tostring(c.v)
		end
		local joined = table.concat(kinds, "|")
		AssertTrue(joined:find("cat:Cuero", 1, true) ~= nil, "category offered")
		AssertTrue(joined:find("item:1002", 1, true) ~= nil, "bag item offered")
		AssertTrue(joined:find("text:cuero", 1, true) ~= nil, "search offered")
		local noCat = Alts.AddChoices("Lyssia", "tela", { rules = { { alt = "Lyssia", kind = "cat", v = "Tela" } }, bag = {} })
		for _, c in ipairs(noCat) do
			AssertTrue(not (c.kind == "cat" and c.v == "Tela"), "an existing category rule is not offered")
		end
		RestoreCatalog()
	end)

	Test("MailAlts: an account alt is recognized by name and unknown destinations are not", function()
		Fresh()
		local ok, alt = Alts.IsAccountAlt("Lyssia", { alts = { { name = "Lyssia" }, { name = "Mordath" } } })
		AssertEq(ok, true, "the alt is recognized")
		AssertEq(alt and alt.name, "Lyssia", "the alt record is returned")
		AssertEq(Alts.IsAccountAlt("Desconocido", { alts = { { name = "Lyssia" } } }), false, "a stranger is not an account alt")
		RestoreCatalog()
	end)

	Test("MailAlts: the alt name is compared exactly, never as a substring (Lumen is not the alt Lum)", function()
		Fresh()
		local alts = { { name = "Lum" } }
		AssertEq(Alts.IsAccountAlt("Lumen", { alts = alts }), false, "a longer name that contains the alt's name is a stranger")
		AssertEq(Alts.IsAccountAlt("Lum", { alts = { { name = "Lumen" } } }), false, "a shorter name is not the longer alt")
		local ok, alt = Alts.IsAccountAlt("lum", { alts = alts })
		AssertEq(ok, true, "the same name in another case is the alt")
		AssertEq(alt and alt.name, "Lum", "and its record is returned")
		ok = Alts.IsAccountAlt("Lum-TESTREALM", { alts = { { name = "Lum", realm = "TESTREALM" } } })
		AssertEq(ok, true, "the same name on the same realm, written as Name-Realm, is the alt")
		AssertEq(Alts.IsAccountAlt("Lum-OTHERREALM", { alts = { { name = "Lum", realm = "TESTREALM" } } }), false,
			"the same name on another realm is not the alt")
		RestoreCatalog()
	end)

	RestoreCatalog()
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
	Test("MailAlts: a sent item keeps the name it was sent under, so a suggestion never reads Objeto #id", function()
		Fresh(100 * DAY)
		for i = 1, 3 do Alts.Learn("Lyssia", { { itemID = 4242, name = "Brasa eterna" } }, (90 + i) * DAY) end
		AssertEq(Alts.LearnedName(4242), "Brasa eterna", "the learned name is kept")
		local sug = Alts.Suggestions("Lyssia", { name = "Lyssia" }, 100 * DAY)
		AssertEq(#sug, 1, "one learned suggestion")
		AssertEq(sug[1].name, "Brasa eterna", "the suggestion carries the item name")
		RestoreCatalog()
	end)


	Test("MailAlts categories: the client's class and subclass decide; a name never overrides a known class", function()
		Fresh()
		-- Herbs with no catalog record: the subclass decides, whatever the name says.
		AssertEq(Alts.CategoryOf(2452), "Hierba", "Cardoveloz: a herb by its subclass, though its name has no herb word")
		AssertEq(Alts.CategoryOf(785), "Hierba", "Marregal: a herb by its subclass")
		AssertEq(Alts.CategoryOf(234012), "Hierba", "Cardo de la colmena is a herb: mena inside colmena is not metal")
		AssertEq(Alts.CategoryOf(2453), "Hierba", "Hierba cardenal")
		-- Enchanting (subclass 12): the rods and the dust are enchanting materials, not gems.
		AssertEq(Alts.CategoryOf(6338), "Encantamiento", "Vara de plata is an enchanting rod, not a gem")
		AssertEq(Alts.CategoryOf(6217), "Encantamiento", "Vara de cobre is an enchanting rod")
		AssertEq(Alts.CategoryOf(11083), "Encantamiento", "Polvo de alma is enchanting dust")
		-- Meat and cooking (subclass 8) is no herb; subclass 0 has no category.
		AssertEq(Alts.CategoryOf(1081), nil, "Carne de araña crujiente is meat, not a herb")
		AssertEq(Alts.CategoryOf(239012), nil, "a subclass 0 trade good has no category")
		-- Weapons named like materials are weapons: no trade category.
		AssertEq(Alts.CategoryOf(816), nil, "Hoja de mano pequeña is a dagger, not a herb")
		AssertEq(Alts.CategoryOf(1155), nil, "Vara del Insomne is a staff, not an enchanting rod")
		-- Subclass 11 (Other) holds gems: the name decides only between a gem and nothing.
		AssertEq(Alts.CategoryOf(774, nil, "Malaquita"), "Gema", "Malaquita is a gem")
		AssertEq(Alts.CategoryOf(818, nil, "Ojo de tigre"), "Gema", "Ojo de tigre is a gem")
		AssertEq(Alts.CategoryOf(1210, nil, "Gema de las Sombras"), "Gema", "Gema de las Sombras is a gem")
		AssertEq(Alts.CategoryOf(1206, nil, "Ágata musgosa"), "Gema", "Ágata musgosa is a gem")
		AssertEq(Alts.CategoryOf(7909, nil, "Aguamarina"), "Gema", "Aguamarina is a gem")
		AssertEq(Alts.CategoryOf(3371, nil, "Vial vacío"), nil, "Vial vacío is in Other and is no gem")
		AssertEq(Alts.CategoryOf(4611, nil, "Perla azul"), nil, "Perla azul is a pearl, not a gem")
		-- The other subclasses of Trade Goods.
		AssertEq(Alts.CategoryOf(2771), "Metal", "Mineral de estaño is metal (subclass 7), not a substring match")
		AssertEq(Alts.CategoryOf(2589), "Tela", "Paño de lino is cloth")
		AssertEq(Alts.CategoryOf(2318), "Cuero", "Cuero ligero is leather")
		AssertEq(Alts.CategoryOf(7076), "Elemental", "Esencia de tierra is elemental, though its name says tierra")
		-- A record that exists decides with its own class; the instant answer is not needed.
		AssertEq(Alts.CategoryOf(2452, { name = "Cardoveloz", classID = 7, subclassID = 9 }), "Hierba", "record with the class")
		RestoreCatalog()
	end)

	Test("MailAlts categories: the name decides only when the class is unknown, and then as whole words", function()
		Fresh()
		AssertEq(Alts.CategoryOf(90001, nil, "Hoja de hierba"), "Hierba", "unknown class: a whole word names the herb")
		AssertEq(Alts.CategoryOf(90002, nil, "Hojaplata"), nil, "a word inside a longer word is not a match")
		AssertEq(Alts.CategoryOf(90003, nil, "Cardo de la colmena"), nil, "unknown class: mena inside colmena is not metal")
		AssertEq(Alts.CategoryOf(90004, nil, "Mena de hierro"), "Metal", "unknown class: the whole word mena is metal")
		AssertEq(Alts.CategoryOf(90005, nil, "Vara de plata"), nil, "unknown class: a name with no keyword has no category")
		-- A stored record without a class is never judged by its name.
		AssertEq(Alts.CategoryOfRecord({ name = "Tela de lino" }), nil, "a record without a class: the name is not read")
		AssertEq(Alts.CategoryOf(90006, { name = "Tela de lino" }), nil, "a record without a class and no client answer: no name")
		-- Bag items are accepted in place of the id.
		AssertEq(Alts.CategoryOf({ itemID = 2452, name = "Cardoveloz" }), "Hierba", "a bag item is read by its id")
		RestoreCatalog()
	end)

	Test("MailAlts PlanReport: counts per rule kind and position, the reasons of the rest, and the items a rule sent to the market alt", function()
		Fresh()
		local bag = {
			{ itemID = 2452, name = "Cardoveloz", count = 3 },
			{ itemID = 234012, name = "Cardo de la colmena", count = 1 },
			{ itemID = 2771, name = "Mineral de estaño", count = 4 },
			{ itemID = 1081, name = "Carne de araña crujiente", count = 2 },
			{ itemID = 3371, name = "Vial vacío", count = 1 },
			{ itemID = 6338, name = "Vara de plata", count = 2 },
			{ itemID = 6217, name = "Vara de cobre", count = 1 },
			{ itemID = 1155, name = "Vara del Insomne", count = 1 },
		}
		local rules = {
			{ alt = "Mordath", kind = "cat", v = "Hierba" },
			{ alt = "Nomad", kind = "cat", v = "Encantamiento" },
		}
		local allowed = function(name) return name ~= "Nomad" end
		local skipped = { ignored = 1, bound = 2, locked = 0 }
		local plan, order, report = Alts.PlanReport(bag, rules, "Lyssia", "comp", { allowed = allowed, skipped = skipped })
		AssertEq(#order, 2, "two destinations in the plan")
		AssertEq(order[1], "Mordath", "the first destination is the first alt the bag names")
		AssertEq(#plan.Mordath, 2, "Mordath takes the two herbs")
		AssertEq(#plan.Lyssia, 3, "the market alt takes the metal and the two enchanting rods that Nomad cannot receive")
		AssertEq(report.bagItems, 8, "bag items counted")
		AssertEq(report.planned, 5, "planned items")
		AssertEq(report.byKind.cat, 2, "two items by category rule")
		AssertEq(report.byKind.market, 3, "three items by market alt")
		AssertEq(report.byKind.item, 0, "no item rule")
		AssertEq(report.positions[1].items, 2, "position 1 receives two items")
		AssertEq(report.positions[2].items, 3, "position 2 receives three items")
		AssertEq(report.rerouted, 2, "two rules could not reach their alt: sent to the market alt")
		AssertEq(report.unplanned.no_category, 3, "meat, the dye-like vial and the staff have no category")
		AssertEq(report.unplanned.alt_unreachable, 0, "the market alt takes the rerouted ones")
		AssertEq(report.unplanned.ignored, 1, "the bag scan's ignored count is reported")
		AssertEq(report.unplanned.bound, 2, "the bag scan's bound count is reported")
		-- No market alt: the rerouted items have no target and say why.
		local _, _, noMarket = Alts.PlanReport(bag, rules, nil, "comp", { allowed = allowed })
		AssertEq(noMarket.unplanned.alt_unreachable, 2, "without a market alt the unreachable rule's items are unplanned")
		AssertEq(noMarket.rerouted, 0, "nothing rerouted without a market alt")
		-- A profession suggestion is not a rule: without the accepted rule the herbs go to the market alt.
		local suggestions = Alts.Suggestions("Mordath", { name = "Mordath", profession = "Alchemy" }, 100 * DAY)
		AssertEq(suggestions[1].kind, "cat", "alchemy suggests the herb category")
		local planNoRule = Alts.PlanReport({ { itemID = 2452, name = "Cardoveloz", count = 3 } }, {}, "Lyssia", "comp", {})
		AssertEq(planNoRule.Mordath, nil, "a suggestion that was not accepted sends nothing to the herb alt")
		AssertEq(#planNoRule.Lyssia, 1, "the herb goes to the market alt")
		RestoreCatalog()
	end)

	Test("MailAlts SendEntries: one entry per alt that has an address, and the refused positions", function()
		Fresh()
		local plan = {
			Mordath = { { itemID = 2452, name = "Cardoveloz" }, { itemID = 785, name = "Marregal" } },
			Lyssia = { { itemID = 2771, name = "Mineral de estaño" } },
		}
		local entries, refused = Alts.SendEntries(plan, { "Mordath", "Lyssia" }, function(alt)
			if alt == "Lyssia" then
				return nil
			end
			return alt
		end)
		AssertEq(#entries, 1, "one entry: the alt with an address")
		AssertEq(entries[1].dest, "Mordath", "the destination is the address")
		AssertEq(entries[1].selection[2452], true, "the selection holds the item ids")
		AssertEq(#entries[1].itemIDs, 2, "both item ids are kept")
		AssertEq(refused[1], 2, "the refused alt is listed by its position in the plan order")
		RestoreCatalog()
	end)

end
