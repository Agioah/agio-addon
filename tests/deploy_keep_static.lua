-- Static guard of scripts/deploy.ps1: a deploy replaces the installed module folder, so it must keep every file the Agio
-- Sync app writes into it (sync/core writer.rs and bridge.rs): .etag-state.json, pricebook_*.json (the history bundles)
-- and the real pricebook_*.lua. The keep list is $SyncOwnedPatterns, and the copy is taken before the folder is removed.
-- Read before the sandbox seals io, as the other static tests do (loaded by tests/run.lua).
return function(Test, AssertEq, AssertTrue)
	local function ReadFile(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end

	local deploy = ReadFile("../scripts/deploy.ps1")

	Test("Deploy keeps Sync files: the keep list names the .etag-state.json, pricebook JSON and pricebook Lua files", function()
		local list = deploy:match("%$SyncOwnedPatterns%s*=%s*@%(([^)]*)%)")
		AssertTrue(list ~= nil, "deploy.ps1 declares $SyncOwnedPatterns on one line")
		AssertTrue(list:find("'.etag-state.json'", 1, true) ~= nil, "the sync state file is kept")
		AssertTrue(list:find("'pricebook_*.json'", 1, true) ~= nil, "the pricebook JSON files (history bundles) are kept")
		AssertTrue(list:find("'pricebook_*.lua'", 1, true) ~= nil, "the real pricebook Lua files are kept")
	end)

	Test("Deploy keeps Sync files: the kept copies are read before the installed folder is removed", function()
		local readAt = deploy:find("ReadAllBytes($_.FullName)", 1, true)
		local removeAt = deploy:find("Remove-Item -LiteralPath $dst -Recurse -Force", 1, true)
		local copyAt = deploy:find("Copy-Item -LiteralPath $src -Destination $dst", 1, true)
		AssertTrue(readAt ~= nil and removeAt ~= nil and copyAt ~= nil, "the keep, remove and copy steps exist")
		AssertTrue(readAt < removeAt and removeAt < copyAt, "keep, then remove, then copy the repo module")
	end)

	Test("Deploy keeps Sync files: a Sync file is kept only when the repo does not ship it, except the real pricebook Lua", function()
		AssertTrue(deploy:find("Test-Path -LiteralPath (Join-Path $src $_.Name) -PathType Leaf", 1, true) ~= nil,
			"a non-Lua Sync file is kept only when the repo module does not ship it")
		AssertTrue(deploy:find("Placeholder overwritten by agio-sync", 1, true) ~= nil,
			"the placeholder stub is not kept (the repo copy is used)")
	end)

	Test("Deploy protects the pricebook folders: Agio_Prices, Agio_Houses, Agio_Realms and Agio_HistoryCopy are deployable modules, as Agio_History is", function()
		local list = deploy:match("%$DeployableModules%s*=%s*@%(([^)]*)%)")
		AssertTrue(list ~= nil, "deploy.ps1 declares $DeployableModules")
		for _, mod in ipairs({ "Agio_Prices", "Agio_History", "Agio_HistoryCopy", "Agio_Houses", "Agio_Realms" }) do
			AssertTrue(list:find("'" .. mod .. "'", 1, true) ~= nil, mod .. " is copied by the dev deploy")
		end
		local release = io.open("../scripts/release-modules.txt", "r")
		AssertTrue(release ~= nil, "the release module list exists")
		local text = release and release:read("*a") or ""
		if release then
			release:close()
		end
		for _, mod in ipairs({ "Agio_Prices", "Agio_History", "Agio_HistoryCopy", "Agio_Houses", "Agio_Realms" }) do
			AssertTrue(text:find("\n" .. mod .. "\n", 1, true) ~= nil, mod .. " is in the release list")
		end
	end)

	Test("Deploy removes the retired modules: the Dashboard (now in the core) and the backup addon", function()
		AssertTrue(deploy:find("'Agio_Dashboard', 'Agio_Backup'", 1, true) ~= nil,
			"Agio_Dashboard and Agio_Backup are in the retired list")
	end)
end
