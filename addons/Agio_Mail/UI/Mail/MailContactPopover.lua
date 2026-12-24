-- MailContactPopover: the embedded contacts picker of the Envío aside (the prototype's contactsAsideHtml): the
-- CONTACTOS heading with the show-hidden eye, the visible/hidden count and the groups (FAVORITOS / MIS ALTS / RECIENTES /
-- AMIGOS / GREMIO EN LÍNEA). A click chooses the recipient and closes the picker; a right click hides or shows the
-- contact; the star toggles favourite. It lives below the recipient row inside the Envío aside; there is no separate
-- Contactos section.
-- It builds the widgets and lays them out; what they show and what the buttons do stays in MailPanel, which
-- shares its helpers and state with this panel through the table `S` and receives the widgets as `N`.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class TWMailContactPopover
local Panel = {}
Agio.UI.MailContactPopover = Panel

---@param S table the shared helpers and state of the mail window
---@return table N the panel widgets and layout functions
function Panel.Create(S)
	local N = {}
	local CharacterInfo, ChooseRecipient, ClassColor, Contacts, Guard, MR, SCROLLBAR_W, SelectionColor, SetFavoriteStar, T, Theme, host = S.CharacterInfo, S.ChooseRecipient, S.ClassColor, S.Contacts, S.Guard, S.MR, S.SCROLLBAR_W, S.SelectionColor, S.SetFavoriteStar, S.T, S.Theme, S.host
	local ROW_H = 28
	local LIST_MAX_H = 240
	local LIST_TOP = 69 -- the 28 px heading, the count line and the 12 px gaps of the aside

	-- The panel fills its host frame (the contacts host of the send aside).
	N.panel = CreateFrame("Frame", nil, host)
	N.panel:SetAllPoints(host)
	N.panel:EnableMouse(true)

	N.showHidden = false
	N.totalContacts = 0
	N.hiddenContacts = 0
	N.listH = ROW_H

	-- Heading row: CONTACTOS on the left, the show-hidden eye on the right.
	N.title = Theme.CreateText(N.panel, "colhead")
	N.title:SetPoint("LEFT", N.panel, "TOPLEFT", 0, -15)
	N.title:SetText(T("mail_contacts_title"))

	local showAllBtn
	local function SyncShowAllBtn()
		showAllBtn._tooltip = N.showHidden and T("mail_popover_hide_hidden") or T("mail_popover_show_hidden")
		showAllBtn._restAlpha = N.showHidden and 0.9 or 0.45
		showAllBtn._icon:SetAlpha(showAllBtn._restAlpha)
	end
	showAllBtn = Agio.Kit.CreateIgnoreButton(N.panel, 22, "", function()
		N.showHidden = not N.showHidden
		if N.BuildPicker then
			N.BuildPicker()
		end
		if N.RenderPopover then
			N.RenderPopover()
		end
	end, { icon = Agio.Kit.Icons.person_blocked, iconSize = 16 })
	showAllBtn:SetPoint("CENTER", N.panel, "TOPRIGHT", -14, -15)
	N.showHiddenBtn = showAllBtn
	SyncShowAllBtn()

	N.countTxt = Theme.CreateText(N.panel, "small", "muted")
	N.countTxt:SetPoint("LEFT", N.panel, "TOPLEFT", 0, -48)
	N.countTxt:SetPoint("RIGHT", N.panel, "TOPRIGHT", 0, -48)
	N.countTxt:SetJustifyH("LEFT")

	-- The list: a clipped viewport with a slim scroll bar, at most 240 px tall (prototype max-height: 240px).
	N.listBox = CreateFrame("Frame", nil, N.panel)
	N.listBox:SetPoint("TOPLEFT", N.panel, "TOPLEFT", 0, -LIST_TOP)
	N.listBox:SetPoint("TOPRIGHT", N.panel, "TOPRIGHT", 0, -LIST_TOP)
	N.listBox:SetHeight(ROW_H)
	N.listBox:SetClipsChildren(true)
	N.listBox:EnableMouse(true)
	N.listBox:EnableMouseWheel(true)

	local viewport = CreateFrame("Frame", nil, N.listBox)
	viewport:SetPoint("TOPLEFT", 0, 0)
	viewport:SetPoint("TOPRIGHT", -(SCROLLBAR_W + 2), 0)
	viewport:SetPoint("BOTTOMRIGHT", -(SCROLLBAR_W + 2), 0)
	viewport:SetClipsChildren(true)
	N.viewport = viewport

	N.emptyText = Theme.CreateText(viewport, "cell")
	N.emptyText:SetPoint("TOPLEFT", viewport, "TOPLEFT", 6, 0)
	N.emptyText:SetText(Agio.UI.MailInboxPanel.Colored("muted", T("mail_contacts_empty")))

	local popRows = {}
	N.picker = nil
	N.popScroll = 0
	N.rowList = {}

	local popScrollBar = Agio.UI.CreateSlimScrollBar(N.listBox, {
		width = SCROLLBAR_W,
		onScroll = function(offset)
			N.popScroll = math.floor(offset + 0.5)
			if N.RenderPopover then
				N.RenderPopover()
			end
		end,
	}) ---@cast popScrollBar AgioSlimScrollBar|nil
	if popScrollBar then
		popScrollBar:SetPoint("TOPRIGHT", N.listBox, "TOPRIGHT", 0, 0)
		popScrollBar:SetPoint("BOTTOMRIGHT", N.listBox, "BOTTOMRIGHT", 0, 0)
	end
	N.scrollBar = popScrollBar

	---@class MailContactAsideRow: Button
	---@field _bg Texture
	---@field _label FontString
	---@field _marker FontString
	---@field _info FontString
	---@field _star Button
	---@field _starTex Texture
	---@field _title FontString
	---@field _isHeader boolean|nil

	local function CreatePopRow(id)
		local b = CreateFrame("Button", nil, viewport) ---@cast b MailContactAsideRow
		b:SetHeight(ROW_H)
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()

		b._label = Theme.CreateText(b, "cell")
		b._label:SetPoint("LEFT", 6, 0)
		b._label:SetJustifyH("LEFT")
		b._label:SetWordWrap(false)

		b._marker = Theme.CreateText(b, "small")
		b._marker:SetPoint("LEFT", b._label, "RIGHT", 6, 0)
		b._marker:SetJustifyH("LEFT")
		b._marker:SetWordWrap(false)

		b._info = Theme.CreateText(b, "small")
		b._info:SetPoint("RIGHT", b, "RIGHT", -30, 0)
		b._info:SetJustifyH("RIGHT")
		b._info:SetWordWrap(false)

		b._star = CreateFrame("Button", nil, b)
		b._star:SetSize(22, 22)
		b._star:SetPoint("RIGHT", b, "RIGHT", -4, 0)
		b._starTex = b._star:CreateTexture(nil, "OVERLAY")
		b._starTex:SetSize(14, 14)
		b._starTex:SetPoint("CENTER")

		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")

		b._title = Theme.CreateText(b, "colhead", 10)
		b._title:SetPoint("LEFT", 6, 0)
		b._title:Hide()

		b:SetScript("OnEnter", function(self)
			if self._isHeader then
				return
			end
			Agio.Theme.Color(self._bg, "fill", SelectionColor(0.16))
			if _G.GameTooltip then
				_G.GameTooltip:SetOwner(self, "ANCHOR_LEFT")
				_G.GameTooltip:SetText(T("mail_popover_row_hint"))
				_G.GameTooltip:Show()
			end
		end)
		b:SetScript("OnLeave", function(self)
			if _G.GameTooltip then
				_G.GameTooltip:Hide()
			end
			if self._isHeader then
				return
			end
			Agio.Theme.Color(self._bg, "fill", 0, 0, 0, 0)
		end)

		popRows[id] = b
		return b
	end

	N.RenderPopover = function()
		if not N.picker then
			return
		end
		local rows = N.picker:Rows()
		N.rowList = rows
		local totalH = math.max(ROW_H, #rows * ROW_H)
		N.listH = math.min(LIST_MAX_H, totalH)
		N.listBox:SetHeight(N.listH)
		local visible = math.max(1, math.floor(N.listH / ROW_H))
		local maxScroll = math.max(0, #rows - visible)
		N.popScroll = math.max(0, math.min(N.popScroll, maxScroll))

		if popScrollBar then
			popScrollBar:SetRange(#rows, visible)
			popScrollBar:SetOffset(N.popScroll, true)
		end

		N.emptyText:SetShown(#rows == 0)
		for i = 1, math.max(visible, #popRows) do
			local b = popRows[i]
			local rowIdx = N.popScroll + i
			local data = rows[rowIdx]
			if i <= visible and data then
				b = b or CreatePopRow(i)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -((i - 1) * ROW_H))
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -((i - 1) * ROW_H))
				if data.kind == "header" then
					b._isHeader = true
					Agio.Theme.Color(b._bg, "fill", 0, 0, 0, 0)
					b._title:SetText(data.title)
					b._title:Show()
					b._label:Hide()
					b._marker:Hide()
					b._status = nil
					b._info:Hide()
					b._star:Hide()
					b:EnableMouse(false)
					b:SetScript("OnClick", nil)
					b:Show()
				else
					local item = data.item
					b._isHeader = false
					Agio.Theme.Color(b._bg, "fill", 0, 0, 0, 0)
					b._title:Hide()
					b._label:Show()
					b._label:SetText(item.name)
					local cr, cg, cb = ClassColor(item.class)
					if item.hidden then
						local mr, mg, mb = Agio.Theme.Get("muted")
						b._label:SetTextColor(mr, mg, mb, 1)
					else
						b._label:SetTextColor(cr, cg, cb, 1)
					end
					local function StatusText()
						if item.hidden then
							return T("mail_status_hidden")
						elseif item.online == true then
							return T("mail_status_online")
						end
						return ""
					end
					local status = StatusText()
					b._marker:SetText(status)
					b._marker:SetShown(status ~= "")
					if status ~= "" then
						local token = (not item.hidden and item.online == true) and "good" or "muted"
						local srr, srg, srb, sra = Agio.Theme.Get(token)
						b._marker:SetTextColor(srr, srg, srb, sra or 1)
					end
					local ir, ig, ib, ia = Agio.Theme.Get("muted")
					b._info:SetTextColor(ir, ig, ib, ia or 1)
					b._info:SetText(CharacterInfo(item))
					b._info:Show()
					SetFavoriteStar(b._starTex, item.favorite == true)
					b._star:Show()
					b._star:SetScript("OnClick", Guard("contacts.star", function()
						Contacts.ToggleFavorite(item.name)
						N.BuildPicker()
						N.RenderPopover()
					end))
					b:EnableMouse(true)
					b:SetScript("OnClick", Guard("contacts.row", function(_, button)
						if button == "RightButton" then
							Contacts.ToggleHidden(item.name)
							N.BuildPicker()
							N.RenderPopover()
							return
						end
						ChooseRecipient(item, data.key)
						if S.OnChosen then
							S.OnChosen()
						elseif S.ShowSend then
							S.ShowSend()
						end
					end))
					b:Show()
				end
			elseif b then
				b:Hide()
			end
		end
		if S.OnHeightChanged then
			S.OnHeightChanged(LIST_TOP + N.listH)
		end
	end

	N.BuildPicker = function()
		if not (Contacts and MR) then
			return
		end
		local snap = Contacts.Snapshot()
		local sections = {
			-- The alts that can receive mail from this realm (Kaelen, of another realm, is not a contact: prototype).
			{ key = "alts", title = T("mail_section_alts"), items = snap.alts },
			{ key = "recent", title = T("mail_section_recent"), items = Contacts.RecentItems() },
			{ key = "friends", title = T("mail_section_friends"), items = snap.friends },
			{ key = "guild", title = T("mail_section_guild"), items = snap.guild },
		}
		-- Count every distinct contact and the hidden ones for the heading count line.
		local seen, total, hidden = {}, 0, 0
		local hidSet = Contacts.HiddenSet() or {}
		for s = 1, #sections do
			for i = 1, #(sections[s].items or {}) do
				local name = sections[s].items[i].name
				local k = name and MR.Fold(name) or ""
				if k ~= "" and not seen[k] then
					seen[k] = true
					total = total + 1
					if hidSet[k] then
						hidden = hidden + 1
					end
				end
			end
		end
		N.totalContacts = total
		N.hiddenContacts = hidden
		N.countTxt:SetText(Agio.UI.MailInboxPanel.Colored("muted", T("mail_contacts_subtitle", math.max(0, total - hidden), hidden)))
		N.picker = MR.NewPicker(MR.Arrange(sections, {
			favorites = Contacts.FavoriteSet(),
			hidden = hidSet,
			showHidden = N.showHidden,
			favoritesTitle = T("mail_section_favorites"),
		}))
		SyncShowAllBtn()
	end

	--- Number of contacts and hidden contacts of the count line.
	---@return integer total, integer hidden
	function N.Counts()
		if N.totalContacts == 0 then
			N.BuildPicker()
		end
		return N.totalContacts, N.hiddenContacts
	end

	--- Height of the whole contacts block (heading, count and list).
	---@return number
	function N.Height()
		return LIST_TOP + N.listH
	end

	N.listBox:SetScript("OnMouseWheel", function(_, delta)
		N.popScroll = N.popScroll - (delta or 0) * 3
		N.RenderPopover()
	end)

	return N
end

return Panel
