-- Profession cache (ProfessionCache.lua): what makes a change of profession instant.
-- - The recipes of each profession of the character are saved when the client lists them (Agio.db.profRecipes[<character key>]
--   [<profession name>] = { all, learned }): the client only lists the recipes of the profession that is open.
-- - The rows of each profession are kept for the session (a "view"), and on the first opening of the game's profession window
--   the views of the other saved professions are built in the background, a few milliseconds per frame, out of combat.
-- The advisor shows a view at once and rebuilds it silently (UI/Advisor.lua). No frame is created here.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Cache = {}
Agio.MODULES.ProfessionCache = Cache

local LOG = "prof.cache"
-- Milliseconds one background slice may run, and the wait before trying again while the client or the advisor is busy.
local SLICE_MS = 3
local FIRST_WAIT, BUSY_WAIT, COMBAT_WAIT = 0.5, 0.2, 2

---@class ProfCacheJob
---@field name string the profession
---@field all number[] every recipe of the profession
---@field learned number[] the recipes of its rows
---@field phase string "outputs" | "rows"
---@field pos integer
---@field rows table[]
---@field opts table|nil price options of the rows
---@field signature string
---@field startedAt number
---@field slices integer

local views = {} ---@type table<string, { signature: string, rows: table[] }>
local captured = {} ---@type table<string, integer> profession -> recipes saved this session
local jobs = {} ---@type ProfCacheJob[]
local running = false
local preloaded = false
local isBusy = nil ---@type (fun(): boolean)|nil
local generation = 0

---@return number milliseconds
local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

---@param fn fun()
---@param seconds number
---@return boolean scheduled false when the client has no timer (offline)
local function After(seconds, fn)
	local timer = _G.C_Timer
	if not (timer and type(timer.After) == "function") then
		return false
	end
	timer.After(seconds, function()
		Agio.SafeCall(LOG, "slice", fn)
	end)
	return true
end

---@return string
local function PriceMode()
	return Agio.Config and Agio.Config.Get("profHubPriceMode") == "market" and "market" or "min"
end

---@param write boolean|nil true creates the character's table
---@return table|nil saved profession name -> { all, learned }
local function Saved(write)
	local chars = Agio.Characters
	local key = chars and type(chars.GetCurrentKey) == "function" and chars.GetCurrentKey() or nil
	if type(Agio.db) ~= "table" or type(key) ~= "string" or key == "" then
		return nil
	end
	if type(Agio.db.profRecipes) ~= "table" then
		if not write then
			return nil
		end
		Agio.db.profRecipes = {}
	end
	if type(Agio.db.profRecipes[key]) ~= "table" and write then
		Agio.db.profRecipes[key] = {}
	end
	return Agio.db.profRecipes[key]
end

