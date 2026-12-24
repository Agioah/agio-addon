-- Profit advisor: a click on a recipe row toggles its expansion. A click on the expanded row collapses it; a click on
-- another row expands that one. The rule lives in AdvisorModel.ToggleExpanded, which the row click handler calls.
return function(Test, AssertEq, AssertTrue)

local Model = _G.Agio.MODULES.AdvisorModel

Test("Advisor: a click on an expanded recipe row collapses it", function()
	AssertTrue(Model.ToggleExpanded(1001, 1001) == nil, "the expanded row collapses to nothing expanded")
end)

Test("Advisor: a click on a collapsed recipe row expands it", function()
	AssertEq(Model.ToggleExpanded(nil, 1001), 1001, "nothing expanded: the clicked row expands")
end)

Test("Advisor: a click on another row moves the expansion to it", function()
	AssertEq(Model.ToggleExpanded(1001, 2002), 2002, "the clicked row replaces the expanded one")
end)

Test("Advisor: expand, collapse and expand again through the click sequence", function()
	local expanded = nil
	expanded = Model.ToggleExpanded(expanded, 1001)
	AssertEq(expanded, 1001, "first click expands")
	expanded = Model.ToggleExpanded(expanded, 1001)
	AssertEq(expanded, nil, "second click collapses")
	expanded = Model.ToggleExpanded(expanded, 1001)
	AssertEq(expanded, 1001, "third click expands again")
end)

end
