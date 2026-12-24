-- Publishes the Agio Sync tables of this addon to the core registry (Agio.Pricebook). It runs after the three pricebook
-- files in Agio_Prices.toc, which fill this addon's namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

Agio.Pricebook.Set("active", ns.PricebookData)
Agio.Pricebook.Set("status", ns.PricebookClientStatus)
Agio.Pricebook.Set("extras", ns.PricebookExtras)
