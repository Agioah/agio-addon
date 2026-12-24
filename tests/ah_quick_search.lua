-- Offline tests for Agio_AH/Core/QuickSearch.lua.
return function(Test, AssertEq, AssertTrue, loadFile)
	local function WithMocks(opts, fn)
		local orig = {
			AgioAHFrame = _G.AgioAHFrame,
			GameTooltip = _G.GameTooltip,
			GetMouseFoci = _G.GetMouseFoci,
			GetMouseFocus = _G.GetMouseFocus,
			IsShiftKeyDown = _G.IsShiftKeyDown,
			IsControlKeyDown = _G.IsControlKeyDown,
			IsAltKeyDown = _G.IsAltKeyDown,
			ItemLocation = _G.ItemLocation,
			C_Item = _G.C_Item,
			IsBrowse = Agio.AH and Agio.AH.IsBrowse,
			Gate = Agio.AH and Agio.AH.Gate,
			Config = Agio.Config,
			ItemInfo = Agio.ItemInfo,
			AHFrameMod = Agio.UI and Agio.UI.AHFrame,
			CreateFrame = _G.CreateFrame,
		}

		local called = {}
		local ahFrameObj = {
			IsShown = function() return opts.ahShown ~= false end,
			GetParent = function() return nil end,
		}

		_G.CreateFrame = function()
			return {
				RegisterEvent = function() end,
				SetScript = function() end,
			}
		end
		_G.AgioAHFrame = ahFrameObj
		_G.GameTooltip = {
			IsShown = function() return opts.tooltipShown ~= false end,
			GetItem = function()
				if opts.itemID == nil and opts.itemLink == nil then return nil, nil, nil end
				return opts.itemName or "Test Item", opts.itemLink or ("|cff1eff00|Hitem:" .. tostring(opts.itemID) .. "::::::::80:::::|h[Test]|h|r"), opts.itemID
			end,
		}
		local focus = opts.focus
		if opts.insideAH then
			focus = { GetParent = function() return ahFrameObj end }
		end
		_G.GetMouseFoci = function() return focus and { focus } or {} end
		_G.GetMouseFocus = function() return focus end
		_G.IsShiftKeyDown = function() return opts.shift == true end
		_G.IsControlKeyDown = function() return opts.ctrl == true end
		_G.IsAltKeyDown = function() return opts.alt == true end
		_G.ItemLocation = opts.ItemLocation
		_G.C_Item = opts.C_Item

		Agio.AH = Agio.AH or {}
		Agio.AH.IsBrowse = function() return opts.isBrowse == true end
		Agio.AH.Gate = { IsAHOpen = function() return opts.ahOpen ~= false end }
		Agio.Config = {
			Get = function(key)
				if key == "ahQuickSearchModifier" then
					return opts.binding or "shift_right"
				end
				return orig.Config and orig.Config.Get and orig.Config.Get(key) or nil
			end,
		}
		Agio.ItemInfo = {
			IsAuctionable = function()
				if opts.auctionable == nil then return true end
				return opts.auctionable
			end,
		}
		Agio.UI = Agio.UI or {}
		Agio.UI.AHFrame = {
			ShowBuyItem = function(id)
				called[#called + 1] = id
				return true
			end,
		}

		local QS = assert(loadFile("Agio_AH/Core/QuickSearch.lua"))()
		local ok, err = pcall(fn, QS, called)

		_G.AgioAHFrame = orig.AgioAHFrame
		_G.GameTooltip = orig.GameTooltip
		_G.GetMouseFoci = orig.GetMouseFoci
		_G.GetMouseFocus = orig.GetMouseFocus
		_G.IsShiftKeyDown = orig.IsShiftKeyDown
		_G.IsControlKeyDown = orig.IsControlKeyDown
		_G.IsAltKeyDown = orig.IsAltKeyDown
		_G.ItemLocation = orig.ItemLocation
		_G.C_Item = orig.C_Item
		_G.CreateFrame = orig.CreateFrame
		if Agio.AH then
			Agio.AH.IsBrowse = orig.IsBrowse
			Agio.AH.Gate = orig.Gate
		end
		Agio.Config = orig.Config
		Agio.ItemInfo = orig.ItemInfo
		if Agio.UI then
			Agio.UI.AHFrame = orig.AHFrameMod
		end

		if not ok then error(err, 0) end
	end

	Test("QuickSearch: triggers Buy search on Shift+Right-Click for tradeable item when auctioneer is open", function()
		WithMocks({ shift = true, itemID = 12345 }, function(QS, called)
			AssertTrue(QS.OnGlobalMouseUp("RightButton"), "should trigger")
			AssertEq(#called, 1, "ShowBuyItem called once")
			AssertEq(called[1], 12345, "ShowBuyItem called with itemID")
		end)
	end)

	Test("QuickSearch: respects configurable modifier and off setting", function()
		WithMocks({ binding = "off", shift = true, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "off disables hook")
			AssertEq(#called, 0, "no search when off")
		end)
		WithMocks({ binding = "ctrl_right", shift = true, ctrl = false, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "wrong modifier ignored")
			AssertEq(#called, 0, "no search on wrong modifier")
		end)
		WithMocks({ binding = "ctrl_right", ctrl = true, itemID = 12345 }, function(QS, called)
			AssertTrue(QS.OnGlobalMouseUp("RightButton"), "ctrl+right triggers")
			AssertEq(called[1], 12345, "item searched")
		end)
		WithMocks({ binding = "alt_right", alt = true, itemID = 54321 }, function(QS, called)
			AssertTrue(QS.OnGlobalMouseUp("RightButton"), "alt+right triggers")
			AssertEq(called[1], 54321, "item searched")
		end)
	end)

	Test("QuickSearch: ignores non-right click, closed AH, offline Browse, and clicks inside AgioAHFrame", function()
		WithMocks({ shift = true, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("LeftButton"), false, "left click ignored")
			AssertEq(#called, 0, "no search on left click")
		end)
		WithMocks({ shift = true, ahOpen = false, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "closed AH ignored")
			AssertEq(#called, 0, "no search when AH closed")
		end)
		WithMocks({ shift = true, isBrowse = true, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "offline browse mode ignored")
			AssertEq(#called, 0, "no search in browse mode")
		end)
		WithMocks({ shift = true, insideAH = true, itemID = 12345 }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "click inside AgioAHFrame ignored")
			AssertEq(#called, 0, "no search inside AH frame")
		end)
	end)

	Test("QuickSearch: ignores non-auctionable items and bound bag slots", function()
		WithMocks({ shift = true, itemID = 12345, auctionable = false }, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "non-auctionable ignored")
			AssertEq(#called, 0, "no search for non-auctionable")
		end)
		WithMocks({
			shift = true,
			itemID = 12345,
			focus = { GetBagID = function() return 0 end, GetID = function() return 1 end },
			ItemLocation = { CreateFromBagAndSlot = function() return {} end },
			C_Item = { IsBound = function() return true end },
		}, function(QS, called)
			AssertEq(QS.OnGlobalMouseUp("RightButton"), false, "bound bag item ignored")
			AssertEq(#called, 0, "no search for bound item")
		end)
	end)
end
