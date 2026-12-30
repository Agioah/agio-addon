// Smoke check for the addon release manifest: verifies every module in scripts/release-modules.txt has a valid
// <Module>.toc, every .lua/.xml file referenced in each TOC exists on disk, and (when a .zip path is passed) every
// referenced file is present inside the release archive with no dev-only files included.
// Usage: node scripts/zip-smoke.mjs [path/to/Agio-Release.zip]
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const toolsDir = dirname(fileURLToPath(import.meta.url));
const addonDir = resolve(toolsDir, "..", "addons");
const releaseListPath = join(toolsDir, "release-modules.txt");
const zipArg = process.argv.slice(2).find((arg) => !arg.startsWith("-"));

function parseReleaseModules(listPath) {
  if (!existsSync(listPath)) {
    throw new Error(`Release module list not found: ${listPath}`);
  }
  const modules = readFileSync(listPath, "utf8")
    .split(/\r?\n/)
    .map((line) => line.replace(/#.*$/, "").trim())
    .filter(Boolean);
  if (modules.length === 0) {
    throw new Error(`Release module list is empty: ${listPath}`);
  }
  if (modules.includes("Agio_QA")) {
    throw new Error(
      "Agio_QA is development-only and cannot appear in release-modules.txt",
    );
  }
  if (modules.includes("Agio_LiveTests")) {
    throw new Error(
      "Agio_LiveTests is development-only and cannot appear in release-modules.txt",
    );
  }
  return modules;
}

function parseToc(tocPath) {
  const lines = readFileSync(tocPath, "utf8").split(/\r?\n/);
  const files = [];
  const deps = [];
  let hasTitle = false;
  let hasInterface = false;

  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    if (line.startsWith("##")) {
      const match = /^##\s*([A-Za-z0-9-]+)\s*:\s*(.*)$/.exec(line);
      if (match) {
        const [, key, value] = match;
        if (key === "Title" && value.trim()) hasTitle = true;
        if (key === "Interface" && value.trim()) hasInterface = true;
        if (key === "Dependencies" || key === "RequiredDeps") {
          for (const dep of value.split(",")) {
            const name = dep.trim();
            if (name) deps.push(name);
          }
        }
      }
      continue;
    }
    if (line.startsWith("#")) continue;
    const normalized = line.replace(/\\/g, "/");
    if (/\.(lua|xml)$/i.test(normalized)) {
      files.push(normalized);
    }
  }

  return { files, deps, hasTitle, hasInterface };
}

// Reads entry names from a ZIP file's Central Directory without external dependencies.
function readZipEntries(zipPath) {
  const buf = readFileSync(zipPath);
  const minEocdSize = 22;
  const searchStart = Math.max(0, buf.length - 65535 - minEocdSize);
  let eocdOffset = -1;
  for (let i = buf.length - minEocdSize; i >= searchStart; i -= 1) {
    if (buf.readUInt32LE(i) === 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) {
    throw new Error(
      `Invalid ZIP archive (End of Central Directory not found): ${zipPath}`,
    );
  }

  const totalEntries = buf.readUInt16LE(eocdOffset + 10);
  const cdOffset = buf.readUInt32LE(eocdOffset + 16);
  const entries = new Set();
  let cursor = cdOffset;

  for (let idx = 0; idx < totalEntries; idx += 1) {
    if (cursor + 46 > buf.length || buf.readUInt32LE(cursor) !== 0x02014b50) {
      throw new Error(
        `Corrupt ZIP Central Directory entry at offset ${cursor}`,
      );
    }
    const nameLen = buf.readUInt16LE(cursor + 28);
    const extraLen = buf.readUInt16LE(cursor + 30);
    const commentLen = buf.readUInt16LE(cursor + 32);
    const name = buf
      .subarray(cursor + 46, cursor + 46 + nameLen)
      .toString("utf8")
      .replace(/\\/g, "/");
    entries.add(name);
    cursor += 46 + nameLen + extraLen + commentLen;
  }

  return entries;
}

const errors = [];
let modules = [];

try {
  modules = parseReleaseModules(releaseListPath);
} catch (err) {
  console.error(`FAIL  ${err.message}`);
  process.exit(1);
}

const moduleSet = new Set(modules);
const expectedRelPaths = [];
let totalFiles = 0;

for (const mod of modules) {
  const modDir = join(addonDir, mod);
  if (!existsSync(modDir)) {
    errors.push(`Missing module directory: addons/${mod}`);
    continue;
  }

  const tocRel = `${mod}/${mod}.toc`;
  const tocPath = join(addonDir, tocRel);
  if (!existsSync(tocPath)) {
    errors.push(`Missing TOC file: addons/${tocRel}`);
    continue;
  }
  expectedRelPaths.push(tocRel);

  const toc = parseToc(tocPath);
  if (!toc.hasInterface)
    errors.push(`Missing ## Interface header in addons/${tocRel}`);
  if (!toc.hasTitle) errors.push(`Missing ## Title header in addons/${tocRel}`);
  if (toc.files.length === 0)
    errors.push(`No .lua/.xml files listed in addons/${tocRel}`);

  for (const dep of toc.deps) {
    if (existsSync(join(addonDir, dep)) && !moduleSet.has(dep)) {
      errors.push(
        `Module '${mod}' requires '${dep}', which is not in release-modules.txt`,
      );
    }
  }

  for (const ref of toc.files) {
    const rel = `${mod}/${ref}`;
    const full = join(addonDir, rel);
    totalFiles += 1;
    expectedRelPaths.push(rel);
    if (!existsSync(full)) {
      errors.push(
        `Missing TOC-referenced file: addons/${rel} (from ${tocRel})`,
      );
    }
  }
}

let zipChecked = false;
let zipEntryCount = 0;
if (zipArg) {
  const zipPath = resolve(process.cwd(), zipArg);
  if (!existsSync(zipPath)) {
    errors.push(`ZIP archive not found: ${zipPath}`);
  } else {
    try {
      const entries = readZipEntries(zipPath);
      zipChecked = true;
      zipEntryCount = entries.size;
      for (const rel of expectedRelPaths) {
        if (!entries.has(rel)) {
          errors.push(`Missing entry in ZIP (${zipArg}): ${rel}`);
        }
      }
      for (const entry of entries) {
        if (
          entry.startsWith("Agio_QA/") ||
          entry.startsWith("Agio_LiveTests/") ||
          entry === "Agio/DevMode.lua"
        ) {
          errors.push(
            `Forbidden development file in ZIP (${zipArg}): ${entry}`,
          );
        }
      }
    } catch (err) {
      errors.push(err.message);
    }
  }
}

if (errors.length > 0) {
  for (const err of errors) {
    console.error(`FAIL  ${err}`);
  }
  console.error(`zip-smoke: ${errors.length} error(s)`);
  process.exit(1);
}

const zipNote = zipChecked ? `, ${zipEntryCount} ZIP entries verified` : "";
console.log(
  `zip-smoke: ${modules.length} release module(s), ${totalFiles} TOC file reference(s) verified${zipNote}`,
);
