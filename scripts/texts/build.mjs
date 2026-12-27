// Writes addons/Agio/Locales/<lang>.lua for every translated language, from locales/<lang>.json. A language whose file is
// missing or does not pass the checks (check.mjs) gets the not-complete Lua file, so it stays out of the choices. Exits 1
// when a file exists and has problems (the problems are printed; the not-complete file is written anyway).
// Usage: node scripts/texts/build.mjs
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import {
  LANGS,
  LUA_DIR,
  collect,
  englishOf,
  luaFileOf,
  problemsOf,
  readTranslations,
} from "./texts.mjs";

const wanted = englishOf(collect());
let failed = false;
mkdirSync(LUA_DIR, { recursive: true });

for (const lang of LANGS) {
  let texts = null;
  try {
    texts = readTranslations(lang);
  } catch (error) {
    console.error(
      `${lang}: locales/${lang}.json is not valid JSON (${error.message})`,
    );
    failed = true;
  }
  if (texts !== null) {
    const found = problemsOf(lang, texts, wanted);
    if (found.length) {
      for (const problem of found) console.error(problem);
      failed = true;
      texts = null;
    }
  }
  writeFileSync(join(LUA_DIR, `${lang}.lua`), luaFileOf(lang, texts));
  console.log(`build  ${lang}: ${texts ? "complete" : "not complete"}`);
}

process.exit(failed ? 1 : 0);
