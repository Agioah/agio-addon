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
	local Meta = { __index = function(self, k)
		if k == "GetStringHeight" and rawget(self, "__type") ~= "FontString" then return nil end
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
		local own = f[axis == "h" and "__h" or "__w"]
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

	-- The place of a piece on the screen from its anchors, as the client resolves them: left, right, bottom, top.
	local function Edge(rel, point)
		local l, r, b, t = rel:Rect()
		local x = point:find("LEFT") and l or point:find("RIGHT") and r or (l + r) / 2
		local y = point:find("TOP") and t or point:find("BOTTOM") and b or (b + t) / 2
		return x, y
	end
	function Api:Rect()
		if self.__name == "UIParent" then return 0, 1920, 0, 1080 end
		local l, r, cx, t, b, cy
		for _, p in ipairs(self.__points) do
			local x, y = Edge(p[2] or sim.pieces[1], p[3] or p[1])
			x, y = x + p[4], y + p[5]
			if p[1]:find("LEFT") then l = x elseif p[1]:find("RIGHT") then r = x else cx = cx or x end
			-- A LEFT and a RIGHT point both give the middle: the first one counts.
			if p[1]:find("TOP") then t = y elseif p[1]:find("BOTTOM") then b = y else cy = cy or y end
		end
		local isText = self.__type == "FontString"
		local w = l and r and r - l or (self.__w and self.__w > 0 and self.__w) or (isText and self:GetStringWidth()) or 0
		if not l then l = r and r - w or (cx or 0) - w / 2 end
		r = l + w
		local h = t and b and t - b or (isText and self:GetStringHeight()) or self.__h or 0
		if not t then t = b and b + h or (cy or 0) + h / 2 end
		return l, r, t - h, t
	end
	function Api:GetStringHeight()
		local size, room = (self.__size or 13) * 1.03, nil
		if self.__w and self.__w > 0 then
			room = self.__w
		elseif #self.__points > 1 then
			local left, right
			for _, p in ipairs(self.__points) do
				if p[1]:find("LEFT") then left = Edge(p[2], p[3] or p[1]) + p[4] end
				if p[1]:find("RIGHT") then right = Edge(p[2], p[3] or p[1]) + p[4] end
			end
			room = left and right and right - left or nil
		end
		local lines = room and room > 0 and not self.__noWrap and math.ceil(self:GetStringWidth() / room) or 1
		return size * math.max(1, lines)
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
	function Api:SetFont(_, size) self.__size = size; return true end
	function Api:GetFont() return "font", self.__size or 13, "" end
	function Api:SetTexture(texture) self.__texture = texture end
	function Api:SetWordWrap(on) self.__noWrap = on == false end
	function Api:SetJustifyH(side) self.__justify = side end
	-- Inter as the offline viewer draws it: a capital takes about 0.67 of the size, and the mean of the rest is 0.45.
	function Api:GetStringWidth()
		local plain = self.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		local _, chars = plain:gsub("[^\128-\191]", "")
		local _, capitals = plain:gsub("%u", "")
		return (capitals * 0.68 + (chars - capitals) * 0.48) * (self.__size or 13)
	end
	function Api:SetPoint(point, rel, relPoint, x, y)
		if not Allowed(self, "SetPoint") then return end
		if type(rel) == "number" or rel == nil then x, y, rel, relPoint = rel, relPoint, self.__parent, nil end
		for i = 1, #self.__points do
			if self.__points[i][1] == point then table.remove(self.__points, i) break end
		end
		self.__points[#self.__points + 1] = { point, rel, relPoint, x or 0, y or 0 }
	end
	function Api:SetAllPoints(rel)
		self:ClearAllPoints()
		self:SetPoint("TOPLEFT", rel or self.__parent, "TOPLEFT", 0, 0)
		self:SetPoint("BOTTOMRIGHT", rel or self.__parent, "BOTTOMRIGHT", 0, 0)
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
			value = { [A] = 50000, [B] = 30000, [C] = 90000, [HIGH] = 95000, [NO_PRICE] = 99000 }, need = { [HIGH] = 225 }, locked = {}, materials = {} }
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

	local function Row(name)
		for _, row in ipairs(RowsOnScreen()) do
			if row._item.name == name then return row end
		end
		return nil
	end
	local function ClickRow(name)
		local row = Row(name)
		AssertTrue(row ~= nil and row.__scripts.OnClick ~= nil, "the row of " .. name .. " takes clicks")
		row.__scripts.OnClick(row, "LeftButton")
	end
	local function Top(f) return select(4, f:Rect()) end
	-- The material lines on screen, from the top.
	local function Lines()
		local out = {}
		for i = 1, #sim.pieces do
			local f = sim.pieces[i]
			if f._chance and f._material and f:IsVisible() then out[#out + 1] = f end
		end
		table.sort(out, function(a, b) return Top(a) > Top(b) end)
		return out
	end
	local function SetTextSize(offset)
		sim.textSize = sim.textSize or Agio.Config.Get("uiFontOffset")
		Agio.Config.Set("uiFontOffset", offset)
		Agio.Theme.Text.SetOffset(offset)
	end
	local ESSENCE, DUST, SHARD, CRYSTAL = 16203, 16204, 14344, 20725
	-- Out of order on purpose.
	local function Several()
		return {
			{ material = DUST, chance = 0.2, min = 2, max = 5, price = 1 },
			{ material = CRYSTAL, chance = 0.004, min = 1, max = 1, price = 1 },
			{ material = ESSENCE, chance = 0.75, min = 1, max = 2, price = 1 },
			{ material = SHARD, chance = 0.046, min = 1, max = 1, price = 1 },
		}
	end

	-- Every text and icon button on screen in the window: no one over another, and nothing out of its block.
	local function CheckPlaces(label)
		local f = W().GetFrame()
		local texts = {}
		for i = 1, #sim.pieces do
			local p = sim.pieces[i]
			local isText = p.__type == "FontString" and p.__text ~= ""
			local isIcon = p.__parent and (p.__parent._chev == p or p.__parent._ignore == p)
			local top = p
			while top and top ~= f do top = top.__parent end
			if top and (isText or isIcon) and p:IsVisible() then
				local l, r, b, t = p:Rect()
				if isText then
					local w = math.min(r - l, p:GetStringWidth())
					AssertTrue(p.__justify ~= "RIGHT" or p:GetStringWidth() <= r - l + 0.5, label .. ": '" .. p.__text .. "' is cut")
					if p.__justify == "RIGHT" then l = r - w elseif p.__justify == "CENTER" then l = (l + r - w) / 2 end
					r = l + w
				end
				texts[#texts + 1] = { l, r, b, t, isText and p.__text or "icon" }
			end
		end
		AssertTrue(#texts > 15, label .. ": the texts are measured (" .. #texts .. ")")
		for i = 1, #texts do
			for j = i + 1, #texts do
				local a, b = texts[i], texts[j]
				local over = a[1] < b[2] - 0.5 and b[1] < a[2] - 0.5 and a[3] < b[4] - 0.5 and b[3] < a[4] - 0.5
				AssertTrue(not over, label .. ": '" .. a[5] .. "' is over '" .. b[5] .. "'")
			end
		end
		local _, _, _, footerTop = f.footer:Rect()
		for i = 1, #sim.pieces do
			local p = sim.pieces[i]
			if p.__type == "FontString" and p.__parent == f.asideBody and p.__text ~= "" and p:IsVisible() then
				local _, _, b = p:Rect()
				AssertTrue(b >= footerTop, label .. ": '" .. p.__text .. "' is over the footer")
			end
		end
		local shown = RowsOnScreen()
		for _, line in ipairs(Lines()) do shown[#shown + 1] = line end
		local _, _, boxBottom = shown[1].__parent:Rect()
		for i = 1, #shown do
			local _, _, b = shown[i]:Rect()
			AssertTrue(b >= boxBottom, label .. ": a line leaves the box of the list")
		end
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
		Patch(Agio.Disenchant, "ExpectedMaterials", function(id)
			if sim.materials[id] then return sim.materials[id], "estimated" end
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
		if sim.textSize then
			Agio.Config.Set("uiFontOffset", sim.textSize)
			Agio.Theme.Text.SetOffset(sim.textSize)
		end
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
		AssertEq(rows[2]._need:GetText(), T("de_needs_skill", 225), "with the skill it needs")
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
		f:SetSize(760, 540)
		CheckRows("smallest size")
	end)

	-- The materials of an item under its row --------------------------------------------------------------------------------------

	Case("a click on a row opens its materials, the highest chance first, and a second click closes them", function()
		sim.materials[A] = Several()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		AssertEq(#Lines(), 0, "closed at first")
		AssertTrue(Row("Item A")._chev:IsVisible(), "a chevron says that the row opens")
		AssertTrue(Row("Item A")._chev.__texture:find("chevron_down", 1, true) ~= nil, "pointing down")
		local before = Top(Row("Item B"))
		ClickRow("Item A")
		local lines = Lines()
		AssertEq(#lines, 4, "one line for each material")
		AssertTrue(Row("Item A")._chev.__texture:find("chevron_up", 1, true) ~= nil, "the chevron turns")
		AssertTrue(Row("Item B")._chev.__texture:find("chevron_down", 1, true) ~= nil, "only on the open row")
		local ids, amounts, chances = {}, {}, {}
		for i = 1, 4 do
			ids[i], amounts[i], chances[i] = lines[i]._material.itemID, lines[i]._amount:GetText(), lines[i]._chance:GetText()
			AssertTrue(lines[i]._name:GetText() ~= "", "with its name")
		end
		AssertEq(table.concat(ids, " "), table.concat({ ESSENCE, DUST, SHARD, CRYSTAL }, " "), "the highest chance first")
		AssertEq(table.concat(amounts, " "), "1–2 2–5 1 1", "the amounts")
		AssertEq(table.concat(chances, " "), table.concat({ T("de_chance", 75), T("de_chance", 20), T("de_chance", 5), T("de_chance_low") }, " "),
			"whole percentages, and less than one")
		AssertTrue(T("de_chance", 75):find("^75 ?%%$") ~= nil and T("de_chance_low"):find("^<1 ?%%$") ~= nil, "written as a percentage")
		local _, _, blockBottom = lines[4]:Rect()
		AssertTrue(Top(Row("Item B")) <= blockBottom + 0.01 and Top(Row("Item B")) < before - 80, "the rows below go down")
		ClickRow("Item A")
		AssertEq(#Lines(), 0, "closed")
		AssertEq(Top(Row("Item B")), before, "and the rows below are back")
	end)

	Case("only one row is open at a time, and an item with no known materials does not open", function()
		sim.materials[A], sim.materials[C] = Several(), {}
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		Put(3, C, "g-c", "Item C")
		OpenSeen()
		ClickRow("Item A")
		ClickRow("Item B")
		AssertEq(#Lines(), 1, "the materials of the second only")
		AssertEq(Lines()[1]._material.itemID, 11175, "its own")
		AssertEq(Row("Item C")._chev:IsVisible(), false, "no chevron")
		ClickRow("Item C")
		AssertEq(Lines()[1]._material.itemID, 11175, "and the open one stays")
	end)

	Case("the open row follows its item when the list is read and sorted again, and closes when it leaves", function()
		sim.materials[B] = Several()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		ClickRow("Item B")
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(#Lines(), 4, "open after a new read")
		-- B goes to another slot, and is now worth more than A.
		sim.bag["0:5"], sim.bag["0:2"] = sim.bag["0:2"], nil
		sim.value[B] = 80000
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(RowsOnScreen()[1]._item.name, "Item B", "sorted to the top")
		AssertEq(#Lines(), 4, "still open")
		AssertTrue(Top(Lines()[1]) < Top(Row("Item B")) and Top(Lines()[4]) > Top(Row("Item A")), "under its own row")
		sim.bag["0:5"] = nil
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(#Lines(), 0, "closed with its item gone")
		Put(5, B, "g-other", "Item B")
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(#Lines(), 0, "another copy is not the open one")
		Put(6, B, "g-b", "Item B")
		Fire("BAG_UPDATE_DELAYED")
		Advance(0)
		AssertEq(#Lines(), 0, "and the same one back in the bags is closed")
	end)

	Case("the scroll counts the open block, and opening near the bottom shows it whole", function()
		sim.slots = 20
		for i = 1, 20 do Put(i, A, "g-" .. string.char(96 + i), "Item " .. i) end
		sim.materials[A] = Several()
		OpenSeen()
		local function Last() local r = RowsOnScreen() return r[#r]._item.name end
		local first, lastName = RowsOnScreen()[1]._item.name, Last()
		local lastTop = Top(Row(lastName))
		ClickRow(lastName)
		AssertEq(#Lines(), 4, "the block of the last row on screen is whole")
		AssertTrue(Row(lastName) ~= nil, "with its row")
		AssertTrue(Top(Row(lastName)) > lastTop, "the list went up")
		local _, _, bottom = Lines()[4]:Rect()
		local box = RowsOnScreen()[1].__parent
		local _, _, boxBottom = box:Rect()
		AssertTrue(bottom >= boxBottom and bottom - boxBottom < 34, "just enough: no room for one more row")
		-- The wheel works over the block: nothing in it keeps the wheel for itself.
		for _, line in ipairs(Lines()) do
			AssertTrue(line.__scripts.OnMouseWheel == nil and line._iconBox.__scripts.OnMouseWheel == nil, "the list gets the wheel")
		end
		for _ = 1, 20 do box.__scripts.OnMouseWheel(box, 1) end
		AssertEq(RowsOnScreen()[1]._item.name, first, "the top is reached")
		for _ = 1, 20 do box.__scripts.OnMouseWheel(box, -1) end
		local rowNames = {}
		for _, r in ipairs(RowsOnScreen()) do rowNames[r._item.itemGUID] = true end
		AssertTrue(rowNames["g-t"], "and the last row at the end")
		local function EmptyRoom()
			local lowest = math.huge
			for _, r in ipairs(RowsOnScreen()) do lowest = math.min(lowest, (select(3, r:Rect()))) end
			for _, l in ipairs(Lines()) do lowest = math.min(lowest, (select(3, l:Rect()))) end
			return lowest - boxBottom
		end
		AssertTrue(EmptyRoom() < 34, "with no empty room under it")
		local endName = Last()
		ClickRow(endName)
		AssertEq(#Lines(), 4, "the last row opens whole")
		local seen = {}
		for _ = 1, 30 do box.__scripts.OnMouseWheel(box, 1) end
		for _ = 1, 30 do
			for _, r in ipairs(RowsOnScreen()) do seen[r._item.itemGUID] = true end
			box.__scripts.OnMouseWheel(box, -1)
		end
		local n = 0
		for _ in pairs(seen) do n = n + 1 end
		AssertEq(n, 20, "every row can be reached with a block open")
		AssertEq(#Lines(), 4, "the end of the scroll shows the last block whole")
		AssertTrue(EmptyRoom() < 34, "and goes no further")
	end)

	Case("a click on a row leaves the next item and the secure button as they are", function()
		sim.materials[A], sim.materials[B] = Several(), Several()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		local function State()
			local at, l, r, b, t = Btn().__attrs, Btn():Rect()
			return table.concat({ tostring(at.type), tostring(at.spell), tostring(at["target-bag"]), tostring(at["target-slot"]),
				NextName(), tostring(W().GetPlan().canDisenchant), l, r, b, t }, " ")
		end
		local before, reads = State(), sim.reads
		ClickRow("Item B")
		AssertEq(State(), before, "opening another item")
		ClickRow("Item A")
		AssertEq(State(), before, "opening the next item")
		ClickRow("Item A")
		AssertEq(State(), before, "closing it")
		AssertEq(#sim.done, 0, "nothing was disenchanted")
		AssertEq(sim.reads, reads, "and the bags were not read")
		ClickRow("Item B")
		AssertEq(Click(), "disenchant Item A", "the button still acts on the item shown as the next one")
	end)

	Case("the hide icon keeps its own click, and hiding the open item closes it", function()
		sim.materials[A] = Several()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		ClickRow("Item A")
		local row = Row("Item B")
		AssertTrue(row._ignore ~= row and row._ignore.__scripts.OnClick ~= row.__scripts.OnClick, "two clicks")
		row._ignore.__scripts.OnClick(row._ignore)
		AssertEq(Row("Item B"), nil, "hidden")
		AssertEq(#Lines(), 4, "the open row is still open")
		row = Row("Item A")
		row._ignore.__scripts.OnClick(row._ignore)
		AssertEq(#Lines(), 0, "closed with its item")
	end)

	Case("an item above the skill opens too and keeps its need in sight", function()
		sim.skill = 100
		sim.materials[HIGH] = Several()
		Put(1, HIGH, "g-h", "High item")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		ClickRow("High item")
		AssertEq(#Lines(), 4, "open")
		W().GetFrame():SetSize(760, 540)
		local l, r = Row("High item")._name:Rect()
		AssertTrue(r - l >= 100, "in a narrow window the need goes under the name, which keeps its room")
		AssertTrue(Row("High item")._need:GetText() == T("de_needs_skill", 225), "with its words")
		for _, case in ipairs({ { 0, 95000 }, { 4, 95000 }, { 4, 123456789012 } }) do
			local size = case[1]
			sim.value[HIGH], sim.price[HIGH] = case[2], case[2] > 95000 and 23456789012 or 1000
			W().Close()
			OpenSeen()
			SetTextSize(size)
			for _, width in ipairs({ 760, 920 }) do
				W().GetFrame():SetSize(width, 540)
				local need = Row("High item")._need
				AssertTrue(need:IsVisible() and need:GetText():find("225", 1, true) ~= nil, "the number is there")
				local l, r = need:Rect()
				AssertTrue(need:GetStringWidth() <= r - l + 1, "and it is not cut at " .. width .. ", text size " .. size)
				if case[2] > 95000 and width == 760 then AssertEq(need:GetText(), "225", "only the number where the words have no room") end
			end
		end
	end)

	Case("the money columns are as wide as the widest amount, not the one with the most colour codes", function()
		sim.value[A], sim.price[A] = 123456789012, 23456789012
		sim.value[B], sim.price[B] = 95050, 31010
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		for _, size in ipairs({ 0, 4 }) do
			SetTextSize(size)
			for _, name in ipairs({ "Item A", "Item B" }) do
				for _, field in ipairs({ "_ah", "_value", "_diff" }) do
					local cell = Row(name)[field]
					AssertTrue(cell:GetStringWidth() <= cell:GetWidth(), name .. " " .. field .. " is not cut, text size " .. size)
				end
			end
		end
	end)

	Case("a change of language measures and draws the open window again", function()
		sim.skill = 100
		Put(1, HIGH, "g-h", "High item")
		OpenSeen()
		local lang = Agio.Config.Get("uiLanguage")
		local ok, err = pcall(function()
			for _, code in ipairs({ "en", "es" }) do
				Agio.Config.Set("uiLanguage", code)
				local row = Row("High item")
				AssertEq(row._need:GetText(), T("de_needs_skill", 225), "the need in " .. code)
				local need = row._need:GetWidth()
				W().GetFrame():SetSize(921, 541)
				W().GetFrame():SetSize(920, 540)
				AssertEq(need, row._need:GetWidth(), "and its room in " .. code)
			end
		end)
		Agio.Config.Set("uiLanguage", lang)
		if not ok then error(err, 0) end
	end)

	Case("the icon of a material shows its item tooltip, and its name takes the colour when the client has it", function()
		sim.materials[A] = Several()
		local quality, shown = nil, nil
		local realQuality, realTip = Agio.ItemInfo.Quality, Agio.Kit.ShowItemTooltip
		Agio.ItemInfo.Quality = function() return quality end
		Agio.Kit.ShowItemTooltip = function(_, item) shown = item.itemID return true end
		local ok, err = pcall(function()
			Put(1, A, "g-a", "Item A")
			OpenSeen()
			ClickRow("Item A")
			AssertEq(Lines()[1]._material.quality, nil, "not loaded yet")
			quality = 2
			Advance(0.6)
			AssertEq(Lines()[1]._material.quality, 2, "drawn again with its colour")
			local box = Lines()[3]._iconBox
			box.__scripts.OnEnter(box)
			AssertEq(shown, SHARD, "the tooltip of that material")
		end)
		Agio.ItemInfo.Quality, Agio.Kit.ShowItemTooltip = realQuality, realTip
		if not ok then error(err, 0) end
	end)

	-- Places on screen --------------------------------------------------------------------------------------------------------------

	local function Record(quantities)
		Agio.Events.Emit(Agio.Contracts.EVENTS.DISENCHANT_RECORDED, "k", quantities, A)
		Advance(0)
	end
	local SIZES = { { 760, 540 }, { 840, 540 }, { 920, 540 } }

	Case("no text is over another and nothing over the footer, from the smallest size to the default one", function()
		sim.skill = 100
		sim.slots = 12
		for _, id in ipairs({ ESSENCE, DUST, SHARD, CRYSTAL }) do sim.price[id] = 12345 end
		sim.materials[A], sim.materials[HIGH] = Several(), Several()
		sim.price[A], sim.value[A] = 1234567, 23456789
		Put(1, A, "g-a", "Pauldrons of the Holy Wrath and More")
		Put(2, B, "g-b", "Item B")
		Put(3, HIGH, "g-h", "Mantle of an Enchanter with a Long Name")
		for i = 4, 12 do Put(i, C, "g-" .. i, "A cloak with a long name " .. i) end
		OpenSeen()
		Record({ [ESSENCE] = 12, [DUST] = 30, [SHARD] = 4, [CRYSTAL] = 1, [11175] = 2, [11176] = 9 })
		for _, offset in ipairs({ 0, 1, 4 }) do
			SetTextSize(offset)
			CheckPlaces("just after the change to text size " .. offset)
			local before = RowsOnScreen()[1]._ah:Rect()
			W().GetFrame():SetSize(761, 541)
			W().GetFrame():SetSize(SIZES[#SIZES][1], SIZES[#SIZES][2])
			AssertEq(before, (RowsOnScreen()[1]._ah:Rect()), "the columns follow the text size at once")
			for _, size in ipairs(SIZES) do
				W().GetFrame():SetSize(size[1], size[2])
				local label = size[1] .. "x" .. size[2] .. ", text size " .. offset
				CheckPlaces(label .. ", closed")
				local name = RowsOnScreen()[1]._item.name
				ClickRow(name)
				CheckPlaces(label .. ", open")
				ClickRow(name)
				local box = RowsOnScreen()[1].__parent
				for _ = 1, 9 do box.__scripts.OnMouseWheel(box, -1) end
				CheckPlaces(label .. ", scrolled to the item above the skill")
				for _ = 1, 9 do box.__scripts.OnMouseWheel(box, 1) end
			end
		end
	end)

	-- The labels of the session under its header, from the top.
	local function SessionLabels()
		local header, out = nil, {}
		local body = W().GetFrame().asideBody
		local caps = Agio.Theme.Text.Caps(T("de_session_header"))
		for _, p in ipairs(sim.pieces) do
			if p.__parent == body and p.__text == caps and p:IsVisible() then header = p end
		end
		if not header then return out end
		for _, p in ipairs(sim.pieces) do
			if p.__parent == body and p.__type == "FontString" and p.__justify == "LEFT" and p:IsVisible() and Top(p) < Top(header) then
				out[#out + 1] = p
			end
		end
		table.sort(out, function(a, b) return Top(a) > Top(b) end)
		for i = 1, #out do out[i] = out[i].__text end
		return out
	end

	Case("three materials fit at the smallest height, and one line counts what does not fit", function()
		sim.price[ESSENCE], sim.price[DUST], sim.price[SHARD], sim.price[CRYSTAL], sim.price[11175] = 500, 400, 300, 200, 100
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		local f = W().GetFrame()
		f:SetSize(760, f._agioResizeBounds[2])
		Record({ [ESSENCE] = 1, [DUST] = 1, [SHARD] = 1 })
		local labels = SessionLabels()
		AssertEq(#labels, 4, "three materials and the total")
		AssertEq(labels[4], T("de_total_materials"), "the total is the last")
		Record({ [CRYSTAL] = 1, [11175] = 1 })
		labels = SessionLabels()
		AssertEq(#labels, 4, "no more room")
		AssertEq(labels[3], T("de_session_more", 3), "the rest is counted")
		AssertEq(labels[4], T("de_total_materials"), "and the total stays")
		f:SetSize(760, 700)
		AssertEq(#SessionLabels(), 6, "a taller window shows them all")
		f:SetSize(760, 540)
		SetTextSize(4)
		labels = SessionLabels()
		AssertTrue(#labels < 4, "less room with the largest text")
		CheckPlaces("largest text")
	end)

	Case("a smaller saved size is raised when the window opens", function()
		Agio.db.windowLayout.disenchant = { w = 760, h = 440, point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		AssertEq(W().GetFrame():GetWidth(), 760, "its width")
		AssertEq(W().GetFrame():GetHeight(), 540, "raised to the smallest height")
	end)

	Case("the footer counts one item and one hidden item in the singular", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		local status = W().GetFrame().statusText
		AssertEq(status:GetText(), T("de_count_items", 2) .. " · " .. T("de_count_hidden", 0), "plural, and none hidden")
		local row = Row("Item B")
		row._ignore.__scripts.OnClick(row._ignore)
		AssertEq(status:GetText(), T("de_count_items_one") .. " · " .. T("de_count_hidden_one"), "one of each")
		AssertTrue(T("de_count_items_one") ~= T("de_count_items", 1), "which is another text")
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
			function()
				local onScreen = RowsOnScreen()
				local row = #onScreen > 0 and onScreen[Rnd(#onScreen)]
				if row then row.__scripts.OnClick(row, "LeftButton") end
			end,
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

	Case("a burst of price events clears the button at once and refreshes the window once", function()
		Put(1, A, "g-a", "Item A")
		Put(2, B, "g-b", "Item B")
		OpenSeen()
		AssertEq(NextName(), "Item A", "Item A starts as next")
		AssertEq(Btn().__attrs.type, "spell", "button is armed on Item A")

		-- Item A becomes worth more at AH than its materials.
		sim.price[A] = 60000
		local readsBefore = sim.reads
		local ev = Agio.Contracts.EVENTS
		Agio.Events.Emit(ev.FULL_SCAN_FINISHED)
		Agio.Events.Emit(ev.HOUSE_PRICES_UPDATED)
		Agio.Events.Emit(ev.PRICEBOOK_PUBLISHED)
		Agio.Events.Emit("PRICE_HISTORY_CHANGED")

		AssertEq(Btn().__attrs.type, nil, "button is cleared immediately on price event")
		Advance(0)
		AssertEq(sim.reads - readsBefore, sim.slots, "burst triggers only one bag scan and refresh")
		AssertEq(NextName(), "Item B", "Item A is excluded after price update and Item B is next")
		AssertEq(W().GetPlan().excluded.ahHigher, 1, "Item A counted as ahHigher")
		Advance(1.1)
		AssertEq(Click(), "disenchant Item B", "click disenchants the updated next item (Item B)")
	end)

	Case("a disabled button clears leftover secure attributes before the click runs, never in combat", function()
		Put(1, A, "g-a", "Item A")
		OpenSeen()
		AssertEq(Btn().__attrs.type, "spell", "button armed on Item A")

		-- Simulate stale attributes left behind while button state is disabled and unarmed.
		local b = Btn()
		b._disabled = true
		b._armed = nil
		b._target = nil
		AssertEq(Click(), nil, "disabled button performs no action even with leftover attributes")
		AssertEq(b.__attrs.type, nil, "leftover type attribute cleared")
		AssertEq(b.__attrs["target-slot"], nil, "leftover target-slot attribute cleared")

		-- In combat, PreClick must not attempt to change protected attributes.
		sim.lockdown = true
		b._disabled = true
		b._armed = nil
		b._target = nil
		b.__attrs.type = "spell"
		if b.__scripts.PreClick then b.__scripts.PreClick(b, "LeftButton", false) end
		AssertEq(#sim.blocked, 0, "no protected attribute change attempted in combat")
	end)
end
