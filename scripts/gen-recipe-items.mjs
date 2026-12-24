#!/usr/bin/env node
// Generates Agio_Professions/Data/RecipeItems.lua: spellID of a profession recipe -> the item (or items) that teaches it,
// only for items that can be traded. Node, no dependency.
//
// Source: the public CSV tables of the game build (wago.tools exports), never another addon. The join is
//   Item (ClassID 9 = recipe) -> ItemXItemEffect -> ItemEffect (TriggerType 6 = learn the spell) -> SpellID,
// and the spell is kept when its SkillLineAbility row names a profession skill line. The bonding of each item is read from
// ItemSparse (Bonding: 0 none, 2 bind on equip, 3 bind on use are tradeable; 1 bind on pickup, 4 quest and the account
// or Warband bindings 7-9 are not; unused values 5-6 are not). The tables of an older build (--era) are the fallback for
// the SkillLineAbility rows of old spells and for the ItemSparse rows the build lacks.
//
// Usage (from the repository root):
//   node scripts/gen-recipe-items.mjs --build <dir> --version <build> [--sparse <dir>] [--era <dir>] [--out <file>]
//   --build    folder with Item.csv, ItemEffect.csv, ItemXItemEffect.csv and SkillLineAbility.csv (required)
//   --version  the game build the tables come from, written in the header (required), e.g. 1.60.2.71567
//   --sparse   folder with ItemSparse.csv (default: the --build folder)
//   --era      folder of the older build: SkillLineAbility.csv and ItemSparse.csv as fallbacks (optional)
//   --out      the Lua file (default: addons/Agio_Professions/Data/RecipeItems.lua)

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const RECIPE_ITEM_CLASS = 9;
const TRIGGER_LEARN_SPELL = 6;
// The profession skill lines: a spell of one of them is a profession recipe.
const PROFESSION_SKILL_LINES = new Set([
  129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393, 755, 773,
]);
// ItemSparse Bonding values (Enum.ItemBind) that can be traded.
const TRADEABLE_BONDING = new Set([0, 2, 3]);

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 2) {
    const key = argv[i];
    if (!key.startsWith("--") || argv[i + 1] === undefined) {
      throw new Error(`bad argument "${key}": use --name value`);
    }
    args[key.slice(2)] = argv[i + 1];
  }
  for (const required of ["build", "version"]) {
    if (!args[required]) {
      throw new Error(`missing --${required}`);
    }
  }
  return args;
}

// One CSV table as rows keyed by the header names. Quoted fields may hold commas.
function readTable(dir, name, required) {
  const path = join(dir, `${name}.csv`);
  if (!existsSync(path)) {
    if (required) {
      throw new Error(`${path} is missing`);
    }
    return null;
  }
  const lines = readFileSync(path, "utf8").split(/\r?\n/);
  const header = splitCsv(lines[0]);
  const rows = [];
  for (let i = 1; i < lines.length; i++) {
    if (lines[i] === "") {
      continue;
    }
    const cells = splitCsv(lines[i]);
    const row = {};
    for (let c = 0; c < header.length; c++) {
      row[header[c]] = cells[c];
    }
    rows.push(row);
  }
  return rows;
}

function splitCsv(line) {
  const out = [];
  let cur = "";
  let quoted = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (quoted) {
      if (ch === '"' && line[i + 1] === '"') {
        cur += '"';
        i++;
      } else if (ch === '"') {
        quoted = false;
      } else {
        cur += ch;
      }
    } else if (ch === '"') {
      quoted = true;
    } else if (ch === ",") {
      out.push(cur);
      cur = "";
    } else {
      cur += ch;
    }
  }
  out.push(cur);
  return out;
}

