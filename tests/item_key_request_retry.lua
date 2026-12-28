-- Offline tests for the item name request of Agio.ItemKey.GetName: an item the client has not loaded is asked for once, asked
-- again only after the client answers a request with a failure (ITEM_DATA_LOAD_RESULT, success not true), at most three
-- requests in the session, and never on a timer. Loaded by tests/run.lua after ItemKey.lua and Events.lua.
-- Loaded as: assert(loadfile("../tests/item_key_request_retry.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local ItemKey = Agio.ItemKey
	local ID = 9001

	--- Runs fn with a client that has no name for ID until state.name is set, and a recorder of the load requests. The client
	--- functions and the session of ItemKey are restored afterwards.
	local function WithClient(fn)
		local savedHas, savedInfo, savedRequest = Agio.Client.Has, Agio.Client.GetItemInfo, Agio.Client.RequestLoadItemDataByID
		local state = { name = nil, requests = {} }
		Agio.Client.Has = function(name)
			return name == "GetItemInfo" or name == "RequestLoadItemDataByID"
		end
		Agio.Client.GetItemInfo = function(id)
			if id == ID then
				return state.name
			end
			return nil
		end
		Agio.Client.RequestLoadItemDataByID = function(id)
			state.requests[#state.requests + 1] = id
		end
		ItemKey.ResetForTests()
		local ok, err = pcall(fn, state)
		ItemKey.ResetForTests()
		Agio.Client.Has, Agio.Client.GetItemInfo, Agio.Client.RequestLoadItemDataByID = savedHas, savedInfo, savedRequest
		if not ok then
			error(err, 0)
		end
	end

	local function FailedAnswer()
		Agio.Events.FireWoWEventForTests("ITEM_DATA_LOAD_RESULT", ID, false)
	end

	Test("ItemKey names: an unknown item is asked once while no answer comes", function()
		WithClient(function(state)
			local label = ItemKey.NumberLabel(ID)
			AssertEq(ItemKey.GetName(ID), label, "no name yet: the label of the unknown item")
			ItemKey.GetName(ID)
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 1, "one request for many reads while no answer comes")
		end)
	end)

	Test("ItemKey names: after a failed answer the next read asks again, and a second failure asks a third time", function()
		WithClient(function(state)
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 1, "the first request")
			FailedAnswer()
			AssertEq(#state.requests, 1, "a failed answer sends nothing by itself: the next read asks")
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 2, "the read after the failure asks again")
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 2, "one request per failed answer, not one per read")
			FailedAnswer()
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 3, "the second failure asks a third time")
		end)
	end)

	Test("ItemKey names: the requests are bounded at three, whatever the answers", function()
		WithClient(function(state)
			ItemKey.GetName(ID)
			FailedAnswer()
			ItemKey.GetName(ID)
			FailedAnswer()
			ItemKey.GetName(ID)
			FailedAnswer()
			ItemKey.GetName(ID)
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 3, "no fourth request after three failed answers")
		end)
	end)

	Test("ItemKey names: a failed answer for an item never asked in this session asks nothing", function()
		WithClient(function(state)
			FailedAnswer()
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 1, "the first read is the one request, as before")
		end)
	end)

	Test("ItemKey names: the name the client gives after a failed answer is returned at once, and no request follows", function()
		WithClient(function(state)
			ItemKey.GetName(ID)
			FailedAnswer()
			state.name = "Hierro"
			AssertEq(ItemKey.GetName(ID), "Hierro", "the client has the name on the next read")
			ItemKey.GetName(ID)
			AssertEq(#state.requests, 1, "a name that is known is not asked for again, failed answer or not")
		end)
	end)
end
