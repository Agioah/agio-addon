-- Synthetic client globals for the offline tests: the real Spanish (esMX) texts of the WoW client's GlobalStrings,
-- taken from the wago.tools DB2 export of build 1.60.1.71139 (locale esMX). The addon reads them by name and never
-- fixes them in code. Loaded by tests/run.lua before the modules, so the modules build their patterns from these texts.
_G.ERR_AUCTION_WON_S = "Has ganado una puja por %s"
_G.ERR_AUCTION_SOLD_S = "Ha aparecido un comprador para tu subasta de %s."
_G.ERR_INV_FULL = "El inventario está lleno."
_G.ERR_ITEM_MAX_COUNT = "Ya no puedes transportar más objetos de esos."
_G.ERR_MAIL_DATABASE_ERROR = "Error interno de la base de datos de correo."
-- AUCTION_HOUSE is deliberately absent: WoW Forever (build 1.60.1.71139) has no such global. Auction mails are
-- recognised by their subjects below; the sender name is only an optional extra signal.
_G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE = "Este objeto ya no está disponible."
_G.AUCTION_EXPIRED_MAIL_SUBJECT = "Subasta terminada: %s"
_G.AUCTION_SOLD_MAIL_SUBJECT = "Subasta conseguida: %s"
_G.AUCTION_OUTBID_MAIL_SUBJECT = "Puja superada en %s"
_G.AUCTION_REMOVED_MAIL_SUBJECT = "Subasta cancelada: %s"
_G.AUCTION_WON_MAIL_SUBJECT = "Subasta ganada: %s"
-- The player's own loot lines (chat) and the money of looting. NOT verified against the wago export (HTTP 403 when this
-- was written): the loot module reads them by name, so these stand-ins only need to follow the client's format shapes.
_G.LOOT_ITEM_SELF = "Recibes botín: %s."
_G.LOOT_ITEM_SELF_MULTIPLE = "Recibes botín: %sx%d."
_G.LOOT_ITEM_PUSHED_SELF = "Recibes objeto: %s."
_G.LOOT_ITEM_PUSHED_SELF_MULTIPLE = "Recibes objeto: %sx%d."
-- Crafted items. esMX, NOT verified in game yet (owner: check in the esMX client): the loot module only reads them by name.
_G.LOOT_ITEM_CREATED_SELF = "Creas: %s."
_G.LOOT_ITEM_CREATED_SELF_MULTIPLE = "Creas: %sx%d."
_G.YOU_LOOT_MONEY = "Saqueas %s"
_G.LOOT_MONEY_SPLIT = "Tu parte del botín es %s"
