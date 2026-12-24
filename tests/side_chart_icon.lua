-- Offline behaviour tests for the shared icon chain (Agio/Core/ItemInfo.lua) and for the
-- SideChartPanel header icon: strict validation, the valid 16001 API order, the SetTexture /
-- GetTexture verification and the guaranteed placeholder.
-- Loaded by tests/run.lua before the sandbox seals os and io:
--   assert(loadfile("../tests/side_chart_icon.lua"))()(Test, AssertEq, AssertTrue)
-- Every global the tests replace (widgets, item APIs, Theme, ChartWidget, C_Timer) is restored.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local ItemInfo = Agio.ItemInfo
	assert(ItemInfo and ItemInfo.IconCandidates, "side_chart_icon: Agio/Core/ItemInfo.lua must load first")
	assert(Agio.UI.SideChartPanel, "side_chart_icon: Agio_AH/UI/SideChartPanel.lua must load first")

	local ioOpen = io.open -- kept here: the sandbox removes io after the files load

	local function ReadSource(path)
		local fh = assert(ioOpen(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- Code only: comments are stripped so a documented "C_Item.GetItemIcon is forbidden" line does not
	-- count as a call.
	local function ReadCode(path)
		local out = {}
		for line in (ReadSource(path) .. "\n"):gmatch("([^\n]*)\n") do
			out[#out + 1] = (line:gsub("%-%-.*$", ""))
		end
		return table.concat(out, "\n")
	end

	local function Restore(saved)
		for i = #saved, 1, -1 do
			local entry = saved[i]
			if entry.global then
				_G[entry.key] = entry.value
			else
				entry.table[entry.key] = entry.value
			end
		end
	end

	-- Runs fn with globals and Agio tables replaced; restores them even when fn fails and returns what
	-- fn returned (first two values).
	local function WithClient(globals, twEntries, fn)
		local saved = {}
		for key, value in pairs(globals or {}) do
			saved[#saved + 1] = { global = true, key = key, value = rawget(_G, key) }
			_G[key] = value
		end
		for i = 1, #(twEntries or {}) do
			local e = twEntries[i]
			saved[#saved + 1] = { table = e.table, key = e.key, value = e.table[e.key] }
			e.table[e.key] = e.value
		end
		local ok, a, b = pcall(fn)
		Restore(saved)
		if not ok then
			error(a, 0)
		end
		return a, b
	end

	-- ---------------------------------------------------------------------------
	-- Strict validation
	-- ---------------------------------------------------------------------------
	Test("ItemInfo: ValidIcon rejects nil, 0, empty and whitespace-only icons", function()
		AssertEq(ItemInfo.ValidIcon(nil), nil, "nil is not an icon")
		AssertEq(ItemInfo.ValidIcon(0), nil, "0 is not an icon")
		AssertEq(ItemInfo.ValidIcon(-7), nil, "a negative fileID is not an icon")
		AssertEq(ItemInfo.ValidIcon(""), nil, "an empty string is not an icon")
		AssertEq(ItemInfo.ValidIcon("   "), nil, "spaces only is not an icon")
		AssertEq(ItemInfo.ValidIcon("\n\t "), nil, "whitespace only is not an icon")
		AssertEq(ItemInfo.ValidIcon(135231), 135231, "a fileID number is an icon")
		AssertEq(ItemInfo.ValidIcon("Interface\\Icons\\INV_Misc_QuestionMark"),
			"Interface\\Icons\\INV_Misc_QuestionMark", "a texture path is an icon")
		AssertEq(ItemInfo.ValidIcon("  135231  "), "135231", "a padded path is trimmed")
		AssertEq(ItemInfo.DEFAULT_ICON, 134400, "the placeholder fileID")
		AssertEq(ItemInfo.DEFAULT_ICON_PATH, "Interface\\Icons\\INV_Misc_QuestionMark", "the placeholder path")
	end)

	Test("ItemInfo: the icon chain is GetItemIcon, GetItemIconByID, GetItemInfo, GetItemInfoInstant, item.icon", function()
		local calls = {}
		WithClient({
			GetItemIcon = function()
				calls[#calls + 1] = "legacy"
				return 111
			end,
			GetItemInfo = nil,
			C_Item = {
				-- The invalid 16001 call: it needs an ItemLocation, so any call is a defect.
				GetItemIcon = function()
					error("C_Item.GetItemIcon(itemID) must never be called")
				end,
				GetItemIconByID = function()
					calls[#calls + 1] = "byID"
					return 222
				end,
				GetItemInfo = function()
					calls[#calls + 1] = "info"
					-- classic positional values: the 10th is the texture
					return "Piedra férrea", nil, 1, 1, 1, "", "", 20, "", 333
				end,
				GetItemInfoInstant = function()
					calls[#calls + 1] = "instant"
					return nil, nil, nil, nil, 444
				end,
			},
		}, nil, function()
			local list = ItemInfo.IconCandidates({ itemID = 5, icon = 555 })
			AssertEq(table.concat(list, ","), "111,222,333,444,555", "documented order")
			AssertEq(#calls, 4, "one client call per API")
		end)
	end)

	Test("ItemInfo: empty or zero icons from the client are skipped, never kept", function()
		WithClient({
			GetItemIcon = function() return "" end,
			C_Item = {
				GetItemIconByID = function() return 0 end,
				GetItemInfo = function() return "Objeto", nil, 1, 1, 1, "", "", 1, "", "   " end,
				GetItemInfoInstant = function() return nil, nil, nil, nil, 777 end,
			},
		}, nil, function()
			local list = ItemInfo.IconCandidates({ itemID = 9, icon = "" })
			AssertEq(#list, 1, "only the valid candidate survives")
			AssertEq(list[1], 777, "the instant icon")
		end)
	end)

	Test("ItemInfo: ResolveIcon validates a known icon first and falls back to the client", function()
		WithClient({
			GetItemIcon = function() return 111 end,
			C_Item = { GetItemInfo = function() return "Objeto", nil, 1, 1, 1, "", "", 1, "", 333 end },
		}, nil, function()
			AssertEq(ItemInfo.ResolveIcon({ id = 3, icon = 999 }, 888), 888, "an explicit valid icon wins")
			AssertEq(ItemInfo.ResolveIcon({ id = 3, icon = 999 }, ""), 999, "an empty explicit icon is ignored")
			AssertEq(ItemInfo.ResolveIcon({ id = 3, icon = "  " }, "  "), 111, "whitespace is ignored too")
			AssertEq(ItemInfo.ResolveIcon({ id = 3 }, nil), 111, "the client chain")
			AssertEq(ItemInfo.ResolveIcon({}, nil), nil, "nothing to resolve")
		end)
	end)

	Test("SideChartPanel: the source never calls C_Item.GetItemIcon and verifies the texture", function()
		local code = ReadCode("Agio_AH/UI/SideChartPanel.lua")
		AssertEq(code:find("item.iconCItem", 1, true), nil, "the invalid C_Item.GetItemIcon call is gone")
		AssertEq(code:find("C_Item%.GetItemIcon%s*[%(,]", 1), nil, "no direct C_Item.GetItemIcon call")
		AssertTrue(code:find("IconCandidates", 1, true) ~= nil, "the panel uses the shared core chain")
		AssertTrue(code:find("GetTexture", 1, true) ~= nil, "the applied texture is read back")
		AssertTrue(code:find("INV_Misc_QuestionMark", 1, true) ~= nil, "the guaranteed placeholder is applied")
		AssertTrue(code:find("iconHolder:SetFrameLevel(iconBox:GetFrameLevel() + 3)", 1, true) ~= nil,
			"the icon holder is raised above iconBox")
		AssertTrue(code:find('iconHolder:CreateTexture(nil, "OVERLAY")', 1, true) ~= nil,
			"the icon texture lives on the holder's OVERLAY layer")
	end)

	-- ---------------------------------------------------------------------------
	-- SideChartPanel behaviour: a widget stub with the client's SetTexture/GetTexture contract
	-- ---------------------------------------------------------------------------
	local known = {} -- fileIDs the fake client can render; anything else leaves the texture blank
	local function AddKnown(icon) known[icon] = true return icon end

	local Widget = {}
	Widget.__index = function(self, key)
		if type(key) == "string" and key:match("^%u") then
			return function() end -- every other WoW widget method is a no-op
		end
		return nil
	end

	local function NewWidget(kind, layer, parent)
		local w = setmetatable({
			__kind = kind, __layer = layer, __parent = parent, __shown = true, __text = "",
			__w = 0, __h = 0, __scripts = {}, __texture = nil, __alpha = 1,
			-- a child starts one level above its parent, as in the client
			__level = (type(parent) == "table" and type(parent.__level) == "number") and (parent.__level + 1) or 1,
		}, Widget)
		function w:GetParent() return self.__parent end
		function w:SetFrameLevel(level) self.__level = level or 0 end
		function w:GetFrameLevel() return self.__level end
		function w:GetDrawLayer() return self.__layer, 0 end
		function w:SetAlpha(alpha) self.__alpha = alpha or 1 end
		function w:GetAlpha() return self.__alpha end
		function w:SetTexture(tex)
			if type(tex) == "number" then
				self.__texture = known[tex] and tex or nil
			elseif type(tex) == "string" then
				self.__texture = (tex ~= "" and tex:find("%S")) and tex or nil
			else
				self.__texture = nil
			end
		end
		function w:GetTexture() return self.__texture end
		function w:SetTexCoord(a, b, c, d) self.__texCoord = { a, b, c, d } end
		function w:CreateTexture(_, texLayer) return NewWidget("Texture", texLayer, self) end
		function w:CreateMaskTexture(_, texLayer) return NewWidget("MaskTexture", texLayer, self) end
		function w:CreateFontString() return NewWidget("FontString", nil, self) end
		function w:SetScript(event, fn) self.__scripts[event] = fn end
		function w:Show() self.__shown = true end
		function w:Hide() self.__shown = false end
		function w:IsShown() return self.__shown == true end
		function w:SetShown(v) self.__shown = v and true or false end
		function w:SetText(t) self.__text = tostring(t or "") end
		function w:GetText() return self.__text or "" end
		function w:SetSize(width, height) self.__w, self.__h = width or 0, height or 0 end
		function w:SetWidth(width) self.__w = width or 0 end
		function w:SetHeight(height) self.__h = height or 0 end
		function w:GetWidth() return self.__w end
		function w:GetHeight() return self.__h end
		return w
	end

	local function BuildPanel()
		local timers = {}
		local CreateFrameStub = function(_, name, parent) return NewWidget("Frame", nil, parent) end
		return WithClient({
			CreateFrame = CreateFrameStub,
			C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end },
		}, {
			{
				-- The frame builders are stubbed; Theme.Get/Theme.Token stay the real theme's.
				table = Agio, key = "Theme", value = setmetatable({
					NewFrame = function(_, name, parent) return CreateFrameStub("Frame", name, parent) end,
					StyleFrame = function() end,
					CreateText = function(parent) return NewWidget("FontString", nil, parent) end,
					CreateButton = function(parent) return NewWidget("Button", nil, parent) end,
					SetButtonActive = function() end,
					QualityColor = function() return 1, 1, 1 end,
					OnFontsChanged = function() end,
				}, { __index = Agio.Theme }),
			},
			{
				table = Agio.UI, key = "ChartWidget", value = {
					Create = function(parent) return NewWidget("Frame", nil, parent) end,
				},
			},
		}, function()
			local panel = Agio.UI.SideChartPanel.Create(NewWidget("Frame"))
			return panel, timers
		end)
	end

	Test("SideChartPanel: item.icon = '', 0 and nil always end on a renderable texture", function()
		known = {}
		AddKnown(111)
		AddKnown(222)
		AddKnown(135231)

		local prevIcon, prevCItem = _G.GetItemIcon, _G.C_Item
		local panel, tex
		local ok, err = pcall(function()
			panel = BuildPanel()
			tex = panel:GetIconTexture()
			AssertEq(tex.__kind, "Texture", "the header icon is a texture")
			AssertEq(tex.__layer, "OVERLAY", "the icon lives on the OVERLAY layer")
			AssertTrue(tex.__texCoord ~= nil, "the icon is cropped with SetTexCoord")
			AssertEq(tex.__texCoord[1], 0.08, "SetTexCoord left")
			AssertEq(tex.__texCoord[2], 0.92, "SetTexCoord right")
			AssertEq(tex.__texCoord[3], 0.08, "SetTexCoord top")
			AssertEq(tex.__texCoord[4], 0.92, "SetTexCoord bottom")
		end)
		_G.GetItemIcon, _G.C_Item = prevIcon, prevCItem
		AssertTrue(ok, "the panel is built: " .. tostring(err))

		-- The item API is replaced after the panel exists, so every SetItem goes through the chain.
		local function WithItems(api, fn)
			WithClient(api, nil, fn)
		end

		WithItems({
			GetItemIcon = function() return 111 end,
			C_Item = { GetItemIcon = function() error("C_Item.GetItemIcon(itemID) must never be called") end },
		}, function()
			panel:SetItem({ id = 5, name = "Piedra férrea", quality = 1, icon = "" })
			AssertEq(tex:GetTexture(), 111, "an empty item.icon resolves through the client chain")
			panel:SetItem({ id = 5, name = "Piedra férrea", quality = 1, icon = 0 })
			AssertEq(tex:GetTexture(), 111, "icon = 0 resolves through the client chain")
			panel:SetItem({ id = 5, name = "Piedra férrea", quality = 1, icon = nil })
			AssertEq(tex:GetTexture(), 111, "icon = nil resolves through the client chain")
		end)

		-- Nothing resolves: the placeholder is applied, never an empty string.
		WithItems({
			GetItemIcon = nil,
			GetItemInfo = nil,
			C_Item = {
				GetItemIcon = function() error("C_Item.GetItemIcon(itemID) must never be called") end,
				GetItemInfoInstant = function() return nil end,
			},
		}, function()
			panel:SetItem({ id = 6, name = "Sin caché", quality = 1, icon = "" })
			AssertEq(tex:GetTexture(), "Interface\\Icons\\INV_Misc_QuestionMark",
				"the guaranteed placeholder is applied")
			panel:SetItem({ id = 7, name = "Sin caché", quality = 1, icon = "   " })
			AssertEq(tex:GetTexture(), "Interface\\Icons\\INV_Misc_QuestionMark",
				"a whitespace icon is rejected and the placeholder applies")
		end)

		-- A fileID the client cannot render is rejected by the read-back and the next candidate wins.
		WithItems({
			GetItemIcon = function() return 999999 end, -- unmapped fileID: SetTexture accepts it, GetTexture not
			C_Item = {
				GetItemIcon = function() error("C_Item.GetItemIcon(itemID) must never be called") end,
				GetItemIconByID = function() return 222 end,
			},
		}, function()
			panel:SetItem({ id = 8, name = "Textura rota", quality = 1, icon = "" })
			AssertEq(tex:GetTexture(), 222, "an unrenderable fileID falls through to the next candidate")
		end)
	end)

	Test("SideChartPanel: the icon sits in a child frame raised above iconBox, so a skin layer cannot hide it", function()
		known = {}
		AddKnown(111)
		local panel = BuildPanel()
		local tex = panel:GetIconTexture()
		local layer = tex:GetDrawLayer()
		AssertEq(layer, "OVERLAY", "the icon texture is on the OVERLAY draw layer")
		local holder = tex:GetParent()
		AssertTrue(type(holder) == "table" and holder.__kind == "Frame", "the icon texture is a child of a frame")
		local box = holder:GetParent()
		AssertTrue(type(box) == "table" and box.__kind == "Frame", "the holder is a child of iconBox")
		AssertTrue(holder:GetFrameLevel() > box:GetFrameLevel(),
			"the holder frame level is greater than iconBox's (holder " .. holder:GetFrameLevel()
				.. ", iconBox " .. box:GetFrameLevel() .. ")")
		AssertEq(tex:GetAlpha(), 1, "the icon is fully opaque")
	end)

	Test("SideChartPanel: after Refresh the header texture is non-empty and shown for an item", function()
		known = {}
		AddKnown(111)
		local panel = BuildPanel()
		local tex = panel:GetIconTexture()
		WithClient({
			GetItemIcon = function() return 111 end,
			C_Item = { GetItemIcon = function() error("C_Item.GetItemIcon(itemID) must never be called") end },
		}, nil, function()
			panel:SetItem({ key = "test:refresh-1", id = 5, name = "Piedra férrea", quality = 1, icon = "" })
			panel:Refresh()
		end)
		AssertEq(tex:GetTexture(), 111, "the header texture holds the resolved icon after Refresh")
		AssertTrue(tex:IsShown(), "the header texture is shown")
		AssertTrue(tex:GetParent():IsShown(), "the icon holder is shown")
	end)

	Test("SideChartPanel: icon.diag is logged once per item key with the applied candidate and read-back", function()
		known = {}
		AddKnown(111)
		AddKnown(222)
		local recorded = {}
		WithClient({
			GetItemIcon = function() return 111 end,
			C_Item = { GetItemIcon = function() error("C_Item.GetItemIcon(itemID) must never be called") end },
		}, {
			{
				table = Agio, key = "Log", value = function(level, mod, evt, msg, data)
					recorded[#recorded + 1] = { level = level, mod = mod, evt = evt, data = data }
				end,
			},
		}, function()
			local panel = BuildPanel()
			local item = { key = "test:diag-a", id = 5, name = "Diag A", quality = 1, icon = "" }
			panel:SetItem(item)
			panel:SetItem(item) -- the same key again: no second entry
			panel:SetItem({ key = "test:diag-b", id = 5, name = "Diag B", quality = 1, icon = "" })
		end)

		local diag = {}
		for i = 1, #recorded do
			if recorded[i].evt == "icon.diag" then
				diag[#diag + 1] = recorded[i]
			end
		end
		AssertEq(#diag, 2, "one icon.diag entry per item key")
		AssertEq(diag[1].level, "debug", "the diagnostic is a debug entry")
		AssertEq(diag[1].mod, "ah.sidechart", "the diagnostic module")
		AssertEq(diag[1].data.item, "test:diag-a", "the first key")
		AssertEq(diag[1].data.candidates, 1, "one candidate from the client chain")
		AssertEq(diag[1].data.applied, 111, "the applied candidate")
		AssertEq(diag[1].data.got, 111, "the read-back texture")
		AssertEq(diag[1].data.shown, true, "the texture is shown")
		AssertEq(diag[1].data.alpha, 1, "the texture alpha")
		AssertEq(diag[1].data.w, 0, "the texture width (the stub has no layout)")
		AssertTrue(type(diag[1].data.level) == "number", "the holder frame level is recorded")
		AssertEq(diag[2].data.item, "test:diag-b", "the second key is logged on its own")
	end)
end
