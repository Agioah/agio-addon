-- MailReaderPanel: the mail reader that replaces the inbox list: sender, subject, days left, money, attachments, body and the take / delete buttons.
-- It builds the widgets and lays them out; what they show and what the buttons do stays in MailPanel, which
-- shares its helpers and state with this panel through the table `S` and receives the widgets as `N`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailReaderPanel
local Panel = {}
Agio.UI.MailReaderPanel = Panel

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and layout functions
function Panel.Create(S)
	local N = {}
	local Guard, Kit, NMailInboxPanel, READER_ATTACH_CELL, READER_ATTACH_COLS, READER_MAX_ATTACHMENTS, READER_ATTACH_ROWS, T, Theme, CloseReader, ReaderAct, TakeSlot = S.Guard, S.Kit, S.NMailInboxPanel, S.READER_ATTACH_CELL, S.READER_ATTACH_COLS, S.READER_MAX_ATTACHMENTS, S.READER_ATTACH_ROWS, S.T, S.Theme, S.CloseReader, S.ReaderAct, S.TakeSlot

	N.readerBox = CreateFrame("Frame", nil, NMailInboxPanel.left)
	N.readerBox:SetAllPoints(NMailInboxPanel.inboxBox)
	N.readerBox:SetClipsChildren(true)
	N.readerBox:EnableMouse(true)
	Theme.Paint(N.readerBox, "popup", { kind = "section" })
	N.readerBox:SetFrameLevel(NMailInboxPanel.inboxBox:GetFrameLevel() + 10)
	N.readerBox:Hide()

	N.backBtn = Theme.Button.Create(N.readerBox, { text = T("mail_back"), width = 64, height = 20, onClick = Guard("reader.back", function()
		CloseReader("back")
	end) })
	N.backBtn:SetPoint("TOPLEFT", 6, -6)

	N.rdFrom = Theme.CreateText(N.readerBox, "dim", 9)
	N.rdFrom:SetPoint("TOPLEFT", 6, -32)
	N.rdFrom:SetPoint("TOPRIGHT", -6, -32)
	N.rdFrom:SetJustifyH("LEFT")

	N.rdSubject = Theme.CreateText(N.readerBox, "title", 11)
	N.rdSubject:SetPoint("TOPLEFT", 6, -46)
	N.rdSubject:SetPoint("TOPRIGHT", -6, -46)
	N.rdSubject:SetJustifyH("LEFT")
	N.rdSubject:SetWordWrap(true)

	N.rdDays = Theme.CreateText(N.readerBox, "dim", 9)
	N.rdDays:SetPoint("TOPLEFT", 6, -76)
	N.rdDays:SetPoint("TOPRIGHT", -6, -76)
	N.rdDays:SetJustifyH("LEFT")

	N.rdMoney = Theme.CreateText(N.readerBox, "text", 10)
	N.rdMoney:SetPoint("TOPLEFT", 6, -92)
	N.rdMoney:SetPoint("TOPRIGHT", -6, -92)
	N.rdMoney:SetJustifyH("LEFT")

	-- Attachment strip: up to 16 slots, 6 per row; the item tooltip is the item's own.
	local attachBox = CreateFrame("Frame", nil, N.readerBox)
	attachBox:SetPoint("TOPLEFT", 6, -110)
	attachBox:SetPoint("TOPRIGHT", -6, -110)
	attachBox:SetHeight(READER_ATTACH_CELL * READER_ATTACH_ROWS)

	N.attachBtns = {}
	-- An attachment slot of the reader: its item icon and the count of the stack.
	---@class MailAttachButton: Button
	---@field _icon Texture
	---@field _count FontString
	for i = 1, READER_MAX_ATTACHMENTS do
		local col = (i - 1) % READER_ATTACH_COLS
		local rowN = math.floor((i - 1) / READER_ATTACH_COLS)
		local b = CreateFrame("Button", nil, attachBox) ---@cast b MailAttachButton
		b:SetSize(READER_ATTACH_CELL - 4, READER_ATTACH_CELL - 4)
		b:SetPoint("TOPLEFT", attachBox, "TOPLEFT", col * READER_ATTACH_CELL, -rowN * READER_ATTACH_CELL)
		b._icon = b:CreateTexture(nil, "ARTWORK")
		b._icon:SetAllPoints()
		b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		b._count = Theme.CreateText(b, "text", 9)
		b._count:SetPoint("BOTTOMRIGHT", -2, 2)
		b._count:SetJustifyH("RIGHT")
		b:SetScript("OnEnter", function(self)
			if self._item and Kit then
				Kit.ShowItemTooltip(self, self._item)
			end
		end)
		b:SetScript("OnLeave", function()
			if Kit then
				Kit.HideItemTooltip()
			end
		end)
		-- Right click takes just this slot through the same guards; it never starts the take-all chain.
		b:RegisterForClicks("RightButtonUp")
		b:SetScript("OnClick", Guard("reader.attachment", function(self, button)
			if button ~= "RightButton" or not (self._item and self._item.slot) then
				return
			end
			TakeSlot(self._item.slot)
		end))
		b:Hide()
		N.attachBtns[i] = b
	end

	local bodyBox, _, bodyChild = Agio.UI.CreateSlimScrollFrame(N.readerBox, {})
	N.bodyBox = bodyBox
	N.bodyBox:SetPoint("TOPLEFT", N.readerBox, "TOPLEFT", 6, -(110 + READER_ATTACH_CELL * READER_ATTACH_ROWS + 6))
	N.bodyBox:SetPoint("BOTTOMRIGHT", N.readerBox, "BOTTOMRIGHT", -6, 36)
	N.bodyTxt = Theme.CreateText(bodyChild, "text", 10)
	N.bodyTxt:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 2, -2)
	N.bodyTxt:SetPoint("TOPRIGHT", bodyChild, "TOPRIGHT", -2, -2)
	N.bodyTxt:SetJustifyH("LEFT")
	N.bodyTxt:SetWordWrap(true)

	-- Reader actions: Take all (gold, then every attachment) / Delete. Plain clicks run the client calls.
	-- guard = false: takes the mail's gold and items from the mailbox (TakeInboxMoney, TakeInboxItem), a protected action on a
	-- hardware click; it is not run inside Agio.Guard (see docs/spec/05, "Uncaught errors").
	N.takeAllBtn = Theme.Button.Create(N.readerBox, { guard = false, text = T("mail_take_all"), width = 80, height = 22, onClick = Guard("reader.take_all", function()
		ReaderAct("take_all")
	end) })
	N.deleteBtn = Theme.Button.Create(N.readerBox, { text = T("mail_delete"), width = 80, height = 22, onClick = Guard("reader.delete", function()
		ReaderAct("delete")
	end) })
	N.takeAllBtn:SetPoint("BOTTOMLEFT", N.readerBox, "BOTTOMLEFT", 6, 6)
	N.deleteBtn:SetPoint("LEFT", N.takeAllBtn, "RIGHT", 4, 0)
	-- Two equal widths: half of the row each, widened to the wider measured label when the text scale needs it.
	function N.LayoutReaderActions()
		Theme.FitButton(N.takeAllBtn, 56)
		Theme.FitButton(N.deleteBtn, 56)
		local w = N.readerBox:GetWidth() or 300
		local each = math.max(N.takeAllBtn:GetWidth(), N.deleteBtn:GetWidth(), math.floor((w - 12 - 4) / 2))
		N.takeAllBtn:SetWidth(each)
		N.deleteBtn:SetWidth(each)
	end
	N.readerBox:SetScript("OnSizeChanged", Guard("layout.reader", N.LayoutReaderActions))
	N.LayoutReaderActions()

	-- =========================================================================
	-- Right Column: Envío masivo (Recipient + Money + Search/Plan + Preview)
	-- =========================================================================

	return N
end

return Panel
