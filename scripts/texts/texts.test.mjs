// Tests of the translation tools with a small fake language (xx) and a fake list of English texts. Run by `mise run test:scripts`.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { englishOf, luaFileOf, luaString, problemsOf } from "./texts.mjs";

const HERE = fileURLToPath(new URL(".", import.meta.url));
const IMPORT = join(HERE, "import.mjs");

const LIST = [
  { i: 1, en: "Open %s", es: "Abrir %s", keys: ["a"] },
  { i: 2, en: "Total: %d of %2$s", es: "Total", keys: ["b"] },
  { i: 3, en: "|cffDCA77FAgio|r ready", es: "Agio listo", keys: ["c"] },
  { i: 4, en: "Line one\nLine two", es: "Línea uno\nLínea dos", keys: ["d"] },
  { i: 5, en: "  Padded  ", es: "Relleno", keys: ["e"] },
  { i: 6, en: "100%% done", es: "100%% hecho", keys: ["f"] },
  { i: 7, en: 'Say "hi"', es: 'Di "hola"', keys: ["g"] },
];
const WANTED = englishOf(LIST);

// A complete, right translation of LIST.
const GOOD = {
  "Open %s": "Öffnen %s",
  "Total: %d of %2$s": "Gesamt: %d von %2$s",
  "|cffDCA77FAgio|r ready": "|cffDCA77FAgio|r bereit",
  "Line one\nLine two": "Zeile eins\nZeile zwei",
  "  Padded  ": "  Gefüllt  ",
  "100%% done": "100%% fertig",
  'Say "hi"': 'Sag "hallo"',
};

test("a right translation has no problem", () => {
  assert.deepEqual(problemsOf("xx", GOOD, WANTED), []);
});

test("a missing, empty or extra text is a problem", () => {
  const texts = { ...GOOD };
  delete texts["Open %s"];
  texts["Line one\nLine two"] = "  ";
  texts["Not in the sources"] = "x";
  const found = problemsOf("xx", texts, WANTED).join("\n");
  assert.match(found, /"Open %s": missing/);
  assert.match(found, /"Line one\\nLine two": empty/);
  assert.match(found, /extra key "Not in the sources"/);
});

test("the placeholders must be the same (a %% is not one, a positional one may move)", () => {
  const found = problemsOf(
    "xx",
    { ...GOOD, "Open %s": "Öffnen %d" },
    WANTED,
  ).join("\n");
  assert.match(found, /"Open %s": placeholders differ/);
  const twice = problemsOf(
    "xx",
    { ...GOOD, "Open %s": "%s und %s" },
    WANTED,
  ).join("\n");
  assert.match(twice, /placeholders differ/);
  const moved = problemsOf(
    "xx",
    { ...GOOD, "Total: %d of %2$s": "Von %2$s: %d" },
    WANTED,
  );
  assert.deepEqual(moved, []);
  const percent = problemsOf(
    "xx",
    { ...GOOD, "100%% done": "100% fertig" },
    WANTED,
  ).join("\n");
  assert.match(percent, /"100%% done": placeholders differ/);
});

test("the colour and texture codes must be the same", () => {
  const lost = problemsOf(
    "xx",
    { ...GOOD, "|cffDCA77FAgio|r ready": "Agio bereit" },
    WANTED,
  ).join("\n");
  assert.match(lost, /colour or texture codes differ/);
  const changed = problemsOf(
    "xx",
    { ...GOOD, "|cffDCA77FAgio|r ready": "|cff00ff00Agio|r bereit" },
    WANTED,
  ).join("\n");
  assert.match(changed, /colour or texture codes differ/);
});

test("the line breaks and the spaces at the start and the end must be the same", () => {
  const breaks = problemsOf(
    "xx",
    { ...GOOD, "Line one\nLine two": "Zeile eins Zeile zwei" },
    WANTED,
  ).join("\n");
  assert.match(breaks, /line breaks differ/);
  const spaces = problemsOf(
    "xx",
    { ...GOOD, "  Padded  ": "Gefüllt" },
    WANTED,
  ).join("\n");
  assert.match(spaces, /spaces at the start differ/);
  assert.match(spaces, /spaces at the end differ/);
});

