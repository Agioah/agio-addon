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
	function Methods.HookScript(self, event, fn)
		local prev = self.__scripts[event]
		if not prev then
			self.__scripts[event] = fn
		else
			self.__scripts[event] = function(...)
				prev(...)
				fn(...)
			end
		end
	end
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
	local inCombat = false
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
				InCombatLockdown = function() return inCombat end,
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
			inCombat = opts.combat == true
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

Test("Welcome lists: a first run ticks the raid consumables and no dungeon list", function()
	WindowStubs({}, function()
		Welcome.ForTests.reset()
		local d = Welcome.ForTests.freshDraft()
		AssertEq(d.lists.raid_consumes, true, "the raid consumables are ticked")
		AssertEq(d.lists.craft_mats, nil, "the removed list is not in the draft")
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
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes", "only the ticked raid card is created")
	end)
	-- One: the healer chip only.
	WindowStubs({}, function()
		local roles = OpenListsStep()
		roles[1].chip:GetScript("OnClick")()
		AssertEq(roles[1].chip._active, true, "the healer chip is on")
		AssertEq(roles[2].chip._active, false, "the tank chip stays off")
		Welcome.ForTests.commit()
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes,preset:dungeon_healer", "one dungeon list")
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
		AssertEq(PresetIds(Agio.db), "preset:raid_consumes,preset:dungeon_tank,preset:dungeon_melee", "two dungeon lists")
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

Test("Welcome lists: an older undo keeps the lists the finish imported, and undo of a delete brings back that version (#260)", function()
	WindowStubs({}, function()
		local Prebuilt, Model = Agio.PrebuiltLists, Agio.MODULES.BuyLists
		local Transfer = Agio.MODULES.BuyListsTransfer
		local saved = { Agio.db.shoppingLists, Agio.db.shoppingListPresets }
		local function Items(key)
			local ids = {}
			for i, rec in ipairs(Prebuilt.FindList(Agio.db, key).items) do ids[i] = rec.id end
			return table.concat(ids, ",")
		end
		local ok, err = pcall(function()
			Agio.db.shoppingLists, Agio.db.shoppingListPresets = {}, nil
			Transfer.ClearUndo()
			Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
			Prebuilt.ApplySelection(Agio.db, { dungeon_healer = true, dungeon_tank = true })
			local healer = Prebuilt.FindList(Agio.db, "dungeon_healer")
			-- An older edit of the list that is deleted next.
			Transfer.Record("remove", nil)
			Model.RemoveItemEverywhere(healer, healer.items[2].id)
			local deletedItems = Items("dungeon_healer")
			local tankItems = Items("dungeon_tank")
			-- An older edit of a list the player already has: the finish imports nothing of it.
			Transfer.Record("older", nil)
			Model.AddItem(Prebuilt.FindList(Agio.db, "dungeon_tank"), 2589)
			local snapshot = Transfer.Capture("delete", nil, healer.id)
			AssertTrue(Model.DeleteNode(healer), "the healer list is deleted")
			Transfer.Commit(snapshot)

			Welcome.ForTests.reset()
			Welcome.Open("command")
			local d = Welcome.ForTests.freshDraft()
			d.lists.dungeon_healer, d.lists.raid_consumes = true, true
			Welcome.ForTests.setDraft(d)
			Welcome.ForTests.finish()
			local raidItems = Items("raid_consumes")

			AssertTrue(Transfer.Undo(), "the delete is undone")
			AssertTrue(Prebuilt.FindList(Agio.db, "raid_consumes") ~= nil, "undo of the delete keeps the imported list")
			Model.GetLists()
			AssertEq(Items("dungeon_healer"), deletedItems, "the healer list as it was deleted")
			AssertEq(Items("raid_consumes"), raidItems, "the imported raid list stays")
			AssertTrue(Transfer.Undo(), "the older step is undone")
			-- Read before any sync: an enabled list that the undo removed would be created again by the next read.
			AssertTrue(Prebuilt.FindList(Agio.db, "raid_consumes") ~= nil, "the older step does not remove an imported list")
			AssertEq(Items("raid_consumes"), raidItems, "nor change it")
			AssertEq(Items("dungeon_healer"), deletedItems, "nor the restored list")
			AssertTrue(Transfer.Undo(), "the oldest step is undone")
			AssertTrue(Prebuilt.FindList(Agio.db, "raid_consumes") ~= nil, "the oldest step does not remove it either")
			AssertEq(Items("dungeon_healer"), deletedItems, "the removal before the delete does not change the restored list")
			AssertEq(Items("dungeon_tank"), tankItems, "a list that was already there is undone as always")
		end)
		Transfer.ClearUndo()
		Welcome.ForTests.reset()
		Agio.db.shoppingLists, Agio.db.shoppingListPresets = saved[1], saved[2]
		if not ok then error(err, 0) end
	end)
end)

Test("Welcome lists: finishing again keeps out the items the player removed (#260)", function()
	WindowStubs({}, function()
		local Prebuilt, Model = Agio.PrebuiltLists, Agio.MODULES.BuyLists
		Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
		Prebuilt.ApplySelection(Agio.db, { dungeon_healer = true })
		local healer = Prebuilt.FindList(Agio.db, "dungeon_healer")
		local removed = healer.items[2].id
		Model.RemoveItemEverywhere(healer, removed)
		local before = #healer.items
		Welcome.ForTests.reset()
		Welcome.Open("command")
		Welcome.ForTests.finish()
		Model.GetLists()
		healer = Prebuilt.FindList(Agio.db, "dungeon_healer")
		AssertEq(#healer.items, before, "the removed item stays out")
		AssertTrue(not Model.HasItem(healer, removed), "it is not in the list")
		Welcome.ForTests.reset()
	end)
end)

Test("Welcome lists: reopening shows the lists that exist now, and the first run's defaults are not used", function()
	WindowStubs({}, function()
		Agio.Config.Set("welcomeStatus", { state = "skipped", at = 1 })
		Agio.PrebuiltLists.ApplySelection(Agio.db, { raid_consumes = true, dungeon_caster = true })
		local d = Welcome.ForTests.freshDraft()
		AssertEq(d.lists.raid_consumes, true, "the raid list exists: ticked")
		AssertEq(d.lists.craft_mats, nil, "the removed list is not in the draft on reopening")
		AssertEq(d.lists.dungeon_caster, true, "the caster list exists: ticked")
		AssertEq(d.lists.dungeon_tank, false, "a role never picked stays off")
		local roles = OpenListsStep()
		AssertEq(roles[3].chip._active, true, "the caster chip shows what exists")
		AssertEq(roles[1].chip._active, false, "the healer chip does not")
	end)
end)

-- ---------------------------------------------------------------------------
-- Prices step: the note without Agio Sync (issue #144)
-- ---------------------------------------------------------------------------

-- A measured frame stub with recorded anchors, sizes and wrapped text height. The text measure grows with the font size
-- and wraps at the width the layout gives it, so the layout checks see the same arithmetic as a client at any uiFontOffset.
local function NewMeasuredClient()
	local client = { frames = {} }
	local function Plain(text)
		return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end
	local function NewStub(kind, parent)
		local f = {
			__type = kind,
			__parent = parent,
			__shown = true,
			__scripts = {},
			__points = {},
			__children = {},
			_text = "",
			_w = 0,
			_h = 0,
		}
		if type(parent) == "table" and parent.__children then
			parent.__children[#parent.__children + 1] = f
		end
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
		function Methods.SetShown(self, on)
			if on then self:Show() else self:Hide() end
		end
		function Methods.IsShown(self)
			if self.__shown == false then return false end
			local p = self.__parent
			if type(p) == "table" and type(p.IsShown) == "function" then return p:IsShown() end
			return true
		end
		function Methods.IsVisible(self) return self:IsShown() end
		function Methods.SetScript(self, event, fn) self.__scripts[event] = fn end
		function Methods.GetScript(self, event) return self.__scripts[event] end
		function Methods.HookScript(self, event, fn)
			local prev = self.__scripts[event]
			if not prev then
				self.__scripts[event] = fn
			else
				self.__scripts[event] = function(...)
					prev(...)
					fn(...)
				end
			end
		end
		function Methods.GetParent(self) return self.__parent end
		function Methods.GetName() return nil end
		function Methods.GetObjectType(self) return self.__type or "Frame" end
		function Methods.IsObjectType(self, kind) return self.__type == kind end
		function Methods.SetPoint(self, point, rel, relPoint, x, y)
			if type(rel) == "number" then
				x, y = rel, relPoint
			end
			self.__points[#self.__points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
			return self
		end
		function Methods.ClearAllPoints(self)
			self.__points = {}
			return self
		end
		function Methods.SetSize(self, w, h)
			self._w, self._h = w, h
			return self
		end
		function Methods.SetWidth(self, w)
			self._w = w
			return self
		end
		function Methods.SetHeight(self, h)
			self._h = h
			return self
		end
		function Methods.GetWidth(self) return self._w end
		function Methods.GetHeight(self) return self._h end
		function Methods.GetFrameLevel() return 0 end
		function Methods.GetEffectiveScale() return 1 end
		function Methods.GetScale() return 1 end
		function Methods.GetAlpha() return 1 end
		function Methods.GetLeft() return 0 end
		function Methods.GetTop() return 0 end
		function Methods.GetRight() return 0 end
		function Methods.GetBottom() return 0 end
		function Methods.SetText(self, value)
			self._text = value == nil and "" or tostring(value)
			return self
		end
		function Methods.GetText(self) return self._text end
		function Methods.SetWordWrap(self, on)
			self._wrap = on ~= false
			return self
		end
		function Methods.SetJustifyH(self, justify)
			self._justify = justify
			return self
		end
		function Methods.SetFont(self, path, size, flags)
			self._font = { path = path, size = size, flags = flags or "" }
			return true
		end
		function Methods.SetFontObject(self, obj)
			self._fontObject = obj
			return self
		end
		function Methods.GetFont(self)
			if not self._font then return nil end
			return self._font.path, self._font.size, self._font.flags
		end
		function Methods.SetTextColor() return self end
		function Methods.SetShadowOffset() return self end
		function Methods.SetShadowColor() return self end
		function Methods.GetFontString() return nil end
		function Methods.CreateFontString(self) return NewStub("FontString", self) end
		function Methods.CreateTexture(self) return NewStub("Texture", self) end
		function Methods.CreateMaskTexture(self) return NewStub("MaskTexture", self) end
		function Methods.CreateAnimationGroup(self) return NewStub("AnimationGroup", self) end
		function Methods.CreateAnimation(self) return NewStub("Animation", self) end
		-- The wrapped text measure: 0.55 of the font size per character and a 1.4 line, like a plain text face.
		function Methods.GetStringWidth(self)
			if self.__type ~= "FontString" then return 0 end
			local size = self._font and self._font.size or 12
			return #Plain(self._text) * size * 0.55
		end
		function Methods.GetNumLines(self)
			if self.__type ~= "FontString" then return 1 end
			if not self._w or self._w <= 0 then return 1 end
			return math.max(1, math.ceil(self:GetStringWidth() / self._w))
		end
		function Methods.GetStringHeight(self)
			if self.__type ~= "FontString" then return 0 end
			local size = self._font and self._font.size or 12
			return self:GetNumLines() * size * 1.4
		end
		return setmetatable(f, {
			__index = function(_, k)
				if Methods[k] ~= nil then return Methods[k] end
				if type(k) ~= "string" then return nil end
				if k == "CloseButton" then return nil end
				if not k:match("^%u") then return nil end
				return function(s) return s end
			end,
		})
	end
	client.CreateFrame = function(kind, _, parent)
		local frame = NewStub(kind, parent)
		client.frames[#client.frames + 1] = frame
		return frame
	end
	return client
end

local function WithMeasuredWelcome(syncPresent, body)
	local client = NewMeasuredClient()
	WithStubs({
		owners = {
			[_G] = {
				CreateFrame = client.CreateFrame,
				InCombatLockdown = function() return false end,
			},
			[Agio.Kit] = { Notify = function() end },
			[Agio.Sync] = { IsPresent = function() return syncPresent == true end },
			[Modules] = {
				Installed = ModulesStub({}).Installed,
				Enabled = ModulesStub({}).Enabled,
			},
		},
	}, function()
		body(client)
	end)
end

local function FindFontByText(owner, text)
	if owner.__type == "FontString" and owner._text == text then
		return owner
	end
	for _, child in ipairs(owner.__children or {}) do
		local found = FindFontByText(child, text)
		if found then return found end
	end
	return nil
end

local function TopOf(fs)
	local point = fs.__points[1]
	assert(point, "the text has no anchor")
	return -point.y
end

-- The visible height of the welcome step (620 px window, title bar and padding, footer, kicker bleed).
local function PricesViewHeight()
	return 620 - (Agio.Theme.TitleBar.Bottom() + 18 - 4) - 58 - 4
end

local function RestoreLook(savedLang, savedOffset)
	Agio.Config.Set("uiLanguage", savedLang)
	Agio.Config.Set("uiFontOffset", savedOffset)
	Agio.Theme.SetFontOffset(savedOffset)
	Welcome.ForTests.reset()
	Welcome.ForTests.forgetFrame()
end

Test("Welcome prices: the note without Agio Sync has the owner's texts, shows no web address and is no link", function()
	local entry = Agio.Strings.Entry("welcome", "sp_no_sync")
	AssertTrue(entry ~= nil, "the text exists")
	AssertEq(entry.es, "¿Sin Agio Sync? Escanea varios días o descarga el historial ya listo desde la web de Agio.", "the Spanish text")
	AssertEq(entry.en, "No Agio Sync? Scan for several days, or download ready-made history from Agio's website.", "the English text")
	for _, lang in ipairs({ "es", "en" }) do
		local text = entry[lang]
		for _, banned in ipairs({ "http", "www.", ".com", "agioah", "|H", "|h" }) do
			AssertTrue(not text:find(banned, 1, true), lang .. ": no web address or link in the note (" .. banned .. ")")
		end
	end
end)

Test("Welcome prices: the note shows only without Agio Sync and the existing note stays visible with it", function()
	local savedLang = Agio.Config.Get("uiLanguage")
	local savedOffset = Agio.Config.Get("uiFontOffset")
	local ok, err = pcall(function()
		for _, present in ipairs({ false, true }) do
			WithMeasuredWelcome(present, function()
				Agio.Config.Set("uiLanguage", "es")
				Agio.Config.Set("uiFontOffset", 1)
				Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
				Welcome.ForTests.reset()
				Welcome.ForTests.forgetFrame()
				AssertTrue(Welcome.Open("command"), "the welcome opens")
				Welcome.ForTests.goTo(4)
				local root = Welcome.ForTests.frame()
				local newText = Agio.Strings.T("welcome", "sp_no_sync")
				local laterText = Agio.Strings.T("welcome", "sp_later")
				local noSync = FindFontByText(root, newText)
				local later = FindFontByText(root, laterText)
				AssertTrue(noSync ~= nil, "the no-Sync note is built")
				AssertTrue(later ~= nil, "the existing note is built")
				if present then
					AssertEq(noSync.__shown, false, "the note is hidden when Agio Sync is present")
				else
					AssertTrue(noSync.__shown ~= false, "the note is shown without Agio Sync")
				end
				AssertTrue(later.__shown ~= false, "the existing note stays visible")
				AssertEq(noSync.__type, "FontString", "the note is a plain text, not a link control")
				AssertTrue(noSync.__scripts.OnClick == nil and noSync.__scripts.OnMouseDown == nil, "the note has no click handler")
				AssertTrue(not newText:find(laterText, 1, true) and not laterText:find(newText, 1, true), "neither note repeats the other")
			end)
		end
	end)
	RestoreLook(savedLang, savedOffset)
	if not ok then error(err, 0) end
end)

Test("Welcome prices: both notes fit under the presets with no overlap or cut at default and largest text size, in es and en", function()
	local savedLang = Agio.Config.Get("uiLanguage")
	local savedOffset = Agio.Config.Get("uiFontOffset")
	local ok, err = pcall(function()
		for _, lang in ipairs({ "es", "en" }) do
			for _, offset in ipairs({ 1, 4 }) do
				WithMeasuredWelcome(false, function()
					Agio.Config.Set("uiLanguage", lang)
					Agio.Config.Set("uiFontOffset", offset)
					Agio.Theme.SetFontOffset(offset)
					Agio.Config.Set("welcomeStatus", { state = "done", at = 1 })
					Welcome.ForTests.reset()
					Welcome.ForTests.forgetFrame()
					AssertTrue(Welcome.Open("command"), "the welcome opens")
					Welcome.ForTests.goTo(4)
					local root = Welcome.ForTests.frame()
					local newText = Agio.Strings.T("welcome", "sp_no_sync")
					local laterText = Agio.Strings.T("welcome", "sp_later")
					local noSync = FindFontByText(root, newText)
					local later = FindFontByText(root, laterText)
					AssertTrue(noSync ~= nil and later ~= nil, "both notes are built")
					AssertTrue(noSync.__shown ~= false and later.__shown ~= false, "both notes are visible")
					AssertEq(noSync.__parent, later.__parent, "both notes belong to the prices page")
					local page = noSync.__parent
					local cards, cardsBottom = 0, 0
					for _, child in ipairs(page.__children) do
						if child.__type ~= "FontString" and child.title and child.body then
							cards = cards + 1
							cardsBottom = math.max(cardsBottom, TopOf(child) + child._h)
						end
					end
					AssertEq(cards, 3, "the three preset cards are on the page")
					local noSyncTop, laterTop = TopOf(noSync), TopOf(later)
					local noSyncH, laterH = noSync:GetStringHeight(), later:GetStringHeight()
					local label = lang .. " at text size " .. offset
					AssertTrue(noSyncTop >= cardsBottom, label .. ": the note starts under the presets")
					AssertTrue(laterTop >= noSyncTop + noSyncH, label .. ": the two notes do not overlap")
					AssertTrue(laterTop + laterH <= PricesViewHeight(), label .. ": both notes fit inside the step")
					AssertTrue(noSync._w > 0 and noSync._w <= 714 and later._w <= 714, label .. ": the notes use the step's content width")
				end)
			end
		end
	end)
	RestoreLook(savedLang, savedOffset)
	if not ok then error(err, 0) end
end)

end
