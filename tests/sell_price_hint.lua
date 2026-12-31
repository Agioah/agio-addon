-- Offline tests of the Sell view's price hints (SellPriceHint, #160): the reason a disabled Publicar gives on hover (one line,
-- shown only while the button is disabled), the player's price line in the competition list (no tooltip, its wheel goes to
-- the list, no click, its slide through Agio.Motion, its final place). Loaded by tests/run.lua:
--   assert(loadfile("../tests/sell_price_hint.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Hint = Agio.UI.SellPriceHint

	-- A fake frame of the client: the widget methods the hints call are stored or ignored, as the client would hold them.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(self, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "CreateAnimationGroup" then
					return function() return NewWidget("AnimationGroup") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetStringWidth" then return function() return 20 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(s) return s._shown end end
				if k == "Show" then return function(s) s._shown = true end end
				if k == "Hide" then return function(s) s._shown = false end end
				if k == "SetShown" then return function(s, v) s._shown = (v and true) or false end end
				if k == "SetText" then return function(s, v) s._text = tostring(v or "") end end
				if k == "GetText" then return function(s) return s._text end end
				if k == "SetScript" then return function(s, ev, fn) s._scripts[ev] = fn end end
				if k == "GetScript" then return function(s, ev) return s._scripts[ev] end end
				if k == "HookScript" then
					return function(s, ev, fn)
						local prev = s._scripts[ev]
						s._scripts[ev] = prev and function(...) prev(...) fn(...) end or fn
					end
				end
				if k == "SetPoint" or k == "ClearAllPoints" or k == "SetSize" or k == "SetHeight" or k == "SetWidth" then
					return function() end
				end
				return function() end
			end,
		})
	end

	-- Runs fn with the Motion module on (or off).
	local function WithMotion(on, fn)
		local savedDb = Agio.db
		Agio.db = { uiAnimationsEnabled = on }
		local ok, err = pcall(fn)
		Agio.db = savedDb
		if not ok then
			error(err, 0)
		end
	end

	-- Runs a test with the fake client's frames: every frame the hints create is a NewWidget.
	local function Scoped(fn)
		return function()
			local saved = _G.CreateFrame
			_G.CreateFrame = function(kind) return NewWidget(kind) end
			local ok, err = pcall(fn)
			_G.CreateFrame = saved
			if not ok then
				error(err, 0)
			end
		end
	end
	local function TestHint(name, fn)
		Test(name, Scoped(fn))
	end

	-- The client's tooltip stand-in: what the addon's tooltip shows (its lines) and whether it is shown.
	local function WithTooltip(fn)
		local saved = _G.GameTooltip
		local tip = { calls = {}, shown = false, lines = {} }
		function tip:SetOwner(owner, anchor) self.owner = owner; self.anchor = anchor; self.lines = {} end
		function tip:SetText(text) self.lines = { text } end
		function tip:AddLine(text) self.lines[#self.lines + 1] = text end
		function tip:Show() self.shown = true end
		function tip:Hide() self.shown = false end
		_G.GameTooltip = tip
		local ok, err = pcall(fn, tip)
		_G.GameTooltip = saved
		if not ok then
			error(err, 0)
		end
	end

	local function T(key, ...)
		return Agio.Strings.T("ah", key, ...)
	end

	TestHint("Sell price hints: a disabled Publicar shows its reason; an enabled one shows nothing", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			owner.IsMouseOver = function() return true end
			local reason = nil
			Hint.BindReason(owner, function() return reason end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.shown, false, "enabled: no tooltip")
			reason = T("sell_post_client_wait")
			owner._scripts.OnEnter(owner)
			AssertEq(tip.shown, true, "disabled: the reason is shown on hover")
			AssertEq(tip.lines[1], T("sell_post_client_wait"), "the reason is the one line of the tooltip")
			AssertEq(#tip.lines, 1, "nothing else is shown with it")
		end)
	end)

	TestHint("Sell price hints: an open reason follows its state and closes when the button is enabled or the pointer leaves", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			owner.IsMouseOver = function() return true end
			local reason = T("sell_post_busy")
			Hint.BindReason(owner, function() return reason end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.lines[1], T("sell_post_busy"), "shown with the reason of the moment")
			reason = T("sell_post_client_wait")
			Hint.RefreshReason()
			AssertEq(tip.lines[1], T("sell_post_client_wait"), "an open reason follows the new reason")
			reason = nil
			Hint.RefreshReason()
			AssertEq(tip.shown, false, "enabled again: the open reason closes")
			reason = T("sell_post_busy")
			owner._scripts.OnEnter(owner)
			owner._scripts.OnLeave(owner)
			AssertEq(tip.shown, false, "leaving the button closes it")
		end)
	end)

	TestHint("Sell price hints: a reason never shows another frame's text", function()
		WithTooltip(function(tip)
			local owner = NewWidget("Button")
			owner.IsMouseOver = function() return true end
			local other = NewWidget("Frame")
			Hint.BindReason(owner, function() return T("sell_post_busy") end)
			Hint.BindReason(other, function() return nil end)
			owner._scripts.OnEnter(owner)
			AssertEq(tip.shown, true, "the owner shows its reason")
			other._scripts.OnLeave(other)
			AssertEq(tip.shown, true, "a frame that holds no tooltip leaves the owner's tooltip alone")
		end)
	end)

	TestHint("Sell price line: the whole row takes the pointer for its wheel, shows no tooltip and takes no click", function()
		WithTooltip(function(tip)
			local box = NewWidget("Frame")
			local listWheel = 0
			box._scripts.OnMouseWheel = function(_, delta) listWheel = listWheel + delta end
			local line = Hint.CreateHereLine(box)
			AssertEq(line._scripts.OnClick, nil, "no click handler: a click on the line does nothing")
			AssertEq(line._scripts.OnEnter, nil, "no tooltip on the line")
			line._scripts.OnMouseWheel(line, 1)
			AssertEq(listWheel, 1, "the wheel on the line scrolls the list it sits in")
			AssertEq(tip.shown, false, "the line shows no tooltip")
		end)
	end)

	TestHint("Sell price line: it is drawn in its slot, hides from its click and a click never moves it", function()
		local box = NewWidget("Frame")
		local line = Hint.CreateHereLine(box)
		AssertEq(line._scripts.OnClick, nil, "the line has no click handler")
		AssertEq(line._tag._text, Agio.Strings.T("ah", "sell_here_tag"), "the tag reads Tu precio")
		WithMotion(true, function()
			Hint.PlaceHereLine(line, box, 60, -6, false)
			AssertEq(line._top, 60, "placed at its slot")
			line:Show()
			Hint.PlaceHereLine(line, box, 30, -6, true)
			AssertEq(line._top, 30, "the new place is recorded")
			AssertEq(Agio.Motion.IsProgressing(line), true, "a row click slides the line to its new place")
			Agio.Motion.TickForTests(1)
			AssertEq(Agio.Motion.IsProgressing(line), false, "the slide ends in the final place")
		end)
	end)

	TestHint("Sell price line: with the animations off the line lands at once, and a move without a click does not slide", function()
		local box = NewWidget("Frame")
		local line = Hint.CreateHereLine(box)
		WithMotion(false, function()
			Hint.PlaceHereLine(line, box, 60, -6, false)
			line:Show()
			Hint.PlaceHereLine(line, box, 30, -6, true)
			AssertEq(Agio.Motion.IsProgressing(line), false, "no slide with the animations off")
			AssertEq(line._top, 30, "the line is at its place at once")
		end)
		WithMotion(true, function()
			local other = Hint.CreateHereLine(box)
			Hint.PlaceHereLine(other, box, 60, -6, false)
			other:Show()
			Hint.PlaceHereLine(other, box, 90, -6, false)
			AssertEq(Agio.Motion.IsProgressing(other), false, "a move that is not a row click does not slide")
		end)
	end)

	TestHint("Sell price line (#264): thin slot is 16 px at default text size and grows at larger sizes", function()
		local saved = Agio.Config.Get("uiFontOffset")
		local ok, err = pcall(function()
			for offset, height in pairs({ [0] = 16, [1] = 16, [2] = 17, [4] = 19 }) do
				Agio.Config.Set("uiFontOffset", offset)
				AssertEq(Hint.HereLineHeight(), height, "slot height at text size " .. offset)
			end
		end)
		Agio.Config.Set("uiFontOffset", saved)
		if not ok then
			error(err, 0)
		end
	end)

	TestHint("Sell price line (#264): rows below move only by the slot height, with no overlap with either height", function()
		local SP = Agio.MODULES.SellPlanner
		local rowH = 30
		for _, hereH in ipairs({ 16, 19 }) do
			-- Without the line: every offer sits at (row - 1) * 30.
			AssertEq(SP.CompRowTop(nil, 1, rowH, hereH), 0, "no line row 1 at 0")
			AssertEq(SP.CompRowTop(nil, 2, rowH, hereH), 30, "no line row 2 at 30")
			AssertEq(SP.CompRowTop(nil, 3, rowH, hereH), 60, "no line row 3 at 60")

			-- First place (hereAt = 1): slot occupies [0, hereH), first offer starts at hereH.
			AssertEq(SP.CompSlotHeight(1, 1, rowH, hereH), hereH, "first slot uses hereH")
			AssertEq(SP.CompRowTop(1, 1, rowH, hereH), 0, "first slot starts at 0")
			AssertEq(SP.CompRowTop(1, 2, rowH, hereH), hereH, "offer below first slot moves only by hereH")
			AssertEq(SP.CompRowTop(1, 3, rowH, hereH), hereH + rowH, "second offer keeps rowH spacing")

			-- Middle place (hereAt = 2): offer 1 at 0, slot at [30, 30+hereH), offer 2 at 30+hereH.
			local midTop = SP.CompRowTop(2, 2, rowH, hereH)
			local nextTop = SP.CompRowTop(2, 3, rowH, hereH)
			AssertEq(midTop, rowH, "middle slot starts right after offer 1")
			AssertEq(nextTop, rowH + hereH, "offer after middle slot starts at slot bottom (no overlap)")
			AssertEq(nextTop - (midTop + hereH), 0, "zero gap and zero overlap below tag")

			-- Last place (hereAt = 6 for 5 offers): slot sits right after offer 5.
			AssertEq(SP.CompRowTop(6, 6, rowH, hereH), 5 * rowH, "last slot sits below last offer")
			AssertEq(SP.CompTotalHeight(5, 6, rowH, hereH), 5 * rowH + hereH, "total height adds only hereH")
		end
	end)

	TestHint("Sell price line (#264): last row stays whole at the end of the scroll", function()
		local SP = Agio.MODULES.SellPlanner
		local rowH = 30
		local hereH = 16
		local boxH = 150
		-- 8 offers + 1 thin slot = 9 drawn rows, slot at index 2 (height 16).
		local totalRows = 9
		local hereAt = 2
		local maxOff = SP.CompMaxScroll(totalRows, hereAt, boxH, rowH, hereH)
		local vis = SP.CompVisibleCount(totalRows, hereAt, maxOff, boxH, rowH, hereH)
		-- Sum the visible heights from maxOff + 1 to the end: must fit inside boxH and include row totalRows.
		local sum = 0
		for r = maxOff + 1, math.min(totalRows, maxOff + vis) do
			sum = sum + SP.CompSlotHeight(hereAt, r, rowH, hereH)
		end
		AssertTrue(sum <= boxH, "visible rows at end of scroll fit inside boxH")
		AssertEq(maxOff + vis, totalRows, "last row is visible and whole at max scroll")
	end)
end
