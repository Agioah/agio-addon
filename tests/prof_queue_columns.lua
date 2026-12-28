-- Offline tests for real aligned columns in Agio_Professions/UI/QueueAside.lua.
-- Verifies that gain, quantity and name columns share the same x offsets and widths across rows
-- with gains of different lengths, unknown gain ("—"), counts 1, 20 and 999, that no columns
-- overlap, that a long name wraps to two lines and pushes subsequent rows down, and that the
-- total cost and total gain values end at the same right edge as the gain column.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.UI and Agio.UI.QueueAside
	AssertTrue(QA ~= nil, "QueueAside must be loaded before this test")

	local CHAR_W = 6
	local LINE_H = 13

	--- Measures visible text length ignoring WoW color/texture escape sequences.
	---@param s string|nil
	---@return number
	local function StripCodes(s)
		local text = tostring(s or "")
		text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
		text = text:gsub("|r", "")
		text = text:gsub("|T.-|t", "")
		return text
	end

	--- Counts UTF-8 characters so multi-byte glyphs like "×" and "—" measure as one glyph.
	---@param s string
	---@return number
	local function Utf8Len(s)
		local _, n = s:gsub("[^\128-\191]", "")
		return n
	end

	---@param widgetType string
	---@param name string|nil
	---@param parent table|nil
	---@return table
	local function MakeWidget(widgetType, name, parent)
		local w = {
			_type = widgetType,
			_name = name,
			_parent = parent,
			_children = {},
			_regions = {},
			_points = {},
			_scripts = {},
			_w = 0,
			_h = 0,
			_text = "",
			_shown = true,
			_alpha = 1,
			_justifyH = "LEFT",
			_wordWrap = false,
			_maxLines = 0,
		}
		if parent and parent._children and widgetType ~= "Texture" and widgetType ~= "FontString" then
			parent._children[#parent._children + 1] = w
		end

		function w:GetObjectType() return self._type end
		function w:SetSize(width, height) self._w = width or 0; self._h = height or 0 end
		function w:GetSize() return self._w, self._h end
		function w:SetWidth(width) self._w = width or 0 end
		function w:GetWidth() return self._w end
		function w:SetHeight(height) self._h = height or 0 end
		function w:GetHeight() return self._h end
		function w:ClearAllPoints() self._points = {} end
		function w:SetPoint(point, rel, relPoint, x, y)
			if type(rel) == "number" then
				x, y, rel, relPoint = rel, relPoint, self._parent, point
			elseif rel == nil then
				rel = self._parent
				relPoint = relPoint or point
			end
			self._points[#self._points + 1] = {
				point = point,
				rel = rel,
				relPoint = relPoint or point,
				x = x or 0,
				y = y or 0,
			}
		end
		function w:GetPoint(index)
			local p = self._points[index or 1]
			if not p then return nil end
			return p.point, p.rel, p.relPoint, p.x, p.y
		end
		function w:GetNumPoints() return #self._points end
		function w:SetAllPoints(rel)
			self:ClearAllPoints()
			self:SetPoint("TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0)
			self:SetPoint("BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0)
		end
		function w:Show() self._shown = true end
		function w:Hide() self._shown = false end
		function w:IsShown() return self._shown end
		function w:SetAlpha(a) self._alpha = a end
		function w:GetAlpha() return self._alpha end
		function w:SetText(text) self._text = tostring(text or "") end
		function w:GetText() return self._text end
		function w:SetJustifyH(j) self._justifyH = j end
		function w:GetJustifyH() return self._justifyH end
		function w:SetJustifyV() end
		function w:SetWordWrap(v) self._wordWrap = v and true or false end
		function w:GetWordWrap() return self._wordWrap end
		function w:SetMaxLines(n) self._maxLines = n or 0 end
		function w:GetMaxLines() return self._maxLines end
		function w:SetTextColor() end
		function w:SetFont() end
		function w:SetFontObject() end
		function w:SetColorTexture() end
		function w:SetTexture() end
		function w:SetTexCoord() end
		function w:SetVertexColor() end
		function w:SetBackdrop() end
		function w:SetBackdropColor() end
		function w:SetBackdropBorderColor() end
		function w:SetFrameLevel() end
		function w:GetFrameLevel() return 1 end
		function w:SetFrameStrata() end
		function w:GetFrameStrata() return "MEDIUM" end
		function w:RegisterForClicks() end
		function w:EnableMouse() end
		function w:SetScript(ev, fn) self._scripts[ev] = fn end
		function w:HookScript(ev, fn)
			local prev = self._scripts[ev]
			self._scripts[ev] = function(...)
				if prev then prev(...) end
				fn(...)
			end
		end
		function w:GetScript(ev) return self._scripts[ev] end
		function w:GetChildren() return unpack(self._children) end
		function w:GetRegions() return unpack(self._regions) end
		function w:CreateTexture(texName)
			local tex = MakeWidget("Texture", texName, self)
			self._regions[#self._regions + 1] = tex
			return tex
		end
		function w:CreateFontString(fsName)
			local fs = MakeWidget("FontString", fsName, self)
			self._regions[#self._regions + 1] = fs
			return fs
		end
		function w:GetStringWidth()
			return Utf8Len(StripCodes(self._text)) * CHAR_W
		end
		function w:GetStringHeight()
			local plain = StripCodes(self._text)
			if plain == "" then return 0 end
			local rawW = Utf8Len(plain) * CHAR_W
			local lines = 1
			if self._wordWrap and self._w > 0 and rawW > self._w then
				lines = math.ceil(rawW / self._w)
				if self._maxLines and self._maxLines > 0 and lines > self._maxLines then
					lines = self._maxLines
				end
			end
			return lines * LINE_H
		end
		return w
	end

	---@param queue table[]
	---@param rowsByID table<number, table>
	---@param fn fun(asideHost: table, rows: table[], totalCostV: table, totalGainV: table)
	local function WithAside(queue, rowsByID, fn)
		local savedCreateFrame = _G.CreateFrame
		local savedGetQueue = Agio.CraftQueue.GetQueue
		local savedRecipeCount = Agio.CraftQueue.RecipeCount
		local savedIsEnchant = Agio.CraftQueue.IsEnchantRecipe
		local savedMeasure = Agio.Theme.MeasureText
		local savedSetComposed = Agio.Theme.Text.SetComposed
		local savedSetNoteLines = Agio.Theme.Text.SetNoteLines
		local savedPaint = Agio.Theme.Paint
		local savedPaintItemIcon = Agio.Theme.PaintItemIcon
		local savedButtonCreate = Agio.Theme.Button.Create
		local savedCreateText = Agio.Theme.CreateText
		local savedColor = Agio.Theme.Color
		local savedCreateIgnore = Agio.Kit.CreateIgnoreButton
		local savedQuality = Agio.ItemInfo and Agio.ItemInfo.Quality

		_G.CreateFrame = function(t, n, p) return MakeWidget(t, n, p) end
		Agio.CraftQueue.GetQueue = function() return queue end
		Agio.CraftQueue.RecipeCount = function() return #queue end
		Agio.CraftQueue.IsEnchantRecipe = function() return false end
		Agio.Theme.MeasureText = function(fs, fallback)
			if fs and fs.GetStringWidth then
				return math.ceil(fs:GetStringWidth())
			end
			return fallback
		end
		Agio.Theme.Text.SetComposed = function(fs, builder)
			fs:SetText(builder())
		end
		Agio.Theme.Text.SetNoteLines = function() end
		Agio.Theme.Paint = function() end
		Agio.Theme.PaintItemIcon = function() end
		Agio.Theme.Button.Create = function(parent, opts)
			local b = MakeWidget("Button", nil, parent)
			b:SetSize(opts.width or 120, opts.height or 28)
			b:SetText(opts.text or "")
			return b
		end
		Agio.Theme.CreateText = function(parent)
			return parent:CreateFontString()
		end
		Agio.Theme.Color = function() end
		Agio.Kit.CreateIgnoreButton = function(parent, size)
			local b = MakeWidget("Button", nil, parent)
			b:SetSize(size or 18, size or 18)
			return b
		end
		if Agio.ItemInfo then
			Agio.ItemInfo.Quality = function() return 1 end
		end

		local asideHost = MakeWidget("Frame", "TestQueueAsideHost", nil)
		asideHost:SetSize(248, 500)
		local ctx = {
			GetRow = function(recipeID) return rowsByID[recipeID] end,
		}

		local ok, err = pcall(function()
			QA.Create(asideHost, ctx)
			-- Collect queue line frames (each has 1 child iconBox and 3 FontStrings: gain, qty, name).
			local lineRows = {}
			local totals = {}
			for i = 1, #asideHost._children do
				local child = asideHost._children[i]
				if child._type == "Frame" and #child._regions == 3 and #child._children == 1 then
					lineRows[#lineRows + 1] = child
				end
			end
			for i = 1, #asideHost._regions do
				local r = asideHost._regions[i]
				if r._type == "FontString" and r._justifyH == "RIGHT" and r._shown then
					totals[#totals + 1] = r
				end
			end
			fn(asideHost, lineRows, totals[1], totals[2])
		end)

		_G.CreateFrame = savedCreateFrame
		Agio.CraftQueue.GetQueue = savedGetQueue
		Agio.CraftQueue.RecipeCount = savedRecipeCount
		Agio.CraftQueue.IsEnchantRecipe = savedIsEnchant
		Agio.Theme.MeasureText = savedMeasure
		Agio.Theme.Text.SetComposed = savedSetComposed
		Agio.Theme.Text.SetNoteLines = savedSetNoteLines
		Agio.Theme.Paint = savedPaint
		Agio.Theme.PaintItemIcon = savedPaintItemIcon
		Agio.Theme.Button.Create = savedButtonCreate
		Agio.Theme.CreateText = savedCreateText
		Agio.Theme.Color = savedColor
		Agio.Kit.CreateIgnoreButton = savedCreateIgnore
		if Agio.ItemInfo then
			Agio.ItemInfo.Quality = savedQuality
		end
		if not ok then
			error(err, 0)
		end
	end

	Test("QueueAside columns: gains, quantities and names align in fixed columns without overlap", function()
		local longName = "Elixir of Greater Arcane Protection Recipe"
		local queue = {
			{ recipeID = 1, count = 1 },
			{ recipeID = 2, count = 20 },
			{ recipeID = 3, count = 999 },
			{ recipeID = 4, count = 2 },
		}
		local rowsByID = {
			[1] = { name = "Bandage", outputItemID = 101, cost = 100, profit = -34600, complete = true },
			[2] = { name = longName, outputItemID = 102, cost = 200, profit = 5070, complete = true },
			[3] = { name = "Flask", outputItemID = 103, cost = 300, profit = 123456, complete = true },
			[4] = { name = "Scroll", outputItemID = 104, cost = 400, profit = nil, complete = false },
		}
		WithAside(queue, rowsByID, function(asideHost, lineRows, totalCostV, totalGainV)
			AssertEq(#lineRows, 4, "four queue lines rendered")

			local refGainW, refQtyW, refNameW, refQtyOff
			local prevBottom = nil
			for i = 1, #lineRows do
				local row = lineRows[i]
				local gain, qty, name = row._regions[1], row._regions[2], row._regions[3]
				local icon = row._children[1]

				local gp, grel, grp, gx = gain:GetPoint(1)
				local qp, qrel, qrp, qx = qty:GetPoint(1)
				local np, nrel, nrp, nx = name:GetPoint(1)

				-- Anchored straight to row, never one text on another.
				AssertTrue(grel == row, "line " .. i .. " gain anchored to row")
				AssertTrue(qrel == row, "line " .. i .. " qty anchored to row")
				AssertTrue(nrel == row, "line " .. i .. " name anchored to row")
				AssertEq(gp, "RIGHT", "line " .. i .. " gain RIGHT")
				AssertEq(grp, "RIGHT", "line " .. i .. " gain to row RIGHT")
				AssertEq(gx, 0, "line " .. i .. " gain at row right edge")
				AssertEq(qp, "RIGHT", "line " .. i .. " qty RIGHT")
				AssertEq(qrp, "RIGHT", "line " .. i .. " qty to row RIGHT")
				AssertEq(np, "LEFT", "line " .. i .. " name LEFT")
				AssertEq(nrp, "LEFT", "line " .. i .. " name to row LEFT")
				AssertEq(nx, 24, "line " .. i .. " name starts after icon")

				-- Justifications and wrapping.
				AssertEq(gain:GetJustifyH(), "RIGHT", "line " .. i .. " gain right aligned")
				AssertEq(qty:GetJustifyH(), "RIGHT", "line " .. i .. " qty right aligned")
				AssertEq(name:GetJustifyH(), "LEFT", "line " .. i .. " name left aligned")
				AssertEq(name:GetWordWrap(), true, "line " .. i .. " name wraps")
				AssertEq(name:GetMaxLines(), 2, "line " .. i .. " name allows two lines")

				-- Same widths and offsets on every line.
				if i == 1 then
					refGainW = gain:GetWidth()
					refQtyW = qty:GetWidth()
					refNameW = name:GetWidth()
					refQtyOff = qx
					AssertTrue(refGainW >= 44, "gain column at least 44 px")
				else
					AssertEq(gain:GetWidth(), refGainW, "line " .. i .. " gain width matches")
					AssertEq(qty:GetWidth(), refQtyW, "line " .. i .. " qty width matches")
					AssertEq(name:GetWidth(), refNameW, "line " .. i .. " name width matches")
					AssertEq(qx, refQtyOff, "line " .. i .. " qty x offset matches")
				end
				AssertEq(qx, -(refGainW + 8), "qty sits 8 px left of gain column")

				-- No column overlaps.
				local iconRight = icon:GetWidth()
				local nameLeft = nx
				local nameRight = nx + name:GetWidth()
				local qtyRight = row:GetWidth() + qx
				local qtyLeft = qtyRight - qty:GetWidth()
				local gainRight = row:GetWidth() + gx
				local gainLeft = gainRight - gain:GetWidth()
				AssertTrue(iconRight < nameLeft, "icon does not overlap name")
				AssertTrue(nameRight <= qtyLeft, "name does not overlap qty")
				AssertTrue(qtyRight < gainLeft, "qty does not overlap gain")

				-- Rows stack vertically using each row's actual height.
				local _, _, _, _, ry = row:GetPoint(1)
				local top = -ry
				if prevBottom then
					AssertEq(top, prevBottom, "line " .. i .. " starts right below previous row")
				end
				prevBottom = top + row:GetHeight()
			end

			-- Long name is kept whole and grows its row instead of staying at 26 px.
			local longRow = lineRows[2]
			local longFS = longRow._regions[3]
			AssertEq(longFS:GetText(), longName, "long name is kept whole")
			AssertTrue(longRow:GetHeight() > 26, "wrapped long name row grows taller than 26 px")
			AssertEq(lineRows[1]:GetHeight(), 26, "single-line row stays 26 px")

			-- Unknown gain renders right-aligned dash in the same column.
			AssertEq(lineRows[4]._regions[1]:GetText(), "—", "unknown gain shows em-dash")

			-- Totals end at the same right edge as the gain column.
			AssertTrue(totalCostV ~= nil and totalGainV ~= nil, "both total values shown")
			local cp, crel, crp, cx = totalCostV:GetPoint(1)
			local gp, grel, grp, gx = totalGainV:GetPoint(1)
			AssertTrue(crel == asideHost and grel == asideHost, "totals anchored to asideHost")
			AssertEq(cp, "TOPRIGHT", "total cost TOPRIGHT")
			AssertEq(crp, "TOPRIGHT", "total cost to asideHost TOPRIGHT")
			AssertEq(cx, 0, "total cost flush right with gain column")
			AssertEq(gp, "TOPRIGHT", "total gain TOPRIGHT")
			AssertEq(grp, "TOPRIGHT", "total gain to asideHost TOPRIGHT")
			AssertEq(gx, 0, "total gain flush right with gain column")
		end)
	end)

	Test("QueueAside columns: short unknown gain keeps the 44 px minimum gain width", function()
		local queue = { { recipeID = 10, count = 1 } }
		local rowsByID = {
			[10] = { name = "Item", outputItemID = 201, cost = 100, profit = nil, complete = false },
		}
		WithAside(queue, rowsByID, function(_, lineRows)
			AssertEq(#lineRows, 1, "one queue line rendered")
			local gain = lineRows[1]._regions[1]
			AssertEq(gain:GetText(), "—", "unknown gain dash")
			AssertEq(gain:GetWidth(), 44, "gain column keeps 44 px minimum")
		end)
	end)
end
