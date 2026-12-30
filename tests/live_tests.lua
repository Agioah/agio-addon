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
			for _, fnName in ipairs(forbidden) do
				AssertTrue(text:find("%f[%w_]" .. fnName .. "%f[^%w_]") == nil,
					path .. " must not reference forbidden client function " .. fnName)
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
		}
		local ns, restore = LoadLiveTests({ RegisterSlashCommand = function() return true end }, {})
		local seenCodes = {}
		local checks = ns.Registry.Checks()
		AssertEq(#checks, 6, "6 checks registered")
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
		AssertTrue(oldOut:find("new code", 1, true) ~= nil or oldOut:find("codigo nuevo", 1, true) ~= nil,
			"old code shows new code hint")

		-- Unknown name close to an existing check also hints.
		local closeOut = ns.Runner.HandleCommand("lists-untouch")
		AssertTrue(closeOut:find("new code", 1, true) ~= nil or closeOut:find("codigo nuevo", 1, true) ~= nil,
			"close unknown token hints")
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
		local combatOut = ns.Runner.HandleCommand("all")
		AssertTrue(combatOut:lower():find("combat", 1, true) ~= nil, "combat refuses run")
		restore()
	end)

	-- ---------------------------------------------------------------------------
	-- 7. Checks against fake current Agio, broken copies, and old Agio (no WouldLoseChanges)
	-- ---------------------------------------------------------------------------

	local function MakeFakeUI(options)
		local modal = {
			shown = false,
			titleFs = { GetText = function() return "Reset list?" end },
			msgFs = { GetText = function() return options.modalMsg or "" end },
			cancelBtn = nil,
		}
		modal.cancelBtn = {
			_label = { GetText = function() return "Cancel" end },
			GetScript = function(_, s)
				if s == "OnClick" then
					return function()
						modal.shown = false
						if options.onCancel then options.onCancel() end
					end
				end
				return nil
			end,
			GetChildren = function() return end,
		}
		modal.IsShown = function() return modal.shown end
		modal.GetRegions = function() return modal.titleFs, modal.msgFs end
		modal.GetChildren = function() return modal.cancelBtn end

		local ticked = {}
		local function MakeCard(key)
			return {
				_readyLists = key,
				GetScript = function(_, s)
					if s == "OnClick" then
						return function() ticked[key] = not ticked[key] or nil end
					end
					return nil
				end,
				GetChildren = function() return end,
			}
		end
		local loadBtn = {
			_readyLists = "load",
			GetScript = function(_, s)
				if s == "OnClick" then
					return function()
						options.onLoad(ticked, modal)
					end
				end
				return nil
			end,
			GetChildren = function() return end,
		}
		local c1, c2, c3 = MakeCard("raid_consumes"), MakeCard("dungeon_healer"), MakeCard("dungeon_tank")
		local frame = {
			Show = function()
				for k in pairs(ticked) do ticked[k] = nil end
			end,
			Hide = function() end,
			IsShown = function() return true end,
			GetRegions = function() return end,
			GetChildren = function() return c1, c2, c3, loadBtn, modal end,
		}
		return frame, modal
	end

	local function MakeFakeAgio(options)
		local lists = {
			{ key = "raid_consumes", name = "Raid Consumes", items = { 1001, 1002 } },
			{ key = "dungeon_healer", name = "Dungeon Healer", items = { 2001 } },
			{ key = "dungeon_tank", name = "Dungeon Tank", items = { 3001 } },
		}
		local byKey = {}
		for i = 1, #lists do byKey[lists[i].key] = lists[i] end
		local db = { shoppingLists = {}, shoppingListPresets = {} }
		local frame = MakeFakeUI(options)
		local prebuilt = {
			Catalog = function() return lists end,
			ByKey = function(k) return byKey[k] end,
			FindList = function(store, k)
				local listId = "preset:" .. k
				for i = 1, #(store.shoppingLists or {}) do
					if store.shoppingLists[i].id == listId then return store.shoppingLists[i] end
				end
				return nil
			end,
			Import = function(store, keys)
				store.shoppingLists = store.shoppingLists or {}
				for i = 1, #keys do
					local p = byKey[keys[i]]
					if p then
						local items = {}
						for j = 1, #p.items do items[j] = { id = p.items[j] } end
						store.shoppingLists[#store.shoppingLists + 1] = { id = "preset:" .. p.key, name = p.name, items = items }
					end
				end
				return #keys
			end,
		}
		if not options.oldAgio then
			prebuilt.WouldLoseChanges = function(store, k)
				local p = byKey[k]
				local l = prebuilt.FindList(store, k)
				if not p or not l then return false end
				return #l.items ~= #p.items
			end
		end
		local agio = {
			db = db,
			PrebuiltLists = prebuilt,
			RegisterSlashCommand = function() return true end,
			UI = {
				ConfigText = function(key)
					if key == "cfg_lists_reset_title" then return "Reset list?" end
					if key == "cfg_cancel" then return "Cancel" end
					return key
				end,
				OpenConfig = function() end,
				ConfigWindow = {
					RevealZone = function() end,
					SelectPage = function() end,
					GetFrame = function() return frame end,
				},
			},
			MODULES = {
				BuyLists = { LabelOf = function(l) return l.name or l.id end },
			},
		}
		return agio, db
	end

	Test("live_tests: lists checks pass on good Agio, return N/A on old Agio, and fail on broken copy", function()
		-- Good Agio
		local agio, db = MakeFakeAgio({
			onLoad = function(ticked, modal)
				local names = {}
				for _, p in ipairs({ "raid_consumes", "dungeon_healer", "dungeon_tank" }) do
					if ticked[p] then
						local l = _G.Agio.PrebuiltLists.FindList(_G.Agio.db, p)
						if l and _G.Agio.PrebuiltLists.WouldLoseChanges(_G.Agio.db, p) then
							names[#names + 1] = l.name
						end
					end
				end
				if #names > 0 then
					local msg = "Reset: " .. table.concat(names, ", ")
					modal.msgFs = { GetText = function() return msg end }
					modal.shown = true
				end
			end,
		})
		local ns, restore = LoadLiveTests(agio, db)
		local _, saved = ns.Runner.RunChecks(ns.Registry.Resolve("lists"))
		AssertEq(saved.totals.pass, 2, "both lists checks pass on good Agio")
		AssertTrue(saved.fingerprintOk, "fingerprint intact")
		restore()

		-- Old Agio without WouldLoseChanges -> N/A
		local oldAgio, oldDb = MakeFakeAgio({ oldAgio = true, onLoad = function() end })
		local nsOld, restoreOld = LoadLiveTests(oldAgio, oldDb)
		local _, savedOld = nsOld.Runner.RunChecks(nsOld.Registry.Resolve("lists"))
		AssertEq(savedOld.totals.na, 2, "both lists checks report N/A without WouldLoseChanges")
		restoreOld()

		-- Broken copy: confirmation names every list
		local badAgio, badDb = MakeFakeAgio({
			onLoad = function(_, modal)
				modal.msgFs = { GetText = function() return "Reset: Raid Consumes, Dungeon Healer, Dungeon Tank" end }
				modal.shown = true
			end,
		})
		local nsBad, restoreBad = LoadLiveTests(badAgio, badDb)
		local _, savedBad = nsBad.Runner.RunChecks(nsBad.Registry.Resolve("lists"))
		AssertEq(savedBad.totals.fail, 2, "broken copy fails both lists checks")
		restoreBad()
	end)

	Test("live_tests: config-memory passes on stable memory and fails on steady growth", function()
		local agio, db = MakeFakeAgio({ onLoad = function() end })
		local ns, restore = LoadLiveTests(agio, db)
		local chk = ns.Registry.Resolve("config-memory")[1]

		local stable = { 1000, 1050, 1020, 1018, 1024, 1022, 1026, 1020, 1025, 1028 }
		local resOk = ns.Runner.RunOne(chk, { readMemoryKB = function(r) return stable[r] end })
		AssertEq(resOk.status, "pass", "stable memory passes")

		local growing = { 1000, 1020, 1040, 1070, 1100, 1130, 1160, 1190, 1220, 1250 }
		local resFail = ns.Runner.RunOne(chk, { readMemoryKB = function(r) return growing[r] end })
		AssertEq(resFail.status, "fail", "steady memory growth fails")
		restore()
	end)

	Test("live_tests: scan checks require 30s double confirmation and catch broken scan-complete behavior", function()
		local remCooldown = 0
		local prevCompleteAt = 1700000000
		local curCompleteAt = prevCompleteAt
		local scanAgio = {
			db = {},
			RegisterSlashCommand = function() return true end,
			AH = {
				GetOpenHouseKey = function() return "1.0.a" end,
				Gate = { IsAHOpen = function() return true end },
			},
			HouseLatest = { GetFullScanAt = function() return curCompleteAt end },
			AuctionScanner = {
				COOLDOWN_SEC = 900,
				StartFullScan = function() return true, 0 end,
				GetFullScanStatus = function() return { state = "idle", remainingCooldown = remCooldown } end,
			},
		}
		local ns, restore = LoadLiveTests(scanAgio, scanAgio.db)
		local waitingChk = ns.Registry.Resolve("scan-close-waiting")[1]
		local arrivingChk = ns.Registry.Resolve("scan-close-arriving")[1]

		-- Double confirmation required before running scan check via /ag qa <code>.
		local ask = ns.Runner.HandleCommand(waitingChk.code)
		AssertTrue(ask:find("30 s", 1, true) ~= nil, "first call asks for confirmation within 30 s")
		ns.Runner.ResetPendingConfirm()

		-- scan-close-waiting passes when cooldown counts from start.
		local okWait = ns.Runner.RunOne(waitingChk, { closeAH = function() remCooldown = 899 end })
		AssertEq(okWait.status, "pass", "scan-close-waiting passes when cooldown is ~900s")

		-- scan-close-arriving fails on broken copy that marks partial scan complete.
		local badArr = ns.Runner.RunOne(arrivingChk, {
			ignoreCooldown = true,
			lastOutcome = "done",
			simulateFirstRowsAndClose = function() curCompleteAt = 1700000500 end,
		})
		AssertEq(badArr.status, "fail", "broken scan marked complete fails")

		-- scan-close-arriving passes when not marked complete and date kept.
		curCompleteAt = prevCompleteAt
		local okArr = ns.Runner.RunOne(arrivingChk, {
			ignoreCooldown = true,
			lastOutcome = "cancelled",
			simulateFirstRowsAndClose = function() end,
		})
		AssertEq(okArr.status, "pass", "scan-close-arriving passes when date kept and not done")
		restore()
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
end
