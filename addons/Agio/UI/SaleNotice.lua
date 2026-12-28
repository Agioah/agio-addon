-- The sale notice (#256): a toast when a sale is recorded. It names the item and the gold the seller receives after the AH cut,
-- the exact net of the sale mail (the accounting sends AH_SALE_RECORDED once per sale, when the sale's gold is taken from the
-- mailbox). A sale shows at once. Sales that arrive within WINDOW_SEC of the last one join the same notice: its toast changes
-- to the number of sales and the sum of their nets (taking thirty sale mails at once shows one notice, not thirty). The coin
-- shines once and the amount counts up to the exact total in 0.6 s. With the animations off (or QA, which shows the final
-- state) the exact total shows at once and nothing shines. Only the existing toast is used (Kit.Notify).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		sale_notice = { es = "Vendido: %s. Recibes %s.", en = "Sold: %s. You receive %s." },
		sale_notice_many = { es = "%d ventas · +%s", en = "%d sales · +%s" },
		sale_sold_live = { es = "Vendido en subasta: %s", en = "Sold at auction: %s" },
		sale_sold_live_many = { es = "%d subastas vendidas", en = "%d auctions sold" },
	})
end

---@class AgioSaleNotice
local SaleNotice = {}
Agio.UI.SaleNotice = SaleNotice

local COUNT_SEC = 0.6 -- the amount counts up to the total (ease-out)
local SHINE_SEC = 0.6 -- the coin's light band crosses the coin once
local WINDOW_SEC = 1.0 -- sales this close to the last one join its notice (the timer restarts with each sale)
local COIN = 14 -- the coin's size, at the toast's left edge
local COIN_LEFT = 8 -- the coin's offset from the toast's left edge
local TEXT_GAP = 6 -- between the coin and the text
local SHINE_W = 4 -- the light band's width
local SHINE_ALPHA = 0.85

---@class AgioSaleRecord
---@field name string the item of the first sale
---@field count integer the sales in the notice
---@field net integer the sum of their nets, in copper (the exact total)
---@field open boolean true while the window takes more sales
---@field toast table|nil the toast that shows it, once shown

-- The notice's text for a record with the amount it shows. The amount is the coloured formatter's (each coin letter in its
-- coin colour), as every money text of the addon; the toast's text takes the colour codes.
---@param record AgioSaleRecord
---@param copper integer
---@return string
local function TextOf(record, copper)
	local money = Agio.Money.Format(copper, false)
	if record.count > 1 then
		return Agio.Strings.T("ah", "sale_notice_many", record.count, money)
	end
	return Agio.Strings.T("ah", "sale_notice", record.name, money)
end

-- Ease-out: fast at first, settling on the total.
local function Settle(p)
	return 1 - (1 - p) * (1 - p)
end

---@class AgioSaleCoin: Frame
---@field _tex Texture the coin
---@field _shine Texture the light band that crosses the coin once

-- Builds the coin of a toast once: a frame (so the toast can hide it as a whole) with the coin and its light band.
---@param toast table
---@return AgioSaleCoin
local function EnsureCoin(toast)
	if toast._coin then
		return toast._coin
	end
	local coin = CreateFrame("Frame", nil, toast)
	---@cast coin AgioSaleCoin
	coin:SetSize(COIN, COIN)
	coin:EnableMouse(false)
	coin._tex = coin:CreateTexture(nil, "ARTWORK")
	coin._tex:SetAllPoints(coin)
	coin._shine = coin:CreateTexture(nil, "OVERLAY")
	coin._shine:SetSize(SHINE_W, COIN)
	Agio.Theme.Color(coin._shine, "text", 1, 1, 1, 0)
	coin._shine:Hide()
	toast._coin = coin
	return coin
end

