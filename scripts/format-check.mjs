/**
 * Checks the title and the text of a pull request, and the text of an issue, before a person or an agent reviews them.
 *
 *   node scripts/format-check.mjs pr                      reads PR_TITLE, PR_BODY, PR_DRAFT and PR_AUTHOR (CI)
 *   node scripts/format-check.mjs pr <file> "<title>"     the same for a draft of the text in a file
 *   node scripts/format-check.mjs issue <kind> <file>     kind: bug, task or finding
 *
 * The rules for people are in `.github/CONTRIBUTING.md`. The text comes from anybody: it is only read, never run.
 */
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const TYPES = "build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test";
const TITLE = new RegExp(`^(${TYPES})(\\([a-z0-9,-]+\\))?!?: \\S`);
const RELEASE_TITLE = /^release: \d+\.\d+\.\d+$/;
const MAX_TITLE = 100;
const BOTS = new Set(["dependabot[bot]"]);

export const PR_SECTIONS = [
  "What and why",
  "Where to look",
  "How it was checked",
  "Checklist",
];
/** The lines of "How it was checked" that always need an answer. */
export const PR_ANSWERS = [
  "Commit checked",
  "Test that fails without the change",
  "Tested in the game",
  "Memory",
  "Not checked",
];
export const ISSUE_SECTIONS = {
  bug: ["What happens", "What should happen", "Steps", "Version", "Done when"],
  task: ["Why", "What changes", "Out of scope", "Done when"],
  finding: [
    "Severity",
    "Where",
    "What goes wrong",
    "What should happen",
    "Proof",
    "Done when",
  ],
};
export const SEVERITIES = ["critical", "major", "minor"];

/** The text without HTML comments: the hints of a template are not an answer. An unclosed comment hides the rest. */
function withoutComments(text) {
  let out = "";
  let at = 0;
  for (;;) {
    const start = text.indexOf("<!--", at);
    if (start < 0) return out + text.slice(at);
    out += text.slice(at, start);
    const end = text.indexOf("-->", start + 4);
    if (end < 0) return out;
    at = end + 3;
  }
}

