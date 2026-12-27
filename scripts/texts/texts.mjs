// The translations of Agio, shared by check.mjs, import.mjs, build.mjs and list.mjs.
// Source of truth: locales/<lang>.json, one file per translated language. It is an object: the key is the English text,
// the value is its translation, or, when the same English text has several Spanish texts that take different translations,
// an object { "<Spanish text>": "<translation>" } (the first one is the fallback of the others).
// Generated from it: addons/Agio/Locales/<lang>.lua (one Lua file per language, built by build.mjs, never edited by hand).
// The texts are the English texts of the sources and the search keywords, collected by collect.lua (the registry of the
// modules and their literal es/en tables). Each text is a pair (en, es): the Spanish text is what tells the entries apart.
// Exports: LANGS, OFFER_MIN, collect(), wantedOf(), problemsOfText(), checkLanguage(), luaFileOf(), readTranslations(),
// writeTranslations(), valuesOf(), mergeValues().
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

// A language is offered when at least this share of its texts (pairs en, es) has a translation.
export const OFFER_MIN = 0.95;

/**
 * The English texts to translate, from the sources: { texts, keywords }, each a list of { i, en, es, keys } numbered from 1
 * (the same numbers the translators answer with). Runs collect.lua in the addon folder. Throws when it fails.
 */
// The names of the languages in their own language (cfg_lang_es ... cfg_lang_zhTW): the same in every language, so they are
// never translated and never counted (a text of the list that only these keys use is left out).
const LANGUAGE_NAME_KEY = /\.cfg_lang_(es|en|de|fr|it|pt|ru|ko|zhCN|zhTW)$/;

/** The texts without the names of the languages (see LANGUAGE_NAME_KEY). */
export function withoutLanguageNames(texts) {
  return texts.filter((item) => {
    const real = item.keys.filter((key) => !/\.lua:\d+$/.test(key));
    return !(
      real.length > 0 && real.every((key) => LANGUAGE_NAME_KEY.test(key))
    );
  });
}

/** The pair of an item of a list (its English and Spanish text): the key of the sets of pairs. */
export const pairOf = (item) => `${item.en}\u0000${item.es}`;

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
    return {
      texts: withoutLanguageNames(JSON.parse(readFileSync(texts, "utf8"))),
      keywords: JSON.parse(readFileSync(keywords, "utf8")),
    };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/**
 * The texts to check, from lists ([{ en, es }]): a Map English text -> Set of its Spanish texts. Every pair counts once.
 */
export function wantedOf(...lists) {
  const wanted = new Map();
  for (const list of lists)
    for (const item of list) {
      if (!wanted.has(item.en)) wanted.set(item.en, new Set());
      wanted.get(item.en).add(item.es);
    }
  return wanted;
}

// What must be the same in a translation as in the English text:
//  - the placeholders of the format strings (%s, %d, %1$s, %2$d), as a multiset (%% is a literal percent, not one);
//  - the number of % characters (so "150 % des Marktes" is not read as the placeholder "% d");
//  - the colour codes |cAARRGGBB and |r, the textures |T...|t and the hyperlinks |H...|h and |h;
//  - the line breaks.
const PLACEHOLDER = /%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[sdfxXi]/g;
const CODE = /\|c[0-9a-fA-F]{8}|\|r|\|T[^|]*\|t|\|H[^|]*\|h|\|h/g;

/** The sorted matches of a pattern in a text, without the literal %% first. */
const sortedMatches = (text, pattern) =>
  (text.replace(/%%/g, "").match(pattern) ?? []).sort();

/** The kinds that a translation must keep, as comparable values. */
function protectedOf(text) {
  return {
    placeholders: sortedMatches(text, PLACEHOLDER),
    percents: (text.match(/%/g) ?? []).length,
    codes: sortedMatches(text, CODE),
    breaks: (text.match(/\n/g) ?? []).length,
  };
}

