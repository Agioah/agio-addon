// Writes locales/<lang>.json from the answer of a translator. The list file is a JSON array of { i, en, es, keys } numbered i
// (the numbers the answer uses, from list.mjs). The answer file has one line per item: "number|translation", where a line break
// of the translation is written \n. With --keywords the list is the search keywords (keywords.json) and the answer is their
// words: they are merged into the file of a language that already has its texts (the texts already there are kept).
// An item of the list whose pair (English and Spanish text) is no longer in the addon is dropped with a printed line; so is a
// key of the file that is neither a text nor a keyword of the addon. Nothing is written when a number is missing or given twice
// with other texts, or when a translation has a failure (see check.mjs), or when a keyword is already translated with other
// words: all of them are printed. --allow-problems writes anyway. --current <file> reads the texts of the addon from a JSON
// file { "texts": [...], "keywords": [...] } instead of the addon (the tests use it).
// Usage: node scripts/texts/import.mjs <lang> <answer file> <list file> [--keywords] [--out folder] [--allow-problems] [--current file]
// Exit codes: 0 written, 1 problems (nothing written unless --allow-problems), 2 wrong arguments.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  LANGS,
  LOCALES_DIR,
  checkLanguage,
  collect,
  mergeValues,
  pairOf,
  readTranslations,
  valuesOf,
  wantedOf,
  writeTranslations,
} from "./texts.mjs";

const USAGE =
  "usage: node scripts/texts/import.mjs <lang> <answer file> <list file> [--keywords] [--out folder] [--allow-problems] [--current file]";

function fail(message, code = 2) {
  console.error(message);
  if (code === 2) console.error(USAGE);
  process.exit(code);
}

const args = process.argv.slice(2);
let out = null;
let currentPath = null;
let allowProblems = false;
let keywords = false;
const positional = [];
for (let k = 0; k < args.length; k++) {
  if (args[k] === "--out") {
    out = args[++k];
    if (!out) fail("--out needs a folder");
  } else if (args[k] === "--current") {
    currentPath = args[++k];
    if (!currentPath) fail("--current needs a file");
  } else if (args[k] === "--allow-problems") allowProblems = true;
  else if (args[k] === "--keywords") keywords = true;
  else if (args[k].startsWith("--")) fail(`unknown option ${args[k]}`);
  else positional.push(args[k]);
}
if (positional.length !== 3)
  fail(
    "three arguments are needed: the language, the answer file and the list file",
  );
const [lang, answerPath, listPath] = positional;
if (!LANGS.includes(lang))
  fail(`${lang} is not a translated language (${LANGS.join(", ")})`);
const folder = resolve(out ?? LOCALES_DIR);

let list;
try {
  list = JSON.parse(readFileSync(resolve(listPath), "utf8"));
} catch (error) {
  fail(`the list file cannot be read as JSON (${error.message})`);
}
if (!Array.isArray(list)) fail("the list file is not a JSON array");
const seen = new Set();
for (const item of list) {
  if (
    typeof item?.i !== "number" ||
    typeof item?.en !== "string" ||
    typeof item?.es !== "string"
  )
    fail(
      `a list item has no number i, no English text or no Spanish text: ${JSON.stringify(item).slice(0, 90)}`,
    );
  if (seen.has(item.i)) fail(`the list has the number ${item.i} twice`);
  seen.add(item.i);
}

// The texts and keywords of the addon now (or of --current).
let current;
try {
  current = currentPath
    ? JSON.parse(readFileSync(resolve(currentPath), "utf8"))
    : collect();
} catch (error) {
  fail(`the addon's texts cannot be read (${error.message})`);
}
const live = new Set((keywords ? current.keywords : current.texts).map(pairOf));
const liveKeywordEns = new Set(current.keywords.map((item) => item.en));

// The items to answer: the list's items that the addon still has. The others are dropped, with a line each.
const kept = list.filter((item) => {
  if (live.has(pairOf(item))) return true;
  console.log(
    `dropped number ${item.i}, no longer in the addon: ${JSON.stringify(item.en)} / ${JSON.stringify(item.es)}`,
  );
  return false;
});

