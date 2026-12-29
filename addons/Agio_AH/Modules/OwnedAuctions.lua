-- Pure rules for the player's own auctions ("Mis subastas" tab).
-- Sale status, filtering (Todas | Activas | Vendidas) and the net gold in transit to the mailbox.
-- No frame or WoW API dependencies (tests/owned_auctions.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local OwnedAuctions = {}
Agio.MODULES.OwnedAuctions = OwnedAuctions

-- Auction sale status: 0 = active, 1 = sold with the payment pending in the mailbox.
local SALE_STATUS_ACTIVE = 0
local SALE_STATUS_SOLD = 1

--- Numeric sale status of an owned auction row.
--- Accepts `saleStatus` (3.3.5a field name) and falls back to the C_AuctionHouse `status` field.
---@param row table|nil
---@return number
function OwnedAuctions.SaleStatus(row)
	if type(row) ~= "table" then
		return SALE_STATUS_ACTIVE
	end
	local raw = row.saleStatus
	if raw == nil then
		raw = row.status
	end
	local n = tonumber(raw)
	if not n then
		return SALE_STATUS_ACTIVE
	end
	return n
end

---@param row table|nil
---@return boolean
function OwnedAuctions.IsSold(row)
	return OwnedAuctions.SaleStatus(row) == SALE_STATUS_SOLD
end

---@param row table|nil
---@return boolean
function OwnedAuctions.IsActive(row)
	return OwnedAuctions.SaleStatus(row) == SALE_STATUS_ACTIVE
end

--- Gross gold of the sale before the auction house cut.
--- On 3.3.5a the owned-auction buyout is the TOTAL price of the stack, so `totalPrice` wins
--- when present; legacy rows with only `unitPrice` keep the unit price x quantity fallback.
---@param row table|nil
---@return number
function OwnedAuctions.Gross(row)
	if type(row) ~= "table" then
		return 0
	end
	local total = tonumber(row.totalPrice)
	if total and total >= 0 then
		return math.floor(total)
	end
	local unit = math.max(0, tonumber(row.unitPrice) or 0)
	local qty = math.max(0, tonumber(row.qty) or 1)
	return unit * qty
end

--- Unit price of an owned auction row. Never multiplied by the quantity: the grid shows the
--- stack total in "TU PRECIO" and this per-unit figure in "UNITARIO".
---@param row table|nil
---@return number
function OwnedAuctions.UnitPrice(row)
	if type(row) ~= "table" then
		return 0
	end
	local explicit = tonumber(row.unitPrice)
	if explicit and explicit >= 0 then
		return math.floor(explicit)
	end
	local qty = math.max(1, math.floor(tonumber(row.qty) or 1))
	return math.floor(OwnedAuctions.Gross(row) / qty)
end

-- Alpha of the row content for sold auctions: subtly dimmed but never turned into WoW's dead
-- grey, so the quality colour and the icon stay readable. Status text ("Vendido"/"En camino")
-- always stays at alpha 1.
OwnedAuctions.SOLD_CONTENT_ALPHA = 0.65

---@param row table|nil
---@return number
function OwnedAuctions.ContentAlpha(row)
	return OwnedAuctions.IsSold(row) and OwnedAuctions.SOLD_CONTENT_ALPHA or 1
end

---@param row table|nil
---@return number
function OwnedAuctions.HighlightAlpha(row)
	return 1
end

--- Net gold the player receives from a sold auction, after the consignment cut: the cut of the house that is open now
--- (Agio.Money.NetAfterCut, read live; 5 % while the Auction House is closed).
---@param row table|nil
---@return number
function OwnedAuctions.Net(row)
	local gross = OwnedAuctions.Gross(row)
	if gross <= 0 then
		return 0
	end
	return Agio.Money.NetAfterCut(gross)
end

--- Total net gold in transit: only the sold rows count, never the active listings.
---@param rows table[]|nil
---@return number copper
function OwnedAuctions.InTransitTotal(rows)
	local list = type(rows) == "table" and rows or {}
	local total = 0
	for i = 1, #list do
		if OwnedAuctions.IsSold(list[i]) then
			total = total + OwnedAuctions.Net(list[i])
		end
	end
	return total
end

--- Value of one listing in copper: quantity x unit price. A stack's unit price is its total buyout divided by its
--- quantity (never rounded), so the product is the stack buyout for commodities and item auctions alike. A row with
--- no stack total uses its unit price x quantity (legacy rows). Floored once, at the end.
---@param row table|nil
---@return number
function OwnedAuctions.ListedValue(row)
	if type(row) ~= "table" then
		return 0
	end
	local qty = math.max(1, tonumber(row.qty) or 1)
	local total = tonumber(row.totalPrice)
	if total and total >= 0 then
		-- qty x (total / qty) is exactly total: return it whole, so a float rounding never drops a copper.
		return math.floor(total)
	end
	local unit = math.max(0, tonumber(row.unitPrice) or 0)
	return math.floor(qty * unit)
end

--- Total value of the active (unsold) own listings: the sum of ListedValue over the rows that are still for sale.
--- Sold rows (in transit to the mailbox) are never counted here. The input list is never mutated.
---@param rows table[]|nil
---@return number copper
function OwnedAuctions.ActiveListedTotal(rows)
	local list = type(rows) == "table" and rows or {}
	local total = 0
	for i = 1, #list do
		if OwnedAuctions.IsActive(list[i]) then
			total = total + OwnedAuctions.ListedValue(list[i])
		end
	end
	return total
end

--- @param rows table[]|nil
--- @param filter string|nil "all" | "active" | "sold"
--- @return table[] filtered rows (new table, the input is never mutated)
function OwnedAuctions.Filter(rows, filter)
	local list = type(rows) == "table" and rows or {}
	local out = {}
	local key = tostring(filter or "all")
	for i = 1, #list do
		local row = list[i]
		local keep
		if key == "active" then
			keep = not OwnedAuctions.IsSold(row)
		elseif key == "sold" then
			keep = OwnedAuctions.IsSold(row)
		else
			keep = true
		end
		if keep then
			out[#out + 1] = row
		end
	end
	return out
end

--- @param rows table[]|nil
--- @return number active, number sold, number total
function OwnedAuctions.Counts(rows)
	local list = type(rows) == "table" and rows or {}
	local active, sold = 0, 0
	for i = 1, #list do
		if OwnedAuctions.IsSold(list[i]) then
			sold = sold + 1
		else
			active = active + 1
		end
	end
	return active, sold, #list
end

-- The system message of a sale, built once at load from the client's own ERR_AUCTION_SOLD_S (nil when it is missing).
local SOLD_PATTERN = Agio.Strings.ClientPattern("ERR_AUCTION_SOLD_S")

--- True for the system message the server sends when one of the player's auctions sells ("A buyer has been found for your
--- auction of [item]."). It is the only signal of a sale: the server does not push the owned list by itself.
--- The text is the client's own ERR_AUCTION_SOLD_S, in the client's language.
---@param msg any
---@return boolean
function OwnedAuctions.IsSoldMessage(msg)
	if not SOLD_PATTERN or type(msg) ~= "string" or (Agio.AH and Agio.AH.Api and Agio.AH.Api.IsSecret and Agio.AH.Api.IsSecret(msg)) then
		return false
	end
	return msg:find(SOLD_PATTERN) ~= nil
end

--- The item named by a sale message ("[item]" as the client wrote it), or nil when the message is not a sale.
---@param msg any
---@return string|nil
function OwnedAuctions.SoldItemName(msg)
	if not OwnedAuctions.IsSoldMessage(msg) then
		return nil
	end
	return (msg:match(SOLD_PATTERN))
end

-- Every sale notice is written to the log, whatever window is open: the server's owned list may already have dropped a
-- sold auction, and its gold reaches accounting only when the mail is collected, so the notice is the one record that
-- the sale happened at this time. `session` counts the notices since the last load.
local saleNotices = 0
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("CHAT_MSG_SYSTEM", function(_, msg)
		local item = OwnedAuctions.SoldItemName(msg)
		if not item then
			return
		end
		saleNotices = saleNotices + 1
		Agio.Log("info", "ah.sale", "sale.notice", "An auction sold: the server sent its sale notice", {
			item = item,
			session = saleNotices,
		})
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_AUCTION_SOLD", { name = item })
		end
	end)
end

return OwnedAuctions
