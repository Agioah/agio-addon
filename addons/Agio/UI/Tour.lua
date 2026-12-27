local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour: explains the main zones of one window section, top to bottom as the eye reads it. One tour per section: the
-- first time the section is shown it starts by itself, and the "?" of the title bar runs the same steps again. The steps and
-- their texts live beside each window (UI/Tours/*.lua of every module). Rules: docs/spec/01-CORE-API.md ("Guided tour");
-- the look and the timings: docs/spec/07-THEME-AND-PRESENTATION.md, section 10.
local Tour = {}
Agio.Tour = Tour

---@class AgioTourStep
---@field at fun(window: table): table|nil the frame or region to light, or a list of them (their joined box). nil or hidden: the step is skipped
---@field title string key of the step's title in the tour's strings
---@field text string|fun(window: table): string key of the step's text in the tour's strings, or a function returning it
---@field reveal (fun(window: table))|nil brings the zone into view (a scroll); it changes nothing else
---@field mouse string|nil "left" | "middle" | "right" | "drag": a real mouse action of the zone, drawn as a small mouse

---@class AgioTourDef
---@field window string the window's theme key (Theme.Window.Create def.key)
---@field section string the section id, or "_" for a window without sections
---@field strings string the Agio.Strings module that holds the keys
---@field steps AgioTourStep[]
---@field onEnd (fun(window: table, reason: string))|nil called when the tour ends for any reason (done, leave, escape, close, combat, section, empty, restart)

Agio.Strings.Register("tour", {
	counter = { es = "%d de %d", en = "%d of %d" },
	leave = { es = "Salir", en = "Leave" },
	back = { es = "Atrás", en = "Back" },
	next = { es = "Siguiente", en = "Next" },
	done = { es = "Listo", en = "Done" },
	guide_tip = { es = "Guía de esta ventana", en = "Guide to this window" },
})

-- Timings (seconds). The light glides; the card arrives GLIDE + CARD_WAIT after the start of a step (0.15 s after the light).
local OPEN_DELAY = 0.3 -- after a window opens (its own fade is 0.2 s)
local GLIDE = 0.25 -- the lit area and the outline move from zone to zone, ease out
local DIM_IN = 0.25 -- the veil fades in
local CARD_OUT = 0.1 -- the old card fades out before the new text takes its place
local CARD_WAIT = 0.15 -- the card arrives this long after the light
local CARD_IN = 0.25 -- the card fades in and slides
local CARD_TOTAL = GLIDE + CARD_WAIT + CARD_IN
local OUT_FADE = 0.2 -- the veil fades at the end, after the light opens to the window
local PULSE = 0.6 -- one soft pulse of the outline on arrival
local BREATH = 1.2 -- a mouse action's lit button breathes twice in this time
local NUDGE = 0.35 -- the main button pulses when a click on the dimmed area asks for more than the last step
local GRACE = 1.5 -- a second automatic tour in the same opening waits this long after the last click

local AIR = 6 -- the outline sits this far outside the zone
local EDGE_W = 2 -- the outline's thickness
local SLIDE = 8 -- the card slides this far from the zone's side
local GAP = 18 -- from the outline to the card
local CARD_MIN, CARD_MAX = 220, 320
local PAD = 16
local SEG_H = 2
local SEG_MAX = 12
local SEG_GAP = 4
local ICON = 16
local ICON_GAP = 8
local MOUSE_W, MOUSE_H = 20, 28 -- the prototype's mouse hint
local MOUSE_GAP = 10

local tours = {}
local holds = {}
local run = nil -- the running tour: { window, key, section, def, cur, started, cause, ending, bad, shown }
---@class TourUi
---@field built? any
---@field root? any
---@field veilHost? any
---@field veils? any
---@field shield? any
---@field outline? any
---@field edges? any
---@field card? any
---@field icon? any
---@field title? any
---@field body? any
---@field counter? any
---@field segments? any
---@field segW? any
---@field mouse? any
---@field mouseButtons? any
---@field leave? any
---@field back? any
---@field next? any
---@field cardAlpha? any
---@field cur? any
---@field placed? any
---@field levelBase? number
---@type TourUi
local ui = {} -- the overlay: built by EnsureUi (built = true) on the first tour
local timerGen = 0 -- a pending automatic start is valid only while its generation is the current one
local timerWindow = nil -- the window of the pending automatic start
local waitWindow = nil -- a window opened by another one: its automatic start waits for a click inside it
local waiting = setmetatable({}, { __mode = "k" }) -- windows whose automatic start was blocked and wait for the block to end
local lastClick = -1000 -- when the last mouse press was (seconds)

local Motion = Agio.Motion

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------

local function Now()
	return type(_G.GetTime) == "function" and _G.GetTime() or 0
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function Log(level, evt, msg, data, duration)
	if Agio.Log then
		Agio.Log(level, "tour", evt, msg, data, duration)
	end
end

local function Db(key)
	return Agio.Config and Agio.Config.Get and Agio.Config.Get(key) or nil
end

local function Clamp(v, lo, hi)
	if v < lo then
		return lo
	end
	if v > hi then
		return hi
	end
	return v
end

local function Visible(frame)
	if frame.IsVisible then
		return frame:IsVisible() == true
	end
	return frame.IsShown ~= nil and frame:IsShown() == true
end

--- The screen box { L, B, R, T } of a frame, or of a list of frames (their joined box), counting only the visible ones
--- that have a size. Nil when nothing qualifies.
---@param zone table|nil
---@return table|nil
local function BoxOf(zone)
	if type(zone) ~= "table" then
		return nil
	end
	local frames = zone.GetLeft and { zone } or zone
	local L, B, R, T
	-- pairs, not #: a list may hold nil members (a zone that does not exist now)
	for _, f in pairs(frames) do
		if type(f) == "table" and f.GetLeft and Visible(f) then
			local l, b, r, t = f:GetLeft(), f:GetBottom(), f:GetRight(), f:GetTop()
			if l and b and r and t and r > l and t > b then
				L = L and math.min(L, l) or l
				B = B and math.min(B, b) or b
				R = R and math.max(R, r) or r
				T = T and math.max(T, t) or t
			end
		end
	end
	if not L then
		return nil
	end
	return { L = L, B = B, R = R, T = T }
end

-- Windows that share their state: their tours count as one (Farm's two windows). Tour.ShareState(key, stateKey).
local stateKeys = {}
local attachedWindows = setmetatable({}, { __mode = "k" })

local function StateKey(key)
	return stateKeys[key] or key
end

-- The tour's state is saved per account as plain state (the schema keys tourSeen and tourSilenced; not preferences): copies
-- on write, stored straight in the saved table.
local function CopyTable(src)
	local out = {}
	if type(src) == "table" then
		for k, v in pairs(src) do
			out[k] = v
		end
	end
	return out
end

local function IsSeen(key, section)
	local seen = Db("tourSeen")
	local byWindow = type(seen) == "table" and seen[StateKey(key)] or nil
	return type(byWindow) == "table" and byWindow[section] == true
end

local function IsSilenced(key)
	local silenced = Db("tourSilenced")
	return type(silenced) == "table" and silenced[StateKey(key)] == true
end

local function MarkSeen(key, section)
	if not Agio.db then
		return
	end
	local seen = CopyTable(Agio.db.tourSeen)
	seen[StateKey(key)] = CopyTable(seen[StateKey(key)])
	seen[StateKey(key)][section] = true
	Agio.db.tourSeen = seen
	Log("info", "tour.seen", "Tour section marked as seen", { window = key, section = section })
end

local function Silence(key)
	if not Agio.db then
		return
	end
	local silenced = CopyTable(Agio.db.tourSilenced)
	silenced[StateKey(key)] = true
	Agio.db.tourSilenced = silenced
	Log("info", "tour.silenced", "Tour silenced for the window", { window = key })
end

--- True once the welcome is finished or skipped (its saved status exists).
local function WelcomeDone()
	local st = Db("welcomeStatus")
	return type(st) == "table" and (st.state == "done" or st.state == "skipped")
end

local function ModalOpen()
	local theme = Agio.Theme
	if theme and theme.Menu and theme.Menu.IsShown and theme.Menu.IsShown() then
		return true
	end
	local veil = rawget(_G, "AgioThemeDialog")
	return type(veil) == "table" and veil.IsShown ~= nil and veil:IsShown() == true
end

--- The section a window shows now: its own reader (window.tourSection(window), for a window whose section is not its shell's,
--- such as the configuration page or the Buy window's browse view), else its active section, else "_".
local function SectionOf(window)
	if type(window.tourSection) == "function" then
		local ok, id = Agio.SafeCall("tour", "section.read", window.tourSection, window)
		if ok and type(id) == "string" and id ~= "" then
			return id
		end
	end
	return window._activeSection or "_"
end

--- The icon of a section of the window (the section's own glyph in its navigation), or nil.
local function SectionIcon(window)
	local sections = window._agioSections
	if type(sections) ~= "table" then
		return nil
	end
	local id = SectionOf(window)
	for i = 1, #sections do
		if sections[i].id == id then
			return sections[i].icon
		end
	end
	return nil
end

-- ----------------------------------------------------------------------------
-- Public contract
-- ----------------------------------------------------------------------------

--- Declares the tour of one section of a window. Called while the module's files run.
---@param def AgioTourDef
function Tour.Register(def)
	tours[def.window] = tours[def.window] or {}
	tours[def.window][def.section] = def
end

--- The tour of a section, or nil.
---@param window string
---@param section string|nil
---@return AgioTourDef|nil
function Tour.Get(window, section)
	local byWindow = tours[window]
	return byWindow and (byWindow[section or "_"] or byWindow["_"]) or nil
end

--- A module's check that keeps a tour from starting by itself while `fn()` returns true (a Full Scan, a purchase
--- confirmation). A manual start ignores it.
---@param fn fun(): boolean
function Tour.AddHold(fn)
	if type(fn) == "function" then
		holds[#holds + 1] = fn
	end
end

--- True when the title bar's "?" is shown: the current section has a tour, and the tour has a button.
---@param window table
---@return boolean
function Tour.HasTour(window)
	if type(window) ~= "table" or window._agioWindowKey == nil then
		return false
	end
	local def = Tour.Get(window._agioWindowKey, SectionOf(window))
	return def ~= nil
end

--- True when the "?" must blink: the current section has a tour that the player has not finished, and it is not running.
---@param window table
---@return boolean
function Tour.IsPending(window)
	if not Tour.HasTour(window) or (run and run.window == window) then
		return false
	end
	return not IsSeen(window._agioWindowKey, SectionOf(window))
end

--- Brings the "?" of a window up to date: whether it is shown (the shell's own rule) and whether it blinks.
---@param window table
local function RefreshButton(window)
	if type(window.UpdateHelpButton) == "function" then
		window:UpdateHelpButton()
	end
end

--- Refreshes the "?" button of `window` and any other attached window that shares its saved state (e.g. docked windows).
---@param window table
local function RefreshSharedButtons(window)
	RefreshButton(window)
	local target = window and StateKey(window._agioWindowKey)
	if not target then
		return
	end
	for other in pairs(attachedWindows) do
		if other ~= window and StateKey(other._agioWindowKey) == target then
			RefreshButton(other)
		end
	end
end

--- Why an automatic start must not run now, or nil when it may.
---@param window table
---@return string|nil reason
local function AutoBlock(window)
	if InCombat() then
		return "combat"
	end
	local welcome = Agio.Welcome
	if welcome and welcome.IsShown and welcome.IsShown() then
		return "welcome"
	end
	if not WelcomeDone() then
		return "welcome_unfinished"
	end
	if run then
		return "running"
	end
	if Motion and Motion.IsSuppressed() then
		return "suppressed"
	end
	if ModalOpen() then
		return "modal"
	end
	for i = 1, #holds do
		local ok, held = Agio.SafeCall("tour", "hold", holds[i])
		if ok and held then
			return "hold"
		end
	end
	return nil
end

-- ----------------------------------------------------------------------------
-- The overlay frames (built once, reused)
-- ----------------------------------------------------------------------------

--- Builds the overlay. Nil when the client has no frame API.
local function EnsureUi()
	if ui.built then
		return ui
	end
	local CreateFrame = _G.CreateFrame
	if type(CreateFrame) ~= "function" then
		return nil
	end
	local Theme = Agio.Theme
	local root = CreateFrame("Frame", nil, _G.UIParent)
	-- The overlay is above every window (their strata is MEDIUM, see Theme.Window.Create), set before its children take it.
	root:SetFrameStrata("DIALOG")
	local veilHost = CreateFrame("Frame", nil, root)
	veilHost:SetAllPoints(root)
	local veils = {}
	for i = 1, 4 do
		local v = CreateFrame("Frame", nil, veilHost)
		v:EnableMouse(true) -- a click on the dimmed area goes to the next step
		Theme.Paint(v, "veil")
		veils[i] = v
	end
	local shield = CreateFrame("Frame", nil, root) -- the lit zone takes no clicks
	shield:EnableMouse(true)
	local outline = CreateFrame("Frame", nil, root)
	local edges = {}
	for i = 1, 4 do
		local e = CreateFrame("Frame", nil, outline)
		Theme.Paint(e, "button.primary")
		edges[i] = e
	end
	local card = CreateFrame("Frame", nil, root)
	card:EnableMouse(true)
	Theme.Paint(card, "dialog")

	local icon = card:CreateTexture(nil, "ARTWORK")
	local title = Theme.CreateText(card, "item_title", "text")
	title:SetJustifyH("LEFT")
	title:SetWordWrap(true)
	local body = Theme.CreateText(card, "body", "dim")
	body:SetWordWrap(true)
	body:SetJustifyH("LEFT")
	body:SetJustifyV("TOP")
	local counter = Theme.CreateText(card, "small", "dim")
	counter:SetJustifyH("LEFT")
	local segments = {}
	for i = 1, SEG_MAX do
		local track = CreateFrame("Frame", nil, card)
		Theme.Paint(track, "progress")
		local fill = CreateFrame("Frame", nil, track)
		Theme.Paint(fill, "button.primary")
		segments[i] = { track = track, fill = fill }
	end

	local mouse = CreateFrame("Frame", nil, card)
	Theme.Paint(mouse, "field")
	local mouseButtons = {
		left = CreateFrame("Frame", nil, mouse),
		middle = CreateFrame("Frame", nil, mouse),
		right = CreateFrame("Frame", nil, mouse),
	}

	local leave = Theme.Button.Create(card, {
		text = Agio.Strings.T("tour", "leave"),
		variant = "ghost",
		onClick = function()
			Tour.Leave()
		end,
	})
	local back = Theme.Button.Create(card, {
		text = Agio.Strings.T("tour", "back"),
		variant = "ghost",
		icon = "left",
		onClick = function()
			Tour.Back()
		end,
	})
	local nextBtn = Theme.Button.Create(card, {
		text = Agio.Strings.T("tour", "next"),
		variant = "primary",
		onClick = function()
			Tour.Next()
		end,
	})

	root:EnableKeyboard(true)
	root:SetScript("OnKeyDown", function(_, key)
		Tour.OnKey(key)
	end)
	for i = 1, 4 do
		veils[i]:SetScript("OnMouseDown", function(_, button)
			if button == "LeftButton" then
				Tour.OnDimClick()
			end
		end)
	end
	shield:SetScript("OnMouseDown", function() end)
	shield:SetScript("OnMouseWheel", function() end)
	card:SetScript("OnMouseDown", function() end)
	root:Hide()

	local built = {
		root = root,
		veilHost = veilHost,
		veils = veils,
		shield = shield,
		outline = outline,
		edges = edges,
		card = card,
		icon = icon,
		title = title,
		body = body,
		counter = counter,
		segments = segments,
		segW = 0,
		mouse = mouse,
		mouseButtons = mouseButtons,
		leave = leave,
		back = back,
		next = nextBtn,
		cardAlpha = 0,
		cur = nil,
		placed = nil,
	}
	for key, value in pairs(built) do
		rawset(ui, key, value)
	end
	ui.built = true
	return ui
end

-- ----------------------------------------------------------------------------
-- Geometry: boxes are screen coordinates; the overlay paints them relative to its window
-- ----------------------------------------------------------------------------

--- The whole window as a box (its title bar included).
local function WholeBox(window)
	local L, T = window:GetLeft() or 0, window:GetTop() or 0
	return { L = L, B = T - (window:GetHeight() or 0), R = L + (window:GetWidth() or 0), T = T }
end

--- The joined box of the tour's window and, when a step lights a zone of another window (the docked buy lists), that
--- window too.
local function CoverBox(window, other)
	local cover = WholeBox(window)
	if other and other ~= window then
		local b = WholeBox(other)
		cover = {
			L = math.min(cover.L, b.L), B = math.min(cover.B, b.B),
			R = math.max(cover.R, b.R), T = math.max(cover.T, b.T),
		}
	end
	return cover
end

--- The top-level window a frame belongs to (the first ancestor whose parent is UIParent), or itself.
local function TopWindow(frame)
	local cur = frame
	for _ = 1, 32 do
		local parent = cur.GetParent and cur:GetParent() or nil
		if not parent or parent == _G.UIParent then
			return cur
		end
		cur = parent
	end
	return cur or frame
end

--- The window that owns a zone (one frame or a list of frames joined by the engine). nil when no frame has a parent chain.
local function OwnerWindow(zone)
	local frames = zone and zone.GetLeft and { zone } or zone
	if type(frames) ~= "table" then
		return nil
	end
	for _, f in pairs(frames) do
		if type(f) == "table" or type(f) == "userdata" then
			if f.GetLeft and Visible(f) then
				return TopWindow(f)
			end
		end
	end
	return nil
end

local function SetOverlayLevels(base)
	ui.root:SetFrameLevel(base)
	ui.veilHost:SetFrameLevel(base + 1)
	for i = 1, 4 do
		ui.veils[i]:SetFrameLevel(base + 2)
	end
	ui.shield:SetFrameLevel(base + 3)
	ui.outline:SetFrameLevel(base + 4)
	for i = 1, 4 do
		ui.edges[i]:SetFrameLevel(base + 5)
	end
	ui.card:SetFrameLevel(base + 6)
	for i = 1, #ui.segments do
		ui.segments[i].track:SetFrameLevel(base + 8)
		ui.segments[i].fill:SetFrameLevel(base + 9)
	end
	ui.mouse:SetFrameLevel(base + 8)
	ui.mouseButtons.left:SetFrameLevel(base + 9)
	ui.mouseButtons.middle:SetFrameLevel(base + 9)
	ui.mouseButtons.right:SetFrameLevel(base + 9)
	ui.leave:SetFrameLevel(base + 8)
	ui.back:SetFrameLevel(base + 8)
	ui.next:SetFrameLevel(base + 8)
end

--- Keeps the overlay above both the tour's window and the window of its current zone.
local function UpdateOverlayLevels(r)
	local base = (r.window:GetFrameLevel() or 0) + 100
	local other = r.otherWindow
	if other and other ~= r.window then
		base = math.max(base, (other:GetFrameLevel() or 0) + 100)
	end
	if ui.levelBase ~= base then
		ui.levelBase = base
		SetOverlayLevels(base)
	end
end

--- Paints the veil, the zone's shield and the outline for a box. The veil covers the content under the title bar only.
---@param r table
---@param box table
local function PaintBox(r, box)
	local window, other = r.window, r.otherWindow
	local cover = CoverBox(window, other)
	local ww, wh = cover.R - cover.L, cover.T - cover.B
	local top = (window.titlebar and window.titlebar.GetHeight and window.titlebar:GetHeight()) or 0
	if other and other ~= window then
		local h = (other.titlebar and other.titlebar.GetHeight and other.titlebar:GetHeight()) or 0
		top = math.max(top, h)
	end
	local root, v = ui.root, ui.veils
	local parentLeft, parentTop = window:GetLeft() or 0, window:GetTop() or 0
	root:ClearAllPoints()
	root:SetPoint("TOPLEFT", window, "TOPLEFT", cover.L - parentLeft, parentTop - cover.T)
	root:SetSize(ww, wh)
	UpdateOverlayLevels(r)

	local l = Clamp(box.L - cover.L, 0, ww)
	local rgt = Clamp(box.R - cover.L, l, ww)
	local t = Clamp(cover.T - box.T, 0, wh)
	local b = Clamp(cover.T - box.B, t, wh)
	local vt = Clamp(t, top, wh)
	local vb = Clamp(b, vt, wh)

	v[1]:ClearAllPoints()
	v[1]:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -top)
	v[1]:SetPoint("BOTTOMRIGHT", root, "TOPRIGHT", 0, -vt)
	v[2]:ClearAllPoints()
	v[2]:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -vb)
	v[2]:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
	v[3]:ClearAllPoints()
	v[3]:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -vt)
	v[3]:SetPoint("BOTTOMRIGHT", root, "TOPLEFT", l, -vb)
	v[4]:ClearAllPoints()
	v[4]:SetPoint("TOPLEFT", root, "TOPLEFT", rgt, -vt)
	v[4]:SetPoint("BOTTOMRIGHT", root, "TOPRIGHT", 0, -vb)

	ui.shield:ClearAllPoints()
	ui.shield:SetPoint("TOPLEFT", root, "TOPLEFT", l, -t)
	ui.shield:SetPoint("BOTTOMRIGHT", root, "TOPLEFT", rgt, -b)

	local out = ui.outline
	out:ClearAllPoints()
	out:SetPoint("TOPLEFT", root, "TOPLEFT", math.max(0, l - AIR), -math.max(0, t - AIR))
	out:SetPoint("BOTTOMRIGHT", root, "TOPLEFT", math.min(ww, rgt + AIR), -math.min(wh, b + AIR))
	local e = ui.edges
	e[1]:ClearAllPoints()
	e[1]:SetPoint("TOPLEFT", out, "TOPLEFT", 0, 0)
	e[1]:SetPoint("TOPRIGHT", out, "TOPRIGHT", 0, 0)
	e[1]:SetHeight(EDGE_W)
	e[2]:ClearAllPoints()
	e[2]:SetPoint("BOTTOMLEFT", out, "BOTTOMLEFT", 0, 0)
	e[2]:SetPoint("BOTTOMRIGHT", out, "BOTTOMRIGHT", 0, 0)
	e[2]:SetHeight(EDGE_W)
	e[3]:ClearAllPoints()
	e[3]:SetPoint("TOPLEFT", out, "TOPLEFT", 0, 0)
	e[3]:SetPoint("BOTTOMLEFT", out, "BOTTOMLEFT", 0, 0)
	e[3]:SetWidth(EDGE_W)
	e[4]:ClearAllPoints()
	e[4]:SetPoint("TOPRIGHT", out, "TOPRIGHT", 0, 0)
	e[4]:SetPoint("BOTTOMRIGHT", out, "BOTTOMRIGHT", 0, 0)
	e[4]:SetWidth(EDGE_W)
end

--- The progress line: the steps before `current` are full, `current` fills to `frac`, the rest are empty.
local function PaintSegments(total, current, frac)
	local segs = ui.segments
	for i = 1, #segs do
		local fill = 0
		if i <= total then
			if i < current then
				fill = 1
			elseif i == current then
				fill = frac
			end
		end
		segs[i].fill:SetWidth(math.max(0.01, ui.segW * fill))
		segs[i].fill:SetShown(fill > 0)
	end
end

local function BoxOverlap(ax1, ay1, ax2, ay2, b)
	if not b then
		return 0
	end
	local w = math.max(0, math.min(ax2, b.R) - math.max(ax1, b.L))
	local h = math.max(0, math.min(ay2, b.T) - math.max(ay1, b.B))
	return w * h
end

--- Places the card beside the zone: right, left, below, above (with alignment fallbacks on each side). Stays strictly on
--- screen, never covers the outlined zone, and avoids covering window content when a free side exists.
local function CardPlace(box, cw, ch, winBox)
	local W, H = _G.UIParent:GetWidth() or 0, _G.UIParent:GetHeight() or 0
	local oz = { L = box.L - AIR - EDGE_W, B = box.B - AIR - EDGE_W, R = box.R + AIR + EDGE_W, T = box.T + AIR + EDGE_W }
	local cands = {
		{ x = box.R + GAP, top = box.T, side = "right" },
		{ x = box.R + GAP, top = box.B + ch, side = "right" },
		{ x = box.L - GAP - cw, top = box.T, side = "left" },
		{ x = box.L - GAP - cw, top = box.B + ch, side = "left" },
		{ x = box.L, top = box.B - GAP, side = "below" },
		{ x = box.R - cw, top = box.B - GAP, side = "below" },
		{ x = box.L, top = box.T + GAP + ch, side = "above" },
		{ x = box.R - cw, top = box.T + GAP + ch, side = "above" },
	}
	local bestX, bestTop, bestSide = 0, ch, "right"
	local bestZone, bestWin = math.huge, math.huge
	local maxX = math.max(0, W - cw)
	local maxTop = math.max(ch, H)
	for i = 1, #cands do
		local c = cands[i]
		local x = Clamp(c.x, 0, maxX)
		local top = Clamp(c.top, ch, maxTop)
		local zoneHit = BoxOverlap(x, top - ch, x + cw, top, oz)
		local winHit = BoxOverlap(x, top - ch, x + cw, top, winBox)
		if zoneHit == 0 and winHit == 0 then
			return x, top, c.side
		end
		if zoneHit < bestZone or (zoneHit == bestZone and winHit < bestWin) then
			bestX, bestTop, bestSide = x, top, c.side
			bestZone, bestWin = zoneHit, winHit
		end
	end
	return bestX, bestTop, bestSide
end

--- The card at its place, moved by the slide offset (dx, dy).
local function MoveCard(x, top, dx, dy)
	ui.card:ClearAllPoints()
	ui.card:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", x + dx, top + dy)
end

local function SetCardAlpha(a)
	ui.cardAlpha = a
	ui.card:SetAlpha(a)
end

-- ----------------------------------------------------------------------------
-- The card: texts, progress line, mouse hint, buttons
-- ----------------------------------------------------------------------------

--- A step's text key: a key, or a function of the window that returns the key (the text follows the window's mode).
local function StepKey(r, value)
	if type(value) == "function" then
		local ok, key = Agio.SafeCall("tour", "step.text", value, r.window)
		return (ok and type(key) == "string") and key or "?"
	end
	return value
end

--- Writes the step's texts and lays the card out. Returns the card's width and height.
local function LayoutCard(r, step, pos, total)
	local Theme = Agio.Theme
	local strings = r.def.strings
	local iconName = SectionIcon(r.window)
	local iconW = iconName and ICON or 0
	if iconName then
		Theme.Icon(ui.icon, iconName, "acc")
		ui.icon:SetSize(ICON, ICON)
		ui.icon:Show()
	else
		ui.icon:Hide()
	end
	local hasMouse = step.mouse ~= nil
	local mouseW = hasMouse and (MOUSE_W + MOUSE_GAP) or 0

	local titleText = Agio.Strings.T(strings, StepKey(r, step.title))
	local bodyText = Agio.Strings.T(strings, StepKey(r, step.text))
	local counterText = string.format(Agio.Strings.T("tour", "counter"), pos, total)
	local backText = Agio.Strings.T("tour", "back")
	local leaveText = Agio.Strings.T("tour", "leave")
	local nextText = (pos == total) and Agio.Strings.T("tour", "done") or Agio.Strings.T("tour", "next")
	ui.title:SetWidth(0)
	ui.title:SetText(titleText)
	ui.body:SetWidth(0)
	ui.body:SetText(bodyText)
	ui.counter:SetText(counterText)
	ui.back:SetText(backText)
	ui.leave:SetText(leaveText)
	ui.next:SetText(nextText)

	-- The width follows the text: one line when it fits, wrapped at the widest allowed (220 to 320 px, wider only when the
	-- bottom controls need room at a large text size).
	local natural = ui.body:GetStringWidth() or 0
	local titleNat = (ui.title:GetStringWidth() or 0) + iconW + (iconW > 0 and ICON_GAP or 0) + mouseW
	local counterW = ui.counter:GetStringWidth() or 0
	local buttonsW = (ui.leave:GetWidth() or 0) + (ui.back:GetWidth() or 0) + (ui.next:GetWidth() or 0) + 12
	local actW = counterW + buttonsW + 12
	local minW = math.max(CARD_MIN, actW + 2 * PAD)
	local w = Clamp(math.max(natural, titleNat, actW) + 2 * PAD, minW, math.max(CARD_MAX, minW))
	local inner = w - 2 * PAD

	local y = PAD
	local textX = PAD + iconW + (iconW > 0 and ICON_GAP or 0)
	ui.title:SetWidth(math.max(40, inner - (textX - PAD) - mouseW))
	local titleH = ui.title:GetStringHeight() or 15
	local rowH = math.max(titleH, iconW, hasMouse and MOUSE_H or 0)
	ui.icon:ClearAllPoints()
	ui.icon:SetPoint("TOPLEFT", ui.card, "TOPLEFT", PAD, -(y + (rowH - iconW) / 2))
	ui.title:ClearAllPoints()
	ui.title:SetPoint("TOPLEFT", ui.card, "TOPLEFT", textX, -(y + (rowH - titleH) / 2))
	if hasMouse then
		local mb = ui.mouseButtons
		ui.mouse:Show()
		ui.mouse:SetSize(MOUSE_W, MOUSE_H)
		ui.mouse:ClearAllPoints()
		ui.mouse:SetPoint("TOPRIGHT", ui.card, "TOPRIGHT", -PAD, -y)
		mb.left:ClearAllPoints()
		mb.left:SetPoint("TOPLEFT", ui.mouse, "TOPLEFT", 2, -2)
		mb.left:SetSize(6, 10)
		mb.middle:ClearAllPoints()
		mb.middle:SetPoint("TOP", ui.mouse, "TOP", 0, -2)
		mb.middle:SetSize(4, 8)
		mb.right:ClearAllPoints()
		mb.right:SetPoint("TOPRIGHT", ui.mouse, "TOPRIGHT", -2, -2)
		mb.right:SetSize(6, 10)
		local lit = step.mouse == "drag" and "left" or step.mouse
		for name, b in pairs(mb) do
			Theme.Paint(b, name == lit and "button.primary" or "progress")
		end
	else
		ui.mouse:Hide()
	end
	y = y + rowH + 8

	ui.body:SetWidth(inner)
	ui.body:ClearAllPoints()
	ui.body:SetPoint("TOPLEFT", ui.card, "TOPLEFT", PAD, -y)
	y = y + (ui.body:GetStringHeight() or 14) + 12

	-- Full-width segmented progress line.
	local segW = math.max(4, (inner - (total - 1) * SEG_GAP) / math.max(1, total))
	ui.segW = segW
	for i = 1, #ui.segments do
		local s = ui.segments[i]
		if i <= total then
			s.track:Show()
			s.track:ClearAllPoints()
			s.track:SetSize(segW, SEG_H)
			s.track:SetPoint("TOPLEFT", ui.card, "TOPLEFT", PAD + (i - 1) * (segW + SEG_GAP), -y)
			s.fill:ClearAllPoints()
			s.fill:SetPoint("TOPLEFT", s.track, "TOPLEFT", 0, 0)
			s.fill:SetPoint("BOTTOMLEFT", s.track, "BOTTOMLEFT", 0, 0)
		else
			s.track:Hide()
		end
	end
	y = y + SEG_H + 12

	-- Bottom row: counter on the left; Salir, Atrás and the main button on the right.
	local actH = math.max(ui.next:GetHeight() or 30, 26)
	ui.counter:ClearAllPoints()
	ui.counter:SetPoint("LEFT", ui.card, "TOPLEFT", PAD, -(y + actH / 2))
	ui.next:ClearAllPoints()
	ui.next:SetPoint("TOPRIGHT", ui.card, "TOPRIGHT", -PAD, -y)
	ui.back:ClearAllPoints()
	ui.back:SetPoint("TOPRIGHT", ui.next, "TOPLEFT", -6, 0)
	ui.leave:ClearAllPoints()
	ui.leave:SetPoint("TOPRIGHT", ui.back, "TOPLEFT", -6, 0)
	if pos <= 1 then
		ui.back:Disable()
	else
		ui.back:Enable()
	end
	local h = y + actH + PAD
	ui.card:SetSize(w, h)
	return w, h
end

-- ----------------------------------------------------------------------------
-- Steps
-- ----------------------------------------------------------------------------

--- The box of a step's zone now. Nil when the zone is not there; an `at` error is logged and skips the step.
local function StepBox(r, index)
	local step = r.def.steps[index]
	local ok, zone = Agio.SafeCall("tour", "step.at", step.at, r.window)
	if not ok then
		return nil, "at_error"
	end
	local box = BoxOf(zone)
	if not box then
		return nil, "no_zone"
	end
	return box, nil, zone
end

--- The indexes of the steps with a zone now, in order. A step without one is not counted.
local function VisibleSteps(r)
	local list = {}
	for i = 1, #r.def.steps do
		if not r.bad[i] and StepBox(r, i) then
			list[#list + 1] = i
		end
	end
	return list
end

local function PositionOf(list, index)
	for i = 1, #list do
		if list[i] == index then
			return i
		end
	end
	return nil
end

--- The step to show after `index` when it is no longer listed: the next listed one, else the last.
local function NearestVisible(list, index)
	for i = 1, #list do
		if list[i] > (index or 0) then
			return list[i]
		end
	end
	return list[#list]
end

--- Shows step `index`. `quiet` (a resize, a text or theme change) places everything at once; otherwise the light glides,
--- the outline follows, and the card arrives after the light. Returns false when the step cannot be shown.
local function ShowStep(r, index, quiet)
	local step = r.def.steps[index]
	if step.reveal and not quiet then
		local ok = Agio.SafeCall("tour", "step.reveal", step.reveal, r.window)
		if not ok then
			r.bad[index] = true
			Log("debug", "tour.skipped_step", "Step skipped: reveal failed", { window = r.key, step = index, reason = "reveal_error" })
			return false
		end
	end
	local box, why, zone = StepBox(r, index)
	if not box then
		if why then
			r.bad[index] = true
			Log("debug", "tour.skipped_step", "Step skipped", { window = r.key, step = index, reason = why })
		end
		return false
	end
	local owner = OwnerWindow(zone)
	r.otherWindow = (owner and owner ~= r.window) and owner or nil
	UpdateOverlayLevels(r)
	local winBox = CoverBox(r.window, r.otherWindow)
	local list = VisibleSteps(r)
	local pos = PositionOf(list, index) or #list
	local total = #list
	r.cur = index
	local firstLight = ui.cur == nil

	if quiet or not Motion or not Motion.AnimationsEnabled() or Motion.IsSuppressed() then
		ui.cur = box
		PaintBox(r, box)
		PaintSegments(total, pos, 1)
		local w, h = LayoutCard(r, step, pos, total)
		local x, top, side = CardPlace(box, w, h, winBox)
		ui.placed = { x = x, top = top, side = side }
		MoveCard(x, top, 0, 0)
		SetCardAlpha(1)
		Agio.Theme.Text.OnContainerShown(ui.card)
		Log("debug", "tour.step", "Tour step shown", { window = r.key, section = r.section, step = pos, of = total })
		return true
	end

	r.shown = (r.shown or 0) + 1
	Log("debug", "tour.step", "Tour step shown", { window = r.key, section = r.section, step = pos, of = total })

	-- The light glides from where it is (the whole window on the first step) to the zone.
	local from = ui.cur or WholeBox(r.window)
	local f = { L = from.L, B = from.B, R = from.R, T = from.T }
	Motion.Progress(ui.root, GLIDE, function(p)
		if run ~= r then
			return
		end
		local cur = {
			L = f.L + (box.L - f.L) * p,
			B = f.B + (box.B - f.B) * p,
			R = f.R + (box.R - f.R) * p,
			T = f.T + (box.T - f.T) * p,
		}
		ui.cur = cur
		PaintBox(r, cur)
		PaintSegments(total, pos, p)
		if p >= 1 then
			Tour.Arrive(r, step)
		end
	end)

	-- The card: the old one fades out; the new text and place are set while it is hidden; then it arrives 0.15 s after the light.
	local outFrom = firstLight and 0 or ui.cardAlpha
	local swapped = false
	Motion.Progress(ui.card, CARD_TOTAL, function(p)
		if run ~= r then
			return
		end
		local t = p * CARD_TOTAL
		if not swapped and t >= (outFrom > 0 and CARD_OUT or 0) then
			swapped = true
			local w, h = LayoutCard(r, step, pos, total)
			local x, top, side = CardPlace(box, w, h, winBox)
			ui.placed = { x = x, top = top, side = side }
			Agio.Theme.Text.OnContainerShown(ui.card)
		end
		local pl = ui.placed
		if not swapped then
			SetCardAlpha(outFrom * (1 - t / CARD_OUT))
			MoveCard(pl and pl.x or 0, pl and pl.top or 0, 0, 0)
			return
		end
		local inStart = GLIDE + CARD_WAIT
		local a = t >= inStart and Clamp((t - inStart) / CARD_IN, 0, 1) or 0
		SetCardAlpha(a)
		local off = SLIDE * (1 - a)
		local dx, dy = 0, 0
		if pl.side == "right" then
			dx = -off
		elseif pl.side == "left" then
			dx = off
		elseif pl.side == "below" then
			dy = off
		else
			dy = -off
		end
		MoveCard(pl.x, pl.top, dx, dy)
	end)
	return true
end

--- The light reached a step: the outline pulses once, and a mouse action's button breathes twice.
---@param r table
---@param step AgioTourStep
function Tour.Arrive(r, step)
	if run ~= r or not ui.built then
		return
	end
	Motion.Progress(ui.outline, PULSE, function(p)
		if run == r then
			ui.outline:SetAlpha(1 - 0.55 * math.sin(math.pi * p))
		end
	end)
	if step.mouse then
		local lit = ui.mouseButtons[step.mouse == "drag" and "left" or step.mouse]
		if lit then
			Motion.Progress(lit, BREATH, function(p)
				if run == r then
					lit:SetAlpha(0.55 + 0.45 * math.cos(4 * math.pi * p))
				end
			end)
		end
	end
end

--- Moves to the next listed step (or the previous one). Returns "last" or "first" at the ends.
local function GoStep(r, dir)
	local list = VisibleSteps(r)
	if #list == 0 then
		Tour.Finish(r, "empty", false)
		return "empty"
	end
	local pos = PositionOf(list, r.cur)
	local target
	if dir > 0 then
		if pos then
			target = list[pos + 1]
		else
			target = NearestVisible(list, r.cur)
			if target and target <= (r.cur or 0) then
				target = nil
			end
		end
		if not target then
			return "last"
		end
	else
		target = pos and list[pos - 1] or nil
		if not target then
			return "first"
		end
	end
	if not ShowStep(r, target, false) then
		return GoStep(r, dir)
	end
	return "ok"
end

local function IsLast(r)
	local list = VisibleSteps(r)
	return PositionOf(list, r.cur) == #list
end

-- ----------------------------------------------------------------------------
-- Ending
-- ----------------------------------------------------------------------------

--- Takes the overlay down and writes the end of the run. The caller decides what the reason marks.
local function Teardown(r, reason)
	if run ~= r then
		return
	end
	run = nil
	if ui.built then
		Motion.CancelProgress(ui.root)
		Motion.CancelProgress(ui.veilHost)
		Motion.CancelProgress(ui.card)
		Motion.CancelProgress(ui.outline)
		ui.root:Hide()
		ui.cur = nil
		ui.placed = nil
	end
	local open = r.window._agioTourOpen
	if open and (reason == "leave" or reason == "escape" or reason == "close") then
		open.left = true
	end
	Log("info", "tour.end", "Tour ended", { window = r.key, section = r.section, reason = reason, cause = r.cause, shown = r.shown or 0 }, (Now() - r.started) * 1000)
	if r.def and type(r.def.onEnd) == "function" then
		Agio.SafeCall("tour", "onEnd", r.def.onEnd, r.window, reason)
	end
	RefreshSharedButtons(r.window)
	Tour.OnBlockEnded()
end

--- Ends a run. `done` marks its section; `leave`, `escape` and `close` silence the window; the others mark nothing. An
--- animated ending opens the light to the whole window and fades the veil; the others end at once.
---@param r table
---@param reason string
---@param animated boolean
function Tour.Finish(r, reason, animated)
	if run ~= r or r.ending then
		return
	end
	if reason == "done" then
		MarkSeen(r.key, r.section)
	elseif reason == "leave" or reason == "escape" or reason == "close" then
		Silence(r.key)
	end
	if not animated or not Motion or not Motion.AnimationsEnabled() or Motion.IsSuppressed() then
		Teardown(r, reason)
		return
	end
	r.ending = true
	local whole = CoverBox(r.window, r.otherWindow)
	local from = ui.cur or whole
	local f = { L = from.L, B = from.B, R = from.R, T = from.T }
	Motion.Progress(ui.root, GLIDE, function(p)
		if run ~= r then
			return
		end
		local cur = {
			L = f.L + (whole.L - f.L) * p,
			B = f.B + (whole.B - f.B) * p,
			R = f.R + (whole.R - f.R) * p,
			T = f.T + (whole.T - f.T) * p,
		}
		ui.cur = cur
		PaintBox(r, cur)
		if p >= 1 then
			Motion.Progress(ui.veilHost, OUT_FADE, function(q)
				if run ~= r then
					return
				end
				ui.veilHost:SetAlpha(1 - q)
				SetCardAlpha(1 - q)
				ui.outline:SetAlpha(1 - q)
				if q >= 1 then
					Teardown(r, reason)
				end
			end)
		end
	end)
end

-- ----------------------------------------------------------------------------
-- Input
-- ----------------------------------------------------------------------------

--- The main button: the next step, or on the last one it ends the tour (`done`, which marks the section).
function Tour.Next()
	local r = run
	if not r or r.ending then
		return
	end
	if GoStep(r, 1) == "last" then
		Tour.Finish(r, "done", true)
	end
end

--- Atrás: the previous step.
function Tour.Back()
	local r = run
	if not r or r.ending then
		return
	end
	GoStep(r, -1)
end

--- Salir: leaves the tour and silences the window.
function Tour.Leave()
	local r = run
	if r and not r.ending then
		Tour.Finish(r, "leave", true)
	end
end

--- A left click on the dimmed area goes on. On the last step it does not pass the end: the main button pulses instead.
function Tour.OnDimClick()
	local r = run
	if not r or r.ending then
		return
	end
	if IsLast(r) then
		Motion.Progress(ui.next, NUDGE, function(p)
			if run == r then
				ui.next:SetAlpha(1 - 0.4 * math.sin(math.pi * p))
			end
		end)
		return
	end
	Tour.Next()
end

--- The keys of a tour: Left and Right move, Enter moves on, Escape leaves the tour and silences the window (the window
--- stays open). Other keys propagate to the game. SetPropagateKeyboardInput is not allowed in combat.
---@param key string
function Tour.OnKey(key)
	local r = run
	if not r or r.ending then
		return
	end
	local handled = key == "ESCAPE" or key == "LEFT" or key == "RIGHT" or key == "ENTER" or key == "RETURN"
	if ui.root.SetPropagateKeyboardInput and not InCombat() then
		ui.root:SetPropagateKeyboardInput(not handled)
	end
	if key == "ESCAPE" then
		Tour.Finish(r, "escape", true)
	elseif key == "LEFT" then
		GoStep(r, -1)
	elseif key == "RIGHT" or key == "ENTER" or key == "RETURN" then
		Tour.Next()
	end
end

-- ----------------------------------------------------------------------------
-- Starting
-- ----------------------------------------------------------------------------

--- Starts the tour of a window's current section. `cause` is "auto" (the first time: the automatic blocks apply) or
--- "button" (the "?"). Returns true when it started; a start that does not run marks nothing.
---@param window table
---@param cause string|nil
---@return boolean started
function Tour.Start(window, cause)
	if type(window) ~= "table" or not window.IsShown or not window:IsShown() then
		return false
	end
	local key = window._agioWindowKey
	local section = SectionOf(window)
	local def = Tour.Get(key, section)
	if not def then
		return false
	end
	if cause == "auto" then
		local why = AutoBlock(window)
		if why then
			Log("debug", "tour.deferred", "Automatic tour not started", { window = key, section = section, reason = why })
			return false
		end
	elseif InCombat() or ModalOpen() then
		Log("info", "tour.deferred", "Tour not started", { window = key, section = section, reason = InCombat() and "combat" or "modal" })
		return false
	end
	local r = { window = window, key = key, section = section, def = def, started = Now(), cause = cause or "button", bad = {}, shown = 0 }
	return Tour.StartRun(r)
end

--- Runs a prepared run: the overlay joins its window, the veil fades in, and the first listed step is shown.
---@param r table
---@return boolean started
function Tour.StartRun(r)
	local frames = EnsureUi()
	if not frames then
		Log("warn", "tour.unavailable", "Tour cannot be shown: no frame API", { window = r.key })
		return false
	end
	local list = VisibleSteps(r)
	if #list == 0 then
		Log("debug", "tour.deferred", "Tour not started: no zone to show", { window = r.key, section = r.section, reason = "no_zone" })
		return false
	end
	if run then
		Teardown(run, "restart")
	end
	local window = r.window
	local root = ui.root
	root:SetParent(window)
	root:ClearAllPoints()
	root:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
	root:SetSize(window:GetWidth() or 0, window:GetHeight() or 0)
	r.otherWindow = nil
	ui.levelBase = nil
	UpdateOverlayLevels(r)
	ui.cur = nil
	ui.placed = nil
	ui.cardAlpha = 0
	ui.card:SetAlpha(0)
	ui.outline:SetAlpha(1)
	ui.next:SetAlpha(1)
	root:Show()
	Agio.Theme.Text.OnContainerShown(root)
	run = r
	RefreshButton(window)
	if Motion and Motion.AnimationsEnabled() and not Motion.IsSuppressed() then
		ui.veilHost:SetAlpha(0)
		Motion.Progress(ui.veilHost, DIM_IN, function(p)
			if run == r then
				ui.veilHost:SetAlpha(p)
			end
		end)
	else
		ui.veilHost:SetAlpha(1)
	end
	Log("info", "tour.start", "Tour started", { window = r.key, section = r.section, cause = r.cause, steps = #list })
	if not ShowStep(r, list[1], false) then
		Teardown(r, "empty")
		return false
	end
	local open = window._agioTourOpen
	if open and r.cause == "auto" then
		open.autos = (open.autos or 0) + 1
	end
	return true
end

-- ----------------------------------------------------------------------------
-- Window hooks (Shell.lua calls Tour.Attach for every window frame)
-- ----------------------------------------------------------------------------

--- Schedules the automatic start of the window's current section, when it has a tour that is not seen or silenced.
---@param window table
---@param why string "open", "section" or "retry"
local function ScheduleAuto(window, why)
	local key = window._agioWindowKey
	local section = SectionOf(window)
	if not Tour.Get(key, section) or IsSeen(key, section) or IsSilenced(key) then
		waiting[window] = nil
		return
	end
	local open = window._agioTourOpen or { autos = 0, left = false }
	window._agioTourOpen = open
	if open.autos >= 1 and open.left then
		waiting[window] = nil
		return -- the player left the tour of this opening: no more automatic tours in it
	end
	local delay = OPEN_DELAY
	if open.autos >= 1 and why ~= "retry" then
		-- A second new section in the same opening waits until the player has stopped clicking, so it never interrupts one.
		delay = math.max(delay, lastClick + GRACE - Now())
	end
	local Theme = Agio.Theme
	if why == "open" and Theme and Theme.Window and Theme.Window.IsFollower and Theme.Window.IsFollower(window) then
		-- A window opened by another one (docked to it) starts only after the player clicks inside it.
		-- It leaves the pending start of its leader alone.
		waitWindow = window
		return
	end
	waiting[window] = nil
	timerGen = timerGen + 1
	timerWindow = window
	local gen = timerGen
	if type(_G.C_Timer) ~= "table" or type(_G.C_Timer.After) ~= "function" then
		return
	end
	_G.C_Timer.After(delay, function()
		if gen == timerGen then
			Tour.TryAuto(window)
		end
	end)
end

--- The automatic start: when the window is still shown and nothing blocks it. When blocked, the window waits for the block
--- to end and retries then once with the usual delay.
---@param window table
function Tour.TryAuto(window)
	if timerWindow == window then
		timerWindow = nil
	end
	if not window or not window.IsShown or not window:IsShown() then
		return
	end
	if Tour.Start(window, "auto") then
		waiting[window] = nil
		return
	end
	if run and run.window == window then
		return
	end
	local key = window._agioWindowKey
	local section = SectionOf(window)
	local open = window._agioTourOpen
	if Tour.Get(key, section) and not IsSeen(key, section) and not IsSilenced(key) and not (open and open.autos >= 1 and open.left) then
		if AutoBlock(window) ~= nil then
			waiting[window] = true
		end
	end
end

--- Retries the first open window whose automatic start was blocked, once nothing blocks it anymore. Never runs during
--- combat, never starts over another running guide, and uses the usual OPEN_DELAY.
function Tour.OnBlockEnded()
	if run then
		return
	end
	if timerWindow ~= nil then
		if timerWindow.IsShown and timerWindow:IsShown() then
			return
		end
		timerWindow = nil
	end
	for w in pairs(waiting) do
		local key = w._agioWindowKey
		local section = SectionOf(w)
		local open = w._agioTourOpen
		local shown = w.IsShown and w:IsShown()
		if not shown or not Tour.Get(key, section) or IsSeen(key, section) or IsSilenced(key) or (open and open.autos >= 1 and open.left) then
			waiting[w] = nil
		elseif AutoBlock(w) == nil then
			waiting[w] = nil
			ScheduleAuto(w, "retry")
			return
		end
	end
end

local function OnGlobalMouseDown()
	lastClick = Now()
	local w = waitWindow
	if w and w.IsMouseOver and w:IsMouseOver() then
		waitWindow = nil
		_G.C_Timer.After(0, function()
			Tour.TryAuto(w)
		end)
	end
end

--- Hooks a window frame: its show, hide, size, relayout and section drive the tour. Called once per window by
--- Theme.Window.Create. A window with no tour costs one table lookup when it opens.
---@param frame table
---@param key string the window's theme key
function Tour.Attach(frame, key)
	if type(frame) ~= "table" or not frame.HookScript or frame._agioTourAttached then
		return
	end
	---@cast frame table
	frame._agioTourAttached = true
	frame._agioWindowKey = frame._agioWindowKey or key
	attachedWindows[frame] = true
	frame:HookScript("OnShow", function(self)
		self._agioTourOpen = { autos = 0, left = false }
		RefreshButton(self)
		ScheduleAuto(self, "open")
	end)
	frame:HookScript("OnHide", function(self)
		if timerWindow == self then
			timerGen = timerGen + 1
			timerWindow = nil
		end
		if waitWindow == self then
			waitWindow = nil
		end
		waiting[self] = nil
		if run and run.window == self then
			Tour.Finish(run, "close", false)
		elseif run and run.otherWindow == self then
			Tour.Refresh(self)
		end
	end)
	frame:HookScript("OnSizeChanged", function(self)
		Tour.Refresh(self)
	end)
	if frame.titlebar and frame.titlebar.HookScript then
		frame.titlebar:HookScript("OnDragStop", function()
			Tour.Refresh(frame)
		end)
	end
	local relayout = frame.RelayoutShell
	if type(relayout) == "function" then
		frame.RelayoutShell = function(self, ...)
			relayout(self, ...)
			Tour.Refresh(self)
		end
	end
	local setSection = frame.SetSection
	if type(setSection) == "function" then
		frame.SetSection = function(self, id)
			if run and run.window == self and run.section ~= (id or "_") then
				Tour.Finish(run, "section", false)
			end
			setSection(self, id)
			Tour.NotifySection(self)
		end
	end
end

--- Shares the state (saved seen and silenced marks) of a window with another one: Farm's two windows count as one tour.
---@param key string the window whose marks are shared
---@param stateKey string the window that keeps them
function Tour.ShareState(key, stateKey)
	stateKeys[key] = stateKey
end

--- A window whose section changed without SetSection (the configuration window's page): ends a running tour of the old
--- section and schedules the first-time start of the new one. The window calls it after each change.
---@param window table
function Tour.NotifySection(window)
	if run and run.window == window and run.section ~= SectionOf(window) then
		Tour.Finish(run, "section", false)
	end
	if window.IsShown and window:IsShown() then
		RefreshButton(window)
		ScheduleAuto(window, "section")
	end
end

--- The window changed its layout (moved, resized, relayout, text size, language, skin): the running tour re-places itself
--- at once, with no animation. The window of the current zone refreshes the tour too (the docked buy lists). A change of
--- section ends it.
---@param window table
function Tour.Refresh(window)
	local r = run
	if not r or (window ~= r.window and window ~= r.otherWindow) or r.ending or not ui.built then
		return
	end
	if r.section ~= SectionOf(r.window) then
		Tour.Finish(r, "section", false)
		return
	end
	local list = VisibleSteps(r)
	if #list == 0 then
		Tour.Finish(r, "empty", false)
		return
	end
	local target = PositionOf(list, r.cur) and r.cur or NearestVisible(list, r.cur)
	ShowStep(r, target, true)
end

-- ----------------------------------------------------------------------------
-- Load-time listeners: the mouse (clicks for a docked window), combat, the theme and the language
-- ----------------------------------------------------------------------------

do
	local CreateFrame = _G.CreateFrame
	if type(CreateFrame) == "function" then
		local clicks = CreateFrame("Frame")
		clicks:RegisterEvent("GLOBAL_MOUSE_DOWN")
		clicks:SetScript("OnEvent", OnGlobalMouseDown)
		local combat = CreateFrame("Frame")
		combat:RegisterEvent("PLAYER_REGEN_DISABLED")
		combat:RegisterEvent("PLAYER_REGEN_ENABLED")
		combat:SetScript("OnEvent", function(_, event)
			if event == "PLAYER_REGEN_DISABLED" then
				if run then
					Tour.Finish(run, "combat", false)
				end
			elseif event == "PLAYER_REGEN_ENABLED" then
				Tour.OnBlockEnded()
			end
		end)
	end
	if Agio.Theme and Agio.Theme.OnChange then
		Agio.Theme.OnChange(function()
			if run then
				Tour.Refresh(run.window)
			end
		end)
	end
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("LANGUAGE_CHANGED", function()
			if run then
				Tour.Refresh(run.window)
			end
		end)
	end
end

-- Offline tests only: the pure readers and the state of the running tour.
Tour.ForTests = {
	box = BoxOf,
	place = CardPlace,
	autoBlock = AutoBlock,
	visibleSteps = function(r)
		return VisibleSteps(r)
	end,
	run = function()
		return run
	end,
	ui = function()
		return ui
	end,
	tours = function()
		return tours
	end,
	setClick = function(t)
		lastClick = t
	end,
	reset = function()
		if run then
			Teardown(run, "restart")
		end
		timerGen = timerGen + 1
		timerWindow = nil
		waitWindow = nil
		for w in pairs(waiting) do
			waiting[w] = nil
		end
		lastClick = -1000
		holds = {}
	end,
	resetUi = function()
		if run then
			Teardown(run, "restart")
		end
		if ui.root and ui.root.Hide then
			ui.root:Hide()
		end
		for k in pairs(ui) do
			ui[k] = nil
		end
	end,
}

return Tour
