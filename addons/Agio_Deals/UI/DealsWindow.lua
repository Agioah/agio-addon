-- Agio_Deals/UI/DealsWindow.lua
-- Cross-house arbitrage window on the shell engine (Theme.Window.Create): the three sections are the shell navigation, the
-- route is the minimal picker in the subtitle, the list uses pooled rows and Agio.Deals.Model. The core APIs it calls
-- (Agio.Log, Agio.ItemInfo, Agio.ItemCatalog, Agio.Config, Agio.Money, Agio.Kit, Agio.Theme, Agio.Events, Agio.Contracts) are
-- defined by Agio, which this addon depends on.
-- Agio.UI.AHFrame is optional (Agio_AH may be off) and is read at click time.

local Agio = _G.Agio
if not Agio then return end

Agio.UI = Agio.UI or {}

local LOG = "deals"
local EVENTS = Agio.Contracts.EVENTS
local Strings = Agio.Deals.Strings
local Model = Agio.Deals.Model
local Kit = Agio.Kit
local Theme = Agio.Theme
local Text = Theme.Text

local ROW_HEIGHT = 22
local HEADER_HEIGHT = 22
local PAD_X = 12
local SEARCH_TOP = 8 -- the search box sits this far below the top of the body
local SEARCH_H = 22
local LIST_GAP = 6 -- between the search row (or the warning banner) and the list
local WARN_H = 18
local FOOTER_H = 20
local POOL_MIN = 24 -- rows made with the window
local POOL_MAX = 80 -- the pool grows with the window height (maxH 800 shows about 33 rows)
local ICON_SIZE = ROW_HEIGHT - 2 -- the item icon: 1 px clear above and below, as the Buy tab's rows
local ICON_LEFT = 4 -- where the icon starts inside a row (where the name cell started before the icon)
local ICON_GAP = 6 -- between the icon and the name
local MARGIN_THIN = 0.15 -- a margin below this is a thin margin (warning role)
local MARGIN_GOOD = 0.50 -- a margin from this up is a good margin (green role)
local SCROLL_W = 5 -- width of the slim scroll bar at the right of the list
local RIGHT_PAD = 12 -- room between the last column and the scroll bar
local HEADER_BOTTOM = HEADER_HEIGHT + 2 -- the first row starts this far below the top of the list
local ACTION_ICON = 16 -- the ignore icon at the right end of a row and in the list header (Kit.CreateIgnoreButton, as the Auction House lists)
local ICON_OPTS = { iconSize = 10, restAlpha = 0.3 } -- the glyph is discreet, as in every item list
local ICON_ACTIVE_ALPHA = 1 -- the header icon while the ignored view is on
local ACTION_MARGIN = 2 -- room between a row's trailing control and the row's right edge
local ACTION_W = ACTION_ICON + 2 * ACTION_MARGIN -- room the ignore icon takes at the right of a row
local REFRESH_BTN = 28 -- the refresh icon at the right of the search box: the size of the Buy list's refresh button
local REFRESH_ICON = 14 -- its glyph
local REFRESH_REST_ALPHA = 0.75 -- its glyph at rest, as the Buy list's
local REFRESH_GAP = 6 -- between the search box and the refresh icon
local SEARCH_CENTER = (REFRESH_BTN - SEARCH_H) / 2 -- the search box is centred on the refresh icon
local REFRESH_BUSY_ALPHA = 0.5 -- the icon while a run goes on or waits
local REFRESH_DIM_ALPHA = 0.35 -- the icon when a refresh cannot run now (its tooltip gives the reason)
local BADGE_H = 16 -- the SYNC badge of the title bar
local BADGE_PAD = 6 -- the badge text's side room
local ROW_RIGHT_INSET = 8 -- a row's right edge, from the right edge of the list box
local HEADER_RIGHT_INSET = 6 -- the header bar's right edge, from the right edge of the list box
local HEADER_ICON_X = -(ROW_RIGHT_INSET - HEADER_RIGHT_INSET) - ACTION_MARGIN -- the header icon sits over the rows' icons
local RESTORE_MIN_W = 60 -- the restore button of the ignored view (a text button, as the Auction House's)
local RESTORE_H = 18

-- The sections of the window (the shell navigation), in order. Each one is a kind of item (Model.Filter). The rail label is
-- the short name of the narrow icon bar; the section name is the full one, and the tooltip of the bar.
local SECTIONS = {
    { id = "components", titleKey = "kind_components", railKey = "rail_components", icon = "ore" },
    { id = "equipment", titleKey = "kind_equipment", railKey = "rail_equipment", icon = "shield" },
    { id = "others", titleKey = "kind_others", railKey = "rail_others", icon = "bag" },
}

-- Every column of the window in its catalog order: the header and the cells of each exist; which ones are shown, and in
-- which order, comes from the configuration (Core/GridColumns.lua "deals"; the name column is fixed and first).
local COLUMNS = {
    { key = "name",   labelKey = "col_item",   minW = 140, flex = true },
    { key = "buy",    labelKey = "col_buy",    minW = 86 },
    { key = "sell",   labelKey = "col_sell",   minW = 86 },
    { key = "net",    labelKey = "col_net",    minW = 86 },
    { key = "profit", labelKey = "col_profit", minW = 86 },
    { key = "margin", labelKey = "col_margin", minW = 58 },
    { key = "sales",  labelKey = "col_sales",  minW = 54 },
    { key = "age",    labelKey = "col_age",    minW = 80 },
}
local GRID_ID = "deals"
-- The tooltip of a header: the full name of the column and what it means (Core/GridColumns.lua "deals").
local function ColumnTip(key)
    for _, e in ipairs(Agio.GridColumns and Agio.GridColumns.Catalog(GRID_ID) or {}) do
        if e.key == key then
            return Kit.ColumnTipText(Strings.T(e.nameKey), e.helpKey and Strings.T(e.helpKey) or nil)
        end
    end
    return nil
end
local COL_BY_KEY = {}
for _, col in ipairs(COLUMNS) do COL_BY_KEY[col.key] = col end

-- The columns shown now, left to right: the name first, then the visible ones in the saved order (catalog records).
local function VisibleColumns()
    local out, shown, aligns = {}, {}, {}
    local list = Agio.GridColumns and Agio.GridColumns.Visible(GRID_ID) or {}
    for i = 1, #list do
        local col = COL_BY_KEY[list[i].key]
        if col then
            out[#out + 1] = col
            shown[col.key] = true
            aligns[col.key] = list[i].align
        end
    end
    if #out == 0 then
        out[1] = COLUMNS[1]
        shown[COLUMNS[1].key] = true
        aligns[COLUMNS[1].key] = "l"
    end
    return out, shown, aligns
end

-- The refresh button of the title bar and the ignore icon of the list header: Kit.CreateIgnoreButton controls, with the
-- fields the window sets on them.
---@class ArbToolButton: AgioKitIconButton
---@field _refreshBusy boolean|nil

-- A column header of the list: a Button with its label and its sort arrow.
---@class ArbHeaderButton: Button
---@field _label FontString|nil
---@field _sortIcon Texture|nil

-- A pooled row of the list (CreateRow). The item's row data is set while the row shows an item.
---@class ArbRow: Button
---@field _bg Texture
---@field _ico Texture
---@field _cells table<string, FontString>
---@field _rowData DealsRow|nil
---@field _ignoreBtn AgioKitIconButton
---@field _restoreBtn Button

-- The window's state. The frame, its body and its controls are made once; the rows and the session state are reset on
-- each open (M.Show) and by the route and section changes.
---@class ArbWindowState
---@field frame AgioThemeWindowFrame|nil the shell window (Theme.Window.Create)
---@field content Frame|nil the body of the shell: the search row, the warning banner, the list and the note
---@field routePicker AgioThemeMinimalPicker|nil the route, in the subtitle (Theme.Choice.CreateMinimalPicker)
---@field routeItems table[] the picker's entries: the directions on, { id, label }
---@field syncBadge Frame|nil the SYNC badge of the title bar
---@field syncBadgeText FontString|nil
---@field syncRole string|nil the paint role of the badge ("badge.acc" or "badge.warn")
---@field searchBox EditBox|nil the item search over the list (Agio.ItemMatch)
---@field refreshBtn ArbToolButton|nil the refresh of the list's prices, at the right of the search box (always shown; dimmed when it cannot run)
---@field selectedKey string|nil the key of the selected row (the aside shows its detail)
---@field chartDrawSeq integer|nil sequence counter for deferred aside chart draws
---@field aside table|nil the aside's parts (BuildAside, UpdateAside)
---@field refresh AHPriceRefreshRun|nil the price refresh run of Agio_AH (PriceRefresh.New), started and stopped by the window
---@field warnBanner Frame|nil
---@field warnText FontString|nil
---@field listBox Frame|nil
---@field listTop number|nil the top of the list, from the top of the body
---@field headerBar Frame|nil
---@field headerButtons table<string, ArbHeaderButton>
---@field scrollBar AgioSlimScrollBar|nil
---@field rows ArbRow[]
---@field emptyText table|nil the empty state (its icon and its text)
---@field footerText FontString|nil
---@field directions DealsDirection[]
---@field activeDir DealsDirection|nil
---@field withSales boolean
---@field kind string "components" | "equipment" | "others": the section on screen (session state)
---@field showIgnored boolean
---@field ignoredIcon ArbToolButton|nil
---@field sortBy string
---@field sortDesc boolean
---@field allRows DealsRow[]
---@field filteredRows DealsRow[]
---@field buildHandle DealsBuild|nil
---@field isBuilding boolean
---@field lastAvail table|nil
---@field eventsRegistered boolean
---@field nameRefreshPending boolean

---@type ArbWindowState
local S = {
    frame = nil,
    content = nil,
    routePicker = nil,
    routeItems = {},
    syncBadge = nil,
    syncBadgeText = nil,
    syncRole = nil,
    searchBox = nil, -- the item search over the list (Agio.ItemMatch)
    refreshBtn = nil, -- the refresh of the list's prices, at the right of the search box (always shown; dimmed when it cannot run)
    selectedKey = nil, -- the key of the selected row: the aside shows its detail
    aside = nil, -- the aside's parts (BuildAside)
    refresh = nil, -- the PriceRefresh run of this window (Agio_AH; nil without it)
    warnBanner = nil,
    warnText = nil,
    listBox = nil,
    headerBar = nil,
    headerButtons = {},
    scrollBar = nil,
    rows = {},
    emptyText = nil,
    footerText = nil,
    directions = {},
    activeDir = nil, -- session state: the direction on screen (the preference dealsOpenDirection sets it on open)
    withSales = false, -- the preference dealsOnlyWithSales, read on open and on change
    kind = "others", -- session state: the section on screen; the preference dealsOpenKind sets it on open
    showIgnored = false, -- session state: the ignored view (the rows of the ignored items), off each time the window opens
    ignoredIcon = nil, -- the ignore icon of the list header: the toggle of the ignored view
    sortBy =(Model.DEFAULT_SORT and Model.DEFAULT_SORT.by) or "profit",
    sortDesc = not (Model.DEFAULT_SORT and Model.DEFAULT_SORT.descending == false),
    allRows = {},
    filteredRows = {},
    buildHandle = nil,
    isBuilding = false,
    lastAvail = nil,
    eventsRegistered = false,
    nameRefreshPending = false,
}

local function IsShown()
    return S.frame ~= nil and S.frame:IsShown() == true
end

local function CancelBuild()
    if S.buildHandle and S.buildHandle.Cancel then
        S.buildHandle:Cancel()
    end
    S.buildHandle = nil
    S.isBuilding = false
end

-- The item's name in the client language; nil while the client has not answered.
local function NameOf(id)
    local name = Agio.ItemInfo.Name(id)
    if type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

-- The name cell. While the client has not answered, the item is requested once (ItemInfo.Request) and the loading text
-- is shown; the answer comes as ITEM_INFO_LOADED, which redraws the row (OnItemInfoLoaded).
local function ItemNameFor(row)
    local name = NameOf(row.id)
    if name then
        return name
    end
    Agio.ItemInfo.Request(row.id)
    return Strings.T("loading_name")
end

local function FormatMargin(margin)
    if type(margin) ~= "number" then return "--" end
    return string.format("%.0f%%", margin * 100)
end

local function FormatSales(sales)
    if type(sales) ~= "number" then return "--" end
    -- One decimal below 10 a day (3.4); from 10 a whole number, since a decimal adds nothing there (368, not 368.0).
    if sales >= 10 then return string.format("%d", math.floor(sales + 0.5)) end
    return string.format("%.1f", sales)
end

local function FormatAge(row)
    return Strings.AgeText(row.ageSec) or "--"
end

-- A colour of the skin palette (tooltip lines are not skinned frames, so they take a palette token).
local function TokenColor(name, fbR, fbG, fbB)
    local c = Theme.Token(name)
    if type(c) == "table" and c[1] then
        return c[1], c[2], c[3]
    end
    return fbR, fbG, fbB
end

-- The item's icon: the core chain (a known icon first, then the client's), the default question mark while it is not
-- known. The client is asked for the item once when no icon resolves; ITEM_INFO_LOADED redraws the row then.
local function ItemIcon(id)
    local icon = Agio.ItemInfo.ResolveIcon({ id = id }, nil)
    if icon == nil then
        Agio.ItemInfo.Request(id)
    end
    return icon or Agio.ItemInfo.DEFAULT_ICON
end

-- Applies a text role to a cell. The role is applied only when it changes.
local function SetTone(fs, role)
    if fs._arbTone ~= role then
        fs._arbTone = role
        Text.Apply(fs, role)
    end
end

-- A cell is "warn" when its price or age is out of date, "text" otherwise.
local function SetCellTone(fs, warn)
    SetTone(fs, warn and "warn" or "text")
end

-- The margin tier: below MARGIN_THIN a thin margin (warn), from MARGIN_GOOD up a good one (good), "text" in between.
local function MarginRole(margin)
    if type(margin) ~= "number" then return "text" end
    if margin < MARGIN_THIN then return "warn" end
    if margin >= MARGIN_GOOD then return "good" end
    return "text"
end

local function UpdateSortIcons()
    for _, col in ipairs(COLUMNS) do
        local btn = S.headerButtons[col.key]
        if btn and btn._sortIcon then
            if S.sortBy == col.key then
                btn._sortIcon:Show()
                if S.sortDesc then
                    btn._sortIcon:SetTexCoord(0, 1, 0, 1)
                else
                    btn._sortIcon:SetTexCoord(0, 1, 1, 0)
                end
            else
                btn._sortIcon:Hide()
            end
        end
    end
end

local function VisibleRowCount()
    if not S.listBox then return 0 end
    -- During a resize the list's anchored height is not updated yet: it is taken from the body, the same anchors the
    -- list has (LayoutAll), so the rows never run past the list's bottom.
    local listH = S.listBox:GetHeight() or 0
    if S.content and S.listTop then
        local fromContent = (S.content:GetHeight() or 0) - S.listTop - (8 + FOOTER_H + 4)
        if fromContent > 0 then listH = fromContent end
    end
    local h = listH - HEADER_HEIGHT - 4
    if h <= 0 then return 0 end
    return math.max(1, math.floor(h / ROW_HEIGHT))
end

local function RenderRows()
    if not S.frame or not S.listBox then return end
    local avail = S.lastAvail or Model.Availability()
    local ready = S.activeDir and Model.DirectionReady(S.activeDir, avail)

    if not ready then
        for _, rf in ipairs(S.rows) do rf:Hide() end
        if S.scrollBar then S.scrollBar:SetRange(0, 1) end
        if S.emptyText then
            S.emptyText:SetMessage(Strings.T("empty_no_prices"), "sync")
            S.emptyText:Show()
        end
        return
    end

    if S.isBuilding and #S.filteredRows == 0 then
        for _, rf in ipairs(S.rows) do rf:Hide() end
        if S.scrollBar then S.scrollBar:SetRange(0, 1) end
        if S.emptyText then
            S.emptyText:SetMessage(Strings.T("building"), "sync")
            S.emptyText:Show()
        end
        return
    end

    local total = #S.filteredRows
    if total == 0 then
        for _, rf in ipairs(S.rows) do rf:Hide() end
        if S.scrollBar then S.scrollBar:SetRange(0, 1) end
        if S.emptyText then
            S.emptyText:SetMessage(Strings.T(S.showIgnored and "empty_ignored" or "empty_rows"), S.showIgnored and "eyeoff" or "search")
            S.emptyText:Show()
        end
        return
    end

    if S.emptyText then S.emptyText:Hide() end

    local vis = VisibleRowCount()
    if S.scrollBar then
        S.scrollBar:SetRange(total, vis)
    end
    -- A drag of the bar gives a fractional offset (the wheel gives whole rows): the list starts at a whole row.
    local offset = math.floor((S.scrollBar and S.scrollBar:GetOffset()) or 0)
    if offset < 0 then offset = 0 end
    if offset > math.max(0, total - vis) then
        offset = math.max(0, total - vis)
    end

    for i = 1, #S.rows do
        local rf = S.rows[i]
        local idx = offset + i
        if i <= vis and idx <= total then
            local row = S.filteredRows[idx]
            rf._rowData = row
            rf:Show()
            local selected = S.selectedKey ~= nil and row.key == S.selectedKey
            Theme.Selection(rf._bg, selected and 1 or 0)
            if not selected then Theme.Stripe(rf._bg, (idx % 2) == 0) end
            rf._ignoreBtn:SetShown(not S.showIgnored)
            rf._restoreBtn:SetShown(S.showIgnored)
            local cells = rf._cells
            rf._ico:SetTexture(ItemIcon(row.id))
            Text.Fit(cells.name, ItemNameFor(row), (cells.name:GetWidth() or 120) - 4)

            cells.buy:SetText(Agio.Money.FormatCompact(row.buy))
            SetCellTone(cells.buy, row.buyStale)

            cells.sell:SetText(Agio.Money.FormatCompact(row.sell))
            SetCellTone(cells.sell, row.sellStale)

            cells.net:SetText(Agio.Money.FormatCompact(row.net))
            cells.profit:SetText(Agio.Money.FormatCompact(row.profit))
            cells.margin:SetText(FormatMargin(row.margin))
            SetTone(cells.margin, MarginRole(row.margin))
            cells.sales:SetText(FormatSales(row.salesPerDay))
            cells.age:SetText(FormatAge(row))
            SetCellTone(cells.age, row.stale)
        else
            rf._rowData = nil
            rf:Hide()
        end
    end
end

-- The name of a row for the name sort (nil while unknown: the row sorts last).
local function NameForSort(row)
    return NameOf(row.id)
end

local function SortRows()
    Model.Sort(S.filteredRows, S.sortBy, S.sortDesc, NameForSort)
end

-- The header's ignore icon is the toggle of the ignored view: its tooltip is the count of every ignored item of the account,
-- and it is at full strength while the view is on (its rest alpha otherwise; hover keeps working through _restAlpha).
local function UpdateIgnoredControls()
    local btn = S.ignoredIcon
    if not btn then return end
    btn._tooltip = Strings.T("ignored_count")
    btn._restAlpha = S.showIgnored and ICON_ACTIVE_ALPHA or ICON_OPTS.restAlpha
    btn._icon:SetAlpha(btn._restAlpha)
    if Theme.Icons and Theme.Icons.Bind then
        Theme.Icons.Bind(btn._icon, S.showIgnored and "eye" or "eyeoff", S.showIgnored and "acc" or "text")
    end
end

-- The room the trailing control of a row takes: the ignore icon, or the restore button in the ignored view (measured).
local function ActionWidth()
    if S.showIgnored then
        return Kit.LabelsWidth({ Strings.T("btn_restore") }, RESTORE_MIN_W) + 2 * ACTION_MARGIN
    end
    return ACTION_W
end

-- The filter of the rows: the search, the sales preference, the ignored view and one section (kind).
local function FilterOptions(kind)
    local query = S.searchBox and S.searchBox:GetText() or ""
    return {
        withSales = S.withSales,
        kind = kind,
        showHidden = S.showIgnored,
        query = query,
        nameOf = function(row) return Agio.ItemInfo.Name(row.id) end,
    }
end

-- The rows of one section under the current filters: the count of its navigation entry.
local function CountOf(kind)
    return #Model.Filter(S.allRows, FilterOptions(kind))
end

-- The count text of the subtitle: always plural, as the prototype ("1 objetos", "12 objetos").
local function CountText(n)
    return Strings.T("count", n)
end

local function SectionTitle(kind)
    for _, sec in ipairs(SECTIONS) do
        if sec.id == kind then
            return Strings.T(sec.titleKey)
        end
    end
    return ""
end

-- The header of the body: the section name and the subtitle " · N objetos" that follows the route picker. Both are functions,
-- so a change of language writes them again (the count is a translated text too).
local function UpdateHeader()
    if not S.frame then return end
    local kind, rows = S.kind, #S.filteredRows
    S.frame:SetHeader(function() return SectionTitle(kind) end, function()
        return Strings.T("subtitle_count", CountText(rows))
    end)
end

-- The footer status, as the prototype: "<route> · N ignorados", "Actualizando precios: i/n" while a refresh runs.
-- A function, so the status is drawn again when the language changes.
local function StatusText()
    if S.refresh and S.refresh.IsRunning() then
        local done, total = S.refresh.Progress()
        return Strings.T("status_scan", done or 0, total or 0)
    end
    local route = S.activeDir and Strings.DirectionLabel(S.activeDir) or ""
    return Strings.T("status_route", route, #Agio.Deals.Hidden.GetHidden())
end

local function UpdateStatus()
    if S.frame then S.frame:SetStatus(StatusText) end
end

-- Forward declaration: the aside is built with the window (BuildAside) and filled by UpdateAside.
local UpdateAside
local UpdateRefreshState
local LayoutAsideActions

-- Filters and sorts the rows, then draws them. The list goes back to its top unless keepScroll (a refresh of the same list).
-- The subtitle and the navigation counts follow the new rows.
local function ApplyFilterAndSort(keepScroll)
    S.filteredRows = Model.Filter(S.allRows, FilterOptions(S.kind))
    SortRows()
    UpdateSortIcons()
    UpdateIgnoredControls()
    UpdateHeader()
    UpdateStatus()
    UpdateAside()
    if S.frame and S.frame.nav then S.frame.nav:Refresh() end
    if S.scrollBar and not keepScroll then S.scrollBar:SetOffset(0, true) end
    -- The list on screen is what the refresh asks for: its state (dimmed when the list is empty) follows the filters.
    UpdateRefreshState()
    RenderRows()
end

-- The text of the warning banner for an availability, nil when there is no warning. Agio Sync stopped takes
-- precedence over the out-of-date file: its latest data is shown with its age.
local function BannerText(avail)
    if not Model.SyncPresent() then
        return nil
    end
    if avail.syncRunning == false then
        local at = avail.fileAt or avail.lastSyncAt
        local now = _G.time and _G.time() or nil
        if type(at) == "number" and type(now) == "number" then
            return Strings.T("warn_stopped", Strings.AgeText(math.max(0, now - at)))
        end
        return Strings.T("warn_stopped_no_time")
    end
    if avail.stale == true then
        return Strings.T("warn_stale_file")
    end
    return nil
end

-- Writes the banner text (cut to the body width) and reports whether the banner is shown.
local function UpdateBanner(avail)
    local text = BannerText(avail)
    if not text then
        return false
    end
    ---@type number|nil
    local maxW = (S.content:GetWidth() or 0) - 2 * PAD_X
    if maxW <= 0 then maxW = nil end
    Text.Fit(S.warnText, text, maxW)
    return true
end

-- The SYNC badge of the title bar: accent while Agio Sync runs, warning when it is stopped.
local function UpdateSyncBadge(avail)
    if not S.syncBadge then return end
    local role = avail.syncRunning == false and "badge.warn" or "badge.acc"
    if S.syncRole ~= role then
        S.syncRole = role
        Theme.Paint(S.syncBadge, role)
    end
end

local NAME_MIN_W = 60

-- The columns the window drops when the list is too narrow for all of them, the least useful first. It is this layout only: the
-- player's saved choice of columns is not changed.
local FIT_DROP_ORDER = { "age", "sales" }

-- The width a fixed column takes: its header label, or its minimum.
local function FixedColumnWidth(col)
    local btn = S.headerButtons[col.key]
    local labelW = (btn and btn._label and Text.Measure(btn._label, col.minW)) or col.minW
    return math.max(col.minW, labelW + 18)
end

local function FixedWidthOf(cols)
    local w = 0
    for _, col in ipairs(cols) do
        if not col.flex then w = w + FixedColumnWidth(col) end
    end
    return w
end

local function LayoutColumns()
    if not S.listBox or not S.headerBar then return end
    -- The columns end RIGHT_PAD px before the rows' right edge, so the last column (Antigüedad) never sits against the
    -- scroll bar.
    local boxW = (S.listBox:GetWidth() or 700) - 10 - RIGHT_PAD - ActionWidth()
    if boxW < 200 then boxW = 200 end

    local savedCols, _, aligns = VisibleColumns()
    -- The fixed columns keep their width and the name keeps NAME_MIN_W: when they do not fit, the least useful columns go.
    local shownCols = savedCols
    for _, key in ipairs(FIT_DROP_ORDER) do
        if FixedWidthOf(shownCols) <= boxW - NAME_MIN_W then break end
        local kept = {}
        for _, col in ipairs(shownCols) do
            if col.key ~= key then kept[#kept + 1] = col end
        end
        shownCols = kept
    end
    local shown = {}
    for _, col in ipairs(shownCols) do
        shown[col.key] = true
    end
    for _, col in ipairs(COLUMNS) do
        local btn = S.headerButtons[col.key]
        if btn then btn:SetShown(shown[col.key] == true) end
    end

    local fixedW = 0
    for _, col in ipairs(shownCols) do
        if not col.flex then
            col._w = FixedColumnWidth(col)
            fixedW = fixedW + col._w
        end
    end

    -- The name takes what the other columns leave; at the smallest window it keeps NAME_MIN_W px and is cut, the others stay whole.
    local flexW = math.max(NAME_MIN_W, boxW - fixedW)
    local x = 2
    for _, col in ipairs(shownCols) do
        local w = col.flex and flexW or col._w
        col._x = x
        col._actualW = w
        local btn = S.headerButtons[col.key]
        if btn then
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", S.headerBar, "TOPLEFT", x, 0)
            btn:SetSize(w, HEADER_HEIGHT)
            if btn._label then btn._label:SetJustifyH(Agio.GridColumns.Justify(aligns[col.key])) end
        end
        x = x + w
    end

    for i, rf in ipairs(S.rows) do
        rf:ClearAllPoints()
        rf:SetPoint("TOPLEFT", S.listBox, "TOPLEFT", 2, -(HEADER_HEIGHT + 2 + (i - 1) * ROW_HEIGHT))
        rf:SetPoint("TOPRIGHT", S.listBox, "TOPRIGHT", -ROW_RIGHT_INSET, -(HEADER_HEIGHT + 2 + (i - 1) * ROW_HEIGHT))
        rf:SetHeight(ROW_HEIGHT)
        rf._ignoreBtn:ClearAllPoints()
        rf._ignoreBtn:SetPoint("RIGHT", rf, "RIGHT", -ACTION_MARGIN, 0)
        rf._restoreBtn:ClearAllPoints()
        rf._restoreBtn:SetPoint("RIGHT", rf, "RIGHT", -ACTION_MARGIN, 0)
        for _, col in ipairs(COLUMNS) do
            local fs = rf._cells[col.key]
            if fs and shown[col.key] ~= true then
                fs:Hide()
            elseif fs then
                fs:Show()
                fs:SetJustifyH(Agio.GridColumns.Justify(aligns[col.key]))
                -- The name starts after the item icon; the other cells start at their column.
                local textX = col._x + 2
                if col.key == "name" then
                    textX = ICON_LEFT + ICON_SIZE + ICON_GAP
                end
                fs:ClearAllPoints()
                fs:SetPoint("TOPLEFT", rf, "TOPLEFT", textX, 0)
                fs:SetSize(math.max(20, col._actualW - (textX - (col._x + 2)) - 6), ROW_HEIGHT)
            end
        end
    end
end

-- Makes the pool hold at least `count` rows (up to POOL_MAX). Rows are only added, never removed.
local CreateRow

local function EnsureRows(count)
    local want = math.min(POOL_MAX, math.max(POOL_MIN, count))
    for i = #S.rows + 1, want do
        S.rows[i] = CreateRow()
    end
end

-- The price refresh of the open house: a PriceRefresh run of Agio_AH (the same batches, gate and answers as the Buy tab).
-- The button appears only while an Auction House is open and the module is loaded; without Agio_AH there is no run.
local function PriceRefreshModule()
    return Agio.MODULES and Agio.MODULES.PriceRefresh or nil
end

local function OpenHouseKey()
    local AH = Agio.AH
    if not AH or type(AH.GetOpenHouseKey) ~= "function" then
        return nil
    end
    return AH.GetOpenHouseKey()
end

-- The open house is the source or the destination of the route (the refresh reads the open house's prices for the rows).
local function RouteUsesOpenHouse()
    local open = OpenHouseKey()
    return S.activeDir ~= nil and open ~= nil and (open == S.activeDir.from or open == S.activeDir.to)
end

-- Why the refresh cannot run now: the key of its reason text (the tooltip and the toast), nil when it can. The rows are the list
-- on screen (S.filteredRows), so an empty list is a reason too.
local function RefreshBlockKey()
    if not PriceRefreshModule() then
        return "refresh_unavailable"
    end
    if not OpenHouseKey() then
        return "refresh_no_ah"
    end
    if not RouteUsesOpenHouse() then
        return "refresh_route_closed"
    end
    if #S.filteredRows == 0 then
        return "refresh_no_items"
    end
    return nil
end

-- A run that goes on, or waits for the client, is running: its icon is the busy look and a click stops it.
local function RefreshRunning()
    local run = S.refresh
    return run ~= nil and (run.IsRunning() or run.IsWaiting())
end

-- The refresh icon follows its state: the busy look while a run goes on, dimmed with the reason as its tooltip when it cannot run,
-- and the plain tooltip when it can. Called on every change that can move the state (the list, the route, the house, the run).
UpdateRefreshState = function()
    local btn = S.refreshBtn
    if not btn then
        return
    end
    local running = RefreshRunning()
    local blockKey = (not running) and RefreshBlockKey() or nil
    btn._refreshBusy = running
    btn._tooltip = Strings.T(blockKey or "refresh_tip")
    if running then
        btn:SetAlpha(REFRESH_BUSY_ALPHA)
    elseif blockKey then
        btn:SetAlpha(REFRESH_DIM_ALPHA)
    else
        btn:SetAlpha(1)
    end
end

local function LayoutAll()
    if not S.frame or not S.content then return end
    local avail = S.lastAvail or Model.Availability()

    -- The search row: the refresh icon at the right edge, the search box from the left edge up to the icon's gap, both on
    -- one centre line (the row is as tall as the icon).
    if S.refreshBtn then
        S.refreshBtn:ClearAllPoints()
        S.refreshBtn:SetPoint("TOPRIGHT", S.content, "TOPRIGHT", -PAD_X, -SEARCH_TOP)
    end
    if S.searchBox then
        S.searchBox:ClearAllPoints()
        S.searchBox:SetPoint("TOPLEFT", S.content, "TOPLEFT", PAD_X, -(SEARCH_TOP + SEARCH_CENTER))
        if S.refreshBtn then
            S.searchBox:SetPoint("TOPRIGHT", S.refreshBtn, "TOPLEFT", -REFRESH_GAP, -SEARCH_CENTER)
        else
            S.searchBox:SetPoint("TOPRIGHT", S.content, "TOPRIGHT", -PAD_X, -(SEARCH_TOP + SEARCH_CENTER))
        end
        S.searchBox:SetHeight(SEARCH_H)
    end

    local listTop = SEARCH_TOP + REFRESH_BTN + LIST_GAP
    if S.warnBanner then
        if UpdateBanner(avail) then
            S.warnBanner:ClearAllPoints()
            S.warnBanner:SetPoint("TOPLEFT", S.content, "TOPLEFT", PAD_X, -listTop)
            S.warnBanner:SetPoint("TOPRIGHT", S.content, "TOPRIGHT", -PAD_X, -listTop)
            S.warnBanner:SetHeight(WARN_H)
            S.warnBanner:Show()
            listTop = listTop + WARN_H + 4
        else
            S.warnBanner:Hide()
        end
    end

    if S.footerText then
        S.footerText:ClearAllPoints()
        S.footerText:SetPoint("BOTTOMLEFT", S.content, "BOTTOMLEFT", PAD_X, 8)
        S.footerText:SetPoint("BOTTOMRIGHT", S.content, "BOTTOMRIGHT", -PAD_X, 8)
        S.footerText:SetHeight(FOOTER_H)
    end

    if S.listBox then
        S.listTop = listTop
        S.listBox:ClearAllPoints()
        S.listBox:SetPoint("TOPLEFT", S.content, "TOPLEFT", PAD_X, -listTop)
        S.listBox:SetPoint("BOTTOMRIGHT", S.content, "BOTTOMRIGHT", -PAD_X, 8 + FOOTER_H + 4)
        -- The height of the list is known now (anchors): the pool covers every row that fits.
        EnsureRows(VisibleRowCount())
    end

    UpdateSyncBadge(avail)
    UpdateRefreshState()
    LayoutColumns()
    RenderRows()
    if S.aside then LayoutAsideActions() end
end

local function StartDataBuild()
    CancelBuild()
    S.allRows = {}
    S.filteredRows = {}

    local avail = Model.Availability()
    S.lastAvail = avail

    local dir = S.activeDir
    if not dir or not Model.DirectionReady(dir, avail) then
        LayoutAll()
        return
    end

    S.isBuilding = true
    LayoutAll()

    S.buildHandle = Model.StartBuild(dir.from, dir.to, function(rows, failure)
        S.buildHandle = nil
        S.isBuilding = false
        if failure then
            Agio.Log("error", LOG, "rows.build_failed", "Arbitrage build failed; the rows built so far are shown", {
                from = dir.from,
                to = dir.to,
                failure = tostring(failure),
                count = #(rows or {}),
            })
        end
        S.allRows = rows or {}
        ApplyFilterAndSort()
    end)
end

-- Loads the row's item in the Buy tab of the open Auction House window. False when it is closed or Agio_AH is off.
local function ShowInAuctionHouse(row)
    local AH = Agio.UI and Agio.UI.AHFrame
    return AH ~= nil and type(AH.ShowBuyItem) == "function" and AH.ShowBuyItem(row.id) == true
end

-- Opens the row's item in the Auction House window when Agio_AH is on; otherwise a toast says to open it.
local function OpenInAuctionHouse(row)
    if ShowInAuctionHouse(row) then
        return
    end
    Kit.Notify(Strings.T("toast_open_ah"), "info")
end

-- Selects a row: the aside shows its detail.
local function SelectRow(key)
    S.selectedKey = key
    Agio.Log("debug", LOG, "window.selected", "Arbitrage row selected", { selected = key ~= nil })
    UpdateAside()
    RenderRows()
end

local function OnRowClick(rf)
    local row = rf and rf._rowData
    if not row then return end
    -- One click selects the row and looks its item up in the open Auction House. With the Auction House closed the first click
    -- only shows the detail; a click on the selected row says to open it.
    local again = S.selectedKey == row.key
    if not again then
        SelectRow(row.key)
    end
    if again then
        OpenInAuctionHouse(row)
    else
        ShowInAuctionHouse(row)
    end
end

local function OnRowEnter(rf)
    local row = rf and rf._rowData
    if not row then return end
    -- Kit.ShowItemTooltip reads the item from a table (itemID); it returns false when no tooltip was shown.
    if not Kit.ShowItemTooltip(rf, { itemID = row.id }) then return end
    local tip = _G.GameTooltip
    local r, g, b = TokenColor("dim", 0.75, 0.75, 0.78)
    tip:AddLine(Strings.T(row.sellSource == "typical" and "tip_sell_typical" or "tip_sell_lowest"), r, g, b, true)
    if row.stale then
        local r, g, b = TokenColor("warn", 1, 0.72, 0.22)
        tip:AddLine(Strings.T("tip_stale"), r, g, b, true)
    end
    tip:Show()
end

local function OnRowLeave()
    Kit.HideItemTooltip()
end

-- A tooltip for a text button (the icon buttons carry their own). Without a GameTooltip text (a stub client) nothing is shown.
local function ShowButtonTip(owner, text)
    local tip = _G.GameTooltip
    if not tip or type(tip.SetText) ~= "function" then return end
    tip:SetOwner(owner, "ANCHOR_LEFT")
    tip:SetText(text)
    tip:Show()
end

-- Ignores an item: it leaves the list at once, the list keeps its scroll position, and the selection clears when the item was selected.
local function IgnoreRow(row)
    Agio.Deals.Hidden.Hide(row.id, NameOf(row.id))
    if S.selectedKey == row.key then S.selectedKey = nil end
    Kit.HideItemTooltip()
    ApplyFilterAndSort(true)
end

local function OnIgnoreClick(rf)
    local row = rf and rf._rowData
    if not row then return end
    IgnoreRow(row)
end

-- Restores the row's item in the ignored view: it leaves that view and is listed again in the normal one.
local function OnRestoreClick(rf)
    local row = rf and rf._rowData
    if not row then return end
    Agio.Deals.Hidden.Unhide(row.id)
    ApplyFilterAndSort(true)
end

-- The name of a house key in the client's language (the house_<key> strings, as Strings.HouseName).
local function HouseLabel(key)
    return Strings.T("house_" .. tostring(key))
end

-- The detail panel (the shell's aside) of the selected row, as the prototype: the profit with its margin and sales, the
-- chart of the lowest published price, the buy and sell prices with their age, the lowest price of each house, and the
-- two actions. The shell builds it once (BuildAside); UpdateAside fills it for the selected row.
local ASIDE_ICON = 24
local ASIDE_CHART_H = 64
local ASIDE_ROW_H = 16
local ASIDE_BTN_H = 24
local HOUSE_ORDER = { "horde", "alliance", "neutral" }

-- The selected row while it is listed: a filter or the ignored view can hide it, and then there is none.
local function SelectedRow()
    if not S.selectedKey then return nil end
    for _, row in ipairs(S.filteredRows or {}) do
        if row.key == S.selectedKey then return row end
    end
    return nil
end

-- A text across the panel at the height y. With an anchor, y counts down from the anchor's bottom edge (the rows under the chart
-- move with the chart, which shrinks when the panel is short).
local function AddLine(parent, y, role, size, anchor)
    local fs = Text.Create(parent, role, size)
    fs:SetPoint("TOPLEFT", anchor or parent, anchor and "BOTTOMLEFT" or "TOPLEFT", 0, -y)
    fs:SetPoint("TOPRIGHT", anchor or parent, anchor and "BOTTOMRIGHT" or "TOPRIGHT", 0, -y)
    fs:SetJustifyH("LEFT")
    return fs
end

-- A label on the left and a value on the right, at the height y (see AddLine for the anchor).
local function AddPair(parent, y, labelRole, valueRole, size, anchor)
    local label = Text.Create(parent, labelRole, size)
    label:SetPoint("TOPLEFT", anchor or parent, anchor and "BOTTOMLEFT" or "TOPLEFT", 0, -y)
    local value = Text.Create(parent, valueRole, size)
    value:SetPoint("TOPRIGHT", anchor or parent, anchor and "BOTTOMRIGHT" or "TOPRIGHT", 0, -y)
    value:SetJustifyH("RIGHT")
    return { label = label, value = value }
end

-- An empty state (the prototype's .empty): its icon (28 px, muted) over its text, both centred in the box.
local EMPTY_ICON, EMPTY_GAP, EMPTY_LINE_H, EMPTY_PAD_X = 28, 8, 16.8, 20

--- Lays the icon and the text of an empty state out, centred in its box; the text is `width` wide.
local function LayoutEmpty(box, width)
    box.text:SetWidth(math.max(40, width))
    local textH = box.text:GetStringHeight()
    if type(textH) ~= "number" or textH < 1 then
        textH = EMPTY_LINE_H
    end
    local total = EMPTY_ICON + EMPTY_GAP + textH
    box.icon:ClearAllPoints()
    box.icon:SetPoint("TOP", box, "CENTER", 0, total / 2)
    box.text:ClearAllPoints()
    box.text:SetPoint("TOP", box.icon, "BOTTOM", 0, -EMPTY_GAP)
end

---@class AgioDealsEmptyState: Frame
---@field icon Texture
---@field text FontString
---@field SetMessage fun(self: AgioDealsEmptyState, text: string, newIcon: string|nil)
--- An empty state with the icon `iconName` (a Theme.Icons name). SetMessage sets its text and centres it again; the box
--- must have its size (or its anchors) before the first SetMessage.
---@param parent Frame
---@param iconName string
---@return AgioDealsEmptyState box
local function NewEmptyState(parent, iconName)
    local Theme = Agio.Theme
    local box = _G.CreateFrame("Frame", nil, parent)
    ---@cast box AgioDealsEmptyState
    box.icon = box:CreateTexture(nil, "ARTWORK")
    box.icon:SetSize(EMPTY_ICON, EMPTY_ICON)
    if Theme.Icons then
        Theme.Icons.Bind(box.icon, iconName, "muted")
    end
    box.text = Theme.CreateText(box, "body", "muted")
    box.text:SetJustifyH("CENTER")
    box.text:SetWordWrap(true)
    --- Sets the text, and the icon when `newIcon` is given, then centres the state again.
    function box.SetMessage(self, text, newIcon)
        if newIcon and Theme.Icons then
            Theme.Icons.Bind(self.icon, newIcon, "muted")
        end
        self.text:SetText(text)
        LayoutEmpty(self, self:GetWidth() - 2 * EMPTY_PAD_X)
    end
    return box
end

local function BuildAside(body)
    local A = {}
    A.empty = NewEmptyState(body, "info")
    A.empty:SetAllPoints(body)

    local detail = _G.CreateFrame("Frame", nil, body)
    detail:SetAllPoints(body)
    A.detail = detail

    A.icon = detail:CreateTexture(nil, "ARTWORK")
    A.icon:SetSize(ASIDE_ICON, ASIDE_ICON)
    A.icon:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, 0)
    A.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    A.name = Text.Create(detail, "text", 13)
    A.name:SetPoint("TOPLEFT", detail, "TOPLEFT", ASIDE_ICON + 8, -4)
    A.name:SetPoint("TOPRIGHT", detail, "TOPRIGHT", 0, -4)
    A.name:SetJustifyH("LEFT")

    local y = ASIDE_ICON + 10
    A.gainLabel = AddLine(detail, y, "dim", 10)
    y = y + 14
    A.gainValue = AddLine(detail, y, "text", 20)
    y = y + 26
    A.gainSub = AddLine(detail, y, "dim", 11)
    y = y + 20
    A.slowLine = AddLine(detail, y, "warn", 11)
    A.slowLine:Hide()
    A.slowTop = y
    A.chart = Agio.UI.ChartWidget.Create(detail)
    A.chart:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, -y)
    A.chart:SetPoint("TOPRIGHT", detail, "TOPRIGHT", 0, -y)
    A.chart:SetHeight(ASIDE_CHART_H)
    A.chartTop = y
    -- The rows under the chart count down from its bottom edge: LayoutAsideActions shrinks the chart when the panel is short.
    local below = 4
    A.chartCaption = AddLine(detail, below, "dim", 10, A.chart)
    below = below + 18
    A.buy = AddPair(detail, below, "dim", "text", 11, A.chart)
    below = below + ASIDE_ROW_H
    A.sell = AddPair(detail, below, "dim", "text", 11, A.chart)
    below = below + ASIDE_ROW_H
    A.net = AddPair(detail, below, "dim", "text", 11, A.chart)
    below = below + ASIDE_ROW_H
    A.deposit = AddPair(detail, below, "dim", "text", 11, A.chart)
    below = below + ASIDE_ROW_H
    A.seen = AddPair(detail, below, "dim", "text", 11, A.chart)
    below = below + ASIDE_ROW_H + 2
    A.stale = AddLine(detail, below, "warn", 11, A.chart)
    below = below + 16
    A.note = AddLine(detail, below, "dim", 10, A.chart)
    below = below + 18
    A.housesHead = AddPair(detail, below, "dim", "dim", 10, A.chart)
    below = below + ASIDE_ROW_H
    A.houses = {}
    for i = 1, #HOUSE_ORDER do
        A.houses[i] = AddPair(detail, below, "text", "text", 11, A.chart)
        below = below + ASIDE_ROW_H
    end
    A.belowChart = below

    -- The actions sit at the bottom of the panel: search the item in the Auction House, or ignore it.
    A.findBtn = Theme.Button.Create(detail, { text = "", width = 80, height = ASIDE_BTN_H, variant = "primary", onClick = function()
        local row = SelectedRow()
        if row then OpenInAuctionHouse(row) end
    end })
    A.ignoreBtn = Theme.Button.Create(detail, { text = "", width = 80, height = ASIDE_BTN_H, onClick = function()
        local row = SelectedRow()
        if row then IgnoreRow(row) end
    end })
    S.aside = A
    LayoutAsideActions()
end

-- Lays the two actions of the aside out: each one is as wide as its label (measured, so the text size and the language decide
-- it), the search action at the left and the ignore action at the right of one row. When the two labels do not fit side by
-- side, the ignore action sits above the search action, both at the left.
local ASIDE_ACTION_GAP = 8
local ASIDE_CHART_MIN_H = 32 -- the least height of the price chart; below it the chart is hidden
LayoutAsideActions = function()
    local A = S.aside
    if not (A and A.findBtn and A.ignoreBtn) then return end
    local detail = A.findBtn:GetParent()
    Theme.FitButton(A.findBtn, 0)
    Theme.FitButton(A.ignoreBtn, 0)
    local panelW = detail and detail:GetWidth() or 0
    local findW, ignoreW = A.findBtn:GetWidth() or 0, A.ignoreBtn:GetWidth() or 0
    A.findBtn:ClearAllPoints()
    A.findBtn:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", 0, 0)
    A.ignoreBtn:ClearAllPoints()
    local stacked = findW + ASIDE_ACTION_GAP + ignoreW > panelW
    if not stacked then
        A.ignoreBtn:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", 0, 0)
    else
        A.ignoreBtn:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", 0, ASIDE_BTN_H + ASIDE_ACTION_GAP)
    end
    -- The chart gives up the height the stack and the actions do not leave: the panel never draws a row over an action.
    local H = detail:GetHeight() or 0
    if H > 0 and A.chart and A.chartTop and A.belowChart then
        local actionsH = (stacked and (2 * ASIDE_BTN_H + ASIDE_ACTION_GAP) or ASIDE_BTN_H) + ASIDE_ACTION_GAP
        local room = H - A.chartTop - A.belowChart - actionsH
        -- Below the least height the chart would be an empty box: it is hidden, and the rows under it move up.
        local chartH = math.min(ASIDE_CHART_H, room)
        if chartH < ASIDE_CHART_MIN_H then chartH = 0 end
        A.chart:SetHeight(chartH)
        A.chart:SetShown(chartH > 0)
    end
end

-- Fills the aside for the selected row; without a selection the panel shows its empty state.
UpdateAside = function()
    local A = S.aside
    if not A then return end
    local row = SelectedRow()
    local dir = S.activeDir
    A.empty:SetMessage(Strings.T("aside_empty"))
    A.empty:SetShown(row == nil)
    A.detail:SetShown(row ~= nil and dir ~= nil)
    if not row or not dir then return end

    A.icon:SetTexture(ItemIcon(row.id))
    Text.Fit(A.name, ItemNameFor(row), (A.name:GetWidth() or 150) - 4)

    A.gainLabel:SetText(Strings.T("aside_gain"))
    A.gainValue:SetText(Agio.Money.FormatCompact(row.profit, true))
    Text.Apply(A.gainValue, row.profit > 0 and "good" or "warn", 20)
    local sales = type(row.salesPerDay) == "number"
        and Strings.T("aside_sales_day", FormatSales(row.salesPerDay))
        or Strings.T("aside_no_sales")
    A.gainSub:SetText(Strings.T("aside_margin", FormatMargin(row.margin), sales))

    local PE = Agio.PriceEngine
    local isSlow = PE and type(PE.IsSlowSeller) == "function" and PE.IsSlowSeller(row.salesPerDay) == true
    local chartTop = A.slowTop
    if isSlow then
        A.slowLine:SetText(Strings.T("aside_slow"))
        A.slowLine:Show()
        chartTop = A.slowTop + ASIDE_ROW_H
    else
        A.slowLine:SetText("")
        A.slowLine:Hide()
    end
    if A.chartTop ~= chartTop then
        A.chartTop = chartTop
        A.chart:ClearAllPoints()
        A.chart:SetPoint("TOPLEFT", A.detail, "TOPLEFT", 0, -chartTop)
        A.chart:SetPoint("TOPRIGHT", A.detail, "TOPRIGHT", 0, -chartTop)
    end
    local itemId = row.id
    S.chartDrawSeq = (S.chartDrawSeq or 0) + 1
    local mySeq = S.chartDrawSeq
    local function CommitChart()
        if mySeq ~= S.chartDrawSeq or not IsShown() then return end
        local engine = Agio.PriceEngine
        if engine and engine.EnsureHistory then
            engine.EnsureHistory("deals.chart")
        elseif Agio.HistoryStore and Agio.HistoryStore.Ensure then
            Agio.HistoryStore.Ensure("deals.chart")
        end
        if mySeq ~= S.chartDrawSeq or not IsShown() then return end
        local series = engine and engine.GetSeries and engine.GetSeries(itemId, "7D") or {}
        A.chart:SetData(series, nil, { identity = tostring(itemId) .. "|7D" })
        if A.chart.SetVisibleSeries then
            A.chart:SetVisibleSeries({ lowest = true, typical = false, longTerm = false })
        end
    end
    local timer = _G.C_Timer
    if timer and type(timer.After) == "function" then
        -- Draw any already-loaded series on the next frame and load Agio_History without stalling the open/click frame.
        timer.After(0, CommitChart)
    elseif PE then
        CommitChart()
    end
    A.chartCaption:SetText(Strings.T("aside_chart"))

    A.buy.label:SetText(Strings.T("aside_buy_in", HouseLabel(dir.from)))
    A.buy.value:SetText(Agio.Money.FormatCompact(row.buy))
    Text.Apply(A.buy.value, row.buyStale and "warn" or "text", 11)
    A.sell.label:SetText(Strings.T("aside_sell_in", HouseLabel(dir.to)))
    A.sell.value:SetText(Agio.Money.FormatCompact(row.sell))
    Text.Apply(A.sell.value, row.sellStale and "warn" or "text", 11)
    A.net.label:SetText(Strings.T("aside_net", Agio.Money.CutPctFor(dir.to)))
    A.net.value:SetText(Agio.Money.FormatCompact(row.net))
    local dep = Model.EstimateDeposit(row, dir.to)
    A.deposit.label:SetText(Strings.T("aside_deposit", Model.DEPOSIT_HOURS))
    if dep ~= nil then
        A.deposit.value:SetText(Agio.Money.FormatCompact(dep))
        Text.Apply(A.deposit.value, "text", 11)
    else
        A.deposit.value:SetText(Strings.T("aside_no_data"))
        Text.Apply(A.deposit.value, "dim", 11)
    end
    A.seen.label:SetText(Strings.T("aside_seen"))
    A.seen.value:SetText(FormatAge(row))
    Text.Apply(A.seen.value, row.stale and "warn" or "text", 11)
    A.stale:SetText(row.stale and Strings.T("aside_stale") or "")
    A.note:SetText(Strings.T(row.sellSource == "typical" and "tip_sell_typical" or "tip_sell_lowest"))

    local prices = PE and PE.GetHousePrices and PE.GetHousePrices(row.id) or {}
    A.housesHead.label:SetText(Strings.T("aside_houses"))
    A.housesHead.value:SetText(Strings.T("aside_price"))
    for i, house in ipairs(HOUSE_ORDER) do
        local p = prices[house]
        A.houses[i].label:SetText(HouseLabel(house))
        A.houses[i].value:SetText(p and type(p.copper) == "number" and Agio.Money.FormatCompact(p.copper) or Strings.T("aside_no_price"))
    end

    A.findBtn:SetText(Strings.T("aside_find"))
    A.ignoreBtn:SetText(Strings.T("btn_ignore"))
    LayoutAsideActions()
end

CreateRow = function()
    local rf = _G.CreateFrame("Button", nil, S.listBox) ---@cast rf ArbRow
    rf:EnableMouse(true)
    local bg = rf:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(rf)
    rf._bg = bg
    local ico = rf:CreateTexture(nil, "ARTWORK")
    ico:SetSize(ICON_SIZE, ICON_SIZE)
    ico:SetPoint("LEFT", rf, "LEFT", ICON_LEFT, 0)
    ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    rf._ico = ico
    rf._cells = {}
    for _, col in ipairs(COLUMNS) do
        local fs = Text.Create(rf, "cell")
        fs:SetJustifyH("RIGHT") -- LayoutColumns gives each visible column its alignment
        fs:SetWordWrap(false)
        rf._cells[col.key] = fs
    end
    rf._ignoreBtn = Kit.CreateIgnoreButton(rf, ACTION_ICON, Strings.T("btn_ignore"), function() OnIgnoreClick(rf) end, ICON_OPTS)
    rf._ignoreBtn:Hide()
    rf._restoreBtn = Theme.Button.Create(rf, { text = Strings.T("btn_restore"), width = RESTORE_MIN_W, height = RESTORE_H, onClick = function() OnRestoreClick(rf) end })
    Kit.FitButtonToLabels(rf._restoreBtn, { Strings.T("btn_restore") }, RESTORE_MIN_W)
    rf._restoreBtn:SetScript("OnEnter", function(self) ShowButtonTip(self, Strings.T("btn_restore")) end)
    rf._restoreBtn:SetScript("OnLeave", function() Kit.HideItemTooltip() end)
    rf._restoreBtn:Hide()
    rf:SetScript("OnClick", OnRowClick)
    rf:SetScript("OnEnter", OnRowEnter)
    rf:SetScript("OnLeave", OnRowLeave)
    rf:Hide()
    return rf
end

-- Redraws the visible rows after item names arrived. The filter and the sort run again: a sort by name changes the order of
-- the rows, and an item whose record arrived (its kind) joins or leaves its section. The scroll position stays. Several answers
-- in one frame make one redraw.
local RefreshNames

local function ScheduleNameRefresh()
    if S.nameRefreshPending then return end
    S.nameRefreshPending = true
    local timer = _G.C_Timer
    if timer and type(timer.After) == "function" then
        timer.After(0, RefreshNames)
    else
        RefreshNames()
    end
end

RefreshNames = function()
    S.nameRefreshPending = false
    if not IsShown() then return end
    ApplyFilterAndSort(true)
end

-- Whether a row of the current build is for this item (only those can join or leave a section).
local function IsBuildRow(id)
    for i = 1, #S.allRows do
        if S.allRows[i].id == id then return true end
    end
    return false
end

-- ITEM_INFO_LOADED: an item the client was asked for is ready. A row of this item may join or leave its section (its kind is
-- known now) or the ignored view, so the list is filtered again. Otherwise only a visible row that shows the item is redrawn.
local function OnItemInfoLoaded(itemID)
    if not IsShown() then return end
    local id = tonumber(itemID)
    if not id then return end
    if IsBuildRow(id) then
        ScheduleNameRefresh()
        return
    end
    for _, rf in ipairs(S.rows) do
        local row = rf._rowData
        if row and row.id == id and rf:IsShown() then
            ScheduleNameRefresh()
            return
        end
    end
end

-- The directions the window offers now: the ones on in the preferences (dealsDirections). Model.EnabledDirections keeps every
-- direction when the preferences have none on.
local function ShownDirections()
    return Model.EnabledDirections(S.directions, Agio.Config.Get("dealsDirections"))
end

-- The route picker's entries are the directions on, in their order. The picker keeps its own list, so the list is refilled
-- in place and the picker shows the active direction.
local function RefillRoutePicker()
    if not S.routePicker then return end
    local list = ShownDirections()
    for i = #S.routeItems, 1, -1 do
        S.routeItems[i] = nil
    end
    for i, dir in ipairs(list) do
        S.routeItems[i] = { id = dir.key, label = Strings.DirectionLabel(dir) or dir.key }
    end
    S.routePicker:SetValue(S.activeDir and S.activeDir.key or nil)
end

-- A route picked in the subtitle: session state, and its data is built.
local function SelectDirection(key)
    for _, dir in ipairs(S.directions) do
        if dir.key == key then
            S.activeDir = dir
            S.selectedKey = nil
            StartDataBuild()
            return
        end
    end
end

-- Keeps the route picker in step with the preferences. When the active direction is no longer on, the first one on becomes
-- active. Returns true when the active direction changed: the caller builds its data.
local function SyncRoutes()
    if not S.routePicker then return false end
    local before = S.activeDir and S.activeDir.key or nil
    local list = ShownDirections()
    local stillShown = false
    for _, dir in ipairs(list) do
        if S.activeDir and dir.key == S.activeDir.key then
            stillShown = true
        end
    end
    if not stillShown then
        S.activeDir = list[1]
    end
    RefillRoutePicker()
    return (S.activeDir and S.activeDir.key or nil) ~= before
end

-- The ignored view on and off: the header's ignore icon switches it (session state, off each time the window opens).
local function ToggleIgnoredView()
    S.showIgnored = not S.showIgnored
    Agio.Log("debug", LOG, "window.ignored_view", "Arbitrage ignored view switched", { shown = S.showIgnored })
    ApplyFilterAndSort()
    LayoutAll()
end

-- Why the refresh may not go on now: the Full Scan or the Sniper owns the auction queries, or another price refresh
-- (the Buy tab or the quick list) is running. nil when it may.
local function RefreshGuard()
    local scanner = Agio.AuctionScanner
    local status = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
    if status and status.state ~= "idle" then
        return "fullscan"
    end
    local sniper = Agio.MODULES and Agio.MODULES.SniperEngine
    if sniper and sniper.IsActive and sniper.IsActive() then
        return "sniper"
    end
    local PR = PriceRefreshModule()
    if PR and PR.IsRunning then
        if PR.IsRunning("buy") then return "buy_tab" end
        if PR.IsRunning("quick") then return "quick_list" end
        if PR.IsRunning("sell") then return "sell_tab" end
    end
    return nil
end

-- The one run of the window. Its answers update HouseLatest through the Auction House window's browse handler, and the
-- rows follow through the live prices (Agio.PriceFeed, M.OnHousePricesUpdated). `apply` therefore has nothing to do here.
local function EnsureRefreshRun()
    if S.refresh then
        return S.refresh
    end
    local PR = PriceRefreshModule()
    if not PR or type(PR.New) ~= "function" then
        return nil
    end
    S.refresh = PR.New({
        owner = "deals",
        now = function() return _G.GetTime and _G.GetTime() or 0 end,
        after = function(sec, fn)
            if _G.C_Timer and type(_G.C_Timer.After) == "function" then
                _G.C_Timer.After(sec, fn)
            end
        end,
        send = function(itemKeys) return Agio.AH.Query.SearchItemKeys(itemKeys) end,
        apply = function() end,
        guard = RefreshGuard,
        waiting = function()
            local gate = Agio.AH.Gate
            return gate and type(gate.HasWaitingUser) == "function" and gate.HasWaitingUser() or false
        end,
        onProgress = function()
            UpdateRefreshState()
            UpdateStatus()
        end,
        onStop = function(reason)
            UpdateRefreshState()
            UpdateStatus()
            Agio.Log("info", LOG, "refresh.stopped", "Arbitrage price refresh ended", { reason = reason })
        end,
    })
    return S.refresh
end

-- The refresh of the list on screen: the rows the window shows now (S.filteredRows, the section, the search, the sales filter and
-- the ignored view), in their order, with no cap. PR.Entries copies them at the start, so the rows that change or leave during the
-- run do not cut it.
local function StartDealsRefresh()
    local run = S.refresh
    -- A second click stops a run that goes on or waits, whatever its state now.
    if run and RefreshRunning() then
        run.Stop("second_click")
        UpdateRefreshState()
        return
    end
    local blockKey = RefreshBlockKey()
    if blockKey then
        Agio.Log("debug", LOG, "refresh.blocked", "Arbitrage price refresh not started", { reason = blockKey })
        Kit.Notify(Strings.T(blockKey), blockKey == "refresh_no_items" and "info" or "warn")
        return
    end
    local PR = PriceRefreshModule()
    run = EnsureRefreshRun()
    if not PR or not run then
        return
    end
    local list = PR.Entries(S.filteredRows, nil)
    if #list == 0 then
        Kit.Notify(Strings.T("refresh_no_items"), "info")
        return
    end
    local result, reason = run.StartWhenFree(list, "deals")
    if result == false then
        UpdateRefreshState()
        if reason == "empty" then
            Kit.Notify(Strings.T("refresh_no_items"), "info")
        elseif reason ~= nil then
            Kit.Notify(Strings.T("refresh_refused"), "warn")
        end
        return
    end
    UpdateRefreshState()
    Agio.Log("info", LOG, "refresh.started", "Arbitrage price refresh started", {
        house = OpenHouseKey(), items = #list, state = result,
    })
end

-- The title bar controls: the SYNC badge, at the right, left of the close button. The refresh icon is in the search row.
local function BuildTitleExtra(extra)
    local badge = _G.CreateFrame("Frame", nil, extra)
    badge:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
    badge:SetHeight(BADGE_H)
    S.syncBadge = badge
    S.syncRole = nil
    local label = Text.Create(badge, "small", 10)
    label:SetPoint("CENTER", badge, "CENTER", 0, 0)
    label:SetText(Strings.T("menu_tag_sync"))
    S.syncBadgeText = label
    badge:SetWidth((Theme.MeasureText(label) or 0) + 2 * BADGE_PAD)
end

-- The sections as the shell navigation reads them: the names and the counts follow the language and the rows (functions).
local function SectionDefs()
    local defs = {}
    for i, sec in ipairs(SECTIONS) do
        defs[i] = {
            id = sec.id,
            label = function() return Strings.T(sec.titleKey) end,
            rail = function() return Strings.T(sec.railKey) end,
            icon = sec.icon,
            count = function() return CountOf(sec.id) end,
        }
    end
    return defs
end

-- A section of the navigation is chosen (a click, or the window opens on it): the rows of that section are shown.
local function OnSection(id)
    S.kind = id
    Agio.Log("debug", LOG, "window.section", "Arbitrage section changed", { kind = id })
    ApplyFilterAndSort()
end

---@return AgioThemeWindowFrame
local function BuildWindow()
    if S.frame then return S.frame end

    local frame = Theme.Window.Create({
        key = "deals",
        name = "AgioDealsFrame",
        title = Strings.T("title"),
        sections = SectionDefs(),
        titleExtra = BuildTitleExtra,
        onSection = OnSection,
        relayout = function() if IsShown() then LayoutAll() end end,
        status = StatusText,
        aside = function(body) BuildAside(body) end,
        -- Escape goes through RegisterEscClose below (deferred out of combat), not through the shell.
        escape = false,
        onClose = function()
            CancelBuild()
            if S.refresh then S.refresh.Stop("window_closed") end
        end,
    })
    S.frame = frame
    S.content = frame.content
    Theme.Window.RegisterEscClose(frame)
    frame:HookScript("OnHide", function()
        if S.refresh then S.refresh.Stop("window_hidden") end
    end)

    -- The rows show the age of each price too, so a reading that left the price as it was counts. Show builds the rows again.
    Agio.PriceFeed.Subscribe("deals", {
        frame = frame,
        usesHouse = function(houseKey)
            return S.activeDir ~= nil and (houseKey == S.activeDir.from or houseKey == S.activeDir.to)
        end,
        everyReading = true,
        readsOnShow = true,
        interval = 0.2,
        onChange = function(keys) Agio.UI.DealsWindow.OnHousePricesUpdated(keys) end,
    })

    S.directions = Model.Directions()

    -- The route is the minimal picker in the subtitle (as Accounting's period): the route as underlined text with a chevron,
    -- opening a menu of the directions on. The subtitle's count follows it.
    S.routePicker = Theme.Choice.CreateMinimalPicker(frame.header, S.routeItems, nil, SelectDirection, {
        header = Strings.T("route_header"),
        tooltip = Strings.T("route_tip"),
    })
    S.routePicker:SetPoint("TOPLEFT", frame.headerTitle, "BOTTOMLEFT", 0, -2)
    frame.headerPicker = S.routePicker

    -- Search over the item names, through the shared matcher (Agio.ItemMatch): plain words, ";" separates searches.
    S.searchBox = Theme.Fields.CreateSearchBox(frame.content, {
        width = 170,
        height = SEARCH_H,
        placeholder = Strings.T("search_placeholder"),
        tip = Agio.Strings.T("theme", "search_tip"),
    })
    S.searchBox:HookScript("OnTextChanged", function()
        ApplyFilterAndSort()
    end)

    -- The refresh of the list's prices, at the right of the search box (the Buy list's refresh icon). Always shown: dimmed with its
    -- reason when it cannot run (UpdateRefreshState).
    S.refreshBtn = Kit.CreateIgnoreButton(frame.content, REFRESH_BTN, Strings.T("refresh_tip"), StartDealsRefresh, {
        iconName = "refresh", iconSize = REFRESH_ICON, restAlpha = REFRESH_REST_ALPHA,
    })

    S.warnBanner = _G.CreateFrame("Frame", nil, frame.content)
    S.warnText = Text.Create(S.warnBanner, "warn", 11)
    S.warnText:SetAllPoints(S.warnBanner)
    S.warnText:SetJustifyH("LEFT")

    local listBox = Theme.Panels.Create(frame.content, "inset")
    S.listBox = listBox
    -- Nothing of the list draws outside it, also for a frame while a resize is being laid out.
    listBox:SetClipsChildren(true)

    local headerBar = _G.CreateFrame("Frame", nil, listBox)
    headerBar:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -2)
    headerBar:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -HEADER_RIGHT_INSET, -2)
    headerBar:SetHeight(HEADER_HEIGHT)
    S.headerBar = headerBar

    for _, col in ipairs(COLUMNS) do
        local btn = _G.CreateFrame("Button", nil, headerBar) ---@cast btn ArbHeaderButton
        Theme.Paint(btn, "table.header")
        local lbl = Text.Create(btn, "colhead")
        lbl:SetText(Strings.T(col.labelKey))
        lbl:SetJustifyH("RIGHT") -- LayoutColumns gives each visible column its alignment
        lbl:SetPoint("LEFT", btn, "LEFT", 4, 0)
        lbl:SetPoint("RIGHT", btn, "RIGHT", -12, 0)
        btn._label = lbl
        Kit.InstallColumnTip(btn, function() return ColumnTip(col.key) end)

        local icon = btn:CreateTexture(nil, "OVERLAY")
        icon:SetSize(8, 8)
        icon:SetPoint("RIGHT", btn, "RIGHT", -3, 0)
        icon:SetTexture(Kit.Icons.sort_arrow)
        icon:Hide()
        btn._sortIcon = icon

        btn:SetScript("OnClick", function()
            if S.sortBy == col.key then
                S.sortDesc = not S.sortDesc
            else
                S.sortBy = col.key
                S.sortDesc = col.key ~= "name"
            end
            ApplyFilterAndSort()
        end)
        S.headerButtons[col.key] = btn
    end

    -- The ignore icon of the header sits over the rows' ignore icons (same size, same right edge). Its click switches the
    -- ignored view on and off; its tooltip is the count of the ignored items (UpdateIgnoredControls).
    S.ignoredIcon = Kit.CreateIgnoreButton(headerBar, ACTION_ICON, "", ToggleIgnoredView, ICON_OPTS)
    S.ignoredIcon:SetPoint("RIGHT", headerBar, "RIGHT", HEADER_ICON_X, 0)

    -- The bar runs down the right edge of the list, below the column header. The rows and the header stop at 8 px from
    -- the right edge, so they never draw under it (the bar is 5 px wide, 2 px from the edge).
    S.scrollBar = Kit.CreateSlimScrollBar(listBox, {
        width = SCROLL_W,
        onScroll = function() RenderRows() end,
    })
    if S.scrollBar then
        S.scrollBar:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -2, -HEADER_BOTTOM)
        S.scrollBar:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -2, 2)
        S.scrollBar:SetFrameLevel(listBox:GetFrameLevel() + 5)
    end

    listBox:EnableMouseWheel(true)
    listBox:SetScript("OnMouseWheel", function(_, delta)
        if not S.scrollBar then return end
        local cur = S.scrollBar:GetOffset() or 0
        S.scrollBar:SetOffset(cur - delta * 3)
    end)

    EnsureRows(POOL_MIN)

    S.emptyText = NewEmptyState(listBox, "search")
    S.emptyText:SetAllPoints(listBox)

    S.footerText = Text.Create(frame.content, "dim", 11)
    S.footerText:SetJustifyH("LEFT")
    S.footerText:SetText(Strings.T("footer_deposit"))

    -- A resize changes the number of rows that fit: LayoutAll grows the pool and places every row again.
    frame:HookScript("OnSizeChanged", function()
        Agio.Theme.Window.Resized(frame, "deals.layout", LayoutAll)
    end)

    if not S.eventsRegistered then
        S.eventsRegistered = true
        -- A hidden window lays out on its next show (Show builds the rows): a font or theme change does no work for it.
        Text.OnFontsChanged(function() if IsShown() then LayoutAll() end end)
        Theme.OnChange(function() if IsShown() then LayoutAll() end end)
    end

    return frame
