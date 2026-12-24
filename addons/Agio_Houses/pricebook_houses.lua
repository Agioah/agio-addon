-- Placeholder overwritten by agio-sync / Agio Sync desktop app.
local _, ns = ...
if type(ns) == "table" and ns.PricebookHouses == nil then
	ns.PricebookHouses = {
		schema = "agio_vault.pricebook_houses",
		schema_version = 1,
		houses = {},
	}
end
