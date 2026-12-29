---@meta
-- Client widget classes (the frame and region objects CreateFrame and the regions return). Hand-written: each method is
-- declared with the parameters the client takes, optional ones marked `?`. Only the methods the addon calls are declared;
-- add a method here when LuaLS reports it as an undefined field.
-- Hierarchy (as the client): Region > ScriptRegion > Frame > Button > CheckButton, and Region > ScriptRegion > Texture >
-- Line, Region > ScriptRegion > FontString; Frame > EditBox, ScrollFrame, Slider, StatusBar, GameTooltip, Cooldown.

---@alias FramePoint "TOPLEFT"|"TOP"|"TOPRIGHT"|"LEFT"|"CENTER"|"RIGHT"|"BOTTOMLEFT"|"BOTTOM"|"BOTTOMRIGHT"
---@alias FrameStrata "BACKGROUND"|"LOW"|"MEDIUM"|"HIGH"|"DIALOG"|"FULLSCREEN"|"FULLSCREEN_DIALOG"|"TOOLTIP"
---@alias DrawLayer "BACKGROUND"|"BORDER"|"ARTWORK"|"OVERLAY"|"HIGHLIGHT"

---@class Region
Region = {}

---@param alpha number
function Region:SetAlpha(alpha) end

---@return number
function Region:GetAlpha() end

function Region:Show() end

function Region:Hide() end

---@param shown boolean
function Region:SetShown(shown) end

---@return boolean
function Region:IsShown() end

---@return boolean
function Region:IsVisible() end

---@return number
function Region:GetWidth() end

---@return number
function Region:GetHeight() end

---@param width number
function Region:SetWidth(width) end

---@param height number
function Region:SetHeight(height) end

---@param width number
---@param height number
function Region:SetSize(width, height) end

---@return number width
---@return number height
function Region:GetSize() end

---@return number
function Region:GetTop() end

---@return number
function Region:GetBottom() end

---@return number
function Region:GetLeft() end

---@return number
function Region:GetRight() end

---@return number x
---@return number y
function Region:GetCenter() end

---@return Frame
function Region:GetParent() end

---@param parent Region|nil
function Region:SetParent(parent) end

---@return number
function Region:GetEffectiveScale() end

---@param scale number
function Region:SetScale(scale) end

---@return string
function Region:GetName() end

---@class ScriptRegion: Region
ScriptRegion = {}

---@overload fun(self: ScriptRegion, point: FramePoint, offsetX?: number, offsetY?: number)
---@param point FramePoint
---@param relativeTo? Region
---@param relativePoint? FramePoint
---@param offsetX? number
---@param offsetY? number
function ScriptRegion:SetPoint(point, relativeTo, relativePoint, offsetX, offsetY) end

function ScriptRegion:ClearAllPoints() end

---@param relativeTo? Region
function ScriptRegion:SetAllPoints(relativeTo) end

---@param index? integer
---@return FramePoint point
---@return Region relativeTo
---@return FramePoint relativePoint
---@return number offsetX
---@return number offsetY
function ScriptRegion:GetPoint(index) end

---@class MaskTexture: Texture

---@class Texture: ScriptRegion
Texture = {}

---@param file? string|number
---@param horizWrap? string
---@param vertWrap? string
function Texture:SetTexture(file, horizWrap, vertWrap) end

---@return string|number|nil
function Texture:GetTexture() end

---@param r number
---@param g number
---@param b number
---@param a? number
function Texture:SetColorTexture(r, g, b, a) end

---@param atlas string
---@param useAtlasSize? boolean
---@return boolean
function Texture:SetAtlas(atlas, useAtlasSize) end

---@param left number
---@param right number
---@param top number
---@param bottom number
function Texture:SetTexCoord(left, right, top, bottom) end

---@return number left
---@return number right
---@return number top
---@return number bottom
function Texture:GetTexCoord() end

