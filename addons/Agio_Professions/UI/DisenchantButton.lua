-- Secure disenchant action button (DisenchantButton.lua, #203): the only secure button of the Disenchant window. One hardware
-- click casts Disenchant (by spell id) on one exact bag slot:
--   type = "spell", spell = 13262, target-bag = <bag>, target-slot = <slot>
-- The client's SecureActionButtonTemplate reads target-bag and target-slot only when the spell waits for an item, so a click
-- with no spell to aim never uses the item. The attributes are written out of combat only. They are removed by the click itself
-- and by every event that may change the item; the window writes them again from a fresh read of the bags.
-- Spec: docs/spec/08-PROFESSIONS-HUB.md section 13.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local DisenchantButton = {}
Agio.UI.DisenchantButton = DisenchantButton

local LOG = "disenchant"
local OFF_ALPHA = 0.45

---@class DisenchantSecureButton: Button
---@field _label FontString
---@field _disabled boolean
---@field _armed string|nil "bag:slot" of the attributes written now
---@field _target DisenchantRow|nil
---@field _clicked boolean a click passed the check: its cast runs between PreClick and PostClick
---@field _hover boolean
---@field _onTooltip fun(self: DisenchantSecureButton)
---@field SetAttribute fun(self: DisenchantSecureButton, name: string, value: any)
---@field GetAttribute fun(self: DisenchantSecureButton, name: string): any

---@return boolean
local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function Log(level, event, msg, data)
	if Agio.Log then
		Agio.Log(level, LOG, event, msg, data)
	end
end

---@param btn DisenchantSecureButton
---@param target DisenchantRow|nil
---@param force boolean|nil clear attributes even when `_armed` already matches
---@return boolean ok
---@return string|nil reason
local function SetAttrs(btn, target, force)
	if InCombat() then
		Log("warn", "button.combat_refused", "Refused protected attribute change in combat")
		return false, "in_combat"
	end
	local place = target and (tostring(target.bag) .. ":" .. tostring(target.slot)) or nil
	if not force and btn._armed == place then
		return true, nil
	end
	local ok = Agio.SafeCall(LOG, "button.set_attribute", function()
		-- The action goes last when it is set and first when it is removed: never a spell with the place of another item.
		btn:SetAttribute("type", nil)
		btn:SetAttribute("spell", target and Agio.DisenchantGate.SPELL_DISENCHANT or nil)
		btn:SetAttribute("target-bag", target and target.bag or nil)
		btn:SetAttribute("target-slot", target and target.slot or nil)
		if target then
			btn:SetAttribute("type", "spell")
		end
	end)
	if not ok then
		return false, "attribute_error"
	end
	btn._armed = place
	return true, nil
end

---@param btn DisenchantSecureButton
---@param on boolean
local function Look(btn, on)
	btn._disabled = not on
	btn:SetAlpha(on and 1 or OFF_ALPHA)
end

--- Creates the secure action button inside `parent`. Called when the Disenchant window first opens, never in combat.
---@param parent Frame
---@param opts { label: string, width: number, height: number, onVerify: (fun(target: DisenchantRow): boolean, string|nil), onRefused: fun(reason: string), onClicked: fun(), onTooltip: fun(self: DisenchantSecureButton), onTooltipHide: fun() }
---@return DisenchantSecureButton
function DisenchantButton.Create(parent, opts)
	local Theme = Agio.Theme
	local btn = _G.CreateFrame("Button", "AgioDisenchantNextButton", parent, "SecureActionButtonTemplate") --[[@as DisenchantSecureButton]]
	btn:SetSize(opts.width, opts.height)
	-- One action per click, on release, regardless of the player's cast-on-key-down preference.
	btn:RegisterForClicks("LeftButtonUp")
	btn:SetAttribute("useOnKeyDown", false)
	-- The window closes before the lockdown. If it ever did not, the client itself hides the button during combat.
	local stateDriver = rawget(_G, "RegisterStateDriver")
	if type(stateDriver) == "function" then
		Agio.SafeCall(LOG, "button.state_driver", stateDriver, btn, "visibility", "[combat] hide; show")
	end
	btn._clicked = false
	btn._hover = false
	btn._onTooltip = opts.onTooltip

	btn._label = Theme.CreateText(btn, "button_on", "btpt")
	btn._label:SetPoint("CENTER", btn, "CENTER", 0, 0)
	btn._label:SetText(opts.label)
	Theme.Paint(btn, "button.primary", { label = btn._label })
	Look(btn, false)

	-- Runs before the secure action reads the attributes: removing them here stops the cast.
	btn:SetScript("PreClick", function(self)
		self._clicked = false
		local target = self._target
		if self._disabled or not target or not self._armed then
			Log("debug", "button.click_off", "Click ignored: the button is off")
			SetAttrs(self, nil, true)
			self._armed = nil
			return
		end
		local called, ok, reason = Agio.SafeCall(LOG, "button.verify", opts.onVerify, target)
		if not called or not ok then
			local why = called and reason or "target_uncertain"
			DisenchantButton.Clear(self, "click_refused")
			Log("warn", "button.click_refused", "Click refused before the cast", { reason = why, itemID = target.itemID })
			opts.onRefused(why)
			return
		end
		self._clicked = true
		Log("info", "button.click", "Disenchant click sent", { itemID = target.itemID, bag = target.bag, slot = target.slot })
	end)
	-- Runs after the action: the next click has nothing to do until the window arms the button again.
	btn:SetScript("PostClick", function(self)
		local clicked = self._clicked
		self._clicked = false
		if clicked then
			DisenchantButton.Clear(self, "clicked")
			opts.onClicked()
		end
	end)

	btn:SetScript("OnEnter", function(self)
		self._hover = true
		self:_onTooltip()
	end)
	btn:SetScript("OnLeave", function(self)
		self._hover = false
		opts.onTooltipHide()
	end)

	return btn
end

--- Writes the tooltip again when the mouse is on the button: the item may have changed under it.
---@param btn DisenchantSecureButton|nil
function DisenchantButton.RefreshTooltip(btn)
	if btn and btn._hover then
		btn:_onTooltip()
	end
end

--- Arms the button on one item, or turns it off (no target). sample: the item is invented, so the button only looks
--- ready and never gets the attributes.
---@param btn DisenchantSecureButton|nil
---@param target DisenchantRow|nil
---@param sample boolean|nil
---@return boolean ok
---@return string|nil reason
function DisenchantButton.ApplyTarget(btn, target, sample)
	if not btn then
		return false, "no_button"
	end
	btn._clicked = false
	btn._target = nil
	local ok, reason = SetAttrs(btn, not sample and target or nil)
	if ok and target then
		btn._target = target
	end
	Look(btn, ok and target ~= nil)
	return ok, reason
end

--- Turns the button off at once: before the combat lockdown, when the window closes, or when the bags may have changed. The
--- events that the client sends in the middle of a click must not remove its item: PostClick does it.
---@param btn DisenchantSecureButton|nil
---@param reason string
---@param force boolean|nil also in the middle of a click (combat starts, the window closes)
function DisenchantButton.Clear(btn, reason, force)
	if not btn or (btn._clicked and not force) then
		return
	end
	btn._clicked = false
	local was = btn._armed
	btn._target = nil
	Look(btn, false)
	SetAttrs(btn, nil)
	if was then
		Log("debug", "button.cleared", "Disenchant button turned off", { reason = reason })
	end
end

return DisenchantButton
