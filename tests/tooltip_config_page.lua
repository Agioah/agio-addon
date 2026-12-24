-- Offline tests of the Tooltips page of the configuration window against the prototype (design/prototype/windows/config.js,
-- the Tooltips page; design/prototype/windows/tooltip.js for the sample): the two line labels, the preview's type line and
-- its empty state, the stacked layout (the lines list above the preview) and the icons of each row (the grip and the
-- arrows are icons alone). The layout and the row icons are read from the source, as the other configuration guards do.
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	-- The configuration texts are registered by their own module, which tests/run.lua does not load at the top.
	assert(loadfile("Agio/UI/Config/ConfigStrings.lua"))()

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- Runs fn with the client locale replaced (Strings.Lang reads GetLocale on every call).
	local function WithLocale(locale, fn)
		local prev = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = prev
		if not ok then
			error(err, 0)
		end
	end

	local function Text(locale, key)
		local out
		WithLocale(locale, function()
			out = Agio.Strings.T("cfg", key)
		end)
		return out
	end

	Test("Tooltips page labels: Precio de mercado and Mínimo hoy en subasta, with their English equivalents", function()
		AssertEq(Text("esES", "cfg_tt_market"), "Precio de mercado", "es: the market line is Precio de mercado")
		AssertEq(Text("esES", "cfg_tt_min_today"), "Mínimo hoy en subasta", "es: the minimum line is Mínimo hoy en subasta")
		AssertEq(Text("enUS", "cfg_tt_market"), "Market price", "en: the market line is Market price")
		AssertEq(Text("enUS", "cfg_tt_min_today"), "Today's AH low", "en: the minimum line is Today's AH low")
	end)

	Test("Tooltips page preview: the sample's type line is Material de oficio, and the empty state is the prototype's text", function()
		AssertEq(Text("esES", "cfg_tt_sample_type"), "Material de oficio", "es: the type line of the sample item")
		AssertEq(Text("esES", "cfg_tt_empty"), "Sin líneas: el tooltip solo muestra el nombre.", "es: the empty state with no line on")
		AssertEq(Text("enUS", "cfg_tt_sample_type"), "Trade Goods", "en: the type line of the sample item")
		AssertTrue(Text("enUS", "cfg_tt_empty"):find("only shows the name", 1, true) ~= nil, "en: the empty state says the tooltip only shows the name")
	end)

	Test("Tooltips page layout: the lines list sits above the preview at the page's width (no side-by-side split)", function()
		local src = ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		AssertEq(src:find("0.54", 1, true), nil, "the list no longer takes a share of the width beside the preview")
		AssertEq(src:find("COLUMN_GAP", 1, true), nil, "no column gap of a side-by-side layout is left")
		AssertTrue(src:find('previewCol:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -(listBlockH + STACK_GAP))', 1, true) ~= nil,
			"the preview is anchored under the list block")
		AssertTrue(src:find('listCol:SetSize(w, listBlockH)', 1, true) ~= nil, "the list takes the full width of the page")
	end)

	Test("Tooltips page rows: the grip and the arrows are the icons alone, with the icons the Theme registers", function()
		local src = ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		AssertTrue(Agio.Theme.Icons.Has("drag") and Agio.Theme.Icons.Has("up") and Agio.Theme.Icons.Has("down"),
			"the theme registers the drag, up and down icons")
		AssertTrue(src:find('Agio.Theme.Icons.Bind(row._handle, "drag", "muted")', 1, true) ~= nil, "the grip is the drag icon")
		AssertTrue(src:find('Theme.Button.CreateIcon(row, "up"', 1, true) ~= nil, "the up arrow is the up icon")
		AssertTrue(src:find('Theme.Button.CreateIcon(row, "down"', 1, true) ~= nil, "the down arrow is the down icon")
		AssertEq(src:find('"::"', 1, true), nil, "no text glyph stands for the grip")
		AssertEq(src:find('"^"', 1, true), nil, "no text glyph stands for the up arrow")
		AssertEq(src:find('"v"', 1, true), nil, "no text glyph stands for the down arrow")
	end)
end
