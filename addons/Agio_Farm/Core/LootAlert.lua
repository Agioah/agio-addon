local Agio = _G.Agio or {}
_G.Agio = Agio

-- Valuable loot alert (Agio.LootAlert, module Agio_Farm): when the player loots a stack worth more than the threshold of the
-- preference farmLootAlertThreshold (copper), it plays a sound. The value is the whole stack: the unit value of the item in the
-- farm's valuation (Agio.FarmSession.UnitValue, the farmValueMode preference) times the quantity looted. The sound is the curated
-- catalog entry chosen in the preference farmLootAlertSound (Agio.Sounds). The animation of the alert is not drawn here: the
-- most valuable line of the farm widget plays it when it shows the new item (Agio.PriciestAnim, FarmWidget.lua).
--
-- The alert fires only while the farm session is recording loot (Agio.FarmSession.RecordingState): the session runs. Paused or
-- not started, there is no sound and no animation; the skip is logged at debug with its reason (farm.alert.skipped: paused or
-- idle). It is a consumer of the loot feed (LOOT_RECORDED, Core/LootFeed.lua). Money records are not alerts: the alert is about
-- items.
--
-- At most one alert per looted stack (one loot record is one stack), and at most one alert per MIN_INTERVAL_SEC seconds, so a
-- burst of loot plays once. A stack below the threshold does not start the interval. The animation (the preference
-- farmLootAlertAnim) is not part of the alert: the most valuable line of the farm widget plays it. LootAlert.Test (the test button of
-- the configuration window) only plans the animation of its preview. Logs carry item ids and copper only, never names.

local LootAlert = {}
Agio.LootAlert = LootAlert

local LOG = "farm"
local EVENTS = Agio.Contracts.EVENTS
-- The shortest time between two alert sounds, on the client clock (GetTime).
local MIN_INTERVAL_SEC = 0.5

-- The GetTime of the last sound the alert played (nil before the first one).
local lastPlayedAt = nil

local function Now()
	return _G.GetTime and _G.GetTime() or 0
end

--- The sound the alert plays: the chosen curated name, or the default when the saved name is not in the curated list.
---@return string
function LootAlert.SoundName()
	return Agio.Sounds.OrDefault(Agio.Config.Get("farmLootAlertSound"))
end

--- The animation the preference farmLootAlertAnim chooses (pulse when the saved value is unknown).
---@return string style one of Agio.PriciestAnim.STYLE_IDS
function LootAlert.AnimStyle()
	return Agio.PriciestAnim.StyleOf(Agio.Config.Get("farmLootAlertAnim"))
end

--- The value of a looted stack in copper: the farm's unit value of the item times the quantity looted.
---@param itemKey string
---@param qty number
---@return number copper
function LootAlert.StackValue(itemKey, qty)
	return Agio.FarmSession.UnitValue(itemKey) * qty
end

-- The alert decision for one item record: plays, or logs why it does not. A valuable stack also shows its toast (the item and its
-- value while the widget is open, else a line that asks to open it: FarmWidget.AlertToast).
local function OnLootRecorded(record)
	if type(record) ~= "table" or record.kind ~= "item" or type(record.itemKey) ~= "string" then
		return
	end
	if Agio.Config.Get("farmLootAlertEnabled") ~= true then
		return
	end
	-- The gate: the alert is about the loot the farm session records. Paused or not started: no sound, no animation.
	local recording, reason = Agio.FarmSession.RecordingState()
	if not recording then
		Agio.Log("debug", LOG, "farm.alert.skipped", "Loot alert skipped: the farm session is not recording loot", {
			reason = reason,
			itemId = Agio.ItemKey.ToID(record.itemKey),
		})
		return
	end
	local qty = tonumber(record.qty) or 1
	local value = LootAlert.StackValue(record.itemKey, qty)
	local threshold = tonumber(Agio.Config.Get("farmLootAlertThreshold")) or 0
	local data = {
		itemId = Agio.ItemKey.ToID(record.itemKey),
		qty = qty,
		copper = value,
		threshold = threshold,
	}
	if not (value > threshold) then
		Agio.Log("debug", LOG, "farm.alert.below", "Looted stack is not worth the loot alert", data)
		return
	end
	local now = Now()
	if lastPlayedAt and now - lastPlayedAt < MIN_INTERVAL_SEC then
		Agio.Log("debug", LOG, "farm.alert.throttled", "Loot alert skipped: a sound played less than the interval ago", data)
		return
	end
	local sound = LootAlert.SoundName()
	if Agio.Sounds.Play(sound) then
		lastPlayedAt = now
		data.sound = sound
		data.anim = LootAlert.AnimStyle()
		Agio.Log("debug", LOG, "farm.alert.played", "Valuable loot alert played", data)
	end
	Agio.FarmWidget.AlertToast(Agio.ItemInfo.Name(record.itemKey) or "", value)
end

--- The test of the alert, from the configuration window ("Probar aviso"): the configuration window animates its own preview
--- with the plan returned here. It plays no sound and touches no widget. The switch and the recording gate do not apply.
--- Logs farm.alert.test.
---@return table plan the animation plan of the chosen style (Agio.PriciestAnim.Plan): style and animated
function LootAlert.Test()
	local plan = Agio.PriciestAnim.Plan(LootAlert.AnimStyle())
	Agio.Log("info", LOG, "farm.alert.test", "Loot alert test", { style = plan.style, animated = plan.animated })
	return plan
end

--- Offline tests: forgets the interval of the last sound.
function LootAlert.ResetForTests()
	lastPlayedAt = nil
end

Agio.Events.On(EVENTS.LOOT_RECORDED, OnLootRecorded)

return LootAlert
