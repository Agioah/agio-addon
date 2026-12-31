local Agio = _G.Agio or {}
_G.Agio = Agio

-- Disenchant gate (Agio.DisenchantGate): when the button of the Disenchant window may act (#203). It keeps one rule: a click
-- never acts on an item that the player did not see as the next one. It knows the click in flight, the player's cast, the
-- items the game refused in this session and since when the next item is on screen. No frames, no timers, no client reads:
-- the window passes the events and the time. Spec: docs/spec/08-PROFESSIONS-HUB.md section 13.

local Gate = {}
Agio.DisenchantGate = Gate

local LOG = "disenchant"
Gate.SPELL_DISENCHANT = 13262 -- Disenchant, by id (the same on every locale)
Gate.NEW_TARGET_SEC = 1       -- a next item that the player did not expect stays this long on screen before a click counts
Gate.NEXT_STEP_SEC = 0.3      -- the same for the second item of the list, after this window disenchanted the first
Gate.START_LIMIT_SEC = 5      -- a click whose cast has not started by now was refused by the game
Gate.CAST_LIMIT_SEC = 10      -- a cast that has not ended by now is forgotten
Gate.CONSUME_LIMIT_SEC = 3    -- how long the item of a finished cast may take to leave the bags

---@class DisenchantClick
---@field row DisenchantRow the item clicked
---@field phase string "sent" (no cast yet), "cast" or "done" (the cast ended, the item is still in the bags)
---@field at number when the phase began
---@field guid string|nil the client's id of the cast

---@class DisenchantGateState
---@field click DisenchantClick|nil
---@field cast { guid: string|nil, at: number }|nil any cast of the player
---@field refused table<string, number> identity of a refused item -> order of its refusal
---@field refusals number
---@field shownKey string|nil the item on screen as the next one
---@field shownAt number
---@field shownWait number
---@field secondKey string|nil the item that follows it in the list
---@field stepped boolean this window has just disenchanted the item on screen

local function Log(level, event, msg, data, duration)
	if Agio.Log then
		Agio.Log(level, LOG, event, msg, data, duration)
	end
end

---@return DisenchantGateState
function Gate.New()
	return { click = nil, cast = nil, refused = {}, refusals = 0, shownKey = nil, shownAt = 0, shownWait = 0, secondKey = nil, stepped = false }
end

--- One exact copy of an item in one exact place: any difference is another target.
---@param row DisenchantRow|DisenchantBagItem|nil
---@return string|nil
function Gate.Key(row)
	if type(row) ~= "table" then
		return nil
	end
	return table.concat({ tostring(row.bag), tostring(row.slot), tostring(row.itemID), tostring(row.itemGUID), tostring(row.link),
		tostring(row.stackCount) }, "|")
end

--- One copy of an item wherever it is (its GUID), or its place when the client gives no GUID.
---@param row DisenchantRow|DisenchantBagItem
---@return string
function Gate.Identity(row)
	if type(row.itemGUID) == "string" and row.itemGUID ~= "" then
		return row.itemGUID
	end
	return table.concat({ tostring(row.bag), tostring(row.slot), tostring(row.itemID), tostring(row.link) }, "|")
end

---@param gate DisenchantGateState
---@param row DisenchantRow
---@param now number
function Gate.Click(gate, row, now)
	gate.click = { row = row, phase = "sent", at = now, guid = nil }
end

local function Refuse(gate, reason, now)
	local click = gate.click
	gate.click = nil
	gate.refusals = gate.refusals + 1
	gate.refused[Gate.Identity(click.row)] = gate.refusals
	Log("warn", "click.refused", "The game did not disenchant the item: it goes to the end of the list",
		{ itemID = click.row.itemID, reason = reason }, now - click.at)
	return click.row
end

--- A cast of the player began.
---@param gate DisenchantGateState
---@param guid string|nil
---@param spellID number|nil
---@param now number
function Gate.CastStarted(gate, guid, spellID, now)
	gate.cast = { guid = guid, at = now }
	local click = gate.click
	if click and click.phase == "sent" and spellID == Gate.SPELL_DISENCHANT then
		click.phase, click.guid, click.at = "cast", guid, now
	end
end

--- A cast of the player ended. kind: "stopped", "succeeded", "failed" or "interrupted". Returns the item of the click when
--- the game refused it.
---@param gate DisenchantGateState
---@param kind string
---@param guid string|nil
---@param spellID number|nil
---@param now number
---@return DisenchantRow|nil refused
function Gate.CastEnded(gate, kind, guid, spellID, now)
	-- The client also reports the failure of a second cast tried during this one: that one ends nothing.
	if gate.cast and (guid == nil or gate.cast.guid == nil or gate.cast.guid == guid) then
		gate.cast = nil
	end
	local click = gate.click
	if not click then
		return nil
	end
	if click.guid ~= nil then
		if guid ~= click.guid then
			return nil
		end
	elseif spellID ~= Gate.SPELL_DISENCHANT then
		return nil
	end
	if kind == "stopped" or kind == "succeeded" then
		-- "stopped" ends a good cast and an interrupted one: the interruption, or the item still there, tells them apart.
		if click.phase ~= "done" then
			click.phase, click.at, click.guid = "done", now, guid
		end
		return nil
	end
	if click.phase == "sent" then
		return Refuse(gate, kind, now)
	end
	Log("info", "click.interrupted", "The cast did not finish: the item stays the next one", { itemID = click.row.itemID, reason = kind },
		now - click.at)
	gate.click = nil
	return nil
end

--- Ends the waits that are over: the item left the bags, or a limit of time passed. present: true while the exact item of the
--- click is still in its slot. Returns the item when the game refused it.
---@param gate DisenchantGateState
---@param present boolean
---@param lootOpen boolean
---@param now number
---@return DisenchantRow|nil refused
function Gate.Settle(gate, present, lootOpen, now)
	if gate.cast and now - gate.cast.at >= Gate.CAST_LIMIT_SEC then
		Log("warn", "cast.limit", "The end of a cast never came", nil, now - gate.cast.at)
		gate.cast = nil
	end
	local click = gate.click
	if not click then
		return nil
	end
	if not present then
		gate.stepped = click.phase == "done"
		gate.click = nil
		return nil
	end
	if click.phase == "sent" then
		if now - click.at >= Gate.START_LIMIT_SEC then
			return Refuse(gate, "no_answer", now)
		end
	elseif click.phase == "cast" then
		if now - click.at >= Gate.CAST_LIMIT_SEC then
			Log("warn", "click.limit", "The cast of the click never ended", { itemID = click.row.itemID }, now - click.at)
			gate.click = nil
		end
	elseif lootOpen then
		click.at = now
	elseif now - click.at >= Gate.CONSUME_LIMIT_SEC then
		Log("warn", "click.limit", "The item stayed in the bags after the cast", { itemID = click.row.itemID }, now - click.at)
		gate.click = nil
	end
	return nil
end

---@param gate DisenchantGateState
---@return boolean
function Gate.IsCasting(gate)
	return gate.click ~= nil or gate.cast ~= nil
end

--- Records the next item that goes on screen now, and the one after it. Returns how long it must still be seen before a click
--- on it counts (0 when it was seen).
---@param gate DisenchantGateState
---@param target DisenchantRow|nil
---@param second DisenchantRow|nil
---@param now number
---@return number seconds
function Gate.Show(gate, target, second, now)
	local key = Gate.Key(target)
	if key ~= gate.shownKey then
		local expected = gate.stepped and key ~= nil and key == gate.secondKey
		gate.shownKey, gate.shownAt = key, now
		gate.shownWait = expected and Gate.NEXT_STEP_SEC or Gate.NEW_TARGET_SEC
		gate.stepped = false
		if target then
			Log("debug", "target.shown", "Another item is the next one", { itemID = target.itemID, expected = expected })
		end
	end
	gate.secondKey = Gate.Key(second)
	if key == nil then
		return 0
	end
	return math.max(0, gate.shownWait - (now - gate.shownAt))
end

--- Nothing was seen: the window comes back on screen, so its next item has to be seen again.
---@param gate DisenchantGateState
function Gate.Unsee(gate)
	gate.shownKey, gate.secondKey, gate.stepped = nil, nil, false
end

--- When a wait ends by itself, in seconds from now, or nil when none runs.
---@param gate DisenchantGateState
---@param now number
---@return number|nil seconds
function Gate.NextLimit(gate, now)
	local best = nil
	local function Take(at, limit)
		local left = math.max(0, at + limit - now)
		if best == nil or left < best then
			best = left
		end
	end
	if gate.cast then
		Take(gate.cast.at, Gate.CAST_LIMIT_SEC)
	end
	local click = gate.click
	if click then
		Take(click.at, click.phase == "sent" and Gate.START_LIMIT_SEC or click.phase == "cast" and Gate.CAST_LIMIT_SEC or Gate.CONSUME_LIMIT_SEC)
	end
	return best
end

return Gate
