-- Source guard for the user feedback channel: the addon tells the player things with a toast (Agio.Kit.Notify), never with
-- a chat line. The only chat output is the slash command output of Agio/Core/Init.lua (HandleSlash). This guard reads
-- every Lua file of the addon and fails on a Agio.Print, a DEFAULT_CHAT_FRAME or a print( call anywhere else, and on a chat
-- call in Init.lua that sits before the slash handler. Debug-only prints would be listed here too; there are none.
return function(Test, AssertEq, AssertTrue)

local INIT = "Agio/Core/Init.lua"

local function ListFiles(pathspec)
	local pipe = io.popen("git ls-files --cached --others --exclude-standard -- " .. pathspec .. " 2>&1")
	assert(pipe, "the chat feedback guard needs git")
	local files = {}
	for line in pipe:lines() do
		local path = line:gsub("\r$", "")
		-- A file the index still lists but the working copy no longer has (moved or deleted) is not part of the addon.
		local probe = path:match("%.lua$") and io.open(path, "rb") or nil
		if probe then
			probe:close()
			files[#files + 1] = path
		end
	end
	pipe:close()
	table.sort(files)
	return files
end

local function ReadText(path)
	local f = assert(io.open(path, "rb"), "cannot open " .. path)
	local text = f:read("*a")
	f:close()
	return (text:gsub("\r\n", "\n"))
end

-- Line numbers of the lines that match the Lua pattern.
local function LinesMatching(text, pattern)
	local out = {}
	local n = 0
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		n = n + 1
		if line:find(pattern) then
			out[#out + 1] = n
		end
	end
	return out
end

Test("Chat feedback guard: no file of the addon calls Agio.Print, DEFAULT_CHAT_FRAME or print() except the slash output", function()
	local files = ListFiles('"Agio*"')
	AssertTrue(#files > 50, "the guard reads the whole addon tree (" .. #files .. " files)")
	local offenders = {}
	for _, path in ipairs(files) do
		if path ~= INIT then
			local text = ReadText(path)
			for _, pattern in ipairs({ "Agio%.Print", "DEFAULT_CHAT_FRAME", "%f[%w_]print%(" }) do
				for _, n in ipairs(LinesMatching(text, pattern)) do
					offenders[#offenders + 1] = path .. ":" .. n .. " (" .. pattern .. ")"
				end
			end
		end
	end
	AssertEq(#offenders, 0, "chat output outside the slash handler: " .. table.concat(offenders, ", "))
end)

Test("Chat feedback guard: Init.lua prints only from the slash handler (HandleSlash), and only through its local PrintChat", function()
	local text = ReadText(INIT)
	local handler = text:find("local function HandleSlash", 1, true)
	AssertTrue(handler ~= nil, "Init.lua defines the slash handler HandleSlash")
	AssertEq(#LinesMatching(text, "Agio%.Print%("), 0, "Init.lua never calls Agio.Print")
	-- The one global print() is the fallback inside PrintChat (no chat frame yet): it is slash output too.
	local printAt = text:find("%f[%w_]print%(")
	local chatDef = text:find("local function PrintChat", 1, true)
	local chatEnd = text:find("Agio.Print = PrintChat", 1, true)
	AssertTrue(printAt ~= nil and chatDef ~= nil and chatEnd ~= nil and printAt > chatDef and printAt < chatEnd,
		"the global print() sits only inside PrintChat")
	AssertEq(#LinesMatching(text, "%f[%w_]print%("), 1, "Init.lua has one global print(), the PrintChat fallback")
	local calls = {}
	local startAt = 1
	while true do
		local s = text:find("PrintChat(", startAt, true)
		if not s then
			break
		end
		-- The definition is "local function PrintChat(msg)": not a call.
		local isDefinition = text:sub(math.max(1, s - 15), s - 1):find("function $") ~= nil
		if not isDefinition then
			calls[#calls + 1] = s
		end
		startAt = s + 1
	end
	AssertTrue(#calls > 0, "the slash handler prints its output")
	for _, pos in ipairs(calls) do
		AssertTrue(pos > handler, "PrintChat is called only after the slash handler starts (offset " .. pos .. ")")
	end
end)


Test("Toast logs: Kit.Notify logs the kind of the toast, never its text", function()
	local realLog, realCreate = Agio.Log, _G.CreateFrame
	local records = {}
	Agio.Log = function(level, mod, evt, msg, data, duration)
		records[#records + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data }
		return realLog(level, mod, evt, msg, data, duration)
	end
	-- Without a frame API the toast is logged and not drawn: the log is what this checks.
	_G.CreateFrame = nil
	local text = "Texto de prueba para el registro"
	local ok, err = pcall(function()
		Agio.Kit.Notify(text, "warn")
	end)
	Agio.Log, _G.CreateFrame = realLog, realCreate
	if not ok then
		error(err, 0)
	end
	local found = nil
	for i = 1, #records do
		if records[i].mod == "kit" then
			found = records[i]
		end
	end
	AssertTrue(found ~= nil, "the toast is logged")
	AssertEq(found.data.kind, "warn", "with its kind")
	for i = 1, #records do
		AssertTrue(records[i].msg ~= text and not tostring(records[i].msg):find(text, 1, true), "no record carries the text")
	end
end)
end
