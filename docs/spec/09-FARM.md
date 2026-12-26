# 09 - Farm Session (`Agio_Farm`)

## Scope

`Agio_Farm` is the optional farm addon of the suite (`Agio_Farm/Agio_Farm.toc`, `## Dependencies: Agio`). It tracks the
player's own loot and money while a session runs and values the loot on Agio prices only. It is switched on and off directly by the
module power button of the configuration window, which disables or enables the addon `Agio_Farm` in the WoW addon list and shows
the pulsing **Reload UI** button in the footer so the player can reload when ready. The addon is the module's only switch: no preference turns the tracker off
(the former `farmEnabled` and `farmAccountingMode` keys are removed, see "Accounting"). Files:

- `Core/FarmSession.lua`: `Agio.FarmSession`, the session state, the snapshot kept across a logout, the valuation and the `/agio farm` subcommand.
- `Core/FarmHistory.lua`: `Agio.FarmHistory`, the archive of the ended sessions (`AgioFarmDB`, see "Archive").
- `Core/LootFeed.lua`: `Agio.LootFeed`, the reader of the player's own loot (event `LOOT_RECORDED`).
- `Core/LootAlert.lua`: `Agio.LootAlert`, the valuable loot alert (its sound and gate, see "Valuable loot alert").
- `UI/FarmWidget.lua`: `Agio.FarmWidget`, the widget window.
- `UI/PriciestAnim.lua`: `Agio.PriciestAnim`, the animation of the most valuable line of the widget (see "The animation").
- `Core/Sounds.lua`: `Agio.Sounds`, the curated sound catalog of the alert and of its sound picker (see "Sounds" in `docs/spec/01-CORE-API.md`).
- `UI/ConfigFarmPage.lua`: the Farm page of the configuration window, with the sound picker.
- `UI/FarmTab.lua`: the Farm tab of the accounting Dashboard.

