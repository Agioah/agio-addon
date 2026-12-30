# Releases

The version is the `## Version` line of the TOC files, the same in every module: `0.18.0`, `0.18.0-beta2` or
`0.18.0-alpha1`. The suffix decides the release type in CurseForge.

## Steps

1. In a pull request to `dev`: change the version in every TOC and in `addons/Agio/Core/Init.lua`, and write its section in
   [CHANGELOG.md](CHANGELOG.md). `mise run test:scripts` fails when one of them is missing.
2. Test the version in the game (`mise run deploy:release`).
3. The owner opens a pull request from `dev` to `prod` and merges it with a merge commit.
4. `release.yml` starts by itself:
   - it runs every check, builds the ZIP and signs where it was built (GitHub attestation);
   - it waits for the owner's approval in the `production` environment;
     while it waits, the owner tests in the game the very ZIP of that run (its `package` artifact), and approves it only then;
   - it uploads the ZIP to CurseForge with the notes of the version, and publishes the same file as a GitHub release.
5. CurseForge reviews the file before players see it.

A version that already has a GitHub release is not published again: a merge into `prod` without a new version only runs
the checks.

## If it fails

The GitHub release stays as a draft until the end, and the draft notes the CurseForge file once it is uploaded. Run the
failed job again: a file that CurseForge already has is not sent twice. If the upload itself was cut off, look at the
files of the project in CurseForge before you run it again.

## Settings it needs

- the environment `production` of the repository: only the branch `prod`, with the owner as reviewer, and the secret
  `CURSEFORGE_API_TOKEN` (an author token of CurseForge);
- the repository variable `PUBLISH_ENABLED` with the value `true`. Any other value stops the release after the checks.

The project of CurseForge is the `## X-Curse-Project-ID` line of `addons/Agio/Agio.toc`.

## Check a downloaded file

```sh
gh attestation verify Agio-0.18.0.zip --repo Agioah/agio-addon
```

## Who can change what

- `dev` is the default branch: every change arrives there by pull request, squashed into one commit.
- `prod` is what players get. It changes only through a pull request from `dev`, merged with a merge commit.
- Both need the `Check` job green, the approval of the owner (`.github/CODEOWNERS`) and every conversation resolved. A
  force push or a delete is refused, and a published tag cannot be moved.
- Only the owner has write access. Anybody can propose a change from a fork; its workflows wait for the owner's approval,
  with a read-only token and no secrets.
- Workflows use only GitHub's own actions and `jdx/mise-action`, pinned to a commit.
