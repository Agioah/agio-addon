-- Font fallback of the text helper (UI/Theme/Text.lua, Text.Apply): the fallback font object runs when SetFont fails.
-- Agio.SafeCall returns the pcall status first and the function's own results after it, so a SetFont that returns false or
-- raises an error must apply the fallback, and a SetFont that returns true or nothing must not.
-- Loaded by tests/run.lua with the harness helpers: (Test, AssertEq, AssertTrue).
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Text = Agio.Theme.Text

--- A font string stub: SetFont answers with `setFontResult` (or raises when `setFontRaises` is set), SetFontObject is counted.
local function FontString(setFontResult, setFontRaises)
	local fs = { _fontObjects = {}, _fontCalls = 0 }
	function fs.SetFont(self)
		self._fontCalls = self._fontCalls + 1
		if setFontRaises then
			error("font rejected")
		end
		return setFontResult
	end
	function fs.SetFontObject(self, object)
		self._fontObjects[#self._fontObjects + 1] = object
	end
	function fs.SetTextColor() end
	return fs
end

--- Runs Text.Apply on a fresh font string and returns it with the Agio.Log entries written meanwhile (errors of SafeCall).
local function Apply(setFontResult, setFontRaises)
	local fs = FontString(setFontResult, setFontRaises)
	local logs = {}
	local realLog = Agio.Log
	Agio.Log = function(level, mod, evt)
		logs[#logs + 1] = { level = level, mod = mod, evt = evt }
	end
	local ok, err = pcall(Text.Apply, fs, "text", 10)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return fs, logs
end

Test("font fallback: SetFont that reports success keeps the font; SetFontObject is not called", function()
	local fs = Apply(true)
	AssertEq(fs._fontCalls, 1, "SetFont is called once")
	AssertEq(#fs._fontObjects, 0, "the fallback font object is not applied")
end)

Test("font fallback: SetFont that returns false runs the SetFontObject fallback", function()
	local fs = Apply(false)
	AssertEq(fs._fontCalls, 1, "SetFont is called once")
	AssertEq(#fs._fontObjects, 1, "the fallback font object is applied once")
	AssertEq(fs._fontObjects[1], "GameFontHighlightSmall", "the fallback is the small highlight font object")
end)

Test("font fallback: SetFont that returns nothing is not a reported failure, so the font is kept", function()
	local fs = Apply(nil)
	AssertEq(#fs._fontObjects, 0, "no failure reported: the fallback font object is not applied")
end)

Test("font fallback: SetFont that raises an error runs the fallback and logs the error", function()
	local fs, logs = Apply(nil, true)
	AssertEq(#fs._fontObjects, 1, "an error in SetFont: the fallback font object is applied")
	local logged = false
	for _, entry in ipairs(logs) do
		if entry.level == "error" and entry.evt == "text.setfont" then
			logged = true
		end
	end
	AssertTrue(logged, "the SetFont error is logged at error level (text.setfont)")
end)

end
