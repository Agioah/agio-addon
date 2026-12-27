-- Offline tests for the interface language (the uiLanguage preference): Agio/Core/Strings.lua (Lang, SyncLanguage,
-- Retranslate), Agio/Core/Config.lua (LANGUAGE_CHANGED once per real change), Agio/UI/Theme/Text.lua (RefreshLanguage) and
-- the Interface page of the configuration window (Agio/UI/Config/ConfigUI.lua, the segmented language control).
-- The Auction House and the Dashboard windows are checked live by scripts/ui_smoke.lua: they are built once per process, and
-- an offline test cannot rebuild them without changing the windows the other tests use.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ui_language.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	-- The clickable button that shows `text`: the first text under root whose parent has an OnClick script.
	local function ClickableText(root, text)
		for _, w in ipairs(Stub.Subtree(root)) do
			local parent = w.__text == text and w.__parent or nil
			if parent and parent.__scripts and parent.__scripts.OnClick then
				return parent
			end
		end
		return nil
	end

	-- The rows of the open picker menu: the menu frame is reused across tests (Theme.Menu keeps it), so it is read from
	-- Menu.Active() rather than searched under UIParent, which a test reset replaces.
	local function MenuRow(text)
		local menu = Agio.Theme.Menu.Active()
		for _, row in ipairs(menu and menu._rows or {}) do
			if row._label and row._label:GetText() == text then
				return row
			end
		end
		return nil
	end

	local function LoadFresh(path)		local chunk, err = loadfile(path)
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

	-- The preference, written through the configuration store (so its events run).
	local function SetLanguage(value)
		Agio.Config.Set("uiLanguage", value)
	end

	-- Runs fn with the preference saved as `value`, then saves it back as auto.
	local function WithPreference(value, fn)
		SetLanguage(value)
		local ok, err = pcall(fn)
		SetLanguage("auto")
		if not ok then error(err, 0) end
	end

	-- A text on screen: a font string made by the skin's text API under a stand-in parent.
	local function Screen(parent, text)
		local fs = Agio.Theme.Text.Create(parent, "text")
		fs:SetText(text)
		return fs
	end

	-- The mail hidden list of the connected character (Config keeps one per character), created when missing.
	local function MailMapOfCurrent()
		local db = Agio.Config.Store()
		db.mailHiddenItems = db.mailHiddenItems or {}
		local key = Agio.Characters.GetCurrentKey() or "__default__"
		db.mailHiddenItems[key] = db.mailHiddenItems[key] or {}
		return db.mailHiddenItems[key]
	end

	-- The row of a hidden list (Config.GetHidden*) for one item id, or nil.
	local function FindHidden(list, id)
		for i = 1, #list do
			if list[i].itemID == id or list[i].id == id then
				return list[i]
			end
		end
		return nil
	end

	Test("UI language: the default is auto, and auto follows the client locale (esMX -> es, enUS -> en, deDE -> en until de is complete, unknown -> en)", function()
		AssertEq(Agio.ConfigSchema.BY_KEY.uiLanguage.default, "auto", "the schema default is auto")
		WithPreference("auto", function()
			WithLocale("esMX", function() AssertEq(Agio.Strings.Lang(), "es", "esMX reads as es") end)
			WithLocale("enUS", function() AssertEq(Agio.Strings.Lang(), "en", "enUS reads as en") end)
			WithLocale("deDE", function() AssertEq(Agio.Strings.Lang(), "en", "deDE reads as en: de is not complete") end)
			WithLocale("xxXX", function() AssertEq(Agio.Strings.Lang(), "en", "unknown locale reads as en") end)
		end)
	end)

	Test("UI language: an override wins over the client, both ways (es on enUS, en on esMX)", function()
		WithLocale("enUS", function()
			WithPreference("es", function()
				AssertEq(Agio.Strings.Lang(), "es", "es on an enUS client")
				AssertEq(Agio.Strings.T("cfg", "cfg_save"), "Guardar", "the texts are Spanish")
			end)
		end)
		WithLocale("esMX", function()
			WithPreference("en", function()
				AssertEq(Agio.Strings.Lang(), "en", "en on an esMX client")
				AssertEq(Agio.Strings.T("cfg", "cfg_save"), "Save", "the texts are English")
			end)
		end)
	end)

	Test("UI language: a saved value that is not a supported locale or auto reads as auto", function()
		WithLocale("enUS", function()
			WithPreference("zz", function() AssertEq(Agio.Strings.Lang(), "en", "zz on an enUS client") end)
		end)
		WithLocale("esMX", function()
			WithPreference("xx", function() AssertEq(Agio.Strings.Lang(), "es", "xx on an esMX client") end)
		end)
	end)

	Test("UI language: a real change emits LANGUAGE_CHANGED once, after CONFIG_CHANGED; the same value again emits nothing", function()
		local langs, configChanged, active = {}, 0, true
		Agio.Events.On(Agio.Contracts.EVENTS.LANGUAGE_CHANGED, function(lang)
			if active then langs[#langs + 1] = lang end
		end)
		Agio.Events.On(Agio.Contracts.EVENTS.CONFIG_CHANGED, function(key)
			if active and key == "uiLanguage" then configChanged = configChanged + 1 end
		end)
		local ok, err = pcall(function()
			WithLocale("enUS", function()
				SetLanguage("auto")
				langs, configChanged = {}, 0
				SetLanguage("es")
				AssertEq(#langs, 1, "one LANGUAGE_CHANGED for auto -> es")
				AssertEq(langs[1], "es", "the payload is the new language")
				AssertEq(configChanged, 1, "CONFIG_CHANGED fired for uiLanguage")
				SetLanguage("es")
				AssertEq(#langs, 1, "the same value again does not emit")
				SetLanguage("en")
				AssertEq(#langs, 2, "one more for es -> en")
				AssertEq(langs[2], "en", "the payload is en")
				SetLanguage("auto")
				AssertEq(#langs, 2, "auto on an enUS client is en again: no language change, no emit")
			end)
		end)
		active = false
		SetLanguage("auto")
		if not ok then error(err, 0) end
	end)

	Test("UI language: a text on screen re-resolves on a change (with its arguments); a literal text stays", function()
		Agio.Strings.Register("uilang_test", {
			hello = { es = "Hola", en = "Hello" },
			version = { es = "Versión %s", en = "Version %s" },
		})
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			local parent = Stub.NewFrame("Frame")
			WithLocale("enUS", function()
				WithPreference("es", function()
					local hello = Screen(parent, Agio.Strings.T("uilang_test", "hello"))
					local version = Screen(parent, Agio.Strings.T("uilang_test", "version", "1.2"))
					local literal = Screen(parent, "Agio 0.18.0")
					AssertEq(hello:GetText(), "Hola", "the text starts in Spanish")
					AssertEq(version:GetText(), "Versión 1.2", "the argument is kept")

					SetLanguage("en")
					AssertEq(hello:GetText(), "Hello", "the text re-resolves to English")
					AssertEq(version:GetText(), "Version 1.2", "the re-resolved text keeps its argument")
					AssertEq(literal:GetText(), "Agio 0.18.0", "a literal text is not touched")

					SetLanguage("es")
					AssertEq(hello:GetText(), "Hola", "and back to Spanish")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language: two keys that share a Spanish text are told apart by the call that set each text on screen", function()
		Agio.Strings.Register("uilang_test", {
			yes_a = { es = "Sí", en = "Yes" },
			yes_b = { es = "Sí", en = "Ok" },
		})
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			local parent = Stub.NewFrame("Frame")
			WithLocale("enUS", function()
				WithPreference("es", function()
					local a = Screen(parent, Agio.Strings.T("uilang_test", "yes_a"))
					local b = Screen(parent, Agio.Strings.T("uilang_test", "yes_b"))
					-- A text set again to the text it shows keeps its own key, not the latest call that produced that text.
					local c = Screen(parent, Agio.Strings.T("uilang_test", "yes_a"))
					Agio.Strings.T("uilang_test", "yes_b")
					c:SetText("Sí")
					SetLanguage("en")
					AssertEq(a:GetText(), "Yes", "the first text re-resolves with its own key")
					AssertEq(b:GetText(), "Ok", "the second text re-resolves with its own key")
					AssertEq(c:GetText(), "Yes", "a repeated text keeps the key it was first set with")
					SetLanguage("es")
					AssertEq(a:GetText(), "Sí", "back to Spanish, the first text")
					AssertEq(b:GetText(), "Sí", "back to Spanish, the second text")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language: the Interface page's segmented control writes auto, es and en, and the page re-renders", function()
		Stub.InstallClient()
		Stub.Reset()
		-- The shared menu an earlier test built belongs to that test's fake client.
		Agio.Theme.Menu.ResetForTests()
		local ok, err = pcall(function()
			-- The configuration window is built from its own files, as the other configuration tests do.
			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail",
				"ConfigUI", "ConfigData" }) do
				LoadFresh("Agio/UI/Config/" .. file .. ".lua")
			end
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")

			WithLocale("enUS", function()
				WithPreference("auto", function()
					Agio.UI.OpenConfig("test")
					Agio.UI.ConfigWindow.SelectPage("ui")
					local cfg = Stub.FindFrame("AgioConfigFrame")
					AssertTrue(cfg ~= nil, "the configuration window is built")

					-- The select shows the chosen language: the automatic one while the preference is auto.
					local UI = _G.UIParent
					AssertTrue(Stub.FindText(cfg, "Automatic (game language)") ~= nil, "the select shows the automatic choice")
					AssertTrue(Stub.FindText(cfg, "Text size") ~= nil, "the page is in English on an enUS client")

					-- Opening the select lists the three languages, each in its own name.
					ClickableText(cfg, "Automatic (game language)"):Click()
					AssertTrue(MenuRow("English") ~= nil, "the list offers English")
					AssertTrue(MenuRow("Español") ~= nil, "the list offers Español")
					AssertTrue(MenuRow("Automatic (game language)") ~= nil, "the list offers the automatic choice")

					-- Español writes es, the page is redrawn in Spanish and the select shows Español.
					MenuRow("Español"):Click()
					AssertEq(Agio.Config.Get("uiLanguage"), "es", "the Español choice writes es")
					AssertTrue(Stub.FindText(cfg, "Tamaño del texto") ~= nil, "the page re-rendered in Spanish")
					AssertTrue(Stub.FindText(cfg, "Text size") == nil, "no English text left on the page")
					AssertTrue(Stub.FindText(cfg, "Español") ~= nil, "the select shows the chosen language")

					-- English writes en, and the page is redrawn in English.
					ClickableText(cfg, "Español"):Click()
					MenuRow("English"):Click()
					AssertEq(Agio.Config.Get("uiLanguage"), "en", "the English choice writes en")
					AssertTrue(Stub.FindText(cfg, "Text size") ~= nil, "the page re-rendered in English")
					AssertTrue(Stub.FindText(cfg, "Tamaño del texto") == nil, "no Spanish text left on the page")

					-- Automatic writes auto again, and the select shows the automatic choice.
					ClickableText(cfg, "English"):Click()
					MenuRow("Automatic (game language)"):Click()
					AssertEq(Agio.Config.Get("uiLanguage"), "auto", "the automatic choice writes auto")
					AssertTrue(Stub.FindText(cfg, "Automatic (game language)") ~= nil, "the select shows it again")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language select: every complete translated language is offered in its own name, and the list fits a 768 px screen", function()
		Stub.InstallClient()
		Stub.Reset()
		-- The eight translated languages, each complete with an empty table (its texts show in English): all of them offered.
		local codes = { "de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW" }
		local names = { "Deutsch", "Français", "Italiano", "Português", "Русский", "한국어", "简体中文", "繁體中文" }
		local ok, err = pcall(function()
			-- The same files as above; the list of languages is Agio.UI.ConfigPages.UI.LANGUAGES, read when the page is built.
			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail",
				"ConfigUI", "ConfigData" }) do
				LoadFresh("Agio/UI/Config/" .. file .. ".lua")
			end
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
			AssertEq(#Agio.UI.ConfigPages.UI.LANGUAGES, 3, "with no complete translation the list has auto, es and en")
			for _, code in ipairs(codes) do
				Agio.Strings.DefineLocale(code, true, function() return {} end)
			end
			-- The page reads the choices when it is built: it is built again here, with the complete languages.
			LoadFresh("Agio/UI/Config/ConfigUI.lua")
			AssertEq(#Agio.UI.ConfigPages.UI.LANGUAGES, 11, "auto, es, en and the eight complete languages")
			WithLocale("enUS", function()
				WithPreference("auto", function()
					Agio.UI.OpenConfig("test")
					Agio.UI.ConfigWindow.SelectPage("ui")
					local cfg = Stub.FindFrame("AgioConfigFrame")
					ClickableText(cfg, "Automatic (game language)"):Click()
					for _, name in ipairs(names) do
						AssertTrue(MenuRow(name) ~= nil, "the list offers " .. name)
					end
					AssertTrue(MenuRow("English") ~= nil, "and the built-in languages")
					local menu = Agio.Theme.Menu.Active()
					AssertTrue(menu ~= nil and menu:GetHeight() <= 768, "the list is no taller than a 768 px screen")
					Agio.Theme.Menu.Hide()
				end)
			end)
		end)
		for _, code in ipairs(codes) do
			Agio.Strings.DefineLocale(code, false)
		end
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Agio.Strings.Register("uilang_comp", {
		label = { es = "Etiqueta", en = "Label" },
		long = { es = "Un texto largo de prueba", en = "A long test text" },
	})

	Test("UI language: a composed text (colour, T label, value) renders again on a change, and a plain write unbinds it", function()
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			local parent = Stub.NewFrame("Frame")
			WithLocale("enUS", function()
				WithPreference("es", function()
					local count = 3
					local fs = Agio.Theme.Text.Create(parent, "text")
					local runs = 0
					Agio.Theme.Text.SetComposed(fs, function()
						runs = runs + 1
						return "|cff999999" .. Agio.Strings.T("uilang_comp", "label") .. ":|r " .. tostring(count)
					end)
					AssertEq(fs:GetText(), "|cff999999Etiqueta:|r 3", "composed in Spanish")
					local before = runs
					SetLanguage("en")
					AssertEq(fs:GetText(), "|cff999999Label:|r 3", "the composed text follows the change, the colour and the value stay")
					AssertTrue(runs > before, "the render ran again on the change")
					fs:SetText("a plain text")
					SetLanguage("es")
					AssertEq(fs:GetText(), "a plain text", "a plain write unbinds the composed text: it keeps its text")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language: the Professions texts (namespace prof) follow a change: a plain text, one with arguments, a composed one", function()
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			local parent = Stub.NewFrame("Frame")
			WithLocale("enUS", function()
				WithPreference("es", function()
					local plain = Screen(parent, Agio.Strings.T("prof", "tab_guide"))
					local total = Screen(parent, Agio.Strings.T("prof", "adv_total", "1,20g", "2g", "3g"))
					local sale = Agio.Theme.Text.Create(parent, "text")
					Agio.Theme.Text.SetComposed(sale, function()
						return "|cffDCA77F" .. Agio.Strings.T("prof", "sale_auction") .. "|r"
					end)
					AssertEq(plain:GetText(), "Guías", "the plain text starts in Spanish")
					AssertEq(total:GetText(), "Costo 1,20g · Venta neta 2g · Ganancia 3g", "the total starts in Spanish with its values")
					AssertEq(sale:GetText(), "|cffDCA77FSubasta|r", "the composed sale label starts in Spanish")

					SetLanguage("en")
					AssertEq(plain:GetText(), "Guides", "the plain text re-resolves to English")
					AssertEq(total:GetText(), "Cost 1,20g · Net sale 2g · Profit 3g", "the total re-resolves with its values kept")
					AssertEq(sale:GetText(), "|cffDCA77FAuction|r", "the composed label follows the change, its colour stays")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language: Text.Fit keeps a T text bound (the cut follows the language); a literal text is unbound", function()
		Stub.InstallClient()
		Stub.Reset()
		local ok, err = pcall(function()
			local parent = Stub.NewFrame("Frame")
			WithLocale("enUS", function()
				WithPreference("es", function()
					local fs = Agio.Theme.Text.Create(parent, "text")
					Agio.Theme.Text.Fit(fs, Agio.Strings.T("uilang_comp", "long"), nil)
					AssertEq(fs:GetText(), "Un texto largo de prueba", "fitted in Spanish")
					SetLanguage("en")
					AssertEq(fs:GetText(), "A long test text", "the fitted T text follows the change")
					Agio.Theme.Text.Fit(fs, "Literal", nil)
					SetLanguage("es")
					AssertEq(fs:GetText(), "Literal", "a literal fitted text is unbound")
				end)
			end)
		end)
		Stub.RestoreGlobals()
		Stub.Reset()
		if not ok then error(err, 0) end
	end)

	Test("UI language: Strings.Live resolves a T text in the current language and keeps a literal as it is", function()
		WithLocale("enUS", function()
			WithPreference("es", function()
				local live = Agio.Strings.Live(Agio.Strings.T("uilang_comp", "label"))
				AssertEq(live(), "Etiqueta", "Spanish")
				SetLanguage("en")
				AssertEq(live(), "Label", "English after the change")
				AssertEq(Agio.Strings.Live("42 kg")(), "42 kg", "a literal stays")
			end)
		end)
	end)

	-- Static guard: a SetText whose text is built by a concatenation or a format around a translation call (T, AText, Text, CT,
	-- TipText) loses the language on a change, because the translated part is frozen at the write. Such a text must be a
	-- Agio.Theme.Text.SetComposed render. Multi-line writes are not read by this line guard: review them by hand.
	Test("UI language guard: no SetText builds a text around a translation call outside Agio.Theme.Text.SetComposed", function()
		local pipe = io.popen("git ls-files --cached --others --exclude-standard -- . 2>&1")
		assert(pipe, "the guard needs git")
		local files = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			if path:match("%.lua$") and not path:match("^%.%./") then
				local probe = io.open(path, "rb")
				if probe then
					probe:close()
					files[#files + 1] = path
				end
			end
		end
		pipe:close()
		AssertTrue(#files > 100, "the guard reads the addon (found " .. #files .. " files)")

		local CALLS = { "T", "AText", "Text", "CT", "TipText" }
		local function HasTranslation(line)
			for _, name in ipairs(CALLS) do
				if line:find("%f[%w_]" .. name .. "%(") then return true end
			end
			return false
		end
		local found = {}
		for _, path in ipairs(files) do
			local n = 0
			local fh = assert(io.open(path, "rb"))
			for line in fh:lines() do
				n = n + 1
				if line:find(":SetText(", 1, true) and (line:find("..", 1, true) or line:find("format(", 1, true)
					or line:find("concat(", 1, true)) and HasTranslation(line) and not line:find("SetComposed", 1, true) then
					found[#found + 1] = path .. ":" .. n
				end
			end
			fh:close()
		end
		AssertEq(#found, 0, "composed SetText lines outside SetComposed: " .. table.concat(found, ", "))
	end)

	-- The item labels (Core/ItemKey.lua, Core/Config.lua hidden lists, Core/Contracts.lua, the seller of an own auction) are
	-- texts of the interface: each reads in the client language, and nothing is stored as a display placeholder.
	Test("Item labels: every label has its es and en texts, and an unknown item reads as its label in each language", function()
		for _, key in ipairs({ "item_number", "item_generic" }) do
			local entry = Agio.Strings.Entry("itemkey", key)
			AssertTrue(entry ~= nil and type(entry.es) == "string" and type(entry.en) == "string", key .. " has es and en")
		end
		local seller = Agio.Strings.Entry("auction_adapter", "seller_you")
		AssertTrue(seller ~= nil and seller.es == "Tú" and seller.en == "You", "the own seller has Tú and You")

		local item = _G.C_Item or {}
		_G.C_Item = item
		local prevInfo = item.GetItemInfo
		item.GetItemInfo = function() return nil end
		local ok, err = pcall(function()
			WithPreference("es", function()
				AssertEq(Agio.ItemKey.GetName(910201), "Objeto #910201", "es: an unknown item is Objeto #id")
				AssertEq(Agio.ItemKey.GetName(nil), "Objeto", "es: an item with no id is Objeto")
				AssertEq(Agio.Contracts.MakeItem({}).name, "Objeto", "es: the item contract falls back to Objeto")
			end)
			WithPreference("en", function()
				AssertEq(Agio.ItemKey.GetName(910201), "Item #910201", "en: an unknown item is Item #id")
				AssertEq(Agio.ItemKey.GetName(nil), "Item", "en: an item with no id is Item")
				AssertEq(Agio.Contracts.MakeItem({}).name, "Item", "en: the item contract falls back to Item")
			end)
		end)
		item.GetItemInfo = prevInfo
		if not ok then error(err, 0) end
	end)

	Test("Item labels: a hidden item stores no label, and reads its label in the client language", function()
		local db = Agio.Config.Store()
		local id = 910202
		local ok, err = pcall(function()
			AssertEq(Agio.Config.HideSellItem(id, Agio.ItemKey.NumberLabel(id)), true, "hidden with the label as its name")
			AssertEq(db.ahHiddenSellItems[id].name, nil, "no label is stored in AgioDB")
			AssertEq(Agio.Config.HideMailItem(id, Agio.ItemKey.GenericLabel()), true, "mail: hidden with the generic label")
			AssertEq(MailMapOfCurrent()[id].name, nil, "the mail list stores no label either")
			WithPreference("es", function()
				AssertEq(FindHidden(Agio.Config.GetHiddenSellItems(), id).name, "Objeto #" .. id, "es: the sell list reads Objeto #id")
				AssertEq(FindHidden(Agio.Config.GetHiddenMailItems(), id).name, "Objeto #" .. id, "es: the mail list reads Objeto #id")
			end)
			WithPreference("en", function()
				AssertEq(FindHidden(Agio.Config.GetHiddenSellItems(), id).name, "Item #" .. id, "en: the sell list reads Item #id")
				AssertEq(FindHidden(Agio.Config.GetHiddenMailItems(), id).name, "Item #" .. id, "en: the mail list reads Item #id")
			end)
			-- A real name is kept as it was given, in either language.
			Agio.Config.HideSellItem(id, "Paño de lino")
			AssertEq(db.ahHiddenSellItems[id].name, "Paño de lino", "a real name is stored")
			WithPreference("en", function()
				AssertEq(FindHidden(Agio.Config.GetHiddenSellItems(), id).name, "Paño de lino", "en: the real name is shown")
			end)
		end)
		Agio.Config.UnhideSellItem(id)
		Agio.Config.UnhideMailItem(id)
		if not ok then error(err, 0) end
	end)

	Test("Item labels: an own auction offer is seller Tú in es and You in en", function()
		local Api = Agio.AH.Api
		local saved = {
			IsAvailable = Api.IsAvailable,
			CanRead = Api.CanReadCommodityResults,
			GetNum = Api.GetNumCommoditySearchResults,
			GetInfo = Api.GetCommoditySearchResultInfo,
		}
		Api.IsAvailable = function() return true end
		Api.CanReadCommodityResults = function() return true end
		Api.GetNumCommoditySearchResults = function() return 2 end
		Api.GetCommoditySearchResultInfo = function(_, index)
			return {
				unitPrice = 100 * index, quantity = 5, auctionID = 30 + index,
				numOwnerItems = index == 1 and 1 or 0, containsOwnerItem = index == 1, totalNumberOfOwners = 1,
			}
		end
		local ok, err = pcall(function()
			local key = { itemID = 910204 }
			WithPreference("es", function()
				local offers = Agio.AH.Query.GetSearchOffers(key, true)
				AssertEq(offers[1].seller, "Tú", "es: the own offer is seller Tú")
				AssertEq(offers[2].seller, nil, "es: a market lot has no seller")
			end)
			WithPreference("en", function()
				local offers = Agio.AH.Query.GetSearchOffers(key, true)
				AssertEq(offers[1].seller, "You", "en: the own offer is seller You")
			end)
		end)
		Api.IsAvailable = saved.IsAvailable
		Api.CanReadCommodityResults = saved.CanRead
		Api.GetNumCommoditySearchResults = saved.GetNum
		Api.GetCommoditySearchResultInfo = saved.GetInfo
		if not ok then error(err, 0) end
	end)

	Test("Font offset: setting the value it already has writes nothing and re-applies nothing", function()
		local prev = Agio.Config.Get("uiFontOffset")
		local target = (prev or 0) < 4 and (prev or 0) + 1 or (prev or 0) - 1
		local realSet, realRefresh = Agio.Config.Set, Agio.Theme.Text.Refresh
		Agio.Theme.Text.SetOffset(prev) -- the size on screen is the saved one before the counters start
		local writes, refreshes = 0, 0
		Agio.Config.Set = function(key, value)
			if key == "uiFontOffset" then
				writes = writes + 1
			end
			return realSet(key, value)
		end
		Agio.Theme.Text.Refresh = function(...)
			refreshes = refreshes + 1
			return realRefresh(...)
		end
		local ok, err = pcall(function()
			AssertEq(Agio.Theme.Text.SetOffset(prev), prev, "the same value comes back")
			AssertEq(writes, 0, "an unchanged offset is not written")
			AssertEq(refreshes, 0, "and nothing is re-applied")
			realSet("uiFontOffset", target) -- the configuration saves first; the theme never writes the preference
			AssertEq(Agio.Theme.Text.SetOffset(target), target, "a changed offset is applied")
			AssertEq(writes, 0, "the theme writes nothing")
			AssertTrue(refreshes >= 1, "and re-applied")
		end)
		Agio.Config.Set, Agio.Theme.Text.Refresh = realSet, realRefresh
		realSet("uiFontOffset", prev)
		if not ok then
			error(err, 0)
		end
	end)
end
