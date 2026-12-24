-- Offline tests of the shared reorder drag of the configuration window (Agio.UI.ConfigColumns.NewReorder, used by the
-- tooltip lines; the columns block reorders with its list arrows), and source guards of its users and of the Auction House offer columns
-- (Agio/UI/Config/ConfigAH.lua, which reads the Agio_AH module only). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	if not (Agio.UI and Agio.UI.ConfigColumns and Agio.UI.ConfigColumns.NewReorder) then
		assert(loadfile("Agio/UI/Config/ConfigColumns.lua"))()
	end
	local NewReorder = Agio.UI.ConfigColumns.NewReorder

	-- A session wired to recording stubs: every paint phase, move and settle is written to `log`.
	local function Recorder(opts)
		local log = {}
		local settle = nil
		if not (opts and opts.noSettle) then
			settle = function() log[#log + 1] = "settle" end
		end
		local session = NewReorder({
			paint = function(phase) log[#log + 1] = "paint:" .. phase end,
			move = function(src, dst) log[#log + 1] = "move:" .. src .. ">" .. dst end,
			settle = settle,
		})
		return session, log
	end

	local function Joined(log)
		return table.concat(log, " ")
	end

	-- Empties the recorded calls in place (the session writes to this same table).
	local function Clear(log)
		for i = #log, 1, -1 do log[i] = nil end
	end

	-- Runs `fn` with the client's mouse state replaced, and restores it afterwards.
	local function WithMouse(down, fn)
		local prev = _G.IsMouseButtonDown
		_G.IsMouseButtonDown = function() return down end
		local ok, err = pcall(fn)
		_G.IsMouseButtonDown = prev
		if not ok then error(err, 0) end
	end

	Test("Reorder: a press, a real move and a release commit one move, with the paint phases and the settle in order", function()
		local s, log = Recorder()
		s.Begin(2, 10)
		AssertEq(s.Active(), true, "a press starts the drag")
		AssertEq(s.From(), 2, "the pressed position is the source")
		AssertEq(s.PressX(), 10, "the press offset is kept")
		s.Track(4, true)
		AssertEq(s.Target(), 4, "the cursor position is the target")
		AssertEq(s.Moved(), true, "a real move is recorded")
		s.Finish(true)
		AssertEq(Joined(log), "paint:begin paint:track paint:end move:2>4 settle", "begin, track, end, the move, then settle")
		AssertEq(s.Active(), false, "the drag is over")
	end)

	Test("Reorder: a press that stays on its own position moves nothing, and settle still runs", function()
		local s, log = Recorder()
		s.Begin(3, nil)
		s.Track(3, false)
		s.Finish(true)
		AssertEq(Joined(log), "paint:begin paint:track paint:end settle", "no move without a real move")
	end)

	Test("Reorder: a drag that comes back to its own position after a move does not move anything", function()
		local s, log = Recorder()
		s.Begin(1, nil)
		s.Track(3, true)
		s.Track(1, false)
		s.Finish(true)
		AssertEq(Joined(log):find("move:", 1, true), nil, "target equal to the source is no move")
	end)

	Test("Reorder: a cancelled end (the list hides) never moves, whatever the cursor did", function()
		local s, log = Recorder()
		s.Begin(1, nil)
		s.Track(5, true)
		s.Finish(false)
		AssertEq(Joined(log), "paint:begin paint:track paint:end settle", "Finish(false) paints, settles and moves nothing")
	end)

	Test("Reorder: Finish with no drag on does nothing at all", function()
		local s, log = Recorder()
		s.Finish(true)
		s.Track(2, true)
		AssertEq(#log, 0, "no call without a drag")
		AssertEq(s.Active(), false, "a track without a press starts nothing")
	end)

	Test("Reorder: Reset drops the drag with no paint, no move and no settle", function()
		local s, log = Recorder()
		s.Begin(2, 5)
		Clear(log)
		s.Track(4, true)
		Clear(log)
		s.Reset()
		AssertEq(s.Active(), false, "reset ends the drag")
		AssertEq(s.PressX(), nil, "the press offset is dropped")
		AssertEq(s.Moved(), false, "the move flag is dropped")
		AssertEq(#log, 0, "reset itself paints and moves nothing")
	end)

	Test("Reorder: Poll with the button released ends the drag as a commit (a missed mouse-up)", function()
		local s, log = Recorder()
		s.Begin(1, nil)
		s.Track(2, true)
		Clear(log)
		WithMouse(false, function()
			s.Poll(function() error("locate must not run once the button is up") end)
		end)
		AssertEq(Joined(log), "paint:end move:1>2 settle", "the release commits the move")
	end)

	Test("Reorder: Poll with the button held tracks the position it locates, and a nil locate changes nothing", function()
		local s, log = Recorder()
		s.Begin(1, 100)
		Clear(log)
		WithMouse(true, function()
			s.Poll(function() return nil end)
			AssertEq(s.Target(), 1, "a cursor the client cannot read keeps the target")
			s.Poll(function() return 3, true end)
		end)
		AssertEq(s.Target(), 3, "the located position is the target")
		AssertEq(s.Moved(), true, "the located move is recorded")
		AssertEq(Joined(log), "paint:track", "one repaint for the track, none for the nil locate")
	end)

	Test("Reorder: Poll without a drag never calls locate", function()
		local s = Recorder()
		WithMouse(true, function()
			s.Poll(function() error("locate must not run without a drag") end)
		end)
		AssertEq(s.Active(), false, "still no drag")
	end)

	Test("Reorder: the settle is optional, a session without one still commits", function()
		local s, log = Recorder({ noSettle = true })
		s.Begin(1, nil)
		s.Track(2, true)
		s.Finish(true)
		AssertEq(Joined(log), "paint:begin paint:track paint:end move:1>2", "the move runs with no settle")
	end)

	-- ---------------------------------------------------------------------------
	-- Source guards: the tooltip lines and the columns block use the session; the offer columns read the Agio_AH module.
	-- ---------------------------------------------------------------------------

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end

	Test("Reorder: the tooltip lines and the columns block hold the session, and no loose drag locals are left", function()
		local columns = ReadSource("Agio/UI/Config/ConfigColumns.lua")
		local tooltips = ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		-- The session is defined in ConfigColumns and created by both the tooltip lines and the columns block's lines.
		local _, definitions = columns:gsub("function ConfigColumns%.NewReorder%(", "")
		local _, mentions = columns:gsub("NewReorder%(", "")
		AssertEq(mentions - definitions, 1, "the columns block creates one session for its lines")
		AssertTrue(columns:find("drag = ConfigColumns.NewReorder({", 1, true) ~= nil, "the columns block creates its session")
		AssertTrue(tooltips:find("drag = Agio.UI.ConfigColumns.NewReorder({", 1, true) ~= nil, "the tooltip lines create their session")
		for _, pair in ipairs({ { "ConfigColumns", columns }, { "ConfigTooltips", tooltips } }) do
			local name, src = pair[1], pair[2]
			for _, old in ipairs({ "dragFrom", "dragTarget", "dragMoved", "dragPressRelX", "dragFromIdx", "dragTargetIdx", "FinishDrag" }) do
				AssertEq(src:find(old, 1, true), nil, name .. " keeps no loose " .. old .. ": the session holds the drag")
			end
		end
	end)

	Test("Reorder: the Auction House offer columns keep no copy of the module's catalog in the configuration page", function()
		local ah = ReadSource("Agio/UI/Config/ConfigAH.lua")
		AssertEq(ah:find("FALLBACK_OFFER", 1, true), nil, "no fallback copy of the offer columns")
		AssertEq(ah:find("Agio.db.offerColumns", 1, true), nil, "the page writes no offer column preference itself")
		AssertEq(ah:find("Agio.db.offerColumnOrder", 1, true), nil, "the page writes no offer column order itself")
		AssertTrue(ah:find('if not Agio.Modules.Has("ah") then return end', 1, true) ~= nil,
			"the Columns page is built only while Agio_AH runs")
	end)
end
