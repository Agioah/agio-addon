-- Offline tests of the valuable loot alert (Agio.LootAlert, Agio_Farm/Core/LootAlert.lua) and of the curated sounds it plays
-- (Agio.Sounds, Agio_Farm/Core/Sounds.lua): on by default with a 50 gold threshold, the threshold on the whole stack (unit value times quantity), the valuation
-- of the farm (farmValueMode), one sound per stack with a 0.5 s interval, money records are not alerts, the chosen sound with
-- the default for a saved id that is no longer in the catalog (logged once), and the catalog: the SOUNDKIT names the client
-- lacks are left out, the raw SoundKit ids and files are always listed, every entry has es and en labels, and every sound plays
-- on the Master channel. The alert fires only while the farm session records loot: no sound when the session is idle or paused
-- (the skip is logged at debug with its reason). The alert draws no plate: its animation is the most valuable line of the farm
-- widget (Agio.PriciestAnim), tested here on its own (the line's animation groups) and with the widget in farm_ui.lua.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/loot_alert.lua"))()(Test, AssertEq, AssertTrue)
-- The client's PlaySound, PlaySoundFile, GetTime, SOUNDKIT and the price reads are stubbed here and restored afterwards; the
-- animation is a recorder in place of the frames.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Alert = Agio.LootAlert
	local Sounds = Agio.Sounds
	local FarmSession = Agio.FarmSession
	local EVENTS = Agio.Contracts.EVENTS

	local ITEM = "i:9001"
	local OTHER = "i:9002"

	-- The client's SOUNDKIT ids used by these tests (the real table has them all; here only the ones the tests need).
	local KIT = { LOOT_WINDOW_COIN_SOUND = 120, READY_CHECK = 8960, RAID_WARNING = 8959 }

	-- Runs fn with a fresh database, the alert preferences as given, the price reads and the client stubs in place. The
	-- clock starts at 100 s; `clock.now` moves it. `plays` collects one record per call of PlaySound or PlaySoundFile:
	-- { fn = "PlaySound" | "PlaySoundFile", id = <the SoundKit id or file>, channel = <the channel given> }.
	local function World(opts, fn)
		local savedDb, savedTwDb, savedFarmDb = _G.AgioDB, Agio.db, _G.AgioFarmDB
		local savedPlay, savedPlayFile, savedGetTime, savedKit = _G.PlaySound, _G.PlaySoundFile, _G.GetTime, _G.SOUNDKIT
		local savedRef, savedVendor = Agio.PriceEngine.GetReference, Agio.PriceEngine.GetVendorInfo
		local savedDescribe = Agio.Disenchant.Describe
		local savedLineAnim = Agio.PriciestAnim.Play
		local clock = { now = 100 }
		local plays = {}
		local shows = {}
		local prices = { ref = {}, vendor = {} }
		_G.AgioDB = nil
		_G.AgioFarmDB = nil
		Agio.db = nil
		Agio.Config.Init()
		-- The farm session runs unless opts.session says "idle" or "paused" (a session that runs is started, a paused one is
		-- started and paused).
		Agio.FarmSession.ResetForTests()
		if opts.session ~= "idle" then
			AssertEq(Agio.FarmSession.Start("user"), true, "the test session starts")
			if opts.session == "paused" then
				AssertEq(Agio.FarmSession.Pause(), true, "the test session pauses")
			end
		end
		-- The line's animation is a recorder in place of the frames: a call is a new most valuable item the widget animates. The
		-- alert never calls it, so a valuable stack leaves `shows` empty.
		Agio.PriciestAnim.Play = function(style)
			shows[#shows + 1] = { style = Agio.PriciestAnim.StyleOf(style) }
			return true
		end
		-- Only the given preferences are set: with none given, the schema defaults are in place (the off-by-default test).
		if opts.enabled ~= nil then
			Agio.Config.Set("farmLootAlertEnabled", opts.enabled == true)
		end
		if opts.threshold ~= nil then
			Agio.Config.Set("farmLootAlertThreshold", opts.threshold)
		end
		if opts.sound ~= nil then
			Agio.Config.Set("farmLootAlertSound", opts.sound)
		end
		if opts.mode ~= nil then
			Agio.Config.Set("farmValueMode", opts.mode)
		end
		-- The fallback of a removed saved id is logged once per session: each world starts with it not yet logged.
		Sounds.ResetForTests()
		_G.GetTime = function() return clock.now end
		_G.SOUNDKIT = KIT
		_G.PlaySound = function(id, channel)
			plays[#plays + 1] = { fn = "PlaySound", id = id, channel = channel }
			return true, 1
		end
		_G.PlaySoundFile = function(file, channel)
			plays[#plays + 1] = { fn = "PlaySoundFile", id = file, channel = channel }
			return true, 1
		end
		Agio.PriceEngine.GetReference = function(key) return prices.ref[key] end
		Agio.PriceEngine.GetVendorInfo = function(key) return { sell = prices.vendor[key] or 0, buy = 0 } end
		Agio.Disenchant.Describe = function() return { value = 0 } end
		Alert.ResetForTests()
		local env = { clock = clock, plays = plays, shows = shows, prices = prices }
		local ok, err = pcall(fn, env)
		Alert.ResetForTests()
		Agio.FarmSession.ResetForTests()
		Sounds.ResetForTests()
		Agio.PriciestAnim.Play = savedLineAnim
		_G.PlaySound, _G.PlaySoundFile, _G.GetTime, _G.SOUNDKIT = savedPlay, savedPlayFile, savedGetTime, savedKit
		Agio.PriceEngine.GetReference, Agio.PriceEngine.GetVendorInfo = savedRef, savedVendor
		Agio.Disenchant.Describe = savedDescribe
		_G.AgioDB, Agio.db, _G.AgioFarmDB = savedDb, savedTwDb, savedFarmDb
		if not ok then
			error(err, 0)
		end
	end

	-- A loot record as the loot feed announces it: one item stack.
	local function Stack(itemKey, qty)
		return {
			kind = "item",
			itemKey = itemKey,
			link = "|Hitem:9001|h[Test Item]|h",
			qty = qty,
			source = "chat",
			context = "chat",
			time = 0,
		}
	end

	local function Loot(record)
		Agio.Events.Emit(EVENTS.LOOT_RECORDED, record)
	end

	-- The log lines of fn: { level, evt, data } in order.
	local function CaptureLog(fn)
		local lines = {}
		local saved = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			lines[#lines + 1] = { level = level, evt = evt, data = data }
			return saved(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = saved
		if not ok then
			error(err, 0)
		end
		return lines
	end

	-- The number of catalog entries the client can play: the 22 raw ids and files, and the SOUNDKIT names of KIT (3 of 20).
	local PLAYABLE_ENTRIES = 25

	Test("loot alert: on by default with a 50 gold threshold; a stack above it plays, one below it does not", function()
		World({}, function(env)
			AssertEq(Agio.Config.Get("farmLootAlertEnabled"), true, "the alert is on by default")
			AssertEq(Agio.Config.Get("farmLootAlertThreshold"), 500000, "the default threshold is 50 gold")
			AssertEq(Agio.Config.Get("farmLootAlertSound"), "LOOT_WINDOW_COIN_SOUND", "the default sound is the coin sound")
			env.prices.ref[ITEM] = 600000
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "a stack of 60 gold plays by default")
		end)
		World({}, function(env)
			env.prices.ref[ITEM] = 400000
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 0, "a stack of 40 gold does not play by default")
		end)
	end)

	Test("loot alert: the threshold compares the whole stack, unit value times quantity", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[ITEM] = 10000
			-- 5 units of 1 gold: 50000 copper, equal to the threshold: not worth more than it.
			Loot(Stack(ITEM, 5))
			AssertEq(#env.plays, 0, "a stack equal to the threshold does not play")
			env.clock.now = env.clock.now + 1
			-- 6 units: 60000 copper, above the threshold: plays once.
			Loot(Stack(ITEM, 6))
			AssertEq(#env.plays, 1, "a stack above the threshold plays once")
			AssertEq(env.plays[1].id, KIT.LOOT_WINDOW_COIN_SOUND, "the default sound plays")
			AssertEq(env.plays[1].channel, "Master", "the default sound plays on the Master channel")
			env.clock.now = env.clock.now + 1
			-- A single unit of 4 gold 99 silver: below the threshold, nothing plays.
			env.prices.ref[OTHER] = 49900
			Loot(Stack(OTHER, 1))
			AssertEq(#env.plays, 1, "a stack below the threshold does not play")
		end)
	end)

	Test("loot alert: the value is the farm's own valuation (farmValueMode), not a copy of it", function()
		World({ enabled = true, threshold = 50000, mode = "auction" }, function(env)
			env.prices.ref[ITEM] = 10000
			env.prices.vendor[ITEM] = 60000
			AssertEq(Alert.StackValue(ITEM, 1), FarmSession.UnitValue(ITEM), "the alert reads the session's unit value")
			AssertEq(Alert.StackValue(ITEM, 3), FarmSession.UnitValue(ITEM) * 3, "the stack value is the unit value times the quantity")
			-- Auction mode: the vendor price (60000) is not the value; 10000 is below the threshold.
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 0, "auction mode values the stack on the auction price only")
			env.clock.now = env.clock.now + 1
			Agio.Config.Set("farmValueMode", "vendor")
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "vendor mode values the same stack on the vendor price and plays")
			env.clock.now = env.clock.now + 1
			Agio.Config.Set("farmValueMode", "best")
			env.prices.vendor[OTHER] = 0
			env.prices.ref[OTHER] = 0
			Loot(Stack(OTHER, 1))
			AssertEq(#env.plays, 1, "an item with no price in the farm's valuation does not play")
		end)
	end)

	Test("loot alert: one sound per stack, at most one per 0.5 s", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[ITEM] = 100000
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "the first valuable stack plays")
			env.clock.now = env.clock.now + 0.2
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "a second stack within 0.5 s is throttled")
			env.clock.now = env.clock.now + 0.4
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 2, "a stack 0.6 s after the last sound plays again")
		end)
	end)

	Test("loot alert: a stack below the threshold does not start the interval", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[OTHER] = 100
			env.prices.ref[ITEM] = 100000
			Loot(Stack(OTHER, 1))
			AssertEq(#env.plays, 0, "the cheap stack plays nothing")
			env.clock.now = env.clock.now + 0.1
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "a valuable stack right after a cheap one still plays")
		end)
	end)

	Test("loot alert: a throttled stack is logged at debug with ids and copper only", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[ITEM] = 100000
			local lines = CaptureLog(function()
				Loot(Stack(ITEM, 2))
				env.clock.now = env.clock.now + 0.1
				Loot(Stack(ITEM, 2))
			end)
			local played, throttled = nil, nil
			for i = 1, #lines do
				if lines[i].evt == "farm.alert.played" then played = lines[i] end
				if lines[i].evt == "farm.alert.throttled" then throttled = lines[i] end
			end
			AssertTrue(played ~= nil and played.level == "debug", "the sound is logged at debug")
			AssertEq(played.data.itemId, 9001, "the log carries the item id")
			AssertEq(played.data.copper, 200000, "the log carries the stack value in copper")
			AssertTrue(played.data.itemKey == nil and played.data.link == nil, "the log carries no item name or link")
			AssertTrue(throttled ~= nil and throttled.level == "debug", "the throttled stack is logged at debug")
		end)
	end)

	Test("loot alert: money records are not alerts", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			Loot({ kind = "money", copper = 900000, source = "wallet", context = "chat", time = 0 })
			AssertEq(#env.plays, 0, "a money record never plays the alert")
		end)
	end)

	Test("loot alert: the chosen sound plays; an unknown saved name plays the default", function()
		World({ enabled = true, threshold = 50000, sound = "READY_CHECK" }, function(env)
			env.prices.ref[ITEM] = 100000
			Loot(Stack(ITEM, 1))
			AssertEq(env.plays[1].id, KIT.READY_CHECK, "the chosen sound plays")
			AssertEq(env.plays[1].channel, "Master", "the chosen sound plays on the Master channel")
			Agio.Config.Set("farmLootAlertSound", "NOT_A_CLIENT_SOUND")
			env.clock.now = env.clock.now + 1
			Loot(Stack(ITEM, 1))
			AssertEq(env.plays[2].id, KIT.LOOT_WINDOW_COIN_SOUND, "an unknown name plays the default")
		end)
	end)

	Test("loot alert: a removed saved id falls back to the default and the fallback is logged once", function()
		World({ enabled = true, threshold = 50000, sound = "IG_BACKPACK_OPEN" }, function(env)
			env.prices.ref[ITEM] = 100000
			local lines = CaptureLog(function()
				Loot(Stack(ITEM, 1))
				env.clock.now = env.clock.now + 1
				Loot(Stack(ITEM, 1))
			end)
			AssertEq(env.plays[1].id, KIT.LOOT_WINDOW_COIN_SOUND, "the removed id plays the default sound")
			AssertEq(env.plays[2].id, KIT.LOOT_WINDOW_COIN_SOUND, "the default keeps playing on the next alert")
			local fallbacks, first = 0, nil
			for i = 1, #lines do
				if lines[i].evt == "sound.fallback" then
					fallbacks = fallbacks + 1
					first = first or lines[i]
				end
			end
			AssertEq(fallbacks, 1, "the fallback is logged once, not on every alert")
			AssertEq(first.level, "info", "the fallback is logged at info")
			AssertEq(first.data.sound, "IG_BACKPACK_OPEN", "the log names the saved id")
			AssertEq(first.data.fallback, Sounds.DEFAULT, "the log names the default it falls back to")
			AssertEq(Sounds.Label(Sounds.OrDefault("IG_BACKPACK_OPEN")), Sounds.Label(Sounds.DEFAULT), "the selector shows the default")
			AssertEq(Sounds.Play("IG_BACKPACK_OPEN"), false, "a removed id is not played")
			AssertEq(Sounds.Find("IG_BACKPACK_OPEN"), nil, "the removed id is not in the catalog")
			AssertEq(Sounds.Find("GS_TITLE_OPTION_OK"), nil, "an old UI click is not in the catalog")
		end)
	end)

	Test("sounds: Play returns the client's own willPlay; no answer plays, a refusal and an error do not", function()
		World({ enabled = true }, function(env)
			local mode = "refuse"
			_G.PlaySound = function(id, channel)
				env.plays[#env.plays + 1] = { fn = "PlaySound", id = id, channel = channel }
				if mode == "refuse" then
					return false, 0
				elseif mode == "raise" then
					error("client failure")
				elseif mode == "silent" then
					return
				end
				return true, 1
			end
			AssertEq(Sounds.Play("READY_CHECK"), false, "the client answers willPlay = false: the sound is not played")
			mode = "silent"
			AssertEq(Sounds.Play("READY_CHECK"), true, "the client answers nothing and does not raise: played")
			mode = "raise"
			AssertEq(Sounds.Play("READY_CHECK"), false, "the client raises: not played")
			mode = "accept"
			AssertEq(Sounds.Play("READY_CHECK"), true, "the client answers willPlay = true: played")
		end)
	end)

	Test("sounds: raw SoundKit ids and files play on the Master channel", function()
		World({ enabled = true }, function(env)
			AssertEq(Sounds.Play("KIT_416"), true, "a raw SoundKit entry is accepted by the client")
			AssertEq(env.plays[#env.plays].fn, "PlaySound", "a raw SoundKit id goes to PlaySound")
			AssertEq(env.plays[#env.plays].id, 416, "the raw SoundKit id is passed as is")
			AssertEq(env.plays[#env.plays].channel, "Master", "a raw SoundKit id plays on the Master channel")
			AssertEq(Sounds.Play("FILE_1778483"), true, "a sound file is accepted by the client")
			AssertEq(env.plays[#env.plays].fn, "PlaySoundFile", "a file goes to PlaySoundFile")
			AssertEq(env.plays[#env.plays].id, 1778483, "the FileDataID is passed as is")
			AssertEq(env.plays[#env.plays].channel, "Master", "a file plays on the Master channel")
			AssertEq(Sounds.Play("READY_CHECK"), true, "a SOUNDKIT name plays")
			AssertEq(env.plays[#env.plays].fn, "PlaySound", "a SOUNDKIT name goes to PlaySound")
			AssertEq(env.plays[#env.plays].id, KIT.READY_CHECK, "a SOUNDKIT name plays its id")
			AssertEq(env.plays[#env.plays].channel, "Master", "a SOUNDKIT name plays on the Master channel")
		end)
	end)

	Test("sounds: a SOUNDKIT name the client lacks is not played and is logged", function()
		World({ enabled = true }, function(env)
			local lines = CaptureLog(function()
				AssertEq(Sounds.Play("UI_EPICLOOT_TOAST"), false, "a catalog name the client lacks is not played")
			end)
			AssertEq(#env.plays, 0, "PlaySound is not called for a name the client lacks")
			AssertEq(lines[#lines].evt, "sound.unavailable", "the refusal is logged as unavailable")
			AssertEq(lines[#lines].level, "warn", "the refusal is a warning")
		end)
	end)

	Test("sounds: the catalog leaves out SOUNDKIT names the client lacks and keeps raw ids and files", function()
		World({ enabled = true }, function()
			local entries = Sounds.Entries()
			AssertEq(#entries, PLAYABLE_ENTRIES, "the entries the client can play are listed")
			AssertEq(entries[1].id, "LOOT_WINDOW_COIN_SOUND", "the picker order starts with the epic loot group")
			AssertEq(entries[1].label, Agio.Strings.T("sounds", "sound.coins"), "the label is the translated text")
			local listed = {}
			for i = 1, #entries do
				listed[entries[i].id] = true
			end
			AssertTrue(listed.READY_CHECK, "a SOUNDKIT name the client has is listed")
			AssertTrue(listed.KIT_416 and listed.KIT_888, "a raw SoundKit id is always listed")
			AssertTrue(listed.FILE_1778483 and listed.FILE_554922, "a sound file is always listed")
			AssertEq(listed.UI_EPICLOOT_TOAST, nil, "a SOUNDKIT name the client lacks is left out")
			AssertEq(listed.RAID_BOSS_EMOTE_WARNING, nil, "another SOUNDKIT name the client lacks is left out")
			AssertTrue(Sounds.Known("READY_CHECK"), "a catalog name the client has is known")
			AssertTrue(Sounds.Known("KIT_416") and Sounds.Known("FILE_1778483"), "raw ids and files are known")
			AssertEq(Sounds.Known("UI_EPICLOOT_TOAST"), false, "a SOUNDKIT name the client lacks is not known")
			AssertEq(Sounds.Known("NOT_A_CLIENT_SOUND"), false, "a name outside the catalog is not known")
			AssertEq(Sounds.OrDefault("RAID_WARNING"), "RAID_WARNING", "OrDefault keeps a playable id")
			AssertEq(Sounds.OrDefault(nil), Sounds.DEFAULT, "OrDefault reads a missing value as the default")
		end)
	end)

	Test("sounds: the catalog is Agio_Farm code, loaded before LootAlert in its TOC and absent from the core TOC", function()
		local function Read(path)
			local f = assert(io.open(path, "r"), "cannot open " .. path)
			local text = f:read("*a")
			f:close()
			return text
		end
		local farmToc = Read("Agio_Farm/Agio_Farm.toc")
		local coreToc = Read("Agio/Agio.toc")
		local soundsAt = farmToc:find("Core\\Sounds.lua", 1, true)
		local alertAt = farmToc:find("Core\\LootAlert.lua", 1, true)
		AssertTrue(soundsAt ~= nil, "Agio_Farm.toc lists Core\\Sounds.lua")
		AssertTrue(alertAt ~= nil and soundsAt < alertAt, "Sounds.lua loads before LootAlert.lua")
		AssertEq(coreToc:find("Sounds.lua", 1, true), nil, "the core TOC does not list the sound catalog")
	end)

	Test("sounds: the catalog order is Epic loot, Alerts, Funny", function()
		local position = {}
		for i = 1, #Sounds.CATALOG do
			position[Sounds.CATALOG[i].id] = i
		end
		AssertTrue(position.LOOT_WINDOW_COIN_SOUND < position.KIT_888, "epic loot starts the picker")
		AssertTrue(position.KIT_888 < position.READY_CHECK, "the alerts follow the epic loot group")
		AssertTrue(position.ALARM_CLOCK_WARNING_2 < position.KIT_416, "the funny group comes last")
	end)

	Test("sounds: every catalog entry has one source, a unique id and es and en labels", function()
		local seen, usedLabel = {}, {}
		for i = 1, #Sounds.CATALOG do
			local entry = Sounds.CATALOG[i]
			AssertTrue(type(entry.id) == "string" and seen[entry.id] == nil, "the id is a unique string: " .. tostring(entry.id))
			seen[entry.id] = true
			local sources = (entry.kit and 1 or 0) + (entry.kitId and 1 or 0) + (entry.file and 1 or 0)
			AssertEq(sources, 1, "one source for " .. entry.id)
			if entry.kit then
				AssertEq(entry.id, entry.kit, "a SOUNDKIT entry keeps its name as id: " .. entry.id)
			end
			if entry.kitId then
				AssertEq(entry.id, "KIT_" .. entry.kitId, "a raw SoundKit id is named KIT_<id>: " .. entry.id)
			end
			if entry.file then
				AssertEq(entry.id, "FILE_" .. entry.file, "a file is named FILE_<id>: " .. entry.id)
			end
			local label = Sounds.LABELS[entry.label]
			AssertTrue(type(label) == "table" and type(label.es) == "string" and label.es ~= "",
				"the Spanish label of " .. entry.id)
			AssertTrue(type(label) == "table" and type(label.en) == "string" and label.en ~= "",
				"the English label of " .. entry.id)
			usedLabel[entry.label] = true
		end
		for key in pairs(Sounds.LABELS) do
			AssertTrue(usedLabel[key], "the label " .. key .. " belongs to a catalog entry")
		end
		AssertTrue(Agio.Strings.T("sounds", "sound.coins") ~= "sound.coins", "the labels are registered in the string registry")
	end)

	-- The farm.alert.skipped record of a log list (nil when there is none): its level and its reason.
	local function Skipped(lines)
		for i = 1, #lines do
			if lines[i].evt == "farm.alert.skipped" then
				return lines[i]
			end
		end
		return nil
	end

	Test("loot alert: no sound and no animation while the farm session is idle", function()
		World({ enabled = true, threshold = 50000, session = "idle" }, function(env)
			env.prices.ref[ITEM] = 100000
			local lines = CaptureLog(function()
				Loot(Stack(ITEM, 1))
			end)
			AssertEq(#env.plays, 0, "no sound while the session is idle")
			AssertEq(#env.shows, 0, "no animation while the session is idle")
			local skip = Skipped(lines)
			AssertTrue(skip ~= nil and skip.level == "debug", "the skip is logged at debug")
			AssertEq(skip.data.reason, "idle", "the skip reason is idle")
			AssertEq(skip.data.itemId, 9001, "the skip log carries the item id")
		end)
	end)

	Test("loot alert: no sound and no animation while the farm session is paused", function()
		World({ enabled = true, threshold = 50000, session = "paused" }, function(env)
			env.prices.ref[ITEM] = 100000
			local lines = CaptureLog(function()
				Loot(Stack(ITEM, 1))
			end)
			AssertEq(#env.plays, 0, "no sound while the session is paused")
			AssertEq(#env.shows, 0, "no animation while the session is paused")
			AssertEq(Skipped(lines).data.reason, "paused", "the skip reason is paused")
		end)
	end)

	Test("loot alert: pausing silences the alert and resuming brings it back", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[ITEM] = 100000
			AssertEq(Agio.FarmSession.Pause(), true, "the session pauses")
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 0, "no sound while paused")
			AssertEq(#env.shows, 0, "no line animation while paused")
			env.clock.now = env.clock.now + 1
			AssertEq(Agio.FarmSession.Resume(), true, "the session resumes")
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "the sound plays again once recording")
			AssertEq(#env.shows, 0, "the alert itself draws no animation, also once recording")
		end)
	end)

	Test("loot alert: while recording, the sound plays and the alert draws no animation of its own", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			env.prices.ref[ITEM] = 100000
			Loot(Stack(ITEM, 2))
			AssertEq(#env.plays, 1, "the sound plays while recording")
			AssertEq(#env.shows, 0, "the alert starts no animation: the most valuable line animates when it shows a new item")
			-- A stack inside the 0.5 s interval is throttled: no sound.
			env.clock.now = env.clock.now + 0.2
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "a throttled stack plays no sound")
			AssertEq(#env.shows, 0, "and no animation")
		end)
	end)

	Test("preferences: the threshold is clamped to its bounds and stored in copper", function()
		World({ enabled = true }, function()
			Agio.Config.Set("farmLootAlertThreshold", -5)
			AssertEq(Agio.Config.Get("farmLootAlertThreshold"), 0, "a negative threshold is clamped to 0")
			Agio.Config.Set("farmLootAlertThreshold", 123456.4)
			AssertEq(Agio.Config.Get("farmLootAlertThreshold"), 123456, "the threshold is whole copper")
			Agio.Config.Set("farmLootAlertThreshold", 1e15)
			AssertEq(Agio.Config.Get("farmLootAlertThreshold"), 1000000000, "a huge threshold is clamped to the maximum")
		end)
	end)

	-- The animation styles of the most valuable line (the preference farmLootAlertAnim, Agio.PriciestAnim.STYLE_IDS).
	local STYLES = { "pulse", "flash", "rise", "none" }

	Test("loot alert animation: the default is pulse, the current animation", function()
		World({}, function()
			AssertEq(Agio.Config.Get("farmLootAlertAnim"), "pulse", "the default animation is pulse")
			AssertEq(Alert.AnimStyle(), "pulse", "the default reads as pulse")
		end)
	end)

	Test("loot alert animation: an unknown saved value reads as pulse", function()
		World({}, function()
			Agio.Config.Set("farmLootAlertAnim", "spin")
			AssertEq(Alert.AnimStyle(), "pulse", "an unknown name reads as pulse")
			AssertEq(Agio.PriciestAnim.StyleOf(nil), "pulse", "a missing value reads as pulse")
			AssertEq(Agio.PriciestAnim.StyleOf(42), "pulse", "a value of another type reads as pulse")
			for i = 1, #STYLES do
				AssertEq(Agio.PriciestAnim.StyleOf(STYLES[i]), STYLES[i], "a known style reads as itself: " .. STYLES[i])
			end
			AssertEq(Agio.PriciestAnim.StyleOf("still"), "pulse", "the removed still no longer reads as a style: it reads as pulse")
		end)
	end)

	Test("loot alert animation: none plays the sound and no animation of its own", function()
		World({ enabled = true, threshold = 50000 }, function(env)
			Agio.Config.Set("farmLootAlertAnim", "none")
			env.prices.ref[ITEM] = 100000
			Loot(Stack(ITEM, 1))
			AssertEq(#env.plays, 1, "the sound plays with the none animation")
			AssertEq(#env.shows, 0, "the alert starts no line animation with the none style")
			AssertEq(Agio.PriciestAnim.Plan("none", true).animated, false, "the plan of none does not move the line")
		end)
	end)

	Test("loot alert animation: uiAnimationsEnabled off makes pulse, flash and rise play nothing; none never moves", function()
		World({}, function()
			Agio.Config.Set("uiAnimationsEnabled", false)
			for i = 1, #STYLES do
				AssertEq(Agio.PriciestAnim.Plan(STYLES[i]).animated, false, "with the animations off, " .. STYLES[i] .. " does not move")
			end
			Agio.Config.Set("uiAnimationsEnabled", true)
			AssertEq(Agio.PriciestAnim.Plan("pulse").animated, true, "with the animations on, pulse moves")
			AssertEq(Agio.PriciestAnim.Plan("flash").animated, true, "with the animations on, flash moves")
			AssertEq(Agio.PriciestAnim.Plan("rise").animated, true, "with the animations on, rise moves")
			AssertEq(Agio.PriciestAnim.Plan("none").animated, false, "none never moves")
			AssertEq(Agio.PriciestAnim.Plan("rise", false).animated, false, "an explicit off makes rise play nothing")
		end)
	end)

	Test("loot alert animation: the schema lists the line's styles in the same order", function()
		local choices = Agio.ConfigSchema.BY_KEY.farmLootAlertAnim.choices
		AssertEq(#choices, #STYLES, "the schema lists every style")
		for i = 1, #STYLES do
			AssertEq(choices[i], STYLES[i], "schema choice " .. i .. " is the line style")
			AssertEq(Agio.PriciestAnim.STYLE_IDS[i], STYLES[i], "STYLE_IDS keeps the order of " .. STYLES[i])
		end
	end)

	-- A frame that keeps its animation groups and the animations of each: the frames the line's animation binds in the client.
	-- The Scale animation has the client's API only (SetScaleFrom, SetScaleTo); noScaleApi drops even those, as a client without them.
	local function FakeFrame(noScaleApi)
		local f = { alpha = 1, shown = true, scale = 1, groups = {} }
		function f:CreateAnimationGroup()
			local g = { played = 0, stopped = 0, anims = {}, scripts = {} }
			function g:CreateAnimation(kind)
				local a = { kind = kind }
				function a.SetOrder(_, v) a.order = v end
				function a.SetDuration(_, v) a.duration = v end
				function a.SetSmoothing(_, v) a.smoothing = v end
				if not noScaleApi then
					function a.SetScaleFrom(_, x, y) a.fromScale, a.fromScaleY = x, y end
					function a.SetScaleTo(_, x, y) a.toScale, a.toScaleY = x, y end
				end
				function a.SetFromAlpha(_, v) a.fromAlpha = v end
				function a.SetToAlpha(_, v) a.toAlpha = v end
				function a.SetOffset(_, _, dy) a.offsetY = dy end
				g.anims[#g.anims + 1] = a
				return a
			end
			function g:SetScript(event, fn) self.scripts[event] = fn end
			function g:Play() self.played = self.played + 1 end
			function g:Stop() self.stopped = self.stopped + 1 end
			f.groups[#f.groups + 1] = g
			return g
		end
		function f:CreateTexture()
			-- The flash texture takes its tint through the skin; its methods do nothing offline.
			return setmetatable({}, { __index = function() return function() end end })
		end
		function f:SetAlpha(a) self.alpha = a end
		function f:SetScale(s) self.scale = s end
		function f:Show() self.shown = true end
		function f:Hide() self.shown = false end
		return f
	end

	-- The group of a frame that holds an animation of the kind, and that animation.
	local function GroupWith(frame, kind)
		for _, g in ipairs(frame.groups) do
			for _, a in ipairs(g.anims) do
				if a.kind == kind then
					return g, a
				end
			end
		end
		return nil, nil
	end

	Test("line animation: each style plays its own group; a rise starts below its place and is placed again when it ends", function()
		local line, flash = FakeFrame(), FakeFrame()
		local placed = {}
		Agio.PriciestAnim.Bind(line, flash, function()
			placed[#placed + 1] = Agio.PriciestAnim.Offset()
		end)
		local ok, err = pcall(function()
			AssertEq(#line.groups, 2, "the line builds the pulse and the rise groups")
			AssertEq(#flash.groups, 1, "the flash frame builds the flash group")
			AssertEq(Agio.PriciestAnim.Play("none"), false, "none plays no group")
			-- pulse: the icon and the name zoom from 0.85 to 1.1
			AssertEq(Agio.PriciestAnim.Play("pulse"), true, "pulse plays")
			local pulse = GroupWith(line, "Scale")
			AssertEq(pulse.played, 1, "the pulse group plays")
			local _, zoom = GroupWith(line, "Scale")
			AssertEq(zoom.fromScale, 0.85, "pulse starts at 0.85")
			AssertEq(zoom.toScale, 1.1, "and peaks at 1.1")
			-- flash: the flash frame shows from no alpha and hides when its group ends
			AssertEq(Agio.PriciestAnim.Play("flash"), true, "flash plays")
			AssertEq(flash.shown, true, "the flash frame is shown")
			AssertEq(flash.alpha, 0, "it starts at no alpha")
			AssertEq(flash.groups[1].played, 1, "the flash group plays")
			AssertEq(pulse.stopped >= 1, true, "a new style stops the running animation first")
			flash.groups[1].scripts.OnFinished()
			AssertEq(flash.shown, false, "the flash hides when its group ends")
			-- rise: the line starts 12 px below its place and is placed again when the animation ends
			AssertEq(Agio.PriciestAnim.Play("rise"), true, "rise plays")
			AssertEq(placed[#placed], -12, "the line starts 12 px below its place")
			local rise, move = GroupWith(line, "Translation")
			AssertEq(move.offsetY, 12, "the rise slides 12 px up into place")
			rise.scripts.OnFinished()
			AssertEq(Agio.PriciestAnim.Offset(), 0, "the offset is back at the place when the rise ends")
			AssertEq(placed[#placed], 0, "and the line is placed again")
		end)
		Agio.PriciestAnim.Bind(nil)
		if not ok then
			error(err, 0)
		end
		AssertEq(Agio.PriciestAnim.Play("pulse"), false, "unbound, no animation plays")
	end)

	Test("line animation: a client whose Scale animation has no SetScaleFrom binds without error and keeps the alpha", function()
		local line, flash = FakeFrame(true), FakeFrame(true)
		local bindOk, bindErr = pcall(Agio.PriciestAnim.Bind, line, flash, function() end)
		AssertEq(bindOk, true, "Bind does not throw when the Scale animation lacks SetScaleFrom: " .. tostring(bindErr))
		local ok, err = pcall(function()
			AssertEq(Agio.PriciestAnim.Play("pulse"), true, "pulse still plays on the alpha")
			local _, zoom = GroupWith(line, "Scale")
			AssertEq(zoom.fromScale, nil, "no scale is set on a Scale animation without the API")
			AssertEq(zoom.toScale, nil, "and none is set to")
			local _, fade = GroupWith(line, "Alpha")
			AssertEq(fade.fromAlpha, 0, "the alpha still fades in from 0")
			AssertEq(fade.toAlpha, 1, "and to 1")
		end)
		Agio.PriciestAnim.Bind(nil)
		if not ok then
			error(err, 0)
		end
	end)

	Test("loot alert test: plays no sound and touches no widget; it plans the chosen animation and logs it", function()
		World({ enabled = false, threshold = 50000, session = "idle", sound = "READY_CHECK" }, function(env)
			Agio.Config.Set("farmLootAlertAnim", "flash")
			local toasts = {}
			local savedNotify = Agio.Kit.Notify
			Agio.Kit.Notify = function(text, kind)
				toasts[#toasts + 1] = { text = text, kind = kind }
			end
			local lines, plan = nil, nil
			local ok, err = pcall(function()
				lines = CaptureLog(function()
					plan = Alert.Test()
				end)
			end)
			Agio.Kit.Notify = savedNotify
			if not ok then
				error(err, 0)
			end
			AssertEq(plan.style, "flash", "the test plans the chosen style")
			AssertEq(plan.animated, true, "and the style animates")
			AssertEq(#env.plays, 0, "the test plays no sound, outside a session and with the alert off")
			AssertEq(#env.shows, 0, "no line animation: the configuration window animates its own preview")
			AssertEq(#toasts, 0, "no toast")
			local logged = nil
			for i = 1, #lines do
				if lines[i].evt == "farm.alert.test" then
					logged = lines[i]
				end
			end
			AssertTrue(logged ~= nil and logged.data.style == "flash" and logged.data.animated == true,
				"the test is logged as farm.alert.test with its style and animation")
		end)
	end)
end
