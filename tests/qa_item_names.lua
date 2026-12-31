-- Offline tests of the QA item data (Agio_QA/Core/ClientItems.lua): while a QA test runs, the client's item functions answer
-- the sample items from the fixtures in the language shown (es or en), every other item passes through to the client and is
-- reported once as qa.item.unknown, the catalogue stores no sample answer, and Teardown puts every function back.
-- The offline harness does not keep the client's item API in place (other tests replace C_Item or drop it), so each test here
-- installs a stand-in client item API for its run and puts back the exact references it found.
-- Loaded by tests/run.lua after tests/qa_tester.lua (which loads the QA addon's files).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	AssertTrue(QA ~= nil and QA.ClientItems ~= nil and QA.Fixtures ~= nil, "the QA item data is loaded")
	local Fixtures = QA.Fixtures
	-- The addon reads the item data through Agio.Client (Core/Client.lua): the QA item data answers there.
	local Client = Agio.Client
	local strings = Agio.Strings
	local realLang = strings.Lang

	-- The Buy test is the sample of the QA item tests: Tela rúnica (Runecloth), the prototype's selected item.
	local BUY = "ah_buy_rows"
	local SAMPLE = Fixtures.SELECTED
	local ID = SAMPLE.id
	local ES_NAME = "Tela rúnica"
	local EN_NAME = "Runecloth"
	-- A client item that is not a sample: it must pass through to the stand-in client, unchanged.
	local OTHER = 2589

	-- The stand-in client item API: synthetic answers for any item id (the client's own answers are not in the harness).
	local function ClientItemApi()
		local api = {}
		local function Name(id)
			return "Client item " .. tostring(id)
		end
		local function Link(id)
			return "|cffffffff|Hitem:" .. tostring(id) .. "::::::::|h[" .. Name(id) .. "]|h|r"
		end
		local function Id(source)
			return tonumber(source) or tonumber(tostring(source or ""):match("item:(%d+)"))
		end
		api.GetItemInfo = function(source)
			local id = Id(source)
			if not id then
				return nil
			end
			return Name(id), Link(id), 1, 1, 1, "Trade Goods", "Other", 1, "", 134400, 10, 7, 0, 0, 0, nil, false
		end
		api.GetItemNameByID = function(id)
			return Name(id)
		end
		api.GetItemIconByID = function()
			return 134400
		end
		api.GetItemQualityByID = function()
			return 1
		end
		api.GetItemLinkByID = function(id)
			return Link(id)
		end
		api.GetItemInfoInstant = function(source)
			return Id(source), "Trade Goods", "Other", "", 134400, 7, 0
		end
		api.RequestLoadItemDataByID = function() end
		-- The link of a location: the stand-in location carries its item id (the client's bag locations are not in the harness).
		api.GetItemLink = function(location)
			return Link(location.itemID)
		end
		return api
	end

	-- Installs the stand-in client item API (the C_Item table, the legacy GetItemInfo and ItemLocation) and returns the
	-- function that puts back the exact references that were there.
	local function InstallStandIns()
		local savedItem, savedInfo, savedLocation = _G.C_Item, _G.GetItemInfo, _G.ItemLocation
		local api = ClientItemApi()
		_G.C_Item = api
		_G.GetItemInfo = api.GetItemInfo
		_G.ItemLocation = {
			CreateFromItemID = function(_, id)
				return { itemID = id }
			end,
		}
		return function()
			_G.C_Item, _G.GetItemInfo, _G.ItemLocation = savedItem, savedInfo, savedLocation
		end
	end

	local function IndexOf(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		error("no QA test " .. tostring(id))
	end

	-- Runs fn inside the test with the language shown (lang) and the stand-in client, then closes the test and puts the
	-- language and the client back.
	local function InTest(id, lang, fn)
		strings.Lang = function()
			return lang
		end
		local restoreClient = InstallStandIns()
		QA.RunTest(IndexOf(id))
		local ok, err = pcall(fn)
		QA.Close()
		restoreClient()
		strings.Lang = realLang
		if not ok then
			error(err, 0)
		end
	end

	-- Collects the qa.item.unknown entries logged while fn runs (the entry data: itemID).
	local function UnknownLogs(fn)
		local realLog = Agio.Log
		local seen = {}
		Agio.Log = function(level, mod, evt, msg, data, ...)
			if mod == "qa" and evt == "item.unknown" then
				seen[#seen + 1] = data
			end
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
		return seen
	end

	-- The functions the QA item data swaps, as { owner, key } pairs (client tables are swapped field by field).
	local function Swapped()
		return {
			{ Client, "GetItemInfo" },
			{ Client, "GetItemNameByID" },
			{ Client, "GetItemIconByID" },
			{ Client, "GetItemQualityByID" },
			{ Client, "GetItemLinkByID" },
			{ Client, "GetItemLinkOf" },
			{ Client, "GetItemInfoInstant" },
			{ Client, "RequestLoadItemDataByID" },
			{ Agio.ItemCatalog, "OnItemDataLoadResult" },
		}
	end

	local function Snapshot(list)
		local out = {}
		for i = 1, #list do
			out[i] = list[i][1][list[i][2]]
		end
		return out
	end

	local function SameFunctions(before, list, msg)
		for i = 1, #list do
			AssertTrue(list[i][1][list[i][2]] == before[i], msg .. ": " .. tostring(list[i][2]) .. " is the function it was")
		end
	end

	-- Serialises a value with sorted keys (the catalogue store, for the no-write check).
	local function Dump(v, depth)
		depth = depth or 0
		if type(v) ~= "table" then
			return type(v) .. ":" .. tostring(v)
		end
		if depth > 6 then
			return "<deep>"
		end
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, k in ipairs(keys) do
			parts[#parts + 1] = tostring(k) .. "=" .. Dump(v[k], depth + 1)
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end

	-- Every client name read of the sample item answers the name of the language, in the item link too.

	local function CheckSampleNames(name)
		local gName, gLink = Client.GetItemInfo(ID)
		AssertEq(gName, name, "GetItemInfo(id) answers the name of the language")
		AssertTrue(type(gLink) == "string" and gLink:find("|Hitem:" .. ID, 1, true) ~= nil, "GetItemInfo(id) link carries the item id")
		AssertTrue(gLink:find("[" .. name .. "]", 1, true) ~= nil, "GetItemInfo(id) link carries the name of the language")
		AssertEq(Client.GetItemNameByID(ID), name, "GetItemNameByID(id) answers the name of the language")
		AssertEq(Client.GetItemInfo("item:" .. ID), name, "GetItemInfo('item:ID') answers the name of the language")
		AssertEq(Client.GetItemInfo(gLink), name, "GetItemInfo(link) answers the name of the language")
		AssertTrue((Client.GetItemLinkByID(ID) or ""):find("[" .. name .. "]", 1, true) ~= nil, "GetItemLinkByID carries the name")
		AssertEq(Agio.ItemInfo.Name(ID), name, "the addon's name reader answers the name of the language")
	end

	Test("QA items: in es the sample item answers its Spanish name, link and fields from the fixtures", function()
		InTest(BUY, "es", function()
			local name, link, quality, _, _, class, subclass, maxStack, _, icon, sell, classID, subclassID =
				Client.GetItemInfo(ID)
			AssertEq(name, ES_NAME, "GetItemInfo: the Spanish name")
			AssertEq(quality, SAMPLE.quality, "GetItemInfo: the prototype quality")
			AssertEq(class, "Mercancía", "GetItemInfo: the Spanish class")
			AssertEq(subclass, "Tela", "GetItemInfo: the Spanish subclass")
			AssertEq(maxStack, 200, "GetItemInfo: the stack size of a material")
			AssertEq(icon, "Interface\\Icons\\inv_fabric_purplefire_01", "GetItemInfo: the prototype icon")
			AssertEq(sell, SAMPLE.npc, "GetItemInfo: the NPC sell price of the prototype")
			AssertEq(classID, 7, "GetItemInfo: the class id")
			AssertEq(subclassID, 5, "GetItemInfo: the subclass id")
			AssertTrue(link:find("|Hitem:" .. ID .. "::::::::80:::::|h[" .. ES_NAME .. "]|h|r", 1, true) ~= nil,
				"GetItemInfo: the link is the fixture link in es")
			CheckSampleNames(ES_NAME)
			local instant = { Client.GetItemInfoInstant(ID) }
			AssertEq(instant[1], ID, "GetItemInfoInstant: the item id")
			AssertEq(instant[6], 7, "GetItemInfoInstant: the class id")
			AssertEq(instant[7], 5, "GetItemInfoInstant: the subclass id")
			AssertEq(Client.GetItemQualityByID(ID), SAMPLE.quality, "GetItemQualityByID: the prototype quality")
		end)
	end)

	Test("QA items: in en the sample item answers its English name and class, and the same fields", function()
		InTest(BUY, "en", function()
			local name, link = Client.GetItemInfo(ID)
			AssertEq(name, EN_NAME, "GetItemInfo: the English name")
			AssertEq(select(6, Client.GetItemInfo(ID)), "Trade Goods", "GetItemInfo: the English class")
			CheckSampleNames(EN_NAME)
			AssertTrue(link:find("[" .. EN_NAME .. "]", 1, true) ~= nil, "the link carries the English name")
		end)
	end)

	Test("QA items: a sample item read through its location link (the Auction House reads links so) answers its name", function()
		InTest(BUY, "es", function()
			local link = Client.GetItemLinkOf(ID)
			AssertTrue(type(link) == "string", "the location link of the sample item is made")
			AssertTrue(link:find("[" .. ES_NAME .. "]", 1, true) ~= nil, "the location link carries the Spanish name")
			AssertTrue(link:find("|Hitem:" .. ID, 1, true) ~= nil, "the location link carries the item id")
		end)
		InTest(BUY, "en", function()
			local link = Client.GetItemLinkOf(ID)
			AssertTrue(link:find("[" .. EN_NAME .. "]", 1, true) ~= nil, "the location link carries the English name in en")
		end)
	end)

	Test("QA items: the second capture of the same test answers the language it is run in (es, en, es)", function()
		local seen = {}
		for _, lang in ipairs({ "es", "en", "es" }) do
			InTest(BUY, lang, function()
				seen[#seen + 1] = Client.GetItemInfo(ID)
			end)
		end
		AssertEq(seen[1], ES_NAME, "the first es run")
		AssertEq(seen[2], EN_NAME, "the en run after es")
		AssertEq(seen[3], ES_NAME, "the es run after en")
	end)

	Test("QA items: an item that is not a sample passes through to the client, unchanged, and is reported once", function()
		local restoreClient = InstallStandIns()
		local realInfo = { _G.GetItemInfo(OTHER) }
		local realName = _G.C_Item.GetItemNameByID(OTHER)
		local realLink = _G.C_Item.GetItemLinkByID(OTHER)
		restoreClient()
		local seen = UnknownLogs(function()
			InTest(BUY, "es", function()
				local fromTest = { Client.GetItemInfo(OTHER) }
				AssertEq(#fromTest, #realInfo, "the client's result count")
				for i = 1, #realInfo do
					AssertEq(fromTest[i], realInfo[i], "the client's result " .. i .. " of a non-sample item")
				end
				AssertEq(Client.GetItemNameByID(OTHER), realName, "the client's name of a non-sample item")
				AssertEq(Client.GetItemLinkByID(OTHER), realLink, "the client's link of a non-sample item")
				Client.GetItemInfo(OTHER)
				AssertTrue(QA.ClientItems.Reported()[OTHER] == true, "the id is reported for the test")
			end)
		end)
		AssertEq(#seen, 1, "one qa.item.unknown entry for the id, however many reads")
		AssertEq(seen[1].itemID, OTHER, "the entry carries the id only")
	end)

	Test("QA items: the sample item is not reported as unknown, and a sample lookup logs nothing", function()
		local seen = UnknownLogs(function()
			InTest(BUY, "es", function()
				Client.GetItemInfo(ID)
				Client.GetItemNameByID(ID)
				Client.GetItemInfo("item:" .. ID)
				Client.GetItemInfo(ES_NAME)
			end)
		end)
		AssertEq(#seen, 0, "no qa.item.unknown for the sample item")
	end)

	Test("QA items: after Teardown every item function is the one it was (identity), and the client answers again", function()
		local restoreClient = InstallStandIns()
		local list = Swapped()
		local before = Snapshot(list)
		local ok, err = pcall(function()
			InTest(BUY, "es", function()
				AssertTrue(Client.GetItemNameByID ~= before[2], "inside the test GetItemNameByID is the QA item data")
			end)
			SameFunctions(before, list, "after Teardown")
			AssertEq(Client.GetItemNameByID(ID), "Client item " .. ID, "the client's answer of the sample item is back")
		end)
		restoreClient()
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA items: the catalogue stores no answer for a sample item during a test", function()
		local db = _G.AgioItemDB
		local before = Dump(db)
		InTest(BUY, "es", function()
			Agio.ItemCatalog.OnItemDataLoadResult(ID, true)
		end)
		AssertTrue(_G.AgioItemDB == db, "the stored item database is the same table")
		AssertEq(Dump(_G.AgioItemDB), before, "no sample record was stored")
	end)

	Test("QA items: the browse index keeps the names of the language it was built in, and a test drops it", function()
		local browse = Agio.MODULES.BrowseIndex
		browse.Invalidate("test")
		InTest(BUY, "es", function()
			AssertEq(browse.ReadKnown(ID), ES_NAME, "the browse reader answers the Spanish name in es")
			-- No window builds the index inside a frame (#269): it is built here, as the frame slices would.
			browse.Get()
			AssertEq(browse.IsBuilt(), true, "the index is built")
		end)
		InTest(BUY, "en", function()
			AssertEq(browse.ReadKnown(ID), EN_NAME, "the browse reader answers the English name in en")
		end)
		browse.Invalidate("test")
		AssertEq(browse.IsBuilt(), false, "the index is dropped after the tests")
	end)

	Test("QA items: a language change while the Buy test shows drops the browse index and reads the names again", function()
		local browse = Agio.MODULES.BrowseIndex
		local prev = Agio.Config.Get("uiLanguage")
		local restoreClient = InstallStandIns()
		local ok, err = pcall(function()
			-- The preference is changed through the configuration store: its change emits LANGUAGE_CHANGED.
			Agio.Config.Set("uiLanguage", "es")
			QA.RunTest(IndexOf(BUY))
			local index = browse.Get()
			AssertTrue(index ~= nil and browse.IsBuilt(), "the index is built")
			Agio.Config.Set("uiLanguage", "en")
			-- The change dropped the index; the open Buy view builds a new one in the new language at once.
			AssertTrue(browse.Get() ~= index, "the language change dropped the index")
			AssertEq(browse.ReadKnown(ID), EN_NAME, "the name of the new language")
		end)
		QA.Close()
		restoreClient()
		Agio.Config.Set("uiLanguage", prev)
		if not ok then
			error(err, 0)
		end
	end)

	Test("QA items: every catalog test runs offline and reads no item outside the samples (the list of exceptions is explicit)", function()
		-- An item a test reads that is not one of the samples is listed here with its reason; anything else fails.
		local ALLOWED = {}
		-- The Welcome's lists step names every item of the prebuilt lists from the client (their names are not samples).
		for _, preset in ipairs(Agio.PrebuiltLists.Catalog()) do
			for _, id in ipairs(preset.items) do
				ALLOWED[id] = "the Welcome lists step shows the prebuilt list's items"
			end
		end
		local restoreClient = InstallStandIns()
		local seen = UnknownLogs(function()
			for i = 1, #QA.Catalog do
				QA.RunTest(i)
				QA.Close()
			end
		end)
		-- A control read of a non-sample item proves the run above could have reported one (the reads are not silent).
		local control = UnknownLogs(function()
			InTest(BUY, "es", function()
				Client.GetItemInfo(OTHER)
			end)
		end)
		restoreClient()
		AssertEq(#control, 1, "the control read of a non-sample item is reported")
		local found = {}
		for i = 1, #seen do
			found[seen[i].itemID] = true
		end
		for id in pairs(found) do
			AssertTrue(ALLOWED[id] ~= nil, "the catalog reads item " .. tostring(id) .. ", which is not a sample and not listed")
		end
	end)

	-- The ids are taken from the data that each scene gives to the window, so the test needs no frame and no exception list.
	Test("QA items: every item and material of the Disenchant scenes is a sample while its scene is open", function()
		local window = Agio.UI.DisenchantWindow
		local setSource = window.SetDataSource
		local source = nil
		local restoreClient = InstallStandIns()
		local scenes, checked = 0, {}
		local function Check(scene, id)
			checked[id] = true
			AssertTrue(Fixtures.SampleById(id) ~= nil, scene .. " shows item " .. tostring(id) .. ", which is not a sample")
		end
		window.SetDataSource = function(data)
			source = data or source
			return setSource(data)
		end
		local ok, err = pcall(function()
			for i = 1, #QA.Catalog do
				local scene = QA.Catalog[i].id
				if scene:find("^disenchant_") then
					source = nil
					QA.RunTest(i)
					AssertTrue(source ~= nil, scene .. " gives its data to the window")
					scenes = scenes + 1
					for _, item in ipairs(source.bagItems) do
						Check(scene, item.itemID)
						for _, row in ipairs(Agio.Disenchant.ExpectedMaterials(item.itemID) or {}) do
							Check(scene, row.material)
						end
					end
					for id in pairs(source.session.materials) do
						Check(scene, id)
					end
					AssertEq(Client.GetItemQualityByID(20725), 4, "a material has its own quality")
					QA.Close()
				end
			end
		end)
		QA.Close()
		window.SetDataSource = setSource
		restoreClient()
		if not ok then
			error(err, 0)
		end
		AssertTrue(scenes > 15, "the Disenchant scenes ran")
		AssertTrue(checked[14344] and checked[16202] and checked[20725], "the three added materials were checked")
		for _, id in ipairs({ 14344, 16202, 20725 }) do
			AssertEq(Fixtures.SampleById(id), nil, "a material is a sample only while a scene is open")
		end
	end)

	-- Every field of a client table (a function or a value it holds), for the no-write check.
	local function FieldsOf(t)
		local out = {}
		if type(t) == "table" then
			for k, v in pairs(t) do
				out[k] = v
			end
		end
		return out
	end

	-- Every field of `before` is the same value in `t`, and no field was added or removed.
	local function SameFields(t, before, msg)
		AssertTrue(type(t) == "table", msg .. ": the table is still there")
		local expected = 0
		for k, v in pairs(before) do
			expected = expected + 1
			AssertTrue(rawequal(t[k], v), msg .. ": field " .. tostring(k) .. " is the value it was")
		end
		local now = 0
		for _ in pairs(t) do
			now = now + 1
		end
		AssertEq(now, expected, msg .. ": no field was added or removed")
	end

	Test("QA items: a test writes no client global and no Blizzard table (rawequal before, during and after the run)", function()
		local restoreClient = InstallStandIns()
		local ok, err = pcall(function()
			local gInfo, item, location = _G.GetItemInfo, _G.C_Item, _G.ItemLocation
			local itemFields, locationFields = FieldsOf(item), FieldsOf(location)
			local clientInfo = Agio.Client.GetItemInfo
			local function Verify(msg)
				AssertTrue(rawequal(_G.GetItemInfo, gInfo), msg .. ": _G.GetItemInfo is the same function")
				AssertTrue(rawequal(_G.C_Item, item), msg .. ": the C_Item table is the same table")
				AssertTrue(rawequal(_G.ItemLocation, location), msg .. ": the ItemLocation table is the same table")
				SameFields(item, itemFields, msg .. " C_Item")
				SameFields(location, locationFields, msg .. " ItemLocation")
				AssertTrue(rawequal(Agio.Client, Client), msg .. ": Agio.Client is the same table")
			end
			QA.RunTest(IndexOf(BUY))
			local inOk, inErr = pcall(function()
				Verify("during the test")
				AssertTrue(Agio.Client.GetItemInfo ~= clientInfo, "during the test the QA item data is in Agio.Client")
			end)
			QA.Close()
			Verify("after Close")
			AssertEq(Agio.Client.GetItemInfo, clientInfo, "after Close Agio.Client.GetItemInfo is the client's again")
			if not inOk then
				error(inErr, 0)
			end
		end)
		restoreClient()
		if not ok then
			error(err, 0)
		end
	end)

	-- The language is put back by every test; the strings module keeps the language it had.
	strings.Lang = realLang

	Test("QA: the fixture icon of each sample item is the prototype's ITEM_ICON of that item", function()
		local fh = assert(io.open("../tests/fixtures/design/item-icons.js", "rb"), "cannot open the prototype's app.js")
		local text = fh:read("*a")
		fh:close()
		local block = text:match("const ITEM_ICON = {(.-)};")
		AssertTrue(block ~= nil, "the prototype's ITEM_ICON table is found")
		local icons = {}
		local iconCount = 0
		for proto, icon in block:gmatch("(%w+):%s*\"([^\"]+)\"") do
			icons[proto] = icon
			iconCount = iconCount + 1
		end
		AssertEq(iconCount, 24, "the prototype's ITEM_ICON has the 24 listed items")
		-- The two profession-only samples (the Moonclothe pattern and bag) have no icon art in the prototype: they show the
		-- question mark, the prototype's fallback. The other 24 samples are the listed items, each checked against ITEM_ICON.
		local NO_ART = { patron_luna = true, bolsa_luna = true }
		local samples = Fixtures.SAMPLES
		AssertTrue(#samples == 26, "the sample items are the prototype's 24 listed items and the two profession-only items")
		local withArt = 0
		for i = 1, #samples do
			local sample = samples[i]
			if NO_ART[sample.proto] then
				AssertTrue(icons[sample.proto] == nil, sample.proto .. " has no icon art in the prototype")
				AssertEq(Fixtures.IconOf(sample), "Interface\\Icons\\inv_misc_questionmark", "the question mark icon of " .. sample.proto)
			else
				withArt = withArt + 1
				AssertTrue(icons[sample.proto] ~= nil, "the prototype has an icon for " .. sample.proto)
				AssertEq(Fixtures.IconOf(sample), "Interface\\Icons\\" .. icons[sample.proto], "the icon of " .. sample.proto)
			end
		end
		AssertEq(withArt, 24, "the 24 listed samples are all checked against ITEM_ICON")
	end)
end
