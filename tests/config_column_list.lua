-- Offline tests of the columns block of the configuration window (Agio/UI/Config/ConfigColumns.lua), with the Auction
-- House offer grid as its example: the list of the columns in their saved order, the arrows that move one step and are inert
-- at the ends, the checkbox that shows and hides a column (the last visible one is refused with a toast), the texts of
-- every catalog entry (short header, full name and meaning in es and en, no voseo, a short header of at most 9 characters),
-- and the header tooltip of the preview and of a real grid header ("<full name>: <meaning>"). It also checks the meaning written
-- under each line's name (the prototype's Spanish words, both languages), that a row takes the height of its name over its
-- meaning at every text size (uiFontOffset 0-4) without overlap, and that a drag over the taller rows lands on its row, for the
-- offer columns and for the tooltip lines. It also checks the highlight of a dragged or arrow-moved line (the lift, the preview
-- header's hover paint, the flash, the clear at every end, the key it follows, the fixed column that never gets it), for the
-- columns block and the tooltip lines.
-- Loaded by tests/run.lua, with a copy of the client stub of the configuration tests (the same stub as config_grid_hover.lua).
-- Every global the tests replace is restored afterwards.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local OfferColumns = Agio.MODULES and Agio.MODULES.OfferColumns
assert(Agio and Agio.Theme and Agio.Config and Agio.Kit and Agio.UI and OfferColumns, "column_list: the core modules must be loaded first")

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
function M:HookScript(event, fn)
	local prev = self.__scripts[event]
	self.__scripts[event] = function(...)
		if prev then prev(...) end
		return fn(...)
	end
end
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
function M:SetTextColor(r, g, b, a) self.__textColor = { r, g, b, a } end
function M:SetColorTexture(r, g, b, a) self.__color = { r, g, b, a } end
function M:IsMouseOver() return self.__mouseOver == true end
function M:SetJustifyH(j) self.__justify = j end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end

-- ---------------------------------------------------------------------------
-- Client globals: the window's frames plus the mouse state the drag polls
-- ---------------------------------------------------------------------------
local cursorX, buttonDown = 0, false -- the mouse state the drag reads (screen units, scale 1)
local PREVIEW_LEFT = 100             -- screen x of the preview header's left edge
local realNotify                     -- Agio.Kit.Notify, put back after each client run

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
	SetGlobal("GetCursorPosition", function() return cursorX, 0 end)
	SetGlobal("IsMouseButtonDown", function(button) return button == "LeftButton" and buttonDown end)
	realNotify = Agio.Kit.Notify
	Agio.Kit.Notify = Noop
end

-- Runs fn with the stub installed and the globals restored afterwards, even when fn fails.
local function WithClient(fn)
	saved = {}
	cursorX, buttonDown = 0, false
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

-- The button (or the frame holding the label) whose text is `label`; the last match wins, as the window's
-- own labels are unique per page.
local function ClickLabel(root, label)
	local hit
	for _, w in ipairs(Subtree(root)) do
		if (w._lbl and w._lbl:GetText() == label) or (w.__type == "Button" and w.__text == label) then hit = w end
	end
	assert(hit, "no hay boton con el texto " .. tostring(label))
	hit:Click()
end

-- ---------------------------------------------------------------------------
-- Opening the Subasta > Grilla de Ofertas page: its list lines (positional: line p shows the p-th column of the order) and
-- the preview headers (by column key).
-- ---------------------------------------------------------------------------
-- Loads the configuration window and opens the page of the module labelled `pageKey` (a cfg_mod_* key).
local function OpenConfigPage(pageKey)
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
	ClickLabel(cfg, CT(pageKey))
	return cfg
end

local function OpenOfferBlock()
	local cfg = OpenConfigPage("cfg_mod_ah")

	local offerKeys = {}
	for _, c in ipairs(OfferColumns.GetCatalog()) do offerKeys[c.key] = true end
	local lines, headers, hdr = {}, {}, nil
	for _, w in ipairs(Subtree(cfg)) do
		if w._chk and w._pos and w._up and w._down and w._key and offerKeys[w._key] then
			lines[w._pos] = w
		end
		if w.__type == "Button" and w._colKey and offerKeys[w._colKey] and w.__parent then
			headers[w._colKey] = w
			hdr = w.__parent
		end
	end
	assert(hdr, "la grilla no creo cabeceras de la vista previa")
	-- A realistic width for the list and the preview, then both lay out again.
	local previewBox = hdr:GetParent()
	previewBox:SetWidth(600)
	previewBox.__scripts.OnSizeChanged(previewBox)
	hdr.GetLeft = function() return PREVIEW_LEFT end
	return { cfg = cfg, lines = lines, headers = headers }
end

local function EntryOf(key)
	for _, c in ipairs(OfferColumns.GetCatalog()) do
		if c.key == key then return c end
	end
	return nil
end

local function Count(text)
	local _, n = string.gsub(text, "[^\128-\191]", "")
	return n
end

-- ---------------------------------------------------------------------------
-- Tests
-- ---------------------------------------------------------------------------
Test("Column list: one line per movable column, in the saved order, named and explained by its catalog texts", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local order = OfferColumns.GetOrder()
		AssertEq(#order, #OfferColumns.GetCatalog(), "every offer column is in the order")
		for p = 1, #order do
			local line = block.lines[p]
			assert(line, "no list line at position " .. p)
			AssertEq(line._key, order[p], "line " .. p .. " follows the saved order")
			local entry = EntryOf(order[p])
			AssertEq(line._fullName, CT(entry.nameKey), "line " .. p .. " shows the full name")
			AssertEq(line._fullHelp, CT(entry.helpKey), "line " .. p .. " shows what the column means")
		end
	end)
end)

Test("Column list: the arrows move a column one step and are inert at the ends", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local lines = block.lines
		local n = #OfferColumns.GetOrder()
		AssertTrue(lines[1]._up._enabled == false, "the up arrow of the first line is off")
		AssertTrue(lines[n]._down._enabled == false, "the down arrow of the last line is off")
		local before = OfferColumns.GetOrder()

		lines[1]._up:Click()
		lines[n]._down:Click()
		AssertTrue(OfferColumns.GetOrder()[1] == before[1] and OfferColumns.GetOrder()[n] == before[n],
			"an inert arrow at an end moved a column")

		lines[2]._up:Click()
		local after = OfferColumns.GetOrder()
		AssertEq(after[1], before[2], "the up arrow moved its column one step up")
		AssertEq(after[2], before[1], "the column it passed moved one step down")
		AssertEq(lines[1]._key, after[1], "the list follows the new order at once")
		AssertEq(lines[2]._key, after[2], "the list follows the new order at once (second line)")

		lines[1]._down:Click()
		AssertEq(OfferColumns.GetOrder()[1], before[1], "the down arrow moved the column back")
	end)
end)

