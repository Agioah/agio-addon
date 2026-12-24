local Agio = _G.Agio or {}
_G.Agio = Agio

-- The identification frame of an Agio_QA capture (development only, issue #98). Before each Screenshot() of the capture
-- run, an overlay is shown around the test's window so that the screenshot can be classified without OCR:
--   * a solid purple border (#8000FF, pure #FF00FF is the viewer's missing-texture colour), BORDER physical pixels thick,
--     with PAD physical pixels of padding between the window and the border;
--   * a header band (HEADER physical pixels high) above the window, inside the border, holding on its left a machine code
--     of 16 squares (white = 1, black = 0) and, after it, a readable label;
--   * the code is the run index (12 bits, 1..4095) followed by its checksum (index % 16, 4 bits).
-- The script scripts/qa_shots.py finds the purple border in each screenshot, decodes the code, crops the window and
-- matches the capture through the item's seq. Every size is in physical screen pixels: the overlay is parented to UIParent
-- and sized through PixelScale (physical pixels per UI unit), so the frame is the same number of pixels on the screenshot
-- at any UI scale and on any screen height.
-- The overlay has no mouse, no textures from files and no blending; it is shown for one Screenshot() and hidden after.
local QA = Agio.QA or {}
Agio.QA = QA

local CaptureFrame = QA.CaptureFrame or {}
QA.CaptureFrame = CaptureFrame

local PAD = 5 -- physical px between the window and the inside of the border
local BORDER = 8 -- physical px of the solid border
local HEADER = 28 -- physical px of the header band above the window
local SQUARE = 12 -- physical px of one code square
local SQUARE_GAP = 2 -- physical px between two code squares
local CODE_BITS = 16 -- 12 bits of the run index, then 4 bits of the checksum
local INDEX_MAX = 4095 -- the largest run index the 12 bits hold
local CODE_LEFT = 8 -- physical px from the inside of the border to the first square
local LABEL_GAP = 8 -- physical px between the last square and the label
local SCREEN_MARGIN = 60 -- physical px kept free around the screen when no window is framed
local PURPLE = { 128 / 255, 0, 1 } -- #8000FF, exact, alpha 1

--- The layout in physical pixels, exported for the tests and the notes of the script (qa_shots.py keeps the same values).
CaptureFrame.LAYOUT = {
	pad = PAD,
	border = BORDER,
	header = HEADER,
	square = SQUARE,
	squareGap = SQUARE_GAP,
	codeBits = CODE_BITS,
	codeLeft = CODE_LEFT,
	color = "8000FF",
}

--- The 16-bit code value of a run index (1..4095): index * 16 + index % 16. nil when the index does not fit.
---@param index integer
---@return integer|nil
function CaptureFrame.Code(index)
	if type(index) ~= "number" or index < 1 or index > INDEX_MAX or index % 1 ~= 0 then
		return nil
	end
	return index * 16 + (index % 16)
end

--- The run index of a code value, or nil when its checksum does not match (the value is not a capture code).
---@param value integer
---@return integer|nil
function CaptureFrame.Decode(value)
	if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value >= 65536 then
		return nil
	end
	local index = math.floor(value / 16)
	if index < 1 or value % 16 ~= index % 16 then
		return nil
	end
	return index
end

--- The 16 squares of a code value, most significant first: 1 is white, 0 is black.
---@param value integer
---@return integer[]
function CaptureFrame.Bits(value)
	local bits = {}
	for k = 1, CODE_BITS do
		bits[k] = math.floor(value / 2 ^ (CODE_BITS - k)) % 2
	end
	return bits
end

--- The frame's rects around a subject rect (the window, or the screen when no window is framed). Rects are physical
--- pixels with the origin at the bottom-left, as the window rect. inner is the inside of the border (the padding, the header
--- and the subject); outer is the outside of the border.
---@param subject table { left, bottom, width, height }
---@return table { outer: table, inner: table, subject: table }
function CaptureFrame.Geometry(subject)
	local inner = {
		left = subject.left - PAD,
		bottom = subject.bottom - PAD,
		width = subject.width + 2 * PAD,
		height = subject.height + 2 * PAD + HEADER,
	}
	local outer = {
		left = inner.left - BORDER,
		bottom = inner.bottom - BORDER,
		width = inner.width + 2 * BORDER,
		height = inner.height + 2 * BORDER,
	}
	return { outer = outer, inner = inner, subject = subject }
end

--- The physical pixels of one UI unit of a frame whose effective scale is effectiveScale: effectiveScale times the physical
--- screen height over 768 (the UI is laid out on a 768-unit height). Without a physical height (GetPhysicalScreenSize
--- missing or returning 0) it is the effective scale alone. With no effectiveScale it takes UIParent's.
---@param effectiveScale number|nil
---@return number
function CaptureFrame.PixelScale(effectiveScale)
	local scale = effectiveScale
	if scale == nil then
		local parent = _G.UIParent
		scale = (parent and parent.GetEffectiveScale and parent:GetEffectiveScale()) or 1
	end
	local height = 0
	if _G.GetPhysicalScreenSize then
		local _, h = _G.GetPhysicalScreenSize()
		height = h or 0
	end
	if height > 0 then
		return scale * height / 768
	end
	return scale
end

--- The subject rect of a capture with no window: the whole screen minus SCREEN_MARGIN. nil when the screen size is unknown.
---@return table|nil
function CaptureFrame.ScreenSubject()
	local w, h = 0, 0
	if _G.GetPhysicalScreenSize then
		w, h = _G.GetPhysicalScreenSize()
	end
	if not (w and h and w > 2 * SCREEN_MARGIN and h > 2 * SCREEN_MARGIN) then
		return nil
	end
	return {
		left = SCREEN_MARGIN,
		bottom = SCREEN_MARGIN,
		width = w - 2 * SCREEN_MARGIN,
		height = h - 2 * SCREEN_MARGIN,
	}
end

-- The overlay and its regions, built once and then moved and recoloured for each capture.
local overlay = nil
local parts = nil

local function Build(parent)
	local f = _G.CreateFrame("Frame", "AgioQACaptureFrame", parent)
	f:SetFrameStrata("TOOLTIP")
	f:EnableMouse(false)

	--- A solid colour region: a colour texture with blending off, so the screenshot shows the exact colour.
	local function Solid(r, g, b, sublevel)
		local t = f:CreateTexture(nil, "OVERLAY", nil, sublevel or 0)
		t:SetColorTexture(r, g, b, 1)
		t:SetBlendMode("DISABLE")
		return t
	end

	-- The header band is created before the code squares and below them (sublevel 2): the squares and the label must be
	-- drawn over the purple band, never under it.
	local header = Solid(PURPLE[1], PURPLE[2], PURPLE[3], 0)
	local squares = {}
	for k = 1, CODE_BITS do
		squares[k] = Solid(0, 0, 0, 2)
	end
	local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetTextColor(1, 1, 1, 1)
	label:SetJustifyH("LEFT")
	label:SetWordWrap(false)
	f:Hide()
	return f, {
		top = Solid(PURPLE[1], PURPLE[2], PURPLE[3]),
		bottom = Solid(PURPLE[1], PURPLE[2], PURPLE[3]),
		left = Solid(PURPLE[1], PURPLE[2], PURPLE[3]),
		right = Solid(PURPLE[1], PURPLE[2], PURPLE[3]),
		header = header,
		squares = squares,
		label = label,
	}
end

--- The overlay and its parts, built on the first use (the parent is UIParent).
---@param parent table
---@return table frame
---@return table parts
local function Overlay(parent)
	if overlay and parts then
		return overlay, parts
	end
	local frame, built = Build(parent)
	overlay, parts = frame, built
	return frame, built
end

--- Places a region at x, y (physical px from the overlay's bottom-left) with a size in physical px. s is the physical
--- pixels per UI unit of the overlay (CaptureFrame.PixelScale).
---@param frame table
---@param region table
---@param x number
---@param y number
---@param w number
---@param h number
---@param s number
local function Place(frame, region, x, y, w, h, s)
	region:ClearAllPoints()
	region:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x / s, y / s)
	region:SetSize(w / s, h / s)
end

--- Shows the frame around geometry (from Geometry) with the code (from Code) and the label text. Returns false when the
--- frame cannot be shown here (no UIParent or no CreateFrame), so the caller records that no frame was taken.
---@param geometry table
---@param label string
---@param code integer|nil
---@return boolean shown
function CaptureFrame.Show(geometry, label, code)
	local parent = _G.UIParent
	if not (_G.CreateFrame and parent and parent.GetEffectiveScale and code) then
		return false
	end
	local s = CaptureFrame.PixelScale()
	local frame, p = Overlay(parent)
	local outer, inner = geometry.outer, geometry.inner
	frame:ClearAllPoints()
	frame:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", outer.left / s, outer.bottom / s)
	frame:SetSize(outer.width / s, outer.height / s)

	Place(frame, p.bottom, 0, 0, outer.width, BORDER, s)
	Place(frame, p.top, 0, outer.height - BORDER, outer.width, BORDER, s)
	Place(frame, p.left, 0, 0, BORDER, outer.height, s)
	Place(frame, p.right, outer.width - BORDER, 0, BORDER, outer.height, s)

	local headerY = outer.height - BORDER - HEADER
	Place(frame, p.header, BORDER, headerY, inner.width, HEADER, s)

	local squareY = headerY + (HEADER - SQUARE) / 2
	local bits = CaptureFrame.Bits(code)
	for k = 1, CODE_BITS do
		local square = p.squares[k]
		Place(frame, square, BORDER + CODE_LEFT + (k - 1) * (SQUARE + SQUARE_GAP), squareY, SQUARE, SQUARE, s)
		if bits[k] == 1 then
			square:SetColorTexture(1, 1, 1, 1)
		else
			square:SetColorTexture(0, 0, 0, 1)
		end
	end

	local codeRight = BORDER + CODE_LEFT + CODE_BITS * (SQUARE + SQUARE_GAP) - SQUARE_GAP
	local labelLeft = codeRight + LABEL_GAP
	local labelWidth = math.max(0, outer.width - labelLeft - BORDER)
	p.label:ClearAllPoints()
	p.label:SetPoint("LEFT", frame, "BOTTOMLEFT", labelLeft / s, (headerY + HEADER / 2) / s)
	p.label:SetWidth(labelWidth / s)
	p.label:SetJustifyH("LEFT")
	p.label:SetText(label)

	frame:Show()
	return true
end

--- Hides the frame. Safe to call when it was never shown.
function CaptureFrame.Hide()
	if overlay then
		overlay:Hide()
	end
end

--- True while the frame is on screen.
---@return boolean
function CaptureFrame.IsShown()
	return overlay ~= nil and overlay:IsShown() == true
end
