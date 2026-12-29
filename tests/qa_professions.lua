-- Offline tests of the Professions QA tests (Agio_QA Core/Catalog.lua: prof_recipes, prof_missing, prof_materials and
-- prof_alts, one per section of the Professions window). Each one opens the window on its section with rows built from the
-- prototype's recipes (Core/ClientProfessions.lua); Teardown puts back the craft queue, the client's profession calls, the
-- window's section and the window's caches. The profession calls that would open or craft are refused and logged, never
-- sent to the client.
-- Loaded by tests/run.lua after tests/qa_prototype_samples.lua (the QA addon's files are loaded by tests/qa_tester.lua).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local QA = Agio.QA
	local Fixtures = QA.Fixtures
	local Advisor = Agio.UI and Agio.UI.ProfitAdvisor
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local CQ = Agio.CraftQueue

	local PROF_TESTS = { "prof_recipes", "prof_missing", "prof_materials", "prof_alts" }
	local SECTION_OF = {
		prof_recipes = "recipes",
		prof_missing = "missing",
		prof_materials = "materials",
		prof_alts = "alts",
	}

	-- The widgets the advisor builds: a stand-in frame that keeps its children, text, size and shown state, and answers any other
	-- method with nothing (the same model the advisor's shell tests use). Timers run at once, so the row build finishes inside
	-- the test (the game builds the rows in batches on later frames, and the QA waits for them).
	local function NewWidget(kind, name, parent)
		local w = { _kind = kind, _name = name, _parent = parent, _text = "", _children = {}, _scripts = {}, _shown = true }
		if type(parent) == "table" and parent._children then
			parent._children[#parent._children + 1] = w
		end
		if name then
			_G[name] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateFontString" then return function(self) return NewWidget("FontString", nil, self) end end
				if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" then
					return function(self) return NewWidget("Texture", nil, self) end
				end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetStringWidth" then return function(self) return math.ceil(6 * #tostring(self._text or "")) end end
				if k == "SetSize" then return function(self, w2, h2) self._w, self._h = w2, h2 end end
				if k == "SetWidth" then return function(self, w2) self._w = w2 end end
				if k == "SetHeight" then return function(self, h2) self._h = h2 end end
				if k == "GetWidth" then return function(self) return self._w or 200 end end
				if k == "GetHeight" then return function(self) return self._h or 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetScript" or k == "HookScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	--- Runs fn with the widget stand-in and the synchronous timers, restored afterwards.
	local function WithWidgets(fn)
		local saved = { createFrame = _G.CreateFrame, timer = _G.C_Timer }
		_G.CreateFrame = function(kind, name, parent) return NewWidget(kind, name, parent) end
		_G.C_Timer = {
			After = function(_, cb) if type(cb) == "function" then cb() end end,
			NewTicker = function() return { Cancel = function() end } end,
			NewTimer = function() return { Cancel = function() end } end,
		}
		local ok, err = pcall(fn)
		_G.CreateFrame, _G.C_Timer = saved.createFrame, saved.timer
		if not ok then
			error(err, 0)
		end
	end
	local function IndexOf(id)
		for i = 1, #QA.Catalog do
			if QA.Catalog[i].id == id then
				return i
			end
		end
		return nil
	end

	--- Runs fn with a character key (the craft queue and the alts are per character), restored afterwards. A failed assertion
	--- inside fn closes the QA test it opened: its swapped references are put back before the next test runs.
	local function WithCharacter(fn)
		local chars = Agio.Characters
		local savedKey = chars.GetCurrentKey
		chars.GetCurrentKey = function() return "Tester@normal" end
		local ok, err = pcall(WithWidgets, function()
			local done, e = pcall(fn)
			if not done then
				QA.Close()
				error(e, 0)
			end
		end)
		chars.GetCurrentKey = savedKey
		if not ok then
			error(err, 0)
		end
	end

	--- The client's profession functions as they are before a test (the identity of each one).
	local function ClientSnapshot()
		local ts = _G.C_TradeSkillUI
		local snap = { table = ts, professions = _G.GetProfessions, professionInfo = _G.GetProfessionInfo, fields = {} }
		if type(ts) == "table" then
			for _, name in ipairs({ "GetBaseProfessionInfo", "GetAllRecipeIDs", "GetRecipeInfo", "GetRecipeSchematic",
				"GetRecipeSourceText", "GetRecipeCooldown", "GetRecipeRequirements", "OpenTradeSkill", "CraftRecipe" }) do
				snap.fields[name] = ts[name]
			end
		end
		return snap
	end

	local function AssertClientRestored(before, label)
		AssertEq(_G.C_TradeSkillUI, before.table, label .. ": the profession namespace is the one the client had")
		AssertEq(_G.GetProfessions, before.professions, label .. ": GetProfessions is the client's again")
		AssertEq(_G.GetProfessionInfo, before.professionInfo, label .. ": GetProfessionInfo is the client's again")
		if type(before.table) == "table" then
			for name, fn in pairs(before.fields) do
				AssertEq(_G.C_TradeSkillUI[name], fn, label .. ": " .. name .. " is the client's again")
			end
		end
	end

	local function LogHas(event, level)
		for _, e in ipairs(Agio.GetLogs()) do
			if e.event == event and e.level == level then
				return true
			end
		end
		return false
	end

	Test("QA professions: the four tests are in the catalogue, one per section of the Professions window, with their name keys", function()
		for _, id in ipairs(PROF_TESTS) do
			local index = IndexOf(id)
			AssertTrue(index ~= nil, id .. " is in the catalogue")
			local name = QA.Catalog[index].name
			AssertTrue(name:match("^t_prof_") ~= nil, id .. " names a t_prof_ key")
			AssertTrue(QA.Text(name, 1) ~= name, id .. " has a text in the language shown")
			AssertTrue(SECTION_OF[id] ~= nil, id .. " has its section")
		end
	end)

	Test("QA professions: the prototype's recipes are the sample items, Sastrería lists its tela, capa and hombreras and the Moonclothe pattern", function()
		local ids = Fixtures.ProfessionRecipeIDs("Sastrería")
		AssertEq(#ids, 4, "Sastrería: three recipes of the prototype and the unknown pattern")
		local withProduct, learnable, unknown = 0, 0, 0
		for _, id in ipairs(ids) do
			local rec = Fixtures.ProfessionRecipe(id)
			AssertTrue(rec ~= nil, "every listed recipe has its record")
			if rec.product then
				withProduct = withProduct + 1
			end
			-- An unknown recipe is the one that carries its source text; the others are the prototype's known or learnable recipes.
			if rec.source ~= nil then
				unknown = unknown + 1
			else
				learnable = learnable + 1
			end
		end
		AssertEq(withProduct, 4, "every recipe of Sastrería has a product (the pattern's is the Moonclothe bag)")
		AssertEq(learnable, 3, "three known or learnable recipes: tela, capa and hombreras")
		AssertEq(unknown, 1, "one unknown recipe: the Moonclothe pattern")
		local tela = Fixtures.ProfessionRecipeOfProduct("tela")
		AssertTrue(tela ~= nil and tela.known == true, "the tela recipe is known")
		AssertEq(tela.product.id, 14047, "the tela product is the Runecloth sample item (its real id)")
	end)

	Test("QA professions: the prototype's bag counts, vendor price of Essence of Water and alts with skill and cooldown are in the fixtures", function()
		local tela = Fixtures.SampleOf("i:14047")
		AssertEq(Fixtures.ProfBagCount(tela), 3, "the bags hold three runecloth (prototype BAGS0)")
		local agua = Fixtures.SampleOf("i:7080")
		AssertEq(Fixtures.ProfVendorBuy(agua), 3500, "the vendor buys the sample Essence of Water at 35 silver (prototype NPC)")
		local now = _G.time()
		local alts = Fixtures.ProfessionCharacters(now)
		local mordath = alts["Mordath-Forever"]
		AssertTrue(mordath ~= nil, "Mordath is an alt of the account")
		AssertEq(mordath.professions[1].skill, 350, "Mordath's skill is the prototype's 350")
		AssertEq(mordath.cooldowns[164].readyAt, now + 3000 * 60, "Mordath's blacksmithing cooldown ends 3000 minutes from now")
		AssertEq(mordath.follow, true, "Mordath is followed")
		local kaelri = alts["Kaelri-Forever"]
		AssertEq(kaelri.cooldowns, nil, "Kaelri has no cooldown (ready)")
		AssertEq(kaelri.follow, false, "Kaelri is not followed")
	end)

	Test("QA professions: each test opens the advisor on its section with rows, and the window is the test's main frame", function()
		WithCharacter(function()
			for _, id in ipairs(PROF_TESTS) do
				local ok = QA.RunTest(IndexOf(id))
				AssertTrue(ok, id .. " runs without an error")
				AssertEq(QA.active.status, "shown", id .. " is shown, not partial: " .. tostring(QA.active.message))
				AssertTrue(Advisor.IsShown(), id .. " shows the advisor")
				AssertEq(Advisor.GetActiveSection(), SECTION_OF[id], id .. " shows its section")
				AssertEq(QA.MainFrame(), _G.AgioProfitAdvisor, id .. " frames the advisor window")
				QA.Close()
				AssertTrue(not Advisor.IsShown(), id .. " hides the advisor at Close")
			end
		end)
	end)

	Test("QA professions: the recipes list has the known recipes of Sastrería, sorted by profit, with the default filters", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_recipes"))
			local rows = Advisor.GetRows()
			local tela = Fixtures.ProfessionRecipeOfProduct("tela").id
			local capa = Fixtures.ProfessionRecipeOfProduct("capa").id
			AssertEq(#rows, 2, "the known recipes: tela and capa (hombreras is not learned)")
			local seen = {}
			for _, row in ipairs(rows) do
				seen[row.recipeID] = true
			end
			AssertTrue(seen[tela] and seen[capa], "the rows are the tela and capa recipes")
			AssertEq(Advisor.GetShowAll(), false, "scope is Conocidas")
			QA.Close()
		end)
	end)

	Test("QA professions: the recipes and materials tests hold one tela and one capa in the craft queue, and the materials list them", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_recipes"))
			local queue = CQ.GetQueue()
			AssertEq(#queue, 2, "the queue holds two recipes")
			AssertEq(CQ.TotalCount(), 2, "one craft of each")
			AssertEq(queue[1].recipeID, Fixtures.ProfessionRecipeOfProduct("tela").id, "tela is first in the queue")
			AssertEq(queue[2].recipeID, Fixtures.ProfessionRecipeOfProduct("capa").id, "capa is second")
			QA.Close()

			QA.RunTest(IndexOf("prof_materials"))
			AssertEq(CQ.TotalCount(), 2, "the materials test holds the same queue")
			local mats = Advisor.GetQueueMaterials()
			AssertTrue(mats.leavesCount > 0 and #mats.leaves > 0, "the queue has materials to buy (not the empty state)")
			QA.Close()
		end)
	end)

	Test("QA professions: the missing test lists the client's recipes that are not learned, with the pattern of the prototype among them", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_missing"))
			local job = Model.StartUnknownBuild()
			while Model.StepUnknownBuild(job) == "running" do
			end
			local rows = job.rows
			-- The client reports two recipes of Sastrería as not learned: the prototype's pattern (UNKNOWN, sold on the Auction House) and
			-- hombreras (known = false, a trainer's recipe with no teaching item). Only the pattern is listed: the Auction House sells it.
			AssertEq(#rows, 1, "one not-learned recipe of Sastrería is sold on the Auction House: the pattern")
			-- The pattern is the unknown recipe whose recipe item is the Moonclothe pattern (patron_luna, id 900007); its product is the bag.
			local pattern = nil
			for _, id in ipairs(Fixtures.ProfessionRecipeIDs("Sastrería")) do
				local rec = Fixtures.ProfessionRecipe(id)
				if rec and Fixtures.RecipeItemIDOf(rec) == 900007 then
					pattern = rec
				end
			end
			AssertTrue(pattern ~= nil, "the prototype's pattern is in the sample")
			AssertEq(pattern.product.proto, "bolsa_luna", "the pattern's recipe makes the Moonclothe bag")
			local row = nil
			for _, r in ipairs(rows) do
				if r.recipeID == pattern.id then
					row = r
				end
			end
			AssertTrue(row ~= nil, "the pattern is one of the rows")
			AssertEq(row.name, Fixtures.RecipeNameOf(pattern), "the pattern's name in the language shown")
			AssertEq(row.source, Fixtures.RecipeSourceOf(pattern), "the pattern's source text in the language shown")
			AssertEq(type(row.recipeItemID) == "number", true, "the pattern has a teaching item: it is sold on the auction house")
			QA.Close()
		end)
	end)
	Test("QA professions: the alts test lists the account's characters with their profession, skill and cooldown", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_alts"))
			local chars = Agio.Characters.GetProfessions("Lyssia-Forever")
			AssertEq(#chars, 1, "Lyssia has one profession")
			AssertEq(chars[1].name, Fixtures.ProfessionNameOf("Cocina"), "Lyssia cooks, in the language shown")
			AssertEq(chars[1].skill, 300, "Lyssia's skill is the prototype's 300")
			AssertEq(Agio.Characters.GetFollow("Lyssia-Forever"), true, "Lyssia is followed")
			QA.Close()
		end)
	end)

	Test("QA professions: Teardown puts back the craft queue, the client's profession calls and the advisor's section", function()
		WithCharacter(function()
			local db = Agio.db
			local realQueue = { ["Tester@normal"] = { { recipeID = 1, count = 1 } } }
			local savedQueue = db.profQueue
			db.profQueue = realQueue
			local before = ClientSnapshot()
			Advisor.Open()
			Advisor.ShowSection("alts")
			local ok = QA.RunTest(IndexOf("prof_recipes"))
			AssertTrue(ok, "the recipes test runs")
			AssertTrue(db.profQueue ~= realQueue, "while the test runs the queue is a throwaway table")
			AssertEq(Advisor.GetActiveSection(), "recipes", "the test shows its section")
			QA.Close()
			AssertEq(db.profQueue, realQueue, "Teardown puts the player's queue back (the same table)")
			AssertEq(db.profQueue["Tester@normal"][1].count, 1, "and its content is untouched")
			AssertClientRestored(before, "after the recipes test")
			AssertEq(Advisor.GetActiveSection(), "alts", "the section the player had is shown again")
			Advisor.Close()
			db.profQueue = savedQueue
		end)
	end)

	Test("QA professions: Teardown forgets the advisor's rows, its cached recipes and its session state", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_recipes"))
			local tela = Fixtures.ProfessionRecipeOfProduct("tela").id
			AssertTrue(#Advisor.GetRows() > 0, "the list is built while the test runs")
			QA.Close()
			AssertEq(#Advisor.GetRows(), 0, "the rows are forgotten at Teardown")
			AssertEq(Model.GetCachedRow(tela), nil, "the model's cached row of the sample recipe is forgotten")
			AssertEq(Advisor.GetShowAll(), false, "the recipe scope is back to Conocidas")
		end)
	end)

	Test("QA professions: the client's OpenTradeSkill and CraftRecipe are refused and logged, and never reach the client", function()
		-- An earlier test that stopped at a failed assertion may still hold swapped references (C_TradeSkillUI among them): they
		-- are put back first, so the table this test sets up is not replaced by a stale restore inside RunTest.
		QA.Teardown()
		local ts = _G.C_TradeSkillUI
		local savedTable = ts
		local calls = 0
		local function Spy()
			calls = calls + 1
		end
		_G.C_TradeSkillUI = { CraftRecipe = Spy, OpenTradeSkill = Spy, GetAllRecipeIDs = function() return {} end }
		local crafted, opened, insideCraft
		local savedCatalog = QA.Catalog
		QA.Catalog = { { id = "synthetic_prof_refuse", name = "t_prof_recipes", run = function(ctx)
			QA.ClientProfessions.Install(ctx.swap, "Sastrería")
			insideCraft = _G.C_TradeSkillUI.CraftRecipe ~= Spy
			crafted = _G.C_TradeSkillUI.CraftRecipe(900001, 1)
			opened = _G.C_TradeSkillUI.OpenTradeSkill(197)
		end } }
		local ok, err = pcall(function()
			QA.RunTest(1)
			QA.Close()
		end)
		QA.Catalog = savedCatalog
		local restoredCraft = _G.C_TradeSkillUI and _G.C_TradeSkillUI.CraftRecipe
		_G.C_TradeSkillUI = savedTable
		if not ok then
			error(err, 0)
		end
		AssertTrue(insideCraft, "during the test CraftRecipe is the refusal, not the client's")
		AssertEq(crafted, nil, "CraftRecipe answers nothing")
		AssertEq(opened, nil, "OpenTradeSkill answers nothing")
		AssertEq(calls, 0, "neither call reached the client's function")
		AssertTrue(LogHas("profession.blocked", "warn"), "each refused call is logged once as a warning")
		AssertEq(restoredCraft, Spy, "Teardown puts the client's CraftRecipe back")
	end)

	Test("QA professions: the recipes test forgets the rows of an earlier test, so a second run builds the same list", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_recipes"))
			local first = #Advisor.GetRows()
			QA.Close()
			QA.RunTest(IndexOf("prof_recipes"))
			AssertEq(#Advisor.GetRows(), first, "the second run lists the same recipes")
			QA.Close()
		end)
	end)

	Test("QA professions: the bags are capped at one in the materials test only, and Teardown puts the real count back", function()
		WithCharacter(function()
			local tela = Fixtures.SampleOf("i:14047")
			QA.RunTest(IndexOf("prof_recipes"))
			AssertEq(Fixtures.ProfBagCount(tela), 3, "the recipes test reads the bags as they are")
			QA.Close()
			QA.RunTest(IndexOf("prof_materials"))
			AssertEq(Fixtures.ProfBagCount(tela), 1, "the materials test caps the bags at one, so the costs left to buy show")
			QA.Close()
			AssertEq(Fixtures.ProfBagCount(tela), 3, "Teardown puts the real bag count back")
		end)
	end)

	Test("QA professions: prof_craft_all queues three tela, and Craft all reads three crafts from the bags", function()
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_craft_all"))
			local queue = CQ.GetQueue()
			AssertEq(#queue, 1, "one recipe is queued")
			AssertEq(queue[1].count, 3, "its count is three")
			local recipeID, n = CQ.GetCraftAll(queue)
			AssertEq(recipeID, Fixtures.ProfessionRecipeOfProduct("tela").id, "Craft all makes the tela recipe")
			AssertEq(n, 3, "Craft all reads Fabricar todos (3): the bags hold the materials for three")
			QA.Close()
		end)
	end)

	Test("QA professions: a QA enchant answers its icon from GetRecipeInfo, and a recipe with a product answers none", function()
		local enchant = Fixtures.EnchantRecipeOf("crusader")
		AssertTrue(enchant ~= nil and enchant.product == nil, "the crusader enchant is a recipe without a product")
		AssertEq(Fixtures.RecipeIconOf(enchant), "Interface\\Icons\\inv_enchant_essenceeternallarge", "its icon is the cached client texture")
		AssertEq(Fixtures.RecipeIconOf(Fixtures.ProfessionRecipeOfProduct("tela")), nil, "a recipe with a product has no icon of its own")
		WithCharacter(function()
			QA.RunTest(IndexOf("prof_enchant"))
			local info = _G.C_TradeSkillUI.GetRecipeInfo(enchant.id)
			AssertEq(info.icon, "Interface\\Icons\\inv_enchant_essenceeternallarge", "GetRecipeInfo answers the enchant's icon while the test runs")
			QA.Close()
		end)
	end)
end
