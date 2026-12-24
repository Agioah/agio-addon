"""Extracts, from the full WoW Forever LuaCATS dump, only the definitions this addon uses.

Usage: python -I scripts/extract-wow-types.py [path/to/WowForeverAPI.lua]
Source: the full WoW Forever LuaCATS dump, given as the argument or in the env AGIO_WOW_API_DUMP (required).
Output: types/WowForeverAPI.lua (LuaLS library, see .luarc.json)

Used = every `C_Namespace.Function` and `Enum.Name` referenced by **/*.lua, plus the classes,
aliases and enums those signatures reference (transitively). Re-run after adding a new API call.
"""

import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_ARG = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("AGIO_WOW_API_DUMP")
if not SRC_ARG:
    sys.exit("Give the API dump path as the argument or set AGIO_WOW_API_DUMP.")
SRC = Path(SRC_ARG)
OUT = ROOT / "types" / "WowForeverAPI.lua"

text = SRC.read_text(encoding="utf-8")
blocks = [b for b in re.split(r"\n\s*\n", text.replace("\r\n", "\n")) if b.strip()]

used_fn, used_enum = set(), set()
for path in ROOT.glob("Agio*/**/*.lua"):
    code = path.read_text(encoding="utf-8", errors="replace")
    used_fn.update(re.findall(r"\b(C_[A-Za-z]+\.[A-Za-z_]+)\b", code))
    used_enum.update(re.findall(r"\bEnum\.([A-Za-z_]+)\b", code))
    # The adapters reach the client through local aliases and name-based helpers (Call("Name"), Has("Name")).
    for alias, ns in (
        (("ah", "C_AuctionHouse"), ("item", "C_Item"), ("cont", "C_Container"))
        if "AH" in path.parts
        else ()
    ):
        used_fn.update(
            f"{ns}.{n}" for n in re.findall(r"\b" + alias + r"\.([A-Za-z_]+)\b", code)
        )
    # plain global client functions (CreateFrame, GetTime...), called directly or through _G
    used_fn.update(re.findall(r"([A-Z][A-Za-z0-9]+)\s*\(", code))
    used_fn.update(re.findall(r"_G\.([A-Za-z][A-Za-z0-9_]+)", code))
    if path.name == "AuctionApi.lua":
        used_fn.update(
            "C_AuctionHouse." + n
            for n in re.findall(r'\b(?:Call|Has)\("([A-Za-z_]+)"', code)
        )

