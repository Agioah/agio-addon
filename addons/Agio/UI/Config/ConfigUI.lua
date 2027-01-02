-- Configuration window: the Appearance page ("ui": look, language, text scale, animations, minimap button) and the Notifications page
-- ("toasts": the toasts switch, the kinds shown and the position of the toast on screen).
-- Built by ConfigWindow through ConfigPages.UI.Create(ctx): `ctx` carries the window helpers (theme,
-- texts, the page builder); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.UI = Page

-- The language choices of uiLanguage, in the order of the select: "auto" (the client's language) first, then the languages of
-- Strings.LanguageChoices, each in its own name (cfg_lang_<code> in ConfigStrings.lua). A translated language is a choice only
-- once its translation is complete. Built when the page is created; the tests of the list read Page.LANGUAGES then.
local function LanguageList()
	local list = { { value = "auto", labelKey = "cfg_lang_auto" } }
	for _, code in ipairs(Agio.Strings.LanguageChoices()) do
		list[#list + 1] = { value = code, labelKey = "cfg_lang_" .. code }
	end
	return list
end
Page.LANGUAGES = LanguageList()

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	-- The look block edits the colour (uiVariation) and the navigation (uiNavigation, its column at the right of the preview);
	-- the accent is a row below it, with its own key. One search entry for the block.
	local LOOK_KEYS = Agio.Theme.LookPicker.Keys()
	local LookPicker = Agio.Theme.LookPicker
	-- The language choices (uiLanguage) and the text key of each. The names of the two languages stay in their own language.
	Page.LANGUAGES = LanguageList()
	local LANGUAGES = Page.LANGUAGES
	local LANG_KEYS = {}
	local langValues = {}
	for i, lang in ipairs(LANGUAGES) do
		LANG_KEYS[lang.value] = lang.labelKey
		langValues[i] = lang.value
	end

	local TOAST_KINDS = {
		{ key = "uiToastShowInfo", labelKey = "cfg_toast_info" },
		{ key = "uiToastShowSuccess", labelKey = "cfg_toast_success" },
		{ key = "uiToastShowWarn", labelKey = "cfg_toast_warn" },
		{ key = "uiToastShowError", labelKey = "cfg_toast_error" },
	}

	local pages = {}

	pages["ui"] = function(b, page)
		b.Section(CT("cfg_sec_style"), nil, "cfg_sec_style")
		-- The look (SPEC §17.1): skin and colour, accent and navigation, picked on the shared look picker (the choices on the left, the
		-- live preview on the right). A choice applies at once (CONFIG_CHANGED repaints the open windows, Theme.NotifyChange);
		-- Cancelar undoes it like any other preference.
		b.Custom(function(api)
			-- The prototype's .cfg-row.cfg-look: the look block inside the section panel with 14 px top/bottom and
			-- 16 px left/right padding (plus the panel's 14 px row inset), laid out at the whole width left by them.
			local holder = CreateFrame("Frame", nil, page)
			local entry
			local picker
			picker = Agio.Theme.LookPicker.Create(holder, {
				column = true,
				imported = true,
				onSelect = function(key, value)
					Agio.Config.Set(key, value)
				end,
				onResize = function()
					if entry then
						local h = math.ceil(picker:GetHeight() or 0) + 32 -- whole pixels: the next row starts on one
						if math.abs((entry.h or 0) - h) > 0.01 then
							entry.h = h
							holder:SetHeight(h)
							ctx.LayoutPage(api.LayoutKey)
						end
					end
				end,
			})
			entry = api.Track(holder, 0)
			picker:ClearAllPoints()
			picker:SetPoint("TOPLEFT", holder, "TOPLEFT", 30, -16)
			picker:SetPoint("TOPRIGHT", holder, "TOPRIGHT", -30, -16)
			local function Fit()
				local h = math.ceil(picker:GetHeight() or 0) + 32 -- whole pixels: the next row starts on one
				entry.h = h
				if math.abs((holder:GetHeight() or 0) - h) > 0.01 then
					holder:SetHeight(h)
				end
			end
			holder:SetScript("OnSizeChanged", function()
				Agio.Theme.Window.Resized(holder, "config.ui.picker", function()
					Fit()
					ctx.LayoutPage(api.LayoutKey)
				end)
			end)
			Fit()
			api.AddSync(function()
				picker:Refresh()
				Fit()
				ctx.LayoutPage(api.LayoutKey)
			end)
		end, CT("cfg_look_label"), LOOK_KEYS, { kw = "cfg_kw_look" })
		-- Window transparency (uiTransparency, uiTransparencyPct): the degree (5 to 30 %) and the switch on one line, right under
		-- the colour. The degree is dimmed while the switch is off. Farm keeps its own opacity on its page.
		b.SwitchedSlider(CT("cfg_transp_label"), { "uiTransparency", "uiTransparencyPct" }, {
			min = 5,
			max = 30,
			step = 5,
			format = function(v) return tostring(v) .. "%" end,
			get = function() return Agio.Config.Get("uiTransparencyPct") or 15 end,
			set = function(v) Agio.Config.Set("uiTransparencyPct", v) end,
			isOn = function() return Agio.Config.Get("uiTransparency") == true end,
			setOn = function(v) Agio.Config.Set("uiTransparency", v) end,
		}, { hint = CT("cfg_transp_help"), kw = "cfg_kw_transp" })
		-- The accent (uiAccent): the variation's own accent, or the player's class colour. Read through Agio.Theme, which
		-- validates the saved value.
		b.Seg(CT("cfg_accent_label"), "uiAccent", {
			{ value = "default", label = LookPicker.AccentLabel("default") },
			{ value = "class", label = LookPicker.AccentLabel("class") },
		},
			function() return Agio.Theme.AccentKey() end,
			function(v) Agio.Config.Set("uiAccent", v) end,
			{ hint = CT("cfg_accent_help"), kw = "cfg_kw_accent" })
		-- The navigation of the windows (uiNavigation) is the column's thumbnails in the look block above: tabs at the bottom,
		-- a side bar, or an icon rail.
		-- The language of the texts: one select, a box with the chosen language that opens the list of Page.LANGUAGES.
		-- "auto" follows the client; any other saved value reads as "auto" (Strings.Lang).
		b.Select(CT("cfg_lang_label"), "uiLanguage", langValues, function(v)
			return CT(LANG_KEYS[v] or LANG_KEYS.auto)
		end, function()
			local v = Agio.Config.Get("uiLanguage")
			return LANG_KEYS[v] and v or "auto"
		end, function(v)
			Agio.Config.Set("uiLanguage", v)
		end, { hint = CT("cfg_lang_help"), kw = "cfg_kw_lang", scriptOf = function(v) return Agio.Theme.ScriptFontOf(v) end })
		b.Slider(CT("cfg_font_offset"), "uiFontOffset", 0, 4, 1,
			function() return Agio.Config.Get("uiFontOffset") or 1 end,
			function(v)
				Agio.Config.Set("uiFontOffset", v)
				if Agio.Theme and Agio.Theme.SetFontOffset then
					Agio.Theme.SetFontOffset(v)
				end
			end,
			function(v) return "+" .. tostring(v) end, { hint = CT("cfg_font_help"), kw = "cfg_kw_font" })
		-- The preference is "hide the minimap button", the row reads it as "show the minimap button".
		b.Toggle(CT("cfg_ui_minimap"), "minimapHide",
			function() return Agio.Config.Get("minimapHide") ~= true end,
			function(v) Agio.Config.Set("minimapHide", not v) end, { hint = CT("cfg_minimap_help"), kw = "cfg_kw_minimap" })
		-- Own skins (#244, Theme/Skins.lua): an agio-skin text is imported, the skin in use is exported, an imported one is
		-- deleted. Eliminar is greyed while the skin in use is not an imported one, and the click checks it again.
		local Skins = Agio.Theme.Skins
		local function InUse()
			return Agio.Config.Get("uiVariation")
		end
		local function ImportSkin()
			Agio.Theme.Dialog.Show({
				title = CT("cfg_skin_import_title"),
				-- As the prototype's: no sentence above the area; its placeholder says what to paste, and 400 letters at most.
				-- The area takes most of the dialog (220 px) and opens with the focus in it.
				text = { value = "", height = 220, focus = true, placeholder = CT("cfg_skin_import_placeholder"), maxLetters = 400 },
				ok = false,
				actions = {
					{ text = CT("cfg_skin_import"), variant = "primary", close = false, onClick = function(dialog)
						local result = Skins.Add(dialog.text:GetText())
						if result.error then
							Agio.Kit.Notify(CT("cfg_skin_err_" .. result.error, Skins.MAX_IMPORTED), "warn")
							return
						end
						Agio.Config.Set("uiSkins", result.list)
						Agio.Config.Set("uiVariation", result.id)
						Agio.Kit.Notify(CT("cfg_skin_imported"), "success")
						Agio.Theme.Dialog.CloseActive()
					end },
				},
			})
		end
		local function ExportSkin()
			local text = Skins.Text(Agio.Theme.Variation())
			if not text then
				Agio.Log("error", "config", "skin.export_failed", "The skin in use has no text", { id = Agio.Theme.Variation() })
				return
			end
			Agio.Theme.Dialog.Show({
				title = CT("cfg_skin_export_title"),
				body = CT("cfg_skin_export_body"),
				-- The area takes most of the dialog (220 px); the text is selected at once, so Ctrl+C copies it.
				text = { value = text, height = 220, selectAll = true },
				ok = { text = CT("cfg_skin_export_done") },
				cancel = false,
			})
		end
		local function DeleteSkin()
			local id = InUse()
			if not Skins.IsImported(id) then
				return
			end
			Agio.Theme.Dialog.Show({
				title = CT("cfg_skin_delete_title"),
				body = CT("cfg_skin_delete_body", Skins.DisplayName(id)),
				ok = { text = CT("cfg_skin_delete"), variant = "danger", onClick = function()
					local result = Skins.Remove(id)
					if result then
						Agio.Config.Set("uiSkins", result.list)
						Agio.Config.Set("uiVariation", result.replacement)
					end
					Agio.Kit.Notify(CT("cfg_skin_deleted"), "success")
				end },
			})
		end
		b.Action(CT("cfg_skin_label"), {
			{ label = CT("cfg_skin_import"), fn = ImportSkin },
			{ label = CT("cfg_skin_export"), fn = ExportSkin },
			{ label = CT("cfg_skin_delete"), enabledFn = function() return Skins.IsImported(InUse()) end, fn = DeleteSkin },
		}, { hint = CT("cfg_skin_help"), kw = "cfg_kw_skin" })
		-- Motion has its own last section. Turning it on plays the opening fade of this window once: the only sample (no preview).
		b.Section(CT("cfg_sec_motion"), nil, "cfg_sec_motion")
		b.Toggle(CT("cfg_motion"), "uiAnimationsEnabled",
			function() return Agio.Config.Get("uiAnimationsEnabled") == true end,
			function(v)
				Agio.Config.Set("uiAnimationsEnabled", v)
				local win = Agio.UI and Agio.UI.ConfigWindow and Agio.UI.ConfigWindow.GetFrame and Agio.UI.ConfigWindow.GetFrame()
				if v == true and win and win:IsShown() and Agio.Motion then
					Agio.Motion.Reveal(win, 0.2)
				end
			end, { hint = CT("cfg_motion_help"), kw = "cfg_kw_motion" })
	end

	--- Paints the Mover button: the accent button while the toasts can be moved, the plain one otherwise.
	---@param btn AgioThemeButton|nil
	local function PaintMoveButton(btn)
		if not btn then return end
		local on = Agio.Kit and Agio.Kit.IsToastAnchorUnlocked and Agio.Kit.IsToastAnchorUnlocked() == true
		Agio.Theme.Paint(btn, on and "button.primary" or "button", {})
		if btn._label then
			Agio.Theme.Text.Apply(btn._label, "button", on and "on" or "text")
		end
	end

	-- The notifications page ("Avisos"): the toasts switch, the kinds shown and the position of the toast on screen.
	pages["toasts"] = function(b)
		b.Section(CT("cfg_sec_toasts"), nil, "cfg_sec_toasts")
		b.Toggle(CT("cfg_toasts"), "uiToastsEnabled",
			function() return Agio.Config.Get("uiToastsEnabled") == true end,
			function(v) Agio.Config.Set("uiToastsEnabled", v) end, { hint = CT("cfg_toasts_help"), kw = "cfg_kw_toasts" })

		local toastsOn = function() return Agio.Config.Get("uiToastsEnabled") ~= false end
		local chips = {}
		local keys = {}
		for i, kind in ipairs(TOAST_KINDS) do
			keys[i] = kind.key
			chips[i] = {
				label = CT(kind.labelKey),
				getFn = function() return Agio.Config.Get(kind.key) ~= false end,
				setFn = function(v) Agio.Config.Set(kind.key, v) end,
			}
		end
		b.Chips(CT("cfg_toast_show_label"), keys, chips, { enabledFn = toastsOn, hint = CT("cfg_toast_show_help"), kw = "cfg_kw_toasts" })
		b.Toggle(CT("cfg_toast_fullscan"), "fullScanReadyNotice",
			function() return Agio.Config.Get("fullScanReadyNotice") == true end,
			function(v) Agio.Config.Set("fullScanReadyNotice", v) end,
			{ enabledFn = toastsOn, hint = CT("cfg_toast_fullscan_help"), kw = "cfg_kw_toasts" })

		-- Probar shows a test toast (greyed while the toasts are off, with the reason under the label).
		-- Mover is on while the toasts can be dragged (Kit.IsToastAnchorUnlocked). On it is the accent button, as the
		-- prototype's kind "p" (config.js cfgToastMove), and it says how to finish. Reset also turns it off.
		local btns
		_, btns = b.Action(CT("cfg_toast_position"), {
			{ label = CT("cfg_toast_test_btn"), enabledFn = toastsOn, fn = function()
				if not toastsOn() then return end
				Agio.Kit.Notify(CT("cfg_toast_test_text"), "success", 3.5)
			end },
			{ label = CT("cfg_toast_move"), fn = function()
				if not Agio.Kit or not Agio.Kit.ToggleToastAnchor then return end
				if Agio.Kit.ToggleToastAnchor() then
					Agio.Kit.Notify(CT("cfg_toast_move_hint"), "info", 6)
				end
				PaintMoveButton(btns and btns[2])
			end },
			{ label = CT("cfg_reset"), fn = function()
				if not Agio.Kit or not Agio.Kit.ResetToastAnchor then return end
				if Agio.Kit.IsToastAnchorUnlocked and Agio.Kit.IsToastAnchorUnlocked()
					and Agio.Kit.SetToastAnchorUnlocked then
					Agio.Kit.SetToastAnchorUnlocked(false, true)
				end
				Agio.Kit.ResetToastAnchor()
				PaintMoveButton(btns and btns[2])
			end },
		}, {
			hintFn = function()
				if toastsOn() then return CT("cfg_toast_position_help") end
				return CT("cfg_toasts_disabled")
			end,
			kw = "cfg_kw_toast_pos",
		})
		PaintMoveButton(btns and btns[2])
	end

	return { pages = pages }
end

return Page