// A number cell, or null when the cell is empty or not a number (Number("") is 0, so the empty cell is checked first).
function num(value) {
  if (value === undefined || String(value).trim() === "") {
    return null;
  }
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const here = dirname(fileURLToPath(import.meta.url));
  const out = resolve(
    args.out || join(here, "..", "Agio_Professions", "Data", "RecipeItems.lua"),
  );
  const build = resolve(args.build);
  const sparseDir = resolve(args.sparse || args.build);
  const eraDir = args.era ? resolve(args.era) : null;

  // Spell -> skill lines (the build first, the older build for the spells it does not list).
  const skillLinesOf = new Map();
  const addSkillLines = (rows) => {
    for (const r of rows) {
      const spell = num(r.Spell);
      const line = num(r.SkillLine);
      if (spell === null || line === null) {
        continue;
      }
      if (!skillLinesOf.has(spell)) {
        skillLinesOf.set(spell, new Set());
      }
      skillLinesOf.get(spell).add(line);
    }
  };
  addSkillLines(readTable(build, "SkillLineAbility", true));
  const eraSkillRows = eraDir
    ? readTable(eraDir, "SkillLineAbility", false)
    : null;
  let eraSkillSpells = 0;
  if (eraSkillRows) {
    const before = skillLinesOf.size;
    addSkillLines(eraSkillRows.filter((r) => !skillLinesOf.has(num(r.Spell))));
    eraSkillSpells = skillLinesOf.size - before;
  }
  const isProfessionSpell = (spell) => {
    const lines = skillLinesOf.get(spell);
    return (
      lines !== undefined &&
      [...lines].some((line) => PROFESSION_SKILL_LINES.has(line))
    );
  };

  // Item -> bonding (the build's ItemSparse, then the older build's for the ids it lacks).
  const bonding = new Map();
  const addBonding = (rows) => {
    for (const r of rows) {
      const id = num(r.ID);
      const value = num(r.Bonding);
      if (id !== null && value !== null && !bonding.has(id)) {
        bonding.set(id, value);
      }
    }
  };
  addBonding(readTable(sparseDir, "ItemSparse", true));
  const eraSparse = eraDir ? readTable(eraDir, "ItemSparse", false) : null;
  if (eraSparse) {
    addBonding(eraSparse);
  }

  // The recipe items (ClassID 9) and their learn effects.
  const recipeItems = new Set();
  for (const r of readTable(build, "Item", true)) {
    if (num(r.ClassID) === RECIPE_ITEM_CLASS) {
      recipeItems.add(num(r.ID));
    }
  }
  const effects = new Map();
  for (const r of readTable(build, "ItemEffect", true)) {
    effects.set(num(r.ID), {
      trigger: num(r.TriggerType),
      spell: num(r.SpellID),
    });
  }
  const itemsOfSpell = new Map();
  for (const r of readTable(build, "ItemXItemEffect", true)) {
    const item = num(r.ItemID);
    if (!recipeItems.has(item)) {
      continue;
    }
    const effect = effects.get(num(r.ItemEffectID));
    if (
      !effect ||
      effect.trigger !== TRIGGER_LEARN_SPELL ||
      effect.spell === null
    ) {
      continue;
    }
    if (!itemsOfSpell.has(effect.spell)) {
      itemsOfSpell.set(effect.spell, new Set());
    }
    itemsOfSpell.get(effect.spell).add(item);
  }

  // Keep the tradeable items of each profession spell; count what is left out and why.
  let unknownBonding = 0;
  let notTradeable = 0;
  let spellsNoTradeable = 0;
  let notProfession = 0;
  const table = new Map();
  for (const [spell, items] of itemsOfSpell) {
    if (!isProfessionSpell(spell)) {
      notProfession++;
      continue;
    }
    const tradeable = [];
    for (const item of items) {
      const value = bonding.get(item);
      if (value === undefined) {
        unknownBonding++;
      } else if (TRADEABLE_BONDING.has(value)) {
        tradeable.push(item);
      } else {
        notTradeable++;
      }
    }
    if (tradeable.length === 0) {
      spellsNoTradeable++;
    } else {
      table.set(
        spell,
        tradeable.sort((a, b) => a - b),
      );
    }
  }

  const spells = [...table.keys()].sort((a, b) => a - b);
  const multi = spells.filter((s) => table.get(s).length > 1).length;
  const entries = spells.map((s) => {
    const ids = table.get(s);
    return `[${s}]=${ids.length === 1 ? ids[0] : `{${ids.join(",")}}`}`;
  });
  const lines = [];
  for (let i = 0; i < entries.length; i += 8) {
    lines.push(`\t${entries.slice(i, i + 8).join(",")},`);
  }

  const text = [
    "-- Generated by scripts/gen-recipe-items.mjs. Do not edit by hand: regenerate it.",
    "-- Source: the public CSV tables of the game build " +
      args.version +
      " (Item, ItemEffect, ItemXItemEffect,",
    "-- SkillLineAbility, ItemSparse), with the older build's tables as fallbacks. Recipe items join by the learn effect",
    "-- (TriggerType 6) to the spell; only tradeable items are kept (Bonding 0, 2 or 3).",
    `-- Build: ${args.version}. Spells: ${spells.length}. Spells with more than one item: ${multi}.`,
    `-- Left out: ${unknownBonding} recipe-item links with unknown bonding, ${notTradeable} links that cannot be traded, ${spellsNoTradeable} spells`,
    "-- with no tradeable item.",
    "-- Regenerate: node scripts/gen-recipe-items.mjs --build <tables folder> --version " +
      args.version +
      " [--sparse <ItemSparse folder>] [--era <older build folder>]",
    "local Agio = _G.Agio or {}",
    "_G.Agio = Agio",
    "Agio.RecipeItems = Agio.RecipeItems or {}",
    "",
    "-- spellID -> the item that teaches it (one id), or a list of ids when several tradeable items teach it.",
    "-- The cheapest known one is priced and searched; the rest are only kept.",
    "Agio.RecipeItems.BY_SPELL = {",
    ...lines,
    "}",
    "",
    "return Agio.RecipeItems",
    "",
  ].join("\n");
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, text, "utf8");

  const summary = {
    out,
    bytes: Buffer.byteLength(text, "utf8"),
    spells: spells.length,
    multiItemSpells: multi,
    unknownBondingItems: unknownBonding,
    notTradeableItems: notTradeable,
    spellsWithoutTradeableItem: spellsNoTradeable,
    notProfessionSpells: notProfession,
    eraSkillLineSpellsAdded: eraSkillSpells,
  };
  console.log(JSON.stringify(summary, null, 2));
}

try {
  main();
} catch (err) {
  console.error(`gen-recipe-items: ${err.message}`);
  process.exit(1);
}
