-- Offline tests for Theme.Window.Resized throttling during grip resizes:
-- - a drag of 60 steps in 0.5 s runs each heavy redraw at most 6 times plus the final one;
-- - the final call always runs, including when the drag ends within 0.1 s of the last redraw and when the window hides;
-- - without a drag, each size change redraws at once;
-- - two lists of one window have independent throttle state and share one C_Timer;
-- - hidden regions run nothing during the drag and receive the final call on OnSizingEnd.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/window_resize_cost.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Window = Agio.Theme.Window

	local function NewFrame(parent, visible)
		local f = { _parent = parent, _shown = visible ~= false, _scripts = {}, _w = 400, _h = 300, _children = {} }
		if parent and parent._children then
			parent._children[#parent._children + 1] = f
		end
		return setmetatable(f, {
			__index = function(_, k)
				if k == "GetParent" then return function(self) return self._parent end end
				if k == "GetWidth" then return function(self) return self._w end end
				if k == "GetHeight" then return function(self) return self._h end end
				if k == "SetSize" then return function(self, w, h) self._w, self._h = w, h end end
				if k == "SetWidth" then return function(self, w) self._w = w end end
				if k == "SetHeight" then return function(self, h) self._h = h end end
				if k == "IsShown" then return function(self) return self._shown end end
				if k == "IsVisible" then
					return function(self)
						local cur = self
						while cur do
							if cur._shown == false then
								return false
							end
							cur = cur._parent
						end
						return true
					end
				end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then
					return function(self)
						local was = self._shown
						self._shown = false
						if was and self._scripts.OnHide then
							for i = 1, #self._scripts.OnHide do
								self._scripts.OnHide[i](self)
							end
						end
					end
				end
				if k == "HookScript" then
					return function(self, ev, fn)
						self._scripts[ev] = self._scripts[ev] or {}
						self._scripts[ev][#self._scripts[ev] + 1] = fn
					end
				end
				if k == "SetScript" then
					return function(self, ev, fn)
						self._scripts[ev] = fn and { fn } or {}
					end
				end
				if k == "GetScript" then
					return function(self, ev)
						local list = self._scripts[ev]
						return list and list[1] or nil
					end
				end
				if k == "GetFrameLevel" then return function() return 10 end end
				if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
				if k == "CreateTexture" then
					return function()
						return { SetSize = function() end, SetPoint = function() end, SetColorTexture = function() end }
					end
				end
				if k == "StartSizing" or k == "StopMovingOrSizing" or k == "SetFrameLevel" or k == "SetFrameStrata"
					or k == "SetToplevel" or k == "SetMovable" or k == "SetResizable" or k == "SetClampedToScreen"
					or k == "SetResizeBounds" or k == "SetHitRectInsets" or k == "ClearAllPoints" or k == "SetPoint"
					or k == "Raise" then
					return function() end
				end
				return nil
			end,
		})
	end

	local function WithFakeClockAndTimer(fn)
		local origGetTime = _G.GetTime
		local origCTimer = _G.C_Timer
		local origCreateFrame = _G.CreateFrame
		local now = 0
		local scheduled = {}
		local totalTimers = 0
		local maxConcurrentTimers = 0

		_G.GetTime = function() return now end
		_G.C_Timer = {
			After = function(delay, cb)
				totalTimers = totalTimers + 1
				scheduled[#scheduled + 1] = { at = now + math.max(0, tonumber(delay) or 0), cb = cb }
				if #scheduled > maxConcurrentTimers then
					maxConcurrentTimers = #scheduled
				end
			end,
		}
		_G.CreateFrame = function(_, _, parent)
			return NewFrame(parent, true)
		end

		local function AdvanceTo(target)
			while true do
				local bestIdx, bestAt = nil, nil
				for i = 1, #scheduled do
					if scheduled[i].at <= target + 1e-9 then
						if not bestAt or scheduled[i].at < bestAt then
							bestIdx, bestAt = i, scheduled[i].at
						end
					end
				end
				if not bestIdx then
					break
				end
				local item = table.remove(scheduled, bestIdx)
				now = item.at
				item.cb()
			end
			now = target
		end

		local function Stats()
			return { scheduled = #scheduled, totalTimers = totalTimers, maxConcurrent = maxConcurrentTimers }
		end

		local ok, err = pcall(fn, AdvanceTo, Stats, function() return now end)
		_G.GetTime = origGetTime
		_G.C_Timer = origCTimer
		_G.CreateFrame = origCreateFrame
		if not ok then
			error(err, 0)
		end
	end

	local function BeginResize(win)
		local grip = win._grip
		assert(grip, "window_resize_cost: MakeResizable must attach _grip")
		grip:GetScript("OnMouseDown")(grip, "LeftButton")
	end

	local function EndResize(win)
		local grip = win._grip
		grip:GetScript("OnMouseUp")(grip)
	end

	Test("window_resize_cost: 60 steps in 0.5 s run at most 6 times plus final, with one shared timer", function()
		WithFakeClockAndTimer(function(AdvanceTo, Stats)
			local win = NewFrame(nil, true)
			Window.MakeResizable(win, "resize_cost_test_1", 200, 200, 1200, 900)
			local list = NewFrame(win, true)
			local runs = 0
			local lastW = 0

			BeginResize(win)
			for i = 1, 60 do
				local t = (i - 1) * (0.5 / 59)
				AdvanceTo(t)
				list:SetWidth(300 + i)
				Window.Resized(list, "cost.list", function()
					runs = runs + 1
					lastW = list:GetWidth()
				end)
			end
			local duringDrag = runs
			AssertTrue(duringDrag >= 1 and duringDrag <= 6, "during drag expected 1..6 runs, got " .. tostring(duringDrag))
			AssertEq(Stats().maxConcurrent, 1, "at most one shared C_Timer is active at a time")

			list:SetWidth(999)
			EndResize(win)
			AssertEq(runs, duringDrag + 1, "OnSizingEnd runs the final redraw once")
			AssertEq(lastW, 999, "final redraw sees the final size")
		end)
	end)

	Test("window_resize_cost: final redraw runs when drag ends within 0.1 s and on hide", function()
		WithFakeClockAndTimer(function(AdvanceTo)
			local win = NewFrame(nil, true)
			Window.MakeResizable(win, "resize_cost_test_2", 200, 200, 1200, 900)
			local list = NewFrame(win, true)
			local runs = 0
			local lastW = 0

			-- Case 1: drag ends 0.03 s after the last redraw (within 0.1 s).
			BeginResize(win)
			AdvanceTo(0)
			list:SetWidth(401)
			Window.Resized(list, "cost.quick", function()
				runs = runs + 1
				lastW = list:GetWidth()
			end)
			AssertEq(runs, 1, "first step runs immediately")
			AdvanceTo(0.03)
			list:SetWidth(450)
			Window.Resized(list, "cost.quick", function()
				runs = runs + 1
				lastW = list:GetWidth()
			end)
			AssertEq(runs, 1, "second step within 0.1 s is deferred")
			EndResize(win)
			AssertEq(runs, 2, "final redraw runs even when drag ends within 0.1 s")
			AssertEq(lastW, 450, "final redraw sees final width 450")

			-- Case 2: window hides mid-drag.
			BeginResize(win)
			AdvanceTo(1.0)
			list:SetWidth(501)
			Window.Resized(list, "cost.quick", function()
				runs = runs + 1
				lastW = list:GetWidth()
			end)
			AssertEq(runs, 3, "new drag starts immediately")
			AdvanceTo(1.02)
			list:SetWidth(550)
			Window.Resized(list, "cost.quick", function()
				runs = runs + 1
				lastW = list:GetWidth()
			end)
			AssertEq(runs, 3, "step within 0.1 s is deferred")
			win:Hide()
			AssertEq(runs, 4, "hiding window mid-drag runs final redraw once")
			AssertEq(lastW, 550, "hide final redraw sees final width 550")
		end)
	end)

	Test("window_resize_cost: without a drag each size change redraws at once", function()
		WithFakeClockAndTimer(function(_, Stats)
			local win = NewFrame(nil, true)
			Window.MakeResizable(win, "resize_cost_test_3", 200, 200, 1200, 900)
			local list = NewFrame(win, true)
			local runs = 0

			for i = 1, 10 do
				list:SetWidth(300 + i)
				Window.Resized(list, "cost.direct", function()
					runs = runs + 1
				end)
			end
			AssertEq(runs, 10, "every step redraws immediately when not dragging")
			AssertEq(Stats().totalTimers, 0, "no timer is scheduled when not dragging")
		end)
	end)

	Test("window_resize_cost: two lists of one window have independent throttle state", function()
		WithFakeClockAndTimer(function(AdvanceTo, Stats)
			local win = NewFrame(nil, true)
			Window.MakeResizable(win, "resize_cost_test_4", 200, 200, 1200, 900)
			local listA = NewFrame(win, true)
			local listB = NewFrame(win, true)
			local runsA, runsB = 0, 0
			local lastA, lastB = 0, 0

			BeginResize(win)
			AdvanceTo(0)
			listA:SetWidth(301)
			Window.Resized(listA, "cost.a", function()
				runsA = runsA + 1
				lastA = listA:GetWidth()
			end)
			AdvanceTo(0.02)
			listB:SetWidth(401)
			Window.Resized(listB, "cost.b", function()
				runsB = runsB + 1
				lastB = listB:GetWidth()
			end)
			AssertEq(runsA, 1, "listA runs immediately on its first step")
			AssertEq(runsB, 1, "listB runs immediately on its first step despite listA having run 0.02 s ago")

			AdvanceTo(0.04)
			listA:SetWidth(302)
			Window.Resized(listA, "cost.a", function()
				runsA = runsA + 1
				lastA = listA:GetWidth()
			end)
			AdvanceTo(0.06)
			listB:SetWidth(402)
			Window.Resized(listB, "cost.b", function()
				runsB = runsB + 1
				lastB = listB:GetWidth()
			end)
			AssertEq(Stats().maxConcurrent, 1, "both lists still share at most one active C_Timer")

			AdvanceTo(0.15)
			AssertEq(runsA, 2, "listA runs its pending redraw at 0.1 s")
			AssertEq(runsB, 2, "listB runs its pending redraw at 0.12 s")

			EndResize(win)
			AssertEq(runsA, 3, "listA gets its final redraw")
			AssertEq(runsB, 3, "listB gets its final redraw")
			AssertEq(lastA, 302, "listA final width")
			AssertEq(lastB, 402, "listB final width")
		end)
	end)

	Test("window_resize_cost: hidden region skips drag redraws and runs once on OnSizingEnd", function()
		WithFakeClockAndTimer(function(AdvanceTo)
			local win = NewFrame(nil, true)
			Window.MakeResizable(win, "resize_cost_test_5", 200, 200, 1200, 900)
			local hidden = NewFrame(win, false)
			local runs = 0

			BeginResize(win)
			for i = 1, 20 do
				AdvanceTo(i * 0.05)
				Window.Resized(hidden, "cost.hidden", function()
					runs = runs + 1
				end)
			end
			AssertEq(runs, 0, "hidden region runs nothing during the drag")

			EndResize(win)
			AssertEq(runs, 1, "hidden region runs once on OnSizingEnd")
		end)
	end)
end
