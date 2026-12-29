---@meta
-- Client globals the Forever API dump does not describe (frame helpers, legacy globals, the frames the addon reads
-- through _G, and the optional addons' tables). Hand-written; add a name here only when LuaLS reports it as an
-- undefined global or field. Signatures that are not typed yet are `function`.

---@overload fun(frameType: "Button", name?: string, parent?: Region, template?: string): Button
---@overload fun(frameType: "CheckButton", name?: string, parent?: Region, template?: string): CheckButton
---@overload fun(frameType: "EditBox", name?: string, parent?: Region, template?: string): EditBox
---@overload fun(frameType: "ScrollFrame", name?: string, parent?: Region, template?: string): ScrollFrame
---@overload fun(frameType: "Slider", name?: string, parent?: Region, template?: string): Slider
---@overload fun(frameType: "StatusBar", name?: string, parent?: Region, template?: string): StatusBar
---@overload fun(frameType: "GameTooltip", name?: string, parent?: Region, template?: string): GameTooltip
---@overload fun(frameType: "Cooldown", name?: string, parent?: Region, template?: string): Cooldown
---@param frameType string
---@param name? string
---@param parent? Region
---@param template? string
---@return Frame
function CreateFrame(frameType, name, parent, template) end

---@type Frame
UIParent = nil

---@type GameTooltip
GameTooltip = nil

---@type Frame
ItemRefTooltip = nil

---@type ChatFrame
DEFAULT_CHAT_FRAME = nil

---@type Frame
Minimap = nil

---@type Button|nil the minimap button of the core (Agio/UI/MinimapButton.lua)
AgioMinimapButton = nil

---@type Frame|nil the minimap menu frame of the core (Agio/UI/MinimapMenu.lua)
AgioMinimapMenu = nil

---@type table<string, fun(msg: string, editBox: EditBox)>
SlashCmdList = nil

---@type fun(): number, number
GetCursorPosition = nil

---@type fun(t?: table): number
time = nil

---@type fun(format?: string, time?: number): string|table
date = nil

---@type fun(): boolean
InCombatLockdown = nil

---@type string|nil
PROFESSIONS_REQUIRED_TOOLS = nil

---@type function
hooksecurefunc = nil

---@type fun(start?: integer, top?: integer, bottom?: integer): string
debugstack = nil

---@type fun(r: number, g: number, b: number, a?: number): table
CreateColor = nil

---@type function
ReloadUI = nil

---@type function
SetOverrideBindingClick = nil

---@type function
GetItemInfo = nil

---@type function
GetItemInfoInstant = nil

---@type function
GetItemIcon = nil

---@type function
GetItemFamily = nil

---@type function
GetContainerItemInfo = nil

---@type function
GetContainerItemID = nil

---@type function
GetContainerNumSlots = nil

---@type function
GetContainerNumFreeSlots = nil

---@type function
PickupContainerItem = nil

---@type function
GetCVar = nil

---@type function
SetCVar = nil

---@type function
UnitExists = nil

---@type function
LoadAddOn = nil

---@type function
IsAddOnLoaded = nil

---@type function
GetAddOnInfo = nil

---@type function
GetAddOnMetadata = nil

---@type function
GetAddOnEnableState = nil

---@type function
GetNumAddOns = nil

---@type function
EnableAddOn = nil

---@type function
DisableAddOn = nil

---@type function
SaveAddOns = nil

---@type function
GetProfessions = nil

---@type function
GetProfessionInfo = nil

---@type function
ToggleProfessionsBook = nil

---@type function
GetNumLootItems = nil

---@type function
GetLootSlotInfo = nil

---@type function
GetLootSlotLink = nil

---@type function
GetLootSlotType = nil

---@type function
LootSlot = nil

---@type function
CloseLoot = nil

---@type function
IsFishingLoot = nil

---@type function
GetMerchantItemInfo = nil

---@type function
GetMerchantItemLink = nil

---@type function
GetMerchantNumItems = nil

---@type function
BuyMerchantItem = nil

---@type function
RepairAllItems = nil

---@type function
GetAuctionItemInfo = nil

---@type function
PlaceAuctionBid = nil

---@type function
GetCurrentKeyBoardFocus = nil

---@type function
HideUIPanel = nil

---@type Frame
WorldFrame = nil

---@type function
ShowUIPanel = nil

---@type function
OpenAllBags = nil

---@type function
ToggleAllBags = nil

---@type function
ToggleBackpack = nil

---@type function
ToggleBag = nil

---@type function
OpenBag = nil

---@type function
UpdateUIPanelPositions = nil

---@type function
StaticPopup_Hide = nil

---@type function
InterfaceOptions_AddCategory = nil

---@type function
PanelTemplates_SelectTab = nil

---@type function
PanelTemplates_DeselectTab = nil

---@type function
GetInboxNumItems = nil

---@type function
GetInboxHeaderInfo = nil

---@type function
GetInboxItem = nil

---@type function
GetInboxItemLink = nil

---@type function
GetInboxInvoiceInfo = nil

---@type function
GetInboxText = nil

---@type function
TakeInboxMoney = nil

---@type function
TakeInboxItem = nil

---@type function
DeleteInboxItem = nil

---@type function
CheckInbox = nil

---@type function
AutoLootMailItem = nil

---@type function
SendMail = nil

---@type function
GetSendMailMoney = nil

---@type function
GetSendMailPrice = nil

---@type function
SetSendMailMoney = nil

---@type function
ClearSendMail = nil

---@type function
ClickSendMailItemButton = nil

---@type function
CloseMail = nil

---@type integer
NUM_BAG_SLOTS = nil

---@type integer
NUM_BANKBAGSLOTS = nil

---@type integer
NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil

---@type integer
BANK_CONTAINER = nil

---@type integer
ATTACHMENTS_MAX_RECEIVED = nil

---@type integer
WOW_PROJECT_ID = nil

---@type string
BNET_CLIENT_WOW = nil

---@type string
STANDARD_TEXT_FONT = nil

---@type string
ERR_INV_FULL = nil

---@type string
ERR_ITEM_MAX_COUNT = nil

---@type string
ERR_LOOT_ROLL_PENDING = nil

---@type string
LOOT_SLOT_ITEM = nil

---@type string
LOOT_SLOT_MONEY = nil

---@type string
LOOT_SLOT_CURRENCY = nil

---@type table<string, {r: number, g: number, b: number, colorStr: string}>
RAID_CLASS_COLORS = nil

--- The colour of each item quality (0 to 7).
---@type table<number, { r: number, g: number, b: number, hex: string }>|nil
ITEM_QUALITY_COLORS = nil

---@type table<string, string>
LOCALIZED_CLASS_NAMES_MALE = nil

---@type string[]
UISpecialFrames = nil

---@type table<string, integer>
SOUNDKIT = nil

---@type table
AuctionCategories = nil

---@type table
AuctionHouseFrameDisplayMode = nil

---@type table
GameFontNormal = nil

---@type table
NineSliceUtil = nil

---@class AuctionHouseFrameWidget: Frame
---@field SetDisplayMode fun(self: AuctionHouseFrameWidget, mode: any)

---@type AuctionHouseFrameWidget
AuctionHouseFrame = nil

---@type Frame
AgioAHFrame = nil

---@type Frame
LootFrame = nil

---@type Frame
MailFrame = nil

---@type Frame|nil
MerchantFrame = nil

---@type Frame|nil
ContainerFrameCombinedBags = nil

---@type number|nil
NUM_CONTAINER_FRAMES = nil

---@type Frame
ProfessionsFrame = nil

---@type Frame
SettingsPanel = nil

---@type table
TooltipDataProcessor = nil

---@class ItemLocationMixin
ItemLocationMixin = {}

---@param bagID integer
---@param slotIndex integer
---@return ItemLocationMixin
function ItemLocationMixin:CreateFromBagAndSlot(bagID, slotIndex) end

---@param itemID integer
---@return ItemLocationMixin
function ItemLocationMixin:CreateFromItemID(itemID) end

---@type ItemLocationMixin
ItemLocation = nil

---@class SettingsCategory
SettingsCategory = {}

---@class SettingsLib
Settings = {}

---@param frame Frame
---@param name string
---@return SettingsCategory
function Settings.RegisterCanvasLayoutCategory(frame, name) end

---@param category SettingsCategory
function Settings.RegisterAddOnCategory(category) end

---@param category SettingsCategory
function Settings.OpenToCategory(category) end

---Optional addon globals: read only when the addon is loaded, so typed as a table with no fields declared here.
---@type table|nil
C_GameRules = nil

---@class ClientClassColor
---@field r number
---@field g number
---@field b number
---@field a number|nil
---@field colorStr string|nil

---@class ClientClassColorNamespace
C_ClassColor = {}

--- The colour of a class (guarded at every call site: a missing function or a failed call falls back to RAID_CLASS_COLORS).
---@param classFilename string the class token, such as "WARRIOR"
---@return ClientClassColor|nil color
function C_ClassColor.GetClassColor(classFilename) end

---@type table|nil
C_Spell = nil
C_SpellBook = nil

---@class ClientMailNamespace
C_Mail = {}

---@return boolean
function C_Mail.CanCheckInbox() end

---@return boolean
function C_Mail.IsCommandPending() end

---@param value boolean
function C_Mail.SetOpeningAll(value) end

---@return boolean down
function IsControlKeyDown() end

--- Takes a screenshot into the client's Screenshots folder (SCREENSHOT_SUCCEEDED / SCREENSHOT_FAILED follow).
function Screenshot() end

---@return number width
---@return number height
function GetPhysicalScreenSize() end

---@param key string
---@return string|nil action
function GetBindingAction(key) end

---@param action string
---@return string|nil key
function GetBindingKey(action) end

---@return Frame[] the frames under the cursor, the topmost first
function GetMouseFoci() end

---@return Frame|nil the frame under the cursor (older clients; the callers check that it exists)
function GetMouseFocus() end

---@param key string
---@param action string|nil the binding name; nil clears the key
---@return boolean ok
function SetBinding(key, action) end

---@return integer set the binding set in use (1 account, 2 character)
function GetCurrentBindingSet() end

---@param set integer
function SaveBindings(set) end
