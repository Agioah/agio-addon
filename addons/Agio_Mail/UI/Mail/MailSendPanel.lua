-- MailSendPanel: the Envío section of the mail window: the shared item search ("OBJETOS A ENVIAR") above the table
-- (the preview/list, or the plan grouped by alt), the gold field (three coin boxes), the send mode select (Enviar lo
-- marcado / Enviar todo (no ignorado) / Repartir a mis alts) and one Enviar button. The recipient box and Contactos are
-- built in the Envío aside (MailAsidePanel and this panel's recipient host), and the hidden-items eye belongs to the
-- table header, aligned over the row eyes, as in the prototype.
-- It builds the widgets and lays them out; what they show and what the buttons do stays in MailPanel, which
-- shares its helpers and state with this panel through the table `S` and receives the widgets as `N`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailSendPanel
local Panel = {}
Agio.UI.MailSendPanel = Panel

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and layout functions
function Panel.Create(S)
	local N = {}
	local Guard, SCROLLBAR_W, T, TABLE_HEADER_H, Theme, body, ClearSelection = S.Guard, S.SCROLLBAR_W, S.T, S.TABLE_HEADER_H, S.Theme, S.body, S.ClearSelection
	local recipientHost = S.recipientHost

	N.right = CreateFrame("Frame", nil, body)
	N.right:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
	N.right:SetPoint("BOTTOMRIGHT", 0, 0)
	N.right:SetClipsChildren(true)

	-- Recipient: the box and Contactos, in the aside (the recipient row of the prototype's send aside: 38 px tall).
	N.contactosBtn = Theme.Button.Create(recipientHost, { text = T("mail_contacts"), width = 90, height = 38 })
	N.contactosBtn:SetPoint("TOPRIGHT", recipientHost, "TOPRIGHT", 0, -26)

	N.toInput = Theme.Fields.CreateEditBox(recipientHost, { width = 180, height = 38 })
	N.toInput:SetPoint("TOPLEFT", recipientHost, "TOPLEFT", 0, -26)
	N.toInput:SetPoint("RIGHT", N.contactosBtn, "LEFT", -6, 0)

	-- "OBJETOS A ENVIAR": the shared item search (plain words, ";" separates alternatives) above the table, as in the
	-- prototype's send column (label then search box, 30 px row).
	local searchRow = CreateFrame("Frame", nil, N.right)
	searchRow:SetHeight(30)
	searchRow:SetPoint("TOPLEFT", 0, 0)
	searchRow:SetPoint("TOPRIGHT", 0, 0)
	N.searchRow = searchRow

	N.objLbl = Theme.CreateText(searchRow, "section")
	N.objLbl:SetPoint("LEFT", searchRow, "LEFT", 0, 0)
	N.objLbl:SetText(T("mail_send_objects"))

	N.searchBox = Theme.Fields.CreateSearchBox(searchRow, {
		height = 30,
		placeholder = Agio.Strings.T("theme", "search_placeholder"),
		tip = Agio.Strings.T("theme", "search_tip"),
	})
	N.searchBox:SetPoint("LEFT", N.objLbl, "RIGHT", 8, 0)
	N.searchBox:SetPoint("RIGHT", searchRow, "RIGHT", 0, 0)

	-- The table fills the panel below the search row and above the bottom bar.
	local previewBox = CreateFrame("Frame", nil, N.right)
	previewBox:SetPoint("TOPLEFT", 0, -40)
	previewBox:SetPoint("BOTTOMRIGHT", 0, 40)
	previewBox:SetClipsChildren(true)
	Theme.Paint(previewBox, "panel")
	N.previewBox = previewBox

	N.previewTblHdr = CreateFrame("Frame", nil, previewBox)
	N.previewTblHdr:SetHeight(TABLE_HEADER_H)
	N.previewTblHdr:SetPoint("TOPLEFT", 1, -1)
	N.previewTblHdr:SetPoint("TOPRIGHT", -1, -1)
	Theme.Paint(N.previewTblHdr, "table.header")

	N.previewHdrObj = Theme.CreateText(N.previewTblHdr, "colhead")
	N.previewHdrObj:SetPoint("LEFT", 10, 0)
	N.previewHdrObj:SetText(T("mail_col_item"))

	-- The hidden-items eye lives in the table header, right of CANT., centred over the row eyes (prototype: the third
	-- column of the Envío table, a 28 px button in a cell of 10 px padding).
	N.toggleIgnoredBtn = Agio.Kit.CreateIgnoreButton(N.previewTblHdr, 22, T("mail_toggle_ignored_show", 0), nil, { iconSize = 16 })
	N.previewHdrQty = Theme.CreateText(N.previewTblHdr, "colhead")
	--- Places the eye and CANT. over their columns, which leave the room of the scroll bar while it shows.
	---@param room number
	function N.SetHeaderInset(room)
		if N.toggleIgnoredBtn then
			N.toggleIgnoredBtn:ClearAllPoints()
			N.toggleIgnoredBtn:SetPoint("CENTER", N.previewTblHdr, "RIGHT", -(24 + room), 0)
		end
		N.previewHdrQty:ClearAllPoints()
		N.previewHdrQty:SetPoint("RIGHT", N.previewTblHdr, "RIGHT", -(58 + room), 0)
	end
	N.SetHeaderInset(0)
	N.previewHdrQty:SetText(T("mail_col_qty"))

	N.previewHdrWhy = Theme.CreateText(N.previewTblHdr, "section", 9)
	N.previewHdrWhy:SetPoint("RIGHT", N.previewHdrQty, "LEFT", -54, 0)
	N.previewHdrWhy:SetText(T("mail_col_why"))
	N.previewHdrWhy:Hide()

	-- Selection count and its Clear link, after the OBJETO header (anchored, so they never overlap it)
	N.selCountTxt = Theme.CreateText(N.previewTblHdr, "section", 9)
	N.selCountTxt:SetPoint("LEFT", N.previewHdrObj, "RIGHT", 10, 0)
	N.selCountTxt:Hide()
	N.clearSelBtn = CreateFrame("Button", nil, N.previewTblHdr)
	N.clearSelBtn:SetHeight(TABLE_HEADER_H)
	N.clearSelLbl = Theme.CreateText(N.clearSelBtn, "accent", 9)
	N.clearSelLbl:SetPoint("LEFT", 0, 0)
	N.clearSelLbl:SetText(T("mail_clear_selection"))
	N.clearSelBtn:SetPoint("LEFT", N.selCountTxt, "RIGHT", 8, 0)
	N.clearSelBtn:SetScript("OnClick", Guard("selection.clear", function()
		ClearSelection()
	end))
	N.clearSelBtn:Hide()

	N.previewViewport = CreateFrame("Frame", nil, previewBox)
	N.previewViewport:SetPoint("TOPLEFT", 1, -(TABLE_HEADER_H + 1))
	N.previewViewport:SetPoint("BOTTOMRIGHT", -1, 1)
	N.previewViewport:SetClipsChildren(true)
	N.previewViewport:EnableMouseWheel(true)

	N.previewEmptyTxt = Theme.CreateText(N.previewViewport, "dim", 10)
	N.previewEmptyTxt:SetPoint("CENTER")
	N.previewEmptyTxt:SetText(T("mail_preview_empty"))

	N.previewItems = {}
	N.previewOffset = 0
	N.previewRows = {}

	N.previewScrollBar = Agio.UI.CreateSlimScrollBar(previewBox, {
		width = SCROLLBAR_W,
		onScroll = function(offset)
			N.previewOffset = math.floor(offset + 0.5)
			if N.RenderPreviewRows then
				N.RenderPreviewRows()
			end
		end,
	})
	if N.previewScrollBar then
		N.previewScrollBar:SetPoint("TOPRIGHT", previewBox, "TOPRIGHT", -1, -1)
		N.previewScrollBar:SetFrameLevel(N.previewTblHdr:GetFrameLevel() + 5)
		N.previewScrollBar:SetPoint("BOTTOMRIGHT", previewBox, "BOTTOMRIGHT", -1, 1)
	end

	-- Bottom bar (the prototype's row under the table): the gold field (three coin boxes, a working control that stores
	-- nothing) on the left, the send mode select and the single Enviar on the right.
	N.bottomBar = CreateFrame("Frame", nil, N.right)
	N.bottomBar:SetHeight(30)
	N.bottomBar:SetPoint("BOTTOMLEFT", 0, 0)
	N.bottomBar:SetPoint("BOTTOMRIGHT", 0, 0)

	N.goldInput = Theme.Fields.CreateMoneyInput(N.bottomBar, { height = 30 })
	N.goldInput:SetPoint("LEFT", N.bottomBar, "LEFT", 0, 0)
	N.goldInput:SetCopper(0)
	N.goldInput:Show()

	N.sendBtn = Theme.Button.Create(N.bottomBar, { text = T("mail_send"), width = 88, height = 30, variant = "primary" })
	N.sendBtn:SetPoint("RIGHT", N.bottomBar, "RIGHT", 0, 0)

	local modes = {
		{ id = "sel", label = T("mail_send_mode_sel") },
		{ id = "all", label = T("mail_send_mode_all") },
		{ id = "alts", label = T("mail_send_mode_alts") },
	}
	N.sendModes = modes
	local sendModePicker = Theme.Choice.CreateSelect(N.bottomBar, modes, "sel", function(id)
		if N.OnSendMode then
			N.OnSendMode(id)
		end
	end, { minWidth = 210, tooltip = T("mail_send_mode_sel") })
	N.sendModePicker = sendModePicker
	sendModePicker:SetPoint("RIGHT", N.sendBtn, "LEFT", -8, 0)

	-- In a narrow column the gold field takes a line of its own over the select and the button.
	local function LayoutBottom()
		local width = N.right:GetWidth() or 0
		local need = (N.goldInput:GetWidth() or 0) + 8 + (sendModePicker:GetWidth() or 0) + 8 + (N.sendBtn:GetWidth() or 0)
		local twoLines = width > 0 and need > width
		N.goldInput:ClearAllPoints()
		if twoLines then
			N.goldInput:SetPoint("BOTTOMLEFT", N.bottomBar, "TOPLEFT", 0, 8)
		else
			N.goldInput:SetPoint("LEFT", N.bottomBar, "LEFT", 0, 0)
		end
		previewBox:SetPoint("BOTTOMRIGHT", 0, twoLines and 78 or 40)
	end
	N.right:HookScript("OnSizeChanged", Guard("layout.send", LayoutBottom))
	LayoutBottom()

	return N
end

return Panel
