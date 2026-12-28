-- Offline tests of the core character profession capture and tracking (Agio.Characters / Agio.PlayerSkills):
-- professions and skill/rank captured on login from GetProfessions/GetProfessionInfo, skill/line normalization,
-- a failed client read keeps the saved list, cooldowns and the "seguir" (follow) flag are saved on the character
-- record of accountCharacters and returned by GetAll.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local C = Agio.Characters
	local PS = Agio.PlayerSkills
	local PC = Agio.MODULES.ProfessionCooldowns
	AssertTrue(PC ~= nil, "ProfessionCooldowns must be loaded before this test")

	local function WithRegistry(fn)
		local savedDB, savedState = _G.AgioDB, Agio.db
		local names = { "UnitName", "GetRealmName", "GetNormalizedRealmName", "UnitGUID", "UnitFullName",
			"GetPlayerInfoByGUID", "UnitClass", "UnitRace", "UnitFactionGroup", "UnitLevel", "UnitSex",
			"GetProfessions", "GetProfessionInfo" }
		local savedGlobals = {}
		for _, name in ipairs(names) do
			savedGlobals[name] = _G[name]
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		C.ResetSessionForTests()
		_G.UnitName = function() return "Tester" end
		_G.GetRealmName = function() return "Realm 1 Normal" end
		_G.GetNormalizedRealmName = function() return "REALM1NORMAL" end
		_G.UnitGUID = function() return "Player-1-TESTER" end
		_G.UnitFullName = function() return "Tester", "Realm 1 Normal" end
		_G.GetPlayerInfoByGUID = function() return nil, nil, nil, nil, nil, "Tester", "Realm 1 Normal" end
		_G.UnitClass = function() return "Guerrero", "WARRIOR" end
		_G.UnitRace = function() return "Humano", "Human" end
		_G.UnitFactionGroup = function() return "Alliance" end
		_G.UnitLevel = function() return 60 end
		_G.UnitSex = function() return 2 end
		_G.GetProfessions = nil
		_G.GetProfessionInfo = nil
		local ok, err = pcall(fn)
		for _, name in ipairs(names) do
			_G[name] = savedGlobals[name]
		end
		_G.AgioDB, Agio.db = savedDB, savedState
		C.ResetSessionForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function InstallProfessions(list)
		_G.GetProfessions = function()
			local out = {}
			for i = 1, #list do
				out[i] = i
			end
			return unpack(out, 1, #list)
		end
		_G.GetProfessionInfo = function(index)
			local p = list[index]
			if not p then
				return nil
			end
			return p.name, nil, p.skill, p.maxSkill or 375, 0, 0, p.skillLine, 0
		end
	end

	Test("PlayerSkills.Professions: reads name, skill, maxSkill, skillLine and slot; nil without the client API", function()
		WithRegistry(function()
			AssertEq(PS.Professions(), nil, "no profession API: nil, nothing invented")
			InstallProfessions({
				{ name = "Herrería", skill = 350, maxSkill = 375, skillLine = 164 },
				{ name = "Minería", skill = 300, maxSkill = 375, skillLine = 186 },
			})
			local list = PS.Professions()
			AssertTrue(type(list) == "table", "the list is returned")
			AssertEq(#list, 2, "two professions")
			AssertEq(list[1].name, "Herrería", "first profession name")
			AssertEq(list[1].skillLine, 164, "first skill line")
			AssertEq(list[1].skill, 350, "first rank")
			AssertEq(list[1].maxSkill, 375, "first max rank")
			AssertEq(list[1].slot, 1, "first slot")
			AssertEq(list[2].slot, 2, "second slot")
			_G.GetProfessions = function() error("client failure") end
			AssertEq(PS.Professions(), nil, "a failing client call returns nil")
		end)
	end)

	Test("Characters professions: RegisterCurrent captures the professions and GetAll exposes them", function()
		WithRegistry(function()
			InstallProfessions({
				{ name = "Herrería", skill = 350, maxSkill = 375, skillLine = 164 },
				{ name = "Cocina", skill = 300, maxSkill = 375, skillLine = 185 },
			})
			local rec = C.RegisterCurrent()
			AssertTrue(rec ~= nil, "the character is registered")
			AssertTrue(type(rec.professions) == "table" and #rec.professions == 2, "the professions were captured on login")
			AssertEq(rec.professions[1].name, "Herrería", "profession name saved")
			AssertEq(rec.professions[1].skill, 350, "skill saved")
			AssertEq(rec.professions[1].maxSkill, 375, "max skill saved")
			AssertTrue(type(rec.professionsUpdatedAt) == "number", "the capture time is saved")
			local all = C.GetAll()
			AssertEq(#all, 1, "one character in the registry")
			AssertTrue(type(all[1].professions) == "table" and #all[1].professions == 2, "GetAll carries the professions")
			AssertEq(all[1].professions[2].name, "Cocina", "GetAll keeps every profession")
			AssertEq(all[1].follow, false, "the follow flag defaults to false")
			AssertEq(#C.GetProfessions(rec), 2, "GetProfessions(record) returns the saved list")
		end)
	end)

	Test("Characters professions: TRADE_SKILL_SHOW capture updates the ranks and a failed read keeps the saved list", function()
		WithRegistry(function()
			InstallProfessions({ { name = "Herrería", skill = 350, maxSkill = 375, skillLine = 164 } })
			local rec = C.RegisterCurrent()
			AssertEq(rec.professions[1].skill, 350, "login rank")
			InstallProfessions({ { name = "Herrería", skill = 375, maxSkill = 375, skillLine = 164 } })
			local captured = C.CaptureProfessions()
			AssertTrue(type(captured) == "table", "CaptureProfessions returns the captured list")
			AssertEq(rec.professions[1].skill, 375, "the rank is updated")
			_G.GetProfessions = nil
			_G.GetProfessionInfo = nil
			AssertEq(C.CaptureProfessions(), nil, "without the client API nothing changes")
			AssertEq(#rec.professions, 1, "the saved professions are kept")
			AssertEq(rec.professions[1].skill, 375, "the saved rank is kept")
		end)
	end)

	Test("Characters tracking: cooldowns and the follow flag are saved per character", function()
		WithRegistry(function()
			InstallProfessions({ { name = "Alquimia", skill = 300, maxSkill = 375, skillLine = 171 } })
			local rec = C.RegisterCurrent()
			local key = C.GetCurrentKey()
			AssertTrue(key ~= nil, "the character key is known")
			AssertEq(C.SetFollow(key, true), true, "SetFollow saves the flag")
			AssertEq(C.GetFollow(key), true, "GetFollow reads it back")
			AssertEq(rec.follow, true, "the flag lives on the record")
			AssertEq(C.SetProfessionCooldown(key, 171, { startedAt = 1000, duration = 3600 }), true, "a cooldown is saved")
			local cd = C.GetProfessionCooldown(key, 171, 2000)
			AssertTrue(cd ~= nil, "the cooldown reads back")
			AssertEq(cd.readyAt, 4600, "readyAt = startedAt + duration")
			AssertEq(cd.remaining, 2600, "remaining seconds at now=2000")
			AssertEq(cd.ready, false, "not ready yet")
			AssertEq(C.GetCooldownRemaining(key, 171, 5000), 0, "ready after readyAt")
			AssertEq(C.GetProfessionCooldown(key, nil, 2000).remaining, 2600, "no skill line returns the character's active cooldown")
			AssertEq(C.ClearProfessionCooldown(key, 171), true, "clearing a cooldown")
			AssertEq(C.GetProfessionCooldown(key, 171, 2000), nil, "the cooldown is gone")
			local all = C.GetAll()
			AssertEq(all[1].follow, true, "GetAll carries the follow flag")
			AssertTrue(type(all[1].cooldowns) == "table", "GetAll carries the cooldowns table")
		end)
	end)

	--- Runs fn with a stubbed trade skill window: opts.window is the open profession's name (nil = no window),
	--- opts.recipes maps recipe ids to { cooldown, daily, charges, maxCharges, learned = false, fail = true }.
	local function WithTradeSkill(opts, fn)
		local saved = _G.C_TradeSkillUI
		local ids = {}
		for id in pairs(opts.recipes) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		_G.C_TradeSkillUI = {
			GetBaseProfessionInfo = function()
				if opts.window == nil then
					return nil
				end
				return { professionName = opts.window, professionID = 1 }
			end,
			GetAllRecipeIDs = function()
				return ids
			end,
			GetRecipeInfo = function(id)
				return { learned = opts.recipes[id].learned ~= false }
			end,
			GetRecipeCooldown = function(id)
				local r = opts.recipes[id]
				if r.fail then
					error("synthetic cooldown read failure")
				end
				return r.cooldown, r.daily, r.charges, r.maxCharges
			end,
		}
		local ok, err = pcall(fn)
		_G.C_TradeSkillUI = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Profession cooldowns: the open profession's longest running recipe cooldown is saved and read back", function()
		WithRegistry(function()
			InstallProfessions({ { name = "Synthetic Tailoring", skill = 300, maxSkill = 375, skillLine = 197 } })
			C.RegisterCurrent()
			local key = C.GetCurrentKey()
			WithTradeSkill({ window = "Synthetic Tailoring", recipes = {
				[101] = { cooldown = 3600 },
				[102] = { cooldown = 7200 },
				[103] = { cooldown = 0 },
				[104] = { cooldown = 900, learned = false },
			} }, function()
				AssertEq(PC.Capture(), true, "the cooldown of the window is saved")
				local cd = C.GetProfessionCooldown(key, 197)
				AssertTrue(cd ~= nil, "the stored cooldown reads back")
				AssertEq(cd.recipeID, 102, "the longest running cooldown is the one saved")
				AssertTrue(math.abs(cd.remaining - 7200) <= 2, "about two hours left")
				AssertEq(PC.Capture(), false, "the same cooldown read again writes nothing")
			end)
			WithTradeSkill({ window = "Synthetic Tailoring", recipes = {
				[101] = { cooldown = 0 },
				[102] = { cooldown = 0 },
			} }, function()
				AssertEq(PC.Capture(), true, "a profession with no running cooldown clears the stored one")
				AssertEq(C.GetProfessionCooldown(key, 197), nil, "the stored cooldown is gone")
			end)
		end)
	end)

	Test("Profession cooldowns: a recipe with a charge left is craftable and not counted as cooling down", function()
		WithRegistry(function()
			InstallProfessions({ { name = "Synthetic Tailoring", skill = 300, maxSkill = 375, skillLine = 197 } })
			C.RegisterCurrent()
			local key = C.GetCurrentKey()
			WithTradeSkill({ window = "Synthetic Tailoring", recipes = {
				[201] = { cooldown = 600, charges = 1, maxCharges = 2 },
				[202] = { cooldown = 300, charges = 0, maxCharges = 2 },
			} }, function()
				AssertEq(PC.Capture(), true, "the cooldown without a spare charge is saved")
				local cd = C.GetProfessionCooldown(key, 197)
				AssertEq(cd and cd.recipeID, 202, "the recipe with no charge left is the one saved")
			end)
		end)
	end)

	Test("Profession cooldowns: a failing read is logged and skipped, and nothing is guessed without a saved profession", function()
		WithRegistry(function()
			InstallProfessions({ { name = "Synthetic Tailoring", skill = 300, maxSkill = 375, skillLine = 197 } })
			C.RegisterCurrent()
			local key = C.GetCurrentKey()
			WithTradeSkill({ window = "Synthetic Tailoring", recipes = {
				[301] = { fail = true },
				[302] = { cooldown = 120 },
			} }, function()
				AssertEq(PC.Capture(), true, "the other recipes are still read")
				AssertEq(C.GetProfessionCooldown(key, 197).recipeID, 302, "the recipe that read fine is saved")
			end)
			WithTradeSkill({ window = "Synthetic Unsaved Profession", recipes = { [303] = { cooldown = 60 } } }, function()
				AssertEq(PC.Capture(), false, "a profession the character has not saved is not written")
				AssertEq(C.GetProfessionCooldown(key, 197).recipeID, 302, "the saved cooldown of the other profession is kept")
			end)
			WithTradeSkill({ window = nil, recipes = { [303] = { cooldown = 60 } } }, function()
				AssertEq(PC.Capture(), false, "without a profession window nothing is read or written")
			end)
		end)
	end)

	Test("Characters ruleset #156: saves each ruleset from game rules, never guesses, updates when ready, handles alts and existing values", function()
		WithRegistry(function()
			local savedRules, savedEnum = _G.C_GameRules, _G.Enum
			local rules = nil
			local function SetRules(r)
				rules = r
				if r == nil then
					_G.C_GameRules = nil
					_G.Enum = nil
					return
				end
				_G.Enum = { GameRule = { HardcoreRuleset = 1, RPRuleset = 2, PvPRuleset = 3 } }
				_G.C_GameRules = {
					IsGameRuleActive = function(id)
						if r == "secret" then
							return "secret_value"
						end
						if id == 1 then return r.hardcore == true end
						if id == 2 then return r.rp == true end
						if id == 3 then return r.pvp == true end
						return false
					end,
				}
			end

			local ok, err = pcall(function()
				-- 1. Rules not ready: nothing saved, never guessed from realm name ("Realm 1 Normal").
				SetRules(nil)
				local rec = C.RegisterCurrent()
				AssertTrue(rec ~= nil, "character registered without rules")
				AssertEq(rec.ruleset, nil, "ruleset stays nil when C_GameRules is unavailable")

				-- Non-boolean / secret rules keep ruleset nil.
				SetRules("secret")
				rec = C.RegisterCurrent()
				AssertEq(rec.ruleset, nil, "ruleset stays nil when game rules return non-boolean")

				-- 2. Older record without ruleset stays valid with no migration.
				Agio.db.accountCharacters["Legacy@normal"] = {
					name = "Legacy", realm = "Realm 1 Normal", realmKey = "normal", faction = "Alliance", class = "MAGE", level = 60, seen = 10,
				}
				local allBefore = C.GetAll()
				AssertEq(#allBefore, 2, "legacy record without ruleset stays valid in GetAll")

				-- 3. Rules become ready: updates current record.
				SetRules({ hardcore = true, rp = true, pvp = true })
				rec = C.RegisterCurrent()
				AssertEq(rec.ruleset, "hardcore", "hardcore wins and updates the existing record once rules are ready")

				-- 4. Existing different ruleset value gets updated when live game rules report a new value.
				local cases = {
					{ flags = {}, expected = "normal" },
					{ flags = { pvp = true }, expected = "pvp" },
					{ flags = { rp = true }, expected = "roleplay" },
					{ flags = { rp = true, pvp = true }, expected = "roleplay_pvp" },
					{ flags = { hardcore = true }, expected = "hardcore" },
				}
				for _, c in ipairs(cases) do
					SetRules(c.flags)
					local updated = C.RegisterCurrent()
					AssertEq(updated.ruleset, c.expected, "ruleset updates to " .. c.expected)
				end

				-- If rules later become unavailable again, keep existing saved ruleset.
				SetRules(nil)
				local kept = C.RegisterCurrent()
				AssertEq(kept.ruleset, "hardcore", "unavailable game rules never wipe an already saved ruleset")

				-- 5. Second character saves its own ruleset independently.
				_G.UnitName = function() return "AltTwo" end
				_G.UnitGUID = function() return "Player-1-ALTTWO" end
				_G.UnitFullName = function() return "AltTwo", "Realm 1 Normal" end
				SetRules({ rp = true, pvp = true })
				local alt = C.RegisterCurrent()
				AssertEq(alt.ruleset, "roleplay_pvp", "second character saves its own ruleset")
				AssertEq(Agio.db.accountCharacters["Tester@normal"].ruleset, "hardcore", "first character keeps its own ruleset")

				local foundRoleplayPvp = false
				for _, entry in ipairs(C.GetAll()) do
					if entry.name == "AltTwo" then
						foundRoleplayPvp = entry.ruleset == "roleplay_pvp"
					end
				end
				AssertTrue(foundRoleplayPvp, "GetAll exposes the saved ruleset")
			end)

			_G.C_GameRules = savedRules
			_G.Enum = savedEnum
			if not ok then error(err, 0) end
		end)
	end)
end
