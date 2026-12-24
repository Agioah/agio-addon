// The release of the addon, used by .github/workflows/release.yml.
//
//   node scripts/release.mjs info              the version, its release type and its notes (writes $GITHUB_OUTPUT)
//   node scripts/release.mjs upload <zip>      uploads the ZIP to CurseForge
//   node scripts/release.mjs upload <zip> --dry-run    the same without sending the file
//
// The upload reads the token from CURSEFORGE_API_TOKEN and never prints it. Logs are JSON lines.
import { appendFileSync, readFileSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = fileURLToPath(new URL("..", import.meta.url));
const API = "https://wow.curseforge.com/api";
/** The game version type of World of Warcraft: Forever in CurseForge. Other clients can share a version name. */
const FOREVER_TYPE = 88568;

/** The value of a `## Name: value` line of a TOC, or undefined. */
export function tocField(toc, name) {
  const line = toc
    .split(/\r?\n/)
    .find((l) => l.toLowerCase().startsWith(`## ${name.toLowerCase()}:`));
  return line?.slice(line.indexOf(":") + 1).trim();
}

/** CurseForge's release type of a version: 1.0.0, 1.0.0-beta2 or 1.0.0-alpha1. */
export function releaseType(version) {
  const match = /^\d+\.\d+\.\d+(?:-(alpha|beta)\d+)?$/.exec(version);
  if (!match) throw new Error(`Not a version of Agio: ${version}`);
  return match[1] ?? "release";
}

/** The names of the game versions of an `## Interface:` value: "16001" is 1.60.1. */
export function gameVersionNames(interfaceValue) {
  return interfaceValue.split(",").map((raw) => {
    const n = Number(raw.trim());
    if (!Number.isInteger(n) || n < 10000)
      throw new Error(`Not an interface number: ${raw}`);
    return `${Math.floor(n / 10000)}.${Math.floor(n / 100) % 100}.${n % 100}`;
  });
}

/** The ids of the game versions in CurseForge's list. Fails when one is missing: the file would have no version. */
export function gameVersionIds(names, list) {
  return names.map((name) => {
    const found = list.find(
      (v) => v.gameVersionTypeID === FOREVER_TYPE && v.name === name,
    );
    if (!found)
      throw new Error(`CurseForge has no Forever game version ${name}`);
    return found.id;
  });
}

/** The notes of a version: the text under its `## <version>` heading of the changelog. */
export function releaseNotes(changelog, version) {
  const lines = changelog.split(/\r?\n/);
  const start = lines.findIndex(
    (l) => l === `## ${version}` || l.startsWith(`## ${version} `),
  );
  if (start < 0)
    throw new Error(`docs/CHANGELOG.md has no section for ${version}`);
  const end = lines.findIndex((l, i) => i > start && l.startsWith("## "));
  const notes = lines
    .slice(start + 1, end < 0 ? undefined : end)
    .join("\n")
    .trim();
  if (!notes)
    throw new Error(`The section of ${version} in docs/CHANGELOG.md is empty`);
  return notes;
}

/** Everything the release needs, read from the repository. */
export function readRelease(root = ROOT) {
  const toc = readFileSync(join(root, "addons/Agio/Agio.toc"), "utf8");
  const version = tocField(toc, "Version");
  const projectId = tocField(toc, "X-Curse-Project-ID");
  if (!version || !/^\d+$/.test(projectId ?? ""))
    throw new Error("Agio.toc needs ## Version and ## X-Curse-Project-ID");
  return {
    version,
    projectId,
    type: releaseType(version),
    gameVersions: gameVersionNames(tocField(toc, "Interface") ?? ""),
    notes: releaseNotes(
      readFileSync(join(root, "docs/CHANGELOG.md"), "utf8"),
      version,
    ),
  };
}

function log(level, event, fields = {}) {
  console.log(
    JSON.stringify({
      time: new Date().toISOString(),
      level,
      event,
      component: "release",
      ...fields,
    }),
  );
}

async function request(path, token, options = {}) {
  const response = await fetch(`${API}${path}`, {
    ...options,
    headers: { "X-Api-Token": token },
    signal: AbortSignal.timeout(120_000),
  });
  const text = await response.text();
  if (!response.ok)
    throw new Error(
      `CurseForge answered ${response.status} to ${path}: ${text.slice(0, 500)}`,
    );
  return JSON.parse(text);
}

async function upload(zip, dryRun) {
  const token = process.env.CURSEFORGE_API_TOKEN;
  if (!token) throw new Error("CURSEFORGE_API_TOKEN is not set");
  const release = readRelease();
  const started = Date.now();
  const metadata = {
    changelog: release.notes,
    changelogType: "markdown",
    displayName: `Agio ${release.version}`,
    gameVersions: gameVersionIds(
      release.gameVersions,
      await request("/game/versions", token),
    ),
    releaseType: release.type,
  };
  const file = readFileSync(zip);
  const fields = {
    version: release.version,
    project: release.projectId,
    type: release.type,
    gameVersions: release.gameVersions,
    bytes: file.length,
  };
  if (dryRun) {
    log("info", "curseforge.dry_run", fields);
    return;
  }
  const form = new FormData();
  form.set("metadata", JSON.stringify(metadata));
  form.set(
    "file",
    new Blob([file], { type: "application/zip" }),
    basename(zip),
  );
  log("info", "curseforge.upload_started", fields);
  const answer = await request(
    `/projects/${release.projectId}/upload-file`,
    token,
    { method: "POST", body: form },
  );
  log("info", "curseforge.upload_finished", {
    ...fields,
    fileId: answer.id,
    durationMs: Date.now() - started,
  });
  if (process.env.GITHUB_OUTPUT)
    appendFileSync(process.env.GITHUB_OUTPUT, `file_id=${answer.id}\n`);
}

function info() {
  const release = readRelease();
  if (process.env.GITHUB_OUTPUT)
    appendFileSync(
      process.env.GITHUB_OUTPUT,
      `version=${release.version}\nprerelease=${release.type !== "release"}\n`,
    );
  if (process.env.RELEASE_NOTES_FILE)
    writeFileSync(process.env.RELEASE_NOTES_FILE, `${release.notes}\n`);
  log("info", "release.info", {
    version: release.version,
    type: release.type,
    gameVersions: release.gameVersions,
  });
}

if (resolve(process.argv[1] ?? "") === fileURLToPath(import.meta.url)) {
  const [command, zip] = process.argv.slice(2);
  try {
    if (command === "info") info();
    else if (command === "upload" && zip)
      await upload(zip, process.argv.includes("--dry-run"));
    else throw new Error("Usage: release.mjs info | upload <zip> [--dry-run]");
  } catch (error) {
    log("error", "release.failed", { command, stack: error.stack });
    process.exit(1);
  }
}
