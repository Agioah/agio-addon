-- The scalable text of Agio.Theme (SPEC §3.1, §7, R-T1..R-T6). Every visible FontString is created through Create, Register
-- or Apply: it gets the font of the active variation (Fonts.lua), its size plus the global `uiFontOffset` (0-4, default 1),
-- and the colour of its role or token. Refresh re-applies all of them (a font or theme change), RefreshLanguage re-resolves
-- the texts bound to an i18n source (a change of language), and Fit cuts a text with an ellipsis to its room.
--
-- SetItalic switches the italic of a registered text and paints it again with the same font offset and live refresh.
-- Two call forms, told apart by the third argument:
--   Text.Create(parent, role, size, layer)   a window's text: `role` is a text role (text, dim, title, accent, ...), `size`
--                                            its base size (number) or nil for the role's size;
--   Text.Create(parent, role, token, layer)  a component's text: `role` is a font role (body, button, title, ...), `token` a
--                                            colour token of the store (text, dim, acc, on, ...).
local Agio = _G.Agio or {}
_G.Agio = Agio

local Theme = Agio.Theme or {}
Agio.Theme = Theme

local Text = {}
Theme.Text = Text

-- The line of a wrapped note is 1.4 of its font size (the prototype's line height).
local NOTE_LINE_RATIO = 1.4

-- The base size of each window text role, and the font role (Fonts.lua) and colour of each one.
-- The grid roles follow the prototype's table.t: `cell` is a body cell (td, 13 px), `colhead` a column header (th, 11 px,
-- weight 600, muted) and `badge` the text of a pill (.badge, 11 px, weight 600). Base = prototype px - 1, so the default
-- text size (offset 1) renders the prototype size. Grid code uses these roles and never a magic number.
local ROLE_SIZE = { title = 13, header = 12, text = 12, small = 11, dim = 11, muted = 11, accent = 12, section = 10, warn = 12, good = 12, bad = 12,
	bar_title = 13, bar_sub = 11, cell = 12, colhead = 10, badge = 10 }
local ROLE_FONT = { title = "title", bar_title = "title", header = "header", accent = "header", section = "caps",
	text = "body", small = "small", dim = "small", muted = "small", warn = "body", good = "body", bad = "body", bar_sub = "small", cell = "body",
	colhead = "header", badge = "header" }

local FONT_OFFSET_MIN = 0
local FONT_OFFSET_MAX = 4
local FONT_OFFSET_DEFAULT = 1

---@class AgioThemeFontString: FontString
---@field _twBaseSize number|nil
---@field _twSourceHooked boolean|nil
---@field _twComposing boolean|nil
---@field _twSource table|nil
---@field _twSourceText string|nil
---@field _twJustify string|nil
---@field _twRender (fun(): string)|nil
---@field _twReplay boolean|nil
---@field _twFitCellText string|nil

---@class AgioThemeContainerFrame: Frame
---@field _twShownOnce boolean|nil

local texts = setmetatable({}, { __mode = "k" }) -- FontString -> { role, size, token, colour, applied* }
local fontSubs = {}

local MAX_FONT_RETRIES = 5
local ADDON_FONT_PREFIX = "Interface\\AddOns\\"
local pendingRetries = setmetatable({}, { __mode = "k" }) -- FontString -> retry entry
local loggedFallbacks = {}
local retryDriver = nil

-- Cold-start re-text machinery: the texts waiting for a later frame and the batched passes.
local enabled = type(_G.CreateFrame) == "function"
local pending = setmetatable({}, { __mode = "k" })
local showNext = setmetatable({}, { __mode = "k" })
local showQuarter = setmetatable({}, { __mode = "k" })
local showOneSecond = setmetatable({}, { __mode = "k" })
local nextArmed = false
local quarterArmed = false
local oneSecondArmed = false
local loadingGeneration = 0
local retrySameAt = nil
local retrySameCount = 0
local MAX_SAME_TIME_RETRIES = 3

local Composing
local FontFlags
local QueueFontRetry
local ScheduleNext
local RunShowPass

local function NowSeconds()
	if type(_G.GetTime) == "function" then
		local ok, now = pcall(_G.GetTime)
		if ok and type(now) == "number" then
			return now
		end
	end
	return 0
end

