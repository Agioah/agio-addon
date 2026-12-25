"""Generates addons/Agio/Data/BisShort.lua: the short best-in-slot list of level 55-60 that ships with Agio.

Usage: python -I scripts/gen-bis-short.py <easybis-checkout> <path/to/ItemSparse.csv>
  easybis-checkout   the Easy BIS repository (its Data/Lists.lua and Data/Meta.lua are read, never run)
  ItemSparse.csv     the game's item table (a wago.tools export, one row per item id)

Rule, per class block of Data/Lists.lua and per `L <spec> pve <slot> <entries>` line:
  - walk the entries best first (the order of the line);
  - skip an entry whose flags hold p (PvP reward), v (Premier piece), u (no known source) or the phase 9 digit;
  - skip an id that is not in the item table, a Bonding other than 0 or 2, and a RequiredLevel outside 55..60;
  - for each character level from 55 to 60, take the first 2 that pass and that the level can use; each taken item also takes its twin (the other faction's id, field 4 of the entry)
    when the twin is in the table and passes the Bonding and level rules. The twin has no flags of its own in the
    line, so it inherits the flags the entry passed with.
Entries are `id:score:flags:twin:limit:rank:suffix` (Data/Lists.lua header). The output has one list per class token,
sorted, and the class ids of the Sync dataset shape (ids 1,2,3,4,5,7,8,9,11). Stdlib only, deterministic.
"""

import csv
import os
import re
import sys

PICKS_PER_SLOT = 2
LEVEL_MIN = 55
LEVEL_MAX = 60
BONDING_OK = ("0", "2")
SKIP_FLAGS = ("p", "v", "u")
PHASE_NINE = "9"

# The class ids of the game (the Sync dataset's ordered classes); the Easy BIS block names are the tokens.
CLASS_IDS = {
    "WARRIOR": 1,
    "PALADIN": 2,
    "HUNTER": 3,
    "ROGUE": 4,
    "PRIEST": 5,
    "SHAMAN": 7,
    "MAGE": 8,
    "WARLOCK": 9,
    "DRUID": 11,
}

CREDIT = (
    "-- Data: ForeverDB.net (https://foreverdb.net), through Easy BIS (GPL-3.0). "
    "Reuse requires this credit: see docs/third-party-notices.md."
)

OUT_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        "addons", "Agio", "Data", "BisShort.lua")


def read_source_commit(checkout):
    """The commit the checkout's HEAD points to, read from .git (no git process)."""
    git_dir = os.path.join(checkout, ".git")
    with open(os.path.join(git_dir, "HEAD"), encoding="utf-8") as fh:
        head = fh.read().strip()
    if not head.startswith("ref: "):
        return head
    ref = head[5:]
    ref_file = os.path.join(git_dir, *ref.split("/"))
    if os.path.isfile(ref_file):
        with open(ref_file, encoding="utf-8") as fh:
            return fh.read().strip()
    with open(os.path.join(git_dir, "packed-refs"), encoding="utf-8") as fh:
        for line in fh:
            parts = line.strip().split(" ")
            if len(parts) == 2 and parts[1] == ref:
                return parts[0]
    sys.exit("The commit of the Easy BIS checkout is not readable: " + ref)


def read_build(checkout):
    """The build the Easy BIS data was made for (Data/Meta.lua, a plain assignment, read as text)."""
    with open(os.path.join(checkout, "Data", "Meta.lua"), encoding="utf-8") as fh:
        match = re.search(r'build\s*=\s*"([0-9.]+)"', fh.read())
    return match.group(1) if match else "unknown"


def read_item_table(path):
    """Bonding and RequiredLevel of every item id of the game table, as strings."""
    rows = {}
    with open(path, encoding="utf-8", newline="") as fh:
        reader = csv.reader(fh)
        header = next(reader)
        id_col = header.index("ID")
        bonding_col = header.index("Bonding")
        level_col = header.index("RequiredLevel")
        for row in reader:
            if len(row) > max(id_col, bonding_col, level_col):
                rows[int(row[id_col])] = (row[bonding_col], int(row[level_col]))
    return rows


def passes(item_id, table, char_level):
    """True when the id is in the table with a tradeable Bonding and a level from LEVEL_MIN to the character's."""
    row = table.get(item_id)
    if row is None:
        return False
    bonding, level = row
    return bonding in BONDING_OK and LEVEL_MIN <= level <= char_level


