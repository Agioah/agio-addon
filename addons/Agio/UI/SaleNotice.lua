-- The sale notice (#256): a toast when a sale is recorded. It names the item and the gold the seller receives after the AH cut,
-- the exact net of the sale mail (the accounting sends AH_SALE_RECORDED once per sale, when the sale's gold is taken from the
-- mailbox). A sale shows at once. Sales that arrive within WINDOW_SEC of the last one join the same notice: its toast changes
-- to the number of sales and the sum of their nets, and the coin pops and bursts again (taking thirty sale mails at once shows
-- one notice, not thirty). The notice stays NOTICE_SEC on screen, with its width and place unchanged. Its coin pops, shines
-- twice, a gold light crosses the notice and six small coins burst out of it. The exact-gold notice's amount counts up to the
-- exact total. All progress is linear time; the curves are the ones written here (Motion.Out and Motion.Smooth). With the
-- animations off (or QA, which shows the final state) the exact total shows at once and nothing moves. Only the existing
-- toast is used (Kit.Notify).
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

local Out = Agio.Motion.Out
local Smooth = Agio.Motion.Smooth

local NOTICE_SEC = 5.5 -- the notice stays on screen this long
local COUNT_SEC = 1.2 -- the exact-gold amount counts up to the total (ease-out), ending exactly on it
local WINDOW_SEC = 1.0 -- sales this close to the last one join its notice (the timer restarts with each sale)
local COIN = 22 -- the coin's size, at the toast's left edge (it was 14)
local COIN_LEFT = 8 -- the coin's offset from the toast's left edge
local TEXT_GAP = 6 -- between the coin and the text
local POP_SEC = 0.4 -- the coin pops: POP_FROM -> POP_PEAK in the first 60 % (out), then -> 1 in the last 40 % (smooth)
local POP_FROM = 0.2
local POP_PEAK = 1.35
local SHINE_SEC = 0.6 -- one crossing of the light band over the coin
local SHINE_GAP = 0.5 -- the second crossing starts this long after the first one ends
local SHINE_W = 6 -- the light band's width
local SHINE_ALPHA = 0.85
local LIGHT_SEC = 1.0 -- the gold light over the notice: its alpha goes from LIGHT_ALPHA to 0 (out)
local LIGHT_ALPHA = 0.30
local BURST_SEC = 0.9 -- the six small coins travel out (out) to their offsets, scale 1 -> BURST_SCALE
local BURST_SCALE = 0.6
local BURST_FADE = 0.6 -- they stay opaque until this share of the burst, then fade out
local BURST_COIN = 10 -- each burst coin's size
local BURST_TO = { -- their offsets from the coin's centre, in px (x right, y up): fixed, no random
	{ -34, 20 },
	{ -18, 34 },
	{ 0, 42 },
	{ 18, 36 },
	{ 36, 24 },
	{ 52, 12 },
}
-- The coin's effects run on one timeline: the whole first notice takes FX_SEC (its second shine ends there), and a joining
-- sale replays the pop and the burst only, which take BURST_SEC.
local FX_SEC = SHINE_SEC + SHINE_GAP + SHINE_SEC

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

---@class AgioSaleBody: Frame
---@field _tex Texture the coin
---@field _shine Texture the light band that crosses the coin

---@class AgioSaleBurst: Frame
---@field _tex Texture one small coin of the burst

---@class AgioSaleCoin: Frame
---@field _body AgioSaleBody the coin itself: it pops (scales) and holds the coin texture and the shine
---@field _bursts AgioSaleBurst[] the small coins that burst out of the coin's centre

-- Puts a frame at (x, y) px from the centre of `anchor`, with scale s: the offset is divided by the scale, as SaleMotion does,
-- so the frame stands where x, y say at any s.
---@param frame Frame
---@param anchor Frame
---@param x number
---@param y number
---@param s number
local function PlaceCentred(frame, anchor, x, y, s)
	frame:SetScale(s)
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", anchor, "CENTER", x / s, y / s)
end

-- Builds the coin of a toast once: a frame (so the toast can hide it as a whole) that is not scaled, with its body (the pop),
-- the six burst coins (children of the coin, so they hide with it) and the gold light over the notice (a texture of the toast,
-- below its text, which the coin's hide ends).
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

	local body = CreateFrame("Frame", nil, coin)
	---@cast body AgioSaleBody
	body:SetSize(COIN, COIN)
	body:SetPoint("CENTER", coin, "CENTER", 0, 0)
	body:EnableMouse(false)
	body._tex = body:CreateTexture(nil, "ARTWORK")
	body._tex:SetAllPoints(body)
	body._shine = body:CreateTexture(nil, "OVERLAY")
	body._shine:SetSize(SHINE_W, COIN)
	Agio.Theme.Color(body._shine, "text", 1, 1, 1, 1)
	body._shine:Hide()
	coin._body = body

	coin._bursts = {}
	for i = 1, #BURST_TO do
		local piece = CreateFrame("Frame", nil, coin)
		---@cast piece AgioSaleBurst
		piece:SetSize(BURST_COIN, BURST_COIN)
		piece:EnableMouse(false)
		piece._tex = piece:CreateTexture(nil, "ARTWORK")
		piece._tex:SetAllPoints(piece)
		Agio.Theme.Icons.Bind(piece._tex, "coin")
		piece:Hide()
		coin._bursts[i] = piece
	end

	local light = toast:CreateTexture(nil, "BORDER")
	light:SetAllPoints(toast)
	Agio.UI.SaleMotion.PaintGold(light)
	if light.SetBlendMode then
		light:SetBlendMode("ADD")
	end
	light:Hide()
	toast._light = light

	toast._coin = coin
	return coin
end

-- Shows the coin at the toast's left edge and the text after it (the notice's place and width do not change).
---@param toast table
---@param text string
local function ShowCoin(toast, text)
	local coin = EnsureCoin(toast)
	Agio.Theme.Icons.Bind(coin._body._tex, "coin")
	coin:ClearAllPoints()
	coin:SetPoint("LEFT", toast, "LEFT", COIN_LEFT, 0)
	coin:Show()
	toast._msg:ClearAllPoints()
	toast._msg:SetPoint("LEFT", toast, "LEFT", COIN_LEFT + COIN + TEXT_GAP, 0)
	toast._msg:SetPoint("RIGHT", toast, "RIGHT", -12, 0)
	toast._msg:SetText(text)
end

-- The coin's scale at t seconds into the timeline: POP_FROM -> POP_PEAK (out, first 60 %), then -> 1 (smooth, last 40 %).
---@param t number
---@return number
local function PopScaleAt(t)
	if t >= POP_SEC then
		return 1
	end
	local u = t / POP_SEC
	if u < 0.6 then
		return POP_FROM + (POP_PEAK - POP_FROM) * Out(u / 0.6)
	end
	return POP_PEAK + (1 - POP_PEAK) * Smooth((u - 0.6) / 0.4)
end

-- The light band crosses the coin twice, left to right, and is hidden between and after the crossings.
---@param coin AgioSaleCoin
---@param t number
local function ShineAt(coin, t)
	local shine = coin._body._shine
	local u = nil
	if t < SHINE_SEC then
		u = t / SHINE_SEC
	elseif t >= SHINE_SEC + SHINE_GAP and t < 2 * SHINE_SEC + SHINE_GAP then
		u = (t - SHINE_SEC - SHINE_GAP) / SHINE_SEC
	end
	if not u then
		shine:Hide()
		return
	end
	shine:ClearAllPoints()
	shine:SetPoint("CENTER", coin._body, "CENTER", -COIN / 2 + COIN * u, 0)
	shine:SetAlpha(SHINE_ALPHA * (1 - math.abs(2 * u - 1)))
	shine:Show()
end

-- The gold light over the whole notice: alpha LIGHT_ALPHA -> 0 with out() over LIGHT_SEC.
---@param toast table
---@param t number
local function LightAt(toast, t)
	local light = toast._light
	if t >= LIGHT_SEC then
		light:Hide()
		return
	end
	light:SetAlpha(LIGHT_ALPHA * (1 - Out(t / LIGHT_SEC)))
	light:Show()
end

-- The six small coins leave the coin's centre: travel out(u) to their offsets, scale 1 -> BURST_SCALE, opaque until BURST_FADE
-- of the burst, then fading out.
---@param coin AgioSaleCoin
---@param t number
local function BurstAt(coin, t)
	if t >= BURST_SEC then
		for i = 1, #coin._bursts do
			coin._bursts[i]:Hide()
		end
		return
	end
	local u = t / BURST_SEC
	local travel = Out(u)
	local s = 1 + (BURST_SCALE - 1) * u
	local alpha = 1
	if u >= BURST_FADE then
		alpha = 1 - (u - BURST_FADE) / (1 - BURST_FADE)
	end
	for i = 1, #BURST_TO do
		local piece = coin._bursts[i]
		PlaceCentred(piece, coin, BURST_TO[i][1] * travel, BURST_TO[i][2] * travel, s)
		piece:SetAlpha(alpha)
		piece:Show()
	end
end

-- Puts the coin's effects in their rest state: the coin at scale 1, no shine, no light and no burst. A new timeline starts
-- from it (a new run drops the old run's last call, so the rest state is set here).
---@param toast table
local function ResetFx(toast)
	local coin = toast._coin
	coin._body:SetScale(1)
	coin._body._shine:Hide()
	toast._light:Hide()
	for i = 1, #coin._bursts do
		coin._bursts[i]:Hide()
	end
end

-- Plays the coin's effects on one timeline, one run on the coin: the pop and the burst, and with `full` also the two shines and
-- the light over the notice. A joining sale plays the pop and the burst again only (full = false). The end of the run is the
-- final state (p = 1 is the timeline's end); hiding the coin, as Kit does when it reuses the toast, ends the run the same way.
---@param toast table
---@param full boolean
local function PlayCoinFx(toast, full)
	local coin = toast._coin
	local total = full and FX_SEC or BURST_SEC
	ResetFx(toast)
	Agio.Motion.Progress(coin, total, function(p)
		local t = p * total
		coin._body:SetScale(PopScaleAt(t))
		BurstAt(coin, t)
		if full then
			ShineAt(coin, t)
			LightAt(toast, t)
		end
	end, { linear = true })
end

-- The exact-gold notice's animation on the toast once it is on screen: the coin's effects and the count up. The count reads the
-- record at each step, so sales that join while it counts move its target.
---@param toast table
---@param record AgioSaleRecord
local function Animate(toast, record)
	ShowCoin(toast, TextOf(record, 0))
	PlayCoinFx(toast, true)
	Agio.Motion.Progress(toast, COUNT_SEC, function(p)
		-- The last step writes the exact total (p = 1), never a rounded figure.
		local value = (p >= 1) and record.net or math.floor(record.net * Out(p) + 0.5)
		toast._msg:SetText(TextOf(record, value))
	end, { linear = true })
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
	Agio.Kit.Notify(TextOf(record, animate and 0 or record.net), "success", NOTICE_SEC, opts)
end

-- Changes the text of a record's toast to its current count and sum, when that toast still shows it. A joining sale plays the
-- pop and the burst again.
---@param record AgioSaleRecord
local function Refresh(record)
	local toast = record.toast
	if toast and owners[toast] == record and toast:IsShown() then
		toast._msg:SetText(TextOf(record, record.net))
		if toast._coin then
			PlayCoinFx(toast, false)
		end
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

-- The live notice's animation: the coin's effects only (it has no amount to count).
---@param toast table
---@param record table
local function AnimateLive(toast, record)
	ShowCoin(toast, LiveTextOf(record))
	PlayCoinFx(toast, true)
end

local function PresentLive(record)
	local animate = Agio.Motion.AnimationsEnabled()
	local opts = {
		onShown = function(toast)
			record.toast = toast
			owners[toast] = record
			if animate then
				AnimateLive(toast, record)
			else
				toast._msg:SetText(LiveTextOf(record))
			end
		end,
	}
	Agio.Kit.Notify(LiveTextOf(record), "success", NOTICE_SEC, opts)
end

local function RefreshLive(record)
	local toast = record.toast
	if toast and owners[toast] == record and toast:IsShown() then
		toast._msg:SetText(LiveTextOf(record))
		if toast._coin then
			PlayCoinFx(toast, false)
		end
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
