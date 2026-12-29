-- Configuration window: the shared columns block of a grid, built inside the grid's page. It has the row label, its help line
-- and the Reset button; a list box with the fixed column locked first (its lock, its full name and "always first") and then
-- one line per movable column in the current order: a grip (drag the line to another place), a checkbox, the full name over
-- its meaning, the short header as a tag, the alignment of the column (Izq. | Centro | Der.) and the up and down arrows.
-- The meaning of each column (its helpKey) is written under its short name, as the prototype does; a row takes the height of
-- its content (every row the same height, the tallest one), so a long meaning wraps and never overlaps the row below.
-- A hidden column's line is dimmed. Below the list, a live preview of the grid's header and sample rows, aligned as the
-- columns are. The Auction House offer grid and
-- the accounting, profit advisor and arbitrage grids use it; each passes a spec that says where its columns come from.
-- Built by Agio.UI.ConfigColumns.Create(ctx, page, spec) with the window helpers `ctx` (see ConfigWindow: CT, Theme,
-- FitButton, InstallHoverCell, InstallHoverSweep, configControlSyncers). Returns the block frame, its height and its sync.
--
-- The list and the preview are the only places that paint a column: Theme.Paint, Theme.Color and Theme.Text do the look.
-- A dragged line is highlighted from the press until the end of the drag, and its preview header with it; an arrow move
-- flashes the moved line and its header for a moment (NewHighlight, PaintLine). The tooltip lines share these.
-- The texts measure themselves and re-layout on a font change (Theme.OnFontsChanged), so a long name is cut, never overlapped.
--
-- spec (every field optional when `gridId` is set, which reads Agio.GridColumns for the grid):
--   label          the row label of the block (the search finds the block under it)
--   gridId         the grid of Core/GridColumns.lua (its catalog, visibility, order, reset)
--   catalog()      movable column entries { key, labelKey, nameKey, helpKey, weight } in list order (default: GridColumns.Movable)
--   fixedEntry     the fixed column entry, locked first in the list (default: the grid's fixed column; none when absent)
--   labelOf(k)     the text of an i18n key (the owner's strings)
--   isEnabled(k), toggle(k) -> boolean, order() -> movable keys, move(fromIdx, toIdx) -> boolean, reset()
--   alignOf(k) -> "l" | "c" | "r" and setAlign(k, al) -> boolean: the alignment of a movable column (default: the grid's)
--   layout(totalW, reserve) -> { key, label, align, x, width }[] for the visible columns (default: proportional; align is
--     the SetJustifyH value LEFT | CENTER | RIGHT)
--   headerLabel(k) the short header of a column in the default layout
--   samples        the preview rows (tables), formatPreview(key, sample) -> text (default: sample[key] or the dash)
--   trailingLabel  text of a trailing action tag drawn at the right of each preview row (the offer grid's buy button)
--   syncers        the list the control's sync is added to (default ctx.configControlSyncers)
--   live           false while the search results are built (no syncer is kept then)
--   onHeight(h)    called with the block's height whenever a change or a font change alters it (the page re-stacks its rows)
-- The frames this file builds, with the fields the block gives them (the casts below name them).
---@class AgioColumnLock: Frame
---@field _icon Texture
---@field _name FontString
---@field _always FontString
---@field _fullName string|nil the full name of the fixed column

---@class AgioColumnArrow: Button
---@field _icon Texture
---@field _enabled boolean

--- How far the alignment control sits over the middle of its line: the prototype's control is taller than the lines of the
--- compact variations and starts at their top.
---@return number
local function AlignY()
	return math.max(0, math.floor((32 - (Agio.Theme.Num("rowh") or 30)) / 2))
end

---@class AgioColumnLine: Frame
---@field _pos integer the line's position in the order
---@field _key string|nil the column key the line stands for
---@field _chk Button the line's check box
---@field _name FontString
---@field _desc FontString the column's meaning, under its name
---@field _hasMeaning boolean|nil the line has a meaning to show
---@field _help FontString
---@field _grip Texture the drag icon of the line
---@field _seg table the alignment control (Izq. | Centro | Der.) of the column
---@field _tagW number|nil
---@field _up Button
---@field _down Button
---@field _short string|nil
---@field _fullName string|nil
---@field _fullHelp string|nil
---@field _bg Texture the row hover
---@field _lift Texture the lift box of a highlighted line
---@field _ringTop Texture
---@field _ringBottom Texture
---@field _ringLeft Texture
---@field _ringRight Texture
---@field _hovered boolean|nil
---@field _mode string|nil the highlight of the line: "drag", "flash" or nil
---@field _blinking boolean|nil the line's flash blink is running

---@class AgioColumnPreviewRow: Frame
---@field _bg Texture
---@field _cells table
---@field _buyTag Frame|nil

---@class AgioColumnHeaderButton: Button
---@field _bg Texture
---@field _lbl FontString
---@field _colKey string|nil
---@field _lifted boolean|nil the header's column is the highlighted one (it takes the hover paint)

---@class AgioColumnsBlock: Frame
---@field _allSeg table the all-columns alignment control (Kit.CreateSegmented)

local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local ConfigColumns = {}
Agio.UI.ConfigColumns = ConfigColumns

-- The preview (the prototype's .cfg-prev): a box 12 px under the lines, its heading, then a header line and the sample rows.
local PREVIEW_HDR_H = 28
local PREVIEW_ROW_H = 31
local PREVIEW_GAP, PREVIEW_PAD, PREVIEW_HEAD_H, PREVIEW_BOTTOM = 12, 11, 16, 4
local GRID_LEFT_PAD = 8
local GRID_GAP = 6
local MIN_COL_W = 28
local EMPTY_CELL = "—"
-- The block sits on its section's card and keeps the card's 14 px padding (and its 1 px edge) on both sides.
local PAD = 15
local TITLE_MID = 22 -- the middle of the title line and of the Reset button, under the block's top
local HELP_TOP = 38 -- the top of the help line's text; its line is 16.8 px and 6 px separate it from the lines
local HELP_LINE, HELP_SPACING, HELP_GAP = 16.8, 4, 4
-- A line (the prototype's .cfg-gr): the grip, the check, the short name, the alignment and the arrows, 6 px apart.
local GRIP_MID = 24 -- the middle of the 18 px grip
local GRIP_SIZE = 14
local CHECK_X = 39
local NAME_X = 61
local LOCK_MID, LOCK_NAME_X = 25, 71
local ARROW, LINE_GAP = 28, 6
local LINE_MIN_H = ARROW + 1 -- the arrows and the rule under the line
local ALIGN_RIGHT = PAD + 2 * (ARROW + LINE_GAP) -- the right edge of the alignment control
local LOCK_ALPHA = 0.6
local FALLBACK_W = 580
-- A row's name over its meaning (the prototype's .cfg-gm): the meaning starts DESC_GAP under the name, and the content
-- keeps ROW_PAD above and below it.
local DESC_GAP, ROW_PAD = 2, 4

--- Two preview rows for a grid without its own rows: the fixed column shows `nameText` and every movable column a
--- placeholder figure (no real item, price or movement is shown here, only the widths of the columns are previewed).
---@param fixedKey string|nil
---@param nameText string
---@param movableKeys string[]
---@return table[]
function ConfigColumns.SampleRows(fixedKey, nameText, movableKeys)
	local figures = { "12", "1.2k", "8", "-0.3k", "3" }
	local liveName = Agio.Strings.Live(nameText) -- the preview cells are composed: they read the name in the language shown
	local rows = {}
	for r = 1, 2 do
		local row = {}
		if fixedKey then row[fixedKey] = liveName end
		for i = 1, #movableKeys do
			row[movableKeys[i]] = figures[((i + r - 2) % #figures) + 1]
		end
		rows[r] = row
	end
	return rows
end

--- A proportional layout of the columns (weights) inside [left pad .. totalW - reserve], for a grid without its own layout.
--- Each column gives its alignment ("l" | "c" | "r"); the layout gives the SetJustifyH value of it.
---@param cols table[] { key, label, weight, align }
---@param totalW number
---@param reserve number
---@return table[]
function ConfigColumns.ProportionalLayout(cols, totalW, reserve)
	local avail = math.max(120, (tonumber(totalW) or 460) - GRID_LEFT_PAD - (tonumber(reserve) or 12) - (GRID_GAP * math.max(0, #cols - 1)))
	local sumW = 0
	for i = 1, #cols do sumW = sumW + (cols[i].weight or 1) end
	if sumW <= 0 then sumW = 1 end
	local out, cursorX = {}, GRID_LEFT_PAD
	for i = 1, #cols do
		local c = cols[i]
		local cw = math.max(MIN_COL_W, math.floor(((c.weight or 1) / sumW) * avail))
		out[i] = { key = c.key, label = c.label, align = Agio.GridColumns.Justify(c.align), x = cursorX, width = cw }
		cursorX = cursorX + cw + GRID_GAP
	end
	return out
end

--- A drag that reorders a list of positions: the tooltip lines and the lines of the columns block use it.
--- The session keeps the drag state (the position pressed, the position under the cursor, whether the cursor really moved)
--- and the rules: a drag moves an item only when it is committed (a mouse-up, or a poll that finds the button released)
--- after a real move, and the list repaints and settles after every change. The caller gives how to paint, how to move
--- and how to settle;
--- `locate()` on Poll says where the cursor is.
---@param opts table { paint(phase), move(src, dst), settle()|nil }; phase is "begin", "track" or "end"
---@return table session
function ConfigColumns.NewReorder(opts)
	local s = { from = nil, target = nil, moved = false, pressX = nil }

	function s.Active() return s.from ~= nil end
	function s.From() return s.from end
	function s.Target() return s.target end
	function s.Moved() return s.moved end
	function s.PressX() return s.pressX end

	--- A press on position `idx`; `pressX` is the cursor offset when the list measures it (nil otherwise).
	function s.Begin(idx, pressX)
		s.from, s.target, s.moved, s.pressX = idx, idx, false, pressX
		opts.paint("begin")
	end

	--- The cursor is over position `target`; `moved` is true for a real move (a press that stayed does not count).
	function s.Track(target, moved)
		if not s.from then return end
		s.target = target
		if moved then s.moved = true end
		opts.paint("track")
	end

	--- Drops the state with no move and no repaint (a re-layout whose source position no longer exists ends the drag so).
	function s.Reset()
		s.from, s.target, s.moved, s.pressX = nil, nil, false, nil
	end

	--- Ends the drag. A commit with a real move to another position moves the item; settle runs in every case.
	function s.Finish(commit)
		if not s.from then return end
		local src, dst, moved = s.from, s.target, s.moved
		s.Reset()
		opts.paint("end")
		if commit and moved and dst and dst ~= src then opts.move(src, dst) end
		if opts.settle then opts.settle() end
	end

	--- The poll that runs while the list is under the cursor: a released button ends the drag (a missed mouse-up).
	--- Otherwise locate() returns the position under the cursor and whether the cursor moved, or nil when it cannot tell.
	---@param locate fun(): integer|nil, boolean|nil
	function s.Poll(locate)
		if not s.from then return end
		if _G.IsMouseButtonDown and not _G.IsMouseButtonDown("LeftButton") then
			s.Finish(true)
			return
		end
		local target, moved = locate()
		if target == nil then return end
		s.Track(target, moved)
	end

	return s
end


-- The highlight of a movable line, shared by the columns block and the tooltip lines. The dragged line is lifted from the press
-- until the end of the drag (the panel2 box with a 1 px accent ring, the prototype's .cfg-lift); after an arrow move the moved
-- line flashes for a short moment (its tint blinks through Agio.Motion, static when animations are off). A highlight is keyed
-- by the column (or line) key, never by the pooled frame, so it follows its column to whichever frame shows it next.
local HIGHLIGHT_FLASH_SECONDS = 1.2
local LINE_HOVER_ALPHA = 0.12

--- The textures of one movable line, created once: the row hover (`_bg`, the accent at 0.12 while hovered), the lift box
--- (`_lift`, panel2) and its four 1 px accent edges (`_ringTop`, `_ringBottom`, `_ringLeft`, `_ringRight`). They sit under the
--- line's text, inside the card's padding (PAD on both sides).
---@param row Frame
function ConfigColumns.NewLineLook(row)
	---@cast row AgioColumnLine
	row._bg = row:CreateTexture(nil, "BACKGROUND")
	row._bg:SetPoint("TOPLEFT", PAD, 0)
	row._bg:SetPoint("BOTTOMRIGHT", -PAD, 0)
	row._lift = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row._lift:SetPoint("TOPLEFT", PAD, 0)
	row._lift:SetPoint("BOTTOMRIGHT", -PAD, 0)
	row._ringTop = row:CreateTexture(nil, "BORDER")
	row._ringTop:SetHeight(1)
	row._ringTop:SetPoint("TOPLEFT", PAD, 0)
	row._ringTop:SetPoint("TOPRIGHT", -PAD, 0)
	row._ringBottom = row:CreateTexture(nil, "BORDER")
	row._ringBottom:SetHeight(1)
	row._ringBottom:SetPoint("BOTTOMLEFT", PAD, 0)
	row._ringBottom:SetPoint("BOTTOMRIGHT", -PAD, 0)
	row._ringLeft = row:CreateTexture(nil, "BORDER")
	row._ringLeft:SetWidth(1)
	row._ringLeft:SetPoint("TOPLEFT", PAD, 0)
	row._ringLeft:SetPoint("BOTTOMLEFT", PAD, 0)
	row._ringRight = row:CreateTexture(nil, "BORDER")
	row._ringRight:SetWidth(1)
	row._ringRight:SetPoint("TOPRIGHT", -PAD, 0)
	row._ringRight:SetPoint("BOTTOMRIGHT", -PAD, 0)
end

--- Paints one movable line. `mode` is "drag" (the dragged line), "flash" (the line an arrow just moved) or nil. A highlighted
--- line takes the lift and loses its hover; a flash also blinks its tint (Agio.Motion.Blink, which keeps it static when the
--- player turned animations off). A line that is not highlighted and is hovered takes the list's row hover, but not during a drag.
---@param row AgioColumnLine
---@param mode string|nil
---@param dragging boolean
function ConfigColumns.PaintLine(row, mode, dragging)
	local Theme = Agio.Theme
	local acc = Theme.Token("acc")
	row._mode = mode
	if mode then
		Theme.Color(row._lift, "gridHeader", 0, 0, 0, 1)
		Theme.Color(row._ringTop, "fill", acc[1], acc[2], acc[3], 1)
		Theme.Color(row._ringBottom, "fill", acc[1], acc[2], acc[3], 1)
		Theme.Color(row._ringLeft, "fill", acc[1], acc[2], acc[3], 1)
		Theme.Color(row._ringRight, "fill", acc[1], acc[2], acc[3], 1)
	else
		Theme.Color(row._lift, "fill", 0, 0, 0, 0)
		Theme.Color(row._ringTop, "fill", 0, 0, 0, 0)
		Theme.Color(row._ringBottom, "fill", 0, 0, 0, 0)
		Theme.Color(row._ringLeft, "fill", 0, 0, 0, 0)
		Theme.Color(row._ringRight, "fill", 0, 0, 0, 0)
	end
	if mode == "flash" then
		if not row._blinking then
			Agio.Motion.Blink(row, acc)
			row._blinking = true
		end
	elseif row._blinking then
		Agio.Motion.StopBlink(row)
		row._blinking = false
	end
	if mode then
		Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0)
	elseif row._hovered and not dragging then
		Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], LINE_HOVER_ALPHA)
	else
		Theme.Color(row._bg, "fill", 0, 0, 0, 0)
	end
end

--- Runs `fn` when the look under a highlight changes: a skin, accent or navigation change, a text size change, or the language.
--- A drag and a flash end there. Both lists register through it.
---@param fn fun()
function ConfigColumns.OnLookChange(fn)
	Agio.Theme.OnChange(fn)
	Agio.Theme.OnFontsChanged(fn)
	if Agio.Events and Agio.Events.On then
		local langEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED) or "LANGUAGE_CHANGED"
		Agio.Events.On(langEvent, fn)
	end
end

--- The highlight of a list: the key of the dragged or flashed line (nil for none) and its mode. `repaint()` paints the lines and
--- the headers again after every change. Set and Flash cancel a flash that is still waiting to clear.
---@param repaint fun()
---@return table highlight { Key(), Mode(), Begin(key), Flash(key), Clear() }
function ConfigColumns.NewHighlight(repaint)
	local hl = { key = nil, mode = nil, gen = 0 }
	function hl.Key() return hl.key end
	function hl.Mode() return hl.mode end

	local function Set(key, mode)
		hl.gen = hl.gen + 1
		hl.key, hl.mode = key, mode
		repaint()
	end

	--- The press that starts a drag: the line of `key` stays highlighted until Clear.
	function hl.Begin(key)
		Set(key, "drag")
	end

	--- The moved line after an arrow: the line of `key` flashes for HIGHLIGHT_FLASH_SECONDS, then clears.
	function hl.Flash(key)
		Set(key, "flash")
		local gen = hl.gen
		C_Timer.After(HIGHLIGHT_FLASH_SECONDS, function()
			if hl.gen == gen then hl.Clear() end
		end)
	end

	--- Clears the highlight at every end (drop, release outside, page hidden, reset, look change, flash out).
	function hl.Clear()
		if hl.key == nil then
			hl.gen = hl.gen + 1
			return
		end
		Set(nil, nil)
	end

	return hl
end

-- The writes of a grid's columns. They are the only writes of Core/GridColumns.lua's grids, and they are made here, in the
-- configuration module: the core computes the next value (GridColumns.VisibilityAfter / OrderAfter) and this writes it.
local function WriteGridVisibility(gridId, key, shown)
	local GC = Agio.GridColumns
	local prefKey = GC.Keys(gridId)
	local map, reason = GC.VisibilityAfter(gridId, key, shown)
	if not map then
		Agio.Log("info", "columns", "grid.refused", "Grid column change refused", { grid = gridId, key = tostring(key), reason = reason })
		return false
	end
	if GC.IsVisible(gridId, key) == (shown == true) then return true end
	Agio.Config.Set(prefKey, map)
	return true
end

local function WriteGridOrder(gridId, fromIdx, toIdx)
	local GC = Agio.GridColumns
	local _, orderKey = GC.Keys(gridId)
	local order = GC.OrderAfter(gridId, fromIdx, toIdx)
	if not order then return false end
	Agio.Config.Set(orderKey, order)
	return true
end

-- The alignment of one movable column: the core computes the next map (GridColumns.AlignAfter) and this writes it.
local function WriteGridAlign(gridId, key, align)
	local GC = Agio.GridColumns
	local _, _, alignKey = GC.Keys(gridId)
	local map, reason = GC.AlignAfter(gridId, key, align)
	if not map then
		Agio.Log("info", "columns", "grid.align_refused", "Grid column alignment refused", { grid = gridId, key = tostring(key), reason = reason })
		return false
	end
	Agio.Config.Set(alignKey, map)
	return true
end

-- The writers of the grids' columns, exposed for the offline tests (tests/config_column_align.lua).
ConfigColumns.Writers = { visibility = WriteGridVisibility, order = WriteGridOrder, align = WriteGridAlign }

local function WriteGridDefaults(gridId)
	local GC = Agio.GridColumns
	local prefKey, orderKey, alignKey = GC.Keys(gridId)
	if not prefKey then return false end
	Agio.Config.Set(prefKey, GC.DefaultVisible(gridId))
	Agio.Config.Set(orderKey, GC.DefaultOrder(gridId))
	Agio.Config.Set(alignKey, GC.DefaultAlign(gridId))
	Agio.Log("info", "columns", "grid.reset", "Grid columns reset to their defaults", { grid = gridId })
	return true
end
ConfigColumns.Writers.defaults = WriteGridDefaults

-- The operations of a spec: the explicit functions, or the ones the grid's catalog gives (spec.gridId). `entryOf(key)` finds a
-- column entry (the fixed one included); `headerLabel` is the SHORT header of a column.
local function ResolveOps(ctx, spec)
	local GC = Agio.GridColumns
	local gridId = spec.gridId
	local ops = {}
	ops.labelOf = spec.labelOf or function(labelKey) return ctx.CT(labelKey) end
	ops.catalog = spec.catalog or function()
		return (gridId and GC) and GC.Movable(gridId) or {}
	end
	-- The fixed column: explicit, or the first fixed entry of the grid's catalog (nil for a grid without one).
	local fixed = spec.fixedEntry
	if fixed == nil and gridId and GC then
		local all = GC.Catalog(gridId)
		for i = 1, #all do
			if all[i].fixed then fixed = all[i] break end
		end
	end
	ops.fixedEntry = fixed or nil
	ops.fixedKey = ops.fixedEntry and ops.fixedEntry.key or nil
	function ops.entryOf(k)
		if ops.fixedEntry and ops.fixedEntry.key == k then return ops.fixedEntry end
		local list = ops.catalog()
		for i = 1, #list do
			if list[i].key == k then return list[i] end
		end
		return nil
	end
	ops.isEnabled = spec.isEnabled or function(k) return GC.IsVisible(gridId, k) end
	ops.toggle = spec.toggle or function(k) return WriteGridVisibility(gridId, k, not GC.IsVisible(gridId, k)) end
	ops.order = spec.order or function() return GC.GetOrder(gridId) end
	ops.move = spec.move or function(a, b) return WriteGridOrder(gridId, a, b) end
	ops.alignOf = spec.alignOf or function(k) return GC.AlignOf(gridId, k) end
	ops.setAlign = spec.setAlign or function(k, al) return WriteGridAlign(gridId, k, al) end
	ops.reset = spec.reset or function()
		WriteGridDefaults(gridId)
		Agio.Kit.Notify(ctx.CT("cfg_cols_reset_grid"), "success")
	end
	ops.headerLabel = spec.headerLabel or function(k)
		local e = ops.entryOf(k)
		if e and e.labelKey then return ops.labelOf(e.labelKey) end
		return k
	end
	ops.layout = spec.layout or function(totalW, reserve)
		local cols = {}
		if ops.fixedEntry then
			cols[1] = { key = ops.fixedKey, label = ops.headerLabel(ops.fixedKey), weight = ops.fixedEntry.weight or 2.2, align = "l" }
		end
		local visibleOf = {}
		for _, e in ipairs(ops.catalog()) do visibleOf[e.key] = e end
		local order = ops.order()
		for i = 1, #order do
			local k = order[i]
			if ops.isEnabled(k) and visibleOf[k] then
				cols[#cols + 1] = { key = k, label = ops.headerLabel(k), weight = visibleOf[k].weight or 1, align = ops.alignOf(k) }
			end
		end
		return ConfigColumns.ProportionalLayout(cols, totalW, reserve)
	end
	return ops
end

--- The height of a text at its current size (the base size stands in when the client cannot measure).
local function TextHeight(fs)
	local h = nil
	if type(fs.GetStringHeight) == "function" then
		local ok, v = Agio.SafeCall("config", "columns.textHeight", fs.GetStringHeight, fs)
		if ok then h = tonumber(v) end
	end
	if not h or h <= 0 then
		h = (fs._twBaseSize or 10) * 1.6
	end
	return math.ceil(h)
end
ConfigColumns.TextHeight = TextHeight
ConfigColumns.ROW_PAD = ROW_PAD

--- The content of a row at the current text size: its name, and under it its meaning when the row has one.
--- Returns the content's height, the name's height and the meaning's height (0 without a meaning).
---@param name FontString
---@param meaning FontString
---@param hasMeaning boolean
---@return number contentH, number nameH, number meaningH
function ConfigColumns.MeasureRowText(name, meaning, hasMeaning)
	local nameH = TextHeight(name)
	if not hasMeaning then return nameH, nameH, 0 end
	local meaningH = TextHeight(meaning)
	return nameH + DESC_GAP + meaningH, nameH, meaningH
end

--- Places a row's name and meaning at x, centred vertically in a row of rowH (the content measured by MeasureRowText).
--- A row without a meaning hides its meaning.
---@param row Frame
---@param name FontString
---@param meaning FontString
---@param hasMeaning boolean
---@param x number
---@param rowH number
---@param contentH number
---@param nameH number
function ConfigColumns.PlaceRowText(row, name, meaning, hasMeaning, x, rowH, contentH, nameH)
	local top = math.floor((rowH - contentH) / 2 + 0.5)
	name:ClearAllPoints()
	name:SetPoint("TOPLEFT", row, "TOPLEFT", x, -top)
	if not hasMeaning then
		meaning:Hide()
		return
	end
	meaning:ClearAllPoints()
	meaning:SetPoint("TOPLEFT", row, "TOPLEFT", x, -(top + nameH + DESC_GAP))
	meaning:Show()
end

--- The full name of a column entry (its nameKey, or its short header when it has none).
local function NameOf(ops, entry)
	if entry.nameKey then return ops.labelOf(entry.nameKey) end
	return ops.labelOf(entry.labelKey)
end

--- Builds the block of a grid's columns: its frame, the height the page track needs, and the sync of its rows.
---@param ctx table the window helpers (see ConfigWindow)
---@param page Frame the page frame the block is built in
---@param spec table see the header of this file
---@return Frame container, number totalH, fun() SyncAll
function ConfigColumns.Create(ctx, page, spec)
	spec = spec or {}
	local Theme = ctx.Theme
	local CT = ctx.CT
	local Kit = Agio.Kit
	local ops = ResolveOps(ctx, spec)
	local textOf = ops.labelOf
	local samples = spec.samples or {}
	local formatPreview = spec.formatPreview or function(key, sample)
		local v = type(sample) == "table" and sample[key] or nil
		if type(v) == "function" then v = v() end
		return v ~= nil and tostring(v) or EMPTY_CELL
	end
	local trailing = spec.trailingLabel and Agio.Strings.Live(spec.trailingLabel) or nil
	local count = #ops.catalog()

	-- The functions that call each other are declared here and set below, once every frame exists.
	local SyncAll, ToggleKey, MoveRow, Relayout, SyncPreview, SetAlignOf, SetAllAlign, CommonAlign
	local PaintLines, PaintHeaders -- repaint the lines and the preview headers from the highlight (set below)
	local drag -- the reorder session of the lines (NewReorder), created once the lines exist
	local highlight -- the dragged or flashed column, by key (NewHighlight), created once the drag exists
	local totalH = 0
	local lastH = nil
	local laying = false
	-- The geometry of the lines as Relayout last laid them out: the height of a line and of the lock above them.
	local lineH, lockH = 0, 0
	-- The all-columns control and its label, built beside the Reset button (below), read by SyncAll.
	local allSeg, allLabel

	-- The three alignment choices of a column, in the order Izq. | Centro | Der.
	local function AlignOptions()
		return {
			{ key = "l", label = CT("cfg_align_left") },
			{ key = "c", label = CT("cfg_align_center") },
			{ key = "r", label = CT("cfg_align_right") },
		}
	end

	local container = CreateFrame("Frame", nil, page)
	---@cast container AgioColumnsBlock
	container:SetHeight(200)

	local title = Theme.CreateText(container, "strong", "text")
	title:SetPoint("LEFT", container, "TOPLEFT", PAD, -TITLE_MID + Theme.Text.MiddleY("strong"))
	-- The title is written again on each layout, so it is read in the language shown (issue #163).
	local liveTitle = Agio.Strings.Live(spec.label or CT("cfg_cols_label"))
	title:SetText(liveTitle())
	-- The prototype's "Restablecer" of the grid: a small button (.bt.sm) at the top right of the grid.
	local resetBtn = ctx.SmallButton(container, CT("cfg_reset"), nil)
	resetBtn:SetPoint("RIGHT", container, "TOPRIGHT", -PAD, -TITLE_MID)
	-- One Izq. | Centro | Der. that sets every movable column at once, beside the Reset button. Its activeKey matches no option, so
	-- nothing is marked until SyncAll reads the columns (none is marked while they differ).
	allLabel = Theme.CreateText(container, "small", "muted")
	allLabel:SetText(CT("cfg_cols_all_label"))
	allSeg = Kit.CreateSegmented(container, {
		options = AlignOptions(),
		height = 24,
		padding = 8,
		small = true,
		activeKey = "",
		onSelect = function(al) SetAllAlign(al) end,
	})
	allSeg.frame:SetPoint("RIGHT", resetBtn, "LEFT", -8, 0)
	allLabel:SetPoint("RIGHT", allSeg.frame, "LEFT", -8, Theme.Text.MiddleY("small"))
	container._allSeg = allSeg

	local helpTxt = Theme.CreateText(container, "small", "muted")
	helpTxt:SetPoint("TOPLEFT", PAD, -HELP_TOP)
	helpTxt:SetPoint("TOPRIGHT", -PAD, -HELP_TOP)
	helpTxt:SetJustifyH("LEFT")
	helpTxt:SetWordWrap(true)
	helpTxt:SetSpacing(HELP_SPACING)
	helpTxt:SetText(CT("cfg_cols_help"))

	-- The lines: the locked fixed column first, then one line per movable column (positional: line p shows the p-th column of
	-- the current order, so a move only re-binds the lines and never rebuilds them), then the locked button column.
	local listBox = CreateFrame("Frame", nil, container)
	listBox:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -HELP_TOP)
	listBox:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, -HELP_TOP)
	listBox:SetClipsChildren(true)

	-- The rule under a line (the prototype's border-bottom).
	local function NewRule(line)
		local rule = line:CreateTexture(nil, "ARTWORK")
		rule:SetHeight(1)
		rule:SetPoint("BOTTOMLEFT", line, "BOTTOMLEFT", PAD, 0)
		rule:SetPoint("BOTTOMRIGHT", line, "BOTTOMRIGHT", -PAD, 0)
		Agio.Theme.Color(rule, "rule", 1, 1, 1, 0.06)
	end

	-- A line that never moves: its lock, its name and why it is locked.
	local function NewLock(hint)
		local lock = CreateFrame("Frame", nil, listBox)
		---@cast lock AgioColumnLock
		lock:SetAlpha(LOCK_ALPHA)
		lock._icon = lock:CreateTexture(nil, "ARTWORK")
		lock._icon:SetSize(16, 16)
		lock._icon:SetPoint("CENTER", lock, "LEFT", LOCK_MID, 0)
		Agio.Theme.Icons.Bind(lock._icon, "lock", "muted")
		lock._name = Theme.CreateText(lock, "body", "dim")
		lock._name:SetPoint("LEFT", lock, "LEFT", LOCK_NAME_X, Theme.Text.MiddleY("body"))
		lock._name:SetJustifyH("LEFT")
		lock._name:SetWordWrap(false)
		lock._always = Theme.CreateText(lock, "body", "muted")
		lock._always:SetPoint("RIGHT", lock, "RIGHT", -PAD, Theme.Text.MiddleY("body"))
		lock._always:SetJustifyH("RIGHT")
		lock._always:SetWordWrap(false)
		lock._always:SetText(hint)
		NewRule(lock)
		return lock
	end
	local lock = ops.fixedEntry and NewLock(CT("cfg_cols_always_first")) or nil
	local tail = trailing and NewLock(CT("cfg_cols_always_last")) or nil

	-- An arrow of a line moves it one step; it is inert at the ends.
	local function NewArrow(line, iconName, delta)
		local btn = Theme.Button.CreateIcon(line, iconName, { size = ARROW })
		---@cast btn AgioColumnArrow
		btn._enabled = false
		btn:SetScript("OnClick", function()
			if btn._enabled then MoveRow(line._pos, line._pos + delta) end
		end)
		return btn
	end

	-- One line's look: the highlight of its key while it is dragged or flashed, the row hover otherwise (never during a drag).
	local function PaintOne(line)
		local key = line._key
		local mode = (key ~= nil and key == highlight.Key()) and highlight.Mode() or nil
		ConfigColumns.PaintLine(line, mode, drag.Active())
	end

	local rows = {}
	for p = 1, count do
		local line = CreateFrame("Frame", nil, listBox)
		---@cast line AgioColumnLine
		line._pos = p
		ConfigColumns.NewLineLook(line)

		line._chk = Theme.Choice.CreateCheck(line, {
			onChange = function() ToggleKey(line._key) end,
		})
		line._chk:SetPoint("LEFT", line, "LEFT", CHECK_X, 0)
		-- The grip: the drag icon alone; the drag itself starts on the line (see OnMouseDown below).
		line._grip = line:CreateTexture(nil, "ARTWORK")
		line._grip:SetSize(GRIP_SIZE, GRIP_SIZE)
		line._grip:SetPoint("CENTER", line, "LEFT", GRIP_MID, 0)
		Agio.Theme.Icons.Bind(line._grip, "drag", "muted")

		-- The short header names the line; its full name and its meaning are in the tooltip.
		line._name = Theme.CreateText(line, "body", "text")
		line._name:SetPoint("LEFT", line, "LEFT", NAME_X, Theme.Text.MiddleY("body"))
		line._name:SetJustifyH("LEFT")
		line._name:SetWordWrap(false)
		-- The meaning under the name (the prototype's .cfg-gm): it wraps in the width of the name and the row takes its height.
		line._desc = Theme.CreateText(line, "small", "muted")
		line._desc:SetJustifyH("LEFT")
		line._desc:SetWordWrap(true)
		-- The hover first: InstallColumnTip hooks the line's OnEnter, which a plain SetScript would replace.
		ctx.InstallHoverCell(line, PaintOne)
		Kit.InstallColumnTip(line, function() return Kit.ColumnTipText(line._fullName, line._fullHelp) end)

		line._down = NewArrow(line, "down", 1)
		line._down:SetPoint("RIGHT", line, "RIGHT", -PAD, 0)
		line._up = NewArrow(line, "up", -1)
		line._up:SetPoint("RIGHT", line._down, "LEFT", -LINE_GAP, 0)

		-- The alignment of the column: Izq. | Centro | Der., saved per column (the line binds the key in SyncAll).
		line._seg = Kit.CreateSegmented(line, {
			options = AlignOptions(),
			height = 24,
			padding = 8,
			small = true,
			activeKey = "r",
			onSelect = function(al) SetAlignOf(line._key, al) end,
		})
		line._seg.frame:SetPoint("RIGHT", line, "RIGHT", -ALIGN_RIGHT, AlignY())
		NewRule(line)

		-- A press on the line starts the drag of its column (a press that does not move changes nothing).
		line:EnableMouse(true)
		line:SetScript("OnMouseDown", function(_, button)
			if button == "LeftButton" and line._key then drag.Begin(line._pos, nil) end
		end)
		line:SetScript("OnMouseUp", function(_, button)
			if button == "LeftButton" and drag.Active() then drag.Finish(true) end
		end)
		rows[p] = line
	end
	PaintLines = function()
		for p = 1, count do PaintOne(rows[p]) end
	end

	-- The live preview: a header of the shown columns (short texts), and two sample rows, with the trailing tag of the offer grid.
	local previewWrap = CreateFrame("Frame", nil, container)
	previewWrap:SetPoint("TOPLEFT", listBox, "BOTTOMLEFT", PAD, -PREVIEW_GAP)
	previewWrap:SetPoint("TOPRIGHT", listBox, "BOTTOMRIGHT", -PAD, -PREVIEW_GAP)
	Theme.Paint(previewWrap, "inset")
	local previewLbl = Theme.CreateText(previewWrap, "section", 10)
	previewLbl:SetPoint("TOPLEFT", previewWrap, "TOPLEFT", PREVIEW_PAD, -PREVIEW_PAD - 1)
	previewLbl:SetText(CT("cfg_cols_preview"))
	local previewBox = CreateFrame("Frame", nil, previewWrap)
	previewBox:SetPoint("TOPLEFT", previewWrap, "TOPLEFT", PREVIEW_PAD, -(PREVIEW_PAD + PREVIEW_HEAD_H))
	previewBox:SetPoint("TOPRIGHT", previewWrap, "TOPRIGHT", -PREVIEW_PAD, -(PREVIEW_PAD + PREVIEW_HEAD_H))
	local previewBoxH = PREVIEW_HDR_H + (#samples * PREVIEW_ROW_H) + 2
	previewBox:SetHeight(previewBoxH)
	previewBox:SetClipsChildren(true)
	local previewH = 2 * PREVIEW_PAD + PREVIEW_HEAD_H + previewBoxH
	previewWrap:SetHeight(previewH)

	local previewColHdr = CreateFrame("Frame", nil, previewBox)
	previewColHdr:SetHeight(PREVIEW_HDR_H)
	previewColHdr:SetPoint("TOPLEFT", previewBox, "TOPLEFT", 1, -1)
	previewColHdr:SetPoint("TOPRIGHT", previewBox, "TOPRIGHT", -1, -1)
	local hdrBg = previewColHdr:CreateTexture(nil, "BACKGROUND")
	hdrBg:SetAllPoints()
	Agio.Theme.Color(hdrBg, "gridHeader", 0, 0, 0, 0.36)

	local previewRows = {}
	for i = 1, #samples do
		local prow = CreateFrame("Frame", nil, previewBox)
		---@cast prow AgioColumnPreviewRow
		prow:SetHeight(PREVIEW_ROW_H)
		prow:SetPoint("TOPLEFT", previewBox, "TOPLEFT", 1, -(2 + PREVIEW_HDR_H + (i - 1) * PREVIEW_ROW_H))
		prow:SetPoint("TOPRIGHT", previewBox, "TOPRIGHT", -1, -(2 + PREVIEW_HDR_H + (i - 1) * PREVIEW_ROW_H))
		prow._bg = prow:CreateTexture(nil, "BACKGROUND")
		prow._bg:SetAllPoints()
		prow._cells = {}
		if trailing then
			local buyTag = CreateFrame("Frame", nil, prow)
			buyTag:SetSize(56, 17)
			buyTag:SetPoint("RIGHT", -6, 0)
			Theme.Paint(buyTag, "inset")
			local buyTxt = Theme.CreateText(buyTag, "dim", 11)
			buyTxt:SetPoint("CENTER")
			buyTxt:SetText(trailing())
			prow._buyTag = buyTag
		end
		previewRows[i] = prow
	end

	local hdrBtns = {}
	-- Background of a preview header, the only writer of it: hovered, or the highlighted column (dragged or just moved), is the
	-- accent at 0.16, otherwise the idle white 0.04.
	local function PaintHeader(btn)
		local acc = Theme.Token("acc")
		if btn._hovered or btn._lifted then
			Agio.Theme.Color(btn._bg, "fill", acc[1], acc[2], acc[3], 0.16)
		else
			Agio.Theme.Color(btn._bg, "fill", 1, 1, 1, 0.04)
		end
	end
	ctx.InstallHoverSweep(previewColHdr, hdrBtns, PaintHeader)
	-- The header of the highlighted column takes the hover paint, by its key (a fixed column never has the key).
	PaintHeaders = function()
		local key = highlight.Key()
		for i = 1, #hdrBtns do
			local btn = hdrBtns[i]
			btn._lifted = key ~= nil and btn._colKey == key
			PaintHeader(btn)
		end
	end

	-- The meaning of the column at a key, read in the current language (the render runs again on a language change).
	local function MeaningText(key)
		local entry = key and ops.entryOf(key) or nil
		if entry and entry.helpKey then return textOf(entry.helpKey) end
		return ""
	end

	-- The tooltip of a preview header: "<full name>: <meaning>" (the column's own texts, read on every hover).
	local function HeaderTipText(key)
		local entry = ops.entryOf(key)
		if not entry then return nil end
		return Kit.ColumnTipText(NameOf(ops, entry), entry.helpKey and textOf(entry.helpKey) or nil)
	end

	local currentLayout = {}

	-- Lays out the list: the names are fitted to the list width, the lines stack under the lock, and the block's height
	-- follows. Called on every change, on a width change, on a font change and on a theme change (the row height is a token).
	Relayout = function()
		if laying then return end
		laying = true
		-- The title is cut to the room the Reset button and the all-columns control leave, so a long title never overlaps them.
		local cw = container:GetWidth() or 0
		if cw < 200 then cw = FALLBACK_W end
		local room = cw - 2 * PAD - (resetBtn:GetWidth() or 0) - (allSeg.frame:GetWidth() or 0) - (allLabel:GetStringWidth() or 0) - 3 * 8
		Theme.Text.Fit(title, liveTitle(), math.max(40, room))
		local w = listBox:GetWidth() or 0
		if w < 200 then w = FALLBACK_W end
		-- The width of a line's name and meaning: the line's width less the grip, the check, the alignment and the arrows.
		local function TextW(line)
			local segW = line._seg.frame:GetWidth() or 0
			return math.max(40, w - NAME_X - ALIGN_RIGHT - segW - LINE_GAP)
		end
		-- Every shown line is fitted and measured first; the rows then take the tallest content (never less than the skin's row
		-- height), so every row has one height and the drag and the arrows keep their positions.
		local rowH = math.max(Theme.Num("rowh"), LINE_MIN_H)
		local contentH, nameH = {}, {}
		for p = 1, count do
			local line = rows[p]
			if line._key then
				local textW = TextW(line)
				Agio.Theme.Text.Fit(line._name, line._short or "", textW)
				line._desc:SetWidth(textW)
				contentH[p], nameH[p] = ConfigColumns.MeasureRowText(line._name, line._desc, line._hasMeaning == true)
				rowH = math.max(rowH, contentH[p] + 2 * ROW_PAD)
			end
		end
		lineH = rowH
		lockH = lock and rowH or 0
		local y = 0
		local function Place(line)
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -y)
			line:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", 0, -y)
			line:SetHeight(rowH)
			y = y + rowH
		end
		local function PlaceLock(line, name)
			Place(line)
			local alwaysW = Agio.Theme.Text.Measure(line._always, 60) or 60
			Agio.Theme.Text.Fit(line._name, name, math.max(40, w - LOCK_NAME_X - alwaysW - PAD - LINE_GAP))
		end
		if lock then PlaceLock(lock, ops.headerLabel(ops.fixedKey)) end
		for p = 1, count do
			local line = rows[p]
			if line._key then
				Place(line)
				line._seg.frame:SetPoint("RIGHT", line, "RIGHT", -ALIGN_RIGHT, AlignY())
				ConfigColumns.PlaceRowText(line, line._name, line._desc, line._hasMeaning == true, NAME_X, rowH, contentH[p], nameH[p])
			end
		end
		if tail and trailing then PlaceLock(tail, trailing()) end
		listBox:SetHeight(math.max(1, y))
		-- The help line takes its measured height (at least one line of the prototype); the list follows it.
		local listTop = math.floor(HELP_TOP + math.max(HELP_LINE, TextHeight(helpTxt) + HELP_SPACING) + HELP_GAP + 0.5)
		listBox:ClearAllPoints()
		listBox:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -listTop)
		listBox:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, -listTop)

		totalH = listTop + y + PREVIEW_GAP + previewH + PREVIEW_BOTTOM
		container:SetHeight(totalH)
		laying = false
		if SyncPreview then SyncPreview() end
		if totalH ~= lastH then
			lastH = totalH
			if spec.onHeight then spec.onHeight(totalH) end
		end
	end

	-- The preview: the shown columns in their layout, the header cells and two sample rows.
	SyncPreview = function()
		local w = previewBox:GetWidth() or FALLBACK_W
		local buyW = (w < 420) and 48 or 58
		currentLayout = ops.layout(w, trailing and (buyW + 12) or 12)
		-- Only the surplus buttons are hidden: hiding a visible one would clear its hover, and a re-sync keeps it.
		for i = #currentLayout + 1, #hdrBtns do hdrBtns[i]:Hide() end
		for i = 1, #currentLayout do
			local c = currentLayout[i]
			local btn = hdrBtns[i]
			if not btn then
				btn = CreateFrame("Button", nil, previewColHdr)
				---@cast btn AgioColumnHeaderButton
				btn:SetHeight(PREVIEW_HDR_H - 2)
				btn._bg = btn:CreateTexture(nil, "BACKGROUND")
				btn._bg:SetAllPoints()
				btn._lbl = Theme.CreateText(btn, "section", 9)
				btn._lbl:SetPoint("LEFT", 6, 0)
				btn._lbl:SetPoint("RIGHT", -6, 0)
				btn._lbl:SetWordWrap(false)
				ctx.InstallHoverCell(btn, PaintHeader)
				Kit.InstallColumnTip(btn, function() return HeaderTipText(btn._colKey) end)
				hdrBtns[i] = btn
				PaintHeader(btn) -- the idle paint of a new header; a hover repaints it through InstallHoverCell
			end
			btn._colKey = c.key
			btn:ClearAllPoints()
			btn:SetPoint("LEFT", previewColHdr, "LEFT", c.x, 0)
			btn:SetWidth(c.width)
			-- SetAlign re-lays out the label when only the alignment changed, so a text that did not change still follows it.
			Agio.Theme.Text.SetAlign(btn._lbl, c.align)
			btn._lbl:SetText(c.label)
			btn:Show()
		end
		for i = 1, #previewRows do
			local prow = previewRows[i]
			local sample = samples[i]
			if prow._buyTag then prow._buyTag:SetWidth(buyW) end
			Agio.Theme.Stripe(prow._bg, i % 2 == 0, 0.22, 0.10)
			for j = 1, #prow._cells do prow._cells[j]:Hide() end
			for j = 1, #currentLayout do
				local c = currentLayout[j]
				local cell = prow._cells[j]
				if not cell then
					cell = Theme.CreateText(prow, "text", 12)
					cell:SetWordWrap(false)
					prow._cells[j] = cell
				end
				cell:ClearAllPoints()
				cell:SetPoint("LEFT", prow, "LEFT", c.x, 0)
				cell:SetWidth(c.width)
				Agio.Theme.Text.SetAlign(cell, c.align)
				Agio.Theme.Text.SetComposed(cell, function() return formatPreview(c.key, sample) end)
				cell:Show()
			end
		end
		PaintHeaders()
	end

	-- Every line and the lock show the column at their position in the current order, with its checkbox, its arrows and its
	-- dimming; then the layout follows.
	SyncAll = function()
		local order = ops.order()
		for p = 1, count do
			local line = rows[p]
			local key = order[p]
			line._key = key
			local entry = key and ops.entryOf(key) or nil
			if entry then
				local on = ops.isEnabled(key) == true
				line._short = textOf(entry.labelKey)
				line._fullName = NameOf(ops, entry)
				line._fullHelp = entry.helpKey and textOf(entry.helpKey) or ""
				line._hasMeaning = line._fullHelp ~= ""
				Agio.Theme.Text.SetComposed(line._desc, function() return MeaningText(line._key) end)
				line._chk:SetChecked(on)
				Theme.Text.Apply(line._name, "body", on and "text" or "muted")
				line._up._enabled = p > 1
				line._down._enabled = p < #order
				line._seg:SetSelected(ops.alignOf(key), true)
				line:Show()
			else
				line:Hide()
			end
		end
		allSeg:SetSelected(CommonAlign(), true)
		PaintLines()
		Relayout()
	end

	-- A checkbox: the column is shown or hidden. A refused change (the last visible column) says so in a toast; the box then
	-- shows the state that stayed.
	ToggleKey = function(key)
		if not key then return end
		local ok = ops.toggle(key)
		if ok == false then
			Kit.Notify(CT("cfg_cols_keep_one"), "warn")
		end
		SyncAll()
	end

	-- An arrow: the column at position `from` moves to `to`, one step among the movable columns. Out of range is inert.
	MoveRow = function(from, to)
		local order = ops.order()
		local n = #order
		if from < 1 or from > n or to < 1 or to > n or from == to then return end
		local key = order[from]
		if ops.move(from, to) == false then return end
		SyncAll()
		-- The moved column flashes at its new place (and its preview header), so the eye follows it.
		highlight.Flash(key)
	end

	-- An alignment choice writes the column's alignment (ops.setAlign); a refused one leaves the line as it was.
	SetAlignOf = function(key, al)
		if not key then return end
		if ops.setAlign(key, al) == false then return end
		SyncAll()
	end

	-- The all-columns choice: every movable column takes the alignment (a refused one stays as it was), then the block re-reads them.
	SetAllAlign = function(al)
		for _, entry in ipairs(ops.catalog()) do
			ops.setAlign(entry.key, al)
		end
		SyncAll()
	end

	-- The alignment every movable column shares, or "" when they differ (or there is none): no option of the all-columns control is marked then.
	CommonAlign = function()
		local common = nil
		for _, entry in ipairs(ops.catalog()) do
			local al = ops.alignOf(entry.key)
			if common == nil then
				common = al
			elseif al ~= common then
				return ""
			end
		end
		return common or ""
	end

	-- The drag of the lines: the place under the cursor is where the column lands; a drop moves it (ops.move) and the block
	-- settles. A line between two places shows an insert line. The poll of the list runs only while the list is shown.
	local insertLine = listBox:CreateTexture(nil, "OVERLAY")
	insertLine:SetHeight(2)
	insertLine:Hide()
	local function DrawInsert()
		local idx, from = drag.Target(), drag.From()
		if idx == from then
			insertLine:Hide()
			return
		end
		local slots = (idx > from) and idx or (idx - 1)
		local y = -(lockH + slots * lineH)
		local acc = Theme.Token("acc")
		Agio.Theme.Color(insertLine, "line", acc[1], acc[2], acc[3], 0.95)
		insertLine:ClearAllPoints()
		insertLine:SetPoint("TOPLEFT", listBox, "TOPLEFT", PAD, y)
		insertLine:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -PAD, y)
		insertLine:Show()
	end
	drag = ConfigColumns.NewReorder({
		paint = function(phase)
			if phase == "track" then
				DrawInsert()
			elseif phase == "begin" then
				-- The press highlights the dragged column by its key; the fixed column is no line and never gets here.
				local line = rows[drag.From()]
				highlight.Begin(line and line._key or nil)
			elseif phase == "end" then
				insertLine:Hide()
				highlight.Clear()
			end
		end,
		move = function(src, dst) ops.move(src, dst) end,
		settle = function()
			SyncAll()
			ctx.RecomputeHover(rows, count, PaintOne)
		end,
	})
	-- The highlight repaints the lines and the preview headers; a look change or a language change ends a drag and a flash.
	highlight = ConfigColumns.NewHighlight(function()
		PaintLines()
		PaintHeaders()
	end)
	ConfigColumns.OnLookChange(function()
		drag.Finish(false)
		highlight.Clear()
	end)
	-- The line under the cursor (the place the drag would take) and whether it is not the pressed line. nil when the
	-- client cannot tell where the cursor is.
	local function LocateDrag()
		local scale = listBox:GetEffectiveScale()
		local topY = listBox:GetTop()
		if not scale or scale <= 0 or not topY or not _G.GetCursorPosition or lineH <= 0 then return nil end
		local cursorY = select(2, _G.GetCursorPosition()) / scale
		local idx = math.floor((topY - lockH - cursorY) / lineH) + 1
		idx = math.max(1, math.min(count, idx))
		return idx, idx ~= drag.From()
	end
	ctx.InstallHoverSweep(listBox, rows, PaintOne, function() drag.Poll(LocateDrag) end)
	-- A hidden page ends the drag and the flash (no line is highlighted while the list is not shown).
	listBox:SetScript("OnHide", function()
		drag.Finish(false)
		highlight.Clear()
	end)

	resetBtn:SetScript("OnClick", function()
		drag.Finish(false)
		highlight.Clear()
		ops.reset()
		SyncAll()
	end)
	listBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(listBox, "config.cols.list", Relayout)
	end)
	previewBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(previewBox, "config.cols.preview", SyncPreview)
	end)
	Theme.OnFontsChanged(function() Relayout() end)
	-- The fixed column's name and the list follow a language or palette change at once.
	Theme.OnChange(function() SyncAll() end)

	SyncAll()
	if spec.live ~= false then
		local syncers = spec.syncers or ctx.configControlSyncers
		if syncers then syncers[#syncers + 1] = SyncAll end
	end
	return container, totalH, SyncAll
end

return ConfigColumns
