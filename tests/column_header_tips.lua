-- Offline tests for the header tooltips of the accounting tables (Movimientos and Objetos), the Mail history headers and the
-- Sniper result headers: hovering a header shows its full name and what it means ("<name>: <meaning>", Kit.ColumnTipText), a
-- column with no tip shows none, a click still sorts, and every tip text exists in es and en. The table is the real
-- AccountingTable over fake frames; the tooltip is the fake GameTooltip the client would draw.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/column_header_tips.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	-- A widget of the fake client: the scripts (HookScript chains like the client), the children and the text it holds.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _scripts = {}, _text = "" }
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return #(self._text or "") * 6 end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				if k == "GetCenter" then return function() return 300, 400 end end
				return function() end
			end,
		})
	end

	-- Runs fn(tip) with the fake GameTooltip in place of the client's; restores it afterwards.
	local function WithTooltip(fn)
		local saved = _G.GameTooltip
		local tip = { text = nil, shown = false, owner = nil }
		function tip:SetOwner(owner) self.owner = owner end
		function tip:SetText(text) self.text = text end
		function tip:Show() self.shown = true end
		function tip:Hide() self.shown = false; self.text = nil end
		_G.GameTooltip = tip
		local ok, err = pcall(fn, tip)
		_G.GameTooltip = saved
		AssertTrue(ok, tostring(err))
	end

	-- Runs fn(table) with a real AccountingTable over fake frames; the client's CreateFrame is restored afterwards.
	local function WithTable(columns, fn)
		local savedCreate = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		local ok, err = pcall(function()
			local t = Agio.UI.AccountingTable.Create(NewWidget("Frame"), { columns = columns, empty = "none" })
			t:Refresh()
			fn(t)
		end)
		_G.CreateFrame = savedCreate
		AssertTrue(ok, tostring(err))
	end

	Test("Accounting header tooltip: hovering a header shows its name and meaning; a column with no tip shows none", function()
		WithTooltip(function(tip)
			WithTable({
				{ key = "alpha", label = function() return "A" end, text = function() return "1" end,
					tip = function() return Agio.Kit.ColumnTipText("Alpha", "The first one.") end },
				{ key = "beta", label = "B", text = function() return "2" end },
			}, function(t)
				local first, second = t._headBtns[1], t._headBtns[2]
				AssertTrue(first._scripts.OnEnter ~= nil, "the header has its hover")
				first._scripts.OnEnter(first)
				AssertEq(tip.shown, true, "the tooltip shows on hover")
				AssertEq(tip.text, "Alpha: The first one.", "the full name and its meaning, as <name>: <meaning>")
				first._scripts.OnLeave(first)
				AssertEq(tip.shown, false, "the tooltip closes when the pointer leaves")
				second._scripts.OnEnter(second)
				AssertEq(tip.shown, false, "a header with no tip shows no tooltip")
			end)
		end)
	end)

	Test("Accounting header tooltip: the tip is read on each hover, so a language change shows the new text", function()
		WithTooltip(function(tip)
			local lang = "es"
			WithTable({
				{ key = "alpha", label = "A", text = function() return "1" end,
					tip = function() return Agio.Kit.ColumnTipText(lang == "es" and "Alfa" or "Alpha", "Primero.") end },
			}, function(t)
				local btn = t._headBtns[1]
				btn._scripts.OnEnter(btn)
				AssertEq(tip.text, "Alfa: Primero.", "the Spanish name")
				lang = "en"
				btn._scripts.OnLeave(btn)
				btn._scripts.OnEnter(btn)
				AssertEq(tip.text, "Alpha: Primero.", "the name follows the language on the next hover")
			end)
		end)
	end)

	Test("Accounting header tooltip: a click on the header still sorts by its column, and a second click reverses it", function()
		WithTooltip(function()
			WithTable({
				{ key = "alpha", label = "A", text = function() return "1" end, tip = function() return "Alpha" end },
				{ key = "beta", label = "B", text = function() return "2" end },
			}, function(t)
				local btn = t._headBtns[2]
				btn._scripts.OnEnter(btn)
				btn._scripts.OnClick(btn)
				AssertEq(t._sortKey, "beta", "the click sorts by the column")
				local desc = t._sortDesc
				btn._scripts.OnClick(btn)
				AssertEq(t._sortDesc, not desc, "the second click reverses the order")
			end)
		end)
	end)

	-- The texts of every header tip, in both languages: an entry must exist with an es and an en text, so no tooltip shows a key.
	local function AssertBilingual(namespace, key)
		local entry = Agio.Strings.Entry(namespace, key)
		AssertTrue(entry ~= nil, namespace .. "/" .. key .. " is registered")
		AssertTrue(type(entry.es) == "string" and entry.es ~= "", namespace .. "/" .. key .. " has an es text")
		AssertTrue(type(entry.en) == "string" and entry.en ~= "", namespace .. "/" .. key .. " has an en text")
	end

	Test("Header tooltips: every Objetos column has its full name and meaning in es and en (the Configuración texts)", function()
		local catalog = Agio.GridColumns.Catalog("acc")
		AssertTrue(#catalog > 0, "the accounting grid has its columns")
		for i = 1, #catalog do
			local c = catalog[i]
			AssertTrue(c.nameKey ~= nil and c.helpKey ~= nil, c.key .. " names its keys")
			AssertBilingual("cfg", "cfg_acc_" .. c.nameKey)
			AssertBilingual("cfg", "cfg_acc_" .. c.helpKey)
		end
	end)

	Test("Header tooltips: every Movimientos column has its full name and meaning in es and en", function()
		for _, key in ipairs({ "time", "type", "item", "qty", "unit", "total", "char" }) do
			AssertBilingual("accounting_window", "moves_col_" .. key .. "_name")
			AssertBilingual("accounting_window", "moves_col_" .. key .. "_help")
		end
	end)

	Test("Header tooltips: the Historial headers of Mail and the Sniper result headers have their texts in es and en", function()
		for _, key in ipairs({ "sender", "subject", "emptied" }) do
			AssertBilingual("mail", "mail_history_tip_" .. key .. "_name")
			AssertBilingual("mail", "mail_history_tip_" .. key .. "_help")
		end
		for _, key in ipairs({ "item", "mkt", "price", "profit" }) do
			AssertBilingual("ah", "sniper_tip_" .. key .. "_name")
			AssertBilingual("ah", "sniper_tip_" .. key .. "_help")
		end
	end)
end
