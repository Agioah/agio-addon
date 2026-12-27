-- MailApi: the one wrapper of the client's mail and bag functions the mail module uses, as an injectable table. MailFSM
-- (and the offline tests, by overriding fields) reads it through MailFSM._api; nothing else in the module calls these
-- client functions directly. Every field guards its client function, so a build without it is a no-op or a nil/0 read.
--
-- The Forever API dump types none of the inbox and send functions (they exist only as global names, see
-- docs/18-lua-ls-types-and-api-reference.md in the knowledge base), so the shapes below are the ones this module relies on
-- and must be verified in game: GetInboxHeaderInfo(index) returns packageIcon, stationeryIcon, sender, subject, money, CODAmount,
-- daysLeft, hasItem, wasRead, wasReturned, textCreated, canReply, isGM; GetInboxItem(index, slot) returns name, itemID,
-- texture, count, quality, canUse.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

---@class TWMailApi
---@field GetInboxNumItems fun(): integer, integer
---@field GetInboxHeaderInfo fun(index: integer): any
---@field GetInboxInvoiceInfo fun(index: integer): any
---@field TakeInboxMoney fun(index: integer)
---@field AutoLootMailItem fun(index: integer)
---@field GetInboxText fun(index: integer): any
---@field GetInboxItem fun(index: integer, slot: integer): any
---@field GetInboxItemLink fun(index: integer, slot: integer): string|nil
---@field TakeInboxItem fun(index: integer, slot: integer)
---@field DeleteInboxItem fun(index: integer)
---@field SetSendMailMoney fun(copper: integer)
---@field GetSendMailPrice fun(): integer|nil
---@field CheckInbox fun()
---@field CanCheckInbox fun(): boolean, number
---@field IsCommandPending fun(): boolean
---@field SetOpeningAll fun(on: boolean)
---@field ClearSendMail fun()
---@field ClickSendMailItemButton fun(slotIndex: integer)
---@field SendMail fun(dest: string, subject: string, body: string)
---@field GetContainerNumSlots fun(bag: integer): integer
---@field GetContainerNumFreeSlots fun(bag: integer): integer
---@field PickupContainerItem fun(bag: integer, slot: integer)
---@field GetItemInfo fun(item: string|integer): any
---@field After fun(delay: number, fn: function)
---@field GetTime fun(): number
local MailApi = {}
Agio.MODULES.MailApi = MailApi

