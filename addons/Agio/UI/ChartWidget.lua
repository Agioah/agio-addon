local Agio = _G.Agio or {}
_G.Agio = Agio

local ChartWidget = {}
Agio.UI.ChartWidget = ChartWidget

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("core", {
		chart_empty = { es = "Sin historial suficiente", en = "Not enough history yet" },
		chart_account = { es = "Cuenta", en = "Account" },
		chart_character = { es = "Personaje", en = "Character" },
		chart_character_avg = { es = "Media por personaje", en = "Average per character" },
		chart_min = { es = "Mínimo", en = "Minimum" },
		chart_market = { es = "Mercado", en = "Market" },
		chart_long_term = { es = "Histórico", en = "Historical" },
	})
end

-- A real value is shown as money; a missing one as "—" (never as 0).
local function ValueText(v)
	if type(v) == "number" and v > 0 then
		return Agio.Money.FormatCompact(v)
	end
	return "—"
end

-- x-axis text of a point: axisLabel (7D days) when the point has one, otherwise label. The tooltip always reads label.
local function AxisText(point)
	return tostring(point.axisLabel or point.label or "")
end

local PLOT_PAD_L = 8
local PLOT_PAD_R = 8
local PLOT_PAD_T = 8
local PLOT_PAD_B = 16
-- The room of the value labels at the left of the plot (yLabels), and the step count of the value axis.
local VALUE_LABEL_PAD_L = 44
local VALUE_TICKS_MAX = 6

-- The hover readout: its inset and the room between its lines.
local TIP_PAD_X = 6
local TIP_PAD_Y = 5
local TIP_LINE_GAP = 3

