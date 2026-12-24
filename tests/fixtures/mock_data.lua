-- Test-only fixture: deterministic synthetic data for offline unit tests.
-- This file lives under tests/fixtures and is never listed in a TOC, loaded by the game or deployed.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Mock = {}
Agio.MockData = Mock

Mock.playerCopper = 14823560

-- Deterministic 365-day series generator for offline/Phase 1 UI QA.
local function BuildSeries(basePrice, volatility, seed)
	local series = {}
	local state = seed
	local val = basePrice * 0.92
	local function NextRand()
		state = (state * 1664525 + 1013904223) % 4294967296
		return state / 4294967296
	end
	for day = 1, 365 do
		local wave = math.sin(day / 14) * volatility * 0.35 + (NextRand() - 0.49) * volatility * 0.55
		val = math.max(basePrice * 0.65, math.min(basePrice * 1.45, val * (1 + wave)))
		local mkt = math.floor(val + 0.5)
		local minB = math.floor(mkt * (0.91 + NextRand() * 0.08) + 0.5)
		local hist = math.floor((mkt + basePrice) * 0.5 + 0.5)
		series[day] = {
			dayOffset = 365 - day,
			minBuyout = minB,
			market = mkt,
			historical = hist,
		}
	end
	return series
end

Mock.items = {
	{
		id = 13468,
		key = "i:13468",
		name = "Black Lotus",
		category = "Hierbas",
		quality = 3,
		icon = "Interface\\Icons\\INV_Misc_Herb_BlackLotus",
		market = 1620000,
		historical = 1545000,
		avgCost = 1412000,
		lastSold = 1640000,
		vendor = 1000,
		bagQty = 14,
		favorite = true,
		offers = {
			{ id = 101, seller = "Kaelen Sombraviento", qty = 2, price = 1385000 },
			{ id = 102, seller = "Dorian Hierrogris", qty = 3, price = 1440000 },
			{ id = 103, seller = "Lyra Albaluz", qty = 4, price = 1492500 },
			{ id = 104, seller = "Varek Espinafuego", qty = 5, price = 1550000 },
			{ id = 105, seller = "Mira Piedraazul", qty = 6, price = 1640000 },
			{ id = 106, seller = "Theron Brisamar", qty = 8, price = 1720000 },
			{ id = 107, seller = "Orin Lanzaoscura", qty = 10, price = 2050000 },
		},
	},
	{
		id = 12360,
		key = "i:12360",
		name = "Arcanite Bar",
		category = "Metales",
		quality = 2,
		icon = "Interface\\Icons\\INV_Misc_StoneTablet_05",
		market = 685000,
		historical = 640000,
		avgCost = 595000,
		lastSold = 699000,
		vendor = 5000,
		bagQty = 22,
		favorite = true,
		offers = {
			{ id = 201, seller = "Bram Martillo", qty = 4, price = 589000 },
			{ id = 202, seller = "Sera Vientonorte", qty = 6, price = 615000 },
			{ id = 203, seller = "Nolan Cobregris", qty = 5, price = 642000 },
			{ id = 204, seller = "Vexia Sombracorta", qty = 10, price = 685000 },
			{ id = 205, seller = "Garrick Roblealto", qty = 12, price = 730000 },
			{ id = 206, seller = "Elara Solnaciente", qty = 8, price = 860000 },
		},
	},
	{
		id = 13444,
		key = "i:13444",
		name = "Major Mana Potion",
		category = "Alquimia",
		quality = 1,
		icon = "Interface\\Icons\\INV_Potion_76",
		market = 46500,
		historical = 44200,
		avgCost = 38100,
		lastSold = 48500,
		vendor = 1200,
		bagQty = 65,
		favorite = true,
		offers = {
			{ id = 301, seller = "Talia Hojaverde", qty = 15, price = 37200 },
			{ id = 302, seller = "Caleb Nubealba", qty = 20, price = 39800 },
			{ id = 303, seller = "Ronan Acero", qty = 25, price = 42500 },
			{ id = 304, seller = "Iris Aguaclara", qty = 40, price = 46500 },
			{ id = 305, seller = "Milo Floroscura", qty = 30, price = 51000 },
			{ id = 306, seller = "Kora Lunalta", qty = 50, price = 59900 },
		},
	},
	{
		id = 12811,
		key = "i:12811",
		name = "Righteous Orb",
		category = "Encantamiento",
		quality = 3,
		icon = "Interface\\Icons\\INV_Misc_Gem_Pearl_03",
		market = 495000,
		historical = 472000,
		avgCost = 430000,
		lastSold = 512000,
		vendor = 2500,
		bagQty = 9,
		favorite = false,
		offers = {
			{ id = 401, seller = "Alden Escudoluz", qty = 2, price = 420000 },
			{ id = 402, seller = "Faye Estrellaalba", qty = 3, price = 448000 },
			{ id = 403, seller = "Lucian Feviva", qty = 4, price = 475000 },
			{ id = 404, seller = "Maren Custodia", qty = 5, price = 515000 },
			{ id = 405, seller = "Gideon Santacruz", qty = 6, price = 610000 },
		},
	},
	{
		id = 2770,
		key = "i:2770",
		name = "Mena de Cobre",
		category = "Minería",
		quality = 1,
		icon = "Interface\\Icons\\INV_Ore_Copper_01",
		market = 3400,
		historical = 3100,
		avgCost = 2600,
		lastSold = 3550,
		vendor = 50,
		bagQty = 80,
		favorite = false,
		offers = {
			{ id = 501, seller = "Bram Martillo", qty = 20, price = 2800 },
			{ id = 502, seller = "Nolan Cobregris", qty = 40, price = 3150 },
			{ id = 503, seller = "Garrick Roblealto", qty = 60, price = 3500 },
			{ id = 504, seller = "Sera Vientonorte", qty = 80, price = 4400 },
		},
	},
	{
		id = 2840,
		key = "i:2840",
		name = "Barra de Cobre",
		category = "Minería",
		quality = 1,
		icon = "Interface\\Icons\\INV_Ingot_02",
		market = 4900,
		historical = 4600,
		avgCost = 3900,
		lastSold = 5100,
		vendor = 100,
		bagQty = 40,
		favorite = false,
		offers = {
			{ id = 601, seller = "Bram Martillo", qty = 20, price = 4100 },
			{ id = 602, seller = "Dorian Hierrogris", qty = 20, price = 4650 },
			{ id = 603, seller = "Lyra Albaluz", qty = 40, price = 5200 },
		},
	},
}

