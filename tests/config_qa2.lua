-- Offline tests for the configuration round 2 of 2026-11-26 (Agio/UI/ConfigWindow.lua, its pages, and
-- Agio/UI/Theme (the repaint of the look) and Agio/Core/Config.lua as the window uses them):
--   * the style notice: the fallback toast once per manual choice, and the style toast only for the player's own
--     choice (a repaint is silent);
--   * the configuration log: config.change (old/new for non-personal keys), tooltip.visibility, tooltip.order at info,
--     config.accept and config.cancel;
--   * Cancelar reverts every change made since the window opened, Aceptar keeps them (AgioDB);
--   * the tooltip preview and the item tooltip lines survive a font change;
--   * the configuration buttons size to their labels at the largest font and the rows flow without overlap.
-- Loaded by tests/run.lua before the sandbox seals os and io (the addon files are read with loadfile here):
--   assert(loadfile("../tests/config_qa2.lua"))()(Test, AssertEq, AssertTrue)
-- Every global the tests replace is restored afterwards, also when a test fails.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.Theme and Agio.Config and Agio.Kit and Agio.ConfigSchema and Agio.UI and Agio.MODULES.ItemTooltip,
	"config_qa2: the core modules must be loaded first")

-- ---------------------------------------------------------------------------
-- Frame stub: the widget methods the configuration window calls (the contract of tests/config_market_status.lua)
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
function M:SetJustifyH(j) self.__justify = j end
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
end

