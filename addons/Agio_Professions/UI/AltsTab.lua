-- Alts: the account characters with a profession, from the core character registry (Agio.Characters).
-- Columns: CHARACTER (class colour), PROFESSION, SKILL (bar + skill/375), COOLDOWN (Ready / remaining time)
-- and SEGUIR (the persisted follow flag). The aside shows the LISTOS KPI and the selected character's detail.
-- The character column is pinned at the left; the other columns scroll with GridHScroll when they do not fit.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local AltsTab = {}
Agio.UI.AltsTab = AltsTab

local GridHScroll = Agio.UI.GridHScroll

local ROW_H = 30
local HEAD_H = 24 -- the column header row
local BAR_W = 64
local ASIDE_W = 248
local FOLLOW_W = 98
local CD_W = 88
local SKILL_W = 124
local SKILL_TEXT_W = 52 -- "375/375" at the grid text size, right of the 64 px bar
local PROF_W = 96
local DEFAULT_MAX_SKILL = 375
local ITEM_LEFT = 10 -- the character text starts this far from the left edge
local NAME_MIN_W = 76 -- the pinned character column never gets narrower than this
local GAP = 6 -- the space between two columns
--- The scrolling columns after the character, left to right: PROFESSION, SKILL, COOLDOWN, SEGUIR.
local SCROLL_COL_W = { PROF_W, SKILL_W, CD_W, FOLLOW_W }
--- The same columns as GridHScroll.Plan takes them: each one with the gap after it.
local SCROLL_PLAN_W = {}
for i = 1, #SCROLL_COL_W do
	SCROLL_PLAN_W[i] = SCROLL_COL_W[i] + GAP
end
--- Header keys of the scrolling columns, in the same order.
local SCROLL_HEAD_KEYS = { "alts_col_profession", "alts_col_skill", "alts_col_cooldown", "alts_col_follow" }

---@class ProfAltBar: Frame
---@field fill Texture

---@class ProfAltsKpiCard: Frame
---@field label FontString
---@field value FontString
---@field sub FontString|nil

---@class ProfAltRow: Button
---@field _bg Texture
---@field _name FontString
---@field _view Frame clipped view of the scrolling columns
---@field _followCell Frame
---@field _check AgioThemeCheck|nil
---@field _followLabel FontString
---@field _cdCell Frame
---@field _cdText FontString
---@field _skillCell Frame
---@field _bar ProfAltBar
---@field _skillText FontString
---@field _profCell Frame
---@field _profName FontString
---@field _idx number
---@field _altKey string|nil

local CLASS_COLORS = {
	WARRIOR = { 0.78, 0.61, 0.43 },
	PALADIN = { 0.96, 0.55, 0.73 },
	HUNTER = { 0.67, 0.83, 0.45 },
	ROGUE = { 1.00, 0.96, 0.41 },
	PRIEST = { 1.00, 1.00, 1.00 },
	SHAMAN = { 0.00, 0.44, 0.87 },
	MAGE = { 0.25, 0.78, 0.92 },
	WARLOCK = { 0.53, 0.53, 0.93 },
	DRUID = { 1.00, 0.49, 0.04 },
}

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@param classFile string|nil
---@return number, number, number
local function ClassColor(classFile)
	local token = type(classFile) == "string" and classFile:upper() or ""
	local c = nil
	if _G.C_ClassColor and type(_G.C_ClassColor.GetClassColor) == "function" then
		local ok, color = Agio.SafeCall("prof.alts", "classColor", _G.C_ClassColor.GetClassColor, token)
		if ok and type(color) == "table" then
			c = color
		end
	end
	if not (type(c) == "table" and (c.r or c[1])) and type(_G.RAID_CLASS_COLORS) == "table" then
		local raw = _G.RAID_CLASS_COLORS[token]
		if type(raw) == "table" then
			c = raw
		end
	end
	if type(c) == "table" then
		local r = tonumber(c.r or c[1])
		local g = tonumber(c.g or c[2])
		local b = tonumber(c.b or c[3])
		if r and g and b then
			return r, g, b
		end
	end
	local fallback = CLASS_COLORS[token]
	if fallback then
		return fallback[1], fallback[2], fallback[3]
	end
	if Agio.Theme and Agio.Theme.Get then
		local r, g, b = Agio.Theme.Get("text")
		return r, g, b
	end
	return 1, 1, 1
