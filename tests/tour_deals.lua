-- Offline tests for the guided tour of the Deals window (Agio_Deals/UI/Tours/Deals.lua). The window is built against a frame
-- stub, as tests/deals_window.lua does (its stub is local to that file, so this one carries a copy of the parts it needs).
-- The texts are checked in both languages and against the limits of the tour (a title of at most 4 words, a text under 170
-- characters). Each step's zone is resolved on the built window: a shown frame, or nil without an error when the zone is
-- missing or the window is hidden. No step clicks, selects, writes a preference or refreshes: Config.Set is counted.
-- Loaded by tests/run.lua after tests/deals_window.lua.

return function(Test, AssertEq, AssertTrue)
    local Agio = _G.Agio
    local W = Agio.UI.DealsWindow
    local PE = Agio.PriceEngine
    local ItemInfo = Agio.ItemInfo
    local Model = Agio.Deals.Model
    local TOUR_STRINGS = "tour_deals"

    local ITEM_A = 990031 -- item ids of this file: no fixture or other test uses them
    local KEY_A = "i:990031"
    local NAME_A = "Hierro de prueba"

    -- Frame stub -------------------------------------------------------------------------------------------------------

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

    -- A frame is visible when it and every parent is shown (as the client: IsVisible reads the parents too).
    local function Visible(f)
        local cur = f
        while cur do
            if cur.__shown == false then return false end
            cur = cur.__parent
        end
        return true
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
    function FrameApi:IsVisible() return Visible(self) end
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
    function FrameApi:GetStringWidth() return #tostring(self.__text or "") * 3 end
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
            rawset(_G, name, f)
        end
        return f
    end

    -- Stubs and scenarios ----------------------------------------------------------------------------------------------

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
    local function NewAvail()
        local now = _G.time()
        return {
            connected = true,
            houses = { horde = true, neutral = true },
            syncRunning = true,
            lastSyncAt = now,
            fileAt = now,
            fileAgeSec = 0,
            stale = false,
        }
    end

    -- Runs fn(world) with the client stubs in place: no price (the empty state) unless the world gives quotes. The window
    -- is hidden and every stub restored afterwards, also when fn fails.
    local function Scenario(withPrices, fn)
        local world = {
            keys = withPrices and { KEY_A } or {},
            quotes = withPrices and {
                neutral = { [KEY_A] = { lowest = 10000, lowestStale = false, lowestAgeSec = 600, lowestAgeDays = 0 } },
                horde = { [KEY_A] = { lowest = 30000, lowestAgeSec = 600, activeListings = false, salesPerDay = 2.5, lowestStale = false } },
            } or {},
        }
        Patch(_G, "CreateFrame", CreateFrameStub)
        Patch(_G, "UIParent", CreateFrameStub("Frame", nil, nil))
        Patch(_G, "C_Timer", nil) -- no frame timer: the rows are drawn at once
        Patch(_G, "GameTooltip", { SetOwner = Noop, SetItemByID = Noop, AddLine = Noop, Show = Noop, Hide = Noop })
        Patch(Agio.AH, "PlayerHouseKey", function() return "horde" end)
        Patch(PE, "GetHousesAvailability", function() return NewAvail() end)
        Patch(_G.TestAddonNs, "PricebookClientStatus", { state = "running", last_sync_unix = _G.time() })
        Patch(PE, "GetHouseItemKeys", function(house)
            if house == "neutral" then return world.keys end
            return {}
        end)
        Patch(PE, "GetHouseQuote", function(itemKey, houseKey)
            local byHouse = world.quotes[houseKey]
            return byHouse and byHouse[itemKey] or nil
        end)
        Patch(ItemInfo, "Name", function(source)
            if tonumber(source) == ITEM_A then return NAME_A end
            return nil
        end)
        Patch(ItemInfo, "Request", Noop)
        Patch(ItemInfo, "ResolveIcon", function() return nil end)
        Patch(Agio.ItemCatalog, "Kind", function() return "others" end)

        local ok, err = pcall(fn)
        pcall(W.Hide)
        if _G.AgioDealsFrame then
            _G.AgioDealsFrame:SetSize(940, 560)
        end
        RestorePatches()
        if not ok then
            error(err, 0)
        end
    end

    -- Helpers ----------------------------------------------------------------------------------------------------------

    local function Tour()
        local def = Agio.Tour.Get("deals", "_")
        AssertTrue(def ~= nil, "the Deals window has a tour")
        return def
    end

    -- The characters of a UTF-8 text (its bytes that do not continue a character).
    local function Chars(s)
        local _, n = s:gsub("[^\128-\191]", "")
        return n
    end

    -- The sentences of a text: its full stops, exclamation and question marks (a one-sentence text has one, at its end).
    local function Sentences(s)
        local _, n = s:gsub("[%.!%?]", "")
        return n
    end

    local function Words(s)
        local n = 0
        for _ in s:gmatch("%S+") do n = n + 1 end
        return n
    end

    -- Calls every step's zone on the window and returns the results by step index (nil for a skipped step).
    local function ResolveAll()
        local def = Tour()
        local out = {}
        for i, step in ipairs(def.steps) do
            local ok, result = pcall(step.at, _G.AgioDealsFrame)
            AssertTrue(ok, "step " .. i .. " resolves without an error: " .. tostring(result))
            out[i] = result
        end
        return out
    end

    -- Tests ------------------------------------------------------------------------------------------------------------

    Test("DealsTour: the window registers one tour of six steps, with its strings", function()
        local def = Tour()
        AssertEq(def.window, "deals", "the window key")
        AssertEq(def.section, "_", "the window has one tour (its sections are item kinds)")
        AssertEq(def.strings, TOUR_STRINGS, "the strings namespace")
        AssertEq(#def.steps, 6, "six steps: one tour through the window, the main things only")
        for i, step in ipairs(def.steps) do
            AssertEq(step.key, nil, "step " .. i .. " has no quick-tour key (one tour only)")
        end
    end)

    Test("DealsTour: every title and text is registered in both languages within the limits", function()
        local def = Tour()
        for i, step in ipairs(def.steps) do
            local title = Agio.Strings.Entry(TOUR_STRINGS, step.title)
            local text = Agio.Strings.Entry(TOUR_STRINGS, step.text)
            AssertTrue(title ~= nil and text ~= nil, "step " .. i .. " has its keys")
            AssertTrue(type(title.es) == "string" and title.es ~= "", "step " .. i .. " title es")
            AssertTrue(type(title.en) == "string" and title.en ~= "", "step " .. i .. " title en")
            AssertTrue(type(text.es) == "string" and text.es ~= "", "step " .. i .. " text es")
            AssertTrue(type(text.en) == "string" and text.en ~= "", "step " .. i .. " text en")
            AssertTrue(Words(title.es) <= 3 and Words(title.en) <= 3, "step " .. i .. " title has at most 3 words")
            AssertTrue(Chars(text.es) <= 110, "step " .. i .. " es text has at most 110 characters")
            AssertTrue(Chars(text.en) <= 110, "step " .. i .. " en text has at most 110 characters")
            AssertEq(Sentences(text.es), 1, "step " .. i .. " es text is one sentence")
            AssertEq(Sentences(text.en), 1, "step " .. i .. " en text is one sentence")
            AssertTrue(not text.es:find("!", 1, true) and not text.en:find("!", 1, true), "step " .. i .. " has no exclamation mark")
        end
    end)

    Test("DealsTour: the texts start with what the player gets, and no two steps open with the same word", function()
        local def = Tour()
        local forbidden = { "Aquí", "Este botón", "En esta zona", "Here you can" }
        local previous = { es = nil, en = nil }
        for i, step in ipairs(def.steps) do
            local text = Agio.Strings.Entry(TOUR_STRINGS, step.text)
            for _, lang in ipairs({ "es", "en" }) do
                for _, phrase in ipairs(forbidden) do
                    AssertTrue(not text[lang]:find(phrase, 1, true), "step " .. i .. " " .. lang .. " avoids: " .. phrase)
                end
                local first = text[lang]:match("^(%S+)")
                AssertTrue(first ~= previous[lang], "step " .. i .. " " .. lang .. " does not repeat the opening word")
                previous[lang] = first
            end
        end
    end)

    Test("DealsTour: the mouse hints are the row click and the ignore icon only", function()
        local def = Tour()
        for i, step in ipairs(def.steps) do
            if step.mouse ~= nil then
                AssertTrue(step.mouse == "left" or step.mouse == "middle" or step.mouse == "right" or step.mouse == "drag",
                    "step " .. i .. " has a known mouse hint")
            end
        end
        AssertEq(def.steps[1].mouse, nil, "the route and the refresh are not a single mouse hint")
        AssertEq(def.steps[4].mouse, "left", "the row click is a left click")
        AssertEq(def.steps[5].mouse, "left", "the ignore icon is a left click")
    end)

    -- Calls every zone of the tour on the window and checks each result: a list of shown frames, or nil.
    local function AssertZonesShown(results, shownSteps)
        for _, i in ipairs(shownSteps) do
            AssertTrue(type(results[i]) == "table" and #results[i] > 0, "step " .. i .. " has its zone shown")
            for _, f in ipairs(results[i]) do
                AssertTrue(f:IsVisible(), "step " .. i .. " resolves to a visible frame")
            end
        end
    end

    Test("DealsTour: with no prices, the zones resolve to shown frames, the refresh is skipped and nothing is written", function()
        Scenario(false, function()
            local writes = 0
            Patch(Agio.Config, "Set", function() writes = writes + 1 end)
            W.Show()
            local results = ResolveAll()
            AssertEq(#results[1], 1, "the route alone: the refresh is skipped without an Auction House open")
            AssertEq(#results[2], 2, "the sections and the search box")
            AssertEq(#results[3], 1, "the column header")
            AssertEq(#results[4], 1, "the aside")
            AssertEq(#results[5], 1, "the ignore toggle alone, with no row to point at")
            AssertEq(#results[6], 1, "the empty state when there are no prices")
            AssertZonesShown(results, { 1, 2, 3, 4, 5, 6 })
            AssertEq(writes, 0, "no preference is written")
        end)
    end)

    Test("DealsTour: with prices, the ignore zones are the header toggle and a row, and the empty state is skipped", function()
        Scenario(true, function()
            W.Show()
            local results = ResolveAll()
            AssertEq(results[6], nil, "the empty state is skipped while rows are shown")
            AssertEq(#results[5], 2, "the ignore zones are the header toggle and one row")
            AssertTrue(results[5][2]:IsVisible(), "the row ignore icon is visible")
        end)
    end)

    Test("DealsTour: a hidden window resolves every zone to nil without an error", function()
        Scenario(true, function()
            W.Show()
            W.Hide()
            local results = ResolveAll()
            for i = 1, 6 do
                AssertEq(results[i], nil, "step " .. i .. " is skipped while the window is hidden")
            end
        end)
    end)
end
