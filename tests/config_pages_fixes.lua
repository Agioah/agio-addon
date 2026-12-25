-- Offline tests of the configuration pages changed by the redesign fix (PR #124, item 54, section D): the window size, the
-- texts of the minimap hint, the Auction House buy lists, the Mail page without its SQL rules, the Professions commission
-- (see prof_cut_auto.lua), the Data page's inline log (no separate window), and the About page's welcome status row.
-- The texts are checked in es and en against the prototype (design/prototype/windows/config.js). Loaded by tests/run.lua:
--   assert(loadfile("../tests/config_pages_fixes.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Strings = Agio.Strings
	assert(loadfile("Agio/UI/Config/ConfigStrings.lua"))()

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end

	local function Text(key, lang)
		local entry = Strings.Entry("cfg", key)
		AssertTrue(entry ~= nil, "the config string " .. key .. " exists")
		return entry[lang]
	end

	-- The es and en texts of one key, both checked exactly.
	local function Both(key, es, en)
		AssertEq(Text(key, "es"), es, key .. " in Spanish")
		AssertEq(Text(key, "en"), en, key .. " in English")
	end

	Test("Config texts: the minimap hint, the debug hint and the reset hints as the prototype writes them", function()
		Both("cfg_minimap_help", "Un clic abre el menú de Agio.", "A click opens the Agio menu.")
		AssertEq(Strings.Entry("cfg", "cfg_sec_ah_favorites"), nil, "the old Favorites scope section is gone")
		AssertEq(Strings.Entry("cfg", "cfg_favorites_scope_note"), nil, "the old Favorites scope note is gone")
		Both("cfg_debug_desc", "Mide la subasta y guarda más detalle en el registro. Déjalo apagado para jugar normal.",
			"Measures the Auction House and saves more detail in the log. Keep it off for normal play.")
		Both("cfg_sec_log", "REGISTRO", "LOG")
		Both("cfg_about_reset_help", "Todas las opciones de Agio vuelven a su valor predeterminado.",
			"Every Agio option goes back to its default value.")
		Both("cfg_about_welcome_help", "Vuelve a ver los pasos de la configuración inicial.", "See the first-time setup steps again.")
	end)

	Test("Config texts: the columns help and the alignment labels as the prototype writes them", function()
		Both("cfg_cols_help", "Marca las columnas que quieres ver, arrástralas o usa las flechas para ordenarlas. Elige la alineación de cada una.",
			"Tick the columns you want to see, drag them or use the arrows to order them. Choose the alignment of each one.")
		Both("cfg_align_left", "Izq.", "Left")
		Both("cfg_align_center", "Centro", "Center")
		Both("cfg_align_right", "Der.", "Right")
	end)

	Test("Config texts: the log buttons Open, Close and Clear are translated", function()
		Both("cfg_open_log", "Abrir registro", "Open log")
		Both("cfg_close_log", "Cerrar registro", "Close log")
		Both("cfg_clear_log", "Limpiar registro", "Clear log")
	end)

	Test("Config texts: the Mail rules strings and the separate log help are gone from the catalogue", function()
		AssertEq(Strings.Entry("cfg", "cfg_mail_rules"), nil, "the SQL rules section has no string")
		AssertEq(Strings.Entry("cfg", "cfg_mail_rule_remove_tip"), nil, "the SQL rule removal tip has no string")
		AssertEq(Strings.Entry("cfg", "cfg_log_help"), nil, "the log window's help has no string")
	end)

	Test("Config window: it opens at 1020 x 640 and resizes between 860 x 540 and 1280 x 860 (DECISIONS.md)", function()
		local src = ReadSource("Agio/UI/ConfigWindow.lua")
		AssertTrue(src:find('Theme.Window.Create({', 1, true) ~= nil, "the window is built with the shell")
		AssertTrue(src:find('key = "config"', 1, true) ~= nil, "the configuration shell key")
		local shell = ReadSource("Agio/UI/Theme/Shell.lua")
		AssertTrue(shell:find("config = { def = { 1020, 640 }, min = { 860, 540 }, max = { 1280, 860 } }", 1, true) ~= nil,
			"the window opens at 1020 x 640 and resizes between 860 x 540 and 1280 x 860")
		AssertEq(src:find("960", 1, true), nil, "the window no longer uses the former 960 width")
	end)

	Test("Mail page: the SQL rules section is gone; the saved data keeps the recent recipients, and the friends cache leaves the page", function()
		local src = ReadSource("Agio/UI/Config/ConfigMail.lua")
		AssertEq(src:find("mailAltMemory", 1, true), nil, "the page no longer reads the per-alt SQL memory")
		AssertEq(src:find("cfg_mail_rules", 1, true), nil, "the page no longer builds the SQL rules section")
		AssertEq(src:find('CT("cfg_mail_friends")', 1, true), nil, "the friends cache section is no longer on the page")
		AssertTrue(src:find("BuildSaved(b, History)", 1, true) ~= nil, "the saved data section stays")
	end)

	Test("About page: the welcome row shows its status as the row value, and its hint is the prototype's", function()
		local src = ReadSource("Agio/UI/Config/ConfigAbout.lua")
		AssertTrue(src:find("api.ControlRow(welcomeLabel", 1, true) ~= nil, "the welcome is a row of the page")
		AssertTrue(src:find("status:SetText(WelcomeStatusText())", 1, true) ~= nil, "the status is the row's value")
		AssertTrue(src:find('hint = CT("cfg_about_welcome_help")', 1, true) ~= nil, "the row carries the welcome hint")
		AssertTrue(src:find('CT("cfg_about_welcome_btn")', 1, true) ~= nil, "the button keeps its label")
	end)

	Test("Data page: the log opens inline (Abrir and Cerrar registro, Limpiar registro), with no separate log window", function()
		local src = ReadSource("Agio/UI/Config/ConfigData.lua")
		AssertTrue(src:find("LogViewer", 1, true) == nil, "the Data page does not open the log viewer window")
		AssertTrue(src:find("Agio.ClearLog()", 1, true) ~= nil, "Limpiar registro clears the log")
		AssertTrue(src:find('CT(open and "cfg_close_log" or "cfg_open_log")', 1, true) ~= nil, "the open button toggles between open and close")
		AssertTrue(src:find("entry.frame:SetShown(open)", 1, true) ~= nil, "the box shows and hides with the toggle")
		AssertTrue(src:find('api.Track(box, 0)', 1, true) ~= nil, "a closed box takes no height on the page")
		AssertTrue(src:find('CT("cfg_debug_desc")', 1, true) ~= nil, "the debug mode row carries its hint")
		AssertTrue(src:find('b.Section(CT("cfg_sec_log"))', 1, true) ~= nil, "the LOG section is built in every build")
		AssertTrue(src:find('b.Toggle(CT("cfg_debug_title")', 1, true) ~= nil, "the debug mode toggle is built in every build")
		AssertTrue(src:find('if Agio.DEV_MODE == true then\n\t\t\tb.Custom(function(api)', 1, true) ~= nil,
			"the log viewer rows are built in a development build only")
	end)

	Test("Log window: the standalone log viewer file is removed and the addon no longer lists it", function()
		local fh = io.open("Agio/UI/LogViewer.lua", "r")
		if fh then
			fh:close()
		end
		AssertEq(fh == nil, true, "Agio/UI/LogViewer.lua is removed")
		local toc = ReadSource("Agio/Agio.toc")
		AssertEq(toc:find("LogViewer", 1, true), nil, "Agio.toc does not list the log viewer")
	end)
end