/** The problems that stop a translation (wrong placeholders, percent signs, codes, breaks or spaces). [] when it is right. */
export function problemsOfText(en, text) {
  const problems = [];
  if (en === "Automatic" && /\(/.test(text))
    problems.push(
      "the Automatic translation is the short one: no bracketed part",
    );
  const want = protectedOf(en);
  const got = protectedOf(text);
  if (want.placeholders.join("\u0001") !== got.placeholders.join("\u0001"))
    problems.push(
      `placeholders differ: expected ${want.placeholders.join(" ") || "none"}, found ${got.placeholders.join(" ") || "none"}`,
    );
  if (want.percents !== got.percents)
    problems.push(
      `percent signs differ: expected ${want.percents}, found ${got.percents}`,
    );
  if (want.codes.join("\u0001") !== got.codes.join("\u0001"))
    problems.push(
      `colour or texture codes differ: expected ${want.codes.join(" ") || "none"}, found ${got.codes.join(" ") || "none"}`,
    );
  if (want.breaks !== got.breaks)
    problems.push(
      `line breaks differ: expected ${want.breaks}, found ${got.breaks}`,
    );
  if (text.match(/^\s*/)[0] !== en.match(/^\s*/)[0])
    problems.push("the spaces at the start differ");
  if (text.match(/\s*$/)[0] !== en.match(/\s*$/)[0])
    problems.push("the spaces at the end differ");
  return problems;
}

/**
 * The check of one language: its file's values against the wanted texts. Returns:
 *  - failures: the messages that fail the check (empty or wrong text, wrong format, an entry that is not a text of the sources);
 *  - missing: the messages of the texts with no translation (a warning: the game shows the English);
 *  - coverage: the share of the wanted pairs (en, es) that have a translation, from 0 to 1.
 */
export function checkLanguage(lang, values, wanted) {
  const failures = [];
  const missing = [];
  const bad = (en, what) =>
    failures.push(`${lang}: ${JSON.stringify(en).slice(0, 90)}: ${what}`);
  let total = 0;
  let present = 0;

  if (typeof values !== "object" || values === null || Array.isArray(values)) {
    failures.push(
      `${lang}: the file is not a JSON object of English -> translation`,
    );
    return { failures, missing, coverage: 0 };
  }
  for (const key of Object.keys(values))
    if (!wanted.has(key))
      failures.push(
        `${lang}: extra key ${JSON.stringify(key).slice(0, 90)}, not a text of the sources`,
      );

  for (const [en, spanishTexts] of wanted) {
    total += spanishTexts.size;
    const value = Object.hasOwn(values, en) ? values[en] : undefined;
    if (value === undefined) {
      for (const es of spanishTexts)
        missing.push(
          `${lang}: ${JSON.stringify(en).slice(0, 90)}: no translation`,
        );
      continue;
    }
    if (typeof value === "string") {
      if (value.trim() === "") {
        bad(en, "empty");
        continue;
      }
      problemsOfText(en, value).forEach((p) => bad(en, p));
      present += spanishTexts.size;
      continue;
    }
    if (typeof value !== "object" || value === null || Array.isArray(value)) {
      bad(
        en,
        "the translation is neither a text nor an object of Spanish -> translation",
      );
      continue;
    }
    for (const es of Object.keys(value))
      if (!spanishTexts.has(es))
        bad(en, `unknown Spanish text ${JSON.stringify(es).slice(0, 60)}`);
    for (const es of spanishTexts) {
      if (!Object.hasOwn(value, es)) {
        missing.push(
          `${lang}: ${JSON.stringify(en).slice(0, 90)}: no translation for ${JSON.stringify(es).slice(0, 60)}`,
        );
        continue;
      }
      const text = value[es];
      if (typeof text !== "string" || text.trim() === "") {
        bad(en, `empty translation for ${JSON.stringify(es).slice(0, 60)}`);
        continue;
      }
      problemsOfText(en, text).forEach((p) => bad(en, p));
      present += 1;
    }
  }
  return { failures, missing, coverage: total === 0 ? 1 : present / total };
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
 * The Lua file of a language. With values (a checked translation that is offered) it registers the language as complete,
 * with its table built on demand; without them it registers the language as not complete, so it is not a choice.
 * A value that is an object becomes a table: its first translation at [1] (the fallback), each by its Spanish text.
 */
export function luaFileOf(lang, values) {
  const head = [
    `-- Generated from locales/${lang}.json by scripts/texts/build.mjs. Do not edit: change the JSON, then run \`mise run texts:build\`.`,
    "local Agio = _G.Agio or {}",
    "_G.Agio = Agio",
    "",
  ];
  if (!values) {
    return [
      ...head,
      `Agio.Strings.DefineLocale(${luaString(lang)}, false)`,
      "",
    ].join("\n");
  }
  const rows = Object.keys(values)
    .sort()
    .map((en) => {
      const value = values[en];
      if (typeof value === "string")
        return `\t\t[${luaString(en)}] = ${luaString(value)},`;
      const fields = Object.keys(value).map(
        (es) => `[${luaString(es)}] = ${luaString(value[es])}`,
      );
      const first = luaString(value[Object.keys(value)[0]]);
      return `\t\t[${luaString(en)}] = { ${[first, ...fields].join(", ")} },`;
    });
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
export function writeTranslations(lang, values, folder = LOCALES_DIR) {
  mkdirSync(folder, { recursive: true });
  const sorted = {};
  for (const en of Object.keys(values).sort()) sorted[en] = values[en];
  writeFileSync(
    join(folder, `${lang}.json`),
    `${JSON.stringify(sorted, null, 2)}\n`,
  );
}

/**
 * The values of a list of answered items ([{ en, es, tr }]): the translation of an English text when all its Spanish texts
 * take the same translation, else the object { Spanish text: translation } in the order of the list.
 */
export function valuesOf(answered) {
  const byEn = new Map();
  for (const item of answered) {
    if (!byEn.has(item.en)) byEn.set(item.en, []);
    byEn.get(item.en).push(item);
  }
  const values = {};
  for (const [en, items] of byEn) {
    const same = items.every((item) => item.tr === items[0].tr);
    values[en] = same
      ? items[0].tr
      : Object.fromEntries(items.map((item) => [item.es, item.tr]));
  }
  return values;
}

/**
 * Merges the values of a new answer into the values of a language already translated. An English text that is already
 * translated differently is a conflict: returned in conflicts, and not merged.
 */
export function mergeValues(existing, added) {
  const merged = { ...existing };
  const conflicts = [];
  for (const en of Object.keys(added)) {
    if (!Object.hasOwn(merged, en)) {
      merged[en] = added[en];
      continue;
    }
    if (JSON.stringify(merged[en]) !== JSON.stringify(added[en]))
      conflicts.push(en);
  }
  return { merged, conflicts };
}
