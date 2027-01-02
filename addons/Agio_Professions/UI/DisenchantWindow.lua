-- Disenchant window (DisenchantWindow.lua, #203): two-block layout matching Professions and the approved mockup.
-- Left: grid of disenchantable bag items worth more in materials than at auction (no row action buttons; only the small
-- icon-only ignore button to hide an item permanently). A click on a row opens the materials it can give under it. Right: next item breakdown, ONE secure button ("Disenchant next"),
-- list totals and session obtained materials. Opened with /ag disenchant.
-- The rule above all others: a click never acts on an item that the player did not see as the next one. Every event that may
-- change the item turns the button off at once; one fresh read of the bags in the next frame arms it again, and only when
-- Agio.DisenchantGate says that the item was seen.
-- With the window closed, zero bag/loot/lock/cast/combat events are registered and no frame exists at login.
-- Spec: docs/spec/08-PROFESSIONS-HUB.md section 13.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local DisenchantWindow = {}
Agio.UI.DisenchantWindow = DisenchantWindow

local LOG = "disenchant"
local FRAME_NAME = "AgioDisenchantFrame"
local LAYOUT_KEY = "disenchant"
local ASIDE_W = 248
local PAD_X = 0
local HEADER_H = 26
local ROW_H = 34
local WHEEL_ROWS = 3
local RECHECK_SEC = 1 -- an uncertain target is read again after this long
local ICON_SIZE = 22
local NEXT_ICON_SIZE = 32
local ACTION_ICON = 16
local ACTION_RIGHT = -8
local CHEVRON = 12
local CHEVRON_RIGHT = -31 -- the chevron sits left of the hide icon
local NAME_X = 10
local TEXT_X = NAME_X + ICON_SIZE + 8 -- where the name of a row starts
local NEED_MIN_NAME = 120 -- a need goes beside the name while the name keeps this much, and under it otherwise
local MAT_ICON = 16
local MAT_H = 22 -- a line of the materials block, at least
local MAT_TOP, MAT_BOTTOM = 3, 5 -- the block's room above its first line and under its last one
local QUALITY_RETRY_SEC, QUALITY_RETRIES = 0.5, 6 -- the client loads the quality of a material on request
local ASIDE_SPARE = 10 -- the session may use this much of the margin over the footer
local SESSION_TOP, SESSION_GAP = 10, 6 -- over the first row of the session, and between its rows: three materials fit at 540 px
local OFF_ALPHA = 0.55

local BLOCKED_TEXT_KEYS = {
	no_enchanting = "de_blocked_no_enchanting",
	low_skill = "de_blocked_low_skill",
	in_combat = "de_blocked_in_combat",
	bags_full = "de_blocked_bags_full",
	loot_open = "de_blocked_loot_open",
	casting = "de_blocked_casting",
	target_uncertain = "de_blocked_target_uncertain",
	new_target = "de_blocked_new_target",
	sets_unreadable = "de_blocked_sets_unreadable",
	spell_waiting = "de_blocked_spell_waiting",
	empty = "de_blocked_empty",
}

local WATCHED_EVENTS = {
	"BAG_UPDATE_DELAYED",
	"ITEM_LOCK_CHANGED",
	"PLAYER_EQUIPMENT_CHANGED",
	"EQUIPMENT_SETS_CHANGED",
	"LOOT_OPENED",
	"LOOT_CLOSED",
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_FAILED_QUIET",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_SUCCEEDED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP",
	"PLAYER_REGEN_DISABLED",
}

-- The end of a cast, as the gate names it.
local CAST_END = {
	UNIT_SPELLCAST_STOP = "stopped",
	UNIT_SPELLCAST_CHANNEL_STOP = "stopped",
	UNIT_SPELLCAST_SUCCEEDED = "succeeded",
	UNIT_SPELLCAST_FAILED = "failed",
	UNIT_SPELLCAST_FAILED_QUIET = "failed",
	UNIT_SPELLCAST_INTERRUPTED = "interrupted",
}

---@class DisenchantRowFrame: Button
---@field _iconBox Frame
---@field _icon Texture
---@field _name FontString
---@field _need FontString
---@field _chev Texture
---@field _ah FontString
---@field _value FontString
---@field _diff FontString
---@field _ignore Button
---@field _restore Button
---@field _sel Texture
---@field _sep Texture
---@field _open boolean|nil what the chevron shows
---@field _item DisenchantRow|{ itemID: number, name: string, icon: number|string|nil, quality: number|nil }|nil

---@class DisenchantMaterialRowFrame: Frame
---@field _bg Texture
---@field _iconBox Frame
---@field _icon Texture
---@field _name FontString
---@field _amount FontString
---@field _chance FontString
---@field _sep Texture
---@field _material DisenchantMaterialLine|nil

-- What the grid draws, in order: a row, and under the open one a line for each material.
---@class DisenchantEntry
---@field item table|nil
---@field material DisenchantMaterialLine|nil
---@field top number the room above the content of a material line
---@field last boolean|nil the last material of its block
---@field h number

local frame = nil ---@type AgioThemeWindowFrame|nil
local eventFrame = nil ---@type Frame|nil
local secureBtn = nil ---@type DisenchantSecureButton|nil
local isOpen = false
local lootOpenFlag = false
local pendingClose = false -- closed during the combat lockdown: it ends at PLAYER_REGEN_ENABLED
local refreshPending = false -- a read of the bags waits for the next frame
local readAgain = false -- the next read marks the target uncertain: a click found another item
local wakeAt = nil ---@type number|nil when a wait ends by itself
local gate = nil ---@type DisenchantGateState|nil
local scrollOffset = 0 -- entries of the grid above its first one
local openId = nil ---@type string|nil the item whose materials are open (DisenchantGate.Identity)
local openLines = {} ---@type DisenchantMaterialLine[]
local qualityTries = 0
local hiddenView = false -- the grid shows the hidden items, to restore them
local currentPlan = nil ---@type DisenchantPlan|nil
local session = nil ---@type { count: number, materials: table<number, number> }|nil
local dataOverride = nil ---@type { bagItems: DisenchantBagItem[], state: DisenchantState, equipmentSet?: table<string, boolean>, hidden?: table<number, boolean>, hiddenView?: boolean, setsUnreadable?: boolean, reason?: string, openItem?: number, session?: { count: number, materials: table<number, number> } }|nil
local lastSubtitle = nil ---@type string|nil
local ui = {} ---@type table<string, any>
local rows = {} ---@type DisenchantRowFrame[]
local matRows = {} ---@type DisenchantMaterialRowFrame[]
local sessionRows = {} ---@type { l: FontString, v: FontString }[]
local sessionSummary = nil ---@type table|nil
local asideStack = {} ---@type { region: table, gap: number }[] the aside from its top to the first session row, with the gap over each

local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

local function Log(level, event, msg, data)
	if Agio.Log then
		Agio.Log(level, LOG, event, msg, data)
	end
end

local function Money(value)
	return Agio.Money.FormatCompact(tonumber(value) or 0)
end

local function SignedMoney(value)
	return Agio.Money.FormatCompact(tonumber(value) or 0, true)
end

local function HiddenStore()
	if dataOverride and type(dataOverride.hidden) == "table" then
		return dataOverride.hidden
	end
	if type(Agio.db) ~= "table" then
		return {}
	end
	if type(Agio.db.disenchantHidden) ~= "table" then
		Agio.db.disenchantHidden = {}
	end
	return Agio.db.disenchantHidden
end

local function SetHidden(itemID, hidden)
	if type(itemID) ~= "number" then
		return
	end
	local store = HiddenStore()
	if hidden then
		store[itemID] = true
		Log("info", "item.hidden", "Item hidden from Disenchant window", { itemID = itemID })
	else
		store[itemID] = nil
		Log("info", "item.unhidden", "Item restored to Disenchant window", { itemID = itemID })
	end
end

local function ColorName(fs, quality)
	local Theme = Agio.Theme
	if quality and Theme.QualityColor then
		fs:SetTextColor(Theme.QualityColor(quality))
	else
		local tc = Theme.Token("text")
		Theme.SetTextColor(fs, tc[1], tc[2], tc[3], tc[4])
	end
end

local function ColorGain(fs, diff)
	local Theme = Agio.Theme
	local role = (diff or 0) > 0 and "green" or ((diff or 0) < 0 and "red" or "muted")
	local c = Theme.Token(role)
	Theme.SetTextColor(fs, c[1], c[2], c[3], c[4])
end

local function Now()
	return type(_G.GetTime) == "function" and _G.GetTime() or 0
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function After(seconds, fn)
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(seconds, function()
			Agio.SafeCall(LOG, "window.timer", fn)
		end)
	end
end

local function UnregisterEvents()
	if eventFrame then
		eventFrame:UnregisterAllEvents()
	end
end

--- Reads the bags once in the next frame, however many events ask for it.
local function ScheduleRefresh()
	if refreshPending then
		return
	end
	refreshPending = true
	After(0, function()
		refreshPending = false
		DisenchantWindow.Refresh()
	end)
end

--- Something may have changed the item: the button is off until the bags are read again.
local function Invalidate(reason)
	Agio.UI.DisenchantButton.Clear(secureBtn, reason)
	ScheduleRefresh()
end

--- Reads the bags again when a wait ends, `seconds` from now. An earlier read already set covers it.
local function WakeIn(seconds, now)
	local due = now + math.max(0.01, seconds)
	if wakeAt and wakeAt <= due and wakeAt > now then
		return
	end
	wakeAt = due
	After(due - now, function()
		if wakeAt == due then
			wakeAt = nil
			DisenchantWindow.Refresh()
		end
	end)
end

---@param row DisenchantRow|nil
local function NotifyRefused(row)
	if row then
		Agio.Kit.Notify(T("de_refused_toast", row.name), "warn")
	end
end

---@param event string
---@param unit any
---@param castGUID any
---@param spellID any
local function OnEvent(event, unit, castGUID, spellID)
	if pendingClose then
		if event == "PLAYER_REGEN_ENABLED" then
			DisenchantWindow.FinishClose()
		end
		return
	end
	if not isOpen or not gate then
		return
	end
	if event == "PLAYER_REGEN_DISABLED" then
		-- Sent before the lockdown: the last moment to clear the button and to hide a window that holds a secure one.
		DisenchantWindow.Close("combat_start")
		return
	end
	if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
		if unit ~= "player" then
			return
		end
		Agio.DisenchantGate.CastStarted(gate, castGUID, spellID, Now())
	elseif CAST_END[event] then
		if unit ~= "player" then
			return
		end
		NotifyRefused(Agio.DisenchantGate.CastEnded(gate, CAST_END[event], castGUID, spellID, Now()))
	elseif event == "LOOT_OPENED" then
		lootOpenFlag = true
	elseif event == "LOOT_CLOSED" then
		lootOpenFlag = false
	end
	Invalidate(event)
end

local function EnsureEventFrame()
	if eventFrame then
		return eventFrame
	end
	eventFrame = _G.CreateFrame("Frame", nil, _G.UIParent)
	eventFrame:SetScript("OnEvent", function(_, event, ...)
		Agio.SafeCall(LOG, "window.event", OnEvent, event, ...)
	end)
	return eventFrame
end

local function RegisterEvents()
	local ef = EnsureEventFrame()
	ef:UnregisterAllEvents()
	for i = 1, #WATCHED_EVENTS do
		-- One event that this client does not know must not leave the others out.
		Agio.SafeCall(LOG, "window.register_event", ef.RegisterEvent, ef, WATCHED_EVENTS[i])
	end
end

local function BlockedReasonText(reason, target)
	local key = BLOCKED_TEXT_KEYS[reason]
	if not key then
		return T("de_click_note")
	end
	if reason == "low_skill" and target and target.requiredSkill then
		return T(key, target.requiredSkill)
	end
	return T(key)
end

--- The last check, inside the click and before the cast: the item of the button is the one on screen and it is still there.
---@param target DisenchantRow the item the button is armed on
---@return boolean ok
---@return string|nil reason
local function VerifyClick(target)
	local Planner, Gate = Agio.DisenchantPlanner, Agio.DisenchantGate
	if not gate or not currentPlan or not currentPlan.canDisenchant or Gate.Key(currentPlan.target) ~= Gate.Key(target) then
		return false, "target_uncertain"
	end
	local state = Planner.Reader.PlayerState({ lootOpen = lootOpenFlag, isCasting = Gate.IsCasting(gate) })
	if state.inCombat then
		return false, "in_combat"
	elseif state.isCasting then
		return false, "casting"
	elseif state.lootOpen then
		return false, "loot_open"
	elseif state.bagsFull then
		return false, "bags_full"
	elseif Planner.Reader.SpellIsTargeting() then
		return false, "spell_waiting"
	end
	local live = Planner.Reader.ReadSlot(target.bag, target.slot)
	local ok, why = Planner.VerifyTarget(live, target)
	if ok and live and live.isBound and Planner.LEAVE_OUT_SOULBOUND then
		ok, why = false, "soulbound"
	elseif ok and Planner.IsBagLocked(target.itemID) then
		ok, why = false, "bag_locked"
	end
	if not ok then
		Log("warn", "click.target_changed", "The item changed before the click", { itemID = target.itemID, reason = why })
		return false, "target_uncertain"
	end
	-- From here the click is in flight: the events of its cast can come before the click ends.
	Gate.Click(gate, target, Now())
	return true, nil
end

--- The width of a text in the font of `role`, as the client measures it.
local function Measured(role, text)
	local probe = ui.probes[role]
	probe:SetText(text)
	return Agio.Theme.MeasureText(probe, 0)
end

--- The columns of money never get narrower than their header or their widest amount, at any text size.
local function MeasureColumns()
	local items = currentPlan and currentPlan.items or {}
	local function Width(least, headerKey, field, format)
		local longest, most = "", 0
		for i = 1, #items do
			local text = format(items[i][field])
			-- The colour codes take no room: "3g 10s" has more of them than "12.345.678g".
			local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			if #plain > most then
				longest, most = text, #plain
			end
		end
		return math.max(least, Measured("caps", Agio.Theme.Text.Caps(T(headerKey))), Measured("num", longest))
	end
	ui.widths = {
		ah = Width(64, "de_col_auction", "ahValue", Money),
		value = Width(64, "de_col_value", "deValue", Money),
		diff = Width(86, "de_col_diff", "diff", SignedMoney),
	}
	-- The rows grow with the text only where a need has to go under the name.
	local need, needH = 0, 0
	for i = 1, #items do
		if not items[i].skillOk then
			need = math.max(need, Measured("fine", T("de_needs_skill", items[i].requiredSkill)))
			needH = ui.probes.fine:GetStringHeight() or 0
		end
	end
	Measured("body", "X")
	ui.lineH = ui.probes.body:GetStringHeight() or 0
	ui.needW, ui.needH = need, needH
end

local function LayoutColumns(width)
	local w = ui.widths
	local gap = 8
	local diffX = width + CHEVRON_RIGHT - CHEVRON - gap - w.diff
	local valX = diffX - gap - w.value
	local ahX = valX - gap - w.ah
	local nameW = ahX - gap - TEXT_X
	local needBelow = ui.needW > 0 and nameW - gap - ui.needW < NEED_MIN_NAME
	return {
		nameW = nameW,
		ahX = ahX,
		ahW = w.ah,
		valX = valX,
		valW = w.value,
		diffX = diffX,
		diffW = w.diff,
		needBelow = needBelow,
		rowH = needBelow and math.max(ROW_H, math.ceil(ui.lineH + ui.needH + 6)) or ROW_H,
	}
end

---@param row DisenchantRowFrame
---@param cols table
---@param item table
local function ApplyRowLayout(row, cols, item)
	row._sel:ClearAllPoints()
	row._sel:SetAllPoints(row)

	row._sep:ClearAllPoints()
	row._sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
	row._sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
	row._sep:SetHeight(1)

	row._iconBox:ClearAllPoints()
	row._iconBox:SetPoint("LEFT", row, "LEFT", NAME_X, 0)

	local needs = not hiddenView and not item.skillOk
	local below = needs and cols.needBelow
	local nameW = hiddenView and cols.diffX + cols.diffW - TEXT_X or cols.nameW
	row._name:ClearAllPoints()
	row._need:ClearAllPoints()
	if below then
		row._name:SetPoint("TOPLEFT", row, "TOPLEFT", TEXT_X, -2)
		row._need:SetPoint("TOPLEFT", row, "TOPLEFT", TEXT_X, -(ui.lineH + 4))
	else
		row._name:SetPoint("LEFT", row, "LEFT", TEXT_X, 0)
		row._need:SetPoint("LEFT", row, "LEFT", cols.ahX - 8 - ui.needW, 0)
	end
	row._name:SetWidth(needs and not below and nameW - 8 - ui.needW or nameW)
	row._need:SetWidth(below and nameW or ui.needW)
	row._need:SetJustifyH(below and "LEFT" or "RIGHT")

	row._ah:ClearAllPoints()
	row._ah:SetPoint("LEFT", row, "LEFT", cols.ahX, 0)
	row._ah:SetWidth(cols.ahW)

	row._value:ClearAllPoints()
	row._value:SetPoint("LEFT", row, "LEFT", cols.valX, 0)
	row._value:SetWidth(cols.valW)

	row._diff:ClearAllPoints()
	row._diff:SetPoint("LEFT", row, "LEFT", cols.diffX, 0)
	row._diff:SetWidth(cols.diffW)

	row._ignore:ClearAllPoints()
	row._ignore:SetPoint("RIGHT", row, "RIGHT", ACTION_RIGHT, 0)
	row._restore:ClearAllPoints()
	row._restore:SetPoint("RIGHT", row, "RIGHT", ACTION_RIGHT, 0)
end

local ToggleMaterials ---@type fun(item: DisenchantRow)

local function EnsureRow(index)
	local row = rows[index]
	if row then
		return row
	end
	local Theme = Agio.Theme
	row = _G.CreateFrame("Button", nil, ui.tableBox) --[[@as DisenchantRowFrame]]
	row._sel = row:CreateTexture(nil, "BACKGROUND")
	row._sel:SetAllPoints(row)
	Theme.Selection(row._sel, 0)

	row._sep = row:CreateTexture(nil, "BORDER")
	local rowRuleTok = Theme.Token("rule")
	Theme.Color(row._sep, "fill", rowRuleTok.r, rowRuleTok.g, rowRuleTok.b, rowRuleTok.a)

	row._iconBox = _G.CreateFrame("Frame", nil, row)
	row._iconBox:SetSize(ICON_SIZE, ICON_SIZE)
	row._icon = row._iconBox:CreateTexture(nil, "ARTWORK")
	row._icon:SetPoint("TOPLEFT", 1, -1)
	row._icon:SetPoint("BOTTOMRIGHT", -1, 1)
	row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(row._iconBox, nil, row._icon)

	row._name = Theme.CreateText(row, "body", "text")
	row._name:SetJustifyH("LEFT")
	row._name:SetWordWrap(false)

	row._need = Theme.CreateText(row, "fine", "text")
	row._need:SetWordWrap(false)

	row._chev = row:CreateTexture(nil, "ARTWORK")
	row._chev:SetSize(CHEVRON, CHEVRON)
	row._chev:SetPoint("RIGHT", row, "RIGHT", CHEVRON_RIGHT, 0)

	row._ah = Theme.CreateText(row, "num", "text")
	row._ah:SetJustifyH("RIGHT")
	row._ah:SetWordWrap(false)

	row._value = Theme.CreateText(row, "num", "text")
	row._value:SetJustifyH("RIGHT")
	row._value:SetWordWrap(false)

	row._diff = Theme.CreateText(row, "num", "green")
	row._diff:SetJustifyH("RIGHT")
	row._diff:SetWordWrap(false)

	row._ignore = Agio.Kit.CreateIgnoreButton(row, ACTION_ICON, T("de_hide_item_tip"), function()
		local item = row._item
		if item then
			SetHidden(item.itemID, true)
			Agio.Kit.Notify(T("de_hidden_toast", item.name), "info")
			DisenchantWindow.Refresh()
		end
	end, { iconSize = 12, restAlpha = 0.55 })
	row._restore = Agio.Kit.CreateIgnoreButton(row, ACTION_ICON, T("de_restore_item_tip"), function()
		local item = row._item
		if item then
			SetHidden(item.itemID, false)
			DisenchantWindow.Refresh()
		end
	end, { iconName = "eye", iconSize = 12, restAlpha = 0.6 })
	row._restore:Hide()

	-- Only the block: the next item and its button do not know about it.
	row:RegisterForClicks("LeftButtonUp")
	row:SetScript("OnClick", function(self)
		if self._item and not hiddenView then
			ToggleMaterials(self._item)
		end
	end)
	row:SetScript("OnEnter", function(self)
		local item = self._item
		if item and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(self, { itemID = item.itemID, id = item.itemID, link = item.link, name = item.name })
			if _G.GameTooltip and type(_G.GameTooltip.AddLine) == "function" and item.matSummary and item.matSummary ~= "" then
				_G.GameTooltip:AddLine(T("de_expected_mat", item.matSummary), 0.78, 0.80, 0.85)
				if item.skillOk == false then
					_G.GameTooltip:AddLine(T("de_blocked_low_skill", item.requiredSkill), 0.78, 0.80, 0.85)
				end
				if type(_G.GameTooltip.Show) == "function" then
					_G.GameTooltip:Show()
				end
			end
		end
	end)
	row:SetScript("OnLeave", function()
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		end
	end)

	rows[index] = row
	return row
end

---@param index number
---@return DisenchantMaterialRowFrame
local function EnsureMaterialRow(index)
	local line = matRows[index]
	if line then
		return line
	end
	local Theme = Agio.Theme
	line = _G.CreateFrame("Frame", nil, ui.tableBox) --[[@as DisenchantMaterialRowFrame]]
	line._bg = line:CreateTexture(nil, "BACKGROUND")
	line._bg:SetAllPoints(line)
	Theme.Color(line._bg, "track")
	line._sep = line:CreateTexture(nil, "BORDER")
	line._sep:SetPoint("BOTTOMLEFT", line, "BOTTOMLEFT", 0, 0)
	line._sep:SetPoint("BOTTOMRIGHT", line, "BOTTOMRIGHT", 0, 0)
	line._sep:SetHeight(1)
	local rule = Theme.Token("rule")
	Theme.Color(line._sep, "fill", rule.r, rule.g, rule.b, rule.a)
	line._iconBox = _G.CreateFrame("Frame", nil, line)
	line._iconBox:SetSize(MAT_ICON, MAT_ICON)
	line._icon = line._iconBox:CreateTexture(nil, "ARTWORK")
	line._icon:SetPoint("TOPLEFT", 1, -1)
	line._icon:SetPoint("BOTTOMRIGHT", -1, 1)
	line._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(line._iconBox, nil, line._icon)
	line._name = Theme.CreateText(line, "body", "text")
	line._name:SetJustifyH("LEFT")
	line._name:SetWordWrap(false)
	line._amount = Theme.CreateText(line, "num", "text")
	line._amount:SetJustifyH("RIGHT")
	line._amount:SetWordWrap(false)
	line._chance = Theme.CreateText(line, "num", "muted")
	line._chance:SetJustifyH("RIGHT")
	line._chance:SetWordWrap(false)
	line._iconBox:EnableMouse(true)
	line._iconBox:SetScript("OnEnter", function(self)
		local material = line._material
		if material then
			Agio.Kit.ShowItemTooltip(self, { itemID = material.itemID, id = material.itemID, name = material.name })
		end
	end)
	line._iconBox:SetScript("OnLeave", Agio.Kit.HideItemTooltip)
	matRows[index] = line
	return line
end

--- One material of the open item. The amount ends under the value and the chance under the difference.
---@param line DisenchantMaterialRowFrame
---@param entry DisenchantEntry
---@param cols table
local function DrawMaterial(line, entry, cols)
	local material = entry.material
	---@cast material DisenchantMaterialLine
	line._material = material
	-- The middle of the content: the block's own room above it and under it is not even.
	local contentH = math.max(MAT_H, ui.lineH + 6)
	local y = -(entry.top + contentH / 2)
	local nameX = TEXT_X + MAT_ICON + 8
	line._iconBox:ClearAllPoints()
	line._iconBox:SetPoint("LEFT", line, "TOPLEFT", TEXT_X, y)
	line._name:ClearAllPoints()
	line._name:SetPoint("LEFT", line, "TOPLEFT", nameX, y)
	line._name:SetWidth(cols.valX - 8 - nameX)
	line._amount:ClearAllPoints()
	line._amount:SetPoint("LEFT", line, "TOPLEFT", cols.valX, y)
	line._amount:SetWidth(cols.valW)
	line._chance:ClearAllPoints()
	line._chance:SetPoint("LEFT", line, "TOPLEFT", cols.diffX, y)
	line._chance:SetWidth(cols.diffW)
	line._icon:SetTexture(material.icon)
	Agio.Theme.PaintItemIcon(line._iconBox, material.quality)
	line._name:SetText(material.name)
	ColorName(line._name, material.quality)
	line._amount:SetText(material.amount)
	line._sep:SetShown(entry.last == true)
	line._chance:SetText(material.percent > 0 and T("de_chance", material.percent) or T("de_chance_low"))
end

--- Reads the materials of the open item again. The block closes when its item is not in the list any more.
local function ReadOpenItem()
	local items = currentPlan and currentPlan.items or {}
	for i = 1, #items do
		if openId and items[i].hasMaterials and Agio.DisenchantGate.Identity(items[i]) == openId then
			openLines = Agio.DisenchantPlanner.MaterialLines(items[i].itemID)
			return
		end
	end
	openId, openLines = nil, {}
end

--- The rows of the list, with the materials of the open one under it.
---@param list table[]
---@param rowH number
---@return DisenchantEntry[]
local function BuildEntries(list, rowH)
	local entries = {}
	local matH = math.max(MAT_H, ui.lineH + 6)
	for i = 1, #list do
		entries[#entries + 1] = { item = list[i], top = 0, h = rowH }
		if openId and not hiddenView and Agio.DisenchantGate.Identity(list[i]) == openId then
			for j = 1, #openLines do
				local top, last = j == 1 and MAT_TOP or 0, j == #openLines
				entries[#entries + 1] = { material = openLines[j], top = top, last = last, h = top + matH + (last and MAT_BOTTOM or 0) }
			end
		end
	end
	return entries
end

--- The offset that shows the last entries whole, with no empty room under them that an entry could take.
---@param entries DisenchantEntry[]
---@param room number
---@return number
local function LastOffset(entries, room)
	local used, first = 0, #entries + 1
	while first > 1 and used + entries[first - 1].h <= room do
		first = first - 1
		used = used + entries[first].h
	end
	return math.min(first - 1, math.max(0, #entries - 1))
end

--- Scrolls down just enough to show the entries `from` to `to` whole; `from` stays in sight when they do not fit.
---@param entries DisenchantEntry[]
---@param from number
---@param to number
---@param room number
local function Reveal(entries, from, to, room)
	if scrollOffset > from - 1 then
		scrollOffset = from - 1
		return
	end
	local used = 0
	for i = scrollOffset + 1, to do
		used = used + entries[i].h
	end
	while used > room and scrollOffset < from - 1 do
		scrollOffset = scrollOffset + 1
		used = used - entries[scrollOffset].h
	end
end

---@param row DisenchantRowFrame
---@param item table
---@param cols table
---@param plan DisenchantPlan
local function DrawRow(row, item, cols, plan)
	local Theme = Agio.Theme
	row._item = item
	ApplyRowLayout(row, cols, item)
	Theme.PaintItemIcon(row._iconBox, item.quality)
	row._icon:SetTexture(item.icon or 134400)
	row._name:SetText(item.name)
	ColorName(row._name, item.quality)
	local listed = not hiddenView
	local alpha = 1
	if listed then
		alpha = item.skillOk and 1 or OFF_ALPHA
		-- Where not even its own line has room for the words, the number stays.
		local whole = not cols.needBelow or ui.needW <= cols.nameW
		row._need:SetText(item.skillOk and "" or whole and T("de_needs_skill", item.requiredSkill) or tostring(item.requiredSkill))
		row._ah:SetText(Money(item.ahValue))
		row._value:SetText(Money(item.deValue))
		row._diff:SetText(SignedMoney(item.diff))
		ColorGain(row._diff, item.diff)
		local open = openId ~= nil and Agio.DisenchantGate.Identity(item) == openId
		if row._open ~= open then
			row._open = open
			Theme.Icons.Bind(row._chev, open and "chevron_up" or "chevron_down", "muted")
		end
	end
	row._iconBox:SetAlpha(alpha)
	row._name:SetAlpha(alpha)
	row._ah:SetAlpha(alpha)
	row._value:SetAlpha(alpha)
	row._diff:SetAlpha(alpha)
	row._need:SetShown(listed and not item.skillOk)
	row._chev:SetShown(listed and item.hasMaterials)
	row._ah:SetShown(listed)
	row._value:SetShown(listed)
	row._diff:SetShown(listed)
	row._ignore:SetShown(listed)
	row._restore:SetShown(hiddenView)
	Theme.Selection(row._sel, item == plan.target and 1 or 0)
end

local HEADER_CELLS = { "hdrAh", "hdrVal", "hdrDiff" }

--- Draws what fits from the scroll offset: the items of the plan with the open one's materials, or the hidden items.
---@param reveal boolean|nil show the open item and its materials whole
local function RenderRows(reveal)
	local plan = currentPlan
	if not plan or not ui.tableBox then
		return
	end
	local Theme = Agio.Theme
	local hiddenItems = hiddenView and Agio.DisenchantPlanner.HiddenItems(HiddenStore()) or {}
	if #hiddenItems == 0 then
		hiddenView = false
	end
	local cols = LayoutColumns((ui.tableBox:GetWidth() or 0) - 2)
	local room = math.max(cols.rowH, (ui.tableBox:GetHeight() or 0) - HEADER_H - 2)
	local entries = BuildEntries(hiddenView and hiddenItems or plan.items, cols.rowH)
	if reveal then
		for i = 1, #entries do
			if entries[i].item and Agio.DisenchantGate.Identity(entries[i].item) == openId then
				Reveal(entries, i, i + #openLines, room)
				break
			end
		end
	end
	local last = LastOffset(entries, room)
	scrollOffset = math.max(0, math.min(scrollOffset, last))
	if ui.scroll then
		ui.scroll:SetRange(#entries, #entries - last)
		ui.scroll:SetOffset(scrollOffset, true)
	end

	Theme.Text.SetComposed(ui.hdrObj, function() return Theme.Text.Caps(T(hiddenView and "de_hidden_view" or "de_col_item")) end)
	for i = 1, #HEADER_CELLS do
		ui[HEADER_CELLS[i]]:SetShown(not hiddenView)
	end
	ui.hiddenBtn:SetShown(not hiddenView and plan.hiddenCount > 0)
	ui.backBtn:SetShown(hiddenView)

	local y, usedRows, usedLines = 0, 0, 0
	for i = scrollOffset + 1, #entries do
		local entry = entries[i]
		if y + entry.h > room then
			break
		end
		local shown
		if entry.item then
			usedRows = usedRows + 1
			shown = EnsureRow(usedRows)
			DrawRow(shown, entry.item, cols, plan)
		else
			usedLines = usedLines + 1
			shown = EnsureMaterialRow(usedLines)
			DrawMaterial(shown, entry, cols)
		end
		shown:ClearAllPoints()
		shown:SetPoint("TOPLEFT", ui.header, "BOTTOMLEFT", 0, -y)
		shown:SetPoint("TOPRIGHT", ui.header, "BOTTOMRIGHT", 0, -y)
		shown:SetHeight(entry.h)
		shown:Show()
		y = y + entry.h
	end
	for i = usedRows + 1, #rows do
		rows[i]._item = nil
		rows[i]:Hide()
	end
	for i = usedLines + 1, #matRows do
		matRows[i]._material = nil
		matRows[i]:Hide()
	end
end

--- The client loads the quality of a material on request: the open block is drawn again until it has every colour.
local function RetryQuality()
	local missing = false
	for i = 1, #openLines do
		missing = missing or openLines[i].quality == nil
	end
	if not missing or qualityTries >= QUALITY_RETRIES then
		return
	end
	qualityTries = qualityTries + 1
	local id = openId
	After(QUALITY_RETRY_SEC, function()
		if isOpen and id == openId then
			ReadOpenItem()
			RenderRows()
			RetryQuality()
		end
	end)
end

--- Opens the materials of an item under its row, or closes them. One item is open at a time.
---@param item DisenchantRow
function ToggleMaterials(item)
	if not item.hasMaterials then
		return
	end
	local id = Agio.DisenchantGate.Identity(item)
	openId = id ~= openId and id or nil
	ReadOpenItem()
	Log("debug", "row.toggled", "The materials of an item opened or closed", {
		itemID = item.itemID, open = openId ~= nil, materials = #openLines,
	})
	RenderRows(openId ~= nil)
	qualityTries = 0
	RetryQuality()
end

local function EnsureSessionRow(index)
	local row = sessionRows[index]
	if row then
		return row
	end
	local Theme, aside = Agio.Theme, ui.aside
	local l = Theme.CreateText(aside, "body", "muted")
	l:SetPoint("TOPLEFT", index == 1 and ui.sessionHdr or sessionRows[index - 1].l, "BOTTOMLEFT", 0, index == 1 and -SESSION_TOP or -SESSION_GAP)
	l:SetJustifyH("LEFT")
	l:SetWordWrap(false)
	local v = Theme.CreateText(aside, "num", "text")
	v:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	v:SetPoint("TOP", l, "TOP", 0, 0)
	v:SetJustifyH("RIGHT")
	row = { l = l, v = v }
	sessionRows[index] = row
	return row
end

--- The session under the totals: what does not fit over the footer is counted in one line, so nothing runs over it.
local function RenderSession()
	local summary = sessionSummary
	local lineH = ui.lineH + SESSION_GAP
	local used = SESSION_TOP - SESSION_GAP
	for i = 1, #asideStack do
		local region = asideStack[i].region
		local h = region.GetStringHeight and region:GetStringHeight() or region:GetHeight()
		used = used + asideStack[i].gap + (h or 0)
	end
	local room = (ui.aside:GetHeight() or 0) + ASIDE_SPARE - used
	local fit = summary and summary.count > 0 and math.floor(room / lineH) or 0
	ui.sessionSep:SetShown(fit > 0)
	ui.sessionHdr:SetShown(fit > 0)
	local lines = {}
	if summary and fit > 0 then
		local items = summary.items
		local whole = #items + 1 <= fit and #items or fit - 2
		if whole < 1 and #items > 0 then
			-- Room for one or two lines: the materials are only counted.
			lines[1] = { T(#items == 1 and "mat_count_one" or "mat_count", #items), summary.totalValue }
		else
			for i = 1, whole do
				lines[i] = { string.format("%d× %s", items[i].qty, items[i].name), items[i].totalValue }
			end
			if whole < #items then
				local rest = nil
				for i = whole + 1, #items do
					rest = items[i].totalValue and (rest or 0) + items[i].totalValue or rest
				end
				lines[#lines + 1] = { T("de_session_more", #items - whole), rest }
			end
			lines[#lines + 1] = { T("de_total_materials"), summary.totalValue }
		end
	end
	for i = 1, #lines do
		local row = EnsureSessionRow(i)
		row.l:SetText(lines[i][1])
		row.v:SetText(lines[i][2] and Money(lines[i][2]) or "—")
		row.l:SetPoint("RIGHT", ui.aside, "RIGHT", -math.max(84, Agio.Theme.MeasureText(row.v, 0) + 8), 0)
		row.l:Show()
		row.v:Show()
	end
	for i = #lines + 1, #sessionRows do
		sessionRows[i].l:Hide()
		sessionRows[i].v:Hide()
	end
end

local function Layout()
	if not frame or not ui.body then
		return
	end
	MeasureColumns()
	local w = ui.body:GetWidth() or 600
	local h = ui.body:GetHeight() or 460
	local leftW = math.max(360, w - PAD_X * 2)
	if frame.headerSub and frame.headerSub.SetWidth then
		frame.headerSub:SetWidth(leftW)
	end

	ui.tableBox:ClearAllPoints()
	ui.tableBox:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD_X, -4)
	-- The second line of the note, when it is there, takes its room from the box.
	local noteH = ui.leftOutNote:IsShown() and 38 + 18 or 38
	ui.tableBox:SetSize(leftW, math.max(120, h - noteH))

	ui.header:ClearAllPoints()
	ui.header:SetPoint("TOPLEFT", ui.tableBox, "TOPLEFT", 1, -1)
	ui.header:SetPoint("TOPRIGHT", ui.tableBox, "TOPRIGHT", -1, -1)
	ui.header:SetHeight(HEADER_H)

	local cols = LayoutColumns(leftW - 2)
	ui.hdrObj:ClearAllPoints()
	ui.hdrObj:SetPoint("LEFT", ui.header, "LEFT", NAME_X, 0)
	ui.hdrAh:ClearAllPoints()
	ui.hdrAh:SetPoint("LEFT", ui.header, "LEFT", cols.ahX, 0)
	ui.hdrAh:SetWidth(cols.ahW)
	ui.hdrVal:ClearAllPoints()
	ui.hdrVal:SetPoint("LEFT", ui.header, "LEFT", cols.valX, 0)
	ui.hdrVal:SetWidth(cols.valW)
	ui.hdrDiff:ClearAllPoints()
	ui.hdrDiff:SetPoint("LEFT", ui.header, "LEFT", cols.diffX, 0)
	ui.hdrDiff:SetWidth(cols.diffW)

	ui.filterNote:ClearAllPoints()
	ui.filterNote:SetPoint("TOPLEFT", ui.tableBox, "BOTTOMLEFT", 2, -10)
	ui.filterNote:SetWidth(leftW)
	ui.leftOutNote:SetWidth(leftW)
	RenderRows()
	RenderSession()
end

---@param on boolean
local function SetHiddenView(on)
	hiddenView = on
	scrollOffset = 0
	RenderRows()
end

local function BuildAside(aside)
	local Theme = Agio.Theme
	ui.aside = aside
	asideStack = {}
	local function Stack(region, gap)
		asideStack[#asideStack + 1] = { region = region, gap = gap }
	end

	ui.nextHdr = Theme.CreateText(aside, "caps", "muted")
	ui.nextHdr:SetPoint("TOPLEFT", aside, "TOPLEFT", 0, 0)
	Stack(ui.nextHdr, 0)
	Theme.Text.SetComposed(ui.nextHdr, function() return Theme.Text.Caps(T("de_next_header")) end)

	ui.nextIconBox = _G.CreateFrame("Frame", nil, aside)
	ui.nextIconBox:SetSize(NEXT_ICON_SIZE, NEXT_ICON_SIZE)
	ui.nextIconBox:SetPoint("TOPLEFT", ui.nextHdr, "BOTTOMLEFT", 0, -10)
	Stack(ui.nextIconBox, 10)
	ui.nextIcon = ui.nextIconBox:CreateTexture(nil, "ARTWORK")
	ui.nextIcon:SetPoint("TOPLEFT", 1, -1)
	ui.nextIcon:SetPoint("BOTTOMRIGHT", -1, 1)
	ui.nextIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(ui.nextIconBox, nil, ui.nextIcon)

	ui.nextName = Theme.CreateText(aside, "body", "text")
	ui.nextName:SetPoint("LEFT", ui.nextIconBox, "RIGHT", 10, 0)
	ui.nextName:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	ui.nextName:SetJustifyH("LEFT")
	ui.nextName:SetWordWrap(false)

	local function AddKV(anchor, offsetY, labelKey, isGain)
		local l = Theme.CreateText(aside, "body", "muted")
		l:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, offsetY)
		Stack(l, -offsetY)
		l:SetText(T(labelKey))
		local v = Theme.CreateText(aside, "num", isGain and "green" or "text")
		v:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
		v:SetPoint("TOP", l, "TOP", 0, 0)
		v:SetJustifyH("RIGHT")
		return l, v
	end

	ui.nextAhL, ui.nextAhV = AddKV(ui.nextIconBox, -14, "de_aside_ah", false)
	ui.nextMatL, ui.nextMatV = AddKV(ui.nextAhL, -8, "de_aside_materials", false)
	ui.nextGainL, ui.nextGainV = AddKV(ui.nextMatL, -8, "de_aside_gain", true)

	ui.nextExpected = Theme.CreateText(aside, "dim", "muted")
	ui.nextExpected:SetPoint("TOPLEFT", ui.nextGainL, "BOTTOMLEFT", 0, -10)
	ui.nextExpected:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	ui.nextExpected:SetJustifyH("LEFT")
	ui.nextExpected:SetWordWrap(false)
	Stack(ui.nextExpected, 10)

	local btnW = math.max(ASIDE_W, aside:GetWidth() or ASIDE_W)
	secureBtn = Agio.UI.DisenchantButton.Create(aside, {
		label = T("de_btn_next"),
		width = btnW,
		height = 32,
		onVerify = VerifyClick,
		onRefused = function(reason)
			Agio.Kit.Notify(BlockedReasonText(reason, currentPlan and currentPlan.focus or nil), "warn")
			-- Never at once: the secure action of this click has not run yet, and a fresh read could arm the button for it.
			readAgain = readAgain or reason == "target_uncertain"
			ScheduleRefresh()
		end,
		onClicked = ScheduleRefresh,
		onTooltip = function(self)
			if not (Theme.Tooltip and type(Theme.Tooltip.Show) == "function") then
				return
			end
			local plan = currentPlan
			local t = plan and plan.target or nil
			if plan and plan.canDisenchant and t then
				Theme.Tooltip.Show(self, T("de_btn_tip_item", t.name, t.bag, t.slot))
			else
				Theme.Tooltip.Show(self, BlockedReasonText(plan and plan.blockedReason or "empty", plan and plan.focus or nil))
			end
		end,
		onTooltipHide = function()
			if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
				Theme.Tooltip.Hide()
			end
		end,
	})
	secureBtn:SetPoint("TOPLEFT", ui.nextExpected, "BOTTOMLEFT", 0, -12)
	secureBtn:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	ui.actionBtn = secureBtn
	Stack(secureBtn, 12)

	ui.clickNote = Theme.CreateText(aside, "dim", "muted")
	ui.clickNote:SetPoint("TOPLEFT", secureBtn, "BOTTOMLEFT", 0, -8)
	ui.clickNote:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	ui.clickNote:SetJustifyH("LEFT")
	ui.clickNote:SetWordWrap(true)
	Stack(ui.clickNote, 8)

	local ruleTok = Theme.Token("rule")
	ui.asideSep = aside:CreateTexture(nil, "ARTWORK")
	ui.asideSep:SetPoint("TOPLEFT", ui.clickNote, "BOTTOMLEFT", 0, -16)
	ui.asideSep:SetSize(ASIDE_W, 1)
	Stack(ui.asideSep, 16)
	Theme.Color(ui.asideSep, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	ui.listHdr = Theme.CreateText(aside, "caps", "muted")
	ui.listHdr:SetPoint("TOPLEFT", ui.asideSep, "BOTTOMLEFT", 0, -14)
	Stack(ui.listHdr, 14)
	Theme.Text.SetComposed(ui.listHdr, function() return Theme.Text.Caps(T("de_list_header")) end)

	ui.totalCountL, ui.totalCountV = AddKV(ui.listHdr, -10, "de_total_items", false)
	ui.totalMatL, ui.totalMatV = AddKV(ui.totalCountL, -8, "de_total_materials", false)
	ui.totalGainL, ui.totalGainV = AddKV(ui.totalMatL, -8, "de_total_gain", true)

	ui.sessionSep = aside:CreateTexture(nil, "ARTWORK")
	ui.sessionSep:SetPoint("TOPLEFT", ui.totalGainL, "BOTTOMLEFT", 0, -16)
	ui.sessionSep:SetSize(ASIDE_W, 1)
	Stack(ui.sessionSep, 16)
	Theme.Color(ui.sessionSep, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	ui.sessionHdr = Theme.CreateText(aside, "caps", "muted")
	ui.sessionHdr:SetPoint("TOPLEFT", ui.sessionSep, "BOTTOMLEFT", 0, -14)
	Stack(ui.sessionHdr, 14)
	Theme.Text.SetComposed(ui.sessionHdr, function() return Theme.Text.Caps(T("de_session_header")) end)

	sessionRows = {}
end

---@param items number
---@param hidden number
---@return string
local function StatusText(items, hidden)
	return T(items == 1 and "de_count_items_one" or "de_count_items", items)
		.. " · " .. T(hidden == 1 and "de_count_hidden_one" or "de_count_hidden", hidden)
end

local function Build()
	if frame then
		return
	end
	local Theme = Agio.Theme
	frame = Theme.Window.Create({
		key = LAYOUT_KEY,
		name = FRAME_NAME,
		title = function() return T("de_title") end,
		sizeKey = "disenchant",
		aside = BuildAside,
		status = function()
			return StatusText(currentPlan and currentPlan.totals.count or 0, currentPlan and currentPlan.hiddenCount or 0)
		end,
		relayout = Layout,
		escape = true,
		onClose = function()
			DisenchantWindow.Close()
		end,
	})
	ui.body = frame.content
	-- Hidden texts that only measure.
	ui.probes = {}
	for _, role in ipairs({ "body", "num", "caps", "fine" }) do
		ui.probes[role] = Theme.CreateText(ui.body, role, "text")
		ui.probes[role]:Hide()
	end

	ui.tableBox = _G.CreateFrame("Frame", nil, ui.body)
	Theme.Paint(ui.tableBox, "inset")

	ui.header = _G.CreateFrame("Frame", nil, ui.tableBox)
	Theme.Paint(ui.header, "table.header")

	ui.hdrObj = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrObj, function() return Theme.Text.Caps(T("de_col_item")) end)
	ui.hdrAh = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrAh, function() return Theme.Text.Caps(T("de_col_auction")) end)
	ui.hdrAh:SetJustifyH("RIGHT")
	ui.hdrVal = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrVal, function() return Theme.Text.Caps(T("de_col_value")) end)
	ui.hdrVal:SetJustifyH("RIGHT")
	ui.hdrDiff = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrDiff, function() return Theme.Text.Caps(T("de_col_diff")) end)
	ui.hdrDiff:SetJustifyH("RIGHT")

	-- The hidden items, as in Top sellers: the eye-off icon over the hide icons opens them and the open eye goes back.
	ui.hiddenBtn = Agio.Kit.CreateIgnoreButton(ui.header, ACTION_ICON, T("de_hidden_open_tip"), function()
		SetHiddenView(true)
	end, { iconSize = 12, restAlpha = 0.55 })
	ui.hiddenBtn:SetPoint("RIGHT", ui.header, "RIGHT", ACTION_RIGHT, 0)
	ui.hiddenBtn:Hide()
	ui.backBtn = Agio.Kit.CreateIgnoreButton(ui.header, ACTION_ICON, T("de_hidden_back_tip"), function()
		SetHiddenView(false)
	end, { iconName = "eye", iconSize = 12, restAlpha = 0.8 })
	ui.backBtn:SetPoint("RIGHT", ui.header, "RIGHT", ACTION_RIGHT, 0)
	ui.backBtn:Hide()

	ui.scroll = Agio.Kit.CreateSlimScrollBar(ui.tableBox, {
		width = 5,
		onScroll = function(value)
			scrollOffset = math.floor(value + 0.5)
			RenderRows()
		end,
	})
	if ui.scroll then
		ui.scroll:SetPoint("TOPRIGHT", ui.tableBox, "TOPRIGHT", -1, -(HEADER_H + 1))
		ui.scroll:SetPoint("BOTTOMRIGHT", ui.tableBox, "BOTTOMRIGHT", -1, 1)
		ui.scroll:SetFrameLevel(ui.tableBox:GetFrameLevel() + 5)
	end
	ui.tableBox:EnableMouseWheel(true)
	ui.tableBox:SetScript("OnMouseWheel", function(_, delta)
		scrollOffset = scrollOffset - (delta or 0) * WHEEL_ROWS
		RenderRows()
	end)

	ui.emptyText = Theme.CreateText(ui.tableBox, "body", "muted")
	ui.emptyText:SetPoint("CENTER", ui.tableBox, "CENTER", 0, -10)
	ui.emptyText:SetJustifyH("CENTER")
	ui.emptyText:SetWordWrap(true)
	ui.emptyText:SetWidth(360)
	ui.emptyText:Hide()

	ui.filterNote = Theme.CreateText(ui.body, "dim", "muted")
	ui.filterNote:SetText(T("de_filter_note"))
	ui.filterNote:SetJustifyH("LEFT")
	ui.leftOutNote = Theme.CreateText(ui.body, "dim", "muted")
	ui.leftOutNote:SetPoint("TOPLEFT", ui.filterNote, "BOTTOMLEFT", 0, -4)
	ui.leftOutNote:SetJustifyH("LEFT")
	ui.leftOutNote:Hide()

	frame:HookScript("OnSizeChanged", function()
		Theme.Window.Resized(frame, "disenchant.layout", Layout)
	end)
	-- Escape and the client hide the frame without the close button.
	frame:HookScript("OnHide", function(self)
		if isOpen and not self:IsShown() then
			DisenchantWindow.Close("hidden")
		end
	end)
	-- The interface was hidden and is back: the next item has to be seen again.
	frame:HookScript("OnShow", function()
		if isOpen and gate and currentPlan then
			Agio.DisenchantGate.Unsee(gate)
			Invalidate("shown")
		end
	end)

	-- A new text size changes every measure; a hidden window is laid out when it opens.
	if Theme.Windows and type(Theme.Windows.Register) == "function" then
		Theme.Windows.Register(LAYOUT_KEY, {
			frame = frame,
			relayout = Layout,
			close = DisenchantWindow.Close,
		})
	end

	Layout()
end

local function Render(plan)
	local Theme = Agio.Theme
	currentPlan = plan
	ReadOpenItem()

	local count = plan.totals.count
	local subtitle
	if count == 0 then
		subtitle = BlockedReasonText(plan.blockedReason or "empty", plan.focus)
	elseif count == 1 then
		subtitle = T("de_subtitle_one")
	else
		subtitle = T("de_subtitle", count)
	end
	if frame and frame.SetHeader and subtitle ~= lastSubtitle then
		lastSubtitle = subtitle
		frame:SetHeader(T("de_title"), subtitle)
	end

	if count == 0 and not hiddenView then
		ui.emptyText:SetText(BlockedReasonText(plan.blockedReason or "empty", plan.focus))
		ui.emptyText:Show()
	else
		ui.emptyText:Hide()
	end
	local out = plan.excluded
	ui.leftOutNote:SetText(T("de_left_out", out.soulbound, out.bagLocked, out.noPrice))
	ui.leftOutNote:SetShown(out.soulbound + out.bagLocked + out.noPrice > 0)

	local target = plan.focus
	if target then
		Theme.PaintItemIcon(ui.nextIconBox, target.quality)
		ui.nextIcon:SetTexture(target.icon or 134400)
		ui.nextIcon:Show()
		ui.nextName:SetText(target.name)
		ColorName(ui.nextName, target.quality)
		ui.nextAhV:SetText(Money(target.ahValue))
		ui.nextMatV:SetText(Money(target.deValue))
		ui.nextGainV:SetText(SignedMoney(target.diff))
		ColorGain(ui.nextGainV, target.diff)
		ui.nextExpected:SetText(T("de_expected_mat", target.matSummary))
	else
		ui.nextIcon:Hide()
		ui.nextName:SetText("—")
		ui.nextAhV:SetText("—")
		ui.nextMatV:SetText("—")
		ui.nextGainV:SetText("—")
		ui.nextExpected:SetText("")
	end

	ui.clickNote:SetText(plan.canDisenchant and T("de_click_note") or BlockedReasonText(plan.blockedReason, target))
	ui.totalCountV:SetText(tostring(plan.totals.count))
	ui.totalMatV:SetText(Money(plan.totals.deValue))
	ui.totalGainV:SetText(SignedMoney(plan.totals.totalGain))
	ColorGain(ui.totalGainV, plan.totals.totalGain)

	sessionSummary = Agio.DisenchantPlanner.SummarizeSession(session)

	if frame and frame.SetStatus then
		frame:SetStatus(StatusText(plan.totals.count, plan.hiddenCount))
	end

	Layout()
	-- Last: the item is on screen before the button acts on it.
	Agio.UI.DisenchantButton.ApplyTarget(secureBtn, plan.canDisenchant and plan.target or nil, dataOverride ~= nil)
	Agio.UI.DisenchantButton.RefreshTooltip(secureBtn)
end

---@param bagItems DisenchantBagItem[]
---@param row DisenchantRow
---@return boolean
local function InBags(bagItems, row)
	local id = Agio.DisenchantGate.Identity(row)
	for i = 1, #bagItems do
		if Agio.DisenchantGate.Identity(bagItems[i]) == id then
			return true
		end
	end
	return false
end

--- Re-scans bags (or sample override), rebuilds the plan and updates the UI + secure button. Never called inside a click on
--- the secure button (ScheduleRefresh is).
function DisenchantWindow.Refresh()
	if not isOpen or not frame then
		return
	end
	local Planner, Gate = Agio.DisenchantPlanner, Agio.DisenchantGate
	if dataOverride then
		local sample = Planner.BuildPlan(dataOverride.bagItems or {}, {
			state = dataOverride.state,
			equipmentSet = dataOverride.equipmentSet or {},
			setsUnreadable = dataOverride.setsUnreadable == true,
			hidden = dataOverride.hidden or {},
		})
		if dataOverride.reason then
			sample.blockedReason, sample.canDisenchant = dataOverride.reason, false
		end
		Render(sample)
		return
	end
	if not gate then
		return
	end
	local now = Now()
	local bagItems = Planner.Reader.ScanBags()
	NotifyRefused(Gate.Settle(gate, gate.click ~= nil and InBags(bagItems, gate.click.row), lootOpenFlag, now))
	local equipSet, setsReadable = Planner.Reader.EquipmentSetSlots()
	local plan = Planner.BuildPlan(bagItems, {
		state = Planner.Reader.PlayerState({ lootOpen = lootOpenFlag, isCasting = Gate.IsCasting(gate) }),
		equipmentSet = equipSet,
		setsUnreadable = not setsReadable,
		hidden = HiddenStore(),
		refused = gate.refused,
		previousTarget = currentPlan and currentPlan.target or nil,
		uncertain = readAgain,
	})
	readAgain = false
	local unseen = Gate.Show(gate, plan.target, plan.second, now)
	if unseen > 0 and not plan.blockedReason then
		plan.blockedReason, plan.canDisenchant = "new_target", false
	end
	Render(plan)

	-- Every wait ends by itself: the item not seen yet, the uncertain target and the limits of the cast.
	local wait = Gate.NextLimit(gate, now)
	if unseen > 0 and (not wait or unseen < wait) then
		wait = unseen
	end
	if plan.blockedReason == "target_uncertain" and (not wait or RECHECK_SEC < wait) then
		wait = RECHECK_SEC
	end
	if wait then
		WakeIn(wait, now)
	end
end

--- Opens the Disenchant window, starts watching events and builds the first plan. An open window only comes to the front: its
--- session goes on. In combat nothing is built, since the client would refuse the size and the place of the secure button.
function DisenchantWindow.Open()
	if InCombat() then
		Log("info", "window.combat_blocked", "Disenchant window not opened in combat")
		Agio.Kit.Notify(Agio.Strings.T("theme", "combat_blocked"), "warn")
		return
	end
	if pendingClose then
		DisenchantWindow.FinishClose()
	end
	if isOpen and frame then
		frame:Show()
		return
	end
	Build()
	isOpen = true
	lootOpenFlag = false
	refreshPending = false
	readAgain = false
	wakeAt = nil
	scrollOffset = 0
	openId, openLines, qualityTries = nil, {}, 0
	hiddenView = dataOverride ~= nil and dataOverride.hiddenView == true
	gate = Agio.DisenchantGate.New()
	session = (dataOverride and dataOverride.session) or Agio.DisenchantPlanner.NewSession()
	if not dataOverride then
		RegisterEvents()
	end
	if frame then
		frame:Show()
	end
	Log("info", "window.open", "Disenchant window opened")
	DisenchantWindow.Refresh()
	local first = dataOverride and dataOverride.openItem and currentPlan and currentPlan.items[dataOverride.openItem]
	if first then
		ToggleMaterials(first)
	end
end

--- Clears the button, stops the events and hides the frame: the part of a close that the combat lockdown refuses.
function DisenchantWindow.FinishClose()
	pendingClose = false
	UnregisterEvents()
	Agio.UI.DisenchantButton.Clear(secureBtn, "window_closed", true)
	if frame and frame:IsShown() then
		frame:Hide()
	end
end

--- Closes the Disenchant window, turns the secure button off and unregisters every client event. In the lockdown it ends when
--- the combat does.
---@param reason string|nil
function DisenchantWindow.Close(reason)
	if not isOpen then
		return
	end
	isOpen = false
	lootOpenFlag = false
	gate = nil
	currentPlan = nil
	lastSubtitle = nil
	Log("info", "window.close", "Disenchant window closed", { reason = type(reason) == "string" and reason or "player" })
	if InCombat() then
		pendingClose = true
		UnregisterEvents()
		EnsureEventFrame():RegisterEvent("PLAYER_REGEN_ENABLED")
		Log("warn", "window.close_deferred", "The window is hidden when the combat ends")
		return
	end
	DisenchantWindow.FinishClose()
end

---@return boolean
function DisenchantWindow.IsOpen()
	return isOpen
end

--- Current plan (read-only helper for tests and QA).
---@return DisenchantPlan|nil
function DisenchantWindow.GetPlan()
	return currentPlan
end

--- Returns the window frame (nil before first open).
---@return Frame|nil
function DisenchantWindow.GetFrame()
	return frame
end

--- Replaces the live bag reader with an external data table (nil restores live client reads). Never writes real saved data.
---@param data table|nil
function DisenchantWindow.SetDataSource(data)
	DisenchantWindow.Close("data_source")
	dataOverride = data
end

--- Layout metrics for automated layout assertions (tests).
---@return table|nil
function DisenchantWindow.LayoutMetricsForTests()
	if not frame or not ui.body or not ui.tableBox then
		return nil
	end
	local w = ui.body:GetWidth() or 0
	local cols = LayoutColumns(math.max(0, w - 2))
	local titleLeft = frame.headerTitle and frame.headerTitle:GetLeft() or nil
	local tableLeft = ui.tableBox:GetLeft() or nil
	return {
		bodyWidth = w,
		titleLeft = titleLeft,
		tableLeft = tableLeft,
		nameTextWidth = cols.nameW,
	}
end

--- Test hook: resets window state completely.
function DisenchantWindow.ResetForTests()
	UnregisterEvents()
	isOpen = false
	lootOpenFlag = false
	pendingClose = false
	refreshPending = false
	wakeAt = nil
	gate = nil
	scrollOffset = 0
	openId, openLines, qualityTries = nil, {}, 0
	hiddenView = false
	currentPlan = nil
	session = nil
	sessionSummary = nil
	dataOverride = nil
	if frame then
		frame:Hide()
	end
end

-- Record session materials when DisenchantLearning records a disenchant while this window is open.
if Agio.Events and Agio.Events.On then
	local recordedEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.DISENCHANT_RECORDED) or "DISENCHANT_RECORDED"
	Agio.Events.On(recordedEvent, function(_, quantities)
		if isOpen and session and type(quantities) == "table" then
			Agio.DisenchantPlanner.RecordSession(session, quantities)
			ScheduleRefresh()
		end
	end)
	Agio.Events.On(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED, function()
		if isOpen and not dataOverride then
			Invalidate("bag_lock")
		end
	end)
	local function OnPriceEvent(name)
		if isOpen and not dataOverride then
			Invalidate(name)
		end
	end
	local events = Agio.Contracts and Agio.Contracts.EVENTS
	if events then
		for _, name in ipairs({ events.FULL_SCAN_FINISHED, events.HOUSE_PRICES_UPDATED, events.PRICEBOOK_PUBLISHED, events.ITEM_INFO_LOADED }) do
			if name then
				Agio.Events.On(name, function()
					OnPriceEvent(name)
				end)
			end
		end
	end
	Agio.Events.On("PRICE_HISTORY_CHANGED", function()
		OnPriceEvent("PRICE_HISTORY_CHANGED")
	end)
end

return DisenchantWindow
