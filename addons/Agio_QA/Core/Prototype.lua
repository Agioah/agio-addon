-- The prototype's state for a QA test (Agio_QA, development only). The QA screens show the prototype as it is designed, not
-- the player's saved state: while a test runs, every window it shows is laid out at its prototype default size (Theme.Window
-- SIZES, def) and drawn at 100 %, and the settings the windows read are the schema defaults. Session.lua swaps the stores
-- (the windowLayout and the settings) for throwaway tables through its Swap, and Teardown puts every reference back; the
-- window geometry (size, scale and anchors) is put back by Prototype.Restore, before the test's closers run.
--
-- The settings the capture itself sets stay as the player has them (the language, navigation, variation and accent), with
-- the stores of the player's data (lists, inventory, mail history, characters) and the state of the client (welcome, minimap,
-- log preferences): the tests show that sample data themselves and it is never the prototype's default.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local Prototype = QA.Prototype or {}
QA.Prototype = Prototype

-- The UI is laid out on a 768-unit height: at 100 % one UI unit is one physical pixel on a screen of that height.
local UNIT_HEIGHT = 768

-- Settings a test keeps as the player has them: the capture's own settings and the stores of data or client state.
local KEPT = {
	uiLanguage = true,
	uiNavigation = true,
	uiVariation = true,
	uiAccent = true,
	windowLayout = true,
	uiSkins = true, -- the player's own skins: content, kept like the lists (the viewer's import screens show them)
	shoppingLists = true,
	inventory = true,
	mailHistory = true,
	mailRecents = true,
	mailAlts = true,
	mailFriendChars = true,
	forgottenCharacters = true,
	welcomeStatus = true,
	minimapAngle = true,
	minimapHide = true,
	logLevel = true,
	debugLogEnabled = true,
}

-- Saved values outside the schema: absent, their modules read the prototype's defaults.
local UNSCHEMA_KEYS = {}

