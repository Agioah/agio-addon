-- Offline tests of buy list price alerts (#222): Agio_AH/Modules/BuyAlerts.lua,
-- BuyLists.SetItemAlert / GetItemAlert, PrebuiltLists.WouldLoseChanges / Reset,
-- QuickBuyList menu entry, AuctionQueryService/AuctionScanner integration, and cost rules.
return function(Test, AssertEq, AssertTrue)
	local BuyLists = Agio.MODULES.BuyLists
	local BuyAlerts = Agio.MODULES.BuyAlerts
	local Prebuilt = Agio.PrebuiltLists
	local Quick = Agio.UI and Agio.UI.QuickBuyList

	local function WithMocks(fn)
		local origLists = Agio.db and Agio.db.shoppingLists
		local origPresets = Agio.db and Agio.db.shoppingListPresets
		local origNotify = Agio.Kit and Agio.Kit.Notify
		local origIsOpen = Agio.AH and Agio.AH.Gate and Agio.AH.Gate.IsAHOpen
		local origIsSelf = Agio.Characters and Agio.Characters.IsSelf
		local origName = Agio.ItemInfo and Agio.ItemInfo.Name
		local toasts = {}
		local houseOpen = true

		Agio.db = Agio.db or {}
		Agio.db.shoppingLists = {}
		Agio.db.shoppingListPresets = { enabled = {}, deletedPresets = {}, deletedItems = {} }
		Agio.Kit.Notify = function(text, kind, duration)
			toasts[#toasts + 1] = { text = text, kind = kind, duration = duration }
		end
		Agio.AH.Gate.IsAHOpen = function()
			return houseOpen
		end
		if Agio.Characters then
			Agio.Characters.IsSelf = function(name)
				return name == "SelfPlayer" or name == "SelfPlayer-Realm"
			end
		end
		if Agio.ItemInfo then
			Agio.ItemInfo.Name = function(id)
				if id == 13446 then return "Major Healing Potion" end
				if id == 13444 then return "Major Mana Potion" end
				if id == 14047 then return "Runecloth" end
				return nil
			end
		end
		BuyAlerts.ClearTargets()

		local ok, err = pcall(fn, toasts, function(v) houseOpen = v end)

		BuyAlerts.ClearTargets()
		Agio.db.shoppingLists = origLists
		Agio.db.shoppingListPresets = origPresets
		Agio.Kit.Notify = origNotify
		Agio.AH.Gate.IsAHOpen = origIsOpen
		if Agio.Characters then Agio.Characters.IsSelf = origIsSelf end
		if Agio.ItemInfo then Agio.ItemInfo.Name = origName end
		BuyAlerts.Refresh()
		if not ok then error(err, 0) end
	end

	Test("BuyAlerts #222: ParsePrice and FormatInput handle g/s/c, decimals, empty and invalid inputs", function()
		local c, r = BuyAlerts.ParsePrice("10g 50s 25c")
		AssertEq(c, 105025, "full g s c")
		AssertEq(r, nil, "no reason")
		AssertEq(BuyAlerts.FormatInput(105025), "10g 50s 25c", "format roundtrip")

		c, r = BuyAlerts.ParsePrice("10G")
		AssertEq(c, 100000, "uppercase gold")
		AssertEq(BuyAlerts.FormatInput(100000), "10g", "gold only")

		c, r = BuyAlerts.ParsePrice("1.5g")
		AssertEq(c, 15000, "decimal gold")
		c, r = BuyAlerts.ParsePrice("1,5g")
		AssertEq(c, 15000, "comma decimal gold")

		c, r = BuyAlerts.ParsePrice("50s")
		AssertEq(c, 5000, "silver only")
		AssertEq(BuyAlerts.FormatInput(5000), "50s", "format silver only")

		c, r = BuyAlerts.ParsePrice("75c")
		AssertEq(c, 75, "copper only")
		AssertEq(BuyAlerts.FormatInput(75), "75c", "format copper only")

		c, r = BuyAlerts.ParsePrice("")
		AssertEq(c, nil, "empty returns nil")
		AssertEq(r, "empty", "empty reason")

		c, r = BuyAlerts.ParsePrice("0g")
		AssertEq(c, nil, "zero gold returns nil")
		AssertEq(r, "empty", "zero reason")

		for _, bad in ipairs({ "abc", "10", "-5g", "1g 2g", "10g foo", "1.5s", "1.5c" }) do
			c, r = BuyAlerts.ParsePrice(bad)
			AssertEq(c, nil, "invalid: " .. bad)
			AssertEq(r, "invalid", "invalid reason: " .. bad)
		end
	end)

	Test("BuyAlerts #222: BuyLists saves, reads and clears alertCopper; old saved lists load normally", function()
		WithMocks(function()
			-- Old saved list shape with no alertCopper field at all.
			Agio.db.shoppingLists = {
				{ id = "favorites", items = { { id = 14047 } }, groups = {} },
			}
			local fav = BuyLists.FavoriteList()
			AssertEq(BuyLists.GetItemAlert(fav, 14047), nil, "old item has no alert")
			AssertEq(BuyAlerts.Refresh(), false, "no alerts active")

			local ok, why = BuyLists.SetItemAlert(fav, 14047, 9800)
			AssertTrue(ok, "set alert ok")
			AssertEq(why, nil, "no refusal")
			AssertEq(BuyLists.GetItemAlert(fav, 14047), 9800, "alert saved on item")
			AssertEq(fav.items[1].alertCopper, 9800, "saved field is alertCopper")
			AssertEq(BuyAlerts.HasAlerts(), true, "index updated")

			local okBad, whyBad = BuyLists.SetItemAlert(fav, 14047, -5)
			AssertEq(okBad, false, "negative copper refused")
			AssertEq(whyBad, "invalid", "refusal reason")

			local okMiss, whyMiss = BuyLists.SetItemAlert(fav, 99999, 100)
			AssertEq(okMiss, false, "missing item refused")
			AssertEq(whyMiss, "not_found", "missing item reason")

			local okClear = BuyLists.SetItemAlert(fav, 14047, nil)
			AssertTrue(okClear, "clear alert ok")
			AssertEq(BuyLists.GetItemAlert(fav, 14047), nil, "alert cleared")
			AssertEq(fav.items[1].alertCopper, nil, "field cleared")
			AssertEq(BuyAlerts.HasAlerts(), false, "no alerts after clear")
		end)
	end)

	Test("BuyAlerts #222: fires once per drop, re-arms only after price goes above target", function()
		WithMocks(function(toasts)
			BuyAlerts.SetTargetsForTests({ [14047] = 10000 })

			-- First reading at target -> fires.
			BuyAlerts.CheckSearch(14047, 10000, false)
			AssertEq(#toasts, 1, "fires at exact target")
			AssertTrue(toasts[1].text:find("Runecloth", 1, true) ~= nil, "toast names item")
			AssertEq(toasts[1].kind, "info", "toast kind is info")

			-- Still at or below target -> does not fire again.
			BuyAlerts.CheckSearch(14047, 9000, false)
			BuyAlerts.CheckSearch(14047, 8000, false)
			AssertEq(#toasts, 1, "does not repeat while below target")

			-- Goes above target -> re-arms without toast.
			BuyAlerts.CheckSearch(14047, 10001, false)
			AssertEq(#toasts, 1, "no toast when above target")

			-- Drops again -> fires once more.
			BuyAlerts.CheckSearch(14047, 9500, false)
			AssertEq(#toasts, 2, "fires again after re-arming")
		end)
	end)

	Test("BuyAlerts #222: many items in one scan or browse make one toast with the count", function()
		WithMocks(function(toasts)
			BuyAlerts.SetTargetsForTests({ [13446] = 50000, [13444] = 40000, [14047] = 10000 })

			BuyAlerts.CheckBrowse({
				{ id = 13446, minPrice = 45000, isOwner = false },
				{ id = 13444, minPrice = 35000, isOwner = false },
				{ id = 14047, minPrice = 12000, isOwner = false },
			})
			AssertEq(#toasts, 1, "one batch toast, not a row of toasts")
			AssertTrue(toasts[1].text:find("2", 1, true) ~= nil, "toast shows count 2")
		end)
	end)

	Test("BuyAlerts #222: ignores closed house, own auctions, partial scan, and computes unit price in Full Scan", function()
		WithMocks(function(toasts, setHouseOpen)
			BuyAlerts.SetTargetsForTests({ [14047] = 10000 })

			-- House closed -> never fires.
			setHouseOpen(false)
			BuyAlerts.CheckSearch(14047, 5000, false)
			AssertEq(#toasts, 0, "no toast when AH closed")
			AssertEq(BuyAlerts.BeginScan(), nil, "BeginScan returns nil when AH closed")

			setHouseOpen(true)
			-- Own auction in search -> never fires.
			BuyAlerts.CheckSearch(14047, 5000, true)
			AssertEq(#toasts, 0, "no toast for own search auction")

			-- Own auction in browse -> never fires.
			BuyAlerts.CheckBrowse({ { id = 14047, minPrice = 5000, isOwner = true } })
			AssertEq(#toasts, 0, "no toast for own browse auction")

			-- Full scan: stack total 20000 for 10 units = 2000/u; self row at 500/u ignored.
			local check = BuyAlerts.BeginScan()
			AssertTrue(type(check) == "function", "BeginScan active when alerts set")
			check(14047, 1, 500, "SelfPlayer", nil) -- own auction ignored
			check(14047, 10, 20000, "OtherPlayer", nil) -- unit price 2000 <= 10000
			check(13446, 1, 1000, "OtherPlayer", nil) -- not alerted
			BuyAlerts.EndScan(true) -- partial scan ignored
			AssertEq(#toasts, 0, "partial scan does not toast")

			check = BuyAlerts.BeginScan()
			check(14047, 1, 15000, "OtherPlayer", nil) -- 15000/u (1g 50s) above target -> no toast
			check(14047, 20, 200000, "OtherPlayer", nil) -- 10000/u (1g), NOT 20g stack total
			BuyAlerts.EndScan(false)
			AssertEq(#toasts, 1, "complete scan fires once")
			local plain = toasts[1].text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			AssertTrue(plain:find("1g", 1, true) ~= nil, "unit price 1g reported")
			AssertTrue(plain:find("20g", 1, true) == nil, "stack total 20g not reported")
		end)
	end)

	Test("BuyAlerts #222: zero cost BeginScan when no alert is set", function()
		WithMocks(function()
			AssertEq(BuyAlerts.HasAlerts(), false, "no alerts set")
			AssertEq(BuyAlerts.BeginScan(), nil, "BeginScan returns nil when no alerts")
		end)
	end)

	Test("BuyAlerts #222: PrebuiltLists.WouldLoseChanges and Reset treat alertCopper as player data (#260)", function()
		WithMocks(function()
			local key = "dungeon_healer"
			local imported = Prebuilt.Import(Agio.db, { key })
			AssertEq(imported, 1, "preset imported")
			AssertEq(Prebuilt.WouldLoseChanges(Agio.db, key), false, "fresh preset has no player changes")

			local list = Prebuilt.FindList(Agio.db, key)
			AssertTrue(list ~= nil, "preset list stored")
			local itemId = list.items[1].id
			local ok = BuyLists.SetItemAlert(list, itemId, 5000)
			AssertTrue(ok, "alert set on preset item")
			AssertEq(Prebuilt.WouldLoseChanges(Agio.db, key), true, "alert counts as player change")

			Prebuilt.Reset(Agio.db, key)
			AssertEq(BuyLists.GetItemAlert(list, itemId), nil, "Reset removes alertCopper")
			AssertEq(Prebuilt.WouldLoseChanges(Agio.db, key), false, "preset clean after Reset")
		end)
	end)

	Test("BuyAlerts #222: multiple distinct targets for the same item fire independently", function()
		WithMocks(function(toasts)
			Agio.db.shoppingLists = {
				{ id = "favorites", items = { { id = 14047, alertCopper = 10000 } }, groups = {} },
				{ id = "list-1", name = "Cheap", items = { { id = 14047, alertCopper = 5000 } }, groups = {} },
			}
			BuyAlerts.Refresh()

			BuyAlerts.CheckSearch(14047, 8000, false)
			AssertEq(#toasts, 1, "higher target fires at 8000")
			BuyAlerts.CheckSearch(14047, 8000, false)
			AssertEq(#toasts, 1, "does not repeat at 8000")
			BuyAlerts.CheckSearch(14047, 4500, false)
			AssertEq(#toasts, 2, "lower target fires when dropped to 4500")
		end)
	end)

	Test("BuyAlerts #222: QuickBuyList item menu shows bell entry between search and remove", function()
		if not (Quick and Quick.WindowForTests and _G.CreateFrame) then
			return
		end
		WithMocks(function()
			local origShow = Agio.Theme.Menu.Show
			local captured = nil
			Agio.Theme.Menu.Show = function(_, items)
				captured = items
			end

			Agio.db.shoppingLists = {
				{ id = "favorites", items = { { id = 14047 } }, groups = {} },
			}
			local win = Quick.WindowForTests()
			local row = win and win.rows and win.rows[1]
			AssertTrue(row ~= nil and row._more ~= nil, "row and more button exist")
			local click = row._more:GetScript("OnClick")
			click(row._more)

			Agio.Theme.Menu.Show = origShow
			AssertTrue(type(captured) == "table", "menu opened")
			AssertEq(captured[1].icon, "search", "first item is search")
			AssertEq(captured[2].icon, "bell", "second item is bell price alert")
			AssertTrue(type(captured[2].label) == "string" and #captured[2].label > 0, "bell entry has label")
			AssertEq(captured[3], "-", "separator before remove")
			AssertEq(captured[4].icon, "trash", "remove is last")
		end)
	end)

	Test("BuyAlerts #222: saved, imported or synced HOUSE_PRICES_UPDATED events never trigger an alert", function()
		WithMocks(function(toasts)
			BuyAlerts.SetTargetsForTests({ [14047] = 10000 })
			local evt = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED) or "HOUSE_PRICES_UPDATED"
			Agio.Events.Emit(evt, { house = "horde", keys = { "i:14047" }, source = "sync", at = 1000 })
			Agio.Events.Emit(evt, { house = "horde", keys = { "i:14047" }, source = "import", at = 1001 })
			Agio.Events.Emit(evt, { house = "horde", keys = { "i:14047" }, source = "saved", at = 1002 })
			Agio.Events.Emit(evt, { house = "horde", keys = nil, source = "sync", at = 1003 })
			AssertEq(#toasts, 0, "saved, imported and synced prices stay silent")
		end)
	end)

	Test("BuyAlerts #222: Theme.Menu clamps horizontally when opening near the right edge of the screen", function()
		if not (_G.CreateFrame and _G.UIParent) then
			return
		end
		local origW = _G.UIParent.GetWidth
		_G.UIParent.GetWidth = function() return 1000 end
		local anchor = _G.CreateFrame("Button", nil, _G.UIParent)
		anchor.GetLeft = function() return 950 end
		anchor.GetBottom = function() return 500 end
		Agio.Theme.Menu.Show(anchor, { { label = "Item", icon = "bell" } })
		local menu = Agio.Theme.Menu.Active()
		local point = menu and menu:GetPoint(1)
		Agio.Theme.Menu.Hide()
		_G.UIParent.GetWidth = origW
		AssertTrue(type(point) == "string" and point:find("RIGHT", 1, true) ~= nil, "menu flips to RIGHT at screen edge")
	end)
end
