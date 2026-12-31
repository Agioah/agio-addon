-- Disenchant window (DisenchantWindow.lua, #203): two-block layout matching Professions and the approved mockup.
-- Left: grid of disenchantable bag items worth more in materials than at auction (no row action buttons; only the small
-- icon-only ignore button to hide an item permanently). Right: next item breakdown, ONE secure button ("Disenchant next"),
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
local MAX_SESSION_ROWS = 6
local ACTION_RIGHT = -8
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
---@field _mats FontString
---@field _ah FontString
---@field _value FontString
---@field _diff FontString
---@field _ignore Button
---@field _restore Button
---@field _sel Texture
---@field _sep Texture
---@field _item DisenchantRow|{ itemID: number, name: string, icon: number|string|nil, quality: number|nil }|nil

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
local scrollOffset = 0
local hiddenView = false -- the grid shows the hidden items, to restore them
local currentPlan = nil ---@type DisenchantPlan|nil
local session = nil ---@type { count: number, materials: table<number, number> }|nil
local dataOverride = nil ---@type { bagItems: DisenchantBagItem[], state: DisenchantState, equipmentSet?: table<string, boolean>, hidden?: table<number, boolean>, hiddenView?: boolean, setsUnreadable?: boolean, reason?: string, session?: { count: number, materials: table<number, number> } }|nil
local lastSubtitle = nil ---@type string|nil
local ui = {} ---@type table<string, any>
local rows = {} ---@type DisenchantRowFrame[]
local sessionRows = {} ---@type { l: FontString, v: FontString }[]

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

--- The rows that fit in the box of the grid, never less than one.
local function VisibleRows()
	return math.max(1, math.floor(((ui.tableBox:GetHeight() or 0) - HEADER_H - 2) / ROW_H))
end

local function LayoutColumns(width)
	local actionW = 26
	local diffW = 86
	local valW = 64
	local ahW = 64
	local gap = 8
	local rightPad = 6
	local diffX = width - rightPad - actionW - diffW
	local valX = diffX - gap - valW
	local ahX = valX - gap - ahW
	local matW = 98
	local matX = ahX - gap - matW
	local nameX = 10
	local nameW = math.max(120, matX - nameX - gap)
	return {
		nameX = nameX,
		nameW = nameW,
		matX = matX,
		matW = matW,
		ahX = ahX,
		ahW = ahW,
		valX = valX,
		valW = valW,
		diffX = diffX,
		diffW = diffW,
		actionRight = ACTION_RIGHT,
	}
end

local function ApplyRowLayout(row, cols)
	row._sel:ClearAllPoints()
	row._sel:SetAllPoints(row)

	row._sep:ClearAllPoints()
	row._sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
	row._sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
	row._sep:SetHeight(1)

	row._iconBox:ClearAllPoints()
	row._iconBox:SetPoint("LEFT", row, "LEFT", cols.nameX, 0)

	row._name:ClearAllPoints()
	row._name:SetPoint("LEFT", row._iconBox, "RIGHT", 8, 0)
	row._name:SetWidth(math.max(60, cols.nameW - ICON_SIZE - 10))

	row._mats:ClearAllPoints()
	row._mats:SetPoint("LEFT", row, "LEFT", cols.matX, 0)
	row._mats:SetWidth(cols.matW)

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
	row._ignore:SetPoint("RIGHT", row, "RIGHT", cols.actionRight, 0)
	row._restore:ClearAllPoints()
	row._restore:SetPoint("RIGHT", row, "RIGHT", cols.actionRight, 0)
end

local function EnsureRow(index)
	local row = rows[index]
	if row then
		return row
	end
	local Theme = Agio.Theme
	row = _G.CreateFrame("Button", nil, ui.tableBox) --[[@as DisenchantRowFrame]]
	row:SetHeight(ROW_H)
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

	row._mats = Theme.CreateText(row, "body", "muted")
	row._mats:SetJustifyH("LEFT")
	row._mats:SetWordWrap(false)

	row._ah = Theme.CreateText(row, "num", "text")
	row._ah:SetJustifyH("RIGHT")

	row._value = Theme.CreateText(row, "num", "text")
	row._value:SetJustifyH("RIGHT")

	row._diff = Theme.CreateText(row, "num", "green")
	row._diff:SetJustifyH("RIGHT")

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

local HEADER_CELLS = { "hdrMats", "hdrAh", "hdrVal", "hdrDiff" }

--- Draws the rows that fit from the scroll offset: the items of the plan, or the hidden ones.
local function RenderRows()
	local plan = currentPlan
	if not plan or not ui.tableBox then
		return
	end
	local Theme = Agio.Theme
	local hiddenItems = hiddenView and Agio.DisenchantPlanner.HiddenItems(HiddenStore()) or {}
	if #hiddenItems == 0 then
		hiddenView = false
	end
	local list = hiddenView and hiddenItems or plan.items
	local fit = VisibleRows()
	scrollOffset = math.max(0, math.min(scrollOffset, #list - fit))
	if ui.scroll then
		ui.scroll:SetRange(#list, fit)
		ui.scroll:SetOffset(scrollOffset, true)
	end

	Theme.Text.SetComposed(ui.hdrObj, function() return Theme.Text.Caps(T(hiddenView and "de_hidden_view" or "de_col_item")) end)
	for i = 1, #HEADER_CELLS do
		ui[HEADER_CELLS[i]]:SetShown(not hiddenView)
	end
	ui.hiddenBtn:SetShown(not hiddenView and plan.hiddenCount > 0)
	ui.backBtn:SetShown(hiddenView)

	local cols = LayoutColumns((ui.tableBox:GetWidth() or 0) - 2)
	local drawn = math.min(fit, #list)
	for i = 1, drawn do
		local item = list[i + scrollOffset]
		local row = EnsureRow(i)
		row._item = item
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", ui.header, "BOTTOMLEFT", 0, -(i - 1) * ROW_H)
		row:SetPoint("TOPRIGHT", ui.header, "BOTTOMRIGHT", 0, -(i - 1) * ROW_H)
		ApplyRowLayout(row, cols)
		Theme.PaintItemIcon(row._iconBox, item.quality)
		row._icon:SetTexture(item.icon or 134400)
		row._name:SetText(item.name)
		ColorName(row._name, item.quality)
		local alpha = 1
		if not hiddenView then
			alpha = item.skillOk and 1 or OFF_ALPHA
			row._mats:SetText(item.skillOk and item.matSummary or T("de_needs_skill", item.requiredSkill))
			row._ah:SetText(Money(item.ahValue))
			row._value:SetText(Money(item.deValue))
			row._diff:SetText(SignedMoney(item.diff))
			ColorGain(row._diff, item.diff)
		end
		row._iconBox:SetAlpha(alpha)
		row._name:SetAlpha(alpha)
		row._ah:SetAlpha(alpha)
		row._value:SetAlpha(alpha)
		row._diff:SetAlpha(alpha)
		row._mats:SetShown(not hiddenView)
		row._ah:SetShown(not hiddenView)
		row._value:SetShown(not hiddenView)
		row._diff:SetShown(not hiddenView)
		row._ignore:SetShown(not hiddenView)
		row._restore:SetShown(hiddenView)
		Theme.Selection(row._sel, item == plan.target and 1 or 0)
		row:Show()
	end
	for i = drawn + 1, #rows do
		rows[i]._item = nil
		rows[i]:Hide()
	end
end

local function Layout()
	if not frame or not ui.body then
		return
	end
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
	ui.hdrObj:SetPoint("LEFT", ui.header, "LEFT", cols.nameX, 0)
	ui.hdrMats:ClearAllPoints()
	ui.hdrMats:SetPoint("LEFT", ui.header, "LEFT", cols.matX, 0)
	ui.hdrMats:SetWidth(cols.matW)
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

	ui.nextHdr = Theme.CreateText(aside, "caps", "muted")
	ui.nextHdr:SetPoint("TOPLEFT", aside, "TOPLEFT", 0, 0)
	Theme.Text.SetComposed(ui.nextHdr, function() return Theme.Text.Caps(T("de_next_header")) end)

	ui.nextIconBox = _G.CreateFrame("Frame", nil, aside)
	ui.nextIconBox:SetSize(NEXT_ICON_SIZE, NEXT_ICON_SIZE)
	ui.nextIconBox:SetPoint("TOPLEFT", ui.nextHdr, "BOTTOMLEFT", 0, -10)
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

	ui.clickNote = Theme.CreateText(aside, "dim", "muted")
	ui.clickNote:SetPoint("TOPLEFT", secureBtn, "BOTTOMLEFT", 0, -8)
	ui.clickNote:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
	ui.clickNote:SetJustifyH("LEFT")
	ui.clickNote:SetWordWrap(true)

	local ruleTok = Theme.Token("rule")
	ui.asideSep = aside:CreateTexture(nil, "ARTWORK")
	ui.asideSep:SetPoint("TOPLEFT", ui.clickNote, "BOTTOMLEFT", 0, -16)
	ui.asideSep:SetSize(ASIDE_W, 1)
	Theme.Color(ui.asideSep, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	ui.listHdr = Theme.CreateText(aside, "caps", "muted")
	ui.listHdr:SetPoint("TOPLEFT", ui.asideSep, "BOTTOMLEFT", 0, -14)
	Theme.Text.SetComposed(ui.listHdr, function() return Theme.Text.Caps(T("de_list_header")) end)

	ui.totalCountL, ui.totalCountV = AddKV(ui.listHdr, -10, "de_total_items", false)
	ui.totalMatL, ui.totalMatV = AddKV(ui.totalCountL, -8, "de_total_materials", false)
	ui.totalGainL, ui.totalGainV = AddKV(ui.totalMatL, -8, "de_total_gain", true)

	ui.sessionSep = aside:CreateTexture(nil, "ARTWORK")
	ui.sessionSep:SetPoint("TOPLEFT", ui.totalGainL, "BOTTOMLEFT", 0, -16)
	ui.sessionSep:SetSize(ASIDE_W, 1)
	Theme.Color(ui.sessionSep, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	ui.sessionHdr = Theme.CreateText(aside, "caps", "muted")
	ui.sessionHdr:SetPoint("TOPLEFT", ui.sessionSep, "BOTTOMLEFT", 0, -14)
	Theme.Text.SetComposed(ui.sessionHdr, function() return Theme.Text.Caps(T("de_session_header")) end)

	sessionRows = {}
	local anchor = ui.sessionHdr
	for i = 1, MAX_SESSION_ROWS do
		local l = Theme.CreateText(aside, "body", "muted")
		l:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, i == 1 and -10 or -8)
		l:SetPoint("RIGHT", aside, "RIGHT", -84, 0)
		l:SetJustifyH("LEFT")
		l:SetWordWrap(false)
		local v = Theme.CreateText(aside, "num", "text")
		v:SetPoint("RIGHT", aside, "RIGHT", 0, 0)
		v:SetPoint("TOP", l, "TOP", 0, 0)
		v:SetJustifyH("RIGHT")
		l:Hide()
		v:Hide()
		sessionRows[i] = { l = l, v = v }
		anchor = l
	end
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
			if currentPlan then
				return T("de_footer_counts", currentPlan.totals.count, currentPlan.hiddenCount)
			end
			return T("de_footer_counts", 0, 0)
		end,
		relayout = Layout,
		escape = true,
		onClose = function()
			DisenchantWindow.Close()
		end,
	})
	ui.body = frame.content

	ui.tableBox = _G.CreateFrame("Frame", nil, ui.body)
	Theme.Paint(ui.tableBox, "inset")

	ui.header = _G.CreateFrame("Frame", nil, ui.tableBox)
	Theme.Paint(ui.header, "table.header")

	ui.hdrObj = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrObj, function() return Theme.Text.Caps(T("de_col_item")) end)
	ui.hdrMats = Theme.CreateText(ui.header, "caps", "muted")
	Theme.Text.SetComposed(ui.hdrMats, function() return Theme.Text.Caps(T("de_col_materials")) end)
	ui.hdrMats:SetJustifyH("LEFT")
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

	local summary = Agio.DisenchantPlanner.SummarizeSession(session)
	local showSession = summary.count > 0
	ui.sessionSep:SetShown(showSession)
	ui.sessionHdr:SetShown(showSession)
	local usedRows = 0
	if showSession then
		local maxItems = math.min(#summary.items, MAX_SESSION_ROWS - 1)
		for i = 1, maxItems do
			local e = summary.items[i]
			local sr = sessionRows[i]
			if sr then
				sr.l:SetText(string.format("%d× %s", e.qty, e.name))
				sr.v:SetText(e.totalValue and Money(e.totalValue) or "—")
				sr.l:Show()
				sr.v:Show()
				usedRows = i
			end
		end
		local totalRow = sessionRows[usedRows + 1]
		if totalRow then
			totalRow.l:SetText(T("de_total_materials"))
			totalRow.v:SetText(Money(summary.totalValue))
			totalRow.l:Show()
			totalRow.v:Show()
			usedRows = usedRows + 1
		end
	end
	for i = usedRows + 1, #sessionRows do
		sessionRows[i].l:Hide()
		sessionRows[i].v:Hide()
	end

	if frame and frame.SetStatus then
		frame:SetStatus(T("de_footer_counts", plan.totals.count, plan.hiddenCount))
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
		nameWidth = cols.nameW,
		nameTextWidth = math.max(60, cols.nameW - ICON_SIZE - 10),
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
	hiddenView = false
	currentPlan = nil
	session = nil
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
end

return DisenchantWindow
