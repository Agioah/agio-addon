-- First-run welcome texts (es neutral, en), registered in the core string registry under the `welcome` namespace.
-- Read with Agio.Strings.T("welcome", key, ...). The texts are the prototype's (design/prototype/windows/welcome.js). The
-- module card names come from the module's own key (mod_<key>_*). The look picker's names (variations, accents, navigations)
-- are in UI/Theme/LookPicker.lua (namespace `theme`); the retention and tooltip-line names are the configuration's own texts
-- (cfg_ret_*, cfg_tt_*, UI/Config/ConfigStrings.lua) and are not repeated here.
local Agio = _G.Agio or {}
_G.Agio = Agio

Agio.Strings.Register("welcome", {
	window_title = { es = "Bienvenida a Agio", en = "Welcome to Agio" },
	-- Footer
	btn_skip = { es = "Omitir", en = "Skip" },
	btn_skip_tip = {
		es = "Deja todo como está. La bienvenida se abre otra vez desde la configuración.",
		en = "Keeps everything as it is. The welcome opens again from the settings.",
	},
	btn_back = { es = "Atrás", en = "Back" },
	btn_next = { es = "Siguiente", en = "Next" },
	btn_start = { es = "Empezar", en = "Start" },
	btn_reload_start = { es = "Recargar y empezar", en = "Reload and start" },
	btn_play = { es = "Empezar a jugar", en = "Start playing" },
	step_counter = { es = "Paso %d de %d", en = "Step %d of %d" },
	-- Toasts: the finish, and the Omitir button (the X closes without one).
	toast_done = { es = "¡Listo! Agio está configurado.", en = "All set! Agio is configured." },
	toast_skipped = { es = "Bienvenida omitida. Todo sigue como estaba.", en = "Welcome skipped. Everything stays as it was." },
	reload_combat = { es = "No se puede recargar la interfaz en combate.", en = "The interface cannot be reloaded in combat." },
	reload_unavailable = { es = "ReloadUI no disponible en este entorno.", en = "ReloadUI is not available in this environment." },

	-- Step 1: welcome
	s1_kicker = { es = "HOLA, %s", en = "HELLO, %s" },
	s1_title = { es = "Te damos la bienvenida a Agio", en = "Welcome to Agio" },
	s1_sub = {
		es = "Agio te dice cuánto vale cada objeto y te ayuda a comprar y vender. Configurarlo toma un minuto.",
		en = "Agio tells you what every item is worth and helps you buy and sell. Setting it up takes a minute.",
	},
	s1_card1_title = { es = "Precios en todas partes", en = "Prices everywhere" },
	s1_card1_text = { es = "Pasa el ratón sobre cualquier objeto y lo ves.", en = "Hover any item and you see it." },
	s1_card2_title = { es = "Una subasta más sencilla", en = "A simpler auction house" },
	s1_card2_text = { es = "Compra y vende con menos clics.", en = "Buy and sell with fewer clicks." },
	s1_card3_title = { es = "Correo y profesiones", en = "Mail and professions" },
	s1_card3_text = { es = "Envía cartas y calcula qué fabricar.", en = "Send mail and work out what to craft." },
	s1_note = {
		es = "Todo lo que elijas aquí lo puedes cambiar después en la configuración.",
		en = "Everything you choose here can be changed later in the settings.",
	},

	-- Step 2: modules. Each card says what the module does; without Agio Sync the Deals card says so.
	s2_kicker = { es = "QUÉ QUIERES USAR", en = "WHAT YOU WANT TO USE" },
	s2_title = { es = "Elige las partes de Agio que te sirven", en = "Pick the parts of Agio you need" },
	s2_note = {
		es = "Puedes volver a encenderlo cuando quieras, desde aquí o desde la configuración.",
		en = "You can turn it back on any time, from here or from the settings.",
	},
	mod_ah_name = { es = "Casa de subastas", en = "Auction house" },
	mod_ah_desc = { es = "Compra y vende con precios a la vista.", en = "Buy and sell with prices at a glance." },
	mod_mail_name = { es = "Buzón", en = "Mailbox" },
	mod_mail_desc = { es = "Envía y recibe correo con menos clics.", en = "Send and receive mail with fewer clicks." },
	mod_tooltips_name = { es = "Precios en el tooltip", en = "Tooltip prices" },
	mod_tooltips_desc = {
		es = "Precio de mercado y de hoy al pasar el ratón.",
		en = "Market and today's price when you hover an item.",
	},
	mod_prof_name = { es = "Profesiones", en = "Professions" },
	mod_prof_desc = { es = "Qué te conviene fabricar y cuánto ganas.", en = "What is worth crafting and how much you earn." },
	mod_farm_name = { es = "Farm", en = "Farm" },
	mod_farm_desc = { es = "Cuánto ganas mientras recoges botín.", en = "How much you earn while you collect loot." },
	mod_accounting_name = { es = "Contabilidad", en = "Accounting" },
	mod_accounting_desc = { es = "Lo que ganas y gastas, día por día.", en = "What you earn and spend, day by day." },
	mod_history_name = { es = "Historial", en = "History" },
	mod_history_desc = { es = "Precios de días anteriores con Agio Sync.", en = "Prices from past days with Agio Sync." },
	mod_deals_name = { es = "Deals", en = "Deals" },
	mod_deals_desc = {
		es = "Objetos que compras barato y vendes caro. Usa los precios de Agio Sync si los tienes.",
		en = "Items you buy cheap and sell dear. Uses Agio Sync prices when you have them.",
	},

	-- Step 3: look (the picker's own texts are in UI/Theme/LookPicker.lua)
	s3_kicker = { es = "TU ASPECTO", en = "YOUR LOOK" },
	s3_title = { es = "¿Cómo quieres que se vea?", en = "How do you want it to look?" },
	s3_transp = { es = "Transparencia", en = "Transparency" },

	-- Step 4: price history (the presets of Core/PriceDownload.lua). The memory is the total estimate, in MB.
	sp_kicker = { es = "PRECIOS", en = "PRICES" },
	sp_title = { es = "¿Cuánto historial de precios quieres?", en = "How much price history do you want?" },
	sp_light_name = { es = "Ligero", en = "Light" },
	sp_light_desc = { es = "7 días de historial de tus objetos.", en = "7 days of history for your items." },
	sp_recommended_name = { es = "Recomendado", en = "Recommended" },
	sp_recommended_desc = { es = "30 días de historial de tus objetos.", en = "30 days of history for your items." },
	sp_full_name = { es = "Completo", en = "Full" },
	sp_full_desc = {
		es = "90 días de historial de todos los objetos, con Blackwater y la otra facción.",
		en = "90 days of history for all items, with Blackwater and the other faction.",
	},
	sp_badge = { es = "Recomendado", en = "Recommended" },
	sp_mb = { es = "≈ %d MB", en = "≈ %d MB" },
	sp_no_sync = {
		es = "¿Sin Agio Sync? Escanea varios días o descarga el historial ya listo desde la web de Agio.",
		en = "No Agio Sync? Scan for several days, or download ready-made history from Agio's website.",
	},
	sp_later = { es = "Puedes ajustarlo después en Configuración > Datos.", en = "You can fine-tune it later in Settings > Data." },

	-- Step 5: data retention (the choices are the Data page's own; these are their descriptions)
	sr_kicker = { es = "DATOS", en = "DATA" },
	sr_title = { es = "¿Cuánto tiempo guardamos tus movimientos?", en = "How long do we keep your movements?" },
	sr_30d = { es = "Un mes", en = "One month" },
	sr_60d = { es = "Dos meses", en = "Two months" },
	sr_90d = { es = "Tres meses", en = "Three months" },
	sr_180d = { es = "Medio año", en = "Half a year" },
	sr_365d = { es = "Un año", en = "One year" },
	sr_forever = { es = "Sin borrar nunca", en = "Never delete" },

	-- Step 6: auction house
	s4_kicker = { es = "CASA DE SUBASTAS", en = "AUCTION HOUSE" },
	s4_title = { es = "¿Cómo prefieres comprar?", en = "How do you prefer to buy?" },
	s4_ask_title = { es = "Preguntarme antes", en = "Ask me first" },
	s4_ask_desc = { es = "Ves el precio total y confirmas cada compra.", en = "You see the total price and confirm every purchase." },
	s4_badge = { es = "Recomendado", en = "Recommended" },
	s4_instant_title = { es = "Comprar al instante", en = "Buy instantly" },
	s4_instant_desc = { es = "Un clic y listo. Más rápido, pero", en = "One click and done. Faster, but" },
	-- The end of s4_instant_desc, drawn in the skin's red: the purchase cannot be undone.
	s4_instant_undo = { es = "no hay vuelta atrás.", en = "there is no undo." },
	s4_preview_title = { es = "Vista previa de una oferta", en = "Offer preview" },
	s4_preview_item = { es = "Paño de lino", en = "Linen Cloth" },
	s4_preview_offer = { es = "Oferta", en = "Offer" },
	s4_preview_market = { es = "Precio normal", en = "Usual price" },
	s4_preview_high = { es = "Precio alto", en = "High price" },
	s4_preview_good = { es = "Buen precio", en = "Good price" },
	s4_warn_title = { es = "Avisarme si el precio es muy alto", en = "Warn me when the price is too high" },
	s4_warn_desc = {
		es = "Si algo cuesta más que este porcentaje de su precio normal, te avisamos antes de comprar.",
		en = "If something costs more than this percentage of its usual price, we warn you before you buy.",
	},

	-- Step 7: tooltip prices
	s5_kicker = { es = "PRECIOS EN EL TOOLTIP", en = "TOOLTIP PRICES" },
	s5_title = { es = "¿Qué quieres ver sobre cada objeto?", en = "What do you want to see on every item?" },
	s5_preview_title = { es = "Vista previa del tooltip", en = "Tooltip preview" },
	s5_empty = { es = "Sin líneas: solo el nombre.", en = "No lines: just the name." },
	tip_market_name = { es = "Precio de mercado", en = "Market price" },
	tip_market_desc = { es = "Lo que suele costar.", en = "What it usually costs." },
	tip_lowest_name = { es = "Precio de hoy", en = "Today's price" },
	tip_lowest_desc = { es = "El más bajo publicado ahora.", en = "The lowest listed now." },
	tip_demand_name = { es = "Ventas por día", en = "Sales per day" },
	tip_demand_desc = { es = "Si se vende rápido.", en = "Whether it sells fast." },
	tip_stock_name = { es = "Cuántos tienes", en = "How many you have" },
	tip_stock_desc = { es = "Entre todos tus personajes.", en = "Across all your characters." },
	tip_market_stock_name = { es = "Stock en subasta", en = "AH stock" },
	tip_market_stock_desc = { es = "Unidades publicadas en el último escaneo.", en = "Units listed in the last full scan." },
	tip_vendor_name = { es = "Precio en el vendedor", en = "Vendor price" },
	tip_vendor_desc = { es = "Lo que paga un vendedor.", en = "What a vendor pays." },
	tip_disenchant_name = { es = "Valor al desencantar", en = "Disenchant value" },
	tip_disenchant_desc = { es = "Lo que valen sus materiales.", en = "What its materials are worth." },
	tip_sample_type = { es = "Material de oficio", en = "Trade Good" },

	-- Step 7: prebuilt lists
	s_lists_kicker = { es = "LISTAS DE COMPRA", en = "SHOPPING LISTS" },
	s_lists_title = { es = "¿Quieres cargar una lista prehecha?", en = "Load a prebuilt shopping list?" },
	s_lists_sub = {
		es = "Elígela si quieres que se cargue directamente en tus Listas de compra.",
		en = "Pick it to load it straight into your Shopping Lists.",
	},
	s_lists_has = { es = "Qué trae (%d)", en = "What it has (%d)" },
	s_lists_badge = { es = "Recomendado", en = "Recommended" },
	s_lists_more = { es = "Hay más listas en agioah.com.", en = "More lists are at agioah.com." },
	preset_list_raid_consumes_name = { es = "Consumibles de raid", en = "Raid consumables" },
	preset_list_raid_consumes_desc = {
		es = "Frascos, elixires, pociones, comida y piedras de afilar.",
		en = "Flasks, elixirs, potions, food and sharpening stones.",
	},
	s_lists_dungeon_title = { es = "Mazmorras baratas", en = "Cheap dungeons" },
	s_lists_dungeon_desc = {
		es = "Consumibles baratos para mazmorras, una lista por rol.",
		en = "Cheap consumables for dungeons, one list per role.",
	},
	s_lists_dungeon_picked = { es = "Listas elegidas: %d", en = "Lists picked: %d" },
	s_lists_roles_hint = { es = "Elige uno o varios roles.", en = "Pick one or more roles." },
	preset_list_dungeon_healer_role = { es = "Sanador", en = "Healer" },
	preset_list_dungeon_tank_role = { es = "Tanque", en = "Tank" },
	preset_list_dungeon_caster_role = { es = "DPS mágico", en = "Caster DPS" },
	preset_list_dungeon_ranged_role = { es = "DPS a distancia", en = "Ranged DPS" },
	preset_list_dungeon_melee_role = { es = "DPS cuerpo a cuerpo", en = "Melee DPS" },
	preset_list_dungeon_healer_name = { es = "Mazmorra: sanador", en = "Dungeon: healer" },
	preset_list_dungeon_tank_name = { es = "Mazmorra: tanque", en = "Dungeon: tank" },
	preset_list_dungeon_caster_name = { es = "Mazmorra: DPS mágico", en = "Dungeon: caster DPS" },
	preset_list_dungeon_ranged_name = { es = "Mazmorra: DPS a distancia", en = "Dungeon: ranged DPS" },
	preset_list_dungeon_melee_name = { es = "Mazmorra: DPS cuerpo a cuerpo", en = "Dungeon: melee DPS" },

	-- Step 8: done
	s6_kicker = { es = "LISTO", en = "DONE" },
	s6_title = { es = "¡Todo listo!", en = "All set!" },
	s6_sub = {
		es = "Abre la casa de subastas o pasa el ratón sobre cualquier objeto para empezar.",
		en = "Open the Auction House or hover any item to start.",
	},
	s6_card1_title = { es = "Cámbialo cuando quieras", en = "Change it any time" },
	s6_card1_text = {
		es = "Todo lo que elegiste está en la configuración, y su buscador encuentra cualquier opción por su nombre. Esta bienvenida se abre otra vez desde ahí o escribiendo /agio welcome.",
		en = "Everything you chose is in the settings, and its search finds any option by name. This welcome opens again from there or by typing /agio welcome.",
	},
	s6_card2_title = { es = "Precios más completos con Agio Sync", en = "Fuller prices with Agio Sync" },
	s6_card2_text = {
		es = "Agio Sync es una app opcional para tu computador que trae el historial de precios. Con ella, Deals tiene precios sin que escanees, y hay más datos en el tooltip y en el escaneo BiS.",
		en = "Agio Sync is an optional app for your computer that brings the price history. With it, Deals has prices without scanning, and there is more data in the tooltip and in the BiS scan.",
	},
	s6_reload_notice = {
		es = "Al empezar recargamos la interfaz para aplicar los módulos.",
		en = "When you start we reload the interface to apply the modules.",
	},
})
