-- Offline tests of the development tools (Agio.DevTools in Agio/Core/Init.lua). A LoadOnDemand addon that its TOC declares with
-- "## X-Agio-DevTool: <key>" (the QA tester) is reopened after login only in a development build and only when its window
-- layout (windowLayout.<key>.open) says it was open. The core names no dev tool: a release core file names no QA module.
-- The addon list is the suite's real TOC files (_G.__addonScan, set by tests/run.lua).
-- Loaded by tests/run.lua, after the QA tester tests:
--   assert(loadfile("../tests/dev_tools.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio.DevTools and Agio.DevTools.ReopenAfterLogin and Agio.AddonsAdapter,
	"dev_tools: the core dev tool loader must be loaded first")

-- Runs fn with the development flag, the saved window layouts and a recorder of the client's LoadAddOn; the state is restored.
-- `loads` collects the folder names the core asked the client to load.
local function WithTools(devMode, layouts, fn)
	local savedDev, savedGet, savedApi = Agio.DEV_MODE, Agio.Config.GetLayout, _G.C_AddOns
	local loads = {}
	Agio.DEV_MODE = devMode
	Agio.Config.GetLayout = function(key) return layouts[key] end
	_G.C_AddOns = setmetatable({
		LoadAddOn = function(name)
			loads[#loads + 1] = name
			return true
		end,
	}, { __index = savedApi })
	local ok, err = pcall(fn, loads)
	Agio.DEV_MODE, Agio.Config.GetLayout, _G.C_AddOns = savedDev, savedGet, savedApi
	if not ok then
		error(err, 0)
	end
end

Test("dev tools: a player build never reopens the tool, even when its window was left open", function()
	WithTools(false, { qa = { open = true } }, function(loads)
		local opened = Agio.DevTools.ReopenAfterLogin()
		AssertEq(#opened, 0, "nothing is reopened in a player build")
		AssertEq(#loads, 0, "the client is not asked to load the tool in a player build")
	end)
end)

Test("dev tools: a development build reopens the tool whose layout says open, found by its TOC field, and no other addon", function()
	WithTools(true, { qa = { open = true }, farm = { open = true } }, function(loads)
		local opened = Agio.DevTools.ReopenAfterLogin()
		AssertEq(#loads, 1, "exactly one addon is loaded")
		AssertEq(loads[1], "Agio_QA", "the tool is the addon whose TOC declares X-Agio-DevTool: qa")
		AssertEq(opened[1], "Agio_QA", "the reopen reports the tool it loaded")
	end)
end)

Test("dev tools: a closed window, or a layout never saved, is not reopened", function()
	WithTools(true, { qa = { open = false } }, function(loads)
		AssertEq(#Agio.DevTools.ReopenAfterLogin(), 0, "a window that was closed stays closed")
		AssertEq(#loads, 0, "the client is not asked to load it")
	end)
	WithTools(true, {}, function(loads)
		AssertEq(#Agio.DevTools.ReopenAfterLogin(), 0, "no saved layout, nothing reopens")
		AssertEq(#loads, 0, "the client is not asked to load it")
	end)
end)

Test("dev tools: a request of the viewer loads the tool it names, in a development build only", function()
	local saved = Agio.DEV_REQUEST
	Agio.DEV_REQUEST = { tool = "qa", id = 1 }
	local ok, err = pcall(function()
		WithTools(true, {}, function(loads)
			AssertEq(#Agio.DevTools.ReopenAfterLogin(), 1, "the requested tool is loaded with its window closed")
			AssertEq(loads[1], "Agio_QA", "the tool the request names")
		end)
		WithTools(false, {}, function(loads)
			Agio.DevTools.ReopenAfterLogin()
			AssertEq(#loads, 0, "a player build ignores the request")
		end)
	end)
	Agio.DEV_REQUEST = saved
	if not ok then
		error(err, 0)
	end
end)

Test("dev tools: the reload key exists in a development build only, and waits for a busy tool", function()
	local saved = { Agio.DEV_MODE, _G.SetOverrideBindingClick, _G.ReloadUI, _G.CreateFrame, Agio.DevTools.HoldReload }
	local bound, reloads, click = nil, 0, nil
	local ok, err = pcall(function()
		_G.CreateFrame = function()
			return { RegisterForClicks = function() end, SetScript = function(_, event, fn) if event == "OnClick" then click = fn end end }
		end
		_G.SetOverrideBindingClick = function(_, _, key) bound = key end
		_G.ReloadUI = function() reloads = reloads + 1 end
		Agio.DEV_MODE = nil
		AssertEq(Agio.DevTools.BindReload(), false, "a player build binds nothing")
		AssertEq(bound, nil, "no key in a player build")
		Agio.DEV_MODE = true
		AssertEq(Agio.DevTools.BindReload(), true, "a development build binds the key")
		AssertEq(bound, "ALT-CTRL-SHIFT-F11", "the key the viewer presses, in the order of the client")
		Agio.DevTools.HoldReload = function() return true end
		click()
		AssertEq(reloads, 0, "a busy tool holds the reload")
		Agio.DevTools.HoldReload = nil
		local logs = Agio.GetLogs()
		local seqBefore = logs[#logs] and logs[#logs].seq or 0
		click()
		AssertEq(reloads, 1, "the key reloads")
		local asked = nil
		for _, e in ipairs(Agio.GetLogs()) do
			if e.seq > seqBefore and e.event == "reload.requested" then asked = e end
		end
		AssertEq(asked and asked.data and asked.data.reason, "devtool.reload", "the key asks the reload through Agio.RequestReload")
	end)
	Agio.DEV_MODE, _G.SetOverrideBindingClick, _G.ReloadUI, _G.CreateFrame, Agio.DevTools.HoldReload = saved[1], saved[2], saved[3], saved[4], saved[5]
	if not ok then
		error(err, 0)
	end
end)

Test("dev tools: the core names no QA module (Agio/Agio.toc files do not mention Agio_QA or Agio.QA)", function()
	-- The core's files are the ones its TOC lists; the release build ships them, so none may name the development tester.
	local toc = io.open("Agio/Agio.toc", "rb")
	AssertTrue(toc ~= nil, "the core TOC can be read")
	local text = toc:read("*a")
	toc:close()
	local checked = 0
	for raw in text:gmatch("[^\r\n]+") do
		local rel = raw:match("^%s*(.-%.lua)%s*$")
		if rel and rel:sub(1, 1) ~= "#" then
			local path = "Agio/" .. rel:gsub("\\", "/")
			local fh = io.open(path, "rb")
			AssertTrue(fh ~= nil, "the core file of the TOC exists: " .. path)
			local src = fh:read("*a")
			fh:close()
			checked = checked + 1
			AssertTrue(not src:find("Agio_QA", 1, true), path .. " names Agio_QA")
			AssertTrue(not src:find("Agio.QA", 1, true), path .. " names Agio.QA")
		end
	end
	AssertTrue(checked > 20, "the core TOC lists its files (" .. checked .. " read)")
end)
end
