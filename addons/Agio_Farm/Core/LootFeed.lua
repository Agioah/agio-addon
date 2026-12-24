local Agio = _G.Agio or {}
_G.Agio = Agio

-- Loot feed (Agio.LootFeed, module Agio_Farm): the single reader of the player's own loot. Every loot event becomes one
-- complete record, announced as the event LOOT_RECORDED, and its consumer (the loot session, FarmSession.lua) reads that
-- record. No module parses a loot line. The core never listens to loot events: without this addon there is no loot feed.
-- Farmed loot is not an accounting figure: nothing of the loot is written to the core accounting.
--
-- It follows the reading of MoneyLooter, which detects the player's loot with and without fast loot:
--   * items: one record per chat line CHAT_MSG_LOOT that matches a self loot text of the client (LOOT_ITEM_SELF and its
--     variants). There is no loot-window source and no pairing: a line is never swallowed by another source;
--   * money: CHAT_MSG_MONEY. The amount is the change of the wallet (GetMoney) since the checkpoint; the checkpoint moves on
--     every money line and when a blocking interaction closes (a vendor, a mailbox, a bank, an auction house, a trade). The
--     coins of the loot money text (YOU_LOOT_MONEY, LOOT_MONEY_SPLIT) are read only when the wallet gives no change.
--   * the player's own lines: the owner of the line (the player the line belongs to, the sixth argument of the chat event)
--     must be the connected character, compared as MoneyLooter does: the part before the realm.
--
-- A record (plain data, never a name):
--   kind        "item" or "money"
--   itemKey     "item" only: the item key (Agio.ItemKey); itemId: its numeric id; link: the item link; qty: units
--   copper      "money" only: the copper of the coins
--   source      "chat" (the self loot line), "wallet" (the wallet change since the checkpoint) or "text" (the coin text)
--   context     "fishing" when the client reports a fishing catch, otherwise "chat"
--   time        the client clock (time()) when the event was read
--
-- What is NOT loot, and is never announced:
--   * crafted items (LOOT_ITEM_CREATED_SELF*): the player made them;
--   * pushed items (LOOT_ITEM_PUSHED_SELF*) while an interaction that puts items in the bags is open (a merchant, a mailbox,
--     a bank, an auction house, a trade): purchases, mail takes and auction buys are not farmed loot;
--   * battle pets (`battlepet:` links), which are not items;
--   * lines whose owner is not the connected character.
-- Each line that is not counted is logged with its reason and the shape of the line (never a name or the text).
--
-- The client listeners are registered once, at ready, and stay: while the Agio_Farm addon is loaded the feed always listens.

local LootFeed = {}
Agio.LootFeed = LootFeed

local LOG = "loot"
local EVENTS = Agio.Contracts.EVENTS
local EVENT = EVENTS.LOOT_RECORDED

-- The self loot texts, by client global name. The crafted texts come first: they can overlap with the pushed ones. The
-- multiple-quantity texts come before the single-item ones: the single-item text also matches a multiple line. Kind:
-- "looted" (a loot line), "pushed" (an item the game put in the bags) or "crafted" (an item the player created).
local ITEM_TEXTS = {
	{ name = "LOOT_ITEM_CREATED_SELF_MULTIPLE", kind = "crafted", multiple = true },
	{ name = "LOOT_ITEM_CREATED_SELF", kind = "crafted", multiple = false },
	-- Bonus roll items (the chest of a bonus roll) are loot too.
	{ name = "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE", kind = "looted", multiple = true },
	{ name = "LOOT_ITEM_BONUS_ROLL_SELF", kind = "looted", multiple = false },
	{ name = "LOOT_ITEM_SELF_MULTIPLE", kind = "looted", multiple = true },
	{ name = "LOOT_ITEM_PUSHED_SELF_MULTIPLE", kind = "pushed", multiple = true },
	{ name = "LOOT_ITEM_SELF", kind = "looted", multiple = false },
	{ name = "LOOT_ITEM_PUSHED_SELF", kind = "pushed", multiple = false },
}

-- The loot money texts, by client global name.
local MONEY_TEXTS = { "YOU_LOOT_MONEY", "LOOT_MONEY_SPLIT" }

