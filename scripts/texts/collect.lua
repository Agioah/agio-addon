-- Collects every text the player sees, with its es and en, from the addon modules (Agio_QA excluded).
-- Usage (from addons/): luajit ../scripts/texts/collect.lua <texts.json> <keywords.json>
--
-- Two sources, merged and deduplicated by the pair (en, es):
--   1. The live registry: the modules load in their TOC order under the sandbox (scripts/wow_sandbox.lua), with a stub
--      client API, and every Agio.Strings.Register entry is read back (Strings.Keys / Strings.Entry).
--   2. The source of every module file: each table constructor with a literal `es` and a literal `en` field
--      (for example `{ es = "Abrir", en = "Open" }` in Core/Init.lua), because those are read directly and never registered.
-- Excluded: the search keywords (keys cfg_kw_*, written to the second file), the item names of the disenchant
-- materials (the materialNames table) and any entry with only one of the two languages (counted in the report).
--
-- The output is one JSON array of { i, en, es, keys } (i counts from 1; keys say where the text is).

local outPath, keywordsPath = arg[1], arg[2]
if not outPath or not keywordsPath then
	io.stderr:write("usage: luajit ../scripts/texts/collect.lua <texts.json> <keywords.json>\n")
	os.exit(2)
end

local ioOpen, report = io.open, io.stderr
local Sandbox = assert(loadfile("../scripts/wow_sandbox.lua"))()
Sandbox.InstallClock()

local EXCLUDED_MODULES = { Agio_QA = true, Agio_LiveTests = true }
local KEYWORD_PREFIX = "cfg_kw_"

---------------------------------------------------------------------------
-- The TOC files, in client order: the .lua lines of each module (Agio first, as the scan sorts it).
---------------------------------------------------------------------------
local function ReadFile(path)
	local fh = ioOpen(path, "rb")
	if not fh then
		return nil
	end
	local text = fh:read("*a")
	fh:close()
	return text
end

