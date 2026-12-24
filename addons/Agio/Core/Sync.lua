local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio Sync presence: the one core function that decides whether the Agio Sync desktop app is present.
-- Nothing else checks the pricebook files, the client status or their freshness: modules and core files call
-- Agio.Sync.IsPresent() (a yes or no) or Agio.Sync.State() (the details). The status is read only through the market
-- provider adapter (Agio/Adapters/MarketProviderAdapter.lua), the single reader of the pricebook tables.

local Sync = {}
Agio.Sync = Sync

-- The app is present when its last sync is at most this old (owner decision: 4 days).
Sync.MAX_AGE_SECONDS = 4 * 24 * 3600
-- The presence is checked again at this interval, so it goes from present to not present when the age passes.
Sync.CHECK_INTERVAL_SECONDS = 600

local EVENT = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.SYNC_STATE_CHANGED) or "SYNC_STATE_CHANGED"

-- The presence and the reason at the last evaluation: nil before the first one (the login).
local lastPresent = nil
local lastReason = nil
local tickerStarted = false

local function Adapter()
	return Agio.MarketProvider
end

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

-- A unix time of the status file, or nil when it is missing, not a number, or 0 (the app writes 0 before its first sync).
local function PositiveTime(value)
	local n = tonumber(value)
	if n == nil or n <= 0 then
		return nil
	end
	return n
end

--- The presence decision, from the facts of the status. Order: no status, error state, no sync time, no clock, stale
--- (older than MAX_AGE_SECONDS, also while running), then no pricebook unless the app is running.
---@return boolean present
---@return string reason
local function Decide(hasStatus, state, lastSyncAt, now, pricebook)
	if not hasStatus then
		return false, "no_status"
	end
	if state == "error" then
		return false, "error"
	end
	if lastSyncAt == nil then
		return false, "no_data"
	end
	if now <= 0 then
		return false, "no_clock"
	end
	if now - lastSyncAt > Sync.MAX_AGE_SECONDS then
		return false, "stale"
	end
	if state ~= "running" and not pricebook then
		return false, "no_data"
	end
	return true, "fresh"
end

--- The presence of Agio Sync now, with its facts. Read live on every call; the change event is raised by Evaluate.
--- present: true when the app is present (see Decide). reason: "fresh" | "no_status" | "error" | "no_data" | "no_clock" | "stale".
--- lastSyncAt: unix seconds of the app's last sync, nil when unknown. ageSeconds: seconds since that sync, nil when unknown.
--- state: the client's own state text ("running", "stopped", "error"...), nil without a status. running: state is "running".
---@class AgioSyncPresenceAdapter: AgioMarketProvider
---@field GetClientStatus fun(): table|nil the client's sync status, nil without one (read here only)
---@field HasActivePricebook fun(): boolean true when the client holds an active pricebook (read here only)
---@return { present: boolean, reason: string, lastSyncAt: number|nil, ageSeconds: number|nil, state: string|nil, running: boolean }
function Sync.State()
	local adapter = Adapter()
	---@cast adapter AgioSyncPresenceAdapter
	local status = nil
	if adapter and type(adapter.GetClientStatus) == "function" then
		status = adapter.GetClientStatus()
	end
	local hasStatus = type(status) == "table"
	local state = type(status) == "table" and type(status.state) == "string" and status.state or nil
	local lastSyncAt = type(status) == "table" and PositiveTime(status.last_sync_unix) or nil
	local now = NowSec()
	local pricebook = false
	if hasStatus and adapter and type(adapter.HasActivePricebook) == "function" then
		pricebook = adapter.HasActivePricebook() == true
	end
	local present, reason = Decide(hasStatus, state, lastSyncAt, now, pricebook)
	local ageSeconds = nil
	if lastSyncAt ~= nil and now > 0 then
		ageSeconds = math.max(0, now - lastSyncAt)
	end
	return {
		present = present,
		reason = reason,
		lastSyncAt = lastSyncAt,
		ageSeconds = ageSeconds,
		state = state,
		running = state == "running",
	}
end

--- True when Agio Sync is present now (see State).
---@return boolean
function Sync.IsPresent()
	return Sync.State().present == true
end