end

---@param seconds number
---@return string
local function CooldownText(seconds)
	local sec = math.max(0, tonumber(seconds) or 0)
	if sec <= 0 then
		return T("alts_cd_ready")
	end
	if sec >= 3600 then
		return T("alts_ago_hours", math.max(1, math.floor(sec / 3600)))
	end
	return T("alts_ago_min", math.max(1, math.floor(sec / 60)))
end

---@param rec table
---@param now number
---@return number seconds remaining (0 when ready)
local function CharacterCooldown(rec, now)
	local chars = Agio.Characters
	if not chars or type(chars.GetProfessionCooldown) ~= "function" then
		return 0
	end
	local remaining = 0
	local profs = type(rec.professions) == "table" and rec.professions or {}
	for i = 1, #profs do
		local line = tonumber(profs[i].skillLine) or tonumber(profs[i].id)
		if line then
			local cd = chars.GetProfessionCooldown(rec.key, line, now)
			if cd and cd.remaining > remaining then
				remaining = cd.remaining
			end
		end
	end
	return remaining
end

---@param rec table
---@return table|nil main profession (the one with the highest skill)
local function MainProfession(rec)
	local profs = type(rec.professions) == "table" and rec.professions or {}
	local best = nil
	for i = 1, #profs do
		local p = profs[i]
		if type(p) == "table" and type(p.name) == "string" then
			if not best or (tonumber(p.skill) or 0) > (tonumber(best.skill) or 0) then
				best = p
			end
		end
	end
	return best
end

local FitCell = Agio.Theme.FitCell

--- Splits the list width between the pinned character column and the scrolling columns (GridHScroll).
---@param availW number width of the list
---@return table plan GridHScroll.Plan result
---@return number[] colX left edge of each scrolling column, measured from the left edge of the list
---@return number nameW width of the character column
local function ColumnLayout(availW)
	local plan = GridHScroll.Plan(ITEM_LEFT + NAME_MIN_W + GAP, SCROLL_PLAN_W, availW)
	local colX = {}
	local x = plan.fixedW
	for i = 1, #SCROLL_PLAN_W do
		colX[i] = x
		x = x + SCROLL_PLAN_W[i]
	end
	return plan, colX, plan.fixedW - GAP - ITEM_LEFT
end

