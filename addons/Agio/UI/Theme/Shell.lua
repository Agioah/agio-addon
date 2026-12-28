-- Window shell and window lifecycle for Agio.Theme (SPEC §9): Theme.Window.Create builds a window, its title bar, close
-- and native buttons, optional header, navigation, aside, footer and resize memory. All looks go through Theme.Paint.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Window = {}
Theme.Window = Window

Window.SIZES = {
  ah = { def = { 1232, 680 }, min = { 900, 560 }, max = { 1500, 960 } },
  -- The Auction House in browse mode (Ver subasta): its own size and place, saved under windowLayout.ahView (see Window.UseLayout).
  ahView = { def = { 880, 642 }, min = { 800, 520 }, max = { 1500, 960 } },
  dashboard = { def = { 1000, 620 }, min = { 820, 520 }, max = { 1400, 900 } },
  mail = { def = { 980, 620 }, min = { 800, 520 }, max = { 1400, 900 } },
  config = { def = { 1020, 640 }, min = { 860, 540 }, max = { 1280, 860 } },
  deals = { def = { 940, 560 }, min = { 780, 460 }, max = { 1400, 900 } },
  advisor = { def = { 860, 580 }, min = { 700, 420 }, max = { 1200, 900 } },
  finder = { def = { 640, 520 }, min = { 520, 380 }, max = { 960, 800 } },
  farm = { def = { 460, 300 }, min = { 380, 200 }, max = { 640, 600 } },
  farmCompact = { def = { 260, 240 }, min = { 260, 200 }, max = { 640, 600 } },
  quicklist = { def = { 340, 680 }, min = { 300, 360 }, max = { 460, 960 } },
  matlist = { def = { 360, 460 }, min = { 300, 280 }, max = { 480, 800 } },
  welcome = { def = { 760, 620 }, min = { 760, 620 }, max = { 760, 620 } },
  fallback = { def = { 720, 500 }, min = { 320, 220 }, max = { 1600, 1000 } },
}

-- The prototype's heading (.hd): the title's line is 1.15 times its size, the subtitle's 1.4, 2 px between them and 10 px
-- under the last one.
local TITLE_LINE, SUB_LINE = 1.15, 1.4
local SUB_GAP, HEADER_BOTTOM = 2, 10
-- The window's 1 px edge: its content starts inside it.
local EDGE = 1
-- How much the client's box of a text sits above the middle of its CSS line, in pixels, for the title and the subtitle.
local SUB_RISE = 4
--- The client draws a 20 px title lower than the prototype: it rises 3 px; the other sizes rise 1 px.
---@param px number the title's size
---@return number
local function TitleRise(px)
  return px == 20 and 3 or 1
end

-- The heading of a page (.hd) for a window that lays its own columns out (the Auction House). The shell's heading uses it too.
local Heading = {}
Theme.Heading = Heading

--- The heading of the active variation, from the line it starts at.
---@return table metrics { title = y of the title, sub = y of the subtitle, height = with a subtitle, bare = without one }
function Heading.Metrics()
  local topPad = math.max(0, Theme.Num("pad") - 4)
  local _, titlePx = Theme.FontFor("h2")
  local _, subPx = Theme.FontFor("body")
  local titleLine = titlePx * TITLE_LINE
  return {
    title = topPad + TitleRise(titlePx),
    sub = math.floor(topPad + titleLine + SUB_GAP + SUB_RISE),
    height = math.floor(topPad + titleLine + SUB_GAP + subPx * SUB_LINE + HEADER_BOTTOM + 0.5),
    bare = math.floor(topPad + titleLine + HEADER_BOTTOM + 0.5),
  }
end

--- The text of a heading, in capitals when the skin writes its titles so (token tt).
---@param fs FontString
---@param textOf fun(): string
function Heading.SetTitle(fs, textOf)
  Theme.Text.SetComposed(fs, function()
    local text = tostring(textOf() or "")
    return Theme.Enum("tt") == "upper" and Theme.Text.Upper(text) or text
  end)
end

--- Puts a title and its subtitle on the lines of the heading of `host`.
---@param host Frame
---@param title FontString
---@param sub FontString|Frame
---@param x number
function Heading.Place(host, title, sub, x)
  local m = Heading.Metrics()
  title:ClearAllPoints()
  title:SetPoint("TOPLEFT", host, "TOPLEFT", x, -m.title)
  sub:ClearAllPoints()
  sub:SetPoint("TOPLEFT", host, "TOPLEFT", x, -m.sub)
end

local FOOTER_H = 38
-- The title bar's left padding, and the room of its close button and of the game window's one.
local TITLE_PAD, TITLE_CLOSE_PAD, TITLE_NATIVE_PAD = 14, 44, 74
local ASIDE_W = 280
local ASIDE_PAD = 16

local function FindSection(sections, id)
  for i = 1, #sections do
    if sections[i].id == id then
      return sections[i]
    end
  end
  return nil
end

local function ResolveText(value)
  if type(value) == "function" then
    return tostring(value() or "")
  end
  return tostring(value or "")
end

-- A plain string that a translation call returned (a window title made with T) is read from its source on every render, so
-- a change of language shows it in the new language. A literal string, or a function, is kept as it is.
local function LiveText(value)
  if type(value) == "string" and Agio.Strings and Agio.Strings.Live then
    return Agio.Strings.Live(value)
  end
  return value
end

local function GetSectionTitle(sec, def)
  if type(sec) == "table" then
    if sec.title ~= nil then
      return sec.title
    end
    if sec.label ~= nil then
      return sec.label
    end
  end
  return def.headerTitle or def.title
end

local function GetSectionSubtitle(sec, def)
  if type(sec) == "table" then
    if sec.subtitle ~= nil then
      return sec.subtitle
    end
    if sec.sub ~= nil then
      return sec.sub
    end
  end
  return def.subtitle
end

-- ----------------------------------------------------------------------------
-- Escape and resize lifecycle
-- ----------------------------------------------------------------------------

local escPending = {}
local regenFrame = nil

