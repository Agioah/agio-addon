-- MailHistoryReader: the read-only reader of one Buzón history entry, shown in the Historial view when a row is
-- clicked. It shows the sender, subject, when it was emptied, what it brought and its saved body text; nothing here
-- takes or deletes mail.
-- It builds the widgets and lays them out; what they show stays in MailPanel, which shares its helpers and state
-- with this panel through the table `S` and receives the widgets as `N`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailHistoryReader
local Panel = {}
Agio.UI.MailHistoryReader = Panel

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and layout
function Panel.Create(S)
	local N = {}
	local Guard, NMailInboxPanel, T, Theme = S.Guard, S.NMailInboxPanel, S.T, S.Theme

	N.readerBox = CreateFrame("Frame", nil, NMailInboxPanel.left)
	N.readerBox:SetAllPoints(NMailInboxPanel.histBox)
	N.readerBox:SetClipsChildren(true)
	N.readerBox:EnableMouse(true)
	Theme.Paint(N.readerBox, "panel")
	N.readerBox:SetFrameLevel(NMailInboxPanel.histBox:GetFrameLevel() + 10)
	N.readerBox:Hide()

	N.backBtn = Theme.Button.Create(N.readerBox, {
		text = T("mail_back"),
		width = 64,
		height = 20,
		onClick = Guard("history.back", function()
			if S.CloseHistory then
				S.CloseHistory()
			end
		end),
	})
	N.backBtn:SetPoint("TOPLEFT", 8, -8)

	N.fromTxt = Theme.CreateText(N.readerBox, "dim", 9)
	N.fromTxt:SetPoint("TOPLEFT", 8, -34)
	N.fromTxt:SetPoint("TOPRIGHT", -8, -34)
	N.fromTxt:SetJustifyH("LEFT")

	N.subjectTxt = Theme.CreateText(N.readerBox, "title", 11)
	N.subjectTxt:SetPoint("TOPLEFT", 8, -48)
	N.subjectTxt:SetPoint("TOPRIGHT", -8, -48)
	N.subjectTxt:SetJustifyH("LEFT")
	N.subjectTxt:SetWordWrap(true)

	N.metaTxt = Theme.CreateText(N.readerBox, "dim", 9)
	N.metaTxt:SetPoint("TOPLEFT", 8, -78)
	N.metaTxt:SetPoint("TOPRIGHT", -8, -78)
	N.metaTxt:SetJustifyH("LEFT")

	local gotCard = CreateFrame("Frame", nil, N.readerBox)
	gotCard:SetPoint("TOPLEFT", 8, -98)
	gotCard:SetPoint("TOPRIGHT", -8, -98)
	gotCard:SetHeight(58)
	Theme.Paint(gotCard, "inset")

	N.gotLbl = Theme.CreateText(gotCard, "section", 9)
	N.gotLbl:SetPoint("TOPLEFT", 10, -8)
	N.gotLbl:SetText(T("mail_history_col_got"))

	N.gotTxt = Theme.CreateText(gotCard, "cell")
	N.gotTxt:SetPoint("TOPLEFT", 10, -26)
	N.gotTxt:SetPoint("TOPRIGHT", -10, -26)
	N.gotTxt:SetJustifyH("LEFT")
	N.gotTxt:SetJustifyV("TOP")
	N.gotTxt:SetWordWrap(true)

	local bodyBox, _, bodyChild = Agio.UI.CreateSlimScrollFrame(N.readerBox, {})
	N.bodyBox = bodyBox
	N.bodyBox:SetPoint("TOPLEFT", N.readerBox, "TOPLEFT", 8, -166)
	N.bodyBox:SetPoint("BOTTOMRIGHT", N.readerBox, "BOTTOMRIGHT", -8, 8)
	N.bodyTxt = Theme.CreateText(bodyChild, "dim", 10)
	N.bodyTxt:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 2, -2)
	N.bodyTxt:SetPoint("TOPRIGHT", bodyChild, "TOPRIGHT", -2, -2)
	N.bodyTxt:SetJustifyH("LEFT")
	N.bodyTxt:SetWordWrap(true)

	--- Shows the reader with an entry (or hides it when nil).
	---@param entry table|nil
	function N.SetEntry(entry)
		if not entry then
			N.readerBox:Hide()
			return
		end
		N.readerBox:Show()
	end

	return N
end

return Panel
