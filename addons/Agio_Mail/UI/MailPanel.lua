local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The frames this file builds with custom fields: an inbox row, a send preview row, a recipient suggestion, and the Blizzard
-- mail frame the close hook is set on.
---@class MailInboxRow: Button
---@field _bg Texture
---@field _rule Texture
---@field _subj FontString
---@field _val FontString

---@class MailPreviewRow: Button
---@field _rule Texture
---@field _icoBox Frame
---@field _bg Texture
---@field _bar Texture
---@field _box Frame
---@field _check Texture
---@field _icon Texture
---@field _name FontString
---@field _qty FontString
---@field _why FontString
---@field _hideBtn MailHideButton|nil
---@field _restoreBtn MailHideButton|nil
---@field _itemID number|nil
---@field _itemName string|nil
---@field _isIgnored boolean|nil
---@field _bagLocked boolean|nil
---@field _isPlan boolean|nil
---@field _isGroup boolean|nil
---@field _rowEven boolean|nil
---@field _selected boolean|nil
---@field _hover boolean|nil

-- The hide control of a preview row: it reads its row to know which item it hides.
---@class MailHideButton: AgioIgnoreButton
---@field _parentRow MailPreviewRow|nil

---@class MailSuggestButton: Button
---@field _bg Texture
---@field _label FontString
---@field _isSelected boolean|nil
---@field _rowIdx integer|nil

---@class MailHistoryRow: Button
---@field _bg Texture
---@field _rule Texture
---@field _sender FontString
---@field _subject FontString
---@field _got FontString
---@field _emptied FontString
---@field _lid string|nil
---@field _hover boolean|nil
---@field _rowEven boolean|nil

---@class BlizzardMailFrame: Frame
---@field _twCloseHooked boolean|nil

local MailPanel = {}
Agio.UI.MailPanel = MailPanel

local mainFrame = nil
local refreshUI = nil
-- Keeps the gold field's cap in step with the money the character carries; set by BuildFrame.
local syncMoneyCap = nil
-- The window's actions (open the reader, toggle a row, send). Set by BuildFrame; MailPanel.Controller exposes it.
local controller = nil

