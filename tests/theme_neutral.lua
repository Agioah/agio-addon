-- Theme neutrality of the window code (SPEC §4, R-W8): outside the theme engine (UI/Theme/) no code asks which variation is
-- active or compares a variation by name, and no code uses the flags the old skin engine removed. Window code reaches the look
-- only through Agio.Theme (Theme.Paint, components, Theme.Color, Theme.Stripe, Theme.TitleBar.Place, Theme.Tabs.*). Comments are not code
-- and are skipped. The files that name variations on purpose are listed below with their reason.
-- Source checks: the search runs over the files git lists, as tests/source_guard.lua does.
return function(Test, AssertEq, AssertTrue)

-- The thirty-three colours and the three skins (Agio.ThemeData, generated from the prototype). A window never compares any of them.
local SKIN_NAMES = {
	"noche", "clasica", "bosque", "burdeos", "oceano", "arena", "obsidiana", "forja", "acero", "rubi", "neon", "ambar",
	"jade", "nordica", "medianoche", "ciruela", "aurora", "grafito",
	"ayu", "mirage", "onedark", "github", "dimmed", "gruvbox",
	"dracula", "tokyo", "storm", "nightowl", "material",
	"frappe", "macchiato", "mocha", "nord",
	"sobria", "recta", "redondeada",
}
assert(#SKIN_NAMES == 36, "the thirty-three colours and the three skins are listed")

-- The files that name the skins on purpose. Each one is a choice of the engine or of the preference, not a window look.
local ALLOWED_FILES = {

}

-- The files that paint a colour themselves on purpose. The QA identification frame (issue #98) is a measuring mark of the
-- development build: its purple is the exact #8000FF in every skin, so it is not a window look and does not go through Skin.Tint.
local PAINT_EXEMPT_FILES = {
	["Agio_QA/Core/CaptureFrame.lua"] = "the QA capture frame: an exact #8000FF in every skin, not a window look",
}

-- Flags and calls the skin engine removed (the owner's model: each skin decides its own look through its methods).
local REMOVED = {
	"Design.Value", "Skin.Design", "tabsOutside", "closeCorner", "portraitIcon", "titleAlign", "searchHintSync",
	"Tabs.Outside", "PlaceClose", "PlaceTitle", "GetLayer", "Skin.Cover", "tk.solid",
	-- The old skin engine itself (UI/Skin/, archived at archive/skins-compat): its namespace, its bridge and its relayout hook.
	"Agio.Skin", "SkinBridge", "_skinRelayout", "SKIN_CHANGED",
	-- The old role/widget engine (UI/Theme/Roles.lua and Widgets.lua) and its Blizzard templates: gone, no compatibility.
	"Theme.Apply(", "Theme.StyleFrame", "Theme.NewFrame", "Theme.Widgets", "Theme.WindowShell", "Theme.Tokens",
	"Theme.MakeResizable", "WindowShell",
	-- The trait table of the old look model (the title lift included): gone, the variation is data now.
	"Theme.Trait", "TITLE_LIFT",
	"UIPanelButtonTemplate", "PanelTabButtonTemplate", "PanelTopTabButtonTemplate", "UIPanelCloseButton",
	"SearchBoxTemplate", "InputBoxTemplate", "UIPanelScrollFrameTemplate",
}

-- The look preferences only the theme engine reads: a window asks Agio.Theme, never the configuration. The configuration
-- page and the schema that edit them are listed by path with their reason.
local LOOK_KEYS = { "uiVariation", "uiAccent", "uiNavigation" }
local LOOK_KEY_FILES = {
	["Agio/Core/ConfigSchema.lua"] = "declares the preferences",
	["Agio/UI/Config/ConfigUI.lua"] = "the Appearance page edits them through the look picker",
	["Agio/UI/ConfigWindow.lua"] = "the snapshot that Cancelar restores",
	["Agio_QA/Core/Capture.lua"] = "the QA capture matrix switches the navigation for each capture and restores it",
	["Agio_QA/UI/Window.lua"] = "the QA variation selector edits the variation preference",
}

-- The theme engine's own files that name a colour on purpose: the generated data (TokensData.lua, the table of the thirty-three
-- colours) and the look picker (LookPicker.lua, the choices it offers). Every other file of UI/Theme/ is checked.
local ENGINE_EXEMPT = {
	["Agio/UI/Theme/TokensData.lua"] = "generated from the prototype: it is the table of the colours",
	["Agio/UI/Theme/LookPicker.lua"] = "the look picker offers the colours and the skins by name",
}

local function ListFiles(pathspec)
	local pipe = io.popen("git ls-files --cached --others --exclude-standard -- " .. pathspec .. " 2>&1")
	assert(pipe, "the source check needs git")
	local files = {}
	for line in pipe:lines() do
		local path = line:gsub("\r$", "")
		local probe = io.open(path, "r")
		if probe then
			probe:close()
			files[#files + 1] = path
		end
	end
	pipe:close()
	table.sort(files)
	return files
end

-- The code of a file, line by line, without its comments (a line that starts with "--", or the part after a "--").
local function CodeLines(path)
	local fh = assert(io.open(path, "rb"), "cannot open " .. path)
	local out = {}
	for raw in fh:lines() do
		local line = raw:gsub("\r$", "")
		local trimmed = line:match("^%s*(.-)%s*$")
		if trimmed:sub(1, 2) ~= "--" then
			local cut = line:find("--", 1, true)
			out[#out + 1] = { n = #out + 1, text = cut and line:sub(1, cut - 1) or line }
		end
	end
	fh:close()
	return out
end

-- The shared files: every addon file outside the skins.
local function SharedFiles()
	local files = {}
	for _, path in ipairs(ListFiles('"Agio*/*.lua"')) do
		if not path:find("UI/Theme/", 1, true) and not ALLOWED_FILES[path] then
			files[#files + 1] = path
		end
	end
	return files
end

Test("theme neutral: outside the theme engine no code compares a variation by name", function()
	local files = SharedFiles()
	AssertTrue(#files > 50, "the scan covers the addon files (" .. #files .. " found)")
	local hits = {}
	for _, path in ipairs(files) do
		for _, ln in ipairs(CodeLines(path)) do
			local text = ln.text
			for _, name in ipairs(SKIN_NAMES) do
				if text:find('[=~]=%s*["\']' .. name .. '["\']') or text:find('["\']' .. name .. '["\']%s*[=~]=') then
					hits[#hits + 1] = path .. ":" .. ln.n .. " compares the skin name " .. name
				end
			end
			if text:find("Active%(%)%.key%s*[=~]=") or text:find("GetName%(%)%s*[=~]=") then
				hits[#hits + 1] = path .. ":" .. ln.n .. " compares the active skin"
			end
		end
	end
	AssertEq(#hits, 0, "no skin-name check outside the skins: " .. table.concat(hits, "; "))
end)

Test("theme neutral: the theme engine compares no colour or skin by name (the generated data and the picker excepted)", function()
	local hits, scanned = {}, 0
	for _, path in ipairs(ListFiles('"Agio/UI/Theme/*.lua"')) do
		if not ENGINE_EXEMPT[path] then
			scanned = scanned + 1
			for _, ln in ipairs(CodeLines(path)) do
				for _, name in ipairs(SKIN_NAMES) do
					if ln.text:find('[=~]=%s*["\']' .. name .. '["\']') or ln.text:find('["\']' .. name .. '["\']%s*[=~]=') then
						hits[#hits + 1] = path .. ":" .. ln.n .. " compares the name " .. name
					end
				end
			end
		end
	end
	AssertTrue(scanned > 5, "the scan covers the theme engine files (" .. scanned .. " found)")
	AssertEq(#hits, 0, "the engine decides by token, not by name: " .. table.concat(hits, "; "))
end)

Test("theme neutral: no window code calls a flag or a method the skin engine removed", function()
	local hits = {}
	for _, path in ipairs(SharedFiles()) do
		for _, ln in ipairs(CodeLines(path)) do
			for _, name in ipairs(REMOVED) do
				if ln.text:find(name, 1, true) then
					hits[#hits + 1] = path .. ":" .. ln.n .. " uses " .. name
				end
			end
		end
	end
	AssertEq(#hits, 0, "no removed skin API outside the skins: " .. table.concat(hits, "; "))
end)

Test("theme neutral: outside the theme engine only the configuration names the look preferences", function()
	local hits = {}
	for _, path in ipairs(SharedFiles()) do
		if not LOOK_KEY_FILES[path] then
			for _, ln in ipairs(CodeLines(path)) do
				for _, key in ipairs(LOOK_KEYS) do
					if ln.text:find('"' .. key .. '"', 1, true) or ln.text:find("'" .. key .. "'", 1, true) then
						hits[#hits + 1] = path .. ":" .. ln.n .. " names " .. key
					end
				end
			end
		end
	end
	AssertEq(#hits, 0, "windows ask Agio.Theme for the look, not the configuration: " .. table.concat(hits, "; "))
end)

Test("theme neutral: window code paints its colours through the theme (Theme.Color), never SetColorTexture directly", function()
	local hits = {}
	for _, path in ipairs(ListFiles('"Agio*/*.lua"')) do
		if not path:find("UI/Theme/", 1, true) and not PAINT_EXEMPT_FILES[path] then
			for _, ln in ipairs(CodeLines(path)) do
				if ln.text:find(":SetColorTexture(", 1, true) then
					hits[#hits + 1] = path .. ":" .. ln.n
				end
			end
		end
	end
	AssertEq(#hits, 0, "no window paints a colour by itself: " .. table.concat(hits, "; "))
end)

end
