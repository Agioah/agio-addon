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

-- ---------------------------------------------------------------------------
-- Wide search matcher (search boxes that only list things).
-- Strict Parse/Matches above remain untouched for saved mail rules and actions.
-- ---------------------------------------------------------------------------

-- Each optional feature can be turned off independently (globally or per ParseWide call).
ItemMatch.WIDE_OPTIONS = {
  plural = true,
  fuzzy = true,
}

-- Extra UTF-8 fold table for wide mode: Cyrillic capitals (U+0401, U+0410..U+042F) and typographic apostrophes/hyphens.
local WIDE_FOLD = {}
for k, v in pairs(DIACRITICS) do
  WIDE_FOLD[k] = v
end
WIDE_FOLD["Ё"] = "ё"
for b = 144, 159 do -- А..П (\208\144..\208\159 -> \208\176..\208\191)
  WIDE_FOLD[string.char(208, b)] = string.char(208, b + 32)
end
for b = 160, 175 do -- Р..Я (\208\160..\208\175 -> \209\128..\209\143)
  WIDE_FOLD[string.char(208, b)] = string.char(209, b - 32)
end
-- Apostrophes dropped so "wizards oil" matches "Wizard's Oil".
WIDE_FOLD["’"] = ""
WIDE_FOLD["‘"] = ""
WIDE_FOLD["ʼ"] = ""
-- En/em dashes treated as word separators like ASCII hyphens.
WIDE_FOLD["–"] = " "
WIDE_FOLD["—"] = " "

-- Connecting words across the supported languages (Latin and Cyrillic; CJK scripts are not space-separated).
-- Dropped from a query part only when at least one non-connecting word remains.
local STOP_WORDS = {
  -- Spanish
  de = true, del = true, la = true, el = true, los = true, las = true, un = true, una = true, al = true, y = true,
  -- English
  of = true, the = true, a = true, an = true, ["and"] = true, ["for"] = true, to = true, ["in"] = true,
  -- French
  du = true, des = true, le = true, les = true, une = true, et = true, au = true, aux = true,
  -- German
  der = true, die = true, das = true, dem = true, den = true, von = true, und = true, zu = true, im = true, ein = true, eine = true,
  -- Italian
  di = true, della = true, dello = true, dei = true, degli = true, delle = true, il = true, lo = true, i = true, gli = true, e = true,
  -- Portuguese
  ["do"] = true, da = true, dos = true, o = true, os = true, as = true, um = true, uma = true,
  -- Russian
  ["и"] = true, ["в"] = true, ["на"] = true, ["из"] = true, ["с"] = true, ["к"] = true, ["от"] = true, ["для"] = true, ["по"] = true, ["о"] = true,
}

-- Single-word synonyms for wide mode (keeps ingot -> bar one-way).
local WORD_SYNONYMS = {
  lingote = "barra",
  barra = "lingote",
  lingotes = "barras",
  barras = "lingotes",
  ingot = "bar",
  ingots = "bars",
}

local FUZZY_MIN_LEN = 5
local BYTE_SPACE = 32
local sbyte = string.byte
local sfind = string.find