-- Runs the notice's animation on the toast once it is on screen: the count up and the shine. The count reads the record at
-- each step, so sales that join while it counts move its target.
---@param toast table
---@param record AgioSaleRecord
local function Animate(toast, record)
	local coin = EnsureCoin(toast)
	Agio.Theme.Icons.Bind(coin._tex, "coin")
	coin:ClearAllPoints()
	coin:SetPoint("LEFT", toast, "LEFT", COIN_LEFT, 0)
	coin:Show()
	toast._msg:ClearAllPoints()
	toast._msg:SetPoint("LEFT", toast, "LEFT", COIN_LEFT + COIN + TEXT_GAP, 0)
	toast._msg:SetPoint("RIGHT", toast, "RIGHT", -12, 0)
	toast._msg:SetText(TextOf(record, 0))

	Agio.Motion.Progress(coin, SHINE_SEC, function(p)
		local shine = coin._shine
		if p >= 1 then
			shine:Hide()
			return
		end
		shine:ClearAllPoints()
		shine:SetPoint("CENTER", coin, "CENTER", -COIN / 2 + COIN * p, 0)
		shine:SetAlpha(SHINE_ALPHA * math.sin(math.pi * p))
		shine:Show()
	end)

	Agio.Motion.Progress(toast, COUNT_SEC, function(p)
		-- The last step writes the exact total (p = 1), never a rounded figure.
		local value = (p >= 1) and record.net or math.floor(record.net * Settle(p) + 0.5)
		toast._msg:SetText(TextOf(record, value))
	end)
end

-- The toast each open or shown record is on, so a sale that joins it can change its text. A toast that Kit reuses for another
-- notice is no longer its record's: the owner check stops that.
local owners = setmetatable({}, { __mode = "k" }) ---@type table<table, AgioSaleRecord>

-- Shows a record as one Kit toast: its amount counts up unless the animations are off. A record that gains sales before its
-- toast is on screen shows its latest count and sum.
---@param record AgioSaleRecord
local function Present(record)
	local animate = Agio.Motion.AnimationsEnabled()
	local opts = {
		onShown = function(toast)
			record.toast = toast
			owners[toast] = record
			if animate then
				Animate(toast, record)
			else
				toast._msg:SetText(TextOf(record, record.net))
			end
		end,
	}
	Agio.Kit.Notify(TextOf(record, animate and 0 or record.net), "success", nil, opts)
end

-- Changes the text of a record's toast to its current count and sum, when that toast still shows it.
---@param record AgioSaleRecord
local function Refresh(record)
	local toast = record.toast
	if toast and owners[toast] == record and toast:IsShown() then
		toast._msg:SetText(TextOf(record, record.net))
	end
end

-- The sale's name and exact net as the notice takes them; nil when the sale has no gold to show.
---@param sale any
---@return string|nil name, integer|nil net
local function Parts(sale)
	if type(sale) ~= "table" or type(sale.net) ~= "number" or sale.net <= 0 then
		return nil, nil
	end
	local name = (type(sale.name) == "string" and sale.name ~= "") and sale.name or "?"
	return name, math.floor(sale.net + 0.5)
end

--- Shows the notice of one sale now: the item's name and the seller's exact net. Returns false for a sale with no gold.
---@param sale { name: string|nil, net: number }
---@return boolean shown
function SaleNotice.Show(sale)
	local name, net = Parts(sale)
	if not name or not net then
		return false
	end
	Present({ name = name, count = 1, net = net, open = false })
	return true
end

local open = nil ---@type AgioSaleRecord|nil the notice whose window is open
local token = 0 -- the window of the newest sale; an older timer does nothing

