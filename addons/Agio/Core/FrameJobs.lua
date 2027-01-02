local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.FrameJobs: long work done in small steps, a few milliseconds in each frame. A job is a coroutine that calls Pace often; it
-- stops there when the time of the frame is used up and goes on in the next one. Each owner has its own queue, first in first out.

local FrameJobs = {}
Agio.FrameJobs = FrameJobs

-- Seconds between two looks at the combat state while a queue waits for its end.
local COMBAT_RETRY_SEC = 1

--- The client's frame profiler in milliseconds (debugprofilestop), or the clock in milliseconds without it.
---@return number
local function Millis()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return type(_G.GetTime) == "function" and _G.GetTime() * 1000 or 0
end

---@class AgioFrameJobStats
---@field frames integer  the frames it used
---@field ms number  the time it used in all of them
---@field longestMs number  its longest frame

--- A new queue. opts.log: the module name for the log. opts.budgetMs: the time a frame may use. opts.pauseInCombat: true to
--- wait for the end of the combat.
---@param opts { log: string, budgetMs: number, pauseInCombat: boolean|nil }
---@return AgioFrameJobQueue
function FrameJobs.New(opts)
	local queue = {}
	local jobs, scheduled, sliceStart, generation = {}, false, 0, 0
	local Schedule

	--- Inside a job: gives the frame back when its time is used up.
	function queue.Pace()
		if Millis() - sliceStart >= opts.budgetMs then
			coroutine.yield()
		end
	end

	-- Drops the first job, which cannot go on.
	local function Drop(job)
		table.remove(jobs, 1)
		if job.onAbort then
			job.onAbort()
		end
	end

	-- Runs the first job for one frame. A job whose valid() is false is dropped, and so is one that fails, which is logged.
	local function RunSlice()
		local job = jobs[1]
		if not job then
			return
		end
		if job.valid and not job.valid() then
			Agio.Log("debug", opts.log, "job.aborted", "Job dropped: it no longer applies", { job = job.name })
			Drop(job)
			return
		end
		sliceStart = Millis()
		local ok, err = coroutine.resume(job.co)
		local ms = Millis() - sliceStart
		local stats = job.stats
		stats.frames, stats.ms, stats.longestMs = stats.frames + 1, stats.ms + ms, math.max(stats.longestMs, ms)
		if not ok then
			Agio.Log("error", opts.log, "job.failed", "Job failed", { job = job.name, error = tostring(err) })
			Drop(job)
		elseif coroutine.status(job.co) == "dead" then
			table.remove(jobs, 1)
			if job.onDone then
				Agio.SafeCall(opts.log, "job.done." .. job.name, job.onDone, stats)
			end
		end
	end

	-- Runs the jobs on the next frames. Without the client's timer (offline tools) they run to the end at once.
	Schedule = function()
		if #jobs == 0 or scheduled then
			return
		end
		local timer = _G.C_Timer
		if type(timer) ~= "table" or type(timer.After) ~= "function" then
			while #jobs > 0 do
				RunSlice()
			end
			return
		end
		scheduled = true
		local mine = generation
		local combat = opts.pauseInCombat and type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
		timer.After(combat and COMBAT_RETRY_SEC or 0, function()
			if mine ~= generation then
				return
			end
			scheduled = false
			-- The combat may have started after this frame was asked for.
			if not (opts.pauseInCombat and type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true) then
				RunSlice()
			end
			Schedule()
		end)
	end

	--- Adds a job. body calls Pace between small pieces of work. onDone gets the time it took.
	---@param name string
	---@param body fun()
	---@param onDone fun(stats: AgioFrameJobStats)|nil
	---@param valid (fun(): boolean)|nil  false when the job no longer applies (default: always valid)
	---@param onAbort fun()|nil  the job was dropped or failed
	function queue.Start(name, body, onDone, valid, onAbort)
		jobs[#jobs + 1] = {
			name = name,
			co = coroutine.create(body),
			onDone = onDone,
			valid = valid,
			onAbort = onAbort,
			stats = { frames = 0, ms = 0, longestMs = 0 },
		}
		Schedule()
	end

	--- Forgets every job, without a call to its onAbort.
	function queue.Reset()
		jobs, scheduled, generation = {}, false, generation + 1
	end

	return queue
end

return FrameJobs
