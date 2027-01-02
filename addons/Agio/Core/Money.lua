local Agio = _G.Agio or {}
_G.Agio = Agio

local Money = {}
Agio.Money = Money

local COPPER_PER_SILVER = 100
local COPPER_PER_GOLD = 10000
-- Auction House consignment cut, in percent, of the player's own faction house and of the neutral house (Blackwater).
-- Defined once here: every module reads the cut through Money.CutPctFor / Money.CurrentCutPct, never its own number.
local FACTION_CUT_PCT = 5
local NEUTRAL_CUT_PCT = 15

-- The largest amount a character holds or sends: 2^31 - 1 copper, which is 214748g 36s 47c.
Money.MAX_COPPER = 2147483647
-- The most gold a gold field holds, in whole gold (214748).
Money.MAX_GOLD = math.floor(Money.MAX_COPPER / COPPER_PER_GOLD)
-- Silver and copper fields hold 0-99.
Money.MAX_SUBUNIT = 99
-- The thousands separator of every money text (Money.Format, the money inputs). Not a literal anywhere else.
Money.THOUSANDS_SEPARATOR = "."

-- The colour and the unit letter of each coin, defined once here. Keys are "gold", "silver" and "copper". The colours are
-- the prototype's .money .gc, .sc and .cc (design/prototype/app.css). Only the unit letter takes the coin colour: the digits
-- keep the colour of the text they sit in (Money.Format, Money.FormatCompact). Window code reuses them for its own money
-- fields.
Money.COLORS = {
	gold = "|cffe5c158",
	silver = "|cffb8bcc4",
	copper = "|cffc98b5a",
}
-- The minus sign of a negative amount, as in the prototype's money() (U+2212).
local MINUS = "\226\136\146"
-- Noche's good and bad tokens, used when the theme cannot be read (the offline tests, a load before the theme).
local FALLBACK_SIGN_COLORS = { positive = "|cff6cd49a", negative = "|cfff07a7a" }
Money.LETTERS = {
	gold = "g",
	silver = "s",
	copper = "c",
}

---@param copper number
---@return number, number, number
function Money.ToParts(copper)
	local abs = math.floor(math.abs(tonumber(copper) or 0) + 0.5)
	local g = math.floor(abs / COPPER_PER_GOLD)
	local s = math.floor((abs % COPPER_PER_GOLD) / COPPER_PER_SILVER)
	local c = abs % COPPER_PER_SILVER
	return g, s, c
end

---@param g number|nil
---@param s number|nil
---@param c number|nil
---@return number
function Money.FromParts(g, s, c)
	local gg = math.max(0, math.floor(tonumber(g) or 0))
	local ss = math.max(0, math.floor(tonumber(s) or 0))
	local cc = math.max(0, math.floor(tonumber(c) or 0))
	return (gg * COPPER_PER_GOLD) + (ss * COPPER_PER_SILVER) + cc
end

--- The cut of one house in percent: 15 for the neutral house, 5 for a faction house (horde, alliance) or no house.
---@param houseKind string|nil "neutral" | "faction" | "horde" | "alliance" | nil
---@return number
function Money.CutPctFor(houseKind)
	if houseKind == "neutral" then
		return NEUTRAL_CUT_PCT
	end
	return FACTION_CUT_PCT
end

--- The cut of the house that is open now (Agio.AH.GetOpenHouse): the neutral rate in the neutral house, the faction rate
--- in the player's own house, and the faction rate while the Auction House is closed.
---@return number
function Money.CurrentCutPct()
	local AH = Agio.AH
	local house = nil
	if AH and type(AH.GetOpenHouse) == "function" then
		house = AH.GetOpenHouse()
	end
	return Money.CutPctFor(house)
end

-- Exact 1-copper Auction House consignment cut (strict floor).
---@param copper number
---@param cutPct number|nil percent of the sale kept by the AH (default: Money.CurrentCutPct())
---@return number
function Money.CutAmount(copper, cutPct)
	local val = math.floor(tonumber(copper) or 0)
	if val <= 0 then
		return 0
	end
	local pct = tonumber(cutPct)
	if pct == nil then
		pct = Money.CurrentCutPct()
	end
	pct = math.max(0, math.min(100, pct))
	return math.floor((val * pct) / 100)
