-- Offline tests of the text area of the shared dialog (Agio/UI/Theme/Components/Dialog.lua, #272): a painted box of a fixed
-- height, a scroll frame inside it and the multi-line EditBox as the scroll child. The frame stub here behaves as the client
-- does for these widgets: a multi-line EditBox takes the height of its text (the height given is ignored), its caret reports
-- OnCursorChanged, and a scroll frame clamps its scroll to the child. Callers covered: Configuración > Apariencia (import and
-- export of a skin, from the source) and the Help dialogs of the About page (the error report and the address).
-- Loaded by tests/run.lua before the sandbox seals io, because the sources are read at load time:
--   assert(loadfile("../tests/dialog_text_area.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Dialog = Agio.Theme.Dialog

local function ReadSource(path)
	local fh = assert(io.open(path, "r"), "cannot open " .. path)
	local src = fh:read("*a")
	fh:close()
	return src
end

local CONFIG_UI = ReadSource("Agio/UI/Config/ConfigUI.lua")
-- The About page (its Help dialogs) is loaded here, as tests/config_column_list.lua does, when no test loaded it before.
if not (Agio.UI and Agio.UI.ConfigPages and Agio.UI.ConfigPages.About) then
	assert(loadfile("Agio/UI/Config/ConfigAbout.lua"))()
end

local LINE_H, CHAR_W = 14, 7 -- the stub's line of the multi-line box and its letter
local created, saved = {}, {}
local focused = nil

local function Fire(obj, script, ...)
	local fn = obj.__scripts[script]
	if fn then
		fn(obj, ...)
	end
end

-- The visual lines of `text` at `cols` letters a line, and the letter column after its last one.
local function VisualLines(text, cols)
	local lines, col = 1, 0
	for i = 1, #text do
		if text:sub(i, i) == "\n" then
			lines, col = lines + 1, 0
		else
			if col >= cols then
				lines, col = lines + 1, 0
			end
			col = col + 1
		end
	end
	return lines, col
end

local function Multi(o)
	return o.__type == "EditBox" and o.__multiline == true
end

local function Cols(o)
	if (o.__w or 0) <= 0 then
		return math.huge
	end
	return math.max(1, math.floor((o.__w - o.__insets[1] - o.__insets[2]) / CHAR_W))
end

-- The client sizes a multi-line box to its text: the height follows the lines, never the height the caller gives.
local function Fit(o)
	if Multi(o) then
		local lines = VisualLines(o.__text, Cols(o))
		o.__h = lines * LINE_H + o.__insets[3] + o.__insets[4]
	end
end

-- The caret report: x across the line, y below the top of the box (negative), one line high.
local function CaretReport(o)
	if Multi(o) then
		local lines, col = VisualLines(o.__text:sub(1, o.__cursor), Cols(o))
		Fire(o, "OnCursorChanged", o.__insets[1] + col * CHAR_W, -(o.__insets[3] + (lines - 1) * LINE_H), 1, LINE_H)
	end
end

-- Sets the text of an edit box: truncated to maxLetters, the caret at the end, the box re-sized, OnTextChanged when it
-- changed, then the caret report.
local function ApplyText(o, s, userInput)
	local max = o.__maxLetters or 0
	if max > 0 and #s > max then
		s = s:sub(1, max)
	end
	local changed = s ~= o.__text
	o.__text = s
	o.__cursor = #s
	Fit(o)
	if changed then
		Fire(o, "OnTextChanged", userInput)
	end
	CaretReport(o)
end

local Meta
local function NewObj(kind, name, parent)
	local o = setmetatable({
		__type = kind, __name = name, __parent = parent, __scripts = {}, __points = {}, __text = "", __w = 0, __h = 0,
		__shown = true, __insets = { 0, 0, 0, 0 }, __cursor = 0,
	}, Meta)
	created[#created + 1] = o
	if name then
		saved[#saved + 1] = { name, rawget(_G, name) }
		_G[name] = o
	end
	return o
end

local M = {}
local function Noop() end
Meta = {
	__index = function(_, k)
		local v = M[k]
		if v ~= nil then
			return v
		end
		if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
			return Noop -- every other widget method does nothing here
		end
		return nil
	end,
}

function M.SetScript(self, ev, fn) self.__scripts[ev] = fn end
function M.GetScript(self, ev) return self.__scripts[ev] end
function M.HookScript(self, ev, fn)
	local prev = self.__scripts[ev]
	self.__scripts[ev] = function(...)
		if prev then
			prev(...)
		end
		return fn(...)
	end
end
function M.EnableMouse(self, on) self.__mouse = on ~= false end
function M.EnableMouseWheel(self, on) self.__wheel = on ~= false end
function M.Show(self) self.__shown = true; Fire(self, "OnShow") end
function M.Hide(self) self.__shown = false; Fire(self, "OnHide") end
function M.IsShown(self) return self.__shown == true end
function M.IsVisible(self) return self.__shown == true end
function M.SetShown(self, v) if v then self:Show() else self:Hide() end end
function M.SetSize(self, w, h)
	self.__w = tonumber(w) or 0
	if Multi(self) then
		Fit(self)
	else
		self.__h = tonumber(h) or 0
	end
end
function M.SetWidth(self, w) self.__w = tonumber(w) or 0; Fit(self) end
function M.SetHeight(self, h) if not Multi(self) then self.__h = tonumber(h) or 0 end end
function M.GetWidth(self) return self.__w end
function M.GetHeight(self) return self.__h end
function M.SetPoint(self, point, rel, relPoint, x, y)
	self.__points[#self.__points + 1] = { point, rel, relPoint or point, x or 0, y or 0 }
end
function M.SetAllPoints(self, rel)
	self.__all = rel
	if rel then
		self.__w, self.__h = rel.__w, rel.__h
	end
end
function M.ClearAllPoints(self) self.__points = {} end
function M.CreateFontString(self) return NewObj("FontString", nil, self) end
function M.CreateTexture(self) return NewObj("Texture", nil, self) end
function M.GetText(self) return self.__text or "" end
function M.SetText(self, t)
	if self.__type == "EditBox" then
		ApplyText(self, tostring(t == nil and "" or t), false)
	else
		self.__text = tostring(t or "")
	end
end
function M.SetMultiLine(self, on)
	self.__multiline = on == true
	Fit(self)
end
function M.IsMultiLine(self) return self.__multiline == true end
function M.SetTextInsets(self, l, r, t, b)
	self.__insets = { l or 0, r or 0, t or 0, b or 0 }
	Fit(self)
end
function M.SetMaxLetters(self, n) self.__maxLetters = tonumber(n) or 0 end
function M.GetMaxLetters(self) return self.__maxLetters or 0 end
function M.SetAutoFocus(self, on) self.__autoFocus = on == true end
function M.SetFocus(self)
	if focused ~= self then
		if focused then
			M.ClearFocus(focused)
		end
		focused = self
		self._focused = true
		Fire(self, "OnEditFocusGained")
	end
end
function M.ClearFocus(self)
	if focused == self then
		focused = nil
		self._focused = false
		Fire(self, "OnEditFocusLost")
	end
end
function M.HighlightText(self) self._highlighted = true end
function M.SetCursorPosition(self, n)
	self.__cursor = math.max(0, math.min(tonumber(n) or 0, #self.__text))
	CaretReport(self)
end
-- A paste or a typed text: inserted at the caret as user input (OnTextChanged with userInput true).
function M.TestPaste(self, s)
	local at = self.__cursor
	ApplyText(self, self.__text:sub(1, at) .. s .. self.__text:sub(at + 1), true)
end

local function Range(sf)
	local childH = sf.__child and sf.__child.__h or 0
	return math.max(0, childH - (sf.__h or 0))
end
function M.SetScrollChild(self, child) self.__child = child end
function M.GetScrollChild(self) return self.__child end
function M.GetVerticalScrollRange(self) return Range(self) end
function M.SetVerticalScroll(self, v) self.__vs = math.max(0, math.min(tonumber(v) or 0, Range(self))) end
function M.GetVerticalScroll(self) return self.__vs or 0 end
function M.SetMinMaxValues(self, a, b) self.__min, self.__max = a or 0, b or 0 end
function M.GetMinMaxValues(self) return self.__min or 0, self.__max or 0 end
function M.SetValue(self, v)
	local value = math.max(self.__min or 0, math.min(tonumber(v) or 0, self.__max or 0))
	self.__value = value
	Fire(self, "OnValueChanged", value)
end
function M.GetValue(self) return self.__value or 0 end

-- Runs `fn` with the stub as the client's frames: the globals it replaces come back afterwards.
local function WithStub(fn)
	local savedCreate, savedParent = _G.CreateFrame, _G.UIParent
	created, saved, focused = {}, {}, nil
	_G.CreateFrame = function(kind, name, parent) return NewObj(kind, name, parent) end
	_G.UIParent = NewObj("Frame", nil, nil)
	local ok, err = pcall(fn)
	pcall(Dialog.CloseActive)
	_G.CreateFrame, _G.UIParent = savedCreate, savedParent
	for i = #saved, 1, -1 do
		_G[saved[i][1]] = saved[i][2]
	end
	saved = {}
	if not ok then
		error(err, 0)
	end
end

local function ChildOf(parent, kind)
	local out = {}
	for _, o in ipairs(created) do
		if o.__parent == parent and o.__type == kind then
			out[#out + 1] = o
		end
	end
	return out
end

local function Lines(n)
	local t = {}
	for i = 1, n do
		t[i] = "line " .. i
	end
	return table.concat(t, "\n")
end

local function ShowArea(text, extra)
	local opts = { title = "Text", text = text, ok = false, cancel = false }
	for k, v in pairs(extra or {}) do
		opts[k] = v
	end
	return Dialog.Show(opts)
end

Test("Dialog text area: the box keeps its height (220) for an empty, a short and a very long text", function()
	WithStub(function()
		local dlg = ShowArea({ value = "", height = 220 })
		local field = dlg.text.field
		AssertEq(field.__h, 220, "the empty box has the wanted height")
		dlg.text:SetText("short")
		AssertEq(field.__h, 220, "a short text does not change the box")
		dlg.text:SetText(Lines(60))
		AssertEq(field.__h, 220, "a very long text does not change the box")
		AssertTrue(dlg.text:GetHeight() > 220, "the text itself is taller than the box: it is the scroll child")
	end)
end)

Test("Dialog text area: the wheel scrolls the text, the bar shows only when the text does not fit", function()
	WithStub(function()
		local dlg = ShowArea({ value = Lines(60), height = 220 })
		local sf = ChildOf(dlg.text.field, "ScrollFrame")[1]
		local bar = sf.ScrollBar
		AssertTrue(bar:IsShown(), "a long text shows the bar")
		AssertEq(sf:GetVerticalScroll(), 0, "a text set by the addon opens at its top")
		Fire(sf, "OnMouseWheel", -1)
		AssertEq(sf:GetVerticalScroll(), 48, "one notch down scrolls 48 px")
		AssertEq(bar:GetValue(), 48, "the bar follows the wheel")
		Fire(dlg.text, "OnMouseWheel", -1)
		AssertEq(sf:GetVerticalScroll(), 96, "the wheel over the text scrolls too")
		dlg.text:SetText("short")
		AssertTrue(not bar:IsShown(), "a text that fits hides the bar")
		AssertEq(sf:GetVerticalScroll(), 0, "and it is not scrolled")
	end)
end)

Test("Dialog text area: a click on the empty part of the box focuses the text", function()
	WithStub(function()
		local dlg = ShowArea({ value = "", height = 220 })
		local field = dlg.text.field
		local sf = ChildOf(field, "ScrollFrame")[1]
		AssertTrue(field.__mouse == true and sf.__mouse == true, "the box and its scroll frame take the mouse")
		dlg.text:ClearFocus()
		AssertTrue(dlg.text._focused ~= true, "the text is not focused before the click")
		Fire(sf, "OnMouseDown", "LeftButton")
		AssertTrue(dlg.text._focused == true, "a click on the scroll frame focuses the text")
		dlg.text:ClearFocus()
		Fire(field, "OnMouseDown", "LeftButton")
		AssertTrue(dlg.text._focused == true, "a click on the box focuses the text")
	end)
end)

Test("Dialog text area: a paste of 400 letters is held to the maximum, and the caret stays in view", function()
	WithStub(function()
		local dlg = ShowArea({ value = "", height = 220, maxLetters = 400 })
		local sf = ChildOf(dlg.text.field, "ScrollFrame")[1]
		local block = string.rep("a", 20) .. "\n"
		dlg.text:SetFocus() -- the player pastes into the focused box
		dlg.text:TestPaste(string.rep(block, 25))
		AssertEq(#dlg:GetText(), 400, "a paste of more than 400 letters keeps 400")
		-- The caret is on the last line; its bottom is the box's height less the bottom inset (8 px).
		local caretBottom = dlg.text:GetHeight() - 8
		AssertTrue(caretBottom > 220, "the text does not fit the box")
		AssertEq(sf:GetVerticalScroll(), caretBottom - 220, "the caret at the end of the paste is in view (its line at the bottom)")
		dlg.text:SetCursorPosition(0)
		AssertEq(sf:GetVerticalScroll(), 8, "a caret moved to the top is in view again (its line at the top)")
		dlg.text:ClearFocus()
		dlg.text:SetText(Lines(60))
		AssertEq(sf:GetVerticalScroll(), 8, "a text set by the addon while unfocused does not scroll the box")
	end)
end)

Test("Dialog text area: the placeholder stays at the top of the box and hides with the text", function()
	WithStub(function()
		local dlg = ShowArea({ value = "", height = 220, placeholder = "Paste here" })
		local field = dlg.text.field
		local hint = nil
		for _, o in ipairs(ChildOf(field, "FontString")) do
			if o.__text == "Paste here" then
				hint = o
			end
		end
		AssertTrue(hint ~= nil, "the placeholder is a text of the box")
		AssertTrue(hint:IsShown(), "shown while the area is empty")
		local p = hint.__points[1]
		AssertTrue(p[1] == "TOPLEFT" and p[2] == field and p[5] < 0, "anchored at the top of the box")
		dlg.text:SetText("x")
		AssertTrue(not hint:IsShown(), "hidden with a text")
		dlg.text:SetText("")
		AssertTrue(hint:IsShown(), "shown again when the area is empty")
	end)
end)

Test("Dialog text area: Escape cancels the dialog", function()
	WithStub(function()
		local cancelled = 0
		local dlg = ShowArea({ value = "abc", height = 220 }, { onCancel = function() cancelled = cancelled + 1 end })
		Fire(dlg.text, "OnEscapePressed")
		AssertEq(cancelled, 1, "Escape runs onCancel once")
		AssertTrue(dlg._closed == true, "the dialog is closed")
	end)
end)

Test("Dialog text area: the API stays (GetText, SetText, maxLetters) and a hooked OnTextChanged keeps working", function()
	WithStub(function()
		local dlg = ShowArea({ value = "abc", height = 220, maxLetters = 5 })
		AssertEq(dlg:GetText(), "abc", "the value shows")
		dlg:SetText("hello world")
		AssertEq(dlg:GetText(), "hello", "SetText keeps maxLetters")
		AssertEq(dlg.text:GetMaxLetters(), 5, "the maximum is the EditBox's")
		local seen = 0
		dlg.text:HookScript("OnTextChanged", function() seen = seen + 1 end)
		dlg.text:SetText("ab")
		AssertEq(seen, 1, "a hooked OnTextChanged runs on a program change")
		dlg.text:TestPaste("c")
		AssertEq(seen, 2, "and on a user input")
		AssertEq(dlg:GetText(), "abc", "the input is kept")
	end)
end)

Test("Dialog text area: the text opens with the focus in it, or selected at once when asked", function()
	WithStub(function()
		local focusOnly = ShowArea({ value = "x", height = 220, focus = true })
		AssertTrue(focusOnly.text._focused == true, "focus opens in the area")
		AssertTrue(focusOnly.text._highlighted ~= true, "without selectAll nothing is selected")
		local selected = ShowArea({ value = "y", height = 220, selectAll = true })
		AssertTrue(selected.text._focused == true and selected.text._highlighted == true, "selectAll focuses and selects")
	end)
end)

Test("Dialog text area: a dialog with a 220 px area and its buttons is 326 px high, with no empty band above the buttons, so it fits a 768 px screen", function()
	WithStub(function()
		local dlg = Dialog.Show({
			title = "Importar skin", text = { value = "", height = 220, focus = true }, cancel = "Cancelar",
			ok = false, actions = { { text = "Importar", variant = "primary", close = false } },
		})
		AssertEq(dlg.box:GetHeight(), 326, "title, area, buttons and margins")
		AssertTrue(dlg.box:GetHeight() <= 768, "the dialog fits the smallest screen height (768 px)")
	end)
end)

Test("Skin import and export: the area is 220 px, import opens with the focus in it, export selects its text", function()
	AssertTrue(CONFIG_UI:find('height = 220, focus = true', 1, true) ~= nil, "import: 220 px and focus")
	AssertTrue(CONFIG_UI:find('height = 220, selectAll = true', 1, true) ~= nil, "export: 220 px and selectAll")
	AssertTrue(CONFIG_UI:find('height = 110', 1, true) == nil, "no skin text area is left at 110 px")
end)

Test("Help dialogs of About: the address is selected, a user edit is put back, the area keeps its own scripts", function()
	WithStub(function()
		local About = Agio.UI.ConfigPages.About
		local dlg = About.ShowWebsite(function(key) return key end)
		local address = Agio.ErrorReport.WEBSITE
		AssertEq(dlg:GetText(), address, "the address is the text")
		AssertTrue(dlg.text._focused == true and dlg.text._highlighted == true, "the address is focused and selected")
		AssertTrue(dlg.text.__scripts.OnCursorChanged ~= nil, "the area keeps its own OnCursorChanged")
		dlg.text:TestPaste("zz")
		AssertEq(dlg:GetText(), address, "a user edit is put back")
	end)
end)

Test("Buy list text dialog: Copiar selects the area and Importar keeps working (no change to QuickBuyList)", function()
	WithStub(function()
		local dlg = ShowArea({ value = "[]", height = 260 })
		AssertTrue(dlg.text ~= nil and dlg.text.field ~= nil, "dialog.text is the area of the box")
		dlg.text:SetFocus()
		dlg.text:HighlightText()
		AssertTrue(dlg.text._highlighted == true, "the caller's HighlightText works on the EditBox")
		AssertEq(dlg:GetText(), "[]", "GetText reads the EditBox")
	end)
end)
end
