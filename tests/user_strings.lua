-- Source guard for the visible texts of the files moved to Agio.Strings (es and en). A user-visible literal must not come
-- back in them. A string literal is checked when its line puts text on screen or in a toast: SetText, SetFormattedText,
-- SetLabel, SetTitle, CreateButton, CreateText, AddLine, Notify, or a label/title/text field. Not checked, because they are
-- not text: the es and en entries of a string table, text keys and role names (lowercase snake case such as
-- "dash_inv_title" or "dim"), colour codes, tokens without three letters ("R", "7D", "—", "x"), and anything after a
-- comment. A call whose text spans two lines is not covered: its sink must be on the line of the literal.
return function(Test, AssertEq, AssertTrue)

local FILES = {
	"Agio/Core/Init.lua",
	"Agio/UI/Theme/LookPicker.lua",
	"Agio/UI/ItemFinder.lua",
	"Agio/UI/Welcome.lua",
	"Agio_AH/UI/AHFrame.lua",
	"Agio_AH/UI/AuctionsView.lua",
	"Agio_AH/UI/QuickBuyList.lua",
	"Agio/UI/DashboardFrame.lua",
	"Agio_Accounting/UI/ItemsTab.lua",
	"Agio_Deals/UI/DealsWindow.lua",
	"Agio_Farm/UI/FarmWidget.lua",
	"Agio_Mail/UI/MailPanel.lua",
	"Agio_Accounting/UI/MovesTab.lua",
	"Agio_Accounting/UI/ItemDetail.lua",
	"Agio_Accounting/UI/AccountingTable.lua",
	"Agio_Accounting/UI/SummaryTab.lua",
	"Agio_Professions/UI/ProfessionsOverlay.lua",
}

-- "path|literal" pairs that stay on purpose. Empty: every visible text of these files is a Agio.Strings key.
local ALLOWED = {}

local SINKS = {
	"SetText%s*%(", "SetFormattedText%s*%(", "SetLabel%s*%(", "SetTitle%s*%(", "CreateButton%s*%(",
	"CreateText%s*%(", "AddLine%s*%(", "Notify%s*%(", "%f[%w_]label%s*=", "%f[%w_]title%s*=", "%f[%w_]text%s*=",
}

local function ReadLines(path)
	local f = assert(io.open(path, "rb"), "cannot open " .. path)
	local text = f:read("*a")
	f:close()
	text = text:gsub("\r\n", "\n")
	local lines = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = line
	end
	return lines
end

-- The code of a line: everything before a comment that is not inside a string.
local function CodePart(line)
	local quote = nil
	local i, n = 1, #line
	while i <= n do
		local c = line:sub(i, i)
		if quote then
			if c == "\\" then
				i = i + 1
			elseif c == quote then
				quote = nil
			end
		elseif c == '"' or c == "'" then
			quote = c
		elseif c == "-" and line:sub(i + 1, i + 1) == "-" then
			return line:sub(1, i - 1)
		end
		i = i + 1
	end
	return line
end

-- The string literals of a code part, with the text just before each one (to recognise an es or en entry).
local function Literals(code)
	local out = {}
	local i, n = 1, #code
	while i <= n do
		local c = code:sub(i, i)
		if c == '"' or c == "'" then
			local buf = {}
			local j = i + 1
			while j <= n do
				local d = code:sub(j, j)
				if d == "\\" then
					buf[#buf + 1] = code:sub(j, j + 1)
					j = j + 2
				elseif d == c then
					break
				else
					buf[#buf + 1] = d
					j = j + 1
				end
			end
			out[#out + 1] = { text = table.concat(buf), before = code:sub(math.max(1, i - 8), i - 1) }
			i = j + 1
		else
			i = i + 1
		end
	end
	return out
end

local function IsSink(code)
	for _, pattern in ipairs(SINKS) do
		if code:find(pattern) then
			return true
		end
	end
	return false
end

-- True when a literal reads as text the player sees.
local function IsVisibleText(lit)
	local shown = lit.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	if not shown:find("%a%a%a") then
		return false
	end
	if shown:match("^[a-z][a-z0-9_]*$") then
		return false
	end
	if lit.before:match("es%s*=%s*$") or lit.before:match("en%s*=%s*$") then
		return false
	end
	return true
end

-- The visible literals of one file that sit on a text sink: { line, text }.
local function VisibleOnSinks(lines)
	local found = {}
	for lineNo, line in ipairs(lines) do
		local code = CodePart(line)
		if IsSink(code) then
			for _, lit in ipairs(Literals(code)) do
				if IsVisibleText(lit) then
					found[#found + 1] = { line = lineNo, text = lit.text }
				end
			end
		end
	end
	return found
end

Test("User text guard: the self-check catches a literal on a text sink and ignores keys and es/en entries", function()
	local sample = {
		'label:SetText("Cargando...")',
		'label:SetText(Agio.Strings.T("ah", "ah_loading"))',
		'  ah_loading = { es = "Cargando...", en = "Loading..." },',
		'Theme.Button.Create(top, { text = "R" })',
		'x:SetText(key) -- "Comentario libre"',
	}
	local hits = {}
	for lineNo, line in ipairs(sample) do
		local code = CodePart(line)
		if IsSink(code) then
			for _, lit in ipairs(Literals(code)) do
				if IsVisibleText(lit) then
					hits[#hits + 1] = lineNo .. ":" .. lit.text
				end
			end
		end
	end
	AssertEq(#hits, 1, "only the first sample line is a visible literal on a sink: " .. table.concat(hits, ", "))
	AssertEq(hits[1], "1:Cargando...", "the scanner names the literal")
end)

Test("User text guard: the moved files carry no visible literal outside Agio.Strings", function()
	local offenders = {}
	for _, path in ipairs(FILES) do
		for _, hit in ipairs(VisibleOnSinks(ReadLines(path))) do
			local key = path .. "|" .. hit.text
			if not ALLOWED[key] then
				offenders[#offenders + 1] = path .. ":" .. hit.line .. " \"" .. hit.text .. "\""
			end
		end
	end
	AssertEq(#offenders, 0, "visible literals outside Agio.Strings: " .. table.concat(offenders, "; "))
end)

end
