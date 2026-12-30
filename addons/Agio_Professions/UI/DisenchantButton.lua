-- Secure disenchant action button (DisenchantButton.lua, #203): isolates the single SecureActionButtonTemplate behind
-- Agio.DisenchantPlanner. One hardware click casts Disenchant on one exact bag slot via macrotext:
--   /cast <Disenchant spell name>
--   /use <bag> <slot>
-- Protected attributes are NEVER modified during InCombatLockdown(). The button is disarmed on combat start, close, or any
-- uncertain target verification. Exact macro behaviour on client build 16001 must be verified in game (see report).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local DisenchantButton = {}
Agio.UI.DisenchantButton = DisenchantButton

local LOG = "disenchant"
local Planner = Agio.DisenchantPlanner

---@class DisenchantSecureButton: Button
---@field _label FontString
---@field _variant string|nil
---@field _disabled boolean
---@field _tooltip string|nil
---@field _macro string|nil
---@field _target DisenchantRow|nil
---@field _verify (fun(): boolean, string|nil)|nil
---@field _onRefused (fun(reason: string))|nil
---@field _onTooltip (fun(self: DisenchantSecureButton))|nil
---@field _onTooltipHide (fun())|nil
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

local function SetAttrs(btn, macro)
	if InCombat() then
		Log("warn", "button.combat_refused", "Refused protected attribute change in combat")
		return false, "in_combat"
	end
	if btn._macro == macro then
		return true, nil
	end
	local ok, err = Agio.SafeCall(LOG, "button.set_attribute", function()
		if macro then
			btn:SetAttribute("type", "macro")
			btn:SetAttribute("macrotext", macro)
		else
			btn:SetAttribute("type", nil)
			btn:SetAttribute("macrotext", nil)
		end
	end)
	if not ok then
		Log("error", "button.attribute_error", "Failed to update secure button attributes", { err = tostring(err) })
		return false, "attribute_error"
	end
	btn._macro = macro
	return true, nil
end

--- Creates the secure action button inside `parent`. Called lazily when the Disenchant window first opens.
---@param parent Frame
---@param opts { label: string, width: number, height: number, onVerify: (fun(): boolean, string|nil), onRefused: fun(reason: string), onTooltip: fun(self: DisenchantSecureButton), onTooltipHide: fun() }
---@return DisenchantSecureButton
function DisenchantButton.Create(parent, opts)
	local Theme = Agio.Theme
	local btn = _G.CreateFrame("Button", "AgioDisenchantNextButton", parent, "SecureActionButtonTemplate") --[[@as DisenchantSecureButton]]
	btn:SetSize(opts.width or 248, opts.height or 32)
	-- One action per click, on release, regardless of the player's cast-on-key-down preference.
	btn:RegisterForClicks("LeftButtonUp")
	if not InCombat() then
		btn:SetAttribute("useOnKeyDown", false)
	end
	btn._disabled = true
	btn._macro = nil
	btn._verify = opts.onVerify
	btn._onRefused = opts.onRefused
	btn._onTooltip = opts.onTooltip
	btn._onTooltipHide = opts.onTooltipHide

	btn._variant = "primary"
	btn._label = Theme.CreateText(btn, "button_on", "btpt")
	btn._label:SetPoint("CENTER", btn, "CENTER", 0, 0)
	btn._label:SetText(opts.label or "")
	Theme.Paint(btn, "button.primary", { label = btn._label })
	btn:SetAlpha(0.45)

	btn:SetScript("PreClick", function(self)
		if self._disabled or not self._macro then
			Log("debug", "button.click_disarmed", "Click ignored: disenchant button is disarmed")
			return
		end
		if InCombat() then
			if self._onRefused then
				self._onRefused("in_combat")
			end
			return
		end
		if self._verify then
			local ok, reason = self._verify()
			if not ok then
				SetAttrs(self, nil)
				self._disabled = true
				self:SetAlpha(0.45)
				Log("warn", "button.click_mismatch", "Disenchant click blocked: target changed before cast", { reason = reason })
				if self._onRefused then
					self._onRefused(reason or "target_uncertain")
				end
				return
			end
		end
		Log("info", "button.click", "Disenchant click dispatched", {
			itemID = self._target and self._target.itemID or nil,
			bag = self._target and self._target.bag or nil,
			slot = self._target and self._target.slot or nil,
		})
	end)

	btn:SetScript("OnEnter", function(self)
		if self._onTooltip then
			self._onTooltip(self)
		end
	end)
	btn:SetScript("OnLeave", function()
		if opts.onTooltipHide then
			opts.onTooltipHide()
		end
	end)

	return btn
end

--- Arms or disarms the secure button from the planner output. Never touches protected attributes in combat.
---@param btn DisenchantSecureButton|nil
---@param target DisenchantRow|nil
---@param spellName string|nil
---@param enabled boolean
---@return boolean ok
---@return string|nil reason
function DisenchantButton.ApplyTarget(btn, target, spellName, enabled)
	if not btn then
		return false, "no_button"
	end
	if InCombat() then
		btn._disabled = true
		btn:SetAlpha(0.45)
		return false, "in_combat"
	end
	if not enabled or not target then
		btn._target = nil
		btn._disabled = true
		btn:SetAlpha(0.45)
		return SetAttrs(btn, nil)
	end
	local macro = Planner and Planner.MacroText and Planner.MacroText(spellName, target.bag, target.slot) or nil
	if not macro then
		btn._target = nil
		btn._disabled = true
		btn:SetAlpha(0.45)
		return SetAttrs(btn, nil)
	end
	local ok, reason = SetAttrs(btn, macro)
	if not ok then
		btn._target = nil
		btn._disabled = true
		btn:SetAlpha(0.45)
		return false, reason
	end
	btn._target = target
	btn._disabled = false
	btn:SetAlpha(1)
	return true, nil
end

--- Disarms the button immediately (before combat lockdown, on window close, or when target certainty is lost).
---@param btn DisenchantSecureButton|nil
---@param reason string|nil
function DisenchantButton.Clear(btn, reason)
	if not btn then
		return
	end
	btn._target = nil
	btn._disabled = true
	btn:SetAlpha(0.45)
	if not InCombat() then
		SetAttrs(btn, nil)
	end
	Log("debug", "button.cleared", "Disenchant button disarmed", { reason = reason or "clear" })
end

return DisenchantButton