local INBOX_ROW_H = 30 -- prototype table.t rows at the noche skin: 30 px (the inbox and the history)
-- The message row height of the active skin (the prototype's --rowh: 26 to 34 px).
local function InboxRowH()
	local h = Agio.Theme.Num("rowh")
	return h > 0 and h or INBOX_ROW_H
end
-- The rows of the bulk list and the plan: the variation's row height, never lower than the 24 px item icon with its line.
local PREVIEW_ROW_MIN = 29
local function PreviewRowH()
	return math.max(PREVIEW_ROW_MIN, Agio.Theme.Num("rowh"))
end
local TABLE_HEADER_H = 28 -- prototype table.t th: 28 px
local CELL_PAD = 10 -- prototype table.t td padding
-- The cells of a bulk row: the 16 px box at the padding, the 24 px icon 8 px after it, the name 8 px after the icon; the
-- quantity ends left of the eye's column (its 28 px button with the cell padding), whose centre is 24 px from the edge.
local PREVIEW_ICON, PREVIEW_ICON_X, PREVIEW_ICON_GAP = 24, 34, 8
local PREVIEW_EYE, PREVIEW_EYE_X, PREVIEW_QTY_RIGHT = 28, 24, 58

-- The text of a row in a theme token colour (MailInboxPanel.Colored): tints follow the variation and the accent.
local function Colored(token, text)
	return Agio.UI.MailInboxPanel.Colored(token, text)
end
local POPOVER_ROW_H = 30 -- prototype .t td of the Contactos table: a 30 px row
local ROW_CUT = 2 -- a last row cut by this much still counts as shown
local SCROLLBAR_W = 6 -- the prototype's ::-webkit-scrollbar
local READER_MAX_ATTACHMENTS = 16
local READER_ATTACH_COLS = 6
local READER_ATTACH_CELL = 36
local POSTAGE_FALLBACK_COPPER = 30

-- Notices for the failure reasons of MailFSM (toasts, through Agio.Kit.Notify). Busy and duplicate are information;
-- every other refusal is a warning.
local NOTICE_KIND = {
	mail_notice_busy = "info",
	mail_notice_queued_already = "info",
}
local SEND_NOTICE = {
	busy = "mail_notice_busy",
	no_dest = "mail_notice_no_dest",
	self_recipient = "mail_notice_self",
	no_filter = "mail_notice_nothing",
	insufficient_funds = "mail_notice_funds",
	no_items = "mail_notice_no_items",
	no_plan = "mail_notice_no_plan",
}
local READ_NOTICE = {
	busy = "mail_notice_busy",
	cod = "mail_notice_cod",
	no_item = "mail_notice_no_item",
	bags_full = "mail_notice_bags_full",
	not_empty = "mail_notice_not_empty",
	no_mail = "mail_notice_no_mail",
	stale = "mail_notice_stale",
	duplicate = "mail_notice_queued_already",
}
local MODE_KEY = { all = "mail_mode_all", gold = "mail_mode_gold" }

-- Visible text of this window: the "mail" namespace of the core string registry (Agio_Mail/Modules/MailText.lua).
local function T(key, ...)
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("mail", key, ...)
	end
	return tostring(key)
end

local function Notice(key)
	if key then
		Agio.Kit.Notify(T(key), NOTICE_KIND[key] or "warn")
	end
end

-- Runs a window action through Agio.SafeCall: an error is logged with its stack and never escapes the client.
local function Guard(evt, fn)
	return function(...)
		return Agio.SafeCall("mail", evt, fn, ...)
	end
end

local function Int(v)
	return math.floor(tonumber(v) or 0)
end

local function Fsm()
	return Agio.MODULES and Agio.MODULES.MailFSM or nil
end

-- Client time in seconds (GetTime), 0 when the client has no clock (offline tests).
local function Now()
	if type(_G.GetTime) == "function" then
		return tonumber(_G.GetTime()) or 0
	end
	return 0
end

-- Money the client holds and the postage of one mail, read through the FSM seam (the FSM checks the same numbers).
local function ClientMoney()
	local F = Fsm()
	return math.max(0, Int(F and F._api.GetMoney()))
end

local function PostageCopper()
	local F = Fsm()
	local p = Int(F and F._api.GetSendMailPrice())
	if p <= 0 then
		p = POSTAGE_FALLBACK_COPPER
	end
	return p
end

-- Icon of an item row: the bag texture when the scan has it, else the item's own icon.
local function ItemIcon(it)
	if it and it.icon and it.icon ~= 0 then
		return it.icon
	end
	local id = it and tonumber(it.itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("mail", "item.icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("mail", "item.icon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
	end
	return 134400
end

-- A label such as "Paladin 26": class (localized) and level of a known character, as far as the registry knows.
-- No faction: mail never crosses factions, so a contact never shows one. Empty when neither is known.
local function CharacterInfo(item)
	local parts = {}
	local class = item.class
	if type(class) == "string" and class ~= "" then
		local loc = (_G.LOCALIZED_CLASS_NAMES_MALE and _G.LOCALIZED_CLASS_NAMES_MALE[class]) or class
		parts[#parts + 1] = loc
	end
	if tonumber(item.level) and item.level > 0 then
		parts[#parts + 1] = tostring(item.level)
	end
	return table.concat(parts, " ")
end

-- Selected / hovered row colour, the same accent tint as the Auction House rows.
local function SelectionColor(strength)
	local acc = Agio.Theme.Token("acc")
	return acc[1], acc[2], acc[3], strength or 0.18
end

-- The favorite ribbon of a contact: filled in the accent for a favorite, a dim outline otherwise.
local function SetFavoriteStar(tex, isFav)
	Agio.Theme.Icons.BindFavorite(tex, isFav)
end

local function ClassColor(classFile)
	local colors = _G.RAID_CLASS_COLORS
	local c = classFile and type(colors) == "table" and colors[classFile] or nil
	if type(c) == "table" and c.r then
		return c.r, c.g, c.b
	end
	return 1, 1, 1
end

-- Enabled look of a button: a disabled button is dimmed and ignores clicks.
local function SetEnabledLook(btn, on)
	if not btn then
		return
	end
	btn:SetEnabled(on and true or false)
	btn:SetAlpha(on and 1 or 0.4)
end

-- Width of a button from its label, never narrower than minW (re-run when the text scale changes).
local function FitButton(btn, minW)
	if not (btn and btn._label) then
		return
	end
	local w = Int((btn._label:GetStringWidth() or 0) + 20)
	btn:SetWidth(math.max(minW or 0, w))
end

local userSwitchedToBlizz = false

-- Moves Blizzard's MailFrame off screen WITHOUT :Hide(), so the mailbox session stays open (the shared parking of the
-- core: Agio.NativePanels.Park).
local function HideBlizzardMail()
	if _G.MailFrame and Agio.NativePanels then
		Agio.NativePanels.Park(_G.MailFrame)
	end
end

-- Puts Blizzard's MailFrame back where the game last placed it.
local function RestoreBlizzardMail()
	if _G.MailFrame and Agio.NativePanels then
		Agio.NativePanels.Unpark(_G.MailFrame)
	end
end

-- Back to Agio: the icon on the game's own mailbox window (Agio.NativeReturn, docs/spec/04). A click shows Agio's window
-- through the same path as MAIL_SHOW (MailPanel.OnMailShow), which parks the mailbox again; the session stays open.
local function AttachReturnIcon()
	if not Agio.NativeReturn then
		return
	end
	Agio.SafeCall("mail", "blizzard.return", function()
		Agio.NativeReturn.Attach({
			key = "mail",
			window = _G.MailFrame,
			tooltip = function() return T("mail_return_tip") end,
			isOn = function() return Agio.Modules.Enabled("Agio_Mail") end,
			isParked = function() return Agio.NativePanels.IsParked(_G.MailFrame) end,
			onClick = function()
				if MailPanel.OnMailShow then
					MailPanel.OnMailShow()
				end
			end,
		})
	end)
end

local function BuildFrame()
	if mainFrame or not _G.CreateFrame then
		return mainFrame
	end
	local Theme = Agio.Theme
	local Kit = Agio.Kit
	local MailFSM = Agio.MODULES.MailFSM
	local MailText = Agio.MODULES.MailText
	local MailHistory = Agio.MODULES.MailHistory
	local MailBoxes = Agio.MODULES.MailAltBoxes
	local MailAlts = Agio.MODULES.MailAlts
	local Contacts = Agio.MODULES.MailContacts
	local MR = Agio.MODULES.MailRecipients

	-- Forward declarations: the reader, the selection and the send actions call each other.
	local OpenReader, CloseReader, ReloadReader, RenderReader, RenderReaderActions, RenderOpenButtons
	local ReaderAct, RenderPreview, RenderInbox, RenderStatus, RenderSelectionHeader, ScheduleOpenRender
	local RenderHistory, RenderHistoryRows, RenderAlts, RefreshAlts, SetSendChoice, UpdateHeader, SetBoxView
	local RenderHistoryReader, UpdateHistoryVisibility
	local ContactClassOf
	local currentPlan, currentPlanOrder, currentAltsView
	-- The inbox search: the matching mails of the list (nil when no search is typed). Session state only.
	local searchMatches = nil
	local ClearSelection, ToggleItem, OnInboxUpdate, SelectionCount, SelectionCopy, ReadMoneyCopper
	local ClearMoney
	local TakeSlot -- takes one attachment slot of the open reader (defined below)
	local sectionHosts, ShowSection, activeSection, f, NMailSendPanel

	-- Session state of the window (working controls: nothing here is stored or becomes a preference).
	local reader = { key = nil, index = nil, mail = nil, openedAt = 0 }
	local readPending = false -- a plain reader action (delete, one attachment right click) waits for its inbox update
	local selection = {} -- manual selection of the send: set keyed by itemID
	local selectionDest = "" -- the recipient the selection was made for
	local recipientHeld = false -- the recipient changed while a bulk send ran: the selection is checked when it ends
	local showIgnored = false
	local boxView = "in" -- "in" (Entrada) or "hist" (Historial)
	local historyOpen = nil -- stable key of the history entry open in the read-only reader
	local contactsShown = false -- the embedded contacts picker of the Envío aside is open
	local sendChoice = "sel" -- "sel" | "all" | "alts"
	local moneyCap = math.huge -- copper the gold field may hold: the money the character can send (see syncMoneyCap)
	local altSel = nil -- chosen alt in the Alts section
	local altQuery = "" -- add field text in the Alts section
	local asideBodyRef = nil -- the shell's aside body, set when the shell builds the window (below)
	local lastSendKind = nil -- "bulk" | "money" | "plan" while a send runs, to clear the state when it ends
	local previewDirty = false -- bags/preview changed while OpenAll ran; refreshed once when OpenAll returns to IDLE
	local pendingOpenRender = false -- coalesced redraw pending during active OpenAll
	local openRenderTimerArmed = false

	-- The last draw of the inbox: the mails, the gold and the auction sales the Buzón subtitle and the section count show.
	-- Session state only, read when the header is painted.
	local summary = { mails = 0, gold = 0, sales = 0 }
	local function SectionTitle(key)
		return function()
			return T(key)
		end
	end
	-- Current character for the alt mailbox snapshot and exclusion (name, realm and class as the contacts reader knows them).
	local function CurrentCharacter()
		if Contacts and type(Contacts.ReadMe) == "function" then
			local ok, me = pcall(Contacts.ReadMe)
			if ok and type(me) == "table" and type(me.name) == "string" and me.name ~= "" then
				return me
			end
		end
		local name = type(_G.UnitName) == "function" and _G.UnitName("player") or nil
		if type(name) == "string" and name ~= "" then
			return { name = name }
		end
		return nil
	end
	local function BuzonSubtitle()
		return MailText.InboxSubtitle(summary.mails, Agio.Money.FormatCompact(summary.gold), summary.sales)
	end
	local function MailCount()
		return summary.mails
	end

	-- Account alts (the core registry read; degrades to an empty list when the core is missing).
	local function AccountAlts()
		local raw = {}
		if Contacts and type(Contacts.Alts) == "function" then
			local ok, list = pcall(Contacts.Alts)
			if not ok then
				Agio.Log("warn", "mail", "panel.alts.failed", "Reading the account alts failed", { source = "contacts", error = tostring(list) })
			elseif type(list) == "table" then
				raw = list
			end
		elseif Agio.Characters and type(Agio.Characters.GetAlts) == "function" then
			local ok, list = pcall(Agio.Characters.GetAlts)
			if not ok then
				Agio.Log("warn", "mail", "panel.alts.failed", "Reading the account alts failed", { source = "core", error = tostring(list) })
			elseif type(list) == "table" then
				raw = list
			end
		end
		local me = nil
		if Contacts and type(Contacts.ReadMe) == "function" then
			local ok, rec = pcall(Contacts.ReadMe)
			if not ok then
				Agio.Log("warn", "mail", "panel.me.failed", "Reading the connected character failed", { error = tostring(rec) })
			else
				me = rec
			end
		end
		local out = {}
		for i = 1, #raw do
			local rec = raw[i]
			if type(rec) == "table" and type(rec.name) == "string" and rec.name ~= "" then
				local ok, reason = MailAlts.AltReachable(rec, me)
				local away = not ok and (reason == "realm" or reason == "faction" or reason == "region")
				out[#out + 1] = {
					name = rec.name,
					key = rec.key,
					class = rec.class,
					level = rec.level,
					faction = rec.faction,
					record = rec,
					away = away,
					awayReason = (reason == "faction") and "faction" or (away and "realm" or nil),
				}
			end
		end
		return out
	end

	local function SendSubtitle()
		-- The ignored view has its own subtitle in every mode: its rows are never part of the plan (#280).
		if sendChoice == "alts" and not showIgnored then
			if currentPlan then
				local n = MailAlts.PlanCount(currentPlan)
				if n > 0 then
					local alts = #currentPlanOrder
					local word = alts == 1 and T("mail_plan_alt_one") or T("mail_plan_alt_many")
					return T("mail_plan_sub", n, alts, word)
				end
			end
			return T("mail_plan_empty")
		end
		if showIgnored then
			local hidden = (MailFSM and MailFSM.GetHiddenItems and MailFSM.GetHiddenItems()) or {}
			return T("mail_ignored_hdr", #hidden)
		end
		local n = SelectionCount and SelectionCount() or 0
		local search = NMailSendPanel and NMailSendPanel.searchBox and (NMailSendPanel.searchBox:GetText() or "") or ""
		local hasSearch = Agio.ItemMatch and #Agio.ItemMatch.Parse(search) > 0
		if hasSearch then
			local _, sum = MailFSM.BuildSendBatches(search, nil)
			return T("mail_preview_batches", sum.batchCount, sum.totalStacks, sum.totalCount)
		end
		if n > 0 then
			return T("mail_preview_manual", n)
		end
		return T("mail_preview_no_rule")
	end
	local function AltsSubtitle()
		local market = MailAlts.GetMarketAlt()
		return T("mail_alts_subtitle", #AccountAlts(), market or T("mail_alts_none"))
	end
	local SECTION_TITLE_KEY = {
		open = "mail_section_open",
		send = "mail_section_send_nav",
		alts = "mail_section_alts_tab",
	}
	local function SectionSubtitleFor(id)
		if id == "open" then
			return BuzonSubtitle
		elseif id == "send" then
			return SendSubtitle
		elseif id == "alts" then
			return AltsSubtitle
		end
		return nil
	end
	UpdateHeader = function()
		if not f then
			return
		end
		local active = activeSection or "open"
		local key = SECTION_TITLE_KEY[active] or "mail_section_open"
		f:SetHeader(SectionTitle(key), SectionSubtitleFor(active))
	end

	-- The window is the Theme shell: its title bar (the native button and the close), its sections, its header with the
	-- subtitle, its content area. Each section is a host frame of that content area; ShowSection shows the chosen one.
	sectionHosts = {}
	activeSection = "open"
	f = Theme.Window.Create({
		key = "mail",
		name = "AgioMailFrame",
		title = SectionTitle("mail_title"),
		native = {
			onClick = Guard("native", function()
				userSwitchedToBlizz = true
				f:Hide()
				Agio.Kit.Notify(T("mail_native_toast"), "info")
				RestoreBlizzardMail()
			end),
		},
		-- Escape goes through RegisterEscClose below (deferred out of combat), not through the shell.
		escape = false,
		-- The prototype's mail aside is wider: the recipient row, the contacts picker and the expiring-mail cards fit.
		asideWidth = 380,
		-- The footer shows the status line of the Buzón (the same text as the aside strip), "Listo" when idle (prototype .ft .st).
		status = T("mail_ready"),
		aside = function(asideBody)
			asideBodyRef = asideBody
		end,
		sections = {
			{
				id = "open",
				label = SectionTitle("mail_section_open"),
				short = SectionTitle("mail_section_open"),
				icon = "inbox",
				group = SectionTitle("mail_section_group_inbox"),
				count = MailCount,
				sub = BuzonSubtitle,
			},
			{
				id = "send",
				label = SectionTitle("mail_section_send_nav"),
				short = SectionTitle("mail_section_send_short"),
				icon = "send",
				group = SectionTitle("mail_section_group_send"),
				sub = function() return SendSubtitle() end,
			},
			{
				id = "alts",
				label = SectionTitle("mail_section_alts_tab"),
				short = SectionTitle("mail_section_alts_tab"),
				icon = "user",
				group = SectionTitle("mail_section_group_send"),
				aside = false,
				sub = function() return AltsSubtitle() end,
			},
		},
		onSection = function(id)
			ShowSection(id)
		end,
		onClose = function()
			if _G.CloseMail then
				Agio.SafeCall("mail", "closeMail", _G.CloseMail)
			end
		end,
	})
	Agio.Theme.Windows.Register("mail", { frame = f, close = function() f:Hide() end })

	local content = f.content
	for _, id in ipairs({ "open", "send", "alts" }) do
		local host = CreateFrame("Frame", nil, content)
		host:SetAllPoints(content)
		host:Hide()
		sectionHosts[id] = host
	end

	-- The shell aside: the Buzón's "Correo por vencer" cards (with the activity strip) and the Envío recipient,
	-- embedded contacts picker and gold.
	local NMailAside ---@type table
	NMailAside = Agio.UI.MailAsidePanel.Create({
		Guard = Guard,
		T = T,
		Theme = Theme,
		Money = Agio.Money,
		asideBody = asideBodyRef,
		ExpireDays = MailBoxes and MailBoxes.EXPIRE_DAYS or 7,
		LeftParts = MailBoxes and MailBoxes.LeftParts or nil,
		ClassOf = function(name)
			return ContactClassOf and ContactClassOf(name) or nil
		end,
		ClassColor = ClassColor,
		SetRecipientShown = function(shown)
			if NMailSendPanel then
				if NMailSendPanel.toInput then
					NMailSendPanel.toInput:SetShown(shown == true)
				end
				if NMailSendPanel.contactosBtn then
					NMailSendPanel.contactosBtn:SetShown(shown == true)
				end
			end
		end,
		EditRules = function()
			if f then
				f:SetSection("alts")
			end
		end,
	})
	local NMailInboxPanel = Agio.UI.MailInboxPanel.Create({
		Guard = Guard,
		SCROLLBAR_W = SCROLLBAR_W,
		T = T,
		TABLE_HEADER_H = TABLE_HEADER_H,
		Theme = Theme,
		body = sectionHosts.open,
		asideOpen = NMailAside.openHost,
	})
	local NMailReaderPanel = Agio.UI.MailReaderPanel.Create({
		Guard = Guard,
		Kit = Kit,
		NMailInboxPanel = NMailInboxPanel,
		READER_ATTACH_CELL = READER_ATTACH_CELL,
		READER_ATTACH_COLS = READER_ATTACH_COLS,
		READER_MAX_ATTACHMENTS = READER_MAX_ATTACHMENTS,
		READER_ATTACH_ROWS = math.ceil(READER_MAX_ATTACHMENTS / READER_ATTACH_COLS),
		T = T,
		Theme = Theme,
		CloseReader = function(...) return CloseReader(...) end,
		ReaderAct = function(...) return ReaderAct(...) end,
		TakeSlot = function(...) return TakeSlot(...) end,
	})
	local NMailHistoryReader = Agio.UI.MailHistoryReader.Create({
		Guard = Guard,
		NMailInboxPanel = NMailInboxPanel,
		T = T,
		Theme = Theme,
		CloseHistory = function()
			historyOpen = nil
			if refreshUI then
				refreshUI()
			end
		end,
	})
	NMailSendPanel = Agio.UI.MailSendPanel.Create({
		Guard = Guard,
		SCROLLBAR_W = SCROLLBAR_W,
		T = T,
		TABLE_HEADER_H = TABLE_HEADER_H,
		Theme = Theme,
		body = sectionHosts.send,
		recipientHost = NMailAside.sendHost,
		ClearSelection = function(...) return ClearSelection(...) end,
	})
	local altsCallbacks = {}
	local NMailAltsPanel = Agio.UI.MailAltsPanel.Create({
		Guard = Guard,
		SCROLLBAR_W = SCROLLBAR_W,
		T = T,
		Theme = Theme,
		host = sectionHosts.alts,
		AltsCallbacks = altsCallbacks,
		ItemIcon = ItemIcon,
	})

	-- =========================================================================
	-- Money field and selection helpers
	-- =========================================================================
	-- Copper typed in the gold field (0 when empty).
	ReadMoneyCopper = function()
		return math.min(NMailSendPanel.goldInput:GetCopper(), moneyCap)
	end

	ClearMoney = function()
		NMailSendPanel.goldInput:SetCopper(0)
	end

	-- The gold field holds at most what the character can send: its money less one postage (the client's
	-- GetSendMailPrice, 30 copper when the client does not say). Called on MAIL_SHOW and on every PLAYER_MONEY.
	syncMoneyCap = function()
		moneyCap = math.max(0, ClientMoney() - PostageCopper())
		if NMailSendPanel.goldInput:GetCopper() > moneyCap then
			NMailSendPanel.goldInput:SetCopper(moneyCap)
		end
	end

	SelectionCount = function()
		local n = 0
		for _, on in pairs(selection) do
			if on then
				n = n + 1
			end
		end
		return n
	end

	SelectionCopy = function()
		local out = {}
		for id, on in pairs(selection) do
			if on then
				out[id] = true
			end
		end
		return out
	end

	-- The FSM is busy (a send run, an Open All pass, a take in flight or a queued take; MailFSM.IsBusy, the same test Send
	-- refuses on). While it holds, the send lock is on: the item list is frozen (no re-render, no pruning, no toggle, no clear)
	-- and Enviar does nothing.
	local function BulkSendRunning()
		return MailFSM ~= nil and MailFSM.IsBusy()
	end

	-- An Open All pass is running: bag-preview scans are deferred until it returns to IDLE, and panel redraws coalesce.
	local function OpenAllRunning(st)
		if not st then
			if not MailFSM then
				return false
			end
			st = MailFSM.GetState()
		end
		return st.kind == "open" and st.state ~= "IDLE"
	end

	-- Drops the manual selection without rendering; the caller renders. The send-done report uses it while the send
	-- still runs (its last batch), so it does not go through the frozen ClearSelection.
	local function ResetSelection()
		if SelectionCount() == 0 then
			return
		end
		selection = {}
		Agio.Log("debug", "mail", "selection.clear", "Manual selection cleared")
	end

	-- Keep the manual selection when the recipient changes; only update selectionDest.
	local function ReconcileRecipient()
		local dest = NMailSendPanel.toInput:GetText() or ""
		if dest == selectionDest then
			return false
		end
		if BulkSendRunning() then
			recipientHeld = true
			return false
		end
		recipientHeld = false
		selectionDest = dest
		return false
	end

	ToggleItem = function(itemID)
		if not itemID or BulkSendRunning() then
			return
		end
		if Agio.BagLock and Agio.BagLock.IsLocked and Agio.BagLock.IsLocked(itemID) then
			return
		end
		if selection[itemID] then
			selection[itemID] = nil
		else
			selection[itemID] = true
		end
		RenderPreview(nil, true)
	end

	ClearSelection = function()
		if BulkSendRunning() or SelectionCount() == 0 then
			return
		end
		ResetSelection()
		RenderPreview(nil, true)
	end

	-- =========================================================================
	-- Status & Progress Rendering
	-- =========================================================================
	local function SetProgress(ratio, r, g, b, a)
		local fullW = math.max(1, NMailInboxPanel.statusTrack:GetWidth() or 240)
		if ratio <= 0 then
			NMailInboxPanel.statusFill:Hide()
			return
		end
		local clamped = math.max(0.02, math.min(1, ratio))
		Agio.Theme.Color(NMailInboxPanel.statusFill, "fill", r, g, b, a or 0.90)
		NMailInboxPanel.statusFill:SetWidth(math.max(2, math.floor(fullW * clamped)))
		NMailInboxPanel.statusFill:Show()
	end

	RenderStatus = function(st)
		if not st and MailFSM then
			st = MailFSM.GetState()
		end
		-- The activity strip shows only while an operation runs or waits in the queue, or while a search is active.
		NMailInboxPanel.SetStripShown(searchMatches ~= nil or (st ~= nil and (st.state ~= "IDLE" or Int(st.queued) > 0)))
		if not st then
			NMailInboxPanel.statusTxt:SetText(T("mail_ready"))
			if f then
				f:SetStatus(T("mail_ready"))
			end
			SetProgress(0, 1, 1, 1, 0)
			return
		end

		-- Stop is only there while an operation runs or a queued take waits; it is hidden when nothing can be stopped.
		local queued = Int(st.queued)
		local stoppable = st.state ~= "IDLE" or queued > 0
		NMailInboxPanel.stopBtn._label:SetText(T("mail_stop"))
		NMailInboxPanel.stopBtn:SetShown(stoppable)

		-- The queue count shows while entries wait. It is joined to a running operation and replaces the idle texts.
		local queueText = (queued > 0) and T("mail_status_queue", queued) or nil
		local function Show(text, running)
			if queueText then
				text = (running and text and text ~= "") and (text .. " · " .. queueText) or queueText
			end
			local hasText = type(text) == "string" and text ~= ""
			NMailInboxPanel.statusTxt:SetText(hasText and text or "")
			if f then
				f:SetStatus(hasText and text or T("mail_ready"))
			end
			NMailInboxPanel.statusTxt:SetShown(hasText)
			if NMailInboxPanel.SetStripCompact then
				NMailInboxPanel.SetStripCompact(not hasText)
			end
		end

		local tok = Theme.Token("acc")

		if st.kind == "open" and st.state ~= "IDLE" then
			-- The real fraction of the pass: the mails finished (opened or skipped) over the mails it started with.
			local ratio = (Int(st.eligible) > 0) and ((Int(st.opened) + Int(st.skipped)) / Int(st.eligible)) or 0
			SetProgress(ratio, tok[1], tok[2], tok[3], 0.90)
			Show("", false)
			return
		end

		if st.kind == "send" and st.state ~= "IDLE" then
			local tot = math.max(1, st.batchTotal or 1)
			local pct = math.min(1, (st.batchIndex or 1) / tot)
			SetProgress(pct, tok[1], tok[2], tok[3], 0.90)
			Show(T("mail_status_sending", Int(st.batchIndex), Int(tot), tostring(st.dest or "")), true)
			return
		end

		-- An inbox search typed while idle: the status tells how many mails match it.
		if searchMatches ~= nil then
			SetProgress(0, tok[1], tok[2], tok[3], 0)
			Show(searchMatches == 1 and T("mail_search_count_one") or T("mail_search_count", Int(searchMatches)), false)
			return
		end

		if st.state == "IDLE" and st.reason == "bags_full" then
			-- The stop of a full bag ends the operation; the status says so until the next operation starts.
			SetProgress(1, 0.95, 0.35, 0.25, 0.90)
			Show(T("mail_status_full"), false)
			return
		end

		SetProgress(0, tok[1], tok[2], tok[3], 0)
		if st.reason == "done" then
			Show(T("mail_status_done", Int(st.opened), Agio.Money.FormatCompact(st.goldCollected or 0)), false)
		elseif st.reason == "send_done" then
			Show(T("mail_status_send_done", Int(st.sentBatches), tostring(st.dest or "")), false)
		elseif st.reason == "mail_failed" or st.reason == "send_timeout" then
			Show(T("mail_status_error", tostring(st.reason)), false)
		else
			Show(T("mail_ready"), false)
		end
	end

	-- =========================================================================
	-- Reader: open, show, act, follow the mail by its stable key
	-- =========================================================================
	-- Todo / Oro wait while a reader action is pending (until its MAIL_INBOX_UPDATE) and while the take queue
	-- holds entries (MailFSM.StartOpenAll refuses them with busy).
	RenderOpenButtons = function(st)
		if not st and MailFSM then
			st = MailFSM.GetState()
		end
		local queued = st ~= nil and st.queued > 0
		local free = not readPending and not queued
		SetEnabledLook(NMailInboxPanel.openAllBtn, free)
		Agio.UI.MailInboxPanel.SetFilled(NMailInboxPanel.openAllBtn, free)
		SetEnabledLook(NMailInboxPanel.openGoldBtn, free)
	end

	-- Invoice summary of an auction house mail without a body (the money line shows the amount).
	local function InvoiceLabel(m)
		if m.isSale then
			return T("mail_invoice_sale")
		end
		if m.invoiceType == "buyer" then
			return T("mail_invoice_buy")
		end
		return T("mail_invoice_ah")
	end

	RenderReaderActions = function(st)
		local m = reader.mail
		if not st and MailFSM then
			st = MailFSM.GetState()
		end
		-- Delete needs an idle FSM and an empty queue. Take all queues, so it only needs the mail (gold or items) and no lock.
		local idle = st ~= nil and st.state == "IDLE" and st.queued == 0
		local live = reader.key ~= nil and m ~= nil and idle and not readPending
		local cod = m ~= nil and m.cod > 0
		local gold = m ~= nil and m.money > 0
		local items = m ~= nil and #(m.attachments or {}) > 0
		local holds = reader.key ~= nil and m ~= nil and not readPending
		-- Take all takes the gold and every attachment (the Buzón search filters the view only): the button needs one of them.
		local takeable = holds and (gold or items)
		SetEnabledLook(NMailReaderPanel.takeAllBtn, holds and takeable and not cod)
		SetEnabledLook(NMailReaderPanel.deleteBtn, live and not cod and not gold and not items)
		RenderOpenButtons(st)
	end

	RenderReader = function()
		local m = reader.mail
		if not m then
			return
		end
		NMailReaderPanel.rdFrom:SetText(T("mail_reader_from", (m.sender ~= "") and m.sender or "-"))
		-- The subject line is a render: its tag and its fallback follow the language (Agio.Theme.Text.SetComposed).
		Agio.Theme.Text.SetComposed(NMailReaderPanel.rdSubject, function()
			local tag = ""
			if m.isSale then
				tag = Colored("acc", T("mail_tag_ah")) .. " "
			elseif m.isAh then
				tag = Colored("info", T("mail_tag_sub")) .. " "
			end
			return tag .. ((m.subject ~= "") and m.subject or T("mail_no_subject"))
		end)
		NMailReaderPanel.rdDays:SetText(T("mail_reader_days_left", math.max(0, Int(m.daysLeft))))
		if m.cod > 0 then
			NMailReaderPanel.rdMoney:SetText(T("mail_reader_cod", Agio.Money.FormatCompact(m.cod)))
		elseif m.money > 0 then
			NMailReaderPanel.rdMoney:SetText(T("mail_reader_money", Agio.Money.FormatCompact(m.money)))
		else
			NMailReaderPanel.rdMoney:SetText("")
		end

		local text = m.body
		if not text then
			text = m.isAh and InvoiceLabel(m) or T("mail_reader_no_text")
		end
		NMailReaderPanel.bodyTxt:SetText(text)
		NMailReaderPanel.bodyBox:UpdateScroll(Int(NMailReaderPanel.bodyTxt:GetStringHeight()) + 8)

		local atts = m.attachments or {}
		for i = 1, READER_MAX_ATTACHMENTS do
			local b = NMailReaderPanel.attachBtns[i]
			local a = atts[i]
			if a then
				b._item = a
				b._icon:SetTexture(ItemIcon(a))
				b._count:SetText((Int(a.count) > 1) and T("mail_stack_count", Int(a.count)) or "")
				b:Show()
			else
				b._item = nil
				b:Hide()
			end
		end
		RenderReaderActions()
	end

	OpenReader = function(index)
		if not MailFSM then
			return
		end
		-- The reader is read-only, so it opens whenever the FSM is idle, whatever the take queue holds. A running FSM or a
		-- pending reader action refuses it with the busy notice instead of failing silently.
		local st = MailFSM.GetState().state
		if readPending or st ~= "IDLE" then
			Notice("mail_notice_busy")
			return
		end
		local t0 = Now()
		local mail = MailFSM.ReadMail(index)
		if not mail then
			Notice("mail_notice_no_mail")
			return
		end
		reader.key = mail.stableKey
		reader.index = index
		reader.mail = mail
		reader.openedAt = Now()
		if boxView ~= "in" then
			boxView = "in"
			NMailInboxPanel.boxView = "in"
			NMailInboxPanel.SetSegmentView("in")
			NMailInboxPanel.histBox:Hide()
			NMailInboxPanel.histNote:Hide()
		end
		NMailInboxPanel.inboxBox:Hide()
		NMailReaderPanel.readerBox:Show()
		Agio.Theme.Text.OnContainerShown(sectionHosts.open)
		RenderReader()
		Agio.Log("info", "mail", "mail.read.open", "Mail reader opened", {
			index = index,
			money = mail.money,
			cod = mail.cod > 0,
			attachments = #mail.attachments,
			isAh = mail.isAh,
		}, (reader.openedAt - t0) * 1000)
	end

	CloseReader = function(reason)
		if not reader.key then
			return
		end
		local open = (Now() - reader.openedAt) * 1000
		Agio.Log("info", "mail", "mail.read.close", "Mail reader closed", {
			index = reader.index,
			reason = reason or "back",
		}, open)
		reader.key, reader.index, reader.mail = nil, nil, nil
		NMailReaderPanel.readerBox:Hide()
		NMailInboxPanel.inboxBox:SetShown(boxView == "in")
		Agio.Theme.Text.OnContainerShown(sectionHosts.open)
		RenderReaderActions()
	end


	-- Re-reads the open mail (its index may have moved) and shows it. Returns the mail, or nil when it is gone.
	local function FollowReader()
		if not (reader.key and MailFSM) then
			return nil
		end
		local idx = MailFSM.FindMailByStableKey(reader.key, reader.index)
		local mail = idx and MailFSM.ReadMail(idx) or nil
		if not mail then
			return nil
		end
		reader.index = idx
		reader.mail = mail
		RenderReader()
		return mail
	end

	-- Whether the last read of the open mail still holds an attachment in this slot.
	-- Follows the open mail after an inbox change (its index may have moved). A mail that is gone closes the reader.
	ReloadReader = function()
		if not (reader.key and MailFSM) then
			return
		end
		if not FollowReader() then
			CloseReader("gone")
		end
	end

	-- Takes one attachment slot (NMailSendPanel.right click): one TakeInboxItem, never more. The pending lock clears on the next update.
	TakeSlot = function(slot)
		if not (reader.key and reader.mail and MailFSM) then
			return false
		end
		local st = MailFSM.GetState()
		if readPending or st.state ~= "IDLE" or st.queued > 0 then
			Notice("mail_notice_busy")
			return false
		end
		local ok, why = MailFSM.ReadTakeItem(reader.index, slot, reader.key)
		if not ok then
			Notice(READ_NOTICE[why])
			ReloadReader()
			RenderReaderActions()
			return false
		end
		readPending = true
		RenderReaderActions()
		return true
	end

	-- "Take all": the gold and every attachment of the mail are taken with one engine call pair, or queued while an
	-- operation runs (MailFSM.QueueTakeItems). The reader closes on started and on queued; a refusal is shown once and
	-- the reader stays open. A bags-full stop raises its own toast (MailFSM.SetBagsFullCallback), not a chat line.
	local function TakeItems()
		if not (reader.key and reader.mail and MailFSM) then
			return
		end
		if readPending then
			Notice("mail_notice_busy")
			return
		end
		local ok, why = MailFSM.QueueTakeItems(reader.index, reader.key)
		if not ok then
			Notice(READ_NOTICE[why])
			ReloadReader()
			RenderReaderActions()
			return
		end
		CloseReader(why == "queued" and "queued" or "take_all")
	end

	-- kind: "take_all" | "delete". Each one is a plain click: the client call runs in the hardware event.
	ReaderAct = function(kind)
		if kind == "take_all" then
			TakeItems()
			return
		end
		if not (reader.key and reader.mail and MailFSM) then
			return
		end
		local st = MailFSM.GetState()
		if readPending or st.state ~= "IDLE" or st.queued > 0 then
			Notice("mail_notice_busy")
			return
		end
		local ok, why = MailFSM.ReadDelete(reader.index, reader.key)
		if not ok then
			Notice(READ_NOTICE[why])
			ReloadReader()
			RenderReaderActions()
			return
		end
		readPending = true
		RenderReaderActions()
	end

	-- MAIL_INBOX_UPDATE: the plain action is over and its lock clears. The reader follows its mail while it is open.
	-- Inbox updates never re-scan bags (RenderPreview is driven by bag/send changes only).
	OnInboxUpdate = function()
		readPending = false
		if mainFrame and mainFrame:IsShown() then
			ReloadReader()
			local st = MailFSM and MailFSM.GetState() or nil
			if OpenAllRunning(st) then
				ScheduleOpenRender(st)
				return
			end
			RenderInbox(st)
			RenderReaderActions(st)
		end
	end

	-- =========================================================================
	-- Inbox Dynamic Virtual List
	-- =========================================================================
	local function PaintInboxRow(row)
		Theme.Table.SetRowState(row, { even = row._rowEven, hover = row._hover })
	end

	NMailInboxPanel.RenderInboxRows = function()
		local viewH = NMailInboxPanel.inboxViewport:GetHeight() or 0
		if viewH < InboxRowH() then
			viewH = 220
		end
		-- The last row in view can be cut by the edge, so one more is drawn than the ones that fit; the offsets count these.
		local visible = math.max(1, math.ceil(viewH / InboxRowH()))
		local fit = math.max(1, math.floor((viewH + ROW_CUT) / InboxRowH()))
		local total = #NMailInboxPanel.inboxItems
		local maxOffset = math.max(0, total - fit)
		local barRoom = maxOffset > 0 and SCROLLBAR_W or 0
		NMailInboxPanel.SetValueInset(barRoom)
		NMailInboxPanel.inboxOffset = math.max(0, math.min(NMailInboxPanel.inboxOffset, maxOffset))

		if NMailInboxPanel.inboxScrollBar then
			NMailInboxPanel.inboxScrollBar:SetRange(total, fit)
			NMailInboxPanel.inboxScrollBar:SetOffset(NMailInboxPanel.inboxOffset, true)
		end

		NMailInboxPanel.inboxEmptyTxt:SetShown(total == 0)

		for i = 1, visible do
			local idx = NMailInboxPanel.inboxOffset + i
			local m = NMailInboxPanel.inboxItems[idx]
			local row = NMailInboxPanel.inboxRows[i]
			if not m then
				if row then
					row:Hide()
				end
			else
				if not row then
					row = Theme.Table.Row(NMailInboxPanel.inboxViewport, { height = InboxRowH() }) ---@cast row MailInboxRow
					row:RegisterForClicks("LeftButtonUp")
					row._rule = row:CreateTexture(nil, "OVERLAY")
					row._rule:SetHeight(1)
					row._rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
					row._rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
					Theme.Color(row._rule, "rule")
					row._subj = Theme.CreateText(row, "cell")
					row._subj:SetPoint("LEFT", CELL_PAD, 0)
					row._subj:SetPoint("RIGHT", -150, 0)
					row._subj:SetJustifyH("LEFT")
					row._val = Theme.CreateText(row, "cell")
					row._val:SetPoint("RIGHT", -CELL_PAD, -1)
					row._val:SetJustifyH("RIGHT")
					row:SetScript("OnEnter", function(self)
						self._hover = true
						PaintInboxRow(self)
					end)
					row:SetScript("OnLeave", function(self)
						self._hover = false
						PaintInboxRow(self)
					end)
					row:SetScript("OnClick", Guard("row.open", function(self)
						OpenReader(self._index)
					end))
					NMailInboxPanel.inboxRows[i] = row
				end
				row._index = m.index
				row:SetHeight(InboxRowH())
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", NMailInboxPanel.inboxViewport, "TOPLEFT", 0, -((i - 1) * InboxRowH()))
				row:SetPoint("TOPRIGHT", NMailInboxPanel.inboxViewport, "TOPRIGHT", -barRoom, -((i - 1) * InboxRowH()))
				row._rowEven = (idx % 2 == 0)
				PaintInboxRow(row)

				-- The subject and the value are renders: the tags and the labels follow the language (Agio.Theme.Text.SetComposed).
				local function SubjectLine()
					local tag = m.isSale and Colored("acc", T("mail_tag_ah")) .. " " or (m.isAh and Colored("info", T("mail_tag_sub")) .. " " or "")
					-- A mail in the take queue, or still pending in Open All, carries the queued mark first.
					if m.queued or m.pending then
						tag = Colored("good", T("mail_row_queued")) .. " " .. tag
					end
					return tag .. tostring((m.subject ~= "" and m.subject) or T("mail_no_subject"))
				end
				Agio.Theme.Text.SetComposed(row._subj, SubjectLine)
				Agio.Theme.Text.SetComposed(row._val, function()
					if m.cod > 0 then
						return Colored("bad", T("mail_cod")) .. " " .. Agio.Money.FormatCompact(m.cod)
					elseif m.money > 0 then
						return Agio.Money.FormatCompact(m.money)
					elseif m.hasItem > 0 then
						return Colored("muted", T("mail_attach_count", m.hasItem))
					end
					return Colored("muted", T("mail_text_only"))
				end)
				row:Show()
			end
		end

		for i = visible + 1, #NMailInboxPanel.inboxRows do
			NMailInboxPanel.inboxRows[i]:Hide()
		end
	end

	NMailInboxPanel.inboxViewport:SetScript("OnMouseWheel", function(_, delta)
		NMailInboxPanel.inboxOffset = NMailInboxPanel.inboxOffset - (delta or 0) * 3
		NMailInboxPanel.RenderInboxRows()
	end)
	NMailInboxPanel.inboxViewport:SetScript("OnSizeChanged", Guard("layout.inbox", function()
		Theme.Window.Resized(NMailInboxPanel.inboxViewport, "mail.inbox", NMailInboxPanel.RenderInboxRows)
	end))

	-- The Buzón search for one mail: a word matches its sender, its subject or the name of an attached item (case and
	-- accents ignored; words separated by ";" are alternatives). It filters the view only: a search takes nothing.
	---@param m table a mail of the inbox summary
	---@param parts table the parsed search (Agio.ItemMatch.ParseWide or Parse)
	---@param allowFuzzy boolean|nil
	---@return boolean
	local function MailMatchesSearch(m, parts, allowFuzzy)
		local ItemMatch = Agio.ItemMatch
		local useWide = ItemMatch.MatchesWide ~= nil and parts.hasFuzzy ~= nil
		local function MatchText(text)
			if useWide then
				return ItemMatch.MatchesWide(text, parts, allowFuzzy)
			end
			return ItemMatch.Matches(text, parts)
		end
		if MatchText(m.sender) or MatchText(m.subject) then
			return true
		end
		if Int(m.hasItem) > 0 and MailFSM then
			for _, name in ipairs(MailFSM.AttachmentNames(m.index)) do
				if MatchText(name) then
					return true
				end
			end
		end
		return false
	end

	ContactClassOf = function(name)
		if not Contacts or type(name) ~= "string" then
			return nil
		end
		local snap = Contacts.Snapshot and Contacts.Snapshot() or nil
		if not snap then
			return nil
		end
		local low = MR and MR.Fold(name) or name:lower()
		local function find(list)
			for i = 1, #(list or {}) do
				local it = list[i]
				if it and type(it.name) == "string" then
					local k = MR and MR.Fold(it.name) or it.name:lower()
					if k == low then
						return it.class
					end
				end
			end
			return nil
		end
		return find(snap.alts) or find(snap.friends) or find(snap.guild)
	end

	local function HistoryRelativeText(at)
		local rel = MailHistory.Relative(at)
		if rel.kind == "days" then
			return T(rel.n == 1 and "mail_history_ago_days_one" or "mail_history_ago_days_many", rel.n)
		elseif rel.kind == "hours" then
			return T("mail_history_ago_hours", rel.n)
		end
		return T("mail_history_ago_now")
	end

	local function HistoryGotText(entry)
		local parts = {}
		for i = 1, #(entry.items or {}) do
			local it = entry.items[i]
			local name = MailAlts.ItemName(it.id, it.name)
			parts[#parts + 1] = name .. " " .. T("mail_stack_count", Int(it.qty))
		end
		if (tonumber(entry.gold) or 0) > 0 then
			parts[#parts + 1] = Agio.Money.FormatCompact(entry.gold)
		end
		if #parts == 0 then
			return Colored("muted", T("mail_history_none"))
		end
		return table.concat(parts, Colored("muted", " · "))
	end
	--- Shows the read-only history reader for an entry.
	---@param entry table
	RenderHistoryReader = function(entry)
		if not entry then
			return
		end
		local from = (type(entry.from) == "string" and entry.from ~= "") and entry.from or "-"
		NMailHistoryReader.fromTxt:SetText(T("mail_reader_from", from))
		local subject = T("mail_no_subject")
		if type(entry.subj) == "string" and entry.subj ~= "" then
			subject = entry.subj
		end
		NMailHistoryReader.subjectTxt:SetText(subject)
		NMailHistoryReader.metaTxt:SetText(T("mail_history_reader_meta", HistoryRelativeText(entry.at)))
		NMailHistoryReader.gotTxt:SetText(HistoryGotText(entry))
		local text = type(entry.text) == "string" and entry.text or ""
		local body = Colored("muted", T("mail_reader_no_text"))
		if text ~= "" then
			body = text
		end
		NMailHistoryReader.bodyTxt:SetText(body)
		NMailHistoryReader.bodyBox:UpdateScroll(Int(NMailHistoryReader.bodyTxt:GetStringHeight()) + 8)
	end

	--- Switches the Historial area between its table and the open entry's reader.
	---@param openEntry table|nil
	UpdateHistoryVisibility = function(openEntry)
		local hist = boxView == "hist"
		NMailHistoryReader.SetEntry(hist and openEntry or nil)
		if hist and openEntry then
			RenderHistoryReader(openEntry)
		end
		NMailInboxPanel.histBox:SetShown(hist and openEntry == nil)
		NMailInboxPanel.histNote:SetShown(hist)
	end

	local function PaintHistoryRow(row)
		Theme.Table.SetRowState(row, { even = row._rowEven, hover = row._hover })
	end

	RenderHistoryRows = function()
		local viewH = NMailInboxPanel.histViewport:GetHeight() or 0
		if viewH < InboxRowH() then
			viewH = 220
		end
		local visible = math.max(1, math.ceil(viewH / InboxRowH()))
		local fit = math.max(1, math.floor((viewH + ROW_CUT) / InboxRowH()))
		local total = #NMailInboxPanel.histItems
		local maxOffset = math.max(0, total - fit)
		NMailInboxPanel.histOffset = math.max(0, math.min(NMailInboxPanel.histOffset, maxOffset))
		if NMailInboxPanel.histScrollBar then
			NMailInboxPanel.histScrollBar:SetRange(total, fit)
			NMailInboxPanel.histScrollBar:SetOffset(NMailInboxPanel.histOffset, true)
		end
		NMailInboxPanel.histEmptyTxt:SetShown(total == 0)
		for i = 1, visible do
			local idx = NMailInboxPanel.histOffset + i
			local e = NMailInboxPanel.histItems[idx]
			local row = NMailInboxPanel.histRows[i]
			if not e then
				if row then
					row:Hide()
				end
			else
				if not row then
					row = Theme.Table.Row(NMailInboxPanel.histViewport, { height = InboxRowH() }) ---@cast row MailHistoryRow
					row._rule = row:CreateTexture(nil, "OVERLAY")
					row._rule:SetHeight(1)
					row._rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
					row._rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
					Theme.Color(row._rule, "rule")
					row._sender = Theme.CreateText(row, "cell")
					row._sender:SetPoint("LEFT", CELL_PAD, 0)
					row._sender:SetWidth(130)
					row._sender:SetJustifyH("LEFT")
					row._subject = Theme.CreateText(row, "cell")
					row._subject:SetPoint("LEFT", 150, 0)
					row._subject:SetPoint("RIGHT", -110, 0)
					row._subject:SetJustifyH("LEFT")
					row._emptied = Theme.CreateText(row, "small")
					row._emptied:SetPoint("RIGHT", -CELL_PAD, 0)
					row._emptied:SetWidth(100)
					row._emptied:SetJustifyH("RIGHT")
					row:SetScript("OnEnter", function(self)
						self._hover = true
						PaintHistoryRow(self)
					end)
					row:SetScript("OnLeave", function(self)
						self._hover = false
						PaintHistoryRow(self)
					end)
					row:RegisterForClicks("LeftButtonUp")
					row:SetScript("OnClick", Guard("history.open", function(self)
						historyOpen = self._lid
						if refreshUI then
							refreshUI()
						end
					end))
					NMailInboxPanel.histRows[i] = row
				end
				row:SetHeight(InboxRowH())
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", NMailInboxPanel.histViewport, "TOPLEFT", 0, -((i - 1) * InboxRowH()))
				row:SetPoint("TOPRIGHT", NMailInboxPanel.histViewport, "TOPRIGHT", 0, -((i - 1) * InboxRowH()))
				row._rowEven = (idx % 2 == 0)
				row._lid = e.lid
				PaintHistoryRow(row)
				row._sender:SetText(tostring(e.from or ""))
				local class = ContactClassOf(e.from)
				if class then
					row._sender:SetTextColor(ClassColor(class))
				else
					row._sender:SetTextColor(1, 1, 1, 1)
				end
				row._subject:SetText((e.subj ~= "" and e.subj) or T("mail_no_subject"))
				row._emptied:SetText(HistoryRelativeText(e.at))
				row:Show()
			end
		end
		for i = visible + 1, #NMailInboxPanel.histRows do
			NMailInboxPanel.histRows[i]:Hide()
		end
	end

	-- The Buzón: the inbox list (filtered by the search box) and the 7-day history; the subtitle with the mails, the gold
	-- and the auction sales; the section count and the activity strip.
	-- The refresh button beside the inbox search (#198). It blinks while the server holds mails the inbox does not show, a refresh
	-- can bring them and the client allows it; it is dimmed while a refresh is not allowed or an operation runs. Its tooltip is
	-- written from the same state, and the open window re-reads it when the client's cooldown ends (one timer, no CheckInbox).
	local REFRESH_DIM_ALPHA = 0.35
	local REFRESH_REST_ALPHA = 0.75 -- the glyph at rest (as MailInboxPanel builds it)
	local refreshTimerArmed = false
	local SyncRefreshButton -- assigned below, read by the timer

	local function RefreshTipText(refresh, busy)
		local lines = { T("mail_refresh_tip") }
		if refresh.missing > 0 then
			lines[#lines + 1] = T(refresh.missing == 1 and "mail_refresh_more_one" or "mail_refresh_more_many", Int(refresh.missing))
		end
		if busy then
			lines[#lines + 1] = T("mail_refresh_wait")
		elseif not refresh.allowed then
			lines[#lines + 1] = T("mail_refresh_cooldown", Int(refresh.secondsLeft))
		end
		return table.concat(lines, "\n")
	end

	local function ArmRefreshTimer(btn, refresh)
		local timer = _G.C_Timer
		if refresh.allowed or refreshTimerArmed or not (mainFrame and mainFrame:IsShown())
			or not (timer and type(timer.After) == "function") then
			return
		end
		-- One timer: it runs at the end of the cooldown, or every second while the pointer is on the button (the tooltip's number).
		local delay = Int(refresh.secondsLeft) + 0.2
		if btn.IsMouseOver and btn:IsMouseOver() then
			delay = math.min(delay, 1)
		end
		refreshTimerArmed = true
		timer.After(delay, function()
			refreshTimerArmed = false
			if mainFrame and mainFrame:IsShown() then
				SyncRefreshButton()
			end
		end)
	end

	SyncRefreshButton = function()
		local btn = NMailInboxPanel.refreshBtn
		local fsm = Fsm()
		if not btn or not fsm then
			return
		end
		local refresh = fsm.GetRefreshState()
		local busy = fsm.IsBusy() == true
		local dim = (not refresh.allowed) or busy
		local call = refresh.needed and refresh.allowed and not busy
		-- The glyph takes the accent while it calls for the player, as the "?" does: the call shows with the animations off too.
		if btn._calls ~= call then
			btn._calls = call
			Agio.Theme.Icons.Bind(btn._icon, "refresh", { tint = call and "acc" or "text" })
			btn._restAlpha = call and 1 or REFRESH_REST_ALPHA
			btn._icon:SetAlpha(btn._restAlpha)
		end
		if call then
			if not Agio.Motion.HasAttention(btn) then
				btn:SetAlpha(1)
			end
			Agio.Motion.SetAttention(btn, true)
		else
			Agio.Motion.SetAttention(btn, false)
			btn:SetAlpha(dim and REFRESH_DIM_ALPHA or 1)
		end
		btn._tooltip = RefreshTipText(refresh, busy)
		local tip = _G.GameTooltip
		if tip and type(tip.IsOwned) == "function" and tip:IsOwned(btn) then
			tip:SetText(btn._tooltip)
		end
		ArmRefreshTimer(btn, refresh)
	end

	RenderInbox = function(st)
		SyncRefreshButton()
		if not MailFSM then
			return
		end
		local sum = MailFSM.GetSummary(nil)
		summary.mails = sum.numItems
		summary.gold = sum.totalGold
		summary.sales = sum.ahSalesCount

		local searchText = NMailInboxPanel.searchBox:GetText() or ""
		local matcher = Agio.ItemMatch
		local useWide = matcher.ParseWide ~= nil and matcher.MatchesWide ~= nil
		local parts = useWide and matcher.ParseWide(searchText) or matcher.Parse(searchText)
		local items = sum.items or {}
		if #parts > 0 then
			local matched = {}
			for _, m in ipairs(items) do
				if MailMatchesSearch(m, parts, false) then
					matched[#matched + 1] = m
				end
			end
			if #matched == 0 and useWide and parts.hasFuzzy then
				for _, m in ipairs(items) do
					if MailMatchesSearch(m, parts, true) then
						matched[#matched + 1] = m
					end
				end
			end
			items = matched
			searchMatches = #matched
		else
			searchMatches = nil
		end
		NMailInboxPanel.inboxEmptyTxt:SetText(searchMatches and T("mail_search_empty") or T("mail_inbox_empty"))
		NMailInboxPanel.inboxItems = items
		NMailInboxPanel.RenderInboxRows()

		-- The 7-day history: only player letters, visible once emptied or deleted.
		local live = {}
		for _, m in ipairs(sum.items or {}) do
			local key = m.stableKey
			if key then
				live[key] = (Int(m.money) > 0 or Int(m.hasItem) > 0)
			end
		end
		local visibleEntries = MailHistory.CurrentVisible(live)
		NMailInboxPanel.SetHistoryCount(#visibleEntries)
		local filtered = MailHistory.Filter(visibleEntries, searchText)
		NMailInboxPanel.histItems = filtered
		NMailInboxPanel.histEmptyTxt:SetText(#parts > 0 and T("mail_history_search_empty") or T("mail_history_empty"))
		RenderHistoryRows()
		local openEntry = nil
		if historyOpen and boxView == "hist" then
			for i = 1, #filtered do
				if filtered[i].lid == historyOpen then
					openEntry = filtered[i]
					break
				end
			end
		end
		UpdateHistoryVisibility(openEntry)

		-- Record what this character's mailbox holds (for the alt "Correo por vencer" cards) and draw the aside.
		if MailBoxes then
			local me = CurrentCharacter()
			local boxNow = MailBoxes.Now()
			if MailBoxes.RecordCurrent(me, sum, boxNow) then
				Agio.Log("debug", "mail", "altbox.record", "Alt mailbox snapshot updated", { letters = Int(sum.numItems) })
			end
			NMailAside.RenderExpiring(MailBoxes.GetExpiring(boxNow, me))
		end

		if f.nav then
			f.nav:Refresh()
		end
		UpdateHeader()
		RenderStatus(st)
	end

	-- =========================================================================
	-- Dynamic Preview Virtual List (rows toggle the manual selection; the plan groups by alt)
	-- =========================================================================

	-- Restores one ignored item from the ignored list (the row click and the row's eye button): it leaves the ignored
	-- list, goes back to the sendable list, and a toast confirms it. When the last ignored item is restored the view
	-- returns to the sendable list at once.
	local function RestoreIgnoredItem(itemID)
		if BulkSendRunning() or not itemID then
			return
		end
		if MailFSM and MailFSM.UnhideItem then
			MailFSM.UnhideItem(itemID)
		end
		if #((MailFSM and MailFSM.GetHiddenItems and MailFSM.GetHiddenItems()) or {}) == 0 then
			showIgnored = false
			NMailSendPanel.previewOffset = 0
		end
		RenderPreview(nil, true)
	end

	-- The prototype's table row: the selected one takes the accent tint, its 2 px bar and the ticked box.
	local function PaintPreviewRow(row)
		Theme.Table.SetRowState(row, { selected = row._selected, even = row._rowEven, hover = row._hover == true })
		local acc = Theme.Token("acc")
		Agio.Theme.Color(row._bar, "line", acc[1], acc[2], acc[3], 1)
		row._bar:SetShown(row._selected == true)
		Theme.Paint(row._box, "check", { active = row._selected == true })
		row._check:SetShown(row._selected == true)
	end

	NMailSendPanel.RenderPreviewRows = function(frozen)
		local viewH = NMailSendPanel.previewViewport:GetHeight() or 0
		if viewH < PreviewRowH() then
			viewH = 200
		end
		-- One row more than the ones that fit is drawn, cut by the edge; the offsets count the ones that fit.
		local visible = math.max(1, math.ceil(viewH / PreviewRowH()))
		local fit = math.max(1, math.floor((viewH + ROW_CUT) / PreviewRowH()))
		local total = #NMailSendPanel.previewItems
		local maxOffset = math.max(0, total - fit)
		local barRoom = maxOffset > 0 and SCROLLBAR_W or 0
		NMailSendPanel.SetHeaderInset(barRoom)
		NMailSendPanel.previewOffset = math.max(0, math.min(NMailSendPanel.previewOffset, maxOffset))

		if NMailSendPanel.previewScrollBar then
			NMailSendPanel.previewScrollBar:SetRange(total, fit)
			NMailSendPanel.previewScrollBar:SetOffset(NMailSendPanel.previewOffset, true)
		end

		NMailSendPanel.previewEmptyTxt:SetShown(total == 0)

		if frozen == nil then
			frozen = BulkSendRunning()
		end
		for i = 1, visible do
			local idx = NMailSendPanel.previewOffset + i
			local it = NMailSendPanel.previewItems[idx]
			local row = NMailSendPanel.previewRows[i]
			if not it then
				if row then
					row:Hide()
				end
			else
				if not row then
					row = Theme.Table.Row(NMailSendPanel.previewViewport, { height = PreviewRowH() }) ---@cast row MailPreviewRow
					row:RegisterForClicks("LeftButtonUp")
					row._rule = row:CreateTexture(nil, "OVERLAY")
					row._rule:SetHeight(1)
					row._rule:SetPoint("BOTTOMLEFT", 0, 0)
					row._rule:SetPoint("BOTTOMRIGHT", 0, 0)
					Theme.Color(row._rule, "rule")
					row._bar = row:CreateTexture(nil, "ARTWORK")
					row._bar:SetWidth(2)
					row._bar:SetPoint("TOPLEFT", 0, 0)
					row._bar:SetPoint("BOTTOMLEFT", 0, 0)
					-- The prototype's check box (.ck): a 16 px box at the left, ticked when the item is marked.
					row._box = CreateFrame("Frame", nil, row)
					row._box:SetSize(16, 16)
					row._box:SetPoint("LEFT", 10, 0)
					Theme.Paint(row._box, "check")
					row._check = row._box:CreateTexture(nil, "OVERLAY")
					Agio.Theme.Icons.Bind(row._check, "check", "on")
					row._check:SetSize(14, 14)
					row._check:SetPoint("CENTER", row._box, "CENTER", 0, 0)
					-- The item icon (.ico): 24 px, its border in the quality colour.
					row._icoBox = CreateFrame("Frame", nil, row)
					row._icoBox:SetSize(PREVIEW_ICON, PREVIEW_ICON)
					row._icoBox:SetPoint("LEFT", PREVIEW_ICON_X, 0)
					row._icon = row._icoBox:CreateTexture(nil, "ARTWORK")
					row._icon:SetPoint("TOPLEFT", 1, -1)
					row._icon:SetPoint("BOTTOMRIGHT", -1, 1)
					row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
					Theme.PaintItemIcon(row._icoBox, nil, row._icon)
					row._name = Theme.CreateText(row, "cell")
					row._name:SetPoint("LEFT", row._icoBox, "RIGHT", PREVIEW_ICON_GAP, -1)
					row._name:SetPoint("RIGHT", -114, 0)
					row._name:SetJustifyH("LEFT")
					row._qty = Theme.CreateText(row, "cell")
					row._qty:SetPoint("RIGHT", -PREVIEW_QTY_RIGHT, -1)
					row._qty:SetWidth(48)
					row._qty:SetJustifyH("RIGHT")
					row._why = Theme.CreateText(row, "dim", 9)
					row._why:SetPoint("RIGHT", -84, 0)
					row._why:SetWidth(130)
					row._why:SetJustifyH("RIGHT")
					row._why:Hide()
					local hideBtn = Agio.Kit.CreateIgnoreButton(row, PREVIEW_EYE, T("mail_hide_item_tip"), Guard("row.hide", function(self)
						if BulkSendRunning() or not self._parentRow or not self._parentRow._itemID then
							return
						end
						if self._parentRow._bagLocked then
							return
						end
						local itemID = self._parentRow._itemID
						local itemName = self._parentRow._itemName or tostring(itemID)
						if self._parentRow._isIgnored then
							RestoreIgnoredItem(itemID)
						else
							if MailFSM and MailFSM.HideItem then
								MailFSM.HideItem(itemID, itemName)
							end
							selection[itemID] = nil
							RenderPreview(nil, true)
						end
					end), { iconSize = 16, restAlpha = 1 }) ---@cast hideBtn MailHideButton
					row._hideBtn = hideBtn
					hideBtn._parentRow = row
					Theme.Icons.Bind(hideBtn._icon, "eyeoff", "dim")
					hideBtn:SetPoint("CENTER", row, "RIGHT", -PREVIEW_EYE_X, 0)
					-- The ignored list's restore eye, right where the hide eye sits on the sendable rows. A click on it
					-- restores the item (the row click does too).
					local restoreBtn = Agio.Kit.CreateIgnoreButton(row, PREVIEW_EYE, T("mail_restore_item_tip"), Guard("row.restore", function(self)
						local parent = self._parentRow
						if BulkSendRunning() or not parent or not parent._itemID then
							return
						end
						RestoreIgnoredItem(parent._itemID)
					end), { iconName = "eye", iconSize = 16, restAlpha = 1 }) ---@cast restoreBtn MailHideButton
					row._restoreBtn = restoreBtn
					restoreBtn._parentRow = row
					restoreBtn:SetPoint("CENTER", row, "RIGHT", -PREVIEW_EYE_X, 0)
					restoreBtn:Hide()
					row:SetScript("OnEnter", function(self)
						self._hover = true
						PaintPreviewRow(self)
					end)
					row:SetScript("OnLeave", function(self)
						self._hover = false
						PaintPreviewRow(self)
					end)
					row:SetScript("OnClick", Guard("row.toggle", function(self)
						if self._isGroup or self._isPlan or self._isIgnored then
							if self._isIgnored then
								RestoreIgnoredItem(self._itemID)
							end
							return
						end
						if self._bagLocked then
							return
						end
						ToggleItem(self._itemID)
					end))
					NMailSendPanel.previewRows[i] = row
				end
				row:SetHeight(PreviewRowH())
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", NMailSendPanel.previewViewport, "TOPLEFT", 0, -((i - 1) * PreviewRowH()))
				row:SetPoint("TOPRIGHT", NMailSendPanel.previewViewport, "TOPRIGHT", -barRoom, -((i - 1) * PreviewRowH()))
				row._isGroup = it.kind == "group"
				row._isPlan = it.kind == "item"
				row._rowEven = (idx % 2 == 0)
				if row._isGroup then
					row._itemID = nil
					row._itemName = nil
					row._isIgnored = false
					row._selected = false
					row._hover = nil
					PaintPreviewRow(row)
					row._bar:Hide()
					row._check:Hide()
					row._icoBox:Hide()
					row._box:Hide()
					row._qty:Hide()
					row._why:Hide()
					row._hideBtn:Hide()
					row._restoreBtn:Hide()
					row._name:ClearAllPoints()
					row._name:SetPoint("LEFT", 8, 0)
					row._name:SetPoint("RIGHT", -8, 0)
					row._name:SetText(it.label or it.alt or "")
					local cr, cg, cb = 1, 1, 1
					local colors = _G.RAID_CLASS_COLORS
					local c = it.class and type(colors) == "table" and colors[it.class] or nil
					if type(c) == "table" and c.r then
						cr, cg, cb = c.r, c.g, c.b
					end
					row._name:SetTextColor(cr, cg, cb, 1)
					row:EnableMouse(false)
					row:Show()
				else
					row._itemID = it.itemID
					row._itemName = it.name
					row._isIgnored = it.isIgnored == true
					row._bagLocked = it.bagLocked == true
					row._selected = (not row._isPlan) and (not row._isIgnored) and (not row._bagLocked) and (selection[it.itemID] == true)
					PaintPreviewRow(row)
					row._icoBox:Show()
					-- Only the bulk list has a check box and the eye; the plan and the ignored list start at the left edge.
					row._box:SetShown(not row._isPlan and not row._isIgnored and not row._bagLocked)
					row._icoBox:ClearAllPoints()
					row._icoBox:SetPoint("LEFT", (row._isPlan or row._isIgnored) and CELL_PAD or PREVIEW_ICON_X, 0)
					row._hideBtn:SetShown(not row._isPlan and not row._isIgnored)
					row._restoreBtn:SetShown(row._isIgnored)
					if not row._isPlan and not row._isIgnored and row._hideBtn then
						if row._bagLocked then
							Theme.Icons.Bind(row._hideBtn._icon, "lock")
							if row._hideBtn._glowTex then
								Theme.Icons.Bind(row._hideBtn._glowTex, "lock")
							end
							row._hideBtn._tooltip = T("mail_bag_locked")
						else
							Theme.Icons.Bind(row._hideBtn._icon, "eyeoff", "dim")
							if row._hideBtn._glowTex then
								Theme.Icons.Bind(row._hideBtn._glowTex, "eyeoff")
							end
							row._hideBtn._tooltip = T("mail_hide_item_tip")
						end
					end
					if row._isPlan then
						row._bar:Hide()
						row._check:Hide()
						row._name:ClearAllPoints()
						row._name:SetPoint("LEFT", row._icoBox, "RIGHT", PREVIEW_ICON_GAP, -1)
						row._name:SetPoint("RIGHT", -218, 0)
						row._qty:ClearAllPoints()
						row._qty:SetPoint("RIGHT", -28, 0)
						row._qty:SetWidth(48)
						row._qty:SetText(T("mail_row_qty", Int(it.count)))
						row._qty:Show()
						row._why:SetText(tostring(it.why or ""))
						row._why:Show()
					else
						row._name:ClearAllPoints()
						row._name:SetPoint("LEFT", row._icoBox, "RIGHT", PREVIEW_ICON_GAP, -1)
						row._name:SetPoint("RIGHT", -114, 0)
						row._qty:ClearAllPoints()
						row._qty:SetPoint("RIGHT", -PREVIEW_QTY_RIGHT, -1)
						row._qty:SetWidth(48)
						row._qty:SetText(row._isIgnored and "" or T("mail_row_qty", Int(it.count), Int(it.stacks)))
						row._qty:Show()
						row._why:Hide()
					end
					local r, g, b = Theme.QualityColor(it.quality)
					Theme.PaintItemIcon(row._icoBox, it.quality)
					row._icon:SetTexture(ItemIcon(it))
					row._name:SetText(it.name)
					row._name:SetTextColor(r, g, b, 1)
					row:EnableMouse(true)
					SetEnabledLook(row, not frozen and not row._bagLocked)
					row:Show()
				end
			end
		end

		for i = visible + 1, #NMailSendPanel.previewRows do
			NMailSendPanel.previewRows[i]:Hide()
		end
	end

	NMailSendPanel.previewViewport:SetScript("OnMouseWheel", function(_, delta)
		NMailSendPanel.previewOffset = NMailSendPanel.previewOffset - (delta or 0) * 3
		NMailSendPanel.RenderPreviewRows()
	end)
	-- A size change passes the frame to the handler: the rows are drawn with no argument, so the frame is never read as "frozen".
	NMailSendPanel.previewViewport:SetScript("OnSizeChanged", Guard("layout.preview", function()
		Theme.Window.Resized(NMailSendPanel.previewViewport, "mail.preview", function()
			NMailSendPanel.RenderPreviewRows()
		end)
	end))

	-- Count and Clear link of the table header; the count is hidden when it would not fit beside the columns.
	RenderSelectionHeader = function()
		local hiddenList = (MailFSM and MailFSM.GetHiddenItems and MailFSM.GetHiddenItems()) or {}
		local hiddenCount = #hiddenList
		if NMailSendPanel.toggleIgnoredBtn then
			NMailSendPanel.toggleIgnoredBtn._tooltip = showIgnored and T("mail_toggle_ignored_hide") or T("mail_toggle_ignored_show", hiddenCount)
			local alpha = showIgnored and 1.0 or (hiddenCount > 0 and 0.75 or 0.35)
			NMailSendPanel.toggleIgnoredBtn:SetAlpha(alpha)
			if NMailSendPanel.toggleIgnoredBtn._icon and Theme.Icons and Theme.Icons.Bind then
				Theme.Icons.Bind(NMailSendPanel.toggleIgnoredBtn._icon, showIgnored and "eye" or "eyeoff", showIgnored and "acc" or "text")
			end
			-- It lives in the table header, visible whenever the Envío section is shown.
		end
		NMailSendPanel.previewHdrWhy:SetShown(sendChoice == "alts" and not showIgnored)
		NMailSendPanel.previewHdrQty:SetShown(not (sendChoice == "alts" and not showIgnored) or true)
		local n = SelectionCount()
		NMailSendPanel.clearSelLbl:SetText(T("mail_clear_selection"))
		local clearW = Int((NMailSendPanel.clearSelLbl:GetStringWidth() or 0) + 4)
		NMailSendPanel.clearSelBtn:SetWidth(math.max(clearW, 16))
		if n == 0 or sendChoice ~= "sel" or showIgnored then
			NMailSendPanel.selCountTxt:Hide()
			NMailSendPanel.clearSelBtn:Hide()
			return
		end
		NMailSendPanel.selCountTxt:SetText(T("mail_selected_count", n))
		local room = (NMailSendPanel.previewTblHdr:GetWidth() or 0) - (NMailSendPanel.previewHdrObj:GetStringWidth() or 0) - (NMailSendPanel.previewHdrQty:GetStringWidth() or 0) - 36 - clearW
		local fits = Int(NMailSendPanel.selCountTxt:GetStringWidth()) <= room
		NMailSendPanel.selCountTxt:SetShown(fits)
		NMailSendPanel.clearSelBtn:ClearAllPoints()
		if fits then
			NMailSendPanel.clearSelBtn:SetPoint("LEFT", NMailSendPanel.selCountTxt, "RIGHT", 8, 0)
		else
			NMailSendPanel.clearSelBtn:SetPoint("LEFT", NMailSendPanel.previewHdrObj, "RIGHT", 10, 0)
		end
		NMailSendPanel.clearSelBtn:Show()
	end

	RenderPreview = function(st, force)
		if not MailFSM then
			return
		end
		if not st then
			st = MailFSM.GetState()
		end
		if BulkSendRunning() then
			return
		end
		if not force and OpenAllRunning(st) then
			previewDirty = true
			return
		end
		previewDirty = false
		if showIgnored then
			local hidden = (MailFSM and MailFSM.GetHiddenItems and MailFSM.GetHiddenItems()) or {}
			local list = {}
			for i = 1, #hidden do
				local h = hidden[i]
				list[#list + 1] = {
					itemID = h.id,
					name = h.name or tostring(h.id),
					count = 0,
					stacks = 0,
					quality = 1,
					icon = nil,
					isIgnored = true,
				}
			end
			NMailSendPanel.previewItems = list
			RenderSelectionHeader()
			NMailSendPanel.RenderPreviewRows()
			UpdateHeader()
			return
		end

		-- Repartir a mis alts: the plan from the Alts rules; the column POR QUÉ explains each item and the gold hides.
		if sendChoice == "alts" then
			local _, allSummary = MailFSM.BuildSendBatches(nil, nil, true)
			local rules = MailAlts.GetRules()
			local market = MailAlts.GetMarketAlt()
			local scope = MailAlts.GetMarketScope()
			local allowed = {}
			for _, a in ipairs(AccountAlts()) do
				if not a.away then
					allowed[a.name] = true
				end
			end
			local plan, order = MailAlts.BuildPlan(allSummary.items or {}, rules, market, scope, {
				allowed = function(name) return allowed[name] == true end,
			})
			currentPlan, currentPlanOrder = plan, order
			local list = {}
			local altByName = {}
			for _, a in ipairs(AccountAlts()) do
				altByName[a.name] = a
			end
			for i = 1, #order do
				local alt = order[i]
				local items = plan[alt] or {}
				local rec = altByName[alt]
				list[#list + 1] = {
					kind = "group",
					alt = alt,
					class = rec and rec.class or nil,
					label = T("mail_plan_group", alt, #items),
				}
				for j = 1, #items do
					local it = items[j]
					local copy = {}
					for k, v in pairs(it) do
						copy[k] = v
					end
					copy.kind = "item"
					copy.isPlan = true
					copy.stacks = 1
					list[#list + 1] = copy
				end
			end
			-- An alt with rules that cannot receive (another realm or faction) is listed with its reason, never dropped silently.
			for _, a in ipairs(AccountAlts()) do
				if a.away and MailAlts.RuleCount(rules, a.name) > 0 then
					local tag = a.awayReason == "faction" and T("mail_alt_other_faction") or T("mail_alt_other_realm")
					list[#list + 1] = { kind = "group", alt = a.name, class = a.class, label = T("mail_plan_group_away", a.name, tag) }
				end
			end
			NMailSendPanel.previewItems = list
			NMailSendPanel.previewEmptyTxt:SetText(T("mail_plan_empty"))
			RenderSelectionHeader()
			NMailSendPanel.RenderPreviewRows(false)
			UpdateHeader()
			return
		end

		NMailSendPanel.previewEmptyTxt:SetText(T("mail_preview_empty"))
		local expr = NMailSendPanel.searchBox:GetText() or ""
		local isBlank = not Agio.ItemMatch or #Agio.ItemMatch.Parse(expr) == 0
		-- The list shows what the shared item search matches (all sendable items when it is blank): browsing only.
		local _, summary = MailFSM.BuildSendBatches(expr, nil, isBlank)
		local list = {}
		local seen = {}
		for i = 1, #(summary.items or {}) do
			local it = summary.items[i]
			list[#list + 1] = it
			if it.itemID then
				seen[it.itemID] = true
			end
		end
		local locked = (MailFSM and MailFSM.GetBagLockedItems and MailFSM.GetBagLockedItems()) or {}
		local hiddenList = (MailFSM and MailFSM.GetHiddenItems and MailFSM.GetHiddenItems()) or {}
		local hiddenSet = {}
		for i = 1, #hiddenList do
			local h = hiddenList[i]
			if h and h.id then
				hiddenSet[h.id] = true
			end
		end
		local parts = (not isBlank and Agio.ItemMatch) and Agio.ItemMatch.Parse(expr) or nil
		for i = 1, #locked do
			local l = locked[i]
			local id = l.itemID or l.id
			if id and not seen[id] and not hiddenSet[id] then
				local matchOk = isBlank or not parts or not Agio.ItemMatch or Agio.ItemMatch.Matches(l.name or "", parts)
				if matchOk then
					seen[id] = true
					list[#list + 1] = l
				end
			end
		end
		NMailSendPanel.previewItems = list
		-- A selected item is dropped when it is no longer sendable (sent, moved, bound or locked). The search does not
		-- prune it: a manual selection overrides the search, so a tick survives a search that hides its row.
		if SelectionCount() > 0 then
			local everything = summary
			if not isBlank then
				local _, allSummary = MailFSM.BuildSendBatches(nil, nil, true)
				everything = allSummary
			end
			local sendable = {}
			for i = 1, #(everything.items or {}) do
				sendable[everything.items[i].itemID] = true
			end
			for id in pairs(selection) do
				if not sendable[id] then
					selection[id] = nil
				end
			end
		end

		RenderSelectionHeader()
		NMailSendPanel.RenderPreviewRows(false)
		UpdateHeader()
	end

	-- =========================================================================
	-- Recipient autocomplete under the box (2+ letters: alts, friends, recents)
	-- =========================================================================
	local suggestBox = CreateFrame("Frame", nil, f)
	suggestBox:SetFrameStrata("DIALOG")
	suggestBox:SetFrameLevel(f:GetFrameLevel() + 35)
	suggestBox:EnableMouse(true)
	suggestBox:SetClampedToScreen(true)
	suggestBox:SetPoint("TOPLEFT", NMailSendPanel.toInput, "BOTTOMLEFT", 0, -2)
	suggestBox:SetPoint("TOPRIGHT", NMailSendPanel.toInput, "BOTTOMRIGHT", 0, -2)
	Theme.Paint(suggestBox, "popup", { kind = "box" })
	suggestBox:Hide()

	local suggestRows = {}
	local suggestItems = {}
	local suggestIndex = 0
	local chooser = MR and MR.NewPicker() or nil

	local function HideSuggest()
		suggestBox:Hide()
		suggestItems = {}
		suggestIndex = 0
	end

	local function ChooseRecipient(item, source)
		if not (chooser and item) then
			return
		end
		local name = chooser:Choose(item, function(n)
			NMailSendPanel.toInput:SetText(n)
		end)
		if not name then
			return
		end
		HideSuggest()
		Agio.Log("info", "mail", "recipient.pick", "Recipient chosen", { source = source or item.source or "unknown" })
	end

	local function RenderSuggest()
		if not (MR and Contacts) then
			return
		end
		local snap = Contacts.Snapshot()
		local items = MR.Suggest({
			alts = snap.alts,
			friends = snap.friends,
			recents = Contacts.RecentItems(),
		}, NMailSendPanel.toInput:GetText() or "", MR.AUTOCOMPLETE_MAX)
		suggestItems = items
		if #items == 0 then
			HideSuggest()
			return
		end
		if suggestIndex < 1 or suggestIndex > #items then
			suggestIndex = 1
		end
		suggestBox:SetFrameLevel(f:GetFrameLevel() + 35)
		for i = 1, #items do
			local item = items[i]
			local b = suggestRows[i]
			if not b then
				b = CreateFrame("Button", nil, suggestBox) ---@cast b MailSuggestButton
				b:SetHeight(20)
				b:SetPoint("TOPLEFT", suggestBox, "TOPLEFT", 2, -2 - (i - 1) * 20)
				b:SetPoint("TOPRIGHT", suggestBox, "TOPRIGHT", -2, -2 - (i - 1) * 20)
				b._bg = b:CreateTexture(nil, "BACKGROUND")
				b._bg:SetAllPoints()
				b._label = Theme.CreateText(b, "text", 10)
				b._label:SetPoint("LEFT", 6, 0)
				b._label:SetJustifyH("LEFT")
				b:SetScript("OnEnter", function(self)
					Agio.Theme.Color(self._bg, "fill", SelectionColor(0.26))
				end)
				b:SetScript("OnLeave", function(self)
					if self._isSelected == true then
						Agio.Theme.Color(self._bg, "fill", SelectionColor(0.18))
					else
						Agio.Theme.Stripe(self._bg, self._rowIdx % 2 == 0, 0.24, 0.10)
					end
				end)
				suggestRows[i] = b
			end
			b._isSelected = (i == suggestIndex)
			b._rowIdx = i
			if b._isSelected then
				Agio.Theme.Color(b._bg, "fill", SelectionColor(0.18))
			else
				Agio.Theme.Stripe(b._bg, i % 2 == 0, 0.24, 0.10)
			end
			b._label:SetText(item.name)
			b._label:SetTextColor(ClassColor(item.class))
			b:SetScript("OnClick", Guard("recipient.choose", function()
				ChooseRecipient(item, item.source)
			end))
			b:Show()
		end
		for i = #items + 1, #suggestRows do
			suggestRows[i]:Hide()
		end
		suggestBox:SetHeight(#items * 20 + 4)
		suggestBox:Show()
	end

	local function MoveSuggest(step)
		if not suggestBox:IsShown() or #suggestItems == 0 then
			return
		end
		suggestIndex = math.max(1, math.min(#suggestItems, suggestIndex + step))
		RenderSuggest()
	end

	-- =========================================================================
	-- Contacts picker: embedded in the Envío aside below the recipient row (no separate Contactos section)
	-- =========================================================================
	local function GoTo(id)
		f:SetSection(id)
	end

	local function HideContactsPicker()
		if not contactsShown then
			return
		end
		contactsShown = false
		NMailAside.SetContactsShown(false, 0)
	end

	local NMailContactPopover = Agio.UI.MailContactPopover.Create({
		CharacterInfo = CharacterInfo,
		ChooseRecipient = ChooseRecipient,
		ClassColor = ClassColor,
		Contacts = Contacts,
		Guard = Guard,
		MR = MR,
		SCROLLBAR_W = SCROLLBAR_W,
		SelectionColor = SelectionColor,
		SetFavoriteStar = SetFavoriteStar,
		OnChosen = function()
			HideContactsPicker()
		end,
		ShowSend = function()
			GoTo("send")
		end,
		OnHeightChanged = function(height)
			if contactsShown then
				NMailAside.SetContactsShown(true, height)
			end
		end,
		T = T,
		Theme = Theme,
		host = NMailAside.contactsHost,
	})

	-- Opens the picker: the social list is read again and the show-hidden eye starts off.
	local function OpenContacts()
		if not (Contacts and MR) then
			return
		end
		local t0 = Now()
		Contacts.RequestSocial()
		Contacts.ReadSocial()
		HideSuggest()
		NMailContactPopover.popScroll = 0
		NMailContactPopover.showHidden = false
		contactsShown = true
		NMailContactPopover.BuildPicker()
		NMailContactPopover.RenderPopover()
		NMailAside.SetContactsShown(true, NMailContactPopover.Height())
		Agio.Log("debug", "mail", "contacts.open", "Contacts picker opened", { rows = #NMailContactPopover.picker:Rows() }, (Now() - t0) * 1000)
	end

	local function ToggleContacts()
		if contactsShown then
			HideContactsPicker()
		else
			OpenContacts()
		end
	end
	MailPanel.ToggleContacts = ToggleContacts

	local function OnSocialChanged()
		if contactsShown then
			NMailContactPopover.BuildPicker()
			NMailContactPopover.RenderPopover()
			NMailAside.SetContactsShown(true, NMailContactPopover.Height())
		end
	end
	MailPanel.OnSocialChanged = OnSocialChanged

	-- Shows the chosen section's frame and draws it. The shell's navigation and header are set by SetSection (GoTo).
	ShowSection = function(id)
		activeSection = id
		for key, host in pairs(sectionHosts) do
			host:SetShown(key == id)
		end
		if id ~= "send" then
			HideContactsPicker()
		end
		NMailAside.Show(id)
		if id == "alts" then
			if RefreshAlts then
				RefreshAlts()
			end
		end
		if refreshUI then
			refreshUI()
		end
		Agio.Theme.Text.OnContainerShown(sectionHosts[id])
		Agio.Theme.Text.OnContainerShown(f)
	end

	-- The Contactos button of the recipient row shows or hides the embedded contacts picker.
	NMailSendPanel.contactosBtn:SetScript("OnClick", Guard("contacts.toggle", function()
		if activeSection ~= "send" then
			GoTo("send")
		end
		ToggleContacts()
	end))

	ShowSection("open")

	local function HideTooltip()
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end

	-- The native button (the WoW mailbox) names its action in a tooltip.
	f.nativeButton:HookScript("OnEnter", function(self)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(self, "ANCHOR_BOTTOM")
			tip:SetText(T("mail_native_tip"))
			tip:Show()
		end
	end)
	f.nativeButton:HookScript("OnLeave", HideTooltip)

	-- Buzón views: Entrada and Historial (N) switch beside the shared search box.
	SetBoxView = function(view)
		local nextView = (view == "hist") and "hist" or "in"
		if nextView ~= boxView then
			historyOpen = nil
		end
		boxView = nextView
		NMailInboxPanel.boxView = boxView
		NMailInboxPanel.SetSegmentView(boxView)
		if boxView == "hist" and reader.key then
			CloseReader("history")
		end
		NMailInboxPanel.inboxBox:SetShown(boxView == "in" and not (reader.key ~= nil))
		NMailReaderPanel.readerBox:SetShown(boxView == "in" and reader.key ~= nil)
		if boxView ~= "hist" then
			NMailHistoryReader.SetEntry(nil)
			NMailInboxPanel.histBox:Hide()
			NMailInboxPanel.histNote:Hide()
		end
		NMailInboxPanel.inboxOffset = 0
		NMailInboxPanel.histOffset = 0
		if refreshUI then
			refreshUI()
		end
		Agio.Theme.Text.OnContainerShown(sectionHosts.open)
	end
	NMailInboxPanel.viewInBtn:SetScript("OnClick", Guard("inbox.viewIn", function()
		SetBoxView("in")
	end))
	NMailInboxPanel.viewHistBtn:SetScript("OnClick", Guard("inbox.viewHist", function()
		SetBoxView("hist")
	end))

	-- The Buzón search: its text filters both views at once (session state, no preference). A search takes nothing.
	NMailInboxPanel.searchBox:HookScript("OnTextChanged", Guard("search.text", function()
		NMailInboxPanel.inboxOffset = 0
		NMailInboxPanel.histOffset = 0
		if refreshUI then
			refreshUI()
		end
	end))
	NMailInboxPanel.histViewport:SetScript("OnMouseWheel", function(_, delta)
		NMailInboxPanel.histOffset = NMailInboxPanel.histOffset - (delta or 0) * 3
		RenderHistoryRows()
	end)
	NMailInboxPanel.histViewport:SetScript("OnSizeChanged", Guard("layout.history", function()
		Theme.Window.Resized(NMailInboxPanel.histViewport, "mail.history", RenderHistoryRows)
	end))
	-- =========================================================================
	-- Sending: one mode select (Enviar lo marcado / Enviar todo / Repartir a mis alts) and one Enviar
	-- =========================================================================
	-- What the one Enviar sends, decided from the window state (the same answer the button's tooltip gives):
	--   "items_money" / "items": a manual selection, a non-blank search, or all; the gold rides on batch 1;
	--   "money": nothing to pick, a total > 0 -> one mail with the money only;
	--   "alts": the plan from the Alts rules;
	--   "none": nothing to send.
	---@return string mode
	local function SendMode()
		if sendChoice == "alts" then
			return "alts"
		end
		local copper = ReadMoneyCopper()
		local search = NMailSendPanel.searchBox:GetText() or ""
		local hasSearch = Agio.ItemMatch and #Agio.ItemMatch.Parse(search) > 0
		if sendChoice == "all" or SelectionCount() > 0 or hasSearch then
			return (sendChoice ~= "alts") and ((copper > 0) and "items_money" or "items") or "items"
		end
		if copper > 0 then
			return "money"
		end
		return "none"
	end

	local function TrimDest(value)
		return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
	end

	-- The mail address of an account alt ("Name" on this realm, "Name-Realm" on another). Nil when the core gives none: the
	-- alt is refused. The bare name is never used, because a cross-realm alt would be mailed to the wrong realm.
	local function AltAddress(alt)
		local rec = alt and alt.record or nil
		if not rec or not Agio.Characters or type(Agio.Characters.MailTarget) ~= "function" then
			Agio.Log("warn", "mail", "panel.alt.address", "No mail address for an account alt: the alt is refused", {
				hasRecord = rec ~= nil,
			})
			return nil
		end
		local ok, addr = pcall(Agio.Characters.MailTarget, rec)
		if not ok then
			Agio.Log("warn", "mail", "panel.alt.addressFailed", "Mail address of an account alt failed: the alt is refused", {
				error = tostring(addr),
			})
			return nil
		end
		if type(addr) ~= "string" or addr == "" then
			Agio.Log("warn", "mail", "panel.alt.address", "No mail address for an account alt: the alt is refused", {
				hasRecord = true,
			})
			return nil
		end
		return addr
	end

	-- The one send door of the window. MailFSM.Send runs every guard once and picks the route (the items with the gold on
	-- batch 1, or the gold alone); the window only shows the notice of a refusal.
	---@param request table MailSendRequest fields without the subject
	---@return boolean ok
	---@return string|nil reason
	---@return string|nil kind "bulk" or "money" when ok
	local function SendThrough(request)
		request.subject = T("mail_default_subject")
		local ok, reason, kind = MailFSM.Send(request)
		if not ok then
			Notice(SEND_NOTICE[reason] or "mail_notice_nothing")
			return false, reason
		end
		HideSuggest()
		return true, nil, kind
	end

	local function SendPlanThrough(entries)
		local ok, reason = MailFSM.SendPlan({
			dests = entries,
			subject = T("mail_default_subject"),
			alts = AccountAlts(),
		})
		if not ok then
			Notice(SEND_NOTICE[reason] or "mail_notice_no_plan")
			return false, reason
		end
		HideSuggest()
		return true, nil
	end

	local function BuildAltPlan()
		local skipped = {}
		local _, allSummary = MailFSM.BuildSendBatches(nil, nil, true, skipped)
		local rules = MailAlts.GetRules()
		local market = MailAlts.GetMarketAlt()
		local scope = MailAlts.GetMarketScope()
		local allowed, altByName = {}, {}
		for _, a in ipairs(AccountAlts()) do
			altByName[a.name] = a
			if not a.away then
				allowed[a.name] = true
			end
		end
		local plan, order, report = MailAlts.PlanReport(allSummary.items or {}, rules, market, scope, {
			allowed = function(name) return allowed[name] == true end,
			skipped = skipped,
		})
		return plan, order, altByName, report
	end

	-- The plan that Repartir a mis alts is about to send: one info record with the counts (no names, no realms), and one
	-- warn for each alt that has rules and is refused (its position in the account list and the reason).
	local function LogPlanBuilt(report, order)
		Agio.Log("info", "mail", "plan.built", "Share-out plan built for sending", {
			bagItems = report.bagItems,
			planned = report.planned,
			destinations = #order,
			rerouted = report.rerouted,
			byKind = report.byKind,
			positions = report.positions,
			unplanned = report.unplanned,
		})
	end

	local function SendPlanNow()
		local plan, order, altByName, report = BuildAltPlan()
		LogPlanBuilt(report, order)
		local rules = MailAlts.GetRules()
		local accountAlts = AccountAlts()
		local positionOf = {}
		for i, a in ipairs(accountAlts) do
			positionOf[a.name] = i
			if a.away and MailAlts.RuleCount(rules, a.name) > 0 then
				Agio.Log("warn", "mail", "plan.altRefused", "An account alt with rules is refused: the plan sends it nothing", {
					position = i,
					reason = a.awayReason or "realm",
					rules = MailAlts.RuleCount(rules, a.name),
				})
			end
		end
		if MailAlts.PlanCount(plan) == 0 then
			Notice("mail_notice_no_plan")
			return
		end
		-- An alt that cannot receive (refused address) is left out and logged; the rest of the plan still goes, and the player is told.
		local entries, refused = MailAlts.SendEntries(plan, order, function(alt)
			local rec = altByName[alt]
			if not rec or rec.away then
				return nil
			end
			local dest = AltAddress(rec)
			if not dest then
				Agio.Log("warn", "mail", "plan.altRefused", "An account alt the plan targets is refused: it has no mail address", {
					position = positionOf[alt],
					reason = "no_address",
					rules = MailAlts.RuleCount(rules, alt),
				})
			end
			return dest
		end)
		if #refused > 0 then
			Notice("mail_notice_no_dest")
		end
		local ok = SendPlanThrough(entries)
		lastSendKind = ok and "plan" or nil
	end

	local function SendSingleNow()
		local dest = TrimDest(NMailSendPanel.toInput:GetText() or "")
		if dest == "" then
			Notice("mail_notice_no_dest")
			return
		end
		if MR and type(MR.IsSelfRecipient) == "function" and MR.IsSelfRecipient(dest) then
			Notice("mail_notice_self")
			return
		end
		local all = sendChoice == "all"
		local search = NMailSendPanel.searchBox:GetText() or ""
		local hasSearch = Agio.ItemMatch and #Agio.ItemMatch.Parse(search) > 0
		local selection = SelectionCopy()
		local useSelection = (not all) and SelectionCount() > 0
		local pattern = (not all and not useSelection and hasSearch) and search or nil
		local money = ReadMoneyCopper()
		local batches
		if all then
			batches = MailFSM.BuildSendBatches(nil, nil, true)
		elseif useSelection then
			batches = MailFSM.BuildSendBatches(nil, selection)
		elseif pattern then
			batches = MailFSM.BuildSendBatches(pattern, nil)
		else
			batches = {}
		end
		if #batches == 0 then
			if money <= 0 then
				Notice((all or pattern) and "mail_notice_no_items" or "mail_notice_nothing")
				return
			end
		end
		if money > 0 then
			local k = MailFSM and MailFSM._api and MailFSM._api.GetSendMailPrice and MailFSM._api.GetSendMailPrice()
			local postage = Int(k)
			if postage <= 0 then
				postage = POSTAGE_FALLBACK_COPPER
			end
			local count = math.max(1, #batches)
			if money + postage * count > ClientMoney() then
				Notice("mail_notice_funds")
				return
			end
		end
		local ok, _, kind = SendThrough({
			dest = dest,
			pattern = pattern,
			selection = useSelection and selection or nil,
			all = all,
			money = money,
			alts = AccountAlts(),
		})
		lastSendKind = ok and kind or nil
	end

	-- The one Enviar button.
	local function Enviar()
		-- The same busy test Send and SendPlan refuse on (MailFSM.IsBusy), so the button never starts a send the FSM would refuse.
		if not MailFSM or MailFSM.IsBusy() then
			return
		end
		if sendChoice == "alts" then
			SendPlanNow()
		else
			SendSingleNow()
		end
	end

	-- Mode select: updates the state, the aside, the gold field visibility and the list/plan.
	SetSendChoice = function(mode)
		if mode ~= "sel" and mode ~= "all" and mode ~= "alts" then
			mode = "sel"
		end
		if mode == "alts" then
			HideContactsPicker()
		end
		sendChoice = mode
		-- Choosing what to send leaves the ignored view: its rows must never look like the items to send (#280).
		if showIgnored then
			showIgnored = false
			NMailSendPanel.previewOffset = 0
		end
		if NMailSendPanel.sendModePicker then
			NMailSendPanel.sendModePicker:SetValue(mode)
		end
		if NMailSendPanel.goldInput then
			NMailSendPanel.goldInput:SetShown(mode ~= "alts")
		end
		NMailAside.SetSendMode(mode, MailAlts.GetMarketAlt())
		RenderPreview(nil, true)
		UpdateHeader()
	end

	-- Hover tooltip of Enviar: what the click will do now.
	local SEND_TIP = {
		items = "mail_send_tip_items",
		items_money = "mail_send_tip_items_money",
		money = "mail_send_tip_money",
		alts = "mail_send_tip_alts",
		none = "mail_notice_nothing",
	}
	local function ShowSendTip(owner)
		local tip = _G.GameTooltip
		if not tip or type(tip.SetOwner) ~= "function" then
			return
		end
		tip:SetOwner(owner, "ANCHOR_TOP")
		tip:SetText(T(SEND_TIP[SendMode()]))
		tip:Show()
	end

	-- =========================================================================
	-- Wiring
	-- =========================================================================
	-- The send lock: while the FSM is busy (a send, an Open All pass or a take queue), Enviar, every item row and the Limpiar link look disabled and do nothing
	-- (MailFSM.Send refuses while busy). Re-run on every FSM change, so the look follows the send.
	local function RenderSendLock()
		local frozen = BulkSendRunning()
		SetEnabledLook(NMailSendPanel.sendBtn, not frozen)
		if NMailSendPanel.sendModePicker then
			-- MinimalPicker is a plain Button with SetEnabled from the client.
			if type(NMailSendPanel.sendModePicker.SetEnabled) == "function" then
				NMailSendPanel.sendModePicker:SetEnabled(not frozen)
			end
		end
		SetEnabledLook(NMailSendPanel.clearSelBtn, not frozen)
		for _, row in ipairs(NMailSendPanel.previewRows) do
			SetEnabledLook(row, not frozen and not row._bagLocked)
		end
	end

	local function FlushOpenRender(st)
		pendingOpenRender = false
		if not st and MailFSM then
			st = MailFSM.GetState()
		end
		RenderInbox(st)
		if previewDirty and not OpenAllRunning(st) then
			RenderPreview(st)
		end
		RenderReaderActions(st)
		RenderSendLock()
	end

	-- Coalesces MailPanel redraws while OpenAll is active (at most once per 50 ms when C_Timer is present) so multiple
	-- FSM/inbox notifications in the same frame do not re-render 5-6 times per attachment. When C_Timer is absent
	-- (offline tests), renders immediately while still deferring bag-preview scans until OpenAll returns to IDLE.
	ScheduleOpenRender = function(st)
		previewDirty = true
		pendingOpenRender = true
		local timer = _G.C_Timer
		if timer and type(timer.After) == "function" then
			if not openRenderTimerArmed then
				openRenderTimerArmed = true
				timer.After(0.05, function()
					openRenderTimerArmed = false
					if not pendingOpenRender or not (mainFrame and mainFrame:IsShown()) then
						pendingOpenRender = false
						return
					end
					FlushOpenRender(MailFSM and MailFSM.GetState() or nil)
				end)
			end
			return
		end
		FlushOpenRender(st)
	end

	RefreshAlts = function()
		if not NMailAltsPanel then
			return
		end
		local alts = AccountAlts()
		local rules = MailAlts.GetRules()
		local market = MailAlts.GetMarketAlt()
		local scope = MailAlts.GetMarketScope()
		local exists = false
		for _, a in ipairs(alts) do
			if a.name == altSel then
				exists = true
				break
			end
		end
		if not exists then
			altSel = market
			if not altSel then
				for _, a in ipairs(alts) do
					if not a.away then
						altSel = a.name
						break
					end
				end
			end
			if not altSel and alts[1] then
				altSel = alts[1].name
			end
		end
		local bagItems = {}
		if MailFSM then
			local _, sum = MailFSM.BuildSendBatches(nil, nil, true)
			bagItems = sum.items or {}
		end
		local view = {
			alts = {}, selected = altSel, scope = scope, addQuery = altQuery,
			rules = {}, suggestions = {}, choices = {}, planCount = 0,
		}
		local selectedAlt = nil
		for _, a in ipairs(alts) do
			local rec = a.record or {}
			local classLabel = (_G.LOCALIZED_CLASS_NAMES_MALE and a.class and _G.LOCALIZED_CLASS_NAMES_MALE[a.class]) or a.class
			local entry = {
				name = a.name,
				class = a.class,
				classLabel = classLabel,
				level = a.level,
				profession = MailAlts.ProfessionNameOf(rec),
				away = a.away,
				awayReason = a.awayReason,
				ruleCount = a.away and 0 or MailAlts.RuleCount(rules, a.name),
				isMarket = market == a.name,
				record = rec,
			}
			view.alts[#view.alts + 1] = entry
			if a.name == altSel then
				selectedAlt = entry
			end
		end
		view.alt = selectedAlt
		if selectedAlt and not selectedAlt.away then
			local altName = type(altSel) == "string" and altSel or tostring(selectedAlt.name or "")
			for _, r in ipairs(MailAlts.RulesFor(rules, altName)) do
				view.rules[#view.rules + 1] = {
					kind = r.kind,
					v = r.v,
					name = r.kind == "item" and MailAlts.ItemName(r.v) or nil,
				}
			end
			for _, s in ipairs(MailAlts.Suggestions(altName, selectedAlt.record)) do
				local copy = { kind = s.kind, v = s.v, n = s.n, why = s.why, whyKind = s.whyKind, profession = s.profession }
				if s.kind == "item" then
					copy.name = MailAlts.ItemName(s.v, MailAlts.LearnedName(s.v))
				end
				view.suggestions[#view.suggestions + 1] = copy
			end
			if altQuery ~= "" then
				for _, c in ipairs(MailAlts.AddChoices(altName, altQuery, { rules = rules, bag = bagItems })) do
					view.choices[#view.choices + 1] = { kind = c.kind, v = c.v, name = c.name }
				end
			end
			local allowed = {}
			for _, a in ipairs(alts) do
				if not a.away then
					allowed[a.name] = true
				end
			end
			local plan = MailAlts.BuildPlan(bagItems, rules, market, scope, {
				allowed = function(name) return allowed[name] == true end,
			})
			view.planCount = #(plan[altSel] or {})
		end
		currentAltsView = view
		NMailAltsPanel.Render(view)
		if activeSection == "alts" then
			UpdateHeader()
		end
	end

	altsCallbacks.SelectAlt = function(name)
		altSel = name
		altQuery = ""
		RefreshAlts()
	end
	altsCallbacks.ToggleMarketAlt = function(name)
		if not name then
			return
		end
		local on = MailAlts.ToggleMarketAlt(name)
		Agio.Kit.Notify(on and T("mail_alt_market_on", name) or T("mail_alt_market_off"), "info")
		NMailAside.SetSendMode(sendChoice, MailAlts.GetMarketAlt())
		RefreshAlts()
		if sendChoice == "alts" then
			RenderPreview(nil, true)
		end
	end
	altsCallbacks.SetScope = function(scope)
		MailAlts.SetMarketScope(scope)
		RefreshAlts()
		if sendChoice == "alts" then
			RenderPreview(nil, true)
		end
	end
	altsCallbacks.RemoveRule = function(kind, v)
		if not altSel then
			return
		end
		MailAlts.RemoveRule(altSel, kind, v)
		RefreshAlts()
		if sendChoice == "alts" then
			RenderPreview(nil, true)
		end
	end
	altsCallbacks.AddRule = function(kind, v)
		if not altSel then
			return
		end
		local rule = MailAlts.AddRule(altSel, kind, v)
		if rule then
			altQuery = ""
			RefreshAlts()
			if sendChoice == "alts" then
				RenderPreview(nil, true)
			end
		end
	end
	altsCallbacks.AddQuery = function(text)
		altQuery = tostring(text or "")
		RefreshAlts()
	end
	altsCallbacks.SuggestionAdd = function(kind, v)
		if not altSel then
			return
		end
		local rule = MailAlts.AddRule(altSel, kind, v)
		if rule then
			Agio.Kit.Notify(T("mail_alt_rule_added"), "success")
			RefreshAlts()
			if sendChoice == "alts" then
				RenderPreview(nil, true)
			end
		end
	end
	altsCallbacks.SuggestionIgnore = function(kind, v)
		if not altSel then
			return
		end
		MailAlts.IgnoreSuggestion(altSel, kind, v)
		RefreshAlts()
	end
	altsCallbacks.SendNow = function(name)
		if name then
			altSel = name
		end
		GoTo("send")
		SetSendChoice("alts")
		RefreshAlts()
	end

	refreshUI = function(st)
		if not st and MailFSM then
			st = MailFSM.GetState()
		end
		RenderInbox(st)
		RenderPreview(st)
		RenderReaderActions(st)
		RenderSendLock()
		NMailAside.RenderWallet(ClientMoney())
		if activeSection == "alts" then
			RefreshAlts()
		end
		UpdateHeader()
	end

	if MailFSM then
		MailFSM.SetCallback(function(st)
			if mainFrame and mainFrame:IsShown() then
				-- The recipient may have changed during a send: the selection is checked now that it has ended.
				if recipientHeld and not BulkSendRunning() then
					ReconcileRecipient()
				end
				if OpenAllRunning(st) then
					ScheduleOpenRender(st)
					return
				end
				pendingOpenRender = false
				RenderInbox(st)
				RenderPreview(st)
				RenderReaderActions(st)
				RenderSendLock()
			end
		end)
		-- The send-done report of the FSM: the gold field clears only on a success that carried the gold; the manual
		-- selection clears after the last batch of a bulk send that succeeded.
		MailFSM.SetSendDoneCallback(function(info)
			if type(info) ~= "table" then
				return
			end
			local success = info.success == true
			if success and info.carriedMoney == true then
				ClearMoney()
			end
			if success and info.lastBatch == true and lastSendKind == "bulk" then
				ResetSelection()
			end
			if not success or info.lastBatch == true then
				lastSendKind = nil
			end
		end)
		-- One warning toast per run that skipped mails for lack of bag room (the FSM calls it once, when the run ends).
		MailFSM.SetBagsFullCallback(function()
			Agio.Kit.Notify(T("mail_toast_bags_full"), "warn")
		end)
		-- One warning toast per mail skipped after repeated client database errors.
		MailFSM.SetDatabaseErrorCallback(function()
			Agio.Kit.Notify(T("mail_toast_db_error_skipped"), "warn")
		end)
		-- The end of an Open All pass while the server still holds mails the inbox does not show: the player is told how
		-- many are left and presses Refrescar for them.
		MailFSM.SetOpenAllNoticeCallback(function(info)
			if info.reason == "more_left" then
				local left = Int(info.total) - Int(info.visible)
				Agio.Kit.Notify(T(left == 1 and "mail_toast_more_left_one" or "mail_toast_more_left_many", left), "info")
			end
		end)
	end

	-- The only door to CheckInbox of this addon: the player's click. A refusal says why in a toast (the closed mailbox shows
	-- nothing, the button is not reachable then).
	NMailInboxPanel.refreshBtn:SetScript("OnClick", Guard("inbox.refresh", function()
		local fsm = Fsm()
		if not fsm then
			return
		end
		local ok, reason = fsm.RefreshInbox()
		if not ok and reason == "busy" then
			Agio.Kit.Notify(T("mail_refresh_wait"), "info")
		elseif not ok and reason == "cooldown" then
			Agio.Kit.Notify(T("mail_refresh_cooldown", Int(fsm.GetRefreshState().secondsLeft)), "info")
		end
		SyncRefreshButton()
	end))
	NMailInboxPanel.openAllBtn:SetScript("OnClick", Guard("openall.all", function()
		if MailFSM then
			MailFSM.StartOpenAll("all")
		end
	end))
	NMailInboxPanel.openGoldBtn:SetScript("OnClick", Guard("openall.gold", function()
		if MailFSM then
			MailFSM.StartOpenAll("gold")
		end
	end))
	NMailInboxPanel.stopBtn:SetScript("OnClick", Guard("stop", function()
		if not MailFSM then
			return
		end
		MailFSM.StopByUser()
	end))

	if NMailSendPanel.toggleIgnoredBtn then
		NMailSendPanel.toggleIgnoredBtn:SetScript("OnClick", Guard("ignored.toggle", function()
			if BulkSendRunning() then
				return
			end
			showIgnored = not showIgnored
			NMailSendPanel.previewOffset = 0
			RenderPreview(nil, true)
		end))
		NMailSendPanel.toggleIgnoredBtn:HookScript("OnEnter", function(self)
			local tip = _G.GameTooltip
			if tip and type(tip.SetOwner) == "function" and self._tooltip then
				tip:SetOwner(self, "ANCHOR_TOP")
				tip:SetText(self._tooltip)
				tip:Show()
			end
		end)
		NMailSendPanel.toggleIgnoredBtn:HookScript("OnLeave", HideTooltip)
	end

	NMailSendPanel.sendBtn:SetScript("OnClick", Guard("send", function()
		Enviar()
	end))
	-- HookScript, not SetScript: the theme already hooks the hover look of its buttons.
	NMailSendPanel.sendBtn:HookScript("OnEnter", function(self)
		ShowSendTip(self)
	end)
	NMailSendPanel.sendBtn:HookScript("OnLeave", HideTooltip)
	NMailSendPanel.OnSendMode = function(id)
		SetSendChoice(id)
	end
	NMailSendPanel.searchBox:HookScript("OnTextChanged", function()
		RenderPreview(nil, true)
	end)

	-- Typing clamps the gold field at once: it never shows more than the money the character can send (the cap the
	-- MAIL_SHOW and PLAYER_MONEY events set). The field is emptied only when the window closes (see its OnHide).
	for _, box in ipairs({ NMailSendPanel.goldInput.gold, NMailSendPanel.goldInput.silver, NMailSendPanel.goldInput.copper }) do
		box:HookScript("OnTextChanged", Guard("gold.clamp", function(_, userInput)
			if userInput and NMailSendPanel.goldInput:GetCopper() > moneyCap then
				NMailSendPanel.goldInput:SetCopper(moneyCap)
			end
		end))
	end

	NMailSendPanel.toInput:HookScript("OnTextChanged", function(_, userInput)
		-- A new recipient starts a new selection (never during a bulk send: see ReconcileRecipient).
		if ReconcileRecipient() then
			RenderPreview(nil, true)
		end
		if userInput then
			suggestIndex = 0
			RenderSuggest()
		else
			HideSuggest()
		end
	end)
	NMailSendPanel.toInput:SetScript("OnTabPressed", function()
		if suggestBox:IsShown() and #suggestItems > 0 then
			ChooseRecipient(suggestItems[suggestIndex > 0 and suggestIndex or 1], "tab")
		end
	end)
	NMailSendPanel.toInput:SetScript("OnEnterPressed", function(self)
		if suggestBox:IsShown() and #suggestItems > 0 then
			ChooseRecipient(suggestItems[suggestIndex > 0 and suggestIndex or 1], "enter")
		else
			self:ClearFocus()
		end
	end)
	NMailSendPanel.toInput:SetScript("OnArrowPressed", function(_, key)
		if key == "DOWN" then
			MoveSuggest(1)
		elseif key == "UP" then
			MoveSuggest(-1)
		end
	end)
	NMailSendPanel.toInput:SetScript("OnEscapePressed", function(self)
		HideSuggest()
		self:ClearFocus()
	end)

	-- Labels and buttons that carry measured text re-fit when the text scale changes.
	Theme.OnFontsChanged(function()
		FitButton(NMailSendPanel.sendBtn, 88)
		RenderSelectionHeader()
		NMailInboxPanel.LayoutActionButtons()
		NMailReaderPanel.LayoutReaderActions()
	end)

	-- The accent of the progress strip, the preview rows and the recipient suggestions is read at each paint: a palette
	-- change paints them again, so the open window takes the new accent at once.
	Theme.OnChange(function()
		RenderStatus()
		NMailSendPanel.RenderPreviewRows()
		if suggestBox and suggestBox:IsShown() then
			RenderSuggest()
		end
		NMailInboxPanel.LayoutTopRow()
		if activeSection == "alts" then
			RefreshAlts()
		end
	end)

	-- Every close of the window ends the mailbox session: the panel's own close, the native close of the Blizzard mailbox
	-- (it hides this window too) and MAIL_CLOSED. A running Open All stops at once.
	f:HookScript("OnHide", Guard("window.hide", function()
		pendingOpenRender = false
		if MailFSM then
			MailFSM.StopOpenAllOnClose()
		end
		ClearMoney()
		HideContactsPicker()
		HideSuggest()
		HideTooltip()
		CloseReader("window_closed")
		historyOpen = nil
		NMailHistoryReader.SetEntry(nil)
		if Contacts then
			Contacts.SetListener(nil)
		end
		if not userSwitchedToBlizz then
			RestoreBlizzardMail()
		end
	end))

	f:HookScript("OnShow", Guard("window.show", function()
		NMailInboxPanel.LayoutActionButtons()
		if refreshUI then
			refreshUI()
		end
	end))

	Agio.Theme.Window.RegisterEscClose(f)

	FitButton(NMailSendPanel.sendBtn, 88)
	NMailAside.SetSendMode("sel", MailAlts.GetMarketAlt())
	if NMailSendPanel.sendModePicker then
		NMailSendPanel.sendModePicker:SetValue("sel")
	end
	RefreshAlts()

	controller = {
		OpenReader = OpenReader,
		CloseReader = CloseReader,
		ReaderAction = ReaderAct,
		ToggleItem = ToggleItem,
		ClearSelection = ClearSelection,
		Selection = SelectionCopy,
		SetMoneyCopper = function(copper)
			NMailSendPanel.goldInput:SetCopper(math.min(copper, moneyCap))
		end,
		-- The one Enviar: the route it takes now, and the route itself.
		Send = Enviar,
		SendMode = SendMode,
		SetSendMode = SetSendChoice,
		SetSendChoice = SetSendChoice,
		GetSendChoice = function() return sendChoice end,
		SetBoxView = SetBoxView,
		GetBoxView = function() return boxView end,
		RefreshAlts = RefreshAlts,
		AltsView = function() return currentAltsView end,
		OpenAlts = function() GoTo("alts") end,
		Plan = function() return currentPlan, currentPlanOrder end,
		OnInboxUpdate = OnInboxUpdate,
		IsReadPending = function()
			return readPending
		end,
		Reader = function()
			return reader.mail, reader.index
		end,
		Refresh = function()
			if refreshUI then
				refreshUI()
			end
		end,
		Frame = function()
			return mainFrame
		end,
		-- Frames the tests drive and read (the click handlers are the ones the buttons run).
		Widgets = {
			readerBox = NMailReaderPanel.readerBox, inboxBox = NMailInboxPanel.inboxBox, bodyTxt = NMailReaderPanel.bodyTxt, rdSubject = NMailReaderPanel.rdSubject, rdMoney = NMailReaderPanel.rdMoney,
			takeAllBtn = NMailReaderPanel.takeAllBtn, deleteBtn = NMailReaderPanel.deleteBtn,
			openAllBtn = NMailInboxPanel.openAllBtn, openGoldBtn = NMailInboxPanel.openGoldBtn, stopBtn = NMailInboxPanel.stopBtn,
			statusTxt = NMailInboxPanel.statusTxt, statusFill = NMailInboxPanel.statusFill, sendBtn = NMailSendPanel.sendBtn, goldInput = NMailSendPanel.goldInput,
			bottomBar = NMailSendPanel.bottomBar,
			toInput = NMailSendPanel.toInput, sendSearchBox = NMailSendPanel.searchBox, searchBox = NMailInboxPanel.searchBox,
			selCountTxt = NMailSendPanel.selCountTxt, clearSelBtn = NMailSendPanel.clearSelBtn,
			sendModePicker = NMailSendPanel.sendModePicker, previewHdrWhy = NMailSendPanel.previewHdrWhy,
			previewTblHdr = NMailSendPanel.previewTblHdr, sendSearchRow = NMailSendPanel.searchRow,
			asideContactsHost = NMailAside.contactsHost,
			viewInBtn = NMailInboxPanel.viewInBtn, viewHistBtn = NMailInboxPanel.viewHistBtn, refreshBtn = NMailInboxPanel.refreshBtn,
			histBox = NMailInboxPanel.histBox, histNote = NMailInboxPanel.histNote, histRows = NMailInboxPanel.histRows,
			histReaderBox = NMailHistoryReader.readerBox, histBackBtn = NMailHistoryReader.backBtn,
			histFromTxt = NMailHistoryReader.fromTxt, histSubjectTxt = NMailHistoryReader.subjectTxt,
			histMetaTxt = NMailHistoryReader.metaTxt, histGotTxt = NMailHistoryReader.gotTxt,
			histBodyTxt = NMailHistoryReader.bodyTxt,
			statusWrap = NMailInboxPanel.statusWrap, contactosBtn = NMailSendPanel.contactosBtn,
			contactPanel = NMailContactPopover.panel, contactCountTxt = NMailContactPopover.countTxt,
			contactShowHidden = NMailContactPopover.showHiddenBtn,
			sendHeadEye = NMailSendPanel.toggleIgnoredBtn,
			altsPanel = NMailAltsPanel.panel, altsListBox = NMailAltsPanel.listBox, altsAltRows = NMailAltsPanel.altRows,
			altsNameTxt = NMailAltsPanel.nameTxt, altsInfoTxt = NMailAltsPanel.infoTxt,
			marketAltBtn = NMailAltsPanel.marketBtn, marketScopePicker = NMailAltsPanel.marketScopePicker,
			altsRuleRows = NMailAltsPanel.ruleRows, altsAddBox = NMailAltsPanel.addBox,
			altsDropRows = NMailAltsPanel.dropRows, altsSugRows = NMailAltsPanel.sugRows,
			altsFooterTxt = NMailAltsPanel.footerTxt, altsSendNowBtn = NMailAltsPanel.sendNowBtn,
			altsAwayTxt = NMailAltsPanel.awayTxt,
			asideTitle = NMailAside.title, asideNote = NMailAside.note, asideEmpty = NMailAside.empty,
			asideCards = NMailAside.cards, asideWalletTxt = NMailAside.walletVal,
			asideOpenHost = NMailAside.openHost, asideSendHost = NMailAside.sendHost, attachBtns = NMailReaderPanel.attachBtns, backBtn = NMailReaderPanel.backBtn,
			asideAltsBody = NMailAside.altsBody, asideEditRulesBtn = NMailAside.editRulesBtn,
			headerTitle = f.titleText, sectionTitle = f.headerTitle, headerSub = f.headerSub,
			headerCloseBtn = f.closeButton, headerNativeBtn = f.nativeButton,
		},
		InboxRows = function()
			return NMailInboxPanel.inboxRows
		end,
		HistoryRows = function()
			return NMailInboxPanel.histRows
		end,
		PreviewRows = function()
			return NMailSendPanel.previewRows
		end,
	}
	MailPanel.Controller = controller
	MailPanel._renderPreview = RenderPreview

	-- The guided tour (UI/Tours/Mail.lua) lights these frames, one zone at a time, from the top of each section. It only reads
	-- them: a zone is skipped while none of its frames is on screen.
	f.tourParts = {
		collect = { NMailInboxPanel.openAllBtn, NMailInboxPanel.openGoldBtn, NMailInboxPanel.stopBtn },
		filters = { NMailInboxPanel.viewInBtn, NMailInboxPanel.viewHistBtn, NMailInboxPanel.histBox, NMailInboxPanel.searchBox },
		list = { NMailReaderPanel.readerBox, NMailInboxPanel.inboxBox },
		expiring = { NMailAside.title, NMailAside.note },
		sendItems = { NMailSendPanel.searchBox, NMailSendPanel.previewBox },
		sendMode = { NMailSendPanel.sendModePicker },
		sendGo = { NMailSendPanel.goldInput, NMailSendPanel.sendBtn },
		recipient = { NMailSendPanel.toInput, NMailSendPanel.contactosBtn, NMailContactPopover.panel },
		altsList = { NMailAltsPanel.listBox },
		-- The alt's detail shows its own frames once an alt is chosen, and the empty text ("Choose an alt") until then.
		altsRules = { NMailAltsPanel.rulesBox, NMailAltsPanel.addBox, NMailAltsPanel.emptyTxt },
		altsValue = { NMailAltsPanel.marketBtn, NMailAltsPanel.marketScopePicker, NMailAltsPanel.emptyTxt },
		altsSuggest = { NMailAltsPanel.sugLbl, NMailAltsPanel.sugBox, NMailAltsPanel.emptyTxt },
		altsSendNow = { NMailAltsPanel.footerTxt, NMailAltsPanel.sendNowBtn, NMailAltsPanel.emptyTxt },
	}

	-- Selects an alt of the Alts section by name: the same callback as a click on the alt list (the QA capture uses it
	-- to show the prototype's selected alt).
	f.SelectAlt = function(name)
		altsCallbacks.SelectAlt(name)
	end

	f:Hide()
	mainFrame = f
	return f
end

function Agio.UI.ToggleMail()
	local f = BuildFrame()
	if not f then
		return
	end
	if f:IsShown() then
		f:Hide()
	else
		f:Show()
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	-- Same behaviour as the game: walking away from the mailbox closes MailFrame. We only
	-- alpha-hide it, so its OnHide is the native close signal for our panel.
	local function HookBlizzardMailClose()
		local blizz = _G.MailFrame ---@cast blizz BlizzardMailFrame
		if not blizz or blizz._twCloseHooked or type(blizz.HookScript) ~= "function" then
			return
		end
		blizz._twCloseHooked = true
		blizz:HookScript("OnHide", Guard("blizzard.close", function()
			if _G.InCombatLockdown and _G.InCombatLockdown() then
				return
			end
			Agio.Log("info", "mail", "panel.native.close", "Mail closed by the client (walked away)")
			userSwitchedToBlizz = false
			RestoreBlizzardMail()
			if mainFrame and mainFrame:IsShown() then
				mainFrame:Hide()
			end
		end))
	end

	-- Our panel is shown before the Blizzard mailbox is hidden, and the hide is protected: a failure there never
	-- leaves both windows hidden.
	local function OnMailShow()
		local f = BuildFrame()
		if not f then
			return
		end
		userSwitchedToBlizz = false
		Agio.SafeCall("mail", "blizzard.hook", HookBlizzardMailClose)
		local contacts = Agio.MODULES.MailContacts
		if contacts then
			Agio.SafeCall("mail", "contacts.show", contacts.ReadSocial)
			contacts.SetListener(function()
				if mainFrame and mainFrame:IsShown() and MailPanel.OnSocialChanged then
					MailPanel.OnSocialChanged()
				end
			end)
		end
		f:Show()
		if syncMoneyCap then
			syncMoneyCap()
		end
		Agio.SafeCall("mail", "blizzard.hide", HideBlizzardMail)
		AttachReturnIcon()
		if refreshUI then
			refreshUI()
		end
	end
	MailPanel.OnMailShow = OnMailShow
	Agio.Events.RegisterWoWEvent("MAIL_SHOW", OnMailShow)
	-- The money the character carries changes while the panel is open: the gold field follows it at once.
	local function OnPlayerMoney()
		if mainFrame and mainFrame:IsShown() and syncMoneyCap then
			syncMoneyCap()
		end
	end
	MailPanel.OnPlayerMoney = OnPlayerMoney
	Agio.Events.RegisterWoWEvent("PLAYER_MONEY", OnPlayerMoney)
	Agio.Events.RegisterWoWEvent("MAIL_INBOX_UPDATE", function()
		if controller then
			controller.OnInboxUpdate()
		end
	end)
	Agio.Events.RegisterWoWEvent("BAG_UPDATE_DELAYED", function()
		if mainFrame and mainFrame:IsShown() and MailPanel._renderPreview then
			MailPanel._renderPreview()
		end
	end)
	Agio.Events.RegisterWoWEvent("MAIL_CLOSED", function()
		userSwitchedToBlizz = false
		RestoreBlizzardMail()
		if mainFrame and mainFrame:IsShown() then
			mainFrame:Hide()
		end
	end)
end

if Agio.Events and Agio.Events.On and Agio.Contracts and Agio.Contracts.EVENTS then
	Agio.Events.On(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED, function()
		if mainFrame and mainFrame:IsShown() and MailPanel._renderPreview then
			MailPanel._renderPreview()
		end
	end)
end

-- The configuration's Mailbox page changed the market alt, what it receives, an ignored suggestion or the saved data: an open
-- window redraws at once (the next time it is shown it reads them anyway).
if Agio.Events and Agio.Events.On and Agio.Contracts and Agio.Contracts.EVENTS then
	Agio.Events.On(Agio.Contracts.EVENTS.MAIL_SETTINGS_CHANGED, function()
		if mainFrame and mainFrame:IsShown() and refreshUI then
			refreshUI()
		end
	end)
end

-- The module's registration (Agio.Modules): its configuration page.
Agio.Modules.Register({
	key = "mail",
	addon = "Agio_Mail",
	configPage = { key = "mail", labelKey = "cfg_mod_mail", descKey = "cfg_desc_mail", order = 30 },
})
