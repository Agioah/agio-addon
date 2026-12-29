-- MaterialsTab reserves the real width of the Search button, so the cost column is never covered (issue #192).
-- The tab and the real button component run against small stubs of the client: the suite's own globals are put back after
-- each test. The files are read here, while the suite loads, because it seals loadfile before the tests run.
return function(Test, AssertEq, AssertTrue)
	local LoadButton = assert(loadfile("Agio/UI/Theme/Components/Button.lua"))
	local LoadMaterialsTab = assert(loadfile("Agio_Professions/UI/MaterialsTab.lua"))

	--- Runs a test that replaces the client's globals, and restores them also when it fails.
	local function IsolatedTest(name, fn)
		Test(name, function()
			local agio, createFrame, uiParent = _G.Agio, _G.CreateFrame, _G.UIParent
			local ok, err = pcall(fn)
			_G.Agio, _G.CreateFrame, _G.UIParent = agio, createFrame, uiParent
			if not ok then
				error(err, 0)
			end
		end)
	end

	local function StripCodes(s)
		local text = tostring(s or "")
		text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
		text = text:gsub("|r", "")
		text = text:gsub("|T.-|t", "")
		return text
	end

	local function Utf8Len(s)
		local _, n = s:gsub("[^\128-\191]", "")
		return n
	end

	local charW = 7
	local currentSearchLabel = "Search"
	local fontChangedSubs = {}

	local function MakeWidget(widgetType, name, parent)
		local w = {
			_type = widgetType,
			_name = name,
			_parent = parent,
			_children = {},
			_regions = {},
			_points = {},
			_scripts = {},
			_w = 0,
			_h = 0,
			_text = "",
			_shown = true,
			_alpha = 1,
			_justifyH = "LEFT",
			_wordWrap = false,
			_maxLines = 0,
		}
		if parent and parent._children and widgetType ~= "Texture" and widgetType ~= "FontString" then
			parent._children[#parent._children + 1] = w
		end
		function w:GetObjectType() return self._type end
		function w:SetSize(width, height) self._w = width or 0; self._h = height or 0 end
		function w:GetSize() return self._w, self._h end
		function w:SetWidth(width) self._w = width or 0 end
		function w:GetWidth() return self._w end
		function w:SetHeight(height) self._h = height or 0 end
		function w:GetHeight() return self._h end
		function w:ClearAllPoints() self._points = {} end
		function w:SetPoint(point, rel, relPoint, x, y)
			if type(rel) == "number" then
				x, y, rel, relPoint = rel, relPoint, self._parent, point
			elseif rel == nil then
				rel = self._parent
				relPoint = relPoint or point
			end
			self._points[#self._points + 1] = {
				point = point,
				rel = rel,
				relPoint = relPoint or point,
				x = x or 0,
				y = y or 0,
			}
		end
		function w:GetPoint(index)
			local p = self._points[index or 1]
			if not p then return nil end
			return p.point, p.rel, p.relPoint, p.x, p.y
		end
		function w:GetNumPoints() return #self._points end
		function w:SetAllPoints(rel)
			self:ClearAllPoints()
			self:SetPoint("TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0)
			self:SetPoint("BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0)
		end
		function w:Show() self._shown = true end
		function w:Hide() self._shown = false end
		function w:IsShown() return self._shown end
		function w:IsVisible() return self._shown end
		function w:SetShown(v) self._shown = v and true or false end
		function w:SetAlpha(a) self._alpha = a end
		function w:GetAlpha() return self._alpha end
		function w:SetText(text) self._text = tostring(text or "") end
		function w:GetText() return self._text end
		function w:SetJustifyH(j) self._justifyH = j end
		function w:GetJustifyH() return self._justifyH end
		function w:SetJustifyV() end
		function w:SetWordWrap(v) self._wordWrap = v and true or false end
		function w:GetWordWrap() return self._wordWrap end
		function w:SetMaxLines(n) self._maxLines = n or 0 end
		function w:GetMaxLines() return self._maxLines end
		function w:SetTextColor() end
		function w:SetFont() end
		function w:SetFontObject() end
		function w:SetColorTexture() end
		function w:SetTexture() end
		function w:SetTexCoord() end
		function w:SetVertexColor() end
		function w:SetClipsChildren() end
		function w:EnableMouseWheel() end
		function w:EnableMouse() end
		function w:SetFrameLevel() end
		function w:GetFrameLevel() return 1 end
		function w:SetFrameStrata() end
		function w:GetFrameStrata() return "MEDIUM" end
		function w:GetParent() return self._parent end
		function w:RegisterForClicks() end
		function w:SetScript(ev, fn) self._scripts[ev] = fn end
		function w:HookScript(ev, fn)
			local prev = self._scripts[ev]
			self._scripts[ev] = function(...)
				if prev then prev(...) end
				fn(...)
			end
		end
		function w:GetScript(ev) return self._scripts[ev] end
		function w:GetChildren() return unpack(self._children) end
		function w:GetRegions() return unpack(self._regions) end
		function w:CreateTexture(texName)
			local tex = MakeWidget("Texture", texName, self)
			self._regions[#self._regions + 1] = tex
			return tex
		end
		function w:CreateFontString(fsName)
			local fs = MakeWidget("FontString", fsName, self)
			self._regions[#self._regions + 1] = fs
			return fs
		end
		function w:GetStringWidth()
			return Utf8Len(StripCodes(self._text)) * charW
		end
		return w
	end

	local function FireFontsChanged()
		for i = 1, #fontChangedSubs do
			fontChangedSubs[i]()
		end
	end

	local function RightOffset(widget)
		for i = 1, #widget._points do
			local p = widget._points[i]
			if p.point == "RIGHT" and p.relPoint == "RIGHT" then
				return p.x
			end
		end
		return nil
	end

	local function LeftOffset(widget)
		for i = 1, #widget._points do
			local p = widget._points[i]
			if p.point == "LEFT" and p.relPoint == "LEFT" then
				return p.x
			end
		end
		return nil
	end

	local function SetupGlobals()
		fontChangedSubs = {}
		_G.CreateFrame = function(kind, name, parent)
			return MakeWidget(kind, name, parent)
		end
		_G.UIParent = MakeWidget("Frame", "UIParent", nil)
		_G.Agio = {
			UI = {},
			Guard = function(_, _, fn) return fn end,
			SafeCall = function(_, _, fn, ...) return pcall(fn, ...) end,
			Log = function() end,
			Client = { Has = function() return false end },
			Money = { FormatCompact = function(v) return tostring(v or 0) .. "g" end },
			Strings = {
				T = function(_, key)
					if key == "mat_search" then return currentSearchLabel end
					if key == "src_ah" then return "AH" end
					if key == "src_npc" then return "NPC" end
					if key == "src_craft" then return "Craft" end
					return key
				end,
			},
			Theme = {
				Token = function() return { 1, 1, 1, 1, r = 1, g = 1, b = 1 } end,
				Paint = function() end,
				PaintItemIcon = function() end,
				Color = function() end,
				Stripe = function() end,
				FitCell = function(fs, text) fs:SetText(text) end,
				MutedCell = function() end,
				SetTextColor = function() end,
				MeasureText = function(fs, fallback)
					if fs and fs.GetStringWidth then
						return math.ceil(fs:GetStringWidth())
					end
					return fallback or 0
				end,
				CreateText = function(parent)
					return parent:CreateFontString()
				end,
				Tooltip = { Show = function() end, Hide = function() end },
				Choice = {
					CreateFilterButton = function(parent)
						return MakeWidget("Button", nil, parent)
					end,
				},
				Window = {
					SIZES = { advisor = { def = { 860, 580 } } },
				},
				Text = {
					Apply = function() end,
					MiddleY = function() return 0 end,
					OnFontsChanged = function(fn)
						fontChangedSubs[#fontChangedSubs + 1] = fn
					end,
				},
				Button = {},
			},
		}
		-- Load the real Theme Button component so FitButton runs unmodified.
		LoadButton()
	end

	local function CreateTab(rows, viewportW)
		local MaterialsTab = LoadMaterialsTab()
		local host = MakeWidget("Frame", "TestHost", _G.UIParent)
		local tab = MaterialsTab.Create(host, {
			Filters = {
				Track = function(b) return b end,
				Multi = function() return {} end,
				SOURCE = {},
			},
			GetMaterials = function()
				return { rows = rows, totalCost = 46500 }
			end,
			managedItemInfo = true,
		})
		tab.viewport:SetSize(viewportW or 820, 320)
		tab.Render()
		return tab
	end

	local function FindHeaderTexts(tab)
		local head = tab.tourParts.head
		local byText = {}
		local actionHead = nil
		for i = 1, #head._regions do
			local r = head._regions[i]
			local t = r:GetText()
			if t == "" then
				actionHead = r
			else
				byText[t] = r
			end
		end
		return byText, actionHead
	end

	local function CheckCase(label, text, cw, viewportW)
		SetupGlobals()
		currentSearchLabel = text
		charW = cw
		local tab = CreateTab({
			{ itemID = 10940, name = "Strange Dust", source = "AH", need = 20, have = 0, buy = 20, cost = 46500 },
		}, viewportW)
		local row = tab.pool[1]
		AssertTrue(row ~= nil, label .. ": row 1 rendered")
		local btn = row._action
		AssertTrue(btn ~= nil, label .. ": Search button created")
		AssertEq(btn:GetText(), text, label .. ": button label matches")

		local expectedBtnW = math.max(64, Utf8Len(text) * cw + 30)
		AssertEq(btn:GetWidth(), expectedBtnW, label .. ": FitButton width matches real formula")

		local actionSlotRight = RightOffset(row._actionSlot)
		local costRight = RightOffset(row._cost)
		AssertTrue(actionSlotRight ~= nil and costRight ~= nil, label .. ": action slot and cost have RIGHT offsets")
		local btnLeft = actionSlotRight - btn:GetWidth()
		local gap = btnLeft - costRight
		AssertTrue(gap >= 6, string.format("%s: cost must not be covered by button (gap=%s, btnW=%s, actionSlotW=%s, costRight=%s)",
			label, tostring(gap), tostring(btn:GetWidth()), tostring(row._actionSlot:GetWidth()), tostring(costRight)))

		-- Header and row columns stay aligned (header offset == VIEW_RIGHT + row offset, where VIEW_RIGHT = -8).
		local headers, hAction = FindHeaderTexts(tab)
		local VIEW_RIGHT = -8
		AssertTrue(hAction ~= nil, label .. ": action header exists")
		AssertEq(RightOffset(hAction), VIEW_RIGHT + actionSlotRight, label .. ": action header aligned with row")
		AssertEq(hAction:GetWidth(), row._actionSlot:GetWidth(), label .. ": action header width matches slot width")
		AssertEq(RightOffset(headers.mat_col_cost), VIEW_RIGHT + costRight, label .. ": cost header aligned with row")
		AssertEq(RightOffset(headers.mat_col_buy), VIEW_RIGHT + RightOffset(row._buy), label .. ": buy header aligned with row")
		AssertEq(RightOffset(headers.mat_col_have), VIEW_RIGHT + RightOffset(row._have), label .. ": have header aligned with row")
		AssertEq(RightOffset(headers.mat_col_need), VIEW_RIGHT + RightOffset(row._need), label .. ": need header aligned with row")
		AssertEq(RightOffset(headers.mat_col_source), VIEW_RIGHT + RightOffset(row._source), label .. ": source header aligned with row")
		AssertEq(RightOffset(headers.hdr_material), VIEW_RIGHT + RightOffset(row._name), label .. ": material header aligned with row")

		-- Material name column still has a reasonable width at the default window size (860 x 580).
		local nameWidth = (viewportW or 820) + RightOffset(row._name) - LeftOffset(row._name)
		AssertTrue(nameWidth >= 100, string.format("%s: name column width stays reasonable (got %s)", label, tostring(nameWidth)))
	end

	IsolatedTest("MaterialsTab reserves real Search button width (en, normal scale)", function()
		CheckCase("en/7px", "Search", 7, 820)
	end)

	IsolatedTest("MaterialsTab reserves real Buscar button width (es, normal scale)", function()
		CheckCase("es/7px", "Buscar", 7, 820)
	end)

	IsolatedTest("MaterialsTab reserves real width for long translation (fr, normal scale)", function()
		CheckCase("fr/7px", "Rechercher", 7, 820)
	end)

	IsolatedTest("MaterialsTab reserves real width at max text scale (es, 10px)", function()
		CheckCase("es/10px", "Buscar", 10, 820)
	end)

	IsolatedTest("MaterialsTab keeps 64px minimum when label fits inside 64px", function()
		CheckCase("short/4px", "Go", 4, 820)
	end)

	IsolatedTest("MaterialsTab keeps reasonable name column width in narrow viewport (680px)", function()
		CheckCase("es/7px/680", "Buscar", 7, 680)
	end)

	IsolatedTest("MaterialsTab updates reserved width on font scale and language changes", function()
		SetupGlobals()
		currentSearchLabel = "Search"
		charW = 7
		local tab = CreateTab({
			{ itemID = 10940, name = "Strange Dust", source = "AH", need = 20, have = 0, buy = 20, cost = 46500 },
		}, 820)
		local row = tab.pool[1]
		AssertEq(row._action:GetWidth(), 72, "initial Search width")
		AssertTrue((RightOffset(row._actionSlot) - row._action:GetWidth()) - RightOffset(row._cost) >= 6, "initial gap >= 6")

		-- Font scale grows live: OnFontsChanged fires and FitButton widens the button.
		charW = 11
		FireFontsChanged()
		AssertEq(row._action:GetWidth(), 96, "font scale widens button")
		AssertTrue((RightOffset(row._actionSlot) - row._action:GetWidth()) - RightOffset(row._cost) >= 6, "gap >= 6 after font scale")

		-- Language switches to a shorter label and re-renders.
		currentSearchLabel = "Go"
		charW = 5
		tab.Render()
		AssertEq(row._action:GetText(), "Go", "button text updated on language change")
		AssertEq(row._action:GetWidth(), 64, "button shrinks back to minWidth")
		AssertEq(row._actionSlot:GetWidth(), 64, "reserved slot shrinks back to minWidth")
		AssertTrue((RightOffset(row._actionSlot) - row._action:GetWidth()) - RightOffset(row._cost) >= 6, "gap >= 6 after language change")
	end)
end
