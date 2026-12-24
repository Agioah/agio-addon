-- Offline tests for the Auction House side chart's visibility by tab (Agio_AH/UI/SideChartPanel.lua, Agio_AH/UI/AHFrame.lua):
-- the tab owns the panel. On "Mis subastas" (auctions) the panel is hidden, and a later Refresh (a price or history update
-- while the tab is open) must not draw it over the auctions list. Its empty state is shown again when the tab allows it.
-- The behaviour part builds the real panel on a widget stub; the wiring part reads the module sources.
-- Loaded by tests/run.lua after SideChartPanel:
--   assert(loadfile("../tests/ah_chart_host_visibility.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and Agio table the tests replace is restored, also when a test fails.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(Agio.UI and Agio.UI.SideChartPanel, "ah_chart_host_visibility: Agio_AH/UI/SideChartPanel.lua must load first")

	local ITEM = { key = "test:host-visibility", id = 5, name = "Piedra férrea", quality = 1, icon = "" }

	-- Replaces globals and Agio fields for fn, then restores them (also when fn fails).
	local function WithStubs(globals, fields, fn)
		local savedGlobals, savedFields = {}, {}
		for key, value in pairs(globals) do
			savedGlobals[key] = rawget(_G, key)
			_G[key] = value
		end
		for i = 1, #fields do
			savedFields[i] = fields[i].tbl[fields[i].key]
			fields[i].tbl[fields[i].key] = fields[i].value
		end
		local ok, result = pcall(fn)
		for i = #fields, 1, -1 do
			fields[i].tbl[fields[i].key] = savedFields[i]
		end
		for key in pairs(globals) do
			_G[key] = savedGlobals[key]
		end
		if not ok then
			error(result, 0)
		end
		return result
	end

	-- ---------------------------------------------------------------------------
	-- Widget stub: a frame tree with the visibility the panel reads back.
	-- ---------------------------------------------------------------------------
	local NewWidget
	local Methods = {}
	local Widget = {}

	function Methods:GetParent() return self.__parent end
	function Methods:GetFrameLevel() return self.__level end
	function Methods:SetFrameLevel(level) self.__level = level or 0 end
	function Methods:GetDrawLayer() return self.__layer, 0 end
	function Methods:SetAlpha(alpha) self.__alpha = alpha or 1 end
	function Methods:GetAlpha() return self.__alpha end
	function Methods:SetTexture(tex)
		self.__texture = (tex ~= nil and tex ~= "" and tex ~= 0) and tex or nil
	end
	function Methods:GetTexture() return self.__texture end
	function Methods:CreateTexture(_, layer) return NewWidget("Texture", layer, self) end
	function Methods:CreateMaskTexture(_, layer) return NewWidget("Texture", layer, self) end
	function Methods:CreateFontString(_, layer) return NewWidget("FontString", layer, self) end
	function Methods:SetScript(event, fn) self.__scripts[event] = fn end
	function Methods:Show() self.__shown = true end
	function Methods:Hide() self.__shown = false end
	function Methods:IsShown() return self.__shown == true end
	function Methods:SetShown(shown) self.__shown = shown and true or false end
	function Methods:SetText(text) self.__text = tostring(text or "") end
	function Methods:GetText() return self.__text end
	function Methods:SetSize(width, height) self.__w, self.__h = width or 0, height or 0 end
	function Methods:SetWidth(width) self.__w = width or 0 end
	function Methods:SetHeight(height) self.__h = height or 0 end
	function Methods:GetWidth() return self.__w end
	function Methods:GetHeight() return self.__h end

	-- Every other WoW widget method (SetPoint, SetData, GetStringWidth, ...) is a no-op.
	Widget.__index = function(self, key)
		local method = Methods[key]
		if method then
			return method
		end
		if type(key) == "string" and key:match("^%u") then
			return function() end
		end
		return nil
	end

	function NewWidget(kind, layer, parent)
		local w = setmetatable({
			__kind = kind, __layer = layer, __parent = parent, __shown = true, __text = "",
			__w = 0, __h = 0, __alpha = 1, __texture = nil, __scripts = {}, __children = {},
			__level = (type(parent) == "table" and type(parent.__level) == "number") and (parent.__level + 1) or 1,
		}, Widget)
		if type(parent) == "table" and parent.__children then
			parent.__children[#parent.__children + 1] = w
		end
		return w
	end

	local ThemeStub = {
		Paint = function() end,
		CreateText = function(parent) return NewWidget("FontString", nil, parent) end,
		Button = {
			Create = function(parent, opts)
				local b = NewWidget("Button", nil, parent)
				b.__label = type(opts) == "table" and opts.text or opts
				b.__onClick = type(opts) == "table" and opts.onClick or nil
				return b
			end,
		},
		Token = function() return { 0.4, 0.6, 1, 1 } end,
		SetButtonActive = function() end,
		QualityColor = function() return 1, 1, 1 end,
		OnFontsChanged = function() end,
	}

	local function BuildPanel()
		return WithStubs({
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = { After = function() end },
			GetItemIcon = function() return 111 end,
			GetLocale = function() return "enUS" end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{
				tbl = Agio.UI, key = "ChartWidget",
				value = { Create = function(parent) return NewWidget("Frame", nil, parent) end },
			},
		}, function()
			return Agio.UI.SideChartPanel.Create(NewWidget("Frame"))
		end)
	end

	Test("ah chart host visibility: a tab that hides the columns hides the panel, and a selection does not show it again", function()
		local panel = BuildPanel()
		AssertTrue(panel:IsShown(), "the panel is shown by default (the host allows it)")
		panel:SetHostAllowed(false)
		AssertTrue(not panel:IsShown(), "the disallowed tab hides the panel")
		panel:SetItem(ITEM)
		AssertTrue(panel:HasItem(), "the item is selected")
		AssertTrue(not panel:IsShown(), "selecting an item (Refresh) does not show the panel over the disallowed tab")
		panel:Refresh()
		AssertTrue(not panel:IsShown(), "a later Refresh (history or price update) keeps it hidden")
	end)

	Test("ah chart host visibility: an allowed tab shows the panel, even without a selection (empty state)", function()
		local panel = BuildPanel()
		panel:SetHostAllowed(false)
		panel:SetHostAllowed(true)
		AssertTrue(panel:IsShown(), "the allowed tab shows the panel with no item selected")
		AssertTrue(not panel:HasItem(), "no item is selected")
		panel:SetHostAllowed(nil)
		AssertTrue(panel:IsShown(), "nil counts as allowed")
		panel:SetHostAllowed(false)
		panel:SetItem(ITEM)
		panel:SetHostAllowed(true)
		AssertTrue(panel:IsShown(), "allowing the tab again shows the selected item's panel")
	end)

	-- ---------------------------------------------------------------- wiring (source)
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		return src
	end

	Test("ah chart host visibility: AHFrame gives the Buy aside's decision to the panel through SetHostAllowed", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find("sideChart:SetHostAllowed(showPriceAside)", 1, true) ~= nil,
			"SelectTab hands the Buy aside decision to the panel")
		AssertTrue(frame:find("else%s+sideChart:SetShown%(showPriceAside%)%s+end") ~= nil,
			"SetShown remains only as the fallback when SetHostAllowed is missing")
	end)

	Test("ah chart host visibility: Refresh shows the panel only while the host allows it", function()
		local panel = ReadSource("Agio_AH/UI/SideChartPanel.lua")
		AssertTrue(panel:find("if hostAllowed then%s+panel:Show%(%)%s+end") ~= nil,
			"Refresh guards panel:Show() with hostAllowed")
		AssertTrue(panel:find("hostAllowed = (allowed ~= false)", 1, true) ~= nil,
			"SetHostAllowed stores the flag (nil counts as allowed)")
		AssertTrue(panel:find("panel:SetShown(hostAllowed and currentItem", 1, true) == nil,
			"visibility is not tied to the selected item")
	end)
end