--- Adds a recorded sale. The first sale of a window shows its notice at once; the sales that follow within WINDOW_SEC of the
--- last one change that same notice to their number and the sum of their nets. Without the client's timer there is no window:
--- each sale is its own notice.
---@param sale { name: string|nil, net: number }
---@return boolean added false for a sale with no gold
function SaleNotice.Add(sale)
	local name, net = Parts(sale)
	if not name or not net then
		return false
	end
	local timer = _G.C_Timer
	local windowed = timer ~= nil and timer.After ~= nil
	if open and open.open then
		open.count = open.count + 1
		open.net = open.net + net
		Refresh(open)
	else
		local record = { name = name, count = 1, net = net, open = windowed }
		Present(record)
		if windowed then
			open = record
		end
	end
	if windowed and open then
		token = token + 1
		local mine = token
		local record = open
		timer.After(WINDOW_SEC, function()
			if mine == token then
				record.open = false
				open = nil
			end
		end)
	end
	return true
end

local function LiveTextOf(record)
	if record.count > 1 then
		return Agio.Strings.T("ah", "sale_sold_live_many", record.count)
	end
	return Agio.Strings.T("ah", "sale_sold_live", record.name)
end

local function AnimateCoinOnly(toast, record)
	local coin = EnsureCoin(toast)
	Agio.Theme.Icons.Bind(coin._tex, "coin")
	coin:ClearAllPoints()
	coin:SetPoint("LEFT", toast, "LEFT", COIN_LEFT, 0)
	coin:Show()
	toast._msg:ClearAllPoints()
	toast._msg:SetPoint("LEFT", toast, "LEFT", COIN_LEFT + COIN + TEXT_GAP, 0)
	toast._msg:SetPoint("RIGHT", toast, "RIGHT", -12, 0)
	toast._msg:SetText(LiveTextOf(record))

	Agio.Motion.Progress(coin, SHINE_SEC, function(p)
		local shine = coin._shine
		if p >= 1 then
			shine:Hide()
			return
		end
		shine:ClearAllPoints()
		shine:SetPoint("CENTER", coin, "CENTER", -COIN / 2 + COIN * p, 0)
		shine:SetAlpha(SHINE_ALPHA * math.sin(math.pi * p))
		shine:Show()
	end)
end

local function PresentLive(record)
	local animate = Agio.Motion.AnimationsEnabled()
	local opts = {
		onShown = function(toast)
			record.toast = toast
			owners[toast] = record
			if animate then
				AnimateCoinOnly(toast, record)
			else
				toast._msg:SetText(LiveTextOf(record))
			end
		end,
	}
	Agio.Kit.Notify(LiveTextOf(record), "success", nil, opts)
end

local function RefreshLive(record)
	local toast = record.toast
	if toast and owners[toast] == record and toast:IsShown() then
		toast._msg:SetText(LiveTextOf(record))
	end
end

local openLive = nil ---@type table|nil the live sale notice whose window is open
local liveToken = 0 -- the window of the newest live sale; an older timer does nothing

--- Adds a live auction sale notice (from ERR_AUCTION_SOLD_S, before the mail is collected).
--- Groups sales within WINDOW_SEC into one toast showing the count.
---@param sale { name: string }
---@return boolean added false when the sale has no valid item name
function SaleNotice.AddLive(sale)
	if type(sale) ~= "table" or type(sale.name) ~= "string" or sale.name == "" then
		return false
	end
	local timer = _G.C_Timer
	local windowed = timer ~= nil and timer.After ~= nil
	if openLive and openLive.open then
		openLive.count = openLive.count + 1
		RefreshLive(openLive)
	else
		local record = { name = sale.name, count = 1, open = windowed }
		PresentLive(record)
		if windowed then
			openLive = record
		end
	end
	if windowed and openLive then
		liveToken = liveToken + 1
		local mine = liveToken
		local record = openLive
		timer.After(WINDOW_SEC, function()
			if mine == liveToken then
				record.open = false
				openLive = nil
			end
		end)
	end
	return true
end

if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_SALE_RECORDED", function(sale)
		SaleNotice.Add(sale)
	end)
	Agio.Events.On("AH_AUCTION_SOLD", function(sale)
		SaleNotice.AddLive(sale)
	end)
end

return SaleNotice
