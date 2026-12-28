-- Offline tests of the error report (#262): Agio/Core/ErrorReport.lua (Build, Sanitize, Collect) and the Help rows of the
-- About page (their search keywords). Build takes hostile sample facts: the report must hold none of the player's names,
-- BattleTags, e-mail addresses, paths, item links or money icons, and it keeps only Agio's own last three errors.
-- Loaded by tests/run.lua after tests/config_search.lua, which exports the configuration window's helpers:
--   assert(loadfile("../tests/error_report.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.ErrorReport and Agio.Strings and Agio.Log, "error_report: the core modules must be loaded first")
local R = Agio.ErrorReport
local kit = _G.__configWindowKit
assert(kit, "error_report: tests/config_window.lua must run first")

-- The sources of the buttons that take from the mailbox and craft: read at load time (the sandbox seals io later).
local function SourceOf(path)
	local fh = assert(io.open(path, "r"), "cannot open " .. path)
	local text = fh:read("*a")
	fh:close()
	return (text:gsub("\r\n", "\n"))
end
local MAIL_READER_SRC = SourceOf("Agio_Mail/UI/Mail/MailReaderPanel.lua")
local QUEUE_TAB_SRC = SourceOf("Agio_Professions/UI/QueueAside.lua")

-- The report's labels, as the configuration window passes them (the es texts are the player's language in the tests).
local LABELS = {
	version = "Agio %s", client = "Client: %s (build %s)", language = "Language: %s", skin = "Skin: %s",
	modules = "Modules: %s", others = "Other auction or mail addons: %s", none = "none",
	errorsHeader = "Last errors (%d):", noErrors = "No errors recorded", errorLine = "%d. %s · %s",
	hidden = "<hidden>", path = "<path>",
}

-- Hostile sample data: the player's own names, a BattleTag, an e-mail address, a Windows path, item links and a money icon.
local SECRETS = { "Thrallo", "Ragnaros", "RagnarosEU", "Los Ases de Oro" }
local LONG = string.rep("x", 600)
local function HostileFacts()
	return {
		agioVersion = "0.18.0", clientToc = "16001", clientBuild = "60000", language = "es", skin = "sobria",
		modules = { "Agio_AH", "Agio_Mail" }, others = { "Auctionator" }, secrets = SECRETS,
		errors = {
			{ time = "24/12 10:00:00",
				message = "E:\\Juegos\\World of Warcraft\\_retail_\\Interface\\AddOns\\Agio_AH\\Core\\Sell.lua:12: "
					.. "attempt to index nil (Thrallo of Los Ases de Oro, player@example.com, Player#1234) |cffa335ee|Hitem:19019:0:0|h[Thunderfury]|h|r "
					.. "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
				stack = "\tInterface\\AddOns\\Agio_AH\\Core\\Sell.lua:44: in function 'Foo'\n"
					.. "\tD:\\Carpeta de Juan\\scratch\\x.lua:7: in main chunk\n\tSTACK-LINE-3-MARKER" },
			{ time = "24/12 10:00:05", message = LONG, stack = "\tInterface/AddOns/Agio_Mail/UI/Mail.lua:9: in function <x>" },
			{ time = "24/12 10:00:09", message = "third error", stack = nil },
			{ time = "24/12 10:00:12", message = "FOURTH-ERROR-MARKER", stack = "\tFOURTH-STACK-MARKER" },
		},
	}
end

local function NoLeak(text, what)
	for _, bad in ipairs({ "Juan", "Perez", "Thrallo", "Ragnaros", "Los Ases", "player@", "Player#", "C:\\", "D:\\", "E:\\", "Users", "Carpeta",
		"|H", "|T", "|c", "Pepe", "scratch" }) do
		AssertTrue(not text:find(bad, 1, true), what .. " shows '" .. bad .. "'")
	end
end

Test("ErrorReport: the sanitized report keeps the Agio part of a path and hides every private value", function()
	local text = R.Build(HostileFacts(), LABELS)
	NoLeak(text, "the report")
	AssertTrue(text:find("Interface\\AddOns\\Agio_AH\\Core\\Sell.lua:12", 1, true), "the cut path lost its Agio part")
	AssertTrue(text:find("Interface\\AddOns\\Agio_AH\\Core\\Sell.lua:44", 1, true), "a stack line lost its Agio part")
	AssertTrue(text:find("<path>", 1, true), "a path outside AddOns is not marked")
	AssertTrue(text:find("<hidden>", 1, true), "the private names are not marked")
	AssertTrue(text:find("[Thunderfury]", 1, true), "an item link lost its visible name")
	AssertTrue(text:find("Interface/AddOns/Agio_Mail/UI/Mail.lua:9", 1, true), "a slash path lost its Agio part")
end)

Test("ErrorReport: the report lists Agio's last three errors with two stack lines each, and the header counts them", function()
	local text = R.Build(HostileFacts(), LABELS)
	AssertTrue(text:find("Last errors (3):", 1, true), "the count of the errors is not 3")
	AssertTrue(text:find("1. 24/12 10:00:00 ·", 1, true), "the first error has no time")
	AssertTrue(text:find("3. 24/12 10:00:09 · third error", 1, true), "the third error is missing")
	AssertTrue(not text:find("FOURTH-ERROR-MARKER", 1, true), "a fourth error is listed")
	AssertTrue(not text:find("FOURTH-STACK-MARKER", 1, true), "a fourth error's stack is listed")
	AssertTrue(not text:find("STACK-LINE-3-MARKER", 1, true), "a third stack line is listed")
	AssertTrue(text:find("Agio 0.18.0", 1, true) and text:find("Client: 16001 (build 60000)", 1, true), "the versions are missing")
	AssertTrue(text:find("Modules: Agio_AH, Agio_Mail", 1, true), "the modules are missing")
	AssertTrue(text:find("Other auction or mail addons: Auctionator", 1, true), "the other addons are missing")
end)

Test("ErrorReport: a long message is cut, the report stays under its letter limit, and no error gives the empty line", function()
	local text = R.Build(HostileFacts(), LABELS)
	AssertTrue(#text <= R.MAX_LETTERS, "the report is longer than the text area allows")
	AssertTrue(text:find("...", 1, true), "a long message is not cut")
	local none = R.Build({ agioVersion = "0.18.0", errors = {} }, LABELS)
	AssertTrue(none:find("No errors recorded", 1, true), "an empty error list shows no label")
	AssertEq(R.Build(nil, nil) ~= nil, true, "Build without facts or labels returns a text")
end)

Test("ErrorReport: Sanitize keeps the visible name of an item link, drops colour codes and textures, and hides BattleTags and e-mails", function()
	AssertEq(R.Sanitize("|cffa335ee|Hitem:19019:0:0|h[Thunderfury]|h|r", {}, LABELS), "[Thunderfury]", "an item link")
	AssertEq(R.Sanitize("a |TInterface\\MoneyFrame\\UI-GoldIcon:0|t b", {}, LABELS), "a  b", "a money texture")
	AssertEq(R.Sanitize("Player#1234 y a@example.com", {}, { hidden = "*" }), "* y *", "a BattleTag and an e-mail")
	AssertEq(R.Sanitize("Thrallo se queja", { "Thrallo", "ab" }, { hidden = "*" }), "* se queja", "a name of the player, and a name too short to hide")
	AssertEq(R.Sanitize("D:\\x\\y.lua:3", {}, { path = "<p>" }), "<p>", "a drive path")
end)

Test("ErrorReport: Collect reads Agio's own last errors only, never the other levels", function()
	Agio.Log("info", "test", "report.info", "an info line for the report")
	Agio.Log("error", "test", "report.error", "boom for the report")
	local facts = R.Collect()
	AssertTrue(type(facts.errors) == "table", "the errors are not a list")
	local last = facts.errors[#facts.errors]
	AssertEq(last and last.message, "boom for the report", "the last error of Agio is not the last error of the report")
	for _, e in ipairs(facts.errors) do
		AssertTrue(e.message ~= "an info line for the report", "an info line is listed as an error")
		AssertTrue(e.time == nil or type(e.time) == "string", "the time is not a text")
	end
	AssertTrue(#facts.errors <= R.ERROR_COUNT, "more errors than the report keeps")
	AssertTrue(type(facts.modules) == "table" and type(facts.others) == "table", "the module lists are missing")
end)

Test("ErrorReport: the buttons that take from the mailbox and craft are built with the guard off", function()
	local line = MAIL_READER_SRC:match("N%.takeAllBtn = Theme%.Button%.Create%([^\n]*")
	AssertTrue(line and line:find("guard = false", 1, true), "the take-all button is guarded")
	AssertTrue(QUEUE_TAB_SRC:find("end, false) -- guard = false: CraftNext", 1, true), "the craft button is guarded")
	AssertTrue(QUEUE_TAB_SRC:find("onClick = onClick, guard = guard })", 1, true), "the queue button helper does not pass its guard flag")
end)

Test("ErrorReport: the Help rows of the About page are found by the words error, reportar, ayuda, web and bug", function()
	kit.WithClient(function()
		kit.LoadConfigWindow()
		local CWin = Agio.UI.ConfigWindow
		local function Entry(key, label, kwKey)
			local entry = Agio.Strings.Entry("cfg", kwKey)
			local kw = (entry.es or "") .. " " .. (entry.en or "")
			return CWin.PrepareSearchEntry({ key = key, label = Agio.Strings.T("cfg", label), pageLabel = "About",
				section = Agio.Strings.T("cfg", "cfg_about_help_sec"), kw = kw })
		end
		local entries = { Entry("report", "cfg_about_report", "cfg_kw_report"), Entry("web", "cfg_about_web", "cfg_kw_web") }
		local lex = CWin.SearchLexicon()
		AssertEq(CWin.MatchQuery(entries, "error", lex)[1].entry.key, "report", "error finds the report row")
		AssertEq(CWin.MatchQuery(entries, "reportar", lex)[1].entry.key, "report", "reportar finds the report row")
		AssertEq(CWin.MatchQuery(entries, "bug", lex)[1].entry.key, "report", "bug finds the report row")
		AssertEq(CWin.MatchQuery(entries, "ayuda", lex)[1].entry.key, "report", "ayuda finds the report row first")
		AssertEq(CWin.MatchQuery(entries, "web", lex)[1].entry.key, "web", "web finds the website row")
	end)
end)
-- A text holds no cut UTF-8 character: every lead byte of a multi-byte character has all its continuation bytes after it.
local function ValidUtf8(text)
	local i = 1
	while i <= #text do
		local b = text:byte(i)
		local need = (b >= 240 and 3) or (b >= 224 and 2) or (b >= 192 and 1) or (b >= 128 and -1) or 0
		if need < 0 then
			return false
		end
		for k = 1, need do
			local c = text:byte(i + k)
			if not c or c < 128 or c >= 192 then
				return false
			end
		end
		i = i + need + 1
	end
	return true
end

Test("ErrorReport: a cut never splits a UTF-8 character", function()
	-- Each prefix length moves the cut to another byte of the 2-byte and 3-byte characters.
	for prefix = 0, 3 do
		local message = string.rep("a", prefix) .. string.rep("ñ", 150) .. string.rep("€", 40)
		local text = R.Build({ agioVersion = "0.18.0", errors = { { time = "t", message = message } } }, LABELS)
		AssertTrue(ValidUtf8(text), "the report has a split character (prefix " .. prefix .. ")")
		AssertTrue(text:find("...", 1, true), "the long message is not cut (prefix " .. prefix .. ")")
	end
	local stack = R.StackLines("\t" .. string.rep("é", 150))
	AssertTrue(ValidUtf8(stack[1]), "a stack line has a split character")
end)

Test("ErrorReport: the other characters of the account are hidden like the player's own", function()
	local store = Agio.Config.Store()
	local saved = store.accountCharacters
	store.accountCharacters = {
		["AltHostil-OtroReino"] = { name = "AltHostil", realm = "Otro Reino", realmKey = "OtroReino" },
	}
	local ok, err = pcall(function()
		local facts = R.Collect(LABELS)
		local found = false
		for _, name in ipairs(facts.secrets) do
			if name == "AltHostil" then found = true end
		end
		AssertTrue(found, "an account character's name is not a secret")
		facts.errors = { { time = "t", message = "fallo de AltHostil en OtroReino" } }
		local text = R.Build(facts, LABELS)
		AssertTrue(not text:find("AltHostil", 1, true), "an account character's name is in the report")
		AssertTrue(not text:find("OtroReino", 1, true), "an account realm is in the report")
	end)
	store.accountCharacters = saved
	if not ok then error(err, 0) end
end)

Test("ErrorReport: the skin line is the shape and the colour by name, and an imported skin has no name", function()
	local facts = R.Collect(LABELS)
	AssertTrue(type(facts.skin) == "string" and facts.skin:find(" · ", 1, true), "the skin line has no shape and colour: " .. tostring(facts.skin))
	AssertTrue(not facts.skin:find("?", 1, true), "the skin line shows an unknown name")
end)

Test("ErrorReport: Agio.Guard returns the results unchanged, and a failure is logged and raised again", function()
	local add = Agio.Guard("guard", "sum", function(a, b, ...) return a + b, select("#", ...) end)
	local sum, extra = add(2, 3, "x", "y")
	AssertEq(sum, 5, "the guarded call returns its value")
	AssertEq(extra, 2, "the guarded call passes the extra arguments")
	AssertEq(Agio.Guard("guard", "none", nil), nil, "a missing handler stays missing")
	local bad = Agio.Guard("guard", "guard.test", function() error("boom-guard") end)
	local ok, err = pcall(bad)
	AssertTrue(not ok, "the failure was swallowed")
	AssertTrue(tostring(err):find("boom-guard", 1, true), "the message was not raised again")
	local logs = Agio.GetLogs()
	local last = logs[#logs]
	AssertEq(last and last.module, "guard", "the failure is not logged with its module")
	AssertEq(last and last.event, "guard.test", "the failure is not logged with its event")
	AssertEq(last and last.level, "error", "the failure is not logged at level error")
end)
end
