-- Offline tests for the alt mailbox snapshots (Agio_Mail/Modules/MailAltBoxes.lua): the soonest-expiring letter of the
-- last inbox seen for each alt, the 7-day window, sorting, excluding the current character, persistence and prune.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_alt_boxes.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Boxes = Agio.MODULES.MailAltBoxes
	assert(Boxes, "mail_alt_boxes: MailAltBoxes must be loaded first")
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local DAY = Boxes.DAY_SEC
	local NOW = 100 * DAY

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailAltBoxes = {}
		Boxes.ResetForTests()
		Boxes.SetClockForTests(function() return NOW end)
	end

	local function Summary(items)
		return { items = items }
	end

	local function Mail(subj, daysLeft, opts)
		opts = opts or {}
		return {
			subject = subj,
			daysLeft = daysLeft,
			money = opts.money or 0,
			cod = opts.cod or 0,
			hasItem = opts.hasItem or 0,
			isSale = opts.isSale == true,
			isAh = opts.isAh == true,
		}
	end

	Test("Alt boxes: the snapshot counts the letters and picks the soonest-expiring mail", function()
		Fresh()
		local snap = Boxes.SnapshotOf(Summary({
			Mail("Lejos", 20),
			Mail("Venta: Tela", 2, { money = 62000, isSale = true }),
			Mail("Compra: Torio", 1, { hasItem = 2, isAh = true }),
		}), NOW)
		AssertTrue(snap ~= nil, "a non-empty inbox gives a snapshot")
		AssertEq(snap.letters, 3, "three letters")
		AssertEq(snap.next.subject, "Compra: Torio", "the soonest letter is kept")
		AssertEq(snap.next.tag, "Sub", "its tag")
		AssertEq(snap.next.hasItem, 2, "its attachment count")
		AssertEq(snap.next.expiresAt, NOW + 1 * DAY, "its expiry time")
		AssertEq(Boxes.SnapshotOf(Summary({}), NOW), nil, "an empty inbox gives no snapshot")
		AssertEq(Boxes.SnapshotOf(Summary({ Mail("Viejo", 0) }), NOW).next, nil, "a letter with no time left is no next mail")
	end)

	Test("Alt boxes: recording stores one snapshot per alt, updates it on change and drops it when empty", function()
		Fresh()
		local me = { name = "Lyssia", realm = "pve", class = "DRUID" }
		AssertEq(Boxes.RecordCurrent(me, Summary({ Mail("Venta: Tela", 3, { money = 62000, isSale = true }) }), NOW), true, "first record writes")
		AssertEq(Boxes.RecordCurrent(me, Summary({ Mail("Venta: Tela", 3, { money = 62000, isSale = true }) }), NOW), false, "same data writes nothing")
		local saved = Boxes.Get("Lyssia")
		AssertTrue(saved ~= nil, "the snapshot is stored")
		AssertEq(saved.name, "Lyssia", "name")
		AssertEq(saved.cls, "DRUID", "class")
		AssertEq(saved.letters, 1, "letters")
		AssertEq(saved.next.gold, 62000, "gold")
		AssertEq(saved.next.tag, "AH", "tag")
		AssertEq(Boxes.RecordCurrent(me, Summary({ Mail("Otra", 2, { isAh = true, hasItem = 1 }) }), NOW + DAY), true,
			"a changed inbox replaces the snapshot")
		AssertEq(Boxes.Get("LYSSIA").next.subject, "Otra", "looked up by folded name")
		AssertEq(Boxes.RecordCurrent(me, Summary({}), NOW + DAY), true, "an emptied inbox removes the snapshot")
		AssertEq(Boxes.Get("Lyssia"), nil, "the snapshot is gone")
		AssertEq(Boxes.RecordCurrent(nil, Summary({ Mail("x", 1) }), NOW), false, "no character records nothing")
	end)

	Test("Alt boxes: only mail expiring within 7 days shows, soonest first, without the current character", function()
		Fresh()
		Boxes.RecordCurrent({ name = "Lyssia", class = "DRUID" }, Summary({ Mail("Seis", 6, { hasItem = 4 }) }), NOW)
		Boxes.RecordCurrent({ name = "Mordath", class = "WARRIOR" }, Summary({ Mail("Un dia", 1, { hasItem = 2, isAh = true }) }), NOW)
		Boxes.RecordCurrent({ name = "Thrandor", class = "HUNTER" }, Summary({ Mail("Seis horas", 0.25, { money = 62000, isSale = true }) }), NOW)
		Boxes.RecordCurrent({ name = "Kaelen", class = "MAGE" }, Summary({ Mail("Lejos", 20) }), NOW)
		Boxes.RecordCurrent({ name = "Actual", class = "PRIEST" }, Summary({ Mail("Mio", 0.5) }), NOW)
		local boxes = Boxes.GetExpiring(NOW, { name = "Actual" })
		AssertEq(#boxes, 3, "three alts expire within 7 days")
		AssertEq(boxes[1].alt, "Thrandor", "soonest first")
		AssertEq(boxes[1].next.gold, 62000, "gold")
		AssertEq(boxes[2].alt, "Mordath", "then one day")
		AssertEq(boxes[2].letters, 1, "letters")
		AssertEq(boxes[3].alt, "Lyssia", "then six days")
		AssertEq(#Boxes.GetExpiring(NOW, { name = "Lyssia" }), 3, "the current character is left out (Actual takes its place)")
		-- Time passes: the remaining time shrinks and expired snapshots leave the list.
		local later = Boxes.GetExpiring(NOW + 5 * DAY, { name = "Actual" })
		AssertEq(#later, 1, "only the six-day letter remains after five days")
		AssertEq(later[1].alt, "Lyssia", "the six-day alt")
		local midway = Boxes.GetExpiring(NOW + 3 * DAY, { name = "Actual" })
		AssertEq(#midway, 1, "after three days the short letters expired and the far one is still far")
		AssertEq(midway[1].alt, "Lyssia", "the six-day alt remains")
		AssertEq(#Boxes.GetExpiring(NOW + 6 * DAY, { name = "Actual" }), 0, "all expired")
		-- A snapshot taken with 20 days left enters the window by itself once less than 7 days remain.
		local late = Boxes.GetExpiring(NOW + 14 * DAY, { name = "Actual" })
		AssertEq(#late, 1, "the far alt enters the 7-day window")
		AssertEq(late[1].alt, "Kaelen", "the far alt")
		AssertEq(late[1].next.subject, "Lejos", "its soonest letter")
	end)

	Test("Alt boxes: the time-left label gives hours under a day, then rounded days", function()
		Fresh()
		local h = Boxes.LeftParts(6 * 3600)
		AssertEq(h.unit, "hours", "six hours is in hours")
		AssertEq(h.n, 6, "six")
		AssertEq(Boxes.LeftParts(30).n, 1, "under an hour reads one hour")
		AssertEq(Boxes.LeftParts(30).unit, "hours", "still hours")
		local d = Boxes.LeftParts(DAY + 3600)
		AssertEq(d.unit, "days", "one day and a bit rounds to days")
		AssertEq(d.n, 1, "one day")
		AssertEq(Boxes.LeftParts(6 * DAY + 12 * 3600).n, 7, "six and a half days rounds to seven")
	end)

	Test("Alt boxes: login prune drops snapshots whose mail expired or that hold no letter", function()
		Fresh()
		Boxes.RecordCurrent({ name = "Viejo" }, Summary({ Mail("Vencido", 1) }), NOW)
		Boxes.RecordCurrent({ name = "Fresco" }, Summary({ Mail("Vigente", 6) }), NOW)
		Agio.db.mailAltBoxes["vacio"] = { name = "Vacio", letters = 0 }
		local removed = Boxes.PruneAll(NOW + 2 * DAY)
		AssertEq(removed, 2, "the expired and the empty snapshots are dropped")
		AssertTrue(Boxes.Get("Fresco") ~= nil, "the fresh one stays")
		AssertEq(Boxes.Get("Viejo"), nil, "the expired one is gone")
		Fresh()
	end)

	Boxes.ResetForTests()
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
