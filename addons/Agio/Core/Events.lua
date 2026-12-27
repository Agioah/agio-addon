local Agio = _G.Agio or {}
_G.Agio = Agio

local Events = {}
Agio.Events = Events

local listeners = {}
local wowListeners = {}
local wowFrame = nil

---@param name string
---@param fn function
function Events.On(name, fn)
	if type(name) ~= "string" or type(fn) ~= "function" then
		return
	end
	local list = listeners[name]
	if not list then
		list = {}
		listeners[name] = list
	end
	list[#list + 1] = fn
end

---@param name string
function Events.Emit(name, ...)
	local list = listeners[name]
	if not list then
		return
	end
	for i = 1, #list do
		Agio.SafeCall("events", "emit." .. name, list[i], ...)
	end
end

--- Delivers a client event to its listeners. The time of the listeners of a search answer is added to the Auction House
--- selection being watched (OpenTiming.AnswerBegin / AnswerEnd); every other event is only delivered.
---@param eventName string
local function Dispatch(eventName, ...)
	local list = wowListeners[eventName]
	if not list then
		return
	end
	local timing = Agio.OpenTiming
	local answerStart = timing and timing.AnswerBegin(eventName)
	for i = 1, #list do
		Agio.SafeCall("events", "wow." .. eventName, list[i], eventName, ...)
	end
	if answerStart then
		timing.AnswerEnd(answerStart)
	end
end

local function EnsureWoWFrame()
	if wowFrame or not _G.CreateFrame then
		return wowFrame
	end
	wowFrame = CreateFrame("Frame", "AgioEventHub")
	wowFrame:SetScript("OnEvent", function(_, eventName, ...)
		Dispatch(eventName, ...)
	end)
	return wowFrame
end

--- Offline tests: delivers a client event to its listeners as the event frame would.
---@param eventName string
function Events.FireWoWEventForTests(eventName, ...)
	Dispatch(eventName, ...)
end

---@param eventName string
---@param fn function
function Events.RegisterWoWEvent(eventName, fn)
	if type(eventName) ~= "string" or type(fn) ~= "function" then
		return
	end
	local frame = EnsureWoWFrame()
	local list = wowListeners[eventName]
	if not list then
		list = {}
		wowListeners[eventName] = list
		if frame then
			Agio.SafeCall("events", "register." .. eventName, frame.RegisterEvent, frame, eventName)
		end
	end
	list[#list + 1] = fn
end
