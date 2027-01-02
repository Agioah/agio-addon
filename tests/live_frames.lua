-- Forgets the frames of a finished test file (issue #282). The theme keeps every frame it painted, and the theme, the text
-- layouts and the events keep every callback of a window. Nothing destroys a frame in the suite, so each repaint and each
-- change of a preference grew with every window opened before it.
-- Each file builds its own windows, so when the next file starts, what the last one added to the registries is dropped.
-- Of the callbacks that hold a widget, only the newest of each place in the code stays: a few files go on with the window the
-- file before them opened, and never with an older one. The callbacks that hold no widget (a module's own) always stay.
-- Inside one file, a window whose UIParent stand-in was put back is forgotten as soon as its test ends.
local LiveFrames = {}

local MAX_UPVALUES = 60
local MAX_DEPTH = 60
local CLOSURE_DEPTH = 2

local owner = nil -- the test file whose frames are being collected
local known = { painted = {}, texts = {} } -- what the registries held before that file

local function Upvalue(fn, name)
	for i = 1, MAX_UPVALUES do
		local key, value = debug.getupvalue(fn, i)
		if not key then
			return nil
		end
		if key == name then
			return value
		end
	end
	return nil
end

local function IsWidget(value)
	if type(value) ~= "table" then
		return false
	end
	local ok, method = pcall(function() return value.SetPoint end)
	return ok and type(method) == "function"
end

-- True when `matches` accepts a value the function holds; its local functions are searched too (Layout, Paint).
local function Holds(fn, matches, depth)
	for i = 1, MAX_UPVALUES do
		local key, value = debug.getupvalue(fn, i)
		if not key then
			return false
		end
		if matches(value) or (depth > 0 and type(value) == "function" and Holds(value, matches, depth - 1)) then
			return true
		end
	end
	return false
end

local function IsDead(value)
	if type(value) ~= "table" then
		return false
	end
	local root = value
	for _ = 1, MAX_DEPTH do
		local parent = rawget(root, "__parent") or rawget(root, "_parent")
		if type(parent) ~= "table" then
			break
		end
		root = parent
	end
	return root ~= _G.UIParent and (rawget(root, "__name") or rawget(root, "_name")) == "UIParent"
end

local function Registries(theme)
	if not theme or not theme._RepaintAll or not theme.OnChange or not theme.Text or not theme.Text.RefreshLanguage then
		return nil
	end
	-- The lists of callbacks: a change of the theme, the text layouts, and one list per event.
	local callbacks = { Upvalue(theme.OnChange, "listeners"), Upvalue(theme.Text.RunLayouts, "fontSubs") }
	for _, list in pairs(Upvalue(_G.Agio.Events.On, "listeners") or {}) do
		callbacks[#callbacks + 1] = list
	end
	return {
		painted = Upvalue(theme._RepaintAll, "painted"),
		texts = Upvalue(theme.Text.RefreshLanguage, "texts"),
		-- The windows that share the front and behind layers: each shown one takes a level of its own.
		windows = Upvalue(Upvalue(theme.Window.OnMouseDown, "AnyWindowShown"), "windowFrames"),
		callbacks = callbacks,
	}
end

local function DropKeys(registry, isGone)
	for frame in pairs(registry or {}) do
		if isGone(frame) then
			registry[frame] = nil
		end
	end
end

local function DropListeners(listeners, isGone)
	local count, kept = #(listeners or {}), 0
	for i = 1, count do
		local fn = listeners[i]
		listeners[i] = nil
		if not isGone(fn) then
			kept = kept + 1
			listeners[kept] = fn
		end
	end
end

-- Drops every callback that holds a widget, except the newest one of each place in the code.
local function KeepNewest(list)
	local newest = {}
	for i = 1, #list do
		if Holds(list[i], IsWidget, CLOSURE_DEPTH) then
			local info = debug.getinfo(list[i], "S")
			newest[info.source .. ":" .. info.linedefined] = list[i]
		end
	end
	DropListeners(list, function(fn)
		local info = debug.getinfo(fn, "S")
		local last = newest[info.source .. ":" .. info.linedefined]
		return last ~= nil and last ~= fn and Holds(fn, IsWidget, CLOSURE_DEPTH)
	end)
end

local function KeysOf(registry)
	local keys = {}
	for key in pairs(registry or {}) do
		keys[key] = true
	end
	return keys
end

--- Called before each test: when its file is not the one of the test before, the frames of that file are forgotten.
---@param theme table|nil Agio.Theme
---@param file string the source of the test
function LiveFrames.Enter(theme, file)
	if owner == file then
		return
	end
	owner = file
	local now = Registries(theme)
	if not now then
		return
	end
	DropKeys(now.painted, function(frame) return not known.painted[frame] end)
	DropKeys(now.texts, function(text) return not known.texts[text] end)
	for i = 1, #now.callbacks do
		KeepNewest(now.callbacks[i])
	end
	known.painted, known.texts = KeysOf(now.painted), KeysOf(now.texts)
end

--- Called after a test that put the client's UIParent back: its windows are out of reach, so they are forgotten.
---@param theme table|nil Agio.Theme
function LiveFrames.Leave(theme)
	local now = Registries(theme)
	if not now then
		return
	end
	DropKeys(now.painted, IsDead)
	DropKeys(now.texts, IsDead)
	DropKeys(now.windows, IsDead)
	for i = 1, #now.callbacks do
		DropListeners(now.callbacks[i], function(fn)
			return Holds(fn, IsDead, CLOSURE_DEPTH)
		end)
	end
end

return LiveFrames