-- The all-columns alignment control (ConfigColumns: beside the Reset button, one Izq. | Centro | Der. for every movable column).
Test("All columns: one control sets every movable column, the preview centres every header and cell, and none is marked while they differ", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local container = block.lines[1]:GetParent():GetParent()
		local all = container._allSeg
		AssertTrue(all ~= nil, "the block has the all-columns control")
		local function ButtonOf(seg, key)
			for _, b in ipairs(seg.buttons) do
				if b.key == key then return b.button end
			end
			return nil
		end
		AssertEq(all.current, "r", "every column is right by default, so the control marks Der.")

		ButtonOf(all, "c"):Click()
		for _, entry in ipairs(OfferColumns.GetCatalog()) do
			AssertEq(OfferColumns.AlignOf(entry.key), "c", "the control centres " .. entry.key)
		end
		AssertEq(all.current, "c", "every column centred: the control marks Centro")
		local headers, cells = 0, 0
		for _, w in ipairs(Subtree(container)) do
			if w._colKey and w.__shown and w._lbl then
				headers = headers + 1
				AssertEq(w._lbl.__justify, "CENTER", "the preview header of " .. w._colKey .. " is centred")
			end
			if w._cells then
				for j = 1, #w._cells do
					if w._cells[j].__shown then
						cells = cells + 1
						AssertEq(w._cells[j].__justify, "CENTER", "a preview cell is centred")
					end
				end
			end
		end
		AssertTrue(headers > 0 and cells > 0, "the preview has headers and cells to check")

		-- One row back to Izq.: the columns differ, so no option of the control is marked.
		local second = block.lines[2]
		ButtonOf(second._seg, "l"):Click()
		AssertEq(all.current, "", "the columns differ: no option of the control is marked")
		AssertEq(OfferColumns.AlignOf(second._key), "l", "the row changed alone")

		-- Reset puts every column back to right, and the control follows it.
		local reset = nil
		for _, w in ipairs(Subtree(container)) do
			if w.__type == "Button" and w._label and w._label:GetText() == CT("cfg_reset") then reset = w end
		end
		AssertTrue(reset ~= nil, "the block has its Reset button")
		reset:Click()
		AssertEq(OfferColumns.AlignOf(second._key), "r", "Reset puts the row back to right")
		AssertEq(all.current, "r", "after Reset every column is right and the control marks Der.")
	end)
end)

Test("All columns: the real offer list takes the centre of a column, as the preview does", function()
	OfferColumns.ResetDefaults()
	OfferColumns.SetAlign("price", "c")
	local result = OfferColumns.ComputeGridLayout(600, function() return 60 end, 60)
	local found = nil
	for _, c in ipairs(result.layout) do
		if c.key == "price" then found = c end
	end
	AssertTrue(found ~= nil, "the price column is in the real offer grid while it is shown")
	if found then AssertEq(found.align, "CENTER", "the real offer grid centres the column as the preview does") end
	OfferColumns.ResetDefaults()
end)

-- The token the name of a line is written in: Theme.Text.Apply colours it with the token's own value.
local function NameToken(line)
	local c = line._name.__textColor
	for _, token in ipairs({ "text", "muted" }) do
		local t = Agio.Theme.Token(token)
		if c and math.abs(c[1] - t[1]) < 1e-6 and math.abs(c[2] - t[2]) < 1e-6 and math.abs(c[3] - t[3]) < 1e-6 then
			return token
		end
	end
	return nil
end

Test("Column list: the checkbox hides a column (its name is muted) and shows it again", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local line = block.lines[2]
		local key = line._key
		AssertTrue(OfferColumns.IsEnabled(key), "the column starts shown")
		line._chk:Click()
		AssertTrue(OfferColumns.IsEnabled(key) == false, "the checkbox did not hide the column")
		AssertEq(line._chk:GetChecked(), false, "the checkbox shows the hidden state")
		AssertEq(NameToken(line), "muted", "a hidden column's name is muted")
		line._chk:Click()
		AssertTrue(OfferColumns.IsEnabled(key), "the checkbox did not show the column again")
		AssertEq(NameToken(line), "text", "a shown column's name has the text colour")
	end)
end)

