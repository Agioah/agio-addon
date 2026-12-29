-- MailAsidePanel: the side panel of the mail window (the shell aside), shown with the Buzón and Envío sections.
-- Buzón: "CORREO POR VENCER" lists the account's alts with mail expiring in the next 7 days (the last inbox Agio saw
-- for each alt; MailAltBoxes), with the soonest letter's tag, subject, value and the alt's letter count.
-- Envío: the recipient label, the recipient box and Contactos (built by MailSendPanel inside sendHost), the embedded
-- contacts picker (MailContactPopover inside contactsHost) and the gold available.
-- It builds the widgets and lays them out; what they show stays in MailPanel, which passes the data to Render and
-- RenderWallet and receives the clicks through the callbacks of `S`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailAsidePanel
local Panel = {}
Agio.UI.MailAsidePanel = Panel

-- The Buzón aside, in the prototype's lines: the label, 12 px, the note in 12 px text of 16.8 px lines, 12 px, the cards.
local BLOCK_GAP = 12
local NOTE_LINE = 16.8
local CARD_GAP = 6 -- gap between two expiring-mail cards (prototype gap: 6px)
local CARD_H = 72 -- one expiring-mail card: alt + badge, subject + value, letter count
local CARD_PAD = 8
local CARD_ALT_Y, CARD_SUBJECT_Y, CARD_LETTERS_Y = -16, -38, -58 -- the middle of each line of a card
-- The height of the label's line: 11 px capitals.
local function LabelLine()
	return 15.4
end
local EMPTY_ICON, EMPTY_GAP, EMPTY_PAD = 28, 8, 20 -- the empty state: the prototype's .empty (28 px icon, 8 px gap, 20 px padding)
local CONTACTS_TOP = 93 -- where the contacts picker starts: under the recipient row and the rule that follows it
local WALLET_SEP_Y = 80 -- the rule above the gold available, under the recipient row (prototype: 33 px under the label)

