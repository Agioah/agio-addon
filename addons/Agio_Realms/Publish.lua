-- Publishes the Agio Sync realm slot books of this addon to the core registry (Agio.Pricebook). It runs after
-- pricebook_realm_1.lua..pricebook_realm_3.lua in Agio_Realms.toc, keeps only the book matching the character's active
-- region and ruleset when known, and drops every other slot so the unused realms are freed right away.
local _, ns = ...
local Agio = _G.Agio

local raw = ns.PricebookRealms
ns.PricebookRealms = nil
if type(raw) ~= "table" then
	return
end

local provider = Agio and Agio.MarketProvider
local scope = provider and type(provider.GetActiveRegionRuleset) == "function"
	and provider.GetActiveRegionRuleset() or nil
if scope then
	for slot, book in pairs(raw) do
		local fileScope = type(book) == "table" and (tostring(book.region) .. "." .. tostring(book.ruleset)) or nil
		if fileScope ~= scope then
			raw[slot] = nil
		end
	end
end

if next(raw) ~= nil and Agio and Agio.Pricebook and type(Agio.Pricebook.Set) == "function" then
	Agio.Pricebook.Set("realms", raw)
end
