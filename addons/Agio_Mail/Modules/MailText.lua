-- Visible texts of the Mail window, registered once in the core string registry (namespace "mail").
-- Every key carries its es (neutral Spanish, no voseo) and en entries. Window code resolves them with
-- Agio.Strings.T("mail", key, ...) and never writes a visible text in the code itself.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local MailText = {}
Agio.MODULES.MailText = MailText

-- Normalises one inbox count. Returns nil when the value is unknown: a secret value (checked before any
-- comparison), a non-number, NaN or an infinity. Negative counts read as 0 and fractions are floored.
---@param value any
---@return integer|nil
local function NormalizeCount(value)
	local isSecret = _G.issecretvalue
	if type(isSecret) == "function" and isSecret(value) then
		return nil
	end
	local n = value
	if type(n) == "string" then
		n = tonumber(n)
	end
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	if n < 0 then
		return 0
	end
	return math.floor(n)
end

-- Subtitle of the Buzón: "N cartas · <gold>", and " · N venta(s) de la subasta" when the inbox holds auction sales.
-- mails is the number of mails in the inbox, gold the formatted gold of the inbox, sales the number of auction sales.
---@param mails any
---@param gold string
---@param sales any
---@return string
function MailText.InboxSubtitle(mails, gold, sales)
	local T = Agio.Strings and Agio.Strings.T
	if type(T) ~= "function" then
		return ""
	end
	local text = T("mail", "mail_subtitle", NormalizeCount(mails) or 0, gold or "")
	local n = NormalizeCount(sales) or 0
	if n > 0 then
		text = text .. " · " .. T("mail", n == 1 and "mail_subtitle_sale_one" or "mail_subtitle_sale_many", n)
	end
	return text
end

if not (Agio.Strings and Agio.Strings.Register) then
	Agio.Log("error", "mail", "text.noStrings", "Mail texts need the core string registry (Agio.Strings)")
	return
end