---@param S table { Guard, T, Theme, Money, asideBody, ExpireDays, ClassOf(name), ClassColor(class), OpenMail(index), SetRecipientShown(shown), SetContactsShown(shown, height), EditRules() }
---@return table N the aside widgets and their render functions
function Panel.Create(S)
	local N = {}
	local Guard, T, Theme, Money = S.Guard, S.T, S.Theme, S.Money
	local asideBody = S.asideBody

	-- Buzón host: the expiring-mail cards; scrolls inside the aside column so many alts never spill below the window.
	local scrollWrap, _, scrollChild = Agio.UI.CreateSlimScrollFrame(asideBody, { barWidth = 4, wheelStep = 32 })
	assert(scrollWrap, "the aside needs its scroll frame"):SetAllPoints(asideBody)
	N.scroll = scrollWrap
	N.openHost = scrollChild
	N.openHost:Hide()

	N.title = Theme.CreateText(N.openHost, "label", "muted")
	N.title:SetJustifyH("LEFT")

	N.note = Theme.CreateText(N.openHost, "small", "muted")
	N.note:SetJustifyH("LEFT")
	N.note:SetJustifyV("TOP")
	N.note:SetWordWrap(true)

	-- The empty state of the Buzón aside: an icon over the caption, centred in the free area of the aside.
	N.emptyHost = CreateFrame("Frame", nil, asideBody)
	N.emptyHost:SetAllPoints(asideBody)
	N.emptyHost:Hide()
	N.emptyBody = CreateFrame("Frame", nil, N.emptyHost)
	N.emptyBody:SetPoint("CENTER", N.emptyHost, "CENTER", 0, 0)
	N.emptyIcon = N.emptyBody:CreateTexture(nil, "ARTWORK")
	N.emptyIcon:SetSize(EMPTY_ICON, EMPTY_ICON)
	N.emptyIcon:SetPoint("TOP", N.emptyBody, "TOP", 0, 0)
	Agio.Theme.Icons.Bind(N.emptyIcon, "mail", "muted")
	N.empty = Theme.CreateText(N.emptyBody, "body", "muted")
	N.empty:SetPoint("TOP", N.emptyIcon, "BOTTOM", 0, -EMPTY_GAP)
	N.empty:SetJustifyH("CENTER")
	N.empty:SetWordWrap(true)

	N.cards = {}
	N.boxes = {}
	N.openHost:SetScript("OnSizeChanged", Guard("aside.size", function()
		if N.boxes then
			Theme.Window.Resized(N.openHost, "mail.aside", N.Layout)
		end
	end))

	---@class TWMailExpireCard: Frame
	---@field _bg Texture
	---@field alt FontString
	---@field badge Frame
	---@field badgeLbl FontString
	---@field subject FontString
	---@field value FontString
	---@field letters FontString
	local function CreateCard(i)
		local card = CreateFrame("Frame", nil, N.openHost) ---@cast card TWMailExpireCard
		card:SetHeight(CARD_H)
		card:SetClipsChildren(true)
		card._bg = card:CreateTexture(nil, "BACKGROUND")
		card._bg:SetAllPoints()
		local hoverTok = Theme.Token("hover")
		Theme.Color(card._bg, "fill", hoverTok.r, hoverTok.g, hoverTok.b, hoverTok.a)
		card.alt = Theme.CreateText(card, "strong", "text")
		card.alt:SetPoint("LEFT", card, "TOPLEFT", CARD_PAD, CARD_ALT_Y - 1)
		card.alt:SetPoint("RIGHT", card, "TOPRIGHT", -58, CARD_ALT_Y - 1)
		card.alt:SetJustifyH("LEFT")
		card.alt:SetWordWrap(false)
		card.badge = CreateFrame("Frame", nil, card)
		card.badge:SetSize(30, 18)
		card.badge:SetPoint("RIGHT", card, "TOPRIGHT", -CARD_PAD, CARD_ALT_Y)
		card.badgeLbl = Theme.CreateText(card.badge, "badge")
		card.badgeLbl:SetPoint("CENTER", card.badge, "CENTER", 0, 0)
		card.badgeLbl:SetJustifyH("CENTER")
		card.subject = Theme.CreateText(card, "small", "text")
		card.subject:SetPoint("LEFT", card, "TOPLEFT", CARD_PAD, CARD_SUBJECT_Y)
		card.subject:SetPoint("RIGHT", card, "TOPRIGHT", -104, CARD_SUBJECT_Y)
		card.subject:SetJustifyH("LEFT")
		card.subject:SetWordWrap(false)
		card.value = Theme.CreateText(card, "small", "text")
		card.value:SetPoint("RIGHT", card, "TOPRIGHT", -CARD_PAD, CARD_SUBJECT_Y)
		card.value:SetJustifyH("RIGHT")
		card.value:SetWordWrap(false)
		card.letters = Theme.CreateText(card, "fine", "muted")
		card.letters:SetPoint("LEFT", card, "TOPLEFT", CARD_PAD, CARD_LETTERS_Y)
		card.letters:SetPoint("RIGHT", card, "TOPRIGHT", -CARD_PAD, CARD_LETTERS_Y)
		card.letters:SetJustifyH("LEFT")
		card:Hide()
		return card
	end

	local function Colored(token, text)
		return Agio.UI.MailInboxPanel.Colored(token, text)
	end

	local function SubjectText(nextMail)
		local tag = ""
		if nextMail.tag == "AH" then
			tag = Colored("acc", T("mail_tag_ah")) .. " "
		elseif nextMail.tag == "Sub" then
			tag = Colored("info", T("mail_tag_sub")) .. " "
		end
		local subject = (type(nextMail.subject) == "string" and nextMail.subject ~= "") and nextMail.subject or T("mail_no_subject")
		return tag .. subject
	end

	local function ValueText(nextMail)
		local cod = tonumber(nextMail.cod) or 0
		local gold = tonumber(nextMail.gold) or 0
		local items = tonumber(nextMail.hasItem) or 0
		if cod > 0 then
			return Colored("bad", T("mail_cod")) .. " " .. Money.FormatCompact(cod)
		elseif gold > 0 then
			return Money.FormatCompact(gold)
		elseif items > 0 then
			return Colored("muted", T("mail_attach_count", items))
		end
		return Colored("muted", T("mail_text_only"))
	end

	local function LeftText(remainingSec)
		local left = S.LeftParts and S.LeftParts(remainingSec) or { unit = "hours", n = 1 }
		if left.unit == "hours" then
			return T("mail_expiring_hours", left.n)
		end
		if left.n <= 1 then
			return T("mail_expiring_day_one")
		end
		return T("mail_expiring_day_many", left.n)
	end

	--- Draws the Buzón aside: one card per alt with expiring mail, soonest first.
	---@param boxes table[] MailAltBoxes.GetExpiring result
	function N.RenderExpiring(boxes)
		N.boxes = type(boxes) == "table" and boxes or {}
		local count = #N.boxes
		local days = tonumber(S.ExpireDays) or 7
		Agio.Theme.Text.SetComposed(N.title, function()
			local n = #N.boxes
			return Theme.Text.Caps(T("mail_expiring_title")) .. ((n > 0) and (" (" .. tostring(n) .. ")") or "")
		end)
		Agio.Theme.Text.SetComposed(N.note, function()
			return Colored("muted", T("mail_expiring_note", days))
		end)
		Agio.Theme.Text.SetComposed(N.empty, function()
			return Colored("muted", T("mail_expiring_empty", days))
		end)
		if count == 0 then
			local w = math.max(40, (asideBody:GetWidth() or 0) - 2 * EMPTY_PAD)
			N.empty:SetWidth(w)
			N.emptyBody:SetSize(w, EMPTY_ICON + EMPTY_GAP + math.ceil(N.empty:GetStringHeight() or 0))
		end
		for i = 1, math.max(count, #N.cards) do
			local card = N.cards[i]
			local box = N.boxes[i]
			if box then
				if not card then
					card = CreateCard(i)
					N.cards[i] = card
				end
				card.alt:SetText(tostring(box.alt or ""))
				local classFile = S.ClassOf and S.ClassOf(box.alt) or box.class
				local cr, cg, cb = 1, 1, 1
				if S.ClassColor and classFile then
					cr, cg, cb = S.ClassColor(classFile)
				end
				card.alt:SetTextColor(cr, cg, cb, 1)
				local tone = (tonumber(box.days) or 99) <= 1 and "bad" or "warn"
				Theme.Paint(card.badge, "badge." .. tone)
				local label = LeftText(box.remainingSec)
				card.badgeLbl:SetText(label)
				local tr, tg, tb, ta = Theme.Get(tone)
				card.badgeLbl:SetTextColor(tr, tg, tb, ta or 1)
				local textW = tonumber(card.badgeLbl.GetStringWidth and card.badgeLbl:GetStringWidth() or 0) or 0
				card.badge:SetWidth(math.max(24, textW + 14))
				card.subject:SetText(SubjectText(box.next or {}))
				card.value:SetText(ValueText(box.next or {}))
				local letters = math.max(0, math.floor(tonumber(box.letters) or 0))
				card.letters:SetText(T(letters == 1 and "mail_expiring_letters_one" or "mail_expiring_letters_many", letters))
				card:Show()
			elseif card then
				card:Hide()
			end
		end
		N.SyncEmpty()
		N.Layout()
	end

	--- The empty state shows only in the Buzón aside, and only when no alt has mail expiring.
	function N.SyncEmpty()
		local empty = #N.boxes == 0
		N.empty:SetShown(empty)
		N.emptyHost:SetShown(N.sectionId == "open" and empty)
	end

	-- The height the client gives one line of a text's font.
	local function LineHeight(fs)
		local _, size = fs:GetFont()
		local h = tonumber(fs.GetLineHeight and fs:GetLineHeight()) or 0
		return h > 0 and h or (tonumber(size) or 12)
	end

	--- Places the Buzón aside: title, note, cards and the scroll range.
	function N.Layout()
		local width = N.openHost:GetWidth() or 0
		if not (N.scroll and N.scroll.UpdateScroll) then
			return
		end
		local labelH = LabelLine()
		N.title:ClearAllPoints()
		N.title:SetPoint("LEFT", N.openHost, "TOPLEFT", 0, -labelH / 2)
		N.title:SetPoint("RIGHT", N.openHost, "TOPRIGHT", 0, -labelH / 2)
		-- The client sets a text line on its font's height: the rest of the prototype's line goes between the lines.
		N.note:SetWidth(math.max(1, width))
		Agio.Theme.Text.SetNoteLines(N.note, NOTE_LINE)
		local lineH = LineHeight(N.note)
		local lines = math.max(1, math.floor(((tonumber(N.note:GetStringHeight()) or lineH) + NOTE_LINE - lineH) / NOTE_LINE + 0.5))
		local noteTop = labelH + BLOCK_GAP
		N.note:ClearAllPoints()
		N.note:SetPoint("TOPLEFT", N.openHost, "TOPLEFT", 0, -(noteTop + (NOTE_LINE - lineH) / 2))
		N.note:SetWidth(math.max(1, width))
		local top = noteTop + lines * NOTE_LINE + BLOCK_GAP
		local shown = 0
		for i = 1, #N.cards do
			local card = N.cards[i]
			if card:IsShown() then
				local y = -(top + (i - 1) * (CARD_H + CARD_GAP))
				card:ClearAllPoints()
				card:SetPoint("TOPLEFT", N.openHost, "TOPLEFT", 0, y)
				card:SetPoint("TOPRIGHT", N.openHost, "TOPRIGHT", 0, y)
				shown = shown + 1
			end
		end
		N.scroll:UpdateScroll(top + math.max(0, shown * (CARD_H + CARD_GAP) - CARD_GAP) + 2)
	end
	Theme.OnChange(Guard("aside.theme", function()
		N.RenderExpiring(N.boxes)
		N.recipientLbl:SetText(Theme.Text.Caps(T("mail_aside_recipient")))
	end))

	-- Envío host: the recipient label, then the recipient row (MailSendPanel), the contacts picker host (MailContactPopover)
	-- and the gold available. The divider before the wallet moves below the contacts picker while it is open.
	N.sendHost = CreateFrame("Frame", nil, asideBody)
	N.sendHost:SetAllPoints(asideBody)
	N.sendHost:Hide()

	N.recipientLbl = Theme.CreateText(N.sendHost, "label", "muted")
	N.recipientLbl:SetPoint("TOPLEFT", 0, -2)
	N.recipientLbl:SetText(Theme.Text.Caps(T("mail_aside_recipient")))

	N.contactsHost = CreateFrame("Frame", nil, N.sendHost)
	N.contactsHost:SetPoint("TOPLEFT", 0, -CONTACTS_TOP)
	N.contactsHost:SetPoint("TOPRIGHT", 0, -CONTACTS_TOP)
	N.contactsHost:SetHeight(0)
	N.contactsHost:Hide()

	-- The rule between the recipient row and the contacts.
	N.contactsSep = N.contactsHost:CreateTexture(nil, "ARTWORK")
	N.contactsSep:SetHeight(1)
	N.contactsSep:SetPoint("TOPLEFT", N.contactsHost, "TOPLEFT", 0, CONTACTS_TOP - WALLET_SEP_Y)
	N.contactsSep:SetPoint("TOPRIGHT", N.contactsHost, "TOPRIGHT", 0, CONTACTS_TOP - WALLET_SEP_Y)
	Theme.Color(N.contactsSep, "rule", 1, 1, 1, 1)

	N.walletSep = CreateFrame("Frame", nil, N.sendHost)
	N.walletSep:SetHeight(1)
	N.walletSep:SetPoint("TOPLEFT", 0, -WALLET_SEP_Y)
	N.walletSep:SetPoint("TOPRIGHT", 0, -WALLET_SEP_Y)
	local walletSepTex = N.walletSep:CreateTexture(nil, "ARTWORK")
	walletSepTex:SetAllPoints()
	local ruleTok = Theme.Token("rule")
	Theme.Color(walletSepTex, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	N.walletLbl = Theme.CreateText(N.sendHost, "body", "muted")
	N.walletLbl:SetPoint("TOPLEFT", 0, -78)
	N.walletLbl:SetText(T("mail_aside_wallet"))

	N.walletVal = Theme.CreateText(N.sendHost, "text")
	N.walletVal:SetPoint("TOPRIGHT", 0, -78)
	N.walletVal:SetJustifyH("RIGHT")

	-- The "Repartir a mis alts" aside: the explanation instead of the recipient box, and the "Editar las reglas" button.
	N.altsLbl = Theme.CreateText(N.sendHost, "section", 9)
	N.altsLbl:SetPoint("TOPLEFT", 0, 0)
	N.altsLbl:SetText(T("mail_aside_send_alts_title"))
	N.altsLbl:Hide()

	N.altsBody = Theme.CreateText(N.sendHost, "dim", 10)
	N.altsBody:SetPoint("TOPLEFT", 0, -14)
	N.altsBody:SetPoint("TOPRIGHT", 0, -14)
	N.altsBody:SetJustifyH("LEFT")
	N.altsBody:SetJustifyV("TOP")
	N.altsBody:SetWordWrap(true)
	N.altsBody:SetHeight(78)
	N.altsBody:Hide()

	N.editRulesBtn = Theme.Button.Create(N.sendHost, { text = T("mail_aside_edit_rules"), width = 118, height = 22 })
	N.editRulesBtn:SetPoint("TOPLEFT", 0, -92)
	N.editRulesBtn:SetScript("OnClick", Guard("aside.editRules", function()
		if type(S.EditRules) == "function" then
			S.EditRules()
		end
	end))
	N.editRulesBtn:Hide()

	local function PlaceWallet(y)
		N.walletLbl:ClearAllPoints()
		N.walletLbl:SetPoint("TOPLEFT", N.sendHost, "TOPLEFT", 0, y)
		N.walletVal:ClearAllPoints()
		N.walletVal:SetPoint("TOPRIGHT", N.sendHost, "TOPRIGHT", 0, y)
	end

	local function LayoutSendWallet()
		local alts = N.sendMode == "alts"
		local contactsShown = N.contactsShown == true and not alts and (tonumber(N.contactsHeight) or 0) > 0
		N.contactsHost:SetShown(contactsShown)
		local sepY = WALLET_SEP_Y
		if contactsShown then
			N.contactsHost:ClearAllPoints()
			N.contactsHost:SetPoint("TOPLEFT", N.sendHost, "TOPLEFT", 0, -CONTACTS_TOP)
			N.contactsHost:SetPoint("TOPRIGHT", N.sendHost, "TOPRIGHT", 0, -CONTACTS_TOP)
			N.contactsHost:SetHeight(N.contactsHeight)
			sepY = CONTACTS_TOP + N.contactsHeight + 15
		end
		if alts then
			sepY = 116
		end
		N.walletSep:ClearAllPoints()
		N.walletSep:SetPoint("TOPLEFT", N.sendHost, "TOPLEFT", 0, -sepY)
		N.walletSep:SetPoint("TOPRIGHT", N.sendHost, "TOPRIGHT", 0, -sepY)
		PlaceWallet(-(sepY + 18))
	end

	--- Switches the send aside between the recipient box and the "Repartir a mis alts" explanation.
	---@param mode string "sel" | "all" | "alts"
	---@param marketAlt string|nil
	function N.SetSendMode(mode, marketAlt)
		local alts = mode == "alts"
		N.sendMode = alts and "alts" or (mode or "sel")
		if N.recipientLbl then
			N.recipientLbl:SetShown(not alts)
		end
		if S.SetRecipientShown then
			S.SetRecipientShown(not alts)
		end
		N.altsLbl:SetShown(alts)
		N.altsBody:SetShown(alts)
		N.editRulesBtn:SetShown(alts)
		if alts then
			if type(marketAlt) == "string" and marketAlt ~= "" then
				N.altsBody:SetText(T("mail_aside_send_alts_market", marketAlt))
			else
				N.altsBody:SetText(T("mail_aside_send_alts_body"))
			end
		end
		LayoutSendWallet()
	end

	--- Shows or hides the contacts picker inside Envío and repositions the wallet below it.
	---@param shown boolean
	---@param height number|nil total height of the contacts block
	function N.SetContactsShown(shown, height)
		N.contactsShown = shown == true
		N.contactsHeight = tonumber(height) or 0
		LayoutSendWallet()
	end

	---@param copper number the gold the character holds
	function N.RenderWallet(copper)
		N.walletVal:SetText(Money.FormatCompact(copper or 0))
	end

	--- Shows the host of the section (Buzón or Envío); the other sections have no aside.
	---@param id string
	function N.Show(id)
		N.sectionId = id
		N.SyncEmpty()
		N.openHost:SetShown(id == "open")
		N.sendHost:SetShown(id == "send")
		if id ~= "send" and N.contactsShown then
			-- Leaving Envío closes the embedded contacts picker (session state of the send aside).
			N.contactsShown = false
			N.contactsHost:Hide()
		end
	end

	return N
end

return Panel