local function Subtree(root, out)
	out = out or {}
	out[#out + 1] = root
	for _, child in ipairs(root.__children or {}) do
		Subtree(child, out)
	end
	return out
end

-- Runs fn with the client stub installed; the replaced globals come back afterwards, also when fn fails.
local function WithClient(fn)
	InstallClient()
	created = {}
	local ok, err = pcall(fn)
	RestoreGlobals()
	created = {}
	if not ok then error(err, 0) end
end

local function LoadFresh(path)
	local chunk, err = loadfile(path)
	assert(chunk, "cannot load " .. path .. ": " .. tostring(err))
	return chunk()
end

local function CT(key, ...)
	return Agio.UI.ConfigText(key, ...)
end

-- Every log entry of one event, optionally filtered by its data.
local function LogEvents(event, pred)
	local hits = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if e.event == event and (not pred or pred(e)) then hits[#hits + 1] = e end
	end
	return hits
end

local function HasKey(list, key)
	for i = 1, #(list or {}) do
		if list[i] == key then return true end
	end
	return false
end

-- The last frame the window created with a given name (the tests find its controls by name).
local function FindFrame(name)
	for i = #created, 1, -1 do
		if created[i].__name == name then return created[i] end
	end
	return nil
end

-- Records every toast text while fn runs.
local function WithToasts(fn)
	local shown = {}
	local realNotify = Agio.Kit.Notify
	Agio.Kit.Notify = function(text) shown[#shown + 1] = tostring(text) end
	local ok, err = pcall(fn, shown)
	Agio.Kit.Notify = realNotify
	if not ok then error(err, 0) end
	return shown
end

local function CountText(list, text)
	local n = 0
	for i = 1, #list do
		if list[i] == text then n = n + 1 end
	end
	return n
end

-- The configuration window built and shown on the Ah page (the default), inside the client stub.
local function WithWindow(fn)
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
		Agio.UI.OpenConfig("test")
		local root = FindFrame("AgioConfigFrame")
		assert(root, "config_qa2: the configuration window was not built")
		fn(root)
	end)
end

-- The button of the window whose label reads `text` (every button with that label, in creation order).
local function FindButtons(root, text)
	local out = {}
	for _, w in ipairs(Subtree(root)) do
		if w._label and w._label.__text == text and w.__scripts.OnClick then
			out[#out + 1] = w
		end
	end
	return out
end

local function ClickButtons(root, text)
	local buttons = FindButtons(root, text)
	assert(#buttons > 0, "config_qa2: no button reads " .. text)
	for i = 1, #buttons do
		buttons[i]:Click()
	end
end

local function FindFrameByLabel(root, label)
	for _, w in ipairs(Subtree(root)) do
		if w._lbl and w._lbl.__text == label and w.__scripts.OnClick then
			return w
		end
	end
	return nil
end

-- Every test that changes a preference restores it, so the tests that follow start from the defaults.
local function CopyList(t)
	local out = {}
	for k, v in pairs(t) do out[k] = v end
	return out
end

-- ---------------------------------------------------------------------------
-- Skin notice
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- Configuration log
-- ---------------------------------------------------------------------------

Test("QA2 log: changes are logged at info with old and new values, personal state by key only", function()
	-- The session log is a bounded ring that earlier files fill: start it empty so the counts are this test's own.
	Agio.ClearLog()
	Agio.Config.Set("tooltipShowVendorSell", true)
	Agio.Config.Set("tooltipShowVendorSell", false)
	local change = LogEvents("config.change", function(e) return e.data and e.data.key == "tooltipShowVendorSell" end)
	AssertEq(#change, 1, "one config.change for the tooltip line switch")
	AssertEq(change[1].level, "info", "config.change is logged at info")
	AssertEq(change[1].data.old, true, "old value of the switch")
	AssertEq(change[1].data.new, false, "new value of the switch")
	AssertEq(#LogEvents("tooltip.visibility", function(e) return e.data.key == "tooltipShowVendorSell" end), 1,
		"tooltip visibility toggles are logged at info")
	Agio.Config.Set("tooltipShowVendorSell", false) -- unchanged: no second entry
	AssertEq(#LogEvents("config.change", function(e) return e.data and e.data.key == "tooltipShowVendorSell" end), 1,
		"a set that changes nothing logs nothing")
	Agio.Config.Set("tooltipShowVendorSell", true)
	-- Counted by key: the session log is capped, so its total length can stay flat once full.
	AssertEq(#LogEvents("config.change", function(e) return e.data and e.data.key == "tooltipShowVendorSell" end), 2,
		"config.change grows with each change")

	Agio.Config.HideSellItem(910001, "QA item")
	local personal = LogEvents("config.change", function(e) return e.data and e.data.key == "ahHiddenSellItems" end)
	AssertTrue(#personal >= 1, "hiding an item logs its list change")
	AssertEq(personal[#personal].data.personal, true, "the personal list is marked personal")
	AssertEq(personal[#personal].data.old, nil, "the personal list logs no old value")
	AssertEq(personal[#personal].data.new, nil, "the personal list logs no new value")
	Agio.Config.UnhideSellItem(910001)
end)

Test("QA2 log: moving a tooltip line logs tooltip.order at info and config.change for the order", function()
	local before = #LogEvents("tooltip.order")
	Agio.Config.MoveTooltipLine(1, 2)
	local orders = LogEvents("tooltip.order")
	AssertEq(#orders, before + 1, "one tooltip.order per move")
	AssertEq(orders[#orders].level, "info", "tooltip.order is logged at info")
	AssertTrue(#LogEvents("config.change", function(e) return e.data and e.data.key == "tooltipLineOrder" end) >= 1,
		"the line order change is a config.change too")
	Agio.Config.MoveTooltipLine(2, 1)
end)

-- ---------------------------------------------------------------------------
-- Cancelar and Aceptar
-- ---------------------------------------------------------------------------

Test("QA2 cancel: Cancelar reverts every change made since the window opened, Aceptar keeps them", function()
	WithWindow(function(root)
		local logBefore, fontBefore = Agio.Config.Get("logLevel"), Agio.Config.Get("uiFontOffset")
		Agio.Config.Set("ahGoblinMode", true) -- Goblin on: Ask off
		Agio.Config.Set("tooltipShowVendorSell", false)
		Agio.Config.Set("logLevel", "debug")
		Agio.Config.Set("uiFontOffset", 3)
		local sources = CopyList(Agio.Config.Get("inventorySources"))
		sources.bank = false
		Agio.Config.Set("inventorySources", sources)

		ClickButtons(root, CT("cfg_cancel"))
		AssertEq(Agio.Config.Get("ahGoblinMode"), false, "Cancelar restores Goblin Mode")
		AssertEq(Agio.Config.Get("ahAskMode"), true, "Cancelar restores Ask Mode")
		AssertEq(Agio.Config.Get("tooltipShowVendorSell"), true, "Cancelar restores the vendor sell line")
		AssertEq(Agio.Config.Get("logLevel"), logBefore, "Cancelar restores the log level")
		AssertEq(Agio.Config.Get("uiFontOffset"), fontBefore, "Cancelar restores the text scale")
		AssertEq(Agio.Config.Get("inventorySources").bank, true, "Cancelar restores the inventory sources")
		local cancel = LogEvents("config.cancel")
		AssertTrue(#cancel >= 1, "config.cancel is logged")
		local keys = cancel[#cancel].data.keys
		AssertTrue(HasKey(keys, "ahGoblinMode") and HasKey(keys, "inventorySources") and HasKey(keys, "tooltipShowVendorSell"),
			"config.cancel names the reverted keys")

		Agio.Config.Set("ahGoblinMode", true)
		local acceptBefore = #LogEvents("config.accept")
		ClickButtons(root, CT("cfg_save"))
		local accepted = LogEvents("config.accept")
		AssertEq(#accepted, acceptBefore + 1, "config.accept is logged on Aceptar")
		AssertTrue(HasKey(accepted[#accepted].data.keys, "ahGoblinMode"), "config.accept names the accepted keys")
		AssertEq(_G.AgioDB.ahGoblinMode, true, "Aceptar keeps the value in AgioDB (SavedVariables)")

		ClickButtons(root, CT("cfg_cancel"))
		AssertEq(Agio.Config.Get("ahGoblinMode"), true, "a Cancelar after Aceptar keeps the accepted value")
		Agio.Config.Set("ahGoblinMode", false)
	end)
end)

-- The all-columns control of a column block (ConfigColumns: `_allSeg`), its preview and Cancelar (issue #148).
local JUSTIFY_OF = { l = "LEFT", c = "CENTER", r = "RIGHT" }

local function HasHeaderKey(container, key)
	for _, w in ipairs(Subtree(container)) do
		if w._colKey == key then return true end
	end
	return false
end

local function AllColumnsOf(root, key)
	for _, w in ipairs(Subtree(root)) do
		if w._allSeg and (key == nil or HasHeaderKey(w, key)) then return w end
	end
	return nil
end

local function ClickAllColumns(container, key)
	for _, b in ipairs(container._allSeg.buttons) do
		if b.key == key then
			b.button:Click()
			return
		end
	end
	error("config_qa2: the all-columns control has no option " .. key)
end

-- Every preview header of the block as "key=justify", in the order the block draws them.
local function PreviewHeaders(container)
	local out = {}
	for _, w in ipairs(Subtree(container)) do
		if w._colKey and w._lbl then
			out[#out + 1] = w._colKey .. "=" .. tostring(w._lbl.__justify)
		end
	end
	return table.concat(out, ",")
end

Test("QA2 columns: Cancelar puts the saved all-columns alignment back, with the preview and the control", function()
	WithWindow(function(root)
		local container = AllColumnsOf(root)
		AssertTrue(container ~= nil, "the Auction House block has the all-columns control")
		local saved = container._allSeg.current
		local savedHeaders = PreviewHeaders(container)
		local want = saved == "c" and "l" or "c"

		ClickAllColumns(container, want)
		AssertEq(container._allSeg.current, want, "the control marks the new alignment")
		for _, w in ipairs(Subtree(container)) do
			if w._colKey and w._lbl then
				AssertEq(w._lbl.__justify, JUSTIFY_OF[want], "the preview header of " .. w._colKey .. " follows the control")
			end
		end

		ClickButtons(root, CT("cfg_cancel"))
		container = AllColumnsOf(root)
		AssertTrue(container ~= nil, "the block is drawn again after Cancelar")
		AssertEq(container._allSeg.current, saved, "Cancelar returns the control to the saved alignment")
		AssertEq(PreviewHeaders(container), savedHeaders, "Cancelar returns the preview to the saved alignment")
	end)
end)

Test("QA2 columns: the Accounting all-columns control sets every movable column and its preview", function()
	WithWindow(function(root)
		AssertTrue(Agio.UI.ConfigWindow.SelectPage("accounting", "test"), "the Accounting page is selected")
		local GC = Agio.GridColumns
		local container = AllColumnsOf(root, "sold")
		AssertTrue(container ~= nil, "the Accounting block has the all-columns control")

		ClickAllColumns(container, "l")
		for _, key in ipairs(GC.DefaultOrder("acc")) do
			if key ~= GC.FixedKey("acc") then
				AssertEq(GC.AlignOf("acc", key), "l", "the control sets " .. key .. " to Izq.")
			end
		end
		AssertEq(container._allSeg.current, "l", "every movable column is Izq.: the control marks Izq.")
		for _, w in ipairs(Subtree(container)) do
			if w._colKey and w._lbl then
				AssertEq(w._lbl.__justify, "LEFT", "the preview header of " .. w._colKey .. " is Izq.")
			end
		end

		ClickAllColumns(container, "r") -- back to the defaults for the tests that follow
		AssertEq(GC.AlignOf("acc", "sold"), "r", "the Accounting defaults are restored")
	end)
end)

-- The Sniper's five preferences: set by the Sniper window only (AGENTS.md exception), so this window does not snapshot them.
local SNIPER_WINDOW_KEYS = {
	sniperMaxPct = true, sniperMaxCrowdLots = true,
	sniperCategories = true, sniperBisClasses = true, sniperSubCategories = true,
}

Test("QA2 cancel: the Cancelar snapshot covers every preference of the schema except the toast position, the Buy quantity unit and the Sniper's five", function()
	WithWindow(function()
		local keys = Agio.UI.ConfigWindow.SnapshotKeys()
		local missing = {}
		for _, field in ipairs(Agio.ConfigSchema.FIELDS) do
			-- ahQtyUnit is written by the Buy header's selector only (AGENTS.md), never by this window: nothing to restore here.
			-- The Sniper's five are written by the Sniper window only (AGENTS.md): the configuration does not show them either.
				local preference = field.page ~= Agio.Enums.ConfigPage.STATE and field.key ~= "uiToastAnchor" and field.key ~= "ahQtyUnit"
					and not SNIPER_WINDOW_KEYS[field.key]
			if preference and not HasKey(keys, field.key) then missing[#missing + 1] = field.key end
		end
		AssertEq(#missing, 0, "preferences missing from the snapshot: " .. table.concat(missing, ", "))
	end)
end)

-- ---------------------------------------------------------------------------
-- Tooltips and the font change
-- ---------------------------------------------------------------------------

Test("QA2 tooltips: the preview and the item tooltip lines survive a font change", function()
	WithWindow(function(root)
		local tooltipsItem = FindFrameByLabel(root, CT("cfg_mod_tooltips"))
		assert(tooltipsItem, "config_qa2: the Tooltips module is in the sidebar")
		-- The session log is a bounded ring: start it empty so the counts below can grow.
		Agio.ClearLog()
		tooltipsItem:Click()
		local renderedBefore = #LogEvents("tooltip.preview.render")
		local appliedBefore = #LogEvents("tooltip.font.applied")

		Agio.Config.Set("uiFontOffset", 4); Agio.Theme.SetFontOffset(4) -- the text scale slider path: it refreshes the texts and their subscribers
		local renders = LogEvents("tooltip.preview.render")
		AssertTrue(#renders > renderedBefore, "the preview renders again after the font change")
		AssertEq(renders[#renders].data.lines, 7, "the preview renders every enabled line (seven with market stock and disenchant)")
		AssertTrue(#LogEvents("tooltip.font.applied") > appliedBefore, "tooltip.font.applied is logged")

		local header
		for _, w in ipairs(Subtree(root)) do
			if w.__text == CT("cfg_tt_preview_title") then header = w end
		end
		assert(header and header.__parent, "config_qa2: the preview header is built")
		AssertTrue((header.__parent:GetHeight() or 0) > 0, "the preview box keeps its height at the largest text scale")
		AssertTrue(header.__parent:IsShown(), "the preview stays shown at the largest text scale")

		TestPricebook.Set(TestAddonNs, { [910002] = { salesPerDay = 12 } }) -- a demand, so the demand line is one of the six
		local lines = Agio.MODULES.ItemTooltip.BuildLinesForTests(910002)
		AssertEq(#lines, 6, "the item tooltip still builds every enabled line after the font change")
		Agio.Config.Set("uiFontOffset", 1); Agio.Theme.SetFontOffset(1)
	end)
end)

-- ---------------------------------------------------------------------------
-- Buttons that size to their labels
-- ---------------------------------------------------------------------------

Test("QA2 buttons: the AH layout button sizes to its label at the largest font", function()
	WithWindow(function(root)
		local resetLayout = FindButtons(root, CT("cfg_reset"))[1]
		assert(resetLayout, "config_qa2: the Reset AH layout button is on the Subasta page")

		resetLayout._label.GetStringWidth = function() return 300 end
		Agio.Config.Set("uiFontOffset", 4)
		AssertEq(resetLayout.__w, 320, "the reset button is as wide as its label plus the padding")

		resetLayout._label.GetStringWidth = nil
		Agio.Config.Set("uiFontOffset", 1)
	end)
end)
end
