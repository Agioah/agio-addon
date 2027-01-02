-- Theme icon tests: the registry of icons (UI/Theme/Icons.lua, generated glyphs in UI/Theme/IconsData.lua) through
-- Agio.Theme.Icons.Apply. Covers every bundled glyph (a 64x64 RGBA PNG under Media/Icons), the content icon (agio, the
-- minimap logo) and the rule that drawing an icon never asks the client for a file.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Icons = Agio.Theme.Icons

local MEDIA = "Interface\\AddOns\\Agio\\Media\\"
local LOGO_PATH = MEDIA .. "agio.png"

-- ----------------------------------------------------------------------------
-- Stubs: a texture with the methods Icons.Apply calls. Methods only, no fallbacks.
-- ----------------------------------------------------------------------------

local function NewTex()
	local t = { _shown = true }
	function t.SetTexture(self, path) self._path = path end
	function t.SetTexCoord(self, l, r, top, b) self._coord = { l, r, top, b } end
	function t.SetAtlas(self, atlas) self._atlas = atlas end
	function t.SetAlpha(self, a) self._alpha = a end
	return t
end

-- Runs `fn`, then `restore` whatever happens, and rethrows a failure of `fn`.
local function Restoring(restore, fn)
	local ok, err = pcall(fn)
	restore()
	if not ok then
		error(err, 0)
	end
end

-- ----------------------------------------------------------------------------
-- The glyphs: every registered icon is a bundled 64x64 RGBA PNG (white on a transparent background)
-- ----------------------------------------------------------------------------

local function Be32(s, i)
	local b1, b2, b3, b4 = string.byte(s, i, i + 3)
	return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

Test("theme icons: every registered glyph is a bundled 64x64 RGBA PNG", function()
	local count = 0
	for name, path in pairs(Agio.ThemeIcons) do
		local rel = path:gsub("^Interface\\AddOns\\", ""):gsub("\\", "/")
		local f = io.open(rel, "rb")
		AssertTrue(f ~= nil, name .. ": " .. rel .. " is bundled")
		if f then
			local head = f:read(26)
			f:close()
			AssertEq(head:sub(1, 8), "\137PNG\r\n\26\n", name .. ": the PNG signature")
			AssertEq(Be32(head, 17), 64, name .. ": width 64")
			AssertEq(Be32(head, 21), 64, name .. ": height 64")
			AssertEq(string.byte(head, 26), 6, name .. ": colour type 6 (RGBA, transparent background)")
			count = count + 1
		end
	end
	AssertTrue(count > 50, "the glyph set is registered (" .. count .. " glyphs)")
	AssertEq(Icons.Path("favorite"), Agio.ThemeIcons.ribbon_fill, "a favorite is the prototype's filled ribbon")
	AssertEq(Icons.Path("favorite_off"), Agio.ThemeIcons.ribbon, "an item that is not a favorite is the ribbon's outline")
end)

-- ----------------------------------------------------------------------------
-- agio: the Agio logo is content; the minimap button and the Kit name use it
-- ----------------------------------------------------------------------------

Test("skin icons: the agio logo is drawn as content and is the Kit name agio", function()
	local tex = NewTex()
	AssertEq(Icons.Apply(tex, "agio"), true, "the Agio skin draws the agio logo")
	AssertEq(tex._path, LOGO_PATH, "the logo is Media/agio.png")
	AssertEq(Agio.Kit.Icons.agio, LOGO_PATH, "Agio.Kit.Icons.agio is the registered logo path")
	local f = io.open("Agio/Media/agio.png", "rb")
	AssertTrue(f ~= nil, "Media/agio.png is bundled")
	if f then
		local head = f:read(26)
		f:close()
		AssertEq(head:sub(1, 8), "\137PNG\r\n\26\n", "agio.png PNG signature")
		AssertEq(Be32(head, 17), 128, "agio.png width 128")
		AssertEq(Be32(head, 21), 128, "agio.png height 128")
		AssertEq(string.byte(head, 26), 6, "agio.png colour type 6 (RGBA)")
	end
end)

-- ----------------------------------------------------------------------------
-- No file check: drawing an icon never asks the client for a file
-- ----------------------------------------------------------------------------

Test("skin icons: there is no file check, so GetFileIDFromPath is never asked and Icons.FileExists is gone", function()
	local asked = 0
	local prevGet = _G.GetFileIDFromPath
	_G.GetFileIDFromPath = function()
		asked = asked + 1
		return nil
	end
	Restoring(function()
		_G.GetFileIDFromPath = prevGet
	end, function()
		Icons.Apply(NewTex(), "close")
		Icons.Apply(NewTex(), "favorite")
		AssertEq(asked, 0, "drawing icons does not ask the client for files")
		AssertEq(Icons.FileExists, nil, "the file guard is removed")
	end)
end)

end
