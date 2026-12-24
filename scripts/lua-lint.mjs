// Lua language server gate for the addon: runs `lua-language-server --check` over addons/ with addons/.luarc.json at
// Warning level and fails on any problem. Prints the count by diagnostic code, the count by folder and the first
// problems. The report is written to a temporary folder outside the repository and removed at the end.
// Usage: node scripts/lua-lint.mjs [--show=N]   (run through `mise run check:lint`)
import { spawnSync } from "node:child_process";
import {
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  existsSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";
import { fileURLToPath } from "node:url";

const addonDir = fileURLToPath(new URL("../addons", import.meta.url));
const showArg = process.argv.find((arg) => arg.startsWith("--show="));
const showCount = showArg ? Number(showArg.slice("--show=".length)) : 25;
const SEVERITY = { 1: "Error", 2: "Warning", 3: "Information", 4: "Hint" };

// Node cannot start the language server through its name: it looks for its own binary from argv[0] and fails. The
// absolute path of the installed binary (mise install, not the shim) works, so the binary is resolved from PATH first.
// The PATH separator is ';' on Windows and ':' on Linux and macOS (path.delimiter), and the binary is "name.exe" only
// on Windows. A PATH entry that is a directory named like the binary is skipped (isFile).
function resolveBinary(
  name,
  platform = process.platform,
  pathValue = process.env.PATH ?? "",
) {
  const names = platform === "win32" ? [`${name}.exe`, name] : [name];
  const separator = platform === "win32" ? ";" : ":";
  for (const dir of pathValue.split(separator)) {
    if (!dir || /[\\/]shims$/i.test(dir)) continue;
    for (const candidate of names) {
      const full = join(dir, candidate);
      if (statSync(full, { throwIfNoEntry: false })?.isFile()) return full;
    }
  }
  return name;
}

const workDir = mkdtempSync(join(tmpdir(), "agio-lua-lint-"));
const cleanup = () => rmSync(workDir, { recursive: true, force: true });
const reportPath = join(workDir, "check.json");
const started = Date.now();

try {
  const result = spawnSync(
    resolveBinary("lua-language-server"),
    [
      "--check=.",
      "--configpath=.luarc.json",
      "--checklevel=Warning",
      `--check_out_path=${reportPath}`,
      `--logpath=${join(workDir, "log")}`,
    ],
    { cwd: addonDir, encoding: "utf8" },
  );
  if (result.error) {
    console.error(
      `FAIL  cannot run lua-language-server: ${result.error.message}`,
    );
    cleanup();
    process.exit(2);
  }
  const output = `${result.stdout ?? ""}${result.stderr ?? ""}`.replace(
    /\x1b\[[0-9;]*m/g,
    "",
  );
  // A run that finished prints "Diagnosis complete"; anything else (a failed start, a crash) is not a clean pass.
  if (!/Diagnosis complete/.test(output)) {
    console.error(
      `FAIL  lua-language-server did not finish the check (exit ${result.status})`,
    );
    console.error(output.slice(-2000));
    cleanup();
    process.exit(2);
  }

  // The language server writes a JSON object: file URI -> diagnostics. No file means nothing was reported.
  const report = existsSync(reportPath)
    ? JSON.parse(readFileSync(reportPath, "utf8"))
    : {};
  const byCode = new Map();
  const byFolder = new Map();
  const problems = [];
  for (const [uri, diagnostics] of Object.entries(report)) {
    const path = decodeURIComponent(
      uri.replace(/^file:\/\/\/[^/]*\/?/, ""),
    ).replace(/\\/g, "/");
    const relative = path.slice(
      path.indexOf("/addons/") >= 0 ? path.indexOf("/addons/") + 8 : 0,
    );
    const folder = relative.split("/")[0] || "(root)";
    for (const diagnostic of diagnostics) {
      const code = diagnostic.code ?? "(no code)";
      byCode.set(code, (byCode.get(code) ?? 0) + 1);
      byFolder.set(folder, (byFolder.get(folder) ?? 0) + 1);
      problems.push({
        where: `${relative}:${diagnostic.range.start.line + 1}`,
        severity: SEVERITY[diagnostic.severity] ?? String(diagnostic.severity),
        code,
        message: diagnostic.message.split("\n")[0],
      });
    }
  }

  const total = problems.length;
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  const sortDesc = (map) => [...map.entries()].sort((a, b) => b[1] - a[1]);
  console.log(
    `Lua language server: ${total} problem(s) at Warning or above (${seconds}s)`,
  );
  if (total > 0) {
    console.log("\nBy code:");
    for (const [code, count] of sortDesc(byCode))
      console.log(`  ${String(count).padStart(6)}  ${code}`);
    console.log("\nBy folder:");
    for (const [folder, count] of sortDesc(byFolder))
      console.log(`  ${String(count).padStart(6)}  ${folder}`);
    console.log(`\nFirst ${Math.min(showCount, total)} problem(s):`);
    for (const problem of problems.slice(0, showCount)) {
      console.log(
        `  ${problem.severity} ${problem.where} [${problem.code}] ${problem.message}`,
      );
    }
    console.log("\nFAIL  check:lint found problems");
    process.exitCode = 1;
  } else {
    console.log("OK    no Lua language server problems");
  }
} finally {
  cleanup();
}
