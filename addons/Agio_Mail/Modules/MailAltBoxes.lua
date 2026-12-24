-- Alt mailboxes about to expire (MailAltBoxes): the last inbox Agio saw when each alt opened its mailbox, so the
-- Buzón aside can list the account's other characters with mail expiring in the next 7 days.
-- Pure helpers work on plain summaries; the store is Agio.db.mailAltBoxes (SavedVariables, current shape only).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Boxes = {}
Agio.MODULES.MailAltBoxes = Boxes

Boxes.EXPIRE_DAYS = 7
Boxes.DAY_SEC = 86400

local clockOverride = nil

local function Now()
	if type(clockOverride) == "function" then
		return tonumber(clockOverride()) or 0
	end
	return tonumber(Agio.Client and Agio.Client.Time and Agio.Client.Time()) or 0
end
Boxes.Now = Now

--- Test hook: forces the clock (nil restores the client's `time`).
---@param fn (fun(): number)|nil
function Boxes.SetClockForTests(fn)
	clockOverride = type(fn) == "function" and fn or nil
end

function Boxes.ResetForTests()
	clockOverride = nil
end

local function Fold(text)
	if Agio.ItemMatch and Agio.ItemMatch.Normalize then
		return Agio.ItemMatch.Normalize(tostring(text or ""))
	end
	if Agio.MODULES.MailRecipients and Agio.MODULES.MailRecipients.Fold then
		return Agio.MODULES.MailRecipients.Fold(text)
	end
	return tostring(text or ""):lower()
end

local function EnsureStore()
	local db = Agio.Config.Store()
	if type(db.mailAltBoxes) ~= "table" then
		db.mailAltBoxes = {}
	end
	return db.mailAltBoxes
end

--- Pure snapshot of one inbox summary at `now`: the letter count and the soonest-expiring letter.
---@param summary table|nil MailFSM.GetSummary result
---@param now number|nil unix seconds
---@return table|nil { letters = n, next = { subject, tag, gold, cod, hasItem, expiresAt } } or nil when the inbox is empty
function Boxes.SnapshotOf(summary, now)
	local items = type(summary) == "table" and type(summary.items) == "table" and summary.items or nil
	if not items or #items == 0 then
		return nil
	end
	local t = tonumber(now) or Now()
	local letters = 0
	local nextMail = nil
	for i = 1, #items do
		local m = items[i]
		if type(m) == "table" then
			letters = letters + 1
			local days = tonumber(m.daysLeft)
			if days and days > 0 then
				local expiresAt = t + days * Boxes.DAY_SEC
				if not nextMail or expiresAt < nextMail.expiresAt then
					nextMail = {
						subject = type(m.subject) == "string" and m.subject or "",
						tag = m.isSale and "AH" or (m.isAh and "Sub" or ""),
						gold = math.max(0, math.floor(tonumber(m.money) or 0)),
						cod = math.max(0, math.floor(tonumber(m.cod) or 0)),
						hasItem = math.max(0, math.floor(tonumber(m.hasItem) or 0)),
						expiresAt = expiresAt,
					}
				end
			end
		end
	end
	return { letters = letters, next = nextMail }
end

local function SameSnapshot(old, snap, name, realm, class)
	if type(old) ~= "table" or old.name ~= name or old.realm ~= realm or old.cls ~= class then
		return false
	end
	if old.letters ~= snap.letters or type(old.next) ~= "table" or type(snap.next) ~= "table" then
		return false
	end
	local a, b = old.next, snap.next
	return a.subject == b.subject and a.tag == b.tag and a.gold == b.gold and a.cod == b.cod
		and a.hasItem == b.hasItem and a.expiresAt == b.expiresAt
end

--- Records the current inbox snapshot of one character when it changed. An empty inbox (or one with no mail left)
--- removes the character's saved snapshot. Returns true when the store changed.
---@param character table|nil { name, realm, class } of the character whose mailbox is open
---@param summary table|nil MailFSM.GetSummary result
---@param now number|nil
---@return boolean changed
function Boxes.RecordCurrent(character, summary, now)
	if type(character) ~= "table" or type(character.name) ~= "string" or character.name == "" then
		return false
	end
	local store = EnsureStore()
	local key = Fold(character.name)
	local snap = Boxes.SnapshotOf(summary, now)
	if not snap or not snap.next then
		if store[key] ~= nil then
			store[key] = nil
			return true
		end
		return false
	end
	local name = character.name
	local realm = type(character.realm) == "string" and character.realm or nil
	local class = type(character.class) == "string" and character.class or nil
	if SameSnapshot(store[key], snap, name, realm, class) then
		return false
	end
	store[key] = {
		name = name,
		realm = realm,
		cls = class,
		letters = snap.letters,
		next = snap.next,
		updatedAt = tonumber(now) or Now(),
	}
	return true
end

--- Saved snapshot of one character (nil when none).
---@param name string
---@return table|nil
function Boxes.Get(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return EnsureStore()[Fold(name)]
end

--- Snapshots with mail expiring within the next 7 days, soonest first, excluding the current character.
---@param now number|nil
---@param me table|nil { name } current character
---@return table[] { alt, class, realm, letters, remainingSec, days, next }
function Boxes.GetExpiring(now, me)
	local t = tonumber(now) or Now()
	local store = EnsureStore()
	local meKey = type(me) == "table" and type(me.name) == "string" and Fold(me.name) or nil
	local out = {}
	for key, entry in pairs(store) do
		if type(entry) == "table" and type(entry.name) == "string" and type(entry.next) == "table" and key ~= meKey then
			local expiresAt = tonumber(entry.next.expiresAt)
			if expiresAt then
				local remaining = expiresAt - t
				if remaining > 0 then
					local days = remaining / Boxes.DAY_SEC
					if days <= Boxes.EXPIRE_DAYS then
						out[#out + 1] = {
							alt = entry.name,
							class = entry.cls,
							realm = entry.realm,
							letters = math.max(0, math.floor(tonumber(entry.letters) or 0)),
							remainingSec = remaining,
							days = days,
							next = entry.next,
						}
					end
				end
			end
		end
	end
	table.sort(out, function(a, b)
		if a.remainingSec == b.remainingSec then
			return a.alt < b.alt
		end
		return a.remainingSec < b.remainingSec
	end)
	return out
end

--- Parts of the time-left label: { unit = "hours" | "days", n }.
---@param remainingSec number
---@return table
function Boxes.LeftParts(remainingSec)
	local sec = math.max(0, tonumber(remainingSec) or 0)
	if sec < Boxes.DAY_SEC then
		local hours = math.max(1, math.floor(sec / 3600 + 0.5))
		return { unit = "hours", n = hours }
	end
	local days = math.max(1, math.floor(sec / Boxes.DAY_SEC + 0.5))
	return { unit = "days", n = days }
end

--- Drops snapshots whose soonest letter already expired or that hold no letter.
---@param now number|nil
---@return number removed
function Boxes.PruneAll(now)
	local store = EnsureStore()
	local t = tonumber(now) or Now()
	local removed = 0
	for key, entry in pairs(store) do
		local expiresAt = type(entry) == "table" and type(entry.next) == "table" and tonumber(entry.next.expiresAt) or nil
		if not expiresAt or expiresAt <= t or (tonumber(entry.letters) or 0) <= 0 then
			store[key] = nil
			removed = removed + 1
		end
	end
	return removed
end

local function OnLogin()
	Agio.SafeCall("mail", "altbox.prune", function()
		local removed = Boxes.PruneAll()
		if removed > 0 then
			Agio.Log("info", "mail", "altbox.prune", "Old alt mailbox snapshots dropped", { removed = removed })
		end
	end)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", OnLogin)
end
if Agio.OnReady then
	Agio.OnReady(OnLogin)
end

return Boxes
