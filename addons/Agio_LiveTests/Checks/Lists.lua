-- Ready-made list checks for Agio_LiveTests.
-- Group "lists": lists-untouched, lists-changed.
-- Both run on a deep copy of Agio.db through the real Configuration > Auction House window.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety

local function HasFn(tbl, key)
	return type(tbl) == "table" and type(tbl[key]) == "function"
end

--- Walks a frame subtree looking for a widget marked with `_readyLists == mark`.
---@param root table|nil
---@param mark string
---@param seen table|nil
---@return table|nil
local function FindMarked(root, mark, seen)
	if type(root) ~= "table" then
		return nil
	end
	seen = seen or {}
	if seen[root] then
		return nil
	end
	seen[root] = true
	if root._readyLists == mark then
		return root
	end
	if type(root.GetChildren) == "function" then
		local ok, children = pcall(function()
			return { root:GetChildren() }
		end)
		if ok and type(children) == "table" then
			for i = 1, #children do
				local found = FindMarked(children[i], mark, seen)
				if found then
					return found
				end
			end
		end
	end
	return nil
end

--- Collects visible FontString texts inside a frame subtree.
---@param root table|nil
---@param out string[]
---@param seen table|nil
local function CollectTexts(root, out, seen)
	if type(root) ~= "table" then
		return
	end
	seen = seen or {}
	if seen[root] then
		return
	end
	seen[root] = true
	if type(root.IsShown) == "function" and not root:IsShown() then
		return
	end
	if type(root.GetRegions) == "function" then
		local ok, regions = pcall(function()
			return { root:GetRegions() }
		end)
		if ok and type(regions) == "table" then
			for i = 1, #regions do
				local r = regions[i]
				if type(r) == "table" and type(r.GetText) == "function" then
					local okT, txt = pcall(r.GetText, r)
					if okT and type(txt) == "string" and txt ~= "" then
						out[#out + 1] = txt
					end
				end
			end
		end
	end
	if type(root.GetChildren) == "function" then
		local ok, children = pcall(function()
			return { root:GetChildren() }
		end)
		if ok and type(children) == "table" then
			for i = 1, #children do
				CollectTexts(children[i], out, seen)
			end
		end
	end
end

--- Finds the visible confirmation message and its Cancel button inside ConfigWindow.
---@param configFrame table|nil
---@param titleText string|nil
---@param cancelLabel string|nil
---@return boolean shown, string message, table|nil cancelBtn
local function FindConfirmDialog(configFrame, titleText, cancelLabel)
	if type(configFrame) ~= "table" then
		return false, "", nil
	end
	local seen = {}
	local function Walk(node)
		if type(node) ~= "table" or seen[node] then
			return nil
		end
		seen[node] = true
		if type(node.IsShown) == "function" and not node:IsShown() then
			return nil
		end
		local texts = {}
		if type(node.GetRegions) == "function" then
			local ok, regions = pcall(function()
				return { node:GetRegions() }
			end)
			if ok and type(regions) == "table" then
				for i = 1, #regions do
					local r = regions[i]
					if type(r) == "table" and type(r.GetText) == "function" then
						local okT, txt = pcall(r.GetText, r)
						if okT and type(txt) == "string" and txt ~= "" then
							texts[#texts + 1] = txt
						end
					end
				end
			end
		end
		local hasTitle = false
		if titleText and titleText ~= "" then
			for i = 1, #texts do
				if texts[i] == titleText then
					hasTitle = true
					break
				end
			end
		end
		if hasTitle then
			local allTexts = {}
			CollectTexts(node, allTexts, {})
			local msg = table.concat(allTexts, " ")
			local cancelBtn = nil
			local function FindCancel(btnNode, btnSeen)
				if type(btnNode) ~= "table" or btnSeen[btnNode] then
					return nil
				end
				btnSeen[btnNode] = true
				local lbl = btnNode._label
				if type(lbl) == "table" and type(lbl.GetText) == "function" then
					local okL, t = pcall(lbl.GetText, lbl)
					if okL and type(t) == "string" and (t == cancelLabel or t:lower() == "cancel" or t:lower() == "cancelar") then
						return btnNode
					end
				end
				if type(btnNode.GetChildren) == "function" then
					local okC, kids = pcall(function()
						return { btnNode:GetChildren() }
					end)
					if okC and type(kids) == "table" then
						for i = 1, #kids do
							local hit = FindCancel(kids[i], btnSeen)
							if hit then
								return hit
							end
						end
					end
				end
				return nil
			end
			cancelBtn = FindCancel(node, {})
			return { shown = true, msg = msg, cancelBtn = cancelBtn }
		end
		if type(node.GetChildren) == "function" then
			local ok, children = pcall(function()
				return { node:GetChildren() }
			end)
			if ok and type(children) == "table" then
				for i = 1, #children do
					local hit = Walk(children[i])
					if hit then
						return hit
					end
				end
			end
		end
		return nil
	end
	local hit = Walk(configFrame)
	if hit then
		return hit.shown, hit.msg, hit.cancelBtn
	end
	return false, "", nil
end

local function ClickWidget(w)
	if type(w) ~= "table" then
		return false
	end
	if type(w.GetScript) == "function" then
		local onClick = w:GetScript("OnClick")
		if type(onClick) == "function" then
			onClick(w, "LeftButton")
			return true
		end
	end
	if type(w.Click) == "function" then
		w:Click()
		return true
	end
	return false
end

local function GetConfigText(key)
	local agio = _G.Agio
	if agio and agio.UI and type(agio.UI.ConfigText) == "function" then
		local ok, text = pcall(agio.UI.ConfigText, key)
		if ok and type(text) == "string" then
			return text
		end
	end
	return nil
end

local function CheckListsAvailable()
	local agio = _G.Agio
	if not agio then
		return false, "Agio missing"
	end
	local prebuilt = agio.PrebuiltLists
	if not HasFn(prebuilt, "WouldLoseChanges")
		or not HasFn(prebuilt, "Catalog")
		or not HasFn(prebuilt, "Import")
		or not HasFn(prebuilt, "FindList")
	then
		return false, Strings.T("na_version")
	end
	local cw = agio.UI and agio.UI.ConfigWindow
	if not HasFn(cw, "RevealZone") and not HasFn(cw, "SelectPage") then
		return false, Strings.T("na_version")
	end
	if not HasFn(cw, "GetFrame") then
		return false, Strings.T("na_version")
	end
	return true, nil
end

local function OpenReadyListsSection()
	local agio = _G.Agio
	local cw = agio.UI.ConfigWindow
	if agio.UI and HasFn(agio.UI, "OpenConfig") then
		agio.UI.OpenConfig("live_tests")
	end
	local reveal = rawget(cw, "RevealZone")
	if type(reveal) == "function" then
		local okRev, errRev = pcall(reveal, "ah", "cfg_sec_ah_lists")
		if not okRev and agio.Log then
			agio.Log("warn", "live_tests", "config.reveal.failed", tostring(errRev))
		end
	elseif HasFn(cw, "SelectPage") then
		cw.SelectPage("ah", "live_tests")
	end
	local frame = cw.GetFrame()
	if frame and HasFn(frame, "Show") then
		frame:Show()
	end
	return frame
end

local function CloseConfigWindow()
	local agio = _G.Agio
	local cw = agio and agio.UI and agio.UI.ConfigWindow
	if cw and HasFn(cw, "GetFrame") then
		local frame = cw.GetFrame()
		if frame and HasFn(frame, "Hide") then
			frame:Hide()
		end
	end
end

local function LabelOf(list)
	local agio = _G.Agio
	local buyLists = agio and agio.MODULES and agio.MODULES.BuyLists
	if buyLists and HasFn(buyLists, "LabelOf") and list then
		local ok, lbl = pcall(buyLists.LabelOf, list)
		if ok and type(lbl) == "string" and lbl ~= "" then
			return lbl
		end
	end
	return list and tostring(list.name or list.id or "") or ""
end

local function PickCatalogKeys(prebuilt)
	local catalog = prebuilt.Catalog()
	local keys = {}
	for i = 1, #catalog do
		if catalog[i] and type(catalog[i].key) == "string" then
			keys[#keys + 1] = catalog[i].key
		end
	end
	return keys
end

local function RunListsUntouched(_ctx)
	local avail, reason = CheckListsAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local agio = _G.Agio
	local prebuilt = agio.PrebuiltLists
	local keys = PickCatalogKeys(prebuilt)
	local targetKey = keys[1]
	if not targetKey then
		return { status = "na", reason = Strings.T("na_version"), numbers = {} }
	end

	local db = agio.db ---@type table<string, table>
	db.shoppingLists = {}
	db.shoppingListPresets = {}
	prebuilt.Import(db, { targetKey })
	local before = Safety.DeepCopy(prebuilt.FindList(db, targetKey))

	local frame = OpenReadyListsSection()
	local card = FindMarked(frame, targetKey)
	local loadBtn = FindMarked(frame, "load")
	if not card or not loadBtn then
		CloseConfigWindow()
		return { status = "na", reason = Strings.T("na_version"), numbers = { foundCard = card ~= nil, foundLoad = loadBtn ~= nil } }
	end

	ClickWidget(card)
	ClickWidget(loadBtn)

	local resetTitle = GetConfigText("cfg_lists_reset_title")
	local cancelLabel = GetConfigText("cfg_cancel")
	local confirmShown, confirmMsg, cancelBtn = FindConfirmDialog(frame, resetTitle, cancelLabel)
	if confirmShown and cancelBtn then
		ClickWidget(cancelBtn)
	end
	local after = prebuilt.FindList(db, targetKey)
	local equal = Safety.DeepEqual(before, after)
	CloseConfigWindow()

	if confirmShown then
		return {
			status = "fail",
			reason = "Unexpected confirmation shown for untouched list",
			numbers = { confirmShown = true, listEqual = equal, msgLen = #confirmMsg },
		}
	end
	if not equal then
		return {
			status = "fail",
			reason = "Untouched list changed after load",
			numbers = { confirmShown = false, listEqual = false },
		}
	end
	return {
		status = "pass",
		reason = "No question shown and list stayed equal",
		numbers = { confirmShown = false, listEqual = true },
	}
end

local function RunListsChanged(_ctx)
	local avail, reason = CheckListsAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local agio = _G.Agio
	local prebuilt = agio.PrebuiltLists
	local keys = PickCatalogKeys(prebuilt)
	local changedKey = keys[1]
	local untouchedKey = keys[2]
	local missingKey = keys[3]
	if not changedKey or not untouchedKey or not missingKey then
		return { status = "na", reason = Strings.T("na_version"), numbers = {} }
	end

	local db = agio.db ---@type table<string, table>
	db.shoppingLists = {}
	db.shoppingListPresets = {}
	prebuilt.Import(db, { changedKey, untouchedKey })
	local changedList = prebuilt.FindList(db, changedKey)
	local untouchedList = prebuilt.FindList(db, untouchedKey)
	if not changedList or not untouchedList then
		return { status = "fail", reason = "Could not prepare lists copy", numbers = {} }
	end
	changedList.items = changedList.items or {}
	changedList.items[#changedList.items + 1] = { id = 2592 }

	local changedLabel = LabelOf(changedList)
	local untouchedLabel = LabelOf(untouchedList)
	local missingPreset = prebuilt.ByKey and prebuilt.ByKey(missingKey) or nil
	local missingLabel = missingPreset and tostring(missingPreset.name or missingKey) or missingKey

	local beforeLists = Safety.DeepCopy(db.shoppingLists)
	local beforePresets = Safety.DeepCopy(db.shoppingListPresets)

	local frame = OpenReadyListsSection()
	local cardChanged = FindMarked(frame, changedKey)
	local cardUntouched = FindMarked(frame, untouchedKey)
	local cardMissing = FindMarked(frame, missingKey)
	local loadBtn = FindMarked(frame, "load")
	if not cardChanged or not cardUntouched or not cardMissing or not loadBtn then
		CloseConfigWindow()
		return { status = "na", reason = Strings.T("na_version"), numbers = {} }
	end

	ClickWidget(cardChanged)
	ClickWidget(cardUntouched)
	ClickWidget(cardMissing)
	ClickWidget(loadBtn)

	local resetTitle = GetConfigText("cfg_lists_reset_title")
	local cancelLabel = GetConfigText("cfg_cancel")
	local confirmShown, confirmMsg, cancelBtn = FindConfirmDialog(frame, resetTitle, cancelLabel)
	local namesChanged = changedLabel ~= "" and confirmMsg:find(changedLabel, 1, true) ~= nil
	local namesUntouched = untouchedLabel ~= "" and confirmMsg:find(untouchedLabel, 1, true) ~= nil
	local namesMissing = missingLabel ~= "" and confirmMsg:find(missingLabel, 1, true) ~= nil

	local cancelled = false
	if confirmShown and cancelBtn then
		cancelled = ClickWidget(cancelBtn)
	end
	local listsEqual = Safety.DeepEqual(beforeLists, db.shoppingLists)
	local presetsEqual = Safety.DeepEqual(beforePresets, db.shoppingListPresets)
	CloseConfigWindow()

	local nums = {
		confirmShown = confirmShown,
		namesChanged = namesChanged,
		namesUntouched = namesUntouched,
		namesMissing = namesMissing,
		cancelled = cancelled,
		listsEqual = listsEqual,
		presetsEqual = presetsEqual,
	}
	if not confirmShown then
		return { status = "fail", reason = "No confirmation shown for changed list", numbers = nums }
	end
	if not namesChanged then
		return { status = "fail", reason = "Confirmation did not name changed list", numbers = nums }
	end
	if namesUntouched or namesMissing then
		return { status = "fail", reason = "Confirmation named untouched or missing list", numbers = nums }
	end
	if not listsEqual or not presetsEqual then
		return { status = "fail", reason = "Cancel modified lists or presets", numbers = nums }
	end
	return {
		status = "pass",
		reason = "Question named only changed list; cancel kept all",
		numbers = nums,
	}
end

LT.Registry.RegisterGroup({
	name = "lists",
	revision = 1,
	descKey = "desc_group_lists",
	members = { "lists-untouched", "lists-changed" },
})

LT.Registry.RegisterCheck({
	name = "lists-untouched",
	revision = 1,
	digest = "lists-untouched-v1:copy-tick-load-no-confirm-equal",
	group = "lists",
	descKey = "desc_lists_untouched",
	needsScanTurn = false,
	usesDBCopy = true,
	run = RunListsUntouched,
})

LT.Registry.RegisterCheck({
	name = "lists-changed",
	revision = 1,
	digest = "lists-changed-v1:copy-3lists-only-changed-named-cancel-equal",
	group = "lists",
	descKey = "desc_lists_changed",
	needsScanTurn = false,
	usesDBCopy = true,
	run = RunListsChanged,
})
