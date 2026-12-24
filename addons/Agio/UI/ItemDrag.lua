-- ItemDrag: drags an item from a source (an Auction House row, a row of a buy list) onto a registered target frame.
-- While the mouse is held, a ghost (item icon and quality-coloured name, the popup box role) follows the cursor. The target
-- under the cursor is asked whether it accepts the item and gets hover feedback; on release an accepting target gets the
-- drop. The client's cursor item is never read or set, so bag items are not draggable from here.
-- Reusable by any module: every frame and handler comes from the caller. No modifier keys.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
local Theme = Agio.Theme

local ItemDrag = {}
Agio.UI.ItemDrag = ItemDrag

local LOG = "ui.drag"
local FALLBACK_ICON = 134400
local GHOST_CURSOR_DX, GHOST_CURSOR_DY = 14, -10
local GHOST_HEIGHT = 28
local GHOST_PAD = 8
local GHOST_ICON = 20
local GHOST_GAP = 6

--- Registered targets: frame -> { handlers, seq }. Weak keys: a frame that goes away leaves the registry.
local targets = setmetatable({}, { __mode = "k" })
local registerSeq = 0

--- The drag on: { itemId, source, startedAt, target, targetOk, targetReason, candidates }. Nil while no drag is on.
local drag = nil
--- The ghost frame, created once when the first drag begins.
---@class AgioDragGhost: Frame
---@field _twIcon Texture the item icon of the ghost
---@field _twName FontString the item name of the ghost
---@type AgioDragGhost|nil
local ghost = nil
--- The clock of the last drag end (Finish or Cancel); nil before the first one.
local endedAt = nil

local function NowSeconds()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

---@param since number
---@return number seconds since `since`, rounded to a tenth
local function Elapsed(since)
	return math.floor(math.max(0, NowSeconds() - since) * 10 + 0.5) / 10
end

---@param quality number|nil
---@return number, number, number
local function QualityRGB(quality)
	if Agio.Theme and Agio.Theme.QualityColor then
		return Agio.Theme.QualityColor(quality)
	end
	return Agio.Theme.QualityColor(quality)
end

--- Places the ghost at the cursor (UI units, measured from the bottom left of the screen).
local function FollowCursor(frame)
	local x, y = _G.GetCursorPosition()
	local scale = _G.UIParent:GetEffectiveScale() or 1
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", x / scale + GHOST_CURSOR_DX, y / scale + GHOST_CURSOR_DY)
end

--- Sizes the ghost to its icon and its measured name.
local function SizeGhost()
	if not ghost then
		return
	end
	local width = Agio.Theme.Text.Measure(ghost._twName, 0) or 0
	ghost:SetSize(GHOST_PAD + GHOST_ICON + GHOST_GAP + width + GHOST_PAD, GHOST_HEIGHT)
end

--- The topmost registered frame under the cursor: shown, mouse over, highest frame level; the last registered wins a tie.
---@return table|nil frame
local function PickTarget()
	local best, bestLevel, bestSeq = nil, -1, -1
	for frame, rec in pairs(targets) do
		if frame:IsVisible() and frame:IsMouseOver() then
			local level = frame:GetFrameLevel() or 0
			if level > bestLevel or (level == bestLevel and rec.seq > bestSeq) then
				best, bestLevel, bestSeq = frame, level, rec.seq
			end
		end
	end
	return best
end

--- Asks a target whether it accepts the drag. A failing accept is logged and refuses the item.
---@param d table the drag
---@param frame table a registered target
---@return boolean ok
---@return string|nil reason
local function Evaluate(d, frame)
	local rec = targets[frame]
	if not rec then
		return false, "not_registered"
	end
	local called, ok, reason = Agio.SafeCall(LOG, "accept", rec.handlers.accept, d.itemId, d.source)
	if not called then
		return false, "error"
	end
	return ok == true, reason
end

--- Hover feedback of a target (optional handler). A target that unregistered in the meantime gets nothing.
local function CallHover(frame, itemId, on, ok, reason)
	local rec = targets[frame]
	if rec and rec.handlers.hover then
		Agio.SafeCall(LOG, "hover", rec.handlers.hover, itemId, on, ok, reason)
	end
end

--- Moves the hover to `frame` (nil: no target). The previous target gets hover off with the state it was shown.
local function SetTarget(d, frame)
	local prev = d.target
	if prev == frame then
		return
	end
	if prev then
		CallHover(prev, d.itemId, false, d.targetOk, d.targetReason)
	end
	d.target, d.targetOk, d.targetReason = nil, nil, nil
	if frame then
		local ok, reason = Evaluate(d, frame)
		d.target, d.targetOk, d.targetReason = frame, ok, reason
		CallHover(frame, d.itemId, true, ok, reason)
	end
