---@meta
-- WoW: Forever API definitions: ONLY the subset Agio uses.
-- Extracted by scripts/extract-wow-types.py from the client's own APIDocumentation dump
-- (Atraeau/WoW-Addons, build 70790, interface 16001). Do not edit by hand; re-run the tool.

Enum = Enum or {}

---@alias ItemCommodityStatus number
Enum.ItemCommodityStatus = {
	Unknown = 0,
	Item = 1,
	Commodity = 2,
}

---@class AuctionHouseBrowseQuery
---@field searchString string
---@field sorts AuctionHouseSortType[]
---@field minLevel? number
---@field maxLevel? number
---@field filters? AuctionHouseFilter[]
---@field itemClassFilters? AuctionHouseItemClassFilter[]

---@class AuctionHouseItemClassFilter
---@field classID number
---@field subClassID? number
---@field inventoryType? InventoryType

---@class AuctionHouseSortType
---@field sortOrder AuctionHouseSortOrder
---@field reverseSort boolean

---@class BrowseResultInfo
---@field itemKey ItemKey
---@field appearanceLink? string
---@field totalQuantity number
---@field minPrice BigUInteger
---@field containsOwnerItem boolean

---@class ItemKey
---@field itemID number
---@field itemLevel number
---@field itemSuffix number
---@field battlePetSpeciesID number

---@alias BagIndex number
Enum.BagIndex = {
	Accountbanktab = -3,
	Characterbanktab = -2,
	Keyring = -1,
	Backpack = 0,
	Bag_1 = 1,
	Bag_2 = 2,
	Bag_3 = 3,
	Bag_4 = 4,
	ReagentBag = 5,
	CharacterBankTab_1 = 6,
	CharacterBankTab_2 = 7,
	CharacterBankTab_3 = 8,
	CharacterBankTab_4 = 9,
	CharacterBankTab_5 = 10,
	CharacterBankTab_6 = 11,
	CharacterBankTab_7 = 12,
	CharacterBankTab_8 = 13,
	CharacterBankTab_9 = 14,
	AccountBankTab_1 = 15,
	AccountBankTab_2 = 16,
	AccountBankTab_3 = 17,
	AccountBankTab_4 = 18,
	AccountBankTab_5 = 19,
	AccountBankTab_6 = 20,
	AccountBankTab_7 = 21,
	AccountBankTab_8 = 22,
	AccountBankTab_9 = 23,
}

---@class ContainerItemInfo
---@field iconFileID number
---@field stackCount number
---@field isLocked boolean
---@field quality? ItemQuality
---@field isReadable boolean
---@field hasLoot boolean
---@field hyperlink string
---@field isFiltered boolean
---@field hasNoValue boolean
---@field itemID number
---@field isBound boolean
---@field itemName string

---@class FriendInfo
---@field connected boolean
---@field name string
---@field className? string
---@field area? string
---@field notes? string
---@field guid string
---@field level number
---@field dnd boolean
---@field afk boolean
---@field rafLinkType RafLinkType

---@class MerchantItemInfo
---@field name? string
---@field texture number
---@field price number
---@field stackCount number
---@field numAvailable number
---@field isPurchasable boolean
---@field isUsable boolean
---@field hasExtendedCost boolean
---@field currencyID? number
---@field spellID? number
---@field isQuestStartItem boolean

---@class AtlasInfo
---@field elementName string
---@field width number
---@field height number
---@field rawSize { x: number, y: number }
---@field leftTexCoord number
---@field rightTexCoord number
---@field topTexCoord number
---@field bottomTexCoord number
---@field tilesHorizontally boolean
---@field tilesVertically boolean
---@field file? number
---@field filename? string
---@field sliceData? UITextureSliceData

---@alias TimerCallback fun()

---@alias AddOnEnableState any
---@alias AuctionHouseFilter any
---@alias AuctionHouseSortOrder any
---@alias BigUInteger any
---@alias CraftingRecipeSchematic any
---@alias EmptiableItemLocation any
---@alias InventoryType any
---@alias ItemInfo any
---@alias ItemLocation any
---@alias ItemQuality any
---@alias LuaValueReference any
---@alias RafLinkType any
---@alias UITextureSliceData any
---@alias UnitToken any
---@alias UnitTokenPvPRestrictedForAddOns any

