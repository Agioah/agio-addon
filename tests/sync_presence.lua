-- Agio Sync presence (Agio/Core/Sync.lua): one decision, the 4-day limit, the reasons, the change event and the reads of
-- the status details. The clock is fixed (WithClock) so the limits are exact.
return function(Test, AssertEq, AssertTrue)

local Agio = _G.Agio
local Sync = Agio.Sync
local DAY = 86400
local NOW = 1796178000
local EVENT = "SYNC_STATE_CHANGED"

-- Every SYNC_STATE_CHANGED of the running test, in order (the listener stays for the whole run; each test resets it).
local events = {}
Agio.Events.On(EVENT, function(payload)
	events[#events + 1] = payload
end)

-- Runs fn with _G.time fixed at `now`, and restores the client clock even when fn fails.
local function WithClock(now, fn)
	local realTime = _G.time
	_G.time = function()
		return now
	end
	local ok, err = pcall(fn)
	_G.time = realTime
	if not ok then
		error(err, 0)
	end
end

-- Sets the status (nil for no status file) and, when asked, an active pricebook; forgets the baseline of the presence.
local function WithStatus(status, withPricebook, fn)
	_G.TestAddonNs.PricebookClientStatus = status
	if withPricebook then
		_G.TestPricebook.Set(_G.TestAddonNs, { [990001] = { salesPerDay = 12 } })
	else
		_G.TestPricebook.Clear(_G.TestAddonNs)
	end
	events = {}
	Sync.ResetForTests()
	fn()
end

local function AgeOf(state)
	return state.ageSeconds
end

Test("Sync presence: a sync one day old is present, with its age", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - DAY }, true, function()
			local st = Sync.State()
			AssertEq(st.present, true, "one day old is present")
			AssertEq(st.reason, "fresh", "the reason is fresh")
			AssertEq(AgeOf(st), DAY, "the age is one day in seconds")
			AssertEq(st.lastSyncAt, NOW - DAY, "the last sync time is the status's")
			AssertEq(Sync.IsPresent(), true, "IsPresent agrees with State")
		end)
	end)
end)

Test("Sync presence: 3.9 days old is present", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 3.9 * DAY }, true, function()
			AssertEq(Sync.IsPresent(), true, "3.9 days old is present")
		end)
	end)
end)

Test("Sync presence: exactly 4 days old is still present (the limit is at most 4 days)", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 4 * DAY }, true, function()
			AssertEq(Sync.IsPresent(), true, "4 days old is present")
		end)
	end)
end)

Test("Sync presence: 4.1 days old is not present, reason stale", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 4.1 * DAY }, true, function()
			local st = Sync.State()
			AssertEq(st.present, false, "4.1 days old is not present")
			AssertEq(st.reason, "stale", "the reason is stale")
			AssertEq(Sync.IsPresent(), false, "IsPresent agrees with State")
		end)
	end)
end)

Test("Sync presence: a running app with a sync older than 4 days is not present (stale wins over running)", function()
	WithClock(NOW, function()
		WithStatus({ state = "running", last_sync_unix = NOW - 5 * DAY }, true, function()
			AssertEq(Sync.State().reason, "stale", "running does not keep a stale sync present")
		end)
	end)
end)

Test("Sync presence: no status file is not present, reason no_status", function()
	WithClock(NOW, function()
		WithStatus(nil, true, function()
			local st = Sync.State()
			AssertEq(st.present, false, "no status is not present")
			AssertEq(st.reason, "no_status", "the reason is no_status")
			AssertEq(st.state, nil, "no state text without a status")
			AssertEq(st.running, false, "not running without a status")
		end)
	end)
end)

Test("Sync presence: an error state is not present even with a fresh sync, reason error", function()
	WithClock(NOW, function()
		WithStatus({ state = "error", last_sync_unix = NOW - 60 }, true, function()
			local st = Sync.State()
			AssertEq(st.present, false, "an error state is not present")
			AssertEq(st.reason, "error", "the reason is error")
			AssertEq(st.state, "error", "the state text is kept for the details")
		end)
	end)
end)

