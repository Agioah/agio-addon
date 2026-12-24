/**
 * Tests of the privacy check (`privacy-check.mjs`): the rules, the exact fixtures, and the script run in a temporary git
 * repository. Every private-looking value here is synthetic. The values are joined at run time, so this file does not
 * contain the text it looks for and the check stays clean on it.
 *
 * Run with `mise run privacy:test` (or `node --test tools/privacy-check.test.mjs`).
 */
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { after, describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  ALLOWED_FIXTURES,
  isAllowedFixture,
  isBinary,
  isPlaceholderEmail,
  scanText,
} from "./privacy-check.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const SCRIPT = join(HERE, "privacy-check.mjs");

/** Synthetic owner-like paths, assembled so that no literal in this file matches the rule. */
const OWNER_PATHS = [
  ["C:", "\\Users\\player\\Games\\x.lua"].join(""),
  ["X:", "/Github/Personal/repo"].join(""),
  ["D:", "\\BattleNet\\World of Warcraft"].join(""),
];

/**
 * Joins IPv4 octets, so the address text is not a literal in this file.
 *
 * @param {...string} octets The four octets.
 * @returns {string} The dotted address.
 */
function ip(...octets) {
  return octets.join(".");
}

/** Temporary repositories and folders made by the script tests, removed at the end. */
const made = [];
after(() => {
  for (const dir of made) {
    rmSync(dir, { recursive: true, force: true });
  }
});

/**
 * Runs the script in a folder, the way `mise run privacy:check` does.
 *
 * @param {string} cwd The folder to run in.
 * @returns {{ status: number | null, stdout: string }} The exit code and the standard output.
 */
function runScript(cwd) {
  const result = spawnSync(process.execPath, [SCRIPT], {
    cwd,
    encoding: "utf8",
  });
  return { status: result.status, stdout: result.stdout };
}

/**
 * Makes a temporary git repository with the given files, all of them staged, so `git ls-files` lists them.
 *
 * @param {Record<string, string | Buffer>} files The file name and its content.
 * @returns {string} The folder.
 */
function makeRepo(files) {
  const dir = mkdtempSync(join(tmpdir(), "agio-privacy-"));
  made.push(dir);
  spawnSync("git", ["init", "-q"], { cwd: dir });
  for (const [name, content] of Object.entries(files)) {
    writeFileSync(join(dir, name), content);
  }
  spawnSync("git", ["add", "-A"], { cwd: dir });
  return dir;
}

describe("owner-like absolute paths", () => {
  it("finds a drive, then Users, Github or BattleNet, with either slash", () => {
    for (const value of OWNER_PATHS) {
      const findings = scanText("a.lua", `x = "${value}"`);
      assert.deepEqual(
        findings.map((finding) => finding.rule),
        ["owner-path"],
        `${value} should be found once, as an owner-like path`,
      );
    }
  });

  it("does not find other drive folders", () => {
    assert.deepEqual(
      scanText("a.md", "X:\\Reports\\agio and E:\\Juegos\\World of Warcraft"),
      [],
    );
  });
});

describe("private addresses and hosts", () => {
  it("finds private IPv4 addresses in every private range", () => {
    for (const address of [
      ip("10", "0", "0", "1"),
      ip("172", "16", "0", "1"),
      ip("172", "31", "255", "1"),
      ip("192", "168", "1", "10"),
      ip("100", "64", "0", "1"),
      ip("100", "127", "0", "1"),
    ]) {
      assert.equal(
        scanText("a.txt", `host ${address}`).length,
        1,
        `${address} should be found`,
      );
    }
  });

  it("does not find public addresses or addresses next to the private ranges", () => {
    for (const address of [
      ip("8", "8", "8", "8"),
      ip("172", "32", "0", "1"),
      ip("172", "15", "0", "1"),
      ip("100", "63", "0", "1"),
      ip("100", "128", "0", "1"),
      ip("192", "169", "1", "1"),
      ip("110", "0", "0", "1"),
      ip("1", "192", "168", "1"),
      ip("10", "0", "0"),
    ]) {
      assert.deepEqual(
        scanText("a.txt", `host ${address}`),
        [],
        `${address} should not be found`,
      );
    }
  });

  it("finds a tailnet host name, and not a longer word", () => {
    assert.equal(
      scanText("a.txt", `server ${["box", ".ts", ".net"].join("")}`).length,
      1,
    );
    assert.deepEqual(
      scanText("a.txt", "the ts.network site and ts.net-ish words"),
      [],
    );
  });

  it("finds a Linux home folder path, and not a word that starts with home", () => {
    assert.equal(
      scanText("a.sh", `cd ${["/home", "/player", "/"].join("")}app`).length,
      1,
    );
    assert.deepEqual(scanText("a.sh", "cd /homework/ and cd /home/"), []);
  });
});

