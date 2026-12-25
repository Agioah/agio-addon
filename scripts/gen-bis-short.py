"""Generates addons/Agio/Data/BisShort.lua: the best-in-slot list of levels 55 to 60 that ships with Agio.

Usage: python -I scripts/gen-bis-short.py <easybis-checkout> <game-tables>
  easybis-checkout   the Easy BIS repository, for the data it keeps (read as text, never run): the stat weights, the item stats
                     and the gear each class can wear of ForeverDB.net (_build/cache/ForeverDB), the weapon stats read in the
                     game (_build/corrections/weapons.json) and where each item comes from (Data/Items.lua)
  game-tables        a folder with ItemSparse.csv and Item.csv, the game's item tables (wago.tools exports)

The ranking is calculated here. No ranked list is read. The score of an item for a specialization is the sum of its stats, its
armor and its damage per second, each times the weight of that specialization: the leveling weights for levels 55 to 59 and the
raid weights for level 60. An item takes part when:
  - it can be sold (Bonding 0 or 2), asks for level 55 to 60 and is in the game;
  - its source is known, and it is not only a PvP reward;
  - the class can wear it, and the specialization's weapon style allows it.
For each specialization, slot and character level, the best 2 that the level can use are taken. A relic has no stats to weigh:
every relic that passes counts for its class. Stdlib only, deterministic.
"""

import collections
import csv
import json
import os
import re
import sys

PICKS_PER_SLOT = 2
LEVEL_MIN = 55
LEVEL_MAX = 60
BONDING_OK = ("0", "2")
# Source groups that do not count alone: a PvP rank reward and an unknown source.
WEAK_GROUPS = frozenset("pu")
HEALING, SPELL_DAMAGE, SPELL_POWER = "41", "42", "45"

# The class ids of the game (the Sync dataset's ordered classes); the block names of the data are the tokens.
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

WEAPON, ARMOR = 2, 4
WAND = 19
# Armor subclasses: cloth, leather, mail, plate and shield need a proficiency; the relics belong to one class.
WORN_ARMOR = (1, 2, 3, 4, 6)
RELIC_CLASS = {7: "PALADIN", 8: "DRUID", 9: "SHAMAN"}
BACK = 16
SLOT_OF = {
    1: "head", 2: "neck", 3: "shoulder", 5: "chest", 20: "chest", 6: "waist", 7: "legs", 8: "feet", 9: "wrist",
    10: "hands", 11: "finger", 12: "trinket", BACK: "back", 17: "2h", 13: "1h", 21: "mh", 22: "oh_weapon",
    14: "shield", 23: "held", 15: "ranged", 25: "ranged", 26: "ranged",
}

CREDIT = (
    "-- Data: ForeverDB.net (https://foreverdb.net), through Easy BIS (GPL-3.0). "
    "Reuse requires this credit: see docs/third-party-notices.md."
)

OUT_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        "addons", "Agio", "Data", "BisShort.lua")


