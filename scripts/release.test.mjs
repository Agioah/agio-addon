import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  gameVersionIds,
  gameVersionNames,
  readRelease,
  releaseNotes,
  releaseType,
  tocField,
} from "./release.mjs";

test("the release type comes from the version", () => {
  assert.equal(releaseType("0.18.0"), "release");
  assert.equal(releaseType("0.18.0-beta2"), "beta");
  assert.equal(releaseType("1.0.0-alpha1"), "alpha");
  assert.throws(() => releaseType("0.18"));
});

test("an interface number is a game version", () => {
  assert.deepEqual(gameVersionNames("16001"), ["1.60.1"]);
  assert.deepEqual(gameVersionNames("16001, 16002"), ["1.60.1", "1.60.2"]);
  assert.throws(() => gameVersionNames(""));
});

test("only a Forever game version is accepted", () => {
  const list = [
    { id: 1, gameVersionTypeID: 5, name: "1.60.1" },
    { id: 2, gameVersionTypeID: 88568, name: "1.60.1" },
  ];
  assert.deepEqual(gameVersionIds(["1.60.1"], list), [2]);
  assert.throws(() => gameVersionIds(["1.60.9"], list));
});

test("the notes are the section of the version; a missing or empty one stops the release", () => {
  const log =
    "# Changelog\n\n## 1.1.0\n\n- New\n\n## 1.0.0 (old)\n\n- Old\n\n## 0.9.0\n";
  assert.equal(releaseNotes(log, "1.1.0"), "- New");
  assert.equal(releaseNotes(log, "1.0.0"), "- Old");
  assert.throws(() => releaseNotes(log, "1.1"));
  assert.throws(() => releaseNotes(log, "0.9.0"));
});

test("this repository can be released: version, project and notes, and every module has the same version", () => {
  const release = readRelease();
  const addons = fileURLToPath(new URL("../addons", import.meta.url));
  for (const module of readdirSync(addons, { withFileTypes: true })) {
    if (!module.isDirectory()) continue;
    const toc = readFileSync(
      join(addons, module.name, `${module.name}.toc`),
      "utf8",
    );
    assert.equal(tocField(toc, "Version"), release.version, module.name);
  }
});

test("the changelog names no issue or pull request: each line explains itself to a player", () => {
  const log = readFileSync(
    new URL("../docs/CHANGELOG.md", import.meta.url),
    "utf8",
  );
  // "#" and up to five digits is an issue or a pull request, and so is a link to /issues/ or /pull/. A hex colour
  // such as #1a2b3c is not matched (its digits are followed by letters), nor is one of six digits.
  const reference = /(?<![\w&])#\d{1,5}(?!\w)|\/(?:issues|pull)\//;
  const lines = log
    .split(/\r?\n/)
    .map((line, i) => ({ number: i + 1, text: line.trim() }))
    .filter(({ text }) => reference.test(text))
    .map(({ number, text }) => `line ${number}: ${text}`);
  assert.equal(
    lines.length,
    0,
    `docs/CHANGELOG.md names an issue or a pull request:\n${lines.join("\n")}`,
  );
});
