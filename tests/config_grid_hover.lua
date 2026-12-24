-- Offline tests for the hover paint of the configuration grids (Agio/UI/ConfigWindow.lua):
-- the offer-columns preview headers (Subasta > Grilla de Ofertas) and the rows of the tooltip lines list (Tooltips). Spec: docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Hover paint in the configuration grids".
-- Loaded by tests/run.lua after tests/config_column_list.lua, with a copy of its client stub:
--   assert(loadfile("../tests/config_grid_hover.lua"))()(Test, AssertEq, AssertTrue)
-- The stub's IsMouseOver is settable per frame: `frame.__mouseOver = true` puts the mouse over it.
-- Every global the tests replace is restored afterwards.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local OfferColumns = Agio.MODULES and Agio.MODULES.OfferColumns
assert(Agio and Agio.Theme and Agio.Config and Agio.Kit and Agio.UI and OfferColumns, "grid_hover: the core modules must be loaded first")

-- ---------------------------------------------------------------------------
-- Frame stub: the widget methods the configuration window calls. Any other capitalised method is a no-op.
-- ---------------------------------------------------------------------------
local function Noop() end
local M = {}
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then return v end
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then return Noop end
	return nil
end

local function NewPiece(kind, parent)
	local o = setmetatable({
		__type = kind, __scripts = {}, __shown = true, __text = "", __w = 0, __h = 0,
		__points = {}, __alpha = 1, __children = {}, __parent = parent,
	}, Meta)
	if parent and parent.__children then parent.__children[#parent.__children + 1] = o end
	return o
end

local saved = {} -- { name, previous } for every global replaced by the stub
local function SetGlobal(name, value)
	saved[#saved + 1] = { name, rawget(_G, name) }
	_G[name] = value
end
local function RestoreGlobals()
	for i = #saved, 1, -1 do
		_G[saved[i][1]] = saved[i][2]
	end
	saved = {}
end

local function NewFrame(frameType, name, parent)
	local f = NewPiece(frameType or "Frame", parent)
	f.__name = name
	if name then SetGlobal(name, f) end
	return f
end

function M:SetScript(event, fn) self.__scripts[event] = fn end
function M:GetScript(event) return self.__scripts[event] end
function M:Show()
	if self.__shown then return end
	self.__shown = true
	if self.__scripts.OnShow then self.__scripts.OnShow(self) end
end
function M:Hide()
	if not self.__shown then return end
	self.__shown = false
	if self.__scripts.OnHide then self.__scripts.OnHide(self) end
end
function M:IsShown() return self.__shown == true end
function M:IsVisible() return self.__shown == true end
function M:SetSize(w, h)
	self.__w, self.__h = w or 0, h or 0
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self) end
end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetParent() return self.__parent end
function M:GetEffectiveScale() return 1 end
function M:GetFrameLevel() return self.__level or 1 end
function M:SetFrameLevel(level) self.__level = level end
function M:GetAlpha() return self.__alpha or 1 end
function M:SetAlpha(a) self.__alpha = a end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateMaskTexture() return NewPiece("Texture", self) end
function M:ClearAllPoints() self.__points = {} end
function M:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then
		rel, relPoint, x, y = self.__parent, point, rel, relPoint
	end
	if rel == nil then rel = self.__parent end
	local entry = { point, rel, relPoint or point, x or 0, y or 0 }
	local replaced = false
	for i, p in ipairs(self.__points) do
		if p[1] == point then
			self.__points[i] = entry
			replaced = true
		end
	end
	if not replaced then self.__points[#self.__points + 1] = entry end
end
function M:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], p[2], p[3], p[4], p[5]
end
-- Texture colour, mouse-over state and text justification, recorded for the assertions below.
function M:SetColorTexture(r, g, b, a) self.__color = { r, g, b, a } end
function M:IsMouseOver() return self.__mouseOver == true end
function M:SetJustifyH(j) self.__justify = j end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end

-- ---------------------------------------------------------------------------
-- Client globals: the mouse state the drags poll
-- ---------------------------------------------------------------------------
local cursorX, cursorY, buttonDown = 0, 0, false
local PREVIEW_LEFT = 100  -- screen x of the offer preview header's left edge
local LIST_TOP = 1000     -- screen y of the tooltip lines list's top edge
local realNotify          -- Agio.Kit.Notify, put back after each client run

local function InstallClient()
	SetGlobal("CreateFrame", NewFrame)
	SetGlobal("UIParent", NewFrame("Frame", "UIParent"))
	SetGlobal("Minimap", NewFrame("Frame", "Minimap"))
	SetGlobal("GameTooltip", NewFrame("GameTooltip", "GameTooltip"))
	SetGlobal("UISpecialFrames", {})
	SetGlobal("SlashCmdList", {})
	SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = Noop })
	SetGlobal("InCombatLockdown", function() return false end)
	SetGlobal("GetLocale", function() return "esMX" end)
	SetGlobal("GetTime", function() return 1000 end)
	SetGlobal("C_Timer", { After = function() end })
	SetGlobal("GameMenuFrame", nil)
	SetGlobal("Settings", nil)
	SetGlobal("SettingsPanel", nil)
	SetGlobal("InterfaceOptions_AddCategory", nil)
	SetGlobal("HideUIPanel", function(frame) frame:Hide() end)
	SetGlobal("GetCursorPosition", function() return cursorX, cursorY end)
	SetGlobal("IsMouseButtonDown", function(button) return button == "LeftButton" and buttonDown end)
	realNotify = Agio.Kit.Notify
	Agio.Kit.Notify = Noop
