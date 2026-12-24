-- Offline tests of the Desencantar block of the Datos page (Agio/UI/Config/ConfigData.lua): the count of
-- groups with measured data, Borrar greyed out with no group, the confirmation inside the window with the counts of every
-- build, cancel keeps the data, confirm empties it, shows the success toast and refreshes, and the live refresh on
-- DISENCHANT_RECORDED. The window is the frame stand-in of tests/fixtures/config_window_stub.lua. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Learning = Agio.DisenchantLearning
	local Catalog = Agio.ItemCatalog
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()

	local BUILD = "1.60.1.71139"

	local function LoadFresh(path)
		local chunk, err = loadfile(path)
		assert(chunk, "cannot load " .. path .. ": " .. tostring(err))
		return chunk()
	end

	local function CT(key, ...)
		return Agio.UI.ConfigText(key, ...)
	end

	local function Group(count)
		return { count = count, total = {}, seen = {}, min = {}, max = {} }
	end

	-- Runs fn with the window stand-in, the configuration files, a stand-in build and a fresh learning table; restores all.
	local function WithWindow(samples, fn)
		Stub.InstallClient()
		Stub.Reset()
		local prevDb, prevBuild, prevAvail = _G.AgioDisenchantDB, _G.GetBuildInfo, Agio.PriceEngine.GetAvailability
		local prevNotify = Agio.Kit.Notify
		local notes = {}
		Agio.Kit.Notify = function(message, kind) notes[#notes + 1] = { message = message, kind = kind } end
		_G.GetBuildInfo = function() return "1.60.1", 71139 end
		Agio.PriceEngine.GetAvailability = function()
			return { provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false }
		end
		_G.AgioDisenchantDB = { schema = 1, samples = samples }
		Catalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} }
		local ok, err = pcall(function()
			local dir = "Agio/UI/Config/"
			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail",
				"ConfigUI", "ConfigData" }) do
				LoadFresh(dir .. file .. ".lua")
			end
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			-- The module pages (configPage.build) are the modules' files: Professions, Arbitrage, Farm (with Quality of life).
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
			fn(notes)
		end)
		Agio.PriceEngine.GetAvailability = prevAvail
		Agio.Kit.Notify = prevNotify
		_G.AgioDisenchantDB, _G.GetBuildInfo = prevDb, prevBuild
		Stub.RestoreGlobals()
		Stub.Reset()
		Catalog.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- Opens the configuration window on the Datos page; returns the window frame.
	local function OpenDatos()
		Agio.UI.OpenConfig("test")
		local cfg = Stub.FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "the configuration window did not open")
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._lbl and w._lbl:GetText() == CT("cfg_mod_data") then
				w:Click()
			end
		end
		return cfg
	end

	-- The Desencantar Borrar: the first button labelled Borrar after the block's own header (the Objetos block comes first).
	local function DisenchantClear(cfg)
		local list = Stub.Subtree(cfg)
		local header
		for i = 1, #list do
			if list[i].__text == CT("cfg_dis_title") then
				header = i
			end
		end
		AssertTrue(header ~= nil, "the Desencantar header is on the Datos page")
		for i = header + 1, #list do
			local w = list[i]
			if w.__type == "Button" and w._label and w._label:GetText() == CT("cfg_dis_clear") then
				return w
			end
		end
		return nil
	end

	-- True when the text is visible under root.
	local function VisibleCount(root, text)
		return Stub.VisibleTexts(root)[text] ~= nil
	end

	local function ButtonIn(root, text)
		local found
		for _, w in ipairs(Stub.Subtree(root)) do
			if w.__type == "Button" and w._label and w._label:GetText() == text then
				found = w
			end
		end
		return found
	end

	Test("Disenchant block: the count shows the groups with measured data of the current build", function()
		WithWindow({
			[BUILD .. ":4:2:16-20"] = Group(20),
			[BUILD .. ":2:3:5-15"] = Group(3),
			["1.60.1.80000:4:2:16-20"] = Group(25),
		}, function()
			local texts = Stub.VisibleTexts(OpenDatos())
			AssertTrue(texts[CT("cfg_dis_groups", 1)] ~= nil, "one measured group of the current build")
		end)
	end)

	Test("Disenchant block: Borrar is greyed out while no group is stored", function()
		WithWindow({}, function()
			local cfg = OpenDatos()
			local btn = DisenchantClear(cfg)
			AssertTrue(btn ~= nil, "the Desencantar Borrar button exists")
			local enabled = {}
			btn.SetEnabled = function(_, v) enabled[#enabled + 1] = v end
			-- A learning event runs the block's refresh while the page is shown, which sets the state.
			Agio.Events.Emit("DISENCHANT_RECORDED", "none")
			AssertEq(enabled[#enabled], false, "no stored group: Borrar is disabled")
			AssertTrue(VisibleCount(cfg, CT("cfg_dis_groups", 0)), "the count reads 0")
		end)
	end)

	Test("Disenchant block: Borrar opens the confirmation inside the window with the counts of every build", function()
		WithWindow({
			[BUILD .. ":4:2:16-20"] = Group(20),
			["1.60.1.80000:4:2:16-20"] = Group(5),
		}, function()
			local cfg = OpenDatos()
			DisenchantClear(cfg):Click()
			AssertEq(Agio.DisenchantLearning.Summary().disenchants, 25, "nothing is cleared before the confirmation")
			local title = Stub.FindText(cfg, CT("cfg_dis_clear_title"))
			AssertTrue(title and Stub.ShownUnder(title, cfg), "the confirmation shows inside the window")
			AssertTrue(Stub.VisibleTexts(cfg)[CT("cfg_dis_clear_msg", 2, 25)] ~= nil,
				"the message names the groups and disenchants of every build")
		end)
	end)

	Test("Disenchant block: cancel keeps the samples", function()
		WithWindow({ [BUILD .. ":4:2:16-20"] = Group(20) }, function()
			local cfg = OpenDatos()
			DisenchantClear(cfg):Click()
			local title = Stub.FindText(cfg, CT("cfg_dis_clear_title"))
			ButtonIn(title.__parent.__parent, CT("cfg_cancel")):Click()
			AssertEq(Agio.DisenchantLearning.Summary().groups, 1, "Cancelar keeps the group")
		end)
	end)

	Test("Disenchant block: confirm empties every build, shows the success toast and refreshes the count", function()
		WithWindow({
			[BUILD .. ":4:2:16-20"] = Group(20),
			["1.60.1.80000:4:2:16-20"] = Group(5),
		}, function(notes)
			local cfg = OpenDatos()
			DisenchantClear(cfg):Click()
			local title = Stub.FindText(cfg, CT("cfg_dis_clear_title"))
			ButtonIn(title.__parent.__parent, CT("cfg_dis_clear")):Click()
			AssertEq(Agio.DisenchantLearning.Summary().groups, 0, "every build's samples are removed")
			local last = notes[#notes]
			AssertTrue(last ~= nil and last.message == CT("cfg_dis_clear_toast") and last.kind == "success",
				"the success toast is shown")
			AssertTrue(Stub.VisibleTexts(cfg)[CT("cfg_dis_groups", 0)] ~= nil, "the count is refreshed to 0")
		end)
	end)

	Test("Disenchant block: a recorded sample refreshes the count while the page is shown", function()
		WithWindow({ [BUILD .. ":4:2:16-20"] = Group(19) }, function()
			local cfg = OpenDatos()
			AssertTrue(Stub.VisibleTexts(cfg)[CT("cfg_dis_groups", 0)] ~= nil, "19 samples: no measured group yet")
			_G.AgioDisenchantDB.samples[BUILD .. ":4:2:16-20"].count = 20
			Agio.Events.Emit("DISENCHANT_RECORDED", BUILD .. ":4:2:16-20")
			AssertTrue(Stub.VisibleTexts(cfg)[CT("cfg_dis_groups", 1)] ~= nil, "the count follows the event")
		end)
	end)

	Test("Disenchant block: the block is not a preference: it writes no Agio setting", function()
		local fh = assert(io.open("Agio/UI/Config/ConfigData.lua", "r"), "cannot open ConfigData")
		local src = fh:read("*a")
		fh:close()
		local start = src:find("local function BuildDisenchantBlock", 1, true)
		AssertTrue(start ~= nil, "the block is defined in ConfigData")
		local stop = src:find("local pages = {}", start, true)
		local body = src:sub(start, stop)
		AssertTrue(body:find("Agio.Config.Set", 1, true) == nil, "the block calls no Agio.Config.Set")
	end)
end
