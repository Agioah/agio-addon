// The addon suite in parallel parts (issue #34): each part is one luajit process with its own share of the slow tests
// (tests/shards.lua). Same tests and same result as `mise run test:serial`, in a fraction of the time.
import { spawn, spawnSync } from "node:child_process";
import { availableParallelism, constants, setPriority } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const addon = join(dirname(fileURLToPath(import.meta.url)), "..", "addons");
// Half of the threads at most: the game, or another session, may be running on the same machine.
const wanted = Number(process.env.AGIO_TEST_PARTS);
const count =
  Number.isInteger(wanted) && wanted > 0
    ? wanted
    : Math.max(1, Math.min(6, Math.floor(availableParallelism() / 2)));

// The parts inherit a low priority, so the game keeps the processor. A part that does not end in time (an endless loop in
// a test) is stopped with its children: luajit may run behind a launcher process.
setPriority(constants.priority.PRIORITY_BELOW_NORMAL);
// The runners of GitHub are slower than a player's PC and run every check at once, so they get more time.
const LIMIT_MS =
  (Number(process.env.AGIO_TEST_LIMIT_SEC) || (process.env.CI ? 600 : 180)) *
  1000;

function stop(child) {
  if (process.platform === "win32") {
    spawnSync("taskkill", ["/PID", String(child.pid), "/T", "/F"]);
  } else {
    child.kill("SIGKILL");
  }
}

function run(part) {
  return new Promise((resolve) => {
    const child = spawn("luajit", ["../tests/run.lua"], {
      cwd: addon,
      env: { ...process.env, AGIO_TEST_PART: `${part}/${count}` },
    });
    let output = "";
    const watchdog = setTimeout(() => {
      output += `\nstopped after ${LIMIT_MS / 1000} s: a test of this part does not end\n`;
      stop(child);
    }, LIMIT_MS);
    child.stdout.on("data", (chunk) => (output += chunk));
    child.stderr.on("data", (chunk) => (output += chunk));
    child.on("error", (error) => {
      clearTimeout(watchdog);
      resolve({ part, code: 1, output: `${output}\n${error.stack}` });
    });
    child.on("close", (code) => {
      clearTimeout(watchdog);
      resolve({ part, code: code ?? 1, output });
    });
  });
}

const started = Date.now();
const results = await Promise.all(
  Array.from({ length: count }, (_, i) => run(i + 1)),
);
const passed = new Set();
const failed = new Set();
let broken = false;
for (const { part, code, output } of results) {
  for (const line of output.split(/\r?\n/)) {
    if (line.startsWith("PASS  ")) passed.add(line.slice(6));
    if (line.startsWith("FAIL  ")) failed.add(line.slice(6));
  }
  // A part that stopped before its summary (a load error) has no FAIL line: its last lines say why.
  if (!/^tests: \d+ passed, \d+ failed/m.test(output)) {
    broken = true;
    console.log(
      `part ${part} stopped (exit ${code}):\n${output.trimEnd().split("\n").slice(-15).join("\n")}`,
    );
  } else if (code !== 0 && !/^FAIL {2}/m.test(output)) {
    broken = true;
    console.log(`part ${part} ended with exit ${code} and no failed test`);
  }
}
for (const line of failed) console.log(`FAIL  ${line}`);
console.log(
  `tests: ${passed.size} different tests passed, ${failed.size} failed; ${count} parts, ${((Date.now() - started) / 1000).toFixed(0)} s`,
);
process.exit(failed.size > 0 || broken ? 1 : 0);