---@param r number
---@param g number
---@param b number
---@param a? number
function Texture:SetVertexColor(r, g, b, a) end

---@param desaturated boolean
function Texture:SetDesaturated(desaturated) end

---@param blendMode "DISABLE"|"BLEND"|"ALPHAKEY"|"ADD"|"MOD"
function Texture:SetBlendMode(blendMode) end

---@param tile boolean
function Texture:SetHorizTile(tile) end

---@param tile boolean
function Texture:SetVertTile(tile) end

---@param orientation string
---@param minColor table
---@param maxColor table
function Texture:SetGradient(orientation, minColor, maxColor) end

---@param orientation "HORIZONTAL"|"VERTICAL"
---@param minColor table
---@param maxColor table
function Texture:SetGradientAlpha(orientation, minColor, maxColor) end

---@param maskTexture Texture
function Texture:AddMaskTexture(maskTexture) end

---@param left number
---@param right number
---@param top number
---@param bottom number
function Texture:SetTextureSliceMargins(left, right, top, bottom) end

---@class ChatFrame: Frame
ChatFrame = {}

---@param text string
---@param r? number
---@param g? number
---@param b? number
---@param id? integer
function ChatFrame:AddMessage(text, r, g, b, id) end

---@class Line: Texture
Line = {}

---@param x number
---@param y number
---@param relX? number
---@param relY? number
function Line:SetStartPoint(x, y, relX, relY) end

---@param x number
---@param y number
---@param relX? number
---@param relY? number
function Line:SetEndPoint(x, y, relX, relY) end

---@param thickness number
function Line:SetThickness(thickness) end

---@class FontString: ScriptRegion
FontString = {}

---@param text string|number|nil
function FontString:SetText(text) end

---@return string
function FontString:GetText() end

---@param r number
---@param g number
---@param b number
---@param a? number
function FontString:SetTextColor(r, g, b, a) end

---@return number r
---@return number g
---@return number b
---@return number a
function FontString:GetTextColor() end

---@param justify "LEFT"|"CENTER"|"RIGHT"
function FontString:SetJustifyH(justify) end

---@param justify "TOP"|"MIDDLE"|"BOTTOM"
function FontString:SetJustifyV(justify) end

---@return "LEFT"|"CENTER"|"RIGHT"
function FontString:GetJustifyH() end

---@return "TOP"|"MIDDLE"|"BOTTOM"
function FontString:GetJustifyV() end

---@return table|nil
function FontString:GetFontObject() end

---@param wrap boolean
function FontString:SetWordWrap(wrap) end

---@return number
function FontString:GetNumLines() end

---@param spacing number
function FontString:SetSpacing(spacing) end

---@param nonSpaceWrap boolean
function FontString:SetNonSpaceWrap(nonSpaceWrap) end

---@param font string
---@param height number
---@param flags? string
---@return boolean
function FontString:SetFont(font, height, flags) end

---@param fontObject table|string
function FontString:SetFontObject(fontObject) end

---@return string font
---@return number height
---@return string flags
function FontString:GetFont() end

---@return number
function FontString:GetStringWidth() end

---@return number
function FontString:GetStringHeight() end

---@param x number
---@param y number
function FontString:SetShadowOffset(x, y) end

---@param r number
---@param g number
---@param b number
---@param a? number
function FontString:SetShadowColor(r, g, b, a) end

---@param maxLines integer
function FontString:SetMaxLines(maxLines) end

---@class Animation
Animation = {}

---@param alpha number
function Animation:SetFromAlpha(alpha) end

---@param alpha number
function Animation:SetToAlpha(alpha) end

---@param x number
---@param y number
function Animation:SetScaleFrom(x, y) end

---@param x number
---@param y number
function Animation:SetScaleTo(x, y) end

---@param x number
---@param y number
function Animation:SetOffset(x, y) end

---@param duration number
function Animation:SetDuration(duration) end

---@param order integer
function Animation:SetOrder(order) end

