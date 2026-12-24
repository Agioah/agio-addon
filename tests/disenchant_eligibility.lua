-- Offline tests of the disenchant eligibility (ItemCatalog.IsDisenchantable): quality, class, slot, the no-disenchant
-- flag, the excluded ids, no bind-type rule (proposal decision 9), the stored record first and one client read that is not
-- stored when the item is unknown. The client (C_Item) and Agio.ItemIds are stand-ins, restored afterwards. Loaded by
-- tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Catalog = Agio.ItemCatalog

	local BASE = { name = "Item", quality = 3, itemLevel = 16, requiredLevel = 0, classID = 4, subclassID = 0,
		equipLoc = "INVTYPE_CHEST", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }

	local function Rec(fields)
		local rec = {}
		for k, v in pairs(BASE) do rec[k] = v end
		for k, v in pairs(fields or {}) do rec[k] = v end
		return rec
	end

	-- The client's GetItemInfo answer (positional values, as Forever returns them).
	local function Returns(rec)
		local v = {}
		v[1], v[3], v[4], v[5] = rec.name, rec.quality, rec.itemLevel, rec.requiredLevel
		v[8], v[9], v[10], v[11] = rec.maxStack, rec.equipLoc, rec.icon, rec.sellPrice
		v[12], v[13], v[14], v[15] = rec.classID, rec.subclassID, rec.bindType, rec.expansion
		return unpack(v, 1, 15)
	end

	local clientItems = {}

	-- Runs fn with a stand-in client (C_Item answers from clientItems), a fresh catalog and a stand-in Agio.ItemIds.
	local function WithClient(fn)
		local prevItem, prevIds = _G.C_Item, Agio.ItemIds
		_G.C_Item = {
			GetItemInfo = function(id)
				local rec = clientItems[id]
				if not rec then return nil end
				return Returns(rec)
			end,
		}
		Agio.ItemIds = { noDisenchant = { [4614] = true } }
		Catalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} }
		local ok, err = pcall(fn)
		_G.C_Item, Agio.ItemIds = prevItem, prevIds
		clientItems = {}
		Catalog.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function Store(id, rec)
		_G.AgioItemDB.items[id] = Catalog.Pack(rec)
	end

	Test("IsDisenchantable: quality 2 to 4 pass; grey (1) and legendary (5) are refused with reason quality", function()
		WithClient(function()
			Store(93001, Rec({ quality = 2, classID = 2, equipLoc = "INVTYPE_WEAPON" }))
			Store(93002, Rec({ quality = 3 }))
			Store(93003, Rec({ quality = 4 }))
			Store(93004, Rec({ quality = 1 }))
			Store(93005, Rec({ quality = 5 }))
			AssertEq(Catalog.IsDisenchantable(93001), true, "uncommon weapon")
			AssertEq(Catalog.IsDisenchantable(93002), true, "rare armor")
			AssertEq(Catalog.IsDisenchantable(93003), true, "epic armor")
			local ok, reason = Catalog.IsDisenchantable(93004)
			AssertEq(ok, false, "grey is not disenchantable")
			AssertEq(reason, "quality", "grey gives quality")
			ok, reason = Catalog.IsDisenchantable(93005)
			AssertEq(ok, false, "legendary is not disenchantable")
			AssertEq(reason, "quality", "legendary gives quality")
		end)
	end)

	Test("IsDisenchantable: only weapon (2) and armor (4) classes; a consumable and a gem give reason class", function()
		WithClient(function()
			Store(93010, Rec({ classID = 0 }))
			Store(93011, Rec({ classID = 3 }))
			local ok, reason = Catalog.IsDisenchantable(93010)
			AssertEq(ok, false, "consumable")
			AssertEq(reason, "class", "consumable gives class")
			ok, reason = Catalog.IsDisenchantable(93011)
			AssertEq(ok, false, "gem")
			AssertEq(reason, "class", "gem gives class")
		end)
	end)

	Test("IsDisenchantable: a shirt and a tabard give reason slot", function()
		WithClient(function()
			Store(93020, Rec({ equipLoc = "INVTYPE_BODY" }))
			Store(93021, Rec({ equipLoc = "INVTYPE_TABARD" }))
			local ok, reason = Catalog.IsDisenchantable(93020)
			AssertEq(ok, false, "shirt")
			AssertEq(reason, "slot", "shirt gives slot")
			ok, reason = Catalog.IsDisenchantable(93021)
			AssertEq(ok, false, "tabard")
			AssertEq(reason, "slot", "tabard gives slot")
		end)
	end)

	Test("IsDisenchantable: no bind-type rule: bind on pickup and account-bound equipment is disenchantable", function()
		WithClient(function()
			Store(93030, Rec({ bindType = 1 }))
			Store(93031, Rec({ bindType = 7, classID = 2, equipLoc = "INVTYPE_WEAPON" }))
			AssertEq(Catalog.IsDisenchantable(93030), true, "a bind-on-pickup rare armor passes")
			AssertEq(Catalog.IsDisenchantable(93031), true, "an account-bound rare weapon passes")
		end)
	end)

	Test("IsDisenchantable: the no-disenchant flag and the excluded ids are refused", function()
		WithClient(function()
			Store(4614, Rec({}))
			local ok, reason = Catalog.IsDisenchantable(4614)
			AssertEq(ok, false, "a no-disenchant item is refused")
			AssertEq(reason, "no_disenchant", "with the no-disenchant reason")
			for _, id in ipairs({ 11287, 11288, 11289, 11290, 247789, 249144, 249234, 249232, 249237, 249385 }) do
				Store(id, Rec({}))
				ok, reason = Catalog.IsDisenchantable(id)
				AssertEq(ok, false, "excluded " .. id .. " is refused")
				AssertEq(reason, "excluded", "with the excluded reason for " .. id)
			end
		end)
	end)

	Test("IsDisenchantable: a stored record answers first, without a client read", function()
		WithClient(function()
			Store(93040, Rec({ quality = 3 }))
			clientItems[93040] = Rec({ quality = 1 }) -- the client would say grey
			AssertEq(Catalog.IsDisenchantable(93040), true, "the stored rare answers, not the client")
		end)
	end)

	Test("IsDisenchantable: an item that is not stored is read once from the client and is not stored", function()
		WithClient(function()
			clientItems[93050] = Rec({ quality = 3, classID = 2, equipLoc = "INVTYPE_WEAPON" })
			local ok, reason, rec = Catalog.IsDisenchantable(93050)
			AssertEq(ok, true, "the client read answers")
			AssertEq(reason, nil, "no reason when eligible")
			AssertEq(rec.itemLevel, 16, "the read record is returned")
			AssertEq(_G.AgioItemDB.items[93050], nil, "the client read is not stored")
		end)
	end)

	Test("IsDisenchantable: an unreadable item is unknown (nil), not refused", function()
		WithClient(function()
			local ok, reason, rec = Catalog.IsDisenchantable(93060)
			AssertEq(ok, nil, "an unknown item is nil")
			AssertEq(reason, nil, "no reason for an unknown item")
			AssertEq(rec, nil, "no record")
		end)
	end)
end
