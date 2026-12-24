-- Offline test of the farm widget before it is ever built: StateForTests reads the state of a widget that has no frame and
-- no rows yet (the QA tests of the farm widget call it before they open the window). Loaded by tests/run.lua right after
-- Agio_Farm/UI/FarmWidget.lua, before any test shows the widget:
--   assert(loadfile("../tests/farm_widget_unbuilt.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Widget = Agio.FarmWidget
	AssertTrue(Widget ~= nil and type(Widget.StateForTests) == "function", "the farm widget is loaded")

	Test("Farm widget before it is built: StateForTests reads zero rows and no frame, without an error", function()
		AssertEq(Widget.IsShown(), false, "the window was never shown")
		local ok, st = pcall(Widget.StateForTests)
		AssertTrue(ok, "StateForTests does not fail before the build: " .. tostring(st))
		AssertEq(st.built, false, "the widget is not built yet")
		AssertEq(st.frame, nil, "there is no frame before the build")
		AssertEq(st.rows, 0, "there are no list rows before the build")
		AssertEq(#st.recentKeys, 0, "no recent item keys before the build")
		AssertEq(#st.recentSlots, 0, "no recent slots before the build")
		AssertEq(st.shown, false, "the window is not shown")
		AssertEq(st.leftShown, false, "the left panel is not there yet")
		AssertEq(st.footerShown, false, "the compact footer is not there yet")
		AssertEq(st.mode, "full", "the default mode is full")
	end)
end