end

-- The open house changed (or the window opened/closed): the refresh button follows it. The run ends when the house
-- closes, because its searches no longer have an answer.
if Agio.Events and Agio.Events.RegisterWoWEvent then
    Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", function()
        UpdateRefreshState()
        if IsShown() then LayoutAll() end
    end)
    Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
        if S.refresh then S.refresh.Stop("ah_closed") end
        UpdateRefreshState()
        if IsShown() then LayoutAll() end
    end)
end
if Agio.Events and Agio.Events.On then
    Agio.Events.On("AH_HOUSE_CHANGED", function()
        UpdateRefreshState()
        if IsShown() then LayoutAll() end
    end)
end

local M = {}

function M.IsShown()
    return IsShown()
end

--- The zones the guided tour lights (UI/Tours/Deals.lua), as they are now. A zone the window has not built is nil; a built one
--- is returned even when hidden, and the tour checks that it is shown.
---@return table<string, any>
function M.TourParts()
    local frame = S.frame
    if not frame then return {} end
    return {
        route = S.routePicker,
        sections = frame.nav,
        search = S.searchBox,
        columns = S.headerBar,
        refresh = S.refreshBtn,
        detail = frame.aside,
        ignore = S.ignoredIcon,
        rows = S.rows,
        empty = S.emptyText,
    }
