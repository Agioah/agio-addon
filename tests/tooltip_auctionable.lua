-- Offline tests for the Auction House eligibility of the item tooltip: an item the Auction House cannot take (bind on
-- pickup, bind to quest, bound to the account) gets no Agio line; an unknown item is never hidden; the template alone
-- decides, so a quest item class without a quest bind type is auctionable. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local ItemInfo = Agio.ItemInfo
	local Tooltip = Agio.MODULES.ItemTooltip

	local BOP, QUEST_CLASS, QUEST_BIND, ACCOUNT, ACCOUNT_EQUIP, BOE, COMMODITY = 9101, 9102, 9103, 9104, 9105, 9106, 9107
	local UNCACHED, LATER = 9108, 9109

	-- Template data of the fake client: classID, bindType and the two account-bound answers.
	local templates = {}
	local getInfoCalls = 0

	local function InstallClient()
		local api = {}
		function api.GetItemInfo(id)
			getInfoCalls = getInfoCalls + 1
			local t = templates[id]
			if not t then
				return nil
			end
			-- Positional values of C_Item.GetItemInfo: 1 name, 2 link, ... 12 classID, 13 subclassID, 14 bindType.
			return "Item " .. id, "|Hitem:" .. id .. "|h", 1, 1, 1, "Type", "Sub", 1, "", 0, 0, t.classID or 0, 0, t.bindType or 0
		end
		function api.IsItemBindToAccount(id)
			return templates[id] ~= nil and templates[id].account == true
		end
		function api.IsItemBindToAccountUntilEquip(id)
			return templates[id] ~= nil and templates[id].accountEquip == true
		end
		_G.C_Item = api
	end

	local function SetTemplates(list)
		templates = list
	end

	local function FakeTooltip()
		local tip = { lines = {} }
		function tip:AddLine(text)
			self.lines[#self.lines + 1] = { text }
		end
		function tip:AddDoubleLine(left, right)
			self.lines[#self.lines + 1] = { left, right }
		end
		function tip:HookScript() end
		return tip
	end

	-- Hovers an item: runs the real post-call on a fake GameTooltip and returns the tooltip.
	local function Hover(id)
		local prev = _G.GameTooltip
		local tip = FakeTooltip()
		_G.GameTooltip = tip
		Tooltip.DecorateForTests(tip, { id = id })
		_G.GameTooltip = prev
		return tip
	end

	local function HeaderShown(tip)
		return #tip.lines > 0 and tip.lines[2] ~= nil and tip.lines[2][1] == "Agio"
	end

	-- Stores records in the item catalog's table (its own storage, from a reset catalog): the stored template fields.
	local function SeedCatalog(records)
		Agio.ItemCatalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} } -- the saved table, created empty
		for id, rec in pairs(records) do
			_G.AgioItemDB.items[id] = Agio.ItemCatalog.Pack(rec)
		end
	end

	-- A stored catalog record with the template fields the auctionable rule reads.
	local function StoredTemplate(classID, bindType)
		return { name = "Item", quality = 1, itemLevel = 1, requiredLevel = 0, classID = classID, subclassID = 0,
			equipLoc = "", bindType = bindType, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }
	end

	-- Runs fn with the client stub installed and the item cache reset, restoring the real globals afterwards. The item
	-- catalog starts empty too, so a test seeds it on purpose.
	local function WithClient(fn)
		local prevItem = _G.C_Item
		local prevTip = _G.GameTooltip
		local prevLog = Agio.Log
		local ok, err = pcall(function()
			InstallClient()
			ItemInfo.ResetForTests()
			Agio.ItemCatalog.ResetForTests()
			getInfoCalls = 0
			fn()
		end)
		_G.C_Item, _G.GameTooltip, Agio.Log = prevItem, prevTip, prevLog
		if not ok then
			error(err, 0)
		end
	end

	local function Templates()
		return {
			[BOP] = { classID = 15, bindType = 1 },
			[QUEST_CLASS] = { classID = 12, bindType = 0 },
			[QUEST_BIND] = { classID = 15, bindType = 4 },
			[ACCOUNT] = { classID = 15, bindType = 0, account = true },
			[ACCOUNT_EQUIP] = { classID = 15, bindType = 0, accountEquip = true },
			-- A bind-on-equip template is auctionable whatever the copy in the bags is (template only).
			[BOE] = { classID = 4, bindType = 2 },
			[COMMODITY] = { classID = 7, bindType = 0 },
		}
	end

	Test("ItemInfo.IsAuctionable: bind on pickup, quest bind and account-bound templates are not auctionable", function()
		WithClient(function()
			SetTemplates(Templates())
			local ok, reason = ItemInfo.IsAuctionable(BOP)
			AssertEq(ok, false, "bind on pickup is not auctionable")
			AssertEq(reason, "bind_on_pickup", "reason of bind on pickup")
			ok, reason = ItemInfo.IsAuctionable(QUEST_BIND)
			AssertEq(ok, false, "a quest bind type is not auctionable")
			AssertEq(reason, "quest", "reason of a quest bind type")
			ok, reason = ItemInfo.IsAuctionable(ACCOUNT)
			AssertEq(ok, false, "bound to the account is not auctionable")
			AssertEq(reason, "account_bound", "reason of account-bound")
			ok, reason = ItemInfo.IsAuctionable(ACCOUNT_EQUIP)
			AssertEq(ok, false, "bound to the account until equipped is not auctionable")
			AssertEq(reason, "account_bound", "reason of account-bound until equipped")
		end)
	end)

	Test("ItemInfo.IsAuctionable: bind on equip, no-bind and quest-class templates are auctionable", function()
		WithClient(function()
			SetTemplates(Templates())
			AssertEq(ItemInfo.IsAuctionable(BOE), true, "a bind-on-equip template is auctionable")
			AssertEq(ItemInfo.IsAuctionable(COMMODITY), true, "a no-bind commodity is auctionable")
			-- The quest item class alone does not block the Auction House: only the quest bind type does.
			AssertEq(ItemInfo.IsAuctionable(QUEST_CLASS), true, "a quest class item with no bind type is auctionable")
		end)
	end)

	Test("ItemInfo.IsAuctionable: a stored quest class record with no bind type is auctionable from the catalog", function()
		WithClient(function()
			local STORED_QUEST_CLASS = 9133
			SetTemplates({})
			SeedCatalog({ [STORED_QUEST_CLASS] = StoredTemplate(12, 0) })
			local ok, reason = ItemInfo.IsAuctionable(STORED_QUEST_CLASS)
			AssertEq(ok, true, "a stored quest class item with no bind type is auctionable")
			AssertEq(reason, nil, "no reason for an auctionable item")
			AssertEq(getInfoCalls, 0, "the catalog answers, the client template is not read")
		end)
	end)

	Test("ItemInfo.IsAuctionable: an uncached item is unknown and is evaluated again once the client has it", function()
		WithClient(function()
			SetTemplates(Templates())
			local ok, reason = ItemInfo.IsAuctionable(UNCACHED)
			AssertEq(ok, nil, "an uncached item is unknown, not hidden")
			AssertEq(reason, nil, "no reason for an unknown item")

			templates[UNCACHED] = { classID = 15, bindType = 1 }
			ok, reason = ItemInfo.IsAuctionable(UNCACHED)
			AssertEq(ok, false, "the next call answers once the item is cached")
			AssertEq(reason, "bind_on_pickup", "and gives its reason")
		end)
	end)

	Test("ItemInfo.IsAuctionable: a known template is cached per itemID (one client read)", function()
		WithClient(function()
			SetTemplates(Templates())
			ItemInfo.IsAuctionable(COMMODITY)
			ItemInfo.IsAuctionable(COMMODITY)
			ItemInfo.IsAuctionable("item:" .. COMMODITY)
			AssertEq(getInfoCalls, 1, "the template is read from the client once")
		end)
	end)

	Test("ItemInfo.IsAuctionable: the item catalog answers first, without a client read", function()
		WithClient(function()
			local STORED_BOP = 9130
			SetTemplates({})
			SeedCatalog({ [STORED_BOP] = StoredTemplate(15, 1) })
			local ok, reason = ItemInfo.IsAuctionable(STORED_BOP)
			AssertEq(ok, false, "a stored bind-on-pickup item is not auctionable")
			AssertEq(reason, "bind_on_pickup", "the catalog gives the reason")
			AssertEq(getInfoCalls, 0, "the client template is not read when the catalog answers")
		end)
	end)

	Test("ItemInfo.IsAuctionable: a later catalog answer is not shadowed by a client verdict cached earlier", function()
		WithClient(function()
			local LATER_BOP = 9131
			SetTemplates({ [LATER_BOP] = { classID = 15, bindType = 0 } })
			AssertEq(ItemInfo.IsAuctionable(LATER_BOP), true, "the client template answers first: auctionable")
			-- The catalog is filled afterwards and says bind on pickup: the cached client verdict must not win.
			SeedCatalog({ [LATER_BOP] = StoredTemplate(15, 1) })
			local ok, reason = ItemInfo.IsAuctionable(LATER_BOP)
			AssertEq(ok, false, "the catalog answer replaces the cached client verdict")
			AssertEq(reason, "bind_on_pickup", "with its reason")
		end)
	end)

	Test("ItemInfo.IsAuctionable: without a stored record the client template answers, and so after a catalog clear", function()
		WithClient(function()
			local FALLBACK = 9132
			SetTemplates({ [FALLBACK] = { classID = 15, bindType = 1 } })
			local ok, reason = ItemInfo.IsAuctionable(FALLBACK)
			AssertEq(ok, false, "the client template answers while the catalog has no record")
			AssertEq(reason, "bind_on_pickup", "with the client's reason")
			AssertEq(getInfoCalls, 1, "the client template was read once")
			-- Catalog emptied: the client verdict remains the answer, from its cache.
			SeedCatalog({})
			ok, reason = ItemInfo.IsAuctionable(FALLBACK)
			AssertEq(ok, false, "still not auctionable after the catalog is empty")
			AssertEq(reason, "bind_on_pickup", "the cached client reason")
			AssertEq(getInfoCalls, 1, "no second client read")
		end)
	end)

	Test("Tooltip: bind on pickup, quest bind and account-bound items get no Agio line", function()
		WithClient(function()
			SetTemplates(Templates())
			Agio.Config.Init()
			for _, id in ipairs({ BOP, QUEST_BIND, ACCOUNT, ACCOUNT_EQUIP }) do
				local tip = Hover(id)
				AssertEq(#tip.lines, 0, "item " .. id .. " gets no line at all, not even the header")
			end
		end)
	end)

	Test("Tooltip: auctionable items keep the Agio header and lines", function()
		WithClient(function()
			SetTemplates(Templates())
			Agio.Config.Init()
			local boe = Hover(BOE)
			AssertTrue(HeaderShown(boe), "a bind-on-equip item shows the Agio header")
			AssertTrue(#boe.lines > 1, "and its value lines")
			local commodity = Hover(COMMODITY)
			AssertTrue(HeaderShown(commodity), "a commodity shows the Agio header")
			AssertTrue(#commodity.lines > 1, "and its value lines")
			-- A quest item class without the quest bind type is auctionable: the normal lines, not only the disenchant line.
			local questClass = Hover(QUEST_CLASS)
			AssertTrue(HeaderShown(questClass), "a quest class item shows the Agio header")
			AssertTrue(#questClass.lines > 1, "and its value lines, not only the disenchant line")
		end)
	end)

	Test("Tooltip: an uncached item is not hidden", function()
		WithClient(function()
			SetTemplates(Templates())
			Agio.Config.Init()
			local tip = Hover(UNCACHED)
			AssertTrue(HeaderShown(tip), "an item the client has not cached still shows its lines")
		end)
	end)

	Test("Tooltip: a skipped item logs tooltip.skipped at debug once per itemID", function()
		WithClient(function()
			-- Fresh ids: the skip log is written once per item for the whole session, and the cases above used the others.
			local LOG_BOP, LOG_QUEST = 9120, 9121
			local list = Templates()
			list[LOG_BOP] = { classID = 15, bindType = 1 }
			list[LOG_QUEST] = { classID = 15, bindType = 4 }
			SetTemplates(list)
			Agio.Config.Init()
			local logged = {}
			Agio.Log = function(level, mod, evt, msg, data)
				logged[#logged + 1] = { level = level, mod = mod, evt = evt, data = data }
			end
			Hover(LOG_BOP)
			Hover(LOG_BOP)
			Hover(LOG_QUEST)
			local skips = {}
			for _, entry in ipairs(logged) do
				if entry.evt == "tooltip.skipped" then
					skips[#skips + 1] = entry
				end
			end
			AssertEq(#skips, 2, "one debug line per skipped itemID")
			AssertEq(skips[1].level, "debug", "logged at debug")
			AssertEq(skips[1].mod, "tooltips", "logged by the tooltips module")
			AssertEq(skips[1].data.itemID, LOG_BOP, "the item id is logged")
			AssertEq(skips[1].data.reason, "bind_on_pickup", "the reason is logged")
			AssertEq(skips[2].data.reason, "quest", "the quest reason is logged")
		end)
	end)
end
