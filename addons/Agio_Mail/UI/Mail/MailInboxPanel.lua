-- MailInboxPanel: the Buzón section of the mail window: the "Recoger:" row (Todo / Oro / Detener), the segmented
-- Entrada / Historial (N) next to the shared search box, and the inbox list or the 7-day history table.
-- The metrics are the prototype's (design/prototype/app.css, mail.js): buttons 30 px, the segment and the search 30 px,
-- 14 px between the rows of the column, a table of a 28 px header and 30 px rows with the 10 px cell padding.
-- The slim activity strip lives at the foot of the Buzón aside (MailAsidePanel).
-- It builds the widgets and lays them out; what they show and what the buttons do stays in MailPanel, which
-- shares its helpers and state with this panel through the table `S` and receives the widgets as `N`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailInboxPanel
local Panel = {}
Agio.UI.MailInboxPanel = Panel

local CONTROL_H = 30 -- prototype .bt and .sg height (the segment is 28 px inside its 1 px border)
local BUTTON_GAP = 6 -- prototype .row gap between the buttons of "Recoger:"
local LABEL_GAP = 7 -- between "Recoger:" and its first button
local SEGMENT_GAP = 8 -- prototype gap between the segment and the search box
local SEGMENT_PAD = 11 -- prototype .sg button padding: 11 px on each side of its label
local CELL_PAD = 10 -- prototype .t th / .t td padding
local REFRESH_BTN = 28 -- the refresh icon beside the search box: the buy lists' refresh icon (QuickBuyList K.ICON_BTN)
-- The rows of the Buzón column are apart by the variation's gap (the prototype's .ct gap).
local function RowGap()
	return Agio.Theme.Num("gap")
end
-- The top of the segment and search row, and of the table (or the history note) under it.
local function TopSearch()
	return CONTROL_H + RowGap()
end
local function TopTable()
	return TopSearch() + CONTROL_H + RowGap()
end

--- The text in a theme token's colour (an escape code over the text), so a tint follows the variation and the accent.
---@param token string a theme colour token ("acc", "info", "good", "bad", "muted", ...)
---@param text any
---@return string
function Panel.Colored(token, text)
	local r, g, b = Agio.Theme.Get(token)
	return string.format("|cff%02x%02x%02x%s|r", math.floor((r or 1) * 255 + 0.5), math.floor((g or 1) * 255 + 0.5),
		math.floor((b or 1) * 255 + 0.5), tostring(text))
end

--- Makes a prototype button primary (filled with the accent, "Todo" when nothing blocks it) or plain.
---@param btn table the button of Theme.Button.Create
---@param on boolean
function Panel.SetFilled(btn, on)
	if not btn then
		return
	end
	btn._variant = on and "primary" or "default"
	btn._role = on and "button.primary" or "button"
	btn:Restyle()
end

--- Shows a segment of Entrada / Historial as the active (filled with the accent) one, the other as plain text: the
--- prototype's .sg button.on, painted by the "seg" role.
---@param btn table
---@param on boolean
function Panel.SetSegmentActive(btn, on)
	if not btn then
		return
	end
	btn._variant = on and "primary" or "ghost"
	btn._role = "seg"
	btn._active = on == true
	btn:Restyle()