type_blocks = {}  # name -> block
fn_blocks = {}  # "NS.Fn" -> block
ns_lines = {}
header = []
# Upstream gap: the dump declares TimerCallback as an empty class; the client takes a plain function (C_Timer.After).
# AtlasInfo.rawSize is a `vector2` the dump never defines: the field is written as the table shape it holds.
TYPE_OVERRIDES = {
    "TimerCallback": "---@alias TimerCallback fun()",
    "AtlasInfo": "\n".join(
        [
            "---@class AtlasInfo",
            "---@field elementName string",
            "---@field width number",
            "---@field height number",
            "---@field rawSize { x: number, y: number }",
            "---@field leftTexCoord number",
            "---@field rightTexCoord number",
            "---@field topTexCoord number",
            "---@field bottomTexCoord number",
            "---@field tilesHorizontally boolean",
            "---@field tilesVertically boolean",
            "---@field file? number",
            "---@field filename? string",
            "---@field sliceData? UITextureSliceData",
        ]
    ),
}
# Upstream gap: the dump drops the type, or the name, of some `---@param` / `---@return` lines (they read `---@return  name`).
# Each function maps to its (old line, new line) pairs, applied in order to its own block; a pair that matches no line stops
# the extraction. The types come from the client API and from how the addon reads the value (see the comments in the file).
SIGNATURE_OVERRIDES = {
    "C_AddOns.LoadAddOn": [
        ("---@return  loaded", "---@return boolean loaded"),
        ("---@return  value", "---@return string? reason"),
    ],
    "C_AuctionHouse.CalculateCommodityDeposit": [
        ("---@return  depositCost", "---@return number depositCost")
    ],
    "C_AuctionHouse.CalculateItemDeposit": [
        ("---@return  depositCost", "---@return number depositCost")
    ],
    "C_AuctionHouse.GetCommoditySearchResultInfo": [
        ("---@return  result", "---@return CommoditySearchResultInfo result")
    ],
    "C_AuctionHouse.GetItemKeyInfo": [
        ("---@return  itemKeyInfo", "---@return ItemKeyInfo itemKeyInfo")
    ],
    "C_AuctionHouse.GetItemSearchResultInfo": [
        ("---@return  result", "---@return ItemSearchResultInfo result")
    ],
    "C_AuctionHouse.GetOwnedAuctionInfo": [
        ("---@return  ownedAuction", "---@return OwnedAuctionInfo ownedAuction")
    ],
    "C_AuctionHouse.GetReplicateItemInfo": [
        ("---@return  name", "---@return string name"),
        ("---@return  texture", "---@return number texture"),
        ("---@return  usable", "---@return boolean usable"),
        ("---@return  levelType", "---@return string levelType"),
        ("---@return  highBidder", "---@return string? highBidder"),
        ("---@return  bidderFullName", "---@return string? bidderFullName"),
        ("---@return  owner", "---@return string? owner"),
        ("---@return  ownerFullName", "---@return string? ownerFullName"),
        ("---@return  hasAllInfo", "---@return boolean hasAllInfo"),
    ],
    "C_AuctionHouse.PostItem": [
        ("---@param  BigUInteger", "---@param bid BigUInteger|nil"),
        ("---@param  BigUInteger", "---@param buyout BigUInteger"),
    ],
    "C_BattleNet.GetFriendAccountInfo": [
        ("---@param  string", "---@param wowAccountGUID string"),
        # Not read by the addon: the table shape is not documented here, so it is a plain table.
        ("---@return  accountInfo", "---@return table accountInfo"),
    ],
    "C_BattleNet.GetFriendGameAccountInfo": [
        ("---@return  gameAccountInfo", "---@return table gameAccountInfo")
    ],
    "C_CVar.GetCVar": [("---@return  value", "---@return string? value")],
    "C_Container.GetContainerNumFreeSlots": [
        ("---@return  bagFamily", "---@return number bagFamily")
    ],
    "C_CreatureInfo.GetClassInfo": [
        ("---@return  classInfo", "---@return table classInfo")
    ],
    "C_Item.GetItemIcon": [("---@return  icon", "---@return number icon")],
    "C_Item.GetItemIconByID": [("---@return  icon", "---@return number icon")],
    "C_Item.GetItemInfo": [("---@return  setID", "---@return number setID")],
    "C_Item.GetItemLink": [("---@return  itemLink", "---@return string? itemLink")],
    "C_Texture.GetAtlasInfo": [
        ("---@param atlas textureAtlas", "---@param atlas string")
    ],
    "C_TradeSkillUI.GetRecipeSchematic": [
        ("---@param  number", "---@param recipeLevel number")
    ],
    "GetPlayerInfoByGUID": [("---@return  level", "---@return number level")],
    "IsMouseButtonDown": [("---@param  mouseButton", "---@param button string")],
    "UnitGUID": [("---@return  result", "---@return string result")],
    "UnitSex": [("---@return  sex", "---@return number sex")],
}

for b in blocks:
    first = b.lstrip().split("\n", 1)[0]
    m = re.match(r"---@class (\w+)", b)
    a = re.search(r"^---@alias (\w+)", b, re.M)
    f = re.search(r"^function ([\w.]+)\(", b, re.M)
    if m and not f:
        type_blocks[m.group(1)] = b
    elif a and not f:
        type_blocks[a.group(1)] = b
    elif f:
        fn_blocks[f.group(1)] = b
    elif re.match(r"^C_\w+ = C_\w+ or \{\}", first):
        for line in b.split("\n"):
            mm = re.match(r"^(C_\w+) = ", line)
            if mm:
                ns_lines[mm.group(1)] = line
    elif first.startswith("---@meta") or first.startswith("--"):
        header.append(b)

