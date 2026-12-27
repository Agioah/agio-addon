local Agio = _G.Agio or {}
_G.Agio = Agio

-- Back to Agio (Agio.NativeReturn): the icon that a game window shows just left of its close button when Agio can be
-- brought back from it. Agio_AH and Agio_Mail park the game's window while their own window is shown; the icon there
-- parks it again and shows Agio's window. Agio_Professions opens beside the game's profession window; the icon there opens
-- Agio's window. One piece for every module (AGENTS.md: what more than one module uses lives in the core).
--
-- The icon is a frame of Agio's own: a child of the game's window, anchored to its close button (or to the window's
-- maximise/minimise button when that one is shown, so the icon sits left of it), so it moves, scales and hides with that
-- window. It never writes a field on a Blizzard frame, never hooks or replaces its scripts and is not protected. It only
-- reads the Blizzard frames it anchors to. Its visibility is the module's flag and the window's park state
-- (NativePanels.IsParked); the window's visibility is the parent's.

---@class AgioNativeReturnDef
---@field key string the log name of the window
---@field window table the game's window frame
---@field tooltip string|fun(): string the translated text, or a function that returns it (read on every hover)
---@field onClick fun() what a click does
---@field isOn (fun(): boolean)|nil whether the module is on (nil: always)
---@field isParked (fun(): boolean)|nil whether Agio has the window parked (nil: never)
---@field closeButton table|nil the close button (nil: the window's CloseButton, else "<WindowName>CloseButton")
---@field beside string[]|nil field names of the window's own buttons the icon sits left of while one is shown

---@class AgioNativeReturnHandle
---@field button table the icon (a child of the game's window)
---@field def AgioNativeReturnDef
---@field window table the game's window frame
---@field anchor table|nil the frame the icon is anchored to now
---@field Refresh fun()

local NativeReturn = {}
Agio.NativeReturn = NativeReturn

local ICON = "minimap_mark" -- Agio's own mark (UI/Theme/Icons.lua), tinted with the accent
local SIZE = 18
local GAP = 4 -- from the left edge of the frame the icon sits beside
local LEVEL_ABOVE = 10 -- the icon draws above the game window's own parts

local attached = {} -- window frame -> handle (one icon per window)
local order = {} -- the handles in the order they were attached
local warned = {} -- window key -> true once its degraded warning is logged

--- A frame object of the client (a userdata in game, a table in the tests): it has the frame methods.
---@param f any
---@return boolean
local function IsFrame(f)
	return f ~= nil and type(f.SetPoint) == "function"
end

--- The child of a game window named `field` (its field, else the global "<WindowName><field>"), or nil. Only read.
---@param window table
---@param field string
---@return table|nil
local function Child(window, field)
	local own = window[field]
	if IsFrame(own) then
		return own
	end
	if type(window.GetName) == "function" then
		local name = window:GetName()
		if type(name) == "string" and name ~= "" then
			local byName = _G[name .. field]
			if IsFrame(byName) then
				return byName
			end
		end
	end
	return nil
end

---@param key string
---@param reason string
local function Degrade(key, reason)
	if warned[key] then
		return
	end
	warned[key] = true
	Agio.Log("warn", "native", "return.degraded", "The back-to-Agio icon is not drawn on the game's window", {
		window = key, reason = reason,
	})
end

--- The frame the icon sits beside now: the first shown frame of def.beside (the window's own maximise/minimise button),
--- else the close button. nil when the window has no close button (another addon removed or replaced it).
---@param handle table
---@return table|nil
local function TargetOf(handle)
	local def = handle.def
	local close = def.closeButton or Child(handle.window, "CloseButton")
	if not IsFrame(close) then
		return nil
	end
	for _, field in ipairs(def.beside or {}) do
		local other = Child(handle.window, field)
		if other and other:IsShown() then
			return other
		end
	end
	return close
end

--- Anchors the icon to its target now (only when the target changed: the icon is moved, never redrawn).
---@param handle table
---@return table|nil target
local function Place(handle)
	local target = TargetOf(handle)
	if target and target ~= handle.anchor then
		handle.anchor = target
		handle.button:ClearAllPoints()
		handle.button:SetPoint("RIGHT", target, "LEFT", -GAP, 0)
	end
	return target
end

---@param handle table
local function Refresh(handle)
	local def = handle.def
	local on = def.isOn == nil or def.isOn() == true
	local parked = def.isParked ~= nil and def.isParked() == true
	local target = Place(handle)
	if on and not parked and target then
		handle.button:Show()
	else
		handle.button:Hide()
	end
end

--- Shows or hides every icon for its state now: shown while its module is on, its window is not parked and it has a
--- close button to sit beside. Called by the park listener of NativePanels, so the icon follows every Park and Unpark.
function NativeReturn.Refresh()
	for i = 1, #order do
		Refresh(order[i])
	end
end

--- Draws the icon beside the close button of a game window. One icon per window: a second call returns the first one.
---@param def AgioNativeReturnDef
---@return AgioNativeReturnHandle|nil handle nil when the window or its close button is not usable
function NativeReturn.Attach(def)
	if type(def) ~= "table" then
		return nil
	end
	local key = tostring(def.key or "window")
	local window = def.window
	if not IsFrame(window) then
		-- Not built yet (a window that loads on demand): nothing to draw, and nothing to warn about.
		return nil
	end
	if attached[window] then
		return attached[window]
	end
	local close = def.closeButton or Child(window, "CloseButton")
	if not IsFrame(close) then
		Degrade(key, "no close button")
		return nil
	end

	local btn = _G.CreateFrame("Button", nil, window)
	btn:SetSize(SIZE, SIZE)
	local base = type(window.GetFrameLevel) == "function" and window:GetFrameLevel() or 0
	btn:SetFrameLevel(base + LEVEL_ABOVE)
	btn:RegisterForClicks("LeftButtonUp")

	local glyph = btn:CreateTexture(nil, "ARTWORK")
	glyph:SetAllPoints(btn)
	Agio.Theme.Icons.Bind(glyph, ICON, "acc")

	local handle = { button = btn, def = def, window = window }
	handle.Refresh = function()
		Refresh(handle)
	end

	btn:SetScript("OnClick", function()
		Agio.Log("info", "native", "return.click", "Back to Agio pressed", { window = key })
		Agio.SafeCall("native", "return.click." .. key, def.onClick)
	end)
	btn:SetScript("OnEnter", function(self)
		local text = def.tooltip
		if type(text) == "function" then
			text = text()
		end
		if type(text) == "string" and text ~= "" then
			Agio.Theme.Tooltip.Show(self, text)
		end
	end)
	btn:SetScript("OnLeave", function()
		Agio.Theme.Tooltip.Hide()
	end)
	-- Re-placed when the icon shows (the window opened) and while it is shown, so the icon follows the window's own
	-- maximise/minimise button when that one shows or hides. Only reads: the Blizzard button is never written.
	btn:SetScript("OnShow", function()
		Place(handle)
	end)
	btn:SetScript("OnUpdate", function()
		Place(handle)
	end)

	attached[window] = handle
	order[#order + 1] = handle
	Refresh(handle)
	Agio.Log("info", "native", "return.attach", "Back-to-Agio icon drawn beside the close button", { window = key })
	return handle
end

if Agio.NativePanels and type(Agio.NativePanels.OnChanged) == "function" then
	Agio.NativePanels.OnChanged(NativeReturn.Refresh)
end

return NativeReturn
