-- OpenTiming (#269, #71): how long the last opening of the Auction House took, step by step, and what the frames after it
-- cost. Two routes open the window: the auctioneer (AUCTION_HOUSE_SHOW) and Ver subasta (AHFrame.OpenBrowse). An opening
-- is one measure: Begin(route) starts it, Mark(step) ends a step (the time since the mark before), and Finish() ends the
-- synchronous work and starts the watch of the frames. The steps are Agio's own work; the slowest frame is the whole client's
-- (Blizzard's window, the other addons and the drawing included), so the two together tell whose the pause is.
--
-- Memory: collectgarbage("count") before and after the opening, and for each frame of the watch. A frame whose memory fell is
-- one where the client ran a collection, so the slowest frame keeps the drop of its own frame.
--
-- The measure is kept for the error report (Last) and logged once: at warn when it was slow (the steps over 50 ms or a frame
-- over 100 ms), else at info. The watch allocates nothing per frame.
--
-- Debug mode (Agio.LogDebugOn, Core/Log.lua; the debugLogEnabled preference, off by default, in both builds) is the only switch:
-- with it off nothing is measured (no frame, no memory read, no clock read), nothing is logged, and Last/Slowest return nil, so
-- the error report has no timing line. Turning it off during a watch stops the watch at its next frame.
local Agio = _G.Agio or {}
_G.Agio = Agio

local OpenTiming = {}
Agio.OpenTiming = OpenTiming

-- How long the frames are watched after an opening.
OpenTiming.WATCH_SEC = 3
-- A frame over this is counted as a slow frame.
OpenTiming.SLOW_FRAME_MS = 50
-- The steps of Agio over this, or a frame over the next limit, make the line a warning.
OpenTiming.STEPS_WARN_MS = 50
OpenTiming.FRAME_WARN_MS = 100

-- The opening being measured or the last one: { route, open, steps = { { name, ms }, ... }, total, slowestMs, slowestAtSec,
-- slowestDropKB, frames, slowFrames, memBeforeKB, memAfterKB, logged }.
local last = nil
-- The time of the last mark, in milliseconds, and the memory read at it (KB).
local markedAt = 0
local markedMemKB = 0
local watcher = nil
-- Whether the watch's frame script is set on the watcher now.
local watchOn = false
-- Each watch has its own number: a watch whose number is no longer the current one stops and counts nothing.
local watchNo = 0

--- True when the measures run: debug mode is on (Agio.LogDebugOn, the one rule of Core/Log.lua). Off, nothing is measured.
---@return boolean
local function Measuring()
	return Agio.LogDebugOn() == true
end

-- The client's profiler clock: GetTime does not move inside a frame, so it cannot measure a step.
local function NowMs()
	return type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or 0
end

-- The memory the addon uses, in KB (the client's collector count).
local function MemoryKB()
	return type(_G.collectgarbage) == "function" and _G.collectgarbage("count") or 0
end

--- Ends the opening's watch: its frame script is removed (when one is set) and its number goes stale.
local function StopOpeningWatch()
	watchNo = watchNo + 1
	if watchOn and watcher then
		watcher:SetScript("OnUpdate", nil)
		watchOn = false
	end
end

--- Starts the measure of one opening. route is "auctioneer" (AUCTION_HOUSE_SHOW) or "browse" (Ver subasta). A measure still
--- being watched is logged first, so every opening is logged once and none is measured twice. With debug mode off nothing is
--- started: an earlier measure's watch is ended and forgotten.
---@param route string
function OpenTiming.Begin(route)
	if not Measuring() then
		StopOpeningWatch()
		last = nil
		return
	end
	if last and not last.open then
		OpenTiming.Log(last)
	end
	StopOpeningWatch()
	last = {
		route = route == "browse" and "browse" or "auctioneer", open = true, steps = {}, total = 0,
		slowestMs = 0, slowestAtSec = 0, slowestDropKB = 0, frames = 0, slowFrames = 0,
		memBeforeKB = MemoryKB(), memAfterKB = nil, logged = false,
	}
	markedAt = NowMs()
	markedMemKB = last.memBeforeKB
end

--- Ends a step: everything since the last mark (or Begin) counts as `name`. Ignored outside an opening. dropKB is the memory
--- the step gave back on balance: a collection that ran inside the step shows there (an allocation that outweighs it does not).
---@param name string
function OpenTiming.Mark(name)
	if not Measuring() or not last or not last.open then
		return
	end
	local now = NowMs()
	local ms = math.max(0, now - markedAt)
	markedAt = now
	local memKB = MemoryKB()
	local dropKB = math.max(0, markedMemKB - memKB)
	markedMemKB = memKB
	last.steps[#last.steps + 1] = { name = name, ms = ms, dropKB = dropKB }
	last.total = last.total + ms
end

--- Ends the synchronous work of the opening and starts the watch of the frames after it. Ignored outside an opening.
function OpenTiming.Finish()
	if not Measuring() or not last or not last.open then
		return
	end
	last.open = false
	last.memAfterKB = MemoryKB()
	OpenTiming.Watch()
end

--- Counts one frame of the watch. `dropKB` is the memory the client gave back since the frame before (0 when none).
--- Returns true when the watch is over.
---@param elapsed number seconds of the frame
---@param watched number seconds watched before it
---@param dropKB number|nil
---@return boolean over
function OpenTiming.CountFrame(elapsed, watched, dropKB)
	if not last then
		return true
	end
	last.frames = last.frames + 1
	local ms = elapsed * 1000
	if ms > OpenTiming.SLOW_FRAME_MS then
		last.slowFrames = last.slowFrames + 1
	end
	if ms > last.slowestMs then
		last.slowestMs = ms
		last.slowestAtSec = watched
		last.slowestDropKB = dropKB or 0
	end
	return watched + elapsed >= OpenTiming.WATCH_SEC
end

--- Writes the measure of an opening to the log, once: warn when it was slow, else info.
---@param measure table|nil
function OpenTiming.Log(measure)
	if not Measuring() or not measure or measure.open or measure.logged then
		return
	end
	measure.logged = true
	local slow = measure.total > OpenTiming.STEPS_WARN_MS or measure.slowestMs > OpenTiming.FRAME_WARN_MS
	-- The step that gave back the most memory: a collection there is the likely cause of a slow step (or of a slow frame).
	local collectedIn, collectedKB = nil, 0
	for _, step in ipairs(measure.steps) do
		if step.dropKB > collectedKB then
			collectedIn, collectedKB = step.name, step.dropKB
		end
	end
	Agio.Log(slow and "warn" or "info", "ah", "open.timing", "Opening of the Auction House measured", {
		route = measure.route,
		steps = OpenTiming.StepsText(measure),
		stepsMs = math.floor(measure.total + 0.5),
		slowestMs = math.floor(measure.slowestMs + 0.5),
		slowestAtSec = measure.slowestAtSec,
		slowestDropKB = math.floor(measure.slowestDropKB + 0.5),
		slowFrames = measure.slowFrames,
		frames = measure.frames,
		memBeforeKB = math.floor(measure.memBeforeKB + 0.5),
		memAfterKB = math.floor((measure.memAfterKB or 0) + 0.5),
		collectedIn = collectedIn,
		collectedKB = math.floor(collectedKB + 0.5),
	}, math.floor(measure.total + 0.5))
end

--- Watches the frames after the opening and logs the whole measure once, when the watch is over.
function OpenTiming.Watch()
	local measure = last
	if not Measuring() or not measure or measure.open then
		return
	end
	StopOpeningWatch()
	local number = watchNo
	if type(_G.CreateFrame) ~= "function" then
		OpenTiming.Log(measure)
		return
	end
	watcher = watcher or _G.CreateFrame("Frame")
	local watched = 0
	local memory = measure.memAfterKB or 0
	-- The OnUpdate of the watch: no allocation here (the memory read returns a number, the frame counts are fields). It
	-- stops when its watch is replaced, or when debug mode is off (nothing more is read or logged).
	watchOn = true
	watcher:SetScript("OnUpdate", function(self, elapsed)
		if number ~= watchNo or not Measuring() then
			self:SetScript("OnUpdate", nil)
			watchOn = false
			return
		end
		local now = MemoryKB()
		local over = OpenTiming.CountFrame(elapsed, watched, memory - now)
		memory = now
		watched = watched + elapsed
		if over then
			self:SetScript("OnUpdate", nil)
			watchOn = false
			OpenTiming.Log(measure)
		end
	end)
end

--- "house 2, window 14, lists 6": the steps in order, in whole milliseconds.
---@param measure table|nil
---@return string
function OpenTiming.StepsText(measure)
	local out = {}
	for i, step in ipairs(measure and measure.steps or {}) do
		out[i] = string.format("%s %d", step.name, math.floor(step.ms + 0.5))
	end
	return table.concat(out, ", ")
end

--- The last measured opening, or nil when the Auction House was not opened in this session.
---@return table|nil
function OpenTiming.Last()
	if not Measuring() then
		return nil
	end
	return last
end

-- ---------------------------------------------------------------------------
-- Selections: a click on an item row (Buy tab, Ver subasta, Buy lists window). The click is measured as the openings are, with
-- its steps as numbers in a fixed array. After the click the frames are watched for SELECT_WATCH_SEC, and the time Agio spends
-- on the server's answer (the Auction House result events that arrive in that watch) is added to the click. The slowest
-- selection of the session is ranked by the worst of the click, the answer and the slowest frame.
OpenTiming.SELECTION_STEPS = { "offers", "history", "search", "list", "rows", "chart", "event" }
OpenTiming.SELECT_WARN_MS = 50
OpenTiming.SELECT_LOG_GAP_SEC = 10
-- How long the frames are watched after a click.
OpenTiming.SELECT_WATCH_SEC = 2
-- The client events that carry the server's answer to a search or a browse query.
OpenTiming.ANSWER_EVENTS = {
	COMMODITY_SEARCH_RESULTS_UPDATED = true, COMMODITY_SEARCH_RESULTS_ADDED = true,
	ITEM_SEARCH_RESULTS_UPDATED = true, ITEM_SEARCH_RESULTS_ADDED = true,
	AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = true, AUCTION_HOUSE_BROWSE_RESULTS_ADDED = true,
}
local SELECT_STEP_COUNT = #OpenTiming.SELECTION_STEPS

-- The click in progress: its route, its GetTime (the frame it runs in), its steps and its memory.
local selActive = false
local selRoute = nil
local selFrameSec = nil
local selStartMs, selMarkAt, selMemKB = 0, 0, 0
local selMarks = {}
for i = 1, SELECT_STEP_COUNT do selMarks[i] = 0 end
local selClickMs, selClickDropKB = 0, 0
-- The number of the click (each click gets a new one), and whether its watch of the frames is still open.
local selNo = 0
local selOpen = false
local selWatcher = nil
-- Whether the click's watch frame script is set on selWatcher now.
local selWatchOn = false
local selWatched, selMemLast = 0, 0
local selFrames, selSlowFrames = 0, 0
local selFrameMs, selFrameAtSec = 0, 0
local selAnswerMs, selAnswerCount = 0, 0
-- The most memory one step gave back (the click or one frame): the "worst step".
local selMaxDropKB = 0
local selLastLogSec = nil
-- The slowest selection of the session: its rank (the worst of its three times) and the parts of it.
local slowest = { set = false, no = 0, ms = 0, clickMs = 0, answerMs = 0, frameMs = 0, frameAtSec = 0, dropKB = 0, route = nil, steps = {} }
for i = 1, SELECT_STEP_COUNT do slowest.steps[i] = 0 end

local function ClockSec()
	return type(_G.GetTime) == "function" and _G.GetTime() or 0
end

--- Copies the current click into the slowest one of the session when it is the slowest (or it is the same click). Fixed
--- fields only: nothing is allocated.
local function Rank()
	local score = math.max(selClickMs, selAnswerMs, selFrameMs)
	if slowest.set and slowest.no ~= selNo and score <= slowest.ms then
		return
	end
	slowest.set = true
	slowest.no = selNo
	slowest.ms = score
	slowest.clickMs = selClickMs
	slowest.answerMs = selAnswerMs
	slowest.frameMs = selFrameMs
	slowest.frameAtSec = selFrameAtSec
	slowest.dropKB = selMaxDropKB
	slowest.route = selRoute
	for i = 1, SELECT_STEP_COUNT do
		slowest.steps[i] = selMarks[i]
	end
end

--- Ends the current click and its watch without ranking or logging it (debug mode is off).
local function DropSelection()
	selActive = false
	selOpen = false
	if selWatchOn and selWatcher then
		selWatcher:SetScript("OnUpdate", nil)
		selWatchOn = false
	end
end

--- Ends the watch of the current click: ranks it, and logs it (warn) when it was slow and the last log is at least
--- SELECT_LOG_GAP_SEC seconds ago. The watch's frame script is removed first, so nothing runs after it.
local function CloseSelection()
	if not selOpen then
		return
	end
	selOpen = false
	if selWatchOn and selWatcher then
		selWatcher:SetScript("OnUpdate", nil)
		selWatchOn = false
	end
	Rank()
	local slow = selClickMs > OpenTiming.SELECT_WARN_MS or selAnswerMs > OpenTiming.SELECT_WARN_MS
		or selFrameMs > OpenTiming.FRAME_WARN_MS
	local nowSec = ClockSec()
	if Measuring() and slow and (selLastLogSec == nil or nowSec - selLastLogSec >= OpenTiming.SELECT_LOG_GAP_SEC) then
		selLastLogSec = nowSec
		Agio.Log("warn", "ah", "select.slow", "Slow selection of an item in the Auction House", {
			route = selRoute,
			clickMs = math.floor(selClickMs + 0.5),
			answerMs = math.floor(selAnswerMs + 0.5),
			answers = selAnswerCount,
			slowestMs = math.floor(selFrameMs + 0.5),
			slowestAtSec = selFrameAtSec,
			slowFrames = selSlowFrames,
			frames = selFrames,
			dropKB = math.floor(selMaxDropKB + 0.5),
			steps = OpenTiming.SelectionStepsText(),
		}, math.floor(selClickMs + 0.5))
	end
end

--- The watch's frame script: counts one frame after the click, and ends the watch when SELECT_WATCH_SEC have passed. The
--- function is the same on every click, so the script is set without an allocation.
local function SelectionFrame(_, elapsed)
	if not Measuring() then
		-- Debug mode went off during the watch: the watch ends without ranking or logging the click.
		DropSelection()
		return
	end
	local memNow = MemoryKB()
	local dropKB = math.max(0, selMemLast - memNow)
	selMemLast = memNow
	local ms = elapsed * 1000
	selFrames = selFrames + 1
	if ms > OpenTiming.SLOW_FRAME_MS then
		selSlowFrames = selSlowFrames + 1
	end
	if dropKB > selMaxDropKB then
		selMaxDropKB = dropKB
	end
	if ms > selFrameMs then
		selFrameMs = ms
		selFrameAtSec = selWatched
		Rank()
	end
	selWatched = selWatched + elapsed
	if selWatched >= OpenTiming.SELECT_WATCH_SEC then
		CloseSelection()
	end
end

--- The frame that runs the watch, made once. nil when the client has no frames (the offline tests).
---@return table|nil
local function SelectionWatcher()
	if selWatcher then
		return selWatcher
	end
	if type(_G.CreateFrame) ~= "function" then
		return nil
	end
	selWatcher = _G.CreateFrame("Frame")
	return selWatcher
end

--- Starts the measure of one click on an item row. route is "buy", "browse" or "lists". Returns false when the click is part of
--- a click of the same frame (a click inside a click): the caller then does not finish it. A click still open from an earlier
--- frame (its finish never came, an error stopped it) is dropped and this click starts a new measure. The watch of the
--- click before is closed (and logged) here.
---@param route string
---@return boolean started
function OpenTiming.BeginSelection(route)
	if not Measuring() then
		DropSelection()
		return false
	end
	local nowSec = ClockSec()
	if selActive then
		if selFrameSec == nowSec then
			return false
		end
		selActive = false
	end
	CloseSelection()
	selActive = true
	selRoute = route
	selFrameSec = nowSec
	selNo = selNo + 1
	for i = 1, SELECT_STEP_COUNT do
		selMarks[i] = 0
	end
	selStartMs = NowMs()
	selMarkAt = selStartMs
	selMemKB = MemoryKB()
	return true
end

--- Ends the step with the index step (see OpenTiming.SELECTION_STEPS): the time since the mark before it. Ignored outside a click.
---@param step integer
function OpenTiming.MarkSelection(step)
	if not Measuring() or not selActive then
		return
	end
	local now = NowMs()
	selMarks[step] = selMarks[step] + math.max(0, now - selMarkAt)
	selMarkAt = now
end

--- The steps of a click as text: "offers 1, history 0, ...", in whole milliseconds.
---@return string
function OpenTiming.SelectionStepsText()
	local out = {}
	for i = 1, SELECT_STEP_COUNT do
		out[i] = string.format("%s %d", OpenTiming.SELECTION_STEPS[i], math.floor(selMarks[i] + 0.5))
	end
	return table.concat(out, ", ")
end

--- Ends the synchronous work of a click and starts the watch of the frames and of the answer. Returns the milliseconds of the
--- click, nil when none was started. Without the client's frames the click is closed (and logged) at once.
---@return number|nil totalMs
function OpenTiming.FinishSelection()
	if not Measuring() then
		DropSelection()
		return nil
	end
	if not selActive then
		return nil
	end
	selActive = false
	selClickMs = math.max(0, NowMs() - selStartMs)
	local memNow = MemoryKB()
	selClickDropKB = math.max(0, selMemKB - memNow)
	selMaxDropKB = selClickDropKB
	selWatched, selMemLast = 0, memNow
	selFrames, selSlowFrames, selFrameMs, selFrameAtSec = 0, 0, 0, 0
	selAnswerMs, selAnswerCount = 0, 0
	Rank()
	selOpen = true
	local watcher = SelectionWatcher()
	if watcher then
		watcher:SetScript("OnUpdate", SelectionFrame)
		selWatchOn = true
	else
		CloseSelection()
	end
	return selClickMs
end

--- The start of the time Agio spends on a client event of the server's answer: the time in ms, or nil when the event is not an
--- answer or no click's watch is open. Called by the event hub around the listeners of the event.
---@param eventName string
---@return number|nil startMs
function OpenTiming.AnswerBegin(eventName)
	if not Measuring() or not selOpen or not OpenTiming.ANSWER_EVENTS[eventName] then
		return nil
	end
	return NowMs()
end

--- The end of the time that AnswerBegin started: the milliseconds are added to the answer of the watched click.
---@param startMs number|nil what AnswerBegin returned (nil does nothing)
function OpenTiming.AnswerEnd(startMs)
	if not startMs or not selOpen then
		return
	end
	selAnswerMs = selAnswerMs + math.max(0, NowMs() - startMs)
	selAnswerCount = selAnswerCount + 1
	Rank()
end

--- The slowest click of the session as { ms, clickMs, answerMs, frameMs, frameAtSec, route, dropKB, steps = text }, where ms is
--- the worst of the three times. nil when none was measured.
---@return table|nil
function OpenTiming.Slowest()
	if not Measuring() or not slowest.set then
		return nil
	end
	local parts = {}
	for i = 1, SELECT_STEP_COUNT do
		parts[i] = string.format("%s %d", OpenTiming.SELECTION_STEPS[i], math.floor(slowest.steps[i] + 0.5))
	end
	return {
		ms = math.floor(slowest.ms + 0.5), clickMs = math.floor(slowest.clickMs + 0.5),
		answerMs = math.floor(slowest.answerMs + 0.5), frameMs = math.floor(slowest.frameMs + 0.5),
		frameAtSec = slowest.frameAtSec, route = slowest.route, dropKB = math.floor(slowest.dropKB + 0.5),
		steps = table.concat(parts, ", "),
	}
end

function OpenTiming.ResetForTests()
	StopOpeningWatch()
	last, watcher, markedAt = nil, nil, 0
	if selWatchOn and selWatcher then
		selWatcher:SetScript("OnUpdate", nil)
		selWatchOn = false
	end
	selWatcher = nil
	selActive, selOpen, selRoute, selFrameSec, selLastLogSec = false, false, nil, nil, nil
	selNo, selMaxDropKB = 0, 0
	slowest.set, slowest.no, slowest.ms, slowest.route = false, 0, 0, nil
	for i = 1, SELECT_STEP_COUNT do
		selMarks[i], slowest.steps[i] = 0, 0
	end
end

return OpenTiming
