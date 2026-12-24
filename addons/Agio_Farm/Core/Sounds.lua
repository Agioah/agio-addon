local Agio = _G.Agio or {}
_G.Agio = Agio

-- Sounds (Agio.Sounds, module Agio_Farm): the curated catalog of sounds for the valuable loot alert and the playback of one of them.
-- Used by the loot alert (Agio_Farm/Core/LootAlert.lua) and by the sound picker of the configuration window
-- (Agio_Farm/UI/ConfigFarmPage.lua).
--
-- A catalog entry is a table with a stable string `id` (the value the preference farmLootAlertSound stores), a translated
-- `label` key (LABELS below, es and en in the same table) and exactly one of three sources:
--   kit    a SOUNDKIT name, resolved through the client's global SOUNDKIT table. An entry the client lacks is left out of
--          the picker and can never be played. Its id is the SOUNDKIT name, so preferences saved before the catalog
--          became tables keep working.
--   kitId  a raw SoundKit id, always listed and played with PlaySound(id, "Master").
--   file   a sound file, a FileDataID, always listed and played with PlaySoundFile(file, "Master").
-- Every playback goes to the "Master" channel, so the player's Master volume applies.

local Sounds = {}
Agio.Sounds = Sounds

local LOG = "sound"
local STRINGS = "sounds"
local CHANNEL = "Master"

-- The preference default: the coin sound of the loot window.
Sounds.DEFAULT = "LOOT_WINDOW_COIN_SOUND"

-- The label texts of the catalog (es neutral, en), registered in the core string registry under the "sounds" namespace.
Sounds.LABELS = {
	["sound.coins"] = { es = "Monedas", en = "Coins" },
	["sound.epicLoot"] = { es = "Botín épico", en = "Epic loot" },
	["sound.legendaryLoot"] = { es = "Botín legendario", en = "Legendary loot" },
	["sound.bossDefeated"] = { es = "Jefe derrotado", en = "Boss defeated" },
	["sound.lootBanner"] = { es = "Estandarte de botín", en = "Loot banner" },
	["sound.raidLoot"] = { es = "Botín de banda", en = "Raid loot" },
	["sound.warforged"] = { es = "Objeto forjado para la guerra", en = "Warforged item" },
	["sound.bonusRoll"] = { es = "Tirada de bonificación", en = "Bonus roll" },
	["sound.goldChest"] = { es = "Cofre de oro", en = "Gold chest" },
	["sound.digSite"] = { es = "Tesoro excavado", en = "Dig site treasure" },
	["sound.cheers"] = { es = "Vítores", en = "Cheers" },
	["sound.rankUp"] = { es = "Subida de rango", en = "Rank up" },
	["sound.worldQuest"] = { es = "Misión de mundo completada", en = "World quest complete" },
	["sound.questComplete"] = { es = "Misión completada", en = "Quest complete" },
	["sound.questReady"] = { es = "Misión lista", en = "Quest ready" },
	["sound.levelUp"] = { es = "Subir de nivel", en = "Level up" },
	["sound.levelUpFanfare"] = { es = "Fanfarria de nivel", en = "Level-up fanfare" },
	["sound.levelUpFanfare2"] = { es = "Fanfarria de nivel 2", en = "Level-up fanfare 2" },
	["sound.guildLevelUp"] = { es = "Nivel de hermandad", en = "Guild level up" },
	["sound.allianceVictory"] = { es = "Victoria de la Alianza", en = "Alliance victory" },
	["sound.hordeVictory"] = { es = "Victoria de la Horda", en = "Horde victory" },
	["sound.gong"] = { es = "Gong", en = "Gong" },
	["sound.mandokirLevelUp"] = { es = "Mandokir: subir de nivel", en = "Mandokir: level up" },
	["sound.readyCheck"] = { es = "Comprobación de banda", en = "Ready check" },
	["sound.raidWarning"] = { es = "Aviso de banda", en = "Raid warning" },
	["sound.bossEmote"] = { es = "Emoción de jefe", en = "Boss emote" },
	["sound.bossWhisper"] = { es = "Susurro de jefe", en = "Boss whisper" },
	["sound.alarm"] = { es = "Alarma", en = "Alarm" },
	["sound.murloc"] = { es = "Murloc", en = "Murloc" },
	["sound.murloc2"] = { es = "Murloc 2", en = "Murloc 2" },
	["sound.sheep"] = { es = "Oveja", en = "Sheep" },
	["sound.goblin"] = { es = "Goblin", en = "Goblin" },
	["sound.peon"] = { es = "Peón", en = "Peon" },
	["sound.peonYes"] = { es = "Peón: sí", en = "Peon: yes" },
	["sound.peonJobDone"] = { es = "Peón: trabajo terminado", en = "Peon: job done" },
	["sound.kobold"] = { es = "Kóbold", en = "Kobold" },
	["sound.pig"] = { es = "Cerdo", en = "Pig" },
	["sound.piglet"] = { es = "Cerdito", en = "Piglet" },
	["sound.polymorphPig"] = { es = "Polimorfia: cerdo", en = "Polymorph: pig" },
	["sound.polymorphChicken"] = { es = "Polimorfia: gallina", en = "Polymorph: chicken" },
	["sound.chicken"] = { es = "Gallina", en = "Chicken" },
	["sound.bushChicken"] = { es = "Gallina de arbusto", en = "Bush chicken" },
}
Agio.Strings.Register(STRINGS, Sounds.LABELS)