end

--- Opens the window.
---@return boolean shown
function M.Show()
    local frame = BuildWindow()
    -- The preferences set what the window opens with: the direction, the section and the sales filter. The route picker and
    -- the navigation switch the direction and the section on the fly until the window closes.
    S.withSales = Agio.Config.Get("dealsOnlyWithSales") == true
    S.kind = Model.OpenKind(Agio.Config.Get("dealsOpenKind"))
    S.showIgnored = false
    S.selectedKey = nil
    S.activeDir = Model.OpenDirection(ShownDirections(), Agio.Config.Get("dealsOpenDirection"))
    RefillRoutePicker()
    frame:SetSection(S.kind)
    UpdateIgnoredControls()
    UpdateStatus()
    UpdateAside()
    UpdateRefreshState()
    frame:Show()
    Agio.Log("info", LOG, "window.shown", "Arbitrage window shown", {
        direction = S.activeDir and S.activeDir.key or "none",
        kind = S.kind,
        withSales = S.withSales,
    })
    StartDataBuild()
    return true
end

function M.Hide()
    CancelBuild()
    if S.refresh then S.refresh.Stop("window_hidden") end
    if S.frame then
        S.frame:Hide()
    end
end

-- A theme change lays the open window out again under the new title bar (LayoutAll); a hidden one on its next show.
_G.Agio.Theme.Windows.Register("deals", {
    close = function() M.Hide() end,
    relayout = function()
        if IsShown() then LayoutAll() end
    end,
})

