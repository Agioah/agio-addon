-- Offline tests for the visible texts of the Sell and Sniper tabs (es and en, through Agio.Strings):
--   * Sell: the competition box shows the centered empty state (sell_pick_item) while no item is selected, and hides
--     it as soon as an item is selected.
--   * Sniper: every visible text of the view is an i18n key. The Spanish texts are exactly the former literals, the
--     English ones are translations, and the view code holds no Spanish literal outside the registry.
-- The real SellView and SniperView code runs against fake widgets. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_sniper_texts.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	-- run.lua does not load the Sniper view; loading it here registers its strings and defines Agio.UI.SniperView.
	assert(loadfile("Agio_AH/UI/SniperView.lua"))()

	local SELL_EMPTY = "sell_pick_item"

	-- The Sniper keys of the view and their Spanish text: exactly the literal they replaced (es), and the English text.
	-- The reused keys are the "ah" entries other views already own: filter_all (Todas), scan_stop (Detener) and
	-- sell_item_fallback (Objeto #%s).
	local SNIPER_TEXTS = {
		{ key = "sniper_empty", es = "Pulsa «Iniciar Sniper» para buscar ofertas por debajo del mercado", en = "Press «Start Sniper» to look for offers below the market" },
		{ key = "sniper_profit_header", es = "GANANCIA", en = "PROFIT" },
		{ key = "sniper_col_item", es = "OBJETO / SUBASTA", en = "ITEM / AUCTION" },
		{ key = "sniper_col_mkt", es = "% MKT", en = "% MKT" },
		{ key = "sniper_col_price", es = "PRECIO", en = "PRICE" },
		{ key = "sniper_pct_label", es = "% Mercado máx.", en = "Max % of market" },
		{ key = "sniper_crowd_label", es = "Oferta máx.", en = "Max offers" },
		{ key = "sniper_crowd_unlimited", es = "Sin límite", en = "No limit" },
		{ key = "sniper_view", es = "Ver", en = "View" },
		{ key = "class_warrior", es = "Guerrero", en = "Warrior" },
		{ key = "class_paladin", es = "Paladín", en = "Paladin" },
		{ key = "class_hunter", es = "Cazador", en = "Hunter" },
		{ key = "class_rogue", es = "Pícaro", en = "Rogue" },
		{ key = "class_priest", es = "Sacerdote", en = "Priest" },
		{ key = "class_shaman", es = "Chamán", en = "Shaman" },
		{ key = "class_mage", es = "Mago", en = "Mage" },
		{ key = "class_warlock", es = "Brujo", en = "Warlock" },
		{ key = "class_druid", es = "Druida", en = "Druid" },
		{ key = "class_deathknight", es = "Caballero de la Muerte", en = "Death Knight" },
		{ key = "sniper_start", es = "Iniciar Sniper", en = "Start Sniper" },
		{ key = "sniper_resume", es = "Reanudar", en = "Resume" },
		{ key = "sniper_clear", es = "Limpiar", en = "Clear" },
		{ key = "sniper_none", es = "Ninguna", en = "None" },
		{ key = "sniper_categories", es = "CATEGORÍAS", en = "CATEGORIES" },
		{ key = "sniper_status_idle", es = "Detenido", en = "Stopped" },
		{ key = "sniper_stopped_by_user", es = "Detenido por el usuario", en = "Stopped by the player" },
		{ key = "sniper_pause_group", es = "Pausado (grupo expandido)", en = "Paused (group expanded)" },
		{ key = "sniper_stale_tag", es = "[stale]", en = "[stale]" },
		{ key = "sniper_toast_over_threshold", es = "El precio ya no está bajo el umbral del Sniper.", en = "The price is no longer under the Sniper threshold." },
		{ key = "sniper_toast_below_profit", es = "La subasta ya no deja ganancia.", en = "The lot no longer leaves a profit." },
		{ key = "sniper_toast_no_market", es = "Sin precio de mercado no se puede validar la ganga.", en = "Without a market price the deal cannot be validated." },
		{ key = "sniper_toast_invalid_lot", es = "Este lote ya no es válido; espera al siguiente escaneo.", en = "This lot is no longer valid; wait for the next scan." },
		{ key = "sniper_toast_ah_closed", es = "Abre la Casa de Subastas para usar el Sniper.", en = "Open the Auction House to use the Sniper." },
		{ key = "sniper_toast_unavailable", es = "El Sniper no está disponible en este cliente.", en = "The Sniper is not available on this client." },
	}

	-- Spanish literals the view code must no longer contain (outside the registry block).
	local FORBIDDEN_LITERALS = {
		"Pulsa", "Iniciar Sniper", "Detener", "Reanudar", "Limpiar", "Ninguna", "Todas", "CATEGORÍAS", "Detenido",
		"Pausado", "OBJETO / SUBASTA", "% MKT\"", "PRECIO\"", "Ganancia mín", "Mercado máx", "Objeto #", "GANANCIA",
		"Abre la", "El Sniper", "Sin precio", "ganga", "lote ya", "[stale]",
	}

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "SetWidth" then return function(self, w) self._w = w end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
		}
	end

	-- Records every label and button the code under test creates through Theme, so a test can find its own texts.
	-- Labels: the text is set after creation, so it is read from the widget. Buttons: the text is the creation argument.
	local function WithThemeSpy(fn)
		local Theme = Agio.Theme
		local realCreateText, realCreateButton = Theme.CreateText, Theme.Button.Create
		local labels, buttons = {}, {}
		Theme.CreateText = function(parent, role, size, layer)
			local w = realCreateText(parent, role, size, layer)
			labels[#labels + 1] = { widget = w, role = role, size = size }
			return w
		end
		Theme.Button.Create = function(parent, opts, ...)
			local text = type(opts) == "table" and opts.text or opts
			buttons[#buttons + 1] = { text = text, widget = nil }
			local b = realCreateButton(parent, opts, ...)
			buttons[#buttons].widget = b
			return b
		end
		local ok, err = pcall(fn, labels, buttons)
		Theme.CreateText, Theme.Button.Create = realCreateText, realCreateButton
		AssertTrue(ok, tostring(err))
	end

	-- The labels of a given role and size that show the given text.
	local function LabelsWith(labels, role, size, text)
		local out = {}
		for i = 1, #labels do
			local l = labels[i]
			if l.role == role and l.size == size and l.widget:GetText() == text then
				out[#out + 1] = l.widget
			end
		end
		return out
	end

	local function ButtonsWith(buttons, text)
		local out = {}
		for i = 1, #buttons do
			if buttons[i].text == text then
				out[#out + 1] = buttons[i]
			end
		end
		return out
	end

	local function WithLocale(locale, fn)
		local realLocale = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = realLocale
		AssertTrue(ok, tostring(err))
	end

	-- Runs fn(env) with the fake Auction House, the bags and the clock. Everything is restored afterwards.
	local function WithSell(fn)
		local saved = {
			ahApi = _G.C_AuctionHouse, getTime = _G.GetTime, createFrame = _G.CreateFrame, log = Agio.Log,
			register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify, scan = Agio.AH.Post.ScanSellableBags,
			offers = Agio.AH.Query.GetSearchOffers, answer = Agio.AH.Query.RecordSearchAnswer,
			vendor = Agio.PriceEngine.VendorVsAuction,
		}
		local env = { bags = {}, handlers = {}, logs = {}, toasts = {}, wire = {}, ready = true, clock = 100 }
		_G.C_AuctionHouse = {
			SendSearchQuery = function(key)
				env.wire[#env.wire + 1] = key
				return true
			end,
			IsThrottledMessageSystemReady = function() return env.ready end,
			PostItem = function() return false end, -- accepted: no confirmation needed
		}
		_G.GetTime = function() return env.clock end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		Agio.Kit.Notify = function(message, kind)
			env.toasts[#env.toasts + 1] = { message = message, kind = kind }
		end
		Agio.AH.Post.ScanSellableBags = function() return env.bags end
		Agio.AH.Query.GetSearchOffers = function() return {}, false end
		Agio.AH.Query.RecordSearchAnswer = function() end
		Agio.PriceEngine.VendorVsAuction = function() return nil end
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Agio.AH.Buy.ClearListStale("test_reset")

		local ok, err = pcall(fn, env)

		Agio.AH.Buy.ClearListStale("test_reset")
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		_G.C_AuctionHouse, _G.GetTime, _G.CreateFrame = saved.ahApi, saved.getTime, saved.createFrame
		Agio.Log, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.log, saved.register, saved.notify
		Agio.AH.Post.ScanSellableBags, Agio.AH.Query.GetSearchOffers = saved.scan, saved.offers
		Agio.AH.Query.RecordSearchAnswer, Agio.PriceEngine.VendorVsAuction = saved.answer, saved.vendor
		AssertTrue(ok, tostring(err))
	end

	Test("Sell competition: with no item selected the box shows the centered empty state, in the client language", function()
		WithLocale("esES", function()
			WithSell(function(env)
				env.bags = {}
				local root = nil
				WithThemeSpy(function(labels)
					_G.CreateFrame = function(kind) return NewWidget(kind) end
					root = Agio.UI.SellView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
					root:SetShown(true)
					root:Refresh()
					AssertEq(root:GetSelectedItem(), nil, "no bag item is selected")
					local found = LabelsWith(labels, "dim", 12, Agio.Strings.T("ah", SELL_EMPTY))
					AssertEq(#found, 1, "one competition empty state carries the sell_pick_item text")
					AssertEq(found[1]:IsShown(), true, "the empty state is shown while nothing is selected")
					AssertEq(Agio.Strings.T("ah", SELL_EMPTY), "Selecciona un objeto de tus bolsas", "es text")
				end)
			end)
		end)
	end)

	Test("Sell competition: the empty state is hidden as soon as an item is selected", function()
		WithLocale("enUS", function()
			WithSell(function(env)
				env.bags = { Ore(201, 37), Ore(202, 12) }
				local root = nil
				WithThemeSpy(function(labels)
					_G.CreateFrame = function(kind) return NewWidget(kind) end
					root = Agio.UI.SellView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
					root:SetShown(true)
					root:Refresh()
					AssertTrue(root:GetSelectedItem() ~= nil, "the first bag item is selected on show")
					local found = LabelsWith(labels, "dim", 12, Agio.Strings.T("ah", SELL_EMPTY))
					AssertEq(#found, 1, "the competition empty state exists in the English client too")
					AssertEq(found[1]:IsShown(), false, "a selected item hides the empty state")
					AssertEq(Agio.Strings.T("ah", SELL_EMPTY), "Select an item from your bags", "en text")
				end)
			end)
		end)
	end)

	Test("Sniper texts: every key has its exact former Spanish text and an English translation", function()
		WithLocale("esES", function()
			for i = 1, #SNIPER_TEXTS do
				local t = SNIPER_TEXTS[i]
				AssertEq(Agio.Strings.T("ah", t.key), t.es, "es text of " .. t.key)
			end
		end)
		WithLocale("enUS", function()
			for i = 1, #SNIPER_TEXTS do
				local t = SNIPER_TEXTS[i]
				AssertEq(Agio.Strings.T("ah", t.key), t.en, "en text of " .. t.key)
			end
		end)
	end)

	Test("Sniper texts: the reused ah keys keep the Spanish text of the literals they replaced", function()
		WithLocale("esES", function()
			AssertEq(Agio.Strings.T("ah", "filter_all"), "Todas", "the Todas filter")
			AssertEq(Agio.Strings.T("ah", "scan_stop"), "Detener", "the Detener button")
			AssertEq(string.format(Agio.Strings.T("ah", "sell_item_fallback"), "42"), "Objeto #42", "the Objeto # name")
		end)
	end)

	Test("Sniper view: the Spanish labels, headers and buttons are the former literals", function()
		WithLocale("esES", function()
			WithThemeSpy(function(labels, buttons)
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local ok, view = pcall(Agio.UI.SniperView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
				AssertTrue(ok, "the Sniper view builds on the fake client: " .. tostring(view))
				AssertEq(#LabelsWith(labels, "text", 12, "% Mercado máx."), 1, "the max % label")
				AssertEq(#LabelsWith(labels, "text", 12, "Ganancia mín."), 0, "there is no min profit control (#251)")
				AssertEq(#LabelsWith(labels, "text", 12, "Oferta máx."), 1, "the crowd filter label")
				AssertEq(#LabelsWith(labels, "section", 10, "CATEGORÍAS"), 1, "the categories header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "OBJETO / SUBASTA"), 1, "the item column header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "% MKT"), 1, "the % MKT column header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "PRECIO"), 1, "the price column header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "GANANCIA"), 1, "the profit column header")
				AssertEq(#ButtonsWith(buttons, "Iniciar Sniper"), 1, "the start button")
				AssertEq(#ButtonsWith(buttons, "Limpiar"), 1, "the clear button")
				AssertEq(#ButtonsWith(buttons, "Ninguna"), 1, "the none button of the categories")
				AssertEq(#ButtonsWith(buttons, "Todas"), 1, "the all button of the categories")
			end)
		end)
	end)

	Test("Sniper view: the aside sums the deals and shows the best one, or its empty state", function()
		local Engine = Agio.MODULES.SniperEngine
		local savedGroups, savedProgress, savedCreate = Engine.GetGroups, Engine.GetProgress, _G.CreateFrame
		local groups = {}
		Engine.GetGroups = function() return groups end
		Engine.GetProgress = function() return 12, 58 end
		local ok, err = pcall(function()
			WithLocale("esES", function()
				WithThemeSpy(function(labels)
					_G.CreateFrame = function(kind) return NewWidget(kind) end
					local view = Agio.UI.SniperView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
					view:SetShown(true)
					view:Refresh()
					local empty = LabelsWith(labels, "body", "muted", Agio.Strings.T("ah", "sniper_best_empty"))
					AssertEq(#empty, 1, "the empty state exists")
					AssertEq(empty[1]:IsShown(), true, "no deals: the empty state shows")
					AssertEq(#LabelsWith(labels, "body", "text", "12 de 58"), 1, "the lots checked of the queue")

					local function Lot(unit, buyout, pct, profit)
						return { unitPrice = unit, buyout = buyout, pctMarket = pct, estProfit = profit, count = 1 }
					end
					groups = {
						{ key = "i:1", itemID = 1, name = "Sansam dorado", quality = 1, bestPctMarket = 47, bestUnitPrice = 100,
							bestProfit = 900, auctions = { Lot(100, 700, 47, 600), Lot(110, 1100, 52, 900) } },
						{ key = "i:2", itemID = 2, name = "Loto negro", quality = 2, bestPctMarket = 70, bestUnitPrice = 300,
							bestProfit = 100, auctions = { Lot(300, 300, 70, 100) } },
					}
					view:Refresh()
					AssertEq(empty[1]:IsShown(), false, "deals: the empty state hides")
					AssertEq(#LabelsWith(labels, "body", "text", "3"), 1, "the lots found")
					AssertEq(#LabelsWith(labels, "body", "text", "2"), 1, "the items found")
					AssertEq(#LabelsWith(labels, "body", "text", "Sansam dorado"), 1, "the best deal is the lowest % of the market")
					AssertEq(#LabelsWith(labels, "body", "text", Agio.Money.FormatCompact(700)), 1, "the price of the whole lot")
				end)
			end)
		end)
		Engine.GetGroups, Engine.GetProgress, _G.CreateFrame = savedGroups, savedProgress, savedCreate
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper view: the English client gets the translations of the same labels and buttons", function()
		WithLocale("enUS", function()
			WithThemeSpy(function(labels, buttons)
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local ok, view = pcall(Agio.UI.SniperView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
				AssertTrue(ok, "the Sniper view builds on the fake client: " .. tostring(view))
				AssertEq(#LabelsWith(labels, "text", 12, "Max % of market"), 1, "the max % label")
				AssertEq(#LabelsWith(labels, "text", 12, "Min profit"), 0, "there is no min profit control (#251)")
				AssertEq(#LabelsWith(labels, "text", 12, "Max offers"), 1, "the crowd filter label")
				AssertEq(#LabelsWith(labels, "section", 10, "CATEGORIES"), 1, "the categories header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "ITEM / AUCTION"), 1, "the item column header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "PRICE"), 1, "the price column header")
				AssertEq(#LabelsWith(labels, "colhead", 10, "PROFIT"), 1, "the profit column header")
				AssertEq(#ButtonsWith(buttons, "Start Sniper"), 1, "the start button, in step with the empty text")
				AssertEq(#ButtonsWith(buttons, "Clear"), 1, "the clear button")
				AssertEq(#ButtonsWith(buttons, "None"), 1, "the none button of the categories")
				AssertEq(#ButtonsWith(buttons, "All"), 1, "the all button of the categories")
			end)
		end)
	end)

	Test("Sniper view code: no Spanish literal is left outside the i18n registry", function()
		-- Read before Sandbox.Seal(), like the other source guards: the view file as shipped.
		local fh = assert(io.open("Agio_AH/UI/SniperView.lua", "r"), "cannot open SniperView.lua")
		local src = fh:read("*a")
		fh:close()
		-- The registry block is the only place the Spanish texts may appear.
		local regStart = src:find('Agio.Strings.Register("ah", {', 1, true)
		local regEnd = src:find("local SniperView = {}", 1, true)
		AssertTrue(regStart ~= nil and regEnd ~= nil and regStart < regEnd, "the registry block is found")
		local code = src:sub(1, regStart - 1) .. src:sub(regEnd)
		for i = 1, #FORBIDDEN_LITERALS do
			AssertEq(code:find(FORBIDDEN_LITERALS[i], 1, true), nil, "no literal outside the registry: " .. FORBIDDEN_LITERALS[i])
		end
	end)

	-- The Sniper engine registers its own status keys (ah_sniper). The idle text is the view's ah.sniper_status_idle,
	-- resolved when the status is read, because the view loads after the engine.
	local ENGINE_TEXTS = {
		{ key = "status_ah_closed", es = "Abre la Casa de Subastas", en = "Open the Auction House" },
		{ key = "status_waiting_turn", es = "Esperando turno de la subasta...", en = "Waiting for the auction house..." },
		{ key = "status_resuming", es = "Reanudando Sniper...", en = "Resuming Sniper..." },
		{ key = "status_new_scan", es = "Nuevo escaneo...", en = "New scan..." },
		{ key = "status_scanning_category", es = "Escaneando %s...", en = "Scanning %s..." },
		{ key = "status_reviewing_item", es = "Revisando %s (%d/%d)...", en = "Checking %s (%d/%d)..." },
	}

	-- Spanish status literals the engine and the Auction House frame must no longer contain outside the registry.
	local ENGINE_FORBIDDEN_LITERALS = { "Detenido", "Abre la Casa de Subastas", "Escaneando", "Revisando" }

	Test("Sniper status texts: the engine keys carry their exact Spanish text and an English translation", function()
		WithLocale("esES", function()
			for i = 1, #ENGINE_TEXTS do
				local t = ENGINE_TEXTS[i]
				AssertEq(Agio.Strings.T("ah_sniper", t.key), t.es, "es text of " .. t.key)
			end
		end)
		WithLocale("enUS", function()
			for i = 1, #ENGINE_TEXTS do
				local t = ENGINE_TEXTS[i]
				AssertEq(Agio.Strings.T("ah_sniper", t.key), t.en, "en text of " .. t.key)
			end
		end)
	end)

	Test("Sniper status: the idle text is the view's Stopped text, in the client language", function()
		WithSell(function()
			local Engine = Agio.MODULES.SniperEngine
			Engine.ResetForTests()
			WithLocale("esES", function()
				AssertEq(select(2, Engine.GetState()), "Detenido", "es idle status")
			end)
			WithLocale("enUS", function()
				AssertEq(select(2, Engine.GetState()), "Stopped", "en idle status")
			end)
			Engine.ResetForTests()
		end)
	end)

	Test("Sniper status: stopping without a reason shows the idle text; a reason is shown as given", function()
		WithSell(function()
			local Engine = Agio.MODULES.SniperEngine
			WithLocale("esES", function()
				Engine.Stop()
				AssertEq(select(2, Engine.GetState()), "Detenido", "es idle text when stopped by the player")
				Engine.Stop("test reason")
				AssertEq(select(2, Engine.GetState()), "test reason", "a given reason is shown as given")
			end)
			WithLocale("enUS", function()
				Engine.Stop()
				AssertEq(select(2, Engine.GetState()), "Stopped", "en idle text when stopped by the player")
				Engine.Stop("test reason")
				AssertEq(select(2, Engine.GetState()), "test reason", "a given reason is shown as given")
			end)
			Engine.ResetForTests()
		end)
	end)

	Test("Sniper status: starting with the Auction House closed says so, in the client language", function()
		WithSell(function()
			local Engine = Agio.MODULES.SniperEngine
			Gate.SetStateForTests(false, false)
			WithLocale("esES", function()
				AssertEq(Engine.Start(), false, "the Sniper does not start with the Auction House closed")
				AssertEq(select(2, Engine.GetState()), "Abre la Casa de Subastas", "es text")
			end)
			WithLocale("enUS", function()
				AssertEq(Engine.Start(), false, "the Sniper does not start with the Auction House closed")
				AssertEq(select(2, Engine.GetState()), "Open the Auction House", "en text")
			end)
			Engine.ResetForTests()
		end)
	end)

	Test("Sniper engine and AH frame code: no Spanish status literal is left outside the i18n registry", function()
		local function ReadSource(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local src = fh:read("*a")
			fh:close()
			return src
		end
		local engine = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		-- The engine's registry block is the only place its Spanish texts may appear.
		local regStart = engine:find('Agio.Strings.Register("ah_sniper", {', 1, true)
		local regEnd = engine:find("local WATCHDOG_SEC", 1, true)
		AssertTrue(regStart ~= nil and regEnd ~= nil and regStart < regEnd, "the engine registry block is found")
		local engineCode = engine:sub(1, regStart - 1) .. engine:sub(regEnd)
		for i = 1, #ENGINE_FORBIDDEN_LITERALS do
			AssertEq(engineCode:find(ENGINE_FORBIDDEN_LITERALS[i], 1, true), nil,
				"no literal outside the registry in SniperEngine: " .. ENGINE_FORBIDDEN_LITERALS[i])
		end
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		for i = 1, #ENGINE_FORBIDDEN_LITERALS do
			AssertEq(frame:find(ENGINE_FORBIDDEN_LITERALS[i], 1, true), nil,
				"no literal left in AHFrame: " .. ENGINE_FORBIDDEN_LITERALS[i])
		end
	end)

	Test("Sniper row: no seller is shown, neither a player nor the market", function()
		local fh = assert(io.open("Agio_AH/UI/SniperView.lua", "r"), "cannot open SniperView.lua")
		local src = fh:read("*a")
		fh:close()
		AssertEq(src:find("SellerLabel", 1, true), nil, "the Sniper view has no seller label")
		AssertEq(src:find("sniper_seller_market", 1, true), nil, "the market seller text is gone")
		AssertEq(Agio.UI.SniperView.SellerLabel, nil, "no seller function is exported")
	end)

	Test("Sniper view: BiS Leveling expands into localized class rows", function()
		-- Agio Sync is present for this test: the BiS category exists only then (run.lua clears the status before each test).
		_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
		local prevPE, prevCats = Agio.PriceEngine, Agio.AH.Query.GetCategories
		local prevDB, prevTWDB, prevCreate = Agio.db, _G.AgioDB, _G.CreateFrame
		Agio.PriceEngine = {
			GetReference = function() return 100 end,
			GetBisLevelingItemIds = function() return { 101, 102 } end,
			GetBisLevelingClasses = function()
				return {
					{ token = "WARRIOR", id = 1, itemIds = { 101 }, itemCount = 1 },
					{ token = "PALADIN", id = 2, itemIds = { 102 }, itemCount = 1 },
				}
			end,
			GetBisLevelingItemIdsForClasses = function() return { 101, 102 } end,
		}
		Agio.AH.Query.GetCategories = function()
			return {
				{
					id = "1", name = "Armas", filters = {}, subCategories = {
						{ id = "1:1", name = "Espadas", filters = {} },
						{ id = "1:2", name = "Hachas", filters = {} },
					},
				},
			}
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.Config.Set("sniperCategories", { bis_leveling = true })
		local ok, err = pcall(function()
			WithLocale("esES", function()
				WithThemeSpy(function(labels)
					_G.CreateFrame = function(kind) return NewWidget(kind) end
					local built, view = pcall(Agio.UI.SniperView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
					AssertTrue(built, "the Sniper view builds with BiS classes: " .. tostring(view))
					view:Refresh()
					AssertEq(#LabelsWith(labels, "text", 12, "BiS Leveling"), 1, "the parent row")
					AssertEq(#LabelsWith(labels, "text", 12, "Guerrero"), 0, "the classes stay collapsed")
					view:SetBisExpandedForTests(true)
					AssertEq(#LabelsWith(labels, "text", 12, "Guerrero"), 1, "the warrior child row")
					AssertEq(#LabelsWith(labels, "text", 12, "Paladín"), 1, "the paladin child row")
					view:SetCategoryExpandedForTests("1", true)
					AssertEq(#LabelsWith(labels, "text", 12, "Espadas"), 1, "the real subcategory row")
					AssertEq(#LabelsWith(labels, "text", 12, "Hachas"), 1, "the second real subcategory row")
					view:SetBisExpandedForTests(false)
					view:SetBisExpandedForTests(true)
					AssertEq(#LabelsWith(labels, "text", 12, "Guerrero"), 1, "expanding again reuses the same row, no duplicate")
					view:SetCategoryExpandedForTests("1", false)
					view:SetCategoryExpandedForTests("1", true)
					AssertEq(#LabelsWith(labels, "text", 12, "Espadas"), 1, "the real subcategory rows are reused")
				end)
			end)
		end)
		Agio.PriceEngine, Agio.AH.Query.GetCategories = prevPE, prevCats
		Agio.db, _G.AgioDB, _G.CreateFrame = prevDB, prevTWDB, prevCreate
		if not ok then
			error(err, 0)
		end
	end)

	-- Runs `fn(made)` with the theme's label constructor recorded: every label keeps its parent and its role.
	local function WithLabelRecord(fn)
		local realCreateText = Agio.Theme.CreateText
		local made = {}
		Agio.Theme.CreateText = function(parent, role, size, layer)
			local w = realCreateText(parent, role, size, layer)
			w.SetWidth = function(self, width) self._w = width end
			made[#made + 1] = { parent = parent, widget = w, role = role }
			return w
		end
		local ok, err = pcall(fn, made)
		Agio.Theme.CreateText = realCreateText
		AssertTrue(ok, tostring(err))
	end

	-- Builds the Sniper view with the fake client, and shows it: its frames are kept, so a resize can be fired on them.
	local function BuildSniperWithoutSync()
		local frames = {}
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			frames[#frames + 1] = w
			return w
		end
		local built, view = pcall(Agio.UI.SniperView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
		AssertTrue(built, "the Sniper view builds: " .. tostring(view))
		view:Refresh()
		-- The client lays the result columns out when the list is resized (an empty list draws no row, so no layout otherwise).
		for i = 1, #frames do
			local onSize = frames[i]._scripts.OnSizeChanged
			if onSize then
				onSize(frames[i])
			end
		end
		return view
	end

	Test("Sniper chip: BiS Leveling without its list shows its SYNC badge beside the chip, the chip label stays plain", function()
		local prevCats = Agio.AH.Query.GetCategories
		local prevDB, prevTWDB, prevCreate = Agio.db, _G.AgioDB, _G.CreateFrame
		Agio.AH.Query.GetCategories = function()
			return { { id = "1", name = "Armas", filters = {}, subCategories = { { id = "1:1", name = "Espadas", filters = {} } } } }
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		local ok, err = pcall(function()
			WithLocale("esES", function()
				WithLabelRecord(function(made)
					BuildSniperWithoutSync()
					local plain, shownBadges, badgeInChip = 0, 0, 0
					for i = 1, #made do
						local m = made[i]
						if m.role == "text" and m.widget:GetText() == "BiS Leveling" then
							plain = plain + 1
						end
						if m.role == "badge" and m.widget:GetText() == "SYNC" and m.parent._shown then
							shownBadges = shownBadges + 1
						end
						if m.widget:GetText() == "BiS Leveling [SYNC]" then
							badgeInChip = badgeInChip + 1
						end
					end
					AssertEq(plain, 1, "the chip reads BiS Leveling")
					AssertEq(badgeInChip, 0, "the SYNC text is not part of the chip label")
					AssertEq(shownBadges, 1, "exactly one SYNC badge is shown, beside the BiS chip")
				end)
			end)
		end)
		Agio.AH.Query.GetCategories = prevCats
		Agio.db, _G.AgioDB, _G.CreateFrame = prevDB, prevTWDB, prevCreate
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper chip: a text size change measures the SYNC badge again, beside its chip", function()
		local prevCats = Agio.AH.Query.GetCategories
		local prevDB, prevTWDB, prevCreate = Agio.db, _G.AgioDB, _G.CreateFrame
		local realMeasure = Agio.Theme.MeasureText
		local measured = 30
		Agio.Theme.MeasureText = function(fs, fallback)
			if fs and fs._text == "SYNC" then
				return measured
			end
			return realMeasure(fs, fallback)
		end
		Agio.AH.Query.GetCategories = function()
			return { { id = "1", name = "Armas", filters = {}, subCategories = { { id = "1:1", name = "Espadas", filters = {} } } } }
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		local ok, err = pcall(function()
			WithLocale("esES", function()
				WithLabelRecord(function(made)
					BuildSniperWithoutSync()
					local badge = nil
					for i = 1, #made do
						local m = made[i]
						if m.role == "badge" and m.widget:GetText() == "SYNC" and m.parent._shown then
							badge = m.parent
						end
					end
					AssertTrue(badge ~= nil, "the SYNC badge of BiS Leveling is shown")
					AssertEq(badge._w, 30 + 14, "the badge is its text with 7 px on each side")

					measured = 44
					Agio.Theme.Text.RunLayouts()
					AssertEq(badge._w, 44 + 14, "after a text size change the badge is measured again")
				end)
			end)
		end)
		Agio.Theme.MeasureText = realMeasure
		Agio.AH.Query.GetCategories = prevCats
		Agio.db, _G.AgioDB, _G.CreateFrame = prevDB, prevTWDB, prevCreate
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper results: the % MKT header keeps the prototype width and grows with its label", function()
		local prevCats = Agio.AH.Query.GetCategories
		local prevDB, prevTWDB, prevCreate = Agio.db, _G.AgioDB, _G.CreateFrame
		local realMeasure = Agio.Theme.MeasureText
		Agio.AH.Query.GetCategories = function() return {} end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		-- The width of the "% MKT" header cell (its label width) when the label measures `measured` (nil: no measure).
		local function HeaderWidth(measured)
			Agio.Theme.MeasureText = function(fs, fallback)
				if fs and fs._text == "% MKT" and measured then
					return measured
				end
				return realMeasure(fs, fallback)
			end
			local width = nil
			WithLabelRecord(function(made)
				BuildSniperWithoutSync()
				for i = 1, #made do
					local m = made[i]
					if m.role == "colhead" and m.widget:GetText() == "% MKT" then
						width = m.widget._w
					end
				end
			end)
			Agio.Theme.MeasureText = realMeasure
			return width
		end
		local ok, err = pcall(function()
			WithLocale("esES", function()
				-- The prototype: 56 px of column, 8 px of padding at each side, so 48 px for the label.
				AssertEq(HeaderWidth(nil), 48, "the label has the prototype column")
				-- A larger label (a larger text size) widens the column, so the label is never cut.
				AssertTrue(HeaderWidth(60) >= 60, "a 60 px label is not cut")
			end)
		end)
		Agio.AH.Query.GetCategories = prevCats
		Agio.db, _G.AgioDB, _G.CreateFrame = prevDB, prevTWDB, prevCreate
		if not ok then
			error(err, 0)
		end
	end)
end
