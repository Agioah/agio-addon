local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour: explains a window zone by zone. It starts by itself the first time a window or a section opens, and the "?"
-- of the title bar runs it again. The steps live beside each window (UI/Tours/*.lua of every module).
local Tour = {}
Agio.Tour = Tour

---@class AgioTourStep
---@field at fun(window: table): table|nil the frame or region to light, or a list of them (their joined box). nil or hidden: the step is skipped
---@field title string key of the step's title in the tour's strings
---@field text string key of the step's text in the tour's strings
---@field reveal (fun(window: table))|nil brings the zone into view (a scroll); it changes nothing else

---@class AgioTourDef
---@field window string the window's theme key (Theme.Window.Create def.key)
---@field section string the section id, or "_" for a window without sections
---@field strings string the Agio.Strings module that holds the keys
---@field steps AgioTourStep[]

local tours = {}

--- Declares the tour of one section of a window. Called while the module's files run.
---@param def AgioTourDef
function Tour.Register(def)
	tours[def.window] = tours[def.window] or {}
	tours[def.window][def.section] = def
end

--- The tour of a section, or nil.
---@param window string
---@param section string|nil
---@return AgioTourDef|nil
function Tour.Get(window, section)
	local byWindow = tours[window]
	return byWindow and (byWindow[section or "_"] or byWindow["_"]) or nil
end

return Tour