C_AddOns = C_AddOns or {}
C_AuctionHouse = C_AuctionHouse or {}
C_AutoComplete = C_AutoComplete or {}
C_BattleNet = C_BattleNet or {}
C_CVar = C_CVar or {}
C_Container = C_Container or {}
C_CreatureInfo = C_CreatureInfo or {}
C_FriendList = C_FriendList or {}
C_GuildInfo = C_GuildInfo or {}
C_Item = C_Item or {}
C_MerchantFrame = C_MerchantFrame or {}
C_Texture = C_Texture or {}
C_Timer = C_Timer or {}
C_TradeSkillUI = C_TradeSkillUI or {}
GetBuildInfo = GetBuildInfo or {}
GetCursorPosition = GetCursorPosition or {}
GetLocale = GetLocale or {}
GetMoney = GetMoney or {}
GetNormalizedRealmName = GetNormalizedRealmName or {}
GetPlayerInfoByGUID = GetPlayerInfoByGUID or {}
GetGuildInfo = GetGuildInfo or {}
GetRealmName = GetRealmName or {}
GetServerTime = GetServerTime or {}
GetTime = GetTime or {}
IsAltKeyDown = IsAltKeyDown or {}
IsLoggedIn = IsLoggedIn or {}
IsModifierKeyDown = IsModifierKeyDown or {}
IsMouseButtonDown = IsMouseButtonDown or {}
IsShiftKeyDown = IsShiftKeyDown or {}
UnitClass = UnitClass or {}
UnitFactionGroup = UnitFactionGroup or {}
UnitFullName = UnitFullName or {}
UnitGUID = UnitGUID or {}
UnitLevel = UnitLevel or {}
UnitName = UnitName or {}
UnitRace = UnitRace or {}
UnitSex = UnitSex or {}
debugprofilestop = debugprofilestop or {}
issecretvalue = issecretvalue or {}

---@param name uiAddon
---@param character string
function C_AddOns.DisableAddOn(name, character) end

---@param name uiAddon
---@param character string
function C_AddOns.EnableAddOn(name, character) end

---@return nil
function C_AddOns.SaveAddOns() end

---@param name uiAddon
---@param character string
---@return AddOnEnableState state
function C_AddOns.GetAddOnEnableState(name, character) end

---@param name uiAddon
---@return boolean loadedOrLoading
---@return boolean loaded
function C_AddOns.IsAddOnLoaded(name) end

---@param name uiAddon
---@return boolean loaded
---@return string? reason
function C_AddOns.LoadAddOn(name) end

---@param itemID number
---@param duration number
---@param quantity number
---@return number depositCost
function C_AuctionHouse.CalculateCommodityDeposit(itemID, duration, quantity) end

---@param item ItemLocation
---@param duration number
---@param quantity number
---@return number depositCost
function C_AuctionHouse.CalculateItemDeposit(item, duration, quantity) end

---@param ownedAuctionID number
function C_AuctionHouse.CancelAuction(ownedAuctionID) end

function C_AuctionHouse.CloseAuctionHouse() end

---@param itemID number
---@param quantity number
function C_AuctionHouse.ConfirmCommoditiesPurchase(itemID, quantity) end

---@return BrowseResultInfo[] browseResults
function C_AuctionHouse.GetBrowseResults() end

---@param itemID number
---@param commoditySearchResultIndex number
---@return CommoditySearchResultInfo result
function C_AuctionHouse.GetCommoditySearchResultInfo(itemID, commoditySearchResultIndex) end

---@param item ItemLocation
---@return ItemCommodityStatus isCommodity
function C_AuctionHouse.GetItemCommodityStatus(item) end

---@param itemKey ItemKey
---@param restrictQualityToFilter boolean
---@return ItemKeyInfo itemKeyInfo
function C_AuctionHouse.GetItemKeyInfo(itemKey, restrictQualityToFilter) end

---@param itemKey ItemKey
---@param itemSearchResultIndex number
---@return ItemSearchResultInfo result
function C_AuctionHouse.GetItemSearchResultInfo(itemKey, itemSearchResultIndex) end

