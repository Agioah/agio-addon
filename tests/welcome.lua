-- Offline tests for the first-run welcome: Agio/UI/Welcome.lua (opens once per account, /agio welcome, skip and the look
-- preview it reverts, the eight steps, the draft saved on finish, the reload only for a changed module).
-- Loaded by tests/run.lua after the UI modules:
--   assert(loadfile("../tests/welcome.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and module function the tests replace is restored afterwards.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.Welcome and Agio.Modules and Agio.Config and Agio.Theme and Agio.Strings,
	"welcome: the core modules and Agio.Welcome must be loaded first")

local Welcome = Agio.Welcome
local Modules = Agio.Modules

-- Runs `body` with the globals and module functions it is given replaced, and restores them, also when it fails.
local function WithStubs(stubs, body)
	local saved = {}
	local function Swap(owner, key, value)
		saved[#saved + 1] = { owner = owner, key = key, value = owner[key] }
		owner[key] = value
	end
	for owner, fields in pairs(stubs.owners) do
		for key, value in pairs(fields) do
			Swap(owner, key, value)
		end
	end
	local savedDB, savedAgioDB = _G.AgioDB, Agio.db
	Agio.db = {}
	local ok, err = pcall(body)
	for i = #saved, 1, -1 do
		saved[i].owner[saved[i].key] = saved[i].value
	end
	_G.AgioDB, Agio.db = savedDB, savedAgioDB
	if not ok then
		error(err, 0)
	end
end

-- Timers the stub C_Timer records instead of running.
local function RecordingTimer(list)
	return { After = function(delay, fn) list[#list + 1] = { delay = delay, fn = fn } end }
end

-- ---------------------------------------------------------------------------
-- Opens by itself, once per account
-- ---------------------------------------------------------------------------

Test("Welcome: the first world entry of an account that has not seen it opens it after 2 seconds, once", function()
	local timers, opens = {}, {}
	WithStubs({
		owners = {
			[_G] = { C_Timer = RecordingTimer(timers), InCombatLockdown = function() return false end },
			[Welcome] = { Open = function(reason) opens[#opens + 1] = reason; return true end },
		},
	}, function()
		Welcome.ForTests.reset()
		Welcome.ForTests.onEnteringWorld()
		AssertEq(#timers, 1, "one timer is scheduled for the first entry")
		AssertEq(timers[1].delay, 2, "the welcome opens 2 seconds after the entry")
		AssertEq(#opens, 0, "nothing opens before the timer fires")
		timers[1].fn()
		AssertEq(#opens, 1, "the timer opens it once")
		AssertEq(opens[1], "first_run", "the automatic open has the first_run reason")

		-- A second world entry in the same session (a zone change) does not schedule it again.
		Welcome.ForTests.onEnteringWorld()
		AssertEq(#timers, 1, "never scheduled twice in a session")
	end)
end)

Test("Welcome: an account whose flag is set is never opened again, even in a new session", function()
	local timers = {}
	WithStubs({
		owners = {
			[_G] = { C_Timer = RecordingTimer(timers), InCombatLockdown = function() return false end },
		},
	}, function()
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Welcome.ForTests.reset()
		Welcome.ForTests.onEnteringWorld()
		AssertEq(#timers, 0, "the saved status means no automatic open")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "the status stays done")
	end)
end)

Test("Welcome: an automatic open due during combat waits for PLAYER_REGEN_ENABLED", function()
	local timers, opens = {}, {}
	local inCombat = true
	WithStubs({
		owners = {
			[_G] = { C_Timer = RecordingTimer(timers), InCombatLockdown = function() return inCombat end },
			[Welcome] = { Open = function(reason) opens[#opens + 1] = reason; return true end },
		},
	}, function()
		Welcome.ForTests.reset()
		Welcome.ForTests.onEnteringWorld()
		timers[1].fn()
		AssertEq(#opens, 0, "nothing opens in combat")
		inCombat = false
		Welcome.ForTests.onRegenEnabled()
		AssertEq(#opens, 1, "the end of combat opens it")
		AssertEq(opens[1], "first_run", "the deferred open keeps the first_run reason")
	end)
end)

-- ---------------------------------------------------------------------------
-- /agio welcome reopens it
-- ---------------------------------------------------------------------------

Test("Welcome: /agio welcome reopens the welcome with the command reason, also when the flag is set", function()
	local opens = {}
	WithStubs({
		owners = {
			[Welcome] = { Open = function(reason) opens[#opens + 1] = reason; return true end },
		},
	}, function()
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Agio.HandleSlashCommand("welcome")
		AssertEq(#opens, 1, "the subcommand opens the welcome")
		AssertEq(opens[1], "command", "with the command reason")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "the status is not touched by the command")
	end)
end)

-- ---------------------------------------------------------------------------
-- Skip and the account flag (real window: the frame API is stubbed)
-- ---------------------------------------------------------------------------

-- A frame stub: other widget methods return the frame, regions are stubs of their own, Show and Hide run the scripts,
-- the measures are zero and the
-- font string of a button is nil (the window then creates its own label).
local function NewFrameStub(frameType)
	local frame = { __type = frameType, __shown = true, __scripts = {} }
	local Methods = {}
	function Methods.Show(self)
		self.__shown = true
		if self.__scripts.OnShow then self.__scripts.OnShow(self) end
	end
	function Methods.Hide(self)
		local was = self.__shown
		self.__shown = false
		if was and self.__scripts.OnHide then self.__scripts.OnHide(self) end
	end
	function Methods.IsShown(self) return self.__shown == true end
	function Methods.SetScript(self, event, fn) self.__scripts[event] = fn end
	function Methods.GetScript(self, event) return self.__scripts[event] end
	function Methods.GetFontString() return nil end
	function Methods.GetName() return nil end
	-- Regions are objects of their own (a font string the code returns as the frame itself would recurse on SetText).
	function Methods.CreateFontString() return NewFrameStub("FontString") end
	function Methods.CreateTexture() return NewFrameStub("Texture") end
	function Methods.CreateMaskTexture() return NewFrameStub("MaskTexture") end
	function Methods.CreateAnimationGroup() return NewFrameStub("AnimationGroup") end
	function Methods.CreateAnimation() return NewFrameStub("Animation") end
	local texts = {}
	function Methods.SetText(self, value) texts[self] = value end
	function Methods.GetText(self) return texts[self] end
	-- The numbers a layout adds up: zero, so the arithmetic of the skin and the window works.
	local NUMERIC = { GetStringHeight = true, GetStringWidth = true, GetWidth = true, GetHeight = true, GetFrameLevel = true,
		GetEffectiveScale = true, GetScale = true, GetAlpha = true, GetLeft = true, GetTop = true, GetRight = true, GetBottom = true }
	return setmetatable(frame, {
		__index = function(t, k)
			if Methods[k] ~= nil then return Methods[k] end
			-- A template's named child (the native close button) is absent: the shell then builds its own close control.
			if k == "CloseButton" then return nil end
			-- A field the code stores on the frame (`_twLogo`, `titleBar`) is data, not a widget method: absent until set.
			if type(k) == "string" and not k:match("^%u") then return nil end
			if type(k) == "string" and NUMERIC[k] then return function() return 0 end end
			if type(k) == "string" and k:match("^Is") then return function() return false end end
			-- Any other widget method (a texture, a mask, a setter) is a no-op that returns the frame.
			return function(self) return self end
		end,
	})
end

Test("Welcome: the status is saved as skipped on Omitir/X and as done on Listo, with its date (D20)", function()
	local toasts = {}
	WithStubs({
		owners = {
			[_G] = {
				CreateFrame = function(frameType) return NewFrameStub(frameType) end,
				InCombatLockdown = function() return false end,
			},
			[Agio.Kit] = { Notify = function(text) toasts[#toasts + 1] = text end },
		},
	}, function()
		Welcome.ForTests.reset()
		AssertEq(Welcome.IsShown(), false, "the welcome is not shown at the start")
		AssertEq(Welcome.Open("first_run"), true, "the welcome opens")
		AssertEq(Welcome.IsShown(), true, "and is shown")
		AssertEq(Agio.Config.Get("welcomeStatus"), nil, "the status is pending while the welcome is open")
		AssertEq(Welcome.Open("command"), false, "a second open while it is shown does nothing")

		Welcome.Close()
		AssertEq(Welcome.IsShown(), false, "skipping closes it")
		local skipped = Agio.Config.Get("welcomeStatus")
		AssertTrue(type(skipped) == "table" and skipped.state == "skipped", "a skip saves the skipped status")
		AssertTrue(type(skipped.at) == "number", "the skip has its date")
		AssertEq(#toasts, 0, "no reload is pending, so no notice is shown")

		AssertEq(Welcome.Open("command"), true, "the welcome can be reopened")
		Welcome.ForTests.finish()
		local done = Agio.Config.Get("welcomeStatus")
		AssertTrue(type(done) == "table" and done.state == "done", "Listo saves the done status")
		AssertTrue(type(done.at) == "number", "the done status has its date")
	end)
end)

-- ---------------------------------------------------------------------------
-- Steps, the draft and the window's choices
-- ---------------------------------------------------------------------------

-- Every module installed; `enabled` names the addon folders that are on.
local function ModulesStub(enabled)
	return {
		Installed = function() return true end,
		Enabled = function(addon) return enabled[addon] == true end,
	}
end

-- Frames and notices stubbed for the window tests below (the same stubs as the status test above).
local function WindowStubs(enabled, body)
	local stubs = {
		owners = {
			[_G] = {
				CreateFrame = function(frameType) return NewFrameStub(frameType) end,
				InCombatLockdown = function() return false end,
			},
			[Agio.Kit] = { Notify = function() end },
		},
	}
	if enabled then
		stubs.owners[Modules] = { Installed = ModulesStub(enabled).Installed, Enabled = ModulesStub(enabled).Enabled }
	end
	WithStubs(stubs, body)
end

-- ---------------------------------------------------------------------------
-- Steps: always nine, as the prototype
-- ---------------------------------------------------------------------------

Test("Welcome: the window always has the nine steps of the prototype, whatever the modules", function()
	local all = { Agio_AH = true, Agio_Tooltips = true, Agio_Farm = true, Agio_Accounting = true, Agio_Deals = true }
	for _, enabled in ipairs({ {}, all }) do
		WindowStubs(enabled, function()
			local ids = Welcome.ForTests.steps()
			AssertEq(#ids, 9, "nine steps")
			AssertEq(table.concat(ids, ","), "intro,modules,style,prices,retention,ah,lists,tooltips,done", "the prototype's order")
		end)
	end
end)

-- ---------------------------------------------------------------------------
-- Sample offer: the price check of the welcome's example (13 g offered, 10 g usual)
-- ---------------------------------------------------------------------------

Test("Welcome: the sample offer is high only above the safe maximum of its usual price", function()
	AssertEq(Welcome.ForTests.priceHigh(130000, 100000, 120), true, "130 % of the usual price is above 120 %")
	AssertEq(Welcome.ForTests.priceHigh(130000, 100000, 130), false, "130 % is not above 130 %")
	AssertEq(Welcome.ForTests.priceHigh(130000, 100000, 200), false, "130 % is not above 200 %")
	AssertEq(Welcome.ForTests.priceHigh(100000, 100000, 120), false, "the usual price itself is never high")
end)

-- ---------------------------------------------------------------------------
-- Draft: the choices are a preview until the last step, the colour is a preview until Omitir or the X
-- ---------------------------------------------------------------------------

Test("Welcome: a fresh draft takes the saved choices, and Light is the price history when none is saved", function()
	Agio.Config.Set("priceDownload", Agio.PriceDownload.Defaults())
	WindowStubs({}, function()
		local d = Welcome.ForTests.freshDraft()
		AssertEq(d.prices, "light", "the default price history preset is Light")
		AssertEq(d.retention, Agio.Config.Get("dataRetention"), "the saved retention")
		AssertEq(d.pct, Agio.Config.Get("safeBuyMaxPctMarket"), "the saved safe maximum")
		AssertEq(d.buy, Agio.Config.Get("ahGoblinMode") == true and "instant" or "ask", "the saved purchase mode")
		AssertTrue(type(d.lists) == "table", "the draft carries the suggested lists: step 7 and the finish read them")
		for key, on in pairs(Agio.PrebuiltLists.DefaultSelection()) do
			AssertEq(d.lists[key], on, "the suggested list " .. key .. " starts with its default choice")
		end
	end)
end)

Test("Welcome: Omitir or the close button keeps the colour and leaves the accent and the navigation alone (welcome.js onClose)", function()
	WindowStubs({}, function()
		Agio.Config.Set("uiVariation", "noche")
		Agio.Config.Set("uiAccent", "default")
		Agio.Config.Set("uiNavigation", "tabs")
		Welcome.ForTests.reset()
		AssertEq(Welcome.Open("command"), true, "the welcome opens")
		Agio.Config.Set("uiVariation", "clasica")
		Agio.Config.Set("uiAccent", "class")
		Agio.Config.Set("uiNavigation", "rail")
		AssertEq(Agio.Config.Get("uiVariation"), "clasica", "the colour is applied at once")
		Welcome.Close()
		-- The welcome no longer asks the accent or the navigation, so a skip has nothing to put back for them.
		AssertEq(Agio.Config.Get("uiAccent"), "class", "the accent stays as the player left it")
		AssertEq(Agio.Config.Get("uiNavigation"), "rail", "and the navigation too")
		AssertEq(Agio.Config.Get("uiVariation"), "clasica", "the colour is kept: a skip keeps it")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "skipped", "the close is a skip")
		Agio.Config.Set("uiVariation", "noche")
		Agio.Config.Set("uiAccent", "default")
		Agio.Config.Set("uiNavigation", "tabs")
	end)
end)

Test("Welcome: the choices are saved on finish, not while the window is open", function()
	WindowStubs({}, function()
		Welcome.ForTests.reset()
		Welcome.Open("command")
		local before = Agio.Config.Get("dataRetention")
		local d = Welcome.ForTests.freshDraft()
		d.retention = "60D"
		d.prices = "full"
		d.buy = "instant"
		d.pct = 150
		Welcome.ForTests.setDraft(d)
		AssertEq(Agio.Config.Get("dataRetention"), before, "the draft is not saved while the window is open")
		Welcome.ForTests.finish()
		AssertEq(Agio.Config.Get("dataRetention"), "60D", "the retention is saved on finish")
		AssertEq(Agio.Config.Get("priceDownload").historyRange, "90D", "the Full price history is saved")
		AssertEq(Agio.Config.Get("priceDownload").historyItems, "all", "with all items")
		AssertEq(Agio.Config.Get("ahGoblinMode"), true, "the instant purchase mode is saved")
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 150, "the safe maximum is saved")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "and the status is done")
	end)
end)

Test("Welcome: a first run starts with Farm unchecked; a later opening starts from what runs now", function()
	local enabled = { Agio_Farm = true }
	WindowStubs(enabled, function()
		Welcome.ForTests.reset()
		Agio.db.welcomeStatus = nil
		local first = Welcome.ForTests.freshDraft()
		AssertTrue(first.modules.Agio_Farm ~= nil, "the Farm card is listed")
		AssertEq(first.modules.Agio_Farm, false, "a first run starts with Farm unchecked (the prototype's default)")
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		local later = Welcome.ForTests.freshDraft()
		AssertEq(later.modules.Agio_Farm, true, "a later opening starts from what runs now")
		Agio.db.welcomeStatus = nil
		Welcome.ForTests.reset()
	end)
end)

Test("Welcome: a module choice needs the reload only when it differs from what runs now", function()
	local enabled = { Agio_Farm = true }
	WindowStubs(enabled, function()
		Welcome.ForTests.reset()
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		local d = Welcome.ForTests.freshDraft()
		AssertTrue(next(d.modules) ~= nil, "the module cards are listed")
		Welcome.ForTests.setDraft(d)
		AssertEq(Welcome.ForTests.modulesChanged(), false, "the draft equals what runs: no reload")
		for addon, on in pairs(d.modules) do
			d.modules[addon] = not on
			break
		end
		AssertEq(Welcome.ForTests.modulesChanged(), true, "a switched module needs the reload")
		Welcome.ForTests.setDraft(nil)
		Agio.db.welcomeStatus = nil
		Welcome.ForTests.reset()
	end)
end)

-- ---------------------------------------------------------------------------
-- The last step's reload (Agio.RequestReload): asked first in the click, the save and the close as its work
-- ---------------------------------------------------------------------------

-- Opens the welcome (its status done, so the draft equals what runs), optionally switches one module in the draft, and runs
-- the last step (Finish) with the client stubs of `opts`: combat, a ReloadUI that exists, and a ReloadUI the client refuses.
-- Every write of the last step is recorded in ctx.order in the order it happens: a module switch, a preference, the close
-- and the reload. ctx.toasts holds the notices. Every stub is restored afterwards, also when the body fails.
local function FinishRun(opts, body)
	local ctx = { order = {}, toasts = {}, recording = false, changed = nil }
	local order = ctx.order
	local realSet = Agio.Config.Set
	local frameHideRestore = nil
	local reloadUI = nil
	if opts.reloadUI then
		reloadUI = function()
			order[#order + 1] = "ReloadUI"
			if opts.refuse then
				Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
			end
		end
	end
	local enabled = { Agio_Farm = true }
	local stubs = {
		owners = {
			[_G] = {
				CreateFrame = function(frameType) return NewFrameStub(frameType) end,
				InCombatLockdown = function() return opts.combat == true end,
				ReloadUI = reloadUI,
			},
			[Agio.Kit] = { Notify = function(text) ctx.toasts[#ctx.toasts + 1] = text end },
			[Modules] = {
				Installed = ModulesStub(enabled).Installed,
				Enabled = ModulesStub(enabled).Enabled,
				SetEnabled = function(addon) if ctx.recording then order[#order + 1] = "SetEnabled:" .. addon end end,
			},
			[Agio.Config] = {
				Set = function(key, value)
					if ctx.recording then order[#order + 1] = "Set:" .. key end
					return realSet(key, value)
				end,
			},
		},
	}
	WithStubs(stubs, function()
		Welcome.ForTests.reset()
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Welcome.Open("command")
		local frame = Welcome.ForTests.frame()
		local realHide = frame.Hide
		frame.Hide = function(self)
			if ctx.recording then order[#order + 1] = "Hide" end
			return realHide(self)
		end
		frameHideRestore = function() frame.Hide = nil end
		local ok, err = pcall(function()
			local d = Welcome.ForTests.freshDraft()
			if opts.change then
				for addon, on in pairs(d.modules) do
					d.modules[addon] = not on
					ctx.changed = addon
					break
				end
				AssertTrue(ctx.changed ~= nil, "the draft has a module to switch")
			end
			d.retention = "60D"
			d.pct = 150
			Welcome.ForTests.setDraft(d)
			ctx.recording = true
			Welcome.ForTests.finish()
			ctx.recording = false
			body(ctx)
		end)
		frameHideRestore()
		Welcome.ForTests.reset()
		if not ok then
			error(err, 0)
		end
	end)
end

local function CountOf(list, what)
	local n = 0
	for _, item in ipairs(list) do
		if item == what then n = n + 1 end
	end
	return n
end

Test("Welcome: the last step asks the reload first, before any save, module switch or close, and still saves everything", function()
	FinishRun({ change = true, reloadUI = true }, function(ctx)
		AssertEq(ctx.order[1], "ReloadUI", "the reload is asked first in the click (order: " .. table.concat(ctx.order, ", ") .. ")")
		AssertEq(CountOf(ctx.order, "ReloadUI"), 1, "the reload is asked once")
		AssertEq(CountOf(ctx.order, "SetEnabled:" .. ctx.changed), 1, "the module switch is still made")
		AssertTrue(CountOf(ctx.order, "Hide") == 1, "the window still closes")
		AssertEq(Agio.Config.Get("dataRetention"), "60D", "the retention is saved after the reload was asked")
		AssertEq(Agio.Config.Get("safeBuyMaxPctMarket"), 150, "the safe maximum is saved")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "the status is saved")
	end)
end)

Test("Welcome: a reload the client refuses shows its refusal toast once and keeps the saved choices", function()
	FinishRun({ change = true, reloadUI = true, refuse = true }, function(ctx)
		local refusal = Agio.Strings.T("core", "reload_refused")
		AssertEq(CountOf(ctx.toasts, refusal), 1, "the refusal is shown once")
		AssertEq(CountOf(ctx.toasts, Agio.Strings.T("welcome", "toast_done")), 1, "the finish notice is still shown")
		AssertEq(Agio.Config.Get("dataRetention"), "60D", "the retention stays saved")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "the status stays done")
		AssertEq(Welcome.IsShown(), false, "the window is closed")
	end)
end)

Test("Welcome: in combat a pending reload is refused before anything is written, as before", function()
	FinishRun({ change = true, reloadUI = true, combat = true }, function(ctx)
		AssertEq(#ctx.order, 0, "nothing is written, switched, closed or reloaded in combat (order: " .. table.concat(ctx.order, ", ") .. ")")
		AssertEq(Welcome.IsShown(), true, "the window stays open, so the player can finish after the combat")
		AssertEq(Agio.Config.Get("welcomeStatus").at, 1, "the status is not saved")
		AssertEq(CountOf(ctx.toasts, Agio.Strings.T("welcome", "reload_combat")), 1, "the combat notice is shown once")
	end)
end)

Test("Welcome: with no module changed the last step asks no reload and only saves and closes", function()
	FinishRun({ change = false, reloadUI = true }, function(ctx)
		AssertEq(CountOf(ctx.order, "ReloadUI"), 0, "no module changed: no reload (order: " .. table.concat(ctx.order, ", ") .. ")")
		AssertEq(CountOf(ctx.order, "Hide"), 1, "the window closes")
		AssertEq(Agio.Config.Get("dataRetention"), "60D", "the choices are saved")
		AssertEq(CountOf(ctx.toasts, Agio.Strings.T("welcome", "toast_done")), 1, "the finish notice is shown")
		AssertEq(CountOf(ctx.toasts, Agio.Strings.T("core", "reload_refused")), 0, "no refusal notice")
	end)
end)

Test("Welcome: a missing ReloadUI saves the choices and shows the welcome's notice", function()
	FinishRun({ change = true, reloadUI = false }, function(ctx)
		AssertEq(CountOf(ctx.toasts, Agio.Strings.T("welcome", "reload_unavailable")), 1, "the notice is shown")
		AssertEq(Agio.Config.Get("dataRetention"), "60D", "the choices are saved")
		AssertEq(Agio.Config.Get("welcomeStatus").state, "done", "the status is done")
	end)
end)

-- ---------------------------------------------------------------------------
-- Shopping lists step: the cards, the dungeon chips, the names, the reopening (issue #103)
-- ---------------------------------------------------------------------------

local DUNGEON_KEYS = { "dungeon_healer", "dungeon_tank", "dungeon_caster", "dungeon_ranged", "dungeon_melee" }

-- Opens the welcome on the lists step (step 7, index 7 of the nine).
local function OpenListsStep()
	Welcome.ForTests.reset()
	Welcome.Open("command")
	Welcome.ForTests.goTo(7)
	return Welcome.ForTests.listRoles()
end

-- The keys of the lists a store holds, in the order of its shoppingLists (the dungeon ones and the rest).
local function PresetIds(store)
	local ids = {}
	for _, list in ipairs(store.shoppingLists) do
		if type(list.id) == "string" and list.id:sub(1, 7) == "preset:" then
			ids[#ids + 1] = list.id
		end
	end
	return table.concat(ids, ",")
end

Test("Welcome lists: a first run ticks the raid consumables and the cloths, ores and herbs, and no dungeon list", function()
	WindowStubs({}, function()
		Welcome.ForTests.reset()
		local d = Welcome.ForTests.freshDraft()
		AssertEq(d.lists.raid_consumes, true, "the raid consumables are ticked")
		AssertEq(d.lists.craft_mats, true, "the cloths, ores and herbs are ticked")
		for _, key in ipairs(DUNGEON_KEYS) do
			AssertEq(d.lists[key], false, key .. " starts unticked")
		end
	end)
end)

Test("Welcome lists: the dungeon card has five role chips in order, none on at the start", function()
	WindowStubs({}, function()
		local roles = OpenListsStep()
		AssertEq(#roles, 5, "five chips")
		for i, role in ipairs(roles) do
			AssertEq(role.preset.key, DUNGEON_KEYS[i], "chip " .. i .. " is " .. DUNGEON_KEYS[i])
			AssertTrue(not role.chip._active, "chip " .. i .. " starts off")
		end
	end)
end)

Test("Welcome lists: zero, one and several picked roles make the lists they name, and no others", function()
	-- Zero: no chip clicked, the commit creates no dungeon list.
	WindowStubs({}, function()
		OpenListsStep()
		Welcome.ForTests.commit()
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes,preset:craft_mats", "only the two ticked cards are created")
	end)
	-- One: the healer chip only.
	WindowStubs({}, function()
		local roles = OpenListsStep()
		roles[1].chip:GetScript("OnClick")()
		AssertEq(roles[1].chip._active, true, "the healer chip is on")
		AssertEq(roles[2].chip._active, false, "the tank chip stays off")
		Welcome.ForTests.commit()
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes,preset:craft_mats,preset:dungeon_healer", "one dungeon list")
	end)
	-- Several: the tank and the melee chips; a second click on a chip switches it off again.
	WindowStubs({}, function()
		local roles = OpenListsStep()
		roles[2].chip:GetScript("OnClick")()
		roles[5].chip:GetScript("OnClick")()
		roles[1].chip:GetScript("OnClick")()
		roles[1].chip:GetScript("OnClick")()
		AssertEq(roles[1].chip._active, false, "a second click switches the healer off")
		Welcome.ForTests.commit()
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes,preset:craft_mats,preset:dungeon_tank,preset:dungeon_melee", "two dungeon lists")
	end)
end)

Test("Welcome lists: the lists the step creates carry their names in both languages", function()
	WindowStubs({}, function()
		local roles = OpenListsStep()
		roles[3].chip:GetScript("OnClick")()
		Welcome.ForTests.commit()
		local caster = nil
		for _, list in ipairs(Agio.db.shoppingLists) do
			if list.id == "preset:dungeon_caster" then
				caster = list
			end
		end
		AssertTrue(caster ~= nil, "the caster list is created")
		AssertEq(caster.names.es, "Mazmorra: DPS mágico", "its Spanish name")
		AssertEq(caster.names.en, "Dungeon: caster DPS", "its English name")
		local craft = nil
		for _, list in ipairs(Agio.db.shoppingLists) do
			if list.id == "preset:craft_mats" then
				craft = list
			end
		end
		AssertEq(craft.names.es, "Telas, menas y hierbas", "the cloths list, Spanish")
		AssertEq(craft.names.en, "Cloths, ores and herbs", "the cloths list, English")
	end)
end)

Test("Welcome lists: the step's texts never show a price or a quantity", function()
	local keys = { "s_lists_kicker", "s_lists_title", "s_lists_sub", "s_lists_has", "s_lists_badge", "s_lists_more",
		"s_lists_dungeon_title", "s_lists_dungeon_desc", "s_lists_dungeon_picked", "s_lists_roles_hint" }
	for _, preset in ipairs(Agio.PrebuiltLists.Catalog()) do
		keys[#keys + 1] = preset.nameKey
		keys[#keys + 1] = preset.descKey or preset.nameKey
		if preset.roleKey then
			keys[#keys + 1] = preset.roleKey
		end
	end
	for _, key in ipairs(keys) do
		local entry = Agio.Strings.Entry("welcome", key)
		AssertTrue(entry ~= nil, "the text " .. key .. " exists")
		for _, lang in ipairs({ "es", "en" }) do
			local text = string.lower(entry[lang] or "")
			AssertTrue(not text:find("precio", 1, true) and not text:find("price", 1, true), "no price in " .. key .. " (" .. lang .. ")")
			AssertTrue(not text:find("cantidad", 1, true) and not text:find("quantity", 1, true), "no quantity in " .. key .. " (" .. lang .. ")")
			AssertTrue(not text:find("%f[%a]oro%f[^%a]") and not text:find("%f[%a]gold%f[^%a]"), "no gold amount in " .. key .. " (" .. lang .. ")")
		end
	end
end)

Test("Welcome lists: a dungeon list the player deleted is not ticked on reopening, and finishing does not create it", function()
	WindowStubs({}, function()
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Agio.PrebuiltLists.ApplySelection(Agio.db, { dungeon_healer = true, dungeon_tank = true })
		-- The player deletes the healer list (BuyLists.DeleteNode takes it out of the store), then its tombstone is recorded.
		for i, list in ipairs(Agio.db.shoppingLists) do
			if list.id == "preset:dungeon_healer" then
				table.remove(Agio.db.shoppingLists, i)
				break
			end
		end
		Agio.PrebuiltLists.RecordDeletedPreset(Agio.db, "dungeon_healer")
		local roles = OpenListsStep()
		AssertEq(roles[1].chip._active, false, "the deleted healer chip is off")
		AssertEq(roles[2].chip._active, true, "the tank chip is on: its list exists")
		Welcome.ForTests.commit()
		AssertEq(PresetIds(Agio.db), "preset:dungeon_tank", "finishing keeps the tank list and does not create the deleted one")
	end)
end)

Test("Welcome lists: reopening shows the lists that exist now, and the first run's defaults are not used", function()
	WindowStubs({}, function()
		Agio.Config.Set("welcomeStatus", { state = "skipped", at = 1 })
		Agio.PrebuiltLists.ApplySelection(Agio.db, { raid_consumes = true, dungeon_caster = true })
		local d = Welcome.ForTests.freshDraft()
		AssertEq(d.lists.raid_consumes, true, "the raid list exists: ticked")
		AssertEq(d.lists.craft_mats, false, "the cloths list was never created: not ticked on reopening")
		AssertEq(d.lists.dungeon_caster, true, "the caster list exists: ticked")
		AssertEq(d.lists.dungeon_tank, false, "a role never picked stays off")
		local roles = OpenListsStep()
		AssertEq(roles[3].chip._active, true, "the caster chip shows what exists")
		AssertEq(roles[1].chip._active, false, "the healer chip does not")
	end)
end)

end
