-- Farming page of the configuration window, owned by Agio_Farm: the item value, the start of the loot session at login, the
-- valuable loot alert (its threshold, its sound with the sound picker, its animation with a preview, and the test that plays the
-- alert outside a session) and the window opacity with its preview.
-- The module registers the page (Core/FarmSession.lua, configPage "farm") with `build`, which calls Create. ConfigWindow
-- passes its helpers as `ctx` (the shared texts CT, the theme, the page builder, the button fitter); the page's own texts
-- are in the "farm" string namespace (T). `Create` returns the page builders by page key.
-- The module is switched on and off by the header switch of the module (the Agio_Farm addon, like every addon module): with it off the
-- page shows the disabled banner, so the valuation and the window controls are not reachable then.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}
local Theme = Agio.Theme

Agio.Strings.Register("farm", {
	cfg_sec_farm_value = { es = "VALOR", en = "VALUE" },
	cfg_farm_value_label = { es = "Calcular el valor del botín con", en = "Value the loot with" },
	cfg_farm_value_best = { es = "Mejor", en = "Best" },
	cfg_farm_value_auction = { es = "Subasta", en = "Auction" },
	cfg_farm_value_vendor = { es = "Vendedor", en = "Vendor" },
	cfg_farm_grey = { es = "Valorar los objetos grises a precio de vendedor", en = "Value grey items at vendor price" },
	cfg_farm_grey_help = {
		es = "Los objetos grises no se venden en la subasta: cuentan lo que paga un vendedor de NPC.",
		en = "Grey items do not sell at the auction: they count what an NPC vendor pays.",
	},
	cfg_sec_farm_session = { es = "SESIÓN", en = "SESSION" },
	cfg_farm_auto_start = { es = "Empezar a contar solo", en = "Start counting by itself" },
	cfg_farm_alpha = { es = "Transparencia de la ventana", en = "Window transparency" },
	cfg_sec_farm_alert = { es = "AVISO DE BOTÍN", en = "LOOT ALERT" },
	cfg_farm_alert_enabled = { es = "Avisarme si recojo algo valioso", en = "Alert me when I pick up something valuable" },
	cfg_farm_alert_threshold = { es = "Cuando valga más de", en = "When it is worth more than" },
	cfg_farm_alert_sound = { es = "Sonido", en = "Sound" },
	cfg_farm_alert_play = { es = "Reproducir", en = "Play" },
	cfg_farm_alert_search = { es = "Buscar sonido", en = "Search sounds" },
	cfg_farm_alert_empty = { es = "Ningún sonido coincide con la búsqueda.", en = "No sound matches the search." },
	cfg_farm_alert_anim = { es = "Animación del aviso", en = "Alert animation" },
	cfg_farm_anim_pulse = { es = "Latido", en = "Pulse" },
	cfg_farm_anim_flash = { es = "Destello", en = "Flash" },
	cfg_farm_anim_rise = { es = "Subir", en = "Rise" },
	cfg_farm_anim_none = { es = "Ninguna", en = "None" },
	cfg_farm_alert_test = { es = "Probar aviso", en = "Test alert" },
	cfg_farm_auto_help = { es = "Empieza a contar al recoger el primer botín.", en = "Starts counting when you pick up the first loot." },
	cfg_farm_preview_alert = { es = "Botín valioso · %sg", en = "Valuable loot · %sg" },
	cfg_farm_preview_window = { es = "Ventana de Farm", en = "Farm window" },
})

local function T(key, ...)
	return Agio.Strings.T("farm", key, ...)
end

local Page = {}
Agio.UI.ConfigPages.Farm = Page

-- The window opacity is an integer percentage on the slider (the slider steps whole numbers): 30 to 100 in steps of 5.
local ALPHA_MIN_PCT, ALPHA_MAX_PCT, ALPHA_STEP_PCT = 30, 100, 5

-- The sound picker: a popup with a search box and the curated sound list (Agio.Sounds). A row chooses its sound; its play
-- button plays it without choosing. The popup is created once, on first use, and is a named frame (ESC closes it).
local PICKER_W, PICKER_H, PICKER_ROW_H, PICKER_SEARCH_H, PICKER_PAD = 260, 300, 22, 22, 8
local PICKER_BUTTON_W = 170
local soundPicker = nil

