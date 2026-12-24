-- AHModals: the modals and toasts of the Auction House buy flow, and the presenter the BuyCoordinator talks to. It only
-- shows things and reports the player's answer; it decides nothing. Ask Mode confirms in one modal (ConfirmPrompt); Quick
-- confirms on the row and shows its warnings as toasts (Notify).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local Refusal = Agio.Enums.PurchaseRefusal
local PostRefusal = Agio.Enums.PostRefusal

---@class TWAHModals : TWBuyPresenter
local AHModals = {}
Agio.UI.AHModals = AHModals

local afterPurchase = nil

-- The text key of a refusal whose key is not its reason (the reason is the enum value; the key names the purchase).
local TEXT_KEY = {
	[Refusal.NOT_ENOUGH_GOLD] = "buy_not_enough_gold",
	[Refusal.BLOCKED] = "buy_blocked",
}

-- The refusals that have their own text in the `ahnotice` namespace. Anything else is shown as CALL_FAILED.
local SHOWN = {
	[Refusal.THROTTLED] = true, [Refusal.BUSY] = true, [Refusal.CALL_FAILED] = true, [Refusal.ABORTED] = true,
	[Refusal.UNCONFIRMED] = true, [Refusal.GAME_ERROR] = true, [Refusal.FAILED] = true, [Refusal.NOT_ENOUGH_GOLD] = true,
	[Refusal.PRICE_CHANGED] = true, [Refusal.QUANTITY_CHANGED] = true, [Refusal.UNAVAILABLE] = true,
	[Refusal.API_MISSING] = true, [Refusal.INDEX_DESYNC] = true, [Refusal.DROPPED] = true, [Refusal.NO_QUOTE] = true,
	[Refusal.BROWSING] = true, [PostRefusal.POST_FEWER_UNITS] = true,
}

local function BV()
	return Agio.MODULES.BuyValidation
end

--- A refused or failed purchase -> the text of its refusal. OFFER_GONE is one toast shown by the buy service (which
--- also refreshes the list): nothing here. CANCELLED and AH_CLOSED are not shown by the callers.
---@param reason TWPurchaseRefusal|string|nil
---@param ... any optional refusal arguments (e.g. Gate.GetBusyKind() or formatted gold amounts)
function AHModals.ShowRefusal(reason, ...)
	if reason == Refusal.OFFER_GONE then
		return
	end
	local key = TEXT_KEY[reason or ""] or (SHOWN[reason or ""] and reason) or Refusal.CALL_FAILED
	if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
		Agio.Kit.ShowRefusal(key, ...)
	end
end

--- Purchase outcomes are toasts: only the price-change notice uses the compact modal.
---@param severity string|nil
---@param message string
---@param title string|nil
function AHModals.Notify(severity, message, title)
	local text = (type(title) == "string" and title ~= "") and (title .. "\n" .. tostring(message or "")) or message
	Agio.Kit.Notify(text, severity or "warn")
end

--- Ask Mode: one modal both confirms the purchase and carries its warnings. The Confirmar click is the physical confirmation
--- of the purchase; Cancelar or closing runs onCancel (the caller drops whatever it was waiting for).
--- Returns the handle to close it with AHModals.CloseConfirm (nil when no modal was shown).
---@param prompt { severity: string, title: string, message: string, cancelText: string|nil }
---@param onConfirm fun()
---@param onCancel fun(reason: string)|nil
---@return table|nil handle
function AHModals.ConfirmPrompt(prompt, onConfirm, onCancel)
	local Kit = Agio.Kit
	if Kit and type(Kit.ShowModal) == "function" then
		local opts = {
			severity = prompt.severity or "info",
			title = prompt.title,
			message = prompt.message,
			confirmText = BV().Text("btn_confirm"),
			cancelText = prompt.cancelText or BV().Text("guard_cancel"),
			onConfirm = onConfirm,
			onCancel = onCancel,
		}
		if Kit.ShowModal(opts) then
			return opts
		end
	end
	-- Fail-closed: without the confirmation component nothing is bought or published.
	Agio.Log("error", "ah", "confirm.unavailable", "Confirmation modal unavailable", { title = prompt.title })
	if Kit and type(Kit.Notify) == "function" then
		Kit.Notify(BV().Text("confirm_unavailable"), "error")
	end
	if onCancel then
		onCancel("unavailable")
	end
	return nil
end

--- Closes a confirmation shown by ConfirmPrompt as a cancel: its onCancel runs once, nothing is confirmed. A handle that is
--- no longer the open modal (already answered or replaced) closes nothing.
---@param handle table|nil
function AHModals.CloseConfirm(handle)
	if handle and Agio.Kit and type(Agio.Kit.CloseModal) == "function" then
		Agio.Kit.CloseModal(handle)
	end
end

--- The offer of an Ask Mode confirmation is gone: the one toast for it (the buy service shows the same text on its own
--- outcome; this covers a confirm sent for a quote that no longer exists).
function AHModals.ShowOfferGone()
	if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
		Agio.Kit.ShowRefusal(Refusal.OFFER_GONE)
	end
end

--- The window registers what must refresh after a purchase ends (the gold readout).
---@param fn fun()|nil
function AHModals.SetAfterPurchase(fn)
	afterPurchase = fn
end

function AHModals.AfterPurchase()
	if afterPurchase then
		afterPurchase()
	end
end

return AHModals
