-- Offline tests for the Buzón subtitle: MailText.InboxSubtitle(mails, gold, sales) (the pure text rule: "N cartas · <gold>"
-- and the auction-sale part, its singular and plural, the English and Spanish variants, secret values and a fuzz that must
-- never error), the integration with the client (GetInboxNumItems returns both values and the FSM keeps the total), and a
-- source guard that the title carries no counter and the retired count keys are gone.
-- Loaded by tests/run.lua, which passes its helpers in:
--   assert(loadfile("../tests/mail_count_summary.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local MailText = Agio.MODULES.MailText
	local FSM = Agio.MODULES.MailFSM
	assert(MailText and FSM and Agio.Strings, "mail_count_summary: MailText, MailFSM and Agio.Strings must be loaded first")

	local NAN = 0 / 0
	local INF = math.huge

	-- Runs fn with the client locale set to the given value, then restores the previous GetLocale.
	local function WithLocale(locale, fn)
		local saved = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Secret-value sentinel: any comparison with it raises, so the code must not compare it before the check.
	local function Trap()
		error("the secret value was compared", 2)
	end
	local SECRET = setmetatable({}, { __lt = Trap, __le = Trap, __eq = Trap, __concat = Trap })

	-- ---------------------------------------------------------------------------
	-- The subtitle text (Spanish client)
	-- ---------------------------------------------------------------------------
	local ES_CASES = {
		{ 0, "0 oro", 0, "0 cartas · 0 oro" },
		{ 1, "1 oro", 0, "1 cartas · 1 oro" },
		{ 2, "2 oro", 0, "2 cartas · 2 oro" },
		{ 81, "1 oro 20 plata", 0, "81 cartas · 1 oro 20 plata" },
		{ 3, "x", 1, "3 cartas · x · 1 venta de la subasta" },
		{ 3, "x", 2, "3 cartas · x · 2 ventas de la subasta" },
		{ 3, "x", 0, "3 cartas · x" },
		{ nil, "x", nil, "0 cartas · x" },
		{ "81", "x", "2", "81 cartas · x · 2 ventas de la subasta" },
		{ "abc", "x", 1, "0 cartas · x · 1 venta de la subasta" },
		{ -5, "x", -1, "0 cartas · x" },
		{ 81.9, "x", 0.5, "81 cartas · x" },
		{ 4, "x", 1.9, "4 cartas · x · 1 venta de la subasta" },
		{ NAN, "x", NAN, "0 cartas · x" },
		{ INF, "x", INF, "0 cartas · x" },
		{ 5, "x", INF, "5 cartas · x" },
	}

	Test("MailText.InboxSubtitle: the subtitle follows the count rule (es)", function()
		WithLocale("esES", function()
			for i = 1, #ES_CASES do
				local c = ES_CASES[i]
				AssertEq(MailText.InboxSubtitle(c[1], c[2], c[3]), c[4], "case " .. i .. " (" .. tostring(c[1]) .. ", " .. tostring(c[3]) .. ")")
			end
		end)
	end)

	Test("MailText.InboxSubtitle: the auction-sale part is absent at 0 and singular at 1, plural at 2 and more (es)", function()
		WithLocale("esES", function()
			AssertTrue(not MailText.InboxSubtitle(5, "g", 0):find("subasta", 1, true), "no sales: no sales part")
			AssertEq(MailText.InboxSubtitle(5, "g", 1), "5 cartas · g · 1 venta de la subasta", "one sale: singular")
			AssertEq(MailText.InboxSubtitle(5, "g", 2), "5 cartas · g · 2 ventas de la subasta", "two sales: plural")
			AssertEq(MailText.InboxSubtitle(5, "g", 9), "5 cartas · g · 9 ventas de la subasta", "nine sales: plural")
		end)
	end)

	Test("MailText.InboxSubtitle: any locale other than es reads in English", function()
		WithLocale("enUS", function()
			AssertEq(MailText.InboxSubtitle(0, "g", 0), "0 mails · g", "zero")
			AssertEq(MailText.InboxSubtitle(1, "g", 0), "1 mails · g", "one, no sale")
			AssertEq(MailText.InboxSubtitle(81, "g", 0), "81 mails · g", "many")
			AssertEq(MailText.InboxSubtitle(3, "g", 1), "3 mails · g · 1 auction sale", "one sale")
			AssertEq(MailText.InboxSubtitle(3, "g", 2), "3 mails · g · 2 auction sales", "two sales")
			AssertEq(MailText.InboxSubtitle(nil, "g", nil), "0 mails · g", "unknown count")
		end)
		WithLocale("frFR", function()
			AssertEq(MailText.InboxSubtitle(3, "g", 2), "3 mails · g · 2 auction sales", "a locale with no complete translation reads in English")
		end)
	end)

	Test("MailText.InboxSubtitle: a secret value is unknown and is never compared", function()
		local savedSecret = _G.issecretvalue
		_G.issecretvalue = function(v)
			return rawequal(v, SECRET)
		end
		WithLocale("esES", function()
			AssertEq(MailText.InboxSubtitle(SECRET, "g", 0), "0 cartas · g", "a secret mail count reads as unknown")
			AssertEq(MailText.InboxSubtitle(5, "g", SECRET), "5 cartas · g", "a secret sale count reads as no sale")
			AssertEq(MailText.InboxSubtitle(SECRET, "g", SECRET), "0 cartas · g", "two secrets read as zero")
			AssertEq(MailText.InboxSubtitle(5, "g", 2), "5 cartas · g · 2 ventas de la subasta", "a plain count still reads")
		end)
		_G.issecretvalue = savedSecret
	end)

	Test("MailText.InboxSubtitle: never errors on any mix of odd values", function()
		local VALUES = { true, {}, print, "x", -1, 0.5, NAN, INF, false, SECRET, "7" }
		local savedSecret = _G.issecretvalue
		_G.issecretvalue = function(v)
			return rawequal(v, SECRET)
		end
		WithLocale("esES", function()
			local function Pick(i)
				if i == 0 then
					return nil
				end
				return VALUES[i]
			end
			for i = 0, #VALUES do
				for j = 0, #VALUES do
					local ok, text = pcall(MailText.InboxSubtitle, Pick(i), "g", Pick(j))
					AssertTrue(ok, "InboxSubtitle raised for (" .. i .. ", " .. j .. "): " .. tostring(text))
					AssertEq(type(text), "string", "a string for (" .. i .. ", " .. j .. ")")
				end
			end
		end)
		_G.issecretvalue = savedSecret
	end)

	Test("MailText.InboxSubtitle: the subtitle never shows a bare count over a total", function()
		WithLocale("esES", function()
			for n = 0, 120, 7 do
				for s = 0, 12, 3 do
					local text = MailText.InboxSubtitle(n, "g", s)
					AssertTrue(not text:find("/", 1, true), "no slash counter for (" .. n .. ", " .. s .. "): " .. text)
				end
			end
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Integration: the client returns both values and the FSM keeps the total
	-- ---------------------------------------------------------------------------
	Test("MailFSM.GetSummary keeps the client total from GetInboxNumItems (81 of 120)", function()
		local savedGet = _G.GetInboxNumItems
		local savedApi = FSM._api
		_G.GetInboxNumItems = function() return 81, 120 end
		FSM.ResetAPI()
		local sum = FSM.GetSummary()
		_G.GetInboxNumItems = savedGet
		FSM._api = savedApi
		AssertEq(sum.numItems, 81, "the visible list")
		AssertEq(sum.totalItems, 120, "the second return of GetInboxNumItems is not dropped")
		WithLocale("esES", function()
			AssertEq(MailText.InboxSubtitle(sum.numItems, "0 oro", sum.ahSalesCount), "81 cartas · 0 oro", "the subtitle counts the mails of the list")
		end)
	end)

	Test("MailFSM.GetSummary: 81 of 81 keeps both values equal", function()
		local savedGet = _G.GetInboxNumItems
		local savedApi = FSM._api
		_G.GetInboxNumItems = function() return 81, 81 end
		FSM.ResetAPI()
		local sum = FSM.GetSummary()
		_G.GetInboxNumItems = savedGet
		FSM._api = savedApi
		AssertEq(sum.numItems, 81, "the visible list")
		AssertEq(sum.totalItems, 81, "the total equals the list")
		WithLocale("esES", function()
			AssertEq(MailText.InboxSubtitle(sum.numItems, "0 oro", sum.ahSalesCount), "81 cartas · 0 oro", "no over-fifty note")
		end)
	end)

	Test("MailFSM: without the client inbox API the summary is 0 / 0", function()
		local savedGet = _G.GetInboxNumItems
		local savedApi = FSM._api
		_G.GetInboxNumItems = nil
		FSM.ResetAPI()
		local num, total = FSM._api.GetInboxNumItems()
		local sum = FSM.GetSummary()
		_G.GetInboxNumItems = savedGet
		FSM._api = savedApi
		AssertEq(num, 0, "no client API: no mails")
		AssertEq(total, 0, "no client API: no total")
		AssertEq(sum.totalItems, 0, "the summary reads zero")
	end)

	-- ---------------------------------------------------------------------------
	-- Source guard: the title has no counter and the retired count keys are gone
	-- ---------------------------------------------------------------------------
	Test("MailPanel: the title has no counter, the subtitle goes through InboxSubtitle and the retired count keys are gone", function()
		local fh = assert(io.open("Agio_Mail/UI/MailPanel.lua", "rb"), "cannot open MailPanel.lua")
		local src = fh:read("*a")
		fh:close()
		AssertTrue(not src:find("mail_count_summary", 1, true), "MailPanel.lua must not use mail_count_summary")
		AssertTrue(not src:find("mail_over_note", 1, true), "MailPanel.lua must not use mail_over_note")
		AssertTrue(not src:find("CountSummary", 1, true), "MailPanel.lua must not use the removed CountSummary")
		AssertTrue(src:find("MailText.InboxSubtitle", 1, true) ~= nil, "MailPanel.lua builds the Buzón subtitle with MailText.InboxSubtitle")
		AssertTrue(src:find('title = SectionTitle("mail_title")', 1, true) ~= nil, "the title is the plain mail_title, with no count")
		for _, key in ipairs({ "mail_count_one", "mail_count_many", "mail_count_of" }) do
			AssertEq(Agio.Strings.T("mail", key), key, key .. " is gone from MailText (the lookup returns the key)")
		end
		WithLocale("esES", function()
			AssertEq(Agio.Strings.T("mail", "mail_title"), "Buzón", "the Spanish title is Buzón, with no count")
		end)
		WithLocale("enUS", function()
			AssertEq(Agio.Strings.T("mail", "mail_title"), "Mail", "the English title is Mail, with no count")
		end)
	end)
end
