-- BuyQueries: the auction queries of the Buy tab. Every query goes through the request gate: one it refuses for now waits in the
-- gate's one slot, with the waiting label on, and is sent on readiness. It also owns the tab's loading label, the timed search
-- of the open item and the search of the materials of a recipe, one item at a time. It draws nothing: the view gives it these
-- functions (`V`):
--   V.IsShown(), V.BrowseMode()       the view is on screen; no auction house is open (Ver subasta)
--   V.PriceRefresh()                  the price refresh of the list (PriceRefresh), nil until it is created
--   V.OnLabel(on), V.OnLabelHidden()  the loading label changed; it was hidden
--   V.OnBrowseLost()                  the waiting query of a list was dropped
--   V.ClearNote()                     a new search of the open item: the note of the last one goes
--   V.OnSearchSent(itemKey)           the search of the open item was sent
--   V.OnMaterialsStart()              a materials search replaces the list on screen
--   V.BuildMaterialRow(entry), V.ShowMaterials(rows), V.RenderItems(), V.OpenMaterial(key)
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BuyQueries = {}
Agio.MODULES.BuyQueries = BuyQueries

local function Text(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

---@class AHBuyQueries
---@field EmitLoading fun(active: boolean, text: string|nil, current: number|nil, max: number|nil)
---@field EmitRefreshProgress fun()
---@field HideLoading fun()
---@field SetLoadingLabel fun(text: string) a label without a hide timer
---@field RunQuery fun(kind: string, label: string, fn: function|nil, timing: table|nil, opts: table|nil): string
---@field RunSearchTimed fun(trigger: string, itemKey: any, label: string|nil, keepNote: boolean|nil): string
---@field CancelParkedBrowse fun(reason: string, keep: table|nil): boolean
---@field MaterialsRunning fun(): boolean
---@field ResetMaterials fun() a new list: the queue and the rows of the materials search go
---@field StopMaterials fun()
---@field CancelMaterials fun()
---@field SearchMaterials fun(payload: table): boolean
---@field TakeMaterialsAnswer fun(): boolean a search answer was the one the sequence waits for
---@field MergeMaterials fun(fresh: table[]): table[] the rows, with the counts and prices of a browse answer

---@param V table the view's functions (see the top of the file)
---@return AHBuyQueries
function BuyQueries.New(V)
	-- The loading label is AHFrame's bottom status bar (it never overlays the offers grid).
	local loadingSeq = 0
	-- `current` and `max` (optional) draw a filling bar with the text (the price refresh's progress).
	local function EmitLoading(active, text, current, max)
		V.OnLabel(active == true)
		if Agio.UI and Agio.UI.AHFrame and type(Agio.UI.AHFrame.SetLoading) == "function" then
			Agio.UI.AHFrame.SetLoading(active == true, text, current, max)
		elseif Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_LOADING_STATE", active == true, text, current, max)
		end
	end

	-- The bar of the price refresh while it runs: "Actualizando precios 12/50" with its filling bar.
	local function EmitRefreshProgress()
		local refresh = V.PriceRefresh()
		if not refresh then return end
		local done, total = refresh.Progress()
		EmitLoading(true, Text("refresh_progress", done, total), done, total)
	end

	local function HideLoading()
		loadingSeq = loadingSeq + 1
		-- A search answer ends its own loading label, not the price refresh's bar while the refresh still runs.
		local refresh = V.PriceRefresh()
		if refresh and refresh.IsRunning() then
			EmitRefreshProgress()
			return
		end
		EmitLoading(false, nil)
		V.OnLabelHidden()
	end

	local function ShowLoading(labelText)
		loadingSeq = loadingSeq + 1
		local mySeq = loadingSeq
		EmitLoading(true, labelText or Text("ah_loading"))
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(4.0, function()
				if mySeq == loadingSeq then
					HideLoading()
				end
			end)
		end
	end

	local ReagentSearch = Agio.MODULES.ReagentSearch
	local reagentSearch = nil
	-- The sequence: the materials to search, the step that waits for its answer and the rows of the list.
	local listQueue = {}
	local listQueueIdx = 0
	local listAccum = {}
	local Refusal = Agio.Enums.PurchaseRefusal
	local Gate = Agio.AH.Gate
	local SearchTiming = Agio.MODULES.SearchTiming
	-- Browsing queries of the Buy tab. The request gate holds a query it refused for now (throttle or a purchase in flight)
	-- in its one slot: a held query shows the waiting label, never a toast, and is sent again on readiness through the same
	-- gate (no timer here). A newer player action replaces the held query.

	-- Shows a loading label without a hide timer. Bumping loadingSeq cancels the hide timer of an earlier ShowLoading.
	local function SetLoadingLabel(text)
		loadingSeq = loadingSeq + 1
		EmitLoading(true, text)
	end

	-- A held step of the materials sequence stops the sequence with it. (The sequence never sends while the view is hidden.)
	local function StopMaterials()
		if reagentSearch then
			reagentSearch.active = false
			reagentSearch.awaiting = false
		end
	end

	local function IsDismissal(reason)
		return reason == Refusal.REPLACED or reason == Refusal.CANCELLED or reason == Refusal.AH_CLOSED
	end

	-- The handlers of a held query: the browsing log names, the waiting label, and the one toast of a query that fails on readiness.
	-- `timing` is the search-timing record of a selected-item search (nil for every other query).
	local function ParkHandlers(kind, label, timing, sentHook)
		return {
			onSent = function(info)
				Agio.Log("info", "ah.buy", "browse.retry", "Parked browsing query sent on readiness", {
					kind = kind, outcome = "sent", attempts = info.attempts, waitedSec = info.waitedSec,
				})
				if timing and timing.trigger == "r" then
					Agio.Log("info", "ah.buy", "search.r.sent", "R search sent on readiness", {
						attempts = info.attempts, waitedSec = info.waitedSec,
					})
				end
				SearchTiming.Park(timing, nil, info.attempts)
				-- An item search may get no answer: its label ends by itself. The other lists are always answered.
				if kind == "search" then
					ShowLoading(label)
				else
					SetLoadingLabel(label)
				end
				if sentHook then sentHook() end
			end,
			onRefused = function(reason, info)
				Agio.Log("info", "ah.buy", "browse.retry", "Parked browsing query refused again", {
					kind = kind, outcome = "refused", attempts = info.attempts, reason = reason,
				})
				SearchTiming.Park(timing, reason, info.attempts)
			end,
			onDrop = function(reason, info)
				if kind == "list_term" then
					StopMaterials()
				end
				SearchTiming.Lost(timing, info.timeout and "park_timeout" or reason)
				if kind == "browse" then
					V.OnBrowseLost()
				end
				if info.cancelled or IsDismissal(reason) then
					Agio.Log("info", "ah.buy", "browse.retry.cancelled", "Parked browsing query dropped", {
						kind = kind, reason = reason, attempts = info.attempts, waitedSec = info.waitedSec,
					})
					HideLoading()
				else
					Agio.Log("warn", "ah.buy", "browse.retry", "Parked browsing query failed on readiness", {
						kind = kind, outcome = "failed", attempts = info.attempts,
						reason = reason or Refusal.CALL_FAILED, waitedSec = info.waitedSec,
					})
					HideLoading()
					if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
						-- A wait that ended (the hard timeout, or a retry still refused) shows the wait's own refusal text.
						local waited = reason == Refusal.THROTTLED or reason == Refusal.BUSY
						Agio.Kit.ShowRefusal(waited and reason or Refusal.CALL_FAILED)
					end
				end
			end,
		}
	end

	-- Sends one query through the request gate. A refusal by the throttle or by a purchase in flight parks it in the one
	-- slot (a newer query replaces it, so a query is never sent twice). Any other refusal is one toast. Returns "sent",
	-- "parked" or "refused". A sent query shows its loading label (the existing hide timer).
	-- `opts.automatic` marks a query nobody asked for at this moment (a reload): it queues behind a waiting player request
	-- (Gate.HasWaitingUser) and never replaces one; `opts.itemKey` lets the gate drop it when that request searches the same item.
	local function RunQuery(kind, label, fn, timing, opts)
		if not fn then
			return "refused"
		end
		-- Browse mode has no auction house open: no query is attempted (the gate would refuse it as well).
		if V.BrowseMode() then
			Agio.Log("warn", "ah.buy", "browse.query_refused", "Auction query not attempted: the window is in browse mode", {
				kind = kind,
			})
			return "refused"
		end
		opts = opts or {}
		local sent, reason
		if opts.automatic and Gate.HasWaitingUser() then
			sent, reason = false, Refusal.BUSY
		else
			sent, reason = fn()
		end
		if sent ~= false then
			ShowLoading(label)
			if opts.onSent then opts.onSent() end
			return "sent"
		end
		if reason == Refusal.THROTTLED or reason == Refusal.BUSY then
			local handlers = ParkHandlers(kind, label, timing, opts.onSent)
			handlers.automatic = opts.automatic == true
			handlers.itemKey = opts.itemKey
			Gate.ParkUser(kind, reason, fn, handlers)
			SearchTiming.Park(timing, reason, 1)
			Agio.Log("info", "ah.buy", "browse.parked", "Browsing query parked until the auction house is ready", {
				kind = kind, reason = reason, attempts = 1,
			})
			SetLoadingLabel(Text("browse_waiting"))
			return "parked"
		end
		SearchTiming.Lost(timing, reason or Refusal.CALL_FAILED)
		HideLoading()
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(reason or Refusal.CALL_FAILED)
		end
		return "refused"
	end

	-- A search of the selected item, timed (ah-search-timing). The trigger is select, r, purchase_reload or fullscan_reload.
	-- `label` is the status shown while it waits or runs (default: the blocking "Loading offers"); a select over offers
	-- already on screen passes the non-blocking "updating" mark.
	-- `keepNote`: the grid's note stays (the search OfferCheck repeats while the note says it waits).
	local function RunSearchTimed(trigger, itemKey, label, keepNote)
		local timing = SearchTiming.Begin(trigger, itemKey)
		-- A new search clears the note of the last one. Once it is really sent, OfferCheck watches it for an answer.
		if not keepNote then
			V.ClearNote()
		end
		local status = RunQuery("search", label or Text("loading_offers"), SearchTiming.Wrap(timing, function()
			return Agio.AH.Query.SearchItem(itemKey, "buy")
		end), timing, {
			automatic = trigger == "purchase_reload" or trigger == "fullscan_reload",
			itemKey = itemKey,
			onSent = function()
				V.OnSearchSent(itemKey)
			end,
		})
		if status == "parked" and trigger == "r" then
			Agio.Log("info", "ah.buy", "search.r.parked", "R search refused by the client: parked until it is ready", {
				kind = "search",
			})
		end
		return status
	end

	-- Cancels the held query of the Buy tab. `keep` names the kinds that stay: buy (a purchase the player made).
	local function CancelParkedBrowse(reason, keep)
		keep = keep or {}
		return Gate.CancelUser(reason, function(kind) return not keep[kind] end)
	end

	local payloadSole = nil
	local soleKey = nil

	local function ReagentEntries()
		if ReagentSearch and type(ReagentSearch.BuildQueue) == "function" then
			return ReagentSearch.BuildQueue
		end
		return function(payload)
			local out = {}
			if type(payload) ~= "table" or type(payload.reagents) ~= "table" then
				return out
			end
			for i = 1, #payload.reagents do
				local r = payload.reagents[i]
				local id = r and (tonumber(r.itemID) or (type(r.itemKey) == "table" and tonumber(r.itemKey.itemID)))
				if id and id > 0 then
					out[#out + 1] = { itemID = id, itemKey = "i:" .. tostring(id), name = r.name, qty = tonumber(r.qty) or 1 }
				end
			end
			return out
		end
	end

	local function StartNextQueued()
		if not reagentSearch or not reagentSearch.active then
			return
		end
		-- The sequence sends only while the Buy view is on screen. Its safety timer and its answers call this step too, so
		-- a hidden view ends the sequence here, before anything is sent (a tab change or the window closing).
		if not V.IsShown() then
			Agio.Log("info", "ah.buy", "reagent_search.stopped", "Materials search stopped: the Buy view is hidden", {
				idx = listQueueIdx, total = #listQueue,
			})
			StopMaterials()
			listQueue = {}
			listQueueIdx = 0
			HideLoading()
			return
		end
		if listQueueIdx >= #listQueue then
			listQueue = {}
			listQueueIdx = 0
			if reagentSearch.active then
				reagentSearch.active = false
				reagentSearch.awaiting = false
				if payloadSole and soleKey then
					V.OpenMaterial(soleKey)
				end
			end
			HideLoading()
			return
		end
		listQueueIdx = listQueueIdx + 1
		local entry = listQueue[listQueueIdx]
		if not entry then
			HideLoading()
			return
		end
		-- Search by item ID, never by name: placeholder names ("Item #x") are not searchable.
		local itemKey = (type(entry.itemKey) == "table" and entry.itemKey)
			or (Agio.AH.Api.MakeItemKey and Agio.AH.Api.MakeItemKey(entry.itemID, 0, 0))
			or nil
		if not itemKey then
			Agio.Log("warn", "ah.buy", "reagent_search.no_key", "Reagent skipped: no item key", { itemID = entry.itemID })
			StartNextQueued()
			return
		end
		reagentSearch.awaiting = true
		-- A refused step is parked in the one slot (the sequence waits on it), or a refusal that is not parkable ends the
		-- reagent list: it is not queued and not sent again. A sent step arms its safety net below, once.
		local myIdx = listQueueIdx
		local status = RunQuery("list_term", Text("loading_reagent"), function()
			local ok, reason = Agio.AH.Query.SearchItem(itemKey, "buy")
			if ok ~= false and _G.C_Timer and type(_G.C_Timer.After) == "function" then
				-- Safety net: never let one unanswered item stall the whole reagent search.
				_G.C_Timer.After(1.5, function()
					Agio.SafeCall("ah.buy", "reagent_search.timeout", function()
						if reagentSearch and reagentSearch.active and reagentSearch.awaiting and listQueueIdx == myIdx then
							Agio.Log("debug", "ah.buy", "reagent_search.timeout", "Reagent search step timed out", { idx = myIdx })
							reagentSearch.awaiting = false
							StartNextQueued()
						end
					end)
				end)
			end
			return ok, reason
		end)
		if status == "parked" then
			return
		end
		if status == "refused" then
			Agio.Log("warn", "ah.buy", "reagent_search.refused", "Reagent search refused; the list stops", {
				itemID = entry.itemID,
				idx = listQueueIdx,
			})
			reagentSearch.awaiting = false
			reagentSearch.active = false
		end
	end

	-- Results of a reagent item search: fill the row with live offers, then advance the queue.
	local function TakeMaterialsAnswer()
		if not reagentSearch or not reagentSearch.active or not reagentSearch.awaiting then
			return false
		end
		local entry = listQueue[listQueueIdx]
		if not entry then
			return false
		end
		local itemKey = (type(entry.itemKey) == "table" and entry.itemKey) or Agio.AH.Api.MakeItemKey(entry.itemID, 0, 0)
		local offers, isComm = Agio.AH.Query.GetSearchOffers(itemKey, nil)
		if type(offers) ~= "table" then
			offers = {}
		end
		-- The price of the answer is stored by the query's central recorder (from the event): no write here.
		for i = 1, #listAccum do
			local it = listAccum[i]
			if it.key == entry.itemKey then
				it.offers = offers
				it.isCommodity = isComm
				it.minPrice = offers[1] and offers[1].price or it.minPrice or 0
				local units = 0
				for j = 1, #offers do
					units = units + (tonumber(offers[j].qty) or 0)
				end
				it.totalQuantity = units
				break
			end
		end
		reagentSearch.awaiting = false
		V.RenderItems()
		Agio.Log("debug", "ah.buy", "reagent_search.result", "Reagent results received", {
			itemID = entry.itemID,
			idx = listQueueIdx,
			offers = #offers,
		})
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0.1, function()
				Agio.SafeCall("ah.buy", "reagent_search.next", StartNextQueued)
			end)
		else
			StartNextQueued()
		end
		return true
	end

	-- Single shared entry point for every "search reagents in the AH" action (overlay button,
	-- Hub guide/craft/material rows). Searches by item ID, never by name, and parks the request
	-- when the AH is not ready yet.
	local function SearchMaterials(payload)
		if type(payload) ~= "table" then
			return false
		end
		if not Agio.AH.Api.IsAvailable() then
			Agio.Log("warn", "ah.buy", "reagent_search.refused", "Reagent AH search refused: auction house not open")
			if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then Agio.Kit.ShowRefusal("ah_unavailable") end
			return false
		end
		-- The user usually runs the search from the profession window: bring our AH forward.
		-- (Showing the Buy view directly would bypass the tab state, so do nothing;
		-- AHFrame selects the Buy tab before calling this.)
		local build = ReagentEntries()
		local entries = build(payload)
		if #entries == 0 then
			Agio.Log("warn", "ah.buy", "reagent_search.empty", "Reagent AH search ignored: no item IDs in payload", {
				recipeID = payload.recipeID,
			})
			if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then Agio.Kit.ShowRefusal("no_item_ids") end
			return false
		end
		CancelParkedBrowse("query_changed")
		listQueue = {}
		listQueueIdx = 0
		listAccum = {}
		V.OnMaterialsStart()
		reagentSearch = { active = true, entries = entries, awaiting = false }
		payloadSole = (#entries == 1) and entries[1] or nil
		soleKey = payloadSole and entries[1].itemKey or nil
		local shown = {}
		for i = 1, #entries do
			shown[i] = V.BuildMaterialRow(entries[i])
			listQueue[i] = entries[i]
		end
		listAccum = shown
		V.ShowMaterials(shown)
		SetLoadingLabel(Text("loading_materials", #entries))
		Agio.Log("info", "ah.buy", "reagent_search.start", "Reagent AH search started", {
			recipeID = payload.recipeID,
			count = #entries,
		})
		StartNextQueued()
		return true
	end

	local function MaterialsRunning()
		return reagentSearch ~= nil and reagentSearch.active == true
	end

	local function ResetMaterials()
		listQueue = {}
		listQueueIdx = 0
		listAccum = {}
	end

	--- The view is hidden: the sequence and its queue end.
	local function CancelMaterials()
		if reagentSearch then
			reagentSearch.active = false
			reagentSearch.awaiting = false
			Agio.Log("debug", "ah.buy", "reagent_search.cancelled", "Reagent AH search cancelled", {
				idx = listQueueIdx,
				total = #listQueue,
			})
		end
		listQueue = {}
		listQueueIdx = 0
		HideLoading()
	end

	local function MergeMaterials(fresh)
		local byKey = {}
		for i = 1, #listAccum do
			byKey[listAccum[i].key] = listAccum[i]
		end
		for i = 1, #fresh do
			local it = fresh[i]
			local localItem = byKey[it.key]
			if localItem then
				localItem.minPrice = it.minPrice
				localItem.totalQuantity = it.totalQuantity
				localItem.offers = it.offers
				localItem.units = it.units
			end
		end
		return listAccum
	end

	---@type AHBuyQueries
	local queries = {
		EmitLoading = EmitLoading,
		EmitRefreshProgress = EmitRefreshProgress,
		HideLoading = HideLoading,
		SetLoadingLabel = SetLoadingLabel,
		RunQuery = RunQuery,
		RunSearchTimed = RunSearchTimed,
		CancelParkedBrowse = CancelParkedBrowse,
		MaterialsRunning = MaterialsRunning,
		ResetMaterials = ResetMaterials,
		StopMaterials = StopMaterials,
		CancelMaterials = CancelMaterials,
		SearchMaterials = SearchMaterials,
		TakeMaterialsAnswer = TakeMaterialsAnswer,
		MergeMaterials = MergeMaterials,
	}
	return queries
end

return BuyQueries
