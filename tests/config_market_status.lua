-- Offline tests for the market data status block of the configuration window (Datos page,
-- Agio/UI/ConfigWindow.lua) and for Agio.SafeCall (Agio/Core/Log.lua).
-- The block is read-only: it reports Agio.PriceEngine.GetAvailability and writes no configuration key.
-- Loaded by tests/run.lua before the sandbox seals os and io (the addon files are read with loadfile here):
--   assert(loadfile("../tests/config_market_status.lua"))()(Test, AssertEq, AssertTrue)
-- Every global the tests replace is restored afterwards, also when a test fails.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.Theme and Agio.Config and Agio.Kit and Agio.PriceEngine and Agio.UI.HubSettings,
	"config_market_status: the core modules must be loaded first")

-- ---------------------------------------------------------------------------
-- Frame stub: the widget methods the configuration window calls (same contract as tests/config_window.lua)
-- ---------------------------------------------------------------------------
local function Noop() end
local created = {}
local nextId = 0

local saved = {} -- globals replaced by the stub, restored by RestoreGlobals
local M = {}     -- widget methods; any other Capitalised key is a no-op (WoW widget methods)
local Meta = {}
Meta.__index = function(t, k)
	local v = M[k]
	if v ~= nil then
		return v
	end
	if type(k) == "string" and k:match("^%u") and k ~= "ScrollBar" then
		return Noop
	end
	return nil
end