The loot feed is in this addon too; its behaviour is documented in `docs/spec/01-CORE-API.md`. The subcommand
registry (`Agio.RegisterSlashCommand`) and the local calendar (`Agio.LocalTime`) are core pieces, documented there as well. The
Farm tab of the accounting Dashboard is in `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, and so are the Farm page of the
configuration window (`Agio_Farm/UI/ConfigFarmPage.lua`) and the Quality of life page (in the core). Farmed loot is not recorded in the core accounting (see "Accounting").

- **Guided tour:** the Farm widget and the Farm tab of the Dashboard share one tour state (`Tour.ShareState`). Each starts by itself once after the welcome is finished and can be run again from the title bar `?` button; see "Guided tour" in `01-CORE-API.md`.

## Preferences

| Key                      | Default                  | Page                       | Effect                                                                                                                                                                                                                                                                                                                             |
| ------------------------ | ------------------------ | -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `farmValueMode`          | `best`                   | Farm                       | Valuation of every item (see "Item values"). A change values every stored item again.                                                                                                                                                                                                                                              |
| `farmGreyAtVendor`       | `true`                   | Farm                       | Values a grey (poor quality) item at the NPC vendor price whatever `farmValueMode` is ("Valorar los objetos grises a precio de vendedor"). Off: grey items follow the value mode. See "Item values". |
| `farmWindowAlpha`        | `1.0`                    | Farm                       | Opacity of the widget, from `0.3` to `1.0` in steps of `0.05` (30% to 100% on the slider). Applied at show and live.                                                                                                                                                                                                               |
| `farmAutoStart`          | `false`                  | Farm                       | Starts a session from idle by itself: at the first `PLAYER_ENTERING_WORLD` of the client run (after the saved snapshot is restored or archived), and when the preference is turned on in game while no session runs. A session that exists is never replaced. Turning it off stops nothing. See "Session start by the preference". |
| `farmLootAlertEnabled`   | `true`                   | Farm, "LOOT ALERT" section | Alerts (sound, and the animation of the most valuable line) when a looted item stack is worth more than the threshold, while the session records. On by default. See "Valuable loot alert".                                                                                                                                        |
| `farmLootAlertThreshold` | `500000` (50 gold)       | Farm, "LOOT ALERT" section | The value, in copper, above which the stack plays the sound (strictly more). Whole copper, from `0` to `1000000000`. Edited with the gold, silver and copper fields.                                                                                                                                                               |
| `farmLootAlertAnim`      | `pulse`                  | Farm, "LOOT ALERT" section | The animation of the most valuable line of the farm widget when it shows a new item above the threshold: `pulse`, `flash`, `rise` or `none` (sound only). A value that is not in the list reads as `pulse`, and a saved `still` is moved to `none` once. See "The animation".                                                      |
| `farmLootAlertSound`     | `LOOT_WINDOW_COIN_SOUND` | Farm, "LOOT ALERT" section | The curated sound the alert plays, by its SOUNDKIT name (see "Sounds" in `docs/spec/01-CORE-API.md`). A name that is not in the curated list reads as the default.                                                                                                                                                                |

The Farm page has no switch of its own: the module power button switches the addon `Agio_Farm`. With the module off the page shows the
disabled banner, so the valuation and the window controls are not reachable then. The module has no preference: while the addon
is loaded the tracker runs, the loot feed listens and the Farm tab is in the Dashboard; with the addon off no farm code runs.

The session is state, not a preference: `AgioFarmDB.farmSession` (see "Clock and persistence"). The widget keeps its own layout
state under `windowLayout.farmWidget`. Only the configuration window writes the preferences; the widget writes its own
layout state only.

## Session states and API

States (`Agio.Enums.FarmState`): `idle`, `running`, `paused`. A session is the stored model; there is one at a time.

| Call                          | From      | To        | Refused with                                        |
| ----------------------------- | --------- | --------- | --------------------------------------------------- |
| `FarmSession.Start(reason)`   | `idle`    | `running` | `not_idle`                                          |
| `FarmSession.Pause()`         | `running` | `paused`  | `not_running`                                       |
| `FarmSession.Resume()`        | `paused`  | `running` | `not_paused`                                        |
| `FarmSession.Reset()`         | any       | `idle`    | never refused                                       |
| `FarmSession.Remove(itemKey)` | any       | unchanged | returns `false` when the item is not in the session |

- `Start` replaces the stored model with an empty one, so a new session starts at zero. `reason` is `user` (default, `/agio farm start`)
  or `auto` (the preference `farmAutoStart`); it is only logged.
- `Reset` archives the session in `Agio.FarmHistory` (`Append`) before it clears the totals, items and clock, when the state is
  `running` or `paused` and its total (money plus items value) is above 0 copper. An idle tracker, or one that only counted
  time or zero-value items, archives nothing; `FarmHistory.Append` refuses a zero-value session too. The archive holds the
  start time (`startedAt`, or the elapsed time before now when the start is missing), the end time, the running seconds,
  money, items value, total, item count, the logged-in character (`Agio.Characters`: key, name, realm, class) and every item
  with its quantity and copper value.
- `Remove` drops one item from the totals. No window calls it.
- `Revalue()` values every item again with the current mode. `GetState()`, `IsListening()` (the loot feed's client listeners are
  registered, which is true from ready on) and `GetSnapshot()` (the summary of the session, plain data) are reads.

## Session state

The live session is kept in memory: one session at a time, with `state`, `accumulated` (running seconds already counted),
`runStart` (epoch while running), `startedAt`, `id`, `money` (copper), `items` (a map from item key to
`{ link, qty, unitValue, source, name, icon, quality }`) and `recent` (the last 10 looted entries, `{ itemKey, qty, at }`).
Nothing is written to the saved variables while it runs. It is saved as a snapshot at logout (see "Clock and persistence").

## Clock and persistence

- The clock is epoch time (`time()`). It counts only the time the session is alive: `accumulated` plus, while running, the
  time since `runStart`.
- At logout (`PLAYER_LOGOUT`, which also fires on `/reload`) a running or paused session is saved as a snapshot in
  `AgioFarmDB.farmSession`: `schema` (1), `state`, `accumulated`, `runStart` (running only), `startedAt`, `id`, `savedAt`,
  `character` (the registry key), `money`, `items` and `recent`. An idle session leaves nothing. Nothing is archived at logout.
- The first `PLAYER_ENTERING_WORLD` of a client run reads the snapshot and removes it; later zone changes do not. A malformed
  snapshot (any field of the wrong shape) is dropped with `warn farm.snapshot.dropped`.
- A snapshot saved by the same character is restored (after a `/reload`, or after logging out and back in), even when the
  client passes no reload flag. A running session counts its running time up to the save only, so the gap away is not farm
  time. It keeps running (`farm.resumed`, reason `reload` or `login`). A paused session stays paused (`farm.restored`). Dying
  or loading another zone never resets or archives the live session.
- A snapshot saved by another character is archived once in the farm history, filed under the character it was saved with and
  ended at the save time (`history.appended`) when its value is above 0 copper. A session that never counted anything, or only
  time and zero-value items, is not archived. The session then starts idle, or running when `farmAutoStart` is on (see
  "Session start by the preference").
- The client loot listeners are registered once, at ready (`Agio.LootFeed.Attach()`), and stay: while the addon is loaded the
  feed listens, idle included. A session does not register anything (see `docs/spec/01-CORE-API.md`).

## Item values

`farmValueMode` (`Agio.Enums.FarmValueMode`): `best` (default), `auction` and `vendor`. Each item has a unit value in copper,
whole and positive (anything else counts as no price):

- **Auction:** `Agio.PriceEngine.GetReference(itemKey)` (the market value, else the minimum buyout).
- **Vendor:** the NPC sell price, `Agio.PriceEngine.GetVendorInfo(itemKey).sell`.
- **Disenchant:** the value of `Agio.Disenchant.Describe(itemID)`. Only in `best` mode.
- **`best`:** the highest of auction, disenchant and vendor. A tie keeps the earlier one in that order. No price gives `0`
  and no source.
- `auction` and `vendor` take only their own source.
- **Grey items** (`farmGreyAtVendor`, default on): an item the core reports as grey (poor quality) is valued at the vendor price
  whatever `farmValueMode` is, because grey items do not sell at the auction. While the item's quality is not cached it follows
  the value mode. A change of the preference values every stored item again (`FarmSession`, `ModeFor`).

The source of the value (`auction`, `disenchant`, `vendor` or none) is kept per item. An item with no price is still counted
(units and quantity) with a value of `0`, and logs `farm.price.missing` (warn). Prices are read only through
`Agio.PriceEngine` and `Agio.Disenchant`. Item name, icon and quality come from `Agio.ItemInfo` (`Name`, `InstantIcon`,
`Quality`, and `Request` for an item not cached yet). When the core announces `ITEM_INFO_LOADED`, the stored item fills
its missing parts and is valued again.

## Recording

The session does not read the loot itself. Every loot event of the player arrives from the core as one record on the
`LOOT_RECORDED` event (`Agio.LootFeed`, see `docs/spec/01-CORE-API.md`), items and money alike:

- **Items** (`kind = item`): the record's item key, quantity and link are added to the session, with its unit value, and
  the item enters the recent list.
- **Money** (`kind = money`): the record's copper is added to `money`. The copper is the wallet change of the loot (or the
  coins of the loot text when the wallet gives no change), so money never includes item value.
- A record that arrives while the session is not `running` (idle or paused) is not counted; it is logged
  as `farm.loot.skipped` with reason `session_inactive`.
- Loot is never written to the core accounting. The session is the only consumer of `LOOT_RECORDED`; a record that arrives
  while the session is idle or paused is not counted (see above).
- Events are throttled: `FARM_SESSION_CHANGED` is emitted at most every 0.25 s, and a burst ends with one emission that
  carries the latest snapshot.

## Snapshot

`FarmSession.GetSnapshot()` returns plain data (copper numbers, no formatted text):

- `state`, `elapsedSeconds` (running time, live while running), `money`, `itemsValue`, `total` (money plus items value),
  `goldPerHour` (`total * 3600 / elapsedSeconds`; `0` under one minute of running time), `itemCount` (units).
- `priciest`: `{ itemKey, value }` of the item with the highest unit value, or `nil`.
- `recent`: the last 10 looted entries, newest first: `{ itemKey, icon, name, quality, qty, value, at }`, where `value` is
  the unit value times the quantity of that entry. An entry whose item was removed is left out.
- `items`: every item by line value (unit value times quantity), largest first: `{ itemKey, link, qty, unitValue, source,
name, icon, quality }`.

## Widget (`Agio.FarmWidget`, `UI/FarmWidget.lua`)

- A standalone frame (`AgioFarmWidget`) with **no title bar**. Its top strip is 18 px high (`header`, the window's
  `titleBar`, painted by the theme's title bar role) and holds only icon controls, each with a tooltip:
  - left: start or pause (`farm_play` when idle or paused, `farm_pause` while running) and reset (`farm_reset`);
  - right: the mode switch (`farm_collapse` to compact, `farm_expand` to full) and the close button.
- The frame is movable by dragging its body (any place that is not a button) and resizable from the corner grip
  (`Theme.Window.Create`, the size limits in "Geometry" below).
- `/agio farm` (no argument) toggles it. Its close button hides it and remembers that it is closed.
- **Escape does not close it (locked by the owner, 2026-12-24).** It is the one exception to the rule that Escape closes the
  windows of Agio: Escape is pressed often while farming. It does not register with `UISpecialFrames`.
- **Full mode** (460 px wide and 300 px high by default, the prototype's size; the height is not cut to the content): on the left, the stats "Time" (running time), "Coins" (the coins
  looted, in gold, silver and copper), "Items" (the items value) and "Gold per hour", then the most valuable item box
  (the item alone, with no heading, star or label: its icon, name in its quality colour, quantity and value; "No items
  yet" when empty). On the right, the item list. A chevron tab on the divider hides and shows the list; the choice is
  remembered.
- **Compact mode** (default 260 x 240 px, as the prototype's farm window): the item list fills the window under the header. Its first row is the most
  valuable item, pinned: it has the skin's selection look (`Theme.Selection`), its icon, its name in its
  quality colour and its value at the right. Its animation is described in "The animation". The recent rows below it skip
  that item (`FarmWidget.CompactRecent`). With no most valuable item the pinned row is hidden and the recent rows start at
  the top.
- **Compact footer:** a strip at the bottom of the window (18 px high, 4 px from the edges). It shows the gold per hour in
  the accent colour, then the coins and the running time (`· <coins> · <time>`), and the item count at the right
  (`%d items`, es: `%d obj.`). The texts are fitted to the strip: with little room the coins and the time are cut with an
  ellipsis, and they are left out when less than 24 px would remain for them. The item count keeps its full text: it takes
  its room first, and the minimum width always leaves room for it.
- **Geometry.** Each view has its own resize limits. The full view resizes between 380 x 200 px and 640 px wide; its maximum
  height is the height of its content (the summary and the most valuable box), but never less than the 300 px default, and
  at most 600 px. The compact view resizes between 260 x 200 px and 640 x 320 px (the ten rows the list can hold above the
  footer, and never less than its 240 px default). The frame is clamped to its limits when it refreshes. The window remembers
  one size per mode: the switch leaves the size of the view it leaves in `windowLayout.farmWidget.sizes`, and the view it enters
  takes the size stored for it (cut to its limits), or its default (full 460 x 300 px; compact 260 x 240 px). The open size is `windowLayout.farmWidget` (`w`, `h`); the shell keeps a saved size within the limits of
  its view when the window opens, so a compact window saved at 260 px wide reopens at 260 px.
- **List:** the 10 most recent entries with a value above 0, newest first (`FarmWidget.VisibleRecent`); in compact mode the
  same entries without the pinned item. Each row has the quality border, the icon, the name in its quality colour, `x<qty>`
  and the value. The empty state reads "No loot yet" (es: "Sin botín todavía") and shows only when nothing is shown at all;
  in compact mode the pinned row is loot too, so the empty state stays hidden while it is shown. The rows that fit the height
  are shown, and the rows that do not fit stay hidden. A resize refills the rows at once.
- **Refresh:** on every `FARM_SESSION_CHANGED` while shown, and by a one-second ticker while shown (the clock).
- **Toasts:** start and resume show a success toast ("Farm session started." / "Farm session resumed."); pause shows an info
  toast ("Farm session paused."); reset shows a success toast ("Farm session reset."). Each text is registered in `es` and `en`.
- **Valuable loot toast:** each valuable stack (see "Valuable loot alert") shows a success toast "Valuable loot: <item> · <value>"
  (es: "Botín valioso: <item> · <value>") while the widget is open. While it is closed the toast is an info toast, shown for
  5 seconds, with the same item and value followed by the request to open the widget: "Valuable loot: <item> · <value>. Open the
  farm widget." (es: "Botín valioso: <item> · <value>. Abre el widget de Farm.").
- **Opacity:** `farmWindowAlpha`, clamped to 0.3 to 1.0, applied at show and on `CONFIG_CHANGED`. It fades the whole widget
  (background, borders, panels, rules and icons); the texts stay 5 percentage points less transparent (`alpha + 0.05`),
  so they remain readable at every opacity.
- **Persistence:** `windowLayout.farmWidget` keeps the position and size (`Theme.Window`), `mode` (`full` or
  `compact`), `listHidden` and `open`. At ready the widget reopens when
  `open` is `true`, except when `farmAutoStart` is on: the session counts from login but the widget stays hidden until its
  first loot, and then opens once. A manual open or close
  counts as that first show (a later loot does not reopen it); a new session after a reset can open again on its first loot.
- The widget has no settings of its own: the preferences are edited only in the configuration window.

## Slash command `/agio farm`

Registered with `Agio.RegisterSlashCommand("farm", ...)`. The text it returns is printed by the core `/agio` handler
(`Core/Init.lua`); the widget toggle prints nothing.

| Command            | Result                                                                                                                           |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------- |
| `/agio farm`       | Shows or hides the widget. No chat text.                                                                                         |
| `/agio farm start` | Starts from idle, resumes from paused. Prints the started or resumed text, or `already_running`.                                 |
| `/agio farm pause` | Pauses a running session and prints the pause text (`Farm session paused.`). Prints `already_paused` or `not_running` otherwise. |
| `/agio farm reset` | Archives and clears the session. Prints the reset text.                                                                          |
| any other argument | Prints the usage text, `Usage: /agio farm [start\|pause\|reset]`.                                                                |

## Accounting

Farmed loot is not an accounting figure. The core accounting (`Agio/Data/Accounting.lua`) has no farm entry: no ledger
kind `farm`, no `lootedQty`, no `Farmeados` column. The stock of an item is units bought minus units sold (see
`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`). The loot of a session is shown by this module only.

## Session start by the preference

`farmAutoStart` (default `false`) starts a session from idle through `FarmSession.Start("auto")`, with the same checks as the
player's own start (no session may exist). It is tried:

- at the first `PLAYER_ENTERING_WORLD` of the client run, after the saved snapshot is restored (after a `/reload`) or archived
  (after a real login);
- when the preference is turned on in game (`CONFIG_CHANGED`), so a session starts if none runs.

A session that exists (restored after a `/reload`, paused or running) is left as it is. Turning the preference off stops
nothing. Each try logs `farm.autostart` (info: trigger `login` or `config`, `started`, `reason`) or, when it does not run,
`farm.autostart.skipped` (debug: trigger and the reason it was skipped).

## Valuable loot alert

The alert fires when the player loots an item stack worth more than a threshold, and only while the farm session is recording
loot. When it fires, it plays one sound. Its animation is not part of the alert: it plays on the most valuable line of the farm
widget (see "The animation"). It is configured on the Farm page in the "LOOT ALERT" section (`farmLootAlertEnabled`,
`farmLootAlertThreshold`, `farmLootAlertSound`, `farmLootAlertAnim`) and it is on by default, with a threshold of 50 gold. The code is `Core/LootAlert.lua`
(`Agio.LootAlert`) and the animation `UI/PriciestAnim.lua` (`Agio.PriciestAnim`); the sounds are `Agio.Sounds`
(`Core/Sounds.lua`).

- **Gate (recording only):** the alert fires only while the session records loot: the session runs.
  `Agio.FarmSession.RecordingState()` is the gate. When it is closed there is no sound and no animation; the skip is logged at
  debug as `farm.alert.skipped` with its reason: `paused` or `idle` (the session is not started, or has been reset). Pausing the
  session silences the alert, resuming brings it back.
- **Value of the stack:** the unit value of the item in the farm's own valuation (`Agio.FarmSession.UnitValue`, which reads the
  `farmValueMode` preference: best, auction or vendor) times the quantity looted. The alert does not price items itself; it
  reads the same value the session records, through `Agio.PriceEngine`.
- **Threshold (sound):** the stack plays the sound only when its value is strictly greater than `farmLootAlertThreshold`
  (copper). A stack equal to the threshold does not play.
- **Source of the event:** every item record of the loot feed (`LOOT_RECORDED`, `Core/LootFeed.lua`). The feed listens while
  the addon is loaded, so the alert works exactly while the session records.
- **Money is not an alert:** money records are not valued by the alert; it is about items.
- **One sound per stack, with an interval:** a loot record is one stack, so it plays at most one sound. At most one sound plays
  every 0.5 s (client `GetTime`): a stack that arrives inside that interval is skipped, with no sound. A stack below the
  threshold does not start the interval. The interval does not apply to the animation.
- **The sound:** `farmLootAlertSound` is a curated SOUNDKIT name (see "Sounds" in `docs/spec/01-CORE-API.md`). A saved name
  that is not in the curated list, or that this client does not have, plays the default, `LOOT_WINDOW_COIN_SOUND`.
- **The animation:** the most valuable line of the farm widget plays the animation of the preference `farmLootAlertAnim`
  (`Agio.PriciestAnim`, in both views of the widget). The line is one frame with the item's icon and name. It plays when the
  most valuable item of the session changes to another item, that item's unit value is above `farmLootAlertThreshold`, and
  the alert switch is on. The threshold is compared with the unit value of that item (the session's `priciest`), not with the
  value of the whole stack. The animation plays only while the widget is open. While it is closed nothing is queued: the next
  time it opens, the line shows the item without its animation. The styles:
  - **Pulse** (default, and the fallback for an unknown value): the icon and the name zoom from 0.85 to 1.1 while they fade in,
    then settle in place: about 0.4 s.
  - **Flash**: an accent flash behind the line, twice; the line does not move: about 0.7 s.
  - **Rise**: the line starts 12 px below its place and slides up into it while it fades in: about 0.4 s.
  - **None**: no animation; the line only shows the new item.

  Pulse, flash and rise play nothing while the player's animations are off (`uiAnimationsEnabled`), like none. A new item that
  comes while an animation runs restarts it. The flash takes the skin accent through `Theme.Tint` (role glow), and it is
  repainted when the skin changes. If binding the animation fails, the error is logged as `farm.widget.anim_bind_failed`
  (with its stack); the widget still builds and shows the line without animation.

- **Test alert:** `Agio.LootAlert.Test()` (the **Test alert** button of the configuration window) plans the chosen animation,
  and the configuration page plays it on its own preview (see the Farm page in `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`).
  The test plays no sound and does not touch the widget. It works outside a session and without the switch. It logs
  `farm.alert.test`.
- **Logs:** `farm.alert.played` (debug: item id, quantity, copper, threshold, sound, anim), `farm.alert.below` (debug: the stack
  is not worth the alert), `farm.alert.throttled` (debug: skipped by the interval), `farm.alert.skipped` (debug: the gate is
  closed, with its reason), `farm.alert.anim` (debug: the style, whether it animated, whether the widget was visible, the item
  id), `farm.alert.test` (info: style, animated). The logs carry item ids and copper, never names.
- **Configuration:** the switch reads "Alert me when I pick up something valuable" (es: "Avisarme si recojo algo valioso"). The
  sound picker is a popup of the configuration window with a search box ("Search sounds") and the curated list. Each row plays
  its sound with its play button, and a row chooses it. The threshold, the sound, the animation and the **Test alert** button are
  disabled while the alert is off.

## Archive

Every ended session is archived in `Agio.FarmHistory` (`Core/FarmHistory.lua`, `docs/spec/01-CORE-API.md`): on reset, and
at the first login after a logout (see "Clock and persistence"). Sessions are kept for the retention window (the `dataRetention` preference, default 365 days, `forever` keeps all) and pruned at
login. The
accounting Dashboard reads them in the Farm tab.

## Logging

Module `farm`, through `Agio.Log`:

- Snapshot: `farm.saved` (info: state, elapsed seconds, money, items), `farm.snapshot.none` (debug), `farm.snapshot.dropped`
  (warn, reason), `farm.restored` (info), `history.appended` (info) when the saved session is archived.
- Session: `farm.started` (info, reason `user` or `auto`), `farm.autostart` (info), `farm.autostart.skipped` (debug), `farm.paused` (info, reason `user`), `farm.resumed` (info, reason `user` or
  `reload`), `farm.reset` (info, with the totals, the previous state and `archived`), `farm.start.refused` (info, reason
  `not_idle`), `farm.revalued` (info, items, mode, duration), `farm.item.removed` (debug). The client listeners are logged by
  the loot feed: `loot.feed.attached` (info).
- Recording: `farm.item.added` (debug: item key, quantity, session quantity, unit value, value source), `farm.money.added`
  (debug: copper, source, total), `farm.loot.skipped` (debug, reason `session_inactive`), `farm.price.missing` (warn),
  `farm.unparsed` (warn: an item record with no readable item), `farm.info.filled` (debug).
- Widget: `farm.widget.built` (debug), `farm.widget.shown` (info), `farm.widget.first_loot` (info: an auto-started session
  opens the widget at its first loot), `farm.widget.hidden` (info, reason `user`), `farm.widget.mode` (info),
  `farm.widget.anim_bind_failed` (error, with its stack: the widget builds without the animation), `farm.widget.list` and
  `farm.widget.layout` (debug).
- Dashboard tab: `farm.tab.refresh` (debug: period, sessions, rows).
- Archive: `history.appended`, `history.pruned` (info) and `history.rejected` (warn), in `docs/spec/01-CORE-API.md`.
- Logs never carry a secret or a character identifier beyond the item keys and the counts.

## Internationalization

Every visible text is a registered key with `es` (neutral Spanish, no voseo) and `en`:

- `farm` (`Agio_Farm/Core/FarmSession.lua`): the title, the subcommand texts and the usage.
- `farm_widget` (`Agio_Farm/UI/FarmWidget.lua`): the labels, buttons, tooltips, toasts and empty states of the widget.
- `dashboard_farm` (`Agio_Farm/UI/FarmTab.lua`): the KPI labels, the grid headers, the expand and collapse tooltips
  and the empty state.
- `accounting_farm` (`Agio_Farm/UI/FarmTab.lua`): the tab label, "Farm" (es "Farm").
- The configuration keys of the core (`cfg_mod_farm`, `cfg_mod_game`, `cfg_fast_loot`) are in `Agio/UI/Config/ConfigStrings.lua`.
  The Farm page's own texts (`cfg_sec_farm_*`, `cfg_farm_*`, the sound picker and the alert animation labels) are in the
  `farm` namespace of `Agio_Farm/UI/ConfigFarmPage.lua`.
- Money is formatted by `Agio.Money` at display time; the session keeps copper.

## Tests

Registered in `tests/run.lua`: `tests/farm_session.lua` (lines, money, pause, value modes, totals, `Remove`, gold per hour,
persistence, the loot feed listening while idle, throttle, item data, archive, alpha, slash command, recent list), `tests/farm_history.lua`
(archive, grid rows, items, packed storage, retention, periods, daily and period summaries), `tests/farm_ui.lua` (widget
and Farm tab and page), `tests/farm_auto_start.lua` (the preference `farmAutoStart`), `tests/loot_alert.lua` (the alert
gate, the threshold, the sound, the animation styles of the most valuable line, the sound catalog), `tests/farm_loot_not_accounted.lua`
(farmed loot never reaches the accounting),
`tests/farm_loot_log.lua` (log levels of the loot lines), `tests/loot_parsing.lua` (the core loot records) and
`tests/fast_loot.lua` (fast loot), `tests/loot_alert.lua` (the valuable loot alert: on by default with 50 gold, the threshold on the whole stack,
the farm's valuation, the 0.5 s interval, money records, the chosen sound, the sound catalog, the recording gate (no sound and
no animation when idle or paused), and the animation styles of the most valuable line, with the alert itself starting none).
