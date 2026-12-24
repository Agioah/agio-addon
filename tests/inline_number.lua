-- Offline tests for the shared inline numeric input (Agio.Kit.CreateInlineNumber): the three modes (gold, integer,
-- percent), commit on Enter and on focus loss, Esc restoring the last value, clamping to min and max, and the width
-- measured from the text (a value such as 1.000.000 is never cut off, and it is measured again when the text scale
-- changes). The gold parts are live: digits only, grouped while typed, the caret kept on its digits, the total kept
-- within the copper limit, a window cap (SetMaxCopper) and a reset when the parent window hides. Loaded by
-- tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Kit = Agio.Kit
	assert(Kit and Kit.CreateInlineNumber and Agio.Theme and Agio.Money, "inline_number: Kit, Theme and Money must be loaded first")

	-- One pixel width per character of the probe text; a font change in the tests changes it.
	local CHAR_W = 8
	local PADDING = 4
	local MIN_WIDTH = 24
	-- The boxed number field (the prototype's .fd) adds its 10 px padding on each side.
	local BOXED = 20

	-- The text the player sees: the colour codes are not drawn and not measured by the client.
	local function Visible(text)
		return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	-- Fake widget: stores the text, the scripts, the size and the state the component reads back. Unknown capitalised
	-- methods are no-ops, as in the other offline tests.
	local Methods = {}
	local function NewWidget(kind)
		return setmetatable({
			_kind = kind, _text = "", _scripts = {}, _shown = true, _alpha = 1, _width = 0, _height = 0,
			_focus = false, _mouse = true,
		}, {
			__index = function(t, k)
				if Methods[k] ~= nil then
					return Methods[k]
				end
				if type(k) == "string" and k:match("^%u") then
					return function() end
				end
				return nil
			end,
		})
	end

	function Methods.CreateFontString() return NewWidget("FontString") end
	function Methods.CreateTexture() return NewWidget("Texture") end
	function Methods.CreateMaskTexture() return NewWidget("Texture") end
	function Methods.SetText(self, text) self._text = tostring(text or ""); self._cursor = #self._text end
	function Methods.GetText(self) return self._text end
	function Methods.GetCursorPosition(self) return self._cursor or #self._text end
	function Methods.SetCursorPosition(self, pos) self._cursor = pos end
	function Methods.SetScript(self, event, fn) self._scripts[event] = fn end
	function Methods.GetScript(self, event) return self._scripts[event] end
	-- Hooks run in the order they were added, as the client runs them after the frame's own script.
	function Methods.HookScript(self, event, fn)
		self._hooks = self._hooks or {}
		self._hooks[event] = self._hooks[event] or {}
		table.insert(self._hooks[event], fn)
	end
	function Methods.SetWidth(self, w) self._width = w end
	function Methods.GetWidth(self) return self._width end
	function Methods.SetHeight(self, h) self._height = h end
	function Methods.GetHeight(self) return self._height end
	function Methods.SetAlpha(self, a) self._alpha = a end
	function Methods.GetAlpha(self) return self._alpha end
	function Methods.Show(self) self._shown = true end
	function Methods.Hide(self) self._shown = false end
	function Methods.SetShown(self, on) self._shown = on and true or false end
	function Methods.IsShown(self) return self._shown end
	function Methods.EnableMouse(self, on) self._mouse = on and true or false end
	function Methods.HasFocus(self) return self._focus end
	function Methods.ClearFocus(self) self._focus = false end
	function Methods.HighlightText(self) self._highlighted = true end
	function Methods.SetFocus(self) self._focus = true end
	function Methods.GetStringWidth(self) return #Visible(self._text) * CHAR_W end
	function Methods.GetStringHeight() return 12 end

	local savedCreateFrame = _G.CreateFrame
	local function InstallFakes()
		_G.CreateFrame = function(kind) return NewWidget(kind) end
	end
	local function RestoreFakes()
		_G.CreateFrame = savedCreateFrame
	end

	-- Builds a field with a counting onCommit; returns the field, its EditBox and the list of committed values.
	local function Build(opts)
		local commits = {}
		local cfg = {}
		for k, v in pairs(opts or {}) do
			cfg[k] = v
		end
		cfg.onCommit = function(value) commits[#commits + 1] = value end
		local field = Kit.CreateInlineNumber(NewWidget("Frame"), cfg)
		return field, field.editBox, commits
	end

	-- What the player does: type into the EditBox (a user change, so userInput is true), then Enter or focus loss
	-- commits the field.
	local function Type(edit, text)
		edit:SetText(text)
		edit._scripts.OnTextChanged(edit, true)
	end
	-- A user edit with the caret at a given character: the text is what the EditBox holds after the keystroke.
	local function TypeAt(edit, text, caret)
		edit._text = text
		edit._cursor = caret
		edit._scripts.OnTextChanged(edit, true)
	end
	local function Enter(edit)
		edit._scripts.OnEnterPressed(edit)
	end

	local function WithFakes(fn)
		InstallFakes()
		local ok, err = pcall(fn)
		RestoreFakes()
		if not ok then
			error(err, 0)
		end
	end

	Test("inline number: an unknown mode gives no field", function()
		WithFakes(function()
			AssertEq(Kit.CreateInlineNumber(NewWidget("Frame"), { mode = "bogus" }), nil, "no mode, no field")
		end)
	end)

	Test("inline number: integer mode groups thousands with dots, and 0 is blank", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer" })
			field:SetValue(1000000)
			AssertEq(edit:GetText(), "1.000.000", "1000000 is shown as 1.000.000")
			field:SetValue(999)
			AssertEq(edit:GetText(), "999", "three digits have no dot")
			field:SetValue(0)
			AssertEq(edit:GetText(), "", "zero is blank, so the placeholder can show")
			AssertEq(field:GetValue(), 0, "a blank field reads 0")
		end)
	end)

	Test("inline number: a typed 1.000.000 commits as one million and is never cut off", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer" })
			Type(edit, "1.000.000")
			AssertEq(field:GetValue(), 1000000, "the value as typed is read before the commit")
			AssertEq(#commits, 0, "typing alone does not commit")
			Enter(edit)
			AssertEq(field:GetValue(), 1000000, "Enter commits 1.000.000")
			AssertEq(commits[1], 1000000, "onCommit receives the value")
			AssertEq(edit:GetText(), "1.000.000", "the text is shown grouped after the commit")
			AssertTrue(field:GetWidth() >= #edit:GetText() * CHAR_W, "the width fits the text (nothing is cut off)")
			AssertEq(field:GetWidth(), #edit:GetText() * CHAR_W + PADDING + BOXED, "the width is measured from the text")
		end)
	end)

	Test("inline number: the width follows the typed text on every change", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer", minWidth = MIN_WIDTH })
			field:SetValue(0)
			AssertEq(field:GetWidth(), MIN_WIDTH, "an empty field keeps the minimum width")
			Type(edit, "1.000.000")
			AssertEq(field:GetWidth(), 9 * CHAR_W + PADDING + BOXED, "the width grows with the typed text")
			Type(edit, "1")
			AssertEq(field:GetWidth(), 1 * CHAR_W + PADDING + BOXED, "and shrinks back to the typed text")
		end)
	end)

	Test("inline number: the width is measured again when the text scale changes", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer" })
			field:SetValue(1000000)
			local before = field:GetWidth()
			CHAR_W = 10
			Agio.Theme.RefreshFonts()
			CHAR_W = 8
			AssertTrue(field:GetWidth() > before, "a larger text scale gives a wider field")
			AssertEq(field:GetWidth(), 9 * 10 + PADDING + BOXED, "the new width is measured at the new scale")
			AssertEq(edit:GetText(), "1.000.000", "the value is kept")
		end)
	end)

	Test("inline number: the width never goes past the maximum", function()
		WithFakes(function()
			local field = Build({ mode = "integer", maxWidth = 40 })
			field:SetValue(123456789012)
			AssertEq(field:GetWidth(), 40, "clamped to maxWidth")
		end)
	end)

	Test("inline number: values are clamped to min and max on commit", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer", min = 1, max = 10 })
			field:SetValue(5)
			Type(edit, "0")
			Enter(edit)
			AssertEq(field:GetValue(), 1, "0 becomes the minimum")
			AssertEq(edit:GetText(), "1", "the text shows the clamped value")
			Type(edit, "99")
			Enter(edit)
			AssertEq(field:GetValue(), 10, "99 becomes the maximum")
			AssertEq(commits[#commits], 10, "onCommit receives the clamped value")
			field:SetValue(500)
			AssertEq(field:GetValue(), 10, "SetValue clamps too")
		end)
	end)

	-- A gold amount: the component built with mode "gold" and its three part fields. opts.changes, when given, collects
	-- the totals reported through onChange.
	local function BuildGold(opts)
		local commits = {}
		local cfg = { mode = "gold" }
		for k, v in pairs(opts or {}) do
			cfg[k] = v
		end
		cfg.onCommit = function(value) commits[#commits + 1] = value end
		if opts and opts.changes then
			local changes = opts.changes
			cfg.onChange = function(value) changes[#changes + 1] = value end
		end
		local amount = Kit.CreateInlineNumber(NewWidget("Frame"), cfg)
		return amount, amount.parts, commits
	end

	-- The unit letter of a part, as the player reads it (colour codes included).
	local function Letter(amount, i)
		return amount.letters[i]:GetText()
	end

	Test("inline number: gold is three fields, gold, silver and copper, and each has its coin-coloured letter", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			AssertEq(#parts, 3, "three part fields")
			AssertEq(Letter(amount, 1), Agio.Money.COLORS.gold .. "g|r", "gold part: the gold letter in the gold colour")
			AssertEq(Letter(amount, 2), Agio.Money.COLORS.silver .. "s|r", "silver part: the silver letter in the silver colour")
			AssertEq(Letter(amount, 3), Agio.Money.COLORS.copper .. "c|r", "copper part: the copper letter in the copper colour")
			AssertEq(parts[1].editBox:GetText(), "", "the digits are never coloured: a part holds plain digits")
		end)
	end)

	Test("inline number: an empty gold amount shows -- for each part, with its letter: --g --s --c", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			amount:SetValue(0)
			local shown = {}
			for i = 1, 3 do
				shown[i] = Visible(parts[i].hint:GetText()) .. Visible(Letter(amount, i))
			end
			AssertEq(table.concat(shown, " "), "--g --s --c", "the empty amount reads --g --s --c")
			AssertEq(amount:GetValue(), 0, "and it is 0")
		end)
	end)

	Test("inline number: a gold amount shows its parts, the digits plain and the letters coloured", function()
		WithFakes(function()
			local amount, parts, commits = BuildGold()
			amount:SetValue(153005)
			AssertEq(parts[1].editBox:GetText(), "15", "15 gold")
			AssertEq(parts[2].editBox:GetText(), "30", "30 silver")
			AssertEq(parts[3].editBox:GetText(), "5", "5 copper")
			AssertEq(amount:GetValue(), 153005, "the value reads back")
			AssertEq(#commits, 0, "SetValue does not commit")
		end)
	end)

	Test("inline number: editing a gold part shows its plain digits, and leaving it shows the digits again", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			amount:SetValue(1245)
			parts[2].editBox._scripts.OnEditFocusGained(parts[2].editBox)
			AssertEq(parts[2].editBox:GetText(), "12", "the focused part is plain digits")
			AssertTrue(parts[2].editBox:GetText():find("|c", 1, true) == nil, "no colour codes while typing")
			parts[2].editBox._scripts.OnEditFocusLost(parts[2].editBox)
			AssertEq(parts[2].editBox:GetText(), "12", "and the value stays after leaving the part")
		end)
	end)

	Test("inline number: 1.000.000 typed gold is clamped to the gold limit 214.748, shown grouped and never cut off", function()
		WithFakes(function()
			local amount, parts, commits = BuildGold()
			Type(parts[1].editBox, "1.000.000")
			AssertEq(parts[1].editBox:GetText(), "214.748", "the gold part holds at most 214748 gold")
			Enter(parts[1].editBox)
			AssertEq(amount:GetValue(), 214748 * 10000, "214748 gold in copper")
			AssertEq(commits[1], 214748 * 10000, "onCommit receives the total")
			AssertEq(parts[1]:GetWidth(), #parts[1].editBox:GetText() * CHAR_W + PADDING, "the gold part is as wide as its text")
		end)
	end)

	Test("inline number: Enter and Tab move gold to silver to copper, and the last part leaves the amount", function()
		WithFakes(function()
			local amount, parts, commits = BuildGold()
			Type(parts[1].editBox, "15")
			Enter(parts[1].editBox)
			AssertTrue(parts[2].editBox:HasFocus(), "Enter on gold moves to silver")
			Type(parts[2].editBox, "30")
			parts[2].editBox._scripts.OnTabPressed(parts[2].editBox)
			AssertTrue(parts[3].editBox:HasFocus(), "Tab on silver moves to copper")
			Type(parts[3].editBox, "5")
			Enter(parts[3].editBox)
			AssertEq(parts[3].editBox:HasFocus(), false, "Enter on copper leaves the amount")
			AssertEq(amount:GetValue(), 153005, "15g 30s 5c is 153005 copper")
			AssertEq(commits[#commits], 153005, "the total is committed once it is complete")
		end)
	end)

	Test("inline number: silver and copper clamp to 0-99 while typed, gold clamps to 214748 and the total to the copper limit", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			Type(parts[2].editBox, "150")
			AssertEq(parts[2].editBox:GetText(), "99", "silver 150 is clamped to 99 at once")
			Enter(parts[2].editBox)
			Type(parts[3].editBox, "100")
			AssertEq(parts[3].editBox:GetText(), "99", "copper 100 is clamped to 99 at once")
			Enter(parts[3].editBox)
			Type(parts[1].editBox, "2000000")
			AssertEq(parts[1].editBox:GetText(), "214.748", "gold 2000000 is clamped to 214748")
			AssertEq(amount:GetValue(), Agio.Money.MAX_COPPER, "214748g 99s 99c is clamped to the copper limit")
			AssertEq(parts[2].editBox:GetText(), "36", "the silver of the clamped total: 36")
			AssertEq(parts[3].editBox:GetText(), "47", "the copper of the clamped total: 47")
		end)
	end)

	Test("inline number: typing 1123321 into gold is clamped to 214748 and shown with one separator", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			Type(parts[1].editBox, "1123321")
			AssertEq(parts[1].editBox:GetText(), "214.748", "one separator, the value clamped")
			AssertEq(amount:GetValue(), 214748 * 10000, "the total follows at once")
		end)
	end)

	Test("inline number: each keystroke in gold is grouped at once and reports its total", function()
		WithFakes(function()
			local changes = {}
			local amount, parts = BuildGold({ changes = changes })
			local edit = parts[1].editBox
			TypeAt(edit, "1", 1)
			TypeAt(edit, "12", 2)
			TypeAt(edit, "123", 3)
			TypeAt(edit, "1234", 4)
			AssertEq(edit:GetText(), "1.234", "1234 is grouped the moment the fourth digit is typed")
			AssertEq(edit._cursor, 5, "the caret stays at the end")
			AssertEq(table.concat(changes, ","), "10000,120000,1230000,12340000", "one report per keystroke, in copper")
			AssertEq(amount:GetValue(), 12340000, "the value is current before any commit")
		end)
	end)

	Test("inline number: Backspace across a separator removes the digit next to it, never gets stuck", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			amount:SetValue(12340000)
			local edit = parts[1].editBox
			AssertEq(edit:GetText(), "1.234", "1234 gold to start")
			edit._cursor = 2 -- the caret after "1."
			TypeAt(edit, "1234", 1) -- Backspace removed the separator
			AssertEq(edit:GetText(), "1.234", "the separator is re-applied")
			AssertEq(edit._cursor, 1, "the caret stays after the 1, so the next Backspace removes the 1")
			TypeAt(edit, ".234", 0) -- Backspace removed the 1
			AssertEq(edit:GetText(), "234", "the digits alone")
			AssertEq(amount:GetValue(), 2340000, "234 gold")
		end)
	end)

	Test("inline number: a pasted 12.345 parses as 12345 gold, and the separators are re-applied", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			TypeAt(parts[1].editBox, "12.345", 6)
			AssertEq(parts[1].editBox:GetText(), "12.345", "one separator, in the right place")
			AssertEq(amount:GetValue(), 12345 * 10000, "12.345 is 12345 gold")
			TypeAt(parts[2].editBox, "5.5x", 4)
			AssertEq(parts[2].editBox:GetText(), "55", "letters and separators are dropped from silver")
		end)
	end)

	Test("inline number: the typed total is clamped to 2147483647 copper and the parts show the clamp", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			Type(parts[1].editBox, "214748")
			Type(parts[2].editBox, "99")
			AssertEq(amount:GetValue(), Agio.Money.MAX_COPPER, "214748g 99s is clamped to 2147483647 copper")
			AssertEq(parts[2].editBox:GetText(), "36", "silver drops to 36")
			AssertEq(parts[3].editBox:GetText(), "47", "and copper to 47: 214748g 36s 47c")
		end)
	end)

	Test("inline number: SetMaxCopper clamps the amount at once and reports the change; SetValue keeps the cap", function()
		WithFakes(function()
			local changes = {}
			local amount, parts = BuildGold({ changes = changes })
			amount:SetValue(153005)
			amount:SetMaxCopper(100000)
			AssertEq(amount:GetValue(), 100000, "the total is clamped to the cap")
			AssertEq(parts[1].editBox:GetText(), "10", "10 gold")
			AssertEq(changes[#changes], 100000, "the change is reported")
			amount:SetValue(500000)
			AssertEq(amount:GetValue(), 100000, "SetValue clamps to the cap too")
			amount:SetMaxCopper(nil)
			amount:SetValue(500000)
			AssertEq(amount:GetValue(), 500000, "without a cap only the copper limit applies")
		end)
	end)

	Test("inline number: Reset empties the gold amount and reports the change", function()
		WithFakes(function()
			local changes = {}
			local amount, parts = BuildGold({ changes = changes })
			amount:SetValue(153005)
			amount:Reset()
			AssertEq(amount:GetValue(), 0, "the amount is 0")
			AssertEq(parts[1].editBox:GetText(), "", "the gold part is blank")
			AssertEq(parts[3].hint:GetText(), "--", "the copper part shows its placeholder")
			AssertEq(changes[#changes], 0, "the change to 0 is reported")
			local count = #changes
			amount:Reset()
			AssertEq(#changes, count, "a reset of an empty amount reports nothing")
		end)
	end)

	Test("inline number: a gold amount resets itself when its parent window hides, so reopening shows empty parts", function()
		WithFakes(function()
			local parent = NewWidget("Frame")
			local changes = {}
			local amount = Kit.CreateInlineNumber(parent, { mode = "gold", onChange = function(v) changes[#changes + 1] = v end })
			amount:SetValue(7)
			AssertEq(#parent._hooks.OnHide, 1, "the amount hooks the OnHide of its parent window")
			for _, fn in ipairs(parent._hooks.OnHide) do
				fn(parent)
			end
			AssertEq(amount:GetValue(), 0, "hiding the window empties the amount")
			AssertEq(amount.parts[3].editBox:GetText(), "", "the copper part is blank")
			AssertEq(changes[#changes], 0, "the emptied amount is reported")
		end)
	end)

	Test("inline number: onCommit receives the copper total only when the total changes", function()
		WithFakes(function()
			local amount, parts, commits = BuildGold()
			Type(parts[1].editBox, "4")
			Enter(parts[1].editBox)
			AssertEq(#commits, 1, "a new total commits once")
			AssertEq(commits[1], 40000, "4 gold is 40000 copper")
			Type(parts[1].editBox, "4")
			Enter(parts[1].editBox)
			AssertEq(#commits, 1, "the same total does not commit again")
		end)
	end)

	Test("inline number: Esc restores the last gold amount and commits nothing", function()
		WithFakes(function()
			local amount, parts, commits = BuildGold()
			amount:SetValue(7)
			Type(parts[3].editBox, "9")
			parts[3].editBox._scripts.OnEscapePressed(parts[3].editBox)
			AssertEq(amount:GetValue(), 7, "Esc cancels the typing")
			AssertEq(parts[3].editBox:GetText(), "7", "the copper part shows its last value")
			AssertEq(#commits, 0, "Esc commits nothing")
		end)
	end)

	Test("inline number: a disabled gold amount dims every part and its letter, and reports its focus", function()
		WithFakes(function()
			local amount, parts = BuildGold()
			amount:SetEnabled(false)
			AssertEq(amount.letters[2]:GetAlpha(), 0.5, "the silver letter is dimmed")
			AssertEq(parts[2]:GetAlpha(), 0.5, "the silver part is dimmed")
			amount:SetEnabled(true)
			AssertEq(amount.letters[2]:GetAlpha(), 1, "and back to full")
			parts[2].editBox._focus = true
			AssertTrue(amount:HasFocus(), "a focused part means the amount has focus")
			amount:ClearFocus()
			AssertEq(amount:HasFocus(), false, "ClearFocus leaves every part")
		end)
	end)

	Test("inline number: a text that is not a value keeps the last value", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer" })
			field:SetValue(7)
			Type(edit, "x7")
			AssertEq(field:GetValue(), 7, "the typed text is not a number: the last value reads back")
			Enter(edit)
			AssertEq(field:GetValue(), 7, "Enter keeps the last value")
			AssertEq(edit:GetText(), "7", "the text is restored")
			AssertEq(#commits, 0, "nothing is committed")
		end)
	end)

	Test("inline number: Esc restores the last value and commits nothing", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer" })
			field:SetValue(7)
			Type(edit, "9")
			edit._scripts.OnEscapePressed(edit)
			AssertEq(field:GetValue(), 7, "Esc cancels the typing")
			AssertEq(edit:GetText(), "7", "the text is the last value")
			AssertEq(#commits, 0, "Esc commits nothing")
		end)
	end)

	Test("inline number: leaving the field commits the typed value", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer" })
			field:SetValue(7)
			Type(edit, "9")
			edit._scripts.OnEditFocusLost(edit)
			AssertEq(field:GetValue(), 9, "focus loss commits")
			AssertEq(commits[1], 9, "onCommit runs on focus loss")
		end)
	end)

	Test("inline number: onCommit runs only when the value changes, never on SetValue", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer" })
			field:SetValue(4)
			AssertEq(#commits, 0, "SetValue does not commit")
			Type(edit, "4")
			Enter(edit)
			AssertEq(#commits, 0, "the same value is not a change")
			Type(edit, "5")
			Enter(edit)
			AssertEq(#commits, 1, "a new value commits once")
			Enter(edit)
			AssertEq(#commits, 1, "a second Enter with the same value does not commit again")
		end)
	end)

	Test("inline number: GetValue reads the typed value before the commit, and falls back to the committed one", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer" })
			field:SetValue(3)
			Type(edit, "42")
			AssertEq(field:GetValue(), 42, "the value being typed is read")
			Type(edit, "4x")
			AssertEq(field:GetValue(), 3, "text that is not a value falls back to the last value")
		end)
	end)

	Test("inline number: percent shows 15% and clamps to 0-100", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "percent", max = 100 })
			field:SetValue(15)
			AssertEq(edit:GetText(), "15%", "15 is shown as 15%")
			Type(edit, "150")
			Enter(edit)
			AssertEq(field:GetValue(), 100, "150% becomes 100%")
			Type(edit, "20%")
			Enter(edit)
			AssertEq(field:GetValue(), 20, "a typed 20% is 20")
			AssertEq(commits[#commits], 20, "onCommit receives 20")
		end)
	end)

	Test("inline number: SetEnabled(false) stops the typing and dims the field", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer" })
			field:SetValue(1)
			field:SetEnabled(false)
			AssertEq(edit._mouse, false, "the EditBox takes no mouse, so it cannot be focused")
			AssertEq(field:GetAlpha(), 0.5, "a disabled field is dimmed")
			field:SetEnabled(true)
			AssertEq(edit._mouse, true, "the EditBox takes the mouse again")
			AssertEq(field:GetAlpha(), 1, "and is not dimmed")
		end)
	end)

	Test("inline number: hovering shows the underline and calls onEnter and onLeave with the field", function()
		WithFakes(function()
			local entered, left = nil, nil
			local field, edit = Build({
				mode = "integer",
				onEnter = function(input) entered = input end,
				onLeave = function(input) left = input end,
			})
			edit._scripts.OnEnter(edit)
			AssertEq(entered, field, "onEnter receives the field, to anchor a tooltip")
			edit._scripts.OnLeave(edit)
			AssertEq(left, field, "onLeave receives the field")
		end)
	end)

	Test("inline number: the placeholder shows while the field is empty", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer", placeholder = "Max" })
			field:SetValue(0)
			AssertEq(edit:GetText(), "", "the field is blank")
			AssertEq(field:GetWidth(), math.max(MIN_WIDTH, 3 * CHAR_W + PADDING + BOXED), "the width fits the placeholder")
			field:SetPlaceholder("Cantidad")
			AssertEq(field:GetWidth(), math.max(MIN_WIDTH, 8 * CHAR_W + PADDING + BOXED), "a new placeholder is measured")
		end)
	end)

	Test("inline number: the gold part groups with the separator of Agio.Money", function()
		WithFakes(function()
			AssertEq(Agio.Money.THOUSANDS_SEPARATOR, ".", "Agio.Money groups with a dot")
			local amount, parts = BuildGold()
			amount:SetValue(1234 * 10000)
			AssertEq(parts[1].editBox:GetText(), Agio.Money.GroupThousands(1234), "the gold part groups with Agio.Money")
		end)
	end)

	-- A user edit of a box that listens with HookScript (the money input): the scripts and every hook run, as the client does.
	local function Input(box, text, caret)
		box._text = text
		box._cursor = caret or #text
		if box._scripts.OnTextChanged then
			box._scripts.OnTextChanged(box, true)
		end
		for _, hook in ipairs((box._hooks and box._hooks.OnTextChanged) or {}) do
			hook(box, true)
		end
	end

	-- A money input built on the fake widget, with its three boxes.
	local function BuildMoney()
		local money = Agio.Theme.Fields.CreateMoneyInput(NewWidget("Frame"), { height = 30 })
		return money, money.gold, money.silver, money.copper
	end

	Test("inline number: 0212391293 typed or pasted into an integer field is shown at its maximum", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer", max = 40 })
			field:SetValue(1)
			Type(edit, "0212391293")
			AssertEq(edit:GetText(), "40", "typing shows the maximum at once")
			AssertEq(field:GetValue(), 40, "the value is the maximum")
			Enter(edit)
			AssertEq(commits[1], 40, "the commit reads the maximum")
			field:SetValue(1)
			TypeAt(edit, "0212391293", 10)
			AssertEq(edit:GetText(), "40", "a pasted value is corrected the same way")
		end)
	end)

	Test("inline number: leading zeros are removed while typing, and a value under the maximum is kept", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer", max = 40 })
			Type(edit, "007")
			AssertEq(edit:GetText(), "7", "the leading zeros go")
			Type(edit, "0040")
			AssertEq(edit:GetText(), "40", "40 is the maximum and stays")
			AssertEq(field:GetValue(), 40, "the value reads 40")
		end)
	end)

	Test("inline number: an integer field without a window maximum holds the copper limit", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer" })
			Type(edit, "99999999999")
			AssertEq(edit:GetText(), "2.147.483.647", "the default maximum is the copper limit, grouped")
			AssertEq(field:GetValue(), Agio.Money.MAX_COPPER, "and the value is that limit")
		end)
	end)

	Test("inline number: an empty integer field stays empty while it is typed and reads its minimum", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer", min = 1, max = 40 })
			field:SetValue(5)
			Type(edit, "")
			AssertEq(edit:GetText(), "", "the field is empty, nothing is forced in")
			AssertEq(field:GetValue(), 1, "an empty field reads the minimum")
		end)
	end)

	Test("inline number: SetMax lowers a value above the new maximum at once and keeps one below it", function()
		WithFakes(function()
			local field, edit = Build({ mode = "integer", min = 1, max = 40 })
			field:SetValue(40)
			field:SetMax(5)
			AssertEq(field:GetValue(), 5, "the value follows the lower maximum")
			AssertEq(edit:GetText(), "5", "the text shows it")
			field:SetMax(50)
			AssertEq(field:GetValue(), 5, "a higher maximum keeps the value")
			field:SetValue(60)
			AssertEq(field:GetValue(), 50, "SetValue is held to the maximum")
			field:SetMax(nil)
			AssertEq(field:GetValue(), 50, "no maximum falls back to the copper limit")
		end)
	end)

	Test("inline number: the typed text is corrected but nothing is committed until Enter or focus loss", function()
		WithFakes(function()
			local field, edit, commits = Build({ mode = "integer", max = 40 })
			field:SetValue(1)
			Type(edit, "0212391293")
			AssertEq(#commits, 0, "a correction while typing does not commit")
			edit._scripts.OnEditFocusLost(edit)
			AssertEq(commits[1], 40, "leaving the field commits the maximum")
		end)
	end)

	Test("money input: gold typed as 9999999 is clamped to the gold limit, 214748", function()
		WithFakes(function()
			local money, gold = BuildMoney()
			Input(gold, "9999999")
			AssertEq(gold:GetText(), tostring(Agio.Money.MAX_GOLD), "the gold box holds 214748")
			AssertEq(money:GetCopper(), Agio.Money.MAX_GOLD * 10000, "the amount is 214748 gold")
		end)
	end)

	Test("money input: a pasted 0212391293 gold is shown as the gold limit, with no leading zero", function()
		WithFakes(function()
			local money, gold = BuildMoney()
			Input(gold, "0212391293")
			AssertEq(gold:GetText(), "214748", "a paste is corrected to the gold limit")
			Input(gold, "0042")
			AssertEq(gold:GetText(), "42", "leading zeros are removed")
			AssertEq(money:GetCopper(), 420000, "42 gold")
		end)
	end)

	Test("money input: silver and copper clamp to 99 while typed", function()
		WithFakes(function()
			local money, _, silver, copper = BuildMoney()
			Input(silver, "150")
			AssertEq(silver:GetText(), "99", "silver holds 99")
			Input(copper, "1000")
			AssertEq(copper:GetText(), "99", "copper holds 99")
			AssertEq(money:GetCopper(), 9999, "the amount is 99s 99c")
		end)
	end)

	Test("money input: the total stops at 214748g 36s 47c and the lower coins show the clamp", function()
		WithFakes(function()
			local money, gold, silver, copper = BuildMoney()
			Input(gold, "214748")
			Input(silver, "99")
			AssertEq(silver:GetText(), "36", "silver drops to 36 to fit the limit")
			Input(copper, "99")
			AssertEq(copper:GetText(), "47", "copper drops to 47: 214748g 36s 47c")
			AssertEq(money:GetCopper(), Agio.Money.MAX_COPPER, "the total is the copper limit")
		end)
	end)

	Test("money input: an empty box is allowed while typing and reads 0", function()
		WithFakes(function()
			local money, gold, silver = BuildMoney()
			Input(gold, "3")
			Input(silver, "")
			AssertEq(silver:GetText(), "", "the silver box stays empty")
			AssertEq(money:GetCopper(), 30000, "an empty box is 0")
			Input(gold, "")
			AssertEq(gold:GetText(), "", "the gold box can be emptied")
			AssertEq(money:GetCopper(), 0, "an empty amount is 0")
		end)
	end)

	Test("money input: the caret keeps its digits when a box is clamped", function()
		WithFakes(function()
			local _, _, silver = BuildMoney()
			Input(silver, "1x2", 2)
			AssertEq(silver:GetText(), "12", "the letter is dropped")
			AssertEq(silver._cursor, 1, "the caret stays after the first digit")
		end)
	end)

	Test("money input: SetCopper clamps the amount to the copper limit", function()
		WithFakes(function()
			local money, gold = BuildMoney()
			money:SetCopper(9999999999)
			AssertEq(money:GetCopper(), Agio.Money.MAX_COPPER, "SetCopper is held to the copper limit")
			AssertEq(gold:GetText(), "214748", "the gold box shows 214748")
		end)
	end)
end