/** Map of each heading (level 2 or 3) to its text. Headings inside a code block do not count. */
export function sectionsOf(body) {
  const sections = new Map();
  let current = null;
  let fence = null;
  for (const line of withoutComments(body.replace(/\r\n/g, "\n")).split("\n")) {
    const mark = /^\s*(`{3,}|~{3,})/.exec(line)?.[1] ?? null;
    if (mark && fence === null) fence = mark;
    else if (mark && mark[0] === fence[0] && mark.length >= fence.length)
      fence = null;
    const heading =
      fence === null && !mark ? /^#{2,3} +(.+?) *$/.exec(line) : null;
    if (heading) {
      current = heading[1];
      if (!sections.has(current)) sections.set(current, "");
    } else if (current !== null) {
      sections.set(current, `${sections.get(current)}${line}\n`);
    }
  }
  return sections;
}

function isEmpty(text) {
  const plain = text.trim();
  return plain === "" || /^(_no response_|tbd|todo|\.{3}|-)$/i.test(plain);
}

function missingSections(sections, names) {
  const problems = [];
  for (const name of names) {
    if (!sections.has(name)) problems.push(`the section "${name}" is missing`);
    else if (isEmpty(sections.get(name)))
      problems.push(`the section "${name}" is empty`);
  }
  return problems;
}

export function checkTitle(title) {
  if (RELEASE_TITLE.test(title)) return [];
  const problems = [];
  if (!TITLE.test(title))
    problems.push(
      `the title is not "type(scope): summary" with a type of ${TYPES.replaceAll("|", ", ")}`,
    );
  if (title.length > MAX_TITLE)
    problems.push(
      `the title has ${title.length} characters, the limit is ${MAX_TITLE}`,
    );
  return problems;
}

export function checkPullRequest({ title, body, draft = false, author = "" }) {
  if (BOTS.has(author)) return [];
  const problems = checkTitle(title);
  if (RELEASE_TITLE.test(title)) return problems;

  const sections = sectionsOf(body);
  problems.push(...missingSections(sections, PR_SECTIONS));

  const why = sections.get("What and why") ?? "";
  if (!/(^|[^\w&])#\d+\b/.test(why) && !/^No issue: \S/m.test(why)) {
    problems.push(
      '"What and why" names no issue: write "Closes #N", "Refs #N" or "No issue: <reason>"',
    );
  }
  const checked = sections.get("How it was checked") ?? "";
  for (const name of PR_ANSWERS) {
    const line = checked.split("\n").find((l) => l.startsWith(`- ${name}:`));
    if (line === undefined)
      problems.push(`"How it was checked" has no line "- ${name}:"`);
    else if (isEmpty(line.slice(name.length + 3)))
      problems.push(`"${name}" has no answer`);
  }
  const checklist = sections.get("Checklist") ?? "";
  if (sections.has("Checklist") && !/^- \[[ xX]\] /m.test(checklist))
    problems.push("the checklist has no items");
  // A draft may still have open items. A pull request that asks for a review has none, or says why one does not apply.
  if (!draft) {
    for (const line of checklist.split("\n")) {
      if (/^- \[ \] /.test(line) && !/ n\/a: \S/i.test(line)) {
        problems.push(
          `open item: "${line.slice(6).trim()}" (tick it, or end it with "n/a: <reason>")`,
        );
      }
    }
  }
  return problems;
}

export function checkIssue({ kind, body }) {
  const names = Object.hasOwn(ISSUE_SECTIONS, kind)
    ? ISSUE_SECTIONS[kind]
    : null;
  if (!names)
    return [
      `unknown kind "${kind}": use ${Object.keys(ISSUE_SECTIONS).join(", ")}`,
    ];
  const sections = sectionsOf(body);
  const problems = missingSections(sections, names);
  if (kind === "finding" && !isEmpty(sections.get("Severity") ?? "")) {
    const severity = sections.get("Severity").trim().toLowerCase();
    if (
      !SEVERITIES.some((s) => severity === s || severity.startsWith(`${s}:`))
    ) {
      problems.push(`"Severity" starts with one of: ${SEVERITIES.join(", ")}`);
    }
  }
  if (
    kind === "finding" &&
    !isEmpty(sections.get("Where") ?? "") &&
    !/[\w/.-]+\.\w+:\d+/.test(sections.get("Where"))
  ) {
    problems.push('"Where" names no file and line (path/file.lua:123)');
  }
  return problems;
}

function main([mode, ...args]) {
  let problems;
  if (mode === "pr" && args.length === 0) {
    const {
      PR_TITLE = "",
      PR_BODY = "",
      PR_DRAFT = "false",
      PR_AUTHOR = "",
    } = process.env;
    problems = checkPullRequest({
      title: PR_TITLE,
      body: PR_BODY,
      draft: PR_DRAFT === "true",
      author: PR_AUTHOR,
    });
  } else if (mode === "pr" && args.length === 2) {
    problems = checkPullRequest({
      title: args[1],
      body: readFileSync(args[0], "utf8"),
    });
  } else if (mode === "issue" && args.length === 2) {
    problems = checkIssue({
      kind: args[0],
      body: readFileSync(args[1], "utf8"),
    });
  } else {
    console.error(
      'usage: format-check.mjs pr [<file> "<title>"] | issue <bug|task|finding> <file>',
    );
    return 2;
  }
  for (const problem of problems) console.error(`FAIL  ${problem}`);
  if (problems.length > 0) {
    console.error(
      `format: ${problems.length} problem(s). The format is in .github/CONTRIBUTING.md.`,
    );
    return 1;
  }
  console.log("format: ok");
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
  process.exitCode = main(process.argv.slice(2));
