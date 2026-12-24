-- Vertical edges of the widgets of a window, for the offline window tests (tests/full_scan_window.lua,
-- tests/config_window.lua) and the window checks of scripts/ui_smoke.lua. The widget stubs record each anchor either as
-- { point, relFrame, relPoint, x, y } or as { point =, rel =, relPoint =, x =, y = } (in `__points` or `_points`), and
-- the height (in `__h`, `_h` or `__height`). This resolves the top and the bottom of a frame through its anchors, in the
-- coordinates of its window: the window's top is 0 and its bottom is -height. A frame with no anchors fills its parent.
-- A frame with no vertical anchor resolves to nil. Loaded before the sandbox is sealed:
--   local Edges = assert(loadfile("../tests/window_edges.lua"))()(window)

return function(window)
	local function HeightOf(f)
		return tonumber(f.__h or f._h or f.__height) or 0
	end

	local function PointsOf(f)
		return f.__points or f._points or {}
	end

	-- The fields of one anchor, whichever stub recorded it: point, relative frame, relative point and y offset.
	local function AnchorOf(p)
		if p.point then
			return p.point, p.rel, p.relPoint or p.point, tonumber(p.y) or 0
		end
		return p[1], p[2], p[3] or p[1], tonumber(p[5]) or 0
	end

	local function ParentOf(f)
		return f.__parent or f._parent
	end

	-- "top", "bottom" or "center": the vertical role of an anchor point or of a relative point.
	local function RoleOf(point)
		if point:find("TOP", 1, true) then return "top" end
		if point:find("BOTTOM", 1, true) then return "bottom" end
		return "center"
	end

	local Edges

	-- The vertical reference line of `relFrame` at `relPoint`, or nil when that frame has no vertical edge.
	local function Line(relFrame, relPoint)
		if not relFrame then return nil end
		local top, bottom = Edges(relFrame)
		if not top then return nil end
		local role = RoleOf(relPoint)
		if role == "top" then return top end
		if role == "bottom" then return bottom end
		return (top + bottom) / 2
	end

	function Edges(f)
		if f == window then
			return 0, -HeightOf(f)
		end
		local topC, bottomC, centerC
		for _, p in ipairs(PointsOf(f)) do
			local point, rel, relPoint, y = AnchorOf(p)
			local ref = Line(rel or ParentOf(f), relPoint)
			if ref then
				local role = RoleOf(point)
				if role == "top" then
					topC = ref + y
				elseif role == "bottom" then
					bottomC = ref + y
				else
					centerC = ref + y
				end
			end
		end
		-- A frame with no anchors of its own fills its parent (SetAllPoints).
		if #PointsOf(f) == 0 and ParentOf(f) then
			return Edges(ParentOf(f))
		end
		local h = HeightOf(f)
		if topC and bottomC then return topC, bottomC end
		if topC then return topC, topC - h end
		if bottomC then return bottomC + h, bottomC end
		if centerC then return centerC + h / 2, centerC - h / 2 end
		return nil
	end

	return Edges
end
