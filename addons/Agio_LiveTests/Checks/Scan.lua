-- Guided Full Scan checks for Agio_LiveTests.
-- Group "scan": scan-close-waiting, scan-close-arriving.
-- Both use up a 15-minute Full Scan turn, so the runner asks for confirmation before starting.
-- These checks never bypass client rules or send two requests in one turn. A Full Scan starts only from the command; the
-- check then waits for the scan to end (FULL_SCAN_FINISHED) and judges what it saw.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings

-- The stamp has one-second steps: a close this soon after the start cannot tell "from the start" from "from the close".
local COOLDOWN_TOLERANCE_SEC = 1
local MIN_WAIT_SEC = 3
-- After the house closed with no row yet, the scan has to stop within this time.
local CANCEL_GRACE_SEC = 10
local WAITING_LIMIT_SEC = 180
local ARRIVING_LIMIT_SEC = 300

local function HasFn(tbl, key)
	return type(tbl) == "table" and type(tbl[key]) == "function"
end

local function CheckScanAvailable()
	local agio = _G.Agio
	local scanner = agio and agio.AuctionScanner
	if not scanner or not HasFn(scanner, "StartFullScan") or not HasFn(scanner, "GetFullScanStatus") then
		return false, Strings.T("na_version")
	end
	local gate = agio.AH and agio.AH.Gate
	if not gate or not HasFn(gate, "IsAHOpen") then
		return false, Strings.T("na_version")
	end
	return true, nil
end

local function HouseKey()
	local ah = _G.Agio and _G.Agio.AH
	if ah and HasFn(ah, "GetOpenHouseKey") then
		local key = ah.GetOpenHouseKey()
		if key then
			return key
		end
	end
	if ah and HasFn(ah, "PlayerHouseKey") then
		return ah.PlayerHouseKey()
	end
	return nil
end

local function CompleteScanAt(houseKey)
	local latest = _G.Agio and _G.Agio.HouseLatest
	if houseKey and latest and HasFn(latest, "GetFullScanAt") then
		return latest.GetFullScanAt(houseKey)
	end
	return nil
end

local function NowSec()
	if type(_G.time) == "function" then
		local ok, t = pcall(_G.time)
		if ok and type(t) == "number" then
			return t
		end
	end
	return 0
end

local function Result(status, key, numbers, ...)
	return { status = status, reason = Strings.T(key, ...), numbers = numbers or {} }
end

-- What keeps a check from starting its scan: an older version, a closed house (never resumed by itself) or a cooldown.
---@return table|nil result
local function CannotStart(name)
	local avail, reason = CheckScanAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local agio = _G.Agio
	if not agio.AH.Gate.IsAHOpen() then
		return Result("skipped", "open_ah_again", {}, name)
	end
	local status = agio.AuctionScanner.GetFullScanStatus()
	local remaining = type(status) == "table" and tonumber(status.remainingCooldown) or 0
	if remaining > 0 then
		return Result("skipped", "r_cooldown", { remainingCooldown = remaining }, remaining, name)
	end
	return nil
end

local function StartScan()
	local ok, startReason = _G.Agio.AuctionScanner.StartFullScan()
	if not ok then
		return Result("fail", "r_no_start", { startReason = tostring(startReason) }, tostring(startReason))
	end
	return nil
end

---@class LTScanSeen
---@field rows integer
---@field lastAt number|nil
---@field maxGap number
---@field closed { at: number, state: string, quiet: number }|nil

-- What the player did and the client sent while the check waits: the house closing and the parts of the list.
---@return LTScanSeen
local function NewSeen()
	return { rows = 0, lastAt = nil, maxGap = 0, closed = nil }
end

local function Watch(seen, event)
	local now = type(_G.GetTime) == "function" and _G.GetTime() or 0
	if event == "REPLICATE_ITEM_LIST_UPDATE" then
		if not seen.closed then
			seen.rows = seen.rows + 1
			if seen.lastAt then
				seen.maxGap = math.max(seen.maxGap, now - seen.lastAt)
			end
			seen.lastAt = now
		end
	elseif event == "AUCTION_HOUSE_CLOSED" and not seen.closed then
		local status = _G.Agio.AuctionScanner.GetFullScanStatus()
		seen.closed = {
			at = now,
			state = type(status) == "table" and tostring(status.state or "") or "",
			quiet = seen.lastAt and (now - seen.lastAt) or 0,
		}
	end
end

local function OwnScan(payload)
	return type(payload) == "table" and (payload.source == nil or payload.source == "own")
end

local function Wait(limitSec, onEvent, onTick, onTimeout)
	return {
		limitSec = limitSec,
		events = { "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE" },
		onEvent = onEvent,
		onTick = onTick,
		onTimeout = onTimeout,
	}
end