local function Attach(obj, parent)
	obj.__parent = parent
	obj.__children = {}
	if parent and parent.__children then
		parent.__children[#parent.__children + 1] = obj
	end
	created[#created + 1] = obj
	return obj
end

local function NewPiece(kind, parent)
	return Attach(setmetatable({
		__type = kind, __scripts = {}, __shown = true, __text = "", __w = 0, __h = 0,
		__points = {}, __alpha = 1, __events = {},
	}, Meta), parent)
end

local function NewFrame(frameType, name, parent, template)
	nextId = nextId + 1
	local f = NewPiece(frameType or "Frame", parent)
	f.__name, f.__template, f.__id = name, template, nextId
	f.__h, f.__w = 100, 100
	if name then
		saved[#saved + 1] = { name, rawget(_G, name) }
		_G[name] = f
	end
	return f
end

function M:SetScript(event, fn) self.__scripts[event] = fn end
function M:GetScript(event) return self.__scripts[event] end
function M:HookScript(event, fn)
	local prev = self.__scripts[event]
	self.__scripts[event] = function(...)
		if prev then prev(...) end
		return fn(...)
	end
end
function M:RegisterEvent(event) self.__events[event] = true end
function M:Show()
	self.__shown = true
	if self.__scripts.OnShow then self.__scripts.OnShow(self) end
end
function M:Hide()
	self.__shown = false
	if self.__scripts.OnHide then self.__scripts.OnHide(self) end
end
function M:IsShown() return self.__shown == true end
function M:IsVisible() return self.__shown == true end
function M:SetShown(v) if v then self:Show() else self:Hide() end end
function M:SetSize(w, h)
	self.__w, self.__h = w or 0, h or 0
	if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self) end
end
function M:SetWidth(w) self.__w = w or 0 end
function M:SetHeight(h) self.__h = h or 0 end
function M:GetWidth() return self.__w end
function M:GetHeight() return self.__h end
function M:GetText() return self.__text or "" end
function M:SetText(t) self.__text = tostring(t or "") end
function M:GetObjectType() return self.__type end
function M:IsObjectType(t) return self.__type == t end
function M:GetParent() return self.__parent end
function M:GetName() return self.__name end
function M:GetChildren() return unpack(self.__children) end
function M:GetNumChildren() return #self.__children end
function M:GetFrameLevel() return 1 end
function M:GetScale() return 1 end
function M:GetEffectiveScale() return 1 end
function M:GetAlpha() return self.__alpha or 1 end
function M:SetAlpha(a) self.__alpha = a end
function M:IsMouseEnabled() return true end
function M:IsEnabled() return self.__enabled ~= false end
function M:SetEnabled(v) self.__enabled = v ~= false end
function M:SetAttribute(k, v) self.__attrs = self.__attrs or {}; self.__attrs[k] = v end
function M:GetAttribute(k) return self.__attrs and self.__attrs[k] end
function M:CreateFontString() return NewPiece("FontString", self) end
function M:CreateTexture() return NewPiece("Texture", self) end
function M:CreateMaskTexture() return NewPiece("Texture", self) end
function M:ClearAllPoints() self.__points = {} end
function M:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], p[2], p[3], p[4], p[5]
end
function M:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then
		rel, relPoint, x, y = self.__parent, point, rel, relPoint
	end
	if rel == nil then rel = self.__parent end
	local entry = { point, rel, relPoint or point, x or 0, y or 0 }
	local replaced = false
	for i, p in ipairs(self.__points) do
		if p[1] == point then
			self.__points[i] = entry
			replaced = true
		end
	end
	if not replaced then self.__points[#self.__points + 1] = entry end
end
function M:GetBottom() return 0 end
function M:GetTop() return self:GetBottom() + self.__h end
function M:Click()
	if self.__enabled == false then return end
	if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton") end
end
function M:EnableMouse() end
function M:SetClipsChildren() end
function M:SetFrameStrata() end
function M:RegisterForDrag() end
function M:RegisterForClicks() end
function M:EnableMouseWheel() end

local function SetGlobal(name, value)
	saved[#saved + 1] = { name, rawget(_G, name) }
	_G[name] = value
end
local function RestoreGlobals()
	for i = #saved, 1, -1 do
		local entry = saved[i]
		if entry.restore then
			entry.restore()
		else
			_G[entry[1]] = entry[2]
		end
	end
	saved = {}
end

local locale = "esMX"
local function InstallClient()
	SetGlobal("CreateFrame", NewFrame)
	SetGlobal("UIParent", NewFrame("Frame", "UIParent"))
	SetGlobal("Minimap", NewFrame("Frame", "Minimap"))
	SetGlobal("GameTooltip", NewFrame("GameTooltip", "GameTooltip"))
	SetGlobal("UISpecialFrames", {})
	SetGlobal("SlashCmdList", {})
	SetGlobal("DEFAULT_CHAT_FRAME", { AddMessage = Noop })
	SetGlobal("InCombatLockdown", function() return false end)
	SetGlobal("GetLocale", function() return locale end)
	SetGlobal("GetTime", function() return 1000 end)
	SetGlobal("C_Timer", { After = function() end })
	SetGlobal("GameMenuFrame", nil)
	SetGlobal("Settings", nil)
	SetGlobal("SettingsPanel", nil)
	SetGlobal("InterfaceOptions_AddCategory", nil)
	SetGlobal("HideUIPanel", function(frame) frame:Hide() end)
	SetGlobal("hooksecurefunc", function(tbl, name, hook)
		local orig = tbl[name]
		tbl[name] = function(...)
			local r = { orig(...) }
			hook(...)
			return unpack(r)
		end
	end)
end

local function Subtree(root, out)
	out = out or {}
	out[#out + 1] = root
	for _, child in ipairs(root.__children or {}) do
		Subtree(child, out)
	end
	return out
end

local function FindFrame(name)
	for i = #created, 1, -1 do
		if created[i].__name == name then return created[i] end
	end
	return nil
end

-- A widget counts as visible when it and every ancestor up to `root` are shown.
local function ShownUnder(w, root)
	local cur = w
	while cur do
		if cur.__shown == false then return false end
		if cur == root then return true end
		cur = cur.__parent
	end
	return false
end

-- The texts of the widgets under `root` that are visible on screen.
local function VisibleTexts(root)
	local out = {}
	for _, w in ipairs(Subtree(root)) do
		if w.__text and w.__text ~= "" and ShownUnder(w, root) then
			out[w.__text] = w
		end
	end
	return out
end

-- The first widget under `root` whose text is `text`, shown or not.
local function FindText(root, text)
	for _, w in ipairs(Subtree(root)) do
		if w.__text == text then return w end
	end
	return nil
end

local function FindLogEvent(event)
	local hits = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if e.event == event then hits[#hits + 1] = e end
	end
	return hits
end

-- Loads an addon file fresh (its module-level state starts empty).
local function LoadFresh(path)
	local chunk, err = loadfile(path)
	assert(chunk, "cannot load " .. path .. ": " .. tostring(err))
	return chunk()
end

local function ReadSource(path)
	local fh = assert(io.open(path, "r"), "cannot open " .. path)
	local src = fh:read("*a")
	fh:close()
	return src
end

local function CT(key, ...)
	return Agio.UI.ConfigText(key, ...)
end

-- Runs fn with the client stub installed and every replaced global restored afterwards, even when fn fails.
local function WithClient(fn)
	InstallClient()
	created = {}
	local ok, err = pcall(fn)
	RestoreGlobals()
	created = {}
	if not ok then error(err, 0) end
end

-- The availability the test reports through Agio.PriceEngine.GetAvailability. `setAv` changes it between steps.
local NONE = { provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false }
local PROVIDER_AND_HISTORY = { provider = true, providerAgeDays = 2, pricebookHistory = true,
	typical = true, demand = true, longTerm = true }
local HISTORY_ONLY = { provider = false, pricebookHistory = true, typical = true, demand = false, longTerm = false }

-- Runs fn(setAv) with the client stub, a freshly loaded configuration window in `loc` (default es) and a stubbed
-- PriceEngine.GetAvailability. Everything is restored afterwards.
local function WithWindow(fn, loc)
	WithClient(function()
		locale = loc or "esMX"
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		local current = NONE
		local realGet = Agio.PriceEngine.GetAvailability
		Agio.PriceEngine.GetAvailability = function() return current end
		local ok, err = pcall(fn, function(av) current = av end)
		Agio.PriceEngine.GetAvailability = realGet
		locale = "esMX"
		if not ok then error(err, 0) end
	end)
end

-- Opens the configuration window and selects the Datos page from the sidebar; returns the window frame.
local function OpenDataPage()
	Agio.UI.OpenConfig("test")
	local cfg = FindFrame("AgioConfigFrame")
	AssertTrue(cfg and cfg:IsShown(), "the configuration window did not open")
	local btn
	for _, w in ipairs(Subtree(cfg)) do
		if w._lbl and w._lbl:GetText() == CT("cfg_mod_data") then btn = w end
	end
	AssertTrue(btn, "the sidebar has no Datos button")
	btn:Click()
	return cfg
end

local function Copy(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in pairs(v) do out[k] = Copy(x) end
	return out
end

local function SameValue(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for k, x in pairs(a) do
		if not SameValue(x, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

local function AssertVisible(texts, text, msg)
	AssertTrue(texts[text] ~= nil, msg .. " (not shown: " .. tostring(text) .. ")")
end

local function AssertHidden(texts, text, msg)
	AssertEq(texts[text], nil, msg .. " (shown but should be hidden: " .. tostring(text) .. ")")
end

local NOTE_TEXTS = { "cfg_mkt_market_na", "cfg_mkt_demand_na", "cfg_mkt_hist_na" }

-- ---------------------------------------------------------------------------
-- Market data block: the three availability cases
-- ---------------------------------------------------------------------------
Test("market status: provider and history present show both lines and no note", function()
	WithWindow(function(setAv)
		setAv(PROVIDER_AND_HISTORY)
		local texts = VisibleTexts(OpenDataPage())
		AssertVisible(texts, CT("cfg_sec_market"), "the market data header is missing")
		AssertVisible(texts, "Proveedor de datos de mercado: detectado (datos de hace 2 días)",
			"the provider line with its age is missing")
		AssertVisible(texts, "Historial de Agio Sync: disponible",
			"the history line is missing")
		for _, key in ipairs(NOTE_TEXTS) do
			AssertHidden(texts, CT(key), "a note shows although the data is available")
		end
		AssertHidden(texts, CT("cfg_mkt_explain"), "the explanation shows although the data is available")
	end)
end)

Test("market status: provider absent with history present shows 'not detected' and only the demand note", function()
	WithWindow(function(setAv)
		setAv(HISTORY_ONLY)
		local texts = VisibleTexts(OpenDataPage())
		AssertVisible(texts, "Proveedor de datos de mercado: no detectado", "the provider line is missing")
		AssertVisible(texts, "Historial de Agio Sync: disponible", "the history line is missing")
		-- The history provides the market value only: the long-term and the demand notes show.
		AssertHidden(texts, CT("cfg_mkt_market_na"), "a market note shows although the history provides the market value")
		AssertVisible(texts, CT("cfg_mkt_hist_na"), "the long-term note is missing: the history has no long-term average")
		AssertVisible(texts, CT("cfg_mkt_demand_na"), "the demand note is missing: demand comes only from the provider")
		AssertVisible(texts, CT("cfg_mkt_explain"), "the explanation is missing: the demand is still not available")
	end)
end)

Test("market status: both absent shows the three unavailability notes and the explanation", function()
	WithWindow(function(setAv)
		setAv(NONE)
		local texts = VisibleTexts(OpenDataPage())
		AssertVisible(texts, "Proveedor de datos de mercado: no detectado", "the provider line is missing")
		AssertVisible(texts, "Historial de Agio Sync: no disponible", "the history line is missing")
		AssertVisible(texts, "Valor de mercado: no disponible", "the market value note is missing")
		AssertVisible(texts, "Demanda (vendidos por día): no disponible", "the demand note is missing")
		AssertVisible(texts, "Promedio histórico: no disponible", "the longTerm average note is missing")
		AssertVisible(texts, CT("cfg_mkt_explain"), "the explanation is missing")
		local explain = CT("cfg_mkt_explain")
		AssertTrue(explain:find("tus propias lecturas", 1, true) ~= nil, "the explanation does not name the player's own readings")
		AssertTrue(explain:find("solo llega del proveedor", 1, true) ~= nil, "the explanation does not say demand comes only from the provider")
	end)
end)

Test("market status: the age phrase reads today, one day and N days", function()
	WithWindow(function(setAv)
		local expected = {
			[0] = "Proveedor de datos de mercado: detectado (datos de hoy)",
			[1] = "Proveedor de datos de mercado: detectado (datos de hace 1 día)",
			[7] = "Proveedor de datos de mercado: detectado (datos de hace 7 días)",
		}
		for days, text in pairs(expected) do
			setAv({ provider = true, providerAgeDays = days, pricebookHistory = false, typical = true, demand = true, longTerm = true })
			local texts = VisibleTexts(OpenDataPage())
			AssertVisible(texts, text, "wrong age phrase for " .. days .. " days")
			Agio.UI.ToggleConfig("test")
		end
	end)
end)

Test("market status: the English locale shows the English texts", function()
	WithWindow(function(setAv)
		setAv(NONE)
		local texts = VisibleTexts(OpenDataPage())
		AssertVisible(texts, CT("cfg_sec_market"), "the English header is missing")
		AssertVisible(texts, "Market data provider: not detected", "the English provider line is missing")
		AssertVisible(texts, "Market value: not available", "the English market note is missing")
		AssertVisible(texts, "Demand (sold per day): not available", "the English demand note is missing")
		AssertVisible(texts, "Historical average: not available", "the English longTerm note is missing")
		AssertVisible(texts, CT("cfg_mkt_explain"), "the English explanation is missing")
	end, "enUS")
end)

-- ---------------------------------------------------------------------------
-- Refresh: on every show and on CONFIG_CHANGED; re-layout on font changes
-- ---------------------------------------------------------------------------
Test("market status: reopening the window re-reads the engine", function()
	WithWindow(function(setAv)
		setAv(NONE)
		local cfg = OpenDataPage()
		AssertVisible(VisibleTexts(cfg), "Proveedor de datos de mercado: no detectado", "first open")
		cfg:Hide()
		setAv(PROVIDER_AND_HISTORY)
		Agio.UI.OpenConfig("test")
		local texts = VisibleTexts(cfg)
		AssertVisible(texts, "Proveedor de datos de mercado: detectado (datos de hace 2 días)",
			"the second show kept the old provider state")
		AssertHidden(texts, CT("cfg_mkt_market_na"), "the second show kept the old note")
		cfg:Hide()
	end)
end)

Test("market status: a CONFIG_CHANGED event refreshes the block", function()
	WithWindow(function(setAv)
		setAv(NONE)
		local cfg = OpenDataPage()
		AssertVisible(VisibleTexts(cfg), CT("cfg_mkt_market_na"), "the note is missing before the change")
		setAv(PROVIDER_AND_HISTORY)
		Agio.Events.Emit("CONFIG_CHANGED", "uiFontOffset", Agio.Config.Get("uiFontOffset"))
		local texts = VisibleTexts(cfg)
		AssertVisible(texts, "Proveedor de datos de mercado: detectado (datos de hace 2 días)",
			"CONFIG_CHANGED did not refresh the provider line")
		AssertHidden(texts, CT("cfg_mkt_market_na"), "CONFIG_CHANGED did not hide the note")
		cfg:Hide()
	end)
end)

Test("market status: the block re-lays out its lines on every font change", function()
	WithWindow(function(setAv)
		setAv(NONE)
		local cfg = OpenDataPage()
		local explainFS = FindText(cfg, CT("cfg_mkt_explain"))
		AssertTrue(explainFS, "the explanation is missing")
		local box = explainFS.__parent
		-- Stand-in measurements: 20 px per wrapped line, 40 px for the explanation.
		local explainH = 40
		for _, w in ipairs(Subtree(box)) do
			if w.__type == "FontString" and w.__text ~= "" then
				w.GetStringHeight = function() return w == explainFS and explainH or 20 end
			end
		end
		Agio.Theme.RefreshFonts()
		-- Six visible lines: five at 20 px and the explanation at 40 px, each followed by a 6 px gap; 6 + 130 + 46 + 4.
		AssertEq(box:GetHeight(), 186, "the block height at the first measurement")
		explainH = 60
		Agio.Theme.RefreshFonts()
		AssertEq(box:GetHeight(), 206, "the block did not grow when the text grew")
		cfg:Hide()
	end)
end)

-- ---------------------------------------------------------------------------
-- Read only: no configuration key is written, in either branch
-- ---------------------------------------------------------------------------
Test("market status: showing, refreshing and reopening the block writes no configuration key", function()
	WithWindow(function(setAv)
		local writes = {}
		local realSet = Agio.Config.Set
		Agio.Config.Set = function(key, value)
			writes[#writes + 1] = tostring(key)
			return realSet(key, value)
		end
		local ok, err = pcall(function()
			if Agio.db == nil then Agio.Config.Init() end
			local before = Copy(Agio.db)
			setAv(NONE)
			local cfg = OpenDataPage()
			setAv(HISTORY_ONLY)
			Agio.Events.Emit("CONFIG_CHANGED", "uiFontOffset", Agio.Config.Get("uiFontOffset"))
			cfg:Hide()
			Agio.UI.OpenConfig("test")
			cfg:Hide()
			AssertEq(#writes, 0, "the block wrote configuration keys: " .. table.concat(writes, ", "))
			AssertTrue(SameValue(before, Agio.db), "the saved configuration changed")
		end)
		Agio.Config.Set = realSet
		if not ok then error(err, 0) end
	end)
end)

Test("market status: TradeSkillMaster installed with no data shows desktop app notice, hidden when it has data", function()
	WithWindow(function(setAv)
		setAv({
			provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false,
			externalDetected = true, externalHasData = false,
		})
		local cfg = OpenDataPage()
		AssertVisible(VisibleTexts(cfg), CT("cfg_mkt_external_no_app"), "external no-app notice must show when it has no data")
		setAv({
			provider = false, pricebookHistory = false, typical = false, demand = false, longTerm = false,
			externalDetected = true, externalHasData = true,
		})
		Agio.Events.Emit("CONFIG_CHANGED", "uiFontOffset", Agio.Config.Get("uiFontOffset"))
		AssertHidden(VisibleTexts(cfg), CT("cfg_mkt_external_no_app"), "external no-app notice must hide when it has data")
		cfg:Hide()
	end)
end)

-- ---------------------------------------------------------------------------
-- Strings: every key of the block has es and en, and the locale picks the right one
-- ---------------------------------------------------------------------------
Test("market status: every market data key has es and en text and the locale picks it", function()
	local src = (ReadSource("Agio/UI/ConfigWindow.lua")
		.. ReadSource("Agio/UI/Config/ConfigStrings.lua")
		.. ReadSource("Agio/UI/Config/ConfigTooltips.lua")
		.. ReadSource("Agio/UI/Config/ConfigAH.lua")
		.. ReadSource("Agio/UI/Config/ConfigMail.lua")
		.. ReadSource("Agio_Professions/UI/ConfigProfessionsPage.lua")
		.. ReadSource("Agio_Accounting/UI/ConfigAccounting.lua")
		.. ReadSource("Agio/UI/Config/ConfigUI.lua")
		.. ReadSource("Agio/UI/Config/ConfigGame.lua")
		.. ReadSource("Agio/UI/Config/ConfigData.lua"))
	local keys = {
		"cfg_sec_market", "cfg_mkt_provider_yes", "cfg_mkt_provider_yes_plain", "cfg_mkt_provider_no",
		"cfg_mkt_web_yes", "cfg_mkt_web_yes_plain", "cfg_mkt_history_web",
		"cfg_mkt_history_yes", "cfg_mkt_history_no", "cfg_mkt_age_today", "cfg_mkt_age_one",
		"cfg_mkt_age_many", "cfg_mkt_market_na", "cfg_mkt_demand_na", "cfg_mkt_hist_na", "cfg_mkt_external_no_app", "cfg_mkt_explain",
		"cfg_mkt_app_running", "cfg_mkt_app_error", "cfg_mkt_app_stopped",
	}
	-- The table holds no market data key this test does not know about.
	local defined = {}
	for key in src:gmatch("\t(cfg_mkt_[%w_]+) = { es = ") do defined[#defined + 1] = key end
	AssertEq(#defined, #keys - 1, "the cfg_mkt_* keys in the table and in the test differ")

	local es, en = {}, {}
	for _, key in ipairs(keys) do
		local e, n = src:match("\t" .. key .. ' = { es = "(.-)", en = "(.-)" },')
		AssertTrue(e and e ~= "", "no es text for " .. key)
		AssertTrue(n and n ~= "", "no en text for " .. key)
		es[key], en[key] = e, n
	end
	WithClient(function()
		LoadFresh("Agio/UI/Config/ConfigStrings.lua")
		LoadFresh("Agio/UI/Config/ConfigTooltips.lua")
		LoadFresh("Agio/UI/Config/ConfigColumns.lua")
		LoadFresh("Agio/UI/Config/ConfigAH.lua")
		LoadFresh("Agio/UI/Config/ConfigMail.lua")
		LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
		LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
		LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
		LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
		LoadFresh("Agio/UI/Config/ConfigUI.lua")
		LoadFresh("Agio/UI/Config/ConfigGame.lua")
		LoadFresh("Agio/UI/Config/ConfigData.lua")
		LoadFresh("Agio/UI/Config/ConfigAbout.lua")
		LoadFresh("Agio/UI/ConfigWindow.lua")
		for _, key in ipairs(keys) do
			locale = "esMX"
			AssertEq(CT(key), es[key], "the Spanish locale does not show the es text of " .. key)
			locale = "enUS"
			AssertEq(CT(key), en[key], "the English locale does not show the en text of " .. key)
		end
		locale = "esMX"
	end)
end)

-- ---------------------------------------------------------------------------
-- Agio.SafeCall returns every value of the protected call
-- ---------------------------------------------------------------------------
Test("Agio.SafeCall: returns every value of the call, trailing and nil values included", function()
	local count = select("#", Agio.SafeCall("test", "safecall.many", function() return 1, nil, "three", 4, 5 end))
	AssertEq(count, 6, "ok plus the five returned values")
	local ok, a, b, c, d, e = Agio.SafeCall("test", "safecall.many", function() return 1, nil, "three", 4, 5 end)
	AssertEq(ok, true, "ok")
	AssertEq(a, 1, "first value")
	AssertEq(b, nil, "nil second value")
	AssertEq(c, "three", "third value")
	AssertEq(d, 4, "fourth value")
	AssertEq(e, 5, "fifth value")
end)

Test("Agio.SafeCall: passes the arguments through and returns nothing extra when the call returns nothing", function()
	local ok, sum, product, tag = Agio.SafeCall("test", "safecall.args", function(x, y, z)
		return x + y, x * y, z
	end, 2, 3, "z")
	AssertEq(ok, true, "ok")
	AssertEq(sum, 5, "sum")
	AssertEq(product, 6, "product")
	AssertEq(tag, "z", "tag")
	AssertEq(select("#", Agio.SafeCall("test", "safecall.none", function(_, _) end, 1, nil)), 1,
		"a call without results returns only ok")
end)

Test("Agio.SafeCall: an error returns false and the message, and writes an error log entry", function()
	local ok, msg = Agio.SafeCall("test", "safecall.boom", function() error("boom here") end)
	AssertEq(ok, false, "ok after an error")
	AssertTrue(tostring(msg):find("boom here", 1, true) ~= nil, "the message does not carry the error")
	AssertEq(select("#", Agio.SafeCall("test", "safecall.boom", function() error("boom again") end)), 2,
		"an error returns exactly false and the message")
	local hits = FindLogEvent("safecall.boom")
	local last = hits[#hits]
	AssertTrue(last ~= nil, "no log entry for the failed call")
	AssertEq(last.level, "error", "the failed call is not logged as an error")
	AssertTrue(last.message:find("boom", 1, true) ~= nil, "the log entry lacks the error message")
end)
end
