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
-- over 100 ms), else at info. A player build saves only warn and error. The watch allocates nothing per frame.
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
-- Each watch has its own number: a watch whose number is no longer the current one stops and counts nothing.
local watchNo = 0

-- The client's profiler clock: GetTime does not move inside a frame, so it cannot measure a step.
local function NowMs()
	return type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or 0
end

-- The memory the addon uses, in KB (the client's collector count).
local function MemoryKB()
	return type(_G.collectgarbage) == "function" and _G.collectgarbage("count") or 0
end

--- Starts the measure of one opening. route is "auctioneer" (AUCTION_HOUSE_SHOW) or "browse" (Ver subasta). A measure still
--- being watched is logged first, so every opening is logged once and none is measured twice.
---@param route string
function OpenTiming.Begin(route)
	if last and not last.open then
		OpenTiming.Log(last)
	end
	watchNo = watchNo + 1
	if watcher then
		watcher:SetScript("OnUpdate", nil)
	end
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
	if not last or not last.open then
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
	if not last or not last.open then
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
	if not measure or measure.open or measure.logged then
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
	if not measure or measure.open then
		return
	end
	watchNo = watchNo + 1
	local number = watchNo
	if type(_G.CreateFrame) ~= "function" then
		OpenTiming.Log(measure)
		return
	end
	watcher = watcher or _G.CreateFrame("Frame")
	local watched = 0
	local memory = measure.memAfterKB or 0
	-- The OnUpdate of the watch: no allocation here (the memory read returns a number, the frame counts are fields).
	watcher:SetScript("OnUpdate", function(self, elapsed)
		if number ~= watchNo then
			self:SetScript("OnUpdate", nil)
			return
		end
		local now = MemoryKB()
		local over = OpenTiming.CountFrame(elapsed, watched, memory - now)
		memory = now
		watched = watched + elapsed
		if over then
			self:SetScript("OnUpdate", nil)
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
	return last
end

function OpenTiming.ResetForTests()
	last, watcher, markedAt = nil, nil, 0
	watchNo = watchNo + 1
end

return OpenTiming
