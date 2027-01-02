-- Guard of AGENTS.md, "configuration lives only in the configuration module": a preference is written (Agio.Config.Set) only by
-- the configuration module. The exceptions, all named in AGENTS.md: the Buy header's "Cantidad | Max | Stack" selector writes
-- ahQtyUnit from Agio_AH/UI/BuyView.lua, the Sniper window (Agio_AH/UI/SniperView.lua) writes the five Sniper preferences
-- (the thresholds with Config.Set, the scan selection with Config.ChangeSniperSelection), and Agio_QA (development only)
-- writes its own preferences. The configuration module never writes the Sniper's. Every other
-- write outside the configuration module is a known legacy write, listed in KNOWN_LEGACY with its reason. A new write fails
-- here until it is moved into the configuration module or listed with a reason; a listed write that is gone fails too.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/config_window_writes.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	-- The deployable modules, by their TOC (the QA tester is development only and is not listed).
	local DEPLOYABLE_TOCS = {
		"Agio/Agio.toc",
		"Agio_AH/Agio_AH.toc",
		"Agio_Accounting/Agio_Accounting.toc",
		"Agio_Deals/Agio_Deals.toc",
		"Agio_Farm/Agio_Farm.toc",
		"Agio_History/Agio_History.toc",
		"Agio_HistoryCopy/Agio_HistoryCopy.toc",
		"Agio_Houses/Agio_Houses.toc",
		"Agio_Import/Agio_Import.toc",
		"Agio_Mail/Agio_Mail.toc",
		"Agio_Prices/Agio_Prices.toc",
		"Agio_Professions/Agio_Professions.toc",
		"Agio_Realms/Agio_Realms.toc",
		"Agio_Tooltips/Agio_Tooltips.toc",
	}

	-- The configuration module: its window, its pages and the store. Paths are relative to .
	local CONFIG_FILES = {
		["Agio/Core/Config.lua"] = true,
		["Agio/UI/ConfigWindow.lua"] = true,
	}
	local CONFIG_PREFIXES = { "Agio/UI/Config/", "Agio_QA/" }
	-- The configuration pages the modules own (configPage.build, Core/Modules.lua): each is built only by the configuration
	-- window, with its ctx, and writes the preferences it edits the way the window's own pages do. Listed by name, so a new
	-- module page is added here on purpose.
	local CONFIG_PAGE_FILES = {
		["Agio_Accounting/UI/ConfigAccounting.lua"] = true,
		["Agio_Farm/UI/ConfigFarmPage.lua"] = true,
		["Agio_Deals/UI/ConfigDealsPage.lua"] = true,
		["Agio_Professions/UI/ConfigProfessionsPage.lua"] = true,
	}

	-- The one outside writer of a preference: the Buy view's selector, and only for ahQtyUnit.
	local BUY_VIEW = "Agio_AH/UI/BuyView.lua"
	local BUY_VIEW_KEY = '"ahQtyUnit"'

	-- Legacy writes outside the configuration module, each with its reason. Remove an entry when its write is moved.
	local KNOWN_LEGACY = {
		["Agio/UI/MinimapButton.lua"] = "the minimap drag writes minimapAngle, a window state key, not a preference",
		["Agio_Professions/Core/HubSettings.lua"] = "the Hub's preference rows write through an alias (cfg.Set of Agio.Config); the favorite and ignored state maps are written the same way (state, not preferences)",
	}

	-- The first-run welcome (Agio/UI/Welcome.lua): an onboarding window that applies its choices at once with the keys of the
	-- settings (owner's spec). Its helper passes the key through a variable, so the exception is by file, not by key.
	local WELCOME_FILE = "Agio/UI/Welcome.lua"

	-- The Sniper window: the exception of AGENTS.md. It writes the Sniper's thresholds through Config.Set (by their keys) and its
	-- scan selection through Config.ChangeSniperSelection, and nothing else. The configuration window does not show them.
	local SNIPER_VIEW = "Agio_AH/UI/SniperView.lua"
	local SNIPER_THRESHOLD_KEYS = { "sniperMaxPct", "sniperMaxCrowdLots" }
	local SNIPER_SELECTION_KEYS = { "sniperCategories", "sniperBisClasses", "sniperSubCategories" }

	-- A call that writes a preference: Agio.Config.Set(...), Config.Set(...) or the alias cfg.Set(...), or the Sniper's selection
	-- write Config.ChangeSniperSelection(...).
	local WRITE_PATTERNS = { "[Cc]onfig%.Set%s*%(", "[Cc]fg%.Set%s*%(", "[Cc]onfig%.ChangeSniperSelection%s*%(" }

	local function Read(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- The Lua files a TOC lists, as paths relative to .
	local function ListedFiles(tocPath)
		local dir = tocPath:match("^(.-)/[^/]+$")
		local toc = Read(tocPath)
		local files = {}
		for entry in toc:gmatch("[^\r\n]+") do
			entry = entry:gsub("^%s+", ""):gsub("%s+$", "")
			if entry:match("%.lua$") then
				local path = dir .. "/" .. entry:gsub("\\", "/")
				files[#files + 1] = path
			end
		end
		return files
	end

	local function RelativeToAddon(path)
		return (path:gsub("^Add%-on/", ""))
	end

	local function IsConfigModule(rel)
		if CONFIG_FILES[rel] or CONFIG_PAGE_FILES[rel] then
			return true
		end
		for _, prefix in ipairs(CONFIG_PREFIXES) do
			if rel:sub(1, #prefix) == prefix then
				return true
			end
		end
		return false
	end

	-- The write calls of a source: { line = number, text = the line } for every code line (comments are not writes).
	local function WriteLines(src)
		local out = {}
		local n = 0
		for line in (src .. "\n"):gmatch("(.-)\r?\n") do
			n = n + 1
			local code = line:gsub("^%s+", "")
			if code:sub(1, 2) ~= "--" then
				for _, pattern in ipairs(WRITE_PATTERNS) do
					if line:find(pattern) then
						out[#out + 1] = { line = n, text = line }
						break
					end
				end
			end
		end
		return out
	end

	-- Whether a write line of the Sniper window is one of its five preferences: a threshold by its key, or the selection.
	local function IsSniperWrite(text)
		if text:find("Config.ChangeSniperSelection(", 1, true) then
			return true
		end
		for _, key in ipairs(SNIPER_THRESHOLD_KEYS) do
			if text:find('Config.Set("' .. key .. '"', 1, true) then
				return true
			end
		end
		return false
	end

	Test("Config writes: only the configuration module writes preferences; BuyView writes ahQtyUnit only; SniperView writes the Sniper's five only; KNOWN_LEGACY lists the rest", function()
		local scanned, buyViewWrites, welcomeWrites, sniperWrites = 0, 0, 0, 0
		local violations, legacyHit = {}, {}
		local seen = {}
		for _, tocPath in ipairs(DEPLOYABLE_TOCS) do
			for _, path in ipairs(ListedFiles(tocPath)) do
				if not seen[path] then
					seen[path] = true
					scanned = scanned + 1
					local rel = RelativeToAddon(path)
					for _, write in ipairs(WriteLines(Read(path))) do
						local where = rel .. ":" .. write.line
						if IsConfigModule(rel) then
							-- the configuration module writes what it edits, never the Sniper's (its window does not show them)
							if IsSniperWrite(write.text) and rel ~= "Agio/Core/Config.lua" then
								violations[#violations + 1] = where .. " writes a Sniper preference: the configuration window does not show them"
							end
						elseif rel == SNIPER_VIEW then
							if IsSniperWrite(write.text) then
								sniperWrites = sniperWrites + 1
							else
								violations[#violations + 1] = where .. " writes a preference other than the Sniper's five"
							end
						elseif rel == BUY_VIEW then
							if write.text:find(BUY_VIEW_KEY, 1, true) then
								buyViewWrites = buyViewWrites + 1
							else
								violations[#violations + 1] = where .. " writes a preference other than ahQtyUnit"
							end
						elseif rel == WELCOME_FILE then
							welcomeWrites = welcomeWrites + 1
						elseif KNOWN_LEGACY[rel] then
							legacyHit[rel] = true
						else
							violations[#violations + 1] = where .. " writes a preference outside the configuration module"
						end
					end
				end
			end
		end
		AssertTrue(scanned > 0, "the deployable TOCs list Lua files")
		AssertEq(#violations, 0, "preference writes outside the configuration module: " .. table.concat(violations, "; "))
		AssertTrue(buyViewWrites >= 1, "the Buy header's selector is the writer of ahQtyUnit (Agio_AH/UI/BuyView.lua)")
		AssertTrue(sniperWrites >= 3, "the Sniper window is the writer of the Sniper's preferences (Agio_AH/UI/SniperView.lua)")
		local viewFile = assert(io.open(SNIPER_VIEW, "r"), "cannot open " .. SNIPER_VIEW)
		local viewSrc = viewFile:read("*a")
		viewFile:close()
		for _, key in ipairs(SNIPER_THRESHOLD_KEYS) do
			AssertTrue(viewSrc:find('Config.Set("' .. key .. '"', 1, true) ~= nil, "the Sniper window writes " .. key)
		end
		AssertTrue(viewSrc:find("Config.ChangeSniperSelection(", 1, true) ~= nil, "the Sniper window writes the scan selection through Config.ChangeSniperSelection")
		AssertTrue(welcomeWrites >= 1, "the first-run welcome writes its choices (remove WELCOME_FILE when it stops writing)")
		for rel in pairs(KNOWN_LEGACY) do
			AssertTrue(legacyHit[rel] == true, "KNOWN_LEGACY lists " .. rel .. " but it no longer writes a preference: remove the entry")
		end
	end)

	Test("Config writes: the Sniper's writes are recognised by their keys, and any other key is refused", function()
		AssertTrue(IsSniperWrite('Agio.Config.Set("sniperMaxPct", id)'), "a threshold write is the Sniper's")
		AssertTrue(IsSniperWrite("Agio.Config.ChangeSniperSelection(change)"), "the selection write is the Sniper's")
		AssertEq(IsSniperWrite('Agio.Config.Set("ahQtyUnit", key)'), false, "the Buy selector's key is not the Sniper's")
		AssertEq(IsSniperWrite('Agio.Config.Set("uiAccent", v)'), false, "a key outside the Sniper's five is not the Sniper's write")
	end)

	Test("Config writes: the guard recognises the alias write and skips comments", function()
		local sample = table.concat({
			"-- Agio.Config.Set(\"x\", 1) in a comment is not a write",
			"local cfg = Config()",
			"cfg.Set(row.key, value == true)",
			"Agio.Config.Set(\"ahQtyUnit\", key)",
		}, "\n")
		local writes = WriteLines(sample)
		AssertEq(#writes, 2, "the alias and the direct write are both found, the comment is not")
		AssertEq(writes[1].line, 3, "the alias write is on its line")
		AssertEq(writes[2].line, 4, "the direct write is on its line")
	end)
end
