-- Icon registry of Agio.Theme (SPEC §6, #45). Every UI glyph is one of the prototype's icons (IconsData.lua, generated from
-- design/prototype/app.js: 64 px white PNGs, tinted with a token). The names the windows use are aliases of those icons.
-- Content textures (the Agio logo, the minimap "A", the welcome's mark) are not glyphs and keep
-- their own files. An unknown name is a logged warn and draws the `dot` icon (D15).
local Agio = _G.Agio or {}
_G.Agio = Agio

local Theme = Agio.Theme or {}
Agio.Theme = Theme

local Icons = {}
Theme.Icons = Icons

local MEDIA = "Interface\\AddOns\\Agio\\Media\\"

if type(Agio.ThemeIcons) ~= "table" then
	Agio.Log("error", "theme", "icons.data_missing", "IconsData.lua did not load: every icon draws the fallback")
end
local data = Agio.ThemeIcons or {}

-- Window names -> prototype icon names.
local ALIASES = {
	close = "x",
	blocked = "eyeoff",
	person_blocked = "eyeoff",
	favorite = "ribbon_fill",
	favorite_off = "ribbon",
	lists = "list",
	list_edit = "edit",
	list_import = "download",
	list_export = "upload",
	sort_arrow = "down",
	farm_play = "play",
	farm_pause = "pause",
	farm_reset = "refresh",
	farm_expand = "expand",
	farm_collapse = "compact",
	ah = "gavel",
	accounting = "chart",
	mail = "mail",
	professions = "hammer",
	farm = "leaf",
	deals = "swap",
	history = "clock",
	tooltips = "info",
	config = "gear",
	finder = "search",
	module_ah = "gavel",
	module_mail = "mail",
	module_tooltips = "info",
	module_prof = "hammer",
	module_farm = "leaf",
	module_accounting = "chart",
	module_history = "clock",
	module_deals = "swap",
	welcome_prices = "coin",
	menu_auction = "gavel",
	menu_accounting = "chart",
	menu_deals = "swap",
	menu_farm = "leaf",
	menu_professions = "hammer",
	menu_mail = "mail",
	menu_settings = "gear",
	menu_search = "search",
}

-- Content textures: the brand marks, drawn as they are.
local CONTENT = {
	agio = MEDIA .. "agio.png",
	minimap = MEDIA .. "minimap.png",
	-- The minimap button's mark: white, tinted with the skin's accent (token acc, drawn by Icons.Bind). Its own file: the
	-- portraits and the Agio skin logo keep minimap.png.
	minimap_mark = MEDIA .. "minimap_mark.png",
	agio_mark = MEDIA .. "agio_mark.png",
	portrait_auction = MEDIA .. "minimap.png",
	portrait_mail = MEDIA .. "minimap.png",
	portrait_accounting = MEDIA .. "minimap.png",
	chart_line = MEDIA .. "line_soft.png",
	chevron_right = MEDIA .. "chevron_right.png",
}

-- The alpha of an icon's "off" state, by icon name. The favorite needs none: its off state is another icon, favorite_off.
local OFF_ALPHA = {}

local MAP = {}
for k, v in pairs(data) do
	MAP[k] = v
end
for alias, target in pairs(ALIASES) do
	if MAP[target] then
		MAP[alias] = MAP[target]
	else
		Agio.Log("error", "theme", "icons.alias_missing", "Icon alias points to no icon", { alias = alias, target = target })
	end
end
for name, path in pairs(CONTENT) do
	MAP[name] = path
end

--- Path table of every icon name (Agio.Kit.Icons reads it).
Icons.Textures = MAP

---@param name string|nil
---@return string|nil
function Icons.Get(name)
	if type(name) == "string" then
		return MAP[name]
	end
	return nil
end

--- True when `name` is a known icon.
---@param name string|nil
---@return boolean
function Icons.Has(name)
	return type(name) == "string" and MAP[name] ~= nil
end

local warned = {}

--- The path of `name`; an unknown name logs one warn and gives the `dot` icon.
---@param name string|nil
---@return string
function Icons.Path(name)
	if type(name) == "string" and MAP[name] then
		return MAP[name]
	end
	local key = tostring(name)
	if not warned[key] then
		warned[key] = true
		Agio.Log("warn", "theme", "unknown_icon", "Unknown icon name", { icon = key })
	end
	return MAP.dot or (MEDIA .. "agio_mark.png")
end

--- Draws the icon `name` on `tex`. `opts.off` draws its off state (lower alpha). Returns true for a known icon.
---@param tex table|nil
---@param name string|nil a nil or unknown name draws the fallback icon (Icons.Path)
---@param opts table|nil { off = boolean }
---@return boolean
function Icons.Apply(tex, name, opts)
	if not tex or not tex.SetTexture then
		return false
	end
	local known = Icons.Has(name)
	tex:SetTexture(Icons.Path(name))
	if tex.SetTexCoord then
		tex:SetTexCoord(0, 1, 0, 1)
	end
	local offAlpha = OFF_ALPHA[name]
	if offAlpha and tex.SetAlpha then
		local off = type(opts) == "table" and opts.off == true
		tex:SetAlpha(off and offAlpha or 1)
	end
	return known
end

--- Draws `name` on `tex`, tinted with the colour `token` when given.
---@param tex table|nil
---@param name string|nil
---@param token string|nil
function Theme.Icon(tex, name, token)
	if not tex or not tex.SetTexture then
		return
	end
	Icons.Apply(tex, name)
	if token and tex.SetVertexColor then
		local r, g, b, a = Theme.Get(token)
		tex:SetVertexColor(r, g, b, a)
	end
end

--- Draws the favorite mark (the ribbon) and keeps it: filled in the accent for a favorite, a dim outline otherwise.
---@param tex table|nil
---@param isFav boolean
function Icons.BindFavorite(tex, isFav)
	Icons.Bind(tex, isFav and "favorite" or "favorite_off", isFav and "acc" or "dim")
end

-- Colours the glyph with `tint` and keeps its alpha (in the client SetVertexColor also writes the alpha of the texture).
local function Tint(tex, tint)
	if tint and tex.SetVertexColor then
		local r, g, b = Theme.Get(tint)
		local alpha = tex.GetAlpha and tex:GetAlpha()
		tex:SetVertexColor(r, g, b, type(alpha) == "number" and alpha or 1)
	end
end

-- Textures kept by Bind: texture -> { name, opts, token, tint }, redrawn after every theme change (weak keys).
local bound = setmetatable({}, { __mode = "k" })
local subscribed = false

--- Draws `name` on `tex` and keeps it: after every theme change it is drawn again. The third argument is the icon's
--- options ({ off = boolean, tint = string }) or a colour token. A `tint` is a colour token that leaves the alpha of the
--- texture as it is; a later Bind of the same texture with another icon and no colour keeps it. A plain icon needs one: its
--- file is white, so without a colour it is lost on a light skin. Returns what Apply returns.
---@param tex table|nil
---@param name string
---@param optsOrToken table|string|nil
---@return boolean
function Icons.Bind(tex, name, optsOrToken)
	if not tex then
		return false
	end
	local token = type(optsOrToken) == "string" and optsOrToken or nil
	local opts = type(optsOrToken) == "table" and optsOrToken or nil
	local tint = opts and opts.tint or (not token and bound[tex] and bound[tex].tint) or nil
	bound[tex] = { name = name, opts = opts, token = token, tint = tint }
	if not subscribed and Theme.OnChange then
		subscribed = true
		Theme.OnChange(function()
			for t, rec in pairs(bound) do
				Agio.SafeCall("theme", "icons.repaint", function()
					Icons.Apply(t, rec.name, rec.opts)
					if rec.token and t.SetVertexColor then
						local r, g, b, a = Theme.Get(rec.token)
						t:SetVertexColor(r, g, b, a)
					end
					Tint(t, rec.tint)
				end)
			end
		end)
	end
	local ok = Icons.Apply(tex, name, opts)
	if token and tex.SetVertexColor then
		local r, g, b, a = Theme.Get(token)
		tex:SetVertexColor(r, g, b, a)
	end
	Tint(tex, tint)
	return ok
end

local FAV_MARK = 16 -- the prototype's .ah-fv / .pf-fv svg
local FAV_EDGE = 3 -- how much larger the dark ribbon is, so it shows as an edge

--- Paints the favorite ribbon of a list row (the prototype's .ah-fv / .pf-fv) on its two textures: `_favTex`, the ribbon,
--- over `_favBase`, a dark one. A favorite is filled in the accent with a dark edge; any other item is a white outline over
--- a dark fill.
---@param row table a row with `_favTex` and `_favBase`
---@param isFav boolean
---@param markSize number|nil default 16
function Icons.PaintFavoriteMark(row, isFav, markSize)
	if not row or not row._favBase or not row._favTex then
		return
	end
	local size = markSize or FAV_MARK
	local base = isFav and (size + FAV_EDGE) or size
	Icons.Bind(row._favBase, "ribbon_fill")
	row._favBase:SetVertexColor(0, 0, 0, isFav and 0.9 or 0.72)
	row._favBase:SetSize(base, base)
	row._favTex:SetSize(size, size)
	if isFav then
		Icons.Bind(row._favTex, "ribbon_fill", "acc")
	else
		Icons.Bind(row._favTex, "ribbon")
		row._favTex:SetVertexColor(1, 1, 1, 1)
	end
end
