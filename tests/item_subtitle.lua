-- Offline tests for #241: Agio.ItemInfo.SubtitleInfo (item level for equipment, capacity + subtype for containers,
-- nil when capacity cannot be read, nil for trade goods/consumables, late-loaded items).
return function(Test, AssertEq, AssertTrue)
	local ItemInfo = _G.Agio.ItemInfo
	local Client = _G.Agio.Client

	local function WithClient(infoMap, tipMap, containerFmt, fn)
		local origGetItemInfo = Client.GetItemInfo
		local origHas = Client.Has
		local origReq = Client.RequestLoadItemDataByID
		local origTip = _G.C_TooltipInfo
		local origFmt = _G.CONTAINER_SLOTS
		local requested = {}

		Client.Has = function(name)
			if name == "GetItemInfo" then return true end
			return origHas(name)
		end
		Client.GetItemInfo = function(id)
			local entry = infoMap[id]
			if not entry then return nil end
			return unpack(entry, 1, 14)
		end
		Client.RequestLoadItemDataByID = function(id)
			requested[id] = true
		end
		_G.CONTAINER_SLOTS = containerFmt or "%d Slot %s"
		_G.C_TooltipInfo = {
			GetItemByID = function(id)
				return tipMap and tipMap[id] or nil
			end,
		}
		ItemInfo.ResetForTests()
		local ok, err = pcall(fn, requested)
		ItemInfo.ResetForTests()
		Client.GetItemInfo = origGetItemInfo
		Client.Has = origHas
		Client.RequestLoadItemDataByID = origReq
		_G.C_TooltipInfo = origTip
		_G.CONTAINER_SLOTS = origFmt
		if not ok then
			error(err, 0)
		end
	end

	Test("ItemInfo.SubtitleInfo (#241): returns item level for armor and weapons", function()
		local infoMap = {
			[1001] = { "Spider Silk Cloak", "link", 2, 57, 52, "Armor", "Cloth", 1, "INVTYPE_CLOAK", 1337, 500, 4, 1, 2 },
			[1002] = { "Iron Blade", "link", 2, 34, 29, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 1338, 900, 2, 7, 2 },
		}
		WithClient(infoMap, nil, nil, function()
			local armor = ItemInfo.SubtitleInfo(1001)
			AssertEq(armor and armor.kind, "gear", "armor kind is gear")
			AssertEq(armor and armor.itemLevel, 57, "armor item level is 57")
			local weapon = ItemInfo.SubtitleInfo(1002)
			AssertEq(weapon and weapon.kind, "gear", "weapon kind is gear")
			AssertEq(weapon and weapon.itemLevel, 34, "weapon item level is 34")
		end)
	end)

	Test("ItemInfo.SubtitleInfo (#241): returns slots and subtype for containers when readable", function()
		local infoMap = {
			[2001] = { "Mooncloth Bag", "link", 2, 50, 0, "Container", "Bag", 1, "INVTYPE_BAG", 1339, 1000, 1, 0, 2 },
			[2002] = { "Herb Satchel", "link", 2, 55, 0, "Container", "Herb Bag", 1, "INVTYPE_BAG", 1340, 1000, 1, 2, 2 },
		}
		local tipMap = {
			[2001] = { lines = { { leftText = "Mooncloth Bag" }, { leftText = "16 Slot Bag" } } },
			[2002] = { lines = { { leftText = "Herb Satchel" }, { leftText = "24 Slot Herb Bag" } } },
		}
		WithClient(infoMap, tipMap, "%d Slot %s", function()
			local bag = ItemInfo.SubtitleInfo(2001)
			AssertEq(bag and bag.kind, "bag", "bag kind")
			AssertEq(bag and bag.slots, 16, "bag slots read from tooltip")
			AssertEq(bag and bag.subType, "Bag", "bag subtype")
			local herb = ItemInfo.SubtitleInfo(2002)
			AssertEq(herb and herb.slots, 24, "herb bag slots")
			AssertEq(herb and herb.subType, "Herb Bag", "herb bag subtype")
		end)
	end)

	Test("ItemInfo.SubtitleInfo (#241): returns nil when container capacity cannot be read (never guesses)", function()
		local infoMap = {
			[2003] = { "Mystery Bag", "link", 2, 50, 0, "Container", "Bag", 1, "INVTYPE_BAG", 1341, 1000, 1, 0, 2 },
		}
		WithClient(infoMap, {}, "%d Slot %s", function()
			AssertEq(ItemInfo.SubtitleInfo(2003), nil, "unreadable capacity returns nil")
		end)
	end)

	Test("ItemInfo.SubtitleInfo (#241): returns nil for trade goods and requests uncached items", function()
		local infoMap = {
			[3001] = { "Runecloth", "link", 1, 45, 0, "Trade Goods", "Cloth", 20, "", 1342, 400, 7, 5, 0 },
		}
		WithClient(infoMap, nil, nil, function(requested)
			AssertEq(ItemInfo.SubtitleInfo(3001), nil, "trade goods show no subtitle")
			AssertEq(ItemInfo.SubtitleInfo(9999), nil, "uncached item returns nil")
			AssertTrue(requested[9999] == true, "uncached item is requested")
		end)
	end)
end