def read_text(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as fh:
        return fh.read().replace("\r\n", "\n")


def read_source_commit(checkout):
    """The commit the checkout's HEAD points to, read from .git (no git process)."""
    git_dir = os.path.join(checkout, ".git")
    head = read_text(git_dir, "HEAD").strip()
    if not head.startswith("ref: "):
        return head
    ref = head[5:]
    if os.path.isfile(os.path.join(git_dir, *ref.split("/"))):
        return read_text(git_dir, *ref.split("/")).strip()
    for line in read_text(git_dir, "packed-refs").split("\n"):
        parts = line.strip().split(" ")
        if len(parts) == 2 and parts[1] == ref:
            return parts[0]
    sys.exit("The commit of the Easy BIS checkout is not readable: " + ref)


def table_line(text, name):
    """The single line `ns.<name> = {...}` of a data file."""
    for line in text.split("\n"):
        if line.startswith("ns." + name + " = "):
            return line
    sys.exit("ns." + name + " was not found in the data")


def read_gear(gear_text, weapons):
    """Item id -> slot type, item class, subclass, stats, dps and armor, with the weapon stats read in the game laid over."""
    gear = {}
    for item_id, raw in re.findall(r'\[(\d+)\]="([^"]*)"', table_line(gear_text, "gear")):
        inv, item_class, subclass, _req, stats, dps, armor = raw.split(";")
        totals = collections.Counter()
        for stat, value in re.findall(r"(\d+):(-?\d+)", stats):
            totals[stat] += int(value)
        gear[int(item_id)] = {
            "inv": int(inv), "class": int(item_class), "subclass": int(subclass), "stats": totals,
            "dps": float(dps or 0) / 10, "armor": float(armor or 0),
        }
    for item_id, seen in weapons.items():
        item = gear.get(int(item_id))
        if item is None:
            continue
        healing, damage = seen.get("healing", 0), seen.get("damage", 0)
        if healing or damage:
            for stat in (HEALING, SPELL_DAMAGE, SPELL_POWER):
                item["stats"].pop(stat, None)
            if healing == damage:
                item["stats"][SPELL_POWER] = healing
            else:
                item["stats"][HEALING] = healing
                item["stats"][SPELL_DAMAGE] = damage
        if seen.get("dps"):
            item["dps"] = seen["dps"]
    return gear


def read_proficiencies(gear_text):
    """Class token -> (armor subclasses, weapon subclasses, whether it dual wields)."""
    out = {}
    pattern = r"([A-Z]+)=\{armor=\{(.*?)\},weapon=\{(.*?)\},dw=(\w+)\}"
    for token, armor, weapon, dual in re.findall(pattern, table_line(gear_text, "prof")):
        subclasses = [{int(n) for n in re.findall(r"\[(\d+)\]=", part)} for part in (armor, weapon)]
        out[token] = (subclasses[0], subclasses[1], dual != "nil")
    return out


def read_specs(finder_text):
    """Class token -> its specializations: the weapon style and the weights of the leveling and raid profiles."""
    out = {}
    for token, body in re.findall(r"^([A-Z]+)=\[==\[\n(.*?)\]==\]", finder_text, re.S | re.M):
        specs = {}
        for line in body.split("\n"):
            fields = line.split("\t")
            if fields[0] == "S":
                specs[fields[1]] = {"style": fields[4], "weights": {}}
            elif fields[0] == "W":
                pairs = re.findall(r"(\w+)=([-\d.]+)", fields[3])
                specs[fields[1]]["weights"][fields[2]] = {stat: float(value) for stat, value in pairs}
        out[token] = list(specs.values())
    return out


def read_source_groups(sources_text, items_text):
    """Item id -> the letters of where it comes from: ForeverDB's, or Easy BIS's for the ones that have none there."""
    groups = {}
    block = re.search(r"ns\.gfItemText = \[==\[\n(.*?)\]==\]", sources_text, re.S).group(1)
    for line in block.split("\n"):
        fields = line.split("|")
        if len(fields) > 2:
            groups[int(fields[0], 36)] = set(fields[2])
    for line in items_text.split("\n"):
        fields = line.split("|")
        if len(fields) > 3 and fields[0].isdigit() and not groups.get(int(fields[0]), set()) - WEAK_GROUPS:
            groups[int(fields[0])] = set(fields[2])
    return groups


def read_csv(path, columns):
    """Item id -> the named columns, as strings."""
    with open(path, encoding="utf-8", newline="") as fh:
        reader = csv.reader(fh)
        header = next(reader)
        at = [header.index(name) for name in columns]
        id_col = header.index("ID")
        return {int(row[id_col]): [row[i] for i in at] for row in reader if len(row) == len(header)}


def sellable_items(sparse, groups, absent):
    """Item id -> (required level, class mask) of the items that take part."""
    out = {}
    for item_id, (bonding, level, mask) in sparse.items():
        if bonding not in BONDING_OK or not LEVEL_MIN <= int(level) <= LEVEL_MAX or item_id in absent:
            continue
        if groups.get(item_id, set()) - WEAK_GROUPS:
            out[item_id] = (int(level), int(mask))
    return out


def slot_for(item, proficiency):
    """The slot an item takes for a class, or None when the class cannot wear it."""
    armor, weapon, _dual = proficiency
    slot = SLOT_OF.get(item["inv"])
    if item["class"] == WEAPON and item["subclass"] not in weapon:
        return None
    if item["class"] == ARMOR and item["inv"] != BACK and item["subclass"] in WORN_ARMOR and item["subclass"] not in armor:
        return None
    return slot


def hands_for(slot, style, dual):
    """The slots an item competes in, for a specialization's weapon style (any, 2h, dw, shield)."""
    if slot == "1h":
        slots = ["mh", "oh"] if dual else ["mh"]
    elif slot == "oh_weapon":
        slots = ["oh"] if dual else []
    elif slot in ("shield", "held"):
        slots = ["oh"]
    else:
        slots = [slot]
    if style == "2h":
        return [s for s in slots if s not in ("mh", "oh")]
    if style == "dw":
        return [] if slot in ("shield", "held", "2h") else slots
    if style == "shield":
        return [s for s in slots if s != "2h" and (s != "oh" or slot == "shield")]
    return slots


def score(item, weights):
    """The item's worth for a specialization: its stats, armor and damage per second, each times its weight."""
    total = sum(value * weights.get(stat, 0) for stat, value in item["stats"].items())
    total += item["armor"] * weights.get("armor", 0)
    if item["class"] == WEAPON:
        total += item["dps"] * weights.get("wand" if item["subclass"] == WAND else "dps", 0)
    return total


def class_list(token, specs, gear, proficiency, sellable, item_types):
    """The sorted item ids of one class."""
    bit = 1 << (CLASS_IDS[token] - 1)
    usable = {i: level for i, (level, mask) in sellable.items() if mask <= 0 or mask & bit}
    picked = set()
    for item_id in usable:
        item_class, subclass = (int(n) for n in item_types.get(item_id, ("0", "0")))
        if item_class == ARMOR and RELIC_CLASS.get(subclass) == token:
            picked.add(item_id)
    slots = {i: slot_for(gear[i], proficiency) for i in usable if i in gear}
    for spec in specs:
        for char_level in range(LEVEL_MIN, LEVEL_MAX + 1):
            weights = spec["weights"]["raid" if char_level == LEVEL_MAX else "lvl"]
            ranked = collections.defaultdict(list)
            for item_id, slot in slots.items():
                if slot is None or usable[item_id] > char_level:
                    continue
                worth = score(gear[item_id], weights)
                if worth > 0:
                    for hand in hands_for(slot, spec["style"], proficiency[2]):
                        ranked[hand].append((-worth, item_id))
            for entries in ranked.values():
                picked.update(item_id for _worth, item_id in sorted(entries)[:PICKS_PER_SLOT])
    return sorted(picked)


def lua_list(ids, indent):
    """A Lua table constructor of integer ids, 16 per line."""
    return [indent + ", ".join(str(n) for n in ids[i:i + 16]) + "," for i in range(0, len(ids), 16)]


def render(commit, build, by_token):
    tokens = sorted(CLASS_IDS, key=lambda t: CLASS_IDS[t])
    out = [
        CREDIT,
        "-- Calculated by scripts/gen-bis-short.py from ForeverDB's stat weights and item stats (build " + build + ") and the game's item table.",
        "-- Source commit: Easy BIS " + commit + ".",
        "-- Do not edit: run scripts/gen-bis-short.py again instead.",
        "local Agio = _G.Agio or {}",
        "_G.Agio = Agio",
        "",
        "-- The best-in-slot list of levels 55 to 60 (Agio.BisShort): per class, the two best PvE items of each specialization, slot",
        "-- and character level that the Auction House sells, and the relics it sells. Same shape as the Agio Sync dataset:",
        "-- class_item_ids by token, and the ordered classes (id, token). Agio.PriceEngine reads it joined with the Agio Sync list",
        "-- (Adapters/MarketProviderAdapter.lua), and the BiS category scans that join.",
        "Agio.BisShort = {",
        "\tclasses = {",
    ]
    for token in tokens:
        out.append("\t\t{ id = " + str(CLASS_IDS[token]) + ', token = "' + token + '" },')
    out.append("\t},")
    out.append("\tclass_item_ids = {")
    for token in tokens:
        out.append("\t\t" + token + " = {")
        out.extend(lua_list(by_token[token], "\t\t\t"))
        out.append("\t\t},")
    out.append("\t},")
    out.append("}")
    out.append("")
    return "\n".join(out)


def main(argv):
    if len(argv) != 3:
        sys.exit("Usage: python -I scripts/gen-bis-short.py <easybis-checkout> <game-tables>")
    checkout, tables = argv[1], argv[2]
    source = os.path.join(checkout, "_build", "cache", "ForeverDB")
    corrections = os.path.join(checkout, "_build", "corrections")
    gear_text = read_text(source, "Gear.lua")
    gear = read_gear(gear_text, json.loads(read_text(corrections, "weapons.json"))["items"])
    proficiencies = read_proficiencies(gear_text)
    specs = read_specs(read_text(source, "GearFinder.lua"))
    groups = read_source_groups(read_text(source, "GearSources.lua"), read_text(checkout, "Data", "Items.lua"))
    absent = set(json.loads(read_text(corrections, "game.json"))["absent"])
    sparse = read_csv(os.path.join(tables, "ItemSparse.csv"), ("Bonding", "RequiredLevel", "AllowableClass"))
    item_types = read_csv(os.path.join(tables, "Item.csv"), ("ClassID", "SubclassID"))
    missing = sorted(t for t in CLASS_IDS if t not in specs or t not in proficiencies)
    if missing:
        sys.exit("The data has no weights or proficiencies for: " + ", ".join(missing))
    sellable = sellable_items(sparse, groups, absent)
    by_token = {t: class_list(t, specs[t], gear, proficiencies[t], sellable, item_types) for t in CLASS_IDS}
    build = re.search(r'build="([0-9.]+)"', read_text(source, "Meta.lua")).group(1)
    with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(render(read_source_commit(checkout), build, by_token))
    union = set().union(*by_token.values())
    print("wrote " + OUT_PATH + ": " + str(len(union)) + " items in " + str(len(by_token)) + " classes")


if __name__ == "__main__":
    main(sys.argv)
