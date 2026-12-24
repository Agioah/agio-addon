-- The suite in parallel parts (scripts/test_parallel.mjs, issue #34). Every part loads the same files and runs the same quick
-- tests, because many tests rely on what an earlier one loaded. Only the slow tests are shared out: each one runs in one part.
-- tests/slow_tests.txt lists them ("<seconds> <name>"); a test that is not listed runs in every part, so a new or renamed
-- test is never skipped, only repeated.
local Shards = {}

--- Which part runs each slow test: the longest first, always to the part with the least work.
---@param listText string the text of slow_tests.txt
---@param count integer
---@return table<string, integer> partOf by test name
function Shards.Assign(listText, count)
	local load, partOf = {}, {}
	for i = 1, count do
		load[i] = 0
	end
	for line in listText:gmatch("[^\r\n]+") do
		local seconds, name = line:match("^([%d%.]+) (.+)$")
		if name and not partOf[name] then
			local least = 1
			for i = 2, count do
				if load[i] < load[least] then
					least = i
				end
			end
			partOf[name] = least
			load[least] = load[least] + tonumber(seconds)
		end
	end
	return partOf
end

--- The slow tests of a full run, longest first, as the text of slow_tests.txt.
---@param timings { name: string, seconds: number }[] sorted, longest first
---@param limit number seconds
---@return string
function Shards.ListText(timings, limit)
	local lines = {}
	for i = 1, #timings do
		if timings[i].seconds >= limit then
			lines[#lines + 1] = string.format("%.1f %s", timings[i].seconds, timings[i].name)
		end
	end
	return table.concat(lines, "\n") .. "\n"
end

return Shards
