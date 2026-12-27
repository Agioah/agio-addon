// The translations of Agio, shared by check.mjs, import.mjs and build.mjs.
// Source of truth: locales/<lang>.json, one file per translated language, an object of English text -> translation.
// Generated from it: addons/Agio/Locales/<lang>.lua (one Lua file per language, built by build.mjs, never edited by hand).
// The English texts are read from the sources by collect.lua (the registry of the modules and their literal es/en tables).
// Exports: LANGS, collect(), problemsOf(), luaFileOf(), readTranslations(), writeTranslations().
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const ROOT = resolve(
  dirname(fileURLToPath(import.meta.url)),
  "..",
  "..",
);
export const LOCALES_DIR = join(ROOT, "locales");
export const LUA_DIR = join(ROOT, "addons", "Agio", "Locales");

// The languages Agio can be translated to, with the codes of Core/Strings.lua. English and Spanish are written in the sources.
export const LANGS = ["de", "fr", "it", "pt", "ru", "ko", "zhCN", "zhTW"];

/**
 * The English texts of the addon, with their Spanish texts and the keys where they are: [{ i, en, es, keys }].
 * Runs collect.lua in the addon folder (the Lua sandbox loads the modules). Throws when it fails.
 */
export function collect() {
  const dir = mkdtempSync(join(tmpdir(), "agio-texts-"));
  try {
    const texts = join(dir, "texts.json");
    const keywords = join(dir, "keywords.json");
    const run = spawnSync(
      "luajit",
      ["../scripts/texts/collect.lua", texts, keywords],
      {
        cwd: join(ROOT, "addons"),
        encoding: "utf8",
      },
    );
    if (run.error) throw new Error(`cannot run luajit: ${run.error.message}`);
    if (run.status !== 0)
      throw new Error(`collect.lua failed (${run.status}): ${run.stderr}`);
    return JSON.parse(readFileSync(texts, "utf8"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** The English texts of a list ([{ en }]) as a Set. */
export const englishOf = (list) => new Set(list.map((item) => item.en));

// What must be the same in a translation as in the English text (the multiset of each kind, in any order):
//  - the placeholders of the format strings (%s, %d, %1$s, %2$d; %% is a literal percent and is not one);
//  - the colour codes |cAARRGGBB and |r, the textures |T...|t and the hyperlinks |H...|h and |h;
//  - the line breaks.
const PLACEHOLDER = /%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?[sdfxXi]/g;
const CODE = /\|c[0-9a-fA-F]{8}|\|r|\|T[^|]*\|t|\|H[^|]*\|h|\|h/g;

/** The sorted list of an item of a text, for comparing two texts. */
const sortedMatches = (text, pattern) =>
  (text.replace(/%%/g, "").match(pattern) ?? []).sort();

/** The kinds that a translation must keep, as one comparable string per kind. */
function protectedOf(text) {
  return {
    placeholders: sortedMatches(text, PLACEHOLDER),
    codes: sortedMatches(text, CODE),
    breaks: (text.match(/\n/g) ?? []).length,
  };
}

/**
 * The problems of the translations of one language: the texts of the file (an object of English -> translation) against
 * the English texts (a Set). [] when they are right. Each problem is a message.
 */
export function problemsOf(lang, texts, wanted) {
  const problems = [];
  const bad = (en, what) =>
    problems.push(`${lang}: ${JSON.stringify(en).slice(0, 90)}: ${what}`);

  if (typeof texts !== "object" || texts === null || Array.isArray(texts)) {
    problems.push(
      `${lang}: the file is not a JSON object of English -> translation`,
    );
    return problems;
  }
  for (const key of Object.keys(texts))
    if (!wanted.has(key))
      problems.push(
        `${lang}: extra key ${JSON.stringify(key).slice(0, 90)}, not a text of the sources`,
      );

  for (const en of wanted) {
    if (!Object.hasOwn(texts, en)) {
      bad(en, "missing");
      continue;
    }
    const text = texts[en];
    if (typeof text !== "string" || text.trim() === "") {
      bad(en, "empty");
      continue;
    }
    const want = protectedOf(en);
    const got = protectedOf(text);
    if (want.placeholders.join("\u0001") !== got.placeholders.join("\u0001"))
      bad(
        en,
        `placeholders differ: expected ${want.placeholders.join(" ") || "none"}, found ${got.placeholders.join(" ") || "none"}`,
      );
    if (want.codes.join("\u0001") !== got.codes.join("\u0001"))
      bad(
        en,
        `colour or texture codes differ: expected ${want.codes.join(" ") || "none"}, found ${got.codes.join(" ") || "none"}`,
      );
    if (want.breaks !== got.breaks)
      bad(
        en,
        `line breaks differ: expected ${want.breaks}, found ${got.breaks}`,
      );
    if (text.match(/^\s*/)[0] !== en.match(/^\s*/)[0])
      bad(en, "the spaces at the start differ");
    if (text.match(/\s*$/)[0] !== en.match(/\s*$/)[0])
      bad(en, "the spaces at the end differ");
  }
  return problems;
}

/** A Lua string literal of a text: quotes, backslashes and control characters escaped; UTF-8 kept as it is. */
export function luaString(text) {
  const escaped = text.replace(/[\\"\n\r\t\0-\x1f]/g, (ch) => {
    switch (ch) {
      case "\\":
        return "\\\\";
      case '"':
        return '\\"';
      case "\n":
        return "\\n";
      case "\r":
        return "\\r";
      case "\t":
        return "\\t";
      default:
        return `\\${String(ch.charCodeAt(0)).padStart(3, "0")}`;
    }
  });
  return `"${escaped}"`;
}

/**
 * The Lua file of a language. With texts (a complete, checked translation) it registers the language as complete with its
 * table, built on demand; without them it registers the language as not complete, so it is kept out of the choices.
 */
export function luaFileOf(lang, texts) {
  const head = [
    `-- Generated from locales/${lang}.json by scripts/texts/build.mjs. Do not edit: change the JSON, then run \`mise run texts:build\`.`,
    "local Agio = _G.Agio or {}",
    "_G.Agio = Agio",
    "",
  ];
  if (!texts) {
    return [
      ...head,
      `Agio.Strings.DefineLocale(${luaString(lang)}, false)`,
      "",
    ].join("\n");
  }
  const rows = Object.keys(texts)
    .sort()
    .map((en) => `\t\t[${luaString(en)}] = ${luaString(texts[en])},`);
  return [
    ...head,
    `Agio.Strings.DefineLocale(${luaString(lang)}, true, function()`,
    "\treturn {",
    ...rows,
    "\t}",
    "end)",
    "",
  ].join("\n");
}

/** The translations of a language as written in locales/<lang>.json, or null when the file does not exist. Throws when broken. */
export function readTranslations(lang, folder = LOCALES_DIR) {
  const file = join(folder, `${lang}.json`);
  let raw;
  try {
    raw = readFileSync(file, "utf8");
  } catch {
    return null;
  }
  return JSON.parse(raw.replace(/^\uFEFF/, ""));
}

/** Writes locales/<lang>.json: the English texts sorted, prettier's layout (two spaces, a final line break). */
export function writeTranslations(lang, texts, folder = LOCALES_DIR) {
  mkdirSync(folder, { recursive: true });
  const sorted = {};
  for (const en of Object.keys(texts).sort()) sorted[en] = texts[en];
  writeFileSync(
    join(folder, `${lang}.json`),
    `${JSON.stringify(sorted, null, 2)}\n`,
  );
}
