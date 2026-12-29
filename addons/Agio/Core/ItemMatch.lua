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

-- Word synonyms of the search. Players say "lingote" (ingot) and the client names the item "Barra" (bar), so a part that
-- holds the whole word "lingote" also searches "barra", and the reverse. "ingot" also searches "bar", but not the reverse:
-- "bar" is too common a word to map back. Whole words only ("barrana" stays as it is). Each pair is one alternative part
-- for the names that hold the first word, and the parts are OR-ed, so an alternative widens the search.
local SYNONYMS = {
  { "lingote", "barra" }, { "barra", "lingote" },
  { "lingotes", "barras" }, { "barras", "lingotes" },
  { "ingot", "bar" }, { "ingots", "bars" },
}

---@param part string a normalised part
---@return string[] alternatives the part with one whole word replaced, one per synonym that applies (none when none does)
local function Alternatives(part)
  local out = {}
  for i = 1, #SYNONYMS do
    local word, other = SYNONYMS[i][1], SYNONYMS[i][2]
    local pattern = "%f[%w]" .. word .. "%f[^%w]"
    if part:find(pattern) then
      local alt = (part:gsub(pattern, other))
      if alt ~= part then
        out[#out + 1] = alt
      end
    end
  end
  return out
end

---@param query string|nil
---@return string[] parts the normalised parts of the query, each followed by its synonym alternatives
function ItemMatch.Parse(query)
  local parts = {}
  if type(query) ~= "string" or query == "" then
    return parts
  end
  for raw in query:gmatch("[^;]+") do
    local trimmed = raw:match("^%s*(.-)%s*$")
    if trimmed and trimmed ~= "" then
      local part = ItemMatch.Normalize(trimmed)
      parts[#parts + 1] = part
      local alts = Alternatives(part)
      for i = 1, #alts do
        parts[#parts + 1] = alts[i]
      end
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
