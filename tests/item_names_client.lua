-- Offline tests of the item names (Agio/Core/ItemInfo.lua, issue #147): the client's name comes first (the item catalog's
-- client name, then GetItemNameByID, then the client's cache); the disenchant materials' names that Agio ships are only the
-- last resort while the client has none, the item is then requested from the client, and no caller keeps that shipped name
-- for good (ItemInfo.ClientName reads the client's names only, and the catalog never stores a shipped name).
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/item_names_client.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local ItemInfo = Agio.ItemInfo
	-- A disenchant material with a shipped name in both languages (Agio.DisenchantYields.materialNames).
	local MATERIAL = 10938
	local ES_SHIPPED = "Esencia mágica inferior"
	local EN_SHIPPED = "Lesser Magic Essence"
	local CLIENT_NAME = "Client's name"

	-- Runs fn with GetLocale returning `locale`, the client's item name functions answering `names` (nil = no name yet), and
	-- the requests counted in requests[id]. Everything is put back when fn returns.
	local function WithClient(locale, names, requests, fn)
		local savedLocale = _G.GetLocale
		local savedItem = _G.C_Item
		local stub = {}
		stub.GetItemNameByID = function(id)
			return names[id]
		end
		stub.GetItemInfo = function(id)
			return names[id]
		end
		stub.RequestLoadItemDataByID = function(id)
			requests[id] = (requests[id] or 0) + 1
		end
		_G.C_Item = stub
		_G.GetLocale = function()
			return locale
		end
		ItemInfo.ResetForTests()
		local ok, err = pcall(fn)
		_G.GetLocale = savedLocale
		_G.C_Item = savedItem
		ItemInfo.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("item names: the client's name comes before the name Agio ships", function()
		WithClient("esMX", { [MATERIAL] = CLIENT_NAME }, {}, function()
			AssertEq(ItemInfo.Name(MATERIAL), CLIENT_NAME, "the client's name is shown")
			AssertEq(ItemInfo.ClientName(MATERIAL), CLIENT_NAME, "ClientName gives the client's name")
		end)
	end)

	Test("item names: without a client name, a material shows its shipped name in the language shown and is requested", function()
		local requests = {}
		WithClient("esMX", {}, requests, function()
			AssertEq(ItemInfo.Name(MATERIAL), ES_SHIPPED, "Spanish client: the Spanish shipped name")
			AssertEq(requests[MATERIAL], 1, "the client is asked for the item once")
			ItemInfo.Name(MATERIAL)
			AssertEq(requests[MATERIAL], 1, "asked once, not on every read")
		end)
		WithClient("enUS", {}, {}, function()
			AssertEq(ItemInfo.Name(MATERIAL), EN_SHIPPED, "English client: the English shipped name")
		end)
		WithClient("deDE", {}, {}, function()
			AssertEq(ItemInfo.Name(MATERIAL), EN_SHIPPED, "a language with no shipped name: the English one")
		end)
	end)

	Test("item names: ClientName never answers the shipped name", function()
		WithClient("esMX", {}, {}, function()
			AssertEq(ItemInfo.ClientName(MATERIAL), nil, "no client name, so no name at all for the caller that keeps it")
		end)
	end)

	Test("item names: the shipped name is replaced by the client's name once the client answers", function()
		local names = {}
		WithClient("esMX", names, {}, function()
			AssertEq(ItemInfo.Name(MATERIAL), ES_SHIPPED, "before the answer: the shipped name")
			names[MATERIAL] = CLIENT_NAME
			AssertEq(ItemInfo.Name(MATERIAL), CLIENT_NAME, "after the answer: the client's name, read again")
		end)
	end)

	Test("item names: an item with no name at all (not a material) answers nil and no shipped name is made up", function()
		WithClient("esMX", {}, {}, function()
			AssertEq(ItemInfo.Name(99999999), nil, "no client name and no shipped name: nil")
		end)
	end)

	Test("item names: the catalog never stores a shipped name", function()
		WithClient("esMX", {}, {}, function()
			AssertEq(ItemInfo.Name(MATERIAL), ES_SHIPPED, "the shipped name is shown")
			local rec = Agio.ItemCatalog.Peek(MATERIAL)
			AssertTrue(rec == nil or rec.name == nil, "the catalog holds no name for the item")
		end)
	end)
end