-- A live preview of the page: a small box with an icon and a text, left-aligned under its row. The row has no label; the box
-- takes the row's text anchor. `p.Fit` sizes the box to its text, `p.row` is the row and `p.flash` the frame behind the box.
local PREVIEW_H, PREVIEW_PAD, PREVIEW_ICON = 22, 8, 14

---@param api table the block builder of the window (ControlRow)
---@param icon string the icon name (Agio.Theme.Icons)
---@return table preview { box: Frame, text: FontString, flash: Frame, row: table, Fit: fun() }
local function Preview(api, icon)
	local p = {}
	p.row = api.ControlRow("", function(row)
		p.flash = CreateFrame("Frame", nil, row)
		p.flash:Hide()
		p.box = CreateFrame("Frame", nil, row)
		Theme.Paint(p.box, "inset")
		local tex = p.box:CreateTexture(nil, "ARTWORK")
		tex:SetSize(PREVIEW_ICON, PREVIEW_ICON)
		tex:SetPoint("LEFT", p.box, "LEFT", PREVIEW_PAD, 0)
		Agio.Theme.Icons.Bind(tex, icon, { tint = "text" })
		p.icon = tex
		p.text = Agio.Theme.CreateText(p.box, "text", 11)
		p.text:SetPoint("LEFT", tex, "RIGHT", 6, 0)
		return {}
	end, {})
	p.box:SetPoint("LEFT", p.row.txt, "LEFT", 0, 0)
	p.flash:SetAllPoints(p.box)
	p.Fit = function()
		p.box:SetSize(PREVIEW_PAD * 2 + PREVIEW_ICON + 6 + (p.text:GetStringWidth() or 0), PREVIEW_H)
	end
	return p
end

