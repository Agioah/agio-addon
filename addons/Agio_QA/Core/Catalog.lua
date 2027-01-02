-- The QA catalog: each test opens one window or modal in one state (the number is the test number of the window).
-- A test puts its sample data in place with ctx.swap (a throwaway table of a real store) and fills it through the real
-- modules' APIs (Core/Fixtures.lua). A state the client or a setting decides is shown as a partial test (ctx.notice),
-- never faked: for example the Mail inbox lists the mailbox the player has open, and sniper lots come from a live scan.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local Fixtures = QA.Fixtures

--- Adds a test. name is a qa string key; nameArgs (optional) are its format arguments (the page number of a config test).
--- The capture run takes every test in each of the three looks (Core/Capture.lua, Plan).
local function Add(id, name, run, nameArgs)
	local test = { id = id, name = name, nameArgs = nameArgs, run = run }
	QA.Catalog[#QA.Catalog + 1] = test
	return test
end

local function Noop() end

--- True when the module is loaded; otherwise the test says which addon it needs and stops.
local function Need(ctx, addonName, present)
	if present then
		return true
	end
	ctx.notice("n_missing", addonName)
	return false
end

--- The field `name` of an owner table (nil when the owner is nil): the read by name of a function the type file does not declare.
---@param owner table|nil
---@param name string
---@return function|nil
local function FieldOf(owner, name)
	if owner == nil then
		return nil
	end
	return owner[name]
end

--- Every frame under root (depth first) for which pred(frame) is true.
local function FindFrames(root, pred, out)
	out = out or {}
	if not root or not root.GetChildren then
		return out
	end
	local children = { root:GetChildren() }
	for i = 1, #children do
		local child = children[i]
		if pred(child) then
			out[#out + 1] = child
		end
		FindFrames(child, pred, out)
	end
	return out
end

local function HasClick(frame)
	return frame.GetScript ~= nil and frame:GetScript("OnClick") ~= nil
end

--- Runs the OnClick of a button, as the player's click does (button: the mouse button name, "LeftButton" when nil).
local function Click(btn, button)
	local fn = btn and btn.GetScript and btn:GetScript("OnClick")
	if fn then
		Agio.SafeCall("qa", "test.click", fn, btn, button)
	end
end

--- The offer rows under root, in their order (a row carries its buy button in `_buy`).
local function OfferRows(root)
	return FindFrames(root, function(f)
		return f._buy ~= nil and HasClick(f)
	end)
end

--- The first button under root whose text is text (tabs of the Auction House keep their label on the button).
local function ButtonWithText(root, text)
	local found = FindFrames(root, function(f)
		return f.GetText ~= nil and f:GetText() == text and HasClick(f)
	end)
	return found[1]
end

-- ---------------------------------------------------------------------------
-- Auction House (Agio_AH): the window is built and shown without the client, and its tabs are clicked.
-- ---------------------------------------------------------------------------

-- The Auction House window the last AHWindow call showed (the frame the module built: the client also names it AgioAHFrame).
local ahWindow = nil

--- Shows the Auction House window (built on demand); nil when the module is not loaded.
local function AHWindow(ctx)
	local AH = Agio.UI and Agio.UI.AHFrame
	if not Need(ctx, "Agio_AH", AH and AH.BuildForTests) then
		return nil
	end
	ahWindow = ctx.open("AgioAHFrame", function()
		local f = AH.BuildForTests()
		if f then
			f:Show()
		end
		return f
	end)
	return ahWindow
end

--- The tab key of an Auction House label key: the tab buttons of the window carry their own key in `_browseHooks.tabs`,
--- so a test never clicks another button that shares the label (the Comprar button of an offer row).
local AH_LABEL_TABS = {
	ah_tab_buy = "buy",
	ah_tab_prices = "buy",
	ah_tab_sell = "sell",
	ah_tab_sniper = "sniper",
	ah_tab_auctions = "auctions",
}

--- Clicks the Auction House tab with the given label key (buy, sell, sniper, prices).
local function AHTab(ctx, win, labelKey)
	local tabs = win and win._browseHooks and win._browseHooks.tabs
	local tabKey = AH_LABEL_TABS[labelKey]
	local btn = tabKey and tabs and tabs[tabKey] or nil
	if not btn then
		local label = Agio.Strings.T("ah", labelKey)
		btn = ButtonWithText(win, label)
	end
	if not btn then
		ctx.notice("n_no_tab", Agio.Strings.T("ah", labelKey))
		return false
	end
	Click(btn)
	return true
end

--- The view of one tab of the Auction House ("buy", "sell", "sniper"); nil while the window or that tab is not built.
local function AHView(key)
	local viewOf = ahWindow and ahWindow._viewOf
	return viewOf and viewOf(key) or nil
end
--- The tab view of a key for the tests that read the window (scripts/ui_smoke.lua).
QA.AHView = AHView

--- The sample data of the auction tests, each one a throwaway swap that Teardown puts back:
---   the price history: the price history addon is loaded first (the Auction House loads it when it opens), then
---     Agio.History365 is wrapped with the sample history of Fixtures.HistoryProxy;
---   the Agio Sync state: the pricebook tables of the sample items, read through Agio.Pricebook.Get, so Agio.Sync reads the
---     app as present (the units sold per day and the house rows come from it, and only from it);
---   the local prices: the latest price of each sample item in a throwaway PriceLatest store, on the active series;
---   the owned stock: the mail and auction snapshots of the logged-in character in a throwaway inventory store.
local function SampleStores(ctx)
	if Agio.HistoryStore and Agio.HistoryStore.Ensure then
		Agio.HistoryStore.Ensure("qa")
	end
	ctx.swap(Agio, "History365", Fixtures.HistoryProxy(Agio.History365))
	-- A read of the accounting store creates it when it is missing: the test gets a throwaway one, so the real reference
	-- (nil on a fresh install) is the one put back at Teardown.
	if Agio.db then
		ctx.swap(Agio.db, "accounting", nil)
	end

	local registry = Agio.Pricebook
	if registry and type(registry.Get) == "function" then
		local tables = Fixtures.SyncTables()
		local realGet = registry.Get
		ctx.swap(registry, "Get", function(kind)
			if kind == "active" then
				return tables.active
			end
			if kind == "status" then
				return tables.status
			end
			return realGet(kind)
		end)
	end

	if Agio.db then
		local MP = Agio.MarketProvider
		local series = MP and type(MP.GetActiveSeriesId) == "function" and MP.GetActiveSeriesId() or nil
		if series then
			ctx.swap(Agio.db, "latestPrices", nil)
			Fixtures.LatestPrices(series)
		end
		local Characters = Agio.Characters
		local charKey = Characters and type(Characters.GetCurrentKey) == "function" and Characters.GetCurrentKey() or nil
		if charKey then
			ctx.swap(Agio.db, "inventory", nil)
			Fixtures.OwnedStock(charKey)
		end
	end

	-- The item catalogue answers the sample items from the fixture records (the quality, icon and name the lists read),
	-- as it does once the client's answers are stored. Any other item keeps the catalogue's own answer.
	local Catalog = Agio.ItemCatalog
	if Catalog and type(Catalog.Get) == "function" and type(Catalog.Peek) == "function" then
		local realGet, realPeek = Catalog.Get, Catalog.Peek
		local function RecordOf(source)
			local info = Agio.ItemInfo
			local id = info and info.ToID and info.ToID(source) or nil
			local sample = id and Fixtures.SampleById(id) or nil
			return sample and Fixtures.CatalogRecordOf(sample) or nil, sample ~= nil
		end
		ctx.swap(Catalog, "Get", function(source)
			local rec, isSample = RecordOf(source)
			if isSample then
				return rec
			end
			return realGet(source)
		end)
		ctx.swap(Catalog, "Peek", function(source)
			local rec, isSample = RecordOf(source)
			if isSample then
				return rec
			end
			return realPeek(source)
		end)
	end

	-- The house cards of the side panel read the prototype's houses of each sample item (price and age), so the panel shows
	-- the figures of the prototype's "Precio por casa". Any other item keeps the price engine's own answer.
	local PriceEngine = Agio.PriceEngine
	if PriceEngine and type(PriceEngine.GetHousePrices) == "function" then
		local realHouses = PriceEngine.GetHousePrices
		ctx.swap(PriceEngine, "GetHousePrices", function(itemKey)
			local sample = Fixtures.SampleOf(itemKey)
			if sample then
				return Fixtures.HousePricesOf(sample, realHouses(itemKey))
			end
			return realHouses(itemKey)
		end)
	end

	-- The browse catalogue lists the prototype's items only. A profession-only sample (the Moonclothe pattern and bag) keeps
	-- its prices for the advisor, but it is left out of the known keys the browse index is built from (the counts and the
	-- category tree of the prototype's Auction House).
	local Engine = Agio.PriceEngine
	if Engine and type(Engine.GetKnownItemKeys) == "function" then
		local realKnown = Engine.GetKnownItemKeys
		ctx.swap(Engine, "GetKnownItemKeys", function()
			local keys = realKnown()
			local out = {}
			for i = 1, #keys do
				if not Fixtures.ProfessionOnlyKey(keys[i]) then
					out[#out + 1] = keys[i]
				end
			end
			return out
		end)
	end

	-- The Buy tab's "Todos los objetos" list in the prototype's order (the same rows and order as the HTML window).
	local BrowseIndex = Agio.MODULES and Agio.MODULES.BrowseIndex
	if BrowseIndex and type(BrowseIndex.All) == "function" then
		ctx.swap(BrowseIndex, "All", function(index, limit)
			return Fixtures.BrowseAll(index, limit)
		end)
	end
end

-- The client calls that change the market: buy, post and cancel. Every write of the addon goes through Agio.AH.Api at call time.
local AUCTION_WRITES = {
	"PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelAuction", "PostCommodity", "PostItem",
	"ConfirmPostCommodity", "ConfirmPostItem",
}

--- The sample offers, stacks and lots are not on the market: while a test shows them, every auction write is refused (the
--- services see a failed call and show their refusal), so a click near a real auctioneer never buys, posts or cancels.
--- Teardown puts the real calls back.
local function BlockAuctionWrites(ctx)
	local Api = Agio.AH and Agio.AH.Api
	if not Api then
		return
	end
	for i = 1, #AUCTION_WRITES do
		local name = AUCTION_WRITES[i]
		if type(Api[name]) == "function" then
			ctx.swap(Api, name, function()
				Agio.Log("warn", "qa", "auction.write.blocked", "QA sample data: auction write refused", { call = name })
				return false
			end)
		end
	end
end

--- The row of a list that is the item of id; nil when the list does not show it.
local function RowOf(rows, id)
	for i = 1, #rows do
		if rows[i].id == id then
			return rows[i]
		end
	end
	return nil
end

-- The Buy tab with the offers of the selected item. With a batch (the middle click on the second offer) the profit column
-- and the summary of the batch show; without one (ah_buy_offers) only the offers show, the first one highlighted.
local function BuyOffersScreen(ctx, withBatch)
	if not Need(ctx, "Agio_AH", Agio.db and Agio.UI and Agio.UI.AHFrame) then
		return
	end
	ctx.swap(Agio.db, "shoppingLists", {})
	-- The prototype's lists: the favorites (the Buy tab's star list) are among them, so the tab lists the favorites.
	Fixtures.ShoppingLists()
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	AHWindow(ctx)
	-- Buy is the tab the window opens on: when its button is not found (a notice says so), the view is selected anyway.
	AHTab(ctx, ahWindow, "ah_tab_buy")
	local view = AHView("buy")
	if not view then
		ctx.notice("n_no_view")
		return
	end
	ctx.onRestored(function()
		view:SelectItemForTests(nil)
		view:Refresh()
	end)
	-- The prototype's default state: Tela rúnica is selected, with no quantity typed (so no lot and no FLIP batch yet).
	view:Refresh()
	local sample = Fixtures.SELECTED
	local item = RowOf(view:GetBrowseItems(), sample.id) or Fixtures.Item(sample)
	-- A commodity: its offers are commodity offers, so the quantity field and the FLIP batch apply to it.
	item.isCommodity = true
	item.offers = Fixtures.Offers(sample)
	view:SelectItemForTests(item)
	-- The middle click on the second cheapest offer sets its profitable batch (as the player's click does): the profit
	-- column then shows the profit of each offer, and the quantity field the units of the batch.
	local offerRows = OfferRows(ahWindow)
	if withBatch then
		if offerRows[2] then
			Click(offerRows[2], "MiddleButton")
		else
			ctx.notice("n_no_view")
		end
	end
end

--- Shows the Buy tab's side price chart on a period, through the panel's own period picker (ChooseRangeForTests, the same call
--- the picker makes). The panel keeps the period it had, so the test asks for the one it shows.
local function SideChartOnRange(ctx, id)
	local hooks = ahWindow and ahWindow._browseHooks
	local chart = hooks and hooks.sideChart
	if not chart or type(chart.ChooseRangeForTests) ~= "function" then
		ctx.notice("n_no_view")
		return
	end
	chart:ChooseRangeForTests(id)
end

Add("ah_buy_rows", "t_ah_buy_rows", function(ctx)
	BuyOffersScreen(ctx, true)
end)

Add("ah_buy_offers", "t_ah_buy_offers", function(ctx)
	local timer = _G.C_Timer
	_G.C_Timer = nil
	ctx.swap(Agio.PriceDownload, "RangeDownloaded", function() return true end)
	BuyOffersScreen(ctx, false)
	SideChartOnRange(ctx, "30D")
	_G.C_Timer = timer
end)

Add("ah_buy_empty", "t_ah_buy_empty", function(ctx)
	if not Need(ctx, "Agio_AH", Agio.db and Agio.UI and Agio.UI.AHFrame) then
		return
	end
	local BL = Agio.MODULES and Agio.MODULES.BuyLists
	ctx.swap(Agio.db, "shoppingLists", {})
	-- The catalogue is the prototype's (its prices and names), as in ah_buy_rows: only the shopping lists are empty here.
	SampleStores(ctx)
	AHWindow(ctx)
	AHTab(ctx, ahWindow, "ah_tab_buy")
	-- No shopping list, but the prototype's Buy tab still lists the catalogue: the view draws it again for this state.
	local view = AHView("buy")
	if view then
		ctx.onRestored(function()
			view:SelectItemForTests(nil)
			view:Refresh()
		end)
		view:Refresh()
	end
end)

local function SetupSellTab(ctx)
	if AHWindow(ctx) == nil then
		return false
	end
	local Post = Agio.AH and Agio.AH.Post
	if not (Post and Post.ScanSellableBags) then
		ctx.notice("n_sell_bags")
		return false
	end
	-- The bags of the test are sample stacks: the real bags are not read. The tab selects the first stack itself.
	local bags = Fixtures.BagItems()
	ctx.swap(Post, "ScanSellableBags", function()
		return bags
	end)
	-- The row counts are the live bag count of the client (the bags source of Agio.Inventory): the same stacks answer it.
	-- The swap is on the Agio.Client field, never on the client's own table (Core/Client.lua).
	local Client = Agio.Client
	if Client and type(Client.GetItemCount) == "function" then
		local realCount = Client.GetItemCount
		ctx.swap(Client, "GetItemCount", function(id, ...)
			local n = Fixtures.BagCount(id)
			if n ~= nil then
				return n
			end
			return realCount(id, ...)
		end)
	end
	-- The favorite ribbons of the bag list: the prototype's starred items, in a swapped favorites list (the player's lists stay).
	ctx.swap(Agio.db, "shoppingLists", {})
	Fixtures.SellFavorites()
	SampleStores(ctx)
	-- The bag icons' dots read the offers the client has of each item (in the game, the client's cache or the answers of this
	-- visit): the sample offers of every bag stack are remembered for the test, and forgotten at Teardown.
	local Query = Agio.AH and Agio.AH.Query
	if Query and Query.RememberOffers then
		for i = 1, #bags do
			local it = bags[i]
			if it.itemKey and it.offers then
				Query.RememberOffers(it.itemKey, it.offers, true)
			end
		end
		ctx.onClose(function()
			if Query.ForgetAnswers then
				Query.ForgetAnswers()
			end
		end)
	end
	-- The vendor prices of the Sell tab (ah-sell.js NPC): the catalogue answers of the sample items carry the NPC's sell price
	-- of the prototype's Sell tab, so Polvo ilusorio pays the NPC more than the market. Other items pay the NPC nothing here.
	local Catalog = Agio.ItemCatalog
	if Catalog then
		for _, name in ipairs({ "Get", "Peek" }) do
			local real = Catalog[name]
			if type(real) == "function" then
				ctx.swap(Catalog, name, function(source)
					local rec = real(source)
					local info = Agio.ItemInfo
					local id = info and info.ToID and info.ToID(source) or nil
					local sample = type(rec) == "table" and id and Fixtures.SampleById(id) or nil
					if sample then
						rec.sellPrice = Fixtures.SellNpcOf(sample)
					end
					return rec
				end)
			end
		end
	end
	-- The client's deposit answers follow the prototype's rule on the sample stacks (Fixtures.DepositOf), as the viewer's client
	-- stub answers them: the row's deposit is never the client's deposit of a real item at the sample's bag slot.
	local AHClient = _G.C_AuctionHouse
	if type(AHClient) == "table" then
		ctx.swap(AHClient, "CalculateCommodityDeposit", Fixtures.CommodityDepositAnswer)
		ctx.swap(AHClient, "CalculateItemDeposit", Fixtures.ItemDepositAnswer)
	end
	BlockAuctionWrites(ctx)
	AHTab(ctx, ahWindow, "ah_tab_sell")
	ctx.onRestored(function()
		local view = AHView("sell")
		if view then
			view:Refresh()
		end
	end)
	return true
end

local function SetupSellWidth(ctx, w, col1Ratio)
	local frame = ahWindow
	if not (frame and frame.SetSize and frame.GetWidth) then
		return
	end
	local ow, oh = frame:GetWidth(), frame:GetHeight()
	local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah") or nil
	local oldRatio = layout and layout.col1Ratio or nil
	if col1Ratio and Agio.Config and Agio.Config.SaveLayout then
		Agio.Config.SaveLayout("ah", { col1Ratio = col1Ratio })
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_LAYOUT_RESET")
		end
	end
	frame:SetSize(w, oh or 680)
	ctx.onClose(function()
		if col1Ratio and Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { col1Ratio = oldRatio })
			if Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit("AH_LAYOUT_RESET")
			end
		end
		frame:SetSize(ow, oh)
	end)
end

local function FindButtonByText(root, label)
	if not root or not label then
		return nil
	end
	local queue = { root }
	local head = 1
	while head <= #queue do
		local node = queue[head]
		head = head + 1
		local text = node._label and type(node._label.GetText) == "function" and node._label:GetText()
			or (type(node.GetText) == "function" and node:GetText() or nil)
		if text == label and type(node.GetScript) == "function" and node:GetScript("OnClick") then
			return node
		end
		if type(node.GetChildren) == "function" then
			local kids = { node:GetChildren() }
			for i = 1, #kids do
				queue[#queue + 1] = kids[i]
			end
		end
	end
	return nil
end

Add("ah_sell_tab", "t_ah_sell", function(ctx)
	SetupSellTab(ctx)
end)

Add("ah_sell_post_text", "t_ah_sell_post_text", function(ctx)
	if not SetupSellTab(ctx) then
		return
	end
	-- Narrowed as a player does (window width and bag column) so the Spanish label fits without its icon (the shorter
	-- English one keeps it).
	SetupSellWidth(ctx, 1125, 0.23)
end)

Add("ah_sell_post_icon", "t_ah_sell_post_icon", function(ctx)
	if not SetupSellTab(ctx) then
		return
	end
	-- Narrowed as a player does (window width and bag column) so the post button shows the icon only (30 px square).
	SetupSellWidth(ctx, 1080, 0.24)
end)

Add("ah_sell_post_icon_confirm", "t_ah_sell_post_icon_confirm", function(ctx)
	if not SetupSellTab(ctx) then
		return
	end
	SetupSellWidth(ctx, 1085, 0.24)
	local view = AHView("sell")
	if not view then
		return
	end
	-- Select Illusion Dust (16204), whose NPC sell price beats the market, so clicking Post arms Confirm without posting.
	local bags = type(view.GetBagItems) == "function" and view:GetBagItems() or {}
	for i = 1, #bags do
		local it = bags[i]
		if it and (it.id == 16204 or it.itemID == 16204) then
			if type(view.SelectItemForTests) == "function" then
				view:SelectItemForTests(it)
			end
			break
		end
	end
	local postLabel = Agio.Strings and Agio.Strings.T("ah", "sell_post") or "Publicar"
	local btn = FindButtonByText(view, postLabel)
	local onClick = btn and btn:GetScript("OnClick") or nil
	if onClick then
		onClick(btn, "LeftButton")
		if Agio.Kit and type(Agio.Kit.ClearToasts) == "function" then
			Agio.Kit.ClearToasts()
		end
	end
end)

Add("ah_sniper_tab", "t_ah_sniper", function(ctx)
	if AHWindow(ctx) == nil then
		return
	end
	local Engine = Agio.MODULES and Agio.MODULES.SniperEngine
	if not (Engine and Engine.GetGroups) then
		ctx.notice("n_sniper_lots")
		return
	end
	-- The lots of the test are sample groups: the live scan does not run here.
	local groups = Fixtures.SniperGroups()
	ctx.swap(Engine, "GetGroups", function()
		return groups
	end)
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	if not AHTab(ctx, ahWindow, "ah_tab_sniper") then
		return
	end
	local view = AHView("sniper")
	if not view then
		ctx.notice("n_no_view")
		return
	end
	ctx.onRestored(function()
		view:SelectItemForTests(nil)
		view:Refresh()
	end)
	-- The prototype's Sniper opens idle with no lot selected: the tab shows its empty state.
end)

local function BrowseScreen(ctx)
	local AH, AHFrame = Agio.AH, Agio.UI and Agio.UI.AHFrame
	if not Need(ctx, "Agio_AH", Agio.db and AH and AH.SetBrowse and AHFrame and AHFrame.OpenBrowse) then
		return
	end
	ctx.swap(Agio.db, "shoppingLists", {})
	Fixtures.ShoppingLists()
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	-- The sample pricebook stands for Agio Sync so the browse window always opens, independent of the player's app state.
	if Agio.Sync then
		ctx.swap(Agio.Sync, "IsPresent", function() return true end)
	end
	-- SetBrowse true first hides an open house from GetOpenHouse: the browse window opens even if the player was at the AH.
	local wasBrowse = AH.SetBrowse(true)
	ctx.onRestored(function()
		local view = AHView("buy")
		if view then
			view:SelectItemForTests(nil)
			view:Refresh()
		end
		AH.SetBrowse(wasBrowse)
	end)
	local win = ctx.open("AgioAHFrame", function()
		AHFrame.OpenBrowse()
		local f = AHFrame.BuildForTests and AHFrame.BuildForTests() or _G["AgioAHFrame"]
		return f and f:IsShown() and f or nil
	end)
	if not win then
		ctx.notice("n_no_view")
		return
	end
	ahWindow = win
	AHTab(ctx, win, "ah_tab_prices")
	local view = AHView("buy")
	if not view then
		ctx.notice("n_no_view")
		return
	end
	ctx.onClose(function()
		local QB = Agio.UI and Agio.UI.QuickBuyList
		if QB and type(QB.Hide) == "function" then
			QB.Hide()
		end
	end)
	-- The prototype's default: no category chosen (cat is empty, so the list shows every item), Tela rúnica selected.
	view:Refresh()
	local sample = Fixtures.SELECTED
	local item = RowOf(view:GetBrowseItems(), sample.id) or Fixtures.Item(sample)
	view:SelectItemForTests(item)
end

Add("ah_browse", "t_ah_browse", BrowseScreen)

Add("ah_ask_modal", "t_ah_ask", function(ctx)
	local Modals = Agio.UI and Agio.UI.AHModals
	if not Need(ctx, "Agio_AH", Agio.db and Agio.UI and Agio.UI.AHFrame and Modals and Modals.ConfirmPrompt) then
		return
	end
	ctx.swap(Agio.db, "shoppingLists", {})
	Fixtures.ShoppingLists()
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	AHWindow(ctx)
	AHTab(ctx, ahWindow, "ah_tab_buy")
	local view = AHView("buy")
	if view then
		ctx.onRestored(function()
			view:SelectItemForTests(nil)
			view:Refresh()
		end)
	end
	local handle = Modals.ConfirmPrompt({
		severity = "warn",
		title = ctx.text("ask_title"),
		message = ctx.text("ask_message"),
	}, Noop, Noop)
	-- The capture frames the modal alone, not the background AH window or the whole screen.
	if Agio.Kit and type(Agio.Kit.GetModalFrame) == "function" then
		ctx.subject(Agio.Kit.GetModalFrame())
	end
	ctx.onClose(function()
		if handle then
			Modals.CloseConfirm(handle)
		end
	end)
end)

-- ---------------------------------------------------------------------------
-- Shopping lists (Agio_AH, QuickBuyList window): the lists are the throwaway store of this test.
-- ---------------------------------------------------------------------------

--- Shows the shopping lists window with the lists of the test in its store.
local function ListsWindow(ctx, fill)
	local QB = Agio.UI and Agio.UI.QuickBuyList
	if not Need(ctx, "Agio_AH", QB and QB.Show) then
		return nil
	end
	local BL = Agio.MODULES and Agio.MODULES.BuyLists
	-- The list takes the height of the Auction House beside it: the normal window, as in the prototype, not browse mode's.
	if AHWindow(ctx) == nil then
		return nil
	end
	ctx.swap(Agio.db, "shoppingLists", {})
	-- The rows read the latest prices, the sync state and the catalogue of the sample items, as the Buy tab does.
	SampleStores(ctx)
	fill()
	local f = ctx.open("AgioQuickBuyListFrame", function()
		QB.Show()
		local win = QB.WindowForTests and QB.WindowForTests()
		return win and win.frame or nil
	end)
	-- The capture frames the list alone, not the Auction House beside it.
	ctx.subject(f)
	return f
end

Add("lists_window", "t_lists", function(ctx)
	ListsWindow(ctx, Fixtures.ShoppingLists)
end)

Add("lists_unresolved", "t_lists_unresolved", function(ctx)
	ListsWindow(ctx, Fixtures.ShoppingListsUnresolved)
end)

Add("lists_long_texts", "t_lists_long", function(ctx)
	ListsWindow(ctx, Fixtures.ShoppingListsLong)
end)

Add("lists_narrow", "t_lists_narrow", function(ctx)
	local f = ListsWindow(ctx, Fixtures.ShoppingLists)
	-- The narrowest width the window allows (its minimum, 300 px): the action bar must still fit its buttons.
	if f then
		f:SetWidth(300)
	end
end)

--- The copper items of the search sample (Fixtures.SearchItemRecord) are answered as the client's catalogue answers a stored
--- item, and listed as known items, so the browse index and the search hold them. Teardown puts the real reads back.
local function CopperSearchSample(ctx)
	local Catalog = Agio.ItemCatalog
	if Catalog then
		for _, name in ipairs({ "Get", "Peek" }) do
			local real = Catalog[name]
			if type(real) == "function" then
				ctx.swap(Catalog, name, function(source)
					local info = Agio.ItemInfo
					local id = info and info.ToID and info.ToID(source) or nil
					local rec = id and Fixtures.SearchItemRecord(id) or nil
					if rec then
						return rec
					end
					return real(source)
				end)
			end
		end
	end
	local Engine = Agio.PriceEngine
	if Engine and type(Engine.GetKnownItemKeys) == "function" then
		local realKnown = Engine.GetKnownItemKeys
		ctx.swap(Engine, "GetKnownItemKeys", function()
			local keys = realKnown()
			local out = {}
			for i = 1, #keys do
				out[i] = keys[i]
			end
			local extra = Fixtures.SearchKeys()
			for i = 1, #extra do
				out[#out + 1] = extra[i]
			end
			return out
		end)
	end
end

-- The search of the shopping lists with the copper items: "lingote de cobre" ("copper ingot" outside Spanish) is typed, so
-- the suggestions list the bars the search finds ("Barra" is the client's word for "lingote", "bar" for "ingot") and the
-- counter shows the rows of the rest ("1–5 / 7").
Add("lists_search", "t_lists_search", function(ctx)
	local QB = Agio.UI and Agio.UI.QuickBuyList
	local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
	if not Need(ctx, "Agio_AH", QB and QB.WindowForTests and BI and BI.Get and Agio.ItemMatch) then
		return
	end
	local f = ListsWindow(ctx, function()
		Fixtures.ShoppingLists()
		CopperSearchSample(ctx)
		-- The browse index is built now with the copper items among the known ones (Teardown drops it).
		BI.Invalidate("qa")
		BI.Get()
	end)
	if not f then
		return
	end
	local win = QB.WindowForTests()
	local box = win and win.search
	if not box then
		ctx.notice("n_no_view")
		return
	end
	-- The text is typed: its change runs the window's search hook as a key press does (the hook ignores a change not typed).
	local function Typed(text)
		box:SetText(text)
		local onChanged = box.GetScript and box:GetScript("OnTextChanged")
		if onChanged then
			Agio.SafeCall("qa", "test.lists.search", onChanged, box, true)
		end
	end
	local lang = Agio.Strings and Agio.Strings.Lang and Agio.Strings.Lang() or "en"
	Typed(lang == "es" and "lingote de cobre" or "copper ingot")
	ctx.onClose(function()
		Typed("")
	end)
end)

-- A shopping list with an empty group: its group's header and text say it is empty (not a symbol). The list is the active one,
-- so the window shows it. The layout the window saves (its active list) goes to a copy of windowLayout, put back at Teardown.
Add("lists_empty_group", "t_lists_empty_group", function(ctx)
	local QB = Agio.UI and Agio.UI.QuickBuyList
	local listId = nil
	local f = ListsWindow(ctx, function()
		listId = Fixtures.ShoppingListsEmptyGroup()
	end)
	if not f then
		return
	end
	if not (listId and QB.SetActiveList) then
		ctx.notice("n_no_view")
		return
	end
	local layout = Agio.db and Agio.db.windowLayout
	if type(layout) == "table" then
		local copy = {}
		for k, v in pairs(layout) do
			copy[k] = v
		end
		ctx.swap(Agio.db, "windowLayout", copy)
	end
	QB.SetActiveList(listId)
end)

-- Buy list item menu with the price alert entry (#222), opened on the second sample row.
Add("lists_alert_menu", "t_lists_alert_menu", function(ctx)
	local QB = Agio.UI and Agio.UI.QuickBuyList
	local f = ListsWindow(ctx, Fixtures.ShoppingLists)
	if not f or not (QB and QB.WindowForTests) then
		return
	end
	local win = QB.WindowForTests()
	local row = win and win.rows and (win.rows[2] or win.rows[1])
	local more = row and row._more
	if not more then
		ctx.notice("n_no_view")
		return
	end
	more:Show()
	local click = more.GetScript and more:GetScript("OnClick")
	if click then
		Agio.SafeCall("qa", "test.lists.alert_menu", click, more)
	end
	ctx.onClose(function()
		if Agio.Theme and Agio.Theme.Menu and Agio.Theme.Menu.Hide then
			Agio.Theme.Menu.Hide()
		end
	end)
end)

-- Buy list price alert dialog (#222): an existing target price ready to edit or remove, or a refused price.
local function AlertDialogScene(ctx, typed)
	local QB = Agio.UI and Agio.UI.QuickBuyList
	local BL = Agio.MODULES and Agio.MODULES.BuyLists
	local f = ListsWindow(ctx, Fixtures.ShoppingLists)
	if not f or not (QB and QB.WindowForTests and BL) then
		return
	end
	local win = QB.WindowForTests()
	local row = win and win.rows and (win.rows[2] or win.rows[1]) --[[@as AgioQuickItemRow|nil]]
	local list = win and win.activeList
	local id = row and row._entry and row._entry.id
	if not (list and id) then
		ctx.notice("n_no_view")
		return
	end
	BL.SetItemAlert(list, id, 87500)
	local more = row and row._more
	if more then
		more:Show()
		local click = more.GetScript and more:GetScript("OnClick")
		if click then
			Agio.SafeCall("qa", "test.lists.alert_dialog.menu", click, more)
		end
		local Theme = Agio.Theme
		local menu = Theme and Theme.Menu and Theme.Menu.Active and Theme.Menu.Active()
		local rows = menu and menu._rows
		if rows then
			for i = 1, #rows do
				local r = rows[i]
				if r and r:IsShown() and r._item and r._item.icon == "bell" then
					local rClick = r.GetScript and r:GetScript("OnClick")
					if rClick then
						Agio.SafeCall("qa", "test.lists.alert_dialog.open", rClick, r)
					end
					break
				end
			end
		end
	end
	local dlg = Agio.Theme.Dialog.Active()
	-- A refused price: the player's text is saved, and the dialog opens again saying why.
	if dlg and dlg.input and typed then
		dlg.input:SetText(typed)
		dlg:Confirm()
		dlg = Agio.Theme.Dialog.Active()
	end
	if dlg and dlg.box then
		ctx.subject(dlg.box)
	end
	ctx.onClose(function()
		if Agio.Theme and Agio.Theme.Menu and Agio.Theme.Menu.Hide then
			Agio.Theme.Menu.Hide()
		end
		if Agio.Theme and Agio.Theme.Dialog and Agio.Theme.Dialog.CloseActive then
			Agio.Theme.Dialog.CloseActive()
		end
	end)
end

Add("lists_alert_dialog", "t_lists_alert_dialog", function(ctx)
	AlertDialogScene(ctx)
end)

Add("lists_alert_refused", "t_lists_alert_refused", function(ctx)
	AlertDialogScene(ctx, "1.500g")
end)

-- ---------------------------------------------------------------------------
-- Mail (Agio_Mail): the inbox reads the sample mails of Fixtures.Inbox.
-- ---------------------------------------------------------------------------

--- The sample data of the mail tests, through the addon's own stores and functions (throwaway, put back at Teardown): the
--- account alts and the favorites, hidden contacts and recents of the Contacts section, the Alts section's rules and sends,
--- the 7 day mail history (Agio.MODULES.MailHistory), and the client's inbox, bag and gold answers (Fixtures.Inbox). The
--- friends list and the guild roster are client reads: they are not faked here, so those contacts do not show.
local function MailSampleStores(ctx)
	local db = Agio.db
	local now = Fixtures.Now()
	if db then
		ctx.swap(db, "accountCharacters", Fixtures.AccountCharacters(now))
		local favorites, hidden, recents = Fixtures.ContactsState()
		ctx.swap(db, "mailFavorites", favorites)
		ctx.swap(db, "mailHiddenContacts", hidden)
		ctx.swap(db, "mailRecents", recents)
		ctx.swap(db, "mailFriendChars", {})
		ctx.swap(db, "mailAlts", nil)
		ctx.swap(db, "mailHistory", nil)
		ctx.swap(db, "mailAltBoxes", Fixtures.AltBoxes(now))
	end
	local Boxes = Agio.MODULES and Agio.MODULES.MailAltBoxes
	if Boxes and Boxes.SetClockForTests then
		Boxes.SetClockForTests(function()
			return now
		end)
		ctx.onRestored(function()
			Boxes.SetClockForTests(nil)
		end)
	end
	local Alts = Agio.MODULES and Agio.MODULES.MailAlts
	if Alts then
		Fixtures.SeedMailAlts(now)
	end
	local History = Agio.MODULES and Agio.MODULES.MailHistory
	if History and History.AddTake and History.Entries then
		History.SetClockForTests(function()
			return now
		end)
		ctx.onRestored(function()
			History.SetClockForTests(nil)
		end)
		local list = History.Entries(nil, true)
		local entries = Fixtures.HistoryEntries(now)
		for i = 1, #entries do
			local e = entries[i]
			History.AddTake(list, e.lid, e.meta, e.gold, e.items, e.at)
		end
	end
	local api = Agio.MODULES and Agio.MODULES.MailFSM and Agio.MODULES.MailFSM._api
	if api then
		local inbox = Fixtures.Inbox()
		for name, fn in pairs(inbox) do
			ctx.swap(api, name, fn)
		end
	end
end

Add("mail_inbox", "t_mail", function(ctx)
	local Mail = Agio.UI and Agio.UI.ToggleMail
	if not Need(ctx, "Agio_Mail", Mail) then
		return
	end
	-- The inbox answers the client's inbox functions with the sample mails (restored at teardown).
	MailSampleStores(ctx)
	ctx.open("AgioMailFrame", function()
		Agio.UI.ToggleMail()
	end)
end)

--- Shows the mail window on one of its sections ("send" = Envío masivo, "alts"), with the sample inbox of the
--- mail test. The section is put back at Teardown, as the accounting tabs are.
local function MailSection(ctx, sectionId)
	local Mail = Agio.UI and Agio.UI.ToggleMail
	if not Need(ctx, "Agio_Mail", Mail) then
		return
	end
	MailSampleStores(ctx)
	local win = ctx.open("AgioMailFrame", function()
		Agio.UI.ToggleMail()
	end)
	if not win then
		return
	end
	if type(win.SetSection) == "function" then
		local prior = win._activeSection
		win:SetSection(sectionId)
		if sectionId == "alts" and type(win.SelectAlt) == "function" then
			-- The prototype opens the Alts section on Lyssia (mail.js altSel), as a click on her in the list does.
			win.SelectAlt(Fixtures.MAIL_SELECTED_ALT)
		end
		ctx.onClose(function()
			if win.SetSection and prior and win._activeSection ~= prior then
				win:SetSection(prior)
			end
		end)
	else
		ctx.notice("n_no_view")
	end
	return win
end

Add("mail_bulk", "t_mail_bulk", function(ctx)
	MailSection(ctx, "send")
end)

Add("mail_contacts", "t_mail_contacts", function(ctx)
	-- The contacts are the picker of the Envío aside (the prototype's "Contactos" button pressed).
	local win = MailSection(ctx, "send")
	local toggle = Agio.UI.MailPanel and Agio.UI.MailPanel.ToggleContacts
	if win and type(toggle) == "function" then
		toggle()
		ctx.onClose(toggle)
	end
end)

Add("mail_alts", "t_mail_alts", function(ctx)
	MailSection(ctx, "alts")
end)

-- The mailbox holds 18 mails more than the inbox shows (50 is the most one page loads, so a refresh can bring them), and the client
-- allows a refresh now: the refresh icon at the right of the search box is lit, and its tooltip says how many are left. The
-- refresh state is the one the mail module reads (MailFSM.GetRefreshState); a module without it says so as a partial test.
Add("mail_refresh", "t_mail_refresh", function(ctx)
	local Mail = Agio.UI and Agio.UI.ToggleMail
	local FSM = Agio.MODULES and Agio.MODULES.MailFSM
	if not Need(ctx, "Agio_Mail", Mail and FSM and FSM._api) then
		return
	end
	MailSampleStores(ctx)
	local api = FSM._api
	ctx.swap(api, "GetInboxNumItems", function()
		return Fixtures.InboxCounts(18)
	end)
	ctx.swap(api, "CanCheckInbox", function()
		return true, 0
	end)
	local win = ctx.open("AgioMailFrame", function()
		Agio.UI.ToggleMail()
	end)
	if win and not FSM.GetRefreshState then
		ctx.notice("n_no_view")
	end
end)

-- ---------------------------------------------------------------------------
-- Minimap menu (Agio core): the menu the minimap button opens. Each capture takes it in Spanish and in English (Capture plan).
-- ---------------------------------------------------------------------------

Add("minimap_menu", "t_minimap_menu", function(ctx)
	local MM = Agio.UI and Agio.UI.MinimapMenu
	if not Need(ctx, "Agio", MM and MM.Open) then
		return
	end
	-- Agio Sync is present: the menu shows its Sync-gated entries (Ver subasta, Arbitraje).
	SampleStores(ctx)
	local button = _G.AgioMinimapButton
	if not button then
		ctx.notice("n_no_view")
		return
	end
	local menu = ctx.open("AgioMinimapMenu", function()
		MM.Open(button)
		return _G.AgioMinimapMenu
	end)
	if not menu then
		return
	end
	-- The capture frames the menu alone, as the toasts and the modal do.
	ctx.subject(menu)
	ctx.onClose(function()
		MM.Hide("hidden")
	end)
end)

-- ---------------------------------------------------------------------------
-- Accounting (Agio_Accounting): the accounting window, with the sample store or an empty one.
-- ---------------------------------------------------------------------------

--- Shows the accounting window (the Dashboard with its accounting tabs); a notice when the accounting module is not loaded.
local function DashboardWindow(ctx)
	local Dashboard = Agio.UI and Agio.UI.DashboardFrame
	local present = Agio.Modules ~= nil and Agio.Modules.Has("accounting") and Dashboard ~= nil and Dashboard.BuildForTests ~= nil
	if not Need(ctx, "Agio_Accounting", present) then
		return nil
	end
	return ctx.open("AgioDashboardFrame", function()
		local f = Dashboard.BuildForTests()
		if f and not f:IsShown() then
			f:Show()
		end
		return f
	end)
end

--- Selects the accounting tab with the key (summary, moves, items, farm) and puts the previous section back at Teardown.
local function DashboardTab(ctx, win, key)
	if not win then
		return false
	end
	local prior = win._activeSection
	if type(win.SetSection) == "function" then
		win:SetSection(key)
	else
		local found = FindFrames(win, function(f)
			return f._key == key and HasClick(f)
		end)
		if not found[1] then
			return false
		end
		Click(found[1])
	end
	-- Restore the section before the real stores are back: a tab refresh reads the store it was shown with.
	ctx.onClose(function()
		if win.SetSection and prior and win._activeSection ~= prior then
			win:SetSection(prior)
		end
	end)
	return true
end

--- The sample stores of the accounting sections: the movements, the characters they name and, with the farm addon, its
--- sessions (the navigation counts them).
local function AccountingSampleStores(ctx)
	ctx.swap(Agio.db, "accounting", nil)
	ctx.swap(Agio.db, "accountCharacters", Fixtures.AccountCharacters(Fixtures.Now(), true))
	Fixtures.Accounting()
	if Agio.FarmHistory and Agio.FarmHistory.Append then
		ctx.swap(_G, "AgioFarmDB", nil)
		Fixtures.FarmSessions()
	end
end

Add("accounting_data", "t_acc_data", function(ctx)
	if not Need(ctx, "Agio", Agio.db and Agio.Accounting) then
		return
	end
	AccountingSampleStores(ctx)
	DashboardWindow(ctx)
end)

Add("accounting_empty", "t_acc_empty", function(ctx)
	if not Need(ctx, "Agio", Agio.db and Agio.Accounting) then
		return
	end
	ctx.swap(Agio.db, "accounting", nil)
	DashboardWindow(ctx)
end)

Add("accounting_moves", "t_acc_moves", function(ctx)
	if not Need(ctx, "Agio", Agio.db and Agio.Accounting) then
		return
	end
	AccountingSampleStores(ctx)
	local win = DashboardWindow(ctx)
	if win then
		DashboardTab(ctx, win, "moves")
	end
end)

Add("accounting_byitem", "t_acc_byitem", function(ctx)
	if not Need(ctx, "Agio", Agio.db and Agio.Accounting) then
		return
	end
	AccountingSampleStores(ctx)
	local win = DashboardWindow(ctx)
	if win then
		DashboardTab(ctx, win, "items")
	end
end)

local function FarmDashboard(ctx)
	if not Need(ctx, "Agio_Farm", Agio.FarmHistory and Agio.FarmHistory.Append) then
		return nil
	end
	ctx.swap(_G, "AgioFarmDB", nil)
	if Agio.db then
		ctx.swap(Agio.db, "accounting", nil)
		ctx.swap(Agio.db, "accountCharacters", Fixtures.AccountCharacters(Fixtures.Now(), true))
		Fixtures.Accounting()
	end
	Fixtures.FarmSessions()
	local win = DashboardWindow(ctx)
	if win then
		DashboardTab(ctx, win, "farm")
	end
	return win
end

Add("accounting_farm", "t_acc_farm", function(ctx)
	FarmDashboard(ctx)
end)

Add("accounting_farm_open", "t_acc_farm_open", function(ctx)
	local win = FarmDashboard(ctx)
	if not win then
		return
	end
	local expandTip = Agio.Strings.T("dashboard_farm", "tip_expand")
	local collapseTip = Agio.Strings.T("dashboard_farm", "tip_collapse")
	local row = FindFrames(win, function(f)
		return f._sessionId ~= nil and HasClick(f)
	end)[1]
	if not row then
		ctx.notice("n_no_view")
		return
	end
	-- A session row is expanded by clicking it; leave it expanded for the capture and restore a collapsed row at Teardown.
	local wasOpen = row._marker ~= nil and row._marker._tooltip == collapseTip
	if not wasOpen then
		Click(row)
		ctx.onClose(function()
			local again = FindFrames(win, function(f)
				return f._sessionId == row._sessionId and HasClick(f)
			end)[1]
			if again and again._marker ~= nil and again._marker._tooltip == collapseTip then
				Click(again)
			elseif again and again._marker ~= nil and again._marker._tooltip == expandTip then
				-- Already collapsed again by a test switch: nothing to restore.
			end
		end)
	end
end)

-- ---------------------------------------------------------------------------
-- Professions (Agio_Professions, the profit advisor): the window on each of its four sections, with the prototype's recipes
-- of Sastrería (Core/ClientProfessions.lua) and a throwaway craft queue. Teardown puts the queue, the client's profession calls
-- and the advisor's caches and section back.
-- ---------------------------------------------------------------------------

-- The craft queue of the recipes and materials tests: one tela and one capa (the prototype's queue state, professions.js).
local PROF_QUEUE = { { "tela", 1 }, { "capa", 1 } }

--- The advisor's rows and output index are read again after a test (its recipes were the test's own), and the advisor's
--- session state (the search, the filter presets, the recipe scope, the selection) is forgotten.
local function ForgetProfessions()
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	if Model and type(Model.ForgetRows) == "function" then
		Model.ForgetRows()
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if CP and type(CP.ForgetOutputIndex) == "function" then
		CP.ForgetOutputIndex()
	end
	local Advisor = Agio.UI and Agio.UI.ProfitAdvisor
	if Advisor and type(Advisor.ForgetSession) == "function" then
		Advisor.ForgetSession()
	end
end

--- The sample data of the professions tests, each a throwaway swap that Teardown puts back: the sample stores (prices, items),
--- the prototype's profession calls, the bag counts of the Max action, the vendor prices of the materials, and the craft
--- queue (queue: the { prototype id, count } pairs the queue holds, nothing when nil) with no checked materials. prof is the
--- open profession (Sastrería when nil): the client answers the recipes of that profession.
local function ProfessionSampleStores(ctx, queue, prof)
	SampleStores(ctx)
	if not Agio.db then
		return
	end
	local Client = QA.ClientProfessions
	if Client and type(Client.Install) == "function" then
		Client.Install(ctx.swap, prof or "Sastrería")
	end
	local Inv = Agio.Inventory
	if Inv and type(Inv.GetCount) == "function" then
		local realCount = Inv.GetCount
		ctx.swap(Inv, "GetCount", function(itemKey, opts)
			local sample = Fixtures.SampleOf(itemKey)
			if sample then
				return Fixtures.ProfBagCount(sample), {}
			end
			return realCount(itemKey, opts)
		end)
	end
	local PriceEngine = Agio.PriceEngine
	if PriceEngine and type(PriceEngine.GetVendorInfo) == "function" then
		local realVendor = PriceEngine.GetVendorInfo
		ctx.swap(PriceEngine, "GetVendorInfo", function(itemKey)
			local sample = Fixtures.SampleOf(itemKey)
			if sample then
				return { sell = Fixtures.SellNpcOf(sample), buy = Fixtures.ProfVendorBuy(sample) }
			end
			return realVendor(itemKey)
		end)
	end
	-- The core registry's characters are the prototype's in every test (the alts with their skills, cooldowns and "Seguir"
	-- flags): a client event while the test's profession calls are in place never writes to the player's own record.
	ctx.swap(Agio.db, "accountCharacters", Fixtures.ProfessionCharacters(_G.time()))
	ctx.swap(Agio.db, "profQueue", {})
	ctx.swap(Agio.db, "profMatChecked", {})
	ctx.swap(Agio.db, "profBought", {})
	ctx.swap(Agio.db, "profRecipes", {})
	local CQ = Agio.CraftQueue
	for i = 1, #(queue or {}) do
		local rec = Fixtures.ProfessionRecipeOfProduct(queue[i][1])
		if rec and CQ then
			CQ.Add(rec.id, queue[i][2])
		end
	end
end

--- Sets a window's size for one test and puts the old size back when the test closes: the windows keep their frame between
--- tests, and a frame that is already built does not read a stored size again.
---@param ctx table
---@param frame table|nil the window frame (ctx.open returns it)
---@param w number
---@param h number
local function ResizeForTest(ctx, frame, w, h)
	if not (frame and frame.SetSize and frame.GetWidth) then
		return
	end
	local ow, oh = frame:GetWidth(), frame:GetHeight()
	frame:SetSize(w, h)
	ctx.onClose(function()
		frame:SetSize(ow, oh)
	end)
end

--- Opens the profit advisor on a section. The window's own section (the player's, when it was open) is put back at Teardown.
--- Returns the window, or nil with a notice when it is not built.
local function AdvisorOnSection(ctx, section)
	local Advisor = Agio.UI and Agio.UI.ProfitAdvisor
	local prior = Advisor and Advisor.GetActiveSection() or "recipes"
	-- The restore runs after the stores and the client are back (Teardown): the caches are forgotten first, then the section.
	ctx.onRestored(function()
		ForgetProfessions()
		if Advisor and Advisor.GetActiveSection() ~= prior then
			Advisor.ShowSection(prior)
		end
	end)
	local win = ctx.open("AgioProfitAdvisor", function()
		Advisor.Open()
		return _G["AgioProfitAdvisor"]
	end)
	if not win then
		ctx.notice("n_no_view")
		return nil
	end
	-- Always shown: the window may still hold the section the player had, and the recipes one is no default for every test.
	Advisor.ShowSection(section)
	return win
end

--- True when the advisor and its model are loaded; otherwise the test says which addon it needs.
local function ProfessionsReady(ctx)
	local Advisor = Agio.UI and Agio.UI.ProfitAdvisor
	return Need(ctx, "Agio_Professions", Advisor and Advisor.Open and Agio.MODULES and Agio.MODULES.AdvisorModel
		and Agio.MODULES.CraftProfit and Agio.CraftQueue)
end

Add("prof_recipes", "t_prof_recipes", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, PROF_QUEUE)
	AdvisorOnSection(ctx, "recipes")
end)

Add("prof_missing", "t_prof_missing", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, nil)
	AdvisorOnSection(ctx, "missing")
end)

--- The bags of the Materials test hold one of each material, so the costs left to buy show (the bag count is capped here only:
--- the other tests read the bags as they are). Teardown puts the real Fixtures.ProfBagCount back.
local function CapBagsAtOne(ctx)
	local real = Fixtures.ProfBagCount
	ctx.swap(Fixtures, "ProfBagCount", function(sample)
		return math.min(real(sample), 1)
	end)
end

Add("prof_materials", "t_prof_materials", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, PROF_QUEUE)
	CapBagsAtOne(ctx)
	AdvisorOnSection(ctx, "materials")
end)

-- The floating Material list: the same queue with full bags of some materials, one of each of the others, and part of
-- what is missing bought and still in the mailbox. The window keeps the player's place.
local PROF_LIST_QUEUE = { { "tela", 40 }, { "capa", 6 }, { "bolsa_mageweave", 1 } }
Add("prof_matlist", "t_prof_matlist", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, PROF_LIST_QUEUE)
	ctx.onRestored(ForgetProfessions)
	local Model, CQ = Agio.MODULES.AdvisorModel, Agio.CraftQueue
	local rows = Model.GetQueueMaterials(CQ.GetQueue(), Model.PriceOptions(), nil).rows
	local missing = {}
	for i = 1, #rows do
		if rows[i].buy > 0 and rows[i].source ~= "Craft" then
			missing[#missing + 1] = rows[i]
		end
	end
	-- The last missing material is bought whole.
	local bought = missing[#missing]
	if bought then
		CQ.OnAuctionBought({ itemKey = "i:" .. tostring(bought.itemID), qty = bought.buy })
	end
	local win = ctx.open("AgioMaterialListFrame", function()
		return Agio.UI.MaterialList.Open()
	end)
	if not win then
		ctx.notice("n_no_view")
	end
end)

-- The game's general professions page is on screen: no profession is open, so the window asks to choose one.
Add("prof_overview", "t_prof_overview", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, nil)
	ctx.swap(Agio.UI.ProfitAdvisor, "InOverview", function() return true end)
	AdvisorOnSection(ctx, "recipes")
end)

Add("prof_alts", "t_prof_alts", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, nil)
	AdvisorOnSection(ctx, "alts")
end)

-- The Recipes section of Enchanting: the open profession is Encantamiento (its learned enchants are the QA sample recipes,
-- Fixtures.EnchantRecipeOf), the craft queue holds one of them, and the enchant target box shows a weapon with an enchant.
Add("prof_enchant", "t_prof_enchant", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, nil, "Encantamiento")
	local CQ, blade = Agio.CraftQueue, Fixtures.ByProto("hoja")
	local enchant = Fixtures.EnchantRecipeOf("crusader")
	if CQ and enchant then
		CQ.Add(enchant.id, 1)
	end
	ctx.swap(CQ, "IsEnchantRecipe", function() return true end)
	ctx.swap(CQ, "IsEnchantTargetValid", function() return true end)
	ctx.swap(CQ, "GetEnchantTarget", function()
		return { guid = "sample", itemID = blade.id, name = Fixtures.NameOf(blade), quality = blade.quality,
			icon = Agio.Client.GetItemIconByID(blade.id), hasEnchant = true, currentEnchant = Agio.Strings.Lang() == "es" and "Golpe" or "Striking" }
	end)
	AdvisorOnSection(ctx, "recipes")
end)

-- The Recipes section with a queue that makes several crafts: the queue holds three tela and the bags hold three runecloth, so
-- Craft all reads "Fabricar todos (3)" (prof_recipes queues one of each and makes one craft). The bags are not capped here.
local PROF_CRAFT_QUEUE = { { "tela", 3 } }
Add("prof_craft_all", "t_prof_craft_all", function(ctx)
	if not ProfessionsReady(ctx) then
		return
	end
	ProfessionSampleStores(ctx, PROF_CRAFT_QUEUE)
	AdvisorOnSection(ctx, "recipes")
end)

-- ---------------------------------------------------------------------------
-- Farm widget (Agio_Farm): the widget in its idle state (a live session needs the client's loot events).
-- ---------------------------------------------------------------------------

-- The farm widget remembers its layout under windowLayout.farmWidget; these tests swap a copy so opening or switching mode
-- never writes the player's saved layout, and put the runtime mode back after the capture.
local function SwapFarmWidgetLayout(ctx)
	local db = Agio.db
	if not db then
		return nil
	end
	if type(db.windowLayout) ~= "table" then
		ctx.swap(db, "windowLayout", {})
	end
	local layout = db.windowLayout
	local src = layout.farmWidget
	local copy = {}
	if type(src) == "table" then
		for k, v in pairs(src) do
			if k == "sizes" and type(v) == "table" then
				local sizes = {}
				for mode, size in pairs(v) do
					if type(size) == "table" then
						sizes[mode] = { w = size.w, h = size.h }
					end
				end
				copy.sizes = sizes
			else
				copy[k] = v
			end
		end
	end
	ctx.swap(layout, "farmWidget", copy)
	return src, layout, copy
end

local function FarmWidgetTest(ctx, wanted, loot)
	local F = Agio.FarmWidget
	if not Need(ctx, "Agio_Farm", F and F.Show and F.SetMode) then
		return
	end
	local state = type(F.StateForTests) == "function" and F.StateForTests() or {}
	local src = SwapFarmWidgetLayout(ctx)
	local savedMode = state.built and state.mode or (type(src) == "table" and src.mode) or "full"
	savedMode = savedMode == "compact" and "compact" or "full"
	if savedMode ~= wanted then
		ctx.onClose(function()
			if F.StateForTests and F.StateForTests().mode ~= savedMode then
				F.SetMode(savedMode)
			end
		end)
	end
	-- The mode is set before opening: a widget the player already had open is not reopened by ctx.open, and the test must
	-- still show the state asked for (full or compact).
	-- With loot (a snapshot of a running session), the widget reads that session instead of the idle one.
	if loot and Agio.FarmSession then
		ctx.swap(Agio.FarmSession, "GetSnapshot", function()
			return loot
		end)
	end
	F.SetMode(wanted)
	ctx.open("AgioFarmWidget", function()
		F.Show()
		return F.FrameForTests and F.FrameForTests() or nil
	end)
	if not loot then
		ctx.notice("n_farm_idle")
	end
end

Add("farm_widget", "t_farm", function(ctx)
	FarmWidgetTest(ctx, "full")
end)

Add("farm_widget_compact", "t_farm_compact", function(ctx)
	FarmWidgetTest(ctx, "compact")
end)

Add("farm_loot", "t_farm_loot", function(ctx)
	FarmWidgetTest(ctx, "full", Fixtures.FarmLootSnapshot())
end)

-- The compact widget of a running session: the gold, the gold per hour, the time and the items footer of the loot snapshot
-- (farm_widget_compact is the idle state, which has no session to show).
Add("farm_compact_loot", "t_farm_compact_loot", function(ctx)
	FarmWidgetTest(ctx, "compact", Fixtures.FarmLootSnapshot())
end)

-- ---------------------------------------------------------------------------
-- Item finder (Agio core): two items of the account, one held on several characters; the first row is open, so its lines
-- show which characters hold it and where (bags, bank, mail).
-- ---------------------------------------------------------------------------

Add("finder_several", "t_finder", function(ctx)
	local Finder = Agio.UI and Agio.UI.ItemFinder
	if not Need(ctx, "Agio", Finder and Finder.Show and Finder.ToggleExpanded) then
		return
	end
	-- The alts' stock is written to the inventory store: swapped first, so it is put back at Teardown (SampleStores swaps it too).
	ctx.swap(Agio.db, "inventory", nil)
	SampleStores(ctx)
	Fixtures.AltStock()
	-- The finder lists only the items whose names are stored: the sample items are stored in the test (their names are the
	-- fixture records, see SampleStores), so every one of them is listed.
	local Catalog = Agio.ItemCatalog
	if Catalog and type(Catalog.IsStored) == "function" then
		local realStored = Catalog.IsStored
		ctx.swap(Catalog, "IsStored", function(source)
			local id = tonumber(source)
			if id and Fixtures.SampleById(id) then
				return true
			end
			return realStored(source)
		end)
	end
	-- The window is sized for its rows (the stored size of the finder, restored after the test).
	local win = ctx.open("AgioItemFinderFrame", function()
		Finder.Show()
		return _G["AgioItemFinderFrame"]
	end)
	if not win then
		return
	end
	-- The height fits the rows of the search (restored after the test).
	ResizeForTest(ctx, win, 640, 400)
	-- The search box is the frame with a text-changed script (the finder clears it when it opens).
	local box = FindFrames(win, function(f)
		return f.GetScript ~= nil and f.SetText ~= nil and f:GetScript("OnTextChanged") ~= nil
	end)[1]
	if not box then
		ctx.notice("n_no_view")
		return
	end
	-- Several names at once, separated by ";": the finder answers for each one.
	box:SetText("iron;thorium")
	Agio.SafeCall("qa", "test.finder.query", box:GetScript("OnTextChanged"), box, false)
	local hierro = Fixtures.ByProto("hierro")
	if hierro then
		Finder.ToggleExpanded(hierro.id, 1)
	end
end)

-- ---------------------------------------------------------------------------
-- Deals (Agio_Deals): the arbitrage window with its rows, from the sample house prices (the Sync stand-in of SampleStores).
-- ---------------------------------------------------------------------------

--- The Deals window on its routes from the sample prices. openOwnHouse: the Auction House is open on the player's own house (the
--- house of the route's source), so the refresh of the list's prices is enabled.
local function DealsWindowTest(ctx, openOwnHouse)
	local W = Agio.UI and Agio.UI.DealsWindow
	if not Need(ctx, "Agio_Deals", W and W.Show and W.Hide) then
		return
	end
	SampleStores(ctx)
	if openOwnHouse then
		local AH = Agio.AH
		if AH and type(AH.GetOpenHouseKey) == "function" then
			local own = type(AH.PlayerHouseKey) == "function" and AH.PlayerHouseKey() or nil
			ctx.swap(AH, "GetOpenHouseKey", function()
				return own or "horde"
			end)
		end
	end
	-- The window opens on the section of its preference: the sample items are trade goods, so the test opens Components.
	local Config = Agio.Config
	if Config and type(Config.Get) == "function" then
		local realGet = Config.Get
		ctx.swap(Config, "Get", function(key)
			if key == "dealsOpenKind" then
				return "components"
			end
			-- Horde to Blackwater: the sample's Horda price is below its Blackwater price, so the rows make a profit.
			if key == "dealsOpenDirection" then
				return "own_to_neutral"
			end
			return realGet(key)
		end)
	end
	-- The two houses of the window (horde and neutral, with the alliance) answer from the sample prices (Fixtures.DealsQuote).
	local PE = Agio.PriceEngine
	if PE then
		ctx.swap(PE, "GetHousesAvailability", function()
			return { connected = true, houses = { horde = true, alliance = true, neutral = true }, stale = false }
		end)
		ctx.swap(PE, "GetHouseItemKeys", function(houseKey)
			return Fixtures.DealsKeys(houseKey)
		end)
		ctx.swap(PE, "GetHouseQuote", function(itemKey, houseKey)
			return Fixtures.DealsQuote(itemKey, houseKey)
		end)
	end
	-- The rows are built in slices on the client's timer, and the capture does not run that timer: without it the build runs
	-- at once (DealsModel, offline). The timer is put back right after the window opens.
	local timer = _G.C_Timer
	_G.C_Timer = nil
	local win = ctx.open("AgioDealsFrame", function()
		W.Show()
		return _G["AgioDealsFrame"]
	end)
	_G.C_Timer = timer
	-- The first row is selected (a click on a row selects it), so the aside shows its detail as the window does.
	local rows = win and FindFrames(win, function(f)
		return f._rowData ~= nil and HasClick(f) and (not f.IsShown or f:IsShown())
	end) or {}
	if rows[1] then
		Click(rows[1])
	end
end

Add("deals_rows", "t_deals", function(ctx)
	DealsWindowTest(ctx, false)
end)

Add("deals_refresh", "t_deals_refresh", function(ctx)
	DealsWindowTest(ctx, true)
end)

-- The Buy tab's "Más vendidos" with the neutral Auction House open: the house has sales data (the ranking is built at once,
-- the warm-up runs on the client's timer, which is off while it runs), and the tab shows that ranking.
Add("ah_top_sellers", "t_ah_top_sellers", function(ctx)
	local PE, MP = Agio.PriceEngine, Agio.MarketProvider
	if not Need(ctx, "Agio_AH", Agio.db and Agio.UI and Agio.UI.AHFrame and PE and PE.HasSalesData and PE.GetTopSellers) then
		return
	end
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	-- The neutral house is the open one; its items and sales per day are the sample's (Fixtures.NeutralSales), the other houses
	-- keep the client's answers.
	local AH = Agio.AH
	if AH and type(AH.GetOpenHouseKey) == "function" then
		ctx.swap(AH, "GetOpenHouseKey", function()
			return "neutral"
		end)
	end
	-- The prices of the neutral house are the sample's too, so the rows show their price as in the game.
	ctx.swap(PE, "GetHouseQuote", function(itemKey, houseKey)
		return Fixtures.DealsQuote(itemKey, houseKey)
	end)
	local sales = Fixtures.NeutralSales()
	-- The provider and the ranking's test seam are read by name (FieldOf): the type file does not declare these functions.
	local realIds, realSold = FieldOf(MP, "GetHouseItemIds"), FieldOf(MP, "GetHouseSalesPerDay")
	if realIds and realSold then
		ctx.swap(MP, "GetHouseItemIds", function(house)
			if house ~= "neutral" then
				return realIds(house)
			end
			local ids = {}
			for i = 1, #sales do
				ids[i] = sales[i].id
			end
			return ids
		end)
		ctx.swap(MP, "GetHouseSalesPerDay", function(house, id)
			if house ~= "neutral" then
				return realSold(house, id)
			end
			for i = 1, #sales do
				if sales[i].id == tonumber(id) then
					return sales[i].sold
				end
			end
			return nil
		end)
	end
	-- The ranking of the neutral house is built again from this sample (a ranking cached before belongs to the client's data).
	local function ResetRanking()
		local reset = FieldOf(PE, "ResetForTests")
		if type(reset) == "function" then
			reset()
		end
	end
	ResetRanking()
	ctx.onRestored(ResetRanking)
	-- The warm-up is finished before the window opens: the ranking, and the browse index that the Buy tab counts its catalogue from.
	local timer = _G.C_Timer
	_G.C_Timer = nil
	local hasSales = FieldOf(PE, "HasSalesData")
	local has = nil
	if type(hasSales) == "function" then
		has = hasSales(nil, "neutral")
	end
	local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
	if BI and type(BI.Get) == "function" then
		BI.Get()
	end
	_G.C_Timer = timer
	AHWindow(ctx)
	AHTab(ctx, ahWindow, "ah_tab_buy")
	local view = AHView("buy")
	if not view then
		ctx.notice("n_no_view")
		return
	end
	ctx.onRestored(function()
		view:SelectItemForTests(nil)
		view:Refresh()
	end)
	if has == true and type(view.SelectModeForTests) == "function" then
		view:SelectModeForTests("topsellers")
	end
	view:Refresh()
end)

-- ---------------------------------------------------------------------------
-- Welcome (Agio.Welcome): the nine steps of the first-run window, one per capture.
-- ---------------------------------------------------------------------------

for step = 1, 9 do
	local index = step
	Add("welcome_" .. index, "t_welcome_step", function(ctx)
		local W = Agio.Welcome
		if not Need(ctx, "Agio", W and W.Open) then
			return
		end
		if Agio.db then
			ctx.swap(Agio.db, "welcomeStatus", Agio.db.welcomeStatus)
		end
		local frame = ctx.open("AgioWelcomeFrame", function()
			W.Open("qa")
			if W.ForTests and type(W.ForTests.frame) == "function" then
				return W.ForTests.frame()
			end
			return _G["AgioWelcomeFrame"]
		end)
		if not (frame and W.IsShown()) then
			ctx.notice("n_no_view")
			return
		end
		if W.ForTests and type(W.ForTests.goTo) == "function" then
			W.ForTests.goTo(index)
		end
	end, { index })
end

-- About > Help (#262): the error report and the website, as their dialogs open. The report shows the prototype's three sample
-- errors (the client's own facts stay: versions, language, skin, modules); the website dialog shows the address selected.
-- ---------------------------------------------------------------------------

local REPORT_SAMPLE_ERRORS = {
	{ time = "24/12 14:31:07", message = "attempt to index a nil value (local 'row')",
		stack = "Interface\\AddOns\\Agio_AH\\UI\\SellView.lua:412: in function 'PaintOffers'\n"
			.. "Interface\\AddOns\\Agio\\Core\\Safe.lua:88: in function <Interface\\AddOns\\Agio\\Core\\Safe.lua:80>" },
	{ time = "24/12 14:12:40", message = "bad argument #1 to 'format' (number expected, got nil)",
		stack = "Interface\\AddOns\\Agio\\Core\\Money.lua:127: in function 'Format'\n"
			.. "Interface\\AddOns\\Agio_Accounting\\UI\\GoldChart.lua:64: in function 'Draw'" },
	{ time = "23/12 22:05:19", message = "attempt to call a nil value (method 'GetText')",
		stack = "Interface\\AddOns\\Agio_Mail\\UI\\MailView.lua:203: in function 'Refresh'" },
}

Add("about_report", "t_about_report", function(ctx)
	local Page = Agio.UI.ConfigPages and Agio.UI.ConfigPages.About
	if not Need(ctx, "Agio", Page and Page.ShowReport and Agio.UI.ConfigText and Agio.ErrorReport) then
		return
	end
	local dlg = ctx.open("AgioThemeDialog", function()
		local facts = Agio.ErrorReport.Collect({ imported = Agio.UI.ConfigText("cfg_rep_imported") })
		facts.errors = REPORT_SAMPLE_ERRORS
		facts.others = { "Auctionator", "Postal" }
		return Page.ShowReport(Agio.UI.ConfigText, facts)
	end)
	if not dlg then
		ctx.notice("n_no_view")
	end
end)

Add("about_web", "t_about_web", function(ctx)
	local Page = Agio.UI.ConfigPages and Agio.UI.ConfigPages.About
	if not Need(ctx, "Agio", Page and Page.ShowWebsite and Agio.UI.ConfigText) then
		return
	end
	local dlg = ctx.open("AgioThemeDialog", function()
		return Page.ShowWebsite(Agio.UI.ConfigText)
	end)
	if not dlg then
		ctx.notice("n_no_view")
	end
end)

-- ---------------------------------------------------------------------------
-- Toasts (core, Agio.Kit.Notify): one toast of each kind. Off in the configuration, the toast is not shown and the test says so.
-- ---------------------------------------------------------------------------

local function Toast(id, name, kind, textKey)
	Add(id, name, function(ctx)
		if not Need(ctx, "Agio", Agio.Kit and Agio.Kit.Notify) then
			return
		end
		if Agio.db and Agio.db.uiToastsEnabled == false then
			ctx.notice("n_toasts_off")
			return
		end
		-- The toasts of the earlier tests are dismissed first: a toast is shown at once only while fewer than three are on
		-- screen, and the frame must be this test's toast, not the oldest one still there (the one-step-behind captures).
		if type(Agio.Kit.ClearToasts) == "function" then
			Agio.Kit.ClearToasts()
		end
		Agio.Kit.Notify(ctx.text(textKey), kind, 5)
		-- The capture frames the toast alone, not the whole screen.
		if type(Agio.Kit.GetVisibleToastFrame) == "function" then
			ctx.subject(Agio.Kit.GetVisibleToastFrame())
		end
	end)
end

Toast("toast_info", "t_toast_info", "info", "toast_info_text")
Toast("toast_success", "t_toast_success", "success", "toast_success_text")
Toast("toast_warn", "t_toast_warn", "warn", "toast_warn_text")
Toast("toast_error", "t_toast_error", "error", "toast_error_text")

-- `namespace`: where the text is registered (the refusals by default); `...` are the values of its placeholders.
local function RefusalToast(id, name, key, kind, namespace, ...)
	local values = { ... }
	Add(id, name, function(ctx)
		if not Need(ctx, "Agio", Agio.Kit and Agio.Kit.Notify and Agio.Strings and Agio.Strings.T) then
			return
		end
		if Agio.db and Agio.db.uiToastsEnabled == false then
			ctx.notice("n_toasts_off")
			return
		end
		if type(Agio.Kit.ClearToasts) == "function" then
			Agio.Kit.ClearToasts()
		end
		Agio.Kit.Notify(Agio.Strings.T(namespace or "ahnotice", key, unpack(values)), kind, 5)
		if type(Agio.Kit.GetVisibleToastFrame) == "function" then
			ctx.subject(Agio.Kit.GetVisibleToastFrame())
		end
	end)
end

RefusalToast("toast_post_blocked", "t_toast_post_blocked", "post_blocked", "error")
RefusalToast("toast_cancel_blocked", "t_toast_cancel_blocked", "cancel_blocked", "error")
RefusalToast("toast_stale_quote", "t_toast_stale_quote", "stale_quote", "warn")
RefusalToast("toast_row_unconfirmed", "t_toast_row_unconfirmed", "row_unconfirmed", "warn")
RefusalToast("toast_search_unanswered_one", "t_toast_search_unanswered_one", "search_unanswered_one", "warn", "ah")
RefusalToast("toast_search_unanswered_many", "t_toast_search_unanswered_many", "search_unanswered_many", "warn", "ah", 50)

-- The price alert toast (#222) as BuyAlerts words it: one item, or many found by one scan.
local function AlertToast(id, name, hits)
	Add(id, name, function(ctx)
		local Alerts = Agio.MODULES and Agio.MODULES.BuyAlerts
		if not Need(ctx, "Agio_AH", Alerts and Alerts.Notify and Agio.Kit and Agio.Kit.ClearToasts) then
			return
		end
		if Agio.db and Agio.db.uiToastsEnabled == false then
			ctx.notice("n_toasts_off")
			return
		end
		-- The item name comes from the sample catalogue, as in the lists.
		SampleStores(ctx)
		Agio.Kit.ClearToasts()
		Alerts.Notify(hits)
		if type(Agio.Kit.GetVisibleToastFrame) == "function" then
			ctx.subject(Agio.Kit.GetVisibleToastFrame())
		end
	end)
end

AlertToast("toast_price_alert", "t_toast_price_alert", { { id = 13446, found = 84000, target = 87500 } })
AlertToast("toast_price_alert_many", "t_toast_price_alert_many", {
	{ id = 13446, found = 84000, target = 87500 },
	{ id = 13444, found = 120000, target = 125000 },
	{ id = 14047, found = 900, target = 1000 },
})

-- ---------------------------------------------------------------------------
-- Configuration (Agio core): one test per sidebar page, opened by its stable key (ConfigWindow.SelectPage).
-- The keys are the ones the window lists; a page whose optional module is not installed is not listed, and its test says so.
-- ---------------------------------------------------------------------------

local CONFIG_PAGE_KEYS = {
	"ah", "tooltips", "mail", "prof", "accounting", "deals", "farm", "ui", "toasts", "data", "game", "about",
}

for i = 1, #CONFIG_PAGE_KEYS do
	local pageKey = CONFIG_PAGE_KEYS[i]
	Add("config_page_" .. (pageKey:gsub("%.", "_")), "t_config_page", function(ctx)
		if not Need(ctx, "Agio", Agio.UI and Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.SelectPage) then
			return
		end
		-- The Deals page is listed, and the Data page shows the price download, only while Agio Sync is present: their tests
		-- put the Sync stand-in in place first.
		if pageKey == "deals" or pageKey == "data" then
			SampleStores(ctx)
		end
		-- The window is opened by the tester when the player has it closed, so Teardown hides it again.
		ctx.open("AgioConfigFrame", function()
			Agio.UI.OpenConfig("qa")
		end)
		if not Agio.UI.ConfigWindow.SelectPage(pageKey, "qa") then
			ctx.notice("n_no_page", pageKey)
		end
	end, { pageKey })
end

-- The Ready-made lists section of the Auction House page (#260), over throwaway lists: the raid list and the healer list are
-- there, the tank list was deleted, and the others were never imported. The raid list and two roles, healer and tank, are ticked.
-- With `ask`, the button was pressed: the question names the two lists that are there.
local function ReadyListsScreen(ctx, ask)
	local CW = Agio.UI and Agio.UI.ConfigWindow
	local Prebuilt = Agio.PrebuiltLists
	if not Need(ctx, "Agio", Agio.db and Prebuilt and CW and CW.RevealZone) then
		return
	end
	if not Need(ctx, "Agio_AH", Agio.MODULES and Agio.MODULES.BuyLists) then
		return
	end
	ctx.swap(Agio.db, "shoppingLists", {})
	ctx.swap(Agio.db, "shoppingListPresets", {})
	Prebuilt.Import(Agio.db, { "raid_consumes", "dungeon_healer", "dungeon_tank" })
	if ask then
		-- Really change the present lists so the reset confirmation question has changes to warn about.
		local Model = Agio.MODULES.BuyLists
		Model.AddItem(Prebuilt.FindList(Agio.db, "raid_consumes"), 2592)
		Model.AddItem(Prebuilt.FindList(Agio.db, "dungeon_healer"), 2592)
	end
	Agio.MODULES.BuyLists.DeleteNode(Prebuilt.FindList(Agio.db, "dungeon_tank"))
	-- A window that shows the lists follows a load made while the scene is open: it reads the player's own lists at the end.
	ctx.onRestored(function()
		Agio.Events.Emit("AH_LISTS_CHANGED")
	end)
	ctx.open("AgioConfigFrame", function()
		Agio.UI.OpenConfig("qa")
	end)
	if not CW.SelectPage("ah", "qa") then
		ctx.notice("n_no_page", "ah")
		return
	end
	CW.RevealZone("ah", { section = "cfg_sec_ah_lists" })
	local frame = CW.GetFrame()
	-- The cards, the chips and the button carry a mark (ConfigAH.lua): a label is not unique in the window.
	local function Marked(mark)
		return FindFrames(frame, function(f)
			return f._readyLists == mark
		end)[1]
	end
	local function SetTicks(on)
		-- Click the dungeon roles first and the raid list last so the items panel shows the 23 raid items with their names and scroll bar.
		for _, key in ipairs({ "dungeon_healer", "dungeon_tank", "raid_consumes" }) do
			local control = Marked(key)
			local ticked = control and (control._active == true or (control.check ~= nil and control.check.mark:IsShown()))
			if control and ticked ~= on then
				Click(control)
			end
		end
	end
	SetTicks(true)
	-- A settings window that the player already had open stays open: no tick of the scene is left on it.
	ctx.onClose(function()
		SetTicks(false)
	end)
	if not ask then
		return
	end
	Click(Marked("load"))
	-- The question closes by its own Cancel, so nothing is loaded.
	ctx.onClose(function()
		local box = FindFrames(frame, function(f)
			return f._agioConfirmCancel == true
		end)[1]
		Click(box)
	end)
end

Add("config_ready_lists", "t_config_lists", function(ctx)
	ReadyListsScreen(ctx, false)
end)

Add("config_ready_lists_reset", "t_config_lists_reset", function(ctx)
	ReadyListsScreen(ctx, true)
end)

-- ---------------------------------------------------------------------------
-- Auction House offer scenes (#262, #221, #219, #241)
-- ---------------------------------------------------------------------------

local function FindPriceWarning(root)
	return FindFrames(root, function(f)
		return f._tex ~= nil and f._tipTitle ~= nil and f:IsShown() == true
	end)[1]
end

local function FindOrderButton(root)
	return FindFrames(root, function(f)
		return f._chev ~= nil and f._label ~= nil and f:IsShown() == true and f:GetScript("OnClick") ~= nil
	end)[1]
end

local function BaitOffersBuy(sample)
	local base = Fixtures.Offers(sample)
	local out = {}
	for i = 1, #base do
		local o = base[i]
		local copy = {}
		for k, v in pairs(o) do
			copy[k] = v
		end
		if i == 1 then
			copy.unitPrice = 3800
			copy.price = 3800
		end
		out[i] = copy
	end
	return out
end

local function BaitOffersSell(itemKey)
	local prices = { 3800, 12200, 12700, 13600, 14300 }
	local qtys = { 20, 5, 12, 400, 20 }
	local sellers = { 1, 1, 2, 3, 1 }
	local out = {}
	for i = 1, #prices do
		out[i] = {
			id = "qa_sell_bait_" .. tostring(i),
			itemID = itemKey.itemID,
			itemKey = itemKey,
			unitPrice = prices[i],
			price = prices[i],
			qty = qtys[i],
			ownerCount = sellers[i],
			isCommodity = true,
			hasBuyout = true,
		}
	end
	return out
end

local function BuyWithOffers(ctx, offers, withFlip, showTip)
	BuyOffersScreen(ctx, false)
	local view = AHView("buy")
	if not view then
		return
	end
	local sample = Fixtures.SELECTED
	local item = RowOf(view:GetBrowseItems(), sample.id) or Fixtures.Item(sample)
	item.isCommodity = true
	item.offers = offers
	view:SelectItemForTests(item)
	if withFlip then
		local offerRows = OfferRows(ahWindow)
		if offerRows[7] then
			Click(offerRows[7], "MiddleButton")
		elseif offerRows[2] then
			Click(offerRows[2], "MiddleButton")
		end
	end
	if showTip then
		local warn = FindPriceWarning(ahWindow)
		local onEnter = warn and warn:GetScript("OnEnter") or nil
		if onEnter then
			onEnter(warn)
		end
		ctx.onClose(function()
			if _G.GameTooltip and _G.GameTooltip.Hide then
				_G.GameTooltip:Hide()
			end
		end)
	end
end

Add("ah_sort_buy", "t_ah_sort_buy", function(ctx)
	BuyOffersScreen(ctx, false)
	local view = AHView("buy")
	if not view then
		return
	end
	local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah") or {}
	local oldOrder, oldDir = layout.itemOrder, layout.itemOrderDir
	view:SetItemOrderForTests("price")
	view:SetItemOrderForTests("price")
	local btn = FindOrderButton(view)
	Click(btn)
	ctx.onClose(function()
		if Agio.Theme and Agio.Theme.Menu and Agio.Theme.Menu.Hide then
			Agio.Theme.Menu.Hide()
		end
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { itemOrder = oldOrder, itemOrderDir = oldDir })
		end
	end)
end)

Add("ah_sort_sell", "t_ah_sort_sell", function(ctx)
	if not SetupSellTab(ctx) then
		return
	end
	local view = AHView("sell")
	local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah") or {}
	local oldOrder, oldDir = layout.sellOrder, layout.sellOrderDir
	local btn = FindOrderButton(view)
	Click(btn)
	local menu = Agio.Theme and Agio.Theme.Menu and Agio.Theme.Menu.Active and Agio.Theme.Menu.Active() or nil
	local function ClickMenuLabel(target)
		if not menu or not menu._rows then
			return
		end
		for i = 1, #menu._rows do
			local r = menu._rows[i]
			if r and r:IsShown() and r._label and r._label:GetText() == target then
				Click(r)
				return
			end
		end
	end
	local priceLabel = Agio.Strings.T("ahorder", "order_price")
	ClickMenuLabel(priceLabel)
	Click(btn)
	ClickMenuLabel(priceLabel)
	Click(btn)
	ctx.onClose(function()
		if Agio.Theme and Agio.Theme.Menu and Agio.Theme.Menu.Hide then
			Agio.Theme.Menu.Hide()
		end
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { sellOrder = oldOrder, sellOrderDir = oldDir })
		end
	end)
end)

Add("ah_buy_too_low", "t_ah_buy_too_low", function(ctx)
	BuyWithOffers(ctx, BaitOffersBuy(Fixtures.SELECTED), false, true)
end)

Add("ah_buy_too_low_flip", "t_ah_buy_too_low_flip", function(ctx)
	BuyWithOffers(ctx, BaitOffersBuy(Fixtures.SELECTED), true, false)
end)

local function SetupSellStepScene(ctx, unitCopper)
	if not SetupSellTab(ctx) then
		return nil
	end
	local view = AHView("sell")
	if not view then
		return nil
	end
	local sample = Fixtures.SELECTED
	local bags = view:GetBagItems()
	local target = nil
	for i = 1, #bags do
		if bags[i].id == sample.id then
			target = bags[i]
			break
		end
	end
	if not target then
		target = bags[1]
	end
	if not target then
		ctx.notice("n_no_view")
		return nil
	end
	local baitOffers = BaitOffersSell(target.itemKey or { itemID = target.id, itemLevel = 0, itemSuffix = 0 })
	local Query = Agio.AH and Agio.AH.Query
	if Query and Query.RememberOffers and target.itemKey then
		Query.RememberOffers(target.itemKey, baitOffers, true)
	end
	target.offers = baitOffers
	target.offersAwaited = nil
	view:SelectItemForTests(target)
	if unitCopper ~= nil and type(view.PriceBoxForTests) == "function" then
		local input = view:PriceBoxForTests()
		if input and type(input.SetCopper) == "function" then
			input:SetCopper(unitCopper)
		elseif input and input.gold and input.silver and input.copper then
			local g = math.floor(unitCopper / 10000)
			local s = math.floor((unitCopper % 10000) / 100)
			local c = unitCopper % 100
			input.gold:SetText(tostring(g))
			input.silver:SetText(tostring(s))
			input.copper:SetText(tostring(c))
			local onChange = input.copper.GetScript and input.copper:GetScript("OnTextChanged")
			if onChange then
				onChange(input.copper, true)
			end
		end
	end
	return view
end

Add("ah_sell_step", "t_ah_sell_step", function(ctx)
	if not SetupSellStepScene(ctx, nil) then
		return
	end
	local warn = FindPriceWarning(ahWindow)
	local onEnter = warn and warn:GetScript("OnEnter") or nil
	if onEnter then
		onEnter(warn)
	end
	ctx.onClose(function()
		if _G.GameTooltip and _G.GameTooltip.Hide then
			_G.GameTooltip:Hide()
		end
	end)
end)

Add("ah_sell_here_first", "t_ah_sell_here_first", function(ctx)
	SetupSellStepScene(ctx, 2000)
end)

Add("ah_sell_here_middle", "t_ah_sell_here_middle", function(ctx)
	SetupSellStepScene(ctx, 13000)
end)

Add("ah_sell_here_last", "t_ah_sell_here_last", function(ctx)
	SetupSellStepScene(ctx, 20000)
end)

Add("ah_sell_step_900", "t_ah_sell_step_900", function(ctx)
	if not SetupSellStepScene(ctx, nil) then
		return
	end
	SetupSellWidth(ctx, 900, 0.23)
end)

Add("ah_sell_step_large_text", "t_ah_sell_step_large_text", function(ctx)
	-- The scene first: its swaps keep a redraw of every window away from the player's stores. Then the largest text size,
	-- in the session's throwaway settings.
	if not SetupSellStepScene(ctx, nil) then
		return
	end
	ctx.swap(Agio.db, "uiFontOffset", 4)
	Agio.Theme.Text.Refresh()
	-- The texts are drawn again once the player's settings are back. A window fills the stores of a new profile as it draws,
	-- so this draw reads a throwaway copy of the saved data and the player's is left as it was.
	ctx.onRestored(function()
		local real = Agio.db
		Agio.db = QA.Prototype.Copy(real)
		Agio.SafeCall("qa", "test.redraw", Agio.Theme.Text.Refresh)
		Agio.db = real
	end)
end)

Add("ah_buy_refresh_busy", "t_ah_buy_refresh_busy", function(ctx)
	BuyOffersScreen(ctx, false)
	local view = AHView("buy")
	if not view then
		return
	end
	if Agio.AH and Agio.AH.Gate then
		ctx.swap(Agio.AH.Gate, "WaitReason", function()
			return "throttled"
		end)
	end
	view:SetRefreshBusyForTests(true)
	ctx.onClose(function()
		view:SetRefreshBusyForTests(false)
	end)
end)

local function BuySubtitleScene(ctx, itemId, infoTuple, tipLines, extraFields)
	BuyOffersScreen(ctx, false)
	local view = AHView("buy")
	if not view then
		return
	end
	local origGetItemInfo = Agio.Client.GetItemInfo
	local origHas = Agio.Client.Has
	local origTip = rawget(_G, "C_TooltipInfo")
	local origFmt = rawget(_G, "CONTAINER_SLOTS")
	ctx.swap(Agio.Client, "Has", function(name)
		if name == "GetItemInfo" then return true end
		return origHas(name)
	end)
	ctx.swap(Agio.Client, "GetItemInfo", function(id)
		if id == itemId then
			return unpack(infoTuple, 1, 14)
		end
		return origGetItemInfo(id)
	end)
	if tipLines then
		_G.CONTAINER_SLOTS = "%d Slot %s"
		_G.C_TooltipInfo = {
			GetItemByID = function(id)
				if id == itemId then return { lines = tipLines } end
				return origTip and origTip.GetItemByID and origTip.GetItemByID(id) or nil
			end,
		}
		ctx.onClose(function()
			_G.C_TooltipInfo = origTip
			_G.CONTAINER_SLOTS = origFmt
		end)
	end
	local item = {
		id = itemId,
		key = "i:" .. tostring(itemId),
		itemKey = { itemID = itemId, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
		name = infoTuple[1],
		quality = infoTuple[3],
		icon = infoTuple[10],
		maxStack = 1,
		isCommodity = false,
		offers = {
			{ id = "qa_sub_1", itemID = itemId, qty = 1, ownerCount = 2, price = 164600, unitPrice = 164600, isCommodity = false, hasBuyout = true },
			{ id = "qa_sub_2", itemID = itemId, qty = 1, ownerCount = 1, price = 172000, unitPrice = 172000, isCommodity = false, hasBuyout = true },
			{ id = "qa_sub_3", itemID = itemId, qty = 1, ownerCount = 4, price = 174400, unitPrice = 174400, isCommodity = false, hasBuyout = true },
		},
	}
	if extraFields then
		for k, v in pairs(extraFields) do
			item[k] = v
		end
	end
	view:SelectItemForTests(item)
end

Add("ah_buy_header_gear", "t_ah_buy_header_gear", function(ctx)
	BuySubtitleScene(ctx, 10776, { "Capa de seda de araña", "link", 3, 57, 52, "Armor", "Cloth", 1, "INVTYPE_CLOAK", 133768, 12000, 4, 1, 2 })
end)

Add("ah_buy_header_bag", "t_ah_buy_header_bag", function(ctx)
	BuySubtitleScene(
		ctx,
		900008,
		{ "Bolsa de tela lunar", "link", 1, 50, 0, "Container", "Bolsa", 1, "INVTYPE_BAG", 133658, 10000, 1, 0, 2 },
		{ { leftText = "Bolsa de tela lunar" }, { leftText = "14 Slot Bolsa" } },
		{ slots = 14 }
	)
end)

-- Disenchant window scenes (#203): invented sample data on throwaway stores only.
---@param extra table|nil more fields of the sample data (hidden, hiddenView, setsUnreadable, reason, openItem, session) and `edit`, a function that
--- changes the bag items
local function DisenchantScene(ctx, stateOverrides, withItems, withSession, extra)
	local win = Agio.UI and Agio.UI.DisenchantWindow
	if not Need(ctx, "Agio_Professions", win and Agio.DisenchantPlanner) then
		return
	end
	local origDescribe = Agio.Disenchant.Describe
	local origExpected = Agio.Disenchant.ExpectedMaterials
	local origIsDe = Agio.ItemCatalog.IsDisenchantable
	local origRef = Agio.PriceEngine.GetReference
	local DE_ITEM_1, DE_ITEM_2, DE_ITEM_3 = 900004, 10776, 900008
	ctx.swap(Agio.Disenchant, "Describe", function(id)
		if id == DE_ITEM_1 then
			return { state = "estimated", value = 68000, count = 0, skill = { required = 150, player = 225 } }
		elseif id == DE_ITEM_2 then
			return { state = "estimated", value = 61000, count = 0, skill = { required = 125, player = 225 } }
		elseif id == DE_ITEM_3 then
			return { state = "estimated", value = 14500, count = 0, skill = { required = 75, player = 225 } }
		end
		return origDescribe(id)
	end)
	ctx.swap(Agio.Disenchant, "ExpectedMaterials", function(id)
		if id == DE_ITEM_1 then
			return {
				{ material = 16203, chance = 0.75, min = 1, max = 2, price = 42000 },
				{ material = 16204, chance = 0.2, min = 2, max = 5, price = 5800 },
				{ material = 14344, chance = 0.046, min = 1, max = 1, price = 90000 },
				{ material = 20725, chance = 0.004, min = 1, max = 1, price = 150000 },
			}, "estimated"
		elseif id == DE_ITEM_2 then
			return { { material = 900002, chance = 1.0, min = 1, max = 1, price = 61000 } }, "estimated"
		elseif id == DE_ITEM_3 then
			return { { material = 16204, chance = 0.8, min = 2, max = 3, price = 5800 } }, "estimated"
		end
		return origExpected(id)
	end)
	ctx.swap(Agio.ItemCatalog, "IsDisenchantable", function(id)
		if id == DE_ITEM_1 or id == DE_ITEM_2 or id == DE_ITEM_3 then
			return true, nil, { quality = id == DE_ITEM_2 and 3 or 2, itemLevel = 45, classID = 4 }
		end
		return origIsDe(id)
	end)
	ctx.swap(Agio.PriceEngine, "GetReference", function(key, opts)
		if key == "i:" .. DE_ITEM_1 then return 31000 end
		if key == "i:" .. DE_ITEM_2 then return 42000 end
		if key == "i:" .. DE_ITEM_3 then return 9000 end
		if key == "i:16203" then return 42000 end
		if key == "i:16204" then return 5800 end
		if key == "i:14344" then return 90000 end
		if key == "i:20725" then return 150000 end
		if key == "i:16202" then return 14000 end
		return origRef(key, opts)
	end)
	local state = {
		hasEnchanting = true,
		skillRank = 225,
		inCombat = false,
		bagsFull = false,
		lootOpen = false,
		isCasting = false,
	}
	if type(stateOverrides) == "table" then
		for k, v in pairs(stateOverrides) do
			state[k] = v
		end
	end
	local bagItems = withItems and {
		{ bag = 0, slot = 1, itemID = DE_ITEM_1, itemGUID = "QA-GUID-1", link = "item:" .. DE_ITEM_1, name = Fixtures.ItemNameOf(DE_ITEM_1) or tostring(DE_ITEM_1), quality = 3, icon = 135033, stackCount = 1, isLocked = false },
		{ bag = 0, slot = 2, itemID = DE_ITEM_2, itemGUID = "QA-GUID-2", link = "item:" .. DE_ITEM_2, name = Fixtures.ItemNameOf(DE_ITEM_2) or tostring(DE_ITEM_2), quality = 3, icon = 133768, stackCount = 1, isLocked = false },
		{ bag = 0, slot = 3, itemID = DE_ITEM_3, itemGUID = "QA-GUID-3", link = "item:" .. DE_ITEM_3, name = Fixtures.ItemNameOf(DE_ITEM_3) or tostring(DE_ITEM_3), quality = 2, icon = 133633, stackCount = 1, isLocked = false },
	} or {}
	local sampleSession = extra and extra.session or withSession and { count = 2, materials = { [16203] = 2, [16204] = 3 } } or Agio.DisenchantPlanner.NewSession()
	local more = extra or {}
	if more.edit then
		more.edit(bagItems, { DE_ITEM_1, DE_ITEM_2, DE_ITEM_3 })
	end
	win.SetDataSource({
		bagItems = bagItems,
		state = state,
		equipmentSet = {},
		hidden = more.hidden or {},
		hiddenView = more.hiddenView,
		setsUnreadable = more.setsUnreadable,
		reason = more.reason,
		openItem = more.openItem,
		session = sampleSession,
	})
	Fixtures.SetMaterials(true)
	ctx.onClose(function()
		win.SetDataSource(nil)
		win.Close()
		Fixtures.SetMaterials(false)
	end)
	ctx.open("AgioDisenchantFrame", function()
		win.Open()
	end)
end

Add("disenchant_ready", "t_disenchant_ready", function(ctx) DisenchantScene(ctx, nil, true, false) end)
Add("disenchant_session", "t_disenchant_session", function(ctx) DisenchantScene(ctx, nil, true, true) end)
Add("disenchant_session_three", "t_disenchant_session_three", function(ctx)
	DisenchantScene(ctx, nil, true, true, { session = { count = 3, materials = { [16203] = 2, [16204] = 3, [14344] = 1 } } })
end)
Add("disenchant_session_long", "t_disenchant_session_long", function(ctx)
	DisenchantScene(ctx, nil, true, true, {
		session = { count = 9, materials = { [16203] = 2, [16204] = 3, [14344] = 1, [20725] = 1, [16202] = 4 } },
	})
end)
Add("disenchant_empty", "t_disenchant_empty", function(ctx) DisenchantScene(ctx, nil, false, false) end)
Add("disenchant_no_enchanting", "t_disenchant_no_enchanting", function(ctx) DisenchantScene(ctx, { hasEnchanting = false }, true, false) end)
Add("disenchant_low_skill", "t_disenchant_low_skill", function(ctx) DisenchantScene(ctx, { skillRank = 50 }, true, false) end)
Add("disenchant_skill_mixed", "t_disenchant_skill_mixed", function(ctx) DisenchantScene(ctx, { skillRank = 100 }, true, false) end)
-- A list longer than the window: 20 bag slots with the three sample items again and again.
local function LongList(items, ids)
	for slot = #items + 1, 20 do
		local copy = {}
		for k, v in pairs(items[(slot - 1) % #ids + 1]) do
			copy[k] = v
		end
		copy.slot, copy.itemGUID = slot, "QA-GUID-" .. slot
		items[slot] = copy
	end
end
Add("disenchant_scroll", "t_disenchant_scroll", function(ctx) DisenchantScene(ctx, nil, true, false, { edit = LongList }) end)
Add("disenchant_open", "t_disenchant_open", function(ctx) DisenchantScene(ctx, nil, true, true, { openItem = 1 }) end)
Add("disenchant_open_skill", "t_disenchant_open_skill", function(ctx)
	DisenchantScene(ctx, { skillRank = 100 }, true, false, { openItem = 2 })
end)
Add("disenchant_open_last", "t_disenchant_open_last", function(ctx)
	DisenchantScene(ctx, nil, true, false, { edit = function(items)
		-- Only the item with several materials.
		items[2], items[3] = nil, nil
		LongList(items, { 1 })
	end, openItem = 20 })
end)
Add("disenchant_left_out", "t_disenchant_left_out", function(ctx)
	DisenchantScene(ctx, nil, true, false, { edit = function(items) items[2].isBound = true end })
end)
Add("disenchant_some_hidden", "t_disenchant_some_hidden", function(ctx)
	DisenchantScene(ctx, nil, true, false, { hidden = { [900008] = true } })
end)
Add("disenchant_hidden", "t_disenchant_hidden", function(ctx)
	DisenchantScene(ctx, nil, true, false, { hidden = { [10776] = true, [900008] = true }, hiddenView = true })
end)
Add("disenchant_new_target", "t_disenchant_new_target", function(ctx) DisenchantScene(ctx, nil, true, false, { reason = "new_target" }) end)
Add("disenchant_uncertain", "t_disenchant_uncertain", function(ctx) DisenchantScene(ctx, nil, true, false, { reason = "target_uncertain" }) end)
Add("disenchant_sets_unreadable", "t_disenchant_sets_unreadable", function(ctx)
	DisenchantScene(ctx, nil, true, false, { setsUnreadable = true })
end)
Add("disenchant_bags_full", "t_disenchant_bags_full", function(ctx) DisenchantScene(ctx, { bagsFull = true }, true, false) end)
Add("disenchant_loot_open", "t_disenchant_loot_open", function(ctx) DisenchantScene(ctx, { lootOpen = true }, true, false) end)
Add("disenchant_casting", "t_disenchant_casting", function(ctx) DisenchantScene(ctx, { isCasting = true }, true, false) end)

-- ---------------------------------------------------------------------------
-- Market marks (#216, #215, #217, #224): throwaway swaps, never touches real stores.
-- ---------------------------------------------------------------------------

-- The side panel of the Auction House (#266): item, period, chart, marks, a block of rows and the three house prices. Its
-- figures are invented and swapped in the core for the test.
local SAMPLE_BEST_TIME = {
	hasDays = true, buyDay = 3, buyDayPct = -8, sellDay = 1, sellDayPct = 6,
	hasHours = true, buyBucket = 1, buyBucketPct = -5,
}
local SAMPLE_PANEL = {
	stats = { lowest = 9900, typical = 11500, salesPerDay = 198 },
	own = 4.2,
	best = SAMPLE_BEST_TIME,
	history = true,
}

local function SidePanelSample(ctx, sample, screen)
	local PE = Agio.PriceEngine
	if not Need(ctx, "Agio_AH", PE ~= nil) then
		return
	end
	ctx.swap(PE, "GetHouseStats", function()
		return sample.stats
	end)
	ctx.swap(PE, "GetDemand", function()
		return nil, nil
	end)
	ctx.swap(PE, "GetOwnSalesPerDay", function()
		return sample.own, sample.own and 12 or 0
	end)
	ctx.swap(PE, "GetBestTime", function()
		return sample.best or {}
	end)
	ctx.swap(PE, "HasPricebookHistory", function()
		return sample.history == true
	end)
	ctx.swap(PE, "IsHistoryAllItems", function()
		return false
	end)
	if sample.history ~= true then
		ctx.swap(PE, "GetSeries", function()
			return {}
		end)
	end
	if Agio.Sync then
		ctx.swap(Agio.Sync, "IsPresent", function()
			return true
		end)
	end
	-- The chart is drawn at once, so the capture holds it and the rows read with it.
	local timer = _G.C_Timer
	_G.C_Timer = nil
	ctx.swap(Agio.PriceDownload, "RangeDownloaded", function() return true end)
	if screen then
		screen(ctx)
	else
		BuyOffersScreen(ctx, false)
	end
	SideChartOnRange(ctx, "30D")
	_G.C_Timer = timer
end

local function SidePanel()
	local hooks = ahWindow and ahWindow._browseHooks
	return hooks and hooks.sideChart or nil
end

-- Hovers a frame of the side panel as the mouse would, and leaves it when the test closes.
local function Hover(ctx, frame)
	local enter = frame and frame:GetScript("OnEnter")
	if not enter then
		ctx.notice("n_no_view")
		return
	end
	enter(frame)
	ctx.onClose(function()
		local leave = frame:GetScript("OnLeave")
		if leave then
			leave(frame)
		end
	end)
end

Add("ah_panel_full", "t_ah_panel_full", function(ctx)
	SidePanelSample(ctx, SAMPLE_PANEL)
end)

Add("ah_panel_no_history", "t_ah_panel_no_history", function(ctx)
	SidePanelSample(ctx, {})
end)

Add("ah_panel_some_rows", "t_ah_panel_some_rows", function(ctx)
	SidePanelSample(ctx, {
		stats = { lowest = 9900 },
		own = 4.2,
		best = { hasHours = true, buyBucket = 1, buyBucketPct = -5 },
		history = true,
	})
end)

Add("ah_panel_browse", "t_ah_panel_browse", function(ctx)
	SidePanelSample(ctx, SAMPLE_PANEL, BrowseScreen)
end)

Add("ah_panel_neutral", "t_ah_panel_neutral", function(ctx)
	local SideChart = Agio.UI and Agio.UI.SideChartPanel
	if not Need(ctx, "Agio_AH", SideChart ~= nil) then
		return
	end
	ctx.swap(SideChart, "IsNeutralMode", function()
		return true
	end)
	SidePanelSample(ctx, SAMPLE_PANEL)
end)

Add("ah_panel_mark_tip", "t_ah_panel_mark_tip", function(ctx)
	SidePanelSample(ctx, SAMPLE_PANEL)
	local side = SidePanel()
	local marks = side and side:GetMarks()
	Hover(ctx, marks and marks[2] and marks[2].btn)
end)

Add("ah_panel_cheapest_tip", "t_ah_panel_cheapest_tip", function(ctx)
	SidePanelSample(ctx, SAMPLE_PANEL)
	local side = SidePanel()
	local rows = side and side:GetRows()
	Hover(ctx, rows and rows.cheapest.frame)
end)

-- The narrowest side panel with long prices: compact house rows instead of three cards. The text size is left to the player:
-- changing it here would redraw every window of the game.
Add("ah_panel_narrow", "t_ah_panel_narrow", function(ctx)
	local PE = Agio.PriceEngine
	if not Need(ctx, "Agio_AH", PE ~= nil) then
		return
	end
	SidePanelSample(ctx, SAMPLE_PANEL)
	-- After the sample stores, which answer the house prices too.
	local reading = { copper = 123456, ageSec = 7200 }
	ctx.swap(PE, "GetHousePrices", function()
		return { own = "horde", horde = reading, alliance = reading, neutral = reading }
	end)
	local side = SidePanel()
	if not side then
		ctx.notice("n_no_view")
		return
	end
	local width = side:GetWidth()
	ctx.onClose(function()
		side:SetWidth(width)
	end)
	side:SetWidth(210)
	side:Refresh()
end)

Add("ah_sniper_slow", "t_ah_sniper_slow", function(ctx)
	local PE = Agio.PriceEngine
	local Engine = Agio.MODULES and Agio.MODULES.SniperEngine
	if not Need(ctx, "Agio_AH", PE ~= nil and Engine ~= nil and Engine.GetGroups) then
		return
	end
	if AHWindow(ctx) == nil then
		return
	end
	local groups = Fixtures.SniperGroups()
	if #groups == 0 then
		groups = {
			{
				key = "i:14047", itemID = 14047, name = "Tela rúnica", quality = 1, icon = 132904,
				bestPctMarket = 66, bestUnitPrice = 7590, bestProfit = 1334,
				auctions = { { count = 20, buyout = 7590, pctMarket = 66, estProfit = 1334 } },
			},
			{
				key = "i:13464", itemID = 13464, name = "Sansam dorado", quality = 1, icon = 134207,
				bestPctMarket = 52, bestUnitPrice = 71600, bestProfit = 72800,
				auctions = { { count = 1, buyout = 71600, pctMarket = 52, estProfit = 72800 } },
			},
		}
	end
	ctx.swap(Engine, "GetGroups", function()
		return groups
	end)
	local slowId = groups[2] and groups[2].itemID or nil
	ctx.swap(PE, "GetDemand", function(k)
		if slowId and tostring(k):find(tostring(slowId), 1, true) then
			return 0.4, "provider"
		end
		return 12, "provider"
	end)
	SampleStores(ctx)
	BlockAuctionWrites(ctx)
	if not AHTab(ctx, ahWindow, "ah_tab_sniper") then
		return
	end
	local view = AHView("sniper")
	if view then
		ctx.onRestored(function()
			view:SelectItemForTests(nil)
			view:Refresh()
		end)
		view:Refresh()
	end
end)

local function DealsMarkScene(ctx, openHouse, salesPerDay, depCopper, depKnown)
	local W = Agio.UI and Agio.UI.DealsWindow
	if not Need(ctx, "Agio_Deals", W and W.Show and W.Hide) then
		return
	end
	SampleStores(ctx)
	local AH = Agio.AH
	if AH then
		if type(AH.GetOpenHouseKey) == "function" then
			ctx.swap(AH, "GetOpenHouseKey", function() return openHouse end)
		end
		if type(AH.GetOpenHouse) == "function" then
			ctx.swap(AH, "GetOpenHouse", function() return openHouse end)
		end
		if AH.Post and type(AH.Post.CalculateDeposit) == "function" then
			ctx.swap(AH.Post, "CalculateDeposit", function()
				return depCopper or 100, depKnown == true
			end)
		end
		if AH.Api and type(AH.Api.GetItemKeyInfo) == "function" then
			ctx.swap(AH.Api, "GetItemKeyInfo", function()
				return { isCommodity = depKnown == true }
			end)
		end
	end
	local Config = Agio.Config
	if Config and type(Config.Get) == "function" then
		local realGet = Config.Get
		ctx.swap(Config, "Get", function(key)
			if key == "dealsOpenKind" then
				return "components"
			end
			if key == "dealsOpenDirection" then
				return "own_to_neutral"
			end
			return realGet(key)
		end)
	end
	local PE = Agio.PriceEngine
	if PE then
		ctx.swap(PE, "GetHousesAvailability", function()
			return { connected = true, houses = { horde = true, alliance = true, neutral = true }, stale = false }
		end)
		ctx.swap(PE, "GetHouseItemKeys", function(houseKey)
			local keys = Fixtures.DealsKeys(houseKey)
			if #keys > 0 then
				return keys
			end
			return { "i:13468" }
		end)
		ctx.swap(PE, "GetHouseQuote", function(itemKey, houseKey)
			local q = Fixtures.DealsQuote(itemKey, houseKey)
			if q then
				if salesPerDay ~= nil then
					local copy = {}
					for k, v in pairs(q) do
						copy[k] = v
					end
					copy.salesPerDay = salesPerDay
					return copy
				end
				return q
			end
			local now = (_G.time and _G.time()) or 1700000000
			local isNeutral = houseKey == "neutral"
			return {
				house = houseKey,
				lowest = isNeutral and 1016500 or 791300,
				lowestSource = "scan",
				lowestAt = now - 600,
				lowestAgeSec = 600,
				lowestAgeDays = 0,
				lowestStale = false,
				salesPerDay = salesPerDay or 6,
				activeListings = true,
			}
		end)
	end
	if Agio.ItemCatalog and type(Agio.ItemCatalog.Kind) == "function" then
		local realKind = Agio.ItemCatalog.Kind
		ctx.swap(Agio.ItemCatalog, "Kind", function(id)
			local k = realKind(id)
			if k then return k end
			return "components"
		end)
	end
	local timer = _G.C_Timer
	_G.C_Timer = nil
	local win = ctx.open("AgioDealsFrame", function()
		W.Show()
		return _G["AgioDealsFrame"]
	end)
	_G.C_Timer = timer
	local targetRow = nil
	if type(W.TourParts) == "function" then
		local parts = W.TourParts()
		local pool = parts and parts.rows
		if pool then
			for i = 1, #pool do
				local f = pool[i]
				if f and f._rowData ~= nil and HasClick(f) and (not f.IsShown or f:IsShown()) then
					targetRow = f
					break
				end
			end
		end
	end
	if not targetRow and win then
		local rows = FindFrames(win, function(f)
			return f._rowData ~= nil and HasClick(f) and (not f.IsShown or f:IsShown())
		end)
		targetRow = rows[1]
	end
	if targetRow then
		Click(targetRow)
	end
end

Add("deals_slow", "t_deals_slow", function(ctx)
	DealsMarkScene(ctx, "neutral", 0.35, 47500, true)
end)

Add("deals_deposit_known", "t_deals_deposit_known", function(ctx)
	DealsMarkScene(ctx, "neutral", 6, 47500, true)
end)

Add("deals_deposit_unknown", "t_deals_deposit_unknown", function(ctx)
	DealsMarkScene(ctx, "horde", 6, 47500, true)
end)

-- `ended` is the FULL_SCAN_FINISHED payload whose notice the scene shows, or nil. Agio knows the turn as spent unless `freeTurn`.
local function FullScanStateScene(ctx, mode, ended, freeTurn)
	local scanner = Agio.AuctionScanner
	local f = AHWindow(ctx)
	if not f or not Need(ctx, "Agio", scanner and scanner.SetOfferPageScanForTests) then
		return
	end
	local house = (Agio.AH and Agio.AH.GetOpenHouseKey and Agio.AH.GetOpenHouseKey()) or "horde"
	local savedOpen = Agio.AH and Agio.AH.GetOpenHouseKey
	if Agio.AH then
		Agio.AH.GetOpenHouseKey = function() return house end
	end
	if Agio.History365 and type(Agio.History365.EnsureDB) == "function" then
		local db = Agio.History365.EnsureDB()
		if type(db.meta) ~= "table" then
			db.meta = {}
		end
		ctx.swap(db.meta, "lastFullScanAt", freeTurn and 0 or (_G.time and _G.time() or 0) - 60)
	end
	scanner.SetOfferPageScanForTests(mode, house)
	if ended and Agio.Kit and type(Agio.Kit.Notify) == "function" and Agio.UI and Agio.UI.FullScanStatus then
		local msg, kind = Agio.UI.FullScanStatus.FinishNotice(ended)
		if msg then
			Agio.Kit.Notify(msg, kind)
		end
	end
	ctx.onClose(function()
		scanner.SetOfferPageScanForTests(false, house)
		if Agio.AH then
			Agio.AH.GetOpenHouseKey = savedOpen
		end
	end)
end

Add("fullscan_continue_closed", "t_fullscan_continue_closed", function(ctx)
	FullScanStateScene(ctx, "closed")
end)

Add("fullscan_continue_timeout", "t_fullscan_continue_timeout", function(ctx)
	FullScanStateScene(ctx, "timeout", { outcome = "timeout", offerPageScan = true }, true)
end)

Add("fullscan_closed_free_turn", "t_fullscan_closed_free_turn", function(ctx)
	FullScanStateScene(ctx, "closed", nil, true)
end)

Add("fullscan_continue_pages", "t_fullscan_continue_pages", function(ctx)
	FullScanStateScene(ctx, "pages", { outcome = "cancelled", pageScan = true, items = 300 })
end)

Add("fullscan_page_reading", "t_fullscan_page_reading", function(ctx)
	FullScanStateScene(ctx, "reading")
end)
