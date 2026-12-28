-- Offline tests of the sale animations (#256): the posting flight and the entry's landing jump (SaleMotion, on Motion.Progress,
-- pooled copies; the jump is a Scale animation group built once per entry), the sale notice (SaleNotice: the sales within one
-- second make one toast, the exact net, the count up and the coin's shine), and the wiring of the accounting event, the Vender
-- posting and the "Mis Subastas" target. Loaded by tests/run.lua:
--   assert(loadfile("../tests/sale_motion.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Motion = Agio.Motion
	local Flight = Agio.UI.SaleMotion
	local Notice = Agio.UI.SaleNotice

	-- An animation of the fake client: its Set* calls are stored as _SetName, and a bare one has no Set* at all.
	local function NewAnim(kind, bare)
		if bare then
			return {}
		end
		local a = { _kind = kind }
		return setmetatable(a, {
			__index = function(_, k)
				if type(k) == "string" and k:match("^Set") then
					return function(self, ...)
						self["_" .. k] = { ... }
						return self
					end
				end
				return nil
			end,
		})
	end

	-- An animation group of the fake client: Play counts, CreateAnimation keeps the animations in order.
	local function NewGroup(bare)
		local g = { _played = 0, _anims = {} }
		g.Play = function(self)
			self._played = self._played + 1
		end
		g.CreateAnimation = function(self, kind)
			local a = NewAnim(kind, bare)
			self._anims[#self._anims + 1] = a
			return a
		end
		return g
	end

	-- A fake frame of the client: its place, its visibility, its scale and alpha are stored as the code sets them.
	-- _noAnim: the client has no animation group for it; _bareAnim: its scale animation has no Set* methods.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _visible = true, _scale = 1, _alpha = 1, _cx = 0, _cy = 0, _text = "", _tex = nil }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "IsVisible" then return function(s) return s._visible end end
				if k == "IsShown" then return function(s) return s._shown end end
				if k == "GetCenter" then return function(s) return s._cx, s._cy end end
				if k == "GetEffectiveScale" then return function() return 1 end end
				if k == "SetScale" then return function(s, v) s._scale = v end end
				if k == "GetScale" then return function(s) return s._scale end end
				if k == "SetAlpha" then return function(s, v) s._alpha = v end end
				if k == "SetPoint" then return function(s, _, _, _, x, y) s._px, s._py = x, y end end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then return function(s) s._shown = false end end
				if k == "SetTexture" then return function(s, v) s._tex = v end end
				if k == "SetText" then return function(s, v) s._text = tostring(v or "") end end
				if k == "GetText" then return function(s) return s._text end end
				if k == "CreateAnimationGroup" then
					return function(s)
						if s._noAnim then
							return nil
						end
						s._groups = (s._groups or 0) + 1
						s._lastGroup = NewGroup(s._bareAnim)
						return s._lastGroup
					end
				end
				if k == "CreateTexture" or k == "CreateFontString" then return function() return NewWidget("Texture") end end
				if k == "CreateFrame" then return function() return NewWidget("Frame") end end
				return function() end
			end,
		})
	end

	-- Runs fn with the fake client's frames and UIParent, the animations on or off, and restores everything afterwards.
	local function Scoped(on, fn)
		return function()
			local savedCreate, savedUI, savedDb = _G.CreateFrame, _G.UIParent, Agio.db
			local created = { n = 0 }
			_G.UIParent = NewWidget("Frame")
			_G.CreateFrame = function(kind)
				created.n = created.n + 1
				return NewWidget(kind)
			end
			Agio.db = { uiAnimationsEnabled = on }
			local ok, err = pcall(fn, created)
			_G.CreateFrame, _G.UIParent, Agio.db = savedCreate, savedUI, savedDb
			if not ok then
				error(err, 0)
			end
		end
	end

	-- A visible row icon box at (x, y) and a visible entry at (x, y).
	local function At(x, y)
		local f = NewWidget("Frame")
		f._cx, f._cy = x, y
		return f
	end

	Test("Sale flight: an accepted posting's icon flies to the entry, the entry jumps once, and the copy goes back to the pool", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry, entry end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight starts")
		AssertEq(Motion.IsProgressing(source), false, "the source itself does not move")
		AssertEq(#Flight.FlyingCopies(), 1, "one copy flies")
		Motion.TickForTests(0.2)
		AssertEq(#Flight.FlyingCopies(), 1, "it is still flying at 0.2 s")
		Motion.TickForTests(0.3)
		AssertEq(#Flight.FlyingCopies(), 0, "it has landed: no copy flies")
		AssertEq(entry._lastGroup._played, 1, "the entry jumps once on landing")
		local pooled = Flight.Pooled()
		AssertTrue(pooled >= 1, "the copy went back to the pool")
		AssertEq(Flight.Fly(source, "icon-path"), true, "a second flight starts after the first ended")
		AssertEq(Flight.Pooled(), pooled - 1, "the second flight takes the pooled copy")
	end))

	Test("Sale flight: the copy stands on the line at 0, 50, 80 and 100 % of the flight (the offset times the scale)", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry end)
		Flight.Fly(source, "icon-path")
		local copy = Flight.FlyingCopies()[1]
		-- Motion hands the flight its eased progress: the expected place is the straight line at that progress (smoothstep).
		local function Expected(t)
			local u = math.min(t / 0.45, 1)
			local p = 1 - (1 - u) ^ 3
			return p * p * (3 - 2 * p)
		end
		local function Check(t, label)
			local e = Expected(t)
			local gotX, gotY = copy._px * copy._scale, copy._py * copy._scale
			local wantX, wantY = 100 + 400 * e, 100 + 200 * e
			AssertTrue(math.abs(gotX - wantX) < 0.01 and math.abs(gotY - wantY) < 0.01,
				"at " .. label .. " the copy stands at " .. tostring(gotX) .. "," .. tostring(gotY) .. ", not " .. tostring(wantX) .. "," .. tostring(wantY))
		end
		Check(0, "0 %")
		Motion.TickForTests(0.225)
		Check(0.225, "50 %")
		Motion.TickForTests(0.135)
		Check(0.36, "80 %")
		Motion.TickForTests(0.0899)
		Check(0.4499, "100 %")
	end))

	Test("Sale flight: the landing jump is one Scale group per entry, built once and reused, centred on the frame", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry, entry end)
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.5)
		AssertEq(entry._groups, 1, "the group is built on the first landing")
		local group = entry._lastGroup
		AssertEq(group._played, 1, "played once")
		local up, down = group._anims[1], group._anims[2]
		AssertEq(up._kind, "Scale", "the first step is a Scale")
		AssertEq(down._kind, "Scale", "the second step is a Scale")
		AssertEq(up._SetScaleTo[1], 1.3, "grows to 1.3")
		AssertEq(down._SetScaleTo[1], 1, "back to 1")
		AssertEq(up._SetOrigin[1], "CENTER", "scaled around the centre")
		Flight.Fly(source, "icon-path")
		Motion.TickForTests(0.5)
		AssertEq(entry._groups, 1, "the second landing reuses the group")
		AssertEq(entry._lastGroup, group, "the same group")
		AssertEq(group._played, 2, "played again")
	end))

	Test("Sale flight: a bar fallback or a client without the scale API gets no jump and no error", Scoped(true, function()
		local source, bar = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return bar, nil end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight to the bar starts")
		Motion.TickForTests(0.5)
		AssertEq(bar._groups, nil, "the bar is not made to jump")
		local noAnim = At(500, 300)
		noAnim._noAnim = true
		Flight.SetTarget(function() return noAnim, noAnim end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight lands on a button without animation groups")
		Motion.TickForTests(0.5)
		AssertEq(noAnim._groups, nil, "no group, no jump, no error")
		local bare = At(500, 300)
		bare._bareAnim = true
		Flight.SetTarget(function() return bare, bare end)
		AssertEq(Flight.Fly(source, "icon-path"), true, "the flight lands on a button whose scale has no Set methods")
		Motion.TickForTests(0.5)
		AssertEq(bare._lastGroup._played, 0, "the group is not played without a scale step")
	end))

	Test("Sale flight: an entry that is not on screen takes no flight and no jump", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		entry._visible = false
		Flight.SetTarget(function() return entry, entry end)
		AssertEq(Flight.Fly(source, "icon-path"), false, "no flight to a hidden entry")
		AssertEq(entry._groups, nil, "no jump on a hidden entry")
		Flight.SetTarget(nil)
		AssertEq(Flight.Fly(source, "icon-path"), false, "no target at all: no flight")
	end))

	Test("Sale flight: with the animations off nothing moves, and under QA's suppression the final state shows at once", Scoped(false, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry, entry end)
		AssertEq(Flight.Fly(source, "icon-path"), false, "the animations off: no flight")
		AssertEq(entry._groups, nil, "the animations off: no jump")
	end))

	Test("Sale flight: QA's suppression turns the flight off as well", Scoped(true, function()
		local source, entry = At(100, 100), At(500, 300)
		Flight.SetTarget(function() return entry, entry end)
		Motion.SetSuppressed(true)
		local flying = Flight.Fly(source, "icon-path")
		Motion.SetSuppressed(false)
		AssertEq(flying, false, "QA's suppression: no flight")
		AssertEq(entry._groups, nil, "QA's suppression: no jump")
	end))

	Test("Sale flight: several postings fly at once, each to the entry, and all end in the pool", Scoped(true, function()
		local entry = At(500, 300)
		Flight.SetTarget(function() return entry end)
		-- A copy left by an earlier test lands here first, so `before` counts only this test's own state.
		Motion.TickForTests(1)
		local before = #Flight.FlyingCopies()
		AssertEq(Flight.Fly(At(100, 100), "a"), true, "the first flight")
		AssertEq(Flight.Fly(At(100, 140), "b"), true, "the second flight, while the first flies")
		AssertEq(#Flight.FlyingCopies(), before + 2, "two copies fly together")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), before, "both landed")
		AssertEq(Flight.Fly(At(100, 180), "c"), true, "a third flight after both ended")
		AssertEq(#Flight.FlyingCopies(), before + 1, "the third flies alone")
		Motion.TickForTests(0.5)
		AssertEq(#Flight.FlyingCopies(), before, "and lands too")
	end))

	-- The notice: a fake toast as Kit shows it, with a message label the notice writes.
	local function FakeToast()
		local toast = NewWidget("Frame")
		toast._msg = NewWidget("FontString")
		return toast
	end

	-- Captures the notices Kit would show: { message, kind, opts }.
	local function WithCapturedNotify(fn)
		local saved = Agio.Kit.Notify
		local shown = {}
		Agio.Kit.Notify = function(message, kind, duration, opts)
			shown[#shown + 1] = { message = message, kind = kind, opts = opts }
		end
		local ok, err = pcall(fn, shown)
		Agio.Kit.Notify = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with a fake client timer that keeps the scheduled callbacks; the real timer comes back afterwards. The window of
	-- the last sale is closed at the end, so the next test starts with no notice open.
	local function WithFakeTimer(fn)
		local saved = _G.C_Timer
		local timers = {}
		_G.C_Timer = { After = function(sec, cb) timers[#timers + 1] = { sec = sec, fn = cb } end }
		local ok, err = pcall(fn, timers)
		if timers[#timers] then
			timers[#timers].fn()
		end
		_G.C_Timer = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Sale notice: one toast names the item and counts up to the exact net the seller receives", Scoped(true, function()
		WithCapturedNotify(function(shown)
			local net = 1234567
			AssertEq(Notice.Show({ name = "Ore", net = net }), true, "the sale shows its notice")
			AssertEq(#shown, 1, "one toast per sale")
			AssertEq(shown[1].kind, "success", "a sale is a success toast")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			AssertTrue(toast._msg._text ~= Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(net, false)),
				"the amount starts below the total")
			Motion.TickForTests(0.2)
			AssertTrue(toast._msg._text ~= Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(net, false)),
				"the amount is still counting")
			Motion.TickForTests(0.6)
			AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(net, false)),
				"the count ends on the exact total")
			AssertEq(toast._coin ~= nil, true, "the coin is on the toast")
		end)
	end))

	Test("Sale notice: the amount is coloured like every money text, and the count-up keeps its colours", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 124005 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			AssertTrue(toast._msg._text:find("|cff", 1, true) ~= nil, "the starting amount has colour codes")
			Motion.TickForTests(0.2)
			AssertTrue(toast._msg._text:find("|cff", 1, true) ~= nil, "the counting amount keeps its colour codes")
			Motion.TickForTests(0.6)
			AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(124005, false)),
				"the final text is the coloured exact total")
			AssertTrue(toast._msg._text:find("|r", 1, true) ~= nil, "every colour is closed")
		end)
	end))

	Test("Sale notice: with the animations off the exact total shows at once, and no coin shines", Scoped(false, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 5000 }), true, "the sale shows its notice")
			local toast = FakeToast()
			shown[1].opts.onShown(toast)
			AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(5000, false)),
				"the exact total at once")
			AssertEq(toast._coin, nil, "no coin with the animations off")
		end)
	end))

	Test("Sale notice: a sale with no gold shows no notice", Scoped(true, function()
		WithCapturedNotify(function(shown)
			AssertEq(Notice.Show({ name = "Ore", net = 0 }), false, "no gold, no notice")
			AssertEq(Notice.Show(nil), false, "no sale, no notice")
			AssertEq(Notice.Add({ name = "Ore", net = 0 }), false, "no gold, nothing waits")
			AssertEq(#shown, 0, "nothing is shown")
		end)
	end))

	Test("Sale notice: the accounting's sale event shows one notice for that sale", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				Agio.Events.Emit("AH_SALE_RECORDED", { itemKey = { itemID = 1 }, name = "Ore", qty = 1, net = 4321 })
				AssertEq(#timers, 1, "the sale opens its window")
				timers[1].fn()
				AssertEq(#shown, 1, "one sale, one notice")
				AssertEq(shown[1].message, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(0, false)),
					"the single sale keeps the single text (the amount counts up from 0)")
			end)
		end)
	end))

	Test("Sale notice window: a sale shows at once; thirty sales at once change that one notice to their number and sum", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				local toast = FakeToast()
				local sum = 0
				local first = 1000 + 7
				sum = sum + first
				AssertEq(Notice.Add({ name = "Ore", net = first }), true, "the first sale joins a window")
				AssertEq(#shown, 1, "the first sale shows its notice at once")
				shown[1].opts.onShown(toast)
				AssertEq(#timers, 1, "the window opens after the first sale")
				for i = 2, 30 do
					local net = 1000 * i + 7
					sum = sum + net
					AssertEq(Notice.Add({ name = "Ore", net = net }), true, "sale " .. i .. " joins the window")
				end
				AssertEq(#shown, 1, "the later sales do not open a second toast")
				AssertEq(#timers, 30, "each sale restarts the window")
				AssertEq(timers[1].sec, 1, "the window is one second")
				timers[1].fn()
				AssertEq(Notice.Add({ name = "Ore", net = 1 }), true, "an older window does not close the notice")
				sum = sum + 1
				AssertEq(#shown, 1, "still one notice")
				Motion.TickForTests(0.7)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 31, Agio.Money.Format(sum, false)),
					"the number of sales and the exact sum of their nets")
				timers[#timers].fn()
				AssertEq(Notice.Add({ name = "Ore", net = 500 }), true, "a sale after the window is its own notice")
				AssertEq(#shown, 2, "a later sale after the window shows a new toast")
				AssertEq(shown[2].message, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(0, false)),
					"a single sale keeps the single text (the amount counts up from 0)")
			end)
		end)
	end))

	Test("Sale notice window: sales that join before the toast is on screen show their count and sum when it appears", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function()
				Notice.Add({ name = "Ore", net = 1000 })
				Notice.Add({ name = "Ore", net = 2000 })
				AssertEq(#shown, 1, "one notice for the two sales")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				Motion.TickForTests(0.7)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 2, Agio.Money.Format(3000, false)),
					"the queued notice shows both sales")
			end)
		end)
	end))

	Test("Sale notice window: with the animations off a joining sale changes the text at once", Scoped(false, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function()
				Notice.Add({ name = "Ore", net = 1000 })
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice", "Ore", Agio.Money.Format(1000, false)),
					"the first sale at its exact total")
				Notice.Add({ name = "Ore", net = 500 })
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_notice_many", 2, Agio.Money.Format(1500, false)),
					"the joining sale changes the text at once")
			end)
		end)
	end))

	Test("Live sale notice: single sale shows toast with coin shine, invalid input is ignored", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive(nil), false, "nil rejected")
				AssertEq(Notice.AddLive({ name = "" }), false, "empty name rejected")
				AssertEq(#shown, 0, "no toast for invalid input")
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "valid live sale accepted")
				AssertEq(#shown, 1, "one toast shown")
				AssertEq(shown[1].message, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "single live sale text")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertTrue(toast._coin ~= nil, "coin created for shine animation")
				Motion.TickForTests(0.7)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "text remains after shine")
				timers[#timers].fn()
			end)
		end)
	end))

	Test("Live sale notice: multiple sales within window coalesce into count", Scoped(true, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "first live sale")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(Notice.AddLive({ name = "Bar" }), true, "second live sale joins")
				AssertEq(#shown, 1, "still one toast")
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live_many", 2), "coalesced count text")
				timers[#timers].fn()
			end)
		end)
	end))

	Test("Live sale notice: animations off shows static text with no coin", Scoped(false, function()
		WithCapturedNotify(function(shown)
			WithFakeTimer(function(timers)
				AssertEq(Notice.AddLive({ name = "Ore" }), true, "live sale accepted")
				local toast = FakeToast()
				shown[1].opts.onShown(toast)
				AssertEq(toast._msg._text, Agio.Strings.T("ah", "sale_sold_live", "Ore"), "static live sale text")
				AssertEq(toast._coin, nil, "no coin when animations off")
				timers[#timers].fn()
			end)
		end)
	end))

	-- The wiring: the sources the flight, the target and the notice read.
	local function ReadSrc(path)
		local f = assert(io.open(path, "rb"))
		local text = f:read("*a")
		f:close()
		return (text:gsub("\r\n", "\n"))
	end

	Test("Sale motion wiring: the accounting sends the exact net once per sale, Vender flies the accepted posting, and the nav entry is the target", function()
		local acc = ReadSrc("Agio_Accounting/Core/Accounting.lua")
		AssertTrue(acc:find('Agio.Events.Emit("AH_SALE_RECORDED"', 1, true) ~= nil, "the accounting emits the sale")
		AssertTrue(acc:find("net = netSale", 1, true) ~= nil, "the notice gets the net the seller receives")
		local owned = ReadSrc("Agio_AH/Modules/OwnedAuctions.lua")
		AssertTrue(owned:find('Agio.Events.Emit("AH_AUCTION_SOLD"', 1, true) ~= nil, "owned auctions emits live sale event")
		local notice = ReadSrc("Agio/UI/SaleNotice.lua")
		AssertTrue(notice:find('Agio.Events.On("AH_AUCTION_SOLD"', 1, true) ~= nil, "sale notice listens to live sale event")
		local sell = ReadSrc("Agio_AH/UI/SellView.lua")
		local created = sell:match('AUCTION_HOUSE_AUCTION_CREATED", function%(%)(.-)\n\t\tend%)')
		AssertTrue(created ~= nil, "the confirmation handler is read")
		AssertTrue(created:find('SettlePendingPost("confirmed")', 1, true) ~= nil, "the flight follows the accepted posting")
		AssertTrue(created:find("Agio.UI.SaleMotion.FlyFrom, start)", 1, true) ~= nil,
			"the flight starts from the place the click recorded, not from the row that may be gone (#256)")
		AssertTrue(sell:find("Agio.UI.SaleMotion.Start(sources)", 1, true) ~= nil, "the click finds the place: the row, else the form's icon")
		local _, flightSites = sell:gsub("flight = flight,", "")
		AssertEq(flightSites, 2, "both pending postings (client confirmation and direct accept) keep the place")
		local motion = ReadSrc("Agio/UI/SaleMotion.lua")
		AssertTrue(motion:find('f:SetFrameStrata("TOOLTIP")', 1, true) ~= nil,
			"the copy is above the windows (TOOLTIP strata, over the MEDIUM windows)")
		local frame = ReadSrc("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find('navBar:ButtonFor("auctions")', 1, true) ~= nil, "the target is the Mis Subastas entry")
		AssertTrue(frame:find("btn._count:IsShown()", 1, true) ~= nil, "the counter is the target when it shows")
		AssertTrue(frame:find("return navBar, nil", 1, true) ~= nil, "the bar fallback has no jump")
		AssertTrue(frame:find('tabButtons["auctions"]', 1, true) ~= nil, "tabs mode targets the auctions tab button")
		local kit = ReadSrc("Agio/UI/Kit.lua")
		AssertTrue(kit:find("item.onShown", 1, true) ~= nil, "Kit runs a notice's onShown once the toast is on screen")
	end)
end