-- Copper per coin kind, from the coin textures of the client (Interface/MoneyFrame/UI-GoldIcon and its siblings).
local COIN_UNIT = { gold = 10000, silver = 100, copper = 1 }

-- The interactions that put items in the bags or move money, by Enum.PlayerInteractionType name. A name the client does not
-- have is skipped. While one of them is open, pushed items are not counted; when one closes, the money checkpoint moves.
local BLOCKING_INTERACTIONS = {
	"Merchant", "MailInfo", "Banker", "GuildBanker", "Auctioneer", "BlackMarketAuctioneer", "TradePartner",
}

local patterns = nil
local moneyPatterns = nil
local coinSymbols = nil
local coinWords = nil
local attached = false
local tradeOpen = false
local openInteractions = {}
-- The wallet copper at the last checkpoint.
local walletMark = nil

-- Built once, on first use: the client's GlobalStrings are loaded before any addon. The texts are matched where they occur
-- in the line, as MoneyLooter does: the client's own text carries no prefix of ours to anchor on.
local function Patterns()
	if patterns then
		return patterns
	end
	patterns = {}
	for i = 1, #ITEM_TEXTS do
		local text = ITEM_TEXTS[i]
		local pattern = Agio.Strings.ClientPattern(text.name)
		if pattern then
			patterns[#patterns + 1] = { pattern = pattern, multiple = text.multiple, kind = text.kind }
		else
			Agio.Log("warn", LOG, "loot.text.missing", "Self loot text is not in the client; its lines cannot be read", {
				global = text.name,
			})
		end
	end
	return patterns
end

local function MoneyPatterns()
	if moneyPatterns then
		return moneyPatterns
	end
	moneyPatterns = {}
	for i = 1, #MONEY_TEXTS do
		local pattern = Agio.Strings.ClientPattern(MONEY_TEXTS[i])
		if pattern then
			moneyPatterns[#moneyPatterns + 1] = pattern
		end
	end
	return moneyPatterns
end

-- The coin symbols of the colour-blind text (GOLD_AMOUNT_SYMBOL and its siblings), read without a missing-text warning:
-- the symbol form is only one of the coin formats, and its globals may be absent.
local function Symbols()
	if coinSymbols then
		return coinSymbols
	end
	coinSymbols = {}
	local globals = {
		{ "GOLD_AMOUNT_SYMBOL", "gold" },
		{ "SILVER_AMOUNT_SYMBOL", "silver" },
		{ "COPPER_AMOUNT_SYMBOL", "copper" },
	}
	for i = 1, #globals do
		local symbol = _G[globals[i][1]]
		if type(symbol) == "string" and symbol ~= "" then
			coinSymbols[symbol:lower()] = COIN_UNIT[globals[i][2]]
		end
	end
	return coinSymbols
end

-- Splits a quantity suffix ("x6" or " x6") from the item link of a single-item line. Some clients lack the multiple
-- loot text (or format it differently), so the single-item text matches the whole line and the quantity travels inside
-- its %s capture after the link ("[Name]x6"): read it back instead of counting every stack as one unit.
local function SplitQuantity(captured)
	local base, qty = captured:match("^(.-)%s*[xX]%s*(%d+)$")
	if base and base ~= "" and (base:find("|Hitem:", 1, true) or (base:sub(1, 1) == "[" and base:sub(-1) == "]")) then
		return base, tonumber(qty) or 1
	end
	return captured, 1
end

--- The link, quantity and kind of a self item line, or nil.
---@param text string
---@return string|nil link
---@return number|nil qty
---@return string|nil kind "looted" | "pushed" | "crafted"
function LootFeed.ParseItemLine(text)
	local list = Patterns()
	for i = 1, #list do
		local m = list[i]
		if m.multiple then
			local link, qty = text:match(m.pattern)
			if link then
				return link, tonumber(qty) or 1, m.kind
			end
		else
			local captured = text:match(m.pattern)
			if captured then
				local link, qty = SplitQuantity(captured)
				return link, qty, m.kind
			end
		end
	end
	return nil, nil, nil
end

--- True when the text is one of the loot money lines of the client (whether or not its coins can be read).
---@param text string
---@return boolean
function LootFeed.IsLootMoneyLine(text)
	if type(text) ~= "string" then
		return false
	end
	local list = MoneyPatterns()
	for i = 1, #list do
		if text:match(list[i]) then
			return true
		end
	end
	return false
end

-- The client's amount words, one pattern per coin kind ("%d Oro" captures the amount): built once from GOLD_AMOUNT,
-- SILVER_AMOUNT and COPPER_AMOUNT. A global the client lacks gives no pattern (no warning: the words are one coin format).
local COIN_WORD_GLOBALS = {
	{ "GOLD_AMOUNT", "gold" },
	{ "SILVER_AMOUNT", "silver" },
	{ "COPPER_AMOUNT", "copper" },
}

local function CoinWordPatterns()
	if coinWords then
		return coinWords
	end
	coinWords = {}
	for i = 1, #COIN_WORD_GLOBALS do
		local name = COIN_WORD_GLOBALS[i][1]
		if type(_G[name]) == "string" and _G[name] ~= "" then
			coinWords[#coinWords + 1] = { pattern = Agio.Strings.ClientPattern(name), unit = COIN_UNIT[COIN_WORD_GLOBALS[i][2]] }
		end
	end
	return coinWords
end

-- The copper of a coin text. Each amount is followed by its coin texture ("5|TInterface\MoneyFrame\UI-GoldIcon:0|t"), or
-- by the colour-blind symbol of its kind ("5g"). Thousand separators of the client are dropped from the amount.
---@param coins string
---@return number|nil copper nil when no coin is readable
local function ParseCoins(coins)
	local total, found = 0, false
	for amount, texture in coins:gmatch("(%d[%d%.,]*)%s*|T(.-)|t") do
		local lower = texture:lower()
		local unit = nil
		for kind, value in pairs(COIN_UNIT) do
			if lower:find(kind, 1, true) then
				unit = value
			end
		end
		local value = tonumber((amount:gsub("%D", "")))
		if unit and value then
			total = total + value * unit
			found = true
		end
	end
	if not found then
		-- The words of the client's amounts: "1 Oro 2 Plata 3 Cobre" (GOLD_AMOUNT, SILVER_AMOUNT, COPPER_AMOUNT).
		local words = CoinWordPatterns()
		for i = 1, #words do
			for amount in coins:gmatch(words[i].pattern) do
				local value = tonumber((amount:gsub("%D", "")))
				if value then
					total = total + value * words[i].unit
					found = true
				end
			end
		end
	end
	if not found then
		local symbols = Symbols()
		for amount, symbol in coins:gmatch("(%d[%d%.,]*)%s*(%a+)") do
			local unit = symbols[symbol:lower()]
			local value = tonumber((amount:gsub("%D", "")))
			if unit and value then
				total = total + value * unit
				found = true
			end
		end
	end
	return found and total or nil
end

--- The copper written in a loot money line, or nil when the text is not a loot money line or its coins cannot be read.
---@param text string
---@return number|nil copper
function LootFeed.ParseMoneyLine(text)
	if type(text) ~= "string" then
		return nil
	end
	local list = MoneyPatterns()
	for i = 1, #list do
		local coins = text:match(list[i])
		if coins then
			return ParseCoins(coins)
		end
	end
	return nil
end

-- Whether a chat line owner is the connected character, compared without the realm (the part before "-"): the identity itself
-- is Agio.Characters.IsSelf's.
local function IsSelfOwner(name)
	if type(name) ~= "string" or name == "" then
		return false
	end
	local chars = Agio.Characters
	if not (chars and type(chars.IsSelf) == "function") then
		return false
	end
	return chars.IsSelf(name:match("^([^%-]+)") or name) == true
end

-- Whether a chat line belongs to the connected character: the owner of the line (the player the line belongs to) must be
-- the connected character, compared without the realm.
---@return boolean own
---@return string|nil reason "no_owner" | "unknown_player" | "other_player" when it is not
-- The line already matched one of the client's *_SELF loot texts, which only describe the player's own loot, so a missing
-- owner is accepted. Only an owner that the core identity contract says is someone else rejects the line (Forever adds a
-- surname to UnitName, so a plain name comparison would reject the player's own lines).
local function OwnerOf(owner)
	if type(owner) ~= "string" or owner == "" then
		return true, nil
	end
	if IsSelfOwner(owner) then
		return true, nil
	end
	return false, "other_player"
end

-- The shape of a line, for the log: lengths and flags only, never the text or a name.
local function LineShape(text, sender, owner)
	local isText = type(text) == "string"
	return {
		length = isText and #text or 0,
		hasItemLink = isText and text:find("|Hitem:", 1, true) ~= nil,
		hasBattlePetLink = isText and text:find("|Hbattlepet:", 1, true) ~= nil,
		senderPresent = type(sender) == "string" and sender ~= "",
		senderIsSelf = IsSelfOwner(sender),
		ownerPresent = type(owner) == "string" and owner ~= "",
		ownerIsSelf = IsSelfOwner(owner),
	}
end

-- The name of a blocking interaction for an Enum.PlayerInteractionType value, or nil.
local function InteractionName(value)
	local types = _G.Enum and _G.Enum.PlayerInteractionType
	if type(types) ~= "table" or value == nil then
		return nil
	end
	for i = 1, #BLOCKING_INTERACTIONS do
		local name = BLOCKING_INTERACTIONS[i]
		if types[name] ~= nil and types[name] == value then
			return name
		end
	end
	return nil
end

-- Why a pushed item must not count right now (the open interaction or the trade), or nil when it may count.
local function PushedBlockReason()
	if tradeOpen then
		return "trade"
	end
	for i = 1, #BLOCKING_INTERACTIONS do
		local name = BLOCKING_INTERACTIONS[i]
		if openInteractions[name] then
			return "interaction:" .. name
		end
	end
	return nil
end

local function Skip(reason, shape)
	local data = { reason = reason }
	if type(shape) == "table" then
		for k, v in pairs(shape) do
			data[k] = v
		end
	end
	Agio.Log("debug", LOG, "loot.skipped", "Loot line not counted", data)
end

-- The wallet copper now, or nil when the client has no wallet reading.
local function Wallet()
	if type(_G.GetMoney) ~= "function" then
		return nil
	end
	return tonumber(_G.GetMoney())
end

local function Checkpoint()
	walletMark = Wallet()
end

-- The context of a loot now: a fishing catch when the client reports one, otherwise a chat line.
local function CurrentContext()
	if _G.IsFishingLoot and _G.IsFishingLoot() then
		return "fishing"
	end
	return "chat"
end

-- Publishes one complete record of a loot event to the consumers.
local function Publish(record)
	record.time = (type(_G.time) == "function" and _G.time()) or 0
	if record.kind == "item" then
		record.itemId = Agio.ItemKey.ToID(record.itemKey)
	end
	Agio.Log("debug", LOG, "loot.recorded", "Loot recorded", {
		kind = record.kind,
		source = record.source,
		context = record.context,
		qty = record.qty,
		copper = record.copper,
		itemKey = record.itemKey,
	})
	Agio.Events.Emit(EVENT, record)
end

-- The item key and a readable link of a loot line's item. Forever sends some loot lines (fishing, crafting) with the plain
-- [Name] of the item instead of its link: the id is then read from the name when the client knows it
-- and the link is rebuilt with the id. nil, nil when neither gives an item.
local function ItemKeyOf(link)
	if link:find("|Hitem:", 1, true) then
		return Agio.ItemKey.Normalize(link), link
	end
	local name = link:match("^%[(.-)%]$")
	local id = name and Agio.Client.Has("GetItemInfoInstant") and Agio.Client.GetItemInfoInstant(name) or nil
	if type(id) ~= "number" or id <= 0 then
		return nil, nil
	end
	return "i:" .. tostring(math.floor(id)), "|Hitem:" .. tostring(math.floor(id)) .. "|h[" .. name .. "]|h"
end

-- The listener of CHAT_MSG_LOOT: (event, text, sender, language, channel, owner). owner is the player the line belongs to.
local function OnLootLine(_, text, sender, _, _, owner)
	if type(text) ~= "string" then
		Skip("no_text", LineShape(nil, sender, owner))
		return
	end
	local link, qty, kind = LootFeed.ParseItemLine(text)
	local shape = LineShape(text, sender, owner)
	if not link then
		Skip("no_loot_text", shape)
		if shape.ownerIsSelf then
			Agio.Log("warn", LOG, "loot.unparsed", "Own loot line matched no loot text", { kind = "item" })
		end
		return
	end
	local own, why = OwnerOf(owner)
	if not own then
		Skip(why, shape)
		return
	end
	if kind == "crafted" then
		Skip("crafted", shape)
		return
	end
	if kind == "pushed" then
		local reason = PushedBlockReason()
		if reason then
			Skip(reason, shape)
			return
		end
	end
	if link:find("battlepet:", 1, true) then
		Skip("battle_pet", shape)
		return
	end
	local itemKey, itemLink = ItemKeyOf(link)
	if not itemKey then
		Skip("no_item_key", shape)
		Agio.Log("warn", LOG, "loot.unparsed", "Own loot line has no readable item", { kind = "item" })
		return
	end
	Publish({
		kind = "item",
		itemKey = itemKey,
		link = itemLink,
		qty = qty,
		source = "chat",
		context = CurrentContext(),
	})
end

-- The listener of CHAT_MSG_MONEY. Every money line moves the checkpoint (as MoneyLooter does), so the change of the wallet
-- since the last line is the money of this line. A loot money line gives one money record: the wallet change, or, when the
-- wallet gives no change, the copper written in its coins.
local function OnMoneyLine(_, text)
	local now = Wallet()
	if not LootFeed.IsLootMoneyLine(text) then
		walletMark = now or walletMark
		return
	end
	local delta = (now and walletMark) and (now - walletMark) or 0
	local copper, source = nil, nil
	if delta > 0 then
		copper, source = delta, "wallet"
	else
		local written = LootFeed.ParseMoneyLine(text)
		if written and written > 0 then
			copper, source = written, "text"
		end
	end
	walletMark = now or walletMark
	if not copper then
		Skip("money_unreadable", { walletChanged = delta ~= 0 })
		return
	end
	Publish({ kind = "money", copper = copper, source = source, context = CurrentContext() })
end

local function OnInteractionShow(_, interactionType)
	local name = InteractionName(interactionType)
	if name then
		openInteractions[name] = true
		Agio.Log("debug", LOG, "loot.interaction.open", "Interaction open: pushed items are not counted", { interaction = name })
	end
end

local function OnInteractionHide(_, interactionType)
	local name = InteractionName(interactionType)
	if name then
		openInteractions[name] = nil
		Checkpoint()
		Agio.Log("debug", LOG, "loot.interaction.closed", "Interaction closed: money checkpoint moved", { interaction = name })
	end
end

local function OnTradeShow()
	tradeOpen = true
end

local function OnTradeClosed()
	tradeOpen = false
end

--- Registers the client listeners once; they stay. They only announce records and track the interactions, and the consumer
--- (the loot session) decides what to do with them. Runs at ready (see the end of this file): while the Agio_Farm addon is
--- loaded the feed always listens. Idempotent.
function LootFeed.Attach()
	if attached then
		return
	end
	attached = true
	Checkpoint()
	Agio.Events.RegisterWoWEvent("CHAT_MSG_LOOT", OnLootLine)
	Agio.Events.RegisterWoWEvent("CHAT_MSG_MONEY", OnMoneyLine)
	Agio.Events.RegisterWoWEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", OnInteractionShow)
	Agio.Events.RegisterWoWEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", OnInteractionHide)
	Agio.Events.RegisterWoWEvent("TRADE_SHOW", OnTradeShow)
	Agio.Events.RegisterWoWEvent("TRADE_CLOSED", OnTradeClosed)
	Agio.Log("info", LOG, "loot.feed.attached", "Loot feed listening to the player's own loot")
end

--- True when the client listeners are registered (from ready on, while the Agio_Farm addon is loaded).
---@return boolean
function LootFeed.IsAttached()
	return attached
end

--- Offline tests: forgets the cached texts, the interaction state and the money checkpoint (the listeners stay
--- registered, as the client's do).
function LootFeed.ResetForTests()
	patterns = nil
	moneyPatterns = nil
	coinSymbols = nil
	coinWords = nil
	tradeOpen = false
	openInteractions = {}
	walletMark = nil
end

Agio.OnReady(LootFeed.Attach)

return LootFeed
