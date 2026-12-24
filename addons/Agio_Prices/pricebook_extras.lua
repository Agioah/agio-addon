-- Placeholder overwritten by agio-sync / Agio Sync desktop app.
local _, ns = ...
if type(ns) == "table" and ns.PricebookExtras == nil then
	ns.PricebookExtras = {
		schema = "agio_vault.extras",
		schema_version = 1,
		updated_at = nil,
		datasets = {},
	}
end