end

-- Exact 1-copper net value after the Auction House consignment cut (price - floor(price * pct / 100)).
-- 1-19c at 5 % -> cut = 0, net = 100 %; 20c at 5 % -> cut = 1, net = 19c.
---@param copper number
---@param cutPct number|nil percent of the sale kept by the AH (default: Money.CurrentCutPct())
---@return number
function Money.NetAfterCut(copper, cutPct)
	local val = math.floor(tonumber(copper) or 0)
	if val <= 0 then
		return 0
	end
	return math.max(0, val - Money.CutAmount(val, cutPct))
end

--- What a posting of `qty` units at `unitPrice` leaves after the cut, and the cut. A unit price whose own cut does not reach
--- 1 copper (under 20c at 5 %) pays none, however many units are sold; any other posting pays the cut of its total.
---@param unitPrice number
---@param qty number|nil
---@param cutPct number|nil percent of the sale kept by the AH (default: Money.CurrentCutPct())
---@return number net
---@return number cut
function Money.PostingNet(unitPrice, qty, cutPct)
	local unit = math.max(0, math.floor(tonumber(unitPrice) or 0))
	local total = unit * math.max(1, math.floor(tonumber(qty) or 1))
	local cut = Money.CutAmount(unit, cutPct) > 0 and Money.CutAmount(total, cutPct) or 0
	return total - cut, cut
end

--- Break-even sale price: the smallest whole-copper price whose net after the cut covers `cost`. The cut is the strict
--- floor of Money.CutAmount, so the answer is searched from the estimate ceil(cost / (1 - pct / 100)): at 15 % that is
--- cost * 1.1765 rounded up, and the search can step one copper below it. nil when no price covers the cost (100 %).
---@param cost number copper paid for the item
---@param cutPct number|nil percent of the sale kept by the AH (default: Money.CurrentCutPct())
---@return number|nil copper
function Money.BreakEven(cost, cutPct)
	local target = math.floor(tonumber(cost) or 0)
	if target <= 0 then
		return 0
	end
	local pct = tonumber(cutPct)
	if pct == nil then
		pct = Money.CurrentCutPct()
	end
	pct = math.max(0, math.min(100, pct))
	if pct >= 100 then
		return nil
	end
	local price = math.ceil((target * 100) / (100 - pct))
	while price > 0 and Money.NetAfterCut(price - 1, pct) >= target do
		price = price - 1
	end
	while Money.NetAfterCut(price, pct) < target do
		price = price + 1
	end
	return price
end

--- The colour code of a signed value, from the theme's good (positive) or bad (negative) token of the active variation.
--- A widget that colours the whole value itself must pass `plain`, because a colour code inside the text wins over it.
---@param positive boolean
---@return string
function Money.SignColor(positive)
	local theme = Agio.Theme
	if theme and type(theme.Get) == "function" then
		local called, r, g, b = Agio.SafeCall("money", "signColor", theme.Get, positive and "good" or "bad")
		if called and type(r) == "number" and type(g) == "number" and type(b) == "number" then
			return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
		end
	end
	return positive and FALLBACK_SIGN_COLORS.positive or FALLBACK_SIGN_COLORS.negative
end

-- The unit letter of a coin, in the coin's colour (the digits before it keep the colour of their text). Bare when `plain`.
---@param kind string "gold" | "silver" | "copper"
---@param plain boolean|nil
---@return string
local function Unit(kind, plain)
	if plain then
		return Money.LETTERS[kind]
	end
	return Money.COLORS[kind] .. Money.LETTERS[kind] .. "|r"
end

