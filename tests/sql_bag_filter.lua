-- Offline tests for the Mail item search after the SQL filter removal: Agio_Mail has no SqlBagFilter module or SQL
-- syntax; every item search of the Mail module uses the shared Agio.ItemMatch matcher (plain words, ";" alternatives,
-- case and accents folded, "%" and "_" literal characters).
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/sql_bag_filter.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FSM = Agio.MODULES.MailFSM
	local ItemMatch = Agio.ItemMatch
	assert(FSM and ItemMatch, "sql_bag_filter: MailFSM and ItemMatch must be loaded first")

	local function Read(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	Test("Mail search: SqlBagFilter is gone and no Mail module keeps SQL LIKE syntax or per-alt SQL memory", function()
		AssertEq(Agio.MODULES.SqlBagFilter, nil, "SqlBagFilter is not registered")
		local fh = io.open("Agio_Mail/Modules/SqlBagFilter.lua", "rb")
		if fh then
			fh:close()
		end
		AssertEq(fh == nil, true, "Agio_Mail/Modules/SqlBagFilter.lua is removed")
		local toc = Read("Agio_Mail/Agio_Mail.toc")
		AssertEq(toc:find("SqlBagFilter", 1, true), nil, "the Mail TOC does not list SqlBagFilter")
		local FSMsrc = Read("Agio_Mail/Modules/MailFSM.lua")
		AssertEq(FSMsrc:find("SqlBagFilter", 1, true), nil, "MailFSM uses Agio.ItemMatch, not SqlBagFilter")
		AssertEq(FSMsrc:find("mailAltMemory", 1, true), nil, "MailFSM uses no mailAltMemory")
		local panel = Read("Agio_Mail/UI/MailPanel.lua")
		AssertEq(panel:find("sqlInput", 1, true), nil, "the window has no SQL input")
		AssertEq(panel:find("%all%", 1, true), nil, "the window has no %all% pattern")
	end)

	Test("Mail search: shared ItemMatch words, ';' alternatives, accent folding and literal % and _", function()
		AssertEq(ItemMatch.Matches("Mena de Cobre", "cobre"), true, "a word inside the name matches")
		AssertEq(ItemMatch.Matches("Poción de Maná Mayor", "pocion; mana"), true, "accents fold and ';' splits alternatives")
		AssertEq(ItemMatch.Matches("Arcanite Bar", "bar"), true, "a substring matches anywhere")
		AssertEq(ItemMatch.Matches("Arcanite Bar", "%bar%"), false, "% is a literal character, not a wildcard")
		AssertEq(ItemMatch.Matches("Arcanite _ar", "_"), true, "_ is a literal character too")
		AssertEq(ItemMatch.Matches("Black Lotus", "lotus"), true, "no exact-name rule: a part of the name matches")
		AssertEq(ItemMatch.Matches("Black Lotus", " "), true, "a blank search matches everything")
		AssertEq(ItemMatch.Matches("Black Lotus", "; ;"), true, "empty alternatives are ignored, like an empty search")
	end)

	Test("Mail search: the bag scan uses the shared matcher and a manual selection overrides it", function()
		local savedApi = FSM._api
		local bag = {
			{ itemID = 1001, name = "Hilo de Lino", stackCount = 5 },
			{ itemID = 1002, name = "Piedra de Luz", stackCount = 3 },
			{ itemID = 1003, name = "Hilo de Seda", stackCount = 2 },
		}
		FSM._api = {
			GetContainerNumSlots = function(b) return (b == 0) and #bag or 0 end,
			GetContainerItemInfo = function(b, slot)
				local e = b == 0 and bag[slot] or nil
				if not e then return nil end
				return { itemID = e.itemID, stackCount = e.stackCount, isLocked = false, isBound = e.isBound == true, name = e.name }
			end,
			GetItemInfo = function() return nil end,
			GetTime = function() return 0 end,
			After = function() end,
		}
		local batches = FSM.BuildSendBatches("lino; seda")
		local ids = {}
		for _, b in ipairs(batches) do
			for _, it in ipairs(b) do ids[#ids + 1] = it.itemID end
		end
		table.sort(ids)
		AssertEq(table.concat(ids, ","), "1001,1003", "words with ';' match both item names")
		batches = FSM.BuildSendBatches("lino", { [1002] = true })
		AssertEq(#batches, 1, "one batch for the selection")
		AssertEq(batches[1][1].itemID, 1002, "the manual selection overrides the search")
		bag[1] = { itemID = 1001, name = "Hilo de Lino", stackCount = 1, isBound = true }
		batches = FSM.BuildSendBatches("", nil, true)
		AssertEq(#batches, 1, "bound items are never listed")
		AssertEq(#batches[1], 2, "only the two unbound stacks remain")
		FSM._api = savedApi
	end)
end
