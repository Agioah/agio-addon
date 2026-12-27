// Writes the list of the English texts to translate (the input of import.mjs): a JSON array of { i, en, es, keys }, numbered
// from 1. Without a file name it prints to the console.
// Usage: node scripts/texts/list.mjs [file]
import { writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { collect } from "./texts.mjs";

const list = collect();
const json = `${JSON.stringify(list, null, 2)}\n`;
if (process.argv[2]) {
  const file = resolve(process.argv[2]);
  writeFileSync(file, json);
  console.log(`list: ${list.length} texts written to ${file}`);
} else {
  process.stdout.write(json);
}
