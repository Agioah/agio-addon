-- Offline tests for the retention of the last house readings (Core/HouseLatest.lua): Prune drops an entry older than 90 days
-- and keeps a recent one, the boundary is inclusive, and PruneAll visits every bucket of AgioDB.houseLatest once per session.
-- Loaded by tests/run.lua after tests/packed_rows.lua:
--   assert(loadfile("../tests/house_latest_prune.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local HouseLatest = Agio.HouseLatest

	local DAY = 86400
	local NOW = 20440 * DAY + 43200
	local RETENTION = 90 * DAY
	local BUCKET = "us.normal.neutral"
	local BUCKET_B = "us.normal.horde"
	local KEY_OLD = "i:990060"
	local KEY_NEW = "i:990061"
	local KEY_ABSENT_OLD = "i:990062"
	local KEY_ABSENT_NEW = "i:990063"
	local KEY_EDGE = "i:990064"
	local KEY_LATE = "i:990065"

	-- Runs fn with a fresh core saved table (Agio.db), restored after.
	local function WithDb(fn)
		local saved = Agio.db
		Agio.db = {}
		local ok, err = pcall(fn)
		Agio.db = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the clock fixed at NOW, restored after.
	local function WithNow(fn)
		local saved = _G.time
		_G.time = function() return NOW end
		local ok, err = pcall(fn)
		_G.time = saved
		if not ok then
			error(err, 0)
		end
	end

	-- One packed reading ("<copper>:<time>") and one packed absence ("-:<time>"), as HouseLatest stores them.
	local function Reading(copper, atSec)
		return string.format("%.17g:%.17g", copper, atSec)
	end

	local function Absence(atSec)
		return string.format("-:%.17g", atSec)
	end

	Test("House latest retention: a reading older than 90 days is dropped, a recent one is kept", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithNow(function()
				Agio.db.houseLatest = {
					[BUCKET] = {
						[KEY_OLD] = Reading(4800, NOW - 91 * DAY),
						[KEY_NEW] = Reading(5100, NOW - 10 * DAY),
					},
				}
				AssertEq(HouseLatest.PruneAll(), 1, "the one bucket is visited")
				local bucket = Agio.db.houseLatest[BUCKET]
				AssertEq(bucket[KEY_OLD], nil, "a reading 91 days old is dropped")
				AssertEq(bucket[KEY_NEW], Reading(5100, NOW - 10 * DAY), "a reading 10 days old is kept as it was stored")
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	Test("House latest retention: an absence follows the same 90 day rule as a reading", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithNow(function()
				Agio.db.houseLatest = {
					[BUCKET] = {
						[KEY_ABSENT_OLD] = Absence(NOW - 120 * DAY),
						[KEY_ABSENT_NEW] = Absence(NOW - 3 * DAY),
					},
				}
				HouseLatest.PruneAll()
				local bucket = Agio.db.houseLatest[BUCKET]
				AssertEq(bucket[KEY_ABSENT_OLD], nil, "an absence 120 days old is dropped")
				AssertEq(bucket[KEY_ABSENT_NEW], Absence(NOW - 3 * DAY), "an absence 3 days old is kept")
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	Test("House latest retention: the 90 day limit is inclusive, one second more is dropped", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithNow(function()
				Agio.db.houseLatest = {
					[BUCKET] = {
						[KEY_EDGE] = Reading(700, NOW - RETENTION),
						[KEY_LATE] = Reading(800, NOW - RETENTION - 1),
					},
				}
				HouseLatest.PruneAll()
				local bucket = Agio.db.houseLatest[BUCKET]
				AssertEq(bucket[KEY_EDGE] ~= nil, true, "a reading exactly 90 days old is kept")
				AssertEq(bucket[KEY_LATE], nil, "a reading one second older than 90 days is dropped")
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	Test("House latest retention: PruneAll visits every bucket once, and a bucket is pruned once per session", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithNow(function()
				Agio.db.houseLatest = {
					[BUCKET] = { [KEY_OLD] = Reading(4800, NOW - 95 * DAY) },
					[BUCKET_B] = { [KEY_ABSENT_OLD] = Absence(NOW - 95 * DAY), [KEY_NEW] = Reading(900, NOW - DAY) },
					["not-a-bucket"] = 42,
				}
				AssertEq(HouseLatest.PruneAll(), 2, "both buckets are visited, the value that is not a bucket is not")
				AssertEq(Agio.db.houseLatest[BUCKET][KEY_OLD], nil, "the first bucket is pruned")
				AssertEq(Agio.db.houseLatest[BUCKET_B][KEY_ABSENT_OLD], nil, "the second bucket is pruned")
				AssertEq(Agio.db.houseLatest[BUCKET_B][KEY_NEW], Reading(900, NOW - DAY), "its recent reading is kept")

				-- An old entry written after the pass is not pruned again in this session: the bucket is pruned once.
				Agio.db.houseLatest[BUCKET][KEY_LATE] = Reading(650, NOW - 200 * DAY)
				AssertEq(HouseLatest.PruneAll(), 2, "the second pass visits the same two buckets")
				AssertEq(Agio.db.houseLatest[BUCKET][KEY_LATE] ~= nil, true, "a bucket already pruned this session is not pruned again")

				-- A new session (ResetForTests) prunes the bucket again.
				HouseLatest.ResetForTests()
				HouseLatest.PruneAll()
				AssertEq(Agio.db.houseLatest[BUCKET][KEY_LATE], nil, "a new session prunes the bucket again")
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	Test("House latest retention: PruneAll visits nothing when no readings are saved", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			AssertEq(HouseLatest.PruneAll(), 0, "no saved bucket table: nothing is visited")
			Agio.db.houseLatest = {}
			AssertEq(HouseLatest.PruneAll(), 0, "an empty saved table: nothing is visited")
		end)
		HouseLatest.ResetForTests()
	end)

end