--- Normalises text for wide search: folds Latin accents and Cyrillic capitals, removes apostrophes,
--- turns hyphens/dashes into spaces, collapses whitespace and lowercases ASCII.
---@param s string|nil
---@return string
function ItemMatch.NormalizeWide(s)
  if type(s) ~= "string" or s == "" then
    return ""
  end
  local out = s
  if sfind(out, "[\128-\255]") then
    out = out:gsub("[%z\1-\127\194-\244][\128-\191]*", function(ch)
      return WIDE_FOLD[ch] or ch
    end)
  end
  if sfind(out, "['`%-]") then
    out = out:gsub("['`]", ""):gsub("%-", " ")
  end
  out = out:lower()
  if sfind(out, "  ") or sbyte(out, 1) == BYTE_SPACE or sbyte(out, #out) == BYTE_SPACE then
    out = out:gsub("%s+", " "):match("^ ?(.-) ?$") or ""
  end
  return out
end

--- Appends unique string `val` to `list` (creates list lazily).
---@param list string[]|nil
---@param val string
---@return string[]
local function PushUnique(list, val)
  if not list then
    return { val }
  end
  for i = 1, #list do
    if list[i] == val then
      return list
    end
  end
  list[#list + 1] = val
  return list
end

--- Adds simple singular stems for Latin scripts when `plural` is enabled.
---@param word string
---@param variants string[]|nil
---@return string[]|nil
local function AddPluralVariants(word, variants)
  local n = #word
  if n >= 5 and word:sub(-3) == "ies" then
    variants = PushUnique(variants, word:sub(1, n - 3) .. "y")
  elseif n >= 5 and word:sub(-2) == "es" then
    variants = PushUnique(variants, word:sub(1, n - 1))
    variants = PushUnique(variants, word:sub(1, n - 2))
  elseif n >= 4 and word:sub(-1) == "s" then
    variants = PushUnique(variants, word:sub(1, n - 1))
  end
  return variants
end

--- UTF-8 character count of a string.
---@param s string
---@return integer
local function Utf8Len(s)
  if not sfind(s, "[\128-\255]") then
    return #s
  end
  local n = 0
  for _ in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + 1
  end
  return n
end

-- Module-local reusable buffers for UTF-8 edit distance (avoids per-call table allocation).
local cpA, cpB = {}, {}

---@param s string
---@param out string[]
---@return integer len
local function SplitUtf8(s, out)
  local n = 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + 1
    out[n] = ch
  end
  return n
end

--- True when ASCII string `a` and slice `hay[hstart..hend]` have Levenshtein edit distance <= 1 (zero allocation).
---@param a string
---@param hay string
---@param hstart integer
---@param hend integer
---@return boolean
local function EditDist1Ascii(a, hay, hstart, hend)
  local la = #a
  local lb = hend - hstart + 1
  local diff = lb - la
  if diff < -1 or diff > 1 then
    return false
  end
  local i, j = 1, hstart
  local skipped = false
  while i <= la and j <= hend do
    if sbyte(a, i) == sbyte(hay, j) then
      i = i + 1
      j = j + 1
    else
      if skipped then
        return false
      end
      skipped = true
      if diff == 0 then
        i = i + 1
        j = j + 1
      elseif diff == 1 then
        j = j + 1
      else
        i = i + 1
      end
    end
  end
  return true
end

--- True when UTF-8 strings `a` and `b` have edit distance <= 1.
---@param a string
---@param b string
---@return boolean
local function EditDist1Utf8(a, b)
  local la = SplitUtf8(a, cpA)
  local lb = SplitUtf8(b, cpB)
  local diff = lb - la
  if diff < -1 or diff > 1 then
    return false
  end
  local i, j = 1, 1
  local skipped = false
  while i <= la and j <= lb do
    if cpA[i] == cpB[j] then
      i = i + 1
      j = j + 1
    else
      if skipped then
        return false
      end
      skipped = true
      if diff == 0 then
        i = i + 1
        j = j + 1
      elseif diff == 1 then
        j = j + 1
      else
        i = i + 1
      end
    end
  end
  return true
end

--- True when `hay` contains a space-separated token within edit distance 1 of `word`.
---@param hay string
---@param word string
---@param isAscii boolean
---@return boolean
local function FuzzyMatchWord(hay, word, isAscii)
  local wlen = #word
  local hlen = #hay
  local pos = 1
  while pos <= hlen do
    local sp = sfind(hay, " ", pos, true)
    local tend = sp and (sp - 1) or hlen
    local tlen = tend - pos + 1
    if isAscii then
      local diff = tlen - wlen
      if diff >= -1 and diff <= 1 then
        if EditDist1Ascii(word, hay, pos, tend) then
          return true
        end
      end
    elseif tlen > 0 then
      local token = hay:sub(pos, tend)
      if EditDist1Utf8(word, token) then
        return true
      end
    end
    if not sp then
      break
    end
    pos = sp + 1
  end
  return false
end

---@class AgioWideWord
---@field w string
---@field variants string[]|nil
---@field fuzzy boolean
---@field isAscii boolean

---@class AgioWidePart
---@field raw string
---@field words AgioWideWord[]

---@class AgioWideQuery: AgioWidePart[]
---@field hasFuzzy boolean
---@field plural boolean
---@field fuzzy boolean
---@field fullQuery string|nil

---@param query string|nil
---@param opts? { plural?: boolean, fuzzy?: boolean }
---@return AgioWideQuery
function ItemMatch.ParseWide(query, opts)
  local usePlural = ItemMatch.WIDE_OPTIONS.plural
  if opts and opts.plural ~= nil then
    usePlural = opts.plural
  end
  local useFuzzy = ItemMatch.WIDE_OPTIONS.fuzzy
  if opts and opts.fuzzy ~= nil then
    useFuzzy = opts.fuzzy
  end
  local parts = { hasFuzzy = false, plural = usePlural == true, fuzzy = useFuzzy == true, fullQuery = nil } ---@cast parts AgioWideQuery
  if type(query) ~= "string" or query == "" then
    return parts
  end
  for rawPart in query:gmatch("[^;,]+") do
    local norm = ItemMatch.NormalizeWide(rawPart)
    if norm ~= "" then
      local allWords = {}
      local kept = {}
      for tok in norm:gmatch("%S+") do
        allWords[#allWords + 1] = tok
        if not STOP_WORDS[tok] then
          kept[#kept + 1] = tok
        end
      end
      local tokens = (#kept > 0) and kept or allWords
      local words = {}
      for i = 1, #tokens do
        local w = tokens[i]
        local variants = nil
        local syn = WORD_SYNONYMS[w]
        if syn then
          variants = PushUnique(variants, syn)
        end
        if parts.plural then
          variants = AddPluralVariants(w, variants)
          if syn then
            variants = AddPluralVariants(syn, variants)
          end
        end
        local isAscii = not sfind(w, "[\128-\255]")
        local allowF = parts.fuzzy and (isAscii and #w or Utf8Len(w)) >= FUZZY_MIN_LEN
        if allowF then
          parts.hasFuzzy = true
        end
        words[#words + 1] = { w = w, variants = variants, fuzzy = allowF, isAscii = isAscii }
      end
      parts[#parts + 1] = { raw = norm, words = words }
    end
  end
  -- Preserve the full normalised text when the query contains a comma so an item whose name contains that comma
  -- (e.g. "Thunderfury, Blessed Blade of the Windseeker") ranks ahead of matches of each comma-separated half.
  if #parts > 0 and sfind(query, ",", 1, true) then
    local fullNorm = ItemMatch.NormalizeWide(query)
    if fullNorm ~= "" then
      parts.fullQuery = fullNorm
    end
  end
  return parts
end

--- Finds `term` in `hay` and returns its match class (1=start of hay, 2=start of word, 3=inner) or nil.
---@param hay string
---@param term string
---@return integer|nil
local function FindTermClass(hay, term)
  local at = sfind(hay, term, 1, true)
  if not at then
    return nil
  end
  if at == 1 then
    return 1
  end
  local best = 3
  while at do
    if sbyte(hay, at - 1) == BYTE_SPACE then
      best = 2
      break
    end
    at = sfind(hay, term, at + 1, true)
  end
  return best
end

--- Classifies a single wide word against `hay`. Returns 1..3 (exact/variant), 4 (fuzzy), or nil.
---@param hay string
---@param wordEntry AgioWideWord
---@param allowFuzzy boolean|nil
---@return integer|nil
local function MatchWordClass(hay, wordEntry, allowFuzzy)
  local cls = FindTermClass(hay, wordEntry.w)
  if cls then
    return cls
  end
  local variants = wordEntry.variants
  if variants then
    for i = 1, #variants do
      cls = FindTermClass(hay, variants[i])
      if cls then
        return cls
      end
    end
  end
  if allowFuzzy and wordEntry.fuzzy and FuzzyMatchWord(hay, wordEntry.w, wordEntry.isAscii) then
    return 4
  end
  return nil
end

--- Ranks an already-normalised (NormalizeWide) string against a parsed wide query.
--- Lower is better: 0 (full comma-containing query exact or starts with), 1 (exact or starts with),
--- 2 (all words start words), 3 (all words inside), 4 (used fuzzy). Returns nil when no part matches.
---@param hay string
---@param parsed AgioWideQuery
---@param allowFuzzy boolean|nil
---@return integer|nil
function ItemMatch.ClassifyWideFolded(hay, parsed, allowFuzzy)
  if #parsed == 0 then
    return 1
  end
  if hay == "" then
    return nil
  end
  local fullQuery = parsed.fullQuery
  if fullQuery and (hay == fullQuery or sfind(hay, fullQuery, 1, true) == 1) then
    return 0
  end
  local best = nil
  for pi = 1, #parsed do
    local part = parsed[pi]
    local words = part.words
    local usedFuzzy = false
    local allStartWord = true
    local firstStartsHay = false
    local ok = true
    -- Check non-fuzzy matches first so a missing exact word skips fuzzy checks on the other words.
    local needFuzzy = false
    for wi = 1, #words do
      local cls = MatchWordClass(hay, words[wi], false)
      if cls then
        if cls == 3 then
          allStartWord = false
        elseif cls == 1 and wi == 1 then
          firstStartsHay = true
        end
      elseif allowFuzzy and words[wi].fuzzy then
        needFuzzy = true
      else
        ok = false
        break
      end
    end
    if ok and needFuzzy then
      for wi = 1, #words do
        local we = words[wi]
        if not MatchWordClass(hay, we, false) then
          if we.fuzzy and FuzzyMatchWord(hay, we.w, we.isAscii) then
            usedFuzzy = true
          else
            ok = false
            break
          end
        end
      end
    end
    if ok then
      local rank
      if usedFuzzy then
        rank = 4
      elseif hay == part.raw or firstStartsHay then
        rank = 1
      elseif allStartWord then
        rank = 2
      else
        rank = 3
      end
      if rank == 1 then
        return 1
      end
      if not best or rank < best then
        best = rank
      end
    end
  end
  return best
end

--- Fast boolean check on an already-normalised (NormalizeWide) string.
--- Delegates to ClassifyWideFolded so the word-matching loop lives in one place.
---@param hay string
---@param parsed AgioWideQuery
---@param allowFuzzy boolean|nil
---@return boolean
function ItemMatch.MatchesWideFolded(hay, parsed, allowFuzzy)
  return ItemMatch.ClassifyWideFolded(hay, parsed, allowFuzzy) ~= nil
end

--- Two-pass wide filter for listing search boxes: runs the normal wide pass first and falls back to fuzzy matching
--- only when nothing matched (and `opts.allowFuzzy ~= false` and the query has a 5+ letter word).
---@generic T
---@param list T[]
---@param query string|nil
---@param matchFn fun(item: T, parts: AgioWideQuery, allowFuzzy: boolean): boolean
---@param opts? { plural?: boolean, fuzzy?: boolean, allowFuzzy?: boolean }
---@return T[]
function ItemMatch.FilterWide(list, query, matchFn, opts)
  local parts = ItemMatch.ParseWide(query, opts)
  if #parts == 0 then
    local all = {}
    for i = 1, #list do
      all[i] = list[i]
    end
    return all
  end
  local out = {}
  for i = 1, #list do
    local item = list[i]
    if matchFn(item, parts, false) then
      out[#out + 1] = item
    end
  end
  local allowFuzzy = not (opts and opts.allowFuzzy == false)
  if #out == 0 and allowFuzzy and parts.hasFuzzy then
    for i = 1, #list do
      local item = list[i]
      if matchFn(item, parts, true) then
        out[#out + 1] = item
      end
    end
  end
  return out
end

--- Wide match check accepting raw text and a query string or parsed wide query.
---@param text string|nil
---@param query string|AgioWideQuery|nil
---@param allowFuzzy boolean|nil
---@return boolean
function ItemMatch.MatchesWide(text, query, allowFuzzy)
  ---@type AgioWideQuery
  local parsed
  if type(query) == "table" then
    parsed = query
  else
    ---@cast query string|nil
    parsed = ItemMatch.ParseWide(query)
  end
  if #parsed == 0 then
    return true
  end
  local hay = ItemMatch.NormalizeWide(text)
  if hay == "" then
    return false
  end
  return ItemMatch.MatchesWideFolded(hay, parsed, allowFuzzy)
end

--- Wide classify check accepting raw text and a query string or parsed wide query.
---@param text string|nil
---@param query string|AgioWideQuery|nil
---@param allowFuzzy boolean|nil
---@return integer|nil
function ItemMatch.ClassifyWide(text, query, allowFuzzy)
  ---@type AgioWideQuery
  local parsed
  if type(query) == "table" then
    parsed = query
  else
    ---@cast query string|nil
    parsed = ItemMatch.ParseWide(query)
  end
  if #parsed == 0 then
    return 1
  end
  local hay = ItemMatch.NormalizeWide(text)
  if hay == "" then
    return nil
  end
  return ItemMatch.ClassifyWideFolded(hay, parsed, allowFuzzy)
end
