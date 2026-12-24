-- The skins of Agio (#244). Three colours are installed per shape (the nine of the prototype's BUILT_IN list); the other
-- colours of the generated data stay there for a later website, and a player who has one keeps it. A player imports skins as
-- agio-skin texts (Theme.SkinFormat): an imported skin is one more colour of Agio.ThemeData.variations, registered at load
-- and at import. The imported skins are saved in uiSkins, a list of records { id, name, shape, back, text, accent }, read and
-- validated by SanitizeList at load. A saved colour that is no longer registered falls back to the first installed colour of
-- its shape (Fallback).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local SkinFormat = Theme.SkinFormat
local Skins = {}
Theme.Skins = Skins

-- The most skins a player imports. The prototype sets no limit; this one keeps the picker readable.
Skins.MAX_IMPORTED = 30
-- The colour of a player who has none (the default look, as Store.lua).
local DEFAULT_COLOUR = "noche"
-- The string namespace of the colour names (LookPicker's look_var_<id> texts).
local NS = "theme"
-- An imported skin's id: own-<shape>-<n>.
local OWN_PATTERN = "^own%-(%a+)%-(%d+)$"

local function Data()
	return ns.ThemeData or {}
end

local function Variations()
	return Data().variations or {}
end

--- True when the id is one of the colours of the generated data (installed or kept for a later website).
---@param id any
---@return boolean
local function IsKnown(id)
	if type(id) ~= "string" then
		return false
	end
	for _, known in ipairs(Data().order or {}) do
		if known == id then
			return true
		end
	end
	return false
end

--- The shape of an imported skin's own id (own-<shape>-<n>), or nil when the id is not of that form.
---@param id any
---@return string|nil
local function OwnShape(id)
	if type(id) ~= "string" then
		return nil
	end
	local shape = id:match(OWN_PATTERN)
	if shape and SkinFormat.IsShape(shape) then
		return shape
	end
	return nil
end

--- The names of a colour of the generated data in both languages (its look_var_<id> texts), or nil.
---@param id string
---@return { es: string, en: string }|nil
local function KnownNames(id)
	if not (ns.Strings and ns.Strings.Entry) then
		return nil
	end
	return ns.Strings.Entry(NS, "look_var_" .. id)
end

--- The installed colours of a shape, in their order (three).
---@param shape string
---@return string[]
function Skins.Installed(shape)
	local entry = Data().skins and Data().skins[shape] or nil
	local list = {}
	for i, id in ipairs(entry and entry.installed or {}) do
		list[i] = id
	end
	return list
end

--- True when the colour is one of the installed colours.
---@param id any
---@return boolean
function Skins.IsInstalled(id)
	local v = type(id) == "string" and Variations()[id] or nil
	if not v then
		return false
	end
	for _, installed in ipairs(Skins.Installed(v.skin)) do
		if installed == id then
			return true
		end
	end
	return false
end

--- The first installed colour of a shape: the colour a player falls back to.
---@param shape string|nil
---@return string
function Skins.FirstInstalled(shape)
	local list = {}
	if type(shape) == "string" and SkinFormat.IsShape(shape) then
		list = Skins.Installed(shape)
	end
	return list[1] or DEFAULT_COLOUR
end

--- The colour to use for a saved colour that is not registered: an imported skin's own id gives the first installed colour
--- of its shape; any other unknown value reads as the default colour.
---@param id any
---@return string
function Skins.Fallback(id)
	local shape = OwnShape(id)
	if shape then
		return Skins.FirstInstalled(shape)
	end
	return DEFAULT_COLOUR
end

--- The saved records, validated: a record that is not a valid skin, that repeats an id, or whose id does not belong to its
--- shape is dropped and logged; the list is cut at MAX_IMPORTED.
---@param value any
---@return table[]
function Skins.SanitizeList(value)
	local out = {}
	if type(value) ~= "table" then
		return out
	end
	local seen = {}
	for _, record in ipairs(value) do
		if #out >= Skins.MAX_IMPORTED then
			break
		end
		local skin, reason = nil, "format"
		if type(record) == "table" then
			skin, reason = SkinFormat.Validate(record)
		end
		local id = type(record) == "table" and record.id or nil
		local idOk = false
		if skin and type(id) == "string" and not seen[id] then
			if IsKnown(id) then
				idOk = Variations()[id] ~= nil and Variations()[id].skin == skin.shape
			else
				idOk = OwnShape(id) == skin.shape
			end
			if not idOk then
				reason = "id"
			end
		end
		if skin and idOk and type(id) == "string" then
			skin.id = id
			out[#out + 1] = skin
			seen[id] = true
		else
			Agio.Log("warn", "theme", "skin.dropped", "A saved skin is not valid and is dropped", { reason = reason })
		end
	end
	return out
end

--- The saved records (uiSkins).
---@return table[]
local function Records()
	local list = ns.Config and ns.Config.Get and ns.Config.Get("uiSkins") or {}
	return type(list) == "table" and list or {}
end

--- The record of an imported skin, or nil.
---@param id any
---@return table|nil
function Skins.Record(id)
	for _, record in ipairs(Records()) do
		if record.id == id then
			return record
		end
	end
	return nil
end

--- True when the player imported the colour (its record is saved).
---@param id any
---@return boolean
function Skins.IsImported(id)
	return Skins.Record(id) ~= nil
end

--- The imported colours of a shape, in the order they were imported.
---@param shape string
---@return string[]
local function ImportedOf(shape)
	local list = {}
	for _, record in ipairs(Records()) do
		if record.shape == shape then
			list[#list + 1] = record.id
		end
	end
	return list
end

--- The colours the picker shows for a shape, in two groups. The first: the installed colours, then the colour in use when it
--- is one of the generated colours that is not installed (kept for a later website). The second: the imported skins of the
--- shape (only when `withImported`). Returns the two lists.
---@param shape string
---@param withImported boolean
---@param current string|nil the colour in use
---@return string[] installed
---@return string[] imported
function Skins.Shown(shape, withImported, current)
	local first = Skins.Installed(shape)
	local imported = {}
	if not withImported then
		return first, imported
	end
	local v = type(current) == "string" and Variations()[current] or nil
	if v and v.skin == shape and not Skins.IsInstalled(current) and not Skins.IsImported(current) then
		first[#first + 1] = current
	end
	imported = ImportedOf(shape)
	return first, imported
end

--- The name of an imported skin as it is written on screen: "|" is doubled (the client reads a single one as a colour code).
--- Returns nil for a colour that is not imported.
---@param id any
---@return string|nil
function Skins.DisplayName(id)
	local record = Skins.Record(id)
	if not record then
		return nil
	end
	return (record.name:gsub("|", "||"))
end

--- Registers an imported skin's colours (SkinFormat.Tokens) and takes the other data of its shape from the reference colour,
--- so the theme reads it like any colour. A colour of the generated data is already registered and is left as it is.
---@param record table { id, shape, back, text, accent }
local function Register(record)
	if IsKnown(record.id) then
		return
	end
	local reference = Variations()[Data().skins[record.shape].reference]
	Variations()[record.id] = {
		skin = record.shape,
		colors = SkinFormat.Tokens(record),
		numbers = reference.numbers,
		enums = reference.enums,
		shadows = reference.shadows,
		fonts = reference.fonts,
		gradients = {},
	}
end

--- Registers every imported skin of the saved list. Called once at load, after the configuration is read.
---@return number count the skins registered
function Skins.Load()
	local count = 0
	for _, record in ipairs(Records()) do
		Register(record)
		count = count + 1
	end
	Agio.Log("info", "theme", "skin.load", "Imported skins registered", { count = count })
	return count
end

--- A copy of the saved records, with one more.
---@param record table
---@return table[]
local function WithRecord(record)
	local updated = {}
	for i, saved in ipairs(Records()) do
		updated[i] = saved
	end
	updated[#updated + 1] = record
	return updated
end

--- The hex form of a colour of the registry (rounded to 8 bits, as a computed colour is read).
---@param c { r: number, g: number, b: number }
---@return string
local function Hex(c)
	return string.format("#%02x%02x%02x", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5))
end

--- The agio-skin text of a colour: an imported skin's record, or the three colours of a colour of the generated data.
---@param id string
---@return string|nil
function Skins.Text(id)
	local record = Skins.Record(id)
	if record then
		return SkinFormat.Serialize(record)
	end
	local v = Variations()[id]
	if not v then
		return nil
	end
	local names = KnownNames(id)
	return SkinFormat.Serialize({
		name = names and names.es or id,
		shape = v.skin,
		back = Hex(v.colors.shell),
		text = Hex(v.colors.text),
		accent = Hex(v.colors.acc),
	})
end

--- The generated colour whose text is the wanted one (the same shape, name and three colours), or nil.
---@param wanted string the text of the skin, as SkinFormat.Serialize writes it
---@return string|nil
local function KnownSkin(wanted)
	for _, id in ipairs(Data().order or {}) do
		if Skins.Text(id) == wanted then
			return id
		end
	end
	return nil
end

--- True when a name is in use by a colour of the generated data (in either language) or by an imported skin. Case does not
--- count.
---@param name string
---@return boolean
local function NameInUse(name)
	local wanted = name:lower()
	for id in pairs(Variations()) do
		local names = KnownNames(id)
		if names and (names.es:lower() == wanted or names.en:lower() == wanted) then
			return true
		end
	end
	for _, record in ipairs(Records()) do
		if record.name:lower() == wanted then
			return true
		end
	end
	return false
end

--- The next id of an imported skin: own-<shape>-<n>, with n one more than the highest saved.
---@param shape string
---@return string
local function NextId(shape)
	local highest = 0
	for _, record in ipairs(Records()) do
		local number = type(record.id) == "string" and tonumber(record.id:match("^own%-%a+%-(%d+)$")) or nil
		if number and number > highest then
			highest = number
		end
	end
	return "own-" .. shape .. "-" .. tostring(highest + 1)
end

--- Imports the text of a skin, with the prototype's checks in its order. Returns { id = <colour>, list = <the new saved list> }
--- or { error = <reason> }. The caller saves the list (the configuration writes preferences, not this module); the colours are
--- registered here. The reasons: the SkinFormat ones ("size", "format", "name", "shape", "colour",
--- "unreadable"), "exists" (the skin is already there), "limit" (MAX_IMPORTED skins) and "used" (the name is in use).
---@param text any
---@return { id: string|nil, error: string|nil }
function Skins.Add(text)
	local skin, reason = SkinFormat.Parse(text)
	if not skin then
		return { error = reason }
	end
	local wanted = SkinFormat.Serialize(skin)
	local known = KnownSkin(wanted)
	if known and (Skins.IsInstalled(known) or Skins.IsImported(known)) then
		return { error = "exists" }
	end
	for _, saved in ipairs(Records()) do
		if SkinFormat.Serialize(saved) == wanted then
			return { error = "exists" }
		end
	end
	if #Records() >= Skins.MAX_IMPORTED then
		return { error = "limit" }
	end
	if not known and NameInUse(skin.name) then
		return { error = "used" }
	end
	local id = known or NextId(skin.shape)
	local record = { id = id, name = skin.name, shape = skin.shape, back = skin.back, text = skin.text, accent = skin.accent }
	Register(record)
	Agio.Log("info", "theme", "skin.import", "A skin was imported", { id = id, shape = skin.shape, known = known ~= nil })
	return { id = id, list = WithRecord(record) }
end

--- Removes an imported skin. Returns { replacement = <the first installed colour of its shape>, list = <the new saved list> },
--- the replacement being the colour to use when this one was in use; nil when the id is not imported. The caller saves the list.
---@param id any
---@return { replacement: string, list: table[] }|nil
function Skins.Remove(id)
	local record = Skins.Record(id)
	if not record then
		return nil
	end
	local updated = {}
	for _, saved in ipairs(Records()) do
		if saved.id ~= id then
			updated[#updated + 1] = saved
		end
	end
	if not IsKnown(id) then
		Variations()[id] = nil
	end
	Agio.Log("info", "theme", "skin.remove", "An imported skin was removed", { id = id })
	return { replacement = Skins.FirstInstalled(record.shape), list = updated }
end

return Skins
