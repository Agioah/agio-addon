local Agio = _G.Agio or {}
_G.Agio = Agio

-- Which Auction House is open: the player's own faction house ("faction"), or the neutral one of the goblin house
-- ("neutral"). Detected once when the window opens (AUCTION_HOUSE_SHOW), kept until it closes (AUCTION_HOUSE_CLOSED).
-- The houses by key: "horde", "alliance" and "neutral". The player's own house is the player's faction.
-- The only signal is the faction of the auctioneer the player is talking to: a neutral auctioneer has no faction group
-- (UnitFactionGroup("npc") is nil), a faction auctioneer is Horde or Alliance. Names and deposit rates are not read.
-- The cut of each house is in Core/Money.lua (Money.CutPctFor); this module only says which house is open.

local AH = Agio.AH or {}
Agio.AH = AH

-- Open state of the window: open is true between AUCTION_HOUSE_SHOW and AUCTION_HOUSE_CLOSED; house is the decision.
-- browse is the session flag of the window's browse mode (Ver subasta, see AH.SetBrowse): it is not a saved preference and
-- lasts only while the window is shown with no Auction House open.
local state = { open = false, house = nil, step = nil, browse = false }

--- True while the Auction House window runs in browse mode (no Auction House open, prices of Agio Sync only).
---@return boolean
function AH.IsBrowse()
	return state.browse == true
end

--- Sets or clears the browse mode of the window (a session flag). Returns the previous value, so the caller logs the switch.
---@param on boolean
---@return boolean wasOn
function AH.SetBrowse(on)
	local was = state.browse == true
	state.browse = on == true
	return was
end

-- Calls a client function under the core's guard. nil when the function is missing or fails (the failure is logged there).
---@param label string
---@param fn any
---@param ... any
---@return any
local function ClientCall(label, fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local ok, value = Agio.SafeCall("house", label, fn, ...)
	if ok then
		return value
	end
	return nil
end

-- Decides the open house from the auctioneer's faction. Returns the house ("neutral" | "faction") and the step that
-- decided it: "npc_faction_nil" (neutral), "npc_faction" (Horde or Alliance auctioneer) or "default" (no NPC is targeted,
-- or its faction is neither Horde nor Alliance). Reads only the client; it changes no state.
---@return string house
---@return string step
function AH.DetectOpenHouse()
	if ClientCall("house.npcExists", _G.UnitExists, "npc") then
		-- A failed call is not a neutral answer: it falls back to the player's own house (SafeCall logs the failure).
		if type(_G.UnitFactionGroup) ~= "function" then
			return "faction", "default"
		end
		local ok, group = Agio.SafeCall("house", "house.npcFaction", _G.UnitFactionGroup, "npc")
		if not ok then
			return "faction", "npc_faction_error"
		end
		-- A neutral auctioneer of the goblin house has no faction group.
		if group == nil then
			return "neutral", "npc_faction_nil"
		end
		if group == "Horde" or group == "Alliance" then
			return "faction", "npc_faction"
		end
	end

	-- Nothing says neutral: the player's own faction house.
	return "faction", "default"
end

-- Handler of AUCTION_HOUSE_SHOW: detects the house once and keeps it until the window closes.
function AH.HandleShow()
	if Agio.OpenTiming then
		Agio.OpenTiming.Begin("auctioneer")
	end
	local house, step = AH.DetectOpenHouse()
	state.open = true
	state.house = house
	state.step = step
	Agio.Log("debug", "house", "detected", "Auction house detected", { house = house, step = step })
	-- The open house is now known: the AH lists and their prices read it (AH.GetOpenHouseKey), so they repaint.
	Agio.Events.Emit("AH_HOUSE_CHANGED")
	if Agio.OpenTiming then
		Agio.OpenTiming.Mark("house")
	end
end

-- Handler of AUCTION_HOUSE_CLOSED: the window is closed, so no house is open.
function AH.HandleClosed()
	local wasOpen = state.open
	if wasOpen then
		Agio.Log("debug", "house", "closed", "Auction house closed", { house = state.house or "none" })
	end
	state.open = false
	state.house = nil
	state.step = nil
	if wasOpen then
		Agio.Events.Emit("AH_HOUSE_CHANGED")
	end
end

-- The open house as the decision named it: "neutral" | "faction", or nil when the Auction House is closed.
---@return string|nil
function AH.GetOpenHouse()
	if not state.open then
		return nil
	end
	return state.house
end

-- The house key of the player's faction once it is known. The faction of the logged-in character does not change during a
-- session, and the price reads ask for it on every row (a missing answer is asked again, it is not kept).
local playerHouse = nil

-- The faction of the player: "horde" | "alliance", nil when the client does not tell it.
---@return string|nil
function AH.PlayerHouseKey()
	if playerHouse then
		return playerHouse
	end
	local faction = nil
	local characters = Agio.Characters
	if characters and type(characters.GetCurrent) == "function" then
		local me = characters.GetCurrent()
		faction = type(me) == "table" and me.faction or nil
	end
	if faction == nil then
		faction = ClientCall("house.playerFaction", _G.UnitFactionGroup, "player")
	end
	if type(faction) ~= "string" then
		return nil
	end
	local folded = faction:lower()
	if folded == "horde" or folded == "alliance" then
		playerHouse = folded
		return folded
	end
	return nil
end

-- The key of the open house: "horde" | "alliance" | "neutral", nil when the Auction House is closed or the faction of the
-- player is not known. The faction house is the player's own faction.
---@return string|nil
function AH.GetOpenHouseKey()
	local house = AH.GetOpenHouse()
	if house == nil then
		-- Browse mode reads the prices of the player's own house, as the window always did with no house open.
		if state.browse then
			return AH.PlayerHouseKey()
		end
		return nil
	end
	if house == "neutral" then
		return "neutral"
	end
	return AH.PlayerHouseKey()
end

-- True when the open house is not the player's own one (the neutral house, for the player's own faction). Scans of
-- such a house keep only their last known price (Core/HouseLatest.lua); they never enter the player's price history.
---@return boolean
function AH.IsOtherHouseOpen()
	local key = AH.GetOpenHouseKey()
	local own = AH.PlayerHouseKey()
	return key ~= nil and own ~= nil and key ~= own
end

-- Offline tests: the open state is set by the test, without the client events.
function AH.ResetForTests()
	state.open = false
	state.house = nil
	state.step = nil
	state.browse = false
	playerHouse = nil
end

-- The window's events, registered once at load like every core listener (the event hub guards each call).
Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", AH.HandleShow)
Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", AH.HandleClosed)

return AH
