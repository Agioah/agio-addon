// Checks the translations of Agio against the texts of the sources (texts.mjs). For each language file (locales/<lang>.json):
// a failure stops the check: an empty text, a wrong placeholder, percent sign, colour or texture code, line break or space,
// or an entry that is not a text of the sources. A text with no translation is a warning only: the game shows the English.
// The generated Lua file (addons/Agio/Locales/<lang>.lua) must be what build.mjs makes of the JSON. A language is offered
// (a choice of uiLanguage) when at least OFFER_MIN of its texts are translated; a language with no file is not started yet.
// Usage: node scripts/texts/check.mjs   (prints the warnings and notes, then the failures; exits 1 on any failure)
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import {
  LANGS,
  LUA_DIR,
  OFFER_MIN,
  checkLanguage,
  collect,
  luaFileOf,
  readTranslations,
  wantedOf,
} from "./texts.mjs";

const failures = [];
const lines = [];
const { texts, keywords } = collect();
const wanted = wantedOf(texts, keywords);

for (const lang of LANGS) {
  const luaFile = join(LUA_DIR, `${lang}.lua`);
  let values = null;
  try {
    values = readTranslations(lang);
  } catch (error) {
    failures.push(
      `${lang}: locales/${lang}.json is not valid JSON (${error.message})`,
    );
    continue;
  }
  let offered = false;
  if (values === null) {
    lines.push(`note  ${lang}: not started`);
  } else {
    const result = checkLanguage(lang, values, wanted);
    failures.push(...result.failures);
    const share = Math.round(result.coverage * 1000) / 10;
    offered = result.failures.length === 0 && result.coverage >= OFFER_MIN;
    lines.push(
      `warn  ${lang}: ${result.missing.length} text(s) without translation (the game shows English); ${share} % translated, ` +
        (offered ? "offered" : `not offered until ${OFFER_MIN * 100} %`),
    );
    for (const line of result.missing) lines.push(`      ${line}`);
  }
  const expected = luaFileOf(lang, offered ? values : null);
  const actual = existsSync(luaFile) ? readFileSync(luaFile, "utf8") : null;
  if (actual !== expected)
    failures.push(
      `${lang}: ${luaFile} is not what build.mjs makes of the JSON (run mise run texts:build)`,
    );
}

for (const line of lines) console.log(line);
for (const failure of failures) console.error(failure);
if (failures.length) {
  console.error(`texts: ${failures.length} failure(s)`);
  process.exit(1);
}
const pairs = [...wanted.values()].reduce((n, set) => n + set.size, 0);
console.log(
  `ok   texts: ${LANGS.length} languages, ${wanted.size} English texts, ${pairs} pairs`,
);
