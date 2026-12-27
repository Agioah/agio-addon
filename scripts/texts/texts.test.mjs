// Tests of the translation tools with a small fake language (de-like target "de") and fake lists of English texts.
// Run by `mise run test:scripts`.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  checkLanguage,
  luaFileOf,
  luaString,
  mergeValues,
  problemsOfText,
  valuesOf,
  withoutLanguageNames,
  wantedOf,
} from "./texts.mjs";

const HERE = fileURLToPath(new URL(".", import.meta.url));
const IMPORT = join(HERE, "import.mjs");

// Texts: one English text (Total) has two Spanish texts that take different translations.
const LIST = [
  { i: 1, en: "Open %s", es: "Abrir %s", keys: ["a"] },
  { i: 2, en: "Total: %d of %2$s", es: "Total", keys: ["b"] },
  { i: 3, en: "|cffDCA77FAgio|r ready", es: "Agio listo", keys: ["c"] },
  { i: 4, en: "Line one\nLine two", es: "Línea uno\nLínea dos", keys: ["d"] },
  { i: 5, en: "  Padded  ", es: "Relleno", keys: ["e"] },
  { i: 6, en: "100%% done", es: "100%% hecho", keys: ["f"] },
  { i: 7, en: 'Say "hi"', es: 'Di "hola"', keys: ["g"] },
  { i: 8, en: "Total: %d of %2$s", es: "Total general", keys: ["h"] },
];
const WANTED = wantedOf(LIST);

// A complete, right translation of LIST (the duplicated English text has one translation per Spanish text).
const GOOD = {
  "Open %s": "Öffnen %s",
  "Total: %d of %2$s": {
    Total: "Gesamt: %d von %2$s",
    "Total general": "Summe: %d von %2$s",
  },
  "|cffDCA77FAgio|r ready": "|cffDCA77FAgio|r bereit",
  "Line one\nLine two": "Zeile eins\nZeile zwei",
  "  Padded  ": "  Gefüllt  ",
  "100%% done": "100%% fertig",
  'Say "hi"': 'Sag "hallo"',
};

const problemsOf = (en, text) => problemsOfText(en, text);

test("a right translation has no failure and every pair is present", () => {
  const result = checkLanguage("xx", GOOD, WANTED);
  assert.deepEqual(result.failures, []);
  assert.deepEqual(result.missing, []);
  assert.equal(result.coverage, 1);
});

test("a missing translation is a warning, not a failure, and lowers the coverage", () => {
  const texts = { ...GOOD };
  delete texts["Open %s"];
  const result = checkLanguage("xx", texts, WANTED);
  assert.deepEqual(result.failures, []);
  assert.match(result.missing.join("\n"), /"Open %s": no translation/);
  assert.equal(result.coverage, 7 / 8);
});

test("an empty text, an extra key or a text of another kind is a failure", () => {
  const texts = {
    ...GOOD,
    "Line one\nLine two": "  ",
    "Not in the sources": "x",
    Padded: 5,
  };
  const found = checkLanguage("xx", texts, WANTED).failures.join("\n");
  assert.match(found, /"Line one\\nLine two": empty/);
  assert.match(found, /extra key "Not in the sources"/);
});

test("a Spanish text that is not of the sources is a failure, a missing one is a warning", () => {
  const unknown = {
    ...GOOD,
    "Total: %d of %2$s": {
      Total: "Gesamt: %d von %2$s",
      Otra: "Summe: %d von %2$s",
    },
  };
  const result = checkLanguage("xx", unknown, WANTED);
  assert.match(result.failures.join("\n"), /unknown Spanish text "Otra"/);
  assert.match(result.missing.join("\n"), /no translation for "Total general"/);
});

test("the placeholders must be the same (a %% is not one, a positional one may move)", () => {
  assert.match(
    problemsOf("Open %s", "Öffnen %d").join("\n"),
    /placeholders differ/,
  );
  assert.match(
    problemsOf("Open %s", "%s und %s").join("\n"),
    /placeholders differ/,
  );
  assert.deepEqual(problemsOf("Total: %d of %2$s", "Von %2$s: %d"), []);
  assert.match(
    problemsOf("100%% done", "100% fertig").join("\n"),
    /percent signs differ/,
  );
});