Mock.seriesById = {}
for i = 1, #Mock.items do
	local it = Mock.items[i]
	Mock.seriesById[it.id] = BuildSeries(it.market, 0.08, 100 + i * 73)
end

Mock.myAuctions = {
	{ id = 9001, itemId = 13468, name = "Black Lotus", quality = 3, qty = 3, unitPrice = 1492499, lowestPrice = 1385000, timeLeft = "21h", status = "undercut" },
	{ id = 9002, itemId = 12360, name = "Arcanite Bar", quality = 2, qty = 5, unitPrice = 589000, lowestPrice = 589000, timeLeft = "18h", status = "cheapest" },
	{ id = 9003, itemId = 13444, name = "Major Mana Potion", quality = 1, qty = 20, unitPrice = 37200, lowestPrice = 37200, timeLeft = "42h", status = "cheapest" },
	{ id = 9004, itemId = 12811, name = "Righteous Orb", quality = 3, qty = 2, unitPrice = 447999, lowestPrice = 420000, timeLeft = "9h", status = "undercut" },
}

Mock.defaultLists = {
	{ name = "Consumibles Raid", terms = { "Black Lotus", "Major Mana Potion" } },
	{ name = "Materiales Craft", terms = { "Arcanite Bar", "Righteous Orb", "Mena de Cobre" } },
}

Mock.dashPeriods = {
	["1D"]  = { accountGold = 38452000, sales = 3425000,   cut = 171250,   buys = 1410000,   chars = 4 },
	["7D"]  = { accountGold = 38452000, sales = 18640000,  cut = 932000,   buys = 8920000,   chars = 4 },
	["30D"] = { accountGold = 38452000, sales = 74200000,  cut = 3710000,  buys = 39150000,  chars = 4 },
	["90D"] = { accountGold = 38452000, sales = 214800000, cut = 10740000, buys = 118200000, chars = 4 },
}