-- The sign of an amount: "+" when `showSign` is set and the amount is positive, the minus sign when it is negative, and
-- nothing for zero. A signed amount takes the good or bad colour of its sign (the prototype's .money.g and .money.b).
---@param n number
---@param showSign boolean|nil
---@return string sign
---@return string|nil colour
local function SignOf(n, showSign)
	if n < 0 then
		return MINUS, showSign and Money.SignColor(false) or nil
	end
	if showSign and n > 0 then
		return "+", Money.SignColor(true)
	end
	return "", nil
end

-- The amounts of a money text, one piece per coin shown: { digits, kind }. The sign and its colour go in front of the first
-- piece, so a signed value reads in one colour (the digits and the sign) with the coin letters in theirs.
---@param pieces table[]
---@param sign string
---@param colour string|nil
---@param plain boolean|nil
---@return string
local function Join(pieces, sign, colour, plain)
	local out = {}
	for i = 1, #pieces do
		local digits = pieces[i][1]
		if i == 1 then
			digits = sign .. digits
		end
		-- A signed amount reads in one colour: every piece's digits take it, only the unit letters keep their coin colour.
		if colour and not plain then
			digits = colour .. digits .. "|r"
		end
		out[i] = digits .. Unit(pieces[i][2], plain)
	end
	return table.concat(out, " ")
end

-- Whole number with the thousands separator: 1000000 -> "1.000.000".
---@param n number non-negative whole number
---@return string
function Money.GroupThousands(n)
	local digits = tostring(n)
	local out = ""
	while #digits > 3 do
		out = Money.THOUSANDS_SEPARATOR .. digits:sub(-3) .. out
		digits = digits:sub(1, -4)
	end
	return digits .. out
end

-- Copper clamped to what can be typed or sent: never below 0, never above Money.MAX_COPPER, and never above maxCopper
-- when a window gives one (the mail panel passes what the character can send after the postage).
---@param copper number
---@param maxCopper number|nil
---@return number
function Money.ClampCopper(copper, maxCopper)
	local cap = math.min(Money.MAX_COPPER, tonumber(maxCopper) or Money.MAX_COPPER)
	local n = math.floor(tonumber(copper) or 0)
	return math.max(0, math.min(n, cap))
end

-- What a money field holds for the text the player typed or pasted. Only the digits count: separators (typed or
-- pasted, "12.345") and every other character are dropped, so the value never depends on how the text was entered.
-- The value is clamped to maxValue (Money.MAX_COPPER when none is given). shown is the text the field displays: the
-- value grouped with Money.THOUSANDS_SEPARATOR, or "" when the text has no digit.
---@param text string
---@param maxValue number|nil
---@return number value whole number, 0 when there is no digit
---@return string shown
function Money.ReadTypedAmount(text, maxValue)
	local digits = (tostring(text or ""):gsub("%D", ""))
	if digits == "" then
		return 0, ""
	end
	local cap = tonumber(maxValue) or Money.MAX_COPPER
	local value = math.floor(math.min(tonumber(digits) or 0, cap))
	return value, Money.GroupThousands(value)
end

-- How many digits a text holds. Used to keep the caret on its digits while a typed number is grouped or clamped.
---@param text string
---@return number
function Money.CountDigits(text)
	local _, n = tostring(text or ""):gsub("%d", "")
	return n
end

-- The caret position in `shown` that keeps `digitsAfter` digits after it, so the caret follows its digits when the
-- separators are re-applied. Where several positions qualify (next to a separator) the leftmost one is taken, so a
-- Backspace that removes a digit never gets stuck on a separator.
---@param shown string
---@param digitsAfter number
---@return number caret 0-based, the number of characters before the caret
function Money.CaretAfterDigits(shown, digitsAfter)
	local best = #shown
	local right = 0
	for c = #shown, 0, -1 do
		if right == digitsAfter then
			best = c
		end
		if c >= 1 and shown:sub(c, c):find("%d") then
			right = right + 1
		end
	end
	return best
end

--- The full amount: gold, silver and copper, the lower coins with two digits once a higher coin is shown ("1g 05s 00c").
--- Digits keep the colour of their text; each unit letter takes its coin colour. A negative amount has the minus sign; with
--- `showSign` a positive one has a plus, and a signed amount is in the good (plus) or bad (minus) colour.
---@param copper number
---@param showSign boolean|nil
---@param plain boolean|nil  true for plain text without colour codes
---@return string
function Money.Format(copper, showSign, plain)
	local n = tonumber(copper) or 0
	local g, s, c = Money.ToParts(n)
	local sign, colour = "", nil
	if g + s + c > 0 then
		sign, colour = SignOf(n, showSign)
	end

	local pieces
	if g > 0 then
		pieces = { { Money.GroupThousands(g), "gold" }, { string.format("%02d", s), "silver" }, { string.format("%02d", c), "copper" } }
	elseif s > 0 then
		pieces = { { tostring(s), "silver" }, { string.format("%02d", c), "copper" } }
	else
		pieces = { { tostring(c), "copper" } }
	end
	return Join(pieces, sign, colour, plain)
end

--- Compact money for listings and tight labels: the two highest units, with the copper dropped when gold is shown.
--- Gold below one thousand: silver always follows with two digits ("12g 40s", "22g 00s", "1g 05s"). Gold of one thousand or
--- more: the gold alone ("1.000.000g"), as the prototype's money(). Silver and copper: "40s 5c" (exact silver:
--- "40s"). Copper only: "5c". Gold is grouped by thousands: 1000000 gold -> "1.000.000g". Coloured like Money.Format.
---@param copper number|nil copper amount; nil or a non-number is shown as "0c"
---@param showSign boolean|nil  a positive amount gets a "+" in the good colour; a negative one is in the bad colour then
---@param plain boolean|nil     true for plain text without colour codes
---@return string
function Money.FormatCompact(copper, showSign, plain)
	local n = tonumber(copper) or 0
	local g, s, c = Money.ToParts(n)
	-- A value that rounds to 0 copper (e.g. -0.4) is shown without a sign.
	local sign, colour = "", nil
	if g + s + c > 0 then
		sign, colour = SignOf(n, showSign)
	end

	local pieces
	if g > 0 then
		pieces = { { Money.GroupThousands(g), "gold" } }
		if g < 1000 then
			pieces[2] = { string.format("%02d", s), "silver" }
		end
	elseif s > 0 then
		pieces = { { tostring(s), "silver" } }
		if c > 0 then
			pieces[2] = { tostring(c), "copper" }
		end
	else
		pieces = { { tostring(c), "copper" } }
	end
	return Join(pieces, sign, colour, plain)