---@param smoothing "NONE"|"IN"|"OUT"|"IN_OUT"|"OUT_IN"
function Animation:SetSmoothing(smoothing) end

---@param delay number
function Animation:SetStartDelay(delay) end

---@param delay number
function Animation:SetEndDelay(delay) end

---@class AnimationGroup
AnimationGroup = {}

function AnimationGroup:Play() end

function AnimationGroup:Stop() end

---@return boolean
function AnimationGroup:IsPlaying() end

---@param looping "NONE"|"REPEAT"|"BOUNCE"
function AnimationGroup:SetLooping(looping) end

---@param animationType? string
---@return Animation
function AnimationGroup:CreateAnimation(animationType) end

---@param scriptType "OnFinished"|"OnLoop"|"OnPlay"|"OnPause"|"OnStop"
---@param handler fun(self: AnimationGroup)|nil
function AnimationGroup:SetScript(scriptType, handler) end

---@class Frame: ScriptRegion
Frame = {}

---@param scriptType string
---@param handler function|nil
function Frame:SetScript(scriptType, handler) end

---@param scriptType string
---@return function|nil
function Frame:GetScript(scriptType) end

---@param scriptType string
---@param handler function
function Frame:HookScript(scriptType, handler) end

---@param event string
function Frame:RegisterEvent(event) end

---@param event string
function Frame:UnregisterEvent(event) end

function Frame:UnregisterAllEvents() end

---@param enable boolean
function Frame:SetMotionScriptsWhileDisabled(enable) end

---@param ... string
function Frame:RegisterForClicks(...) end

---@param ... string
function Frame:RegisterForDrag(...) end

---@param enable boolean
function Frame:EnableMouse(enable) end

---@param enable boolean
function Frame:EnableMouseWheel(enable) end

---@param enable boolean
function Frame:EnableKeyboard(enable) end

---@param propagate boolean
function Frame:SetPropagateKeyboardInput(propagate) end

---@return boolean
function Frame:IsMouseOver() end

---@return boolean
function Frame:IsMouseEnabled() end

---@param movable boolean
function Frame:SetMovable(movable) end

---@param resizable boolean
function Frame:SetResizable(resizable) end

---@param minWidth number
---@param minHeight number
---@param maxWidth? number
---@param maxHeight? number
function Frame:SetResizeBounds(minWidth, minHeight, maxWidth, maxHeight) end

-- Older resize calls (fallback used when SetResizeBounds is missing).
---@param minWidth number
---@param minHeight number
function Frame:SetMinResize(minWidth, minHeight) end

---@param maxWidth number
---@param maxHeight number
function Frame:SetMaxResize(maxWidth, maxHeight) end

---@param clamped boolean
function Frame:SetClampedToScreen(clamped) end

---@return boolean
function Frame:IsClampedToScreen() end

---@param button? string
function Frame:StartMoving(button) end

---@param anchor? string
function Frame:StartSizing(anchor) end

function Frame:StopMovingOrSizing() end

---@param strata FrameStrata
function Frame:SetFrameStrata(strata) end

---@return FrameStrata
function Frame:GetFrameStrata() end

---@param level integer
function Frame:SetFrameLevel(level) end

---@return integer
function Frame:GetFrameLevel() end

function Frame:Raise() end

---@param toplevel boolean
function Frame:SetToplevel(toplevel) end

---@return boolean
function Frame:IsToplevel() end

---@param name string
---@return any
function Frame:GetAttribute(name) end

---@param clips boolean
function Frame:SetClipsChildren(clips) end

---@param id integer
function Frame:SetID(id) end

---@return integer
function Frame:GetID() end

---@param left number
---@param right number
---@param top number
---@param bottom number
function Frame:SetHitRectInsets(left, right, top, bottom) end

---@param name? string
---@param layer? DrawLayer
---@param template? string
---@param subLayer? integer
---@return Texture
function Frame:CreateTexture(name, layer, template, subLayer) end

