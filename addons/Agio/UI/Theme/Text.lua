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
---@field _twRender (fun(): string)|nil
---@field _twReplay boolean|nil

local texts = setmetatable({}, { __mode = "k" }) -- FontString -> { role, size, token, colour, applied* }
local fontSubs = {}

local MAX_FONT_RETRIES = 5
local PRELOAD_SIZES = { 12, 13, 15, 24 }
local WARMUP_STAGES = { 0, 0.25, 1, 3, 6 }
local WARMUP_FILE_AGE = WARMUP_STAGES[#WARMUP_STAGES] + 1 -- derived from the last stage: a young file still joins the warmup
local WARMUP_MAX_TICK = 0.1 -- at most this many seconds of a hitch are added to the stages in one frame
local WARMUP_SIZE_NUDGE = 1 -- a font size one px away forces the client to rebuild the text
local pendingRetries = setmetatable({}, { __mode = "k" }) -- FontString -> retry entry
local loggedFallbacks = {}
local preloadedFamilies = {}
local seenFiles = {} -- path -> time of its first use (seconds)
local preloadFrame = nil
local preloadStrings = {}
local lastFamily = nil
local familyGeneration = 0
local retryDriver = nil
local warmupDriver = nil
local warmupState = nil -- { files = {}, texts = setmetatable({}, { __mode = "k" }), textCount = 0 }

local Composing
local FontFlags
local QueueFontRetry

local function NowSeconds()
	if type(_G.GetTime) == "function" then
		local ok, now = pcall(_G.GetTime)
		if ok and type(now) == "number" then
			return now
		end
	end
	return 0
end

local function IsFileYoung(path, now)
	local first = type(path) == "string" and seenFiles[path] or nil
	if type(first) ~= "number" then
		return false
	end
	return (now - first) <= WARMUP_FILE_AGE
end

local function FontKey(path, size, flags)
	return tostring(path) .. "|" .. tostring(size) .. "|" .. tostring(flags or "")
end

local function ResolveSpecFont(spec)
	local path, baseSize, flags = Theme.FontFor(spec.fontRole)
	local size = spec.size and math.max(6, spec.size + Text.FontOffset()) or baseSize
	local finalFlags = FontFlags(flags, spec.italic)
	return path, size, finalFlags
end

local function RememberFont(spec, path, size, flags)
	spec.appliedPath = path
	spec.appliedSize = size
	spec.appliedFlags = flags
	spec.appliedOk = true
	spec.appliedFallback = false
	spec.hadAppliedOnce = true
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

---@param family string|nil
local function PreloadFamily(family)
	if type(family) ~= "string" or family == "" or preloadedFamilies[family] then
		return
	end
	preloadedFamilies[family] = true
	if type(Theme.FontFilesOf) ~= "function" or type(_G.CreateFrame) ~= "function" then
		return
	end
	local files = Theme.FontFilesOf(family)
	if not files or #files == 0 then
		return
	end
	if not preloadFrame then
		local ok, f = pcall(_G.CreateFrame, "Frame", nil, _G.UIParent)
		if ok and f then
			if f.SetSize then
				f:SetSize(1, 1)
			end
			if f.SetAlpha then
				f:SetAlpha(0)
			end
			preloadFrame = f
		end
	end
	if not preloadFrame or type(preloadFrame.CreateFontString) ~= "function" then
		return
	end
	for i = 1, #files do
		local path = files[i]
		for s = 1, #PRELOAD_SIZES do
			local pSize = PRELOAD_SIZES[s]
			local key = path .. "|" .. tostring(pSize)
			if not preloadStrings[key] then
				local ok, created = pcall(preloadFrame.CreateFontString, preloadFrame, nil, "OVERLAY")
				if ok and created then
					preloadStrings[key] = created
					if created.SetAlpha then
						created:SetAlpha(0)
					end
					if created.SetFont then
						Agio.SafeCall("theme", "text.preload", created.SetFont, created, path, pSize, "")
					end
					if created.SetText then
						Agio.SafeCall("theme", "text.preload_text", created.SetText, created, "A")
					end
				end
			end
		end
	end
end

local function ActiveFamily()
	if type(Theme.FontMetaOf) == "function" then
		local family = Theme.FontMetaOf("body")
		return family
	end
	return nil
end

local function ForceReplayText(fs)
	if type(fs.GetText) ~= "function" or type(fs.SetText) ~= "function" then
		return
	end
	local ok, current = pcall(fs.GetText, fs)
	if ok and type(current) == "string" and current ~= "" then
		Composing(fs, function()
			fs:SetText("")
			fs._twReplay = true
			local setOk, setErr = pcall(fs.SetText, fs, current)
			fs._twReplay = nil
			if not setOk then
				error(setErr, 0)
			end
		end)
	end
end

local function ReplayText(fs)
	ForceReplayText(fs)
end

--- Forces the client to rebuild the text with a one px size nudge, then the exact font, and replays it in the same tick.
--- Returns false when the exact font could not be set: the caller hands the text to the retry path.
local function ForcedFontWrite(fs, path, size, flags)
	if type(fs.SetFont) ~= "function" then
		return false
	end
	Agio.SafeCall("theme", "text.setfont_nudge", fs.SetFont, fs, path, size + WARMUP_SIZE_NUDGE, flags)
	local called, fontSet = Agio.SafeCall("theme", "text.setfont", fs.SetFont, fs, path, size, flags)
	if called ~= true or fontSet == false then
		return false
	end
	ForceReplayText(fs)
	return true
end

local function FontMatchesReal(fs, path, size, flags)
	if type(fs.GetFont) ~= "function" then
		return nil
	end
	local ok, curPath, curSize, curFlags = Agio.SafeCall("theme", "text.getfont", fs.GetFont, fs)
	if not ok or type(curPath) ~= "string" then
		return false
	end
	local sizeMatch = type(curSize) == "number" and math.abs(curSize - size) < 0.01
	local flagsMatch = (curFlags or "") == (flags or "")
	return curPath == path and sizeMatch and flagsMatch
end

local function StopWarmupDriver()
	if warmupDriver then
		if warmupDriver.SetScript then
			warmupDriver:SetScript("OnUpdate", nil)
		end
		if warmupDriver.Hide then
			warmupDriver:Hide()
		end
	end
end

local function CountKeys(tbl)
	local n = 0
	for _ in pairs(tbl) do
		n = n + 1
	end
	return n
end

local function WarmupOnUpdate(_, elapsed)
	Text.TickWarmup(elapsed)
end

local function EnsureWarmupDriver()
	if not warmupState then
		return
	end
	if not warmupDriver and type(_G.CreateFrame) == "function" then
		local ok, f = pcall(_G.CreateFrame, "Frame")
		if ok and f then
			warmupDriver = f
		end
	end
	if warmupDriver then
		if warmupDriver.SetScript then
			warmupDriver:SetScript("OnUpdate", WarmupOnUpdate)
		end
		if warmupDriver.Show then
			warmupDriver:Show()
		end
	end
end

local function ScheduleWarmup(fs, spec, path)
	if not warmupState then
		warmupState = {
			files = {},
			texts = setmetatable({}, { __mode = "k" }),
			textCount = 0,
		}
	end
	local finalPath, size, flags = ResolveSpecFont(spec)
	local pathKey = finalPath or path
	if pathKey then
		warmupState.files[pathKey] = true
	end
	spec.warmupKey = FontKey(pathKey, size, flags)
	local existing = warmupState.texts[fs]
	if not existing or existing.spec ~= spec then
		warmupState.texts[fs] = { spec = spec, stage = 1, elapsed = 0 }
		warmupState.textCount = (warmupState.textCount or 0) + 1
	end
	EnsureWarmupDriver()
end

--- Offline tests: forgets the warm-up state and the first use times of the font files.
function Text.ResetForTests()
	warmupState = nil
	StopWarmupDriver()
	warmupDriver = nil
	seenFiles = {}
end

---@return boolean
function Text.WarmupActive()
	return warmupState ~= nil
end

--- Runs one bounded warmup tick (next frame, ~0.25 s, ~1 s, ~3 s, ~6 s) even when SetFont returned true. The elapsed of
--- a hitch is clamped so the stages spread over drawn frames, and every text advances its own stages.
---@param elapsed number|nil
function Text.TickWarmup(elapsed)
	local st = warmupState
	if not st then
		StopWarmupDriver()
		return
	end
	local dt = tonumber(elapsed) or 0
	if dt > WARMUP_MAX_TICK then
		dt = WARMUP_MAX_TICK
	elseif dt < 0 then
		dt = 0
	end
	local batch = {}
	for fs, entry in pairs(st.texts) do
		batch[#batch + 1] = { fs = fs, entry = entry }
	end
	for i = 1, #batch do
		local fs, entry = batch[i].fs, batch[i].entry
		local spec = entry.spec
		if texts[fs] ~= spec then
			st.texts[fs] = nil
		else
			entry.elapsed = entry.elapsed + dt
			local target = WARMUP_STAGES[entry.stage]
			if target and entry.elapsed >= target then
				local path, size, finalFlags = ResolveSpecFont(spec)
				if ForcedFontWrite(fs, path, size, finalFlags) then
					RememberFont(spec, path, size, finalFlags)
					spec.needsShowReplay = not IsEffectivelyShown(fs)
					entry.stage = entry.stage + 1
					if entry.stage > #WARMUP_STAGES then
						spec.warmupKey = FontKey(path, size, finalFlags)
						st.texts[fs] = nil
					end
				else
					spec.warmupKey = FontKey(path, size, finalFlags)
					st.texts[fs] = nil
					QueueFontRetry(fs, spec, path, size, finalFlags)
				end
			end
		end
	end
	if next(st.texts) == nil then
		local fileCount = CountKeys(st.files)
		local textCount = st.textCount or 0
		warmupState = nil
		StopWarmupDriver()
		if type(Agio.Log) == "function" then
			Agio.Log("info", "theme", "text.font_warmup", "Font warmup pass finished", {
				files = fileCount,
				texts = textCount,
			})
		end
	end
end

local function IsDescendantOf(fs, container)
	local f = fs
	local depth = 0
	while type(f) == "table" and depth < 32 do
		if f == container then
			return true
		end
		local parent = type(f.GetParent) == "function" and f:GetParent() or nil
		if parent == f or type(parent) ~= "table" then
			break
		end
		f = parent
		depth = depth + 1
	end
	return false
end

---@class AgioThemeContainerFrame: Frame
---@field _twSeenFamilyGen number|nil

--- Re-applies fonts and replays texts inside `container` the first time it is shown after a family change, and replays the
--- texts that were painted or warmed while hidden the first time they are shown.
---@param container Frame|nil
function Text.OnContainerShown(container)
	if not container or type(container) ~= "table" then
		return
	end
	---@cast container AgioThemeContainerFrame
	local familyChanged = container._twSeenFamilyGen ~= familyGeneration
	container._twSeenFamilyGen = familyGeneration
	local reapplyAll = familyChanged and familyGeneration ~= 0
	for fs, spec in pairs(texts) do
		if IsDescendantOf(fs, container) then
			if reapplyAll then
				local path, baseSize, flags = Theme.FontFor(spec.fontRole)
				local size = spec.size and math.max(6, spec.size + Text.FontOffset()) or baseSize
				local finalFlags = FontFlags(flags, spec.italic)
				if fs.SetFont then
					local called, fontSet = Agio.SafeCall("theme", "text.setfont", fs.SetFont, fs, path, size, finalFlags)
					if called == true and fontSet ~= false then
						RememberFont(spec, path, size, finalFlags)
						if IsEffectivelyShown(fs) then
							ForceReplayText(fs)
							spec.needsShowReplay = false
						else
							spec.needsShowReplay = true
						end
					end
				end
			elseif spec.needsShowReplay == true and IsEffectivelyShown(fs) then
				local path, size, finalFlags = ResolveSpecFont(spec)
				if ForcedFontWrite(fs, path, size, finalFlags) then
					RememberFont(spec, path, size, finalFlags)
				else
					QueueFontRetry(fs, spec, path, size, finalFlags)
				end
				spec.needsShowReplay = false
			end
		end
	end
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
	if not ok and fs.SetFontObject then
		Agio.SafeCall("theme", "text.fallback", fs.SetFontObject, fs, "GameFontHighlightSmall")
	end
	entry.spec.appliedFallback = true
	ReplayText(fs)
	entry.spec.needsShowReplay = not IsEffectivelyShown(fs)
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
				RememberFont(entry.spec, entry.path, entry.size, entry.flags)
				pendingRetries[fs] = nil
				ReplayText(fs)
				entry.spec.needsShowReplay = not IsEffectivelyShown(fs)
				local now = NowSeconds()
				if seenFiles[entry.path] == nil then
					seenFiles[entry.path] = now
				end
				local key = FontKey(entry.path, entry.size, entry.flags)
				if entry.spec.warmupKey ~= key and IsFileYoung(entry.path, now) then
					ScheduleWarmup(fs, entry.spec, entry.path)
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

--- Hands a text whose exact SetFont failed to the existing retry path: a fallback font object replaces any nudge and
--- the exact font is retried on later frames.
QueueFontRetry = function(fs, spec, path, size, flags, family, weight)
	spec.appliedOk = false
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
			if not (self._twSource and type(value) == "string" and self._twSourceText == value) then
				self._twSource = type(value) == "string" and Agio.Strings.SourceOf(value) or nil
				self._twSourceText = self._twSource and value or nil
			end
		end
		return setText(self, value)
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

--- Paints the font, the size and the colour of a registered text from its spec.
---@param fs AgioThemeFontString
---@param spec table
---@param force boolean|nil
local function Paint(fs, spec, force)
	local fontRole = spec.fontRole
	local path, baseSize, flags, shadow = Theme.FontFor(fontRole)
	local family, weight
	if type(Theme.FontMetaOf) == "function" then
		family, weight = Theme.FontMetaOf(fontRole)
	end
	if family and not preloadedFamilies[family] then
		PreloadFamily(family)
		if lastFamily and family ~= lastFamily then
			familyGeneration = familyGeneration + 1
		end
		lastFamily = family
	end
	local size
	if spec.size then
		size = math.max(6, spec.size + Text.FontOffset())
	else
		size = baseSize
	end
	local finalFlags = FontFlags(flags, spec.italic)
	local realMatch = FontMatchesReal(fs, path, size, finalFlags)
	local sameRemembered = spec.appliedPath == path
		and spec.appliedSize == size
		and spec.appliedFlags == finalFlags
		and spec.appliedOk == true
	local needsFont = force == true or (realMatch == false) or (realMatch == nil and not sameRemembered) or not spec.appliedOk
	local now = NowSeconds()
	if type(path) == "string" and path ~= "" and seenFiles[path] == nil then
		seenFiles[path] = now
	end
	if needsFont then
		local ok = false
		if fs.SetFont then
			local called, fontSet = Agio.SafeCall("theme", "text.setfont", fs.SetFont, fs, path, size, finalFlags)
			ok = called == true and fontSet ~= false
		end
		if ok then
			local hadApplied = spec.hadAppliedOnce
			RememberFont(spec, path, size, finalFlags)
			pendingRetries[fs] = nil
			if hadApplied then
				ReplayText(fs)
			elseif type(fs.GetText) == "function" then
				local gotOk, current = pcall(fs.GetText, fs)
				if gotOk and type(current) == "string" and current ~= "" then
					ForceReplayText(fs)
				end
			end
			spec.needsShowReplay = not IsEffectivelyShown(fs)
			local key = FontKey(path, size, finalFlags)
			if spec.warmupKey ~= key and IsFileYoung(path, now) then
				ScheduleWarmup(fs, spec, path)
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
function Text.Apply(fs, role, sizeOrToken)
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
	local prev = texts[fs]
	if prev then
		spec.italic = prev.italic
		spec.appliedPath = prev.appliedPath
		spec.appliedSize = prev.appliedSize
		spec.appliedFlags = prev.appliedFlags
		spec.appliedOk = prev.appliedOk
		spec.appliedFallback = prev.appliedFallback
		spec.hadAppliedOnce = prev.hadAppliedOnce
		spec.warmupKey = prev.warmupKey
		spec.needsShowReplay = prev.needsShowReplay
	end
	texts[fs] = spec
	if warmupState then
		local entry = warmupState.texts[fs]
		if entry and prev and entry.spec == prev and prev.warmupKey ~= nil then
			local path, size, flags = ResolveSpecFont(spec)
			if FontKey(path, size, flags) == prev.warmupKey then
				entry.spec = spec
			end
		end
	end
	Paint(fs, spec)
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
	if not width or not maxW or width <= maxW then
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
	return shown, width
end

-- Uppercase letters of the Spanish accented vowels and ñ (string.upper leaves them alone).
local UPPER_UTF8 = {
	["\195\161"] = "\195\129",
	["\195\169"] = "\195\137",
	["\195\173"] = "\195\141",
	["\195\179"] = "\195\147",
	["\195\186"] = "\195\154",
	["\195\188"] = "\195\156",
	["\195\177"] = "\195\145",
}

--- Uppercase of a text: ASCII, plus the Spanish accented letters (á é í ó ú ü ñ).
---@param text any
---@return string
function Text.Upper(text)
	local s = string.upper(tostring(text or ""))
	return (s:gsub("\195[\128-\191]", UPPER_UTF8))
end

--- A label (.lb) as the skins write it: always capitals.
---@param text string
---@return string
function Text.Caps(text)
	return Text.Upper(text)
end

--- A grid cell cut with an ellipsis to the width its column gives it (one line, the prototype td rule). A cell with no width
--- yet (before its first layout) takes the text whole.
---@param fs FontString
---@param text string
function Text.FitCell(fs, text)
	local w = fs:GetWidth() or 0
	if w > 0 then
		Text.Fit(fs, text, w)
	else
		fs:SetText(text)
	end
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

--- A font or theme change: preloads the active family if changed, paints every text once, schedules warmup, then the layouts re-measure.
function Text.Refresh()
	local family = ActiveFamily()
	local familyChanged = family ~= nil and family ~= lastFamily
	if familyChanged then
		lastFamily = family
		familyGeneration = familyGeneration + 1
		PreloadFamily(family)
	end
	Text.ApplyAll()
	if familyChanged then
		for fs, spec in pairs(texts) do
			local path = Theme.FontFor(spec.fontRole)
			ScheduleWarmup(fs, spec, path)
		end
	end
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