-- The catalog, in picker order: Epic loot, Alerts, Funny.
Sounds.CATALOG = {
	-- Epic loot: SOUNDKIT names.
	{ id = "LOOT_WINDOW_COIN_SOUND", kit = "LOOT_WINDOW_COIN_SOUND", label = "sound.coins" },
	{ id = "UI_EPICLOOT_TOAST", kit = "UI_EPICLOOT_TOAST", label = "sound.epicLoot" },
	{ id = "UI_LEGENDARY_LOOT_TOAST", kit = "UI_LEGENDARY_LOOT_TOAST", label = "sound.legendaryLoot" },
	{ id = "UI_RAID_BOSS_DEFEATED", kit = "UI_RAID_BOSS_DEFEATED", label = "sound.bossDefeated" },
	{ id = "UI_PERSONAL_LOOT_BANNER", kit = "UI_PERSONAL_LOOT_BANNER", label = "sound.lootBanner" },
	{ id = "UI_RAID_LOOT_TOAST_LESSER_ITEM_WON", kit = "UI_RAID_LOOT_TOAST_LESSER_ITEM_WON", label = "sound.raidLoot" },
	{ id = "UI_WARFORGED_ITEM_LOOT_TOAST", kit = "UI_WARFORGED_ITEM_LOOT_TOAST", label = "sound.warforged" },
	{ id = "UI_BONUS_LOOT_ROLL_END", kit = "UI_BONUS_LOOT_ROLL_END", label = "sound.bonusRoll" },
	{ id = "UI_GARRISON_COMMAND_TABLE_CHEST_UNLOCK_GOLD_SUCCESS", kit = "UI_GARRISON_COMMAND_TABLE_CHEST_UNLOCK_GOLD_SUCCESS", label = "sound.goldChest" },
	{ id = "UI_DIG_SITE_COMPLETION_TOAST", kit = "UI_DIG_SITE_COMPLETION_TOAST", label = "sound.digSite" },
	{ id = "UI_MISSION_SUCCESS_CHEERS", kit = "UI_MISSION_SUCCESS_CHEERS", label = "sound.cheers" },
	{ id = "UI_PVP_HONOR_PRESTIGE_RANK_UP", kit = "UI_PVP_HONOR_PRESTIGE_RANK_UP", label = "sound.rankUp" },
	{ id = "UI_WORLDQUEST_COMPLETE", kit = "UI_WORLDQUEST_COMPLETE", label = "sound.worldQuest" },
	{ id = "UI_AUTO_QUEST_COMPLETE", kit = "UI_AUTO_QUEST_COMPLETE", label = "sound.questComplete" },
	{ id = "IG_QUEST_LIST_COMPLETE", kit = "IG_QUEST_LIST_COMPLETE", label = "sound.questReady" },
	-- Epic loot: raw SoundKit ids and sound files. These ids come from community listings and are confirmed by ear in game;
	-- one that plays nothing is removed after the test.
	{ id = "KIT_888", kitId = 888, label = "sound.levelUp" },
	{ id = "FILE_567431", file = 567431, label = "sound.levelUpFanfare" },
	{ id = "FILE_567478", file = 567478, label = "sound.levelUpFanfare2" },
	{ id = "FILE_567528", file = 567528, label = "sound.guildLevelUp" },
	{ id = "FILE_567408", file = 567408, label = "sound.allianceVictory" },
	{ id = "FILE_567495", file = 567495, label = "sound.hordeVictory" },
	{ id = "FILE_565564", file = 565564, label = "sound.gong" },
	{ id = "FILE_554922", file = 554922, label = "sound.mandokirLevelUp" },
	-- Alerts: SOUNDKIT names.
	{ id = "READY_CHECK", kit = "READY_CHECK", label = "sound.readyCheck" },
	{ id = "RAID_WARNING", kit = "RAID_WARNING", label = "sound.raidWarning" },
	{ id = "RAID_BOSS_EMOTE_WARNING", kit = "RAID_BOSS_EMOTE_WARNING", label = "sound.bossEmote" },
	{ id = "UI_RAID_BOSS_WHISPER_WARNING", kit = "UI_RAID_BOSS_WHISPER_WARNING", label = "sound.bossWhisper" },
	{ id = "ALARM_CLOCK_WARNING_2", kit = "ALARM_CLOCK_WARNING_2", label = "sound.alarm" },
	-- Funny: raw SoundKit ids and sound files (same note as the epic raw group above).
	{ id = "KIT_416", kitId = 416, label = "sound.murloc" },
	{ id = "FILE_555997", file = 555997, label = "sound.murloc2" },
	{ id = "KIT_573", kitId = 573, label = "sound.sheep" },
	{ id = "KIT_6005", kitId = 6005, label = "sound.goblin" },
	{ id = "KIT_6197", kitId = 6197, label = "sound.peon" },
	{ id = "FILE_558136", file = 558136, label = "sound.peonYes" },
	{ id = "FILE_558132", file = 558132, label = "sound.peonJobDone" },
	{ id = "FILE_553311", file = 553311, label = "sound.kobold" },
	{ id = "FILE_1778483", file = 1778483, label = "sound.pig" },
	{ id = "FILE_1832290", file = 1832290, label = "sound.piglet" },
	{ id = "FILE_568873", file = 568873, label = "sound.polymorphPig" },
	{ id = "FILE_569323", file = 569323, label = "sound.polymorphChicken" },
	{ id = "FILE_546069", file = 546069, label = "sound.chicken" },
	{ id = "FILE_545701", file = 545701, label = "sound.bushChicken" },
}