const problems = [];

// The answer: "number|translation" per line; a number given twice must have the same text. An answer for a dropped number is
// accepted and ignored.
const answers = new Map();
let answerText;
try {
  answerText = readFileSync(resolve(answerPath), "utf8");
} catch (error) {
  fail(`the answer file cannot be read (${error.message})`);
}
answerText
  .replace(/^\uFEFF/, "")
  .split(/\r?\n/)
  .forEach((line, at) => {
    if (!line.trim()) return;
    const bar = line.indexOf("|");
    const number = bar < 0 ? "" : line.slice(0, bar).trim();
    if (!/^\d+$/.test(number)) {
      problems.push(
        `answer line ${at + 1}: not "number|translation": ${line.slice(0, 90)}`,
      );
      return;
    }
    const n = Number(number);
    // A line break of the text is written as \n (a backslash and an n): an answer is one line per text.
    const text = line
      .slice(bar + 1)
      .trim()
      .replace(/\\n/g, "\n");
    if (!seen.has(n)) {
      problems.push(
        `answer line ${at + 1}: the number ${n} is not in the list`,
      );
      return;
    }
    if (answers.has(n)) {
      if (answers.get(n) !== text)
        problems.push(
          `number ${n} is given twice with other texts: "${answers.get(n)}" and "${text}"`,
        );
      return;
    }
    answers.set(n, text);
  });

// The answered items: the English spaces kept at the start and end of the translation, as the game shows them.
const answered = [];
for (const item of kept) {
  const translation = answers.get(item.i);
  if (translation === undefined) {
    problems.push(
      `number ${item.i} is missing in the answer: ${JSON.stringify(item.en).slice(0, 90)}`,
    );
    continue;
  }
  if (translation === "") {
    problems.push(
      `number ${item.i} has an empty translation: ${JSON.stringify(item.en).slice(0, 90)}`,
    );
    continue;
  }
  const lead = item.en.match(/^\s*/)[0];
  const trail = item.en.match(/\s*$/)[0];
  answered.push({
    en: item.en,
    es: item.es,
    tr: `${lead}${translation}${trail}`,
  });
}

// Several Spanish texts of one English text take their own translations (valuesOf); the check is the same as check.mjs.
const values = valuesOf(answered);
const wanted = wantedOf(kept);
problems.push(...checkLanguage(lang, values, wanted).failures);

// The file: the texts of the answer, and the keywords kept (the keywords of the addon); any other key is dropped with a line.
let existing = null;
try {
  existing = readTranslations(lang, folder);
} catch (error) {
  fail(`locales/${lang}.json is not valid JSON (${error.message})`);
}
if (keywords && existing === null)
  fail(`${lang} has no texts yet: import the texts first, then the keywords`);

let written;
if (keywords) {
  const merged = mergeValues(existing, values);
  problems.push(
    ...merged.conflicts.map(
      (en) =>
        `keyword already translated with other words: ${JSON.stringify(en).slice(0, 90)}`,
    ),
  );
  written = merged.merged;
} else {
  written = {};
  for (const en of Object.keys(existing ?? {})) {
    if (wanted.has(en)) continue;
    if (liveKeywordEns.has(en)) {
      written[en] = existing[en];
    } else {
      console.log(
        `dropped from ${lang}.json, no longer in the addon: ${JSON.stringify(en)}`,
      );
    }
  }
  Object.assign(written, values);
}

for (const problem of problems) console.error(problem);
if (problems.length && !allowProblems) {
  console.error(
    `import: ${problems.length} problem(s), nothing written. Fix the answer or pass --allow-problems.`,
  );
  process.exit(1);
}

writeTranslations(lang, written, folder);
console.log(
  `import: ${answered.length} ${keywords ? "keywords" : "texts"} merged into ${Object.keys(written).length} entries of ` +
    `${resolve(folder, `${lang}.json`)}` +
    (problems.length
      ? ` (${problems.length} problem(s), written with --allow-problems)`
      : ""),
);
