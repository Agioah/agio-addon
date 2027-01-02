-- Offline tests for Agio_Deals/UI/DealsWindow.lua. The window is rendered against a frame stub (the client frames
-- it creates). The house quotes, the Agio Sync availability, the item names and the item icons are stubbed on
-- Agio.PriceEngine and Agio.ItemInfo; the faction house on Agio.AH; the tooltip and the toasts on Agio.Kit and a GameTooltip stub;
-- the margin tiers spy on Agio.Theme.Text.Apply (the real call still runs). Every stub is
-- restored when its test ends, also when it fails. Loaded by tests/run.lua after tests/deals_model.lua.

return function(Test, AssertEq, AssertTrue)
    local Agio = _G.Agio
    local W = Agio.UI.DealsWindow
    local PE = Agio.PriceEngine
    local AH = Agio.AH
    local Kit = Agio.Kit
    local ItemInfo = Agio.ItemInfo
    local Text = Agio.Theme.Text
    local Model = Agio.Deals.Model
    local Strings = Agio.Deals.Strings
    local EVENTS = Agio.Contracts.EVENTS

    local ITEM_A = 990011 -- item ids of these tests: no fixture or other test uses them
    local ITEM_B = 990012
    local KEY_A = "i:990011"
    local KEY_B = "i:990012"
    local NAME_A = "Mineral de hierro"
    local NAME_B = "Piedra de Azeroth"

    -- Frame stub ------------------------------------------------------------------------------------------------------

    local function Noop() end
    local FrameApi = {}
    -- Capitalised names that the shell reads as fields (a frame with no such child reads nil), not as methods.
    local FIELD_NAMES = { CloseButton = true, ScrollBar = true }
    local FrameMeta = {}
    FrameMeta.__index = function(t, k)
        local v = FrameApi[k]
        if v ~= nil then return v end
        if type(k) == "string" and k:match("^%u") and not FIELD_NAMES[k] then return Noop end
        return nil
    end

    local function NewPiece(kind, parent)
        local o = setmetatable({
            __type = kind, __scripts = {}, __shown = true, __text = "", __points = {}, __children = {}, __parent = parent,
        }, FrameMeta)
        if parent and parent.__children then
            parent.__children[#parent.__children + 1] = o
        end
        return o
    end

    -- The first point of a name in `names`: { point, relFrame, relPoint, x, y }.
    local function FindPoint(f, names)
        for _, p in ipairs(f.__points) do
            for _, n in ipairs(names) do
                if p[1] == n then return p end
            end
        end
        return nil
    end

    -- A frame's size: the size it was given, or the size its two anchors give when both are on the same parent.
    local function Size(f, axis)
        local own = (axis == "h") and f.__h or f.__w
        if own and own > 0 then return own end
        local starts, ends, idx
        if axis == "h" then
            starts, ends, idx = { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, 5
        else
            starts, ends, idx = { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" }, 4
        end
        local a, b = FindPoint(f, starts), FindPoint(f, ends)
        if a and b and a[2] == b[2] and type(a[2]) == "table" and a[2].__type ~= nil then
            local parentSize = Size(a[2], axis)
            if axis == "h" then
                return math.max(0, parentSize + a[idx] - b[idx])
            end
            return math.max(0, parentSize + b[idx] - a[idx])
        end
        return own or 0
    end

    function FrameApi:SetScript(event, fn) self.__scripts[event] = fn end
    function FrameApi:GetScript(event) return self.__scripts[event] end
    -- HookScript keeps the handler that is there and runs fn after it, as the client does.
    function FrameApi:HookScript(event, fn)
        local prev = self.__scripts[event]
        self.__scripts[event] = function(...)
            if prev then prev(...) end
            return fn(...)
        end
    end
    function FrameApi:Show()
        if self.__shown then return end
        self.__shown = true
        if self.__scripts.OnShow then self.__scripts.OnShow(self) end
    end
    function FrameApi:Hide()
        if not self.__shown then return end
        self.__shown = false
        if self.__scripts.OnHide then self.__scripts.OnHide(self) end
    end
    function FrameApi:IsShown() return self.__shown == true end
    function FrameApi:SetShown(v) self.__shown = v == true end
    function FrameApi:SetAlpha(a) self.__alpha = a end
    function FrameApi:GetAlpha() return self.__alpha or 1 end
    function FrameApi:IsVisible() return self.__shown == true end
    function FrameApi:SetSize(w, h)
        self.__w, self.__h = w, h
        if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self) end
    end
    function FrameApi:SetWidth(w) self.__w = w end
    function FrameApi:SetHeight(h) self.__h = h end
    function FrameApi:GetWidth() return Size(self, "w") end
    function FrameApi:GetHeight() return Size(self, "h") end
    function FrameApi:GetParent() return self.__parent end
    function FrameApi:GetFrameLevel() return self.__level or 1 end
    function FrameApi:SetFrameLevel(level) self.__level = level end
    function FrameApi:GetEffectiveScale() return 1 end
    function FrameApi:GetScale() return 1 end
    function FrameApi:GetLeft() return 0 end
    function FrameApi:GetTop() return 0 end
    function FrameApi:GetBottom() return 0 end
    function FrameApi:GetRight() return 0 end
    function FrameApi:SetText(t) self.__text = tostring(t or "") end
    function FrameApi:GetText() return self.__text end
    -- A text's width follows its length (the minimal picker and the title bar badge are sized from it).
    function FrameApi:GetStringWidth() return #tostring(self.__text or "") * 3 end
    -- A texture keeps the icon it was given (the icon tests read it back).
    function FrameApi:SetTexture(t) self.__texture = t end
    function FrameApi:SetPoint(point, rel, relPoint, x, y)
        if type(rel) == "number" then
            x, y, rel, relPoint = rel, relPoint, self.__parent, nil
        end
        self.__points[#self.__points + 1] = { point, rel, relPoint, x or 0, y or 0 }
    end
    function FrameApi:ClearAllPoints() self.__points = {} end
    function FrameApi:CreateFontString() return NewPiece("FontString", self) end
    function FrameApi:CreateTexture() return NewPiece("Texture", self) end

    local function CreateFrameStub(frameType, name, parent)
        local f = NewPiece(frameType or "Frame", parent)
        f.__name = name
        if name then
            -- A named frame stays a global: the window keeps its frame for the next tests of this file.
            rawset(_G, name, f)
        end
        return f
    end

    local function NewTooltip()
        local tip = { __lines = {}, __item = nil, __shown = false }
        function tip:SetOwner() end
        function tip:SetItemByID(id) self.__item = id end
        function tip:AddLine(text, r, g, b)
            self.__lines[#self.__lines + 1] = { text = text, r = r, g = g, b = b }
        end
        function tip:Show() self.__shown = true end
        function tip:Hide() self.__shown = false end
        return tip
    end

    -- Walks a frame and its children, depth first, in creation order.
    local function Walk(f, fn)
        fn(f)
        for _, c in ipairs(f.__children) do
            Walk(c, fn)
        end
    end

    -- A frame is visible when it and every parent is shown.
    local function Visible(f)
        local cur = f
        while cur do
            if cur.__shown == false then return false end
            cur = cur.__parent
        end
        return true
    end

    local function WindowFrame()
        return _G.AgioDealsFrame
    end

    -- The rows drawn now, top to bottom (the pool order).
    local function ShownRows()
        local out = {}
        Walk(WindowFrame(), function(f)
            if f._cells and f.__shown and f._rowData then out[#out + 1] = f end
        end)
        return out
    end

    local function PoolRows()
        local out = {}
        Walk(WindowFrame(), function(f)
            if f._cells then out[#out + 1] = f end
        end)
        return out
    end

    -- The text of every font string that is visible now.
    local function VisibleTexts()
        local out = {}
        Walk(WindowFrame(), function(f)
            if f.__type == "FontString" and Visible(f) then
                out[#out + 1] = f:GetText()
            end
        end)
        return out
    end

    local function Contains(list, value)
        for _, v in ipairs(list) do
            if v == value then return true end
        end
        return false
    end

    local function RowOf(id)
        for _, row in ipairs(ShownRows()) do
            if row._rowData.id == id then return row end
        end
        return nil
    end

    local function HeaderNamed(label)
        local found = nil
        Walk(WindowFrame(), function(f)
            if f._sortIcon and f._label and f._label:GetText() == label then found = f end
        end)
        return found
    end

    local function ClickHeader(label)
        local btn = HeaderNamed(label)
        AssertTrue(btn ~= nil, "header " .. label .. " exists")
        btn.__scripts.OnClick(btn)
    end

    -- The button of the components / others selector with this label (a segmented button keeps its label as _label).
    local function KindButton(label)
        local found = nil
        Walk(WindowFrame(), function(f)
            if f._label and f.__scripts.OnClick and f._label:GetText() == label then found = f end
        end)
        AssertTrue(found ~= nil, "the selector button " .. label .. " exists")
        return found
    end

    -- The refresh icon of the search row (the window's own handle, as the guided tour reads it).
    local function RefreshButton()
        return W.TourParts().refresh
    end

    -- Stubs and scenarios -----------------------------------------------------------------------------------------------

    local patches = {}

    -- Replaces owner[key] until the scenario ends.
    local function Patch(owner, key, value)
        patches[#patches + 1] = { owner, key, rawget(owner, key) }
        owner[key] = value
    end

    local function RestorePatches()
        for i = #patches, 1, -1 do
            local p = patches[i]
            p[1][p[2]] = p[3]
        end
        patches = {}
    end

    -- The availability of the Agio Sync file: connected, both houses present, the sync running, fresh data.
    local function NewAvail(over)
        local now = _G.time()
        local a = {
            connected = true,
            houses = { horde = true, neutral = true },
            syncRunning = true,
            lastSyncAt = now,
            fileAt = now,
            fileAgeSec = 0,
            stale = false,
        }
        for k, v in pairs(over or {}) do
            a[k] = v
        end
        return a
    end

    -- The data of a test. Buy at the neutral house, sell at the player's house (horde): item A is profitable, B more so.
    local function NewWorld(over)
        local world = {
            keys = { KEY_A, KEY_B },
            quotes = {
                neutral = {
                    [KEY_A] = { lowest = 10000, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 },
                    [KEY_B] = { lowest = 20000, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 },
                },
                horde = {
                    [KEY_A] = { lowest = 30000, lowestAgeSec = 600, activeListings = false, salesPerDay = 2.5, lowestStale = false },
                    [KEY_B] = { lowest = 50000, lowestAgeSec = 600, activeListings = false, salesPerDay = 1, lowestStale = false },
                },
            },
            names = { [ITEM_A] = NAME_A, [ITEM_B] = NAME_B },
            icons = { [ITEM_A] = 501, [ITEM_B] = 502 },
            -- The kind of an item (its catalog class), nil while not known yet. By default both are in Otros.
            kinds = { [ITEM_A] = "others", [ITEM_B] = "others" },
            avail = NewAvail(),
            requested = {},
        }
        for k, v in pairs(over or {}) do
            world[k] = v
        end
        return world
    end

    -- Runs fn(world) with the client stubs in place. The window is hidden and every stub restored afterwards, also when
    -- fn fails. The window keeps its size between scenarios, so each scenario sets it back to its default (940 x 560).
    local function Scenario(over, fn)
        local world = NewWorld(over)
        Patch(_G, "CreateFrame", CreateFrameStub)
        Patch(_G, "UIParent", CreateFrameStub("Frame", nil, nil))
        Patch(_G, "C_Timer", nil) -- no frame timer: the rows are drawn at once
        Patch(_G, "GameTooltip", NewTooltip())
        Patch(AH, "PlayerHouseKey", function() return "horde" end)
        Patch(PE, "GetHousesAvailability", function() return world.avail end)
        -- Agio Sync is present (a running app, synced now) unless the world says present = false: the window needs it.
        local status = nil
        if world.present ~= false then
            status = { state = "running", last_sync_unix = _G.time() }
        end
        Patch(_G.TestAddonNs, "PricebookClientStatus", status)
        Patch(PE, "GetHouseItemKeys", function(house)
            if house == "neutral" then return world.keys end
            return {}
        end)
        Patch(PE, "GetHouseQuote", function(itemKey, houseKey)
            local byHouse = world.quotes[houseKey]
            return byHouse and byHouse[itemKey] or nil
        end)
        Patch(ItemInfo, "Name", function(source)
            return world.names[tonumber(source)]
        end)
        Patch(ItemInfo, "Request", function(id)
            world.requested[#world.requested + 1] = tonumber(id)
        end)
        -- The core icon chain: an icon the world knows, nil while it is not known (the window then shows the default).
        Patch(ItemInfo, "ResolveIcon", function(source)
            return world.icons[tonumber(source and source.id)]
        end)
        -- The kind of an item (its catalog class), nil while its record is not known: the catalog asks for it (recorded).
        Patch(Agio.ItemCatalog, "Kind", function(source)
            local id = tonumber(source)
            local kind = world.kinds[id]
            if kind == nil and not world.kindsStrict then
                return "others" -- an item the scenario does not list is in Otros
            end
            if kind == nil then
                world.requested[#world.requested + 1] = id
            end
            return kind
        end)

        local ok, err = pcall(fn, world)
        pcall(W.Hide)
        pcall(Agio.Deals.Hidden.Unhide, ITEM_B)
        local frame = WindowFrame()
        if frame then
            frame:SetSize(940, 560)
        end
        RestorePatches()
        if not ok then
            error(err, 0)
        end
    end

    -- Public API ------------------------------------------------------------------------------------------------------

    Test("DealsWindow: public API is exposed and initially hidden", function()
        AssertTrue(type(W) == "table", "DealsWindow table exists")
        AssertTrue(type(W.Toggle) == "function", "Toggle exists")
        AssertTrue(type(W.Show) == "function", "Show exists")
        AssertTrue(type(W.Hide) == "function", "Hide exists")
        AssertTrue(type(W.IsShown) == "function", "IsShown exists")
        AssertTrue(type(W.OnHousePricesUpdated) == "function", "OnHousePricesUpdated exists")
        AssertEq(W.IsShown(), false, "initially hidden")
    end)

    Test("DealsWindow: OnHousePricesUpdated ignores updates when hidden", function()
        Scenario(nil, function()
            local updateCalls = 0
            Patch(Model, "UpdateKeys", function(rows)
                updateCalls = updateCalls + 1
                return rows
            end)
            W.Hide()
            W.OnHousePricesUpdated({ KEY_A })
            AssertEq(updateCalls, 0, "ignored while hidden")
        end)
    end)

    Test("DealsWindow: the refresh icon is always shown; with no Auction House open it is dimmed and says why, and a click shows that reason", function()
        Scenario(nil, function()
            W.Show()
            local btn = RefreshButton()
            AssertTrue(btn ~= nil, "the refresh icon exists")
            AssertEq(btn:IsShown(), true, "no Auction House: still shown")
            AssertEq(btn:GetAlpha(), 0.35, "and dimmed")
            AssertEq(btn._tooltip, Strings.T("refresh_no_ah"), "the tooltip gives the reason")
            local toasts = {}
            Patch(Kit, "Notify", function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end)
            btn.__scripts.OnClick(btn)
            AssertEq(#toasts, 1, "a click shows one toast")
            AssertEq(toasts[1].text, Strings.T("refresh_no_ah"), "the existing text of the missing house")
            AssertEq(toasts[1].kind, "warn", "as a warning")
            AssertEq(Agio.MODULES.PriceRefresh.IsRunning("deals"), false, "and nothing runs")
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            Agio.Events.Emit("AH_HOUSE_CHANGED")
            AssertEq(btn:GetAlpha(), 1, "the house open: the icon is at full strength")
            AssertEq(btn._tooltip, Strings.T("refresh_tip"), "and its tooltip is the refresh of this list")
            Patch(AH, "GetOpenHouse", function() return nil end)
            Patch(AH, "GetOpenHouseKey", function() return nil end)
            Agio.Events.Emit("AH_HOUSE_CHANGED")
            AssertEq(btn:GetAlpha(), 0.35, "closed again: dimmed again")
            AssertEq(btn:IsShown(), true, "and still shown")
        end)
    end)

    Test("DealsWindow: the refresh icon is dimmed with the reason when the open house is not in the route, or the list is empty", function()
        Scenario(nil, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "alliance" end)
            W.Show()
            local btn = RefreshButton()
            AssertEq(btn:GetAlpha(), 0.35, "the open house (alliance) is neither end of the route: dimmed")
            AssertEq(btn._tooltip, Strings.T("refresh_route_closed"), "the reason of the route")
            local sent = {}
            Patch(Agio.AH.Query, "SearchItemKeys", function(list) sent[#sent + 1] = list; return true end)
            btn.__scripts.OnClick(btn)
            AssertEq(#sent, 0, "a click asks nothing")
            AssertEq(Agio.MODULES.PriceRefresh.IsRunning("deals"), false, "and nothing runs")
        end)
        Scenario({ keys = {} }, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            W.Show()
            local btn = RefreshButton()
            AssertEq(#ShownRows(), 0, "no row on screen")
            AssertEq(btn:GetAlpha(), 0.35, "dimmed: the list on screen is empty")
            AssertEq(btn._tooltip, Strings.T("refresh_no_items"), "the reason of the empty list")
        end)
        Scenario(nil, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            W.Show()
            local btn = RefreshButton()
            AssertEq(btn:GetAlpha(), 1, "the route uses the open house and a row is on screen: it can run")
            AssertEq(btn._tooltip, Strings.T("refresh_tip"), "its tooltip says what it refreshes")
        end)
    end)

    Test("DealsWindow: the refresh sends the rows of the route (both rows in the first batch) and a second click stops it", function()
        Scenario(nil, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            local sent = {}
            Patch(Agio.AH.Query, "SearchItemKeys", function(keys)
                sent[#sent + 1] = keys
                return true
            end)
            W.Show()
            local btn = RefreshButton()
            AssertTrue(btn ~= nil and btn:IsShown(), "the button is shown with the house open")
            btn.__scripts.OnClick(btn)
            AssertTrue(Agio.MODULES.PriceRefresh.IsRunning("deals"), "the refresh runs")
            AssertTrue(WindowFrame().statusText:GetText():match("%d+/%d+$") ~= nil, "the footer status shows the progress i/n while it runs")
            AssertTrue(#sent >= 1, "one batch was sent")
            local named = {}
            for _, key in ipairs(sent[1]) do
                named[Agio.AH.Api.KeyString(key)] = true
            end
            AssertTrue(named[KEY_A] and named[KEY_B], "both rows' items are in the batch")
            btn.__scripts.OnClick(btn)
            AssertEq(Agio.MODULES.PriceRefresh.IsRunning("deals"), false, "the second click stops it")
            AssertEq(WindowFrame().statusText:GetText():match("%d+/%d+$"), nil, "the footer status is the route again")
        end)
    end)

    Test("DealsWindow: the refresh covers every row of the route, in batches of 50 with no cap: 120 rows make 3 batches, and no Full Scan", function()
        local keys, quotes = {}, { neutral = {}, horde = {} }
        for i = 1, 120 do
            local key = "i:" .. (991000 + i)
            keys[i] = key
            quotes.neutral[key] = { lowest = 10000, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 }
            quotes.horde[key] = { lowest = 30000, lowestAgeSec = 600, activeListings = false, salesPerDay = 2, lowestStale = false }
        end
        Scenario({ keys = keys, quotes = quotes }, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            local sent = {}
            Patch(Agio.AH.Query, "SearchItemKeys", function(list)
                sent[#sent + 1] = list
                return true
            end)
            -- The run's timers are queued: the next batch goes after the answer's NEXT_STEP_SEC timer, the timeouts never run.
            local timers = {}
            local PR = Agio.MODULES.PriceRefresh
            local fullScanStarted = false
            Patch(Agio.AuctionScanner or {}, "StartFullScan", function() fullScanStarted = true end)
            -- The rows are built at once (no client timer); only then the refresh's timers are queued.
            W.Show()
            Patch(_G, "C_Timer", { After = function(sec, fn) timers[#timers + 1] = { sec = sec, fn = fn } end })
            local btn = RefreshButton()
            btn.__scripts.OnClick(btn)
            AssertEq(#sent, 1, "the first batch goes out at once")
            AssertEq(#sent[1], 50, "a batch carries 50 items")
            for round = 1, 3 do
                local items = {}
                for _, k in ipairs(sent[#sent]) do
                    items[#items + 1] = { key = Agio.AH.Api.KeyString(k), minPrice = 100 }
                end
                AssertEq(PR.Dispatch(items, nil), true, "batch " .. round .. " is answered by the refresh")
                local pending = timers
                timers = {}
                for _, t in ipairs(pending) do
                    if t.sec == PR.NEXT_STEP_SEC then t.fn() end
                end
            end
            AssertEq(#sent, 3, "120 rows: three batches")
            AssertEq(#sent[1] .. "/" .. #sent[2] .. "/" .. #sent[3], "50/50/20", "50, 50 and 20 items")
            local seen, count = {}, 0
            for _, list in ipairs(sent) do
                for _, k in ipairs(list) do
                    local key = Agio.AH.Api.KeyString(k)
                    if not seen[key] then
                        seen[key] = true
                        count = count + 1
                    end
                end
            end
            AssertEq(count, 120, "every row of the route is asked once")
            AssertEq(PR.IsRunning("deals"), false, "the run is over when its last batch is answered")
            AssertEq(fullScanStarted, false, "the refresh never starts a Full Scan")
        end)
    end)

    Test("DealsWindow: the refresh asks the list on screen only: the section shown, its search and its order, not the other sections", function()
        Scenario({ kinds = { [ITEM_A] = "components", [ITEM_B] = "others" }, kindsStrict = true }, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            local sent = {}
            Patch(Agio.AH.Query, "SearchItemKeys", function(list)
                sent[#sent + 1] = list
                return true
            end)
            Patch(_G, "C_Timer", nil)
            W.Show()
            AssertEq(#ShownRows(), 1, "Otros on screen: one row")
            local btn = RefreshButton()
            btn.__scripts.OnClick(btn)
            AssertEq(#sent, 1, "the first batch goes out")
            AssertEq(#sent[1], 1, "only the row on screen is asked: the Componentes row is not")
            AssertEq(Agio.AH.Api.KeyString(sent[1][1]), KEY_B, "the Otros row")
            btn.__scripts.OnClick(btn)
            local comp = KindButton(Strings.T("kind_components"))
            comp.__scripts.OnClick(comp)
            btn.__scripts.OnClick(btn)
            AssertEq(#sent, 2, "a second run on the section of Componentes")
            AssertEq(#sent[2], 1, "one row")
            AssertEq(Agio.AH.Api.KeyString(sent[2][1]), KEY_A, "the Componentes row, and no other")
        end)
    end)

    Test("DealsWindow: the search narrows what the refresh asks for, and a run keeps the list it was started with", function()
        Scenario(nil, function()
            Patch(AH, "GetOpenHouse", function() return "faction" end)
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            local sent = {}
            Patch(Agio.AH.Query, "SearchItemKeys", function(list) sent[#sent + 1] = list; return true end)
            W.Show()
            local search = W.TourParts().search
            search:SetText(NAME_A)
            search.__scripts.OnTextChanged(search)
            AssertEq(#ShownRows(), 1, "the search leaves one row on screen")
            local btn = RefreshButton()
            btn.__scripts.OnClick(btn)
            AssertEq(#sent, 1, "the run goes out")
            AssertEq(#sent[1], 1, "for the row on screen")
            AssertEq(Agio.AH.Api.KeyString(sent[1][1]), KEY_A, "the item of the search")
            search:SetText("")
            search.__scripts.OnTextChanged(search)
            AssertEq(#ShownRows(), 2, "the search is cleared: both rows of Otros are back")
            AssertTrue(WindowFrame().statusText:GetText():match("/1$") ~= nil, "the run still asks the one row it took")
            btn.__scripts.OnClick(btn)
        end)
    end)

    Test("DealsWindow: the refresh icon is at the right of the search box, 28 px, 6 px away and centred on it; it is not in the title bar", function()
        Scenario(nil, function()
            W.Show()
            local btn = RefreshButton()
            local search = W.TourParts().search
            AssertEq(btn.__w, 28, "28 px wide, as the Buy list's refresh")
            AssertEq(btn.__h, 28, "and high")
            AssertEq(btn.__parent, WindowFrame().content, "in the body, in the search row, not in the title bar")
            local right = nil
            for _, p in ipairs(search.__points) do
                if p[1] == "TOPRIGHT" then right = p end
            end
            AssertTrue(right ~= nil, "the search box ends at the refresh icon")
            AssertEq(right[2], btn, "anchored to the icon's left side")
            AssertEq(right[3], "TOPLEFT", "its left edge")
            AssertEq(right[4], -6, "6 px away")
            AssertEq(right[5], -3, "the search box (22 px) is centred on the icon (28 px): 3 px lower")
            local icon = nil
            for _, p in ipairs(btn.__points) do
                if p[1] == "TOPRIGHT" then icon = p end
            end
            AssertTrue(icon ~= nil and icon[2] == WindowFrame().content, "the icon sits at the top right of the body")
        end)
    end)

    -- Rows ------------------------------------------------------------------------------------------------------------

    Test("DealsWindow: rows show the real item name and the compact money of the rules", function()
        Scenario(nil, function()
            W.Show()
            local rows = ShownRows()
            AssertEq(#rows, 2, "one row per profitable item")
            local expected = Model.BuildRow(KEY_B, "neutral", "horde")
            AssertTrue(expected ~= nil and expected.profit > 0, "the rules give item B a profit")
            -- Sorted by profit: the most profitable item is the first row.
            AssertEq(rows[1]._rowData.id, ITEM_B, "most profitable first")
            AssertEq(rows[1]._cells.name:GetText(), NAME_B, "the real item name")
            AssertEq(rows[1]._cells.buy:GetText(), Agio.Money.FormatCompact(expected.buy), "buy in compact money")
            AssertEq(rows[1]._cells.sell:GetText(), Agio.Money.FormatCompact(expected.sell), "sell in compact money")
            AssertEq(rows[1]._cells.net:GetText(), Agio.Money.FormatCompact(expected.net), "net in compact money")
            AssertEq(rows[1]._cells.profit:GetText(), Agio.Money.FormatCompact(expected.profit), "profit in compact money")
            AssertEq(rows[2]._cells.name:GetText(), NAME_A, "the second item's name")
        end)
    end)

    Test("DealsWindow: a name still unknown shows the loading text and asks the client for the item", function()
        Scenario({ names = { [ITEM_A] = NAME_A } }, function(world)
            W.Show()
            local row = RowOf(ITEM_B)
            AssertTrue(row ~= nil, "item B has a row")
            AssertEq(row._cells.name:GetText(), Strings.T("loading_name"), "loading text while the name is unknown")
            AssertTrue(Contains(world.requested, ITEM_B), "the item is requested from the client")
            AssertEq(RowOf(ITEM_A)._cells.name:GetText(), NAME_A, "a known name is shown at once")
        end)
    end)

    Test("DealsWindow: ITEM_INFO_LOADED redraws the visible row of the item that arrived", function()
        Scenario({ names = { [ITEM_A] = NAME_A } }, function(world)
            W.Show()
            local row = RowOf(ITEM_B)
            AssertEq(row._cells.name:GetText(), Strings.T("loading_name"), "loading before the answer")
            world.names[ITEM_B] = NAME_B
            Agio.Events.Emit(EVENTS.ITEM_INFO_LOADED, ITEM_B)
            AssertEq(row._cells.name:GetText(), NAME_B, "the row shows the name that arrived")
            -- An item with no visible row changes nothing.
            Agio.Events.Emit(EVENTS.ITEM_INFO_LOADED, 123456)
            AssertEq(RowOf(ITEM_A)._cells.name:GetText(), NAME_A, "other rows are untouched")
        end)
    end)

    Test("DealsWindow: a name that arrives re-sorts the rows when they are sorted by name", function()
        Scenario({ names = { [ITEM_A] = "Zinc" } }, function(world)
            W.Show()
            ClickHeader(Strings.T("col_buy"))
            ClickHeader(Strings.T("col_item"))
            local rows = ShownRows()
            AssertEq(rows[1]._rowData.id, ITEM_A, "ascending by name: the known name first, the unknown one last")
            world.names[ITEM_B] = "Acero"
            Agio.Events.Emit(EVENTS.ITEM_INFO_LOADED, ITEM_B)
            rows = ShownRows()
            AssertEq(rows[1]._rowData.id, ITEM_B, "the arrived name sorts first (Acero before Zinc)")
            AssertEq(rows[2]._rowData.id, ITEM_A, "then the known name")
        end)
    end)

    -- Tooltip and clicks ----------------------------------------------------------------------------------------------

    -- Components / others ------------------------------------------------------------------------------------------------
    -- Item A is Trade Goods (Componentes); item B is Otros.
    local function SplitWorld() return { kinds = { [ITEM_A] = "components", [ITEM_B] = "others" } } end

    Test("DealsWindow: Otros is the default and lists the items that are neither Trade Goods nor equipment; Componentes lists the Trade Goods", function()
        Scenario(SplitWorld(), function()
            W.Show()
            local rows = ShownRows()
            AssertEq(#rows, 1, "Otros by default: only the non-stackable row")
            AssertEq(rows[1]._rowData.id, ITEM_B, "item B does not stack")
            local comp = KindButton(Strings.T("kind_components"))
            comp.__scripts.OnClick(comp)
            rows = ShownRows()
            AssertEq(#rows, 1, "Componentes: only the stackable row")
            AssertEq(rows[1]._rowData.id, ITEM_A, "item A is Trade Goods")
            local others = KindButton(Strings.T("kind_others"))
            others.__scripts.OnClick(others)
            rows = ShownRows()
            AssertEq(#rows, 1, "back to Otros: one row")
            AssertEq(rows[1]._rowData.id, ITEM_B, "item B again")
        end)
    end)

    Test("DealsWindow: the components / others selector is session only: reopening the window selects Otros again", function()
        Scenario(SplitWorld(), function()
            W.Show()
            local comp = KindButton(Strings.T("kind_components"))
            comp.__scripts.OnClick(comp)
            AssertTrue(RowOf(ITEM_A) ~= nil, "Componentes is on")
            W.Hide()
            W.Show()
            AssertTrue(RowOf(ITEM_B) ~= nil and RowOf(ITEM_A) == nil, "reopened: Otros")
        end)
    end)

    Test("DealsWindow: the three sections are the shell navigation, in order: Componentes, Equipamiento, Otros", function()
        Scenario(SplitWorld(), function()
            W.Show()
            local order = {}
            local names = { Strings.T("kind_components"), Strings.T("kind_equipment"), Strings.T("kind_others") }
            Walk(WindowFrame(), function(f)
                if f._label and f.__scripts.OnClick and Contains(names, f._label:GetText()) then
                    order[#order + 1] = f._label:GetText()
                end
            end)
            AssertEq(#order, 3, "three section buttons")
            for i = 1, 3 do
                AssertEq(order[i], names[i], "section " .. i)
            end
            -- The rail labels are the short names of the icon bar: never longer than the section names.
            for i, key in ipairs({ "components", "equipment", "others" }) do
                local rail = Strings.T("rail_" .. key)
                AssertTrue(rail ~= "" and #rail <= #names[i], "the rail label of " .. key .. " is no longer than its name")
            end
        end)
    end)

    Test("DealsWindow: the window opens at 940 x 560, between 780 x 460 and 1400 x 900 (Theme.Window.SIZES)", function()
        Scenario(nil, function()
            W.Show()
            local f = WindowFrame()
            AssertEq(f:GetWidth(), 940, "default width")
            AssertEq(f:GetHeight(), 560, "default height")
            local b = Agio.Theme.Window.SIZES.deals
            AssertEq(b.min[1] .. "x" .. b.min[2], "780x460", "minimum")
            AssertEq(b.max[1] .. "x" .. b.max[2], "1400x900", "maximum")
        end)
    end)

    Test("DealsWindow: an item whose record arrives on ITEM_INFO_LOADED joins its tab", function()
        Scenario({ kinds = { [ITEM_A] = "components" }, kindsStrict = true }, function(world)
            W.Show()
            AssertEq(#ShownRows(), 0, "Otros: item A is Trade Goods and item B's kind is not known yet")
            world.kinds[ITEM_B] = "others"
            Agio.Events.Emit(EVENTS.ITEM_INFO_LOADED, ITEM_B)
            AssertTrue(RowOf(ITEM_B) ~= nil, "item B is others: it joins Otros")
        end)
    end)

    Test("DealsWindow: the three tabs are Componentes, Equipamiento and Otros; Equipamiento lists the weapons and armor", function()
        Scenario({ kinds = { [ITEM_A] = "components", [ITEM_B] = "equipment" } }, function()
            W.Show()
            AssertEq(#ShownRows(), 0, "Otros: neither item is in it")
            local equip = KindButton(Strings.T("kind_equipment"))
            equip.__scripts.OnClick(equip)
            AssertEq(#ShownRows(), 1, "Equipamiento: one row")
            AssertEq(ShownRows()[1]._rowData.id, ITEM_B, "item B is equipment")
            local comp = KindButton(Strings.T("kind_components"))
            comp.__scripts.OnClick(comp)
            AssertEq(#ShownRows(), 1, "Componentes: one row")
            AssertEq(ShownRows()[1]._rowData.id, ITEM_A, "item A is Trade Goods")
            W.Hide()
        end)
    end)


    Test("DealsWindow: the tooltip gets the item table and adds the sell source line", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            local original = Kit.ShowItemTooltip
            local seen = nil
            Patch(Kit, "ShowItemTooltip", function(owner, item)
                seen = { owner = owner, item = item }
                return original(owner, item)
            end)
            row.__scripts.OnEnter(row)
            AssertTrue(seen ~= nil, "the tooltip is requested")
            AssertEq(seen.owner, row, "anchored to the row")
            AssertEq(type(seen.item), "table", "the item is a table, not a number")
            AssertEq(seen.item.itemID, ITEM_B, "the item id of the row")
            local tip = _G.GameTooltip
            AssertEq(tip.__item, ITEM_B, "the client tooltip shows the item")
            AssertEq(#tip.__lines, 1, "a fresh row adds one line")
            AssertEq(tip.__lines[1].text, Strings.T("tip_sell_lowest"), "sell source line (the destination lowest listed price)")
        end)
    end)

    Test("DealsWindow: a stale row adds the stale line and paints its price in the warning role", function()
        Scenario(nil, function(world)
            world.quotes.neutral[KEY_B].lowestStale = true
            W.Show()
            local row = RowOf(ITEM_B)
            AssertEq(row._cells.buy._arbTone, "warn", "the stale buy price is in the warning role")
            row.__scripts.OnEnter(row)
            local lines = _G.GameTooltip.__lines
            AssertEq(#lines, 2, "sell source line and stale line")
            AssertEq(lines[2].text, Strings.T("tip_stale"), "the stale line")
        end)
    end)

    -- One item (ITEM_A) bought at the neutral house and sold at the player's house, with the two quotes as given.
    local function OneItemOver(buy, sell)
        return { keys = { KEY_A }, quotes = { neutral = { [KEY_A] = buy }, horde = { [KEY_A] = sell } } }
    end

    Test("DealsWindow: a row whose two prices are 2 h 59 min old is shown, with the age of the older price", function()
        local older = 2 * 3600 + 59 * 60
        local buy = { lowest = 10000, lowestStale = false, lowestAgeSec = 3600, lowestAgeDays = 0 }
        Scenario(OneItemOver(buy, { lowest = 30000, activeListings = true, lowestStale = false, lowestAgeSec = older, lowestAgeDays = 0 }), function()
            W.Show()
            AssertEq(#ShownRows(), 1, "the sell lowest 2 h 59 min old: the row is shown")
            AssertEq(RowOf(ITEM_A)._cells.age:GetText(), Strings.AgeText(older), "the age label is the older price's")
        end)
        Scenario(OneItemOver(
            { lowest = 10000, lowestStale = false, lowestAgeSec = older, lowestAgeDays = 0 },
            { lowest = 30000, activeListings = false, lowestAgeSec = older }
        ), function()
            W.Show()
            AssertEq(#ShownRows(), 1, "the sell lowest 2 h 59 min old: the row is shown")
            AssertEq(RowOf(ITEM_A)._cells.age:GetText(), Strings.AgeText(older), "the age label is that price's, the buy is the same age")
        end)
    end)

    Test("Arbitrage window: a row with a price older than 10 h, or with a day-only price, is hidden; nothing left shows the empty state", function()
        local fresh = { lowest = 10000, lowestStale = false, lowestAgeSec = 3600, lowestAgeDays = 0 }
        local cases = {
            { name = "buy 1 h, sell lowest 10 h 01 min", buy = fresh,
                sell = { lowest = 30000, activeListings = true, lowestStale = false, lowestAgeSec = 10 * 3600 + 60, lowestAgeDays = 0 } },
            { name = "buy 1 h, sell lowest 11 h", buy = fresh,
                sell = { lowest = 30000, activeListings = false, lowestAgeSec = 11 * 3600 } },
            { name = "buy 1 h, sell lowest with only its day", buy = fresh,
                sell = { lowest = 30000, activeListings = false, lowestAgeDays = 0 } },
            { name = "buy with only its day, sell lowest 10 min", buy = { lowest = 10000, lowestStale = false, lowestAgeDays = 0 },
                sell = { lowest = 30000, activeListings = false, lowestAgeSec = 600 } },
        }
        for _, c in ipairs(cases) do
            Scenario(OneItemOver(c.buy, c.sell), function()
                W.Show()
                AssertEq(#ShownRows(), 0, c.name .. ": no row is shown")
                AssertTrue(Contains(VisibleTexts(), Strings.T("empty_rows")), c.name .. ": the empty state is shown")
            end)
        end
    end)

    Test("Arbitrage window: no tooltip lines when the client shows no tooltip", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            Patch(Kit, "ShowItemTooltip", function() return false end)
            row.__scripts.OnEnter(row)
            AssertEq(#_G.GameTooltip.__lines, 0, "nothing added without a tooltip")
        end)
    end)

    Test("DealsWindow: a row click selects the row; the second click without Agio_AH asks to open the Auction House", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            Patch(Agio.UI, "AHFrame", nil)
            local toasts = {}
            Patch(Kit, "Notify", function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end)
            row.__scripts.OnClick(row)
            AssertEq(#toasts, 0, "the first click selects the row: no toast")
            row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertEq(#toasts, 1, "one toast on the second click on the selected row")
            AssertEq(toasts[1].text, Strings.T("toast_open_ah"), "asks to open the Auction House")
            AssertEq(toasts[1].kind, "info", "an info toast")
            W.Hide()
        end)
    end)

    Test("DealsWindow: one click on a row selects it and shows its item in the open Auction House, with no toast", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            local shownId = nil
            Patch(Agio.UI, "AHFrame", {
                ShowBuyItem = function(id)
                    shownId = id
                    return true
                end,
            })
            local toasts = 0
            Patch(Kit, "Notify", function() toasts = toasts + 1 end)
            row.__scripts.OnClick(row)
            AssertEq(shownId, ITEM_B, "the first click shows the row's item in the Buy tab")
            shownId = nil
            row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertEq(shownId, ITEM_B, "a click on the selected row shows it again")
            AssertEq(toasts, 0, "no toast when the item was shown")
            W.Hide()
        end)
    end)

    -- The window's text frames that are on screen (a visible frame with this text), and its buttons by their text.
    local function ShownTextFrame(text)
        local found = nil
        Walk(WindowFrame(), function(f)
            if found == nil and f.GetText and f:GetText() == text and Visible(f) then found = f end
        end)
        return found
    end

    local function ButtonWithText(text)
        local found = nil
        Walk(WindowFrame(), function(f)
            if found == nil and f.__type == "Button" and (f.__text == text or (f._label and f._label.__text == text)) then found = f end
        end)
        return found
    end

    Test("DealsWindow: the aside shows the empty state until a row is selected, then the row's detail", function()
        Scenario(nil, function()
            W.Show()
            AssertTrue(ShownTextFrame(Strings.T("aside_empty")) ~= nil, "no selection: the empty state")
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertEq(ShownTextFrame(Strings.T("aside_empty")), nil, "a selected row: no empty state")
            local data = RowOf(ITEM_B)._rowData
            AssertTrue(ShownTextFrame(Strings.T("aside_gain")) ~= nil, "the profit label")
            AssertTrue(ShownTextFrame(Agio.Money.FormatCompact(data.profit, true)) ~= nil, "the profit of the row")
            AssertTrue(ShownTextFrame(Agio.Money.FormatCompact(data.buy)) ~= nil, "the buy price of the row")
            AssertTrue(ShownTextFrame(Agio.Money.FormatCompact(data.sell)) ~= nil, "the sell price of the row")
            AssertTrue(ShownTextFrame(Strings.T("aside_find")) ~= nil, "the search button of the aside")
            W.Hide()
        end)
    end)

    Test("DealsWindow: aside chart loads history lazily with deals.chart and repaints on PRICE_HISTORY_CHANGED", function()
        Scenario(nil, function()
            local ensureCalls = {}
            local lastEnsure = nil
            local seriesCalls = 0
            local queue = {}
            Patch(_G, "C_Timer", { After = function(_, fn) queue[#queue + 1] = fn end })
            Patch(Agio.PriceEngine, "EnsureHistory", function(reason)
                lastEnsure = reason
                ensureCalls[#ensureCalls + 1] = reason
                return true
            end)
            Patch(Agio.PriceEngine, "GetSeries", function()
                if lastEnsure == "deals.chart" then
                    seriesCalls = seriesCalls + 1
                end
                return {}
            end)
            local function Drain()
                local guard = 0
                while #queue > 0 and guard < 20 do
                    guard = guard + 1
                    local fn = table.remove(queue, 1)
                    fn()
                end
            end
            local function DealsCalls()
                local n = 0
                for i = 1, #ensureCalls do
                    if ensureCalls[i] == "deals.chart" then n = n + 1 end
                end
                return n
            end

            W.Show()
            Drain()
            ensureCalls = {}
            seriesCalls = 0
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertEq(DealsCalls(), 0, "history is not loaded synchronously during the selection frame")
            AssertEq(seriesCalls, 0, "series is not read synchronously during the selection frame")
            Drain()
            AssertEq(DealsCalls(), 1, "EnsureHistory runs on the next frame")
            AssertEq(ensureCalls[1], "deals.chart", "with reason deals.chart")
            AssertEq(seriesCalls, 1, "series is read after EnsureHistory")

            Agio.Events.Emit(Agio.HistoryStore.CHANGED_EVENT)
            Drain()
            AssertEq(DealsCalls(), 2, "PRICE_HISTORY_CHANGED repaints the aside chart")
            AssertEq(seriesCalls, 2, "and reads the updated series")
            W.Hide()
        end)
    end)

    Test("DealsWindow: the aside search button shows the selected item in the Auction House", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            local shownId = nil
            Patch(Agio.UI, "AHFrame", {
                ShowBuyItem = function(id)
                    shownId = id
                    return true
                end,
            })
            local btn = ButtonWithText(Strings.T("aside_find"))
            AssertTrue(btn ~= nil, "the aside has the search button")
            btn.__scripts.OnClick(btn)
            AssertEq(shownId, ITEM_B, "the selected item is shown in the Auction House")
            W.Hide()
        end)
    end)

    Test("DealsWindow: the aside ignore button ignores the selected item and clears the selection", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            local btn = ButtonWithText(Strings.T("btn_ignore"))
            AssertTrue(btn ~= nil, "the aside has the ignore button")
            btn.__scripts.OnClick(btn)
            AssertEq(RowOf(ITEM_B), nil, "the item leaves the list")
            AssertTrue(ShownTextFrame(Strings.T("aside_empty")) ~= nil, "no selection after ignoring: the empty state")
            W.Hide()
        end)
    end)

    Test("DealsWindow: the footer status is the route and the ignored count, and follows an ignore", function()
        Scenario(nil, function()
            W.Show()
            local route = nil
            Walk(WindowFrame(), function(f)
                if route == nil and f._items and f._opts then route = f._label:GetText() end
            end)
            AssertEq(WindowFrame().statusText:GetText(), Strings.T("status_route", route, 0), "the route and no ignored item")
            local row = RowOf(ITEM_B)
            row._ignoreBtn.__scripts.OnClick(row._ignoreBtn)
            AssertEq(WindowFrame().statusText:GetText(), Strings.T("status_route", route, 1), "one ignored item: the status follows")
            W.Hide()
        end)
    end)

    Test("DealsWindow: the ESC registration the window uses waits for the end of combat, and is immediate out of combat", function()
        Scenario(nil, function()
            local special = {}
            Patch(_G, "UISpecialFrames", special)
            local function Listed(name)
                for _, v in ipairs(special) do
                    if v == name then return true end
                end
                return false
            end
            Patch(_G, "InCombatLockdown", function() return true end)
            local probe = CreateFrameStub("Frame", "AgioArbitrageEscProbe")
            probe.GetName = function(self) return self.__name end
            AssertEq(Agio.Theme.Window.RegisterEscClose(probe), true, "the probe registers")
            AssertEq(Listed("AgioArbitrageEscProbe"), false, "in combat the name is not in UISpecialFrames yet")
            Patch(_G, "InCombatLockdown", function() return false end)
            local probe2 = CreateFrameStub("Frame", "AgioArbitrageEscProbe2")
            probe2.GetName = function(self) return self.__name end
            Agio.Theme.Window.RegisterEscClose(probe2)
            AssertEq(Listed("AgioArbitrageEscProbe2"), true, "out of combat the name is listed at once")
        end)
    end)

    -- Logs ------------------------------------------------------------------------------------------------------------

    Test("DealsWindow: showing the window is logged through Agio.Log", function()
        Scenario(nil, function()
            local logs = {}
            Patch(Agio, "Log", function(level, mod, evt, msg, data)
                logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
            end)
            W.Show()
            local found = nil
            for _, l in ipairs(logs) do
                if l.evt == "window.shown" then found = l end
            end
            AssertTrue(found ~= nil, "window.shown is logged")
            AssertEq(found.level, "info", "at info")
            AssertEq(found.mod, "deals", "in the arbitrage module")
        end)
    end)

    Test("DealsWindow: a failed build is logged as an error and the window shows no rows", function()
        Scenario(nil, function()
            local logs = {}
            Patch(Agio, "Log", function(level, mod, evt, msg, data)
                logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
            end)
            Patch(Model, "StartBuild", function(_, _, onDone)
                onDone({}, "boom")
                return { Cancel = Noop, IsRunning = function() return false end }
            end)
            W.Show()
            local found = nil
            for _, l in ipairs(logs) do
                if l.evt == "rows.build_failed" then found = l end
            end
            AssertTrue(found ~= nil, "rows.build_failed is logged")
            AssertEq(found.level, "error", "at error")
            AssertEq(found.data.failure, "boom", "with the failure")
            AssertEq(#ShownRows(), 0, "no rows after a failed build")
        end)
    end)

    -- Banner ----------------------------------------------------------------------------------------------------------

    Test("DealsWindow: Agio Sync stopped shows the age of its latest data", function()
        local now = _G.time()
        Scenario({ avail = NewAvail({ syncRunning = false, fileAt = now - 7200, lastSyncAt = now - 7200 }) }, function()
            W.Show()
            local expected = Strings.T("warn_stopped", Strings.AgeText(7200, nil))
            AssertTrue(Contains(VisibleTexts(), expected), "the stopped banner with the age of the latest data")
        end)
    end)

    Test("DealsWindow: Agio Sync stopped without any time says it stopped", function()
        Scenario({ avail = NewAvail({ syncRunning = false, fileAt = false, lastSyncAt = false }) }, function()
            W.Show()
            AssertTrue(Contains(VisibleTexts(), Strings.T("warn_stopped_no_time")), "the stopped banner without age")
        end)
    end)

    Test("DealsWindow: a stopped sync takes precedence over out-of-date data", function()
        local now = _G.time()
        Scenario({ avail = NewAvail({ syncRunning = false, stale = true, fileAt = now - 7200 }) }, function()
            W.Show()
            local texts = VisibleTexts()
            AssertTrue(Contains(texts, Strings.T("warn_stopped", Strings.AgeText(7200, nil))), "the stopped banner")
            AssertEq(Contains(texts, Strings.T("warn_stale_file")), false, "not the out-of-date text")
        end)
    end)

    Test("DealsWindow: out-of-date data with the sync running shows the stale text", function()
        Scenario({ avail = NewAvail({ stale = true }) }, function()
            W.Show()
            AssertTrue(Contains(VisibleTexts(), Strings.T("warn_stale_file")), "the stale banner")
        end)
    end)

    Test("DealsWindow: a running sync with fresh data shows no banner", function()
        Scenario(nil, function()
            W.Show()
            local texts = VisibleTexts()
            AssertEq(Contains(texts, Strings.T("warn_stopped_no_time")), false, "no stopped banner")
            AssertEq(Contains(texts, Strings.T("warn_stale_file")), false, "no stale banner")
        end)
    end)

    -- Pool ------------------------------------------------------------------------------------------------------------

    -- `count` profitable items, each with its own price: more rows than a 460 px window shows.
    local function ManyRowsOver(count)
        local over = { quotes = { neutral = {}, horde = {} }, keys = {}, names = {}, icons = {} }
        for i = 1, count do
            local key = "i:" .. tostring(990100 + i)
            over.keys[#over.keys + 1] = key
            over.quotes.neutral[key] = { lowest = 10000 + i * 100, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 }
            over.quotes.horde[key] = { lowest = 50000, lowestAgeSec = 600, activeListings = false, salesPerDay = 1, lowestStale = false }
        end
        return over
    end

    -- Three profitable items bought at 10000 c whose profit is `targets[i]` of the buy price (the sale at the player's
    -- house, 5 % cut). The item ids are 990031, 990032, ... and each one has a name and an icon.
    local function MarginOver(targets)
        local over = { keys = {}, quotes = { neutral = {}, horde = {} }, names = {}, icons = {} }
        local cut = Agio.Money.CutPctFor("horde")
        for i, target in ipairs(targets) do
            local id = 990030 + i
            local key = "i:" .. tostring(id)
            local buy = 10000
            local wanted = math.ceil(buy * (1 + target))
            local sell = math.ceil(wanted / (1 - cut / 100))
            while Agio.Money.NetAfterCut(sell, cut) < wanted do
                sell = sell + 1
            end
            over.keys[#over.keys + 1] = key
            over.quotes.neutral[key] = { lowest = buy, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 }
            over.quotes.horde[key] = { lowest = sell, lowestAgeSec = 600, activeListings = false, salesPerDay = 1, lowestStale = false }
            over.names[id] = "Test item " .. tostring(i)
            over.icons[id] = 600 + i
        end
        return over
    end

    -- The scroll bar of the list: the frame Kit.CreateSlimScrollBar returns (it has SetRange), and its thumb.
    local function ScrollBarOf()
        local found = nil
        Walk(WindowFrame(), function(f)
            if found == nil and rawget(f, "SetRange") then found = f end
        end)
        return found
    end

    local function ThumbOf(bar)
        local thumb = nil
        for _, c in ipairs(bar.__children) do
            if c.__type == "Button" then thumb = c end
        end
        return thumb
    end

    Test("DealsWindow: the row pool grows with a tall window and shows every row that fits", function()
        Scenario(ManyRowsOver(40), function()
            W.Show()
            local short = #ShownRows()
            AssertTrue(short > 0 and short < 40, "the normal window does not fit all rows (got " .. short .. ")")
            WindowFrame():SetSize(760, 800)
            local tall = #ShownRows()
            AssertTrue(tall > short, "more rows show in the taller window")
            AssertTrue(tall >= 24, "at least 24 rows fit an 800 px window (got " .. tall .. ")")
            AssertTrue(#PoolRows() >= tall, "the pool holds every visible row")
        end)
    end)

    -- Scroll bar ------------------------------------------------------------------------------------------------------

    Test("DealsWindow: the scroll bar is anchored to the list below the header and shows when rows overflow", function()
        Scenario(ManyRowsOver(40), function()
            W.Show()
            local bar = ScrollBarOf()
            AssertTrue(bar ~= nil, "the scroll bar exists")
            local top = FindPoint(bar, { "TOPRIGHT" })
            local bottom = FindPoint(bar, { "BOTTOMRIGHT" })
            AssertTrue(top ~= nil and bottom ~= nil, "the bar has a top and a bottom anchor")
            AssertEq(top[2], bar.__parent, "the top is anchored to the list box")
            AssertEq(bottom[2], bar.__parent, "the bottom is anchored to the list box")
            AssertTrue(top[5] <= -24, "the bar starts below the 22 px column header (y " .. top[5] .. ")")
            AssertTrue(bar:GetHeight() > 0, "the bar has a height from its anchors")
            local thumb = ThumbOf(bar)
            AssertTrue(thumb:IsShown(), "the thumb stays visible at rest while 40 rows do not fit")
            bar.__scripts.OnEnter(bar)
            AssertTrue(thumb:IsShown(), "the thumb stays visible while the pointer is over the bar")
            bar.__scripts.OnLeave(bar)
            AssertTrue(thumb:IsShown(), "and stays visible when the pointer leaves")
            local firstRow = ShownRows()[1]
            local rowRight = FindPoint(firstRow, { "TOPRIGHT" })[4]
            local barLeft = top[4] - bar.__w
            AssertTrue(rowRight < barLeft, "the rows end before the bar (row right " .. rowRight .. ", bar left " .. barLeft .. ")")
        end)
    end)

    Test("DealsWindow: dragging the thumb scrolls the list; after the release the mouse wheel scrolls again", function()
        Scenario(ManyRowsOver(40), function()
            W.Show()
            local bar = ScrollBarOf()
            local thumb = ThumbOf(bar)
            local watcher = nil
            for _, c in ipairs(bar.__children) do
                if c.__type == "Frame" and c.__scripts.OnEvent then watcher = c end
            end
            AssertTrue(watcher ~= nil, "the bar listens for the release of the button")
            local cursorY = 300
            Patch(_G, "GetCursorPosition", function() return 0, cursorY end)
            local firstBefore = ShownRows()[1]._rowData.id
            thumb.__scripts.OnMouseDown(thumb, "LeftButton")
            cursorY = 200 -- 100 px down
            thumb.__scripts.OnUpdate(thumb, 0.016)
            local dragged = bar:GetOffset()
            AssertTrue(dragged > 0, "the drag moved the list (offset " .. dragged .. ")")
            AssertTrue(ShownRows()[1]._rowData.id ~= firstBefore, "another row is on top")
            -- The thumb's own OnMouseUp does not come; the client's GLOBAL_MOUSE_UP ends the drag.
            watcher.__scripts.OnEvent(watcher, "GLOBAL_MOUSE_UP", "LeftButton")
            bar.__parent.__scripts.OnMouseWheel(bar.__parent, 1)
            local afterWheel = bar:GetOffset()
            AssertTrue(afterWheel < dragged, "the wheel scrolled up")
            cursorY = 100
            thumb.__scripts.OnUpdate(thumb, 0.016)
            AssertEq(bar:GetOffset(), afterWheel, "a released drag no longer moves the list")
        end)
    end)

    Test("DealsWindow: a fractional offset from a drag draws whole rows, every shown row with its data", function()
        Scenario(ManyRowsOver(40), function()
            W.Show()
            local bar = ScrollBarOf()
            local top = ShownRows()[1]._rowData.id
            bar:SetOffset(5.6)
            local rows = ShownRows()
            AssertTrue(#rows > 0, "rows are shown")
            for i, rf in ipairs(rows) do
                AssertTrue(rf._rowData ~= nil, "shown row " .. i .. " has its data")
            end
            AssertTrue(rows[1]._rowData.id ~= top, "the list moved down")
            bar:SetOffset(5)
            AssertEq(ShownRows()[1]._rowData.id, rows[1]._rowData.id, "offset 5.6 starts at the same row as offset 5")
        end)
    end)

    Test("DealsWindow: the scroll bar has no thumb when every row fits", function()
        Scenario(nil, function()
            W.Show()
            AssertEq(ThumbOf(ScrollBarOf()):IsShown(), false, "two rows fit: no thumb")
        end)
    end)

    -- Icons -----------------------------------------------------------------------------------------------------------

    Test("DealsWindow: each visible row shows the item's icon from the core chain", function()
        Scenario(nil, function()
            W.Show()
            AssertEq(RowOf(ITEM_A)._ico.__texture, 501, "item A shows its icon")
            AssertEq(RowOf(ITEM_B)._ico.__texture, 502, "item B shows its icon")
        end)
    end)

    Test("DealsWindow: an icon not known yet shows the default icon and asks the client for the item", function()
        Scenario({ icons = { [ITEM_A] = 501 } }, function(world)
            W.Show()
            AssertEq(RowOf(ITEM_B)._ico.__texture, ItemInfo.DEFAULT_ICON, "the default icon while unknown")
            AssertTrue(Contains(world.requested, ITEM_B), "the item is requested from the client")
        end)
    end)

    Test("DealsWindow: ITEM_INFO_LOADED redraws the icon of the row that arrived", function()
        Scenario({ icons = { [ITEM_A] = 501 } }, function(world)
            W.Show()
            local row = RowOf(ITEM_B)
            AssertEq(row._ico.__texture, ItemInfo.DEFAULT_ICON, "the default icon before the answer")
            world.icons[ITEM_B] = 502
            Agio.Events.Emit(EVENTS.ITEM_INFO_LOADED, ITEM_B)
            AssertEq(row._ico.__texture, 502, "the icon that arrived is shown")
            AssertEq(RowOf(ITEM_A)._ico.__texture, 501, "the other row keeps its icon")
        end)
    end)

    -- Margin tiers ----------------------------------------------------------------------------------------------------

    Test("DealsWindow: the margin cell is warn below 15%, text up to 50% and good from 50%", function()
        Scenario(MarginOver({ 0.10, 0.30, 1.20 }), function()
            -- The cells keep the role they got: clear it so every row applies its tier in this scenario, and spy on the
            -- role Text.Apply is given for each cell (the spy calls the real Text.Apply, restored with the other stubs).
            for _, rf in ipairs(PoolRows()) do
                rf._cells.margin._arbTone = nil
            end
            local original = Text.Apply
            local applied = {}
            Patch(Text, "Apply", function(fs, role, size)
                applied[#applied + 1] = { fs = fs, role = role }
                return original(fs, role, size)
            end)
            W.Show()
            local function LastRoleOf(fs)
                local role = nil
                for _, a in ipairs(applied) do
                    if a.fs == fs then role = a.role end
                end
                return role
            end
            local thin = RowOf(990031)
            local middle = RowOf(990032)
            local high = RowOf(990033)
            AssertTrue(thin ~= nil and middle ~= nil and high ~= nil, "the three test items have rows")
            AssertTrue(math.abs(thin._rowData.margin - 0.10) < 0.01, "10% margin (got " .. tostring(thin._rowData.margin) .. ")")
            AssertTrue(math.abs(middle._rowData.margin - 0.30) < 0.01, "30% margin (got " .. tostring(middle._rowData.margin) .. ")")
            AssertTrue(math.abs(high._rowData.margin - 1.20) < 0.01, "120% margin (got " .. tostring(high._rowData.margin) .. ")")
            AssertEq(LastRoleOf(thin._cells.margin), "warn", "10%: a thin margin is the warning role")
            AssertEq(LastRoleOf(middle._cells.margin), "text", "30%: a normal margin is the text role")
            AssertEq(LastRoleOf(high._cells.margin), "good", "120%: a good margin is the good role")
        end)
    end)

    -- The arbitrage column headers in their rendered order: the header buttons that are shown, by their left position.
    local function ArbHeaderOrder(labelToKey)
        local found = {}
        Walk(WindowFrame(), function(f)
            if f._sortIcon and f._label and labelToKey[f._label:GetText()] and Visible(f) then
                local p = FindPoint(f, { "TOPLEFT" })
                found[#found + 1] = { key = labelToKey[f._label:GetText()], x = p and p[4] or 0 }
            end
        end)
        table.sort(found, function(a, b) return a.x < b.x end)
        local out = {}
        for i = 1, #found do out[i] = found[i].key end
        return table.concat(out, ",")
    end

    Test("DealsWindow: hiding and reordering the columns changes the rendered header order, the name column stays first", function()
        local GC = Agio.GridColumns
        local labelToKey = {}
        for _, col in ipairs(GC.Catalog("deals")) do
            labelToKey[Agio.Deals.Strings.T(col.labelKey)] = col.key
        end
        local prevVis = Agio.Config.Get("dealsColumns")
        local prevOrder = Agio.Config.Get("dealsColumnOrder")
        Agio.Config.Set("dealsColumns", GC.DefaultVisible("deals"))
        Agio.Config.Set("dealsColumnOrder", GC.DefaultOrder("deals"))
        local ok, err = pcall(function()
            Scenario({}, function()
                W.Show()
                AssertEq(ArbHeaderOrder(labelToKey), "name,buy,sell,profit,margin,age", "the default order of the headers")
                Agio.Config.Set("dealsColumns", { buy = false, sell = true, net = true, profit = true, margin = true, sales = true, age = true })
                AssertEq(ArbHeaderOrder(labelToKey), "name,sell,net,profit,margin,sales,age", "buy hidden: its header is gone")
                Agio.Config.Set("dealsColumnOrder", { "age", "sales", "margin", "profit", "net", "sell", "buy" })
                AssertEq(ArbHeaderOrder(labelToKey), "name,age,sales,margin,profit,net,sell", "the saved order is rendered, name still first")
            end)
        end)
        Agio.Config.Set("dealsColumns", prevVis)
        Agio.Config.Set("dealsColumnOrder", prevOrder)
        if not ok then error(err, 0) end
    end)

    -- Preferences: the directions offered, the direction and type on open, the sales filter --------------------------

    local PREF_KEYS = { "dealsDirections", "dealsOpenDirection", "dealsOnlyWithSales", "dealsOpenKind" }

    -- Runs fn with the given preferences set, and the four arbitrage preferences put back afterwards (also when fn fails).
    local function WithPrefs(values, fn)
        local saved = {}
        for i = 1, #PREF_KEYS do
            local v = Agio.Config.Get(PREF_KEYS[i])
            if type(v) == "table" then
                local copy = {}
                for k, x in pairs(v) do copy[k] = x end
                v = copy
            end
            saved[PREF_KEYS[i]] = v
        end
        for k, v in pairs(values) do
            Agio.Config.Set(k, v)
        end
        local ok, err = pcall(fn)
        for i = 1, #PREF_KEYS do
            Agio.Config.Set(PREF_KEYS[i], saved[PREF_KEYS[i]])
        end
        if not ok then error(err, 0) end
    end

    -- The route picker of the subtitle: the minimal picker (Theme.Choice.CreateMinimalPicker) with the route items.
    local function RoutePicker()
        local found = nil
        Walk(WindowFrame(), function(f)
            if f._items and f._opts and f.__scripts.OnClick then found = f end
        end)
        return found
    end

    -- Opens the route menu (the menu is captured, not drawn) and returns its entries: the header, then one entry per route.
    local function RouteMenu()
        local picker = RoutePicker()
        AssertTrue(picker ~= nil, "the route picker exists")
        local entries = nil
        Patch(Agio.Theme.Menu, "Show", function(_, items) entries = items end)
        picker.__scripts.OnClick(picker)
        AssertTrue(entries ~= nil, "the picker opens a menu")
        return entries
    end

    -- The entry of a route menu for a direction, nil when the menu does not offer it.
    local function RouteEntryOrNil(entries, dir)
        local label = Strings.DirectionLabel(dir)
        for _, e in ipairs(entries) do
            if e.label == label then return e end
        end
        return nil
    end

    -- The subtitle of the count after the route, in the client's language.
    local function SubCount(n)
        return Strings.T("subtitle_count", Strings.T("count", n))
    end

    local function RouteCount(entries)
        local n = 0
        for _, e in ipairs(entries) do
            if e.label ~= nil then n = n + 1 end
        end
        return n
    end

    local NEUTRAL_TO_OWN = { key = "neutral_to_own", from = "neutral", to = "horde" }
    local OWN_TO_NEUTRAL = { key = "own_to_neutral", from = "horde", to = "neutral" }

    Test("DealsWindow: only one direction on: the route menu offers only that direction", function()
        Scenario(nil, function()
            WithPrefs({ dealsDirections = { neutral_to_own = false, own_to_neutral = true } }, function()
                W.Show()
                local entries = RouteMenu()
                AssertEq(RouteEntryOrNil(entries, NEUTRAL_TO_OWN), nil, "Blackwater -> Horda is not offered")
                AssertTrue(RouteEntryOrNil(entries, OWN_TO_NEUTRAL) ~= nil, "Horda -> Blackwater is offered")
                AssertEq(RouteCount(entries), 1, "one route in the menu")
                AssertEq(entries[1].header, Strings.T("route_header"), "the menu header is Ruta")
                W.Hide()
            end)
        end)
    end)

    Test("DealsWindow: the route is the minimal picker in the subtitle: tooltip Cambiar la ruta, its label is the route", function()
        Scenario(nil, function()
            WithPrefs({ dealsOpenDirection = "neutral_to_own" }, function()
                W.Show()
                local picker = RoutePicker()
                AssertTrue(picker ~= nil, "the picker exists")
                AssertEq(picker._tooltip, Strings.T("route_tip"), "the tooltip is Cambiar la ruta")
                AssertEq(picker._label:GetText(), Strings.DirectionLabel(NEUTRAL_TO_OWN), "the label is the route on open")
                W.Hide()
            end)
        end)
    end)

    Test("DealsWindow: the subtitle is the count after the route, always plural (one row included)", function()
        Scenario(nil, function()
            WithPrefs({ dealsOpenDirection = "neutral_to_own" }, function()
                W.Show()
                AssertEq(WindowFrame().headerSub:GetText(), SubCount(2), "two rows: plural")
                -- Every layout of the shell places the heading again: the count must stay after the picker, not on it.
                WindowFrame():RelayoutShell()
                local points = WindowFrame().headerSub.__points
                AssertEq(#points, 1, "one anchor")
                AssertEq(points[1][1], "LEFT", "the count starts")
                AssertEq(points[1][2], RoutePicker(), "after the route picker")
                AssertEq(points[1][3], "RIGHT", "at its right edge")
                W.Hide()
            end)
        end)
        Scenario(SplitWorld(), function()
            WithPrefs({ dealsOpenDirection = "neutral_to_own" }, function()
                W.Show()
                AssertEq(WindowFrame().headerSub:GetText(), SubCount(1), "Otros has one row: still plural")
                local comp = KindButton(Strings.T("kind_components"))
                comp.__scripts.OnClick(comp)
                AssertEq(WindowFrame().headerSub:GetText(), SubCount(1), "Componentes has one row too")
                AssertEq(RoutePicker()._label:GetText(), Strings.DirectionLabel(NEUTRAL_TO_OWN), "the route does not change with the section")
                W.Hide()
            end)
        end)
    end)

    Test("DealsWindow: the preference of the direction on open is the one shown on open; the route menu switches it until close", function()
        Scenario(nil, function()
            WithPrefs({ dealsOpenDirection = "own_to_neutral" }, function()
                W.Show()
                AssertEq(#ShownRows(), 0, "opens on Horda -> Blackwater (no quotes in this world)")
                AssertEq(RoutePicker()._label:GetText(), Strings.DirectionLabel(OWN_TO_NEUTRAL), "the picker shows the route on open")
                local entries = RouteMenu()
                RouteEntryOrNil(entries, NEUTRAL_TO_OWN).onClick()
                AssertEq(#ShownRows(), 2, "the route menu switches to Blackwater -> Horda on the fly")
                AssertEq(RoutePicker()._label:GetText(), Strings.DirectionLabel(NEUTRAL_TO_OWN), "the picker follows the route")
                AssertEq(WindowFrame().headerSub:GetText(), SubCount(2), "the count follows the route")
                W.Hide()
                W.Show()
                AssertEq(#ShownRows(), 0, "a new open starts again from the preference")
            end)
        end)
    end)

    Test("DealsWindow: the type on open comes from its preference; the top bar switches it on the fly", function()
        Scenario(SplitWorld(), function()
            WithPrefs({ dealsOpenKind = "components" }, function()
                W.Show()
                AssertEq(#ShownRows(), 1, "Componentes on open: only the stackable row")
                AssertEq(ShownRows()[1]._rowData.id, ITEM_A, "item A is Trade Goods")
                local others = KindButton(Strings.T("kind_others"))
                others.__scripts.OnClick(others)
                AssertEq(#ShownRows(), 1, "Otros on the fly: the non-stackable row")
                AssertEq(ShownRows()[1]._rowData.id, ITEM_B, "item B does not stack")
                W.Hide()
            end)
        end)
    end)

    Test("DealsWindow: only items with sales is a preference: it applies on open and live while the window is shown", function()
        local world = NewWorld(nil)
        world.quotes.horde[KEY_B].salesPerDay = 0 -- item B has no sales in the destination house
        Scenario(world, function()
            WithPrefs({ dealsOnlyWithSales = true }, function()
                W.Show()
                AssertEq(#ShownRows(), 1, "with the preference: only the item with sales")
                AssertEq(ShownRows()[1]._rowData.id, ITEM_A, "item A has sales")
                Agio.Config.Set("dealsOnlyWithSales", false)
                AssertEq(#ShownRows(), 2, "turned off while shown: both rows again")
                Agio.Config.Set("dealsOnlyWithSales", true)
                AssertEq(#ShownRows(), 1, "turned on while shown: the filter applies at once")
                W.Hide()
            end)
        end)
    end)

    Test("DealsWindow: a direction turned off while shown leaves the route menu; the window moves to the one still on", function()
        Scenario(nil, function()
            WithPrefs({ dealsDirections = { neutral_to_own = true, own_to_neutral = true } }, function()
                W.Show()
                AssertEq(#ShownRows(), 2, "neutral -> own is the active direction with both on")
                Agio.Config.Set("dealsDirections", { neutral_to_own = false, own_to_neutral = true })
                local entries = RouteMenu()
                AssertEq(RouteEntryOrNil(entries, NEUTRAL_TO_OWN), nil, "its entry leaves the route menu")
                AssertTrue(RouteEntryOrNil(entries, OWN_TO_NEUTRAL) ~= nil, "the other entry is offered")
                AssertEq(RoutePicker()._label:GetText(), Strings.DirectionLabel(OWN_TO_NEUTRAL), "the picker shows the route it moved to")
                AssertEq(#ShownRows(), 0, "the window moved to Horda -> Blackwater (no quotes in this world)")
                Agio.Config.Set("dealsDirections", { neutral_to_own = true, own_to_neutral = true })
                entries = RouteMenu()
                AssertTrue(RouteEntryOrNil(entries, NEUTRAL_TO_OWN) ~= nil, "turned on again: its entry is back")
                AssertEq(#ShownRows(), 0, "the window stays on the direction it moved to")
                W.Hide()
            end)
        end)
    end)

    -- Ignore and the ignored view ----------------------------------------------------------------------------------------

    -- The ignore icon of the list header: the toggle of the ignored view, found by its count tooltip.
    local function IgnoredIcon()
        local tip = Strings.T("ignored_count", #Agio.Deals.Hidden.GetHidden())
        local found = nil
        Walk(WindowFrame(), function(f)
            if f._tooltip == tip and f._icon and f.__scripts.OnClick then found = f end
        end)
        AssertTrue(found ~= nil, "the ignored icon reads " .. tip)
        return found
    end

    Test("DealsWindow: the ignore icon hides a row at once; the header icon counts the ignored items and toggles the ignored view; the ignored view lists them with restore; restore lists them again", function()
        Agio.db.dealsHiddenItems = nil
        local ok, err = pcall(function()
            Scenario(nil, function()
                W.Show()
                AssertEq(#ShownRows(), 2, "both items are listed")
                local rowB = RowOf(ITEM_B)
                AssertTrue(rowB ~= nil and rowB._ignoreBtn:IsShown(), "the ignore icon is on the row")
                rowB._ignoreBtn.__scripts.OnClick(rowB._ignoreBtn)
                AssertEq(RowOf(ITEM_B), nil, "the ignored row leaves the list at once")
                AssertTrue(Agio.Deals.Hidden.IsHidden(ITEM_B), "the item is stored as ignored")
                AssertEq(#ShownRows(), 1, "the other row stays")
                local icon = IgnoredIcon()
                AssertEq(icon._restAlpha, 0.3, "the header icon rests at the list's rest alpha")
                icon.__scripts.OnClick(icon)
                AssertEq(#ShownRows(), 1, "the ignored view lists the ignored item")
                AssertEq(IgnoredIcon()._restAlpha, 1, "the header icon is at full strength while the ignored view is on")
                AssertTrue(Visible(HeaderNamed(Strings.T("col_buy"))), "the column headers stay in the ignored view")
                local ignoredRow = RowOf(ITEM_B)
                AssertTrue(ignoredRow ~= nil, "item B is in the ignored view")
                AssertTrue(ignoredRow._restoreBtn:IsShown(), "with a restore button")
                AssertEq(ignoredRow._ignoreBtn:IsShown(), false, "no ignore icon in the ignored view")
                ignoredRow._restoreBtn.__scripts.OnClick(ignoredRow._restoreBtn)
                AssertEq(RowOf(ITEM_B), nil, "restored: it leaves the ignored view")
                AssertEq(Agio.Deals.Hidden.IsHidden(ITEM_B), false, "no longer stored as ignored")
                AssertTrue(Contains(VisibleTexts(), Strings.T("empty_ignored")), "the ignored view says it is empty")
                local back = IgnoredIcon()
                back.__scripts.OnClick(back)
                local restored = RowOf(ITEM_B)
                AssertTrue(restored ~= nil, "back in the normal view: item B is listed again")
                AssertEq(restored._ignoreBtn:IsShown(), true, "with its ignore icon")
                AssertEq(IgnoredIcon()._restAlpha, 0.3, "the header icon rests again in the normal view")
                W.Hide()
            end)
        end)
        Agio.db.dealsHiddenItems = nil
        if not ok then error(err, 0) end
    end)

    Test("DealsWindow: the ignored view is session state: it starts off each time the window opens", function()
        Agio.db.dealsHiddenItems = nil
        local ok, err = pcall(function()
            Scenario(nil, function()
                W.Show()
                local rowB = RowOf(ITEM_B)
                rowB._ignoreBtn.__scripts.OnClick(rowB._ignoreBtn)
                local icon = IgnoredIcon()
                icon.__scripts.OnClick(icon)
                AssertEq(#ShownRows(), 1, "the ignored view is on")
                W.Hide()
                W.Show()
                AssertEq(#ShownRows(), 1, "reopened: the normal view, item A only")
                AssertEq(RowOf(ITEM_B), nil, "the ignored item stays out of the normal view")
                W.Hide()
            end)
        end)
        Agio.db.dealsHiddenItems = nil
        if not ok then error(err, 0) end
    end)

    Test("DealsWindow: the row ignore icon is 16 px with the glyph at 10 px and rest alpha 0.3; the header icon matches its right edge", function()
        Scenario(nil, function()
            W.Show()
            local row = RowOf(ITEM_B)
            AssertTrue(row ~= nil, "item B has a row")
            AssertEq(row._ignoreBtn:GetWidth(), 16, "the row icon is 16 px")
            AssertEq(row._ignoreBtn._icon:GetWidth(), 10, "the row glyph is 10 px")
            AssertEq(row._ignoreBtn._restAlpha, 0.3, "the row glyph rests at 0.3")
            local icon = IgnoredIcon()
            AssertEq(icon:GetWidth(), 16, "the header icon is 16 px")
            AssertEq(icon._icon:GetWidth(), 10, "the header glyph is 10 px")
            -- The right edge: the row's icon is anchored to its row (TOPRIGHT inset 8, icon inset 2); the header icon to the header
            -- bar (TOPRIGHT inset 6, icon inset 4). Both must land on the same x.
            local rowPoint = FindPoint(row._ignoreBtn, { "RIGHT" })
            local rowEdge = FindPoint(row, { "TOPRIGHT" })
            local iconPoint = FindPoint(icon, { "RIGHT" })
            local headerEdge = FindPoint(icon.__parent, { "TOPRIGHT" })
            AssertEq(rowEdge[4] + rowPoint[4], headerEdge[4] + iconPoint[4], "the header icon sits over the rows' icons")
            AssertEq(FindPoint(row._ignoreBtn, { "RIGHT" })[4], -2, "the row icon keeps its margin of 2 px")
            W.Hide()
        end)
    end)


    Test("DealsWindow: a selected row that leaves the route (no offers now) takes the aside back to empty", function()
        Scenario(nil, function(world)
            W.Show()
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertEq(ShownTextFrame(Strings.T("aside_empty")), nil, "the selected row shows its detail")
            -- The house of the item has no offers now: its quote says so, and HOUSE_PRICES_UPDATED names the item.
            world.quotes.horde[KEY_B] = { lowest = 50000, lowestAgeSec = 600, noListings = true, lowestAt = 0 }
            W.OnHousePricesUpdated({ KEY_B })
            AssertEq(#ShownRows(), 1, "the row left the list")
            AssertTrue(ShownTextFrame(Strings.T("aside_empty")) ~= nil, "the aside is empty again")
            -- The price comes back: the row is listed again, and it is not selected by itself.
            world.quotes.horde[KEY_B] = { lowest = 50000, lowestAgeSec = 600, activeListings = false, salesPerDay = 1, lowestStale = false }
            W.OnHousePricesUpdated({ KEY_B })
            AssertEq(#ShownRows(), 2, "the row is listed again")
            AssertTrue(ShownTextFrame(Strings.T("aside_empty")) ~= nil, "and the aside stays empty: the selection was dropped")
            W.Hide()
        end)
    end)

    Test("DealsWindow: ITEM_KEY_ITEM_INFO_RECEIVED fills the deposit line for the open item only", function()
        Scenario(nil, function()
            Patch(AH, "GetOpenHouseKey", function() return "horde" end)
            local keyInfo = {}
            local askCount = 0
            Patch(AH.Api, "GetItemKeyInfo", function(key)
                askCount = askCount + 1
                return keyInfo[key and key.itemID]
            end)
            Patch(AH.Post, "CalculateDeposit", function(_, isComm)
                if isComm then
                    return 47500, true
                end
                return 0, false
            end)
            W.Show()
            local row = RowOf(ITEM_B)
            row.__scripts.OnClick(row)
            AssertTrue(ShownTextFrame(Strings.T("aside_no_data")) ~= nil, "deposit starts as no data while unknown")
            local askedBefore = askCount
            -- An answer for another item does not refresh the open detail.
            keyInfo[ITEM_A] = { isCommodity = true }
            Agio.Events.FireWoWEventForTests("ITEM_KEY_ITEM_INFO_RECEIVED", ITEM_A)
            AssertEq(askCount, askedBefore, "unrelated item does not trigger a deposit refresh")
            AssertTrue(ShownTextFrame(Strings.T("aside_no_data")) ~= nil, "still no data after unrelated item")
            -- The answer for the open item fills in the deposit line.
            keyInfo[ITEM_B] = { isCommodity = true }
            Agio.Events.FireWoWEventForTests("ITEM_KEY_ITEM_INFO_RECEIVED", ITEM_B)
            AssertTrue(ShownTextFrame(Agio.Money.FormatCompact(47500)) ~= nil, "deposit line updates to 4g 75s on answer")
            W.Hide()
        end)
    end)
end
