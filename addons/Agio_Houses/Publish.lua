-- Hands the Agio Sync houses file of this addon to the core (Agio.SavedPrices), which compares it with the saved copy and publishes
-- the best one when the saved data of this addon is loaded. It runs after pricebook_houses.lua in Agio_Houses.toc, which fills this addon's
-- namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

Agio.SavedPrices.Offer("Agio_Houses", ns, { houses = "PricebookHouses" })
