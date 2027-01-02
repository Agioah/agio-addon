-- Regression guard: pins the exact set of Agio addon folders, English-only .toc
-- titles, Config module keys, and Config/Dashboard top-level menus so no module,
-- menu, or title change slips in without explicit owner approval.

return function(Test, AssertEq, AssertTrue)
	local EXPECTED_TITLES = {
		Agio = "|cffDCA77FAgio|r",
		Agio_AH = "|cffDCA77FAgio|r Auction House",
		Agio_Accounting = "|cffDCA77FAgio|r Accounting",
		Agio_Deals = "|cffDCA77FAgio|r Deals",
		Agio_Farm = "|cffDCA77FAgio|r Farm",
		Agio_History = "|cffDCA77FAgio|r History",
		Agio_HistoryCopy = "|cffDCA77FAgio|r History Copy",
		Agio_Houses = "|cffDCA77FAgio|r Houses",
		Agio_Realms = "|cffDCA77FAgio|r Realms",
		Agio_Import = "|cffDCA77FAgio|r Import",
		Agio_Mail = "|cffDCA77FAgio|r Mail",
		Agio_Prices = "|cffDCA77FAgio|r Prices",
		Agio_Professions = "|cffDCA77FAgio|r Professions",
		Agio_LiveTests = "|cffDCA77FAgio|r Live Tests",
		Agio_QA = "|cffDCA77FAgio|r QA",
		Agio_Tooltips = "|cffDCA77FAgio|r Tooltips",
	}

	local EXPECTED_CATALOG_KEYS = {
		ah = true,
		tooltips = true,
		mail = true,
		prof = true,
		accounting = true,
		deals = true,
		farm = true,
	}

	local EXPECTED_CONFIG_FIXED_PAGES = {
		top = true,
		modules = true,
		bottom = true,
		ui = true,
		toasts = true,
		game = true,
		data = true,
		about = true,
	}

	local function ReadFile(path)
		local f = io.open(path, "r")
		if not f then
			return nil
		end
		local content = f:read("*a")
		f:close()
		return content
	end

	local function ListAgioFolders()
		local cmd
		if package.config:sub(1, 1) == "\\" then
			cmd = 'dir /b /ad "."'
		else
			cmd = "ls -1d Agio Agio_* 2>/dev/null"
		end
		local p = io.popen(cmd)
		AssertTrue(p ~= nil, "io.popen available to list addon folders")
		local found = {}
		for line in p:lines() do
			local name = line:gsub("^%s+", ""):gsub("%s+$", "")
			if name == "Agio" or name:match("^Agio_") then
				found[name] = true
			end
		end
		p:close()
		return found
	end

	Test("addon_surface_guard: exact Agio* folders and English-only .toc titles", function()
		local folders = ListAgioFolders()
		for folder in pairs(folders) do
			AssertTrue(
				EXPECTED_TITLES[folder] ~= nil,
				"unexpected addon folder (not allowlisted): " .. tostring(folder)
			)
		end
		for folder, expectedTitle in pairs(EXPECTED_TITLES) do
			AssertTrue(folders[folder] == true, "missing expected addon folder: " .. folder)
			local tocPath = folder .. "/" .. folder .. ".toc"
			local raw = ReadFile(tocPath)
			AssertTrue(raw ~= nil, "missing .toc: " .. tocPath)

			local title = nil
			for line in raw:gmatch("[^\r\n]+") do
				AssertTrue(
					not line:match("^##%s*Title%-"),
					"localized Title-* header not allowed in " .. tocPath .. ": " .. line
				)
				local t = line:match("^##%s*Title:%s*(.-)%s*$")
				if t then
					title = t
				end
			end
			AssertEq(expectedTitle, title, "exact English ## Title in " .. tocPath)
		end
	end)

	Test("addon_surface_guard: exact Config module catalog keys", function()
		local catalog = Agio.Modules.Catalog()
		local seen = {}
		for _, entry in ipairs(catalog) do
			AssertTrue(
				EXPECTED_CATALOG_KEYS[entry.key] == true,
				"unexpected module key in Catalog: " .. tostring(entry.key)
			)
			seen[entry.key] = true
		end
		for key in pairs(EXPECTED_CATALOG_KEYS) do
			AssertTrue(seen[key] == true, "missing expected module key in Catalog: " .. key)
		end
	end)

	Test("addon_surface_guard: exact Config fixed pages in ConfigWindow", function()
		local raw = ReadFile("Agio/UI/ConfigWindow.lua")
		AssertTrue(raw ~= nil, "ConfigWindow.lua readable")
		local block = raw:match("local%s+NAV_GROUPS%s*=%s*(%b{})")
		AssertTrue(block ~= nil, "NAV_GROUPS table found in ConfigWindow.lua")
		local seen = {}
		for key in block:gmatch('key%s*=%s*"([%w_]+)"') do
			AssertTrue(
				EXPECTED_CONFIG_FIXED_PAGES[key] == true,
				"unexpected fixed Config page in NAV_GROUPS: " .. key
			)
			seen[key] = true
		end
		for key in pairs(EXPECTED_CONFIG_FIXED_PAGES) do
			AssertTrue(seen[key] == true, "missing expected fixed Config page: " .. key)
		end
	end)
end
