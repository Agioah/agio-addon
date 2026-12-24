-- Item data of the QA tests (development build only). While a test runs, the item functions of Agio.Client (Core/Client.lua,
-- the one access layer the addon reads item data through) answer the sample items from Core/Fixtures.lua: their names in the
-- language shown, their links, icons, quality and the other GetItemInfo fields. A QA screen shows the same item data on every
-- run, in either language.
--
-- The swap is on the fields of Agio.Client only. The client itself (_G.GetItemInfo, the C_Item and ItemLocation tables, the
-- UI frames) is never written to: writing to it, even for a moment, taints the Blizzard UI ("blocked from an action only
-- available to the Blizzard UI"). A non-sample item passes through to the real Agio.Client function, unchanged, and is logged
-- once per test as qa.item.unknown (warn, the id only), so a screen that reads real data shows up in the QA run. The item
-- catalogue does not store an answer for a sample item during a test (its answers would be sample data). Every field swapped
-- here is put back at Teardown by the tester's Swap.
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local ClientItems = {}
QA.ClientItems = ClientItems

local LOG = "qa"

-- The ids already reported by the running test (one warn per id and test).
local reported = {}

--- The item id of a number, an item link, an "item:ID" or "i:ID" string, a numeric string or an item table. nil otherwise.
---@param source any
---@return integer|nil
local function IdOf(source)
	local t = type(source)
	local id
	if t == "number" then
		id = source
	elseif t == "table" then
		id = tonumber(source.itemID)
	elseif t == "string" then
		local text = source:match("item:(%d+)") or source:match("^i:(%d+)") or source:match("^(%d+)$")
		id = tonumber(text)
	end
	return (id and id > 0) and math.floor(id) or nil
end

--- The sample item an argument names (by id, link, item string or name), nil for any other item.
---@param source any
---@return table|nil
local function SampleOf(source)
	local fixtures = QA.Fixtures
	if not fixtures then
		return nil
	end
	if type(source) == "string" and IdOf(source) == nil then
		return fixtures.SampleByName(source)
	end
	local id = IdOf(source)
	return id and fixtures.SampleById(id) or nil
end

--- Reports a non-sample id asked during the test: one warn per id, with the id only.
---@param id integer|nil
local function Unknown(id)
	if not id or reported[id] then
		return
	end
	reported[id] = true
	Agio.Log("warn", LOG, "item.unknown", "QA test asked the client for an item that is not a sample", { itemID = id })
end

--- Wraps a function of Agio.Client: answer(sample) answers a sample item, any other item goes to the real function (and is logged).
---@param orig function
---@param answer fun(sample: table, ...): any
---@return function
local function Answer(orig, answer)
	return function(source, ...)
		local sample = SampleOf(source)
		if sample then
			return answer(sample, ...)
		end
		Unknown(IdOf(source))
		return orig(source, ...)
	end
end

local function ItemInfoAnswer(sample)
	return QA.Fixtures.ItemInfoOf(sample)
end

local function NameAnswer(sample)
	return QA.Fixtures.NameOf(sample)
end

local function IconAnswer(sample)
	return QA.Fixtures.IconOf(sample)
end

local function QualityAnswer(sample)
	return sample.quality
end

local function LinkAnswer(sample)
	return QA.Fixtures.LinkOf(sample)
end

local function InstantAnswer(sample)
	return QA.Fixtures.InstantOf(sample)
end

--- The class and subclass names of the sample tree answer in the language shown; a class without a sample name passes through.
local function ClassNameAnswer(orig)
	return function(classID, ...)
		return QA.Fixtures.ClassName(classID) or orig(classID, ...)
	end
end

local function SubClassNameAnswer(orig)
	return function(classID, subClassID, ...)
		return QA.Fixtures.SubClassName(classID, subClassID) or orig(classID, subClassID, ...)
	end
end

--- A load request of a sample item is not sent: the client's answer would be the client's data.
local function NoRequest(orig)
	return function(source, ...)
		if SampleOf(source) then
			return
		end
		return orig(source, ...)
	end
end

--- The catalogue does not store the client's answer for a sample item while a test runs (it would store sample data).
local function CatalogGuard(orig)
	return function(itemID, success)
		local id = IdOf(itemID)
		if id and QA.Fixtures.SampleById(id) then
			Agio.Log("debug", LOG, "item.answer_dropped", "Client answer for a sample item not stored during a QA test",
				{ itemID = id })
			return
		end
		return orig(itemID, success)
	end
end

--- Swaps owner[key] for make(owner[key]) through swap, when the owner has the function.
---@param swap fun(owner: table, key: any, value: any)
---@param owner any
---@param key string
---@param make fun(orig: function): function
local function Replace(swap, owner, key, make)
	if type(owner) ~= "table" or type(owner[key]) ~= "function" then
		return 0
	end
	swap(owner, key, make(owner[key]))
	return 1
end

--- Puts the QA item data in place. Called by the tester (QA.RunTest) after the previous test was torn down. swap is the
--- tester's Swap: it keeps the real value for Teardown. Returns the number of Agio.Client functions swapped.
---@param swap fun(owner: table, key: any, value: any)
---@return integer swapped
function ClientItems.Install(swap)
	reported = {}
	if not QA.Fixtures then
		return 0
	end
	local client = Agio.Client
	local n = 0
	n = n + Replace(swap, client, "GetItemInfo", function(orig) return Answer(orig, ItemInfoAnswer) end)
	n = n + Replace(swap, client, "GetItemNameByID", function(orig) return Answer(orig, NameAnswer) end)
	n = n + Replace(swap, client, "GetItemIconByID", function(orig) return Answer(orig, IconAnswer) end)
	n = n + Replace(swap, client, "GetItemQualityByID", function(orig) return Answer(orig, QualityAnswer) end)
	n = n + Replace(swap, client, "GetItemLinkByID", function(orig) return Answer(orig, LinkAnswer) end)
	n = n + Replace(swap, client, "GetItemLinkOf", function(orig) return Answer(orig, LinkAnswer) end)
	n = n + Replace(swap, client, "GetItemInfoInstant", function(orig) return Answer(orig, InstantAnswer) end)
	n = n + Replace(swap, client, "RequestLoadItemDataByID", NoRequest)
	n = n + Replace(swap, client, "GetItemClassInfo", ClassNameAnswer)
	n = n + Replace(swap, client, "GetItemSubClassInfo", SubClassNameAnswer)
	local catalog = Agio.ItemCatalog
	n = n + Replace(swap, catalog, "OnItemDataLoadResult", CatalogGuard)
	-- The auction categories the Buy list offers: the prototype's tree in the language shown, not the client's list (the
	-- client's answer is not sample data). The tester restores Agio.AH.Query.GetCategories at Teardown.
	local query = Agio.AH and Agio.AH.Query
	n = n + Replace(swap, query, "GetCategories", function()
		return function() return QA.Fixtures.CategoryTree() end
	end)
	Agio.Log("debug", LOG, "item.install", "QA item data in place", { functions = n })
	return n
end

--- The ids reported by the running test (offline tests read it; the tester clears it at the next Install).
---@return table<integer, boolean>
function ClientItems.Reported()
	return reported
end
