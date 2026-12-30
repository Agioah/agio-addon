-- Configuration memory check for Agio_LiveTests.
-- Group "memory": config-memory.
-- Opens and closes Configuration on the Auction House section 10 times, collects garbage, reads
-- memory of Agio addons each round, ignores rounds 1 and 2, and checks for steady growth between
-- rounds 3 and 10.
--
-- Noise threshold justification:
--   Between GC cycles in Lua 5.1 / LuaJIT, string interning and lazy frame pool buffers fluctuate
--   by roughly 8-16 KB per round. A real leak that retains widgets or closures per open grows
--   monotonically across rounds 3..10. Setting the limit to 64 KB net growth (about 8 KB/round
--   over 8 rounds) absorbs normal GC jitter while catching steady retention reliably.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings

local TOTAL_ROUNDS = 10
local IGNORE_ROUNDS = 2
local GROWTH_LIMIT_KB = 64

local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		local ok, ms = pcall(_G.debugprofilestop)
		if ok and type(ms) == "number" then
			return ms
		end
	end
	if type(_G.GetTime) == "function" then
		local ok, s = pcall(_G.GetTime)
		if ok and type(s) == "number" then
			return s * 1000
		end
	end
	return 0
end

local function ReadAgioMemoryKB()
	if type(_G.collectgarbage) == "function" then
		local okGc, errGc = pcall(_G.collectgarbage, "collect")
		if not okGc and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "gc.failed", tostring(errGc))
		end
	end
	local updateMem = rawget(_G, "UpdateAddOnMemoryUsage")
	local getMem = rawget(_G, "GetAddOnMemoryUsage")
	if type(updateMem) == "function" and type(getMem) == "function" then
		local okUpd, errUpd = pcall(updateMem)
		if not okUpd and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("warn", "live_tests", "mem.update.failed", tostring(errUpd))
		end
		local total = 0
		local num = 0
		if _G.C_AddOns and type(_G.C_AddOns.GetNumAddOns) == "function" then
			local ok, n = pcall(_G.C_AddOns.GetNumAddOns)
			if ok and type(n) == "number" then
				num = n
			end
		elseif type(_G.GetNumAddOns) == "function" then
			local ok, n = pcall(_G.GetNumAddOns)
			if ok and type(n) == "number" then
				num = n
			end
		end
		for i = 1, num do
			local name = nil
			if _G.C_AddOns and type(_G.C_AddOns.GetAddOnInfo) == "function" then
				local ok, info = pcall(_G.C_AddOns.GetAddOnInfo, i)
				if ok and type(info) == "string" then
					name = info
				elseif ok and type(info) == "table" then
					name = info.name
				end
			elseif type(_G.GetAddOnInfo) == "function" then
				local ok, info = pcall(_G.GetAddOnInfo, i)
				if ok and type(info) == "string" then
					name = info
				end
			end
			if type(name) == "string" and name:sub(1, 4) == "Agio" then
				local okM, kb = pcall(getMem, i)
				if okM and type(kb) == "number" then
					total = total + kb
				end
			end
		end
		if total > 0 then
			return total
		end
	end
	if type(_G.collectgarbage) == "function" then
		local ok, kb = pcall(_G.collectgarbage, "count")
		if ok and type(kb) == "number" then
			return kb
		end
	end
	return 0
end

local function OpenConfigAH()
	local agio = _G.Agio
	local cw = agio.UI.ConfigWindow
	local t0 = NowMs()
	if agio.UI and type(agio.UI.OpenConfig) == "function" then
		agio.UI.OpenConfig("live_tests")
	end
	local reveal = rawget(cw, "RevealZone")
	if type(reveal) == "function" then
		local okRev, errRev = pcall(reveal, "ah", "cfg_sec_ah_lists")
		if not okRev and agio.Log then
			agio.Log("warn", "live_tests", "config.reveal.failed", tostring(errRev))
		end
	elseif type(cw.SelectPage) == "function" then
		cw.SelectPage("ah", "live_tests")
	end
	local frame = cw.GetFrame()
	if frame and type(frame.Show) == "function" then
		frame:Show()
	end
	return math.max(0, NowMs() - t0), frame
