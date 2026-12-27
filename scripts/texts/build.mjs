// Writes addons/Agio/Locales/<lang>.lua for every translated language, from locales/<lang>.json. A language whose file has a
// failure (check.mjs) or is below OFFER_MIN of its texts gets the not-complete Lua file, so it is not a choice. Exits 1 when
// a file has failures (they are printed; the not-complete file is written anyway).
// Usage: node scripts/texts/build.mjs
import { mkdirSync, writeFileSync } from "node:fs";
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

const { texts, keywords } = collect();
const wanted = wantedOf(texts, keywords);
let failed = false;
mkdirSync(LUA_DIR, { recursive: true });

for (const lang of LANGS) {
  let values = null;
  try {
    values = readTranslations(lang);
  } catch (error) {
    console.error(
      `${lang}: locales/${lang}.json is not valid JSON (${error.message})`,
    );
    failed = true;
  }
  if (values !== null) {
    const result = checkLanguage(lang, values, wanted);
    for (const problem of result.failures) console.error(problem);
    if (result.failures.length) {
      failed = true;
      values = null;
    } else if (result.coverage < OFFER_MIN) {
      values = null;
    }
  }
  writeFileSync(join(LUA_DIR, `${lang}.lua`), luaFileOf(lang, values));
  console.log(`build  ${lang}: ${values ? "offered" : "not offered"}`);
}

process.exit(failed ? 1 : 0);
