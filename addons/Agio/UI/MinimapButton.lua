local Agio = _G.Agio or {}
_G.Agio = Agio

local MinimapBtn = {}
Agio.UI.MinimapButton = MinimapBtn

local RADIUS = 80
local button = nil

local function PositionButton(btn, angleDeg)
	local rad = math.rad(angleDeg or 215)
	local x = math.cos(rad) * RADIUS
	local y = math.sin(rad) * RADIUS
	btn:ClearAllPoints()
	btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function CreateButton()
	if button or not _G.CreateFrame or not _G.Minimap then
		return button
	end
	local b = CreateFrame("Button", "AgioMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "MiddleButtonUp")
	b:RegisterForDrag("LeftButton")

	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(20, 20)
	icon:SetPoint("CENTER", 0, 1)
	-- The minimap mark: a white icon tinted with the skin's accent (token acc). Icons.Bind draws it now and again after every
	-- theme change (skin, accent, class colour), so the button follows the look at once, also at login.
	Agio.Theme.Icons.Bind(icon, "minimap_mark", "acc")

	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetSize(24, 24)
	hl:SetPoint("CENTER", 0, 1)
	hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	hl:SetBlendMode("ADD")

	-- The angle of the drag in progress is kept here and saved once, at the end of the drag (OnDragStop), not on every frame.
	local dragAngle = nil
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			if not mx or not scale or scale <= 0 then
				return
			end
			dragAngle = math.deg(math.atan2((cy / scale) - my, (cx / scale) - mx))
			PositionButton(self, dragAngle)
		end)
	end)
	b:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		if dragAngle then
			Agio.Config.Set("minimapAngle", dragAngle)
			dragAngle = nil
		end
	end)

	-- The left click opens or closes the Agio menu (UI/MinimapMenu.lua), the only way to the configuration from this button;
	-- the right click does nothing. The middle click runs the action of the module that registered it (Agio.Modules) and closes
	-- the menu.
	b:SetScript("OnClick", function(self, mouseButton)
		if mouseButton == "MiddleButton" then
			Agio.UI.MinimapMenu.Hide("button")
			local action = Agio.Modules.MinimapAction("middle")
			if action then
				Agio.SafeCall("ui", "minimap.middle", action)
			end
			return
		end
		if mouseButton ~= nil and mouseButton ~= "LeftButton" then
			return
		end
		Agio.UI.MinimapMenu.Toggle(self)
	end)

	-- The tooltip has two lines only: the title and the left click (it opens the menu). No other line.
	b:SetScript("OnEnter", function(self)
		if not _G.GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(Agio.Strings.T("minimap", "tooltip_title"), 0.863, 0.655, 0.498)
		GameTooltip:AddLine(Agio.Strings.T("minimap", "tooltip_left"), 1, 1, 1)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function()
		if _G.GameTooltip then GameTooltip:Hide() end
	end)

	PositionButton(b, Agio.Config.Get("minimapAngle"))
	local function SyncVisibility()
		local hidden = Agio.Config.Get("minimapHide") == true
		b:SetShown(not hidden)
	end
	SyncVisibility()
	if Agio.Events and Agio.Events.On then
		local cfgEv = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
		Agio.Events.On(cfgEv, function(key)
			if key == "minimapHide" then
				SyncVisibility()
			end
		end)
	end
	button = b
	return b
end

Agio.OnReady(CreateButton)
