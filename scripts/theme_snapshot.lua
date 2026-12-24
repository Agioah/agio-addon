-- Theme snapshot (the safety net of the theme engine): the painted look of every painted frame of a ui_smoke run, as
-- deterministic text. Per frame: its role, shown state, alpha, size and anchors, its backdrop, and every visible texture
-- and font string it owns (colour, alpha, size, anchors, font, texture). A part is keyed by its name in the frame's
-- region or base table (Theme.Region, Theme.BasePart) when it has one, else by its order among the visible parts.
-- scripts/ui_smoke.lua writes it under tests/theme_snapshots/<variation>-<navigation>.txt (plain text, not Lua) and compares it with the checked-in copy, so a change
-- in the engine that alters a look fails the gate. Harness-only: it reads the stub's records.
local Snapshot = {}

local function Num(v)
	if type(v) == "number" then
		return string.format("%.3f", v)
	end
	return tostring(v)
end

local function Colour(c)
	if type(c) ~= "table" then
		return "-"
	end
	return "{" .. Num(c[1]) .. "," .. Num(c[2]) .. "," .. Num(c[3]) .. "," .. Num(c[4] or 1) .. "}"
end

-- An anchor target by its explicit name, else by its type (never by its role: a role can change without the look changing).
local function RelName(rel)
	if type(rel) ~= "table" then
		return tostring(rel)
	end
	if rel.__explicit and rel.__name then
		return "@" .. tostring(rel.__name)
	end
	return tostring(rel.__type or "?")
end

local function Points(obj)
	local out = {}
	for _, p in ipairs(obj.__points or {}) do
		out[#out + 1] = p.point .. ">" .. RelName(p.rel) .. ">" .. tostring(p.relPoint) .. ">" .. Num(p.x) .. "," .. Num(p.y)
	end
	if obj.__allPointsTo then
		out[#out + 1] = "all>" .. RelName(obj.__allPointsTo)
	end
	return "[" .. table.concat(out, " ") .. "]"
end

local function Backdrop(frame)
	local bd = frame.__backdrop
	if type(bd) ~= "table" then
		return "bd=-"
	end
	return "bd=" .. tostring(bd.bgFile) .. "|" .. tostring(bd.edgeFile) .. "|" .. Num(bd.edgeSize or 0)
		.. " bg=" .. Colour(frame.__bgColor) .. " border=" .. Colour(frame.__borderColor)
end

-- The painted parts of the theme painter, by the field where the painter keeps them.
local PAINT_PARTS = {
	_agioBg = "bg",
	_agioBorder = "border",
	_agioGradient = "gradient",
	_agioBarRule = "barRule",
	_agioRule = "rule",
	_agioActiveLine = "activeLine",
}

-- The name a visible part has in its frame's tables (Theme.Paint fields, Theme.Region names, Theme.BasePart keys,
-- Column art), or nil.
local function PartNames(frame)
	local names = {}
	for field, label in pairs(PAINT_PARTS) do
		local tex = frame[field]
		if type(tex) == "table" then
			names[tex] = "paint:" .. label
		end
	end
	for name, tex in pairs(frame._twRegions or {}) do
		names[tex] = "region:" .. tostring(name)
	end
	for key, part in pairs(frame._twBase or {}) do
		names[part] = "base:" .. tostring(key)
	end
	for key, part in pairs(frame._twArt or {}) do
		if type(part) == "table" then
			names[part] = "art:" .. tostring(key)
		end
	end
	return names
end

local function TextureLine(tex, label)
	return label .. " layer=" .. tostring(tex.__layer) .. "/" .. Num(tex.__sub) .. " alpha=" .. Num(tex.__alpha or 1)
		.. " color=" .. Colour(tex.__color) .. " vertex=" .. Colour(tex.__vcolor)
		.. " tex=" .. tostring(tex.__texture or "-") .. " coords=" .. (type(tex.__texCoord) == "table"
			and table.concat({ Num(tex.__texCoord[1]), Num(tex.__texCoord[2]), Num(tex.__texCoord[3]), Num(tex.__texCoord[4]) }, ",")
			or "-")
		.. " size=" .. Num(tex.__width or 0) .. "x" .. Num(tex.__height or 0)
		.. " points=" .. Points(tex)
end

local function FontLine(fs, label)
	local font = type(fs.__font) == "table" and fs.__font or {}
	return label .. " alpha=" .. Num(fs.__alpha or 1) .. " color=" .. Colour(fs.__color)
		.. " font=" .. tostring(font[1] or "-") .. "/" .. Num(font[2] or 0) .. "/" .. tostring(font[3] or "-")
		.. " object=" .. tostring(fs.__fontObject or "-") .. " justify=" .. tostring(fs.__justifyH or "-")
		.. " size=" .. Num(fs.__width or 0) .. "x" .. Num(fs.__height or 0) .. " points=" .. Points(fs)
end

--- The snapshot text (the body of the file: one entry per line, sorted by key).
---@param widgets table every frame the run created (ui_smoke's list)
---@param textures table every texture the run created, with __owner
---@param fontStrings table every font string the run created, with __parent
---@return string
function Snapshot.Build(widgets, textures, fontStrings)
	local owned, fonts = {}, {}
	for _, tex in ipairs(textures) do
		if tex.__owner then
			owned[tex.__owner] = owned[tex.__owner] or {}
			table.insert(owned[tex.__owner], tex)
		end
	end
	for _, fs in ipairs(fontStrings) do
		if fs.__parent then
			fonts[fs.__parent] = fonts[fs.__parent] or {}
			table.insert(fonts[fs.__parent], fs)
		end
	end

	local roleCount, lines = {}, {}
	for _, frame in ipairs(widgets) do
		local role = frame._agioRole
		if role then
			roleCount[role] = (roleCount[role] or 0) + 1
			local key = role .. "#" .. roleCount[role]
			local body = { "shown=" .. tostring(frame.__shown == true), "alpha=" .. Num(frame.__alpha or 1),
				"size=" .. Num(frame.__width or 0) .. "x" .. Num(frame.__height or 0), "points=" .. Points(frame),
				Backdrop(frame) }
			local names = PartNames(frame)
			local parts = {}
			local visible = 0
			for _, tex in ipairs(owned[frame] or {}) do
				if tex.__shown ~= false then
					visible = visible + 1
					parts[#parts + 1] = TextureLine(tex, names[tex] or ("tex#" .. visible))
				end
			end
			table.sort(parts)
			local texts = {}
			visible = 0
			for _, fs in ipairs(fonts[frame] or {}) do
				if fs.__shown ~= false then
					visible = visible + 1
					texts[#texts + 1] = FontLine(fs, "text#" .. visible)
				end
			end
			for _, p in ipairs(parts) do
				body[#body + 1] = p
			end
			for _, t in ipairs(texts) do
				body[#body + 1] = t
			end
			lines[#lines + 1] = key .. " " .. table.concat(body, " | ")
		end
	end
	table.sort(lines)
	return table.concat(lines, "\n") .. "\n"
end

return Snapshot