--- Registers a gated feature (a window, a row, a category, a page) that must redraw when the presence changes. The feature
--- decides what it shows with Sync.IsPresent() when it draws; this listener only tells it to draw again, and logs the change
--- of the feature with its reason. Events.Emit runs the listener under SafeCall, so an error is logged there.
---@param feature string  the feature's name for the log, such as "house_row" or "bis_leveling"
---@param fn fun(present: boolean, reason: string|nil)
function Sync.OnFeatureChange(feature, fn)
	if type(feature) ~= "string" or feature == "" or type(fn) ~= "function" then
		Agio.Log("warn", "sync", "feature.invalid", "A gated feature needs a name and a handler", { feature = tostring(feature) })
		return
	end
	Agio.Events.On(EVENT, function(payload)
		local present = type(payload) == "table" and payload.present == true
		local reason = type(payload) == "table" and payload.reason or nil
		Agio.Log("info", "sync", present and "feature.on" or "feature.off",
			present and "Agio Sync feature turned on" or "Agio Sync feature turned off",
			{ feature = feature, reason = reason })
		fn(present, reason)
	end)
end

-- The age boundary the presence is scheduled for: the moment after which the last sync is older than MAX_AGE_SECONDS.
-- nil when no boundary check is pending.
local boundaryAt = nil

Sync.SUPPORTED_FORMAT_MIN = 1
Sync.SUPPORTED_FORMAT_MAX = 2
local formatWarned = false

if Agio.Strings and type(Agio.Strings.Register) == "function" then
	Agio.Strings.Register("sync", {
		format_mismatch = {
			en = "Agio Sync output format is not supported by this addon version. Please update Agio.",
			es = "El formato de salida de Agio Sync no es compatible con esta versión del addon. Actualiza Agio.",
		},
		badge_sync = {
			en = "SYNC",
			es = "SYNC",
		},
		missing_popup_title = {
			en = "Agio Sync required",
			es = "Requiere Agio Sync",
		},
		missing_popup_body = {
			en = "This feature needs prices from Agio Sync, which are not available now.",
			es = "Esta función necesita precios de Agio Sync, que ahora no están disponibles.",
		},
		missing_popup_ok = {
			en = "OK",
			es = "Entendido",
		},
	})
end

--- Shows an explanatory popup when a user clicks or runs a Sync-gated feature without Agio Sync data.
--- Uses Agio.Theme.Dialog.Show or Agio.Kit.ShowModal when available, falling back to Agio.Kit.Notify in minimal harnesses.
---@param featureKey string|nil
---@return boolean shown
function Sync.ShowMissingPopup(featureKey)
	local feature = (type(featureKey) == "string" and featureKey ~= "") and featureKey or "unknown"
	Agio.Log("info", "sync", "missing_popup.shown", "Agio Sync missing popup shown", { feature = feature })
	local T = (Agio.Strings and type(Agio.Strings.T) == "function") and Agio.Strings.T or nil
	local title = (T and T("sync", "missing_popup_title")) or "Agio Sync required"
	local body = (T and T("sync", "missing_popup_body"))
		or "This feature needs prices from Agio Sync, which are not available now."
	local okLabel = (T and T("sync", "missing_popup_ok")) or "OK"
	if Agio.Theme and Agio.Theme.Dialog and type(Agio.Theme.Dialog.Show) == "function" then
		Agio.Theme.Dialog.Show({
			title = title,
			body = body,
			ok = okLabel,
			cancel = false,
		})
		return true
	end
	if Agio.Kit and type(Agio.Kit.ShowModal) == "function" then
		Agio.Kit.ShowModal({
			title = title,
			message = body,
			confirmText = okLabel,
			severity = "warn",
		})
		return true
	end
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(body, "warn")
		return true
	end
	return false
end

