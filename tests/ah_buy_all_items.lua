-- Offline tests for BrowseIndex.All, the whole catalogue ordered by volume (the Buy tab lists no whole catalogue any more;
-- the QA catalogue still reads it), the counts beside each category (BrowseIndex.CountInFilters), and the class names of the tree read through Agio.Client
-- (C_Item.GetItemClassInfo and GetItemSubClassInfo, never the global table). Only synthetic items are used (obviously fake
-- ids and names). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local BI = Agio.MODULES.BrowseIndex
	assert(BI and Agio.Client, "all items: the browse index and Agio.Client must be loaded first")

	-- Synthetic items: ids 920001 and up. 920004 has no cached name, so it never lists.
	local FAKE = {
		[920001] = { name = "Lingote de prueba", classID = 7, subClassID = 7 },
		[920002] = { name = "Hoja de prueba", classID = 7, subClassID = 9 },
		[920003] = { name = "Capa de prueba", classID = 4, subClassID = 1 },
		[920004] = { name = nil, classID = 7, subClassID = 9 },
		[920005] = { name = "Pocion de prueba", classID = 0, subClassID = 1 },
	}
	-- Synthetic sales per day: 920002 and 920005 tie, so the name decides between them.
	local SALES = { [920001] = 50, [920002] = 500, [920005] = 500 }

	local function ReadFake(id)
		local item = FAKE[id]
		if not item then
			return nil
		end
		return item.name, item.classID, item.subClassID
	end

	local function IndexOfFake()
		local keys = {}
		for id in pairs(FAKE) do
			keys[#keys + 1] = "i:" .. tostring(id)
		end
		table.sort(keys)
		return BI.Build(keys, ReadFake)
	end

	local function SalesOf(entry)
		return SALES[entry.id] or 0
	end

	Test("buy all items: the whole named catalogue, most sold first, then by name", function()
		local index = IndexOfFake()
		local hits, total = BI.All(index, 10, SalesOf)
		AssertEq(total, 4, "the unnamed item is not listed or counted")
		AssertEq(#hits, 4, "every named item is in the list under the limit")
		AssertEq(hits[1].id, 920002, "the most sold item comes first")
		AssertEq(hits[2].id, 920005, "a tie in sales goes by name")
		AssertEq(hits[3].id, 920001, "fewer sales come next")
		AssertEq(hits[4].id, 920003, "an item without sales comes last")
	end)

	Test("buy all items: the list is cut at the limit, and the total stays the whole catalogue", function()
		local index = IndexOfFake()
		local hits, total = BI.All(index, 2, SalesOf)
		AssertEq(#hits, 2, "two rows at most")
		AssertEq(total, 4, "the total is the whole catalogue")
	end)

	Test("buy all items: a category counts its named items, the first row counts the whole catalogue", function()
		local index = IndexOfFake()
		AssertEq(BI.CountInFilters(index, { { classID = 7 } }), 2, "the trade goods class: two named items")
		AssertEq(BI.CountInFilters(index, { { classID = 7, subClassID = 9 } }), 1, "one named item in that subclass")
		AssertEq(BI.CountInFilters(index, nil), 0, "no filter counts nothing (the whole row is the catalogue's own count)")
		AssertEq(index.named, 4, "the catalogue count is the named items")
	end)

	Test("buy all items: the class and subclass names of the tree come from Agio.Client", function()
		local savedApi = _G.C_Item
		_G.C_Item = {
			GetItemClassInfo = function(classID)
				if classID == 7 then
					return "Mercancia de prueba"
				end
				return nil
			end,
			GetItemSubClassInfo = function(classID, subClassID)
				return "Sub " .. tostring(classID) .. "." .. tostring(subClassID)
			end,
		}
		local ok, err = pcall(function()
			AssertEq(Agio.Client.GetItemClassInfo(7), "Mercancia de prueba", "the client's class name")
			AssertEq(Agio.Client.GetItemClassInfo(99), nil, "a class the client does not name is nil")
			AssertEq(Agio.Client.GetItemSubClassInfo(7, 9), "Sub 7.9", "the client's subclass name")
			-- Classes 7 and 0 hold named items, but the client names only class 7: class 0 is left out of the tree.
			local tree = BI.BuildCategories(IndexOfFake())
			AssertEq(#tree, 1, "only the class the client names is in the tree")
			AssertEq(tree[1].name, "Mercancia de prueba", "the class is named by the client")
			AssertEq(#tree[1].subCategories, 2, "its two named subclasses are in the tree")
			AssertEq(tree[1].subCategories[1].name, "Sub 7.7", "a subclass is named by the client")
		end)
		_G.C_Item = savedApi
		if not ok then
			error(err, 0)
		end
	end)

	Test("buy all items: without a client class name a class is left out of the tree", function()
		local savedApi = _G.C_Item
		_G.C_Item = nil
		local ok, err = pcall(function()
			AssertEq(Agio.Client.GetItemClassInfo(7), nil, "no client, no class name")
			AssertEq(#BI.BuildCategories(IndexOfFake()), 0, "a class with no name is not in the tree")
		end)
		_G.C_Item = savedApi
		if not ok then
			error(err, 0)
		end
	end)
end
