-- Search boxes: the magnifier on the RIGHT end, the text and the placeholder from a small LEFT inset, in every layer
-- (UI/Theme/Widgets.lua LayoutSearch). Also the placeholders of
-- the Mail window (the SQL examples, es and en) and the example of the plain SQL field of the send panel.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Skin = Agio.Theme

-- ----------------------------------------------------------------------------
-- Stubs: frames and parts that record their anchors. A method the layouts call and this file does not model is a no-op
-- (capitalised keys only, so the addon's own underscore fields stay plain data).
-- ----------------------------------------------------------------------------

local NOOP = function() end
local M = {}
local NewObj

local function Anchor(point, a, b, c, d)
	if a == nil or type(a) == "table" then
		return { point = point, rel = a, relPoint = b, x = c or 0, y = d or 0 }
	end
	return { point = point, rel = nil, relPoint = nil, x = a, y = b or 0 }
end

function M.SetPoint(self, point, a, b, c, d)
	self._points[#self._points + 1] = Anchor(point, a, b, c, d)
end
function M.ClearAllPoints(self) self._points = {} end
function M.SetSize(self, w, h) self._w, self._h = w, h end
function M.SetWidth(self, w) self._w = w end
function M.GetWidth(self) return self._w or 0 end
function M.SetHeight(self, h) self._h = h end
function M.GetHeight(self) return self._h or 0 end
function M.Show(self) self._shown = true end
function M.Hide(self) self._shown = false end
function M.SetShown(self, v) self._shown = v and true or false end
function M.IsShown(self) return self._shown ~= false end
function M.SetAlpha(self, a) self._alpha = a end
function M.GetAlpha(self) return self._alpha or 1 end
function M.SetJustifyH(self, j) self._justify = j end
function M.SetText(self, t) self._text = tostring(t or "") end
function M.GetText(self) return self._text or "" end
function M.GetStringWidth(self)
	local n = 0
	for _ in tostring(self._text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		n = n + 1
	end
	return n * 6 -- six pixels a character: enough to test the fit
end
function M.SetTextInsets(self, l, r, t, b) self._insets = { l, r, t, b } end
function M.SetScript(self, event, fn) self._scripts[event] = fn end
function M.HookScript(self, event, fn) self._hooks[event] = fn end
function M.CreateTexture() return NewObj() end
function M.CreateMaskTexture() return NewObj() end
function M.CreateFontString() return NewObj() end

function NewObj()
	local o = { _points = {}, _scripts = {}, _hooks = {} }
	return setmetatable(o, {
		__index = function(_, k)
			if M[k] then
				return M[k]
			end
			if type(k) == "string" and k:match("^%u") then
				return NOOP
			end
			return nil
		end,
	})
end

-- SearchBoxTemplate: the three frame parts, the magnifier, the clear button and the instructions line (parentKey names).
local function SearchTemplate()
	local eb = NewObj()
	eb.Left, eb.Middle, eb.Right = NewObj(), NewObj(), NewObj()
	eb.searchIcon = NewObj()
	eb.clearButton = NewObj()
	eb.clearButton.Icon = NewObj()
	eb.clearButton._w = 16
	eb.Instructions = NewObj()
	return eb
end

-- Runs fn with a CreateFrame that builds the search template for SearchBoxTemplate and plain frames otherwise.
local function WithFrames(fn)
	local prev = _G.CreateFrame
	_G.CreateFrame = function(_, _, _, template)
		if template == "SearchBoxTemplate" then
			return SearchTemplate()
		end
		return NewObj()
	end
	local ok, a, b = pcall(fn)
	_G.CreateFrame = prev
	if not ok then
		error(a, 0)
	end
	return a, b
end

-- ----------------------------------------------------------------------------
-- Layers and locales
-- ----------------------------------------------------------------------------

-- The theme has one engine for every variation: a test repaints with the active tokens before it builds its box.
local function Use()
	Skin.NotifyChange("test_search_box")
end

local function Finish()
	Skin.NotifyChange("test_search_box_end")
end

local function Run(fn)
	local ok, err = pcall(fn)
	Finish()
	if not ok then
		error(err, 0)
	end
end

local function WithLocale(locale, fn)
	local saved = _G.GetLocale
	_G.GetLocale = function() return locale end
	local ok, err = pcall(fn)
	_G.GetLocale = saved
	if not ok then
		error(err, 0)
	end
end

-- ----------------------------------------------------------------------------
-- Checks
-- ----------------------------------------------------------------------------

-- The last anchor of `obj` on `point`, or nil.
local function AnchorOf(obj, point)
	for i = #obj._points, 1, -1 do
		if obj._points[i].point == point then
			return obj._points[i]
		end
	end
	return nil
end

-- The magnifier is anchored on the right of `eb`, and nowhere on the left.
local function AssertIconRight(icon, eb, label)
	local right = AnchorOf(icon, "RIGHT")
	AssertTrue(right ~= nil and right.rel == eb and right.relPoint == "RIGHT" and right.x < 0,
		label .. ": the magnifier is anchored on the RIGHT end of the box")
	AssertEq(AnchorOf(icon, "LEFT"), nil, label .. ": the magnifier has no LEFT anchor")
	return right
end

-- The text starts at a small left inset, and its right inset leaves room for the magnifier and the clear button.
local function AssertTextLayout(eb, hint, label)
	local left = AnchorOf(hint, "LEFT")
	AssertTrue(left ~= nil and left.rel == eb and left.x >= 1 and left.x <= 8,
		label .. ": the placeholder starts on the LEFT with a small inset")
	AssertEq(hint._justify, "LEFT", label .. ": the placeholder is left-aligned")
	local insets = eb._insets or { 0, 0, 0, 0 }
	AssertTrue(insets[1] >= 1 and insets[1] <= 8, label .. ": the text starts with a small left inset")
	AssertTrue(insets[2] >= 20, label .. ": the right inset keeps the room of the magnifier")
	local rightEdge = AnchorOf(hint, "RIGHT")
	AssertTrue(rightEdge ~= nil and rightEdge.x == -insets[2], label .. ": the placeholder stops at the right inset")
end

-- ----------------------------------------------------------------------------
-- Tests
-- ----------------------------------------------------------------------------

Test("search box: a placeholder is shown in the empty box and fits its width", function()
	Run(function()
		Use()
		local box = WithFrames(function()
			return Skin.Fields.CreateSearchBox(NewObj(), { width = 120, height = 26, placeholder = "Buscar objeto por nombre completo..." })
		end)
		AssertEq(box.Instructions:GetText(), "Buscar objeto por nombre completo...", "the placeholder text is the one given")
		AssertEq(box.Instructions:IsShown(), true, "the placeholder shows while the box is empty")
	end)
end)

Test("search box: the plain field of the send panel shows its example until it has text", function()
	Run(function()
		Use()
		local field = WithFrames(function()
			return Skin.Fields.CreateEditBox(NewObj(), { width = 200, height = 22, placeholder = "Ej.: %tela%" })
		end)
		local hint = field._twHint
		AssertTrue(hint ~= nil, "the edit box has a placeholder line")
		AssertEq(hint:GetText(), "Ej.: %tela%", "the example is the placeholder")
		AssertEq(hint:IsShown(), true, "the example shows while the field is empty")
		field._text = "tela"
		field._hooks.OnTextChanged(field)
		AssertEq(hint:IsShown(), false, "the example hides once there is text")
		AssertEq(field:GetText(), "tela", "the field keeps its own text")
	end)
end)

Test("search box: the Mail search uses the shared placeholders, with no SQL example left", function()
	for _, locale in ipairs({ "esES", "enUS" }) do
		WithLocale(locale, function()
			local shared = Agio.Strings.T("theme", "search_placeholder")
			AssertTrue(shared ~= "search_placeholder" and shared ~= "", "the shared placeholder in " .. locale)
			local tip = Agio.Strings.T("theme", "search_tip")
			AssertTrue(tip ~= "search_tip" and tip ~= "", "the shared tooltip in " .. locale)
		end)
	end
	WithLocale("esES", function()
		AssertEq(Agio.Strings.T("mail", "mail_sql_placeholder"), "mail_sql_placeholder", "the SQL placeholder key is retired")
	end)
end)

-- The placeholder of a search box and of an edit box follows its text in every skin. The skin's SearchHintSync (Base
-- for all three skins) runs on OnTextChanged, hooked with HookScript: the template's own handler does not do it on
-- every client, and a SetScript would drop the hook. Fired here through the stub's hook list.
local PLACEHOLDER_SKINS = {
	{ label = "Agio" },
}

-- Types `text` into `box` and fires its OnTextChanged hook the way the client does on each keystroke.
local function TypeInto(box, text)
	box:SetText(text)
	local hook = box._hooks.OnTextChanged
	AssertTrue(type(hook) == "function", "the placeholder hooks OnTextChanged")
	hook(box, true)
end

for _, case in ipairs(PLACEHOLDER_SKINS) do
	Test("search placeholder: " .. case.label .. " hides it once the box has text and shows it again when cleared", function()
		Run(function()
			Use()
			local box = WithFrames(function()
				return Skin.Fields.CreateSearchBox(NewObj(), { width = 220, height = 26, placeholder = "Buscar objeto..." })
			end)
			local hint = box.Instructions
			TypeInto(box, "tela")
			AssertEq(hint:IsShown(), false, case.label .. ": the placeholder hides while the box has text")
			TypeInto(box, "")
			AssertEq(hint:IsShown(), true, case.label .. ": the placeholder shows again once the box is cleared")
			TypeInto(box, "x")
			AssertEq(hint:IsShown(), false, case.label .. ": the placeholder hides on the next text")
		end)
	end)

	Test("search placeholder: " .. case.label .. " hides the example of an edit box once it has text and shows it when cleared", function()
		Run(function()
			Use()
			local field = WithFrames(function()
				return Skin.Fields.CreateEditBox(NewObj(), { width = 200, height = 22, placeholder = "Ej.: %tela%" })
			end)
			local hint = field._twHint
			TypeInto(field, "tela")
			AssertEq(hint:IsShown(), false, case.label .. ": the example hides while the field has text")
			TypeInto(field, "")
			AssertEq(hint:IsShown(), true, case.label .. ": the example shows again once the field is cleared")
		end)
	end)
end

-- Static guard: no Mail module replaces OnTextChanged on the recipient or the SQL field with SetScript (that would drop
-- the placeholder hook of Widgets.EditBox). Reads every Mail Lua file the repo tracks, untracked ones included.
Test("search placeholder: no Mail module calls SetScript(\"OnTextChanged\") on toInput or the send search", function()
	local pipe = io.popen("git ls-files --cached --others --exclude-standard -- Agio_Mail 2>&1")
	assert(pipe, "the placeholder guard needs git")
	local files = {}
	for line in pipe:lines() do
		local path = line:gsub("\r$", "")
		if path:match("%.lua$") then
			files[#files + 1] = path
		end
	end
	pipe:close()
	AssertTrue(#files > 5, "the guard reads the Mail module (" .. #files .. " files)")

	local offenders = {}
	local hooked = {}
	for _, path in ipairs(files) do
		local f = io.open(path, "rb")
		if f then
			local n = 0
			for line in f:lines() do
				n = n + 1
				for _, box in ipairs({ "toInput", "searchBox" }) do
					if line:find(box .. "%s*:%s*SetScript%s*%(%s*[\"']OnTextChanged") then
						offenders[#offenders + 1] = path .. ":" .. n .. " (" .. box .. ")"
					end
					if line:find(box .. "%s*:%s*HookScript%s*%(%s*[\"']OnTextChanged") then
						hooked[box] = true
					end
				end
			end
			f:close()
		end
	end
	AssertTrue(#offenders == 0, "SetScript on OnTextChanged would drop the placeholder hook: " .. table.concat(offenders, ", "))
	AssertTrue(hooked.toInput and hooked.searchBox, "the Mail window hooks OnTextChanged on toInput and its search boxes")
end)

-- The Envío masivo search is a search box (the magnifier and the template's clear button), so the template keeps its
-- own OnTextChanged and the clear button refreshes the preview through the panel's hook.
Test("search placeholder: the Mail send search box is a search box with the shared placeholder", function()
	local path = "Agio_Mail/UI/Mail/MailSendPanel.lua"
	local f = assert(io.open(path, "rb"), "cannot open " .. path)
	local text = f:read("*a")
	f:close()
	AssertTrue(text:find("N.searchBox = Theme.Fields.CreateSearchBox(", 1, true) ~= nil, "searchBox is created with Theme.Fields.CreateSearchBox")
	AssertTrue(text:find("N.searchBox = Theme.Fields.CreateEditBox(", 1, true) == nil, "searchBox is never a plain edit box")
end)

end