local modules = {}
for _, addon in ipairs(Sandbox.ScanAddons()) do
	if not EXCLUDED_MODULES[addon.name] then
		local toc = ReadFile(addon.name .. "/" .. addon.name .. ".toc") or ""
		local files = {}
		for line in (toc .. "\n"):gmatch("([^\n]*)\n") do
			local entry = line:gsub("\r$", ""):gsub("^%s+", ""):gsub("%s+$", "")
			if entry ~= "" and entry:sub(1, 1) ~= "#" and entry:match("%.lua$") then
				files[#files + 1] = addon.name .. "/" .. (entry:gsub("\\", "/"))
			end
		end
		modules[#modules + 1] = { name = addon.name, files = files }
	end
end

---------------------------------------------------------------------------
-- A permissive client API for loading: unknown globals are stubs, so the top level of each file runs. A file that
-- still fails at load is reported and its registrations so far are kept; the static scan covers the rest.
---------------------------------------------------------------------------
local function Stub()
	local obj = {}
	return setmetatable(obj, {
		__index = function()
			return Stub()
		end,
		__call = function()
			return Stub()
		end,
		__tostring = function()
			return "stub"
		end,
	})
end

setmetatable(_G, {
	__index = function(_, name)
		if type(name) == "string" and name:sub(1, 4) ~= "Agio" then
			return Stub()
		end
		return nil
	end,
})

-- Each addon gets one shared table as its second vararg, as the client gives it.
local loadErrors = {}
local addonTables = {}
local function LoadFile(path)
	local addon = path:match("^([^/]+)")
	addonTables[addon] = addonTables[addon] or {}
	local chunk, err = loadfile(path)
	if not chunk then
		loadErrors[#loadErrors + 1] = { file = path, error = tostring(err) }
		return
	end
	local ok, runErr = pcall(chunk, addon, addonTables[addon])
	if not ok then
		loadErrors[#loadErrors + 1] = { file = path, error = tostring(runErr) }
	end
end

-- The Strings module first (it creates _G.Agio), then a wrapper that records each namespace and the file that registers it.
LoadFile("Agio/Core/Strings.lua")
local Agio = _G.Agio
local Strings = Agio.Strings
local registeredNamespaces = {}
local registrationSource = {}
do
	local realRegister = Strings.Register
	Strings.Register = function(namespace, tbl)
		if type(namespace) == "string" and not registrationSource[namespace] then
			local info = debug.getinfo(2, "S")
			local src = info and info.source or "?"
			registrationSource[namespace] = (src:gsub("^@", ""):gsub("\\", "/"))
			registeredNamespaces[#registeredNamespaces + 1] = namespace
		end
		return realRegister(namespace, tbl)
	end
end

for _, mod in ipairs(modules) do
	for _, file in ipairs(mod.files) do
		if file ~= "Agio/Core/Strings.lua" then
			LoadFile(file)
		end
	end
end

---------------------------------------------------------------------------
-- The Lua lexer and the table scan of the source files (static source).
---------------------------------------------------------------------------
local ESCAPES = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'" }

local function Lex(src)
	local toks = {}
	local i, n, line = 1, #src, 1
	while i <= n do
		local c = src:sub(i, i)
		if c == "\n" then
			line = line + 1
			i = i + 1
		elseif c == " " or c == "\t" or c == "\r" then
			i = i + 1
		elseif src:sub(i, i + 1) == "--" then
			local eq = src:match("^%[(=*)%[", i + 2)
			if eq then
				local _, e = src:find("]" .. eq .. "]", i + 2 + #eq + 2, true)
				local stop = e or n
				for _ in src:sub(i, stop):gmatch("\n") do
					line = line + 1
				end
				i = stop + 1
			else
				i = src:find("\n", i, true) or (n + 1)
			end
		elseif c == '"' or c == "'" then
			local j, buf = i + 1, {}
			while j <= n do
				local ch = src:sub(j, j)
				if ch == c then
					break
				elseif ch == "\\" then
					local nxt = src:sub(j + 1, j + 1)
					if nxt:match("%d") then
						local digits = src:match("^%d%d?%d?", j + 1)
						buf[#buf + 1] = string.char(tonumber(digits))
						j = j + 1 + #digits
					else
						if nxt == "\n" then
							line = line + 1
						end
						buf[#buf + 1] = ESCAPES[nxt] or nxt
						j = j + 2
					end
				else
					if ch == "\n" then
						line = line + 1
					end
					buf[#buf + 1] = ch
					j = j + 1
				end
			end
			toks[#toks + 1] = { t = "str", v = table.concat(buf), line = line }
			i = j + 1
		elseif c == "[" and src:match("^%[=*%[", i) then
			local eq = src:match("^%[(=*)%[", i)
			local bodyStart = i + #eq + 2
			local s, e = src:find("]" .. eq .. "]", bodyStart, true)
			local body = src:sub(bodyStart, (s or n + 1) - 1)
			toks[#toks + 1] = { t = "str", v = body, line = line }
			for _ in src:sub(i, e or n):gmatch("\n") do
				line = line + 1
			end
			i = (e or n) + 1
		elseif c:match("[%a_]") then
			local word = src:match("^[%w_]+", i)
			toks[#toks + 1] = { t = "id", v = word, line = line }
			i = i + #word
		elseif c:match("%d") then
			local num = src:match("^[%w%.]+", i)
			toks[#toks + 1] = { t = "num", v = num, line = line }
			i = i + #num
		elseif src:sub(i, i + 2) == "..." then
			toks[#toks + 1] = { t = "p", v = "...", line = line }
			i = i + 3
		elseif src:sub(i, i + 1) == ".." then
			toks[#toks + 1] = { t = "p", v = "..", line = line }
			i = i + 2
		elseif src:sub(i, i + 1) == "==" or src:sub(i, i + 1) == "~=" or src:sub(i, i + 1) == "<=" or src:sub(i, i + 1) == ">=" then
			toks[#toks + 1] = { t = "p", v = src:sub(i, i + 1), line = line }
			i = i + 2
		else
			toks[#toks + 1] = { t = "p", v = c, line = line }
			i = i + 1
		end
	end
	return toks
end

-- The literal value of the string at toks[k] joined with the strings that follow it by "..", or nil when the value is not
-- a plain literal (a variable, a call, a number). Returns the value and the index after it.
local function LiteralAt(toks, k)
	local tok = toks[k]
	if not tok or tok.t ~= "str" then
		return nil, k
	end
	local parts, j = { tok.v }, k + 1
	while toks[j] and toks[j].t == "p" and toks[j].v == ".." and toks[j + 1] and toks[j + 1].t == "str" do
		parts[#parts + 1] = toks[j + 1].v
		j = j + 2
	end
	return table.concat(parts), j
end

-- The table constructors of one file that carry a literal es and a literal en field at their top level. Returns a list of
-- { en, es, line }. A table inside the materialNames table (the disenchant material names) is skipped.
local function ScanTables(src)
	local toks = Lex(src)
	local match, skipped, stack = {}, {}, {}
	for p, tok in ipairs(toks) do
		if tok.t == "p" and tok.v == "{" then
			local named = toks[p - 2] and toks[p - 2].t == "id" and toks[p - 2].v == "materialNames" and toks[p - 1].v == "="
			local top = stack[#stack]
			skipped[p] = named or (top and skipped[top]) or false
			stack[#stack + 1] = p
		elseif tok.t == "p" and tok.v == "}" then
			local open = table.remove(stack)
			if open then
				match[open] = p
			end
		end
	end
	local found = {}
	for p, tok in ipairs(toks) do
		if tok.t == "p" and tok.v == "{" and match[p] and not skipped[p] then
			-- The key the table is stored under (name = { ... } or ["name"] = { ... }), when there is one.
			local keyTok = toks[p - 2]
			local name = nil
			if toks[p - 1] and toks[p - 1].t == "p" and toks[p - 1].v == "=" and keyTok then
				if keyTok.t == "id" then
					name = keyTok.v
				elseif keyTok.t == "str" then
					name = keyTok.v
				end
			end
			local q = match[p]
			local fields, depth, k = {}, 0, p + 1
			while k < q do
				local t = toks[k]
				if t.t == "p" and (t.v == "{" or t.v == "(" or t.v == "[") then
					depth = depth + 1
					k = k + 1
				elseif t.t == "p" and (t.v == "}" or t.v == ")" or t.v == "]") then
					depth = depth - 1
					k = k + 1
				elseif depth == 0 and t.t == "id" and toks[k + 1] and toks[k + 1].t == "p" and toks[k + 1].v == "=" then
					local value, nextK = LiteralAt(toks, k + 2)
					fields[t.v] = value or false
					k = nextK
				else
					k = k + 1
				end
			end
			if type(fields.es) == "string" and type(fields.en) == "string" then
				found[#found + 1] = { en = fields.en, es = fields.es, line = tok.line, name = name }
			end
		end
	end
	return found
end

---------------------------------------------------------------------------
-- Merge: one entry per (en, es) pair, with the keys where it appears.
---------------------------------------------------------------------------
local pairsByKey = {}
local order = {}
local keywordsByKey = {}
local keywordOrder = {}
local counts = { registry = 0, inline = 0, partialSingle = 0, keywords = 0, materialSkipped = 0 }

local function AddPair(bucket, bucketOrder, en, es, key)
	local pairKey = en .. "\0" .. es
	local item = bucket[pairKey]
	if not item then
		item = { en = en, es = es, keys = {} }
		bucket[pairKey] = item
		bucketOrder[#bucketOrder + 1] = pairKey
	end
	local seen = false
	for _, existing in ipairs(item.keys) do
		if existing == key then
			seen = true
			break
		end
	end
	if not seen then
		item.keys[#item.keys + 1] = key
	end
end

-- 1. The live registry.
local namespaceNames = registeredNamespaces
table.sort(namespaceNames)
for _, namespace in ipairs(namespaceNames) do
	local module = (registrationSource[namespace] or "?"):match("^([^/]+)") or "?"
	for _, key in ipairs(Strings.Keys(namespace)) do
		local entry = Strings.Entry(namespace, key)
		local where = module .. "/" .. namespace .. "." .. key
		if entry and type(entry.es) == "string" and type(entry.en) == "string" then
			if key:sub(1, #KEYWORD_PREFIX) == KEYWORD_PREFIX then
				counts.keywords = counts.keywords + 1
				AddPair(keywordsByKey, keywordOrder, entry.en, entry.es, where)
			else
				counts.registry = counts.registry + 1
				AddPair(pairsByKey, order, entry.en, entry.es, where)
			end
		elseif entry and (entry.es or entry.en) then
			counts.partialSingle = counts.partialSingle + 1
		end
	end
end

-- 2. The source of every module file.
for _, mod in ipairs(modules) do
	for _, file in ipairs(mod.files) do
		local src = ReadFile(file)
		if src then
			for _, found in ipairs(ScanTables(src)) do
				local where = file .. ":" .. found.line
				if found.name and found.name:sub(1, #KEYWORD_PREFIX) == KEYWORD_PREFIX then
					counts.keywords = counts.keywords + 1
					AddPair(keywordsByKey, keywordOrder, found.en, found.es, where)
				else
					counts.inline = counts.inline + 1
					AddPair(pairsByKey, order, found.en, found.es, where)
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- Output.
---------------------------------------------------------------------------
local JSON_ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function JsonString(s)
	return '"' .. (s:gsub('[%c"\\]', function(ch)
		return JSON_ESCAPES[ch] or string.format("\\u%04x", ch:byte())
	end)) .. '"'
end

local function WriteList(path, bucket, bucketOrder)
	local items = {}
	for _, pairKey in ipairs(bucketOrder) do
		items[#items + 1] = bucket[pairKey]
	end
	table.sort(items, function(a, b)
		if a.keys[1] ~= b.keys[1] then
			return a.keys[1] < b.keys[1]
		end
		return a.en < b.en
	end)
	local lines = { "[" }
	for i, item in ipairs(items) do
		local keys = {}
		for _, k in ipairs(item.keys) do
			keys[#keys + 1] = JsonString(k)
		end
		lines[#lines + 1] = string.format(
			'  { "i": %d, "en": %s, "es": %s, "keys": [%s] }%s',
			i, JsonString(item.en), JsonString(item.es), table.concat(keys, ", "), i < #items and "," or ""
		)
	end
	lines[#lines + 1] = "]"
	local fh = assert(ioOpen(path, "wb"))
	fh:write(table.concat(lines, "\n"), "\n")
	fh:close()
	return #items
end

local textCount = WriteList(outPath, pairsByKey, order)
local keywordCount = WriteList(keywordsPath, keywordsByKey, keywordOrder)

report:write(string.format(
	"modules: %d, namespaces: %d, registry entries: %d, inline tables: %d, keywords: %d, single-language entries: %d\n",
	#modules, #namespaceNames, counts.registry, counts.inline, counts.keywords, counts.partialSingle
))
report:write(string.format("texts (en, es) unique: %d, keywords unique: %d\n", textCount, keywordCount))
report:write(string.format("files that failed to load (their static scan still counts): %d\n", #loadErrors))
for _, e in ipairs(loadErrors) do
	report:write("  " .. e.file .. ": " .. e.error:sub(1, 200) .. "\n")
end
