-- The minimap button's mark (#258): the white minimap_mark.png, tinted with the skin's accent (token acc) through
-- Icons.Bind. Covers the login (the button is built with the saved skin and accent, before any window opens), a skin
-- change and an accent change (the tint follows at once through Theme.OnChange), and that the retired minimap.png and
-- portrait_* entries are gone (#261).
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/minimap_icon.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Theme = Agio.Theme
local Icons = Theme.Icons
local data = Agio.ThemeData

local MEDIA = "Interface\\AddOns\\Agio\\Media\\"
local MARK = MEDIA .. "minimap_mark.png"

local function Near(a, b)
	return math.abs(a - b) < 1e-6
end

-- ----------------------------------------------------------------------------
-- Widget stub: the methods MinimapButton.lua and Icons.Bind call. Textures record the path and the vertex colour.
-- Every other capitalised method is a no-op, as in the client.
-- ----------------------------------------------------------------------------
local textures = {}
local frames = {}

local function Noop() end

local W = {}
local WMeta = {}
WMeta.__index = function(t, k)
	local v = W[k]
	if v ~= nil then
		return v
	end
	if type(k) == "string" and k:match("^%u") then
		return Noop
	end
	return nil
end

local function NewWidget(kind, name)
	local w = setmetatable({ __type = kind, __name = name, __scripts = {} }, WMeta)
	frames[#frames + 1] = w
	return w
end

function W.CreateTexture(self)
	local t = NewWidget("Texture", nil)
	textures[#textures + 1] = t
	return t
end

function W.SetTexture(self, path)
	self.path = path
end

function W.SetVertexColor(self, r, g, b, a)
	self.vc = { r, g, b, a }
end

function W.SetTexCoord() end
function W.SetAlpha(self, a) self.alpha = a end
function W.SetScript(self, event, fn) self.__scripts[event] = fn end

-- Loads MinimapButton.lua with its creation callback run at once (the addon-ready moment), and returns the button and
-- its mark texture. The stubs are restored by the caller.
local function BuildButton()
	local realOnReady = Agio.OnReady
	local ready = nil
	Agio.OnReady = function(fn) ready = fn end
	local chunk, err = loadfile("Agio/UI/MinimapButton.lua")
	assert(chunk, "MinimapButton.lua does not load: " .. tostring(err))
	chunk()
	Agio.OnReady = realOnReady
	assert(type(ready) == "function", "MinimapButton.lua registers no creation callback")
	ready()
	local button = nil
	for _, f in ipairs(frames) do
		if f.__name == "AgioMinimapButton" then
			button = f
		end
	end
	local mark = nil
	for _, t in ipairs(textures) do
		if t.path == MARK then
			mark = t
		end
	end
	return button, mark
end

-- Runs `fn` with the client stubs in place, then restores every global and the saved preferences, pass or fail.
local function WithStubs(fn)
	local saved = { CreateFrame = _G.CreateFrame, Minimap = _G.Minimap, UnitClass = _G.UnitClass, RAID_CLASS_COLORS = _G.RAID_CLASS_COLORS }
	local savedVar, savedAcc = Agio.Config.Get("uiVariation"), Agio.Config.Get("uiAccent")
	local ok, err = pcall(function()
		textures, frames = {}, {}
		_G.CreateFrame = function(kind, name) return NewWidget(kind, name) end
		_G.Minimap = NewWidget("Frame", "Minimap")
		fn()
	end)
	_G.CreateFrame, _G.Minimap = saved.CreateFrame, saved.Minimap
	_G.UnitClass, _G.RAID_CLASS_COLORS = saved.UnitClass, saved.RAID_CLASS_COLORS
	Agio.Config.Set("uiVariation", savedVar)
	Agio.Config.Set("uiAccent", savedAcc)
	Theme.NotifyChange("uiVariation")
	Theme.NotifyChange("uiAccent")
	if not ok then
		error(err, 0)
	end
end

local function AssertTint(mark, token, msg)
	AssertTrue(mark ~= nil and mark.vc ~= nil, msg .. ": the mark is tinted")
	local r, g, b = Theme.Get(token)
	AssertTrue(Near(mark.vc[1], r) and Near(mark.vc[2], g) and Near(mark.vc[3], b),
		msg .. ": the tint is the colour of the token " .. token)
end

-- ----------------------------------------------------------------------------
-- The asset and the registry
-- ----------------------------------------------------------------------------

Test("minimap icon: the mark is its own registered file, and the retired minimap.png entries are gone", function()
	AssertEq(Icons.Path("minimap_mark"), MARK, "minimap_mark is the new mark file")
	AssertEq(Agio.Kit.Icons.minimap_mark, MARK, "Agio.Kit.Icons.minimap_mark is registered once in the core")
	AssertEq(Icons.Has("minimap"), false, "minimap is removed")
	AssertEq(Icons.Has("portrait_auction"), false, "portrait_auction is removed")
	AssertEq(Icons.Has("portrait_mail"), false, "portrait_mail is removed")
	AssertEq(Icons.Has("portrait_accounting"), false, "portrait_accounting is removed")
	local f = io.open("Agio/Media/minimap.png", "rb")
	if f then f:close() end
	AssertEq(f, nil, "Media/minimap.png is removed")
end)

Test("title bar logo: TitleBar.Place paints the (A) logo role by default and hides it when logo is false (#261)", function()
	WithStubs(function()
		local painted = {}
		local realPaint = Theme.Paint
		Theme.Paint = function(frame, role, opts)
			painted[#painted + 1] = { frame = frame, role = role, opts = opts }
			return realPaint(frame, role, opts)
		end
		local ok, err = pcall(function()
			local bar = NewWidget("Frame", nil)
			local title = NewWidget("FontString", nil)
			local closeBtn = NewWidget("Button", nil)
			local owner = NewWidget("Frame", nil)
			Theme.TitleBar.Place(owner, bar, title, closeBtn, { titleInset = 10, closeInset = 4 })
			AssertTrue(bar._twLogoFrame ~= nil, "TitleBar.Place creates the logo frame by default")
			AssertEq(bar._twLogo, nil, "TitleBar.Place does not draw a minimap texture by default")
			local sawLogo = false
			for _, p in ipairs(painted) do
				if p.frame == bar._twLogoFrame and p.role == "logo" then
					sawLogo = true
				end
			end
			AssertTrue(sawLogo, "TitleBar.Place paints the logo role")

			local hiddenBar = NewWidget("Frame", nil)
			Theme.TitleBar.Place(owner, hiddenBar, NewWidget("FontString", nil), NewWidget("Button", nil), { logo = false })
			AssertEq(hiddenBar._twLogoFrame, nil, "logo = false creates no logo frame")
			AssertEq(hiddenBar._twLogo, nil, "logo = false creates no logo texture")
		end)
		Theme.Paint = realPaint
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("minimap icon: the mark is a bundled 64x64 RGBA PNG with a white mark (the client tints it)", function()
	local f = io.open("Agio/Media/minimap_mark.png", "rb")
	AssertTrue(f ~= nil, "minimap_mark.png is bundled")
	if f then
		local head = f:read(26)
		f:close()
		AssertEq(head:sub(1, 8), "\137PNG\r\n\26\n", "the PNG signature")
		AssertEq(string.byte(head, 26), 6, "colour type 6 (RGBA, transparent background)")
		local w = head:byte(17) * 16777216 + head:byte(18) * 65536 + head:byte(19) * 256 + head:byte(20)
		local h = head:byte(21) * 16777216 + head:byte(22) * 65536 + head:byte(23) * 256 + head:byte(24)
		AssertEq(w, 64, "width 64")
		AssertEq(h, 64, "height 64")
	end
end)

-- ----------------------------------------------------------------------------
-- The button at login, a skin change and an accent change
-- ----------------------------------------------------------------------------

Test("minimap icon: at login the button shows the mark tinted with the saved skin's accent", function()
	WithStubs(function()
		Agio.Config.Set("uiVariation", "obsidiana")
		Agio.Config.Set("uiAccent", "default")
		local button, mark = BuildButton()
		AssertTrue(button ~= nil, "the minimap button is created at login")
		AssertTrue(mark ~= nil, "the button draws minimap_mark.png")
		AssertTint(mark, "acc", "at login")
		local expected = data.variations.obsidiana.colors.acc
		AssertTrue(Near(mark.vc[1], expected.r) and Near(mark.vc[2], expected.g) and Near(mark.vc[3], expected.b),
			"at login the obsidiana accent is the tint")
	end)
end)

Test("minimap icon: a skin change re-tints the mark at once, with no reload", function()
	WithStubs(function()
		Agio.Config.Set("uiVariation", "obsidiana")
		Agio.Config.Set("uiAccent", "default")
		local _, mark = BuildButton()
		local before = { mark.vc[1], mark.vc[2], mark.vc[3] }
		Agio.Config.Set("uiVariation", "noche")
		Theme.NotifyChange("uiVariation")
		AssertTint(mark, "acc", "after the skin change to noche")
		AssertTrue(not (Near(mark.vc[1], before[1]) and Near(mark.vc[2], before[2]) and Near(mark.vc[3], before[3])),
			"noche has another accent than obsidiana, so the mark changed colour")
		local expected = data.variations.noche.colors.acc
		AssertTrue(Near(mark.vc[1], expected.r) and Near(mark.vc[2], expected.g) and Near(mark.vc[3], expected.b),
			"the noche accent is the new tint")
	end)
end)

Test("minimap icon: the class accent re-tints the mark at once, and the default accent gives it back", function()
	WithStubs(function()
		local classColour = { r = 0.78, g = 0.61, b = 0.43 }
		_G.UnitClass = function() return "Warrior", "WARRIOR" end
		_G.RAID_CLASS_COLORS = { WARRIOR = classColour }
		Agio.Config.Set("uiVariation", "noche")
		Agio.Config.Set("uiAccent", "default")
		local _, mark = BuildButton()
		Agio.Config.Set("uiAccent", "class")
		Theme.NotifyChange("uiAccent")
		AssertEq(Theme.AccentKey(), "class", "the class accent is active")
		AssertTrue(Near(mark.vc[1], classColour.r) and Near(mark.vc[2], classColour.g) and Near(mark.vc[3], classColour.b),
			"the mark takes the class colour")
		Agio.Config.Set("uiAccent", "default")
		Theme.NotifyChange("uiAccent")
		AssertTint(mark, "acc", "after the default accent is back")
	end)
end)

Test("minimap icon: a mark built with the class accent at login takes the class colour from the start", function()
	WithStubs(function()
		local classColour = { r = 0.67, g = 0.83, b = 0.45 }
		_G.UnitClass = function() return "Hunter", "HUNTER" end
		_G.RAID_CLASS_COLORS = { HUNTER = classColour }
		Agio.Config.Set("uiVariation", "aurora")
		Agio.Config.Set("uiAccent", "class")
		local _, mark = BuildButton()
		AssertTrue(mark ~= nil and mark.vc ~= nil, "the mark is tinted at login")
		AssertTrue(Near(mark.vc[1], classColour.r) and Near(mark.vc[2], classColour.g) and Near(mark.vc[3], classColour.b),
			"at login with the class accent the mark is the class colour")
	end)
end)

end