---@param itemID number
---@return number numSearchResults
function C_AuctionHouse.GetNumCommoditySearchResults(itemID) end

---@param itemKey ItemKey
---@return number numItemSearchResults
function C_AuctionHouse.GetNumItemSearchResults(itemKey) end

---@return number numOwnedAuctions
function C_AuctionHouse.GetNumOwnedAuctions() end

---@return number numReplicateItems
function C_AuctionHouse.GetNumReplicateItems() end

---@param ownedAuctionIndex number
---@return OwnedAuctionInfo ownedAuction
function C_AuctionHouse.GetOwnedAuctionInfo(ownedAuctionIndex) end

---@param index number
---@return string name
---@return number texture
---@return number count
---@return number qualityID
---@return boolean usable
---@return number level
---@return string levelType
---@return BigUInteger minBid
---@return BigUInteger minIncrement
---@return BigUInteger buyoutPrice
---@return BigUInteger bidAmount
---@return string? highBidder
---@return string? bidderFullName
---@return string? owner
---@return string? ownerFullName
---@return number saleStatus
---@return number itemID
---@return boolean hasAllInfo
function C_AuctionHouse.GetReplicateItemInfo(index) end

---@return boolean hasFullBrowseResults
function C_AuctionHouse.HasFullBrowseResults() end

---@param itemID number
---@return boolean hasFullResults
function C_AuctionHouse.HasFullCommoditySearchResults(itemID) end

---@param itemKey ItemKey
---@return boolean hasFullResults
function C_AuctionHouse.HasFullItemSearchResults(itemKey) end

---@param item ItemLocation
---@param displayError boolean
---@return boolean valid
function C_AuctionHouse.IsSellItemValid(item, displayError) end

---@return boolean canSendThrottledMessage
function C_AuctionHouse.IsThrottledMessageSystemReady() end

---@param itemID number
---@param itemLevel number
---@param itemSuffix number
---@param battlePetSpeciesID number
---@return ItemKey itemKey
function C_AuctionHouse.MakeItemKey(itemID, itemLevel, itemSuffix, battlePetSpeciesID) end

---@param auctionID number
---@param bidAmount BigUInteger
function C_AuctionHouse.PlaceBid(auctionID, bidAmount) end

---@param item ItemLocation
---@param duration number
---@param quantity number
---@param unitPrice BigUInteger
---@return boolean needsConfirmation
function C_AuctionHouse.PostCommodity(item, duration, quantity, unitPrice) end

---@param item ItemLocation
---@param duration number
---@param quantity number
---@param bid BigUInteger|nil
---@param buyout BigUInteger
---@return boolean needsConfirmation
function C_AuctionHouse.PostItem(item, duration, quantity, bid, buyout) end

---@param item ItemLocation
---@param duration number
---@param quantity number
---@param unitPrice BigUInteger
function C_AuctionHouse.ConfirmPostCommodity(item, duration, quantity, unitPrice) end

---@param item ItemLocation
---@param duration number
---@param quantity number
---@param bid BigUInteger|nil
---@param buyout BigUInteger
function C_AuctionHouse.ConfirmPostItem(item, duration, quantity, bid, buyout) end

---@param item ItemLocation
---@return number availablePostCount
function C_AuctionHouse.GetAvailablePostCount(item) end

---@param sorts AuctionHouseSortType[]
function C_AuctionHouse.QueryOwnedAuctions(sorts) end

--- This function should be used in place of an 'allItem' QueryAuctionItems call to query the entire auction house.
function C_AuctionHouse.ReplicateItems() end

function C_AuctionHouse.RequestMoreBrowseResults() end

---@param query AuctionHouseBrowseQuery
function C_AuctionHouse.SendBrowseQuery(query) end

--- Search queries are restricted to 100 calls per minute. These should not be used to query the entire auction house. See ReplicateItems
---@param itemKey ItemKey
---@param sorts AuctionHouseSortType[]
---@param separateOwnerItems boolean
---@param minLevelFilter number
---@param maxLevelFilter number
function C_AuctionHouse.SendSearchQuery(itemKey, sorts, separateOwnerItems, minLevelFilter, maxLevelFilter) end

