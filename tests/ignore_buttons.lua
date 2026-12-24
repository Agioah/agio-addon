-- Source guard for the hide, remove, block and ignore buttons. They all use the shared icon button
-- Agio.Kit.CreateIgnoreButton (a circle with a slash, the stock client icon), never a text "×" or "X" label. Close
-- buttons of windows and dialogs keep their own look (Theme.Button.CreateClose). Scans every Lua file of the addon.
return function(Test, AssertEq, AssertTrue)

local KIT = "Agio/UI/Kit.lua"
local ICONS = "Agio/UI/Theme/Icons.lua" -- the icon registry: every window icon name maps to a prototype glyph there
local TIMES = "\195\151" -- the multiplication sign × in UTF-8, the label the old buttons drew

-- No text label is allowed on these buttons: the table below holds no exception.
local ALLOWED_TEXT_LABELS = {
}

-- The files that hold a hide, remove or block button of the shared widget, one per call site.
local CALL_SITES = {
	"Agio_AH/UI/SellView.lua",
	"Agio_AH/UI/BuyView.lua",
	"Agio_AH/UI/BuyNavPanel.lua",
	"Agio/UI/Config/ConfigMail.lua",
}

local function ListFiles(pathspecs)
	local pipe = io.popen("git ls-files --cached --others --exclude-standard -- " .. pathspecs .. " 2>&1")
	assert(pipe, "the icon button guard needs git")
	local files = {}
	for line in pipe:lines() do
		local path = line:gsub("\r$", "")
		-- A file the index still lists but the working copy no longer has (moved or deleted) is not part of the addon.
		local probe = io.open(path, "rb")
		if probe then
			probe:close()
			files[#files + 1] = path
		end
	end
	pipe:close()
	table.sort(files)
	return files
end

local function ReadText(path)
	local f = assert(io.open(path, "rb"), "cannot open " .. path)
	local text = f:read("*a")
	f:close()
	return (text:gsub("\r\n", "\n"))
end

Test("Icon buttons: the shared circle-slash helper exists in the core Kit and uses the bundled icon", function()
	local kit = ReadText(KIT)
	AssertTrue(kit:find("function Kit.CreateIgnoreButton(parent, size, tooltip, onClick, opts)", 1, true) ~= nil,
		"Kit.CreateIgnoreButton is defined in the core Kit")
	AssertTrue(ReadText(ICONS):find('blocked = "eyeoff",', 1, true) ~= nil,
		"the helper draws the prototype's hide glyph (eyeoff)")
	AssertEq(_G.Agio.Theme.Icons.Get("blocked"), "Interface\\AddOns\\Agio\\Media\\Icons\\eyeoff.png",
		"at runtime the blocked icon is the bundled eyeoff glyph")
	AssertTrue(_G.Agio and _G.Agio.Kit and type(_G.Agio.Kit.CreateIgnoreButton) == "function",
		"the helper is exposed as Agio.Kit.CreateIgnoreButton at runtime")
end)

Test("Icon buttons: the Ocultos control of Más vendidos is the icon alone, in the item list header", function()
	local src = ReadText("Agio_AH/UI/BuyNavPanel.lua")
	AssertTrue(src:find("N.topHiddenBtn = Agio.Kit.CreateIgnoreButton(N.itemsHdr", 1, true) ~= nil,
		"the Ocultos control is the shared icon button on the header line")
	AssertTrue(src:find("CreateButton%([^\n]-hidden_count") == nil, "no text button carries the Ocultos counter")
end)

Test("Icon buttons: Más vendidos hidden view uses the eye-off and eye icons, with no counter and no restore-all button", function()
	local nav = ReadText("Agio_AH/UI/BuyNavPanel.lua")
	local view = ReadText("Agio_AH/UI/BuyView.lua")
	AssertTrue(nav:find('ICON_OPTS = { iconName = "eyeoff"', 1, true) ~= nil,
		"the hide and hidden-items icons are the eye-off glyph")
	AssertTrue(nav:find("_badge", 1, true) == nil, "the hidden-items icon has no count badge")
	AssertTrue(nav:find("restore_all", 1, true) == nil, "the hidden view has no restore-all button")
	AssertTrue(nav:find('T("hidden_view")', 1, true) ~= nil, "the hidden view title is on the header line")
	AssertTrue(nav:find('CreateIgnoreButton(N.itemsHdr, COLUMN.ICON, T("back_tip")', 1, true) ~= nil,
		"the hidden view back control is the icon button")
	AssertTrue(nav:find('iconName = "eye"', 1, true) ~= nil, "the back icon is the eye icon")
	AssertTrue(view:find('NavText("top_restore_tip"), nil, {', 1, true) ~= nil and
		view:find('iconName = "eye"', 1, true) ~= nil, "each hidden row has the eye restore icon")
end)

Test("Icon buttons: no button draws a text × or X label", function()
	local files = ListFiles('"Agio*/*.lua"')
	AssertTrue(#files > 50, "the guard lists the addon files (" .. #files .. ")")
	local offenders = {}
	for _, path in ipairs(files) do
		local allowed = ALLOWED_TEXT_LABELS[path] or {}
		local lineNo = 0
		for line in (ReadText(path) .. "\n"):gmatch("([^\n]*)\n") do
			lineNo = lineNo + 1
			if line:find("CreateButton(", 1, true) then
				local labelled = line:find(TIMES, 1, true) or line:find('"X"', 1, true)
				local exempt = false
				for _, marker in ipairs(allowed) do
					if line:find(marker, 1, true) then
						exempt = true
					end
				end
				if labelled and not exempt then
					offenders[#offenders + 1] = path .. ":" .. lineNo
				end
			end
		end
	end
	AssertEq(#offenders, 0, "text × or X buttons left: " .. table.concat(offenders, ", "))
end)

Test("Icon buttons: every former hide, remove or block button is built by the shared helper", function()
	for _, path in ipairs(CALL_SITES) do
		AssertTrue(ReadText(path):find("CreateIgnoreButton(", 1, true) ~= nil,
			path .. " builds its hide, remove or block button with Agio.Kit.CreateIgnoreButton")
	end
end)

end
