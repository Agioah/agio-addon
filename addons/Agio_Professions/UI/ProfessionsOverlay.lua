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
		search_mats = { es = "Buscar mats", en = "Search mats" },
		tooltip_cost = { es = "Costo", en = "Cost" },
		tooltip_sale = { es = "Venta", en = "Sale" },
		tooltip_fee = { es = "Comisión AH (%d%%)", en = "AH fee (%d%%)" },
		tooltip_profit = { es = "Ganancia", en = "Profit" },
		tooltip_subrecipes = { es = "Sub-recetas", en = "Sub-recipes" },
		tooltip_no_data = { es = "Sin precio completo", en = "Incomplete price data" },
	})
end

local Overlay = {}
Agio.UI.ProfessionsOverlay = Overlay

-- Weak-key tables prevent mutating Blizzard frames directly (zero taint).
local rowLabels = setmetatable({}, { __mode = "k" })
local hookedBtns = setmetatable({}, { __mode = "k" })
local btnRecipeID = setmetatable({}, { __mode = "k" })

local CACHE_TTL_SEC = 3
local evalCache = {} -- [recipeID] = { at = sec, text = string, keys = table }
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
local configSubscribed = false
---@type Button|nil
local searchMatsBtn = nil
---@type Button|nil
local profitBadge = nil
---@type FontString|nil
local profitBadgeText = nil
---@type table|nil
local activeTree = nil
---@type table<string, boolean>|nil
local activeTreeKeys = nil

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

local function ActiveCutPct()
	local opts = OverlayEvalOptions()
	if opts and tonumber(opts.cutPct) and tonumber(opts.cutPct) > 0 then
		return tonumber(opts.cutPct)
	end
	if Agio.Money and type(Agio.Money.CurrentCutPct) == "function" then
		return tonumber(Agio.Money.CurrentCutPct()) or 5
	end
	return 5
end

