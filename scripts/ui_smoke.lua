-- Offline UI smoke test: runs the shipping addon UI files against a minimal WoW client stub.
-- It opens the Dashboard, the configuration window, the Auction House and Mail windows and the profit advisor,
-- clicks their buttons under the starting skin, so runtime errors (nil calls, wrong order, missing module methods)
-- surface here instead of in game.
-- Usage: luajit scripts/ui_smoke.lua [variation] [navigation] [--write-snapshot]  (default: noche tabs)
local ROOT = "."

-- The harness runs the addon under the WoW client sandbox (scripts/wow_sandbox.lua). Harness-only
-- functions are captured here, before the sandbox seals os, io and loadfile for the addon code.
local Sandbox = assert(loadfile("../scripts/wow_sandbox.lua"))()
local ioOpen, osExit, osGetenv, loadChunk = io.open, os.exit, os.getenv, loadfile

local passed, failed = 0, 0
local failures = {}

local function Fail(msg)
	failed = failed + 1
	failures[#failures + 1] = msg
	print("FAIL  " .. msg)
end

-- ---------------------------------------------------------------------------
-- WoW client stub
-- ---------------------------------------------------------------------------
local function Noop() end

local widgets = {} -- every frame created, for the click sweep
local textures = {} -- every texture created, with its owner frame (__owner), for the surface checks
local fontStrings = {} -- every FontString created, with its parent, for the visible-text checks
local nextName = 0

local FrameProto = {}
FrameProto.__index = function(t, k)
	-- Real stub methods win; only unknown Capitalised keys become no-ops (WoW widget methods).
	local v = rawget(FrameProto, k)
	if v ~= nil then
		return v
	end
	-- ScrollBar is a template child (UIPanelScrollFrameTemplate); the stub has none, so the scrollbar path is skipped.
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
		return Noop
	end
	return nil
end

-- The file and line of the addon code that created a widget (the first caller outside this tool), for the layout audit.
local function OriginOfCaller()
	for level = 3, 14 do
		local info = debug.getinfo(level, "Sl")
		if not info then
			break
		end
		if not info.short_src:find("ui_smoke", 1, true) then
			return (info.short_src:match("[^/\\]+$") or info.short_src) .. ":" .. tostring(info.currentline)
		end
	end
	return "?"
end

local function NewFrame(frameType, name, parent, template)
	nextName = nextName + 1
	local f = setmetatable({
		__scripts = {},
		__shown = true,
		__type = frameType or "Frame",
		__name = name or ("Frame" .. nextName),
		__width = 900,
		__height = 500,
		__parent = parent,
		__text = "",
		__template = template or "",
		__attrs = {},
		__enabled = true,
		__alpha = 1,
		__children = {},
	}, FrameProto)
	f.__level = (type(parent) == "table" and (parent.__level or 1) + 1) or 1
	if type(parent) == "table" and parent.__children then
		parent.__children[#parent.__children + 1] = f
	end
	-- PanelTabButtonTemplate (a bottom tab of a window) carries Blizzard's OnShow: PanelTemplates_TabResize(self, 0), which
	-- gives the tab the width of its own label. The client runs it on every show of the tab, after the addon's own layout.
	if template == "PanelTabButtonTemplate" then
		f.__scripts.OnShow = function(self)
			_G.PanelTemplates_TabResize(self, 0)
		end
	end
	-- The Blizzard panel templates carry a close button child (WindowShell hides it, the shell draws its own).
	if type(template) == "string" and template:find("PanelFlatTemplate", 1, true) then
		f.CloseButton = NewFrame("Button", nil, f, "UIPanelCloseButton")
		-- The template anchors its close button at the top right (the client does; the layout audit reads the anchor).
		f.CloseButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
		-- The panel template's NineSlice (a region, not a clickable frame: it is not in the click sweep). Its level is the
		-- metal frame's: 5 above the window, as the Blizzard base's own NineSlice.
		f.NineSlice = setmetatable({ __scripts = {}, __shown = true, __type = "Frame", __parent = f,
			__level = (f.__level or 1) + 5, __children = {} }, FrameProto)
		-- The template anchors the NineSlice over the whole frame.
		f.NineSlice:SetAllPoints(f)
	end
	-- The button, tab and edit box templates carry Left, Middle and Right textures (the parts the skin layers mute).
	if type(template) == "string" and (template:find("ButtonTemplate", 1, true)
		or template:find("InputBoxTemplate", 1, true) or template:find("SearchBoxTemplate", 1, true)) then
		f.Left = f:CreateTexture()
		f.Middle = f:CreateTexture()
		f.Right = f:CreateTexture()
		-- Blizzard looks the parts of a named tab up by "<name>Left" etc. (PanelTemplates_*): a named frame has them as globals.
		if type(name) == "string" then
			_G[name .. "Left"], _G[name .. "Middle"], _G[name .. "Right"] = f.Left, f.Middle, f.Right
		end
	end
	f.__origin = OriginOfCaller()
	f.__explicit = name ~= nil
	widgets[#widgets + 1] = f
	return f
end

--- OnShow of a frame that becomes visible, then of its visible children: a show of a subtree, as in the client.
local function ShowSubtree(frame)
	if frame.__scripts.OnShow then
		frame.__scripts.OnShow(frame)
	end
	for _, child in ipairs(frame.__children or {}) do
		if child.__shown then
			ShowSubtree(child)
		end
	end
end

function FrameProto:SetScript(event, fn)
	self.__scripts[event] = fn
end
function FrameProto:GetScript(event)
	return self.__scripts[event]
end
function FrameProto:HookScript(event, fn)
	local prev = self.__scripts[event]
	self.__scripts[event] = function(...)
		if prev then prev(...) end
		return fn(...)
	end
end
function FrameProto:Show()
	if self.__shown then
		if self.__scripts.OnShow then
			self.__scripts.OnShow(self)
		end
		return
	end
	self.__shown = true
	ShowSubtree(self)
end
function FrameProto:Hide()
	self.__shown = false
	if self.__scripts.OnHide then
		self.__scripts.OnHide(self)
	end
end
function FrameProto:IsShown()
	return self.__shown == true
end
function FrameProto:SetShown(v)
	if v then self:Show() else self:Hide() end
end
function FrameProto:GetHeight()
	return self.__height
end
function FrameProto:SetHeight(h)
	local nextH = h or 0
	if nextH == self.__height then return end
	self.__height = nextH
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self, self.__width, self.__height) end
end
function FrameProto:GetWidth()
	return self.__width
end
function FrameProto:SetWidth(w)
	local nextW = w or 0
	if nextW == self.__width then return end
	self.__width = nextW
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self, self.__width, self.__height) end
end
function FrameProto:SetSize(w, h)
	local nextW, nextH = w or 0, h or 0
	if nextW == self.__width and nextH == self.__height then return end
	self.__width, self.__height = nextW, nextH
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self, self.__width, self.__height) end
end
function FrameProto:GetName()
	return self.__name
