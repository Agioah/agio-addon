-- Offline test of the glyphs of the texts (issue #197): every non-ASCII character of a registered es or en text must be
-- drawn by the body fonts of both families (Inter and Manrope, every weight the body uses). A character one of them lacks
-- shows as an empty box in the game. The check reads the character maps (cmap, formats 4 and 12) of the shipped .ttf
-- files. The spaced subsets (Caps, Title, Wide) are not body fonts and are not checked. The client's own fonts (ko, zh,
-- ru...) are not checked: their scripts are excluded (ClientScript), which the bundled fonts do not draw.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/font_glyphs.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FONT_DIR = "Agio/Media/Fonts/" -- the tests run from addons/
	local BODY_FILES = {
		"Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf", "Inter-ExtraBold.ttf",
		"Manrope-Regular.ttf", "Manrope-Medium.ttf", "Manrope-SemiBold.ttf", "Manrope-Bold.ttf", "Manrope-ExtraBold.ttf",
	}

	local function U16(d, pos)
		local a, b = string.byte(d, pos, pos + 1)
		return a * 256 + b
	end

	local function U32(d, pos)
		local a, b, c, e = string.byte(d, pos, pos + 3)
		return ((a * 256 + b) * 256 + c) * 256 + e
	end

	-- The code points a font maps (cmap subtables of format 4 and 12). Returns a set { [codepoint] = true }.
	local function MappedCodePoints(d)
		local set = {}
		local numTables = U16(d, 5)
		local cmapOff = nil
		for i = 0, numTables - 1 do
			local rec = 13 + 16 * i
			if string.sub(d, rec, rec + 3) == "cmap" then
				cmapOff = U32(d, rec + 8) + 1 -- the table offsets are from the file start (0-based); strings are 1-based
			end
		end
		if not cmapOff then
			return set
		end
		local count = U16(d, cmapOff + 2)
		for i = 0, count - 1 do
			local sub = cmapOff + U32(d, cmapOff + 4 + 8 * i + 4)
			local format = U16(d, sub)
			if format == 4 then
				local segs = U16(d, sub + 6) / 2
				local ends = sub + 14
				local starts = ends + 2 * segs + 2
				for s = 0, segs - 1 do
					local last, first = U16(d, ends + 2 * s), U16(d, starts + 2 * s)
					if first <= last and last ~= 0xFFFF then
						for cp = first, last do
							set[cp] = true
						end
					end
				end
			elseif format == 12 then
				local groups = U32(d, sub + 12)
				for g = 0, groups - 1 do
					local pos = sub + 16 + 12 * g
					local first, last = U32(d, pos), U32(d, pos + 4)
					for cp = first, last do
						set[cp] = true
					end
				end
			end
		end
		return set
	end

	local function S16(d, pos)
		local v = U16(d, pos)
		if v >= 32768 then
			v = v - 65536
		end
		return v
	end

	-- The table at a tag's offset (1-based position in the file), or nil.
	local function TableOffset(d, tag)
		local numTables = U16(d, 5)
		for i = 0, numTables - 1 do
			local rec = 13 + 16 * i
			if string.sub(d, rec, rec + 3) == tag then
				return U32(d, rec + 8) + 1
			end
		end
		return nil
	end

	-- The glyph of each code point of the cmap (formats 4 and 12, with the id deltas and the range offsets of format 4).
	-- Returns { [codepoint] = glyph id }; a code point the font maps to glyph 0 (nothing) is left out.
	local function GlyphIds(d)
		local map = {}
		local cmapOff = TableOffset(d, "cmap")
		if not cmapOff then
			return map
		end
		for i = 0, U16(d, cmapOff + 2) - 1 do
			local sub = cmapOff + U32(d, cmapOff + 4 + 8 * i + 4)
			local format = U16(d, sub)
			if format == 4 then
				local segs = U16(d, sub + 6) / 2
				local ends = sub + 14
				local starts = ends + 2 * segs + 2
				local deltas = starts + 2 * segs
				local ranges = deltas + 2 * segs
				for s = 0, segs - 1 do
					local last, first = U16(d, ends + 2 * s), U16(d, starts + 2 * s)
					local delta, range = S16(d, deltas + 2 * s), U16(d, ranges + 2 * s)
					if first <= last and last ~= 0xFFFF then
						for cp = first, last do
							local gid
							if range == 0 then
								gid = (cp + delta) % 65536
							else
								gid = U16(d, ranges + 2 * s + range + 2 * (cp - first))
								if gid ~= 0 then
									gid = (gid + delta) % 65536
								end
							end
							if gid ~= 0 then
								map[cp] = gid
							end
						end
					end
				end
			elseif format == 12 then
				for g = 0, U32(d, sub + 12) - 1 do
					local pos = sub + 16 + 12 * g
					local first, last, glyph = U32(d, pos), U32(d, pos + 4), U32(d, pos + 8)
					for cp = first, last do
						map[cp] = glyph + (cp - first)
					end
				end
			end
		end
		return map
	end

	-- The advance width of each glyph in font units, and the units per em: { gid -> advance }, upem.
	local function Advances(d)
		local head, hhea, hmtx = TableOffset(d, "head"), TableOffset(d, "hhea"), TableOffset(d, "hmtx")
		local upem = head and U16(d, head + 18) or 1000
		local count = hhea and U16(d, hhea + 34) or 0
		local function AdvanceOf(gid)
			if not hmtx or count == 0 then
				return 0
			end
			return U16(d, hmtx + 4 * math.min(gid, count - 1))
		end
		return AdvanceOf, upem
	end

	-- The character maps of the body files, read once: { file = set }. nil for a file that cannot be read.
	local function ReadBodyFonts()
		local maps, missing = {}, {}
		for _, name in ipairs(BODY_FILES) do
			local f = io.open(FONT_DIR .. name, "rb")
			if not f then
				missing[#missing + 1] = name
			else
				local data = f:read("*a")
				f:close()
				maps[name] = MappedCodePoints(data)
			end
		end
		return maps, missing
	end

	-- The scripts the client draws with its own font (Korean, Chinese, Japanese: the language names of the choice list are
	-- shown in their own script, SCRIPT_FONTS in Theme/Fonts.lua). They are not checked against the bundled files.
	local function ClientScript(cp)
		return (cp >= 0x1100 and cp <= 0x11FF) or (cp >= 0x3000 and cp <= 0x30FF) or (cp >= 0x3130 and cp <= 0x318F)
			or (cp >= 0x3400 and cp <= 0x4DBF) or (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0xAC00 and cp <= 0xD7AF)
			or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0xFF00 and cp <= 0xFFEF)
	end

	-- The code points of a UTF-8 text, one per character (a malformed byte counts as its own code point).
	local function CodePoints(text)
		local out = {}
		local i = 1
		while i <= #text do
			local b = string.byte(text, i)
			local len, cp = 1, b
			if b >= 0xF0 and b <= 0xF7 then
				len, cp = 4, b - 0xF0
			elseif b >= 0xE0 and b <= 0xEF then
				len, cp = 3, b - 0xE0
			elseif b >= 0xC0 and b <= 0xDF then
				len, cp = 2, b - 0xC0
			end
			if len > 1 then
				for k = 1, len - 1 do
					local c = string.byte(text, i + k) or 0x80
					cp = cp * 64 + (c - 0x80)
				end
			end
			out[#out + 1] = { cp = cp, bytes = string.sub(text, i, i + len - 1) }
			i = i + len
		end
		return out
	end

	Test("Font glyphs #197: every non-ASCII character of an es or en text is drawn by the body fonts of both families", function()
		local maps, missing = ReadBodyFonts()
		AssertEq(#missing, 0, "every body font file is shipped (missing: " .. table.concat(missing, ", ") .. ")")
		local failures = {}
		local checked = 0
		local namespaces = Agio.Strings.Namespaces()
		for _, ns in ipairs(namespaces) do
			for _, key in ipairs(Agio.Strings.Keys(ns)) do
				local entry = Agio.Strings.Entry(ns, key)
				for _, lang in ipairs({ "es", "en" }) do
					local text = entry and entry[lang]
					if type(text) == "string" and text:find("[\128-\255]") then
						for _, ch in ipairs(CodePoints(text)) do
							if ch.cp > 127 and not ClientScript(ch.cp) then
								checked = checked + 1
								for _, name in ipairs(BODY_FILES) do
									if not maps[name][ch.cp] then
										failures[#failures + 1] = string.format("%s.%s (%s): U+%04X %s is not in %s",
											ns, key, lang, ch.cp, ch.bytes, name)
									end
								end
							end
						end
					end
				end
			end
		end
		AssertTrue(checked > 0, "the registered texts have non-ASCII characters to check")
		AssertEq(#failures, 0, "characters the body fonts lack (empty boxes in the game):\n  " .. table.concat(failures, "\n  "))
	end)

	-- The buy list's empty group text is the "dim" role: 10 px plus the text size offset (0 to 4, default 1), in the small role's
	-- weight 500 (Inter-Medium by default; Manrope-Medium for the Manrope variations). The narrowest buy list window is
	-- 300 px and the name is inset 30 px on the left and 6 px on the right: 264 px. The text must wrap to at most two lines
	-- there when it does not fit one line (the row is one item row high, which holds two lines), so it is drawn whole.
	Test("Font glyphs #197: the empty group text wraps to at most two lines in the narrowest buy list window, in es and en, at every text size", function()
		local ROOM = 264
		local entry = nil
		for _, key in ipairs(Agio.Strings.Keys("quickbuy")) do
			if key == "group_empty" then
				entry = Agio.Strings.Entry("quickbuy", key)
			end
		end
		AssertTrue(entry ~= nil, "the empty group text is registered")
		local report = {}
		local function Report()
			return table.concat(report, "; ")
		end
		for offset = 0, 4 do
		for _, name in ipairs({ "Inter-Medium.ttf", "Manrope-Medium.ttf" }) do
			local f = assert(io.open(FONT_DIR .. name, "rb"))
			local data = f:read("*a")
			f:close()
			local gids = GlyphIds(data)
			local advanceOf, upem = Advances(data)
			local SIZE = 10 + offset
			local function Width(text)
				local w = 0
				for _, ch in ipairs(CodePoints(text)) do
					w = w + (gids[ch.cp] and advanceOf(gids[ch.cp]) or 0) * SIZE / upem
				end
				return w
			end
			local space = Width(" ")
			for _, lang in ipairs({ "es", "en" }) do
				local text = entry[lang]
				AssertTrue(type(text) == "string" and text ~= "", "the " .. lang .. " text is registered")
				local lines, cur, longest = 1, 0, 0
				for word in string.gmatch(text, "%S+") do
					local w = Width(word)
					longest = math.max(longest, w)
					if cur == 0 then
						cur = w
					elseif cur + space + w <= ROOM then
						cur = cur + space + w
					else
						lines = lines + 1
						cur = w
					end
				end
				report[#report + 1] = string.format("%s %s at %d px: %.1f px on one line, %d line(s)", name, lang, SIZE, Width(text), lines)
				AssertTrue(longest <= ROOM, "no word is wider than the window (" .. Report() .. ")")
				AssertTrue(lines <= 2, "the text wraps to at most two lines (" .. Report() .. ")")
			end
		end
		end
	end)
end