end

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and layout functions
function Panel.Create(S)
	local N = {}
	local Guard, SCROLLBAR_W, T, TABLE_HEADER_H, Theme, body = S.Guard, S.SCROLLBAR_W, S.T, S.TABLE_HEADER_H, S.Theme, S.body
	local asideOpen = S.asideOpen -- the Buzón aside host: the activity strip sits at its foot

	N.left = CreateFrame("Frame", nil, body)
	N.left:SetAllPoints(body)
	N.left:SetClipsChildren(true)

	-- "Recoger:" and its buttons: Todo (filled while it can run), Oro, and Detener at the right end while an operation runs.
	local actionsBar = CreateFrame("Frame", nil, N.left)
	actionsBar:SetHeight(CONTROL_H)
	actionsBar:SetPoint("TOPLEFT", 0, 0)
	actionsBar:SetPoint("TOPRIGHT", 0, 0)

	local collectLbl = Theme.CreateText(actionsBar, "label", "muted")
	collectLbl:SetPoint("LEFT", actionsBar, "LEFT", 0, 0)
	collectLbl:SetText(Theme.Text.Caps(T("mail_collect_label")))

	N.openAllBtn = Theme.Button.Create(actionsBar, { text = T("mail_collect_all"), width = 86, height = CONTROL_H, variant = "primary" })
	N.openGoldBtn = Theme.Button.Create(actionsBar, { text = T("mail_collect_gold"), width = 92, height = CONTROL_H })
	N.stopBtn = Theme.Button.Create(actionsBar, { text = T("mail_stop"), width = 76, height = CONTROL_H, variant = "danger" })

	function N.LayoutActionButtons()
		collectLbl:SetText(Theme.Text.Caps(T("mail_collect_label")))
		local labelW = Theme.MeasureText(collectLbl, 0) or 0
		N.openAllBtn:ClearAllPoints()
		N.openAllBtn:SetPoint("LEFT", actionsBar, "LEFT", labelW + LABEL_GAP, 0)
		N.openGoldBtn:ClearAllPoints()
		N.openGoldBtn:SetPoint("LEFT", N.openAllBtn, "RIGHT", BUTTON_GAP, 0)
		N.stopBtn:ClearAllPoints()
		N.stopBtn:SetPoint("RIGHT", actionsBar, "RIGHT", 0, 0)
	end
	actionsBar:SetScript("OnSizeChanged", Guard("layout.actions", N.LayoutActionButtons))
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(Guard("layout.actions.fonts", N.LayoutActionButtons))
	end
	N.LayoutActionButtons()

	-- The activity strip: at the foot of the Buzón aside, slim (status text over a thin progress track). Hidden until shown.
	local statusWrap = CreateFrame("Frame", nil, asideOpen)
	statusWrap:SetHeight(22)
	statusWrap:SetPoint("BOTTOMLEFT", asideOpen, "BOTTOMLEFT", 0, 0)
	statusWrap:SetPoint("BOTTOMRIGHT", asideOpen, "BOTTOMRIGHT", 0, 0)
	statusWrap:Hide()
	N.statusWrap = statusWrap

	N.statusTxt = Theme.CreateText(statusWrap, "small")
	N.statusTxt:SetPoint("TOPLEFT", 2, -1)
	N.statusTxt:SetPoint("TOPRIGHT", -2, -1)
	N.statusTxt:SetJustifyH("LEFT")
	N.statusTxt:SetText(T("mail_ready"))

	N.statusTrack = CreateFrame("Frame", nil, statusWrap)
	N.statusTrack:SetHeight(3)
	N.statusTrack:SetPoint("BOTTOMLEFT", 0, 1)
	N.statusTrack:SetPoint("BOTTOMRIGHT", 0, 1)
	local statusTrackBg = N.statusTrack:CreateTexture(nil, "BACKGROUND")
	statusTrackBg:SetAllPoints()
	Agio.Theme.Color(statusTrackBg, "track", 1, 1, 1, 0.08)

	N.statusFill = N.statusTrack:CreateTexture(nil, "ARTWORK")
	N.statusFill:SetPoint("TOPLEFT", 0, 0)
	N.statusFill:SetPoint("BOTTOMLEFT", 0, 0)
	N.statusFill:SetWidth(0.001)
	local accTok = Theme.Token("acc")
	Agio.Theme.Color(N.statusFill, "fill", accTok[1], accTok[2], accTok[3], 0.85)
	N.statusFill:Hide()

	-- The Buzón search row: the segment Entrada / Historial [N] (one inset with its two buttons, the active one
	-- filled), then the shared search box (plain words matched against the sender, subject and attached items).
	N.boxView = "in"
	N.segBox = CreateFrame("Frame", nil, N.left)
	N.segBox:SetClipsChildren(true)
	Theme.Paint(N.segBox, "inset")
	N.viewInBtn = Theme.Button.Create(N.segBox, { text = T("mail_history_entry"), width = 64, height = CONTROL_H - 2, variant = "primary" })
	N.viewHistBtn = Theme.Button.Create(N.segBox, { text = T("mail_history_tab"), width = 104, height = CONTROL_H - 2, variant = "ghost" })
	N.viewInBtn._role, N.viewHistBtn._role = "seg", "seg"
	N.viewHistBtn._label:ClearAllPoints()
	N.viewHistBtn._label:SetPoint("LEFT", N.viewHistBtn, "LEFT", 10, 0)
	local histBadge = CreateFrame("Frame", nil, N.viewHistBtn)
	histBadge:SetHeight(18)
	histBadge:SetPoint("RIGHT", N.viewHistBtn, "RIGHT", -SEGMENT_PAD, 0)
	Theme.Paint(histBadge, "badge.acc")
	local histBadgeTxt = Theme.CreateText(histBadge, "badge")
	histBadgeTxt:SetPoint("CENTER", 0, 0)
	histBadgeTxt:SetText("0")
	N.viewHistBtn._badge = histBadge
	N.viewHistBtn._badgeTxt = histBadgeTxt
	N.searchBox = Theme.Fields.CreateSearchBox(N.left, {
		width = 180,
		height = CONTROL_H,
		placeholder = Agio.Strings.T("theme", "search_placeholder"),
		tip = Agio.Strings.T("theme", "search_tip"),
	})
	-- The refresh of the inbox: an icon alone (the rule of the small icon controls). Its look, tooltip and click are MailPanel's.
	N.refreshBtn = Agio.Kit.CreateIgnoreButton(N.left, REFRESH_BTN, "", nil, {
		iconName = "refresh", iconSize = 14, restAlpha = 0.75,
	})

	--- Sizes the segment to its labels and sets the search box beside it, to the right edge of the column. The refresh icon
	--- sits at that edge and the search box shrinks to leave it room; the Historial view has no refresh (its data is local).
	function N.LayoutTopRow()
		local inW = math.max(56, math.ceil((Theme.MeasureText(N.viewInBtn._label, 0) or 0) + SEGMENT_PAD * 2))
		local badgeW = math.max(18, math.ceil((Theme.MeasureText(N.viewHistBtn._badgeTxt, 0) or 0) + 14))
		N.viewHistBtn._badge:SetWidth(badgeW)
		-- The prototype's .badge.acc: the count in the accent.
		N.viewHistBtn._badgeTxt:SetTextColor(Theme.Get("acc"))
		local histW = math.max(76, math.ceil((Theme.MeasureText(N.viewHistBtn._label, 0) or 0) + 10 + 6 + badgeW + SEGMENT_PAD))
		local width = N.left:GetWidth() or 0
		if width > 0 then
			histW = math.min(histW, math.max(76, math.floor(width * 0.48)))
		end
		N.viewInBtn:ClearAllPoints()
		N.viewInBtn:SetWidth(inW)
		N.viewInBtn:SetPoint("TOPLEFT", N.segBox, "TOPLEFT", 1, -1)
		N.viewHistBtn:ClearAllPoints()
		N.viewHistBtn:SetWidth(histW)
		N.viewHistBtn:SetPoint("TOPLEFT", N.viewInBtn, "TOPRIGHT", 0, 0)
		N.segBox:ClearAllPoints()
		N.segBox:SetSize(inW + histW + 2, CONTROL_H)
		N.segBox:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, -TopSearch())
		local refreshShown = N.boxView ~= "hist"
		N.refreshBtn:SetShown(refreshShown)
		N.refreshBtn:ClearAllPoints()
		N.refreshBtn:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", 0, -(TopSearch() + (CONTROL_H - REFRESH_BTN) / 2))
		N.searchBox:ClearAllPoints()
		N.searchBox:SetPoint("TOPLEFT", N.segBox, "TOPRIGHT", SEGMENT_GAP, 0)
		if refreshShown then
			N.searchBox:SetPoint("RIGHT", N.refreshBtn, "LEFT", -BUTTON_GAP, 0)
		else
			N.searchBox:SetPoint("RIGHT", N.left, "RIGHT", 0, 0)
		end
		N.searchBox:SetHeight(CONTROL_H)
	end

	--- Updates the count badge on the Historial segment button and reflows the top row.
	---@param count number
	function N.SetHistoryCount(count)
		N.viewHistBtn._badgeTxt:SetText(tostring(count or 0))
		N.LayoutTopRow()
	end

	--- Shows one segment as the active one (filled) and the other as plain text.
	---@param view string "in" | "hist"
	function N.SetSegmentView(view)
		Panel.SetSegmentActive(N.viewInBtn, view ~= "hist")
		Panel.SetSegmentActive(N.viewHistBtn, view == "hist")
		N.LayoutTopRow()
	end

	-- Inbox table: a panel with a 28 px header (ASUNTO, VALOR / ADJ.), the rows below and the slim scroll bar over the right edge.
	N.inboxBox = CreateFrame("Frame", nil, N.left)
	N.inboxBox:SetClipsChildren(true)
	Theme.Paint(N.inboxBox, "panel")

	local inboxHdr = CreateFrame("Frame", nil, N.inboxBox)
	inboxHdr:SetHeight(TABLE_HEADER_H)
	inboxHdr:SetPoint("TOPLEFT", 1, -1)
	inboxHdr:SetPoint("TOPRIGHT", -1, -1)
	Theme.Paint(inboxHdr, "table.header")

	local inboxHdrSubj = Theme.CreateText(inboxHdr, "colhead")
	inboxHdrSubj:SetPoint("LEFT", CELL_PAD, 0)
	inboxHdrSubj:SetText(T("mail_col_subject"))

	local inboxHdrVal = Theme.CreateText(inboxHdr, "colhead")
	inboxHdrVal:SetPoint("RIGHT", -CELL_PAD, 0)
	inboxHdrVal:SetText(T("mail_col_value"))
	--- The value column leaves the room of the scroll bar while the bar shows.
	---@param room number
	function N.SetValueInset(room)
		inboxHdrVal:ClearAllPoints()
		inboxHdrVal:SetPoint("RIGHT", -(CELL_PAD + room), 0)
	end

	N.inboxViewport = CreateFrame("Frame", nil, N.inboxBox)
	N.inboxViewport:SetPoint("TOPLEFT", 1, -(TABLE_HEADER_H + 1))
	N.inboxViewport:SetPoint("BOTTOMRIGHT", -1, 1)
	N.inboxViewport:SetClipsChildren(true)
	N.inboxViewport:EnableMouseWheel(true)

	N.inboxEmptyTxt = Theme.CreateText(N.inboxViewport, "cell")
	N.inboxEmptyTxt:SetPoint("CENTER")
	N.inboxEmptyTxt:SetText(T("mail_inbox_empty"))

	N.inboxItems = {}
	N.inboxOffset = 0
	N.inboxRows = {}

	N.inboxScrollBar = Agio.UI.CreateSlimScrollBar(N.inboxBox, {
		width = SCROLLBAR_W,
		onScroll = function(offset)
			N.inboxOffset = math.floor(offset + 0.5)
			if N.RenderInboxRows then
				N.RenderInboxRows()
			end
		end,
	})
	if N.inboxScrollBar then
		N.inboxScrollBar:SetPoint("TOPRIGHT", N.inboxBox, "TOPRIGHT", -1, -1)
		N.inboxScrollBar:SetFrameLevel(inboxHdr:GetFrameLevel() + 5)
		N.inboxScrollBar:SetPoint("BOTTOMRIGHT", N.inboxBox, "BOTTOMRIGHT", -1, 1)
	end

	-- Historial: note, fixed header (REMITENTE / ASUNTO / VACIADO), rows and its own scroll bar.
	N.histNote = Theme.CreateText(N.left, "text")
	N.histNote:SetHeight(30)
	N.histNote:SetJustifyH("LEFT")
	N.histNote:SetWordWrap(true)
	N.histNote:SetText(Panel.Colored("muted", T("mail_history_note")))
	N.histNote:Hide()

	N.histBox = CreateFrame("Frame", nil, N.left)
	N.histBox:SetClipsChildren(true)
	Theme.Paint(N.histBox, "panel")
	N.histBox:Hide()

	local histHdr = CreateFrame("Frame", nil, N.histBox)
	histHdr:SetHeight(TABLE_HEADER_H)
	histHdr:SetPoint("TOPLEFT", 1, -1)
	histHdr:SetPoint("TOPRIGHT", -1, -1)
	Theme.Paint(histHdr, "table.header")

	-- A header is its label and a hover zone over it, with the column tooltip (the full name and what it means).
	local function HistHeader(text, point, relPoint, x, tipKey)
		local fs = Theme.CreateText(histHdr, "colhead")
		fs:SetPoint(point, histHdr, relPoint, x, 0)
		fs:SetText(text)
		local zone = CreateFrame("Frame", nil, histHdr)
		zone:SetAllPoints(fs)
		Agio.Kit.InstallColumnTip(zone, function()
			return Agio.Kit.ColumnTipText(T(tipKey .. "_name"), T(tipKey .. "_help"))
		end)
		return fs
	end
	N.histHdrSender = HistHeader(T("mail_history_col_sender"), "LEFT", "LEFT", CELL_PAD, "mail_history_tip_sender")
	N.histHdrSubject = HistHeader(T("mail_history_col_subject"), "LEFT", "LEFT", 150, "mail_history_tip_subject")
	N.histHdrEmptied = HistHeader(T("mail_history_col_emptied"), "RIGHT", "RIGHT", -CELL_PAD, "mail_history_tip_emptied")

	N.histViewport = CreateFrame("Frame", nil, N.histBox)
	N.histViewport:SetPoint("TOPLEFT", 1, -(TABLE_HEADER_H + 1))
	N.histViewport:SetPoint("BOTTOMRIGHT", -1, 1)
	N.histViewport:SetClipsChildren(true)
	N.histViewport:EnableMouseWheel(true)

	N.histEmptyTxt = Theme.CreateText(N.histViewport, "cell")
	N.histEmptyTxt:SetPoint("CENTER")
	N.histEmptyTxt:SetText(T("mail_history_empty"))

	N.histItems = {}
	N.histOffset = 0
	N.histRows = {}
	N.histScrollBar = Agio.UI.CreateSlimScrollBar(N.histBox, {
		width = SCROLLBAR_W,
		onScroll = function(offset)
			N.histOffset = math.floor(offset + 0.5)
			if N.RenderHistoryRows then
				N.RenderHistoryRows()
			end
		end,
	})
	if N.histScrollBar then
		N.histScrollBar:SetPoint("TOPRIGHT", N.histBox, "TOPRIGHT", -1, -1)
		N.histScrollBar:SetFrameLevel(histHdr:GetFrameLevel() + 5)
		N.histScrollBar:SetPoint("BOTTOMRIGHT", N.histBox, "BOTTOMRIGHT", -1, 1)
	end

	--- Places the inbox list (and the reader, which shares its rectangle) and the history table: under the search row
	--- (the history table under its note), down to the column's foot.
	function N.LayoutInboxArea()
		N.histNote:ClearAllPoints()
		N.histNote:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, -TopTable())
		N.histNote:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", 0, -TopTable())
		N.inboxBox:ClearAllPoints()
		N.inboxBox:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, -TopTable())
		N.inboxBox:SetPoint("BOTTOMRIGHT", N.left, "BOTTOMRIGHT", 0, 0)
		N.histBox:ClearAllPoints()
		N.histBox:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, -(TopTable() + 30 + RowGap()))
		N.histBox:SetPoint("BOTTOMRIGHT", N.left, "BOTTOMRIGHT", 0, 0)
		N.LayoutTopRow()
	end

	--- Switches the activity strip between full height (text + bar) and compact height (progress bar only).
	---@param compact boolean
	function N.SetStripCompact(compact)
		local nextCompact = compact == true
		if N.statusCompact == nextCompact then
			return
		end
		N.statusCompact = nextCompact
		N.statusWrap:SetHeight(nextCompact and 8 or 22)
	end

	--- Shows or hides the activity strip in the Buzón aside.
	---@param shown boolean
	function N.SetStripShown(shown)
		N.statusWrap:SetShown(shown == true)
	end

	--- Refreshes the texts when the language changes.
	function N.Relayout() -- luacheck: ignore
		N.viewInBtn._label:SetText(T("mail_history_entry"))
		N.viewHistBtn._label:SetText(T("mail_history_tab"))
		N.LayoutTopRow()
	end

	N.SetSegmentView(N.boxView)
	N.LayoutInboxArea()
	Theme.OnChange(Guard("layout.inbox.theme", function()
		N.LayoutActionButtons()
		N.LayoutInboxArea()
	end))

	return N
end

return Panel
