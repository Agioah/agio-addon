-- OpenTiming (#269): how long the last opening of the Auction House took, step by step, and the slowest frame of the seconds
-- after it. The steps are Agio's own work; the slowest frame is the whole client's (Blizzard's window, the other addons and the
-- drawing included), so the two together tell whose the pause is. Kept in memory for the error report, and logged once.
local Agio = _G.Agio or {}
_G.Agio = Agio

local OpenTiming = {}
Agio.OpenTiming = OpenTiming

-- How long the frames are watched after an opening.
OpenTiming.WATCH_SEC = 3

-- The opening being measured or the last one: { steps = { { name, ms }, ... }, total, slowestMs, slowestAtSec, frames }.
local last = nil
-- The time of the last mark, in milliseconds.
local markedAt = 0
local watcher = nil

-- The client's profiler clock: GetTime does not move inside a frame, so it cannot measure a step.
local function NowMs()
	return type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or 0
end

--- Starts the measure of one opening.
function OpenTiming.Begin()
	last = { steps = {}, total = 0, slowestMs = 0, slowestAtSec = 0, frames = 0 }
	markedAt = NowMs()
end

--- Ends a step: everything since the last mark (or Begin) counts as `name`.
---@param name string
function OpenTiming.Mark(name)
	if not last then
		return
	end
	local now = NowMs()
	local ms = math.max(0, now - markedAt)
	markedAt = now
	last.steps[#last.steps + 1] = { name = name, ms = ms }
	last.total = last.total + ms
end

--- Counts one frame of the watch. Returns true when the watch is over.
---@param elapsed number seconds of the frame
---@param watched number seconds watched before it
---@return boolean over
function OpenTiming.CountFrame(elapsed, watched)
	if not last then
		return true
	end
	last.frames = last.frames + 1
	if elapsed * 1000 > last.slowestMs then
		last.slowestMs = elapsed * 1000
		last.slowestAtSec = watched
	end
	return watched + elapsed >= OpenTiming.WATCH_SEC
end

--- Watches the frames after the opening and logs the whole measure once.
function OpenTiming.Watch()
	if not last or type(_G.CreateFrame) ~= "function" then
		return
	end
	watcher = watcher or _G.CreateFrame("Frame")
	local watched = 0
	watcher:SetScript("OnUpdate", function(self, elapsed)
		local over = OpenTiming.CountFrame(elapsed, watched)
		watched = watched + elapsed
		if over then
			self:SetScript("OnUpdate", nil)
			if last then
				Agio.Log("info", "ah", "open.timing", "Opening of the Auction House measured", {
					steps = OpenTiming.StepsText(last),
					slowestMs = math.floor(last.slowestMs + 0.5),
					slowestAtSec = last.slowestAtSec,
					frames = last.frames,
				}, math.floor(last.total + 0.5))
			end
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
end

return OpenTiming