--- Builds the breakdown lines shown in the hover/focus tooltip of the title profit badge.
---@param tree table|nil
---@param cutPct number|nil
---@return string[]
function Overlay.BuildBreakdownLines(tree, cutPct)
	if type(tree) ~= "table" then
		return {}
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	local T = Agio.Strings.T
	local costTxt = (tree.craftCost and tree.craftCost > 0) and Agio.Money.FormatCompact(tree.craftCost) or "—"
	local saleTxt = (tree.outputValue and tree.outputValue > 0) and Agio.Money.FormatCompact(tree.outputValue) or "—"
	local lines = { tostring(tree.name or "—") }

	if not tree.complete then
		lines[#lines + 1] = T("prof_overlay", "tooltip_no_data")
	end
	lines[#lines + 1] = T("prof_overlay", "tooltip_cost") .. ": " .. costTxt
	lines[#lines + 1] = T("prof_overlay", "tooltip_sale") .. ": " .. saleTxt
	if tree.saleChannel == "auction" and tree.outputValue and tree.outputValue > 0 and tree.netRevenue then
		local fee = math.max(0, tree.outputValue - tree.netRevenue)
		local pct = tonumber(cutPct) or ActiveCutPct()
		lines[#lines + 1] = T("prof_overlay", "tooltip_fee", pct) .. ": -" .. Agio.Money.FormatCompact(fee)
	end
	local profTxt = CP and CP.FormatProfit(tree) or ""
	lines[#lines + 1] = T("prof_overlay", "tooltip_profit") .. ": " .. (profTxt ~= "" and profTxt or "—")

	if tree.hasCraftableChild and CP and type(CP.FormatTreeLines) == "function" then
		local subLines = CP.FormatTreeLines(tree, 6)
		if #subLines > 0 then
			lines[#lines + 1] = T("prof_overlay", "tooltip_subrecipes") .. ":"
			for i = 1, #subLines do
				lines[#lines + 1] = subLines[i]
			end
		end
	end
	return lines
end

---@param owner Frame
local function ShowProfitTooltip(owner)
	if not activeTree or not owner then
		return
	end
	local lines = Overlay.BuildBreakdownLines(activeTree, ActiveCutPct())
	if #lines > 0 and Theme and Theme.Tooltip and type(Theme.Tooltip.ShowLines) == "function" then
		Theme.Tooltip.ShowLines(owner, lines, "ANCHOR_RIGHT")
	end
end

local function HideProfitTooltip()
	if Theme and Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
		Theme.Tooltip.Hide()
	end
end

local HEADER_CONTROLS = { "FavoriteButton", "RecipeSourceButton", "TrackRecipeCheckBox" }

---@param frame table|nil
---@return number|nil left
---@return number|nil top
---@return number|nil bottom
local function ReadBounds(frame)
	if not frame or type(frame.GetLeft) ~= "function" then
		return nil, nil, nil
	end
	local left = frame:GetLeft()
	local top = type(frame.GetTop) == "function" and frame:GetTop() or nil
	local bottom = type(frame.GetBottom) == "function" and frame:GetBottom() or nil
	return left, top, bottom
end

---@param schematicForm table
---@param badge Button
---@param textFS FontString
local function PositionProfitBadge(schematicForm, badge, textFS)
	local textW = (type(textFS.GetStringWidth) == "function" and textFS:GetStringWidth()) or 0
	local badgeW = math.max(24, math.ceil(textW) + 8)
	badge:ClearAllPoints()
	badge:SetHeight(18)
	badge:SetWidth(badgeW)

	local outputText = schematicForm.OutputText
	if not outputText then
		badge:SetPoint("TOPLEFT", schematicForm, "TOPLEFT", 68, -28)
		return
	end

	local titleLeft, titleTop, titleBottom = ReadBounds(outputText)
	local titleW = (type(outputText.GetStringWidth) == "function" and outputText:GetStringWidth()) or nil
	local formLeft = ReadBounds(schematicForm)
	local formRight = (type(schematicForm.GetRight) == "function" and schematicForm:GetRight()) or nil

	if titleLeft and titleW and titleTop and titleBottom and formRight then
		local rightLimit = formRight - 12
		for i = 1, #HEADER_CONTROLS do
			local ctrl = schematicForm[HEADER_CONTROLS[i]]
			if ctrl and (type(ctrl.IsShown) ~= "function" or ctrl:IsShown()) then
				local cLeft, cTop, cBottom = ReadBounds(ctrl)
				if cLeft and cLeft > titleLeft and cTop and cBottom and cBottom < titleTop and cTop > titleBottom then
					rightLimit = math.min(rightLimit, cLeft - 6)
				end
			end
		end
		local titleRight = titleLeft + titleW
		if (titleRight + 8 + badgeW) <= rightLimit then
			-- From the left edge plus the drawn width: the title's box can be wider than its text.
			badge:SetPoint("LEFT", outputText, "LEFT", titleW + 8, 0)
		else
			-- Long recipe name: place the compact profit cleanly above the title so it never covers game text or controls.
			local maxW = math.max(24, math.floor(rightLimit - (formLeft and math.max(titleLeft, formLeft + 12) or titleLeft)))
			badge:SetWidth(math.min(badgeW, maxW))
			badge:SetPoint("BOTTOMLEFT", outputText, "TOPLEFT", 0, 2)
		end
		return
	end

	badge:SetPoint("LEFT", outputText, "RIGHT", 8, 0)
end

---@param eval table|nil
---@return table<string, boolean>
local function TreeKeys(eval)
	return EvalKeys(eval)
end

--- Shows or hides the search-materials button and the title-adjacent profit badge for the open recipe.
local function UpdateOverlay()
	local pf = _G.ProfessionsFrame ---@cast pf ProfessionsFrameClient
	if pf and type(pf.IsShown) == "function" and not pf:IsShown() then
		return
	end
	local schematicForm = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
	local recipeID = GetSchematicRecipeID(schematicForm)

	if searchMatsBtn then
		searchMatsBtn:SetShown(IsAHOpen() and recipeID ~= nil)
	end

	if not profitBadge or not profitBadgeText then
		return
	end
	if not recipeID then
		activeTree = nil
		activeTreeKeys = nil
		profitBadge:Hide()
		HideProfitTooltip()
		return
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not CP then
		activeTree = nil
		activeTreeKeys = nil
		profitBadge:Hide()
		return
	end

	-- The profit and its sub-recipes come from the output index: wait until the index is ready.
	if not CP.RequestOutputIndex("overlay", UpdateOverlay) then
		profitBadge:Hide()
		return
	end
	local tree = CP.BuildCraftTree and CP.BuildCraftTree(recipeID, OverlayEvalOptions()) or CP.EvaluateRecipe(recipeID, nil, OverlayEvalOptions())
	if not tree then
		activeTree = nil
		activeTreeKeys = nil
		profitBadge:Hide()
		return
	end

	activeTree = tree
	activeTreeKeys = TreeKeys(tree)
	local profTxt = CP.FormatProfit(tree)
	if profTxt == "" then
		profitBadge:Hide()
		return
	end

	profitBadgeText:SetText(profTxt)
	if schematicForm then
		PositionProfitBadge(schematicForm, profitBadge, profitBadgeText)
	end
	profitBadge:Show()
end

local function HookSchematicRefresh(schematicForm, methodName)
	if type(_G.hooksecurefunc) == "function" and type(schematicForm[methodName]) == "function" then
		_G.hooksecurefunc(schematicForm, methodName, function()
			Agio.SafeCall("prof.overlay", "schematic." .. methodName, UpdateOverlay)
		end)
	end
end

---@param pf ProfessionsFrameClient|nil the profession frame
local function TryHookSchematicForm(pf)
	if schematicHooked then
		UpdateOverlay()
		return true
	end
	local schematicForm = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
	if not schematicForm or not _G.CreateFrame then
		return false
	end
	schematicHooked = true

	searchMatsBtn = Agio.Theme.Button.Create(schematicForm, {
		text = Agio.Strings.T("prof_overlay", "search_mats"),
		variant = "small",
		minWidth = 80,
		height = 22,
		onClick = function()
			local rid = GetSchematicRecipeID(schematicForm)
			EmitReagentsSearch(rid, "schematic.searchMats")
		end,
	})
	searchMatsBtn:SetPoint("BOTTOMRIGHT", schematicForm, "BOTTOMRIGHT", -12, 10)
	searchMatsBtn:Hide()

	-- Option A: compact profit badge beside the recipe title with a breakdown tooltip on hover or keyboard focus.
	---@class OverlayProfitBadge: Button
	---@field HasScript (fun(self: Frame, scriptTypeName: string): boolean)|nil
	local badge = _G.CreateFrame("Button", nil, schematicForm) --[[@as OverlayProfitBadge]]
	badge:SetHeight(18)
	badge:SetWidth(40)
	if type(badge.EnableMouse) == "function" then
		badge:EnableMouse(true)
	end
	badge:Hide()

	local badgeFS = Agio.Theme.Text.Create(badge, "text", 10)
	badgeFS:SetPoint("CENTER", badge, "CENTER", 0, 0)
	badgeFS:SetJustifyH("LEFT")
	badgeFS:SetWordWrap(false)

	badge:SetScript("OnEnter", function(self)
		Agio.SafeCall("prof.overlay", "badge.enter", ShowProfitTooltip, self)
	end)
	badge:SetScript("OnLeave", function()
		Agio.SafeCall("prof.overlay", "badge.leave", HideProfitTooltip)
	end)
	if type(badge.HasScript) == "function" then
		if badge:HasScript("OnFocusGained") then
			badge:SetScript("OnFocusGained", function(self)
				Agio.SafeCall("prof.overlay", "badge.focusGained", ShowProfitTooltip, self)
			end)
		end
		if badge:HasScript("OnFocusLost") then
			badge:SetScript("OnFocusLost", function()
				Agio.SafeCall("prof.overlay", "badge.focusLost", HideProfitTooltip)
			end)
		end
	end
	if type(schematicForm.HookScript) == "function" then
		schematicForm:HookScript("OnHide", function()
			HideProfitTooltip()
		end)
	end

	profitBadge = badge
	profitBadgeText = badgeFS

	HookSchematicRefresh(schematicForm, "Init")
	HookSchematicRefresh(schematicForm, "UpdateDetailsStats")
	HookSchematicRefresh(schematicForm, "UpdateAllSlotAllocations")
	UpdateOverlay()
	return true
end

-- A live price moved (Agio.PriceFeed, while the profession frame is open): the cached profits that read it are read again,
-- and the visible rows and title badge are redrawn. keys nil (a Full Scan) forgets every profit.
---@param keys string[]|nil
local function OnPricesChanged(keys)
	local activeDirty = keys == nil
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
		if activeTreeKeys then
			for key in pairs(activeTreeKeys) do
				if set[key] then
					activeDirty = true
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
	if activeDirty then
		UpdateOverlay()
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

	if not configSubscribed and Agio.Events and Agio.Events.On then
		configSubscribed = true
		Agio.Events.On("CONFIG_CHANGED", function(key)
			local HS = Agio.UI and Agio.UI.HubSettings
			if key and HS and type(HS.IsPreference) == "function" and HS.IsPreference(key) then
				Overlay.ClearCache()
				UpdateOverlay()
			end
		end)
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
	activeTree = nil
	activeTreeKeys = nil
end

--- Refreshes the title profit badge and materials search button (no-op while hidden).
Overlay.UpdateOverlay = UpdateOverlay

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
		UpdateOverlay()
		FlushPendingReagentSearch()
	end)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		Overlay.ClearCache()
		UpdateOverlay()
		pendingSearch = nil
	end)
end
