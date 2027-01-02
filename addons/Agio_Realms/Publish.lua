-- Hands the Agio Sync realm books of this addon to the core (Agio.SavedPrices), which compares them with the saved copy and publishes
-- the best one when the saved data of this addon is loaded. It runs after pricebook_realm_1.lua..pricebook_realm_3.lua in Agio_Realms.toc, which fill this addon's
-- namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

-- Only the book of the character's region and ruleset is published; the others are freed right away.
Agio.SavedPrices.Offer("Agio_Realms", ns, { realms = "PricebookRealms" })
