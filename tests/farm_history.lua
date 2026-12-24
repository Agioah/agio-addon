-- Offline tests of the farm history (Agio_Farm/Core/FarmHistory.lua) and the shared period cutoff (Agio.LocalTime.PeriodCutoff):
-- append and read, the grid rows without item lists (GetSessions), the grouped items of one session by id
-- (GetSessionItems: repeated loots of one item are summed), the packed storage round trip, one compact string per session in
-- AgioFarmDB, the retention window at login (the dataRetention preference), the periods of the farming tab ("1D" Hoy from local midnight, rolling
-- 7D/30D/90D), the local day of a session (it belongs to the day it started, across midnight), the daily and the period
-- summary math, the copies handed out and the persistence round trip. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local H = Agio.FarmHistory
	local LocalTime = Agio.LocalTime

	local BASE = 1700000000
	local DAY = 86400

	local function DeepCopy(src)
		if type(src) ~= "table" then
			return src
		end
		local dst = {}
		for k, v in pairs(src) do
			dst[k] = DeepCopy(v)
		end
		return dst
	end

	-- Runs fn with the data retention preference set to `choice`; the saved choice is restored afterwards.
	local function WithRetention(choice, fn)
		local saved = Agio.Config.Get("dataRetention")
		Agio.Config.Set("dataRetention", choice)
		local ok, err = pcall(fn)
		Agio.Config.Set("dataRetention", saved)
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with an empty history in a fresh database; restores the database afterwards.
	local function WithHistory(fn)
		local savedFarm = _G.AgioFarmDB
		_G.AgioFarmDB = nil
		local ok, err = pcall(fn)
		_G.AgioFarmDB = savedFarm
		if not ok then
			error(err, 0)
		end
	end

	local function Session(startedAt, durationSeconds, money, itemsValue, extra)
		local s = {
			startedAt = startedAt,
			endedAt = startedAt + durationSeconds,
			durationSeconds = durationSeconds,
			money = money,
			itemsValue = itemsValue,
			itemCount = 1,
			items = {},
		}
		for k, v in pairs(extra or {}) do
			s[k] = v
		end
		return s
	end

	local MIDNIGHT = LocalTime.Midnight(BASE)
	-- An instant well inside the rolling year, a little after local midnight of its day.
	local NOW = MIDNIGHT + 10 * DAY + 3600

	Test("FarmHistory append: a session is stored with its totals and read back; a session without a start is refused", function()
		WithHistory(function()
			local rec = H.Append(Session(NOW, 600, 10000, 500))
			AssertTrue(rec ~= nil, "the append returns the stored copy")
			AssertEq(rec.total, 10500, "a missing total is money plus items")
			AssertTrue(type(rec.id) == "number" and rec.id > 0, "the session gets a stable id")
			local list = H.GetSessions("90D", NOW)
			AssertEq(#list, 1, "one session is stored and in the year")
			AssertEq(list[1].durationSeconds, 600, "the duration is kept")
			AssertEq(list[1].id, rec.id, "the id of the row is the id of the record")
			AssertEq(H.Append({ money = 1 }), nil, "a session without a start is not archived")
			AssertEq(#H.GetSessions("90D", NOW), 1, "the refused session is not stored")
		end)
	end)

	Test("FarmHistory grid rows: GetSessions is newest first and carries no item lists; the id is never reused", function()
		WithHistory(function()
			local a = H.Append(Session(NOW - 2 * DAY, 600, 100, 0, { items = { { itemKey = "i:1", qty = 1, value = 5 } } }))
			local b = H.Append(Session(NOW - DAY, 600, 200, 0))
			local rows = H.GetSessions("7D", NOW)
			AssertEq(#rows, 2, "two sessions in the week")
			AssertEq(rows[1].id, b.id, "the newest comes first")
			AssertEq(rows[2].id, a.id, "then the older one")
			AssertEq(rows[1].items, nil, "a grid row has no item list")
			AssertEq(rows[2].items, nil, "no item list on any row")
			AssertEq(rows[1].goldPerHour, math.floor(200 * 3600 / 600), "the row carries its own rate")
			H.Append(Session(NOW, 60, 1, 0))
			local ids = {}
			for _, r in ipairs(H.GetSessions("90D", NOW)) do
				ids[r.id] = true
			end
			AssertEq(ids[a.id] and ids[b.id], true, "earlier ids are kept")
			AssertEq(#H.GetSessions("90D", NOW), 3, "the third session has its own id")
		end)
	end)

	Test("FarmHistory items: repeated loots of one item are summed per session, most valuable first; GetSessionItems reads them by id", function()
		WithHistory(function()
			local rec = H.Append(Session(NOW, 600, 0, 1500, {
				items = {
					{ itemKey = "i:2589", qty = 1, value = 300 },
					{ itemKey = "i:19019", qty = 2, value = 150000 },
					{ itemKey = "i:2589", qty = 4, value = 1200 },
					{ itemKey = "i:2589", qty = 0, value = 0 },
				},
			}))
			local items = H.GetSessionItems(rec.id)
			AssertEq(#items, 2, "one entry per item key")
			AssertEq(items[1].itemKey, "i:19019", "the most valuable first")
			AssertEq(items[1].qty, 2, "its quantity")
			AssertEq(items[1].value, 150000, "its copper total")
			AssertEq(items[2].itemKey, "i:2589", "the repeated item")
			AssertEq(items[2].qty, 5, "the quantities of its loots add up")
			AssertEq(items[2].value, 1500, "the values of its loots add up")
			AssertEq(#H.GetSessionItems(rec.id + 100), 0, "an unknown id gives an empty list")
		end)
	end)

	Test("FarmHistory packed storage: the items are stored as one compact string and unpack to the same grouping", function()
		WithHistory(function()
			local packed = H.PackForTests({
				{ itemKey = "i:19019", qty = 2, value = 150000 },
				{ itemKey = "i:2589", qty = 5, value = 300 },
			})
			AssertEq(packed, "19019:2:150000;2589:5:300", "itemID:qty:value entries separated by semicolons")
			local back = H.UnpackForTests(packed)
			AssertEq(#back, 2, "two entries come back")
			AssertEq(back[1].itemKey, "i:19019", "the item key is rebuilt")
			AssertEq(back[2].value, 300, "the value is an integer again")
			AssertEq(H.PackForTests(H.UnpackForTests(packed)), packed, "pack after unpack gives the same string")
			AssertEq(#H.UnpackForTests("19019:2:150000;junk;;2589:5"), 1, "malformed entries are skipped")
			AssertEq(H.PackForTests({ { itemKey = "p:42", qty = 1, value = 9 } }), "", "only item keys are packed")
		end)
	end)

	Test("FarmHistory retention: sessions older than the window are pruned at login; one that started exactly at the limit is kept", function()
		WithRetention("90D", function()
			WithHistory(function()
				local now = NOW
				local limit = now - 90 * DAY
				H.Append(Session(limit - 1, 600, 1, 0))
				H.Append(Session(limit, 600, 2, 0))
				H.Append(Session(now, 600, 4, 0))
				local pruned = H.Prune(now)
				AssertEq(pruned, 1, "only the session before the limit is pruned")
				local left = H.GetSessions("90D", now)
				AssertEq(#left, 2, "two sessions remain")
				AssertEq(left[2].money, 2, "the one exactly at the limit stays")
				AssertEq(H.Prune(now), 0, "a second prune at the same instant removes nothing")
			end)
		end)
	end)

	Test("FarmHistory periods: 1D is Hoy from local midnight, the rolling periods cut at their days back", function()
		WithHistory(function()
			-- Local midnight of NOW's day is MIDNIGHT + 10 days; these starts sit before it, at it, and back in time.
			local todayStart = MIDNIGHT + 10 * DAY
			H.Append(Session(todayStart - 60, 600, 1, 0))
			H.Append(Session(todayStart + 60, 600, 2, 0))
			H.Append(Session(NOW - 6 * DAY, 600, 4, 0))
			H.Append(Session(NOW - 8 * DAY, 600, 8, 0))
			H.Append(Session(NOW - 40 * DAY, 600, 16, 0))
			AssertEq(#H.GetSessions("1D", NOW), 1, "Hoy holds only the sessions started since local midnight")
			AssertEq(H.GetSessions("1D", NOW)[1].money, 2, "and it is the one after midnight")
			AssertEq(#H.GetSessions("7D", NOW), 3, "7D holds sessions started within seven days")
			AssertEq(#H.GetSessions("30D", NOW), 4, "30D holds sessions started within thirty days")
			AssertEq(#H.GetSessions("90D", NOW), 5, "90D holds the whole retention window")
			AssertEq(#H.GetSessions("bogus", NOW), 4, "an unknown period is 30D, as the Dashboard treats it")
			AssertEq(LocalTime.PeriodCutoff("7D", NOW), NOW - 7 * DAY, "7D is a rolling window of seven days")
			AssertEq(LocalTime.PeriodCutoff("1D", NOW), MIDNIGHT + 10 * DAY, "1D starts at local midnight")
		end)
	end)

	Test("FarmHistory day grouping: a session belongs to the local day it started, across midnight", function()
		WithHistory(function()
			local midnight = MIDNIGHT + 10 * DAY
			-- Started one minute before local midnight: the earlier day, even though it runs past midnight.
			H.Append(Session(midnight - 60, 3600, 4000, 0))
			-- Started one minute after local midnight: the next day.
			H.Append(Session(midnight + 60, 1200, 2000, 0))
			local days = H.GetDailySummary("90D", NOW)
			AssertEq(#days, 2, "two days with sessions")
			AssertEq(days[1].day, LocalTime.DayOf(midnight - 60), "the first session is on the day it started")
			AssertEq(days[2].day, LocalTime.DayOf(midnight + 60), "the second session is on the next day")
			AssertEq(days[1].sessions, 1, "one session on the earlier day")
			AssertEq(days[1].durationSeconds, 3600, "its whole duration counts on the day it started")
			AssertEq(days[2].money, 2000, "the next day holds only its own money")
		end)
	end)

	Test("FarmHistory daily summary: sums per day and the average gold per hour weighted by running time", function()
		WithHistory(function()
			local day = MIDNIGHT + 10 * DAY
			H.Append(Session(day + 3600, 1800, 36000, 0))
			H.Append(Session(day + 7200, 1800, 18000, 0))
			H.Append(Session(day + 10800, 30, 100, 0))
			local rows = H.GetDailySummary("90D", NOW)
			AssertEq(#rows, 1, "one day")
			local row = rows[1]
			AssertEq(row.sessions, 3, "three sessions on the day")
			AssertEq(row.durationSeconds, 3630, "the running time adds up: 1800 + 1800 + 30")
			AssertEq(row.money, 54100, "the money adds up")
			AssertEq(row.total, 54100, "the total adds up")
			AssertEq(row.averageGoldPerHour, math.floor(54100 * 3600 / 3630), "gold over the running hours of the day")
		end)
	end)

	Test("FarmHistory daily summary: a day with under a minute of running time has no rate", function()
		WithHistory(function()
			H.Append(Session(NOW, 30, 5000, 0))
			AssertEq(H.GetDailySummary("90D", NOW)[1].averageGoldPerHour, 0, "no rate under a minute")
		end)
	end)

	Test("FarmHistory period summary: the whole period's totals, weighted by running time; an empty period gives zeros", function()
		WithHistory(function()
			H.Append(Session(NOW - 2 * DAY, 3600, 72000, 0))
			H.Append(Session(NOW - 1 * DAY, 1800, 18000, 9000))
			H.Append(Session(NOW - 40 * DAY, 3600, 500000, 0))
			local seven = H.GetPeriodSummary("7D", NOW)
			AssertEq(seven.sessions, 2, "two sessions in seven days")
			AssertEq(seven.durationSeconds, 5400, "their running time")
			AssertEq(seven.money, 90000, "their money")
			AssertEq(seven.itemsValue, 9000, "their item value")
			AssertEq(seven.total, 99000, "their total")
			AssertEq(seven.averageGoldPerHour, math.floor(99000 * 3600 / 5400), "total over the running hours of the period")
			local empty = H.GetPeriodSummary("1D", NOW)
			AssertEq(empty.sessions, 0, "no session today")
			AssertEq(empty.averageGoldPerHour, 0, "and no rate")
		end)
	end)

	Test("FarmHistory copies: a list handed out does not change the store", function()
		WithHistory(function()
			local rec = H.Append(Session(NOW, 600, 100, 0, { items = { { itemKey = "i:1", qty = 1, value = 5 } } }))
			local rows = H.GetSessions("90D", NOW)
			rows[1].money = 999999
			local items = H.GetSessionItems(rec.id)
			items[1].value = 999999
			local again = H.GetSessions("90D", NOW)
			AssertEq(again[1].money, 100, "the money of the store is unchanged")
			AssertEq(H.GetSessionItems(rec.id)[1].value, 5, "the items of the store are unchanged")
		end)
	end)

	Test("FarmHistory persistence: the archive lives in AgioFarmDB and survives a reload", function()
		WithHistory(function()
			local rec = H.Append(Session(NOW, 600, 1234, 0, { items = { { itemKey = "i:7", qty = 3, value = 90 } } }))
			local copy = DeepCopy(_G.AgioFarmDB)
			_G.AgioFarmDB = copy
			local list = H.GetSessions("90D", NOW)
			AssertEq(#list, 1, "the session is still there after the reload")
			AssertEq(list[1].money, 1234, "with its money")
			AssertEq(H.GetSessionItems(rec.id)[1].qty, 3, "and its items")
			AssertEq(copy.schema, 1, "the store has its schema")
			AssertEq(type(copy.sessions[1]), "string", "a session is one string")
			AssertEq(copy.sessions[1]:sub(-7), "|7:3:90", "the items are its last field, packed")
		end)
	end)

	Test("FarmHistory compact: one string per session, no character table; the character is its registry key", function()
		WithHistory(function()
			H.Append(Session(NOW, 600, 100, 0, { character = "Tester-Silvermoon", items = {} }))
			H.Append(Session(NOW - DAY, 600, 200, 0))
			local store = _G.AgioFarmDB
			AssertEq(#store.sessions, 2, "two sessions, two lines")
			for i = 1, #store.sessions do
				AssertEq(type(store.sessions[i]), "string", "every session is one string")
				AssertEq(select(2, store.sessions[i]:gsub("|", "")), 9, "ten fields: nine separators")
			end
			local rows = H.GetSessions("7D", NOW)
			AssertEq(rows[2].character, "", "a session without a character keeps an empty key")
			AssertEq(rows[1].character, "Tester-Silvermoon", "the key of the character comes back as it was stored")
		end)
	end)

	Test("FarmHistory retention: a session of 91 days is pruned; a malformed line is kept, never pruned", function()
		WithRetention("90D", function()
			WithHistory(function()
				H.Append(Session(NOW - 91 * DAY, 600, 1, 0))
				H.Append(Session(NOW, 600, 2, 0))
				_G.AgioFarmDB.sessions[#_G.AgioFarmDB.sessions + 1] = "not a session"
				AssertEq(H.Prune(NOW), 1, "only the 91-day session goes")
				AssertEq(#_G.AgioFarmDB.sessions, 2, "the current one and the malformed line stay")
				AssertEq(_G.AgioFarmDB.sessions[2], "not a session", "the malformed line is kept as it was")
			end)
		end)
	end)

	Test("FarmHistory retention: forever prunes nothing and logs the skip; the default keeps 200 days and drops 400", function()
		WithRetention("forever", function()
			WithHistory(function()
				H.Append(Session(NOW - 2000 * DAY, 600, 1, 0))
				H.Append(Session(NOW, 600, 2, 0))
				local lines = {}
				local realLog = Agio.Log
				Agio.Log = function(level, mod, evt, msg, data, ...)
					lines[#lines + 1] = { event = evt, level = level, data = data }
					return realLog(level, mod, evt, msg, data, ...)
				end
				local ok, err = pcall(function()
					AssertEq(H.Prune(NOW), 0, "forever prunes no session")
				end)
				Agio.Log = realLog
				if not ok then
					error(err, 0)
				end
				AssertEq(#_G.AgioFarmDB.sessions, 2, "both sessions stay")
				AssertEq(lines[1].event, "history.pruneSkipped", "the skip is logged")
				AssertEq(lines[1].level, "info", "at info")
			end)
		end)
		WithRetention("365D", function()
			WithHistory(function()
				H.Append(Session(NOW - 200 * DAY, 600, 1, 0))
				H.Append(Session(NOW - 400 * DAY, 600, 2, 0))
				AssertEq(H.Prune(NOW), 1, "the 400-day session goes, the 200-day one stays")
				AssertEq(#_G.AgioFarmDB.sessions, 1, "one session left")
			end)
		end)
	end)
end