end

--- Ends the drag: the hover and the candidate marks are cleared and the ghost is hidden. Nothing is dropped here.
local function Teardown(d)
	if d.target then
		CallHover(d.target, d.itemId, false, d.targetOk, d.targetReason)
		d.target, d.targetOk, d.targetReason = nil, nil, nil
	end
	for _, frame in ipairs(d.candidates) do
		local rec = targets[frame]
		if rec and rec.handlers.candidate then
			Agio.SafeCall(LOG, "candidate", rec.handlers.candidate, d.itemId, false)
		end
	end
	if ghost then
		ghost:Hide()
	end
	drag = nil
	endedAt = NowSeconds()
end

--- Runs on every frame of the drag: the ghost follows the cursor and the target under it is checked.
local function Tick()
	local d = drag
	if not d then
		return
	end
	FollowCursor(ghost)
	SetTarget(d, PickTarget())
end

--- Creates the ghost once: a popup box with the item icon and the quality-coloured name. It never takes the mouse.
local function EnsureGhost()
	if ghost then
		return ghost
	end
	local frame = _G.CreateFrame("Frame", nil, _G.UIParent, "BackdropTemplate")
	---@cast frame AgioDragGhost
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:EnableMouse(false)
	Theme.Paint(frame, "popup", { kind = "box" })

	local icon = frame:CreateTexture(nil, "ARTWORK")
	icon:SetSize(GHOST_ICON, GHOST_ICON)
	icon:SetPoint("LEFT", frame, "LEFT", GHOST_PAD, 0)
	local name = Agio.Theme.Text.Create(frame, "text")
	name:SetPoint("LEFT", icon, "RIGHT", GHOST_GAP, 0)

	frame._twIcon = icon
	frame._twName = name
	frame:SetScript("OnUpdate", Tick)
	frame:Hide()
	ghost = frame
	-- The name is measured again when the text size changes (the ghost is shown only during a drag).
	Agio.Theme.Text.OnFontsChanged(function()
		if ghost and drag then
			SizeGhost()
		end
	end)
	return ghost
end

