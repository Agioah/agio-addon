#!/usr/bin/env python3
"""Offline report of the Buy tab search timing (ah-search-timing).

Reads the Agio SavedVariables file, takes the `search.timing` (info) and `search.timing.lost` (warn) entries of the
structured log (AgioLogDB.days[*].entries) and prints one summary: how many searches were drawn and lost, the median, p90
and max of waitMs / serverMs / drawMs, the share parked, the offers distribution, the share of full results, the lost
reasons and how often other Auction House requests were sent while a search waited (othersSent).

Usage (from the repo root; Python 3.12 standard library only):

    python -I scripts/log-timing-report.py "<WoW>/WTF/Account/<account>/SavedVariables/Agio.lua"

or through mise, which takes the same path:

    mise run timing-report -- "<WoW>/WTF/Account/<account>/SavedVariables/Agio.lua"

Exit codes: 0 report printed, 2 usage error, unreadable file or no AgioLogDB in the file.
"""

from __future__ import annotations

import math
import re
import statistics
import sys
from collections import Counter
from pathlib import Path

DRAWN_EVENT = "search.timing"
LOST_EVENT = "search.timing.lost"

# Tokens of the Lua table syntax that WoW writes into SavedVariables files.
TOKEN_RE = re.compile(
    r'(?P<ws>\s+|--[^\n]*)'
    r'|(?P<str>"(?:\\.|[^"\\])*")'
    r'|(?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)'
    r'|(?P<name>[A-Za-z_][A-Za-z0-9_]*)'
    r'|(?P<punc>[{}\[\]=,;])'
)
ESCAPE_RE = re.compile(r"\\(\d{1,3}|.)", re.DOTALL)
SIMPLE_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}


def unescape(body: str) -> str:
    def repl(match: re.Match[str]) -> str:
        code = match.group(1)
        if code.isdigit():
            return chr(int(code))
        return SIMPLE_ESCAPES.get(code, code)

    return ESCAPE_RE.sub(repl, body)


def tokenize(text: str) -> list[tuple[str, str]]:
    tokens: list[tuple[str, str]] = []
    pos = 0
    while pos < len(text):
        match = TOKEN_RE.match(text, pos)
        if match is None:
            raise ValueError(f"unexpected character {text[pos]!r} at offset {pos}")
        pos = match.end()
        kind = match.lastgroup
        if kind == "ws":
            continue
        tokens.append((kind, match.group(kind)))
    return tokens


class LuaTableParser:
    """Parses `Name = value` assignments whose values are Lua table constructors, strings, numbers and booleans."""

    def __init__(self, tokens: list[tuple[str, str]]) -> None:
        self.tokens = tokens
        self.pos = 0

    def peek(self) -> tuple[str, str] | None:
        return self.tokens[self.pos] if self.pos < len(self.tokens) else None

    def take(self) -> tuple[str, str]:
        token = self.peek()
        if token is None:
            raise ValueError("unexpected end of the SavedVariables file")
        self.pos += 1
        return token

    def expect(self, text: str) -> None:
        kind, value = self.take()
        if value != text or kind != "punc":
            raise ValueError(f"expected {text!r}, found {value!r}")

    def assignments(self) -> dict[str, object]:
        out: dict[str, object] = {}
        while self.peek() is not None:
            kind, name = self.take()
            if kind != "name":
                raise ValueError(f"expected a global name, found {name!r}")
            self.expect("=")
            out[name] = self.value()
        return out

    def value(self) -> object:
        kind, text = self.take()
        if kind == "punc" and text == "{":
            return self.table()
        if kind == "str":
            return unescape(text[1:-1])
        if kind == "num":
            return float(text) if ("." in text or "e" in text.lower()) else int(text)
        if kind == "name" and text in ("true", "false"):
            return text == "true"
        if kind == "name" and text == "nil":
            return None
        raise ValueError(f"unexpected value token {text!r}")

    def table(self) -> dict[object, object]:
        out: dict[object, object] = {}
        index = 1
        while True:
            token = self.peek()
            if token is None:
                raise ValueError("unterminated table")
            if token == ("punc", "}"):
                self.take()
                return out
            if token == ("punc", "["):
                self.take()
                key = self.value()
                self.expect("]")
                self.expect("=")
                out[key] = self.value()
            elif token[0] == "name" and self.tokens[self.pos + 1 : self.pos + 2] == [("punc", "=")]:
                self.take()
                self.expect("=")
                out[token[1]] = self.value()
            else:
                out[index] = self.value()
                index += 1
            if self.peek() in (("punc", ","), ("punc", ";")):
                self.take()


def load_saved_variables(path: Path) -> dict[str, object]:
    text = path.read_text(encoding="utf-8", errors="replace")
    return LuaTableParser(tokenize(text)).assignments()


