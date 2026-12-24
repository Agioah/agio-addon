-- Shared item search matcher (SPEC R-S1, DECISIONS "Whole suite").
-- Splits query on ";", normalises UTF-8 accents/case, trims, drops empty parts.
-- Matches when any part is a plain substring of the normalised target text.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local ItemMatch = {}
ns.ItemMatch = ItemMatch

local DIACRITICS = {
  ["á"] = "a", ["à"] = "a", ["ä"] = "a", ["â"] = "a", ["ã"] = "a", ["å"] = "a",
  ["Á"] = "a", ["À"] = "a", ["Ä"] = "a", ["Â"] = "a", ["Ã"] = "a", ["Å"] = "a",
  ["é"] = "e", ["è"] = "e", ["ë"] = "e", ["ê"] = "e",
  ["É"] = "e", ["È"] = "e", ["Ë"] = "e", ["Ê"] = "e",
  ["í"] = "i", ["ì"] = "i", ["ï"] = "i", ["î"] = "i",
  ["Í"] = "i", ["Ì"] = "i", ["Ï"] = "i", ["Î"] = "i",
  ["ó"] = "o", ["ò"] = "o", ["ö"] = "o", ["ô"] = "o", ["õ"] = "o", ["ø"] = "o",
  ["Ó"] = "o", ["Ò"] = "o", ["Ö"] = "o", ["Ô"] = "o", ["Õ"] = "o", ["Ø"] = "o",
  ["ú"] = "u", ["ù"] = "u", ["ü"] = "u", ["û"] = "u",
  ["Ú"] = "u", ["Ù"] = "u", ["Ü"] = "u", ["Û"] = "u",
  ["ñ"] = "n", ["Ñ"] = "n",
  ["ç"] = "c", ["Ç"] = "c",
}

---@param s string|nil
---@return string
function ItemMatch.Normalize(s)
  if type(s) ~= "string" or s == "" then
    return ""
  end
  local folded = s:gsub("[%z\1-\127\194-\244][\128-\191]*", function(ch)
    return DIACRITICS[ch] or ch
  end)
  return folded:lower()
end

---@param query string|nil
---@return string[]
function ItemMatch.Parse(query)
  local parts = {}
  if type(query) ~= "string" or query == "" then
    return parts
  end
  for raw in query:gmatch("[^;]+") do
    local trimmed = raw:match("^%s*(.-)%s*$")
    if trimmed and trimmed ~= "" then
      parts[#parts + 1] = ItemMatch.Normalize(trimmed)
    end
  end
  return parts
end

---@param text string|nil
---@param query string|string[]|nil
---@return boolean
function ItemMatch.Matches(text, query)
  local parts
  if type(query) == "table" then
    parts = query
  else
    parts = ItemMatch.Parse(query)
  end
  if #parts == 0 then
    return true
  end
  local hay = ItemMatch.Normalize(text)
  if hay == "" then
    return false
  end
  for i = 1, #parts do
    if hay:find(parts[i], 1, true) ~= nil then
      return true
    end
  end
  return false
end

ItemMatch.FinderMatches = ItemMatch.Matches
