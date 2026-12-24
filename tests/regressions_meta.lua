-- Regression register guard: verifies tests/regressions.json parses cleanly and every pinned test file exists on disk.
-- Loaded at the end of tests/run.lua with ioOpen captured before Sandbox.Seal().
return function(Test, AssertEq, AssertTrue, ioOpen)
	Test("Regression register: every pinned test file in tests/regressions.json exists on disk", function()
		local fh, openErr = ioOpen("../tests/regressions.json", "rb")
		AssertTrue(fh ~= nil, "cannot open tests/regressions.json: " .. tostring(openErr))
		local raw = fh:read("*a")
		fh:close()

		local data, decodeErr = Agio.Json.Decode(raw)
		AssertTrue(type(data) == "table", "regressions.json must decode to a JSON object: " .. tostring(decodeErr))

		local issues = data.issues or data
		AssertTrue(type(issues) == "table", "regressions.json must contain an issues map")

		local issueCount = 0
		local fileCount = 0
		for issue, entry in pairs(issues) do
			issueCount = issueCount + 1
			local tests = type(entry) == "table" and (entry.tests or entry) or {}
			AssertTrue(type(tests) == "table" and #tests > 0, "issue " .. tostring(issue) .. " must list at least one test file")
			for i = 1, #tests do
				local name = tests[i]
				AssertTrue(type(name) == "string" and name ~= "", "invalid test filename for " .. tostring(issue))
				local path = "../tests/" .. name
				local tf, tfErr = ioOpen(path, "rb")
				AssertTrue(tf ~= nil, "missing regression test file " .. path .. " for " .. tostring(issue) .. ": " .. tostring(tfErr))
				if tf then
					tf:close()
				end
				fileCount = fileCount + 1
			end
		end

		AssertTrue(issueCount >= 5, "expected at least 5 regression issues registered")
		AssertTrue(fileCount > 0, "expected at least 1 pinned regression test file")
	end)
end
