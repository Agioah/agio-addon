-- Static checks of the development build flag (Agio/DevMode.lua): the repo TOC never lists it (WoW Forever
-- errors on missing TOC entries in player builds), it is never committed (.gitignore), scripts/deploy.ps1 -Dev writes it
-- and injects it right after Core\Strings.lua into the deployed TOC only, mise deploy deploys with -Dev, the release flows and the
-- release ZIP never include it. Read before the sandbox seals io, as the TOC test of tests/run.lua does.
return function(Test, AssertEq, AssertTrue)
	local function ReadFile(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end

	Test("DevMode: the repo TOC lists Core\\Strings.lua and omits DevMode.lua (injected by deploy.ps1 -Dev only)", function()
		local lines = {}
		for line in ReadFile("Agio/Agio.toc"):gmatch("[^\r\n]+") do
			lines[#lines + 1] = line
		end
		local strings, devMode
		for i, line in ipairs(lines) do
			if line == "Core\\Strings.lua" then strings = i end
			if line == "DevMode.lua" then devMode = i end
		end
		AssertTrue(strings ~= nil, "Core\\Strings.lua is listed")
		AssertEq(devMode, nil, "DevMode.lua is not listed in the repo/player TOC")
	end)

	Test("Bindings.xml: the client loads it by itself, so no TOC lists it (listed, the client reads <Binding> as UI XML and logs errors)", function()
		for _, toc in ipairs({ "Agio/Agio.toc" }) do
			for line in ReadFile(toc):gmatch("[^\r\n]+") do
				AssertEq(line:lower():find("bindings.xml", 1, true), nil, toc .. " does not list Bindings.xml")
			end
		end
		AssertTrue(ReadFile("Agio/Bindings.xml"):find('name="AGIO_ITEM_FINDER"', 1, true) ~= nil,
			"Agio/Bindings.xml still declares the item finder binding")
	end)

	Test("DevMode: the flag file is never committed (.gitignore lists it)", function()
		AssertTrue(ReadFile("../.gitignore"):find("Agio/DevMode.lua", 1, true) ~= nil,
			".gitignore lists the development flag")
	end)

	Test("DevMode: scripts/deploy.ps1 -Dev writes Agio.DEV_MODE and injects DevMode.lua into the deployed TOC only", function()
		local deploy = ReadFile("../scripts/deploy.ps1")
		AssertTrue(deploy:find("[switch]$Dev", 1, true) ~= nil, "deploy.ps1 has the -Dev switch")
		AssertTrue(deploy:find("Agio.DEV_MODE = true", 1, true) ~= nil, "the flag is written as Agio.DEV_MODE = true")
		AssertTrue(deploy:find("'Agio\\DevMode.lua'", 1, true) ~= nil, "the flag goes into the deployed Agio folder")
		AssertTrue(deploy:find("'Agio\\Agio.toc'", 1, true) ~= nil, "deploy.ps1 updates the deployed Agio.toc in -Dev mode")
		AssertTrue(deploy:find("Core\\\\Strings\\.lua", 1, true) ~= nil, "DevMode.lua is injected after Core\\Strings.lua")
		AssertTrue(deploy:find("Remove-Item -LiteralPath $DevModeDst -Force", 1, true) ~= nil, "a player deploy removes a stale flag")
	end)

	Test("DevMode: the dev deploy task passes -Dev; the release deploy task deploys a player build", function()
		local mise = ReadFile("../mise.toml")
		local dev = mise:match('%[tasks%.deploy%](.-)\n%[') or ""
		AssertTrue(dev:find("scripts/deploy.ps1 -Dev", 1, true) ~= nil, "mise deploy calls deploy with -Dev")
		local prod = mise:match('%[tasks%."deploy:release"%](.-)\n%[') or ""
		AssertTrue(prod:find("scripts/deploy.ps1", 1, true) ~= nil, "mise deploy:release deploys")
		AssertTrue(prod:find("-Dev", 1, true) == nil, "the release deploy never passes -Dev")
	end)

	Test("DevMode: the manifest Agio Sync checks leaves the flag file out (the viewer edits it after the deploy)", function()
		local manifest = ReadFile("../scripts/write-manifest.ps1")
		AssertTrue(manifest:find("if ($rel -eq 'Agio/DevMode.lua') {", 1, true) ~= nil, "write-manifest.ps1 skips Agio/DevMode.lua")
	end)

	Test("DevMode: the release ZIP excludes DevMode.lua even when it is present in the repo folder", function()
		local zip = ReadFile("../scripts/build-release-zip.ps1")
		AssertTrue(zip:find('"Agio\\DevMode.lua"', 1, true) ~= nil, "the ZIP script names the flag")
		local removeAt = zip:find("Remove-Item -LiteralPath $devModeFile", 1, true)
		local archiveAt = zip:find("Compress-Archive", 1, true)
		AssertTrue(removeAt ~= nil and archiveAt ~= nil and removeAt < archiveAt,
			"the flag is removed from the staging copy before the archive is built")
	end)
end
