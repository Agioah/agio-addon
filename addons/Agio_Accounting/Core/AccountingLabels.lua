-- Agio.AccountingLabels: the names of the ledger entries that the client does not give (an NPC purchase, a repair, the
-- gold of a mail...). The ledger keeps the key of the text, not the text, so the feed follows the game language:
-- every reader translates the key when it shows the entry (DisplayName).
local Agio = _G.Agio or {}
_G.Agio = Agio

local Labels = {}
Agio.AccountingLabels = Labels

-- The label of an entry kind when it has no name of its own (the name of an item, a subject, a sender is real data).
local DEFAULT_LABEL = {
	income_other = "income",
	expense_other = "expense",
	vendor_buy = "npc_purchase",
	vendor_sale = "vendor_sale",
	quest = "quest",
	repair = "repair",
	taxi = "flight",
	mail_gold = "mail_gold",
	mail_postage = "mail_postage",
	mail_sent = "mail_sent",
	ah_refund = "auction_refund",
}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("accounting_ledger", {
		npc_purchase = { es = "Compra NPC", en = "NPC purchase" },
		income = { es = "Ingreso", en = "Income" },
		expense = { es = "Gasto", en = "Expense" },
		repair = { es = "Reparación", en = "Repair" },
		flight = { es = "Vuelo", en = "Flight" },
		mail_sent = { es = "Envío a %s", en = "Sent to %s" },
		recipient = { es = "Destinatario", en = "Recipient" },
		mail_postage = { es = "Correo", en = "Mail" },
		mail_postage_split = { es = "Franqueo correo", en = "Mail postage" },
		mail_gold = { es = "Oro correo", en = "Mail gold" },
		vendor_sale = { es = "Venta NPC", en = "NPC sale" },
		quest = { es = "Misión", en = "Quest" },
		auction_refund = { es = "Reembolso subasta", en = "Auction refund" },
		transfer = { es = "Traspaso entre personajes", en = "Transfer between characters" },
		unidentified = { es = "Sin identificar", en = "Unidentified" },
		today = { es = "Hoy", en = "Today" },
		weekday_0 = { es = "Dom", en = "Sun" },
		weekday_1 = { es = "Lun", en = "Mon" },
		weekday_2 = { es = "Mar", en = "Tue" },
		weekday_3 = { es = "Mié", en = "Wed" },
		weekday_4 = { es = "Jue", en = "Thu" },
		weekday_5 = { es = "Vie", en = "Fri" },
		weekday_6 = { es = "Sáb", en = "Sat" },
		month_1 = { es = "ene", en = "Jan" },
		month_2 = { es = "feb", en = "Feb" },
		month_3 = { es = "mar", en = "Mar" },
		month_4 = { es = "abr", en = "Apr" },
		month_5 = { es = "may", en = "May" },
		month_6 = { es = "jun", en = "Jun" },
		month_7 = { es = "jul", en = "Jul" },
		month_8 = { es = "ago", en = "Aug" },
		month_9 = { es = "sep", en = "Sep" },
		month_10 = { es = "oct", en = "Oct" },
		month_11 = { es = "nov", en = "Nov" },
		month_12 = { es = "dic", en = "Dec" },
	})
end

-- Text of a label key; `arg` fills its %s when given.
---@param key string
---@param arg string|nil
---@return string
function Labels.Text(key, arg)
	if not (Agio.Strings and Agio.Strings.T) then
		return key
	end
	if arg ~= nil then
		return Agio.Strings.T("accounting_ledger", key, arg)
	end
	return Agio.Strings.T("accounting_ledger", key)
end

-- The default label of an entry kind, or nil when the kind has none.
---@param kind string
---@return string|nil
function Labels.DefaultFor(kind)
	return DEFAULT_LABEL[kind]
end

-- The name a ledger entry is shown with: a label is translated now; otherwise the stored name.
---@param entry table
---@return string
function Labels.DisplayName(entry)
	if type(entry) ~= "table" then
		return ""
	end
	local label = entry.label
	if type(label) == "string" and label ~= "" then
		if label == "mail_sent" then
			local dest = (type(entry.labelArg) == "string" and entry.labelArg ~= "") and entry.labelArg or nil
			return Labels.Text("mail_sent", dest or Labels.Text("recipient"))
		end
		return Labels.Text(label)
	end
	return entry.name or ""
end
