-- Offline tests for BagLockAdapter (EllesmereUI, Dejunk, Scrap, RegisterProvider),
-- SellView/SellBagsPanel in-place padlock behavior, and MailFSM/MailPanel in-place padlock behavior.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/bag_lock.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local BagLock = Agio.BagLock
	local FSM = Agio.MODULES.MailFSM
	local MailPanel = Agio.UI.MailPanel
	assert(BagLock and FSM and MailPanel and Agio.UI.SellView and Agio.Strings,
		"bag_lock: BagLock, MailFSM, MailPanel, SellView and Strings must be loaded first")

	local THIRD_PARTY_GLOBALS = {
		"EUI_Bags",
		"EllesmereUIDB",
		"__DEJUNK_ADDON_GLOBAL_SAVED_VARIABLES__",
		"__DEJUNK_ADDON_PERCHAR_SAVED_VARIABLES__",
		"Scrap",
		"Scrap_Sets",
		"Scrap_CharSets",
	}

	local function WithBagLockEnv(fn)
		local savedGlobals = {}
		for i = 1, #THIRD_PARTY_GLOBALS do
			local g = THIRD_PARTY_GLOBALS[i]
			savedGlobals[g] = rawget(_G, g)
			_G[g] = nil
		end
		local prevHook = rawget(_G, "hooksecurefunc")
		local prevLog = Agio.Log
		local logs = {}
		Agio.Log = function(level, mod, evt, msg, data)
			logs[#logs + 1] = { level = level, mod = mod, evt = evt, msg = msg, data = data or {} }
		end
		BagLock.ResetForTests()
		local ok, err = pcall(fn, logs)
		for i = 1, #THIRD_PARTY_GLOBALS do
			local g = THIRD_PARTY_GLOBALS[i]
			_G[g] = savedGlobals[g]
		end
		_G.hooksecurefunc = prevHook
		Agio.Log = prevLog
		BagLock.ResetForTests()
		AssertTrue(ok, tostring(err))
	end

	Test("BagLock: IsLocked and GetLockedBy detect EllesmereUI via EUI_Bags.IsItemProtected", function()
		WithBagLockEnv(function(logs)
			_G.EUI_Bags = {
				IsItemProtected = function(itemID)
					if itemID == 9999 then
						error("boom")
					end
					return itemID == 7005
				end,
			}
			AssertEq(BagLock.IsLocked(7005), true, "7005 is locked via EUI_Bags.IsItemProtected")
			AssertEq(BagLock.GetLockedBy(7005), "EllesmereUI", "GetLockedBy returns EllesmereUI")
			AssertEq(BagLock.IsLocked(7006), false, "7006 is not locked")
			AssertEq(BagLock.GetLockedBy(7006), nil, "GetLockedBy returns nil when unlocked")
			AssertEq(BagLock.IsLocked(nil), false, "nil itemID is not locked")
			AssertEq(BagLock.IsLocked(9999), false, "erroring IsItemProtected returns false")
			AssertTrue(#logs >= 1 and logs[#logs].level == "warn", "erroring IsItemProtected logs a warning")
		end)
	end)

	Test("BagLock: falls back to EllesmereUIDB.bagProtectedItems when EUI_Bags.IsItemProtected is absent", function()
		WithBagLockEnv(function()
			_G.EUI_Bags = {}
			_G.EllesmereUIDB = { bagProtectedItems = { [7005] = true } }
			AssertEq(BagLock.IsLocked(7005), true, "7005 is locked via EllesmereUIDB fallback")
			AssertEq(BagLock.GetLockedBy(7005), "EllesmereUI", "GetLockedBy returns EllesmereUI via fallback")
			AssertEq(BagLock.IsLocked(7006), false, "7006 is unlocked in EllesmereUIDB")
			_G.EllesmereUIDB.bagProtectedItems[7005] = nil
			AssertEq(BagLock.IsLocked(7005), false, "unlocking in EllesmereUIDB clears lock")
		end)
	end)

	Test("BagLock: detects Dejunk global and perchar exclusions (numeric and string keys)", function()
		WithBagLockEnv(function()
			_G.__DEJUNK_ADDON_GLOBAL_SAVED_VARIABLES__ = {
				exclusions = { ["7010"] = true, [7011] = true, ["7012"] = false },
			}
			_G.__DEJUNK_ADDON_PERCHAR_SAVED_VARIABLES__ = {
				exclusions = { ["7013"] = true, [7014] = true },
			}
			AssertEq(BagLock.IsLocked(7010), true, "string key in global Dejunk exclusions is locked")
			AssertEq(BagLock.GetLockedBy(7010), "Dejunk", "GetLockedBy returns Dejunk for global string key")
			AssertEq(BagLock.IsLocked(7011), true, "numeric key in global Dejunk exclusions is locked")
			AssertEq(BagLock.IsLocked(7012), false, "false value in Dejunk exclusions is not locked")
			AssertEq(BagLock.IsLocked(7013), true, "string key in perchar Dejunk exclusions is locked")
			AssertEq(BagLock.GetLockedBy(7014), "Dejunk", "numeric key in perchar Dejunk exclusions returns Dejunk")
			AssertEq(BagLock.IsLocked(7015), false, "unlisted item is not locked")
		end)
	end)

	Test("BagLock: detects Scrap explicit safe list (strictly == false, never nil or true)", function()
		WithBagLockEnv(function()
			_G.Scrap = { junk = { [7020] = false, [7021] = true } }
			_G.Scrap_Sets = { list = { [7022] = false, [7023] = true } }
			_G.Scrap_CharSets = { list = { [7024] = false, [7025] = true } }

			AssertEq(BagLock.IsLocked(7020), true, "Scrap.junk[id] == false is locked")
			AssertEq(BagLock.GetLockedBy(7020), "Scrap", "GetLockedBy returns Scrap for Scrap.junk")
			AssertEq(BagLock.IsLocked(7021), false, "Scrap.junk[id] == true (junk) is not locked")
			AssertEq(BagLock.IsLocked(7022), true, "Scrap_Sets.list[id] == false is locked")
			AssertEq(BagLock.GetLockedBy(7022), "Scrap", "GetLockedBy returns Scrap for Scrap_Sets.list")
			AssertEq(BagLock.IsLocked(7023), false, "Scrap_Sets.list[id] == true is not locked")
			AssertEq(BagLock.IsLocked(7024), true, "Scrap_CharSets.list[id] == false is locked")
			AssertEq(BagLock.IsLocked(7025), false, "Scrap_CharSets.list[id] == true is not locked")
			AssertEq(BagLock.IsLocked(7026), false, "Scrap nil entry is not locked")
		end)
	end)

	Test("BagLock: RegisterProvider registers custom providers and ResetForTests clears them", function()
		WithBagLockEnv(function()
			AssertEq(BagLock.RegisterProvider("CustomBags", function(id) return id == 8888 end), true, "RegisterProvider succeeds")
			AssertEq(BagLock.IsLocked(8888), true, "custom provider locks 8888")
			AssertEq(BagLock.GetLockedBy(8888), "CustomBags", "GetLockedBy returns CustomBags")
			AssertEq(BagLock.IsLocked(8889), false, "8889 not locked by custom provider")
			BagLock.ResetForTests()
			AssertEq(BagLock.IsLocked(8888), false, "ResetForTests clears custom provider")
		end)
	end)

	Test("BagLock: InstallHooks hooks EUI_Bags.RefreshInventory once and emits BAG_LOCK_CHANGED only on change", function()
		WithBagLockEnv(function()
			local hooks = {}
			_G.hooksecurefunc = function(tbl, method, cb)
				hooks[#hooks + 1] = { tbl = tbl, method = method, cb = cb }
			end
			_G.EllesmereUIDB = { bagProtectedItems = {} }
			_G.EUI_Bags = {
				RefreshInventory = function() end,
			}
			local emitted = 0
			Agio.Events.On(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED, function()
				emitted = emitted + 1
			end)
			AssertEq(BagLock.InstallHooks(), true, "InstallHooks succeeds")
			AssertEq(BagLock.InstallHooks(), true, "second InstallHooks is idempotent")
			AssertEq(#hooks, 1, "RefreshInventory is hooked once")

			hooks[1].cb()
			AssertEq(emitted, 0, "no event emitted when locked set is unchanged")

			_G.EllesmereUIDB.bagProtectedItems[7005] = true
			hooks[1].cb()
			AssertEq(emitted, 1, "event emitted when item 7005 is locked")

			hooks[1].cb()
			AssertEq(emitted, 1, "no duplicate event when locked set remains unchanged")

			_G.EllesmereUIDB.bagProtectedItems[7005] = nil
			hooks[1].cb()
			AssertEq(emitted, 2, "event emitted when item 7005 is unlocked")
		end)
	end)

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {}, _alpha = 1, _enabled = true }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 280 end end
				if k == "GetStringWidth" then return function() return 40 end end
				if k == "GetStringHeight" then return function() return 14 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetAlpha" then return function(self) return self._alpha end end
				if k == "SetAlpha" then return function(self, a) self._alpha = a end end
				if k == "SetEnabled" then return function(self, on) self._enabled = (on and true) or false end end
				if k == "IsEnabled" then return function(self) return self._enabled ~= false end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "SetTexture" then return function(self, tex) self._texture = tex end end
				if k == "GetTexture" then return function(self) return self._texture end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							fn(...)
						end
					end
				end
				return function() end
			end,
		})
	end

	Test("Sell: bag-locked item stays in main list with lock icon, cannot be selected, is not in Ignorados, and unlocks cleanly", function()
		WithBagLockEnv(function()
			local savedScan = Agio.AH.Post.ScanSellableBags
			local savedSearch = Agio.AH.Query.SearchItem
			local savedCreateFrame = _G.CreateFrame
			local savedCreateButton = Agio.Theme.Button.Create
			local savedCreateIgnore = Agio.Kit.CreateIgnoreButton
			local savedConfig = Agio.Config

			local hiddenConfig = {}
			local createdFrames = {}
			local createdIgnoreBtns = {}
			local bags = {
				{ key = "i:7005", id = 7005, name = "Locked Sword", maxStack = 1, bagQty = 1, quality = 3, icon = 134400, bag = 0, slot = 1, itemKey = { itemID = 7005 } },
				{ key = "i:7006", id = 7006, name = "Open Herb", maxStack = 20, bagQty = 5, quality = 1, icon = 134400, bag = 0, slot = 2, itemKey = { itemID = 7006 } },
			}
			_G.EllesmereUIDB = { bagProtectedItems = { [7005] = true } }
			_G.EUI_Bags = {}

			Agio.Config = setmetatable({
				GetHiddenSellItems = function()
					local copy = {}
					for i = 1, #hiddenConfig do copy[i] = hiddenConfig[i] end
					return copy
				end,
				IsSellItemHidden = function(id)
					for i = 1, #hiddenConfig do
						if hiddenConfig[i].itemID == id then return true end
					end
					return false
				end,
				HideSellItem = function(id, name)
					for i = 1, #hiddenConfig do
						if hiddenConfig[i].itemID == id then return false end
					end
					hiddenConfig[#hiddenConfig + 1] = { itemID = id, name = name }
					return true
				end,
				UnhideSellItem = function(id)
					for i = #hiddenConfig, 1, -1 do
						if hiddenConfig[i].itemID == id then
							table.remove(hiddenConfig, i)
							return true
						end
					end
					return false
				end,
			}, { __index = savedConfig })

			_G.CreateFrame = function(kind)
				local w = NewWidget(kind)
				createdFrames[#createdFrames + 1] = w
				return w
			end
			Agio.Theme.Button.Create = function(parent, opts, ...)
				return savedCreateButton(parent, opts, ...)
			end
			Agio.Kit.CreateIgnoreButton = function(parent, size, tooltip, onClick, opts)
				local b = savedCreateIgnore(parent, size, tooltip, onClick, opts)
				createdIgnoreBtns[#createdIgnoreBtns + 1] = b
				return b
			end
			Agio.AH.Post.ScanSellableBags = function() return bags end
			Agio.AH.Query.SearchItem = function() return true end

			local ok, err = pcall(function()
				local root = Agio.UI.SellView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
				root:SetShown(true)
				root:Refresh()

				-- Both items stay in the main bag list; 7005 is flagged bagLocked, and 7006 is auto-selected.
				local items = root:GetBagItems()
				AssertEq(#items, 2, "locked item 7005 stays in main sellable list")
				AssertEq(root:GetSelectedItem() and root:GetSelectedItem().id, 7006, "unlocked 7006 is auto-selected, not 7005")

				local function FindBagRow(id)
					for i = 1, #createdFrames do
						local r = createdFrames[i]
						if r:IsShown() and r._bagItem and r._bagItem.id == id then
							return r
						end
					end
					return nil
				end

				local lockedRow = FindBagRow(7005)
				AssertTrue(lockedRow ~= nil, "bag row for 7005 is rendered in main list")
				AssertEq(lockedRow._hideBtn._icon:GetTexture(), Agio.Theme.Icons.Get("lock"), "locked row shows lock icon")
				AssertEq(lockedRow._hideBtn._tooltip, Agio.Strings.T("ah", "sell_bag_locked"), "locked row shows sell_bag_locked tooltip")
				AssertTrue(lockedRow:GetAlpha() < 0.8, "locked row is dimmed")

				-- Clicking locked row or its lock button does not select or hide it.
				lockedRow:GetScript("OnClick")(lockedRow)
				lockedRow._tipHit:GetScript("OnMouseUp")(lockedRow._tipHit, "LeftButton")
				lockedRow._hideBtn:GetScript("OnClick")(lockedRow._hideBtn)
				AssertEq(root:GetSelectedItem() and root:GetSelectedItem().id, 7006, "clicking locked row does not select 7005")
				AssertEq(#hiddenConfig, 0, "clicking lock button does not hide 7005")

				-- 7005 is NOT in Ignorados.
				local hiddenToggleBtn = createdIgnoreBtns[1]
				hiddenToggleBtn:GetScript("OnClick")(hiddenToggleBtn)
				AssertEq(FindBagRow(7005), nil, "7005 is not in Ignorados bag rows")
				local backFromHiddenBtn = createdIgnoreBtns[2]
				backFromHiddenBtn:GetScript("OnClick")(backFromHiddenBtn)

				-- Unlocking 7005 and emitting BAG_LOCK_CHANGED restores normal sellable behavior.
				_G.EllesmereUIDB.bagProtectedItems[7005] = nil
				Agio.Events.Emit(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED)

				local unlockedRow = FindBagRow(7005)
				AssertTrue(unlockedRow ~= nil, "7005 remains in main list when unlocked")
				AssertEq(unlockedRow._hideBtn._icon:GetTexture(), Agio.Theme.Icons.Get("eyeoff"), "unlocked row restores eyeoff icon")
				Agio.Motion.TickForTests(1)
				AssertEq(unlockedRow:GetAlpha(), 1, "unlocked row restores full alpha")
				unlockedRow:GetScript("OnClick")(unlockedRow)
				AssertEq(root:GetSelectedItem() and root:GetSelectedItem().id, 7005, "clicking unlocked 7005 selects it for posting")
			end)

			Agio.AH.Post.ScanSellableBags = savedScan
			Agio.AH.Query.SearchItem = savedSearch
			_G.CreateFrame = savedCreateFrame
			Agio.Theme.Button.Create = savedCreateButton
			Agio.Kit.CreateIgnoreButton = savedCreateIgnore
			Agio.Config = savedConfig
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Mail: bag-locked item is excluded from ScanMatchingBagItems, shown in main Envío list with lock icon, and not in Ignorados", function()
		WithBagLockEnv(function()
			local savedConfig = Agio.Config
			local savedNotify = Agio.Kit.Notify
			local hiddenConfig = {}
			local bag = {
				{ itemID = 7005, name = "Locked Sword", stackCount = 1, quality = 3, icon = 134400 },
				{ itemID = 7006, name = "Open Herb", stackCount = 5, quality = 1, icon = 134400 },
			}
			_G.EllesmereUIDB = { bagProtectedItems = { [7005] = true } }
			_G.EUI_Bags = {}

			Agio.Config = setmetatable({
				GetHiddenMailItems = function()
					local copy = {}
					for i = 1, #hiddenConfig do copy[i] = hiddenConfig[i] end
					return copy
				end,
				IsMailItemHidden = function(id)
					for i = 1, #hiddenConfig do
						if hiddenConfig[i].id == id then return true end
					end
					return false
				end,
				HideMailItem = function(id, name)
					hiddenConfig[#hiddenConfig + 1] = { id = id, name = name }
					return true
				end,
				UnhideMailItem = function(id)
					for i = #hiddenConfig, 1, -1 do
						if hiddenConfig[i].id == id then
							table.remove(hiddenConfig, i)
							return true
						end
					end
					return false
				end,
			}, { __index = savedConfig })
			Agio.Kit.Notify = function() end

			FSM.Stop("test_reset")
			FSM._api = {
				GetInboxNumItems = function() return 0, 0 end,
				GetInboxHeaderInfo = function() return nil end,
				GetInboxInvoiceInfo = function() return nil end,
				GetInboxText = function() return nil end,
				GetInboxItem = function() return nil end,
				GetInboxItemLink = function() return nil end,
				GetContainerNumFreeSlots = function(b) return (b == 0) and 10 or 0, 0 end,
				GetContainerNumSlots = function(b) return (b == 0) and #bag or 0 end,
				GetContainerItemInfo = function(b, s)
					local e = (b == 0) and bag[s] or nil
					if not e then return nil end
					return { itemID = e.itemID, stackCount = e.stackCount, isLocked = false, isBound = false, quality = e.quality, name = e.name, icon = e.icon }
				end,
				GetItemInfo = function() return nil end,
				GetMoney = function() return 10000 end,
				GetSendMailPrice = function() return 30 end,
				After = function() end,
				GetTime = function() return 0 end,
			}

			local ok, err = pcall(function()
				-- Excluded from ScanMatchingBagItems (never sent by mail).
				local matched = FSM.ScanMatchingBagItems(nil, nil, true)
				AssertEq(#matched, 1, "locked item 7005 excluded from ScanMatchingBagItems")
				AssertEq(matched[1].itemID, 7006, "7006 matched")

				if not MailPanel.Controller and MailPanel.OnMailShow then
					local prevCF = _G.CreateFrame
					_G.CreateFrame = function(kind, _, parent)
						local w = NewWidget(kind)
						if type(parent) == "table" then
							w._parent = parent
							parent._children = parent._children or {}
							parent._children[#parent._children + 1] = w
						end
						return w
					end
					MailPanel.OnMailShow()
					_G.CreateFrame = prevCF
				end
				local ctl = MailPanel.Controller
				AssertTrue(ctl ~= nil, "MailPanel.Controller available")
				ctl.Frame():Show()
				ctl.Frame():SetSection("send")
				ctl.Refresh()

				local function FindPreviewRow(id)
					for _, r in ipairs(ctl.PreviewRows()) do
						if r:IsShown() and r._itemID == id then
							return r
						end
					end
					return nil
				end

				-- Appears in main Envío list with lock icon, no checkbox, and blocked click/hide/selection.
				local lockedRow = FindPreviewRow(7005)
				AssertTrue(lockedRow ~= nil and lockedRow._isIgnored ~= true and lockedRow._bagLocked == true,
					"7005 appears in main Envío list with _bagLocked")
				AssertEq(lockedRow._box:IsShown(), false, "checkbox hidden on locked row")
				AssertEq(lockedRow._hideBtn._icon:GetTexture(), Agio.Theme.Icons.Get("lock"),
					"main Envío locked row binds lock icon")
				AssertEq(lockedRow._hideBtn._tooltip, Agio.Strings.T("mail", "mail_bag_locked"),
					"main Envío locked row sets mail_bag_locked tooltip")

				lockedRow:GetScript("OnClick")(lockedRow)
				lockedRow._hideBtn:GetScript("OnClick")(lockedRow._hideBtn)
				AssertEq(ctl.Selection()[7005], nil, "clicking locked row does not select 7005")
				AssertEq(#hiddenConfig, 0, "clicking lock icon does not hide 7005")

				-- 7005 is NOT in Ignorados.
				local w = ctl.Widgets
				w.sendHeadEye:GetScript("OnClick")(w.sendHeadEye)
				AssertEq(FindPreviewRow(7005), nil, "7005 does not appear in Mail Ignorados")
				w.sendHeadEye:GetScript("OnClick")(w.sendHeadEye)

				-- Unlocking 7005 and emitting BAG_LOCK_CHANGED restores normal sendable behavior.
				_G.EllesmereUIDB.bagProtectedItems[7005] = nil
				Agio.Events.Emit(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED)

				local matchedAfter = FSM.ScanMatchingBagItems(nil, nil, true)
				AssertEq(#matchedAfter, 2, "unlocked 7005 is included in ScanMatchingBagItems")
				local unlockedRow = FindPreviewRow(7005)
				AssertTrue(unlockedRow ~= nil and unlockedRow._bagLocked == false, "7005 is unlocked in main Envío list")
				AssertEq(unlockedRow._box:IsShown(), true, "checkbox shown when unlocked")
				AssertEq(unlockedRow._hideBtn._icon:GetTexture(), Agio.Theme.Icons.Get("eyeoff"),
					"eyeoff icon restored when unlocked")
				unlockedRow:GetScript("OnClick")(unlockedRow)
				AssertEq(ctl.Selection()[7005], true, "clicking unlocked 7005 selects it")
				ctl.ClearSelection()

				ctl.Frame():Hide()
			end)

			FSM.Stop("test_done")
			FSM.ResetAPI()
			Agio.Kit.Notify = savedNotify
			Agio.Config = savedConfig
			AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Sell regression: unlocked sellable items stay visible first and selectable when other items are bag-locked", function()
		WithBagLockEnv(function()
			local savedScan = Agio.AH.Post.ScanSellableBags
			local savedSearch = Agio.AH.Query.SearchItem
			local savedCreateFrame = _G.CreateFrame
			local savedCreateButton = Agio.Theme.Button.Create
			local savedCreateIgnore = Agio.Kit.CreateIgnoreButton
			local savedConfig = Agio.Config

			local bags = {
				{ key = "i:7005", id = 7005, name = "AAA Delicia bloqueada", maxStack = 20, bagQty = 20, quality = 1, icon = 134400, bag = 0, slot = 1, itemKey = { itemID = 7005 } },
				{ key = "i:7006", id = 7006, name = "MMM Paño de lino", maxStack = 20, bagQty = 10, quality = 1, icon = 134400, bag = 0, slot = 2, itemKey = { itemID = 7006 } },
				{ key = "i:7007", id = 7007, name = "ZZZ Mena de cobre", maxStack = 20, bagQty = 5, quality = 1, icon = 134400, bag = 0, slot = 3, itemKey = { itemID = 7007 } },
			}
			_G.EllesmereUIDB = { bagProtectedItems = { [7005] = true } }
			_G.EUI_Bags = {}

			Agio.Config = setmetatable({
				GetHiddenSellItems = function() return {} end,
				IsSellItemHidden = function() return false end,
				HideSellItem = function() return false end,
				UnhideSellItem = function() return false end,
			}, { __index = savedConfig })
			Agio.AH.Post.ScanSellableBags = function()
				local copy = {}
				for i = 1, #bags do copy[i] = bags[i] end
				return copy
			end
			Agio.AH.Query.SearchItem = function() return true end
			_G.CreateFrame = function(frameType) return NewWidget(frameType) end
			Agio.Theme.Button.Create = function() return NewWidget("Button") end
			Agio.Kit.CreateIgnoreButton = function()
				local btn = NewWidget("Button")
				btn._icon = NewWidget("Texture")
				return btn
			end

			local ok, err = pcall(function()
				local parent = NewWidget("Frame")
				local view = Agio.UI.SellView.Create(parent)
				view:Show()
				if view:GetScript("OnShow") then
					view:GetScript("OnShow")(view)
				end
				Agio.Events.Emit(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED)

				local items = view:GetBagItems()
				AssertEq(#items, 3, "all 3 items are listed in Sell")
				AssertEq(items[1].id, 7006, "first unlocked item is placed first")
				AssertEq(items[2].id, 7007, "second unlocked item is placed second")
				AssertEq(items[3].id, 7005, "bag-locked item is placed last")
				AssertEq(items[1].bagLocked, false, "7006 is unlocked")
				AssertEq(items[2].bagLocked, false, "7007 is unlocked")
				AssertEq(items[3].bagLocked, true, "7005 is bag-locked")

				-- Locking 7006 moves it to the bottom and keeps 7007 visible at position 1.
				_G.EllesmereUIDB.bagProtectedItems[7006] = true
				Agio.Events.Emit(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED)

				items = view:GetBagItems()
				AssertEq(items[1].id, 7007, "remaining unlocked item 7007 stays at position 1")
				AssertEq(items[1].bagLocked, false, "7007 remains unlocked")
				AssertEq(items[2].bagLocked, true, "locked items are grouped at the bottom")
				AssertEq(items[3].bagLocked, true, "locked items are grouped at the bottom")
			end)

			Agio.AH.Post.ScanSellableBags = savedScan
			Agio.AH.Query.SearchItem = savedSearch
			_G.CreateFrame = savedCreateFrame
			Agio.Theme.Button.Create = savedCreateButton
			Agio.Kit.CreateIgnoreButton = savedCreateIgnore
			Agio.Config = savedConfig
			AssertTrue(ok, tostring(err))
		end)
	end)
end