end

--- Gold only, grouped, for a short space (285g, 1,234g): the silver and the copper are left out.
---@param copper number
---@param plain boolean|nil no colour codes
---@return string
function Money.FormatGold(copper, plain)
	local g = Money.ToParts(tonumber(copper) or 0)
	return Money.GroupThousands(g) .. Unit("gold", plain)
end

--- Money the player carries right now, in copper (gold + silver + copper). Returns 0 when the
--- client cannot be read, so a caller can treat "unknown" as "do not warn".
---@return number
function Money.PlayerCopper()
	local getter = _G.GetMoney
	if type(getter) ~= "function" then
		return 0
	end
	local ok, money = Agio.SafeCall("money", "playerCopper", getter)
	if not ok or type(_G.issecretvalue) == "function" and _G.issecretvalue(money) then
		return 0
	end
	local n = tonumber(money)
	if not n or n < 0 then
		return 0
	end
	return n
end

--- True when the player carries at least `copper`, with the copper the player carries (nil when the client cannot tell).
--- A balance that cannot be read is never a refusal: the answer is true, so a purchase is not blocked on a guess.
---@param copper number
---@return boolean enough
---@return number|nil have
function Money.CanAfford(copper)
	local getter = _G.GetMoney
	if type(getter) ~= "function" then
		return true, nil
	end
	local ok, money = Agio.SafeCall("money", "canAfford", getter)
	if not ok or (type(_G.issecretvalue) == "function" and _G.issecretvalue(money)) then
		return true, nil
	end
	local have = tonumber(money)
	if not have or have < 0 then
		return true, nil
	end
	return have >= (tonumber(copper) or 0), have
end
