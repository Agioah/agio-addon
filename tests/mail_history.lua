-- Offline tests for the Mail Buzón history (Agio_Mail/Modules/MailHistory.lua): player letters only, merged per stable
-- letter key across takes (gold and items aggregated), 7 days after emptied, hidden while the letter still holds mail,
-- pruned on login, search by sender/subject/item, relative time and persisted per character.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_history.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local History = Agio.MODULES.MailHistory
	assert(History, "mail_history: MailHistory must be loaded first")
	local savedDB = Agio.db
	local savedGlobalDB = _G.AgioDB

	local DAY = History.DAY_SEC

	local function Fresh(now)
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.db.mailHistory = {}
		History.ResetForTests()
		History.SetClockForTests(function() return now or 100 * DAY end)
	end

	Test("Mail history: player letters merge per stable key across takes; gold and items aggregate", function()
		Fresh(100 * DAY)
		local list = {}
		History.Observe("Amigo|Regalo|20", "Amigo", "Regalo")
		local e = History.AddTake(list, "Amigo|Regalo|20", { from = "Amigo", subj = "Regalo" }, 150, {
			{ itemID = 1001, name = "Hilo de Lino", count = 3 },
		}, 100 * DAY)
		AssertTrue(e ~= nil, "entry recorded")
		AssertEq(e.from, "Amigo", "sender kept")
		AssertEq(e.subj, "Regalo", "subject kept")
		AssertEq(e.gold, 150, "gold")
		AssertEq(#e.items, 1, "one item")
		AssertEq(e.items[1].qty, 3, "quantity")
		History.AddTake(list, "Amigo|Regalo|20", {}, 0, {
			{ itemID = 1001, name = "Hilo de Lino", count = 2 },
			{ itemID = 1002, name = "Piedra de Luz", count = 1 },
		}, 101 * DAY)
		AssertEq(#list, 1, "several takes from one letter merge into one entry")
		AssertEq(list[1].gold, 150, "gold without further takes stays")
		AssertEq(list[1].items[1].qty, 5, "same item quantities add up")
		AssertEq(#list[1].items, 2, "a new item joins the entry")
		AssertEq(list[1].at, 101 * DAY, "timestamp updates to the last take")
		-- Observed sender/subject are used when the meta has none (sender/subject gone after deletion).
		local other = {}
		local o = History.AddTake(other, "Amigo|Regalo|20", nil, 10, nil, 101 * DAY)
		AssertEq(o.from, "Amigo", "observed sender fills the gap")
		AssertEq(o.subj, "Regalo", "observed subject fills the gap")
		Fresh()
	end)

	Test("Mail history: system mail (auction house and system senders) never enters the history", function()
		Fresh(100 * DAY)
		local list = {}
		AssertEq(History.AddTake(list, "ah", { from = "Casa de subastas", subj = "Venta: Hilo", system = true }, 500, nil, 100 * DAY), nil,
			"flagged system mail is skipped")
		AssertEq(#list, 0, "nothing recorded")
		AssertEq(History.IsSystemMail("Casa de subastas", "Venta: Hilo", false, "seller"), true, "auction invoice")
		AssertEq(History.IsSystemMail("Casa de subastas", "Compra: Hilo", true, nil), true, "auction header")
		AssertEq(History.IsSystemMail("Sistema", "Aviso", false, nil), true, "system sender")
		AssertEq(History.IsSystemMail("Amigo", "Hola", false, nil), false, "a player letter is kept")
		AssertEq(History.AddTake(list, "Amigo|Hola|20", { from = "Amigo", subj = "Hola" }, 0, {}, 100 * DAY), nil, "a take with nothing is not recorded")
		Fresh()
	end)

	Test("Mail history: entries stay 7 days after emptied, drop on prune and hide while the letter still holds mail", function()
		Fresh(100 * DAY)
		local list = {}
		History.AddTake(list, "A|1|20", { from = "A", subj = "1" }, 100, nil, 100 * DAY)
		AssertEq(#History.VisibleList(list, 100 * DAY + 6 * DAY, nil), 1, "within 7 days: shown")
		AssertEq(#History.VisibleList(list, 100 * DAY + 7 * DAY + 1, nil), 0, "older than 7 days: hidden")
		AssertEq(#History.VisibleList(list, 100 * DAY + 6 * DAY, { ["A|1|20"] = true }), 0, "hidden while the letter still has content")
		AssertEq(#History.VisibleList(list, 100 * DAY + 6 * DAY, { ["A|1|20"] = false }), 1, "shown once emptied")
		AssertEq(History.PruneList(list, 100 * DAY + 8 * DAY), 1, "prune removes the old entry")
		AssertEq(#list, 0, "the list is empty")
		Fresh(100 * DAY)
		Agio.db.mailHistory["Char@realm"] = {
			{ lid = "x", from = "X", subj = "", gold = 1, items = {}, at = 90 * DAY },
			{ lid = "y", from = "Y", subj = "", gold = 1, items = {}, at = 99 * DAY },
		}
		Agio.db.mailHistory["Other@realm"] = {
			{ lid = "z", from = "Z", subj = "", gold = 1, items = {}, at = 80 * DAY },
		}
		local removed = History.PruneAll(100 * DAY)
		AssertEq(removed, 2, "login prune drops entries older than 7 days on every character")
		AssertEq(#Agio.db.mailHistory["Char@realm"], 1, "the fresh entry stays")
		AssertEq(Agio.db.mailHistory["Other@realm"], nil, "an empty character table is dropped")
		Fresh()
	end)

	Test("Mail history: search by sender, subject or item name, and relative time text parts", function()
		Fresh(100 * DAY)
		local list = {}
		History.AddTake(list, "A|1", { from = "Brunilda", subj = "Lo del raid" }, 500, nil, 100 * DAY)
		History.AddTake(list, "B|2", { from = "Mordath", subj = "Telas" }, 0, {
			{ itemID = 1001, name = "Tela de lino", count = 40 },
		}, 98 * DAY)
		History.AddTake(list, "C|3", { from = "Gorvik", subj = "" }, 250, {
			{ itemID = 1002, name = "Cuero rugoso", count = 20 },
		}, 94 * DAY)
		AssertEq(#History.Filter(list, "brunilda"), 1, "matches the sender")
		AssertEq(History.Filter(list, "telas")[1].lid, "B|2", "matches the subject")
		AssertEq(History.Filter(list, "cuero")[1].lid, "C|3", "matches an item name")
		AssertEq(#History.Filter(list, "nadie"), 0, "no match")
		AssertEq(#History.Filter(list, ""), 3, "empty search keeps everything")
		local r = History.Relative(100 * DAY - 2 * DAY - 5, 100 * DAY)
		AssertEq(r.kind, "days", "days kind")
		AssertEq(r.n, 2, "two days")
		AssertEq(History.Relative(100 * DAY - 3 * 3600, 100 * DAY).kind, "hours", "hours kind")
		AssertEq(History.Relative(100 * DAY - 3 * 3600, 100 * DAY).n, 3, "three hours")
		AssertEq(History.Relative(100 * DAY - 10, 100 * DAY).kind, "now", "just now")
		Fresh()
	end)

	Test("Mail history: stored per character and the current view filters time, live content and search", function()
		Fresh(100 * DAY)
		Agio.db.mailHistory["Lumen@pve"] = {
			{ lid = "A|1|20", from = "Amigo", subj = "Regalo", gold = 100, items = {}, at = 99 * DAY },
			{ lid = "Old|1|20", from = "Viejo", subj = "Viejo", gold = 100, items = {}, at = 80 * DAY },
		}
		Agio.db.mailHistory["Otro@pve"] = {
			{ lid = "B|1|20", from = "Otro", subj = "Otro", gold = 100, items = {}, at = 99 * DAY },
		}
		local old = Agio.Characters.GetCurrentKey
		Agio.Characters.GetCurrentKey = function() return "Lumen@pve" end
		local view = History.View("regalo", nil)
		AssertEq(#view, 1, "only the current character's fresh matching entry")
		AssertEq(view[1].lid, "A|1|20", "the matching letter")
		AssertEq(#History.View("", { ["A|1|20"] = true }), 0, "a letter with live content is hidden")
		AssertEq(#History.CurrentVisible(nil), 1, "count excludes old entries")
		Agio.Characters.GetCurrentKey = old
		Fresh()
	end)

	History.ResetForTests()
	Agio.db = savedDB
	_G.AgioDB = savedGlobalDB
end