--- A copy of a default value (tables are copied deeply, so a test cannot change the schema's own default).
local function Copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = Copy(x)
	end
	return out
end
Prototype.Copy = Copy

-- ---------------------------------------------------------------------------
-- Window geometry records
-- ---------------------------------------------------------------------------

-- The geometry of every window the player has when a test starts (Enter), by frame. A test may switch a window's layout before
-- Fit sees it (the Auction House's browse mode opens under windowLayout.ahView), so Remember takes the record from here.
local enteredGeometry = {}

--- The geometry of a frame now: its scale, size, anchors and the layout key it saves under (Window.UseLayout switches it).
---@param frame table
---@return table rec { frame, scale, w, h, points = { {point, relTo, relPoint, x, y}, ... }, layoutKey }
local function Capture(frame)
	local rec = { frame = frame, scale = frame.GetScale and frame:GetScale() or 1, w = frame.GetWidth and frame:GetWidth(), h = frame.GetHeight and frame:GetHeight(), points = {}, layoutKey = frame._agioResizeKey }
	local count = tonumber(frame.GetNumPoints and frame:GetNumPoints() or 1) or 1
	for i = 1, count do
		local point, relTo, relPoint, x, y = frame:GetPoint(i)
		if point then
			rec.points[#rec.points + 1] = { point, relTo, relPoint, x, y }
		end
	end
	return rec
end

--- Records the geometry of every window the player has now (Enter).
local function RecordWindows()
	enteredGeometry = {}
	local windows = Agio.Theme and Agio.Theme.Windows and Agio.Theme.Windows.Frames and Agio.Theme.Windows.Frames() or {}
	for _, entry in ipairs(windows) do
		enteredGeometry[entry.frame] = Capture(entry.frame)
	end
end

--- Swaps the player's settings for the prototype's: the windowLayout becomes empty (every window opens at its default size
--- and place), each schema setting that is not kept takes its default, and the saved offer columns and buy split are absent.
--- The swap function is Session's (every swapped reference is put back at Teardown); nothing is written to the player's store.
--- The geometry of every window is recorded first, so Restore puts back the player's own.
---@param swap fun(owner: table, key: string, value: any)
---@return integer settings how many settings were set to their defaults
function Prototype.Enter(swap)
	local db = Agio.db
	if not (db and swap) then
		return 0
	end
	RecordWindows()
	swap(db, "windowLayout", {})
	local count = 0
	local fields = Agio.ConfigSchema and Agio.ConfigSchema.FIELDS or {}
	for _, field in ipairs(fields) do
		local key = field.key
		if type(key) == "string" and not KEPT[key] then
			swap(db, key, Copy(field.default))
			count = count + 1
		end
	end
	for _, key in ipairs(UNSCHEMA_KEYS) do
		swap(db, key, nil)
	end
	return count
end

-- ---------------------------------------------------------------------------
-- Window geometry at 100 %
-- ---------------------------------------------------------------------------

-- The windows and toasts a test shows, with their geometry before the test: { frame, scale, w, h, points = { {...}, ... } }.
local touched = {}
local touchedSet = {}

--- The physical height of the screen, 0 when the client does not give it.
---@return number
local function PhysicalHeight()
	if _G.GetPhysicalScreenSize then
		local _, h = _G.GetPhysicalScreenSize()
		return tonumber(h) or 0
	end
	return 0
end

--- The effective scale of the frame's parent (UIParent when the frame has no parent the client reports).
---@param frame table
---@return number
local function ParentScale(frame)
	local parent = frame.GetParent and frame:GetParent() or nil
	if not (parent and parent.GetEffectiveScale) then
		parent = _G.UIParent
	end
	if parent and parent.GetEffectiveScale then
		return tonumber(parent:GetEffectiveScale()) or 1
	end
	return 1
end

--- Whether the windows can be drawn at 100 %: the screen height is known.
---@return boolean
function Prototype.CanScale()
	return PhysicalHeight() > 0
end

--- The physical pixels of one UI unit of the captured windows: 1 when they are drawn at 100 %, nil when the screen height
--- is unknown (the captures are then not at 100 %).
---@return integer|nil
function Prototype.UnitPixels()
	return Prototype.CanScale() and 1 or nil
end

-- The layout keys whose window is sized by a SIZES key other than their own (a docked list, the advisor). The others name their
-- SIZES entry themselves: the Auction House in browse mode is "ahView" (windowLayout.ahView, SIZES.ahView).
local SIZE_KEY_OF_LAYOUT = { profAdvisor = "advisor", quickList = "quicklist" }

--- The prototype default size of a window: Theme.Window.SIZES[key].def, found from the layout key the window is laid out under
--- now (Window.MakeResizable, Window.UseLayout). The farm widget takes the size of its mode. nil for a window without a size
--- (a toast, a modal).
---@param frame table
---@return number[]|nil
local function DefaultSizeOf(frame)
	local sizes = Agio.Theme and Agio.Theme.Window and Agio.Theme.Window.SIZES
	local layout = frame and frame._agioResizeKey
	if not (sizes and type(layout) == "string") then
		return nil
	end
	local key = SIZE_KEY_OF_LAYOUT[layout] or layout
	if layout == "farmWidget" then
		local state = Agio.FarmWidget and Agio.FarmWidget.StateForTests and Agio.FarmWidget.StateForTests() or {}
		key = state.mode == "compact" and "farmCompact" or "farm"
	end
	local bounds = sizes[key]
	return bounds and bounds.def or nil
end

--- Records the geometry of a frame the first time a test touches it: the one Enter recorded when the window existed then,
--- else the geometry now.
---@param frame table
local function Remember(frame)
	local rec = enteredGeometry[frame] or Capture(frame)
	touched[#touched + 1] = rec
	touchedSet[frame] = rec
	return rec
end

--- Shows a window (or a toast or a modal) at 100 %: its scale makes one UI unit one physical pixel, and a window with a
--- prototype default size is laid out at it, at the centre of the screen. A docked window (the quick buy list) keeps its
--- place, which its module sets from the AH window. Each frame is touched once per test; Restore puts its geometry back.
---@param frame table
function Prototype.Fit(frame)
	if not (frame and frame.SetSize) or touchedSet[frame] then
		return
	end
	Remember(frame)
	local height = PhysicalHeight()
	if height > 0 and frame.SetScale then
		local parentScale = ParentScale(frame)
		if parentScale > 0 then
			frame:SetScale((UNIT_HEIGHT / height) / parentScale)
		end
	end
	local size = DefaultSizeOf(frame)
	if size then
		frame:SetSize(size[1], size[2])
		if frame._agioResizeKey ~= "quickList" and frame.ClearAllPoints then
			frame:ClearAllPoints()
			frame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
		end
	end
end

--- Puts back the geometry of every frame the test touched, newest first: the layout key (a window the test switched to the
--- browse mode's layout is switched back), the scale, the size and the anchors.
function Prototype.Restore()
	for i = #touched, 1, -1 do
		local rec = touched[i]
		local frame = rec.frame
		if rec.layoutKey and frame._agioResizeKey ~= rec.layoutKey then
			-- The size and place it applies are overwritten below, with the player's own.
			Agio.Theme.Window.UseLayout(frame, rec.layoutKey)
		end
		if frame.SetScale then
			frame:SetScale(rec.scale)
		end
		if type(rec.w) == "number" and type(rec.h) == "number" then
			frame:SetSize(rec.w, rec.h)
		end
		if #rec.points > 0 and frame.ClearAllPoints then
			frame:ClearAllPoints()
			for _, p in ipairs(rec.points) do
				frame:SetPoint(p[1], p[2], p[3], p[4], p[5])
			end
		end
	end
	touched = {}
	touchedSet = {}
	enteredGeometry = {}
end
