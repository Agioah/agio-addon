local Agio = _G.Agio or {}
_G.Agio = Agio

-- Capture codes (Agio_QA, development only, issue #222): a short text that names the captures to take, so a review asks for
-- the screens it needs and no more. The viewer writes it (`agio-ui-viewer code`, the private QA viewer, code.rs: keep the
-- two files in step), the player pastes it in the QA window. It is text and not a one-way hash: the game has to read it back.
--
--   AGQA1;<variations>/<navigations>/<languages>=<tests>;...#<count>
--   AGQA1;forja/tabs+side/es=welcome_2,welcome_4;jade/tabs/es=minimap_menu#5
--
-- Each group is the product of its lists. The count is the number of captures: a code cut by the copy is refused.
local QA = Agio.QA or {}
Agio.QA = QA

local Code = QA.CaptureCode or {}
QA.CaptureCode = Code

local PREFIX = "AGQA1"
local NAVS = { tabs = true, side = true, rail = true }
local LANGS = { es = true, en = true }

local function Split(text, separator)
	local parts = {}
	for part in (text .. separator):gmatch("([^" .. separator .. "]*)%" .. separator) do
		parts[#parts + 1] = part
	end
	return parts
end

--- The names of a list, or nil and the first one that known does not have.
local function Names(text, separator, known)
	local names = Split(text, separator)
	for i = 1, #names do
		if not known[names[i]] then
			return nil, names[i]
		end
	end
	return names
end

--- Reads a code. The captures come grouped by variation, in the order of the themes, so the theme changes as little as possible.
---@param text string
---@return table[]|nil captures { index, testId, variation, nav, lang }
---@return string|nil errorKey a qa string key
---@return string|nil detail the part that is wrong
function Code.Decode(text)
	local clean = tostring(text or ""):gsub("%s+", "")
	local body, count = clean:match("^" .. PREFIX .. ";(.+)#(%d+)$")
	if not body then
		return nil, "code_invalid"
	end
	local variations, order, tests = {}, {}, {}
	for i, variation in ipairs(Agio.ThemeData.order) do
		variations[variation] = true
		order[variation] = i
	end
	for index, test in ipairs(QA.Catalog) do
		tests[test.id] = index
	end
	local captures, seen = {}, {}
	for _, group in ipairs(Split(body, ";")) do
		local skinText, navText, langText, testText = group:match("^([^/=]+)/([^/=]+)/([^/=]+)=([^/=]+)$")
		if not skinText then
			return nil, "code_invalid"
		end
		local lists = {}
		for i, part in ipairs({
			{ skinText, "+", variations },
			{ navText, "+", NAVS },
			{ langText, "+", LANGS },
			{ testText, ",", tests },
		}) do
			local names, unknown = Names(part[1], part[2], part[3])
			if not names then
				return nil, "code_unknown", unknown
			end
			lists[i] = names
		end
		for _, variation in ipairs(lists[1]) do
			for _, nav in ipairs(lists[2]) do
				for _, lang in ipairs(lists[3]) do
					for _, testId in ipairs(lists[4]) do
						local key = table.concat({ variation, nav, lang, testId }, "/")
						if not seen[key] then
							seen[key] = true
							captures[#captures + 1] = {
								index = tests[testId],
								testId = testId,
								variation = variation,
								nav = nav,
								lang = lang,
								position = #captures + 1,
							}
						end
					end
				end
			end
		end
	end
	if #captures ~= tonumber(count) then
		return nil, "code_incomplete"
	end
	table.sort(captures, function(a, b)
		if a.variation ~= b.variation then
			return order[a.variation] < order[b.variation]
		end
		return a.position < b.position
	end)
	return captures
end
