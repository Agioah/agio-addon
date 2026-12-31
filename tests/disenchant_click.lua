-- Offline tests of the Disenchant window with its real files, events and clicks (#203). They keep one rule: a click never acts
-- on an item that the player did not see as the next one. The client stub follows the client's rules:
--   * PLAYER_REGEN_DISABLED comes just before the combat lockdown; in the lockdown a frame that holds a secure button cannot be
--     shown, hidden, moved, sized or restacked, nor its attributes changed. The refused call is recorded and does nothing.
--   * a click runs PreClick, then the secure action with the attributes it finds, then PostClick. A "spell" action casts, and
--     the bag slot is used only when the spell waits for an item. A "macro" action runs each of its lines whatever the others did.
-- Each test loads its own copy of the window, so a first opening is a first opening. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local loadChunk = loadfile
	local buttonChunk = assert(loadChunk("Agio_Professions/UI/DisenchantButton.lua"))
	local windowChunk = assert(loadChunk("Agio_Professions/UI/DisenchantWindow.lua"))
	local DISENCHANT = 13262
	local A, B, C, HIGH, NO_PRICE = 810001, 810002, 810003, 810004, 810005
	local T = function(key, ...) return Agio.Strings.T("prof", key, ...) end

	-- Frame stub ------------------------------------------------------------------------------------------------------------

	local sim = nil ---@type table the client of the running test
	local Api = {}
	local FIELDS = { CloseButton = true, ScrollBar = true, NineSlice = true }
	local Meta = { __index = function(_, k)
		local v = Api[k]
		if v ~= nil then return v end
		if type(k) == "string" and k:match("^%u") and not FIELDS[k] then return function() end end
		return nil
	end }

	local function NewPiece(kind, parent, name, template)
		local o = setmetatable({ __type = kind, __parent = parent, __name = name, __scripts = {}, __events = {}, __points = {},
			__children = {}, __attrs = {}, __shown = true, __text = "", __alpha = 1, __level = 1,
			__secure = type(template) == "string" and template:find("SecureActionButton", 1, true) ~= nil }, Meta)
		if parent and parent.__children then parent.__children[#parent.__children + 1] = o end
		if sim then sim.pieces[#sim.pieces + 1] = o end
		return o
	end

	-- A secure button and every frame above it are protected.
	local function IsProtected(f)
		local cur = sim and sim.secure
		while cur do
			if cur == f then return true end
			cur = cur.__parent
		end
		return false
	end

	local function Allowed(f, what)
		if sim and sim.lockdown and IsProtected(f) then
			sim.blocked[#sim.blocked + 1] = what
			return false
		end
		return true
	end

	local function PointOf(f, a, b)
		for _, p in ipairs(f.__points) do
			if p[1] == a or p[1] == b then return p end
		end
		return nil
	end
	local function Size(f, axis)
		local own = axis == "h" and f.__h or f.__w
		if own and own > 0 then return own end
		local from, to, i, sign
		if axis == "h" then
			from, to, i, sign = PointOf(f, "TOPLEFT", "TOPRIGHT"), PointOf(f, "BOTTOMLEFT", "BOTTOMRIGHT"), 5, -1
		else
			from, to, i, sign = PointOf(f, "TOPLEFT", "BOTTOMLEFT"), PointOf(f, "TOPRIGHT", "BOTTOMRIGHT"), 4, 1
		end
		if from and to and from[2] == to[2] and type(from[2]) == "table" then
			return math.max(0, Size(from[2], axis) + sign * (to[i] - from[i]))
		end
		return own or 0
	end

	function Api:IsProtected() return IsProtected(self) end
	function Api:SetScript(event, fn) self.__scripts[event] = fn end
	function Api:GetScript(event) return self.__scripts[event] end
	function Api:HookScript(event, fn)
		local prev = self.__scripts[event]
		self.__scripts[event] = function(...)
			if prev then prev(...) end
			fn(...)
		end
	end
	function Api:RegisterEvent(event)
		if event == "EQUIPMENT_SETS_CHANGED" and sim.unknownEvent then error("unknown event") end
		self.__events[event] = true
	end
	function Api:UnregisterEvent(event) self.__events[event] = nil end
	function Api:UnregisterAllEvents() self.__events = {} end
	function Api:Show()
		if self.__shown or not Allowed(self, "Show") then return end
		self.__shown = true
		if self.__scripts.OnShow then self.__scripts.OnShow(self) end
	end
	function Api:Hide()
		if not self.__shown or not Allowed(self, "Hide") then return end
		self.__shown = false
		if self.__scripts.OnHide then self.__scripts.OnHide(self) end
	end
	function Api:SetShown(on) if on then self:Show() else self:Hide() end end
	function Api:IsShown() return self.__shown end
	function Api:IsVisible()
		local cur = self
		while cur do
			if not cur.__shown then return false end
			cur = cur.__parent
		end
		return true
	end
	function Api:SetAlpha(a) self.__alpha = a end
	function Api:GetAlpha() return self.__alpha end
	function Api:SetSize(w, h)
		if not Allowed(self, "SetSize") then return end
		self.__w, self.__h = w, h
		if self.__scripts.OnSizeChanged then self.__scripts.OnSizeChanged(self, w, h) end
	end
	function Api:SetWidth(w) if Allowed(self, "SetWidth") then self.__w = w end end
	function Api:SetHeight(h) if Allowed(self, "SetHeight") then self.__h = h end end
	function Api:GetWidth() return Size(self, "w") end
	function Api:GetHeight() return Size(self, "h") end
	function Api:GetParent() return self.__parent end
	function Api:GetName() return self.__name end
	function Api:GetChildren() return unpack(self.__children) end
	function Api:GetFrameLevel() return self.__level end
	function Api:SetFrameLevel(level) if Allowed(self, "SetFrameLevel") then self.__level = level end end
	function Api:GetFrameStrata() return self.__strata or "MEDIUM" end
	function Api:SetFrameStrata(strata) if Allowed(self, "SetFrameStrata") then self.__strata = strata end end
	function Api:GetEffectiveScale() return 1 end
	function Api:GetScale() return 1 end
	function Api:GetLeft() return 0 end
	function Api:GetTop() return 0 end
	function Api:GetBottom() return 0 end
	function Api:GetRight() return 0 end
	function Api:SetText(t) self.__text = tostring(t or "") end
	function Api:GetText() return self.__text end
	function Api:GetStringWidth() return #self.__text * 5 end
	function Api:SetPoint(point, rel, relPoint, x, y)
		if not Allowed(self, "SetPoint") then return end
		if type(rel) == "number" or rel == nil then x, y, rel, relPoint = rel, relPoint, self.__parent, nil end
		self.__points[#self.__points + 1] = { point, rel, relPoint, x or 0, y or 0 }
	end
	function Api:ClearAllPoints() if Allowed(self, "ClearAllPoints") then self.__points = {} end end
	function Api:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
	function Api:SetAttribute(name, value) if Allowed(self, "SetAttribute") then self.__attrs[name] = value end end
	function Api:GetAttribute(name) return self.__attrs[name] end
	function Api:CreateFontString() return NewPiece("FontString", self) end
	function Api:CreateTexture() return NewPiece("Texture", self) end
	function Api:CreateMaskTexture() return NewPiece("Texture", self) end

	-- The client ---------------------------------------------------------------------------------------------------------------

	local function NewSim()
		return { pieces = {}, bag = {}, slots = 16, timers = {}, now = 100, toasts = {}, blocked = {}, lockdown = false, skill = 300,
			reads = 0, done = {}, castName = nil, castGUID = 0, price = { [A] = 1000, [B] = 1000, [C] = 1000, [HIGH] = 1000 },
			value = { [A] = 50000, [B] = 30000, [C] = 90000, [HIGH] = 95000, [NO_PRICE] = 99000 }, need = { [HIGH] = 225 }, locked = {} }
	end

	local function Put(slot, id, guid, name, extra)
		local it = { itemID = id, guid = guid, itemName = name, hyperlink = "item:" .. id, quality = 2, stackCount = 1, iconFileID = 1,
			isLocked = false, isBound = false }
		for k, v in pairs(extra or {}) do it[k] = v end
		sim.bag["0:" .. slot] = it
	end

	local function Fire(event, ...)
		for i = 1, #sim.pieces do
			local f = sim.pieces[i]
			if f.__events[event] and f.__scripts.OnEvent then f.__scripts.OnEvent(f, event, ...) end
		end
	end

	-- Runs the timers that are due, in order, up to `seconds` from now. 0 is the next frame.
	local function Advance(seconds)
		local stop = sim.now + seconds
		for _ = 1, 1000 do
			local best = nil
			for i = 1, #sim.timers do
				if sim.timers[i].at <= stop + 1e-9 and (not best or sim.timers[i].at < sim.timers[best].at) then best = i end
			end
			if not best then break end
			local t = table.remove(sim.timers, best)
			sim.now = math.max(sim.now, t.at)
			t.fn()
		end
		sim.now = stop
	end

	local function Btn() return sim.secure end

	-- The client aims Disenchant at one bag slot: the cast is asked for and the item locked.
	local function Aim(bag, slot)
		local it = sim.bag[bag .. ":" .. slot]
		sim.done[#sim.done + 1] = "disenchant " .. (it and it.itemName or "(empty)")
		sim.castGUID, sim.lastSlot = sim.castGUID + 1, tonumber(slot)
		if sim.eventInClick then Fire("BAG_UPDATE_DELAYED") end
	end

	--- One hardware click. Returns what it did to an item, or nil.
	local function Click()
		local b, before = Btn(), #sim.done
		if not b then return nil end
		if b.__scripts.PreClick then b.__scripts.PreClick(b, "LeftButton", false) end
		local canCast = not sim.silenced and not sim.castName
		if b.__attrs.type == "spell" then
			AssertEq(b.__attrs.spell, DISENCHANT, "the only spell is Disenchant")
			-- Another spell that waits for an item takes the target when ours cannot start.
			if sim.eventInClick then Fire("ITEM_LOCK_CHANGED", 0, 1) end
			if canCast or sim.targeting then Aim(b.__attrs["target-bag"], b.__attrs["target-slot"]) end
		elseif b.__attrs.type == "macro" then
			local bag, slot = b.__attrs.macrotext:match("/use (%d+) (%d+)")
			if canCast then
				Aim(bag, slot)
			else
				sim.done[#sim.done + 1] = "equip or sell " .. sim.bag[bag .. ":" .. slot].itemName
			end
		end
		if b.__scripts.PostClick then b.__scripts.PostClick(b, "LeftButton", false) end
		return sim.done[before + 1]
	end

	local function Guid() return "Cast-" .. sim.castGUID end
	local function StartCast()
		sim.castName = "Disenchant"
		Fire("UNIT_SPELLCAST_START", "player", Guid(), DISENCHANT)
		Advance(0)
	end
	-- A whole good disenchant: the cast ends, the item leaves its slot.
	local function EndCast(slot)
		sim.castName = nil
		Fire("UNIT_SPELLCAST_SUCCEEDED", "player", Guid(), DISENCHANT)
		Fire("UNIT_SPELLCAST_STOP", "player", Guid(), DISENCHANT)
		Advance(0)
		sim.bag["0:" .. slot] = nil
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
	end

	local function W() return Agio.UI.DisenchantWindow end
	local function NextName()
		local plan = W().GetPlan()
		return plan and plan.target and plan.target.name or nil
	end
	local function Reason() return W().GetPlan() and W().GetPlan().blockedReason end

	--- Opens the window and leaves the first item on screen long enough to count as seen.
	local function OpenSeen()
		W().Open()
		Advance(1.1)
	end

	local function RowsOnScreen()
		local out = {}
		for i = 1, #sim.pieces do
			local f = sim.pieces[i]
			if f._diff and f._item and f:IsVisible() then out[#out + 1] = f end
		end
		return out
	end

	local function Scenario(fn)
		local patches = {}
		local function Patch(owner, key, value)
			patches[#patches + 1] = { owner, key, rawget(owner, key) }
			rawset(owner, key, value)
		end
		sim = NewSim()
		local root = NewPiece("Frame", nil, "UIParent")
		Patch(_G, "UIParent", root)
		Patch(_G, "CreateFrame", function(kind, name, parent, template)
			local f = NewPiece(kind or "Frame", parent, name, template)
			if f.__secure then sim.secure = f end
			return f
		end)
		Patch(_G, "InCombatLockdown", function() return sim.lockdown end)
		Patch(_G, "GetTime", function() return sim.now end)
		Patch(_G, "C_Timer", { After = function(sec, cb) sim.timers[#sim.timers + 1] = { at = sim.now + sec, fn = cb } end })
		Patch(_G, "GetNumLootItems", function() return 0 end)
		Patch(_G, "UnitCastingInfo", function() return sim.castName end)
		Patch(_G, "UnitChannelInfo", function() return nil end)
		Patch(_G, "SpellIsTargeting", function() return sim.targeting == true end)
		Patch(_G, "RegisterStateDriver", nil)
		Patch(_G, "UISpecialFrames", {})
		Patch(_G, "GameTooltip", setmetatable({ SetText = function(_, t) sim.tip = t end, Hide = function() sim.tip = nil end },
			{ __index = function() return function() end end }))
		Patch(_G, "C_Container", {
			GetContainerNumSlots = function(bag) return bag == 0 and sim.slots or 0 end,
			GetContainerNumFreeSlots = function(bag) return bag == 0 and 5 or 0, 0 end,
			GetContainerItemInfo = function(bag, slot)
				sim.reads = sim.reads + 1
				return sim.bag[bag .. ":" .. slot]
			end,
		})
		Patch(_G, "ItemLocation", { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end })
		Patch(_G, "C_Item", { GetItemGUID = function(loc)
			local it = sim.bag[loc.bag .. ":" .. loc.slot]
			return it and it.guid
		end })
		Patch(_G, "C_Spell", { GetSpellInfo = function() return { name = "Disenchant" } end })
		Patch(_G, "C_EquipmentSet", nil)
		Patch(_G, "EquipmentManager_UnpackLocation", nil)
		Patch(_G, "EquipmentManager_GetLocationData", nil)
		Patch(Agio.PlayerSkills, "Rank", function() return sim.skill end)
		Patch(Agio.ItemCatalog, "IsDisenchantable", function(id)
			if sim.value[id] then return true, nil, { quality = 2, itemLevel = 45, classID = 4 } end
			return false, "class", nil
		end)
		Patch(Agio.Disenchant, "Describe", function(id)
			return { state = "estimated", value = sim.value[id], count = 0, skill = { required = sim.need[id] or 1, player = sim.skill } }
		end)
		Patch(Agio.Disenchant, "ExpectedMaterials", function()
			return { { material = 11175, chance = 0.8, min = 1, max = 2, price = 1 } }, "estimated"
		end)
		Patch(Agio.PriceEngine, "GetReference", function(key) return sim.price[tonumber(tostring(key):match("^i:(%d+)$"))] end)
		Patch(Agio.BagLock, "IsLocked", function(id) return sim.locked[id] == true end)
		Patch(Agio.Kit, "Notify", function(text) sim.toasts[#sim.toasts + 1] = text end)
		Patch(Agio.Motion, "AnimationsEnabled", function() return false end)
		Patch(Agio.db, "disenchantHidden", {})
		Patch(Agio.db, "windowLayout", {})
		Patch(Agio.UI, "DisenchantButton", nil)
		Patch(Agio.UI, "DisenchantWindow", nil)
		buttonChunk()
		windowChunk()
		local ok, err = pcall(fn)
		sim.lockdown = false
		pcall(W().ResetForTests)
		for i = #patches, 1, -1 do rawset(patches[i][1], patches[i][2], patches[i][3]) end
		sim = nil
		if not ok then error(err, 0) end
	end

	local function Case(name, fn)
		Test("disenchant click: " .. name, function() Scenario(fn) end)
	end

	-- Combat (B1, B8) -----------------------------------------------------------------------------------------------------------

	Case("combat starts and the button has no action, whatever goes into the slot", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		AssertEq(NextName(), "Item A", "the first item is the next one")
		AssertTrue(Btn().__attrs.type ~= nil, "and the button is armed on it")
		Fire("PLAYER_REGEN_DISABLED") -- the lockdown is still false
		AssertEq(Btn().__attrs.type, nil, "the button is cleared before the lockdown")
		sim.lockdown = true
		Advance(5)
		Put(1, C, "g-loot", "Looted sword")
		Fire("BAG_UPDATE_DELAYED")
		Advance(5)
		AssertEq(Click(), nil, "a click in combat does nothing")
		AssertEq(W().GetFrame():IsShown(), false, "the window closed when the combat started")
		sim.lockdown = false
		Fire("PLAYER_REGEN_ENABLED")
		Advance(5)
		AssertEq(Click(), nil, "nor does one after the combat")
		AssertEq(#sim.blocked, 0, "the client refused nothing: " .. tostring(sim.blocked[1]))
	end)

	Case("a close that the lockdown refuses ends when the combat does", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		sim.lockdown = true
		W().GetFrame().closeButton.__scripts.OnClick(W().GetFrame().closeButton)
		AssertEq(W().GetFrame():IsShown(), true, "the client keeps the window on screen")
		Put(1, C, "g-loot", "Looted sword")
		sim.lockdown = false
		Fire("PLAYER_REGEN_ENABLED")
		AssertEq(Click(), nil, "a click after the combat does nothing")
		AssertEq(W().GetFrame():IsShown(), false, "the window is hidden")
	end)

	Case("a first opening in combat builds nothing, and the next one is whole", function()
		Put(1, A, "g-a", "Item A")
		sim.lockdown = true
		W().Open()
		AssertEq(W().IsOpen(), false, "the window does not count as open")
		AssertEq(Btn(), nil, "no secure button was built")
		AssertEq(#sim.toasts, 1, "one toast")
		AssertEq(sim.toasts[1], Agio.Strings.T("theme", "combat_blocked"), "it says why")
		local reads = sim.reads
		Fire("BAG_UPDATE_DELAYED")
		Advance(1)
		AssertEq(sim.reads, reads, "no bag is read with no window")
		sim.lockdown = false
		OpenSeen()
		AssertTrue(#Btn().__points > 0, "the button has its place")
		AssertEq(Btn().__attrs.useOnKeyDown, false, "and acts on the release")
		AssertEq(Click(), "disenchant Item A", "and works")
	end)

	Case("another Agio window changes the layers in combat without touching this one", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		W().Close()
		local other = Agio.Theme.Window.Create({ key = "disenchant_other", name = nil, title = "Other", escape = false })
		other:Show()
		sim.lockdown = true
		local before = #sim.blocked
		local state = Agio.Theme.Window.LayerState()
		local panel = NewPiece("Frame", _G.UIParent, "ForeignPanel")
		panel.IsToplevel = function() return true end
		local focus = _G.GetMouseFoci
		_G.GetMouseFoci = function() return { panel } end
		Agio.Theme.Window.OnMouseDown()
		_G.GetMouseFoci = focus
		AssertTrue(Agio.Theme.Window.LayerState() ~= state, "the layers changed")
		AssertEq(#sim.blocked, before, "the client refused a call on the hidden window: " .. tostring(sim.blocked[before + 1]))
		sim.lockdown = false
		other:Hide()
	end)

	-- The click and its cast (B2, question 4) ----------------------------------------------------------------------------------

	Case("one click, one item: a second click before the cast starts does nothing", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		AssertEq(Click(), "disenchant Item A", "the first click")
		AssertEq(Btn().__attrs.type, nil, "it leaves the button with no action")
		AssertEq(Click(), nil, "the second one, at once")
		Advance(0)
		AssertEq(Click(), nil, "and in the next frame")
		StartCast()
		AssertEq(Reason(), "casting", "the reason")
		AssertEq(Click(), nil, "and during the cast")
		AssertEq(#sim.done, 1, "one item")
		AssertEq(#sim.toasts, 0, "a click on the button while it is off is silent")
	end)

	Case("with no spell to aim, a click neither equips nor sells the item", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		sim.silenced = true
		AssertEq(Click(), nil, "nothing happens to the item")
	end)

	Case("the events that come in the middle of a click do not take its item away", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		sim.eventInClick = true
		AssertEq(Click(), "disenchant Item A", "the click keeps its item")
		sim.eventInClick = false
		AssertEq(Click(), nil, "and the next one has none")
	end)

	Case("a click is refused while another spell waits for its target", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		sim.silenced, sim.targeting = true, true
		AssertEq(Click(), nil, "the other spell does not get the item")
		AssertEq(sim.toasts[1], T("de_blocked_spell_waiting"), "one toast says why")
		AssertEq(#sim.toasts, 1, "only one")
	end)

	Case("a click on an item that changed with no event is refused, and that same click arms nothing", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		Put(1, C, "g-other", "Other sword")
		AssertEq(Click(), nil, "nothing is disenchanted")
		AssertEq(#sim.toasts, 1, "one toast")
		AssertEq(Click(), nil, "nor by the next click")
		Advance(0)
		AssertEq(Click(), nil, "nor in the next frame")
	end)

	Case("after a disenchant the second item needs only a short look", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		Click()
		StartCast()
		EndCast(1)
		AssertEq(NextName(), "Item B", "the second item is the next one")
		AssertEq(Click(), nil, "not at once")
		Advance(0.35)
		AssertEq(Click(), "disenchant Item B", "after 0.3 s")
	end)

	Case("an item the game refuses goes to the end of the list, with one toast", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		Click()
		Fire("UNIT_SPELLCAST_FAILED", "player", Guid(), DISENCHANT)
		Fire("UNIT_SPELLCAST_FAILED_QUIET", "player", Guid(), DISENCHANT)
		Advance(0)
		AssertEq(#sim.toasts, 1, "one toast")
		AssertEq(sim.toasts[1], T("de_refused_toast", "Item A"), "it names the item")
		AssertEq(NextName(), "Item B", "the list goes on")
		AssertEq(#W().GetPlan().items, 2, "the refused item is still in the list")
		AssertEq(Click(), nil, "the new next item is not seen yet")
		Advance(1.1)
		AssertEq(Click(), "disenchant Item B", "then it works")
	end)

	Case("a cast that never starts ends by itself", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		Click()
		Advance(4.5)
		AssertEq(Reason(), "casting", "it waits")
		Advance(2)
		AssertEq(NextName(), "Item B", "after 5 s the item goes to the end")
		AssertEq(Reason(), nil, "and the button is back")
	end)

	Case("an interrupted cast keeps its item as the next one", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		Click()
		StartCast()
		sim.castName = nil
		Fire("UNIT_SPELLCAST_STOP", "player", Guid(), DISENCHANT)
		Fire("UNIT_SPELLCAST_INTERRUPTED", "player", Guid(), DISENCHANT)
		Advance(0)
		AssertEq(#sim.toasts, 0, "no toast of a refusal")
		AssertEq(Click(), "disenchant Item A", "the same item, already seen")
	end)

	Case("a cast whose end never comes is forgotten after its limit", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		Click()
		StartCast()
		sim.castName = nil
		Advance(9)
		AssertEq(Reason(), "casting", "it waits")
		Advance(2)
		AssertEq(Reason(), nil, "the button is back")
	end)

	-- A next item that the player did not see (B5, B10) ------------------------------------------------------------------------

	Case("a new item that goes to the top is not disenchanted by the click on its way", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		Put(5, C, "g-c", "Item C")
		Fire("BAG_UPDATE_DELAYED")
		AssertEq(Click(), nil, "at once")
		Advance(0)
		AssertEq(NextName(), "Item C", "the new one is the next")
		AssertEq(Reason(), "new_target", "the reason")
		AssertEq(Click(), nil, "in the next frame")
		Advance(0.9)
		AssertEq(Click(), nil, "before a second")
		Advance(0.2)
		AssertEq(Click(), "disenchant Item C", "after a second")
	end)

	Case("an item sold from the top does not hand the click to the second", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		sim.bag["0:1"] = nil
		Fire("BAG_UPDATE_DELAYED")
		Advance(0.5)
		AssertEq(Click(), nil, "this window did not disenchant the first: the second is a surprise")
	end)

	Case("two copies that change places block the button and it comes back by itself", function()
		Put(1, A, "g-1", "Item A")
		Put(2, A, "g-2", "Item A")
		OpenSeen()
		sim.bag["0:1"], sim.bag["0:2"] = sim.bag["0:2"], sim.bag["0:1"]
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(Click(), nil, "blocked")
		Advance(3)
		AssertEq(Reason(), nil, "back with no other event")
		AssertEq(Click(), "disenchant Item A", "and it works")
	end)

	Case("an item that is unlocked with no event does not stay blocked", function()
		Put(1, A, "g-a", "Item A", { isLocked = true })
		OpenSeen()
		AssertEq(Reason(), "target_uncertain", "the client locks it")
		sim.bag["0:1"].isLocked = false
		Advance(1.1)
		AssertEq(Reason(), nil, "the bags are read again by themselves")
	end)

	Case("the window that was hidden with the interface has to be seen again", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		local f = W().GetFrame()
		f.__scripts.OnShow(f) -- the interface comes back: the client runs OnShow of its shown frames
		Advance(0)
		AssertEq(Click(), nil, "not at once")
		Advance(1.1)
		AssertEq(Click(), "disenchant Item A", "after a second")
	end)

	Case("Escape hides the window and nothing stays armed", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		W().GetFrame():Hide()
		AssertEq(W().IsOpen(), false, "closed")
		AssertEq(Btn().__attrs.type, nil, "no action")
		local reads = sim.reads
		Fire("BAG_UPDATE_DELAYED")
		Advance(2)
		AssertEq(sim.reads, reads, "no bag is read")
	end)

	Case("the tooltip under the mouse names the item of the button", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		Btn().__scripts.OnEnter(Btn())
		AssertEq(sim.tip, T("de_btn_tip_item", "Item A", 0, 1), "the first item")
		sim.bag["0:1"] = nil
		Fire("BAG_UPDATE_DELAYED")
		Advance(1.2)
		AssertEq(sim.tip, T("de_btn_tip_item", "Item B", 0, 2), "the second, with the mouse still")
	end)

	-- What the list leaves out (B3, B4, soulbound, bag locks) --------------------------------------------------------------------

	Case("no price, soulbound and bag-locked items are left out and counted", function()
		Put(1, NO_PRICE, "g-n", "No price")
		Put(2, C, "g-c", "Bound", { isBound = true })
		Put(3, B, "g-b", "Item B")
		sim.locked[A] = true
		Put(4, A, "g-a", "Item A")
		OpenSeen()
		AssertEq(#W().GetPlan().items, 1, "one item is left")
		AssertEq(NextName(), "Item B", "the safe one")
		local found = false
		for _, p in ipairs(sim.pieces) do
			if p.__text == T("de_left_out", 1, 1, 1) and p:IsVisible() then found = true end
		end
		AssertTrue(found, "the note counts the three")
	end)

	Case("an item locked by the bag addon leaves the open window", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		sim.locked[A] = true
		Agio.Events.Emit(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED)
		AssertEq(Btn().__attrs.type, nil, "the button is off at once")
		Advance(0)
		AssertEq(NextName(), "Item B", "the locked item left the list")
	end)

	Case("an item locked by a bag addon that tells nobody is refused at the click", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		sim.locked[A] = true
		AssertEq(Click(), nil, "refused")
		AssertEq(#sim.toasts, 1, "with one toast")
	end)

	local function WithSets(unpackLocation, locations)
		_G.C_EquipmentSet = {
			GetEquipmentSetIDs = function() return { 7 } end,
			GetItemLocations = function() return locations end,
		}
		_G.EquipmentManager_UnpackLocation = unpackLocation
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
	end

	Case("a saved set is left out with both shapes of the client's answer", function()
		WithSets(function() return true, false, true, 1, 0 end, { [5] = 3145729 })
		OpenSeen()
		AssertEq(NextName(), "Item B", "player, bank, bags, slot, bag")
		W().Close()
		_G.EquipmentManager_UnpackLocation = function() return true, false, true, false, 1, 0 end
		OpenSeen()
		AssertEq(NextName(), "Item B", "player, bank, bags, voidStorage, slot, bag")
	end)

	Case("sets that cannot be read block the button with the reason", function()
		WithSets(nil, { [5] = 3145729 })
		OpenSeen()
		AssertEq(Reason(), "sets_unreadable", "no function to read a place")
		AssertEq(Click(), nil, "no click")
		W().Close()
		_G.EquipmentManager_UnpackLocation = function() error("changed") end
		OpenSeen()
		AssertEq(Reason(), "sets_unreadable", "the function fails")
		W().Close()
		_G.EquipmentManager_UnpackLocation = function() return true, false, true, 1, 0 end
		_G.C_EquipmentSet.GetItemLocations = function() return nil end
		OpenSeen()
		AssertEq(Reason(), "sets_unreadable", "the set gives no places")
		W().Close()
		_G.C_EquipmentSet.GetItemLocations = function() return { [1] = 1, [2] = 0, [3] = -1, [5] = 16 } end
		_G.EquipmentManager_UnpackLocation = function() return true, false, false, 16, nil end
		OpenSeen()
		AssertEq(Reason(), nil, "worn, ignored and lost items are no problem")
	end)

	-- The list (B7, B9, B11, B12, B13) -------------------------------------------------------------------------------------------

	Case("an item above the player's skill is skipped and stays in the list", function()
		sim.skill = 100
		Put(1, HIGH, "g-h", "High item")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		AssertEq(NextName(), "Item B", "the one with enough skill is the next")
		local rows = RowsOnScreen()
		AssertEq(#rows, 2, "both are in the list")
		AssertEq(rows[2]._mats:GetText(), T("de_needs_skill", 225), "with the skill it needs")
		AssertTrue(rows[2]._name:GetAlpha() < rows[1]._name:GetAlpha(), "and dimmed")
		AssertEq(Click(), "disenchant Item B", "the list goes on")
		sim.bag["0:2"] = nil
		Fire("BAG_UPDATE_DELAYED")
		Advance(12)
		AssertEq(Reason(), "low_skill", "blocked only when none has enough")
	end)

	Case("a long list scrolls and no row leaves its box, also at the smallest size", function()
		sim.slots = 20
		for i = 1, 20 do Put(i, A, "g-" .. i, "Item A") end
		OpenSeen()
		local f = W().GetFrame()
		local function CheckRows(label)
			local rows = RowsOnScreen()
			local box = rows[1].__parent
			local seen = {}
			for _ = 1, 20 do
				rows = RowsOnScreen()
				AssertTrue(26 + 2 + #rows * rows[1]:GetHeight() <= box:GetHeight(), label .. ": the rows fit in the box")
				for i = 1, #rows do seen[rows[i]._item.itemGUID] = true end
				box.__scripts.OnMouseWheel(box, -1)
			end
			local n = 0
			for _ in pairs(seen) do n = n + 1 end
			AssertEq(n, 20, label .. ": every row can be reached")
			for _ = 1, 20 do box.__scripts.OnMouseWheel(box, 1) end
			AssertTrue(box:GetHeight() + 38 <= f.content:GetHeight(), label .. ": the note keeps its room")
		end
		CheckRows("default size")
		f:SetSize(760, 440)
		CheckRows("smallest size")
	end)

	Case("a hidden item can be restored in the window", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		local rows = RowsOnScreen()
		rows[1]._ignore.__scripts.OnClick(rows[1]._ignore)
		AssertEq(#W().GetPlan().items, 1, "hidden")
		AssertEq(Click(), nil, "the new next item has to be seen")
		local open = nil
		for _, p in ipairs(sim.pieces) do
			if p._tooltip == T("de_hidden_open_tip") then open = p end
		end
		AssertTrue(open ~= nil and open:IsVisible(), "the header has the way to the hidden items")
		open.__scripts.OnClick(open)
		rows = RowsOnScreen()
		AssertEq(#rows, 1, "one hidden item")
		AssertEq(rows[1]._item.itemID, A, "the one hidden")
		rows[1]._restore.__scripts.OnClick(rows[1]._restore)
		AssertEq(#W().GetPlan().items, 2, "it is back in the list")
		AssertEq(#RowsOnScreen(), 2, "and the list is on screen again")
		AssertEq(open:IsVisible(), false, "with nothing hidden there is no icon")
	end)

	Case("200 events in one frame read the bags once", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		local reads = sim.reads
		for _ = 1, 200 do Fire("ITEM_LOCK_CHANGED", 0, 1) end
		AssertEq(Click(), nil, "the button is off at once")
		Advance(0)
		AssertEq(sim.reads - reads, sim.slots, "one read of each slot")
		AssertEq(Click(), "disenchant Item A", "and the same item is armed again")
	end)

	Case("the command with the window open keeps the session", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		Agio.Events.Emit(Agio.Contracts.EVENTS.DISENCHANT_RECORDED, "k", { [11175] = 3 }, A)
		Advance(0)
		local function SessionRow()
			for _, p in ipairs(sim.pieces) do
				if p.__type == "FontString" and p.__text:find("^3× ") and p:IsVisible() then return p.__text end
			end
			return nil
		end
		AssertTrue(SessionRow() ~= nil, "the materials are shown")
		W().Open()
		Advance(0)
		AssertTrue(SessionRow() ~= nil, "and they stay")
	end)

	Case("an event that this client does not know leaves the others registered", function()
		sim.unknownEvent = true
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		Fire("PLAYER_REGEN_DISABLED")
		AssertEq(Btn().__attrs.type, nil, "the start of combat still clears the button")
	end)

	Case("sample data never arms the button on a real bag slot", function()
		Put(1, C, "g-real", "Real sword")
		W().SetDataSource({ bagItems = { { bag = 0, slot = 1, itemID = A, itemGUID = "s", link = "item:1", name = "Sample", quality = 2,
			stackCount = 1, isLocked = false } }, state = { hasEnchanting = true, skillRank = 300 } })
		OpenSeen()
		AssertEq(NextName(), "Sample", "the sample is shown")
		AssertEq(Btn():GetAlpha(), 1, "the button looks ready")
		AssertEq(Btn().__attrs.type, nil, "with no action")
		AssertEq(Click(), nil, "and does nothing")
	end)

	-- Any order of events: a fixed random walk over bags, casts, loot, combat, locks and clicks. Whatever a click disenchants was
	-- on screen as the next item for 0.3 s at least (less the step of the clock), with nothing that leaves it out.
	Case("in any order of events a click only acts on the item seen as the next one", function()
		local seed = 20
		local function Rnd(n)
			seed = (seed * 16807) % 2147483647
			return seed % n + 1
		end
		local STEP = 0.1
		local ids = { A, B, C, HIGH, NO_PRICE }
		local serial, clicks, hits = 0, 0, 0
		local shownGuid, shownAt = nil, 0
		local function Sample()
			local plan = W().IsOpen() and W().GetPlan() or nil
			local guid = plan and plan.target and plan.target.itemGUID or nil
			if guid ~= shownGuid then shownGuid, shownAt = guid, sim.now end
		end
		local function Wait(steps)
			for _ = 1, steps do
				Advance(STEP)
				Sample()
			end
		end
		local function NewItem()
			serial = serial + 1
			local id = ids[Rnd(#ids)]
			Put(Rnd(6), id, "g-" .. serial, "Item", { isBound = Rnd(6) == 1 })
		end
		sim.skill = 100
		local moves = {
			function() NewItem() end,
			function() NewItem(); Fire("BAG_UPDATE_DELAYED") end,
			function() sim.bag["0:" .. Rnd(6)] = nil; Fire("BAG_UPDATE_DELAYED") end,
			function()
				local x, y = "0:" .. Rnd(6), "0:" .. Rnd(6)
				sim.bag[x], sim.bag[y] = sim.bag[y], sim.bag[x]
				if Rnd(2) == 1 then Fire("ITEM_LOCK_CHANGED", 0, 1) end
			end,
			function() sim.castName = "Disenchant"; Fire("UNIT_SPELLCAST_START", "player", Guid(), DISENCHANT) end,
			function() sim.castName = nil; Fire("UNIT_SPELLCAST_SUCCEEDED", "player", Guid(), DISENCHANT) end,
			function() sim.castName = nil; Fire("UNIT_SPELLCAST_STOP", "player", Guid(), DISENCHANT) end,
			function() sim.castName = nil; Fire("UNIT_SPELLCAST_INTERRUPTED", "player", Guid(), DISENCHANT) end,
			function() sim.castName = nil; Fire("UNIT_SPELLCAST_FAILED", "player", Guid(), DISENCHANT) end,
			function() Fire(Rnd(2) == 1 and "LOOT_OPENED" or "LOOT_CLOSED") end,
			function() Fire("LOOT_CLOSED") end,
			function() sim.locked[ids[Rnd(3)]] = Rnd(3) == 1 end,
			function() Fire("PLAYER_REGEN_DISABLED"); sim.lockdown = true end,
			function() if sim.lockdown then sim.lockdown = false; Fire("PLAYER_REGEN_ENABLED") end end,
			function() if sim.lockdown then sim.lockdown = false; Fire("PLAYER_REGEN_ENABLED") end end,
			function() if Rnd(3) == 1 then W().Close() end end,
			function() W().Open() end,
			function() W().Open() end,
			function() Wait(Rnd(5)) end,
			function() Wait(12) end,
			function() Wait(15) end,
		}
		W().Open()
		for step = 1, 12000 do
			moves[Rnd(#moves)]()
			Sample()
			if Rnd(2) == 1 then
				clicks = clicks + 1
				local before = {}
				for slot = 1, 6 do before[slot] = sim.bag["0:" .. slot] end
				sim.eventInClick = Rnd(4) == 1
				if Click() then
					hits = hits + 1
					local slot = Btn() and sim.lastSlot
					local it = before[slot]
					AssertTrue(it ~= nil and it.guid == shownGuid, "step " .. step .. ": the item disenchanted was not the next one on screen")
					AssertTrue(sim.now - shownAt >= 0.3 - STEP - 1e-6, "step " .. step .. ": it was on screen only " .. (sim.now - shownAt) .. " s")
					AssertTrue(not it.isBound and not sim.locked[it.itemID] and it.itemID ~= NO_PRICE and it.itemID ~= HIGH,
						"step " .. step .. ": an item left out of the list was disenchanted")
					AssertEq(sim.lockdown, false, "step " .. step .. ": in combat")
				end
				Sample()
			end
		end
		AssertTrue(hits > 100, "the walk disenchants items too: " .. hits .. " of " .. clicks .. " clicks")
		AssertEq(#sim.blocked, 0, "the client refused a call: " .. tostring(sim.blocked[1]))
	end)
end