local function RunScanCloseWaiting(_ctx)
	local blocked = CannotStart("scan-close-waiting")
	if blocked then
		return blocked
	end
	local scanner = _G.Agio.AuctionScanner
	local startSec = NowSec()
	local failed = StartScan()
	if failed then
		return failed
	end
	local seen = NewSeen()

	local function Judge(payload)
		local outcome = tostring(payload.outcome)
		local items = tonumber(payload.items) or 0
		local numbers = { startSec = startSec, outcome = outcome, items = items }
		if outcome == "done" and seen.closed and seen.closed.state == "waiting" and seen.rows == 0 then
			return Result("fail", "r_scan_went_on", numbers)
		end
		if outcome ~= "cancelled" or items > 0 then
			return Result("skipped", "r_list_first", numbers)
		end
		local elapsed = NowSec() - startSec
		local status = scanner.GetFullScanStatus()
		local remaining = type(status) == "table" and tonumber(status.remainingCooldown) or 0
		local expected = (tonumber(scanner.COOLDOWN_SEC) or 900) - elapsed
		numbers.elapsedSec = elapsed
		numbers.remainingCooldown = remaining
		numbers.expectedCooldown = expected
		if elapsed < MIN_WAIT_SEC then
			return Result("skipped", "r_closed_too_fast", numbers)
		end
		if remaining <= 0 or math.abs(expected - remaining) > COOLDOWN_TOLERANCE_SEC then
			return Result("fail", "r_cooldown_wrong", numbers, remaining, expected)
		end
		return Result("pass", "r_cooldown_ok", numbers, remaining)
	end

	return {
		status = "open",
		reason = Strings.T("close_now"),
		numbers = {},
		wait = Wait(WAITING_LIMIT_SEC, function(event, payload)
			if event == "FULL_SCAN_FINISHED" then
				if OwnScan(payload) then
					return Judge(payload)
				end
				return nil
			end
			Watch(seen, event)
			return nil
		end, function()
			local closed = seen.closed
			if closed and closed.state == "waiting" and seen.rows == 0 and type(_G.GetTime) == "function"
				and _G.GetTime() - closed.at >= CANCEL_GRACE_SEC
			then
				return Result("fail", "r_scan_went_on", {})
			end
			return nil
		end, function()
			if seen.closed then
				return Result("fail", "r_no_end", {}, WAITING_LIMIT_SEC)
			end
			return Result("skipped", "r_not_closed", {}, WAITING_LIMIT_SEC)
		end),
	}
end

local function RunScanCloseArriving(_ctx)
	local blocked = CannotStart("scan-close-arriving")
	if blocked then
		return blocked
	end
	local houseKey = HouseKey()
	local prevAt = CompleteScanAt(houseKey)
	local failed = StartScan()
	if failed then
		return failed
	end
	local seen = NewSeen()

	local function Judge(payload)
		local outcome = tostring(payload.outcome)
		local items = tonumber(payload.items) or 0
		local afterAt = CompleteScanAt(houseKey)
		local numbers = {
			outcome = outcome,
			items = items,
			listEvents = seen.rows,
			prevCompleteAt = prevAt or 0,
			afterCompleteAt = afterAt or 0,
		}
		if outcome == "cancelled" and items > 0 then
			if afterAt ~= prevAt then
				return Result("fail", "r_date_changed", numbers)
			end
			return Result("pass", "r_partial_ok", numbers)
		end
		if outcome == "cancelled" then
			return Result("skipped", "r_no_rows", numbers)
		end
		if outcome ~= "done" then
			return Result("skipped", "r_scan_ended", numbers, outcome)
		end
		local closed = seen.closed
		if not closed then
			return Result("skipped", "r_not_closed_in_time", numbers)
		end
		-- The scanner keeps a list complete only when it had gone quiet; closing on the first part must leave it partial.
		if closed.state == "waiting" and (seen.rows < 2 or closed.quiet < seen.maxGap) then
			return Result("fail", "r_marked_complete", numbers)
		end
		return Result("skipped", "r_list_complete", numbers)
	end

	return {
		status = "open",
		reason = Strings.T("close_on_rows"),
		numbers = {},
		wait = Wait(ARRIVING_LIMIT_SEC, function(event, payload)
			if event == "FULL_SCAN_FINISHED" then
				if OwnScan(payload) then
					return Judge(payload)
				end
				return nil
			end
			Watch(seen, event)
			return nil
		end, nil, function()
			if seen.closed then
				return Result("fail", "r_no_end", {}, ARRIVING_LIMIT_SEC)
			end
			return Result("skipped", "r_not_closed", {}, ARRIVING_LIMIT_SEC)
		end),
	}
end

LT.Registry.RegisterGroup({
	name = "scan",
	revision = 2,
	descKey = "desc_group_scan",
	members = { "scan-close-waiting", "scan-close-arriving", "browse-speed" },
})

LT.Registry.RegisterCheck({
	name = "scan-close-waiting",
	revision = 1,
	digest = "scan-close-waiting-v1:close-before-list-cooldown-from-start",
	group = "scan",
	descKey = "desc_scan_waiting",
	needsScanTurn = true,
	usesDBCopy = false,
	needsAHOpen = true,
	run = RunScanCloseWaiting,
})

LT.Registry.RegisterCheck({
	name = "scan-close-arriving",
	revision = 1,
	digest = "scan-close-arriving-v1:close-on-rows-not-complete-keep-date",
	group = "scan",
	descKey = "desc_scan_arriving",
	needsScanTurn = true,
	usesDBCopy = false,
	needsAHOpen = true,
	run = RunScanCloseArriving,
})
