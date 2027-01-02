# 01 - Core API, SavedVariables, Logging & Theme Adapter

## Scope

`AgioCore` is the single shared dependency for the feature addons (for example `Agio_AH`, `Agio_Mail`, `Agio_Tooltips`, `Agio_Professions`). The Dashboard, the configuration window and the minimap button live in the core (`addons/Agio/UI/`). Target baseline: WoW Forever (`wowf`, `Wow.exe 1.60.1.71037`, `## Interface: 16001`, strict Lua 5.1, 1-copper AH precision).

## Real data only (strict)

- **Zero `MOCK_MODE` and zero `MockData` in the deployable modules.** The runtime always reads real client APIs and real `SavedVariables`; an empty Auction House, shopping list, mailbox or accounting ledger renders a clean empty state (`0`, empty list, empty chart), never invented items, lists, auctions, prices or movements.
- `Agio.MOCK_MODE` does not exist and must not be reintroduced. `Agio/Core/MockData.lua` was removed from the runtime TOC.
- Synthetic fixtures live only under `tests/` (for example `tests/fixtures/mock_data.lua`). They are never listed in a TOC, loaded by the game or copied by `scripts/deploy.ps1`. Tests and offline tools may load them for their own runs only.
- `tests/run.lua` guards this rule: it scans every runtime TOC and every listed Lua file for `MOCK_MODE`, `MockData` and `fixtures`.

## Public Namespace (`_G.Agio`)

- `Agio.Log(level, module, event, message, data, duration, op)` + `Agio.SafeCall(module, event, fn, ...)`:
  - Single-process WoW structured log (NO W3C Trace Context / OpenTelemetry).
  - Persistent daily log in `AgioLogDB` (schema 2): `{ schema = 2, days = { { day = "YYYY-MM-DD", entries = { ... } }, ... } }`, oldest day first. Every entry of a day is kept (no limit inside the day) and the last 7 days are kept (`Agio.LOG_DAYS_KEPT`); a schema 1 store (one capped list) is split into its days once. Entry schema: `{ seq, time, level, module, event, message, data, duration, op, version }`, where `version` is the `Agio.VERSION` that wrote it. `Agio.GetLogs()` returns today's entries, `Agio.GetLogDays()` every kept day, `Agio.ClearLog()` clears every day.
  - Debug mode (`Agio.LogDebugOn()`, in both builds): the `debugLogEnabled` preference, off by default, read once the configuration is ready (Data page, LOG section). It is the one switch of the measures (`OpenTiming`, the Buy tab's search timing). Levels: debug mode off in a player build, the session ring keeps every level and the saved store keeps `warn` and `error` (the `logLevel` preference is ignored); debug mode off in a development build, the ring keeps the `logLevel` preference and the saved store keeps `warn` and `error`; debug mode on (either build), the ring keeps `debug` and up and the saved store keeps the `logLevel` preference (`info` by default). The log viewer rows (Abrir registro, Limpiar registro) exist in a development build only.
  - Every risky call uses `SafeCall` (`xpcall` with Lua 5.1 closure args + `debugstack`); zero silent `pcall`.
  - `SafeCall` returns `true` followed by every value the call returned (nils and trailing values included), or
    `false, message` after logging an `error` entry.
  - Privacy: never log secrets, tokens, or real account/realm/character identifiers.
- `Agio.Events`: internal pub/sub (`On`, `Emit`) plus safe WoW event routing (`RegisterWoWEvent`).
- `Agio.RequestReload(reason, work) -> boolean` (`Core/Modules.lua`): the one place where Agio asks the client to reload
  (`_G.ReloadUI`). Its callers are the welcome's last step, the configuration's **Reload UI** button and the development key
  (`Agio.DevTools.BindReload`). It calls `ReloadUI` first, before any other code of the click (no log, no protected call
  before it), then runs `work` (optional) through `Agio.SafeCall`, then logs `reload.requested` (info, reason). The client
  reloads only when the click's code has ended, so the work still runs and its writes are saved. A reload asked late in the
  click (after the saves) is refused by the client; the caller therefore asks first and does its writes as the work. When
  `ReloadUI` is missing it runs `work` and returns false: the caller shows its own notice.
- Refusal: the client refuses a reload asked from addon code with `ADDON_ACTION_BLOCKED` or `ADDON_ACTION_FORBIDDEN` for the
  addon `Agio` and a function name that contains `Reload`, fired during the call or just after it. One core listener logs it
  (`reload.refused`, warn, reason) and shows one toast, es "WoW no permitió recargar. Escribe /reload en el chat." / en "WoW did
  not allow the reload. Type /reload in the chat." (`core.reload_refused`). The choices already saved stay saved. The
  Auction House buy listener ignores it (`Agio.IsReloadRefusal(addonName, funcName)`), so it is never logged as a purchase.
- `Agio.Characters`: single account-wide character registry and identity contract.
  - `NormalizeIdentity(target)` accepts `Name`, `Name-Realm` and `Name - Realm`, trims/collapses whitespace and folds case/accents (`UTF-8` included). It also reads the Forever `UnitName("player")` second return as the surname (`fullName`).
  - `IsSelf(target[, me])` rejects the connected character in every spelling (bare or compound name, realm-qualified, case/space variants).
  - `CanMailTo(target, opts)` adds the same faction and same/connected realm rule; `GetAlts({ mailEligible = true })` applies it to the alt list. `GetAlts()` always excludes self.
  - Logged-in character. `Characters.GetCurrent()` is the live read. `Characters.RegistryKey(rec)` finds the registry key of
    a record: by GUID first, then by name and realm. A live read that gives a name but no realm (WoW: Forever reports no
    realm on some sessions) is matched without the realm: by GUID, then by the one stored record that is the same character;
    when several match, the record stored under a placeholder realm is taken, and an ambiguous match gives no key.
    `Characters.GetCurrentKey()` returns the key of the live read and keeps the last key resolved in the session, so a later
    read without a name still resolves the logged-in character. `Characters.RegisterCurrent()` accepts a name-only read: a
    character without a realm keeps the realm of its stored record when that is unique; otherwise it is registered under the
    placeholder realm `realm`, which the next read that gives a real realm replaces. On Forever the second value of
    `UnitName` and `UnitFullName` is the surname: a realm candidate equal to the surname (`Characters.IsSurnameRealm`) is no
    realm and is never stored. Postings are matched to sales and expirations by the normalized character key
    (`Characters.AccountingKey`).
  - Character ruleset on `accountCharacters` (`#156`): each record may carry `ruleset` (`"normal"`, `"pvp"`, `"roleplay"`,
    `"roleplay_pvp"`, `"hardcore"`), read only from the client's game rules (`Characters.ReadGameRuleset`, using
    `C_GameRules.IsGameRuleActive`, never guessed from the realm name) during `RegisterCurrent` and updated when rules
    become ready; older records without `ruleset` stay valid with no migration, and `Characters.GetAll`/`GetAlts` carry it.
  - Character professions and tracking (current saved shape on each `accountCharacters` record, no migrations): `professions = { { slot, skillLine, name, skill, maxSkill }, ... }`, `professionsUpdatedAt`, `cooldowns = { [skillLine] = { startedAt, readyAt, duration, recipeID?, name? } }` and `follow` (the "Seguir" checkbox). Captured on login (`RegisterCurrent`) and on the `TRADE_SKILL_SHOW` event (`Characters.CaptureProfessions`) from `PlayerSkills.Professions()` (`GetProfessions`/`GetProfessionInfo`); an unavailable or failed read keeps the saved data and returns nil. `Characters.GetAll`/`GetAlts` carry the fields; the API is `GetProfessions(target)`, `GetProfessionData(target)`, `CaptureProfessions(target)`, `SetProfessionCooldown(target, skillLine, info)`, `GetProfessionCooldown(target, skillLine, now)`, `ClearProfessionCooldown(target, skillLine)`, `GetCooldownRemaining(target, skillLine, now)`, `GetFollow(target)`, `SetFollow(target, follow)`; changes emit `CHARACTER_PROFESSIONS_UPDATED` (`Characters.PROFESSIONS_EVENT`). Used by Professions > Alts and Mail > Alts.
- `Agio.ItemKey`: the canonical item key. `i:<id>` for a normal item and `i:<id>:<suffix>` for a random-enchant item (two
  rings with different stats are different keys); `p:<petID>` for a battle pet. `ToID` always returns the base id,
  `Normalize` keeps the suffix, and `Same` compares id, item level, suffix and pet species. The Auction House rows, the live
  house readings and the charts keep the suffix; the Agio Sync pricebook adds a `<id>:<suffix>` row per suffix (additive
  keys under schema 2) and the adapter falls back to the blended `<id>` row. The houses export and the Vault API are still
  item-id-only (see `docs/spec/02-HISTORY365-MARKET-PROVIDER.md`).
- `Agio.Money`: 1-copper math (`Format`, `ToParts`, `FromParts`, `CutAmount`, `NetAfterCut`, `CutPctFor`, `CurrentCutPct`, `BreakEven`). The Auction House cut is read only from here (see "Auction House cut and houses" below).
  - Limits: `MAX_COPPER = 2147483647`, `MAX_GOLD = 214748`, `MAX_SUBUNIT = 99`.
  - `ReadTypedAmount(text, maxValue)` is the one reader of a typed amount: only digits count (separators and other
    characters are dropped), the value is clamped to `maxValue` (default `MAX_COPPER`), and `shown` is the value grouped
    with the thousands separator `.`. Every typed money field uses it.
  - Money inputs (`Agio.Kit.CreateInlineNumber`): a plain number field and the gold amount (`{ mode = "gold" }`: three
    parts `g`, `s`, `c`, each clamped to its own limit, the total clamped to `MAX_COPPER` and to the window's cap set
    with `SetMaxCopper`). The value updates on every keystroke (`onChange`); `onCommit` runs when a part is confirmed or
    left. A money input empties itself (`Reset`) when its parent window hides.

### Auction House cut and houses

- **The cut (`Agio.Money`, single source).** Every module reads the consignment cut from here and never keeps its own number.
  - `Money.CutPctFor(houseKind)`: `15` for `"neutral"` (Blackwater), `5` for `"faction"`, `"horde"`, `"alliance"` or nil.
  - `Money.CurrentCutPct()`: the cut of the house that is open now (`Agio.AH.GetOpenHouse()`); `5` while the Auction House is closed.
  - `Money.CutAmount(copper, cutPct)`: `floor(copper * pct / 100)`; `pct` is clamped to 0..100 and defaults to `CurrentCutPct()`.
  - `Money.NetAfterCut(copper, cutPct)`: `copper - CutAmount(copper, cutPct)`, never below 0. The cut is rounded down, so the
    net is rounded up: 20c at 5 % gives a 1c cut and 19c net; 1-19c at 5 % gives no cut.
  - `Money.BreakEven(cost, cutPct)`: the smallest whole-copper sale price whose net after the cut covers `cost`; nil at 100 %.
  - Compatibility helpers: `Agio.CalcAHFee(price, isNeutral)` and `Agio.CalcAHNet(price, isNeutral)` (`isNeutral` nil reads the
    open house; true is neutral, false is faction). `Agio.IsNeutralAH()` is true while the open house is the neutral one.