test("a percent sign with a space after it is not a placeholder, but the percent signs must be counted the same", () => {
  assert.deepEqual(problemsOf("% of the market", "150 % des Marktes"), []);
  assert.match(
    problemsOf("50% of the market", "50 Marktanteil").join("\n"),
    /percent signs differ/,
  );
  assert.match(
    problemsOf("50 done", "50 % fertig").join("\n"),
    /percent signs differ/,
  );
});

test("the colour and texture codes must be the same", () => {
  assert.match(
    problemsOf("|cffDCA77FAgio|r ready", "Agio bereit").join("\n"),
    /colour or texture codes differ/,
  );
  assert.match(
    problemsOf("|cffDCA77FAgio|r ready", "|cff00ff00Agio|r bereit").join("\n"),
    /colour or texture codes differ/,
  );
});

test("the line breaks and the spaces at the start and the end must be the same", () => {
  assert.match(
    problemsOf("Line one\nLine two", "Zeile eins Zeile zwei").join("\n"),
    /line breaks differ/,
  );
  const spaces = problemsOf("  Padded  ", "Gefüllt").join("\n");
  assert.match(spaces, /spaces at the start differ/);
  assert.match(spaces, /spaces at the end differ/);
});

test("the values of a list: one translation per English text, and an object when its Spanish texts differ", () => {
  const values = valuesOf([
    { en: "Time", es: "Hora", tr: "Zeit" },
    { en: "Time", es: "Tiempo", tr: "Zeit" },
    { en: "All", es: "Todas", tr: "Alle" },
    { en: "All", es: "Todos", tr: "Jeder" },
  ]);
  assert.equal(values.Time, "Zeit");
  assert.deepEqual(values.All, { Todas: "Alle", Todos: "Jeder" });
});

test("the merge keeps the texts already there and reports a keyword with other words", () => {
  const { merged, conflicts } = mergeValues({ a: "A" }, { b: "B", a: "A2" });
  assert.deepEqual(merged, { a: "A", b: "B" });
  assert.deepEqual(conflicts, ["a"]);
});