---@param itemID number
---@param quantity number
function C_AuctionHouse.StartCommoditiesPurchase(itemID, quantity) end

---@return string[] realms
function C_AutoComplete.GetAutoCompleteRealms() end

---@param friendIndex number
---@param wowAccountGUID string
---@return table accountInfo
function C_BattleNet.GetFriendAccountInfo(friendIndex, wowAccountGUID) end

---@param friendIndex number
---@param accountIndex number
---@return table gameAccountInfo
function C_BattleNet.GetFriendGameAccountInfo(friendIndex, accountIndex) end

---@param friendIndex number
---@return number numGameAccounts
function C_BattleNet.GetFriendNumGameAccounts(friendIndex) end

---@param name string
---@return string? value
function C_CVar.GetCVar(name) end

---@param containerIndex BagIndex
---@param slotIndex number
---@return ContainerItemInfo containerInfo
function C_Container.GetContainerItemInfo(containerIndex, slotIndex) end

---@param bagIndex BagIndex
---@return number numFreeSlots
---@return number bagFamily
function C_Container.GetContainerNumFreeSlots(bagIndex) end

---@param containerIndex BagIndex
---@return number numSlots
function C_Container.GetContainerNumSlots(containerIndex) end

---@param containerIndex BagIndex
---@param slotIndex number
function C_Container.PickupContainerItem(containerIndex, slotIndex) end

---@param classID number
---@return table classInfo
function C_CreatureInfo.GetClassInfo(classID) end

---@param index number
---@return FriendInfo info
function C_FriendList.GetFriendInfoByIndex(index) end

---@return number numFriends
function C_FriendList.GetNumFriends() end

function C_FriendList.ShowFriends() end

function C_GuildInfo.GuildRoster() end

---@param emptiableItemLocation EmptiableItemLocation
---@return boolean itemExists
function C_Item.DoesItemExist(emptiableItemLocation) end

---@param itemInfo ItemInfo
---@param includeBank boolean
---@param includeUses boolean
---@param includeReagentBank boolean
---@param includeAccountBank boolean
---@return number count
function C_Item.GetItemCount(itemInfo, includeBank, includeUses, includeReagentBank, includeAccountBank) end

---@param itemLocation ItemLocation
---@return number icon
function C_Item.GetItemIcon(itemLocation) end

---@param itemInfo ItemInfo
---@return number icon
function C_Item.GetItemIconByID(itemInfo) end

---@param itemInfo ItemInfo
---@return string itemName
---@return string itemLink
---@return ItemQuality itemQuality
---@return number itemLevel
---@return number itemMinLevel
---@return string itemType
---@return string itemSubType
---@return number itemStackCount
---@return string itemEquipLoc
---@return number itemTexture
---@return number sellPrice
---@return number classID
---@return number subclassID
---@return number bindType
---@return number expansionID
---@return number setID
---@return boolean isCraftingReagent
---@return string itemDescription
function C_Item.GetItemInfo(itemInfo) end

---@param itemInfo ItemInfo
---@return number itemID
---@return string itemType
---@return string itemSubType
---@return string itemEquipLoc
---@return number icon
---@return number classID
---@return number subClassID
function C_Item.GetItemInfoInstant(itemInfo) end

---@param itemLocation ItemLocation
---@return string? itemLink
function C_Item.GetItemLink(itemLocation) end

---@param itemLocation ItemLocation
---@return boolean isBound
function C_Item.IsBound(itemLocation) end

---@param itemInfo ItemInfo
---@return boolean isItemBindToAccount
function C_Item.IsItemBindToAccount(itemInfo) end

--- You can use IsBoundToAccountUntilEquip instead if the item exists in your inventory
---@param itemInfo ItemInfo
---@return boolean isItemBindToAccountUntilEquip
function C_Item.IsItemBindToAccountUntilEquip(itemInfo) end

---@param itemInfo ItemInfo
function C_Item.RequestLoadItemDataByID(itemInfo) end

---@param index number
---@return MerchantItemInfo info
function C_MerchantFrame.GetItemInfo(index) end

