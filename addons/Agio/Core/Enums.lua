-- Shared enumerations. Every state, mode, refusal reason and action is a value here, never a literal at the call site.
-- Values are readable strings so logs and tests stay legible (lowercase for refusals: they double as i18n keys). Core layer: no dependencies, no runtime logic.
local Agio = _G.Agio or {}
_G.Agio = Agio

---@class TWEnums
local Enums = {}
Agio.Enums = Enums

---@enum TWBuyMode
Enums.BuyMode = {
	ASK = "ASK",
	GOBLIN = "GOBLIN",
	SNIPER = "SNIPER",
}

---@enum TWBuyButtonState
Enums.BuyButtonState = {
	IDLE = "IDLE",
	PENDING_CONFIRM = "PENDING_CONFIRM",
	IN_FLIGHT = "IN_FLIGHT",
}

-- Values are the keys of the `ahnotice` i18n namespace, so a refusal can be shown with Kit.ShowRefusal(value).
---@enum TWPurchaseRefusal
Enums.PurchaseRefusal = {
	THROTTLED = "throttled",
	BUSY = "busy",
	CALL_FAILED = "call_failed",
	ABORTED = "aborted",
	UNCONFIRMED = "unconfirmed",
	GAME_ERROR = "game_error",
	FAILED = "failed",
	PRICE_CHANGED = "price_changed",
	UNAVAILABLE = "unavailable",
	INDEX_DESYNC = "index_desync",
	OFFER_GONE = "offer_gone",
	CANCELLED = "cancelled",
	AH_CLOSED = "ah_closed",
	-- The window is in browse mode (Ver subasta, no Auction House open): the action is never sent (see AuctionGate).
	BROWSING = "browsing",
	-- A commodity quote covered fewer units than requested, or fresh results no longer cover it: nothing is confirmed.
	QUANTITY_CHANGED = "quantity_changed",
	-- The client does not expose the auction API required for the action.
	API_MISSING = "api_missing",
	-- The player does not carry the total of the purchase: nothing is sent (its text key is buy_not_enough_gold).
	NOT_ENOUGH_GOLD = "not_enough_gold",
	-- The client dropped a purchase because its message queue was full (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED).
	DROPPED = "dropped",
	-- The client blocked the addon's own purchase call (ADDON_ACTION_BLOCKED for Agio): nothing was bought. Its text key
	-- is buy_blocked (as NOT_ENOUGH_GOLD's is buy_not_enough_gold).
	BLOCKED = "blocked",
	-- A parked request that a newer player action replaced (never shown as a toast).
	REPLACED = "replaced",
	-- A commodity confirm with no ready quote for its item and quantity: nothing is sent and the pending quote, if any, is
	-- left as it is (its text key is no_quote).
	NO_QUOTE = "no_quote",
	-- A confirmation whose live quote is no longer active: nothing is sent, and the item is checked live again.
	STALE_QUOTE = "stale_quote",
	-- A non-commodity live row could not be confirmed because search results are incomplete or unavailable.
	ROW_UNCONFIRMED = "row_unconfirmed",
}

-- The refusals of a posting or of cancelling an owned auction. Values are keys of the `ahnotice` namespace too, so each one
-- is shown with Kit.ShowRefusal(value).
---@enum TWPostRefusal
Enums.PostRefusal = {
	-- The bag slot no longer holds the item that was posted or confirmed (another item, or fewer units): nothing is sent.
	SLOT_CHANGED = "post_slot_changed",
	-- The bag slot now holds fewer units than the held posting requested: nothing is sent.
	POST_FEWER_UNITS = "post_fewer_units",
	-- The bag no longer holds the item that the Sell list selected: nothing is posted.
	ITEM_GONE = "item_gone",
	-- The client refused the cancellation call of an owned auction: nothing was cancelled.
	CANCEL_FAILED = "cancel_failed",
	-- The client blocked the addon's own posting call (ADDON_ACTION_BLOCKED for Agio): nothing was posted.
	POST_BLOCKED = "post_blocked",
	-- The client blocked the addon's own cancellation call (ADDON_ACTION_BLOCKED for Agio): nothing was cancelled.
	CANCEL_BLOCKED = "cancel_blocked",
}

---@enum TWRefreshState
Enums.RefreshState = {
	IDLE = "IDLE",
	BUSY = "BUSY",
	FULL_SCAN = "FULL_SCAN",
}

---@enum TWRefreshSource
Enums.RefreshSource = {
	BUTTON = "BUTTON",
	HOTKEY = "HOTKEY",
}

---@enum TWRowClickAction
Enums.RowClickAction = {
	SELECT = "SELECT",
	RADAR = "RADAR",
	NONE = "NONE",
}

---@enum TWSaleStatus
Enums.SaleStatus = {
	ACTIVE = "ACTIVE",
	SOLD = "SOLD",
}

-- Values are lowercase: they double as the keys of the `ahnotice` i18n namespace (QTY_REQUIRED) and as log reasons.
---@enum TWBuyValidation
Enums.BuyValidation = {
	OK = "ok",
	EMPTY = "empty",
	OVER = "over",
	UNAVAILABLE = "unavailable",
	STACK_EXCEEDS = "stack_exceeds",
	QTY_REQUIRED = "qty_required",
	-- Stacks mode, and the item's stack size is not known yet: nothing is bought (the client answers in a moment).
	STACK_UNKNOWN = "stack_unknown",
}

-- How a purchase is confirmed before anything is sent: not at all (Quick without a warning, a Sniper lot under the ceiling),
-- by the Ask Mode modal (PROMPT), or by the row's Confirmar click when a warning applies under Quick (GUARD).
---@enum TWBuyConfirm
Enums.BuyConfirm = {
	NONE = "NONE",
	PROMPT = "PROMPT",
	GUARD = "GUARD",
}

-- Kinds of a configuration field (see TWConfigField in Types.lua).
---@enum TWConfigKind
Enums.ConfigKind = {
	BOOLEAN = "BOOLEAN",
	NUMBER = "NUMBER",
	STRING = "STRING",
	TABLE = "TABLE",
}

-- Configuration pages: one per module of the configuration window. STATE marks persisted data that is not a preference.
---@enum TWConfigPage
Enums.ConfigPage = {
	AH = "AH",
	TOOLTIPS = "TOOLTIPS",
	MAIL = "MAIL",
	PROFESSIONS = "PROFESSIONS",
	ACCOUNTING = "ACCOUNTING",
	-- The arbitrage window (Agio_Deals): its grid columns.
	DEALS = "DEALS",
	UI = "UI",
	DATA = "DATA",
	GAME = "GAME",
	-- The loot session page (Agio_Farm preferences).
	FARM = "FARM",
	STATE = "STATE",
}

-- Loot session (Agio_Farm): the states, the value modes and the source of a unit value.
---@enum TWFarmState
Enums.FarmState = {
	IDLE = "idle",
	RUNNING = "running",
	PAUSED = "paused",
}

---@enum TWFarmValueMode
Enums.FarmValueMode = {
	BEST = "best",
	AUCTION = "auction",
	VENDOR = "vendor",
}

---@enum TWFarmSource
Enums.FarmSource = {
	AUCTION = "auction",
	DISENCHANT = "disenchant",
	VENDOR = "vendor",
}