function M.Toggle()
    if M.IsShown() then
        M.Hide()
    else
        M.Show()
    end
end

---@param keys string[]|nil  the items read; nil when any item of a house may have changed (a Full Scan)
function M.OnHousePricesUpdated(keys)
    if not M.IsShown() or not S.activeDir then return end
    if keys == nil then
        StartDataBuild()
        return
    end
    Model.UpdateKeys(S.allRows, keys, S.activeDir.from, S.activeDir.to)
    -- A selected row that left the route (its item has no offers now) takes the aside back to empty.
    if S.selectedKey then
        local stillListed = false
        for _, row in ipairs(S.allRows) do
            if row.key == S.selectedKey then
                stillListed = true
                break
            end
        end
        if not stillListed then
            S.selectedKey = nil
        end
    end
    ApplyFilterAndSort()
end

Agio.Events.On(EVENTS.ITEM_INFO_LOADED, OnItemInfoLoaded)

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
    Agio.Events.RegisterWoWEvent("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, itemID)
        if not (IsShown() and S.aside and S.selectedKey) then return end
        local id = tonumber(itemID)
        if not id then return end
        local selected = SelectedRow()
        if selected and selected.id == id then
            UpdateAside()
        end
    end)
end

if Agio.HistoryStore and Agio.HistoryStore.CHANGED_EVENT then
    Agio.Events.On(Agio.HistoryStore.CHANGED_EVENT, function()
        if IsShown() and S.aside and S.selectedKey then
            UpdateAside()
        end
    end)
end

-- The configuration changes the open window live: the columns shown and their order (laid out again), the directions offered
-- (the route picker follows; a direction that is no longer shown is replaced by the first shown one) and the sales filter.
-- The direction and the section on open apply the next time the window opens.
Agio.Events.On(EVENTS.CONFIG_CHANGED or "CONFIG_CHANGED", function(key)
    if not IsShown() then return end
    if key == "dealsColumns" or key == "dealsColumnOrder" or key == "dealsColumnAlign" then
        LayoutAll()
    elseif key == "dealsDirections" then
        if SyncRoutes() then
            StartDataBuild()
        end
    elseif key == "dealsOnlyWithSales" then
        S.withSales = Agio.Config.Get("dealsOnlyWithSales") == true
        ApplyFilterAndSort()
    end
end)

Agio.UI.DealsWindow = M
