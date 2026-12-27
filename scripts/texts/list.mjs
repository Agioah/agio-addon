// Writes the lists the translators answer (the input of import.mjs): JSON arrays of { i, en, es, keys }, numbered from 1.
// The first file is the English texts of the sources, the second (optional) the search keywords.
// Usage: node scripts/texts/list.mjs <texts file> [keywords file]   (without a file name it prints the texts)
import { writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { collect } from "./texts.mjs";

const { texts, keywords } = collect();
const json = (list) => `${JSON.stringify(list, null, 2)}\n`;
if (process.argv[2]) {
  const file = resolve(process.argv[2]);
  writeFileSync(file, json(texts));
  console.log(`list: ${texts.length} texts written to ${file}`);
  if (process.argv[3]) {
    const keywordsFile = resolve(process.argv[3]);
    writeFileSync(keywordsFile, json(keywords));
    console.log(`list: ${keywords.length} keywords written to ${keywordsFile}`);
  }
} else {
  process.stdout.write(json(texts));
}