--- Registers a frame name in UISpecialFrames (Escape closes the window).
---@param name string|nil
---@return boolean
function Window.AddEscName(name)
  if type(name) ~= "string" or name == "" then
    Agio.Log("warn", "theme", "shell.esc.noname", "ESC close needs a named frame")
    return false
  end
  local special = _G.UISpecialFrames
  if type(special) ~= "table" then
    Agio.Log("warn", "theme", "shell.esc.unavailable", "UISpecialFrames is not available", { frame = name })
    return false
  end
  local function Add()
    for i = 1, #special do
      if special[i] == name then
        return true
      end
    end
    table.insert(special, name)
    Agio.Log("debug", "theme", "shell.esc.registered", "Window closes with ESC", { frame = name })
    return true
  end
  if not (_G.InCombatLockdown and _G.InCombatLockdown()) then
    return Add()
  end
  escPending[#escPending + 1] = name
  Agio.Log("info", "theme", "shell.esc.deferred", "ESC close deferred until combat ends", { frame = name })
  if not regenFrame then
    regenFrame = CreateFrame("Frame")
    regenFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    regenFrame:SetScript("OnEvent", function()
      local specials = _G.UISpecialFrames
      for i = 1, #escPending do
        if type(specials) == "table" then
          local seen = false
          for j = 1, #specials do
            if specials[j] == escPending[i] then
              seen = true
              break
            end
          end
          if not seen then
            table.insert(specials, escPending[i])
          end
        end
      end
      escPending = {}
    end)
  end
  return true
end

--- Makes ESC hide a named frame. Inside combat the change is deferred to PLAYER_REGEN_ENABLED.
---@param frame Frame
---@return boolean
function Window.RegisterEscClose(frame)
  local name = frame and frame.GetName and frame:GetName()
  return Window.AddEscName(name)
end

--- Makes a window draggable and resizable within bounds, with the layout saved in `windowLayout.<layoutKey>`.
---@class AgioThemeResizableFrame: Frame
---@field _agioResizeKey string|nil the layout key the window saves its size and place under (the active one)
---@field _agioResizeBounds number[]|nil { minW, minH, maxW, maxH } of the active layout
---@field _agioSizing boolean|nil true while the resize grip is dragging this window
---@field _agioSizingEndFns (fun())[]|nil callbacks run once when a grip resize ends
---@field _persistLayout (fun())|nil
---@field _grip Button|nil
---@field titlebar Frame|nil
---@field titleBar Frame|nil

--- Returns the ancestor frame currently being resized with its grip, or nil.
---@param region table|nil
---@return AgioThemeResizableFrame|nil
local function SizingWindowOf(region)
  local cur = region
  while type(cur) == "table" do
    if cur._agioSizing == true then
      return cur --[[@as AgioThemeResizableFrame]]
    end
    local getParent = cur.GetParent
    cur = getParent and getParent(cur) or nil
  end
  return nil
end

--- True when `region` or one of its ancestors is being resized with its grip.
---@param region table|nil
---@return boolean
function Window.IsSizing(region)
  return SizingWindowOf(region) ~= nil
end

--- Runs `fn` once each time a grip resize of `frame` ends (mouse up, drag stop or hide).
---@param frame Frame|nil
---@param fn fun()
function Window.OnSizingEnd(frame, fn)
  if not frame or type(fn) ~= "function" then
    return
  end
  ---@cast frame AgioThemeResizableFrame
  local list = frame._agioSizingEndFns
  if type(list) ~= "table" then
    list = {}
    frame._agioSizingEndFns = list
  end
  list[#list + 1] = fn
end

-- Throttle for heavy OnSizeChanged work during a grip resize. While a window is
-- not being dragged, `full` runs immediately. While dragged, each (region, key)
-- runs at most once per RESIZE_INTERVAL; pending work runs on one shared C_Timer,
-- and OnSizingEnd always runs `full` once for the final size. No OnUpdate while idle.
local RESIZE_INTERVAL = 0.1
local resizeEntries = setmetatable({}, { __mode = "k" }) -- region -> { [key] = entry }
local resizeWinEntries = setmetatable({}, { __mode = "k" }) -- win -> { [entry] = true }
local resizeEndHooked = setmetatable({}, { __mode = "k" }) -- win -> true
local resizePending = {} -- entry -> true
local resizeTimerActive = false
local resizeTimerOwner = nil

local function NowTime()
  return (type(_G.GetTime) == "function" and _G.GetTime()) or 0
end

local function ScheduleResizeTimer(delay)
  local timer = _G.C_Timer
  if not timer or type(timer.After) ~= "function" then
    return
  end
  if resizeTimerActive and resizeTimerOwner == timer then
    return
  end
  resizeTimerActive = true
  resizeTimerOwner = timer
  timer.After(math.max(0.01, delay), function()
    if resizeTimerOwner ~= timer then
      return
    end
    resizeTimerActive = false
    resizeTimerOwner = nil
    local now = NowTime()
    local nextDelay = nil
    local toRun = {}
    for entry in pairs(resizePending) do
      if not entry.pending or not entry.win or not entry.win._agioSizing then
        entry.pending = false
        resizePending[entry] = nil
      elseif entry.region.IsVisible and not entry.region:IsVisible() then
        entry.pending = false
        resizePending[entry] = nil
      else
        local elapsed = now - (entry.last or 0)
        if elapsed >= RESIZE_INTERVAL then
          entry.pending = false
          entry.last = now
          resizePending[entry] = nil
          toRun[#toRun + 1] = entry
        else
          local wait = RESIZE_INTERVAL - elapsed
          if not nextDelay or wait < nextDelay then
            nextDelay = wait
          end
        end
      end
    end
    for i = 1, #toRun do
      local entry = toRun[i]
      Agio.SafeCall("theme", "window.resize." .. tostring(entry.key), entry.fn)
    end
    if nextDelay then
      ScheduleResizeTimer(nextDelay)
    end
  end)
end

local function FlushWindowResizes(win)
  local set = resizeWinEntries[win]
  if not set then
    return
  end
  resizeWinEntries[win] = nil
  local toRun = {}
  for entry in pairs(set) do
    entry.pending = false
    entry.last = nil
    resizePending[entry] = nil
    toRun[#toRun + 1] = entry
  end
  for i = 1, #toRun do
    local entry = toRun[i]
    Agio.SafeCall("theme", "window.resize_final." .. tostring(entry.key), entry.fn)
  end
end

--- Runs `full` immediately when no ancestor is being resized by its grip.
--- While being resized, throttles `full` per `(region, key)` to at most once every 0.1 s
--- using one shared C_Timer, skips hidden regions during the drag, and guarantees
--- one final call on OnSizingEnd.
---@param region table|nil
---@param key string
---@param full fun()
function Window.Resized(region, key, full)
  if type(full) ~= "function" then
    return
  end
  if not region then
    full()
    return
  end
  local sizingWin = SizingWindowOf(region)
  local byKey = resizeEntries[region]
  local entry = byKey and byKey[key] or nil
  if not sizingWin then
    if entry then
      entry.pending = false
      entry.last = nil
      resizePending[entry] = nil
    end
    full()
    return
  end

  if not resizeEndHooked[sizingWin] then
    resizeEndHooked[sizingWin] = true
    Window.OnSizingEnd(sizingWin, function()
      FlushWindowResizes(sizingWin)
    end)
  end

  if not byKey then
    byKey = {}
    resizeEntries[region] = byKey
  end
  if not entry then
    entry = { region = region, key = key, fn = full, last = nil, pending = false, win = sizingWin }
    byKey[key] = entry
  else
    entry.fn = full
    entry.win = sizingWin
  end

  local set = resizeWinEntries[sizingWin]
  if not set then
    set = {}
    resizeWinEntries[sizingWin] = set
  end
  set[entry] = true

  if region.IsVisible and not region:IsVisible() then
    entry.pending = false
    resizePending[entry] = nil
    return
  end

  local timer = _G.C_Timer
  if not timer or type(timer.After) ~= "function" then
    full()
    return
  end

  local now = NowTime()
  if not entry.last or (now - entry.last) >= RESIZE_INTERVAL then
    entry.last = now
    entry.pending = false
    resizePending[entry] = nil
    full()
  else
    entry.pending = true
    resizePending[entry] = true
    ScheduleResizeTimer(RESIZE_INTERVAL - (now - entry.last))
  end
end

--- Sets the resize bounds of a window and keeps them on the frame (Theme.Windows.Frames lists them).
---@param frame AgioThemeResizableFrame
---@param minW number
---@param minH number
---@param maxW number
---@param maxH number
local function SetResizeBoundsOf(frame, minW, minH, maxW, maxH)
  frame._agioResizeBounds = { minW, minH, maxW, maxH }
  if frame.SetResizeBounds then
    frame:SetResizeBounds(minW, minH, maxW, maxH)
  elseif frame.SetMinResize then
    frame:SetMinResize(minW, minH)
    if frame.SetMaxResize then
      frame:SetMaxResize(maxW, maxH)
    end
  end
end

-- Forward-declared so MakeResizable can switch Agio windows to FRONT on show/drag.
local EnsureFront

---@param frame Frame
---@param layoutKey string
---@param minW number
---@param minH number
---@param maxW number
---@param maxH number
function Window.MakeResizable(frame, layoutKey, minW, minH, maxW, maxH)
  if not frame or type(layoutKey) ~= "string" then
    return
  end
  ---@cast frame AgioThemeResizableFrame
  if frame._agioResizeKey == layoutKey and frame._agioResizeBounds then
    return
  end
  frame._agioResizeKey = layoutKey
  SetResizeBoundsOf(frame, minW, minH, maxW, maxH)
  -- Starts MEDIUM; Window.Create / OnShow / OnDragStart switch all open Agio windows between FRONT (HIGH) and BEHIND (MEDIUM).
  frame:SetFrameStrata("MEDIUM")
  if frame.SetToplevel then
    frame:SetToplevel(true)
  end
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetClampedToScreen(true)
  frame:HookScript("OnShow", function(self)
    EnsureFront(self, "show")
    if self.Raise then
      self:Raise()
    end
  end)
  frame:HookScript("OnDragStart", function(self)
    EnsureFront(self, "drag")
    if self.Raise then
      self:Raise()
    end
  end)

  local function Persist()
    -- A window that switched its layout (Window.UseLayout) saves its drags and resizes under the key that is active now.
    local point, _, relPoint, x, y = frame:GetPoint(1)
    Agio.Config.SaveLayout(frame._agioResizeKey or layoutKey, {
      w = math.floor(frame:GetWidth() + 0.5),
      h = math.floor(frame:GetHeight() + 0.5),
      point = point or "CENTER",
      relPoint = relPoint or "CENTER",
      x = math.floor((x or 0) + 0.5),
      y = math.floor((y or 0) + 0.5),
    })
  end

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
  grip:SetFrameLevel((frame:GetFrameLevel() or 0) + 20)
  grip:SetHitRectInsets(8, 0, 8, 0)

  local line1 = grip:CreateTexture(nil, "OVERLAY")
  line1:SetSize(10, 1)
  line1:SetPoint("BOTTOMRIGHT", -2, 3)
  local line2 = grip:CreateTexture(nil, "OVERLAY")
  line2:SetSize(6, 1)
  line2:SetPoint("BOTTOMRIGHT", -2, 6)
  local function Rest()
    local r, g, b, a = Theme.Get("muted")
    line1:SetColorTexture(r, g, b, (a or 1) * 0.6)
    line2:SetColorTexture(r, g, b, (a or 1) * 0.6)
  end
  Rest()
  grip:SetScript("OnEnter", function()
    local r, g, b = Theme.Get("acc")
    line1:SetColorTexture(r, g, b, 0.9)
    line2:SetColorTexture(r, g, b, 0.9)
  end)
  grip:SetScript("OnLeave", Rest)

  local function StartSizing()
    frame._agioSizing = true
  end
  local function EndSizing()
    if not frame._agioSizing then
      return
    end
    frame._agioSizing = false
    local list = frame._agioSizingEndFns
    if not list then
      return
    end
    for i = 1, #list do
      Agio.SafeCall("theme", "window.sizing_end", list[i])
    end
  end

  grip:SetScript("OnMouseDown", function(_, btn)
    if btn == "LeftButton" then
      frame:StartSizing("BOTTOMRIGHT")
      StartSizing()
    end
  end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    EndSizing()
    ;(frame._persistLayout or Persist)()
  end)

  local function PersistDrag()
    EndSizing()
    local persist = frame._persistLayout or Persist
    persist()
  end
  frame:HookScript("OnDragStop", PersistDrag)
  -- The shell drags the window from its title bar: its drag stop is the one that fires for a move, so save there too.
  local dragBar = frame.titlebar or frame.titleBar
  if dragBar and dragBar.HookScript then
    dragBar:HookScript("OnDragStop", PersistDrag)
  end
  -- A window hidden in the middle of a resize ends the drag (the client does not end it by itself).
  frame:HookScript("OnHide", function()
    if frame._agioSizing then
      frame:StopMovingOrSizing()
      EndSizing()
    end
  end)
  frame._persistLayout = Persist
  frame._grip = grip

  local saved = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout(layoutKey)
  if type(saved) == "table" and saved.w and saved.h then
    local w = math.max(minW, math.min(maxW, saved.w))
    local h = math.max(minH, math.min(maxH, saved.h))
    frame:SetSize(w, h)
    frame:ClearAllPoints()
    frame:SetPoint(saved.point or "CENTER", UIParent, saved.relPoint or "CENTER", saved.x or 0, saved.y or 0)
  end
end

--- Switches a resizable window to another layout key and size bounds: the Auction House's browse mode keeps its own size and
--- place under `windowLayout.ahView`. The key and the bounds of `sizeKey` (a Window.SIZES key, default layoutKey) become the
--- active ones; then the key's saved size and place are applied, clamped to the bounds, or the default size when no size is
--- saved. A key with no saved place keeps the window where it is; a window with no place at all is centred. Nothing is saved:
--- the switch only changes what is shown. Returns false, and changes nothing, when the window is not resizable, the key is
--- already the active one or the size key is unknown.
---@param frame Frame
---@param layoutKey string
---@param sizeKey string|nil
---@return boolean switched
function Window.UseLayout(frame, layoutKey, sizeKey)
  ---@cast frame AgioThemeResizableFrame
  local sizes = Window.SIZES[sizeKey or layoutKey]
  if not frame or type(layoutKey) ~= "string" or not sizes or not frame._agioResizeBounds then
    return false
  end
  if frame._agioResizeKey == layoutKey then
    return false
  end
  local minW, minH, maxW, maxH = sizes.min[1], sizes.min[2], sizes.max[1], sizes.max[2]
  frame._agioResizeKey = layoutKey
  SetResizeBoundsOf(frame, minW, minH, maxW, maxH)
  local saved = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout(layoutKey)
  if type(saved) == "table" and saved.w and saved.h then
    frame:SetSize(math.max(minW, math.min(maxW, saved.w)), math.max(minH, math.min(maxH, saved.h)))
    frame:ClearAllPoints()
    frame:SetPoint(saved.point or "CENTER", UIParent, saved.relPoint or "CENTER", saved.x or 0, saved.y or 0)
  else
    frame:SetSize(sizes.def[1], sizes.def[2])
    if not frame:GetPoint(1) then
      frame:ClearAllPoints()
      frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
  end
  Agio.Log("debug", "theme", "window.layout", "Window switched to another layout", {
    layout = layoutKey,
    size = sizeKey or layoutKey,
    saved = type(saved) == "table" and saved.w ~= nil,
  })
  return true
end

-- ----------------------------------------------------------------------------
-- Title bar and tab helpers (kept for the windows that use them directly)
-- ----------------------------------------------------------------------------

local TitleBar = {}
Theme.TitleBar = TitleBar

---@param key string
---@param default number
---@return number
function TitleBar.Value(key, default)
  if key == "title_size" then
    local size = Theme.Num("tfs")
    return (size > 0 and size or 14) - 1
  elseif key == "sub_size" then
    return 11
  elseif key == "title_inset" then
    return 12
  elseif key == "close_inset" then
    return 8
  end
  return default
end

---@return number
function TitleBar.Height()
  local h = Theme.Num("tbh")
  return h > 0 and h or 32
end

--- Where the content of a window starts: under its top edge and its title bar.
---@return number
function TitleBar.Bottom()
  return EDGE + TitleBar.Height()
end

---@return number
function TitleBar.ContentY()
  return 0
end

--- Places the title, the close and the logo of a window's bar.
---@param frame table
---@param bar table
---@param title table
---@param closeBtn table
---@param opts table|nil
function TitleBar.Place(frame, bar, title, closeBtn, opts)
  local o = type(opts) == "table" and opts or {}
  Theme.Parts.TitleBar(frame, bar, title, closeBtn, {
    closeInset = o.closeInset,
    titleInset = o.titleInset,
    logo = o.logo == nil and "minimap" or o.logo,
    logoSize = o.logoSize or 18,
  })
end

---@param closeBtn table
---@param defaultInset number|nil
---@param gap number|nil
---@return number
function TitleBar.LeftOfClose(closeBtn, defaultInset, gap)
  return Theme.Parts.LeftOfClose(closeBtn, defaultInset, gap)
end

local Tabs = {}
Theme.Tabs = Tabs

---@param frame table
---@param row table
---@param footer table
---@param height number
---@param pad table|nil
---@return number
function Tabs.Layout(frame, row, footer, height, pad)
  return Theme.Parts.TabsInside(frame, row, footer, height, pad)
end

---@param _frame table
---@param footer table
---@return table
function Tabs.Row(_frame, footer)
  return footer
end

-- ----------------------------------------------------------------------------
-- Window lifecycle: a window registers once by key. A theme change never closes a window.
-- ----------------------------------------------------------------------------

local windowsApi = {}
Theme.Windows = windowsApi
local windows = {}
-- Every window frame built by Theme.Window.Create (weak keys), so the QA size overlay can list them (sizes and bounds).
local windowFrames = setmetatable({}, { __mode = "k" })

--- Every theme window frame built so far: { frame, key, minW, minH, maxW, maxH }. Bounds are the live ones (a window
--- may change them, such as the Farm widget's content-driven height).
---@return table[]
function windowsApi.Frames()
  local out = {}
  for f in pairs(windowFrames) do
    local b = f._agioResizeBounds
    if b then
      out[#out + 1] = { frame = f, key = f._agioWindowKey or "", minW = b[1], minH = b[2], maxW = b[3], maxH = b[4] }
    end
  end
  return out
end

if Agio.Strings and Agio.Strings.Register then
  Agio.Strings.Register("theme", {
    combat_blocked = {
      es = "Las ventanas de Agio no se abren en combate.",
      en = "Agio windows do not open in combat.",
    },
  })
end

---@param key string
---@param def table { close = fun|nil, relayout = fun|nil, keep = boolean|nil, frame = table|nil, combat = boolean|nil }
---@return table record
function windowsApi.Register(key, def)
  def = def or {}
  local rec = {
    key = key,
    close = type(def.close) == "function" and def.close or nil,
    relayout = type(def.relayout) == "function" and def.relayout or nil,
    keep = def.keep == true,
    frame = def.frame,
    gen = Theme.Generation(),
  }
  windows[key] = rec
  local frame = rec.frame
  if frame and frame.HookScript and def.combat ~= true and not frame._twCombatHooked then
    frame._twCombatHooked = true
    frame:HookScript("OnShow", function(self)
      if not (_G.InCombatLockdown and _G.InCombatLockdown()) then
        return
      end
      Agio.Log("info", "theme", "window.combat_blocked", "Window not opened in combat", { window = key })
      local current = windows[key]
      if current and current.close then
        Agio.SafeCall("theme", "window.combat_close." .. key, current.close)
      end
      if self:IsShown() then
        self:Hide()
      end
      if Agio.Kit and Agio.Kit.Notify and Agio.Strings and Agio.Strings.T then
        Agio.Kit.Notify(Agio.Strings.T("theme", "combat_blocked"), "warn")
      end
    end)
  end
  if frame and rec.relayout and frame.HookScript and not frame._twWindowHooked then
    frame._twWindowHooked = true
    frame:HookScript("OnShow", function()
      windowsApi.Opened(key)
    end)
  end
  Agio.Log("debug", "theme", "window.registered", "Window registered", { window = key, relayout = rec.relayout ~= nil })
  return rec
end

---@param key string
---@return boolean
function windowsApi.Opened(key)
  local rec = windows[key]
  if not rec or not rec.relayout or rec.gen >= Theme.Generation() then
    return false
  end
  rec.gen = Theme.Generation()
  Agio.SafeCall("theme", "window.relayout." .. key, rec.relayout)
  return true
end

Theme.OnChange(function()
  local relaid = 0
  for key, rec in pairs(windows) do
    if rec.relayout and (not rec.frame or (rec.frame.IsShown and rec.frame:IsShown())) then
      rec.gen = Theme.Generation()
      Agio.SafeCall("theme", "window.relayout." .. key, rec.relayout)
      relaid = relaid + 1
    end
  end
  Agio.Log("debug", "theme", "windows.relayout", "Shown windows laid out for the theme change", { relaid = relaid })
end)

-- ----------------------------------------------------------------------------
-- Window motion (Agio.Motion): a window fades in when it opens (0.2 s), and its close button fades it out (0.14 s), then
-- it hides and def.onClose runs. Every other hide (Escape, code, combat) is immediate, as is a close with the animations off.
-- A fade ends at the window's rest alpha (the player's transparency), never at a forced 1.
-- ----------------------------------------------------------------------------

local OPEN_FADE, CLOSE_FADE, SECTION_FADE = 0.2, 0.14, 0.22

--- True when a window may animate now: the player's preference (or the session suppression) allows it and the client
--- is out of combat (a window the combat hook hides at once does not fade).
---@return boolean
local function MotionOn()
  local motion = Agio.Motion
  if not motion or type(motion.AnimationsEnabled) ~= "function" or not motion.AnimationsEnabled() then
    return false
  end
  return not (_G.InCombatLockdown and _G.InCombatLockdown())
end

--- Ends a closing fade without closing: the window is shown at its rest alpha and onClose does not run.
---@param f AgioThemeWindowFrame
local function CancelClose(f)
  if not f._agioClosing then
    return
  end
  f._agioClosing = nil
  f:SetAlpha(Agio.Motion.RestAlpha(f))
  Agio.Motion.CancelProgress(f)
end

--- The close button: fades the window out, then hides it and runs def.onClose once. A second click during the fade does
--- nothing; a hide during the fade hides at once and still runs onClose once (the progress run ends with its last call).
---@param f AgioThemeWindowFrame
---@param def table
local function RequestClose(f, def)
  if f._agioClosing then
    return
  end
  if not MotionOn() or not f:IsShown() then
    f:Hide()
    if type(def.onClose) == "function" then
      def.onClose(f)
    end
    return
  end
  f._agioClosing = true
  local rest = Agio.Motion.RestAlpha(f)
  Agio.Motion.Progress(f, CLOSE_FADE, function(p)
    if p < 1 then
      f:SetAlpha(rest * (1 - p))
      return
    end
    f._agioClosing = nil
    f:SetAlpha(rest)
    f:Hide()
    if type(def.onClose) == "function" then
      def.onClose(f)
    end
  end)
end

-- Pairs of windows that rise together: { leader, follower } (the Auction House and the buy list docked to it).
local together = {}
-- The followers of those pairs: a window that another one opened (its guided tour waits for a click inside it).
local followers = setmetatable({}, { __mode = "k" })

--- True when the window is docked to another one as its follower (Window.KeepTogether).
---@param frame Frame
---@return boolean
function Window.IsFollower(frame)
  return followers[frame] == true
end
local togetherWatcher = nil

-- The raise order of the windows: a counter stamped on each raise. A window is raised by its own code (Raise, a Show, a drag, a
-- toggle) or by a press on it: the client raises the pressed window and tells nobody, so the window that got the press is
-- stamped (Window.OnMouseDown). The docked pairs follow this order, not the frame levels: the client gives windows that never
-- rose the same level, and a window's children keep levels of their own, so comparing levels cannot tell which window is in front.
local raiseCount = 0
local raisedAt = setmetatable({}, { __mode = "k" })
-- The client's Raise of each window, kept before Window.Create replaces it with one that stamps the window.
local rawRaise = setmetatable({}, { __mode = "k" })
-- Per pair: the newest raise of its members when the pair was last checked. A check runs only for a new raise of the pair.
local checkedAt = {}
-- The newest press on a frame that is not a window of Agio (the game's or another addon's), in the same counter.
local outsideAt = 0

local function Stamp(frame)
  raiseCount = raiseCount + 1
  raisedAt[frame] = raiseCount
end

local function RaisedAt(frame)
  return raisedAt[frame] or 0
end

-- Raises a window with the client's Raise: no stamp and no check, so a check never starts another one.
local function RaiseOwn(frame)
  local raise = rawRaise[frame]
  if raise then
    raise(frame)
  elseif frame.Raise then
    frame:Raise()
  end
end

-- Keeps each docked pair together, and only when the pair got a new raise. The newest member is on top of the windows (the
-- client or our own raise put it there). When a window raised after the older member is over that member, the older member is
-- raised once, and stamped with that raise, so the next check finds nothing to do. A window raised after the pair is left on top.
local function Regroup()
  for i = 1, #together do
    local leader, follower = together[i][1], together[i][2]
    if leader:IsShown() and follower:IsShown() then
      local pairAt = math.max(RaisedAt(leader), RaisedAt(follower))
      if pairAt > (checkedAt[i] or 0) then
        checkedAt[i] = pairAt
        local othersAt = outsideAt
        for other in pairs(windowFrames) do
          if other ~= leader and other ~= follower and other:IsShown() and RaisedAt(other) > othersAt then
            othersAt = RaisedAt(other)
          end
        end
        if pairAt > othersAt then
          local older = leader
          if RaisedAt(leader) > RaisedAt(follower) then
            older = follower
          end
          if RaisedAt(older) < othersAt then
            RaiseOwn(older)
            Stamp(older)
            checkedAt[i] = math.max(checkedAt[i], RaisedAt(older))
            Agio.Log("debug", "theme", "window.regrouped", "A docked window rose with its partner", {
              window = older._agioWindowKey,
            })
          end
        end
      end
    end
  end
end
Window.Regroup = Regroup

-- The window a mouse press is on: the topmost frame under the cursor, walked up to a window of the shell. Nil when the press is
-- on something that is not a window of Agio (the world, another addon's frame, a menu that is not one of our windows).
local function MouseFocus()
  if type(_G.GetMouseFoci) == "function" then
    local foci = _G.GetMouseFoci()
    if type(foci) == "table" and foci[1] then
      return foci[1]
    end
  end
  if type(_G.GetMouseFocus) == "function" then
    return _G.GetMouseFocus()
  end
  return nil
end

local function WindowOfFrame(frame)
  local f, depth = frame, 0
  while f and depth < 64 do
    if windowFrames[f] then
      return f
    end
    f = f.GetParent and f:GetParent() or nil
    depth = depth + 1
  end
  return nil
end

-- Two shared layer states for all Agio windows together:
--   FRONT  (HIGH, frame level floor >= 500): over non-toplevel unit frames and other addons' HIGH bars (cast/power bars).
--   BEHIND (MEDIUM, frame level floor 1):    under the game's and other addons' MEDIUM/HIGH toplevel panels (bags, panels).
-- A switch happens only on a real change of state, with no per-frame work and no work while no Agio window is open.
local FRONT_STRATA, FRONT_LEVEL_FLOOR, FRONT_LEVEL_STEP = "HIGH", 500, 10
local BEHIND_STRATA, BEHIND_LEVEL_FLOOR, BEHIND_LEVEL_STEP = "MEDIUM", 1, 1
-- Grace window after AUCTION_HOUSE_SHOW / MAIL_SHOW / MERCHANT_SHOW so the client's automatic OpenAllBags does not push
-- the Agio window behind the bags it opens alongside it.
-- Event order in the game: AUCTION_HOUSE_SHOW / MAIL_SHOW / MERCHANT_SHOW fire together with Blizzard's OpenAllBags call
-- in the same frame (either immediately before or right after Agio's handler). Recording the timestamp here lets the
-- ShowUIPanel / bag-opener / foreign-bag OnShow hooks ignore that automatic open while keeping manual opens pushing BEHIND.
local AUTO_BAG_GRACE = 0.2
local BAG_OPENERS = { "OpenAllBags", "ToggleAllBags", "ToggleBackpack", "ToggleBag", "OpenBag" }
local FOREIGN_BAG_FRAMES = { "EUI_Bags" }
local layerState = "BEHIND"
local autoBagUntil = -1
local openEventsInstalled = false
local hookedFrames = setmetatable({}, { __mode = "k" })
local hookedGlobals = {}
-- Per window: weak map of descendants that carry their own strata (SetFrameStrata resets children in the client).
local childStrata = setmetatable({}, { __mode = "k" })

local function NowSec()
  return type(_G.GetTime) == "function" and _G.GetTime() or 0
end

local function IsAutoBagOpen(arg)
  if NowSec() <= autoBagUntil then
    return true
  end
  if arg ~= nil and (arg == _G.AuctionHouseFrame or arg == _G.MailFrame or arg == _G.MerchantFrame) then
    return true
  end
  return false
end

local function AnyWindowShown()
  for f in pairs(windowFrames) do
    if f.IsShown and f:IsShown() then
      return true
    end
  end
  return false
end

local function LevelOf(f)
  local level = type(f.GetFrameLevel) == "function" and f:GetFrameLevel() or nil
  return type(level) == "number" and level or 0
end

-- The frames inside a window, parents first, as a flat list of { frame, strata, level }: strata only for a frame that has one
-- of its own, level as the distance to the window's level.
local function CollectChildren(parent, winStrata, winLevel, own, out, depth)
  if depth > 32 or type(parent.GetChildren) ~= "function" then
    return
  end
  local children = { parent:GetChildren() }
  for i = 1, #children do
    local child = children[i]
    if type(child) == "table" and type(child.GetFrameLevel) == "function" then
      local s = type(child.GetFrameStrata) == "function" and child:GetFrameStrata() or nil
      if s and s ~= winStrata then
        own[child] = s
      end
      out[#out + 1] = { child, own[child], LevelOf(child) - winLevel }
      CollectChildren(child, winStrata, winLevel, own, out, depth + 1)
    end
  end
end

local function SortedWindows()
  local list = {}
  for f in pairs(windowFrames) do
    list[#list + 1] = f
  end
  table.sort(list, function(a, b)
    local ra, rb = RaisedAt(a), RaisedAt(b)
    if ra ~= rb then
      return ra < rb
    end
    local la = type(a.GetFrameLevel) == "function" and (a:GetFrameLevel() or 0) or 0
    local lb = type(b.GetFrameLevel) == "function" and (b:GetFrameLevel() or 0) or 0
    return la < lb
  end)
  return list
end

-- Puts a window in a strata at a level. The client restacks the strata and the levels of the children when the strata of
-- their parent changes, so each one is written again: its own strata, and the same distance to the window's level.
local function ApplyWindowLayer(f, strata, targetLevel)
  if type(f.SetFrameStrata) ~= "function" or type(f.SetFrameLevel) ~= "function" then
    return
  end
  local own = childStrata[f]
  if not own then
    own = setmetatable({}, { __mode = "k" })
    childStrata[f] = own
  end
  local level = LevelOf(f)
  local curStrata = type(f.GetFrameStrata) == "function" and f:GetFrameStrata() or strata
  local children = {}
  CollectChildren(f, curStrata, level, own, children, 0)
  if strata == FRONT_STRATA then
    targetLevel = math.max(level, targetLevel)
  end
  f:SetFrameStrata(strata)
  f:SetFrameLevel(targetLevel)
  for i = 1, #children do
    local entry = children[i]
    local child = entry[1]
    if entry[2] and type(child.SetFrameStrata) == "function" then
      child:SetFrameStrata(entry[2])
    end
    if type(child.SetFrameLevel) == "function" then
      child:SetFrameLevel(math.max(0, targetLevel + entry[3]))
    end
  end
end

local EnsureOpenHooks

local function SetLayerState(state, reason)
  if state == "FRONT" and EnsureOpenHooks then
    EnsureOpenHooks()
  end
  if layerState == state then
    return
  end
  layerState = state
  local strata = state == "FRONT" and FRONT_STRATA or BEHIND_STRATA
  local floor = state == "FRONT" and FRONT_LEVEL_FLOOR or BEHIND_LEVEL_FLOOR
  local step = state == "FRONT" and FRONT_LEVEL_STEP or BEHIND_LEVEL_STEP
  local list = SortedWindows()
  -- Only the shown windows take a level of their own; a hidden one waits on the floor (its next show raises it).
  local shown = 0
  for i = 1, #list do
    local f = list[i]
    ApplyWindowLayer(f, strata, floor + shown * step)
    if f.IsShown and f:IsShown() then
      shown = shown + 1
    end
  end
  Agio.Log("debug", "theme", "window.layer", "Window layer switched", {
    state = state,
    reason = reason or "",
  })
end

EnsureFront = function(f, reason)
  if layerState ~= "FRONT" then
    SetLayerState("FRONT", reason)
    return
  end
  if EnsureOpenHooks then
    EnsureOpenHooks()
  end
  if f and type(f.GetFrameStrata) == "function" and f:GetFrameStrata() ~= FRONT_STRATA then
    ApplyWindowLayer(f, FRONT_STRATA, FRONT_LEVEL_FLOOR)
  end
end

--- Current shared layer state for Agio windows ("FRONT" or "BEHIND").
---@return string
function Window.LayerState()
  return layerState
end

local function IsUnitFrame(f)
  return type(f.GetAttribute) == "function" and f:GetAttribute("unit") ~= nil
end

-- Walks up from a frame to a shown toplevel frame in strata MEDIUM or HIGH that is not Agio's, not UIParent, not
-- WorldFrame and not a unit frame (a frame with a "unit" attribute). Returns nil for unit frames, action bars and the world.
local function ForeignToplevelOf(frame)
  local uiParent = _G.UIParent
  local worldFrame = _G.WorldFrame
  local f, depth = frame, 0
  while f and depth < 64 do
    -- A forbidden frame of the client allows no other call.
    if type(f.IsForbidden) == "function" and f:IsForbidden() then
      return nil
    end
    if f == uiParent or f == worldFrame or windowFrames[f] or IsUnitFrame(f) then
      return nil
    end
    local isShown = type(f.IsShown) ~= "function" or f:IsShown()
    local isToplevel = type(f.IsToplevel) == "function" and f:IsToplevel()
    local strata = type(f.GetFrameStrata) == "function" and f:GetFrameStrata() or nil
    if isShown and isToplevel and (strata == "MEDIUM" or strata == "HIGH") then
      return f
    end
    f = type(f.GetParent) == "function" and f:GetParent() or nil
    depth = depth + 1
  end
  return nil
end

local function MarkOutside()
  raiseCount = raiseCount + 1
  outsideAt = raiseCount
end

local function OnForeignPanelOpened(frame, reason)
  if not AnyWindowShown() or IsAutoBagOpen(frame) then
    return
  end
  if ForeignToplevelOf(frame) then
    MarkOutside()
    SetLayerState("BEHIND", reason)
  end
end

local function AnyForeignBagShown()
  local combined = _G.ContainerFrameCombinedBags
  if combined and ForeignToplevelOf(combined) then
    return combined
  end
  local maxBags = tonumber(_G.NUM_CONTAINER_FRAMES) or 13
  for i = 1, maxBags do
    local bag = _G["ContainerFrame" .. i]
    if bag and ForeignToplevelOf(bag) then
      return bag
    end
  end
  for i = 1, #FOREIGN_BAG_FRAMES do
    local bag = _G[FOREIGN_BAG_FRAMES[i]]
    if bag and ForeignToplevelOf(bag) then
      return bag
    end
  end
  return nil
end

local function OnBagOpenerCalled(fnName, arg)
  if not AnyWindowShown() or IsAutoBagOpen(arg) then
    return
  end
  if AnyForeignBagShown() then
    MarkOutside()
    SetLayerState("BEHIND", fnName)
  end
end

EnsureOpenHooks = function()
  -- Check foreign addon bag frames (they may finish loading after the first window is built).
  for i = 1, #FOREIGN_BAG_FRAMES do
    local name = FOREIGN_BAG_FRAMES[i]
    local f = _G[name]
    if type(f) == "table" and type(f.HookScript) == "function" and not hookedFrames[f] then
      hookedFrames[f] = true
      f:HookScript("OnShow", function(self)
        OnForeignPanelOpened(self, "bag_show:" .. name)
      end)
    end
  end
  if not openEventsInstalled then
    openEventsInstalled = true
    -- Record the start of AH / Mail / Merchant openings so automatic bag opens do not push Agio behind.
    local function MarkAutoBag()
      autoBagUntil = NowSec() + AUTO_BAG_GRACE
    end
    if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
      Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", MarkAutoBag)
      Agio.Events.RegisterWoWEvent("MAIL_SHOW", MarkAutoBag)
      Agio.Events.RegisterWoWEvent("MERCHANT_SHOW", MarkAutoBag)
    end
  end
  if type(_G.hooksecurefunc) ~= "function" then
    return
  end
  if type(_G.ShowUIPanel) == "function" and hookedGlobals.ShowUIPanel ~= _G.ShowUIPanel then
    local target = _G.ShowUIPanel
    hookedGlobals.ShowUIPanel = target
    _G.hooksecurefunc("ShowUIPanel", function(frame)
      OnForeignPanelOpened(frame, "ShowUIPanel")
    end)
    -- Keep reference to the wrapped function if hooksecurefunc replaced it, so we do not double-hook.
    hookedGlobals.ShowUIPanel = _G.ShowUIPanel
  end
  for i = 1, #BAG_OPENERS do
    local fnName = BAG_OPENERS[i]
    local fn = _G[fnName]
    if type(fn) == "function" and hookedGlobals[fnName] ~= fn then
      _G.hooksecurefunc(fnName, function(arg)
        OnBagOpenerCalled(fnName, arg)
      end)
      hookedGlobals[fnName] = _G[fnName]
    end
  end
end

--- The mouse watcher's handler for a press (GLOBAL_MOUSE_DOWN). The press is read here, at the event: a press on an Agio
--- window switches all Agio windows to FRONT, stamps it one frame later (the client has raised it by then) and checks the
--- docked pairs. A press on a shown foreign toplevel frame (MEDIUM or HIGH) switches Agio to BEHIND. A press on the world,
--- a unit frame or any non-toplevel frame changes nothing.
function Window.OnMouseDown()
  if not AnyWindowShown() then
    return
  end
  local focus = MouseFocus()
  local window = WindowOfFrame(focus)
  if not window then
    if focus and ForeignToplevelOf(focus) then
      MarkOutside()
      SetLayerState("BEHIND", "foreign_press")
    end
    return
  end
  SetLayerState("FRONT", "press")
  _G.C_Timer.After(0, function()
    Agio.SafeCall("theme", "window.press", function()
      if window:IsShown() then
        Stamp(window)
        Regroup()
      end
    end)
  end)
end

-- The mouse watcher: one frame for every window, created on the first window built (a press on any window counts).
local function EnsurePressWatcher()
  if togetherWatcher then
    return
  end
  togetherWatcher = _G.CreateFrame("Frame")
  togetherWatcher:RegisterEvent("GLOBAL_MOUSE_DOWN")
  togetherWatcher:SetScript("OnEvent", function()
    Window.OnMouseDown()
  end)
end

-- The end of a drag of a pair member: the window dragged is the newest raise, and the pair is checked again.
local function DragEnded(self)
  Stamp(self)
  Regroup()
end

--- Keeps two windows together in the stacking order: when a press, a drag or an opening raises one, the other rises too.
--- The client raises the pressed window by itself and tells nobody, so the press is read by the mouse watcher (Window.OnMouseDown)
--- and the end of a drag of a pair member is checked (DragEnded). A release of anything else changes nothing.
---@param leader Frame
---@param follower Frame
function Window.KeepTogether(leader, follower)
  for i = 1, #together do
    if together[i][1] == leader and together[i][2] == follower then
      return
    end
  end
  together[#together + 1] = { leader, follower }
  followers[follower] = true
  leader:HookScript("OnShow", Regroup)
  follower:HookScript("OnShow", Regroup)
  -- A drag raises the window it moves: Shell raises it on OnDragStart, and that hook was added first, so it runs before this
  -- one. The pair is checked right after that raise (and again when the drag ends), or the other one stays below a window.
  leader:HookScript("OnDragStart", Regroup)
  leader:HookScript("OnDragStop", DragEnded)
  follower:HookScript("OnDragStart", Regroup)
  follower:HookScript("OnDragStop", DragEnded)
  EnsurePressWatcher()
end

---@class AgioHelpButton : Button
---@field _hover boolean
---@field Restyle fun(self: AgioHelpButton)
---@field SyncPulse fun(self: AgioHelpButton)
---@field SetPending fun(self: AgioHelpButton, pending: boolean)
---@field _pending boolean

local HELP_PULSE_MIN = 0.25
local HELP_PULSE_MAX = 1.0
local HELP_PULSE_DUR = 1.0

--- The "?" of a guided tour in the title bar: the native button's size and family (28 px, the icon-button look), the glyph
--- is the registry's help icon (design/icons/help.svg). Its click runs the tour again.
---@param parent Frame
---@param onClick fun()
---@return AgioHelpButton
local function CreateHelpButton(parent, onClick)
  local btn = _G.CreateFrame("Button", nil, parent) --[[@as AgioHelpButton]]
  btn:SetSize(28, 28)
  btn:SetFrameLevel((parent.GetFrameLevel and parent:GetFrameLevel() or 0) + 2)
  local glyph = btn:CreateTexture(nil, "ARTWORK")
  glyph:SetSize(16, 16)
  glyph:SetPoint("CENTER", btn, "CENTER", 0, 0)
  btn._hover = false
  btn._pending = false
  function btn:Restyle()
    Theme.Paint(self, "iconbutton", { hover = self._hover })
    Theme.Icon(glyph, "help", self._pending and "acc" or self._hover and "text" or "dim")
  end
  --- Single place that drives the "?" blink and accent glow. Re-checks visibility and animation state every time so a
  --- group stopped by hiding a parent frame restarts cleanly on show, section change or after a tour ends.
  function btn:SyncPulse()
    self:Restyle()
    if not self._pending then
      if Agio.Motion and Agio.Motion.SetPulse then
        Agio.Motion.SetPulse(self, false)
      end
      if Agio.Motion and Agio.Motion.Stop then
        Agio.Motion.Stop(self)
      end
      self:SetAlpha(1)
      return
    end
    local animOn = Agio.Motion and Agio.Motion.AnimationsEnabled and Agio.Motion.AnimationsEnabled()
    if not animOn then
      if Agio.Motion and Agio.Motion.SetPulse then
        Agio.Motion.SetPulse(self, false)
      end
      if Agio.Motion and Agio.Motion.Stop then
        Agio.Motion.Stop(self)
      end
      self:SetAlpha(1)
      return
    end
    if self.IsShown and not self:IsShown() then
      return
    end
    if Agio.Motion and Agio.Motion.Pulse then
      Agio.Motion.Pulse(self, HELP_PULSE_MIN, HELP_PULSE_MAX, HELP_PULSE_DUR)
    end
    if Agio.Motion and Agio.Motion.SetPulse then
      Agio.Motion.SetPulse(self, true)
    end
  end
  --- A tour the player has not finished: the "?" takes the accent and blinks clearly (steady with animations off).
  function btn:SetPending(pending)
    self._pending = pending == true
    self:SyncPulse()
  end
  -- A hidden frame stops its animation groups in the client: start the blink and glow again when shown.
  btn:SetScript("OnShow", function(self)
    self:SyncPulse()
  end)
  btn:SetScript("OnEnter", function(self)
    self._hover = true
    self:Restyle()
    Theme.Tooltip.Show(self, Agio.Strings.T("tour", "guide_tip"))
  end)
  btn:SetScript("OnLeave", function(self)
    self._hover = false
    self:Restyle()
    Theme.Tooltip.Hide()
  end)
  btn:SetScript("OnClick", Agio.Guard("tour", "help.click", onClick))
  btn:Restyle()
  return btn
end

---@param def table
---@return Frame
function Window.Create(def)
  def = def or {}
  local key = def.key or "fallback"
  local bounds = Window.SIZES[key] or Window.SIZES.fallback
  local minW = tonumber(def.minW or def.minWidth) or bounds.min[1]
  local minH = tonumber(def.minH or def.minHeight) or bounds.min[2]
  local maxW = tonumber(def.maxW or def.maxWidth) or bounds.max[1]
  local maxH = tonumber(def.maxH or def.maxHeight) or bounds.max[2]
  local defW = tonumber(def.width) or bounds.def[1]
  local defH = tonumber(def.height) or bounds.def[2]

  ---@class AgioThemeWindowFrame: Frame
  ---@field titleReserve number|nil the room a window keeps at the right of its title bar
  ---@field titlebar Frame
  ---@field titleBar Frame
  ---@field titleText FontString
  ---@field title FontString
  ---@field closeButton AgioThemeShellButton
  ---@field nativeButton AgioThemeNativeButton|nil
  ---@field titleExtra Frame|nil
  ---@field header Frame|nil
  ---@field headerTitle FontString|nil
  ---@field headerSub FontString|nil
  ---@field headerPicker Frame|nil a picker that opens the subtitle line; the subtitle follows it
  ---@field head Frame|nil
  ---@field content Frame
  ---@field aside Frame|nil
  ---@field asideBody Frame|nil
  ---@field footer Frame|nil
  ---@field statusText FontString|nil
  ---@field nav AgioThemeNavBar|nil
  ---@field _activeSection string|nil
  ---@field _agioClosing boolean|nil the close button's fade runs (RequestClose)
  ---@field RelayoutShell fun(self: AgioThemeWindowFrame)
  ---@field UpdateHelpButton fun(self: AgioThemeWindowFrame)
  ---@field SetHeader fun(self: AgioThemeWindowFrame, title: any, subtitle: any)
  ---@field SetStatus fun(self: AgioThemeWindowFrame, render: any)
  ---@field SetSection fun(self: AgioThemeWindowFrame, id: string)
  local f = _G.CreateFrame("Frame", def.name, _G.UIParent)
  -- MEDIUM, as the game's panels (see Window.MakeResizable): a press on a window raises it over the game's and other addons' panels.
  f:SetFrameStrata("MEDIUM")
  f:SetToplevel(true)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)

  f:SetSize(defW, defH)
  if def.point then
    f:SetPoint(def.point, _G.UIParent, def.relPoint or def.point, def.x or 0, def.y or 0)
  else
    f:SetPoint("CENTER")
  end
  -- CreateFrame returns a shown frame: hide it before attaching hooks so the caller's first Show() fires OnShow once.
  f:Hide()

  local fixed = (minW == maxW and minH == maxH)
  f._agioWindowKey = key
  f._agioResizeBounds = { minW, minH, maxW, maxH }
  windowFrames[f] = true
  EnsurePressWatcher()
  if not fixed then
    f:SetResizable(true)
    if f.SetResizeBounds then
      f:SetResizeBounds(minW, minH, maxW, maxH)
    elseif f.SetMinResize and f.SetMaxResize then
      f:SetMinResize(minW, minH)
      f:SetMaxResize(maxW, maxH)
    end
  end

  -- Every raise of the window (its own code, a Show, a drag, the mouse) is stamped, and the docked pairs are checked after it.
  rawRaise[f] = f.Raise
  function f:Raise(...)
    rawRaise[self](self, ...)
    Stamp(self)
    Regroup()
  end

  -- Opening: the window fades in on show. A Show() on a window that is already shown (during its close fade) cancels the close.
  local function FadeOpen(self)
    if MotionOn() then
      Agio.Motion.Reveal(self, OPEN_FADE)
    end
  end
  f:HookScript("OnShow", function(self)
    EnsureFront(self, "show")
    if self.Raise then
      self:Raise()
    end
    Theme.Text.OnContainerShown(self)
    FadeOpen(self)
  end)
  local rawShow = f.Show
  function f:Show(...)
    CancelClose(self)
    rawShow(self, ...)
    -- A window that opens is on top of the others.
    if self.Raise then
      self:Raise()
    end
  end

  -- Title bar
  local tbHeight = tonumber(def.titlebarHeight) or (Theme.Num("tbh") > 0 and Theme.Num("tbh") or 32)
  local tb = _G.CreateFrame("Frame", nil, f)
  tb:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  tb:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
  tb:SetHeight(tbHeight)
  tb:EnableMouse(true)
  tb:RegisterForDrag("LeftButton")
  tb:SetScript("OnDragStart", function()
    if f.StartMoving then
      f:StartMoving()
    end
  end)
  tb:SetScript("OnDragStop", function()
    if f.StopMovingOrSizing then
      f:StopMovingOrSizing()
    end
  end)
  Theme.Paint(tb, "titlebar")
  f.titlebar = tb
  f.titleBar = tb

  local titleFs = Theme.CreateText(tb, "title", "text")
  titleFs:SetPoint("CENTER", tb, "CENTER", 0, 0)
  local titleValue = LiveText(def.title)
  local function TitleText()
    local text = ResolveText(titleValue)
    return Theme.Enum("tt") == "upper" and Theme.Text.Upper(text) or text
  end
  Theme.Text.SetComposed(titleFs, TitleText)
  f.titleText = titleFs
  f.title = titleFs

  -- The "A" logo of the title bar, left of the title as in the prototype (.lg); the mask includes ring and letter.
  local LOGO_SIZE, LOGO_GAP = 18, 8
  if def.logo ~= false then
    local logo = _G.CreateFrame("Frame", nil, tb)
    logo:SetSize(LOGO_SIZE, LOGO_SIZE)
    Theme.Paint(logo, "logo")
    f.titleLogo = logo
  end

  -- Close button
  local closeBtn = Theme.Button.CreateClose(tb, function()
    RequestClose(f, def)
  end, { size = 28, small = false })
  closeBtn:SetPoint("RIGHT", tb, "RIGHT", -(EDGE + 8), 0)
  f.closeButton = closeBtn

  -- Optional native WoW window button
  local hasNative = def.native and type(def.native.onClick) == "function"
  if hasNative then
    local natBtn = Theme.Button.CreateNative(tb, def.native.onClick, def.native.tip)
    natBtn:SetPoint("RIGHT", tb, "RIGHT", -(EDGE + 38), 0)
    f.nativeButton = natBtn
  end

  --- Whether the native button is shown now (not its constant: the Auction House hides it in browse mode).
  ---@return boolean
  local function NativeShown()
    local native = f.nativeButton
    return native ~= nil and native:IsShown() == true
  end

  -- The "?" of the guided tour: left of the native button when it is shown, left of the close button when it is not. It is
  -- shown only while the window has a tour for its current section (UpdateHelp).
  local helpBtn = CreateHelpButton(tb, function()
    if Agio.Tour and Agio.Tour.Start then
      Agio.Tour.Start(f, "button")
    end
  end)
  helpBtn:SetPoint("RIGHT", tb, "RIGHT", -(EDGE + (NativeShown() and 68 or 38)), 0)
  helpBtn:Hide()
  f.helpButton = helpBtn
  local function TitleExtraBase()
    return NativeShown() and -72 or -42
  end
  local function UpdateHelp()
    local on = Agio.Tour ~= nil and Agio.Tour.HasTour ~= nil and Agio.Tour.HasTour(f)
    helpBtn:ClearAllPoints()
    helpBtn:SetPoint("RIGHT", tb, "RIGHT", -(EDGE + (NativeShown() and 68 or 38)), 0)
    helpBtn:SetShown(on == true)
    helpBtn:SetPending(on == true and Agio.Tour.IsPending ~= nil and Agio.Tour.IsPending(f))
    if f.titleExtra then
      -- The "?" takes 30 px more (28 px and a 2 px gap); the extra controls move left so they never overlap it.
      f.titleExtra:ClearAllPoints()
      f.titleExtra:SetPoint("RIGHT", tb, "RIGHT", TitleExtraBase() - (on and 30 or 0), 0)
    end
  end

  function f:UpdateHelpButton()
    UpdateHelp()
  end

  -- Extra title bar controls
  if def.titleExtra ~= nil then
    local extra = _G.CreateFrame("Frame", nil, tb)
    extra:SetPoint("RIGHT", tb, "RIGHT", TitleExtraBase(), 0)
    extra:SetHeight(28)
    f.titleExtra = extra
    if type(def.titleExtra) == "function" then
      def.titleExtra(extra, f)
    elseif type(def.titleExtra) == "string" then
      local fs = Theme.CreateText(extra, "small", "dim")
      fs:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
      fs:SetText(def.titleExtra)
    end
  end

  -- Navigation
  local sections = def.sections or {}
  f._agioSections = sections
  local hasNav = (def.nav ~= false) and (#sections >= 2)
  local activeSection = sections[1] and sections[1].id or nil
  f._activeSection = activeSection

  -- Header (section title, subtitle and right-side controls)
  local headerActive = def.header ~= false and (def.title ~= nil or def.headerTitle ~= nil or def.subtitle ~= nil or def.head ~= nil or #sections > 0)
  local header, headerTitle, headerSub, head
  if headerActive then
    header = _G.CreateFrame("Frame", nil, f)
    header:EnableMouse(false)
    f.header = header
    local pad = Theme.Num("pad")
    local topPad = math.max(0, pad - 4)
    local _, titlePx = Theme.FontFor("h2")
    headerTitle = Theme.CreateText(header, "h2", "text")
    headerTitle:SetPoint("TOPLEFT", header, "TOPLEFT", pad, -(topPad + TitleRise(titlePx)))
    headerTitle:SetJustifyH("LEFT")
    headerTitle:SetWidth(300)
    f.headerTitle = headerTitle
    headerSub = Theme.CreateText(header, "body", "dim")
    headerSub:SetPoint("TOPLEFT", headerTitle, "BOTTOMLEFT", 0, -2)
    headerSub:SetJustifyH("LEFT")
    headerSub:SetWidth(300)
    f.headerSub = headerSub
    head = _G.CreateFrame("Frame", nil, header)
    head:SetPoint("TOPRIGHT", header, "TOPRIGHT", -pad, -topPad)
    head:SetSize(28, 28)
    f.head = head
  end

  -- Content container
  local content = _G.CreateFrame("Frame", nil, f)
  f.content = content

  if hasNav and Theme.Nav then
    f.nav = Theme.Nav.Create(f, sections, def.navMode or Theme.Navigation(), activeSection, function(secId)
      if f.SetSection then
        f:SetSection(secId)
      end
    end)
  end

  -- Optional aside (side panel).
  local asideW = 0
  if def.aside then
    asideW = tonumber(def.asideWidth) or ASIDE_W
    local aside = _G.CreateFrame("Frame", nil, f)
    Theme.Paint(aside, "aside")
    f.aside = aside
    local body = _G.CreateFrame("Frame", nil, aside)
    body:SetPoint("TOPLEFT", aside, "TOPLEFT", ASIDE_PAD + 1, -ASIDE_PAD) -- 1 px of the left rule
    body:SetPoint("BOTTOMRIGHT", aside, "BOTTOMRIGHT", -ASIDE_PAD, ASIDE_PAD)
    f.asideBody = body
    if type(def.aside) == "function" then
      def.aside(body, f)
    end
  end

  -- Optional footer bar and status text.
  local footerActive = def.status ~= nil or def.footer ~= nil
  local footer, statusText
  if footerActive then
    footer = _G.CreateFrame("Frame", nil, f)
    footer:SetHeight(FOOTER_H)
    footer:EnableMouse(false)
    f.footer = footer
    f.footerBar = footer
    statusText = Theme.CreateText(footer, "small", "muted")
    statusText:SetPoint("RIGHT", footer, "RIGHT", -10, 0)
    statusText:SetJustifyH("RIGHT")
    f.statusText = statusText
    if type(def.footer) == "function" then
      def.footer(footer, f)
    end
  end

  function f:SetStatus(render)
    if not statusText then
      return
    end
    f._statusRender = render
    if type(render) == "function" then
      Theme.Text.SetComposed(statusText, render)
    else
      statusText:SetText(tostring(render or ""))
    end
  end

  function f:SetHeader(title, subtitle)
    f._headerTitle = title
    f._headerSubtitle = subtitle
    if not headerTitle then
      return
    end
    local function Apply(fs, role, token, value, fallback)
      if value == nil or value == "" or (type(value) == "function" and ResolveText(value) == "") then
        if fallback ~= nil then
          value = fallback
        else
          fs:SetText("")
          fs:Hide()
          return
        end
      end
      fs:Show()
      Theme.Text.Apply(fs, role, token)
      -- The skins with capital titles (text-transform) write the heading in capitals too.
      local upper = role == "h2" and Theme.Enum("tt") == "upper"
      if type(value) == "function" then
        Theme.Text.SetComposed(fs, function()
          local text = tostring(value() or "")
          return upper and Theme.Text.Upper(text) or text
        end)
      else
        fs:SetText(upper and Theme.Text.Upper(value) or tostring(value))
      end
    end
    Apply(headerTitle, "h2", "text", title, def.title)
    local sub = subtitle
    if sub == nil then
      sub = f._headerSubtitle
    end
    if sub == nil then
      sub = def.subtitle
    end
    Apply(headerSub, "body", "dim", sub, nil)
    f.RelayoutShell(f)
  end

  function f:SetSection(id)
    local sec = FindSection(sections, id)
    local previous = f._activeSection
    f._activeSection = id
    if f.nav then
      f.nav:SetActive(id)
    end
    if headerTitle then
      f:SetHeader(GetSectionTitle(sec, def), GetSectionSubtitle(sec, def))
    else
      f:RelayoutShell()
    end
    if def.onSection then
      def.onSection(id)
    end
    Theme.Text.OnContainerShown(f)
    -- The player changed section in an open window: its content fades in (alpha only). The first draw of an opening window
    -- is covered by the window's own fade, and the same section again is no change.
    if previous ~= nil and previous ~= id and f:IsShown() and MotionOn() then
      Agio.Motion.Reveal(content, SECTION_FADE)
    end
  end

  -- The client draws the title lower than the prototype: it is raised by the skin's titleLift token.
  local function TitleY()
    return Theme.Num("titleLift")
  end

  -- The title centres in the room between its left padding and the buttons at the right, plus what a window reserves there
  -- (`titleReserve`: the search box of the configuration).
  local function TitleShift()
    local right = hasNative and TITLE_NATIVE_PAD or TITLE_CLOSE_PAD
    return -math.floor((right - TITLE_PAD + (tonumber(f.titleReserve) or 0)) / 2)
  end

  function f:RelayoutShell()
    UpdateHelp()
    local tbh = tonumber(def.titlebarHeight) or Theme.Num("tbh")
    local barH = tbh > 0 and tbh or 32
    -- The bar starts inside the window's 1 px edge, as in the prototype (.win border).
    local topOff = EDGE + barH
    tb:ClearAllPoints()
    tb:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -EDGE)
    tb:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -EDGE)
    tb:SetHeight(barH)
    Theme.Text.Apply(titleFs, "title", "text")
    Theme.Text.SetComposed(titleFs, TitleText)
    local m = def.navMode or Theme.Navigation()
    local leftInset, bottomInset = 0, 0
    local tabsNav = false
    if f.nav then
      f.nav:SetMode(m)
      if m == "tabs" then
        leftInset, bottomInset, tabsNav = EDGE, FOOTER_H + EDGE, true
      elseif m == "side" then
        leftInset = EDGE + 196
      elseif m == "rail" then
        leftInset = EDGE + 72
      end
    end
    if not f.nav then
      leftInset = EDGE
    end
    if footerActive and not tabsNav then
      bottomInset = FOOTER_H + EDGE
    elseif not tabsNav then
      bottomInset = EDGE
    end
    local active = FindSection(sections, f._activeSection)
    local sideW = (f.aside and not (active and active.aside == false)) and asideW or 0
    if f.aside then
      f.aside:SetShown(sideW > 0)
    end
    local headerH = 0
    if header then
      local hasSub = headerSub and headerSub:IsShown() and (headerSub:GetText() or "") ~= ""
      local headPad = Theme.Num("pad")
      Heading.Place(header, headerTitle, headerSub, headPad)
      if f.headerPicker then
        -- The heading has just put the subtitle at the start of its line, which is the picker's place.
        headerSub:ClearAllPoints()
        headerSub:SetPoint("LEFT", f.headerPicker, "RIGHT", 0, 0)
      end
      local metrics = Heading.Metrics()
      headerH = hasSub and metrics.height or metrics.bare
      if head then
        -- The controls sit on the bottom line of the heading (align-items: flex-end).
        head:ClearAllPoints()
        head:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", -headPad, HEADER_BOTTOM)
      end
      local headerRight = -(sideW + EDGE)
      header:ClearAllPoints()
      header:SetPoint("TOPLEFT", f, "TOPLEFT", leftInset, -topOff)
      header:SetPoint("TOPRIGHT", f, "TOPRIGHT", headerRight, -topOff)
      header:SetHeight(headerH)
      header:Show()
    end
    local pad = Theme.Num("pad")
    local contentPad = def.contentPad == false and 0 or pad
    if f.titleLogo then
      local left = Theme.Enum("tla") == "left"
      f.titleLogo:ClearAllPoints()
      titleFs:ClearAllPoints()
      if left then
        f.titleLogo:SetPoint("LEFT", tb, "LEFT", EDGE + TITLE_PAD, 0)
        titleFs:SetJustifyH("LEFT")
        titleFs:SetPoint("LEFT", f.titleLogo, "RIGHT", LOGO_GAP, TitleY())
      else
        -- The logo and the title centre as one group (the logo takes the room left of the title).
        titleFs:SetJustifyH("CENTER")
        titleFs:SetPoint("CENTER", tb, "CENTER", (LOGO_SIZE + LOGO_GAP) / 2 + TitleShift(), TitleY())
        f.titleLogo:SetPoint("RIGHT", titleFs, "LEFT", -LOGO_GAP, -TitleY())
      end
    elseif Theme.Enum("tla") == "left" then
      titleFs:ClearAllPoints()
      titleFs:SetJustifyH("LEFT")
      titleFs:SetPoint("LEFT", tb, "LEFT", EDGE + TITLE_PAD, TitleY())
    else
      titleFs:ClearAllPoints()
      titleFs:SetJustifyH("CENTER")
      titleFs:SetPoint("CENTER", tb, "CENTER", TitleShift(), TitleY())
    end
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", f, "TOPLEFT", leftInset + contentPad, -(topOff + headerH))
    content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(sideW + EDGE + contentPad), bottomInset + contentPad)
    if f.aside then
      f.aside:ClearAllPoints()
      f.aside:SetPoint("TOPRIGHT", f, "TOPRIGHT", -EDGE, -topOff)
      f.aside:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -EDGE, bottomInset)
      f.aside:SetWidth(asideW)
    end
    if f.footer then
      f.footer:ClearAllPoints()
      f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
      f.footer:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
      f.footer:SetHeight(FOOTER_H)
      if not tabsNav then
        Theme.Paint(f.footer, "footer")
      else
        Theme.Paint(f.footer, "footer_tabs")
      end
    end
    if def.relayout then
      def.relayout(f)
    end
  end

  if headerTitle then
    f:SetHeader(GetSectionTitle(sections[1], def), GetSectionSubtitle(sections[1], def))
  end
  if footerActive then
    f:SetStatus(def.status)
  end

  f:RelayoutShell()
  Theme.Paint(f, "window")

  Theme.OnChange(function()
    if f:IsShown() then
      f:RelayoutShell()
    end
  end)

  if def.escape ~= false and def.name and _G.UISpecialFrames then
    Window.AddEscName(def.name)
  end
  if not fixed then
    Window.MakeResizable(f, def.layoutKey or key, minW, minH, maxW, maxH)
  end

  -- The guided tour hooks the window's show, hide, size, relayout and section (UI/Tour.lua).
  if Agio.Tour and Agio.Tour.Attach then
    Agio.Tour.Attach(f, key)
  end

  return f
end
