-- Hands the Agio Sync tables of this addon to the core (Agio.SavedPrices), which compares them with the saved copy and publishes
-- the best one when the saved data of this addon is loaded. It runs after the three pricebook files in Agio_Prices.toc, which fill this addon's
-- namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

Agio.SavedPrices.Offer("Agio_Prices", ns, {
	active = "PricebookData",
	status = "PricebookClientStatus",
	extras = "PricebookExtras",
})
