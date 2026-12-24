local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
local Theme = Agio.Theme

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("prof_overlay", {
		reagent_open_ah = {
			es = "Abre la casa de subastas para buscar %d materiales.",
			en = "Open the Auction House to search for %d materials.",
		},
		craft_summary = { es = "Crafteo: %s · AH: %s · Ganancia: %s", en = "Craft: %s · AH: %s · Profit: %s" },
		search_mats = { es = "Buscar mats", en = "Search mats" },
	})
end

local Overlay = {}
Agio.UI.ProfessionsOverlay = Overlay

-- Weak-key tables prevent mutating Blizzard frames directly (zero taint).
local rowLabels = setmetatable({}, { __mode = "k" })
local hookedBtns = setmetatable({}, { __mode = "k" })
local btnRecipeID = setmetatable({}, { __mode = "k" })

local CACHE_TTL_SEC = 3
local evalCache = {} -- [recipeID] = { at = sec, text = string }
-- The parts of Blizzard's profession frame the overlay reads (the names are the client's).
---@class ProfessionsFrameClient: Frame
---@field CraftingPage ProfessionsCraftingPageClient|nil

---@class ProfessionsCraftingPageClient
---@field SchematicForm table|nil
---@field RecipeList ProfessionsRecipeListClient|nil

---@class ProfessionsRecipeListClient
---@field ScrollBox table|nil

local scrollBoxHooked = false
local priceFeedSubscribed = false
local recipeScrollBox = nil ---@type table|nil the recipe list of the profession frame (its visible rows show the profit)
local schematicHooked = false
---@type Button|nil
local searchMatsBtn = nil
---@type Frame|nil
local craftSummaryBox = nil
---@type FontString|nil
local craftSummaryTitle = nil
local craftTreeLines = {}

local pendingSearch = nil -- reagent search waiting for the AH to open

-- The overlay's profit uses the same price rules as the advisor window (Professions configuration page).
---@return table? options the profit evaluation options (nil while the advisor model is not loaded)
local function OverlayEvalOptions()
	local model = Agio.MODULES and Agio.MODULES.AdvisorModel
	return model and model.PriceOptions() or nil
end

---@return number
local function NowSec()	return (_G.GetTime and _G.GetTime()) or 0
end

---@return boolean true while the Auction House session is open (Agio.AH.Gate)
local function IsAHOpen()
	return Agio.AH.Gate.IsAHOpen() == true
end