---@param rec table
---@return string
local function ProfessionNames(rec)
	local names = {}
	local profs = type(rec.professions) == "table" and rec.professions or {}
	for i = 1, #profs do
		local name = profs[i] and profs[i].name
		if type(name) == "string" and name ~= "" then
			names[#names + 1] = name
		end
	end
	return table.concat(names, " · ")
end

local function BuildAlts()
	local chars = Agio.Characters
	local all = (chars and type(chars.GetAll) == "function") and chars.GetAll() or {}
	local list = {}
	for i = 1, #all do
		local rec = all[i]
		local profs = type(rec.professions) == "table" and rec.professions or nil
		if profs and #profs > 0 then
			list[#list + 1] = rec
		end
	end
	table.sort(list, function(a, b)
		local an, bn = tostring(a.name or ""):lower(), tostring(b.name or ""):lower()
		if an ~= bn then
			return an < bn
		end
		return tostring(a.key or "") < tostring(b.key or "")
	end)
	return list
end

---@param host Frame
---@param asideHost Frame
---@param ctx table
---@return table instance
function AltsTab.Create(host, asideHost, ctx)
	local Theme = Agio.Theme
	local self = {
		host = host,
		asideHost = asideHost,
		ctx = ctx,
		pool = {},
		offset = 0,
		hOffset = 0,
		bottomInset = 1,
		selected = nil,
		alts = {},
	}

	--- The subtitle: "N characters with a profession".
	function self.Subtitle()
		local count = #BuildAlts()
		return T(count == 1 and "alts_subtitle_one" or "alts_subtitle", count)
	end

	--- The footer status: "N listo(s) · M seguido(s)".
	function self.Status()
		local now = type(_G.time) == "function" and _G.time() or 0
		local ready, tracked = 0, 0
		for _, rec in ipairs(self.alts) do
			if CharacterCooldown(rec, now) <= 0 then
				ready = ready + 1
			end
			if rec.follow == true then
				tracked = tracked + 1
			end
		end
		return T(ready == 1 and "alts_ready_one" or "alts_ready_many", ready)
			.. " · "
			.. T(tracked == 1 and "alts_followed_one" or "alts_followed_many", tracked)
	end

	local panel = CreateFrame("Frame", nil, host)
	panel:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	panel:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(panel, "panel")

	local head = CreateFrame("Frame", nil, panel)
	head:SetHeight(HEAD_H)
	head:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")

	-- The character header is pinned; the scrolling column headers sit in a clipped view that moves with the rows.
	local hChar = Theme.CreateText(head, "colhead")
	hChar:SetPoint("LEFT", head, "LEFT", ITEM_LEFT, 0)
	hChar:SetJustifyH("LEFT")
	self.hChar = hChar
	local hdrView = CreateFrame("Frame", nil, head)
	hdrView:SetClipsChildren(true)
	self.hdrView = hdrView
	-- Each header is a frame of its own: the clip applies to child frames, not to the texts of the clipping frame.
	self.hdrCols = {}
	for i = 1, #SCROLL_COL_W do
		local cell = CreateFrame("Frame", nil, hdrView)
		local fs = Theme.CreateText(cell, "colhead")
		fs:SetPoint("LEFT", cell, "LEFT", 0, 0)
		fs:SetWordWrap(false)
		fs:SetJustifyH((i == 2 or i == 3) and "RIGHT" or "LEFT")
		self.hdrCols[i] = { cell = cell, text = fs }
	end

	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")

	local viewport = CreateFrame("Frame", nil, box)
	viewport:SetPoint("TOPLEFT", 1, -1)
	viewport:SetPoint("BOTTOMRIGHT", -8, 1)
	viewport:SetClipsChildren(true)
	self.viewport = viewport

	local empty = Theme.CreateText(viewport, "dim", 10)
	empty:SetPoint("CENTER")
	self.empty = empty

	if Agio.UI and Agio.UI.CreateSlimScrollBar then
		self.scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				self.offset = math.floor(value + 0.5)
				self.Render()
			end,
		})
		if self.scroll then
			self.scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			self.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end
	-- The slim horizontal bar under the rows (GridHScroll); it shows only while the columns do not fit.
	self.hBar = GridHScroll.CreateBar(box, {
		onScroll = function(value)
			self.hOffset = value
			self.Render()
		end,
	})
	self.hBar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 1, 1)
	self.hBar:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, 1)
	box:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the columns sideways, the wheel alone the rows.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			self.hBar:SetOffset(self.hBar:GetOffset() - (delta or 0) * GridHScroll.WHEEL_STEP)
			return
		end
		self.offset = self.offset - (delta or 0) * 3
		self.Render()
	end)
	local lastLayoutW, lastLayoutVis = nil, nil
	local sizingDirty = false
	local EnsureRow

	local function LightLayout()
		local availW = viewport:GetWidth() or 0
		if availW <= 0 then
			availW = Agio.Theme.Window.SIZES.advisor.def[1] - 80
		end
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 120
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		local curW = math.floor(availW + 0.5)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		lastLayoutW, lastLayoutVis = curW, visible
		local plan, colX, nameW = ColumnLayout(availW)
		local viewLeft = plan.fixedW
		self.hOffset = GridHScroll.ClampOffset(self.hOffset, plan.maxOffset)
		local scrollW = 0
		for i = 1, #SCROLL_PLAN_W do
			scrollW = scrollW + SCROLL_PLAN_W[i]
		end
		self.hBar:SetRange(scrollW, plan.viewW)
		self.hBar:SetOffset(self.hOffset, true)
		self.hBar:SetShown(not plan.fits)
		self.hdrView:ClearAllPoints()
		self.hdrView:SetPoint("TOPLEFT", head, "TOPLEFT", viewLeft, 0)
		self.hdrView:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -8, 0)
		self.hChar:SetWidth(nameW)
		for i, col in ipairs(self.hdrCols) do
			col.cell:ClearAllPoints()
			col.cell:SetPoint("LEFT", self.hdrView, "LEFT", GridHScroll.CellX(colX[i], viewLeft, self.hOffset), 0)
		end
		if self.scroll then
			self.scroll:SetRange(#self.alts, visible)
			self.scroll:SetOffset(self.offset, true)
		end
		local y = 0
		for slot = 1, visible do
			local rec = self.alts[self.offset + slot]
			local b = self.pool[slot] or EnsureRow(slot)
			if not rec then
				b:Hide()
			else
				b:SetHeight(ROW_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + ROW_H
				b._name:SetWidth(nameW)
				b._view:ClearAllPoints()
				b._view:SetPoint("TOPLEFT", b, "TOPLEFT", viewLeft, 0)
				b._view:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
				local cells = { b._profCell, b._skillCell, b._cdCell, b._followCell }
				for c = 1, #cells do
					cells[c]:ClearAllPoints()
					cells[c]:SetPoint("LEFT", b._view, "LEFT", GridHScroll.CellX(colX[c], viewLeft, self.hOffset), 0)
				end
				b:Show()
			end
		end
		for i = visible + 1, #self.pool do
			self.pool[i]:Hide()
		end
	end

	viewport:SetScript("OnSizeChanged", function()
		if Theme.Window and Theme.Window.IsSizing and Theme.Window.IsSizing(viewport) then
			if not sizingDirty then
				sizingDirty = true
				viewport:SetScript("OnUpdate", function(s)
					s:SetScript("OnUpdate", nil)
					sizingDirty = false
					LightLayout()
				end)
			end
			LightLayout()
			return
		end
		local availW = viewport:GetWidth() or 0
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 120
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		local curW = math.floor(availW + 0.5)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		self.Render()
	end)

	local topWin = panel
	while topWin and topWin.GetParent and topWin:GetParent() and topWin:GetParent() ~= _G.UIParent do
		topWin = topWin:GetParent()
	end
	if topWin and Theme.Window and Theme.Window.OnSizingEnd then
		Theme.Window.OnSizingEnd(topWin, function()
			viewport:SetScript("OnUpdate", nil)
			sizingDirty = false
			lastLayoutW, lastLayoutVis = nil, nil
			self.Render()
		end)
	end

	---@param parent Frame
	---@return ProfAltBar
	local function MakeBar(parent)
		local bar = CreateFrame("Frame", nil, parent)
		---@cast bar ProfAltBar
		local bg = bar:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		Theme.Color(bg, "track", 0.2, 0.2, 0.25, 0.8)
		local fill = bar:CreateTexture(nil, "ARTWORK")
		fill:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
		fill:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
		local acc = Theme.Token("acc")
		Theme.Color(fill, "mark", acc.r or 1, acc.g or 0.65, acc.b or 0.50, 0.95)
		bar.fill = fill
		return bar
	end

	---@param slot number
	---@return ProfAltRow
	EnsureRow = function(slot)
		local b = self.pool[slot]
		if b then
			return b
		end
		b = CreateFrame("Button", nil, viewport)
		---@cast b ProfAltRow
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		b._name = Theme.CreateText(b, "cell")
		b._name:SetJustifyH("LEFT")
		b._name:SetWordWrap(false)
		b._name:SetPoint("LEFT", b, "LEFT", ITEM_LEFT, 0)
		-- The scrolling columns live in a view that clips them at the edge of the list (GridHScroll).
		b._view = CreateFrame("Frame", nil, b)
		b._view:SetClipsChildren(true)
		b._profCell = CreateFrame("Frame", nil, b._view)
		b._profName = Theme.CreateText(b._profCell, "cell")
		b._profName:SetPoint("LEFT", b._profCell, "LEFT", 0, 0)
		b._profName:SetPoint("RIGHT", b._profCell, "RIGHT", 0, 0)
		b._profName:SetJustifyH("LEFT")
		b._skillCell = CreateFrame("Frame", nil, b._view)
		b._bar = MakeBar(b._skillCell)
		b._bar:SetSize(BAR_W, 6)
		b._bar:SetPoint("LEFT", b._skillCell, "LEFT", 0, 0)
		b._skillText = Theme.CreateText(b._skillCell, "cell")
		b._skillText:SetJustifyH("RIGHT")
		b._skillText:SetWidth(SKILL_TEXT_W)
		b._skillText:SetPoint("RIGHT", b._skillCell, "RIGHT", 0, 0)
		b._cdCell = CreateFrame("Frame", nil, b._view)
		b._cdText = Theme.CreateText(b._cdCell, "cell")
		b._cdText:SetPoint("LEFT", b._cdCell, "LEFT", 0, 0)
		b._cdText:SetWidth(CD_W)
		b._cdText:SetJustifyH("RIGHT")
		b._followCell = CreateFrame("Frame", nil, b._view)
		local check = Agio.Theme.Choice.CreateCheck(b._followCell, { size = 14, onChange = function(checked)
			if b._altKey and Agio.Characters and type(Agio.Characters.SetFollow) == "function" then
				Agio.Characters.SetFollow(b._altKey, checked)
				self.Refresh()
			end
		end })
		b._check = check
		if b._check then
			b._check:SetPoint("LEFT", b._followCell, "LEFT", 0, 0)
		end
		b._followLabel = Theme.CreateText(b._followCell, "cell")
		b._followLabel:SetPoint("LEFT", b._followCell, "LEFT", 20, 0)
		b:SetScript("OnClick", function()
			if b._altKey then
				self.selected = b._altKey
				self.Render()
				self.RefreshAside()
				if ctx.UpdateChrome then
					ctx.UpdateChrome()
				end
			end
		end)
		b:SetScript("OnEnter", function(row)
			local pal = Theme.Token("acc")
			Theme.Color(row._bg, "fill", pal[1], pal[2], pal[3], 0.20)
		end)
		b:SetScript("OnLeave", function(row)
			Theme.Stripe(row._bg, row._idx % 2 == 0, 0.24, 0.10)
		end)
		self.pool[slot] = b
		return b
	end

	--- Renders the alts table.
	function self.Render()
		if not self.host then
			return
		end
		local now = type(_G.time) == "function" and _G.time() or 0
		local alts = self.alts
		-- The columns: the character is pinned, the others scroll when the list is narrower than they need.
		local availW = viewport:GetWidth() or 0
		if availW <= 0 then
			availW = Agio.Theme.Window.SIZES.advisor.def[1] - 80
		end
		local plan, colX, nameW = ColumnLayout(availW)
		GridHScroll.Report("alts", plan)
		local viewLeft = plan.fixedW
		self.hOffset = GridHScroll.ClampOffset(self.hOffset, plan.maxOffset)
		local scrollW = 0
		for i = 1, #SCROLL_PLAN_W do
			scrollW = scrollW + SCROLL_PLAN_W[i]
		end
		self.hBar:SetRange(scrollW, plan.viewW)
		self.hBar:SetOffset(self.hOffset, true)
		self.hBar:SetShown(not plan.fits)
		-- The rows stop above the bar while the columns scroll.
		local inset = plan.fits and 1 or (1 + GridHScroll.BAR_H + 4)
		if inset ~= self.bottomInset then
			self.bottomInset = inset
			viewport:ClearAllPoints()
			viewport:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
			viewport:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, inset)
		end
		self.hdrView:ClearAllPoints()
		self.hdrView:SetPoint("TOPLEFT", head, "TOPLEFT", viewLeft, 0)
		self.hdrView:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -8, 0)
		self.hChar:SetWidth(nameW)
		FitCell(self.hChar, T("hdr_character"))
		for i, col in ipairs(self.hdrCols) do
			col.cell:ClearAllPoints()
			col.cell:SetPoint("LEFT", self.hdrView, "LEFT", GridHScroll.CellX(colX[i], viewLeft, self.hOffset), 0)
			col.cell:SetSize(SCROLL_COL_W[i], HEAD_H)
			col.text:SetWidth(SCROLL_COL_W[i])
			FitCell(col.text, T(SCROLL_HEAD_KEYS[i]))
		end
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 120
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		lastLayoutW = math.floor(availW + 0.5)
		lastLayoutVis = visible
		local total = #alts
		local maxOff = math.max(0, total - visible)
		if self.offset > maxOff then
			self.offset = maxOff
		end
		if self.offset < 0 then
			self.offset = 0
		end
		if self.scroll then
			self.scroll:SetRange(total, visible)
			self.scroll:SetOffset(self.offset, true)
		end
		empty:SetShown(total == 0)
		if total == 0 then
			empty:SetText(T("alts_empty"))
		end
		local y = 0
		for slot = 1, visible do
			local rec = alts[self.offset + slot]
			local b = self.pool[slot] or EnsureRow(slot)
			---@cast b ProfAltRow
			if not rec then
				b:Hide()
			else
				local prof = MainProfession(rec)
				local skill = prof and (tonumber(prof.skill) or 0) or 0
				local maxSkill = prof and (tonumber(prof.maxSkill) or DEFAULT_MAX_SKILL) or DEFAULT_MAX_SKILL
				if maxSkill <= 0 then
					maxSkill = DEFAULT_MAX_SKILL
				end
				local pct = math.max(0, math.min(1, skill / maxSkill))
				local cdRemaining = CharacterCooldown(rec, now)
				b._idx = self.offset + slot
				b._altKey = rec.key
				b:SetHeight(ROW_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + ROW_H
				b._name:ClearAllPoints()
				b._name:SetPoint("LEFT", b, "LEFT", ITEM_LEFT, 0)
				b._name:SetWidth(nameW)
				b._view:ClearAllPoints()
				b._view:SetPoint("TOPLEFT", b, "TOPLEFT", viewLeft, 0)
				b._view:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
				local cells = { b._profCell, b._skillCell, b._cdCell, b._followCell }
				for c = 1, #cells do
					cells[c]:ClearAllPoints()
					cells[c]:SetPoint("LEFT", b._view, "LEFT", GridHScroll.CellX(colX[c], viewLeft, self.hOffset), 0)
					cells[c]:SetSize(SCROLL_COL_W[c], ROW_H)
				end
				local r, g, bl = ClassColor(rec.class)
				FitCell(b._name, tostring(rec.name or "?"))
				b._name:SetTextColor(r, g, bl, 1)
				local names = ProfessionNames(rec)
				FitCell(b._profName, names ~= "" and names or "—")
				b._skillText:SetText(string.format("%d/%d", math.floor(skill + 0.5), math.floor(maxSkill + 0.5)))
				b._bar:SetWidth(BAR_W)
				b._bar.fill:ClearAllPoints()
				b._bar.fill:SetPoint("TOPLEFT", b._bar, "TOPLEFT", 0, 0)
				b._bar.fill:SetPoint("BOTTOMLEFT", b._bar, "BOTTOMLEFT", 0, 0)
				b._bar.fill:SetWidth(math.max(1, math.floor(BAR_W * pct)))
				FitCell(b._cdText, cdRemaining > 0 and CooldownText(cdRemaining) or T("alts_cd_ready"))
				local cdTone = Theme.Token(cdRemaining > 0 and "dim" or "good")
				Theme.SetTextColor(b._cdText, cdTone[1], cdTone[2], cdTone[3], cdTone[4])
				local follow = rec.follow == true
				if b._check then
					b._check:SetChecked(follow)
				end
				b._followLabel:SetText(follow and T("alts_follow") or T("alts_not_follow"))
				Theme.Stripe(b._bg, (self.offset + slot) % 2 == 0, 0.24, 0.10)
				b:Show()
			end
		end
		for i = visible + 1, #self.pool do
			self.pool[i]:Hide()
		end
	end

	-- Aside: LISTOS KPI and selected character detail.
	local aside = self
	local kpi = Theme.Panels and Theme.Panels.CreateKPI and Theme.Panels.CreateKPI(asideHost, T("alts_kpi_ready"), "0") or nil
	---@cast kpi ProfAltsKpiCard|nil
	aside.kpi = kpi
	if kpi then
		kpi:SetWidth(ASIDE_W)
		kpi:SetHeight(88)
		kpi:ClearAllPoints()
		kpi:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, 0)
		aside.kpiSub = kpi.sub
	else
		aside.kpiSub = Theme.CreateText(asideHost, "dim", 10)
		aside.kpiSub:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, -88)
	end
	aside.detail = CreateFrame("Frame", nil, asideHost)
	aside.detail:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, -102)
	aside.detail:SetSize(ASIDE_W, 130)
	Theme.Paint(aside.detail, "panel")
	aside.detailName = Theme.CreateText(aside.detail, "button_on", 13)
	aside.detailName:SetPoint("TOPLEFT", aside.detail, "TOPLEFT", 12, -12)
	aside.detailName:SetWidth(ASIDE_W - 24)
	aside.detailName:SetJustifyH("LEFT")
	aside.detailLine = Theme.CreateText(aside.detail, "dim", 11)
	aside.detailLine:SetPoint("TOPLEFT", aside.detail, "TOPLEFT", 12, -32)
	aside.detailLine:SetWidth(ASIDE_W - 24)
	aside.detailLine:SetJustifyH("LEFT")
	aside.detailBar = MakeBar(aside.detail)
	aside.detailBar:SetSize(ASIDE_W - 24, 6)
	aside.detailBar:SetPoint("TOPLEFT", aside.detail, "TOPLEFT", 12, -54)
	aside.detailSkillL = Theme.CreateText(aside.detail, "dim", 11)
	aside.detailSkillL:SetPoint("TOPLEFT", aside.detail, "TOPLEFT", 12, -72)
	aside.detailSkillV = Theme.CreateText(aside.detail, "text", 11)
	aside.detailSkillV:SetPoint("TOPRIGHT", aside.detail, "TOPRIGHT", -12, -72)
	aside.detailSkillV:SetJustifyH("RIGHT")
	aside.detailCdL = Theme.CreateText(aside.detail, "dim", 11)
	aside.detailCdL:SetPoint("TOPLEFT", aside.detail, "TOPLEFT", 12, -92)
	aside.detailCdv = Theme.CreateText(aside.detail, "text", 11)
	aside.detailCdv:SetPoint("TOPRIGHT", aside.detail, "TOPRIGHT", -12, -92)
	aside.detailCdv:SetJustifyH("RIGHT")
	local hintBox = CreateFrame("Frame", nil, asideHost)
	hintBox:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, -96)
	hintBox:SetPoint("BOTTOMRIGHT", asideHost, "BOTTOMRIGHT", 0, 0)
	local hintIcon = hintBox:CreateTexture(nil, "ARTWORK")
	hintIcon:SetSize(28, 28)
	hintIcon:SetPoint("CENTER", hintBox, "CENTER", 0, 14)
	if Theme.Icons then
		Theme.Icons.Bind(hintIcon, "user", "muted")
	end
	aside.detailHintBox = hintBox
	aside.detailHint = Theme.CreateText(hintBox, "body", "muted")
	aside.detailHint:SetPoint("TOP", hintIcon, "BOTTOM", 0, -8)
	aside.detailHint:SetWidth(ASIDE_W - 20)
	aside.detailHint:SetJustifyH("CENTER")
	aside.detailHint:SetWordWrap(true)

	--- Updates the aside from the alts and the selected character.
	function self.RefreshAside()
		local now = type(_G.time) == "function" and _G.time() or 0
		local alts = self.alts
		local ready, tracked = 0, 0
		local selectedRec = nil
		for i = 1, #alts do
			local rec = alts[i]
			if CharacterCooldown(rec, now) <= 0 then
				ready = ready + 1
			end
			if rec.follow == true then
				tracked = tracked + 1
			end
			if self.selected and rec.key == self.selected then
				selectedRec = rec
			end
		end
		if kpi and kpi.value then
			kpi.value:SetText(tostring(ready))
		end
		aside.kpiSub:SetText(T("alts_tracked_sub", tracked, #alts))
		aside.detailHint:SetText(T("alts_pick"))
		Theme.Text.SetNoteLines(aside.detailHint)
		if not selectedRec then
			aside.detail:Hide()
			aside.detailHintBox:Show()
			return
		end
		aside.detailHintBox:Hide()
		aside.detail:Show()
		local prof = MainProfession(selectedRec)
		local skill = prof and (tonumber(prof.skill) or 0) or 0
		local maxSkill = prof and (tonumber(prof.maxSkill) or DEFAULT_MAX_SKILL) or DEFAULT_MAX_SKILL
		if maxSkill <= 0 then
			maxSkill = DEFAULT_MAX_SKILL
		end
		local pct = math.max(0, math.min(1, skill / maxSkill))
		local r, g, bl = ClassColor(selectedRec.class)
		aside.detailName:SetText(tostring(selectedRec.name or "?"))
		aside.detailName:SetTextColor(r, g, bl, 1)
		local classText = tostring(selectedRec.class or "")
		local profText = ProfessionNames(selectedRec)
		aside.detailLine:SetText(profText ~= "" and (classText .. " · " .. profText) or classText)
		aside.detailBar.fill:ClearAllPoints()
		aside.detailBar.fill:SetPoint("TOPLEFT", aside.detailBar, "TOPLEFT", 0, 0)
		aside.detailBar.fill:SetPoint("BOTTOMLEFT", aside.detailBar, "BOTTOMLEFT", 0, 0)
		aside.detailBar.fill:SetWidth(math.max(1, math.floor(ASIDE_W * pct)))
		aside.detailSkillL:SetText(T("alts_col_skill"))
		aside.detailSkillV:SetText(string.format("%d/%d", math.floor(skill + 0.5), math.floor(maxSkill + 0.5)))
		aside.detailCdL:SetText(T("alts_col_cooldown"))
		local rem = CharacterCooldown(selectedRec, now)
		aside.detailCdv:SetText(rem > 0 and CooldownText(rem) or T("alts_cd_ready"))
	end

	--- Redraws the alts table and the aside.
	function self.Refresh()
		self.alts = BuildAlts()
		if self.selected then
			local found = false
			for i = 1, #self.alts do
				if self.alts[i].key == self.selected then
					found = true
					break
				end
			end
			if not found then
				self.selected = nil
			end
		end
		self.Render()
		self.RefreshAside()
	end

	--- Called when the section is shown or the character registry changes.
	function self.OnQueueChanged()
		if self.host and self.host.IsShown and self.host:IsShown() then
			self.Refresh()
		end
	end

	-- A change of text size re-cuts the cells and the headers to their columns.
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(function()
			self.Render()
		end)
	end

	self.Refresh()
	-- The guided tour's zones (UI/Tours/Professions.lua): read live by the tour, never changed by it.
	self.tourParts = {
		head = head,
		rows = box,
		follow = self.hdrCols[4].cell,
		kpi = aside.kpi,
		kpiSub = aside.kpiSub,
		detail = aside.detail,
		hint = aside.detailHint,
	}
	return self
end

return AltsTab
