<p align="center">
  <a href="https://agioah.com"><img src="assets/banner.png" alt="Agio: all your gold, in one addon for World of Warcraft: Forever"></a>
</p>

<h1 align="center">Agio</h1>

<p align="center">
  <a href="https://github.com/Agioah/agio-addon/actions/workflows/ci.yml"><img src="https://github.com/Agioah/agio-addon/actions/workflows/ci.yml/badge.svg?branch=dev" alt="CI"></a>
  <a href="https://github.com/Agioah/agio-addon/releases"><img src="https://img.shields.io/github/v/release/Agioah/agio-addon?include_prereleases&color=dca77f" alt="Latest release"></a>
  <a href="https://www.curseforge.com/wow/addons/agio"><img src="https://img.shields.io/badge/CurseForge-Agio-f16436" alt="CurseForge"></a>
  <a href="../LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-dca77f" alt="GPL-3.0 license"></a>
</p>

An addon for World of Warcraft: Forever that brings the auction house, mail, professions, farming and accounting into one
place, in Spanish and English. Every action needs your click.

![The Buy tab of the auction house](assets/screenshot-buy.png)

|                                                   |                                                 |
| ------------------------------------------------- | ----------------------------------------------- |
| ![Professions](assets/screenshot-professions.png) | ![Accounting](assets/screenshot-accounting.png) |

## What it does

- **Auction house**: Buy, Sell, Sniper and My Auctions in one window, with shopping lists docked beside it.
- **Mail**: take all attachments and gold, and send items by rule to your alts.
- **Accounting**: what you earn and spend, with a gold chart.
- **Professions**: which crafts leave a profit, what materials they need and a craft queue.
- **Farm**: a loot tracker with the value of what you pick up.
- **Deals**, prices in the item tooltips, and Find item.
- **Your look**: three skins with their colours, and the ones other players share.

## Install it

From [CurseForge](https://www.curseforge.com/wow/addons/agio), or with the ZIP of the
[latest release](https://github.com/Agioah/agio-addon/releases): unpack it into `Interface/AddOns` of your game.

This repository is part of [Agio on GitHub](https://github.com/Agioah). Only its owner approves and publishes changes.

## Work on it

You need [mise](https://mise.jdx.dev). It installs the tools of `mise.toml`.

```sh
mise install            # the tools
mise run install        # the locked dependencies and the git hooks
mise run check          # every check that CI runs
mise run dev            # copies a development build into your game (set AGIO_WOW_DIR)
```

| Folder     | What it holds                                                                                           |
| ---------- | ------------------------------------------------------------------------------------------------------- |
| `addons/`  | The addon, one folder per module. `Agio_QA` is a development tool and is never released.                |
| `tests/`   | The offline tests, with invented data.                                                                  |
| `scripts/` | The checks, the package, the copy into the game and the release.                                        |
| `types/`   | The types of the game's API, for the Lua language server.                                               |
| `docs/`    | This page, the [changelog](CHANGELOG.md), the [releases](release.md) and how each part works (`spec/`). |

The rules for contributors and coding agents are in [AGENTS.md](../AGENTS.md); how to contribute is in
[CONTRIBUTING.md](../.github/CONTRIBUTING.md).

The visual design, the desktop app (Agio Sync) and the server are in projects of their own. Agio works without them.

## Report a problem

Use the forms in the [issues](https://github.com/Agioah/agio-addon/issues/new/choose) or the
[report page](https://agioah.com/report). Questions and ideas go in the
[discussions](https://github.com/Agioah/agio-addon/discussions). Security problems: see
[SECURITY.md](../.github/SECURITY.md).

## License

The code is open source under the [GPL-3.0 license](../LICENSE). The name "Agio", its logo and its pictures are not part of
it: see [trademarks.md](trademarks.md). The data and fonts of other projects are credited in
[third-party-notices.md](third-party-notices.md).

Agio is not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft and Blizzard are trademarks of
Blizzard Entertainment, Inc.
