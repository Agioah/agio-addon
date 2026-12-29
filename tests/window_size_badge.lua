-- Offline tests for window grip sizing lifecycle (Theme.Window.MakeResizable, IsSizing, OnSizingEnd):
-- no size badge or size text is built; _agioSizing is true while dragging and cleared on mouse up, drag stop or hide;
-- OnSizingEnd callbacks run once per ended drag; no OnUpdate loop stays on the grip while idle.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/window_size_badge.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Window = Agio.Theme.Window

	local function NewFrame(kind, parent, log)
		local w = { _kind = kind, _shown = true, _text = nil, _scripts = {}, _children = {}, _fonts = {}, _w = 0, _h = 0, _log = log }
		w._parent = parent
		if parent and parent._children then
			parent._children[#parent._children + 1] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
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
				if k == "GetParent" then return function(self) return self._parent end end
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
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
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
				if k == "StartSizing" then return function(_, point) log[#log + 1] = "start:" .. tostring(point) end end
				if k == "StopMovingOrSizing" then return function() log[#log + 1] = "stop" end end
				if k == "Raise" then return function() end end
				return function() end
			end,
		})
	end

	local function WithWindow(w, h, minW, minH, maxW, maxH, fn)
		local savedCreate = _G.CreateFrame
		local savedUI = _G.UIParent
		local log = {}
		_G.CreateFrame = function(kind, _, parent)
			return NewFrame(kind, parent, log)
		end
		_G.UIParent = NewFrame("Frame", nil, log)
		local frame = NewFrame("Frame", _G.UIParent, log)
		frame._w, frame._h = w, h
		local ok, err = pcall(function()
			Window.MakeResizable(frame, "resizeLifecycleTest", minW, minH, maxW, maxH)
			local grip = frame._grip
			local env = {
				frame = frame,
				grip = grip,
				log = log,
				child = NewFrame("Frame", NewFrame("Frame", frame, log), log),
				drag = function() grip:GetScript("OnMouseDown")(grip, "LeftButton") end,
				release = function() grip:GetScript("OnMouseUp")(grip, "LeftButton") end,
			}
			fn(env)
		end)
		_G.CreateFrame = savedCreate
		_G.UIParent = savedUI
		AssertTrue(ok, tostring(err))
	end

	Test("Resize: no size badge or size text is built during a drag, and no OnUpdate runs on the grip", function()
		WithWindow(1120, 680, 900, 560, 1500, 960, function(env)
			env.drag()
			AssertEq(env.log[#env.log], "start:BOTTOMRIGHT", "the drag starts at the bottom-right corner")
			AssertEq(env.grip:GetScript("OnUpdate"), nil, "no OnUpdate runs on the grip while dragging")
			for i = 1, #env.frame._children do
				local c = env.frame._children[i]
				AssertEq(#c._fonts, 0, "no child frame creates a size text during resize")
			end
			AssertEq(env.frame._agioSizing, true, "frame._agioSizing is true while dragging")
			AssertEq(Window.IsSizing(env.child), true, "IsSizing walks up the parent chain")
			env.release()
			AssertEq(env.frame._agioSizing, false, "frame._agioSizing is false after mouse up")
			AssertEq(Window.IsSizing(env.child), false, "IsSizing is false after mouse up")
		end)
	end)

	Test("Resize: OnSizingEnd runs once on mouse up, drag stop and hide during drag", function()
		WithWindow(1000, 600, 900, 560, 1500, 960, function(env)
			local ends = 0
			Window.OnSizingEnd(env.frame, function()
				ends = ends + 1
			end)
			env.drag()
			env.release()
			env.release()
			AssertEq(ends, 1, "mouse up ends sizing once")

			env.drag()
			env.frame._scripts.OnDragStop(env.frame)
			AssertEq(ends, 2, "OnDragStop ends sizing once")

			env.drag()
			env.frame:Hide()
			AssertEq(env.frame._agioSizing, false, "hide ends the drag")
			AssertEq(env.log[#env.log], "stop", "StopMovingOrSizing runs on hide")
			AssertEq(ends, 3, "hide ends sizing once")
		end)
	end)
end
