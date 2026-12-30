-- Guided Full Scan checks for Agio_LiveTests.
-- Group "scan": scan-close-waiting, scan-close-arriving.
-- Both use up a 15-minute Full Scan turn, so the runner asks for confirmation before starting.
-- These checks never bypass client rules or send two requests in one turn.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings

local COOLDOWN_TOLERANCE_SEC = 10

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

local function GetPreviousCompleteScanAt()
	local agio = _G.Agio
	if agio and agio.HouseLatest and HasFn(agio.HouseLatest, "GetFullScanAt") then
		local houseKey = nil
		if agio.AH and HasFn(agio.AH, "GetOpenHouseKey") then
			local okHk, hk = pcall(agio.AH.GetOpenHouseKey)
			if okHk and hk then
				houseKey = hk
			end
		end
		if not houseKey and agio.AH and HasFn(agio.AH, "PlayerHouseKey") then
			local okHk, hk = pcall(agio.AH.PlayerHouseKey)
			if okHk and hk then
				houseKey = hk
			end
		end
		if houseKey then
			local ok, ts = pcall(agio.HouseLatest.GetFullScanAt, houseKey)
			if ok and type(ts) == "number" then
				return ts
			end
		end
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

local function RunScanCloseWaiting(ctx)
	local avail, reason = CheckScanAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local agio = _G.Agio
	local scanner = agio.AuctionScanner
	local gate = agio.AH.Gate

	if not gate.IsAHOpen() then
		return {
			status = "waiting_ah",
			reason = Strings.T("open_ah_wait", "scan-close-waiting"),
			numbers = {},
		}
	end

	local startSec = NowSec()
	local ok, startReason = scanner.StartFullScan()
	if not ok then
		return {
			status = "fail",
			reason = "Full Scan could not start: " .. tostring(startReason),
			numbers = { startReason = tostring(startReason) },
		}
	end

	if ctx and type(ctx.onBeforeClose) == "function" then
		ctx.onBeforeClose()
	end
	-- Wait/close hook: offline tests pass ctx.closeAH; in-game the check waits for the player to close AH.
	if ctx and type(ctx.closeAH) == "function" then
		ctx.closeAH()
	else
		return {
			status = "pending",
			reason = "Close the Auction House now (before the list arrives)",
			numbers = { startSec = startSec },
		}
	end

	local status = scanner.GetFullScanStatus()
	local expectedCooldown = tonumber(scanner.COOLDOWN_SEC) or 900
	local remaining = type(status) == "table" and tonumber(status.remainingCooldown) or 0
	local diff = math.abs(expectedCooldown - remaining)
	local countsFromStart = remaining > 0 and diff <= COOLDOWN_TOLERANCE_SEC

	local numbers = {
		startSec = startSec,
		remainingCooldown = remaining,
		expectedCooldown = expectedCooldown,
		diffSec = diff,
		state = type(status) == "table" and tostring(status.state or "") or "",
	}
	if not countsFromStart then
		return {
			status = "fail",
			reason = string.format("Cooldown mismatch: remaining=%ds expected~%ds", remaining, expectedCooldown),
			numbers = numbers,
		}
	end
	return {
		status = "pass",
		reason = string.format("Cooldown counts from start (%ds left)", remaining),
		numbers = numbers,
	}
end

local function RunScanCloseArriving(ctx)
	local avail, reason = CheckScanAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local agio = _G.Agio
	local scanner = agio.AuctionScanner
	local gate = agio.AH.Gate

	local initialStatus = scanner.GetFullScanStatus()
	local remCooldown = type(initialStatus) == "table" and tonumber(initialStatus.remainingCooldown) or 0
	if remCooldown > 0 and not (ctx and ctx.ignoreCooldown) then
		LT.Store.SetPending("scan-close-arriving", {
			resumeAfterSec = NowSec() + remCooldown,
		})
		return {
			status = "skipped",
			reason = Strings.T("open_ah_resume", "scan-close-arriving") .. " (" .. tostring(remCooldown) .. "s)",
			numbers = { remainingCooldown = remCooldown },
		}
	end

	if not gate.IsAHOpen() then
		return {
			status = "waiting_ah",
			reason = Strings.T("open_ah_wait", "scan-close-arriving"),
			numbers = {},
		}
	end

	local prevCompleteAt = GetPreviousCompleteScanAt()
	local ok, startReason = scanner.StartFullScan()
	if not ok then
		return {
			status = "fail",
			reason = "Full Scan could not start: " .. tostring(startReason),
			numbers = { startReason = tostring(startReason) },
		}
	end

	if ctx and type(ctx.simulateFirstRowsAndClose) == "function" then
		ctx.simulateFirstRowsAndClose()
	else
		return {
			status = "pending",
			reason = "Close the Auction House when the first rows arrive",
			numbers = { prevCompleteAt = prevCompleteAt or 0 },
		}
	end

	local afterCompleteAt = GetPreviousCompleteScanAt()
	local finishedOutcome = ctx and ctx.lastOutcome or nil
	local markedComplete = (finishedOutcome == "done")
	local dateChanged = (prevCompleteAt ~= nil and afterCompleteAt ~= prevCompleteAt)
	local numbers = {
		prevCompleteAt = prevCompleteAt or 0,
		afterCompleteAt = afterCompleteAt or 0,
		markedComplete = markedComplete,
		dateChanged = dateChanged,
	}
	if markedComplete then
		return { status = "fail", reason = "Partial scan was marked as complete", numbers = numbers }
	end
	if dateChanged then
		return { status = "fail", reason = "Previous complete scan date changed", numbers = numbers }
	end
	LT.Store.SetPending("scan-close-arriving", nil)
	return {
		status = "pass",
		reason = "Partial scan not marked complete; previous date kept",
		numbers = numbers,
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