---@param name? string
---@param layer? DrawLayer
---@param template? string
---@param subLayer? integer
---@return FontString
function Frame:CreateFontString(name, layer, template, subLayer) end

---@param name? string
---@param layer? DrawLayer
---@param template? string
---@param subLayer? integer
---@return MaskTexture
function Frame:CreateMaskTexture(name, layer, template, subLayer) end

---@param name? string
---@param layer? DrawLayer
---@param template? string
---@param subLayer? integer
---@return Line
function Frame:CreateLine(name, layer, template, subLayer) end

---@param name? string
---@param template? string
---@return AnimationGroup
function Frame:CreateAnimationGroup(name, template) end

---@param backdrop table|nil
function Frame:SetBackdrop(backdrop) end

---@param r number
---@param g number
---@param b number
---@param a? number
function Frame:SetBackdropColor(r, g, b, a) end

---@param r number
---@param g number
---@param b number
---@param a? number
function Frame:SetBackdropBorderColor(r, g, b, a) end

---@return Region ...
function Frame:GetChildren() end

---@return Region ...
function Frame:GetRegions() end

---@class Button: Frame
Button = {}

---@param enabled boolean
function Button:SetEnabled(enabled) end

---@return boolean
function Button:IsEnabled() end

function Button:Enable() end

function Button:Disable() end

---@param text string|number|nil
function Button:SetText(text) end

---@return string
function Button:GetText() end

---@return FontString
function Button:GetFontString() end

---@param fontString FontString
function Button:SetFontString(fontString) end

---@param fontObject table|string
function Button:SetNormalFontObject(fontObject) end

---@param fontObject table|string
function Button:SetHighlightFontObject(fontObject) end

---@param fontObject table|string
function Button:SetDisabledFontObject(fontObject) end

---@param texture string|number|nil
function Button:SetNormalTexture(texture) end

---@return Texture
function Button:GetNormalTexture() end

---@param texture string|number|nil
function Button:SetHighlightTexture(texture) end

---@param texture string|number|nil
function Button:SetPushedTexture(texture) end

---@param texture string|number|nil
function Button:SetDisabledTexture(texture) end

---@param x number
---@param y number
function Button:SetPushedTextOffset(x, y) end

---@param state "normal"|"pushed"|"disabled"
function Button:SetButtonState(state) end

---@return string
function Button:GetButtonState() end

---@class CheckButton: Button
CheckButton = {}

---@param checked boolean
function CheckButton:SetChecked(checked) end

---@return boolean
function CheckButton:GetChecked() end

---@class EditBox: Frame
EditBox = {}

---@param text string
---@param ignoreChangedText? boolean
function EditBox:SetText(text, ignoreChangedText) end

---@return string
function EditBox:GetText() end

function EditBox:SetFocus() end

function EditBox:ClearFocus() end

---@return boolean
function EditBox:HasFocus() end

---@param start? integer
---@param finish? integer
function EditBox:HighlightText(start, finish) end

---@param position integer
function EditBox:SetCursorPosition(position) end

---@return integer
function EditBox:GetCursorPosition() end

---@param autoFocus boolean
function EditBox:SetAutoFocus(autoFocus) end

---@param justify "LEFT"|"CENTER"|"RIGHT"
function EditBox:SetJustifyH(justify) end

---@param justify "TOP"|"MIDDLE"|"BOTTOM"
function EditBox:SetJustifyV(justify) end

---@param maxLetters integer
function EditBox:SetMaxLetters(maxLetters) end

---@param multiLine boolean
function EditBox:SetMultiLine(multiLine) end

---@param numeric boolean
function EditBox:SetNumeric(numeric) end

---@param left number
---@param right number
---@param top number
---@param bottom number
function EditBox:SetTextInsets(left, right, top, bottom) end

---@param fontObject table|string
function EditBox:SetFontObject(fontObject) end