test("the names of the languages in their own language are not texts to translate", () => {
  const kept = withoutLanguageNames([
    {
      en: "Deutsch",
      es: "Deutsch",
      keys: ["Agio/cfg.cfg_lang_de", "Agio/UI/Config/ConfigStrings.lua:40"],
    },
    { en: "Language", es: "Idioma", keys: ["Agio/cfg.cfg_lang_label"] },
  ]);
  assert.deepEqual(
    kept.map((item) => item.en),
    ["Language"],
  );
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

test("the Lua table of a text with several Spanish texts has the first translation at [1] and each one by its Spanish text", () => {
  const lua = luaFileOf("xx", {
    "Total: %d of %2$s": GOOD["Total: %d of %2$s"],
  });
  assert.ok(
    lua.includes(
      '\t\t["Total: %d of %2$s"] = { "Gesamt: %d von %2$s", ["Total"] = "Gesamt: %d von %2$s", ["Total general"] = "Summe: %d von %2$s" },\n',
    ),
    lua,
  );
});

// The import command: a fake list and an answer, written to a scratch folder. `files` are written to the folder first.
function importRun(
  answer,
  { extra = [], list = LIST, files = {}, current = null } = {},
) {
  const dir = mkdtempSync(join(tmpdir(), "agio-import-test-"));
  try {
    const listPath = join(dir, "list.json");
    const answerPath = join(dir, "answer.txt");
    const out = join(dir, "out");
    mkdirSync(out);
    writeFileSync(listPath, JSON.stringify(list));
    writeFileSync(answerPath, answer);
    // The texts of the addon the import compares with: the fake texts and keywords unless a test gives others.
    const currentPath = join(dir, "current.json");
    writeFileSync(
      currentPath,
      JSON.stringify(current ?? { texts: LIST, keywords: KEYWORDS }),
    );
    for (const [name, content] of Object.entries(files))
      writeFileSync(join(out, name), JSON.stringify(content));
    const run = spawnSync(
      process.execPath,
      [
        IMPORT,
        "de",
        answerPath,
        listPath,
        "--out",
        out,
        "--current",
        currentPath,
        ...extra,
      ],
      {
        encoding: "utf8",
      },
    );
    const file = (() => {
      try {
        return JSON.parse(readFileSync(join(out, "de.json"), "utf8"));
      } catch {
        return null;
      }
    })();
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
  "8|Summe: %d von %2$s",
].join("\n");

test("import writes the file when every number has a right translation, with the English spaces restored", () => {
  const run = importRun(ANSWER);
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.file["  Padded  "], "  Gefüllt  ");
  assert.equal(run.file["Open %s"], "Öffnen %s");
  assert.deepEqual(run.file["Total: %d of %2$s"], {
    Total: "Gesamt: %d von %2$s",
    "Total general": "Summe: %d von %2$s",
  });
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

test("import writes nothing when a translation breaks the placeholders or the percent signs", () => {
  const run = importRun(ANSWER.replace("1|Öffnen %s", "1|Öffnen"));
  assert.equal(run.status, 1);
  assert.equal(run.file, null);
  assert.match(run.stderr, /placeholders differ/);
  const percent = importRun(ANSWER.replace("6|100%% fertig", "6|100 fertig"));
  assert.equal(percent.status, 1);
  assert.match(percent.stderr, /percent signs differ/);
});

const KEYWORDS = [
  { i: 1, en: "accent colour", es: "acento color", keys: ["k"] },
  { i: 2, en: "accent colour", es: "tono", keys: ["l"] },
  { i: 3, en: "alarm sound", es: "alarma sonido", keys: ["m"] },
];

test("import with --keywords adds the words to a language that already has its texts", () => {
  const run = importRun("1|akzent farbe\n2|akzent\n3|alarm ton", {
    list: KEYWORDS,
    extra: ["--keywords"],
    files: { "de.json": { "Open %s": "Öffnen %s" } },
  });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.file["Open %s"], "Öffnen %s");
  assert.deepEqual(run.file["accent colour"], {
    "acento color": "akzent farbe",
    tono: "akzent",
  });
  assert.equal(run.file["alarm sound"], "alarm ton");
});

test("import with --keywords writes nothing when the language has no texts yet, or a keyword is already translated", () => {
  const none = importRun("1|akzent farbe\n2|akzent\n3|alarm ton", {
    list: KEYWORDS,
    extra: ["--keywords"],
  });
  assert.equal(none.status, 2);
  assert.match(none.stderr, /has no texts yet/);
  const clash = importRun("1|akzent farbe\n2|akzent\n3|alarm ton", {
    list: KEYWORDS,
    extra: ["--keywords"],
    files: { "de.json": { "alarm sound": "Wecker" } },
  });
  assert.equal(clash.status, 1);
  assert.deepEqual(
    clash.file,
    { "alarm sound": "Wecker" },
    "the file is left as it was",
  );
  assert.match(
    clash.stderr,
    /keyword already translated with other words: "alarm sound"/,
  );
});

test("import drops a list item the addon no longer has, with a printed line, and writes the rest", () => {
  const without = {
    texts: LIST.filter((item) => item.i !== 8),
    keywords: KEYWORDS,
  };
  const run = importRun(ANSWER, { current: without });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /dropped number 8, no longer in the addon/);
  assert.equal(
    run.file["Total: %d of %2$s"],
    "Gesamt: %d von %2$s",
    "the one Spanish text left takes a plain translation",
  );
});

test("import drops a key of the file that is neither a text nor a keyword of the addon", () => {
  const run = importRun(ANSWER, {
    files: { "de.json": { "Gone text": "alt", "alarm sound": "alarm ton" } },
  });
  assert.equal(run.status, 0, run.stderr);
  assert.match(
    run.stdout,
    /dropped from de\.json, no longer in the addon: "Gone text"/,
  );
  assert.equal(run.file["Gone text"], undefined);
  assert.equal(
    run.file["alarm sound"],
    "alarm ton",
    "a keyword of the addon is kept",
  );
});

test("a bracketed Automatic is refused: the short translation is the only one", () => {
  const auto = { i: 9, en: "Automatic", es: "Automático", keys: ["z"] };
  const current = {
    texts: [...LIST, { en: "Automatic", es: "Automático", keys: ["z"] }],
    keywords: KEYWORDS,
  };
  const run = importRun(`${ANSWER}\n9|Automatisch (Spielsprache)`, {
    list: [...LIST, auto],
    current,
  });
  assert.equal(run.status, 1);
  assert.match(run.stderr, /the Automatic translation is the short one/);
  const short = importRun(`${ANSWER}\n9|Automatisch`, {
    list: [...LIST, auto],
    current,
  });
  assert.equal(short.status, 0, short.stderr);
  assert.equal(short.file.Automatic, "Automatisch");
});

test("a text import keeps the keywords already imported", () => {
  const run = importRun(ANSWER, {
    files: { "de.json": { "alarm sound": "alarm ton" } },
  });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.file["alarm sound"], "alarm ton");
});
