local Agio = _G.Agio or {}
_G.Agio = Agio

-- The client's auction mail: the subjects of its mails and the name of its sender. The patterns are built once at load
-- from the client's own format globals (a pattern is nil when its global is missing). Shared by the mailbox (Agio_Mail:
-- an auction mail that carries no invoice is recognised by its subject) and the accounting (the kind of each mail). WoW
-- Forever has no AUCTION_HOUSE text: the sender is then an optional signal, and the subject decides every mail.
local AuctionMail = {}
Agio.AuctionMail = AuctionMail

local SUBJECT = {
	expired = Agio.Strings.ClientPattern("AUCTION_EXPIRED_MAIL_SUBJECT"),
	sold = Agio.Strings.ClientPattern("AUCTION_SOLD_MAIL_SUBJECT"),
	outbid = Agio.Strings.ClientPattern("AUCTION_OUTBID_MAIL_SUBJECT"),
	removed = Agio.Strings.ClientPattern("AUCTION_REMOVED_MAIL_SUBJECT"),
	won = Agio.Strings.ClientPattern("AUCTION_WON_MAIL_SUBJECT"),
}
-- The client's name of the auction house, lower case, or nil when the client has none.
local HOUSE_LOW = Agio.Strings.ClientText("AUCTION_HOUSE")
HOUSE_LOW = HOUSE_LOW and HOUSE_LOW:lower() or nil

--- Whole-subject match of one kind of auction mail: "expired", "sold", "outbid", "removed" or "won". The capture is the
--- item name the subject carries.
---@param subject any
---@param kind string
---@return boolean matched
---@return string|nil itemName
function AuctionMail.MatchSubject(subject, kind)
	local pattern = SUBJECT[kind]
	if type(subject) ~= "string" or subject == "" or not pattern then
		return false, nil
	end
	local cap = subject:match("^" .. pattern .. "$")
	if cap then
		return true, cap
	end
	return false, nil
end

--- True when the subject is one of the client's auction mail subjects (expired, sold, outbid, removed or won).
---@param subject any
---@return boolean
function AuctionMail.IsSubject(subject)
	for kind in pairs(SUBJECT) do
		if AuctionMail.MatchSubject(subject, kind) then
			return true
		end
	end
	return false
end

--- Extra signal only: true when the sender is the client's auction house. Always false when the client has no
--- AUCTION_HOUSE text (WoW Forever). Callers must never require it: the subject decides (see IsSubject).
---@param sender any
---@return boolean
function AuctionMail.IsSender(sender)
	if type(sender) ~= "string" or sender == "" or not HOUSE_LOW then
		return false
	end
	return sender:lower():find(HOUSE_LOW, 1, true) ~= nil
end

return AuctionMail
