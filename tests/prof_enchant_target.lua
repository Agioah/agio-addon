-- Offline tests for enchant target handling in Agio_Professions/Core/CraftQueue.lua.
-- Covers: target cast (CraftEnchant + ItemLocation), cursor fallback, missing client API,
-- enchanting recipe that creates an item, GUID move/gone/mismatch, single confirmation via
-- UNIT_SPELLCAST_SUCCEEDED, failed/interrupted casts, mixed pending crafts, combat block,
-- and candidate search across equipped items and bags (only equipped, only bags, both, none).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local CQ = Agio.CraftQueue
	AssertTrue(CQ ~= nil, "CraftQueue must be loaded before this test")

	local KEY = "Tester@pve"

	local function WithEnv(fn)
		local savedTs = _G.C_TradeSkillUI
		local savedItem = _G.C_Item
		local savedContainer = _G.C_Container
		local savedLoc = _G.ItemLocation
		local savedInvLink = _G.GetInventoryItemLink
		local savedCombat = _G.InCombatLockdown
		local savedTarget = _G.SpellIsTargeting
		local savedNumBags = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS
		local savedGetTime = _G.GetTime
		local savedHidePopup = _G.StaticPopup_Hide
		local savedPopupVisible = _G.StaticPopup_Visible
		local savedUnitCasting = _G.UnitCastingInfo
		local savedTimer = _G.C_Timer
		local savedTooltip = _G.C_TooltipInfo
		local savedEnchLine = _G.ENCHANTED_TOOLTIP_LINE
		local savedKey = Agio.Characters.GetCurrentKey
		local savedStore = Agio.db.profQueue
		local savedNotify = Agio.Kit and Agio.Kit.Notify

		Agio.Characters.GetCurrentKey = function() return KEY end
		Agio.db.profQueue = {}
		CQ.ResetPendingForTests()
		CQ.ResetTargetsForTests()

		local notifies = {}
		if Agio.Kit then
			Agio.Kit.Notify = function(text, kind)
				notifies[#notifies + 1] = { text = text, kind = kind }
			end
		end

		local ok, err = pcall(fn, notifies)
		CQ.ResetPendingForTests()
		CQ.ResetTargetsForTests()
		_G.C_TradeSkillUI = savedTs
		_G.C_Item = savedItem
		_G.C_Container = savedContainer
		_G.ItemLocation = savedLoc
		_G.GetInventoryItemLink = savedInvLink
		_G.InCombatLockdown = savedCombat
		_G.SpellIsTargeting = savedTarget
		_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = savedNumBags
		_G.GetTime = savedGetTime
		_G.StaticPopup_Hide = savedHidePopup
		_G.StaticPopup_Visible = savedPopupVisible
		_G.UnitCastingInfo = savedUnitCasting
		_G.C_Timer = savedTimer
		_G.C_TooltipInfo = savedTooltip
		_G.ENCHANTED_TOOLTIP_LINE = savedEnchLine
		Agio.Characters.GetCurrentKey = savedKey
		Agio.db.profQueue = savedStore
		if Agio.Kit then
			Agio.Kit.Notify = savedNotify
		end
		if not ok then
			error(err, 0)
		end
	end

	local function MakeMockLocations(equipped, bags)
		local guidToLoc = {}
		local locToGuid = {}
		local function MakeLoc(bag, slot, guid)
			local loc = {
				bag = bag,
				slot = slot,
				IsEquipmentSlot = function(self) return self.bag == nil end,
				GetEquipmentSlot = function(self) return self.slot end,
				IsBagAndSlot = function(self) return self.bag ~= nil end,
				GetBagAndSlot = function(self) return self.bag, self.slot end,
			}
			if guid then
				guidToLoc[guid] = loc
				locToGuid[bag and ("b:" .. bag .. ":" .. slot) or ("e:" .. slot)] = guid
			end
			return loc
		end
		for slot, item in pairs(equipped or {}) do
			MakeLoc(nil, slot, item.guid)
		end
		for key, item in pairs(bags or {}) do
			local b, s = string.match(key, "^(%d+):(%d+)$")
			MakeLoc(tonumber(b), tonumber(s), item.guid)
		end

		_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 1
		_G.GetInventoryItemLink = function(unit, slot)
			if unit == "player" and equipped and equipped[slot] then
				return equipped[slot].link
			end
			return nil
		end
		_G.C_Container = {
			GetContainerNumSlots = function(bag)
				if bag == 0 then return 4 end
				return 2
			end,
			GetContainerItemLink = function(bag, slot)
				local it = bags and bags[bag .. ":" .. slot]
				return it and it.link or nil
			end,
		}
		_G.ItemLocation = {
			CreateFromEquipmentSlot = function(_, slot)
				local it = equipped and equipped[slot]
				return MakeLoc(nil, slot, it and it.guid or nil)
			end,
			CreateFromBagAndSlot = function(_, bag, slot)
				local it = bags and bags[bag .. ":" .. slot]
				return MakeLoc(bag, slot, it and it.guid or nil)
			end,
		}
		_G.C_Item = {
			GetItemLocation = function(guid)
				return guidToLoc[guid]
			end,
			GetItemGUID = function(loc)
				local k = loc.bag and ("b:" .. loc.bag .. ":" .. loc.slot) or ("e:" .. loc.slot)
				return locToGuid[k]
			end,
			GetItemInfoInstant = function(link)
				for _, it in pairs(equipped or {}) do
					if it.link == link then return it.id, nil, nil, it.equipLoc, it.icon, it.classID, it.subclassID end
				end
				for _, it in pairs(bags or {}) do
					if it.link == link then return it.id, nil, nil, it.equipLoc, it.icon, it.classID, it.subclassID end
				end
				return nil
			end,
			GetItemInfo = function(link)
				for _, it in pairs(equipped or {}) do
					if it.link == link then return it.name, it.link, it.quality or 2, 1, 1, nil, nil, 1, it.equipLoc, it.icon end
				end
				for _, it in pairs(bags or {}) do
					if it.link == link then return it.name, it.link, it.quality or 2, 1, 1, nil, nil, 1, it.equipLoc, it.icon end
				end
				return nil
			end,
		}
	end

	local function StoreQueue(list)
		Agio.db.profQueue[KEY] = list
		return list
	end

	Test("EnchantTarget: casts with CraftEnchant and ItemLocation when target is valid", function()
		WithEnv(function()
			local chest = { guid = "Item-1-Chest", id = 1001, link = "|cff0070dd|Hitem:1001:0|h[Test Chest]|h|r", name = "Test Chest", equipLoc = "INVTYPE_CHEST", quality = 3, icon = 111 }
			MakeMockLocations({ [5] = chest }, {})
			local enchanted, gotLoc = 0, nil
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Test" } end,
				IsEnchantTargetValid = function(_, guid) return guid == chest.guid end,
				CraftEnchant = function(recipeID, num, _, loc)
					AssertEq(recipeID, 501, "recipeID")
					AssertEq(num, 1, "one cast")
					enchanted = enchanted + 1
					gotLoc = loc
				end,
			}
			AssertTrue(CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, name = chest.name, link = chest.link, where = "equipped", slot = 5 }), "target set")
			local q = StoreQueue({ { recipeID = 501, count = 2 } })
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, true, "sent")
			AssertEq(reason, nil, "no error")
			AssertEq(enchanted, 1, "CraftEnchant called once")
			AssertTrue(gotLoc ~= nil and gotLoc:IsEquipmentSlot() and gotLoc:GetEquipmentSlot() == 5, "equipment ItemLocation passed")
			AssertEq(q[1].count, 2, "queue waits for confirmation")
		end)
	end)

	Test("EnchantTarget: without target falls back to CraftRecipe cursor way with notice", function()
		WithEnv(function(notifies)
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Bracer - Test" } end,
				CraftRecipe = function(recipeID, num)
					AssertEq(recipeID, 502, "recipeID")
					AssertEq(num, 1, "one cast")
					crafted = crafted + 1
				end,
			}
			local q = StoreQueue({ { recipeID = 502, count = 1 } })
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, true, "sent cursor way")
			AssertEq(reason, nil, "no error")
			AssertEq(crafted, 1, "CraftRecipe called")
			AssertEq(#notifies, 1, "one notice")
			AssertEq(notifies[1].kind, "info", "info toast")
		end)
	end)

	Test("EnchantTarget: client without CraftEnchant or ItemLocation uses cursor way", function()
		WithEnv(function()
			local chest = { guid = "Item-2-Chest", id = 1002, link = "|Hitem:1002:0|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST" }
			MakeMockLocations({ [5] = chest }, {})
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Test" } end,
				IsEnchantTargetValid = function() return true end,
				CraftRecipe = function() crafted = crafted + 1 end,
			}
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5 })
			local q = StoreQueue({ { recipeID = 503, count = 1 } })
			local ok = CQ.CraftNext(q)
			AssertEq(ok, true, "sent via CraftRecipe fallback")
			AssertEq(crafted, 1, "CraftRecipe called")
		end)
	end)

	Test("EnchantTarget: enchanting recipe that creates an item stays a normal craft", function()
		WithEnv(function()
			local crafted, enchanted = 0, 0
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { name = "Runed Copper Rod", outputItemID = 6218 } end,
				GetRecipeInfo = function() return { isEnchantingRecipe = true } end,
				CraftRecipe = function() crafted = crafted + 1 end,
				CraftEnchant = function() enchanted = enchanted + 1 end,
			}
			AssertEq(CQ.IsEnchantRecipe(600), false, "rod creates an item so it is not an item enchant")
			local q = StoreQueue({ { recipeID = 600, count = 1 } })
			local ok = CQ.CraftNext(q)
			AssertEq(ok, true, "crafted normally")
			AssertEq(crafted, 1, "CraftRecipe used")
			AssertEq(enchanted, 0, "CraftEnchant not used")
		end)
	end)

	Test("EnchantTarget: target moved in bags keeps tracking by GUID", function()
		WithEnv(function()
			local bracer = { guid = "Item-Move-1", id = 1003, link = "|Hitem:1003:0|h[Bracer]|h", name = "Bracer", equipLoc = "INVTYPE_WRIST" }
			MakeMockLocations({}, { ["0:1"] = bracer })
			CQ.SetEnchantTarget({ guid = bracer.guid, itemID = bracer.id, where = "bags", bag = 0, slot = 1 })
			MakeMockLocations({}, { ["1:2"] = bracer })
			local live = CQ.GetEnchantTarget()
			AssertTrue(live ~= nil, "target still found after move")
			AssertEq(live.bag, 1, "new bag")
			AssertEq(live.slot, 2, "new slot")
		end)
	end)

	Test("EnchantTarget: gone target is cleared and notifies the player", function()
		WithEnv(function(notifies)
			local bracer = { guid = "Item-Gone-1", id = 1004, link = "|Hitem:1004:0|h[Bracer]|h", name = "Bracer", equipLoc = "INVTYPE_WRIST" }
			MakeMockLocations({}, { ["0:1"] = bracer })
			CQ.SetEnchantTarget({ guid = bracer.guid, itemID = bracer.id, where = "bags", bag = 0, slot = 1 })
			MakeMockLocations({}, {})
			local live = CQ.GetEnchantTarget()
			AssertEq(live, nil, "gone target cleared")
			AssertEq(#notifies, 1, "toast shown")
			AssertEq(notifies[1].kind, "warn", "warning toast")
		end)
	end)

	Test("EnchantTarget: mismatch keeps target and refuses cast", function()
		WithEnv(function()
			local boots = { guid = "Item-Boots-1", id = 1005, link = "|Hitem:1005:0|h[Boots]|h", name = "Boots", equipLoc = "INVTYPE_FEET" }
			MakeMockLocations({ [8] = boots }, {})
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Test" } end,
				IsEnchantTargetValid = function() return false end,
				CraftEnchant = function() error("should not cast on mismatch") end,
			}
			CQ.SetEnchantTarget({ guid = boots.guid, itemID = boots.id, where = "equipped", slot = 8 })
			local q = StoreQueue({ { recipeID = 504, count = 1 } })
			local ok, reason = CQ.CraftNext(q)
			AssertEq(ok, false, "refused")
			AssertEq(reason, "target_mismatch", "mismatch reason")
			AssertTrue(CQ.GetEnchantTarget() ~= nil, "target kept")
		end)
	end)

	Test("EnchantTarget: success counts once even if crafted result event also arrives", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Boots" } end,
				CraftRecipe = function()
					_G.SpellIsTargeting = function() return true end
				end,
			}
			local q = StoreQueue({ { recipeID = 505, count = 2 } })
			AssertEq(CQ.CraftNext(q), true, "sent")
			AssertEq(CQ.ConfirmCraft(), false, "TRADE_SKILL_ITEM_CRAFTED_RESULT never confirms an enchant")
			AssertEq(q[1].count, 2, "still 2")
			AssertEq(CQ.OnSpellcastSucceeded("player", "cast-1", 505), true, "spellcast succeeded confirms once")
			AssertEq(q[1].count, 1, "decremented once")
			AssertEq(CQ.OnSpellcastSucceeded("player", "cast-1", 505), false, "second event ignored")
			AssertEq(q[1].count, 1, "still 1")
		end)
	end)

	Test("EnchantTarget: failed and interrupted casts clear pending without decrementing queue", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Boots" } end,
				CraftRecipe = function() end,
			}
			local q = StoreQueue({ { recipeID = 506, count = 2 } })
			CQ.CraftNext(q)
			AssertEq(CQ.OnSpellcastStopped("failed", "player", "c1", 506), true, "failed removed pending")
			AssertEq(CQ.GetPendingCountForTests(), 0, "pending empty")
			AssertEq(q[1].count, 2, "queue untouched")
			CQ.CraftNext(q)
			AssertEq(CQ.OnSpellcastStopped("interrupted", "player", "c2", 506), true, "interrupted removed pending")
			AssertEq(CQ.GetPendingCountForTests(), 0, "pending empty")
			AssertEq(q[1].count, 2, "queue untouched")
		end)
	end)

	Test("EnchantTarget: mixed pending crafts never cross-confirm each other", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function(id)
					if id == 701 then return { recipeType = 3, name = "Enchant Cloak" } end
					return { recipeType = 1, name = "Bolt of Cloth", outputItemID = 2996 }
				end,
				CraftRecipe = function(id)
					if id == 701 then
						_G.SpellIsTargeting = function() return true end
					end
				end,
			}
			local q = StoreQueue({ { recipeID = 701, count = 1 }, { recipeID = 702, count = 1 } })
			CQ.CraftNext(q)
			CQ.CraftNext({ { recipeID = 702, count = 1 } })
			AssertEq(CQ.GetPendingCountForTests(), 2, "two pending")
			AssertEq(CQ.ConfirmCraft(), true, "normal result confirms only normal craft")
			AssertEq(q[1].recipeID, 701, "enchant still waiting")
			AssertEq(q[1].count, 1, "enchant still 1")
			AssertEq(CQ.OnSpellcastSucceeded("player", "c-ench", 701), true, "spellcast confirms enchant")
			AssertEq(#q, 0, "both gone after their own events")
		end)
	end)

	Test("EnchantTarget: combat blocks enchants only; normal crafts proceed", function()
		WithEnv(function()
			_G.InCombatLockdown = function() return true end
			local crafted = 0
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function(id)
					if id == 703 then return { recipeType = 3, name = "Enchant Cloak" } end
					return { recipeType = 1, name = "Bolt of Cloth", outputItemID = 2996 }
				end,
				CraftRecipe = function() crafted = crafted + 1 end,
			}
			local ok, reason = CQ.CraftNext(StoreQueue({ { recipeID = 703, count = 1 } }))
			AssertEq(ok, false, "enchant blocked in combat")
			AssertEq(reason, "in_combat", "combat reason")
			AssertEq(crafted, 0, "enchant not cast")
			local okNorm = CQ.CraftNext(StoreQueue({ { recipeID = 704, count = 1 } }))
			AssertEq(okNorm, true, "normal craft allowed in combat")
			AssertEq(crafted, 1, "normal craft sent")
		end)
	end)

	Test("EnchantTarget: second click while casting is refused and castGUID protects the active cast", function()
		WithEnv(function()
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Cloak" } end,
				CraftRecipe = function()
					_G.SpellIsTargeting = function() return true end
				end,
			}
			local q = StoreQueue({ { recipeID = 710, count = 2 } })
			AssertEq(CQ.CraftNext(q), true, "first sent")
			AssertEq(CQ.OnSpellcastSent("player", "t", "CAST-1", 710), true, "bound castGUID")
			local ok2, reason2 = CQ.CraftNext(q)
			AssertEq(ok2, false, "second refused")
			AssertEq(reason2, "targeting", "blocked while targeting")
			_G.SpellIsTargeting = function() return false end
			local ok3, reason3 = CQ.CraftNext(q)
			AssertEq(ok3, false, "still refused while casting")
			AssertEq(reason3, "casting", "casting reason")
			AssertEq(CQ.OnSpellcastStopped("failed", "player", "CAST-OTHER", 710), false, "other castGUID ignored")
			AssertEq(CQ.GetPendingCountForTests(), 1, "active cast still pending")
			AssertEq(CQ.OnSpellcastSucceeded("player", "CAST-1", 710), true, "matching castGUID confirms")
			AssertEq(q[1].count, 1, "decremented once")
		end)
	end)

	Test("EnchantTarget: stale cursor entry is dropped when targeting ended without starting a cast", function()
		WithEnv(function()
			local now = 50
			_G.GetTime = function() return now end
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Cloak" } end,
				CraftRecipe = function()
					_G.SpellIsTargeting = function() return true end
				end,
			}
			local q = StoreQueue({ { recipeID = 711, count = 1 } })
			CQ.CraftNext(q)
			AssertEq(CQ.GetPendingCountForTests(), 1, "pending cursor cast")
			_G.SpellIsTargeting = function() return false end
			now = 53
			AssertEq(CQ.OnSpellcastSucceeded("player", "MANUAL-CAST", 999), false, "another spell confirms nothing")
			AssertEq(CQ.GetPendingCountForTests(), 0, "stale entry dropped")
			AssertEq(q[1].count, 1, "queue untouched")
			AssertEq(CQ.OnSpellcastSucceeded("player", "MANUAL-CAST-2", 711), true, "the queued enchant cast outside Agio counts")
			AssertEq(#q, 0, "it leaves the queue")
		end)
	end)

	Test("EnchantTarget: fixed-target send with no event unlocks after 2s, stays locked during bind popup, and keeps matching castGUID SUCCEEDED", function()
		WithEnv(function()
			local now = 100
			_G.GetTime = function() return now end
			local chest = { guid = "Item-Lock-1", id = 5001, link = "|Hitem:5001:0|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST" }
			MakeMockLocations({ [5] = chest }, {})
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest" } end,
				IsEnchantTargetValid = function() return true end,
				CraftEnchant = function() end,
			}
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5 })
			local q = StoreQueue({ { recipeID = 740, count = 2 } })
			AssertEq(CQ.CraftNext(q), true, "first fixed-target sent")

			-- Within 2s: still locked
			local okSoon, reasonSoon = CQ.CraftNext(q)
			AssertEq(okSoon, false, "locked within 2s")
			AssertEq(reasonSoon, "casting", "casting reason")

			-- After 2s but bind box visible: still locked
			now = 105
			_G.StaticPopup_Visible = function(name) return name == "BIND_ENCHANT" end
			local okBind, reasonBind = CQ.CraftNext(q)
			AssertEq(okBind, false, "locked while bind popup visible")
			AssertEq(reasonBind, "casting", "casting reason during popup")

			-- After 2s and no popup/cast/target: stale dropped and new click allowed
			_G.StaticPopup_Visible = function() return false end
			AssertEq(CQ.CraftNext(q), true, "unlocked after 2s with no event")

			-- Success arriving after cast ended (and after 2s) still counts when castGUID matches
			CQ.OnSpellcastSent("player", "t", "CAST-EDGE", 740)
			now = 120
			_G.UnitCastingInfo = function() return nil end
			AssertEq(CQ.OnSpellcastSucceeded("player", "CAST-EDGE", 740), true, "edge SUCCEEDED with matching castGUID counts once")
			AssertEq(q[1].count, 1, "decremented once")
		end)
	end)

	Test("EnchantTarget: replace box shown after answer is hidden again on the next frame", function()
		WithEnv(function()
			local now = 300
			_G.GetTime = function() return now end
			local chest = { guid = "Item-Hide-1", id = 5002, link = "|Hitem:5002:1900|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST" }
			MakeMockLocations({ [5] = chest }, {})
			local hidden, deferred = {}, nil
			_G.StaticPopup_Hide = function(ev) hidden[#hidden + 1] = ev end
			_G.C_Timer = { After = function(delay, fn) AssertEq(delay, 0, "next frame delay"); deferred = fn end }
			_G.C_Item.ReplaceTradeskillEnchant = function() end
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest" } end,
				IsEnchantTargetValid = function() return true end,
				CraftEnchant = function() end,
			}
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5 })
			CQ.CraftNext(StoreQueue({ { recipeID = 741, count = 1 } }))
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), true, "answered")
			AssertEq(#hidden, 1, "hidden immediately")
			AssertTrue(deferred ~= nil, "scheduled next-frame hide")
			deferred()
			AssertEq(#hidden, 2, "hidden again on next frame")
			AssertEq(hidden[2], "REPLACE_TRADESKILL_ENCHANT", "only that box hidden")
		end)
	end)

	Test("EnchantTarget: whole-word fallback matching and tooltip enchant name", function()
		WithEnv(function()
			local armor = { guid = "Item-Armor", id = 3001, link = "|Hitem:3001:1900|h[Piel de prueba]|h", name = "Piel de prueba", equipLoc = "INVTYPE_CHEST" }
			local mat = { guid = "Item-Mat", id = 3002, link = "|Hitem:3002:0|h[Herb]|h", name = "Herb", equipLoc = "" }
			MakeMockLocations({ [5] = armor }, { ["0:1"] = mat })
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Encantar armadura de piel" } end,
			}
			_G.ENCHANTED_TOOLTIP_LINE = "Enchanted: %s"
			_G.C_TooltipInfo = {
				GetInventoryItem = function()
					return { lines = { { leftText = "Enchanted: Crusader", type = 34 } } }
				end,
			}
			local cands = CQ.GetEnchantCandidates(720)
			AssertEq(#cands.all, 1, "only equippable armor offered, not material")
			AssertEq(cands.equipped[1].hasEnchant, true, "hasEnchant true")
			AssertEq(cands.equipped[1].currentEnchant, "Crusader", "tooltip enchant name used, never #1900")
		end)
	end)

	Test("EnchantTarget: auto-replace answers once for fixed target and refuses cursor, late, missing API, and bind boxes", function()
		WithEnv(function(notifies)
			local now = 100
			_G.GetTime = function() return now end
			local chest = { guid = "Item-Rep-1", id = 4001, link = "|Hitem:4001:1900|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST" }
			MakeMockLocations({ [5] = chest }, {})
			local replaced, hidden = 0, nil
			_G.StaticPopup_Hide = function(ev) hidden = ev end
			_G.C_Item.ReplaceTradeskillEnchant = function() replaced = replaced + 1 end
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest" } end,
				IsEnchantTargetValid = function() return true end,
				CraftEnchant = function() end,
				CraftRecipe = function() end,
			}
			-- No pending cast
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "no pending -> ignored")
			AssertEq(CQ.OnReplaceEnchant("BIND_ENCHANT", "Old", "New"), false, "bind box never answered")
			AssertEq(CQ.OnReplaceEnchant("TRADE_REPLACE_ENCHANT", "Old", "New"), false, "trade replace never answered")

			-- Fixed target answers once
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5 })
			local q = StoreQueue({ { recipeID = 730, count = 1 } })
			AssertEq(CQ.CraftNext(q), true, "sent fixed target")
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), true, "answered once")
			AssertEq(replaced, 1, "ReplaceTradeskillEnchant called")
			AssertEq(hidden, "REPLACE_TRADESKILL_ENCHANT", "popup hidden")
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "second question ignored")
			AssertEq(replaced, 1, "still called once")
			AssertTrue(#notifies >= 2, "replace notice emitted")

			-- Late question ignored (REPLACE_WINDOW_SEC = 20)
			CQ.ResetPendingForTests()
			CQ.CraftNext(q)
			now = 121
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "late question ignored")

			-- Cursor cast never auto-answers
			CQ.ResetPendingForTests()
			CQ.ClearEnchantTarget(true)
			now = 200
			CQ.CraftNext(q)
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "cursor cast never auto-answered")

			-- Missing API leaves popup open
			CQ.ResetPendingForTests()
			_G.C_Item.ReplaceTradeskillEnchant = nil
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5 })
			CQ.CraftNext(q)
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "missing API leaves box open")
		end)
	end)

	Test("EnchantTarget: candidate search covers equipped only, bags only, both, and none", function()
		WithEnv(function()
			local eqChest = { guid = "Eq-Chest", id = 2001, link = "|Hitem:2001:0|h[Eq Chest]|h", name = "Eq Chest", equipLoc = "INVTYPE_CHEST" }
			local bagChest = { guid = "Bag-Chest", id = 2002, link = "|Hitem:2002:0|h[Bag Chest]|h", name = "Bag Chest", equipLoc = "INVTYPE_CHEST" }
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Minor" } end,
				GetEnchantItems = function() return {} end,
			}

			-- Only equipped
			MakeMockLocations({ [5] = eqChest }, {})
			local r1 = CQ.GetEnchantCandidates(801)
			AssertEq(#r1.equipped, 1, "only equipped count")
			AssertEq(#r1.bags, 0, "no bag items")

			-- Only bags
			MakeMockLocations({}, { ["0:1"] = bagChest })
			local r2 = CQ.GetEnchantCandidates(801)
			AssertEq(#r2.equipped, 0, "no equipped items")
			AssertEq(#r2.bags, 1, "only bags count")

			-- Both (API returns only equipped; fallback must add bags without duplicate)
			MakeMockLocations({ [5] = eqChest }, { ["0:1"] = bagChest })
			_G.C_TradeSkillUI.GetEnchantItems = function() return { eqChest.guid } end
			local r3 = CQ.GetEnchantCandidates(801)
			AssertEq(#r3.equipped, 1, "equipped from API")
			AssertEq(#r3.bags, 1, "bags completed by fallback")
			AssertEq(#r3.all, 2, "no duplicates")

			-- None
			MakeMockLocations({}, {})
			_G.C_TradeSkillUI.GetEnchantItems = function() return {} end
			local r4 = CQ.GetEnchantCandidates(801)
			AssertEq(#r4.equipped, 0, "empty equipped")
			AssertEq(#r4.bags, 0, "empty bags")
			AssertEq(#r4.all, 0, "empty all")
		end)
	end)

	Test("EnchantTarget: synchronous replace event inside CraftEnchant is answered once and closes the box", function()
		WithEnv(function()
			local now = 100
			_G.GetTime = function() return now end
			local chest = { guid = "Item-Sync-1", id = 6001, link = "|Hitem:6001:1900|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1 }
			MakeMockLocations({ [5] = chest }, {})
			local replaced, hidden, syncAnswered = 0, {}, nil
			_G.StaticPopup_Hide = function(ev) hidden[#hidden + 1] = ev end
			_G.C_Item.ReplaceTradeskillEnchant = function() replaced = replaced + 1 end
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Minor Health" } end,
				IsEnchantTargetValid = function() return true end,
				CraftEnchant = function()
					syncAnswered = CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New")
				end,
			}
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5, equipLoc = chest.equipLoc, classID = chest.classID, subclassID = chest.subclassID })
			local ok, reason = CQ.CraftNext(StoreQueue({ { recipeID = 7420, count = 1 } }))
			AssertEq(ok, true, "CraftNext succeeded")
			AssertEq(reason, nil, "no error")
			AssertEq(syncAnswered, true, "synchronous replace event answered")
			AssertEq(replaced, 1, "ReplaceTradeskillEnchant called once")
			AssertEq(hidden[1], "REPLACE_TRADESKILL_ENCHANT", "popup closed")
			AssertEq(CQ.OnReplaceEnchant("REPLACE_TRADESKILL_ENCHANT", "Old", "New"), false, "not answered twice")
			AssertEq(replaced, 1, "still called once")
		end)
	end)

	Test("EnchantTarget: failed CraftEnchant leaves nothing pending and sends no sent toast", function()
		WithEnv(function(notifies)
			local chest = { guid = "Item-Fail-1", id = 6002, link = "|Hitem:6002:0|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1 }
			MakeMockLocations({ [5] = chest }, {})
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function() return { recipeType = 3, name = "Enchant Chest - Minor Health" } end,
				IsEnchantTargetValid = function() return true end,
				CraftEnchant = function() error("client refused") end,
			}
			CQ.SetEnchantTarget({ guid = chest.guid, itemID = chest.id, where = "equipped", slot = 5, equipLoc = chest.equipLoc, classID = chest.classID, subclassID = chest.subclassID })
			local ok, reason = CQ.CraftNext(StoreQueue({ { recipeID = 7420, count = 1 } }))
			AssertEq(ok, false, "CraftNext failed")
			AssertEq(reason, "send_failed", "send_failed reason")
			AssertEq(CQ.GetPendingCountForTests(), 0, "pending entry removed on failure")
			AssertEq(#notifies, 0, "no sent toast emitted")
		end)
	end)

	Test("EnchantTarget: EnchantTargets data filters candidates even when client says valid=true for everything", function()
		WithEnv(function()
			local bracer = { guid = "G-Bracer", id = 7001, link = "|Hitem:7001:0|h[Bracer]|h", name = "Bracer", equipLoc = "INVTYPE_WRIST", classID = 4, subclassID = 1 }
			local chest = { guid = "G-Chest", id = 7002, link = "|Hitem:7002:0|h[Chest]|h", name = "Chest", equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1 }
			local robe = { guid = "G-Robe", id = 7003, link = "|Hitem:7003:0|h[Robe]|h", name = "Robe", equipLoc = "INVTYPE_ROBE", classID = 4, subclassID = 1 }
			local twoH = { guid = "G-2H", id = 7004, link = "|Hitem:7004:0|h[Greataxe]|h", name = "Greataxe", equipLoc = "INVTYPE_2HWEAPON", classID = 2, subclassID = 1 }
			local oneH = { guid = "G-1H", id = 7005, link = "|Hitem:7005:0|h[Sword]|h", name = "Sword", equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 7 }
			local shield = { guid = "G-Shield", id = 7006, link = "|Hitem:7006:0|h[Shield]|h", name = "Shield", equipLoc = "INVTYPE_SHIELD", classID = 4, subclassID = 6 }
			local herb = { guid = "G-Herb", id = 7007, link = "|Hitem:7007:0|h[Herb]|h", name = "Herb", equipLoc = "", classID = 7, subclassID = 9 }
			local allGuids = { bracer.guid, chest.guid, robe.guid, twoH.guid, oneH.guid, shield.guid, herb.guid }
			MakeMockLocations(
				{ [9] = bracer, [5] = chest, [16] = twoH, [17] = shield },
				{ ["0:1"] = robe, ["0:2"] = oneH, ["0:3"] = herb }
			)
			local names = {
				[7418] = "Enchant Bracer - Minor Health",
				[7420] = "Enchant Chest - Minor Health",
				[7745] = "Enchant 2H Weapon - Minor Impact",
				[13378] = "Enchant Shield - Minor Stamina",
				[7786] = "Enchant Weapon - Minor Beastslayer",
				[999991] = "Encantar brazales desconocidos",
				[999992] = "Enchant Mystery Thing",
			}
			_G.C_TradeSkillUI = {
				GetRecipeSchematic = function(id) return { recipeType = 3, name = names[id] or "Unknown" } end,
				IsEnchantTargetValid = function() return true end,
				GetEnchantItems = function() return allGuids end,
			}

			local function GuidSet(list)
				local s = {}
				for i = 1, #list.all do s[list.all[i].guid] = true end
				return s
			end

			-- Bracer (7418): only wrist
			local rBracer = CQ.GetEnchantCandidates(7418)
			AssertEq(#rBracer.all, 1, "bracer lists only wrist")
			AssertTrue(GuidSet(rBracer)[bracer.guid], "wrist included")

			-- Chest (7420): chest and robe
			local rChest = CQ.GetEnchantCandidates(7420)
			AssertEq(#rChest.all, 2, "chest lists chest and robe")
			AssertTrue(GuidSet(rChest)[chest.guid] and GuidSet(rChest)[robe.guid], "chest and robe included")

			-- 2H Weapon (7745): only two-handed weapons
			local r2H = CQ.GetEnchantCandidates(7745)
			AssertEq(#r2H.all, 1, "2H weapon lists only 2H")
			AssertTrue(GuidSet(r2H)[twoH.guid], "2H weapon included")

			-- Shield (13378): only shield
			local rShield = CQ.GetEnchantCandidates(13378)
			AssertEq(#rShield.all, 1, "shield lists only shield")
			AssertTrue(GuidSet(rShield)[shield.guid], "shield included")

			-- Weapon (7786): weapons, no shield, no herb
			local rWeapon = CQ.GetEnchantCandidates(7786)
			local ws = GuidSet(rWeapon)
			AssertTrue(ws[twoH.guid] and ws[oneH.guid], "weapons included")
			AssertTrue(not ws[shield.guid], "shield excluded from weapon enchant")
			AssertTrue(not ws[herb.guid], "non-equippable herb excluded")

			-- Unknown recipe with plural Spanish keyword ("brazales") falls back to SLOT_RULES
			local rPlural = CQ.GetEnchantCandidates(999991)
			AssertEq(#rPlural.all, 1, "plural keyword brazales matches only wrist")
			AssertTrue(GuidSet(rPlural)[bracer.guid], "wrist matched by plural fallback")

			-- Unknown recipe with no slot keyword uses client answer, still excludes non-equippable
			local rUnknown = CQ.GetEnchantCandidates(999992)
			AssertEq(#rUnknown.all, 6, "all equippable items allowed when client says true and no rule matches")
			AssertTrue(not GuidSet(rUnknown)[herb.guid], "non-equippable item never listed")
		end)
	end)
end
