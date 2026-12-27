-- The look of the windows with the window transparency switched on and off (issue #238, DECISIONS "Window transparency").
-- The real Welcome (every step, three skins and their navigations) and the Configuration window and the Dashboard are built on
-- recording frames, and the state of every region (shown, alpha, vertex and texture colours, gradient, anchors, text and text
-- colour) is kept. The switch is turned on, the degree moved, and the switch turned off, through the same Config.Set the
-- controls use. Then:
--   - off again, every region equals its first state (the colours, the alphas and the anchors);
--   - on, the texts, sizes, shown state and vertex colours of every region are the same; only the fills change (their alpha,
--     picture and solid colour), and the controls of the degree row (its dimmed slider, its switch) change with the switch;
--   - no error is logged while the repaint runs (a failing frame is logged once, and this test sees it).
-- Loaded by tests/run.lua after tests/window_transparency.lua:
--   assert(loadfile("../tests/window_transparency_look.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Theme = Agio.Theme
local Welcome = Agio.Welcome
assert(Theme and Theme.Paint and Welcome and Welcome.ForTests, "window_transparency_look: the theme and the Welcome must be loaded first")

local EPS = 1e-9

local function Near(a, b, msg)
	AssertTrue(type(a) == "number" and math.abs(a - b) < EPS, string.format("%s (expected %s, got %s)", msg, tostring(b), tostring(a)))
end

-- ---------------------------------------------------------------------------
-- Recording frames: a frame or a region keeps what the painter and the components give it. Regions are children of their
-- parent frame, so the state of a window is the walk of its tree.
-- ---------------------------------------------------------------------------
local function NewRegion(kind, parent)
	local obj = {
		__kind = kind,
		__parent = parent,
		__shown = true,
		__alpha = 1,
		__w = 100,
		__h = 40,
		__texts = {},
		__children = {},
		__scripts = {},
		__points = {},
	}
	if type(parent) == "table" and parent.__children then
		parent.__children[#parent.__children + 1] = obj
	end
	return setmetatable(obj, {
		__index = function(self, k)
			if k == "GetParent" then
				return function() return self.__parent end
			elseif k == "Show" then
				return function(s) s.__shown = true; return s end
			elseif k == "Hide" then
				return function(s) s.__shown = false; return s end
			elseif k == "SetShown" then
				return function(s, v) s.__shown = v and true or false; return s end
			elseif k == "IsShown" or k == "IsVisible" then
				return function(s) return s.__shown == true end
			elseif k == "SetAlpha" then
				return function(s, a) s.__alpha = a; return s end
			elseif k == "GetAlpha" then
				return function(s) return s.__alpha end
			elseif k == "SetVertexColor" then
				return function(s, r, g, b, a) s.vertex = { r, g, b, a or 1 }; return s end
			elseif k == "SetColorTexture" then
				-- A solid colour replaces the picture of a texture (the client shows one or the other).
				return function(s, r, g, b, a) s.color = { r, g, b, a or 1 }; s.picture = "solid"; return s end
			elseif k == "SetTexture" then
				return function(s, file) s.picture = file; s.color = nil; return s end
			elseif k == "SetGradient" then
				return function(s, orient, lo, hi)
					s.gradient = { orient = orient, lo = lo and { lo.r, lo.g, lo.b, lo.a } or nil, hi = hi and { hi.r, hi.g, hi.b, hi.a } or nil }
					return s
				end
			elseif k == "SetTextColor" then
				return function(s, r, g, b, a) s.textColor = { r, g, b, a or 1 }; return s end
			elseif k == "SetText" then
				return function(s, v) s.__texts.text = v; return s end
			elseif k == "GetText" then
				return function(s) return s.__texts.text end
			elseif k == "GetStringWidth" or k == "GetStringHeight" then
				return function() return 60 end
			elseif k == "GetWidth" then
				return function(s) return s.__w end
			elseif k == "GetHeight" then
				return function(s) return s.__h end
			elseif k == "SetWidth" then
				return function(s, v) s.__w = v; return s end
			elseif k == "SetHeight" then
				return function(s, v) s.__h = v; return s end
			elseif k == "SetSize" then
				return function(s, w, h) s.__w, s.__h = w, h; return s end
			elseif k == "GetFrameLevel" or k == "GetEffectiveScale" or k == "GetScale" then
				return function() return 1 end
			elseif k == "SetScript" then
				return function(s, ev, fn) s.__scripts[ev] = fn; return s end
			elseif k == "GetScript" then
				return function(s, ev) return s.__scripts[ev] end
			elseif k == "CreateTexture" then
				return function(s) return NewRegion("texture", s) end
			elseif k == "CreateMaskTexture" then
				return function(s) return NewRegion("mask", s) end
			elseif k == "CreateFontString" then
				return function(s) return NewRegion("fontstring", s) end
			elseif k == "SetPoint" then
				-- An anchor: point, relative point and offsets.
				return function(s, point, _, relPoint, x, y)
					s.__points[#s.__points + 1] = { point = point, relPoint = relPoint, x = x or 0, y = y or 0 }
					return s
				end
			elseif k == "ClearAllPoints" then
				return function(s) s.__points = {}; return s end
			elseif k == "SetAllPoints" then
				return function(s) s.__points = { { point = "ALL", x = 0, y = 0 } }; return s end
			elseif k == "EnableMouse" or k == "EnableMouseWheel" or k == "EnableKeyboard" or k == "SetClipsChildren" or k == "RegisterEvent" then
				return function(s) return s end
			elseif type(k) == "string" and not k:match("^%u") then
				return rawget(self, k)
			elseif type(k) == "string" and k:match("^Is") then
				return function() return false end
			elseif type(k) == "string" and k:match("^%u") then
				return function(s) return s end
			end
			return nil
		end,
	})
end

--- Runs `body` with the global CreateFrame of recording frames, and Agio.Log spied: returns the errors it logged, and the
--- frames built without a parent (the windows of the call).
local function WithRecordedFrames(body)
	local savedCreate = _G.CreateFrame
	local savedLog = Agio.Log
	local logged, roots = {}, {}
	_G.CreateFrame = function(_, _, parent)
		local f = NewRegion("frame", parent)
		if type(parent) ~= "table" then
			roots[#roots + 1] = f
		end
		return f
	end
	Agio.Log = function(level, mod, evt, msg, data, ...)
		if level == "error" then
			logged[#logged + 1] = { mod = mod, evt = evt, msg = tostring(msg), data = data or {} }
		end
		return savedLog(level, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(body)
	_G.CreateFrame = savedCreate
	Agio.Log = savedLog
	if not ok then
		error(err, 0)
	end
	return logged, roots
end

-- ---------------------------------------------------------------------------
-- The state of a tree of regions. A record has the part the transparency must keep (`fixed`), the fill alphas (`fills`,
-- which the transparency may change) and the anchors (`anchors`, which the gradient cut of a window may change).
-- ---------------------------------------------------------------------------
local function Col(c, withAlpha)
	if not c then return "nil" end
	if withAlpha then
		return string.format("%.4f,%.4f,%.4f,%.4f", c[1], c[2], c[3], c[4] or 1)
	end
	return string.format("%.4f,%.4f,%.4f", c[1], c[2], c[3])
end

local function Anchors(r)
	local parts = {}
	for i, p in ipairs(r.__points) do
		parts[i] = string.format("%s/%s/%g/%g", tostring(p.point), tostring(p.relPoint), p.x, p.y)
	end
	return table.concat(parts, ";")
end

local function Describe(r)
	-- A hidden region shows nothing: its colours and its picture are not part of its look (only its shown state is).
	local seen = r.__shown and r or {}
	local grad = "nil"
	if seen.gradient then
		grad = string.format("%s[%s|%s]", tostring(seen.gradient.orient), Col(seen.gradient.lo), Col(seen.gradient.hi))
	end
	local shown = r.__shown and "shown" or "hidden"
	local fixed = table.concat({
		r.__kind,
		r.__kind ~= "texture" and shown or "",
		r.__kind ~= "texture" and ("rgb=" .. Col(seen.vertex)) or "",
		"text=" .. tostring(r.__texts.text),
		"textColor=" .. Col(seen.textColor, true),
		string.format("size=%sx%s", tostring(r.__w), tostring(r.__h)),
	}, " ")
	local fills = table.concat({
		r.__kind == "texture" and ("shown=" .. shown) or "",
		"vertexA=" .. (seen.vertex and string.format("%.4f", seen.vertex[4] or 1) or "nil"),
		"colorA=" .. (seen.color and string.format("%.4f", seen.color[4] or 1) or "nil"),
		"rgb=" .. Col(seen.vertex),
		"picture=" .. tostring(seen.picture),
		"grad=" .. grad,
		"solid=" .. Col(seen.color),
		"gradA=" .. (seen.gradient and string.format("%.4f,%.4f", seen.gradient.lo and seen.gradient.lo[4] or 1, seen.gradient.hi and seen.gradient.hi[4] or 1) or "nil"),
	}, " ")
	local p = r.__parent
	local parent = p and string.format("%s %sx%s", tostring(p.__kind), tostring(p.__w), tostring(p.__h)) or "none"
	return { parent = parent, fixed = fixed, frameAlpha = string.format("%.4f", r.__alpha or 1), fills = fills, anchors = Anchors(r), kind = r.__kind }
end

--- The records of every region under `root`, in creation order (depth first).
local function Snapshot(root)
	local out = {}
	local function Walk(r, parentIndex)
		local index = #out + 1
		out[index] = Describe(r)
		out[index].parentIndex = parentIndex
		for _, child in ipairs(r.__children) do
			Walk(child, index)
		end
	end
	Walk(root, nil)
	return out
end

-- The first difference between two snapshots in one of their parts ("fixed", "fills", "anchors"), or nil.
local function FirstDiff(a, b, part)
	if #a ~= #b then
		return string.format("%d regions against %d", #a, #b)
	end
	for i = 1, #a do
		if a[i][part] ~= b[i][part] then
			return string.format("region %d (%s, parent %s): %s  ->  %s", i, a[i].kind, a[i].parent, tostring(a[i][part]), tostring(b[i][part]))
		end
	end
	return nil
end

-- Whether any fill differs in alpha between two snapshots of the same length.
local function AnyFillDiffers(a, b)
	for i = 1, math.min(#a, #b) do
		if a[i].fills ~= b[i].fills then return true end
	end
	return false
end

-- ---------------------------------------------------------------------------
-- Preferences and the Welcome on recording frames
-- ---------------------------------------------------------------------------
local KEYS = { "uiTransparency", "uiTransparencyPct", "uiVariation", "uiNavigation" }

--- Saves the preferences of the transparency and the look, runs `body`, and puts them back (also when it fails).
local function WithPrefs(body)
	local saved = {}
	for i, key in ipairs(KEYS) do
		saved[i] = Agio.Config.Get(key)
	end
	local ok, err = pcall(body)
	for i, key in ipairs(KEYS) do
		Agio.Config.Set(key, saved[i])
	end
	Theme.SetOpaque(false)
	if not ok then
		error(err, 0)
	end
end

local function Transparent(on, pct)
	Agio.Config.Set("uiTransparency", on == true)
	Agio.Config.Set("uiTransparencyPct", pct or 15)
end

--- The flat fill's alpha of a frame after its paint (the alpha of its vertex colour).
local function BgAlpha(frame)
	local tex = frame._agioBg
	if tex == nil then return nil end
	if tex.vertex then return tex.vertex[4] end
	if tex.color then return tex.color[4] end
	return nil
end

-- Loads files again with no client frame API, so that a module built on its next open keeps no window of an earlier file: the
-- window it builds then is made on the recording frames of this file. The configuration tests load their files the same way.
local function ReloadWithoutClient(files)
	local savedCreate = _G.CreateFrame
	_G.CreateFrame = nil
	local ok, err = pcall(function()
		for _, file in ipairs(files) do
			assert(loadfile(file))()
		end
	end)
	_G.CreateFrame = savedCreate
	if not ok then
		error(err, 0)
	end
end

local function EnsureWelcome()
	if not Welcome.ForTests.frame() then
		WithRecordedFrames(function()
			Welcome.ForTests.reset()
			Welcome.Open("viewer")
			Welcome.ForTests.reset()
		end)
	end
	return Welcome.ForTests.frame()
end

--- Runs one round trip of the Welcome at `step`, under the look of `variation` and `nav`: returns the errors logged and
--- the first difference found (nil when none).
local function RoundTripWelcome(variation, nav, step)
	local frame = EnsureWelcome()
	Agio.Config.Set("uiVariation", variation)
	Agio.Config.Set("uiNavigation", nav)
	local logged = WithRecordedFrames(function()
		Welcome.ForTests.reset()
		Transparent(false, 15)
		Welcome.Open("viewer")
		Welcome.ForTests.goTo(step)
		AssertEq(Welcome.ForTests.step(), step, "the welcome is on step " .. step)
		local before = Snapshot(frame)
		Welcome.ForTests.chooseTransparency("uiTransparency", true)
		local on = Snapshot(frame)
		Welcome.ForTests.chooseTransparency("uiTransparencyPct", 30)
		Welcome.ForTests.chooseTransparency("uiTransparencyPct", 15)
		Welcome.ForTests.chooseTransparency("uiTransparency", false)
		local off = Snapshot(frame)
		Welcome.ForTests.reset()
		-- The round trip: off equals the first state, in every part; on changed only the fills (their alpha).
		local diff = FirstDiff(before, off, "fixed") or FirstDiff(before, off, "frameAlpha") or FirstDiff(before, off, "fills") or FirstDiff(before, off, "anchors")
		if diff then
			error(string.format("%s / %s / step %d: after off, %s", variation, nav, step, diff), 0)
		end
		-- The degree slider is dimmed (frame alpha 0.4) while the switch is off and lit when it is on: only that frame's alpha
		-- changes, and the colours of the slider under it follow. Any other change of a region's own state is an error.
		-- The row of the degree (its slider and its switch) is the parent of the dimmed slider: its controls change their state
		-- with the switch, and a region under it may change.
		local dimmed, row = {}, {}
		for i = 1, #before do
			local a, b = before[i].frameAlpha, on[i] and on[i].frameAlpha
			if b ~= nil and a ~= b then
				if not (a == "0.4000" and b == "1.0000") then
					error(string.format("%s / %s / step %d: with the switch on, frame alpha %s -> %s (region %d)", variation, nav, step, a, b, i), 0)
				end
				dimmed[i] = true
				row[before[i].parentIndex or 0] = true
			end
		end
		for i = 1, #before do
			if before[i].fixed ~= on[i].fixed then
				local j, under = i, false
				while j and not under do
					under = dimmed[j] == true or row[j] == true
					j = before[j].parentIndex
				end
				if not under then
					error(string.format("%s / %s / step %d: with the switch on, region %d (%s) changed: %s  ->  %s", variation, nav, step, i, before[i].kind, before[i].fixed, on[i].fixed), 0)
				end
			end
		end
		if not AnyFillDiffers(before, on) then
			error(string.format("%s / %s / step %d: with the switch on no fill changed", variation, nav, step), 0)
		end
	end)
	return logged
end

-- ---------------------------------------------------------------------------
-- Tests
-- ---------------------------------------------------------------------------
Test("transparency look: the Welcome's every step, under the three skins and the navigations, round-trips: off gives back the first state, on changes only the fills", function()
	WithPrefs(function()
		-- The Welcome keeps the window it built first (of an earlier file): the module is loaded again, so its window is built here.
		ReloadWithoutClient({ "Agio/UI/Welcome.lua" })
		Welcome = Agio.Welcome
		-- One colour of each skin (sobria, recta, redondeada), and the one with a window gradient.
		local looks = { "noche", "ambar", "jade", "medianoche" }
		local navs = { "tabs", "side", "rail" }
		local steps = Welcome.ForTests.steps()
		local count = 0
		for _, variation in ipairs(looks) do
			for _, nav in ipairs(navs) do
				for step = 1, #steps do
					local logged = RoundTripWelcome(variation, nav, step)
					count = count + 1
					AssertEq(#logged, 0, string.format("%s / %s / step %d: no error is logged (%s)", variation, nav, step,
						logged[1] and (logged[1].evt .. ": " .. tostring(logged[1].data.error or logged[1].msg)) or ""))
				end
			end
		end
		AssertEq(count, #looks * #navs * #steps, "every combination was run")
	end)
end)

-- ---------------------------------------------------------------------------
-- The main windows: the Configuration window and the Dashboard, built once on recording frames
-- ---------------------------------------------------------------------------
local windows = {}

--- Builds a window with `open` on recording frames, once: returns its root frames (kept for the next tests).
local function EnsureWindow(name, open)
	if not windows[name] then
		local logged, roots = WithRecordedFrames(open)
		windows[name] = { roots = roots, logged = logged }
	end
	return windows[name]
end

--- The state of every root frame of a window, one snapshot after another.
local function SnapshotRoots(roots)
	local out = {}
	for _, root in ipairs(roots) do
		for _, record in ipairs(Snapshot(root)) do
			out[#out + 1] = record
		end
	end
	return out
end

--- Round trip of a window that is open: the switch on, the degree moved, the switch off; off equals the first state and on
--- changes only the fills (and the dimmed controls of the degree row).
local function RoundTripWindow(name, roots)
	local logged = WithRecordedFrames(function()
		Transparent(false, 15)
		local before = SnapshotRoots(roots)
		Transparent(true, 15)
		local on = SnapshotRoots(roots)
		Transparent(true, 30)
		Transparent(true, 15)
		Transparent(false, 15)
		local off = SnapshotRoots(roots)
		local diff = FirstDiff(before, off, "fixed") or FirstDiff(before, off, "frameAlpha") or FirstDiff(before, off, "fills") or FirstDiff(before, off, "anchors")
		if diff then
			error(string.format("%s: after off, %s", name, diff), 0)
		end
		local onDiff = FirstDiff(before, on, "fixed")
		if onDiff and #before == #on then
			error(string.format("%s: with the switch on, %s", name, onDiff), 0)
		end
		AssertTrue(#before == #on, string.format("%s: the switch on builds no region (%d against %d)", name, #before, #on))
		AssertTrue(AnyFillDiffers(before, on), name .. ": with the switch on a fill changed")
	end)
	return logged
end

-- The configuration window and its pages are loaded by the files of the window (the same list the configuration tests load).
local CONFIG_FILES = {
	"Agio/UI/Config/ConfigStrings.lua",
	"Agio/UI/Config/ConfigTooltips.lua",
	"Agio/UI/Config/ConfigColumns.lua",
	"Agio/UI/Config/ConfigAH.lua",
	"Agio/UI/Config/ConfigMail.lua",
	"Agio_Professions/UI/ConfigProfessionsPage.lua",
	"Agio_Accounting/UI/ConfigAccounting.lua",
	"Agio_Deals/UI/ConfigDealsPage.lua",
	"Agio_Farm/UI/ConfigFarmPage.lua",
	"Agio/UI/Config/ConfigUI.lua",
	"Agio/UI/Config/ConfigGame.lua",
	"Agio/UI/Config/ConfigData.lua",
	"Agio/UI/Config/ConfigAbout.lua",
	"Agio/UI/ConfigWindow.lua",
}

Test("transparency look: the Configuration window round-trips with the switch on and off, and builds without an error", function()
	WithPrefs(function()
		ReloadWithoutClient(CONFIG_FILES)
		local built = EnsureWindow("config", function()
			Agio.Config.Set("uiTransparency", false)
			Agio.UI.OpenConfig("viewer")
		end)
		AssertEq(#built.logged, 0, "the Configuration window builds without a logged error")
		AssertTrue(#built.roots > 0, "the Configuration window has a root frame")
		local logged = RoundTripWindow("config", built.roots)
		AssertEq(#logged, 0, "the Configuration window repaints without a logged error")
	end)
end)

Test("transparency look: the Dashboard round-trips with the switch on and off, and builds without an error", function()
	WithPrefs(function()
		ReloadWithoutClient({ "Agio/UI/DashboardFrame.lua" })
		local built = EnsureWindow("dashboard", function()
			Agio.Config.Set("uiTransparency", false)
			Agio.UI.DashboardFrame.BuildForTests()
		end)
		AssertEq(#built.logged, 0, "the Dashboard builds without a logged error")
		AssertTrue(#built.roots > 0, "the Dashboard has a root frame")
		local logged = RoundTripWindow("dashboard", built.roots)
		AssertEq(#logged, 0, "the Dashboard repaints without a logged error")
	end)
end)

-- ---------------------------------------------------------------------------
-- One failing frame does not stop the others: the repaint goes on, the failure is logged once.
-- ---------------------------------------------------------------------------
Test("transparency look: a frame whose repaint fails is logged once and every other frame is still repainted", function()
	WithPrefs(function()
		Transparent(false, 15)
		local win = NewRegion("frame", nil)
		Theme.Paint(win, "window")
		local before = NewRegion("frame", win)
		Theme.Paint(before, "panel")
		local broken = NewRegion("frame", win)
		Theme.Paint(broken, "panel")
		local after = NewRegion("frame", win)
		Theme.Paint(after, "panel")
		local _, _, _, wa = Theme.Get("win")
		local _, _, _, pa = Theme.Get("panel")
		-- The broken frame answers no parent once it is painted: its level cannot be read on the next repaint.
		broken.GetParent = function() error("broken frame: no parent") end
		local logged = WithRecordedFrames(function()
			Agio.Config.Set("uiTransparency", true)
			Agio.Config.Set("uiTransparencyPct", 15)
			Agio.Config.Set("uiTransparency", false)
			Agio.Config.Set("uiTransparency", true)
		end)
		broken.GetParent = nil
		AssertEq(#logged, 1, "the failing frame is logged once over three repaints")
		AssertTrue(tostring(logged[1].data.error):find("broken frame", 1, true) ~= nil, "the log carries the error")
		Near(BgAlpha(win), wa * 0.85, "the window before the failing frame is repainted")
		Near(BgAlpha(before), pa * 0.4, "the panel before the failing frame is repainted")
		Near(BgAlpha(after), pa * 0.4, "the panel after the failing frame is repainted")
		Theme.Paint(broken, "empty")
	end)
end)

-- ---------------------------------------------------------------------------
-- A translucent window with a gradient paints one flat fill, and no gradient
-- ---------------------------------------------------------------------------
Test("transparency look: a translucent window with a gradient paints one flat fill over the whole window, no gradient", function()
	WithPrefs(function()
		Agio.Config.Set("uiVariation", "medianoche")
		local gradient = Theme.Gradient("win")
		AssertTrue(type(gradient) == "table", "medianoche has a window gradient")

		Transparent(false, 15)
		local win = NewRegion("frame", nil)
		win.__w, win.__h = 900, 600
		Theme.Paint(win, "window")
		local gradientRegion = win._agioGradient
		AssertTrue(gradientRegion.__shown, "off: the window's gradient is painted")
		AssertEq(win._agioBg.__points[1].point, "ALL", "off: the flat fill covers the whole window")

		Transparent(true, 15)
		AssertTrue(not gradientRegion.__shown, "on: the window's gradient is hidden")
		AssertTrue(win._agioBg.__shown, "on: the flat fill shows")
		AssertEq(#win._agioBg.__points, 1, "on: the flat fill covers the whole window")
		AssertEq(win._agioBg.__points[1].point, "ALL", "on: the flat fill is set to the whole window")

		Transparent(false, 15)
		AssertTrue(gradientRegion.__shown, "off again: the window's gradient is painted")
		AssertEq(win._agioBg.__points[1].point, "ALL", "off again: the flat fill covers the whole window")
	end)
end)
end
