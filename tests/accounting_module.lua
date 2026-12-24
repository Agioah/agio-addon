-- Offline tests of the boundary of the accounting module (Agio_Accounting). Without it the core and the other modules run and
-- leave no trace of the accounting: no tab, no page, no minimap menu entry, no event hook that writes, no saved key, no
-- log. With it, the same entry points record and show as before.
-- tests/run.lua loads the module in two steps: Absent runs first (the Dashboard host, the AH services and the mail FSM are
-- loaded, the accounting files are not), then the accounting files load, then Present runs.
--   local M = assert(loadfile("../tests/accounting_module.lua"))()
--   M.Absent(Test, AssertEq, AssertTrue)
--   ...load the Agio_Accounting files...
--   M.Present(Test, AssertEq, AssertTrue)

local M = {}

-- The deployable modules: every Lua file of their TOCs (the development-only QA tester is not one of them).
local DEPLOYABLE_TOCS = {
	"Agio/Agio.toc",
	"Agio_AH/Agio_AH.toc",
	"Agio_Farm/Agio_Farm.toc",
	"Agio_History/Agio_History.toc",
	"Agio_Mail/Agio_Mail.toc",
	"Agio_Professions/Agio_Professions.toc",
	"Agio_Tooltips/Agio_Tooltips.toc",
	"Agio_Deals/Agio_Deals.toc",
}

local function ReadFile(path)
	local fh = assert(io.open(path, "r"), "cannot open " .. path)
	local text = fh:read("*a")
	fh:close()
	return text
end

