-- Offline tests for the Contactos storage and grouped table model of the Mail module: the four saved keys
-- (mailRecents, mailFriendChars, mailFavorites, mailHiddenContacts), favorites/hidden toggles and the table grouping
-- FAVORITOS / MIS ALTS / RECIENTES / AMIGOS / GREMIO EN LÍNEA with hidden contacts handled by the show-hidden toggle.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_contacts.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Contacts = Agio.MODULES.MailContacts
	local MR = Agio.MODULES.MailRecipients
	assert(Contacts and MR, "mail_contacts: MailContacts and MailRecipients must be loaded first")
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailRecents = {}
		Agio.db.mailFriendChars = {}
		Agio.db.mailFavorites = {}
		Agio.db.mailHiddenContacts = {}
	end

	Test("Mail contacts: the saved keys are created as current-shape tables and favorites/hidden toggle", function()
		Fresh()
		local db = Contacts.EnsureDB()
		AssertTrue(type(db.mailRecents) == "table", "mailRecents table")
		AssertTrue(type(db.mailFriendChars) == "table", "mailFriendChars table")
		AssertTrue(type(db.mailFavorites) == "table", "mailFavorites table")
		AssertTrue(type(db.mailHiddenContacts) == "table", "mailHiddenContacts table")
		AssertEq(Contacts.ToggleFavorite("Amigo Uno"), true, "favorite on")
		AssertEq(Contacts.FavoriteSet()[MR.Fold("Amigo Uno")], true, "stored under the folded name")
		AssertEq(Contacts.ToggleHidden("Amigo Uno"), true, "hidden on")
		AssertEq(Contacts.HiddenSet()[MR.Fold("Amigo Uno")], true, "hidden stored")
		AssertEq(Contacts.ToggleHidden("Amigo Uno"), false, "hidden off")
		AssertEq(Contacts.ToggleFavorite("Amigo Uno"), false, "favorite off")
		AssertEq(next(Agio.db.mailAltMemory or {}), nil, "no SQL memory entry is touched")
	end)

	Test("Mail contacts: rows group FAVORITOS / MIS ALTS / RECIENTES / AMIGOS / GREMIO EN LÍNEA and hidden can come back", function()
		Fresh()
		Contacts.ToggleFavorite("Favorito")
		Contacts.ToggleHidden("Oculto")
		local sections = {
			{ key = "alts", title = "MIS ALTS", items = { { name = "Alt Uno", source = "alt" }, { name = "Oculto", source = "alt" } } },
			{ key = "recent", title = "RECIENTES", items = { { name = "Reciente" }, { name = "Alt Uno" } } },
			{ key = "friends", title = "AMIGOS", items = { { name = "Amigo", online = true }, { name = "Favorito" } } },
			{ key = "guild", title = "GREMIO EN LÍNEA", items = { { name = "Gremial", online = true } } },
		}
		local arranged = MR.Arrange(sections, {
			favorites = Contacts.FavoriteSet(),
			hidden = Contacts.HiddenSet(),
			hiddenTitle = nil,
			favoritesTitle = "FAVORITOS",
		})
		AssertEq(arranged[1].title, "FAVORITOS", "favorites first")
		AssertEq(arranged[1].items[1].name, "Favorito", "the favorite moves to the top group")
		AssertEq(arranged[2].key, "alts", "then MIS ALTS")
		AssertEq(#arranged[2].items, 1, "hidden contact left out")
		AssertEq(arranged[2].items[1].name, "Alt Uno", "visible alt kept")
		AssertEq(arranged[3].key, "recent", "then RECIENTES")
		AssertEq(arranged[3].items[1].name, "Reciente", "duplicate Alt Uno appears once, in its first group")
		AssertEq(arranged[4].key, "friends", "then AMIGOS")
		AssertEq(arranged[5].key, "guild", "then GREMIO EN LÍNEA")
		-- Query filtering hides empty groups but keeps the header of non-empty ones.
		local picker = MR.NewPicker(arranged)
		picker:SetQuery("grem")
		local rows = picker:Rows()
		AssertEq(#rows, 2, "one header and one item")
		AssertEq(rows[1].kind, "header", "header first")
		AssertEq(rows[2].item.name, "Gremial", "matching contact")
		-- Show hidden brings the hidden contact back flagged.
		local shown = MR.Arrange(sections, {
			favorites = Contacts.FavoriteSet(),
			hidden = Contacts.HiddenSet(),
			showHidden = true,
			favoritesTitle = "FAVORITOS",
		})
		local foundHidden = false
		for _, item in ipairs(shown[2].items) do
			if item.name == "Oculto" then
				foundHidden = item.hidden == true
			end
		end
		AssertEq(foundHidden, true, "showHidden brings the hidden contact back with the hidden flag")
	end)

	Test("Mail contacts: recents keep eight, move to the front and drop the connected character", function()
		Fresh()
		local list = {}
		for i = 1, 9 do
			list = MR.PushRecent(list, "Amigo" .. i)
		end
		AssertEq(#list, 8, "capped at eight")
		AssertEq(list[1], "Amigo9", "most recent first")
		local items = MR.RecentItems(list, nil, { name = "Amigo9" })
		AssertEq(items[1].name, "Amigo8", "the connected character is never a recent recipient")
		AssertEq(#items, 7, "and is dropped from the list")
	end)

	Test("Mail contacts: favorites keep the order of the sections, as the prototype lists them", function()
		Fresh()
		Contacts.ToggleFavorite("Zeta")
		Contacts.ToggleFavorite("Alfa")
		local arranged = MR.Arrange({
			{ key = "alts", title = "MIS ALTS", items = { { name = "Zeta", source = "alt" } } },
			{ key = "friends", title = "AMIGOS", items = { { name = "Alfa", online = true } } },
		}, { favorites = Contacts.FavoriteSet(), hidden = Contacts.HiddenSet(), favoritesTitle = "FAVORITOS" })
		AssertEq(arranged[1].items[1].name, "Zeta", "the alt comes first: the section order, not the name")
		AssertEq(arranged[1].items[2].name, "Alfa", "then the friend")
	end)

	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
