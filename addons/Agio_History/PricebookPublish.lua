-- Publishes the Agio Sync pricebook history of this addon to the core registry (Agio.Pricebook). It runs after
-- pricebook_history.lua in Agio_History.toc, which fills this addon's namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

Agio.Pricebook.Set("history", ns.PricebookHistory)
