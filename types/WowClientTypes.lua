---@meta
-- Client result tables the addon reads from the auction house and the item APIs. Hand-written from the fields the
-- addon reads and the client's documented names. A field the addon reads that is not listed here is reported by
-- LuaLS: confirm it against the client before adding it, do not add a field just to silence the report.

---@alias uiAddon string

---@class ItemKeyInfo
---@field itemName string
---@field quality integer
---@field itemLink string
---@field iconFileID integer
---@field isCommodity boolean

---@class CommoditySearchResultInfo
---@field itemID integer
---@field quantity integer
---@field unitPrice integer
---@field timeLeftSeconds number
---@field containsOwnerItem boolean
---@field containsAccountItem? boolean
---@field owners? string[]
---@field numOwnerItems? integer
---@field totalNumberOfOwners? integer

---@class ItemSearchResultInfo
---@field itemKey ItemKey
---@field auctionID integer
---@field quantity integer
---@field buyoutAmount? integer
---@field bidAmount? integer
---@field timeLeftSeconds number
---@field containsOwnerItem boolean
---@field containsAccountItem? boolean
---@field owners? string[]

---@class OwnedAuctionInfo
---@field auctionID integer
---@field itemKey ItemKey
---@field quantity integer
---@field bidAmount? integer
---@field buyoutAmount? integer
---@field status integer
---@field timeLeftSeconds number
---@field highBidder? string
---@field itemLink? string
---@field iconFileID? integer