local function IsAddonFont(path)
	return type(path) == "string" and path:sub(1, #ADDON_FONT_PREFIX) == ADDON_FONT_PREFIX
end

local function IsFontString(fs)
	if type(fs) ~= "table" then
		return false
	end
	if type(fs.GetObjectType) ~= "function" then
		return true
	end
	local ok, kind = pcall(fs.GetObjectType, fs)
	if not ok then
		return false
	end
	if kind == nil then
		return true
	end
	return kind == "FontString"
end

local function SamePath(a, b)
	if a == b then
		return true
	end
	if type(a) ~= "string" or type(b) ~= "string" then
		return false
	end
	return a:lower():gsub("\\", "/") == b:lower():gsub("\\", "/")
end

local function SameFace(path, size, flags, otherPath, otherSize, otherFlags)
	return SamePath(path, otherPath)
		and type(size) == "number" and type(otherSize) == "number" and math.abs(size - otherSize) < 0.01
		and tostring(flags or "") == tostring(otherFlags or "")
end

local function ReadRealFont(fs)
	if type(fs.GetFont) ~= "function" then
		return false, nil
	end
	local ok, path, size, flags = Agio.SafeCall("theme", "text.getfont", fs.GetFont, fs)
	if not ok or type(path) ~= "string" or path == "" then
		return true, nil
	end
	return true, { path = path, size = size, flags = flags or "" }
end

local function RememberFont(fs, spec, path, size, flags)
	spec.appliedPath = path
	spec.appliedSize = size
	spec.appliedFlags = flags
	spec.appliedOk = true
	spec.fontSetAt = NowSeconds()
	local available, real = ReadRealFont(fs)
	if available then
		spec.realFont = real
	end
end

local function NeedsFont(fs, spec, path, size, flags)
	local sameWanted = spec.appliedOk == true
		and SamePath(spec.appliedPath, path)
		and SameFace(spec.appliedPath, spec.appliedSize, spec.appliedFlags, path, size, flags)
	if not sameWanted then
		return true
	end
	if type(fs.GetFont) ~= "function" then
		return false
	end
	local available, real = ReadRealFont(fs)
	if not available or real == nil then
		return false
	end
	if SameFace(real.path, real.size, real.flags, path, size, flags) then
		return false
	end
	local remembered = spec.realFont
	if remembered and SameFace(real.path, real.size, real.flags, remembered.path, remembered.size, remembered.flags) then
		return false
	end
	return true
end

local function RetextLater(spec)
	return not spec or not spec.fontSetAt or NowSeconds() > spec.fontSetAt + 1e-6
end

local function IsEffectivelyShown(fs)
	local f = fs
	local depth = 0
	while type(f) == "table" and depth < 32 do
		if type(f.IsShown) == "function" then
			local ok, shown = pcall(f.IsShown, f)
			if ok and shown == false then
				return false
			end
		elseif type(f.IsVisible) == "function" then
			local ok, shown = pcall(f.IsVisible, f)
			if ok and shown == false then
				return false
			end
		end
		local parent = type(f.GetParent) == "function" and f:GetParent() or nil
		if parent == f or type(parent) ~= "table" then
			break
		end
		f = parent
		depth = depth + 1
	end
	return true
end

local function After(delay, fn)
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		timer.After(delay or 0, function()
			Agio.SafeCall("theme", "text.timer", fn)
		end)
	end
end

local function CurrentTextOf(fs)
	if type(fs.GetText) ~= "function" or type(fs.SetText) ~= "function" then
		return nil
	end
	local ok, current = pcall(fs.GetText, fs)
	if not ok or type(current) ~= "string" or current == "" then
		return nil
	end
	return current
end

local ELLIPSIS = "…"

-- The whole text of a grid cell, cut to the room its column gives it. The whole text is set first and the room is read from
-- it: the width of a cut text is its own ellipsis, so a client that reports the drawn width would keep the cell at the width
-- of the placeholder or of the last cut and never grow back (the names stuck on "…"). The whole text stays while the room is
-- unknown (width 0, before the first layout) and while no character fits beside the ellipsis: a bare "…" tells nothing.
-- The whole text stays in `_twFitCellText`, so a later pass (a show, a width or a language change) cuts it again to the room
-- then given. Returns true when the room was known.
---@param fs AgioThemeFontString
---@param full string
---@return boolean
local function FitCellRoom(fs, full)
	Composing(fs, fs.SetText, fs, full)
	fs._twFitCellText = full
	local w = fs.GetWidth and fs:GetWidth() or 0
	if type(w) ~= "number" or w <= 0 then
		return false
	end
	local shown = Text.Fit(fs, full, w)
	fs._twFitCellText = full
	if shown == ELLIPSIS then
		Composing(fs, fs.SetText, fs, full)
	end
	return true
end

local function Retext(fs, current)
	local fitText = fs._twFitCellText
	if type(fitText) == "string" then
		if FitCellRoom(fs, fitText) then
			return
		end
		current = fitText
	end
	Composing(fs, function()
		fs:SetText(current .. " ")
		local saved = fs._twReplay
		fs._twReplay = true
		local setOk, setErr = pcall(fs.SetText, fs, current)
		fs._twReplay = saved
		if not setOk then
			error(setErr, 0)
		end
	end)
end

--- Re-texts a visible, non-empty registered text with a trailing space and then its exact text, inside Composing: the
--- i18n source, the render function and the language refresh stay. It never calls SetFont, and only acts on FontStrings.
---@param fs FontString
---@return boolean retexted
function Text.RetextNow(fs)
	---@cast fs AgioThemeFontString
	if not fs or not texts[fs] or not IsFontString(fs) then
		return false
	end
	if not IsEffectivelyShown(fs) then
		return false
	end
	local current = CurrentTextOf(fs)
	if not current then
		return false
	end
	Retext(fs, current)
	return true
end

--- Sets the horizontal justification of a text. The client keeps the old layout when only the justification changes, so a
--- changed value re-texts the visible text (RetextNow: the i18n source and the render stay, SetFont is never called). A
--- text that is not shown yet is re-texted when its container is shown. The same value does nothing.
---@param fs FontString
---@param justify "LEFT"|"CENTER"|"RIGHT"
---@return boolean changed
function Text.SetAlign(fs, justify)
	---@cast fs AgioThemeFontString
	if not fs or type(fs.SetJustifyH) ~= "function" then
		return false
	end
	if fs._twJustify == justify then
		return false
	end
	fs._twJustify = justify
	fs:SetJustifyH(justify)
	if not texts[fs] then
		return true
	end
	if not Text.RetextNow(fs) and enabled and IsFontString(fs) then
		pending[fs] = true
		ScheduleNext()
	end
	return true
end

local function AllowTooEarlyRetry()
	local now = NowSeconds()
	if retrySameAt == now then
		if retrySameCount >= MAX_SAME_TIME_RETRIES then
			return false
		end
		retrySameCount = retrySameCount + 1
	else
		retrySameAt = now
		retrySameCount = 1
	end
	return true
end

-- One pass over every registered text for the whole batch of containers: the parent chain is climbed once per text.
local function RewriteInContainers(containers)
	local needsRetry = false
	for fs, spec in pairs(texts) do
		if spec and IsFontString(fs) then
			local matched, visible = false, true
			local f = fs
			local depth = 0
			while type(f) == "table" and depth < 32 do
				if containers[f] then
					matched = true
				end
				if type(f.IsShown) == "function" then
					local ok, shown = pcall(f.IsShown, f)
					if ok and shown == false then
						visible = false
						break
					end
				elseif type(f.IsVisible) == "function" then
					local ok, shown = pcall(f.IsVisible, f)
					if ok and shown == false then
						visible = false
						break
					end
				end
				local parent = type(f.GetParent) == "function" and f:GetParent() or nil
				if parent == f or type(parent) ~= "table" then
					break
				end
				f = parent
				depth = depth + 1
			end
			if matched and visible then
				local current = CurrentTextOf(fs)
				if current then
					if type(fs._twFitCellText) == "string" then
						if FitCellRoom(fs, fs._twFitCellText) then
							pending[fs] = nil
						end
					elseif RetextLater(spec) then
						Retext(fs, current)
						pending[fs] = nil
					else
						pending[fs] = true
						needsRetry = true
					end
				end
			end
		end
	end
	return needsRetry
end

local function FlushPending()
	local batch = {}
	for fs in pairs(pending) do
		batch[#batch + 1] = fs
	end
	local needsRetry = false
	for i = 1, #batch do
		local fs = batch[i]
		local spec = texts[fs]
		if not spec or not IsFontString(fs) then
			pending[fs] = nil
		elseif IsEffectivelyShown(fs) then
			local current = CurrentTextOf(fs)
			if current then
				if RetextLater(spec) then
					Retext(fs, current)
					pending[fs] = nil
				else
					needsRetry = true
				end
			end
		end
	end
	return needsRetry
end

RunShowPass = function(batch)
	local containers = {}
	for container in pairs(batch) do
		containers[container] = true
		batch[container] = nil
	end
	if next(containers) == nil then
		return
	end
	if RewriteInContainers(containers) and AllowTooEarlyRetry() then
		ScheduleNext(true)
	end
end

local function RunNext()
	nextArmed = false
	local needsRetry = FlushPending()
	local containers = {}
	for container in pairs(showNext) do
		containers[container] = true
		showNext[container] = nil
	end
	if next(containers) ~= nil and RewriteInContainers(containers) then
		needsRetry = true
	end
	if needsRetry and AllowTooEarlyRetry() then
		ScheduleNext(true)
	end
end

ScheduleNext = function(force)
	if not enabled or nextArmed then
		return
	end
	if not force and next(pending) == nil and next(showNext) == nil then
		return
	end
	nextArmed = true
	After(0, RunNext)
end

--- Re-texts the visible texts under a shown container one frame after the show, and once more at 0.25 s and 1 s the
--- first time that container is shown in the session. Calls in the same frame are batched.
---@param container Frame|nil
function Text.OnContainerShown(container)
	if not enabled then
		return
	end
	if not container or type(container) ~= "table" then
		return
	end
	if not IsEffectivelyShown(container) then
		return
	end
	---@cast container AgioThemeContainerFrame
	showNext[container] = true
	ScheduleNext()
	if not container._twShownOnce then
		container._twShownOnce = true
		showQuarter[container] = true
		if not quarterArmed then
			quarterArmed = true
			After(0.25, function()
				quarterArmed = false
				RunShowPass(showQuarter)
			end)
		end
		showOneSecond[container] = true
		if not oneSecondArmed then
			oneSecondArmed = true
			After(1, function()
				oneSecondArmed = false
				RunShowPass(showOneSecond)
			end)
		end
	end
end

local function LoadingPass()
	local needsRetry = FlushPending()
	for fs, spec in pairs(texts) do
		if spec and IsFontString(fs) and IsAddonFont(spec.appliedPath) and IsEffectivelyShown(fs) then
			local current = CurrentTextOf(fs)
			if current then
				if RetextLater(spec) then
					Retext(fs, current)
					pending[fs] = nil
				else
					pending[fs] = true
					needsRetry = true
				end
			end
		end
	end
	if needsRetry and AllowTooEarlyRetry() then
		ScheduleNext(true)
	end
end

local function OnLoadingScreenDisabled()
	if not enabled then
		return
	end
	loadingGeneration = loadingGeneration + 1
	local gen = loadingGeneration
	local function pass()
		if gen ~= loadingGeneration then
			return
		end
		LoadingPass()
	end
	After(0, pass)
	After(1, pass)
	After(3, pass)
end

--- Offline tests: forgets registered texts, the cold-start state (pending re-texts and batched passes) and the retry state.
function Text.ResetForTests()
	enabled = type(_G.CreateFrame) == "function"
	texts = setmetatable({}, { __mode = "k" })
	pending = setmetatable({}, { __mode = "k" })
	showNext = setmetatable({}, { __mode = "k" })
	showQuarter = setmetatable({}, { __mode = "k" })
	showOneSecond = setmetatable({}, { __mode = "k" })
	nextArmed = false
	quarterArmed = false
	oneSecondArmed = false
	loadingGeneration = loadingGeneration + 1
	retrySameAt = nil
	retrySameCount = 0
	pendingRetries = setmetatable({}, { __mode = "k" })
	loggedFallbacks = {}
	if retryDriver then
		if retryDriver.SetScript then
			retryDriver:SetScript("OnUpdate", nil)
		end
		if retryDriver.Hide then
			retryDriver:Hide()
		end
	end
	retryDriver = nil
end

local function StopRetryDriver()
	if retryDriver then
		if retryDriver.SetScript then
			retryDriver:SetScript("OnUpdate", nil)
		end
		if retryDriver.Hide then
			retryDriver:Hide()
		end
	end
end

local function LogFallbackOnce(entry)
	local family = tostring(entry.family or "unknown")
	local weight = tostring(entry.weight or "unknown")
	local size = tostring(entry.size or "unknown")
	local key = family .. "|" .. weight .. "|" .. size
	if loggedFallbacks[key] then
		return
	end
	loggedFallbacks[key] = true
	if type(Agio.Log) == "function" then
		Agio.Log("warn", "theme", "text.font_fallback", "Falling back to default font after retries failed", {
			family = family,
			weight = entry.weight,
			size = entry.size,
		})
	end
end

local function ApplyLastResortFallback(fs, entry)
	local fallbackPath = _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
	local ok = false
	if fs.SetFont then
		local called, fontSet = Agio.SafeCall("theme", "text.fallback_font", fs.SetFont, fs, fallbackPath, entry.size, entry.flags)
		ok = called == true and fontSet ~= false
	end
	if ok then
		RememberFont(fs, entry.spec, fallbackPath, entry.size, entry.flags)
	elseif fs.SetFontObject then
		Agio.SafeCall("theme", "text.fallback", fs.SetFontObject, fs, "GameFontHighlightSmall")
	end
	if enabled and IsFontString(fs) then
		pending[fs] = true
		ScheduleNext()
	end
	LogFallbackOnce(entry)
end

--- Retries failed SetFont calls on pending texts up to MAX_FONT_RETRIES attempts, then applies a fallback font.
function Text.ProcessRetries()
	if next(pendingRetries) == nil then
		StopRetryDriver()
		return
	end
	local batch = {}
	for fs, entry in pairs(pendingRetries) do
		batch[#batch + 1] = { fs = fs, entry = entry }
	end
	for i = 1, #batch do
		local fs = batch[i].fs
		local entry = batch[i].entry
		if texts[fs] ~= entry.spec then
			pendingRetries[fs] = nil
		else
			local ok = false
			if fs.SetFont then
				local called, fontSet = Agio.SafeCall("theme", "text.setfont", fs.SetFont, fs, entry.path, entry.size, entry.flags)
				ok = called == true and fontSet ~= false
			end
			if ok then
				RememberFont(fs, entry.spec, entry.path, entry.size, entry.flags)
				pendingRetries[fs] = nil
				if enabled and IsFontString(fs) then
					pending[fs] = true
					ScheduleNext()
				end
			else
				entry.attempts = entry.attempts + 1
				if entry.attempts >= MAX_FONT_RETRIES then
					pendingRetries[fs] = nil
					ApplyLastResortFallback(fs, entry)
				end
			end
		end
	end
	if next(pendingRetries) == nil then
		StopRetryDriver()
	end
end

---@return number
function Text.PendingRetryCount()
	local n = 0
	for _ in pairs(pendingRetries) do
		n = n + 1
	end
	return n
end

local function EnsureRetryDriver()
	if next(pendingRetries) == nil then
		return
	end
	if not retryDriver and type(_G.CreateFrame) == "function" then
		local ok, f = pcall(_G.CreateFrame, "Frame")
		if ok and f then
			retryDriver = f
		end
	end
	if retryDriver then
		if retryDriver.SetScript then
			retryDriver:SetScript("OnUpdate", Text.ProcessRetries)
		end
		if retryDriver.Show then
			retryDriver:Show()
		end
	end
end

--- Hands a text whose exact SetFont failed to the retry path: a fallback font object replaces it and the exact font is
--- retried on later frames.
QueueFontRetry = function(fs, spec, path, size, flags, family, weight)
	spec.appliedOk = false
	pending[fs] = nil
	if fs.SetFontObject then
		Agio.SafeCall("theme", "text.fallback", fs.SetFontObject, fs, "GameFontHighlightSmall")
	end
	if family == nil and type(Theme.FontMetaOf) == "function" then
		family, weight = Theme.FontMetaOf(spec.fontRole)
	end
	pendingRetries[fs] = {
		spec = spec,
		path = path,
		size = size,
		flags = flags,
		attempts = 1,
		family = family,
		weight = weight,
	}
	EnsureRetryDriver()
end

local function ClampFontOffset(val)
	local n = tonumber(val)
	if not n then
		return FONT_OFFSET_DEFAULT
	end
	n = math.floor(n + 0.5)
	if n < FONT_OFFSET_MIN then
		return FONT_OFFSET_MIN
	end
	if n > FONT_OFFSET_MAX then
		return FONT_OFFSET_MAX
	end
	return n
end

---@return number
function Text.FontOffset()
	if Agio.Config and Agio.Config.Get then
		return ClampFontOffset(Agio.Config.Get("uiFontOffset"))
	end
	return FONT_OFFSET_DEFAULT
end

--- The colour token of a window text role.
---@param role string
---@return string
local function TokenOfRole(role)
	if role == "accent" or role == "title" then
		return "acc"
	elseif role == "bar_sub" then
		return "dim"
	elseif role == "dim" then
		return "dim"
	elseif role == "muted" or role == "section" or role == "colhead" then
		return "muted"
	elseif role == "warn" then
		return "warn"
	elseif role == "good" then
		return "good"
	elseif role == "bad" then
		return "bad"
	end
	return "text"
end

---@param spec table
---@return table RGBA
local function ColourOf(spec)
	local token = spec.token or TokenOfRole(spec.role)
	local r, g, b, a = Theme.Get(token)
	return { r, g, b, a }
end

-- A text bound to what it shows, so a change of language re-resolves it (RefreshLanguage): a text set from a T call is
-- bound to that call; a text set with SetComposed to its render function; any other text keeps its text.
local function HookSetText(fs)
	if fs._twSourceHooked or type(fs.SetText) ~= "function" then
		return
	end
	fs._twSourceHooked = true
	local setText = fs.SetText
	function fs:SetText(value)
		if not self._twComposing then
			self._twRender = nil
			self._twFitCellText = nil
			if not (self._twSource and type(value) == "string" and self._twSourceText == value) then
				self._twSource = type(value) == "string" and Agio.Strings.SourceOf(value) or nil
				self._twSourceText = self._twSource and value or nil
			end
		end
		local result = setText(self, value)
		if enabled and pending[self] and not self._twComposing then
			local text = value == nil and "" or tostring(value)
			if text ~= "" and IsEffectivelyShown(self) then
				ScheduleNext()
			end
		end
		return result
	end
end

local function ScheduleIfPending(fs)
	if enabled and pending[fs] then
		ScheduleNext()
	end
end

function Composing(fs, fn, ...)
	local saved = fs._twComposing
	fs._twComposing = true
	local ok, a, b = pcall(fn, ...)
	fs._twComposing = saved
	if not ok then
		error(a, 0)
	end
	return a, b
end

--- Sets `fs` to the text `render()` returns and keeps it in the current language (render runs again on a change).
---@param fs FontString
---@param render fun(): string
---@return string|nil
function Text.SetComposed(fs, render)
	---@cast fs AgioThemeFontString
	if not fs or type(render) ~= "function" then
		return nil
	end
	HookSetText(fs)
	if not texts[fs] then
		Agio.Log("warn", "theme", "text.composed_unregistered", "A composed text is not on the text API: it will not follow the language")
	end
	local text = tostring(render() or "")
	Composing(fs, fs.SetText, fs, text)
	fs._twSource, fs._twSourceText = nil, nil
	fs._twRender = render
	ScheduleIfPending(fs)
	return text
end

--- The client's font flags of a text: the variation's flags, plus ITALIC when the text is italic.
---@param flags string|nil
---@param italic boolean|nil
---@return string
function FontFlags(flags, italic)
	local base = flags or ""
	if italic ~= true then
		return base
	end
	if base == "" then
		return "ITALIC"
	end
	return base .. ", ITALIC"
end

--- Paints the font, the size and the colour of a registered text from its spec. SetFont is called only when the font the
--- client reports differs from the wanted one; a repaint with the same font never touches the font or the text.
---@param fs AgioThemeFontString
---@param spec table
local function Paint(fs, spec)
	local fontRole = spec.fontRole
	local path, baseSize, flags, shadow = Theme.FontFor(fontRole, spec.script)
	local family, weight
	if type(Theme.FontMetaOf) == "function" then
		family, weight = Theme.FontMetaOf(fontRole)
	end
	local size
	if spec.size then
		size = math.max(6, spec.size + Text.FontOffset())
	else
		size = baseSize
	end
	local finalFlags = FontFlags(flags, spec.italic)
	if NeedsFont(fs, spec, path, size, finalFlags) then
		local ok = false
		if fs.SetFont then
			local called, fontSet = Agio.SafeCall("theme", "text.setfont", fs.SetFont, fs, path, size, finalFlags)
			ok = called == true and fontSet ~= false
		end
		if ok then
			RememberFont(fs, spec, path, size, finalFlags)
			pendingRetries[fs] = nil
			if enabled and IsFontString(fs) then
				pending[fs] = true
				ScheduleNext()
			end
		else
			QueueFontRetry(fs, spec, path, size, finalFlags, family, weight)
		end
	end
	if fs.SetShadowOffset then
		if shadow then
			fs:SetShadowOffset(1, -1)
			if fs.SetShadowColor then
				fs:SetShadowColor(0, 0, 0, 0.85)
			end
		else
			fs:SetShadowOffset(0, 0)
		end
	end
	local colour = ColourOf(spec)
	if fs.SetTextColor then
		fs:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1)
	end
	spec.colour = colour
end

--- Applies the font (always before SetText: a Forever requirement), the size and the colour of a text.
---@param fs FontString
---@param role string|nil a window text role or a font role
---@param sizeOrToken number|string|nil the base size (window form) or a colour token (component form)
---@param script string|nil the script language of the text (a select item's own name); nil draws it in the language shown
function Text.Apply(fs, role, sizeOrToken, script)
	---@cast fs AgioThemeFontString
	if not fs then
		return
	end
	HookSetText(fs)
	local spec
	if type(sizeOrToken) == "string" then
		spec = { role = role or "body", fontRole = role or "body", token = sizeOrToken }
	else
		local resolvedRole = role or "text"
		local fontRole = ROLE_FONT[resolvedRole] or resolvedRole
		local baseSize = sizeOrToken or fs._twBaseSize or ROLE_SIZE[resolvedRole] or 11
		fs._twBaseSize = baseSize
		spec = { role = resolvedRole, fontRole = fontRole, size = baseSize }
	end
	spec.script = script
	local prev = texts[fs]
	if prev then
		spec.italic = prev.italic
		spec.appliedPath = prev.appliedPath
		spec.appliedSize = prev.appliedSize
		spec.appliedFlags = prev.appliedFlags
		spec.appliedOk = prev.appliedOk
		spec.fontSetAt = prev.fontSetAt
		spec.realFont = prev.realFont
	end
	texts[fs] = spec
	Paint(fs, spec)
end

--- Sets the line spacing of a wrapped note so that its lines sit on `lineH` px (default: 1.4 of the font size, the
--- prototype's note line). The client sets a text line on its font's height: the rest of the line goes between the lines.
--- Call it after each text the note takes, as the note's font can change.
---@param fs table the note (a FontString)
---@param lineH number|nil
function Text.SetNoteLines(fs, lineH)
	local _, size = fs:GetFont()
	size = tonumber(size) or 12
	fs:SetSpacing(0)
	local h = tonumber(fs.GetLineHeight and fs:GetLineHeight()) or 0
	local want = tonumber(lineH) or NOTE_LINE_RATIO * size
	fs:SetSpacing(math.max(0, want - (h > 0 and h or size)))
end

--- Sets the italic of a registered text and paints it again: the font offset and the live refresh still apply. A text that
--- Create or Apply did not register is left as it is.
---@param fs FontString
---@param on boolean
---@return boolean registered
function Text.SetItalic(fs, on)
	---@cast fs AgioThemeFontString
	local spec = fs and texts[fs] or nil
	if not spec then
		return false
	end
	local italic = on == true
	if spec.italic ~= italic then
		spec.italic = italic
		Paint(fs, spec)
	end
	return true
end

--- Registers a text. Two forms: Register(fs, baseSize, role) (window) or Register(fs, role, token) (component).
---@param fs FontString|nil
---@param a number|string|nil
---@param b string|nil
---@return FontString|nil
function Text.Register(fs, a, b)
	if not fs then
		return nil
	end
	if type(a) == "string" then
		Text.Apply(fs, a, b)
	else
		Text.Apply(fs, b or "text", a)
	end
	return fs
end

--- Registers a layout callback that runs after the global text size or the theme changes (re-measure, re-layout).
---@param fn fun()
function Text.OnFontsChanged(fn)
	if type(fn) == "function" then
		fontSubs[#fontSubs + 1] = fn
	end
end

--- Width of a text as the client measures it, or `fallback` when there is no measure.
---@param fs table|nil
---@param fallback number|nil
---@return number|nil
function Text.Measure(fs, fallback)
	local w = fs and fs.GetStringWidth and fs:GetStringWidth()
	if type(w) == "number" then
		return math.ceil(w)
	end
	return fallback
end

-- The pieces a cut may stop between: whole UTF-8 characters, and the client's escape sequences as one piece each.
local function Tokens(full)
	local chars, open = {}, {}
	local colour = false
	local i, n = 1, #full
	while i <= n do
		local piece
		if full:sub(i, i) == "|" then
			local nxt = full:sub(i + 1, i + 1)
			if nxt == "c" and full:sub(i + 2, i + 9):match("^%x%x%x%x%x%x%x%x$") then
				piece, colour = full:sub(i, i + 9), true
			elseif nxt == "r" then
				piece, colour = "|r", false
			elseif nxt == "T" then
				local stop = full:find("|t", i + 2, true)
				piece = stop and full:sub(i, stop + 1) or nil
			elseif nxt == "|" then
				piece = "||"
			end
		end
		piece = piece or full:match("^[%z\1-\127\194-\244][\128-\191]*", i) or full:sub(i, i)
		chars[#chars + 1] = piece
		open[#chars] = colour
		i = i + #piece
	end
	return chars, open
end

local function Prefix(chars, open, count)
	return table.concat(chars, "", 1, count) .. "…" .. ((count > 0 and open[count]) and "|r" or "")
end

local function FitInto(fs, full, maxW)
	fs:SetText(full)
	local width = Text.Measure(fs, nil)
	if not width or not maxW or maxW <= 0 or width <= maxW then
		return full, width
	end
	local chars, open = Tokens(full)
	local lo, hi = 0, #chars
	while lo < hi do
		local mid = math.floor((lo + hi + 1) / 2)
		fs:SetText(Prefix(chars, open, mid))
		if (Text.Measure(fs, 0) or 0) <= maxW then
			lo = mid
		else
			hi = mid - 1
		end
	end
	local shown = Prefix(chars, open, lo)
	fs:SetText(shown)
	if lo == 0 and full ~= "" then
		local ew = fs.GetStringWidth and fs:GetStringWidth()
		if type(ew) == "number" and math.ceil(ew) > maxW then
			fs:SetText(full)
			return full, width
		end
	end
	return shown, width
end

--- Sets `fs` to `text` cut with an ellipsis so it draws within `maxW` (whole UTF-8 characters, colour codes kept whole).
--- `text` is a string or a render function; a text from a T call or a render is cut again on a change of language.
---@param fs table
---@param text string|fun(): string
---@param maxW number|nil
---@return string shown
---@return number|nil fullWidth
function Text.Fit(fs, text, maxW)
	fs._twFitCellText = nil
	local render = type(text) == "function" and text or nil
	local full = render and tostring(render() or "") or tostring(text or "")
	local source = (not render) and Agio.Strings.SourceOf(full) or nil
	local shown, width = Composing(fs, FitInto, fs, full, maxW)
	fs._twSource, fs._twSourceText = nil, nil
	if render or source then
		fs._twRender = function()
			local now = render and tostring(render() or "") or Agio.Strings.Resolve(source)
			return (Composing(fs, FitInto, fs, now, maxW))
		end
	else
		fs._twRender = nil
	end
	ScheduleIfPending(fs)
	return shown, width
end

-- The capitals of the letters of the languages the addon translates (de, fr, it, pt, ru), in UTF-8. string.upper leaves
-- every one of them alone. The Latin-1 accents are U+00E0 to U+00FE (the division sign U+00F7 has no capital; the German
-- sharp s U+00DF stays as it is), then the y with diaeresis (U+00FF) and the oe ligature (U+0153), then the Cyrillic
-- letters of U+0430 to U+045F, the yo included. Korean and Chinese have no case and no byte of their characters is a lead
-- byte of this table, so they pass through unchanged.
---@param cp integer a code point up to U+07FF
---@return string its two UTF-8 bytes
local function Utf8Pair(cp)
	return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
end

local UPPER_UTF8 = {}
for cp = 0xE0, 0xFE do
	if cp ~= 0xF7 then
		UPPER_UTF8[Utf8Pair(cp)] = Utf8Pair(cp - 0x20)
	end
end
UPPER_UTF8[Utf8Pair(0xFF)] = Utf8Pair(0x178)
UPPER_UTF8[Utf8Pair(0x153)] = Utf8Pair(0x152)
for cp = 0x430, 0x45F do
	UPPER_UTF8[Utf8Pair(cp)] = Utf8Pair(cp >= 0x450 and cp - 0x50 or cp - 0x20)
end

--- Uppercase of a text: ASCII, then the letters of the translated languages (the table above). A text with no lead byte
--- of those letters is only upper-cased as ASCII.
---@param text any
---@return string
function Text.Upper(text)
	local s = string.upper(tostring(text or ""))
	if not s:find("[\195\197\208\209]") then
		return s
	end
	return (s:gsub("[\195\197\208\209][\128-\191]", UPPER_UTF8))
end

--- A label (.lb) as the skins write it: always capitals.
---@param text string
---@return string
function Text.Caps(text)
	return Text.Upper(text)
end

--- A grid cell cut with an ellipsis to the width its column gives it (one line, the prototype td rule). A cell with no width
--- yet (before its first layout) takes the text whole and re-fits once laid out on show. The room is read with the whole
--- text set, and a cut that would be a bare ellipsis keeps the whole text (see FitCellRoom).
---@param fs FontString
---@param text string
function Text.FitCell(fs, text)
	---@cast fs AgioThemeFontString
	FitCellRoom(fs, tostring(text or ""))
end

--- The muted colour of a secondary grid cell (the prototype's .m), painted at each render from the muted token.
---@param fs FontString
function Text.MutedCell(fs)
	local m = Agio.Theme.Token("muted")
	Agio.Theme.SetTextColor(fs, m[1], m[2], m[3], m[4])
end

--- Sizes a button to its label (measured, plus a margin), never narrower than `minW`.
---@param btn table
---@param minW number|nil
function Text.FitButton(btn, minW)
	if not btn then
		return
	end
	if minW == nil and type(btn.Fit) == "function" then
		btn:Fit()
		return
	end
	if type(btn._minWidth) == "number" and (minW or 0) > btn._minWidth then
		btn._minWidth = minW
	end
	local w = Text.Measure(btn._label, nil)
	btn:SetWidth(w and math.max(minW or 0, w + 16) or (minW or 0))
end

--- Re-applies the font, the size and the colour of every registered text.
function Text.ApplyAll()
	for fs, spec in pairs(texts) do
		Paint(fs, spec)
	end
end

--- Runs the layout callbacks registered with OnFontsChanged.
function Text.RunLayouts()
	for i = 1, #fontSubs do
		Agio.SafeCall("theme", "theme.fonts.layout", fontSubs[i])
	end
end

--- A font or theme change: paints every text once, then the layouts re-measure.
function Text.Refresh()
	Text.ApplyAll()
	Text.RunLayouts()
end

--- Re-resolves every text bound to a source (a change of language), then the layouts re-measure. Returns the count.
---@return number
function Text.RefreshLanguage()
	local updated = 0
	for fs in pairs(texts) do
		local render, source = fs._twRender, fs._twSource
		if type(fs.GetText) == "function" and (render or source) then
			local called, now
			if render then
				called, now = Agio.SafeCall("theme", "text.render", render)
			else
				called, now = Agio.SafeCall("theme", "text.resolve", Agio.Strings.Resolve, source)
			end
			if called and type(now) == "string" and now ~= fs:GetText() then
				Agio.SafeCall("theme", "text.set", Composing, fs, fs.SetText, fs, now)
				if source then
					fs._twSourceText = now
				end
				ScheduleIfPending(fs)
				updated = updated + 1
			end
		end
	end
	Text.RunLayouts()
	Agio.Log("info", "theme", "text.language", "Texts re-resolved for the new language", { updated = updated })
	return updated
end

if Agio.Events and Agio.Events.On then
	local langEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED) or "LANGUAGE_CHANGED"
	Agio.Events.On(langEvent, function()
		Text.RefreshLanguage()
	end)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("LOADING_SCREEN_DISABLED", OnLoadingScreenDisabled)
end

--- Applies the global text size (0-4) to every text. The theme never writes a preference: the configuration saves uiFontOffset
--- (Agio.Config.Set) first and then calls this to repaint. When the saved value is not `offset`, the texts keep the saved
--- size, a warning is logged, and the saved value is returned.
local paintedOffset = nil -- the text size the last SetOffset painted: the same size again repaints nothing

---@param offset number
---@return number applied the text size in use
function Text.SetOffset(offset)
	local clamped = ClampFontOffset(offset)
	local saved = Text.FontOffset()
	if saved ~= clamped then
		Agio.Log("warn", "theme", "text.offset_unsaved", "A text size was applied before it was saved: the saved size is kept", {
			offset = clamped, saved = saved,
		})
	end
	if paintedOffset ~= saved then
		paintedOffset = saved
		Text.Refresh()
	end
	return saved
end

-- The client draws the capitals of a 13 px text one pixel above the middle of its box; at the other sizes they sit on it.
local HIGH_SIZE = 13

--- The y offset that puts the capitals of a text of `role` on the middle line of the box it is anchored to, as CSS does.
---@param role string a font role
---@return number
function Text.MiddleY(role)
	local _, size = Theme.FontFor(role)
	return size == HIGH_SIZE and -1 or 0
end

--- Creates a text (see the two call forms at the top of the file).
---@param parent Frame
---@param role string|nil
---@param sizeOrToken number|string|nil
---@param layer string|nil
---@return FontString
function Text.Create(parent, role, sizeOrToken, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY", "GameFontHighlightSmall")
	Text.Apply(fs, role, sizeOrToken)
	return fs
end

-- The text entry points of Agio.Theme (SPEC D2: the names the windows call).
Theme.CreateText = Text.Create
Theme.OnFontsChanged = Text.OnFontsChanged
Theme.MeasureText = Text.Measure
Theme.FitText = Text.Fit
Theme.FitCell = Text.FitCell
Theme.MutedCell = Text.MutedCell
Theme.FitButton = Text.FitButton
Theme.RefreshFonts = Text.Refresh
Theme.SetFontOffset = Text.SetOffset