def log_entries(saved: dict[str, object]) -> list[dict[str, object]]:
    db = saved.get("AgioLogDB")
    if not isinstance(db, dict):
        raise ValueError("no AgioLogDB in the file (the log is written only once the addon has run)")
    def as_list(table: object) -> list[dict[str, object]]:
        if not isinstance(table, dict):
            return []
        return [table[key] for key in sorted(k for k in table if isinstance(k, int)) if isinstance(table[key], dict)]

    # Schema 2: one list of entries per day, oldest day first. Schema 1: one capped list.
    days = db.get("days")
    if isinstance(days, dict):
        out: list[dict[str, object]] = []
        for day in as_list(days):
            out.extend(as_list(day.get("entries")))
        return out
    return as_list(db.get("entries"))


def numbers(records: list[dict[str, object]], field: str) -> list[float]:
    return [float(r[field]) for r in records if isinstance(r.get(field), (int, float)) and not isinstance(r.get(field), bool)]


def percentile(values: list[float], pct: float) -> float:
    ordered = sorted(values)
    rank = max(1, math.ceil(pct / 100 * len(ordered)))
    return ordered[rank - 1]


def describe(label: str, values: list[float], unit: str = "ms") -> str:
    if not values:
        return f"  {label:<10} no values"
    return (f"  {label:<10} median {statistics.median(values):>9.0f} {unit}   "
            f"p90 {percentile(values, 90):>9.0f} {unit}   max {max(values):>9.0f} {unit}   (n={len(values)})")


def share(part: int, whole: int) -> str:
    return f"{part} of {whole} ({100 * part / whole:.1f} %)" if whole else "0 of 0"


def report(entries: list[dict[str, object]]) -> str:
    drawn = [e["data"] for e in entries if e.get("event") == DRAWN_EVENT and isinstance(e.get("data"), dict)]
    lost = [e["data"] for e in entries if e.get("event") == LOST_EVENT and isinstance(e.get("data"), dict)]
    lines: list[str] = []
    lines.append("Buy tab search timing")
    lines.append(f"  drawn (search.timing)        {len(drawn)}")
    lines.append(f"  lost (search.timing.lost)    {len(lost)}")
    if not drawn and not lost:
        lines.append("  no timing entries: select items in the Buy tab, press R, then copy the SavedVariables file")
        return "\n".join(lines)

    lines.append("")
    lines.append("Time per search (drawn searches)")
    lines.append(describe("waitMs", numbers(drawn, "waitMs")))
    lines.append(describe("serverMs", numbers(drawn, "serverMs")))
    lines.append(describe("drawMs", numbers(drawn, "drawMs")))
    lines.append(f"  parked            {share(sum(1 for d in drawn if d.get('parked') is True), len(drawn))}")
    parks = Counter(str(d.get("reason")) for d in drawn if d.get("parked") is True)
    if parks:
        lines.append("  park reasons      " + ", ".join(f"{k} {v}" for k, v in parks.most_common()))

    lines.append("")
    lines.append("Offers and completeness (drawn searches)")
    offers = numbers(drawn, "offers")
    lines.append(describe("offers", offers, unit="offers"))
    if offers:
        lines.append(f"  no offers         {share(sum(1 for o in offers if o == 0), len(offers))}")
    known_full = [d for d in drawn if isinstance(d.get("full"), bool)]
    lines.append(f"  full              {share(sum(1 for d in known_full if d['full']), len(known_full))}"
                 f"   (unknown to the client: {len(drawn) - len(known_full)})")
    lines.append(f"  commodity         {share(sum(1 for d in drawn if d.get('commodity') is True), len(drawn))}")
    triggers = Counter(str(d.get("trigger")) for d in drawn)
    lines.append("  triggers          " + ", ".join(f"{k} {v}" for k, v in triggers.most_common()))

    lines.append("")
    lines.append("Lost searches")
    if lost:
        reasons = Counter(str(d.get("reason")) for d in lost)
        for reason, count in reasons.most_common():
            lines.append(f"  {reason:<18} {count}")
        lines.append(describe("ageMs", numbers(lost, "ageMs")))
    else:
        lines.append("  none")

    lines.append("")
    lines.append("Other requests sent while a search waited (othersSent)")
    every = drawn + lost
    with_others = [d for d in every if isinstance(d.get("othersSent"), dict) and d["othersSent"]]
    lines.append(f"  searches with any  {share(len(with_others), len(every))}")
    kinds: Counter[str] = Counter()
    for d in every:
        sent = d.get("othersSent")
        if isinstance(sent, dict):
            kinds.update({str(v) for v in sent.values()})
    if kinds:
        for kind, count in kinds.most_common():
            lines.append(f"  {kind:<18} in {count} of {len(every)} searches")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: python -I scripts/log-timing-report.py <path to SavedVariables/Agio.lua>", file=sys.stderr)
        return 2
    path = Path(argv[1])
    if not path.is_file():
        print(f"error: not a file: {path}", file=sys.stderr)
        return 2
    try:
        entries = log_entries(load_saved_variables(path))
    except ValueError as exc:
        print(f"error: {path}: {exc}", file=sys.stderr)
        return 2
    print(report(entries))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
