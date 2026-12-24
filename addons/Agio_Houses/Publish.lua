-- Publishes the Agio Sync houses file of this addon to the core registry (Agio.Pricebook). It runs after
-- pricebook_houses.lua in Agio_Houses.toc, which fills this addon's namespace, and it writes nothing else.
local _, ns = ...
local Agio = _G.Agio

Agio.Pricebook.Set("houses", ns.PricebookHouses)
