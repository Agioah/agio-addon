-- Disenchant window (DisenchantWindow.lua, #203): two-block layout matching Professions and the approved mockup.
-- Left: grid of disenchantable bag items worth more in materials than at auction (no row action buttons; only the small
-- icon-only ignore button to hide an item permanently). Right: next item breakdown, ONE secure button ("Disenchant next"),
-- list totals and session obtained materials. Opened with /ag disenchant.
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
local MAX_ROWS = 12
local ICON_SIZE = 22
local NEXT_ICON_SIZE = 32
local ACTION_ICON = 16
local MAX_SESSION_ROWS = 6

local BLOCKED_TEXT_KEYS = {
	no_enchanting = "de_blocked_no_enchanting",
	low_skill = "de_blocked_low_skill",
	in_combat = "de_blocked_in_combat",
	bags_full = "de_blocked_bags_full",
	loot_open = "de_blocked_loot_open",
	casting = "de_blocked_casting",
	target_uncertain = "de_blocked_target_uncertain",
	empty = "de_blocked_empty",
}

local WATCHED_EVENTS = {
	"BAG_UPDATE_DELAYED",
	"ITEM_LOCK_CHANGED",
	"PLAYER_EQUIPMENT_CHANGED",
	"LOOT_OPENED",
	"LOOT_CLOSED",
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_SUCCEEDED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP",
	"PLAYER_REGEN_DISABLED",
	"PLAYER_REGEN_ENABLED",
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
---@field _sel Texture
---@field _sep Texture
---@field _item DisenchantRow|nil

local frame = nil ---@type AgioThemeWindowFrame|nil
local eventFrame = nil ---@type Frame|nil
local secureBtn = nil ---@type DisenchantSecureButton|nil
local isOpen = false
local lootOpenFlag = false
local castingFlag = false
local currentPlan = nil ---@type DisenchantPlan|nil
local session = nil ---@type { count: number, materials: table<number, number> }|nil
local dataOverride = nil ---@type { bagItems: DisenchantBagItem[], state: DisenchantState, equipmentSet?: table<string, boolean>, hidden?: table<number, boolean>, spellName?: string, session?: { count: number, materials: table<number, number> } }|nil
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

local function UnregisterEvents()
	if eventFrame then
		eventFrame:UnregisterAllEvents()
	end
end

local function EnsureEventFrame()
	if eventFrame then
		return eventFrame
	end
	eventFrame = _G.CreateFrame("Frame", nil, _G.UIParent)
	eventFrame:SetScript("OnEvent", function(_, event, unit)
		if not isOpen then
			return
		end
		if event == "PLAYER_REGEN_DISABLED" then
			if Agio.UI.DisenchantButton then
				Agio.UI.DisenchantButton.Clear(secureBtn, "combat_start")
			end
			DisenchantWindow.Refresh({ uncertain = false })
			return
		end
		if event == "LOOT_OPENED" then
			lootOpenFlag = true
			DisenchantWindow.Refresh()
			return
		end
		if event == "LOOT_CLOSED" then
			lootOpenFlag = false
			DisenchantWindow.Refresh()
			return
		end
		if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
			if unit == "player" then
				castingFlag = true
				DisenchantWindow.Refresh()
			end
			return
		end
		if event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED"
			or event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
			if unit == "player" then
				castingFlag = false
				DisenchantWindow.Refresh()
			end
			return
		end
		-- BAG_UPDATE_DELAYED, ITEM_LOCK_CHANGED, PLAYER_EQUIPMENT_CHANGED, PLAYER_REGEN_ENABLED:
		-- immediately disarm until the fresh scan verifies the slot identity.
		if Agio.UI.DisenchantButton then
			Agio.UI.DisenchantButton.Clear(secureBtn, event)
		end
		DisenchantWindow.Refresh()
	end)
	return eventFrame
end

local function RegisterEvents()
	local ef = EnsureEventFrame()
	ef:UnregisterAllEvents()
	for i = 1, #WATCHED_EVENTS do
		ef:RegisterEvent(WATCHED_EVENTS[i])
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

local function VerifyLiveTarget()
	local Planner = Agio.DisenchantPlanner
	if dataOverride then
		local t = currentPlan and currentPlan.target or nil
		if not t then
			return false, "no_target"
		end
		for i = 1, #dataOverride.bagItems do
			local b = dataOverride.bagItems[i]
			if b.bag == t.bag and b.slot == t.slot then
				return Planner.VerifyTarget(b, t)
			end
		end
		return false, "missing"
	end
	local t = currentPlan and currentPlan.target or nil
	if not t then
		return false, "no_target"
	end
	local live = Planner.Reader.ReadSlot(t.bag, t.slot)
	return Planner.VerifyTarget(live, t)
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
		actionRight = -8,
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
			if Agio.Kit and Agio.Kit.Notify then
				Agio.Kit.Notify(T("de_hidden_toast", item.name), "info")
			end
			DisenchantWindow.Refresh()
		end
	end, { iconSize = 12, restAlpha = 0.55 })

	row:SetScript("OnEnter", function(self)
		local item = self._item
		if item and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(self, { itemID = item.itemID, id = item.itemID, link = item.link, name = item.name })
			if _G.GameTooltip and type(_G.GameTooltip.AddLine) == "function" and item.matSummary and item.matSummary ~= "" then
				_G.GameTooltip:AddLine(T("de_expected_mat", item.matSummary), 0.78, 0.80, 0.85)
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
	ui.tableBox:SetSize(leftW, math.max(120, h - 38))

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

	for i = 1, #rows do
		local row = rows[i]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", ui.header, "BOTTOMLEFT", 0, -(i - 1) * ROW_H)
		row:SetPoint("TOPRIGHT", ui.header, "BOTTOMRIGHT", 0, -(i - 1) * ROW_H)
		ApplyRowLayout(row, cols)
	end

	ui.filterNote:ClearAllPoints()
	ui.filterNote:SetPoint("TOPLEFT", ui.tableBox, "BOTTOMLEFT", 2, -10)
	ui.filterNote:SetWidth(leftW)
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
		onVerify = VerifyLiveTarget,
		onRefused = function(reason)
			if Agio.Kit and Agio.Kit.Notify then
				Agio.Kit.Notify(BlockedReasonText(reason, currentPlan and currentPlan.target or nil), "warn")
			end
			DisenchantWindow.Refresh({ uncertain = reason ~= "in_combat" })
		end,
		onTooltip = function(self)
			if not (Theme.Tooltip and type(Theme.Tooltip.Show) == "function") then
				return
			end
			local plan = currentPlan
			local t = plan and plan.target or nil
			if plan and plan.canDisenchant and t then
				Theme.Tooltip.Show(self, T("de_btn_tip_item", t.name, t.bag, t.slot))
			else
				Theme.Tooltip.Show(self, BlockedReasonText(plan and plan.blockedReason or "empty", t))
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

	ui.emptyText = Theme.CreateText(ui.tableBox, "body", "muted")
	ui.emptyText:SetPoint("CENTER", ui.tableBox, "CENTER", 0, -10)
	ui.emptyText:SetJustifyH("CENTER")
	ui.emptyText:SetWordWrap(true)
	ui.emptyText:SetWidth(360)
	ui.emptyText:Hide()

	ui.filterNote = Theme.CreateText(ui.body, "dim", "muted")
	ui.filterNote:SetText(T("de_filter_note"))
	ui.filterNote:SetJustifyH("LEFT")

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
		subtitle = BlockedReasonText(plan.blockedReason or "empty", plan.target)
	elseif count == 1 then
		subtitle = T("de_subtitle_one")
	else
		subtitle = T("de_subtitle", count)
	end
	if frame and frame.SetHeader and subtitle ~= lastSubtitle then
		lastSubtitle = subtitle
		frame:SetHeader(T("de_title"), subtitle)
	end

	local visible = math.min(#plan.items, MAX_ROWS)
	for i = 1, visible do
		local item = plan.items[i]
		local row = EnsureRow(i)
		row._item = item
		local isNext = (i == 1)
		Theme.PaintItemIcon(row._iconBox, item.quality)
		row._icon:SetTexture(item.icon or 134400)
		row._name:SetText(item.name)
		ColorName(row._name, item.quality)
		row._mats:SetText(item.matSummary)
		row._ah:SetText(Money(item.ahValue))
		row._value:SetText(Money(item.deValue))
		row._diff:SetText(SignedMoney(item.diff))
		ColorGain(row._diff, item.diff)
		if Theme.Selection then
			Theme.Selection(row._sel, isNext and 1 or 0)
		end
		row:Show()
	end
	for i = visible + 1, #rows do
		rows[i]._item = nil
		rows[i]:Hide()
	end

	if visible == 0 then
		ui.emptyText:SetText(BlockedReasonText(plan.blockedReason or "empty", plan.target))
		ui.emptyText:Show()
	else
		ui.emptyText:Hide()
	end

	local target = plan.target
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

	local spellName = dataOverride and dataOverride.spellName or Agio.DisenchantPlanner.Reader.DisenchantSpellName()
	Agio.UI.DisenchantButton.ApplyTarget(secureBtn, target, spellName, plan.canDisenchant)
	Layout()
end

--- Re-scans bags (or sample override), rebuilds the plan and updates the UI + secure button.
---@param opts? { uncertain?: boolean }
function DisenchantWindow.Refresh(opts)
	if not isOpen or not frame then
		return
	end
	local Planner = Agio.DisenchantPlanner
	local bagItems, state, equipSet, hidden
	if dataOverride then
		bagItems = dataOverride.bagItems or {}
		state = dataOverride.state
		equipSet = dataOverride.equipmentSet or {}
		hidden = dataOverride.hidden or {}
	else
		bagItems = Planner.Reader.ScanBags()
		state = Planner.Reader.PlayerState({ lootOpen = lootOpenFlag, isCasting = castingFlag })
		equipSet = Planner.Reader.EquipmentSetSlots()
		hidden = HiddenStore()
	end
	local plan = Planner.BuildPlan(bagItems, {
		state = state,
		equipmentSet = equipSet,
		hidden = hidden,
		previousTarget = currentPlan and currentPlan.target or nil,
		uncertain = opts and opts.uncertain == true or false,
	})
	Render(plan)
end

--- Opens the Disenchant window, starts watching events and builds the first plan.
function DisenchantWindow.Open()
	Build()
	isOpen = true
	lootOpenFlag = false
	castingFlag = false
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

--- Closes the Disenchant window, disarms the secure button and unregisters every client event.
function DisenchantWindow.Close()
	if not isOpen and not (frame and frame:IsShown()) then
		return
	end
	isOpen = false
	lootOpenFlag = false
	castingFlag = false
	UnregisterEvents()
	if Agio.UI.DisenchantButton then
		Agio.UI.DisenchantButton.Clear(secureBtn, "window_closed")
	end
	if frame and frame:IsShown() then
		frame:Hide()
	end
	currentPlan = nil
	lastSubtitle = nil
	Log("info", "window.close", "Disenchant window closed")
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
	dataOverride = data
	if data and data.session then
		session = data.session
	end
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
	castingFlag = false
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
			DisenchantWindow.Refresh()
		end
	end)
end

return DisenchantWindow
