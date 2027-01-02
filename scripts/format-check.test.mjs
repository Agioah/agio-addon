/** Tests of `format-check.mjs`: the format of pull requests and issues. Run with `mise run test:scripts`. */
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  ISSUE_SECTIONS,
  PR_ANSWERS,
  PR_SECTIONS,
  checkIssue,
  checkPullRequest,
  checkTitle,
  sectionsOf,
} from "./format-check.mjs";

const read = (path) =>
  readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const TEMPLATE = read(".github/pull_request_template.md");
const BODY = `## What and why

The list drops sold lots. Closes #12

## Where to look

SniperEngine.lua, the answer of another view.

## How it was checked

- Commit checked: 1a2b3c4, 4116 passed
- Test that fails without the change: "Sniper: a sold lot leaves"
- Tested in the game: not yet, open the Sniper and buy a lot
- Memory: does not apply
- Not checked: the neutral house

## Checklist

- [x] No key
- [ ] Every visible text has its versions n/a: no text changed
`;
const pr = (change) =>
  checkPullRequest({ title: "fix(ah): drop sold lots", body: BODY, ...change });

describe("title", () => {
  it("accepts Conventional Commits and a release", () => {
    for (const t of [
      "fix: x",
      "feat(ah)!: x",
      "chore(deps-dev): bump x",
      "release: 0.19.0",
    ])
      assert.deepEqual(checkTitle(t), [], t);
  });
  it("refuses another form, an unknown type and a long one", () => {
    for (const t of [
      "",
      "Fix the list",
      "fix:x",
      "feature: x",
      "release: next",
      `fix: ${"x".repeat(100)}`,
    ]) {
      assert.equal(checkTitle(t).length, 1, t);
    }
  });
});

describe("pull request", () => {
  it("accepts a complete text, also with Windows line ends", () => {
    assert.deepEqual(pr(), []);
    assert.deepEqual(pr({ body: BODY.replaceAll("\n", "\r\n") }), []);
  });
  it("refuses the template as it comes, and an empty text", () => {
    const untouched = pr({ body: TEMPLATE });
    for (const name of PR_SECTIONS.slice(0, 2))
      assert.ok(untouched.includes(`the section "${name}" is empty`), name);
    for (const name of PR_ANSWERS)
      assert.ok(untouched.includes(`"${name}" has no answer`), name);
    assert.ok(pr({ body: "" }).length >= PR_SECTIONS.length);
  });
  it("needs each section, each answer and an issue", () => {
    for (const name of PR_SECTIONS)
      assert.ok(
        pr({ body: BODY.replace(`## ${name}`, "## Other") }).length > 0,
        name,
      );
    for (const name of PR_ANSWERS) {
      assert.deepEqual(pr({ body: BODY.replace(`- ${name}:`, "- Other:") }), [
        `"How it was checked" has no line "- ${name}:"`,
      ]);
    }
    assert.equal(pr({ body: BODY.replace("Closes #12", "") }).length, 1);
    assert.deepEqual(
      pr({ body: BODY.replace("Closes #12", "\nNo issue: a typing error") }),
      [],
    );
  });
  it("lets only a draft have open items", () => {
    const body = BODY.replace("- [x] No key", "- [ ] No key");
    assert.equal(pr({ body }).length, 1);
    assert.deepEqual(pr({ body, draft: true }), []);
  });
  it("skips the text of a release and of the dependency bot", () => {
    assert.deepEqual(pr({ title: "release: 0.19.0", body: "" }), []);
    assert.deepEqual(
      pr({ title: "Bump x from 1 to 2", body: "", author: "dependabot[bot]" }),
      [],
    );
  });
});

describe("sections", () => {
  it("ignores comments and the headings of a code block", () => {
    const sections = sectionsOf(
      "## A\n<!-- ## B\n -->\n```md\n## C\n```\n### D\ntext\n<!-- open\n## E",
    );
    assert.deepEqual([...sections.keys()], ["A", "D"]);
  });
});

describe("issue", () => {
  const finding = ISSUE_SECTIONS.finding.map((name) => {
    const text =
      { Severity: "major", Where: "addons/Agio/Core/File.lua:12 at 1a2b3c4" }[
        name
      ] ?? "text";
    return `### ${name}\n\n${text}\n`;
  });
  it("accepts a complete finding and needs each part", () => {
    assert.deepEqual(
      checkIssue({ kind: "finding", body: finding.join("\n") }),
      [],
    );
    for (let i = 0; i < finding.length; i++) {
      assert.equal(
        checkIssue({
          kind: "finding",
          body: finding.toSpliced(i, 1).join("\n"),
        }).length,
        1,
        ISSUE_SECTIONS.finding[i],
      );
    }
  });
  it("needs a known severity, a file with its line and a known kind", () => {
    assert.equal(
      checkIssue({
        kind: "finding",
        body: finding.join("\n").replace("major", "high"),
      }).length,
      1,
    );
    assert.equal(
      checkIssue({
        kind: "finding",
        body: finding.join("\n").replace("File.lua:12", "File.lua"),
      }).length,
      1,
    );
    assert.equal(checkIssue({ kind: "constructor", body: "" }).length, 1);
  });
  it("has the same names as the forms", () => {
    for (const [kind, file] of [
      ["task", "task"],
      ["finding", "review_finding"],
    ]) {
      const form = read(`.github/ISSUE_TEMPLATE/${file}.yml`);
      for (const name of ISSUE_SECTIONS[kind])
        assert.ok(form.includes(`      label: ${name}\n`), `${file}: ${name}`);
    }
  });
});

describe("command", () => {
  const run = (env, args = ["pr"]) =>
    spawnSync(
      process.execPath,
      [fileURLToPath(new URL("format-check.mjs", import.meta.url)), ...args],
      { env, encoding: "utf8" },
    );
  it("ends with an error when something is missing", () => {
    assert.equal(run({ PR_TITLE: "fix: x", PR_BODY: BODY }).status, 0);
    assert.equal(run({ PR_TITLE: "fix: x", PR_BODY: "" }).status, 1);
    assert.equal(run({}, ["other"]).status, 2);
  });
});
