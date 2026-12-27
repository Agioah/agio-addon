-- BuyPolicy: the one rule of how a purchase is confirmed, shared by every mode. Ask Mode and Quick (the Goblin mode of
-- the config) decide the same things with the same texts: the question, the blocking warnings (the safe-buy ceiling, the
-- wallet share, a quote above the list price) and whether a warning needs the player's confirmation. The modes differ only
-- in how that confirmation is shown: Ask Mode asks in one modal, Quick asks with the row's own Confirmar button for every
-- purchase. The prompt is short: its title names the warning and its message is the question alone; the limit is in the red
-- quote bar above the offers (PriceWarningText). Pure: no frames, no client calls.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BV = Agio.MODULES.BuyValidation
local BuyLot = Agio.MODULES.BuyLot
local Enums = Agio.Enums

---@class TWBuyPolicy
local BuyPolicy = {}
Agio.MODULES.BuyPolicy = BuyPolicy

---@class AHBuyPolicyPrompt The text of a purchase confirmation.
---@field severity string
---@field title string
---@field message string

---@class AHBuyPolicyDecision The decision of the buy policy: what to buy and how to confirm it.
---@field allowed boolean
---@field mode TWBuyMode
---@field validation TWBuyValidation
---@field units integer
---@field totalPrice integer Copper.
---@field confirm string One of Enums.BuyConfirm.
---@field warning boolean True when a warning applies to this purchase.
---@field guard string? The guard that raised the warning (log only).
---@field prompt AHBuyPolicyPrompt

--- The price warning of the quote bar, one short red line, or nil when the price is under the limit.
---@param safe table { needsConfirm, reason, info } of the safe-buy check
---@return string|nil
function BuyPolicy.PriceWarningText(safe)
	local info = safe.info
	if safe.needsConfirm ~= true or not info then
		return nil
	end
	local text
	if safe.reason == "flip_ceiling" then
		text = BV.Text("bar_ceiling", Agio.Money.FormatCompact(info.netTarget))
	else
		text = BV.Text("bar_market", info.pct, info.limitPct)
	end
	return "  |cffFF4D4D" .. text .. "|r"
end

--- Decides how a purchase is confirmed.
--- ctx = { item, offer, qty, totalPrice?, money, ask (boolean: Ask Mode), stacks? = { count, size },
---   safe = { needsConfirm, reason, info } }; `stacks` words the question in stacks (count stacks = qty units)
--- - ask = true: confirm = PROMPT, the modal always asks (its title names the warning).
--- - ask = false (Quick): confirm = GUARD, always: the row's Confirmar click confirms. A commodity is confirmed by the row
---   too (the caller's quote path).
--- `warning` is true when a blocking warning applies; `prompt` = { severity, title, message }: the title names the warning
--- and the message is the question.
---@param ctx table
---@return AHBuyPolicyDecision
function BuyPolicy.Decide(ctx)
	local offer, item = ctx.offer, ctx.item
	local qty = math.max(1, math.floor(tonumber(ctx.qty) or 1))
	local total = tonumber(ctx.totalPrice) or BV.TotalCost(offer, qty)
	local safe = ctx.safe or {}
	local info = safe.info
	local money = Agio.Money.Format
	local ask = ctx.ask == true

	-- The question (item, quantity and the total) is the whole message of the prompt. A stacks purchase names its
	-- stacks first and the units they make in brackets (ctx.stacks = { count, size }, set by the coordinator).
	local name = tostring(item and item.name or "")
	local question
	local stacks = ctx.stacks
	local stackCount = stacks and tonumber(stacks.count)
	if stackCount then
		local count = math.floor(stackCount)
		local key = (count == 1) and "ask_question_stack" or "ask_question_stacks"
		question = BV.Text(key, count, qty, name, money(total))
	else
		question = BV.Text("ask_question", name, qty, money(total))
	end
	local prompt = { severity = "info", title = BV.Text("ask_title"), message = question }
	local guard = nil
	if safe.needsConfirm == true then
		guard = "safe_buy_ceiling"
		if info and safe.reason == "flip_ceiling" then
			prompt.title = BV.Text("ask_ceiling_title")
		elseif info then
			prompt.title = BV.Text("ask_market_title", info.pct)
		end
	elseif BuyLot.ExceedsWalletShare(total, ctx.money) then
		guard = "wallet_share_25"
		prompt.title = BV.Text("ask_wallet_title", BuyLot.SpendPct(total, ctx.money))
	end
	local warned = guard ~= nil
	if warned then
		prompt.severity = "warn"
	end
	-- Every purchase is confirmed: Ask Mode in its modal, Quick with the row's Confirmar click (owner rule, #57), with or
	-- without a warning. Only a Sniper lot is bought directly, and the coordinator decides that before asking here.
	local confirm = ask and Enums.BuyConfirm.PROMPT or Enums.BuyConfirm.GUARD
	return {
		allowed = true,
		mode = ask and Enums.BuyMode.ASK or Enums.BuyMode.GOBLIN,
		validation = Enums.BuyValidation.OK,
		units = qty,
		totalPrice = total,
		confirm = confirm,
		warning = warned,
		guard = guard,
		prompt = prompt,
	}
end

return BuyPolicy
