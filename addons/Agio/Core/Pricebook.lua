local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.Pricebook: the registry of the Agio Sync tables. Agio Sync writes its price files into the addon folder that owns
-- them: Agio_Prices (pricebook_active, pricebook_status, pricebook_extras), Agio_History (pricebook_history),
-- Agio_Houses (pricebook_houses) and Agio_Realms (pricebook_realm_1..3). Each addon has its own addon namespace, so a
-- table loaded by one addon is not visible to another: the Publish file of each folder hands its tables to this
-- registry with Set, and every reader asks Get.
-- A table that is not published (its addon is not loaded) is nil, and the reader has no figure from that file.

local Pricebook = {}
Agio.Pricebook = Pricebook

-- The kinds the registry holds. Anything else is refused.
local KINDS = { active = true, status = true, extras = true, history = true, houses = true, realms = true }

-- The published table of each kind.
local tables = {}

-- The number of rows of a published table, for the log: the item rows of the pricebook and of the history, the rows of all
-- houses of the houses file. nil for a table with no rows to count (the status and the extras).
---@param kind string
---@param tbl table
---@return integer|nil
local function CountRows(kind, tbl)
	local n = 0
	if kind == "active" then
		local data = tbl.items and tbl.items.data
		if type(data) ~= "table" then
			return 0
		end
		for _ in pairs(data) do
			n = n + 1
		end
		return n
	end
	if kind == "history" then
		if type(tbl.items) ~= "table" then
			return 0
		end
		for _ in pairs(tbl.items) do
			n = n + 1
		end
		return n
	end
	if kind == "houses" and type(tbl.houses) == "table" then
		for _, house in pairs(tbl.houses) do
			if type(house) == "table" and type(house.data) == "table" then
				for _ in pairs(house.data) do
					n = n + 1
				end
			end
		end
		return n
	end
	if kind == "realms" then
		for _, book in pairs(tbl) do
			if type(book) == "table" and type(book.houses) == "table" then
				for _, house in pairs(book.houses) do
					if type(house) == "table" and type(house.data) == "table" then
						for _ in pairs(house.data) do
							n = n + 1
						end
					end
				end
			end
		end
		return n
	end
	return nil
end

--- Publishes one Agio Sync table (the one of its addon namespace). A table replaces the one of its kind. Logs the publish with
--- its row count when it has one, and fires PRICEBOOK_PUBLISHED with { kind } so the caches and the open windows can refresh.
--- Nothing is published for a value that is not a table.
---@param kind string  "active" | "status" | "extras" | "history" | "houses" | "realms"
---@param tbl any
---@return boolean published
function Pricebook.Set(kind, tbl)
	if not KINDS[kind] then
		Agio.Log("warn", "pricebook", "kind.unknown", "Unknown pricebook kind: nothing published", { kind = tostring(kind) })
		return false
	end
	if type(tbl) ~= "table" then
		return false
	end
	tables[kind] = tbl
	Agio.Log("info", "pricebook", "published", "Agio Sync table published", { kind = kind, rows = CountRows(kind, tbl) })
	Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = kind })
	return true
end

--- The published table of one kind, or nil while its addon has not published it.
---@param kind string
---@return table|nil
function Pricebook.Get(kind)
	if not KINDS[kind] then
		return nil
	end
	return tables[kind]
end

--- Offline tests only: forgets every published table.
function Pricebook.ResetForTests()
	tables = {}
end

return Pricebook