def pick_line(entries, table, char_level):
    """The ids one `L` line gives to a character level: the first PICKS_PER_SLOT passing entries, each with its twin when the twin passes."""
    picked = []
    taken = 0  # entries, a twin is not one of its own
    for entry in entries.split():
        parts = entry.split(":")
        item_id = int(parts[0])
        flags = parts[2] if len(parts) > 2 else ""
        if any(flag in flags for flag in SKIP_FLAGS) or PHASE_NINE in flags:
            continue
        if not passes(item_id, table, char_level):
            continue
        picked.append(item_id)
        twin = parts[3] if len(parts) > 3 else ""
        if twin.isdigit() and passes(int(twin), table, char_level):
            picked.append(int(twin))
        taken += 1
        if taken >= PICKS_PER_SLOT:
            break
    return picked


def class_lists(lists_text, table):
    """Token -> sorted, unique item ids, for each class block of Data/Lists.lua (read as text, never run)."""
    out = {}
    for block in re.finditer(r"^([A-Z]+) = \[==\[\n(.*?)\n\]==\]", lists_text, re.M | re.S):
        token, body = block.group(1), block.group(2)
        ids = set()
        for line in body.split("\n"):
            fields = line.split("\t")
            if len(fields) == 5 and fields[0] == "L" and fields[2] == "pve":
                # The line's picks: at most PICKS_PER_SLOT entries that pass, plus their twins.
                for char_level in range(LEVEL_MIN, LEVEL_MAX + 1):
                    ids.update(pick_line(fields[4], table, char_level))
        out[token] = sorted(ids)
    return out


def lua_list(ids, indent):
    """A Lua table constructor of integer ids, 16 per line."""
    lines = []
    for i in range(0, len(ids), 16):
        chunk = ", ".join(str(n) for n in ids[i:i + 16])
        lines.append(indent + chunk + ",")
    return lines


def render(commit, build, by_token):
    tokens = sorted(CLASS_IDS, key=lambda t: CLASS_IDS[t])
    out = [
        CREDIT,
        "-- Generated by scripts/gen-bis-short.py from the Easy BIS class lists (Data/Lists.lua, build " + build + ") and the game's item table.",
        "-- Source commit: Easy BIS " + commit + ".",
        "-- Do not edit: run scripts/gen-bis-short.py again instead.",
        "local Agio = _G.Agio or {}",
        "_G.Agio = Agio",
        "",
        "-- The short best-in-slot list of level 55-60 (Agio.BisShort): per class, the two best PvE items of each specialization,",
        "-- slot and character level (55 to 60) that the Auction House sells, with their twins. Same shape as the Agio Sync",
        "-- dataset: class_item_ids by token, and the ordered classes (id, token). Agio.PriceEngine reads it joined with the",
        "-- Agio Sync list (Adapters/MarketProviderAdapter.lua), and the BiS category scans that join.",
        "Agio.BisShort = {",
        "\tclasses = {",
    ]
    for token in tokens:
        out.append("\t\t{ id = " + str(CLASS_IDS[token]) + ', token = "' + token + '" },')
    out.append("\t},")
    out.append("\tclass_item_ids = {")
    for token in tokens:
        ids = by_token.get(token, [])
        out.append("\t\t" + token + " = {")
        out.extend(lua_list(ids, "\t\t\t"))
        out.append("\t\t},")
    out.append("\t},")
    out.append("}")
    out.append("")
    return "\n".join(out)


def main(argv):
    if len(argv) != 3:
        sys.exit("Usage: python -I scripts/gen-bis-short.py <easybis-checkout> <path/to/ItemSparse.csv>")
    checkout, sparse = argv[1], argv[2]
    with open(os.path.join(checkout, "Data", "Lists.lua"), encoding="utf-8") as fh:
        lists_text = fh.read().replace("\r\n", "\n")
    table = read_item_table(sparse)
    by_token = class_lists(lists_text, table)
    missing = sorted(set(CLASS_IDS) - set(by_token))
    if missing:
        sys.exit("Easy BIS has no block for: " + ", ".join(missing))
    text = render(read_source_commit(checkout), read_build(checkout), by_token)
    with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    total = sum(len(v) for v in by_token.values())
    print("wrote " + OUT_PATH + ": " + str(total) + " ids in " + str(len(by_token)) + " classes")


if __name__ == "__main__":
    main(sys.argv)