local byId = {}
for i = 1, #Sounds.CATALOG do
	byId[Sounds.CATALOG[i].id] = Sounds.CATALOG[i]
end

-- Saved preference values already reported as a fallback this session (a value is logged once, not on every read).
local fallbackLogged = {}

--- The id of a SOUNDKIT name in this client, or nil when the client has no such entry (or the table is not loaded).
---@param name string
---@return number|nil id
function Sounds.Resolve(name)
	local kit = _G.SOUNDKIT
	if type(name) ~= "string" or type(kit) ~= "table" then
		return nil
	end
	local id = kit[name]
	if type(id) == "number" and id > 0 then
		return id
	end
	return nil
end

-- The kind of a catalog entry, for the logs: a SOUNDKIT name, a raw SoundKit id or a sound file.
local function KindOf(entry)
	if entry.kit then
		return "soundkit"
	end
	if entry.kitId then
		return "kit"
	end
	return "file"
end

-- True when the entry can play in this client: a SOUNDKIT name needs its id in the client, raw ids and files always can.
local function Playable(entry)
	if entry.kit then
		return Sounds.Resolve(entry.kit) ~= nil
	end
	return true
end

--- The catalog entry of an id, or nil when the id is not in the catalog.
---@param id any
---@return table|nil entry
function Sounds.Find(id)
	if type(id) ~= "string" then
		return nil
	end
	return byId[id]