Agio.Strings.Register("mail", {
	-- Window header and window actions
	mail_title = { es = "Buzón", en = "Mail" },
	mail_section_open = { es = "Buzón", en = "Mailbox" },
	mail_section_send_nav = { es = "Envío", en = "Send" },
	mail_section_send_short = { es = "Envío", en = "Send" },
	mail_section_group_inbox = { es = "Bandeja", en = "Inbox" },
	mail_section_group_send = { es = "Enviar", en = "Send" },
	mail_section_alts_tab = { es = "Alts", en = "Alts" },
	mail_native_tip = { es = "Mostrar el buzón de WoW", en = "Show the WoW mailbox" },
	mail_return_tip = { es = "Volver a Agio", en = "Back to Agio" },
	mail_native_toast = {
		es = "Mostrar el buzón de WoW: Agio se oculta",
		en = "Show the WoW mailbox: hiding Agio",
	},
	mail_subtitle = { es = "%d cartas · %s", en = "%d mails · %s" },
	mail_subtitle_sale_one = { es = "%d venta de la subasta", en = "%d auction sale" },
	mail_subtitle_sale_many = { es = "%d ventas de la subasta", en = "%d auction sales" },

	-- Buzón: take actions
	mail_search_placeholder = { es = "Buscar contacto...", en = "Search contact..." },
	mail_history_tab = { es = "Historial", en = "History" },
	mail_history_entry = { es = "Entrada", en = "Inbox" },
	mail_history_note = { es = "Solo correos de jugadores, para consultar: se guardan 7 días después de vaciarlos, incluido su texto. Pulsa uno para leerlo. Los de la subasta y del sistema no se guardan.", en = "Player mail only, to look at: kept for 7 days after they are emptied, body text included. Click one to read it. Auction house and system mail are not kept." },
	mail_history_empty = { es = "Sin correos de jugadores vaciados en los últimos 7 días.", en = "No player mail emptied in the last 7 days." },
	mail_history_search_empty = { es = "Ningún correo del historial coincide.", en = "No mail in the history matches." },
	mail_history_col_sender = { es = "REMITENTE", en = "SENDER" },
	mail_history_col_subject = { es = "ASUNTO", en = "SUBJECT" },
	mail_history_col_got = { es = "TRAÍA", en = "BROUGHT" },
	mail_history_col_emptied = { es = "VACIADO", en = "EMPTIED" },
	mail_history_tip_sender_name = { es = "Remitente", en = "Sender" },
	mail_history_tip_sender_help = { es = "El jugador que envió el correo.", en = "The player who sent the mail." },
	mail_history_tip_subject_name = { es = "Asunto", en = "Subject" },
	mail_history_tip_subject_help = { es = "El asunto del correo.", en = "The subject of the mail." },
	mail_history_tip_emptied_name = { es = "Vaciado", en = "Emptied" },
	mail_history_tip_emptied_help = { es = "Cuándo vaciaste el correo del buzón.", en = "When you emptied the mail from the mailbox." },
	mail_history_ago_days_one = { es = "hace %d día", en = "%d day ago" },
	mail_history_ago_days_many = { es = "hace %d días", en = "%d days ago" },
	mail_history_ago_hours = { es = "hace %d h", en = "%d h ago" },
	mail_history_ago_now = { es = "hace un momento", en = "just now" },
	mail_history_reader_meta = { es = "Vaciado %s · se guarda 7 días", en = "Emptied %s · kept for 7 days" },
	mail_history_none = { es = "—", en = "—" },
	mail_collect_label = { es = "Recoger:", en = "Collect:" },
	mail_collect_all = { es = "Todo", en = "All" },
	mail_collect_gold = { es = "Oro", en = "Gold" },
	mail_stop = { es = "Detener", en = "Stop" },
	mail_ready = { es = "Listo", en = "Ready" },
	mail_status_full = { es = "|cffff6b6bBolsas llenas|r · operación detenida; libera espacio y vuelve a empezar", en = "|cffff6b6bBags full|r · operation stopped; free some space and start again" },
	mail_status_queue = { es = "Tomar todo: %d en cola", en = "Take all: %d queued" },
	mail_status_opening = { es = "Abriendo (%s) · %d abiertos · %d saltados · %d pendientes · %s", en = "Opening (%s) · %d opened · %d skipped · %d remaining · %s" },
	mail_status_sending = { es = "Enviando lote %d/%d a %s...", en = "Sending batch %d/%d to %s..." },
	mail_status_done = { es = "Completado: %d abiertos · %s", en = "Done: %d opened · %s" },
	mail_status_send_done = { es = "Envío completado: %d lotes a %s", en = "Send complete: %d batches to %s" },
	mail_status_error = { es = "|cffff6b6bError al enviar correo (%s)|r", en = "|cffff6b6bMail send failed (%s)|r" },
	mail_mode_all = { es = "todo", en = "all" },
	mail_mode_gold = { es = "oro", en = "gold" },

	-- Buzón: inbox list
	mail_col_subject = { es = "ASUNTO", en = "SUBJECT" },
	mail_col_value = { es = "VALOR / ADJ.", en = "VALUE / ATT." },
	mail_inbox_empty = { es = "Bandeja vacía", en = "Inbox empty" },
	mail_no_subject = { es = "(Sin asunto)", en = "(No subject)" },
	mail_tag_ah = { es = "[AH]", en = "[AH]" },
	mail_tag_sub = { es = "[Sub]", en = "[Sub]" },
	mail_cod = { es = "COD", en = "COD" },
	mail_attach_count = { es = "%d adj.", en = "%d att." },
	mail_text_only = { es = "texto", en = "text" },

	-- Buzón: reader
	mail_back = { es = "Volver", en = "Back" },
	mail_reader_from = { es = "De: %s", en = "From: %s" },
	mail_reader_days_left = { es = "Quedan %d días", en = "%d days left" },
	mail_reader_no_text = { es = "(Sin texto)", en = "(No text)" },
	mail_reader_money = { es = "Oro: %s", en = "Gold: %s" },
	mail_reader_cod = { es = "|cffff6b6bContra reembolso|r: %s a pagar", en = "|cffff6b6bCash on delivery|r: %s due" },
	mail_invoice_sale = { es = "Venta en la casa de subastas", en = "Auction house sale" },
	mail_invoice_buy = { es = "Compra en la casa de subastas", en = "Auction house purchase" },
	mail_invoice_ah = { es = "Correo de la casa de subastas", en = "Auction house mail" },
	mail_stack_count = { es = "x%d", en = "x%d" },
	mail_take_all = { es = "Tomar todo", en = "Take all" },
	mail_delete = { es = "Borrar", en = "Delete" },

	-- Right column: recipient, money, search and batch send
	mail_send_section = { es = "ENVÍO", en = "SEND" },
	mail_send_objects = { es = "OBJETOS A ENVIAR", en = "ITEMS TO SEND" },
	mail_send = { es = "Enviar", en = "Send" },
	mail_send_tip_items = { es = "Enviar objetos", en = "Send items" },
	mail_send_tip_items_money = { es = "Enviar objetos + dinero", en = "Send items + money" },
	mail_send_tip_money = { es = "Enviar solo dinero", en = "Send money only" },
	mail_send_tip_alts = { es = "Enviar a cada alt lo que dicen sus reglas", en = "Send each alt what its rules say" },
	mail_send_mode_sel = { es = "Enviar lo marcado", en = "Send ticked" },
	mail_send_mode_all = { es = "Enviar todo (no ignorado)", en = "Send all (non-ignored)" },
	mail_send_mode_alts = { es = "Repartir a mis alts", en = "Share out to my alts" },
	mail_contacts = { es = "Contactos", en = "Contacts" },
	mail_contacts_title = { es = "CONTACTOS", en = "CONTACTS" },
	mail_default_subject = { es = "Agio", en = "Agio" },
	mail_preview_batches = { es = "Vista previa: %d lotes (máx. 12) · %d stacks · %d uds.", en = "Preview: %d batches (max. 12) · %d stacks · %d items" },
	mail_preview_manual = { es = "Selección manual: %d objetos", en = "Manual selection: %d items" },
	mail_preview_no_rule = { es = "Marca objetos o escribe una búsqueda", en = "Tick items or type a search" },
	mail_col_item = { es = "OBJETO", en = "ITEM" },
	mail_col_qty = { es = "CANT.", en = "QTY" },
	mail_col_why = { es = "POR QUÉ", en = "WHY" },
	mail_preview_empty = { es = "Sin objetos coincidentes en bolsas", en = "No matching items in bags" },
	mail_plan_empty = { es = "Ningún objeto de tus bolsas coincide con las reglas de tus alts.", en = "No bag item matches your alts' rules." },
	mail_plan_none = { es = "Nada de tus bolsas coincide con las reglas de tus alts.", en = "Nothing in your bags matches your alts' rules." },
	mail_plan_group = { es = "%s · %d objetos", en = "%s · %d items" },
	mail_plan_sub = { es = "Repartir a mis alts: %d objetos a %d %s", en = "Share out to my alts: %d items to %d %s" },
	mail_plan_alt_one = { es = "alt", en = "alt" },
	mail_plan_alt_many = { es = "alts", en = "alts" },
	mail_row_qty = { es = "x%d", en = "x%d" },
	mail_selected_count = { es = "%d marcados", en = "%d selected" },
	mail_clear_selection = { es = "Limpiar", en = "Clear" },
	mail_aside_sales = { es = "VENTAS DE LA SUBASTA", en = "AUCTION SALES" },
	mail_aside_sales_empty = { es = "Sin ventas de la subasta", en = "No auction sales" },
	mail_aside_ops = { es = "ÚLTIMAS OPERACIONES", en = "LAST OPERATIONS" },
	mail_aside_ops_empty = { es = "Sin operaciones todavía", en = "No operations yet" },
	mail_aside_clear = { es = "Limpiar", en = "Clear" },
	mail_aside_recipient = { es = "Destinatario", en = "Recipient" },
	mail_aside_wallet = { es = "Oro disponible", en = "Gold available" },
	mail_aside_send_alts_title = { es = "Destinatarios", en = "Recipients" },
	mail_aside_send_alts_body = {
		es = "Cada objeto va al alt que dicen tus reglas de la pestaña Alts. Lo que no tiene regla va al alt de mercado.",
		en = "Each item goes to the alt your Alts tab rules choose. What has no rule goes to the market alt.",
	},
	mail_aside_send_alts_market = {
		es = "Cada objeto va al alt que dicen tus reglas de la pestaña Alts. Lo que no tiene regla va al alt de mercado (%s).",
		en = "Each item goes to the alt your Alts tab rules choose. What has no rule goes to the market alt (%s).",
	},
	mail_aside_edit_rules = { es = "Editar las reglas", en = "Edit the rules" },
	mail_expiring_title = { es = "CORREO POR VENCER", en = "EXPIRING MAIL" },
	mail_expiring_note = { es = "Correo de tus alts que vence en los próximos %d días. Se actualiza al abrir el buzón de cada alt.", en = "Mail in your alts' mailboxes expiring in the next %d days. Updated when each alt opens its mailbox." },
	mail_expiring_empty = { es = "Ningún correo de tus alts vence en los próximos %d días", en = "No mail in your alts' mailboxes expires in the next %d days" },
	mail_expiring_letters_one = { es = "%d carta", en = "%d letter" },
	mail_expiring_letters_many = { es = "%d cartas", en = "%d letters" },
	mail_expiring_hours = { es = "%d h", en = "%d h" },
	mail_expiring_day_one = { es = "1 día", en = "1 day" },
	mail_expiring_day_many = { es = "%d días", en = "%d days" },

	-- Notices and toasts
	mail_notice_nothing = { es = "Marca objetos, busca o indica dinero.", en = "Tick items, search or enter money." },
	mail_notice_no_dest = { es = "Indica un destinatario válido.", en = "Enter a valid recipient." },
	mail_notice_self = { es = "No puedes enviarte correo a ti mismo.", en = "You cannot send mail to yourself." },
	mail_notice_no_items = { es = "No hay objetos enviables con esa selección.", en = "No sendable items match that selection." },
	mail_notice_funds = { es = "No tienes fondos suficientes para enviar esa cantidad.", en = "You do not have enough money to send that amount." },
	mail_notice_no_plan = { es = "Nada de tus bolsas coincide con las reglas de tus alts.", en = "Nothing in your bags matches your alts' rules." },
	mail_notice_busy = { es = "Espera a que termine la operación actual del buzón.", en = "Wait for the current mailbox operation to finish." },
	mail_notice_cod = { es = "Este correo es contra reembolso: se paga en WoW UI.", en = "This mail is cash on delivery: pay it in WoW UI." },
	mail_notice_bags_full = { es = "Las bolsas están llenas. Libera espacio para tomar objetos.", en = "Your bags are full. Free some space to take items." },
	mail_notice_queued_already = { es = "Ese correo ya está en la cola.", en = "That mail is already queued." },
	mail_toast_bags_full = { es = "Bolsas llenas: quedaron objetos en el buzón.", en = "Bags full: some items stayed in the mailbox." },
	mail_toast_more_left_one = { es = "Queda %d correo por traer. Pulsa Refrescar.", en = "%d mail left to fetch. Press Refresh." },
	mail_toast_more_left_many = { es = "Quedan %d correos por traer. Pulsa Refrescar.", en = "%d mails left to fetch. Press Refresh." },
	mail_refresh_tip = { es = "Refrescar el buzón", en = "Refresh the mailbox" },
	mail_refresh_more_one = { es = "Hay %d correo más en el servidor.", en = "%d more mail on the server." },
	mail_refresh_more_many = { es = "Hay %d correos más en el servidor.", en = "%d more mails on the server." },
	mail_refresh_cooldown = { es = "Podrás refrescar en %d s.", en = "You can refresh in %d s." },
	mail_refresh_wait = { es = "Espera a que termine la operación.", en = "Wait for the operation to end." },
	mail_search_count = { es = "%d correos con coincidencias", en = "%d mails with matches" },
	mail_search_count_one = { es = "1 correo con coincidencias", en = "1 mail with matches" },
	mail_search_empty = { es = "Ningún correo tiene objetos que coincidan", en = "No mail has matching items" },
	mail_toast_db_error_skipped = { es = "Se saltó un correo por un error del buzón.", en = "A mail was skipped after a mailbox error." },
	mail_row_queued = { es = "En cola", en = "Queued" },
	mail_notice_not_empty = { es = "Solo se puede borrar un correo vacío.", en = "Only an empty mail can be deleted." },
	mail_notice_no_item = { es = "Ese adjunto ya no está en el correo.", en = "That attachment is no longer in the mail." },
	mail_notice_no_mail = { es = "El correo ya no está en el buzón.", en = "That mail is no longer in the inbox." },
	mail_notice_stale = { es = "El correo cambió de sitio. Ábrelo de nuevo.", en = "The mail moved in the inbox. Open it again." },

	-- Recipient picker (Contactos)
	mail_contacts_empty = { es = "Sin contactos", en = "No contacts" },
	mail_popover_empty = { es = "Sin resultados", en = "No results" },
	mail_popover_show_hidden = { es = "Mostrar los contactos ignorados", en = "Show ignored contacts" },
	mail_popover_hide_hidden = { es = "Ocultar los contactos ignorados", en = "Hide ignored contacts" },
	mail_popover_row_hint = { es = "Clic: elegir · Clic derecho: ignorar o restaurar", en = "Click: choose · Right click: ignore or restore" },
	mail_contacts_subtitle = { es = "%d contactos", en = "%d contacts" },
	mail_contacts_col_name = { es = "NOMBRE", en = "NAME" },
	mail_contacts_col_data = { es = "DATOS", en = "DATA" },
	mail_contacts_col_status = { es = "ESTADO", en = "STATUS" },
	mail_contact_fav_tip = { es = "Favorito", en = "Favorite" },
	mail_status_hidden = { es = "ignorado", en = "ignored" },
	mail_status_online = { es = "En línea", en = "Online" },
	mail_section_alts = { es = "MIS ALTS", en = "MY ALTS" },
	mail_section_recent = { es = "RECIENTES", en = "RECENT" },
	mail_section_friends = { es = "AMIGOS", en = "FRIENDS" },
	mail_section_guild = { es = "GREMIO EN LÍNEA", en = "GUILD ONLINE" },
	mail_section_favorites = { es = "FAVORITOS", en = "FAVORITES" },
	mail_hide_item_tip = { es = "Ignorar objeto en Envío", en = "Ignore item in Send" },
	mail_restore_item_tip = { es = "Restaurar objeto en Envío", en = "Restore item in Send" },
	mail_bag_locked = { es = "Bloqueado en bolsa — quita el candado desde la bolsa", en = "Locked in bag — unlock it from your bag" },
	mail_toggle_ignored_show = { es = "Mostrar objetos ignorados", en = "Show ignored items" },
	mail_toggle_ignored_hide = { es = "Volver a objetos enviables", en = "Back to sendable items" },
	mail_ignored_hdr = { es = "Objetos ignorados · clic para restaurar", en = "Ignored items · click to restore" },
	-- Alts (D18/D21): rules, market alt, suggestions
	mail_alts_subtitle = { es = "%d alts en la cuenta · alt de mercado: %s", en = "%d alts on the account · market alt: %s" },
	mail_alts_none = { es = "ninguno", en = "none" },
	mail_alts_choose = { es = "Elige un alt de la lista.", en = "Choose an alt from the list." },
	mail_alt_market_tag = { es = "MERCADO", en = "MARKET" },
	mail_alt_other_realm = { es = "OTRO REINO", en = "OTHER REALM" },
	mail_alt_other_faction = { es = "OTRA FACCIÓN", en = "OTHER FACTION" },
	mail_alt_rule_one = { es = "%d regla", en = "%d rule" },
	mail_alt_rule_many = { es = "%d reglas", en = "%d rules" },
	mail_alt_rule_none = { es = "—", en = "—" },
	mail_alt_market = { es = "Alt de mercado", en = "Market alt" },
	mail_alt_market_tip = {
		es = "El alt de mercado recibe lo que ninguna regla envía a otro alt",
		en = "The market alt receives what no rule sends to another alt",
	},
	mail_alt_market_fallback = { es = "Si ninguna regla coincide, recibe:", en = "If no rule matches, it receives:" },
	mail_alt_scope_comp = { es = "Solo componentes", en = "Components only" },
	mail_alt_scope_sell = { es = "Todo lo que se pueda vender", en = "Everything sellable" },
	mail_alt_receives = { es = "RECIBE", en = "RECEIVES" },
	mail_alt_no_rules = { es = "Sin reglas. Añade un objeto, una categoría o una búsqueda.", en = "No rules. Add an item, a category or a search." },
	mail_alt_add_placeholder = { es = "Añadir objeto, categoría o búsqueda (separa con ;)", en = "Add item, category or search (separate with ;)" },
	mail_alt_remove_rule = { es = "Quitar la regla", en = "Remove rule" },
	mail_alt_suggested = { es = "SUGERIDOS", en = "SUGGESTED" },
	mail_alt_suggest_add = { es = "Añadir", en = "Add" },
	mail_alt_suggest_ignore = { es = "Ignorar", en = "Ignore" },
	mail_alt_suggest_sent = { es = "Se lo enviaste %d veces en los últimos 30 días.", en = "You sent it to them %d times in the last 30 days." },
	mail_alt_suggest_prof = { es = "%s tiene %s.", en = "%s has %s." },
	mail_alt_footer_one = { es = "Con lo que tienes en las bolsas: 1 objeto va a %s.", en = "With what you have in your bags: 1 item goes to %s." },
	mail_alt_footer_many = { es = "Con lo que tienes en las bolsas: %d objetos van a %s.", en = "With what you have in your bags: %d items go to %s." },
	mail_alt_footer_none = { es = "Nada de tus bolsas va a %s ahora.", en = "Nothing in your bags goes to %s right now." },
	mail_alt_send_now = { es = "Enviar ahora", en = "Send now" },
	mail_alt_send_now_tip = { es = "Abre el plan de reparto a tus alts en Envío", en = "Opens the share-out plan to your alts in Send" },
	mail_alt_away_message = { es = "%s: el correo no le llega, así que no recibe envíos.", en = "%s: mail cannot reach them, so they receive nothing." },
	mail_plan_group_away = { es = "%s · %s: no recibe envíos", en = "%s · %s: receives nothing" },
	mail_alt_market_on = { es = "%s es ahora tu alt de mercado.", en = "%s is now your market alt." },
	mail_alt_market_off = { es = "Sin alt de mercado.", en = "No market alt." },
	mail_alt_rule_added = { es = "Regla añadida.", en = "Rule added." },
	mail_alt_no_prof = { es = "Sin profesión", en = "No profession" },
	mail_alt_prof_label = { es = "Profesión", en = "Profession" },
	mail_rule_kind_item = { es = "Objeto", en = "Item" },
	mail_rule_kind_cat = { es = "Categoría", en = "Category" },
	mail_alt_group_cats = { es = "Categorías", en = "Categories" },
	mail_alt_group_items = { es = "Objetos", en = "Items" },
	mail_rule_kind_text = { es = "Búsqueda", en = "Search" },
	mail_rule_why_item = { es = "Objeto: %s", en = "Item: %s" },
	mail_rule_why_cat = { es = "Categoría: %s", en = "Category: %s" },
	mail_rule_why_text = { es = "Búsqueda: «%s»", en = "Search: «%s»" },
	mail_rule_why_market = { es = "Alt de mercado", en = "Market alt" },
	mail_cat_Metal = { es = "Metal", en = "Metal" },
	mail_cat_Hierba = { es = "Hierba", en = "Herb" },
	mail_cat_Tela = { es = "Tela", en = "Cloth" },
	mail_cat_Cuero = { es = "Cuero", en = "Leather" },
	mail_cat_Elemental = { es = "Elemental", en = "Elemental" },
	mail_cat_Encantamiento = { es = "Encantamiento", en = "Enchanting" },
	mail_cat_Gema = { es = "Gema", en = "Gem" },
})
