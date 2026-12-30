-- Offline tests of the fade of a list that is ordered again (OfferGrid.NewOrderFade): only the rows on screen that got another
-- item fade. Loaded by tests/run.lua:
--   assert(loadfile("../tests/order_fade.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq)
	local Agio = _G.Agio

	-- Runs fn(fade, Draw, faded): Draw(view, keys, still) draws the rows, `faded` lists the rows that faded in that draw.
	local function WithFade(fn)
		local realIn, realStop = Agio.Motion.Reveal, Agio.Motion.CancelProgress
		local rows, faded = {}, {}
		for i = 1, 4 do
			rows[i] = { index = i, alpha = 1, SetAlpha = function(self, a) self.alpha = a end }
		end
		Agio.Motion.Reveal = function(row)
			row.alpha = 0
			faded[#faded + 1] = row.index
		end
		Agio.Motion.CancelProgress = function() end
		local fade = Agio.UI.OfferGrid.NewOrderFade()
		local function Draw(view, keys, still)
			for i = #faded, 1, -1 do
				faded[i] = nil
			end
			local drawn = {}
			for i = 1, #keys do
				drawn[i] = { row = rows[i], key = keys[i], still = still == i }
			end
			fade.Drawn(view, drawn)
			return table.concat(faded, ",")
		end
		local ok, err = pcall(fn, Draw, rows)
		Agio.Motion.Reveal, Agio.Motion.CancelProgress = realIn, realStop
		if not ok then
			error(err, 0)
		end
	end

	Test("Order fade: only the rows whose item changed place fade", function()
		WithFade(function(Draw)
			AssertEq(Draw("price|0", { "a", "b", "c", "d" }), "", "the first draw fades nothing")
			AssertEq(Draw("price|0", { "a", "b", "c", "d" }), "", "nor the same order")
			AssertEq(Draw("price|0", { "a", "c", "b", "d" }), "2,3", "the two rows that swapped")
		end)
	end)

	Test("Order fade: a scroll or another list fades nothing, and a row that must stay still never fades", function()
		WithFade(function(Draw)
			Draw("price|0", { "a", "b", "c" })
			AssertEq(Draw("price|3", { "d", "e", "f" }), "", "a scroll")
			AssertEq(Draw("name|3", { "f", "e", "d" }), "", "an order the player picked")
			AssertEq(Draw("name|3", { "d", "e", "f" }, 1), "3", "a still row keeps its alpha")
		end)
	end)

	Test("Order fade: a draw in the middle of a fade leaves no row half seen", function()
		WithFade(function(Draw, rows)
			Draw("price|0", { "a", "b" })
			Draw("price|0", { "b", "a" })
			AssertEq(rows[1].alpha, 0, "the row is fading")
			Draw("price|0", { "b", "a" })
			AssertEq(rows[1].alpha, 1, "the next draw shows it whole")
		end)
	end)
end
