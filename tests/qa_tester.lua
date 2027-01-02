-- Tests of the QA tester (Agio_QA, development only). Static guards read the packaging and the addon sources;
-- behaviour tests run the catalog on the real stores of this harness and check that nothing sample is ever saved.
-- Loaded by tests/run.lua before the sandbox seals io (the guards read files). It loads the QA addon's own files first.
return function(Test, AssertEq, AssertTrue)
	local QA_DIR = "Agio_QA"
	-- The QA addon's files in its TOC order (the TOC is the source of the list, read below).
	local QA_FILES = {}

	local function ReadText(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end

	-- The TOC lists the addon's files; the tester loads them in that order (the core never loads them on its own).
	for line in ReadText(QA_DIR .. "/Agio_QA.toc"):gmatch("[^\n]+") do
		local entry = line:gsub("^%s+", ""):gsub("%s+$", "")
		if entry:match("%.lua$") then
			QA_FILES[#QA_FILES + 1] = QA_DIR .. "/" .. entry:gsub("\\", "/")
		end
	end
	AssertTrue(#QA_FILES >= 5, "the QA TOC lists its files")
	for i = 1, #QA_FILES do
		assert(loadfile(QA_FILES[i]), "cannot load " .. QA_FILES[i])()
	end
	local Agio = _G.Agio
	local QA = Agio.QA
	AssertTrue(QA ~= nil and #QA.Catalog > 0, "the QA catalog is loaded")

	-- Serialises a value with sorted keys (the contents of a store, for the identity checks).
	local function Dump(v, seen, depth)
		depth = depth or 0
		if type(v) ~= "table" then
			return type(v) .. ":" .. tostring(v)
		end
		if seen[v] or depth > 14 then
			return "<ref>"
		end
		seen[v] = true
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, k in ipairs(keys) do
			parts[#parts + 1] = tostring(k) .. "=" .. Dump(v[k], seen, depth + 1)
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ",") .. "}"
	end

	-- The real stores a test must never change: Agio.db (without windowLayout, where the tester keeps its own state), the
	-- accounting store, the shopping lists and the farm store.
	local function IsEmptyTable(v)
		return type(v) == "table" and next(v) == nil
	end
	--- True when v is a table whose every value has the type (a default list or map of one kind).
	local function AllOf(v, valueType)
		if type(v) ~= "table" then
			return false
		end
		for _, value in pairs(v) do
			if type(value) ~= valueType then
				return false
			end
		end
		return true
	end
	-- The keys a module creates empty on its first use (the window or the read does the same in the real client), with the
	-- check that proves the value is still empty. Any other new key, or a new key with content, fails the test.
	local FIRST_USE = {
		vendorSold = IsEmptyTable,
		-- The core's latest-price map, created empty on first use of the price engine (no price read yet).
		latestPrices = function(v)
			return type(v) == "table" and IsEmptyTable(v.items)
		end,
		inventory = function(v)
			return type(v) == "table" and IsEmptyTable(v.chars)
		end,
		-- The Auction House offer columns, written by the configuration page on its first open (the defaults): a map of
		-- booleans, and an order that lists column keys only.
		offerColumns = function(v)
			return AllOf(v, "boolean")
		end,
		offerColumnOrder = function(v)
			return AllOf(v, "string")
		end,
	}

	local function Snapshot()
		Agio.db = Agio.db or {}
		-- The connected character is registered at login by the client too (accountCharacters): the snapshot starts after it.
		if Agio.Characters and Agio.Characters.RegisterCurrent then
			Agio.Characters.RegisterCurrent()
		end
		local db = Agio.db
		-- The text of every key of Agio.db except the window state. A key that was not there before may only appear as one of
		-- the first-use values below; a key that was there must keep its text.
		local keys, values = {}, {}
		for k, v in pairs(db) do
			if k ~= "windowLayout" then
				keys[k] = Dump(v, {})
				values[k] = v
			end
		end
		return {
			db = db,
			accounting = db.accounting,
			lists = db.shoppingLists,
			farm = _G.AgioFarmDB,
			keys = keys,
			values = values,
			accountingText = Dump(db.accounting, {}),
			listsText = Dump(db.shoppingLists, {}),
			farmText = Dump(_G.AgioFarmDB, {}),
		}
	end

	local function SameStores(a, b, label)
		AssertEq(a.db, b.db, label .. ": Agio.db is the same table")
		AssertEq(a.accounting, b.accounting, label .. ": the accounting store is the same table")
		AssertEq(a.lists, b.lists, label .. ": the shopping lists are the same table")
		AssertEq(a.farm, b.farm, label .. ": the farm store is the same table")
		for k, text in pairs(a.keys) do
			AssertEq(b.keys[k], text, label .. ": Agio.db." .. tostring(k) .. " is unchanged")
		end
		for k in pairs(b.keys) do
			if a.keys[k] == nil then
				local check = FIRST_USE[k]
				AssertTrue(check ~= nil and check(b.values[k]), label .. ": Agio.db." .. tostring(k) .. " is new and not an empty first-use value")
			end
		end
		AssertEq(a.accountingText, b.accountingText, label .. ": accounting contents are unchanged")
		AssertEq(a.listsText, b.listsText, label .. ": shopping list contents are unchanged")
		AssertEq(a.farmText, b.farmText, label .. ": farm contents are unchanged")
	end

	local function IndexOf(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		return nil
	end

	-- ---------------------------------------------------------------------------
	-- Static guards: packaging, the TOC and the deployable modules
	-- ---------------------------------------------------------------------------

	Test("QA: the release ZIP never includes Agio_QA (named exclusion, a guard on the staging folder)", function()
		local zip = ReadText("../scripts/build-release-zip.ps1")
		local block = zip:match("%$ExcludedModules = @%((.-)%)")
		AssertTrue(block ~= nil and block:find('"Agio_QA"', 1, true) ~= nil, "the exclusion list names Agio_QA")
		local modules = ReadText("../scripts/release-modules.txt")
		AssertTrue(zip:find("Get-AgioReleaseModules", 1, true) ~= nil and modules:find("Agio_QA", 1, true) == nil, "the release module list does not name it")
		AssertTrue(zip:find("Development-only module in the release staging folder", 1, true) ~= nil,
			"the staging folder is checked for the excluded modules")
		local guardAt = zip:find("foreach ($mod in $ExcludedModules)", 1, true)
		local archiveAt = zip:find("Compress-Archive", 1, true)
		AssertTrue(guardAt ~= nil and archiveAt ~= nil and guardAt < archiveAt, "the guard runs before the archive is built")
	end)

	Test("QA: scripts/deploy.ps1 copies Agio_QA only with -Dev and removes a stale copy without it", function()
		local deploy = ReadText("../scripts/deploy.ps1")
		AssertTrue(deploy:find("$DevOnlyModules = @('Agio_QA')", 1, true) ~= nil, "the QA addon is a development-only module")
		local modules = ReadText("../scripts/release-modules.txt")
		AssertTrue(deploy:find("Get-AgioReleaseModules", 1, true) ~= nil and modules:find("Agio_QA", 1, true) == nil, "the plain module list does not name it")
		AssertTrue(deploy:find("$Wanted = @($DeployableModules + $DevOnlyModules)", 1, true) ~= nil,
			"the copy happens inside the -Dev branch")
		AssertTrue(deploy:find("REMOVED_NOT_IN_BUILD", 1, true) ~= nil, "a plain deploy removes a stale copy")
		local mise = ReadText("../mise.toml")
		local dev = mise:match('%[tasks%.deploy%](.-)\n%[') or ""
		AssertTrue(dev:find("scripts/deploy.ps1 -Dev", 1, true) ~= nil, "mise deploy deploys with -Dev (the QA addon comes with it)")
		local prod = mise:match('%[tasks%."deploy:release"%](.-)\n%[') or ""
		AssertTrue(prod ~= "" and prod:find("-Dev", 1, true) == nil, "the release deploy never passes -Dev")
	end)

	Test("QA: scripts/check.lua checks the QA addon, and its TOC is LoadOnDemand with the expected dependencies", function()
		local check = ReadText("../scripts/check.lua")
		AssertTrue(check:find('"Agio_QA/Agio_QA.toc"', 1, true) ~= nil, "check.lua reads the QA TOC")
		local toc = ReadText(QA_DIR .. "/Agio_QA.toc")
		AssertTrue(toc:find("## LoadOnDemand: 1", 1, true) ~= nil, "the addon is load on demand")
		AssertTrue(toc:find("## Dependencies: Agio\n", 1, true) ~= nil, "it depends on Agio")
		local optional = toc:match("## OptionalDeps: ([^\n]+)")
		AssertTrue(optional ~= nil, "it lists its optional window modules")
		for _, mod in ipairs({ "Agio_AH", "Agio_Accounting", "Agio_Mail", "Agio_Farm",
			"Agio_Professions", "Agio_Tooltips" }) do
			AssertTrue(optional:find(mod, 1, true) ~= nil, "optional dependency " .. mod)
		end
		-- Its only saved variable is the capture run's metadata, read by the offline viewer (#95).
		local saved = toc:match("## SavedVariables: ([^\n]+)")
		AssertEq(saved, "AgioQADB", "the addon saves only the capture run (AgioQADB)")
	end)

	Test("QA: no deployable module but Agio_QA references the QA addon, its fixtures or any sample data (except the core's QA loader)", function()
		local pipe = assert(io.popen('git ls-files --cached --others --exclude-standard -- "Agio*/*" 2>&1'), "git is needed")
		local offenders = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			-- A plain prefix test: "-" in the folder name is a pattern character to find().
			local inQA = path:sub(1, #QA_DIR + 1) == QA_DIR .. "/"
			if not inQA and (path:match("%.lua$") or path:match("%.toc$") or path:match("%.ps1$")) then
				local fh = io.open(path, "rb")
				if fh then
					local text = fh:read("*a")
					fh:close()
					if text:find("Agio_QA", 1, true) then
						offenders[#offenders + 1] = path
					end
					if text:find("Agio_QA/", 1, true) or text:find("Core/Fixtures", 1, true)
						or text:find("QA.Fixtures", 1, true) then
						offenders[#offenders + 1] = path .. " (QA files)"
					end
					-- Sample or fixture data (any spelling the tester could use) is for Agio_QA alone.
					local lower = text:lower()
					if lower:find("fixture", 1, true) or lower:find("sample data", 1, true)
						or text:find("MockData", 1, true) or text:find("MOCK_MODE", 1, true) then
						offenders[#offenders + 1] = path .. " (sample or fixture data)"
					end
				end
			end
		end
		pipe:close()
		AssertEq(#offenders, 0, "deployable modules naming the QA addon: " .. table.concat(offenders, ", "))
		-- The core names no QA module: the tester is found by its TOC field (X-Agio-DevTool) and loaded by the dev tool loader.
		local init = ReadText("Agio/Core/Init.lua")
		AssertEq(select(2, init:gsub("Agio_QA", "")), 0, "the core names no QA addon")
		AssertEq(select(2, init:gsub("Agio%.QA", "")), 0, "the core names no QA namespace")
		AssertTrue(ReadText("Agio_QA/Agio_QA.toc"):find("## X-Agio-DevTool: qa", 1, true) ~= nil,
			"the tester declares itself as the dev tool qa in its TOC")
	end)

	Test("QA: the QA addon names no mock data (its samples are the fixtures of Core/Fixtures.lua only)", function()
		for _, file in ipairs(QA_FILES) do
			local text = ReadText(file)
			AssertTrue(text:find("MockData", 1, true) == nil, file .. " names MockData")
			AssertTrue(text:find("MOCK_MODE", 1, true) == nil, file .. " names MOCK_MODE")
			AssertTrue(text:find("print(", 1, true) == nil, file .. " prints to chat")
		end
	end)

	Test("QA: every test name has its es and en texts, and the test ids are unique", function()
		local strings = ReadText("Agio_QA/Core/Strings.lua")
		local seen = {}
		for i = 1, #QA.Catalog do
			local test = QA.Catalog[i]
			AssertTrue(seen[test.id] == nil, "duplicate test id " .. test.id)
			seen[test.id] = true
			local line = strings:match("\n%s*" .. test.name .. " = (%b{})")
			AssertTrue(line ~= nil, "no texts for " .. test.name)
			AssertTrue(line:find("es = ", 1, true) ~= nil and line:find("en = ", 1, true) ~= nil,
				test.name .. " has es and en")
		end
	end)

	-- The QA tester has no slash command in any build. It opens from code (QA.Open) in a development build.
	-- ---------------------------------------------------------------------------

	Test("QA: /agio qa is gone in every build: nothing is loaded and it answers with the help text", function()
		local saved = { dev = Agio.DEV_MODE, load = _G.C_AddOns and _G.C_AddOns.LoadAddOn, chat = _G.DEFAULT_CHAT_FRAME }
		local loads, printed = {}, {}
		_G.C_AddOns = _G.C_AddOns or {}
		_G.C_AddOns.LoadAddOn = function(name)
			loads[#loads + 1] = name
			return true
		end
		_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) printed[#printed + 1] = msg end }
		for _, devMode in ipairs({ false, true }) do
			Agio.DEV_MODE = devMode
			printed = {}
			Agio.HandleSlashCommand("qa")
			AssertEq(#loads, 0, "/agio qa never loads Agio_QA (dev " .. tostring(devMode) .. ")")
			AssertEq(#printed, 1, "the answer is one line of slash output (dev " .. tostring(devMode) .. ")")
			AssertTrue(printed[1]:find(Agio.Strings.T("slash", "help"), 1, true) ~= nil,
				"the answer is the help text, the same as for an unknown subcommand (dev " .. tostring(devMode) .. ")")
		end
		Agio.DEV_MODE = saved.dev
		_G.C_AddOns.LoadAddOn = saved.load
		_G.DEFAULT_CHAT_FRAME = saved.chat
		AssertEq(Agio.moduleSlashCommands["qa"], nil, "no module registers a qa subcommand")
	end)

	Test("QA: the tester keeps its code entry point, QA.Open, for a development build", function()
		AssertEq(type(QA.Open), "function", "QA.Open is the entry point the tester is opened with from code")
	end)

	Test("QA: the minimap menu offers the QA tester only in a development build", function()
		local saved = {
			dev = Agio.DEV_MODE,
			list = Agio.AddonsAdapter.ListInstalled,
			meta = Agio.AddonsAdapter.Metadata,
		}
		local opened = 0
		local ok, err = pcall(function()
			Agio.AddonsAdapter.ListInstalled = function()
				return { { name = "Agio_QA", title = "QA" } }
			end
			Agio.AddonsAdapter.Metadata = function(_, field)
				if field == "X-Agio-DevTool" then
					return "qa"
				elseif field == "X-Agio-DevTool-Menu" then
					return "QA"
				end
				return nil
			end
			Agio.DEV_MODE = true
			local dev = Agio.DevTools.MenuEntries()
			AssertEq(#dev, 1, "the dev build offers one dev tool entry")
			AssertEq(dev[1].key, "qa", "the QA TOC declares the qa dev tool key")
			AssertEq(dev[1].label, "QA", "the QA TOC declares the menu label")
			AssertTrue(Agio.DevTools.Register("qa_probe", function() opened = opened + 1 end), "an opener registers")
			AssertTrue(Agio.DevTools.Open("qa_probe"), "the opener opens")
			AssertEq(opened, 1, "the registered opener ran")
			Agio.DevTools.openers["qa_probe"] = nil
			local found = false
			for _, item in ipairs(Agio.UI.MinimapMenu.Items()) do
				if item.key == "devtool_qa" then
					found = item.label == "QA"
				end
			end
			AssertTrue(found, "the minimap menu lists the QA entry in a dev build")
			Agio.DEV_MODE = false
			AssertEq(#Agio.DevTools.MenuEntries(), 0, "a player build offers no dev tool entries")
			for _, item in ipairs(Agio.UI.MinimapMenu.Items()) do
				AssertTrue(item.key ~= "devtool_qa", "a player build never lists the QA entry")
			end
		end)
		Agio.DEV_MODE = saved.dev
		Agio.AddonsAdapter.ListInstalled = saved.list
		Agio.AddonsAdapter.Metadata = saved.meta
		Agio.DevTools.openers["qa_probe"] = nil
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- Behaviour: the sample data stays in throwaway tables and the real stores are restored
	-- ---------------------------------------------------------------------------

	Test("QA: every test, then Close, leaves Agio.db, the accounting store, the lists and the farm store as they were", function()
		Agio.db = Agio.db or {}
		for i = 1, #QA.Catalog do
			local before = Snapshot()
			QA.RunTest(i)
			QA.Close()
			SameStores(before, Snapshot(), "test " .. QA.Catalog[i].id)
		end
	end)

	Test("QA: while the accounting test runs its sample goes into a throwaway store, the real one is untouched", function()
		Agio.db = Agio.db or {}
		local index = IndexOf("accounting_data")
		AssertTrue(index ~= nil, "the accounting test exists")
		local realAccounting = Agio.db.accounting
		local realText = Dump(realAccounting, {})
		QA.RunTest(index)
		AssertTrue(Agio.db.accounting ~= realAccounting, "the test runs on its own accounting store")
		AssertEq(Dump(realAccounting, {}), realText, "the real accounting store was not written")
		QA.Close()
		AssertEq(Agio.db.accounting, realAccounting, "Close puts the real accounting store back")
	end)

	-- ---------------------------------------------------------------------------
	-- Auction House samples: the Buy test shows a sample price history and sample offers, and Close takes both away. The Auction
	-- House window is a named global only in the client and in scripts/ui_smoke.lua, so the selection of the views is checked there.
	-- ---------------------------------------------------------------------------

	-- The saved layout without the tester's own state (the tester writes its index there while a test runs).
	local function LayoutText(layout)
		local copy = {}
		for k, v in pairs(layout or {}) do
			if k ~= "qa" then
				copy[k] = v
			end
		end
		return Dump(copy, {})
	end

	local function CopyOf(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, x in pairs(v) do
			out[k] = CopyOf(x)
		end
		return out
	end

	-- A frame of the client surface for the prototype tests, used only when no earlier test installed one: any method is
	-- accepted and does nothing, except the ones that keep a frame's size, scale and anchors and the numbers a window reads.
	local function GeoFrame(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {}, _w = 200, _h = 100, _scale = 1, _points = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function(s) return GeoFrame("Texture", s) end
				elseif k == "IsShown" or k == "IsVisible" then
					return function(s) return s._shown end
				elseif k == "Show" then
					return function(s) s._shown = true end
				elseif k == "Hide" then
					return function(s) s._shown = false end
				elseif k == "SetText" then
					return function(s, v) s._text = tostring(v or "") end
				elseif k == "GetText" then
					return function(s) return s._text end
				elseif k == "SetScript" then
					return function(s, ev, fn) s._scripts[ev] = fn end
				elseif k == "GetParent" then
					return function(s) return s._parent end
				elseif k == "SetSize" then
					return function(s, a, b) s._w, s._h = a, b end
				elseif k == "SetWidth" then
					return function(s, a) s._w = a end
				elseif k == "SetHeight" then
					return function(s, b) s._h = b end
				elseif k == "GetWidth" then
					return function(s) return s._w end
				elseif k == "GetHeight" then
					return function(s) return s._h end
				elseif k == "SetScale" then
					return function(s, v) s._scale = v end
				elseif k == "GetScale" then
					return function(s) return s._scale end
				elseif k == "GetEffectiveScale" then
					return function(s)
						local p = s._parent
						return s._scale * ((p and p.GetEffectiveScale and p:GetEffectiveScale()) or 1)
					end
				elseif k == "ClearAllPoints" then
					return function(s) s._points = {} end
				elseif k == "SetPoint" then
					return function(s, point, rel, relPoint, x, y)
						s._points[#s._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
					end
				elseif k == "GetNumPoints" then
					return function(s) return #s._points end
				elseif k == "GetPoint" then
					return function(s, i)
						local p = s._points[i or 1]
						if p then
							return p[1], p[2], p[3], p[4], p[5]
						end
						return nil
					end
				elseif k == "GetStringWidth" then
					return function() return 60 end
				elseif k == "GetStringHeight" then
					return function() return 12 end
				elseif k == "GetLeft" or k == "GetBottom" or k == "GetRight" or k == "GetTop" then
					return function() return 100 end
				elseif k == "GetFrameLevel" or k == "GetID" then
					return function() return 1 end
				elseif k == "GetAlpha" then
					return function() return 1 end
				end
				return function() end
			end,
		})
	end

	-- Installs the client surface the Auction House needs, when no earlier test left one: returns the function that puts back
	-- what it found (the frames built meanwhile stay, as the window module keeps its frame).
	local function InstallSurface()
		local saved = { _G.CreateFrame, _G.UIParent }
		if not _G.CreateFrame then
			_G.CreateFrame = function(kind, _, parent) return GeoFrame(kind, parent) end
		end
		if not _G.UIParent then
			_G.UIParent = GeoFrame("Frame", nil)
		end
		return function()
			_G.CreateFrame, _G.UIParent = saved[1], saved[2]
		end
	end

	-- Keeps the size and the scale of a frame that an earlier test built with a stub that ignores them, for the length of this
	-- test. The returned function removes the overrides.
	local function TrackGeometry(frame)
		local state = { w = frame:GetWidth(), h = frame:GetHeight(), scale = frame:GetScale() or 1 }
		rawset(frame, "SetSize", function(_, w, h) state.w, state.h = w, h end)
		rawset(frame, "GetWidth", function() return state.w end)
		rawset(frame, "GetHeight", function() return state.h end)
		rawset(frame, "SetScale", function(_, s) state.scale = s end)
		rawset(frame, "GetScale", function() return state.scale end)
		rawset(frame, "GetEffectiveScale", function() return state.scale * _G.UIParent:GetEffectiveScale() end)
		-- The edges the capture reads: the window's place, held at the origin of the test's screen.
		rawset(frame, "GetLeft", function() return 100 end)
		rawset(frame, "GetBottom", function() return 100 end)
		return function()
			for _, k in ipairs({ "SetSize", "GetWidth", "GetHeight", "SetScale", "GetScale", "GetEffectiveScale", "GetLeft", "GetBottom" }) do
				rawset(frame, k, nil)
			end
		end
	end

	local RANGES = { "1D", "7D", "30D", "90D" }

	Test("QA: the Buy test leaves the real stores unchanged after Close (the sample lists, history and offers are swapped back)", function()
		Agio.db = Agio.db or {}
		local before = Snapshot()
		local lists = Agio.db.shoppingLists
		QA.RunTest(IndexOf("ah_buy_rows"))
		QA.Close()
		SameStores(before, Snapshot(), "ah_buy_rows")
		AssertTrue(Agio.db.shoppingLists == lists, "the real buy lists store is the same table")
	end)

	Test("QA: while the Buy test runs, the first sample item has a sample history for every range, and Close puts the real one back", function()
		Agio.db = Agio.db or {}
		local realHistory = Agio.History365
		local key = "i:" .. QA.Fixtures.SELECTED.id
		-- The Auction House needs the client's frames: an earlier test's stub, or a stand-in when this test runs alone.
		local undoSurface = InstallSurface()
		QA.RunTest(IndexOf("ah_buy_rows"))
		undoSurface()
		AssertTrue(QA.active.status ~= "error", "the Buy test did not raise an error")
		AssertTrue(Agio.History365 ~= realHistory, "the test runs on its own history stand-in")
		for _, range in ipairs(RANGES) do
			local points = Agio.PriceEngine.GetSeries(key, range)
			AssertTrue(#points >= 2, range .. " has at least two points, got " .. #points)
		end
		local sampleText = Dump(Agio.PriceEngine.GetSeries(key, "1D"), {})
		QA.Close()
		AssertTrue(Agio.History365 == realHistory, "Close puts the real price history back")
		local direct = realHistory and realHistory.GetSeries and realHistory.GetSeries(key, "1D") or {}
		AssertEq(Dump(Agio.PriceEngine.GetSeries(key, "1D"), {}), Dump(direct, {}), "after Close the chart reads the real history")
		AssertTrue(Dump(direct, {}) ~= sampleText, "the real history is not the sample history")
	end)

	Test("QA: while an auction sample test runs every auction write is refused, and Close puts the real calls back", function()
		Agio.db = Agio.db or {}
		local undoSurface = InstallSurface()
		Agio.AH = Agio.AH or {}
		local savedApi = Agio.AH.Api
		local real = {}
		local calls = 0
		local api = {}
		local names = { "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelAuction", "PostCommodity", "PostItem" }
		for _, name in ipairs(names) do
			real[name] = function()
				calls = calls + 1
				return true
			end
			api[name] = real[name]
		end
		-- The read-only side of the API: the views refresh with no auction house open (Categorías is the default tab, D16).
		api.IsAvailable = function() return false end
		Agio.AH.Api = api
		for _, id in ipairs({ "ah_buy_rows", "ah_sell_tab", "ah_sniper_tab" }) do
			QA.RunTest(IndexOf(id))
			if QA.active.status ~= "notice" or Agio.AH.Api.PlaceBid ~= real.PlaceBid then
				for _, name in ipairs(names) do
					AssertEq(Agio.AH.Api[name](1, 1), false, id .. ": " .. name .. " is refused while the samples show")
				end
			end
			QA.Close()
			for _, name in ipairs(names) do
				AssertTrue(Agio.AH.Api[name] == real[name], id .. ": Close puts the real " .. name .. " back")
			end
		end
		Agio.AH.Api = savedApi
		undoSurface()
		AssertEq(calls, 0, "no sample test reached a real auction write")
	end)

	Test("QA: the sample item names follow the language Agio shows: the prototype's Spanish name in es, the English client name in en", function()
		local Fixtures = QA.Fixtures
		local strings = Agio.Strings
		local realLang = strings.Lang
		local sample = Fixtures.SELECTED
		local function NameIn(lang)
			strings.Lang = function()
				return lang
			end
			local item = Fixtures.Item(sample)
			local lookup = Fixtures.ItemNameOf(sample.id)
			strings.Lang = realLang
			return item.name, lookup
		end
		local esName, esLookup = NameIn("es")
		local enName, enLookup = NameIn("en")
		AssertEq(esName, "Tela rúnica", "the Buy item row shows the Spanish name in es")
		AssertEq(enName, "Runecloth", "the Buy item row shows the English name in en")
		AssertEq(esLookup, "Tela rúnica", "the name lookup answers the Spanish name in es")
		AssertEq(enLookup, "Runecloth", "the name lookup answers the English name in en")
		AssertEq(Fixtures.ItemNameOf(1), nil, "an item that is not a sample keeps the client's name")
	end)

	Test("QA: Categories of the Buy list are the prototype's tree, named in the language shown, with the client's classes as filters", function()
		local Fixtures = QA.Fixtures
		local strings = Agio.Strings
		local realLang = strings.Lang
		local function TreeIn(lang)
			strings.Lang = function()
				return lang
			end
			local tree = Fixtures.CategoryTree()
			strings.Lang = realLang
			return tree
		end
		local es = TreeIn("es")
		local en = TreeIn("en")
		AssertEq(#es, 8, "the prototype's eight categories")
		AssertEq(es[1].name, "Armas", "Weapons in es")
		AssertEq(en[1].name, "Weapon", "Weapon in en")
		AssertEq(es[6].name, "Objetos de comercio", "Trade Goods in es")
		AssertEq(en[6].name, "Trade Goods", "Trade Goods in en")
		AssertEq(#es[6].subCategories, 8, "Objetos de comercio has the prototype's eight subcategories")
		AssertEq(es[6].subCategories[2].name, "Metal y piedra", "the subcategory name in es")
		AssertEq(es[6].subCategories[2].filters[1].subClassID, 7, "Metal y piedra filters by its client subclass")
		AssertEq(#es[5].subCategories, 0, "Glifos has no subcategory")
		AssertEq(es[1].filters[1].classID, 2, "a category filters by its class")
		AssertTrue(es[1].id ~= es[2].id, "every category has its own id")
	end)

	Test("QA: the sample offers are ascending, the sample history is the same on every call, and the samples have their shapes", function()
		local sample = QA.Fixtures.SELECTED
		local offers = QA.Fixtures.Offers(sample)
		AssertEq(#offers, #sample.offers, "the prototype offers of the selected item")
		for i = 2, #offers do
			AssertTrue(offers[i].price >= offers[i - 1].price, "the offers are ascending, offer " .. i)
		end
		AssertEq(Dump(QA.Fixtures.Series(sample, "30D"), {}), Dump(QA.Fixtures.Series(sample, "30D"), {}), "the sample history is deterministic")
		AssertEq(#QA.Fixtures.Series(sample, "1D"), 24, "1D has 24 hourly points")
		AssertEq(#QA.Fixtures.Series(sample, "90D"), 90, "90D has 90 daily points")
		AssertEq(#QA.Fixtures.BagItems(), 17, "the Sell samples are all the prototype bag stacks in the prototype order")
		local groups = QA.Fixtures.SniperGroups()
		AssertEq(#groups, 0, "the Sniper samples are idle: no lot group before a scan")
		for i = 2, #groups do
			AssertTrue(groups[i].bestPctMarket >= groups[i - 1].bestPctMarket, "the lot groups are the cheapest first, group " .. i)
		end
	end)

	Test("QA: Next and Previous walk the catalog, wrap around and keep one test open", function()
		QA.Dismiss()
		QA.Step(1)
		AssertEq(QA.active.index, 1, "the first Next opens the first test")
		QA.Step(-1)
		AssertEq(QA.active.index, #QA.Catalog, "Previous from the first wraps to the last")
		QA.Step(1)
		AssertEq(QA.active.index, 1, "Next from the last wraps to the first")
		QA.Dismiss()
		AssertEq(QA.active.index, 0, "Close leaves no test running")
	end)

	Test("QA: the saved state keeps the current test (windowLayout.qa) for the reopen after a reload", function()
		QA.Dismiss()
		QA.RunTest(IndexOf("toast_warn"))
		AssertEq(QA.LoadState().index, IndexOf("toast_warn"), "the index is saved")
		QA.Dismiss()
		QA.SaveState(false)
		AssertEq(QA.LoadState().open, false, "a closed tester is saved as closed")
	end)

	-- A toast is shown only with a frame API: the test gives the harness a minimal one for its duration (every method is a
	-- no-op that keeps Show and Hide, and each texture or font string is another such widget).
	local function ToastWidget()
		local w = { _shown = false }
		return setmetatable(w, {
			__index = function(self, key)
				if key == "Show" then
					return function(s) s._shown = true end
				elseif key == "Hide" then
					return function(s) s._shown = false end
				elseif key == "IsShown" then
					return function(s) return s._shown == true end
				elseif key == "GetStringHeight" then
					return function() return 14 end
				elseif key == "CreateTexture" or key == "CreateFontString" then
					return function() return ToastWidget() end
				end
				return function() end
			end,
		})
	end

	Test("QA toasts: each toast test frames its own toast (its kind), not the oldest one still on screen", function()
		Agio.db = Agio.db or {}
		local savedCreate, savedUI = _G.CreateFrame, _G.UIParent
		_G.CreateFrame = function() return ToastWidget() end
		_G.UIParent = ToastWidget()
		local ok, err = pcall(function()
			local kinds = { { "toast_info", "info" }, { "toast_success", "success" }, { "toast_warn", "warn" }, { "toast_error", "error" } }
			for _, pair in ipairs(kinds) do
				QA.RunTest(IndexOf(pair[1]))
				local subject = QA.active.subject
				AssertTrue(subject ~= nil, pair[1] .. " frames a toast")
				AssertEq(subject._kind, pair[2], pair[1] .. " frames the toast of its own kind, not an earlier one")
			end
			QA.Dismiss()
			Agio.Kit.ClearToasts()
			AssertEq(Agio.Kit.GetVisibleToastFrame(), nil, "ClearToasts leaves no toast on screen")
			Agio.Kit.Notify("after clear", "info", 5)
			AssertTrue(Agio.Kit.GetVisibleToastFrame() ~= nil, "the next toast is shown at once after ClearToasts")
			Agio.Kit.ClearToasts()
		end)
		_G.CreateFrame, _G.UIParent = savedCreate, savedUI
		AssertTrue(ok, "the toast tests ran: " .. tostring(err))
	end)

	Test("QA modals: CaptureSubject prefers the registered subject over the background main window and ah_ask_modal cleans up", function()
		Agio.db = Agio.db or {}
		local savedCreate, savedUI = _G.CreateFrame, _G.UIParent
		local savedModals = Agio.UI and Agio.UI.AHModals
		local savedGetModal = Agio.Kit and Agio.Kit.GetModalFrame
		_G.CreateFrame = function() return ToastWidget() end
		_G.UIParent = ToastWidget()
		local bgWin = ToastWidget()
		local modalWin = ToastWidget()
		local closed = false
		local ok, err = pcall(function()
			QA.Dismiss()
			bgWin:Show()
			modalWin:Show()
			QA.active.mainFrame = bgWin
			QA.active.subject = modalWin
			AssertEq(QA.SubjectRegistered(), true, "subject is registered")
			AssertEq(QA.CaptureSubject(), modalWin, "CaptureSubject prefers the shown subject over mainFrame")
			modalWin:Hide()
			AssertEq(QA.CaptureSubject(), bgWin, "CaptureSubject falls back to mainFrame when subject is hidden")

			Agio.UI = Agio.UI or {}
			Agio.UI.AHModals = {
				ConfirmPrompt = function()
					modalWin:Show()
					return { id = "mock_handle" }
				end,
				CloseConfirm = function()
					closed = true
					modalWin:Hide()
				end,
			}
			Agio.Kit.GetModalFrame = function()
				return modalWin:IsShown() and modalWin or nil
			end
			QA.RunTest(IndexOf("ah_ask_modal"))
			AssertTrue(modalWin:IsShown(), "ah_ask_modal shows the modal")
			AssertEq(QA.SubjectRegistered(), true, "ah_ask_modal registers a subject")
			AssertEq(QA.CaptureSubject(), modalWin, "ah_ask_modal frames the modal, not any background window")
			QA.Dismiss()
			AssertTrue(closed, "closing QA closes the modal handle")
			AssertEq(modalWin:IsShown(), false, "closing QA hides the modal")
		end)
		_G.CreateFrame, _G.UIParent = savedCreate, savedUI
		if Agio.UI then
			Agio.UI.AHModals = savedModals
		end
		if Agio.Kit then
			Agio.Kit.GetModalFrame = savedGetModal
		end
		AssertTrue(ok, "the modal tests ran: " .. tostring(err))
	end)

	Test("QA: the window names the look under test", function()
		AssertEq(QA.Window.SkinLine(), QA.Text("skin_line", Agio.Theme.LookPicker.Caption()), "the line names the look")
		AssertTrue(QA.Window.SkinLine():find(Agio.Theme.LookPicker.VariationLabel(Agio.Theme.Variation()), 1, true) ~= nil, "the variation name is in the line")
	end)

	Test("QA: the skin names of the variation label have their es and en texts, and the three skins are the prototype's", function()
		local strings = ReadText("Agio_QA/Core/Strings.lua")
		for _, skin in ipairs(Agio.ThemeData.skinOrder) do
			local key = "skin_" .. skin
			local line = strings:match("\n%s*" .. key .. " = (%b{})")
			AssertTrue(line ~= nil and line:find("es = ", 1, true) ~= nil and line:find("en = ", 1, true) ~= nil,
				key .. " has es and en")
		end
		AssertEq(#Agio.ThemeData.skinOrder, 3, "three skins: Sobria, Recta and Redondeada")
	end)

	Test("QA dev sizes: a size badge shows the current size and the live min/max bounds, and the toggle lives in the QA window", function()
		local sizeLine, boundsLine = QA.Window.SizeText(460, 201.4, 380, 200, 640, 201)
		AssertEq(sizeLine, "460 x 201", "the current size is rounded and shown first")
		AssertEq(boundsLine, QA.Text("size_badge_bounds", 380, 200, 640, 201), "the second line shows the min and max bounds")
		local src = ReadText("Agio_QA/UI/Window.lua")
		AssertTrue(src:find("Window.ToggleSizes()", 1, true) ~= nil, "the QA window builds the sizes toggle button")
		AssertTrue(src:find("Theme.Windows.Frames", 1, true) ~= nil, "the badges read the theme window registry")
		AssertEq(QA.Window.SizesOn(), false, "the size overlay starts off")
		AssertEq(QA.Window.SizeBadgeCount(), 0, "and starts with no badges")
	end)

	Test("QA: every test name key is a qa string key (the window names its tests through Agio.Strings)", function()
		for i = 1, #QA.Catalog do
			local name = QA.Catalog[i].name
			AssertTrue(type(name) == "string" and name:match("^t_") ~= nil, "test " .. QA.Catalog[i].id .. " names a t_ key")
			AssertTrue(QA.Text(name, 1) ~= name, "test " .. QA.Catalog[i].id .. " has a text")
		end
	end)

	Test("QA memory: EstimateSize follows the Lua 5.1 64-bit model (string, table array and hash parts, function)", function()
		local Memory = QA.Memory
		AssertEq(Memory.EstimateSize("abc"), 28, "a 3-byte string is 24 + 3 + 1")
		AssertEq(Memory.EstimateSize({ 1, 2, 3 }), 64 + 48, "three array slots of 16 bytes")
		AssertEq(Memory.EstimateSize({ a = 1, b = 2, c = 3 }), 64 + 40 * 4, "three hash keys take a four-node hash part")
		AssertEq(Memory.EstimateSize(function() end), 40, "a function is 40 bytes")
		AssertEq(Memory.EstimateSize(5), 0, "a number is not counted")
	end)

	Test("QA memory: MarketProvider.DebugTables returns a new table that holds only tables", function()
		local provider = Agio.MarketProvider
		AssertTrue(type(provider.DebugTables) == "function", "the accessor exists")
		local first = provider.DebugTables()
		local second = provider.DebugTables()
		AssertTrue(first ~= second, "each call returns a new table")
		for name, value in pairs(first) do
			AssertTrue(type(name) == "string" and type(value) == "table", "entry " .. tostring(name) .. " is a table")
		end
	end)

	Test("QA memory: the report runs to the end under the stub without a client timer and names its roots", function()
		local Memory = QA.Memory
		local savedTimer = _G.C_Timer
		_G.C_Timer = nil
		local lines, failure, finished = nil, nil, false
		Memory.Report({
			onDone = function(text, err)
				finished = true
				lines = text
				failure = err
			end,
		})
		_G.C_Timer = savedTimer
		AssertTrue(finished, "the walk finishes synchronously when the client has no timer")
		AssertEq(failure, nil, "the report has no error")
		AssertTrue(type(lines) == "table" and #lines > 0, "the report has lines")
		local text = table.concat(lines, "\n")
		AssertTrue(
			text:find("pricebook/", 1, true) ~= nil or text:find("saved/", 1, true) ~= nil or text:find("agio/", 1, true) ~= nil,
			"the report names a pricebook, saved or agio root"
		)
		AssertTrue(not Memory.IsRunning(), "no run is left in progress")
	end)

	-- ---------------------------------------------------------------------------
	-- Prototype state (Core/Prototype.lua): the windows at their SIZES defaults at 100 %, the settings at the schema defaults
	-- ---------------------------------------------------------------------------

	Test("QA prototype: the physical unit is 1 when the screen height is known, and nil without it", function()
		local savedPhys = _G.GetPhysicalScreenSize
		_G.GetPhysicalScreenSize = function() return 3440, 1440 end
		AssertEq(QA.Prototype.UnitPixels(), 1, "a known screen height draws the windows at 100 %")
		_G.GetPhysicalScreenSize = function() return 3440, 0 end
		AssertEq(QA.Prototype.UnitPixels(), nil, "a zero screen height is not known")
		_G.GetPhysicalScreenSize = savedPhys
	end)

	Test("QA capture rect: a window scaled apart from UIParent is measured in its own units, position included", function()
		local savedPhys = _G.GetPhysicalScreenSize
		_G.GetPhysicalScreenSize = function() return 3440, 1440 end
		-- A window at the prototype's 100 % on a 1440-pixel screen: effective scale 768/1440, so one unit is one pixel.
		-- GetLeft and GetBottom are in the window's own units, like its size (UIParent stays at its own 0.64).
		local scale = 768 / 1440
		local frame = {
			GetLeft = function() return 900 end,
			GetBottom = function() return 300 end,
			GetWidth = function() return 1120 end,
			GetHeight = function() return 680 end,
			GetEffectiveScale = function() return scale end,
		}
		local ok, err = pcall(function()
			local rect = QA.Capture.RectOf(frame)
			AssertEq(math.floor(rect.left + 0.5), 900, "the left edge takes the window's own scale, not UIParent's")
			AssertEq(math.floor(rect.bottom + 0.5), 300, "the bottom edge takes the window's own scale")
			AssertEq(math.floor(rect.width + 0.5), 1120, "the width is 1120 px")
			AssertEq(math.floor(rect.height + 0.5), 680, "the height is 680 px")
		end)
		_G.GetPhysicalScreenSize = savedPhys
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA prototype: ah_buy_rows lays the Auction House out at its prototype size at 100 %, whatever the saved layout (1500x878 saved)", function()
		Agio.db = Agio.db or {}
		local db = Agio.db
		db.windowLayout = db.windowLayout or {}
		local layout = db.windowLayout
		local savedAH = layout.ah
		layout.ah = { w = 1500, h = 878, point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
		local savedPhys = _G.GetPhysicalScreenSize
		local undoSurface = InstallSurface()
		local undoGeometry = nil
		local undoScale = nil
		local ok, err = pcall(function()
			-- The owner's client: a 3440 x 1440 screen with UIParent at 0.64 (one UI unit is 1.2 physical pixels at the player's scale).
			_G.GetPhysicalScreenSize = function() return 3440, 1440 end
			local parent = _G.UIParent
			undoScale = function() rawset(parent, "GetEffectiveScale", nil) end
			rawset(parent, "GetEffectiveScale", function() return 0.64 end)
			local before = LayoutText(layout)
			-- The window module keeps its frame once built, so the frame is taken here and its geometry tracked for the test.
			local built = Agio.UI.AHFrame.BuildForTests()
			AssertTrue(built ~= nil, "the Auction House window is built")
			undoGeometry = TrackGeometry(built)
			QA.RunTest(IndexOf("ah_buy_rows"))
			AssertTrue(QA.active.status ~= "error", "the Buy test did not raise an error")
			local ah = _G.AgioAHFrame or built
			AssertTrue(ah:IsShown(), "the Auction House window is shown by the test")
			AssertEq(math.floor(ah:GetWidth() + 0.5), 1232, "the width in UI units is the prototype default, not the saved 1500")
			AssertEq(math.floor(ah:GetHeight() + 0.5), 680, "the height in UI units is the prototype default, not the saved 878")
			local rect = QA.Capture.RectOf(ah)
			AssertTrue(rect ~= nil, "the window has a rect")
			AssertEq(math.floor(rect.width + 0.5), 1232, "the window measures 1232 physical px: one UI unit is one pixel")
			AssertEq(math.floor(rect.height + 0.5), 680, "the window measures 680 physical px")
			QA.Close()
			AssertEq(LayoutText(layout), before, "the saved layout is unchanged after Close")
		end)
		QA.Close()
		if undoGeometry then
			undoGeometry()
		end
		if undoScale then
			undoScale()
		end
		_G.GetPhysicalScreenSize = savedPhys
		undoSurface()
		layout.ah = savedAH
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA prototype: a saved setting and a saved column do not reach a test, and Close leaves them as they were", function()
		Agio.db = Agio.db or {}
		local db = Agio.db
		local savedFont, savedQty = db.uiFontOffset, db.ahQtyUnit
		if type(db.windowLayout) ~= "table" then
			db.windowLayout = {}
		end
		local offers = type(db.windowLayout.ah_offers) == "table" and db.windowLayout.ah_offers or {}
		db.windowLayout.ah_offers = offers
		local savedColumns = offers.columns
		local columns = CopyOf(savedColumns) or {}
		if type(columns) ~= "table" then
			columns = {}
		end
		columns.cumQty = true
		db.uiFontOffset = 3
		db.ahQtyUnit = "stacks"
		offers.columns = columns
		local function Columns()
			local layout = db.windowLayout and db.windowLayout.ah_offers
			return type(layout) == "table" and layout.columns or nil
		end
		local before = Dump({ font = db.uiFontOffset, qty = db.ahQtyUnit, cols = Columns() }, {})
		local undoSurface = InstallSurface()
		local ok, err = pcall(function()
			local defaults = Agio.ConfigSchema.BY_KEY
			QA.RunTest(IndexOf("ah_buy_rows"))
			AssertEq(Agio.Config.Get("uiFontOffset"), defaults.uiFontOffset.default, "the font offset shows its schema default")
			AssertEq(Agio.Config.Get("ahQtyUnit"), defaults.ahQtyUnit.default, "the quantity unit shows its schema default")
			local shown = Columns() or {}
			AssertTrue(shown.cumQty ~= true, "the extra column (ACUM.) is off, its default")
			QA.Close()
			AssertEq(Dump({ font = db.uiFontOffset, qty = db.ahQtyUnit, cols = Columns() }, {}), before,
				"after Close the saved settings are unchanged")
		end)
		QA.Close()
		undoSurface()
		db.uiFontOffset, db.ahQtyUnit = savedFont, savedQty
		offers.columns = savedColumns
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA: a window the player already had open is the capture subject, and the farm test still switches its mode", function()
		Agio.db = Agio.db or {}
		local F = Agio.FarmWidget
		local savedPhys = _G.GetPhysicalScreenSize
		local undoSurface = InstallSurface()
		local ok, err = pcall(function()
			_G.GetPhysicalScreenSize = function() return 3440, 1440 end
			F.ResetForTests()
			-- The player has the farm widget open (full mode) before the QA test runs.
			F.SetMode("full")
			F.Show()
			local frame = F.FrameForTests()
			AssertTrue(frame ~= nil and frame:IsShown(), "the farm widget is open before the test")
			-- The client names the frame AgioFarmWidget: the test stand-in ignores CreateFrame's name, so the global is set
			-- here as the client does, and ctx.open finds the window already open.
			_G.AgioFarmWidget = frame
			QA.RunTest(IndexOf("farm_widget_compact"))
			AssertTrue(QA.active.status ~= "error", "the compact farm test did not raise an error")
			AssertEq(QA.CaptureSubject(), frame, "the capture frames the already-open widget alone, not the whole screen")
			AssertEq(F.StateForTests().mode, "compact", "the test still shows the compact mode")
			QA.Close()
			AssertTrue(F.IsShown(), "the player's already-open widget stays open after Close")
			AssertEq(F.StateForTests().mode, "full", "Close restores the player's mode")
		end)
		QA.Close()
		F.ResetForTests()
		_G.AgioFarmWidget = nil
		undoSurface()
		_G.GetPhysicalScreenSize = savedPhys
		if not ok then
			error(err, 0)
		end
	end)

	-- The minimap menu's captures are taken in both languages: its entries read the labels of the language shown.
	Test("QA: the minimap menu labels are Spanish in es and English in en, and its captures are in the catalogue", function()
		local MM = Agio.UI and Agio.UI.MinimapMenu
		AssertTrue(MM ~= nil and MM.Items ~= nil, "the minimap menu is loaded")
		AssertTrue(IndexOf("minimap_menu") ~= nil, "the minimap menu has a QA capture")
		AssertTrue(IndexOf("mail_bulk") ~= nil and IndexOf("mail_contacts") ~= nil and IndexOf("mail_alts") ~= nil,
			"the mail sections have their QA captures")
		for _, id in ipairs({ "prof_recipes", "prof_missing", "prof_materials", "prof_alts" }) do
			AssertTrue(IndexOf(id) ~= nil, "the professions tab " .. id .. " has its QA capture")
		end
		local function LabelOf(lang, key)
			local prev = Agio.db.uiLanguage
			Agio.db.uiLanguage = lang
			local ok, label = pcall(function()
				for _, item in ipairs(MM.Items()) do
					if item.key == key then
						return item.label
					end
				end
				return nil
			end)
			Agio.db.uiLanguage = prev
			if not ok then
				error(label, 0)
			end
			return label
		end
		AssertEq(LabelOf("es", "item_finder"), "Buscar objeto", "the find item label in es")
		AssertEq(LabelOf("en", "item_finder"), "Find item", "the find item label in en")
		AssertEq(LabelOf("es", "settings"), "Configuración", "the settings label in es")
		AssertEq(LabelOf("en", "settings"), "Settings", "the settings label in en")
	end)

	-- The catalogue index of a test id (the scenes below are run by their id).
	local function IndexOfScene(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		error("no catalogue test " .. id)
	end

	Test("QA scenes: lists_search types lingote de cobre over the copper sample: seven matches, the bar first, while the test runs", function()
		QA.RunTest(IndexOfScene("lists_search"))
		AssertEq(QA.active.status, "shown", "the search scene shows its window: " .. tostring(QA.active.message))
		local BI = Agio.MODULES.BrowseIndex
		-- As the lists window asks: an item with a market price is known.
		local index = BI.Get()
		local function Known(id)
			return index.byId[id] ~= nil
		end
		local all, allTotal = Agio.ItemCatalog.SearchSellable("lingote de cobre", { limit = 50, extra = index.entries, isKnown = Known })
		local names = {}
		for i = 1, #all do
			names[i] = tostring(all[i].id) .. "=" .. tostring(all[i].name)
		end
		-- The store of this harness may hold other copper bars (another test stores one): the sample's seven must be among them.
		local found = 0
		for i = 1, #all do
			if all[i].id >= 900501 and all[i].id <= 900507 then
				found = found + 1
			end
		end
		AssertEq(found, 7, "the seven copper sample items match (matches: " .. table.concat(names, "; ") .. ")")
		AssertTrue(allTotal >= 7, "more than five items match, so the counter shows")
		local shown, total = Agio.ItemCatalog.SearchSellable("lingote de cobre", { limit = 5, extra = index.entries, isKnown = Known })
		AssertEq(total, allTotal, "the total is the same at any limit")
		AssertEq(#shown, 5, "the suggestions show five rows at a time")
		AssertTrue(shown[1].name:find("Barra de cobre", 1, true) ~= nil, "the first suggestion is a copper bar")
		QA.Close()
	end)

	Test("QA scenes: lists_empty_group shows the shopping lists with a group that has no item, and closes clean", function()
		QA.RunTest(IndexOfScene("lists_empty_group"))
		AssertEq(QA.active.status, "shown", "the scene shows its window: " .. tostring(QA.active.message))
		QA.Close()
	end)

	Test("QA scenes: mail_refresh holds 18 mails more on the server than the inbox shows, below one page, and a refresh is allowed", function()
		QA.RunTest(IndexOfScene("mail_refresh"))
		AssertEq(QA.active.status, "shown", "the scene shows its window: " .. tostring(QA.active.message))
		local api = Agio.MODULES.MailFSM._api
		local visible, total = api.GetInboxNumItems()
		AssertTrue(visible < total and visible < 50, "the server holds more mails than the inbox shows, below one page of 50")
		AssertEq(total - visible, 18, "18 mails are missing from the inbox")
		AssertEq(api.CanCheckInbox(), true, "the client allows a refresh now")
		QA.Close()
	end)

	Test("QA scenes: deals_refresh opens the Deals window with the Auction House open on the route's own house", function()
		QA.RunTest(IndexOfScene("deals_refresh"))
		AssertEq(QA.active.status, "shown", "the scene shows its window: " .. tostring(QA.active.message))
		local open = Agio.AH.GetOpenHouseKey()
		local own = Agio.AH.PlayerHouseKey() or "horde"
		AssertEq(open, own, "the open house is the player's own house, the route's source")
		QA.Close()
	end)

	Test("QA scenes: ah_top_sellers opens the neutral house with sales data, and its Buy tab ranks it at once", function()
		QA.RunTest(IndexOfScene("ah_top_sellers"))
		AssertEq(QA.active.status, "shown", "the scene shows its window: " .. tostring(QA.active.message))
		AssertEq(Agio.AH.GetOpenHouseKey(), "neutral", "the neutral house is the open one")
		AssertEq(Agio.PriceEngine.HasSalesData(nil, "neutral"), true, "the neutral house has sales data, its ranking is built")
		AssertTrue(#Agio.PriceEngine.GetTopSellers("neutral") > 0, "the ranking lists the sample items with sales")
		QA.Close()
	end)

	Test("QA scenes: farm_compact_loot shows the compact widget with a running session, not the idle one", function()
		QA.RunTest(IndexOfScene("farm_compact_loot"))
		AssertEq(QA.active.status, "shown", "the scene shows its widget: " .. tostring(QA.active.message))
		AssertEq(Agio.FarmWidget.StateForTests().mode, "compact", "the widget is compact")
		QA.Close()
	end)

	Test("QA scenes: config_ready_lists ticks one list and two roles over throwaway stores, and its second scene asks first", function()
		local Prebuilt = Agio.PrebuiltLists
		local lists, presets = Agio.db.shoppingLists, Agio.db.shoppingListPresets
		-- The controls of the settings window by their mark (ConfigAH.lua), and the texts and buttons of its question.
		local function Find(root, pred)
			for _, child in ipairs({ root:GetChildren() }) do
				if child.__shown ~= false then
					if pred(child) then return child end
					local found = Find(child, pred)
					if found then return found end
				end
			end
			return nil
		end
		local function Ticked()
			local keys = {}
			for _, preset in ipairs(Prebuilt.Catalog()) do
				local c = Find(Agio.UI.ConfigWindow.GetFrame(), function(f) return f._readyLists == preset.key end)
				if c._active == true or (c.check and c.check.mark:IsShown()) then keys[#keys + 1] = preset.key end
			end
			return table.concat(keys, ",")
		end
		local function Asking()
			return Find(Agio.UI.ConfigWindow.GetFrame(), function(f) return f._agioConfirmOk == true end) ~= nil
		end
		-- The settings window comes from the configuration tests, which run before this file in the full run.
		for _, id in ipairs({ "config_ready_lists", "config_ready_lists_reset" }) do
			QA.RunTest(IndexOfScene(id))
			AssertEq(QA.active.status, "shown", id .. " shows its window: " .. tostring(QA.active.message))
			AssertEq(Agio.UI.ConfigWindow.GetPageKey(), "ah", "the Auction House page is on screen")
			AssertEq(Ticked(), "raid_consumes,dungeon_healer,dungeon_tank", id .. ": one list and two roles are ticked")
			AssertEq(Asking(), id == "config_ready_lists_reset", id .. ": the question")
			for _, preset in ipairs(Prebuilt.Catalog()) do
				AssertEq(Prebuilt.IsPresent(Agio.db, preset.key), preset.key == "raid_consumes" or preset.key == "dungeon_healer",
					id .. ": the lists that are there, " .. preset.key)
			end
			QA.Close()
			AssertEq(Ticked(), "", id .. ": no tick is left")
			AssertEq(Agio.db.shoppingLists, lists, "the player's lists are back")
			AssertEq(Agio.db.shoppingListPresets, presets, "and what the player deleted")
		end
	end)

	Test("QA stackable compare (#231): returns 10 items with exact diffs and formatted table", function()
		AssertEq(#QA.STACKABLE_ITEMS, 10, "default list has 10 stackable items")
		local full = {
			[2589] = { min = 120, totalQty = 50, listings = 4 },
			[10620] = { min = 800, totalQty = 10, listings = 2 },
		}
		local search = {
			[2589] = { min = 100, totalQty = 120, listings = 9 },
			[10620] = { min = 800, totalQty = 10, listings = 2 },
		}
		local rows, report = QA.CompareStackable(search, full)
		AssertEq(#rows, 10, "10 comparison rows")
		AssertEq(rows[1].itemID, 2589, "first item is Linen Cloth")
		AssertEq(rows[1].diffMin, -20, "diffMin is search - full")
		AssertEq(rows[1].diffQty, 70, "diffQty is search - full")
		AssertEq(rows[8].itemID, 10620, "Thorium Ore row")
		AssertEq(rows[8].diffMin, 0, "equal price gives 0 diff")
		AssertTrue(report:find("Linen Cloth", 1, true) ~= nil, "report lists item name")
		AssertTrue(report:find("+70", 1, true) ~= nil, "report shows signed qty diff")
		AssertTrue(report:find("-20", 1, true) ~= nil, "report shows signed min diff")
	end)
end
