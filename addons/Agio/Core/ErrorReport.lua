-- Error report (#262): the text the player copies into a bug report from Configuration > About > Help. Pure: Build and
-- Sanitize touch no frame and read no client global, so the tests feed them hostile sample facts. Collect reads the
-- client (version, language, skin, modules, Agio's own errors) and is the only function that does.
-- The report never carries a saved value: no character, realm, guild, account, gold or item owner. Error messages and
-- stack lines pass through Sanitize, which removes the player's own names, BattleTags, item links, money icons and every
-- path before "Interface\AddOns".
local Agio = _G.Agio or {}
_G.Agio = Agio

local Report = {}
Agio.ErrorReport = Report

--- The site the report is sent to, and the address the Web row copies.
Report.WEBSITE = "agioah.com"
--- The room of the report's text area (the dialog's maxLetters): the bounds below keep the report under it.
Report.MAX_LETTERS = 4000
--- How many of Agio's own last errors the report lists, and the stack lines kept per error.
Report.ERROR_COUNT = 3
Report.STACK_LINES = 2
--- The longest message and stack line the report keeps (a longer one is cut, with its end marked by "...").
Report.LINE_MAX = 200
--- The other auction and mail addons the report names when they are installed and enabled.
Report.OTHER_ADDONS = { "Auctionator", "Auctioneer", "TradeSkillMaster", "Postal" }

-- A names list keeps only the values long enough to be a name (shorter ones would hide ordinary words).
local MIN_SECRET = 3

-- Replaces every plain occurrence of `needle` in `text` (no Lua pattern: names may hold magic characters).
local function ReplacePlain(text, needle, with)
	local out, from = {}, 1
	while true do
		local s, e = text:find(needle, from, true)
		if not s then
			break
		end
		out[#out + 1] = text:sub(from, s - 1)
		out[#out + 1] = with
		from = e + 1
	end
	out[#out + 1] = text:sub(from)
	return table.concat(out)
end

-- Cuts a text to `max` bytes; a cut text ends with "...". The cut never splits a UTF-8 character: a continuation byte
-- (10xxxxxx) right after the cut means the character started before it, so the cut moves back to where it starts.
local function Cut(text, max)
	if #text <= max then
		return text
	end
	local keep = max - 3
	while keep > 0 do
		local nextByte = text:byte(keep + 1)
		if not nextByte or nextByte < 128 or nextByte >= 192 then
			break
		end
		keep = keep - 1
	end
	return text:sub(1, keep) .. "..."
end

--- Removes what identifies the player from a text, line by line: item links keep their visible name, the client's
--- colour codes and textures go, everything before "Interface\AddOns" goes (a path of the player's machine), any other
--- drive path becomes `marks.path`, the names in `secrets`, BattleTags (Name#1234) and e-mail addresses become `marks.hidden`.
---@param text string
---@param secrets string[]|nil the player's own names (character, realm, guild)
---@param marks { hidden: string, path: string }|nil the words that replace what is removed
---@return string
function Report.Sanitize(text, secrets, marks)
	marks = marks or {}
	local hidden = marks.hidden or "<hidden>"
	local path = marks.path or "<path>"
	local lines = {}
	for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
		line = (line:gsub("|H.-|h(.-)|h", "%1"))
		line = (line:gsub("|T.-|t", ""))
		line = (line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
		local cut = line:lower():find("interface[\\/]addons[\\/]")
		if cut then
			line = line:sub(cut)
		else
			line = (line:gsub("%a:[\\/][^\r]*", path))
		end
		line = (line:gsub("%S+#%d+", hidden))
		line = (line:gsub("[%w%._%-]+@[%w%.%-]+", hidden))
		for _, name in ipairs(secrets or {}) do
			if type(name) == "string" and #name >= MIN_SECRET then
				line = ReplacePlain(line, name, hidden)
			end
		end
		lines[#lines + 1] = line
	end
	return table.concat(lines, "\n")
end

--- The stack lines of a stack text: the first `Report.STACK_LINES` non-empty ones, trimmed and cut.
---@param stack string|nil
---@return string[]
function Report.StackLines(stack)
	local out = {}
	if type(stack) ~= "string" then
		return out
	end
	for line in stack:gmatch("[^\r\n]+") do
		local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
		if trimmed ~= "" then
			out[#out + 1] = Cut(trimmed, Report.LINE_MAX)
			if #out >= Report.STACK_LINES then
				break
			end
		end
	end
	return out
end

--- Builds the report text from facts (no client call). `facts` (every field optional):
---   agioVersion, clientToc, clientBuild, language, skin: strings
---   modules, others: lists of addon folder names
---   errors: { { time = text, message = text, stack = text }, ... } (oldest first, at most ERROR_COUNT)
---   secrets: the player's own names
---   opening: { total, steps = text, slowestMs, slowestAtSec }, the last opening of the Auction House (OpenTiming)
---   selection: { ms, clickMs, answerMs, frameMs, frameAtSec, route, steps = text, dropKB }, the slowest item selection of the
---     session (OpenTiming.Slowest): ms is the worst of the click, the answer and the slowest frame
--- `labels` holds the texts (already in the player's language): version, client, language, skin, modules, others,
--- none, errorsHeader (one %d), noErrors, errorLine (%d, time, message), hidden, path, opening, selection, routes (buy, browse, lists).
---@param facts table
---@param labels table
---@return string
function Report.Build(facts, labels)
	facts = facts or {}
	labels = labels or {}
	local lines = {}
	local function add(text)
		lines[#lines + 1] = text
	end
	-- Every piece that comes from an error (a message, a stack line) is sanitized on its own: a path cut must not reach the
	-- report's own labels and the time that come before it on the same line.
	local marks = { hidden = labels.hidden, path = labels.path }
	local function Clean(piece)
		return Report.Sanitize(piece, facts.secrets, marks)
	end
	local function list(items)
		if type(items) ~= "table" or #items == 0 then
			return labels.none or "-"
		end
		return table.concat(items, ", ")
	end
	add(string.format(labels.version or "Agio %s", tostring(facts.agioVersion or "?")))
	add(string.format(labels.client or "Client: %s (build %s)", tostring(facts.clientToc or "?"), tostring(facts.clientBuild or "?")))
	add(string.format(labels.language or "Language: %s", tostring(facts.language or "?")))
	add(string.format(labels.skin or "Skin: %s", tostring(facts.skin or "?")))
	add(string.format(labels.modules or "Modules: %s", list(facts.modules)))
	add(string.format(labels.others or "Other auction or mail addons: %s", list(facts.others)))
	local opening = facts.opening
	if type(opening) == "table" then
		add(string.format(labels.opening or "Auction House opening: %d ms (%s); slowest frame %d ms at %.1f s", opening.total,
			opening.steps, opening.slowestMs, opening.slowestAtSec))
	end
	local selection = facts.selection
	if type(selection) == "table" then
		local routes = labels.routes or {}
		add(string.format(labels.selection or "Slowest selection of the session: %d ms (click %d ms, answer %d ms, slowest frame %d ms at %.1f s). Route: %s. Steps: %s. Memory freed in the worst step: %d KB",
			selection.ms, selection.clickMs, selection.answerMs, selection.frameMs, selection.frameAtSec,
			routes[selection.route] or "?", selection.steps, selection.dropKB))
	end
	add("")
	local errors = type(facts.errors) == "table" and facts.errors or {}
	if #errors == 0 then
		add(labels.noErrors or "No errors recorded")
	else
		add(string.format(labels.errorsHeader or "Last errors (%d):", math.min(#errors, Report.ERROR_COUNT)))
		for i = 1, math.min(#errors, Report.ERROR_COUNT) do
			local e = errors[i]
			-- Sanitized before the cut: a cut through an item link would leave a broken link code behind.
			local message = Cut(Clean(tostring(e.message or "")), Report.LINE_MAX)
			add(string.format(labels.errorLine or "%d. %s · %s", i, tostring(e.time or "?"), message))
			for _, stackLine in ipairs(Report.StackLines(e.stack)) do
				add("   " .. Clean(stackLine))
			end
		end
	end
	return Cut(table.concat(lines, "\n"), Report.MAX_LETTERS)
end

-- The names the report hides: the player's own character, realm and guild, and the other characters of the account (the
-- records Agio keeps in accountCharacters: their names, realms and the keys of those records).
local function SecretNames()
	local names = {}
	local function addName(value)
		if type(value) == "string" and value ~= "" then
			names[#names + 1] = value
			local compact = value:gsub("%s", "")
			if compact ~= value then
				names[#names + 1] = compact
			end
		end
	end
	if type(_G.UnitName) == "function" then
		addName((_G.UnitName("player")))
	end
	if type(_G.GetRealmName) == "function" then
		addName(_G.GetRealmName())
	end
	if type(_G.GetGuildInfo) == "function" then
		addName((_G.GetGuildInfo("player")))
	end
	local store = Agio.Config and Agio.Config.Store and Agio.Config.Store() or nil
	local accounts = type(store) == "table" and store.accountCharacters or nil
	if type(accounts) == "table" then
		for key, rec in pairs(accounts) do
			addName(key)
			if type(rec) == "table" then
				addName(rec.name)
				addName(rec.realm)
				addName(rec.realmKey)
			end
		end
	end
	return names
end

-- The skin line of the report (the look of the approved prototype): the shape by its name and the colour by its name
-- ("Sobria · Noche cobre"). An imported skin's colour is "importada" (labels.imported): the name the player wrote is never shown.
local SHAPES = { "sobria", "recta", "redondeada" }
local function SkinText(labels)
	local theme = Agio.Theme
	if not (theme and type(theme.Variation) == "function") then
		return nil
	end
	local id = theme.Variation()
	local skins = theme.Skins
	local picker = theme.LookPicker
	local shape = nil
	local imported = false
	local record = skins and skins.Record and skins.Record(id) or nil
	if record then
		shape = record.shape
		imported = true
	elseif skins and skins.Installed then
		for _, s in ipairs(SHAPES) do
			for _, installed in ipairs(skins.Installed(s)) do
				if installed == id and not shape then
					shape = s
				end
			end
		end
	end
	local shapeText = tostring(shape or "?")
	local colourText = tostring(id)
	if picker and shape then
		shapeText = picker.SkinLabel(shape)
	end
	if imported then
		colourText = labels.imported or "imported"
	elseif picker and picker.VariationLabel then
		colourText = picker.VariationLabel(id)
	end
	return shapeText .. " · " .. colourText
end

-- The time of an error entry, as the player reads it (the client's date when there is one, else the raw stamp).
local function StampText(stamp)
	local t = tonumber(stamp) or 0
	if type(_G.date) == "function" and t > 0 then
		return _G.date("%d/%m %H:%M:%S", t)
	end
	return tostring(stamp or "?")
end

-- Agio's own last errors, oldest first: the session log holds Agio's entries only, never another addon's.
local function LastErrors()
	local logs = Agio.GetLogs and Agio.GetLogs() or {}
	local found = {}
	for i = #logs, 1, -1 do
		local e = logs[i]
		if type(e) == "table" and e.level == "error" then
			local stack = type(e.data) == "table" and e.data.stack or nil
			table.insert(found, 1, { time = StampText(e.time), message = e.message, stack = stack })
			if #found >= Report.ERROR_COUNT then
				break
			end
		end
	end
	return found
end

--- Reads the facts of this client: the versions, the language, the skin, the registered modules, the other auction and
--- mail addons that are enabled, Agio's own last errors and the names to hide (the player's, and the account's other characters).
---@param labels table|nil the texts of the report (imported: the word for an imported skin's colour)
---@return table facts for Build
function Report.Collect(labels)
	local facts = { agioVersion = Agio.VERSION, errors = LastErrors(), secrets = SecretNames() }
	if type(_G.GetBuildInfo) == "function" then
		local _, build, _, toc = _G.GetBuildInfo()
		facts.clientToc = toc
		facts.clientBuild = build
	end
	if Agio.Strings and Agio.Strings.Lang then
		facts.language = Agio.Strings.Lang()
	end
	facts.skin = SkinText(labels or {})
	local slow = Agio.OpenTiming and Agio.OpenTiming.Slowest and Agio.OpenTiming.Slowest() or nil
	if slow then
		facts.selection = slow
	end
	local measure = Agio.OpenTiming and Agio.OpenTiming.Last() or nil
	if measure then
		facts.opening = {
			total = math.floor(measure.total + 0.5),
			steps = Agio.OpenTiming.StepsText(measure),
			slowestMs = math.floor(measure.slowestMs + 0.5),
			slowestAtSec = measure.slowestAtSec,
		}
	end
	facts.modules = {}
	if Agio.Modules and Agio.Modules.Each then
		for _, spec in Agio.Modules.Each() do
			if type(spec) == "table" and type(spec.addon) == "string" then
				facts.modules[#facts.modules + 1] = spec.addon
			end
		end
	end
	facts.others = {}
	if Agio.Modules and Agio.Modules.Installed then
		for _, addon in ipairs(Report.OTHER_ADDONS) do
			if Agio.Modules.Installed(addon) and Agio.Modules.Enabled(addon) then
				facts.others[#facts.others + 1] = addon
			end
		end
	end
	return facts
end

return Report