--- The round values of the value axis over [lo, hi]: at most six, on the steps 1, 2 or 5 times a power of ten, inside the
--- range (the prototype's axisTicks).
---@param lo number
---@param hi number
---@return number[]
local function AxisTicks(lo, hi)
	local x = (hi - lo) / 3
	if not (x > 0) then
		return {}
	end
	local p = 10 ^ math.floor(math.log(x) / math.log(10))
	local f = x / p
	local step = (f <= 1 and 1 or f <= 2 and 2 or f <= 5 and 5 or 10) * p
	local out = {}
	local i = math.ceil(lo / step)
	while i * step <= hi and #out < VALUE_TICKS_MAX do
		out[#out + 1] = i * step
		i = i + 1
	end
	return out
end

-- A measured size of a text; 0 when the client gives none.
local function Num(v)
	return tonumber(v) or 0
end

local SMOOTH_MIN_POINTS = 3
local SMOOTH_MAX_POINTS = 40
local SMOOTH_SUB_SEGMENTS = 2

-- The series lines read as 2 px, as the prototype's chart (A.chart: stroke-width 2 for every series): the soft edges of a
-- line take a part of its thickness.
local THICKNESS_PRIMARY = 3
local THICKNESS_SECONDARY = 3
local THICKNESS_HISTORICAL = 3

-- A plain chart (opts.plain) is the prototype's A.chart as it is: a 200-unit box whose highest value stands 20 units under
-- the top and whose lowest one 10 units over the bottom, with three grid lines between them; its axis texts are under it.
local PLAIN_TOP, PLAIN_BOTTOM = 0.10, 0.05
local PLAIN_GRID = { 0.2625, 0.475, 0.6875 }
local PLAIN_AXIS_H = 20
local PLAIN_LABEL_GAP = 6

---@param p0 number
---@param p1 number
---@param p2 number
---@param p3 number
---@param t number
---@return number
local function CatmullRomClamped(p0, p1, p2, p3, t)
	local t2 = t * t
	local t3 = t2 * t
	local val = 0.5 * (
		(2 * p1)
		+ (-p0 + p2) * t
		+ (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
		+ (-p0 + 3 * p1 - 3 * p2 + p3) * t3
	)
	local lo = (p1 < p2) and p1 or p2
	local hi = (p1 > p2) and p1 or p2
	if val < lo then
		return lo
	end
	if val > hi then
		return hi
	end
	return val
end

---@param series table
---@return number
local function CountLongTermPoints(series)
	local n = 0
	for i = 1, #series do
		local v = series[i].longTerm
		if type(v) == "number" and v > 0 then
			n = n + 1
		end
	end
	return n
end

-- The points that carry a value. A gap (an hourly slot with no reading) carries none and does not count toward a curve.
---@param series table
---@return number
local function CountValuedPoints(series)
	local n = 0
	for i = 1, #series do
		local pt = series[i]
		if type(pt.account) == "number" or type(pt.character) == "number" or type(pt.lowest) == "number"
			or type(pt.typical) == "number" or type(pt.longTerm) == "number" then
			n = n + 1
		end
	end
	return n
end

---@param series table
---@param isGold boolean
---@param visible table|nil
---@param longTermRef number|nil
---@return number|nil, number|nil
local function ComputeBounds(series, isGold, visible, longTermRef)
	local minV, maxV = math.huge, -math.huge
	local showLowest = not visible or visible.lowest ~= false
	local showTypical = not visible or visible.typical ~= false
	local showLongTerm = not visible or visible.longTerm ~= false

	for i = 1, #series do
		local pt = series[i]
		local vals
		if isGold then
			vals = { pt.account, pt.character }
		else
			vals = {}
			if showLowest then vals[#vals + 1] = pt.lowest end
			if showTypical then vals[#vals + 1] = pt.typical end
			if showLongTerm then vals[#vals + 1] = pt.longTerm end
		end
		for j = 1, #vals do
			local v = vals[j]
			if type(v) == "number" and (isGold or v > 0) then
				if v < minV then minV = v end
				if v > maxV then maxV = v end
			end
		end
	end

	if not isGold and showLongTerm and type(longTermRef) == "number" and longTermRef > 0
		and CountLongTermPoints(series) < 2 then
		if longTermRef < minV then minV = longTermRef end
		if longTermRef > maxV then maxV = longTermRef end
	end

	if minV == math.huge then
		return nil, nil
	end

	if maxV <= minV then
		local delta = math.max(100, math.floor(math.abs(minV) * 0.05))
		minV = math.max(0, minV - delta)
		maxV = maxV + delta
		return minV, maxV
	end

	-- 8% vertical padding so curves never touch the top or bottom borders.
	local pad = math.max(1, math.floor((maxV - minV) * 0.08))
	minV = math.max(0, minV - pad)
	maxV = maxV + pad
	return minV, maxV
end

-- Native WoW Forever chart built on recycled plot:CreateLine() pools (anti-aliased lines).
-- The hover readout (crosshair, dot and value box) follows the cursor on every chart.
---@class AgioChartFrame: Frame
---@field SetData fun(self: AgioChartFrame, points: table, minPoints?: integer, opts?: table)
---@field SetVisibleSeries fun(self: AgioChartFrame, visible: table)
---@field HasHistory fun(self: AgioChartFrame): boolean

--- The options of a chart (all optional; the defaults are the chart of the price panels):
--- frame = false: no inset frame behind the chart.
--- sparkline = true: one 2 px accent line of the account series, straight segments, no grid, no axis labels, no fill and no plot
--- padding (the aside's 7-day line).
--- axisLabels = "all": every point gets its own x-axis label (its axisLabel, else its label), instead of three.
--- yLabels = true: the value axis is labelled: a grid line at each round value of the range, with its text at the left of the
--- plot (opts.yFormat(value) gives the text, the money of the value by default). Without it the grid is three plain lines.
--- plain = true: no frame and no plot padding, straight segments, the grid and the value range of the prototype's chart.
--- area = false: no fill under the account line (the gold chart fills it at 10 % by default).
---@param parent Frame
---@param opts table|nil
---@return AgioChartFrame
function ChartWidget.Create(parent, opts)
	opts = type(opts) == "table" and opts or {}
	local Theme = Agio.Theme
	-- The layout and the look of this chart: its plot padding, whether it draws straight segments, the labels and the fill.
	local style = {
		sparkline = opts.sparkline == true,
		plain = opts.plain == true,
		straight = opts.sparkline == true or opts.plain == true,
		allLabels = opts.axisLabels == "all" and opts.sparkline ~= true,
		fill = opts.sparkline ~= true and opts.area ~= false,
		yLabels = opts.yLabels == true and opts.sparkline ~= true,
		yFormat = type(opts.yFormat) == "function" and opts.yFormat or function(v)
			return Agio.Money.FormatCompact(v)
		end,
		padL = (opts.sparkline == true or opts.plain == true) and 0 or (opts.yLabels == true and VALUE_LABEL_PAD_L or PLOT_PAD_L),
		padR = (opts.sparkline == true or opts.plain == true) and 0 or PLOT_PAD_R,
		padT = (opts.sparkline == true or opts.plain == true) and 0 or PLOT_PAD_T,
		padB = opts.sparkline == true and 0 or (opts.plain == true and PLAIN_AXIS_H or PLOT_PAD_B),
	}
	local frame = CreateFrame("Frame", nil, parent) --[[@as AgioChartFrame]]
	if opts.frame ~= false and not style.plain then
		Theme.Paint(frame, "inset")
	end
	frame:EnableMouse(true)

	local plot = CreateFrame("Frame", nil, frame)
	plot:SetPoint("TOPLEFT", frame, "TOPLEFT", style.padL, -style.padT)
	plot:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -style.padR, style.padB)

	local linePool = {}
	local activeLines = 0
	local areaPool = {}
	local activeArea = 0
	local gridLines = {}
	local dataSeries = {}
	local xCoords = {}
	local requiredPoints = 2 -- SetData(points, 1) lets a single gold movement show as a marker
	local valuedCount = 0 -- the points of dataSeries that carry a value (see CountValuedPoints)
	local visibleSeries = { lowest = true, typical = true, longTerm = true }
	local longTermRef = nil
	local characterLabelKey = "chart_character"

	-- The reveal of a new item, and of the chart when its window opens (Agio.Motion). The lines are the pieces the last Redraw
	-- laid out: the reveal shows them up to a moving x, so nothing is drawn again per frame. The area's strips fade together
	-- through the alpha of their colour (SetAlpha would multiply it a second time in the client). A redraw (resize, theme,
	-- series toggle) keeps the reveal's current share, it never starts one.
	local LINE_REVEAL_DUR, AREA_REVEAL_DUR = 1.0, 0.9
	local linePieces = {} -- { ln, lo, hi, shown } of the last Redraw, in plot pixels
	local revealX = 1 -- the share of the lines shown, 0 to 1
	local areaShare = 1 -- the share of the area's alpha, 0 to 1
	local areaBase = {} -- strip texture -> its own colour { r, g, b, a }
	local plotWidth = 0 -- the plot width of the last Redraw
	local revealed = nil -- the data identity of the item last revealed here; empty data never changes it
	local revealPending = false -- a reveal is owed (a different item got its points, or the window closed); see TryReveal
	local areaOwner = {} -- the progress run of the area (a table: its hide does not end it, the run is short)

	for i = 1, 3 do
		local g = plot:CreateTexture(nil, "BACKGROUND")
		if style.plain then
			Agio.Theme.Color(g, "rule")
		else
			Agio.Theme.Color(g, "mark", 1, 1, 1, 0.08)
		end
		g:SetHeight(1)
		g:Hide()
		gridLines[i] = g
	end
	-- The value axis of yLabels: a grid line and a text per round value, created on demand and hidden when unused.
	local valueTicks = {}

	local labelGap = style.plain and PLAIN_LABEL_GAP or 3
	local function CreateAxisText()
		if style.plain then
			return Theme.CreateText(frame, "fine", "muted")
		end
		return Theme.CreateText(frame, "muted", 9)
	end
	local xLblStart = CreateAxisText()
	xLblStart:SetJustifyH("LEFT")
	xLblStart:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -labelGap)

	local xLblMid = CreateAxisText()
	xLblMid:SetJustifyH("CENTER")
	xLblMid:SetPoint("TOP", plot, "BOTTOM", 0, -labelGap)

	local xLblEnd = CreateAxisText()
	xLblEnd:SetJustifyH("RIGHT")
	xLblEnd:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -labelGap)

	-- The x-axis label of each point under axisLabels = "all" (created on demand, hidden when the series is shorter).
	local pointLabels = {}

	local crossV = plot:CreateTexture(nil, "OVERLAY", nil, 5)
	Agio.Theme.Color(crossV, "mark", 1, 1, 1, 0.45)
	crossV:SetWidth(1)
	crossV:Hide()

	local dot = plot:CreateTexture(nil, "OVERLAY", nil, 6)
	Agio.Theme.Color(dot, "mark", 0.047, 0.824, 0.616, 1)
	dot:SetSize(7, 7)
	dot:Hide()

	-- The marker of a curve with one point (shown until the next redraw, not on hover).
	local soloDot = plot:CreateTexture(nil, "OVERLAY", nil, 6)
	soloDot:SetSize(7, 7)
	soloDot:Hide()

	local emptyLbl = Theme.CreateText(frame, "muted", 10)
	emptyLbl:SetPoint("CENTER", 0, 0)
	emptyLbl:SetText(Agio.Strings.T("core", "chart_empty"))
	emptyLbl:Hide()

	-- The hover readout: a title (the time or the day of the point) and up to three lines under it. Its box is sized to
	-- the texts shown at the current text scale; a line with no text is hidden.
	local tip = CreateFrame("Frame", nil, frame)
	tip:SetFrameLevel(frame:GetFrameLevel() + 15)
	Theme.Paint(tip, "popup", { kind = "box" })
	tip:Hide()

	local tipRows = {
		Theme.CreateText(tip, "accent", 10),
		Theme.CreateText(tip, "text", 10),
		Theme.CreateText(tip, "dim", 10),
		Theme.CreateText(tip, "dim", 9),
	}

	local function HideHover()
		crossV:Hide()
		dot:Hide()
		tip:Hide()
	end

	-- Sets the readout texts one under the other (an empty text is hidden) and sizes the box to them.
	---@param texts string[]  the title and the lines, in order
	local function SetTipTexts(texts)
		local y = TIP_PAD_Y
		local maxW = 0
		for i = 1, #tipRows do
			local fs = tipRows[i]
			local text = texts[i] or ""
			fs:ClearAllPoints()
			if text == "" then
				fs:Hide()
			else
				fs:SetText(text)
				fs:SetPoint("TOPLEFT", tip, "TOPLEFT", TIP_PAD_X, -y)
				fs:Show()
				y = y + math.ceil(Num(fs:GetStringHeight())) + TIP_LINE_GAP
				maxW = math.max(maxW, Num(fs:GetStringWidth()))
			end
		end
		tip:SetSize(math.ceil(maxW) + 2 * TIP_PAD_X, y - TIP_LINE_GAP + TIP_PAD_Y)
	end

	local function AcquireLine()
		activeLines = activeLines + 1
		local ln = linePool[activeLines]
		if ln then
			return ln
		end
		if not plot.CreateLine then
			return nil
		end

		local ok, created = Agio.SafeCall("chart", "createLine", plot.CreateLine, plot, nil, "OVERLAY", nil, 2)
		if not ok or not created then
			return nil
		end

		local texOk = false
		if created.SetTexture then
			local linePath = Agio.Theme and Agio.Theme.Icons and Agio.Theme.Icons.Get("chart_line") or ""
			texOk = Agio.SafeCall("chart", "setLineTexture", created.SetTexture, created, linePath)
		end
		created._useColorTexture = not texOk
		linePool[activeLines] = created
		return created
	end

	local function HideUnusedLines()
		for i = activeLines + 1, #linePool do
			linePool[i]:Hide()
		end
	end

	local AREA_STRIP_W = 1 -- px of one column of the filled area under a curve (pixel-snapped, no overlap: a flat fill)

	local function AcquireAreaStrip()
		activeArea = activeArea + 1
		local tex = areaPool[activeArea]
		if tex then
			return tex
		end
		if not plot.CreateTexture then
			return nil
		end
		tex = plot:CreateTexture(nil, "BACKGROUND", nil, 1)
		if not tex then
			return nil
		end
		areaPool[activeArea] = tex
		return tex
	end

	local function HideUnusedArea()
		for i = activeArea + 1, #areaPool do
			areaPool[i]:Hide()
		end
	end

	local function HideValueTicks()
		for i = 1, #valueTicks do
			valueTicks[i].line:Hide()
			valueTicks[i].label:Hide()
		end
	end

	local function ClearAxes()
		for i = 1, 3 do
			gridLines[i]:Hide()
		end
		HideValueTicks()
		xLblStart:SetText("")
		xLblMid:SetText("")
		xLblEnd:SetText("")
		for i = 1, #pointLabels do
			pointLabels[i]:Hide()
		end
	end

	local function DrawSegment(x1, y1, x2, y2, r, g, b, a, thickness)
		local ln = AcquireLine()
		if not ln then
			return
		end
		if ln._useColorTexture then
			Agio.Theme.Color(ln, "mark", r, g, b, a)
		else
			ln:SetVertexColor(r, g, b, a)
		end
		ln:SetThickness(thickness)
		ln:SetStartPoint("BOTTOMLEFT", plot, x1, y1)
		ln:SetEndPoint("BOTTOMLEFT", plot, x2, y2)
		ln:Show()
		linePieces[#linePieces + 1] = { ln = ln, lo = math.min(x1, x2), hi = math.max(x1, x2), shown = true }
	end

	-- Draws one field as a curve. A point with no value (a gap: an hour or a bucket with no reading) breaks the line, so each run
	-- of consecutive values is drawn on its own; a run of one value is a short mark, so an isolated reading still shows.
	local function DrawRun(valid, r, g, b, a, thickness)
		local count = #valid
		local useSmooth = (not style.straight) and (count >= SMOOTH_MIN_POINTS and count <= SMOOTH_MAX_POINTS)
		for k = 1, count - 1 do
			local p1 = valid[k]
			local p2 = valid[k + 1]
			if not useSmooth then
				DrawSegment(p1.x, p1.y, p2.x, p2.y, r, g, b, a, thickness)
			else
				local p0 = valid[k - 1] or p1
				local p3 = valid[k + 2] or p2
				local prevX, prevY = p1.x, p1.y
				for s = 1, SMOOTH_SUB_SEGMENTS do
					local t = s / SMOOTH_SUB_SEGMENTS
					local sx = p1.x + (p2.x - p1.x) * t
					local sy = (s == SMOOTH_SUB_SEGMENTS)
						and p2.y
						or CatmullRomClamped(p0.y, p1.y, p2.y, p3.y, t)
					DrawSegment(prevX, prevY, sx, sy, r, g, b, a, thickness)
					prevX, prevY = sx, sy
				end
			end
		end
	end

	local function DrawCurve(points, field, r, g, b, a, thickness, plotW, plotH, minV, span, positiveOnly)
		local total = #points
		if total < 2 then
			return
		end

		local denom = total - 1
		local run = {}
		local function Flush()
			if #run == 1 then
				local p = run[1]
				local x1 = math.max(0, p.x - 2)
				local x2 = math.min(plotW, p.x + 2)
				DrawSegment(x1, p.y, x2, p.y, r, g, b, a, thickness)
			elseif #run >= 2 then
				DrawRun(run, r, g, b, a, thickness)
			end
			run = {}
		end
		for i = 1, total do
			local v = points[i][field]
			if type(v) == "number" and ((not positiveOnly) or v > 0) then
				local px = ((i - 1) / denom) * plotW
				local py = ((v - minV) / span) * plotH
				run[#run + 1] = { x = px, y = py }
				if field == "lowest" or field == "account" or not xCoords[i] then
					xCoords[i] = { x = px, y = py }
				end
			else
				Flush()
			end
		end
		Flush()
	end

	-- The polyline samples of one run, smoothed like the drawn curve (the segment midpoints keep the same shape).
	local function SamplePolyline(run)
		local count = #run
		local useSmooth = (not style.straight) and (count >= SMOOTH_MIN_POINTS and count <= SMOOTH_MAX_POINTS)
		if not useSmooth then
			return run
		end
		local out = { run[1] }
		for k = 1, count - 1 do
			local p1 = run[k]
			local p2 = run[k + 1]
			local p0 = run[k - 1] or p1
			local p3 = run[k + 2] or p2
			for s = 1, SMOOTH_SUB_SEGMENTS do
				local t = s / SMOOTH_SUB_SEGMENTS
				local sx = p1.x + (p2.x - p1.x) * t
				local sy = (s == SMOOTH_SUB_SEGMENTS)
					and p2.y
					or CatmullRomClamped(p0.y, p1.y, p2.y, p3.y, t)
				out[#out + 1] = { x = sx, y = sy }
			end
		end
		return out
	end

	-- Fills the area between a curve and the bottom of the plot with thin vertical strips (the prototype's .area path).
	local function FillRun(run, r, g, b, alpha, plotW)
		if #run < 2 then
			return
		end
		local poly = SamplePolyline(run)
		local firstX, lastX = poly[1].x, poly[#poly].x
		if lastX - firstX < 0.5 then
			return
		end
		local xStart = math.max(0, firstX)
		local xEnd = math.min(plotW, lastX)
		local seg = 1
		local function YAt(px)
			while seg < #poly - 1 and poly[seg + 1].x < px do
				seg = seg + 1
			end
			local a, b2 = poly[seg], poly[seg + 1]
			if not a or not b2 then
				return 0
			end
			local dx = b2.x - a.x
			if dx <= 0 then
				return a.y
			end
			local t = (px - a.x) / dx
			if t < 0 then
				t = 0
			elseif t > 1 then
				t = 1
			end
			return a.y + (b2.y - a.y) * t
		end
		local colStart = math.max(0, math.floor(xStart))
		local colEnd = math.ceil(xEnd)
		for col = colStart, colEnd - 1 do
			local px = math.min(xEnd, math.max(xStart, col + 0.5))
			local h = YAt(px)
			if h > 0.5 then
				local tex = AcquireAreaStrip()
				if tex then
					areaBase[tex] = { r, g, b, alpha }
					Agio.Theme.Color(tex, "mark", r, g, b, alpha * areaShare)
					tex:ClearAllPoints()
					tex:SetSize(AREA_STRIP_W, h)
					tex:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", col, 0)
					tex:Show()
				end
			end
		end
	end

	-- Draws the filled area under a field of the series (one fill per run of consecutive values, gaps break it).
	local function DrawArea(points, field, r, g, b, alpha, plotW, plotH, minV, span, positiveOnly)
		local total = #points
		if total < 2 then
			return
		end
		local denom = total - 1
		local run = {}
		local function Flush()
			FillRun(run, r, g, b, alpha, plotW)
			run = {}
		end
		for i = 1, total do
			local v = points[i][field]
			if type(v) == "number" and ((not positiveOnly) or v > 0) then
				local px = ((i - 1) / denom) * plotW
				local py = ((v - minV) / span) * plotH
				run[#run + 1] = { x = px, y = py }
			else
				Flush()
			end
		end
		Flush()
	end

	local DASH_LEN = 6
	local DASH_GAP = 4

	-- Draws one field as a dashed curve (the character gold line): consecutive values form a run, gaps break it.
	local function DrawDashedCurve(points, field, r, g, b, a, thickness, plotW, plotH, minV, span)
		local total = #points
		if total < 2 then
			return
		end
		local denom = total - 1
		local run = {}
		local function Flush()
			for k = 1, #run - 1 do
				local p1, p2 = run[k], run[k + 1]
				local dx, dy = p2.x - p1.x, p2.y - p1.y
				local dist = math.sqrt(dx * dx + dy * dy)
				if dist > 0.001 then
					local ux, uy = dx / dist, dy / dist
					local pos = 0
					while pos < dist do
						local dashEnd = math.min(dist, pos + DASH_LEN)
						DrawSegment(p1.x + ux * pos, p1.y + uy * pos, p1.x + ux * dashEnd, p1.y + uy * dashEnd,
							r, g, b, a, thickness)
						pos = dashEnd + DASH_GAP
					end
				end
			end
			run = {}
		end
		for i = 1, total do
			local v = points[i][field]
			if type(v) == "number" then
				local px = ((i - 1) / denom) * plotW
				local py = ((v - minV) / span) * plotH
				run[#run + 1] = { x = px, y = py }
				if not xCoords[i] then
					xCoords[i] = { x = px, y = py }
				end
			else
				Flush()
			end
		end
		Flush()
	end

	--- The value axis of yLabels: a line and its text at each round value of [minV, minV + span].
	local function DrawValueTicks(plotH, minV, span)
		local ticks = AxisTicks(minV, minV + span)
		for i = 1, #ticks do
			local vt = valueTicks[i]
			if not vt then
				local line = plot:CreateTexture(nil, "BACKGROUND")
				Agio.Theme.Color(line, "mark", 1, 1, 1, 0.08)
				line:SetHeight(1)
				local label = Theme.CreateText(frame, "muted", 9)
				label:SetJustifyH("RIGHT")
				label:SetWordWrap(false)
				vt = { line = line, label = label }
				valueTicks[i] = vt
			end
			local y = ((ticks[i] - minV) / span) * plotH
			vt.line:ClearAllPoints()
			vt.line:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, y)
			vt.line:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, y)
			vt.line:Show()
			vt.label:ClearAllPoints()
			vt.label:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y)
			vt.label:SetText(style.yFormat(ticks[i]))
			vt.label:Show()
		end
		for i = #ticks + 1, #valueTicks do
			valueTicks[i].line:Hide()
			valueTicks[i].label:Hide()
		end
	end

	local function UpdateAxes(plotH, plotW, minV, span)
		-- A sparkline has no grid and no axis labels: it is the line alone.
		if style.sparkline then
			ClearAxes()
			return
		end
		if style.yLabels then
			for i = 1, 3 do
				gridLines[i]:Hide()
			end
			DrawValueTicks(plotH, minV, span)
		else
			HideValueTicks()
			for i = 1, 3 do
				local gy = plotH * (style.plain and PLAIN_GRID[i] or (i - 1) / 2)
				gridLines[i]:ClearAllPoints()
				gridLines[i]:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, gy)
				gridLines[i]:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, gy)
				gridLines[i]:Show()
			end
		end

		local count = #dataSeries
		if style.allLabels then
			-- Every point is labelled, centred under its x position; the three fixed labels stay empty.
			xLblStart:SetText("")
			xLblMid:SetText("")
			xLblEnd:SetText("")
			local denom = math.max(1, count - 1)
			for i = 1, count do
				local fs = pointLabels[i]
				if not fs then
					fs = Theme.CreateText(frame, "muted", 9)
					fs:SetJustifyH("CENTER")
					fs:SetWordWrap(false)
					pointLabels[i] = fs
				end
				local x = (count == 1) and (plotW / 2) or (((i - 1) / denom) * plotW)
				fs:ClearAllPoints()
				fs:SetPoint("TOP", plot, "BOTTOMLEFT", x, -3)
				fs:SetText(AxisText(dataSeries[i]))
				fs:Show()
			end
			for i = count + 1, #pointLabels do
				pointLabels[i]:Hide()
			end
			return
		end
		for i = 1, #pointLabels do
			pointLabels[i]:Hide()
		end
		xLblStart:SetText(AxisText(dataSeries[1]))
		xLblEnd:SetText((count >= 2) and AxisText(dataSeries[count]) or "")
		if count >= 3 then
			local midIdx = math.floor((count + 1) / 2)
			xLblMid:SetText(AxisText(dataSeries[midIdx]))
		else
			xLblMid:SetText("")
		end
	end

	-- Shows the line pieces up to the revealed share of the plot width: a piece that starts before the edge is shown.
	local function ApplyLineReveal()
		local cut = revealX * plotWidth
		for i = 1, #linePieces do
			local pc = linePieces[i]
			local show = pc.lo <= cut
			if show ~= pc.shown then
				pc.shown = show
				if show then
					pc.ln:Show()
				else
					pc.ln:Hide()
				end
			end
		end
	end

	-- Paints the area strips of the last Redraw in their own colour, its alpha times the revealed share.
	local function ApplyAreaShare()
		for i = 1, activeArea do
			local tex = areaPool[i]
			local base = tex and areaBase[tex]
			if base then
				Agio.Theme.Color(tex, "mark", base[1], base[2], base[3], base[4] * areaShare)
			end
		end
	end

	-- Starts the reveal: the lines in LINE_REVEAL_DUR, the area in AREA_REVEAL_DUR. With no data drawn, or with the animations
	-- off, the progress runs end at once with everything shown.
	local function PlayReveal()
		if valuedCount < requiredPoints then
			return
		end
		Agio.Motion.Progress(frame, LINE_REVEAL_DUR, function(q)
			revealX = q
			ApplyLineReveal()
		end)
		Agio.Motion.Progress(areaOwner, AREA_REVEAL_DUR, function(q)
			areaShare = q
			ApplyAreaShare()
		end)
	end

	-- Plays the owed reveal once the chart is on screen with its points. Until then it stays owed, so a different item that
	-- arrives while the chart is hidden plays when the chart shows.
	local function TryReveal()
		if not revealPending or valuedCount < requiredPoints or not frame:IsVisible() then
			return
		end
		revealPending = false
		PlayReveal()
	end

	local function Redraw()
		activeLines = 0
		activeArea = 0
		linePieces = {}
		xCoords = {}
		HideHover()

		local w = frame:GetWidth() or 0
		local h = frame:GetHeight() or 0
		soloDot:Hide()
		if w < (style.padL + style.padR + 10) or h < (style.padT + style.padB + 10) or valuedCount < requiredPoints then
			HideUnusedLines()
			HideUnusedArea()
			ClearAxes()
			emptyLbl:SetShown(valuedCount < requiredPoints)
			return
		end

		local isGold = (dataSeries[1].account ~= nil or dataSeries[1].character ~= nil)
		local minV, maxV = ComputeBounds(dataSeries, isGold, visibleSeries, longTermRef)
		if not minV or not maxV then
			HideUnusedLines()
			HideUnusedArea()
			ClearAxes()
			emptyLbl:Show()
			return
		end

		emptyLbl:Hide()

		local plotW = math.max(10, w - style.padL - style.padR)
		local plotH = math.max(10, h - style.padT - style.padB)
		plotWidth = plotW
		local span = maxV - minV
		if style.plain then
			-- The room over and under the curve is a share of the box, not of the value range.
			local pad = span / (1 + 2 * 0.08) -- ComputeBounds adds 8 % on each side: this is the range of the values alone
			local lowest = minV + (span - pad) / 2
			span = pad / (1 - PLAIN_TOP - PLAIN_BOTTOM)
			minV = lowest - span * PLAIN_BOTTOM
		end

		UpdateAxes(plotH, plotW, minV, span)

		local acc = Theme.Token("acc")
		local grn = Theme.Token("good")

		if isGold then
			Agio.Theme.Color(dot, "mark", acc[1], acc[2], acc[3], 1)
			Agio.Theme.Color(soloDot, "mark", acc[1], acc[2], acc[3], 1)
			if style.fill then
				DrawArea(dataSeries, "account", acc[1], acc[2], acc[3], 0.10, plotW, plotH, minV, span, false)
			end
			DrawCurve(dataSeries, "account", acc[1], acc[2], acc[3], 1, THICKNESS_PRIMARY, plotW, plotH, minV, span, false)
			if not style.sparkline then
				local dim = Theme.Token("dim") or Theme.Token("muted") or acc
				DrawDashedCurve(dataSeries, "character", dim[1], dim[2], dim[3], 0.95, THICKNESS_SECONDARY, plotW, plotH, minV, span)
			end
			if #dataSeries == 1 then
				-- One movement: no line to draw, so its point is the marker, in the middle of the plot.
				local px = plotW / 2
				local py = ((dataSeries[1].account - minV) / span) * plotH
				xCoords[1] = { x = px, y = py }
				soloDot:ClearAllPoints()
				soloDot:SetPoint("CENTER", plot, "BOTTOMLEFT", px, py)
				soloDot:Show()
			end
		else
			local showLowest = visibleSeries.lowest ~= false
			local showTypical = visibleSeries.typical ~= false
			local showLongTerm = visibleSeries.longTerm ~= false
			if showLowest then
				Agio.Theme.Color(dot, "mark", grn[1], grn[2], grn[3], 1)
			elseif showTypical then
				Agio.Theme.Color(dot, "mark", acc[1], acc[2], acc[3], 0.95)
			else
				Agio.Theme.Color(dot, "mark", 1, 1, 1, 0.6)
			end
			if showLongTerm then
				if CountLongTermPoints(dataSeries) >= 2 then
					local lt = style.plain and Theme.Token("hist") or { 1, 1, 1, 0.30 }
					DrawCurve(dataSeries, "longTerm", lt[1], lt[2], lt[3], lt[4] or 1, THICKNESS_HISTORICAL, plotW, plotH, minV, span, true)
				elseif type(longTermRef) == "number" and longTermRef > 0 then
					local py = ((longTermRef - minV) / span) * plotH
					DrawSegment(0, py, plotW, py, 1, 1, 1, 0.30, THICKNESS_HISTORICAL)
					if not showLowest and not showTypical and #dataSeries >= 2 then
						local denom = #dataSeries - 1
						for i = 1, #dataSeries do
							xCoords[i] = { x = ((i - 1) / denom) * plotW, y = py }
						end
					end
				end
			end
			if showTypical then
				if style.fill then
					DrawArea(dataSeries, "typical", acc[1], acc[2], acc[3], 0.12, plotW, plotH, minV, span, true)
				end
				DrawCurve(dataSeries, "typical", acc[1], acc[2], acc[3], 0.95, THICKNESS_SECONDARY, plotW, plotH, minV, span, true)
			end
			if showLowest then
				DrawCurve(dataSeries, "lowest", grn[1], grn[2], grn[3], 1, THICKNESS_PRIMARY, plotW, plotH, minV, span, true)
			end
		end

		HideUnusedLines()
		HideUnusedArea()
		ApplyLineReveal()
		ApplyAreaShare()
	end

	frame:SetScript("OnSizeChanged", function()
		Agio.Theme.Window.Resized(frame, "chart.redraw", Redraw)
	end)
	-- A chart that shows (its panel, or its window when the window opens) plays the reveal it still owes. A panel shown again
	-- while its window stays open owes nothing, so it shows the chart as it is.
	frame:HookScript("OnShow", TryReveal)
	-- The window that holds the chart: the top frame above it (its parent is UIParent). Closing it owes the reveal of its next
	-- opening, so a window opened again replays the chart; a panel hidden inside an open window does not.
	---@type Frame
	local window = frame
	---@type Frame|nil
	local above = frame:GetParent()
	while above and above ~= _G.UIParent do
		window = above
		above = above:GetParent()
	end
	window:HookScript("OnHide", function()
		revealPending = true
	end)
	frame:SetScript("OnUpdate", function()
		if not plot:IsMouseOver() or valuedCount < requiredPoints then
			HideHover()
			return
		end

		local scale = plot:GetEffectiveScale()
		if not scale or scale <= 0 then
			return
		end

		local left = plot:GetLeft()
		local plotW = plot:GetWidth()
		if not left or not plotW or plotW <= 10 then
			return
		end

		local cx = GetCursorPosition() / scale
		local norm = math.max(0, math.min(1, (cx - left) / plotW))
		local idx = math.max(1, math.min(#dataSeries, math.floor(norm * (#dataSeries - 1) + 0.5) + 1))
		local pt = dataSeries[idx]
		local pos = xCoords[idx]
		if not pt or not pos then
			HideHover()
			return
		end

		crossV:ClearAllPoints()
		crossV:SetPoint("TOP", plot, "TOPLEFT", pos.x, 0)
		crossV:SetPoint("BOTTOM", plot, "BOTTOMLEFT", pos.x, 0)
		crossV:Show()

		dot:ClearAllPoints()
		dot:SetPoint("CENTER", plot, "BOTTOMLEFT", pos.x, pos.y)
		dot:Show()

		if pt.account ~= nil then
			local texts = {
				tostring(pt.label or ""),
				Agio.Strings.T("core", "chart_account") .. ": " .. ValueText(pt.account),
			}
			if type(pt.character) == "number" then
				texts[#texts + 1] = Agio.Strings.T("core", characterLabelKey) .. ": " .. ValueText(pt.character)
			end
			SetTipTexts(texts)
		else
			-- A point carries only the fields it has (the hourly points of 1D and 7D keep the market price only): an absent
			-- field gives an empty row, which SetTipTexts hides.
			local function Row(textKey, v)
				if v == nil then
					return ""
				end
				return Agio.Strings.T("core", textKey) .. ": " .. ValueText(v)
			end
			local ltVal = pt.longTerm
			if (type(ltVal) ~= "number" or ltVal <= 0) and visibleSeries.longTerm and type(longTermRef) == "number" and longTermRef > 0 then
				ltVal = longTermRef
			end
			SetTipTexts({
				tostring(pt.label or ""),
				Row("chart_min", pt.lowest),
				Row("chart_market", pt.typical),
				Row("chart_long_term", ltVal),
			})
		end

		tip:ClearAllPoints()
		local tipW = Num(tip:GetWidth())
		local tipX = (pos.x > plotW * 0.55)
			and math.max(4, pos.x - tipW - 8)
			or math.min(math.max(4, plotW - tipW - 4), pos.x + 10)
		tip:SetPoint("TOPLEFT", plot, "TOPLEFT", tipX, -6)
		tip:Show()
	end)

	-- minPoints: 2 (the default) draws a curve; 1 also draws a single point as its marker.
	-- opts.longTermRef: optional positive number drawn as a horizontal reference line when longTerm has < 2 points.
	-- opts.identity: what the data is (an item, or an item and a period, as the caller chooses). The reveal plays when a
	-- different identity gets its points, and never for the same one again: a refresh, an empty state in between or a panel
	-- shown again. Without it, the identity is the point count and the first and last labels.
	function frame:SetData(points, minPoints, opts)
		dataSeries = (type(points) == "table") and points or {}
		valuedCount = CountValuedPoints(dataSeries)
		requiredPoints = (minPoints == 1) and 1 or 2
		longTermRef = (type(opts) == "table" and type(opts.longTermRef) == "number" and opts.longTermRef > 0)
			and opts.longTermRef or nil
		characterLabelKey = (type(opts) == "table" and type(opts.characterLabelKey) == "string" and opts.characterLabelKey ~= "")
			and opts.characterLabelKey or "chart_character"
		local nextIdentity
		if type(opts) == "table" and opts.identity ~= nil then
			nextIdentity = "id:" .. tostring(opts.identity)
		else
			local first, last = dataSeries[1], dataSeries[#dataSeries]
			nextIdentity = "n:" .. tostring(#dataSeries) .. "|" .. tostring(first and first.label) .. "|" .. tostring(last and last.label)
		end
		-- A different item with its points owes its reveal. Data without points owes nothing and keeps the item last revealed,
		-- so the same item after an empty state (the panel loading) does not replay.
		if valuedCount >= requiredPoints and nextIdentity ~= revealed then
			revealed = nextIdentity
			revealPending = true
		end
		TryReveal()
		-- Whatever does not reveal is drawn complete: a run in progress goes on, and only the shares no run drives are set.
		if not Agio.Motion.IsProgressing(frame) then
			revealX = 1
		end
		if not Agio.Motion.IsProgressing(areaOwner) then
			areaShare = 1
		end
		Redraw()
	end

	--- Whether the data set holds enough points to draw a curve; without them the chart shows its empty state.
	---@return boolean
	function frame:HasHistory()
		return valuedCount >= requiredPoints
	end

	function frame:SetVisibleSeries(visible)
		if type(visible) == "table" then
			visibleSeries = {
				lowest = visible.lowest ~= false,
				typical = visible.typical ~= false,
				longTerm = visible.longTerm ~= false,
			}
		end
		Redraw()
	end

	Theme.OnChange(Redraw)
	return frame
end