local function MakeDefault()
	return {
		GetInboxNumItems = function()
			if type(_G.GetInboxNumItems) ~= "function" then
				return 0, 0
			end
			return _G.GetInboxNumItems()
		end,
		GetInboxHeaderInfo = function(index)
			if type(_G.GetInboxHeaderInfo) == "function" then
				return _G.GetInboxHeaderInfo(index)
			end
			return nil
		end,
		GetInboxInvoiceInfo = function(index)
			if type(_G.GetInboxInvoiceInfo) == "function" then
				return _G.GetInboxInvoiceInfo(index)
			end
			return nil
		end,
		TakeInboxMoney = function(index)
			if type(_G.TakeInboxMoney) == "function" then
				_G.TakeInboxMoney(index)
			end
		end,
		AutoLootMailItem = function(index)
			if type(_G.AutoLootMailItem) == "function" then
				_G.AutoLootMailItem(index)
			end
		end,
		GetInboxText = function(index)
			if type(_G.GetInboxText) == "function" then
				return _G.GetInboxText(index)
			end
			return nil
		end,
		GetInboxItem = function(index, slot)
			if type(_G.GetInboxItem) == "function" then
				return _G.GetInboxItem(index, slot)
			end
			return nil
		end,
		GetInboxItemLink = function(index, slot)
			if type(_G.GetInboxItemLink) == "function" then
				return _G.GetInboxItemLink(index, slot)
			end
			return nil
		end,
		TakeInboxItem = function(index, slot)
			if type(_G.TakeInboxItem) == "function" then
				_G.TakeInboxItem(index, slot)
			end
		end,
		DeleteInboxItem = function(index)
			if type(_G.DeleteInboxItem) == "function" then
				_G.DeleteInboxItem(index)
			end
		end,
		SetSendMailMoney = function(copper)
			if type(_G.SetSendMailMoney) == "function" then
				_G.SetSendMailMoney(copper)
			end
		end,
		GetMoney = function()
			if type(_G.GetMoney) == "function" then
				return _G.GetMoney()
			end
			return 0
		end,
		GetSendMailPrice = function()
			if type(_G.GetSendMailPrice) == "function" then
				return _G.GetSendMailPrice()
			end
			return nil
		end,
		CheckInbox = function()
			if type(_G.CheckInbox) == "function" then
				_G.CheckInbox()
			end
		end,
		-- C_Mail gate of the client: canCheck and secondsUntilAllowed. A client without it allows the refresh at once.
		CanCheckInbox = function()
			if _G.C_Mail and type(_G.C_Mail.CanCheckInbox) == "function" then
				local canCheck, secondsUntilAllowed = _G.C_Mail.CanCheckInbox()
				return canCheck == true, tonumber(secondsUntilAllowed) or 0
			end
			return true, 0
		end,
		-- True while the client has a mail command in progress (a take or a send): the next call waits for it. Without the
		-- API no command is ever pending.
		IsCommandPending = function()
			if _G.C_Mail and type(_G.C_Mail.IsCommandPending) == "function" then
				return _G.C_Mail.IsCommandPending() == true
			end
			return false
		end,
		-- Open All flag of the client (C_Mail.SetOpeningAll): on while a run of Open All takes the mail.
		SetOpeningAll = function(on)
			if _G.C_Mail and type(_G.C_Mail.SetOpeningAll) == "function" then
				_G.C_Mail.SetOpeningAll(on == true)
			end
		end,
		ClearSendMail = function()
			if type(_G.ClearSendMail) == "function" then
				_G.ClearSendMail()
			end
		end,
		ClickSendMailItemButton = function(slotIndex)
			if type(_G.ClickSendMailItemButton) == "function" then
				_G.ClickSendMailItemButton(slotIndex)
			end
		end,
		SendMail = function(dest, subject, body)
			if type(_G.SendMail) == "function" then
				_G.SendMail(dest, subject, body)
			end
		end,
		GetContainerNumSlots = function(bag)
			if _G.C_Container and type(_G.C_Container.GetContainerNumSlots) == "function" then
				return _G.C_Container.GetContainerNumSlots(bag) or 0
			end
			if type(_G.GetContainerNumSlots) == "function" then
				return _G.GetContainerNumSlots(bag) or 0
			end
			return 0
		end,
		GetContainerNumFreeSlots = function(bag)
			if _G.C_Container and type(_G.C_Container.GetContainerNumFreeSlots) == "function" then
				return _G.C_Container.GetContainerNumFreeSlots(bag)
			end
			if type(_G.GetContainerNumFreeSlots) == "function" then
				return _G.GetContainerNumFreeSlots(bag)
			end
			return 0, 0
		end,
		GetContainerItemInfo = function(bag, slot)
			if _G.C_Container and type(_G.C_Container.GetContainerItemInfo) == "function" then
				local info = _G.C_Container.GetContainerItemInfo(bag, slot)
				if type(info) ~= "table" then
					return nil
				end
				local isBound = info.isBound == true
				if not isBound and _G.C_Item and type(_G.C_Item.IsBound) == "function" and _G.ItemLocation and type(_G.ItemLocation.CreateFromBagAndSlot) == "function" then
					local ok, loc = pcall(_G.ItemLocation.CreateFromBagAndSlot, _G.ItemLocation, bag, slot)
					if not ok then
						Agio.Log("warn", "mail", "api.itemLocation", "Item location failed: the bound state reads as not bound", {
							bag = bag,
							slot = slot,
							err = tostring(loc),
						})
					end
					if ok and loc and _G.C_Item.DoesItemExist and _G.C_Item.DoesItemExist(loc) then
						isBound = _G.C_Item.IsBound(loc) == true
					end
				end
				return {
					itemID = info.itemID,
					stackCount = tonumber(info.stackCount) or 0,
					isLocked = info.isLocked == true,
					isBound = isBound,
					quality = tonumber(info.quality) or 1,
					icon = info.iconFileID,
					link = info.hyperlink,
					name = info.itemName,
				}
			end
			if type(_G.GetContainerItemInfo) == "function" then
				local texture, count, locked, quality, _, _, link, _, _, itemID, isBound = _G.GetContainerItemInfo(bag, slot)
				if not itemID and not link then
					return nil
				end
				return {
					itemID = itemID,
					stackCount = tonumber(count) or 0,
					isLocked = locked == true,
					isBound = isBound == true,
					quality = tonumber(quality) or 1,
					icon = texture,
					link = link,
					name = nil,
				}
			end
			return nil
		end,
		LastBagIndex = function()
			return Agio.Client.LastBagIndex(_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4)
		end,
		PickupContainerItem = function(bag, slot)
			if _G.C_Container and type(_G.C_Container.PickupContainerItem) == "function" then
				_G.C_Container.PickupContainerItem(bag, slot)
			elseif type(_G.PickupContainerItem) == "function" then
				_G.PickupContainerItem(bag, slot)
			end
		end,
		GetItemInfo = function(item)
			return Agio.Client.GetItemInfo(item)
		end,
		After = function(delay, fn)
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(delay, fn)
			else
				fn()
			end
		end,
		GetTime = function()
			if type(_G.GetTime) == "function" then
				return _G.GetTime()
			end
			if type(_G.time) == "function" then
				return _G.time()
			end
			return 0
		end,
	}
end

--- A fresh table of the default client wrappers (override fields in offline tests).
---@return TWMailApi
MailApi.MakeDefault = MakeDefault

return MailApi