--- Starts a drag of `itemId` from `source` ({ kind = "ah"|"list", container = node|nil, frame = button|nil }). A drag already
--- on is cancelled first. Returns false when there is no item.
---@param itemId any item id or item key
---@param source table|nil
---@return boolean started
function ItemDrag.Begin(itemId, source)
	if itemId == nil then
		Agio.Log("warn", LOG, "drag.refused", "Item drag not started: no item", {})
		return false
	end
	if drag then
		ItemDrag.Cancel()
	end
	source = type(source) == "table" and source or {}
	local g = EnsureGhost()

	local called, rec = Agio.SafeCall(LOG, "item.get", Agio.ItemCatalog.Get, itemId)
	rec = called and rec or nil
	local icon = rec and rec.icon
	if not icon or icon == 0 then
		icon = FALLBACK_ICON
	end
	g._twIcon:SetTexture(icon)
	g._twIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	g._twName:SetText((rec and rec.name) or ("#" .. tostring(itemId)))
	local r, cg, b = QualityRGB(rec and rec.quality)
	g._twName:SetTextColor(r, cg, b, 1)
	SizeGhost()

	drag = { itemId = itemId, source = source, startedAt = NowSeconds(), target = nil, candidates = {} }
	FollowCursor(g)
	g:Show()

	-- Before the first target check: every shown target with a candidate handler is told the item may come.
	for frame, reg in pairs(targets) do
		if reg.handlers.candidate and frame:IsVisible() then
			drag.candidates[#drag.candidates + 1] = frame
			Agio.SafeCall(LOG, "candidate", reg.handlers.candidate, itemId, true)
		end
	end
	Agio.Log("debug", LOG, "drag.start", "Item drag started", {
		itemId = itemId, sourceKind = source.kind, candidates = #drag.candidates,
	})
	return true
end

--- Ends the drag over the target under the cursor: when that target accepts the item, its drop gets the item. The drag is
--- always ended. Returns true when an item was dropped.
---@return boolean dropped
function ItemDrag.Finish()
	local d = drag
	if not d then
		return false
	end
	local frame = PickTarget()
	local ok = false
	---@type string|nil
	local reason = "no_target"
	if frame then
		ok, reason = Evaluate(d, frame)
	end
	Teardown(d)
	if frame and ok then
		local rec = targets[frame]
		if rec then
			Agio.SafeCall(LOG, "drop", rec.handlers.drop, d.itemId, d.source)
		end
	end
	Agio.Log("debug", LOG, "drag.end", "Item drag ended", {
		itemId = d.itemId,
		targetFound = frame ~= nil,
		ok = ok,
		reason = reason,
		durationSec = Elapsed(d.startedAt),
	})
	return frame ~= nil and ok
end

--- Ends the drag without a drop.
---@return boolean cancelled true when a drag was on
function ItemDrag.Cancel()
	local d = drag
	if not d then
		return false
	end
	Teardown(d)
	Agio.Log("debug", LOG, "drag.cancel", "Item drag cancelled", { itemId = d.itemId, durationSec = Elapsed(d.startedAt) })
	return true
end

---@return boolean
function ItemDrag.IsDragging()
	return drag ~= nil
end

--- True when a drag ended (dropped or cancelled) within `seconds`. A row's mouse-up handler reads it: the release that ends a
--- drag may also reach the frame under the cursor as a click, and that click must not select the row.
---@param seconds number
---@return boolean
function ItemDrag.EndedRecently(seconds)
	if endedAt == nil then
		return false
	end
	local elapsed = NowSeconds() - endedAt
	return elapsed >= 0 and elapsed <= (tonumber(seconds) or 0)
end

--- True while a drag is on or has just ended (within `seconds`, 0.3 by default). A row's mouse-up handler reads it, so the
--- release that drops an item does not also select or open the row under the cursor.
---@param seconds number|nil
---@return boolean
function ItemDrag.JustDragged(seconds)
	return ItemDrag.IsDragging() or ItemDrag.EndedRecently(seconds or 0.3)
end

--- Advances the drag by one frame: the ghost follows the cursor and the target under it is checked. The ghost runs this on
--- every frame of the drag; a test runs it by hand.
function ItemDrag.Update()
	Tick()
end

---@return any|nil itemId of the drag on, nil when none
function ItemDrag.CurrentItem()
	return drag and drag.itemId or nil
end

---@return table|nil source of the drag on ({ kind, container, frame }), nil when none: a target's hover reads it
function ItemDrag.CurrentSource()
	return drag and drag.source or nil
end

--- Registers `frame` as a drop target. handlers:
---   accept(itemId, source) -> ok, reason   (required) whether the item may be dropped here
---   drop(itemId, source)                   (required) the item was dropped here
---   hover(itemId, on, ok, reason)          (optional) the target under the cursor changed
---   candidate(itemId, on)                  (optional) a drag starts (true) or ends (false) while the frame is shown
---@param frame table
---@param handlers table
function ItemDrag.RegisterTarget(frame, handlers)
	if not frame or type(handlers) ~= "table" or type(handlers.accept) ~= "function" or type(handlers.drop) ~= "function" then
		Agio.Log("error", LOG, "target.invalid", "Drag target not registered: accept and drop are required", {
			hasFrame = frame ~= nil,
		})
		return
	end
	registerSeq = registerSeq + 1
	targets[frame] = { handlers = handlers, seq = registerSeq }
end

--- Makes `button` a drag source: a left drag starts a drag of getItem(button) -> itemId, source (nil: no drag). The
--- button keeps its scripts (HookScript); the primary click is unchanged, since the client starts a drag only after the
--- cursor moves. Calling it again on a bound button only replaces getItem. Returns false when the frame cannot drag.
---@param button table
---@param getItem fun(button: table): any, table|nil
---@return boolean bound
function ItemDrag.BindSource(button, getItem)
	if not button or type(getItem) ~= "function" then
		return false
	end
	if type(button.RegisterForDrag) ~= "function" or type(button.HookScript) ~= "function" then
		return false
	end
	local binding = button._twItemDrag
	if binding then
		binding.getItem = getItem
		return true
	end
	button._twItemDrag = { getItem = getItem }
	button:RegisterForDrag("LeftButton")
	button:HookScript("OnDragStart", function(self)
		local current = self._twItemDrag
		local called, itemId, source = Agio.SafeCall(LOG, "source.get", current.getItem, self)
		if called and itemId ~= nil then
			ItemDrag.Begin(itemId, source)
		end
	end)
	button:HookScript("OnDragStop", function()
		ItemDrag.Finish()
	end)
	return true
end

return ItemDrag
