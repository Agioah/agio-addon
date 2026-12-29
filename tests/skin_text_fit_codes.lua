-- Text.Fit and the client's escape sequences (UI/Theme/Text.lua): a cut never stops inside a colour code, a texture or an
-- escaped bar, and a colour still open at the cut is closed with |r after the ellipsis.
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Text = Agio.Theme.Text

--- A font string stub whose width is 6 px per drawn character: colour codes take no room, a texture counts as one character.
local function FontString()
	local fs = { _text = "" }
	function fs.SetText(self, text)
		self._text = text or ""
	end
	function fs.GetText(self)
		return self._text
	end
	function fs.GetStringWidth(self)
		local drawn = self._text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "x"):gsub("||", "|")
		local n = 0
		for _ in drawn:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
			n = n + 1
		end
		return n * 6
	end
	return fs
end

Test("Text.Fit: a cut never stops inside a colour code, and an open colour is closed after the ellipsis", function()
	local fs = FontString()
	local full = "|cffffd10012g|r |cffc7c7cf34s|r / h"
	for maxW = 6, 6 * 14, 6 do
		local shown = Text.Fit(fs, full, maxW)
		AssertTrue(not shown:gsub("|c%x%x%x%x%x%x%x%x", ""):find("|c", 1, true), "no colour code is cut at " .. maxW .. " px: " .. shown)
		AssertTrue(fs:GetStringWidth() <= maxW or shown == "…", "the cut fits " .. maxW .. " px: " .. shown)
		local opens = select(2, shown:gsub("|c%x%x%x%x%x%x%x%x", ""))
		local closes = select(2, shown:gsub("|r", ""))
		AssertEq(opens, closes, "every colour of the cut is closed at " .. maxW .. " px: " .. shown)
	end
	AssertEq(Text.Fit(fs, full, 6 * 3), "|cffffd10012…|r", "a cut inside a coloured part keeps the colour and closes it")
	AssertEq(Text.Fit(fs, full, 1000), full, "a text that fits is kept whole")
end)

Test("Text.Fit: a texture and an escaped bar are kept whole by a cut", function()
	local fs = FontString()
	local shown = Text.Fit(fs, "a|TInterface\\Icons\\x:12|tbcdef", 6 * 3)
	AssertEq(shown, "a|TInterface\\Icons\\x:12|t…", "the texture is one piece")
	AssertEq(Text.Fit(fs, "a||bcdef", 6 * 3), "a||…", "the escaped bar is one piece")
end)

Test("Text.Fit & FitCell: maxW <= 0 preserves text and FitCell re-fits on OnContainerShown", function()
	local fs = FontString()
	local full = "Paño de lino tejido"
	AssertEq(Text.Fit(fs, full, 0), full, "maxW = 0 preserves full text instead of bare ellipsis")
	AssertEq(Text.Fit(fs, full, -10), full, "negative maxW preserves full text")
	AssertEq(Text.Fit(fs, full, 2), full, "maxW smaller than ellipsis preserves full text")

	local savedCreate, savedTimer = _G.CreateFrame, _G.C_Timer
	local timers = {}
	_G.CreateFrame = function() return {} end
	_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
	Text.ResetForTests()

	local ok, err = pcall(function()
		local container = { IsShown = function() return true end }
		local cell = FontString()
		cell._w = 0
		cell.GetWidth = function(self) return self._w end
		cell.GetParent = function() return container end
		cell.IsShown = function() return true end
		cell.SetFont = function() return true end
		cell.SetShadowOffset = function() end
		cell.SetTextColor = function() end
		Text.Register(cell, "cell")

		Text.FitCell(cell, full)
		AssertEq(cell:GetText(), full, "FitCell with zero width keeps readable text")

		-- Simulate layout completing and container showing.
		cell._w = 6 * 6
		timers = {}
		Text.OnContainerShown(container)
		local guard = 0
		while #timers > 0 and guard < 10 do
			guard = guard + 1
			local pending = timers
			timers = {}
			for i = 1, #pending do
				pending[i]()
			end
		end
		AssertTrue(cell:GetText() ~= full, "after layout width is ready, OnContainerShown re-fits the cell")
		AssertTrue(cell:GetStringWidth() <= 6 * 6 and cell:GetText() ~= "…", "re-fitted cell fits within 36 px with readable prefix")
	end)

	_G.CreateFrame = savedCreate
	_G.C_Timer = savedTimer
	Text.ResetForTests()
	if not ok then error(err, 0) end
end)

end