- **Open house (`Agio.AH`, `Core/AHHouse.lua`).** Detected once on `AUCTION_HOUSE_SHOW` and kept until `AUCTION_HOUSE_CLOSED`.
  The only signal is the faction of the auctioneer, `UnitFactionGroup("npc")`. No faction group is the neutral house
  (`npc_faction_nil`); Horde or Alliance is the player's own faction house (`npc_faction`). A failed read, a missing
  function, no targeted NPC or any other value falls back to the own faction house (`npc_faction_error`, `default`).
  Names and deposit rates are never read. Logged as `house.detected` (debug).
  - `AH.GetOpenHouse()`: `"neutral"` or `"faction"`, nil while the Auction House is closed.
  - `AH.PlayerHouseKey()`: `"horde"` or `"alliance"` (the character registry's faction, else `UnitFactionGroup("player")`), nil when unknown.
  - `AH.GetOpenHouseKey()`: `"horde"`, `"alliance"` or `"neutral"`; the faction house is the player's own faction.
  - `AH.IsOtherHouseOpen()`: true when the open house is not the player's own house (the neutral one).
- **Last known prices of the other houses (`Agio.HouseLatest`, `Core/HouseLatest.lua`).** Keeps only the last unit buyout
  of an item in a house that is not the player's own: `AgioDB.houseLatest["<region>.<ruleset>.<house>"][itemId] = "<copper>:<time>"` (packed; an absence is `"-:<time>"`).
  The scope is the active region and ruleset, so another realm never mixes in. `HouseLatest.Record(houseKey, itemKey, copper)`
  writes it, `HouseLatest.Get(houseKey, itemKey)` returns `copper, time`, and `HouseLatest.RouteReading(itemKey, copper)`
  sends a reading to it while another house is open and returns true (the caller then leaves the price history alone).
  Own-house readings return false and write nothing. Routing is in `docs/spec/02` ("Auction House prices by house").

### Item metadata

- `Agio.Client` (`Core/Client.lua`): the one access layer to the client's item functions. `GetItemInfo`,
  `GetItemInfoInstant`, `GetItemNameByID`, `GetItemIconByID`, `GetItemQualityByID`, `GetItemLinkByID`, `GetItemLinkOf(id)`
  (the link read through an `ItemLocation`), `GetItemCount` and `RequestLoadItemDataByID` each call the client function that
  exists at call time (C_Item first, then the legacy global of the same name); a missing function answers nil, and
  `Client.Has(name)` tells whether the client has it. The item reads above go through this layer only; the other item reads
  (bind to account, bag locations, `GetItemSubClassInfo`, the merchant's item info) still call the client directly. The
  development tester swaps these fields during a test and puts them back; nothing writes to `_G` or to a Blizzard table.
- `Agio.ItemInfo`: single owner of the stackability classification (`Resolve`, `Classify`, `IsStackable`, `IsNonStackable`) built on the client `maxStack` (8th `GetItemInfo` return), with a per-id cache and one `RequestLoadItemDataByID` while the item is uncached. `maxStack == 1` = non-stackable; `nil` = still stackable (legacy behaviour).
- `Agio.ItemInfo.MaxStack(source, explicit) -> number|nil`: the stack size of an item, one rule for every module. It takes the
  explicit value, then the saved item catalog (`Agio.ItemCatalog`), then `ItemInfo.Resolve` (the client cache). nil while none of
  them knows it; a caller never guesses it (the Buy tab's Stack unit refuses with a toast).
- `Agio.ItemInfo.IsAuctionable(source) -> boolean|nil, reason|nil`: whether the Auction House can take the item.
  Only the bind type decides, never the item class: a quest item is auctionable unless its bind type is quest.
  `false` with `bind_on_pickup` (bind type 1), `quest` (bind type 4) or `account_bound` (`C_Item.IsItemBindToAccount` or
  `C_Item.IsItemBindToAccountUntilEquip`). Bind on equip and every other bind type give `true`. The item catalog
  (`Agio.ItemCatalog.IsAuctionable`) answers first when it stores the item, with the same bind rule plus the account-bound
  bind types 7, 8 and 9. `nil` while neither the catalog nor the client template knows the item: the item is requested
  and judged on the next call. Client verdicts are cached per item ID.
- `Agio.ItemInfo.ClientName(source)`: the item's name as the client gives it, never a name Agio ships: the catalog's stored
  client name, then `C_Item.GetItemNameByID`, then the client's cache (`C_Item.GetItemInfo`). nil while the client has none.
  A caller that keeps the name beyond the current frame reads this one.
- `Agio.ItemInfo.Shown(source)` returns the name in the language shown and whether it is the shipped one: `ClientName` first.
  While the client has none, the disenchant materials show the name Agio ships (`Agio.ItemInfo.KnownName`, Spanish or English,
  English for the other languages), marked shipped, and the item is requested (`ItemInfo.Request`). `Agio.ItemInfo.Name(source)`
  is the name alone. The client's answer (`ITEM_INFO_LOADED`) makes the windows read the name again: the welcome rows and the
  browse index (`BrowseIndex.ApplyNames`) keep a shipped name only until then and replace it by the client's one. A shipped
  name is never stored in the catalog. An item with no name answers nil.
- `ITEM_INFO_LOADED` (`Agio.Contracts.EVENTS`, payload `itemID`): emitted when the client reports an item that
  `ItemInfo.Request` asked for (`ITEM_DATA_LOAD_RESULT` with success), so a window that showed a placeholder reads the
  name, icon and quality again.
- `Agio.Strings`: `T(namespace, key, ...)` resolves a registered text in the language shown: `uiLanguage` when it is a
  language Agio can show, else the client language (`GetLocale`), else English. Spanish and English are written in the
  sources. A text with no translation in the language shown is English, and nothing ever shows a key (the fallback of
  `T` is the English, then the Spanish). Every visible text is a registered key, including the default auction name
  (`auction_adapter.default_auction_name`). Client texts (chat and system messages, mail subjects, error texts) are never
  written out in English or Spanish: `ClientText(globalName)` returns the client's own GlobalStrings text, and
  `ClientPattern(globalName)` turns its format string (`%s`, `%d`, positional) into a Lua pattern for the whole message.
  A missing global matches nothing and is logged once (`strings.client_missing`, warn).
- **Translated languages** (issue #147): `de`, `fr`, `it`, `pt`, `ru`, `ko`, `zhCN` and `zhTW`, one file each.
  - Source of truth: `locales/<lang>.json` (an object of English text -> translation). `addons/Agio/Locales/<lang>.lua` is
    generated from it by `mise run texts:build`, one file per language, loaded right after `Core/Strings.lua`. It calls
    `Agio.Strings.DefineLocale(lang, complete, build)`: a language is registered complete when at least 95 % of its texts
    (pairs of English and Spanish text) have a translation, the same rule for `check` and `build`; `build` returns its table,
    built on the first use of that language and kept. The texts with no translation show their English.
  - A value of the table is the translation of an English text, or, when the same English text has several Spanish texts
    that take different translations, an object `{ "<Spanish text>": "<translation>" }` (the first translation is also kept at
    `[1]`, the fallback). The lookup takes the Spanish text of the same entry (`T`, `Pick`, the search keywords), then `[1]`.
  - `Agio.Strings.LanguageChoices()` lists `es`, `en` and each complete translated language, in that order. The choices of
    `uiLanguage` (ConfigSchema, the Appearance page) come from it, so an incomplete language is never a choice. A saved
    value that is not a choice reads as `auto`.
  - `Agio.Strings.Localized(en)` gives the translation of an English text in the language shown (nil when none; the first one
    when there are several Spanish texts). `Agio.Strings.Pick(tbl)` reads an inline `{ es = ..., en = ... }` table in the
    language shown: its own entry for that language, else its translation (of its Spanish text), else English, else Spanish.
    Inline tables read directly by a window go through `Pick`. The settings search (`ConfigWindow.KeywordsOf`) matches the
    keywords (`cfg_kw_*`) in Spanish, English and the language shown.
  - The language is read at each text, so a change of `uiLanguage` applies at once, with no reload.
  - Tooling (`scripts/texts/`, mise tasks `texts:list`, `texts:import`, `texts:check`, `texts:build`, and `texts:check` in
    `mise run check`): `list` writes the numbered English texts to translate (`collect.lua` reads them from the live
    registry and the module sources, not the QA addon, and leaves out the disenchant material names), and the search
    keywords in a second file; `import` writes a language's JSON from a translator's answer (`number|translation` per line,
    a line break written `\n`) and writes nothing when a number is missing or repeated, or when a translation has a failure;
    `import --keywords` merges the keyword words into a language that already has its texts. `check` fails on an empty
    text, an entry that is not a text of the sources, a wrong placeholder, percent sign count (`%s`, `%d`, `%1$s`, `%%`),
    colour or texture code (`|cAARRGGBB`, `|r`, `|T...|t`, `|H...|h`), line break, or space at the start or the end. A text
    with no translation is a printed warning only: the game shows its English. A language with no file is not started.
  - Names of the languages are written in their own language in the sources (`cfg_lang_<code>`) and are never translated: `list`
    leaves them out, so they give no warning and do not count for the 95 %. `import` drops, with a printed line, an item of
    the list whose pair is no longer in the addon, and a key of the file that is neither a text nor a keyword of the addon.
- `Agio.Config`: schema-validated defaults in `AgioDB` (see "Preferences" below) (`safeBuyMaxPctMarket = 120`, `windowLayout`, `shoppingLists`, `mailAlts`, `mailHistory`).
- `Agio.LocalTime`: the client's local calendar (`OffsetSec`, `DayOf`, `Midnight`, `DateText`, `TimeText`).
  `DurationText(seconds)` formats a running time as `hh:mm:ss` (hours are not capped at 24; a negative or missing value counts as 0).
  `PERIODS` is `1D` (Hoy), `7D`, `30D`, `90D`; there is no `1A`, and an unknown key reads as `30D`. `PeriodCutoff(period, nowSec)` is the first instant of a period: `1D`
  starts at the local midnight of `nowSec`; the others are rolling windows of 7, 30 and 90 days back from it. An unknown
  key is `30D`.
- `Agio.RegisterSlashCommand(name, handler) -> boolean`: adds a subcommand to `/agio`. The name is lower-cased. The
  handler receives the lower-case text after the subcommand and returns the text to print (or nothing); `Core/Init.lua`
  prints it. Core subcommands are matched first, so a module cannot replace one. A missing name or handler logs
  `slash.register.invalid` (warn) and returns `false`. The `/agio` subcommands are `config` (the core: opens the configuration
  window), `welcome` (the core: opens the first-run welcome, see `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`), `farm` (`Agio_Farm`, see
  `docs/spec/09-FARM.md`) and `deals` (`Agio_Deals`: toggles the Deals window, see `docs/spec/10-DEALS.md`). A bare `/agio` and an unknown subcommand print the help line. `/ag` is an alias.
- `Agio.LootFeed` (`Agio_Farm/Core/LootFeed.lua`, module `Agio_Farm`): the one reader of the player's own
  loot, as MoneyLooter reads it (chat lines, with or without fast loot). Every loot event of the player becomes one complete
  record, announced once as the event `LOOT_RECORDED`; its only consumer is the farm session (items and money). The core
  accounting does not read it: farmed loot is not an accounting figure. No module parses a loot line. The record (plain
  data, never a name):
  - `kind`: `item` or `money`. An item has `itemKey` (`i:<id>`, or `i:<id>:<suffix>` for a random-enchant item), `itemId`, `link` and `qty`; money has `copper`.
  - `source`: `chat` (an item line), `wallet` (the change of the wallet since the last checkpoint) or `text` (the coins of
    the loot text, read only when the wallet gives no change).
  - `context`: `fishing` when the client reports a fishing catch, otherwise `chat`.
  - `time`: `time()` when the event was read.
    Item lines come from `CHAT_MSG_LOOT`. The patterns are built on first use from the client's own globals (`LOOT_ITEM_SELF`,
    `LOOT_ITEM_SELF_MULTIPLE`, `LOOT_ITEM_PUSHED_SELF`, `LOOT_ITEM_PUSHED_SELF_MULTIPLE`, `LOOT_ITEM_CREATED_SELF`,
    `LOOT_ITEM_CREATED_SELF_MULTIPLE`, `LOOT_ITEM_BONUS_ROLL_SELF` and its multiple) through `Agio.Strings.ClientPattern`, so no
    text is fixed and it works in esMX and enUS. A plain `[Name]` item text is resolved to its id when the client knows the name.
    Money lines come from `CHAT_MSG_MONEY` and match `YOU_LOOT_MONEY` or `LOOT_MONEY_SPLIT`. Every money line moves the wallet
    checkpoint (`GetMoney`), and so does the close of a blocking interaction (`PLAYER_INTERACTION_MANAGER_FRAME_HIDE`).
    The owner of a line (the sixth argument of the chat event) must be the connected character (`Agio.Characters.IsSelf`) or
    absent; another player's line is not counted.
    Not counted, each logged at info as `loot.skipped` with its reason and the shape of the line (never its text or a name):
    `crafted`, `battle_pet`, `other_player`, `no_loot_text` (a line that matches no self loot text), `no_text`, `no_item_key`,
    `money_unreadable`, and a pushed item (put in the bags, not looted) while a merchant, mailbox, banker, guild banker,
    auctioneer, black market auctioneer or trade partner interaction (`interaction:<name>`), or a trade (`trade`), is open.
    Looted items (loot window or auto loot) count with any interaction open.
    Logs: `loot.recorded` (debug: kind, source, context, qty, copper, itemKey), `loot.skipped` (debug),
    `loot.unparsed` (warn: an own line that matches no loot text or has no readable item), `loot.text.missing` (warn, a self loot
    text the client does not have), `loot.interaction.open` and `loot.interaction.closed` (debug), `loot.feed.attached` (info).
    Listeners: `CHAT_MSG_LOOT`, `CHAT_MSG_MONEY`, `PLAYER_INTERACTION_MANAGER_FRAME_SHOW` and `_HIDE`, `TRADE_SHOW` and
    `TRADE_CLOSED`. `LootFeed.Attach()` registers them, once and for good, at ready: while the Agio_Farm addon is loaded the feed
    always listens (the addon is the module switch). `LootFeed.IsAttached()` reports them. `LootFeed.ParseItemLine(text) -> link, qty, kind`
    (`looted`, `pushed` or `crafted`) and `LootFeed.ParseMoneyLine(text) -> copper` are the pure readers.
- `Agio.FastLoot` (`Agio/Core/FastLoot.lua`): fast loot, preference `fastLootEnabled` (default off, configuration page
  "Quality of life", es "Comodidades"). Shift still loots fast. A session starts at the first `LOOT_READY` or `LOOT_OPENED` when none is
  open; every other loot event while it is open (a second press, a re-sent list) is ignored, so nothing is taken twice.
  It ends at `LOOT_CLOSED`, at its own `CloseLoot` of an empty window, when the preference is turned off, or after 10 s
  (expiry frees the state and never closes a window), so a window the client never closes cannot block later corpses.
  Every timer carries the session id; a stale one does nothing.
  - Empty window at start: `CloseLoot`, outcome `empty`.
  - Takes: one slot every 0.05 s, back to front. A slot is taken when it is an item, money or currency slot
    (`GetLootSlotType`), not locked (`GetLootSlotInfo`), tried fewer than 2 times, with no pending bind confirm, and fits
    the bags (money and currency always fit; an item fits when a bag already holds it or a bag of a compatible family has
    a free slot, and the reagent bag counts only for a reagent; a missing API counts as fitting). The per-slot counts follow the items when a cleared slot leaves the
    list (only when the item count drops).
  - `LOOT_SLOT_CLEARED` confirms a take. A check every 0.25 s: nothing lootable left and nothing pending closes the
    window (`CloseLoot`, outcome `looted`); a take with no confirm after 0.5 s is tried once more; lootable items left
    after 3 s hand the window over.
  - Blockers hand the window over at once: `UI_ERROR_MESSAGE` with `ERR_INV_FULL`, `ERR_ITEM_MAX_COUNT` or
    `ERR_LOOT_ROLL_PENDING`, and `LOOT_BIND_CONFIRM` (never confirmed by the addon).
  - Window: while the session takes, the native `LootFrame` is parented to a hidden frame (kept shown, so its OnHide never
    closes the corpse); at hand over, at the end and when the preference is turned off it goes back to `UIParent` and is
    shown (`ShowUIPanel`). The addon never closes a window that still has items and never hides `LootFrame`.
    Turning the preference on sets the game's `autoLootDefault` CVar to `1` (and at login while it is on); turning it off leaves
    the CVar as it is. `FastLoot.IsEnabled()` and `FastLoot.IsBusy()` (a session is taking, not yet handed over). Logs (module
    `fastloot`, one op id per session, no item names): `fastloot.start` (info: event, items), `fastloot.take` and
    `fastloot.slot.cleared` (debug: slot, attempt, latency), `fastloot.blocker` and `fastloot.handover` (info: reason),
    `fastloot.slot.left` (info, one per slot left, with its reason), `fastloot.end` (info: outcome `looted`, `handed_over`,
    `empty`, `expired`, `disabled` or `closed`, takes, items, items left, duration), `fastloot.toggled` and `fastloot.cvar`
    (info), and warn for every failed client call.
- `Agio.FarmHistory` (`Agio_Farm/Core/FarmHistory.lua`, not the core): the archive of the farm sessions the player ends (Reset,
  or a real logout). Only `Agio_Farm` writes it (`Append`); the accounting Dashboard's Farm tab (es: Farm) reads it. It is stored in
  `AgioFarmDB` (state, not a preference) as `{ schema = 1, lastId, sessions }`, one string per session with ten fields
  separated by `|`: `id | startedAt | endedAt | durationSeconds | money | itemsValue | total | itemCount | character | items`.
  `character` is the registry key of the character (`""` when unknown); `items` is the packed grouping, `itemID:qty:value`
  entries separated by `;` in copper, the most valuable first, for the `i:<id>` keys only. The day is not stored: it is the
  local day of `startedAt`.
  - `Append(session) -> record|nil`: archives a session. Without a `startedAt` it logs `history.rejected` (warn) and returns `nil`.
  - `Append` logs `history.appended` (info) for every stored session.
  - Retention: `Prune()` runs at login and drops the sessions that started more than the retention window before now, the
    `dataRetention` preference (`Agio.DataRetention`, `Core/DataRetention.lua`; default 365 days, `forever` keeps all). A session
    that started exactly at the limit is kept. It logs `history.pruned` (info), or `history.pruneSkipped` (info) under `forever`.
    A malformed entry is kept, never pruned.
  - `GetSessions(range, nowSec)`: the sessions of a period, newest first, without items: `{ id, startedAt, endedAt,
durationSeconds, money, itemsValue, total, itemCount, goldPerHour, character }`.
  - `GetSessionItems(id)`: the grouped items of one session, `{ itemKey, qty, value }` per item key, most valuable first;
    `{}` for an unknown id.
  - `GetDailySummary(range, nowSec)`: one row per local day with sessions, oldest first: `{ day, sessions, durationSeconds,
money, itemsValue, total, averageGoldPerHour }`.
  - `GetPeriodSummary(range, nowSec)`: `{ sessions, durationSeconds, money, itemsValue, total, averageGoldPerHour }` of the
    whole period (zeros when it is empty).
  - A session belongs to a period when `startedAt` is at or after `LocalTime.PeriodCutoff(range, nowSec)`. The periods are
    `1D`, `7D`, `30D` and `90D`; an unknown key reads as `30D`. The rate is copper per running hour
    (`total * 3600 / durationSeconds`), weighted by running time, and 0 under one minute of running time.
- `Agio.Theme` (`Agio/UI/Theme/`): the one look engine, painted from the tokens generated from the prototype; see
  `docs/spec/07-THEME-AND-PRESENTATION.md` for the files, tokens, variations, accents and navigations.
  - Store: `Theme.Variation()`, `Theme.Navigation()`, `Theme.AccentKey()`, `Theme.Get(token)`, `Theme.Token(token)`,
    `Theme.Num(token)`, `Theme.Enum(token)`, `Theme.Trait(name)`, `Theme.QualityColor(quality)`, `Theme.OnChange(fn)`,
    `Theme.NotifyChange(reason)`, `Theme.Generation()`.
  - Painting: `Theme.Paint(frame, role, opts)` paints the prototype roles from the tokens (there is no old
    `Theme.Apply`/`StyleFrame`/`NewFrame` compatibility layer); `Theme.SetActive(frame, active)` sets the active state;
    `Theme.Color(tex, token, alpha)` and `Theme.Tint` paint a texture; `Theme.Stripe(tex, even, evenAlpha, oddAlpha)`
    paints the stripe of a grid row; `Theme.Selection(tex, strength)` paints a selected row. Window code never calls
    `SetColorTexture`, never fixes a font size, never compares a variation by name and never reads `uiVariation`,
    `uiAccent` or `uiNavigation`.
  - `Theme.SetBackgroundAlpha(frame, alpha)` fades the background and border of a window (the farm widget's opacity); the
    frame's text and content keep their alpha.
  - Title bar and tabs: `Theme.TitleBar.Height()` (token `tbh`), `Theme.TitleBar.Value(key, default)`,
    `Theme.TitleBar.Place(frame, bar, title, closeBtn, opts)`, `Theme.TitleBar.ContentY()`,
    `Theme.TitleBar.LeftOfClose(closeBtn, defaultInset, gap)`;
    `Theme.Tabs.Layout(frame, row, footer, height, pad)` and `Theme.Tabs.Row(frame, footer)`.
  - Navigation: `Theme.Nav.Create(parent, sections, mode, activeId, onSelect)` draws the bottom tabs, side bar or icon rail
    chosen by `uiNavigation`; a live change re-lays out the open window through `Theme.Windows`.
  - Text: `Theme.Text` (`Create`, `Register`, `Apply`, `Measure`, `Fit`, `FitButton`, `OnFontsChanged`, `Refresh`, `SetOffset`,
    `Upper`, `SetComposed`, `FitCell`, `MutedCell`), also exposed as `Theme.CreateText`,
    `Theme.OnFontsChanged`, `Theme.MeasureText`, `Theme.FitText`, `Theme.FitButton`, `Theme.RefreshFonts`,
    `Theme.SetFontOffset`. `Text.Fit(fs, text, maxW)` cuts the text with `…` at whole UTF-8 characters and keeps client escape
    sequences whole. Always assign a font before `FontString:SetText` (VERIFIED-ON-FOREVER requirement).
  - Icons: `Theme.Icon(tex, name, token)` and `Theme.Icons` (`Apply`, `Bind`, `Get`, `Has`, `Path`) over the generated
    `IconsData.lua`; window names are aliases in `Icons.lua` (see the icon rule below).
  - Windows and components: `Theme.Window.Create(def)` (`SIZES`, title bar, close, native button, content, navigation,
    resize bounds, Escape, combat guard) builds every window; `Theme.Window.MakeResizable` and
    `Theme.Window.RegisterEscClose` keep the position/size in `AgioDB.windowLayout[layoutKey]` and register Escape, and
    there is no `Theme.WindowShell`. The prototype components live in `UI/Theme/Components/`: `Theme.Button` (variants,
    icon, close, native, tab), `Theme.Fields` (EditBox, SearchBox, money input), `Theme.Panels` (panel, popup, section
    header, scroll frame, KPI card), `Theme.Table`, `Theme.Toast`, `Theme.Tooltip`, `Theme.Choice` (minimal picker),
    `Theme.Menu` and `Theme.Dialog`. Every Agio window registers through
    `Theme.Windows.Register(key, { frame, close, relayout })`; `RegisterEscClose(frame)` adds a named frame to
    `UISpecialFrames` (deferred until combat ends), so Escape hides it. The farm widget is the exception: Escape does
    not close it. `Theme.Windows.Frames()` lists every frame built by `Theme.Window.Create` with its key and live
    `minW`/`minH`/`maxW`/`maxH` bounds (weak keys; read by the QA dev size overlay).
  - `Theme.Window.MakeResizable(frame, layoutKey, minW, minH, maxW, maxH)` (called by `Theme.Window.Create`):
    `SetResizable(true)`, `SetResizeBounds`, bottom-right drag handle (`StartSizing("BOTTOMRIGHT")`), persisted in
    `AgioDB.windowLayout[layoutKey]`.
  - **Size badge while resizing.** While the handle drags, a small badge (the paint role `sizebadge`) sits 18 px from the
    bottom-right corner of the window, inside it, and shows its size as `W × H` at 100 % scale. At a limit it adds
    ` · mínimo` (en: ` · minimum`) when the width or the height is at its minimum, or ` · máximo` (en: ` · maximum`) at its
    maximum (the minimum wins). The text changes only when the size or the limit changes. The badge is hidden when the drag
    ends (mouse up or drag stop) and when the window is hidden mid-drag, which also ends the drag.

### Item catalog search and the shared matcher (`Agio.ItemMatch`, `Agio.ItemCatalog`)

- **Strict match (`Agio.ItemMatch.Parse`, `Agio.ItemMatch.Matches`, `Agio.ItemMatch.Normalize`).** `;` separates the parts,
  each folded (case and Latin accents). A part matches as a plain continuous substring. A part that holds the whole word
  `lingote` or `lingotes` also adds the same part with `barra` or `barras`, and the reverse. `ingot` or `ingots` also adds
  `bar` or `bars`, one way only. The synonyms are extra parts, so they widen the search (a name matches when any part is in
  it). Whole words only: `barrana` is not changed. The client names the bar `Barra`; players say `lingote`. Kept for saved
  mail rules and every action that takes or sends mail.
- **Wide match (`Agio.ItemMatch.ParseWide`, `Agio.ItemMatch.MatchesWide`, `Agio.ItemMatch.ClassifyWide`,
  `Agio.ItemMatch.NormalizeWide`).** Used by search boxes that only list things (including the Farm sound picker). `;` and
  `,` separate searches; leading, trailing and doubled separators are dropped and never create an empty search that matches
  everything. Full-width and Arabic commas are not treated as separators (only ASCII `;` and `,`). When the typed or pasted
  text contains a comma and its normalised full form matches the target name (exact or start of name), that match ranks
  strictly first (`0`, ahead of `1`–`4`) so a name containing a comma (such as `"Thunderfury, Blessed Blade of the
  Windseeker"`) is not drowned by the matches of each half. Each part matches when every word is in the target name, in any
  order, at the start or inside a word. Extra spaces, apostrophes, hyphens and connecting words in the ten languages are
  ignored when other words remain in the part; Cyrillic capital letters are folded. Singular and plural forms are matched
  (`plural` option). One wrong, missing or extra letter in words of five or more letters is accepted only when nothing else
  matched (`fuzzy` option). Each option can be turned off on its own. Exact and "starts with" results come first where the
  list is ordered by match; matches that needed a typing correction come last.
- `Agio.ItemCatalog.FindByName(name)`: the lowest stored id of the name. When that id is replaced by another name, the next
  lowest id of the old name takes it, so a name shared by several items is still found.
- `Agio.ItemCatalog.SearchNames(text, limit)`: the stored names that match the text under the **strict** matcher
  (`Agio.ItemMatch.Parse`, `Agio.ItemMatch.Matches`), one id per name (the lowest), sorted by name. Kept strict because
  `AuctionApi.ResolveItemID` uses it to resolve a name to an item ID and feed actions.
- `Agio.ItemCatalog.SearchSellable(text, opts) -> hits, total`: every stored id that matches under the **wide** matcher
  without typing correction (keeps synchronous 20k-item scans under 5 ms/frame in plain Lua 5.1; folded wide keys are cached
  lazily and dropped on index reset), including every id that shares
  a name, and the entries of `opts.extra` (a browse index: names not stored yet; a stored one is left to the stored pass).
  Ranked: `opts.isKnown(id)` first (an item with a market price), then a name that starts with a part, then a word of the
  name that starts with one, then the name, then the id. Left out: `opts.exclude(id)`, and every item that is not
  proven sellable (#195). The proof is a market price (isKnown), or a stored record whose bind type is known and which the
  Auction House takes (the rule of `IsAuctionable`), with a name that is not one of the game's internal items ("Monster - ...",
  "[PH]", "(DNT)", "DEPRECATED"...). An entry of `opts.extra` that is not stored needs the market price. `hits` holds at most `opts.limit` items; `total` is every match after the exclusions.

## Preferences (`Agio.ConfigSchema`, `Agio.Config`)

- **Schema.** `Agio/Core/ConfigSchema.lua` declares every key of `AgioDB` once: kind, configuration page, default and bounds. The
  configuration window builds its pages from it, and the offline tests check its page registry against it. A new preference is
  declared here first.
- **Data retention** (`Agio.DataRetention`, `Core/DataRetention.lua`). `dataRetention` is how long Accounting and Farm keep their
  records: `30D`, `60D`, `90D`, `180D`, `365D` (the default) or `forever`. `DataRetention.Days(choice)` gives the days, nil for
  `forever`; an unknown value reads as the default and is logged as `dataRetention.invalid` (warn). The modules read it at their
  login purge (`Accounting.PurgeRetention`, `FarmHistory.Prune`).
- **Mutually exclusive keys.** `ahAskMode` and `ahGoblinMode`: exactly one is on. Both on keeps `ahGoblinMode`; both off turns
  `ahAskMode` on.
- **Init (`Config.Init`, at load).** The defaults are applied, the bounded values are sanitised and the exclusive groups
  are normalised. The addon carries no saved-variable migrations (see `docs/spec/07-THEME-AND-PRESENTATION.md` §8).
- **Read and write.** `Config.Get(key)` reads a value. `Config.Set(key, value)` sanitises it, stores it and emits
  `CONFIG_CHANGED(key, value)`; a change is logged at info. Only the configuration window writes preferences, with the exceptions
  listed in `AGENTS.md` (the Buy quantity unit, `ahQtyUnit`).
- **Window state.** Window positions and sizes are not preferences: they live in `windowLayout.*` (`Config.GetLayout`, `Config.SaveLayout`).

## Grid columns (`Agio.GridColumns`, `Core/GridColumns.lua`)

- Three grids can be rearranged: the accounting grid (`acc`, `accColumns`, `accColumnOrder` and `accColumnAlign`, edited on the Accounting page; the Objetos table of the Accounting window reads them live), the profit advisor
  (`prof`, `profColumns` and `profColumnOrder`) and the Deals window (`deals`, `dealsColumns` and `dealsColumnOrder`).
- Each grid has a fixed first column (the item, or the recipe for the advisor) that is always shown first and is never offered
  as a chip. The other columns can be shown or hidden and reordered in the Columns section of their configuration page.
- Defaults show every column unless the catalog entry declares `default = false`. The accounting grid starts with seven
  visible columns (Objeto, Comprados, Gastado, Vendidos, Cobrado, Balance and Tienes); Costo/u, Pendiente, Margen,
  Expirados and Perdido start hidden. A missing or unknown saved value reads as the default.
- The API: `GridColumns.Catalog(grid)`, `Movable(grid)`, `Keys(grid)`, `DefaultVisible(grid)`, `DefaultOrder(grid)`, `Visible(grid)`
  (the shown movable columns in order), `IsVisible`, `GetOrder`, `VisibilityAfter(grid, key, shown)` and `OrderAfter(grid, fromIdx, toIdx)`.
  The configuration window computes the next value through these and writes it with `Agio.Config.Set`, so `CONFIG_CHANGED` reaches
  every grid live.
- Column widths are computed by the addon for the window it is in. A player cannot resize a column with the mouse.

## Search boxes (`Theme.SearchBox`, `Theme.OnSearchSubmit`)

- Every search box is `Widgets.SearchBox` (the template's own box, with the magnifier on the right and the clear button).
- A search is submitted by **Enter** or by a **click on the magnifier**. The owner registers its handler with
  `Theme.OnSearchSubmit(editBox, fn)`; the handlers run in order after the box loses the focus. The template's own handlers
  stay in place: a window hooks them and never replaces them.

## Sounds (`Agio.Sounds`, `Agio_Farm/Core/Sounds.lua`)

A curated list of well-known SOUNDKIT entries, by name. The list holds the names only: `Agio.Sounds.Resolve(name)` reads the id
from the client's global `SOUNDKIT` table when it is used, so an entry the client lacks is never played and is left out of the
picker. The names are identifiers: a label is derived from each name (`Agio.Sounds.Label`, "LOOT_WINDOW_COIN_SOUND" reads
"Loot Window Coin Sound") and is not translated.

- `Agio.Sounds.CATALOG`: the names, in picker order (about 40, checked against the client's SoundKitConstants). `Agio.Sounds.DEFAULT`
  is `LOOT_WINDOW_COIN_SOUND`.
- `Agio.Sounds.Entries()`: the `{ name, label }` entries the client has.
- `Agio.Sounds.Known(name)`: true when the name is in the list and the client has its id. `Agio.Sounds.OrDefault(name)` returns the
  name when it is known, otherwise the default.
- `Agio.Sounds.Play(name)`: plays the entry once through `PlaySound(id)`; returns true when the client accepted it. A name that
  is not known is logged (warn `sound.unknown`) and not played. Errors of the call are logged by `Agio.SafeCall`.

Used by the valuable loot alert (`docs/spec/09-FARM.md`) and by the sound picker of the configuration window.

## Pricebook registry (`Agio.Pricebook`)

The Agio Sync tables live in four addon folders (`Agio_Prices`, `Agio_History`, `Agio_Houses`, `Agio_Realms`), and each addon has its own
namespace, so every table is handed to the core here (`Agio/Core/Pricebook.lua`; the folders and their publish files are in
`docs/spec/02`, "Where the Agio Sync tables are").

- `Agio.Pricebook.Set(kind, tbl, info) -> boolean`: publishes a table of kind `active`, `status`, `extras`, `history`, `houses` or `realms`.
  A value that is not a table, or an unknown kind, is not published. A publish is logged (`pricebook.published`, with the row
  count) and fires `PRICEBOOK_PUBLISHED` with `{ kind }`. The optional `info` says where the table came from
  (`origin`: `file`, `copy` or `mixed`), its `date` and the `ms` it took, for the log.
- `Agio.Pricebook.Origin(kind) -> string|nil`: the origin of the published table.
- `Agio.Pricebook.Get(kind) -> table|nil`: the published table, nil while its addon is not loaded.

`Agio.SavedPrices` (`Agio/Core/SavedPrices.lua`) stands between the folders and the registry: it compares each file with its copy in
the saved variables and publishes the best one (rules in `docs/spec/02`, "Saved copy of the Agio Sync tables").

- `Offer(folder, ns, fields)`: the publish file of a folder hands over its tables; `fields` maps each kind to its field of `ns`,
  which is emptied.
- `Settle(folder) -> boolean`: compares and publishes what the folder offered. Called at the `ADDON_LOADED` of the folder and after
  each load on demand; the second call does nothing.

`Agio.PriceDates` (`Agio/Core/PriceDates.lua`) is the one comparison of two dates of prices: `DayOfIso(text)` and
`IsNewer(a, b)`, with `{ hour, day }` on each side.

`Agio.PriceRows` (`Agio/Core/PriceRows.lua`) is the only reader of the rows and of the history of these tables, in the raw and in the
compact form (`docs/spec/02`, "Compact form of the prices"). Nothing else walks `items.data`, the `data` of a house or the `items` of the history.

`Agio.FrameJobs` (`Agio/Core/FrameJobs.lua`) runs long work in small steps: `New({ log, budgetMs, pauseInCombat })` gives a queue with
`Start(name, body, onDone, valid, onAbort)`, `Pace()` (called by the body between small pieces of work) and `Reset()`. The packing of the prices and
`Agio.ItemCatalog` use it.

Only the market provider (`Agio/Adapters/MarketProviderAdapter.lua`) reads the published tables; the prices still go through
`Agio.PriceEngine` (see `docs/spec/02`).

## Website price files (`Agio.WebPrices`)

`Agio.WebPrices` (`addons/Agio/Core/WebPrices.lua`) receives the price files that a player downloads from the website into the
optional folder `Agio_WebPrices` (not part of this repository or the release ZIP). `Agio_WebPrices` depends on `Agio`, lists
every possible house file in its TOC (missing files on disk are normal and ignored by the client, since the player copies only
their own house files), and calls `Agio.WebPrices.Add(tbl)` once per present house before login (normally the player's own
faction house and the neutral house).

- `Add(tbl) -> boolean`: validates the schema (`"agio.web_prices"`, `schema_version = 1`) and field types. A broken file or a
  newer `schema_version` is ignored with one warning log and one short notice per session.
- Scope filtering: accepted tables are kept pending until the player's region and ruleset are resolved, then only houses of that
  region and ruleset are kept and the rest are dropped. A house added after that fires `PRICEBOOK_PUBLISHED` with kind `web`. When only files of other realms were loaded, one short notice per session
  names `agioah.com`.
- Nothing is copied to `SavedVariables` and nothing is decoded until read. Rows and daily history are read lazily through
  `Agio.PackedRow` and the market provider's history decoder, and exposed only through `Agio.PriceEngine`.
- Source label: es `"Descarga web"`, en `"Web download"` (`Agio.WebPrices.SourceLabel()`).

## SavedVariables (stores)

1. `AgioDB` - Hot settings, window layouts, shopping lists, mail history and alt rules, accounting ledger, the latest price of every item the core has seen (`latestPrices`, see `docs/spec/02`), the last known prices of the other houses (`houseLatest`) the list of history requests for Agio Sync (`historyWanted`), and the price download preference that Agio Sync reads (`priceDownload`, see `docs/spec/02`). The farm addon keeps its loot session and its archive in `AgioFarmDB` (see `docs/spec/09-FARM.md`).
2. `AgioHistoryStore` — The price history of the relevant items (daily and hourly, per series), owned by the load-on-demand addon `Agio_History` (see `docs/spec/02`).
3. `AgioPricesCopy`, `AgioHousesCopy`, `AgioRealmsCopy` and `AgioHistoryCopy` - The saved copies of the Agio Sync tables, each in the saved file of an addon that holds nothing of the player (see `docs/spec/02`).
4. `AgioLogDB` - Structured operational log, one list per day, last 7 days.

## User feedback: toasts, never chat (strict)

- Everything the addon tells the player is a toast: `Agio.Kit.Notify(text, kind, duration)` with kind `info`, `success`, `warn` or `error` (default duration 3.2 s). Saved, reset, cleared and done confirmations are `success`; busy, duplicate and already-queued notices are `info`; refusals (COD, no item, no gold, bags full, stale mail, self-recipient) and stalled queued takes are `warn`; a failed client call is `error`.
- `Agio.Print` (chat) is used only for the slash command output of `Core/Init.lua` (`/agio ...`). Debug output goes to the structured log. `tests/chat_feedback.lua` fails on any other chat call.
- When the player has turned toasts off (`uiToastsEnabled`), the toasts are suppressed and logged at debug level. The Alerts page of the configuration window then shows its reason in the hint of the toast position row.

## Icon-only controls (strict, all windows)

- A small control that only shows a glyph (hide, remove, block, ignore, favorite star) is **the icon alone**: no button frame, no background, no border, no text. The icon is dimmed at rest, full brightness on hover, and carries a translated tooltip that names the action.
- Every UI glyph is one of the prototype icons generated into `Agio/UI/Theme/IconsData.lua` (PNGs in `Agio/Media/Icons/`), drawn by name through `Theme.Icon` / `Theme.Icons.Apply` or `Theme.Icons.Bind`; no window writes a texture path by hand. Window names are aliases in `Agio/UI/Theme/Icons.lua` (`blocked` -> `eyeoff`, `close` -> `x`, `favorite` -> `star`, `lists` -> `list`, `menu_*` -> the prototype menu icons, and so on); `Agio.Kit.Icons` exposes the path table. Content textures (`agio`, `minimap`, `agio_mark`, `minimap_mark`) keep their own files. Agio draws no WoW icon; item icons and the minimap content are the same everywhere.
- **Grid cells.** `Theme.FitCell(fs, text)` (also `Theme.Text.FitCell`) cuts a cell's text with an ellipsis to the width its column gives it (one line; a cell with
  no width yet preserves the text whole and re-fits on `OnContainerShown` once laid out, and `Text.Fit` preserves the full
  text instead of returning bare `"…"` when `maxW <= 0` or the width is smaller than the ellipsis). The cell's room is read with
  its whole text set, so a cut text never sets the room, and a cell where no character fits beside the ellipsis keeps its whole
  text (no bare `"…"`) until its next pass gives a room. `Theme.MutedCell(fs)` (also `Theme.Text.MutedCell`) gives a secondary cell the muted colour (the prototype's `.m`), painted at
  each render. Every grid of the windows uses these two: no window keeps its own copy.
- **Check boxes.** Every check box is the prototype's `.ck`: `Agio.Theme.Choice.CreateCheck(parent, { size, checked, enabled, onChange })`,
  a square (16 px by default; a place that is tight asks for its own size, such as 14 px in Professions > Alts), with a line border,
  the field background when off, the accent fill and the check mark on the accent colour when on, painted with the role `check`.
- `Agio.Json` (`Agio/Core/Json.lua`): `Encode(value, { pretty })` (sorted keys; an empty table is `[]`) and
  `Decode(text)` (returns `nil, "reason at byte N"` on error, `Agio.Json.Null` for null, depth limit 64). No `loadstring`.
- `Agio.Kit.Icons.blocked` (the prototype's `eyeoff` glyph, `Media/Icons/eyeoff.png`) is the single icon of every hide, remove, block and ignore action. `Agio.Kit.Icons.person_blocked` resolves to the same glyph; it names the blocking or hiding of people, such as the mailbox contacts. `Agio.Kit.CreateIgnoreButton(parent, size, tooltip, onClick, opts)` builds that control and is the only way to make one; `opts` tunes it per place (`iconSize`: glyph side inside the click area, `restAlpha`, `hoverAlpha`, `glow`). On hover the icon goes whiter than its plain white: an additive copy of the glyph is laid over it (`glow` 0.6 by default). Item lists use a discreet glyph (`iconSize` 10, `restAlpha` 0.3) so it never outshouts the row text. The favorite star is the same kind of control: just the star, filled when the item is a favorite.
- A window never adds a text or framed button for an action an icon already covers.

## Window tabs

- The sections of a window are laid out by `Theme.Nav` following `uiNavigation`: bottom tabs in the footer band (`tabs`), a 196 px side bar (`side`) or a 72 px icon rail (`rail`). Auction House and Accounting Dashboard use it; the configuration window has no tabs: each of its pages is one column of sections (`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`).
- A window's footer bar is always inside the window. Its controls (the Auction House Full Scan button, loading bar and gold text) stay inside, next to the tabs or the bottom edge in side/rail mode.
- Controls that belong to the active view (a view selector, a period filter, a search box) live with that view, at the top of its content, never on the navigation bar.
- Mode buttons that only change how one list is filtered or shown inside a view (Categorías | Más vendidos, i.e. Categories | Top sellers, in the Buy list) are not window tabs and stay where their list is.
- Window sections: Auction House (Comprar | Vender | Sniper | Mis Subastas); Accounting window (Visión general | Movimientos | Objetos, and Farm while the Agio_Farm addon is loaded); Mail (Buzón | Envío masivo | Contactos | Alts); Professions (Ganancia | Fabricación | Materiales | Cooldowns | Sin conocer); Deals (Componentes | Equipamiento | Otros). The configuration window has no tabs. Their navigation follows `uiNavigation` (bottom tabs, side bar or icon rail).
- Not sections: the Buy list modes (Categorías | Más vendidos; Categories | Top sellers), the Mis Subastas filter (Todas | Activas | Vendidas; All | Active | Sold), the Dashboard period filter and the side list of configuration modules.
- A bottom tab or footer button with `_twPinnedWidth` keeps that width: Blizzard's own select or resize never changes it (the tab refit runs after the select).

## Attention blink (`Agio.Motion.SetAttention`, `Agio.Motion.HasAttention`)

One blink that asks the player to look at a control until they act on it. `Motion.SetAttention(target, active, opts)` starts
it (`active` true) or stops it; calling it again with the same state changes nothing. `Motion.HasAttention(target)` says
whether it is on.

- `opts.part` says what blinks. `"all"` (the default) pulses the whole control with the accent glow, as the "?" button does
  while its tour is pending. `"text"` blinks only the label (`target._label`, or `opts.label`) and leaves the control
  steady. The text keeps its colour: the theme repaints it on every restyle, so the blink changes only its alpha.
- The blink runs between alpha 1 and 0.25 over 1.0 s, looping (`Motion.Pulse`). Stopping it restores the rest alpha.
- With the animations off (the setting, or `Motion.SetSuppressed`) the target is steady at full alpha and nothing animates. A
  change of the setting while it runs makes it steady at once.
- The blink stops while the target is hidden and starts again when it is shown (the target's `OnShow` / `OnHide` hooks,
  added once per target).
- Users: the "?" button while its tour is pending; the Auction House "Mis subastas" entry after a sale (`part = "text"`, until
  the tab opens or the window closes); the Mail refresh button while mail waits on the server.
- Not users: the Auction House stale-offers blink (`Motion.Blink`) and the Sniper / scan breathing (`Motion.SetPulse`). They
  keep their own effects.

## Guided tour (`Agio.Tour`, `UI/Tour.lua`)

A guided tour explains the main zones of one window section, top to bottom as the eye reads it: what the zone is for and
what the player gets from it. There is **one** tour per section: the first time the section is shown and the "?" button run
the same steps. It is built on the theme (`Agio.Theme`, section 10 of `07-THEME-AND-PRESENTATION.md`, "Guided tour look").
The core engine is `addons/Agio/UI/Tour.lua`; the steps and their texts belong to the module that owns the window, in
`UI/Tours/<Name>.lua` (texts in the `Agio.Strings` namespace `tour_<name>`, es and en, in the same change).

### Public API

- `Agio.Tour.Register(def)`: declares the tour of one section. `def.window` is the window's theme key (`Theme.Window.Create`
  `key`), `def.section` the section id the window uses or `"_"` for a window without sections, `def.strings` the namespace
  of the texts, `def.steps` the ordered steps.
- `Agio.Tour.Get(window, section)`: the tour of a section, or the window's `"_"` tour, or nil.
- `Agio.Tour.AddHold(fn)`: a module adds a check that keeps a tour from starting by itself while `fn()` returns true (see
  "Automatic start"). Modules register their own holds (for example a Full Scan or a purchase confirmation).
- `Agio.Tour.Start(window, cause)`: starts the tour of the window's current section. `cause` is `"auto"` (the first time,
  the blocks below apply) or `"button"` (the "?" button). Returns `true` when it started. It refuses in combat, when the
  window is not shown or has no tour, and while a modal dialog or menu is open.
- `Agio.Tour.IsPending(window)`: true when the current section has a tour that the player has not finished and that is not
  running now (the "?" blinks).
- `Agio.Tour.HasTour(window)`: true when the window has a tour for its current section (the "?" is shown only then).
- `Agio.Tour.Attach(frame, key)`: called by `Theme.Window.Create` for every window frame. It is the only hook a window needs.

### Steps

- A step is `{ at = fn(window), title = key, text = key, reveal = fn(window)|nil, mouse = string|nil }`. `mouse`
  (`"left"`, `"middle"`, `"right"`, `"drag"`) is given only for a real mouse action of the zone; the card then draws a small
  mouse with that button lit.
- A tour has 4 to 6 steps per section (3 to 4 in small windows and in the configuration pages): the main things only. Small
  neighbours share one step; what any player guesses and the rare options are left out. Texts are one sentence, at most
  110 characters in each language, and start with what the player gets. The Auction House Buy tours (`buy` and
  `buy_browse`) also append the buy lists window's shared steps near the end and close on its minimize button or strip, so
  they are longer; the buy lists window has no tour of its own (no "?", no automatic tour, no separate registration). The
  list steps are written and registered once in `Agio_AH/UI/Tours/Lists.lua` (strings in `tour_buy`), shared by both tours.
  In browse mode a list step whose control does nothing there is skipped (the refresh step).
- `at` runs when the step is shown, never at load. It reads the live frames, creates nothing and returns the frame to light,
  a list of frames (their joined box), or nil when the zone is not there (hidden, module off, Agio Sync missing, one tab only).
- A step whose zone is nil or not visible is **skipped and not counted**: the counter ("2 de 7") counts the visible steps.
- `reveal` scrolls the zone into view with the window's own scroll function, before `at` is read again. It changes nothing else.
- `at` and `reveal` run through `Agio.SafeCall`: an error skips the step and writes a log entry.
- A step never clicks, selects, searches, buys, writes a preference or changes a list.
  - **Exception (Buy tour preview, owner request):** in the Auction House's `buy` and `buy_browse` tours, `reveal` may select
    the first visible item when none is selected, and in the live `buy` tour (never in `buy_browse`) when nothing is known it
    may pick the first category through the normal request gate (up to three categories if earlier ones answer empty, never
    while a purchase, posting, cancel, Full Scan or Sniper runs), wait for the browse index event and for rows and offers, and
    mark an offer around the middle of the drawn offers on the middle-click step (the first from there upward, also past the drawn page, whose
    profit batch has a profitable offer that fits on screen with it, else the last markable one; with one or two offers the last) through the real middle-click
    path when the player has no mark. While
    waiting or after a timeout, steps that need an item explain it in words instead of lighting an empty place. In
    `buy_browse` with no data, zero queries are sent and the tour shows only the steps that make sense plus a Full Scan
    hint. It never buys, confirms or posts, never writes a preference, never replaces the player's selection or mark (any
    player action cancels the probe), and on `onEnd` it clears its mark and restores the quantity while keeping the category
    it opened.

### Automatic start (the first time)

- A tour starts by itself the first time its section is shown: about 0.3 s after the window's opening fade. The same happens
  the first time the player enters each other section of the window.
- **One automatic tour per opening.** A second new section entered in the same opening starts its tour only when the player
  did not leave the previous one and at least 1.5 s have passed since the last mouse press, so it never interrupts an
  action. After the player leaves a tour in an opening, no more automatic tours start in that opening.
- Saved per account as state, not as a preference, in the current shape only (no migration):
  - `tourSeen[window][section] = true`: the section's tour reached its last step (**Listo** / Done). Only that section is marked.
  - `tourSilenced[window] = true`: **Salir** / Leave, **Escape**, or closing the window while its tour runs silences the whole
    window. Its later sections do not start by themselves; the "?" button still runs them.
- A tour never starts by itself while any of these holds. When the block ends (combat ends, the welcome closes, the dialog or
  menu closes, or the running tour ends) and the window is still open and unseen, it starts then once with the usual delay,
  never in combat and never over another guide:
  - combat;
  - the welcome is open, or the account has no finished welcome (`welcomeStatus` missing);
  - another tour runs, or a modal dialog or menu is open;
  - a Full Scan or a purchase confirmation runs (through `AddHold`);
  - Agio_QA is open, or the animations are suppressed (`Agio.Motion.SetSuppressed`, the offline viewer and QA);
  - the window was opened by another one (a window docked with `Theme.Window.KeepTogether`, such as the lists window): it waits
    until the player clicks inside it, then starts.
- Nothing is marked when a tour does not start.

### Running a tour

- **Siguiente** / Next moves on; **Atrás** / Back returns; **Listo** / Done on the last step ends and marks the section.
- A **left click on the dimmed area** moves on. On the last step it does not pass the end: the main button pulses instead.
  The lit zone itself takes no clicks.
- **Left** and **Right** move, **Enter** moves on, **Escape** leaves the tour and silences the window; the window stays open.
  Other keys propagate to the game.
- Combat starts end the tour at once without silencing it.
- A section change ends the tour of the old section without marking anything. The first-time rule of the new section then applies.
- The tour follows its window: moved, resized, relayout, text size, language, skin and navigation change repaint and re-measure
  it. A change of the window's shown section, or the window closing, ends the tour (closing silences it, see above).
- A step's zone may be in another window (the buy lists window docked beside the Auction House). The overlay covers the
  joined area of the tour's window and the zone's window, stays above both windows (strata and level), shields the lit
  zone in the other window too and places the card avoiding both windows when possible. A relayout, resize or drag of
  that window refreshes the running tour; hiding it skips the step as any zone not on screen. The guide never opens,
  minimizes or changes the lists window except for the group step's existing scroll reveal.
- The tour is drawn by frames that the client has (see the look in `07-THEME-AND-PRESENTATION.md`); the frames are built on the
  first tour and reused. Nothing runs per frame when idle: no `OnUpdate` outside an animation, and opening a window costs one
  table lookup when it has no tour.

### Title bar "?" button

- Shown in the title bar directly left of the native button when it is shown now (left of the close button when the native
  button is hidden or there is none), only when the window has a tour for its current section, never in the welcome. Its
  position follows `IsShown` of the native button, not the window's definition: offset 68 with it, 38 without it, updated
  whenever the window shows or hides its native button. Its tooltip is "Guía de esta ventana" / "Guide to this window".
  Clicking it runs `Agio.Tour.Start(window, "button")`, the same steps as the first time. The `titleExtra` controls move left
  by the button's width when it is shown and by the native button's room when it is hidden, so they never overlap either;
  the native and close buttons keep their places.
- It blinks while the section's tour is not finished (`Agio.Tour.IsPending`), also after the player left it, and stops at the
  last step's "Listo" / "Done". It does not blink while the tour runs. The automatic start does not change.
- The buy lists window has no tour registration of its own: no "?", no automatic start, and its steps run only from the
  Auction House's Buy and browse tours. The seen marks (`tourSeen.ah.buy` and `tourSeen.ah.buy_browse`) keep working
  unchanged; no saved data migration is needed.

### Logs

- `tour.start` (info, `cause` `auto` or `button`, window, section); `tour.step` (debug, step, of); `tour.end` (info, `reason`:
  `done`, `leave`, `escape`, `close`, `combat`, `section`, `empty`, `restart`, and the duration); `tour.deferred` (debug, the
  reason an automatic start did not run); `tour.skipped_step` (debug, the step and the reason: `at` error, `reveal` error or
  no zone).
- No log line carries a secret or personal data.

### Tests

- `tests/tour_engine.lua` covers every rule above (run by `tests/run.lua`); every `tests/tour_<name>.lua` of a module's tour
  is loaded by `tests/run.lua` too.
- `scripts/ui_smoke.lua`: for each window, every registered tour is run from its first to its last step with the "?" button,
  in es and en, with the maximum text size; each card is on screen, no text is cut and at least one step resolves. The
  present smoke scenes never start a tour by themselves.

## Auction posting (Agio.AH.Api, Agio.AH.Post)

The posting code lives in the core (`Agio/Adapters/AH/`: `AuctionApi.lua`, `AuctionPostService.lua`,
`AuctionPostLedger.lua`, `AuctionGate.lua`). Every client call goes through `Agio.AH.Api`; the posting flow and the window rules
are in `docs/spec/03-AH-UI-AND-FLIP-RADAR.md` ("Sell tab").

- `Agio.AH.Api` (one client call each):
  - `PostCommodity(loc, durationIndex, quantity, unitPrice)` and `PostItem(loc, durationIndex, quantity, buyout)` return
    `ok, needsConfirmation`. `needsConfirmation` true means the client holds the posting until the player accepts its popup.
  - `ConfirmPostCommodity` and `ConfirmPostItem` take the same arguments and accept the held posting. They are called only from
    the confirmation modal's physical click.
  - `SupportsCopperValues()` is true only when the client says so; otherwise commodity prices are whole silver.
  - `GetAvailablePostCount(loc)` is the most units the client allows in one posting of that location, or `nil` when it does not
    report one.
- `Agio.AH.Post`:
  - `MAX_POST_QTY = 500`: the fallback cap, used only when the client reports no count.
  - `NEEDS_CONFIRMATION = "needs_confirmation"`: the result of `PostFromBag` when the client holds the posting.
  - `AvailableCap(bag, slot)`: the live cap of a bag slot, or `nil`. `RoundCommodityPrice(copper)`: rounds up to whole silver.
  - `PostFromBag(bag, slot, durationHours, qty, unitPrice, context)`: the only posting entry. It clamps the quantity to the cap,
    passes the gate, and returns `true` (sent, held for the ledger), `false, NEEDS_CONFIRMATION` (waiting for the player), or
    `false, refusal` (the gate refused: `THROTTLED` or `BUSY`).
  - `GetPending()`, `ConfirmPending()`, `CancelPending()`: the single posting the client holds. `ConfirmPending` returns
    `false, "no_pending"` or `false, "confirm_failed"` when it cannot send it.
  - `CancelOwned(auctionID, itemKey, name, qty, unitPrice)`: cancels one of the player's own auctions (recorded only when the
    server confirms it).
- Events: `AUCTION_HOUSE_POST_WARNING` logs and hides Blizzard's popup; `AUCTION_HOUSE_POST_ERROR` drops the held or in-flight
  posting, releases the gate, shows the toast `post_error` and hides Blizzard's popup; `AUCTION_HOUSE_CLOSED`, a second posting and
  `Post.CancelPending` drop a posting that waits for its confirmation (event `AH_POST_CANCELLED`).
- Gate (`Agio.AH.Gate`): `Gate.SetBusy(flag, kind)`. A posting waiting for its confirmation does not hold the gate; every busy
  state is released by its answer or after `Gate.AH_BUSY_TIMEOUT` (5 s). `Gate.StopAll(reason)` drops the parked and held
  requests (nothing is sent), ends the purchase hold and releases the busy flag; `AUCTION_HOUSE_CLOSED` and the `R` refresh use it.
- Logs: `ah.post` (`post.attempt` for every client call with its arguments, `post.confirm_needed`, `post.confirm`,
  `post.cancelled`, `post.error`, `post.qty.clamped`, `post.price.rounded`).

## Inventory contract (Agio.Inventory)

**Status.** The contract is implemented: the store and capture, the `inventorySources` preference, the `INVENTORY_CHANGED`
event and the offline tests of section 7. Every reader of section 1 reads through `Agio.Inventory`. The Accounting window reads no
client inventory (section 6). The craft cost with owned stock (`Agio_Professions/Modules/CraftProfit.lua`, `opts.owned`)
is not fed today. The in-game checks listed below are still open. Contract entry: `docs/spec/contracts.json`, `inventoryContract`.

### 1. Purpose and rule

`Agio.Inventory` (`Agio/Core/Inventory.lua`, capture in `Agio/Data/InventoryCapture.lua`) is the single core
owner of one question: how many units of an item does each character own, and where. It answers for every module.

**Rule:** no module reads bags, bank, mailbox attachments, owned auctions or another addon's data to
obtain a count. Only `Agio.Inventory` answers counts. Slot-level actions (posting from a bag slot, taking a mail
attachment, moving an item) keep their client calls in their adapters, because they need a slot address and not a
count. Those reads never feed a displayed count.

Readers. Each one reads counts through `Agio.Inventory` and nothing else:

| Consumer                                                                                            | Reads through `Agio.Inventory`                                                                                                                                           |
| --------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Tooltip line "Stock en cuenta", `Agio_Tooltips/Tooltips/ItemTooltip.lua` (`ReadStock`)              | `GetCount(itemKey, { scope = "account" })`; the value only, `—` when there is no count (no notes)                                                                        |
| Side chart stock line, `Agio_AH/UI/SideChartPanel.lua` (`ReadStockText`)                            | `GetBreakdown(itemKey)` (character scope): the units by source, then the notes                                                                                           |
| Sell list counts, `Agio_AH/UI/SellView.lua` (`RenderBags`)                                          | `GetCount(itemKey, { scope = "character", sources = { "bags" } })` for the shown units; the rows and the posting still come from the sellable slots (`ScanSellableBags`) |
| Craft cost with owned stock, `Agio_Professions/Modules/CraftProfit.lua` (`opts.owned`, `ownedSunk`) | not fed today; later                                                                                                                                                     |

Stale and missing sources have no status text: the tooltip shows values only, and the item finder shows no note lines
(#150). The module that wrote that text (`Agio/UI/InventoryStatus.lua`) is removed.

Buy views (`Agio_AH/UI/BuyView.lua`) read no owned count; any future owned count there reads `Agio.Inventory`.

### 2. Data model

- **Storage:** `AgioDB.inventory`, in the existing `AgioDB` SavedVariables. It is declared in
  `Agio/Core/ConfigSchema.lua` as `Page.STATE` (state, not a preference). No new SavedVariables file.
- **Shape:**

```
AgioDB.inventory = {
  schema = 1,
  chars = {
    ["<Name Surname>@<realmKey>"] = {       -- key of the Agio.Characters registry
      guid = "<UnitGUID or nil>",
      ts = <unix seconds of the last change>,
      sources = {
        bags    = { ts = <s>, complete = true, items = { [2589] = 40, [4306] = 3 } },
        bank    = { ts = <s>, complete = true, items = { ... } },
        mail    = { ts = <s>, complete = true, items = { ... } },
        auction = { ts = <s>, complete = true, items = { ... } },
      },
    },
  },
}
```

- Each source is a map `itemID -> count`, with its own capture time `ts` and a `complete` flag. Item keys are numeric
  item IDs; the API converts them with `Agio.ItemKey.Normalize` (`"i:<id>"`). A count of zero is never stored. A captured
  source that does not hold an item gives `0` for that item; a source never captured gives `nil`.
- **Never seen is nil, never zero.** A source that was never captured for a character is absent. `complete = false`
  marks a partial capture: an unreadable slot, a dropped secret value, a mailbox over its page limit, or the budget.
- **Character key.** The key is the `Agio.Characters` registry key (`Name@realmKey`, the `key` field of
  `Characters.GetAll()`), not the accounting key (`Name-realmKey`). The record's `guid` is stored so a re-keyed character
  is found again. When the registry moves a character to another key (same `guid`), the snapshot moves with it at login:
  when the target key already has a snapshot, each source keeps the one with the newer `ts`.
- **Logged-in character key.** `Agio.Inventory` finds the key with `Agio.Characters.GetCurrentKey()` (`Agio.Characters`
  above): the live read, else the key resolved earlier in the session. No key is
  invented when neither gives one.
- **Live sources.** The logged-in character's bags and bank are not read from their snapshots for counts (section 4). The
  snapshots still hold the captured items: they name the candidate items of a totals read, and they are checked against
  the client (section 3, validation).
- **Budget:** at most 1000 distinct items per source per character. A capture beyond it keeps the first 1000 items in
  scan order, sets `complete = false` and logs `inventory.source_skipped` (reason `over_budget`).
- **Pruning:** `Agio.Inventory.ForgetCharacter(key)` removes a character. At login a source older than 90 days is dropped,
  a source name this version does not support is dropped with a debug log, and a character left without sources is removed.
- **Stale limits** (reported, never hidden): bags 3 days, bank 14 days, mail 3 days, auction 1 day.

### 3. Capture

| Source    | Refresh                                                                                                                                 | Read                                                                                                                                                                                                                                                 | Notes                                                                                                                                                                                                                                                                                                                                    |
| --------- | --------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `bags`    | `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD`; `BAG_UPDATE` and `BAG_UPDATE_DELAYED` (one read, debounced 0.5 s)                              | bag 0 to `Agio.AH.Api.LastBagIndex()` (backpack and bag slots, through `Agio.AH.Api.GetContainerNumSlots` and `GetContainerItemInfo`); the reagent bag (`Enum.BagIndex.ReagentBag`) is read as its own step when the range does not already reach it | Counts bound items too: they are owned. Empty slots (no `itemID`) are skipped.                                                                                                                                                                                                                                                           |
| `bank`    | `BANKFRAME_OPENED` (full read); while open, `PLAYERBANKSLOTS_CHANGED`, `BAG_UPDATE` and `BAG_UPDATE_DELAYED`; `BANKFRAME_CLOSED` (stop) | when `Enum.BagIndex.CharacterBankTab_1` exists: every existing `CharacterBankTab_n` index (1 to 9), each as its own step, never `AccountBankTab_n` and none of the old containers; otherwise the old path: the bank container (`BANK_CONTAINER`, -1), the purchased bank bags (`Enum.BagIndex.BankBag_1` onward, `NUM_BANKBAGSLOTS` of them) and the reagent bank (`Enum.BagIndex.Reagentbank`) | Read only while the bank is open. On close the last snapshot stays and its `ts` is not touched. A closed bank never writes zero. On the character bank tab path an unpurchased tab has 0 slots and is simply empty, with no `not_readable` mark; if all tabs report 0 slots the data is not ready, so no snapshot is written (a good one stays) and the read retries at most 5 times, 2 s apart (`start_skipped` debug, reason `bank_not_ready`; then `source_skipped` warn). On the old path, if a bank bag index cannot be resolved the capture is `complete = false` (reason `not_readable`). A reagent bank index the client does not have is logged (`container_unavailable`, debug) and skipped. |
| `mail`    | `MAIL_SHOW` (mailbox open); `MAIL_INBOX_UPDATE` while open (full read); `MAIL_CLOSED` (stop)                                            | `GetInboxNumItems()` (`numItems`, `totalItems`); `GetInboxHeaderInfo(i)` (eighth return, `hasItem`) for mails with an attachment; `GetInboxItem(i, j)` per attachment (`itemID`, `count`)                                                            | Attachments only. Sold-auction gold is not an item and is not counted. `totalItems > numItems` gives `complete = false` (reason `mail_over_page`); no automatic `CheckInbox`. Closing the mailbox (`MAIL_CLOSED`) mid-chunked scan aborts the read (`mail_closed`) and leaves the stored snapshot untouched. The shapes are listed as unverified in `Agio_Mail/Modules/MailApi.lua` and must be checked in game. |
| `auction` | `OWNED_AUCTIONS_UPDATED`; `AUCTION_CANCELED`; the owned list the Auction House already loads (`Agio.AH.Query.GetOwnedList`)             | rows with active status only (`saleStatus == 0`); the row `qty`                                                                                                                                                                                      | No extra server request. Sold rows (gold waiting in the mailbox) are not items and are not counted.                                                                                                                                                                                                                                      |

**Cost control.** No `OnUpdate` and no per-frame work. Each source has at most one pending job: a trigger that arrives
while the job waits is ignored, because the job reads the latest state. A trigger that arrives while the job is already
reading sets one follow-up read after it. A source is read at most once every 2 s. The bag read runs in combat (it calls no
protected function). Bank, mail and auction reads requested in combat wait for `PLAYER_REGEN_ENABLED`. Bag reads are
chunked, one bag per `C_Timer.After(0)` step, so the bank (up to 9 character bank tabs, or 7 bags on the old path) never
runs in one frame. Without `C_Timer` the steps run inline (the offline tests).

**Robustness.** Every timer callback and every step runs through `Agio.SafeCall`. An error releases its source at once
(the flags are cleared, so the next trigger starts a fresh read; the source never stays waiting or running). While the
logged-in character is unknown, the read waits 2 s and is tried again, at most 5 times; then it is given up with a
`source_skipped` warning, and the stored snapshot stays as it was. Every early exit is logged: a read postponed or
deferred (`start_skipped`), a closed bank, an unknown source, a partial or skipped source (`source_skipped`) and a
released source (`released`, warn).

**Validation against the client.** After a `bags` or a `bank` capture, while the bank is open and was captured in the
same opening, the captured bags and bank of the logged-in character are compared with the client's count
(`C_Item.GetItemCount`) for a sample of at most 25 item IDs (the lowest IDs held by either snapshot). A difference logs
`inventory.count_mismatch` (warn, with the number checked, the number of mismatches and up to 5 item IDs); a match logs
`inventory.count_match` (debug). The check only reports: it writes nothing.

**Capture does not depend on the preference.** `inventorySources` decides which captured sources count; the sources are
always captured, so a re-enabled source has data at once.

**Secret values.** Every `itemID` and `stackCount` is checked with `issecretvalue` (`Agio.AH.Api.IsSecret`). A secret value
is dropped, the source becomes `complete = false`, and one `inventory.source_skipped` warning is logged for the capture.

**Never captured:** the character and guild bank, account (warband) bank, void storage,
money (accounting owns gold), mail senders, subjects and bodies, auction buyers, item link text, and character data
beyond the registry key and `guid`.

### 4. Public API

All functions live on `Agio.Inventory`. `itemKey` is `"i:<id>"` (from `Agio.ItemKey.Normalize`). Any other input returns
`nil`. Caged pets (`p:` keys) are not counted. An unknown `scope` returns `nil`.

- **Options.** `scope`: `"character"` (default) or `"account"`. `charKey`: registry key for the character scope; default
  the logged-in character (`Agio.Characters.GetCurrentKey()`). `sources`: list of source names; default the `true` entries
  of `inventorySources` (section 5). An explicit `sources` overrides the preference for that call and is taken as given.
- **`GetCount(itemKey, opts) -> number|nil, status`**: the sum over the considered characters and the selected sources.
  `nil` when no selected source contributes. `status = { missing = <selected source names never captured for a considered
character>, stale = <bool>, complete = <bool> }`.
- **`GetTotals(opts) -> table<itemKey, number>`**: units per item for the scope and sources (same `opts`, plus an optional
  `itemKeys` list). Units only, no price. Items with no units are absent. The logged-in character's bags and bank are read
  live for the items in `itemKeys`; without `itemKeys` the candidate items are those of its bags and bank snapshots merged
  with the item IDs currently held in live bags (and open bank), so newly looted items appear before the next capture.
- **`GetBreakdown(itemKey, opts) -> rows`**: one row per considered character and source: `{ charKey, source, count, ts,
ageSec, complete, stale, enabled }`. `count` is `nil` when the source was never captured or is disabled. Rows are sorted
  by character key, then by source in the order `bags, bank, mail, auction`. For the logged-in character the `bags` and
  `bank` rows are live: `ts` is the read time and `ageSec` is 0.
- **`GetCharacters() -> { { charKey, name, realm, ts, sources } }`**: the registry characters that have an inventory
  snapshot. `sources` lists the captured source names.
- **`Subscribe(fn)`**: wraps `Agio.Events.On(Agio.Contracts.EVENTS.INVENTORY_CHANGED, fn)`. `fn({ charKey, source })`.
  `source` is `bags`, `bank`, `mail`, `auction`, `config` (the `inventorySources` preference changed) or `forget`.
  Emitted only when a stored value changes (content or `complete`), never on every game event and never for a `ts`-only
  refresh.
- **`ForgetCharacter(charKey) -> boolean`**: removes the snapshot of a character. Called by `Agio.Characters.Forget`.
- **`ValueUnits(totals, opts) -> copper`** (on `Agio.PriceEngine`): multiplies each item's units by
  `Agio.PriceEngine.GetReference` (the reference price rule of `docs/spec/02`). It is the only place where a count becomes
  money. The contract itself reads no price. An item without a reference counts 0.

**Logged-in character (live sources).** For the logged-in character, `bags` is `C_Item.GetItemCount(id, false)` (backpack,
bag slots and the reagent bag) and `bank` is `C_Item.GetItemCount(id, true, false, true)` (bank and reagent bank) minus the
bags, so the bank is never counted twice. A count the client does not give, or a secret value, is "no count" for that source. The live read is
two client calls per item, made only for the items a read asks for.

**Guarantees**

1. Account count = the exact sum of the character counts for the same sources.
2. A character count never exceeds the account count for the same sources.
3. A source never captured adds nothing and is reported (`status.missing`, breakdown `count = nil`). It is never 0.
4. A stale or incomplete source keeps its last values and is reported (`stale`, `complete`). It is never hidden.
5. The reads (`GetCount`, `GetTotals`, `GetBreakdown`) touch only memory and SavedVariables, except the live
   `C_Item.GetItemCount` read of the logged-in character's bags and bank (and discovering live bag/open-bank candidate
   item IDs for `GetTotals` without `itemKeys`). No other client call feeds a count, and no other addon is read for stock.

### 5. Configuration

- **Preference `inventorySources`** (`Kind.TABLE`, page `Page.DATA`, `booleanMap`):
  `{ bags = true, bank = true, mail = true, auction = true }`. The sanitiser drops unknown names (an entry it does not
  know is ignored), fills missing names with their default and accepts only booleans. It is read through `Agio.Config.Get`
  and written only from the configuration window.
- **Filtering.** The default `sources` of the reads is the set of `true` entries. An explicit `opts.sources` overrides it
  for that call. A disabled source appears in `GetBreakdown` with `enabled = false` and `count = nil`, and is excluded from
  every sum.
- **Control.** Data page of the configuration window: section `INVENTORY` (es: INVENTARIO) with one chip per captured source of
  the bags, bank, mail and auction, built from the page builder (`b.Section`, `b.Chips`), so the control has one definition. The control is built in
  `Agio/UI/Config/ConfigData.lua`; its es and en strings are in `Agio/UI/Config/ConfigStrings.lua`.
- **Live reaction.** `Agio.Inventory` listens to `CONFIG_CHANGED` for `inventorySources` and emits `INVENTORY_CHANGED` with
  `source = "config"`. The tooltip is read at each build; the sell list re-reads on the event while it is shown.
- **Checklist (one change, per `AGENTS.md`):** key and default in `Core/ConfigSchema.lua` (read through `Config.lua`);
  control in `Config/ConfigData.lua`; es and en strings; readers through `Agio.Inventory` only; live reaction (above);
  tests `tests/inventory_contract.lua` (the numbered tests of section 7, and the default and sanitising test of
  `inventorySources`).

### 6. Accounting use

The Accounting window reads the client inventory only for the Objetos `Tienes` column (the live held units, from
`Agio.Inventory.GetTotals` for the account or the selected character); the rest of its figures are the ledger's (purchases,
sales, expenses and expired units of the period, see `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, "Accounting"). The
ledger never stores inventory values.

### 7. Logging and tests

**Logging.** Module `inventory`, through `Agio.Log`. Each capture carries an `op`; the captures carry `duration`.

- `inventory.capture` (debug): `{ source, items, complete, duration }`.
- `inventory.changed` (debug): `{ source, items }`.
- `inventory.count_match` (debug): `{ checked }`; `inventory.count_mismatch` (warn): `{ checked, mismatches, examples }`,
  where `examples` are item IDs (section 3, validation).
- `inventory.source_skipped` (warn): `{ source, reason = "secret_value" | "not_readable" | "over_budget" | "mail_over_page" | "bank_not_ready" | "character_unknown" }`.
- `inventory.start_skipped` (info or debug): a read postponed (character unknown, bank not ready), deferred (combat) or skipped (bank closed,
  unknown source) with its `source` and `reason`.
- `inventory.released` (warn): `{ source, redo }`, a source freed after an error (its error is logged by `SafeCall`).
- `inventory.container_unavailable` (debug): `{ container, reason = "no_index" }`, once per container name and session, when the
  client has no index for a bag container (the reagent bag or the reagent bank); the read goes on without it.
- `inventory.pruned` (info): `{ sources, chars, rekeyed }`; `inventory.forget` (info): `{ removed }`.
- Errors go through `Agio.SafeCall`. No `catch` swallows an error silently.
- **Never logged:** registry keys, names, realms, GUIDs, item names, mail senders or subjects. Only counts, item IDs, source
  names, reasons and durations.

**Tests.** `tests/inventory_contract.lua`, `tests/inventory_capture.lua` and `tests/inventory_consumers.lua`, with synthetic
data in `tests/fixtures/inventory_fixtures.lua`. They are registered in `tests/run.lua` and are neither listed in a TOC
nor copied by the deploy script. Numbering follows `tests/inventory_contract.lua`; there is no test 8. The capture tests
also cover the character bank tabs (read and complete), account bank tabs (never read), and the zero-slots read that keeps
the old snapshot until a later read writes.

1. Account count = sum of the characters, two characters, three sources.
2. Character count never exceeds the account count.
3. A never-captured source gives `nil` in `GetBreakdown` and is reported in `status.missing`; a character with no source
   captured gives `GetCount` `nil`.
4. A stale source keeps its value and reports `stale = true`.
5. Bank capture only while `BANKFRAME_OPENED` is active; `BANKFRAME_CLOSED` keeps the last values.
6. Mail with `totalItems > numItems` gives `complete = false`.
7. A secret value is dropped, the source becomes incomplete, one warning is logged.
8. `INVENTORY_CHANGED` only when content changes; a preference toggle emits `source = "config"` and changes `GetCount`.
9. `ForgetCharacter` removes the snapshot and keeps the character forgotten.
10. The budget drops the 1001st item and sets `complete = false`.
11. Source guard, in the style of `tests/price_widgets.lua`: outside `Agio/Core/Inventory.lua` no module names
    `GetOwnedTotals`, `GetItemCount`, `ScanSellableBags` or `GetContainerItemInfo` except the entries of an allowlist, keyed by
    file and name. The allowlist is: `Core/Inventory.lua` (`GetItemCount`, the live read of the logged-in character), the
    bag read and the capture (`AuctionApi`, `InventoryCapture`), the posting from a bag slot (`AuctionPostService`, the
    sellable list of `SellView`), and the mail free-slot and attachment-room checks (`MailApi`, `MailFSM`). Every entry must
    be used: a stale exception fails the test.
12. `ValueUnits` calls only `GetReference`.
13. With an empty store the logged-in bags and bank are the client's count, split without double counting.
14. The live count of the logged-in character beats its stored bags.
15. No double count between the live character and the alts; a deselected source is excluded.
16. A capture of bags and bank is checked against the client count and a difference is logged as `count_mismatch`.
17. A `BAG_UPDATE` stores the new bag contents of the logged-in character.

**Consumer tests.** `tests/inventory_consumers.lua` (synthetic data from the fixtures): the tooltip account total as a value
only (no note for a stale or missing source); a source preference turned off changes the tooltip, the account count and the
announced event; the wording of the ages and of the notes shown outside the tooltip.

**Open in-game checks** (the offline tests cannot prove them):

- The bags, the bank opened and closed, the mailbox with attachments and with over 50 items, the owned auctions, and one alt login.
- The bank indexes (`Enum.BagIndex.CharacterBankTab_1`..`CharacterBankTab_9` on this client, or `BANK_CONTAINER`, `Enum.BagIndex.BankBag_1`, `NUM_BANKBAGSLOTS` on the old path) and the character bank tab data after `BANKFRAME_OPENED`; the `GetInboxHeaderInfo`
  eighth return (`hasItem`) and the `GetInboxItem` return shape (`itemID`, `count`), and `ATTACHMENTS_MAX_RECEIVED`; the owned auction
  quantity (`info.quantity` or `info.count`) for item and commodity auctions; that `OWNED_AUCTIONS_UPDATED` fires after the owned list
  loads; the bank count of `C_Item.GetItemCount(id, true)` against the bank bags with the bank open; and that the logged-in character's
  key resolves on a session where the client gives no realm.
- The side chart line of an item held in bags and in the bank (the sources and the stale notes); the item tooltip stock line with a
  character offline for days; the sell list count after a stack is split or moved; the account count with the bank closed and the alts' bags older
  than three days.
