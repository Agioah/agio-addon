-- Profession menu (ProfessionMenu.lua): the list of the advisor's profession picker. Opening a profession is protected
-- (C_TradeSkillUI.OpenTradeSkill is blocked for addons), so each row is a secure button that casts the profession's own spell,
-- as the tabs of the game's window do: the player's click opens it.
-- The menu is a frame of its own under UIParent, placed by coordinates: a frame that holds secure buttons is protected, and so
-- would be every frame it is a child of or anchored to. It never opens in combat, and it closes when combat starts.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local ProfessionMenu = {}
Agio.UI.ProfessionMenu = ProfessionMenu

local PAD, ROW_H, MIN_W, GAP = 5, 30, 200, 4
local ICON, ICON_GAP, CHECK = 18, 9, 14

---@class ProfMenuItem
---@field id number the profession's skill line
---@field label string the profession
---@field icon number|string|nil
---@field spellID number|nil the profession's spell; a row without it only closes the menu
---@field active boolean|nil the open profession

---@class ProfMenuRow: Button
---@field _icon Texture
---@field _label FontString
---@field _check Texture
---@field _item ProfMenuItem|nil
---@field SetAttribute fun(self: ProfMenuRow, name: string, value: any) of the client's secure buttons

local menu = nil ---@type Frame|nil
local catcher = nil ---@type Frame|nil
local rows = {} ---@type ProfMenuRow[]
local beforeOpen = nil ---@type fun(item: ProfMenuItem)|nil

---@return boolean
local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

--- Closes the menu. In combat the client refuses to hide it, but it is always closed before combat starts.
function ProfessionMenu.Hide()
	if catcher then
		catcher:Hide()
	end
	if menu and not InCombat() then
		menu:Hide()
	end
end

---@return boolean
function ProfessionMenu.IsShown()
	return menu ~= nil and menu:IsShown() == true
end

---@return Frame
local function EnsureMenu()
	if menu then
		return menu
	end
	catcher = _G.CreateFrame("Frame", nil, _G.UIParent)
	catcher:SetAllPoints(_G.UIParent)
	catcher:SetFrameStrata("DIALOG")
	catcher:EnableMouse(true)
	catcher:SetScript("OnMouseDown", ProfessionMenu.Hide)
	catcher:Hide()
	menu = _G.CreateFrame("Frame", nil, _G.UIParent)
	menu:SetFrameStrata("TOOLTIP")
	menu:SetClampedToScreen(true)
	menu:EnableMouse(true)
	menu:Hide()
	Agio.Theme.Paint(menu, "menu")
	return menu
end

---@param index number
---@return ProfMenuRow
local function EnsureRow(index)
	local row = rows[index]
	if row then
		return row
	end
	local Theme = Agio.Theme
	row = _G.CreateFrame("Button", nil, EnsureMenu(), "SecureActionButtonTemplate") --[[@as ProfMenuRow]]
	-- One action per click, on the release, whatever the player's "cast on key down" option says.
	row:RegisterForClicks("LeftButtonUp")
	row:SetAttribute("useOnKeyDown", false)
	row:SetHeight(ROW_H)
	row._icon = row:CreateTexture(nil, "ARTWORK")
	row._icon:SetSize(ICON, ICON)
	row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row._icon:SetPoint("LEFT", row, "LEFT", 10, 0)
	row._label = Theme.CreateText(row, "body", "text")
	row._label:SetPoint("LEFT", row._icon, "RIGHT", ICON_GAP, 0)
	row._check = row:CreateTexture(nil, "ARTWORK")
	row._check:SetSize(CHECK, CHECK)
	row._check:SetPoint("RIGHT", row, "RIGHT", -10, 0)
	Theme.Icon(row._check, "check", "acc")
	row:SetScript("OnEnter", function(self)
		Theme.Paint(self, "menu.item", { hover = true, disabled = false })
	end)
	row:SetScript("OnLeave", function(self)
		Theme.Paint(self, "menu.item", { hover = false, disabled = false })
	end)
	row:SetScript("PreClick", function(self)
		if self._item and self._item.spellID and not self._item.active and beforeOpen then
			Agio.SafeCall("prof.menu", "beforeOpen", beforeOpen, self._item)
		end
	end)
	row:SetScript("PostClick", ProfessionMenu.Hide)
	rows[index] = row
	return row
end

--- Shows the menu under `anchor` (above it when there is no room). Returns false, showing nothing, in combat.
---@param anchor Frame
---@param items ProfMenuItem[]
---@param onOpen fun(item: ProfMenuItem)|nil runs on the click, just before the profession's spell is cast
---@return boolean shown
function ProfessionMenu.Show(anchor, items, onOpen)
	if InCombat() or #items == 0 then
		return false
	end
	local Theme = Agio.Theme
	local m = EnsureMenu()
	beforeOpen = onOpen
	local width = MIN_W
	for i = 1, #items do
		local item, row = items[i], EnsureRow(i)
		row._item = item
		local cast = item.spellID ~= nil and not item.active
		row:SetAttribute("type", cast and "spell" or nil)
		row:SetAttribute("spell", cast and item.spellID or nil)
		row._icon:SetTexture(item.icon or 134400)
		Theme.Text.Apply(row._label, "body", item.active and "acc" or "text")
		row._label:SetText(item.label)
		row._check:SetShown(item.active == true)
		Theme.Paint(row, "menu.item", { hover = false, disabled = false })
		width = math.max(width, 10 + ICON + ICON_GAP + (Theme.MeasureText(row._label) or 0) + ICON_GAP + CHECK + 10 + PAD * 2)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", m, "TOPLEFT", PAD, -PAD - (i - 1) * ROW_H)
		row:SetPoint("TOPRIGHT", m, "TOPRIGHT", -PAD, -PAD - (i - 1) * ROW_H)
		row:Show()
	end
	for i = #items + 1, #rows do
		rows[i]:Hide()
	end
	local height = #items * ROW_H + PAD * 2
	m:SetSize(width, height)
	-- The anchor's place in UIParent's units.
	local scale = (anchor:GetEffectiveScale() or 1) / (_G.UIParent:GetEffectiveScale() or 1)
	local left, bottom, top = (anchor:GetLeft() or 0) * scale, (anchor:GetBottom() or 0) * scale, (anchor:GetTop() or 0) * scale
	m:ClearAllPoints()
	if bottom - height - GAP < 0 then
		m:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", left, top + GAP)
	else
		m:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", left, bottom - GAP)
	end
	assert(catcher, "ProfessionMenu catcher not built"):Show()
	m:Show()
	Theme.Text.OnContainerShown(m)
	return true
end

--- The rows on screen (tests).
---@return ProfMenuRow[]
function ProfessionMenu.RowsForTests()
	local out = {}
	for i = 1, #rows do
		if rows[i]:IsShown() then
			out[#out + 1] = rows[i]
		end
	end
	return out
end

--- Forgets the built menu, so the next test builds it on its own client.
function ProfessionMenu.ResetForTests()
	menu, catcher, rows, beforeOpen = nil, nil, {}, nil
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	-- Sent just before the lockdown: the menu can still be hidden.
	Agio.Events.RegisterWoWEvent("PLAYER_REGEN_DISABLED", ProfessionMenu.Hide)
end

return ProfessionMenu
