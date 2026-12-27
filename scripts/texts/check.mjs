// Checks the translations of Agio: every language file (locales/<lang>.json) holds every English text of the sources, not
// empty, with the same placeholders, colour codes, texture codes, line breaks and surrounding spaces; and the generated Lua
// file of each language (addons/Agio/Locales/<lang>.lua) is what build.mjs makes of it. A language without a file is not
// started yet: it is listed, not a problem. Prints one line per problem and exits 1 when there is any.
// Usage: node scripts/texts/check.mjs
import { existsSync, readFileSync } from "node:fs";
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

const problems = [];
const notStarted = [];
const wanted = englishOf(collect());

for (const lang of LANGS) {
  const luaFile = join(LUA_DIR, `${lang}.lua`);
  let texts = null;
  try {
    texts = readTranslations(lang);
  } catch (error) {
    problems.push(
      `${lang}: locales/${lang}.json is not valid JSON (${error.message})`,
    );
    continue;
  }
  if (texts === null) {
    notStarted.push(lang);
  } else {
    const found = problemsOf(lang, texts, wanted);
    problems.push(...found);
    if (found.length) continue;
  }
  const expected = luaFileOf(lang, texts);
  const actual = existsSync(luaFile) ? readFileSync(luaFile, "utf8") : null;
  if (actual !== expected)
    problems.push(
      `${lang}: ${luaFile} is not what build.mjs makes of the JSON (run mise run texts:build)`,
    );
}

for (const problem of problems) console.error(problem);
if (notStarted.length)
  console.log(
    `note  not started (not in the choices yet): ${notStarted.join(", ")}`,
  );
if (problems.length) {
  console.error(`texts: ${problems.length} problem(s)`);
  process.exit(1);
}
console.log(
  `ok   texts: ${LANGS.length - notStarted.length} of ${LANGS.length} languages, ${wanted.size} texts each`,
);