---@param atlas string
---@return AtlasInfo info
function C_Texture.GetAtlasInfo(atlas) end

---@param seconds number
---@param callback TimerCallback
function C_Timer.After(seconds, callback) end

---@param recipeSpellID number
---@param isRecraft boolean
---@param recipeLevel number
---@return CraftingRecipeSchematic schematic
function C_TradeSkillUI.GetRecipeSchematic(recipeSpellID, isRecraft, recipeLevel) end

---@class ProfessionInfo
---@field professionName string the client's name of the profession, as the profession list shows it
---@field professionID number

--- The profession open in the trade skill window.
---@return ProfessionInfo info
function C_TradeSkillUI.GetBaseProfessionInfo() end

--- Sends a craft of one item (one click of Craft Next). The client confirms it with TRADE_SKILL_ITEM_CRAFTED_RESULT.
---@param recipeSpellID number
---@param numCasts number
---@param craftingReagents table|nil
---@param recipeLevel number|nil
---@param orderID number|nil
---@param applyConcentration boolean|nil
function C_TradeSkillUI.CraftRecipe(recipeSpellID, numCasts, craftingReagents, recipeLevel, orderID, applyConcentration) end

--- Opens a profession in the trade skill window (the profession picker of the Advisor, from a click).
---@param skillLineID number
---@return boolean opened
function C_TradeSkillUI.OpenTradeSkill(skillLineID) end

--- The cooldown of a recipe. `cooldown` is the seconds left (nil or 0 when ready); with charges, a recipe that still
--- has a charge is craftable even while `cooldown` is set (the TradeSkillMaster Forever branch reads it that way).
---@param recipeSpellID number
---@return number|nil cooldown seconds left
---@return boolean|nil isDailyCooldown
---@return number|nil charges
---@return number|nil maxCharges
function C_TradeSkillUI.GetRecipeCooldown(recipeSpellID) end

---@return string buildVersion
---@return string buildNumber
---@return string buildDate
---@return number interfaceVersion
---@return string localizedVersion
---@return string buildInfo
function GetBuildInfo() end

---@return number cursorPosition
function GetCursorPosition() end

--- Gets the locale used by this locale context.
---@return string result
function GetLocale() end

---@return number result
function GetMoney() end

---@return string result
function GetNormalizedRealmName() end

---@param guid string
---@return string localizedClass
---@return string englishClass
---@return string localizedRace
---@return string englishRace
---@return number sex
---@return string name
---@return string realmName
---@return number level
function GetPlayerInfoByGUID(guid) end

---@param unit string
---@return string|nil guildName
function GetGuildInfo(unit) end

---@return string realmName
function GetRealmName() end

---@return number time
function GetServerTime() end

---@return number time
function GetTime() end

---@return boolean down
function IsAltKeyDown() end

---@return boolean result
function IsLoggedIn() end

---@return boolean down
function IsModifierKeyDown() end

---@param button string
---@return boolean down
function IsMouseButtonDown(button) end

---@return boolean down
function IsShiftKeyDown() end

---@param unit UnitToken
---@return string className
---@return string classFilename
---@return number classID
function UnitClass(unit) end

---@param unitName string
---@param checkDisplayRace boolean
---@return string factionGroupTag
---@return string localized
function UnitFactionGroup(unitName, checkDisplayRace) end

---@param unit UnitToken
---@return string unitName
---@return string unitServer
function UnitFullName(unit) end

---@param unit UnitTokenPvPRestrictedForAddOns
---@return string result
function UnitGUID(unit) end

---@param name string
---@return number result
function UnitLevel(name) end

---@param unit UnitToken
---@return string unitName
---@return string unitServer
function UnitName(unit) end

---@param unit UnitToken
---@return string localizedRaceName
---@return string englishRaceName
---@return number raceID
function UnitRace(unit) end

---@param unit UnitToken
---@return number sex
function UnitSex(unit) end

--- Returns the time in milliseconds since the last debugprofilestart call.
---@return number elapsedMilliseconds
function debugprofilestop() end

--- Returns true if a supplied value is a secret value.
---@param value LuaValueReference
---@return boolean isSecret
function issecretvalue(value) end