end

-- Runs fn with the stub installed and the globals restored afterwards, even when fn fails.
local function WithClient(fn)
	saved = {}
	cursorX, cursorY, buttonDown = 0, 0, false
	InstallClient()
	local ok, err = pcall(fn)
	RestoreGlobals()
	Agio.Kit.Notify = realNotify
	if not ok then error(err, 0) end
end

local function CT(key) return Agio.UI.ConfigText(key) end

local function Subtree(root, out)
	out = out or {}
	out[#out + 1] = root
	for _, child in ipairs(root.__children or {}) do Subtree(child, out) end
	return out
end

-- The button whose text is `label`; the last match wins, as the window's own labels are unique per page.
local function ClickLabel(root, label)
	local hit
	for _, w in ipairs(Subtree(root)) do
		if (w._lbl and w._lbl:GetText() == label) or (w.__type == "Button" and w.__text == label) then hit = w end
	end
	assert(hit, "no hay boton con el texto " .. tostring(label))
	hit:Click()
end

-- Opens the configuration window on a module page; returns the window frame.
local function OpenPage(modKey)
	OfferColumns.ResetDefaults()
	assert(loadfile("Agio/UI/Config/ConfigStrings.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigTooltips.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigColumns.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigAH.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigMail.lua"))()
	assert(loadfile("Agio_Professions/UI/ConfigProfessionsPage.lua"))()
	assert(loadfile("Agio_Accounting/UI/ConfigAccounting.lua"))()
	assert(loadfile("Agio_Deals/UI/ConfigDealsPage.lua"))()
	assert(loadfile("Agio_Farm/UI/ConfigFarmPage.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigUI.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigGame.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigData.lua"))()
	assert(loadfile("Agio/UI/Config/ConfigAbout.lua"))()
	assert(loadfile("Agio/UI/ConfigWindow.lua"))()
	Agio.UI.OpenConfig("test")
	local cfg = _G.AgioConfigFrame
	assert(cfg and cfg:IsShown(), "la ventana de configuracion no se mostro")
	ClickLabel(cfg, CT(modKey))
	return cfg
end

-- Subasta > Grilla de Ofertas: the preview header buttons (created in layout order) and their shared parent. The columns
-- block has no chips and no header drag: its list lines reorder (tests/config_column_list.lua).
local function OpenOfferGrid()
	local cfg = OpenPage("cfg_mod_ah")
	local btns, hdr = {}, nil
	for _, w in ipairs(Subtree(cfg)) do
		if w.__type == "Button" and w._colKey and w.__parent then
			btns[#btns + 1] = w
			hdr = w.__parent
		end
	end
	assert(hdr and #btns > 0, "la grilla no creo cabeceras de la vista previa")
	local previewBox = hdr:GetParent()
	-- A realistic width for the layout, then the preview lays its headers out again.
	previewBox:SetWidth(600)
	previewBox.__scripts.OnSizeChanged(previewBox)
	hdr.GetLeft = function() return PREVIEW_LEFT end
	return { hdr = hdr, btns = btns }
end

-- Tooltips page: the tooltip lines list. Rows are the buttons that carry their line's order index.
local function OpenTooltipLines()
	local cfg = OpenPage("cfg_mod_tooltips")
	local rows = {}
	for _, w in ipairs(Subtree(cfg)) do
		if w.__type == "Button" and w._upBtn and w._orderIdx then rows[w._orderIdx] = w end
	end
	assert(#rows >= 3, "la lista de lineas del tooltip no creo filas suficientes")
	local listBox = rows[1].__parent
	listBox.GetTop = function() return LIST_TOP end
	return { rows = rows, listBox = listBox }
end

-- Screen y of the middle of tooltip row `n`: every row is as tall as its content (the rows the list lays out), read from the row.
local function RowCentreY(rows, n)
	local rowH = rows[1].__h
	return LIST_TOP - (n - 0.5) * rowH
end

-- ---------------------------------------------------------------------------
-- Colour assertions. Texture colours are recorded by the stub's SetColorTexture.
-- ---------------------------------------------------------------------------
local WHITE, BLACK = { 1, 1, 1 }, { 0, 0, 0 }
local function AccentRgb()
	local a = Agio.Theme.Token("acc")
	return { a[1], a[2], a[3] }
end

local function Matches(tex, rgb, alpha)
	local c = tex.__color
	if not c then return false end
	return math.abs(c[1] - rgb[1]) < 1e-6 and math.abs(c[2] - rgb[2]) < 1e-6
		and math.abs(c[3] - rgb[3]) < 1e-6 and math.abs(c[4] - alpha) < 1e-6
end

local function AssertPaint(tex, rgb, alpha, msg)
	local c = tex.__color
	local got = c and string.format("%.2f %.2f %.2f %.2f", c[1], c[2], c[3], c[4]) or "none"
	AssertTrue(Matches(tex, rgb, alpha), msg .. " (got " .. got .. ")")
end

-- ---------------------------------------------------------------------------
-- Tests
-- ---------------------------------------------------------------------------
Test("Grid hover: a header under the mouse is the accent at 0.16 and leaving it restores the idle white 0.04", function()
	WithClient(function()
		local g = OpenOfferGrid()
		local b = g.btns[1]
		AssertPaint(b._bg, WHITE, 0.04, "idle header")
		b.__scripts.OnEnter(b)
		AssertTrue(b._hovered == true, "entering the header did not set its hover")
		AssertPaint(b._bg, AccentRgb(), 0.16, "hovered header")
		AssertPaint(g.btns[2]._bg, WHITE, 0.04, "a header the mouse is not over changed colour")
		b.__mouseOver = false
		b.__scripts.OnLeave(b)
		AssertTrue(not b._hovered, "leaving the header did not clear its hover")
		AssertPaint(b._bg, WHITE, 0.04, "header after leaving")
	end)
end)

Test("Grid hover: a tooltip line under the mouse is the accent at 0.12 and leaving it restores its plain tone", function()
	WithClient(function()
		local g = OpenTooltipLines()
		local row = g.rows[2]
		AssertPaint(row._bg, BLACK, 0, "idle row")
		row.__scripts.OnEnter(row)
		AssertPaint(row._bg, AccentRgb(), 0.12, "hovered tooltip row")
		row.__mouseOver = false
		row.__scripts.OnLeave(row)
		AssertTrue(not row._hovered, "leaving the row did not clear its hover")
		AssertPaint(row._bg, BLACK, 0, "row after leaving")
		AssertPaint(g.rows[1]._bg, BLACK, 0, "another row changed")
	end)
end)

Test("Grid hover: hiding a hovered header or tooltip line clears its hover and paints the base tone", function()
	WithClient(function()
		local g = OpenOfferGrid()
		local b = g.btns[1]
		b.__scripts.OnEnter(b)
		b:Hide()
		AssertTrue(not b._hovered, "a hidden header kept its hover")
		AssertPaint(b._bg, WHITE, 0.04, "hidden header")
		b:Show()
		AssertPaint(b._bg, WHITE, 0.04, "header shown again without the mouse")

		local t = OpenTooltipLines()
		local row = t.rows[3]
		row.__scripts.OnEnter(row)
		row:Hide()
		AssertTrue(not row._hovered, "a hidden tooltip line kept its hover")
		AssertPaint(row._bg, BLACK, 0, "hidden tooltip line")
	end)
end)

Test("Grid hover: the grid OnUpdate clears a cell whose mouse left without an OnLeave, and keeps one still under the mouse", function()
	WithClient(function()
		local g = OpenOfferGrid()
		local b = g.btns[2]
		b.__scripts.OnEnter(b)
		b.__mouseOver = false -- the mouse left without an OnLeave (a child button or a re-layout took it)
		g.hdr.__scripts.OnUpdate(g.hdr)
		AssertTrue(not b._hovered, "the header row's OnUpdate did not clear the header the mouse left")
		AssertPaint(b._bg, WHITE, 0.04, "header cleared by the grid check")

		local still = g.btns[3]
		still.__scripts.OnEnter(still)
		still.__mouseOver = true
		g.hdr.__scripts.OnUpdate(g.hdr)
		AssertTrue(still._hovered == true, "the grid check cleared a header the mouse is still over")

		local t = OpenTooltipLines()
		local row = t.rows[4]
		row.__scripts.OnEnter(row)
		row.__mouseOver = false
		t.listBox.__scripts.OnUpdate(t.listBox)
		AssertTrue(not row._hovered, "the list's OnUpdate did not clear the tooltip line the mouse left")
		AssertPaint(row._bg, BLACK, 0, "tooltip line cleared by the list check")
	end)
end)

Test("Grid hover: after a tooltip line drop the line under the cursor is hovered and the others are base", function()
	WithClient(function()
		local t = OpenTooltipLines()
		local rows, listBox = t.rows, t.listBox
		rows[1].__scripts.OnEnter(rows[1]) -- the drag starts on a hovered line
		rows[1].__mouseOver = false
		-- Press line 1 and drag it down to line 3, then release with the mouse over line 3.
		buttonDown = true
		cursorY = RowCentreY(rows, 1)
		rows[1].__scripts.OnMouseDown(rows[1], "LeftButton")
		cursorY = RowCentreY(rows, 3)
		listBox.__scripts.OnUpdate(listBox)
		rows[3].__mouseOver = true
		buttonDown = false
		listBox.__scripts.OnUpdate(listBox)
		AssertTrue(rows[3]._hovered == true, "the line under the cursor after the drop is not hovered")
		AssertPaint(rows[3]._bg, AccentRgb(), 0.12, "line under the cursor after the drop")
		for i = 1, #rows do
			if i ~= 3 then
				AssertTrue(not rows[i]._hovered, "line " .. i .. " is hovered after the drop with no mouse on it")
			end
		end
		AssertPaint(rows[1]._bg, BLACK, 0, "the dragged line after the drop")
	end)
end)

end
