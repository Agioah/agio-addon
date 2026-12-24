-- Release check: what the player build still carries from the parts it does not ship.
-- Usage (from addons/):  luajit ../scripts/release_check.lua [--strict]
--   Report mode (default): prints the findings and exits 0.
--   --strict: exits 1 when there is any finding.
--   A Lua error while loading or opening a release window is always fatal (exit 1), in both modes.
--
-- Part 1, static: the release modules (scripts/release-modules.txt) read against every other addon folder. A reference in
--   release code to a non-release module (its addon name, its Agio.<Name> namespaces, its SavedVariables) and its name in a
--   release TOC are findings, grouped per module. Comments are ignored.
-- Part 2, runtime with Sync data: only the release TOC files are loaded (in dependency order), the login events are fired,
--   the windows are opened and the help command runs. The Sync data is a synthetic set (tests/fixtures), as the app writes it.
-- Part 3, runtime without Sync data: the same load with the pricebook placeholders of the ZIP. It reports the Sync-gated
--   features that are visible.
-- Parts 2 and 3 each run in their own LuaJIT process (a clean global state): this script runs itself with
--   --runtime=<phase> and reads the RELEASE_CHECK_RESULT line it prints last.
-- The WoW stub is copied from scripts/ui_smoke.lua (that file is a script, not a module, so it cannot be shared).
-- Output is deterministic: the same tree always gives the same output. Lines "not checked: ..." are not findings.

local IS_WINDOWS = package.config:sub(1, 1) == "\\"
local ioOpen, ioPopen, osExit = io.open, io.popen, os.exit
local loadChunk = loadfile
local RELEASE_LIST = "../scripts/release-modules.txt"
local PHASES = {
	{ id = "sync", part = 2, title = "2. Runtime with Sync data: release modules only" },
	{ id = "nosync", part = 3, title = "3. Runtime without Sync data: release modules only" },
}

local strict, phase = false, nil
for _, a in ipairs(arg or {}) do
	if a == "--strict" then
		strict = true
	elseif a:match("^%-%-runtime=") then
		phase = a:match("^%-%-runtime=(.+)$")
	else
		io.stderr:write("unknown argument: " .. tostring(a) .. "\nusage: luajit scripts/release_check.lua [--strict]\n")
		osExit(1)
	end
end

local Noop = function() end

-- ---------------------------------------------------------------------------
-- Text helpers and the comment-aware reader
-- ---------------------------------------------------------------------------
local function Trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Snippet(s)
	s = Trim(s)
	if #s > 90 then
		return s:sub(1, 87) .. "..."
	end
	return s
end

-- The client's colour codes (|cffRRGGBB ... |r) are not part of a text.
local function PlainText(s)
	return (Trim((s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))))
end

local function ReadFile(path)
	local fh = ioOpen(path, "rb")
	if not fh then
		return nil
	end
	local text = fh:read("*a")
	fh:close()
	return text
end

