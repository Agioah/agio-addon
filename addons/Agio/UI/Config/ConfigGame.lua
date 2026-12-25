-- Quality of life page of the configuration window (core Agio): settings that change how the game behaves while the player
-- plays. Today: fast loot (Core/FastLoot.lua) and the item finder's shortcut (UI/ItemFinder.lua: the switch and the key,
-- applied to the client's binding by the finder itself on CONFIG_CHANGED). Edits only preferences declared in
-- Core/ConfigSchema.lua. At login it also adopts a key the player bound in Key Bindings as the finder key.
-- `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Game = Page

local CAPTURE_TIMEOUT_SEC = 8
local ESCAPE_KEY = "ESCAPE"

-- The key capture: while it waits, the next key combination (modifiers and key) becomes the finder's key. Escape cancels.
-- A capture never outlives its timeout, so a closed window cannot keep the keyboard.
local capture = nil ---@type table|nil { frame, button, token }

local function FinderKey()
	local key = Agio.Config.Get("itemFinderKey")
	if type(key) == "string" and key ~= "" then
		return key
	end
	return "CTRL-F"
end

-- A key the player chose in the game's Key Bindings wins at login: it becomes the preference itemFinderKey instead of being
-- overwritten by the default. This file loads before UI/ItemFinder.lua and events run in registration order, so the adoption
-- happens before the finder applies its shortcut on the same PLAYER_LOGIN.
local function AdoptBoundFinderKey()
	local finder = Agio.UI.ItemFinder
	local bound = finder and finder.BoundKey and finder.BoundKey()
	if Agio.Config.Get("itemFinderShortcut") ~= true or type(bound) ~= "string" or bound == "" or bound == FinderKey() then
		return
	end
	Agio.Log("info", "finder", "shortcut.adopt", "Item finder key taken from the game's Key Bindings", {})
	Agio.Config.Set("itemFinderKey", bound)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", function()
		Agio.SafeCall("config", "finder.adopt", AdoptBoundFinderKey)
	end)
end

local function StopCapture(reason)
	if not capture then
		return
	end
	local c = capture
	capture = nil
	c.frame:EnableKeyboard(false)
	c.frame:Hide()
	c.button:SetText(Agio.UI.ConfigText("cfg_finder_key_change"))
	Agio.Log("debug", "config", "finder.key.capture", "Finder key capture ended", { reason = reason })
end

-- The name the player sees for a client action: its BINDING_NAME_<action> text, or the raw action when the client has none.
local function ActionName(action)
	local name = _G["BINDING_NAME_" .. action]
	if type(name) == "string" and name ~= "" then
		return name
	end
	return action
end

local function FinishCapture(key)
	local c = capture
	StopCapture("captured")
	local Finder = Agio.UI and Agio.UI.ItemFinder
	-- WoW's reserved keys (CTRL-R, ENTER, TAB) are refused first, with the prototype's message; then a key another action holds.
	local reserved = key and Finder and Finder.ReservedMessage and Finder.ReservedMessage(key)
	local holder = nil
	if not reserved then
		holder = key and Finder and Finder.KeyHolder and Finder.KeyHolder(key)
	end
	if reserved then
		Agio.Log("warn", "config", "finder.key.refused", "Finder key refused, WoW reserves it", { key = key, reason = "reserved" })
		Agio.Kit.Notify(reserved, "error")
	elseif holder then
		-- Another action of the client holds the key: it is not saved, so the row never shows a key that does not work.
		Agio.Log("warn", "config", "finder.key.refused", "Finder key refused, another action holds it", {
			key = key,
			action = holder,
		})
		Agio.Kit.Notify(Agio.UI.ConfigText("cfg_finder_key_taken", key, ActionName(holder)), "warn")
	else
		if key and Agio.Config.Get("itemFinderKey") ~= key then
			Agio.Config.Set("itemFinderKey", key)
		end
		Agio.Log("info", "config", "finder.key.set", "Finder key changed", { key = key or "" })
	end
	if c and c.onDone then
		c.onDone()
	end
end

local function StartCapture(button, onDone)
	if capture then
		StopCapture("restarted")
	end
	if not _G.CreateFrame then
		return
	end
	local frame = CreateFrame("Frame", "AgioFinderKeyCapture", UIParent)
	frame:SetAllPoints(UIParent)
	frame:SetFrameStrata("TOOLTIP")
	frame:EnableKeyboard(true)
	frame:SetPropagateKeyboardInput(false)
	frame:SetScript("OnKeyDown", function(_, key)
		Agio.SafeCall("config", "finder.key.press", function()
			if key == ESCAPE_KEY then
				StopCapture("escape")
				return
			end
			local Finder = Agio.UI and Agio.UI.ItemFinder
			local combo = Finder and Finder.ComboOf(key, _G.IsControlKeyDown and IsControlKeyDown(),
				_G.IsAltKeyDown and IsAltKeyDown(), _G.IsShiftKeyDown and IsShiftKeyDown())
			if combo then
				FinishCapture(combo)
			end
		end)
	end)
	frame:Show()
	button:SetText(Agio.UI.ConfigText("cfg_finder_key_capture"))
	local token = {}
	capture = { frame = frame, button = button, token = token, onDone = onDone }
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(CAPTURE_TIMEOUT_SEC, function()
			if capture and capture.token == token then
				StopCapture("timeout")
			end
		end)
	end
end

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local pages = {}

	pages["game"] = function(b)
		b.Section(CT("cfg_sec_game_loot"), nil, "cfg_sec_game_loot")
		b.Toggle(CT("cfg_fast_loot"), "fastLootEnabled",
			function() return Agio.Config.Get("fastLootEnabled") == true end,
			function(v) Agio.Config.Set("fastLootEnabled", v) end,
			{ hint = CT("cfg_fast_loot_desc"), kw = "cfg_kw_fastloot" })

		b.Section(CT("cfg_sec_game_finder"), nil, "cfg_sec_game_finder")
		b.Toggle(CT("cfg_finder_shortcut"), "itemFinderShortcut",
			function() return Agio.Config.Get("itemFinderShortcut") == true end,
			function(v) Agio.Config.Set("itemFinderShortcut", v) end,
			{ hint = CT("cfg_finder_shortcut_desc"), kw = "cfg_kw_finder" })
		b.Action(CT("cfg_finder_key"), {
			{
				label = CT("cfg_finder_key_change"),
				fn = function(button)
					StartCapture(button, nil)
				end,
			},
		}, {
			keys = "itemFinderKey",
			hint = CT("cfg_finder_key_desc"),
			kw = "cfg_kw_finder",
			labelFn = function()
				return CT("cfg_finder_key_label", FinderKey())
			end,
		})
	end

	return { pages = pages }
end

return Page
