-- Hands the Agio Sync history of this addon to the core (Agio.SavedPrices), which compares it with the saved copy and publishes
-- the best one when the saved data of this addon is loaded. It runs after pricebook_history.lua in Agio_History.toc, which fills this addon's
-- namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

-- The copy is in the saved file of Agio_HistoryCopy, never in the one of this addon, which holds the player's own history.
Agio.SavedPrices.Offer("Agio_History", ns, { history = "PricebookHistory" })
