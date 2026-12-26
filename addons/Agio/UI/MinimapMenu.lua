local Agio = _G.Agio or {}
_G.Agio = Agio

-- The menu of the minimap button, opened by its left click (issue #41). It lists the entries the modules registered
-- (Agio.Modules.RegisterMinimapMenuEntry) in their order, a separator and the core's "Settings" entry. It is built here, once,
-- and drawn by the active skin: a popup box, the skin's icons (Agio.Theme.Icons) and the skin's row hover tint. It closes on a
-- choice, on a click outside it or on the button's second left click (the mouse buttons are polled while it is shown, no
-- key handler), on Escape (the shell's UISpecialFrames) and on a skin change. It stays on screen (clamped).
-- It is drawn above the other windows (FULLSCREEN_DIALOG, top level, raised on every open) and it opens with a short fade and
-- slide (one AnimationGroup, skipped when the player's animations are off). Its children have no strata of their own.
local Theme = Agio.Theme
local MinimapMenu = {}
Agio.UI.MinimapMenu = MinimapMenu

local FRAME_NAME = "AgioMinimapMenu"
local LOG = "minimap"
local MENU_STRATA = "FULLSCREEN_DIALOG"
local OPEN_SEC = 0.12
local SLIDE_PX = 6
local PAD = 8
local HEADER_H = 26
local ROW_H = 26
local SEP_H = 9
local ICON = 16
local GAP = 8
local MIN_W = 200
local MAX_W = 360
local ANCHOR_GAP = 4
local ROW_INSET = 4

Agio.Strings.Register("minimap", {
	menu_title = { es = "Agio", en = "Agio" },
	menu_settings = { es = "Configuración", en = "Settings" },
	menu_find_item = { es = "Buscar objeto", en = "Find item" },
	tooltip_title = { es = "Agio", en = "Agio" },
	tooltip_left = { es = "Clic principal: abrir el menú desplegable", en = "Left click: open the drop-down menu" },
})

-- The width of a text as the client measures it. A text that is not measured yet reads as 0 (the test stub has no measure;
-- the client always gives one).
local function TextWidth(fs)
	return (fs.GetStringWidth and fs:GetStringWidth()) or 0
end

---@param key string a key of the minimap namespace
---@return string
local function Text(key)
	return Agio.Strings.T("minimap", key)
end

local menu ---@type AgioMinimapMenuFrame nil until the first open
local header ---@type FontString set when the menu is created
local rows = {} ---@type AgioMinimapMenuRow[] pooled, reused by position
local separators = {} ---@type Texture[] pooled
local items = {} -- the items of the open menu: { kind = "entry"|"separator", key, label, hint, tag, icon, onClick }
local anchorButton = nil ---@type Frame|nil the minimap button the menu is shown under
local closeReason = nil ---@type string|nil why the menu is being hidden, for the log

---@class AgioMinimapMenuFrame: Frame
---@field _openGroup AnimationGroup|nil the open animation (OpenGroup), created on the first open that animates
---@class AgioMinimapMenuRow: Button
---@field _hl Texture the hover tint
---@field _icon Texture the entry's icon, drawn by the skin
---@field _label FontString the entry's text
---@field _tag FontString the small tag after the text
---@field _hint FontString the dim text at the right
---@field _item table|nil the item the row shows

local function OnChosen(item)
	Agio.Log("info", LOG, "menu.chosen", "Minimap menu entry chosen", { entry = item.key })
	MinimapMenu.Hide("chosen")
	if item.onClick then
		Agio.SafeCall(LOG, "menu." .. item.key, item.onClick)
	end
end

local function OpenSettings()
	if Agio.UI.OpenConfig then
		Agio.UI.OpenConfig("minimap")
	end
end

-- The entries offered now, then a separator and the core's Settings entry. The separator is drawn only when a module entry
-- is offered, so a client with no module shows Settings alone.
-- The item finder (Agio.UI.ItemFinder) is a core entry: first in the menu, never Sync-gated, opened as Ctrl+F does.
local function OpenItemFinder()
	if Agio.UI.ItemFinder and Agio.UI.ItemFinder.Toggle then
		Agio.UI.ItemFinder.Toggle()
	end
end

local function BuildItems()
	local out = {
		{ kind = "entry", key = "item_finder", label = Text("menu_find_item"), icon = "menu_search", onClick = OpenItemFinder },
	}
	local modules = Agio.Modules.MinimapMenuEntries()
	for _, entry in ipairs(modules) do
		out[#out + 1] = {
			kind = "entry",
			key = entry.key,
			label = entry.label,
			hint = entry.hint,
			tag = entry.tag,
			tagRole = entry.tagRole,
			icon = entry.icon,
			onClick = entry.onClick,
		}
	end
	local devTools = Agio.DevTools and Agio.DevTools.MenuEntries and Agio.DevTools.MenuEntries() or {}
	for _, tool in ipairs(devTools) do
		out[#out + 1] = {
			kind = "entry",
			key = "devtool_" .. tool.key,
			label = tool.label,
			icon = "code",
			onClick = function()
				if Agio.DevTools and Agio.DevTools.Open then
					Agio.DevTools.Open(tool.key)
				end
			end,
		}
	end
	if #modules > 0 or #devTools > 0 then
		out[#out + 1] = { kind = "separator" }
	end
	out[#out + 1] = { kind = "entry", key = "settings", label = Text("menu_settings"), icon = "menu_settings", onClick = OpenSettings }
	return out
end

-- The items the menu offers now, in order (tests read them; the menu draws the same list).
MinimapMenu.Items = BuildItems

-- Closes the menu when a mouse button is down outside it and outside the minimap button (the button's own click toggles it).
local function CloseWhenClickedAway(self)
	if not (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton") or IsMouseButtonDown("MiddleButton")) then
		return
	end
	if self:IsMouseOver() or (anchorButton and anchorButton:IsMouseOver()) then
		return
	end
	MinimapMenu.Hide("outside")
end

local function CreateRow()
	local row = CreateFrame("Button", nil, menu)
	---@cast row AgioMinimapMenuRow
	row:SetHeight(ROW_H)
	row:RegisterForClicks("LeftButtonUp")

	row._hl = row:CreateTexture(nil, "BACKGROUND")
	row._hl:SetAllPoints()
	row._hl:Hide()

	row._icon = row:CreateTexture(nil, "ARTWORK")
	row._icon:SetSize(ICON, ICON)
	row._icon:SetPoint("LEFT", row, "LEFT", PAD, 0)

	row._label = Agio.Theme.CreateText(row, "text", 12)
	row._label:SetPoint("LEFT", row._icon, "RIGHT", GAP, 0)
	row._label:SetJustifyH("LEFT")
	row._label:SetWordWrap(false)

	row._tag = Agio.Theme.CreateText(row, "good", 9)
	row._tag:SetPoint("LEFT", row._label, "RIGHT", GAP, 0)
	row._tag:SetWordWrap(false)

	row._hint = Agio.Theme.CreateText(row, "dim", 10)
	row._hint:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	row._hint:SetJustifyH("RIGHT")
	row._hint:SetWordWrap(false)

	row:SetScript("OnEnter", function(self) self._hl:Show() end)
	row:SetScript("OnLeave", function(self) self._hl:Hide() end)
	row:SetScript("OnClick", function(self)
		if self._item then
			OnChosen(self._item)
		end
	end)
	return row
end

local function RowAt(i)
	local row = rows[i]
	if not row then
		row = CreateRow()
		rows[i] = row
	end
	return row
end

local function SeparatorAt(i)
	local sep = separators[i]
	if not sep then
		sep = menu:CreateTexture(nil, "ARTWORK")
		separators[i] = sep
	end
	return sep
end

-- Fills a row with an entry: its icon (redrawn by the skin on every change), its texts and its hover tint.
local function FillRow(row, item)
	row._item = item
	Agio.Theme.Icons.Bind(row._icon, item.icon, { tint = "text" })
	Agio.Theme.Color(row._hl, "rowHover", 1, 1, 1, 0.10)
	row._label:SetText(item.label)
	if item.tag then
		row._tag:SetText(item.tag)
		-- The tag's tone is a text role: "good" (green, the skin's) or "warn" (the skin's warning colour).
		Agio.Theme.Text.Apply(row._tag, item.tagRole or "good", 9)
		row._tag:Show()
	else
		row._tag:Hide()
	end
	if item.hint then
		row._hint:SetText(item.hint)
		row._hint:Show()
	else
		row._hint:Hide()
	end
	row._hl:Hide()
end

-- The width a row needs: its icon, its text, and its tag and hint when they show.
local function RowWidth(row)
	local w = PAD + ICON + GAP + TextWidth(row._label) + PAD
	if row._tag:IsShown() then
		w = w + GAP + TextWidth(row._tag)
	end
	if row._hint:IsShown() then
		w = w + GAP + TextWidth(row._hint)
	end
	return w
end

-- Draws the items: the texts in the client language now, the width the widest row needs (within MIN_W and MAX_W), the rows and
-- the separators. It runs on every open and after every change of the text size.
local function Render()
	if not menu then
		return
	end
	header:SetText(Text("menu_title"))

	local rowCount, sepCount = 0, 0
	for _, item in ipairs(items) do
		if item.kind == "separator" then
			sepCount = sepCount + 1
			SeparatorAt(sepCount):Show()
		else
			rowCount = rowCount + 1
			local row = RowAt(rowCount)
			FillRow(row, item)
			row:Show()
		end
	end
	for i = rowCount + 1, #rows do
		rows[i]:Hide()
	end
	for i = sepCount + 1, #separators do
		separators[i]:Hide()
	end

	local width = TextWidth(header) + 2 * PAD
	for i = 1, rowCount do
		width = math.max(width, RowWidth(rows[i]))
	end
	width = math.min(math.max(width, MIN_W), MAX_W)
	menu:SetWidth(width)

	local y = -(PAD + HEADER_H)
	rowCount, sepCount = 0, 0
	for _, item in ipairs(items) do
		if item.kind == "separator" then
			sepCount = sepCount + 1
			local sep = SeparatorAt(sepCount)
			Agio.Theme.Color(sep, "menuSeparator", 1, 1, 1, 0.14)
			sep:ClearAllPoints()
			sep:SetPoint("TOPLEFT", menu, "TOPLEFT", PAD, y - SEP_H / 2)
			sep:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -PAD, y - SEP_H / 2)
			sep:SetHeight(1)
			y = y - SEP_H
		else
			rowCount = rowCount + 1
			local row = rows[rowCount]
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", menu, "TOPLEFT", ROW_INSET, y)
			row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -ROW_INSET, y)
			y = y - ROW_H
		end
	end

	menu:SetHeight(-y + PAD)
end

-- Places the menu under the minimap button. `lift` pixels higher: the open slide starts that much above the final place.
---@param f AgioMinimapMenuFrame
---@param anchor Frame
---@param lift number
local function PlaceUnder(f, anchor, lift)
	f:ClearAllPoints()
	f:SetPoint("TOP", anchor, "BOTTOM", 0, -ANCHOR_GAP + lift)
end

-- The open animation of the menu, one AnimationGroup on the menu frame: an Alpha from 0 to 1 and a Translation of SLIDE_PX
-- down into its place, both OPEN_SEC long. A client translation leaves the frame when it ends, so the menu is placed at its
-- final place and fully opaque when the group finishes. Created on the first animated open; nil when the client has no
-- animation groups (the offline tests), and then the menu just shows.
---@param f AgioMinimapMenuFrame
---@return AnimationGroup|nil
local function OpenGroup(f)
	if f._openGroup then
		return f._openGroup
	end
	if type(f.CreateAnimationGroup) ~= "function" then
		return nil
	end
	local ok, group = Agio.SafeCall(LOG, "menu.open.createGroup", f.CreateAnimationGroup, f)
	if not ok or not group then
		return nil
	end
	local fade = group:CreateAnimation("Alpha")
	fade:SetOrder(1)
	fade:SetFromAlpha(0)
	fade:SetToAlpha(1)
	fade:SetDuration(OPEN_SEC)
	if fade.SetSmoothing then
		fade:SetSmoothing("OUT")
	end
	local slide = group:CreateAnimation("Translation")
	slide:SetOrder(1)
	slide:SetOffset(0, -SLIDE_PX)
	slide:SetDuration(OPEN_SEC)
	if slide.SetSmoothing then
		slide:SetSmoothing("OUT")
	end
	group:SetScript("OnFinished", function()
		if anchorButton then
			PlaceUnder(f, anchorButton, 0)
		end
		f:SetAlpha(1)
	end)
	f._openGroup = group
	return group
end

local function CreateMenu()
	if menu then
		return menu
	end
	local f = CreateFrame("Frame", FRAME_NAME, UIParent) --[[@as AgioMinimapMenuFrame]]
	f:SetFrameStrata(MENU_STRATA)
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	Theme.Paint(f, "popup", { kind = "box" })
	f:Hide()

	header = Agio.Theme.CreateText(f, "accent", 12)
	header:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -PAD)
	header:SetJustifyH("LEFT")

	f:SetScript("OnHide", function(self)
		if self._openGroup and self._openGroup.Stop then
			self._openGroup:Stop()
		end
		Agio.Log("debug", LOG, "menu.closed", "Minimap menu closed", { reason = closeReason or "hidden" })
		closeReason = nil
	end)
	f:SetScript("OnUpdate", CloseWhenClickedAway)

	menu = f
	Agio.Theme.Windows.Register("minimap_menu", { frame = f, close = function() MinimapMenu.Hide("style") end })
	Agio.Theme.Window.RegisterEscClose(f)
	-- A change of the text size changes the widths: the open menu measures itself again.
	Agio.Theme.OnFontsChanged(function()
		if menu and menu:IsShown() then
			Render()
		end
	end)
	Agio.Log("debug", LOG, "menu.created", "Minimap menu created", {})
	return f
end

--- True while the menu is shown.
---@return boolean
function MinimapMenu.IsShown()
	return menu ~= nil and menu:IsShown() == true
end

--- Shows the menu under the minimap button `anchor`, with the entries offered now. A second open while the open animation
--- runs restarts it: the menu is shown at once, never waits for the animation.
---@param anchor Frame the minimap button
function MinimapMenu.Open(anchor)
	local f = CreateMenu()
	anchorButton = anchor
	items = BuildItems()
	Render()
	local animate = Agio.Motion ~= nil and Agio.Motion.AnimationsEnabled ~= nil and Agio.Motion.AnimationsEnabled() == true
	local group = animate and OpenGroup(f) or nil
	if group then
		group:Stop()
		PlaceUnder(f, anchor, SLIDE_PX)
		f:SetAlpha(0)
		f:Show()
		group:Play()
	else
		PlaceUnder(f, anchor, 0)
		f:SetAlpha(1)
		f:Show()
	end
	Agio.Theme.Text.OnContainerShown(f)
	f:Raise()
	Agio.Log("debug", LOG, "menu.opened", "Minimap menu opened", { entries = #items, animated = group ~= nil })
end

--- Hides the menu. `reason` is logged: "chosen", "outside", "button", "style" or "hidden" (the default, e.g. Escape).
---@param reason string|nil
function MinimapMenu.Hide(reason)
	if not MinimapMenu.IsShown() then
		return
	end
	closeReason = reason
	menu:Hide()
end

--- The minimap button's left click: opens the menu, or closes it when it is shown.
---@param anchor Frame the minimap button
function MinimapMenu.Toggle(anchor)
	if MinimapMenu.IsShown() then
		MinimapMenu.Hide("button")
		return
	end
	MinimapMenu.Open(anchor)
end

return MinimapMenu
