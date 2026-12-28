-- Offline tests for My auctions item name resolution (#142):
--   * A sold row and an active row with no item key info show the client item name when available (instead of Item #id).
--   * ITEM_KEY_ITEM_INFO_RECEIVED makes the real name appear once the client has item key info.
--   * A burst of ITEM_KEY_ITEM_INFO_RECEIVED / GET_ITEM_INFO_RECEIVED events redraws the shown view once.
--   * A hidden view does nothing on those events.
--   * No auction house request is sent by the fallback or the events.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/auctions_view_item_info.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Api = Agio.AH.Api
	local Query = Agio.AH.Query

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {}, _hooks = {}, _w = 900, _h = 560 }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" then return function(self) return self._w end end
				if k == "GetHeight" then return function(self) return self._h end end
				if k == "SetWidth" then return function(self, v) self._w = v end end
				if k == "SetHeight" then return function(self, v) self._h = v end end
				if k == "SetSize" then return function(self, ww, hh) self._w, self._h = ww, hh end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return #self._text * 7 end end
				if k == "GetStringHeight" then return function() return 14 end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HookScript" then
					return function(self, ev, fn)
						self._hooks[ev] = self._hooks[ev] or {}
						self._hooks[ev][#self._hooks[ev] + 1] = fn
					end
				end
				return function() end
			end,
		})
	end

	Test("My auctions #142: sold and active rows fall back to client item name when item key info is missing", function()
		local saved = {
			ah = _G.C_AuctionHouse,
			keyInfo = Api.GetItemKeyInfo,
			display = Api.GetItemDisplay,
			coreName = Agio.ItemInfo.Name,
			getOwned = nil,
		}
		local requests = 0
		_G.C_AuctionHouse = {
			GetNumOwnedAuctions = function() return 2 end,
			GetOwnedAuctionInfo = function(idx)
				if idx == 1 then
					return { auctionID = 101, itemKey = { itemID = 2589 }, quantity = 5, buyoutAmount = 500, saleStatus = 0, timeLeftSeconds = 3600 }
				end
				return { auctionID = 102, itemKey = { itemID = 2592 }, quantity = 3, buyoutAmount = 900, saleStatus = 1, timeLeftSeconds = 0 }
			end,
			QueryOwnedAuctions = function() requests = requests + 1 end,
			SendSearchQuery = function() requests = requests + 1 end,
		}
		Api.GetItemKeyInfo = function() return nil end
		Agio.ItemInfo.Name = function(id)
			if id == 2589 then return "Paño de lino" end
			return nil
		end
		Api.GetItemDisplay = function(id)
			if id == 2592 then return "Paño de lana", 2 end
			return nil, nil
		end

		local ok, err = pcall(function()
			local list = Query.GetOwnedList()
			AssertEq(#list, 2, "two owned rows returned")
			AssertEq(list[1].name, "Paño de lino", "active row uses core client item name")
			AssertEq(list[2].name, "Paño de lana", "sold row uses display item name fallback")
			AssertEq(list[2].quality, 2, "sold row uses display item quality fallback")
			AssertEq(requests, 0, "no auction house request is sent")
		end)

		_G.C_AuctionHouse = saved.ah
		Api.GetItemKeyInfo = saved.keyInfo
		Api.GetItemDisplay = saved.display
		Agio.ItemInfo.Name = saved.coreName
		if not ok then error(err, 0) end
	end)

	Test("My auctions #142: ITEM_KEY_ITEM_INFO_RECEIVED updates the name once per burst, ignores hidden view, sends no request", function()
		local saved = {
			create = _G.CreateFrame,
			timer = _G.C_Timer,
			register = Agio.Events.RegisterWoWEvent,
			getOwned = Query.GetOwnedList,
			queryOwned = Query.QueryOwned,
			searchItem = Query.SearchItem,
		}
		local handlers = {}
		local timers = {}
		local reads = 0
		local requests = 0
		local currentName = "Objeto #2589"

		_G.CreateFrame = function(kind) return NewWidget(kind) end
		_G.C_Timer = {
			After = function(_, fn) timers[#timers + 1] = fn end,
		}
		Agio.Events.RegisterWoWEvent = function(ev, fn)
			handlers[ev] = handlers[ev] or {}
			handlers[ev][#handlers[ev] + 1] = fn
		end
		Query.GetOwnedList = function()
			reads = reads + 1
			return {
				{
					id = 101, itemId = 2589, itemKey = { itemID = 2589 },
					name = currentName, quality = 1, qty = 1, unitPrice = 500, totalPrice = 500,
					saleStatus = 0, status = "active", timeLeft = "1h", timeLeftSeconds = 3600,
				},
			}
		end
		Query.QueryOwned = function() requests = requests + 1 end
		Query.SearchItem = function() requests = requests + 1; return false end

		local function Fire(ev)
			for _, fn in ipairs(handlers[ev] or {}) do
				fn(ev)
			end
		end
		local function FlushTimers()
			local pending = timers
			timers = {}
			for i = 1, #pending do
				pending[i]()
			end
		end

		local ok, err = pcall(function()
			local view = Agio.UI.AuctionsView.Create(NewWidget("Frame"))
			view:SetShown(true)
			reads = 0
			timers = {}

			-- A burst of events schedules only one redraw.
			currentName = "Paño de lino"
			Fire("ITEM_KEY_ITEM_INFO_RECEIVED")
			Fire("ITEM_KEY_ITEM_INFO_RECEIVED")
			Fire("GET_ITEM_INFO_RECEIVED")
			AssertEq(#timers, 1, "burst schedules one flush timer")
			AssertEq(reads, 0, "redraw is deferred to the next frame")

			FlushTimers()
			AssertEq(reads, 1, "one redraw reads the updated name once")
			AssertEq(requests, 0, "no auction house request is sent")

			-- Hidden view does nothing.
			view:SetShown(false)
			reads = 0
			timers = {}
			Fire("ITEM_KEY_ITEM_INFO_RECEIVED")
			Fire("GET_ITEM_INFO_RECEIVED")
			AssertEq(#timers, 0, "hidden view schedules no redraw")
			AssertEq(reads, 0, "hidden view does not redraw")
			AssertEq(requests, 0, "hidden view sends no request")
		end)

		_G.CreateFrame = saved.create
		_G.C_Timer = saved.timer
		Agio.Events.RegisterWoWEvent = saved.register
		Query.GetOwnedList = saved.getOwned
		Query.QueryOwned = saved.queryOwned
		Query.SearchItem = saved.searchItem
		if not ok then error(err, 0) end
	end)

	Test("My auctions & Browse #142: Unicode ellipsis and '...' are filtered in GetOwnedList and ResolveItemDisplay", function()
		local saved = {
			ah = _G.C_AuctionHouse,
			keyInfo = Api.GetItemKeyInfo,
			display = Api.GetItemDisplay,
			coreName = Agio.ItemInfo.Name,
		}
		_G.C_AuctionHouse = {
			GetNumOwnedAuctions = function() return 2 end,
			GetOwnedAuctionInfo = function(idx)
				if idx == 1 then
					return { auctionID = 201, itemKey = { itemID = 4306 }, quantity = 1, buyoutAmount = 100, saleStatus = 0, timeLeftSeconds = 3600 }
				end
				return { auctionID = 202, itemKey = { itemID = 4338 }, quantity = 1, buyoutAmount = 200, saleStatus = 0, timeLeftSeconds = 3600 }
			end,
		}
		Api.GetItemKeyInfo = function(key)
			if key.itemID == 4306 then
				return { itemName = "\226\128\166", quality = 1 }
			end
			return { itemName = "...", quality = 1 }
		end
		Agio.ItemInfo.Name = function(id)
			if id == 4306 then return "Paño de seda" end
			return nil
		end
		Api.GetItemDisplay = function(id)
			if id == 4338 then return "Paño de tejido mágico", 1, 132906 end
			return nil, nil, nil
		end

		local ok, err = pcall(function()
			local list = Query.GetOwnedList()
			AssertEq(#list, 2, "two owned rows")
			AssertEq(list[1].name, "Paño de seda", "Unicode ellipsis in GetOwnedList falls back to ItemInfo.Name")
			AssertEq(list[2].name, "Paño de tejido mágico", "'...' in GetOwnedList falls back to Api.GetItemDisplay")

			local n1, _, _, _, pending1 = Query.ResolveItemDisplay({ itemID = 4306 }, "i:4306")
			AssertEq(n1, "Paño de seda", "Unicode ellipsis in ResolveItemDisplay falls back to ItemInfo.Name")
			AssertEq(pending1, false, "resolved fallback is not pending")

			local n2, _, _, _, pending2 = Query.ResolveItemDisplay({ itemID = 99999 }, "i:99999")
			AssertEq(n2, Agio.Strings.T("auction_adapter", "item_number", 99999), "unresolvable item falls back to Objeto #<id>")
			AssertEq(pending2, true, "unresolvable item is pending")
		end)

		_G.C_AuctionHouse = saved.ah
		Api.GetItemKeyInfo = saved.keyInfo
		Api.GetItemDisplay = saved.display
		Agio.ItemInfo.Name = saved.coreName
		if not ok then error(err, 0) end
	end)

	Test("My auctions #142: LayoutColumns fits row names with resolved itemW instead of initial zero width", function()
		local saved = {
			create = _G.CreateFrame,
			getOwned = Query.GetOwnedList,
		}
		local rowNames = {}
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			if kind == "Frame" then
				local origCreateFS = w.CreateFontString
				w.CreateFontString = function(...)
					local fs = origCreateFS(...)
					-- New FontStrings start with width 0 before LayoutColumns sets itemW.
					fs._w = 0
					rowNames[#rowNames + 1] = fs
					return fs
				end
			end
			return w
		end
		Query.GetOwnedList = function()
			return {
				{
					id = 301, itemId = 2589, itemKey = { itemID = 2589 },
					name = "Paño de lino tejido muy largo", quality = 1, qty = 1, unitPrice = 500, totalPrice = 500,
					saleStatus = 0, status = "active", timeLeft = "8h", timeLeftSeconds = 28800,
				},
			}
		end

		local ok, err = pcall(function()
			local root = NewWidget("Frame")
			local view = Agio.UI.AuctionsView.Create(root)
			view:SetShown(true)
			view:Refresh()
			local foundName = nil
			for _, fs in ipairs(rowNames) do
				if fs._text and fs._text:find("Paño de lino", 1, true) then
					foundName = fs
					break
				end
			end
			AssertTrue(foundName ~= nil, "row name FontString exists and holds readable text")
			AssertTrue(foundName._w > 100, "LayoutColumns assigned a positive itemW before FitText")
			AssertTrue(foundName._text ~= "\226\128\166", "row name is never truncated to bare ellipsis")
		end)

		_G.CreateFrame = saved.create
		Query.GetOwnedList = saved.getOwned
		if not ok then error(err, 0) end
	end)
end
