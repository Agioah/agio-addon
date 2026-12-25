-- Offline tests for the size badge of a live resize (Theme.Window.MakeResizable, the prototype's .rzsz): the badge shows
-- W x H at 100 % scale and " · mínimo" / " · máximo" at a limit (the minimum wins), its text is set only when the size or
-- the limit changes, and it is hidden when the drag ends (mouse up or drag stop) and when the window is hidden mid-drag.
-- The window is a fake frame that keeps its size, its scripts and the children it creates; the badge is the child frame
-- the first drag builds. Loaded by tests/run.lua:
--   assert(loadfile("../tests/window_size_badge.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Window = Agio.Theme.Window

	-- A widget of the fake client: sizes, scripts (HookScript chains like the client), children and font strings.
	local function NewFrame(kind, parent, log)
		local w = { _kind = kind, _shown = true, _text = nil, _textSets = 0, _scripts = {}, _children = {}, _fonts = {}, _w = 0, _h = 0, _log = log }
		w.parent = parent
		if parent and parent._children then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" then return function() return NewFrame("Texture", nil, log) end end
				if k == "CreateFontString" then
					return function(self)
						local fs = NewFrame("FontString", self, log)
						self._fonts[#self._fonts + 1] = fs
						return fs
					end
				end
				if k == "CreateMaskTexture" then return function() return NewFrame("Texture", nil, log) end end
				if k == "GetWidth" then return function(self) return self._w end end
				if k == "GetHeight" then return function(self) return self._h end end
				if k == "SetSize" then return function(self, a, b) self._w, self._h = a, b end end
				if k == "SetWidth" then return function(self, a) self._w = a end end
				if k == "SetHeight" then return function(self, b) self._h = b end end
				if k == "GetStringWidth" then return function(self) return self._text and (#self._text * 6) or 0 end end
				if k == "GetStringHeight" then return function() return 12 end end
				if k == "GetFrameLevel" then return function() return 10 end end
				if k == "SetFrameLevel" or k == "SetFrameStrata" or k == "SetToplevel" or k == "SetMovable" or k == "SetResizable"
					or k == "SetClampedToScreen" or k == "SetResizeBounds" or k == "SetJustifyH" or k == "SetJustifyV"
					or k == "SetWordWrap" or k == "SetTextColor" or k == "ClearAllPoints" or k == "SetPoint" or k == "SetAlpha" then
					return function() end
				end
				if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then
					return function(self)
						local was = self._shown
						self._shown = false
						if was and self._scripts.OnHide then self._scripts.OnHide(self) end
					end
				end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				if k == "SetText" then
					return function(self, v)
						self._text = tostring(v or "")
						self._textSets = self._textSets + 1
					end
				end
				if k == "GetText" then return function(self) return self._text end end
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
				if k == "StartSizing" then return function(self, point) log[#log + 1] = "start:" .. tostring(point) end end
				if k == "StopMovingOrSizing" then return function() log[#log + 1] = "stop" end end
				if k == "Raise" then return function() end end
				return function() end
			end,
		})
	end

	-- Runs fn(env) with a resizable window of the given default size and bounds; restores the globals it touched.
	local function WithWindow(w, h, minW, minH, maxW, maxH, fn)
		local savedCreate = _G.CreateFrame
		local savedUI = _G.UIParent
		local log = {}
		local created = {}
		_G.CreateFrame = function(kind, _, parent)
			local f = NewFrame(kind, parent, log)
			created[#created + 1] = f
			return f
		end
		_G.UIParent = NewFrame("Frame", nil, log)
		local frame = NewFrame("Frame", nil, log)
		frame._w, frame._h = w, h
		local env = { frame = frame, log = log, created = created }
		local ok, err = pcall(function()
			Window.MakeResizable(frame, "sizeBadgeTest", minW, minH, maxW, maxH)
			env.grip = frame._grip
			-- The badge is the frame the first drag creates under the window (the grip is made before it).
			env.badge = function()
				for i = 1, #frame._children do
					local c = frame._children[i]
					if c._kind == "Frame" and c._fonts[1] then
						return c
					end
				end
				return nil
			end
			env.text = function()
				local b = env.badge()
				return b and b._fonts[1]._text or nil
			end
			env.drag = function() env.grip:GetScript("OnMouseDown")(env.grip, "LeftButton") end
			env.release = function() env.grip:GetScript("OnMouseUp")(env.grip, "LeftButton") end
			env.resizeTo = function(nw, nh)
				frame._w, frame._h = nw, nh
				env.grip:GetScript("OnUpdate")(env.grip, 0.016)
			end
			fn(env)
		end)
		_G.CreateFrame = savedCreate
		_G.UIParent = savedUI
		AssertTrue(ok, tostring(err))
	end

	Test("Size badge: nothing is built before a drag, and the drag shows the size at 100 % scale", function()
		WithWindow(1120, 680, 900, 560, 1500, 960, function(env)
			AssertEq(env.badge(), nil, "no badge before the first drag")
			AssertEq(env.grip:GetScript("OnUpdate"), nil, "no size loop before the drag")
			env.drag()
			AssertEq(env.log[#env.log], "start:BOTTOMRIGHT", "the drag starts at the bottom-right corner")
			local badge = env.badge()
			AssertTrue(badge ~= nil and badge._shown, "the badge is shown while the grip drags")
			AssertEq(env.text(), "1120 × 680", "the size at 100 % scale, with no limit")
			AssertTrue(env.grip:GetScript("OnUpdate") ~= nil, "the size loop runs during the drag")
		end)
	end)

	Test("Size badge: it follows the size, adds · mínimo at the minimum and · máximo at the maximum, the minimum winning", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			env.drag()
			env.resizeTo(1000, 600)
			AssertEq(env.text(), "1000 × 600", "inside the bounds: no limit")
			env.resizeTo(900, 700)
			AssertEq(env.text(), "900 × 700 · mínimo", "the width at its minimum")
			env.resizeTo(1100, 560)
			AssertEq(env.text(), "1100 × 560 · mínimo", "the height at its minimum")
			env.resizeTo(1500, 800)
			AssertEq(env.text(), "1500 × 800 · máximo", "the width at its maximum")
			env.resizeTo(1200, 960)
			AssertEq(env.text(), "1200 × 960 · máximo", "the height at its maximum")
			env.resizeTo(900, 960)
			AssertEq(env.text(), "900 × 960 · mínimo", "both at a limit: the minimum wins, as the prototype's badge")
		end)
	end)

	Test("Size badge: the text is set only when the size or the limit changes, not on every update of the drag", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			env.drag()
			env.resizeTo(1010, 610)
			local sets = env.badge()._fonts[1]._textSets
			for _ = 1, 50 do
				env.grip:GetScript("OnUpdate")(env.grip, 0.016)
			end
			AssertEq(env.badge()._fonts[1]._textSets, sets, "fifty updates at the same size set no text")
			env.resizeTo(1011, 610)
			AssertEq(env.badge()._fonts[1]._textSets, sets + 1, "a new size sets the text once")
		end)
	end)

	Test("Size badge: hidden when the mouse goes up, and the size loop stops", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			env.drag()
			env.resizeTo(950, 600)
			env.release()
			AssertEq(env.badge()._shown, false, "the badge is hidden when the drag ends")
			AssertEq(env.grip:GetScript("OnUpdate"), nil, "the size loop is removed")
			AssertEq(env.log[#env.log], "stop", "the sizing stops")
		end)
	end)

	Test("Size badge: hidden when the drag stops (OnDragStop), and a new drag shows it again at the new size", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			env.drag()
			env.resizeTo(950, 600)
			env.frame._scripts.OnDragStop(env.frame)
			AssertEq(env.badge()._shown, false, "the drag stop hides it")
			env.drag()
			AssertEq(env.badge()._shown, true, "a new drag shows it")
			AssertEq(env.text(), "950 × 600", "at the size the window has now, inside its bounds")
		end)
	end)

	Test("Size badge: a window closed in the middle of a resize ends the drag and hides its badge", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			env.drag()
			env.resizeTo(1050, 620)
			env.frame:Hide()
			AssertEq(env.badge()._shown, false, "the badge is hidden with the window")
			AssertEq(env.grip:GetScript("OnUpdate"), nil, "the size loop is removed")
			AssertEq(env.log[#env.log], "stop", "the drag is ended")
			env.frame:Show()
			AssertEq(env.badge()._shown, false, "the badge stays hidden when the window comes back")
		end)
	end)
end