---@param recipeID number|nil
---@param sourceEvt string|nil
local function EmitReagentsSearch(recipeID, sourceEvt)
	if not recipeID or recipeID <= 0 then
		return
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not CP then
		return
	end
	local eval = CP.EvaluateRecipe(recipeID, nil, OverlayEvalOptions())
	if not eval or type(eval.reagents) ~= "table" or #eval.reagents == 0 then
		return
	end
	Agio.Log("info", "prof.overlay", sourceEvt or "recipe.search", "Profession reagent search emitted", {
		recipeID = recipeID,
		recipe = eval.name,
		reagents = #eval.reagents,
	})
	local payload = {
		recipeID = recipeID,
		name = eval.name,
		reagents = eval.reagents,
	}
	if not Agio.Events or not Agio.Events.Emit then
		return
	end
	if IsAHOpen() then
		Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", payload)
		return
	end
	-- AH closed: keep the search ready and run it the moment the player opens the AH.
	pendingSearch = payload
	Agio.Log("info", "prof.overlay", "search.parked", "Reagent search parked until the AH opens", {
		recipeID = recipeID,
		reagents = #eval.reagents,
	})
	Agio.Kit.Notify(Agio.Strings.T("prof_overlay", "reagent_open_ah", #eval.reagents), "info")
end

--- Sends the reagent search that waited for the Auction House to open.
local function FlushPendingReagentSearch()
	if not pendingSearch then
		return
	end
	if not IsAHOpen() then
		return
	end
	local payload = pendingSearch
	pendingSearch = nil
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", payload)
	end
end

-- The item keys a profit evaluation reads: its output item and its reagents (the keys the prices are read with).
---@param eval table|nil
---@return table<string, boolean>
local function EvalKeys(eval)
	local keys = {}
	if type(eval) ~= "table" then
		return keys
	end
	local out = tonumber(eval.outputItemID)
	if out and out > 0 then
		keys["i:" .. tostring(out)] = true
	end
	for _, r in ipairs(eval.reagents or {}) do
		local key = type(r.itemKey) == "string" and r.itemKey or ("i:" .. tostring(r.itemID))
		keys[key] = true
	end
	return keys
end

---@param recipeID number
---@return string|nil
local function GetCachedProfitText(recipeID)
	local now = NowSec()
	local cached = evalCache[recipeID]
	if cached and (now - cached.at) < CACHE_TTL_SEC then
		return cached.text
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not CP then
		return ""
	end
	local eval = CP.EvaluateRecipe(recipeID, nil, OverlayEvalOptions())
	local text = CP.FormatProfit(eval)
	evalCache[recipeID] = { at = now, text = text, keys = EvalKeys(eval) }
	return text
end

---@param btn table
---@return table label
local function GetOrCreateRowLabel(btn)
	local fs = rowLabels[btn]
	if fs then
		return fs
	end
	fs = btn:CreateFontString(nil, "OVERLAY")
	Agio.Theme.Text.Apply(fs, "text", 10)
	fs:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
	fs:SetJustifyH("RIGHT")
	fs:SetWordWrap(false)
	rowLabels[btn] = fs
	return fs
end

---@param elem table
---@return number|nil
local function ExtractRowRecipeID(elem)
	if type(elem) ~= "table" then
		return nil
	end
	local data = nil
	if type(elem.GetElementData) == "function" then
		data = elem:GetElementData()
	elseif type(elem.GetData) == "function" then
		data = elem:GetData()
	elseif type(elem.data) == "table" then
		data = elem.data
	end
	local info = (type(data) == "table" and data.recipeInfo) or elem.recipeInfo
	if type(info) == "table" then
		local id = tonumber(info.recipeID)
		if id and id > 0 then
			return id
		end
	end
	return nil
end

---@param btn table
local function OnRecipeRowClick(btn)
	local modHeld = (_G.IsAltKeyDown and _G.IsAltKeyDown()) or (_G.IsShiftKeyDown and _G.IsShiftKeyDown())
	if not modHeld then
		return
	end
	EmitReagentsSearch(btnRecipeID[btn], "recipe.modClick")
end

---@param btn table
local function UpdateRow(btn)
	if not btn then
		return
	end
	local recipeID = ExtractRowRecipeID(btn)
	if not recipeID then
		btnRecipeID[btn] = nil
		local existing = rowLabels[btn]
		if existing then
			existing:Hide()
		end
		return
	end

	btnRecipeID[btn] = recipeID
	if not hookedBtns[btn] and type(btn.HookScript) == "function" then
		hookedBtns[btn] = true
		btn:HookScript("OnClick", function(self)
			Agio.SafeCall("prof.overlay", "row.click", OnRecipeRowClick, self)
		end)
	end

	local text = GetCachedProfitText(recipeID)
	local fs = GetOrCreateRowLabel(btn)
	if text ~= "" then
		fs:SetText(text)
		fs:Show()
	else
		fs:Hide()
	end
end

---@param schematicForm table|nil
---@return number|nil
local function GetSchematicRecipeID(schematicForm)
	if not schematicForm or type(schematicForm.GetRecipeInfo) ~= "function" then
		return nil
	end
	local ok, info = Agio.SafeCall("prof.overlay", "schematic.recipeInfo", schematicForm.GetRecipeInfo, schematicForm)
	if ok and type(info) == "table" then
		local id = tonumber(info.recipeID)
		if id and id > 0 then
			return id
		end
	end
	return nil
end

--- Shows or hides the search-materials button for the open recipe.
local function UpdateSearchMatsButton()
	local pf = _G.ProfessionsFrame ---@cast pf ProfessionsFrameClient
	local schematicForm = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
	local recipeID = GetSchematicRecipeID(schematicForm)

	if searchMatsBtn then
		searchMatsBtn:SetShown(IsAHOpen() and recipeID ~= nil)
	end

	if not craftSummaryBox or not craftSummaryTitle then
		return
	end
	if not recipeID then
		craftSummaryBox:Hide()
		return
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not CP then
		craftSummaryBox:Hide()
		return
	end

	-- The summary follows the sub-recipes, which come from the output index: it fills in once the index is ready.
	if not CP.RequestOutputIndex("overlay", UpdateSearchMatsButton) then
		craftSummaryBox:Hide()
		return
	end
	local tree = CP.BuildCraftTree and CP.BuildCraftTree(recipeID, OverlayEvalOptions()) or CP.EvaluateRecipe(recipeID, nil, OverlayEvalOptions())
	if not tree then
		craftSummaryBox:Hide()
		return
	end

	local costTxt = (tree.craftCost and tree.craftCost > 0) and Agio.Money.FormatCompact(tree.craftCost) or "—"
	local ahTxt = (tree.outputValue and tree.outputValue > 0) and Agio.Money.FormatCompact(tree.outputValue) or "—"
	local profTxt = CP.FormatProfit(tree)
	if profTxt == "" then profTxt = "—" end
	craftSummaryTitle:SetText(Agio.Strings.T("prof_overlay", "craft_summary", costTxt, ahTxt, profTxt))

	local lines = (tree.hasCraftableChild and CP.FormatTreeLines) and CP.FormatTreeLines(tree, 6) or {}
	for i = 1, 6 do
		local fs = craftTreeLines[i]
		if fs then
			if lines[i] then
				fs:SetText(lines[i])
				fs:Show()
			else
				fs:Hide()
			end
		end
	end
	local boxH = 22 + (#lines > 0 and (#lines * 13 + 6) or 0)
	craftSummaryBox:SetHeight(boxH)
	craftSummaryBox:Show()
end

---@param pf ProfessionsFrameClient|nil the profession frame
local function TryHookSchematicForm(pf)
	if schematicHooked then
		UpdateSearchMatsButton()
		return true
	end
	local schematicForm = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
	if not schematicForm or not _G.CreateFrame then
		return false
	end
	schematicHooked = true

	searchMatsBtn = Agio.Theme.Button.Create(schematicForm, {
		text = Agio.Strings.T("prof_overlay", "search_mats"),
		width = 90,
		height = 20,
		onClick = function()
			local rid = GetSchematicRecipeID(schematicForm)
			EmitReagentsSearch(rid, "schematic.searchMats")
		end,
	})
	searchMatsBtn:SetPoint("TOPRIGHT", schematicForm, "TOPRIGHT", -12, -10)
	searchMatsBtn:Hide()

	-- Compact live craft summary + recursive sub-recipe tree in the lower free area of SchematicForm
	-- (above Create/Create All buttons, below Reagents, never overlapping recipe title or rank bar).
	local box = _G.CreateFrame("Frame", nil, schematicForm)
	box:SetHeight(22)
	box:SetPoint("BOTTOMLEFT", schematicForm, "BOTTOMLEFT", 16, 48)
	box:SetPoint("BOTTOMRIGHT", schematicForm, "BOTTOMRIGHT", -16, 48)
	Theme.Paint(box, "inset")
	box:Hide()

	local sumFS = Agio.Theme.CreateText(box, "text", 10)
	sumFS:SetPoint("TOPLEFT", 6, -5)
	sumFS:SetPoint("TOPRIGHT", -6, -5)
	sumFS:SetJustifyH("LEFT")
	sumFS:SetWordWrap(false)

	for i = 1, 6 do
		local lineFS = (Agio.Theme and Agio.Theme.CreateText)
			and Agio.Theme.CreateText(box, "dim", 9)
			or Agio.Theme.Text.Create(box, "dim", 9)
		lineFS:SetPoint("TOPLEFT", 8, -20 - ((i - 1) * 13))
		lineFS:SetPoint("TOPRIGHT", -6, -20 - ((i - 1) * 13))
		lineFS:SetJustifyH("LEFT")
		lineFS:SetWordWrap(false)
		lineFS:Hide()
		craftTreeLines[i] = lineFS
	end

	craftSummaryBox = box
	craftSummaryTitle = sumFS

	if type(_G.hooksecurefunc) == "function" and type(schematicForm.Init) == "function" then
		_G.hooksecurefunc(schematicForm, "Init", function()
			Agio.SafeCall("prof.overlay", "schematic.init", UpdateSearchMatsButton)
		end)
	end
	UpdateSearchMatsButton()
	return true
end

-- A live price moved (Agio.PriceFeed, while the profession frame is open): the cached profits that read it are read again,
-- and the visible rows are redrawn. keys nil (a Full Scan) forgets every profit.
---@param keys string[]|nil
local function OnPricesChanged(keys)
	if keys == nil then
		evalCache = {}
	else
		local set = {}
		for i = 1, #keys do
			set[keys[i]] = true
		end
		for recipeID, entry in pairs(evalCache) do
			for key in pairs(entry.keys or {}) do
				if set[key] then
					evalCache[recipeID] = nil
					break
				end
			end
		end
	end
	if recipeScrollBox and type(recipeScrollBox.ForEachFrame) == "function" then
		Agio.SafeCall("prof.overlay", "prices.update", function()
			recipeScrollBox:ForEachFrame(UpdateRow)
		end)
	end
end

--- Hooks the profession frame once it exists.
local function TryHookProfessionsFrame()
	local pf = _G.ProfessionsFrame ---@cast pf ProfessionsFrameClient
	if not pf then
		return false
	end
	TryHookSchematicForm(pf)

	if not priceFeedSubscribed then
		priceFeedSubscribed = true
		-- Subscribed once, with the profession frame: it is open while the profits show.
		Agio.PriceFeed.Subscribe("professions.overlay", { frame = pf, interval = 0.5, onChange = OnPricesChanged })
	end

	if scrollBoxHooked then
		return true
	end
	local scrollBox = pf.CraftingPage and pf.CraftingPage.RecipeList and pf.CraftingPage.RecipeList.ScrollBox
	if not scrollBox or type(_G.hooksecurefunc) ~= "function" then
		return false
	end

	recipeScrollBox = scrollBox
	scrollBoxHooked = true
	_G.hooksecurefunc(scrollBox, "Update", function(sb)
		if not sb or type(sb.ForEachFrame) ~= "function" then
			return
		end
		Agio.SafeCall("prof.overlay", "scrollBox.update", function()
			sb:ForEachFrame(UpdateRow)
		end)
	end)

	Agio.Log("info", "prof.overlay", "hook.installed", "ProfessionsFrame ScrollBox hooked")
	return true
end

--- Forgets the cached profit texts.
function Overlay.ClearCache()
	evalCache = {}
end

Agio.OnReady(function()
	TryHookProfessionsFrame()
end)

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName == "Blizzard_Professions" then
			TryHookProfessionsFrame()
		end
	end)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", function()
		-- The profit texts depend on the cut of the open house (Auto): they are read again, not kept from the closed house.
		Overlay.ClearCache()
		UpdateSearchMatsButton()
		FlushPendingReagentSearch()
	end)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		Overlay.ClearCache()
		UpdateSearchMatsButton()
		pendingSearch = nil
	end)
end