Mock.feed = {
	{ kind = "sale", item = "Black Lotus x2", who = "Kaelen Sombraviento", cut = 164000, net = 3116000, ago = "Hace 4m" },
	{ kind = "buy",  item = "Arcanite Bar x4", who = "Bram Martillo", cut = 0, net = -2356000, ago = "Hace 19m" },
	{ kind = "sale", item = "Major Mana Potion x20", who = "Talia Hojaverde", cut = 48500, net = 921500, ago = "Hace 38m" },
	{ kind = "exp",  item = "Righteous Orb x1", who = "Casa de Subastas", cut = 0, net = -1500, ago = "Hace 1h" },
	{ kind = "sale", item = "Arcanite Bar x5", who = "Sera Vientonorte", cut = 175000, net = 3325000, ago = "Hace 2h" },
	{ kind = "can",  item = "Black Lotus x1", who = "Cancelada", cut = 0, net = -600, ago = "Hace 3h" },
	{ kind = "buy",  item = "Righteous Orb x3", who = "Alden Escudoluz", cut = 0, net = -1260000, ago = "Hace 5h" },
	{ kind = "sale", item = "Major Mana Potion x40", who = "Iris Aguaclara", cut = 96000, net = 1824000, ago = "Ayer" },
}

Mock.alts = {
	{ name = "Aurelio Valiente", class = "PALADIN", level = 60, role = "Banco", color = { 0.96, 0.55, 0.73 } },
	{ name = "Bram Martillo", class = "WARRIOR", level = 60, role = "Minería", color = { 0.78, 0.61, 0.43 } },
	{ name = "Serena Cruzada", class = "PRIEST", level = 60, role = "Alquimia", color = { 1.0, 1.0, 1.0 } },
	{ name = "Vexia Sombracorta", class = "ROGUE", level = 58, role = "Herboristería", color = { 1.0, 0.96, 0.41 } },
}

Mock.mailInbox = {
	{ id = 1, kind = "sale", subject = "Subasta exitosa: Black Lotus (2)", sender = "Casa de Subastas", item = "Oro", gold = 3116000, cut = 164000 },
	{ id = 2, kind = "sale", subject = "Subasta exitosa: Arcanite Bar (4)", sender = "Casa de Subastas", item = "Oro", gold = 2603000, cut = 137000 },
	{ id = 3, kind = "gold", subject = "Envío de oro", sender = "Bram Martillo", item = "Oro", gold = 1500000, cut = 0 },
	{ id = 4, kind = "sale", subject = "Subasta exitosa: Major Mana Potion (20)", sender = "Casa de Subastas", item = "Oro", gold = 883500, cut = 46500 },
	{ id = 5, kind = "exp",  subject = "Subasta expirada: Righteous Orb (1)", sender = "Casa de Subastas", item = "Righteous Orb", gold = 0, cut = 0 },
	{ id = 6, kind = "sale", subject = "Subasta exitosa: Righteous Orb (2)", sender = "Casa de Subastas", item = "Oro", gold = 940500, cut = 49500 },
	{ id = 7, kind = "exp",  subject = "Subasta expirada: Arcanite Bar (2)", sender = "Casa de Subastas", item = "Arcanite Bar x2", gold = 0, cut = 0 },
	{ id = 8, kind = "sale", subject = "Subasta exitosa: Black Lotus (1)", sender = "Casa de Subastas", item = "Oro", gold = 1539000, cut = 81000 },
}
Mock.mailTotalCount = 68

---@param itemId number
---@return table|nil
function Mock.GetItemById(itemId)
	for i = 1, #Mock.items do
		if Mock.items[i].id == itemId then
			return Mock.items[i]
		end
	end
	return nil
end

---@param itemId number
---@param range string
---@return table[]
function Mock.GetSeries(itemId, range)
	local all = Mock.seriesById[itemId] or Mock.seriesById[13468]
	local countMap = { ["1D"] = 12, ["7D"] = 7, ["30D"] = 30, ["90D"] = 90 }
	local want = countMap[range] or 30
	if range == "1D" then
		local last = all[#all]
		local out = {}
		for h = 1, 12 do
			local jitter = math.sin(h * 0.9) * 0.025 + ((h % 3) - 1) * 0.008
			out[h] = {
				label = string.format("%02d:00", (h - 1) * 2),
				minBuyout = math.floor(last.minBuyout * (1 + jitter) + 0.5),
				market = math.floor(last.market * (1 + jitter * 0.6) + 0.5),
				historical = last.historical,
			}
		end
		return out
	end
	local out = {}
	local startIdx = math.max(1, #all - want + 1)
	for i = startIdx, #all do
		local pt = all[i]
		out[#out + 1] = {
			label = "-" .. tostring(pt.dayOffset) .. "d",
			minBuyout = pt.minBuyout,
			market = pt.market,
			historical = pt.historical,
		}
	end
	return out
end
