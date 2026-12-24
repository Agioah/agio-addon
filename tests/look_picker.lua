-- Offline tests for the look picker "Puntos" (Agio/UI/Theme/LookPicker.lua): a preview of the auction window, one round dot per
-- colour of the skin on screen, the name of the colour and the three skins as a segmented control. Pointing at a dot paints the
-- preview (and the name) in that colour through Theme.WithColour and writes nothing; a click goes to onSelect. The same file
-- covers Theme.WithColour itself (the override, its restore after an error, nesting, and what RememberColour records).
-- Loaded by tests/run.lua after the theme modules:
--   assert(loadfile("../tests/look_picker.lua"))()(Test, AssertEq, AssertTrue)
-- The frame API is stubbed for the picker's build; every global and table the tests replace is restored afterwards.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.Theme and Agio.Theme.LookPicker and Agio.ThemeData and Agio.Config,
	"look_picker: the theme, its look picker and the configuration must be loaded first")

local LP = Agio.Theme.LookPicker
local Theme = Agio.Theme

-- A frame stub: the methods a build calls are no-ops that return the frame; shown state, text and scripts are kept, and the
-- measures are zero. A field the code stores on the frame (`_twRegions`, `bg`) is data: absent until set.
local function NewStub(kind)
	local frame = { __type = kind, __scripts = {}, __shown = true }
	local Methods = {}
	function Methods.Show(self) self.__shown = true end
	function Methods.Hide(self) self.__shown = false end
	function Methods.SetShown(self, on) self.__shown = on == true end
	function Methods.IsShown(self) return self.__shown == true end
	function Methods.IsVisible(self) return self.__shown == true end
	function Methods.SetScript(self, event, fn) self.__scripts[event] = fn end
	function Methods.GetScript(self, event) return self.__scripts[event] end
	function Methods.GetFontString() return nil end
	function Methods.CreateTexture() return NewStub("Texture") end
	function Methods.CreateFontString() return NewStub("FontString") end
	function Methods.CreateMaskTexture() return NewStub("MaskTexture") end
	function Methods.CreateAnimationGroup() return NewStub("AnimationGroup") end
	function Methods.CreateAnimation() return NewStub("Animation") end
	function Methods.GetText(self) return self.__text end
	function Methods.SetText(self, value) self.__text = value end
	-- The sizes and the anchor of a frame are kept too (the column's layout tests read them).
	function Methods.SetWidth(self, w) self.__w = w end
	function Methods.SetHeight(self, h) self.__h = h end
	function Methods.SetSize(self, w, h) self.__w, self.__h = w, h end
	function Methods.SetPoint(self, point, _, _, x, y) self.__pt = { point = point, x = x, y = y } end
	local NUMERIC = { GetStringHeight = true, GetStringWidth = true, GetWidth = true, GetHeight = true, GetFrameLevel = true,
		GetEffectiveScale = true, GetScale = true, GetAlpha = true, GetLeft = true, GetTop = true, GetRight = true, GetBottom = true }
	return setmetatable(frame, {
		__index = function(_, k)
			if Methods[k] ~= nil then return Methods[k] end
			if type(k) ~= "string" then return nil end
			if NUMERIC[k] then return function() return 0 end end
			if k:match("^Is") then return function() return false end end
			-- Only a method (an upper-case name) is a no-op; a lower-case field is data and absent until set.
			if k:match("^%u") then return function(self) return self end end
			return nil
		end,
	})
end

-- Runs `body` with the global CreateFrame stubbed, and restores it also when it fails.
local function WithFrames(body)
	local saved = _G.CreateFrame
	_G.CreateFrame = function(kind) return NewStub(kind) end
	local ok, err = pcall(body)
	_G.CreateFrame = saved
	if not ok then
		error(err, 0)
	end
end

-- True when a key of the theme namespace has its text in both languages.
local function BothLanguages(key)
	local entry = Agio.Strings.Entry("theme", key)
	return type(entry) == "table" and type(entry.es) == "string" and entry.es ~= "" and type(entry.en) == "string" and entry.en ~= ""
end

-- The colours a picker shows: the ids of the dots whose frame is shown, sorted.
local function ShownColours(f)
	local shown = {}
	for id, btn in pairs(f.variations) do
		if btn.__shown == true then
			shown[#shown + 1] = id
		end
	end
	table.sort(shown)
	return shown
end

-- The button of a skin in the picker's segmented control.
local function SkinButton(f, skin)
	for _, entry in ipairs(f.skins.buttons) do
		if entry.key == skin then
			return entry.button
		end
	end
	return nil
end

local function SortedCopy(list)
	local copy = {}
	for i, v in ipairs(list) do
		copy[i] = v
	end
	table.sort(copy)
	return copy
end

local function SameList(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

local function Contains(list, value)
	for _, v in ipairs(list) do
		if v == value then
			return true
		end
	end
	return false
end

-- Lower case of a UTF-8 text, the Spanish capitals included (the search folds case the same way).
local LOWER_UTF8 = {
	["\195\129"] = "\195\161", ["\195\137"] = "\195\169", ["\195\141"] = "\195\173",
	["\195\147"] = "\195\179", ["\195\154"] = "\195\186", ["\195\145"] = "\195\177",
}
local function Lower(text)
	return (string.lower(text):gsub("\195[\129\137\141\147\154\145]", LOWER_UTF8))
end

-- Replaces Agio.Log for `body` and returns the records it was given (error records included).
local function CaptureLog(body)
	local records = {}
	local saved = Agio.Log
	Agio.Log = function(level, mod, evt, msg, data)
		records[#records + 1] = { level = level, mod = mod, evt = evt, data = data }
	end
	local ok, err = pcall(body)
	Agio.Log = saved
	if not ok then
		error(err, 0)
	end
	return records
end

Test("Look picker: 33 colours in three skins, each skin and colour named in both languages", function()
	local data = Agio.ThemeData
	AssertEq(#data.order, 33, "thirty-three colours")
	AssertEq(#data.skinOrder, 3, "three skins")
	local skinOf = {}
	for _, skin in ipairs(data.skinOrder) do
		AssertTrue(BothLanguages("look_skin_" .. skin), "the skin " .. skin .. " has its name in es and en")
		local list = data.skins[skin].order
		AssertEq(#list, ({ sobria = 12, recta = 11, redondeada = 10 })[skin], "the number of colours of " .. skin)
		AssertTrue(Contains(list, data.skins[skin].reference), "the reference of " .. skin .. " is one of its colours")
		for _, id in ipairs(list) do
			AssertTrue(skinOf[id] == nil, "the colour " .. id .. " belongs to one skin only")
			skinOf[id] = skin
		end
	end
	for _, id in ipairs(data.order) do
		AssertTrue(skinOf[id] ~= nil, "the colour " .. id .. " belongs to a skin")
		AssertTrue(BothLanguages("look_var_" .. id), "the colour " .. id .. " has its name in es and en")
	end
	for _, a in ipairs({ "default", "class" }) do
		AssertTrue(BothLanguages("look_acc_" .. a), "the accent " .. a .. " has its name in es and en")
	end
	for _, id in ipairs({ "tabs", "side", "rail" }) do
		AssertTrue(BothLanguages("look_nav_" .. id), "the navigation " .. id .. " has its name in es and en")
	end
	for _, key in ipairs({ "look_preview_title", "look_preview_section", "look_preview_button", "look_sample_buy",
		"look_sample_sell", "look_sample_sniper", "look_sample_mine", "look_item_tela", "look_item_loto", "look_item_polvo",
		"look_item_capa" }) do
		AssertTrue(BothLanguages(key), "the preview text " .. key .. " has both languages")
	end
end)

Test("Look picker: the caption names the skin, the colour, the accent and the navigation, in that order", function()
	local caption = LP.Caption()
	local parts = {
		LP.SkinLabel(Theme.Skin()),
		LP.VariationLabel(Theme.Variation()),
		LP.AccentLabel(Theme.AccentKey()),
		LP.NavigationLabel(Theme.Navigation()),
	}
	local at = 1
	for i, part in ipairs(parts) do
		local found = caption:find(part, at, true)
		AssertTrue(found ~= nil, "the caption names part " .. i .. " (" .. part .. ")")
		at = found + #part
	end
end)

Test("Look picker: the picker edits the colour only, with one dot per colour and the three skins", function()
	AssertTrue(SameList(LP.Keys(), { "uiVariation", "uiNavigation" }), "the picker's preferences are the colour and the navigation (its column)")
	WithFrames(function()
		local f = LP.Create(NewStub("Frame"), { width = 620, onSelect = function() end })
		local count = 0
		for _ in pairs(f.variations) do count = count + 1 end
		AssertEq(count, 33, "a dot exists for each of the thirty-three colours")
		AssertEq(#f.skins.buttons, 3, "the skins are the three options of the segmented control")
		AssertTrue(f.preview ~= nil and f.name ~= nil, "the preview and the name exist")
		AssertEq(#f.preview.navItems.tabs, 4, "the preview has the four sample items of each navigation")
	end)
end)

Test("Look picker: a click on a dot goes to onSelect with the colour, and only the colours of the skin on screen are shown", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	WithFrames(function()
		local picked = {}
		local f = LP.Create(NewStub("Frame"), {
			onSelect = function(key, value)
				picked[#picked + 1] = { key, value }
			end,
		})
		f.variations.clasica:GetScript("OnClick")()
		AssertEq(#picked, 1, "a dot click sends one choice")
		AssertEq(picked[1][1], "uiVariation", "it names the colour key")
		AssertEq(picked[1][2], "clasica", "with the colour's id")

		-- The three references, one per skin: each one shows the colours of its skin only, with the ring on the chosen one.
		for _, colour in ipairs({ "noche", "obsidiana", "jade" }) do
			Agio.Config.Set("uiVariation", colour)
			f:Refresh()
			local skin = Theme.SkinOf(colour)
			AssertEq(Theme.Skin(), skin, "the colour " .. colour .. " is in the skin " .. tostring(skin))
			-- Welcome shows the installed colours of the skin (#244): three per shape.
			AssertTrue(SameList(ShownColours(f), SortedCopy(Agio.Theme.Skins.Installed(skin))),
				"only the installed colours of " .. skin .. " are shown")
			AssertTrue(f.variations[colour].selectRing.__shown == true, "the dot of " .. colour .. " has the selected ring")
			for id, btn in pairs(f.variations) do
				if id ~= colour then
					AssertTrue(btn.selectRing.__shown ~= true, "only the chosen dot has the selected ring (" .. id .. ")")
				end
			end
			AssertEq(f.skins.current, skin, "the segmented control marks the skin on screen")
		end
	end)
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Look picker: a skin sends the last colour of that skin, and the skin on screen sends nothing", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	WithFrames(function()
		local picked = {}
		-- The owner's choice writes the preference, as the configuration does: the picker reads it back on Refresh.
		local f = LP.Create(NewStub("Frame"), {
			onSelect = function(key, value)
				picked[#picked + 1] = { key, value }
				Agio.Config.Set(key, value)
			end,
		})
		local secondOfSobria = Agio.ThemeData.skins.sobria.order[2]
		Agio.Config.Set("uiVariation", secondOfSobria)
		f:Refresh()
		AssertEq(Theme.Skin(), "sobria", "the second colour of sobria puts the skin on screen at sobria")
		SkinButton(f, "sobria"):GetScript("OnClick")()
		AssertEq(#picked, 0, "the skin on screen changes nothing")

		SkinButton(f, "recta"):GetScript("OnClick")()
		AssertEq(#picked, 1, "a skin option sends one choice")
		AssertEq(picked[1][1], "uiVariation", "it names the colour key")
		AssertTrue(Contains(Agio.ThemeData.skins.recta.order, picked[1][2]), "the colour it sends belongs to recta")
		AssertEq(picked[1][2], Theme.LastColour("recta"), "it is the last colour of recta")
		f:Refresh()
		AssertEq(Theme.Skin(), "recta", "the choice moved the picker to recta")

		-- Back to sobria: its last colour is the one chosen there before.
		SkinButton(f, "sobria"):GetScript("OnClick")()
		AssertEq(picked[2][2], secondOfSobria, "coming back to sobria sends the colour chosen there before")
	end)
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Look picker: pointing at a dot paints the preview and the name in that colour, writes nothing and restores on leave", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	WithFrames(function()
		local picked = {}
		local f = LP.Create(NewStub("Frame"), {
			onSelect = function(key, value)
				picked[#picked + 1] = { key, value }
			end,
		})
		Agio.Config.Set("uiVariation", "noche")
		f:Refresh()
		local target = Agio.ThemeData.skins.sobria.order[2]
		local dot = f.variations[target]

		-- Every paint of the preview while the pointer is on the dot runs with the dot's colour on screen.
		local savedPaint = Theme.Paint
		local seen = {}
		Theme.Paint = function(frame, role, opts)
			if role == "window" then
				seen[#seen + 1] = Theme.Variation()
			end
			return savedPaint(frame, role, opts)
		end
		local ok, err = pcall(function()
			dot:GetScript("OnEnter")(dot)
			AssertEq(Theme.Variation(), "noche", "the chosen colour is still the one on screen after the paint")
			AssertEq(f.name:GetText(), LP.VariationLabel(target), "the name shows the colour the pointer is on")
			AssertTrue(dot.hoverRing.__shown == true, "the dot under the pointer has the dim ring")
		end)
		Theme.Paint = savedPaint
		if not ok then
			error(err, 0)
		end
		AssertTrue(#seen > 0, "the preview was painted while the pointer was on the dot")
		for i, colour in ipairs(seen) do
			AssertEq(colour, target, "paint " .. i .. " of the preview used the hovered colour")
		end

		dot:GetScript("OnLeave")(dot)
		AssertEq(f.name:GetText(), LP.VariationLabel("noche"), "leaving puts the name of the chosen colour back")
		AssertEq(Theme.Variation(), "noche", "the chosen colour is on screen again")
		AssertEq(Agio.Config.Get("uiVariation"), "noche", "nothing was written while hovering")
		AssertEq(#picked, 0, "a hover is not a choice")
	end)
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Look picker: the configuration search finds the look row by skin, colour and every name in both languages", function()
	if not Agio.Strings.Entry("cfg", "cfg_kw_look") then
		assert(loadfile("Agio/UI/Config/ConfigStrings.lua"))()
	end
	local entry = Agio.Strings.Entry("cfg", "cfg_kw_look")
	AssertTrue(type(entry) == "table", "the look row has its search terms")
	local es, en = Lower(entry.es or ""), Lower(entry.en or "")
	local function Has(text, term, lang)
		AssertTrue(text:find(Lower(term), 1, true) ~= nil, "the search terms of " .. lang .. " name " .. term)
	end
	for _, word in ipairs({ "skin", "color" }) do
		Has(es .. " " .. en, word, "both")
	end
	for _, skin in ipairs(Agio.ThemeData.skinOrder) do
		local names = Agio.Strings.Entry("theme", "look_skin_" .. skin)
		Has(es, names.es, "es")
		Has(en, names.en, "en")
	end
	for _, id in ipairs(Agio.ThemeData.order) do
		local names = Agio.Strings.Entry("theme", "look_var_" .. id)
		Has(es, names.es, "es")
		Has(en, names.en, "en")
	end
end)

Test("Look picker: onSelect is required", function()
	local ok = pcall(function()
		WithFrames(function()
			LP.Create(NewStub("Frame"), {})
		end)
	end)
	AssertEq(ok, false, "a picker without onSelect is refused")
end)

Test("Theme.WithColour: the colour is on screen inside fn, the chosen one comes back after it", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	Agio.Config.Set("uiVariation", "noche")
	local inside, insideSkin = nil, nil
	local ok, result = Theme.WithColour("obsidiana", function()
		inside = Theme.Variation()
		insideSkin = Theme.Skin()
		return "done"
	end)
	AssertTrue(ok == true and result == "done", "WithColour returns what fn returns")
	AssertEq(inside, "obsidiana", "fn sees the colour it was given")
	AssertEq(insideSkin, Theme.SkinOf("obsidiana"), "the skin follows the colour")
	AssertEq(Theme.Variation(), "noche", "the chosen colour is back after fn")
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Theme.WithColour: an error in fn restores the colour, is logged with its stack and is not thrown", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	Agio.Config.Set("uiVariation", "noche")
	local records = CaptureLog(function()
		local ok, err = Theme.WithColour("jade", function()
			error("preview broke", 0)
		end)
		AssertEq(ok, false, "a failing fn makes WithColour return false")
		AssertTrue(type(err) == "string" and err:find("preview broke", 1, true) ~= nil, "the error message comes back")
	end)
	AssertEq(Theme.Variation(), "noche", "the colour is restored although fn failed")
	local found = nil
	for _, rec in ipairs(records) do
		if rec.evt == "colour.preview_failed" then
			found = rec
		end
	end
	AssertTrue(found ~= nil and found.level == "error", "the failure is logged as an error")
	AssertTrue(type(found.data.stack) == "string" or found.data.stack == nil, "the record carries the stack when the client has one")
	AssertEq(found.data.colour, "jade", "the record names the colour")
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Theme.WithColour: nested calls restore the colour of the call they sit in", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	Agio.Config.Set("uiVariation", "noche")
	local outer, inner, afterInner = nil, nil, nil
	Theme.WithColour("clasica", function()
		Theme.WithColour("jade", function()
			inner = Theme.Variation()
		end)
		afterInner = Theme.Variation()
		outer = Theme.Variation()
	end)
	AssertEq(inner, "jade", "the inner call shows its own colour")
	AssertEq(afterInner, "clasica", "after the inner call the outer colour is back")
	AssertEq(outer, "clasica", "the outer call kept its colour")
	AssertEq(Theme.Variation(), "noche", "and the chosen colour is back at the end")

	-- A nested failure restores the outer colour too, and the outer call carries on.
	local carriedOn = false
	CaptureLog(function()
		Theme.WithColour("clasica", function()
			Theme.WithColour("jade", function()
				error("inner failure", 0)
			end)
			carriedOn = Theme.Variation() == "clasica"
		end)
	end)
	AssertTrue(carriedOn, "after a failed inner call the outer colour is still on screen")
	AssertEq(Theme.Variation(), "noche", "the chosen colour is back after the nested failure")
	Agio.Config.Set("uiVariation", savedVariation)
end)

Test("Theme.WithColour: an unknown colour runs fn as it is, and a preview is never remembered as the last colour", function()
	local savedVariation = Agio.Config.Get("uiVariation")
	Agio.Config.Set("uiVariation", "noche")
	local seen = nil
	local ok = Theme.WithColour("no_such_colour", function()
		seen = Theme.Variation()
		return true
	end)
	AssertTrue(ok == true, "an unknown colour still runs fn")
	AssertEq(seen, "noche", "the colour on screen is the chosen one")

	-- The chosen colour of sobria is noche; a preview of clasica (also sobria) must not become the last colour of sobria.
	Theme.RememberColour()
	AssertEq(Theme.LastColour("sobria"), "noche", "the chosen colour is the last one of its skin")
	Theme.WithColour("clasica", function()
		Theme.RememberColour()
	end)
	AssertEq(Theme.LastColour("sobria"), "noche", "a preview is not remembered")
	Agio.Config.Set("uiVariation", savedVariation)
end)


-- ---------------------------------------------------------------------------
-- The column of Configuración > Apariencia (opts.column): beside the preview at a normal width, under it when narrow or at
-- the large text (the prototype's .lk-mid), with the shapes, the colours and the navigation thumbnails.
-- ---------------------------------------------------------------------------
local function WithColumnPrefs(body)
	local savedNav = Agio.Config.Get("uiNavigation")
	local savedOffset = Agio.Config.Get("uiFontOffset")
	local ok, err = pcall(body)
	Agio.Config.Set("uiNavigation", savedNav)
	Agio.Config.Set("uiFontOffset", savedOffset)
	if not ok then
		error(err, 0)
	end
end

-- Builds the column picker at `width`; returns it with its preview frame, its navigation thumbnails and the picks it sent.
local function BuildColumn(width, column)
	local picks = {}
	local picker
	WithFrames(function()
		picker = LP.Create(NewStub("Frame"), {
			column = column ~= false,
			width = width,
			onSelect = function(key, value)
				picks[#picks + 1] = { key = key, value = value }
			end,
		})
	end)
	return picker, picks
end

Test("look picker column: beside the preview at a normal width, the thumbnails in a row at its right", function()
	WithColumnPrefs(function()
		Agio.Config.Set("uiFontOffset", 1)
		local picker = BuildColumn(760)
		local width = 760 - 220 - 18
		AssertEq(picker.preview.__w, width, "the preview takes the width the column leaves")
		AssertTrue(picker.__h >= 290, "the picker is at least as tall as the preview")
		local first = picker.navs.tabs.__pt
		AssertEq(first.x, width + 18, "the column starts at the right of the preview, after the gap")
		AssertEq(picker.navs.side.__pt.y, first.y, "the thumbnails share one line")
		AssertTrue(picker.navs.side.__pt.x > first.x and picker.navs.rail.__pt.x > picker.navs.side.__pt.x, "three thumbnails from left to right")
		AssertTrue(-picker.navs.tabs.__pt.y > 0, "the column's blocks run from the top: the navigation is below the shapes and the colours")
	end)
end)

Test("look picker column: under the preview at a narrow width, the column takes the whole width", function()
	WithColumnPrefs(function()
		Agio.Config.Set("uiFontOffset", 1)
		local picker = BuildColumn(600)
		AssertEq(picker.preview.__w, 600, "the preview keeps the whole width")
		AssertTrue(-picker.navs.tabs.__pt.y >= 290, "the thumbnails start under the preview")
		AssertEq(picker.navs.tabs.__pt.x, 0, "the column starts at the left edge")
	end)
end)

Test("look picker column: the large text puts the column under the preview, even at 700 px", function()
	WithColumnPrefs(function()
		Agio.Config.Set("uiFontOffset", 2)
		local picker = BuildColumn(700)
		AssertEq(picker.preview.__w, 700, "from the large text the column goes under the preview")
		AssertTrue(-picker.navs.tabs.__pt.y >= 290, "the thumbnails are under the preview")
		Agio.Config.Set("uiFontOffset", 1)
		local normal = BuildColumn(700)
		AssertEq(normal.preview.__w, 700 - 220 - 18, "at the default text the same width keeps the column beside")
	end)
end)

Test("look picker column: a thumbnail sends its navigation, the one on screen sends nothing, and its edge marks the one on screen", function()
	WithColumnPrefs(function()
		Agio.Config.Set("uiNavigation", "tabs")
		local picker, picks = BuildColumn(760)
		picker.navs.side.__scripts.OnClick()
		AssertEq(#picks, 1, "one pick for another navigation")
		AssertEq(picks[1].key, "uiNavigation", "the navigation is the preference written")
		AssertEq(picks[1].value, "side", "the thumbnail's navigation is chosen")
		picker.navs.tabs.__scripts.OnClick()
		AssertEq(#picks, 1, "the navigation on screen sends nothing")
		AssertTrue(picker.navs.tabs._agioOuterRing:IsShown(), "the card on screen has the accent edge (.lk-nt.on)")
		AssertTrue(not (picker.navs.side._agioOuterRing and picker.navs.side._agioOuterRing:IsShown()), "the other cards have no accent edge")
	end)
end)

Test("look picker: the keys cover the colour and the navigation (the settings search and the cancel of the window)", function()
	local keys = LP.Keys()
	AssertTrue(#keys == 2 and keys[1] == "uiVariation" and keys[2] == "uiNavigation", "the look keys are the colour and the navigation")
end)

Test("look picker: without the column (Bienvenida) there are no thumbnails and the dots stay under the preview", function()
	local picker = BuildColumn(620, false)
	AssertTrue(not picker.navs.tabs:IsShown() and not picker.navs.side:IsShown(), "the thumbnails are hidden without the column")
end)

end
