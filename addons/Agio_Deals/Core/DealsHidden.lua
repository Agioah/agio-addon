-- The items the player ignores in the arbitrage window (Agio.Deals.Hidden, module Agio_Deals): a set by item id in
-- dealsHiddenItems, account-wide. The set mechanics are the core's (Agio.Config.HiddenItemSet, the same helpers as the Auction
-- House lists); the field is this module's schema key (Deals.lua), so a client without the module keeps no such list.
-- Hide(itemID, name) and Unhide(itemID) return true when they change the set; RestoreAll() returns the count restored.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.Deals = Agio.Deals or {}

Agio.Deals.Hidden = Agio.Config.HiddenItemSet("dealsHiddenItems", "deals")

return Agio.Deals.Hidden