Test("Sync presence: a status without a sync time (the app before its first sync) is not present, reason no_data", function()
	WithClock(NOW, function()
		WithStatus({ state = "running", last_sync_unix = 0 }, true, function()
			local st = Sync.State()
			AssertEq(st.present, false, "running without a sync time is not present")
			AssertEq(st.reason, "no_data", "the reason is no_data")
			AssertEq(st.lastSyncAt, nil, "no last sync time")
			AssertEq(st.running, true, "the state text is still running")
		end)
	end)
end)

Test("Sync presence: a fresh sync with no active pricebook is present only while running", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 60 }, false, function()
			local st = Sync.State()
			AssertEq(st.present, false, "stopped with no pricebook is not present")
			AssertEq(st.reason, "no_data", "the reason is no_data")
		end)
		WithStatus({ state = "running", last_sync_unix = NOW - 60 }, false, function()
			AssertEq(Sync.State().present, true, "running with a fresh sync is present (as before)")
		end)
	end)
end)

Test("Sync presence: no clock is not present, reason no_clock", function()
	WithClock(0, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 60 }, true, function()
			local st = Sync.State()
			AssertEq(st.present, false, "without a clock the age is unknown: not present")
			AssertEq(st.reason, "no_clock", "the reason is no_clock")
			AssertEq(st.ageSeconds, nil, "no age without a clock")
		end)
	end)
end)

Test("Sync presence: the presence flips present to not present once, with reason stale, and then stays quiet", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 3 * DAY }, true, function()
			Sync.Evaluate()
			AssertEq(#events, 0, "the first evaluation (the login) fires nothing")
			-- Four days and a bit later, with no new sync: the app is no longer present.
			_G.TestAddonNs.PricebookClientStatus = { state = "stopped", last_sync_unix = NOW - 3 * DAY }
			WithClock(NOW + 1.5 * DAY, function()
				Sync.Evaluate()
				AssertEq(#events, 1, "exactly one event on the flip")
				AssertEq(events[1].present, false, "the payload says not present")
				AssertEq(events[1].reason, "stale", "the payload says stale")
				Sync.Evaluate()
				AssertEq(#events, 1, "no second event while the presence stays false")
			end)
		end)
	end)
end)

Test("Sync presence: a flip back to present fires once, with reason fresh", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 5 * DAY }, true, function()
			Sync.Evaluate()
			_G.TestAddonNs.PricebookClientStatus = { state = "stopped", last_sync_unix = NOW - 60 }
			Sync.Evaluate()
			AssertEq(#events, 1, "one event for the flip to present")
			AssertEq(events[1].present, true, "the payload says present")
			AssertEq(events[1].reason, "fresh", "the payload says fresh")
		end)
	end)
end)

