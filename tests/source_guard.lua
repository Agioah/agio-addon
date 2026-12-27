-- Source guard: the external market-data provider is named only by its adapter. Every Lua, TOC, PowerShell,
-- spec and AGENTS.md file of the repo must stay free of the retired provider's name, so the provider boundary
-- stays isolated to the adapter. The search is case-insensitive; WoW and item words that merely contain the letters are ignored.
return function(Test, AssertEq, AssertTrue)

local NEEDLE = "tsm"
local BENIGN_WORDS = { "craftsman", "huntsman", "smoothing", "highlightsmall", "textsmall", "fontsmall", "ansichtsmodus" }

-- The only files allowed to name the provider. The guard names the word it looks for, so it is allowed too.
local ALLOWED_FILES = {
	["Agio/Adapters/MarketProviderAdapter.lua"] = true,
	["../tests/source_guard.lua"] = true,
}

-- Specs and AGENTS.md must stay free of the retired provider's name as well.

local function ListFiles(pathspecs)
	local command = "git ls-files --cached --others --exclude-standard -- " .. pathspecs .. " 2>&1"
	local pipe = io.popen(command)
	assert(pipe, "source guard needs git: cannot run " .. command)
	local files = {}
	for line in pipe:lines() do
		local path = line:gsub("\r$", "")
		-- git still lists a tracked file that was deleted from the working tree until the deletion is committed.
		local probe = io.open(path, "r")
		if probe then
			probe:close()
			files[#files + 1] = path
		end
	end
	pipe:close()
	table.sort(files)
	return files
end

local function ReadLines(path)
	local f = assert(io.open(path, "r"), "cannot open " .. path)
	local lines = {}
	for line in f:lines() do
		lines[#lines + 1] = line
	end
	f:close()
	return lines
end

local function NamesProvider(line)
	local s = line:lower()
	for _, word in ipairs(BENIGN_WORDS) do
		s = s:gsub(word, "")
	end
	return s:find(NEEDLE, 1, true) ~= nil
end

Test("Source guard: the provider is named only by the market provider adapter", function()
	local files = ListFiles('"*.lua" "*.toc" "*.ps1"')
	AssertTrue(#files > 50, "the guard lists the whole repo (" .. #files .. " files)")
	local sawAdapter = false
	local offenders = {}
	for _, path in ipairs(files) do
		if path == "Agio/Adapters/MarketProviderAdapter.lua" then
			sawAdapter = true
		end
		if not ALLOWED_FILES[path] then
			for lineNo, line in ipairs(ReadLines(path)) do
				if NamesProvider(line) then
					offenders[#offenders + 1] = path .. ":" .. lineNo
				end
			end
		end
	end
	AssertTrue(sawAdapter, "the adapter is part of the scanned files")
	AssertEq(#offenders, 0, "the provider is named outside the adapter: " .. table.concat(offenders, ", "))
end)

Test("Source guard: the docs and AGENTS.md stay free of the retired provider name", function()
	local files = ListFiles('"../docs/spec/*.md" "../docs/spec/*.json" "../AGENTS.md"')
	local offenders = {}
	for _, path in ipairs(files) do
		for lineNo, line in ipairs(ReadLines(path)) do
			if NamesProvider(line) then
				offenders[#offenders + 1] = path .. ":" .. lineNo
			end
		end
	end
	AssertEq(#offenders, 0, "the retired provider is named in the docs or AGENTS.md: " .. table.concat(offenders, ", "))
end)

-- Agio Sync presence has one decision: Agio.Sync (Core/Sync.lua), fed by the market provider adapter, the only reader of
-- the status and of the pricebook tables. No other addon file may call the adapter's presence readers or read the status.
-- The tests (tests/) and the offline tools (scripts/) set the status to build their fixtures, and the status file the app
-- writes (pricebook_status.lua) is a placeholder that the app overwrites: they are not checked.
local PRESENCE_NEEDLES = { "IsSyncFresh", "HasActivePricebook", "GetClientStatus", "GetSyncStatus", "PricebookClientStatus", "last_sync_unix" }
local PRESENCE_ALLOWED = {
	["Agio/Adapters/MarketProviderAdapter.lua"] = true,
	["Agio/Core/Sync.lua"] = true,
	["Agio_Prices/pricebook_status.lua"] = true,
	-- The publish file hands the status table to the registry (Agio.Pricebook); it decides nothing about the presence.
	["Agio_Prices/Publish.lua"] = true,
	-- The QA fixture writes a synthetic Sync status for the offline viewer and the QA tests (dev only); it decides nothing.
	["Agio_QA/Core/Fixtures.lua"] = true,
}

Test("Source guard: only Agio.Sync and the market provider adapter decide Agio Sync presence", function()
	local files = ListFiles('"*.lua"')
	local sawSync = false
	local offenders = {}
	for _, path in ipairs(files) do
		local offline = path:match("^%.%./")
		if path == "Agio/Core/Sync.lua" then
			sawSync = true
		end
		if not offline and not PRESENCE_ALLOWED[path] then
			for lineNo, line in ipairs(ReadLines(path)) do
				for _, needle in ipairs(PRESENCE_NEEDLES) do
					if line:find(needle, 1, true) then
						offenders[#offenders + 1] = path .. ":" .. lineNo .. " (" .. needle .. ")"
					end
				end
			end
		end
	end
	AssertTrue(sawSync, "Agio/Core/Sync.lua is part of the scanned files")
	AssertEq(#offenders, 0, "Agio Sync presence is read outside Agio.Sync and the adapter: " .. table.concat(offenders, ", "))
end)

-- The buy and post services of the Auction House live in Agio_AH (Modules/Services). The core (Agio/) keeps the reads and the
-- gate that other modules use and never names those services: the dependency points from Agio_AH to the core only.
local AH_SERVICE_NAMES = {
	"Agio.AH.Buy", "Agio.AH.Post", "AH.PostLedger", "AuctionBuyService", "AuctionPostService", "AuctionPostLedger",
}
local AH_SERVICE_FILES = {
	"Agio_AH/Modules/Services/AuctionBuyService.lua",
	"Agio_AH/Modules/Services/AuctionPostService.lua",
	"Agio_AH/Modules/Services/AuctionPostLedger.lua",
}

Test("Services one-way: the core names neither the buy nor the post service, and the services live in Agio_AH", function()
	local files = ListFiles('"Agio/*.lua" "Agio/*.toc"')
	AssertTrue(#files > 50, "the guard lists the core (" .. #files .. " files)")
	local offenders = {}
	for _, path in ipairs(files) do
		for lineNo, line in ipairs(ReadLines(path)) do
			for _, name in ipairs(AH_SERVICE_NAMES) do
				if line:find(name, 1, true) then
					offenders[#offenders + 1] = path .. ":" .. lineNo .. " (" .. name .. ")"
				end
			end
		end
	end
	AssertEq(#offenders, 0, "the core names a service that lives in Agio_AH: " .. table.concat(offenders, ", "))
	for _, path in ipairs(AH_SERVICE_FILES) do
		local probe = io.open(path, "r")
		AssertTrue(probe ~= nil, path .. " is in Agio_AH")
		if probe then
			probe:close()
		end
	end
end)

-- Only the client wrapper (Agio.AH.Api, Agio/Adapters/AH/AuctionApi.lua) calls C_AuctionHouse. Every other addon module
-- reaches the client through it, so the moved services stay on the same rule. Comments and strings are not calls.
Test("Services one-way: only Agio.AH.Api calls C_AuctionHouse, in every addon module", function()
	local files = ListFiles('"Agio/*.lua" "Agio_*/*.lua"')
	AssertTrue(#files > 50, "the guard lists the addon modules (" .. #files .. " files)")
	local offenders = {}
	for _, path in ipairs(files) do
		if path ~= "Agio/Adapters/AH/AuctionApi.lua" then
			for lineNo, line in ipairs(ReadLines(path)) do
				if line:find("C_AuctionHouse%.[%w_]+%s*%(") then
					offenders[#offenders + 1] = path .. ":" .. lineNo
				end
			end
		end
	end
	AssertEq(#offenders, 0, "C_AuctionHouse is called outside Agio.AH.Api: " .. table.concat(offenders, ", "))
end)

-- One door for every purchase: the Auction House UI never calls the buy service, the coordinator's click or a purchase
-- function directly (they are reached through Agio.AH.Purchase), and only the buy service calls the client's purchase
-- functions. Comment lines are not calls. The non-purchase helpers the UI reads (the stale mark and the reloader) are allowed.
local UI_BUY_HELPERS = { NewPurchaseReloader = true, ClearListStale = true, IsListStale = true, SetStaleTab = true }
local UI_BUY_CALLS = { "BuySingle", "StartCommodity", "ConfirmCommodity", "CancelPendingCommodity", "HandleCommodityPrice" }
local CLIENT_PURCHASE_CALLS = { "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase" }

local function IsComment(line)
	return line:match("^%s*%-%-") ~= nil
end

Test("One door: no Auction House UI file calls a purchase function directly (only Agio.AH.Purchase)", function()
	local files = ListFiles('"Agio_AH/UI/*.lua"')
	AssertTrue(#files > 10, "the guard lists the Auction House UI (" .. #files .. " files)")
	local offenders = {}
	for _, path in ipairs(files) do
		for lineNo, line in ipairs(ReadLines(path)) do
			if not IsComment(line) then
				local where = path .. ":" .. lineNo
				-- Agio.AH.Buy.<name> is a call target of the buy service: only the list helpers are read by the UI.
				local bareAt = line:find("Agio%.AH%.Buy%f[^%w_.]")
				if bareAt and not line:find("Agio%.AH%.Buy%.[%w_]+") then
					offenders[#offenders + 1] = where .. " (Agio.AH.Buy)"
				end
				for name in line:gmatch("Agio%.AH%.Buy%.([%w_]+)") do
					if not UI_BUY_HELPERS[name] then
						offenders[#offenders + 1] = where .. " (Agio.AH.Buy." .. name .. ")"
					end
				end
				for _, name in ipairs(UI_BUY_CALLS) do
					if line:find("%f[%w_]" .. name .. "%s*%(") then
						offenders[#offenders + 1] = where .. " (" .. name .. ")"
					end
				end
				if line:find("Coordinator.Click", 1, true) then
					offenders[#offenders + 1] = where .. " (Coordinator.Click)"
				end
			end
		end
	end
	AssertEq(#offenders, 0, "the UI reaches a purchase outside Agio.AH.Purchase: " .. table.concat(offenders, ", "))
end)

Test("One door: only the buy service calls the client's purchase functions (Agio.AH.Api)", function()
	local files = ListFiles('"Agio/*.lua" "Agio_*/*.lua"')
	AssertTrue(#files > 50, "the guard lists the addon modules (" .. #files .. " files)")
	local sawService = false
	local offenders = {}
	for _, path in ipairs(files) do
		if path == "Agio_AH/Modules/Services/AuctionBuyService.lua" then
			sawService = true
		end
		-- The wrapper defines the calls (function Api.PlaceBid(...)); it is the only other file allowed to name them.
		if path ~= "Agio/Adapters/AH/AuctionApi.lua" and path ~= "Agio_AH/Modules/Services/AuctionBuyService.lua" then
			for lineNo, line in ipairs(ReadLines(path)) do
				if not IsComment(line) then
					for _, name in ipairs(CLIENT_PURCHASE_CALLS) do
						if line:find("Api%.%s*" .. name .. "%s*%(") or line:find("Api%." .. name .. "%s*%(") then
							offenders[#offenders + 1] = path .. ":" .. lineNo .. " (Api." .. name .. ")"
						end
					end
				end
			end
		end
	end
	AssertTrue(sawService, "the buy service is part of the scanned files")
	AssertEq(#offenders, 0, "a client purchase function is called outside the buy service: " .. table.concat(offenders, ", "))
end)

-- One door for posting and cancelling: the Auction House UI posts and cancels only through Agio.AH.Post.Submit, Post.Confirm,
-- Post.Dismiss and Post.Cancel. It reads the posting state and the bags only through the door's read functions listed below,
-- and it never calls the posting or cancel functions of the service or of the client.
local POST_UI_NAMES = {
	Submit = true, Confirm = true, Dismiss = true, Cancel = true, GetPending = true, SetPresenter = true,
	NEEDS_CONFIRMATION = true, MAX_POST_QTY = true, ScanSellableBags = true, AvailableCap = true,
	CalculateDeposit = true, RoundCommodityPrice = true, ClampPostUnits = true,
}
local POST_CLIENT_CALLS = { "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity", "CancelAuction" }

Test("One door: no Auction House UI file calls a posting or cancel function directly (only Agio.AH.Post's doors)", function()
	local files = ListFiles('"Agio_AH/UI/*.lua"')
	AssertTrue(#files > 10, "the guard lists the Auction House UI (" .. #files .. " files)")
	local sawSubmit, sawCancel = false, false
	local offenders = {}
	for _, path in ipairs(files) do
		for lineNo, line in ipairs(ReadLines(path)) do
			if not IsComment(line) then
				local where = path .. ":" .. lineNo
				if line:find("Agio.AH.Post.Submit(", 1, true) then sawSubmit = true end
				if line:find("Agio.AH.Post.Cancel(", 1, true) then sawCancel = true end
				for name in line:gmatch("Agio%.AH%.Post%.([%w_]+)") do
					if not POST_UI_NAMES[name] then
						offenders[#offenders + 1] = where .. " (Agio.AH.Post." .. name .. ")"
					end
				end
				for _, name in ipairs(POST_CLIENT_CALLS) do
					if line:find("%f[%w_]" .. name .. "%s*%(") then
						offenders[#offenders + 1] = where .. " (" .. name .. ")"
					end
				end
			end
		end
	end
	AssertTrue(sawSubmit, "the Sell tab posts through Agio.AH.Post.Submit")
	AssertTrue(sawCancel, "the Auction table cancels through Agio.AH.Post.Cancel")
	AssertEq(#offenders, 0, "the UI reaches a posting or cancel outside Agio.AH.Post's doors: " .. table.concat(offenders, ", "))
end)


-- Log hygiene. A pcall that fails leaves a record: its result is read (a bare call, or a result nobody reads, is a silent
-- catch), and a log never names a player, character, recipient, destination or realm. Scanned: every deployable Lua file of
-- the addon; the offline tests, the tools and the type stubs are excluded.
local LOG_IDENTITY_FIELDS = { "name", "character", "player", "recipient", "dest", "realm" }

-- The identity fields a file may still log, by file: each entry says why and when it goes. Keep this list short.
local LOG_FIELD_ALLOWED = {}

local function IsCodeLine(line)
	return line:match("^%s*%-%-") == nil
end

-- The text of a call that starts on line i: its lines up to the balancing parenthesis (at most 16 lines).
local function CallText(lines, i)
	local depth, out = 0, {}
	for j = i, math.min(i + 15, #lines) do
		out[#out + 1] = lines[j]
		local _, opened = lines[j]:gsub("%(", "")
		local _, closed = lines[j]:gsub("%)", "")
		depth = depth + opened - closed
		if depth <= 0 then
			break
		end
	end
	return table.concat(out, "\n")
end

local function AddonLuaFiles()
	local out = {}
	for _, path in ipairs(ListFiles('"*.lua"')) do
		local offline = path:match("^%.%./") or path:match("^types/")
		if not offline then
			out[#out + 1] = path
		end
	end
	AssertTrue(#out > 50, "the guard lists the addon modules (" .. #out .. " files)")
	return out
end

-- True when `word` appears in `text` as a field of its own (`word =`), not as a part of another name or a field read (`x.word =`).
local function HasFieldAssignment(text, word)
	local from = 1
	while true do
		local at = text:find(word, from, true)
		if not at then
			return false
		end
		local before = at > 1 and text:sub(at - 1, at - 1) or ""
		local after = text:sub(at + #word, at + #word)
		local rest = text:sub(at + #word):match("^%s*(.)")
		if not before:match("[%w_.]") and not after:match("[%w_]") and rest == "=" then
			return true
		end
		from = at + 1
	end
end

-- True when `word` is concatenated into a text as a bare name (`.. name`) or formatted in as an argument of format.
local function HasConcatenatedWord(text, word)
	for at in text:gmatch("()%f[%w_]" .. word .. "%f[^%w_]") do
		local before = text:sub(1, at - 1):match("(%S+)%s*$") or ""
		if before:sub(-2) == ".." then
			return true
		end
	end
	return false
end

-- A real use of a name captured from a pcall: a condition of an if or elseif, a returned value, an argument of a log
-- call, or a re-raise (error(name, ...): the failure goes on to the caller), within the 40 lines after the pcall. A mere
-- mention (an assignment, a comment, a string) is not a use.
local function RealUse(lines, from, name)
	local pat = "%f[%w_]" .. name .. "%f[^%w_]"
	for j = from, math.min(from + 40, #lines) do
		local line = lines[j]
		if IsCodeLine(line) then
			local code = line:gsub("%-%-.*$", "")
			if (code:find("%f[%w_]if%f[^%w_]") or code:find("%f[%w_]elseif%f[^%w_]")) and code:find(pat) then
				return true
			end
			if code:find("%f[%w_]return%f[^%w_]") and code:find(pat) then
				return true
			end
			if code:find("%f[%w_]Log%(") and CallText(lines, j):find(pat) then
				return true
			end
			if code:find("%f[%w_]error%(") and CallText(lines, j):find(pat) then
				return true
			end
		end
	end
	return false
end

Test("Log hygiene: every pcall result is read, so a failure is logged or returned and never dropped", function()
	local offenders = {}
	for _, path in ipairs(AddonLuaFiles()) do
		local lines = ReadLines(path)
		for i, line in ipairs(lines) do
			if IsCodeLine(line) and line:find("%f[%w_]x?pcall%(") then
				local trimmed = line:match("^%s*(.-)%s*$")
				if trimmed:match("^x?pcall%(") then
					offenders[#offenders + 1] = path .. ":" .. i .. " (bare pcall, its result is dropped)"
				else
					local names = line:match("local%s+([%w_][%w_,%s]-)%s*=%s*{?%s*x?pcall%(")
					if names then
						for name in names:gmatch("[%w_]+") do
							if name ~= "_" and not RealUse(lines, i + 1, name) then
								offenders[#offenders + 1] = path .. ":" .. i .. " (result " .. name
									.. " is never used as a condition, a return, a log argument or a re-raise)"
							end
						end
					end
				end
			end
		end
	end
	AssertEq(#offenders, 0, "a pcall fails without a record: " .. table.concat(offenders, ", "))
end)

Test("Log hygiene: no log names a player, character, recipient, destination or realm, in a field or in its text", function()
	local offenders = {}
	for _, path in ipairs(AddonLuaFiles()) do
		local lines = ReadLines(path)
		local allowed = LOG_FIELD_ALLOWED[path] or {}
		for i, line in ipairs(lines) do
			if IsCodeLine(line) and line:find("%f[%w_]Log%(") then
				local text = CallText(lines, i)
				for _, word in ipairs(LOG_IDENTITY_FIELDS) do
					if not allowed[word] then
						if HasFieldAssignment(text, word) then
							offenders[#offenders + 1] = path .. ":" .. i .. " (field " .. word .. ")"
						elseif HasConcatenatedWord(text, word) then
							offenders[#offenders + 1] = path .. ":" .. i .. " (" .. word .. " written into the message)"
						end
					end
				end
			end
		end
	end
	AssertEq(#offenders, 0, "a log names a person or a place: " .. table.concat(offenders, ", "))
end)

end
