-- Frame stand-in of the WoW client for the configuration window tests (tests/config_*.lua, the item catalog block).
-- The window is built against these widget methods (the ones it calls, any other Capitalised key is a no-op), its
-- globals are replaced and restored by InstallClient / RestoreGlobals. Loaded with loadfile, returns the fixture:
--   local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

local Fixture = {}

local function Noop() end
local created = {}
local nextId = 0

local saved = {} -- globals replaced by the stub, restored by RestoreGlobals
local M = {}     -- widget methods; any other Capitalised key is a no-op (WoW widget methods)
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then
return v
	end
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
return Noop
	end
	return nil
end

local function Attach(obj, parent)
	obj.__parent = parent
	obj.__children = {}
	if parent and parent.__children then
parent.__children[#parent.__children + 1] = obj
	end
	created[#created + 1] = obj
	return obj
end

local function NewPiece(kind, parent)
	return Attach(setmetatable({
__type = kind, __scripts = {}, __shown = true, __text = "", __w = 0, __h = 0,
__points = {}, __alpha = 1, __events = {},
	}, Meta), parent)
end

local function NewFrame(frameType, name, parent, template)
	nextId = nextId + 1
	local f = NewPiece(frameType or "Frame", parent)
	f.__name, f.__template, f.__id = name, template, nextId
	f.__h, f.__w = 100, 100
	if name then
saved[#saved + 1] = { name, rawget(_G, name) }
_G[name] = f
	end
	return f
end

function M:SetScript(event, fn) self.__scripts[event] = fn end
function M:GetScript(event) return self.__scripts[event] end
function M:HookScript(event, fn)
	local prev = self.__scripts[event]
	self.__scripts[event] = function(...)
if prev then prev(...) end
return fn(...)
	end
end
function M:RegisterEvent(event) self.__events[event] = true end
-- As the client: a show that changes nothing on screen runs no OnShow, and a frame that comes on screen runs its own and then
-- the one of every shown child.
local function RunOnShow(frame)
	if frame.__scripts.OnShow then frame.__scripts.OnShow(frame) end
	for _, child in ipairs(frame.__children) do
		if child.__shown then RunOnShow(child) end
	end
end
function M:Show()
	if self.__shown then return end
	self.__shown = true
	if self:IsVisible() then RunOnShow(self) end
end
function M:Hide()
	self.__shown = false
	if self.__scripts.OnHide then self.__scripts.OnHide(self) end
end
function M:IsShown() return self.__shown == true end
function M:IsVisible()
	local cur = self
	while cur do
		if cur.__shown == false then return false end
		cur = cur.__parent
	end
	return true
end
function M:SetShown(v) if v then self:Show() else self:Hide() end end
function M:SetSize(w, h)
	self.__w, self.__h = w or 0, h or 0
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self) end
end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetObjectType() return self.__type end
function M:IsObjectType(t) return self.__type == t end
function M:GetParent() return self.__parent end
function M:GetName() return self.__name end
-- As the client, when a test asks for it (Fixture.ClientRegions): texts and textures are regions, not children.
local clientRegions = false
local REGION = { FontString = true, Texture = true, MaskTexture = true }
local function Split(frame, regions)
	local out = {}
	for _, child in ipairs(frame.__children) do
		if (REGION[child.__type] == true) == regions then out[#out + 1] = child end
	end
	return unpack(out)
end
function M:GetChildren()
	if clientRegions then return Split(self, false) end
	return unpack(self.__children)
end
function M:GetRegions()
	if clientRegions then return Split(self, true) end
end
function M:GetNumChildren() return #self.__children end
function M:GetFrameLevel() return 1 end
function M:GetScale() return 1 end
function M:GetEffectiveScale() return 1 end
function M:GetAlpha() return self.__alpha or 1 end
function M:SetAlpha(a) self.__alpha = a end
function M:IsMouseEnabled() return true end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:SetAttribute(k, v) self.__attrs = self.__attrs or {}; self.__attrs[k] = v end
function M:GetAttribute(k) return self.__attrs and self.__attrs[k] end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateMaskTexture() return NewPiece("MaskTexture", self) end
function M:ClearAllPoints() self.__points = {} end
function M:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], p[2], p[3], p[4], p[5]
end
function M:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then
rel, relPoint, x, y = self.__parent, point, rel, relPoint
	end
	if rel == nil then rel = self.__parent end
	local entry = { point, rel, relPoint or point, x or 0, y or 0 }
	local replaced = false
	for i, p in ipairs(self.__points) do
if p[1] == point then
	self.__points[i] = entry
	replaced = true
end
	end
	if not replaced then self.__points[#self.__points + 1] = entry end
end
function M:GetBottom() return 0 end
function M:GetTop() return self:GetBottom() + self.__h end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end
function M:EnableMouse() end
function M:SetClipsChildren() end
function M:SetFrameStrata() end
function M:RegisterForDrag() end
function M:RegisterForClicks() end
function M:EnableMouseWheel() end

local function SetGlobal(name, value)
	saved[#saved + 1] = { name, rawget(_G, name) }
	_G[name] = value
end
local function RestoreGlobals()
	for i = #saved, 1, -1 do
local entry = saved[i]
if entry.restore then
	entry.restore()
else
	_G[entry[1]] = entry[2]
end
	end
	saved = {}
end

local function InstallClient()
	SetGlobal("CreateFrame", NewFrame)
	SetGlobal("UIParent", NewFrame("Frame", "UIParent"))
	SetGlobal("Minimap", NewFrame("Frame", "Minimap"))
	SetGlobal("GameTooltip", NewFrame("GameTooltip", "GameTooltip"))
	SetGlobal("UISpecialFrames", {})
	SetGlobal("SlashCmdList", {})
	SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = Noop })
	SetGlobal("GameMenuFrame", nil)
	SetGlobal("Settings", nil)
	SetGlobal("SettingsPanel", nil)
	SetGlobal("InterfaceOptions_AddCategory", nil)
	SetGlobal("HideUIPanel", function(frame) frame:Hide() end)
	SetGlobal("hooksecurefunc", function(tbl, name, hook)
local orig = tbl[name]
tbl[name] = function(...)
	local r = { orig(...) }
	hook(...)
	return unpack(r)
end
	end)
end

local function Subtree(root, out)
	out = out or {}
	out[#out + 1] = root
	for _, child in ipairs(root.__children or {}) do
Subtree(child, out)
	end
	return out
end

local function FindFrame(name)
	for i = #created, 1, -1 do
if created[i].__name == name then return created[i] end
	end
	return nil
end

-- A widget counts as visible when it and every ancestor up to `root` are shown.
local function ShownUnder(w, root)
	local cur = w
	while cur do
if cur.__shown == false then return false end
if cur == root then return true end
cur = cur.__parent
	end
	return false
end

-- The texts of the widgets under `root` that are visible on screen.
local function VisibleTexts(root)
	local out = {}
	for _, w in ipairs(Subtree(root)) do
if w.__text and w.__text ~= "" and ShownUnder(w, root) then
	out[w.__text] = w
end
	end
	return out
end

-- The first widget under `root` whose text is `text`, shown or not.
local function FindText(root, text)
	for _, w in ipairs(Subtree(root)) do
if w.__text == text then return w end
	end
	return nil
end

Fixture.Noop = Noop
Fixture.InstallClient = InstallClient
Fixture.RestoreGlobals = RestoreGlobals
Fixture.NewFrame = NewFrame
Fixture.FindFrame = FindFrame
Fixture.Subtree = Subtree
Fixture.ShownUnder = ShownUnder
Fixture.VisibleTexts = VisibleTexts
Fixture.FindText = FindText
function Fixture.ClientRegions(on) clientRegions = on == true end
function Fixture.Reset()
	created = {}
	clientRegions = false
end

return Fixture
