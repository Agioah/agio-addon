-- Offline tests for Agio_LiveTests (development-only live test runner, issue #263).
-- Verifies release/deploy barriers, decoupling from production, forbidden client APIs,
-- 6-hex code uniqueness and revision digests, AgioLiveTestsDB shape and retention,
-- Agio.db copy/restore safety, and every check against current code, broken copies,
-- and an older Agio without PrebuiltLists.WouldLoseChanges.

return function(Test, AssertEq, AssertTrue)
	local LT_DIR = "Agio_LiveTests"

	local function ReadText(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end

	local function ParseTocLuaFiles(tocPath)
		local files = {}
		for line in ReadText(tocPath):gmatch("[^\r\n]+") do
			local entry = line:gsub("^%s+", ""):gsub("%s+$", "")
			if entry ~= "" and entry:sub(1, 1) ~= "#" and entry:match("%.lua$") then
				files[#files + 1] = LT_DIR .. "/" .. entry:gsub("\\", "/")
			end
		end
		return files
	end

	local LT_FILES = ParseTocLuaFiles(LT_DIR .. "/Agio_LiveTests.toc")

	local function LoadLiveTests(agioGlobal, agioDBGlobal)
		local ns = {}
		local savedAgio = _G.Agio
		local savedAgioDB = _G.AgioDB
		local savedLTDB = _G.AgioLiveTestsDB
		local savedLT = _G.AgioLiveTests
		local savedCombat = _G.InCombatLockdown
		_G.Agio = agioGlobal
		_G.AgioDB = agioDBGlobal
		_G.AgioLiveTestsDB = nil
		_G.InCombatLockdown = function()
			return false
		end
		for i = 1, #LT_FILES do
			local chunk = assert(loadfile(LT_FILES[i]))
			chunk(LT_DIR, ns)
		end
		return ns, function()
			_G.Agio = savedAgio
			_G.AgioDB = savedAgioDB
			_G.AgioLiveTestsDB = savedLTDB
			_G.AgioLiveTests = savedLT
			_G.InCombatLockdown = savedCombat
		end
	end

	-- ---------------------------------------------------------------------------
	-- 1. Release and deploy barriers
	-- ---------------------------------------------------------------------------

	Test("live_tests: excluded from release list, release-modules.ps1, release ZIP, zip-smoke and texts", function()
		local modules = ReadText("../scripts/release-modules.txt")
		AssertTrue(modules:find("Agio_LiveTests", 1, true) == nil, "release-modules.txt must not list Agio_LiveTests")

		local modPs1 = ReadText("../scripts/release-modules.ps1")
		AssertTrue(modPs1:find("Agio_LiveTests", 1, true) ~= nil, "release-modules.ps1 must reject Agio_LiveTests")

		local zipPs1 = ReadText("../scripts/build-release-zip.ps1")
		local exclBlock = zipPs1:match("%$ExcludedModules = @%((.-)%)") or ""
		AssertTrue(exclBlock:find('"Agio_LiveTests"', 1, true) ~= nil, "build-release-zip.ps1 must exclude Agio_LiveTests")

		local zipSmoke = ReadText("../scripts/zip-smoke.mjs")
		AssertTrue(zipSmoke:find("Agio_LiveTests/", 1, true) ~= nil, "zip-smoke.mjs must forbid Agio_LiveTests/ in ZIP")
		AssertTrue(zipSmoke:find('"Agio_LiveTests"', 1, true) ~= nil, "zip-smoke.mjs must reject Agio_LiveTests in list")

		local checkLua = ReadText("../scripts/check.lua")
		AssertTrue(checkLua:find('"Agio_LiveTests/Agio_LiveTests.toc"', 1, true) ~= nil, "check.lua must syntax-check Agio_LiveTests")

		local collect = ReadText("../scripts/texts/collect.lua")
		AssertTrue(collect:find("Agio_LiveTests = true", 1, true) ~= nil, "texts/collect.lua must exclude Agio_LiveTests")
	end)

	Test("live_tests: deploy.ps1 installs with -Dev and never removes it on plain deploy", function()
		local deploy = ReadText("../scripts/deploy.ps1")
		AssertTrue(deploy:find("$KeepDevModules = @('Agio_LiveTests')", 1, true) ~= nil,
			"deploy.ps1 must declare KeepDevModules")
		AssertTrue(deploy:find("$Wanted = @($DeployableModules + $DevOnlyModules) + $KeepDevModules", 1, true) ~= nil,
			"deploy.ps1 -Dev must install KeepDevModules")
		local removeLoop = deploy:match("foreach %(%$mod in @%(%$DeployableModules %+ %$DevOnlyModules%)%)")
		AssertTrue(removeLoop ~= nil, "plain deploy removal loop must not include KeepDevModules")
	end)

	-- ---------------------------------------------------------------------------
	-- 2. Decoupling: no production module or Agio_QA names it, no "qa" command in release
	-- ---------------------------------------------------------------------------

	Test("live_tests: no other addon module names Agio_LiveTests, AgioLiveTestsDB or registers qa command", function()
		local pipe = assert(io.popen('git ls-files --cached --others --exclude-standard -- "Agio*/*" 2>&1'), "git needed")
		local offenders = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			local inLT = path:sub(1, #LT_DIR + 1) == LT_DIR .. "/"
			if not inLT and (path:match("%.lua$") or path:match("%.toc$")) then
				local fh = io.open(path, "rb")
				if fh then
					local text = fh:read("*a")
					fh:close()
					if text:find("Agio_LiveTests", 1, true) or text:find("AgioLiveTestsDB", 1, true) then
						offenders[#offenders + 1] = path
					end
					if text:find('RegisterSlashCommand%(%s*"qa"', 1) then
						offenders[#offenders + 1] = path .. " (registers qa command)"
					end
				end
			end
		end
		pipe:close()
		AssertEq(#offenders, 0, "other modules referencing Agio_LiveTests or qa command: " .. table.concat(offenders, ", "))
	end)

	-- ---------------------------------------------------------------------------
	-- 3. Forbidden client write APIs and Lua 5.1 discipline
	-- ---------------------------------------------------------------------------

	Test("live_tests: addon never calls buy, bid, post, cancel, mail, sell, disenchant, delete or equip client APIs", function()
		local forbidden = {
			"PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PlaceAuctionBid",
			"PostCommodity", "PostItem", "ConfirmPostCommodity", "ConfirmPostItem", "PostAuction",
			"CancelAuction", "CancelSell",
			"SendMail", "TakeInboxItem", "TakeInboxMoney", "DeleteInboxItem", "ReturnInboxItem",
			"UseContainerItem", "PickupContainerItem", "DeleteCursorItem",
			"EquipItemByName", "EquipPendingItem",
			"CastSpellByName", "CastSpellByID",
		}
		local forbiddenLua = {
			"%f[%w_]os%.", "%f[%w_]io%.", "%f[%w_]require%(", "%f[%w_]package%.", "%f[%w_]dofile%(", "%f[%w_]loadfile%(",
		}
		for _, path in ipairs(LT_FILES) do
			local text = ReadText(path)
			local isRecorder = path == LT_DIR .. "/Core/Recorder.lua"
			for _, fnName in ipairs(forbidden) do
				if isRecorder then
					-- Recorder only registers passive hooksecurefunc names; it must never call them.
					AssertTrue(text:find("%f[%w_]" .. fnName .. "%s*%(") == nil,
						path .. " must not call forbidden client function " .. fnName)
					AssertTrue(text:find("%." .. fnName .. "%f[^%w_]") == nil,
						path .. " must not access forbidden client function directly: " .. fnName)
				else
					AssertTrue(text:find("%f[%w_]" .. fnName .. "%f[^%w_]") == nil,
						path .. " must not reference forbidden client function " .. fnName)
				end
			end
			for _, pat in ipairs(forbiddenLua) do
				AssertTrue(text:find(pat) == nil,
					path .. " must not use non-client Lua API matching " .. pat)
			end
			AssertTrue(text:find("%f[%w_]goto%f[^%w_]") == nil, path .. " must not use goto")
			AssertTrue(text:find("%f[%w_]print%(") == nil, path .. " must not call print()")
		end
	end)

	-- ---------------------------------------------------------------------------
	-- 4. Codes, revisions, digests, mismatch & old-code hints
	-- ---------------------------------------------------------------------------

	Test("live_tests: all checks and groups have unique 6-hex codes matching pinned revision digests", function()
		local expected = {
			["lists-untouched"] = { rev = 1, digest = "lists-untouched-v1:copy-tick-load-no-confirm-equal" },
			["lists-changed"] = { rev = 1, digest = "lists-changed-v1:copy-3lists-only-changed-named-cancel-equal" },
			["config-memory"] = { rev = 1, digest = "config-memory-v1:10-rounds-ignore-2-limit-64kb-max-frame" },
			["scan-close-waiting"] = { rev = 1, digest = "scan-close-waiting-v1:close-before-list-cooldown-from-start" },
			["scan-close-arriving"] = { rev = 1, digest = "scan-close-arriving-v1:close-on-rows-not-complete-keep-date" },
			["browse-speed"] = { rev = 1, digest = "browse-speed-v1:empty-vs-categories-alternate-5min-cap" },
			["flow-search-text"] = { rev = 1, digest = "flow-search-text-v1:browse-match-client" },
			["flow-multi-search"] = { rev = 1, digest = "flow-multi-search-v1:keys-none-absent" },
			["flow-category-pages"] = { rev = 1, digest = "flow-category-pages-v1:page1-more-no-lost-doubled" },
			["flow-offers-order"] = { rev = 1, digest = "flow-offers-order-v1:offers-match-sort-reverses" },
			["flow-refresh"] = { rev = 1, digest = "flow-refresh-v1:refresh-answer-gate-free" },
			["flow-sell-read"] = { rev = 1, digest = "flow-sell-read-v1:bag-item-cheapest-unit" },
			["flow-my-auctions"] = { rev = 1, digest = "flow-my-auctions-v1:owned-match-client" },
			["flow-sniper"] = { rev = 1, digest = "flow-sniper-v1:sniper-30sec-stop-followup" },
			["flow-cleanup"] = { rev = 1, digest = "flow-cleanup-v1:no-request-or-wait-open" },
		}
		local ns, restore = LoadLiveTests({ RegisterSlashCommand = function() return true end }, {})
		local seenCodes = {}
		local checks = ns.Registry.Checks()
		AssertEq(#checks, 15, "15 checks registered")
		for i = 1, #checks do
			local c = checks[i]
			AssertTrue(c.code:match("^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$") ~= nil,
				"check code must be 6 hex chars: " .. c.name .. "=" .. c.code)
			AssertTrue(seenCodes[c.code] == nil, "duplicate code: " .. c.code)
			seenCodes[c.code] = c.name
			local exp = expected[c.name]
			AssertTrue(exp ~= nil, "pinned entry exists for " .. c.name)
			if exp then
				AssertEq(c.revision, exp.rev, "revision pinned for " .. c.name)
				AssertEq(c.digest, exp.digest, "digest pinned for " .. c.name)
			end
		end
		local groups = ns.Registry.Groups()
		AssertTrue(#groups >= 2, "at least lists and scan groups registered")
		for i = 1, #groups do
			local g = groups[i]
			AssertTrue(g.code:match("^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$") ~= nil,
				"group code must be 6 hex chars: " .. g.name .. "=" .. g.code)
			AssertTrue(seenCodes[g.code] == nil, "duplicate group code: " .. g.code)
			seenCodes[g.code] = g.name
		end

		-- Mismatched name:code refuses and runs nothing.
		local mismatchOut = ns.Runner.HandleCommand("lists-untouched:000000")
		AssertTrue(mismatchOut:find("do not match", 1, true) ~= nil or mismatchOut:find("no coinciden", 1, true) ~= nil,
			"mismatch message shown")
		AssertEq(#ns.Store.GetRuns(), 0, "mismatch runs nothing")

		-- Old code (simulated revision bump) hints the new code.
		local oldCode = ns.Safety.CodeFor("demo-check", 1)
		ns.Registry.RegisterCheck({
			name = "demo-check",
			revision = 2,
			digest = "demo-v2",
			group = "demo",
			descKey = "demo",
			run = function() return { status = "pass", reason = "ok" } end,
		})
		local oldOut = ns.Runner.HandleCommand(oldCode)
		AssertTrue(oldOut:find(ns.Safety.CodeFor("demo-check", 2), 1, true) ~= nil,
			"old code shows new code hint")

		-- Old commands (all, report, record, stop) answer as unknown code with the two forms.
		for _, oldCmd in ipairs({ "all", "report", "record", "stop" }) do
			local out = ns.Runner.HandleCommand(oldCmd)
			AssertTrue(out:find("/ag qa", 1, true) ~= nil and (out:find("<code>", 1, true) ~= nil or out:find("<código>", 1, true) ~= nil),
				"removed command " .. oldCmd .. " reports unknown code with the two forms")
		end
		restore()
	end)

	-- ---------------------------------------------------------------------------
	-- 5. Store retention (last 20 runs) and clean shape
	-- ---------------------------------------------------------------------------

	Test("live_tests: AgioLiveTestsDB keeps last 20 runs with required fields and no personal data", function()
		local ns, restore = LoadLiveTests({
			VERSION = "0.19.0",
			RegisterSlashCommand = function() return true end,
		}, {})
		for i = 1, 25 do
			ns.Store.SaveRun({
				date = "2026-12-30 00:00:" .. string.format("%02d", i),
				agioVersion = "0.19.0",
				clientBuild = "71037",
				fingerprintOk = true,
				results = {
					{ name = "lists-untouched", code = "abcdef", revision = 1, status = "pass", reason = "ok", numbers = { n = i } },
				},
			})
		end
		local runs = ns.Store.GetRuns()
		AssertEq(#runs, 20, "retains exactly last 20 runs")
		AssertEq(runs[1].results[1].numbers.n, 6, "oldest kept run is #6")
		AssertEq(runs[20].results[1].numbers.n, 25, "newest kept run is #25")
		AssertEq(runs[20].agioVersion, "0.19.0", "agioVersion stored")
		AssertEq(runs[20].clientBuild, "71037", "clientBuild stored")
		AssertEq(runs[20].results[1].code, "abcdef", "code stored")
		AssertEq(runs[20].results[1].revision, 1, "revision stored")
		AssertTrue(runs[20].character == nil and runs[20].realm == nil and runs[20].account == nil, "no personal fields")
		restore()
	end)

	-- ---------------------------------------------------------------------------
	-- 6. Safety: Agio.db copy/restore, fingerprint fail, combat refusal
	-- ---------------------------------------------------------------------------

	Test("live_tests: WithCopiedDB restores Agio.db on pass and error, and detects AgioDB mutation", function()
		local realDB = { shoppingLists = { { id = "preset:a", items = { { id = 1 } } } }, untouched = 42 }
		local fakeAgio = { db = realDB, RegisterSlashCommand = function() return true end }
		local ns, restore = LoadLiveTests(fakeAgio, realDB)

		-- Normal mutation stays inside copy.
		local ok, res, fpOk = ns.Safety.WithCopiedDB(function(copy)
			copy.shoppingLists[1].items[#copy.shoppingLists[1].items + 1] = { id = 999 }
			return { status = "pass" }
		end)
		AssertTrue(ok and fpOk, "copy mutation keeps fingerprint ok")
		AssertEq(fakeAgio.db, realDB, "Agio.db restored")
		AssertEq(#realDB.shoppingLists[1].items, 1, "real AgioDB untouched")
		AssertEq(res.status, "pass", "result returned")

		-- Error inside check still restores Agio.db.
		local okErr, _, fpOkErr = ns.Safety.WithCopiedDB(function(copy)
			copy.untouched = 99
			error("boom")
		end)
		AssertEq(okErr, false, "error caught by xpcall")
		AssertTrue(fpOkErr, "fingerprint still ok after error")
		AssertEq(fakeAgio.db, realDB, "Agio.db restored after error")
		AssertEq(realDB.untouched, 42, "real AgioDB value unchanged")

		-- Direct mutation of global AgioDB fails fingerprint check.
		local _, _, fpBad = ns.Safety.WithCopiedDB(function()
			_G.AgioDB.untouched = 777
			return { status = "pass" }
		end)
		AssertEq(fpBad, false, "direct AgioDB write triggers fingerprint fail")

		-- Combat blocks run.
		_G.InCombatLockdown = function() return true end
		local combatOut = ns.Runner.HandleCommand("")
		AssertTrue(combatOut:lower():find("combat", 1, true) ~= nil, "combat refuses run")
		restore()
	end)

	-- ---------------------------------------------------------------------------
	-- 7. The list and memory checks over the REAL settings window (C-1, C-2, C-3, C-6 to C-9)
	-- ---------------------------------------------------------------------------

	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()
	local STATE = { "shoppingLists", "shoppingListPresets", "windowLayout", "uiLanguage" }

	-- The frames the addon creates after the window is built, to deliver frames and events to a waiting check.
	local function RecordFrames()
		local frames = {}
		local make = _G.CreateFrame
		_G.CreateFrame = function(...)
			local f = make(...)
			frames[#frames + 1] = f
			return f
		end
		return frames
	end

	local function Pump(frames, seconds)
		for i = 1, #frames do
			local onUpdate = frames[i]:GetScript("OnUpdate")
			if onUpdate then
				onUpdate(frames[i], seconds or 0.05)
			end
		end
	end

	local function Fire(frames, event, ...)
		for i = 1, #frames do
			local f = frames[i]
			local onEvent = f:GetScript("OnEvent")
			if onEvent and f.__events and f.__events[event] then
				onEvent(f, event, ...)
			end
		end
	end

	-- fn(env) with the real Agio, the real window and the live tests loaded over the player's own lists: Favorites, a list
	-- of theirs and a changed ready-made list with a price alert. Ends by checking that those lists are the same, that no
	-- question is left and that Agio.db is the player's table.
	local function WithWindow(fn)
		local Agio = _G.Agio
		if not Agio.db then Agio.Config.Init() end
		local Model = Agio.MODULES.BuyLists
		local Prebuilt = Agio.PrebuiltLists
		local saved = {}
		for _, key in ipairs(STATE) do saved[key] = Agio.db[key] end
		local realNotify, realWouldLose, realFind, realReset = Agio.Kit.Notify, Prebuilt.WouldLoseChanges, Prebuilt.FindList, Prebuilt.Reset
		local realEmit = Agio.Events.Emit
		local restore
		local ok, err = pcall(function()
			Agio.db.shoppingLists = {}
			Agio.db.shoppingListPresets = nil
			Agio.db.uiLanguage = "es"
			Agio.db.windowLayout = {}
			local own = Model.CreateList("Mis pociones")
			Model.AddItem(own, 929)
			Prebuilt.ApplySelection(Agio.db, { dungeon_healer = true })
			local healer = Prebuilt.FindList(Agio.db, "dungeon_healer")
			Model.AddItem(healer, 2592)
			assert(Model.SetItemAlert(healer, 2592, 5000), "the alert is set")
			Agio.Events.Emit("AH_LISTS_CHANGED")

			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail", "ConfigUI", "ConfigData", "ConfigGame", "ConfigAbout" }) do
				assert(loadfile("Agio/UI/Config/" .. file .. ".lua"))()
			end
			assert(loadfile("Agio_Accounting/UI/ConfigAccounting.lua"))()
			assert(loadfile("Agio_Professions/UI/ConfigProfessionsPage.lua"))()
			assert(loadfile("Agio_Deals/UI/ConfigDealsPage.lua"))()
			assert(loadfile("Agio_Farm/UI/ConfigFarmPage.lua"))()
			assert(loadfile("Agio/UI/ConfigWindow.lua"))()
			Stub.InstallClient()
			Stub.Reset()
			Stub.ClientRegions(true)
			Agio.Kit.Notify = function() end
			local frames = RecordFrames()
			local ns
			ns, restore = LoadLiveTests(Agio, Agio.db)
			local db = Agio.db
			local before = ns.Safety.DeepCopy({ db.shoppingLists, db.shoppingListPresets })
			fn({ Agio = Agio, ns = ns, frames = frames, db = db })
			AssertTrue(Agio.db == db, "Agio.db is the player's table again")
			AssertTrue(ns.Safety.DeepEqual(before, { db.shoppingLists, db.shoppingListPresets }), "the player's lists are the same")
			AssertTrue(ns.ConfigProbe.Question() == nil, "no question is left open")
			AssertTrue(not ns.Runner.IsRunning(), "no run is left waiting")
		end)
		Agio.Kit.Notify, Prebuilt.WouldLoseChanges, Prebuilt.FindList, Prebuilt.Reset = realNotify, realWouldLose, realFind, realReset
		Agio.Events.Emit = realEmit
		local frame = Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.GetFrame()
		if frame then frame:Hide() end
		if restore then restore() end
		Agio.moduleSlashCommands.qa = nil
		Stub.RestoreGlobals()
		Stub.Reset()
		for _, key in ipairs(STATE) do Agio.db[key] = saved[key] end
		Agio.Events.Emit("AH_LISTS_CHANGED")
		if not ok then error(err, 0) end
	end

	local function Run(env, target)
		local _, saved = env.ns.Runner.RunChecks(env.ns.Registry.Resolve(target))
		AssertTrue(saved ~= nil, "the run ends at once")
		return saved.results[1], saved
	end

	-- Puts another script on a control of the built window (the window keeps its controls between opens).
	local function Break(env, find, script)
		AssertTrue(env.ns.ConfigProbe.Open(), "the page opens")
		local control = find()
		AssertTrue(control ~= nil, "control found")
		control:SetScript("OnClick", script)
		env.ns.ConfigProbe.Close()
		return control
	end

	Test("live_tests: the list checks pass over the real settings window and leave the player's lists (C-1, C-2)", function()
		WithWindow(function(env)
			local _, saved = Run(env, "lists")
			AssertEq(saved.results[1].status, "pass", "lists-untouched: " .. saved.results[1].reason)
			AssertEq(saved.results[2].status, "pass", "lists-changed: " .. saved.results[2].reason)
			AssertTrue(saved.results[2].numbers.namesChanged and saved.results[2].numbers.cancelled, "named and cancelled")
			AssertTrue(saved.fingerprintOk, "fingerprint intact")
		end)
	end)

	Test("live_tests: the list checks pass when the settings were left open with the list ticked (C-3)", function()
		WithWindow(function(env)
			AssertTrue(env.ns.ConfigProbe.Open(), "open")
			env.ns.ConfigProbe.Click(env.ns.ConfigProbe.Find("raid_consumes"))
			local res = Run(env, "lists-untouched")
			AssertEq(res.status, "pass", res.reason)
		end)
	end)

	Test("live_tests: lists-untouched fails when nothing loads, asks, changes the list or the button is off (C-3)", function()
		WithWindow(function(env)
			local Probe, Prebuilt = env.ns.ConfigProbe, env.Agio.PrebuiltLists
			local real
			local button = Break(env, function()
				local w = Probe.Find("load")
				real = w:GetScript("OnClick")
				return w
			end, function() end)
			local res = Run(env, "lists-untouched")
			AssertEq(res.status, "fail", "a button that does nothing")
			AssertEq(res.numbers.loaded, false, "nothing loaded")
			-- The real script again: only the disabled state stands between the check and a load.
			button:SetScript("OnClick", real)
			button.IsEnabled = function() return false end
			AssertEq(Run(env, "lists-untouched").status, "fail", "a disabled button")
			AssertEq(Run(env, "lists-changed").status, "fail", "a disabled button for the changed lists too")
			button.IsEnabled = nil
		end)
		WithWindow(function(env)
			env.Agio.PrebuiltLists.WouldLoseChanges = function() return true end
			local res = Run(env, "lists-untouched")
			AssertEq(res.status, "fail", "a question for an untouched list")
			AssertEq(res.numbers.confirmShown, true, "it saw the question")
		end)
		WithWindow(function(env)
			local Prebuilt = env.Agio.PrebuiltLists
			local realReset = Prebuilt.Reset
			Prebuilt.Reset = function(store, key)
				local done = realReset(store, key)
				local list = Prebuilt.FindList(store, key)
				list.items[#list.items + 1] = { id = 4306 }
				return done
			end
			local res = Run(env, "lists-untouched")
			AssertEq(res.status, "fail", "a load that changes the list")
			AssertEq(res.numbers.listEqual, false, "it saw the difference")
		end)
	end)

	Test("live_tests: lists-changed fails on no question, on naming others and on naming a missing list (C-9)", function()
		WithWindow(function(env)
			env.Agio.PrebuiltLists.WouldLoseChanges = function() return false end
			local res = Run(env, "lists-changed")
			AssertEq(res.status, "fail", "no question for a changed list")
			AssertEq(res.numbers.confirmShown, false, "none seen")
		end)
		WithWindow(function(env)
			env.Agio.PrebuiltLists.WouldLoseChanges = function() return true end
			local res = Run(env, "lists-changed")
			AssertEq(res.status, "fail", "an untouched list is named")
			AssertEq(res.numbers.namesUntouched, true, "seen")
		end)
		WithWindow(function(env)
			local Prebuilt = env.Agio.PrebuiltLists
			local realFind, realWouldLose = Prebuilt.FindList, Prebuilt.WouldLoseChanges
			-- The third list of the catalogue is missing; a broken window names it with its translated name.
			local missing = Prebuilt.Catalog()[3]
			local name = env.Agio.Strings.T("welcome", missing.nameKey)
			Prebuilt.FindList = function(store, key)
				return realFind(store, key) or (key == missing.key and { name = name, items = {} }) or nil
			end
			Prebuilt.WouldLoseChanges = function(store, key)
				return key == missing.key or realWouldLose(store, key)
			end
			local res = Run(env, "lists-changed")
			AssertEq(res.status, "fail", "a missing list is named")
			AssertEq(res.numbers.namesMissing, true, "seen by its translated name")
		end)
	end)

	Test("live_tests: lists-changed never leaves the question open, whatever Cancel does (C-1)", function()
		WithWindow(function(env)
			local Probe = env.ns.ConfigProbe
			AssertTrue(Probe.Open(), "open")
			Probe.Click(Probe.Find("dungeon_healer"))
			Probe.Click(Probe.Find("load"))
			local cancel = Probe.Question()
			AssertTrue(cancel ~= nil, "the question of the real window is found by its mark")
			local realCancel = cancel:GetScript("OnClick")
			Probe.Click(cancel)
			-- Cancel does nothing: the check says so and the question does not survive it.
			cancel:SetScript("OnClick", function() end)
			local res = Run(env, "lists-changed")
			AssertEq(res.status, "fail", "a question left open")
			AssertEq(res.reason, env.ns.Strings.T("question_left"), "said as such")
			AssertTrue(Probe.Question() == nil, "cancelled")
			-- Cancel accepts instead: the lists of the copy change.
			cancel:SetScript("OnClick", function()
				local _, ok = Probe.Question()
				ok:GetScript("OnClick")(ok)
			end)
			res = Run(env, "lists-changed")
			AssertEq(res.status, "fail", "a cancel that resets")
			AssertEq(res.numbers.listsEqual, false, "seen")
			cancel:SetScript("OnClick", realCancel)
		end)
	end)

	Test("live_tests: an error with the question open still closes it before the player's data returns (C-1)", function()
		WithWindow(function(env)
			local Probe = env.ns.ConfigProbe
			local ok, _, _, _, _, asked = env.ns.Safety.WithCopiedDB(function()
				Probe.Open()
				Probe.Click(Probe.Find("dungeon_healer"))
				Probe.Click(Probe.Find("load"))
				error("boom")
			end)
			AssertEq(ok, false, "the error is caught")
			AssertEq(asked, true, "the question was seen")
		end)
	end)

	Test("live_tests: after a list check the alerts and windows read the player's lists again (C-6, C-7)", function()
		WithWindow(function(env)
			local Alerts = env.Agio.MODULES.BuyAlerts
			AssertTrue(Alerts.HasAlerts(), "alert set before the run")
			local realEmit, lastDB = env.Agio.Events.Emit, nil
			env.Agio.Events.Emit = function(name, ...)
				if name == "AH_LISTS_CHANGED" then lastDB = env.Agio.db end
				return realEmit(name, ...)
			end
			Run(env, "lists")
			AssertTrue(lastDB == env.db, "the last announcement is over the player's data")
			AssertTrue(Alerts.HasAlerts(), "the alerts are still live")
		end)
	end)

	Test("live_tests: the list checks say N/A on an Agio without WouldLoseChanges", function()
		WithWindow(function(env)
			env.Agio.PrebuiltLists.WouldLoseChanges = nil
			local _, saved = Run(env, "lists")
			AssertEq(saved.totals.na, 2, "both N/A")
		end)
	end)

	Test("live_tests: one fingerprint between two checks (C-11)", function()
		WithWindow(function(env)
			local real, calls = env.ns.Safety.Fingerprint, 0
			env.ns.Safety.Fingerprint = function(v)
				calls = calls + 1
				return real(v)
			end
			Run(env, "lists")
			env.ns.Safety.Fingerprint = real
			AssertEq(calls, 3, "one before the first check and one after each")
		end)
	end)

	local function RunMemory(env, readKB)
		local reads = 0
		env.ns.Runner.RunChecks(env.ns.Registry.Resolve("config-memory"), {
			readMemoryKB = function(round)
				reads = reads + 1
				AssertEq(env.Agio.UI.ConfigWindow.GetPageKey(), "ah", "the Auction House page is measured")
				return readKB(round)
			end,
		})
		AssertEq(reads, 0, "nothing is measured before a frame passes")
		for _ = 1, 30 do
			if env.ns.Runner.IsRunning() then Pump(env.frames) end
		end
		AssertTrue(not env.ns.Runner.IsRunning(), "the check ends")
		return env.ns.Store.GetLatestRun().results[1], reads
	end

	Test("live_tests: config-memory measures the Auction House page over frames (C-8)", function()
		WithWindow(function(env)
			env.Agio.UI.ConfigWindow.SelectPage("ui")
			local stable = { 1000, 1050, 1020, 1018, 1024, 1022, 1026, 1020, 1025, 1028 }
			local res, reads = RunMemory(env, function(r) return stable[r] end)
			AssertEq(res.status, "pass", res.reason)
			AssertEq(reads, 10, "ten rounds")
		end)
	end)

	Test("live_tests: config-memory fails on growth or a page that does not open, and says N/A with no reading (C-8)", function()
		WithWindow(function(env)
			local growing = { 1000, 1020, 1040, 1070, 1100, 1130, 1160, 1190, 1220, 1250 }
			AssertEq(RunMemory(env, function(r) return growing[r] end).status, "fail", "steady growth")
			AssertEq(RunMemory(env, function() return 0 end).status, "na", "memory cannot be read")
			local cw = env.Agio.UI.ConfigWindow
			local reveal = cw.RevealZone
			cw.RevealZone = function() return false end
			local res = RunMemory(env, function() return 1000 end)
			cw.RevealZone = reveal
			AssertEq(res.status, "fail", "the section is not shown")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- 7b. Waiting checks: the scans (C-4, C-5)
	-- ---------------------------------------------------------------------------

	local function WithScan(fn)
		local world = { now = 1000, clock = 0, open = true, state = "idle", starts = 0, completeAt = 500, stampSec = nil, toasts = {} }
		local listeners = {}
		local agio = {
			db = {},
			RegisterSlashCommand = function() return true end,
			Kit = { Notify = function(text) world.toasts[#world.toasts + 1] = text end },
			Events = {
				On = function(name, f) listeners[name] = f end,
				Emit = function(name, ...) if listeners[name] then listeners[name](...) end end,
			},
			AH = {
				GetOpenHouseKey = function() return world.open and "1.0.a" or nil end,
				PlayerHouseKey = function() return "1.0.n" end,
				Gate = { IsAHOpen = function() return world.open end },
			},
			HouseLatest = { GetFullScanAt = function(key) return key == "1.0.a" and world.completeAt or nil end },
		}
		agio.AuctionScanner = {
			COOLDOWN_SEC = 900,
			StartFullScan = function()
				world.starts = world.starts + 1
				world.state, world.stampSec = "waiting", world.now
				return true, 0
			end,
			GetFullScanStatus = function()
				local left = world.stampSec and math.max(0, 900 - (world.now - world.stampSec)) or 0
				return { state = world.state, remainingCooldown = left }
			end,
		}
		local savedTime, savedGetTime, savedCreate = _G.time, _G.GetTime, _G.CreateFrame
		_G.time = function() return world.now end
		_G.GetTime = function() return world.clock end
		Stub.Reset()
		_G.CreateFrame = Stub.NewFrame
		local frames = RecordFrames()
		local ns, restore = LoadLiveTests(agio, agio.db)
		local ok, err = pcall(function()
			local env = { ns = ns, world = world, agio = agio, frames = frames }
			env.pass = function(sec)
				world.now, world.clock = world.now + sec, world.clock + sec
				Pump(frames, sec)
			end
			env.rows = function()
				Fire(frames, "REPLICATE_ITEM_LIST_UPDATE")
			end
			env.close = function()
				world.open = false
				Fire(frames, "AUCTION_HOUSE_CLOSED")
			end
			env.finish = function(outcome, items)
				world.state = "idle"
				agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = outcome, items = items, source = "own" })
			end
			env.start = function(name)
				return ns.Runner.RunChecks(ns.Registry.Resolve(name))
			end
			env.result = function()
				AssertTrue(not ns.Runner.IsRunning(), "the run ended")
				return ns.Store.GetLatestRun().results[1]
			end
			fn(env)
		end)
		restore()
		_G.time, _G.GetTime, _G.CreateFrame = savedTime, savedGetTime, savedCreate
		Stub.Reset()
		if not ok then error(err, 0) end
	end

	Test("live_tests: a scan check asks twice, starts only from the command and never later by itself (C-5)", function()
		WithScan(function(env)
			local code = env.ns.Registry.Resolve("scan-close-waiting")[1].code
			env.world.open = false
			AssertTrue(env.ns.Runner.HandleCommand(code):find("30 s", 1, true) ~= nil, "asks for confirmation")
			AssertTrue(env.ns.Runner.HandleCommand(code):find("/ag qa scan-close-waiting", 1, true) ~= nil, "says to type it again")
			env.world.open = true
			Fire(env.frames, "AUCTION_HOUSE_SHOW")
			env.pass(30)
			AssertEq(env.world.starts, 0, "no Full Scan by itself")
			AssertEq(env.result().status, "skipped", "skipped")
		end)
	end)

	Test("live_tests: scan-close-waiting passes only on a cancelled scan whose wait counts from the start (C-4)", function()
		local function Case(after, closeAfter, finish)
			local res
			WithScan(function(env)
				env.start("scan-close-waiting")
				AssertTrue(env.ns.Runner.IsRunning(), "the check stays open")
				env.pass(closeAfter)
				after(env)
				finish(env)
				res = env.result()
				AssertTrue(#env.world.toasts > 0, "a line is shown when it ends")
			end)
			return res
		end
		local none = function() end
		AssertEq(Case(none, 8, function(env) env.close() env.finish("cancelled", 0) end).status, "pass", "cancelled, from the start")
		-- Broken: the wait counts from the close.
		local broken = Case(function(env) env.world.stampSec = env.world.now end, 8,
			function(env) env.close() env.finish("cancelled", 0) end)
		AssertEq(broken.status, "fail", broken.reason)
		AssertEq(Case(none, 1, function(env) env.close() env.finish("cancelled", 0) end).status, "skipped", "too fast to tell")
		AssertEq(Case(none, 8, function(env) env.finish("done", 9000) end).status, "skipped", "the list came first")
		-- Broken: the house closes and the scan goes on.
		AssertEq(Case(none, 8, function(env) env.close() env.pass(11) end).status, "fail", "not cancelled")
		AssertEq(Case(none, 8, function(env) env.pass(180) end).status, "skipped", "never closed: the wait has a limit")
	end)

	Test("live_tests: scan-close-arriving fails on a partial scan kept as complete (C-4)", function()
		local function Case(steps)
			local res
			WithScan(function(env)
				env.start("scan-close-arriving")
				env.pass(5)
				steps(env)
				res = env.result()
			end)
			return res
		end
		AssertEq(Case(function(env) env.rows() env.close() env.finish("cancelled", 4000) end).status, "pass", "partial")
		AssertEq(Case(function(env)
			env.rows()
			env.close()
			env.world.completeAt = 900
			env.finish("cancelled", 4000)
		end).status, "fail", "the previous date moved")
		AssertEq(Case(function(env) env.rows() env.close() env.finish("done", 4000) end).status, "fail", "marked complete")
		AssertEq(Case(function(env)
			env.rows()
			env.pass(1)
			env.rows()
			env.pass(20)
			env.close()
			env.finish("done", 4000)
		end).status, "skipped", "a list that had gone quiet")
		AssertEq(Case(function(env) env.close() env.finish("cancelled", 0) end).status, "skipped", "no row yet")
		AssertEq(Case(function(env) env.rows() env.close() env.pass(300) end).status, "fail", "the scan never ends")
	end)

	Test("live_tests: a waiting run keeps the other checks, takes the fingerprint again and ends on stop (C-5)", function()
		WithScan(function(env)
			env.ns.Registry.RegisterCheck({
				name = "after", usesDBCopy = false,
				run = function() return { status = "pass", reason = "ran" } end,
			})
			local list = { env.ns.Registry.Resolve("scan-close-waiting")[1], env.ns.Registry.Resolve("after")[1] }
			env.ns.Runner.RunChecks(list)
			-- The game writes its data during the wait: not a change made by a check.
			_G.AgioDB.price = 1
			env.pass(8)
			env.close()
			env.finish("cancelled", 0)
			local run = env.ns.Store.GetLatestRun()
			AssertEq(#run.results, 2, "both checks ran")
			AssertEq(run.results[2].name, "after", "in order")
			AssertTrue(run.fingerprintOk, "no false alarm")

			env.world.open = true
			env.world.stampSec = nil
			env.ns.Runner.RunChecks(list)
			AssertTrue(env.ns.Runner.Stop("stop"), "stopped while waiting")
			env.close()
			env.finish("cancelled", 0)
			env.pass(500)
			local last = env.ns.Store.GetLatestRun()
			AssertEq(#last.results, 1, "nothing runs after stop")
			AssertEq(last.results[1].status, "stopped", "stopped")
		end)
	end)

	Test("live_tests: bare /ag qa runs short checks and starts recorder; /ag qa <code> runs a check alone", function()
		local ns, restore = LoadLiveTests({ RegisterSlashCommand = function() return true end }, {})
		local ran = {}
		ns.Runner.RunChecks = function(checks)
			local names = {}
			for i = 1, #checks do names[i] = checks[i].name end
			ran[#ran + 1] = table.concat(names, ",")
			return ""
		end
		local startOut = ns.Runner.HandleCommand("")
		AssertEq(ran[1], "lists-untouched,lists-changed,config-memory", "bare /ag qa runs the short checks")
		AssertTrue(startOut:find("/ag qa", 1, true) ~= nil, "tells player to type /ag qa again")
		ns.Runner.HandleCommand("")
		local browse = ns.Registry.Resolve("browse-speed")[1]
		ns.Runner.HandleCommand(browse.code)
		AssertEq(ran[2], "browse-speed", "by code")
		ns.Runner.ResetForTests()
		restore()
	end)

	Test("live_tests: a second check with a taken name or code is refused and logged (C-10)", function()
		local logged = {}
		local ns, restore = LoadLiveTests({
			RegisterSlashCommand = function() return true end,
			Log = function(level, _, event) logged[#logged + 1] = level .. " " .. event end,
		}, {})
		local first = ns.Registry.Resolve("config-memory")[1]
		local count = #ns.Registry.Checks()
		local second = ns.Registry.RegisterCheck({ name = "config-memory", run = function() end })
		AssertTrue(second == nil, "refused")
		AssertEq(#ns.Registry.Checks(), count, "not added")
		AssertTrue(ns.Registry.Resolve(first.code)[1] == first, "the first one stays")
		AssertEq(logged[1], "error registry.duplicate", "logged")
		restore()
	end)

	Test("live_tests: the report's edit box gets a font (C-11)", function()
		local fonts = {}
		local savedCreate = _G.CreateFrame
		Stub.Reset()
		_G.CreateFrame = Stub.NewFrame
		local ns, restore = LoadLiveTests({
			RegisterSlashCommand = function() return true end,
			Theme = { Text = { Apply = function(fs, role) fonts[#fonts + 1] = fs.__type .. " " .. role end } },
		}, {})
		ns.ReportWindow.Show("report")
		AssertEq(fonts[1], "EditBox text", "font set")
		restore()
		_G.CreateFrame = savedCreate
		Stub.Reset()
	end)

	-- ---------------------------------------------------------------------------
	-- 8. browse-speed simulated client tests (#231, #263)
	-- ---------------------------------------------------------------------------

	local function MakeBrowseSimAgio(opts)
		opts = opts or {}
		local clock = 0
		local ahOpen = true
		local rows = {}
		local hasFull = false
		local sentQueries = {}
		local sim = {
			clock = function() return clock end,
			advance = function(s) clock = clock + s end,
			setAHOpen = function(v) ahOpen = v end,
			setAnswer = function(r, full) rows = r; hasFull = full end,
			sent = sentQueries,
		}
		local cats = opts.categories or {
			{ name = "Weapons", filters = { { classID = 2 } } },
			{ name = "Empty", filters = { { classID = 9 } } },
			{ name = "Consumables", filters = { { classID = 0 } } },
		}
		local agio = {
			db = {},
			RegisterSlashCommand = function() return true end,
			AH = {
				Gate = {
					IsAHOpen = function() return ahOpen end,
					CanSend = function() return true end,
					IsBusy = function() return false end,
				},
				Query = {
					GetCategories = function() return cats end,
					Browse = function(_, classFilters)
						local tag = classFilters and ("cat:" .. tostring(classFilters[1].classID)) or "all"
						sentQueries[#sentQueries + 1] = tag
						if opts.onSend then opts.onSend(tag, sim) end
						return true
					end,
				},
				Api = {
					RequestMoreBrowseResults = function()
						sentQueries[#sentQueries + 1] = "more"
						if opts.onSend then opts.onSend("more", sim) end
						return true
					end,
					GetBrowseResults = function() return rows end,
					HasFullBrowseResults = function() return hasFull end,
					KeyString = function(k) return "i:" .. tostring(k.itemID) end,
				},
			},
		}
		return agio, sim
	end

	Test("live_tests: browse-speed alternates order, handles empty category, late answer, lost answer and AH close", function()
		local agio, sim = MakeBrowseSimAgio()
		local ns, restore = LoadLiveTests(agio, agio.db)
		local chk = ns.Registry.Resolve("browse-speed")[1]

		-- Run 1: starts with "all", handles 2 pages + empty category + unique diff keys.
		local r1 = ns.Runner.RunOne(chk, {
			agio = agio,
			nowSec = sim.clock,
			driveSession = function(session)
				-- all page 1 (items 1, 2)
				sim.advance(2)
				sim.setAnswer({ { itemKey = { itemID = 1 } }, { itemKey = { itemID = 2 } } }, false)
				session.OnResults(session.CurrentGen(), true)
				-- late answer from old gen ignored
				session.OnResults(session.CurrentGen() - 1, false)
				-- all page 2 (items 1, 2, 3) -> full
				sim.advance(3)
				sim.setAnswer({ { itemKey = { itemID = 1 } }, { itemKey = { itemID = 2 } }, { itemKey = { itemID = 3 } } }, true)
				session.OnResults(session.CurrentGen(), false)
				-- cat 2: items 2, 4
				sim.advance(1)
				sim.setAnswer({ { itemKey = { itemID = 2 } }, { itemKey = { itemID = 4 } } }, true)
				session.OnResults(session.CurrentGen(), true)
				-- cat 9: empty category
				sim.advance(1)
				sim.setAnswer({}, true)
				session.OnResults(session.CurrentGen(), true)
				-- cat 0: item 1
				sim.advance(1)
				sim.setAnswer({ { itemKey = { itemID = 1 } } }, true)
				session.OnResults(session.CurrentGen(), true)
			end,
		})
		AssertEq(r1.status, "pass", "browse-speed run 1 passes when both ways finish")
		AssertEq(r1.numbers.firstWay, "all", "run 1 starts with all")
		AssertEq(r1.numbers.allUniqueKeys, 3, "all saw 3 unique keys")
		AssertEq(r1.numbers.catUniqueKeys, 3, "by_category saw 3 unique keys")
		AssertEq(r1.numbers.onlyAll, 1, "key 3 only in all")
		AssertEq(r1.numbers.onlyByCategory, 1, "key 4 only in by_category")
		AssertEq(r1.numbers.catEmpty, 1, "empty category counted")
		AssertEq(r1.numbers.allLate, 1, "late answer counted")
		AssertEq(r1.numbers.allFirstRows, 2, "all first page rows")
		AssertEq(r1.numbers.allHighestRows, 2, "all highest page rows")
		AssertEq(r1.numbers.allLastRows, 1, "all last page rows (added)")

		-- Run 2: alternates order -> starts with "by_category", test lost answer + AH close halfway.
		local r2 = ns.Runner.RunOne(chk, {
			agio = agio,
			nowSec = sim.clock,
			driveSession = function(session)
				-- lost answer on first category request
				sim.advance(20)
				session.OnTick()
				-- close AH halfway
				sim.setAHOpen(false)
				session.OnTick()
			end,
		})
		AssertEq(r2.numbers.firstWay, "by_category", "run 2 alternates to by_category first")
		AssertEq(r2.numbers.catLost, 1, "lost answer counted on timeout")
		AssertEq(r2.numbers.abortedReason, "ah_closed", "AH close aborts cleanly")
		AssertEq(r2.status, "fail", "neither way finished -> fail")

		-- Run 3: one way hits 5-minute cap, other finishes -> skipped (not a pass).
		sim.setAHOpen(true)
		local r3 = ns.Runner.RunOne(chk, {
			agio = agio,
			nowSec = sim.clock,
			driveSession = function(session)
				-- first way (all) hits 300s cap
				sim.advance(301)
				session.OnTick()
				-- second way (by_category) finishes all 3 categories
				for _ = 1, 3 do
					sim.setAnswer({ { itemKey = { itemID = 10 } } }, true)
					session.OnResults(session.CurrentGen(), true)
				end
			end,
		})
		AssertEq(r3.numbers.allTimedOut, true, "all timed out at 5 min")
		AssertEq(r3.numbers.catCompleted, true, "by_category completed")
		AssertEq(r3.status, "skipped", "partial run is not a pass")
		restore()
	end)

	Test("live_tests: browse-speed runs by itself and fails when the searches return nothing (C-4)", function()
		local function Case(answer)
			local agio, sim = MakeBrowseSimAgio()
			local toasts = {}
			agio.Kit = { Notify = function(text) toasts[#toasts + 1] = text end }
			local savedCreate, savedGetTime = _G.CreateFrame, _G.GetTime
			Stub.Reset()
			_G.CreateFrame = Stub.NewFrame
			_G.GetTime = sim.clock
			local frames = RecordFrames()
			local ns, restore = LoadLiveTests(agio, agio.db)
			ns.Runner.RunChecks(ns.Registry.Resolve("browse-speed"))
			AssertTrue(ns.Runner.IsRunning(), "the check stays open")
			for _ = 1, 700 do
				if ns.Runner.IsRunning() then
					sim.advance(1)
					if answer then
						sim.setAnswer(answer, true)
						Fire(frames, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
					end
					Pump(frames, 1)
				end
			end
			local res = ns.Store.GetLatestRun().results[1]
			restore()
			_G.CreateFrame, _G.GetTime = savedCreate, savedGetTime
			Stub.Reset()
			return res
		end
		AssertEq(Case({ { itemKey = { itemID = 1 } } }).status, "pass", "answers with items")
		AssertEq(Case({}).status, "fail", "answers with no item")
		AssertEq(Case(nil).status, "fail", "no answer at all")
	end)

	-- ---------------------------------------------------------------------------
	-- 9. Auction House traffic recorder (/ag qa record, #263)
	-- ---------------------------------------------------------------------------

	local function MakeRecorderEnv(opts)
		opts = opts or {}
		local clock = 100.0
		local sentCalls = {}
		local toasts = {}
		local logs = {}
		local frames = {}
		local hooks = {}
		local missingFns = opts.missingFns or {}
		local missingEvents = opts.missingEvents or {}

		local savedCreate = _G.CreateFrame
		local savedGetTime = _G.GetTime
		local savedHook = _G.hooksecurefunc
		local savedAH = _G.C_AuctionHouse
		local savedCItem = _G.C_Item

		local function MakeStubFrame()
			local f = {
				__events = {},
				__scripts = {},
			}
			function f:RegisterEvent(ev)
				if missingEvents[ev] then
					error("Unknown event: " .. tostring(ev))
				end
				self.__events[ev] = true
			end
			function f:UnregisterAllEvents()
				self.__events = {}
			end
			function f:SetScript(name, fn)
				self.__scripts[name] = fn
			end
			function f:GetScript(name)
				return self.__scripts[name]
			end
			function f:SetSize() end
			function f:SetPoint() end
			function f:SetFrameStrata() end
			function f:EnableMouse() end
			function f:CreateFontString()
				return { SetPoint = function() end, SetText = function() end }
			end
			function f:SetMultiLine() end
			function f:SetAutoFocus() end
			function f:SetText(t) self.__text = t end
			function f:GetText() return self.__text end
			function f:Show() self.__shown = true end
			function f:Hide() self.__shown = false end
			function f:SetFocus() end
			function f:HighlightText() end
			frames[#frames + 1] = f
			return f
		end

		local ah = {}
		local requestFns = {
			"SendBrowseQuery", "RequestMoreBrowseResults", "SearchForItemKeys", "SendSearchQuery",
			"SendSellSearchQuery", "RequestMoreItemSearchResults", "RequestMoreCommoditySearchResults",
			"SearchForFavorites", "QueryBids",
			"ReplicateItems", "QueryOwnedAuctions",
			"StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase",
			"PlaceBid", "PostCommodity", "ConfirmPostCommodity", "PostItem", "ConfirmPostItem", "CancelAuction",
		}
		for _, fnName in ipairs(requestFns) do
			if not missingFns[fnName] then
				ah[fnName] = function(...)
					sentCalls[#sentCalls + 1] = fnName
					if opts.onCall then
						opts.onCall(fnName, ...)
					end
				end
			end
		end
		ah.GetBrowseResults = function()
			return opts.browseResults or { { itemKey = { itemID = 100 }, seller = "SecretSellerName" }, { itemKey = { itemID = 101 } } }
		end
		ah.HasFullBrowseResults = function()
			return opts.hasFullBrowse == true
		end
		ah.GetNumCommoditySearchResults = function()
			if opts.readError then error("read boom") end
			return 7
		end
		ah.HasFullCommoditySearchResults = function()
			return true
		end
		ah.GetNumItemSearchResults = function()
			return 4
		end
		ah.HasFullItemSearchResults = function()
			return false
		end
		ah.GetNumReplicateItems = function()
			return 1234
		end
		ah.GetNumOwnedAuctions = function()
			return 3
		end

		_G.C_AuctionHouse = ah
		_G.C_Item = {
			GetItemID = function(loc)
				if type(loc) == "table" then
					return loc.itemID
				end
				return nil
			end,
		}
		_G.GetTime = function() return clock end
		_G.CreateFrame = MakeStubFrame
		_G.hooksecurefunc = function(tbl, name, fn)
			if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then
				error("cannot hook " .. tostring(name))
			end
			local prev = tbl[name]
			hooks[name] = (hooks[name] or 0) + 1
			tbl[name] = function(...)
				prev(...)
				fn(...)
			end
		end

		local agio = {
			VERSION = "0.19.0",
			db = {},
			RegisterSlashCommand = function() return true end,
			Kit = {
				Notify = function(text, kind)
					toasts[#toasts + 1] = { text = text, kind = kind }
				end,
			},
			Log = function(level, mod, ev, msg, data)
				logs[#logs + 1] = { level = level, mod = mod, ev = ev, msg = msg, data = data }
			end,
		}
		local ns, restoreLT = LoadLiveTests(agio, agio.db)

		local env = {
			ns = ns,
			ah = ah,
			agio = agio,
			sentCalls = sentCalls,
			toasts = toasts,
			logs = logs,
			hooks = hooks,
			frames = frames,
			advance = function(s) clock = clock + s end,
			fire = function(ev, ...)
				for i = 1, #frames do
					local f = frames[i]
					local onEv = f.__scripts.OnEvent
					if onEv and f.__events[ev] then
						onEv(f, ev, ...)
					end
				end
			end,
			tick = function()
				for i = 1, #frames do
					local onUp = frames[i].__scripts.OnUpdate
					if onUp then
						onUp(frames[i], 0.1)
					end
				end
			end,
			restore = function()
				ns.Recorder.ResetForTests()
				restoreLT()
				_G.CreateFrame = savedCreate
				_G.GetTime = savedGetTime
				_G.hooksecurefunc = savedHook
				_G.C_AuctionHouse = savedAH
				_G.C_Item = savedCItem
			end,
		}
		return env
	end

	Test("live_tests: /ag qa starts checks+recorder, second /ag qa finishes and opens ordered report window", function()
		local env = MakeRecorderEnv()
		-- No hooks installed at login (before first /ag qa).
		AssertEq(env.hooks.SendBrowseQuery, nil, "no hook installed before first /ag qa")

		-- First /ag qa runs short checks, starts recorder, sends no AH request, and hints to type /ag qa again.
		local startOut = env.ns.Runner.HandleCommand("")
		AssertTrue(env.ns.Recorder.IsRecording(), "recording is active")
		AssertEq(#env.sentCalls, 0, "starting session sends no AH request")
		AssertTrue(startOut:find("/ag qa", 1, true) ~= nil, "hints to type /ag qa again")

		-- Request + event order and timestamps with ms precision; outside-Agio call captured directly.
		env.advance(0.125)
		env.ah.SendBrowseQuery({ searchString = "MyTypedSecretQuery", sorts = { {} }, filters = {}, itemClassFilters = { {} } })
		env.advance(0.250)
		env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		env.advance(0.500)
		env.ah.SendSearchQuery({ itemID = 42, itemLevel = 60, itemSuffix = 5 }, { {} })
		env.advance(0.100)
		env.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 42, itemLevel = 60, itemSuffix = 5 })

		-- Second /ag qa finishes both and opens ONE window with ordered sections, returning a short chat line (10.3).
		local shownText = nil
		local realShow = env.ns.ReportWindow.Show
		env.ns.ReportWindow.Show = function(txt)
			shownText = txt
		end
		local finishOut = env.ns.Runner.HandleCommand("")
		env.ns.ReportWindow.Show = realShow

		AssertTrue(not env.ns.Recorder.IsRecording(), "recording stopped")
		AssertTrue(#finishOut < 120, "finish chat line is short")
		AssertTrue(finishOut:find("RequestMoreBrowseResults", 1, true) == nil, "does not dump recording to chat")
		AssertTrue(shownText ~= nil, "report window opened")

		-- Verify exact section order: version -> session results -> other checks -> recording.
		local posVer = shownText:find("agioVersion:", 1, true)
		local posRes = shownText:find("== Session results ==", 1, true)
		local posOther = shownText:find("== Other checks ==", 1, true)
		local posRec = shownText:find("== Recording ==", 1, true)
		AssertTrue(posVer and posRes and posOther and posRec, "all 4 report sections present")
		AssertTrue(posVer < posRes and posRes < posOther and posOther < posRec, "sections in exact required order")
		AssertTrue(shownText:find("/ag qa ", posOther, true) ~= nil, "other checks include /ag qa <code>")

		local rec = env.ns.Store.GetLatestRecording()
		AssertTrue(rec ~= nil, "recording saved")
		AssertEq(rec.reason, "manual", "manual stop reason")

		local joined = table.concat(rec.lines, "\n")
		AssertTrue(joined:find("0.125 REQ SendBrowseQuery textLen=18 sorts=1 filters=0 classFilters=1", 1, true) ~= nil, "browse request line with textLen and ms")
		AssertTrue(joined:find("0.375 EVT AUCTION_HOUSE_BROWSE_RESULTS_UPDATED count=2 full=false", 1, true) ~= nil, "browse answer count and full flag")
		AssertTrue(joined:find("0.875 REQ SendSearchQuery itemID=42 itemLevel=60 itemSuffix=5", 1, true) ~= nil, "item search request fields")
		AssertTrue(joined:find("0.975 EVT ITEM_SEARCH_RESULTS_UPDATED itemID=42 itemLevel=60 itemSuffix=5 count=4 full=false", 1, true) ~= nil, "item search event fields")
		AssertTrue(joined:find("MyTypedSecretQuery", 1, true) == nil, "typed search text never saved")
		AssertTrue(joined:find("SecretSellerName", 1, true) == nil, "seller name never saved")
		AssertTrue(joined:find("END reason=manual", 1, true) ~= nil, "end reason recorded")

		-- No lines added while stopped: verify on the NEXT recording too (10.4).
		local beforeCount = #rec.lines
		env.ah.SendBrowseQuery({ searchString = "ignored" })
		env.fire("AUCTION_HOUSE_SHOW")
		AssertEq(#rec.lines, beforeCount, "no line recorded while stopped")

		-- Second recording never produces double lines and does not re-hook; also double-typing /ag qa works.
		AssertEq(env.hooks.SendBrowseQuery, 1, "SendBrowseQuery hooked once")
		env.ns.Runner.HandleCommand("")
		env.ah.RequestMoreBrowseResults()
		shownText = nil
		env.ns.ReportWindow.Show = function(txt) shownText = txt end
		env.ns.Runner.HandleCommand("")
		env.ns.ReportWindow.Show = realShow
		AssertEq(env.hooks.SendBrowseQuery, 1, "still hooked once after second recording")
		local rec2 = env.ns.Store.GetLatestRecording()
		local moreHits = 0
		local ignoredHits = 0
		for i = 1, #rec2.lines do
			if rec2.lines[i]:find("REQ RequestMoreBrowseResults", 1, true) then
				moreHits = moreHits + 1
			end
			if rec2.lines[i]:find("AUCTION_HOUSE_SHOW", 1, true) or rec2.lines[i]:find("SendBrowseQuery", 1, true) then
				ignoredHits = ignoredHits + 1
			end
		end
		AssertEq(moreHits, 1, "no double lines on second recording")
		AssertEq(ignoredHits, 0, "events/requests sent while stopped never leak into next recording")
		AssertTrue(shownText:find("previous saved recording:", 1, true) ~= nil, "new session window names last saved recording")
		env.restore()
	end)

	Test("live_tests: /ag qa states: double typing, recorder start error, waiting check + recording, combat, auto-ended recording", function()
		-- 1. Double typing /ag qa at once opens then closes cleanly.
		local env1 = MakeRecorderEnv()
		local shown = nil
		env1.ns.ReportWindow.Show = function(txt) shown = txt end
		env1.ns.Runner.HandleCommand("")
		AssertTrue(env1.ns.Recorder.IsRecording(), "first /ag qa opens session")
		env1.ns.Runner.HandleCommand("")
		AssertTrue(not env1.ns.Recorder.IsRecording(), "second /ag qa closes session")
		AssertTrue(shown ~= nil and shown:find("END reason=manual", 1, true) ~= nil, "window shown with recording")
		env1.restore()

		-- 2. Error at start of recorder while checks pass does not crash and keeps check results.
		local env2 = MakeRecorderEnv()
		env2.ns.Recorder.Start = function() error("recorder boom") end
		local out2 = env2.ns.Runner.HandleCommand("")
		AssertTrue(out2:find("recorder boom", 1, true) ~= nil, "reports recorder start error")
		AssertTrue(out2:find("/ag qa", 1, true) ~= nil, "still shows finish hint")
		env2.ns.ReportWindow.Show = function() end
		env2.ns.Runner.HandleCommand("")
		env2.restore()

		-- 3. Auto-ended recording (max_lines) is still shown by the next /ag qa with its reason.
		local env3 = MakeRecorderEnv()
		env3.ns.Runner.HandleCommand("")
		for _ = 1, 3005 do
			if env3.ns.Recorder.IsRecording() then
				env3.ah.RequestMoreBrowseResults()
			end
		end
		AssertTrue(not env3.ns.Recorder.IsRecording(), "auto-ended at max lines")
		local shown3 = nil
		env3.ns.ReportWindow.Show = function(txt) shown3 = txt end
		env3.ns.Runner.HandleCommand("")
		AssertTrue(shown3 ~= nil and shown3:find("reason: max_lines", 1, true) ~= nil, "shows auto-ended recording with reason")
		env3.restore()

		-- 4. Combat refuses starting /ag qa.
		local env4 = MakeRecorderEnv()
		_G.InCombatLockdown = function() return true end
		local combatOut = env4.ns.Runner.HandleCommand("")
		AssertTrue(combatOut:lower():find("combat", 1, true) ~= nil, "combat refuses /ag qa")
		AssertTrue(not env4.ns.Recorder.IsRecording(), "recorder not started in combat")
		env4.restore()
	end)

	Test("live_tests: recorder automatic ends (max lines, 30 min timeout, logout)", function()
		-- 1. Max lines (3000)
		local env1 = MakeRecorderEnv()
		env1.ns.Runner.HandleCommand("")
		for _ = 1, 3005 do
			if env1.ns.Recorder.IsRecording() then
				env1.ah.RequestMoreBrowseResults()
			end
		end
		AssertTrue(not env1.ns.Recorder.IsRecording(), "stopped automatically at max lines")
		local r1 = env1.ns.Store.GetLatestRecording()
		AssertEq(#r1.lines, 3000, "capped at exactly 3000 lines")
		AssertTrue(r1.lines[3000]:find("END reason=max_lines", 1, true) ~= nil, "last line says max_lines")
		AssertEq(#env1.toasts, 1, "max_lines toast emitted")
		env1.restore()

		-- 2. 30-minute timeout (1800s)
		local env2 = MakeRecorderEnv()
		env2.ns.Runner.HandleCommand("")
		env2.advance(1799)
		env2.tick()
		AssertTrue(env2.ns.Recorder.IsRecording(), "still recording before 30 min")
		env2.advance(2)
		env2.tick()
		AssertTrue(not env2.ns.Recorder.IsRecording(), "stopped automatically at 30 min")
		local r2 = env2.ns.Store.GetLatestRecording()
		AssertTrue(r2.lines[#r2.lines]:find("END reason=timeout", 1, true) ~= nil, "last line says timeout")
		AssertEq(#env2.toasts, 1, "timeout toast emitted")
		env2.restore()

		-- 3. PLAYER_LOGOUT
		local env3 = MakeRecorderEnv()
		env3.ns.Runner.HandleCommand("")
		env3.fire("AUCTION_HOUSE_SHOW")
		env3.fire("PLAYER_LOGOUT")
		AssertTrue(not env3.ns.Recorder.IsRecording(), "stopped automatically on logout")
		local r3 = env3.ns.Store.GetLatestRecording()
		AssertTrue(r3.lines[#r3.lines]:find("END reason=logout", 1, true) ~= nil, "last line says logout")
		env3.restore()
	end)

	Test("live_tests: recorder handles missing API/event and errors inside hooks/events without stopping", function()
		local env = MakeRecorderEnv({
			missingFns = { ReplicateItems = true },
			missingEvents = { AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = true },
			readError = true,
			onCall = function() end,
		})
		env.ns.ReportWindow.Show = function() end
		env.ns.Runner.HandleCommand("")
		-- Error inside event read does not propagate and recording goes on.
		env.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 55)
		env.ah.RequestMoreBrowseResults()
		env.ns.Runner.HandleCommand("")

		local rec = env.ns.Store.GetLatestRecording()
		local joined = table.concat(rec.lines, "\n")
		AssertTrue(joined:find("N/A ReplicateItems not available in this version", 1, true) ~= nil, "missing function reported")
		AssertTrue(joined:find("N/A AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED not available in this version", 1, true) ~= nil, "missing event reported")
		AssertTrue(joined:find("EVT COMMODITY_SEARCH_RESULTS_UPDATED itemID=55", 1, true) ~= nil, "event recorded even when read errored")
		AssertTrue(joined:find("REQ RequestMoreBrowseResults", 1, true) ~= nil, "recording continued after error")
		AssertTrue(#env.logs >= 1, "error logged via Agio.Log")
		env.restore()
	end)

	Test("live_tests: recorder keeps last 3 recordings under 2 MB total", function()
		local env = MakeRecorderEnv()
		env.ns.ReportWindow.Show = function() end
		for i = 1, 5 do
			env.ns.Runner.HandleCommand("")
			for _ = 1, 2998 do
				if env.ns.Recorder.IsRecording() then
					env.ah.SendSearchQuery({ itemID = i * 1000, itemLevel = 60, itemSuffix = 12 }, { {} })
				end
			end
			if env.ns.Recorder.IsRecording() or env.ns.Recorder.HasAutoEnded() then
				env.ns.Runner.HandleCommand("")
			end
		end
		local recs = env.ns.Store.GetRecordings()
		AssertEq(#recs, 3, "retains only last 3 recordings")
		local totalBytes = 0
		for i = 1, #recs do
			totalBytes = totalBytes + #recs[i].date + #recs[i].agioVersion + #recs[i].clientBuild + #recs[i].reason
			for j = 1, #recs[i].lines do
				totalBytes = totalBytes + #recs[i].lines[j] + 4 -- quoting/comma overhead
			end
		end
		AssertTrue(totalBytes < 2 * 1024 * 1024, "total size under 2 MB: " .. tostring(totalBytes) .. " bytes")
		env.restore()
	end)

	Test("live_tests: recorder captures 10.1 requests, 10.2 item/auction IDs, PlaceBid, post arg order and collapses key info", function()
		local env = MakeRecorderEnv()
		env.ns.ReportWindow.Show = function() end
		env.ns.Runner.HandleCommand("")

		-- 10.1 missing requests
		env.ah.SendSellSearchQuery({ itemID = 10, itemLevel = 60, itemSuffix = 2 }, { {} })
		env.ah.RequestMoreItemSearchResults({ itemID = 11, itemLevel = 55 })
		env.ah.RequestMoreCommoditySearchResults(12)
		env.ah.SearchForFavorites({ {}, {} })
		env.ah.QueryBids({ {} }, { 101, 102 })

		-- 10.4 PlaceBid hook
		env.ah.PlaceBid(777, 888)

		-- 10.2 post itemID + exact arg order (qty vs price) + event auctionIDs
		local locComm = { itemID = 2592 }
		local locItem = { itemID = 19019 }
		env.ah.PostCommodity(locComm, 2, 5, 1234)
		env.ah.ConfirmPostCommodity(locComm, 2, 5, 1234)
		env.ah.PostItem(locItem, 3, 1, 500, 999)
		env.ah.ConfirmPostItem(locItem, 3, 1, 500, 999)
		env.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 444)
		env.fire("AUCTION_HOUSE_AUCTION_CREATED", 555)
		env.fire("AUCTION_CANCELED", 666)

		-- Consecutive ITEM_KEY_ITEM_INFO_RECEIVED collapse into 1 line with count, first and last.
		env.advance(1.000)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 1)
		env.advance(0.100)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 2)
		env.advance(0.100)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 3)
		env.advance(0.100)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 4)
		env.advance(0.100)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 5)
		env.advance(0.200)
		env.fire("AUCTION_HOUSE_CLOSED")
		env.advance(0.500)
		env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 6)

		env.ns.Runner.HandleCommand("")
		local rec = env.ns.Store.GetLatestRecording()
		local joined = table.concat(rec.lines, "\n")

		AssertTrue(joined:find("REQ SendSellSearchQuery itemID=10 itemLevel=60 itemSuffix=2 sorts=1", 1, true) ~= nil, "SendSellSearchQuery recorded")
		AssertTrue(joined:find("REQ RequestMoreItemSearchResults itemID=11 itemLevel=55", 1, true) ~= nil, "RequestMoreItemSearchResults recorded")
		AssertTrue(joined:find("REQ RequestMoreCommoditySearchResults itemID=12", 1, true) ~= nil, "RequestMoreCommoditySearchResults recorded")
		AssertTrue(joined:find("REQ SearchForFavorites sorts=2", 1, true) ~= nil, "SearchForFavorites recorded")
		AssertTrue(joined:find("REQ QueryBids sorts=1 ids=2", 1, true) ~= nil, "QueryBids recorded")
		AssertTrue(joined:find("REQ PlaceBid auctionID=777 price=888", 1, true) ~= nil, "PlaceBid recorded")
		AssertTrue(joined:find("REQ PostCommodity itemID=2592 duration=2 qty=5 price=1234", 1, true) ~= nil, "PostCommodity itemID/qty/price")
		AssertTrue(joined:find("REQ ConfirmPostCommodity itemID=2592 duration=2 qty=5 price=1234", 1, true) ~= nil, "ConfirmPostCommodity itemID/qty/price")
		AssertTrue(joined:find("REQ PostItem itemID=19019 duration=3 qty=1 bid=500 buyout=999", 1, true) ~= nil, "PostItem itemID/qty/bid/buyout")
		AssertTrue(joined:find("REQ ConfirmPostItem itemID=19019 duration=3 qty=1 bid=500 buyout=999", 1, true) ~= nil, "ConfirmPostItem itemID/qty/bid/buyout")
		AssertTrue(joined:find("EVT AUCTION_HOUSE_PURCHASE_COMPLETED auctionID=444", 1, true) ~= nil, "PURCHASE_COMPLETED auctionID")
		AssertTrue(joined:find("EVT AUCTION_HOUSE_AUCTION_CREATED auctionID=555", 1, true) ~= nil, "AUCTION_CREATED auctionID")
		AssertTrue(joined:find("EVT AUCTION_CANCELED auctionID=666", 1, true) ~= nil, "AUCTION_CANCELED auctionID")
		AssertTrue(joined:find("EVT ITEM_KEY_ITEM_INFO_RECEIVED count=5 first=1.000 last=1.400", 1, true) ~= nil, "5 consecutive key info collapsed")
		AssertTrue(joined:find("EVT ITEM_KEY_ITEM_INFO_RECEIVED count=1", 1, true) ~= nil, "trailing key info flushed before END")
		env.restore()
	end)

	Test("live_tests: recorder catches errors inside hook and event formatters (10.4)", function()
		local env = MakeRecorderEnv()
		env.ns.ReportWindow.Show = function() end
		env.ns.Runner.HandleCommand("")

		local badQuery = setmetatable({}, {
			__index = function() error("hook format boom") end,
		})
		local badKey = setmetatable({}, {
			__index = function() error("event format boom") end,
		})

		env.ah.SendBrowseQuery(badQuery)
		env.fire("ITEM_SEARCH_RESULTS_UPDATED", badKey)
		env.ah.RequestMoreBrowseResults()
		env.ns.Runner.HandleCommand("")

		local rec = env.ns.Store.GetLatestRecording()
		local joined = table.concat(rec.lines, "\n")
		AssertTrue(joined:find("ERR SendBrowseQuery error", 1, true) ~= nil, "hook formatter error caught and logged")
		AssertTrue(joined:find("ERR ITEM_SEARCH_RESULTS_UPDATED error", 1, true) ~= nil, "event formatter error caught and logged")
		AssertTrue(joined:find("REQ RequestMoreBrowseResults", 1, true) ~= nil, "recording continued after format errors")
		AssertTrue(#env.logs >= 2, "both format errors logged")
		env.restore()
	end)

	Test("live_tests: /ag qa report window opens with full 3000-line text quickly (10.3)", function()
		local env = MakeRecorderEnv()
		local shown = nil
		env.ns.ReportWindow.Show = function(txt) shown = txt end
		env.ns.Runner.HandleCommand("")
		for _ = 1, 2998 do
			if env.ns.Recorder.IsRecording() then
				env.ah.SendSearchQuery({ itemID = 12345, itemLevel = 60, itemSuffix = 12 }, { {} })
			end
		end
		local t0 = os.clock()
		local out = env.ns.Runner.HandleCommand("")
		local dt = os.clock() - t0
		AssertTrue(shown ~= nil and #shown > 100000, "full 3000-line text built for window")
		AssertTrue(#out < 120, "chat line is short")
		AssertTrue(dt < 0.2, "report build under 200ms: " .. string.format("%.3fs", dt))
		env.restore()
	end)

	Test("live_tests: saved check errors drop stack traceback and directory paths (7.2)", function()
		local ns, restore = LoadLiveTests({ RegisterSlashCommand = function() return true end }, {})
		local short = ns.Safety.ShortError("C:\\Example\\AddOns\\Agio_LiveTests\\Checks\\Lists.lua:42: boom\nstack traceback:\n\tfoo.lua:10: in function 'bar'")
		AssertEq(short, "Lists.lua:42: boom", "keeps basename, line and message")
		AssertTrue(short:find("stack traceback", 1, true) == nil, "no stack traceback")
		AssertTrue(short:find("Example", 1, true) == nil, "no directory path")

		ns.Registry.RegisterCheck({
			name = "boom-check",
			revision = 1,
			digest = "boom",
			group = "demo",
			descKey = "demo",
			usesDBCopy = false,
			run = function()
				error("exploded")
			end,
		})
		local _, saved = ns.Runner.RunChecks(ns.Registry.Resolve("boom-check"))
		local reason = saved.results[1].reason
		AssertTrue(reason:find("exploded", 1, true) ~= nil, "error message preserved")
		AssertTrue(reason:find("stack traceback", 1, true) == nil, "saved result has no stack traceback")
		AssertTrue(reason:find("worktrees", 1, true) == nil, "saved result has no directory paths")
		restore()
	end)

	Test("live_tests: Undo after /ag qa lists restores player lists without test lists (7.1)", function()
		WithWindow(function(env)
			local Transfer = env.Agio.MODULES.BuyListsTransfer
			local Model = env.Agio.MODULES.BuyLists
			if not Transfer then
				return
			end
			Transfer.ClearUndo()
			local listsBefore = env.ns.Safety.DeepCopy(env.db.shoppingLists)
			local presetsBefore = env.ns.Safety.DeepCopy(env.db.shoppingListPresets)

			-- Record an edit in the session undo stack before running /ag qa lists.
			Transfer.Record("edit before qa")
			local own = env.db.shoppingLists[2]
			Model.AddItem(own, 2592)

			local realPreserve = Transfer.PreserveInUndo
			env.ns.Runner.RunChecks(env.ns.Registry.Resolve("lists"))
			AssertTrue(Transfer.PreserveInUndo == realPreserve, "PreserveInUndo restored after check")

			-- Undo must bring back the exact lists of before (no test ready-made lists added or reset).
			local undone = Transfer.Undo()
			AssertTrue(undone == true, "Undo succeeded")
			AssertTrue(env.ns.Safety.DeepEqual(env.db.shoppingLists, listsBefore), "player lists match exactly after Undo")
			AssertTrue(env.ns.Safety.DeepEqual(env.db.shoppingListPresets, presetsBefore), "player presets match exactly after Undo")
			Transfer.ClearUndo()
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- 10. Real Auction House flows (#263)
	-- ---------------------------------------------------------------------------

	local function MakeFlowEnv(opts)
		opts = opts or {}
		local savedCreate, savedGetTime, savedCAH = _G.CreateFrame, _G.GetTime, _G.C_AuctionHouse
		Stub.Reset()
		_G.CreateFrame = Stub.NewFrame
		local clock = 0
		_G.GetTime = function() return clock end
		local frames = RecordFrames()
		local sent = {}
		local ledgerSent = 0
		local sniperActive = opts.sniperStartActive == true
		local ahOpen = opts.ahOpen ~= false
		local busyUntil = opts.busyFor or 0
		local browseRaw = opts.browseRaw or { { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 5 } }
		local browseItems = opts.browseItems or { { key = "i:2589", itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 5 } }
		local hasFull = opts.hasFull ~= false
		local offers = opts.offers or { { unitPrice = 100, qty = 5, isMine = false }, { unitPrice = 150, qty = 3, isMine = true } }
		local clientOffers = opts.clientOffers or { { unitPrice = 100, quantity = 5, containsOwnerItem = false }, { unitPrice = 150, quantity = 3, containsOwnerItem = true } }
		local ownedList = opts.ownedList or { { id = 1, itemId = 2589, qty = 5, unitPrice = 100, totalPrice = 500 } }
		local clientOwned = opts.clientOwned or { { auctionID = 1, itemKey = { itemID = 2589 }, quantity = 5, buyoutAmount = 100, status = 0 } }
		local ownedCount = opts.ownedCount or #clientOwned
		local busy = opts.busy == true
		local bagItems = opts.bagItems ~= nil and opts.bagItems or { { itemID = 2589, isBound = false, isLocked = false } }

		local function Forbidden(name)
			return function()
				error("FORBIDDEN CALL: " .. name)
			end
		end

		local function Throttled()
			return clock < busyUntil
		end

		_G.C_AuctionHouse = {
			GetBrowseResults = function() return browseRaw end,
			HasFullBrowseResults = function() return hasFull end,
			GetNumCommoditySearchResults = function() return opts.commOfferCount or #clientOffers end,
			GetCommoditySearchResultInfo = function(_, idx) return clientOffers[idx] end,
			GetNumOwnedAuctions = function() return ownedCount end,
			GetOwnedAuctionInfo = function(idx) return clientOwned[idx] end,
		}

		local sentListeners = {}
		local agio = {
			VERSION = "0.19.0",
			db = { uiLanguage = "en", ahQtyUnit = "units", sniperMaxPct = 80, sniperMaxCrowdLots = 5 },
			RegisterSlashCommand = function() return true end,
			ItemInfo = { Name = function(id) return id == 2589 and "Linen Cloth" or "Copper Ore" end },
			Inventory = {
				GetCount = function(key)
					for i = 1, #bagItems do
						if "i:" .. tostring(bagItems[i].itemID) == key then
							return 1
						end
					end
					return 0
				end,
			},
			Kit = { Notify = function() end },
			Log = function() end,
			AH = {
				Gate = {
					IsAHOpen = function() return ahOpen end,
					IsBusy = function() return busy end,
					HasWaitingUser = function() return opts.waitingUser == true end,
					IsPurchaseHeld = function() return opts.purchaseHeld == true end,
					IsReadyToSend = function() return not Throttled() end,
					OnRequestSent = function(fn) sentListeners[#sentListeners + 1] = fn end,
				},
				Api = {
					MakeItemKey = function(id, lvl, suf) return { itemID = id, itemLevel = lvl or 0, itemSuffix = suf or 0 } end,
					KeyString = function(k) return type(k) == "table" and ("i:" .. tostring(k.itemID or 0)) or ("i:" .. tostring(k or 0)) end,
					GetBrowseResults = function() return browseRaw end,
					HasFullBrowseResults = function() return hasFull end,
					GetNumCommoditySearchResults = function() return opts.commOfferCount or #clientOffers end,
					GetCommoditySearchResultInfo = function(_, idx) return clientOffers[idx] end,
					GetNumOwnedAuctions = function() return ownedCount end,
					GetOwnedAuctionInfo = function(idx) return clientOwned[idx] end,
					CanReadBags = function() return true end,
					LastBagIndex = function() return 0 end,
					GetContainerNumSlots = function() return #bagItems end,
					GetContainerItemInfo = function(_, slot) return bagItems[slot] end,
					PlaceBid = Forbidden("PlaceBid"),
					StartCommoditiesPurchase = Forbidden("StartCommoditiesPurchase"),
					ConfirmCommoditiesPurchase = Forbidden("ConfirmCommoditiesPurchase"),
					PostCommodity = Forbidden("PostCommodity"),
					PostItem = Forbidden("PostItem"),
					ConfirmPostCommodity = Forbidden("ConfirmPostCommodity"),
					ConfirmPostItem = Forbidden("ConfirmPostItem"),
					CancelAuction = Forbidden("CancelAuction"),
					ReplicateItems = Forbidden("ReplicateItems"),
				},
				Query = {
					Browse = function(text)
						if Throttled() then return false, "throttled" end
						sent[#sent + 1] = "browse:" .. tostring(text or "")
						ledgerSent = ledgerSent + 1
						return true
					end,
					SearchItemKeys = function(keys)
						if Throttled() then return false, "throttled" end
						sent[#sent + 1] = "keys:" .. tostring(#keys)
						ledgerSent = ledgerSent + 1
						return true
					end,
					GetCategories = function()
						return { { name = "Trade", filters = { { classID = 7 } } } }
					end,
					RequestMoreBrowse = function()
						if Throttled() then return false, "throttled" end
						sent[#sent + 1] = "more"
						return true
					end,
					SearchItem = function(key)
						if Throttled() then return false, "throttled" end
						sent[#sent + 1] = "item:" .. tostring(key.itemID)
						ledgerSent = ledgerSent + 1
						return true
					end,
					GetBrowseItems = function() return browseItems end,
					GetSearchOffers = function() return offers end,
					QueryOwned = function()
						if Throttled() then return false end
						sent[#sent + 1] = "owned"
						return true
					end,
					GetOwnedList = function() return ownedList end,
					BrowseLedger = function() return { answered = 1, sent = ledgerSent } end,
				},
				Refresh = {
					RequestRefresh = function()
						if Throttled() then return false end
						sent[#sent + 1] = "refresh"
						if not opts.refreshSendsNothing then
							ledgerSent = ledgerSent + 1
							for i = 1, #sentListeners do
								sentListeners[i]("refresh")
							end
						end
						return true
					end,
				},
			},
			MODULES = {
				ItemListSort = {
					NextOrder = function(curKey, curDir, picked)
						if opts.brokenSort then return picked, "asc" end
						return picked, (curKey == picked and curDir == "asc") and "desc" or "asc"
					end,
					SortByOrder = function(list, _, valOf, desc)
						local copy = {}
						for i = 1, #list do copy[i] = list[i] end
						table.sort(copy, function(a, b)
							local va, vb = valOf(a), valOf(b)
							if desc then return va > vb end
							return va < vb
						end)
						return copy
					end,
				},
				SellPlanner = {
					CheapestUnit = function(list)
						if opts.brokenCheapest then return 999999 end
						return list[1] and list[1].unitPrice or nil
					end,
					OpeningPrice = function(list)
						if opts.brokenSuggested then return 1 end
						if opts.suggestedPrice ~= nil then return opts.suggestedPrice end
						return list[1] and list[1].unitPrice or nil
					end,
				},
				SniperEngine = {
					Start = function()
						sniperActive = true
						if not opts.sniperNeverAsks then
							ledgerSent = ledgerSent + 1
						end
					end,
					Stop = function()
						if not opts.sniperNeverStops then
							sniperActive = false
						end
					end,
					IsActive = function() return sniperActive end,
				},
			},
		}

		local ns, restoreLT = LoadLiveTests(agio, agio.db)
		return {
			ns = ns,
			agio = agio,
			sent = sent,
			frames = frames,
			isSniperActive = function() return sniperActive end,
			setBrowse = function(raw, items, full)
				browseRaw = raw
				if items then browseItems = items end
				if full ~= nil then hasFull = full end
			end,
			advance = function(s) clock = clock + s end,
			fire = function(ev, ...) Fire(frames, ev, ...) end,
			pump = function(s) Pump(frames, s or 0.1) end,
			restore = function()
				ns.Runner.ResetForTests()
				restoreLT()
				_G.CreateFrame, _G.GetTime, _G.C_AuctionHouse = savedCreate, savedGetTime, savedCAH
				Stub.Reset()
			end,
		}
	end

	Test("live_tests: all 9 live flows pass via /ag qa <code> (including busy client F1) and never call forbidden APIs", function()
		local function RunFlow(name, opts, drive)
			local env = MakeFlowEnv(opts)
			local code = env.ns.Registry.Resolve(name)[1].code
			env.ns.Runner.HandleCommand(code)
			if drive then drive(env) end
			local run = env.ns.Store.GetLatestRun()
			local res = run and run.results[1]
			local activeAfter = env.isSniperActive()
			env.restore()
			return res, activeAfter
		end

		-- F1: busy client for 0.2s, 1s and 3s waits and succeeds instead of failing.
		for _, delay in ipairs({ 0.2, 1.0, 3.0 }) do
			AssertEq(RunFlow("flow-search-text", { busyFor = delay }, function(e)
				e.advance(delay + 0.1)
				e.pump(delay + 0.1)
				e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			end).status, "pass", "flow-search-text waits when client is busy for " .. tostring(delay) .. "s")
		end

		AssertEq(RunFlow("flow-multi-search", nil, function(e) e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end).status, "pass", "flow-multi-search passes")
		-- Round 3 #6: repeated page 1 event is ignored before page 2 arrives.
		AssertEq(RunFlow("flow-category-pages", { hasFull = false }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- repeated page 1 event ignored
			e.setBrowse(
				{ { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 5 }, { itemKey = { itemID = 2589, itemLevel = 20, itemSuffix = 0 }, minPrice = 200, totalQuantity = 3 } },
				{ { key = "i:2589", itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 100, totalQuantity = 5 }, { key = "i:2589:20", itemKey = { itemID = 2589, itemLevel = 20, itemSuffix = 0 }, minPrice = 200, totalQuantity = 3 } },
				true
			)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
		end).status, "pass", "flow-category-pages allows two levels and ignores repeated page 1")

		-- F3: 120 offers capped at 80, wrong item event ignored, real fields (unitPrice, qty, isMine).
		local offers80 = {}
		local client120 = {}
		for i = 1, 120 do
			client120[i] = { unitPrice = 100 + i, quantity = 1, containsOwnerItem = (i == 2) }
			if i <= 80 then offers80[i] = { unitPrice = 100 + i, qty = 1, isMine = (i == 2) } end
		end
		AssertEq(RunFlow("flow-offers-order", { offers = offers80, clientOffers = client120 }, function(e)
			e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 9999)
			e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
		end).status, "pass", "flow-offers-order ignores wrong item, checks qty/isMine and caps at 80")

		-- F3: refresh accepts OWNED_AUCTIONS_UPDATED; returns N/A when nothing to refresh.
		AssertEq(RunFlow("flow-refresh", nil, function(e) e.fire("OWNED_AUCTIONS_UPDATED") end).status, "pass", "flow-refresh accepts OWNED_AUCTIONS_UPDATED")
		AssertEq(RunFlow("flow-refresh", { refreshSendsNothing = true }).status, "na", "flow-refresh returns N/A when nothing to refresh")

		-- Round 3 #5: sell-read validates rule #221 when first offer is far below median (1c vs median 100c).
		AssertEq(RunFlow("flow-sell-read", {
			clientOffers = {
				{ unitPrice = 1, quantity = 1 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
			},
			offers = {
				{ unitPrice = 1, qty = 1 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
			},
			suggestedPrice = 100,
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "pass", "flow-sell-read matches rule #221 (skips 1c far-below offer)")

		AssertEq(RunFlow("flow-sell-read", { bagItems = {} }).status, "na", "flow-sell-read returns N/A when no sellable bag item")
		AssertEq(RunFlow("flow-my-auctions", nil, function(e) e.fire("OWNED_AUCTIONS_UPDATED") end).status, "pass", "flow-my-auctions passes with real id/qty/price fields")

		-- Round 3 #2: Sniper waits for busy client on follow-up search and restarts if previously active.
		local sRes, activeAfter = RunFlow("flow-sniper", { sniperStartActive = true, busyFor = 1.0 }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- sniper answer while client busy
			e.advance(1.1)
			e.pump(1.1) -- retries follow-up search once client ready
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- follow-up answer
		end)
		AssertEq(sRes.status, "pass", "flow-sniper waits for busy client on follow-up search")
		AssertTrue(activeAfter == true, "flow-sniper restarts previously active Sniper (F4)")
		AssertEq(RunFlow("flow-cleanup").status, "pass", "flow-cleanup passes")
	end)

	Test("live_tests: every F2/F4/F5/F6 defect fails its check", function()
		local function RunFlow(name, opts, drive)
			local env = MakeFlowEnv(opts)
			local code = env.ns.Registry.Resolve(name)[1].code
			env.ns.Runner.HandleCommand(code)
			if drive then drive(env) end
			local run = env.ns.Store.GetLatestRun()
			local res = run and run.results[1]
			env.restore()
			return res
		end

		AssertEq(RunFlow("flow-multi-search", { browseRaw = {}, browseItems = {} }, function(e) e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end).status, "na", "multi 0 rows is N/A, never pass")
		AssertEq(RunFlow("flow-multi-search", { browseItems = {} }, function(e) e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end).status, "fail", "multi missing row fails")
		AssertEq(RunFlow("flow-category-pages", { browseItems = {} }, function(e) e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end).status, "fail", "category Agio empty fails")
		AssertEq(RunFlow("flow-category-pages", { hasFull = false }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			e.setBrowse({ { itemKey = { itemID = 2589 }, minPrice = 100, totalQuantity = 5 }, { itemKey = { itemID = 2589 }, minPrice = 100, totalQuantity = 5 } },
				{ { itemKey = { itemID = 2589 }, minPrice = 100, totalQuantity = 5 }, { itemKey = { itemID = 2589 }, minPrice = 100, totalQuantity = 5 } }, true)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
		end).status, "fail", "doubled full key fails")
		AssertEq(RunFlow("flow-category-pages", { hasFull = false }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			e.setBrowse({ { itemKey = { itemID = 2770 }, minPrice = 200, totalQuantity = 3 } },
				{ { itemKey = { itemID = 2770 }, minPrice = 200, totalQuantity = 3 } }, true)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
		end).status, "fail", "lost key fails")
		AssertEq(RunFlow("flow-category-pages", { hasFull = false }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
		end).status, "fail", "no more rows fails")
		AssertEq(RunFlow("flow-offers-order", {
			clientOffers = { { unitPrice = 100, quantity = 5, containsOwnerItem = false }, { unitPrice = 150, quantity = 3, containsOwnerItem = true } },
			offers = { { unitPrice = 700, qty = 5, isMine = false }, { unitPrice = 150, qty = 3, isMine = true } },
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "wrong price fails")
		AssertEq(RunFlow("flow-offers-order", {
			clientOffers = { { unitPrice = 100, quantity = 5, containsOwnerItem = false }, { unitPrice = 150, quantity = 3, containsOwnerItem = true } },
			offers = { { unitPrice = 100, qty = 99, isMine = false }, { unitPrice = 150, qty = 3, isMine = true } },
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "wrong qty fails")
		AssertEq(RunFlow("flow-offers-order", {
			clientOffers = { { unitPrice = 100, quantity = 5, containsOwnerItem = false }, { unitPrice = 150, quantity = 3, containsOwnerItem = true } },
			offers = { { unitPrice = 100, isMine = false }, { unitPrice = 150, qty = 3, isMine = true } },
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "missing qty fails (never skipped)")
		AssertEq(RunFlow("flow-offers-order", {
			clientOffers = { { unitPrice = 100, quantity = 5, containsOwnerItem = false }, { unitPrice = 150, quantity = 3, containsOwnerItem = true } },
			offers = { { unitPrice = 100, qty = 5, isMine = true }, { unitPrice = 150, qty = 3, isMine = true } },
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "wrong isMine fails")
		AssertEq(RunFlow("flow-offers-order", { commOfferCount = 10 }, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "wrong offer count fails")
		AssertEq(RunFlow("flow-offers-order", { brokenSort = true }, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "broken sort fails")
		AssertEq(RunFlow("flow-refresh", { purchaseHeld = true }).status, "na", "refresh skips while purchase held (F4)")
		AssertEq(RunFlow("flow-refresh", { busy = true }, function(e) e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end).status, "na", "refresh skips while busy (F4)")
		AssertEq(RunFlow("flow-sell-read", { brokenCheapest = true }, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "wrong cheapest price fails")
		AssertEq(RunFlow("flow-sell-read", {
			clientOffers = {
				{ unitPrice = 1, quantity = 1 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
				{ unitPrice = 100, quantity = 5 },
			},
			offers = {
				{ unitPrice = 1, qty = 1 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
				{ unitPrice = 100, qty = 5 },
			},
			brokenSuggested = true,
		}, function(e) e.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2589) end).status, "fail", "suggested 1c fails against rule #221")
		AssertEq(RunFlow("flow-my-auctions", {
			ownedList = { { id = 999, qty = 5, unitPrice = 100, totalPrice = 500 } },
			clientOwned = { { auctionID = 1, quantity = 5, buyoutAmount = 100 } },
		}, function(e) e.fire("OWNED_AUCTIONS_UPDATED") end).status, "fail", "wrong owned id fails")
		AssertEq(RunFlow("flow-my-auctions", {
			ownedList = { { id = 1, qty = 99, unitPrice = 100, totalPrice = 500 } },
			clientOwned = { { auctionID = 1, quantity = 5, buyoutAmount = 100 } },
		}, function(e) e.fire("OWNED_AUCTIONS_UPDATED") end).status, "fail", "wrong owned qty fails")
		AssertEq(RunFlow("flow-my-auctions", {
			ownedList = { { id = 1, qty = 5, unitPrice = 999, totalPrice = 4995 } },
			clientOwned = { { auctionID = 1, quantity = 5, buyoutAmount = 100 } },
		}, function(e) e.fire("OWNED_AUCTIONS_UPDATED") end).status, "fail", "wrong owned price fails")
		AssertEq(RunFlow("flow-sniper", { sniperNeverAsks = true }, function(e)
			e.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- foreign answer ignored before sniper asked
			e.advance(31)
			e.pump(31)
		end).status, "fail", "sniper never asked fails")
		AssertEq(RunFlow("flow-cleanup", { waitingUser = true }).status, "fail", "leftover waiting request fails")
		AssertEq(RunFlow("flow-search-text", nil, function(e) e.fire("AUCTION_HOUSE_CLOSED") end).status, "stopped", "AH close stops cleanly")

		-- F5: finishing while a flow waits records unfinished flows as "not run".
		local env = MakeFlowEnv({ ahOpen = true })
		local shown = nil
		env.ns.ReportWindow.Show = function(txt) shown = txt end
		env.ns.Runner.HandleCommand("") -- starts recorder + flows (waits on flow-search-text)
		env.ns.Runner.HandleCommand("") -- finishes early
		AssertTrue(shown ~= nil and shown:find("not run", 1, true) ~= nil, "unfinished flows listed as not run (F5)")
		env.restore()

		-- With AH closed, bare /ag qa skips flows and tells the player to open the AH.
		local closedEnv = MakeFlowEnv({ ahOpen = false })
		local out = closedEnv.ns.Runner.HandleCommand("")
		AssertTrue(out:find("Auction House", 1, true) ~= nil or out:find("Casa de Subastas", 1, true) ~= nil, "hints to open AH for flows")
		closedEnv.restore()
	end)

end
