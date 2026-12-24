-- Sniper: buys a captured lot directly. No safe-buy prompt, no Goblin guard and no modal (owner decision 2026-11-24):
-- the Sniper already filtered the lot by its own threshold. Pure strategy: no frames, no client calls.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BV = Agio.MODULES.BuyValidation
local Enums = Agio.Enums

---@class TWBuyModeSniper
local BuyModeSniper = {}
Agio.MODULES.BuyModeSniper = BuyModeSniper

--- The Sniper buys exactly the lot it captured: the whole row.
--- ctx = { offer, qty }
---@param ctx table
---@return TWBuyDecision
function BuyModeSniper.Decide(ctx)
	local offer = ctx.offer
	local qty = math.max(1, math.floor(tonumber(ctx.qty) or tonumber(offer and offer.qty) or 1))
	return {
		allowed = true,
		mode = Enums.BuyMode.SNIPER,
		validation = Enums.BuyValidation.OK,
		units = qty,
		totalPrice = BV.TotalCost(offer, qty),
		confirm = Enums.BuyConfirm.NONE,
	}
end

return BuyModeSniper
