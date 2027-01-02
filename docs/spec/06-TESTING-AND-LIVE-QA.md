# 06 - Offline Testing & Live QA Protocol (WoW Forever 16001)

## Offline Verification (LuaJIT 2.1 via `mise`)

1. `mise run check:syntax` (`luajit scripts/check.lua`): parses every `.lua` file listed in the `.toc` manifests with `loadfile()` and rejects LuaJIT `goto` statements (not valid in WoW's Lua 5.1 VM).
2. `mise run check:lint`: runs the Lua language server check across every module (using `types/` and `addons/.luarc.json`); fails on any warning.
3. `mise run test` (`tests/run.lua` in parallel parts, `scripts/test_parallel.mjs`; every part runs the quick tests and its share
   of `tests/slow_tests.txt`): runs every deterministic unit test with zero WoW globals required, then prints
   the slowest tests and the total time. Among the areas it covers:
   - `Core/Log.lua`: daily store (every entry of the day, last 7 days, entry version, schema 1 split), level threshold, `op` grouping, `SafeCall` error capture (zero silent errors), flush ordering.
   - `Core/Money.lua`: 1-copper formatting/parsing, the cut per house (`CutPctFor`, `CurrentCutPct`, `CutAmount`, `NetAfterCut` rounded down on the cut, `BreakEven`); `tests/ah_cut_by_house.lua` covers the cut of each house and the compatibility helpers.
   - `Core/ItemInfo.lua`: `maxStack` classification (stackable vs non-stackable), the catalog-first `MaxStack` and safe uncached fallback.
   - `Agio_AH/Modules/FlipRadar.lua`: profitable row selection, net ROI math, persistence across refresh/buy, 2-layer safe-buy guard (`Flip ceiling` > `safeBuyMaxPctMarket`).
   - `Agio_AH/Modules/Buy/` (`tests/ah_buy_rules.lua`): per-row vs cheapest-first purchase, quantity rules, non-stackable rules, the price checks and Sniper isolation.
   - `Agio_AH/Modules/ShoppingLists.lua`: the fixed Favorites list of `shoppingLists` (`IsFavorites`, `IsFavorite`, `SetFavorite`), the shared labels and the copy/search helpers.
   - `Agio_AH/Modules/OwnedAuctions.lua`: stack-total buyout, net at the open house's cut, in-transit gold and sold-row alpha.
   - `Agio_Mail/Modules/MailHistory.lua` and `MailAlts.lua`: the 7-day player inbox history and the account alt rules, suggestions, send counts and plan; `Agio.ItemMatch` replaces the old SQL filter (`tests/mail_history.lua`, `tests/mail_alts_rules.lua`).
   - `Agio_Professions/Core/AdvisorModel.lua`: known/all recipe ids, craft rows, material flattening and profit sort,
     queue material aggregation (AH/NPC/Craft leaves and sub-recipes) and the session row cache.
   - Professions window and sections: `tests/advisor_shell.lua`, `tests/advisor_title_bar.lua`,
     `tests/advisor_features.lua`, `tests/advisor_ganancia.lua`, `tests/prof_cut_auto.lua` and `tests/prof_tabs.lua`
     (Fabricación queue table and aside, Materiales source chips/search, floating Lista de materiales with
     `profMatChecked`, Alts from the core character registry).
   - Tooltips and the configuration window: preference pages, entry points and the shared `Kit.ShowItemTooltip` path.
   - Auction House houses (`tests/ah_house_detection.lua`): the open house from the auctioneer's faction, its fallbacks and the window state; `tests/ah_cut_modules.lua`: the Sniper, Flip Radar, Quick, owned auctions and craft math read the cut of the open house from the core.
   - Pricebook registry (`tests/pricebook_registry.lua`): the publish and the read of each table, the registry before the
     namespace field, the own house from the active pricebook, and the houses addon loaded once on demand.
   - Prices by house (`tests/house_prices.lua`, `tests/ah_house_row.lua`): the last known price of another house and its routing, the houses file and its scope check, `GetHousePrices` and `GetHouseStats`, and the side panel's age line, neutral figures and mode.
   - Buy flow (`tests/ah_buy_mode_parity.lua`, `tests/ah_buy_stacks.lua`): Ask Mode and Quick run the same purchase and differ only in the confirmation; the `Stack` unit.
   - Buy end to end (`tests/ah_buy_end_to_end.lua`): the real Buy view, `Purchase.Execute`, the query and the buy service, with only the client faked; non-stackable and unknown-size rows, the quantity kept after a purchase, the pills per item kind, and the single-auction middle-click batch, in Ask Mode and Quick.
   - Buy quantity units (`tests/ah_buy_max.lua`): the `Cantidad | Max | Stack` pills and the `ahQtyUnit` values (any other saved value reads as units); Max buys every unit from the cheapest offer up to the clicked row through the same flow, with its real count in the confirmation; a non-stackable item and an item auction show no pills and no field, and their `Comprar` buys exactly the clicked row.
   - Quick buy list window (`tests/quick_buy_list_layout.lua`): the header (the name as plain text, the Lists dropdown and its popup of every list, the choice of a row), the refresh icon and its progress in the search row, docking and resize, sorting, search, the new-list, rename and delete strips, the body (the list's own items without a title row, above the groups; an empty list), drops onto groups, the name and the popup rows, the import/export/edit text box (mouse, focus at the padding, caret scrolling), and the collapse-all control.
   - Professions cut (`tests/prof_cut_auto.lua`): Auto by default, manual 5 / 10 / 15 overrides, and the neutral net tooltip line.
   - Professions craft queue and character data (`tests/prof_queue.lua`, `tests/prof_characters.lua`): D9 requirement log
     (an unmet requirement never blocks the craft) and `CraftRecipe(recipeID, 1)`, queue mutations `Add/Remove/SetCount/Clear`, `PROFESSIONS_QUEUE_CHANGED`,
     checked materials in `profMatChecked` per character, success toasts; core capture of professions/skill/rank on
     login and `TRADE_SKILL_SHOW` (`PlayerSkills.Professions`), cooldowns and `follow` per character record.
   - Deals (`tests/deals_model.lua`, `tests/deals_window.lua`, `tests/deals_config_page.lua`): see `docs/spec/10-DEALS.md`.
   - Farm loot alert (`tests/loot_alert.lua`): see `docs/spec/09-FARM.md`, "Valuable loot alert".
   - Configuration writes (`tests/config_window_writes.lua`): a preference is written only by the configuration module, except the documented exceptions (`ahQtyUnit` from the Buy header, Sniper preferences from `SniperView.lua`, `Agio_QA`).

## Branches and release modules

- Branches: `dev` is the work branch and `prod` is what players get (see `docs/release.md`).
- The release modules are the folders listed in `scripts/release-modules.txt`: every module except `Agio_QA` and `Agio_LiveTests`. The release ZIP
  (`mise run package`) and the plain deploy (`mise run deploy:release`) contain exactly these.
- A dev deploy (`mise run deploy`) installs every module, including `Agio_QA` and `Agio_LiveTests`. Unlike `Agio_QA`, no deploy removes `Agio_LiveTests`: `deploy:release` leaves an installed copy in place.

## Local Deploy & In-Game Visual QA (real client data)

1. Deploy the player build with `mise run deploy:release` (a plain deploy of the modules listed in `scripts/release-modules.txt`; it removes `Agio_QA`). The WoW Forever AddOns folder comes from the `AGIO_WOW_DIR` variable or the untracked `scripts/local.ps1` (see `scripts/local.example.ps1`), and is printed (`TARGET:`). `mise run deploy` is the development deploy: every module, the QA tester included.
2. In WoW Forever (`1.60.1.71037`), run `/console scriptErrors 1` and `/reload`.
3. Verify zero Lua errors and test visually:
   - Minimap button: the left click opens the menu (the entries offered, the SYNC and ACTIVA/PAUSA tags, the closing rules), the right click does nothing, the middle click toggles the farm widget, and the menu's Settings entry opens the configuration window. Dashboard resize handle. A bare `/agio` prints the help text and opens nothing.
   - `/agio config` and Options > AddOns > Agio > "Abrir configuración" / "Open configuration" (both open the configuration window; each page, Save/Cancel, "Recargar UI" / "Reload UI"). The game menu (ESC) must show no Agio button.
   - `/agio farm` (the widget, the loot alert with its sound and its animation on the most valuable line, in both views, compact
     included) and `/agio deals` (the Deals window).
   - Farm page: each loot alert animation (Pulse, Flash, Rise, None) with **Test alert** (the widget open), and the sound picker.
   - `/agio welcome`: the eight steps, the look preview (Omitir puts it back), the choices saved on Listo, and the final button (a reload when a module changed).
   - Auction House (`Comprar` / Buy lists + Flip Radar middle-click + safe-buy dialog, `Vender` / Sell 2-click flow + exact price copy + quick buy, `Mis Subastas` / My Auctions, `R` refresh guard, `"WoW UI"` toggle, resize persistence, the pane dividers and their reset).
   - Mailbox opened (`MAIL_SHOW`) (filtered Open All progress, `Agio.ItemMatch` bag filter, alt chips).
   - Open a profession: the Professions window docks to the right with Ganancia, Fabricación, Materiales and Alts;
     Ganancia sorts by profit, toggles `Conocidas / Todas` (Known / All) and expands reagents/sub-recipes; Fabricación
     adds recipes to the queue and `Fabricar siguiente` crafts one per click (with the missing-tool warning); Materiales
     aggregates the queue by AH/NPC/Craft, `Despegar` opens the floating Lista de materiales (rows ticked as bought,
     search icon, stays open when the profession closes), and Alts shows the account characters' professions, skill,
     cooldown and follow checkbox; `Shift+Clic` / `Buscar mats` (Shift+Click / Search mats) searches the reagents in the
     Auction House (also with the AH closed, parked until it opens).
   - Hover items in bags/chat to verify `Agio_Tooltips` renders cleanly inside `PrettyTooltip v1.4.2`.
   - The configuration window's Data page, LOG section: the debug toggle (in every build, off by default) and, in a development build, the log viewer rows to verify the structured log. With the toggle on, the Auction House timing lines appear in the log (see `03-AH-UI-AND-FLIP-RADAR.md`).

## Dev-only QA tester (`Agio_QA`, development builds)

- **Not in the player build.** `Agio_QA` is copied only by the development deploy (`mise run deploy`, `scripts/deploy.ps1 -Dev`); a plain deploy removes a
  copy, and the release ZIP never contains it. The tester loads only when `Agio.DEV_MODE` is true (`DevMode.lua`, written and
  injected into the deployed TOC by `deploy.ps1 -Dev`). It has no slash command in any build: it is opened from code through `Agio.QA.Open`.
- **What it does.** The tester opens the windows, each in one state, from a numbered catalog (`Core/Catalog.lua`): the Auction
  House (Buy, Sell and Sniper), shopping lists, mail, accounting, the farm widget, the configuration pages and the toasts.
  Each test runs on throwaway stores filled with sample data (`Core/Fixtures.lua`); at teardown the real stores and calls are
  swapped back. The sample data is never written to a real store.
- **Prototype state.** While a test runs, the windows show the prototype, not the player's saved state (`Core/Prototype.lua`):
  the saved window layout is a throwaway empty table and every schema setting takes its default (the capture's language,
  navigation, variation and accent, the data stores and the client state stay as they are). Each window the test shows is
  laid out at its `Theme.Window.SIZES` default and drawn at 100 %: its scale makes one UI unit one physical pixel. Teardown
  puts the geometry and the stores back; the player's saved state is never written during a test.
- **Theme under test.** The QA window names the active `Agio.Theme` variation on screen (5 variations, 13 accents, 3 navigations).
- **Dev mode: sizes.** The QA window has a **Modo dev: tamaños** / **Dev mode: sizes** button. It starts off, is not saved
  and only the QA window moves it (a player build has no QA addon, so it stays off). When on, every visible Agio window
  (from the `Theme.Windows.Frames` registry built by `Theme.Window.Create`) gets a small overlay badge just below its
  bottom-right corner with two lines: its current width x height and its live minimum x maximum bounds. The badge follows resizes live
  (an `OnSizeChanged` hook and a 0.25 s ticker that also catches new windows); it is hidden while a capture runs and the
  overlay turns off when the QA window closes.
- **Auction House samples.** The Buy, Sell and Sniper tests show five sample items with eight sample offers each, a sample
  price history for `1D`, `7D`, `30D` and `90D` (built by formulas, no random numbers), sample bag stacks and sample sniper
  groups. The favourites the Buy tab lists in the test are sample favourites. Nothing is searched on the market for them.
- **Blocked writes.** While an Auction House test is open, the client calls that change the market (`PlaceBid`,
  `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`, `CancelAuction`, `PostCommodity`, `PostItem`,
  `ConfirmPostCommodity` and `ConfirmPostItem`) are replaced by a refusal (`warn qa auction.write.blocked`). A click near a
  real auctioneer therefore never buys, posts or cancels. Teardown puts the real calls back.
- **Memory report.** `Core/Memory.lua` and `UI/MemoryWindow.lua` show where the core's memory goes, by root: the pricebook
  tables (`pricebook/...`, from `Agio.MarketProvider.DebugTables`), each saved variable (`saved/...`, with `AgioDB` split by its
  top-level keys) and each key of the `Agio` namespace (`agio/...`). It estimates the tables and strings reachable from those
  roots, scales the table estimate by a factor measured in the client, and walks a frame at a time. The window shows the
  breakdown (MB, tables, strings, functions, and the change against the previous report of the session), the measured
  memory of each loaded `Agio*` addon before and after a full collection, and the part not reachable from the roots
  (file-local caches, closures, code). Open it in game with `/run C_AddOns.LoadAddOn("Agio_QA") Agio.QA.Memory.Open()`; Re-run
  repeats it and Close stops it.
- **Guards.** `tests/qa_tester.lua` covers the tester. The static guard of the unit suite checks that no deployable module
  except `Agio_QA` names fixtures, sample data, `MockData` or `MOCK_MODE`.

## Dev-only live test runner (`Agio_LiveTests`)

- **Separate and never released.** `Agio_LiveTests` lives beside `Agio_QA` with its own TOC (`Dependencies: Agio`) and its own saved variables (`AgioLiveTestsDB`). It is excluded from `scripts/release-modules.txt`, rejected by `scripts/release-modules.ps1`, excluded by `scripts/build-release-zip.ps1` and `scripts/zip-smoke.mjs`, and ignored by `scripts/texts/collect.lua`. It is installed by `mise run deploy` (`scripts/deploy.ps1 -Dev`), and **no deploy removes it** (`deploy:release` leaves an existing copy intact).
- **Decoupled from production.** No production file and no `Agio_QA` file names `Agio_LiveTests` or `AgioLiveTestsDB`. It registers `/ag qa` (and `/agio qa`) itself through `Agio.RegisterSlashCommand("qa", ...)`. Without `Agio_LiveTests`, `/ag qa` behaves as any unknown command. It looks up every Agio function before calling it; when something is missing in the installed version, the check reports `not available in this version` without error and without passing.
- **Commands (two forms only).**
  - `/ag qa` with nothing open runs the short free checks (`lists-untouched`, `lists-changed`, `config-memory`), starts the Auction House traffic recorder, and answers in chat with a few short lines: the result of each check, that it is recording, and to type `/ag qa` again to finish and see everything. When the Auction House is open, it also queues the 9 read-only live flows (`flow-search-text`, `flow-multi-search`, `flow-category-pages`, `flow-offers-order`, `flow-refresh`, `flow-sell-read`, `flow-my-auctions`, `flow-sniper`, `flow-cleanup`), one after another; when it is closed, one chat line says to open it and type `/ag qa` to include the flows.
  - `/ag qa` with a recording or a waiting check open (or a recording that ended automatically and has not been shown yet) ends both (cancelling any waiting check and restoring `Agio.db` and the session undo guard) and opens the report window with one copyable text in this order: addon version, results of the checks of this session with their codes, the other checks with code, name, cost and `/ag qa <code>`, and the recording at the end (with its end reason). After a logout or `/reload`, the next `/ag qa` starts a new session and its window also names the last saved recording so it is not lost.
  - `/ag qa <code>` runs that check (also while a recording is open, adding its result to the session). Names, groups and several codes may still be accepted, but no text shows them. Checks that use the 15-minute Full Scan turn require the same command twice within 30 seconds before they start.
  - Any other command (unknown code) answers with one line naming the two forms.
- **Codes and revisions.** Every check and group has a stable 6-hex-character code derived from a deterministic hash of its name and revision number. Changing a check's meaning bumps its revision, giving it a new code so an old result cannot be misread as the new check.
- **Safety invariants.**
  - Checks that write replace `Agio.db` with a deep copy for the duration of the check, guard the session undo stack of `BuyListsTransfer` so test imports or resets never alter it, and restore the original table and handlers on every exit (`xpcall`, stop, combat start, `PLAYER_LOGOUT`). Global `AgioDB` is never replaced or written. A check that uses the copy never waits.
  - No question is left open over the real data: before the copy is returned, a question shown by the settings window is cancelled and the check fails, and the window is closed. After the return, `AH_LISTS_CHANGED` is emitted, so that alerts and open windows read the real lists again.
  - A fingerprint of `AgioDB` is taken before the first check and after each one (one between two checks); a change during a check marks it and the run as `FAIL`. A check that waits takes it again when the wait ends, because the game changes its data meanwhile.
- **A check that waits.** A check may stay open until the event it needs (the Auction House closing, the end of a scan, the next frame, search answers), with a limit of time. When it ends, its result line is shown, then the remaining checks run in order. Typing `/ag qa` again while it waits, combat and logout end the wait. A Full Scan only starts from the command: with the Auction House closed, the line says to open it and to type the command again. The late lines are toasts (the chat is only for the output of the typed command); they are also in the report window shown by `/ag qa`.
- **A check says PASS only when it saw the thing happen.** Otherwise it says why (`FAIL`, `SKIPPED` or `N/A`).
- **One code, one check.** A second check or group with an existing name or code is refused and logged.
  - Never calls buy, bid, post, cancel, mail, sell, disenchant, delete or equip client functions.
  - Nothing runs in combat; starting combat stops the active run immediately.
  - Small at login: registers only `/ag qa`; no events are registered until a run starts.
- **Output and saved shape (`AgioLiveTestsDB`).** Chat output is short (one line per check with its reason plus a total), in `es` (neutral Spanish) and `en`, coloured using `Agio.Theme` palette if available. `AgioLiveTestsDB` keeps the last 20 runs with a plain, stable shape (no character, realm or account name):
  ```lua
  AgioLiveTestsDB = {
    schema = 1,
    runs = {
      {
        date = "YYYY-MM-DD HH:MM:SS", -- UTC or client local ISO-like timestamp
        agioVersion = "0.19.0",
        clientBuild = "71037",
        fingerprintOk = true,
        totals = { pass = 0, fail = 0, na = 0, skipped = 0 },
        results = {
          {
            name = "lists-untouched",
            code = "a1b2c3",
            revision = 1,
            status = "pass", -- "pass" | "fail" | "na" | "skipped" | "stopped"
            reason = "...",
            numbers = {},    -- flat key -> number/string/boolean metrics
          },
        },
      },
    },
  }
  ```
- **Checks.**
  - `lists-untouched` (group `lists`, free): in the copied store, loads an untouched ready-made list through Configuration > Auction House and presses Load selected. Pass: the list is ticked, the button is enabled, the load happens, no confirmation question appears and the list stays equal.
  - `lists-changed` (group `lists`, free): in the copied store, loads one ready-made list with an added item, one untouched, and one missing. Pass: the confirmation question names only the changed list (by the name the window shows), and cancelling closes it and leaves everything unchanged.
  - `config-memory` (group `memory`, free): opens and closes Configuration on the Auction House page 10 times, one step per frame, collects garbage and reads the memory of Agio addons each round. Fails when the page does not open. Ignores rounds 1 and 2; fails on steady growth between round 3 and round 10 above the justified noise threshold, and records the longest open time. `not available` when the memory cannot be read.
  - `scan-close-waiting` (group `scan`, Full Scan turn): with the Auction House open, starts a Full Scan and waits for the player to close the house before the list arrives. Pass: the scan is cancelled and the 15-minute cooldown counts from the start. Skipped when the list arrives first, or the house closes too soon to tell the start from the close.
  - `scan-close-arriving` (group `scan`, Full Scan turn): needs another turn. Starts a Full Scan and waits for the player to close the house when the first rows arrive. Pass: the partial scan is not marked complete and the previous complete scan keeps its date. Skipped when the list had finished arriving or no row had arrived.
  - `browse-speed` (free, long: up to 10 minutes; in no group, run only by `/ag qa <code>`): compares one empty paginated browse against one paginated browse per top-level item category using the addon's query service and throttle (`Agio.AH.Query`, `Agio.AH.Api`, `Agio.AH.Gate`). Alternates starting order between runs, needs both ways to return items to pass, caps each way at 5 minutes, ends cleanly on combat/AH close/player action/stop, and records seconds, requests, page row counts (first/highest/last), unique keys, `hasFullResults`, lost/refused/late requests, and keys unique to each way.
  - **Live Auction House flows** (group `flows`, free, run after the short checks when `/ag qa` runs with the Auction House open, and each also runs alone with `/ag qa <code>`). Never call buy, bid, post, cancel or Full Scan APIs; start the recorder before the first flow request; wait for the client throttle before each request with a timeout (a busy refusal is a wait, not a failure); compare Agio rows, prices, quantities and order directly against the client's own functions for the same answer (never Agio against itself, and `N/A` when nothing could be compared); filter events to the awaited item; each flow has a timeout (12 s, 30 s for Sniper); a failure does not stop the next flow; combat, AH close or `/ag qa` again ends the run cleanly and lists unfinished flows as `not run`. Whole run stays under 2 minutes:
    - `flow-search-text`: searches one trade good by resolved name and compares Agio browse rows against `C_AuctionHouse.GetBrowseResults` (count, full item key, lowest price, quantity).
    - `flow-multi-search`: searches two trade goods via the real comma/batch search (`SearchBatches` when available, else `SearchItemKeys`) and compares every client row against Agio (`N/A` if 0 rows).
    - `flow-category-pages`: browses one category and, when incomplete, requests one more page, checking full keys (`itemID:itemLevel:itemSuffix`) so two levels are not doubled, comparing both pages against Agio rows, and checking rows increase with no lost or doubled keys.
    - `flow-offers-order`: searches a stackable commodity (filtering events to that item id), compares up to 80 offers (Agio's cap) directly against `C_AuctionHouse.GetCommoditySearchResultInfo` (count, unit price, quantity), and verifies the real sort reverses order when picked again.
    - `flow-refresh`: refuses to start while a purchase or posting is in flight (`N/A`); otherwise triggers a refresh (`Refresh.RequestRefresh` when bound, else `Query.Browse`), accepts browse, commodity, item search or `OWNED_AUCTIONS_UPDATED` answers, and verifies `Gate.IsBusy()` is false afterwards.
    - `flow-sell-read`: reads the first sellable bag item (read-only, never posts; `N/A` if none or 0 offers), searches it (matching item id), compares Agio offers against client raw offers, and verifies `SellPlanner.CheapestUnit` and suggested price (`SteppedPrice` / `OpeningPrice`) match the live offers.
    - `flow-my-auctions`: requests owned auctions and compares count, `auctionID`, `itemID`, quantity and buyout price against `C_AuctionHouse.GetOwnedAuctionInfo`.
    - `flow-sniper`: records whether Sniper was running, starts it for up to 30 s, fails if it never sent a request, stops it cleanly, checks a follow-up search works, and restarts Sniper if it was running before.
    - `flow-cleanup`: verifies no busy flag, waiting user or purchase hold is left open, that Sniper matches its pre-run active state, and that saved preferences were not mutated.
- **Auction House traffic recorder (started and finished by `/ag qa`).**
  - Passive listener only: `hooksecurefunc` on `C_AuctionHouse` and its own event frame. Never calls any function that sends a request, buys, posts, cancels or bids (reading counts and completeness flags is allowed).
  - Secure hooks cannot be removed: they are installed once on the first `/ag qa` that starts a recording (never at login) and return immediately when no recording runs. Every function and event is checked first; a missing one is recorded as `not available in this version` and nothing fails. Reloads or repeated recordings never produce double lines.
  - One line per event or request in order, with elapsed seconds since start (millisecond precision):
    - Requests: `SendBrowseQuery` (only typed text length, never the text), `RequestMoreBrowseResults`, `SearchForItemKeys`, `SendSearchQuery`, `SendSellSearchQuery`, `RequestMoreItemSearchResults`, `RequestMoreCommoditySearchResults`, `SearchForFavorites`, `ReplicateItems`, `QueryOwnedAuctions`, `QueryBids`, `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`, `CancelCommoditiesPurchase`, `PlaceBid`, `PostCommodity`, `ConfirmPostCommodity`, `PostItem`, `ConfirmPostItem`, `CancelAuction`.
    - Answers: `AUCTION_HOUSE_SHOW`, `AUCTION_HOUSE_CLOSED`, `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`, `AUCTION_HOUSE_BROWSE_RESULTS_ADDED`, `COMMODITY_SEARCH_RESULTS_UPDATED`, `COMMODITY_SEARCH_RESULTS_ADDED`, `ITEM_SEARCH_RESULTS_UPDATED`, `ITEM_SEARCH_RESULTS_ADDED`, `ITEM_KEY_ITEM_INFO_RECEIVED` (consecutive ones are collapsed into one line with their count, first time and last time), `REPLICATE_ITEM_LIST_UPDATE`, `OWNED_AUCTIONS_UPDATED`, `AUCTION_HOUSE_PURCHASE_COMPLETED` (with auction id when present), `COMMODITY_PRICE_UPDATED`, `COMMODITY_PRICE_UNAVAILABLE`, `COMMODITY_PURCHASE_SUCCEEDED`, `COMMODITY_PURCHASE_FAILED`, `AUCTION_HOUSE_AUCTION_CREATED`, `AUCTION_CANCELED`, `AUCTION_HOUSE_POST_WARNING`, `AUCTION_HOUSE_POST_ERROR`, `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`, `AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED`, `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED`.
  - Short selected fields only (never a whole payload, never a result list, never character/seller/realm/account names, never typed search text): item id (including on posts when readable from the item location), item level or suffix when present, quantity, price, result count, completeness flag, auction id.
  - Errors saved in `AgioLiveTestsDB` keep only the message and line (no stack traceback with file paths).
  - Errors inside a hook or event handler are logged and never propagate to the game or Agio; recording continues.
  - Limits: at most 3000 lines per recording (the last line is the end reason), and the last 3 recordings saved in `AgioLiveTestsDB.recordings` (total size under 2 MB). Stops and saves automatically at max lines, after 30 minutes, and on `PLAYER_LOGOUT`, with the reason on the final line.
  - Late notices (start toast and automatic stop toast) use `Agio.Kit.Notify`; chat output is only the response to the typed command. Texts live in `Agio_LiveTests`'s own strings (`es` neutral, `en`).
- **Guards.** `tests/live_tests.lua` verifies the release/deploy barriers, decoupling from production and `Agio_QA`, absence of forbidden client write APIs, unique 6-hex codes and revision digests, `AgioLiveTestsDB` shape and retention, safety restoration, and check behavior against current code, broken copies, and older Agio without `PrebuiltLists.WouldLoseChanges`.
