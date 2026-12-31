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
		-- The client's seller and link of a scan row: another player, the plain item. A test names what differs.
		local scanRows = { [1] = { owner = "SelfPlayer" } }
		local origOwner = Agio.AH.Api.GetReplicateItemOwner
		local origLink = Agio.AH.Api.GetReplicateItemLink
		Agio.AH.Api.GetReplicateItemOwner = function(index)
			local r = scanRows[index]
			if r and r.noOwner then
				return nil, nil
			end
			return r and r.owner or "OtherPlayer", nil
		end
		Agio.AH.Api.GetReplicateItemLink = function(index)
			local r = scanRows[index]
			if r and r.noLink then
				return nil
			end
			return "|cff1eff00|Hitem:14047::::::" .. (r and r.suffix or "") .. ":0:60|h[x]|h|r"
		end

		local ok, err = pcall(fn, toasts, function(v) houseOpen = v end, scanRows)

		Agio.AH.Api.GetReplicateItemOwner = origOwner
		Agio.AH.Api.GetReplicateItemLink = origLink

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
			check(1, 14047, 1, 500) -- own auction ignored
			check(2, 14047, 10, 20000) -- unit price 2000 <= 10000
			check(3, 13446, 1, 1000) -- not alerted
			BuyAlerts.EndScan(true) -- partial scan ignored
			AssertEq(#toasts, 0, "partial scan does not toast")

			check = BuyAlerts.BeginScan()
			check(4, 14047, 1, 15000) -- 15000/u (1g 50s) above target -> no toast
			check(5, 14047, 20, 200000) -- 10000/u (1g), NOT 20g stack total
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

	-- Opens the alert dialog of the first row of the lists window through its menu, as the player does.
	local function OpenAlertDialog()
		local origShow = Agio.Theme.Menu.Show
		local captured = nil
		Agio.Theme.Menu.Show = function(_, items)
			captured = items
		end
		local row = Quick.WindowForTests().rows[1]
		row._more:GetScript("OnClick")(row._more)
		Agio.Theme.Menu.Show = origShow
		captured[2].onClick()
		return Agio.Theme.Dialog.Active()
	end

	Test("BuyAlerts #222: Edit as text keeps the alerts of the items that stay (review B-1)", function()
		WithMocks(function()
			local Transfer = Agio.MODULES.BuyListsTransfer
			local list = BuyLists.CreateList("Cloth")
			BuyLists.AddItem(list, 14047)
			local group = BuyLists.CreateGroup(list, "Potions")
			BuyLists.AddItem(group, 13446)
			BuyLists.AddItem(group, 13444)
			BuyLists.SetItemAlert(list, 14047, 9000)
			BuyLists.SetItemAlert(list, 13446, 7000)
			BuyLists.SetItemAlert(list, 13444, 6000)
			-- The text keeps two items (one of them moved to the root) and drops the third.
			local text = '{"format":"agio-lists","version":1,"lists":[{"name":"Cloth",' ..
				'"items":[{"id":14047},{"id":13446}],"groups":[]}]}'
			local plan = Transfer.Plan(text, function() return nil end)
			local result = Transfer.ApplyEdit(Transfer.ConfirmEdit(plan), list, { label = "edit" })
			AssertTrue(result ~= nil, "the edit ran")
			AssertEq(BuyLists.GetItemAlert(list, 14047), 9000, "the root item keeps its alert")
			AssertEq(BuyLists.GetItemAlert(list, 13446), 7000, "a moved item keeps its alert")
			AssertEq(BuyLists.GetItemAlert(list, 13444), nil, "a removed item has none")
			Transfer.ClearUndo()
		end)
	end)

	Test("BuyAlerts #222: exported lists and lists imported as new carry no alerts", function()
		WithMocks(function()
			local Transfer = Agio.MODULES.BuyListsTransfer
			local list = BuyLists.CreateList("Cloth")
			BuyLists.AddItem(list, 14047)
			BuyLists.SetItemAlert(list, 14047, 9000)
			local text = Transfer.Export(function() return nil end, list)
			AssertTrue(text:find("alert", 1, true) == nil and text:find("9000", 1, true) == nil, "no alert in the text")
			local result = Transfer.Apply(Transfer.Plan(text, function() return nil end), "import")
			AssertEq(BuyLists.GetItemAlert(result.created[1], 14047), nil, "the imported copy has no alert")
			Transfer.ClearUndo()
		end)
	end)

	Test("BuyAlerts #222: setting, changing and removing an alert each keep their own undo step (review B-2)", function()
		if not (Quick and Quick.WindowForTests and _G.CreateFrame) then
			return
		end
		WithMocks(function()
			local Transfer = Agio.MODULES.BuyListsTransfer
			Transfer.ClearUndo()
			Agio.db.shoppingLists = { { id = "favorites", items = { { id = 14047 } }, groups = {} } }
			Quick.SetActiveList("favorites")
			local function Alert()
				return BuyLists.GetItemAlert(BuyLists.FavoriteList(), 14047)
			end
			-- An older edit is on the stack, as a removed item would be.
			Transfer.Record("older edit", "favorites")

			local dialog = OpenAlertDialog()
			dialog.input:SetText("1g")
			dialog:Confirm()
			AssertEq(Alert(), 10000, "alert set")
			AssertTrue(Transfer.UndoLabel():find("Runecloth", 1, true) ~= nil, "the last step names the alert's item")

			dialog = OpenAlertDialog()
			dialog.input:SetText("2g")
			dialog:Confirm()
			local beforeSame = Transfer.UndoLabel()
			dialog = OpenAlertDialog()
			dialog:Confirm()

			Transfer.Undo()
			AssertEq(Alert(), 10000, "undo reverts the change; saving the same price added no step")
			AssertTrue(beforeSame ~= nil, "a step for the change")

			Transfer.Undo()
			AssertEq(Alert(), nil, "undo reverts the set")
			AssertEq(Transfer.UndoLabel(), "older edit", "then comes the older edit")
			Transfer.ClearUndo()
		end)
	end)

	Test("BuyAlerts #222: a house closed and opened again does not fire the same drop twice (review B-3)", function()
		WithMocks(function(toasts)
			local origKey = Agio.AH.GetOpenHouseKey
			local house = "horde"
			Agio.AH.GetOpenHouseKey = function()
				return house
			end
			BuyAlerts.SetTargetsForTests({ [14047] = 10000 })
			BuyAlerts.CheckSearch(14047, 9000, false)
			AssertEq(#toasts, 1, "first visit fires")
			-- Closing and opening emit this event, as Core/AHHouse does.
			Agio.Events.Emit("AH_HOUSE_CHANGED")
			BuyAlerts.CheckSearch(14047, 9000, false)
			AssertEq(#toasts, 1, "the next visit stays silent")
			house = "neutral"
			BuyAlerts.CheckSearch(14047, 9000, false)
			AssertEq(#toasts, 2, "another house has its own state")
			house = "horde"
			BuyAlerts.CheckSearch(14047, 20000, false)
			BuyAlerts.CheckSearch(14047, 9000, false)
			AssertEq(#toasts, 3, "a reading above the target arms it again")
			Agio.AH.GetOpenHouseKey = origKey
		end)
	end)

	Test("BuyAlerts #222: a thousands separator is refused and the dialog says it (review B-7)", function()
		for _, text in ipairs({ "1.500g", "1,500g", "10g 1.000c" }) do
			local copper, reason = BuyAlerts.ParsePrice(text)
			AssertEq(copper, nil, "refused: " .. text)
			AssertEq(reason, "thousands", "reason: " .. text)
		end
		AssertEq(BuyAlerts.ParsePrice("1.50g"), 15000, "two decimals stay a fraction of gold")
		if not (Quick and Quick.WindowForTests and _G.CreateFrame) then
			return
		end
		WithMocks(function(toasts)
			Agio.db.shoppingLists = { { id = "favorites", items = { { id = 14047 } }, groups = {} } }
			Quick.SetActiveList("favorites")
			local dialog = OpenAlertDialog()
			local plain = dialog.bodyText:GetText()
			dialog.input:SetText("1.500g")
			dialog:Confirm()
			local again = Agio.Theme.Dialog.Active()
			AssertTrue(again ~= nil and again ~= dialog, "the dialog opens again")
			AssertEq(again.input:GetText(), "1.500g", "with what was typed")
			AssertTrue(again.bodyText:GetText() ~= plain, "and says why")
			AssertTrue(again.bodyText:GetText():find("1500g", 1, true) ~= nil, "naming the form to type")
			AssertEq(BuyLists.GetItemAlert(BuyLists.FavoriteList(), 14047), nil, "nothing saved")
			AssertEq(#toasts, 0, "said in the dialog, not twice")
			Agio.Theme.Dialog.CloseActive()
		end)
	end)

	Test("BuyAlerts #222: another random suffix never fires in a Full Scan (review B-4)", function()
		WithMocks(function(toasts, _, scanRows)
			BuyAlerts.SetTargetsForTests({ [14047] = 100000 })
			scanRows[1] = { suffix = "1180" }
			scanRows[2] = { noLink = true }
			for _ = 1, 3 do
				local check = BuyAlerts.BeginScan()
				check(1, 14047, 1, 50000) -- "of the ..." at 5g
				check(2, 14047, 1, 60000) -- no link: not judged
				check(3, 14047, 1, 200000) -- the plain item at 20g
				BuyAlerts.EndScan(false)
			end
			AssertEq(#toasts, 0, "only the plain item counts")
		end)
	end)

	Test("BuyAlerts #222: a suffix is read from the seventh field of an item link", function()
		AssertEq(Agio.ItemKey.LinkSuffix("|Hitem:14047::::::1180:0:60|h[x]|h"), 1180, "suffix")
		AssertEq(Agio.ItemKey.LinkSuffix("|Hitem:14047::::::-12:5:60|h[x]|h"), -12, "negative suffix")
		AssertEq(Agio.ItemKey.LinkSuffix("|Hitem:14047::::::::60|h[x]|h"), 0, "none")
		AssertEq(Agio.ItemKey.LinkSuffix("item:14047"), 0, "a short link")
		AssertEq(Agio.ItemKey.LinkSuffix(nil), nil, "no link")
	end)

	Test("BuyAlerts #222: equipment fires at its base item level, not at another one or an unknown one (review B-6)", function()
		WithMocks(function(toasts)
			local origGet = Agio.ItemCatalog.Get
			local known, asked = false, 0
			Agio.ItemCatalog.Get = function()
				asked = asked + 1
				return known and { itemLevel = 35 } or nil
			end
			Agio.db.shoppingLists = { { id = "favorites", items = { { id = 2244, alertCopper = 100000 } }, groups = {} } }
			BuyAlerts.Refresh()
			local function Browse(level)
				local answer = Agio.AH.Query.BeginBrowseAnswer(0)
				answer.raw = { { itemKey = { itemID = 2244, itemLevel = level, itemSuffix = 0 }, minPrice = 50000, totalQuantity = 1 } }
				Agio.AH.Query.StepBrowseAnswer(answer, 10, 1000)
				Agio.AH.Query.EndBrowseAnswer(answer)
			end
			local origRaw = Agio.AH.Api.GetBrowseResults
			Agio.AH.Api.GetBrowseResults = function()
				return {}
			end
			Browse(35)
			AssertEq(#toasts, 0, "not judged while the base level is unknown")
			AssertTrue(asked > 0, "and the client is asked for it")
			known = true
			Browse(40)
			AssertEq(#toasts, 0, "another item level is another variant")
			Browse(35)
			AssertEq(#toasts, 1, "the base item level is the item")
			Agio.AH.Api.GetBrowseResults = origRaw
			Agio.ItemCatalog.Get = origGet
		end)
	end)

	-- A Full Scan of the given rows through the real scanner and adapter, with the client's replicate list.
	local function RunScanRows(rows, secretBuyout)
		local origAH, origSecret = _G.C_AuctionHouse, _G.issecretvalue
		local calls = { info = 0, link = 0 }
		_G.C_AuctionHouse = {
			GetNumReplicateItems = function()
				return #rows
			end,
			GetReplicateItemInfo = function(index)
				calls.info = calls.info + 1
				local r = rows[index + 1]
				return "x", 0, 1, 1, true, 1, "", 0, 0, r[2], 0, nil, nil, "OtherPlayer", nil, 0, r[1], true
			end,
			GetReplicateItemLink = function(index)
				calls.link = calls.link + 1
				return "|Hitem:" .. rows[index + 1][1] .. "::::::::60|h[x]|h"
			end,
		}
		_G.issecretvalue = function(v)
			return secretBuyout ~= nil and v == secretBuyout
		end
		return calls, function()
			_G.C_AuctionHouse, _G.issecretvalue = origAH, origSecret
		end
	end

	Test("BuyAlerts #222: a scan row costs one client read and no seller field without an alert (review B-8)", function()
		WithMocks(function()
			local calls, restore = RunScanRows({ { 14047, 500 } })
			local row = Agio.AH.Api.GetReplicateItemRow(0)
			restore()
			AssertEq(row.owner, nil, "no seller field on the row")
			AssertEq(row.ownerFullName, nil, "nor the full name")
			AssertEq(calls.info, 1, "one read")
			AssertEq(calls.link, 0, "no link read")
		end)
	end)

	Test("BuyAlerts #222: a protected value in a scan row never reaches the alerts (review B-10)", function()
		WithMocks(function()
			local origBegin, origTimer = BuyAlerts.BeginScan, _G.C_Timer
			local seen = {}
			BuyAlerts.BeginScan = function()
				return function(index)
					seen[#seen + 1] = index
				end
			end
			local _, restore = RunScanRows({ { 14047, 777 }, { 14047, 500 } }, 777)
			_G.C_Timer = nil
			local Scanner = Agio.AuctionScanner
			local history = Agio.History365
			local meta = history and history.IsBound and history.IsBound() and history.EnsureDB().meta or nil
			local lastScan = meta and meta.lastFullScanAt
			local ok, err = pcall(Scanner.ReadReplicateForTests)
			Scanner.ResetForTests()
			if meta then
				meta.lastFullScanAt = lastScan
			end
			restore()
			_G.C_Timer, BuyAlerts.BeginScan = origTimer, origBegin
			AssertTrue(ok, tostring(err))
			AssertEq(table.concat(seen, ","), "1", "only the readable row")
		end)
	end)

	-- The client's list of own auctions for one test.
	local function WithOwned(rows, fn)
		local origList, origCan = Agio.AH.Query.GetOwnedList, Agio.AH.Api.CanReadOwnedAuctions
		local origCount = Agio.Inventory.GetCount
		Agio.AH.Query.GetOwnedList = function()
			return rows
		end
		Agio.AH.Api.CanReadOwnedAuctions = function()
			return true
		end
		Agio.Inventory.GetCount = function()
			return nil
		end
		local ok, err = pcall(fn)
		Agio.AH.Query.GetOwnedList, Agio.AH.Api.CanReadOwnedAuctions = origList, origCan
		Agio.Inventory.GetCount = origCount
		if not ok then error(err, 0) end
	end

	Test("BuyAlerts #222: a row with the player's auction fires when its price is below the player's own (review B-5)", function()
		WithMocks(function(toasts)
			local key = { itemID = 14047, itemLevel = 0, itemSuffix = 0 }
			local function Row(price)
				BuyAlerts.CheckBrowse({ { id = 14047, itemKey = key, minPrice = price, isOwner = true } })
			end
			BuyAlerts.SetTargetsForTests({ [14047] = 100000 })
			WithOwned({}, function()
				-- Posted through Agio alone does not tell the player's lowest price: older auctions could be cheaper.
				BuyAlerts.RecordPost({ itemKey = "i:14047", unitPrice = 200000 })
				Row(50000)
				AssertEq(#toasts, 0, "own price unknown: nothing fires")
			end)
			WithOwned({ { itemId = 14047, itemKey = key, unitPrice = 200000, saleStatus = 0 } }, function()
				Row(200000)
				AssertEq(#toasts, 0, "the cheapest is the player's own")
				Row(50000)
				AssertEq(#toasts, 1, "another player is below the player's own")
				BuyAlerts.SetTargetsForTests({})
				BuyAlerts.SetTargetsForTests({ [14047] = 100000 })
				BuyAlerts.RecordPost({ itemKey = "i:14047", unitPrice = 40000 })
				Row(40000)
				AssertEq(#toasts, 1, "a later, cheaper post of the player is the player's own")
			end)
		end)
	end)

	Test("BuyAlerts #222: a scan row with no seller does not fire when the player has an auction of the item (review B-9)", function()
		WithMocks(function(toasts, _, scanRows)
			BuyAlerts.SetTargetsForTests({ [14047] = 100000, [13446] = 100000 })
			scanRows[1] = { noOwner = true }
			local function Scan(itemID)
				local check = BuyAlerts.BeginScan()
				check(1, itemID, 1, 50000)
				BuyAlerts.EndScan(false)
			end
			WithOwned({ { itemId = 14047, unitPrice = 50000, saleStatus = 0 } }, function()
				Scan(14047)
				AssertEq(#toasts, 0, "in the client's own list")
				Scan(13446)
				AssertEq(#toasts, 1, "no auction of this one: the row counts")
			end)
			BuyAlerts.SetTargetsForTests({ [14047] = 100000 })
			WithOwned({}, function()
				local origCount = Agio.Inventory.GetCount
				Agio.Inventory.GetCount = function()
					return 1
				end
				Scan(14047)
				Agio.Inventory.GetCount = origCount
				AssertEq(#toasts, 1, "in the captured auctions")
				BuyAlerts.RecordPost({ itemKey = "i:14047", unitPrice = 50000 })
				Scan(14047)
				AssertEq(#toasts, 1, "posted in this session")
			end)
		end)
	end)
end
