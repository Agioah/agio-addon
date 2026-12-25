-- Offline tests of the configuration's Mailbox page (Agio/UI/Config/ConfigMail.lua, docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md,
-- "Mailbox page") and of the data it reads and writes: the ignored suggestions (Alts.IgnoredSuggestions and
-- Alts.RestoreSuggestion), the 7-day history of every character (History.CountAll and History.ClearAll), the page itself in
-- the window stub, and the texts of the page and of the two help texts fixed with it.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/config_mail_page.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Alts = Agio.MODULES.MailAlts
	local History = Agio.MODULES.MailHistory
	assert(Alts and History and Agio.Theme and Agio.Strings, "config_mail_page: MailAlts, MailHistory, Theme and Strings must be loaded first")
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	local DAY = 86400
	local NOW = 1800000000

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end

	local function LoadFresh(path)
		local chunk, err = loadfile(path)
		assert(chunk, "no carga " .. path .. ": " .. tostring(err))
		return chunk()
	end

	-- Runs fn with the client locale replaced, then restores it (also when fn fails).
	local function WithLocale(locale, fn)
		local prevLocale = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = prevLocale
		if not ok then error(err, 0) end
	end

	-- A fresh account store: no ignored suggestions, no history, no recent recipients.
	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailAlts = nil
		Agio.db.mailHistory = nil
		Agio.db.mailRecents = nil
	end

	-- A text that is on screen, as the window draws it (raw or uppercase, the section headings are uppercase).
	local function Shown(texts, text)
		return texts[text] or texts[Agio.Theme.Text.Upper(text)]
	end

	-- The clickable button that shows `text`: the first text under root whose parent has an OnClick script.
	local function ClickableText(root, text)
		for _, w in ipairs(Stub.Subtree(root)) do
			local parent = w.__text == text and w.__parent or nil
			if parent and parent.__scripts and parent.__scripts.OnClick and Stub.ShownUnder(parent, root) then
				return parent
			end
		end
		return nil
	end

	-- Loads the configuration pages and the window as the window tests do, opens the Mailbox page and calls fn with the
	-- window frame while the stub client is installed.
	local function OpenMailPage(fn)
		for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail", "ConfigUI", "ConfigData" }) do
			LoadFresh("Agio/UI/Config/" .. file .. ".lua")
		end
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			WithLocale("esES", function()
				Agio.UI.OpenConfig("test")
				Agio.UI.ConfigWindow.SelectPage("mail")
				fn(Stub.FindFrame("AgioConfigFrame"))
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end

	Test("Mailbox data: the ignored suggestions are listed in a stable order, and each restores by its id or its string key", function()
		Fresh()
		Alts.IgnoreSuggestion("Zelda-Forever", "cat", "Tela")
		Alts.IgnoreSuggestion("Arthas-Forever", "item", 1001)
		Alts.IgnoreSuggestion("Arthas-Forever", "item", 1002)
		Alts.IgnoreSuggestion("Arthas-Forever", "cat", "Metal")
		local list = Alts.IgnoredSuggestions()
		AssertEq(#list, 4, "four ignored suggestions are listed")
		AssertEq(list[1].alt, "Arthas-Forever", "the alts sort first")
		AssertEq(list[1].kind, "cat", "a category sorts before an item of the same alt")
		AssertEq(list[1].v, "Metal", "the category is its name")
		AssertEq(list[2].kind, "item", "then the items of the alt")
		AssertEq(list[2].v, 1001, "an item id comes back as a number")
		AssertEq(list[3].v, 1002, "the second item id too")
		AssertEq(list[4].alt, "Zelda-Forever", "the other alt last")

		AssertEq(Alts.RestoreSuggestion("Arthas-Forever", "item", 1001), true, "a restore by the id removes it")
		AssertEq(Alts.IsSuggestionIgnored("Arthas-Forever", "item", 1001), false, "the id form is offered again")
		AssertEq(Alts.IsSuggestionIgnored("Arthas-Forever", "item", "1001"), false, "the string form is offered again")
		AssertEq(Alts.RestoreSuggestion("Arthas-Forever", "item", "1002"), true, "a restore by the string key removes it")
		AssertEq(#Alts.IgnoredSuggestions(), 2, "two suggestions stay ignored")
		AssertEq(Alts.RestoreSuggestion("Arthas-Forever", "item", 1001), false, "a second restore finds nothing")
	end)

	Test("Mailbox data: the history count covers every character inside the 7 days, and Clear removes every letter", function()
		Fresh()
		local mine = History.Entries("Arthas-Forever", true)
		mine[#mine + 1] = { lid = "a1", at = NOW - 2 * DAY }
		mine[#mine + 1] = { lid = "a2", at = NOW - 8 * DAY }
		local other = History.Entries("Zelda-Forever", true)
		other[#other + 1] = { lid = "z1", at = NOW - DAY }
		AssertEq(History.CountAll(NOW), 2, "the letters inside the 7 days of every character are counted, the old one is not")
		AssertEq(History.ClearAll(), 3, "Clear returns every letter it removes, the old one too")
		AssertEq(History.CountAll(NOW), 0, "nothing is counted after Clear")
		AssertEq(next(Agio.db.mailHistory or {}), nil, "no character keeps a history list")
	end)

	Test("Mailbox page: alts, ignored suggestions and saved data are on the page; the characters and the friends cache are not", function()
		Fresh()
		Alts.IgnoreSuggestion("Arthas-Forever", "cat", "Metal")
		-- A market alt that cannot receive mail now stays the current value, shown by its name.
		Alts.SetMarketAlt("Ghost-Otherrealm")
		Agio.db.mailRecents = { "Jaina-Forever" }
		Agio.db.mailFriendChars = { ["Bob-Forever"] = true }
		OpenMailPage(function(cfg)
			AssertTrue(cfg ~= nil, "the configuration window is built")
			local texts = Stub.VisibleTexts(cfg)
			for _, text in ipairs({
				"BUZÓN - CONFIGURACIÓN", "ALTS", "Alt de mercado", "Qué recibe", "Ghost-Otherrealm",
				"SUGERENCIAS IGNORADAS (1)", "Metal", "Categoría para Arthas-Forever", "Restaurar",
				"DATOS GUARDADOS", "Historial de 7 días (0)", "Destinatarios recientes (1)", "Borrar",
			}) do
				AssertTrue(Shown(texts, text) ~= nil, "the page shows " .. text)
			end
			for _, text in ipairs({ "PERSONAJES DE LA CUENTA (ALTS)", "CACHÉ DE AMIGOS", "Limpiar caché", "Contactos en caché: 1" }) do
				AssertEq(Shown(texts, text), nil, "the page no longer shows " .. text)
			end
			AssertEq(Agio.db.mailFriendChars["Bob-Forever"], true, "opening the page deletes no cached friend")
		end)
	end)

	Test("Mailbox page: Restaurar gives the suggestion back at once, the count goes down, and no toast is shown", function()
		Fresh()
		Alts.IgnoreSuggestion("Arthas-Forever", "item", 1001)
		Alts.IgnoreSuggestion("Arthas-Forever", "cat", "Metal")
		local kit = Agio.Kit
		local realNotify = kit.Notify
		local toasts = 0
		kit.Notify = function() toasts = toasts + 1 end
		local ok, err = pcall(function()
			OpenMailPage(function(cfg)
				-- Categories sort before items, so the first Restaurar is the one of "Metal".
				local btn = ClickableText(cfg, "Restaurar")
				AssertTrue(btn ~= nil, "the first ignored row has its Restaurar button")
				btn:Click()
				AssertEq(Alts.IsSuggestionIgnored("Arthas-Forever", "cat", "Metal"), false, "the category is offered again")
				AssertEq(#Alts.IgnoredSuggestions(), 1, "one suggestion stays ignored")
				local texts = Stub.VisibleTexts(cfg)
				AssertTrue(Shown(texts, "SUGERENCIAS IGNORADAS (1)") ~= nil, "the count of the page goes down at once")
				AssertEq(toasts, 0, "a restore shows no toast")
			end)
		end)
		kit.Notify = realNotify
		if not ok then error(err, 0) end
	end)

	Test("Mailbox page: Borrar asks inside the window first, with the history title and text, and deletes nothing yet", function()
		Fresh()
		Agio.db.mailRecents = { "Jaina-Forever" }
		OpenMailPage(function(cfg)
			local btn = ClickableText(cfg, "Borrar")
			AssertTrue(btn ~= nil, "the history row has its Borrar button")
			btn:Click()
			local texts = Stub.VisibleTexts(cfg)
			AssertTrue(Shown(texts, "Borrar historial") ~= nil, "the history asks with its title")
			AssertTrue(Shown(texts, "Se borrará el historial del buzón de todos tus personajes.") ~= nil, "the history asks with its text")
			AssertEq(#Agio.db.mailRecents, 1, "nothing is deleted before the confirmation")
		end)
	end)

	Test("Mailbox page: with Agio_Mail not loaded the alt and history rows are not built, and the page does not fail", function()
		Fresh()
		local savedAlts, savedHistory = Agio.MODULES.MailAlts, Agio.MODULES.MailHistory
		Agio.MODULES.MailAlts = nil
		Agio.MODULES.MailHistory = nil
		local ok, err = pcall(function()
			OpenMailPage(function(cfg)
				AssertTrue(cfg ~= nil, "the window is built")
				local texts = Stub.VisibleTexts(cfg)
				AssertEq(Shown(texts, "ALTS"), nil, "no alt rows without Agio_Mail")
				AssertEq(Shown(texts, "SUGERENCIAS IGNORADAS (0)"), nil, "no ignored suggestions without Agio_Mail")
				AssertTrue(Shown(texts, "DATOS GUARDADOS") ~= nil, "the saved data section stays")
				AssertTrue(Shown(texts, "Destinatarios recientes (0)") ~= nil, "the recent recipients stay, they are the core's")
			end)
		end)
		Agio.MODULES.MailAlts, Agio.MODULES.MailHistory = savedAlts, savedHistory
		if not ok then error(err, 0) end
	end)

	Test("Mailbox page: every text it uses exists in es and en, and the texts nobody uses any more are gone", function()
		local Strings = Agio.Strings
		assert(loadfile("Agio/UI/Config/ConfigStrings.lua"))()
		local src = ReadSource("Agio/UI/Config/ConfigMail.lua")
		local seen = 0
		for key in src:gmatch('"(cfg_[%w_]+)"') do
			seen = seen + 1
			local entry = Strings.Entry("cfg", key)
			AssertTrue(entry ~= nil and type(entry.es) == "string" and entry.es ~= "", "the page text " .. key .. " has its Spanish text")
			AssertTrue(type(entry.en) == "string" and entry.en ~= "", "the page text " .. key .. " has its English text")
		end
		AssertTrue(seen > 20, "the page names its texts by key")
		for _, key in ipairs({ "cfg_mail_chars", "cfg_mail_friends", "cfg_mail_friends_help", "cfg_mail_recents",
			"cfg_mail_recent_remove_tip", "cfg_mail_char_remove_tip", "cfg_empty_list", "cfg_clear_all", "cfg_clear_cache",
			"cfg_friends_count" }) do
			AssertEq(Strings.Entry("cfg", key), nil, key .. " has no string any more")
		end
		AssertEq(src:find("CreateIgnoreButton", 1, true), nil, "the page has no remove icon any more")
		AssertEq(src:find("Characters.Remove", 1, true), nil, "the page never removes an account character")
		AssertEq(src:find("mailFriendChars", 1, true), nil, "the page never clears the friends cache")
		AssertEq(src:find("Kit.Notify", 1, true), nil, "the page shows no toast")
		AssertTrue(src:find('Agio.Log("info", "config", "mail.history.clear"', 1, true) ~= nil, "the history deletion is logged")
		AssertTrue(src:find('Agio.Log("info", "config", "mail.recents.clear"', 1, true) ~= nil, "the recipients deletion is logged")
	end)

	Test("Mailbox page: an open Mailbox window follows the page at once (MAIL_SETTINGS_CHANGED), and the two help texts say what they count", function()
		local panel = ReadSource("Agio_Mail/UI/MailPanel.lua")
		AssertTrue(panel:find("MAIL_SETTINGS_CHANGED", 1, true) ~= nil, "the Mailbox window listens to the page's change event")
		local config = ReadSource("Agio/UI/Config/ConfigMail.lua")
		AssertTrue(config:find("NotifySettingsChanged()", 1, true) ~= nil, "the page announces its changes")

		local accounting = ReadSource("Agio_Accounting/UI/ConfigAccounting.lua")
		AssertTrue(accounting:find('cfg_acc_col_stock_help = { es = "Objetos comprados que aún no has vendido.", en = "Items bought that you have not sold yet." }', 1, true) ~= nil,
			"Pendiente counts the bought items not sold yet, in es and en")
		AssertEq(accounting:find("Ventas aún sin cobrar", 1, true), nil, "the old Pendiente text is gone")

		local deals = ReadSource("Agio_Deals/UI/ConfigDealsPage.lua")
		AssertTrue(deals:find('cfg_deals_only_help = { es = "Oculta los objetos que no se venden.", en = "Hides the items that do not sell." }', 1, true) ~= nil,
			"the sales filter hides the items that do not sell, in es and en")
		AssertEq(deals:find("casi nadie", 1, true), nil, "the old sales filter text is gone")
	end)

end