describe("e-mail addresses", () => {
  it("finds a personal address", () => {
    assert.equal(
      scanText("a.txt", `contact ${["player", "@", "gmail.com"].join("")}`)
        .length,
      1,
    );
  });

  it("allows example domains, no-reply addresses and file names", () => {
    for (const value of [
      "player@example.com",
      "a@example.org",
      "a@mail.example.test",
      "noreply@github.com",
      "41898282+x[bot]@users.noreply.github.com",
      "128x128@2x.png",
      "logo@2x.svg",
    ]) {
      assert.equal(
        isPlaceholderEmail(value),
        true,
        `${value} should be allowed`,
      );
      assert.deepEqual(scanText("a.txt", value), []);
    }
  });

  it("does not match npm scopes or Go versions", () => {
    assert.deepEqual(scanText("a.txt", "@types/node and pkg@v1.2.3"), []);
  });
});

describe("findings", () => {
  it("names the file, the line and the rule, and never the value", () => {
    const text = `first line\nsecond ${OWNER_PATHS[0]}\nthird ${ip("192", "168", "0", "9")}`;
    const findings = scanText("docs/a.md", text);
    assert.deepEqual(findings, [
      { file: "docs/a.md", line: 2, rule: "owner-path" },
      { file: "docs/a.md", line: 3, rule: "private-ipv4" },
    ]);
    assert.equal(JSON.stringify(findings).includes(OWNER_PATHS[0]), false);
  });

  it("skips binary files", () => {
    assert.equal(isBinary(Buffer.from([0x41, 0x00, 0x42])), true);
    assert.equal(isBinary(Buffer.from("text only", "utf8")), false);
  });
});

describe("allowed fixtures", () => {
  it("names a file and a reason for every fixture, and allows it only there", () => {
    for (const fixture of ALLOWED_FIXTURES) {
      assert.ok(fixture.file.length > 0);
      assert.ok(fixture.reason.length >= 20, `${fixture.file} needs a reason`);
      assert.equal(isAllowedFixture(fixture.file, fixture.value), true);
      assert.equal(
        isAllowedFixture("elsewhere/other.txt", fixture.value),
        false,
      );
    }
  });
});

describe("the script in a git repository", () => {
  it("prints the file and line of a finding, hides the value, and exits 1", () => {
    const dir = makeRepo({
      "clean.txt": "nothing private here\n",
      "leak.txt": `first\nsecond ${OWNER_PATHS[0]}\n`,
      "picture.bin": Buffer.concat([
        Buffer.from([0x00]),
        Buffer.from(OWNER_PATHS[1]),
      ]),
    });
    const result = runScript(dir);
    assert.equal(result.status, 1);
    assert.match(result.stdout, /^leak\.txt:2: owner-like absolute path/m);
    assert.equal(result.stdout.includes(OWNER_PATHS[0]), false);
    assert.equal(
      result.stdout.includes("picture.bin"),
      false,
      "binary files are skipped",
    );
    assert.equal(result.stdout.includes("clean.txt"), false);
  });

  it("exits 0 when nothing is found", () => {
    const dir = makeRepo({ "clean.txt": "nothing private here\n" });
    const result = runScript(dir);
    assert.equal(result.status, 0);
    assert.match(result.stdout, /no finding in 1 tracked text file/);
  });

  it("exits 2 when the folder is not a git repository", () => {
    const dir = mkdtempSync(join(tmpdir(), "agio-privacy-plain-"));
    made.push(dir);
    assert.equal(runScript(dir).status, 2);
  });
});