--- The identity of a list of rows: its recipes and the options that change every row.
---@param ids number[]
---@param showAll boolean
---@param priceMode string
---@return string
function Cache.Signature(ids, showAll, priceMode)
	return tostring(#ids) .. ":" .. tostring(ids[1] or 0) .. ":" .. tostring(ids[#ids] or 0) .. ":" .. tostring(showAll) .. ":" .. tostring(priceMode)
end

---@param name string
---@param signature string
---@return table[]|nil rows nil when the profession has no rows of that signature
function Cache.GetView(name, signature)
	local view = views[name]
	return view and view.signature == signature and view.rows or nil
end

---@param name string
---@param signature string
---@param rows table[]
function Cache.SetView(name, signature, rows)
	if type(name) == "string" and name ~= "" then
		views[name] = { signature = signature, rows = rows }
	end
end

--- The advisor says when it builds its own rows: the background work waits for it.
---@param fn fun(): boolean
function Cache.SetBusy(fn)
	isBusy = fn
end

--- Forgets the session's views and stops the background work. The saved recipes stay.
function Cache.Forget()
	views, captured, jobs = {}, {}, {}
	running, preloaded = false, false
	generation = generation + 1
end

local Step

---@param seconds number
local function Schedule(seconds)
	local mine = generation
	running = After(seconds, function()
		if mine == generation then
			Step()
		end
	end)
	if not running then
		jobs = {}
	end
end

--- Works on the first job for one slice. True when the job ended.
---@param job ProfCacheJob
---@return boolean
local function Advance(job)
	local Model, CP = Agio.MODULES.AdvisorModel, Agio.MODULES.CraftProfit
	local started = NowMs()
	job.slices = job.slices + 1
	if job.phase == "outputs" then
		job.pos = CP.ReadOutputs(job.all, job.pos, SLICE_MS)
		if job.pos < #job.all then
			return false
		end
		job.phase, job.pos = "rows", 0
		local opts = Model.PriceOptions()
		opts.priceMode = PriceMode()
		-- The sub-recipes are looked up in this profession only, never in the open one.
		opts.findRecipeByOutput = CP.OutputFinder(job.all)
		job.opts = opts
		return false
	end
	while job.pos < #job.learned do
		job.pos = job.pos + 1
		local row = Model.BuildRow(job.learned[job.pos], job.opts)
		if row then
			job.rows[#job.rows + 1] = row
		end
		if NowMs() - started >= SLICE_MS then
			break
		end
	end
	if job.pos < #job.learned then
		return false
	end
	Model.SortRows(job.rows)
	Cache.SetView(job.name, job.signature, job.rows)
	Agio.Log("info", LOG, "preload.done", "The rows of a profession are ready", {
		profession = job.name, recipes = #job.rows, slices = job.slices, durationMs = NowMs() - job.startedAt,
	})
	return true
end

Step = function()
	running = false
	local job = jobs[1]
	if not job then
		return
	end
	if type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true then
		Schedule(COMBAT_WAIT)
		return
	end
	if isBusy and isBusy() then
		Schedule(BUSY_WAIT)
		return
	end
	-- The advisor may have built it meanwhile.
	if Cache.GetView(job.name, job.signature) then
		table.remove(jobs, 1)
	else
		-- A job that fails is dropped: the advisor builds that profession when it opens.
		local ok, done = Agio.SafeCall(LOG, "preload", Advance, job)
		if not ok or done then
			table.remove(jobs, 1)
		end
	end
	if #jobs > 0 then
		Schedule(0)
	end
end

---@param name string
---@param entry table|nil { all, learned }
local function Enqueue(name, entry)
	if type(entry) ~= "table" or type(entry.all) ~= "table" or type(entry.learned) ~= "table" then
		return
	end
	local signature = Cache.Signature(entry.learned, false, PriceMode())
	if Cache.GetView(name, signature) then
		return
	end
	for i = #jobs, 1, -1 do
		if jobs[i].name == name then
			if jobs[i].signature == signature then
				return
			end
			table.remove(jobs, i)
		end
	end
	jobs[#jobs + 1] = {
		name = name, all = entry.all, learned = entry.learned, signature = signature,
		phase = "outputs", pos = 0, rows = {}, startedAt = NowMs(), slices = 0,
	}
	if not running then
		Schedule(FIRST_WAIT)
	end
end

--- The profession on screen when it is the character's own, or nil (none, still loading, or somebody else's).
---@return string|nil
local function OwnOpenProfession()
	local ts = _G.C_TradeSkillUI
	if type(ts) ~= "table" or type(ts.GetBaseProfessionInfo) ~= "function" then
		return nil
	end
	for _, check in ipairs({ "IsDataSourceChanging", "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
		if type(ts[check]) == "function" then
			local ok, yes = Agio.SafeCall(LOG, check, ts[check])
			if ok and yes == true then
				return nil
			end
		end
	end
	local ok, info = Agio.SafeCall(LOG, "baseInfo", ts.GetBaseProfessionInfo)
	local name = ok and type(info) == "table" and info.professionName or nil
	for _, own in ipairs(Agio.MODULES.AdvisorModel.CraftProfessions()) do
		if own.label == name then
			return name
		end
	end
	return nil
end

--- Saves the recipes of the open profession, once per session and again when its number of recipes changes or one is learned,
--- and gets its rows ready.
---@return boolean saved
function Cache.Capture()
	local name = OwnOpenProfession()
	if not name then
		return false
	end
	local Model = Agio.MODULES.AdvisorModel
	local all = Model.RecipeIDs(true)
	if #all == 0 or captured[name] == #all then
		return false
	end
	local store = Saved(true)
	if not store then
		return false
	end
	local entry = { all = all, learned = Model.RecipeIDs(false) }
	store[name] = entry
	captured[name] = #all
	Agio.Log("info", LOG, "capture", "The recipes of a profession were saved", {
		profession = name, recipes = #all, learned = #entry.learned,
	})
	Enqueue(name, entry)
	return true
end

--- Gets the rows of every saved profession of the character ready, once per session (the first opening of the game's window).
function Cache.StartPreload()
	if preloaded then
		return
	end
	preloaded = true
	local store = Saved(false)
	local known, missing = 0, 0
	for _, own in ipairs(Agio.MODULES.AdvisorModel.CraftProfessions()) do
		local entry = store and store[own.label]
		if entry then
			known = known + 1
			Enqueue(own.label, entry)
		else
			missing = missing + 1
		end
	end
	Agio.Log("info", LOG, "preload.start", "The professions of the character are read in the background", {
		known = known, neverOpened = missing,
	})
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	local pending = false
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_LIST_UPDATE", function()
		if pending then
			return
		end
		pending = After(FIRST_WAIT, function()
			pending = false
			Cache.Capture()
		end)
	end)
	Agio.Events.RegisterWoWEvent("NEW_RECIPE_LEARNED", function()
		captured = {}
	end)
end

return Cache
