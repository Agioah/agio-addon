---@meta
-- The fields the addon modules (Agio_Deals, Agio_Professions, Agio_Accounting) read from the core and from their own
-- module tables, and that the generated namespace types (AgioNamespace.lua) do not declare yet. Each field is declared
-- with the signature of its code; a field the code does not define is reported by LuaLS, do not add it here to silence it.

---@class AgioKit
---@field ColumnTipText fun(name: string|nil, meaning: string|nil): string|nil
---@field InstallColumnTip fun(frame: Frame, textFn: fun(): string|nil): boolean

---@class AgioDealsModel
---@field DirectionOn fun(prefs: table|nil, key: string): boolean
---@field CanDisableDirection fun(prefs: table, key: string): boolean

---@class AgioDbWindowLayout
---@field profAdvisor table|nil the saved layout of the profit advisor window (Agio_Professions); nil when docked
---@field matlistCompact table|nil the saved layout of the materials list window (Agio_Professions)

-- A panel of the accounting Dashboard that the host refreshes: the item table, the overview cards and the summary.
-- The frame Agio.UI.ChartWidget.Create returns (Agio/UI/ChartWidget.lua): SetData gives it the points to draw.
---@class AccountingChartFrame: Frame
---@field SetData fun(self: AccountingChartFrame, points: table, minPoints: integer, opts?: table)

---@class AgioDisenchant
---@field ExpectedMaterials fun(itemId: number): table[], string

---@class AgioNS
---@field DisenchantPlanner table
---@field DisenchantGate table

---@class AgioDb
---@field disenchantHidden table<number, boolean>|nil

---@class AgioInventoryCapture
---@field ReadBagSlot fun(bag: number, slot: number): ContainerItemInfo|nil