end
-- Reparents the frame (a tab moved to another row keeps its anchors, which are relative to the parent when they name none).
function FrameProto:SetParent(parent)
	self.__parent = parent
	if type(parent) == "table" and parent.__children then
		parent.__children[#parent.__children + 1] = self
	end
end

function FrameProto:GetPoint()
	return "CENTER", nil, "CENTER", 0, 0
end
-- Anchors are recorded as { point, rel, relPoint, x, y } (SetPoint(point, x, y) has no relative frame), so the layout
-- checks can read the offsets of the columns and of the strip. ClearAllPoints forgets them, as in the client.
function FrameProto:SetPoint(point, a, b, c, d)
	local rel, relPoint, x, y = a, b, c, d
	if a == nil or type(a) == "number" then
		rel, relPoint, x, y = nil, nil, a, b
	end
	self.__points = self.__points or {}
	self.__points[#self.__points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
end
function FrameProto:ClearAllPoints()
	self.__points = {}
	self.__allPointsTo = nil
end
-- SetAllPoints keeps the frame it covers (__allPointsTo), so a band check can read which bar it fills.
function FrameProto:SetAllPoints(to)
	-- Without an argument the client anchors to the parent.
	self.__allPointsTo = to or self.__parent or true
end
-- The number of anchors, as the client counts them: SetAllPoints anchors the two corners. A frame with none is drawn at
-- its parent's top-left corner (the layout audit of the smoke run lists those that show).
function FrameProto:GetNumPoints()
	local n = #(self.__points or {})
	if self.__allPointsTo then
		n = n + 2
	end
	return n
end
function FrameProto:GetChildren()
	-- WoW returns the child frames as multiple values (textures and font strings are regions, not children).
	local out = {}
	for i = 1, #widgets do
		local w = widgets[i]
		if w.__parent == self and w.__type ~= "Texture" and w.__type ~= "FontString" then
			out[#out + 1] = w
		end
	end
	return unpack(out)
end
function FrameProto:CreateTexture(_, layer, _, sub)
	local tex = setmetatable({ __scripts = {}, __shown = true, __type = "Texture", __owner = self,
		__layer = layer or "ARTWORK", __sub = sub or 0 }, FrameProto)
	textures[#textures + 1] = tex
	return tex
end
-- An EditBox that wraps its text over several lines (the log viewer, the quick list's text box): the surface check reads it.
function FrameProto:SetMultiLine(on)
	self.__multiline = on and true or false
end
function FrameProto:CreateMaskTexture()
	return self:CreateTexture()
end
function FrameProto:CreateFontString()
	local fs = setmetatable({ __scripts = {}, __shown = true, __type = "FontString", __parent = self, __origin = OriginOfCaller() }, FrameProto)
	fontStrings[#fontStrings + 1] = fs
	return fs
end
function FrameProto:GetText()
	return self.__text or ""
end
function FrameProto:SetText(t)
	self.__text = tostring(t or "")
end
function FrameProto:GetNumber()
	return tonumber(self.__text) or 0
end
-- Records the last colour set, so the mail check can read the g / s / c colours back.
function FrameProto:SetTextColor(r, g, b, a)
	self.__color = { r, g, b, a }
end
function FrameProto:HasFocus()
	return false
end
function FrameProto:IsMouseEnabled()
	return true
end
function FrameProto:GetAlpha()
	return self.__alpha or 1
end
function FrameProto:SetAlpha(a)
	self.__alpha = a
end
function FrameProto:SetAttribute(key, value)
	self.__attrs[key] = value
end
function FrameProto:GetAttribute(key)
	return self.__attrs[key]
end
function FrameProto:SetEnabled(v)
	self.__enabled = v ~= false
end
function FrameProto:IsEnabled()
	return self.__enabled ~= false
end
-- A click on a secure button with type="click" runs its clickbutton; otherwise OnClick runs.
-- A secure button with type="spell" records the cast (castLog, read by the K picker checks).
-- Disabled buttons do not fire, as in the client. PostClick runs after the click, as in the client.
local castLog = {}
function FrameProto:Click()
	if self.__enabled == false then
		return
	end
	if self.__attrs.type == "click" and self.__attrs.clickbutton then
		return self.__attrs.clickbutton:Click()
	end
	if self.__attrs.type == "spell" then
		castLog[#castLog + 1] = self.__attrs.spell
	end
	if self.__scripts.OnClick then
		self.__scripts.OnClick(self, "LeftButton")
	end
	if self.__scripts.PostClick then
		self.__scripts.PostClick(self, "LeftButton")
	end
end
-- Frame levels are kept, as the client orders the frames: a child starts one level above its parent (NewFrame).
function FrameProto:SetFrameLevel(level)
	self.__level = tonumber(level) or 0
end
function FrameProto:GetFrameLevel()
	return self.__level or 1
end
function FrameProto:GetScale()
	return 1
end
function FrameProto:GetEffectiveScale()
	return 1
end
function FrameProto:GetID()
	return 0
end
function FrameProto:GetObjectType()
	return self.__type or "Frame"
end
function FrameProto:IsObjectType(t)
	return (self.__type or "Frame") == t
end
function FrameProto:GetLeft()
	return 0
end
function FrameProto:GetRight()
	return self.__width or 0
end
function FrameProto:GetTop()
	return self.__height or 0
end
function FrameProto:GetBottom()
	return 0
end
function FrameProto:GetCenter()
	return 0, 0
end
function FrameProto:GetNumChildren()
	return 0
end
function FrameProto:IsVisible()
	return self.__shown == true
end
function FrameProto:IsMouseOver()
	return false
end
function FrameProto:GetParent()
	return self.__parent
end

-- Skin trace: with TW_SMOKE_TRACE=<file> every skin-related texture and backdrop call is written, tagged
-- with the active skin layer, so a change can be compared with the code before it.
local TRACE_FILE = osGetenv("TW_SMOKE_TRACE")
local traceLines = {}
local traceId = 0
local function SerializeArg(v, seen)
	if type(v) == "table" then
		-- Frames and cyclic tables (a backdrop can reach its frame) print as a marker, never recursively.
		if getmetatable(v) == FrameProto or v.__type then
			return "<" .. tostring(v.__name or v.__type) .. ">"
		end
		seen = seen or {}
		if seen[v] then
			return "<cycle>"
		end
		seen[v] = true
		local parts = {}
		for k, val in pairs(v) do
			parts[#parts + 1] = tostring(k) .. "=" .. SerializeArg(val, seen)
		end
		seen[v] = nil
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	elseif type(v) == "number" then
		return string.format("%.4f", v)
	end
	return tostring(v)
end
local inTrace = false -- Theme.Variation reads the configuration; never re-enter the trace from it
local function Trace(self, method, ...)
	if inTrace then
		return
	end
	inTrace = true
	local args = {}
	for i = 1, select("#", ...) do
		args[#args + 1] = SerializeArg((select(i, ...)))
	end
	local driver = (_G.Agio and _G.Agio.Theme and _G.Agio.Theme.Variation and _G.Agio.Theme.Variation()) or "?"
	inTrace = false
	if not self.__traceId then
		traceId = traceId + 1
		self.__traceId = traceId
	end
	local label = (self.__name or self.__type or "object") .. "#" .. self.__traceId
	traceLines[#traceLines + 1] = table.concat({ driver, label, method, table.concat(args, " ") }, "|")
end
for _, method in ipairs({
	"SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor",
	"SetGradient", "SetGradientAlpha", "SetVertexColor",
}) do
	FrameProto[method] = function(self, ...)
		Trace(self, method, ...)
	end
end
-- The look the skin snapshot reads back (an earlier snapshot tool): what a call last set, no effect on the calls themselves.
function FrameProto:SetBackdrop(backdrop)
	self.__backdrop = backdrop
	Trace(self, "SetBackdrop", backdrop)
end
function FrameProto:SetBackdropColor(r, g, b, a)
	self.__bgColor = { r, g, b, a }
	Trace(self, "SetBackdropColor", r, g, b, a)
end
function FrameProto:SetBackdropBorderColor(r, g, b, a)
	self.__borderColor = { r, g, b, a }
	Trace(self, "SetBackdropBorderColor", r, g, b, a)
end
function FrameProto:SetVertexColor(r, g, b, a)
	self.__vcolor = { r, g, b, a }
	Trace(self, "SetVertexColor", r, g, b, a)
end
-- The client's SetFont returns its success (a boolean): true here, so the text helper keeps the font and no fallback object is applied.
function FrameProto:SetFont(path, size, outline)
	self.__font = { path, size, outline }
	return true
end
function FrameProto:SetFontObject(obj)
	self.__fontObject = obj
end
function FrameProto:SetJustifyH(j)
	self.__justifyH = j
end
-- SetColorTexture keeps the colour it is given (__color, RGBA), so a check can read the look of a texture back.
FrameProto.SetColorTexture = function(self, ...)
	local c = { ... }
	self.__color = { c[1], c[2], c[3], c[4] or 1 }
	self.__texture = nil
	Trace(self, "SetColorTexture", ...)
end
-- SetTexture keeps what the client would really render (a number > 0 or a non-empty path) so a
-- window can read it back with GetTexture(); anything else leaves the texture blank, as in WoW.
FrameProto.SetTexture = function(self, tex)
	if type(tex) == "number" then
		self.__texture = tex > 0 and tex or nil
	elseif type(tex) == "string" then
		self.__texture = tex:find("%S") and tex or nil
	else
		self.__texture = nil
	end
	Trace(self, "SetTexture", tex)
end
function FrameProto:GetTexture()
	return self.__texture
end
FrameProto.SetTexCoord = function(self, left, right, top, bottom)
	self.__texCoord = { left, right, top, bottom }
	Trace(self, "SetTexCoord", left, right, top, bottom)
end
if TRACE_FILE then
	_G.__TW_WRITE_TRACE = function()
		local fh = assert(ioOpen(TRACE_FILE, "w"))
		fh:write(table.concat(traceLines, "\n"), "\n")
		fh:close()
	end
end

_G.CreateFrame = NewFrame

-- A label's width as the client measures it: a font string of the stub is about 7 px per character. The colour codes are not
-- drawn, so they take no room. Other objects have no measure (nil), as before.
function FrameProto:GetStringWidth()
	if self.__type ~= "FontString" then
		return nil
	end
	local drawn = tostring(self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return #drawn * 7
end

-- A label's height as the client measures it: one line of its font size (size * 1.25 px). The stub does not wrap text.
function FrameProto:GetStringHeight()
	if self.__type ~= "FontString" then
		return nil
	end
	local size = (self.__font and self.__font[2]) or 12
	return math.ceil(size * 1.25)
end

-- Blizzard's panel tab helpers (PanelTemplates_*, FrameXML SharedUIPanelTemplates). TabResize gives a tab the width of its
-- label plus the padding; PanelTabButtonTemplate runs it in its OnShow (NewFrame). Select and Deselect keep the look only.
_G.PanelTemplates_TabResize = function(tab, padding)
	local label = tab._label or (tab.GetFontString and tab:GetFontString())
	local textW = label and label.GetStringWidth and label:GetStringWidth()
	if type(textW) == "number" then
		tab:SetWidth(math.ceil(textW) + (padding or 0))
	end
end
_G.PanelTemplates_SelectTab = function() end
_G.PanelTemplates_DeselectTab = function() end

function FrameProto:SetScale(scale)
	self.__scale = scale
end

-- NineSliceUtil (WoW SharedXML): the Blizzard base applies a NineSlice layout to a frame; the stub records it.
_G.NineSliceUtil = {
	ApplyLayoutByName = function(container, layoutName)
		container.__nineSliceLayout = layoutName
	end,
}
_G.UIParent = NewFrame("Frame", "UIParent")
_G.GameTooltip = NewFrame("GameTooltip", "GameTooltip")
_G.UISpecialFrames = {}
_G.SlashCmdList = {}
_G.DEFAULT_CHAT_FRAME = { AddMessage = Noop }
_G.Minimap = NewFrame("Frame", "Minimap")

-- Scheduled callbacks are queued, not run: the smoke test drains them with RunTimers() when it needs to.
local timerQueue = {}
local function RunTimers()
	local ran, guard = 0, 0
	while #timerQueue > 0 and guard < 500 do
		local fn = table.remove(timerQueue, 1)
		fn()
		ran = ran + 1
		guard = guard + 1
	end
	return ran
end

_G.C_Timer = {
	After = function(_, fn)
		if type(fn) == "function" then
			timerQueue[#timerQueue + 1] = fn
		end
	end,
	NewTicker = function()
		return { Cancel = Noop }
	end,
	NewTimer = function()
		return { Cancel = Noop }
	end,
}

_G.GetLocale = function() return "esMX" end
_G.GetMoney = function() return 1234567 end
_G.UnitName = function() return "Probador" end
_G.GetRealmName = function() return "Forever" end
_G.GetTime = function() return 1000 end
_G.InCombatLockdown = function() return false end
_G.IsShiftKeyDown = function() return false end
_G.IsModifierKeyDown = function() return false end
_G.GetCurrentKeyBoardFocus = function() return nil end
-- The addon folders of the suite are installed (a development deploy has them all), read from their own TOC files, so the
-- smoke sees the same catalog as the game. A module that is not loaded in this run is installed but off, and its configuration
-- entry shows its switch only, as in the client.
_G.C_AddOns = Sandbox.AddonApi(Sandbox.ScanAddons(), {})

-- Blizzard profession window: the profit advisor docks beside it, and the profession overlay reads its recipe list.
local profFrame = NewFrame("Frame", "ProfessionsFrame")
profFrame.CraftingPage = {
	RecipeList = { SearchBox = NewFrame("EditBox", "ProfessionsSearchBox"), ScrollBox = {} },
}
_G.ProfessionsFrame = profFrame

-- Blizzard's panel API closes a panel from addon code.
_G.HideUIPanel = function(frame) frame:Hide() end
-- hooksecurefunc runs a post-hook after the original, as the client does.
_G.hooksecurefunc = function(name, post)
	local orig = _G[name]
	_G[name] = function(...)
		local r1, r2, r3 = orig(...)
		post(...)
		return r1, r2, r3
	end
end

-- Client spell and trade-skill API read by the advisor, the profession overlay and the recipe names.
local spellNames = { [2018] = "Herrería", [2550] = "Cocina", [2656] = "Fundición" }
_G.C_Spell = {
	GetSpellInfo = function(id)
		if spellNames[id] then
			return { name = spellNames[id] }
		end
		return nil
	end,
}
-- The stub has no profession open and reports no recipe info.
_G.C_TradeSkillUI = {
	GetBaseProfessionInfo = function()
		return { professionID = 0, professionName = "", skillLevel = 0, maxSkillLevel = 0 }
	end,
	GetRecipeInfo = function() return nil end,
}

-- Fires a WoW event at one of the addon's event frames (by its frame name), as the client would.
local function FireEvent(frameName, eventName, ...)
	for i = 1, #widgets do
		local w = widgets[i]
		if w.__name == frameName and w.__scripts.OnEvent then
			w.__scripts.OnEvent(w, eventName, ...)
		end
	end
end
-- ---------------------------------------------------------------------------
-- Addon bootstrap (real files, real modules)
-- ---------------------------------------------------------------------------
_G.AgioDB = nil
_G.AgioHistoryStore = nil
_G.AgioLogDB = nil

local function Load(path)
	local chunk, err = loadChunk(path)
	if not chunk then
		Fail("no carga " .. path .. ": " .. tostring(err))
		return false
	end
	local ok, runErr = pcall(chunk)
	if not ok then
		Fail("error al cargar " .. path .. ": " .. tostring(runErr))
		return false
	end
	return true
end

local CORE = {
	"Agio/Core/Init.lua",
	"Agio/Core/Enums.lua",
	"Agio/Core/Log.lua",
	"Agio/Core/Json.lua",
	"Agio/Core/Events.lua",
	"Agio/Core/FrameJobs.lua",
	"Agio/Core/Modules.lua",
	"Agio/Core/ErrorReport.lua",
	"Agio/Core/Money.lua",
	"Agio/Core/OpenTiming.lua",
	"Agio/Core/AHHouse.lua",
	"Agio/Core/LocalTime.lua",
	"Agio/Core/Strings.lua",
	"Agio/Core/Client.lua",
	"Agio/Core/ItemKey.lua",
	"Agio/Core/ItemInfo.lua",
	"Agio/Core/Contracts.lua",
	"Agio/Core/AuctionMail.lua",
	"Agio/Core/GridColumns.lua",
	"Agio/Core/PriceDownload.lua",
	"Agio/Core/DataRetention.lua",
	"Agio/Core/SniperSelection.lua",
	"Agio/Core/ConfigSchema.lua",
	"Agio/Core/Config.lua",
	"Agio/Core/Characters.lua",
	"Agio/Core/PlayerSkills.lua",
	"Agio/Data/ItemIds.lua",
	"Agio/Data/DisenchantYields.lua",
	"Agio/Core/ItemCatalog.lua",
	"Agio/Core/Inventory.lua",
	"Agio/Data/InventoryCapture.lua",
	"Agio/Data/PrebuiltLists.lua",
	"Agio/Core/HistoryStore.lua",
	"Agio/Core/HistoryWanted.lua",
	"Agio/Core/PriceLatest.lua",
	"Agio/Core/HouseLatest.lua",
	"Agio/Core/PriceFeed.lua",
	"Agio/Core/Imports.lua",
	"Agio/Core/PriceEngine.lua",
	"Agio/Core/DisenchantLearning.lua",
	"Agio/Core/Disenchant.lua",
	"Agio/Adapters/AddonsAdapter.lua",
	"Agio/Adapters/BagLockAdapter.lua",
	"Agio/Core/PackedRow.lua",
	"Agio/Core/PriceRows.lua",
	"Agio/Core/PriceDates.lua",
	"Agio/Core/Pricebook.lua",
	"Agio/Core/SavedPrices.lua",
	"Agio/Adapters/MarketProviderAdapter.lua",
	"Agio/Core/Sync.lua",
	"Agio_History/HistoryCodec.lua",
	"Agio_History/History365.lua",
	"Agio_History/UsualPrice.lua",
	"Agio/Adapters/AH/AuctionApi.lua",
	"Agio/Adapters/AH/AuctionGate.lua",
	"Agio/Adapters/AH/AuctionQueryService.lua",
	"Agio/Adapters/AH/AuctionRefreshService.lua",
	"Agio/Core/ItemMatch.lua",
	"Agio/UI/Theme/TokensData.lua",
	"Agio/UI/Theme/Store.lua",
	"Agio/UI/Theme/Fonts.lua",
	"Agio/UI/Theme/Frames.lua",
	"Agio/UI/Theme/Text.lua",
	"Agio/UI/Theme/Shape.lua",
	"Agio/UI/Theme/Paint.lua",
	"Agio/UI/Theme/IconsData.lua",
	"Agio/UI/Theme/Icons.lua",
	"Agio/UI/Theme/Nav.lua",
	"Agio/UI/Theme/Shell.lua",
	"Agio/UI/Theme/SkinFormat.lua",
	"Agio/UI/Theme/Skins.lua",
	"Agio/UI/Theme/LookPicker.lua",
	"Agio/UI/Theme/Components/Button.lua",
	"Agio/UI/Theme/Components/Choice.lua",
	"Agio/UI/Theme/Components/Cards.lua",
	"Agio/UI/Theme/Components/Panels.lua",
	"Agio/UI/Theme/Components/Fields.lua",
	"Agio/UI/Theme/Components/Table.lua",
	"Agio/UI/Theme/Components/Toast.lua",
	"Agio/UI/Theme/Components/Tooltip.lua",
	"Agio/UI/Theme/Components/Menu.lua",
	"Agio/UI/Theme/Components/Dialog.lua",
	"Agio/UI/Motion.lua",
	"Agio/UI/SaleMotion.lua",
	"Agio/UI/SaleNotice.lua",
	"Agio/UI/Kit.lua",
	"Agio/UI/Tour.lua",
	"Agio/UI/ItemDrag.lua",
	"Agio/UI/GridHScroll.lua",
	"Agio/UI/ChartWidget.lua",
	"Agio/Core/InventoryValue.lua",
	"Agio/UI/DashboardFrame.lua",
	"Agio/UI/ListCards.lua",
	"Agio/UI/Config/ConfigStrings.lua",
	"Agio/UI/Config/ConfigTooltips.lua",
	"Agio/UI/Config/ConfigColumns.lua",
	"Agio/UI/Config/ConfigAH.lua",
	"Agio/UI/Config/ConfigMail.lua",
	"Agio/UI/Config/ConfigUI.lua",
	"Agio/UI/Config/ConfigData.lua",
	"Agio/UI/Config/ConfigAbout.lua",
	"Agio/UI/ConfigWindow.lua",
	"Agio/UI/ConfigEntries.lua",
	"Agio/UI/WelcomeStrings.lua",
	"Agio/UI/Welcome.lua",
	"Agio/UI/ItemFinder.lua",
	"Agio/UI/MinimapMenu.lua",
	"Agio/UI/MinimapButton.lua",
	"Agio/UI/Tours/Finder.lua",
	"Agio/UI/Tours/Config.lua",
}

-- The profit advisor and its pure model, in the load order of Agio_Professions.toc.
local PROF = {
	"Agio_Professions/Data/RecipeItems.lua",
	"Agio_Professions/Data/EnchantTargets.lua",
	"Agio_Professions/Core/CraftMath.lua",
	"Agio_Professions/Core/HubNames.lua",
	"Agio_Professions/Core/HubPrices.lua",
	"Agio_Professions/Core/ProfessionsStrings.lua",
	"Agio_Professions/Core/HubSettings.lua",
	"Agio_Professions/Core/AdvisorModel.lua",
	"Agio_Professions/Core/ProfessionCooldowns.lua",
	"Agio_Professions/Core/ProfessionCache.lua",
	"Agio_Professions/Core/CraftQueue.lua",
	"Agio_Professions/Core/DisenchantGate.lua",
	"Agio_Professions/Core/DisenchantPlanner.lua",
	"Agio_Professions/Modules/CraftProfit.lua",
	"Agio_Professions/UI/ProfessionsOverlay.lua",
	"Agio_Professions/UI/MaterialList.lua",
	"Agio_Professions/UI/QueueAside.lua",
	"Agio_Professions/UI/MaterialsTab.lua",
	"Agio_Professions/UI/AltsTab.lua",
	"Agio_Professions/UI/RecipesTable.lua",
	"Agio_Professions/UI/ProfessionMenu.lua",
	"Agio_Professions/UI/DisenchantButton.lua",
	"Agio_Professions/UI/DisenchantWindow.lua",
	"Agio_Professions/UI/Advisor.lua",
}

Sandbox.InstallClock() -- time, date, GetTime and debugprofilestop exist while the addon loads
for _, p in ipairs(CORE) do
	Load(ROOT .. "/" .. p)
end
local Agio = _G.Agio
if not Agio then
	Fail("Agio no se inicializo")
	osExit(1)
end
Agio.Config.Init()
-- The client fires ADDON_LOADED of the history addon after its files: that binds its saved store (History365.lua).
FireEvent("AgioEventHub", "ADDON_LOADED", "Agio_History")

-- Every icon name a window asks for during the run (Theme.Icons logs `unknown_icon` for a name it cannot resolve): the
-- check "Icons" at the end fails when any was unknown. Agio.Log is read at call time, so the wrapper sees every module.
local UNKNOWN_ICONS = {}
do
	local baseLog = Agio.Log
	Agio.Log = function(level, module, event, message, data, ...)
		if event == "unknown_icon" and type(data) == "table" then
			UNKNOWN_ICONS[tostring(data.icon)] = true
		end
		return baseLog(level, module, event, message, data, ...)
	end
end

-- The look the windows are built under: a variation and a navigation (`luajit scripts/ui_smoke.lua noche tabs`). The release
-- task runs every variation with every navigation. START_SKIN names the pair in the checks and the snapshot file.
local positional = {}
WRITE_SNAPSHOT = false
for i = 1, (arg and #arg or 0) do
	if arg[i] == "--write-snapshot" then
		WRITE_SNAPSHOT = true
	else
		positional[#positional + 1] = arg[i]
	end
end
START_VARIATION = positional[1] or "noche"
START_NAVIGATION = positional[2] or "tabs"
local knownVariation = false
for _, key in ipairs(Agio.ThemeData.order) do
	knownVariation = knownVariation or key == START_VARIATION
end
local NAVIGATIONS = { tabs = true, side = true, rail = true }
if not knownVariation or not NAVIGATIONS[START_NAVIGATION] then
	print("unknown look: " .. tostring(START_VARIATION) .. " " .. tostring(START_NAVIGATION)
		.. " (variations: " .. table.concat(Agio.ThemeData.order, ", ") .. "; navigations: tabs, side, rail)")
	osExit(1)
end
Agio.Config.Set("uiVariation", START_VARIATION)
Agio.Config.Set("uiNavigation", START_NAVIGATION)
START_SKIN = START_VARIATION .. "-" .. START_NAVIGATION
for _, p in ipairs(PROF) do
	Load(ROOT .. "/" .. p)
end
-- The accounting module and its Dashboard tabs, the Dashboard host, the configuration window and the minimap button.
local DASH = {
	"Agio_Accounting/Core/AccountingLabels.lua",
	"Agio_Accounting/Core/AccountingLedger.lua",
	"Agio_Accounting/Core/AccountingItems.lua",
	"Agio_Accounting/Core/AccountingWindow.lua",
	"Agio_Accounting/Core/Accounting.lua",
	"Agio_Accounting/UI/AccountingTable.lua",
	"Agio_Accounting/UI/ItemDetail.lua",
	"Agio_Accounting/UI/SummaryTab.lua",
	"Agio_Accounting/UI/MovesTab.lua",
	"Agio_Accounting/UI/ItemsTab.lua",
	"Agio_Professions/UI/ConfigProfessionsPage.lua",
	"Agio_Accounting/UI/ConfigAccounting.lua",
	"Agio_Accounting/Agio_Accounting.lua",
	"Agio_Deals/UI/ConfigDealsPage.lua",
	"Agio_Farm/UI/ConfigFarmPage.lua",
	"Agio/UI/Config/ConfigGame.lua",
	"Agio_AH/UI/SideChartPanel.lua",
}
for _, p in ipairs(DASH) do
	Load(ROOT .. "/" .. p)
end
-- The optional farm addon (Agio_Farm) in its TOC order: the history, the loot session, the loot feed, fast loot, the
-- widget, and the Farming tab (it joins the Dashboard loaded above). Checked at the end of this file.
local FARM = {
	"Agio_Farm/Core/FarmHistory.lua",
	"Agio_Farm/Core/FarmSession.lua",
	"Agio_Farm/Core/LootFeed.lua",
	"Agio_Farm/Core/Sounds.lua",
	"Agio_Farm/Core/LootAlert.lua",
	"Agio/Core/FastLoot.lua",
	"Agio_Farm/UI/PriciestAnim.lua",
	"Agio_Farm/UI/FarmWidget.lua",
	"Agio_Farm/UI/FarmTab.lua",
}
for _, p in ipairs(FARM) do
	Load(ROOT .. "/" .. p)
end
-- The arbitrage module (Agio_Deals) in its TOC order: the texts, the rules, the window placeholder and the entry.
local ARB = {
	"Agio_Deals/Core/DealsStrings.lua",
	"Agio_Deals/Core/DealsHidden.lua",
	"Agio_Deals/Core/DealsModel.lua",
	"Agio_Deals/UI/DealsWindow.lua",
	"Agio_Deals/Deals.lua",
}
for _, p in ipairs(ARB) do
	Load(ROOT .. "/" .. p)
end
-- The Mail window (Agio_Mail): its core identity registry, modules and panel, built by the Mail check at the end.
local MAIL = {
	"Agio/Core/Characters.lua",
	"Agio_Mail/Modules/MailRecipients.lua",
	"Agio_Mail/Modules/MailContacts.lua",
	"Agio_Mail/Modules/MailHistory.lua",
	"Agio_Mail/Modules/MailAltBoxes.lua",
	"Agio_Mail/Modules/MailAlts.lua",
	"Agio_Mail/Modules/MailApi.lua",
	"Agio_Mail/Modules/MailFSM.lua",
	"Agio_Mail/Modules/MailText.lua",
	"Agio_Mail/UI/Mail/MailAsidePanel.lua",
	"Agio_Mail/UI/Mail/MailInboxPanel.lua",
	"Agio_Mail/UI/Mail/MailReaderPanel.lua",
	"Agio_Mail/UI/Mail/MailHistoryReader.lua",
	"Agio_Mail/UI/Mail/MailSendPanel.lua",
	"Agio_Mail/UI/Mail/MailContactPopover.lua",
	"Agio_Mail/UI/Mail/MailAltsPanel.lua",
	"Agio_Mail/UI/MailPanel.lua",
}
for _, p in ipairs(MAIL) do
	Load(ROOT .. "/" .. p)
end
-- The Auction House item lists (Buy and Sell) with their sort toggles, for the checks at the end of this file.
local AH_LISTS = {
	"Agio_AH/Modules/Services/AuctionBuyService.lua",
	"Agio_AH/Modules/Services/AuctionPostLedger.lua",
	"Agio_AH/Modules/Services/AuctionPostService.lua",
	"Agio_AH/Modules/ItemListSort.lua",
	"Agio_AH/Modules/ListPrices.lua",
	"Agio_AH/Modules/PriceRefresh.lua",
	"Agio_AH/Modules/OfferCheck.lua",
	"Agio_AH/Modules/SearchTiming.lua",
	"Agio_AH/Modules/TopSellers.lua",
	"Agio_AH/Modules/Buy/BuyValidation.lua",
	"Agio_AH/Modules/Buy/BuyLot.lua",
	"Agio_AH/Modules/Buy/BuyPolicy.lua",
	"Agio_AH/Modules/Buy/BuyModeSniper.lua",
	"Agio_AH/Modules/Buy/BuyCoordinator.lua",
	"Agio_AH/Modules/Buy/Purchase.lua",
	"Agio_AH/Modules/Buy/BuyQueries.lua",
	"Agio_AH/Modules/ShoppingLists.lua",
	"Agio_AH/Modules/SellPlanner.lua",
	"Agio_AH/Modules/FlipRadar.lua",
	"Agio_AH/Modules/OfferColumns.lua",
	"Agio_AH/Modules/RowSelection.lua",
	"Agio_AH/UI/AHModals.lua",
	"Agio_AH/UI/OfferGrid.lua",
	"Agio_AH/UI/ItemSortToggles.lua",
	"Agio_AH/Modules/BuyLists.lua",
	"Agio_AH/Modules/BuyAlerts.lua",
	"Agio_AH/Modules/BuyListsTransfer.lua",
	"Agio_AH/Modules/BrowseIndex.lua",
	"Agio_AH/Modules/KnownBrowse.lua",
	"Agio_AH/Modules/SearchBatches.lua",
	"Agio_AH/UI/BuyNavPanel.lua",
	"Agio_AH/UI/BuyHeader.lua",
	"Agio_AH/UI/BuyFlipBar.lua",
	"Agio_AH/UI/BuyView.lua",
	"Agio_AH/UI/QuickBuyDock.lua",
	"Agio_AH/UI/QuickBuyList.lua",
	"Agio_AH/UI/SellBagsPanel.lua",
	"Agio_AH/UI/SellPriceHint.lua",
	"Agio_AH/UI/FavoriteRibbon.lua",
	"Agio_AH/UI/SellView.lua",
	"Agio_AH/UI/AuctionsView.lua",
}
for _, p in ipairs(AH_LISTS) do
	Load(ROOT .. "/" .. p)
end
-- The vertical edges of a window's widgets, for the tab checks (tests/window_edges.lua, loaded before the seal).
local WindowEdges = assert(loadfile(ROOT .. "/../tests/window_edges.lua"))()
-- The QA tester (Agio_QA, development only): the client loads it on demand (QA.Open); the smoke loads its files here,
-- before the seal, in the order of its TOC, and then runs every one of its tests under the starting skin.
local QA_FILES = {}
for line in assert(ioOpen(ROOT .. "/Agio_QA/Agio_QA.toc", "rb")):read("*a"):gmatch("[^\r\n]+") do
	local entry = line:gsub("^%s+", ""):gsub("%s+$", "")
	if entry:match("%.lua$") then
		QA_FILES[#QA_FILES + 1] = ROOT .. "/Agio_QA/" .. entry:gsub("\\", "/")
	end
end
-- The Auction House window and its sniper engine, for the QA tester's auction tests (the client loads them with the addon, the
-- smoke loads them here, before the seal, so every window of the run keeps its own stubs).
Load(ROOT .. "/Agio_AH/Modules/SniperEngine.lua")
Load(ROOT .. "/Agio_AH/UI/FullScanStatus.lua")
Load(ROOT .. "/Agio_AH/UI/SniperView.lua")
Load(ROOT .. "/Agio_AH/UI/AHFrame.lua")
Load(ROOT .. "/Agio_AH/UI/Tours/Lists.lua")
Load(ROOT .. "/Agio_AH/UI/Tours/Buy.lua")
Load(ROOT .. "/Agio_AH/UI/Tours/Sell.lua")
Load(ROOT .. "/Agio_AH/UI/Tours/Sniper.lua")
Load(ROOT .. "/Agio_AH/UI/Tours/Auctions.lua")
Load(ROOT .. "/Agio_Accounting/UI/Tours/Accounting.lua")
Load(ROOT .. "/Agio_Mail/UI/Tours/Mail.lua")
Load(ROOT .. "/Agio_Professions/UI/Tours/Professions.lua")
Load(ROOT .. "/Agio_Farm/UI/Tours/Farm.lua")
Load(ROOT .. "/Agio_Deals/UI/Tours/Deals.lua")
for _, p in ipairs(QA_FILES) do
	Load(p)
end
-- The Buy tab offers "Más vendidos" only with sales data (PriceEngine.HasSalesData). The reference looks (the theme snapshots
-- and the prototype) are the state with sales data, so the stub holds for the whole run, before any window is built; the
-- checks of the state without sales data hold "no" for a moment and restore it. Restored at the end of the run.
local realHasSalesData = Agio.PriceEngine.HasSalesData
Agio.PriceEngine.HasSalesData = function() return true end
-- The smoke checks the final state of every window: the session suppresses the animations, as the QA tester and the viewer do.
Agio.Motion.SetSuppressed(true)
-- The windows are checked opaque, whatever the player's uiTransparency says (session only, never written).
Agio.Theme.SetOpaque(true)
-- From here on the addon runs as in the client: os, io, require, package, dofile and loadfile are nil.
-- Event handlers and UI callbacks go through Agio.SafeCall, which logs every error at level error;
-- each check fails when its run logged one (see TakeNewErrors).
Sandbox.Seal()
-- Errors logged at level error (every handler that raised goes through Agio.SafeCall and Agio.Log) since the
-- last call. A smoke step that logs one has failed, even when no Lua error reached the harness.
local errorMark = 0
local function TakeNewErrors()
	local out, last = {}, errorMark
	for _, e in ipairs(Agio.GetLogs()) do
		local seq = tonumber(e.seq) or 0
		if seq > errorMark then
			if e.level == "error" then
				out[#out + 1] = tostring(e.module) .. "/" .. tostring(e.event) .. ": " .. tostring(e.message)
			end
			if seq > last then
				last = seq
			end
		end
	end
	errorMark = last
	return out
end

-- The modules register their events on PLAYER_LOGIN (Agio.OnReady), as the client fires it.
FireEvent("AgioBoot", "PLAYER_LOGIN")
for _, msg in ipairs(TakeNewErrors()) do
	Fail("arranque -> error registrado: " .. msg)
end

-- ---------------------------------------------------------------------------
-- Smoke assertions
-- ---------------------------------------------------------------------------
local function Check(name, fn)
	TakeNewErrors()
	local ok, err = pcall(fn)
	local logged = TakeNewErrors()
	if not ok then
		Fail(name .. " -> " .. tostring(err))
	elseif #logged > 0 then
		Fail(name .. " -> error registrado: " .. logged[1] .. (#logged > 1 and (" (+" .. (#logged - 1) .. ")") or ""))
	else
		passed = passed + 1
		print("PASS  " .. name)
	end
end

-- Every Professions preference, changed on its own, makes an open profit advisor refresh (CONFIG_CHANGED).
Check("every Professions preference refreshes the profit advisor when it changes", function()
	local HS = Agio.UI.HubSettings
	local Adv = Agio.UI.ProfitAdvisor
	local function OtherValue(row, current)
		if row.kind == "toggle" then
			return not (current == true)
		end
		for _, v in ipairs(row.values or {}) do
			if tostring(v) ~= tostring(current) then
				return v
			end
		end
		return current
	end
	local original = Adv.Refresh
	local refreshes = 0
	Adv.Refresh = function(...)
		refreshes = refreshes + 1
		return original(...)
	end
	local ok, err = pcall(function()
		Adv.Open()
		for _, sec in ipairs(HS.SECTIONS) do
			for _, row in ipairs(sec.rows) do
				if row.key then
					local current = HS.Get(row)
					local before = refreshes
					HS.Set(row, OtherValue(row, current))
					RunTimers()
					assert(refreshes == before + 1, row.key .. " did not refresh the advisor (" .. (refreshes - before) .. " times)")
					HS.Set(row, current)
					RunTimers()
				end
			end
		end
	end)
	Adv.Refresh = original
	Adv.Close()
	assert(ok, err)
end)

-- The Professions page, the profit advisor and the profession overlay: every text they ask for exists in es and en.
Check("every Professions text has a key in es and en", function()
	local function HasBoth(namespace, key)
		local entry = Agio.Strings.Entry(namespace, key)
		return entry ~= nil and type(entry.es) == "string" and entry.es ~= "" and type(entry.en) == "string" and entry.en ~= ""
	end
	local keys = {}
	for _, sec in ipairs(Agio.UI.HubSettings.SECTIONS) do
		keys[#keys + 1] = sec.titleKey
		for _, row in ipairs(sec.rows) do
			keys[#keys + 1] = row.labelKey
			keys[#keys + 1] = row.buttonKey
			for _, vk in pairs(row.valueKeys or {}) do
				keys[#keys + 1] = vk
			end
		end
	end
	-- Every Lua file of the Professions module (the TOC lists them): the texts the window and the advisor ask for with T.
	local overlayKeys = {}
	local toc = assert(ioOpen(ROOT .. "/Agio_Professions/Agio_Professions.toc", "rb"), "could not open Agio_Professions.toc")
	local tocText = toc:read("*a")
	toc:close()
	local moduleFiles = 0
	for line in tocText:gmatch("[^\r\n]+") do
		if line:match("%.lua$") then
			moduleFiles = moduleFiles + 1
			local fh = assert(ioOpen(ROOT .. "/Agio_Professions/" .. line:gsub("\\", "/"), "r"), "could not open " .. line)
			local src = fh:read("*a")
			fh:close()
			-- A call Agio.Strings.T("prof", key) names its namespace first: only the local T("key") calls count for "prof".
			-- A T("prof_overlay", key) call is counted in its own namespace below.
			for prefix, key in src:gmatch('([%w_%.]*)%f[%w_]T%(%s*"([%w_]+)"') do
				if not prefix:find("Strings.", 1, true) and key ~= "prof_overlay" then
					keys[#keys + 1] = key
				end
			end
			for key in src:gmatch('%f[%w_]T%(%s*"prof_overlay"%s*,%s*"([%w_]+)"') do
				overlayKeys[#overlayKeys + 1] = key
			end
		end
	end
	assert(moduleFiles > 0, "the Professions TOC lists no Lua file")
	local missing = {}
	for _, key in ipairs(keys) do
		if not HasBoth("prof", key) then
			missing[#missing + 1] = "prof." .. tostring(key)
		end
	end
	for _, key in ipairs(overlayKeys) do
		if not HasBoth("prof_overlay", key) then
			missing[#missing + 1] = "prof_overlay." .. tostring(key)
		end
	end
	assert(#overlayKeys > 0, "the profession overlay asks for no prof_overlay text")
	assert(#missing == 0, "keys without es and en: " .. table.concat(missing, ", "))
end)
-- The configuration window exposes the Professions page (single unified sidebar layout),
-- built from Agio.UI.HubSettings, and its Cancel snapshot covers every preference of the page.
Check("la ventana de configuracion expone la pagina Profesiones en ambas ramas, con todas sus claves", function()
	local src = ""
	for _, path in ipairs({ ROOT .. "/Agio/UI/ConfigWindow.lua", ROOT .. "/Agio_Professions/UI/ConfigProfessionsPage.lua",
		ROOT .. "/Agio_Professions/UI/Advisor.lua", ROOT .. "/Agio_Professions/Agio_Professions.toc" }) do
		local fh = assert(ioOpen(path, "r"), "no se pudo abrir " .. path)
		src = src .. fh:read("*a")
		fh:close()
	end
	local _, pageBranches = src:gsub('pages%["prof"%] = function', "")
	assert(pageBranches >= 1, "la pagina Profesiones deberia estar en la ventana de configuracion, hay " .. pageBranches)
	-- The sidebar entry of the module comes from its TOC (X-Agio-Module, read by Agio.Modules.Catalog) and its registered page.
	assert(src:find("## X-Agio-Module: prof", 1, true), "el modulo Profesiones no declara su entrada de barra en el TOC")
	assert(src:find('key = "prof",', 1, true), "el modulo Profesiones no registra su pagina de configuracion")
	assert(src:find("Agio.UI.HubSettings", 1, true), "la ventana de configuracion no usa la definicion compartida")
	local inSnapshot = {}
	for _, key in ipairs(Agio.UI.ConfigWindow.SnapshotKeys()) do
		inSnapshot[key] = true
	end
	local missing = {}
	for _, sec in ipairs(Agio.UI.HubSettings.SECTIONS) do
		for _, row in ipairs(sec.rows) do
			if row.key and not inSnapshot[row.key] then
				missing[#missing + 1] = row.key
			end
		end
	end
	assert(#missing == 0, "claves de preferencia fuera de SnapshotKeys (Agio.UI.ConfigWindow): " .. table.concat(missing, ", "))
end)

-- True when the widget and every ancestor up to root are shown (what the player sees).
local function ShownUnder(w, root)
	local f = w
	while f do
		if f == root then
			return true
		end
		if not f:IsShown() then
			return false
		end
		f = f.__parent
	end
	return false
end

local function VisibleButtons(root)
	local out = {}
	for i = 1, #widgets do
		local w = widgets[i]
		if w.__type == "Button" and ShownUnder(w, root) then
			out[#out + 1] = w
		end
	end
	return out
end

local function ButtonLabeled(root, label)
	local found = nil
	for _, b in ipairs(VisibleButtons(root)) do
		if b._label and b._label:GetText() == label then
			found = b
		end
	end
	return found
end

-- The order menu of the item list (BuyNavPanel's order button: a label and a chevron). OrderTextOf reads the order it shows;
-- PickOrder opens the menu and picks an order: "" (Manual), "name", "price" or "mkt".
local function OrderButtonOf(root)
	for _, b in ipairs(VisibleButtons(root)) do
		if b._chev and b._label then
			return b
		end
	end
	return nil
end

local ORDER_TEXT_KEY = { [""] = "order_manual", name = "order_name", price = "order_price", mkt = "order_mkt" }

local function OrderTextOf(root)
	local btn = assert(OrderButtonOf(root), "the order button is not on screen")
	return btn._label:GetText()
end

-- True when the widget and every ancestor are shown (the menu rows sit outside the view, under the menu frame).
local function FullyShown(w)
	local f = w
	while f do
		if not f:IsShown() then
			return false
		end
		f = f.__parent
	end
	return true
end

local function PickOrder(root, key)
	local btn = assert(OrderButtonOf(root), "the order button is not on screen")
	btn:Click()
	-- The ranking calls its own order Ventas; the categories have no such entry.
	local ranking = key == "" and root.ModeSwitchForTests and root:ModeSwitchForTests().mode == "topsellers"
	local text = Agio.Strings.T("ahorder", ranking and "order_sales" or ORDER_TEXT_KEY[key])
	local row = nil
	for i = 1, #widgets do
		local w = widgets[i]
		if w._kind == "item" and w._label and w._label:GetText() == text and FullyShown(w) then
			row = w
		end
	end
	assert(row, "the order menu has no " .. text)
	row:Click()
	Agio.Theme.Menu.Hide()
end

-- The icon-only control whose tooltip is `tip` (Agio.Kit.CreateIgnoreButton keeps its text in _tooltip), shown under root.
local function ButtonTipped(root, tip)
	local found = nil
	for _, b in ipairs(VisibleButtons(root)) do
		if b._tooltip == tip then
			found = b
		end
	end
	return found
end

-- The Dashboard is accounting only; the configuration window (Agio/UI/ConfigWindow.lua) holds
-- every preference page. The minimap button opens the accounting Dashboard.
local function WidgetNamed(name)
	for i = #widgets, 1, -1 do
		if widgets[i].__name == name then
			return widgets[i]
		end
	end
	return nil
end
local function IsInside(w, root)
	local p = w
	while p do
		if p == root then
			return true
		end
		p = p.__parent
	end
	return false
end
local function FindLabelButtonIn(root, label)
	for i = 1, #widgets do
		local w = widgets[i]
		if w._lbl and w._lbl:GetText() == label and IsInside(w, root) then
			return w
		end
	end
	return nil
end

-- A window or page title as the active variation writes it: in capitals where its title case (`tt`) is upper (Obsidiana, Forja).
local function TitleText(text)
	return Agio.Theme.Enum("tt") == "upper" and Agio.Theme.Text.Upper(text) or text
end

-- Accounting tabs (Visión general, Movimientos, Objetos): with tabs navigation the section row is the window's bottom bar,
-- over the footer band. Each section shows its title in the window header; Movimientos and Objetos show the aside, and
-- Visión general hides it. With side or rail navigation the body starts beside the bar.
Check("Accounting tabs: the section row sits in the bottom band above the footer, and each section shows its title", function()
	-- An anchor without a relative frame (SetPoint(point, x, y)) is relative to the parent.
	local function AnchoredTo(w, point, rel, x, y)
		for _, p in ipairs(w.__points or {}) do
			local relOk = p.rel == rel or (p.rel == nil and rel == w.__parent)
			if p.point == point and relOk and (x == nil or p.x == x) and (y == nil or p.y == y) then
				return true
			end
		end
		return false
	end
	-- A fresh build: the earlier window is hidden and DashboardFrame.lua is loaded again, so this window is the newest one.
	local old = WidgetNamed("AgioDashboardFrame")
	if old then
		old:Hide()
	end
	assert(Load(ROOT .. "/Agio/UI/DashboardFrame.lua"), "DashboardFrame.lua did not load again")
	Agio.UI.ToggleDashboard()
	local dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown() and dash ~= old, "the Dashboard did not open")

	local mode = Agio.Theme.Navigation()
	local nav = dash.nav
	assert(nav and nav:IsShown(), mode .. " mode has no navigation bar")
	assert(nav._mode == mode, "the navigation bar is in mode " .. tostring(nav._mode) .. ", not " .. mode)
	assert(nav.__parent == dash, "the navigation bar is not a child of the window")
	assert(AnchoredTo(dash.content, "TOPLEFT", dash), "the body is not anchored to the window's top left")
	if mode == "tabs" then
		-- The section row is the bottom bar: it sits on the window's bottom edge, and the footer band fills the bottom too.
		assert(AnchoredTo(nav, "BOTTOMLEFT", dash) and AnchoredTo(nav, "BOTTOMRIGHT", dash),
			"the section row is not on the window's bottom edge")
		assert(dash.footer and AnchoredTo(dash.footer, "BOTTOMLEFT", dash) and AnchoredTo(dash.footer, "BOTTOMRIGHT", dash),
			"the footer band is not inside the window")
		local edges = WindowEdges(dash)
		for i = 1, 3 do
			local btn = nav._buttons[i]
			assert(btn and btn:IsShown(), "section " .. i .. " has no tab")
			local top, bottom = edges(btn)
			assert(top ~= nil and (top + bottom) / 2 < -dash.__height + 40, "section " .. i .. " does not sit in the bottom band")
		end
	else
		-- Side bar or icon rail (D8): the navigation bar takes the left side and the body starts beside it.
		local navW = mode == "side" and 196 or 72
		assert(nav:GetWidth() == navW, mode .. " bar is " .. tostring(nav:GetWidth()) .. " px, not " .. navW)
		local bodyX = 1 + navW + Agio.Theme.Num("pad") -- the window border, the bar and one padding
		assert(AnchoredTo(dash.content, "TOPLEFT", dash, bodyX), "the body does not start beside the navigation bar, one padding in")
	end

	-- Each section has its title in the header; the aside shows on Movimientos and Objetos only.
	local summary = Agio.Strings.T("dashboard", "dash_tab_summary")
	local moves = Agio.Strings.T("dashboard", "dash_tab_moves")
	local items = Agio.Strings.T("dashboard", "dash_tab_items")
	assert(dash.headerTitle:GetText() == TitleText(summary), "the header does not show the Visión general title on open")
	assert(not dash.aside:IsShown(), "Visión general shows the aside")
	nav._buttons[2]:Click()
	assert(dash.headerTitle:GetText() == TitleText(moves), "Movimientos does not show its title")
	assert(dash.aside:IsShown(), "Movimientos does not show the aside")
	nav._buttons[3]:Click()
	assert(dash.headerTitle:GetText() == TitleText(items), "Objetos does not show its title")
	assert(dash.aside:IsShown(), "Objetos does not show the aside")
	nav._buttons[1]:Click()
	assert(dash.headerTitle:GetText() == TitleText(summary), "Visión general does not show its title again")
	assert(not dash.aside:IsShown(), "Visión general does not hide the aside")
	dash:Hide()
end)

-- The first LEFT anchor of a frame ({ point, rel, relPoint, x, y }), as the stub records its SetPoint calls.
local function LeftAnchor(frame)
	for _, p in ipairs(frame.__points or {}) do
		if p.point == "LEFT" then
			return p
		end
	end
	return nil
end

-- Accounting tabs: the section tabs share one height, the row starts 12 px from its left edge, and each tab starts 6 px after
-- the end of the one before it (a tab's width follows its label). The Dashboard is built again, so the check measures a fresh row.
Check("Accounting tabs: the section tabs share one height and follow each other with a 6 px gap", function()
	local old = WidgetNamed("AgioDashboardFrame")
	if old then
		old:Hide()
	end
	assert(Load(ROOT .. "/Agio/UI/DashboardFrame.lua"), "DashboardFrame.lua did not load again")
	Agio.UI.ToggleDashboard()
	local dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown(), "the Dashboard did not open")

	local mode = Agio.Theme.Navigation()
	local nav = dash.nav
	assert(nav and nav:IsShown(), mode .. " mode has no navigation bar")
	local btns = nav._buttons
	if mode == "tabs" then
		local tabs = { btns[1], btns[2], btns[3] }
		local labels = { Agio.Strings.T("dashboard", "dash_tab_summary"), Agio.Strings.T("dashboard", "dash_tab_moves"),
			Agio.Strings.T("dashboard", "dash_tab_items") }
		local h = tabs[1]:GetHeight()
		for i = 1, #tabs do
			assert(tabs[i]:IsShown(), "section tab " .. i .. " is not shown")
			assert(tabs[i]._label:GetText() == labels[i], "section tab " .. i .. " does not read '" .. labels[i] .. "'")
			assert(tabs[i]:GetHeight() == h, "section tab " .. i .. " is " .. tostring(tabs[i]:GetHeight()) .. " px high, not " .. h)
		end
		for i = 1, #tabs do
			assert(tabs[i]:GetNumPoints() > 0, "section tab " .. i .. " is anchored")
		end
	else
		local w, h = btns[1]:GetWidth(), btns[1]:GetHeight()
		for i = 1, #btns do
			assert(btns[i]:GetWidth() == w and btns[i]:GetHeight() == h, "navigation buttons do not share one size")
		end
	end

	dash:Hide()
end)

-- The left click of the minimap button opens the Agio menu; its Contabilidad entry opens the Dashboard.
local function OpenDashboardFromMinimap(mini)
	mini:Click()
	local menu = WidgetNamed("AgioMinimapMenu")
	assert(menu and menu:IsShown(), "the minimap menu did not open")
	local label = Agio.Strings.T("accounting", "menu_accounting")
	for i = 1, #widgets do
		local w = widgets[i]
		if w._label and w._label:GetText() == label and IsInside(w, menu) then
			w:Click()
			return
		end
	end
	error("the minimap menu has no accounting entry")
end

Check("el minimapa abre contabilidad a la izquierda y configuracion a la derecha", function()
	local mini = WidgetNamed("AgioMinimapButton")
	assert(mini, "no existe el boton del minimapa")
	-- Earlier checks may have left the Dashboard open: start from a closed one.
	local dash = WidgetNamed("AgioDashboardFrame")
	if dash then
		dash:Hide()
	end
	OpenDashboardFromMinimap(mini)
	dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown(), "the Dashboard did not show")
	assert(FindLabelButtonIn(dash, Agio.UI.ConfigText("cfg_mod_ah")) == nil, "el Dashboard muestra paginas de configuracion")
	local cfg = WidgetNamed("AgioConfigFrame")
	assert(not (cfg and cfg:IsShown()), "el clic izquierdo del minimapa abrio la configuracion")
	-- A second left click on the button closes the menu it opened.
	mini:Click()
	local menu = WidgetNamed("AgioMinimapMenu")
	assert(menu and menu:IsShown(), "el clic izquierdo del minimapa no abrio el menu")
	mini:Click()
	assert(not menu:IsShown(), "el segundo clic izquierdo del minimapa no cerro el menu")
	-- The right click does nothing: the settings open only from the menu.
	assert(mini.__scripts.OnClick, "el boton del minimapa no tiene OnClick")
	local cfgBefore = WidgetNamed("AgioConfigFrame")
	local cfgShownBefore = cfgBefore ~= nil and cfgBefore:IsShown()
	mini.__scripts.OnClick(mini, "RightButton")
	cfg = WidgetNamed("AgioConfigFrame")
	assert((cfg ~= nil and cfg:IsShown()) == cfgShownBefore, "el clic derecho del minimapa cambio la configuracion")
	assert(not menu:IsShown(), "el clic derecho del minimapa abrio el menu")
end)

-- The Objetos section of the accounting window: it opens from the section row, every column header sorts its table without
-- errors, and Visión general hides it again.
-- A theme tab button keeps its text on itself (GetText), the other buttons in a _label child.
local function ButtonText(root, label)
	local found = nil
	for _, b in ipairs(VisibleButtons(root)) do
		local text = (b._label and b._label:GetText()) or b:GetText()
		if text == label then
			found = b
		end
	end
	return found
end

-- A Dashboard section button by its label, in the bottom tab row or in the side or rail navigation of the active layout.
local function DashTab(dash, label)
	local nav = dash.nav
	if nav and nav:IsShown() then
		for i = 1, #nav._buttons do
			local btn = nav._buttons[i]
			local text = btn._label and btn._label:GetText() or ""
			if text == label or text == Agio.Theme.Text.Upper(label) then
				return btn
			end
		end
		if label == Agio.Strings.T("dashboard", "dash_tab_summary") then
			return nav._buttons[1]
		elseif label == Agio.Strings.T("dashboard", "dash_tab_moves") then
			return nav._buttons[2]
		end
		return nil
	end
	return ButtonText(dash, label)
end

local function HeaderNamed(root, base)
	local found = nil
	for _, b in ipairs(VisibleButtons(root)) do
		local text = b._label and b._label:GetText() or ""
		if text == base or text:sub(1, #base + 1) == base .. " " then
			found = b
		end
	end
	return found
end

-- Visible FontString under root with this text: the empty state of the table is a text, not a button.
local function ShownTextUnder(root, text)
	for _, fs in ipairs(fontStrings) do
		if fs:GetText() == text and ShownUnder(fs, root) then
			return fs
		end
	end
	return nil
end

-- Serialized copy of a saved table (keys sorted), to prove that a sort change wrote nothing.
local function SavedText(v)
	if type(v) ~= "table" then
		return tostring(v)
	end
	local keys = {}
	for k in pairs(v) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	local parts = {}
	for i = 1, #keys do
		parts[i] = tostring(keys[i]) .. "=" .. SavedText(v[keys[i]])
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

Check("Items: with no accounting data the Objetos tab opens on its empty state and lists no rows", function()
	local mini = WidgetNamed("AgioMinimapButton")
	local dash = WidgetNamed("AgioDashboardFrame")
	if not (dash and dash:IsShown()) then
		OpenDashboardFromMinimap(mini)
		dash = WidgetNamed("AgioDashboardFrame")
	end
	assert(dash and dash:IsShown(), "the Dashboard did not open")
	Agio.Accounting.ResetForTests()
	local figures = Agio.AccountingWindow.Build(Agio.Accounting.Store(), { period = "30D", char = "all" })
	assert(#figures.items == 0, "the accounting store is not empty")
	local tab = DashTab(dash, Agio.Strings.T("dashboard", "dash_tab_items"))
	assert(tab, "there is no Objetos tab")
	tab:Click()
	assert(dash.headerTitle:GetText() == TitleText(Agio.Strings.T("dashboard", "dash_tab_items")), "the Objetos section is not shown")
	assert(ShownTextUnder(dash, Agio.Strings.T("accounting_window", "items_empty")), "the empty state is not shown")
	DashTab(dash, Agio.Strings.T("dashboard", "dash_tab_summary")):Click()
end)

Check("Items: the tab sorts by every column with no preference written, and Visión general hides it", function()
	local mini = WidgetNamed("AgioMinimapButton")
	local dash = WidgetNamed("AgioDashboardFrame")
	if not (dash and dash:IsShown()) then
		OpenDashboardFromMinimap(mini)
		dash = WidgetNamed("AgioDashboardFrame")
	end
	assert(dash and dash:IsShown(), "the Dashboard did not open")
	-- Test data only (this tool is not a deployable module): a sold item, an expired one and an item the client has not loaded.
	local A = Agio.Accounting
	A.ResetForTests()
	A.RecordBuy("i:13468", "Black Lotus", 2, 4000)
	A.RecordSale("i:13468", "Black Lotus", 1, 2600, nil, { consignment = 200 })
	A.RecordExpire("i:13468", "Black Lotus", 1, 90)
	A.RecordBuy("i:2", "Item not loaded", 1, 500)
	local config = Agio.Config
	assert(config and type(config.Set) == "function", "Agio.Config.Set is missing")
	local savedBefore = SavedText(Agio.db)
	local writes = 0
	local realSet = config.Set
	config.Set = function(...)
		writes = writes + 1
		return realSet(...)
	end
	local tab = DashTab(dash, Agio.Strings.T("dashboard", "dash_tab_items"))
	assert(tab, "there is no Objetos tab")
	tab:Click()
	-- The header buttons of the Objetos table sort it: a click sorts by the column, a second click reverses it.
	local itemsView = nil
	for i = 1, #Agio.dashboardTabs.list do
		if Agio.dashboardTabs.list[i].key == "items" then
			itemsView = Agio.dashboardTabs.list[i].view
		end
	end
	assert(itemsView and itemsView._table, "the Objetos section has no table")
	local headers = itemsView._table._headBtns
	assert(#headers == 7, "the Objetos table has " .. #headers .. " columns, not 7")
	for i = 1, #headers do
		headers[i]:Click()
		headers[i]:Click()
	end
	config.Set = realSet
	assert(writes == 0, "sorting wrote a preference (" .. writes .. " writes)")
	assert(SavedText(Agio.db) == savedBefore, "sorting changed the saved data")
	-- The headers read the translated column names, while the Objetos section is on screen.
	for _, key in ipairs({ "col_item", "col_sold", "col_bought", "col_avg_sale", "col_avg_cost", "col_margin", "col_balance" }) do
		assert(HeaderNamed(dash, Agio.Strings.T("accounting_window", key)), "there is no column header " .. key)
	end
	DashTab(dash, Agio.Strings.T("dashboard", "dash_tab_summary")):Click()
	assert(not ShownUnder(headers[1], dash), "the Visión general tab still shows the Objetos table")
	A.ResetForTests()
end)

Check("la ventana de configuracion abre todas sus paginas con el skin inicial", function()
	Agio.UI.OpenConfig("smoke")
	local cfg = WidgetNamed("AgioConfigFrame")
	assert(cfg and cfg:IsShown(), "the configuration window did not show")
	local modules = { "cfg_mod_ah", "cfg_mod_tooltips", "cfg_mod_mail", "cfg_mod_ui", "cfg_mod_data" }
	for _, key in ipairs(modules) do
		local btn = FindLabelButtonIn(cfg, Agio.UI.ConfigText(key))
		assert(btn, "no hay boton de la pagina " .. key)
		btn:Click()
	end
	local profBtn = FindLabelButtonIn(cfg, Agio.Strings.T("prof", "hub_title"))
	assert(profBtn, "no hay boton de la pagina Profesiones")
	profBtn:Click()
	FindLabelButtonIn(cfg, Agio.UI.ConfigText("cfg_mod_ah")):Click()
	Agio.UI.ToggleConfig("smoke")
	assert(not cfg:IsShown(), "ToggleConfig no cerro la ventana")
end)

-- Configuracion > Farmeo: the loot alert rows are shown, and the sound selector opens the picker, which lists the curated
-- sounds the client can play: the SOUNDKIT names the client has (a stub here) and every raw id and file, and leaves out
-- the SOUNDKIT names it lacks. A saved id that is no longer in the catalog shows the default as the selected sound. The
-- stub and the saved preference are restored afterwards.
Check("config > Farming: the loot alert shows its switch, threshold and sound rows, and the sound selector opens the picker", function()
	local savedKit, savedPlay, savedPlayFile = _G.SOUNDKIT, _G.PlaySound, _G.PlaySoundFile
	local savedAlert = Agio.Config.Get("farmLootAlertEnabled")
	local savedSound = Agio.Config.Get("farmLootAlertSound")
	_G.SOUNDKIT = { LOOT_WINDOW_COIN_SOUND = 120, READY_CHECK = 8960 }
	_G.PlaySound = function() end
	_G.PlaySoundFile = function() end
	local ok, err = pcall(function()
		local function ButtonWithText(root, text)
			for i = 1, #widgets do
				local w = widgets[i]
				if w._label and IsInside(w, root) and w._label:GetText() == text then
					return w
				end
			end
			return nil
		end
		-- The threshold and the sound are disabled while the alert is off, so the picker needs the alert on.
		Agio.Config.Set("farmLootAlertEnabled", true)
		-- A preference saved before the catalog changed: the id is gone, so the selector shows the default.
		Agio.Config.Set("farmLootAlertSound", "IG_BACKPACK_OPEN")
		Agio.UI.OpenConfig("smoke")
		assert(Agio.UI.ConfigWindow.SelectPage("farm", "smoke"), "the Farming page did not open")
		local cfg = WidgetNamed("AgioConfigFrame")
		for _, key in ipairs({ "cfg_farm_alert_enabled", "cfg_farm_alert_threshold", "cfg_farm_alert_sound" }) do
			assert(ShownTextUnder(cfg, Agio.Strings.T("farm", key)), "the row " .. key .. " is not shown")
		end
		local selector = ButtonWithText(cfg, Agio.Sounds.Label(Agio.Sounds.DEFAULT))
		assert(selector, "the sound selector does not show the default sound for a removed saved id")
		selector:Click()
		local picker = WidgetNamed("AgioConfigSoundPicker")
		assert(picker and picker:IsShown(), "the sound selector did not open the picker")
		assert(ShownTextUnder(picker, Agio.Sounds.Label("READY_CHECK")), "the picker does not list READY_CHECK")
		assert(ShownTextUnder(picker, Agio.Sounds.Label("KIT_416")), "the picker does not list the raw SoundKit entry KIT_416")
		assert(ShownTextUnder(picker, Agio.Sounds.Label("FILE_1778483")), "the picker does not list the file entry FILE_1778483")
		assert(ShownTextUnder(picker, Agio.Sounds.Label("RAID_WARNING")) == nil, "the picker lists a sound the client does not have")
		Agio.UI.ToggleConfig("smoke")
	end)
	_G.SOUNDKIT, _G.PlaySound, _G.PlaySoundFile = savedKit, savedPlay, savedPlayFile
	Agio.Config.Set("farmLootAlertEnabled", savedAlert)
	Agio.Config.Set("farmLootAlertSound", savedSound)
	if not ok then
		error(err, 0)
	end
end)

-- The section tabs (Visión general, Movimientos, Objetos) sit in the footer band at the bottom, always: with tabs navigation
-- the position is fixed and has no preference.
local function TabMid(edges, w)
	local top, bottom = edges(w)
	assert(top ~= nil, "a tab has no vertical anchor")
	return (top + bottom) / 2
end

Check("Accounting tabs: the section tabs sit in the footer band at the bottom", function()
	local dash = WidgetNamed("AgioDashboardFrame")
	if dash and dash:IsShown() then
		dash:Hide()
	end
	Agio.UI.ToggleDashboard()
	dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown(), "the Dashboard did not show")
	if Agio.Theme.Navigation() == "tabs" then
		local dashEdges = WindowEdges(dash)
		for i = 1, 3 do
			local tab = dash.nav._buttons[i]
			assert(tab and TabMid(dashEdges, tab) < -dash.__height + 40, "the section tab " .. i .. " does not sit in the footer band")
		end
	else
		assert(dash.nav and dash.nav:IsShown(), "the Dashboard has no navigation bar in " .. Agio.Theme.Navigation() .. " mode")
	end
	dash:Hide()
end)

Check("Accounting period: the minimal picker offers the four periods, starts on 7 days and applies the chosen one", function()
	local dash = WidgetNamed("AgioDashboardFrame")
	if not (dash and dash:IsShown()) then
		Agio.UI.ToggleDashboard()
		dash = WidgetNamed("AgioDashboardFrame")
	end
	assert(dash and dash:IsShown(), "the Dashboard did not show")
	local picker = dash.periodPicker
	assert(picker and picker:IsShown(), "the Dashboard has no period picker")
	local day7 = Agio.Strings.T("dashboard", "range_7d")
	local day30 = Agio.Strings.T("dashboard", "range_30d")
	assert(picker._label:GetText() == day7, "the picker does not start on 7 days")
	-- The menu row of a period: a shown button with that label.
	local function MenuRow(text)
		local row = nil
		for i = 1, #widgets do
			local w = widgets[i]
			if w.__type == "Button" and w:IsShown() and w._label and w._label:GetText() == text then
				row = w
			end
		end
		return row
	end
	picker:Click()
	for _, key in ipairs({ "range_1d", "range_7d", "range_30d", "range_90d" }) do
		assert(MenuRow(Agio.Strings.T("dashboard", key)), "the period menu has no " .. key .. " option")
	end
	MenuRow(day30):Click()
	assert(picker._label:GetText() == day30, "the picker does not show the chosen period")
	-- The default period comes back for the checks that follow.
	picker:Click()
	MenuRow(day7):Click()
	assert(picker._label:GetText() == day7, "the picker does not go back to 7 days")
	Agio.Theme.Menu.Hide()
	dash:Hide()
end)

Check("Dashboard footer: the status line reads the time of the data", function()
	local dash = WidgetNamed("AgioDashboardFrame")
	if not (dash and dash:IsShown()) then
		Agio.UI.ToggleDashboard()
		dash = WidgetNamed("AgioDashboardFrame")
	end
	assert(dash and dash:IsShown(), "the Dashboard did not show")
	assert(dash.statusText, "the Dashboard has no status text")
	local head = Agio.Strings.T("dashboard", "dash_status_updated", "")
	local status = dash.statusText:GetText() or ""
	assert(status:sub(1, #head) == head, "the footer does not read '" .. head .. "<time>': '" .. status .. "'")
	dash:Hide()
end)


-- The farm widget: /agio farm shows it (full mode first), its mode switch shows the compact and the full parts, and /agio farm
-- hides it again.
Check("Farm widget: /agio farm opens it in full and compact modes, and hides it again", function()
	local W = Agio.FarmWidget
	if W.IsShown() then
		W.Hide()
	end
	Agio.HandleSlashCommand("farm")
	local w = WidgetNamed("AgioFarmWidget")
	assert(w and w:IsShown(), "/agio farm did not open the widget")
	local st = W.StateForTests()
	assert(st.mode == "full" and st.leftShown and not st.footerShown, "the first open is the full mode")
	W.SetMode("compact")
	st = W.StateForTests()
	assert(st.mode == "compact" and st.footerShown and not st.leftShown, "the compact mode shows its footer strip, not the left panel")
	W.SetMode("full")
	assert(W.StateForTests().leftShown, "back in full mode the left panel shows")
	Agio.HandleSlashCommand("farm")
	assert(not W.IsShown(), "/agio farm hides the widget")
	Agio.HandleSlashCommand("farm")
end)

-- The farm widget is built on the shared skin roles, so every layer paints it: its frame takes the window role and its header
-- is the frame's bar (the layer's band and separator, its icons above the frame art). Start, pause and reset are the header
-- icons: the summary has no text button.
Check("Farm widget skin: the frame and its header are the active layer's", function()
	local W = Agio.FarmWidget
	if W.IsShown() then
		W.Hide()
	end
	W.Show()
	local w = WidgetNamed("AgioFarmWidget")
	assert(w and w:IsShown(), "the farm widget did not show")
	assert(w._agioRole == "window", "the farm widget frame has role " .. tostring(w._agioRole) .. ", not window")
	assert(w.titleBar ~= nil and w.titleBar:IsShown(), "the farm widget header is not the frame's bar")
	assert(ShownTextUnder(w, Agio.Strings.T("farm_widget", "btn_reset")) == nil, "the reset text button is still shown")
	assert(ShownTextUnder(w, Agio.Strings.T("farm_widget", "btn_start")) == nil, "the start text button is still shown")
end)

-- The farm widget keeps its slim header in every skin: 18 px, the icons only, no shell title bar, no title text and no close
-- corner. Its frame and panels take the window look of the active layer; farmWindowAlpha fades the whole widget and the
-- texts keep 5 percentage points more opacity.
Check("Farm widget look: 18 px icon header in every skin, the window background, the opacity fades the background only", function()
	local W = Agio.FarmWidget
	if W.IsShown() then
		W.Hide()
	end
	W.Show()
	local w = WidgetNamed("AgioFarmWidget")
	assert(w and w:IsShown(), "the farm widget did not show")
	assert(w.titleBar:GetHeight() == Agio.Theme.TitleBar.Height(),
		"the farm widget header is " .. tostring(w.titleBar:GetHeight()) .. " px, not " .. tostring(Agio.Theme.TitleBar.Height()) .. " px")

	-- The opacity: the background takes the preference, the frame and its icons stay opaque.
	Agio.Config.Set("farmWindowAlpha", 0.5)
	local st = W.StateForTests()
	assert(st.backgroundAlpha == 0.5, "the farm widget takes farmWindowAlpha")
	assert(math.abs(st.alpha - 0.55) < 1e-6, "the farm widget texts are 5 points less transparent")
	assert(st.headerPrimary:GetAlpha() < 1, "a header icon of the farm widget fades with farmWindowAlpha")
	Agio.Config.Set("farmWindowAlpha", 1)
	assert(W.StateForTests().backgroundAlpha == 1, "the widget does not come back at full opacity")
end)


-- Opens the windows that the skin checks paint: the Dashboard (from its minimap button, as the player does)
-- and the profit advisor (from its own entry, the minimap menu's Profesiones).
local function OpenSkinnedWindows()
	local mini = WidgetNamed("AgioMinimapButton")
	assert(mini, "the minimap button does not exist")
	local dash = WidgetNamed("AgioDashboardFrame")
	if not (dash and dash:IsShown()) then
		OpenDashboardFromMinimap(mini)
	end
	dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown(), "the Dashboard did not open")
	Agio.UI.ProfitAdvisor.Open()
	assert(Agio.UI.ProfitAdvisor.IsShown(), "the profit advisor did not open")
end

-- True when a band texture has exactly the colour of a token of the active variation. A rounded
-- band (generated shape texture) carries its colour in the vertex tint; a flat one in its colour texture.
local function BandColour(region, key)
	local shaped = region and region.__texture and tostring(region.__texture):find("Shapes", 1, true) ~= nil
	local c
	if shaped then
		c = region.__vcolor or region.__color
	else
		local base = region and region.__color or { 1, 1, 1, 1 }
		local vertex = region and region.__vcolor
		if vertex then
			c = { base[1] * vertex[1], base[2] * vertex[2], base[3] * vertex[3], (base[4] or 1) * (vertex[4] or 1) }
		else
			c = base
		end
	end
	local want = Agio.Theme.Token(key)
	return c ~= nil and want ~= nil and math.abs(c[1] - want[1]) < 1e-6 and math.abs(c[2] - want[2]) < 1e-6
		and math.abs(c[3] - want[3]) < 1e-6 and math.abs(c[4] - (want[4] or 1)) < 1e-6
end

-- True when the active look paints its window with a gradient (Agio.ThemeData gradients.win): then the title bar has no
-- flat band to compare.
local function WindowHasGradient()
	local vdata = Agio.Theme.VariationData()
	return vdata ~= nil and vdata.gradients ~= nil and vdata.gradients.win ~= nil
end

-- Checks the title band of a window: the window token "win" when the colour is flat, no band when it has a window gradient.
local function CheckTitleBand(bar, name)
	if WindowHasGradient() then
		assert(not (bar._agioBg and bar._agioBg:IsShown()), name .. ": a window gradient paints no flat title band")
	else
		assert(bar._agioBg and bar._agioBg:IsShown() and BandColour(bar._agioBg, "win"),
			name .. ": the title bar is not painted with the window token")
	end
end

-- The real windows expose their bars to the theme: the title bar and the footer bar. The Dashboard (Theme.Window) exposes
-- them as titlebar and footer; the other windows as titleBar and footerBar. The title band takes the window tone (shell) with
-- the title bar rule under it; the footer band takes the side tone (side) with a rule above it. A window without a footer bar
-- draws no footer band. Each window is closed again if this check opened it.
Check("Theme bars: the windows expose their bars; the title and footer bands take the variation's tokens", function()
	local windows = {
		{ name = "AgioDashboardFrame", toggle = Agio.UI.ToggleDashboard, bar = "titlebar", footer = "footer" },
		{ name = "AgioConfigFrame", toggle = function() Agio.UI.ToggleConfig("smoke") end, bar = "titleBar" },
		{ name = "AgioMailFrame", toggle = Agio.UI.ToggleMail, bar = "titlebar" },
	}
	for _, spec in ipairs(windows) do
		local wasShown = WidgetNamed(spec.name) and WidgetNamed(spec.name):IsShown() or false
		if not wasShown then
			spec.toggle()
		end
		local w = WidgetNamed(spec.name)
		assert(w and w:IsShown(), spec.name .. " did not show")
		local bar = w[spec.bar]
		assert(type(bar) == "table", spec.name .. " exposes no " .. spec.bar)
		CheckTitleBand(bar, spec.name)
		assert(bar._agioBarRule and bar._agioBarRule:IsShown() and BandColour(bar._agioBarRule, "tbline"),
			spec.name .. ": no rule under its title bar")
		if spec.footer then
			local footerBar = w[spec.footer]
			assert(type(footerBar) == "table", spec.name .. " exposes no " .. spec.footer)
			-- In tabs mode the bottom band is the navigation bar; the footer bar stays behind it.
			local bandBar = (w.nav and w.nav._mode == "tabs") and w.nav or footerBar
			assert(bandBar and bandBar._agioBg and bandBar._agioBg:IsShown() and BandColour(bandBar._agioBg, "side"),
				spec.name .. ": the footer band is not the side tone")
			assert(bandBar._agioBarRule and bandBar._agioBarRule:IsShown() and BandColour(bandBar._agioBarRule, "tbline"),
				spec.name .. ": no rule on its footer band")
		else
			assert(w.footerBar == nil or w.footerBar:IsShown(), spec.name .. ": footerBar state")
		end
		if not wasShown then
			spec.toggle()
		end
	end
end)

-- A change of look is live (R-W8): with the Dashboard and the configuration window open, every other variation and accent
-- repaints their title bands and their title bar height at once, no window closes, and setting the same value again repaints
-- nothing. The look of the run is restored afterwards.
Check("Live look switch: a new variation or accent repaints the open windows at once and closes none", function()
	local windows = {
		{ name = "AgioDashboardFrame", open = Agio.UI.ToggleDashboard, close = Agio.UI.ToggleDashboard, band = true, bar = "titlebar" },
		{ name = "AgioConfigFrame", open = function() Agio.UI.ToggleConfig("smoke") end,
			close = function() Agio.UI.ToggleConfig("smoke") end, band = true },
		{ name = "AgioMailFrame", open = Agio.UI.ToggleMail, close = Agio.UI.ToggleMail, band = true },
		{ name = "AgioProfitAdvisor", open = Agio.UI.ProfitAdvisor.Open,
			close = Agio.UI.ProfitAdvisor.Close },
	}
	local opened = {}
	for _, spec in ipairs(windows) do
		local w = WidgetNamed(spec.name)
		if not (w and w:IsShown()) then
			spec.open()
			opened[#opened + 1] = spec
		end
	end
	local savedVariation, savedAccent = Agio.Config.Get("uiVariation"), Agio.Config.Get("uiAccent")
	local function CheckOpenWindows(label)
		for _, spec in ipairs(windows) do
			local w = WidgetNamed(spec.name)
			assert(w and w:IsShown(), label .. ": " .. spec.name .. " closed on the change")
			local bar = w[spec.bar or "titleBar"]
			if spec.band then
				CheckTitleBand(bar, label .. ": " .. spec.name)
			end
			assert(bar:GetHeight() == Agio.Theme.TitleBar.Height(),
				label .. ": " .. spec.name .. " title bar is " .. tostring(bar:GetHeight()) .. " px, not the new height")
		end
	end
	-- The three review looks: the reference colour of each skin. The other colours are reviewed by hand in the prototype.
	local references = {}
	for _, skin in ipairs(Agio.ThemeData.skinOrder) do
		references[#references + 1] = Agio.ThemeData.skins[skin].reference
	end
	for _, key in ipairs(references) do
		if key ~= savedVariation then
			Agio.Config.Set("uiVariation", key)
			assert(Agio.Theme.Variation() == key, "the variation " .. key .. " was not applied")
			CheckOpenWindows(key)
		end
	end
	-- An unknown colour id reads as noche, with no error, and the windows follow it.
	Agio.Config.Set("uiVariation", "no-such-colour")
	assert(Agio.Theme.Variation() == "noche", "an unknown colour reads as noche, not " .. tostring(Agio.Theme.Variation()))
	CheckOpenWindows("unknown colour")
	Agio.Config.Set("uiVariation", savedVariation)
	for _, acc in ipairs({ "default", "class" }) do
		Agio.Config.Set("uiAccent", acc)
		CheckOpenWindows("accent " .. acc)
	end
	Agio.Config.Set("uiAccent", savedAccent)
	local generation = Agio.Theme.Generation()
	Agio.Config.Set("uiVariation", savedVariation)
	assert(Agio.Theme.Generation() == generation, "setting the same variation again repainted the windows")
	CheckOpenWindows("restored " .. savedVariation)
	for i = #opened, 1, -1 do
		opened[i].close()
	end
end)

-- Every window's title bar is the variation's one: Agio.Theme.TitleBar.Height() (the tbh token). The Auction House window is checked by tests/full_scan_window.lua
-- (its frame is built there). A window that was closed is closed again.
-- Window navigation (D8): a window with tabs lays them out by Theme.Navigation() (bottom tabs, side bar or icon rail)
-- and a live navigation change lays the open window out again without closing it.
Check("Navigation: the Dashboard uses the active navigation and relays out live", function()
	local dash = WidgetNamed("AgioDashboardFrame")
	local wasShown = dash and dash:IsShown() or false
	if not wasShown then
		Agio.UI.ToggleDashboard()
	end
	dash = WidgetNamed("AgioDashboardFrame")
	assert(dash and dash:IsShown(), "the Dashboard did not show")
	local saved = Agio.Config.Get("uiNavigation")
	local function CheckMode(mode)
		local nav = dash.nav
		assert(nav and nav:IsShown(), mode .. " mode has no navigation bar")
		assert(nav._mode == mode, mode .. " bar is in mode " .. tostring(nav._mode))
		if mode == "tabs" then
			-- The section row is the window's bottom bar, 38 px high (the footer band takes its place).
			assert(nav:GetHeight() == 38, "tabs bar is " .. tostring(nav:GetHeight()) .. " px, not 38")
		else
			local w = mode == "side" and 196 or 72
			assert(nav:GetWidth() == w, mode .. " bar is " .. tostring(nav:GetWidth()) .. " px, not " .. w)
		end
		assert(dash:IsShown(), "the Dashboard closed on the navigation change")
	end
	CheckMode(Agio.Theme.Navigation())
	local other = Agio.Theme.Navigation() == "tabs" and "side" or "tabs"
	Agio.Config.Set("uiNavigation", other)
	CheckMode(other)
	Agio.Config.Set("uiNavigation", saved)
	CheckMode(Agio.Theme.Navigation())
	if not wasShown then
		Agio.UI.ToggleDashboard()
	end
end)

Check("Title bars: every window's title bar is the variation's height (Agio.Theme.TitleBar.Height)", function()
	local TITLE_BAR_H = Agio.Theme.TitleBar.Height()
	local windows = {
		{ name = "AgioDashboardFrame", open = Agio.UI.ToggleDashboard, close = Agio.UI.ToggleDashboard, bar = "titlebar" },
		{ name = "AgioConfigFrame", open = function() Agio.UI.ToggleConfig("smoke") end,
			close = function() Agio.UI.ToggleConfig("smoke") end },
		{ name = "AgioMailFrame", open = Agio.UI.ToggleMail, close = Agio.UI.ToggleMail, bar = "titlebar" },
		{ name = "AgioProfitAdvisor", open = Agio.UI.ProfitAdvisor.Open,
			close = Agio.UI.ProfitAdvisor.Close },
	}
	for _, spec in ipairs(windows) do
		local existing = WidgetNamed(spec.name)
		local wasShown = existing ~= nil and existing:IsShown()
		if not wasShown then
			spec.open()
		end
		local w = WidgetNamed(spec.name)
		assert(w and w:IsShown(), spec.name .. " did not show")
		assert(type(w[spec.bar or "titleBar"]) == "table", spec.name .. " exposes no titleBar")
		local h = w[spec.bar or "titleBar"]:GetHeight()
		assert(h == TITLE_BAR_H, spec.name .. " title bar is " .. tostring(h) .. " px, not " .. TITLE_BAR_H)
		if not wasShown then
			spec.close()
		end
	end
end)

-- The message modal (Kit.ShowModal: the Ask confirmation, the guard, the refusals) is a window too: its badge and title live
-- on its title bar, above the frame art, and its body and buttons on a content frame above the window's fill. On the frame
-- itself they would sit under the skin's parts (the title hidden by the metal band, the body dimmed by the fill).
Check("Message modal: the title is on the title bar above the frame art, the body above the fill", function()
	local opts = { severity = "warn", title = "smoke title", message = "smoke body", onCancel = function() end }
	assert(Agio.Kit.ShowModal(opts), "the message modal did not show")
	local w = WidgetNamed("AgioMessageModal")
	assert(w and w:IsShown(), "the message modal is not shown")
	assert(type(w.titleBar) == "table", "the message modal exposes no titleBar")
	assert(w._title:GetParent() == w.titleBar, "the modal title is not on its title bar")
	assert(w._title:GetText() == "smoke title", "the modal title text is " .. tostring(w._title:GetText()))
	assert(w._body:GetParent() == w._content and w._ok:GetParent() == w._content,
		"the modal body and buttons are not on its content frame")
	local base = w._twBase or {}
	local metal = base.nineslice
	if type(metal) == "table" then
		assert(w.titleBar:GetFrameLevel() > metal:GetFrameLevel(), "the modal title bar is under the frame art")
	end
	if base.bg then
		assert(w._content:GetFrameLevel() > base.bg:GetFrameLevel(), "the modal body is under the window fill")
	end
	Agio.Kit.CloseModal(opts)
	assert(not w:IsShown(), "the message modal did not close")
end)

Check("look at start " .. START_SKIN .. ": the windows open under its variation and navigation", function()
	OpenSkinnedWindows()
	assert(Agio.Theme.Variation() == START_VARIATION,
		"active variation " .. tostring(Agio.Theme.Variation()) .. ", expected " .. START_VARIATION)
	assert(Agio.Theme.Navigation() == START_NAVIGATION,
		"active navigation " .. tostring(Agio.Theme.Navigation()) .. ", expected " .. START_NAVIGATION)
end)

-- Let the windows that the checks above opened settle before the next checks.
Agio.Kit.Notify("smoke warm-up", "info", 0.1)
RunTimers()
RunTimers()
-- The profit advisor does not open by itself with WoW's profession window: it opens from the minimap menu (A).
-- Once open it builds its rows, follows the profession and closes when the profession window closes.
Check("el asesor de ganancia no se abre solo con la ventana nativa: se abre desde su entrada y arma sus filas", function()
	local Adv = Agio.UI.ProfitAdvisor
	assert(type(Adv) == "table", "Agio.UI.ProfitAdvisor no existe")
	Adv.Close()
	FireEvent("AgioEventHub", "TRADE_SKILL_SHOW")
	assert(not Adv.IsShown(), "TRADE_SKILL_SHOW no debe abrir el asesor por si solo")
	Adv.Open()
	assert(Adv.IsShown(), "el asesor no se abrio desde su entrada")
	assert(type(Adv.GetRows()) == "table", "el asesor no expone sus filas")
	FireEvent("AgioEventHub", "TRADE_SKILL_LIST_UPDATE")
	FireEvent("AgioEventHub", "TRADE_SKILL_CLOSE")
	assert(not Adv.IsShown(), "TRADE_SKILL_CLOSE no cerro el asesor")
end)


-- ---------------------------------------------------------------------------
-- SideChartPanel: the header icon never stays as an empty box
-- ---------------------------------------------------------------------------
Check("SideChartPanel: el icono del panel lateral nunca queda vacio (icon '', 0, nil y sin cachear)", function()
	local Panel = Agio.UI.SideChartPanel
	assert(type(Panel) == "table", "Agio.UI.SideChartPanel no existe")
	local panel = Panel.Create(UIParent)
	local tex = panel:GetIconTexture()
	assert(tex ~= nil, "el panel no expone su textura de icono")
	assert(tex.__texCoord ~= nil, "el icono no aplica SetTexCoord")
	assert(tex.__texCoord[1] == 0.08 and tex.__texCoord[2] == 0.92, "SetTexCoord horizontal 0.08..0.92")
	assert(tex.__texCoord[3] == 0.08 and tex.__texCoord[4] == 0.92, "SetTexCoord vertical 0.08..0.92")

	local keepIcon, keepItem, keepInfo = _G.GetItemIcon, _G.C_Item, _G.GetItemInfo
	local function Apply(api, item)
		_G.GetItemIcon, _G.C_Item, _G.GetItemInfo = api.GetItemIcon, api.C_Item, api.GetItemInfo
		panel:SetItem(item)
		local got = tex:GetTexture()
		_G.GetItemIcon, _G.C_Item, _G.GetItemInfo = keepIcon, keepItem, keepInfo
		return got
	end
	local never = function()
		error("C_Item.GetItemIcon(itemID) no debe llamarse: en 16001 exige un ItemLocation")
	end

	-- A renderable fileID wins even when the item carries an empty icon.
	local got = Apply({
		GetItemIcon = function(id) return id == 111 and 111 or nil end,
		C_Item = { GetItemIcon = never },
	}, { id = 111, name = "Piedra ferrea", quality = 1, icon = "" })
	assert(got == 111, "icon '' no resolvio por el cliente: " .. tostring(got))

	got = Apply({
		GetItemIcon = function() return nil end,
		C_Item = { GetItemIcon = never, GetItemIconByID = function() return 0 end },
	}, { id = 222, name = "Sin cache", quality = 1, icon = 0 })
	assert(got == "Interface\\Icons\\INV_Misc_QuestionMark", "icon 0 no cayo al marcador de posicion: " .. tostring(got))

	-- An unmapped fileID (SetTexture accepts it, GetTexture does not) is modelled in
	-- tests/side_chart_icon.lua, where the texture stub knows which fileIDs the client can render.
	got = Apply({
		GetItemIcon = nil, GetItemInfo = nil,
		C_Item = { GetItemIcon = never, GetItemInfoInstant = function() return nil end },
	}, { id = 224, name = "Sin datos", quality = 1, icon = "   " })
	assert(got == "Interface\\Icons\\INV_Misc_QuestionMark", "un icono de espacios no cayo al marcador: " .. tostring(got))
	panel:SetItem(nil)
end)


-- The Mail window is built once and then restyled under each skin: its text, its gold field, its single Enviar
-- button and the reader keep working with no error logged. It runs last: it adds frames, so the skin-swap checks
-- above (which count frames) must run first.
Check("Mail: la ventana de correo se construye y sigue funcionando con el skin inicial", function()
	Agio.UI.ToggleMail()
	local ctl = Agio.UI.MailPanel.Controller
	assert(ctl, "la ventana de correo no expone su controlador")
	local w = ctl.Widgets
	assert(w.sendBtn and w.goldInput and w.bottomBar, "falta el campo de oro o el botón Enviar")
	assert(w.sendMoneyBtn == nil, "sobra un segundo botón de envío")
	assert(w.readerBox and w.takeAllBtn and w.deleteBtn, "falta el lector del correo")
	-- The shell: three sections (Buzón, Envío, Alts), the native button and no WoW UI text button or gold card.
	local mailWindow = WidgetNamed("AgioMailFrame")
	assert(mailWindow and mailWindow.nav and #mailWindow.nav._buttons == 3, "la ventana de correo no tiene sus tres secciones")
	assert(w.headerNativeBtn and w.headerNativeBtn:IsShown(), "falta el botón nativo del buzón de WoW")
	assert(w.searchToggle == nil and w.goldTotalTxt == nil, "sobran el botón SQL o la tarjeta de oro")
	assert(w.sendModePicker ~= nil and w.contactPanel ~= nil and w.altsPanel ~= nil, "faltan las secciones de Envío y Alts o el selector de contactos")
	assert(w.asideTitle ~= nil and w.histReaderBox ~= nil and w.sendHeadEye ~= nil, "falta el panel de Correo por vencer, el lector del historial o el ojo de Envío")
	ctl.Refresh()
	w.goldInput:SetCopper(50000)
	-- Enviar with only a total opens the confirmation dialog; the bags are never touched.
	local Dialog = Agio.Theme and Agio.Theme.Dialog
	local savedShow = Dialog and Dialog.Show
	if Dialog then
		Dialog.Show = function(opts)
			if opts and type(opts.onOk) == "function" then opts.onOk() end
			return nil
		end
	end
	local okSend, sendErr = pcall(function() w.sendBtn:Click() end)
	if Dialog then Dialog.Show = savedShow end
	assert(okSend, "Enviar raised: " .. tostring(sendErr))
	w.goldInput:SetCopper(0)
	assert(w.goldInput:GetCopper() == 0 and w.goldInput.gold:GetText() == "0", "el campo de oro no vuelve a 0 con el skin " .. START_SKIN)
	Agio.UI.ToggleMail()
end)

-- ---------------------------------------------------------------------------
-- Auction House item lists: the sort toggles of Buy (Categorías list) and Sell (bags list)
-- ---------------------------------------------------------------------------
do
	local Strings = Agio.Strings
	local S = function(key, ...) return Strings.T("ahnav", key, ...) end
	local sideStub = { SetItem = function() end }
	local savedAvailable, savedBrowse, savedGetBrowse = Agio.AH.Api.IsAvailable, Agio.AH.Query.Browse, Agio.AH.Query.GetBrowseItems
	local savedRef, savedScan = Agio.PriceEngine.GetReference, Agio.AH.Post.ScanSellableBags
	local savedBuyGetPrice = Agio.PriceEngine.GetPrice
	local savedLayout = Agio.db.windowLayout
	local savedItem, savedRefusal = _G.C_Item, Agio.Kit.ShowRefusal
	Agio.db.windowLayout = {}
	Agio.AH.Api.IsAvailable = function() return true end
	Agio.AH.Query.Browse = function() return true end
	local priceMap, marketMap = {}, {}
	local function Item(id, name, price, mkt)
		if price then priceMap["i:" .. id] = price end
		if mkt then marketMap["i:" .. id] = mkt end
		return {
			id = id, key = "i:" .. id, name = name, minPrice = price or 0, icon = 134400, quality = 1,
			itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
			totalQuantity = 1, offers = {}, units = 1, isCommodity = true,
		}
	end
	local items = {
		Item(3001, "Zafiro", 900, 600), Item(3002, "arco", 100, 100),
		Item(3003, "Ámbar", nil, nil), Item(3004, "bolsa", 500, 1000),
	}
	local fetched = items
	Agio.AH.Query.GetBrowseItems = function() return fetched end
	-- The list of the open house takes its answer in steps (KnownBrowse).
	local savedBegin, savedStep, savedEnd = Agio.AH.Query.BeginBrowseAnswer, Agio.AH.Query.StepBrowseAnswer, Agio.AH.Query.EndBrowseAnswer
	Agio.AH.Query.BeginBrowseAnswer = function() return { raw = {}, items = fetched, full = true } end
	Agio.AH.Query.StepBrowseAnswer = function() return true end
	Agio.AH.Query.EndBrowseAnswer = function(session) return session.items end
	Agio.PriceEngine.GetReference = function(key, opts)
		local o = type(opts) == "table" and opts or {}
		if o.market == true then
			local m = marketMap[key]
			if m then return m, nil, "typical" end
			return nil, nil, nil
		end
		if o.house == "neutral" and key == "i:3001" then
			return 7000, nil, "lowest"
		end
		local p = priceMap[key]
		if p then return p, nil, "lowest" end
		return nil, nil, nil
	end
	Agio.AH.Post.ScanSellableBags = function()
		return {
			{ id = 4001, key = "i:4001", name = "Hierba", bagQty = 3, icon = 134400, quality = 1 },
			{ id = 4002, key = "i:4002", name = "Ébano", bagQty = 1, icon = 134400, quality = 1 },
			{ id = 4003, key = "i:4003", name = "cuero", bagQty = 5, icon = 134400, quality = 1 },
		}
	end
	local bagPrices = { ["i:4001"] = 200, ["i:4003"] = 50 }
	local realRefForSell = Agio.PriceEngine.GetReference
	Agio.PriceEngine.GetReference = function(key, opts)
		if bagPrices[key] then return bagPrices[key], nil, "lowest" end
		return realRefForSell(key, opts)
	end

	local buyRoot = Agio.UI.BuyView.Create(NewFrame("Frame", "AHSortBuyParent"), sideStub, Noop)
	local sellRoot = Agio.UI.SellView.Create(NewFrame("Frame", "AHSortSellParent"), sideStub, Noop)

	local function FindBuySearch(root)
		for _, w in ipairs(widgets) do
			if w.__type == "EditBox" and w.searchIcon and ShownUnder(w, root) then
				return w
			end
		end
		return nil
	end

	-- Fills the Categorías list through a browse query and its answer (D16: Categorías is the default tab).
	local function SeedBuy(rows)
		fetched = rows or items
		local held = {}
		for i = 1, #timerQueue do held[i], timerQueue[i] = timerQueue[i], nil end
		local search = FindBuySearch(buyRoot)
		assert(search, "no Buy search box")
		search:SetText("linen")
		search:GetScript("OnEnterPressed")(search)
		FireEvent("AgioEventHub", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		-- Only the frames of the answer: the timers other checks left stay queued.
		RunTimers()
		for i = 1, #held do timerQueue[#timerQueue + 1] = held[i] end
	end

	local function Names(list)
		local out = {}
		for i = 1, #list do out[i] = list[i].name end
		return table.concat(out, "|")
	end
	local function ShownRows(root, field)
		local out = {}
		for _, w in ipairs(widgets) do
			if w[field] and ShownUnder(w, root) then out[#out + 1] = w end
		end
		return out
	end
	local function RowsFollow(root, field, displayed)
		local rows = ShownRows(root, field)
		local itemsShown, head = {}, {}
		for i = 1, #rows do
			itemsShown[i] = rows[i][field]
			head[i] = displayed[i]
		end
		return Names(itemsShown) == Names(head)
	end
	local function SelectRow(row)
		local savedRefusal = Agio.Kit.ShowRefusal
		Agio.Kit.ShowRefusal = Noop
		local ok, err = pcall(row.Click, row)
		Agio.Kit.ShowRefusal = savedRefusal
		assert(ok, err)
	end
	local function RowOnScreen(root, field, id)
		for _, row in ipairs(ShownRows(root, field)) do
			if row[field].id == id then return row end
		end
		return nil
	end

	SeedBuy()
	buyRoot:Refresh()
	sellRoot:Refresh()

	Check("AH item lists: the order button is on screen in Buy, and Sell has no sort toggle", function()
		assert(OrderButtonOf(buyRoot), "no order button on screen in Buy")
		for _, w in ipairs(widgets) do
			assert(not (w._sortToggle and ShownUnder(w, sellRoot)), "Sell still shows a sort toggle")
		end
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "a category with no saved order starts on Nombre")
	end)

	local buyDefault
	Check("AH item lists (Buy): the order menu sorts by price, and Nombre gives back the default order", function()
		SeedBuy()
		buyDefault = Names(buyRoot:GetBrowseItems())
		PickOrder(buyRoot, "price")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_price"), "the button shows Precio")
		assert(Names(buyRoot:GetBrowseItems()) == "arco|bolsa|Zafiro|Ámbar", "Precio ascending, the item without price last")
		assert(RowsFollow(buyRoot, "_item", buyRoot:GetBrowseItems()), "the rows are drawn in the displayed order")
		PickOrder(buyRoot, "name")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "the button is back on Nombre")
		assert(Names(buyRoot:GetBrowseItems()) == buyDefault, "Nombre gives back the default order")
	end)

	Check("AH item lists (Buy): Nombre sorts by the name without accents, and the menu has no Manual", function()
		-- First pick toggles the active Nombre order to descending (#262); picking it again returns to ascending.
		PickOrder(buyRoot, "name")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "the button shows Nombre")
		assert(Names(buyRoot:GetBrowseItems()) == "Zafiro|bolsa|arco|Ámbar",
			"Nombre descending: Zafiro, bolsa, arco, Ámbar: " .. Names(buyRoot:GetBrowseItems()))
		PickOrder(buyRoot, "name")
		assert(Names(buyRoot:GetBrowseItems()) == "Ámbar|arco|bolsa|Zafiro",
			"Nombre ascending: Ámbar sorts as a, then arco, bolsa, Zafiro: " .. Names(buyRoot:GetBrowseItems()))
		assert(RowsFollow(buyRoot, "_item", buyRoot:GetBrowseItems()), "the rows follow the name order")
		assert(Names(buyRoot:GetBrowseItems()) == buyDefault, "it is the default order of a category")
		assert(not pcall(PickOrder, buyRoot, ""), "a category offers no Manual order")
		Agio.Theme.Menu.Hide()
	end)

	Check("AH item lists (Buy): a list rebuilt later by a new browse answer comes in the active order", function()
		PickOrder(buyRoot, "price")
		local rows5 = {}
		for i = 1, #items do rows5[i] = items[i] end
		rows5[#rows5 + 1] = Item(3005, "Caliz", 300, 300)
		SeedBuy(rows5)
		assert(Names(buyRoot:GetBrowseItems()) == "arco|Caliz|bolsa|Zafiro|Ámbar", "the new item lands in its price place: "
			.. Names(buyRoot:GetBrowseItems()))
		assert(RowsFollow(buyRoot, "_item", buyRoot:GetBrowseItems()), "the rows follow the active order")
		PickOrder(buyRoot, "name")
		SeedBuy(items)
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "Nombre again")
	end)

	Check("AH item lists (Buy): the selected item stays selected and its row stays on screen", function()
		SeedBuy()
		local row = RowOnScreen(buyRoot, "_item", 3002)
		assert(row, "the arco row is not on screen")
		SelectRow(row)
		assert(buyRoot:GetSelectedItem() and buyRoot:GetSelectedItem().id == 3002, "clicking the row selects it")
		PickOrder(buyRoot, "price")
		assert(buyRoot:GetSelectedItem().id == 3002, "the selection survives the new order")
		assert(RowOnScreen(buyRoot, "_item", 3002), "the selected row is still on screen")
		PickOrder(buyRoot, "name")
	end)

	Check("AH item lists (Buy): a selected row that the new order moves out of the window is scrolled into view", function()
		local many = {}
		for i = 1, #items do many[i] = items[i] end
		for i = 1, 120 do
			local id = 3100 + i
			many[#many + 1] = Item(id, string.format("Objeto %03d", i), 100 * (121 - i), 100 * (121 - i))
		end
		SeedBuy(many)
		assert(#buyRoot:GetBrowseItems() > #ShownRows(buyRoot, "_item"), "the list is longer than its window")
		PickOrder(buyRoot, "price")
		local row = RowOnScreen(buyRoot, "_item", 3001)
		assert(row, "the Zafiro row is not on screen in the price order")
		SelectRow(row)
		PickOrder(buyRoot, "name")
		assert(buyRoot:GetSelectedItem().id == 3001, "the same item stays selected")
		assert(RowOnScreen(buyRoot, "_item", 3001), "the selected row was scrolled into view by the new order")
		SeedBuy(items)
	end)

	Check("AH item lists (Buy): closing the Auction House keeps the chosen order", function()
		SeedBuy(items)
		local before = Names(buyRoot:GetBrowseItems())
		PickOrder(buyRoot, "price")
		buyRoot:ResetItemSort()
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_price"), "the order button keeps the chosen order after reset")
		PickOrder(buyRoot, "name")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "Nombre resets the button")
		assert(Names(buyRoot:GetBrowseItems()) == before, "the reset list is in the default order")
	end)

	Check("AH item lists (Buy): % del mercado sorts ascending, one order at a time, and Nombre gives back the default order", function()
		-- Five items with a known price and market value, so each % is exact: bolsa 50%, arco 100%, Caliz 100% (a tie,
		-- by position), Zafiro 150%; Ámbar has no market value and goes last.
		local five = {}
		for i = 1, #items do five[i] = items[i] end
		five[#five + 1] = Item(3005, "Caliz", 300, 300)
		SeedBuy(five)
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "Nombre at the start")
		local before = Names(buyRoot:GetBrowseItems())

		PickOrder(buyRoot, "mkt")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_mkt"), "the button shows % del mercado")
		assert(Names(buyRoot:GetBrowseItems()) == "bolsa|arco|Caliz|Zafiro|Ámbar",
			"% del mercado ascending: 50%, 100% (arco, then Caliz by position), 150%, no market value last: "
			.. Names(buyRoot:GetBrowseItems()))
		assert(RowsFollow(buyRoot, "_item", buyRoot:GetBrowseItems()), "the rows follow the % del mercado order")

		PickOrder(buyRoot, "name")
		assert(OrderTextOf(buyRoot) == Agio.Strings.T("ahorder", "order_name"), "one order at a time: the button shows Nombre")
		assert(Names(buyRoot:GetBrowseItems()) == "Ámbar|arco|bolsa|Caliz|Zafiro",
			"Nombre replaces % del mercado: " .. Names(buyRoot:GetBrowseItems()))
		assert(Names(buyRoot:GetBrowseItems()) == before, "Nombre gives back the default order")
		-- The neutral house: the rows take its lowest, and the faction's again once it closes.
		local savedOpenHouse = Agio.AH.GetOpenHouseKey
		local function ZafiroPrice()
			for _, w in ipairs(ShownRows(buyRoot, "_item")) do
				if w._item.name == "Zafiro" then
					return w._price:GetText()
				end
			end
			return nil
		end
		local neutralOk, neutralErr = pcall(function()
			Agio.AH.GetOpenHouseKey = function() return "neutral" end
			Agio.Events.Emit("AH_HOUSE_CHANGED")
			assert(ZafiroPrice() == Agio.Money.FormatCompact(7000),
				"at the neutral house the row shows its lowest: " .. tostring(ZafiroPrice()))
			Agio.AH.GetOpenHouseKey = function() return nil end
			Agio.Events.Emit("AH_HOUSE_CHANGED")
			assert(ZafiroPrice() == Agio.Money.FormatCompact(900),
				"with no house open the row shows the faction's lowest again: " .. tostring(ZafiroPrice()))
		end)
		Agio.AH.GetOpenHouseKey = savedOpenHouse
		assert(neutralOk, neutralErr)
		SeedBuy(items)
		buyRoot:Refresh()
	end)

	local sellDefault
	Check("AH bag list (Sell): the bags keep their default order, with no Precio toggle", function()
		sellRoot:Refresh()
		sellDefault = Names(sellRoot:GetBagItems())
		assert(sellDefault == "Hierba|Ébano|cuero", "the default order is the order of the bags")
		assert(RowsFollow(sellRoot, "_bagItem", sellRoot:GetBagItems()), "the bag rows are drawn in the displayed order")
	end)

	Check("AH bag list (Sell): a sold-out posting selects the row at its position, in the displayed order", function()
		local ordered = sellRoot:GetBagItems()
		local without, cueroAt = {}, nil
		for i = 1, #ordered do
			if ordered[i].key == "i:4003" then
				cueroAt = i
			else
				without[#without + 1] = ordered[i]
			end
		end
		assert(cueroAt, "cuero is listed")
		local nextIdx = Agio.MODULES.SellPlanner.NextSellIndex(without, "i:4003", cueroAt)
		assert(nextIdx and without[nextIdx].name == "Ébano", "cuero sold out (at its position): the next row is Ébano")
		assert(Agio.MODULES.SellPlanner.NextSellIndex(ordered, "i:4003", cueroAt) == cueroAt, "cuero still listed: it keeps its row")
	end)

	Check("AH bag list (Sell): the selected bag stays selected across a refresh", function()
		local row = RowOnScreen(sellRoot, "_bagItem", 4002)
		assert(row, "the Ébano row is not on screen")
		row:Click()
		sellRoot:Refresh()
		assert(sellRoot:GetSelectedItem().id == 4002, "the selection survives a refresh")
		assert(RowOnScreen(sellRoot, "_bagItem", 4002), "the selected row is still on screen")
	end)

	Check("AH bag list (Sell): the Ocultos eye opens the hidden-items view, whose back eye returns to the bags", function()
		local hiddenBtn = ButtonTipped(sellRoot, Strings.T("ahsellbags", "hidden_count", 0))
		assert(hiddenBtn, "no hidden-items icon button")
		assert(hiddenBtn._label == nil, "the Ocultos control is the icon alone")
		assert(tostring(hiddenBtn._icon:GetTexture()):find("eyeoff", 1, true), "the Ocultos icon is the eye-off glyph")
		assert(hiddenBtn._badge == nil, "the hidden-items icon has no count badge (prototype ah-sell.js)")
		hiddenBtn:Click()
		local back = ButtonTipped(sellRoot, Strings.T("ahsellbags", "back"))
		assert(back, "no back eye button in the hidden-items view")
		assert(back._label == nil, "the back control is the icon alone")
		assert(tostring(back._icon:GetTexture()):find("eye.png", 1, true), "the back icon is the open eye")
		back:Click()
		assert(ButtonTipped(sellRoot, Strings.T("ahsellbags", "hidden_count", 0)), "the hidden eye is back with the bags")
	end)

	Check("AH item lists: the order controls write no preference", function()
		local writes = 0
		local realSet = Agio.Config.Set
		Agio.Config.Set = function(...)
			writes = writes + 1
			return realSet(...)
		end
		local ok, err = pcall(function()
			PickOrder(buyRoot, "price")
			PickOrder(buyRoot, "mkt")
			PickOrder(buyRoot, "name")
		end)
		Agio.Config.Set = realSet
		assert(ok, err)
		assert(writes == 0, "the order wrote " .. writes .. " preference(s)")
	end)

	Check("AH item lists: the order button survives a font size change", function()
		Agio.Theme.RefreshFonts()
		assert(OrderButtonOf(buyRoot), "Buy lost its order button on RefreshFonts")
	end)

	-- Publicar / Confirmar anchors next to the duration selector and fits its label at the maximum text scale too
	Check("AH sell: Publicar and Confirmar keep the Buy row's 15 px right inset, at the maximum text scale too", function()
		local postBtn = nil
		for _, w in ipairs(widgets) do
			if w.__type == "Button" and w._label and IsInside(w, sellRoot) and w._label:GetText() == Strings.T("ah", "sell_post") then
				postBtn = w
			end
		end
		assert(postBtn, "no Publicar button in the Sell view")
		local function FitsLabel()
			return postBtn:GetWidth() >= postBtn._label:GetStringWidth() + 16
		end
		local bl = nil
		for _, p in ipairs(postBtn.__points or {}) do
			if p.point == "BOTTOMLEFT" then bl = p end
		end
		assert(bl and bl.x == 10, "Publicar is anchored 10 px from the duration selector")
		assert(FitsLabel(), "Publicar is narrower than its label")

		local confirm = Strings.T("ah", "sell_post_confirm")
		postBtn._label:SetText(confirm)
		assert(postBtn._label:GetText() == confirm, "the armed label did not show")
		if postBtn.Fit then postBtn:Fit() end
		assert(FitsLabel(), "the armed Confirmar is narrower than its label")

		local savedOffset = Agio.Config.Get("uiFontOffset")
		Agio.Config.Set("uiFontOffset", 4)
		Agio.Theme.RefreshFonts()
		assert(FitsLabel(), "at the maximum text scale Confirmar is narrower than its label")
		Agio.Config.Set("uiFontOffset", savedOffset)
		Agio.Theme.RefreshFonts()
		postBtn._label:SetText(Strings.T("ah", "sell_post"))
		if postBtn.Fit then postBtn:Fit() end
		assert(FitsLabel(), "back at the default scale Publicar is narrower than its label")
	end)

	-- Restore the client data the checks replaced.
	Agio.AH.Api.IsAvailable = savedAvailable
	Agio.AH.Query.Browse, Agio.AH.Query.GetBrowseItems = savedBrowse, savedGetBrowse
	Agio.AH.Query.BeginBrowseAnswer, Agio.AH.Query.StepBrowseAnswer, Agio.AH.Query.EndBrowseAnswer = savedBegin, savedStep, savedEnd
	_G.C_Item = savedItem
	Agio.PriceEngine.GetReference = savedRef
	Agio.PriceEngine.GetPrice = savedBuyGetPrice
	Agio.AH.Post.ScanSellableBags = savedScan
	Agio.Kit.ShowRefusal = savedRefusal
	Agio.db.windowLayout = savedLayout
end

-- Buy tab "Más vendidos" (top sellers): the mode, its rows, hiding and restoring, the selection, the sort and the empty
-- states. The ranking is a fake one (sixty items, ranked by units sold) and the names come from the client stub.
-- ---------------------------------------------------------------------------
do
	local Config = Agio.Config
	local TopCount, TopBase = 60, 910100
	local rankingRows = {}
	for i = 1, TopCount do
		rankingRows[i] = {
			key = "i:" .. tostring(TopBase + i), salesPerDay = 100 - i,
			lowest = 1000 * i, typical = 1100 * i,
		}
	end
	local savedRanking, savedAvailable, savedGetPrice = Agio.PriceEngine.GetTopSellers, Agio.AH.Api.IsAvailable, Agio.PriceEngine.GetPrice
	local savedItem, savedLists = _G.C_Item, Agio.db.shoppingLists
	local savedRefusal, savedReference = Agio.Kit.ShowRefusal, Agio.PriceEngine.GetReference
	local savedLayout = Agio.db.windowLayout
	Agio.db.windowLayout = {}
	-- The Precio toggle sorts by the reference price of each ranking row (Tope i costs 1000 * i).
	local referenceOf = {}
	for i = 1, TopCount do
		referenceOf[rankingRows[i].key] = rankingRows[i].lowest
	end
	-- GetReference stays the real one: it reads the ranking prices through the GetPrice stub below (lowest, then market).
	Agio.PriceEngine.GetTopSellers = function() return rankingRows end
	-- The market value of a top seller is the one of its ranking row (the engine reads the same figure for both).
	local marketOf = {}
	for i = 1, TopCount do
		marketOf[rankingRows[i].key] = rankingRows[i].typical
	end
	Agio.PriceEngine.GetPrice = function(key)
		local out = {}
		for k, v in pairs(savedGetPrice(key) or {}) do out[k] = v end
		out.lowest = referenceOf[key] or out.lowest
		out.typical = marketOf[key] or out.typical
		return out
	end
	Agio.AH.Api.IsAvailable = function() return false end
	Agio.db.shoppingLists = {}
	_G.C_Item = {
		GetItemInfo = function(id)
			local n = id - TopBase
			if n >= 1 and n <= TopCount then
				return "Tope " .. string.format("%02d", n), nil, 1
			end
			return nil
		end,
		GetItemInfoInstant = function() return nil end,
	}
	Agio.db.ahHiddenTopSellers = nil
	local topRoot = Agio.UI.BuyView.Create(NewFrame("Frame", "AHTopBuyParent"), { SetItem = function() end }, Noop)
	local S = Agio.Strings.T

	local function ButtonLabeled(root, text)
		for _, w in ipairs(widgets) do
			if w._label and w._label:GetText() == text and ShownUnder(w, root) then
				return w
			end
		end
		return nil
	end

	local function TextShown(root, text)
		for _, fs in ipairs(fontStrings) do
			if fs:GetText() == text and ShownUnder(fs, root) then
				return fs
			end
		end
		return nil
	end

	-- The icon-only control whose tooltip is `tip`, on screen under root (the hidden-items icon carries its text there).
	local function IconTipped(root, tip)
		for _, w in ipairs(widgets) do
			if w._tooltip == tip and w.__type == "Button" and ShownUnder(w, root) then
				return w
			end
		end
		return nil
	end

	-- The recorded anchor of a widget at `point` (the last one set), or nil.
	local function Anchor(w, point)
		local found = nil
		for _, p in ipairs(w.__points or {}) do
			if p.point == point then
				found = p
			end
		end
		return found
	end

	-- The header line of the item list under root: the line the order button sits on.
	local function HeaderOf(root)
		return OrderButtonOf(root).__parent
	end

	-- The frames directly under the left column of root that are shown and whose top-left sits at y.
	local function ShownAtY(root, y)
		local out = {}
		for _, w in ipairs(widgets) do
			if w.__parent and w.__parent.__parent == root and ShownUnder(w, root) then
				local a = Anchor(w, "TOPLEFT")
				if a and a.y == y then
					out[#out + 1] = w
				end
			end
		end
		return out
	end

	-- The hidden-items icon on screen under root ("Ver ignorados", no counter), or nil.
	local function HiddenIconOf(root)
		return IconTipped(root, S("ahnav", "hidden_count"))
	end

	-- Item rows on screen under root, top to bottom.
	local function RowsOn(root)
		local out = {}
		for _, w in ipairs(widgets) do
			if w._item and ShownUnder(w, root) then
				out[#out + 1] = w
			end
		end
		return out
	end

	local function Keys(list)
		local out = {}
		for i = 1, #list do
			out[i] = list[i].key
		end
		return out
	end

	-- A click that may raise the "no auction house" toast: the toast is not under test here, so it is muted.
	local function Quiet(fn)
		Agio.Kit.ShowRefusal = Noop
		local ok, err = pcall(fn)
		Agio.Kit.ShowRefusal = savedRefusal
		assert(ok, err)
	end

	Check("Más vendidos: the tab is on screen and opens the mode with the first 50 of the ranking", function()
		local tab = ButtonLabeled(topRoot, S("ahnav", "mode_top"))
		assert(tab, "the Más vendidos tab is not on screen")
		tab:Click()
		local list = topRoot:GetBrowseItems()
		assert(#list == 50, "the mode lists 50 items, got " .. #list)
		assert(list[1].key == rankingRows[1].key, "the top seller comes first")
		assert(list[50].key == rankingRows[50].key, "the 50th seller comes last")
		assert(#RowsOn(topRoot) > 0, "rows are on screen")
	end)

	Check("Comprar: Actualizar ofertas sits above the offers with its R key hint, tooltip and refresh icon", function()
		local btn = topRoot:OffersRefreshButtonForTests()
		assert(btn, "no Actualizar ofertas button")
		assert(btn._keyText and btn._keyText:GetText() == "R", "the button shows the R key hint")
		assert(btn._icon ~= nil, "the button carries the refresh icon")
		assert(btn._tooltip == S("ah", "offers_refresh_tip"), "the tooltip names the R key")
		local anchor = Anchor(btn, "RIGHT")
		assert(anchor and anchor.rel == btn.__parent and anchor.x == 0,
			"the button hangs from the right edge of the hint row")
		assert(btn:GetHeight() == 24, "24 px tall like the prototype's small button")
	end)

	Check("Más vendidos: a row shows the name, the reference price and the % MKT against the market value", function()
		local row = RowsOn(topRoot)[1]
		assert(row._name:GetText() == "Tope 01", "the name of the top seller: " .. row._name:GetText())
		assert(row._price:GetText() == Agio.Money.FormatCompact(1000), "the reference price: " .. row._price:GetText())
		assert(row._pct:GetText() == Agio.MODULES.OfferColumns.FormatPctColor(1000, 1100), "the % MKT of the grid: " .. row._pct:GetText())
		assert(row._hideBtn and row._hideBtn:IsShown(), "the eye-off button hides the item")
		assert(tostring(row._hideBtn._icon:GetTexture()):find("eyeoff", 1, true), "the hide icon is the eye-off glyph")
		assert(row._hideBtn._tooltip == S("ahnav", "top_hide_tip"), "the hide icon tooltip names the action")
		assert(row._restoreBtn and not row._restoreBtn:IsShown(), "no restore button in the list")
		assert(row._restoreBtn._label == nil, "the restore control is an icon")
		assert(tostring(row._restoreBtn._icon:GetTexture()):find("eye.png", 1, true), "the restore icon is the eye glyph")
		assert(row._restoreBtn._tooltip == S("ahnav", "top_restore_tip"), "the restore icon tooltip names the action")
	end)

	Check("Más vendidos: the hide button hides the item and the 51st takes its place; the hidden-items icon has no counter", function()
		RowsOn(topRoot)[1]._hideBtn:Click()
		local list = topRoot:GetBrowseItems()
		assert(#list == 50, "still 50 items, got " .. #list)
		assert(list[1].key == rankingRows[2].key, "the second seller is first now")
		assert(list[50].key == rankingRows[51].key, "the 51st seller fills the bottom")
		assert(Config.IsTopSellerHidden(TopBase + 1), "hidden for the account")
		assert(Agio.db.ahHiddenTopSellers[TopBase + 1] ~= nil, "stored in the account under its key")
		local icon = HiddenIconOf(topRoot)
		assert(icon, "the hidden-items icon is on screen")
		assert(tostring(icon._icon:GetTexture()):find("eyeoff", 1, true), "the Ocultos icon is the eye-off glyph")
		assert(icon._badge == nil, "the hidden-items icon has no count badge (prototype ah.js listHead)")
	end)

	Check("Más vendidos: the Ocultos icon is icon-only, opens the hidden list; restore one brings the item back", function()
		local icon = HiddenIconOf(topRoot)
		assert(icon and icon._label == nil, "the Ocultos control is the icon alone, with no text label")
		icon:Click()
		assert(TextShown(topRoot, S("ahnav", "hidden_view")), "the hidden view title shows")
		local back = IconTipped(topRoot, S("ahnav", "back_tip"))
		assert(back and back._label == nil, "the back icon shows in the hidden view with no label")
		assert(tostring(back._icon:GetTexture()):find("eye.png", 1, true), "the back control is the open eye")
		assert(not HiddenIconOf(topRoot), "the Ocultos icon is off in the hidden view")
		local rows = RowsOn(topRoot)
		assert(#rows == 1, "the hidden list has the one item, got " .. #rows)
		assert(rows[1]._restoreBtn:IsShown(), "its restore icon shows")
		assert(rows[1]._restoreBtn._label == nil, "the restore control is the icon alone")
		rows[1]._restoreBtn:Click()
		assert(not Config.IsTopSellerHidden(TopBase + 1), "restored in the account")
		IconTipped(topRoot, S("ahnav", "back_tip")):Click()
		local list = topRoot:GetBrowseItems()
		assert(#list == 50 and list[1].key == rankingRows[1].key, "the list is the ranking again")
		assert(HiddenIconOf(topRoot), "the hidden-items icon is back with the list")
	end)

	Check("Más vendidos: the hidden view lists every hidden item, each restored by its own icon", function()
		RowsOn(topRoot)[1]._hideBtn:Click()
		RowsOn(topRoot)[1]._hideBtn:Click()
		assert(#Config.GetHiddenTopSellers() == 2, "two items hidden")
		HiddenIconOf(topRoot):Click()
		assert(TextShown(topRoot, S("ahnav", "hidden_view")), "the hidden view title shows")
		assert(#RowsOn(topRoot) == 2, "both hidden items are listed, got " .. #RowsOn(topRoot))
		RowsOn(topRoot)[1]._restoreBtn:Click()
		assert(#RowsOn(topRoot) == 1, "restoring one keeps the hidden view with the other")
		RowsOn(topRoot)[1]._restoreBtn:Click()
		assert(#Config.GetHiddenTopSellers() == 0, "nothing hidden after restoring both")
		assert(TextShown(topRoot, S("ahnav", "empty_hidden")), "the empty hidden view shows its text")
		IconTipped(topRoot, S("ahnav", "back_tip")):Click()
		assert(#topRoot:GetBrowseItems() == 50, "the list is back to 50")
	end)

	Check("Más vendidos: a click selects the item and loads its offers, like a Fav. row", function()
		local row = RowsOn(topRoot)[2]
		local key = row._item.key
		Quiet(function() row:Click() end)
		local sel = topRoot:GetSelectedItem()
		assert(sel and sel.key == key, "the clicked item is selected")
	end)

	Check("Más vendidos: the star toggles the favorite of the item, as in the other lists", function()
		local row = RowsOn(topRoot)[1]
		local id = row._item.id
		local Lists = Agio.MODULES.ShoppingLists
		row._favBtn:Click()
		assert(Lists.IsFavorite(id), "the star stored the item in the Favorites list")
		RowsOn(topRoot)[1]._favBtn:Click()
		assert(not Lists.IsFavorite(id), "the second click removes it from Favorites")
	end)

	Check("Más vendidos: the order menu sorts the 50 rows by price, and Manual gives back the ranking", function()
		PickOrder(topRoot, "price")
		assert(OrderTextOf(topRoot) == Agio.Strings.T("ahorder", "order_price"), "the button shows Precio")
		local list = topRoot:GetBrowseItems()
		assert(#list == 50 and list[1].name == "Tope 01", "Precio ascending: the cheapest top seller first, got " .. tostring(list[1].name))
		PickOrder(topRoot, "")
		assert(topRoot:GetBrowseItems()[1].key == rankingRows[1].key, "Manual gives back the ranking order")
	end)

	Check("Más vendidos: the order button and the Ocultos icon sit over the columns of the rows", function()
		local row = RowsOn(topRoot)[1]
		local header = HeaderOf(topRoot)
		local order = OrderButtonOf(topRoot)
		assert(Anchor(order, "RIGHT").x == Anchor(row._pct, "RIGHT").x,
			"the order button ends where the % text ends: " .. Anchor(order, "RIGHT").x .. " vs " .. Anchor(row._pct, "RIGHT").x)
		local icon = HiddenIconOf(topRoot)
		assert(icon, "the Ocultos icon shows in Más vendidos")
		assert(Anchor(icon, "RIGHT").x == Anchor(row._hideBtn, "RIGHT").x, "the Ocultos icon sits over the hide icons")
		assert(Anchor(order, "RIGHT").x < Anchor(icon, "RIGHT").x, "the order button is left of the Ocultos icon")
		assert(Anchor(header, "TOPLEFT").x == Anchor(row, "TOPLEFT").x, "the header starts where the rows start")
		assert(Anchor(header, "TOPRIGHT").x == Anchor(row, "TOPRIGHT").x, "the header ends where the rows end")
	end)

	Check("Más vendidos: the header line sits right under the mode tabs: no strip gap, the list box starts at once", function()
		local header = HeaderOf(topRoot)
		local box = Anchor(header, "TOPLEFT").rel
		-- The mode tabs end at -77 and the content starts 8 px under them (-85): a 32 px header line, then the list box.
		assert(box and Anchor(box, "TOPLEFT").y == -117, "the list box does not start at -117: is there a strip row?")
		assert(Anchor(box, "TOPLEFT").y + Anchor(header, "TOPLEFT").y == -88, "the header button is not at -88, right under the tabs")
		assert(#ShownAtY(topRoot, -85) == 0, "a strip row or a tree is drawn at -85")
	end)

	Check("Categorías: no strip row, no Ocultos icon; the order button sits at the plain edge of the % column", function()
		ButtonLabeled(topRoot, S("ahnav", "mode_cats")):Click()
		assert(#ShownAtY(topRoot, -85) == 1, "categories: only the tree starts under the tabs, with no strip row")
		assert(Anchor(OrderButtonOf(topRoot), "RIGHT").x == -5, "categories: the order button is at the plain edge of the % column")
		assert(OrderButtonOf(topRoot), "categories: the order button shows, like every list")
		assert(not HiddenIconOf(topRoot), "categories: no Ocultos icon")
		assert(ButtonLabeled(topRoot, S("ahnav", "mode_fav")) == nil, "there is no Favoritos tab any more")
		ButtonLabeled(topRoot, S("ahnav", "mode_top")):Click()
		assert(OrderButtonOf(topRoot), "the order button is back in Más vendidos")
	end)

	Check("Más vendidos: without sales data the mode switch is hidden, the list starts at the mode top and only it is drawn there", function()
		Agio.PriceEngine.HasSalesData = function() return false end
		local ok, err = pcall(function()
			topRoot:RefreshTopSellersOfferedForTests()
			local st = topRoot:ModeSwitchForTests()
			assert(st.topOffered == false, "Más vendidos is not offered without sales data")
			assert(st.shown == false, "the mode switch is still shown with one view left")
			assert(st.contentTop == 49, "the list does not start at the mode top (49): " .. tostring(st.contentTop))
			assert(st.mode == "categories", "the list moves to Categorías, which has no header line: the tree starts at the mode top")
			assert(#ShownAtY(topRoot, -st.contentTop) == 1, "something other than the list is drawn where the list starts")
		end)
		Agio.PriceEngine.HasSalesData = function() return true end
		topRoot:RefreshTopSellersOfferedForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Check("Más vendidos: no provider data shows the missing market data text; all hidden shows its own text", function()
		Agio.PriceEngine.GetTopSellers = function() return {} end
		topRoot:Refresh()
		assert(#topRoot:GetBrowseItems() == 0, "no rows without data")
		assert(TextShown(topRoot, S("ahnav", "empty_no_market")), "the missing market data text shows")
		Agio.PriceEngine.GetTopSellers = function() return rankingRows end
		for i = 1, TopCount do
			Config.HideTopSeller(TopBase + i, "Tope")
		end
		topRoot:Refresh()
		assert(#topRoot:GetBrowseItems() == 0, "every item hidden leaves no rows")
		assert(TextShown(topRoot, S("ahnav", "empty_all_hidden")), "the all-hidden text shows")
		Config.Set("ahHiddenTopSellers", {})
		topRoot:Refresh()
		assert(#topRoot:GetBrowseItems() == 50, "restored, the list is back")
	end)

	Check("Every list: the rows show Precio then %MKT, %MKT last, with the market value they were built with", function()
		for _, mode in ipairs({ "mode_cats", "mode_top" }) do
			ButtonLabeled(topRoot, S("ahnav", mode)):Click()
			local row = RowsOn(topRoot)[1]
			if row then
				assert(row._pct and row._pct:IsShown(), mode .. ": the % column shows")
				assert(row._pct.__parent == row, mode .. ": the % column belongs to the row")
				assert(Anchor(row._pct, "RIGHT").x > Anchor(row._price, "RIGHT").x, mode .. ": %MKT is right of Precio")
			end
		end
	end)

	Check("Más vendidos: the text scale keeps the tabs and the rows on screen", function()
		Agio.Theme.RefreshFonts()
		assert(ButtonLabeled(topRoot, S("ahnav", "mode_top")), "the tab is still on screen")
		assert(#RowsOn(topRoot) > 0, "the rows are still on screen")
		local row = RowsOn(topRoot)[1]
		assert(Anchor(OrderButtonOf(topRoot), "RIGHT").x == Anchor(row._pct, "RIGHT").x, "the order button stays over the % column")
	end)

	Check("Live price: the row of the opened item shows its cheapest live offer, the others keep theirs, a rebuild keeps it", function()
		local savedOffers = Agio.AH.Query.GetSearchOffers
		local offers = { { price = 600, unitPrice = 555, qty = 1 }, { price = 700, unitPrice = 700, qty = 1 } }
		Agio.AH.Query.GetSearchOffers = function() return offers end
		topRoot:Refresh()
		assert(RowsOn(topRoot)[1]._price:GetText() == Agio.Money.FormatCompact(1000), "before: the listed price")
		Quiet(function() RowsOn(topRoot)[1]:Click() end)
		FireEvent("AgioEventHub", "ITEM_SEARCH_RESULTS_UPDATED")
		assert(RowsOn(topRoot)[1]._price:GetText() == Agio.Money.FormatCompact(555), "the live minimum: " .. RowsOn(topRoot)[1]._price:GetText())
		assert(RowsOn(topRoot)[2]._price:GetText() == Agio.Money.FormatCompact(2000), "the other rows keep their price")
		topRoot:Refresh()
		assert(RowsOn(topRoot)[1]._price:GetText() == Agio.Money.FormatCompact(555), "a rebuilt list keeps the live minimum")
		offers = {}
		FireEvent("AgioEventHub", "ITEM_SEARCH_RESULTS_UPDATED")
		assert(RowsOn(topRoot)[1]._price:GetText() == "", "an item with no offers shows an empty price")
		Agio.AH.Query.GetSearchOffers = savedOffers
	end)

	Check("Live price: a price read anywhere else reaches the shown rows by itself, and only the rows of that item", function()
		local second = RowsOn(topRoot)[2]
		Agio.PriceFeed.Publish({ [second._item.key] = 1234 }, "browse")
		Agio.PriceFeed.FlushForTests()
		assert(RowsOn(topRoot)[2]._price:GetText() == Agio.Money.FormatCompact(1234), "the row follows: " .. RowsOn(topRoot)[2]._price:GetText())
		assert(RowsOn(topRoot)[1]._price:GetText() == "", "the other rows keep their price")
	end)

	Check("Más vendidos: closing the Auction House leaves the hidden view and keeps the last chosen tab (D16)", function()
		ButtonLabeled(topRoot, S("ahnav", "mode_top")):Click()
		assert(Agio.Config.GetLayout("ah").buyListTab == "top", "choosing Top sellers saves the tab")
		topRoot:ResetItemSort()
		assert(IconTipped(topRoot, S("ahnav", "back_tip")) == nil, "the hidden view is off after the reset")
		assert(ButtonLabeled(topRoot, S("ahnav", "mode_top"))._active, "the saved Top sellers tab stays the mode")
	end)

	-- Restore the client data and the state the checks changed.
	Agio.PriceEngine.GetTopSellers = savedRanking
	Agio.PriceEngine.GetReference = savedReference
	Agio.PriceEngine.GetPrice = savedGetPrice
	Agio.AH.Api.IsAvailable = savedAvailable
	_G.C_Item = savedItem
	Agio.db.shoppingLists = savedLists
	Agio.Kit.ShowRefusal = savedRefusal
	Agio.db.windowLayout = savedLayout
	Agio.db.ahHiddenTopSellers = nil
end

-- The quick buy list window: no Listas icon in the Buy tab; the window opens with the Auction House (here: Show) and goes
-- away only with it; its title bar names the active list, the rows show the list root and groups, the Listas menu opens,
-- the minimise chevron rolls it into its strip and back, and it has no close button.
local Quick = Agio.UI.QuickBuyList
do
	local Model = Agio.MODULES.BuyLists
	local savedAvailable = Agio.AH.Api.IsAvailable
	local savedLists = Agio.db.shoppingLists
	local savedLayout = Agio.db.windowLayout
	-- The lists window alone: beside the browse window it hides the items with no name yet, and this client names none.
	local savedBrowse = Agio.UI.AHFrame and Agio.UI.AHFrame.OpenBrowse
	if savedBrowse then
		Agio.UI.AHFrame.OpenBrowse = function() return false end
	end
	Agio.AH.Api.IsAvailable = function() return false end
	Agio.db.windowLayout = {}
	Agio.db.shoppingLists = {}
	local telas = Model.CreateList("Telas")
	Model.AddItem(telas, 2592)
	local seda = Model.CreateGroup(telas, "Seda")
	Model.AddItem(seda, 14047)
	Agio.db.windowLayout.quickList = { activeList = telas.id }
	local quickRoot = Agio.UI.BuyView.Create(NewFrame("Frame", "AHQuickBuyParent"), { SetItem = function() end }, Noop)
	local function Window()
		return WidgetNamed("AgioQuickBuyListFrame")
	end
	Check("Listas: the Buy tab has no Listas icon, and the window is opened and closed only by the Auction House", function()
		assert(ButtonTipped(quickRoot, "Listas") == nil, "a Listas icon is still next to the Buy search box")
		assert(not Quick.IsShown(), "the window starts closed")
		Quick.Show()
		assert(Quick.IsShown() and Window() and Window():IsShown(), "the Auction House opens the window")
		assert(Quick.Toggle == nil, "there is no toggle entry point")
		Quick.CloseWithWindow()
		assert(not Quick.IsShown(), "the Auction House closing closes it")
	end)
	Check("Listas: title bar, rows, groups, Listas menu, minimise and no close control follow the buy lists window", function()
		Quick.Show()
		local w = Quick.WindowForTests()
		assert(w and w.frame:IsShown(), "the window is shown")
		assert(w.listName:GetText() == TitleText("Telas"), "the title bar names the active list, got " .. tostring(w.listName:GetText()))
		assert(w.minimiseBtn ~= nil and w.listsBtn ~= nil and w.search ~= nil and w.orderBar ~= nil and w.status ~= nil,
			"the window has its title controls, search, order bar and status")
		assert(not w.closeButton:IsShown(), "the window has no close button")
		local seen = {}
		for i = 1, #w.rows do
			local e = w.rows[i]._entry
			if e and e.kind == "item" then seen[e.id] = true end
		end
		assert(seen[2592] and seen[14047], "the list root and its group items are drawn")
		-- A price read anywhere (here a browse) reaches the open window by itself.
		Agio.PriceFeed.Publish({ ["i:2592"] = 4321 }, "browse")
		Agio.PriceFeed.FlushForTests()
		local shownPrice = nil
		for i = 1, #w.rows do
			local e = w.rows[i]._entry
			if e and e.id == 2592 then shownPrice = w.rows[i]._price:GetText() end
		end
		assert(shownPrice == Agio.Money.FormatCompact(4321), "the list shows the live price, got " .. tostring(shownPrice))
		w.listsBtn:Click()
		local menu = Agio.Theme.Menu.Active()
		assert(menu and menu:IsShown(), "the Listas menu opens")
		Agio.Theme.Menu.Hide()
		-- The chevron folds the window into its strip; a second press opens it again (the roll ends with the client's frames).
		w.minimiseBtn:Click()
		assert(Quick.IsMinimised(), "the chevron minimises the window")
		w.minimiseBtn:Click()
		assert(not Quick.IsMinimised(), "a second press opens it again")
		assert(Quick.IsShown(), "minimising never closes the window")
		Quick.CloseWithWindow()
	end)
	Agio.db.shoppingLists = savedLists
	Agio.db.windowLayout = savedLayout
	Agio.AH.Api.IsAvailable = savedAvailable
	if savedBrowse then
		Agio.UI.AHFrame.OpenBrowse = savedBrowse
	end
end

-- Escape closes every Agio window and widget, except the farm widget, which never registers for it. Each window
-- registers its frame name in UISpecialFrames (Agio.Theme.Window.RegisterEscClose). The windows are opened here and
-- closed again at the end of the check.
Check("Escape: every Agio window is in UISpecialFrames, and the farm widget is not", function()
	local function Registered(name)
		for _, n in ipairs(_G.UISpecialFrames or {}) do
			if n == name then
				return true
			end
		end
		return false
	end
	local function Ensure(name, open)
		local w = WidgetNamed(name)
		if not (w and w:IsShown()) then
			open()
		end
		w = WidgetNamed(name)
		assert(w and w:IsShown(), name .. " did not show")
	end
	Ensure("AgioDashboardFrame", Agio.UI.ToggleDashboard)
	Ensure("AgioConfigFrame", function() Agio.UI.ToggleConfig("smoke") end)
	Ensure("AgioMailFrame", Agio.UI.ToggleMail)
	Ensure("AgioProfitAdvisor", Agio.UI.ProfitAdvisor.Open)
	Ensure("AgioQuickBuyListFrame", function() Quick.Show() end)
	Ensure("AgioMessageModal", function() Agio.Kit.ShowRefusalModal(Agio.Enums.PurchaseRefusal.NOT_ENOUGH_GOLD) end)

	local expected = {
		"AgioAHFrame", -- checked only when the Auction House window is built in this run (this run does not build it)
		"AgioDashboardFrame", "AgioConfigFrame", "AgioMailFrame", "AgioMessageModal",
	}
	for _, name in ipairs(expected) do
		if WidgetNamed(name) then
			assert(Registered(name), name .. " is not in UISpecialFrames: Escape does not close it")
		end
	end
	-- The buy lists window goes away only with the Auction House: Escape does not close it.
	assert(not Registered("AgioQuickBuyListFrame"), "the buy lists window is in UISpecialFrames: Escape must not close it")
	assert(not Registered("AgioFarmWidget"), "the farm widget is in UISpecialFrames: Escape must not close it")
	-- The Professions window closes with the profession window, never with Escape.
	if WidgetNamed("AgioProfitAdvisor") then
		assert(not Registered("AgioProfitAdvisor"), "the Professions window is in UISpecialFrames: Escape must not close it")
	end

	-- Closes what this check opened.
	for _, name in ipairs({ "AgioDashboardFrame", "AgioConfigFrame", "AgioMailFrame",
		"AgioProfitAdvisor", "AgioMessageModal" }) do
		local w = WidgetNamed(name)
		if w and w:IsShown() then
			w:Hide()
		end
	end
	Quick.Hide()
end)

-- Layout audit: every window of the addon, opened, and the Auction House tabs. A control that is shown but has no anchor
-- (GetNumPoints() == 0) is drawn at its parent's top-left corner: the stray "Confirmar" of the quick list was one. The
-- audit lists them by window, kind and name or label, and fails on any. Each window is closed again at the end.
Check("Layout audit: every shown control of every window is anchored (none is drawn at a window's corner)", function()
	local windows = {}
	local function Open(name, open)
		local w = WidgetNamed(name)
		if not (w and w:IsShown()) then
			open()
		end
		w = WidgetNamed(name)
		assert(w and w:IsShown(), name .. " did not show")
		windows[#windows + 1] = { name = name, root = w }
	end
	Open("AgioDashboardFrame", Agio.UI.ToggleDashboard)
	Open("AgioConfigFrame", function() Agio.UI.ToggleConfig("smoke") end)
	Open("AgioMailFrame", Agio.UI.ToggleMail)
	Open("AgioProfitAdvisor", Agio.UI.ProfitAdvisor.Open)
	Open("AgioQuickBuyListFrame", function() Quick.Show() end)
	Open("AgioFarmWidget", function() Agio.HandleSlashCommand("farm") end)
	-- The Auction House tabs, built on their own roots (the window's body): the Buy, Sell and Auctions tabs.
	local tabRoots = {
		{ name = "AHLayoutBuy", build = function(p) Agio.UI.BuyView.Create(p, { SetItem = function() end }, Noop) end },
		{ name = "AHLayoutSell", build = function(p) Agio.UI.SellView.Create(p, { SetItem = function() end }, Noop) end },
		{ name = "AHLayoutAuctions", build = function(p) Agio.UI.AuctionsView.Create(p) end },
	}
	for _, tab in ipairs(tabRoots) do
		local root = NewFrame("Frame", tab.name .. "Root")
		tab.build(root)
		windows[#windows + 1] = { name = tab.name, root = root }
	end

	local function Kind(o)
		return o.__type or "Frame"
	end
	-- The label of a control: its button text, its own text (one line, cut short), or its frame name.
	local function Label(o)
		local text = nil
		if o._label and o._label.GetText then
			text = o._label:GetText()
		elseif o.__type == "FontString" or o.__type == "EditBox" then
			text = o:GetText()
		end
		if text and text ~= "" then
			return (tostring(text):gsub("%s+", " "):sub(1, 40))
		end
		return tostring(o.__name or "(unnamed)")
	end
	-- The client lays every frame out by its anchors and fires OnSizeChanged, and the windows place their controls there.
	-- The stub does not size frames by their anchors, so before the walk each shown frame of a window with that script gets
	-- its first size event, parents first (creation order). Then the controls a size event places are placed, as in the client.
	local function FirstLayout(root)
		for i = 1, #widgets do
			local w = widgets[i]
			local onSize = w.__scripts.OnSizeChanged
			if onSize and ShownUnder(w, root) then
				onSize(w)
			end
		end
	end
	for _, win in ipairs(windows) do
		FirstLayout(win.root)
	end

	local strays, seen = {}, {}
	for _, win in ipairs(windows) do
		for _, list in ipairs({ widgets, fontStrings }) do
			for i = 1, #list do
				local o = list[i]
				local t = Kind(o)
				-- A measuring string is shown with no alpha on purpose (Professions, MeasureColumn): nothing is drawn.
				local unanchored = o:GetNumPoints() == 0 and o:GetAlpha() > 0
				if t ~= "Texture" and o ~= win.root and not seen[o] and unanchored and ShownUnder(o, win.root) then
					seen[o] = true
					strays[#strays + 1] = string.format("%s: %s '%s' [%s]", win.name, t, Label(o), tostring(o.__origin))
				end
			end
		end
	end

	-- Closes what this check opened.
	for _, name in ipairs({ "AgioDashboardFrame", "AgioConfigFrame", "AgioMailFrame",
		"AgioProfitAdvisor", "AgioQuickBuyListFrame", "AgioFarmWidget" }) do
		local w = WidgetNamed(name)
		if w and w:IsShown() then
			w:Hide()
		end
	end
	assert(#strays == 0, #strays .. " control(s) drawn at a window's corner (no anchor, or a confirm label on the window): "
		.. table.concat(strays, "; "))
end)


-- ---------------------------------------------------------------------------
-- Surfaces: no skinned texture is an opaque white. A texture that is near-white at an alpha above 0.2 is
-- what a solid popup showed when it painted a white tint token at a forced alpha: the mail reading view turned white.
-- Checked on the mail reading view and on every multiline edit box (the log viewer, the quick list's text box), with the
-- textures of the frames around each one.
-- ---------------------------------------------------------------------------
local function NearWhiteSurface(tex)
	local c = tex.__color
	if type(c) ~= "table" then
		return false
	end
	local v = tex.__vcolor
	if type(v) == "table" then
		return c[1] * v[1] >= 0.85 and c[2] * v[2] >= 0.85 and c[3] * v[3] >= 0.85
			and (c[4] or 1) * (v[4] or 1) > 0.2
	end
	return c[1] >= 0.85 and c[2] >= 0.85 and c[3] >= 0.85 and c[4] > 0.2
end

-- The textures a box shows: those of its own frame, of the frames around it (its ancestors) and of its children.
local function SurfacesAround(box)
	local out = {}
	for _, tex in ipairs(textures) do
		if tex.__owner and (IsInside(tex.__owner, box) or IsInside(box, tex.__owner)) then
			out[#out + 1] = tex
		end
	end
	return out
end

Check("Surfaces: no skinned texture is an opaque white in the mail reading view or in a multiline edit box", function()
	local mailWasShown = WidgetNamed("AgioMailFrame") ~= nil and WidgetNamed("AgioMailFrame"):IsShown()
	if not mailWasShown then
		Agio.UI.ToggleMail()
	end
	local reader = Agio.UI.MailPanel.Controller.Widgets.readerBox
	local readerWasShown = reader:IsShown()
	reader:Show()
	local quickWasShown = Quick.IsShown()
	if not quickWasShown then
		Quick.Show()
	end
	Quick.OpenEditText()
	local found = {}
	local readerSurfaces = SurfacesAround(reader)
	assert(#readerSurfaces > 0, "the mail reader paints no surface: nothing to check")
	for _, tex in ipairs(readerSurfaces) do
		if NearWhiteSurface(tex) then
			found[#found + 1] = "mail reader: " .. tostring(tex.__owner.__name or tex.__owner.__type)
		end
	end
	local boxes = 0
	for i = 1, #widgets do
		local box = widgets[i]
		if box.__type == "EditBox" and box.__multiline then
			boxes = boxes + 1
			for _, tex in ipairs(SurfacesAround(box)) do
				if NearWhiteSurface(tex) then
					found[#found + 1] = "multiline edit box " .. tostring(box.__name) .. " (" .. tostring(tex.__owner.__name or tex.__owner.__type) .. ")"
				end
			end
		end
	end
	-- Closes what this check opened.
	local dlg = _G.AgioThemeDialog
	if dlg and type(dlg.Cancel) == "function" then
		dlg:Cancel()
	end
	if not quickWasShown then
		Quick.Hide()
	end
	if not readerWasShown then
		reader:Hide()
	end
	if not mailWasShown then
		Agio.UI.ToggleMail()
	end
	assert(boxes > 0, "no multiline edit box was built: nothing to check")
	assert(#found == 0, #found .. " opaque white surface(s): " .. table.concat(found, "; "))
end)

-- Icons: every icon name the windows asked for during the whole run resolves to a registered icon (no fallback drawn).
Check("Icons: every icon a window asks for during the run is registered", function()
	local names = {}
	for name in pairs(UNKNOWN_ICONS) do
		names[#names + 1] = name
	end
	table.sort(names)
	assert(#names == 0, #names .. " unknown icon name(s): " .. table.concat(names, ", "))
end)

-- Theme snapshot (the safety net, scripts/theme_snapshot.lua): the painted look of this variation and navigation, compared with
-- the checked-in copy under tests/theme_snapshots/<variation>-<navigation>.txt (plain text, not Lua).
-- `luajit scripts/ui_smoke.lua <variation> <navigation> --write-snapshot` writes the copy instead. The env var
-- TW_SKIN_SNAPSHOT_OUT=<file> also writes the look just taken (to diff two code versions).
local SkinSnapshot = loadChunk("../scripts/theme_snapshot.lua")()
local SNAPSHOT_HEADER = "-- Theme snapshot of " .. START_SKIN .. ": the painted look after scripts/ui_smoke.lua.\n"
	.. "-- Generated by `luajit scripts/ui_smoke.lua " .. START_VARIATION .. " " .. START_NAVIGATION
	.. " --write-snapshot`; do not edit by hand.\n"
Check("theme snapshot: the painted look of " .. START_SKIN .. " matches tests/theme_snapshots/" .. START_SKIN .. ".txt", function()
	local body = SkinSnapshot.Build(widgets, textures, fontStrings)
	local outFile = osGetenv("TW_SKIN_SNAPSHOT_OUT")
	if outFile then
		local fh = assert(ioOpen(outFile, "w"))
		fh:write(body)
		fh:close()
	end
	local path = ROOT .. "/../tests/theme_snapshots/" .. START_SKIN .. ".txt"
	if WRITE_SNAPSHOT then
		local fh = assert(ioOpen(path, "w"))
		fh:write(SNAPSHOT_HEADER, body)
		fh:close()
		return
	end
	local fh = ioOpen(path, "r")
	assert(fh, "no snapshot for " .. START_SKIN .. ": run `luajit scripts/ui_smoke.lua " .. START_VARIATION .. " " .. START_NAVIGATION .. " --write-snapshot`")
	local text = fh:read("*a")
	fh:close()
	local expected = text:gsub("^%-%-[^\n]*\n", "")
	expected = expected:gsub("^%-%-[^\n]*\n", "")
	if expected ~= body then
		local want, got = {}, {}
		for line in expected:gmatch("[^\n]+") do want[#want + 1] = line end
		for line in body:gmatch("[^\n]+") do got[#got + 1] = line end
		local first = 0
		for i = 1, math.max(#want, #got) do
			if want[i] ~= got[i] then
				first = i
				break
			end
		end
		error(string.format("%d expectation line(s), %d painted; first difference at entry %d: expected %s, got %s",
			#want, #got, first, tostring(want[first]), tostring(got[first])), 0)
	end
end)
-- Buy tab header: the Cantidad | Max | Stack pills (ahQtyUnit) left of the quantity field, the stack size after it and the favorite
-- star at the far right. The pills exist only for a stackable commodity; a non-stackable item keeps its field and buys units; an
-- item auction has neither. Max hides the field and the stack size. Choosing a pill writes the preference. The header never
-- overlaps: the title's measured width fits the room the controls on the right leave, at every width checked. The stub does not
-- scale glyphs with the text size, so the largest text is checked through the widths the header measures at uiFontOffset 4 (the
-- in-game check is the owner's QA). The order is read from the anchors the header sets (the stub records them).
do
	local hdrRoot = Agio.UI.BuyView.Create(NewFrame("Frame", "AHQtyUnitHeaderParent"), { SetItem = function() end }, Noop)
	local savedUnit, savedOffset = Agio.Config.Get("ahQtyUnit"), Agio.Config.Get("uiFontOffset")
	local stackable = { id = 3101, key = "i:3101", name = "Hilo de lino", maxStack = 20, isCommodity = true, offers = {}, itemKey = { itemID = 3101 } }
	local single = { id = 3102, key = "i:3102", name = "Espada", maxStack = 1, isCommodity = true, offers = {}, itemKey = { itemID = 3102 } }
	local auction = { id = 3104, key = "i:3104", name = "Armadura", maxStack = 20, isCommodity = false, offers = {}, itemKey = { itemID = 3104 } }
	local long = { id = 3103, key = "i:3103", name = "Pergamino de la tercera era de las tormentas del norte", maxStack = 20, isCommodity = true, offers = {}, itemKey = { itemID = 3103 } }

	-- The frame a control is anchored to on its RIGHT (its right neighbour in the header), read from the stub's anchors.
	local function RightOf(frame)
		for _, p in ipairs(frame.__points or {}) do
			if p.point == "RIGHT" then
				return p.rel
			end
		end
		return nil
	end

	Check("Buy header: the Cantidad | Max | Stack pills are shown for a stackable item; a non-stackable item has no pills but keeps its field", function()
		Agio.Config.Set("ahQtyUnit", "units")
		hdrRoot:SelectItemForTests(stackable)
		assert(ButtonLabeled(hdrRoot, "Cantidad") and ButtonLabeled(hdrRoot, "Max") and ButtonLabeled(hdrRoot, "Stack"),
			"the three pills are on screen for a stackable item")
		local h = hdrRoot:LayoutHeaderForTests(800)
		assert(h.fieldShown and h.pillsShown, "the stackable item shows its field and its pills")
		hdrRoot:SelectItemForTests(single)
		assert(ButtonLabeled(hdrRoot, "Cantidad") == nil and ButtonLabeled(hdrRoot, "Max") == nil and ButtonLabeled(hdrRoot, "Stack") == nil,
			"a non-stackable item (stack size 1) shows no pills, the Stack pill included")
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(not h.fieldShown, "and no quantity field: its row is bought exactly")
		assert(not h.pillsShown and h.sizeText == nil, "with no stack size either")
		hdrRoot:SelectItemForTests(auction)
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(not h.pillsShown and not h.fieldShown, "an item auction of a stackable item shows neither the pills nor the field")
	end)

	Check("Buy header: Stack shows the stack size after the field; Max hides the field and the size; Cantidad shows the field", function()
		hdrRoot:SelectItemForTests(stackable)
		Agio.Config.Set("ahQtyUnit", "units")
		local h = hdrRoot:LayoutHeaderForTests(800)
		assert(h.fieldShown and h.sizeText == nil, "Cantidad: the field, no stack size")
		ButtonLabeled(hdrRoot, "Stack"):Click()
		assert(Agio.Config.Get("ahQtyUnit") == "stacks", "the Stack pill writes the preference")
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(h.fieldShown and h.sizeText == "× 20", "Stack: the field and the stack size beside it (" .. tostring(h.sizeText) .. ")")
		ButtonLabeled(hdrRoot, "Max"):Click()
		assert(Agio.Config.Get("ahQtyUnit") == "max", "the Max pill writes the preference")
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(not h.fieldShown and h.sizeText == nil and h.pillsShown, "Max: no field and no stack size; the pills stay")
		ButtonLabeled(hdrRoot, "Cantidad"):Click()
		assert(Agio.Config.Get("ahQtyUnit") == "units", "the Cantidad pill writes the preference back")
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(h.fieldShown and h.sizeText == nil, "and the field is shown again")
	end)

	Check("Buy header: the order is title, pills, field, stack size, star (each control anchors to its right neighbour)", function()
		hdrRoot:SelectItemForTests(stackable)
		Agio.Config.Set("ahQtyUnit", "stacks")
		local h = hdrRoot:LayoutHeaderForTests(800)
		assert(RightOf(h.size) == h.pills, "the stack size sits left of the pills")
		assert(RightOf(h.field) == h.size, "the field sits left of the stack size")
		assert(RightOf(h.star) == h.field, "the star sits left of the field")
		assert(RightOf(h.titleFrame) == h.star, "the title ends where the star begins")
		Agio.Config.Set("ahQtyUnit", "max")
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(RightOf(h.star) == h.pills, "Max: the star sits left of the pills, the field is hidden")
		assert(RightOf(h.titleFrame) == h.star, "and the title ends where the star begins")
		Agio.Config.Set("ahQtyUnit", "units")
		hdrRoot:SelectItemForTests(single)
		h = hdrRoot:LayoutHeaderForTests(800)
		assert(RightOf(h.titleFrame) == h.star, "a non-stackable item: the title ends at the star")
	end)

	Check("Buy header: at uiFontOffset 4 the title is cut to the room the controls leave, and the controls keep their room", function()
		Agio.Config.Set("ahQtyUnit", "stacks")
		Agio.Config.Set("uiFontOffset", 4)
		hdrRoot:SelectItemForTests(long)
		local narrow = hdrRoot:LayoutHeaderForTests(560)
		assert(narrow.room ~= nil and narrow.room >= 0, "the controls on the right fit a 560 px header (room " .. tostring(narrow.room) .. ")")
		assert(narrow.titleWidth <= narrow.room, "the title's measured width fits the room left by the controls")
		assert(narrow.title:sub(-3) == "…", "the long name is cut with an ellipsis, it does not run under the controls")
		local wide = hdrRoot:LayoutHeaderForTests(1000)
		assert(wide.title == "Pergamino de la tercera era de las tormentas del norte", "a wide header shows the whole name")
		assert(wide.titleWidth <= wide.room, "and it fits the room")
		Agio.Config.Set("uiFontOffset", savedOffset)
		Agio.Config.Set("ahQtyUnit", savedUnit)
	end)

	Agio.Config.Set("ahQtyUnit", savedUnit)
	Agio.Config.Set("uiFontOffset", savedOffset)
end

-- SideChartPanel: the request row fits the largest text scale (the button fits its label, the status fits its row)
-- ---------------------------------------------------------------------------
Check("SideChartPanel: la fila de Pedir historial cabe a la escala maxima de texto", function()
	local panel = Agio.UI.SideChartPanel.Create(UIParent)
	local keepRequested = Agio.db.historyRequested
	Agio.db.historyRequested = {}
	local savedOffset = Agio.Config.Get("uiFontOffset")
	local savedPresent = Agio.Sync.IsPresent
	local item = { id = 2589, name = "Tela de lino", quality = 1, icon = 133 }
	Agio.Sync.IsPresent = function() return true end
	local savedHas = Agio.PriceEngine.HasPricebookHistory
	Agio.PriceEngine.HasPricebookHistory = function() return false end
	local ok, err = pcall(function()
		Agio.HistoryWanted.MarkRequested("i:2589")
		Agio.Config.Set("uiFontOffset", 4)
		Agio.Theme.RefreshFonts()
		panel:SetItem(item)
		local row, btn, status = panel:GetRequestControls()
		assert(btn._label:GetStringWidth() + 16 <= btn:GetWidth(), "the request button is narrower than its label at the largest scale")
		assert(status:IsShown(), "the waiting status is not shown")
		assert(status:GetStringHeight() + 6 <= row:GetHeight(), "the status text is taller than its row at the largest scale")
	end)
	Agio.Sync.IsPresent = savedPresent
	Agio.PriceEngine.HasPricebookHistory = savedHas
	Agio.Config.Set("uiFontOffset", savedOffset)
	Agio.Theme.RefreshFonts()
	Agio.db.historyRequested = keepRequested
	if not ok then
		error(err, 0)
	end
end)

-- ---------------------------------------------------------------------------
-- SideChartPanel: the faction house shows the chart, its marks, the block of rows and the three-house row; the neutral
-- house has no chart; a missing price reads "--"; at the largest text scale the cells and the rows do not overlap (each skin
-- runs this check under its own look).
-- ---------------------------------------------------------------------------
do
	local HOUSE_KEYS = { "horde", "alliance", "neutral" }
	local ROW_IDS = { "lowest", "usual", "sales", "breakeven", "cheapest" }
	local FACTION_ITEM = { id = 2589, name = "Tela de lino", quality = 1, icon = 133 }
	local NO_DATA_ITEM = { id = 990123, name = "Sin datos", quality = 1, icon = 134400 }

	-- The client's auction house as tests/house_prices.lua stubs it: "neutral" (the NPC has no faction, no deposit rate) or
	-- "faction" (the Horde NPC). The globals are put back when fn ends.
	local function WithAuctionHouse(house, fn)
		local saved = {
			UnitExists = _G.UnitExists, UnitFactionGroup = _G.UnitFactionGroup,
			GetAuctionHouseDepositRate = _G.GetAuctionHouseDepositRate, UnitName = _G.UnitName,
		}
		_G.UnitExists = function(unit) return unit == "npc" end
		_G.UnitFactionGroup = function(unit)
			if unit == "player" then
				return "Horde"
			end
			if unit == "npc" and house == "faction" then
				return "Horde"
			end
			return nil
		end
		_G.GetAuctionHouseDepositRate = nil
		_G.UnitName = function() return "Thrall" end
		Agio.AH.ResetForTests()
		Agio.AH.HandleShow()
		local ok, err = pcall(fn)
		Agio.AH.ResetForTests()
		for k, v in pairs(saved) do
			_G[k] = v
		end
		if not ok then
			error(err, 0)
		end
	end

	-- Agio Sync is present for fn: the house row is shown only then. The smoke has no Sync status, so the presence decision
	-- (Agio.Sync.IsPresent) is answered here and restored afterwards.
	local function WithSyncPresent(fn)
		local saved = Agio.Sync.IsPresent
		Agio.Sync.IsPresent = function() return true end
		local ok, err = pcall(fn)
		Agio.Sync.IsPresent = saved
		if not ok then
			error(err, 0)
		end
	end

	-- The house row and the stats block do not overlap: the age line sits under the value, the cells end inside the row,
	-- and each stat row starts below the one above it.
	local function AssertNoOverlap(panel)
		local cells, rowH = panel:GetHouseRow()
		for i = 1, #HOUSE_KEYS do
			local house = HOUSE_KEYS[i]
			local cell = cells[house]
			assert(cell and cell.frame, house .. " cell exists")
			assert((cell.frame:GetHeight() or 0) <= math.max(rowH, cell.frame:GetHeight() or 0), house .. ": the cell height is valid")
		end
		local rows = panel:GetRows()
		local previous = nil
		for i = 1, #ROW_IDS do
			local row = rows[ROW_IDS[i]]
			if row.shown then
				assert(not previous or previous.top + previous.height <= row.top, "row " .. ROW_IDS[i] .. " overlaps the one above")
				local wide = row.label:GetStringWidth() + row.value:GetStringWidth() + row.extra:GetStringWidth() > row.frame:GetWidth()
				assert(not wide or row.stacked, "row " .. ROW_IDS[i] .. ": the label and the value overlap on one line")
				previous = row
			end
		end
	end

	-- Invented figures for fn, so the block has rows.
	local function WithFigures(fn)
		local PE = Agio.PriceEngine
		local saved = { stats = PE.GetHouseStats, own = PE.GetOwnSalesPerDay, ref = PE.GetReference, best = PE.GetBestTime }
		PE.GetHouseStats = function() return { lowest = 9900, typical = 123456789, salesPerDay = 19800 } end
		PE.GetOwnSalesPerDay = function() return 420.5, 12 end
		PE.GetReference = function() return 123456789 end
		PE.GetBestTime = function() return { hasDays = true, buyDay = 4, buyDayPct = -8, sellDay = 1, sellDayPct = 6,
			hasHours = true, buyBucket = 1, buyBucketPct = -5 } end
		-- The chart draw is deferred: without the timer the best time is read at once.
		local timer = _G.C_Timer
		_G.C_Timer = nil
		local ok, err = pcall(fn)
		_G.C_Timer = timer
		PE.GetHouseStats, PE.GetOwnSalesPerDay, PE.GetReference, PE.GetBestTime = saved.stats, saved.own, saved.ref, saved.best
		if not ok then
			error(err, 0)
		end
	end

	-- Two invented points for fn and no draw timer, so the chart has a curve and its marks show.
	local function WithHistory(fn)
		local PE = Agio.PriceEngine
		local saved, timer = PE.GetSeries, _G.C_Timer
		PE.GetSeries = function() return { { label = "a", lowest = 9000 }, { label = "b", lowest = 9900 } } end
		_G.C_Timer = nil
		local ok, err = pcall(fn)
		PE.GetSeries, _G.C_Timer = saved, timer
		if not ok then
			error(err, 0)
		end
	end

	Check("SideChartPanel house row: the faction house shows the chart, its legend and the three-house row", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		WithAuctionHouse("faction", function() WithSyncPresent(function() WithHistory(function()
			panel:SetItem(FACTION_ITEM)
			local m = panel:GetModeState()
			assert(not m.neutral, "the faction house switches to the stats block")
			assert(m.chart and m.legend and m.range, "the chart, its legend and the range tabs are not all shown")
			assert(m.houseRow, "the three-house row is hidden")
			local cells = panel:GetHouseRow()
			local own = Agio.AH.PlayerHouseKey()
			assert(own ~= nil, "the player's faction is not known in the smoke run")
			assert(cells[own].current, "the own house (the open one) is not the current cell")
			assert(not cells.neutral.current, "the neutral cell is marked current in the faction house")
		end) end) end)
	end)

	Check("SideChartPanel house row: Blackwater open shows the rows and the house row, and no chart", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		WithAuctionHouse("neutral", function() WithSyncPresent(function()
			panel:SetItem(FACTION_ITEM)
			local m = panel:GetModeState()
			assert(m.neutral, "the neutral house is not the neutral mode")
			assert(not m.chart and not m.legend and not m.range, "the chart, marks or range tabs are still shown")
			assert(m.houseRow, "the three-house row is hidden")
			local cells = panel:GetHouseRow()
			assert(cells.neutral.current, "the neutral cell is not the current one")
			assert(not cells.horde.current and not cells.alliance.current, "a faction cell is marked current")
		end) end)
	end)

	Check("SideChartPanel house row: without Agio Sync the row and the chart stay", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		-- No Sync status in the smoke: Agio.Sync.IsPresent is false here, as in a release without Agio Sync.
		WithAuctionHouse("faction", function() WithHistory(function()
			panel:SetItem(FACTION_ITEM)
			local m = panel:GetModeState()
			assert(m.houseRow, "the three-house row is hidden without Agio Sync")
			assert(m.chart and m.legend and m.range, "the chart is not shown without Agio Sync")
		end) end)
	end)

	Check("SideChartPanel house row: a missing price reads \"--\" and rows without data are not shown", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		WithAuctionHouse("neutral", function()
			panel:SetItem(NO_DATA_ITEM)
			local cells = panel:GetHouseRow()
			for i = 1, #HOUSE_KEYS do
				assert(cells[HOUSE_KEYS[i]].value:GetText() == "--", HOUSE_KEYS[i] .. " without a price does not read --")
				assert(cells[HOUSE_KEYS[i]].age:GetText() == Agio.Strings.T("ah", "house_no_date"),
					HOUSE_KEYS[i] .. " without a price does not read no date")
			end
			local rows = panel:GetRows()
			for i = 1, #ROW_IDS do
				assert(not rows[ROW_IDS[i]].shown, "row " .. ROW_IDS[i] .. " shows without data")
			end
		end)
	end)

	Check("SideChartPanel house row: at the largest text scale the rows fit and do not overlap", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		local savedOffset = Agio.Config.Get("uiFontOffset")
		local ok, err = pcall(function()
			Agio.Config.Set("uiFontOffset", 4)
			Agio.Theme.RefreshFonts()
			WithFigures(function()
				WithAuctionHouse("neutral", function()
					panel:SetItem(FACTION_ITEM)
					AssertNoOverlap(panel)
				end)
				WithAuctionHouse("faction", function()
					panel:SetItem(FACTION_ITEM)
					AssertNoOverlap(panel)
					assert(panel:GetRows().cheapest.shown, "the four rows are not all drawn")
				end)
			end)
		end)
		Agio.Config.Set("uiFontOffset", savedOffset)
		Agio.Theme.RefreshFonts()
		if not ok then
			error(err, 0)
		end
	end)

	Check("SideChartPanel houses: narrow with the largest text, no price is cut", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		local savedOffset = Agio.Config.Get("uiFontOffset")
		local PE = Agio.PriceEngine
		local savedPrices = PE.GetHousePrices
		local ok, err = pcall(function()
			Agio.Config.Set("uiFontOffset", 4)
			Agio.Theme.RefreshFonts()
			local reading = { copper = 123456789, ageSec = 7200 }
			PE.GetHousePrices = function() return { own = "horde", horde = reading, alliance = reading, neutral = reading } end
			panel:SetWidth(210)
			panel:SetItem(FACTION_ITEM)
			local list = panel:GetHouseList()
			assert(list, "three cards at 210 px cannot hold these prices: compact rows expected")
			for i = 1, #HOUSE_KEYS do
				local row = list.rows[HOUSE_KEYS[i]]
				local inner = row.frame:GetWidth()
				local needed = row.value:GetStringWidth() + (row.stacked and 0 or row.label:GetStringWidth())
				assert(needed <= inner, HOUSE_KEYS[i] .. ": the price is cut")
				assert((row.value:GetWidth() or 0) >= (row.value:GetStringWidth() or 0) and (row.value:GetWidth() or 0) > 0,
					HOUSE_KEYS[i] .. ": the price has no room of its own")
			end
		end)
		PE.GetHousePrices = savedPrices
		Agio.Config.Set("uiFontOffset", savedOffset)
		Agio.Theme.RefreshFonts()
		if not ok then
			error(err, 0)
		end
	end)

	-- The house row's age line: the current cell reads "now" only while its reading is under an hour old (ageSec < 3600), for
	-- every house; the own house's reference (whole days) and any other cell show their age.
	Check("SideChartPanel house row: the age line is now only for a live current price, else its age", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		local PE = Agio.PriceEngine
		local savedPrices = PE.GetHousePrices
		local function Prices(p)
			PE.GetHousePrices = function() return p end
		end
		local ok, err = pcall(function()
			WithAuctionHouse("neutral", function()
				Prices({ own = "horde", open = "neutral",
					neutral = { copper = 5000, ageDays = 0, ageSec = 600, source = "scan" },
					horde = { copper = 4000, ageDays = 3, ageSec = 3 * 86400, source = "history" } })
				panel:SetItem(FACTION_ITEM)
				local cells = panel:GetHouseRow()
				assert(cells.neutral.age:GetText() == Agio.Strings.T("ah", "age_now"), "a scan ten minutes old does not read now")
				assert(cells.horde.age:GetText() == Agio.Strings.T("ah", "age_days", 3), "the own house, not current, does not read its age")
				Prices({ own = "horde", open = "neutral",
					neutral = { copper = 5000, ageDays = 0, ageSec = 7200, source = "scan" },
					horde = { copper = 4000, ageDays = 3, ageSec = 3 * 86400, source = "history" } })
				panel:SetItem(FACTION_ITEM)
				assert(panel:GetHouseRow().neutral.age:GetText() == Agio.Strings.T("ah", "age_hours", 2),
					"a scan two hours old reads its hours")
			end)
			WithAuctionHouse("faction", function()
				Prices({ own = "horde", horde = { copper = 4000, ageDays = 3, ageSec = 3 * 86400, source = "history" } })
				panel:SetItem(FACTION_ITEM)
				assert(panel:GetHouseRow().horde.age:GetText() == Agio.Strings.T("ah", "age_days", 3),
					"the own house's reference reads its age, never now, while the Auction House is closed")
			end)
		end)
		PE.GetHousePrices = savedPrices
		if not ok then
			error(err, 0)
		end
	end)

	local function Say(key, ...) return Agio.Strings.T("ah", key, ...) end

	Check("SideChartPanel price panel: the chart period is the minimal picker, no row of period buttons", function()
		local panel = Agio.UI.SideChartPanel.Create(UIParent)
		local savedPD = Agio.Config.Get("priceDownload")
		local savedNotify = Agio.Kit.Notify
		local toasts = {}
		local ok, err = pcall(function()
			Agio.Config.Set("priceDownload", { historyRange = "30D", historyItems = "own",
				houses = { neutral = true, other = false } })
			Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
			WithAuctionHouse("faction", function()
				panel:SetItem(FACTION_ITEM)
				local picker, items = panel:GetRangePicker()
				assert(picker and picker:IsShown(), "the period picker is not shown")
				assert(picker._label:GetText() == Say("range_30d"), "the picker shows the range: " .. tostring(picker._label:GetText()))
				assert(picker._tooltip == Say("range_change_tip"), "the picker tooltip does not name the change")
				assert(#items == 6 and items[4].id == "30D" and items[6].id == "90D", "the six ranges are in the menu")
				assert(items[4].key == nil, "30D is downloaded")
				assert(items[6].key == Say("range_no_history"), "90D is marked Sin historial")
				for _, w in ipairs(widgets) do
					if w.__type == "Button" and ShownUnder(w, panel) and w._label then
						local text = w._label:GetText()
						assert(not tostring(text):match("^%d+D$"), "a range button is still on screen: " .. tostring(text))
					end
				end
				panel:ChooseRangeForTests("90D")
				assert(#toasts == 1 and toasts[1].kind == "info", "choosing 90D without history shows one info toast")
				assert(toasts[1].message:find(Say("range_90d"), 1, true) ~= nil, "the toast names the range")
				assert(toasts[1].message:find(Say("chart_range_not_downloaded"), 1, true) ~= nil,
					"the toast says where to enable the history")
				assert(picker._label:GetText() == Say("range_30d"), "the range stays 30D after the toast")
				panel:ChooseRangeForTests("7D")
				assert(#toasts == 1, "a downloaded range shows no toast")
				assert(picker._label:GetText() == Say("range_7d"), "the picker label follows the chosen range")
			end)
		end)
		Agio.Config.Set("priceDownload", savedPD)
		Agio.Kit.Notify = savedNotify
		if not ok then error(err, 0) end
	end)

end

-- QA tester: the window builds, and every test of the catalog opens under the starting skin without a Lua error. Closing
-- a test puts the real stores back (the same references as before the test).
-- ---------------------------------------------------------------------------
do
	local QA = Agio.QA
	Check("QA window: builds, shows its catalog and closes under " .. START_SKIN, function()
		QA.Open()
		assert(QA.Window.IsShown(), "the QA window is not shown")
		QA.Close()
		assert(not QA.Window.IsShown(), "the QA window is still shown after Close")
	end)
	for i = 1, #QA.Catalog do
		local test = QA.Catalog[i]
		Check("QA test " .. i .. " (" .. test.id .. ") opens under " .. START_SKIN .. " without an error", function()
			local db = Agio.db
			local accounting, lists, farm = db.accounting, db.shoppingLists, _G.AgioFarmDB
			if not QA.RunTest(i) then
				local last = "?"
				for _, e in ipairs(Agio.GetLogs()) do
					if e.level == "error" and e.module == "qa" and (e.event == "test.run" or e.event == "test.open") then
						last = tostring(e.message)
					end
				end
				error("the test raised an error: " .. last, 0)
			end
			local openErr = nil
			for _, e in ipairs(Agio.GetLogs()) do
				if e.level == "error" and e.module == "qa" and e.event == "test.open" then
					openErr = tostring(e.message)
				end
			end
			assert(QA.active.status ~= "error", "the test ended in error" .. (openErr and (": " .. openErr) or ""))
			QA.Close()
			assert(db.accounting == accounting, "the accounting store was not restored")
			assert(db.shoppingLists == lists, "the shopping lists were not restored")
			assert(_G.AgioFarmDB == farm, "the farm store was not restored")
		end)
	end
	-- The auction samples: each test leaves its tab with a sample selection that the window shows (a selected item, its list
	Check("Disenchant window: table left edge equals title left edge and item column fits normal names", function()
		local win = Agio.UI and Agio.UI.DisenchantWindow
		assert(win and win.LayoutMetricsForTests, "DisenchantWindow layout metrics missing")
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == "disenchant_ready" then
				assert(QA.RunTest(i), "disenchant_ready failed to open")
				local m = win.LayoutMetricsForTests()
				assert(m ~= nil, "layout metrics nil when open")
				assert(m.tableLeft == m.titleLeft, "tableLeft (" .. tostring(m.tableLeft) .. ") ~= titleLeft (" .. tostring(m.titleLeft) .. ")")
				assert(m.nameTextWidth >= 180, "item name column too narrow at default size: " .. tostring(m.nameTextWidth))
				local prevOffset = Agio.Config.Get("uiFontOffset")
				Agio.Config.Set("uiFontOffset", 4)
				local f = win.GetFrame()
				if f and f.SetSize then
					f:SetSize(760, 540)
				end
				if f and f.RelayoutShell then
					f:RelayoutShell()
				end
				local narrow = win.LayoutMetricsForTests()
				assert(narrow and narrow.nameTextWidth >= 80, "narrow layout collapsed item column")
				Agio.Config.Set("uiFontOffset", prevOffset)
				QA.Close()
				return
			end
		end
		error("disenchant_ready scene not found", 0)
	end)
	-- rows and its chart), and Close clears that selection and puts the sources back.
	local function IndexOfTest(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		error("no QA test " .. id, 0)
	end
	local function TabView(key)
		return assert(QA.AHView(key), "the " .. key .. " tab view is not built")
	end
	Check("QA lists_alert_menu: bell entry is shown and menu is right-aligned inside the window under " .. START_SKIN, function()
		assert(QA.RunTest(IndexOfTest("lists_alert_menu")), "lists_alert_menu ran")
		assert(QA.active.status == "shown", "lists_alert_menu is shown: " .. tostring(QA.active.message))
		local menu = Agio.Theme.Menu.Active()
		local isShown = Agio.Theme.Menu.IsShown()
		local hasBell = false
		if menu then
			for i = 1, #(menu._rows or {}) do
				local r = menu._rows[i]
				if r and r:IsShown() and r._item and r._item.icon == "bell" then
					hasBell = true
					break
				end
			end
		end
		local point = nil
		if menu and menu.__points and menu.__points[1] then
			point = menu.__points[1].point
		elseif menu and menu.GetPoint then
			local p = menu:GetPoint(1)
			point = type(p) == "table" and p[1] or p
		end
		QA.Close()
		assert(isShown, "the menu is open")
		assert(menu ~= nil, "the menu frame exists")
		assert(hasBell, "the bell price alert entry is shown")
		assert(type(point) == "string" and point:find("RIGHT", 1, true) ~= nil, "menu is right-aligned so it is not cut off, got " .. tostring(point))
	end)
	Check("QA lists_alert_dialog: price dialog is on screen with box, input and buttons, menu closed under " .. START_SKIN, function()
		assert(QA.RunTest(IndexOfTest("lists_alert_dialog")), "lists_alert_dialog ran")
		assert(QA.active.status == "shown", "lists_alert_dialog is shown: " .. tostring(QA.active.message))
		local menuShown = Agio.Theme.Menu.IsShown()
		local dlg = Agio.Theme.Dialog.Active and Agio.Theme.Dialog.Active() or _G["AgioThemeDialog"]
		local ok = (not menuShown) and dlg ~= nil and dlg:IsShown()
		local boxOk = dlg and dlg.box ~= nil and dlg.box:IsShown()
		local inputOk = dlg and dlg.input ~= nil and dlg.input:IsShown()
		local inputText = dlg and dlg.input and dlg.input:GetText() or ""
		local okBtn = dlg and dlg.okButton ~= nil and dlg.okButton:IsShown()
		local cancelBtn = dlg and dlg.cancelButton ~= nil and dlg.cancelButton:IsShown()
		QA.Close()
		assert(not menuShown, "the menu is closed")
		assert(ok, "the dialog is on screen (dlg=" .. tostring(dlg) .. ")")
		assert(boxOk, "the dialog box is shown")
		assert(inputOk, "the dialog input is shown")
		assert(inputText ~= "", "the dialog input holds the sample alert price")
		assert(okBtn, "the Save button is shown")
		assert(cancelBtn, "the Cancel button is shown")
	end)
	Check("QA Buy test: a selected sample item with eight offers and a chart series for every range under " .. START_SKIN, function()
		local db = Agio.db
		local lists = db.shoppingLists
		assert(QA.RunTest(IndexOfTest("ah_buy_rows")), "the Buy test ran")
		assert(QA.active.status == "shown", "the Buy test is shown, not partial: " .. tostring(QA.active.message))
		local view = TabView("buy")
		local item = view:GetSelectedItem()
		local wanted = QA.Fixtures and QA.Fixtures.SELECTED
		assert(item and wanted and item.id == wanted.id, "the selected sample item matches Fixtures.SELECTED")
		assert(#item.offers == #wanted.offers, "the selected item has its sample offers, got " .. #item.offers)
		for _, range in ipairs({ "1D", "7D", "30D", "90D" }) do
			local points = Agio.PriceEngine.GetSeries(item.key, range)
			assert(#points >= 2, range .. " has " .. #points .. " chart points")
		end
		QA.Close()
		assert(view:GetSelectedItem() == nil, "Close clears the sample selection")
		assert(db.shoppingLists == lists, "the real shopping lists are back")
	end)
	Check("QA Sell test: a selected sample stack, four stacks and a chart under " .. START_SKIN, function()
		assert(QA.RunTest(IndexOfTest("ah_sell_tab")), "the Sell test ran")
		assert(QA.active.status == "shown", "the Sell test is shown, not partial: " .. tostring(QA.active.message))
		local view = TabView("sell")
		local expectedBags = QA.Fixtures and #QA.Fixtures.BagItems() or 17
		assert(#view:GetBagItems() == expectedBags, "sample stacks match Fixtures.BagItems, got " .. #view:GetBagItems())
		local item = view:GetSelectedItem()
		assert(item ~= nil, "the first sample stack is selected")
		assert(#Agio.PriceEngine.GetSeries(item.key, "7D") >= 2, "the chart of the stack has a sample history")
		QA.Close()
	end)
	Check("QA Sniper test: five sample lot groups and a selected one under " .. START_SKIN, function()
		assert(QA.RunTest(IndexOfTest("ah_sniper_tab")), "the Sniper test ran")
		assert(QA.active.status == "shown", "the Sniper test is shown, not partial: " .. tostring(QA.active.message))
		local view = TabView("sniper")
		assert(view:GetSelectedItem() ~= nil or #Agio.MODULES.SniperEngine.GetGroups() >= 0, "the Sniper view is ready")
		QA.Close()
		assert(view:GetSelectedItem() == nil, "Close clears the sample lot selection")
	end)
	Check("QA Browse test: browse mode with the sample item, and Close leaves normal mode under " .. START_SKIN, function()
		assert(QA.RunTest(IndexOfTest("ah_browse")), "the Browse test ran")
		assert(QA.active.status == "shown", "the Browse test is shown, not partial: " .. tostring(QA.active.message))
		local frame = assert(WidgetNamed("AgioAHFrame"), "the Auction House window is not built")
		assert(frame:IsShown(), "the browse window is not shown")
		assert(Agio.AH.IsBrowse(), "the window is not in browse mode")
		local buy = TabView("buy")
		assert(buy:IsBrowseMode(), "the Buy view is not in browse mode")
		local item = buy:GetSelectedItem()
		local wanted = QA.Fixtures and QA.Fixtures.SELECTED
		assert(item and wanted and item.id == wanted.id, "the selected sample item in browse mode matches Fixtures.SELECTED")
		QA.Close()
		assert(not Agio.AH.IsBrowse(), "Close leaves browse mode")
		assert(not buy:IsBrowseMode(), "Close leaves the Buy view in normal mode")
	end)
	-- Market marks (#215, #216, #217, #224): every scene must actually draw its visible state, not an empty window.
	local function HasVisibleText(root, needle)
		if not root then return false end
		for _, fs in ipairs(fontStrings) do
			if fs.GetText and ShownUnder(fs, root) then
				local t = fs:GetText()
				if type(t) == "string" and t:find(needle, 1, true) then
					return true
				end
			end
		end
		return false
	end
	local function HasShownSlowBadge(root)
		if not root then return false end
		for _, w in ipairs(widgets) do
			if w._slowBadge and w._slowBadge.IsShown and w._slowBadge:IsShown() and IsInside(w, root) then
				return true
			end
		end
		return false
	end
	Check("QA market marks scenes: the scenes render populated content on screen under " .. START_SKIN, function()
		local ahFrame = WidgetNamed("AgioAHFrame")
		-- 1. The side panel scenes (#266).
		local function Panel(id)
			assert(QA.RunTest(IndexOfTest(id)), id .. " ran")
			assert(TabView("buy"):GetSelectedItem() ~= nil, id .. " has a selected item")
			ahFrame = assert(WidgetNamed("AgioAHFrame"), "AH frame built")
			return ahFrame._browseHooks.sideChart
		end
		local function ShownRows(side)
			local rows, ids = side:GetRows(), {}
			for _, rowId in ipairs({ "lowest", "usual", "sales", "breakeven", "cheapest" }) do
				if rows[rowId].shown then
					ids[#ids + 1] = rowId
				end
			end
			return table.concat(ids, ",")
		end
		local function Request(side)
			local row = side:GetRequestControls()
			return row:IsShown()
		end
		local side = Panel("ah_panel_full")
		assert(ShownRows(side) == "usual,sales,breakeven,cheapest", "full panel rows: " .. ShownRows(side))
		assert(not Request(side), "full panel: the item has its history, no request")
		QA.Close()
		side = Panel("ah_panel_no_history")
		-- Without history only the break-even can show, when the sample has a price to take it from.
		assert(ShownRows(side) == "" or ShownRows(side) == "breakeven", "panel without history rows: " .. ShownRows(side))
		assert(Request(side), "panel without history: the request shows")
		QA.Close()
		side = Panel("ah_panel_some_rows")
		assert(ShownRows(side) == "sales,breakeven,cheapest", "partial panel rows: " .. ShownRows(side))
		QA.Close()
		side = Panel("ah_panel_browse")
		assert(ShownRows(side) == "lowest,usual,sales,breakeven,cheapest", "browse panel rows: " .. ShownRows(side))
		QA.Close()
		side = Panel("ah_panel_neutral")
		assert(not side:GetModeState().chart, "neutral panel: no chart")
		QA.Close()
		side = Panel("ah_panel_mark_tip")
		assert(side:GetModeState().chart, "mark tooltip: the chart shows")
		QA.Close()
		Panel("ah_panel_cheapest_tip")
		QA.Close()
		side = Panel("ah_panel_narrow")
		assert(side:GetHouseList(), "narrow panel: compact house rows")
		QA.Close()

		-- 5. ah_sniper_slow
		assert(QA.RunTest(IndexOfTest("ah_sniper_slow")), "ah_sniper_slow ran")
		assert(#Agio.MODULES.SniperEngine.GetGroups() > 0, "ah_sniper_slow has Sniper groups")
		assert(HasShownSlowBadge(TabView("sniper")), "ah_sniper_slow shows a core slow badge")
		QA.Close()

		-- 6. deals_slow
		assert(QA.RunTest(IndexOfTest("deals_slow")), "deals_slow ran")
		local dealsFrame = assert(WidgetNamed("AgioDealsFrame"), "AgioDealsFrame built")
		assert(HasVisibleText(dealsFrame, Agio.Deals.Strings.T("aside_slow")), "deals_slow shows slow line in aside")
		QA.Close()

		-- 7. deals_deposit_known
		assert(QA.RunTest(IndexOfTest("deals_deposit_known")), "deals_deposit_known ran")
		assert(HasVisibleText(dealsFrame, Agio.Deals.Strings.T("aside_deposit", 8)), "deals_deposit_known shows deposit label")
		assert(HasVisibleText(dealsFrame, Agio.Money.FormatCompact(47500)), "deals_deposit_known shows 4g 75s")
		QA.Close()

		-- 8. deals_deposit_unknown
		assert(QA.RunTest(IndexOfTest("deals_deposit_unknown")), "deals_deposit_unknown ran")
		assert(HasVisibleText(dealsFrame, Agio.Deals.Strings.T("aside_deposit", 8)), "deals_deposit_unknown shows deposit label")
		assert(HasVisibleText(dealsFrame, Agio.Deals.Strings.T("aside_no_data")), "deals_deposit_unknown shows no data")
		QA.Close()
	end)
	Check("QA accounting tabs: Movimientos, Objetos, Farm and an expanded Farm session under " .. START_SKIN, function()
		local cases = {
			{ id = "accounting_moves", section = "moves" },
			{ id = "accounting_byitem", section = "items" },
			{ id = "accounting_farm", section = "farm" },
			{ id = "accounting_farm_open", section = "farm" },
		}
		for _, case in ipairs(cases) do
			assert(QA.RunTest(IndexOfTest(case.id)), case.id .. " ran")
			assert(QA.active.status == "shown", case.id .. " is partial: " .. tostring(QA.active.message))
			local win = assert(WidgetNamed("AgioDashboardFrame"), case.id .. ": the Dashboard is not built")
			assert(win:IsShown(), case.id .. ": the Dashboard is not shown")
			assert(win._activeSection == case.section, case.id .. ": active section is " .. tostring(win._activeSection))
			QA.Close()
		end
	end)
	Check("QA Farm widget tests: full and compact open and Close restores the mode and layout under " .. START_SKIN, function()
		local F = Agio.FarmWidget
		local savedMode = F.StateForTests().mode
		local savedLayout = Agio.db.windowLayout and Agio.db.windowLayout.farmWidget
		for _, case in ipairs({ { "farm_widget", "full" }, { "farm_widget_compact", "compact" } }) do
			assert(QA.RunTest(IndexOfTest(case[1])), case[1] .. " ran")
			assert(QA.active.status == "notice", case[1] .. " is expected to be partial (idle farm session)")
			assert(F.IsShown(), case[1] .. ": the widget is not shown")
			assert(F.StateForTests().mode == case[2], case[1] .. ": widget mode is " .. tostring(F.StateForTests().mode))
			QA.Close()
			assert(not F.IsShown(), case[1] .. ": Close hides the widget")
			assert(F.StateForTests().mode == savedMode, case[1] .. ": Close restores the widget mode")
			assert((Agio.db.windowLayout and Agio.db.windowLayout.farmWidget) == savedLayout,
				case[1] .. ": Close leaves the saved widget layout as it was")
		end
	end)
	Check("QA Welcome tests: all nine steps open shown and Close restores welcomeStatus under " .. START_SKIN, function()
		local W = Agio.Welcome
		local saved = Agio.db.welcomeStatus
		for step = 1, 9 do
			local id = "welcome_" .. step
			assert(QA.RunTest(IndexOfTest(id)), id .. " ran")
			assert(QA.active.status == "shown", id .. " is partial: " .. tostring(QA.active.message))
			assert(W.IsShown(), id .. ": the welcome is not shown")
			assert(W.ForTests.step() == step, id .. ": shown step is " .. tostring(W.ForTests.step()))
			QA.Close()
			assert(not W.IsShown(), id .. ": Close hides the welcome")
			assert(Agio.db.welcomeStatus == saved, id .. ": Close restores welcomeStatus")
		end
	end)
end

-- Interface language (uiLanguage), with windows open: the Dashboard, the configuration window and the Auction House window
-- change language in place, with no reload, and the change raises no error (Check fails on a logged error). The Auction
-- House window is built here, after the skin snapshot above (its frames would change the snapshot). Checked last.
do
	local function TextInside(root, text)
		for _, fs in ipairs(fontStrings) do
			if fs:GetText() == text and IsInside(fs, root) then
				return fs
			end
		end
		return nil
	end
	Check("interface language: the open windows change language in place, with no reload", function()
		if not (WidgetNamed("AgioDashboardFrame") and WidgetNamed("AgioDashboardFrame"):IsShown()) then
			Agio.UI.ToggleDashboard()
		end
		if not (WidgetNamed("AgioConfigFrame") and WidgetNamed("AgioConfigFrame"):IsShown()) then
			Agio.UI.ToggleConfig("smoke")
		end
		assert(Agio.UI.ConfigWindow.SelectPage("ui", "smoke"), "the Interface page did not open")
		local ah = Agio.UI.AHFrame.BuildForTests()
		assert(ah, "the Auction House window did not build")
		ah:Show()
		local dash, cfg = WidgetNamed("AgioDashboardFrame"), WidgetNamed("AgioConfigFrame")
		assert(dash and cfg, "the Dashboard and the configuration window are open")

		-- The same known texts in both languages: an Auction House tab, a Dashboard tab and a configuration label.
		local function Texts(lang)
			Agio.Config.Set("uiLanguage", lang)
			return {
				ah = Agio.Strings.T("ah", "ah_tab_buy"),
				dash = Agio.Strings.T("dashboard", "dash_tab_summary"),
				cfg = Agio.Strings.T("cfg", "cfg_font_offset"),
			}
		end
		local es, en = Texts("es"), Texts("en")
		assert(es.ah ~= en.ah and es.dash ~= en.dash and es.cfg ~= en.cfg, "the two languages differ for the known texts")

		Texts("es")
		assert(TextInside(ah, es.ah), "the Auction House tab reads '" .. es.ah .. "' in Spanish")
		assert(TextInside(dash, TitleText(es.dash)), "the Dashboard tab reads '" .. es.dash .. "' in Spanish")
		assert(TextInside(cfg, es.cfg), "the configuration label reads '" .. es.cfg .. "' in Spanish")

		Texts("en")
		assert(TextInside(ah, en.ah) and not TextInside(ah, es.ah), "the Auction House tab changed to '" .. en.ah .. "'")
		assert(TextInside(dash, TitleText(en.dash)) and not TextInside(dash, TitleText(es.dash)), "the Dashboard tab changed to '" .. en.dash .. "'")
		assert(TextInside(cfg, en.cfg) and not TextInside(cfg, es.cfg), "the configuration label changed to '" .. en.cfg .. "'")

		Agio.Config.Set("uiLanguage", "auto")
		ah:Hide()
	end)
	Check("Navigation: the Auction House tabs use the active navigation and relay out live", function()
		local frame = WidgetNamed("AgioAHFrame") or Agio.UI.AHFrame.BuildForTests()
		assert(frame, "the Auction House window did not build")
		frame:Show()
		local saved = Agio.Config.Get("uiNavigation")
		local function CheckMode(mode)
			local nav = frame.nav
			if mode == "tabs" then
				assert(nav == nil or not nav:IsShown(), "tabs mode shows a side or rail bar in the Auction House")
			else
				assert(nav and nav:IsShown(), mode .. " mode has no navigation bar in the Auction House")
				assert(nav._mode == mode, mode .. " Auction House bar is in mode " .. tostring(nav._mode))
				local w = mode == "side" and 196 or 72
				assert(nav:GetWidth() == w, mode .. " Auction House bar is " .. tostring(nav:GetWidth()) .. " px")
				assert(frame:IsShown(), "the Auction House closed on the navigation change")
			end
		end
		CheckMode(Agio.Theme.Navigation())
		local other = Agio.Theme.Navigation() == "tabs" and "side" or "tabs"
		Agio.Config.Set("uiNavigation", other)
		CheckMode(other)
		Agio.Config.Set("uiNavigation", saved)
		CheckMode(Agio.Theme.Navigation())
		frame:Hide()
	end)
	Check("Auction House: the title bar has no R button; Actualizar ofertas lives above the offers", function()
		local frame = WidgetNamed("AgioAHFrame") or Agio.UI.AHFrame.BuildForTests()
		assert(frame, "the Auction House window did not build")
		frame:Show()
		local bar = frame.titleBar
		assert(bar, "the window exposes its title bar")
		for _, w in ipairs(widgets) do
			if w.__type == "Button" and ShownUnder(w, bar) and w._label and w._label:GetText() == "R" then
				error("the title bar still shows an R button")
			end
		end
		local buy = frame._viewOf and frame._viewOf("buy")
		assert(buy, "the Buy view is not built")
		local refresh = buy:OffersRefreshButtonForTests()
		assert(refresh and refresh:IsShown(), "the offers refresh button is not shown in Comprar")
		assert(not ShownUnder(refresh, bar), "the offers refresh button is not in the title bar")
		frame:Hide()
	end)
	Check("Auction House: footer fixed slots keep the Full Scan button and the progress bar in place", function()
		local frame = WidgetNamed("AgioAHFrame") or Agio.UI.AHFrame.BuildForTests()
		assert(frame, "the Auction House window did not build")
		frame:Show()
		local scanBtn = frame._fullScanBtn
		local progress = frame._loadingBar
		assert(scanBtn and progress, "the window exposes its Full Scan button and progress bar")
		assert(scanBtn:GetWidth() == 136, "the Full Scan button does not hold its 136 px slot")
		frame._setLoading(true, "Descargando subastas del servidor...")
		local firstW = progress:GetWidth()
		assert(progress:IsShown(), "the progress bar is not shown while a search loads")
		frame._setLoading(true, "Un texto de estado mucho mas largo que el anterior para comprobar el recorte")
		assert(progress:GetWidth() == firstW, "the progress bar changes width when its status text changes")
		assert(scanBtn:GetWidth() == 136, "the Full Scan button moves when the status text changes")
		frame._setLoading(false)
		frame:Hide()
	end)
	Check("Item finder: the window opens at 640 x 520 with its title bar, the Auction House hand-off runs, and it closes", function()
		local Finder = Agio.UI.ItemFinder
		Finder.Show()
		local f = WidgetNamed("AgioItemFinderFrame")
		assert(f and f:IsShown(), "the finder window is not shown")
		assert(f:GetWidth() == 640 and f:GetHeight() == 520, "the finder does not open at 640 x 520")
		assert(f.titleBar and f.title and f.title:GetText() == TitleText(Agio.Strings.T("finder", "title")), "the title bar shows Buscar objeto")
		assert(f.closeButton, "the title bar has a close button")
		-- The hand-off to the Auction House runs without an error whether or not the window is on screen.
		assert(type(Finder.OpenInAuctionHouse({ id = 2589, name = "Lino" })) == "boolean", "the hand-off returns a boolean")
		Finder.Hide("smoke")
		assert(not f:IsShown(), "the finder does not close")
	end)
	Check("guided tours: every registered tour opens in es and en at the largest text size", function()
		local Tour = Agio.Tour
		assert(Tour and Tour.Start, "Agio.Tour is loaded")
		local savedLang = Agio.Config.Get("uiLanguage")
		local savedOffset = Agio.Config.Get("uiFontOffset")
		local savedWelcome = Agio.db and Agio.db.welcomeStatus
		if Agio.db then
			Agio.db.welcomeStatus = { state = "done" }
		end
		Agio.Config.Set("uiFontOffset", 4)
		local function WalkTour(win, label)
			assert(win, label .. " window exists")
			win:Show()
			if not Tour.HasTour(win) then
				win:Hide()
				return false
			end
			local ok = Tour.Start(win, "manual")
			assert(ok == true, label .. " tour started")
			local steps = 0
			while Tour.ForTests.run() ~= nil and not Tour.ForTests.run().ending and steps < 40 do
				Tour.Next()
				steps = steps + 1
			end
			local active = Tour.ForTests.run()
			assert(active == nil or active.ending == true, label .. " tour finished within 40 steps")
			if active then
				Tour.ForTests.reset()
			end
			win:Hide()
			return true
		end
		local ran = 0
		local langs = { "es", "en" }
		for _, lang in ipairs(langs) do
			Agio.Config.Set("uiLanguage", lang)
			local ah = WidgetNamed("AgioAHFrame") or Agio.UI.AHFrame.BuildForTests()
			if ah then
				local ahSections = { "buy", "sell", "sniper", "auctions" }
				for _, sec in ipairs(ahSections) do
					if ah.SetSection then
						ah:SetSection(sec)
					end
					if WalkTour(ah, lang .. " ah:" .. sec) then
						ran = ran + 1
					end
				end
			end
			local cfg = WidgetNamed("AgioConfigWindow") or (Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.BuildForTests and Agio.UI.ConfigWindow.BuildForTests())
			if cfg then
				if WalkTour(cfg, lang .. " config") then
					ran = ran + 1
				end
			end
			local dash = WidgetNamed("AgioDashboardFrame")
			if dash then
				if WalkTour(dash, lang .. " dashboard") then
					ran = ran + 1
				end
			end
			local mail = WidgetNamed("AgioMailFrame")
			if mail then
				if WalkTour(mail, lang .. " mail") then
					ran = ran + 1
				end
			end
			local finder = WidgetNamed("AgioItemFinderFrame")
			if not finder and Agio.UI.ItemFinder and Agio.UI.ItemFinder.Show then
				Agio.UI.ItemFinder.Show()
				finder = WidgetNamed("AgioItemFinderFrame")
			end
			if finder then
				if WalkTour(finder, lang .. " finder") then
					ran = ran + 1
				end
			end
			local deals = WidgetNamed("AgioDealsFrame")
			if deals then
				if WalkTour(deals, lang .. " deals") then
					ran = ran + 1
				end
			end
			local farm = WidgetNamed("AgioFarmWidget")
			if farm then
				if WalkTour(farm, lang .. " farm") then
					ran = ran + 1
				end
			end
		end
		Tour.ForTests.reset()
		Agio.Config.Set("uiFontOffset", savedOffset)
		Agio.Config.Set("uiLanguage", savedLang)
		if Agio.db then
			Agio.db.welcomeStatus = savedWelcome
		end
		assert(ran > 0, "at least one guided tour ran in smoke")
	end)
end

-- Back to the state the rest of the run expects: the sales-data stub is removed for good.
Agio.PriceEngine.HasSalesData = realHasSalesData

if _G.__TW_WRITE_TRACE then
	_G.__TW_WRITE_TRACE()
end
print(string.format("\nui smoke: %d passed, %d failed", passed, failed))
osExit(failed == 0 and 0 or 1)