end

local function CloseConfigAH(frame)
	if frame and type(frame.Hide) == "function" then
		frame:Hide()
	end
end

--- Evaluates memory samples (rounds 1..10), ignoring the first two rounds.
---@param samples number[]
---@param maxOpenMs number
---@return table
local function EvaluateSamples(samples, maxOpenMs)
	local startIdx = IGNORE_ROUNDS + 1 -- round 3
	local endIdx = #samples            -- round 10
	local count = endIdx - startIdx + 1
	local firstKB = samples[startIdx] or 0
	local lastKB = samples[endIdx] or 0
	local netGrowthKB = lastKB - firstKB

	-- Simple least-squares slope (KB per round) across rounds 3..10.
	local sumX, sumY, sumXY, sumXX = 0, 0, 0, 0
	local nonNegSteps = 0
	for i = startIdx, endIdx do
		local x = i - startIdx
		local y = samples[i] or 0
		sumX = sumX + x
		sumY = sumY + y
		sumXY = sumXY + x * y
		sumXX = sumXX + x * x
		if i > startIdx and y >= (samples[i - 1] or 0) then
			nonNegSteps = nonNegSteps + 1
		end
	end
	local denom = count * sumXX - sumX * sumX
	local slopeKB = denom ~= 0 and (count * sumXY - sumX * sumY) / denom or 0

	local steadyGrowth = (netGrowthKB > GROWTH_LIMIT_KB) and (slopeKB > 0) and (nonNegSteps >= count - 2)
	local numbers = {
		round3KB = math.floor(firstKB * 10 + 0.5) / 10,
		round10KB = math.floor(lastKB * 10 + 0.5) / 10,
		netGrowthKB = math.floor(netGrowthKB * 10 + 0.5) / 10,
		slopeKBPerRound = math.floor(slopeKB * 10 + 0.5) / 10,
		limitKB = GROWTH_LIMIT_KB,
		maxOpenFrameMs = math.floor(maxOpenMs * 10 + 0.5) / 10,
		rounds = #samples,
	}
	if steadyGrowth then
		return {
			status = "fail",
			reason = string.format("Growth %.1f KB (rounds 3-10, limit %d KB, max frame %.1f ms)",
				netGrowthKB, GROWTH_LIMIT_KB, maxOpenMs),
			numbers = numbers,
		}
	end
	return {
		status = "pass",
		reason = string.format("Delta %.1f KB (rounds 3-10, limit %d KB, max frame %.1f ms)",
			netGrowthKB, GROWTH_LIMIT_KB, maxOpenMs),
		numbers = numbers,
	}
end

local function RunConfigMemory(ctx)
	local agio = _G.Agio
	local cw = agio and agio.UI and agio.UI.ConfigWindow
	if not cw or (type(cw.SelectPage) ~= "function" and type(cw.RevealZone) ~= "function") or type(cw.GetFrame) ~= "function" then
		return { status = "na", reason = Strings.T("na_version"), numbers = {} }
	end

	local readMem = (ctx and ctx.readMemoryKB) or function(_)
		return ReadAgioMemoryKB()
	end
	local samples = {}
	local maxOpenMs = 0

	for round = 1, TOTAL_ROUNDS do
		local openMs, frame = OpenConfigAH()
		if openMs > maxOpenMs then
			maxOpenMs = openMs
		end
		CloseConfigAH(frame)
		samples[round] = readMem(round)
	end

	return EvaluateSamples(samples, maxOpenMs)
end

LT.Registry.RegisterGroup({
	name = "memory",
	revision = 1,
	descKey = "desc_group_memory",
	members = { "config-memory" },
})

LT.Registry.RegisterCheck({
	name = "config-memory",
	revision = 1,
	digest = "config-memory-v1:10-rounds-ignore-2-limit-64kb-max-frame",
	group = "memory",
	descKey = "desc_config_memory",
	needsScanTurn = false,
	usesDBCopy = false,
	run = RunConfigMemory,
})
