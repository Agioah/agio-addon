-- Offline tests of the favorite ribbon shared by Comprar, Vender and the Favoritos list (#250): the show rule (a favorite
-- always, any other item over its row, never where the row does not allow it), the ribbon is a child button that never
-- registers a drag, and a toggle adds, takes out and undoes in the same place of the Favorites list. Loaded by tests/run.lua:
--   assert(loadfile("../tests/favorite_ribbon.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Ribbon = Agio.UI.FavoriteRibbon

	-- A fake frame of the client: the calls the ribbon makes are recorded (show state, drag registration, mouse-over).
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _scripts = {}, _over = false }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" then
					return function() return NewWidget("Texture") end
				end
				if k == "IsMouseOver" then return function(s) return s._over end end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then return function(s) s._shown = false end end
				if k == "SetShown" then return function(s, v) s._shown = (v and true) or false end end
				if k == "IsShown" then return function(s) return s._shown end end
				if k == "SetScript" then return function(s, ev, fn) s._scripts[ev] = fn end end
				if k == "HookScript" then
					return function(s, ev, fn)
						local prev = s._scripts[ev]
						s._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "RegisterForDrag" then return function(s) s._drag = true end end
				if k == "GetFrameLevel" then return function() return 1 end end
				return function() end
			end,
		})
	end

	-- Runs fn with the fake client's frames and restores the globals afterwards.
	local function Scoped(fn)
		return function()
			local saved = _G.CreateFrame
			_G.CreateFrame = function(kind) return NewWidget(kind) end
			local ok, err = pcall(fn)
			_G.CreateFrame = saved
			if not ok then
				error(err, 0)
			end
		end
	end

	-- A row with its ribbon, as a list makes it.
	local function RowWithRibbon()
		local row = NewWidget("Button")
		Ribbon.Create(row)
		return row
	end

	Test("Favorite ribbon: a favorite always shows it, any other item only over its row, and a row that does not allow it never does", Scoped(function()
		local row = RowWithRibbon()
		Ribbon.Update(row, true, true)
		AssertEq(row._favBtn._shown, true, "a favorite shows its ribbon")
		Ribbon.Update(row, false, true)
		AssertEq(row._favBtn._shown, false, "another item shows no ribbon off its row")
		row._over = true
		Ribbon.Show(row)
		AssertEq(row._favBtn._shown, true, "another item shows it while the pointer is over its row")
		Ribbon.Update(row, true, false)
		AssertEq(row._favBtn._shown, false, "the ignored view (a row that does not allow it) never shows it, even a favorite")
		row._over = true
		Ribbon.Show(row)
		AssertEq(row._favBtn._shown, false, "and not over the row either")
	end))

	Test("Favorite ribbon: the ribbon is a child button that clicks and never registers a drag", Scoped(function()
		local row = RowWithRibbon()
		AssertEq(row._favBtn._kind, "Button", "the ribbon is a button")
		AssertEq(row._favBtn._drag, nil, "the ribbon never registers a drag: its press does not start the row's drag")
		AssertEq(row._drag, nil, "the row itself is not changed by the ribbon")
	end))

	Test("Favorite ribbon: a toggle adds, takes out and undoes back in the same place of the Favorites list", Scoped(function()
		local savedDb = Agio.db.shoppingLists
		local savedNotify = Agio.Kit.Notify
		local toasts = {}
		Agio.db.shoppingLists = {}
		Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
		local ok, err = pcall(function()
			local Lists = Agio.MODULES.ShoppingLists
			local Model = Agio.MODULES.BuyLists
			local Transfer = Agio.MODULES.BuyListsTransfer
			AssertEq(Lists.SetFavorite(9001, true), true, "setup: the first favorite")
			AssertEq(Lists.SetFavorite(9002, true), true, "setup: the second favorite")
			AssertEq(Lists.SetFavorite(9003, true), true, "setup: the third favorite")
			local function Order()
				local ids = {}
				for _, entry in ipairs(Lists.FavoriteList().items) do
					ids[#ids + 1] = entry.id
				end
				return table.concat(ids, ",")
			end
			AssertEq(Order(), "9001,9002,9003", "setup: the Favorites list in its order")

			AssertEq(Ribbon.Toggle({ id = 9002, name = "Mid" }), true, "the ribbon takes the favorite out")
			AssertEq(Ribbon.IsFavorite({ id = 9002 }), false, "it is no longer a favorite")
			AssertEq(Order(), "9001,9003", "it left the list")
			AssertEq(Transfer.CanUndo(), true, "the change has one undo entry")
			AssertEq(toasts[#toasts].message, Agio.Strings.T("ah", "favorite_removed", "Mid"), "the toast names the item")

			local undoneOk = Transfer.Undo()
			AssertEq(undoneOk, true, "Deshacer runs")
			AssertEq(Ribbon.IsFavorite({ id = 9002 }), true, "Deshacer brings the favorite back")
			AssertEq(Order(), "9001,9002,9003", "in the same place of the list")

			AssertEq(Ribbon.Toggle({ id = 9004, name = "New" }), true, "the ribbon adds a favorite")
			AssertEq(toasts[#toasts].message, Agio.Strings.T("ah", "favorite_added", "New"), "the add toast names the item")
			AssertEq(Ribbon.Toggle({ name = "No id" }), false, "an entry without an item id changes nothing")
			Model.RemoveItemEverywhere(Lists.FavoriteList(), 9004)
		end)
		Agio.db.shoppingLists = savedDb
		Agio.Kit.Notify = savedNotify
		AssertTrue(ok, tostring(err))
	end))

	-- The three lists use the one component; Vender shows none in its ignored view, Favoritos only on its own list.
	local function ReadSrc(path)
		local f = assert(io.open(path, "rb"))
		local text = f:read("*a")
		f:close()
		return (text:gsub("\r\n", "\n"))
	end

	Test("Favorite ribbon: Comprar, Vender and Favoritos use the one component; Vender's ignored view and the other lists show none", function()
		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		local sell = ReadSrc("Agio_AH/UI/SellView.lua")
		local quick = ReadSrc("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(buy:find("Agio.UI.FavoriteRibbon.Create(btn)", 1, true) ~= nil, "Comprar builds its ribbon with the shared component")
		AssertTrue(sell:find("Agio.UI.FavoriteRibbon.Create(row)", 1, true) ~= nil, "Vender builds its bag ribbon with the shared component")
		AssertTrue(quick:find("Agio.UI.FavoriteRibbon.Create(row)", 1, true) ~= nil, "the Favoritos list builds its ribbon with the shared component")
		AssertTrue(sell:find("Agio.UI.FavoriteRibbon.Update(row, false, false)", 1, true) ~= nil,
			"the ignored view of Vender hides the ribbon of every row")
		AssertTrue(quick:find("IsFavorites(ActiveList()) == true", 1, true) ~= nil,
			"the Favoritos list shows the ribbon on its own item rows only")
		AssertEq(buy:find("favorite_undo_remove", 1, true), nil, "the undo texts live in the shared component")
	end)
end
