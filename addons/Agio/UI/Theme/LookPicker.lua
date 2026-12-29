-- The look picker "Puntos" of Agio.Theme (design/prototype/windows/welcome.js, picker; owner decision 2026-12-23, #234). From the
-- top: a small auction window with real items, prices and buttons, drawn with the colour it shows and with the navigation at its
-- place; the round dots of the colours of the active skin (the outer disc in the colour's shell, the inner one in its accent);
-- the name of the colour; and the three skins as a segmented control. Pointing at a dot paints the preview and the name with
-- that colour only (Theme.WithColour; nothing is written); a click calls `onSelect("uiVariation", id)` and the caller writes
-- it. A skin sends the last colour it had in the session. The accent and the navigation are rows of the configuration, not of
-- this picker: their labels are here for those rows.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Theme = Agio.Theme or {}
Agio.Theme = Theme

local LookPicker = {}
Theme.LookPicker = LookPicker

local NS = "theme"
-- The preferences the picker writes: the colour, and (the column of Configuración) the navigation.
local PREF = "uiVariation"
local NAV_PREF = "uiNavigation"

-- The sizes of the prototype, in px (.lk, .lk-dot, .lk-dots, .lk-cap, .lk-pv). A text size is the prototype's px minus 1: the
-- base of Theme.Text (the default text size adds one).
local SIZE = {
	DEFAULT_WIDTH = 620,
	PREVIEW_H = 290,     -- .lk-pv height
	BLOCK_GAP = 10,     -- the gap between the preview, the dots, the name and the skins: the prototype's 16 px does not fit
	                     -- the welcome's 620 px window with the 290 px preview (the step must not scroll)
	NAME_H = 20,         -- .lk-cap line height
	NAME_TEXT = 14,      -- .lk-cap: 15 px, semibold
	SEG_H = 24,          -- the skins' segmented control (its own border adds 2 px)
	LINE = 1,            -- the 1 px line of the preview's panels
	REST_RING_ALPHA = 0.28, -- the light ring at rest: white at this alpha (the prototype's rgba(255,255,255,.28))
}
-- The dots of the two places: the welcome's (.lk-dot, .lk-dots) and the column's (.lk-skins .lk-dot: 26 px, a 7 px shell, 9 px
-- apart). The rings are the prototype's box-shadows: 1 px outside the dot at rest, 2 px on hover, 3 px for the shell gap of the
-- selected dot and 5 px for its text ring. The welcome's shell is 9 px.
local DOTS = {
	welcome = { size = 32, gap = 14, border = 9 },
	column = { size = 26, gap = 9, border = 7 },
}
local DIVIDER_W = 1  -- .lk-bar: the thin divider between the installed colours and the imported skins
-- The text of the preview's rows, navigation and buttons: the prototype's 13 px, in the base of Theme.Text.
local ROW_TEXT = 12

-- The column at the right of the preview in Configuración > Apariencia (opts.column; the prototype's .lk-side). It stands
-- beside the preview when the width takes both (the preview's basis 440 px, or 600 px from the large text, plus the gap and
-- the column), and under it otherwise. LARGE_TEXT is the text offset from which the column goes under the preview (the
-- prototype's data-text 2 to 4: a text one step above the default).
local COLUMN = {
	WIDTH = 220,           -- .lk-side width
	GAP = 18,              -- the gap between the preview and the column
	PREVIEW_BASIS = 440,   -- .lk-mid .lk-pv flex basis
	PREVIEW_BASIS_LARGE = 600,
	LARGE_TEXT = 2,        -- uiFontOffset from which the preview takes the large basis and the column goes under it
	LABEL_H = 16,          -- .lk-sl line (13 px)
	LABEL_GAP = 6,         -- .lk-skins gap: between a label, its control and the next label or the name
	SHAPES_GAP = 14,       -- .lk-side gap: between the skins block, the name and the navigation
	NAME_H = 18,           -- .lk-skins .lk-cap line (14 px, left)
	SKETCH_W = 56,         -- the navigation sketch: a 56 x 38 window
	SKETCH_H = 38,
	THUMB_GAP = 6,         -- .lk-navs gap between the three navigation thumbnails
	THUMB_BORDER = 1,      -- .lk-nt border
	THUMB_PAD_TOP = 7,     -- .lk-nt padding-top
	THUMB_PAD_X = 3,       -- .lk-nt padding left and right
	THUMB_PAD_BOTTOM = 6,  -- .lk-nt padding-bottom
	THUMB_SKETCH_GAP = 5,  -- .lk-nt gap between the sketch and the name
	THUMB_LINE = 14,       -- the name's line (12 px)
	THUMB_LINES = 2,       -- a name takes two lines at most, centred
}

-- The preview: the window's parts in px (.lk-pv, .tb, .bd, .bx, .rw, .bt, .nv).
local PV = {
	EDGE_LEVEL = 20,      -- how far above the window its line is drawn: over the bars and their items
	TITLE_PAD = 14,       -- .tb padding-left
	TITLE_FALLBACK = 32,  -- the title bar's height when the skin has none
	LOGO = 18,            -- .lg
	LOGO_GAP = 8,         -- .tb gap between the logo and the title
	BODY_PAD_T = 12,      -- .bd padding-top (its sides take the skin's pad)
	BODY_GAP = 10,        -- .bd gap between the heading and the panel
	HEAD_LINE = 1.2,      -- .lk-pv h3 line-height
	ROW = 38,             -- .rw height
	ROW_PAD = 12,         -- .rw padding
	ROW_GAP = 10,         -- .rw gap
	ICON = 26,            -- the item icon box of a row
	PCT_W = 44,           -- .pc width
	PRICE_W = 92,         -- .pr width
	BUTTON_H = 26,        -- .bt height
	TABS_H = 36,          -- .nv.tabs height
	TABS_GAP = 22,        -- .nv.tabs gap
	SIDE_W = 136,         -- .nv.side width
	SIDE_PAD_T = 10,      -- .nv.side padding-top
	SIDE_PAD_X = 8,       -- .nv.side padding-left and right
	SIDE_ITEM_H = 28,     -- .nv.side span height
	SIDE_GAP = 3,         -- .nv.side gap
	SIDE_ITEM_PAD = 9,    -- .nv.side span padding-left
	SIDE_ICON = 14,       -- the icon of a side item
	SIDE_ICON_GAP = 8,    -- .nv span gap between the icon and the label
	RAIL_W = 46,          -- .nv.rail width
	RAIL_PAD_T = 10,      -- .nv.rail padding-top
	RAIL_GAP = 6,         -- .nv.rail gap
	RAIL_ITEM = 32,       -- .nv.rail span size
	RAIL_ICON = 16,       -- the icon of a rail item
}

-- The money of the sample rows, in copper.
local MONEY = { SILVER = 100, GOLD = 10000 }

-- The sample rows of the Buy list (welcome.js PV_ROWS): the item, its percentage and the tone of that percentage (a colour
-- token), its price in copper, its quality and its game icon (the texture name of the prototype's ITEMS).
local ROWS = {
	{ id = "tela", pct = 86, tone = "good", price = 99 * MONEY.SILVER, quality = 1, icon = "inv_fabric_purplefire_01" },
	{ id = "loto", pct = 97, tone = "good", price = 184 * MONEY.GOLD + 50 * MONEY.SILVER, quality = 2, icon = "inv_misc_herb_blacklotus" },
	{ id = "polvo", pct = 104, tone = "dim", price = 130 * MONEY.SILVER, quality = 1, icon = "inv_enchant_dustillusion" },
	{ id = "capa", pct = 131, tone = "bad", price = 16 * MONEY.GOLD, quality = 3, icon = "inv_misc_cape_17" },
}
-- The navigation items of the preview, in order (the first one is active), each with its text key and its icon.
local SAMPLES = {
	{ key = "look_sample_buy", icon = "cart" },
	{ key = "look_sample_sell", icon = "tag" },
	{ key = "look_sample_sniper", icon = "target" },
	{ key = "look_sample_mine", icon = "gavel" },
}
local ICON_DIR = "Interface\\Icons\\"
local NAVIGATIONS = { "tabs", "side", "rail" }

Agio.Strings.Register(NS, {
	look_skin_sobria = { es = "Sobria", en = "Sober" },
	look_skin_recta = { es = "Recta", en = "Square" },
	look_skin_redondeada = { es = "Redondeada", en = "Rounded" },
	look_var_noche = { es = "Noche cobre", en = "Copper night" },
	look_var_clasica = { es = "Clásica", en = "Classic" },
	look_var_bosque = { es = "Bosque", en = "Forest" },
	look_var_burdeos = { es = "Burdeos", en = "Burgundy" },
	look_var_oceano = { es = "Océano", en = "Ocean" },
	look_var_arena = { es = "Arena", en = "Sand" },
	look_var_obsidiana = { es = "Obsidiana", en = "Obsidian" },
	look_var_forja = { es = "Forja", en = "Forge" },
	look_var_acero = { es = "Acero", en = "Steel" },
	look_var_rubi = { es = "Rubí", en = "Ruby" },
	look_var_neon = { es = "Neón", en = "Neon" },
	look_var_ambar = { es = "Ámbar", en = "Amber" },
	look_var_jade = { es = "Jade", en = "Jade" },
	look_var_nordica = { es = "Nórdica", en = "Nordic" },
	look_var_medianoche = { es = "Medianoche", en = "Midnight" },
	look_var_ciruela = { es = "Ciruela", en = "Plum" },
	look_var_aurora = { es = "Aurora", en = "Aurora" },
	look_var_grafito = { es = "Grafito", en = "Graphite" },
	look_var_ayu = { es = "Oro viejo", en = "Old gold" },
	look_var_mirage = { es = "Trigo", en = "Wheat" },
	look_var_onedark = { es = "Pizarra", en = "Slate" },
	look_var_github = { es = "Abismo", en = "Abyss" },
	look_var_dimmed = { es = "Niebla", en = "Mist" },
	look_var_gruvbox = { es = "Mostaza", en = "Mustard" },
	look_var_dracula = { es = "Hechizo", en = "Spell" },
	look_var_tokyo = { es = "Índigo", en = "Indigo" },
	look_var_storm = { es = "Tempestad", en = "Tempest" },
	look_var_nightowl = { es = "Marea", en = "Tide" },
	look_var_material = { es = "Turquesa", en = "Turquoise" },
	look_var_frappe = { es = "Malva", en = "Mauve" },
	look_var_macchiato = { es = "Lavanda", en = "Lavender" },
	look_var_mocha = { es = "Violeta", en = "Violet" },
	look_var_nord = { es = "Glaciar", en = "Glacier" },
	look_acc_default = { es = "Acento por defecto", en = "Default accent" },
	look_acc_class = { es = "Color de clase", en = "Class colour" },
	look_column_shape = { es = "Forma", en = "Shape" },
	look_column_colour = { es = "Color", en = "Colour" },
	look_column_nav = { es = "Navegación de las ventanas", en = "Window navigation" },
	look_nav_tabs = { es = "Pestañas abajo", en = "Bottom tabs" },
	look_nav_side = { es = "Barra lateral", en = "Sidebar" },
	look_nav_rail = { es = "Barra de iconos", en = "Icon rail" },
	look_caption = { es = "%s · %s · %s · %s", en = "%s · %s · %s · %s" },
	look_preview_title = { es = "Casa de Subastas", en = "Auction House" },
	look_preview_section = { es = "Comprar", en = "Buy" },
	look_preview_button = { es = "Comprar", en = "Buy" },
	look_sample_buy = { es = "Comprar", en = "Buy" },
	look_sample_sell = { es = "Vender", en = "Sell" },
	look_sample_sniper = { es = "Sniper", en = "Sniper" },
	look_sample_mine = { es = "Mis Subastas", en = "My auctions" },
	look_item_tela = { es = "Tela rúnica", en = "Runecloth" },
	look_item_loto = { es = "Loto negro", en = "Black Lotus" },
	look_item_polvo = { es = "Polvo ilusorio", en = "Illusion Dust" },
	look_item_capa = { es = "Capa de seda de araña", en = "Spider Silk Cloak" },
})

--- The height of a navigation thumbnail: its sketch, the name under it and the padding.
---@return number
local function THUMB_HEIGHT()
	return 2 * COLUMN.THUMB_BORDER + COLUMN.THUMB_PAD_TOP + COLUMN.SKETCH_H + COLUMN.THUMB_SKETCH_GAP
		+ COLUMN.THUMB_LINE * COLUMN.THUMB_LINES + COLUMN.THUMB_PAD_BOTTOM
end

--- Paints a navigation card as the prototype's .lk-nt: the panel, with the accent edge and ring when it is the navigation on
--- screen, and its name in the text colour (bold) or dimmed.
---@param btn AgioThemeThumb
---@param active boolean
local function StyleThumb(btn, active)
	for _, part in ipairs(btn.parts) do
		Theme.Color(part.tex, part.token)
	end
	Theme.Paint(btn, "panel", { selected = active })
	Theme.Text.Apply(btn.label, active and "header" or "dim", ROW_TEXT)
end

local function Label(prefix, key)
	local full = prefix .. tostring(key)
	if Agio.Strings.Entry(NS, full) then
		return Agio.Strings.T(NS, full)
	end
	Agio.Log("warn", "theme", "look.label_missing", "A look choice has no label", { key = full })
	return tostring(key)
end

--- The look preference the picker writes: uiVariation (the colour). The accent and the navigation are rows of the
--- configuration.
---@return string[]
function LookPicker.Keys()
	return { PREF, NAV_PREF }
end

--- The display name of a skin, in the UI language.
---@param id string
---@return string
function LookPicker.SkinLabel(id)
	return Label("look_skin_", id)
end

--- The display name of a colour (one of the 33 looks, uiVariation), in the UI language. An imported skin has no text of its
--- own: its name is the one it was imported with (Skins.DisplayName).
---@param key string
---@return string
function LookPicker.VariationLabel(key)
	local entry = Agio.Strings.Entry(NS, "look_var_" .. tostring(key))
	local skins = Agio.Theme and Agio.Theme.Skins
	if not entry and skins and skins.DisplayName(key) then
		return skins.DisplayName(key)
	end
	return Label("look_var_", key)
end

--- The display name of an accent, in the UI language.
---@param key string
---@return string
function LookPicker.AccentLabel(key)
	return Label("look_acc_", key)
end

--- The display name of a navigation, in the UI language.
---@param id string
---@return string
function LookPicker.NavigationLabel(id)
	return Label("look_nav_", id)
end

--- The caption of the look on screen: the skin, the colour, the accent and the navigation (the QA window's line).
---@return string
function LookPicker.Caption()
	return Agio.Strings.T(NS, "look_caption", LookPicker.SkinLabel(Theme.Skin()), LookPicker.VariationLabel(Theme.Variation()),
		LookPicker.AccentLabel(Theme.AccentKey()), LookPicker.NavigationLabel(Theme.Navigation()))
end

--- The shell and the accent of a colour, from the variation's own data (never from the look on screen).
---@param id string
---@return table shell
---@return table accent
local function ColoursOf(id)
	local data = Agio.ThemeData or {}
	local colours = (data.variations and data.variations[id] and data.variations[id].colors) or {}
	local fallback = { r = 0.5, g = 0.5, b = 0.5, a = 1 }
	return colours.shell or fallback, colours.acc or fallback
end

--- The width of a text after its last SetText, or `fallback` while the client has no measure of it.
---@param fs FontString|nil
---@param fallback number
---@return number
local function TextWidth(fs, fallback)
	if fs and type(fs.GetStringWidth) == "function" then
		local w = fs:GetStringWidth()
		if type(w) == "number" and w > 0 then
			return math.ceil(w)
		end
	end
	return fallback
end

--- The colour code of an item quality, as the game writes the name of an item ("|cffrrggbb").
---@param quality number
---@return string
local function QualityCode(quality)
	local r, g, b = Theme.QualityColor(quality)
	return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

--- The size of the heading: the skin's `hfs` (the prototype's h3), in the base of Theme.Text.
---@return number
local function HeadingSize()
	local hfs = Theme.Num("hfs")
	return (hfs > 0 and hfs or 20) - 1
end

--- The height of the heading's line (line-height 1.2 of the prototype's h3).
---@return number
local function HeadingHeight()
	local hfs = Theme.Num("hfs")
	return math.ceil((hfs > 0 and hfs or 20) * PV.HEAD_LINE)
end

--- The title bar's height: the skin's `tbh`, as Theme.Shell reads it.
---@return number
local function TitleBarHeight()
	local tbh = Theme.Num("tbh")
	return tbh > 0 and tbh or PV.TITLE_FALLBACK
end

---@class AgioThemeDot: Button
---@field _id string
---@field _hover boolean|nil
---@field selectRing Texture
---@field gapRing Texture
---@field hoverRing Texture
---@field restRing Texture
---@field shell Texture
---@field accent Texture

---@class AgioThemeNavItem: Button
---@field label FontString
---@field icon Texture

---@class AgioThemeLookPreview: Frame
---@field bar Frame
---@field logo Frame
---@field title FontString
---@field nav table<string, Frame>
---@field navFill table<string, Texture[]> the fill of each bar: a rounded one, and flat ones over the corners inside the window
---@field navRule table<string, Texture> the line between each bar and the content
---@field edge Texture the line around the window, above its bars
---@field navItems table<string, AgioThemeNavItem[]>
---@field main Frame
---@field heading FontString
---@field panel Frame
---@field rows Frame[]
---@field selection Texture[]
---@field icons Frame[]
---@field names FontString[]
---@field pcts FontString[]
---@field prices FontString[]
---@field buttons AgioThemeButton[]

--- Builds the preview: a small auction window (the title bar with the logo, the navigation at its place, the heading and the
--- Buy list with its four rows). Its parts are painted by PaintPreview and placed by LayoutPreview. It takes no mouse.
---@param parent Frame
---@return AgioThemeLookPreview
local function NewPreview(parent)
	local pv = CreateFrame("Frame", nil, parent) ---@cast pv AgioThemeLookPreview
	pv.bar = CreateFrame("Frame", nil, pv)
	pv.logo = CreateFrame("Frame", nil, pv.bar)
	pv.title = Theme.Text.Create(pv.bar, "title", "text")
	Theme.Text.SetComposed(pv.title, function()
		local title = Agio.Strings.T(NS, "look_preview_title")
		if Theme.Enum("tt") == "upper" then
			return Theme.Text.Upper(title)
		end
		return title
	end)

	-- The navigation: three bars, one shown at a time. Each bar has its own items (the first one is the active one).
	pv.nav = {}
	pv.navFill = {}
	pv.navRule = {}
	pv.navItems = {}
	for _, bar in ipairs(NAVIGATIONS) do
		pv.nav[bar] = CreateFrame("Frame", nil, pv)
		pv.navFill[bar] = {}
		pv.navRule[bar] = pv.nav[bar]:CreateTexture(nil, "BORDER")
		for i = 1, 3 do
			pv.navFill[bar][i] = pv.nav[bar]:CreateTexture(nil, "BACKGROUND")
		end
		pv.navItems[bar] = {}
		for _, sample in ipairs(SAMPLES) do
			local item = CreateFrame("Button", nil, pv.nav[bar]) ---@cast item AgioThemeNavItem
			item:EnableMouse(false)
			if bar ~= "rail" then
				item.label = Theme.Text.Create(item, "dim", ROW_TEXT)
				item.label:SetJustifyH("LEFT")
				Theme.Text.SetComposed(item.label, function()
					return Agio.Strings.T(NS, sample.key)
				end)
			end
			if bar ~= "tabs" then
				item.icon = item:CreateTexture(nil, "ARTWORK")
				Theme.Icon(item.icon, sample.icon, "dim")
			end
			pv.navItems[bar][#pv.navItems[bar] + 1] = item
		end
	end

	-- The Buy list: the heading and the panel with its four rows.
	pv.main = CreateFrame("Frame", nil, pv)
	pv.heading = Theme.Text.Create(pv.main, "header", HeadingSize())
	Theme.Text.SetComposed(pv.heading, function()
		return Agio.Strings.T(NS, "look_preview_section")
	end)
	pv.panel = CreateFrame("Frame", nil, pv.main)
	pv.rows, pv.selection, pv.icons, pv.names, pv.pcts, pv.prices, pv.buttons = {}, {}, {}, {}, {}, {}, {}
	for i, sample in ipairs(ROWS) do
		local row = CreateFrame("Frame", nil, pv.panel)
		pv.rows[i] = row
		pv.selection[i] = row:CreateTexture(nil, "BACKGROUND")

		local box = CreateFrame("Frame", nil, row)
		local art = box:CreateTexture(nil, "ARTWORK")
		art:SetAllPoints(box)
		art:SetTexture(ICON_DIR .. sample.icon)
		Theme.PaintItemIcon(box, sample.quality, art)
		pv.icons[i] = box

		local name = Theme.Text.Create(row, "text", ROW_TEXT)
		name:SetJustifyH("LEFT")
		name:SetWordWrap(false)
		Theme.Text.SetComposed(name, function()
			return QualityCode(sample.quality) .. Agio.Strings.T(NS, "look_item_" .. sample.id) .. "|r"
		end)
		pv.names[i] = name

		local pct = Theme.Text.Create(row, sample.tone, ROW_TEXT)
		pct:SetJustifyH("RIGHT")
		pct:SetText(string.format("%d%%", sample.pct))
		pv.pcts[i] = pct

		local price = Theme.Text.Create(row, "text", ROW_TEXT)
		price:SetJustifyH("RIGHT")
		price:SetText(Agio.Money.FormatCompact(sample.price))
		pv.prices[i] = price

		local button = Theme.Button.Create(row, {
			height = PV.BUTTON_H,
			width = 0,
			variant = i == 2 and "primary" or "default",
		}) ---@cast button AgioThemeButton
		button:EnableMouse(false)
		Theme.Text.SetComposed(button._label, function()
			return Agio.Strings.T(NS, "look_preview_button")
		end)
		pv.buttons[i] = button
	end

	-- The bars reach the sides of the window, so its line is drawn again above them.
	local top = CreateFrame("Frame", nil, pv)
	top:SetAllPoints(pv)
	top:SetFrameLevel(pv:GetFrameLevel() + PV.EDGE_LEVEL)
	pv.edge = top:CreateTexture(nil, "OVERLAY")
	pv.edge:SetAllPoints(top)
	return pv
end

--- Fills a navigation bar with the side colour. The corners it shares with the window take the window's radius: a texture has
--- no clipping in the client, so the bar is a rounded fill with flat ones over its inner corners.
---@param pv AgioThemeLookPreview
---@param bar string
local function FillBar(pv, bar)
	local radius = Theme.Num("r")
	local frame, fill = pv.nav[bar], pv.navFill[bar]
	for _, tex in ipairs(fill) do
		tex:ClearAllPoints()
	end
	fill[1]:SetAllPoints(frame)
	Theme.Shape.Apply(fill[1], "fill", radius)
	fill[2]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	fill[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, radius)
	fill[3]:SetPoint("TOPLEFT", frame, "TOPLEFT", radius, 0)
	fill[3]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", bar == "tabs" and -radius or 0, 0)
	for i, tex in ipairs(fill) do
		if i > 1 then
			tex:SetColorTexture(1, 1, 1, 1)
		end
		Theme.Color(tex, "side")
	end
	local rule = pv.navRule[bar]
	rule:ClearAllPoints()
	rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	if bar == "tabs" then
		rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
		rule:SetHeight(SIZE.LINE)
	else
		rule:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		rule:SetWidth(SIZE.LINE)
	end
	rule:SetColorTexture(1, 1, 1, 1)
	Theme.Color(rule, "line")
end

--- Places the parts of the preview for the navigation `nav` in a window of `w` x `h`: the title bar, the bar of the navigation
--- at its place, the heading and the Buy list. The first item of each bar is the active one.
---@param pv AgioThemeLookPreview
---@param nav string
---@param w number
---@param h number
local function LayoutPreview(pv, nav, w, h)
	local pad = math.max(0, Theme.Num("pad"))
	local tbh = TitleBarHeight()
	local tabs = nav == "tabs"
	local left = nav == "side" and PV.SIDE_W or (nav == "rail" and PV.RAIL_W or 0)
	local bottom = tabs and PV.TABS_H or 0

	-- The title bar: the logo and the title, centred as one group, or at the left (the skin's `tla`).
	pv.bar:ClearAllPoints()
	pv.bar:SetPoint("TOPLEFT", pv, "TOPLEFT", 0, 0)
	pv.bar:SetPoint("TOPRIGHT", pv, "TOPRIGHT", 0, 0)
	pv.bar:SetHeight(tbh)
	pv.logo:ClearAllPoints()
	pv.logo:SetSize(PV.LOGO, PV.LOGO)
	pv.title:ClearAllPoints()
	if Theme.Enum("tla") == "left" then
		pv.logo:SetPoint("LEFT", pv.bar, "LEFT", PV.TITLE_PAD, 0)
		pv.title:SetPoint("LEFT", pv.logo, "RIGHT", PV.LOGO_GAP, 0)
		pv.title:SetJustifyH("LEFT")
	else
		pv.title:SetPoint("CENTER", pv.bar, "CENTER", (PV.LOGO + PV.LOGO_GAP) / 2, 0)
		pv.logo:SetPoint("RIGHT", pv.title, "LEFT", -PV.LOGO_GAP, 0)
		pv.title:SetJustifyH("CENTER")
	end

	-- The navigation: the tabs are a footer, the side bar and the icon bar stand at the left.
	for _, name in ipairs(NAVIGATIONS) do
		local bar = pv.nav[name]
		bar:ClearAllPoints()
		bar:SetShown(name == nav)
	end
	local navBar = pv.nav[nav]
	if tabs then
		navBar:SetPoint("BOTTOMLEFT", pv, "BOTTOMLEFT", 0, 0)
		navBar:SetPoint("BOTTOMRIGHT", pv, "BOTTOMRIGHT", 0, 0)
		navBar:SetHeight(PV.TABS_H)
	else
		navBar:SetPoint("TOPLEFT", pv, "TOPLEFT", 0, -tbh)
		navBar:SetPoint("BOTTOMLEFT", pv, "BOTTOMLEFT", 0, 0)
		navBar:SetWidth(left)
	end
	local cursor = pad
	for i, item in ipairs(pv.navItems[nav]) do
		item:ClearAllPoints()
		if tabs then
			local labelW = TextWidth(item.label, 40)
			item:SetSize(labelW, PV.TABS_H)
			item:SetPoint("TOPLEFT", navBar, "TOPLEFT", cursor, 0)
			item.label:ClearAllPoints()
			item.label:SetPoint("CENTER", item, "CENTER", 0, 0)
			cursor = cursor + labelW + PV.TABS_GAP
		elseif nav == "side" then
			item:SetSize(PV.SIDE_W - 2 * PV.SIDE_PAD_X, PV.SIDE_ITEM_H)
			item:SetPoint("TOPLEFT", navBar, "TOPLEFT", PV.SIDE_PAD_X,
				-(PV.SIDE_PAD_T + (i - 1) * (PV.SIDE_ITEM_H + PV.SIDE_GAP)))
			item.icon:ClearAllPoints()
			item.icon:SetSize(PV.SIDE_ICON, PV.SIDE_ICON)
			item.icon:SetPoint("LEFT", item, "LEFT", PV.SIDE_ITEM_PAD, 0)
			item.label:ClearAllPoints()
			item.label:SetPoint("LEFT", item, "LEFT", PV.SIDE_ITEM_PAD + PV.SIDE_ICON + PV.SIDE_ICON_GAP, 0)
		else
			local size = PV.RAIL_ITEM
			item:SetSize(size, size)
			item:SetPoint("TOPLEFT", navBar, "TOPLEFT", (PV.RAIL_W - size) / 2,
				-(PV.RAIL_PAD_T + (i - 1) * (size + PV.RAIL_GAP)))
			item.icon:ClearAllPoints()
			item.icon:SetSize(PV.RAIL_ICON, PV.RAIL_ICON)
			item.icon:SetPoint("CENTER", item, "CENTER", 0, 0)
		end
	end

	-- The content beside the navigation: the heading, then the panel of the four rows.
	pv.main:ClearAllPoints()
	pv.main:SetPoint("TOPLEFT", pv, "TOPLEFT", left, -tbh)
	pv.main:SetPoint("BOTTOMRIGHT", pv, "BOTTOMRIGHT", 0, bottom)
	local mainW = math.max(40, w - left)
	pv.heading:ClearAllPoints()
	pv.heading:SetPoint("TOPLEFT", pv.main, "TOPLEFT", pad, -PV.BODY_PAD_T)
	pv.heading:SetJustifyH("LEFT")
	pv.heading:SetWidth(math.max(20, mainW - 2 * pad))
	local panelTop = PV.BODY_PAD_T + HeadingHeight() + PV.BODY_GAP
	pv.panel:ClearAllPoints()
	pv.panel:SetPoint("TOPLEFT", pv.main, "TOPLEFT", pad, -panelTop)
	pv.panel:SetPoint("TOPRIGHT", pv.main, "TOPRIGHT", -pad, -panelTop)
	pv.panel:SetHeight(#ROWS * PV.ROW + 2 * SIZE.LINE)
	local innerW = math.max(20, mainW - 2 * pad - 2 * SIZE.LINE)
	for i = 1, #ROWS do
		local row = pv.rows[i]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", pv.panel, "TOPLEFT", SIZE.LINE, -(SIZE.LINE + (i - 1) * PV.ROW))
		row:SetSize(innerW, PV.ROW)
		pv.selection[i]:SetAllPoints(row)
		-- Left to right: the icon and the name; right to left: the button, the price and the percentage.
		local box = pv.icons[i]
		box:ClearAllPoints()
		box:SetSize(PV.ICON, PV.ICON)
		box:SetPoint("LEFT", row, "LEFT", PV.ROW_PAD, 0)
		local button = pv.buttons[i]
		button:ClearAllPoints()
		button:SetPoint("RIGHT", row, "RIGHT", -PV.ROW_PAD, 0)
		button:Fit()
		local price = pv.prices[i]
		price:ClearAllPoints()
		price:SetSize(PV.PRICE_W, PV.ROW)
		price:SetPoint("RIGHT", button, "LEFT", -PV.ROW_GAP, 0)
		local pct = pv.pcts[i]
		pct:ClearAllPoints()
		pct:SetSize(PV.PCT_W, PV.ROW)
		pct:SetPoint("RIGHT", price, "LEFT", -PV.ROW_GAP, 0)
		local name = pv.names[i]
		name:ClearAllPoints()
		name:SetPoint("LEFT", box, "RIGHT", PV.ROW_GAP, 0)
		name:SetPoint("RIGHT", pct, "LEFT", -PV.ROW_GAP, 0)
	end
end

--- Paints the preview with the colour on screen. Every part takes its tokens from Theme.Get, so a preview under
--- Theme.WithColour paints that colour, and nothing outside the preview is touched.
---@param pv AgioThemeLookPreview
local function PaintPreview(pv)
	-- The preview is a sample, not a window: it stays opaque whatever the window transparency says.
	Theme.Paint(pv, "window", { opaque = true })
	Theme.Paint(pv.bar, "titlebar")
	Theme.Paint(pv.logo, "logo")
	Theme.Text.Apply(pv.title, "title", "text")
	Theme.Shape.Apply(pv.edge, "ring", Theme.Num("r"))
	Theme.Color(pv.edge, "line")
	for _, bar in ipairs(NAVIGATIONS) do
		FillBar(pv, bar)
		for i, item in ipairs(pv.navItems[bar]) do
			local active = i == 1
			local token = active and "acc" or "dim"
			if bar == "tabs" then
				Theme.Paint(item, "tab", { active = active })
				Theme.Text.Apply(item.label, active and "accent" or "dim", ROW_TEXT)
			elseif bar == "side" then
				Theme.Paint(item, "nav.item", { active = active })
				Theme.Text.Apply(item.label, active and "accent" or "dim", ROW_TEXT)
				Theme.Icon(item.icon, SAMPLES[i].icon, token)
			else
				Theme.Paint(item, "nav.item", { active = active, rail = true })
				Theme.Icon(item.icon, SAMPLES[i].icon, token)
			end
		end
	end
	Theme.Text.Apply(pv.heading, "header", HeadingSize())
	Theme.Paint(pv.panel, "panel")
	for i, row in ipairs(pv.rows) do
		Theme.Paint(row, "table.row", { even = i % 2 == 0 })
		Theme.Selection(pv.selection[i], i == 2 and 1 or 0)
		Theme.PaintItemIcon(pv.icons[i], ROWS[i].quality)
		Theme.Text.Apply(pv.names[i], "text", ROW_TEXT)
		Theme.Text.Apply(pv.pcts[i], ROWS[i].tone, ROW_TEXT)
		Theme.Text.Apply(pv.prices[i], "text", ROW_TEXT)
		pv.buttons[i]:Restyle()
	end
end

---@class AgioThemeThumb: Button
---@field parts { tex: Texture, token: string }[] the bars and lines of the sketch, with the colour token of each
---@field ring Texture the ring of the navigation on screen
---@field sketch Frame the 56 x 38 window sketch
---@field label FontString the name of the navigation

--- One navigation thumbnail of the column (the prototype's .lk-nt): a 56 x 38 window sketch with its menu in the accent, and
--- its name under it. The sketch is an opaque window, so it takes the colours of the skin on screen. The ring marks the
--- navigation on screen (Refresh shows it); a click chooses the navigation.
---@param parent Frame
---@param nav string
---@param choose fun(nav: string)
---@return AgioThemeThumb
local function NewThumb(parent, nav, choose)
	local btn = CreateFrame("Button", nil, parent) ---@cast btn AgioThemeThumb
	btn.sketch = CreateFrame("Frame", nil, btn)
	btn.sketch:SetSize(COLUMN.SKETCH_W, COLUMN.SKETCH_H)
	btn.sketch:SetPoint("TOP", btn, "TOP", 0, -(COLUMN.THUMB_BORDER + COLUMN.THUMB_PAD_TOP))
	Theme.Paint(btn.sketch, "window", { opaque = true })
	btn.parts = {}
	-- One bar or line of the sketch: a texture of the token colour, at (x, y) of the sketch.
	local function Part(layer, token, x, y, w, h)
		local tex = btn.sketch:CreateTexture(nil, layer)
		tex:SetPoint("TOPLEFT", btn.sketch, "TOPLEFT", x, -y)
		tex:SetSize(w, h)
		tex:SetColorTexture(1, 1, 1, 1)
		btn.parts[#btn.parts + 1] = { tex = tex, token = token } -- painted by StyleThumb, on every refresh of the picker
	end
	local function Lines(x, widths, ys)
		for i, w in ipairs(widths) do
			Part("ARTWORK", "dim", x, ys[i], w, 2)
		end
	end
	if nav == "side" then
		Part("ARTWORK", "acc", 0, 0, 17, COLUMN.SKETCH_H)
		Lines(23, { 22, 26, 18 }, { 8, 14, 20 })
	elseif nav == "rail" then
		Part("ARTWORK", "acc", 0, 0, 8, COLUMN.SKETCH_H)
		for _, y in ipairs({ 7, 15, 23 }) do
			Part("OVERLAY", "on", 2, y, 3, 3)
		end
		Lines(14, { 30, 26, 22 }, { 8, 14, 20 })
	else
		Part("ARTWORK", "acc", 0, COLUMN.SKETCH_H - 8, COLUMN.SKETCH_W, 8)
		Lines(6, { 34, 44, 28 }, { 7, 13, 19 })
	end
	btn.label = Theme.Text.Create(btn, "dim", ROW_TEXT)
	btn.label:SetJustifyH("CENTER")
	btn.label:SetJustifyV("TOP")
	btn.label:SetWordWrap(true)
	local inset = COLUMN.THUMB_BORDER + COLUMN.THUMB_PAD_X
	local top = COLUMN.THUMB_BORDER + COLUMN.THUMB_PAD_TOP + COLUMN.SKETCH_H + COLUMN.THUMB_SKETCH_GAP
	btn.label:SetPoint("TOPLEFT", btn, "TOPLEFT", inset, -top)
	btn.label:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -inset, -top)
	btn.label:SetHeight(COLUMN.THUMB_LINE * COLUMN.THUMB_LINES)
	Theme.Text.SetComposed(btn.label, function()
		return LookPicker.NavigationLabel(nav)
	end)
	btn:SetScript("OnClick", function()
		choose(nav)
	end)
	StyleThumb(btn, false)
	return btn
end

--- Builds the picker. `opts.onSelect(key, value)` is required: it is called with "uiVariation" and the colour the player clicked.
--- `opts.width` is the width of the whole picker (default 620). When the frame is stretched by its anchors (the configuration
--- page), the picker follows its real width through OnSizeChanged. `opts.onResize(height)` is called when its height changes.
--- `opts.endRow(parent)` (the prototype's `end`) builds a control for the skins' line, at its right edge: the skins go to the
--- left. It returns the frame (SEG_H high) and, optionally, a function that refreshes it with the picker. `opts.column` puts the
--- shapes, the colours and the navigation thumbnails in a column at the right of the preview (or under it when narrow).
--- `opts.imported` adds the player's imported skins of the shape after the installed colours (Configuración); without it the
--- picker shows the installed colours only (Bienvenida).
---@param parent Frame
---@param opts table { onSelect = fun(key: string, value: string), width = number|nil, onResize = fun(height: number)|nil, endRow = fun(parent: Frame): Frame|nil, column = boolean|nil, imported = boolean|nil }
---@return Frame
function LookPicker.Create(parent, opts)
	assert(type(opts) == "table" and type(opts.onSelect) == "function", "LookPicker.Create needs opts.onSelect")
	local onSelect = opts.onSelect
	local onResize = opts.onResize
	local width = opts.width or SIZE.DEFAULT_WIDTH
	-- opts.column: the shapes, the colours and the navigation stand in a column at the right of the preview (Configuración >
	-- Apariencia). Without it (Bienvenida) the picker keeps its layout: the dots, the name and the skins under the preview.
	local column = opts.column == true
	local dims = column and DOTS.column or DOTS.welcome
	local data = Agio.ThemeData or {}
	local skinOrder = data.skinOrder or {}
	local colourOrder = data.order or {}

	-- The picker: its preview, its dots by colour, its name and its segmented control of skins.
	---@class AgioThemeLookPicker: Frame
	---@field preview AgioThemeLookPreview
	---@field variations table<string, AgioThemeDot>
	---@field name FontString
	---@field skins table|nil the segmented control of the skins
	---@field navs table<string, AgioThemeThumb> the navigation thumbnails of the column (hidden without it)
	---@field Refresh fun(self: AgioThemeLookPicker)
	local f = CreateFrame("Frame", nil, parent) ---@cast f AgioThemeLookPicker
	f:SetWidth(width)
	local laidOutWidth = width
	local layingOut = false
	-- The colour a dot points at (its preview is shown under Theme.WithColour), or nil while the pointer is on no dot.
	local hovered = nil

	local pv = NewPreview(f)
	f.preview = pv
	f.variations = {}

	local function Choose(colour)
		Agio.Log("info", "theme", "look.select", "Look colour picked", { key = PREF, value = colour })
		onSelect(PREF, colour)
	end

	-- A skin sends the last colour it had in the session (Theme.LastColour: its reference the first time). The skin on screen
	-- sends nothing.
	local function ChooseSkin(skin)
		if skin == Theme.Skin() then
			return
		end
		local colour = Theme.LastColour(skin)
		if colour then
			Choose(colour)
		end
	end

	-- A navigation thumbnail sends its navigation; the one on screen sends nothing.
	local function ChooseNavigation(nav)
		if nav == Theme.Navigation() then
			return
		end
		Agio.Log("info", "theme", "look.navigation", "Look navigation picked", { value = nav })
		onSelect(NAV_PREF, nav)
	end

	local function NameRender()
		return LookPicker.VariationLabel(hovered or Theme.Variation())
	end

	-- Paints the preview with the colour the pointer is on (or with the colour on screen) and writes the name of that colour.
	-- Nothing else changes: the preference is not written and no other window is repainted.
	local function ShowPreview()
		local colour = hovered
		if colour and colour ~= Theme.Variation() then
			Theme.WithColour(colour, function()
				PaintPreview(pv)
			end)
		else
			PaintPreview(pv)
		end
		Theme.Text.SetComposed(f.name, NameRender)
	end

	-- The rings of one dot: the selected one has its gap and its text ring; a dot under the pointer has the dim ring; the
	-- others the light ring at rest. The shell and the accent are the colour's own (set once when the dot is built).
	local function RestyleDot(btn)
		local selected = btn._id == Theme.Variation()
		btn.selectRing:SetShown(selected)
		btn.gapRing:SetShown(selected)
		btn.hoverRing:SetShown(not selected and btn._hover == true)
		btn.restRing:SetShown(not selected and btn._hover ~= true)
		Theme.Color(btn.selectRing, "text")
		Theme.Color(btn.hoverRing, "dim")
	end

	-- The thin divider between the installed colours and the imported skins (the prototype's .lk-bar).
	f.divider = f:CreateTexture(nil, "ARTWORK")
	f.divider:SetColorTexture(1, 1, 1, 1)
	Theme.Color(f.divider, "line")
	f.divider:Hide()

	-- The name of the colour, centred under the dots (left in the column).
	f.name = Theme.Text.Create(f, "header", SIZE.NAME_TEXT)
	f.name:SetJustifyH("CENTER")
	f.name:SetWordWrap(false)

	-- The colours of a dot are read from its colour each time it is shown: an imported skin's id can come back with other colours
	-- (a skin deleted, then another imported under the same id), and a dot keeps no colour of its own.
	local function PaintDot(btn)
		local shell, accent = ColoursOf(btn._id)
		btn.shell:SetVertexColor(shell.r, shell.g, shell.b, shell.a or 1)
		btn.gapRing:SetVertexColor(shell.r, shell.g, shell.b, shell.a or 1)
		btn.accent:SetVertexColor(accent.r, accent.g, accent.b, accent.a or 1)
	end

	-- One round dot per colour (as .lk-dot): the shell disc, the accent disc inside it, and the rings. The rings sit under the
	-- shell, in the order of their size, so the largest is drawn first. The dots of the data are made here; an imported skin's
	-- dot is made when the layout first shows it (EnsureDot).
	local function NewDot(id)
		local btn = CreateFrame("Button", nil, f) ---@cast btn AgioThemeDot
		btn:SetSize(dims.size, dims.size)
		btn._id = id
		btn.selectRing = Agio.Kit.CreateRoundDot(btn, dims.size + 10, "BACKGROUND")
		btn.gapRing = Agio.Kit.CreateRoundDot(btn, dims.size + 6, "BACKGROUND")
		btn.hoverRing = Agio.Kit.CreateRoundDot(btn, dims.size + 4, "BACKGROUND")
		btn.restRing = Agio.Kit.CreateRoundDot(btn, dims.size + 2, "BACKGROUND")
		btn.shell = Agio.Kit.CreateRoundDot(btn, dims.size, "ARTWORK")
		btn.accent = Agio.Kit.CreateRoundDot(btn, dims.size - 2 * dims.border, "OVERLAY")
		local rings = { btn.selectRing, btn.gapRing, btn.hoverRing, btn.restRing, btn.shell, btn.accent }
		for _, tex in ipairs(rings) do
			tex:SetPoint("CENTER", btn, "CENTER", 0, 0)
		end
		PaintDot(btn)
		btn.restRing:SetVertexColor(1, 1, 1, SIZE.REST_RING_ALPHA)
		btn:SetScript("OnClick", function()
			Choose(id)
		end)
		btn:SetScript("OnEnter", function(self)
			self._hover = true
			hovered = id
			RestyleDot(self)
			ShowPreview()
		end)
		btn:SetScript("OnLeave", function(self)
			self._hover = false
			hovered = nil
			RestyleDot(self)
			ShowPreview()
		end)
		return btn
	end

	local function EnsureDot(id)
		if not f.variations[id] then
			f.variations[id] = NewDot(id)
		end
		PaintDot(f.variations[id])
		return f.variations[id]
	end
	for _, id in ipairs(colourOrder) do
		EnsureDot(id)
	end

	-- The skins: a segmented control, one option per skin in the order of the data (under the name, or in the column's first row).
	local options = {}
	for i, skin in ipairs(skinOrder) do
		options[i] = { key = skin, label = LookPicker.SkinLabel(skin) }
	end
	local seg = Agio.Kit.CreateSegmented(f, {
		options = options,
		height = SIZE.SEG_H,
		activeKey = Theme.Skin(),
		onSelect = function(skin)
			ChooseSkin(skin)
		end,
	})
	f.skins = seg
	-- The control at the right of the skins' line (opts.endRow), and its refresh (Bienvenida's transparency).
	local endFrame, endRefresh = nil, nil
	if seg and not column and type(opts.endRow) == "function" then
		endFrame, endRefresh = opts.endRow(f)
		endFrame:SetHeight(SIZE.SEG_H)
	end
	if seg then
		for _, entry in ipairs(seg.buttons) do
			local skin = entry.key
			Theme.Text.SetComposed(entry.button._label, function()
				return LookPicker.SkinLabel(skin)
			end)
		end
	end

	-- The column's labels (the prototype's .lk-sl) and its navigation thumbnails. Without the column they stay hidden.
	local shapeLabel = Theme.Text.Create(f, "dim", ROW_TEXT + 1)
	Theme.Text.SetComposed(shapeLabel, function()
		return Agio.Strings.T(NS, "look_column_shape")
	end)
	local colourLabel = Theme.Text.Create(f, "dim", ROW_TEXT + 1)
	Theme.Text.SetComposed(colourLabel, function()
		return Agio.Strings.T(NS, "look_column_colour")
	end)
	local navLabel = Theme.Text.Create(f, "dim", ROW_TEXT + 1)
	Theme.Text.SetComposed(navLabel, function()
		return Agio.Strings.T(NS, "look_column_nav")
	end)
	f.navs = {}
	for _, nav in ipairs(NAVIGATIONS) do
		f.navs[nav] = NewThumb(f, nav, ChooseNavigation)
	end
	if not column then
		shapeLabel:Hide()
		colourLabel:Hide()
		navLabel:Hide()
		for _, thumb in pairs(f.navs) do
			thumb:Hide()
		end
	end

	--- Places the dots of the skin on screen from (x0, y) in the width w: the installed colours, then (opts.imported) a thin divider
	--- and the imported skins, in one flow of rows as the prototype's flex wrap. Left-aligned in the column, centred under the
	--- preview otherwise. Returns the y after the dots.
	---@param x0 number
	---@param y number
	---@param w number
	---@param left boolean
	---@return number
	local function LayoutDots(x0, y, w, left)
		local first, imported = Theme.Skins.Shown(Theme.Skin(), opts.imported == true, Theme.Variation())
		local items = {}
		for _, id in ipairs(first) do
			items[#items + 1] = { id = id, width = dims.size }
		end
		if #imported > 0 then
			if #first > 0 then
				items[#items + 1] = { divider = true, width = DIVIDER_W }
			end
			for _, id in ipairs(imported) do
				items[#items + 1] = { id = id, width = dims.size }
			end
		end
		-- An item goes on the current row while it fits the width, with the gap before it.
		local rows, current, used = {}, {}, 0
		for _, item in ipairs(items) do
			if #current > 0 and used + dims.gap + item.width > w then
				rows[#rows + 1] = current
				current, used = {}, 0
			end
			if #current > 0 then
				used = used + dims.gap
			end
			current[#current + 1] = item
			used = used + item.width
		end
		if #current > 0 then
			rows[#rows + 1] = current
		end

		local shownSet = {}
		local dividerShown = false
		for r, row in ipairs(rows) do
			local rowW = 0
			for i, item in ipairs(row) do
				rowW = rowW + item.width + (i > 1 and dims.gap or 0)
			end
			local x = left and x0 or (x0 + (w - rowW) / 2)
			local rowY = y + (r - 1) * (dims.size + dims.gap)
			for _, item in ipairs(row) do
				if item.divider then
					f.divider:ClearAllPoints()
					f.divider:SetPoint("TOPLEFT", f, "TOPLEFT", math.floor(x + 0.5), -rowY)
					f.divider:SetSize(DIVIDER_W, dims.size)
					f.divider:Show()
					dividerShown = true
				else
					local btn = EnsureDot(item.id)
					shownSet[item.id] = true
					btn:ClearAllPoints()
					btn:SetPoint("TOPLEFT", f, "TOPLEFT", math.floor(x + 0.5), -rowY)
					btn:Show()
				end
				x = x + item.width + dims.gap
			end
		end
		if not dividerShown then
			f.divider:Hide()
		end
		for id, btn in pairs(f.variations) do
			if not shownSet[id] then
				btn:Hide()
			end
		end
		if #rows > 0 then
			y = y + #rows * dims.size + (#rows - 1) * dims.gap
		end
		return y
	end

	--- Places the column (the shapes, the colours with their name, the navigation thumbnails) from (x0, y) in the width w.
	--- `beside` is true when the column stands at the right of the preview (left-aligned). Returns the height it takes.
	---@param x0 number
	---@param y0 number
	---@param w number
	---@param beside boolean
	---@return number
	local function LayoutColumn(x0, y0, w, beside)
		local y = y0
		shapeLabel:ClearAllPoints()
		shapeLabel:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y)
		shapeLabel:SetJustifyH(beside and "LEFT" or "CENTER")
		shapeLabel:SetWidth(w)
		y = y + COLUMN.LABEL_H + COLUMN.LABEL_GAP
		if seg then
			seg.frame:ClearAllPoints()
			if beside then
				seg.frame:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y)
			else
				seg.frame:SetPoint("TOP", f, "TOP", 0, -y)
			end
			y = y + SIZE.SEG_H + COLUMN.LABEL_GAP
		end
		colourLabel:ClearAllPoints()
		colourLabel:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y)
		colourLabel:SetJustifyH(beside and "LEFT" or "CENTER")
		colourLabel:SetWidth(w)
		y = y + COLUMN.LABEL_H + COLUMN.LABEL_GAP
		y = LayoutDots(x0, y, w, beside)
		y = y + COLUMN.LABEL_GAP
		f.name:ClearAllPoints()
		f.name:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y)
		f.name:SetWidth(w)
		f.name:SetHeight(COLUMN.NAME_H)
		f.name:SetJustifyH(beside and "LEFT" or "CENTER")
		y = y + COLUMN.NAME_H + COLUMN.SHAPES_GAP
		navLabel:ClearAllPoints()
		navLabel:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y)
		navLabel:SetJustifyH(beside and "LEFT" or "CENTER")
		navLabel:SetWidth(w)
		y = y + COLUMN.LABEL_H + COLUMN.LABEL_GAP
		local tw = math.floor((w - 2 * COLUMN.THUMB_GAP) / 3)
		local th = THUMB_HEIGHT()
		for i, nav in ipairs(NAVIGATIONS) do
			local thumb = f.navs[nav]
			thumb:ClearAllPoints()
			thumb:SetSize(tw, th)
			thumb:SetPoint("TOPLEFT", f, "TOPLEFT", math.floor(x0 + (i - 1) * (tw + COLUMN.THUMB_GAP)), -y)
		end
		y = y + th
		return y - y0
	end

	--- Lays the picker out for the width `w` and the skin on screen: the preview, the dots of the skin in centred rows, the name
	--- and the skins (or, with the column, the column beside the preview or under it). The height it takes is reported to
	--- onResize when it changes.
	---@param w number|nil
	local function Layout(w)
		if layingOut then
			return
		end
		layingOut = true
		local fw = w or (f.GetWidth and f:GetWidth()) or 0
		if type(fw) ~= "number" or fw < 1 then
			fw = laidOutWidth
		end
		fw = math.max(fw, dims.size * 4)
		laidOutWidth = fw

		if column then
			-- The column beside the preview when the width takes both (the prototype's flex wrap); under it otherwise.
			local large = (Agio.Config.Get("uiFontOffset") or 1) >= COLUMN.LARGE_TEXT
			local basis = large and COLUMN.PREVIEW_BASIS_LARGE or COLUMN.PREVIEW_BASIS
			local beside = fw >= basis + COLUMN.GAP + COLUMN.WIDTH
			local pvW = beside and (fw - COLUMN.WIDTH - COLUMN.GAP) or fw
			pv:ClearAllPoints()
			pv:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
			pv:SetSize(pvW, SIZE.PREVIEW_H)
			LayoutPreview(pv, Theme.Navigation(), pvW, SIZE.PREVIEW_H)
			local height
			if beside then
				-- The column stands in the middle of the preview's height (the prototype's .lk-mid centres it).
				local colH = LayoutColumn(pvW + COLUMN.GAP, 0, COLUMN.WIDTH, true)
				if colH < SIZE.PREVIEW_H then
					colH = LayoutColumn(pvW + COLUMN.GAP, math.floor((SIZE.PREVIEW_H - colH) / 2), COLUMN.WIDTH, true)
				end
				height = math.max(SIZE.PREVIEW_H, colH)
			else
				local colH = LayoutColumn(0, SIZE.PREVIEW_H + SIZE.BLOCK_GAP, fw, false)
				height = SIZE.PREVIEW_H + SIZE.BLOCK_GAP + colH
			end
			layingOut = false
			f:SetHeight(height)
			if onResize then
				onResize(height)
			end
			return
		end

		pv:ClearAllPoints()
		pv:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
		pv:SetSize(fw, SIZE.PREVIEW_H)
		LayoutPreview(pv, Theme.Navigation(), fw, SIZE.PREVIEW_H)

		-- The dots of the skin on screen, in as many centred rows as the width takes.
		local y = SIZE.PREVIEW_H + SIZE.BLOCK_GAP
		y = LayoutDots(0, y, fw, false)
		y = y + SIZE.BLOCK_GAP

		f.name:ClearAllPoints()
		f.name:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -y)
		f.name:SetWidth(fw)
		f.name:SetHeight(SIZE.NAME_H)
		y = y + SIZE.NAME_H + SIZE.BLOCK_GAP

		if seg then
			seg.frame:ClearAllPoints()
			if endFrame then
				-- The skins at the left, the end control at the right, on one line (the prototype's .lk-end).
				seg.frame:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -y)
				endFrame:ClearAllPoints()
				endFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -y)
			else
				seg.frame:SetPoint("TOP", f, "TOP", 0, -y)
			end
			y = y + SIZE.SEG_H + 2
		end

		layingOut = false
		f:SetHeight(y)
		if onResize then
			onResize(y)
		end
	end

	--- Clears the pointer's colour, lays the picker out and repaints it with the look on screen (the dots, the skins, the name,
	--- the navigation thumbnails and the preview).
	function f:Refresh()
		hovered = nil
		Layout()
		for _, btn in pairs(f.variations) do
			RestyleDot(btn)
		end
		if seg then
			seg:SetSelected(Theme.Skin(), true)
			seg.Layout() -- the chosen option is bold: every width is measured again
		end
		for nav, thumb in pairs(f.navs) do
			StyleThumb(thumb, nav == Theme.Navigation())
		end
		if endRefresh then
			endRefresh()
		end
		ShowPreview()
	end

	f:SetScript("OnSizeChanged", function(_, w)
		if type(w) == "number" and w > 1 and math.abs(w - laidOutWidth) > 0.5 then
			Theme.Window.Resized(f, "lookpicker.layout", function()
				local curW = f:GetWidth()
				if type(curW) == "number" and curW > 1 and math.abs(curW - laidOutWidth) > 0.5 then
					Layout(curW)
					ShowPreview()
				end
			end)
		end
	end)
	Theme.OnChange(function()
		f:Refresh()
	end)
	if Theme.Text and Theme.Text.OnFontsChanged then
		Theme.Text.OnFontsChanged(function()
			f:Refresh()
		end)
	end
	f:Refresh()
	return f
end

return LookPicker
