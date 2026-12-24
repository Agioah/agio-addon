-- Offline tests for the horizontal navigation of the column grids (Agio.UI.GridHScroll): the split of the width between
-- the pinned first column and the scrolling columns, the offset clamp, the cell position, and the horizontal bar
-- (no bar when the columns fit, the thumb and the clamped offset when they do not). Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(loadfile("Agio/UI/GridHScroll.lua"))()
	local GridHScroll = Agio.UI.GridHScroll

	-- A frame stub with the methods the bar uses: sizes and points are recorded, scripts are stored.
	local function NewWidget(kind)
		local w = { _kind = kind, _scripts = {}, _points = {}, _width = 0, _height = 0, _textures = {}, _shown = true }
		return setmetatable(w, {
			__index = function(t, k)
				if k == "SetScript" then
					return function(self, name, fn) self._scripts[name] = fn end
				elseif k == "GetWidth" then
					return function(self) return self._width end
				elseif k == "SetWidth" then
					return function(self, v) self._width = v end
				elseif k == "SetHeight" then
					return function(self, v) self._height = v end
				elseif k == "GetEffectiveScale" then
					return function() return 1 end
				elseif k == "GetLeft" then
					return function() return 0 end
				elseif k == "CreateTexture" or k == "CreateMaskTexture" then
					return function(self)
						local tex = NewWidget("Texture")
						self._textures[#self._textures + 1] = tex
						return tex
					end
				elseif k == "SetPoint" then
					return function(self, ...) self._points[#self._points + 1] = { ... } end
				elseif k == "ClearAllPoints" then
					return function(self) self._points = {} end
				elseif k == "SetShown" then
					return function(self, v) self._shown = v and true or false end
				elseif k == "Show" then
					return function(self) self._shown = true end
				elseif k == "Hide" then
					return function(self) self._shown = false end
				elseif k == "IsShown" then
					return function(self) return self._shown end
				end
				return function() end
			end,
		})
	end

	local function NewBar(onScroll)
		local prevCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		local bar = GridHScroll.CreateBar(NewWidget("Frame"), { onScroll = onScroll })
		_G.CreateFrame = prevCreateFrame
		bar._width = 200
		return bar
	end

	Test("grid hscroll: no scrollbar and the layout as today when the columns fit", function()
		local plan = GridHScroll.Plan(170, { 100, 100 }, 400)
		AssertTrue(plan.fits, "fits")
		AssertEq(plan.maxOffset, 0, "no offset when everything fits")
		AssertEq(plan.fixedW, 200, "the item column takes the rest, as before")
		AssertEq(plan.contentW, 400, "content is the visible width")

		local bar = NewBar()
		bar:SetRange(plan.viewW, plan.viewW)
		AssertEq(bar:GetMaxOffset(), 0, "bar has nothing to scroll")
	end)

	Test("grid hscroll: narrow grid pins the first column and scrolls the others", function()
		local plan = GridHScroll.Plan(170, { 100, 100, 120 }, 300)
		AssertTrue(not plan.fits, "does not fit")
		AssertEq(plan.fixedW, 170, "the first column keeps its minimum width")
		AssertEq(plan.viewW, 130, "the scrolling view is what is left beside it")
		AssertEq(plan.contentW, 490, "content is the first column plus every scrolling column")
		AssertEq(plan.maxOffset, 190, "scrolling columns are 320 wide in a 130 view")

		AssertEq(GridHScroll.CellX(170, plan.fixedW, 0), 0, "first scrolling cell starts at the view edge")
		AssertEq(GridHScroll.CellX(270, plan.fixedW, 30), 70, "offset moves the scrolling cells left")

		local last = nil
		local bar = NewBar(function(off) last = off end)
		bar:SetRange(320, plan.viewW)
		AssertEq(bar:GetMaxOffset(), 190, "bar range is the overflow")
		local thumb = bar._textures[2]
		AssertTrue(thumb._width < bar._width, "thumb is shorter than the track")
		AssertTrue(thumb._width >= 14, "thumb keeps a minimum width")
		bar:SetOffset(190)
		AssertEq(last, 190, "moving the bar reports the offset")
		local travelEnd = thumb._points[#thumb._points][4]
		AssertTrue(travelEnd > 0, "thumb moved to the right at the end of the range")
	end)

	Test("grid hscroll: offset clamps to the range", function()
		AssertEq(GridHScroll.ClampOffset(-5, 190), 0, "below zero goes to zero")
		AssertEq(GridHScroll.ClampOffset(500, 190), 190, "above the range goes to the end")
		AssertEq(GridHScroll.ClampOffset(50, 190), 50, "inside the range is kept")
		AssertEq(GridHScroll.ClampOffset(nil, 190), 0, "missing offset is zero")
		AssertEq(GridHScroll.ClampOffset(40, 0), 0, "nothing to scroll stays at zero")

		local bar = NewBar()
		bar:SetRange(320, 130)
		bar:SetOffset(9999)
		AssertEq(bar:GetOffset(), 190, "bar clamps its offset to its range")
		bar:SetRange(200, 130)
		AssertEq(bar:GetOffset(), 70, "shrinking the range clamps the offset")
	end)
end
