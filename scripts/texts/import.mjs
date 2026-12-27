// Writes locales/<lang>.json from the answer of a translator. The list file is the output of collect (a JSON array of
// { i, en, es, keys }, the texts to translate, numbered i). The answer file has one line per text: "number|translation",
// where a line break of the translation is written \n.
// Nothing is written when a number is missing or given twice with other texts, or when a translation has a problem
// (check rules, see texts.mjs): all of them are printed. --allow-problems writes anyway.
// Usage: node scripts/texts/import.mjs <lang> <answer file> <list file> [--out folder] [--allow-problems]
// Exit codes: 0 written, 1 problems (nothing written unless --allow-problems), 2 wrong arguments.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  LANGS,
  LOCALES_DIR,
  englishOf,
  problemsOf,
  writeTranslations,
} from "./texts.mjs";

const USAGE =
  "usage: node scripts/texts/import.mjs <lang> <answer file> <list file> [--out folder] [--allow-problems]";

function fail(message, code = 2) {
  console.error(message);
  if (code === 2) console.error(USAGE);
  process.exit(code);
}

const args = process.argv.slice(2);
let out = null;
let allowProblems = false;
const positional = [];
for (let k = 0; k < args.length; k++) {
  if (args[k] === "--out") {
    out = args[++k];
    if (!out) fail("--out needs a folder");
  } else if (args[k] === "--allow-problems") allowProblems = true;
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
const problems = [];
const seen = new Set();
for (const item of list) {
  if (typeof item?.i !== "number" || typeof item?.en !== "string")
    fail(
      `a list item has no number i or no English text: ${JSON.stringify(item).slice(0, 90)}`,
    );
  if (seen.has(item.i)) fail(`the list has the number ${item.i} twice`);
  seen.add(item.i);
}

// The answer: "number|translation" per line; a number given twice must have the same text.
const answers = new Map();
let answerText;
try {
  answerText = readFileSync(resolve(answerPath), "utf8");
} catch (error) {
  fail(`the answer file cannot be read (${error.message})`);
}
const lines = answerText.replace(/^\uFEFF/, "").split(/\r?\n/);
lines.forEach((line, at) => {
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
    problems.push(`answer line ${at + 1}: the number ${n} is not in the list`);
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

// The file: the English text as the key, the translation with the English spaces at its start and end.
const texts = {};
for (const item of list) {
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
  const value = `${lead}${translation}${trail}`;
  if (Object.hasOwn(texts, item.en)) {
    if (texts[item.en] !== value)
      problems.push(
        `the English text of number ${item.i} is in the list twice with other translations`,
      );
    continue;
  }
  texts[item.en] = value;
}

problems.push(...problemsOf(lang, texts, englishOf(list)));

for (const problem of problems) console.error(problem);
if (problems.length && !allowProblems) {
  console.error(
    `import: ${problems.length} problem(s), nothing written. Fix the answer or pass --allow-problems.`,
  );
  process.exit(1);
}

writeTranslations(lang, texts, folder);
console.log(
  `import: ${Object.keys(texts).length} texts written to ${resolve(folder, `${lang}.json`)}` +
    (problems.length
      ? ` (${problems.length} problem(s), written with --allow-problems)`
      : ""),
);
