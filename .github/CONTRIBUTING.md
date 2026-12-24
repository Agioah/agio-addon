# Contributing

Thank you for helping. This is Agio, an addon for World of Warcraft: Forever. The folders are explained in
`docs/README.md`.

## How to run it

```sh
mise install        # the tools of mise.toml
mise run install    # the locked dependencies and the git hooks
mise run check      # every check, the same as CI
mise run dev        # copies a development build into your game
```

`mise run dev` needs the environment variable `AGIO_WOW_DIR` with the `Interface/AddOns` folder of your game. The scripts
that copy and package use PowerShell 7 (`pwsh`), on any system.

## What is accepted

- Fixes for bugs and for wrong texts, in Spanish and in English. Every visible text has both versions.
- Documentation and tests.
- Ideas, through the issue form or the discussions. Discuss a larger change in an issue before you write it.

Only the owner validates design. A change to how a window looks or behaves is not merged without the owner's approval.

## Rules

- Open a pull request against `dev`, in a branch of its own, one change per pull request.
- Read `AGENTS.md`: it holds the rules of the code. The tests check most of them.
- Commits and pull requests in English, following Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`, ...).
- A change of behaviour comes with its test. Say in the pull request what you tested in the game.
- Never add a key, a token, an e-mail, a personal path, a character name or a real SavedVariables file.
- Code or data of another project: say where it comes from and its license.
- Do not skip the hooks (`--no-verify`). Fix what they report.

What you send is published under the license of the project, GPL-3.0.

## Reporting

Bugs and wrong prices: the issue forms, or <https://agioah.com/report>. Security problems: see `SECURITY.md`.
