local Agio = _G.Agio or {}
_G.Agio = Agio

-- The Auction House's part of the price-history relevance (Agio.HistoryStore.IsRelevant): the items of every buy list,
-- the fixed Favorites list included (its root and groups), keep their history. The core asks through the registered
-- sources, so it never reads the Auction House internals. The sniper's candidates register in SniperEngine.lua.

---@param node table  a list or a group: { items = { { id = n } }, groups = { group } }
---@param add fun(rawItemKey: any)
local function AddListItems(node, add)
	if type(node) ~= "table" then
		return
	end
	if type(node.items) == "table" then
		for i = 1, #node.items do
			local rec = node.items[i]
			if type(rec) == "table" and rec.id ~= nil then
				add(rec.id)
			end
		end
	end
	if type(node.groups) == "table" then
		for i = 1, #node.groups do
			AddListItems(node.groups[i], add)
		end
	end
end

if Agio.HistoryStore and Agio.HistoryStore.RegisterRelevance then
	Agio.HistoryStore.RegisterRelevance("ah.lists", function(add)
		local lists = Agio.MODULES and Agio.MODULES.BuyLists and Agio.MODULES.BuyLists.GetLists and Agio.MODULES.BuyLists.GetLists() or {}
		for i = 1, #lists do
			AddListItems(lists[i], add)
		end
	end)
end
