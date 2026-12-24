-- Offline tests for the Mail recipients: the account character registry, who can receive
-- mail (faction, realm group, connected realms, region), alt ordering, the autocomplete, the recents, the friend
-- picker model (search and choosing), the client reads of MailContacts (with client stubs) and the recents
-- updated by a successful bulk send in MailFSM.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_recipients.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local MR = Agio.MODULES.MailRecipients
	local Contacts = Agio.MODULES.MailContacts
	local FSM = Agio.MODULES.MailFSM
	assert(MR and Contacts and FSM, "mail_recipients: the Mail modules must be loaded first")

	local CONNECTED = { pve = true, area52 = true }
	local ME = { name = "Lumen", realmKey = "pve", faction = "Alliance" }

	-- Client globals the Contacts reads use. Each test that sets them restores the previous values.
	local CLIENT_GLOBALS = {
		"UnitName", "GetRealmName", "GetNormalizedRealmName", "UnitFactionGroup", "UnitClass", "UnitLevel",
		"UnitRace", "UnitSex", "UnitGUID",
		"BNGetNumFriends", "C_BattleNet", "issecretvalue", "IsInGuild",
	}
	local function WithClientGlobals(stubs, fn)
		local saved = {}
		for i = 1, #CLIENT_GLOBALS do
			local name = CLIENT_GLOBALS[i]
			saved[name] = _G[name]
		end
		for name, value in pairs(stubs) do
			_G[name] = value
		end
		local ok, err = pcall(fn)
		for i = 1, #CLIENT_GLOBALS do
			local name = CLIENT_GLOBALS[i]
			_G[name] = saved[name]
		end
		if not ok then
			error(err, 0)
		end
	end

	-- ---------------------------------------------------------------------------
	-- Registry
	-- ---------------------------------------------------------------------------
	Test("MailRecipients: realm keys follow the WoW Forever ruleset or drop the spaces", function()
		AssertEq(MR.RealmKey("TESTREALM EU5 Realm 7 PvE"), "pve", "WoW Forever realm key is the ruleset")
		AssertEq(MR.RealmKey("Area 52"), "area52", "a normal realm key drops the spaces")
		AssertEq(MR.RealmKey("TESTREALM EU5 Realm 9 PvP"), "pvp", "another ruleset is another key")
		AssertEq(MR.RealmKey(nil), nil, "no realm, no key")
	end)

	-- ---------------------------------------------------------------------------
	-- Reach, ordering
	-- ---------------------------------------------------------------------------
	Test("MailRecipients: mail reach follows faction, realm group, connected realms and region", function()
		local function Reason(other, opts)
			local ok, why = MR.CanMail(ME, other, opts or { connected = CONNECTED })
			return ok, why
		end
		AssertEq(Reason({ name = "Bram", realmKey = "pve", faction = "Alliance" }), true, "same faction and ruleset")
		local _, why = Reason({ name = "Horda", realmKey = "pve", faction = "Horde" })
		AssertEq(why, "faction", "other faction is refused")
		_, why = Reason({ name = "Otro", realmKey = "pvp", faction = "Alliance" })
		AssertEq(why, "realm", "another ruleset is refused")
		AssertEq(Reason({ name = "Conectado", realmKey = "area52", faction = "Alliance" }), true, "a connected realm is reachable")
		_, why = Reason({ name = "lumen", realmKey = "pve", faction = "Alliance" })
		AssertEq(why, "self", "the current character is not an alt of itself")
		_, why = Reason({ name = "Lejos", realmKey = "pve", faction = "Alliance", far = true })
		AssertEq(why, "region", "another region is refused")
		_, why = Reason({ name = "Sin faccion", realmKey = "pve" })
		AssertEq(why, "faction_unknown", "strict: an unknown faction is not reachable")
		AssertEq(MR.CanMail(ME, { name = "Amigo en juego" }, { connected = CONNECTED, lenient = true }), true,
			"lenient: an unknown faction and realm are allowed")
		_, why = MR.CanMail(ME, { name = "Horda", faction = "Horde" }, { lenient = true })
		AssertEq(why, "faction", "lenient still refuses a known faction mismatch")
	end)

	Test("MailRecipients: friends list shows online first, drops duplicates and refused names, guild only online", function()
		local friends = {
			{ name = "Offline", online = false, seen = 900, source = "bnet", realmKey = "pve", faction = "Alliance" },
			{ name = "Online", online = true, seen = 100, source = "bnet", realmKey = "pve", faction = "Alliance" },
			{ name = "Online", online = true, seen = 50, source = "bnet", realmKey = "pve", faction = "Alliance" },
			{ name = "Enemigo", online = true, faction = "Horde", realmKey = "pve" },
			{ name = "Lejos", online = true, far = true },
			{ name = "Amigo juego", online = true },
		}
		local out = MR.Friends(friends, ME, { connected = CONNECTED })
		AssertEq(#out, 3, "three friends reachable, one per name")
		AssertEq(out[1].name, "Online", "online first")
		AssertEq(out[2].name, "Amigo juego", "then the other online friend")
		AssertEq(out[3].name, "Offline", "offline last")

		local guild = { { name = "Gremio1", online = true }, { name = "Gremio2", online = false }, { name = "Lumen", online = true } }
		local online = MR.OnlineGuild(guild, ME)
		AssertEq(#online, 1, "only online members, not the current character")
		AssertEq(online[1].name, "Gremio1", "the online member")
	end)

	-- ---------------------------------------------------------------------------
	-- Autocomplete and recents
	-- ---------------------------------------------------------------------------
	Test("MailRecipients: autocomplete needs two letters, matches word starts, ranks alts, friends, recents and caps", function()
		local alts = { { name = "Bramwen" }, { name = "Abram" } }
		local friends = { { name = "Bram Friend" }, { name = "Brambo" }, { name = "Zz Bram" }, { name = "BRAMWEN" } }
		local recents = { { name = "Bramex" }, { name = "Bram" } }
		AssertEq(#MR.Suggest({ alts = alts }, "b"), 0, "one letter: no suggestions")

		local out = MR.Suggest({ alts = alts, friends = friends, recents = recents }, "bra")
		local names = {}
		for i = 1, #out do names[i] = out[i].name end
		AssertEq(table.concat(names, "|"), "Bramwen|Bram Friend|Brambo|Bramex|Bram|Zz Bram",
			"prefix matches first by source (alts, friends, recents), word-start matches last, no repeats")

		AssertEq(#MR.Suggest({ alts = alts, friends = friends, recents = recents }, "bra", 3), 3, "limit honoured")
		AssertEq(#MR.Suggest({ alts = { { name = "Ángel" } } }, "ang"), 1, "accents fold: Ángel matches ang")
		AssertEq(#MR.Suggest({ alts = { { name = "Xavi" } } }, "bra"), 0, "no match, no suggestion")
	end)

	Test("MailRecipients: recents move to the front, drop repeats (any case) and keep eight", function()
		local list = {}
		for i = 1, 9 do
			list = MR.PushRecent(list, "Amigo" .. i)
		end
		AssertEq(#list, 8, "capped at eight")
		AssertEq(list[1], "Amigo9", "most recent first")
		list = MR.PushRecent(list, "amigo5")
		AssertEq(list[1], "amigo5", "a repeat moves to the front")
		AssertEq(#list, 8, "a repeat does not grow the list")
		local count = 0
		for i = 1, #list do
			if MR.Fold(list[i]) == "amigo5" then count = count + 1 end
		end
		AssertEq(count, 1, "the name appears once")
	end)

	-- ---------------------------------------------------------------------------
	-- Picker model: search, choosing
	-- ---------------------------------------------------------------------------
	Test("MailRecipients: the picker search ignores case and accents, hides empty sections and choosing fills the box", function()
		local picker = MR.NewPicker({
			{ key = "recent", title = "RECIENTES", items = { { name = "José" } } },
			{ key = "friends", title = "AMIGOS", items = { { name = "Arthas", online = true }, { name = "Jaina", online = false }, { name = "Ysera" } } },
			{ key = "guild", title = "GREMIO EN LÍNEA", items = {} },
		})
		AssertEq(#picker:Items(), 4, "no query: every item (one recent, three friends)")

		picker:SetQuery("JOS")
		local items = picker:Items()
		AssertEq(#items, 1, "accents and case ignored")
		AssertEq(items[1].name, "José", "the match")
		local rows = picker:Rows()
		AssertEq(rows[1].kind, "header", "its section header comes first")
		AssertEq(rows[1].title, "RECIENTES", "and it is the recents section")
		AssertEq(#rows, 2, "empty sections are left out")

		picker:SetQuery("ja")
		AssertEq(picker:Items()[1].name, "Jaina", "substring match inside a name")

		local box = { text = "" }
		local chosen = picker:Choose(picker:Items()[1], function(n) box.text = n end)
		AssertEq(chosen, "Jaina", "choosing returns the name")
		AssertEq(box.text, "Jaina", "and fills the recipient box")
		AssertEq(picker:Choose(nil, function() box.text = "otro" end), nil, "no item, nothing chosen")
		AssertEq(box.text, "Jaina", "the box is untouched")

		picker:SetQuery("zzz")
		AssertEq(#picker:Rows(), 0, "no match, no rows")
	end)

	-- ---------------------------------------------------------------------------
	-- Client reads (MailContacts) with client stubs
	-- ---------------------------------------------------------------------------
	local function PlayerStubs()
		return {
			UnitName = function() return "Lumen", nil end,
			GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end,
			UnitFactionGroup = function() return "Alliance", "Alianza" end,
			UnitClass = function() return "Mage", "MAGE" end,
			UnitLevel = function() return 60 end,
			IsInGuild = function() return false end,
		}
	end

	Test("MailContacts: the core registers this character from the client", function()
		WithClientGlobals(PlayerStubs(), function()
			_G.AgioDB = nil
			Agio.db = nil
			Agio.Config.Init()

			local rec = Contacts.RegisterSelf("test")
			AssertEq(rec.name, "Lumen", "name read from the client")
			AssertEq(rec.faction, "Alliance", "faction read from the client")
			AssertEq(rec.class, "MAGE", "class token read from the client")
			AssertEq(#Contacts.Alts(), 0, "no other character is known yet")

			Contacts.RegisterSelf("test")
			AssertEq(#Contacts.Alts(), 0, "the current character is never its own alt")
		end)
	end)

	Test("MailContacts: a Battle.net friend's character is listed while online and kept, offline, from the last sighting", function()
		local online = true
		local stubs = PlayerStubs()
		stubs.BNGetNumFriends = function() return 2, 1 end
		stubs.C_BattleNet = {
			GetFriendAccountInfo = function(i)
				if i == 1 then
					return {
						bnetAccountID = 11, battleTag = "Amigo#1111",
						gameAccountInfo = {
							isOnline = online, clientProgram = "WoW", characterName = "Bram", characterLevel = 40,
							factionName = "Alliance", realmName = "TESTREALM EU5 Realm 3 PvE", isInCurrentRegion = true,
						},
					}
				end
				return { bnetAccountID = 12, battleTag = "Otro#2222", gameAccountInfo = { isOnline = false } }
			end,
		}
		WithClientGlobals(stubs, function()
			Agio.Config.Init()
			Agio.db.mailFriendChars = {}

			local function FindFriend(snap, name)
				for i = 1, #snap.friends do
					if snap.friends[i].name == name then return snap.friends[i] end
				end
				return nil
			end

			local snap = Contacts.ReadSocial()
			local bram = FindFriend(snap, "Bram")
			AssertTrue(bram ~= nil, "the online friend's character is listed")
			AssertEq(bram.online, true, "as online")
			AssertTrue(Agio.db.mailFriendChars[11] ~= nil, "and kept in the cache")

			online = false
			snap = Contacts.ReadSocial()
			bram = FindFriend(snap, "Bram")
			AssertTrue(bram ~= nil, "still listed once offline, from the cache")
			AssertEq(bram.online, false, "as offline")
			AssertEq(bram.realmKey, nil, "a disconnected friend has no cached realm")
			AssertEq(bram.realm, nil, "no cached realm name")
			AssertEq(bram.class, nil, "no cached class")
			AssertEq(bram.level, nil, "no cached level")
			AssertEq(bram.faction, nil, "no cached faction")
			AssertEq(bram.far, nil, "no cached region flag")
			AssertEq(bram.name, "Bram", "only the name remains")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Recents after a successful send (MailFSM)
	-- ---------------------------------------------------------------------------
	Test("MailFSM: a successful bulk send remembers the recipient in recents, a failed one does not", function()
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		Agio.db.mailAltMemory = nil
		Agio.db.mailAlts = nil
		local sent = {}
		FSM.Stop("test_reset")
		FSM._api = {
			GetContainerNumSlots = function(bag) return (bag == 0) and 1 or 0 end,
			GetContainerItemInfo = function(bag, slot)
				if bag == 0 and slot == 1 then
					return { itemID = 2770, stackCount = 5, isLocked = false, isBound = false, quality = 1, name = "Mena de Cobre" }
				end
				return nil
			end,
			GetItemInfo = function() return nil end,
			PickupContainerItem = function() end,
			ClearSendMail = function() end,
			ClickSendMailItemButton = function() end,
			SendMail = function(dest) sent[#sent + 1] = dest end,
			After = function() end,
			GetTime = function() return 0 end,
		}

		local okSend = FSM.Send({ dest = "Amigo Uno", pattern = "Cobre", subject = "T" })
		AssertEq(okSend, true, "bulk send started")
		AssertEq(sent[1], "Amigo Uno", "the mail went to the recipient")
		FSM.OnWoWEvent("MAIL_SEND_SUCCESS")
		AssertEq(Agio.db.mailRecents[1], "Amigo Uno", "remembered after the send succeeded")
		FSM.Stop("test_done")

		FSM.Send({ dest = "Fallido", pattern = "Cobre", subject = "T" })
		FSM.OnWoWEvent("MAIL_FAILED")
		AssertEq(Agio.db.mailRecents[1], "Amigo Uno", "a failed send does not reach the recents")
		AssertEq(#Agio.db.mailRecents, 1, "and nothing else was added")
		FSM.Stop("test_done")
		FSM.ResetAPI()
	end)

	Test("Mail contacts: favorites go first, hidden contacts leave and come back with showHidden", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		local sections = {
			{ key = "alts", title = "MIS ALTS", items = { { name = "Jaina" }, { name = "Thrall" } } },
			{ key = "friends", title = "AMIGOS", items = { { name = "Jaina" }, { name = "Anduin" }, { name = "Sylvanas" } } },
		}
		AssertEq(Contacts.ToggleFavorite("Sylvanas"), true, "Sylvanas becomes a favorite")
		AssertEq(Contacts.ToggleHidden("Thrall"), true, "Thrall becomes hidden")
		local arranged = MR.Arrange(sections, { favorites = Contacts.FavoriteSet(), hidden = Contacts.HiddenSet() })
		AssertEq(arranged[1].key, "favorites", "favorites section is first")
		AssertEq(arranged[1].items[1].name, "Sylvanas", "the favorite is listed on top")
		AssertEq(#arranged[2].items, 1, "alts keep only the visible alt (Thrall hidden)")
		AssertEq(#arranged[3].items, 1, "Jaina is listed once (alts win) and the favorite left the friends")
		AssertEq(arranged[3].items[1].name, "Anduin", "friends keep Anduin")
		local shown = MR.Arrange(sections, { favorites = Contacts.FavoriteSet(), hidden = Contacts.HiddenSet(), showHidden = true })
		AssertEq(#shown[2].items, 2, "showHidden brings Thrall back")
		AssertEq(shown[2].items[2].hidden, true, "and flags him as hidden")
		AssertEq(Contacts.ToggleHidden("Thrall"), false, "a second right click unhides him")
		AssertEq(Contacts.ToggleFavorite("Sylvanas"), false, "the star toggles the favorite off")
	end)

	Test("Mail contacts: the live case (realm 'realm', similar names) registers this character and lists every other character", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.accountCharacters = {
			["Faro Ventisca@normal"] = { name = "Faro Ventisca", realm = "normal", realmKey = "normal", seen = 20 },
			["Faro Ventisco@normal"] = { name = "Faro Ventisco", realm = "normal", realmKey = "normal", seen = 10 },
			["Otroalt@normal"] = { name = "Otroalt", realm = "normal", realmKey = "normal", seen = 5 },
		}
		WithClientGlobals({
			UnitName = function() return "Faro" end,
			GetRealmName = function() return "realm" end,
			UnitFactionGroup = function() return "Horde" end,
			UnitClass = function() return "Paladin", "PALADIN" end,
			UnitLevel = function() return 26 end,
		}, function()
			local rec = Contacts.RegisterSelf("test")
			AssertTrue(rec ~= nil, "this character registers in the mail registry")
			local alts = Contacts.Alts()
			AssertEq(#alts, 3, "every other character is an alt, names that only look similar included")
			for i = 1, #alts do
				AssertEq(alts[i].name ~= "Faro", true, "the current character is never listed")
			end
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Core identity contract: Forever compound names, realm separators and self-send
	-- ---------------------------------------------------------------------------
	local SELF = {
		name = "Lumen",
		surname = "Ventisca",
		fullName = "Lumen Ventisca",
		realm = "TESTREALM EU5 Realm 7 PvE",
		realmKey = "pve",
		normalizedRealm = "TESTREALMEU5Realm7PvE",
		faction = "Alliance",
	}

	Test("Characters: IsSelf rejects every spelling of the connected character", function()
		local C = Agio.Characters
		AssertEq(C.IsSelf("Lumen", SELF), true, "bare first name")
		AssertEq(C.IsSelf("lumen", SELF), true, "other case")
		AssertEq(C.IsSelf("  LUMEN  ", SELF), true, "surrounding spaces")
		AssertEq(C.IsSelf("Lumen Ventisca", SELF), true, "Forever compound name")
		AssertEq(C.IsSelf("lumen   ventisca", SELF), true, "compound name, case and inner spaces")
		AssertEq(C.IsSelf("Lumen-PvE", SELF), true, "Name-Realm")
		AssertEq(C.IsSelf("Lumen - PvE", SELF), true, "Name - Realm")
		AssertEq(C.IsSelf("Lumen Ventisca-TESTREALM EU5 Realm 7 PvE", SELF), true, "compound Name-Realm")
		AssertEq(C.IsSelf("Lumen Ventisca - TESTREALM EU5 Realm 7 PvE", SELF), true, "compound Name - Realm")
		AssertEq(C.IsSelf("Lumen-Otro", SELF), false, "same name, another realm is another player")
		AssertEq(C.IsSelf("Otro", SELF), false, "another name")
		AssertEq(C.IsSelf("", SELF), false, "empty is not self")
		AssertEq(C.IsSelf(nil, SELF), false, "nil is not self")
		AssertEq(C.IsSelf("Jose", { name = "José" }), true, "UTF-8 accent folded for comparison")
		AssertEq(C.IsSelf("JOSÉ", { name = "Jose" }), true, "UTF-8 accent folded both ways")
	end)

	Test("Characters: CanMailTo and MailRecipients.CanMail use the same identity contract", function()
		local C = Agio.Characters
		local ok, why = C.CanMailTo("Lumen - PvE", { me = SELF })
		AssertEq(ok, false, "core rejects self")
		AssertEq(why, "self", "core self reason")
		ok, why = C.CanMailTo("Bram", { me = SELF })
		AssertEq(ok, true, "a bare name on the same realm is reachable")
		ok, why = C.CanMailTo("Bram-PvP", { me = SELF })
		AssertEq(ok, false, "another realm is not reachable")
		AssertEq(why, "realm", "core realm reason")
		ok, why = C.CanMailTo({ name = "Horda", realmKey = "pve", faction = "Horde" }, { me = SELF })
		AssertEq(ok, false, "another faction is not reachable")
		AssertEq(why, "faction", "core faction reason")

		ok, why = MR.CanMail(SELF, "Lumen-PvE")
		AssertEq(ok, false, "MailRecipients rejects the self string")
		AssertEq(why, "self", "MailRecipients reuses the core reason")
		ok, why = MR.CanMail(SELF, "Lumen Ventisca - TESTREALM EU5 Realm 7 PvE")
		AssertEq(ok, false, "compound Name - Realm is self")
		AssertEq(why, "self", "compound self reason")
		AssertEq(MR.CanMail(SELF, "Bram"), true, "another name is reachable")
	end)

	Test("Characters: GetAlts(mailEligible) applies self, faction and realm, while plain GetAlts keeps other realms", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.accountCharacters = {
			["Lumen@pve"] = { name = "Lumen", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", faction = "Horde", guid = "Player-1-SELF", seen = 50 },
			["Banco@pve"] = { name = "Banco", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", faction = "Horde", seen = 40 },
			["Enemigo@pve"] = { name = "Enemigo", realm = "TESTREALM EU5 Realm 7 PvE", realmKey = "pve", faction = "Alliance", seen = 30 },
			["Lejano@pvp"] = { name = "Lejano", realm = "TESTREALM EU5 Realm 9 PvP", realmKey = "pvp", faction = "Horde", seen = 20 },
		}
		local stubs = PlayerStubs()
		stubs.UnitName = function() return "Lumen", "Ventisca" end
		stubs.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
		stubs.UnitFactionGroup = function() return "Horde" end
		stubs.UnitGUID = function() return "Player-1-SELF" end
		WithClientGlobals(stubs, function()
			local C = Agio.Characters
			local all = C.GetAlts()
			AssertEq(#all, 3, "plain GetAlts keeps every other character")
			local eligible = C.GetAlts({ mailEligible = true })
			AssertEq(#eligible, 1, "mailEligible keeps only the same faction and realm")
			AssertEq(eligible[1].name, "Banco", "the eligible alt")
			AssertEq(Agio.Contracts.IsSelfCharacter("lumen - pve"), true, "the contract wrapper exposes IsSelf")
			AssertEq(Agio.Contracts.CanMailCharacter("Lumen-PvE"), false, "the contract wrapper exposes CanMailTo")
		end)
	end)

	Test("MailRecipients: RecentItems drops the connected character even from old SavedVariables", function()
		local items = MR.RecentItems({ "Lumen", "Bram", "lumen - pve", "Lumen Ventisca" }, nil, SELF)
		AssertEq(#items, 1, "only the other character survives")
		AssertEq(items[1].name, "Bram", "the other character")
	end)

	Test("MailContacts: ReadSocial filters self and alts of another faction or realm", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		-- Exact production schema: "Name Surname@realmKey" and legacy records without faction.
		Agio.db.accountCharacters = {
			["Lumen Ventisca@normal"] = { name = "Lumen Ventisca", realm = "normal", realmKey = "normal", seen = 50 },
			["Banco Central@normal"] = { name = "Banco Central", realm = "normal", realmKey = "normal", seen = 40 },
			["Enemigo@normal"] = { name = "Enemigo", realm = "normal", realmKey = "normal", faction = "Alliance", seen = 30 },
			["Lejano@pvp"] = { name = "Lejano", realm = "pvp", realmKey = "pvp", faction = "Horde", seen = 20 },
		}
		local stubs = PlayerStubs()
		stubs.UnitName = function() return "Lumen", "Ventisca" end
		stubs.GetRealmName = function() return "normal" end
		stubs.UnitFactionGroup = function() return "Horde" end
		WithClientGlobals(stubs, function()
			Contacts.RegisterSelf("test")
			local snap = Contacts.ReadSocial()
			AssertEq(#snap.alts, 1, "only the same faction and realm alt remains")
			AssertEq(snap.alts[1].name, "Banco Central", "the eligible compound-name alt")
		end)
	end)

	Test("Characters: the persisted Name Surname@realmKey schema matches the live compound name", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.accountCharacters = {
			["Lumen Ventisca@normal"] = { name = "Lumen Ventisca", realm = "normal", realmKey = "normal", seen = 10 },
		}
		local stubs = PlayerStubs()
		stubs.UnitName = function() return "Lumen", "Ventisca" end
		stubs.GetRealmName = function() return "normal" end
		stubs.UnitFactionGroup = function() return "Horde" end
		stubs.UnitGUID = nil
		WithClientGlobals(stubs, function()
			local C = Agio.Characters
			local rec = C.RegisterCurrent()
			AssertTrue(rec ~= nil, "the persisted record is matched")
			AssertEq(rec.name, "Lumen Ventisca", "the stored key keeps the compound name")
			local count = 0
			for _ in pairs(Agio.db.accountCharacters) do count = count + 1 end
			AssertEq(count, 1, "no duplicate first-name record is created")
			AssertEq(#C.GetAlts(), 0, "the compound-name self is not an alt")
			Agio.db.mailRecents = { "Lumen Ventisca", "Faro Gris" }
			local recents = Contacts.RecentItems()
			AssertEq(#recents, 1, "the persisted self recent is dropped")
			AssertEq(recents[1].name, "Faro Gris", "the other recent remains")
		end)
	end)

	Test("MailFSM: Send to self aborts with self_recipient and never sends", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		local sent = {}
		FSM.Stop("test_reset")
		FSM._api = {
			GetInboxNumItems = function() return 0, 0 end,
			GetContainerNumSlots = function(bag) return (bag == 0) and 1 or 0 end,
			GetContainerItemInfo = function(bag, slot)
				if bag == 0 and slot == 1 then
					return { itemID = 2770, stackCount = 5, isLocked = false, isBound = false, quality = 1, name = "Mena de Cobre" }
				end
				return nil
			end,
			GetItemInfo = function() return nil end,
			PickupContainerItem = function() end,
			ClearSendMail = function() end,
			ClickSendMailItemButton = function() end,
			SendMail = function(dest) sent[#sent + 1] = dest end,
			After = function() end,
			GetTime = function() return 0 end,
		}
		local stubs = PlayerStubs()
		stubs.UnitName = function() return "Lumen", "Ventisca" end
		stubs.GetRealmName = function() return "TESTREALM EU5 Realm 7 PvE" end
		stubs.UnitFactionGroup = function() return "Alliance" end
		WithClientGlobals(stubs, function()
			local ok, reason = FSM.Send({ dest = "lumen ventisca - pve", pattern = "Cobre", subject = "T" })
			AssertEq(ok, false, "the send is rejected")
			AssertEq(reason, "self_recipient", "the explicit self reason")
			AssertEq(#sent, 0, "SendMail was never called")
			local st = FSM.GetState()
			AssertEq(st.state, "IDLE", "the FSM stays idle")
			AssertEq(st.kind, "idle", "no operation started")
		end)
		FSM.ResetAPI()
	end)
end
