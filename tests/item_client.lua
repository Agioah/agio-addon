-- Offline tests of the item access layer (Agio/Core/Client.lua): each Agio.Client function is a thin call to the client function
-- that exists at call time (C_Item first, then the legacy global), answers nil when the client has neither, and reads the
-- client at each call (a function swapped in a field is seen at once). The harness installs stand-in client functions for
-- each test and puts back the exact references it found.
-- Loaded by tests/run.lua after the core files (Agio/Core/Client.lua is loaded before ItemKey and ItemInfo).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Client = Agio.Client
	AssertTrue(type(Client) == "table", "the item access layer is loaded")

	-- Puts the given C_Item table and legacy GetItemInfo / ItemLocation in place; returns the function that restores them.
	local function Stand(item, legacyInfo, location)
		local savedItem, savedInfo, savedLocation = _G.C_Item, _G.GetItemInfo, _G.ItemLocation
		_G.C_Item, _G.GetItemInfo, _G.ItemLocation = item, legacyInfo, location
		return function()
			_G.C_Item, _G.GetItemInfo, _G.ItemLocation = savedItem, savedInfo, savedLocation
		end
	end

	Test("Item client: Has is true for a name the client has (C_Item or the legacy global) and false for none", function()
		local restore = Stand({ GetItemInfo = function() return "a" end }, function() return "legacy" end, nil)
		AssertTrue(Client.Has("GetItemInfo"), "C_Item.GetItemInfo is there")
		restore()
		restore = Stand({}, function() return "legacy" end, nil)
		AssertTrue(Client.Has("GetItemInfo"), "the legacy GetItemInfo is there when C_Item has none")
		restore()
		restore = Stand(nil, nil, nil)
		AssertTrue(Client.Has("GetItemInfo") == false, "no client item API at all")
		restore()
	end)

	Test("Item client: GetItemInfo answers from C_Item first, then from the legacy global, and nil with neither", function()
		local restore = Stand({ GetItemInfo = function(id) return "citem " .. id end }, function() return "legacy" end, nil)
		AssertEq(Client.GetItemInfo(7), "citem 7", "C_Item answers first")
		restore()
		restore = Stand({}, function(id) return "legacy " .. id end, nil)
		AssertEq(Client.GetItemInfo(7), "legacy 7", "the legacy global answers when C_Item has none")
		restore()
		restore = Stand({ GetItemInfo = function() return nil end }, function(id) return "legacy " .. id end, nil)
		AssertEq(Client.GetItemInfo(7), "legacy 7", "the legacy global answers when C_Item has no answer for the item")
		restore()
		restore = Stand({}, nil, nil)
		AssertEq(Client.GetItemInfo(7), nil, "no client function: nil")
		restore()
	end)

	Test("Item client: the calls are resolved at call time (a client function installed after load is used)", function()
		local item = {}
		local restore = Stand(item, nil, nil)
		AssertEq(Client.GetItemNameByID(3), nil, "no GetItemNameByID yet: nil")
		item.GetItemNameByID = function(id) return "name " .. id end
		AssertEq(Client.GetItemNameByID(3), "name 3", "the function installed later answers")
		restore()
	end)

	Test("Item client: the id reads answer nil without their client function and the client's value with it", function()
		local item = {
			GetItemIconByID = function() return 134400 end,
			GetItemQualityByID = function() return 3 end,
			GetItemLinkByID = function(id) return "link " .. id end,
			GetItemCount = function(id, bank) return bank and 9 or 4 end,
		}
		local restore = Stand(item, nil, nil)
		AssertEq(Client.GetItemIconByID(1), 134400, "the icon of the client")
		AssertEq(Client.GetItemQualityByID(1), 3, "the quality of the client")
		AssertEq(Client.GetItemLinkByID(5), "link 5", "the link of the client")
		AssertEq(Client.GetItemCount(1, true), 9, "the count of the client, its flags passed on")
		AssertEq(Client.GetItemCount(1, false), 4, "the count of the client without the bank")
		restore()
		restore = Stand({}, nil, nil)
		AssertEq(Client.GetItemIconByID(1), nil, "no icon function: nil")
		AssertEq(Client.GetItemQualityByID(1), nil, "no quality function: nil")
		AssertEq(Client.GetItemLinkByID(1), nil, "no link function: nil")
		AssertEq(Client.GetItemCount(1, true), nil, "no count function: nil")
		restore()
		-- Legacy global GetItemCount (WoW Forever): when C_Item has no count function, or gives no answer.
		local savedLegacy = _G.GetItemCount
		_G.GetItemCount = function(id, bank) return bank and (id == 2 and 7 or 3) or 0 end
		restore = Stand({}, nil, nil)
		AssertEq(Client.GetItemCount(2, true), 7, "the legacy global answers when C_Item has none")
		restore()
		restore = Stand({ GetItemCount = function() return nil end }, nil, nil)
		AssertEq(Client.GetItemCount(2, true), 7, "the legacy global answers when C_Item gives no count")
		restore()
		_G.GetItemCount = savedLegacy
	end)

	Test("Item client: GetItemInfoInstant answers from C_Item first, then the legacy global", function()
		local restore = Stand({ GetItemInfoInstant = function(id) return id, "Trade Goods", "Cloth", "", 133 end }, nil, nil)
		AssertEq(select(5, Client.GetItemInfoInstant(42)), 133, "the icon of the instant answer of C_Item")
		restore()
		restore = Stand({}, nil, nil)
		local savedLegacy = _G.GetItemInfoInstant
		_G.GetItemInfoInstant = function(id) return id, "Armor", "Cloth", "", 9 end
		AssertEq(select(5, Client.GetItemInfoInstant(42)), 9, "the legacy GetItemInfoInstant answers when C_Item has none")
		_G.GetItemInfoInstant = savedLegacy
		restore()
	end)

	Test("Item client: GetItemLinkOf builds the location of the id and reads its link through C_Item.GetItemLink", function()
		local seenLocation
		local location = {
			CreateFromItemID = function(self, id)
				AssertEq(self.tag, "location", "the location class is the receiver")
				return { itemID = id }
			end,
			tag = "location",
		}
		local item = {
			GetItemLink = function(loc)
				seenLocation = loc
				return "link of " .. tostring(loc.itemID)
			end,
		}
		local restore = Stand(item, nil, location)
		AssertEq(Client.GetItemLinkOf(77), "link of 77", "the link of the location")
		AssertEq(seenLocation.itemID, 77, "the location carries the id")
		restore()
		restore = Stand({}, nil, nil)
		AssertEq(Client.GetItemLinkOf(77), nil, "no ItemLocation and no GetItemLink: nil")
		restore()
	end)

	Test("Item client: RequestLoadItemDataByID sends the request to C_Item and does nothing without it", function()
		local asked = {}
		local restore = Stand({ RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end }, nil, nil)
		Client.RequestLoadItemDataByID(12)
		AssertEq(asked[1], 12, "the request reaches C_Item")
		restore()
		restore = Stand({}, nil, nil)
		Client.RequestLoadItemDataByID(12)
		AssertEq(#asked, 1, "no request without the client function")
		restore()
	end)
end
