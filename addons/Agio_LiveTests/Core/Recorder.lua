-- Passive Auction House traffic recorder for `/ag qa record` (development only, #263).
-- Listens only via hooksecurefunc on C_AuctionHouse and its own event frame.
-- Never calls any function that sends a request, buys, posts, cancels or bids (only count/fullness reads).
-- Hooks are installed once at the first `/ag qa record` (never at login) and return at once when idle.
-- Saves no character, seller, realm or account names and no free text typed by the player.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety
local Store = LT.Store

local Recorder = {}
LT.Recorder = Recorder

Recorder.MAX_LINES = 3000
Recorder.MAX_SECONDS = 1800 -- 30 minutes
Recorder.MAX_RECORDINGS = 3

local NOT_AVAILABLE = "not available in this version"
local TOAST_SEC = 8

local EVENTS = {
	"AUCTION_HOUSE_SHOW",
	"AUCTION_HOUSE_CLOSED",
	"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
	"AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
	"COMMODITY_SEARCH_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_ADDED",
	"ITEM_SEARCH_RESULTS_UPDATED",
	"ITEM_SEARCH_RESULTS_ADDED",
	"ITEM_KEY_ITEM_INFO_RECEIVED",
	"REPLICATE_ITEM_LIST_UPDATE",
	"OWNED_AUCTIONS_UPDATED",
	"AUCTION_HOUSE_PURCHASE_COMPLETED",
	"COMMODITY_PRICE_UPDATED",
	"COMMODITY_PRICE_UNAVAILABLE",
	"COMMODITY_PURCHASE_SUCCEEDED",
	"COMMODITY_PURCHASE_FAILED",
	"AUCTION_HOUSE_AUCTION_CREATED",
	"AUCTION_CANCELED",
	"AUCTION_HOUSE_POST_WARNING",
	"AUCTION_HOUSE_POST_ERROR",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
}

local active = nil -- { startedAt, date, agioVersion, clientBuild, lines, stopping, pendingKeyInfo }
local hookedOn = nil -- C_AuctionHouse table reference that received hooks
local hookedNames = {} -- fnName -> true
local eventFrame = nil
local missingReported = {} -- reset per recording start
local lastAutoEnded = nil -- saved recording from max_lines/timeout waiting to be shown by /ag qa

local function Now()
	if type(_G.GetTime) == "function" then
		local ok, t = pcall(_G.GetTime)
		if ok and type(t) == "number" then
			return t
		end
	end
	if type(_G.time) == "function" then
		local ok, t = pcall(_G.time)
		if ok and type(t) == "number" then
			return t
		end
	end
	return 0
end

local function LogError(context, err)
	local agio = _G.Agio
	if agio and type(agio.Log) == "function" then
		local okLog, logErr = pcall(agio.Log, "error", "live_tests", "recorder.error", "Recorder error caught", {
			context = context,
			error = tostring(err),
		})
		if not okLog then
			return logErr
		end
	end
	return nil
end

local function NotifyToast(text, kind)
	local agio = _G.Agio
	if agio and agio.Kit and type(agio.Kit.Notify) == "function" then
		local ok, err = pcall(agio.Kit.Notify, text, kind or "info", TOAST_SEC)
		if not ok and agio.Log then
			agio.Log("warn", "live_tests", "recorder.notify.error", "Toast failed", { error = tostring(err) })
		end
	end
end

local function SafeNum(v)
	local n = tonumber(v)
	if n and n == n then
		return n
	end
	return nil
end

local function SafeRead(ah, name, ...)
	if type(ah) ~= "table" or type(ah[name]) ~= "function" then
		return false, nil
	end
	local args = { ... }
	local ok, res = xpcall(function()
		return ah[name](unpack(args))
	end, Safety.Traceback)
	if not ok then
		LogError("read." .. name, res)
		return false, nil
	end
	return true, res
end

local function FormatItemKeyFields(parts, itemKey)
	if type(itemKey) == "number" then
		parts[#parts + 1] = "itemID=" .. tostring(math.floor(itemKey))
		return
	end
	if type(itemKey) ~= "table" then
		return
	end
	local id = SafeNum(itemKey.itemID)
	if id then
		parts[#parts + 1] = "itemID=" .. tostring(math.floor(id))
	end
	local lvl = SafeNum(itemKey.itemLevel)
	if lvl and lvl > 0 then
		parts[#parts + 1] = "itemLevel=" .. tostring(math.floor(lvl))
	end
	local suf = SafeNum(itemKey.itemSuffix)
	if suf and suf ~= 0 then
		parts[#parts + 1] = "itemSuffix=" .. tostring(math.floor(suf))
	end
end

local function CountField(parts, key, tbl)
	if type(tbl) == "table" then
		parts[#parts + 1] = key .. "=" .. tostring(#tbl)
	end
end

local function AddNumField(parts, key, val)
	local n = SafeNum(val)
	if n ~= nil then
		parts[#parts + 1] = key .. "=" .. tostring(n)
	end
end

local function AddLocationItemID(parts, itemLocation)
	if itemLocation == nil then
		return
	end
	local cItem = _G.C_Item
	if type(cItem) == "table" and type(cItem.GetItemID) == "function" then
		local ok, id = xpcall(function()
			return cItem.GetItemID(itemLocation)
		end, Safety.Traceback)
		if ok then
			AddNumField(parts, "itemID", id)
		elseif _G.Agio and type(_G.Agio.Log) == "function" then
			_G.Agio.Log("error", "live_tests", "recorder.error", "GetItemID failed", { error = tostring(id) })
		end
	end
end

local function FlushKeyInfo()
	if not active or not active.pendingKeyInfo then
		return
	end
	local p = active.pendingKeyInfo
	active.pendingKeyInfo = nil
	local line
	if p.count == 1 then
		line = string.format("%.3f EVT ITEM_KEY_ITEM_INFO_RECEIVED count=1", p.firstAt)
	else
		line = string.format("%.3f EVT ITEM_KEY_ITEM_INFO_RECEIVED count=%d first=%.3f last=%.3f", p.lastAt, p.count, p.firstAt, p.lastAt)
	end
	active.lines[#active.lines + 1] = line
end

local function AppendRaw(tag, text)
	if not active then
		return
	end
	FlushKeyInfo()
	local elapsed = math.max(0, Now() - active.startedAt)
	local line = string.format("%.3f %s %s", elapsed, tag, text)
	active.lines[#active.lines + 1] = line
end

local function RecordKeyInfo()
	if not active or active.stopping then
		return
	end
	local elapsed = math.max(0, Now() - active.startedAt)
	local p = active.pendingKeyInfo
	if p then
		p.count = p.count + 1
		p.lastAt = elapsed
	else
		active.pendingKeyInfo = { firstAt = elapsed, lastAt = elapsed, count = 1 }
	end
end

local function RecordLine(tag, text)
	if not active or active.stopping then
		return
	end
	AppendRaw(tag, text)
	-- Reserve the last slot for the automatic END reason line so total lines never exceed MAX_LINES.
	if #active.lines >= Recorder.MAX_LINES - 1 then
		Recorder.Stop("max_lines", true)
	end
end

-- Request formatters (chosen scalar fields only, never free text or whole payloads).
---@type { name: string, format: fun(a1?: any, a2?: any, a3?: any, a4?: any, a5?: any): string }[]
local HOOK_SPECS = {
	{
		name = "SendBrowseQuery",
		format = function(query)
			local parts = { "SendBrowseQuery" }
			if type(query) == "table" then
				local textLen = type(query.searchString) == "string" and #query.searchString or 0
				parts[#parts + 1] = "textLen=" .. tostring(textLen)
				CountField(parts, "sorts", query.sorts)
				CountField(parts, "filters", query.filters)
				CountField(parts, "classFilters", query.itemClassFilters)
			end
			return table.concat(parts, " ")
		end,
	},
	{
		name = "RequestMoreBrowseResults",
		format = function()
			return "RequestMoreBrowseResults"
		end,
	},
	{
		name = "SearchForItemKeys",
		format = function(itemKeys, sorts)
			local parts = { "SearchForItemKeys" }
			CountField(parts, "keys", itemKeys)
			CountField(parts, "sorts", sorts)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "SendSearchQuery",
		format = function(itemKey, sorts)
			local parts = { "SendSearchQuery" }
			FormatItemKeyFields(parts, itemKey)
			CountField(parts, "sorts", sorts)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "SendSellSearchQuery",
		format = function(itemKey, sorts)
			local parts = { "SendSellSearchQuery" }
			FormatItemKeyFields(parts, itemKey)
			CountField(parts, "sorts", sorts)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "RequestMoreItemSearchResults",
		format = function(itemKey)
			local parts = { "RequestMoreItemSearchResults" }
			FormatItemKeyFields(parts, itemKey)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "RequestMoreCommoditySearchResults",
		format = function(itemID)
			local parts = { "RequestMoreCommoditySearchResults" }
			AddNumField(parts, "itemID", itemID)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "SearchForFavorites",
		format = function(sorts)
			local parts = { "SearchForFavorites" }
			CountField(parts, "sorts", sorts)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "ReplicateItems",
		format = function()
			return "ReplicateItems"
		end,
	},
	{
		name = "QueryOwnedAuctions",
		format = function(sorts)
			local parts = { "QueryOwnedAuctions" }
			CountField(parts, "sorts", sorts)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "QueryBids",
		format = function(sorts, auctionIDs)
			local parts = { "QueryBids" }
			CountField(parts, "sorts", sorts)
			CountField(parts, "ids", auctionIDs)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "StartCommoditiesPurchase",
		format = function(itemID, quantity)
			local parts = { "StartCommoditiesPurchase" }
			AddNumField(parts, "itemID", itemID)
			AddNumField(parts, "qty", quantity)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "ConfirmCommoditiesPurchase",
		format = function(itemID, quantity)
			local parts = { "ConfirmCommoditiesPurchase" }
			AddNumField(parts, "itemID", itemID)
			AddNumField(parts, "qty", quantity)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "CancelCommoditiesPurchase",
		format = function()
			return "CancelCommoditiesPurchase"
		end,
	},
	{
		name = "PlaceBid",
		format = function(auctionID, amount)
			local parts = { "PlaceBid" }
			AddNumField(parts, "auctionID", auctionID)
			AddNumField(parts, "price", amount)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "PostCommodity",
		format = function(itemLocation, duration, quantity, unitPrice)
			local parts = { "PostCommodity" }
			AddLocationItemID(parts, itemLocation)
			AddNumField(parts, "duration", duration)
			AddNumField(parts, "qty", quantity)
			AddNumField(parts, "price", unitPrice)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "ConfirmPostCommodity",
		format = function(itemLocation, duration, quantity, unitPrice)
			local parts = { "ConfirmPostCommodity" }
			AddLocationItemID(parts, itemLocation)
			AddNumField(parts, "duration", duration)
			AddNumField(parts, "qty", quantity)
			AddNumField(parts, "price", unitPrice)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "PostItem",
		format = function(itemLocation, duration, quantity, bid, buyout)
			local parts = { "PostItem" }
			AddLocationItemID(parts, itemLocation)
			AddNumField(parts, "duration", duration)
			AddNumField(parts, "qty", quantity)
			AddNumField(parts, "bid", bid)
			AddNumField(parts, "buyout", buyout)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "ConfirmPostItem",
		format = function(itemLocation, duration, quantity, bid, buyout)
			local parts = { "ConfirmPostItem" }
			AddLocationItemID(parts, itemLocation)
			AddNumField(parts, "duration", duration)
			AddNumField(parts, "qty", quantity)
			AddNumField(parts, "bid", bid)
			AddNumField(parts, "buyout", buyout)
			return table.concat(parts, " ")
		end,
	},
	{
		name = "CancelAuction",
		format = function(auctionID)
			local parts = { "CancelAuction" }
			AddNumField(parts, "auctionID", auctionID)
			return table.concat(parts, " ")
		end,
	},
}

local function FormatEvent(event, arg1, arg2)
	local ah = _G.C_AuctionHouse
	local parts = { event }
	if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
		local ok, raw = SafeRead(ah, "GetBrowseResults")
		if ok and type(raw) == "table" then
			parts[#parts + 1] = "count=" .. tostring(#raw)
		end
		local okFull, full = SafeRead(ah, "HasFullBrowseResults")
		if okFull and type(full) == "boolean" then
			parts[#parts + 1] = "full=" .. tostring(full)
		end
	elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
		if type(arg1) == "table" then
			parts[#parts + 1] = "count=" .. tostring(#arg1)
		end
		local okFull, full = SafeRead(ah, "HasFullBrowseResults")
		if okFull and type(full) == "boolean" then
			parts[#parts + 1] = "full=" .. tostring(full)
		end
	elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
		AddNumField(parts, "itemID", arg1)
		local id = SafeNum(arg1)
		if id then
			local okN, n = SafeRead(ah, "GetNumCommoditySearchResults", id)
			if okN and type(n) == "number" then
				parts[#parts + 1] = "count=" .. tostring(n)
			end
			local okFull, full = SafeRead(ah, "HasFullCommoditySearchResults", id)
			if okFull and type(full) == "boolean" then
				parts[#parts + 1] = "full=" .. tostring(full)
			end
		end
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
		FormatItemKeyFields(parts, arg1)
		if arg1 ~= nil then
			local okN, n = SafeRead(ah, "GetNumItemSearchResults", arg1)
			if okN and type(n) == "number" then
				parts[#parts + 1] = "count=" .. tostring(n)
			end
			local okFull, full = SafeRead(ah, "HasFullItemSearchResults", arg1)
			if okFull and type(full) == "boolean" then
				parts[#parts + 1] = "full=" .. tostring(full)
			end
		end
	elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
		AddNumField(parts, "itemID", arg1)
	elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
		local okN, n = SafeRead(ah, "GetNumReplicateItems")
		if okN and type(n) == "number" then
			parts[#parts + 1] = "count=" .. tostring(n)
		end
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		local okN, n = SafeRead(ah, "GetNumOwnedAuctions")
		if okN and type(n) == "number" then
			parts[#parts + 1] = "count=" .. tostring(n)
		end
	elseif event == "COMMODITY_PRICE_UPDATED" then
		AddNumField(parts, "unitPrice", arg1)
		AddNumField(parts, "totalPrice", arg2)
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" or event == "AUCTION_HOUSE_AUCTION_CREATED" or event == "AUCTION_CANCELED" then
		AddNumField(parts, "auctionID", arg1)
	end
	return table.concat(parts, " ")
end

local function EnsureHooks()
	local ah = _G.C_AuctionHouse
	if type(ah) ~= "table" then
		for i = 1, #HOOK_SPECS do
			local name = HOOK_SPECS[i].name
			if not missingReported[name] then
				missingReported[name] = true
				RecordLine("N/A", name .. " " .. NOT_AVAILABLE)
			end
		end
		return
	end
	if hookedOn ~= ah then
		hookedOn = ah
		hookedNames = {}
	end
	if type(_G.hooksecurefunc) ~= "function" then
		if not missingReported.hooksecurefunc then
			missingReported.hooksecurefunc = true
			RecordLine("N/A", "hooksecurefunc " .. NOT_AVAILABLE)
		end
		return
	end
	for i = 1, #HOOK_SPECS do
		local spec = HOOK_SPECS[i]
		local name = spec.name
		if type(ah[name]) ~= "function" then
			if not missingReported[name] then
				missingReported[name] = true
				RecordLine("N/A", name .. " " .. NOT_AVAILABLE)
			end
		elseif not hookedNames[name] then
			hookedNames[name] = true
			local okHook, errHook = xpcall(function()
				_G.hooksecurefunc(ah, name, function(a1, a2, a3, a4, a5)
					-- Return at once when no recording runs.
					if not active then
						return
					end
					local okFmt, line = xpcall(function()
						return spec.format(a1, a2, a3, a4, a5)
					end, Safety.Traceback)
					if not okFmt then
						if _G.Agio and type(_G.Agio.Log) == "function" then
							_G.Agio.Log("error", "live_tests", "recorder.error", "Hook format error", { context = name, error = tostring(line) })
						end
						RecordLine("ERR", name .. " error")
						return
					end
					RecordLine("REQ", line)
				end)
			end, Safety.Traceback)
			if not okHook then
				hookedNames[name] = nil
				if _G.Agio and type(_G.Agio.Log) == "function" then
					_G.Agio.Log("error", "live_tests", "recorder.error", "Hook install error", { context = name, error = tostring(errHook) })
				end
				RecordLine("N/A", name .. " " .. NOT_AVAILABLE)
			end
		end
	end
end

local function OnEvent(_, event, arg1, arg2)
	if not active then
		return
	end
	if event == "PLAYER_LOGOUT" then
		Recorder.Stop("logout", false)
		return
	end
	if event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
		RecordKeyInfo()
		return
	end
	local okFmt, line = xpcall(function()
		return FormatEvent(event, arg1, arg2)
	end, Safety.Traceback)
	if not okFmt then
		if _G.Agio and type(_G.Agio.Log) == "function" then
			_G.Agio.Log("error", "live_tests", "recorder.error", "Event format error", { context = tostring(event), error = tostring(line) })
		end
		RecordLine("ERR", tostring(event) .. " error")
		return
	end
	RecordLine("EVT", line)
end

local function OnUpdate()
	if not active then
		return
	end
	if (Now() - active.startedAt) >= Recorder.MAX_SECONDS then
		Recorder.Stop("timeout", true)
	end
end

local function EnsureEventFrame()
	if eventFrame or type(_G.CreateFrame) ~= "function" then
		return eventFrame
	end
	local f = _G.CreateFrame("Frame")
	if not f then
		return nil
	end
	eventFrame = f
	return f
end

local function AttachEvents()
	local f = EnsureEventFrame()
	if not f then
		RecordLine("N/A", "eventFrame " .. NOT_AVAILABLE)
		return
	end
	f:SetScript("OnEvent", OnEvent)
	f:SetScript("OnUpdate", OnUpdate)
	if type(f.RegisterEvent) ~= "function" then
		return
	end
	local okLogout, errLogout = pcall(f.RegisterEvent, f, "PLAYER_LOGOUT")
	if not okLogout and _G.Agio and type(_G.Agio.Log) == "function" then
		_G.Agio.Log("error", "live_tests", "recorder.error", "RegisterEvent failed", { context = "PLAYER_LOGOUT", error = tostring(errLogout) })
	end
	for i = 1, #EVENTS do
		local ev = EVENTS[i]
		local okReg = pcall(f.RegisterEvent, f, ev)
		if not okReg and not missingReported[ev] then
			missingReported[ev] = true
			RecordLine("N/A", ev .. " " .. NOT_AVAILABLE)
		end
	end
end

local function DetachEvents()
	if not eventFrame then
		return
	end
	eventFrame:SetScript("OnEvent", nil)
	eventFrame:SetScript("OnUpdate", nil)
	if type(eventFrame.UnregisterAllEvents) == "function" then
		eventFrame:UnregisterAllEvents()
	end
end

--- Starts a new recording unless one is already running.
---@param opts table|nil { emitToast?: boolean }
---@return boolean started
---@return string message
function Recorder.Start(opts)
	if active then
		return false, Strings.T("qa_already_recording")
	end
	missingReported = {}
	lastAutoEnded = nil
	active = {
		startedAt = Now(),
		date = Store.NowDate(),
		agioVersion = Store.AgioVersion(),
		clientBuild = Store.ClientBuild(),
		lines = {},
		stopping = false,
		pendingKeyInfo = nil,
	}
	AppendRaw("START", string.format("agioVersion=%s clientBuild=%s", active.agioVersion, active.clientBuild))
	AttachEvents()
	EnsureHooks()
	local msg = Strings.T("qa_recording")
	if opts and opts.emitToast then
		NotifyToast(msg, "info")
	end
	return true, msg
end

--- Stops the active recording and persists it in AgioLiveTestsDB.recordings.
---@param reason string|nil "manual" | "max_lines" | "timeout" | "logout"
---@param emitToast boolean|nil true for automatic stops (toast instead of chat)
---@return boolean stopped
---@return string message
---@return integer lineCount
---@return table|nil savedRecording
function Recorder.Stop(reason, emitToast)
	if not active or active.stopping then
		return false, "", 0, nil
	end
	local rec = active
	rec.stopping = true
	DetachEvents()
	local stopReason = tostring(reason or "manual")
	AppendRaw("END", "reason=" .. stopReason)
	active = nil
	local saved = Store.SaveRecording({
		date = rec.date,
		agioVersion = rec.agioVersion,
		clientBuild = rec.clientBuild,
		reason = stopReason,
		lines = rec.lines,
	})
	if stopReason == "max_lines" or stopReason == "timeout" then
		lastAutoEnded = saved
	end
	local count = #saved.lines
	local msg
	if stopReason == "max_lines" then
		msg = Strings.T("rec_stopped_max_lines", count)
	elseif stopReason == "timeout" then
		msg = Strings.T("rec_stopped_timeout", count)
	else
		msg = Strings.T("rec_stopped", count)
	end
	if emitToast then
		NotifyToast(msg, "info")
	end
	return true, msg, count, saved
end

--- True while a recording is running.
---@return boolean
function Recorder.IsRecording()
	return active ~= nil
end

--- True when the last recording ended automatically (max_lines or timeout) and has not been shown yet.
---@return boolean
function Recorder.HasAutoEnded()
	return lastAutoEnded ~= nil
end

--- Consumes and returns the last auto-ended recording, or nil.
---@return table|nil
function Recorder.TakeAutoEnded()
	local rec = lastAutoEnded
	lastAutoEnded = nil
	return rec
end

--- Formats a recording table as plain text lines (appended into `out` when provided).
---@param rec table|nil
---@param out string[]|nil
---@return string
function Recorder.FormatRecording(rec, out)
	local buf = out or {}
	if not rec then
		buf[#buf + 1] = Strings.T("rec_none")
		return out and "" or table.concat(buf, "\n")
	end
	buf[#buf + 1] = "reason: " .. tostring(rec.reason)
	buf[#buf + 1] = "date: " .. tostring(rec.date)
	buf[#buf + 1] = "lines: " .. tostring(#rec.lines)
	for i = 1, #rec.lines do
		buf[#buf + 1] = rec.lines[i]
	end
	return out and "" or table.concat(buf, "\n")
end

--- Offline tests only: resets internal hook/frame state without removing Lua hooks.
function Recorder.ResetForTests()
	active = nil
	lastAutoEnded = nil
	DetachEvents()
	eventFrame = nil
	hookedOn = nil
	hookedNames = {}
	missingReported = {}
end
