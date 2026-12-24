-- GridHScroll: horizontal navigation for the column grids. When the columns are wider than the visible area, the first
-- column (the item name) stays pinned on the left and the other columns scroll inside a clipped view, with a slim
-- horizontal bar at the bottom. Shift + mouse wheel scrolls too. When everything fits, the grid keeps its layout and
-- the bar stays hidden. A grid places its scrolling cells at GridHScroll.CellX; this module owns only widths and offsets.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local GridHScroll = {}
Agio.UI.GridHScroll = GridHScroll

--- Height of the horizontal bar, in pixels.
GridHScroll.BAR_H = 6
--- Pixels moved by one notch of the wheel (Shift + wheel).
GridHScroll.WHEEL_STEP = 40

local MIN_THUMB_W = 14

--- Splits the visible width between the pinned first column and the scrolling columns.
---@param firstMin number minimum width of the pinned first column
---@param scrollWidths number[] widths of the scrolling columns (every column after the first)
---@param availW number visible width of the grid
---@return table plan { fits, fixedW, viewW, contentW, maxOffset }
function GridHScroll.Plan(firstMin, scrollWidths, availW)
	local scrollW = 0
	for _, w in ipairs(scrollWidths) do
		scrollW = scrollW + w
	end
	if firstMin + scrollW <= availW then
		return { fits = true, fixedW = availW - scrollW, viewW = scrollW, contentW = availW, maxOffset = 0 }
	end
	local viewW = math.max(1, availW - firstMin)
	return {
		fits = false,
		fixedW = firstMin,
		viewW = viewW,
		contentW = firstMin + scrollW,
		maxOffset = math.max(0, scrollW - viewW),
	}
end

--- Offset kept inside [0, maxOffset].
---@param offset number|nil
---@param maxOffset number
---@return number
function GridHScroll.ClampOffset(offset, maxOffset)
	local max = math.max(0, tonumber(maxOffset) or 0)
	return math.max(0, math.min(tonumber(offset) or 0, max))
end

--- X of a scrolling cell inside its clipped view, which starts at the right edge of the pinned column.
---@param colX number left edge of the column measured from the grid's left edge
---@param fixedW number width of the pinned column
---@param offset number current horizontal offset
---@return number
function GridHScroll.CellX(colX, fixedW, offset)
	return colX - fixedW - offset
end

local lastReport = {}

--- Logs (debug, grid.hscroll) the layout of a grid whenever its visibility or content width changes.
---@param grid string name of the grid
---@param plan table result of GridHScroll.Plan
function GridHScroll.Report(grid, plan)
	local last = lastReport[grid]
	if last and last.visible == (not plan.fits) and last.contentWidth == plan.contentW then
		return
	end
	lastReport[grid] = { visible = not plan.fits, contentWidth = plan.contentW }
	Agio.Log("debug", "grid", "hscroll", "horizontal scroll layout", {
		grid = grid,
		visible = not plan.fits,
		contentWidth = plan.contentW,
	})
end

--- Slim horizontal scroll bar: a track with a thumb. Click or drag on the track to move the view.
---@param parent table frame the bar sits in (its bottom edge is anchored by the grid)
---@param opts table|nil { onScroll = fun(offset: number) }
---@return table bar
function GridHScroll.CreateBar(parent, opts)
	local cfg = type(opts) == "table" and opts or {}
	local Theme = Agio.Theme
	---@class AgioGridHScrollBar: Frame
	local bar = _G.CreateFrame("Frame", nil, parent)
	bar:SetHeight(GridHScroll.BAR_H)
	bar:EnableMouse(true)

	local track = bar:CreateTexture(nil, "BACKGROUND")
	track:SetAllPoints()
	local thumb = bar:CreateTexture(nil, "OVERLAY")
	thumb:SetHeight(GridHScroll.BAR_H)

	local st = { content = 0, view = 1, offset = 0, maxOffset = 0, dragging = false }

	local function Paint()
		local acc = Theme and Theme.Token("acc")
		if not acc then
			return
		end
		-- The prototype's scroll bar: the accent on a faint white track, as the vertical one.
		Theme.Color(track, "track", 1, 1, 1, 0.05)
		Theme.Color(thumb, "thumb", acc[1], acc[2], acc[3], 0.8)
	end

	local function Render()
		local trackW = bar:GetWidth() or 0
		local thumbW = trackW
		if st.content > st.view and trackW > 0 then
			thumbW = math.max(MIN_THUMB_W, math.min(trackW, trackW * st.view / st.content))
		end
		local travel = math.max(0, trackW - thumbW)
		local x = st.maxOffset > 0 and travel * st.offset / st.maxOffset or 0
		thumb:SetWidth(thumbW)
		thumb:ClearAllPoints()
		thumb:SetPoint("LEFT", bar, "LEFT", x, 0)
	end

	---@param offset number
	---@param silent boolean|nil true when the caller already moved the content
	function bar:SetOffset(offset, silent)
		local clamped = GridHScroll.ClampOffset(offset, st.maxOffset)
		local changed = clamped ~= st.offset
		st.offset = clamped
		Render()
		if changed and not silent and type(cfg.onScroll) == "function" then
			cfg.onScroll(clamped)
		end
	end

	function bar:GetOffset()
		return st.offset
	end

	function bar:GetMaxOffset()
		return st.maxOffset
	end

	---@param contentW number full width of the scrolling columns
	---@param viewW number width of the clipped view
	function bar:SetRange(contentW, viewW)
		st.content = math.max(0, contentW or 0)
		st.view = math.max(1, viewW or 1)
		st.maxOffset = math.max(0, st.content - st.view)
		bar:SetOffset(st.offset, true)
	end

	bar:SetScript("OnMouseDown", function(_, button)
		if button == "LeftButton" then
			st.dragging = true
		end
	end)
	bar:SetScript("OnMouseUp", function()
		st.dragging = false
	end)
	bar:SetScript("OnHide", function()
		st.dragging = false
	end)
	-- While the button is held, the thumb follows the cursor: its centre sits under the pointer.
	bar:SetScript("OnUpdate", function()
		if not st.dragging or st.maxOffset <= 0 or not _G.GetCursorPosition then
			return
		end
		local trackW = bar:GetWidth() or 0
		local left = bar:GetLeft()
		local scale = bar:GetEffectiveScale()
		if not left or not scale or scale <= 0 or trackW <= 0 then
			return
		end
		local cursorX = _G.GetCursorPosition() / scale
		local thumbW = math.max(MIN_THUMB_W, math.min(trackW, trackW * st.view / st.content))
		local travel = math.max(1, trackW - thumbW)
		local ratio = (cursorX - left - thumbW / 2) / travel
		bar:SetOffset(ratio * st.maxOffset)
	end)

	if Theme and Theme.OnChange then
		Theme.OnChange(Paint)
	end
	Paint()
	Render()
	bar:Hide()
	return bar
end

return GridHScroll
