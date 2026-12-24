-- Demand format: the core formatter (Agio/Core/PriceEngine.lua) is the only place that writes the demand units
-- "/d" (per day) and "/h" (per hour), and the only place that rounds a demand figure. Every consumer calls it.
-- The guard fails when another Lua file of the addon writes one of those units or its own rate formatter, so a demand
-- figure can never show a second suffix or a second rounding. The Professions advisor column header
-- (adv_col_perday, "POR DÍA" / "PER DAY") names a column and writes no unit, so it is not an exception.
-- Loaded by tests/run.lua before the sandbox seals os and io:
--   assert(loadfile("../tests/demand_format.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local H = Agio.PriceEngine
	assert(H and H.FormatDemandDaily and H.FormatDemandHourly, "demand_format: PriceEngine must load first")

	local ioPopen, ioOpen = io.popen, io.open

	local CORE_FILE = "Agio/Core/PriceEngine.lua"
	local COLUMN_HEADER_KEY = "adv_col_perday"
	-- A demand unit closes a string literal, or is followed by the day/hour separator.
	local UNIT_NEEDLES = { '/d"', "/d'", "/d ·", '/h"', "/h'", "/h ·" }
	local FORMATTER_DEFINITIONS = { "local function Format%w*Rate", "function%s+Format%w*Rate" }

	local function ListLuaFiles()
		local pipe = assert(ioPopen('git ls-files --cached --others --exclude-standard -- "Agio*/*.lua" 2>&1'),
			"demand guard needs git")
		local files = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			local probe = ioOpen(path, "r")
			if probe then
				probe:close()
				files[#files + 1] = path
			end
		end
		pipe:close()
		table.sort(files)
		return files
	end

	-- Code only: a comment that mentions a unit is not a text the player sees.
	local function CodeLines(path)
		local f = assert(ioOpen(path, "r"), "cannot open " .. path)
		local out = {}
		for line in f:lines() do
			out[#out + 1] = (line:gsub("\r$", ""):gsub("%-%-.*$", ""))
		end
		f:close()
		return out
	end

	local function WritesDemandUnit(line)
		for _, needle in ipairs(UNIT_NEEDLES) do
			if line:find(needle, 1, true) then
				return true
			end
		end
		return false
	end

	Test("Demand guard: only the core formatter writes the /d and /h demand units", function()
		local files = ListLuaFiles()
		AssertTrue(#files > 50, "the guard lists the whole addon (" .. #files .. " files)")
		local sawCore = false
		local offenders = {}
		for _, path in ipairs(files) do
			if path == CORE_FILE then
				sawCore = true
			else
				for lineNo, line in ipairs(CodeLines(path)) do
					if WritesDemandUnit(line) and not line:find(COLUMN_HEADER_KEY, 1, true) then
						offenders[#offenders + 1] = path .. ":" .. lineNo
					end
				end
			end
		end
		AssertTrue(sawCore, "the core formatter is part of the scanned files")
		AssertEq(#offenders, 0, "demand unit written outside the core formatter: " .. table.concat(offenders, ", "))
	end)

	Test("Demand guard: no module defines its own rate formatter", function()
		local offenders = {}
		for _, path in ipairs(ListLuaFiles()) do
			if path ~= CORE_FILE then
				for lineNo, line in ipairs(CodeLines(path)) do
					for _, pattern in ipairs(FORMATTER_DEFINITIONS) do
						if line:find(pattern) then
							offenders[#offenders + 1] = path .. ":" .. lineNo
						end
					end
				end
			end
		end
		AssertEq(#offenders, 0, "rate formatter defined outside the core: " .. table.concat(offenders, ", "))
	end)

	Test("Demand formatter: daily and hourly texts carry their unit once, from the core", function()
		AssertEq(H.FormatDemandDaily(4.1), "4.1/d", "daily figure with /d")
		AssertEq(H.FormatDemandDaily({ salesPerDay = 124 }), "124/d", "daily from a demand table")
		AssertEq(H.FormatDemandDaily(0), "—", "zero demand is the em dash")
		AssertEq(H.FormatDemandDaily(nil), "—", "missing demand is the em dash")
		AssertEq(H.FormatDemandHourly(0.52), "0.52/h", "hourly figure with /h")
		AssertEq(H.FormatDemandHourly(nil), "—", "missing hourly demand is the em dash")
		AssertEq(H.FormatDemand(12.5, nil, true), "13/d", "daily-only demand has no hour part")
		AssertEq(H.FormatDemand(12.5), "13/d · 0.52/h", "day and hour share the core separator")
	end)

end
