-- Shared Agio.Theme helpers used by the window redesign: the menu (icons, active check, headers, separators, key hints,
-- disabled rows, outside click), the dialog (flexible, name prompt, multiline text, extra actions), the window shell
-- (header, subtitle, aside, footer/status, extra title controls, sizes), the navigation (groups, counts, rail tooltips)
-- and the shared item-search tooltip of the search box.
return function(Test, AssertEq, AssertTrue)

local Theme = Agio.Theme

local function NewWidget(kind, name, parent)
	local w = {
		_kind = kind or "Frame",
		_name = name,
		_parent = parent,
		_text = "",
		_children = {},
		_scripts = {},
		_shown = true,
		_enabled = true,
		_w = 100,
		_h = 100,
		_points = {},
		_scripts = {},
	}
	if type(parent) == "table" and parent._children then
		parent._children[#parent._children + 1] = w
	end
	if name then
		_G[name] = w
	end
	return setmetatable(w, {
		__index = function(_, k)
			if type(k) ~= "string" or not k:match("^%u") then
				return nil
			end
			if k == "CreateFontString" then
				return function(self) return NewWidget("FontString", nil, self) end
			end
			if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" then
				return function(self) return NewWidget("Texture", nil, self) end
			end
			if k == "SetText" then
				return function(self, v) self._text = tostring(v or "") end
			end
			if k == "GetText" then
				return function(self) return self._text end
			end
			if k == "GetStringWidth" then
				return function(self) return math.ceil(6 * #tostring(self._text or "")) end
			end
			if k == "SetSize" then
				return function(self, w2, h2) self._w, self._h = w2, h2 end
			end
			if k == "SetWidth" then
				return function(self, w2) self._w = w2 end
			end
			if k == "SetHeight" then
				return function(self, h2) self._h = h2 end
			end
			if k == "GetWidth" then
				return function(self) return self._w or 100 end
			end
			if k == "GetHeight" then
				return function(self) return self._h or 100 end
			end
			if k == "SetPoint" then
				return function(self, point, rel, relPoint, x, y)
					self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
				end
			end
			if k == "ClearAllPoints" then
				return function(self) self._points = {} end
			end
			if k == "GetPoint" then
				return function(self, i)
					local p = self._points[i or 1]
					if p then
						return p[1], p[2], p[3], p[4], p[5]
					end
					return nil
				end
			end
			if k == "IsShown" or k == "IsVisible" then
				return function(self) return self._shown end
			end
			if k == "Show" then
				return function(self) self._shown = true end
			end
			if k == "Hide" then
				return function(self)
					self._shown = false
					for _, fn in ipairs(self._scripts.OnHide or {}) do
						fn(self)
					end
				end
			end
			if k == "SetShown" then
				return function(self, v) self._shown = (v and true) or false end
			end
			if k == "SetScript" then
				return function(self, ev, fn) self._scripts[ev] = fn and { fn } or nil end
			end
			if k == "HookScript" then
				return function(self, ev, fn)
					self._scripts[ev] = self._scripts[ev] or {}
					self._scripts[ev][#self._scripts[ev] + 1] = fn
				end
			end
			if k == "GetScript" then
				return function(self, ev)
					local list = self._scripts[ev]
					return list and list[1] or nil
				end
			end
			if k == "IsEnabled" then
				return function(self) return self._enabled end
			end
			if k == "SetEnabled" then
				return function(self, v) self._enabled = v and true or false end
			end
			if k == "GetFrameLevel" then
				return function(self) return self._level or 1 end
			end
			if k == "SetFrameLevel" then
				return function(self, n) self._level = n end
			end
			if k == "GetParent" then
				return function(self) return self._parent end
			end
			if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then
				return function() return 0 end
			end
			return function() end
		end,
	})
end

local function Trigger(widget, event, ...)
	local list = widget._scripts[event]
	if list then
		for i = 1, #list do
			list[i](widget, ...)
		end
	end
end

local function FindChild(root, predicate)
	if type(root) ~= "table" then
		return nil
	end
	for _, child in ipairs(root._children or {}) do
		if predicate(child) then
			return child
		end
		local found = FindChild(child, predicate)
		if found then
			return found
		end
	end
	return nil
end

local function WithFrameStub(fn)
	local saved = {
		createFrame = _G.CreateFrame,
		uiparent = _G.UIParent,
		special = _G.UISpecialFrames,
		tooltip = _G.GameTooltip,
		notify = Agio.Kit and Agio.Kit.Notify,
	}
	local uiparent = NewWidget("Frame", "UIParent", nil)
	_G.UIParent = uiparent
	_G.UISpecialFrames = {}
	_G.CreateFrame = function(kind, name, parent, template)
		local f = NewWidget(kind, name, parent)
		if type(template) == "string" and (template:find("ButtonTemplate", 1, true) or template:find("InputBoxTemplate", 1, true) or template:find("SearchBoxTemplate", 1, true)) then
			f.Left = NewWidget("Texture", nil, f)
			f.Middle = NewWidget("Texture", nil, f)
			f.Right = NewWidget("Texture", nil, f)
		end
		return f
	end
	local tt = NewWidget("Frame", "GameTooltip", uiparent)
	_G.GameTooltip = tt
	local ok, err = pcall(fn, uiparent, tt)
	_G.CreateFrame = saved.createFrame
	_G.UIParent = saved.uiparent
	_G.UISpecialFrames = saved.special
	_G.GameTooltip = saved.tooltip
	if Agio.Kit then
		Agio.Kit.Notify = saved.notify
	end
	if not ok then
		error(err, 0)
	end
end

Test("Theme.Menu: rows (icon, active check, header, separator, key hint, disabled) and outside click", function()
	WithFrameStub(function(uiparent)
		local anchor = _G.CreateFrame("Button", nil, uiparent)
		local clicks = {}
		local function Click(id)
			return function()
				clicks[#clicks + 1] = id
			end
		end
		Theme.Menu.Show(anchor, {
			{ header = "Listas" },
			{ label = function() return "Favoritos" end, icon = "star", active = true, onClick = Click("fav") },
			"-",
			{ label = "Nueva lista", icon = "plus", onClick = Click("new") },
			{ label = "Compartidas", disabled = true, onClick = Click("disabled") },
			{ label = "Deshacer: Quitar lino", key = "Ctrl+Z", onClick = Click("undo") },
		})
		AssertTrue(Theme.Menu.IsShown(), "the menu is shown")
		local menu = Theme.Menu.Active()
		AssertEq(#menu._rows >= 6, true, "the menu built a row per item")
		local rows = menu._rows
		AssertEq(rows[1]._kind, "header", "the first row is a header")
		AssertEq(rows[1]._label:GetText(), "Listas", "the header shows its text")
		AssertEq(rows[2]._kind, "item", "the second row is an item")
		AssertEq(rows[2]._label:GetText(), "Favoritos", "a label function is resolved")
		AssertEq(rows[2]._active, true, "the active item is marked")
		AssertTrue(rows[2]._check:IsShown(), "the active item shows the check icon")
		AssertEq(rows[3]._kind, "separator", "the dash is a separator")
		AssertTrue(rows[3]._line:IsShown(), "the separator draws its line")
		AssertEq(rows[5]._disabled, true, "the disabled item is marked")
		AssertEq(rows[6]._key:GetText(), "Ctrl+Z", "the key hint is shown")
		AssertTrue(menu:GetWidth() >= 200, "the menu is at least 200 wide")

		Trigger(rows[5], "OnClick")
		AssertEq(#clicks, 0, "a disabled item does nothing")
		AssertTrue(Theme.Menu.IsShown(), "a disabled click keeps the menu open")
		Trigger(rows[4], "OnClick")
		AssertEq(clicks[1], "new", "a click runs the item action")
		AssertTrue(not Theme.Menu.IsShown(), "a click closes the menu")

		Theme.Menu.Show(anchor, { { label = "Uno", onClick = Click("uno") } })
		AssertTrue(Theme.Menu.IsShown(), "the menu opens again")
		local catcher = FindChild(uiparent, function(c) return c._scripts and c._scripts.OnMouseDown ~= nil end)
		AssertTrue(catcher ~= nil, "the outside-click catcher exists")
		Trigger(catcher, "OnMouseDown")
		AssertTrue(not Theme.Menu.IsShown(), "a click outside the menu closes it")
	end)
end)

Test("Theme.Menu: texture field draws an item picture at 18px and resets when the row is reused", function()
	WithFrameStub(function(uiparent)
		Theme.Menu.ResetForTests()
		local anchor = _G.CreateFrame("Button", nil, uiparent)
		local texCalls = {}
		local savedCreate = _G.CreateFrame
		_G.CreateFrame = function(kind, name, parent, template)
			local f = savedCreate(kind, name, parent, template)
			local origCreateTex = f.CreateTexture
			f.CreateTexture = function(self, ...)
				local t = origCreateTex(self, ...)
				local rec = { tex = nil, coords = nil, color = nil, w = nil, h = nil }
				texCalls[#texCalls + 1] = rec
				t._rec = rec
				t.SetTexture = function(_, v) rec.tex = v end
				t.SetTexCoord = function(_, l, r, top, b) rec.coords = { l, r, top, b } end
				t.SetVertexColor = function(_, r, g, b, a) rec.color = { r, g, b, a } end
				t.SetSize = function(_, w, h) rec.w, rec.h = w, h end
				return t
			end
			return f
		end
		local ok, err = pcall(function()
			Theme.Menu.Show(anchor, {
				{ label = "Test Bracer", texture = 132606 },
			})
			local row = Theme.Menu.Active()._rows[1]
			local rec = row._icon._rec
			AssertTrue(row._icon:IsShown(), "texture row shows icon")
			AssertEq(rec.tex, 132606, "texture file id applied")
			AssertEq(rec.w, 18, "texture width is 18")
			AssertEq(rec.h, 18, "texture height is 18")
			AssertEq(rec.coords[1], 0.08, "cropped left texcoord")
			AssertEq(rec.coords[2], 0.92, "cropped right texcoord")
			AssertEq(rec.color[1], 1, "white vertex color R")
			AssertEq(rec.color[2], 1, "white vertex color G")
			AssertEq(rec.color[3], 1, "white vertex color B")

			-- Reuse the same pooled row with a named icon
			Theme.Menu.Show(anchor, {
				{ label = "Add", icon = "plus" },
			})
			AssertTrue(row._icon:IsShown(), "icon row shows icon")
			AssertEq(rec.w, 14, "reused row reset width to 14")
			AssertEq(rec.h, 14, "reused row reset height to 14")
			AssertEq(rec.coords[1], 0, "reused row reset left texcoord")
			AssertEq(rec.coords[2], 1, "reused row reset right texcoord")

			-- Reuse the same pooled row with no icon or texture
			Theme.Menu.Show(anchor, {
				{ label = "Plain" },
			})
			AssertTrue(not row._icon:IsShown(), "plain row hides icon")
			AssertEq(rec.w, 14, "plain row keeps reset width 14")
			AssertEq(rec.coords[1], 0, "plain row keeps reset texcoord")
			AssertEq(rec.color[1], 1, "plain row keeps white vertex color")
		end)
		_G.CreateFrame = savedCreate
		Theme.Menu.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Theme.Dialog: flexible dialog, input prompt with Enter and Escape, extra actions, confirm texts", function()
	WithFrameStub(function()
		local okValue, cancelled, acted = nil, false, 0
		local dlg = Theme.Dialog.Show({
			title = "Nueva lista",
			input = { value = "Telas", placeholder = "Nombre" },
			actions = { { text = "Extra", variant = "default", close = false, onClick = function() acted = acted + 1 end } },
			ok = "Crear",
			cancel = "Cancelar",
			onOk = function(d) okValue = d:GetInput() end,
			onCancel = function() cancelled = true end,
		})
		AssertTrue(dlg:IsShown(), "the dialog is shown")
		AssertEq(dlg.title:GetText(), "Nueva lista", "the title is shown")
		AssertEq(dlg:GetInput(), "Telas", "the input holds its initial value")
		local extra = FindChild(dlg.box, function(c) return c._label and c._label._text == "Extra" end)
		AssertTrue(extra ~= nil, "the extra action button exists")
		Trigger(extra, "OnClick")
		AssertEq(acted, 1, "the extra action runs")
		AssertTrue(dlg:IsShown(), "close=false keeps the dialog open")
		Trigger(dlg.input, "OnEnterPressed")
		AssertEq(okValue, "Telas", "Enter confirms with the field text")
		AssertTrue(not dlg:IsShown(), "the dialog closes after OK")

		local dlg2 = Theme.Dialog.Show({
			title = "Otra",
			input = { value = "" },
			onCancel = function() cancelled = true end,
		})
		Trigger(dlg2.input, "OnEscapePressed")
		AssertEq(cancelled, true, "Escape cancels the dialog")
		AssertTrue(not dlg2:IsShown(), "the dialog closes on Escape")

		local warnKind = nil
		Agio.Kit.Notify = function(_, kind) warnKind = kind end
		local prompted = nil
		local dlg3 = Theme.Dialog.Prompt({
			title = "Renombrar",
			value = "  ",
			validate = function(v) return v == "" and "Escribe un nombre." or nil end,
			onOk = function() prompted = "bad" end,
		})
		Trigger(dlg3.input, "OnEnterPressed")
		AssertEq(prompted, nil, "an invalid name is not accepted")
		AssertEq(warnKind, "warn", "the validation error is a warn toast")
		local dlg4 = Theme.Dialog.Prompt({ title = "Renombrar", value = " Telas ", onOk = function(v) prompted = v end })
		Trigger(dlg4.input, "OnEnterPressed")
		AssertEq(prompted, "Telas", "the name prompt trims the value on OK")

		local savedLang = Agio.Config.Get("uiLanguage")
		Agio.Config.Set("uiLanguage", "es")
		local dlgEs = Theme.Dialog.Show({ title = "T", ok = true, cancel = true })
		AssertEq(dlgEs.okButton._label:GetText(), "Aceptar", "Spanish OK text")
		AssertEq(dlgEs.cancelButton._label:GetText(), "Cancelar", "Spanish Cancel text")
		local okX = dlgEs.okButton._points[1] and dlgEs.okButton._points[1][4] or 0
		local cancelX = dlgEs.cancelButton._points[1] and dlgEs.cancelButton._points[1][4] or 0
		AssertTrue(cancelX < okX, "Cancelar sits left of the primary button, not on top of it")
		dlgEs:Cancel()
		Agio.Config.Set("uiLanguage", "en")
		local dlgEn = Theme.Dialog.Show({ title = "T" })
		AssertEq(dlgEn.okButton._label:GetText(), "Accept", "English OK text")
		AssertEq(dlgEn.cancelButton._label:GetText(), "Cancel", "English Cancel text")
		dlgEn:Cancel()
		Agio.Config.Set("uiLanguage", savedLang)

		local confirmed = 0
		local dlg5 = Theme.Dialog.Confirm("Borrar", "Seguro?", function() confirmed = confirmed + 1 end)
		Trigger(dlg5.okButton, "OnClick")
		AssertEq(confirmed, 1, "Confirm runs the callback on OK")
	end)
end)

Test("Theme.Window: sizes match DECISIONS, header/subtitle/aside/footer/status/titleExtra and Escape", function()
	local expected = {
		ah = { 1232, 680, 900, 560, 1500, 960 },
		dashboard = { 1000, 620, 820, 520, 1400, 900 },
		mail = { 980, 620, 800, 520, 1400, 900 },
		config = { 1020, 640, 860, 540, 1280, 860 },
		deals = { 940, 560, 780, 460, 1400, 900 },
		advisor = { 860, 580, 700, 420, 1200, 900 },
		finder = { 640, 520, 520, 380, 960, 800 },
		farm = { 460, 300, 380, 200, 640, 600 },
		quicklist = { 340, 680, 300, 360, 460, 960 },
		matlist = { 220, 200, 210, 54, 360, 800 },
		welcome = { 760, 620, 760, 620, 760, 620 },
	}
	for key, s in pairs(expected) do
		local e = Theme.Window.SIZES[key]
		AssertTrue(e ~= nil, "size entry for " .. key)
		AssertEq(e.def[1], s[1], key .. " default width")
		AssertEq(e.def[2], s[2], key .. " default height")
		AssertEq(e.min[1], s[3], key .. " min width")
		AssertEq(e.min[2], s[4], key .. " min height")
		AssertEq(e.max[1], s[5], key .. " max width")
		AssertEq(e.max[2], s[6], key .. " max height")
	end

	WithFrameStub(function()
		local extraBuilt, asideBuilt = false, false
		local selected = nil
		local statusText = "Listo"
		local f = Theme.Window.Create({
			key = "mail",
			name = "AgioTestShell",
			title = "Buzón",
			navMode = "side",
			status = function() return statusText end,
			titleExtra = function() extraBuilt = true end,
			aside = function() asideBuilt = true end,
			sections = {
				{ id = "open", label = "Buzón", icon = "inbox", group = "Bandeja", count = function() return 3 end, sub = function() return "3 cartas" end },
				{ id = "send", label = "Envío masivo", short = "Enviar", icon = "send", group = "Enviar" },
			},
			onSection = function(id) selected = id end,
		})
		AssertTrue(f.header ~= nil, "the window has a section header")
		AssertEq(f.headerTitle:GetText(), "Buzón", "the header shows the section title")
		AssertEq(f.headerSub:GetText(), "3 cartas", "the header shows the section subtitle")
		AssertTrue(extraBuilt, "the title bar extra builder ran")
		AssertTrue(asideBuilt, "the aside builder ran")
		AssertTrue(f.aside ~= nil, "the aside frame exists")
		AssertEq(f.statusText:GetText(), "Listo", "the status text is shown")
		local function InSpecial(name)
			for i = 1, #_G.UISpecialFrames do
				if _G.UISpecialFrames[i] == name then
					return true
				end
			end
			return false
		end
		AssertTrue(f.nav ~= nil, "the navigation exists")
		AssertEq(f.nav._buttons[1]._count:GetText(), "3", "the section count is shown")
		AssertEq(f.nav._headers[1]:GetText(), "Bandeja", "the group header is shown")
		-- content starts after the side bar and the header, and ends before the footer and aside
		local topLeft = f.content._points[1]
		AssertEq(topLeft[4], 215, "content starts right of the window edge and the side bar, inset by the variation pad")
		AssertTrue(topLeft[5] < 0, "content starts below the title bar and header")
		local bottomRight = f.content._points[2]
		AssertEq(bottomRight[4], -299, "content ends before the aside, inset by the variation pad")
		AssertEq(bottomRight[5], 57, "content ends above the footer, inset by the variation pad")
		f:SetSection("send")
		AssertEq(selected, "send", "SetSection calls onSection")
		AssertEq(f.headerTitle:GetText(), "Envío masivo", "the header follows the section")
		statusText = "Enviando"
		f:SetStatus(function() return statusText end)
		AssertEq(f.statusText:GetText(), "Enviando", "SetStatus updates the status text")
		AssertTrue(InSpecial("AgioTestShell"), "Escape is registered by default")

		local noEscape = Theme.Window.Create({
			key = "farm", name = "AgioTestNoEscape", title = "Farm", escape = false, header = false,
			sections = { { id = "a", label = "A" }, { id = "b", label = "B" } },
		})
		AssertEq(InSpecial("AgioTestNoEscape"), false, "escape=false does not register Escape")
		-- The QA size overlay reads every theme window and its live bounds (min/max in the registry).
		local found = false
		for _, info in ipairs(Theme.Windows.Frames()) do
			if info.frame == noEscape then
				found = true
				AssertEq(info.key, "farm", "the registry keeps the window key")
				AssertEq(info.minW .. "x" .. info.minH, "380x200", "the registry keeps the window minimum")
				AssertEq(info.maxW .. "x" .. info.maxH, "640x600", "the registry keeps the window maximum")
			end
		end
		AssertTrue(found, "Theme.Windows.Frames lists the built window")
	end)
end)

Test("Theme.Window: a section with aside = false hides the aside, and its content takes the aside's width", function()
	WithFrameStub(function()
		local f = Theme.Window.Create({
			key = "mail", name = "AgioTestAsideShell", title = "Correo", navMode = "side", status = "Listo",
			aside = function() end,
			sections = {
				{ id = "open", label = "Buzón" },
				{ id = "contacts", label = "Contactos", aside = false },
			},
		})
		local function ContentRight()
			for _, p in ipairs(f.content._points or {}) do
				if p[1] == "BOTTOMRIGHT" then return p[4] end
			end
		end
		AssertTrue(f.aside:IsShown(), "the aside shows on a section that keeps it")
		AssertTrue(ContentRight() < 0, "the content stops at the aside")
		f:SetSection("contacts")
		AssertEq(f.aside:IsShown(), false, "aside = false hides the aside")
		AssertEq(ContentRight(), -19, "the content reaches the right edge, inset by the variation pad")
		f:SetSection("open")
		AssertTrue(f.aside:IsShown(), "the aside comes back on the next section that keeps it")
		AssertEq(f.titleBar, f.titlebar, "the title bar has the name the window role reads")
		AssertEq(f.footerBar, f.footer, "the footer has the name the window role reads")
	end)
end)

Test("Theme.Nav: groups, counts, clicks and rail tooltips with the full label", function()
	WithFrameStub(function(uiparent, tt)
		local parent = _G.CreateFrame("Frame", nil, uiparent)
		local n = 2
		local picked = nil
		local bar = Theme.Nav.Create(parent, {
			{ id = "a", label = "Buzón", icon = "inbox", group = "Bandeja", count = function() return n end, sub = "a" },
			{ id = "b", label = "Envío masivo", short = "Enviar", rail = "Enviar", icon = "send", group = "Enviar" },
			{ id = "c", label = "Contactos", icon = "users", group = "Enviar", count = 5 },
		}, "side", "a", function(id) picked = id end)
		AssertEq(bar._headers[1]:GetText(), "Bandeja", "the first group header")
		AssertEq(bar._headers[2]:GetText(), "Enviar", "the second group header")
		AssertEq(bar._buttons[1]._count:GetText(), "2", "a count function is read")
		AssertEq(bar._buttons[3]._count:GetText(), "5", "a numeric count is shown")
		AssertTrue(bar._buttons[2]._count:IsShown() == false, "a section without count hides its count")
		n = 7
		bar:Refresh()
		AssertEq(bar._buttons[1]._count:GetText(), "7", "Refresh reads the count again")
		Trigger(bar._buttons[2], "OnClick")
		AssertEq(picked, "b", "a click selects the section")
		AssertEq(bar._activeId, "b", "the clicked section is active")

		bar:SetMode("rail")
		AssertEq(bar._buttons[2]._label:GetText(), "ENVIAR", "the rail shows the short label in capitals")
		AssertTrue(bar._buttons[3]._count:IsShown() == false, "the rail shows no counts")
		Trigger(bar._buttons[1], "OnEnter")
		AssertTrue(tt._shown == true and tt._text == "Buzón", "the rail tooltip shows the full label")
		Trigger(bar._buttons[1], "OnLeave")
		AssertTrue(tt._shown == false, "leaving hides the tooltip")

		bar:SetMode("tabs")
		AssertEq(bar._buttons[1]._label:GetText(), "Buzón", "the tab shows the full label")
		AssertTrue(bar._buttons[1]._count:IsShown() == false, "tabs show no counts")
	end)
end)

Test("Theme.Fields.CreateSearchBox: the shared item-search tooltip", function()
	WithFrameStub(function(uiparent, tt)
		local parent = _G.CreateFrame("Frame", nil, uiparent)
		local tip = Agio.Strings.T("theme", "search_tip")
		AssertEq(tip, "Busca por parte del nombre. Separa varias búsquedas con ;", "the shared tooltip text")
		local box = Theme.Fields.CreateSearchBox(parent, {
			width = 220,
			height = 28,
			placeholder = Agio.Strings.T("theme", "search_placeholder"),
			tip = tip,
		})
		Trigger(box, "OnEnter")
		AssertTrue(tt._shown == true, "hover shows the tooltip")
		AssertEq(tt._text, tip, "the tooltip carries the shared text")
		Trigger(box, "OnLeave")
		AssertTrue(tt._shown == false, "leaving hides the tooltip")
	end)
end)

Test("Kit.CreateSlimScrollBar: the vertical bar stays visible while the content overflows, not only on hover", function()
	WithFrameStub(function()
		local bar = Agio.UI.CreateSlimScrollBar(_G.UIParent, { width = 5 })
		AssertTrue(bar ~= nil, "the slim bar is built")
		local trackBg, thumb
		for _, child in ipairs(bar._children or {}) do
			if child._kind == "Texture" then
				trackBg = child
			elseif child._kind == "Button" then
				thumb = child
			end
		end
		AssertTrue(trackBg ~= nil and thumb ~= nil, "the track and the thumb exist")
		bar:SetRange(100, 20)
		AssertTrue(trackBg:IsShown(), "the overflow shows the track at rest")
		AssertTrue(thumb:IsShown(), "the overflow shows the thumb at rest, without hovering or dragging")
		bar:SetRange(100, 100)
		AssertTrue(not thumb:IsShown(), "no overflow: no thumb")
		AssertTrue(not trackBg:IsShown(), "no overflow: no track")
	end)
end)

Test("Theme.Choice.CreateFilterButton: one button holds every group, its badge counts the changed ones", function()
	WithFrameStub(function()
		local scope, on = "known", {}
		local function L(text) return function() return text end end
		local btn = Theme.Choice.CreateFilterButton(_G.UIParent, {
			text = L("Filtros"),
			groups = {
				{
					label = L("Recetas"),
					options = { { id = "known", label = L("Conocidas") }, { id = "all", label = L("Todas") } },
					isOn = function(id) return scope == id end,
					choose = function(id) scope = id end,
					changed = function() return scope ~= "known" end,
					summary = function() return scope end,
				},
				{
					label = L("Mostrar"),
					multi = true,
					options = { { id = "rent", label = L("Solo rentables") }, { id = "sell", label = L("Solo vendibles") } },
					isOn = function(id) return on[id] == true end,
					choose = function(id) on[id] = not on[id] end,
					changed = function() return on.rent or on.sell or false end,
					summary = L("Sin filtros"),
				},
			},
		})
		AssertEq(btn._badge:IsShown(), false, "no badge while everything is at its default")
		local plain = btn:GetWidth()
		local items = btn:MenuItems()
		AssertEq(#items, 7, "two headers, four options and a separator")
		AssertEq(items[1].header, "Recetas", "the first header")
		AssertEq(items[2].active, true, "the chosen option has its check")
		items[3].onClick()
		AssertEq(scope, "all", "a click chooses the option")
		AssertEq(btn._badgeText:GetText(), "1", "one group changed")
		AssertTrue(btn:GetWidth() > plain, "the button makes room for the badge")
		Theme.Menu.Hide()
		btn:MenuItems()[6].onClick()
		btn:MenuItems()[7].onClick()
		AssertEq(btn._badgeText:GetText(), "2", "the badge counts groups, not options")
		AssertEq(Theme.Menu.IsShown(), true, "a multi group leaves the menu open")
		Theme.Menu.Hide()
	end)
end)


Test("Theme skins: the skin follows from the colour, the last colour of a skin and the gradients come from the tokens", function()
	AssertEq(Theme.SkinOf("medianoche"), "redondeada", "medianoche is a colour of the redondeada skin")
	AssertEq(Theme.SkinOf("unknown-id"), "sobria", "an unknown colour reads as the default skin")
	AssertEq(#Theme.SkinColours("sobria"), 12, "a skin lists all its colours")
	AssertEq(Theme.SkinColours("recta")[1], "obsidiana", "a skin lists its colours in the configuration order")

	local saved = Agio.Config.Get("uiVariation")
	Theme.ForgetLastColours()
	Agio.Config.Set("uiVariation", "forja")
	AssertEq(Theme.Skin(), "recta", "the skin is the one of the active colour")
	Agio.Config.Set("uiVariation", "noche")
	AssertEq(Theme.LastColour("recta"), "forja", "a skin keeps the colour the player had there this session")
	AssertEq(Theme.LastColour("redondeada"), "aurora", "a skin never used this session falls back to its first installed colour (BUILT_IN order)")

	Agio.Config.Set("uiVariation", "medianoche")
	local win = Theme.Gradient("win")
	AssertTrue(type(win) == "table", "medianoche has a window gradient")
	AssertEq(win.orientation, "VERTICAL", "the window gradient runs down from the top")
	AssertEq(win.length, 180, "the window gradient is 180 px long")
	AssertTrue(Theme.Gradient("nope") == nil, "a token without a gradient has none")
	Agio.Config.Set("uiVariation", "noche")
	AssertTrue(Theme.Gradient("win") == nil, "noche has no window gradient")
	Agio.Config.Set("uiVariation", saved)
end)

Test("Theme.Paint: a primary button that leaves a gradient ends on its flat colour, after a white gradient reset", function()
	-- A texture that records its colour calls in order; the methods the painter does not read are no-ops.
	local function NewTex()
		local t = { ops = {} }
		return setmetatable(t, { __index = function(self, k)
			if k == "SetGradient" then
				return function(_, orientation, lo, hi) self.ops[#self.ops + 1] = { "gradient", lo, hi } end
			elseif k == "SetVertexColor" then
				return function(_, r, g, b, a) self.ops[#self.ops + 1] = { "vertex", r, g, b, a } end
			end
			if type(k) == "string" and k:match("^%u") then
				return function() end
			end
			return nil
		end })
	end
	local function NewFrame()
		local f = { textures = {} }
		function f.CreateTexture(self)
			local tex = NewTex()
			self.textures[#self.textures + 1] = tex
			return tex
		end
		function f.GetHeight() return 32 end
		function f.GetWidth() return 120 end
		return setmetatable(f, { __index = function(_, k)
			if type(k) == "string" and k:match("^%u") then
				return function() end
			end
			return nil
		end })
	end

	local savedVariation = Agio.Config.Get("uiVariation")
	local savedCreate = _G.CreateColor
	local ok, err = pcall(function()
		_G.CreateColor = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
		local frame = NewFrame()
		Agio.Config.Set("uiVariation", "clasica")
		Theme.Paint(frame, "button.primary", {})
		Agio.Config.Set("uiVariation", "noche")
		Theme.Paint(frame, "button.primary", {})

		local bg = frame._agioBg
		AssertTrue(bg ~= nil, "the primary button has its background texture")
		local lastGradient, lastVertex = nil, nil
		for i, op in ipairs(bg.ops) do
			if op[1] == "gradient" then lastGradient = i end
			if op[1] == "vertex" then lastVertex = i end
		end
		AssertTrue(lastGradient ~= nil and lastVertex ~= nil, "the background got a gradient reset and a flat colour")
		AssertTrue(lastGradient < lastVertex, "the flat colour is the last call, after the gradient reset")
		local lo, hi = bg.ops[lastGradient][2], bg.ops[lastGradient][3]
		AssertTrue(lo.r == 1 and lo.g == 1 and lo.b == 1 and hi.r == 1 and hi.g == 1 and hi.b == 1, "the gradient reset is white")

		local r, g, b, a = Theme.Get("btp")
		local v = bg.ops[lastVertex]
		AssertTrue(v[2] == r and v[3] == g and v[4] == b and v[5] == a, "the last vertex colour is noche's btp token")
	end)
	Agio.Config.Set("uiVariation", savedVariation)
	_G.CreateColor = savedCreate
	if not ok then
		error(err, 0)
	end
end)

Test("Theme.Button: SetLabelShown hides the label and centres the icon alone, then shows the label and its layout again", function()
	WithFrameStub(function(uiparent)
		local btn = Theme.Button.Create(uiparent, { text = "Abc", variant = "primary", icon = "send", width = 20 })
		-- The icon (14 px) and its gap (6 px) and the label (6 px a character, 18 px here) and the padding (30 px): 68 px.
		AssertEq(btn:GetWidth(), 68, "the label and the icon size the button")
		btn:SetLabelShown(false)
		AssertEq(btn._label:IsShown(), false, "the label is hidden")
		AssertEq(btn._icon:IsShown(), true, "the icon stays shown")
		AssertEq(btn:GetWidth(), 44, "with the label hidden only the icon counts: 14 px icon and 30 px padding")
		local p1, rel, _, x, y = btn._icon:GetPoint(1)
		AssertEq(p1, "CENTER", "the icon is centred in the button")
		AssertEq(rel, btn, "centred on the button itself")
		AssertEq(x, 0, "no horizontal offset")
		AssertEq(y, 0, "no vertical offset")
		btn:SetLabelShown(true)
		AssertEq(btn._label:IsShown(), true, "the label is shown again")
		AssertEq(btn:GetWidth(), 68, "the layout width is restored")
		p1 = btn._icon:GetPoint(1)
		AssertEq(p1, "LEFT", "the icon is back at the start of the icon and label pair")
	end)
end)

Test("Theme.Button: a text set while the label is hidden keeps it hidden and does not move the icon", function()
	WithFrameStub(function(uiparent)
		local btn = Theme.Button.Create(uiparent, { text = "Abc", variant = "primary", icon = "send", width = 20 })
		btn:SetLabelShown(false)
		local _, _, _, x0 = btn._icon:GetPoint(1)
		local w0 = btn:GetWidth()
		btn:SetText("A much longer label")
		AssertEq(btn._label:IsShown(), false, "the label stays hidden after a text change")
		AssertEq(btn:GetText(), "A much longer label", "the new text is kept for when the label shows again")
		AssertEq(btn:GetWidth(), w0, "the hidden text does not change the width")
		local _, _, _, x1 = btn._icon:GetPoint(1)
		AssertEq(x1, x0, "the icon does not move")
		btn:SetLabelShown(true)
		AssertEq(btn._label:IsShown(), true, "the label shows again with the new text")
		AssertEq(btn:GetWidth(), 14 + 6 + 6 * #"A much longer label" + 30, "the width follows the text when it shows again")
	end)
end)

Test("Theme.Button: with a pinned width the hidden label keeps that width through SetIcon and a text change", function()
	WithFrameStub(function(uiparent)
		local btn = Theme.Button.Create(uiparent, { text = "Publicar", variant = "primary", icon = "send", width = 74 })
		btn._twPinnedWidth = 30
		btn:Fit()
		btn:SetLabelShown(false)
		AssertEq(btn:GetWidth(), 30, "the pinned 30 px width")
		btn:SetIcon("check")
		AssertEq(btn._iconName, "check", "the icon is the check")
		AssertEq(btn:GetWidth(), 30, "SetIcon keeps the pinned width")
		btn:SetText("Confirmar")
		AssertEq(btn:GetWidth(), 30, "a text change keeps the pinned width")
		local p1 = btn._icon:GetPoint(1)
		AssertEq(p1, "CENTER", "the icon stays centred")
	end)
end)

Test("Theme.Button: the label hidden always shows the icon, and a button without an icon keeps its label", function()
	WithFrameStub(function(uiparent)
		local btn = Theme.Button.Create(uiparent, { text = "Abc", variant = "primary", icon = "send", width = 20 })
		btn:SetIconShown(false)
		AssertEq(btn._icon:IsShown(), false, "the icon is hidden by SetIconShown")
		btn:SetLabelShown(false)
		AssertEq(btn._icon:IsShown(), true, "with the label hidden the icon is shown")
		AssertEq(btn._label:IsShown(), false, "the label is hidden")
		btn:SetLabelShown(true)
		AssertEq(btn._icon:IsShown(), false, "with the label back the icon keeps its own hidden state")
		AssertEq(btn._label:IsShown(), true, "the label is back")

		local plain = Theme.Button.Create(uiparent, { text = "Solo", width = 20 })
		plain:SetLabelShown(false)
		AssertEq(plain._label:IsShown(), true, "a button without an icon keeps its label")
		AssertEq(plain._labelHidden, false, "its label state is unchanged")
	end)
end)

end
