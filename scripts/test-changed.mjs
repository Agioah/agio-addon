// Run only addon unit tests matching changed modules (or fall back to the full suite).
// Usage: node scripts/test-changed.mjs [--all]
import { execFileSync, spawnSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const toolsDir = dirname(fileURLToPath(import.meta.url));
const addonDir = resolve(toolsDir, "..", "addons");
const repoRoot = resolve(addonDir, "..");
const testsDir = resolve(repoRoot, "tests");

const forceAll = process.argv.includes("--all");

// Module folder under addons/ -> filename prefixes in tests/ (case-sensitive, .lua only).
const MODULE_TEST_PREFIXES = new Map([
  [
    "Agio_AH",
    [
      "ah_",
      "buy_",
      "post_",
      "purchase_",
      "quick_buy_list",
      "sniper_",
      "fullscan_",
      "full_scan_",
      "owned_auctions",
    ],
  ],
  ["Agio_Mail", ["mail_"]],
  ["Agio_Farm", ["farm_", "loot_"]],
  ["Agio_Professions", ["professions_", "prof_", "craft_", "advisor_"]],
  ["Agio_Deals", ["deals_"]],
  ["Agio_Accounting", ["accounting_", "dashboard_"]],
  ["Agio_Tooltips", ["tooltip_"]],
  ["Agio_QA", ["qa_"]],
  [
    "Agio_History",
    ["history_", "hourly_history", "chart_", "pricebook_history_reader"],
  ],
  ["Agio_HistoryCopy", ["saved_prices"]],
  [
    "Agio_Prices",
    ["price_", "pricebook_", "latest_price", "saved_prices", "house_source"],
  ],
  ["Agio_Houses", ["house_"]],
  ["Agio_Realms", ["realm_", "house_"]],
  ["Agio_Import", ["import_"]],
]);

function normalizePath(p) {
  return p
    .trim()
    .replace(/^"(.*)"$/, "$1")
    .replace(/\\/g, "/");
}

function runGit(args) {
  try {
    return execFileSync("git", ["-C", repoRoot, ...args], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch {
    return null;
  }
}

function getWorkingTreeChanges() {
  const changed = new Set();

  const statusRaw = runGit(["status", "--porcelain", "-z"]);
  if (statusRaw) {
    const tokens = statusRaw.split("\0");
    for (let i = 0; i < tokens.length; i += 1) {
      const entry = tokens[i];
      if (!entry || entry.length < 4) continue;
      const xy = entry.slice(0, 2);
      const filePath = normalizePath(entry.slice(3));
      if (filePath) changed.add(filePath);
      if (xy.includes("R") || xy.includes("C")) {
        const oldPath = normalizePath(tokens[i + 1] ?? "");
        if (oldPath) changed.add(oldPath);
        i += 1;
      }
    }
  }

  const diffHead = runGit(["diff", "--name-only", "HEAD"]);
  if (diffHead) {
    for (const line of diffHead.split(/\r?\n/)) {
      const p = normalizePath(line);
      if (p) changed.add(p);
    }
  }

  return changed;
}

function getChangedFiles() {
  const working = getWorkingTreeChanges();
  if (working.size > 0) {
    return { source: "working-tree", files: [...working] };
  }

  const branchDiff = runGit(["diff", "--name-only", "origin/dev...HEAD"]);
  if (branchDiff !== null) {
    const files = branchDiff.split(/\r?\n/).map(normalizePath).filter(Boolean);
    return { source: "origin/dev...HEAD", files };
  }

  return { source: "unavailable", files: null };
}

function runSuite(testFiles) {
  const env = { ...process.env };
  if (testFiles && testFiles.length > 0) {
    env.AGIO_TEST_FILES = testFiles.join(",");
    console.log(
      `test-changed: running ${testFiles.length} targeted test file(s): ${testFiles.join(", ")}`,
    );
  } else {
    delete env.AGIO_TEST_FILES;
    console.log(
      "test-changed: running full addon test suite (luajit tests/run.lua)",
    );
  }

  const res = spawnSync("luajit", ["../tests/run.lua"], {
    cwd: addonDir,
    env,
    stdio: "inherit",
  });
  if (res.error) {
    console.error(`FAIL  cannot run luajit: ${res.error.message}`);
    process.exit(2);
  }
  process.exit(res.status ?? 1);
}

if (forceAll) {
  console.log("test-changed: --all requested");
  runSuite(null);
}

const { source, files } = getChangedFiles();
if (files === null) {
  console.log("test-changed: git diff unavailable; falling back to full suite");
  runSuite(null);
}

const addonFiles = files.filter(
  (f) => f.startsWith("addons/") || f.startsWith("tests/"),
);
if (addonFiles.length === 0) {
  console.log(`test-changed: no changed addon files (${source}); skipping`);
  process.exit(0);
}

const allTestFiles = readdirSync(testsDir).filter(
  (f) => f.endsWith(".lua") && f !== "run.lua",
);
const matchedTests = new Set();
let fallbackReason = null;

for (const rel of addonFiles) {
  const parts = rel.split("/");
  const area = parts[0] === "tests" ? "tests" : (parts[1] ?? "");

  if (area === "Agio" || rel === "tests/run.lua") {
    fallbackReason = `${rel} requires full suite`;
    break;
  }

  if (area === "tests") {
    const fileName = parts[1] ?? "";
    if (parts.length === 2 && fileName === "regressions.json") {
      matchedTests.add("regressions_meta.lua");
      continue;
    }
    if (
      parts.length === 2 &&
      fileName.endsWith(".lua") &&
      allTestFiles.includes(fileName)
    ) {
      matchedTests.add(fileName);
      continue;
    }
    fallbackReason = `unmapped test support file ${rel}`;
    break;
  }

  const prefixes = MODULE_TEST_PREFIXES.get(area);
  if (!prefixes) {
    fallbackReason = `unmapped addon path ${rel}`;
    break;
  }

  let foundForModule = 0;
  for (const testFile of allTestFiles) {
    if (prefixes.some((prefix) => testFile.startsWith(prefix))) {
      matchedTests.add(testFile);
      foundForModule += 1;
    }
  }
  if (foundForModule === 0) {
    fallbackReason = `no matching test files found for ${area}`;
    break;
  }
}

if (fallbackReason) {
  console.log(`test-changed: ${fallbackReason} (${source})`);
  runSuite(null);
}

runSuite([...matchedTests].sort());