end

--- True when the id is in the catalog and this client can play it: the only ids Sounds.Play plays.
---@param id any
---@return boolean
function Sounds.Known(id)
	local entry = Sounds.Find(id)
	return entry ~= nil and Playable(entry)
end

--- The translated label of a catalog id, in the client language. An id outside the catalog reads as the default's label.
---@param id any
---@return string
function Sounds.Label(id)
	local entry = Sounds.Find(id) or byId[Sounds.DEFAULT]
	return Agio.Strings.T(STRINGS, entry.label)
end

--- The catalog entries this client can play, in picker order: { id, label }.
---@return { id: string, label: string }[]
function Sounds.Entries()
	local out = {}
	for i = 1, #Sounds.CATALOG do
		local entry = Sounds.CATALOG[i]
		if Playable(entry) then
			out[#out + 1] = { id = entry.id, label = Sounds.Label(entry.id) }
		end
	end
	return out
end

--- The id to use for a saved preference value: the value itself when this client can play it, otherwise the default. A value
--- that falls back is logged at info once per session.
---@param id any the saved value
---@return string
function Sounds.OrDefault(id)
	if Sounds.Known(id) then
		return id
	end
	local key = tostring(id)
	if not fallbackLogged[key] then
		fallbackLogged[key] = true
		Agio.Log("info", LOG, "sound.fallback", "Saved sound is not playable here; the default sound is used", {
			sound = key,
			inCatalog = Sounds.Find(id) ~= nil,
			fallback = Sounds.DEFAULT,
		})
	end
	return Sounds.DEFAULT
end

--- Plays a catalog entry once on the Master channel. Returns true when the client accepted the call. An id that is not in the
--- catalog, or a SOUNDKIT name the client lacks, is logged and not played.
---@param id string
---@return boolean played
function Sounds.Play(id)
	local entry = Sounds.Find(id)
	if not entry then
		Agio.Log("warn", LOG, "sound.unknown", "Sound is not in the catalog", { sound = tostring(id) })
		return false
	end
	local kind = KindOf(entry)
	local ctx = { sound = id, kind = kind, channel = CHANNEL }
	if not Playable(entry) then
		Agio.Log("warn", LOG, "sound.unavailable", "The client has no SOUNDKIT entry for this sound", ctx)
		return false
	end
	local fnName = entry.file and "PlaySoundFile" or "PlaySound"
	local fn = _G[fnName]
	if type(fn) ~= "function" then
		Agio.Log("error", LOG, "sound.unavailable", "The client has no sound playback function", {
			sound = id,
			kind = kind,
			channel = CHANNEL,
			fn = fnName,
		})
		return false
	end
	local value = entry.file or entry.kitId or Sounds.Resolve(entry.kit)
	local ok, answer = Agio.SafeCall("sound", "sound.play", fn, value, CHANNEL)
	if not ok then
		return false
	end
	-- The client's own answer is its first result when it is a boolean (PlaySound and PlaySoundFile return willPlay, the
	-- handle after it); the pcall status alone says only that the call did not raise.
	local played = true
	if type(answer) == "boolean" then
		played = answer
	end
	if played then
		Agio.Log("debug", LOG, "sound.played", "Sound played", ctx)
	else
		Agio.Log("warn", LOG, "sound.refused", "The client did not play the sound", ctx)
	end
	return played
end

--- Offline tests: forgets which fallbacks were already logged.
function Sounds.ResetForTests()
	fallbackLogged = {}
end

return Sounds