Test("Column list: the last visible column is never hidden: the checkbox is refused with a toast and stays on", function()
	WithClient(function()
		local notes = {}
		Agio.Kit.Notify = function(text, kind) notes[#notes + 1] = { text = text, kind = kind } end
		local block = OpenOfferBlock()
		local keep = OfferColumns.GetOrder()[1]
		for _, c in ipairs(OfferColumns.GetCatalog()) do
			if c.key ~= keep then OfferColumns.SetEnabled(c.key, false) end
		end
		local line
		for p = 1, #block.lines do
			if block.lines[p]._key == keep then line = block.lines[p] end
		end
		assert(line, "the kept column has no line")
		line._chk:Click()
		AssertTrue(OfferColumns.IsEnabled(keep), "the last visible column was hidden")
		AssertEq(line._chk:GetChecked(), true, "the refused checkbox did not stay on")
		AssertEq(#notes, 1, "the refusal did not raise a toast")
		AssertEq(notes[1].text, CT("cfg_cols_keep_one"), "the toast says at least one column must stay visible")
		AssertEq(notes[1].kind, "warn", "the refusal is a warning")
	end)
end)

Test("Column texts: every offer column has a short header, a full name and a meaning in es and en, with no voseo", function()
	local VOSEO = { "podés", "querés", "tenés", "sabés", "elegí", "marcá", "ordená", "pasá", "mirá", "hacé", "vení", "salí", "abrí" }
	for _, c in ipairs(OfferColumns.GetCatalog()) do
		for _, field in ipairs({ "labelKey", "nameKey", "helpKey" }) do
			AssertTrue(type(c[field]) == "string" and c[field] ~= "", c.key .. " has " .. field)
			local entry = Agio.Strings.Entry("cfg", c[field])
			AssertTrue(type(entry) == "table" and type(entry.es) == "string" and entry.es ~= "", c[field] .. " has an es text")
			AssertTrue(type(entry.en) == "string" and entry.en ~= "", c[field] .. " has an en text")
			for _, word in ipairs(VOSEO) do
				AssertEq(entry.es:find(word, 1, true), nil, c[field] .. " uses no voseo (" .. word .. ")")
			end
		end
		for _, lang in ipairs({ "es", "en" }) do
			local short = Agio.Strings.Entry("cfg", c.labelKey)[lang]
			AssertTrue(Count(short) <= 9, c.key .. " short header in " .. lang .. " is at most 9 characters: " .. short)
		end
	end
end)

Test("Column texts: every real grid column has a short header, a full name and a meaning in es and en", function()
	local GC = Agio.GridColumns
	-- The acc grid's texts are the cfg namespace's cfg_acc_* keys (ConfigAccounting.lua); the others use their own namespace.
	local namespaces = { acc = { "cfg", "cfg_acc_" }, deals = { "deals", "" }, prof = { "prof", "" } }
	for gridId, spec in pairs(namespaces) do
		local ns, prefix = spec[1], spec[2]
		local catalog = GC.Catalog(gridId)
		AssertTrue(#catalog > 0, gridId .. " is registered")
		for _, c in ipairs(catalog) do
			for _, field in ipairs({ "labelKey", "nameKey", "helpKey" }) do
				AssertTrue(type(c[field]) == "string" and c[field] ~= "", gridId .. "/" .. c.key .. " has " .. field)
				local entry = Agio.Strings.Entry(ns, prefix .. c[field])
				AssertTrue(type(entry) == "table" and type(entry.es) == "string" and entry.es ~= "", gridId .. "/" .. c[field] .. " has an es text")
				AssertTrue(type(entry.en) == "string" and entry.en ~= "", gridId .. "/" .. c[field] .. " has an en text")
			end
			for _, lang in ipairs({ "es", "en" }) do
				local short = Agio.Strings.Entry(ns, prefix .. c.labelKey)[lang]
				AssertTrue(Count(short) <= 9, gridId .. "/" .. c.key .. " short header in " .. lang .. " is at most 9 characters: " .. short)
			end
		end
	end
end)

Test("Column tooltip: the preview header shows its full name and its meaning on hover", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local hdr = block.headers["price"]
		assert(hdr, "the preview has no header for the price column")
		local entry = EntryOf("price")
		hdr.__scripts.OnEnter(hdr)
		local tip = _G.GameTooltip
		AssertEq(tip:GetText(), CT(entry.nameKey) .. ": " .. CT(entry.helpKey), "the preview header tooltip is <name>: <meaning>")
		hdr.__scripts.OnLeave(hdr)
		AssertTrue(hdr._hovered ~= true, "leaving the header cleared its hover")
	end)
end)

Test("Column tooltip: a real grid header carries the same tooltip (OfferColumns.PlaceHeaderHit)", function()
	WithClient(function()
		local parent = CreateFrame("Frame", nil, nil)
		local text = CreateFrame("Frame", nil, parent)
		local hits = {}
		local hit = OfferColumns.PlaceHeaderHit(hits, 1, parent, text, "total")
		AssertTrue(hits[1] == hit, "the hover frame is kept at its position")
		hit.__scripts.OnEnter(hit)
		local entry = EntryOf("total")
		AssertEq(_G.GameTooltip:GetText(), CT(entry.nameKey) .. ": " .. CT(entry.helpKey), "the grid header tooltip is <name>: <meaning>")
		hit.__scripts.OnLeave(hit)
		local again = OfferColumns.PlaceHeaderHit(hits, 1, parent, text, "price")
		AssertTrue(again == hit, "placing again reuses the frame")
		AssertEq(hit._key, "price", "the reused frame follows its column")
	end)
end)

Test("Column tooltip: the real grids (offers, sell, advisor, arbitrage) take their header tooltip from the shared helper", function()
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return (text:gsub("\r\n", "\n"))
	end
	local sources = {
		{ "Agio_AH/UI/BuyView.lua", "PlaceHeaderHit" },
		{ "Agio_AH/UI/SellView.lua", "PlaceHeaderHit" },
		{ "Agio_Professions/UI/RecipesTable.lua", "InstallColumnTip" },
		{ "Agio_Deals/UI/DealsWindow.lua", "InstallColumnTip" },
	}
	for _, s in ipairs(sources) do
		local src = ReadSource(s[1])
		AssertTrue(src:find(s[2], 1, true) ~= nil, s[1] .. " shows the column tooltip on its headers")
	end
end)

-- ---------------------------------------------------------------------------
-- Meanings under the names (the prototype's .cfg-gm), a row that takes the height of its content, and a drag over taller rows.
-- The offer columns and the tooltip lines share these checks: both lists lay their rows out the same way.
-- ---------------------------------------------------------------------------
if not (Agio.UI and Agio.UI.ConfigColumns and Agio.UI.ConfigColumns.ROW_PAD) then
	assert(loadfile("Agio/UI/Config/ConfigColumns.lua"))()
end
local ROW_PAD, DESC_GAP = Agio.UI.ConfigColumns.ROW_PAD, 2
local OFFSETS = { 0, 1, 2, 3, 4 }

-- The stand-in for the client's measure: a line of text is 13 px at the base size, 2 px more for each text-size step, at 1.2 of
-- its size. A meaning wraps at 6 px a letter (7.5 px at the largest size) in the width it was given.
local function LineHeight(offset)
	return (13 + 2 * offset) * 1.2
end
local function MeaningLines(fs, offset)
	local perLine = math.max(1, fs:GetWidth() or 0)
	local charW = 6 + 1.5 * offset
	return math.max(1, math.ceil(#fs:GetText() * charW / perLine))
end
local function NameOf(row) return row._name or row._lbl end
local function UpOf(row) return row._up or row._upBtn end
local function DownOf(row) return row._down or row._dnBtn end

-- Every text of the rows measures like the stand-in, at the text size in `state.offset` (read on each measure).
local function MeasureRows(rows, state)
	for p = 1, #rows do
		local row = rows[p]
		NameOf(row).GetStringHeight = function() return LineHeight(state.offset) end
		row._desc.GetStringHeight = function() return MeaningLines(row._desc, state.offset) * LineHeight(state.offset) end
	end
end

-- Asserts that every row has one height, that its name sits over its meaning without overlap, that the meaning stays in its row,
-- and that the arrows are centred on the row. Returns the row height and the most lines a meaning takes.
local function AssertRowsFit(rows, state, msg)
	local h, maxLines = rows[1].__h, 0
	for p = 1, #rows do
		local row = rows[p]
		AssertEq(row.__h, h, msg .. ": row " .. p .. " has the height of the others")
		local nameH = LineHeight(state.offset)
		local lines = MeaningLines(row._desc, state.offset)
		local descH = lines * LineHeight(state.offset)
		maxLines = math.max(maxLines, lines)
		local nameTop = -NameOf(row).__points[1][5]
		local descTop = -row._desc.__points[1][5]
		AssertTrue(nameTop >= 0, msg .. ": the name of row " .. p .. " starts inside the row")
		AssertTrue(nameTop + nameH <= descTop, msg .. ": the meaning of row " .. p .. " overlaps its name")
		AssertTrue(descTop + descH <= h, msg .. ": the meaning of row " .. p .. " leaves its row")
		AssertTrue(h >= nameH + DESC_GAP + descH + 2 * ROW_PAD, msg .. ": row " .. p .. " is shorter than its content")
		AssertEq(UpOf(row).__points[1][5], 0, msg .. ": the up arrow of row " .. p .. " is centred")
		AssertEq(DownOf(row).__points[1][5], 0, msg .. ": the down arrow of row " .. p .. " is centred")
	end
	return h, maxLines
end

-- The screen y of the middle of a row, for a list whose top edge is `top` (the stub's anchors give the row's offset).
local function CentreOf(row, top)
	return top + row.__points[1][5] - row.__h / 2
end

-- Presses a row, drags the cursor over `target`'s row, and releases over it: the drop lands on that row.
local function DragRow(list, from, target, top)
	local cy = 0
	SetGlobal("GetCursorPosition", function() return cursorX, cy end)
	list[1].__parent.GetTop = function() return top end
	buttonDown = true
	cy = CentreOf(list[from], top)
	list[from].__scripts.OnMouseDown(list[from], "LeftButton")
	cy = CentreOf(list[target], top)
	list[1].__parent.__scripts.OnUpdate(list[1].__parent)
	buttonDown = false
	list[target].__scripts.OnMouseUp(list[target], "LeftButton")
end

-- The tooltip page's seven rows, by their order position.
local function OpenTooltipRows()
	local cfg = OpenConfigPage("cfg_mod_tooltips")
	local rows = {}
	for _, w in ipairs(Subtree(cfg)) do
		if w.__type == "Button" and w._upBtn and w._orderIdx then rows[w._orderIdx] = w end
	end
	assert(#rows == 7, "the tooltip page does not show its seven lines")
	return rows
end

Test("Column meanings: every offer line shows its column's meaning under its name, in the client's language", function()
	WithClient(function()
		local block = OpenOfferBlock()
		for _, lang in ipairs({ "esMX", "enUS" }) do
			SetGlobal("GetLocale", function() return lang end)
			Agio.Theme.Text.RefreshLanguage()
			for p = 1, #block.lines do
				local line = block.lines[p]
				local entry = EntryOf(line._key)
				AssertTrue(line._hasMeaning == true, lang .. ": line " .. p .. " has a meaning")
				AssertEq(line._desc:GetText(), CT(entry.helpKey), lang .. ": line " .. p .. " shows its meaning")
			end
		end
	end)
end)

Test("Column meanings: the Auction House offer columns carry the prototype's Spanish meanings word for word (config.js, colAH)", function()
	-- The owners column (VEND.) keeps the addon's own meaning: the addon shows how many sellers sell at a price, the prototype
	-- describes one seller of an offer.
	local expected = {
		mktPct = "Precio de la oferta frente al precio de mercado.",
		qty = "Unidades disponibles en la oferta.",
		price = "Precio de cada unidad.",
		flip = "Lo que ganarías al revender a precio de mercado.",
		total = "Precio total de la oferta.",
		cumQty = "Unidades acumuladas hasta esta oferta.",
		vendorDiff = "Precio que paga un vendedor de NPC.",
		roiPct = "Ganancia en porcentaje.",
		histPct = "Precio frente a su historial reciente.",
	}
	for key, text in pairs(expected) do
		local entry = EntryOf(key)
		AssertTrue(entry ~= nil, key .. " is an offer column")
		AssertEq(Agio.Strings.Entry("cfg", entry.helpKey).es, text, key .. " has the prototype's Spanish meaning")
	end
end)

Test("Column rows: a row takes the height of its name over its meaning at every text size, in Spanish (the longer texts), with no overlap", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local lines = block.lines
		local listBox = lines[1].__parent
		local previewWrap = block.headers["price"].__parent.__parent.__parent
		local state = { offset = 0 }
		MeasureRows(lines, state)
		local wrapsAtLargest = false
		for _, lang in ipairs({ "esMX" }) do
			SetGlobal("GetLocale", function() return lang end)
			for _, offset in ipairs(OFFSETS) do
				state.offset = offset
				Agio.Config.Set("uiFontOffset", offset)
				Agio.Theme.SetFontOffset(offset)
				Agio.Theme.Text.RefreshLanguage()
				local h, maxLines = AssertRowsFit(lines, state, lang .. " at text size " .. offset)
				AssertTrue(listBox.__h >= #lines * h and listBox.__h % h == 0, lang .. " at text size " .. offset .. ": the list is made of its rows")
				AssertEq(previewWrap.__points[1][2], listBox, lang .. " at text size " .. offset .. ": the preview sits under the list")
				AssertEq(previewWrap.__points[1][5], -12, lang .. " at text size " .. offset .. ": the preview keeps its gap under the list")
				if offset == 4 and maxLines >= 2 then wrapsAtLargest = true end
			end
		end
		AssertTrue(wrapsAtLargest, "at the largest text size a meaning wraps onto two lines (the stand-in measures it)")
		Agio.Config.Set("uiFontOffset", 0)
		Agio.Theme.SetFontOffset(0)
	end)
end)

Test("Column rows: a line dragged over another row lands on that row, with the taller rows", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local lines = block.lines
		local listBox = lines[1].__parent
		assert(listBox.__scripts.OnUpdate, "the list polls the drag while it is under the cursor")
		local before = OfferColumns.GetOrder()
		DragRow(lines, 1, 3, 900)
		local after = OfferColumns.GetOrder()
		AssertEq(after[1], before[2], "the first column moved to the second place")
		AssertEq(after[2], before[3], "the second column moved up")
		AssertEq(after[3], before[1], "the dragged column landed on the third row")
	end)
end)

Test("Tooltip lines: every line shows its meaning under its name, in both languages, and the meanings are the prototype's", function()
	WithClient(function()
		local rows = OpenTooltipRows()
		local Page = Agio.UI.ConfigPages.Tooltips
		local order = Agio.Config.GetTooltipLineOrder()
		for _, lang in ipairs({ "esMX", "enUS" }) do
			SetGlobal("GetLocale", function() return lang end)
			Agio.Theme.Text.RefreshLanguage()
			for p = 1, #rows do
				local key = order[p]
				local descKey = Page.LINE_DESC_KEYS[key]
				AssertTrue(descKey ~= nil, "line " .. tostring(key) .. " has a meaning key")
				AssertEq(rows[p]._desc:GetText(), CT(descKey), lang .. ": line " .. p .. " shows its meaning")
			end
		end
		SetGlobal("GetLocale", function() return "esMX" end)
		Agio.Theme.Text.RefreshLanguage()
		local spanish = {
			typical = "Lo que suele costar.",
			lowest = "El más bajo publicado ahora.",
			demand = "Cuántas unidades se venden al día.",
			stock = "Cuántos tienes entre todos tus personajes.",
			marketStock = "Unidades publicadas en el último escaneo completo.",
			vendorSell = "Lo que paga un vendedor.",
			disenchant = "Lo que valen sus materiales al desencantar.",
		}
		for key, text in pairs(spanish) do
			AssertEq(Agio.Strings.Entry("cfg", Page.LINE_DESC_KEYS[key]).es, text, key .. " has the prototype's Spanish meaning (config.js, ttLines)")
		end
	end)
end)

Test("Tooltip rows: a row takes the height of its name over its meaning at every text size, in Spanish (the longer texts), with no overlap", function()
	WithClient(function()
		local rows = OpenTooltipRows()
		local listBox = rows[1].__parent
		local state = { offset = 0 }
		MeasureRows(rows, state)
		for _, lang in ipairs({ "esMX" }) do
			SetGlobal("GetLocale", function() return lang end)
			for _, offset in ipairs(OFFSETS) do
				state.offset = offset
				Agio.Config.Set("uiFontOffset", offset)
				Agio.Theme.SetFontOffset(offset)
				Agio.Theme.Text.RefreshLanguage()
				local h = AssertRowsFit(rows, state, "tooltip " .. lang .. " at text size " .. offset)
				AssertEq(listBox.__h, #rows * h, lang .. " at text size " .. offset .. ": the list is its six rows")
			end
		end
		Agio.Config.Set("uiFontOffset", 0)
		Agio.Theme.SetFontOffset(0)
	end)
end)

Test("Tooltip lines: a line dragged over another row lands on that row, with the taller rows", function()
	WithClient(function()
		local rows = OpenTooltipRows()
		local listBox = rows[1].__parent
		assert(listBox.__scripts.OnUpdate, "the list polls the drag while it is under the cursor")
		local before = Agio.Config.GetTooltipLineOrder()
		DragRow(rows, 2, 5, 900)
		local after = Agio.Config.GetTooltipLineOrder()
		AssertEq(after[5], before[2], "the dragged line landed on the fifth row")
		AssertEq(after[1], before[1], "the first line did not move")
		AssertEq(after[2], before[3], "the lines it passed moved up one place")
		AssertEq(after[4], before[5], "the lines it passed moved up one place (fourth row)")
	end)
end)

-- ---------------------------------------------------------------------------
-- The highlight of a dragged or moved line: the lift from the press to the end of the drag, the preview header's hover paint,
-- the arrow flash, the clear at every end, the key it follows, the fixed column that never gets it, and the row hover.
-- The tooltip lines share the same look (ConfigColumns.PaintLine).
-- ---------------------------------------------------------------------------
local LANGUAGE_EVENT = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED) or "LANGUAGE_CHANGED"

-- Texture colours are recorded by the stub's SetColorTexture: this checks each of the four channels.
local function AssertColour(tex, expected, msg)
	local c = tex and tex.__color
	AssertTrue(c ~= nil, msg .. ": the texture is coloured")
	for i = 1, 4 do
		AssertTrue(c ~= nil and c[i] ~= nil and math.abs(c[i] - expected[i]) < 1e-6, msg .. ": channel " .. i)
	end
end
local function Panel2() return { Agio.Theme.Get("panel2") } end
local function Accent(alpha)
	local a = Agio.Theme.Token("acc")
	return { a[1], a[2], a[3], alpha }
end

-- The lines (columns or tooltip rows) that carry a highlight now.
local function Highlighted(lines)
	local out = {}
	for p = 1, #lines do
		if lines[p]._mode then out[#out + 1] = lines[p] end
	end
	return out
end

-- The line that shows `key` now: a column line by _key, a tooltip row by _lineKey.
local function LineOf(lines, key)
	for p = 1, #lines do
		if lines[p]._key == key or lines[p]._lineKey == key then return lines[p] end
	end
	return nil
end

-- The shown preview header of column `key` (the surplus header buttons are hidden and keep their old key).
local function HeaderOf(root, key)
	local hit
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "Button" and w._colKey == key and w.__shown then hit = w end
	end
	return hit
end

-- The 2 px insert line of a list, the mark of the destination during a drag.
local function InsertLineOf(listBox)
	for _, w in ipairs(Subtree(listBox)) do
		if w.__type == "Texture" and w.__h == 2 then return w end
	end
	return nil
end

-- A drag rig: the list's top edge is `top`, and the cursor sits on the centre of the line it is over.
local function DragRig(lines, top)
	local rig = { lines = lines, top = top, cy = 0 }
	lines[1].__parent.GetTop = function() return top end
	SetGlobal("GetCursorPosition", function() return cursorX, rig.cy end)
	return rig
end
local function PressLine(rig, p)
	buttonDown = true
	rig.cy = CentreOf(rig.lines[p], rig.top)
	rig.lines[p].__scripts.OnMouseDown(rig.lines[p], "LeftButton")
end
local function MoveOver(rig, p)
	rig.cy = CentreOf(rig.lines[p], rig.top)
	local listBox = rig.lines[1].__parent
	listBox.__scripts.OnUpdate(listBox)
end
local function ReleaseOver(rig, p)
	buttonDown = false
	rig.lines[p].__scripts.OnMouseUp(rig.lines[p], "LeftButton")
end

-- Asserts that nothing is highlighted any more: no line mode, no header, no blink, and every lift is clear.
local function AssertCleared(root, lines, msg)
	AssertEq(#Highlighted(lines), 0, msg .. ": no line is highlighted")
	for p = 1, #lines do
		AssertTrue(not lines[p]._blinking, msg .. ": line " .. p .. " does not blink")
		AssertTrue(lines[p]._lift.__color ~= nil and lines[p]._lift.__color[4] == 0, msg .. ": line " .. p .. " has no lift")
	end
	for _, w in ipairs(Subtree(root)) do
		if w.__type == "Button" and w._colKey ~= nil then
			AssertTrue(not w._lifted, msg .. ": a preview header is still highlighted")
		end
	end
end

-- The Reset button of a grid's block: the block's own direct button (the list and the preview hold the other frames).
local function ResetButtonOf(container)
	for _, child in ipairs(container.__children or {}) do
		if child.__type == "Button" then return child end
	end
	return nil
end

-- Opens the accounting grid, whose item column is the fixed one (locked first, never movable). Its lines by position.
local function OpenAccountingBlock()
	local cfg = OpenConfigPage("cfg_mod_accounting")
	local GC = Agio.GridColumns
	local movable = {}
	for _, e in ipairs(GC.Movable("acc")) do movable[e.key] = true end
	local lines = {}
	for _, w in ipairs(Subtree(cfg)) do
		if w._chk and w._pos and w._up and w._down and w._key and movable[w._key] then
			lines[w._pos] = w
		end
	end
	assert(#lines == #GC.Movable("acc"), "the accounting grid shows one line per movable column")
	return { cfg = cfg, lines = lines, fixed = GC.FixedKey("acc") }
end

-- Opens the offer block and presses its second line (a drag in progress, nothing moved yet).
local function PressedSecondOfferLine()
	local block = OpenOfferBlock()
	local rig = DragRig(block.lines, 900)
	PressLine(rig, 2)
	AssertEq(#Highlighted(block.lines), 1, "the press lifts one line")
	return block, rig
end

-- Captures the one pending timer (the flash clears when it runs out); the stub never runs it by itself.
local function CaptureTimers()
	local captured = {}
	SetGlobal("C_Timer", { After = function(seconds, fn) captured[#captured + 1] = { seconds = seconds, fn = fn } end })
	return captured
end

Test("Column highlight: the dragged line is lifted from the press until the drop, with the panel2 box and the accent ring, and the insert line marks the destination", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local lines = block.lines
		local key = lines[2]._key
		local rig = DragRig(lines, 900)
		PressLine(rig, 2)
		local lifted = Highlighted(lines)
		AssertEq(#lifted, 1, "the press lifts one line")
		AssertEq(lifted[1]._key, key, "the lifted line is the pressed column")
		AssertEq(lifted[1]._mode, "drag", "the press starts a drag highlight")
		AssertColour(lifted[1]._lift, Panel2(), "the lift box is the panel2 token")
		AssertColour(lifted[1]._ringTop, Accent(1), "the top edge of the ring is the accent")
		AssertColour(lifted[1]._ringRight, Accent(1), "the right edge of the ring is the accent")
		MoveOver(rig, 4)
		local insert = InsertLineOf(lines[1].__parent)
		AssertTrue(insert ~= nil and insert.__shown == true, "the insert line marks the destination during the drag")
		AssertEq(#Highlighted(lines), 1, "the dragged column stays the only lifted line while it moves")
		ReleaseOver(rig, 4)
		AssertCleared(block.cfg, lines, "after the drop")
		AssertEq(lines[4]._key, key, "the column landed on the fourth line")
		AssertTrue(insert.__shown == false, "the insert line is hidden after the drop")
	end)
end)

Test("Column highlight: the preview header of the dragged column takes the hover paint during the drag, and the others do not", function()
	WithClient(function()
		local block, rig = PressedSecondOfferLine()
		local key = block.lines[2]._key
		local header = HeaderOf(block.cfg, key)
		AssertTrue(header ~= nil, "the dragged column has a shown preview header")
		AssertTrue(header._lifted == true, "the header of the dragged column is highlighted")
		AssertColour(header._bg, Accent(0.16), "the highlighted header takes the accent at 0.16")
		local other = HeaderOf(block.cfg, block.lines[3]._key)
		AssertTrue(other ~= nil and not other._lifted, "another header is not highlighted")
		AssertColour(other._bg, { 1, 1, 1, 0.04 }, "another header keeps the idle white")
		ReleaseOver(rig, 2)
		AssertTrue(not header._lifted, "the header is no longer highlighted after the drop")
		AssertColour(header._bg, { 1, 1, 1, 0.04 }, "the header returns to the idle white")
	end)
end)

Test("Column highlight ends: a drop, a drop in place, a release outside, a hidden page, Reset, a look change, a text size change and a language change each clear it", function()
	local ends = {
		{ name = "drop on another place", moved = true, run = function(_, rig) MoveOver(rig, 4); ReleaseOver(rig, 4) end },
		{ name = "drop on the same place", moved = false, run = function(_, rig) ReleaseOver(rig, 2) end },
		{ name = "release outside the list", moved = true, run = function(block, rig)
			MoveOver(rig, 4)
			buttonDown = false
			local listBox = block.lines[1].__parent
			listBox.__scripts.OnUpdate(listBox)
		end },
		{ name = "hidden page", moved = false, run = function(block) block.lines[1].__parent:Hide() end },
		{ name = "Reset", moved = false, run = function(block)
			ResetButtonOf(block.lines[1].__parent.__parent):Click()
		end },
		{ name = "skin change", moved = false, run = function() Agio.Theme.NotifyChange("test") end },
		{ name = "text size change", moved = false, run = function()
			Agio.Config.Set("uiFontOffset", 3)
			Agio.Theme.SetFontOffset(3)
		end },
		{ name = "language change", moved = false, run = function() Agio.Events.Emit(LANGUAGE_EVENT) end },
	}
	for _, e in ipairs(ends) do
		WithClient(function()
			local block, rig = PressedSecondOfferLine()
			local before = OfferColumns.GetOrder()
			e.run(block, rig)
			AssertCleared(block.cfg, block.lines, e.name)
			local after = OfferColumns.GetOrder()
			if e.moved then
				AssertEq(after[4], before[2], e.name .. ": the column moved from the second to the fourth place")
			else
				AssertEq(after[2], before[2], e.name .. ": the order is kept")
			end
		end)
		Agio.Config.Set("uiFontOffset", 0)
		Agio.Theme.SetFontOffset(0)
	end
end)

Test("Column highlight: an arrow move flashes the moved column and its preview header at its new place, then clears", function()
	WithClient(function()
		local timers = CaptureTimers()
		local block = OpenOfferBlock()
		local lines = block.lines
		local key = lines[2]._key
		lines[2]._up:Click()
		AssertEq(lines[1]._key, key, "the arrow moved the column up one place")
		local moved = lines[1]
		AssertEq(moved._mode, "flash", "the moved line flashes")
		AssertTrue(moved._blinking == true, "the flash blinks the tint of the moved line")
		AssertColour(moved._lift, Panel2(), "the flashed line takes the lift box")
		AssertEq(#Highlighted(lines), 1, "only the moved line is highlighted")
		local header = HeaderOf(block.cfg, key)
		AssertTrue(header ~= nil and header._lifted == true, "its preview header is highlighted")
		AssertColour(header._bg, Accent(0.16), "the header of the moved column takes the hover paint")
		AssertTrue(#timers >= 1 and timers[#timers].seconds > 0, "the flash waits a short moment before it clears")
		timers[#timers].fn()
		AssertCleared(block.cfg, lines, "after the flash")
	end)
end)

Test("Column highlight follows the key: after an arrow move the flash sits on the moved column's new frame, not on the frame it had", function()
	WithClient(function()
		local timers = CaptureTimers()
		local block = OpenOfferBlock()
		local lines = block.lines
		local moving = lines[3]._key
		local pushedDown = lines[2]._key
		lines[3]._up:Click()
		-- The moved column now shows in the second place. Its frame (the second one) flashes; the frame that now shows the
		-- column it swapped with (the third one) and the first frame do not.
		AssertEq(lines[2]._key, moving, "the moved column is in the second place")
		AssertEq(lines[3]._key, pushedDown, "the column it swapped with is in the third place")
		AssertEq(lines[2]._mode, "flash", "the frame that now shows the moved column flashes")
		AssertTrue(lines[3]._mode == nil and lines[1]._mode == nil, "the frames of the other columns are not highlighted")
		AssertEq(#Highlighted(lines), 1, "one line flashes")
		timers[#timers].fn()
		AssertCleared(block.cfg, lines, "after the flash")
	end)
end)

Test("Column highlight: with animations off the arrow flash still highlights the moved line, as a static state", function()
	WithClient(function()
		local timers = CaptureTimers()
		Agio.Config.Set("uiAnimationsEnabled", false)
		local block = OpenOfferBlock()
		local lines = block.lines
		AssertTrue(Agio.Motion.AnimationsEnabled() == false, "the player turned the animations off")
		local key = lines[2]._key
		lines[2]._up:Click()
		AssertEq(lines[1]._key, key, "the arrow moved the column up")
		AssertEq(lines[1]._mode, "flash", "the moved line is still highlighted with animations off")
		AssertColour(lines[1]._lift, Panel2(), "the lift is shown with animations off")
		timers[#timers].fn()
		AssertCleared(block.cfg, lines, "after the flash")
		Agio.Config.Set("uiAnimationsEnabled", true)
	end)
end)

Test("Column highlight: the fixed column never highlights, in a drag or in an arrow flash", function()
	WithClient(function()
		local timers = CaptureTimers()
		local block = OpenAccountingBlock()
		local lines = block.lines
		local fixed = block.fixed
		AssertTrue(fixed ~= nil, "the accounting grid has a fixed column")
		-- The fixed column is no line of the list: the locked line below the list's first position starts no drag.
		local lock
		for _, w in ipairs(Subtree(block.cfg)) do
			if w._always and lock == nil then lock = w end
		end
		AssertTrue(lock ~= nil and lock.__scripts.OnMouseDown == nil, "the fixed line starts no drag")
		AssertTrue(lines[1]._key ~= fixed and lines[2]._key ~= fixed, "no movable line carries the fixed column's key")
		local rig = DragRig(lines, 900)
		PressLine(rig, 2)
		local header = HeaderOf(block.cfg, fixed)
		AssertTrue(header ~= nil and not header._lifted, "the fixed column's header is not highlighted in a drag")
		AssertColour(header._bg, { 1, 1, 1, 0.04 }, "the fixed column's header keeps the idle white during a drag")
		ReleaseOver(rig, 2)
		local key = lines[2]._key
		lines[2]._up:Click()
		AssertEq(lines[1]._key, key, "the arrow moved the movable column")
		local fixedAfter = HeaderOf(block.cfg, fixed)
		AssertTrue(fixedAfter ~= nil and not fixedAfter._lifted, "the fixed column's header is not highlighted in a flash")
		timers[#timers].fn()
	end)
end)

Test("Column hover: a line under the mouse takes the row hover, and no line is hovered during a drag", function()
	WithClient(function()
		local block = OpenOfferBlock()
		local lines = block.lines
		local row = lines[2]
		AssertTrue(row._bg.__color == nil or row._bg.__color[4] == 0, "an idle line has no hover")
		row.__scripts.OnEnter(row)
		AssertTrue(row._hovered == true, "entering the line sets its hover")
		AssertColour(row._bg, Accent(0.12), "the hovered line takes the row hover (the accent at 0.12)")
		row.__mouseOver = false
		row.__scripts.OnLeave(row)
		AssertTrue(not row._hovered, "leaving the line clears its hover")
		AssertTrue(row._bg.__color[4] == 0, "the line is plain again after leaving")
		local rig = DragRig(lines, 900)
		PressLine(rig, 1)
		lines[3].__scripts.OnEnter(lines[3])
		AssertTrue(lines[3]._bg.__color[4] == 0, "a line hovered during a drag takes no row hover")
		ReleaseOver(rig, 1)
	end)
end)

Test("Tooltip highlight: the dragged line is lifted from the press until the drop, and the drop clears it", function()
	WithClient(function()
		local rows = OpenTooltipRows()
		local key = rows[2]._lineKey
		local rig = DragRig(rows, 900)
		PressLine(rig, 2)
		local lifted = Highlighted(rows)
		AssertEq(#lifted, 1, "the press lifts one tooltip line")
		AssertEq(lifted[1]._lineKey, key, "the lifted line is the pressed one")
		AssertEq(lifted[1]._mode, "drag", "the press starts a drag highlight")
		AssertColour(lifted[1]._lift, Panel2(), "the lift box is the panel2 token")
		AssertColour(lifted[1]._ringBottom, Accent(1), "the bottom edge of the ring is the accent")
		MoveOver(rig, 5)
		ReleaseOver(rig, 5)
		AssertCleared(rows[1].__parent, rows, "after the drop")
		AssertEq(Agio.Config.GetTooltipLineOrder()[5], key, "the line landed on the fifth row")
	end)
end)

Test("Tooltip highlight ends: a drop in place, a release outside, a hidden page, a skin change, a text size change and a language change each clear it", function()
	local ends = {
		{ name = "drop on the same place", run = function(_, rig) ReleaseOver(rig, 2) end },
		{ name = "release outside the list", run = function(rows, rig)
			MoveOver(rig, 5)
			buttonDown = false
			local listBox = rows[1].__parent
			listBox.__scripts.OnUpdate(listBox)
		end },
		{ name = "hidden page", run = function(rows) rows[1].__parent:Hide() end },
		{ name = "skin change", run = function() Agio.Theme.NotifyChange("test") end },
		{ name = "text size change", run = function()
			Agio.Config.Set("uiFontOffset", 3)
			Agio.Theme.SetFontOffset(3)
		end },
		{ name = "language change", run = function() Agio.Events.Emit(LANGUAGE_EVENT) end },
	}
	for _, e in ipairs(ends) do
		WithClient(function()
			local rows = OpenTooltipRows()
			local rig = DragRig(rows, 900)
			PressLine(rig, 2)
			AssertEq(#Highlighted(rows), 1, e.name .. ": the press lifts one line")
			e.run(rows, rig)
			AssertCleared(rows[1].__parent, rows, e.name)
		end)
		Agio.Config.Set("uiFontOffset", 0)
		Agio.Theme.SetFontOffset(0)
	end
end)

Test("Tooltip highlight: an arrow move flashes the moved line at its new place, found by its key, then clears", function()
	WithClient(function()
		local timers = CaptureTimers()
		local rows = OpenTooltipRows()
		local key = rows[3]._lineKey
		rows[3]._upBtn:Click()
		local moved = LineOf(rows, key)
		AssertTrue(moved ~= nil and moved._orderIdx == 2, "the arrow moved the line up one place")
		AssertEq(moved._mode, "flash", "the moved line flashes")
		AssertTrue(moved._blinking == true, "the flash blinks the moved line's tint")
		AssertColour(moved._lift, Panel2(), "the flashed line takes the lift box")
		AssertEq(#Highlighted(rows), 1, "only the moved line is highlighted")
		AssertTrue(#timers >= 1 and timers[#timers].seconds > 0, "the flash waits a short moment before it clears")
		timers[#timers].fn()
		AssertCleared(rows[1].__parent, rows, "after the flash")
	end)
end)
end