for fn_name, fixes in SIGNATURE_OVERRIDES.items():
    if fn_name not in fn_blocks:
        sys.exit(f"SIGNATURE_OVERRIDES: {fn_name} is not in the dump")
    for old, new in fixes:
        fixed, count = re.subn(
            r"^" + re.escape(old) + r"$", new, fn_blocks[fn_name], count=1, flags=re.M
        )
        if count != 1:
            sys.exit(f"SIGNATURE_OVERRIDES: {fn_name} has no line {old!r}")
        fn_blocks[fn_name] = fixed

keep_fn = sorted(k for k in used_fn if k in fn_blocks)
needed, queue = set(), []


def want(name):
    if name in type_blocks and name not in needed:
        needed.add(name)
        queue.append(name)


for k in keep_fn:
    for ident in re.findall(r"\b[A-Za-z_]\w*\b", fn_blocks[k]):
        want(ident)
for e in used_enum:
    want(e)
while queue:
    for ident in re.findall(r"\b[A-Za-z_]\w*\b", type_blocks[queue.pop()]):
        want(ident)

# Type names the dump references but never defines (upstream gaps): declare them as `any` so LuaLS does not warn.
BUILTIN = {
    "number",
    "string",
    "boolean",
    "table",
    "function",
    "any",
    "nil",
    "integer",
    "userdata",
    "thread",
    "unknown",
    "self",
}
referenced = set()
for k in keep_fn:
    referenced.update(
        re.findall(
            r"---@(?:param|return|field)\s+(?:\w+\??\s+)?([A-Z]\w*)", fn_blocks[k]
        )
    )
for name in needed:
    referenced.update(re.findall(r"---@field\s+\w+\??\s+([A-Z]\w*)", type_blocks[name]))
# Client result tables written by hand in types/WowClientTypes.lua: they are not gaps, so no `any` alias for them.
HAND_WRITTEN = set(
    re.findall(
        r"^---@(?:class|alias) (\w+)",
        (ROOT / "types" / "WowClientTypes.lua").read_text(encoding="utf-8"),
        re.M,
    )
)
missing_types = sorted(
    t
    for t in referenced
    if t not in type_blocks
    and t not in BUILTIN
    and t not in HAND_WRITTEN
    and t != "Enum"
)

out = [
    "---@meta",
    "-- WoW: Forever API definitions: ONLY the subset Agio uses.",
    "-- Extracted by scripts/extract-wow-types.py from the client's own APIDocumentation dump",
    "-- (Atraeau/WoW-Addons, build 70790, interface 16001). Do not edit by hand; re-run the tool.",
    "",
    "Enum = Enum or {}",
    "",
]
type_blocks.update(TYPE_OVERRIDES)
for name in type_blocks:  # original order
    if name in needed:
        out.append(type_blocks[name] + "\n")
for t in missing_types:
    out.append(f"---@alias {t} any")
out.append("")
for ns in sorted({k.split(".")[0] for k in keep_fn}):
    out.append(ns_lines.get(ns, f"{ns} = {ns} or {{}}"))
out.append("")
for k in keep_fn:
    out.append(fn_blocks[k] + "\n")
OUT.parent.mkdir(exist_ok=True)
OUT.write_text("\n".join(out), encoding="utf-8", newline="\n")
missing = sorted(
    k
    for k in used_fn
    if k not in fn_blocks and "." in k and k.split(".")[1][:1].isupper()
)
print(
    f"functions kept: {len(keep_fn)}, types kept: {len(needed)}, size: {OUT.stat().st_size} bytes"
)
print(
    "referenced but not in the dump (untyped, verify in game):",
    ", ".join(missing) or "none",
)
