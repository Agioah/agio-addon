-- Prewarm: the background preparation after login. A module hands the core an ordered list of steps (work that would
-- otherwise run the first time the player opens a window or a view); the core runs one step per frame, out of combat
-- only, and logs the start, end and duration of every step. A step may finish later than its own call (a chunked
-- build), so it receives a done() callback. Without the client's timer (offline tests and tools) the steps run at once.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Prewarm = {}
Agio.Prewarm = Prewarm

-- Seconds to wait before the next step when the player is in combat.
local COMBAT_RETRY_SEC = 2

local function Clock()
	return _G.GetTime and _G.GetTime() or 0
end

local function InCombat()
	return _G.InCombatLockdown ~= nil and _G.InCombatLockdown() == true
end

-- Runs fn after `sec` seconds on the client's timer. Returns false when there is no timer.
local function Later(sec, fn)
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(sec, fn)
		return true
	end
	return false
end

--- Runs the steps in order: { name = "ah.view.sell", run = function(done) ... done() end }. A step that fails is logged
--- by Agio.SafeCall and the next one still runs. onDone (optional) runs after the last step.
---@param steps table[]
---@param onDone fun()|nil
function Prewarm.Run(steps, onDone)
	local started = Clock()
	local index = 0
	local Next

	-- Runs the step that follows the last one. The next step is scheduled for the next frame, so each step has its own.
	local function Advance()
		if not Later(0, Next) then
			Next()
		end
	end

	Next = function()
		if InCombat() then
			Agio.Log("info", "prewarm", "paused", "Prewarm waits: the player is in combat", { step = steps[index + 1] and steps[index + 1].name })
			if Later(COMBAT_RETRY_SEC, Next) then
				return
			end
		end
		index = index + 1
		local step = steps[index]
		if not step then
			Agio.Log("info", "prewarm", "done", "Prewarm finished", { steps = #steps, durationSec = Clock() - started })
			if onDone then
				onDone()
			end
			return
		end
		local stepStarted = Clock()
		Agio.Log("debug", "prewarm", "step.start", "Prewarm step started", { step = step.name })
		local finished = false
		local function Finish()
			if finished then
				return
			end
			finished = true
			Agio.Log("info", "prewarm", "step.end", "Prewarm step finished", {
				step = step.name,
				durationSec = Clock() - stepStarted,
			})
			Advance()
		end
		local ok = Agio.SafeCall("prewarm", "step." .. step.name, step.run, Finish)
		if not ok then
			Finish()
		end
	end

	Next()
end

return Prewarm
