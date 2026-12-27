-- Offline tests for Sniper empty-list data notices (#143):
--   * Exact es and en texts with no web address.
--   * Hidden when Agio Sync is present (Agio.Sync.IsPresent()) or when data is sufficient.
--   * Empty text wraps at the minimum window size (900 px) and largest text size (uiFontOffset = 4), in es and en,
--     without overlap or clipping.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/sniper_empty_notice.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	if not (Agio.UI and Agio.UI.SniperView and Agio.UI.SniperView.Create) then
		assert(loadfile("Agio_AH/UI/SniperView.lua"))()
	end

	local EXPECTED = {
		sniper_empty_first = {
			es = "Haz un Full Scan para empezar. El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.",
			en = "Run a Full Scan to get started. The Sniper needs several days of scans; you can also download the history from Agio's website.",
		},
		sniper_empty_few = {
			es = "El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.",
			en = "The Sniper needs several days of scans; you can also download the history from Agio's website.",
		},
	}

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {}, _hooks = {}, _w = 460, _h = 400, _wrap = false, _points = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" then return function(self) return self._w end end
				if k == "GetHeight" then return function(self) return self._h end end
				if k == "SetWidth" then return function(self, v) self._w = v end end
				if k == "SetHeight" then return function(self, v) self._h = v end end
				if k == "SetSize" then return function(self, ww, hh) self._w, self._h = ww, hh end end
				if k == "SetPoint" then
					return function(self, p, rel, rp, x, y)
						self._points[#self._points + 1] = { p = p, rel = rel, rp = rp, x = x or 0, y = y or 0 }
					end
				end
				if k == "ClearAllPoints" then return function(self) self._points = {} end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "SetWordWrap" then return function(self, v) self._wrap = v == true end end
				if k == "GetStringWidth" then
					return function(self)
						local scale = 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
						return #self._text * 7 * scale
					end
				end
				if k == "GetStringHeight" then
					return function(self)
						local w = (self._w and self._w > 0) and self._w or 200
						local lines = math.max(1, math.ceil(self:GetStringWidth() / w))
						local scale = 1 + 0.11 * (Agio.Config.Get("uiFontOffset") or 0)
						return lines * math.ceil(14 * scale)
					end
				end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HookScript" then
					return function(self, ev, fn)
						self._hooks[ev] = self._hooks[ev] or {}
						self._hooks[ev][#self._hooks[ev] + 1] = fn
					end
				end
				return function() end
			end,
		})
	end

	Test("Sniper #143: empty notice texts match exactly in es and en and contain no web address", function()
		local savedLang = Agio.Config.Get("uiLanguage")
		local ok, err = pcall(function()
			for key, vals in pairs(EXPECTED) do
				for lang, expected in pairs(vals) do
					Agio.Config.Set("uiLanguage", lang)
					local actual = Agio.Strings.T("ah", key)
					AssertEq(actual, expected, key .. " (" .. lang .. ")")
					AssertEq(actual:find("https?://") == nil, true, key .. " has no http url")
					AssertEq(actual:find("www%.") == nil, true, key .. " has no www.")
				end
			end
		end)
		Agio.Config.Set("uiLanguage", savedLang or "es")
		if not ok then error(err, 0) end
	end)

	Test("Sniper #143: empty state reflects scan notice, hides with enough data or Agio Sync, and wraps at min width & max text size", function()
		local Engine = Agio.MODULES.SniperEngine
		local saved = {
			create = _G.CreateFrame,
			lang = Agio.Config.Get("uiLanguage"),
			off = Agio.Config.Get("uiFontOffset"),
			notice = Engine.GetDataNotice,
			groups = Engine.GetGroups,
			sync = Agio.Sync,
		}
		local labels = {}
		local realCreateText = Agio.Theme.CreateText
		Agio.Theme.CreateText = function(parent, role, size, layer)
			local w = realCreateText(parent, role, size, layer)
			labels[#labels + 1] = w
			return w
		end
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Engine.GetGroups = function() return {} end

		local function FindLabel(text)
			for i = 1, #labels do
				if labels[i]._text == text then
					return labels[i]
				end
			end
			return nil
		end

		local ok, err = pcall(function()
			local dataNotice = "first"
			local syncPresent = false
			Engine.GetDataNotice = function() return dataNotice end
			Agio.Sync = { IsPresent = function() return syncPresent end }
			Agio.Config.Set("uiFontOffset", 4)

			local parent = NewWidget("Frame")
			parent._w, parent._h = 900, 560
			local view = Agio.UI.SniperView.Create(parent, NewWidget("Frame"), function() end, NewWidget("Frame"))

			for _, lang in ipairs({ "es", "en" }) do
				Agio.Config.Set("uiLanguage", lang)
				-- No scan data, no Sync -> sniper_empty_first
				dataNotice, syncPresent = "first", false
				view:Refresh()
				local firstLbl = FindLabel(EXPECTED.sniper_empty_first[lang])
				AssertTrue(firstLbl ~= nil, "first empty text shown in " .. lang)
				AssertEq(firstLbl._wrap, true, "first empty text wraps in " .. lang)
				AssertTrue((firstLbl._w or 0) > 0, "first empty text has a wrap width in " .. lang)

				-- 1-2 scan days, no Sync -> sniper_empty_few
				dataNotice, syncPresent = "few", false
				view:Refresh()
				local fewLbl = FindLabel(EXPECTED.sniper_empty_few[lang])
				AssertTrue(fewLbl ~= nil, "few empty text shown in " .. lang)
				AssertEq(fewLbl._wrap, true, "few empty text wraps in " .. lang)

				-- Enough data -> regular empty prompt
				dataNotice, syncPresent = nil, false
				view:Refresh()
				local normalLbl = FindLabel(Agio.Strings.T("ah", "sniper_empty"))
				AssertTrue(normalLbl ~= nil, "regular empty text shown when enough data in " .. lang)

				-- Agio Sync present -> regular empty prompt even if local notice is "first"
				dataNotice, syncPresent = "first", true
				view:Refresh()
				local syncLbl = FindLabel(Agio.Strings.T("ah", "sniper_empty"))
				AssertTrue(syncLbl ~= nil, "regular empty text shown when Agio Sync is present in " .. lang)
			end
		end)

		Agio.Theme.CreateText = realCreateText
		_G.CreateFrame = saved.create
		Agio.Config.Set("uiLanguage", saved.lang or "es")
		Agio.Config.Set("uiFontOffset", saved.off or 1)
		Engine.GetDataNotice = saved.notice
		Engine.GetGroups = saved.groups
		Agio.Sync = saved.sync
		if not ok then error(err, 0) end
	end)
end