---@class ScrollFrame: Frame
---@field ScrollBar Slider|nil the vertical bar that UIPanelScrollFrameTemplate creates
ScrollFrame = {}

---@param child Frame
function ScrollFrame:SetScrollChild(child) end

---@return Frame
function ScrollFrame:GetScrollChild() end

---@param offset number
function ScrollFrame:SetVerticalScroll(offset) end

---@return number
function ScrollFrame:GetVerticalScroll() end

---@return number
function ScrollFrame:GetVerticalScrollRange() end

---@param offset number
function ScrollFrame:SetHorizontalScroll(offset) end

---@return number
function ScrollFrame:GetHorizontalScroll() end

function ScrollFrame:UpdateScrollChildRect() end

---@class Slider: Frame
Slider = {}

---@param value number
function Slider:SetValue(value) end

---@return number
function Slider:GetValue() end

---@param min number
---@param max number
function Slider:SetRange(min, max) end

---@param min number
---@param max number
function Slider:SetMinMaxValues(min, max) end

---@return number min
---@return number max
function Slider:GetMinMaxValues() end

---@param step number
function Slider:SetValueStep(step) end

---@param obey boolean
function Slider:SetObeyStepOnDrag(obey) end

---@param orientation "HORIZONTAL"|"VERTICAL"
function Slider:SetOrientation(orientation) end

---@param texture string|number|Texture
function Slider:SetThumbTexture(texture) end

---@return Texture
function Slider:GetThumbTexture() end

---@class StatusBar: Frame
StatusBar = {}

---@param value number
function StatusBar:SetValue(value) end

---@return number
function StatusBar:GetValue() end

---@param min number
---@param max number
function StatusBar:SetMinMaxValues(min, max) end

---@param r number
---@param g number
---@param b number
---@param a? number
function StatusBar:SetStatusBarColor(r, g, b, a) end

---@param texture string|number
function StatusBar:SetStatusBarTexture(texture) end

---@return Texture
function StatusBar:GetStatusBarTexture() end

---@class Cooldown: Frame
Cooldown = {}

---@param start number
---@param duration number
---@param modRate? number
function Cooldown:SetCooldown(start, duration, modRate) end

function Cooldown:Clear() end

---@param hide boolean
function Cooldown:SetHideCountdownNumbers(hide) end

---@param drawEdge boolean
function Cooldown:SetDrawEdge(drawEdge) end

---@param drawSwipe boolean
function Cooldown:SetDrawSwipe(drawSwipe) end

---@class GameTooltip: Frame
GameTooltip = {}

---@param owner Region
---@param anchor? string
---@param offsetX? number
---@param offsetY? number
function GameTooltip:SetOwner(owner, anchor, offsetX, offsetY) end

---@param text string
---@param r? number
---@param g? number
---@param b? number
---@param wrap? boolean
function GameTooltip:AddLine(text, r, g, b, wrap) end

---@param leftText string
---@param rightText string
---@param r? number
---@param g? number
---@param b? number
function GameTooltip:AddDoubleLine(leftText, rightText, r, g, b) end

---@param itemID integer
function GameTooltip:SetItemByID(itemID) end

---@param bag integer
---@param slot integer
function GameTooltip:SetBagItem(bag, slot) end

---@param hyperlink string
function GameTooltip:SetHyperlink(hyperlink) end

---@param text string
---@param r? number
---@param g? number
---@param b? number
---@param a? number
---@param wrap? boolean
function GameTooltip:SetText(text, r, g, b, a, wrap) end

function GameTooltip:ClearLines() end

---@return boolean
function GameTooltip:IsOwned(owner) end

---@return string|nil name
---@return string|nil link
---@return integer|nil itemID
function GameTooltip:GetItem() end

-- A bag slot button of the client's bag frames.
---@class ContainerItemButton: Button
local ContainerItemButton = {}

---@return integer bag
function ContainerItemButton:GetBagID() end