---@param ctx table the window helpers (see ConfigWindow)
---@param onPick fun(name: string) runs when a row chooses its sound
---@return { Toggle: fun(anchor: Frame), Hide: fun() }
local function GetSoundPicker(ctx, onPick)
	if soundPicker then
		soundPicker.setOnPick(onPick)
		return soundPicker
	end
	local Theme = ctx.Theme
	local Sounds = Agio.Sounds

	local popup = CreateFrame("Frame", "AgioConfigSoundPicker", UIParent)
	Agio.Theme.Windows.Register("sound_picker", { frame = popup, close = function() popup:Hide() end })
	popup:SetFrameStrata("DIALOG")
	popup:SetSize(PICKER_W, PICKER_H)
	popup:SetClampedToScreen(true)
	popup:EnableMouse(true)
	Theme.Paint(popup, "popup", { kind = "box" })
	Agio.Theme.Window.RegisterEscClose(popup)
	popup:Hide()

	local search = Theme.Fields.CreateSearchBox(popup, { width = PICKER_W - PICKER_PAD * 2, height = PICKER_SEARCH_H, placeholder = T("cfg_farm_alert_search") })
	search:SetPoint("TOPLEFT", PICKER_PAD, -PICKER_PAD)
	search:SetPoint("TOPRIGHT", -PICKER_PAD, -PICKER_PAD)

	local container, _, scrollChild = Agio.Kit.CreateSlimScrollFrame(popup, { barWidth = 5, wheelStep = PICKER_ROW_H })
	container:SetPoint("TOPLEFT", popup, "TOPLEFT", PICKER_PAD, -(PICKER_PAD * 2 + PICKER_SEARCH_H))
	container:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -PICKER_PAD, PICKER_PAD)

	local empty = Theme.CreateText(popup, "dim", 10)
	empty:SetPoint("CENTER")
	empty:SetText(T("cfg_farm_alert_empty"))
	empty:Hide()

	local picker = { setOnPick = nil }
	local onPickFn = nil
	picker.setOnPick = function(fn)
		onPickFn = fn
	end

	local rows = {}

	---@class FarmSoundRow: Button
	---@field _id string the sound id the row plays and picks; Render sets it before the row shows
	---@field _bg Texture
	---@field _play Button
	---@field _label FontString
	local function CreateRow(i)
		local row = CreateFrame("Button", nil, scrollChild) ---@cast row FarmSoundRow
		row:SetHeight(PICKER_ROW_H)
		row:RegisterForClicks("LeftButtonUp")
		row._bg = row:CreateTexture(nil, "BACKGROUND")
		row._bg:SetAllPoints()
		row._play = Agio.Kit.CreateIgnoreButton(row, PICKER_ROW_H - 2, T("cfg_farm_alert_play"), function()
			Sounds.Play(row._id)
		end, { iconName = "farm_play", iconSize = 14 })
		row._play:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		row._label = Theme.CreateText(row, "text", 10)
		row._label:SetPoint("LEFT", row, "LEFT", 6, 0)
		row._label:SetPoint("RIGHT", row._play, "LEFT", -6, 0)
		row._label:SetJustifyH("LEFT")
		row:SetScript("OnClick", function()
			if onPickFn then
				onPickFn(row._id)
			end
			popup:Hide()
		end)
		rows[i] = row
		return row
	end

	local function Render()
		local raw = search:GetText() or ""
		local matcher = Agio.ItemMatch
		local parts = matcher and matcher.ParseWide and matcher.ParseWide(raw) or nil
		local query = (raw):lower()
		local shown = {}
		local entries = Sounds.Entries()
		local function FilterPass(allowFuzzy)
			for i = 1, #entries do
				local e = entries[i]
				local ok
				if parts then
					ok = #parts == 0 or matcher.MatchesWide(e.id, parts, allowFuzzy) or matcher.MatchesWide(e.label, parts, allowFuzzy)
				else
					ok = query == "" or e.id:lower():find(query, 1, true) or e.label:lower():find(query, 1, true)
				end
				if ok then
					shown[#shown + 1] = e
				end
			end
		end
		FilterPass(false)
		if #shown == 0 and parts and parts.hasFuzzy then
			FilterPass(true)
		end
		empty:SetShown(#shown == 0)
		for i = 1, #shown do
			local e = shown[i]
			local row = rows[i] or CreateRow(i)
			row._id = e.id
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((i - 1) * PICKER_ROW_H))
			row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", 0, -((i - 1) * PICKER_ROW_H))
			row._label:SetText(e.label)
			Agio.Theme.Stripe(row._bg, i % 2 == 0, 0.20, 0.10)
			row:Show()
		end
		for i = #shown + 1, #rows do
			rows[i]:Hide()
		end
		container:UpdateScroll(#shown * PICKER_ROW_H)
	end

	search:HookScript("OnTextChanged", function()
		Render()
	end)

	--- Shows the picker under the anchor (the sound button), or hides it when it is shown.
	---@param anchor Frame
	picker.Toggle = function(anchor)
		if popup:IsShown() then
			popup:Hide()
			return
		end
		popup:ClearAllPoints()
		popup:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -4)
		search:SetText("")
		Render()
		popup:Show()
	end
	picker.Hide = function()
		popup:Hide()
	end

	soundPicker = picker
	soundPicker.setOnPick(onPick)
	return soundPicker
end

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local Modes = Agio.Enums.FarmValueMode
	local VALUE_VALUES = Agio.ConfigSchema.BY_KEY.farmValueMode.choices
	local VALUE_LABELS = {
		[Modes.BEST] = T("cfg_farm_value_best"),
		[Modes.AUCTION] = T("cfg_farm_value_auction"),
		[Modes.VENDOR] = T("cfg_farm_value_vendor"),
	}
	local ANIM_LABELS = {
		pulse = T("cfg_farm_anim_pulse"),
		flash = T("cfg_farm_anim_flash"),
		rise = T("cfg_farm_anim_rise"),
		none = T("cfg_farm_anim_none"),
	}
	local pages = {}

	-- The chosen alert sound, as the alert plays it: the saved name, or the default when it is not in the curated list.
	local function AlertSound()
		return Agio.Sounds.OrDefault(Agio.Config.Get("farmLootAlertSound"))
	end

	pages["farm"] = function(b)
		b.Section(T("cfg_sec_farm_value"), nil, "cfg_sec_farm_value")
		local valueOptions = {}
		for i, v in ipairs(VALUE_VALUES or {}) do
			valueOptions[i] = { value = v, label = VALUE_LABELS[v] or VALUE_LABELS[Modes.BEST] }
		end
		b.Seg(T("cfg_farm_value_label"), "farmValueMode", valueOptions,
			function() return Agio.Config.Get("farmValueMode") end,
			function(v) Agio.Config.Set("farmValueMode", v) end, {})
		b.Toggle(T("cfg_farm_grey"), "farmGreyAtVendor",
			function() return Agio.Config.Get("farmGreyAtVendor") ~= false end,
			function(v) Agio.Config.Set("farmGreyAtVendor", v) end, { hint = T("cfg_farm_grey_help"), kw = "cfg_kw_grey" })

		b.Section(T("cfg_sec_farm_session"), nil, "cfg_sec_farm_session")
		b.Toggle(T("cfg_farm_auto_start"), "farmAutoStart",
			function() return Agio.Config.Get("farmAutoStart") == true end,
			function(v) Agio.Config.Set("farmAutoStart", v) end, { hint = T("cfg_farm_auto_help") })

		-- The valuable loot alert. The threshold and the sound are greyed out while the alert is off; they stay editable only
		-- when it is on. Their syncers read the switch on every CONFIG_CHANGED.
		b.Section(T("cfg_sec_farm_alert"), nil, "cfg_sec_farm_alert")
		b.Toggle(T("cfg_farm_alert_enabled"), "farmLootAlertEnabled",
			function() return Agio.Config.Get("farmLootAlertEnabled") == true end,
			function(v) Agio.Config.Set("farmLootAlertEnabled", v) end, { kw = "cfg_kw_alert" })

		b.Custom(function(api)
			local amount
			local r = api.ControlRow(T("cfg_farm_alert_threshold"), function(row)
				amount = Agio.Kit.CreateInlineNumber(row, {
					mode = "gold",
					value = tonumber(Agio.Config.Get("farmLootAlertThreshold")) or 0,
					onCommit = function(copper)
						Agio.Config.Set("farmLootAlertThreshold", copper)
					end,
				})
				return { amount }
			end, {})
			api.AddSync(function()
				local on = Agio.Config.Get("farmLootAlertEnabled") == true
				amount:SetValue(tonumber(Agio.Config.Get("farmLootAlertThreshold")) or 0)
				amount:SetEnabled(on)
				r.row:SetAlpha(on and 1 or 0.45)
				r.Refresh()
			end)
		end, T("cfg_farm_alert_threshold"), "farmLootAlertThreshold", { kw = "cfg_kw_alert" })

		b.Custom(function(api)
			local picker = GetSoundPicker(ctx, function(name)
				Agio.Config.Set("farmLootAlertSound", name)
			end)
			local selectorBtn, preview
			local r = api.ControlRow(T("cfg_farm_alert_sound"), function(row)
				selectorBtn = ctx.Theme.Button.Create(row, { text = "", width = PICKER_BUTTON_W, height = 22, onClick = function()
					picker.Toggle(selectorBtn)
				end })
				preview = Agio.Kit.CreateIgnoreButton(row, 22, T("cfg_farm_alert_play"), function()
					Agio.Sounds.Play(AlertSound())
				end, { iconName = "farm_play", iconSize = 16 })
				return { selectorBtn, preview }
			end, {})
			selectorBtn:HookScript("OnHide", function()
				picker.Hide()
			end)
			api.AddSync(function()
				local on = Agio.Config.Get("farmLootAlertEnabled") == true
				selectorBtn._label:SetText(Agio.Sounds.Label(AlertSound()))
				ctx.FitButton(selectorBtn, PICKER_BUTTON_W)
				selectorBtn:SetEnabled(on)
				preview:SetEnabled(on)
				r.row:SetAlpha(on and 1 or 0.45)
				r.Refresh()
			end)
		end, T("cfg_farm_alert_sound"), "farmLootAlertSound", { kw = "cfg_kw_alert" })

		-- The alert animation: one segmented control, dimmed while the alert is off. Its labels are the style ids of
		-- Agio.PriciestAnim (STYLE_IDS); a saved value that is not one of them shows as pulse.
		b.Custom(function(api)
			local seg
			local r = api.ControlRow(T("cfg_farm_alert_anim"), function(row)
				local options = {}
				for i, id in ipairs(Agio.PriciestAnim.STYLE_IDS) do
					options[i] = { key = id, label = ANIM_LABELS[id] }
				end
				seg = Agio.Kit.CreateSegmented(row, {
					options = options,
					height = 22,
					activeKey = Agio.PriciestAnim.StyleOf(Agio.Config.Get("farmLootAlertAnim")),
					onSelect = function(v)
						Agio.Config.Set("farmLootAlertAnim", v)
					end,
				})
				return { seg.frame }
			end, {})
			api.AddSync(function()
				local on = Agio.Config.Get("farmLootAlertEnabled") == true
				seg:SetSelected(Agio.PriciestAnim.StyleOf(Agio.Config.Get("farmLootAlertAnim")), true)
				for _, entry in ipairs(seg.buttons) do
					entry.button:SetEnabled(on)
				end
				r.row:SetAlpha(on and 1 or 0.45)
				r.Refresh()
			end)
		end, T("cfg_farm_alert_anim"), "farmLootAlertAnim", { kw = "cfg_kw_anim" })

		-- The test ("Probar aviso") animates the preview under it with the chosen animation (LootAlert.Test plans it). The preview
		-- is the alert's line in gold: it follows the threshold. Dimmed while the alert is off.
		b.Custom(function(api)
			local testBtn, player
			local r = api.ControlRow("", function(row)
				testBtn = ctx.SmallButton(row, T("cfg_farm_alert_test"), function()
					local plan = Agio.LootAlert.Test()
					if plan.animated then
						player.Play(plan.style)
					end
				end)
				return { testBtn }
			end, {})
			local p = Preview(api, "star")
			local function Place()
				p.box:ClearAllPoints()
				p.box:SetPoint("LEFT", p.row.txt, "LEFT", 0, player and player.Offset() or 0)
			end
			player = Agio.PriciestAnim.NewPlayer(p.box, p.flash, Place)
			api.AddSync(function()
				local on = Agio.Config.Get("farmLootAlertEnabled") == true
				testBtn:SetEnabled(on)
				r.row:SetAlpha(on and 1 or 0.45)
				r.Refresh()
				local gold = Agio.Money.ToParts(tonumber(Agio.Config.Get("farmLootAlertThreshold")) or 0)
				p.text:SetText(T("cfg_farm_preview_alert", gold))
				p.Fit()
			end)
		end, T("cfg_farm_alert_test"), nil, { kw = "cfg_kw_anim" })

		b.Section(CT("cfg_sec_window"), nil, "cfg_sec_window")
		b.Slider(T("cfg_farm_alpha"), "farmWindowAlpha", ALPHA_MIN_PCT, ALPHA_MAX_PCT, ALPHA_STEP_PCT,
			function()
				local a = tonumber(Agio.Config.Get("farmWindowAlpha")) or 1.0
				return math.floor(a * 100 + 0.5)
			end,
			function(v) Agio.Config.Set("farmWindowAlpha", v / 100) end,
			function(v) return tostring(v) .. "%" end, { kw = "cfg_kw_alpha" })

		-- The window preview: the background, border and icon take the widget opacity; the text stays 5 percentage points
		-- less transparent, as in the farm widget itself.
		b.Custom(function(api)
			local p = Preview(api, "leaf")
			p.text:SetText(T("cfg_farm_preview_window"))
			p.Fit()
			api.AddSync(function()
				local a = tonumber(Agio.Config.Get("farmWindowAlpha")) or 1.0
				a = math.max(0.3, math.min(1.0, a))
				local textAlpha = math.min(1, a + 0.05)
				local factor = textAlpha > 0 and a / textAlpha or 0
				p.box:SetAlpha(textAlpha)
				Theme.SetBackgroundAlpha(p.box, factor)
				if p.icon then
					p.icon:SetAlpha(factor)
				end
				p.Fit()
			end)
		end, nil, nil, {})
	end

	return { pages = pages }
end

return Page