test("a Lua string keeps quotes, backslashes, line breaks and UTF-8 right", () => {
  assert.equal(luaString('a "b" \\c\nd\te'), '"a \\"b\\" \\\\c\\nd\\te"');
  assert.equal(luaString("Größe ✓"), '"Größe ✓"');
  assert.equal(luaString("\u0001"), '"\\001"');
});

test("the Lua file of a complete language registers it with its table, and of an unfinished one as not complete", () => {
  const lua = luaFileOf("xx", { 'Say "hi"': 'Sag "hallo"' });
  assert.match(lua, /Agio\.Strings\.DefineLocale\("xx", true, function\(\)/);
  assert.ok(lua.includes('\t\t["Say \\"hi\\""] = "Sag \\"hallo\\"",\n'), lua);
  assert.match(
    lua,
    /-- Generated from locales\/xx\.json by scripts\/texts\/build\.mjs/,
  );
  const stub = luaFileOf("xx", null);
  assert.match(stub, /Agio\.Strings\.DefineLocale\("xx", false\)\n$/);
  assert.doesNotMatch(stub, /return \{/);
});

// The import command: a fake list and an answer, written to a scratch folder.
function importRun(answer, extra = []) {
  const dir = mkdtempSync(join(tmpdir(), "agio-import-test-"));
  try {
    const listPath = join(dir, "list.json");
    const answerPath = join(dir, "answer.txt");
    const out = join(dir, "out");
    writeFileSync(listPath, JSON.stringify(LIST));
    writeFileSync(answerPath, answer);
    const run = spawnSync(
      process.execPath,
      [IMPORT, "de", answerPath, listPath, "--out", out, ...extra],
      { encoding: "utf8" },
    );
    const written = (() => {
      try {
        return readdirSync(out);
      } catch {
        return [];
      }
    })();
    const file = written.length
      ? JSON.parse(readFileSync(join(out, "de.json"), "utf8"))
      : null;
    return { status: run.status, stderr: run.stderr, stdout: run.stdout, file };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const ANSWER = [
  "1|Öffnen %s",
  "2|Gesamt: %d von %2$s",
  "3|  |cffDCA77FAgio|r bereit",
  "4|Zeile eins\\nZeile zwei",
  "5|Gefüllt",
  "6|100%% fertig",
  '7|Sag "hallo"',
].join("\n");

test("import writes the file when every number has a right translation, with the English spaces restored", () => {
  const run = importRun(ANSWER);
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.file["  Padded  "], "  Gefüllt  ");
  assert.equal(run.file["Open %s"], "Öffnen %s");
});

test("import writes nothing when a number is missing", () => {
  const run = importRun(ANSWER.split("\n").slice(1).join("\n"));
  assert.equal(run.status, 1);
  assert.equal(run.file, null);
  assert.match(run.stderr, /number 1 is missing/);
});

test("import writes nothing when a number is given twice with other texts", () => {
  const run = importRun(`${ANSWER}\n1|Öffnen anders`);
  assert.equal(run.status, 1);
  assert.equal(run.file, null);
  assert.match(run.stderr, /number 1 is given twice/);
});

test("import writes nothing when a translation breaks the placeholders", () => {
  const run = importRun(ANSWER.replace("1|Öffnen %s", "1|Öffnen"));
  assert.equal(run.status, 1);
  assert.equal(run.file, null);
  assert.match(run.stderr, /placeholders differ/);
});

test("import with --allow-problems writes anyway and says so", () => {
  const run = importRun(ANSWER.replace("1|Öffnen %s", "1|Öffnen"), [
    "--allow-problems",
  ]);
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.file["Open %s"], "Öffnen");
  assert.match(run.stdout, /problem\(s\), written with --allow-problems/);
});