local function CheckFormatCompat()
	if formatWarned then
		return
	end
	local adapter = Adapter()
	---@cast adapter AgioSyncPresenceAdapter
	local status = (adapter and type(adapter.GetClientStatus) == "function") and adapter.GetClientStatus() or nil
	local fmt = type(status) == "table" and tonumber(status.addon_format) or nil
	if fmt == nil then
		return
	end
	if fmt >= Sync.SUPPORTED_FORMAT_MIN and fmt <= Sync.SUPPORTED_FORMAT_MAX then
		return
	end
	formatWarned = true
	Agio.Log("warn", "sync", "format.mismatch", "Agio Sync output format is not supported by this addon version", {
		addonFormat = fmt,
		min = Sync.SUPPORTED_FORMAT_MIN,
		max = Sync.SUPPORTED_FORMAT_MAX,
	})
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		local msg = (Agio.Strings and type(Agio.Strings.T) == "function")
			and Agio.Strings.T("sync", "format_mismatch")
			or "Agio Sync output format is not supported by this addon version. Please update Agio."
		Agio.Kit.Notify(msg, "warn")
	end
end

-- While the app is present, one timer fires at its next age boundary, so the presence flips (and the listeners update)
-- when the age passes, not only at the next periodic check. One timer per boundary: a repeat evaluation adds none.
local function ScheduleBoundary(st)
	if not st.present or st.lastSyncAt == nil then
		return
	end
	local timer = _G.C_Timer
	if type(timer) ~= "table" or type(timer.After) ~= "function" then
		return
	end
	local at = st.lastSyncAt + Sync.MAX_AGE_SECONDS + 1
	if boundaryAt == at then
		return
	end
	local delay = at - NowSec()
	if delay <= 0 then
		return
	end
	boundaryAt = at
	timer.After(delay, function()
		if boundaryAt == at then
			boundaryAt = nil
		end
		Agio.SafeCall("sync", "boundary", Sync.Evaluate)
	end)
	Agio.Log("debug", "sync", "boundary.scheduled", "Agio Sync age boundary scheduled", { delaySeconds = delay })
end

-- One evaluation: the presence against the last one, and the change event when it flipped.
local function Check()
	CheckFormatCompat()
	local st = Sync.State()
	if lastPresent == nil then
		lastPresent = st.present
		lastReason = st.reason
		Agio.Log("info", "sync", "presence.baseline", "Agio Sync presence at login", {
			present = st.present, reason = st.reason, ageSeconds = st.ageSeconds,
		})
		return st
	end
	if st.present ~= lastPresent then
		lastPresent = st.present
		lastReason = st.reason
		Agio.Log("info", "sync", "presence.changed", "Agio Sync presence changed", {
			present = st.present, reason = st.reason, ageSeconds = st.ageSeconds,
		})
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit(EVENT, { present = st.present, reason = st.reason })
		end
		return st
	end
	if st.reason ~= lastReason then
		lastReason = st.reason
		Agio.Log("info", "sync", "presence.reason", "Agio Sync presence reason changed", {
			present = st.present, reason = st.reason, ageSeconds = st.ageSeconds,
		})
	end
	return st
end

--- Evaluates the presence and reports it. The first evaluation (the login) sets the baseline and fires nothing. A later
--- change of the presence fires SYNC_STATE_CHANGED once with { present, reason }; a change of reason alone is only logged.
--- Also schedules the next age boundary while the app is present (ScheduleBoundary).
---@return table state the presence state, as Sync.State returns it
function Sync.Evaluate()
	local st = Check()
	ScheduleBoundary(st)
	return st
end

--- Starts the periodic check. Called at login (Agio.OnReady), when the pricebook files are loaded: it evaluates once and
--- then every CHECK_INTERVAL_SECONDS while the client timer exists.
function Sync.Start()
	Sync.Evaluate()
	if tickerStarted then
		return
	end
	local timer = _G.C_Timer
	if type(timer) ~= "table" or type(timer.NewTicker) ~= "function" then
		Agio.Log("warn", "sync", "timer.missing", "C_Timer.NewTicker is missing: Agio Sync presence is checked at login only")
		return
	end
	tickerStarted = true
	timer.NewTicker(Sync.CHECK_INTERVAL_SECONDS, function()
		Agio.SafeCall("sync", "tick", Sync.Evaluate)
	end)
	Agio.Log("info", "sync", "timer.started", "Agio Sync presence check started", { intervalSeconds = Sync.CHECK_INTERVAL_SECONDS })
end

--- Offline tests: forget the baseline so the next evaluation is a new login.
function Sync.ResetForTests()
	lastPresent = nil
	lastReason = nil
	boundaryAt = nil
	formatWarned = false
end

if Agio.OnReady then
	Agio.OnReady(Sync.Start)
end
