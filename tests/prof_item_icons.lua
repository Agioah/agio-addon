-- Offline tests of the item icons of the Professions window and of the language rule of its UI. An icon box is painted with
-- Agio.Theme.PaintItemIcon, which cuts the picture with a MaskTexture: a row keeps its picture through a quality change and a
-- theme repaint. A picture put in the mask field instead (`box._agioIconMask = texture`) is replaced by the mask file when the
-- theme paints the box, so the icon turns white. The guards read the Professions UI files: no assignment to the mask field, and
-- no file reads the language setting (the texts go through the strings file, in both languages).
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Theme = Agio.Theme

	-- A texture stand-in: SetTexture keeps the last path or file id it was given.
	local function NewTexture()
		local t = { _texture = nil }
		return setmetatable(t, {
			__index = function(self, k)
				if k == "SetTexture" then
					return function(_, v) self._texture = v end
				end
				if type(k) == "string" and k:match("^%u") then
					return function() end
				end
				return nil
			end,
		})
	end

	-- A frame stand-in: CreateTexture and CreateMaskTexture make textures; the other methods do nothing (getters give 0).
	local function NewFrame()
		return setmetatable({}, {
			__index = function(_, k)
				if k == "CreateTexture" or k == "CreateMaskTexture" then
					return function() return NewTexture() end
				end
				if type(k) == "string" and k:match("^Get%u") then
					return function() return 0 end
				end
				if type(k) == "string" and k:match("^%u") then
					return function() end
				end
				return nil
			end,
		})
	end

	-- The Professions UI files (relative to the addons folder or the repository root, whichever the run starts in).
	local function UiFiles()
		local pipe = io.popen("git ls-files --cached --others --exclude-standard -- \"*Agio_Professions/UI/*.lua\" 2>&1")
		assert(pipe, "the guard needs git")
		local files = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			if path:match("%.lua$") then
				files[#files + 1] = path
			end
		end
		pipe:close()
		return files
	end

	local function ReadLines(path)
		local fh = assert(io.open(path, "rb"), "readable: " .. path)
		local lines = {}
		for line in fh:lines() do
			lines[#lines + 1] = line
		end
		fh:close()
		return lines
	end

	Test("Professions item icons: the picture keeps its item icon through a quality change and a theme repaint", function()
		local box, art = NewFrame(), NewTexture()
		art:SetTexture(134400)
		Theme.PaintItemIcon(box, nil, art)
		AssertEq(art._texture, 134400, "the first paint leaves the picture as it is")
		AssertTrue(box._agioIconMask ~= nil and box._agioIconMask ~= art, "the box holds its own mask texture, not the picture")
		Theme.PaintItemIcon(box, 3)
		Theme._RepaintAll()
		AssertEq(art._texture, 134400, "after a quality change and a repaint the icon still shows the item's picture")
		Theme.PaintItemIcon(box, 4)
		AssertEq(art._texture, 134400, "a later quality change leaves the picture alone")
	end)

	Test("Professions item icons: no Professions UI file assigns a texture to the mask field, and each icon box uses PaintItemIcon", function()
		local files = UiFiles()
		AssertTrue(#files >= 10, "the guard reads the Professions UI (found " .. #files .. " files)")
		local found = {}
		for _, path in ipairs(files) do
			for n, line in ipairs(ReadLines(path)) do
				if line:find("_agioIconMask%s*=") then
					found[#found + 1] = path .. ":" .. n
				end
			end
		end
		AssertEq(#found, 0, "no mask-field assignment (use Theme.PaintItemIcon): " .. table.concat(found, ", "))
		for _, name in ipairs({ "MaterialsTab.lua", "QueueAside.lua", "RecipesTable.lua", "UnknownTab.lua" }) do
			local hasIcon = false
			for _, path in ipairs(files) do
				if path:match(name:gsub("%.", "%%.") .. "$") then
					for _, line in ipairs(ReadLines(path)) do
						if line:find("PaintItemIcon(", 1, true) then hasIcon = true end
					end
				end
			end
			AssertTrue(hasIcon, name .. " paints its item icons with Theme.PaintItemIcon")
		end
	end)

	Test("Professions UI language: no file of the Professions UI reads the uiLanguage setting", function()
		local files = UiFiles()
		AssertTrue(#files >= 10, "the guard reads the Professions UI (found " .. #files .. " files)")
		local found = {}
		for _, path in ipairs(files) do
			for n, line in ipairs(ReadLines(path)) do
				if line:find("uiLanguage", 1, true) then
					found[#found + 1] = path .. ":" .. n
				end
			end
		end
		AssertEq(#found, 0, "the texts come from the strings file in both languages, never from uiLanguage: " .. table.concat(found, ", "))
	end)
end