-- The Lua files a TOC lists, relative to addons/.
local function TocLuaFiles(tocPath)
	local dir = tocPath:match("^(.-)/[^/]+$")
	local out = {}
	for entry in ReadFile(tocPath):gmatch("[^\r\n]+") do
		local file = entry:gsub("^%s+", ""):gsub("%s+$", "")
		if file ~= "" and not file:match("^#") and file:match("%.lua$") then
			out[#out + 1] = dir .. "/" .. file:gsub("\\", "/")
		end
	end
	return out
end

-- The saved log lines (AgioLogDB, every day) and how many of the lines after `from` mention a word.
local function LogLines()
	local out = {}
	local db = _G.AgioLogDB
	if type(db) ~= "table" or type(db.days) ~= "table" then
		return out
	end
	for _, day in ipairs(db.days) do
		for _, line in ipairs(day.entries or {}) do
			out[#out + 1] = line
		end
	end
	return out
end

local function CountLinesAfter(from, word)
	local lines = LogLines()
	local n = 0
	for i = from + 1, #lines do
		if tostring(lines[i]):lower():find(word, 1, true) then
			n = n + 1
		end
	end
	return n, #lines
end

function M.Absent(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local EV = Agio.Contracts.EVENTS

	Test("Accounting module absent: it registers nothing (no page, no minimap menu entry)", function()
		AssertEq(Agio.Modules.Has("accounting"), false, "the accounting module is not registered")
		AssertEq(Agio.Accounting, nil, "the accounting code is not loaded")
		for _, entry in ipairs(Agio.Modules.MinimapMenuEntries()) do
			AssertTrue(entry.key ~= "accounting", "no accounting entry in the minimap menu")
		end
		for _, spec in Agio.Modules.Each() do
			AssertTrue(spec.key ~= "accounting", "no accounting spec in the registry")
			for _, page in ipairs(spec.pages) do
				AssertTrue(page.key ~= "accounting", "no accounting configuration page")
			end
		end
	end)

	Test("Accounting module absent: the Dashboard has no tab, and nothing opens it", function()
		AssertEq(#Agio.UI.DashboardFrame.TabKeys(), 0, "the Dashboard host has no tab without the module")
		local created = 0
		local prevCreate = _G.CreateFrame
		_G.CreateFrame = function(...)
			created = created + 1
			return prevCreate and prevCreate(...) or nil
		end
		local ok, err = pcall(Agio.UI.ToggleDashboard)
		_G.CreateFrame = prevCreate
		AssertTrue(ok, "ToggleDashboard failed without tabs: " .. tostring(err))
		AssertEq(created, 0, "ToggleDashboard creates no window when no tab is registered")
	end)

	Test("Accounting module absent: its preferences are not declared by the core", function()
		AssertEq(Agio.Config.Get("accColumns"), nil, "the grid columns are the module's preference")
		AssertEq(Agio.Config.Get("accColumnOrder"), nil, "the grid order is the module's preference")
		AssertEq(Agio.Config.Get("accountingEnabled"), nil, "the switch is the addon's enable state, not a preference")
	end)

	Test("Accounting module absent: AH, mail, character and merchant events write nothing and log nothing", function()
		-- The saved store is the addon's own (Config.Init creates it at load). When no test before this one left it, the check
		-- makes a fresh one and puts back what it found, so the other tests do not see it.
		local savedDB, savedTWDB = _G.AgioDB, Agio.db
		local fresh = type(Agio.db) ~= "table"
		if fresh then
			_G.AgioDB = nil
			Agio.db = nil
			Agio.Config.Init()
		end
		local ok, err = pcall(function()
			AssertTrue(type(Agio.db) == "table", "the saved store exists for this check")
			local _, before = CountLinesAfter(0, "accounting")
			Agio.Events.Emit(EV.AH_BUY_COMPLETED, { itemKey = "i:2589", name = "Linen Cloth", qty = 5, totalCopper = 5000 })
			Agio.Events.Emit(EV.AH_AUCTION_POSTED, { itemKey = "i:2589", name = "Linen Cloth", qty = 2, unitPrice = 2500, deposit = 40 })
			Agio.Events.Emit(EV.AH_AUCTION_CANCELLED, { itemKey = "i:2589", name = "Linen Cloth", qty = 2, unitPrice = 2500 })
			Agio.Events.Emit(EV.MAIL_TAKE_CAPTURE, 1)
			Agio.Events.Emit(EV.MAIL_CLIENT_CALL_BEGIN)
			Agio.Events.Emit(EV.MAIL_CLIENT_CALL_END)
			Agio.Events.Emit(EV.CHARACTER_FORGOTTEN, "Nadie-realm")
			for _, ev in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "TAXIMAP_OPENED", "TAXIMAP_CLOSED", "MAIL_SHOW",
				"MAIL_CLOSED", "MAIL_INBOX_UPDATE", "QUEST_TURNED_IN" }) do
				Agio.Events.FireWoWEventForTests(ev)
			end
			AssertEq(Agio.db.accounting, nil, "no accounting store is created or written")
			local mentions = CountLinesAfter(before, "accounting")
			AssertEq(mentions, 0, "no log line of the accounting")
		end)
		if fresh then
			_G.AgioDB, Agio.db = savedDB, savedTWDB
		end
		if not ok then
			error(err, 0)
		end
	end)

	Test("Accounting module absent: the auction mail classifier stays in the core and still answers", function()
		AssertEq(Agio.AuctionMail.IsSubject("Hola, ¿qué tal?"), false, "an unrelated subject is not an auction mail")
		AssertEq(Agio.AuctionMail.IsSender(nil), false, "a nil sender is not the auction house")
	end)

	Test("Accounting module absent: no core or module file names the accounting object or its switch", function()
		for _, toc in ipairs(DEPLOYABLE_TOCS) do
			for _, path in ipairs(TocLuaFiles(toc)) do
				for line in ReadFile(path):gmatch("[^\r\n]+") do
					if not line:match("^%s*%-%-") then
						AssertTrue(not line:find("Agio.Accounting", 1, true), path .. " names Agio.Accounting: " .. line)
						AssertTrue(not line:find("accountingEnabled", 1, true), path .. " names accountingEnabled: " .. line)
					end
				end
			end
		end
	end)

	Test("Accounting module absent: the core TOC lists no accounting file", function()
		for _, toc in ipairs({ "Agio/Agio.toc" }) do
			for line in ReadFile(toc):gmatch("[^\r\n]+") do
				if not line:match("^##") then
					AssertTrue(not line:find("Accounting", 1, true) and not line:find("ByItem", 1, true),
						toc .. " lists an accounting file: " .. line)
				end
			end
		end
	end)
end

function M.Present(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local EV = Agio.Contracts.EVENTS

	Test("Accounting module present: it registers its page and its minimap menu entry", function()
		AssertEq(Agio.Modules.Has("accounting"), true, "the accounting module is registered")
		local found = nil
		for _, spec in Agio.Modules.Each() do
			if spec.key == "accounting" then
				found = spec
			end
		end
		AssertTrue(found ~= nil, "the accounting spec is in the registry")
		AssertEq(found.addon, "Agio_Accounting", "the spec names its addon folder")
		AssertEq(found.pages[1] and found.pages[1].key, "accounting", "its configuration page is the accounting page")
		local menuEntry = nil
		for _, entry in ipairs(Agio.Modules.MinimapMenuEntries()) do
			if entry.key == "accounting" then
				menuEntry = entry
			end
		end
		AssertTrue(menuEntry ~= nil, "the accounting entry is in the minimap menu")
		AssertEq(menuEntry.label, Agio.Strings.T("accounting", "menu_accounting"), "the menu shows the accounting label")
		AssertEq(menuEntry.hint, nil, "the accounting entry has no hint")
	end)

	Test("Accounting module present: the Dashboard shows its three accounting tabs in order", function()
		local keys = Agio.UI.DashboardFrame.TabKeys()
		AssertEq(keys[1], "summary", "the overview (Visión general) is the first tab")
		AssertEq(keys[2], "moves", "the movements (Movimientos) is the second tab")
		AssertEq(keys[3], "items", "the items (Objetos) is the third tab")
	end)

	Test("Accounting module present: its preferences are declared and read", function()
		AssertTrue(Agio.Config.Get("accColumns") ~= nil, "the grid columns are declared by the module")
		AssertTrue(Agio.Config.Get("accColumnOrder") ~= nil, "the grid order is declared by the module")
	end)

	Test("Accounting module present: an AH posting is recorded by the ledger through the event", function()
		local before = 0
		if Agio.db and type(Agio.db.accounting) == "table" then
			before = #Agio.AccountingLedger.Entries(Agio.db.accounting)
		end
		Agio.Events.Emit(EV.AH_AUCTION_POSTED, { itemKey = "i:2589", name = "Linen Cloth", qty = 2, unitPrice = 2500, deposit = 40 })
		AssertEq(#Agio.AccountingLedger.Entries(Agio.db.accounting), before + 1, "the posting is one ledger entry")
	end)

	Test("Accounting module present: the menu entry opens the Dashboard without an error", function()
		local action = nil
		for _, entry in ipairs(Agio.Modules.MinimapMenuEntries()) do
			if entry.key == "accounting" then
				action = entry.onClick
			end
		end
		AssertTrue(type(action) == "function", "the accounting entry has an action")
		local ok, err = pcall(action)
		AssertTrue(ok, "the menu entry failed: " .. tostring(err))
	end)
end

return M