local function SplitLines(text)
	local out = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		out[#out + 1] = (line:gsub("\r$", ""))
	end
	return out
end

-- Blanks the comments of a Lua source (line and long comments), keeping its newlines, so line numbers stay true.
-- String literals are kept: the names the check looks for are often in strings.
local function StripComments(src)
	local out, i, n = {}, 1, #src
	while i <= n do
		local c = src:sub(i, i)
		if src:sub(i, i + 1) == "--" then
			local eq = src:match("^%[(=*)%[", i + 2)
			local last
			if eq then
				local close = "]" .. eq .. "]"
				local e = src:find(close, i + 4 + #eq, true)
				last = e and (e + #close - 1) or n
			else
				last = (src:find("\n", i, true) or (n + 1)) - 1
			end
			out[#out + 1] = (src:sub(i, last):gsub("[^\n]", " "))
			i = last + 1
		elseif c == '"' or c == "'" then
			local j = i + 1
			while j <= n do
				local d = src:sub(j, j)
				if d == "\\" then
					j = j + 2
				elseif d == c or d == "\n" then
					break
				else
					j = j + 1
				end
			end
			out[#out + 1] = src:sub(i, j)
			i = j + 1
		elseif c == "[" and src:match("^%[=*%[", i) then
			local eq = src:match("^%[(=*)%[", i)
			local close = "]" .. eq .. "]"
			local e = src:find(close, i + 2 + #eq, true)
			local last = e and (e + #close - 1) or n
			out[#out + 1] = src:sub(i, last)
			i = last + 1
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return table.concat(out)
end

-- ---------------------------------------------------------------------------
-- Model: the release modules and the other addon folders, from their TOC files
-- ---------------------------------------------------------------------------
local function ParseToc(path)
	local text = ReadFile(path)
	if not text then
		return nil
	end
	local toc = { files = {}, deps = {}, optional = {}, saved = {}, meta = {} }
	for idx, raw in ipairs(SplitLines(text)) do
		local line = Trim(raw)
		local key, value = line:match("^##%s*([%w%-]+)%s*:%s*(.-)%s*$")
		if key then
			-- Every TOC field is kept (Title, X-Agio-Module...), as the client reads it through C_AddOns.GetAddOnMetadata.
			toc.meta[key] = value
			local list = nil
			if key == "Dependencies" or key == "RequiredDeps" then
				list = toc.deps
			elseif key == "OptionalDeps" then
				list = toc.optional
			elseif key == "SavedVariables" then
				list = toc.saved
			end
			if list then
				for item in value:gmatch("[^,]+") do
					local name = Trim(item)
					if name ~= "" then
						list[#list + 1] = { name = name, line = idx }
					end
				end
			end
		elseif line ~= "" and line:sub(1, 1) ~= "#" then
			local file = line:gsub("\\", "/")
			if file:match("%.lua$") then
				toc.files[#toc.files + 1] = file
			end
		end
	end
	return toc
end

local function LoadModule(name)
	local toc = ParseToc(name .. "/" .. name .. ".toc")
	if not toc then
		return nil
	end
	local mod = { name = name, toc = toc, files = {} }
	for _, rel in ipairs(toc.files) do
		local path = name .. "/" .. rel
		local text = ReadFile(path)
		if not text then
			error("the TOC of " .. name .. " lists a file that does not exist: " .. rel, 0)
		end
		mod.files[#mod.files + 1] = { path = path, lines = SplitLines(StripComments(text)) }
	end
	return mod
end

local function ReadReleaseList()
	local text = ReadFile(RELEASE_LIST)
	if not text then
		error("release module list not found: " .. RELEASE_LIST, 0)
	end
	local list = {}
	for _, raw in ipairs(SplitLines(text)) do
		local name = Trim((raw:gsub("#.*$", "")))
		if name ~= "" then
			list[#list + 1] = name
		end
	end
	return list
end

local function ListFolders()
	local names = {}
	local p = ioPopen(IS_WINDOWS and "dir /b" or "ls -1")
	if not p then
		error("could not list the addon folder", 0)
	end
	for line in p:lines() do
		local name = Trim(line)
		if name ~= "" then
			names[#names + 1] = name
		end
	end
	p:close()
	table.sort(names)
	return names
end

-- The namespace a dotted path under Agio belongs to: Agio.Farm.X and Agio.Farm are "Farm"; Agio.UI.X is "UI.X".
local function NamespaceKey(path)
	local a, b = path:match("^(%a+)%.([%a_][%w_]*)")
	if a == "UI" or a == "MODULES" then
		return a .. "." .. b
	end
	return path:match("^[%a_][%w_]*")
end

-- The uppercase form a window shows of a label (Theme.Text.Upper): the accented Spanish letters included.
local UPPER_ACCENTS = { ["á"] = "Á", ["é"] = "É", ["í"] = "Í", ["ó"] = "Ó", ["ú"] = "Ú", ["ñ"] = "Ñ", ["ü"] = "Ü" }
local function UpperLabel(text)
	local out = string.upper(text)
	for lower, upper in pairs(UPPER_ACCENTS) do
		out = out:gsub(lower, upper)
	end
	return out
end

local function BuildModel()
	local release, releaseSet = {}, {}
	for _, name in ipairs(ReadReleaseList()) do
		local mod = LoadModule(name)
		if not mod then
			error("release module " .. name .. " has no TOC", 0)
		end
		release[#release + 1] = mod
		releaseSet[name] = true
	end
	local other = {}
	for _, name in ipairs(ListFolders()) do
		if not releaseSet[name] then
			local mod = LoadModule(name)
			if mod then
				other[#other + 1] = mod
			end
		end
	end

	-- Namespaces and SavedVariables the release code defines or owns (never a trace), and the same for the other modules.
	local releaseNs = {}
	for _, mod in ipairs(release) do
		for _, file in ipairs(mod.files) do
			for _, line in ipairs(file.lines) do
				for path in line:gmatch("%f[%w_]Agio%.([%a_][%w_%.]*)%s*=[^=]") do
					releaseNs[NamespaceKey(path)] = true
				end
				for path in line:gmatch("function%s+Agio%.([%a_][%w_%.]*)") do
					releaseNs[NamespaceKey(path)] = true
				end
			end
		end
	end
	local otherNs, otherSv, slashNames, otherStrings = {}, {}, {}, {}
	local releaseLiterals = {}
	for _, mod in ipairs(release) do
		for _, file in ipairs(mod.files) do
			for _, line in ipairs(file.lines) do
				for s in line:gmatch('"([^"]*)"') do
					releaseLiterals[s] = true
					-- A window may show its own label in uppercase (the prototype's uppercase labels, Theme.Text.Upper):
					-- that form is the release's text too.
					releaseLiterals[UpperLabel(s)] = true
				end
			end
		end
	end
	for _, mod in ipairs(other) do
		otherSv[mod.name] = {}
		slashNames[mod.name] = {}
		for _, sv in ipairs(mod.toc.saved) do
			otherSv[mod.name][#otherSv[mod.name] + 1] = sv.name
		end
		for _, file in ipairs(mod.files) do
			for lineNo, line in ipairs(file.lines) do
				for path in line:gmatch("%f[%w_]Agio%.([%a_][%w_%.]*)%s*=[^=]") do
					local key = NamespaceKey(path)
					if key and not releaseNs[key] and not otherNs[key] then
						otherNs[key] = mod.name
					end
				end
				for path in line:gmatch("function%s+Agio%.([%a_][%w_%.]*)") do
					local key = NamespaceKey(path)
					if key and not releaseNs[key] and not otherNs[key] then
						otherNs[key] = mod.name
					end
				end
				for name in line:gmatch('RegisterSlashCommand%(%s*"([^"]+)"') do
					slashNames[mod.name][#slashNames[mod.name] + 1] = name:lower()
				end
				for kind, value in line:gmatch('%f[%w_](es)%s*=%s*"([^"]*)"') do
					local text = Trim(value)
					if #text >= 4 and not releaseLiterals[text] then
						otherStrings[#otherStrings + 1] = { text = text, module = mod.name, file = file.path, line = lineNo }
					end
				end
				for kind, value in line:gmatch('%f[%w_](en)%s*=%s*"([^"]*)"') do
					local text = Trim(value)
					if #text >= 4 and not releaseLiterals[text] then
						otherStrings[#otherStrings + 1] = { text = text, module = mod.name, file = file.path, line = lineNo }
					end
				end
			end
		end
	end
	table.sort(otherStrings, function(a, b)
		if a.module ~= b.module then return a.module < b.module end
		if a.file ~= b.file then return a.file < b.file end
		return a.line < b.line
	end)

	-- The navigation entries of the configuration window, in their order (the stable page keys: { key = "ah", label = CT("cfg_mod_ah") }).
	local pageKeys, pageSeen = {}, {}
	for _, mod in ipairs(release) do
		for _, file in ipairs(mod.files) do
			for _, line in ipairs(file.lines) do
				for key in line:gmatch('key = "([%w_]+)",%s*label = CT%("cfg_mod_') do
					if not pageSeen[key] then
						pageSeen[key] = true
						pageKeys[#pageKeys + 1] = key
					end
				end
			end
		end
	end

	-- The modules' own pages: a release module that declares X-Agio-Module is a page of the window, in X-Agio-Order.
	local declared = {}
	for _, mod in ipairs(release) do
		local key = mod.toc.meta["X-Agio-Module"]
		if key then
			declared[#declared + 1] = { key = key, order = tonumber(mod.toc.meta["X-Agio-Order"]) or 50 }
		end
	end
	table.sort(declared, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.key < b.key
	end)
	for _, d in ipairs(declared) do
		if not pageSeen[d.key] then
			pageSeen[d.key] = true
			pageKeys[#pageKeys + 1] = d.key
		end
	end

	return {
		release = release,
		releaseSet = releaseSet,
		other = other,
		releaseNs = releaseNs,
		releaseLiterals = releaseLiterals,
		otherNs = otherNs,
		otherSv = otherSv,
		slashNames = slashNames,
		otherStrings = otherStrings,
		pageKeys = pageKeys,
	}
end

-- ---------------------------------------------------------------------------
-- Part 1: static references from release code to the other modules
-- ---------------------------------------------------------------------------
local function ScanReferences(model)
	local findings = {}
	local added = {}
	local function Add(owner, where, lineNo, kind, line)
		-- One finding per line and kind: a line that names a namespace twice is one reference.
		local id = owner .. "|" .. where .. ":" .. lineNo .. "|" .. kind
		if added[id] then
			return
		end
		added[id] = true
		findings[#findings + 1] = {
			owner = owner,
			where = where .. ":" .. lineNo,
			kind = kind,
			text = Snippet(line),
		}
	end
	local otherNames = {}
	for _, mod in ipairs(model.other) do
		otherNames[#otherNames + 1] = mod.name
	end

	-- TOC lines of the release modules that name an other module (for example the optional dependencies of Agio.toc).
	for _, mod in ipairs(model.release) do
		for _, list in ipairs({ mod.toc.optional, mod.toc.deps }) do
			for _, dep in ipairs(list) do
				if model.releaseSet[dep.name] == nil then
					for _, other in ipairs(otherNames) do
						if other == dep.name then
							Add(other, mod.name .. "/" .. mod.name .. ".toc", dep.line, "TOC dependency",
								"## OptionalDeps: " .. dep.name)
						end
					end
				end
			end
		end
	end

	for _, mod in ipairs(model.release) do
		for _, file in ipairs(mod.files) do
			for lineNo, line in ipairs(file.lines) do
				for path in line:gmatch("%f[%w_]Agio%.([%a_][%w_%.]*)") do
					local key = NamespaceKey(path)
					local owner = key and model.otherNs[key]
					if owner then
						Add(owner, file.path, lineNo, "namespace Agio." .. key, line)
					end
				end
				for _, other in ipairs(model.other) do
					if line:find("%f[%w_]" .. other.name .. "%f[^%w_]") then
						Add(other.name, file.path, lineNo, "addon name " .. other.name, line)
					end
					for _, sv in ipairs(model.otherSv[other.name]) do
						if line:find("%f[%w_]" .. sv .. "%f[^%w_]") then
							Add(other.name, file.path, lineNo, "SavedVariables " .. sv, line)
						end
					end
				end
			end
		end
	end
	return findings
end

local function PrintStatic(model)
	print("== 1. Static: release code against the other addon folders")
	local releaseNames, otherNames = {}, {}
	for _, mod in ipairs(model.release) do
		releaseNames[#releaseNames + 1] = mod.name
	end
	for _, mod in ipairs(model.other) do
		otherNames[#otherNames + 1] = mod.name
	end
	print("Release modules: " .. table.concat(releaseNames, ", "))
	print("Other modules: " .. (#otherNames > 0 and table.concat(otherNames, ", ") or "none"))

	local findings = ScanReferences(model)
	local byOwner, owners = {}, {}
	for _, f in ipairs(findings) do
		if not byOwner[f.owner] then
			byOwner[f.owner] = {}
			owners[#owners + 1] = f.owner
		end
		table.insert(byOwner[f.owner], f)
	end
	for _, mod in ipairs(model.other) do
		if not byOwner[mod.name] then
			byOwner[mod.name] = {}
			owners[#owners + 1] = mod.name
		end
	end
	table.sort(owners)

	print("Findings by missing module:")
	local total = 0
	for _, owner in ipairs(owners) do
		local list = byOwner[owner]
		total = total + #list
		print(string.format("  %s: %d finding(s)", owner, #list))
		for _, f in ipairs(list) do
			print(string.format("    - %s [%s] %s", f.where, f.kind, f.text))
		end
	end

	print("Not checked:")
	print("  - not checked: references through a local alias of Agio (for example local A = Agio; A.Farm)")
	print("  - not checked: module names built at runtime (concatenation or a variable holding a name)")
	print("")
	return total
end

-- ---------------------------------------------------------------------------
-- Part 2 and 3: runtime, release modules only
-- ---------------------------------------------------------------------------
local function InstallClientStub()
	local widgets, fontStrings, timerQueue = {}, {}, {}
	local nextName = 0
	local FrameProto = {}
	FrameProto.__index = function(_, k)
		local v = rawget(FrameProto, k)
		if v ~= nil then
			return v
		end
		-- Unknown Capitalised widget methods are no-ops, as in the client's frame API.
		if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
			return Noop
		end
		return nil
	end

	local function NewFrame(frameType, name, parent, template)
		nextName = nextName + 1
		local f = setmetatable({
			__scripts = {}, __events = {}, __shown = true, __type = frameType or "Frame",
			__name = name or ("Frame" .. nextName), __width = 900, __height = 500, __parent = parent,
			__text = "", __template = template or "", __attrs = {}, __enabled = true, __alpha = 1,
			__children = {},
		}, FrameProto)
		if type(parent) == "table" and parent.__children then
			parent.__children[#parent.__children + 1] = f
		end
		-- PanelTabButtonTemplate runs Blizzard's PanelTemplates_TabResize in its OnShow, as the client does.
		if template == "PanelTabButtonTemplate" then
			f.__scripts.OnShow = function(self)
				_G.PanelTemplates_TabResize(self, 0)
			end
		end
		-- Blizzard panel templates carry a close button and a NineSlice; the shell draws its own.
		if type(template) == "string" and template:find("PanelFlatTemplate", 1, true) then
			f.CloseButton = NewFrame("Button", nil, f, "UIPanelCloseButton")
			f.CloseButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
			f.NineSlice = setmetatable({ __scripts = {}, __events = {}, __shown = true, __type = "Frame", __parent = f,
				__children = {}, __level = 1 }, FrameProto)
		end
		-- Button, tab and edit box templates carry Left, Middle and Right parts; Blizzard finds a named tab's parts by name.
		if type(template) == "string" and (template:find("ButtonTemplate", 1, true)
			or template:find("InputBoxTemplate", 1, true) or template:find("SearchBoxTemplate", 1, true)) then
			f.Left = f:CreateTexture()
			f.Middle = f:CreateTexture()
			f.Right = f:CreateTexture()
			if type(name) == "string" then
				_G[name .. "Left"], _G[name .. "Middle"], _G[name .. "Right"] = f.Left, f.Middle, f.Right
			end
		end
		widgets[#widgets + 1] = f
		return f
	end

	local function ShowSubtree(frame)
		if frame.__scripts.OnShow then
			frame.__scripts.OnShow(frame)
		end
		for _, child in ipairs(frame.__children or {}) do
			if child.__shown then
				ShowSubtree(child)
			end
		end
	end

	function FrameProto:SetScript(event, fn)
		self.__scripts[event] = fn
	end
	function FrameProto:GetScript(event)
		return self.__scripts[event]
	end
	function FrameProto:HookScript(event, fn)
		local prev = self.__scripts[event]
		self.__scripts[event] = function(...)
			if prev then
				prev(...)
			end
			return fn(...)
		end
	end
	function FrameProto:RegisterEvent(event)
		self.__events[event] = true
	end
	function FrameProto:UnregisterEvent(event)
		self.__events[event] = nil
	end
	function FrameProto:UnregisterAllEvents()
		self.__events = {}
	end
	function FrameProto:Show()
		if self.__shown then
			if self.__scripts.OnShow then
				self.__scripts.OnShow(self)
			end
			return
		end
		self.__shown = true
		ShowSubtree(self)
	end
	function FrameProto:Hide()
		self.__shown = false
		if self.__scripts.OnHide then
			self.__scripts.OnHide(self)
		end
	end
	function FrameProto:IsShown()
		return self.__shown == true
	end
	function FrameProto:IsVisible()
		return self.__shown == true
	end
	function FrameProto:SetShown(v)
		if v then
			self:Show()
		else
			self:Hide()
		end
	end
	function FrameProto:GetHeight()
		return self.__height
	end
	function FrameProto:SetHeight(h)
		local nextH = h or 0
		if nextH == self.__height then
			return
		end
		self.__height = nextH
		if self.__scripts.OnSizeChanged then
			self.__scripts.OnSizeChanged(self, self.__width, self.__height)
		end
	end
	function FrameProto:GetWidth()
		return self.__width
	end
	function FrameProto:SetWidth(w)
		local nextW = w or 0
		if nextW == self.__width then
			return
		end
		self.__width = nextW
		if self.__scripts.OnSizeChanged then
			self.__scripts.OnSizeChanged(self, self.__width, self.__height)
		end
	end
	function FrameProto:SetSize(w, h)
		local nextW, nextH = w or 0, h or 0
		if nextW == self.__width and nextH == self.__height then
			return
		end
		self.__width, self.__height = nextW, nextH
		if self.__scripts.OnSizeChanged then
			self.__scripts.OnSizeChanged(self, self.__width, self.__height)
		end
	end
	function FrameProto:GetName()
		return self.__name
	end
	function FrameProto:GetPoint()
		return "CENTER", nil, "CENTER", 0, 0
	end
	function FrameProto:SetPoint(point, a, b, c, d)
		local rel, relPoint, x, y = a, b, c, d
		if a == nil or type(a) == "number" then
			rel, relPoint, x, y = nil, nil, a, b
		end
		self.__points = self.__points or {}
		self.__points[#self.__points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
	end
	function FrameProto:ClearAllPoints()
		self.__points = {}
		self.__allPointsTo = nil
	end
	function FrameProto:SetAllPoints(to)
		self.__allPointsTo = to or self.__parent or true
	end
	function FrameProto:GetNumPoints()
		local n = #(self.__points or {})
		if self.__allPointsTo then
			n = n + 2
		end
		return n
	end
	function FrameProto:GetChildren()
		local out = {}
		for i = 1, #widgets do
			local w = widgets[i]
			if w.__parent == self and w.__type ~= "Texture" and w.__type ~= "FontString" then
				out[#out + 1] = w
			end
		end
		return unpack(out)
	end
	function FrameProto:GetNumChildren()
		local n = 0
		for i = 1, #widgets do
			if widgets[i].__parent == self and widgets[i].__type ~= "Texture" and widgets[i].__type ~= "FontString" then
				n = n + 1
			end
		end
		return n
	end
	function FrameProto:CreateTexture()
		return setmetatable({ __scripts = {}, __events = {}, __shown = true, __type = "Texture", __owner = self }, FrameProto)
	end
	function FrameProto:CreateMaskTexture()
		return self:CreateTexture()
	end
	function FrameProto:SetMultiLine(on)
		self.__multiline = on and true or false
	end
	function FrameProto:CreateFontString()
		local fs = setmetatable({ __scripts = {}, __events = {}, __shown = true, __type = "FontString", __parent = self }, FrameProto)
		fontStrings[#fontStrings + 1] = fs
		return fs
	end
	function FrameProto:GetText()
		return self.__text or ""
	end
	function FrameProto:SetText(t)
		self.__text = tostring(t or "")
	end
	function FrameProto:GetNumber()
		return tonumber(self.__text) or 0
	end
	function FrameProto:SetTextColor(r, g, b, a)
		self.__color = { r, g, b, a }
	end
	function FrameProto:HasFocus()
		return false
	end
	function FrameProto:IsMouseEnabled()
		return true
	end
	function FrameProto:IsMouseOver()
		return false
	end
	function FrameProto:GetAlpha()
		return self.__alpha or 1
	end
	function FrameProto:SetAlpha(a)
		self.__alpha = a
	end
	function FrameProto:SetAttribute(key, value)
		self.__attrs[key] = value
	end
	function FrameProto:GetAttribute(key)
		return self.__attrs[key]
	end
	function FrameProto:SetEnabled(v)
		self.__enabled = v ~= false
	end
	function FrameProto:IsEnabled()
		return self.__enabled ~= false
	end
	-- A secure button with type="click" runs its clickbutton; otherwise OnClick runs (and PostClick after it).
	function FrameProto:Click()
		if self.__enabled == false then
			return
		end
		if self.__attrs.type == "click" and self.__attrs.clickbutton then
			return self.__attrs.clickbutton:Click()
		end
		if self.__scripts.OnClick then
			self.__scripts.OnClick(self, "LeftButton")
		end
		if self.__scripts.PostClick then
			self.__scripts.PostClick(self, "LeftButton")
		end
	end
	function FrameProto:SetFrameLevel(level)
		self.__level = tonumber(level) or 0
	end
	function FrameProto:GetFrameLevel()
		return self.__level or 1
	end
	function FrameProto:GetScale()
		return 1
	end
	function FrameProto:SetScale(scale)
		self.__scale = scale
	end
	function FrameProto:GetEffectiveScale()
		return 1
	end
	function FrameProto:GetID()
		return 0
	end
	function FrameProto:GetObjectType()
		return self.__type or "Frame"
	end
	function FrameProto:IsObjectType(t)
		return (self.__type or "Frame") == t
	end
	function FrameProto:GetLeft()
		return 0
	end
	function FrameProto:GetRight()
		return self.__width or 0
	end
	function FrameProto:GetTop()
		return self.__height or 0
	end
	function FrameProto:GetBottom()
		return 0
	end
	function FrameProto:GetCenter()
		return 0, 0
	end
	function FrameProto:GetParent()
		return self.__parent
	end
	function FrameProto:SetFont(path, size, outline)
		self.__font = { path, size, outline }
		return true
	end
	function FrameProto:SetFontObject(obj)
		self.__fontObject = obj
	end
	function FrameProto:SetJustifyH(j)
		self.__justifyH = j
	end
	function FrameProto:SetColorTexture(r, g, b, a)
		self.__color = { r, g, b, a or 1 }
	end
	function FrameProto:SetTexture(tex)
		self.__texture = tex
	end
	function FrameProto:GetTexture()
		return self.__texture
	end
	function FrameProto:GetStringWidth()
		if self.__type ~= "FontString" then
			return nil
		end
		return #tostring(self.__text or "") * 7
	end
	function FrameProto:GetStringHeight()
		if self.__type ~= "FontString" then
			return nil
		end
		local size = (self.__font and self.__font[2]) or 12
		return math.ceil(size * 1.25)
	end

	-- Client globals the release code reads. The stub has no client data: every lookup answers "nothing".
	_G.CreateFrame = NewFrame
	_G.UIParent = NewFrame("Frame", "UIParent")
	_G.GameTooltip = NewFrame("GameTooltip", "GameTooltip")
	_G.Minimap = NewFrame("Frame", "Minimap")
	_G.DEFAULT_CHAT_FRAME = { AddMessage = Noop }
	_G.UISpecialFrames = {}
	_G.SlashCmdList = {}
	_G.GetLocale = function() return "esMX" end
	_G.GetMoney = function() return 1234567 end
	_G.UnitName = function(unit)
		if unit == "player" then
			return "Tester"
		end
		return nil
	end
	_G.GetRealmName = function() return "Forever" end
	-- The market scope of the character (region portal, faction, game rules): a Horde character on the US portal, Normal rules.
	_G.UnitFactionGroup = function(unit)
		if unit == "player" then
			return "Horde"
		end
		return nil
	end
	_G.GetCVar = function(name)
		if name == "Portal" then
			return "US"
		end
		return nil
	end
	_G.Enum = { GameRule = { HardcoreRuleset = 1, RPRuleset = 2, PvPRuleset = 3 } }
	_G.C_GameRules = { IsGameRuleActive = function() return false end }
	_G.InCombatLockdown = function() return false end
	_G.IsShiftKeyDown = function() return false end
	_G.IsModifierKeyDown = function() return false end
	_G.GetCurrentKeyBoardFocus = function() return nil end
	_G.GetNumAddOns = function() return 0 end
	_G.GetAddOnInfo = function() return nil end
	_G.GetItemInfo = function() return nil end
	_G.C_Item = { GetItemInfo = function() return nil end, GetItemInfoInstant = function() return nil end,
		RequestLoadItemDataByID = Noop }
	_G.C_Spell = { GetSpellInfo = function() return nil end }
	-- The options panel API (Options > AddOns): the entry registers the Agio page; the stub only records the registration.
	_G.Settings = {
		RegisterCanvasLayoutCategory = function(panel, name) return { name = name, panel = panel } end,
		RegisterAddOnCategory = Noop,
		OpenToCategory = Noop,
	}
	_G.PlaySound = function() return true end
	_G.PlaySoundFile = function() return true end
	_G.SOUNDKIT = setmetatable({}, { __index = function() return 0 end })
	_G.HideUIPanel = function(frame) frame:Hide() end
	_G.hooksecurefunc = function(name, post)
		local orig = _G[name]
		_G[name] = function(...)
			local r1, r2, r3 = orig(...)
			post(...)
			return r1, r2, r3
		end
	end
	_G.PanelTemplates_TabResize = function(tab, padding)
		local label = tab._label or (tab.GetFontString and tab:GetFontString())
		local textW = label and label.GetStringWidth and label:GetStringWidth()
		if type(textW) == "number" then
			tab:SetWidth(math.ceil(textW) + (padding or 0))
		end
	end
	_G.PanelTemplates_SelectTab = Noop
	_G.PanelTemplates_DeselectTab = Noop
	_G.NineSliceUtil = { ApplyLayoutByName = function(container, layoutName) container.__nineSliceLayout = layoutName end }
	_G.C_Timer = {
		After = function(_, fn)
			if type(fn) == "function" then
				timerQueue[#timerQueue + 1] = fn
			end
		end,
		NewTicker = function() return { Cancel = Noop } end,
		NewTimer = function() return { Cancel = Noop } end,
	}

	local function RunTimers()
		local ran, guard = 0, 0
		while #timerQueue > 0 and guard < 500 do
			local fn = table.remove(timerQueue, 1)
			fn()
			ran = ran + 1
			guard = guard + 1
		end
		return ran
	end

	-- Delivers a client event to every frame that registered it, as the client's event dispatch does.
	local function FireEvent(eventName, ...)
		local delivered = 0
		for i = 1, #widgets do
			local w = widgets[i]
			if w.__events[eventName] and w.__scripts.OnEvent then
				w.__scripts.OnEvent(w, eventName, ...)
				delivered = delivered + 1
			end
		end
		return delivered
	end

	return {
		widgets = widgets,
		fontStrings = fontStrings,
		RunTimers = RunTimers,
		FireEvent = FireEvent,
	}
end

-- Visible text: a font string whose own frame and every ancestor are shown; the window it sits in is the child of UIParent.
local function Shown(frame)
	local x = frame
	while x do
		if x.__shown == false then
			return false
		end
		x = x.__parent
	end
	return true
end

local function UnderFrame(frame, root)
	local x = frame
	while x do
		if x == root then
			return true
		end
		x = x.__parent
	end
	return false
end

local function SurfaceOf(frame)
	local top, x = nil, frame
	while x and x.__parent ~= nil do
		top = x
		x = x.__parent
	end
	return (top and top.__name) or "?"
end

local function VisibleTexts(stub, root)
	local out = {}
	for _, fs in ipairs(stub.fontStrings) do
		local t = fs.__text
		if type(t) == "string" and t:find("%S") and Shown(fs) and (root == nil or UnderFrame(fs, root)) then
			out[#out + 1] = { text = Trim(t), surface = SurfaceOf(fs) }
		end
	end
	return out
end

local function FindWidget(stub, name)
	for _, w in ipairs(stub.widgets) do
		if w.__name == name then
			return w
		end
	end
	return nil
end

-- Runs the release modules: loads their TOC files in dependency order, with the namespace the client shares per addon.
local function LoadRelease(model, pricebookFixture)
	local loaded, order = {}, {}
	local pending = {}
	for _, mod in ipairs(model.release) do
		pending[#pending + 1] = mod
	end
	local nsByAddon = {}
	local function Ready(mod)
		for _, dep in ipairs(mod.toc.deps) do
			if model.releaseSet[dep.name] and not loaded[dep.name] then
				return false
			end
			if not model.releaseSet[dep.name] then
				error(mod.name .. " requires " .. dep.name .. ", which is not a release module", 0)
			end
		end
		return true
	end
	while #pending > 0 do
		local progressed = false
		for i, mod in ipairs(pending) do
			if Ready(mod) then
				nsByAddon[mod.name] = {}
				for _, file in ipairs(mod.files) do
					local chunk, err = loadChunk(file.path)
					if not chunk then
						error("does not compile: " .. file.path .. ": " .. tostring(err), 0)
					end
					local okRun, runErr = pcall(chunk, mod.name, nsByAddon[mod.name])
					if not okRun then
						error("error loading " .. file.path .. ": " .. tostring(runErr), 0)
					end
				end
				loaded[mod.name] = true
				order[#order + 1] = mod.name
				table.remove(pending, i)
				progressed = true
				break
			end
		end
		if not progressed then
			error("the release modules have a missing or circular dependency", 0)
		end
	end
	local ns = nsByAddon.Agio
	if pricebookFixture then
		-- The synthetic Sync set: the app writes each file into the addon folder that owns it (the placeholders in
		-- pricebook_*.lua are replaced), and the Publish file of that folder hands the table to the registry (Agio.Pricebook).
		local now = _G.time()
		local prices = nsByAddon.Agio_Prices
		prices.PricebookClientStatus = { last_sync_unix = now - 3600 }
		local rows = { [2589] = { 1000, 1100, 1050, 3, 4, 0, 1000, 0 } }
		pricebookFixture.Set(prices, rows, "2026-12-10")
		local house = {
			external_key = "synthetic", label = "synthetic", columns = pricebookFixture.COLUMNS,
			data = { [2589] = { 1010, 1120, 1060, 3, 4, 0, 1010, 0 } },
		}
		local houses = nsByAddon.Agio_Houses
		houses.PricebookHouses = { schema = "agio_vault.pricebook_houses", schema_version = 1, region = "us",
			ruleset = "normal", houses = { horde = house, alliance = house, neutral = house } }
		local registry = _G.Agio.Pricebook
		registry.Set("status", prices.PricebookClientStatus)
		registry.Set("active", prices.PricebookData)
		registry.Set("houses", houses.PricebookHouses)
	end
	return order, ns
end

-- The release's own help text and minimap tooltip are read from the addon, not copied here.
local function RunRuntime(phaseId, model)
	local phaseInfo = nil
	for _, p in ipairs(PHASES) do
		if p.id == phaseId then
			phaseInfo = p
		end
	end
	if not phaseInfo then
		error("unknown runtime phase: " .. tostring(phaseId), 0)
	end

	-- Before the sandbox seals os, io, require, package, dofile and loadfile: the fixture and the release files load here.
	local fixture = nil
	if phaseId == "sync" then
		fixture = assert(loadChunk("../tests/fixtures/pricebook.lua"))()
	end
	local Sandbox = assert(loadChunk("../scripts/wow_sandbox.lua"))()
	Sandbox.InstallClock()
	local stub = InstallClientStub()
	-- The addon list the client reports: only the release modules exist, installed and on, with the metadata of their own TOC
	-- files (the same reader the tests use); every other addon folder is absent, not disabled.
	local releaseScan = {}
	for _, mod in ipairs(model.release) do
		releaseScan[#releaseScan + 1] = { name = mod.name, title = mod.toc.meta.Title or mod.name, meta = mod.toc.meta }
	end
	_G.C_AddOns = Sandbox.AddonApi(releaseScan, {})
	local loadedOk, loaded = pcall(function()
		return LoadRelease(model, fixture)
	end)
	if not loadedOk then
		error(loaded, 0)
	end
	Sandbox.Seal()

	local Agio = _G.Agio
	if not Agio then
		error("the core did not create the Agio namespace", 0)
	end

	-- Every visible step is a window or a page; a Lua error in any of them is fatal.
	local visibleAll = {}
	local logMark = 0
	local function TakeErrors(step)
		local out = {}
		for _, e in ipairs(Agio.GetLogs()) do
			local seq = tonumber(e.seq) or 0
			if seq > logMark and e.level == "error" then
				out[#out + 1] = tostring(e.module) .. "/" .. tostring(e.event) .. ": " .. tostring(e.message)
			end
		end
		for _, e in ipairs(Agio.GetLogs()) do
			local seq = tonumber(e.seq) or 0
			if seq > logMark then
				logMark = seq
			end
		end
		if #out > 0 then
			error("step " .. step .. " logged an error: " .. out[1], 0)
		end
	end
	local function Step(step, fn)
		local ok, err = pcall(fn)
		stub.RunTimers()
		TakeErrors(step)
		if not ok then
			error("step " .. step .. " failed: " .. tostring(err), 0)
		end
	end
	local function Record(step, root)
		for _, v in ipairs(VisibleTexts(stub, root)) do
			visibleAll[#visibleAll + 1] = { text = v.text, surface = v.surface, step = step }
		end
	end

	local report = {
		windows = {}, pagesListed = {}, pagesNotListed = {}, ahTabs = {}, tooltip = {}, help = {},
		houseRow = nil, bisUsable = false, bisDimmed = false, bisDataset = nil,
	}

	-- The side chart panel of the Auction House is captured as the window creates it (the login may already build the window).
	local sideChart = nil
	local originalCreate = Agio.UI.SideChartPanel.Create
	Agio.UI.SideChartPanel.Create = function(parent)
		sideChart = originalCreate(parent)
		return sideChart
	end

	-- The login: the core's boot frame, then PLAYER_LOGIN, as the client fires them.
	Step("login", function()
		stub.FireEvent("ADDON_LOADED", "Agio")
		stub.FireEvent("PLAYER_LOGIN")
	end)

	Step("dashboard", function()
		Agio.UI.ToggleDashboard()
		Record("dashboard", FindWidget(stub, "AgioDashboardFrame"))
		report.windows[#report.windows + 1] = "Accounting Dashboard"
	end)

	Step("config", function()
		Agio.UI.OpenConfig("release-check")
		Record("config", FindWidget(stub, "AgioConfigFrame"))
		report.windows[#report.windows + 1] = "Configuration"
		local configFrame = FindWidget(stub, "AgioConfigFrame")
		for _, key in ipairs(model.pageKeys) do
			local selected = Agio.UI.ConfigWindow.SelectPage(key, "release-check")
			if selected == true then
				report.pagesListed[#report.pagesListed + 1] = key
				Record("config page " .. key, configFrame)
			else
				report.pagesNotListed[#report.pagesNotListed + 1] = key
			end
		end
	end)

	Step("mail", function()
		Agio.UI.ToggleMail()
		Record("mail", FindWidget(stub, "AgioMailFrame"))
		report.windows[#report.windows + 1] = "Mail"
	end)

	-- The Auction House: the neutral house, as the client opens it without an Agio Sync data set.
	local ahFrame = nil
	Step("auction house", function()
		_G.UnitExists = function(unit) return unit == "npc" end
		_G.UnitFactionGroup = function(unit)
			if unit == "player" then
				return "Horde"
			end
			return nil
		end
		_G.GetAuctionHouseDepositRate = nil
		Agio.AH.ResetForTests()
		Agio.AH.HandleShow()
		ahFrame = Agio.UI.AHFrame.BuildForTests()
		ahFrame:Show()
		Record("auction house", ahFrame)
		report.windows[#report.windows + 1] = "Auction House"
	end)

	-- Clicks a bottom tab of the Auction House by its label. Only a theme tab button is clicked: the action buttons of
	-- the views carry the same words (Comprar, Vender) and must never be pressed by the check.
	local function ClickTab(label)
		for _, fs in ipairs(stub.fontStrings) do
			local owner = fs.__parent
			if fs.__text == label and owner and owner.__type == "Button"
				and owner._role == "tab" and UnderFrame(fs, ahFrame) then
				owner:Click()
				return true
			end
		end
		return false
	end

	-- Each AH tab: its label (es) and whether it is on screen; then every tab is opened and its view read.
	Step("auction house tabs", function()
		for _, key in ipairs({ "ah_tab_buy", "ah_tab_sell", "ah_tab_sniper", "ah_tab_auctions" }) do
			local label = Agio.Strings.T("ah", key)
			local shown = false
			for _, v in ipairs(VisibleTexts(stub, ahFrame)) do
				if v.text == label then
					shown = true
				end
			end
			report.ahTabs[#report.ahTabs + 1] = { key = key, label = label, shown = shown }
			if shown and key ~= "ah_tab_sniper" and ClickTab(label) then
				Record("auction house tab " .. label, ahFrame)
			end
		end
	end)

	-- The Sniper tab: the dataset check is the reliable one. Without Agio Sync the BiS category is still shown, dimmed with the
	-- SYNC badge (its click asks for Agio Sync, and the scan leaves it out): that is not a finding. It is a finding only when
	-- it can be used, which is the category's own state: its list is there and it has classes or items.
	Step("sniper tab", function()
		local label = Agio.Strings.T("ah", "ah_tab_sniper")
		ClickTab(label)
		Record("sniper tab", ahFrame)
		-- The BiS category is listed only when its dataset exists: the data-level answer is the reliable one here.
		local PE = Agio.PriceEngine
		if PE and type(PE.GetBisLevelingClasses) == "function" then
			report.bisDataset = PE.GetBisLevelingClasses() ~= nil
		end
		local bisLabel = Agio.Strings.T("ah_sniper", "cat_bis_leveling")
		local shown = false
		for _, v in ipairs(VisibleTexts(stub, ahFrame)) do
			if v.text == bisLabel then
				shown = true
			end
		end
		if not shown then
			return
		end
		local bisCat = nil
		local SE = Agio.MODULES and Agio.MODULES.SniperEngine
		if SE and type(SE.GetCategories) == "function" then
			for _, c in ipairs(SE.GetCategories()) do
				if c.id == "bis_leveling" then
					bisCat = c
				end
			end
		end
		local hasData = bisCat ~= nil and ((type(bisCat.itemIds) == "table" and #bisCat.itemIds > 0)
			or (type(bisCat.classes) == "table" and #bisCat.classes > 0))
		report.bisUsable = bisCat ~= nil and bisCat.missingList ~= true and hasData
		report.bisDimmed = not report.bisUsable
	end)

	-- The side chart's house row, for an item with no Sync data in the no-sync run.
	Step("side chart house row", function()
		if sideChart and sideChart.SetItem then
			sideChart:SetItem({ id = 2589 })
			local cells = sideChart:GetHouseRow()
			local shown, priced, total = false, 0, 0
			for _, cell in pairs(cells or {}) do
				total = total + 1
				if cell.hasPrice then
					priced = priced + 1
				end
				if cell.value and Shown(cell.value) and UnderFrame(cell.value, ahFrame) then
					shown = true
				end
			end
			report.houseRow = { shown = shown, cells = total, priced = priced }
		end
		Record("side chart", ahFrame)
	end)

	Step("minimap button", function()
		local button = FindWidget(stub, "AgioMinimapButton")
		if button and button.__scripts.OnEnter then
			local lines = {}
			local tooltip = _G.GameTooltip
			rawset(tooltip, "AddLine", function(_, text)
				lines[#lines + 1] = tostring(text)
			end)
			rawset(tooltip, "SetText", function(_, text)
				lines[#lines + 1] = tostring(text)
			end)
			button.__scripts.OnEnter(button)
			rawset(tooltip, "AddLine", nil)
			rawset(tooltip, "SetText", nil)
			report.tooltip = lines
		end
	end)

	-- /agio is run through its registered slash handler (SlashCmdList.AGIO, set by the core at ADDON_LOADED), as the client does.
	Step("help", function()
		local lines = {}
		_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg)
			lines[#lines + 1] = tostring(msg)
		end }
		local handler = _G.SlashCmdList and _G.SlashCmdList.AGIO
		if type(handler) ~= "function" then
			error("/agio is not registered as a slash command", 0)
		end
		handler("help")
		report.help = lines
	end)

	return { report = report, visible = visibleAll, phaseInfo = phaseInfo, loadOrder = loaded }
end

-- The findings of a runtime phase, from what the release showed: texts of the other modules, their commands and pages,
-- and (no-sync run) the Sync-gated features. The Sniper is part of Agio_AH and ships with it; only its BiS is gated.
local function RuntimeFindings(run, phaseId, model)
	local findings = {}
	local seen = {}
	local function Add(text)
		if not seen[text] then
			seen[text] = true
			findings[#findings + 1] = text
		end
	end

	-- Shown text (window texts, minimap tooltip, help) that is an es or en string of an other module. A text the release
	-- itself has as a string is the release's own, never a trace; a longer other-module text must match whole, or be
	-- contained in the shown text when it is at least 24 characters (short words such as "Ganancia" are too common).
	local shownTexts = {}
	for _, v in ipairs(run.visible) do
		shownTexts[#shownTexts + 1] = { text = PlainText(v.text), where = v.surface .. " (" .. v.step .. ")" }
	end
	for _, line in ipairs(run.report.tooltip) do
		shownTexts[#shownTexts + 1] = { text = PlainText(line), where = "minimap tooltip" }
	end
	for _, line in ipairs(run.report.help) do
		shownTexts[#shownTexts + 1] = { text = PlainText(line), where = "/agio help" }
	end
	for _, shown in ipairs(shownTexts) do
		local t = shown.text
		if not model.releaseLiterals[t] then
			for _, s in ipairs(model.otherStrings) do
				if t == s.text or (#s.text >= 24 and t:find(s.text, 1, true)) then
					Add(string.format("other module text shown on %s: \"%s\" is a string of %s (%s:%d)",
						shown.where, Snippet(t), s.module, s.file, s.line))
				end
			end
		end
	end

	-- The name of a non-release module (its folder without "Agio_", at least 4 letters) inside a shown text: a release
	-- control that names a feature the build does not ship (for example the minimap's "Farmeo" for the farm).
	for _, mod in ipairs(model.other) do
		local stem = mod.name:gsub("^Agio_", ""):lower()
		if #stem >= 4 then
			local function Check(where, text)
				-- A release string that names the feature is the trace itself, so release literals are not excluded here.
				if text:lower():find(stem, 1, true) then
					Add(string.format("feature name of %s shown on %s: \"%s\"", mod.name, where, Snippet(text)))
				end
			end
			for _, shown in ipairs(shownTexts) do
				-- The help line is checked by its command names below, so it is not reported twice.
				if shown.where ~= "/agio help" then
					Check(shown.where, shown.text)
				end
			end
		end
	end

	-- Slash commands of the other modules named in the help text (for example "/agio farm").
	for _, mod in ipairs(model.other) do
		for _, name in ipairs(model.slashNames[mod.name] or {}) do
			for _, line in ipairs(run.report.help) do
				if line:lower():find("/ag[io]*%s+" .. name .. "%f[^%w_]") then
					Add(string.format("help command /agio %s is listed; it is a command of %s", name, mod.name))
				end
			end
		end
	end

	-- Configuration pages of the other modules that are listed (their key prefix is the module's keyword).
	local keywords = {}
	for _, mod in ipairs(model.other) do
		local suffix = mod.name:gsub("^Agio_", ""):lower()
		keywords[suffix] = mod.name
		keywords[suffix:sub(1, 4)] = keywords[suffix:sub(1, 4)] or mod.name
	end
	for _, key in ipairs(run.report.pagesListed) do
		local prefix = key:match("^(%w+)")
		if prefix and keywords[prefix] then
			Add(string.format("configuration page \"%s\" is listed; it belongs to %s", key, keywords[prefix]))
		end
	end

	if phaseId == "nosync" then
		if run.report.houseRow and run.report.houseRow.shown then
			Add(string.format("Sync-gated feature visible without Sync data: per-house price row in the Auction House side chart (%d cells, %d with a price)",
				run.report.houseRow.cells, run.report.houseRow.priced))
		end
		if run.report.bisUsable then
			Add("Sync-gated feature usable without Sync data: BiS category in the Sniper tab")
		end
		if run.report.bisDataset then
			Add("Sync-gated data present without Sync data: the BiS leveling dataset (PriceEngine.GetBisLevelingClasses)")
		end
	end
	return findings
end

local function PrintRuntime(run, phaseId, findings)
	local r = run.report
	print("== " .. run.phaseInfo.title)
	print("Client locale: esMX. Loaded: " .. table.concat(run.loadOrder, ", "))
	print("Windows opened without a Lua error: " .. table.concat(r.windows, ", "))
	print(string.format("Configuration pages: %d listed, %d registered but not listed",
		#r.pagesListed, #r.pagesNotListed))
	print("  listed: " .. (#r.pagesListed > 0 and table.concat(r.pagesListed, ", ") or "none"))
	print("  not listed: " .. (#r.pagesNotListed > 0 and table.concat(r.pagesNotListed, ", ") or "none"))
	local tabs = {}
	for _, tab in ipairs(r.ahTabs) do
		if tab.shown then
			tabs[#tabs + 1] = tab.label
		end
	end
	print("Auction House tabs: " .. (#tabs > 0 and table.concat(tabs, ", ") or "none"))
	local tooltip = {}
	for _, line in ipairs(r.tooltip) do
		tooltip[#tooltip + 1] = PlainText(line)
	end
	print("Minimap tooltip: " .. (#tooltip > 0 and table.concat(tooltip, " | ") or "none"))
	print("/agio help:")
	for _, line in ipairs(r.help) do
		print("  " .. PlainText(line))
	end
	if r.houseRow then
		print(string.format("Side chart house row: %s, %d cells, %d with a price",
			r.houseRow.shown and "shown" or "not shown", r.houseRow.cells, r.houseRow.priced))
	else
		print("Side chart house row: not reached (the side chart panel was not created)")
	end
	if phaseId == "sync" then
		print("Sync-gated features: visible with the synthetic set (expected); the no-sync run reports them")
	else
		print("Sync-gated features: BiS leveling dataset " .. (r.bisDataset and "present" or "absent")
			.. " (PriceEngine.GetBisLevelingClasses); BiS category in the Sniper tab: "
			.. (r.bisUsable and "usable" or (r.bisDimmed and "shown dimmed (Agio Sync badge)" or "not shown"))
			.. "; Arbitrage is not in the release, so its window, configuration page and minimap entry are absent")
	end
	print("Findings: " .. #findings)
	for _, f in ipairs(findings) do
		print("  - " .. f)
	end
	print("Not checked:")
	print("  - not checked: sub-tabs inside a configuration page (only the page's default tab is read)")
	if phaseId == "sync" then
		print("  - not checked: Auction House scans, Full Scan and auction events (the stub has no auctioneer)")
		print("  - not checked: the Sync data of the real app (the run uses a synthetic set with one item)")
	else
		print("  - not checked: BiS category rows in the Sniper list (the list is closed when the tab opens)")
		print("  - not checked: the BiS search and the BiS scan (they need a Sniper scan)")
		print("  - not checked: the Sniper scan results and any price value (no Sync data, nothing to read)")
	end
	print("  - not checked: English texts at runtime (the run uses the esMX locale; the static strings cover both)")
	print("  - not checked: toasts raised by Sync or AH events (only the login and the windows run)")
	print("  - not checked: skins other than the default Agio skin")
	print("")
end

local function RunPhase(phaseId)
	local model = BuildModel()
	local run = RunRuntime(phaseId, model)
	local findings = RuntimeFindings(run, phaseId, model)
	return run, findings
end

-- ---------------------------------------------------------------------------
-- Entry points
-- ---------------------------------------------------------------------------
local function ChildMain(phaseId)
	local ok, run, findings = pcall(RunPhase, phaseId)
	if not ok then
		print("FATAL: " .. tostring(run))
		print("RELEASE_CHECK_RESULT findings=0 fatal=1")
		osExit(1)
	end
	PrintRuntime(run, phaseId, findings)
	print("RELEASE_CHECK_RESULT findings=" .. #findings .. " fatal=0")
	osExit(0)
end

local function RunChild(phaseId)
	local interp = (arg and arg[-1]) or "luajit"
	local script = (arg and arg[0]) or "../scripts/release_check.lua"
	-- cmd.exe drops the first and last quote of a command that starts with a quote, so the whole command gets one more pair.
	local command = '"' .. interp .. '" "' .. script .. '" --runtime=' .. phaseId .. ' 2>&1'
	-- cmd.exe drops the first and the last quote of the line; sh keeps them.
	local p = ioPopen(IS_WINDOWS and '"' .. command .. '"' or command)
	if not p then
		return nil, "could not start the runtime part " .. phaseId
	end
	local result = nil
	for line in p:lines() do
		local count, fatal = line:match("^RELEASE_CHECK_RESULT findings=(%d+) fatal=(%d)$")
		if count then
			result = { findings = tonumber(count), fatal = fatal == "1" }
		else
			print(line)
		end
	end
	p:close()
	return result
end

local function ParentMain()
	local model = BuildModel()
	local total = PrintStatic(model)
	for _, p in ipairs(PHASES) do
		local result, err = RunChild(p.id)
		if not result then
			print("RELEASE CHECK: fatal, " .. (err or ("the runtime part " .. p.part .. " printed no result")))
			osExit(1)
		end
		if result.fatal then
			print("RELEASE CHECK: fatal Lua error in the runtime part " .. p.part .. " (see FATAL above)")
			osExit(1)
		end
		total = total + result.findings
	end
	if strict and total > 0 then
		print(string.format("RELEASE CHECK: %d findings (strict: failed)", total))
		osExit(1)
	end
	local mode = strict and "strict: no findings" or "report mode"
	print(string.format("RELEASE CHECK: %d findings (%s)", total, mode))
	osExit(0)
end

-- The parent is the default run; the runtime parts run as children of it (--runtime=<phase>).
if phase then
	ChildMain(phase)
else
	local ok, err = pcall(ParentMain)
	if not ok then
		print("RELEASE CHECK: fatal, " .. tostring(err))
		osExit(1)
	end
end
