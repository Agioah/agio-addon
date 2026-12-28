-- Offline tests for the grid cell helpers of the core (Theme.Text.FitCell and Theme.Text.MutedCell), used by the profession
-- tables: a cell is cut with an ellipsis to its column's width, a cell with no width yet takes its text whole, and a
-- secondary cell takes the muted token. The guard reads the six profession files: none keeps its own copy of the helpers.
-- Loaded by tests/run.lua before Sandbox.Seal(), because the guard reads the addon sources with io:
--   assert(loadfile("../tests/shared_grid_cells.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Text = Agio.Theme.Text

	-- A font string of the fake client: the text it holds, its width (six px a letter) and the colour it was given.
	local function NewFontString(width)
		local fs = { _text = "", _width = width, _color = nil }
		function fs:SetText(text) self._text = tostring(text or "") end
		function fs:GetText() return self._text end
		function fs:GetWidth() return self._width end
		function fs:GetStringWidth() return #self._text * 6 end
		function fs:SetWordWrap() end
		function fs:SetTextColor(r, g, b, a) self._color = { r, g, b, a } end
		return fs
	end

	Test("Grid cells: FitCell cuts a long text with an ellipsis to the column's width, and keeps a short one whole", function()
		local fs = NewFontString(60)
		Text.FitCell(fs, "Una línea de texto bastante más larga que la columna")
		AssertTrue(#fs:GetText() < #"Una línea de texto bastante más larga que la columna", "the long text is cut")
		AssertTrue(fs:GetText():sub(-#"…") == "…", "the cut text ends with the ellipsis")
		local short = NewFontString(300)
		Text.FitCell(short, "Corto")
		AssertEq(short:GetText(), "Corto", "a short text is kept whole")
	end)

	Test("Grid cells: FitCell with no width yet (before the first layout) takes the text whole", function()
		local fs = NewFontString(0)
		Text.FitCell(fs, "Sin ancho todavía, texto completo")
		AssertEq(fs:GetText(), "Sin ancho todavía, texto completo", "the text is set whole")
	end)

	-- A font string whose width is the width of the text it draws (six px a character, a UTF-8 character counted once), the
	-- reading a client gives for a cell that has no room of its own. A fixed width replaces it when given.
	local function NewDrawnFontString(fixedWidth)
		local fs = { _text = "", _fixed = fixedWidth }
		function fs:SetText(text) self._text = tostring(text or "") end
		function fs:GetText() return self._text end
		function fs:GetStringWidth() return (select(2, self._text:gsub("[^\128-\191]", ""))) * 6 end
		function fs:GetWidth() return self._fixed or self:GetStringWidth() end
		function fs:SetWordWrap() end
		function fs:SetTextColor() end
		return fs
	end

	Test("Grid cells: a name cut while the placeholder is drawn is not stuck on a bare ellipsis (the room is read with the whole text)", function()
		local fs = NewDrawnFontString()
		fs:SetText("?")
		Text.FitCell(fs, "Hierro de forja")
		AssertEq(fs:GetText(), "Hierro de forja", "the whole name is shown, not a lone ellipsis")
		Text.FitCell(fs, "Hierro de forja")
		AssertEq(fs:GetText(), "Hierro de forja", "the next render shows the same whole name")
	end)

	Test("Grid cells: a cell too narrow for one character and the ellipsis keeps the whole text, not a bare ellipsis", function()
		local fs = NewDrawnFontString(8)
		Text.FitCell(fs, "Hierro de forja")
		AssertEq(fs:GetText(), "Hierro de forja", "no bare ellipsis: the whole text stays until a room is known")
	end)

	Test("Grid cells: a cell cut with no room is cut again on the next pass once the room grows", function()
		local fs = NewDrawnFontString(8)
		Text.FitCell(fs, "Hierro de forja")
		fs._fixed = 60
		Text.FitCell(fs, "Hierro de forja")
		AssertTrue(fs:GetText():sub(-#"…") == "…", "the name is cut to the new room")
		AssertTrue(fs:GetStringWidth() <= 60, "the cut fits the room: " .. fs:GetText())
		AssertTrue(fs:GetText() ~= "…", "not a bare ellipsis")
	end)

	Test("Grid cells: MutedCell gives the cell the muted token's colour, read at each call", function()
		local fs = NewFontString(100)
		Text.MutedCell(fs)
		local m = Agio.Theme.Token("muted")
		AssertEq(fs._color[1], m[1], "the red channel is the muted token's")
		AssertEq(fs._color[2], m[2], "the green channel is the muted token's")
		AssertEq(fs._color[3], m[3], "the blue channel is the muted token's")
	end)

	-- The profession files that used to carry a copy: each one takes the shared helper and defines none of its own.
	Test("Grid cells: the six profession tables use the shared FitCell and the two MutedCell users use the shared MutedCell, with no copy", function()
		local function ReadSource(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local source = fh:read("*a")
			fh:close()
			return (source:gsub("\r\n", "\n"))
		end
		local fitUsers = { "Advisor.lua", "AltsTab.lua", "MaterialList.lua", "MaterialsTab.lua", "QueueTab.lua", "UnknownTab.lua" }
		for _, name in ipairs(fitUsers) do
			local src = ReadSource("Agio_Professions/UI/" .. name)
			AssertTrue(src:find("local FitCell = Agio.Theme.FitCell", 1, true) ~= nil, name .. " uses the shared FitCell")
			AssertTrue(src:find("local function FitCell", 1, true) == nil, name .. " keeps no copy of FitCell")
		end
		for _, name in ipairs({ "MaterialList.lua", "MaterialsTab.lua" }) do
			local src = ReadSource("Agio_Professions/UI/" .. name)
			AssertTrue(src:find("local MutedCell = Agio.Theme.MutedCell", 1, true) ~= nil, name .. " uses the shared MutedCell")
			AssertTrue(src:find("local function MutedCell", 1, true) == nil, name .. " keeps no copy of MutedCell")
		end
	end)
end