Test("Sync presence: no flip, no event (a steady presence and a change of reason alone)", function()
	WithClock(NOW, function()
		WithStatus({ state = "stopped", last_sync_unix = NOW - 60 }, true, function()
			Sync.Evaluate()
			Sync.Evaluate()
			AssertEq(#events, 0, "a steady present state fires nothing")
			-- Not present before and after: the reason changes from no_data to error, which is not a flip.
			WithStatus({ state = "stopped", last_sync_unix = NOW - 60 }, false, function()
				Sync.Evaluate()
				_G.TestAddonNs.PricebookClientStatus = { state = "error", last_sync_unix = NOW - 60 }
				Sync.Evaluate()
				AssertEq(#events, 0, "a change of reason without a change of presence fires nothing")
			end)
		end)
	end)
end)

Test("Sync presence: the first evaluation of a not present app fires nothing", function()
	WithClock(NOW, function()
		WithStatus(nil, true, function()
			local st = Sync.Evaluate()
			AssertEq(st.present, false, "no status is not present")
			AssertEq(#events, 0, "the baseline is not an event")
		end)
	end)
end)

Test("Sync presence: the availability reads the running flag and the last sync from Agio.Sync", function()
	WithClock(NOW, function()
		WithStatus({ state = "running", last_sync_unix = NOW - 60 }, true, function()
			local av = Agio.PriceEngine.GetHousesAvailability()
			AssertEq(av.syncRunning, true, "syncRunning is the running state")
			AssertEq(av.lastSyncAt, NOW - 60, "lastSyncAt is the status's last sync")
			AssertEq(av.connected, true, "the own house is answered from the active pricebook, so a synced app is connected")
		end)
		WithStatus({ state = "error", last_sync_unix = NOW - 60 }, true, function()
			AssertEq(Agio.PriceEngine.GetHousesAvailability().syncRunning, false, "an error state is not running")
		end)
	end)
end)


Test("Sync presence: while present, one timer fires at the next 4-day boundary and the presence flips then", function()
	local timers = {}
	local realTimer = _G.C_Timer
	_G.C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end }
	local ok, err = pcall(function()
		WithClock(NOW, function()
			WithStatus({ state = "stopped", last_sync_unix = NOW - DAY }, true, function()
				Sync.Evaluate()
				AssertEq(#timers, 1, "one boundary timer while present")
				AssertEq(timers[1].delay, 3 * DAY + 1, "it fires 4 days after the sync, plus one second")
				Sync.Evaluate()
				AssertEq(#timers, 1, "a repeat evaluation adds no timer for the same boundary")
				AssertEq(#events, 0, "the presence is steady until the boundary")
				WithClock(NOW + 3 * DAY + 1, function()
					timers[1].fn()
				end)
				AssertEq(#events, 1, "the boundary check flips the presence on time, not at the next tick")
				AssertEq(events[1].present, false, "the flip is to not present")
				AssertEq(events[1].reason, "stale", "with reason stale")
			end)
		end)
		WithClock(NOW, function()
			WithStatus({ state = "error", last_sync_unix = NOW - DAY }, true, function()
				-- Other listeners of the flip above may set timers of their own: only the boundary timers of this block count.
				timers = {}
				Sync.Evaluate()
				AssertEq(#timers, 0, "no boundary timer while the app is not present")
			end)
		end)
	end)
	_G.C_Timer = realTimer
	if not ok then
		error(err, 0)
	end
end)

Test("Sync.NotifyMissing: one short toast, never a dialog", function()
	local savedNotify, savedShow = Agio.Kit.Notify, Agio.Theme.Dialog.Show
	local toasts, dialogs = {}, 0
	Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
	Agio.Theme.Dialog.Show = function() dialogs = dialogs + 1 end
	local ok, err = pcall(Sync.NotifyMissing, "bis_leveling")
	Agio.Kit.Notify, Agio.Theme.Dialog.Show = savedNotify, savedShow
	if not ok then error(err, 0) end
	AssertEq(#toasts, 1, "one toast")
	AssertEq(toasts[1].text, Agio.Strings.T("sync", "missing_notice"), "with the notice text")
	AssertEq(toasts[1].kind, "warn", "as a warning")
	AssertEq(dialogs, 0, "and no dialog")
end)

-- The notices are one or two short lines: a text that grows past the cap is written shorter, or it is not a notice.
Test("Notices: every toast text of the auction house, the mail and the scans is short in Spanish and English", function()
	local CAP = 64
	local function Check(namespace, key, name)
		local entry = Agio.Strings.Entry(namespace, key)
		for _, lang in ipairs({ "es", "en" }) do
			local text = Agio.Kit.StripRichText(entry[lang])
			local _, continuation = text:gsub("[\128-\191]", "")
			AssertTrue(#text - continuation <= CAP, name .. "." .. key .. " (" .. lang .. ") is too long: " .. text)
		end
	end
	local checked = 0
	for _, key in ipairs(Agio.Strings.Keys("ahnotice")) do
		Check("ahnotice", key, "ahnotice")
		checked = checked + 1
	end
	AssertTrue(checked > 20, "the refusal texts were read")
	Check("sync", "missing_notice", "sync")
	for _, key in ipairs({ "ask_market_title", "ask_ceiling_title", "ask_wallet_title", "bar_market", "bar_ceiling", "toast_partial",
		"toast_partial_stacks", "toast_partial_stacks_rem", "toast_stack_unknown", "confirm_unavailable", "confirm_busy" }) do
		for _, lang in ipairs({ "es", "en" }) do
			local text = Agio.Kit.StripRichText(Agio.MODULES.BuyValidation.TEXT[key][lang])
			local _, continuation = text:gsub("[\128-\191]", "")
			AssertTrue(#text - continuation <= CAP, key .. " (" .. lang .. ") is too long: " .. text)
		end
	end
end)
end
