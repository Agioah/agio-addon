-- Strict Lua 5.1 syntax checker across every Agio module TOC.
-- Rejects LuaJIT-only 'goto' statements (which the WoW client rejects).
-- Usage: luajit scripts/check.lua

local MODULES = {
	{ dir = "Agio",           toc = "Agio/Agio.toc" },
	{ dir = "Agio_AH",        toc = "Agio_AH/Agio_AH.toc" },
	{ dir = "Agio_Accounting", toc = "Agio_Accounting/Agio_Accounting.toc" },
	{ dir = "Agio_Mail",        toc = "Agio_Mail/Agio_Mail.toc" },
	{ dir = "Agio_Tooltips",    toc = "Agio_Tooltips/Agio_Tooltips.toc" },
	{ dir = "Agio_Professions", toc = "Agio_Professions/Agio_Professions.toc" },
	{ dir = "Agio_Farm",        toc = "Agio_Farm/Agio_Farm.toc" },
	{ dir = "Agio_Deals", toc = "Agio_Deals/Agio_Deals.toc" },
	{ dir = "Agio_History",     toc = "Agio_History/Agio_History.toc" },
	{ dir = "Agio_HistoryCopy", toc = "Agio_HistoryCopy/Agio_HistoryCopy.toc" },
	{ dir = "Agio_Prices",      toc = "Agio_Prices/Agio_Prices.toc" },
	{ dir = "Agio_Houses",      toc = "Agio_Houses/Agio_Houses.toc" },
	{ dir = "Agio_Realms",      toc = "Agio_Realms/Agio_Realms.toc" },
	{ dir = "Agio_Import",      toc = "Agio_Import/Agio_Import.toc" },
	-- Development only (never in the release, copied by deploy.ps1 -Dev): the QA tester, checked like the others.
	{ dir = "Agio_QA", toc = "Agio_QA/Agio_QA.toc" },
	-- Development only (never in the release, kept across deploy:release): the live test runner.
	{ dir = "Agio_LiveTests", toc = "Agio_LiveTests/Agio_LiveTests.toc" },
}

local function ReadAll(path)
	local f, err = io.open(path, "r")
	if not f then
		return nil, err
	end
	local content = f:read("*a")
	f:close()
	return content
end

local function CheckNoGoto(path, src)
	local stripped = src:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", ""):gsub("\".-\"", "\"\""):gsub("'.-'", "''")
	if stripped:find("%f[%w_]goto%f[^%w_]") or stripped:find("::[%w_]+::") then
		return false, "LuaJIT 'goto'/label syntax is not allowed in WoW Lua 5.1"
	end
	return true
end

local totalFiles = 0
local failures = 0

for _, mod in ipairs(MODULES) do
	local tocContent, openErr = ReadAll(mod.toc)
	if not tocContent then
		failures = failures + 1
		print("FAIL  cannot open " .. mod.toc .. ": " .. tostring(openErr))
	else
		local modFiles = 0
		for line in tocContent:gmatch("[^\r\n]+") do
			local entry = line:gsub("^%s+", ""):gsub("%s+$", "")
			if entry ~= "" and entry:sub(1, 1) ~= "#" and entry:match("%.lua$") then
				local relPath = mod.dir .. "/" .. (entry:gsub("\\", "/"))
				totalFiles = totalFiles + 1
				modFiles = modFiles + 1
				local fn, loadErr = loadfile(relPath)
				if not fn then
					failures = failures + 1
					print("FAIL  " .. relPath .. " -> " .. tostring(loadErr))
				else
					local src = ReadAll(relPath) or ""
					local okGoto, gotoErr = CheckNoGoto(relPath, src)
					if not okGoto then
						failures = failures + 1
						print("FAIL  " .. relPath .. " -> " .. gotoErr)
					else
						print("ok    " .. relPath)
					end
				end
			end
		end
		if modFiles == 0 then
			failures = failures + 1
			print("FAIL  no .lua files listed in " .. mod.toc)
		end
	end
end

print(string.format("check: %d file(s), %d failure(s)", totalFiles, failures))
os.exit(failures == 0 and 0 or 1)
